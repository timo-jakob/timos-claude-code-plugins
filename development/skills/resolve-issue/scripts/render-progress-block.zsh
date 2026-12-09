#!/usr/bin/env zsh
# render-progress-block.zsh — render one review-loop round as a human-readable
# markdown block for the loop's tail-able progress.md (#971). Pure function:
# the loop's round changelist JSON (consolidate-findings.zsh output plus the
# stamps resolve-story-loop.zsh adds after consolidation) in, markdown on
# stdout. Since #1583 the blockers line also carries the carry accounting the
# loop stamps as `carry_accounting` — `carried: confirmed N / re-raised M /
# unconfirmed K of T` on a non-empty carry — with ` / demoted by risk D` before
# ` of T` when the stamp carries a `demoted` array — nothing on an empty one, and
# `carried: (no accounting)` on a changelist that predates the stamp.
#
# Per #969 every round's block carries judgment-grade counts: the severity
# split (critical/warning on the blockers line — "suggestions" is already the
# Suggestion count), found-vs-fixed against the previous round (--prev), the
# cumulative blocking trend (--history), a per-blocker possible-false-trip line
# whenever the consolidator flagged an ESCALATING carried blocker whose matched
# prior has a different title (#913/#969), a distinct "false trip
# auto-continued" line for each identity-cleared false trip (#983). Since #1435
# it also carries a
# `- by class:` row — new_defect / incomplete_propagation / under_assertion —
# whenever the round HAS blockers and every one of them carries the
# consolidator's `class` stamp, so the human watching the tail can see whether a
# round is finding fresh defects or re-reading the last fix pass's own edits.
# Since #1921 a round whose suggestions hold risk-demoted findings (`demoted:
# true`, stamped by consolidate-findings.zsh --risk) carries a
# `- demoted by risk threshold (corner_case_risk_threshold = V): N` line and one
# `- demoted suggestion:` line per finding with its p × impact = risk — only
# when N > 0, so a run with the threshold off is byte-identical. In an
# extension round (#2577, stamps carrying `bar: "extension"`) the count line reads
# `- demoted by the extension bar (effective threshold = V): N` instead.
#
# The new/carried split (and everything derived from it: fixed-since, the
# escalating possible-false-trip lines) is rendered ONLY when every blocker
# carries the #913 per-item non_converging stamp; a stamp-less (pre-#913) or
# mixed producer gets totals only — no label rather than a confident wrong one.
# An EMPTY blocking array counts as stamped (carried is determinately 0 with no
# per-item stamps to consult), so the converged round still reports what its fix
# pass cleared. The #983 auto-continued false-trip line renders off the direct
# per-item false_trip flag with NO stamp gate — an absent flag (a pre-#983
# changelist) simply yields no line.
#
# Usage: render-progress-block.zsh --changelist FILE --round N --verdict TEXT
#          [--prev FILE] [--history FILE] [--possible-false-trip-continued]
#          [--budget M --finished STEP (--next STEP | --ending STATUS)
#           [--closing-sweep] [--estimate LINE]...]
#   --prev     the PREVIOUS round changelist (same schema) — enables the
#              "fixed since round N-1" count
#   --history  the loop history.jsonl INCLUDING this round — enables the
#              cumulative blocking trend line
#   --possible-false-trip-continued
#              (#1498) this round's escalating possible-false-trip set was
#              AUTO-CONTINUED rather than escalated. A boolean the LOOP supplies,
#              because this renderer is a pure function of the changelist and the
#              changelist carries no record of which way the ladder went. Without
#              it the output is byte-identical to before the flag existed.
#   The round-boundary inputs (#3447) — the root's second call, after a round
#   returns, printed to the human rather than appended to progress.md. Given
#   any of them, --budget, --finished and exactly one of --next / --ending are
#   required, and the block gains, after its verdict line:
#     - round N of M            (M = --budget, which the root reads from the
#                                status JSON as workflow-round.md says;
#                                --closing-sweep appends " (closing sweep)")
#     - finished: STEP
#     - next: STEP              or, with --ending,
#     - next: none, the loop ended STATUS
#     <each --estimate LINE, verbatim, in the order given>
#   --budget   a positive integer
#   --finished, --next  a round step: panel, gate, decide, risk, loop or fix
#   --ending   the loop status the run ended on (upper case and _ only)
#   --estimate one line, printed verbatim and never added up, that as a whole
#              must match one of narrate-estimate.zsh's own formats or be the
#              literal 'gate: reused (tree <hex id>)': anything else, or a line
#              break, exits 2. Refused with --ending, since no further round
#              follows.
#   Without them the output is byte-identical to before they existed, so the
#   loop's own call and progress.md do not change.
# Exit: 0 ok · 2 usage · 1 missing/empty/invalid changelist, prev, or history

