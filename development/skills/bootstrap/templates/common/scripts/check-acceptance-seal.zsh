#!/usr/bin/env zsh
# acceptance-seal.zsh — the seal on a repo's acceptance tests (#3831).
#
# A repo that has adopted quality carries tests/acceptance/SEALED.json, a
# manifest of the SHA-256 of every file under tests/acceptance/ and the story
# that produced it. Once adoption has added the manifest, this script is its
# only writer and its checker.
# ARCHITECTURE.md (*Acceptance seal contract (`acceptance-seal/v1`)*) states
# the contract; this script is its implementation.
#
# Usage:
#   acceptance-seal.zsh seal --repo <dir> --story <N> --from <dir> --ledger <file>
#       --verdict <written|corrected> [--remove <path>]…
#       Copy every file under --from to the same relative path under
#       <dir>/tests/acceptance/, remove each --remove path (relative to
#       tests/acceptance/), rewrite the manifest and append one line to the
#       ledger per entry it added, changed or removed. A copied file whose
#       entry already holds its hash changes nothing and gets no line.
#   acceptance-seal.zsh check --repo <dir> [--base <sha> --ledger <file>]
#       Integrity: every file under tests/acceptance/ is listed and matches its
#       hash, and every listed file exists. A file git ignores and the manifest
#       does not list is not counted. With --base and --ledger, the run check:
#       every manifest entry that differs from the manifest at <sha> must also
#       be the last thing the ledger says about that path.
#   acceptance-seal.zsh evidence --ledger <file>
#       Print the PR body's **Quality evidence** section, which ends in one
#       hidden line `<!-- quality-evidence/v1: <the ledger lines, one compact
#       JSON array> -->`. An empty or absent ledger prints nothing.
#   acceptance-seal.zsh approval --repo <dir> --base <sha> --body-file <pr-body.md>
#       Decide whether the PR checked out at <dir> needs a human approval: it
#       does when an entry that exists in the manifest at <sha> was changed or
#       removed and the body's quality-evidence/v1 line does not account for it.
#
# Exit codes:
#   seal      0 sealed, stdout `acceptance-seal: sealed: <n> added, <n> changed,
#             <n> removed` · 4 the checkout has no manifest
#   check     0 intact, stdout `acceptance-seal: intact` · 1 broken, one stderr
#             line per finding, `acceptance-seal: <rule>: <path>`, with rule
#             changed, unlisted or missing, and unaccounted in the run check
#             · 4 the checkout has no manifest
#   evidence  0 printed, or nothing to print
#   approval  0 no human approval needed when check --repo also exits 0 · 1 a
#             human approves, one stderr line per entry,
#             `acceptance-seal: human-approval: <path>`
#   all       2 usage · 3 runtime: jq or a SHA-256 tool missing, a directory or
#             file that cannot be read or written, a manifest or ledger that is
#             malformed, a --from entry that cannot be sealed, a --base that is
#             no commit of the repo; and in seal a path to both seal and
#             remove, a --remove path neither sealed nor present, and a --from
#             holding no file when no --remove is given

emulate -L zsh
set -uo pipefail
setopt extendedglob

me="acceptance-seal"
schema="acceptance-seal/v1"
tree="tests/acceptance"
manifest_name="SEALED.json"

usage() {
  print -u2 "usage: acceptance-seal.zsh seal --repo <dir> --story <N> --from <dir> --ledger <file> --verdict <written|corrected> [--remove <path>]…"
  print -u2 "       acceptance-seal.zsh check --repo <dir> [--base <sha> --ledger <file>]"
  print -u2 "       acceptance-seal.zsh evidence --ledger <file>"
  print -u2 "       acceptance-seal.zsh approval --repo <dir> --base <sha> --body-file <pr-body.md>"
  exit 2
}

die() { print -u2 -r -- "$me: $2"; exit "$1" }

