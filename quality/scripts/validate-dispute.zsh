#!/usr/bin/env zsh
# validate-dispute.zsh — check an acceptance-dispute/v1 document before the
# run hands it to quality:acceptance-author (#3833, child 3 of epic #3830).
#
# A dispute is how anyone but quality says a sealed acceptance test is wrong
# (it contradicts a requirement) or broken (a defect in the test itself). It
# carries requirement text, what the product does at its outside interface and
# runner error lines, and never code or a path of the implementation.
# ARCHITECTURE.md (*Acceptance dispute (`acceptance-dispute/v1`)*) states the
# contract; this script is its checker.
#
# Usage:
#   validate-dispute.zsh --repo <dir> --bundle <dir> <dispute.json>
#
#   --repo is the checkout whose tests/acceptance/SEALED.json lists the sealed
#   tests and whose tracked files a dispute may not name. --bundle is the
#   story's requirements bundle (build-bundle.zsh); its requirement documents
#   are the ones a `wrong` dispute's quoted requirement must appear in. The
#   script writes nothing.
#
# Exit codes:
#   0  valid; stdout `acceptance-dispute: valid: <kind>: <test>`
#   1  invalid; one stderr line per finding, `acceptance-dispute: <rule>: <detail>`,
#      with the rules schema, not-sealed, requirement-not-found,
#      foreign-error-line and source-path
#   2  usage: a flag missing, unknown or given twice, no dispute or more than
#      one, a --repo or --bundle that is no directory
#   3  runtime: jq or git missing, a dispute that cannot be read, a --repo
#      that is no git work tree, a malformed manifest, a --bundle that is not
#      requirements-bundle/v1
#   On every exit but 0 nothing is printed on stdout.

emulate -L zsh
set -uo pipefail
setopt extendedglob

me="acceptance-dispute"
prefix="tests/acceptance/"

usage() {
  print -u2 "usage: validate-dispute.zsh --repo <dir> --bundle <dir> <dispute.json>"
  exit 2
}

die() { print -u2 -r -- "$me: $2"; exit "$1" }

