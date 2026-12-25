#!/usr/bin/env zsh
# build-bundle.zsh — the requirements bundle, the only input quality's agent
# gets (#3832, child 2 of epic #3830).
#
# The bundle is a directory outside the repository that holds the documents
# describing a story's behaviour from outside: the story and its test-case
# issues, the Feature definition, the personas, the published contracts as they
# are at the branch base, the styleguides and the existing acceptance tests.
# It never holds a source file. ARCHITECTURE.md (*Requirements bundle contract
# (`requirements-bundle/v1`)*) states the contract; this script is its
# implementation.
#
# Usage:
#   build-bundle.zsh --repo <dir> --base <sha> --issue-file <issue.json>
#       --test-case-dir <dir> --out <dir> [--definition <definition.md>]
#       [--dispute <dispute.json>] [--development <dir>]
#
#   <issue.json> is `gh issue view <N> --json number,title,body`, and
#   --test-case-dir holds one such file per linked test-case issue. The caller
#   fetches them: this script never calls gh. --development is the development
#   plugin's directory, whose read-story-spec.zsh, plan-acceptance-tests.zsh and
#   resolve-reference-doc.zsh this script runs; it defaults to the development
#   directory beside this plugin's, as in this repository.
#
# Layout under --out:
#   story.md  story-spec.json  test-cases/<issue>.md  definition.md (when given)
#   personas/  contracts/  styleguide/  acceptance/  dispute.json (when given)
#   out/ (empty)  bundle.json
#
# Exit codes:
#   0  built; stdout `build-bundle: built: <n> inputs in <out>`
#   2  usage: a flag missing, unknown or given twice, a --repo that is no
#      directory, an --out that exists or lies inside --repo
#   3  runtime: jq, git or a development script missing, --repo no git work
#      tree, a --base that is no commit, an issue file that is not
#      {number, title, body}, a story with no story-spec/v1 block or no linked
#      test case, a linked test case with no file or a file for no linked test
#      case, a dispute that is not acceptance-dispute/v1, a lookup that fails,
#      a file that cannot be read or written
#   5  an input resolves outside the allow-list; stderr names it
#   On every exit but 0 nothing is printed on stdout and --out is not left
#   behind.

emulate -L zsh
set -uo pipefail
setopt extendedglob

me="build-bundle"
schema="requirements-bundle/v1"

usage() {
  print -u2 "usage: build-bundle.zsh --repo <dir> --base <sha> --issue-file <issue.json> --test-case-dir <dir> --out <dir> [--definition <definition.md>] [--dispute <dispute.json>] [--development <dir>]"
  exit 2
}

die() { print -u2 -r -- "$me: $2"; exit "$1" }

# refuse <input> <where it resolves>: the allow-list exit.
refuse() { die 5 "outside the allow-list: $1 (resolves to $2)" }