(( $# >= 1 )) || usage
mode="$1"; shift
[[ "$mode" == (seal|check|evidence|approval) ]] || usage

command -v jq >/dev/null 2>&1 || die 3 "jq not found on PATH"

is_sha() { [[ "$1" == [0-9a-f](#c7,64) ]] }

# A sealable path, relative to tests/acceptance/: no leading slash, no empty,
# `.` or `..` segment, no control character, and never the manifest itself.
is_rel() {
  local p="$1" seg
  [[ -n "$p" && "$p" != /* && "$p" != *[[:cntrl:]]* && "$p" != "$manifest_name" ]] || return 1
  for seg in "${(@s:/:)p}"; do
    [[ -n "$seg" && "$seg" != "." && "$seg" != ".." ]] || return 1
  done
}

# The jq definitions every mode shares: what a path, a manifest and a ledger
# line look like, and when the ledger accounts for an entry.
defs='
  def rel: type == "string" and length > 0 and (test("[[:cntrl:]]") | not) and . != "SEALED.json"
    and (split("/") | all(. != "" and . != "." and . != ".."));
  # an entry with story 0 was sealed by bootstrap (#3929); no run writes 0, so
  # a ledger line and seal --story keep requiring 1 or more
  def entry: type == "object" and (keys == ["sha256", "story"])
    and (.sha256 | type == "string" and test("^[0-9a-f]{64}$"))
    and (.story | type == "number" and . >= 0 and . == floor);
  def manifest: type == "object" and .schema == "acceptance-seal/v1" and (.files | type == "object")
    and (.files | to_entries | all((.key | rel) and (.value | entry)));
  def ledger_line: type == "object" and (.ts | type == "string") and (.path | rel)
    and (.story | type == "number" and . >= 1 and . == floor)
    and (.change | IN("added", "changed", "removed"))
    and (if .change == "removed" then .sha256 == null else (.sha256 | type == "string" and test("^[0-9a-f]{64}$")) end)
    and (.verdict | IN("written", "corrected"));
  # $h is the entry as it is now, null when it is gone: the last ledger line
  # for the path must say exactly that.
  def accounted($lines; $path; $h):
    ([$lines[] | select(.path == $path)] | last) as $e
    | $e != null
      and (if $h == null then $e.change == "removed"
           else $e.change != "removed" and $e.sha256 == $h.sha256 and $e.story == $h.story end);
'

# Stdin is a manifest: print its `files` object, compact. Exit 3 when stdin is
# not exactly one acceptance-seal/v1 manifest; $1 names it in the message.
parse_manifest() {
  jq -ces "$defs"'if length == 1 and (.[0] | manifest) then .[0].files else error("bad manifest") end' 2>/dev/null \
    || die 3 "not an $schema manifest: $1"
}

read_manifest() {
  [[ -f "$1" && -r "$1" ]] || die 3 "cannot read: $1"
  parse_manifest "$1" < "$1"
}

# The `files` object of the manifest at commit $2 of the repo at $1, and {}
# when that commit has no manifest.
base_files() {
  local repo="$1" sha="$2" blob
  git -C "$repo" rev-parse --is-inside-work-tree >/dev/null 2>&1 || die 3 "not a git work tree: $repo"
  git -C "$repo" rev-parse -q --verify "$sha^{commit}" >/dev/null 2>&1 || die 3 "not a commit of this repo: $sha"
  # resolved through tree objects only, so a blob that cannot be read is the
  # exit 3 below and never "no manifest"
  if ! git -C "$repo" rev-parse -q --verify "$sha:./$tree/$manifest_name" >/dev/null 2>&1; then
    print -r -- '{}'
    return 0
  fi
  blob="$(git -C "$repo" show "$sha:./$tree/$manifest_name" 2>/dev/null)" || die 3 "cannot read the manifest at $sha"
  print -r -- "$blob" | parse_manifest "$tree/$manifest_name at $sha"
}

# The ledger's lines as one JSON array: [] when the file is absent or empty,
# exit 3 when it is not JSON Lines of ledger lines.
read_ledger() {
  if [[ ! -e "$1" ]]; then
    print -r -- '[]'
    return 0
  fi
  [[ -f "$1" && -r "$1" ]] || die 3 "cannot read: $1"
  jq -cs "$defs"'if all(ledger_line) then . else error("bad ledger") end' -- "$1" 2>/dev/null \
    || die 3 "not a seal ledger: $1"
}

hasher=()
pick_hasher() {
  if command -v shasum >/dev/null 2>&1; then hasher=(shasum -a 256)
  elif command -v sha256sum >/dev/null 2>&1; then hasher=(sha256sum)
  else die 3 "no shasum/sha256sum on PATH"; fi
}

# The SHA-256 of the file at $1, or a non-zero return when it cannot be hashed.
hash_file() {
  local h
  [[ -f "$1" && -r "$1" ]] || return 1
  h="$({ "${hasher[@]}" < "$1" } 2>/dev/null | awk '{ print $1 }')" || return 1
  [[ "$h" == [0-9a-f](#c64) ]] || return 1
  print -r -- "$h"
}

# $@ is path, value, path, value, …: print them as one JSON object.
pairs_to_json() {
  if (( $# == 0 )); then
    print -r -- '{}'
    return 0
  fi
  print -rN -- "$@" | jq -cRs 'split("\u0000") | .[:-1] | [range(0; length; 2) as $i | {key: .[$i], value: .[$i + 1]}]
    | from_entries'
}

# The files under <repo>/tests/acceptance/ as a JSON object, relative path to
# SHA-256 ("" for one that cannot be hashed). The manifest is never one of
# them, and neither is a file git ignores unless the manifest lists it ($2 is
# the manifest's `files` object).
scan_tree() {
  local repo="$1" files="$2" root="$1/$tree" f r h
  local -a found cands pairs ignored
  local -A listed skip
  for r in "${(@f)$(print -r -- "$files" | jq -r 'keys[]')}"; do
    [[ -n "$r" ]] && listed[$r]=1
  done
  [[ -d "$root" ]] && found=("$root"/**/*(DN^/))
  for f in "${found[@]}"; do
    r="${f#$root/}"
    [[ "$r" == "$manifest_name" ]] && continue
    (( ${+listed[$r]} )) || cands+=("$tree/$r")
  done
  if (( ${#cands} > 0 )) && git -C "$repo" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
    ignored=("${(@0)$(print -rN -- "${cands[@]}" | git -C "$repo" check-ignore -z --stdin 2>/dev/null)}")
    for f in "${ignored[@]}"; do
      [[ -n "$f" ]] && skip[${f#$tree/}]=1
    done
  fi
  for f in "${found[@]}"; do
    r="${f#$root/}"
    [[ "$r" == "$manifest_name" ]] && continue
    (( ${+skip[$r]} )) && continue
    h="$(hash_file "$f")" || h=""
    pairs+=("$r" "$h")
  done
  pairs_to_json "${pairs[@]}"
}

case "$mode" in
# ---- seal -------------------------------------------------------------------
seal)
  repo="" story="" from="" ledger="" verdict="" removes=()
  while (( $# > 0 )); do
    case "$1" in
      --repo) (( $# >= 2 )) && [[ -n "$2" ]] || usage; repo="$2"; shift 2 ;;
      --story) (( $# >= 2 )) || usage; story="$2"; shift 2 ;;
      --from) (( $# >= 2 )) && [[ -n "$2" ]] || usage; from="$2"; shift 2 ;;
      --ledger) (( $# >= 2 )) && [[ -n "$2" ]] || usage; ledger="$2"; shift 2 ;;
      --verdict) (( $# >= 2 )) || usage; verdict="$2"; shift 2 ;;
      --remove) (( $# >= 2 )) || usage; removes+=("$2"); shift 2 ;;
      *) usage ;;
    esac
  done
  [[ -n "$repo" && -n "$from" && -n "$ledger" && "$story" == [1-9][0-9]# && "$verdict" == (written|corrected) ]] || usage
  removes=("${(@u)removes}")
  for r in "${removes[@]}"; do
    is_rel "$r" || usage
  done
  [[ -d "$repo" ]] || die 3 "not a directory: $repo"
  [[ -d "$from" && -r "$from" ]] || die 3 "not a directory: $from"
  m="$repo/$tree/$manifest_name"
  [[ -e "$m" ]] || die 4 "no manifest: $repo has no $tree/$manifest_name"
  files="$(read_manifest "$m")" || exit 3
  pick_hasher

  from="${from:A}"
  sources=("$from"/**/*(DN^/))
  typeset -A incoming
  for f in "${sources[@]}"; do
    r="${f#$from/}"
    [[ -f "$f" && ! -L "$f" ]] || die 3 "cannot seal, not a regular file: $r"
    is_rel "$r" || die 3 "cannot seal this path: $r"
    incoming[$r]="$f"
  done
  (( ${#sources} + ${#removes} > 0 )) || die 3 "nothing to seal: $from holds no file and no --remove was given"
  for r in "${removes[@]}"; do
    (( ${+incoming[$r]} )) && die 3 "cannot both seal and remove: $r"
    [[ "$(print -r -- "$files" | jq -r --arg p "$r" 'has($p)')" == true || -e "$repo/$tree/$r" || -L "$repo/$tree/$r" ]] \
      || die 3 "cannot remove, neither sealed nor present: $r"
  done
  { : >> "$ledger" } 2>/dev/null || die 3 "cannot write: $ledger"

  # one JSON object per manifest change, collected and checked before anything is written
  changes=""
  for r in "${(@ok)incoming}"; do
    h="$(hash_file "${incoming[$r]}")" || die 3 "cannot hash: $r"
    dest="$repo/$tree/$r"
    [[ -d "$dest" && ! -L "$dest" ]] && die 3 "cannot write, a directory is in the way: $tree/$r"
    line="$(print -r -- "$files" | jq -c --arg p "$r" --arg h "$h" '
      if has($p) | not then {path: $p, change: "added", sha256: $h}
      elif .[$p].sha256 != $h then {path: $p, change: "changed", sha256: $h}
      else empty end')" || die 3 "could not build the ledger line for: $r"
    [[ -n "$line" ]] && changes+="$line"$'\n'
  done
  for r in "${(@ok)incoming}"; do
    dest="$repo/$tree/$r"
    mkdir -p -- "${dest:h}" 2>/dev/null || die 3 "cannot create: $tree/${r:h}"
    # a symlink at the destination is replaced, never written through
    [[ -L "$dest" ]] && { rm -f -- "$dest" || die 3 "cannot replace: $tree/$r" }
    cp -- "${incoming[$r]}" "$dest" 2>/dev/null || die 3 "cannot write: $tree/$r"
  done
  for r in "${(@o)removes}"; do
    rm -f -- "$repo/$tree/$r" 2>/dev/null || die 3 "cannot remove: $tree/$r"
    line="$(print -r -- "$files" | jq -c --arg p "$r" 'if has($p) then {path: $p, change: "removed", sha256: null} else empty end')" \
      || die 3 "could not build the ledger line for: $r"
    [[ -n "$line" ]] && changes+="$line"$'\n'
  done

  lines="$(print -rn -- "$changes" | jq -cs --argjson story "$story" --arg v "$verdict" \
    --arg ts "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
    'map({ts: $ts, story: $story, path, change, sha256, verdict: $v})')" || die 3 "could not build the ledger lines"
  tmp="$(mktemp "$repo/$tree/.SEALED.XXXXXX")" || die 3 "cannot write: $m"
  print -r -- "$files" | jq --argjson lines "$lines" --arg s "$schema" '
    reduce $lines[] as $l (.;
      if $l.change == "removed" then del(.[$l.path]) else .[$l.path] = {sha256: $l.sha256, story: $l.story} end)
    | {schema: $s, files: (to_entries | sort_by(.key) | from_entries)}' > "$tmp" \
    || { rm -f -- "$tmp"; die 3 "could not build the manifest" }
  mv -f -- "$tmp" "$m" || { rm -f -- "$tmp"; die 3 "cannot write: $m" }
  print -r -- "$lines" | jq -c '.[]' >> "$ledger" || die 3 "cannot write: $ledger"
  print -r -- "$lines" | jq -r --arg me "$me" '
    "\($me): sealed: \(map(select(.change == "added")) | length) added, "
    + "\(map(select(.change == "changed")) | length) changed, "
    + "\(map(select(.change == "removed")) | length) removed"'
  ;;

# ---- check ------------------------------------------------------------------
check)
  repo="" base="" ledger=""
  while (( $# > 0 )); do
    case "$1" in
      --repo) (( $# >= 2 )) && [[ -n "$2" ]] || usage; repo="$2"; shift 2 ;;
      --base) (( $# >= 2 )) || usage; base="$2"; shift 2 ;;
      --ledger) (( $# >= 2 )) && [[ -n "$2" ]] || usage; ledger="$2"; shift 2 ;;
      *) usage ;;
    esac
  done
  [[ -n "$repo" ]] || usage
  # the run check takes both flags, the integrity check neither
  if [[ -n "$base" || -n "$ledger" ]]; then
    is_sha "$base" && [[ -n "$ledger" ]] || usage
  fi
  [[ -d "$repo" ]] || die 3 "not a directory: $repo"
  m="$repo/$tree/$manifest_name"
  [[ -e "$m" ]] || die 4 "no manifest: $repo has no $tree/$manifest_name"
  files="$(read_manifest "$m")" || exit 3
  pick_hasher
  present="$(scan_tree "$repo" "$files")" || die 3 "could not read: $repo/$tree"
  before='null' lines='[]'
  if [[ -n "$base" ]]; then
    before="$(base_files "$repo" "$base")" || exit 3
    lines="$(read_ledger "$ledger")" || exit 3
  fi
  findings="$(jq -rn --arg me "$me" --argjson m "$files" --argjson p "$present" --argjson b "$before" \
    --argjson l "$lines" "$defs"'
    [ ($p | keys[]) as $k | select($m | has($k) | not) | {path: $k, rule: "unlisted"} ]
    + [ ($m | keys[]) as $k
        | if $p | has($k) | not then {path: $k, rule: "missing"}
          elif $p[$k] != $m[$k].sha256 then {path: $k, rule: "changed"}
          else empty end ]
    + (if $b == null then []
       else [ (($b | keys) + ($m | keys) | unique[]) as $k
              | select($b[$k] != $m[$k]) | select(accounted($l; $k; $m[$k]) | not)
              | {path: $k, rule: "unaccounted"} ]
       end)
    | sort_by(.path, .rule)[] | "\($me): \(.rule): \(.path)"')" || die 3 "could not compare the manifest"
  if [[ -n "$findings" ]]; then
    print -u2 -r -- "$findings"
    exit 1
  fi
  print -r -- "$me: intact"
  ;;

# ---- evidence ---------------------------------------------------------------
evidence)
  ledger=""
  while (( $# > 0 )); do
    case "$1" in
      --ledger) (( $# >= 2 )) && [[ -n "$2" ]] || usage; ledger="$2"; shift 2 ;;
      *) usage ;;
    esac
  done
  [[ -n "$ledger" ]] || usage
  lines="$(read_ledger "$ledger")" || exit 3
  print -r -- "$lines" | jq -r '
    # a path as a table cell: a code span, its pipes escaped for the table
    def cell: gsub("\\|"; "\\|") | if test("`") then "`` \(.) ``" else "`\(.)`" end;
    def hash: if .sha256 == null then "none" else "`\(.sha256[0:12])`" end;
    if length == 0 then empty
    else
      "## Quality evidence",
      "",
      "The acceptance tests under `tests/acceptance/` that the quality agent wrote, corrected or removed in this run,",
      "as `acceptance-seal.zsh seal` recorded them.",
      "",
      "| Path | Change | Story | Verdict | SHA-256 |",
      "| --- | --- | --- | --- | --- |",
      (.[] | "| \(.path | cell) | \(.change) | #\(.story) | \(.verdict) | \(hash) |"),
      "",
      "<!-- quality-evidence/v1: \(tojson | gsub(">"; "\\u003e")) -->"
    end' || die 3 "could not render the evidence"
  ;;

# ---- approval ---------------------------------------------------------------
approval)
  repo="" base="" body=""
  while (( $# > 0 )); do
    case "$1" in
      --repo) (( $# >= 2 )) && [[ -n "$2" ]] || usage; repo="$2"; shift 2 ;;
      --base) (( $# >= 2 )) || usage; base="$2"; shift 2 ;;
      --body-file) (( $# >= 2 )) && [[ -n "$2" ]] || usage; body="$2"; shift 2 ;;
      *) usage ;;
    esac
  done
  [[ -n "$repo" && -n "$body" ]] && is_sha "$base" || usage
  [[ -d "$repo" ]] || die 3 "not a directory: $repo"
  [[ -f "$body" && -r "$body" ]] || die 3 "cannot read: $body"
  m="$repo/$tree/$manifest_name"
  # a PR that deletes the manifest removes every entry its base holds
  files='{}'
  if [[ -e "$m" ]]; then
    files="$(read_manifest "$m")" || exit 3
  fi
  before="$(base_files "$repo" "$base")" || exit 3
  # The evidence is the body's one quality-evidence/v1 line. No such line, two
  # of them, or one that is not an array of ledger lines, is no evidence.
  marks=("${(@f)$(grep -E '^<!-- quality-evidence/v1: .* -->[[:space:]]*$' -- "$body")}")
  marks=("${(@)marks:#}")
  lines='[]'
  if (( ${#marks} == 1 )); then
    mark="${marks[1]%%[[:space:]]#}"
    mark="${mark#"<!-- quality-evidence/v1: "}"
    mark="${mark%" -->"}"
    lines="$(print -r -- "$mark" | jq -ces "$defs"'
      if length == 1 and (.[0] | type == "array" and all(ledger_line)) then .[0] else error("bad evidence") end' \
      2>/dev/null)" || lines='[]'
  fi
  findings="$(jq -rn --arg me "$me" --argjson m "$files" --argjson b "$before" --argjson l "$lines" "$defs"'
    [ ($b | keys[]) as $k | select($b[$k] != $m[$k]) | select(accounted($l; $k; $m[$k]) | not) | $k ]
    | sort[] | "\($me): human-approval: \(.)"')" || die 3 "could not compare the manifest"
  if [[ -n "$findings" ]]; then
    print -u2 -r -- "$findings"
    exit 1
  fi
  print -r -- "$me: no human approval needed"
  ;;
esac
