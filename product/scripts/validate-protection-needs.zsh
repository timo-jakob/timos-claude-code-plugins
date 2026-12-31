#!/usr/bin/env zsh
# Does a protection-needs assessment keep to `protection-needs/v1` (#3271)?
#
#   validate-protection-needs.zsh [--scheme <scheme.yaml>] <assessment.md>
#
# The contract is ARCHITECTURE.md, *Protection needs (`protection-needs/v1`)*.
# An assessment rates one whole product against the owner's protection scheme
# (`protection-scheme/v1`): the kinds of information it holds, the product's
# rating per class, each component's contribution, the decided targets and a
# dated change log. This script checks that the rating follows from its parts,
# against the scheme as it is now. It hard-codes no class, no level name and no
# level count: all of them come from the scheme.
#
# This is a single-file check: it cannot see a rating edited in place with no
# change entry, an entry deleted, an id reused, or a retired entry named only by
# the change that introduced it, which only the file's history would show.
#
# Every violation is reported, not only the first: one stderr line each,
#   protection-needs: <rule>: <detail>
# where <rule> is one of schema, stale-prose, bad-id-shape, duplicate-id,
# bad-date, unknown-class, unknown-level, missing-class, missing-scenario,
# rating-not-highest, unjustified-derivation, raised-not-above,
# lowered-too-far, kind-unhandled, component-without-contribution,
# unresolved-id, nobody-breaks, target-too-weak, bad-duration, retired-unnamed.
#
# The scheme is `--scheme <file>`, else the product-document lookup's answer
# for docs/product/protection-scheme.yaml from the repo holding the assessment
# (the git work tree, or the current directory outside git). Its version is the
# commit that last changed the scheme file, in the repository holding it, or
# null when no commit has it. An otherwise valid assessment that records
# another version is stale: the meaning of a level may have changed since.
#
# The scheme is read by `validate-protection-scheme.zsh`, durations by
# `duration-seconds.zsh`, the prose hash by `prose-hash.zsh` and the lookup is
# `resolve-product-doc.zsh`, all beside this script.
#
# Exit codes:
#   0 valid      (stdout: `protection-needs: valid`)
#   1 invalid    (stderr: one line per violation)
#   2 usage error, an unreadable file, an invalid scheme, or a check that
#     cannot complete (jq, yq or a sibling script missing, a lookup that fails
#     internally or finds the scheme's path under a declared submodule's mount)
#     — none of which is a verdict on the assessment
#   3 no scheme found       (stderr: `protection-needs: no scheme: …`)
#   4 a declared submodule is not initialised, so the scheme cannot be looked
#     up (stderr names `git submodule update --init`)
#   6 valid, but stale: the recorded scheme version differs from the current
#     one (stderr: `protection-needs: stale: …`)

emulate -L zsh
setopt extended_glob
set -uo pipefail

local me="${0:t}"
local here="${0:A:h}"

usage() {
  print -r -- "usage: $me [--scheme <scheme.yaml>] <assessment.md>" >&2
  exit 2
}

