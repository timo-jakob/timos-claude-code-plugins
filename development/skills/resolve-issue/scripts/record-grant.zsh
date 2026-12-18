#!/usr/bin/env zsh
# record-grant.zsh — persist a human's round grant as the work-dir's ceiling
# (issue #1576, epic #1431).
#
# Why: `reference/interactive/extension-grant.md` step 5 tells the conductor to
# resume the loop with "ceiling raised by 3". That number lived ONLY in the
# conductor's memory, across a context that compacts — and in session b27006c9
# (#1558) it was lost:
# the human granted +3 at round 2 and the loop kept being invoked at the default
# ceiling of 5 for two more rounds. Had round 5 tripped the ceiling, the run
# would have reported BUDGET_EXHAUSTED at 5/5 with the grant already spent,
# asking the human for rounds they had already given. This script makes the
# grant MECHANICAL: it writes the granted ceiling into the work-dir, where
# `resolve-story-loop.zsh --resume` reads it, so a conductor that forgets the
# number cannot resume under the old ceiling.
#
# It is deliberately a SEPARATE script rather than a side effect bolted onto
# build-escalation.zsh: that script is a pure renderer, its two call sites both
# run BEFORE the human answers (the step-1 summary and the escalation comment),
# and a renderer that mutates run state is exactly the hidden coupling that
# produced this bug. One writer, one job, its own tests.
#
# Usage:
#   record-grant.zsh --work-dir DIR --status FILE --add N [--source human|automatic]
#                    [--guided | --rung 1|2 | --drafted VERDICT]
#     --work-dir  the loop's work-dir — the granted ceiling is written to
#                 <work-dir>/.max-rounds
#     --status    the loop's status JSON, read for the BASE ceiling
#     --add       how many rounds the human granted (a positive integer). The
#                 delta is EXPLICIT on purpose: the conductor's cumulative
#                 grants counter is stateless prose, so two invocations at the
#                 same count are indistinguishable and no delta can be inferred
#                 from it. This script never reads that counter.
#     --source    who granted it (#2576): `human` (the default — the attended
#                 interactive extension) or `automatic` (the unattended grant a
#                 passing convergence verdict buys, build-escalation.zsh
#                 --format verdict). Every grant is appended to the work-dir's
#                 grant ledger, <work-dir>/grants.jsonl, one JSON line
#                 {source, add, ceiling, original_max_rounds, round} — `add` is
#                 the rise actually written, after any cut or clamp, and
#                 `round` (#3541) the status JSON's `rounds`, the round the
#                 grant was recorded in — which the loop counts by source into
#                 its status JSON and telemetry.
#     --guided    (#3076) the automatic grant is the run's self-guided retry,
#                 the one a `stuck` verdict buys when build-escalation.zsh
#                 --format verdict reports `self_guided.eligible`. Automatic
#                 grants only. The ledger line carries `"guided": true`, which
#                 is how the verdict and the loop know the retry was taken. A
#                 ledger that already holds a guided line refuses a second one
#                 with exit 4 and writes nothing: the retry is once per run.
#     --rung      (#3541) the automatic grant is bought by the guidance rung in
#                 force (1 or 2, guidance-rung.zsh), the one
#                 build-escalation.zsh --format verdict reports as
#                 `rung_grant.eligible`. Automatic grants only, and never with
#                 --guided. The ledger line carries `"rung": N`. A ledger that
#                 already holds a line naming that rung refuses a second one
#                 with exit 5 and writes nothing: a rung buys one grant.
#     --drafted   (#3731) the automatic grant is the drafted-guidance grant:
#                 VERDICT is the file holding build-escalation.zsh --format
#                 verdict's output, whose `drafted_grant` must be eligible
#                 (exit 2 otherwise). Automatic grants only, and never with
#                 --guided or --rung. The ledger line carries `"drafted":
#                 [KEY, ...]`, the verdict's `drafted_grant.blockers`, which is
#                 how the verdict and the loop know which carried blockers ran
#                 under their own drafted guidance. A ledger whose `drafted`
#                 lines already name one of those keys refuses with exit 6 and
#                 writes nothing: the grant is once per carried blocker.
#
# The automatic cap (#2576): an AUTOMATIC grant, a rung-bought one included
# (#3541), never takes the ceiling past
# 2 x the original --max-rounds — the `max_rounds` of the status JSON at the
# run's first grant, carried in every ledger line as `original_max_rounds`. A
# grant that would cross it is cut to the remaining headroom; with no headroom
# nothing is written, nothing is printed on stdout, and the exit is 3. Human
# grants keep today's rules. The cap bounds the GRANTS only: the one
# closing-sweep round the loop grants beyond its ceiling (#1434) may still
# follow a capped grant, once — the safety net is never skipped for the cap.
#
# The BASE ceiling is the one ACTUALLY IN FORCE, floored by any grant this
# work-dir already carries:
#   max(existing <work-dir>/.max-rounds when present and valid,
#       .effective_max_rounds                       <- preferred (#1576)
#         ... or .max_rounds + (1 when .closing_sweep_granted else 0)
#             when the status file predates that key)
# so repeat grants COMPOUND (a second +3 on an already-granted 8 yields 11, not
# 8), and a run whose closing sweep was granted its one extra round (#1434) is
# already one past `max_rounds` — which is what step 5's own prose says the
# remainder is measured from. Taking `.max_rounds` alone would silently buy one
# round fewer than the human was told they were getting.
#
# Prints the new ceiling — and nothing else — on stdout.
#
# Exit codes: 0 ok · 2 usage · 1 internal (unreadable status JSON, jq missing,
#             a write that failed) · 3 an automatic grant with no headroom left
#             under its cap (nothing written) · 4 a second self-guided retry
#             (--guided on a ledger that already holds one; nothing written) ·
#             5 a second grant bought by one rung (--rung N on a ledger that
#             already holds a line naming rung N; nothing written) ·
#             6 a second drafted-guidance grant for a carried blocker
#             (--drafted on a ledger whose drafted lines already name one of
#             its keys; nothing written)

