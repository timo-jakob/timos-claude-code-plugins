#!/usr/bin/env zsh
# Does the protection-needs assessment know the kinds of information a Feature
# touches (#3274)?
#
#   check-feature-kinds.zsh (--kinds <K-1,K-2,…> | --none) [--repo <dir>]
#
# The contract is ARCHITECTURE.md, *A Feature's kinds and the product's rating*.
# A Feature defined in a repo with a protection scheme says which kinds of
# information it touches, by the assessment's kind ids, or says explicitly that
# it touches none. Saying nothing is not allowed: neither flag is a usage error.
#
# The scheme is the product-document lookup's answer for
# docs/product/protection-scheme.yaml and the assessment its answer for
# docs/product/protection-needs.md, both from --repo (default: the current
# directory); either may live in a linked submodule. The assessment must pass
# `validate-protection-needs.zsh` against that scheme and be current. `--none`
# needs the same valid, current assessment, since the definition records the
# product's rating beside it. A kind passes when it is an `active` kind of the
# assessment; an unknown or a `retired` one does not.
#
# The lookup is `resolve-product-doc.zsh` and the validator
# `validate-protection-needs.zsh`, both beside this script.
#
# Exit codes:
#   0 every kind is an active kind of the assessment, or --none was given
#     (stdout: `feature-kinds: known: <ids>` or `feature-kinds: none`)
#   1 an unknown or retired kind (stderr: one line naming each)
#   2 usage error, or a check that cannot complete (jq missing, a sibling script
#     missing, a lookup that fails internally, an invalid scheme)
#   3 no scheme found: nothing here is active, and the caller skips the check
#   4 a declared submodule is not initialised (stderr names
#     `git submodule update --init`)
#   5 no assessment found
#   6 the assessment is stale: it records another scheme version
#   7 the assessment is invalid (the validator's lines are relayed)

emulate -L zsh
setopt extended_glob
set -uo pipefail

local me="${0:t}"
local here="${0:A:h}"

usage() {
  print -r -- "usage: $me (--kinds <K-1,K-2,…> | --none) [--repo <dir>]" >&2
  exit 2
}

local repo="$PWD" kinds_arg=""
local -i have_kinds=0 have_none=0 have_repo=0
while (( $# > 0 )); do
  case "$1" in
    -h|--help)
      print -r -- "usage: $me (--kinds <K-1,K-2,…> | --none) [--repo <dir>]"
      exit 0 ;;
    --kinds)
      (( $# >= 2 )) && [[ -n "$2" && "$2" != -* ]] || { print -r -- "$me: --kinds needs a value" >&2; usage; }
      (( have_kinds == 0 )) || { print -r -- "$me: --kinds given more than once" >&2; usage; }
      kinds_arg="$2"; have_kinds=1; shift 2 ;;
    --none) have_none=1; shift ;;
    --repo)
      (( $# >= 2 )) && [[ -n "$2" ]] || { print -r -- "$me: --repo needs a value" >&2; usage; }
      (( have_repo == 0 )) || { print -r -- "$me: --repo given more than once" >&2; usage; }
      repo="$2"; have_repo=1; shift 2 ;;
    *) print -r -- "$me: unknown argument: $1" >&2; usage ;;
  esac
done
if (( have_kinds + have_none == 0 )); then
  print -r -- "$me: say which kinds of information the Feature touches (--kinds), or that it touches none" \
    "(--none); saying nothing is not allowed" >&2
  usage
fi
(( have_kinds + have_none == 1 )) || { print -r -- "$me: --kinds and --none exclude each other" >&2; usage; }
[[ -d "$repo" ]] || { print -r -- "$me: --repo is not a directory: $repo" >&2; usage; }
repo="${repo:A}"

local -a kinds=()
if (( have_kinds )); then
  local k
  for k in "${(@s:,:)kinds_arg}"; do
    k="${${k##[[:space:]]#}%%[[:space:]]#}"
    [[ -n "$k" ]] || { print -r -- "$me: --kinds holds an empty entry: $kinds_arg" >&2; usage; }
    (( ${kinds[(Ie)$k]} )) || kinds+=( "$k" )
  done
fi

command -v jq >/dev/null 2>&1 || { print -r -- "$me: jq is not on PATH" >&2; exit 2; }
local lookup="$here/resolve-product-doc.zsh" validator="$here/validate-protection-needs.zsh"
local s
for s in "$lookup" "$validator"; do
  [[ -r "$s" ]] || { print -r -- "$me: a sibling script is missing: $s" >&2; exit 2; }
done

# find <relative path> <what> — the lookup's absolute path on stdout, or this
# script's exit for what the lookup answered
find_doc() {
  local out
  local -i rc=0
  out="$(zsh "$lookup" --repo "$repo" "$1" 2>&1)" || rc=$?
  case $rc in
    0) print -r -- "${out%%$'\t'*}"; return 0 ;;
    3) if [[ "$2" == scheme ]]; then
         print -r -- "feature-kinds: no scheme: $1 is in neither $repo nor a linked submodule; the check is" \
           "inactive" >&2
         exit 3
       fi
       print -r -- "feature-kinds: no assessment: $1 is in neither $repo nor a linked submodule; run" \
         "/product:assess-protection-needs" >&2
       exit 5 ;;
    4) print -r -- "feature-kinds: the $2 cannot be looked up: a declared submodule is not initialised" >&2
       print -r -- "$out" >&2
       exit 4 ;;
    *) print -r -- "$me: the $2 lookup failed (exit $rc): $out" >&2; exit 2 ;;
  esac
}

