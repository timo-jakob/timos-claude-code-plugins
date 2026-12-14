#!/usr/bin/env zsh
# The product gate's content digest of one Feature definition (#3599).
#
#   definition-digest.zsh <definition.md>
#
# The contract is ARCHITECTURE.md, *The gate and Defined*. `gate.sha256` binds a
# gate verdict to the content it judged: the prose between the
# `feature-definition` sentinels and the json block with `gate` set to null.
# This script is that digest's one recipe. The gate stamp
# (`stamp-definition-gate.zsh`) writes what it prints, and the Defined check
# (`feature-defined.zsh`) compares what it prints with the stamped value, so the
# two can never compute it differently.
#
# The recipe:
#   1. the prose region: the lines strictly between the two sentinels, CRs
#      removed;
#   2. the block: the first fenced `json` object after the end sentinel,
#      rewritten as `jq -cS '.gate = null'` (compact, keys sorted), so the
#      block's layout, its key order and its gate section never move the digest;
#   3. the prose region, then one line holding that compact block, hashed by
#      `prose-hash.zsh` (beside this script), which normalises line endings,
#      trailing whitespace and the blank lines at either end.
#
# It judges nothing: run it on a file `validate-feature-definition.zsh` passed.
# A file whose sentinels or json block cannot be found is exit 1.
#
# Exit codes:
#   0 the digest, 64 lowercase hex digits, on stdout
#   1 no prose region or no json object in the file
#   2 usage error, an unreadable file, or jq or a sibling script missing

emulate -L zsh
set -uo pipefail

local me="${0:t}"
local here="${0:A:h}"

usage() {
  print -r -- "usage: $me <definition.md>" >&2
  exit 2
}

local file=""
local -i have_file=0
while (( $# > 0 )); do
  case "$1" in
    -h|--help)
      print -r -- "usage: $me <definition.md>"
      exit 0 ;;
    --) shift
        (( $# == 1 && have_file == 0 )) || usage
        file="$1"; have_file=1; shift ;;
    -*) print -r -- "$me: unknown flag: $1" >&2; usage ;;
    *)
      (( have_file == 0 )) || { print -r -- "$me: more than one definition given" >&2; usage; }
      file="$1"; have_file=1; shift ;;
  esac
done
(( have_file == 1 )) && [[ -n "$file" ]] || { print -r -- "$me: a definition file is required" >&2; usage; }
[[ -f "$file" && -r "$file" ]] || { print -r -- "$me: cannot read: $file" >&2; exit 2; }
command -v jq >/dev/null 2>&1 || { print -r -- "$me: jq is not on PATH" >&2; exit 2; }
local hasher="$here/prose-hash.zsh"
[[ -r "$hasher" ]] || { print -r -- "$me: prose-hash.zsh is missing in $here" >&2; exit 2; }

# The same layout reading as the validator: a sentinel or a fence line may
# carry trailing whitespace, a fence line leading whitespace too.
local prose block
prose="$(tr -d '\r' < "$file" | awk '
  { line = $0; sub(/[[:space:]]+$/, "", line) }
  line == "<!-- feature-definition:prose:end -->" { exit }
  inside { print }
  line == "<!-- feature-definition:prose:start -->" { inside = 1 }')"
block="$(tr -d '\r' < "$file" | awk '
  { line = $0; sub(/[[:space:]]+$/, "", line); sub(/^[[:space:]]+/, "", line) }
  !after && line == "<!-- feature-definition:prose:end -->" { after = 1; next }
  after && !inside && line == "```json" { inside = 1; next }
  inside && line == "```" { exit }
  inside { print }')"

grep -qx -- '<!-- feature-definition:prose:start -->[[:space:]]*' < <(tr -d '\r' < "$file") \
  || { print -r -- "$me: no feature-definition prose region in $file" >&2; exit 1; }

local compact
compact="$(print -r -- "$block" | jq -cS -s \
  'if length == 1 and (.[0] | type) == "object" then .[0] | .gate = null else error("not one object") end' \
  2>/dev/null)" && [[ -n "$compact" ]] \
  || { print -r -- "$me: no json object follows the prose in $file" >&2; exit 1; }

local digest
digest="$(print -r -- "$prose"$'\n'"$compact" | zsh "$hasher")" \
  || { print -r -- "$me: prose-hash.zsh failed" >&2; exit 2; }
print -r -- "$digest"