emulate -L zsh
setopt nounset pipefail

local work_dir="" status_file="" add="" source="human" guided=0 rung= drafted_file=""
# A DANGLING value flag (`--add` as the last word — the shape a caller produces
# from an unquoted empty variable) must not reach `shift 2`: zsh refuses the
# shift, returns 1 and leaves the positional parameters UNCHANGED, so with no
# errexit the while loop re-enters the same arm and spins forever, hanging the
# conductor's tool call instead of reporting a usage error. resolve-story-loop.zsh
# guards its own parser the same way, for the same reason.
_need_val() {   # $1 = flag, $2 = remaining argc, $3 = the candidate value
  (( $2 >= 2 )) || { print -u2 -- "record-grant: $1 requires a value"; exit 2 }
  # An EXPLICIT empty value (`--add "$VAR"` with VAR unset) is the same caller
  # mistake wearing quotes, and deserves the same diagnostic rather than the
  # later "is required", which reads as though the flag was never passed.
  [[ -n "$3" ]] || { print -u2 -- "record-grant: $1 requires a value (got an empty one)"; exit 2 }
  # ...and a following FLAG is not a value: `--add --work-dir X` would otherwise
  # silently take `--work-dir` as the delta and fail the shape check with a
  # baffling diagnostic.
  [[ "$3" != --* ]] || { print -u2 -- "record-grant: $1 requires a value (got the flag $3)"; exit 2 }
}
while [[ $# -gt 0 ]]; do
  case "$1" in
  --work-dir) _need_val "$1" $# "${2:-}"; work_dir="$2"; shift 2 ;;
  --status) _need_val "$1" $# "${2:-}"; status_file="$2"; shift 2 ;;
  --add) _need_val "$1" $# "${2:-}"; add="$2"; shift 2 ;;
  --source) _need_val "$1" $# "${2:-}"; source="$2"; shift 2 ;;
  --guided) guided=1; shift ;;
  --rung) _need_val "$1" $# "${2:-}"; rung="$2"; shift 2 ;;
  --drafted) _need_val "$1" $# "${2:-}"; drafted_file="$2"; shift 2 ;;
  -h|--help)
    print -r -- "usage: record-grant.zsh --work-dir DIR --status FILE --add N [--source human|automatic] [--guided | --rung 1|2 | --drafted VERDICT]"
    exit 0 ;;
  -*) print -u2 -- "unknown flag: $1"; exit 2 ;;
  *) print -u2 -- "unexpected argument: $1"; exit 2 ;;
  esac