local -A opt
local -a args
while (( $# > 0 )); do
  case "$1" in
    --repo|--bundle)
      (( $# >= 2 )) && [[ -n "$2" ]] || { print -u2 -r -- "$me: $1 needs a value"; usage; }
      (( ${+opt[${1#--}]} == 0 )) || { print -u2 -r -- "$me: $1 given twice"; usage; }
      opt[${1#--}]="$2"; shift 2 ;;
    -h|--help) usage ;;
    -*) print -u2 -r -- "$me: unknown argument: $1"; usage ;;
    *) args+=("$1"); shift ;;
  esac
done
local k
for k in repo bundle; do
  (( ${+opt[$k]} )) || { print -u2 -r -- "$me: --$k is required"; usage; }
  [[ -d "${opt[$k]}" ]] || { print -u2 -r -- "$me: --$k is not a directory: ${opt[$k]}"; usage; }
done
(( ${#args} == 1 )) || { print -u2 -r -- "$me: give exactly one dispute file"; usage; }
local repo="${opt[repo]:A}" bundle="${opt[bundle]:A}" df="${args[1]}"

command -v jq >/dev/null 2>&1 || die 3 "jq not found on PATH"
command -v git >/dev/null 2>&1 || die 3 "git not found on PATH"
[[ -f "$df" && -r "$df" ]] || die 3 "cannot read: $df"
git -C "$repo" rev-parse --is-inside-work-tree >/dev/null 2>&1 || die 3 "not a git work tree: ${opt[repo]}"
jq -es 'length == 1 and (.[0] | type == "object" and .schema == "requirements-bundle/v1")' \
  -- "$bundle/bundle.json" >/dev/null 2>&1 || die 3 "not a requirements-bundle/v1 bundle: ${opt[bundle]}"

local manifest="$repo/${prefix}SEALED.json"
if [[ -e "$manifest" ]]; then
  jq -es 'length == 1 and (.[0] | type == "object" and .schema == "acceptance-seal/v1" and (.files | type == "object"))' \
    -- "$manifest" >/dev/null 2>&1 || die 3 "not an acceptance-seal/v1 manifest: $manifest"
fi

local -a findings

# --- schema: everything else reads fields this check vouches for -------------
local bad
bad="$(jq -rs '
  def nonempty: type == "string" and (gsub("\\s"; "") | length > 0);
  if length != 1 or (.[0] | type != "object") then "the dispute is not one JSON object"
  else .[0] as $d
  | if $d.schema != "acceptance-dispute/v1" then "schema is not acceptance-dispute/v1"
    elif ($d.kind | IN("wrong", "defect") | not) then "kind is not wrong or defect"
    elif ($d.test | nonempty | not) then "test is not a path"
    elif ($d | keys - ["schema", "kind", "test", "requirement", "observed", "errors"] | length > 0) then
      "unknown field: \($d | keys - ["schema", "kind", "test", "requirement", "observed", "errors"] | join(", "))"
    elif $d.kind == "wrong" and ($d | has("errors")) then "a wrong dispute carries no errors"
    elif $d.kind == "wrong" and (($d.requirement | nonempty) | not) then "a wrong dispute needs requirement"
    elif $d.kind == "wrong" and (($d.observed | nonempty) | not) then "a wrong dispute needs observed"
    elif $d.kind == "defect" and (($d | has("requirement")) or ($d | has("observed"))) then
      "a defect dispute carries no requirement and no observed"
    elif $d.kind == "defect" and (($d.errors | type == "array" and length > 0 and all(.[]; nonempty)) | not) then
      "a defect dispute needs errors, a non-empty array of lines"
    else empty end
  end' -- "$df" 2>/dev/null)" || bad="the dispute is not JSON"
if [[ -n "$bad" ]]; then
  print -u2 -r -- "$me: schema: $bad"
  exit 1
fi

local kind test_ rel
kind="$(jq -r '.kind' -- "$df")"
test_="$(jq -r '.test' -- "$df")"
rel="${test_#$prefix}"

# --- not-sealed: the test is an entry of the checkout's manifest -------------
if [[ "$test_" != "$prefix"* ]]; then
  findings+=("not-sealed: $test_ is not under $prefix")
elif [[ ! -e "$manifest" ]]; then
  findings+=("not-sealed: $test_ (the checkout has no manifest)")
elif ! jq -e --arg p "$rel" '.files | has($p)' -- "$manifest" >/dev/null 2>&1; then
  findings+=("not-sealed: $test_ is not in ${prefix}SEALED.json")
fi

# collapse <text>: every run of whitespace as one space, trimmed.
collapse() {
  local s="${1//[[:space:]]##/ }"
  s="${s# }"
  print -r -- "${s% }"
}

# --- requirement-not-found: the quoted text is in a requirement document -----
if [[ "$kind" == wrong ]]; then
  local hay="" f doc
  local -a docs
  docs=("$bundle"/story.md(N.) "$bundle"/story-spec.json(N.) "$bundle"/definition.md(N.)
        "$bundle"/test-cases/**/*(DN.) "$bundle"/personas/**/*(DN.) "$bundle"/contracts/**/*(DN.)
        "$bundle"/styleguide/**/*(DN.))
  for f in "${docs[@]}"; do
    [[ -r "$f" ]] || die 3 "cannot read: $f"
    if [[ "$f" == *.json ]] && jq -e . -- "$f" >/dev/null 2>&1; then
      # a JSON document's text is its strings, unescaped, each on its own
      for doc in "${(@f)$(jq -r '.. | strings | gsub("\n"; " ")' -- "$f")}"; do
        hay+="$(collapse "$doc")"$'\n'
      done
    else
      hay+="$(collapse "$(<"$f")")"$'\n'
    fi
  done
  local quoted
  quoted="$(collapse "$(jq -r '.requirement' -- "$df")")"
  [[ "$hay" == *"$quoted"* ]] \
    || findings+=("requirement-not-found: the quoted requirement is in none of the story's requirement documents")
fi

# --- foreign-error-line: every defect line names the test file ---------------
if [[ "$kind" == defect ]]; then
  local line
  for line in "${(@f)$(jq -r '.errors[] | gsub("\n"; " ")' -- "$df")}"; do
    [[ "$line" == *"$rel"* ]] || findings+=("foreign-error-line: $line")
  done
fi

# --- source-path: no field names a tracked path outside tests/acceptance/ ----
local -A tracked trackeddir
local p d
for p in "${(@0)$(git -C "$repo" ls-files -z 2>/dev/null)}"; do
  [[ -n "$p" ]] || continue
  tracked[$p]=1
  d="${p:h}"
  while [[ "$d" != . && -z "${trackeddir[$d]:-}" ]]; do
    trackeddir[$d]=1
    d="${d:h}"
  done
done
local s tok t
local -A named
for s in "${(@f)$(jq -r '.. | strings | gsub("\n"; " ")' -- "$df")}"; do
  # a path token: the characters a path is written with, cut at anything else
  for tok in ${(s: :)${s//[^A-Za-z0-9._\/+@-]/ }}; do
    t="${tok#$repo/}"
    t="${t#./}"
    t="${t%%[.,]##}"
    # the acceptance tree, and the directories that hold it, are not outside it
    [[ -n "${t%/}" && "$t" != "$prefix"* && "${t%/}/" != "$prefix" && "${t%/}" != tests ]] || continue
    if (( ${+tracked[$t]} )); then
      named[$t]=1
    elif [[ "$t" == */* || "$tok" == */ ]] && (( ${+trackeddir[${t%/}]} )); then
      # a directory: only a written path (a slash in it) names one, so a word
      # like "docs" in prose is no path
      named[${t%/}]=1
    fi
  done
done
for t in "${(@ok)named}"; do
  findings+=("source-path: $t")
done

if (( ${#findings} )); then
  for s in "${findings[@]}"; do
    print -u2 -r -- "$me: $s"
  done
  exit 1
fi
print -r -- "$me: valid: $kind: $test_"