emulate -L zsh
setopt nounset pipefail

# Every value flag is guarded (#1481), the same helper consolidate-findings.zsh
# and resolve-story-loop.zsh use. A bare `$2` under `nounset` aborts a trailing
# value flag with zsh's raw "parameter not set" and exit 1 — the code this
# script reserves for bad INPUT, not a bad call — and the unquoted `--prev $VAR`
# idiom with VAR unset makes the next flag the value: `--prev --history H`
# would read `--history` as the previous changelist.
_need_val() {  # $1 = flag, $2 = remaining arg count, $3 = candidate value
  [[ $2 -ge 2 ]] || {
    print -u2 -- "render-progress-block: $1 requires a value"; exit 2 }
  [[ "$3" != --* ]] || {
    print -u2 -- "render-progress-block: $1 requires a value (got the flag $3)"; exit 2 }
  [[ -n "$3" ]] || {
    print -u2 -- "render-progress-block: $1 requires a non-empty value"; exit 2 }
}

local changelist="" round="" verdict="" prev="" hist="" pftc=0
local budget="" finished="" next_step="" ending="" sweep=0 boundary=0
local -a estimates=()
while [[ $# -gt 0 ]]; do
  case "$1" in
  --changelist) _need_val "$1" $# "${2:-}"; changelist="$2"; shift 2 ;;
  --round) _need_val "$1" $# "${2:-}"; round="$2"; shift 2 ;;
  --verdict) _need_val "$1" $# "${2:-}"; verdict="$2"; shift 2 ;;
  --prev) _need_val "$1" $# "${2:-}"; prev="$2"; shift 2 ;;
  --history) _need_val "$1" $# "${2:-}"; hist="$2"; shift 2 ;;
  --possible-false-trip-continued) pftc=1; shift ;;
  --budget) _need_val "$1" $# "${2:-}"; budget="$2"; boundary=1; shift 2 ;;
  --finished) _need_val "$1" $# "${2:-}"; finished="$2"; boundary=1; shift 2 ;;
  --next) _need_val "$1" $# "${2:-}"; next_step="$2"; boundary=1; shift 2 ;;
  --ending) _need_val "$1" $# "${2:-}"; ending="$2"; boundary=1; shift 2 ;;
  --closing-sweep) sweep=1; boundary=1; shift ;;
  --estimate) _need_val "$1" $# "${2:-}"; estimates+=("$2"); boundary=1; shift 2 ;;
  -h|--help) print -r -- "usage: render-progress-block.zsh --changelist FILE --round N --verdict TEXT [--prev FILE] [--history FILE] [--possible-false-trip-continued] [--budget M --finished STEP (--next STEP | --ending STATUS) [--closing-sweep] [--estimate LINE]...]"; exit 0 ;;
  -*) print -u2 -- "unknown flag: $1"; exit 2 ;;
  *) print -u2 -- "unexpected argument: $1"; exit 2 ;;
  esac
done
[[ -n "$changelist" && -n "$round" && -n "$verdict" ]] || {
  print -u2 -- "usage: render-progress-block.zsh --changelist FILE --round N --verdict TEXT [--prev FILE] [--history FILE] [--possible-false-trip-continued]"; exit 2 }
[[ "$round" == <-> && "$round" != 0* ]] && (( round >= 1 )) || {
  print -u2 -- "render-progress-block: --round must be a positive integer (got: $round)"; exit 2 }
