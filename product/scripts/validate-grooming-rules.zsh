#!/usr/bin/env zsh
# Does a grooming-rules document keep to `grooming-rules/v1` (#3781)?
#
#   validate-grooming-rules.zsh <grooming-rules.md>
#
# The contract is ARCHITECTURE.md, *Grooming rules contract
# (`grooming-rules/v1`)*. This script is its single-file check: it reads one
# document and judges it alone, so it cannot see a rule deleted, an id reused
# or renumbered, or an active rule reworded in place, which only the file's
# history would show.
#
# Every violation is reported, not only the first: one stderr line each,
#   grooming-rules: <rule>: <detail>
# where <rule> is one of schema, stale-prose, missing-field, bad-id-shape,
# duplicate-id.
#
# Exit codes:
#   0 valid      (stdout: `grooming-rules: valid`)
#   1 invalid    (stderr: one line per violation)
#   2 usage error, an unreadable file, or a check that cannot complete (jq or
#     the sibling prose-hash.zsh missing) — none of which is a verdict on the
#     document

emulate -L zsh
setopt extended_glob
set -uo pipefail

local me="${0:t}"
local here="${0:A:h}"

usage() {
  print -r -- "usage: $me <grooming-rules.md>" >&2
  exit 2
}

local file=""
local -i have_file=0
while (( $# > 0 )); do
  case "$1" in
    -h|--help)
      print -r -- "usage: $me <grooming-rules.md>"
      exit 0 ;;
    --) shift
        (( $# == 1 && have_file == 0 )) || usage
        file="$1"; have_file=1; shift ;;
    -*) print -r -- "$me: unknown flag: $1" >&2; usage ;;
    *)
      (( have_file == 0 )) || { print -r -- "$me: more than one file given" >&2; usage; }
      file="$1"; have_file=1; shift ;;
  esac
done
(( have_file == 1 )) && [[ -n "$file" ]] || { print -r -- "$me: a grooming-rules file is required" >&2; usage; }
[[ -f "$file" && -r "$file" ]] || { print -r -- "$me: cannot read: $file" >&2; exit 2; }

command -v jq >/dev/null 2>&1 || { print -r -- "$me: jq is not on PATH" >&2; exit 2; }
local hasher="$here/prose-hash.zsh"
[[ -r "$hasher" ]] || { print -r -- "$me: prose-hash.zsh is missing in $here" >&2; exit 2; }

local -a violations=()
# flag <rule> <detail> — one violation; a newline or tab in the detail is
# flattened so each violation stays one line
flag() {
  local detail="${2//$'\r'/}"
  detail="${detail//$'\n'/ }"
  detail="${detail//$'\t'/ }"
  violations+=( "grooming-rules: $1: $detail" )
}

# --- the layout: sentinels and the machine block -----------------------------

local -a lines
lines=( "${(@f)$(tr -d '\r' < "$file")}" )

local -i i n=${#lines} start=0 end=0 starts=0 ends=0
for (( i = 1; i <= n; i++ )); do
  case "${lines[i]%%[[:space:]]#}" in
    '<!-- grooming-rules:prose:start -->') (( starts++ )); (( start == 0 )) && start=i ;;
    '<!-- grooming-rules:prose:end -->')   (( ends++ ));   (( end == 0 )) && end=i ;;
  esac
done

local -i layout_ok=1
if (( starts != 1 || ends != 1 )); then
  local sentinels='<!-- grooming-rules:prose:start --> and one <!-- grooming-rules:prose:end -->'
  flag schema "expected one $sentinels line, found $starts and $ends"
  layout_ok=0
elif (( start > end )); then
  flag schema "<!-- grooming-rules:prose:end --> comes before <!-- grooming-rules:prose:start -->"
  layout_ok=0
fi

# The machine block: the first fenced `json` object after the prose, inside a
# <details> element.
local block="" line
local -i details_open=0 details_close=0 fence_open=0 fence_close=0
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
  if print -r -- "$block" | jq -e -s 'length == 1 and (.[0] | type == "object")' >/dev/null 2>&1; then
    block_ok=1
  else
    flag schema "the json block is not one valid JSON object"
  fi