local file="" scheme_file=""
local -i have_file=0 have_scheme=0
while (( $# > 0 )); do
  case "$1" in
    -h|--help)
      print -r -- "usage: $me [--scheme <scheme.yaml>] <assessment.md>"
      exit 0 ;;
    --scheme)
      (( $# >= 2 )) && [[ -n "$2" ]] || { print -r -- "$me: --scheme needs a value" >&2; usage; }
      (( have_scheme == 0 )) || { print -r -- "$me: --scheme given more than once" >&2; usage; }
      scheme_file="$2"; have_scheme=1; shift 2 ;;
    --) shift
        (( $# == 1 && have_file == 0 )) || usage
        file="$1"; have_file=1; shift ;;
    -*) print -r -- "$me: unknown flag: $1" >&2; usage ;;
    *)
      (( have_file == 0 )) || { print -r -- "$me: more than one assessment given" >&2; usage; }
      file="$1"; have_file=1; shift ;;
  esac
done
(( have_file == 1 )) && [[ -n "$file" ]] || { print -r -- "$me: an assessment file is required" >&2; usage; }
[[ -f "$file" && -r "$file" ]] || { print -r -- "$me: cannot read: $file" >&2; exit 2; }
if (( have_scheme )); then
  [[ -f "$scheme_file" && -r "$scheme_file" ]] || { print -r -- "$me: cannot read: $scheme_file" >&2; exit 2; }
fi

command -v jq >/dev/null 2>&1 || { print -r -- "$me: jq is not on PATH" >&2; exit 2; }
command -v yq >/dev/null 2>&1 || { print -r -- "$me: yq is not on PATH" >&2; exit 2; }
local hasher="$here/prose-hash.zsh" lookup="$here/resolve-product-doc.zsh"
local durations="$here/duration-seconds.zsh" scheme_check="$here/validate-protection-scheme.zsh"
local s
for s in "$hasher" "$lookup" "$durations" "$scheme_check"; do
  [[ -r "$s" ]] || { print -r -- "$me: a sibling script is missing: $s" >&2; exit 2; }
done

file="${file:A}"

local root=""
if command -v git >/dev/null 2>&1 && root="$(git -C "${file:h}" rev-parse --show-toplevel 2>/dev/null)" \
   && [[ -n "$root" ]]; then
  root="${root:A}"
else
  root="${PWD:A}"
fi

# --- the scheme: found, valid, versioned ----------------------------------------

if (( ! have_scheme )); then
  local out
  local -i rc=0
  out="$(zsh "$lookup" --repo "$root" docs/product/protection-scheme.yaml 2>&1)" || rc=$?
  case $rc in
    0) scheme_file="${out%%$'\t'*}" ;;
    3)
      print -r -- "protection-needs: no scheme: docs/product/protection-scheme.yaml is in neither $root nor a" \
        "linked submodule; declare a protection scheme first" >&2
      exit 3 ;;
    4)
      print -r -- "protection-needs: the scheme cannot be looked up: a declared submodule is not initialised" \
        "(run git submodule update --init)" >&2
      exit 4 ;;
    *) print -r -- "$me: the protection-scheme lookup failed (exit $rc): $out" >&2; exit 2 ;;
  esac
fi
scheme_file="${scheme_file:A}"

local scheme_err
local -i scheme_rc=0
scheme_err="$(zsh "$scheme_check" "$scheme_file" 2>&1 >/dev/null)" || scheme_rc=$?
case $scheme_rc in
  0) ;;
  1) print -r -- "$me: the scheme $scheme_file is invalid; fix it before assessing against it:" >&2
     print -r -- "$scheme_err" >&2
     exit 2 ;;
  *) print -r -- "$me: the scheme $scheme_file could not be checked (exit $scheme_rc): $scheme_err" >&2
     exit 2 ;;
esac

# The version: the commit that last changed the scheme file, read in the
# repository holding it (a linked submodule is its own repository), or null.
# It is read with the plumbing `rev-list`, never `git log`, whose output the
# user's config can change: under log.showSignature a signed commit's
# signature lines come before its hash (#3575).
local current_version="null" commit=""
if command -v git >/dev/null 2>&1 \
   && commit="$(git -C "${scheme_file:h}" rev-list -1 HEAD -- "${scheme_file:t}" 2>/dev/null)" \
   && [[ -n "$commit" ]]; then
  current_version="$(jq -n --arg c "$commit" '$c')"
fi

# The scheme as the rules read it: the level ids lowest first, and per class its
# guide and per level the seconds it tolerates (null: anything).
local scheme_json
scheme_json="$(yq -o=json '.' -- "$scheme_file" 2>/dev/null)" \
  || { print -r -- "$me: yq failed reading the scheme $scheme_file" >&2; exit 2; }