# the round-boundary inputs (#3447): all or nothing, and every value checked,
# so a block never names a step, a budget or an estimate nobody supplied
local boundary_json='[]'
if (( boundary )); then
  _bad() { print -u2 -- "render-progress-block: $1"; exit 2 }
  [[ -n "$budget" ]] || _bad "the round-boundary inputs need --budget"
  [[ "$budget" == <-> && "$budget" != 0* ]] && (( budget >= 1 )) \
    || _bad "--budget must be a positive integer (got: $budget)"
  local -a round_steps=(panel gate decide risk loop fix)
  [[ -n "$finished" ]] || _bad "the round-boundary inputs need --finished"
  (( ${round_steps[(Ie)$finished]} )) || _bad "--finished must be a round step: ${round_steps[*]} (got: $finished)"
  [[ -n "$next_step" || -n "$ending" ]] || _bad "the round-boundary inputs need --next or --ending"
  [[ -z "$next_step" || -z "$ending" ]] || _bad "--next and --ending exclude each other"
  [[ -z "$next_step" ]] || (( ${round_steps[(Ie)$next_step]} )) \
    || _bad "--next must be a round step: ${round_steps[*]} (got: $next_step)"
  [[ -z "$ending" || "$ending" =~ '^[A-Z][A-Z_]*$' ]] || _bad "--ending must be a loop status (got: $ending)"
  (( ${#estimates} == 0 )) || [[ -z "$ending" ]] \
    || _bad "--estimate is refused with --ending: no further round follows"
  # the whole line, in narrate-estimate.zsh's own formats, or a reused gate
  local est_re='^(estimate for (gate|panel|decide|risk|fix): (prior — median [0-9]+m[0-9]{2}s, p80 [0-9]+m[0-9]{2}s over [0-9]+ past runs( \([a-z]+ gate, scaled to jobs=[0-9]+\))?|live — .+|no estimate \((no data|telemetry unreadable|estimator error)\))|gate: reused \(tree [0-9a-f]+\))$'
  local e
  for e in "${estimates[@]}"; do
    [[ "$e" != *$'\n'* && "$e" != *$'\r'* ]] || _bad "--estimate must be one line"
    [[ "$e" =~ $est_re ]] || _bad "--estimate must be a narrate-estimate.zsh line or 'gate: reused (tree <id>)' (got: $e)"
  done
  local round_line="- round $round of $budget"
  (( sweep )) && round_line+=" (closing sweep)"
  local -a lines=("$round_line" "- finished: $finished")
  if [[ -n "$ending" ]]; then
    lines+=("- next: none, the loop ended $ending")
  else
    lines+=("- next: $next_step" "${estimates[@]}")
  fi
  boundary_json=$(jq -nc '$ARGS.positional' --args -- "${lines[@]}") || {
    print -u2 -- "render-progress-block: cannot encode the round-boundary lines"; exit 1 }
fi

[[ -s "$changelist" ]] || {
  print -u2 -- "render-progress-block: changelist missing or empty: $changelist"; exit 1 }

local prev_json='null'
if [[ -n "$prev" ]]; then
  (( round >= 2 )) || {
    print -u2 -- "render-progress-block: --prev requires --round >= 2 (there is no round 0 to have fixed since)"; exit 2 }
  [[ -s "$prev" ]] || {
    print -u2 -- "render-progress-block: --prev missing or empty: $prev"; exit 1 }
  jq -e 'type == "object"' "$prev" >/dev/null 2>&1 || {
    print -u2 -- "render-progress-block: invalid --prev JSON: $prev"; exit 1 }
  prev_json=$(<"$prev")
fi

# the trend is the blocking count per round, in order, from history.jsonl
local trend_json='[]'
if [[ -n "$hist" ]]; then
  [[ -s "$hist" ]] || {
    print -u2 -- "render-progress-block: --history missing or empty: $hist"; exit 1 }
  trend_json=$(jq -sc '[ .[].blocking ]' "$hist" 2>/dev/null) || {
    print -u2 -- "render-progress-block: invalid --history JSONL: $hist"; exit 1 }
fi

# The stamped/carried/new/fixed derivation below is one of THREE copies that
# must stay in lockstep — the same logic lives in build-escalation.zsh (the
# per-round table) and build-telemetry-record.zsh (findings_by_round); change
# all three together (#969).
jq -r --arg ts "$(date +%H:%M:%S)" --argjson r "$round" --arg v "$verdict" \
   --argjson prev "$prev_json" --argjson trend "$trend_json" --argjson pftc "$pftc" \
   --argjson boundary "$boundary_json" '
  # untrusted reviewer-produced text must not be able to forge progress lines
  # or break out of its markdown span — neutralize newlines and backticks
  def safe: tostring | gsub("[\r\n`]"; " ") | .[0:200];
  def dimlabel: if . == null or . == "" then "?" else safe end;
  (.blocking // []) as $blk
  # an EMPTY blocking array needs no per-item stamps for carried=0 to be
  # correct — same predicate as the two sibling copies, so the converged
  # round still gets its fixed-since line
  | ((($blk | length) == 0) or ([ $blk[] | has("non_converging") ] | all)) as $stamped
  | (if $stamped then ($blk | map(select(.non_converging == true)) | length) else null end) as $carried
  # fixed-since counts DISTINCT matched priors, not current carried items —
  # two current blockers matching the same prior must not hide a genuinely
  # fixed second prior (an item without matched_prior falls back to its own
  # identity, degrading to the per-item count). File AND dimension are part
  # of the identity: the match window guarantees prior.file == item.file and
  # prior.dimension == item.dimension, and dropping either would collapse
  # same-titled priors across files or across dimensions.
  | (if $stamped then ($blk | map(select(.non_converging == true)
        | {file, dimension, mp: (.matched_prior // {line, title})})
      | unique_by([.file, .dimension, .mp.line, .mp.title]) | length)
     else null end) as $carried_priors
  # minuend/denominator read the prior blocking ARRAY, not summary.blocking —
  # the same source of truth as the two sibling copies
  | (if $prev != null then (($prev.blocking // []) | length) else null end) as $prev_blocking
  | (if ($prev_blocking != null) and ($carried_priors != null)
     then (($prev_blocking - $carried_priors) | if . < 0 then 0 else . end)
     else null end) as $fixed
  | (if $stamped then [ $blk[] | select((.non_converging == true) and (.possible_false_trip == true)) ] else [] end) as $ftrips
  # verified false trips (#983): a proximity match identity cleared as a
  # genuinely different finding — the loop AUTO-CONTINUES on these (no escalation,
  # no human grant), so they render distinctly from the escalating $ftrips above.
  # A direct flag, no $stamped gate: a pre-#983 changelist simply lacks it.
  | ([ $blk[] | select(.false_trip == true) ]) as $auto_ftrips
  # residue classes (#1435): where the blockers of this round came from.
  # Rendered only when there ARE blockers AND every one carries the stamp — an
  # unstamped (pre-#1435, or fix-touched-less) round gets NO row rather than
  # three zeros, the same honest-gap convention the new/carried split follows.
  # The empty-blocking case is excluded too: "new_defect 0,
  # incomplete_propagation 0, under_assertion 0" on a clean round is noise, not
  # information. NB: no apostrophes in this block — the program is
  # single-quoted.
  | (if (($blk | length) > 0) and ([ $blk[] | has("class") ] | all) then $blk else null end) as $classed
  # risk-demoted findings (#1921): Warnings the conductor assessed below
  # corner_case_risk_threshold, logged as suggestions instead of fixed. They sit
  # in suggestions, not blocking, so without these lines the human would read a
  # blocker that vanished as a fixed one. A direct per-item flag with NO stamp
  # gate, rendered only when the count is non-zero — so a run with the
  # threshold off is byte-identical to before the flag existed. NB: no
  # apostrophes in this block — the program is single-quoted.
  | ([ (.suggestions // [])[] | select(.demoted == true) ]) as $demoted
  | "## Round \($r) — \(if (.summary.blocking // 0) == 0 then "no blockers" else "blockers remain" end) (\($ts))",
    ("- blockers: \(.summary.blocking // 0)"
     + (if (.summary.blocking // 0) > 0 then " (critical: \(.summary.critical // 0), warning: \(.summary.high // 0))" else "" end)
     + (if ($carried != null) and ((.summary.blocking // 0) > 0)
        then " (new: \(($blk | length) - $carried), carried: \($carried))" else "" end)
     + ", conflicts: \(.summary.conflicts // 0), suggestions: \(.summary.low // 0)"
     # carry accounting (#1583): how the carried blockers of the previous round
     # were accounted for by the reviewers of this one — confirmed / re-raised /
     # unconfirmed of the carry total. Three cases, deliberately distinct: a
     # stamped round with a non-empty carry renders the triple; a stamped round
     # with NOTHING carried (round 1, an empty-carry delta) renders no fragment,
     # since there was nothing to account for; and an UNSTAMPED changelist (one
     # the loop wrote before the stamp existed) renders "(no accounting)" rather
     # than three zeros, because zeros would read as a verified-clean carry the
     # round never performed. NB: no apostrophes here — the program is
     # single-quoted.
     + (if has("carry_accounting") then
          (if (.carry_accounting.total // 0) > 0 then
             ", carried: confirmed \(.carry_accounting.confirmed | length) / re-raised \(.carry_accounting.re_raised | length) / unconfirmed \(.carry_accounting.unconfirmed | length)"
             + (if (.carry_accounting.demoted // [] | length) > 0 then " / demoted by risk \(.carry_accounting.demoted | length)" else "" end)
             + " of \(.carry_accounting.total)"
           else "" end)
        else ", carried: (no accounting)" end)),
    (if $fixed != null then
       "- fixed since round \($r - 1): \($fixed) of \($prev_blocking)"
     else empty end),
    (if ($trend | length) >= 2 then
       "- trend: blocking " + ($trend | map(tostring) | join(" → "))
     else empty end),
    (if ($blk | length) > 0 then
       "- by dimension: " + ($blk | group_by(.dimension // "") | map("\(.[0].dimension | dimlabel) \(length)") | join(", "))
     else empty end),
    (if $classed != null then
       "- by class: new_defect \([ $classed[] | select(.class == "new_defect") ] | length)"
       + ", incomplete_propagation \([ $classed[] | select(.class == "incomplete_propagation") ] | length)"
       + ", under_assertion \([ $classed[] | select(.class == "under_assertion") ] | length)"
     else empty end),
    # an extension round (#2577) demotes against the extension bar, which may
    # differ from corner_case_risk_threshold or apply with it off — so the line
    # names that bar and the effective threshold its stamps record
    (if ($demoted | length) > 0 then
       (if $demoted[0].risk_assessment.bar == "extension"
        then "- demoted by the extension bar (effective threshold = \($demoted[0].risk_assessment.threshold // "?" | safe)): \($demoted | length)"
        else "- demoted by risk threshold (corner_case_risk_threshold = \($demoted[0].risk_assessment.threshold // "?" | safe)): \($demoted | length)" end)
     else empty end),
    ($demoted[] | "- demoted suggestion: `\(.file | safe)\(if (.line | type) == "number" then ":\(.line)" else "" end)` [\(.dimension | dimlabel)] \"\(.title | safe)\""
       + " — p \(.risk_assessment.p) × impact \(.risk_assessment.impact) = risk \(.risk_assessment.risk) < \(.risk_assessment.threshold // "?" | safe)"),
    # ...and since #1498 the SAME set renders one of two ways, decided by the
    # loop rather than by the changelist: a round whose escalating set was
    # AUTO-CONTINUED (every match ambiguous, none Critical, none continued
    # before) says so, because "may be a NEW finding" alone would leave the
    # human wondering why the run did not stop. The flag is how the loop tells
    # the renderer which way the ladder went; without it the output is
    # byte-identical to before the flag existed. The separate
    # `- false trip auto-continued (#983): ...` line below is untouched and
    # stays visibly distinct — that one renders off the direct `false_trip`
    # flag, on a set this one can never contain (a false trip is
    # `non_converging: false`).
    # (NB: no apostrophes in this block — the program is single-quoted.)
    ($ftrips[] | (if $pftc == 1 then "- possible false trip auto-continued (#1498): " else "- possible false trip: " end)
       + "`\(.file | safe)\(if (.line | type) == "number" then ":\(.line)" else "" end)` [\(.dimension | dimlabel)] matched prior-round blocker"
       + (if ((.matched_prior.line | type) == "number") and ((.line | type) == "number")
          then " at line \(.matched_prior.line)" else " file-wide" end)
       + " (\"\(.matched_prior.title // "" | safe)\") but the titles differ — may be a NEW finding inside the match window, not a stuck one"
       + (if $pftc == 1 then "; continued once without a human grant, and a second ambiguous match on this identity escalates" else "" end)),
    ($auto_ftrips[] | "- false trip auto-continued (#983): `\(.file | safe)\(if (.line | type) == "number" then ":\(.line)" else "" end)` [\(.dimension | dimlabel)] landed in the match window of prior-round blocker"
       + (if ((.matched_prior.line | type) == "number") then " at line \(.matched_prior.line)" else " (file-wide)" end)
       + " (\"\(.matched_prior.title // "" | safe)\") but shares no title terms — treated as a NEW blocker, not a stuck one; no escalation, no human grant consumed"),
    "- \($v)",
    # the round-boundary lines (#3447), already checked above; [] without them
    $boundary[],
    ""
' "$changelist" || { print -u2 -- "render-progress-block: invalid changelist JSON"; exit 1 }