local scheme assessment
scheme="$(find_doc docs/product/protection-scheme.yaml scheme)" || exit $?
assessment="$(find_doc docs/product/protection-needs.md assessment)" || exit $?

local verr
local -i vrc=0
verr="$(zsh "$validator" --scheme "$scheme" "$assessment" 2>&1 >/dev/null)" || vrc=$?
case $vrc in
  0) ;;
  1) print -r -- "feature-kinds: invalid assessment: $assessment fails its validator; run" \
       "/product:assess-protection-needs" >&2
     print -r -- "$verr" >&2
     exit 7 ;;
  6) print -r -- "feature-kinds: stale assessment: $assessment; run /product:assess-protection-needs" >&2
     print -r -- "$verr" >&2
     exit 6 ;;
  *) print -r -- "$me: the assessment $assessment could not be checked (exit $vrc): $verr" >&2
     exit 2 ;;
esac

if (( have_none )); then
  print -r -- "feature-kinds: none"
  exit 0
fi

# The assessment's kinds, as `<id>\t<status>` lines, from its block: the first
# fenced json object after the prose, as the validator reads it.
local listed
listed="$(tr -d '\r' < "$assessment" | awk '
    /^[[:space:]]*<!-- protection-needs:prose:end -->[[:space:]]*$/ { p = 1; next }
    p && !f && /^[[:space:]]*```json[[:space:]]*$/ { f = 1; next }
    f && /^[[:space:]]*```[[:space:]]*$/ { f = 0; p = 0 }
    f' | jq -r '.kinds[] | "\(.id)\t\(.status)"')" \
  || { print -r -- "$me: jq failed reading the kinds of $assessment" >&2; exit 2; }
local -A status_of=()
local line
for line in "${(@f)listed}"; do
  [[ -n "$line" ]] && status_of[${line%%$'\t'*}]="${line#*$'\t'}"
done

local -a bad=()
for k in "${kinds[@]}"; do
  case "${status_of[$k]-}" in
    active) ;;
    retired) bad+=( "feature-kinds: retired: $k is a retired kind of $assessment" ) ;;
    *) bad+=( "feature-kinds: unknown: $k is not a kind of $assessment" ) ;;
  esac
done
if (( ${#bad} > 0 )); then
  print -rl -- "${bad[@]}" >&2
  print -r -- "feature-kinds: the assessment does not know every kind; run /product:assess-protection-needs" >&2
  exit 1
fi
print -r -- "feature-kinds: known: ${(j:, :)kinds}"
exit 0
