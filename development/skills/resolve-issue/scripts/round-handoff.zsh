#!/usr/bin/env zsh
# round-handoff.zsh — write and read the review loop's round handoff and
# verdict files, validated against round-handoff/v1 and round-verdict/v1
# (#1934, epic #1933).
#
# Epic #1933 moves each review round's heavy work — the panel, the decided
# pass, the risk pass, the fix — into fresh subagents, so the conductor's context never holds
# reviewer output, findings or diffs. The conductor hands a job over as a
# HANDOFF file and reads back a small VERDICT file; this script is the only
# door both go through, so a subagent that writes a malformed verdict is caught
# at the boundary rather than steering the conductor. ARCHITECTURE.md
# (*Round handoff and verdict contracts*) states both contracts; this header
# restates only what the code needs to be read.
#
# Files, both inside the loop's --work-dir, never in the repository:
#   <work-dir>/handoff-<N>-<kind>.json   kind ∈ panel | fix | decide | risk
#   <work-dir>/verdict-<N>-<kind>.json
#
# ONE validator serves the writers and the readers, so nothing a reader would
# refuse can ever be written. It checks, stopping at the first failure:
#   - the schema, kind, mode (panel handoff) and trigger (fix handoff);
#   - key presence: every listed field is a required key, and an "or null"
#     field must be present WITH null — omitting it is a missing field. The one
#     exception is the fix handoff's changelist / gate_log: each is required and
#     non-null under its own trigger, absent or null under the other;
#   - no key the contract does not list for that kind;
#   - types: round an integer >= 1 (and, on read, equal to the file name's N,
#     with the name's kind equal to the object's), counts non-negative
#     integers, rule2_mandatory a bool, carry_entries items with string file,
#     dimension and title, the panel's base a non-empty string, every path
#     field absolute (worktree_root, on every kind, included — #2018), the
#     fix verdict's parked items each an {issue, ac_check, file, dimension,
#     title, settled_by} object whose ac_check agrees with the round's fix
#     handoff beside it (#3074), and its base_checks each a {base, at_base}
#     pair, with one at_base false per parked item (#3075);
#   - the settled parks (#3560): a parked item's settled_by is null or the
#     `question` of an `intent` or `gap` entry of <work-dir>/decisions-asked.json
#     (an entry of decisions-taken.json never settles a park), and, beside the
#     round's fix handoff, its file, dimension and title name a blocking item of
#     the changelist that handoff names;
#   - the conditional rules: carry_entries non-empty exactly in the carry
#     modes; a cause exactly when outcome is not ok; not_applicable on a panel
#     verdict only; the per-kind nullability rules;
#   - containment: every non-null work-dir path field, after :A resolution
#     (`..` and symlinks), lies strictly under the work-dir, and a handoff's own
#     work_dir :A-equals the directory the file sits in. A verdict carries no
#     work_dir, so its work-dir is the one it is written to (--work-dir) or read
#     from (the file's directory).
#
# One write beyond the file itself (#3560): a fix verdict that settles a park
# below Critical rewrites <work-dir>/verify-<R+1>.json, the next round's
# fix-verification carry, without that blocker, so the next panel is never
# handed it to verify. A Critical stays in the carry, settled or not.
#
# Pure function of its input and the filesystem: no GitHub, no git.
#
# Exit codes:
#   0 — ok: a writer printed the absolute path it wrote, a reader the object.
#   2 — usage error (unknown subcommand or flag, a dangling flag, a --work-dir
#       that is not a directory).
#   3 — contract rejection, a missing or unreadable --file and invalid writer
#       input included: exactly one `round-handoff:` reason on stderr, nothing
#       written and nothing printed.
#   1 — internal failure (jq missing, the atomic write failed).
#
# Usage:
#   round-handoff.zsh write-handoff --work-dir DIR   < object.json
#   round-handoff.zsh write-verdict --work-dir DIR   < object.json
#   round-handoff.zsh read-handoff  --file FILE
#   round-handoff.zsh read-verdict  --file FILE

emulate -L zsh
set -euo pipefail

usage() {
  print -u2 -r -- "usage: round-handoff.zsh write-handoff|write-verdict --work-dir DIR  < object.json"
  print -u2 -r -- "       round-handoff.zsh read-handoff|read-verdict --file FILE"
  print -u2 -r -- "exit 0 ok, 2 usage, 3 contract rejection, 1 internal."
}
reject() { print -u2 -r -- "round-handoff: $1"; exit 3; }

