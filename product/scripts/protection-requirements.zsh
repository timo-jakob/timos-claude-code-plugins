#!/usr/bin/env zsh
# What does the product's protection rating ask of a piece of work (#3274)?
#
#   protection-requirements.zsh [--components <a,b,…>] [--repo <dir>]
#
# The contract is ARCHITECTURE.md, *A Feature's kinds and the product's rating*.
# It prints one JSON object read from the protection-needs assessment and the
# scheme it is rated on:
#
#   { "assessment": { "path", "prose_sha256", "scheme_version" },
#     "classes": [ { "class", "name", "level", "level_name", "requirement",
#                    "damage_up_to", "tolerates", "target" } ] }
#
# `path` is the assessment's path relative to --repo. The classes come in the
# scheme's order; `level` is the product's rating in that class, `level_name`
# the scheme's name for it, `damage_up_to` and `tolerates` the scheme's guide
# values for that class at that level, and `target` the value the assessment's
# decided target for the class holds, or null.
#
# `requirement` is `meet`, `must-not-worsen` or `none`. Without --components the
# work is the whole product and every class is `meet`. With it, per class the
# strongest contribution among the named components decides: `breaks` gives
# `meet`, `degrades` gives `must-not-worsen`, and `none` gives `none`. A named
# component must be an active component of the assessment.
#
# The scheme and the assessment are found and checked exactly as
# `check-feature-kinds.zsh` finds and checks them: the product-document lookup
# from --repo (default: the current directory), then
# `validate-protection-needs.zsh` against that scheme. Both are beside this
# script.
#
# Exit codes:
#   0 printed
#   1 an unknown or retired component (stderr: one line naming each)
#   2 usage error, or a check that cannot complete (jq or yq missing, a sibling
#     script missing, a lookup that fails internally, an invalid scheme)
#   3 no scheme found: nothing here is active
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
  print -r -- "usage: $me [--components <a,b,…>] [--repo <dir>]" >&2
  exit 2
}

local repo="$PWD" comps_arg=""
local -i have_comps=0 have_repo=0
while (( $# > 0 )); do
  case "$1" in
    -h|--help)
      print -r -- "usage: $me [--components <a,b,…>] [--repo <dir>]"
      exit 0 ;;
    --components)
      (( $# >= 2 )) && [[ -n "$2" && "$2" != -* ]] || { print -r -- "$me: --components needs a value" >&2; usage; }
      (( have_comps == 0 )) || { print -r -- "$me: --components given more than once" >&2; usage; }
      comps_arg="$2"; have_comps=1; shift 2 ;;
    --repo)
      (( $# >= 2 )) && [[ -n "$2" ]] || { print -r -- "$me: --repo needs a value" >&2; usage; }
      (( have_repo == 0 )) || { print -r -- "$me: --repo given more than once" >&2; usage; }
      repo="$2"; have_repo=1; shift 2 ;;
    *) print -r -- "$me: unknown argument: $1" >&2; usage ;;
  esac
done
[[ -d "$repo" ]] || { print -r -- "$me: --repo is not a directory: $repo" >&2; usage; }
repo="${repo:A}"

local -a comps=()
if (( have_comps )); then
  local c
  for c in "${(@s:,:)comps_arg}"; do
    c="${${c##[[:space:]]#}%%[[:space:]]#}"
    [[ -n "$c" ]] || { print -r -- "$me: --components holds an empty entry: $comps_arg" >&2; usage; }
    (( ${comps[(Ie)$c]} )) || comps+=( "$c" )
  done
fi

command -v jq >/dev/null 2>&1 || { print -r -- "$me: jq is not on PATH" >&2; exit 2; }
local lookup="$here/resolve-product-doc.zsh" validator="$here/validate-protection-needs.zsh"
local s
for s in "$lookup" "$validator"; do
  [[ -r "$s" ]] || { print -r -- "$me: a sibling script is missing: $s" >&2; exit 2; }
done

# find_doc <relative path> <what> — the lookup's absolute path on stdout, or
# this script's exit for what the lookup answered
find_doc() {
  local out
  local -i rc=0
  out="$(zsh "$lookup" --repo "$repo" "$1" 2>&1)" || rc=$?
  case $rc in
    0) print -r -- "${out%%$'\t'*}"; return 0 ;;
    3) if [[ "$2" == scheme ]]; then
         print -r -- "protection-requirements: no scheme: $1 is in neither $repo nor a linked submodule;" \
           "nothing here is active" >&2
         exit 3
       fi
       print -r -- "protection-requirements: no assessment: $1 is in neither $repo nor a linked submodule;" \
         "run /product:assess-protection-needs" >&2
       exit 5 ;;
    4) print -r -- "protection-requirements: the $2 cannot be looked up: a declared submodule is not initialised" >&2
       print -r -- "$out" >&2
       exit 4 ;;
    *) print -r -- "$me: the $2 lookup failed (exit $rc): $out" >&2; exit 2 ;;
  esac
}

