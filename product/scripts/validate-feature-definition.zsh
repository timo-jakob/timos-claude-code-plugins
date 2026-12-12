#!/usr/bin/env zsh
# Does a Feature definition keep to `feature-definition/v1` (#3598)?
#
#   validate-feature-definition.zsh <definition.md>
#
# The contract is ARCHITECTURE.md, *Feature definition contract
# (`feature-definition/v1`)*. This script is its single-file check: it reads one
# definition, the charter and the persona registry it names ids from, and
# judges the definition's shape and its prose hash. It never judges the `gate`
# section's verdict or whether its hash matches the content: that is the
# Defined check's, which reads the default branch.
#
# Every violation is reported, not only the first: one stderr line each,
#   feature-definition: <rule>: <detail>
# where <rule> is one of schema, stale-prose, missing-field, bad-id-shape,
# duplicate-id, unresolved-serves, unknown-persona, issue-mismatch.
#
# Keys under `extensions` are accepted and never checked: each epic that adds
# a key validates it in its own skill or gate.
#
# The repo is the git work tree holding the definition, or the current
# directory outside git. The charter is `resolve-product-doc.zsh`'s (beside
# this script) answer for `docs/product/charter.md`, and the persona registry
# its answer for `docs/personas.md`, linked submodules included.
#
# Exit codes:
#   0 valid      (stdout: `feature-definition: valid`)
#   1 invalid    (stderr: one line per violation)
#   2 usage error, an unreadable definition, or a check that cannot complete
#     (jq or a sibling script missing, a lookup that fails internally, a
#     charter or persona-registry lookup stopped by an uninitialised
#     submodule) — none of which is a verdict on the definition

emulate -L zsh
setopt extended_glob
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
local hasher="$here/prose-hash.zsh" lookup="$here/resolve-product-doc.zsh"
[[ -r "$hasher" && -r "$lookup" ]] || { print -r -- "$me: a sibling script is missing in $here" >&2; exit 2; }

file="${file:A}"

local root=""
if command -v git >/dev/null 2>&1 && root="$(git -C "${file:h}" rev-parse --show-toplevel 2>/dev/null)" \
   && [[ -n "$root" ]]; then
  root="${root:A}"
else
  root="${PWD:A}"
fi

local -a violations=()
# flag <rule> <detail> — one violation; a newline or tab in the detail is
# flattened so each violation stays one line
flag() {
  local detail="${2//$'\r'/}"
  detail="${detail//$'\n'/ }"
  detail="${detail//$'\t'/ }"
  violations+=( "feature-definition: $1: $detail" )
}

# --- the layout: sentinels and the machine block ----------------------------

local -a lines
lines=( "${(@f)$(tr -d '\r' < "$file")}" )

local -i i n=${#lines} start=0 end=0 starts=0 ends=0
for (( i = 1; i <= n; i++ )); do
  case "${lines[i]%%[[:space:]]#}" in
    '<!-- feature-definition:prose:start -->') (( starts++ )); (( start == 0 )) && start=i ;;
    '<!-- feature-definition:prose:end -->')   (( ends++ ));   (( end == 0 )) && end=i ;;
  esac
done

local -i layout_ok=1
if (( starts != 1 || ends != 1 )); then
  local sentinels='<!-- feature-definition:prose:start --> and one <!-- feature-definition:prose:end -->'
  flag schema "expected one $sentinels line, found $starts and $ends"
  layout_ok=0
elif (( start > end )); then
  flag schema "<!-- feature-definition:prose:end --> comes before <!-- feature-definition:prose:start -->"
  layout_ok=0
fi

# The machine block: the first fenced `json` object after the prose, inside a
# <details> element.
local block="" line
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
  if print -r -- "$block" | jq -e 'type == "object"' >/dev/null 2>&1; then
    block_ok=1
  else
    flag schema "the json block is not one valid JSON object"
  fi
fi

# --- the rules a JSON reading decides ---------------------------------------
#
# missing-field: a required field that is absent, null (but `gate`, which may
# be null) or empty — an empty string, or an empty `personas`, `problem.serves`
# or `acceptance_criteria`. schema: a field that is present with the wrong type
# or value.

