#!/usr/bin/env zsh
# Does a protection scheme keep to `protection-scheme/v1` (#3270)?
#
#   validate-protection-scheme.zsh <scheme.yaml>
#
# The contract is ARCHITECTURE.md, *Protection scheme (`protection-scheme/v1`)*.
# The scheme is the owner's scale: ordered levels, and per class and level the
# criteria, an upper damage bound and a tolerable duration. This script accepts
# only a scale whose levels neither overlap nor leave a hole. It hard-codes no
# class, no level name and no level count: all of them come from the file.
#
# Every violation is reported, not only the first: one stderr line each,
#   protection-scheme: <rule>: <detail>
# where <rule> is one of schema, duplicate-id, missing-level-entry,
# damage-not-increasing, top-level-bounded, duration-not-stricter,
# guide-without-duration, bad-duration, bad-amount.
#
# Durations are read by `duration-seconds.zsh`, beside this script.
#
# An amount is a YAML integer: `250.000` and `1e4` are whole-valued, but YAML
# reads them as floats, so each is a bad-amount.
#
# Exit codes:
#   0 valid      (stdout: `protection-scheme: valid`)
#   1 invalid    (stderr: one line per violation; a file that does not parse
#                 as YAML is a `schema` violation)
#   2 usage error, an unreadable file, or a check that cannot complete (yq,
#     jq or the sibling script missing) — none of which is a verdict on the
#     scheme

emulate -L zsh
setopt extended_glob
set -uo pipefail

local me="${0:t}"
local here="${0:A:h}"

usage() {
  print -r -- "usage: $me <scheme.yaml>" >&2
  exit 2
}

local file=""
local -i have_file=0
while (( $# > 0 )); do
  case "$1" in
    -h|--help)
      print -r -- "usage: $me <scheme.yaml>"
      exit 0 ;;
    --) shift
        (( $# == 1 && have_file == 0 )) || usage
        file="$1"; have_file=1; shift ;;
    -*) print -r -- "$me: unknown flag: $1" >&2; usage ;;
    *)
      (( have_file == 0 )) || { print -r -- "$me: more than one scheme given" >&2; usage; }
      file="$1"; have_file=1; shift ;;
  esac
done
(( have_file == 1 )) && [[ -n "$file" ]] || { print -r -- "$me: a scheme file is required" >&2; usage; }
[[ -f "$file" && -r "$file" ]] || { print -r -- "$me: cannot read: $file" >&2; exit 2; }

command -v jq >/dev/null 2>&1 || { print -r -- "$me: jq is not on PATH" >&2; exit 2; }
command -v yq >/dev/null 2>&1 || { print -r -- "$me: yq is not on PATH" >&2; exit 2; }
local durations="$here/duration-seconds.zsh"
[[ -r "$durations" ]] || { print -r -- "$me: a sibling script is missing in $here" >&2; exit 2; }

local -a violations=()
# flag <rule> <detail> — one violation; a newline or tab in the detail is
# flattened so each violation stays one line
flag() {
  local detail="${2//$'\r'/}"
  detail="${detail//$'\n'/ }"
  detail="${detail//$'\t'/ }"
  violations+=( "protection-scheme: $1: $detail" )
}

