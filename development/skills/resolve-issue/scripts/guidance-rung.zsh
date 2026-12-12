#!/usr/bin/env zsh
# guidance-rung.zsh — compute the review loop's guidance rung from its blocker
# series (#3613, part 1 of the guidance ladder, epic #3539).
#
# The blocker series is the blocking count of each round in the loop's status
# JSON (`round_changelists[].blocking | length`), the same series the review-loop
# telemetry record carries as `convergence_assessment.blocking_by_round`. The
# rung is computed from it, never judged:
#
#   reopen            a round with one or more blockers directly after a round
#                     with none
#   non-falling step  a round whose blocking count is at or above the previous
#                     round's, when the previous round's was above zero
#
#   rung 1            reached on the first reopen
#   rung 2            reached on the second reopen, or the first non-falling step
#   rung 0            neither
#
# A rung, once reached, holds for the rest of the run, and so does every rung
# below it: a run that reaches rung 2 before any reopen has reached rung 1 in
# that same round. Nothing acts on the rung here; this script only reads it.
#
# Usage:
#   guidance-rung.zsh --status FILE
#
# Prints one JSON object on stdout:
#   {"rung": 0|1|2,                 the rung in force after the last round
#    "rung_1_round": N|null,        the round rung 1 was reached in
#    "rung_2_round": N|null,        the round rung 2 was reached in
#    "by_round": [{"round": N, "rung": 0|1|2}, ...]}   the rung in force per round
#
# A round's number is its changelist's `round`, else its 1-based position.
#
# Exit codes: 0 ok · 2 usage (absent, empty, flag-shaped, missing, unreadable
#             or directory --status operand) · 1 internal — the status file is
#             empty, jq is missing, or the file is not exactly one JSON object
#             whose rounds can be read.

emulate -L zsh
setopt nounset pipefail

local usage="usage: guidance-rung.zsh --status FILE"

_need_val() {  # $1 = flag, $2 = remaining arg count, $3 = candidate value
  [[ $2 -ge 2 ]] || { print -u2 -- "guidance-rung: $1 requires a value"; exit 2 }
  [[ -n "$3" && "$3" != --* ]] || {
    print -u2 -- "guidance-rung: $1 requires a non-empty value"; exit 2 }
}

local status_file=""
while [[ $# -gt 0 ]]; do
  case "$1" in
  --status) _need_val "$1" $# "${2:-}"; status_file="$2"; shift 2 ;;
  -h|--help) print -r -- "$usage"; exit 0 ;;
  -*) print -u2 -- "guidance-rung: unknown flag: $1"; exit 2 ;;
  *) print -u2 -- "guidance-rung: unexpected argument: $1"; exit 2 ;;
  esac
done
[[ -n "$status_file" ]] || { print -u2 -- "$usage"; exit 2 }
[[ ! -d "$status_file" ]] || {
  print -u2 -- "guidance-rung: --status is a directory: $status_file"; exit 2 }
[[ -e "$status_file" ]] || {
  print -u2 -- "guidance-rung: --status file does not exist: $status_file"; exit 2 }
[[ -r "$status_file" ]] || {
  print -u2 -- "guidance-rung: --status file not readable: $status_file"; exit 2 }
[[ -s "$status_file" ]] || { print -u2 -- "guidance-rung: status file is empty: $status_file"; exit 1 }

command -v jq >/dev/null 2>&1 || { print -u2 -- "guidance-rung: jq not found on PATH"; exit 1 }

jq -e -s 'length == 1 and (.[0] | type == "object")' "$status_file" >/dev/null 2>&1 || {
  print -u2 -- "guidance-rung: invalid status JSON (expected exactly one JSON object): $status_file"; exit 1 }

# (No apostrophes in the jq program: it is single-quoted.)
jq -c '
  [ (.round_changelists // [])[] ] as $rounds
  | [ $rounds[] | ((.blocking // []) | length) ] as $series
  | [ range(0; ($rounds | length)) as $i | ($rounds[$i].round // ($i + 1)) ] as $nums
  # the indexes of every reopen, and of every non-falling step
  | [ range(1; ($series | length)) as $i
      | select($series[$i - 1] == 0 and $series[$i] > 0) | $i ] as $reopens
  | [ range(1; ($series | length)) as $i
      | select($series[$i - 1] > 0 and $series[$i] >= $series[$i - 1]) | $i ] as $nonfalling
  | ([ $reopens[1], $nonfalling[0] ] | map(select(. != null)) | min) as $r2
  | ([ $reopens[0], $r2 ] | map(select(. != null)) | min) as $r1
  | {
      rung: (if $r2 != null then 2 elif $r1 != null then 1 else 0 end),
      rung_1_round: (if $r1 != null then $nums[$r1] else null end),
      rung_2_round: (if $r2 != null then $nums[$r2] else null end),
      by_round: [ range(0; ($series | length)) as $i
                  | { round: $nums[$i],
                      rung: (if $r2 != null and $i >= $r2 then 2
                             elif $r1 != null and $i >= $r1 then 1
                             else 0 end) } ]
    }' "$status_file" || { print -u2 -- "guidance-rung: invalid status JSON"; exit 1 }
