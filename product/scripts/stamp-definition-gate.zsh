#!/usr/bin/env zsh
# Stamp the product gate's verdict into a Feature definition (#3599).
#
#   stamp-definition-gate.zsh --file <definition.md> --verdict-file <verdict.json>
#
# The contract is ARCHITECTURE.md, *The gate and Defined*. The `definition-gate`
# agent judges a definition and writes nothing; this script is the one writer of
# its `gate` section. It reads the agent's verdict JSON
# (`{ verdict, findings, summary }`) and sets
#
#   "gate": { "verdict", "sha256", "charter_version", "judged_at" }
#
# where `sha256` is `definition-digest.zsh`'s digest of the definition (the
# prose and the block with `gate` null), `charter_version` is the charter's
# `provenance.prose_sha256` — the charter found as the validator finds it — and
# `judged_at` is now, in UTC.
#
# Only the json block between its fences is rewritten (pretty-printed by jq);
# every other line of the file is kept byte for byte. The file is validated
# first and the stamped result again before it replaces the original, so an
# invalid definition is never stamped and a stamp that would not validate is
# never written.
#
# Exit codes:
#   0 stamped        (stdout: `definition-gate: stamped <verdict> <sha256>`)
#   2 usage error, an unreadable file or verdict, a verdict that is not
#     `defined` or `needs-work` or whose `findings` contradict it, or a check that cannot complete (jq or a
#     sibling script missing, a validator that cannot complete, a charter with
#     no readable prose digest) — nothing written
#   3 the definition fails `validate-feature-definition.zsh` (its violations
#     are relayed on stderr) — nothing written, the file byte-identical

emulate -L zsh
setopt extended_glob
set -uo pipefail

local me="${0:t}"
local here="${0:A:h}"

usage() {
  print -r -- "usage: $me --file <definition.md> --verdict-file <verdict.json>" >&2
  exit 2
}

local file="" verdict_file=""
while (( $# > 0 )); do
  case "$1" in
    --file|--verdict-file)
      (( $# >= 2 )) && [[ -n "$2" ]] || { print -r -- "$me: $1 needs a value" >&2; usage; }
      if [[ "$1" == --file ]]; then file="$2"; else verdict_file="$2"; fi
      shift 2 ;;
    -h|--help)
      print -r -- "usage: $me --file <definition.md> --verdict-file <verdict.json>"
      exit 0 ;;
    *) print -r -- "$me: unknown argument: $1" >&2; usage ;;
  esac
done
[[ -n "$file" ]] || { print -r -- "$me: --file is required" >&2; usage; }
[[ -n "$verdict_file" ]] || { print -r -- "$me: --verdict-file is required" >&2; usage; }
[[ -f "$file" && -r "$file" && -w "$file" ]] || { print -r -- "$me: cannot read and write: $file" >&2; exit 2; }
[[ -f "$verdict_file" && -r "$verdict_file" ]] || { print -r -- "$me: cannot read: $verdict_file" >&2; exit 2; }

command -v jq >/dev/null 2>&1 || { print -r -- "$me: jq is not on PATH" >&2; exit 2; }
local validator="$here/validate-feature-definition.zsh" digester="$here/definition-digest.zsh"
local lookup="$here/resolve-product-doc.zsh"
[[ -r "$validator" && -r "$digester" && -r "$lookup" ]] \
  || { print -r -- "$me: a sibling script is missing in $here" >&2; exit 2; }

local verdict
verdict="$(jq -r '
  if type == "object" and (.verdict | IN("defined", "needs-work")) and (.findings | type == "array")
     and ((.verdict == "defined") == (.findings | length == 0))
  then .verdict else empty end' "$verdict_file" 2>/dev/null)"
[[ -n "$verdict" ]] \
  || { print -r -- "$me: $verdict_file is not a gate verdict: .verdict must be defined or needs-work, and .findings an array that is empty exactly when it is defined" >&2; exit 2; }

file="${file:A}"

# validate <path> — the validator's exit status; its stderr is relayed
validate() { zsh "$validator" "$1" >/dev/null; }

local -i rc=0
validate "$file" || rc=$?
case $rc in
  0) ;;
  1) print -r -- "$me: $file is not a valid feature definition; nothing stamped" >&2; exit 3 ;;
  *) print -r -- "$me: the validator could not complete (exit $rc); nothing stamped" >&2; exit 2 ;;