report() {
  if (( ${#violations} == 0 )); then
    print -r -- "protection-scheme: valid"
    exit 0
  fi
  print -rl -- "${violations[@]}" >&2
  exit 1
}

# --- parse: yq to one JSON document --------------------------------------------

local json err
err="$(mktemp)" || { print -r -- "$me: cannot create a temporary file" >&2; exit 2; }
if ! json="$(yq -o=json '.' -- "$file" 2>"$err")"; then
  flag schema "not a YAML document: $(head -1 "$err")"
  rm -f -- "$err"
  report
fi
rm -f -- "$err"

# A file holding several documents prints several values; the contract is one.
if ! jq -e -s 'length == 1 and (.[0] | type == "object")' >/dev/null 2>&1 <<<"$json"; then
  flag schema "expected one YAML mapping at the top level"
  report
fi

# jq <filter> [args…] — one filter over the parsed scheme, raw output
q() { jq -r "$@" <<<"$json"; }

# --- shape: the fields every later check reads ---------------------------------

local schema
schema="$(q '.schema | if type == "string" then . else tojson end')"
[[ "$schema" == "protection-scheme/v1" ]] || flag schema "schema is $schema, expected \"protection-scheme/v1\""

q -e '.currency | type == "string" and test("\\S")' >/dev/null || flag schema "currency must be a non-empty string"

local key
for key in ${(f)"$(q 'keys[] | select(IN("schema", "currency", "levels", "classes") | not)')"}; do
  flag schema "unknown top-level field: $key"
done

# levels: a non-empty list of {id, name}, lowest first
# levels_ok is 0 once a level entry is rejected: the scale is then incomplete,
# so the checks that need the whole scale are skipped instead of reporting
# violations the one rejected entry would only seem to cause.
local -a level_ids=()
local -A level_name=()
local -i levels_ok=1
if q -e '.levels | type == "array" and length > 0' >/dev/null; then
  local -i i nl
  nl="$(q '.levels | length')"
  for (( i = 0; i < nl; i++ )); do
    if ! q -e --argjson i $i '.levels[$i] | type == "object" and (.id | type == "string" and test("\\S"))
                                 and (.name | type == "string" and test("\\S"))
                                 and (keys - ["id", "name"] | length == 0)' >/dev/null; then
      flag schema "levels[$i] must be exactly an id and a name, both non-empty strings"
      levels_ok=0
      continue
    fi
    local id="" name=""
    id="$(q --argjson i $i '.levels[$i].id')"
    name="$(q --argjson i $i '.levels[$i].name')"
    if (( ${+level_name[$id]} )); then
      flag duplicate-id "level id $id is used more than once"
      levels_ok=0
      continue
    fi
    level_ids+=( "$id" )
    level_name[$id]="$name"
  done
else
  flag schema "levels must be a non-empty list, lowest level first"
  levels_ok=0
fi

# lbl <level id> — a level as the details name it
lbl() { print -r -- "$1 (${level_name[$1]})"; }

local -i have_classes=0
if q -e '.classes | type == "array" and length > 0' >/dev/null; then
  have_classes=1
else
  flag schema "classes must be a non-empty list"
fi

# --- per class ------------------------------------------------------------------

local -A class_seen=()
local -i c nc=0
(( have_classes )) && nc="$(q '.classes | length')"
for (( c = 0; c < nc; c++ )); do
  if ! q -e --argjson c $c '.classes[$c] | type == "object"' >/dev/null; then
    flag schema "classes[$c] must be a mapping"
    continue
  fi

  local cid=""
  cid="$(q --argjson c $c '.classes[$c].id | if type == "string" then . else "" end')"
  if [[ -z "${cid//[[:space:]]/}" ]]; then
    flag schema "classes[$c] has no id"
    cid="classes[$c]"
  elif (( ${+class_seen[$cid]} )); then
    flag duplicate-id "class id $cid is used more than once"
  fi
  class_seen[$cid]=1

  for key in ${(f)"$(q --argjson c $c '.classes[$c] | keys[]
      | select(IN("id", "name", "guide", "guide_label", "levels") | not)')"}; do
    flag schema "class $cid has an unknown field: $key"
  done
  q -e --argjson c $c '.classes[$c].name | type == "string" and test("\\S")' >/dev/null || \
    flag schema "class $cid has no name"

  local guide=""
  guide="$(q --argjson c $c '.classes[$c].guide | if type == "string" then . else tojson end')"
  case "$guide" in
    none)
      q -e --argjson c $c '.classes[$c].guide_label | . == null or type == "string"' >/dev/null || \
        flag schema "class $cid: guide_label must be a string or null" ;;
    duration)
      q -e --argjson c $c '.classes[$c].guide_label | type == "string" and test("\\S")' >/dev/null || \
        flag schema "class $cid: guide duration needs a guide_label naming the duration" ;;
    *)
      flag schema "class $cid: guide is $guide, expected none or duration" ;;
  esac

  if ! q -e --argjson c $c '.classes[$c].levels | type == "object"' >/dev/null; then
    flag schema "class $cid: levels must be a mapping of level id to entry"
    continue
  fi

  local lid=""
  for lid in ${(f)"$(q --argjson c $c '.classes[$c].levels | keys_unsorted[]')"}; do
    (( levels_ok == 0 || ${+level_name[$lid]} )) || flag schema "class $cid has an entry for $lid, which is not a declared level"
  done

  # Walk the declared levels in order, keeping each one's bound and duration
  # (or "-" for a value that is missing or broken, so no comparison uses it).
  local -a bounds=() secs=() written=()
  local -i any_bound=0 any_duration=0
  for lid in "${level_ids[@]}"; do
    if ! q -e --argjson c $c --arg l "$lid" '.classes[$c].levels | has($l)' >/dev/null; then
      flag missing-level-entry "class $cid has no entry for level $(lbl "$lid")"
      bounds+=( - ); secs+=( - )
      continue
    fi
    if ! q -e --argjson c $c --arg l "$lid" '.classes[$c].levels[$l] | type == "object"
          and (.criteria | type == "string" and test("\\S"))
          and has("damage_up_to") and has("tolerates")
          and (keys - ["criteria", "damage_up_to", "tolerates"] | length == 0)' >/dev/null; then
      flag schema "class $cid, level $(lbl "$lid"): an entry is exactly criteria (non-empty text), damage_up_to and tolerates"
      bounds+=( - ); secs+=( - )
      continue
    fi

    local amount=""
    amount="$(q --argjson c $c --arg l "$lid" '.classes[$c].levels[$l].damage_up_to
      | if . == null then "null"
        elif type == "number" and . >= 0 and . == floor then tostring
        else "bad:" + tojson end')"
    case "$amount" in
      null) bounds+=( null ) ;;
      bad:*)
        flag bad-amount "class $cid, level $(lbl "$lid"): damage_up_to ${amount#bad:} is not a whole number of $(q '.currency | if type == "string" then . else "the currency" end')"
        bounds+=( - ) ;;
      *)
        # A whole-valued number is a bound only when the YAML wrote it as an
        # integer: `250.000` and `1e4` reach jq as whole numbers, but YAML
        # tags them !!float. An alias is resolved first, so it carries the
        # tag of the scalar it names.
        local -a scalar=()
        scalar=( "${(@f)$(C=$c L="$lid" yq 'explode(.) | .classes[env(C)].levels[strenv(L)].damage_up_to | (tag, .)' -- "$file" 2>/dev/null)}" )
        if [[ "${scalar[1]-}" == '!!int' ]]; then
          bounds+=( "$amount" ); any_bound=1
        else
          flag bad-amount "class $cid, level $(lbl "$lid"): damage_up_to ${scalar[2]-$amount} is not a whole number of $(q '.currency | if type == "string" then . else "the currency" end') written as a YAML integer: write it with no decimal point and no exponent"
          bounds+=( - )
        fi ;;
    esac

    local tol=""
    tol="$(q --argjson c $c --arg l "$lid" '.classes[$c].levels[$l].tolerates
      | if . == null then "null" elif type == "string" then "s:" + . else "bad:" + tojson end')"
    case "$tol" in
      null) secs+=( null ) ;;
      s:*)
        any_duration=1
        if [[ "$guide" == none ]]; then
          flag schema "class $cid, level $(lbl "$lid"): tolerates is set, but the class's guide is none"
          secs+=( - )
        else
          # Only a count of seconds is a duration: `--help` or `-h` makes the
          # helper print its usage and exit 0, which no comparison may read.
          local n="" reason=""
          if n="$(zsh "$durations" "${tol#s:}" 2>/dev/null)" && [[ "$n" == <-> ]]; then
            secs+=( "$n" ); written[${#secs}]="${tol#s:}"
          else
            reason="$(zsh "$durations" "${tol#s:}" 2>&1 >/dev/null | sed -n 2p)"
            [[ -n "$reason" ]] || reason="not an ISO-8601 duration: it must begin with P"
            flag bad-duration "class $cid, level $(lbl "$lid"): tolerates ${tol#s:}: ${reason#duration: }"
            secs+=( - )
          fi
        fi ;;
      *)
        any_duration=1
        flag bad-duration "class $cid, level $(lbl "$lid"): tolerates ${tol#bad:} is not a duration string"
        secs+=( - ) ;;
    esac
  done

  (( levels_ok )) || continue
  local -i top=${#level_ids} k=0

  # Damage: a class judged by criteria alone has no bound anywhere. Otherwise
  # every level but the top has one, each above the one before, and the top
  # has none — so every amount lands in exactly one level, a boundary value in
  # the lower one.
  [[ "${bounds[top]}" == null || "${bounds[top]}" == - ]] || \
    flag top-level-bounded "class $cid: the highest level $(lbl "${level_ids[top]}") has damage_up_to ${bounds[top]}; it must be null (unbounded)"
  if (( any_bound )); then
    for (( k = 2; k <= top; k++ )); do
      local lo="${bounds[k-1]}" hi="${bounds[k]}"
      [[ "$lo" == - || "$hi" == - ]] && continue
      if [[ "$lo" == null ]]; then
        flag damage-not-increasing "class $cid: level $(lbl "${level_ids[k-1]}") is unbounded, so it overlaps level $(lbl "${level_ids[k]}") above it"
      elif [[ "$hi" != null ]] && (( hi <= lo )); then
        flag damage-not-increasing "class $cid: level $(lbl "${level_ids[k]}") bound $hi is not above level $(lbl "${level_ids[k-1]}") bound $lo"
      fi
    done
  fi

  # Duration: each level tolerates strictly less than the one below; a null
  # (anything tolerated) sits only below every level that names a duration.
  if [[ "$guide" == duration ]]; then
    (( any_duration )) || \
      flag guide-without-duration "class $cid: guide is duration, but no level has a tolerates"
    for (( k = 2; k <= top; k++ )); do
      local lo="${secs[k-1]}" hi="${secs[k]}"
      [[ "$lo" == - || "$hi" == - ]] && continue
      if [[ "$lo" != null && "$hi" == null ]]; then
        flag duration-not-stricter "class $cid: level $(lbl "${level_ids[k]}") tolerates anything, above level $(lbl "${level_ids[k-1]}") which has a duration"
      elif [[ "$lo" != null && "$hi" != null ]] && (( hi >= lo )); then
        flag duration-not-stricter "class $cid: level $(lbl "${level_ids[k]}") tolerates ${written[k]} (${hi}s), not less than level $(lbl "${level_ids[k-1]}") with ${written[k-1]} (${lo}s)"
      fi
    done
  fi
done

report