(( $# >= 1 )) || { usage; exit 2; }
local cmd="$1"; shift
local family="" io=""
case "$cmd" in
  write-handoff) family=handoff io=write ;;
  write-verdict) family=verdict io=write ;;
  read-handoff)  family=handoff io=read ;;
  read-verdict)  family=verdict io=read ;;
  -h|--help) usage; exit 0 ;;
  *) print -u2 -r -- "round-handoff.zsh: unknown subcommand: $cmd"; usage; exit 2 ;;
esac

local work_dir_arg="" file_arg=""
while (( $# > 0 )); do
  case "$1" in
    --work-dir|--file)
      (( $# >= 2 )) && [[ -n "$2" ]] \
        || { print -u2 -r -- "round-handoff.zsh: $1 needs a value"; exit 2; }
      if [[ "$1" == --work-dir ]]; then work_dir_arg="$2"; else file_arg="$2"; fi
      shift 2 ;;
    *) print -u2 -r -- "round-handoff.zsh: unknown arg: $1"; exit 2 ;;
  esac
done
if [[ "$io" == write ]]; then
  [[ -n "$work_dir_arg" && -z "$file_arg" ]] \
    || { print -u2 -r -- "round-handoff.zsh: $cmd takes --work-dir DIR (and no --file)"; exit 2; }
  [[ -d "$work_dir_arg" ]] \
    || { print -u2 -r -- "round-handoff.zsh: --work-dir is not a directory: $work_dir_arg"; exit 2; }
else
  [[ -n "$file_arg" && -z "$work_dir_arg" ]] \
    || { print -u2 -r -- "round-handoff.zsh: $cmd takes --file FILE (and no --work-dir)"; exit 2; }
fi

command -v jq >/dev/null 2>&1 || { print -u2 -r -- "round-handoff.zsh: jq not found on PATH"; exit 1; }

# The validator. Prints ONE object: {"error": "<reason>"} on the first failed
# check, else {"error": null, "work_dir": <the handoff's work_dir or null>,
# "contained": [<non-null work-dir path fields>]}, which the shell then resolves
# with :A. Each check is a generator that emits a reason or nothing, and
# first() stops at the first one — so a later check may rely on the types an
# earlier one established.
local -r VALIDATOR='
def isint: type == "number" and . == floor;
def nonneg: isint and . >= 0;
def abs: type == "string" and startswith("/");
def str: type == "string" and length > 0;
def has_all($ks): . as $o | [$ks[] | select(. as $k | $o | has($k) | not)];

def panel_causes: ["dimension-not-run", "render-failed", "fix-verification-null",
  "fix-verification-unreadable", "carry-unconfirmed", "plan-failed",
  "wrong-worktree-root", "empty-excerpt", "story-diff-empty", "not-applicable",
  "no-agent-tool"];

def handoff_checks:
  (if .schema != "round-handoff/v1" then "unknown schema: \(.schema | tojson)" else empty end),
  (if .kind | IN("panel", "fix", "decide", "risk") | not then "unknown kind: \(.kind | tojson)" else empty end),
  (if .kind != "panel" then empty
   elif has("mode") | not then "missing field: mode"
   elif .mode | IN("round", "carry-redispatch", "carry-repair") | not then "unknown mode: \(.mode | tojson)"
   else empty end),
  (if .kind != "fix" then empty
   elif has("trigger") | not then "missing field: trigger"
   elif .trigger | IN("awaiting-fix", "gate-red") | not then "unknown trigger: \(.trigger | tojson)"
   else empty end),
  ( ["schema", "kind", "round", "tree_id", "work_dir", "status_file"] as $common
    | { panel: ["mode", "delta_base", "carried_finding_ids", "carry_entries", "worktree_root", "base"],
        fix: ["trigger", "grant", "guidance", "rule2_mandatory", "profile_fix_rules", "worktree_root",
              "acceptance_criteria_file"],
        decide: ["aggregate_findings_file", "worktree_root", "retired_file"],
        risk: ["aggregate_findings_file", "worktree_root"] }[.kind] as $own
    | ( if .kind == "fix" then (if .trigger == "awaiting-fix" then ["changelist"] else ["gate_log"] end) else [] end ) as $trig
    | ( if .kind == "fix" then ["changelist", "gate_log"] else [] end ) as $optional
    | (has_all($common + $own + $trig) | if length > 0 then "missing field: \(.[0])" else empty end),
      (.kind as $k | ($common + $own + $optional) as $listed | [keys[] | select(IN($listed[]) | not)]
        | if length > 0 then "unlisted key for kind \($k): \(.[0])" else empty end) ),
  (if (.round | isint and . >= 1) | not then "round is not an integer >= 1: \(.round | tojson)" else empty end),
  (if (.tree_id | str) | not then "tree_id is not a non-empty string" else empty end),
  (if (.work_dir | abs) | not then "work_dir is not an absolute path" else empty end),
  (if (.status_file | abs) | not then "status_file is not an absolute path" else empty end),
  # Every kind carries worktree_root (#2018): the tree a subagent works in,
  # never its cwd. It names the story tree, so it is not a work-dir path.
  (if (.worktree_root | abs) | not then "worktree_root is not an absolute path" else empty end),
  ( select(.kind == "panel")
    | (if (.base | str) | not then "base is not a non-empty string" else empty end),
      (if .delta_base != null and (.delta_base | str | not) then "delta_base is not a string or null" else empty end),
      (if (.carried_finding_ids | type == "array" and all(.[]; type == "string")) | not
         then "carried_finding_ids is not an array of strings" else empty end),
      (if (.carry_entries | type == "array") | not then "carry_entries is not an array"
       elif any(.carry_entries[]; (type == "object" and (.file | str) and (.dimension | str) and (.title | str)) | not)
         then "carry_entries item lacks string file, dimension and title"
       elif any(.carry_entries[]; (keys - ["file", "dimension", "title"]) | length > 0)
         then "carry_entries item has an unlisted key"
       else empty end),
      (if .mode == "round" and (.carry_entries | length) > 0 then "carry_entries is non-empty in mode round"
       elif .mode != "round" and (.carry_entries | length) == 0 then "carry_entries is empty in mode \(.mode)"
       else empty end) ),
  ( select(.kind == "fix")
    | (if .grant != null and ((.grant | type == "object" and (keys == ["rounds", "severity_bar"])
            and (.rounds | isint and . >= 1) and (.severity_bar | str)) | not)
         then "grant is not {rounds, severity_bar} or null" else empty end),
      (if .guidance != null and (.guidance | type != "string") then "guidance is not a string or null" else empty end),
      (if (.rule2_mandatory | type) != "boolean" then "rule2_mandatory is not a bool" else empty end),
      (if .profile_fix_rules != null and (.profile_fix_rules | str | not)
         then "profile_fix_rules is not a string or null" else empty end),
      (if .acceptance_criteria_file != null and (.acceptance_criteria_file | abs | not)
         then "acceptance_criteria_file is not an absolute path or null" else empty end),
      (if .trigger == "awaiting-fix" then
         (if (.changelist | abs) | not then "changelist is not an absolute path (required on awaiting-fix)"
          elif .gate_log != null then "gate_log is set on trigger awaiting-fix" else empty end)
       else
         (if (.gate_log | abs) | not then "gate_log is not an absolute path (required on gate-red)"
          elif .changelist != null then "changelist is set on trigger gate-red" else empty end)
       end) ),
  ( select(.kind == "decide")
    | (if (.aggregate_findings_file | abs) | not then "aggregate_findings_file is not an absolute path" else empty end),
      (if (.retired_file | abs) | not then "retired_file is not an absolute path" else empty end) ),
  ( select(.kind == "risk")
    | (if (.aggregate_findings_file | abs) | not then "aggregate_findings_file is not an absolute path" else empty end) );

def verdict_checks:
  (if .schema != "round-verdict/v1" then "unknown schema: \(.schema | tojson)" else empty end),
  (if .kind | IN("panel", "fix", "decide", "risk") | not then "unknown kind: \(.kind | tojson)" else empty end),
  ( ["schema", "kind", "round", "outcome", "cause"] as $common
    | { panel: ["aggregate_findings_file", "carry_accounting_file", "carry_lines_file", "findings_count"],
        fix: ["fix_applied", "files_changed", "parked", "base_checks"],
        decide: ["decided_red", "decided_green", "malformed", "ran_commands_file"],
        risk: ["risk_file", "assessed_count"] }[.kind] as $own
    | (has_all($common + $own) | if length > 0 then "missing field: \(.[0])" else empty end),
      (.kind as $k | ($common + $own) as $listed | [keys[] | select(IN($listed[]) | not)]
        | if length > 0 then "unlisted key for kind \($k): \(.[0])" else empty end) ),
  (if (.round | isint and . >= 1) | not then "round is not an integer >= 1: \(.round | tojson)" else empty end),
  (if .outcome | IN("ok", "failed", "not_applicable") | not then "unknown outcome: \(.outcome | tojson)"
   elif .outcome == "not_applicable" and .kind != "panel" then "outcome not_applicable on kind \(.kind)"
   else empty end),
  ({ panel: panel_causes, fix: ["cannot-fix"], decide: ["wrong-worktree-root"],
     risk: ["wrong-worktree-root", "assessment-failed"] }[.kind] as $causes
   | if .outcome == "ok" and .cause != null then "cause is set on outcome ok"
     elif .outcome != "ok" and .cause == null then "cause is missing on outcome \(.outcome)"
     elif .cause != null and (.cause | IN($causes[]) | not)
       then "unknown cause for kind \(.kind): \(.cause | tojson)"
     else empty end),
  ( select(.kind == "panel")
    | (if .outcome == "ok" then
         (if (.aggregate_findings_file | abs) | not then "aggregate_findings_file is not an absolute path on outcome ok"
          elif (.findings_count | nonneg) | not then "findings_count is not a non-negative integer on outcome ok"
          else empty end)
       else
         (if .aggregate_findings_file != null then "aggregate_findings_file is set on outcome \(.outcome)"
          elif .findings_count != null then "findings_count is set on outcome \(.outcome)"
          else empty end)
       end),
      (if .carry_accounting_file != null and (.carry_accounting_file | abs | not)
         then "carry_accounting_file is not an absolute path or null"
       elif .carry_lines_file != null and (.carry_lines_file | abs | not)
         then "carry_lines_file is not an absolute path or null"
       elif (.carry_accounting_file == null) != (.carry_lines_file == null)
         then "carry_lines_file and carry_accounting_file are not null together"
       else empty end) ),
  ( select(.kind == "fix")
    | (if (.fix_applied | type) != "boolean" then "fix_applied is not a bool"
       elif (.files_changed | nonneg) | not then "files_changed is not a non-negative integer"
       elif (.parked | type) != "array" then "parked is not an array"
       elif any(.parked[]; (type == "object"
             and (keys == ["ac_check", "dimension", "file", "issue", "settled_by", "title"])
             and (.issue | isint and . >= 1) and (.ac_check | IN("checked", "no-ac-file"))
             and (.file | str) and (.dimension | str) and (.title | str)
             and (.settled_by == null or (.settled_by | str))) | not)
         then "parked item is not {issue, ac_check, file, dimension, title, settled_by} with ac_check checked or no-ac-file and settled_by a string or null"
       elif (.base_checks | type) != "array" then "base_checks is not an array"
       elif any(.base_checks[]; (type == "object" and (keys == ["at_base", "base"])
             and (.base | type == "string" and test("^[0-9a-f]{40}$")) and (.at_base | type == "boolean")) | not)
         then "base_checks item is not {base, at_base} with base a full commit id and at_base a bool"
       elif ([.base_checks[] | select(.at_base | not)] | length) != (.parked | length)
         then "base_checks does not hold exactly one at_base false check per parked item"
       elif .outcome != "ok" and (.fix_applied or .files_changed != 0 or (.parked | length) > 0
             or (.base_checks | length) > 0)
         then "a cannot-fix verdict must carry fix_applied false and files_changed 0, and park nothing and record no base check"
       else empty end) ),
  ( select(.kind == "decide")
    | (if .outcome == "ok" then
         (if ([.decided_red, .decided_green, .malformed] | all(nonneg)) | not
            then "decided_red, decided_green and malformed are not non-negative integers on outcome ok"
          elif (.ran_commands_file | abs) | not then "ran_commands_file is not an absolute path on outcome ok"
          else empty end)
       else
         (if [.decided_red, .decided_green, .malformed, .ran_commands_file] | any(. != null)
            then "decided_red, decided_green, malformed and ran_commands_file are not null on outcome \(.outcome)"
          else empty end)
       end) ),
  ( select(.kind == "risk")
    | (if .outcome == "ok" then
         (if (.risk_file | abs) | not then "risk_file is not an absolute path on outcome ok"
          elif (.assessed_count | nonneg) | not then "assessed_count is not a non-negative integer on outcome ok"
          else empty end)
       else
         (if [.risk_file, .assessed_count] | any(. != null)
            then "risk_file and assessed_count are not null on outcome \(.outcome)"
          else empty end)
       end) );

def contained:
  if .schema == "round-handoff/v1" then
    (if .kind | IN("decide", "risk") then [.aggregate_findings_file]
     elif .kind == "fix" then [.acceptance_criteria_file] else [] end)
  else
    [.aggregate_findings_file, .carry_accounting_file, .carry_lines_file, .ran_commands_file, .risk_file]
  end | map(select(. != null));

if type != "object" then {error: "not a JSON object"}
else
  (first(if $family == "handoff" then handoff_checks else verdict_checks end) // null) as $e
  | if $e != null then {error: $e}
    else {error: null, work_dir: (if $family == "handoff" then .work_dir else null end), contained: contained}
    end
end
'

# The raw input, from stdin (writers) or --file (readers).
local raw="" src_dir=""
if [[ "$io" == write ]]; then
  raw="$(cat)"
  src_dir="${work_dir_arg:A}"
else
  [[ -f "$file_arg" && -r "$file_arg" ]] || reject "file missing or unreadable: $file_arg"
  raw="$(<"$file_arg")"
  src_dir="${file_arg:A:h}"
fi

# -s: a stream of several documents is refused, not validated as its last one.
print -r -- "$raw" | jq -se 'length == 1' >/dev/null 2>&1 \
  || reject "input is not exactly one valid JSON document"

local result
result="$(print -r -- "$raw" | jq -c --arg family "$family" "$VALIDATOR")" \
  || { print -u2 -r -- "round-handoff.zsh: validator failed"; exit 1; }

local err
err="$(print -r -- "$result" | jq -r '.error // empty')"
[[ -z "$err" ]] || reject "$err"

local obj_kind obj_round
obj_kind="$(print -r -- "$raw" | jq -r '.kind')"
obj_round="$(print -r -- "$raw" | jq -r '.round')"
local name="${family}-${obj_round}-${obj_kind}.json"

# On read, the file name must be the one the object would be written under.
if [[ "$io" == read && "${file_arg:t}" != "$name" ]]; then
  reject "file name ${file_arg:t} does not match its round and kind (expected $name)"
fi

# A handoff's own work_dir must be the directory it sits in (or is written to).
local declared_wd
declared_wd="$(print -r -- "$result" | jq -r '.work_dir // empty')"
if [[ -n "$declared_wd" && "${declared_wd:A}" != "$src_dir" ]]; then
  reject "work_dir $declared_wd is not the directory the file is in ($src_dir)"
fi

# Containment: every work-dir path field resolves strictly under the work-dir.
local p
for p in "${(@f)$(print -r -- "$result" | jq -r '.contained[]')}"; do
  [[ -n "$p" ]] || continue
  [[ "${p:A}" == "$src_dir"/?* ]] || reject "path resolves outside the work-dir: $p"
done

# A fix verdict's ac_check must match its round's fix handoff beside it (#3074):
# `checked` when that handoff names an acceptance_criteria_file, `no-ac-file`
# when it carries null.
local sibling="$src_dir/handoff-${obj_round}-fix.json" ac_want=no-ac-file
if [[ "$family" == verdict && "$obj_kind" == fix && -f "$sibling" ]]; then
  if jq -e '.acceptance_criteria_file != null' "$sibling" >/dev/null 2>&1; then ac_want=checked; fi
  print -r -- "$raw" | jq -e --arg want "$ac_want" 'all(.parked[]; .ac_check == $want)' >/dev/null \
    || reject "a parked item's ac_check is not $ac_want, which handoff-${obj_round}-fix.json implies"
fi

# A settled park (#3560) names, in settled_by, the `question` of an `intent` or
# `gap` entry of decisions-asked.json beside the verdict: a human answer. An
# entry of decisions-taken.json, the pipeline's own record, never settles one,
# and a missing or unreadable decisions-asked.json settles nothing.
if [[ "$family" == verdict && "$obj_kind" == fix ]] \
   && print -r -- "$raw" | jq -e 'any(.parked[]; .settled_by != null)' >/dev/null; then
  local asked="$src_dir/decisions-asked.json" unsettled=""
  unsettled="$(print -r -- "$raw" | jq -r --slurpfile a "$asked" '
      ([ $a[0][]? | select(type == "object" and (.kind | IN("intent", "gap"))) | .question ]) as $qs
      | [ .parked[] | select(.settled_by != null) | .settled_by | select(IN($qs[]) | not) ] | first // empty' \
      2>/dev/null)" || unsettled="$(print -r -- "$raw" | jq -r '[.parked[] | .settled_by // empty] | first')"
  [[ -z "$unsettled" ]] \
    || reject "a parked item's settled_by names no intent or gap entry of decisions-asked.json: $unsettled"
fi

# Beside the round's fix handoff, every parked item names a blocking item of the
# changelist that handoff names (#3560): file, dimension and normalised title.
# A gate-red handoff names no changelist, so nothing it fixes can be parked.
if [[ "$family" == verdict && "$obj_kind" == fix && -f "$sibling" ]] \
   && print -r -- "$raw" | jq -e '(.parked | length) > 0' >/dev/null; then
  local clist="" unnamed=""
  clist="$(jq -r '.changelist // empty' "$sibling" 2>/dev/null)" || clist=""
  [[ -n "$clist" && -f "$clist" && -r "$clist" ]] \
    || reject "a parked item names no blocking item of the round's changelist: handoff-${obj_round}-fix.json names no readable changelist"
  unnamed="$(print -r -- "$raw" | jq -r --slurpfile c "$clist" '
      def nf: (. // "") | tostring | sub("^\\./"; "");
      def nt: (. // "") | tostring | ascii_downcase | gsub("\\s+"; " ") | sub("^ +"; "") | sub(" +$"; "");
      ([ $c[0].blocking[]? | {f: (.file | nf), d: ((.dimension // "") | tostring), t: (.title | nt)} ]) as $blk
      | [ .parked[] | select({f: (.file | nf), d: .dimension, t: (.title | nt)} as $p | ($blk | index([$p])) == null)
          | "\(.title) (\(.file), \(.dimension))" ] | first // empty' 2>/dev/null)" \
    || reject "a parked item names no blocking item of the round's changelist: $clist is not a changelist"
  [[ -z "$unnamed" ]] || reject "a parked item names no blocking item of the round's changelist: $unnamed"
fi

if [[ "$io" == read ]]; then
  print -r -- "$raw" | jq -c .
  exit 0
fi

# Atomic write: a temp file in the same directory, then a rename over the target.
local target="$src_dir/$name" tmp
tmp="$(mktemp "$src_dir/.${name}.XXXXXX")" \
  || { print -u2 -r -- "round-handoff.zsh: cannot create a temp file in $src_dir"; exit 1; }
if ! print -r -- "$raw" | jq -c . > "$tmp" || ! mv -f "$tmp" "$target"; then
  rm -f "$tmp"
  print -u2 -r -- "round-handoff.zsh: could not write $target"
  exit 1
fi
# A settled park below Critical leaves the next round's carry (#3560). The
# carry is round R's blocking array, written by the loop before this fix pass
# ran, so the park can only be subtracted here, once the verdict says it is
# settled. Matched by file, dimension and normalised title; a Critical entry is
# kept. Never fatal to the verdict, which is already written: a failure says so.
local carry="$src_dir/verify-$(( obj_round + 1 )).json"
if [[ "$family" == verdict && "$obj_kind" == fix && -s "$carry" ]] \
   && print -r -- "$raw" | jq -e 'any(.parked[]; .settled_by != null)' >/dev/null; then
  local ctmp=""
  if ctmp="$(mktemp "$src_dir/.verify-$(( obj_round + 1 )).XXXXXX")" \
     && jq -c --argjson v "$(print -r -- "$raw" | jq -c .)" '
          def nf: (. // "") | tostring | sub("^\\./"; "");
          def nt: (. // "") | tostring | ascii_downcase | gsub("\\s+"; " ") | sub("^ +"; "") | sub(" +$"; "");
          ([ $v.parked[] | select(.settled_by != null) | [(.file | nf), .dimension, (.title | nt)] ]) as $s
          | [ .[] | select((.priority == "Critical")
                           or (([(.file | nf), ((.dimension // "") | tostring), (.title | nt)] as $k
                                | $s | index([$k])) == null)) ]' "$carry" > "$ctmp" \
     && mv -f "$ctmp" "$carry"; then
    :
  else
    [[ -n "$ctmp" ]] && rm -f "$ctmp"
    print -u2 -r -- "round-handoff.zsh: could not drop the settled parks from $carry — the next round still carries them"
  fi
fi
print -r -- "$target"