local lid cid tol secs line
local -a pairs=()
for line in ${(f)"$(jq -r '.classes[] | .id as $c | .levels | to_entries[]
    | select(.value.tolerates | type == "string") | "\($c)\t\(.key)\t\(.value.tolerates)"' <<<"$scheme_json")"}; do
  cid="${line%%$'\t'*}"; lid="${${line#*$'\t'}%%$'\t'*}"; tol="${line##*$'\t'}"
  secs="$(zsh "$durations" "$tol" 2>/dev/null)" \
    || { print -r -- "$me: duration-seconds.zsh refused $tol of a valid scheme" >&2; exit 2; }
  pairs+=( "$cid" "$lid" "$secs" )
done
local seconds_json='[]'
local -i p
for (( p = 1; p <= ${#pairs}; p += 3 )); do
  seconds_json="$(jq -c --arg c "${pairs[p]}" --arg l "${pairs[p+1]}" --argjson s "${pairs[p+2]}" \
    '. + [[$c, $l, $s]]' <<<"$seconds_json")"
done
local scale
scale="$(jq -c --argjson secs "$seconds_json" '{
    levels: [.levels[].id],
    names: ([.levels[] | {(.id): .name}] | add),
    classes: ([.classes[] | . as $c | {(.id): {
      guide: .guide,
      tolerates: ([.levels | keys_unsorted[] as $l
                   | {($l): ([$secs[] | select(.[0] == $c.id and .[1] == $l) | .[2]] | first // null)}] | add)
    }}] | add)
  }' <<<"$scheme_json")" || { print -r -- "$me: jq failed reading the scheme" >&2; exit 2; }

local -a violations=()
# flag <rule> <detail> — one violation; a newline or tab in the detail is
# flattened so each violation stays one line
flag() {
  local detail="${2//$'\r'/}"
  detail="${detail//$'\n'/ }"
  detail="${detail//$'\t'/ }"
  violations+=( "protection-needs: $1: $detail" )
}

# --- the layout: sentinels, prose sections, the machine block -------------------

local -a lines
lines=( "${(@f)$(tr -d '\r' < "$file")}" )

local -i i n=${#lines} start=0 end=0 starts=0 ends=0
for (( i = 1; i <= n; i++ )); do
  case "${lines[i]%%[[:space:]]#}" in
    '<!-- protection-needs:prose:start -->') (( starts++ )); (( start == 0 )) && start=i ;;
    '<!-- protection-needs:prose:end -->')   (( ends++ ));   (( end == 0 )) && end=i ;;
  esac
done

local -i layout_ok=1
if (( starts != 1 || ends != 1 )); then
  local sentinels='<!-- protection-needs:prose:start --> and one <!-- protection-needs:prose:end -->'
  flag schema "expected one $sentinels line, found $starts and $ends"
  layout_ok=0
elif (( start > end )); then
  flag schema "<!-- protection-needs:prose:end --> comes before <!-- protection-needs:prose:start -->"
  layout_ok=0
fi

# The prose sections, in the contract's order.
local -a expected_sections=(
  'Summary'
  'Scope'
  'Kinds of information'
  "The product's rating"
  'Components'
  'Decided targets'
  'Changes'
)
if (( layout_ok )); then
  local -a found_sections=()
  for (( i = start + 1; i < end; i++ )); do
    line="${lines[i]}"
    [[ "$line" == '## '* ]] || continue
    line="${${line#\#\# }%%[[:space:]]#}"
    found_sections+=( "${line##[[:space:]]#}" )
  done
  if [[ "${(j:|:)found_sections}" != "${(j:|:)expected_sections}" ]]; then
    flag schema "prose sections are [${(j:, :)found_sections}], expected [${(j:, :)expected_sections}]"
  fi
fi

# The machine block: the first fenced `json` object after the prose, inside a
# <details> element.
local block=""
local -i fence_open=0 fence_close=0 details_open=0 details_close=0
if (( layout_ok )); then
  for (( i = end + 1; i <= n; i++ )); do
    line="${lines[i]%%[[:space:]]#}"
    line="${line##[[:space:]]#}"
    if (( fence_open == 0 )); then
      [[ "$line" == '<details>'* ]] && details_open=1
      [[ "$line" == '```json' ]] && fence_open=i
    elif (( fence_close == 0 )); then
      [[ "$line" == '```' ]] && fence_close=i
    else
      [[ "$line" == '</details>'* ]] && { details_close=1; break; }
    fi
  done
  if (( fence_open == 0 || fence_close == 0 )); then
    flag schema "no fenced json block follows the prose"
  else
    (( details_open && details_close )) \
      || flag schema "the json block is not inside a <details> element after the prose"
    block="$(print -rl -- "${(@)lines[fence_open+1,fence_close-1]}")"
  fi
fi

local -i block_ok=0
if (( fence_open && fence_close )); then
  # A block holding several values prints several results, and jq -e takes its
  # exit from the last alone; slurped, the block must be exactly one object.
  if print -r -- "$block" | jq -e -s 'length == 1 and (.[0] | type == "object")' >/dev/null 2>&1; then
    block_ok=1
  else
    flag schema "the json block is not one valid JSON object"
  fi
fi

# --- the targets' durations, read before the rules that compare them -----------

local target_secs='{}'
if (( block_ok )); then
  local value reason
  for value in ${(f)"$(print -r -- "$block" | jq -r '(.targets // []) | if type == "array" then .[] else empty end
      | select(type == "object") | .value | select(type == "string")' | sort -u)"}; do
    if secs="$(zsh "$durations" "$value" 2>/dev/null)" && [[ "$secs" == <-> ]]; then
      target_secs="$(jq -c --arg v "$value" --argjson s "$secs" '. + {($v): $s}' <<<"$target_secs")"
    else
      reason="$(zsh "$durations" "$value" 2>&1 >/dev/null | sed -n 2p)"
      target_secs="$(jq -c --arg v "$value" --arg r "${reason#duration: }" '. + {($v): $r}' <<<"$target_secs")"
    fi
  done
fi

# --- the rules a JSON reading decides -------------------------------------------

if (( block_ok )); then
  local judged
  judged="$(print -r -- "$block" | jq -r --argjson scale "$scale" --argjson tsecs "$target_secs" '
    def arr($k): (.[$k] // []) | if type == "array" then . else [] end;
    def objs($k): [arr($k)[] | select(type == "object")];
    def str: type == "string" and test("\\S");
    def show: if type == "string" then . else tojson end;
    def leap($y): ($y % 4 == 0 and $y % 100 != 0) or ($y % 400 == 0);
    def days($y; $m): if $m == 2 then (if leap($y) then 29 else 28 end)
                      elif ($m | IN(4, 6, 9, 11)) then 30 else 31 end;
    def isodate: type == "string" and test("\\A[0-9]{4}-[0-9]{2}-[0-9]{2}\\z")
      and (split("-") | map(tonumber) as [$y, $m, $d]
           | $m >= 1 and $m <= 12 and $d >= 1 and $d <= days($y; $m));
    # one violation per output line: a newline, carriage return or tab in a
    # string the detail quotes from the document is flattened here, before the
    # loop below splits the output into lines (#3941)
    def v($rule; $detail): "\($rule)\t\($detail | gsub("[\\r\\n\\t]+"; " "))";
    def classes: $scale.classes | keys_unsorted;
    def known($c): $scale.classes | has($c);
    # rank of a level id, 0 = lowest; null for an unknown one
    def rank: . as $l | if ($l | type) == "string" then ($scale.levels | index($l)) else null end;
    def lbl: "\(.) (\($scale.names[.] // "?"))";
    def lvl($k): if type == "object" then .[$k] else null end;
    def active: .status == "active";
    . as $a
    | objs("kinds") as $kinds
    | objs("components") as $comps
    | objs("contributions") as $contribs
    | [$comps[] | select(active) | .id] as $active_comps
    | [$comps[] | .id | select(type == "string")] as $comp_ids
    | [$kinds[] | .id | select(type == "string")] as $kind_ids
    | [$contribs[] | select(.component as $c | $active_comps | index([$c]))] as $live_contribs
    | (
      # schema: the top-level shape
      (if .schema != "protection-needs/v1"
       then v("schema"; "schema is \(.schema | show), expected \"protection-needs/v1\"") else empty end),
      (if (.provenance | type) != "object" then v("schema"; "provenance is missing or not an object")
       else (["generated_by", "generated_at"][] as $k
             | select((.provenance[$k] | str) | not)
             | v("schema"; "provenance.\($k) is missing or empty")),
            (select((.provenance.prose_sha256 | type == "string" and test("\\A[0-9a-f]{64}\\z")) | not)
             | v("schema"; "provenance.prose_sha256 is not 64 lowercase hex digits"))
       end),
      (if (.scheme | type) != "object" then v("schema"; "scheme is missing or not an object")
       else (["path", "origin"][] as $k | select((.scheme[$k] | str) | not)
             | v("schema"; "scheme.\($k) is missing or empty")),
            (select((.scheme | has("version")) and (.scheme.version | . == null or str) | not)
             | v("schema"; "scheme.version must be a commit or null"))
       end),
      (["components", "kinds", "contributions", "targets", "changes"][] as $k
       | select((.[$k] | type == "array" and all(.[]; type == "object")) | not)
       | v("schema"; "\($k) is not an array of objects")),
      (if (.rating | type) != "object" then v("schema"; "rating is missing or not an object") else empty end),

      # the components and the kinds
      ($comps[] as $e | ($e.id | if type == "string" then . else "components[?]" end) as $name
       | (if ($e.id | type) != "string" then v("bad-id-shape"; "a component has no string id")
          elif ($e.id | test("\\A[a-z0-9]+(-[a-z0-9]+)*\\z") | not)
          then v("bad-id-shape"; "component \($e.id) is not a lower-case slug") else empty end),
         (if ($e.name | str) | not then v("schema"; "component \($name) has no name") else empty end),
         (if ($e.status | IN("active", "retired")) | not
          then v("schema"; "component \($name): status is \($e.status | show), expected active or retired")
          else empty end)),
      ($kinds[] as $e | ($e.id | if type == "string" then . else "kinds[?]" end) as $name
       | (if ($e.id | type) != "string" then v("bad-id-shape"; "a kind has no string id")
          elif ($e.id | test("\\AK-[1-9][0-9]*\\z") | not)
          then v("bad-id-shape"; "kind \($e.id) does not match K-<n>") else empty end),
         (if ($e.name | str) | not then v("schema"; "kind \($name) has no name") else empty end),
         (if ($e.status | IN("active", "retired")) | not
          then v("schema"; "kind \($name): status is \($e.status | show), expected active or retired")
          else empty end),
         (if ($e.classes | type) != "object"
          then v("schema"; "kind \($name): classes is not an object of class id to level and scenario")
          else
            ($e.classes | to_entries[] as {key: $c, value: $x}
             | if known($c) | not then v("unknown-class"; "kind \($name) rates class \($c), which the scheme does not have")
               elif ($x | type) != "object" then v("schema"; "kind \($name), class \($c): expected level and scenario")
               else
                 (if ($x.level | rank) == null
                  then v("unknown-level"; "kind \($name), class \($c): level \($x.level | show) is not a level of the scheme")
                  else empty end),
                 (if ($e | active) and (($x.scenario | str) | not)
                  then v("missing-scenario"; "kind \($name), class \($c) at \($x.level | show) says nothing about what would happen")
                  else empty end)
               end),
            (select($e | active) | classes[] as $c | select($e.classes | has($c) | not)
             | v("missing-class"; "kind \($name) has no level in class \($c)"))
          end)),

      # the rating, class by class
      (if (.rating | type) == "object" then
         (.rating | keys_unsorted[] as $c | select(known($c) | not)
          | v("unknown-class"; "the rating names class \($c), which the scheme does not have")),
         (classes[] as $c
          | if ($a.rating | has($c)) | not then v("missing-class"; "the rating has no level for class \($c)")
            else
              $a.rating[$c] as $r
              | ([$kinds[] | select(active) | .classes | lvl($c) | lvl("level") | rank | select(. != null)]
                 | max // 0) as $top
              | $scale.levels[$top] as $top_id
              | if ($r | type) != "object" then v("schema"; "rating.\($c): expected level, derivation and justification")
                elif ($r.level | rank) == null
                then v("unknown-level"; "rating.\($c): level \($r.level | show) is not a level of the scheme")
                elif ($r.derivation | IN("highest", "raised", "lowered")) | not
                then v("schema"; "rating.\($c): derivation is \($r.derivation | show), expected highest, raised or lowered")
                else
                  ($r.level | rank) as $at
                  | (if $r.derivation == "highest" and $at != $top
                     then v("rating-not-highest"; "class \($c): rated \($r.level | lbl), but the highest level of any active kind is \($top_id | lbl); raising or lowering needs its derivation and a justification")
                     elif $r.derivation == "lowered" and $at >= $top
                     then v("rating-not-highest"; "class \($c): derivation lowered, but \($r.level | lbl) is not below the highest level of any active kind, \($top_id | lbl)")
                     else empty end),
                    (if $r.derivation != "highest" and (($r.justification | str) | not)
                     then v("unjustified-derivation"; "class \($c): a \($r.derivation) rating needs a written justification")
                     else empty end),
                    (if $r.derivation == "raised" and $at <= $top
                     then v("raised-not-above"; "class \($c): raised to \($r.level | lbl), which is not above the highest level of any active kind, \($top_id | lbl)")
                     else empty end),
                    (if $r.derivation == "lowered" and $at < $top - 1
                     then v("lowered-too-far"; "class \($c): lowered to \($r.level | lbl), more than one level below the highest level of any active kind, \($top_id | lbl)")
                     else empty end),
                    # someone carries each need above the lowest level
                    (if $at > 0 and ([$live_contribs[] | .classes | lvl($c) | lvl("contribution")
                                      | select(. == "breaks")] | length) == 0
                     then v("nobody-breaks"; "class \($c) is rated \($r.level | lbl), above the lowest level, but no active component breaks it")
                     else empty end)
                end
            end)
       else empty end),

      # the contributions
      ($contribs[] as $e | ($e.component | if type == "string" then . else "contributions[?]" end) as $name
       | (if ($e.component | type) != "string" then v("schema"; "a contribution names no component")
          elif $comp_ids | index([$e.component]) | not
          then v("unresolved-id"; "a contribution names component \($e.component), which the assessment does not have")
          else empty end),
         (if ($e.handles | type == "array" and all(.[]; type == "string")) | not
          then v("schema"; "contribution of \($name): handles is not an array of kind ids")
          else ($e.handles[] | select(. as $k | $kind_ids | index([$k]) | not)
                | v("unresolved-id"; "contribution of \($name) handles \(.), which no kind has"))
          end),
         (if ($e.classes | type) != "object"
          then v("schema"; "contribution of \($name): classes is not an object of class id to contribution and reason")
          else
            ($e.classes | to_entries[] as {key: $c, value: $x}
             | if known($c) | not
               then v("unknown-class"; "contribution of \($name) names class \($c), which the scheme does not have")
               elif ($x | type) != "object" or ($x.contribution | IN("breaks", "degrades", "none") | not)
               then v("schema"; "contribution of \($name), class \($c): contribution must be breaks, degrades or none")
               elif ($x.reason | str) | not
               then v("schema"; "contribution of \($name), class \($c): a contribution needs a one-line reason")
               else empty end),
            (select($active_comps | index([$e.component])) | classes[] as $c | select($e.classes | has($c) | not)
             | v("missing-class"; "contribution of \($name) says nothing about class \($c)"))
          end)),
      ([$contribs[] | .component | select(type == "string")] | group_by(.)[] | select(length > 1)
       | v("duplicate-id"; "component \(.[0]) has \(length) contributions")),

      # coverage: every active kind handled, every active component contributing
      ($kinds[] | select(active and (.id | type == "string")) | .id as $k
       | select([$live_contribs[] | .handles | if type == "array" then .[] else empty end] | index([$k]) | not)
       | v("kind-unhandled"; "kind \($k) is handled by no active component")),
      ($active_comps[] | select(type == "string") as $c
       | select([$contribs[] | .component] | index([$c]) | not)
       | v("component-without-contribution"; "component \($c) has no contribution")),

      # the targets
      (objs("targets")[] as $t | ($t.class | show) as $c
       | if ($t.class | type) != "string" then v("schema"; "a target names no class")
         elif known($t.class) | not then v("unknown-class"; "a target names class \($c), which the scheme does not have")
         elif $scale.classes[$t.class].guide != "duration"
         then v("schema"; "a target in class \($c), whose guide is none: only a duration class takes a target")
         elif ($t.decided_in | str) | not then v("schema"; "the target of class \($c) does not say where it was decided")
         elif ($t.value | type) != "string" then v("bad-duration"; "the target of class \($c): \($t.value | show) is not a duration")
         elif ($tsecs[$t.value] | type) != "number"
         then v("bad-duration"; "the target of class \($c): \($t.value): \($tsecs[$t.value] // "" | if . == "" then "not a duration" else . end)")
         else
           # a non-string level is the unknown-level of the rating rule, never a key here
           ($a.rating | lvl($t.class) | lvl("level") | if type == "string" then . else null end) as $l
           | ($scale.classes[$t.class].tolerates[$l // ""] // null) as $limit
           | select($limit != null and $tsecs[$t.value] > $limit)
           | v("target-too-weak"; "the target of class \($c) is \($t.value) (\($tsecs[$t.value])s), longer than the \($l | lbl) rating tolerates (\($limit)s)")
         end),

      # the changes
      (objs("changes")[] as $d
       | ($d.id | if type == "string" then . else "changes[?]" end) as $name
       | (if ($d.id | type) != "string" then v("bad-id-shape"; "a change has no string id")
          elif ($d.id | test("\\APC-[0-9]{4}-(0[1-9]|1[0-2])-[1-9][0-9]*\\z") | not)
          then v("bad-id-shape"; "\($d.id) does not match PC-<yyyy>-<mm>-<n>") else empty end),
         (if ($d.date | isodate) | not
          then v("bad-date"; "\($name): date \($d.date | show) is not a calendar date YYYY-MM-DD")
          elif ($d.id | type == "string" and test("^PC-[0-9]{4}-[0-9]{2}-")) and ($d.id[3:10] != $d.date[0:7])
          then v("bad-date"; "\($name): date \($d.date) is not in the month its id names") else empty end),
         (["what", "why"][] as $f | select(($d[$f] | str) | not) | v("schema"; "\($name): \($f) is missing or empty")),
         (["affects", "evidence"][] as $f
          | select(($d[$f] | type == "array" and all(.[]; type == "string")) | not)
          | v("schema"; "\($name): \($f) is not an array of strings")),
         ($d.affects | if type == "array" then .[] else empty end
          | select(type == "string") | select(. as $x | ($kind_ids + $comp_ids) | index([$x]) | not)
          | v("unresolved-id"; "\($name) affects \(.), which no kind or component has"))),

      # ids: unique across kinds, components and changes
      ([$kinds[], $comps[], objs("changes")[] | .id | select(type == "string")]
       | group_by(.)[] | select(length > 1)
       | v("duplicate-id"; "\(.[0]) is used \(length) times")),

      # retired: every retired kind and component is named by some change
      ([objs("changes")[] | .affects | if type == "array" then .[] else empty end] as $named
       | ($kinds[], $comps[]) | select(.status == "retired" and (.id | type == "string")) | .id as $id
       | select($named | index([$id]) | not)
       | v("retired-unnamed"; "\($id) is retired but no change names it in affects"))
    )')" || { print -r -- "$me: jq failed reading the block" >&2; exit 2; }
  local rule detail
  for line in "${(@f)judged}"; do
    [[ -n "$line" ]] || continue
    rule="${line%%$'\t'*}"
    detail="${line#*$'\t'}"
    flag "$rule" "$detail"
  done
fi

# stale-prose: the block's prose hash matches the prose between the sentinels
if (( layout_ok && block_ok )); then
  local stored actual
  stored="$(print -r -- "$block" | jq -r '.provenance.prose_sha256? // empty | select(type == "string")' 2>/dev/null)"
  if [[ -n "$stored" ]]; then
    actual="$(print -rl -- "${(@)lines[start+1,end-1]}" | zsh "$hasher")" \
      || { print -r -- "$me: prose-hash.zsh failed" >&2; exit 2; }
    [[ "$actual" == "$stored" ]] \
      || flag stale-prose "provenance.prose_sha256 is $stored, the prose hashes to $actual; regenerate the block"
  fi
fi

if (( ${#violations} > 0 )); then
  print -rl -- "${violations[@]}" >&2
  exit 1
fi

# stale: valid, but assessed against another version of the scheme
local recorded
recorded="$(print -r -- "$block" | jq -c '.scheme.version // null')"
if [[ "$recorded" != "$current_version" ]]; then
  print -r -- "protection-needs: stale: the assessment records scheme version ${recorded//\"/}, the scheme" \
    "${scheme_file} is now at ${current_version//\"/}; re-confirm the rating, then record a change and that version" >&2
  exit 6
fi
print -r -- "protection-needs: valid"
exit 0
