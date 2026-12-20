#!/usr/bin/env zsh
# Does every component a story changes handle every kind of information its
# Feature touches (#3275)?
#
#   check-story-components.zsh --components <a,b,…> --kinds <K-1,K-2,…> [--repo <dir>]
#
# The contract is ARCHITECTURE.md, *A story's components and its protection
# requirements*. On refine-issue's technical stage a story names the components
# it changes, and its Feature's definition names the kinds of information the
# Feature touches. A component handles a kind when its contribution in the
# protection-needs assessment lists that kind in `handles`. A component that is
# not an active component of the assessment handles nothing.
#
# The kinds are checked first by `check-feature-kinds.zsh --kinds`, beside this
# script, so the scheme and the assessment are found and validated exactly as
# there, and every exit of that check other than 0 is relayed as this script's
# exit, its stderr included. The assessment is then found with
# `resolve-product-doc.zsh`, also beside this script.
#
# Exit codes:
#   0 every named component handles every named kind
#     (stdout: `story-components: handled: <components>`)
#   1 a named component does not handle a named kind (stderr: one line
#     `<component> does not handle <kind>` per pair, and one line naming each
#     component that is not an active component of the assessment), or
#     check-feature-kinds.zsh's exit 1: an unknown or retired kind
#   2 usage error, or a check that cannot complete
#   3 no scheme found: nothing here is active, and the caller skips the check
#   4 a declared submodule is not initialised
#   5 no assessment found
#   6 the assessment is stale
#   7 the assessment is invalid

emulate -L zsh
setopt extended_glob
set -uo pipefail

local me="${0:t}"
local here="${0:A:h}"

usage() {
  print -r -- "usage: $me --components <a,b,…> --kinds <K-1,K-2,…> [--repo <dir>]" >&2
  exit 2
}

# split_list <flag> <value> — the comma-separated entries, trimmed and
# de-duplicated, one per line; an empty entry is a usage error
split_list() {
  local -a out=()
  local e
  for e in "${(@s:,:)2}"; do
    e="${${e##[[:space:]]#}%%[[:space:]]#}"
    [[ -n "$e" ]] || { print -r -- "$me: $1 holds an empty entry: $2" >&2; usage; }
    (( ${out[(Ie)$e]} )) || out+=( "$e" )
  done
  print -rl -- "${out[@]}"
}

local repo="$PWD" comps_arg="" kinds_arg=""
local -i have_comps=0 have_kinds=0 have_repo=0
while (( $# > 0 )); do
  case "$1" in
    -h|--help)
      print -r -- "usage: $me --components <a,b,…> --kinds <K-1,K-2,…> [--repo <dir>]"
      exit 0 ;;
    --components)
      (( $# >= 2 )) && [[ -n "$2" && "$2" != -* ]] || { print -r -- "$me: --components needs a value" >&2; usage; }
      (( have_comps == 0 )) || { print -r -- "$me: --components given more than once" >&2; usage; }
      comps_arg="$2"; have_comps=1; shift 2 ;;
    --kinds)
      (( $# >= 2 )) && [[ -n "$2" && "$2" != -* ]] || { print -r -- "$me: --kinds needs a value" >&2; usage; }
      (( have_kinds == 0 )) || { print -r -- "$me: --kinds given more than once" >&2; usage; }
      kinds_arg="$2"; have_kinds=1; shift 2 ;;
    --repo)
      (( $# >= 2 )) && [[ -n "$2" ]] || { print -r -- "$me: --repo needs a value" >&2; usage; }
      (( have_repo == 0 )) || { print -r -- "$me: --repo given more than once" >&2; usage; }
      repo="$2"; have_repo=1; shift 2 ;;
    *) print -r -- "$me: unknown argument: $1" >&2; usage ;;
  esac
done
(( have_comps )) || { print -r -- "$me: --components is required" >&2; usage; }
(( have_kinds )) || { print -r -- "$me: --kinds is required" >&2; usage; }
[[ -d "$repo" ]] || { print -r -- "$me: --repo is not a directory: $repo" >&2; usage; }
repo="${repo:A}"

local -a comps kinds
comps=( "${(@f)$(split_list --components "$comps_arg")}" ) || exit 2
kinds=( "${(@f)$(split_list --kinds "$kinds_arg")}" ) || exit 2

command -v jq >/dev/null 2>&1 || { print -r -- "$me: jq is not on PATH" >&2; exit 2; }
local kinds_check="$here/check-feature-kinds.zsh" lookup="$here/resolve-product-doc.zsh"
local s
for s in "$kinds_check" "$lookup"; do
  [[ -r "$s" ]] || { print -r -- "$me: a sibling script is missing: $s" >&2; exit 2; }
done

# The kinds, the scheme and the assessment: check-feature-kinds.zsh decides, and
# its verdict other than 0 is this script's.
local kerr
local -i krc=0
kerr="$(zsh "$kinds_check" --kinds "${(j:,:)kinds}" --repo "$repo" 2>&1 >/dev/null)" || krc=$?
if (( krc != 0 )); then
  print -r -- "$kerr" >&2
  exit $krc
fi

local found
local -i lrc=0
found="$(zsh "$lookup" --repo "$repo" docs/product/protection-needs.md 2>&1)" || lrc=$?
(( lrc == 0 )) || { print -r -- "$me: the assessment lookup failed (exit $lrc): $found" >&2; exit 2; }
local assessment="${found%%$'\t'*}"

# The assessment's block: the first fenced json object after the prose, as the
# validator reads it.
local block
block="$(tr -d '\r' < "$assessment" | awk '
    /^[[:space:]]*<!-- protection-needs:prose:end -->[[:space:]]*$/ { p = 1; next }
    p && !f && /^[[:space:]]*```json[[:space:]]*$/ { f = 1; next }
    f && /^[[:space:]]*```[[:space:]]*$/ { f = 0; p = 0 }
    f' | jq -c '.')" || { print -r -- "$me: jq failed reading the block of $assessment" >&2; exit 2; }

local comps_json kinds_json bad
comps_json="$(print -rl -- "${comps[@]}" | jq -R . | jq -cs '.')"
kinds_json="$(print -rl -- "${kinds[@]}" | jq -R . | jq -cs '.')"
bad="$(jq -r --argjson want "$comps_json" --argjson kinds "$kinds_json" --arg a "$assessment" '
    ([.components[] | {(.id): .status}] | add // {}) as $status
    | ([.contributions[] | {(.component): (.handles // [])}] | add // {}) as $handles
    | $want[] as $c
    | if $status[$c] != "active"
      then "story-components: unknown: \($c) is not an active component of \($a)"
      else ($kinds[] | select(. as $k | ($handles[$c] // []) | index([$k]) | not) | "\($c) does not handle \(.)")
      end' <<<"$block")" || { print -r -- "$me: jq failed reading the contributions of $assessment" >&2; exit 2; }
if [[ -n "$bad" ]]; then
  print -r -- "$bad" >&2
  print -r -- "story-components: a component would handle a kind the assessment does not list for it; run" \
    "/product:assess-protection-needs" >&2
  exit 1
fi
print -r -- "story-components: handled: ${(j:, :)comps}"
exit 0