fi

# --- the rules a JSON reading decides ----------------------------------------

if (( block_ok )); then
  local judged
  judged="$(print -r -- "$block" | jq -r '
    def str: type == "string" and test("\\S");
    def show: if type == "string" then . else tojson end;
    def utc: type == "string"
      and test("^[0-9]{4}-(0[1-9]|1[0-2])-(0[1-9]|[12][0-9]|3[01])T([01][0-9]|2[0-3]):[0-5][0-9]:[0-5][0-9]Z\\z");
    # one violation per output line: a newline, carriage return or tab in a
    # string the detail quotes from the document is flattened here, before the
    # loop below splits the output into lines (#3936)
    def v($rule; $detail): "\($rule)\t\($detail | gsub("[\\r\\n\\t]+"; " "))";
    def rules: if (.rules | type) == "array" then .rules else [] end;
    (
      # the top level
      (if has("schema") | not then v("schema"; "schema is missing, expected \"grooming-rules/v1\"")
       elif .schema != "grooming-rules/v1"
       then v("schema"; "schema is \(.schema | show), expected \"grooming-rules/v1\"") else empty end),
      (keys_unsorted[] | select(IN("schema", "provenance", "rules") | not)
       | v("schema"; "\(.) is not a field of grooming-rules/v1")),
      (if has("provenance") | not then v("missing-field"; "provenance")
       elif (.provenance | type) != "object" then v("schema"; "provenance is not an object")
       else (["generated_by", "generated_at"][] as $k
             | if .provenance | has($k) | not then v("missing-field"; "provenance.\($k)")
               elif (.provenance[$k] | str) | not then v("schema"; "provenance.\($k) is empty or not a string")
               else empty end),
            (if .provenance | has("prose_sha256") | not then v("missing-field"; "provenance.prose_sha256")
             elif (.provenance.prose_sha256 | type == "string" and test("^[0-9a-f]{64}\\z")) | not
             then v("schema"; "provenance.prose_sha256 is not 64 lowercase hex digits") else empty end)
       end),
      (if has("rules") | not then v("missing-field"; "rules")
       elif (.rules | type) != "array" then v("schema"; "rules is not an array") else empty end),

      # each rule
      (rules | to_entries[] | .key as $i | .value as $r
       | (if ($r | type) == "object" and ($r.id | type) == "string" then $r.id else "rules[\($i)]" end) as $name
       | if ($r | type) != "object" then v("schema"; "\($name) is not an object")
         else
           (["id", "text", "status", "approved_at"][] as $k
            | select($r | has($k) | not) | v("missing-field"; "\($name).\($k)")),
           ($r | keys_unsorted[] | select(IN("id", "text", "status", "approved_at") | not)
            | v("schema"; "\($name): \(.) is not a field of a rule")),
           (if ($r | has("id")) | not then empty
            elif ($r.id | type) != "string" then v("bad-id-shape"; "rules[\($i)].id is \($r.id | show), not a string")
            elif ($r.id | test("^GR-[1-9][0-9]*\\z")) | not
            then v("bad-id-shape"; "\($r.id) does not match GR-<n>") else empty end),
           (if ($r | has("text")) and (($r.text | str) | not)
            then v("schema"; "\($name): text is empty or not a string") else empty end),
           (if ($r | has("status")) and (($r.status | IN("active", "retired")) | not)
            then v("schema"; "\($name): status is \($r.status | show), expected active or retired") else empty end),
           (if ($r | has("approved_at")) and (($r.approved_at | utc) | not)
            then v("schema"; "\($name): approved_at \($r.approved_at | show) is not a UTC time YYYY-MM-DDTHH:MM:SSZ")
            else empty end)
         end),

      # ids: unique across the document, retired rules included
      ([rules[] | objects | .id | select(type == "string")]
       | group_by(.)[] | select(length > 1)
       | v("duplicate-id"; "\(.[0]) is used \(length) times"))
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
  if [[ "$stored" == [0-9a-f](#c64) ]]; then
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
print -r -- "grooming-rules: valid"
exit 0
