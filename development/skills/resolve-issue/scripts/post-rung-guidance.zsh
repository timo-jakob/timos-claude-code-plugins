#!/usr/bin/env zsh
# post-rung-guidance.zsh — read the review loop's guidance rung at a round
# boundary, post its guidance on the issue once, and print the line the next
# round's fix pass is given (#3614, part 2 of the guidance ladder, epic #3539).
#
# The rung is guidance-rung.zsh's (#3613), computed from the loop's status
# file. From rung 1 on, the fix pass is guided by the rung-1 rule below; a run
# at rung 2 holds rung 1 too, so it keeps getting the rule. Guidance for rung 2
# itself is not this script's (part 3).
#
# On reaching rung 1 the script posts the guidance on the issue with
# `gh issue comment --body-file`, tagged
# `<!-- review-loop-guidance-source: automatic -->`, naming the rung and the
# blocker series that reached it, and records the post in the work-dir as
# `guidance-rung-1.json`. A record already there is a post already made, so a
# resumed run never posts it twice. A failed post records nothing, so the next
# boundary tries again; it never withholds the guidance line and never stops
# the run.
#
# Usage:
#   post-rung-guidance.zsh --status FILE --work-dir DIR --issue N [--repo OWNER/NAME]
#
# Prints one JSON object on stdout:
#   {"rung": 0|1|2,
#    "guidance": "<the rung-1 rule line>" | null,   null at rung 0
#    "comment": "posted" | "recorded" | "failed" | null}
#      posted    the comment was posted now and recorded
#      recorded  the work-dir already records it, so nothing was posted
#      failed    gh failed (its stderr relayed): nothing recorded
#      null      rung 0, nothing to post
#
# Exit codes: 0 ok (a failed post included) · 2 usage · 1 internal — the
#             status file is not readable as guidance-rung.zsh needs it, jq
#             is missing, or the record or the body could not be written.

emulate -L zsh
setopt nounset pipefail

local usage="usage: post-rung-guidance.zsh --status FILE --work-dir DIR --issue N [--repo OWNER/NAME]"
local here="${0:A:h}"

# The rung-1 rule, stated once: the fix pass is given this line, and the
# posted comment quotes it.
local rule="Guidance rung 1: fix by deleting or narrowing. Add no new arm, flag, option or normative paragraph. Where a rule is restated in several places, keep one and point to it from the others."

_need_val() {  # $1 = flag, $2 = remaining arg count, $3 = candidate value
  [[ $2 -ge 2 ]] || { print -u2 -- "post-rung-guidance: $1 requires a value"; exit 2 }
  [[ -n "$3" && "$3" != --* ]] || {
    print -u2 -- "post-rung-guidance: $1 requires a non-empty value"; exit 2 }
}

local status_file="" work_dir="" issue="" repo=""
while [[ $# -gt 0 ]]; do
  case "$1" in
  --status) _need_val "$1" $# "${2:-}"; status_file="$2"; shift 2 ;;
  --work-dir) _need_val "$1" $# "${2:-}"; work_dir="$2"; shift 2 ;;
  --issue) _need_val "$1" $# "${2:-}"; issue="$2"; shift 2 ;;
  --repo) _need_val "$1" $# "${2:-}"; repo="$2"; shift 2 ;;
  -h|--help) print -r -- "$usage"; exit 0 ;;
  -*) print -u2 -- "post-rung-guidance: unknown flag: $1"; exit 2 ;;
  *) print -u2 -- "post-rung-guidance: unexpected argument: $1"; exit 2 ;;
  esac
done
[[ -n "$status_file" && -n "$work_dir" && -n "$issue" ]] || { print -u2 -- "$usage"; exit 2 }
[[ "$issue" == <1-> ]] || { print -u2 -- "post-rung-guidance: --issue must be a positive integer: $issue"; exit 2 }
[[ -d "$work_dir" ]] || { print -u2 -- "post-rung-guidance: --work-dir is not a directory: $work_dir"; exit 2 }

command -v jq >/dev/null 2>&1 || { print -u2 -- "post-rung-guidance: jq not found on PATH"; exit 1 }

local rung_doc="" rc=0
rung_doc="$(zsh "$here/guidance-rung.zsh" --status "$status_file")" || rc=$?
(( rc == 0 )) || exit "$rc"

local rung=""
rung="$(jq -r '.rung' <<<"$rung_doc")" || { print -u2 -- "post-rung-guidance: unreadable rung"; exit 1 }

if [[ "$rung" == 0 ]]; then
  jq -cn '{rung: 0, guidance: null, comment: null}'
  exit 0
fi

local record="$work_dir/guidance-rung-1.json"
if [[ -s "$record" ]] && jq -e '.rung == 1' "$record" >/dev/null 2>&1; then
  jq -cn --argjson r "$rung" --arg g "$rule" '{rung: $r, guidance: $g, comment: "recorded"}'
  exit 0
fi

# The series that reached rung 1: the blocking count of every round up to and
# including the round it was reached in.
local reached="" series=""
reached="$(jq -r '.rung_1_round' <<<"$rung_doc")"
series="$(jq -r --argjson at "$reached" '
  [ (.round_changelists // [])[] ] as $rounds
  | [ range(0; ($rounds | length)) as $i
      | { n: ($rounds[$i].round // ($i + 1)), b: (($rounds[$i].blocking // []) | length) } ]
  | (map(.n) | index($at)) as $k
  | .[0:($k + 1)] | map(.b | tostring) | join(" → ")' "$status_file")" || {
  print -u2 -- "post-rung-guidance: could not read the blocker series from $status_file"; exit 1 }

local body="$work_dir/guidance-rung-1.md"
{
  print -r -- "<!-- review-loop-guidance -->"
  print -r -- "<!-- review-loop-guidance-source: automatic -->"
  print -r -- "<!-- review-loop-guidance-rung: 1 -->"
  print -r -- "## Automatic guidance — rung 1"
  print -r --
  print -r -- "_Posted by the pipeline, not by a human._ The review loop reached guidance rung 1 at round ${reached}, on its first reopen: blockers by round ${series}. From the next round on, every fix pass of this run is given this rule:"
  print -r --
  print -r -- "> ${rule#Guidance rung 1: }"
} > "$body" || { print -u2 -- "post-rung-guidance: could not write $body"; exit 1 }

local -a gh_args=( issue comment "$issue" --body-file "$body" )
[[ -z "$repo" ]] || gh_args+=( --repo "$repo" )
if ! gh "${gh_args[@]}" >/dev/null; then
  print -u2 -- "post-rung-guidance: gh issue comment failed; the guidance is passed on, the post is tried again at the next boundary"
  jq -cn --argjson r "$rung" --arg g "$rule" '{rung: $r, guidance: $g, comment: "failed"}'
  exit 0
fi

jq -cn --argjson at "$reached" --arg s "$series" '{rung: 1, round: $at, series: $s}' > "$record" || {
  print -u2 -- "post-rung-guidance: could not write $record"; exit 1 }
jq -cn --argjson r "$rung" --arg g "$rule" '{rung: $r, guidance: $g, comment: "posted"}'