local scheme assessment
scheme="$(find_doc docs/product/protection-scheme.yaml scheme)" || exit $?
# yq is asked for only once a scheme is found: no scheme is exit 3 without it
command -v yq >/dev/null 2>&1 || { print -r -- "$me: yq is not on PATH" >&2; exit 2; }
assessment="$(find_doc docs/product/protection-needs.md assessment)" || exit $?

local verr
local -i vrc=0
verr="$(zsh "$validator" --scheme "$scheme" "$assessment" 2>&1 >/dev/null)" || vrc=$?
case $vrc in
  0) ;;
  1) print -r -- "protection-requirements: invalid assessment: $assessment fails its validator; run" \
       "/product:assess-protection-needs" >&2
     print -r -- "$verr" >&2
     exit 7 ;;
  6) print -r -- "protection-requirements: stale assessment: $assessment; run /product:assess-protection-needs" >&2
     print -r -- "$verr" >&2
     exit 6 ;;
  *) print -r -- "$me: the assessment $assessment could not be checked (exit $vrc): $verr" >&2
     exit 2 ;;
esac

# The assessment's block: the first fenced json object after the prose, as the
# validator reads it. The validator has passed it, so its shape holds.
local block scheme_json
block="$(tr -d '\r' < "$assessment" | awk '
    /^[[:space:]]*<!-- protection-needs:prose:end -->[[:space:]]*$/ { p = 1; next }
    p && !f && /^[[:space:]]*```json[[:space:]]*$/ { f = 1; next }
    f && /^[[:space:]]*```[[:space:]]*$/ { f = 0; p = 0 }
    f' | jq -c '.')" || { print -r -- "$me: jq failed reading the block of $assessment" >&2; exit 2; }
scheme_json="$(yq -o=json '.' -- "$scheme" 2>/dev/null | jq -c '.')" \
  || { print -r -- "$me: yq failed reading the scheme $scheme" >&2; exit 2; }

local comps_json
comps_json="$(print -rl -- "${comps[@]}" | jq -R . | jq -cs 'map(select(length > 0))')"

if (( have_comps )); then
  local bad
  bad="$(jq -r --argjson want "$comps_json" '
      [.components[] | {(.id): .status}] | add // {} | . as $st
      | $want[] | if $st[.] == "active" then empty
                  elif $st[.] == "retired" then "protection-requirements: retired component: \(.) is retired"
                  else "protection-requirements: unknown component: \(.) is not a component of the assessment" end
    ' <<<"$block")" || { print -r -- "$me: jq failed reading the components" >&2; exit 2; }
  if [[ -n "$bad" ]]; then
    print -r -- "$bad" >&2
    exit 1
  fi
fi

local rel="${assessment#$repo/}"
jq -n --argjson a "$block" --argjson s "$scheme_json" --argjson want "$comps_json" \
  --argjson whole "$(( have_comps ? 0 : 1 ))" --arg path "$rel" '
  ([$s.levels[] | {(.id): .name}] | add) as $names
  | def strongest($c):
      [$a.contributions[] | select(.component as $x | $want | index([$x]))
       | .classes[$c].contribution] as $got
      | if ($got | index(["breaks"])) then "meet"
        elif ($got | index(["degrades"])) then "must-not-worsen"
        else "none" end;
  {
    assessment: {
      path: $path,
      prose_sha256: $a.provenance.prose_sha256,
      scheme_version: ($a.scheme.version // null)
    },
    classes: [ $s.classes[] | . as $cl | $a.rating[$cl.id].level as $l | {
      class: $cl.id,
      name: $cl.name,
      level: $l,
      level_name: $names[$l],
      requirement: (if $whole == 1 then "meet" else strongest($cl.id) end),
      damage_up_to: ($cl.levels[$l].damage_up_to // null),
      tolerates: ($cl.levels[$l].tolerates // null),
      target: ([$a.targets[] | select(.class == $cl.id) | .value] | first // null)
    } ]
  }' || { print -r -- "$me: jq failed building the requirements" >&2; exit 2; }