if (( block_ok )); then
  local judged
  judged="$(print -r -- "$block" | jq -r '
    def str: type == "string" and test("\\S");
    def show: if type == "string" then . else tojson end;
    # one violation per output line: a CR, newline or tab inside a value is a
    # space here, before the zsh loop below splits the output on newlines
    def v($rule; $detail): "\($rule)\t\($detail | gsub("[\\r\\n\\t]"; " "))";
    # need($obj; $path; $key; $kind): the field $path is present and of $kind
    # ("string", "array", "nonempty", "object", "integer"); else one violation
    def need($o; $path; $k; $kind):
      ($o | if type == "object" then .[$k] else null end) as $x
      | if $x == null then v("missing-field"; "\($path) is missing")
        elif $kind == "string" then
          (if ($x | type) != "string" then v("schema"; "\($path) is not a string")
           elif ($x | str | not) then v("missing-field"; "\($path) is empty") else empty end)
        elif $kind == "strings" or $kind == "nonempty" then
          (if ($x | type == "array" and all(.[]; type == "string")) | not
           then v("schema"; "\($path) is not an array of strings")
           elif $kind == "nonempty" and ($x | length) == 0 then v("missing-field"; "\($path) is empty")
           elif ($x | any(.[]; str | not)) then v("missing-field"; "\($path) holds an empty string")
           else empty end)
        elif $kind == "objects" then
          (if ($x | type == "array" and all(.[]; type == "object")) | not
           then v("schema"; "\($path) is not an array of objects")
           elif $k == "acceptance_criteria" and ($x | length) == 0 then v("missing-field"; "\($path) is empty")
           else empty end)
        elif $kind == "object" then
          (if ($x | type) != "object" then v("schema"; "\($path) is not an object") else empty end)
        elif $kind == "integer" then
          (if ($x | type == "number" and . >= 1 and . == floor) | not
           then v("schema"; "\($path) is \($x | tojson), expected a positive integer") else empty end)
        else empty end;
    def arr($k): (.[$k] // []) | if type == "array" then . else [] end;
    def objs($k): [arr($k)[] | select(type == "object")];
    . as $d
    | (
      # the top level
      (if has("schema") | not then v("missing-field"; "schema is missing")
       elif .schema != "feature-definition/v1"
       then v("schema"; "schema is \(.schema | show), expected \"feature-definition/v1\"") else empty end),
      need($d; "provenance"; "provenance"; "object"),
      (if (.provenance | type) == "object" then
         need(.provenance; "provenance.generated_by"; "generated_by"; "string"),
         need(.provenance; "provenance.generated_at"; "generated_at"; "string"),
         (if .provenance.prose_sha256 == null then v("missing-field"; "provenance.prose_sha256 is missing")
          elif (.provenance.prose_sha256 | type == "string" and test("^[0-9a-f]{64}\\z")) | not
          then v("schema"; "provenance.prose_sha256 is not 64 lowercase hex digits") else empty end)
       else empty end),
      need($d; "issue"; "issue"; "integer"),
      need($d; "title"; "title"; "string"),
      need($d; "personas"; "personas"; "nonempty"),
      need($d; "problem"; "problem"; "object"),
      (if (.problem | type) == "object" then
         need(.problem; "problem.statement"; "statement"; "string"),
         need(.problem; "problem.serves"; "serves"; "nonempty")
       else empty end),
      need($d; "use_case"; "use_case"; "object"),
      (if (.use_case | type) == "object" then
         (["actor", "goal", "scenario"][] as $k | need(.use_case; "use_case.\($k)"; $k; "string"))
       else empty end),
      need($d; "acceptance_criteria"; "acceptance_criteria"; "objects"),
      need($d; "non_functional"; "non_functional"; "objects"),
      need($d; "out_of_scope"; "out_of_scope"; "strings"),
      need($d; "extensions"; "extensions"; "object"),

      # gate: present, and null or the shape of a gate verdict
      (if has("gate") | not then v("missing-field"; "gate is missing (it is null until the product gate runs)")
       elif .gate == null then empty
       elif (.gate | type) != "object" then v("schema"; "gate is not an object or null")
       else
         (if (.gate.verdict | IN("defined", "needs-work")) | not
          then v("schema"; "gate.verdict is \(.gate.verdict | show), expected defined or needs-work") else empty end),
         (if (.gate.sha256 | type == "string" and test("^[0-9a-f]{64}\\z")) | not
          then v("schema"; "gate.sha256 is not 64 lowercase hex digits") else empty end),
         (["charter_version", "judged_at"][] as $k
          | if .gate[$k] == null then v("missing-field"; "gate.\($k) is missing")
            elif (.gate[$k] | str) | not then v("schema"; "gate.\($k) is not a non-empty string")
            else empty end)
       end),

      # the criteria and the non-functional targets
      (objs("acceptance_criteria") | to_entries[] as {key: $i, value: $e}
       | ($e.id | if type == "string" then . else "acceptance_criteria[\($i)]" end) as $name
       | (if $e.id == null then v("missing-field"; "acceptance_criteria[\($i)].id is missing")
          elif ($e.id | type == "string" and test("^AC-[1-9][0-9]*\\z")) | not
          then v("bad-id-shape"; "\($e.id | show) in acceptance_criteria does not match AC-<n>") else empty end),
         need($e; "\($name).text"; "text"; "string")),
      (objs("non_functional") | to_entries[] as {key: $i, value: $e}
       | ($e.id | if type == "string" then . else "non_functional[\($i)]" end) as $name
       | (if $e.id == null then v("missing-field"; "non_functional[\($i)].id is missing")
          elif ($e.id | type == "string" and test("^NF-[1-9][0-9]*\\z")) | not
          then v("bad-id-shape"; "\($e.id | show) in non_functional does not match NF-<n>") else empty end),
         (["target", "measure", "reason"][] as $k | need($e; "\($name).\($k)"; $k; "string"))),

      # problem.serves: charter ids of a value or a scope item
      ((.problem | if type == "object" then .serves else null end)
       | if type == "array" then .[] | select(type == "string" and test("\\S")) else empty end
       | select(test("^[VS]-[1-9][0-9]*\\z") | not)
       | v("bad-id-shape"; "\(.) in problem.serves does not match V-<n> or S-<n>")),

      # ids: unique across the criteria and the targets
      ([(objs("acceptance_criteria"), objs("non_functional"))[] | .id | select(type == "string")]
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

# --- the rules that look outside the block ----------------------------------

# lookup_ids <relative-path> <sentinel-prefix> <jq-filter> <what> — sets `ids`
# to the ids <jq-filter> reads from the document's json block, or sets
# `ids_why` when there is no such document or no readable block. Exits 2 when
# the lookup cannot complete.
local -a ids=()
local ids_why=""
lookup_ids() {
  local rel="$1" prefix="$2" filter="$3" what="$4" out doc_path doc_block
  local -i rc=0
  ids=(); ids_why=""
  out="$(zsh "$lookup" --repo "$root" "$rel" 2>/dev/null)" || rc=$?
  case $rc in
    0) doc_path="${out%%$'\t'*}"
       doc_block="$(tr -d '\r' < "$doc_path" | awk -v end="<!-- $prefix:prose:end -->" '
           $0 ~ /[[:space:]]$/ { sub(/[[:space:]]+$/, "") }
           $0 == end { after = 1; next }
           after && !inside && /^[[:space:]]*```json[[:space:]]*$/ { inside = 1; next }
           inside && /^[[:space:]]*```[[:space:]]*$/ { exit }
           inside { print }')"
       if ids=( "${(@f)$(print -r -- "$doc_block" | jq -r "$filter" 2>/dev/null)}" ) \
          && (( ${#${ids:#}} > 0 )); then
         ids=( ${ids:#} )
       else
         ids=(); ids_why="the $what $doc_path has no readable block with ids"
       fi ;;
    3|5) ids_why="no $what ($rel) was found" ;;
    4) print -r -- "$me: the $what cannot be looked up: a declared submodule is not" \
         "initialised (run git submodule update --init)" >&2
       exit 2 ;;
    *) print -r -- "$me: the $what lookup failed (exit $rc)" >&2; exit 2 ;;
  esac
}

if (( block_ok )); then
  # problem.serves: every well-shaped id is a value or a scope item of the charter
  local -a serves=()
  serves=( "${(@f)$(print -r -- "$block" | jq -r '
      (.problem | if type == "object" then .serves else null end)
      | if type == "array" then .[] else empty end
      | select(type == "string" and test("^[VS]-[1-9][0-9]*\\z"))')}" )
  serves=( ${serves:#} )
  local s
  if (( ${#serves} > 0 )); then
    lookup_ids docs/product/charter.md charter \
      '(.values, .scope) | if type == "array" then .[] else empty end
       | select(type == "object") | .id | select(type == "string")' charter
    for s in "${serves[@]}"; do
      if [[ -n "$ids_why" ]]; then
        flag unresolved-serves "$s: $ids_why"
      elif (( ${ids[(Ie)$s]} == 0 )); then
        flag unresolved-serves "$s is not a value or scope id in the charter"
      fi
    done
  fi

  # personas: every id is a persona of the registry
  local -a personas=()
  personas=( "${(@f)$(print -r -- "$block" | jq -r '
      .personas | if type == "array" then .[] else empty end | select(type == "string" and test("\\S"))
      | gsub("[\\r\\n\\t]"; " ")')}" )
  personas=( ${personas:#} )
  if (( ${#personas} > 0 )); then
    lookup_ids docs/personas.md personas \
      '.personas | if type == "array" then .[] else empty end
       | select(type == "object") | .id | select(type == "string")' "persona registry"
    for s in "${personas[@]}"; do
      if [[ -n "$ids_why" ]]; then
        flag unknown-persona "$s: $ids_why"
      elif (( ${ids[(Ie)$s]} == 0 )); then
        flag unknown-persona "$s is not a persona id in the registry"
      fi
    done
  fi

  # issue-mismatch: the block's issue is the definition's directory name
  local issue dir="${file:h:t}"
  issue="$(print -r -- "$block" | jq -r '.issue | select(type == "number" and . >= 1 and . == floor)')"
  if [[ -n "$issue" ]]; then
    if [[ "$dir" != [1-9][0-9]# ]]; then
      flag issue-mismatch "the definition's directory $dir is not an issue number, and the block says issue $issue"
    elif [[ "$dir" != "$issue" ]]; then
      flag issue-mismatch "the block says issue $issue, its directory is $dir"
    fi
  fi
fi

# stale-prose: the block's prose hash matches the prose between the sentinels
if (( layout_ok && block_ok )); then
  local stored actual
  # a digest of the wrong shape is already a schema violation, so it is not
  # compared as well
  stored="$(print -r -- "$block" \
    | jq -r '.provenance.prose_sha256? // empty | select(type == "string" and test("^[0-9a-f]{64}\\z"))' 2>/dev/null)"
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
print -r -- "feature-definition: valid"
exit 0