done

local usage="usage: record-grant.zsh --work-dir DIR --status FILE --add N [--source human|automatic] [--guided | --rung 1|2 | --drafted VERDICT]"
[[ -n "$work_dir" ]] || { print -u2 -- "record-grant: --work-dir is required
$usage"; exit 2 }
[[ -n "$status_file" ]] || { print -u2 -- "record-grant: --status is required
$usage"; exit 2 }
[[ -n "$add" ]] || { print -u2 -- "record-grant: --add is required
$usage"; exit 2 }
# The same shape check the loop applies to its own ceiling flag: `<->` accepts
# leading zeros that JSON forbids and arbitrarily long digit strings that
# overflow, so bound the width too and normalise with 10# below.
[[ "$add" == <-> ]] && [[ ${#add} -le 18 ]] && (( 10#$add >= 1 )) || {
  print -u2 -- "record-grant: --add must be a positive integer of at most 18 digits (got: $add)"; exit 2 }
[[ "$source" == human || "$source" == automatic ]] || {
  print -u2 -- "record-grant: --source must be human or automatic (got: $source)"; exit 2 }
(( ! guided )) || [[ "$source" == automatic ]] || {
  print -u2 -- "record-grant: --guided is for --source automatic only (the self-guided retry, #3076)"; exit 2 }
[[ -z "$rung" || "$rung" == 1 || "$rung" == 2 ]] || {
  print -u2 -- "record-grant: --rung must be 1 or 2 (got: $rung)"; exit 2 }
[[ -z "$rung" ]] || [[ "$source" == automatic ]] || {
  print -u2 -- "record-grant: --rung is for --source automatic only (the rung-bought grant, #3541)"; exit 2 }
[[ -z "$rung" ]] || (( ! guided )) || {
  print -u2 -- "record-grant: --rung and --guided are two different grants; pass one"; exit 2 }
[[ -z "$drafted_file" ]] || [[ "$source" == automatic ]] || {
  print -u2 -- "record-grant: --drafted is for --source automatic only (the drafted-guidance grant, #3731)"; exit 2 }
[[ -z "$drafted_file" ]] || { (( ! guided )) && [[ -z "$rung" ]] } || {
  print -u2 -- "record-grant: --drafted, --guided and --rung are different grants; pass one"; exit 2 }
[[ -d "$work_dir" ]] || { print -u2 -- "record-grant: --work-dir is not a directory: $work_dir"; exit 2 }
[[ -s "$status_file" ]] || { print -u2 -- "record-grant: status file missing or empty: $status_file"; exit 1 }

whence -p jq >/dev/null 2>&1 || { print -u2 -- "record-grant: jq is required"; exit 1 }

# The drafted-guidance grant (#3731) records the carried blockers it guides,
# read from the verdict that judged it eligible. A verdict that is not one, or
# that refused the grant, is the caller's mistake: nothing is written.
local drafted_keys="null"
if [[ -n "$drafted_file" ]]; then
  [[ -s "$drafted_file" ]] || { print -u2 -- "record-grant: --drafted verdict file missing or empty: $drafted_file"; exit 2 }
  drafted_keys=$(jq -c 'if (.drafted_grant.eligible == true)
      and ((.drafted_grant.blockers | type) == "array") and ((.drafted_grant.blockers | length) > 0)
      and (.drafted_grant.blockers | all(type == "string" and test("\\S")))
    then (.drafted_grant.blockers | unique) else empty end' "$drafted_file" 2>/dev/null) || drafted_keys=""
  [[ "$drafted_keys" == \[* ]] || {
    print -u2 -- "record-grant: --drafted needs a verdict whose drafted_grant is eligible and names its carried blockers: $drafted_file"; exit 2 }
fi

add=$(( 10#$add ))

# Read every field in ONE jq invocation: two reads of the same path can
# disagree if the file is rewritten between them, and an unguarded second read
# that fails would silently land the grant a round low — the exact undercount
# this header warns about.
#
# One field per LINE with an explicit `-` for absent, never `@tsv` into
# `read`: tab is IFS-whitespace, so `read` collapses a run of them and an
# ABSENT middle field silently shifts every later one into the wrong variable
# — which read `closing_sweep_granted` as empty and quietly dropped the +1.
local status_fields=""
status_fields=$(jq -r '[(.max_rounds // "-"), (.effective_max_rounds // "-"), (.closing_sweep_granted // false), (.rounds // "-")] | .[]' "$status_file" 2>/dev/null) || {
  print -u2 -- "record-grant: invalid status JSON: $status_file"; exit 1 }
local -a status_arr=("${(f)status_fields}")
local base_max="${status_arr[1]:-}" eff_max="${status_arr[2]:-}" granted="${status_arr[3]:-}" at_round="${status_arr[4]:-}"
# The round the grant is recorded in (#3541): the status JSON's `rounds`. One
# that does not read as a bounded integer is recorded as null, never guessed.
if [[ "$at_round" == <-> ]] && (( ${#at_round} <= 18 )); then
  at_round=$(( 10#$at_round ))
else
  at_round="null"
fi

[[ "$base_max" == <-> ]] && [[ ${#base_max} -le 18 ]] || {
  print -u2 -- "record-grant: status JSON has no usable max_rounds (got: ${base_max:-<absent>}) in $status_file"; exit 1 }
base_max=$(( 10#$base_max ))

# The base is the ceiling ACTUALLY IN FORCE, so a grant always adds to what the
# human was just told the run was working under.
#
# `effective_max_rounds` (#1576) is that number directly and is preferred
# whenever the loop emitted it. The `max_rounds + closing_sweep_granted`
# fallback reconstructs it for a status file written before this key existed —
# and only approximately, since it cannot see a grant the sidecar already
# carried. That is why the existing-sidecar floor below still applies to BOTH
# paths: on the fallback path it is the only thing that keeps a second grant
# from recomputing off the command line and buying nothing.
local base=0
if [[ "$eff_max" == <-> ]] && (( ${#eff_max} <= 18 )); then
  base=$(( 10#$eff_max ))
else
  base=$base_max
  # `closing_sweep_granted` is always present since #1434, but an OLDER status
  # file predates the key — `// false` reads that as "no grant", which is the
  # correct reading rather than an error.
  [[ "$granted" == "true" ]] && base=$(( base_max + 1 ))
fi

# An EXISTING sidecar is the base when it is higher, so a second grant on this
# loop compounds instead of recomputing from the command line the first grant
# already left behind. A garbage one is ignored rather than fatal — the same
# fail-quiet direction the loop's own reader takes, and the loop re-diagnoses it
# loudly on the next resume anyway.
local max_rounds_file="$work_dir/.max-rounds"
if [[ -s "$max_rounds_file" ]]; then
  local existing=""
  existing=$(<"$max_rounds_file")
  # Strip only the ENDS, exactly as resolve-story-loop.zsh's reader of this same
  # file does. Collapsing internal whitespace too would repair a multi-token
  # file into a number nobody wrote (`8\n3` -> `83`) — and because the two ends
  # would then disagree about the same bytes, the writer would compound a value
  # the reader refuses.
  existing="${existing#"${existing%%[![:space:]]*}"}"
  existing="${existing%"${existing##*[![:space:]]}"}"
  if [[ "$existing" == <-> ]] && (( ${#existing} <= 18 )); then
    (( 10#$existing > base )) && base=$(( 10#$existing ))
  else
    print -u2 -- "record-grant: ignoring an unreadable ceiling in $max_rounds_file (got: ${existing:-<empty>}) — basing the grant on the status JSON"
  fi
fi

local new_max=$(( base + add ))

# The run's ORIGINAL ceiling: the first ledger line's, else this status JSON's
# max_rounds (this is the run's first grant). A ledger line that does not read
# as a bounded integer is ignored, the fail-quiet direction the sidecar takes.
local ledger="$work_dir/grants.jsonl" original=$base_max
if [[ -s "$ledger" ]]; then
  local first_orig=""
  first_orig=$(head -n 1 -- "$ledger" | jq -r '.original_max_rounds // empty' 2>/dev/null)
  if [[ "$first_orig" == <-> ]] && (( ${#first_orig} <= 18 )); then
    original=$(( 10#$first_orig ))
  fi
fi

# Once per run (#3076): a guided line already in the ledger refuses a second
# self-guided retry before anything is written. An unreadable line is no
# evidence of one, the same fail-quiet reading the ledger gets above.
if (( guided )) && [[ -s "$ledger" ]]; then
  local prior_guided=""
  prior_guided=$(jq -R 'fromjson? | select(type == "object" and .guided == true)' "$ledger" 2>/dev/null | jq -s 'length' 2>/dev/null)
  if [[ "$prior_guided" == <-> ]] && (( prior_guided > 0 )); then
    print -u2 -- "record-grant: no self-guided retry — this run already took its one (a guided line is in $ledger)"
    exit 4
  fi
fi

# One grant per rung (#3541): a line already naming this rung refuses a second
# rung-bought grant before anything is written, read as the guided line is.
if [[ -n "$rung" && -s "$ledger" ]]; then
  local prior_rung=""
  prior_rung=$(jq -R --argjson r "$rung" 'fromjson? | select(type == "object" and .rung == $r)' "$ledger" 2>/dev/null | jq -s 'length' 2>/dev/null)
  if [[ "$prior_rung" == <-> ]] && (( prior_rung > 0 )); then
    print -u2 -- "record-grant: no rung-bought grant — rung $rung already bought this run's grant for it (a line naming rung $rung is in $ledger)"
    exit 5
  fi
fi

# Once per carried blocker (#3731): a drafted line that already names one of
# this grant's blockers refuses it before anything is written, read as the
# guided line is.
if [[ -n "$drafted_file" && -s "$ledger" ]]; then
  local prior_drafted=""
  prior_drafted=$(jq -R --argjson k "$drafted_keys" 'fromjson? | select(type == "object" and (.drafted | type) == "array")
      | .drafted[] | select(. as $x | ($k | index($x)) != null)' "$ledger" 2>/dev/null | jq -s 'length' 2>/dev/null)
  if [[ "$prior_drafted" == <-> ]] && (( prior_drafted > 0 )); then
    print -u2 -- "record-grant: no drafted-guidance grant — a carried blocker it names already ran under its own drafted guidance (a drafted line in $ledger names it)"
    exit 6
  fi
fi

if [[ "$source" == automatic ]]; then
  local auto_cap=$(( 2 * original ))
  if (( base >= auto_cap )); then
    print -u2 -- "record-grant: no automatic grant — the ceiling in force ($base) is already at the automatic cap (2 x the original --max-rounds $original = $auto_cap)"
    exit 3
  fi
  if (( new_max > auto_cap )); then
    print -u2 -- "record-grant: cutting the automatic grant to the remaining headroom (would have been $new_max, cap $auto_cap)"
    new_max=$auto_cap
  fi
fi

# Never echo a ceiling the loop would not honour. The reader clamps anything
# above `max_rounds + MAX_ROUNDS_SIDECAR_SLACK`, so a base inflated by a stale
# or foreign sidecar would otherwise have this script report a number to the
# human that the very next resume silently reduces — a confidently wrong figure
# at exactly the moment the human is deciding whether to grant more. Clamp here
# too, say so, and print what will actually be in force.
#
# The slack is READ from the loop rather than transcribed, so the two cannot
# drift; if it cannot be read, the cap is simply not applied (the reader still
# enforces its own).
local slack=""
slack=$(sed -n 's/^typeset -gr MAX_ROUNDS_SIDECAR_SLACK=\([0-9]*\)$/\1/p' "${0:A:h}/resolve-story-loop.zsh" 2>/dev/null)
if [[ "$slack" == <-> ]] && (( ${#slack} <= 4 )); then
  local cap=$(( base_max + 10#$slack ))
  if (( new_max > cap )); then
    print -u2 -- "record-grant: clamping the new ceiling to the loop's soft cap (would have been $new_max, cap $cap) — raise --max-rounds if the run genuinely earned more"
    new_max=$cap
  fi
else
  # NEVER silent: an unreadable constant (the loop renamed or moved, or its
  # declaration respelled so the anchored regex stops matching) disables the one
  # guard that keeps this script from echoing a ceiling the loop will reduce —
  # the confidently-wrong figure this block exists to prevent.
  print -u2 -- "record-grant: could not read MAX_ROUNDS_SIDECAR_SLACK from ${0:A:h}/resolve-story-loop.zsh — reporting an unclamped ceiling; the loop still enforces its own cap"
fi
# ...and bound the WIDTH too, not just the value: the reader refuses anything
# over 18 digits outright, so an absurd-but-under-cap result would be echoed
# here and then dropped there — the same broken promise the value clamp closes.
(( ${#new_max} <= 18 )) || {
  print -u2 -- "record-grant: refusing to write a ceiling wider than 18 digits (got $new_max) — the loop's reader would refuse it"; exit 1 }

# Write via a temp file in the SAME directory then rename, so a reader on the
# next resume can never see a half-written ceiling.
local tmp="$work_dir/.max-rounds.tmp.$$"
# An interrupt between the write and the rename would otherwise strand the temp
# file in a work-dir whose fresh-run clear now sweeps `.max-rounds.tmp.*` — but
# only on the NEXT fresh run, so clean up here too rather than leaving state the
# current run cannot account for.
# EXIT cleans up; INT/TERM must also STOP. A zsh trap that merely returns lets
# execution resume, so a signal arriving after the rename would still print the
# ceiling and exit 0 — reporting a clean grant on a run that was asked to stop.
trap 'rm -f -- "$tmp" 2>/dev/null' EXIT
trap 'rm -f -- "$tmp" 2>/dev/null; exit 1' INT TERM
print -r -- "$new_max" > "$tmp" || {
  print -u2 -- "record-grant: could not write $tmp"; rm -f -- "$tmp" 2>/dev/null; exit 1 }
mv -- "$tmp" "$max_rounds_file" || {
  print -u2 -- "record-grant: could not install $max_rounds_file"; rm -f -- "$tmp" 2>/dev/null; exit 1 }

# The ledger line comes after the ceiling is installed, so a recorded grant is
# always one the loop can adopt. A ledger that cannot be appended to costs only
# the source count in telemetry, never the grant: say so and carry on.
jq -nc --arg src "$source" --argjson add "$(( new_max - base ))" --argjson ceil "$new_max" --argjson orig "$original" \
  --argjson guided "$guided" --argjson round "$at_round" --arg rung "$rung" --argjson drafted "$drafted_keys" \
  '{source:$src, add:$add, ceiling:$ceil, original_max_rounds:$orig, round:$round}
   + (if $guided == 1 then {guided:true} else {} end)
   + (if $rung == "" then {} else {rung:($rung | tonumber)} end)
   + (if $drafted == null then {} else {drafted:$drafted} end)' \
  >> "$ledger" 2>/dev/null || \
  print -u2 -- "record-grant: could not append to $ledger — the grant is in force, but its source is not recorded"

print -r -- "$new_max"