local -A opt
while (( $# > 0 )); do
  case "$1" in
    --repo|--base|--issue-file|--test-case-dir|--out|--definition|--dispute|--development)
      (( $# >= 2 )) && [[ -n "$2" ]] || { print -u2 -r -- "$me: $1 needs a value"; usage; }
      (( ${+opt[${1#--}]} == 0 )) || { print -u2 -r -- "$me: $1 given twice"; usage; }
      opt[${1#--}]="$2"; shift 2 ;;
    -h|--help) usage ;;
    *) print -u2 -r -- "$me: unknown argument: $1"; usage ;;
  esac
done

local k
for k in repo base issue-file test-case-dir out; do
  (( ${+opt[$k]} )) || { print -u2 -r -- "$me: --$k is required"; usage; }
done

[[ -d "${opt[repo]}" ]] || { print -u2 -r -- "$me: --repo is not a directory: ${opt[repo]}"; usage; }
local repo="${opt[repo]:A}"

# --out: never an existing path, never inside the repository.
local out_arg="${opt[out]}"
[[ ! -e "$out_arg" && ! -L "$out_arg" ]] || { print -u2 -r -- "$me: --out already exists: $out_arg"; usage; }
local out="${out_arg:A}"
[[ "$out" != "$repo" && "$out" != "$repo"/* ]] || {
  print -u2 -r -- "$me: --out lies inside --repo: $out_arg"; usage; }

command -v jq >/dev/null 2>&1 || die 3 "jq not found on PATH"
command -v git >/dev/null 2>&1 || die 3 "git not found on PATH"

local dev="${opt[development]:-${0:A:h}/../../development}"
local spec_reader="$dev/skills/resolve-issue/scripts/read-story-spec.zsh"
local planner="$dev/skills/resolve-issue/scripts/plan-acceptance-tests.zsh"
local lookup="$dev/scripts/reference-docs/resolve-reference-doc.zsh"
local f
for f in "$spec_reader" "$planner" "$lookup"; do
  [[ -f "$f" && -r "$f" ]] || die 3 "development script missing: $f (pass --development <dir>)"
done

git -C "$repo" rev-parse --is-inside-work-tree >/dev/null 2>&1 || die 3 "not a git work tree: ${opt[repo]}"
local base
base="$(git -C "$repo" rev-parse -q --verify "${opt[base]}^{commit}" 2>/dev/null)" \
  || die 3 "not a commit of this repo: ${opt[base]}"

local tmp
tmp="$(mktemp -d "${TMPDIR:-/tmp}/build-bundle.XXXXXX")" || die 3 "cannot create a scratch directory"
local -i made_out=0
cleanup() {
  rm -rf -- "$tmp"
  (( made_out )) && rm -rf -- "$out"
}
trap cleanup EXIT
trap 'exit 3' INT TERM HUP

inside_repo() { [[ "$1" == "$repo" || "$1" == "$repo"/* ]] }

# A file the caller hands in (the issue, a test-case issue, the dispute): a
# readable regular file once symlinks are resolved, and never a file of the
# repository, which holds no input of these kinds.
caller_file() {
  local p="$1" real="${1:A}"
  [[ -f "$real" && -r "$real" ]] || die 3 "cannot read: $p"
  inside_repo "$real" && refuse "$p" "$real"
  print -r -- "$real"
}

# Stdin is an issue file: exit 3 unless it is one {number, title, body}
# object; $1 names it in the message.
check_issue() {
  jq -es 'length == 1 and (.[0] | type == "object" and (.number | type == "number" and . >= 1 and . == floor)
    and (.title | type == "string") and (.body | type == "string"))' >/dev/null 2>&1 \
    || die 3 "not an issue file ({number, title, body}): $1"
}

# render_issue <file> <dest>: the issue's title and body as Markdown.
render_issue() {
  jq -r '"# \(.title) (#\(.number))\n\n\(.body)"' -- "$1" > "$2" || die 3 "cannot write: $2"
}

# --- the story ---------------------------------------------------------------
local issue_file
issue_file="$(caller_file "${opt[issue-file]}")" || exit $?
check_issue "${opt[issue-file]}" < "$issue_file"
local number
number="$(jq -r '.number' -- "$issue_file")"
jq -r '.body' -- "$issue_file" > "$tmp/body.md" || die 3 "cannot write: $tmp/body.md"

local -i rc=0
zsh "$spec_reader" --file "$tmp/body.md" > "$tmp/story-spec.json" 2> "$tmp/err" || rc=$?
case $rc in
  0) ;;
  1) die 3 "issue #$number carries no story-spec/v1 block: a story with no linked test case builds no bundle" ;;
  *) die 3 "read-story-spec.zsh failed ($rc): $(<"$tmp/err")" ;;
esac
rc=0
zsh "$planner" --file "$tmp/story-spec.json" > "$tmp/plan.json" 2> "$tmp/err" || rc=$?
case $rc in
  0) ;;
  1) die 3 "issue #$number has no linked test case: a story with no linked test case builds no bundle" ;;
  *) die 3 "plan-acceptance-tests.zsh failed ($rc): $(<"$tmp/err")" ;;
esac

# --- the test-case issues ----------------------------------------------------
local tc_arg="${opt[test-case-dir]}" tc_dir="${opt[test-case-dir]:A}"
[[ -d "$tc_dir" && -r "$tc_dir" ]] || die 3 "--test-case-dir is not a readable directory: $tc_arg"
inside_repo "$tc_dir" && refuse "$tc_arg" "$tc_dir"
local -A planned tc_file
local n
for n in "${(@f)$(jq -r '.[].issue' -- "$tmp/plan.json")}"; do
  [[ -n "$n" ]] && planned[$n]=1
done
local real
for f in "$tc_dir"/*(DN); do
  real="$(caller_file "$f")" || exit $?
  check_issue "$f" < "$real"
  n="$(jq -r '.number' -- "$real")"
  (( ${+planned[$n]} )) || die 3 "not a linked test case of #$number: $f (#$n)"
  (( ${+tc_file[$n]} == 0 )) || die 3 "two files for test case #$n in $tc_arg"
  tc_file[$n]="$real"
done
for n in "${(@k)planned}"; do
  (( ${+tc_file[$n]} )) || die 3 "no file for linked test case #$n in $tc_arg"
done

# --- the Feature definition and the dispute ----------------------------------
local definition=""
if (( ${+opt[definition]} )); then
  definition="${opt[definition]:A}"
  [[ -f "$definition" && -r "$definition" ]] || die 3 "cannot read: ${opt[definition]}"
  [[ "$definition" == */docs/product/features/[0-9]##/definition.md ]] || refuse "${opt[definition]}" "$definition"
fi
local dispute=""
if (( ${+opt[dispute]} )); then
  dispute="$(caller_file "${opt[dispute]}")" || exit $?
  jq -es 'length == 1 and (.[0] | type == "object" and .schema == "acceptance-dispute/v1")' -- "$dispute" \
    >/dev/null 2>&1 || die 3 "not an acceptance-dispute/v1 document: ${opt[dispute]}"
fi

# --- personas and styleguides, through the reference-document lookup ---------
# docref <relative path>: print the resolved file, nothing when the repo has
# none. The file must be exactly where the lookup says it is once symlinks are
# resolved: the repo's own file, or the same path in a linked submodule.
docref() {
  local rel="$1" hit
  local -i lrc=0
  hit="$(zsh "$lookup" --repo-dir "$repo" "$rel" 2> "$tmp/err")" || lrc=$?
  (( lrc == 3 )) && return 0
  (( lrc == 0 )) || die 3 "the lookup of $rel failed ($lrc): $(<"$tmp/err")"
  local p sub expected
  p="$(print -r -- "$hit" | jq -r '.path')" || die 3 "unreadable lookup answer for $rel"
  sub="$(print -r -- "$hit" | jq -r '.submodule // ""')"
  expected="$repo/${sub:+$sub/}$rel"
  [[ "${p:A}" == "$expected" ]] || refuse "$rel" "${p:A}"
  [[ -f "$expected" && -r "$expected" ]] || die 3 "cannot read: $expected"
  print -r -- "$expected"
}
local personas
personas="$(docref docs/personas.md)" || exit $?
local -a styleguide_rels=(STYLEGUIDE.md CHECKLIST.md docs/api-styleguide.md)
local -A styleguide
local r
for r in "${styleguide_rels[@]}"; do
  real="$(docref "$r")" || exit $?
  [[ -n "$real" ]] && styleguide[$r]="$real"
done

# --- the contracts, as they are at the base ----------------------------------
is_contract() {
  [[ "${1:t}" == (*.proto|openapi.(yaml|yml|json)|*.openapi.(yaml|yml|json)) ]]
}
# normalize <dir> <target>: the repo-relative path a symlink in <dir> names,
# or a non-zero return when it is absolute or leaves the repository.
normalize() {
  [[ "$2" != /* ]] || return 1
  local -a parts=("${(@s:/:)1}") segs=("${(@s:/:)2}")
  local s
  for s in "${segs[@]}"; do
    case "$s" in
      ""|.) ;;
      ..) (( ${#parts} > 0 )) || return 1; parts=("${(@)parts[1,-2]}") ;;
      *) parts+=("$s") ;;
    esac
  done
  print -r -- "${(j:/:)parts}"
}
local -A blob link
local entry meta path_ mode oid
git -C "$repo" ls-tree -r -z --full-tree "$base" -- contracts api > "$tmp/tree" 2>/dev/null \
  || die 3 "cannot list the contracts at $base"
for entry in "${(@0)$(<"$tmp/tree")}"; do
  [[ -n "$entry" ]] || continue
  meta="${entry%%$'\t'*}" path_="${entry#*$'\t'}"
  mode="${meta%% *}" oid="${meta##* }"
  is_contract "$path_" || continue
  case "$mode" in
    100644|100755) blob[$path_]="$oid" ;;
    120000) link[$path_]="$oid" ;;
  esac
done
local target dest
for path_ in "${(@k)link}"; do
  target="$(git -C "$repo" cat-file blob "${link[$path_]}" 2>/dev/null)" || die 3 "cannot read the link $path_ at $base"
  dest="$(normalize "${path_:h}" "$target")" || refuse "$path_" "$target"
  (( ${+blob[$dest]} )) || refuse "$path_" "$dest"
  blob[$path_]="${blob[$dest]}"
done

# --- the existing acceptance tests, at the working tree ----------------------
local acc="$repo/tests/acceptance"
local -A acceptance
if [[ -e "$acc" || -L "$acc" ]]; then
  [[ "${acc:A}" == "$acc" && -d "$acc" ]] || refuse "tests/acceptance" "${acc:A}"
  local -a found cands
  local -A skip
  found=("$acc"/**/*(DN^/))
  for f in "${found[@]}"; do
    cands+=("tests/acceptance/${f#$acc/}")
  done
  if (( ${#cands} > 0 )); then
    for f in "${(@0)$(print -rN -- "${cands[@]}" | git -C "$repo" check-ignore -z --stdin 2>/dev/null)}"; do
      [[ -n "$f" ]] && skip[$f]=1
    done
  fi
  for f in "${found[@]}"; do
    r="${f#$acc/}"
    (( ${+skip[tests/acceptance/$r]} )) && continue
    real="${f:A}"
    [[ "$real" == "$acc"/* && -f "$real" ]] || refuse "tests/acceptance/$r" "$real"
    [[ -r "$real" ]] || die 3 "cannot read: $f"
    acceptance[$r]="$real"
  done
fi

# --- write the bundle --------------------------------------------------------
mkdir -p -- "${out:h}" 2>/dev/null || die 3 "cannot create: ${out:h}"
mkdir -- "$out" 2>/dev/null || die 3 "cannot create: $out_arg"
made_out=1
local -a inputs
put() {  # put <bundle path> <source file>
  mkdir -p -- "$out/${1:h}" && cp -- "$2" "$out/$1" || die 3 "cannot write: $out/$1"
  inputs+=("$1")
}
render_issue "$issue_file" "$out/story.md"; inputs+=(story.md)
jq . -- "$tmp/story-spec.json" > "$out/story-spec.json" || die 3 "cannot write: $out/story-spec.json"
inputs+=(story-spec.json)
mkdir -p -- "$out/test-cases" || die 3 "cannot write: $out/test-cases"
for n in "${(@k)tc_file}"; do
  render_issue "${tc_file[$n]}" "$out/test-cases/$n.md"; inputs+=("test-cases/$n.md")
done
[[ -n "$definition" ]] && put definition.md "$definition"
[[ -n "$dispute" ]] && put dispute.json "$dispute"
mkdir -p -- "$out/personas" "$out/contracts" "$out/styleguide" "$out/acceptance" "$out/out" \
  || die 3 "cannot write: $out"
[[ -n "$personas" ]] && put personas/personas.md "$personas"
for r in "${(@k)styleguide}"; do
  put "styleguide/$r" "${styleguide[$r]}"
done
for path_ in "${(@k)blob}"; do
  mkdir -p -- "$out/contracts/${path_:h}" || die 3 "cannot write: $out/contracts/$path_"
  git -C "$repo" cat-file blob "${blob[$path_]}" > "$out/contracts/$path_" 2>/dev/null \
    || die 3 "cannot read the contract $path_ at $base"
  inputs+=("contracts/$path_")
done
for r in "${(@k)acceptance}"; do
  put "acceptance/$r" "${acceptance[$r]}"
done

print -rN -- "${inputs[@]}" | jq -Rs --arg schema "$schema" --argjson issue "$number" --arg base "$base" \
  --slurpfile plan "$tmp/plan.json" \
  '{schema: $schema, issue: $issue, base: $base, plan: $plan[0], inputs: (split("\u0000") | .[:-1] | sort)}' \
  > "$out/bundle.json" || die 3 "cannot write: $out/bundle.json"

made_out=0
print -r -- "$me: built: ${#inputs} inputs in $out"