esac

# The charter, found as the validator finds it: in the definition's git work
# tree, or the current directory outside git.
local root=""
if command -v git >/dev/null 2>&1 && root="$(git -C "${file:h}" rev-parse --show-toplevel 2>/dev/null)" \
   && [[ -n "$root" ]]; then
  root="${root:A}"
else
  root="${PWD:A}"
fi
local found charter
rc=0
found="$(zsh "$lookup" --repo "$root" docs/product/charter.md 2>/dev/null)" || rc=$?
(( rc == 0 )) || { print -r -- "$me: the charter lookup failed (exit $rc); nothing stamped" >&2; exit 2; }
charter="${found%%$'\t'*}"

local charter_version
charter_version="$(tr -d '\r' < "$charter" | awk '
    { line = $0; sub(/[[:space:]]+$/, "", line); sub(/^[[:space:]]+/, "", line) }
    !after && line == "<!-- charter:prose:end -->" { after = 1; next }
    after && !inside && line == "```json" { inside = 1; next }
    inside && line == "```" { exit }
    inside { print }' \
  | jq -r '.provenance.prose_sha256? // empty | select(type == "string" and test("^[0-9a-f]{64}\\z"))' 2>/dev/null)"
[[ -n "$charter_version" ]] \
  || { print -r -- "$me: the charter $charter has no readable provenance.prose_sha256; nothing stamped" >&2; exit 2; }

local digest
rc=0
digest="$(zsh "$digester" "$file")" || rc=$?
(( rc == 0 )) || { print -r -- "$me: definition-digest.zsh failed (exit $rc); nothing stamped" >&2; exit 2; }

local judged_at
judged_at="$(date -u +%Y-%m-%dT%H:%M:%SZ)"

# The json block's line span: the first ```json fence after the end sentinel
# and the ``` that closes it, read as the validator reads them.
local span
span="$(tr -d '\r' < "$file" | awk '
  { line = $0; sub(/[[:space:]]+$/, "", line); sub(/^[[:space:]]+/, "", line) }
  !after && line == "<!-- feature-definition:prose:end -->" { after = 1; next }
  after && !fo && line == "```json" { fo = NR; next }
  fo && line == "```" { print fo, NR; exit }')"
local -i open=${span%% *} close=${span##* }
(( open > 0 && close > open )) || { print -r -- "$me: cannot find the json block in $file" >&2; exit 2; }

local tmpdir
tmpdir="$(mktemp -d "${TMPDIR:-/tmp}/stamp-definition-gate.XXXXXX")" \
  || { print -r -- "$me: mktemp failed" >&2; exit 2; }
trap 'rm -rf -- "$tmpdir"' EXIT

local newblock="$tmpdir/block.json"
tr -d '\r' < "$file" | sed -n "$(( open + 1 )),$(( close - 1 ))p" \
  | jq --indent 2 --arg v "$verdict" --arg s "$digest" --arg c "$charter_version" --arg j "$judged_at" \
      '.gate = { verdict: $v, sha256: $s, charter_version: $c, judged_at: $j }' > "$newblock" 2>/dev/null \
  || { print -r -- "$me: jq could not rewrite the json block; nothing stamped" >&2; exit 2; }

# Lines outside the block stay byte for byte; the stamped copy sits beside the
# original, in the same directory, so the validator reads the same repo and the
# same issue directory, and so the final mv is a rename on one filesystem.
local staged="${file:h}/.${file:t}.stamp.$$"
awk -v o="$open" -v c="$close" -v bf="$newblock" '
  NR == o { print; while ((getline l < bf) > 0) print l; next }
  NR > o && NR < c { next }
  { print }' "$file" > "$staged" \
  || { rm -f -- "$staged"; print -r -- "$me: cannot write $staged; nothing stamped" >&2; exit 2; }

rc=0
validate "$staged" || rc=$?
if (( rc != 0 )); then
  rm -f -- "$staged"
  print -r -- "$me: the stamped definition does not validate (exit $rc); nothing stamped" >&2
  exit 2
fi
mv -f -- "$staged" "$file" || { rm -f -- "$staged"; print -r -- "$me: cannot replace $file" >&2; exit 2; }

print -r -- "definition-gate: stamped $verdict $digest"
exit 0
