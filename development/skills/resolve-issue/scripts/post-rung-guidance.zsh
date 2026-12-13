#!/usr/bin/env zsh
# post-rung-guidance.zsh — read the review loop's guidance rung at a round
# boundary, post each reached rung's guidance on the issue once, and print what
# the next round's fix pass and reviewers are given (#3614 and #3615, parts 2
# and 3 of the guidance ladder, epic #3539).
#
# The rung is guidance-rung.zsh's (#3613), computed from the loop's status
# file. From rung 1 on, the fix pass is guided by the rung-1 rule below; a run
# at rung 2 holds rung 1 too, so it keeps getting that rule. From rung 2 on,
# the fix pass and every reviewer are also given the rung-2 severity bar and
# scope limit, followed by one `Pinned decision:` line per decision the issue
# body pins under a heading that begins `Decision (pinned)`. An issue with no
# such heading gets no such line. A decision's title is the heading's text
# after `Decision (pinned)`, else the first sentence of the first line beneath
# it.
#
# The rung-2 lines are written once per run to the work-dir as
# `guidance-rung-2-reviewers.md`, the file the panel brief ends every agent
# reviewer's prompt with; a later boundary reuses it and reads the issue body no
# more.
#
# Given --repo-dir, a rung-2 boundary whose next round is the closing full
# sweep (#3616) also lists the lines changed since the last full review: the
# round is the one `<work-dir>/.closing-sweep` names, not yet consolidated (no
# `scope-mode-<R>.txt`), and the last full review is the latest earlier round
# whose `scope-mode-<r>.txt` reads `full`. The lines are the new-side lines of a
# zero-context diff between that round's tree (`tree-<r>.txt`) and the working
# tree now, and a pure deletion marks the lines on either side of it. They are
# written to `<work-dir>/closing-sweep-lines-<R>.json` as
# {full_review_round, from, to, changed: {path: [[start, end], ...]}}, which the
# loop hands the consolidator for that round, and listed at the end of the
# rung-2 lines, replacing any earlier sweep's list. Below rung 2, outside a
# closing sweep or without --repo-dir nothing is written. A list that cannot be
# computed is not written either, and says so on stderr: the sweep's findings
# then block as they always did.
#
# On reaching a rung the script posts its guidance on the issue with
# `gh issue comment --body-file`, tagged
# `<!-- review-loop-guidance-source: automatic -->`, naming the rung and the
# blocker series that reached it, and records the post in the work-dir as
# `guidance-rung-<n>.json`. A record already there is a post already made, so a
# resumed run never posts it twice. A failed post records nothing, so the next
# boundary tries again; it never withholds the guidance and never stops the run.
#
# Usage:
#   post-rung-guidance.zsh --status FILE --work-dir DIR --issue N [--repo OWNER/NAME]
#                          [--repo-dir DIR]
#
# Prints one JSON object on stdout:
#   {"rung": 0|1|2,
#    "guidance": "<the fix pass's guidance lines>" | null,   null at rung 0
#    "reviewer_guidance": "<abs path of guidance-rung-2-reviewers.md>" | null,
#                                                            null below rung 2
#    "closing_sweep_lines": "<abs path of closing-sweep-lines-<R>.json>" | null,
#                                                            null unless written now
#    "comment": "posted" | "recorded" | "failed" | null}
#      posted    a comment was posted now and recorded
#      recorded  the work-dir already records every reached rung's post
#      failed    gh failed on a post (its stderr relayed): that rung recorded nothing
#      null      rung 0, nothing to post
#
# Exit codes: 0 ok (a failed post included) · 2 usage · 1 internal — the
#             status file is not readable as guidance-rung.zsh needs it, jq
#             is missing, the issue body could not be read at rung 2, or the
#             record or a body could not be written.

emulate -L zsh
setopt nounset pipefail

local usage="usage: post-rung-guidance.zsh --status FILE --work-dir DIR --issue N [--repo OWNER/NAME] [--repo-dir DIR]"
local here="${0:A:h}"

# Each rung's rule, stated once: the fix pass is given these lines, the
# reviewers the rung-2 ones, and each posted comment quotes its rung's.
local rule1="Guidance rung 1: fix by deleting or narrowing. Add no new arm, flag, option or normative paragraph. Where a rule is restated in several places, keep one and point to it from the others."
local bar="Guidance rung 2, severity bar: a finding that says a rule, a remedy or a test is not pinned firmly enough is a Suggestion, unless it names a concrete change in shipped behaviour: something a session or a script would do differently. A Critical is never lowered by rung 2's guidance, and that guidance never changes a finding's decides: or proposed-severity: line, so a tool-confirmed red still blocks."
local limit="Guidance rung 2, scope limit: a finding that reopens a decision the issue body pins under a heading named Decision (pinned) is a Suggestion."

_need_val() {  # $1 = flag, $2 = remaining arg count, $3 = candidate value
  [[ $2 -ge 2 ]] || { print -u2 -- "post-rung-guidance: $1 requires a value"; exit 2 }
  [[ -n "$3" && "$3" != --* ]] || {
    print -u2 -- "post-rung-guidance: $1 requires a non-empty value"; exit 2 }
}

local status_file="" work_dir="" issue="" repo="" repo_dir=""
while [[ $# -gt 0 ]]; do
  case "$1" in
  --status) _need_val "$1" $# "${2:-}"; status_file="$2"; shift 2 ;;
  --work-dir) _need_val "$1" $# "${2:-}"; work_dir="$2"; shift 2 ;;
  --issue) _need_val "$1" $# "${2:-}"; issue="$2"; shift 2 ;;
  --repo) _need_val "$1" $# "${2:-}"; repo="$2"; shift 2 ;;
  --repo-dir) _need_val "$1" $# "${2:-}"; repo_dir="$2"; shift 2 ;;
  -h|--help) print -r -- "$usage"; exit 0 ;;
  -*) print -u2 -- "post-rung-guidance: unknown flag: $1"; exit 2 ;;
  *) print -u2 -- "post-rung-guidance: unexpected argument: $1"; exit 2 ;;
  esac
done
[[ -n "$status_file" && -n "$work_dir" && -n "$issue" ]] || { print -u2 -- "$usage"; exit 2 }
[[ "$issue" == <1-> ]] || { print -u2 -- "post-rung-guidance: --issue must be a positive integer: $issue"; exit 2 }
[[ -d "$work_dir" ]] || { print -u2 -- "post-rung-guidance: --work-dir is not a directory: $work_dir"; exit 2 }
work_dir="${work_dir:a}"
[[ -z "$repo_dir" || -d "$repo_dir" ]] || { print -u2 -- "post-rung-guidance: --repo-dir is not a directory: $repo_dir"; exit 2 }

command -v jq >/dev/null 2>&1 || { print -u2 -- "post-rung-guidance: jq not found on PATH"; exit 1 }

local rung_doc="" rc=0
rung_doc="$(zsh "$here/guidance-rung.zsh" --status "$status_file")" || rc=$?
(( rc == 0 )) || exit "$rc"

local rung=""
rung="$(jq -r '.rung' <<<"$rung_doc")" || { print -u2 -- "post-rung-guidance: unreadable rung"; exit 1 }

if [[ "$rung" == 0 ]]; then
  jq -cn '{rung: 0, guidance: null, reviewer_guidance: null, closing_sweep_lines: null, comment: null}'
  exit 0
fi

local -a gh_repo=()
[[ -z "$repo" ]] || gh_repo=( --repo "$repo" )

# The rung-2 lines, written once per run and reused at every later boundary.
local reviewers="$work_dir/guidance-rung-2-reviewers.md" reviewer_guidance=""
if [[ "$rung" == 2 ]]; then
  if [[ ! -s "$reviewers" ]]; then
    local body_text=""
    body_text="$(gh issue view "$issue" --json body -q .body "${gh_repo[@]}")" || {
      print -u2 -- "post-rung-guidance: could not read the body of issue #$issue for its pinned decisions"; exit 1 }
    local pinned=""
    pinned="$(print -r -- "$body_text" | awk '
      { sub(/\r$/, "") }
      /^[ \t]*```/ { fence = !fence; next }
      fence { next }
      /^#+[ \t]/ {
        want = 0
        h = $0; sub(/^#+[ \t]+/, "", h)
        if (index(h, "Decision (pinned)") == 1) {
          t = substr(h, 18); sub(/^[ \t:-]+/, "", t); sub(/[ \t#]+$/, "", t)
          if (t != "") print t; else want = 1
        }
        next
      }
      want && NF {
        t = $0; gsub(/\*\*/, "", t); sub(/^[ \t>*-]+/, "", t)
        i = index(t, ". "); if (i > 0) t = substr(t, 1, i)
        sub(/[ \t]+$/, "", t); print t; want = 0
      }')" || { print -u2 -- "post-rung-guidance: could not read the pinned decisions of issue #$issue"; exit 1 }
    {
      print -r -- "$bar"
      print -r -- "$limit"
      local p
      for p in "${(@f)pinned}"; do [[ -z "$p" ]] || print -r -- "Pinned decision: $p"; done
    } > "$reviewers" || { print -u2 -- "post-rung-guidance: could not write $reviewers"; exit 1 }
  fi
  reviewer_guidance="$reviewers"
fi

# The closing-sweep limit (#3616): the rung-2 lines without any earlier sweep's
# list, then this sweep's list when this boundary opens one.
local sweep_head="Guidance rung 2, closing-sweep limit:" sweep_row="Changed since round "
local base_lines="" sweep_out=""
if [[ "$rung" == 2 ]]; then
  base_lines="$(grep -v -e "^$sweep_head" -e "^$sweep_row" -- "$reviewers")"
  local sweep_round="" full_round="" from_tree="" to_tree="" ranges="" r
  [[ -z "$repo_dir" || ! -s "$work_dir/.closing-sweep" ]] || sweep_round="${$(<"$work_dir/.closing-sweep")//[[:space:]]/}"
  if [[ "$sweep_round" == <1-> && ! -e "$work_dir/scope-mode-$sweep_round.txt" ]]; then
    for (( r = sweep_round - 1; r >= 1; r-- )); do
      [[ -s "$work_dir/scope-mode-$r.txt" && "${$(<"$work_dir/scope-mode-$r.txt")//[[:space:]]/}" == full ]] || continue
      full_round=$r; break
    done
    [[ -z "$full_round" || ! -s "$work_dir/tree-$full_round.txt" ]] || from_tree="${$(<"$work_dir/tree-$full_round.txt")//[[:space:]]/}"
    if [[ -z "$from_tree" ]]; then
      print -u2 -- "post-rung-guidance: no tree of a full review before round $sweep_round in $work_dir; the closing sweep's findings block as before"
    elif ! to_tree="$(zsh "$here/git-tree-id.zsh" "$repo_dir")" || [[ -z "$to_tree" ]]; then
      print -u2 -- "post-rung-guidance: could not compute the working-tree identity of $repo_dir; the closing sweep's findings block as before"
    elif ! ranges="$(env -u GIT_DIR -u GIT_WORK_TREE -u GIT_INDEX_FILE git -C "$repo_dir" -c core.quotePath=false diff-tree -r -p -U0 "$from_tree" "$to_tree" | awk '
        /^diff --git / { path = ""; inhunk = 0; next }
        !inhunk && /^\+\+\+ / {
          p = substr($0, 5); sub(/\t$/, "", p)
          if (p == "/dev/null") path = ""
          else if (substr(p, 1, 3) == "\"b/") { path = substr(p, 4); sub(/"$/, "", path) }
          else if (substr(p, 1, 2) == "b/") path = substr(p, 3)
          else path = p
          next
        }
        /^@@ / {
          inhunk = 1
          if (path == "" || !match($0, /\+[0-9]+(,[0-9]+)? @@/)) next
          h = substr($0, RSTART + 1, RLENGTH - 4)
          n = split(h, a, ","); c = a[1] + 0; d = (n > 1) ? a[2] + 0 : 1
          if (d > 0) print path "\t" c "\t" (c + d - 1)
          else print path "\t" ((c > 1) ? c : 1) "\t" (c + 1)
        }')"; then
      print -u2 -- "post-rung-guidance: could not diff the round $full_round tree against the working tree; the closing sweep's findings block as before"
    else
      sweep_out="$work_dir/closing-sweep-lines-$sweep_round.json"
      print -r -- "$ranges" | jq -R -s -c --argjson fr "$full_round" --arg from "$from_tree" --arg to "$to_tree" '
          [ split("\n")[] | select(length > 0) | split("\t") | {p: .[0], s: (.[1] | tonumber), e: (.[2] | tonumber)} ]
          | {full_review_round: $fr, from: $from, to: $to,
             changed: (group_by(.p) | map({key: .[0].p, value: map([.s, .e])}) | from_entries)}' \
        > "$sweep_out" || { print -u2 -- "post-rung-guidance: could not write $sweep_out"; exit 1 }
    fi
  fi
  {
    print -r -- "$base_lines"
    if [[ -n "$sweep_out" ]]; then
      print -r -- "$sweep_head round $sweep_round is the closing full sweep. Report every finding at the severity you would give it anyway: the loop, not the reviewer, files a Warning on a line outside the list below as a follow-up. The lines changed since the full review of round $full_round:"
      jq -r --arg row "$sweep_row$full_round: " '
          if (.changed | length) == 0 then $row + "none"
          else .changed | to_entries[] | $row + .key + " lines "
            + (.value | map(if .[0] == .[1] then (.[0] | tostring) else "\(.[0])-\(.[1])" end) | join(", "))
          end' -- "$sweep_out"
    fi
  } > "$reviewers.tmp" && mv -f -- "$reviewers.tmp" "$reviewers" || {
    print -u2 -- "post-rung-guidance: could not write $reviewers"; exit 1 }
fi

local guidance="$rule1"
[[ -z "$reviewer_guidance" ]] || guidance+=$'\n'"$(<"$reviewer_guidance")"

# Post rung n's guidance once: $1 = n, $2 = the line the comment opens its
# quote with, rest = the lines it quotes. Sets `state` to posted, recorded or
# failed.
local state=""
_post_rung() {
  local n="$1" who="$2"; shift 2
  local record="$work_dir/guidance-rung-$n.json"
  if [[ -s "$record" ]] && jq -e --argjson n "$n" '.rung == $n' "$record" >/dev/null 2>&1; then
    state=recorded; return 0
  fi
  # The series that reached the rung: the blocking count of every round up to
  # and including the round it was reached in.
  local reached="" series=""
  reached="$(jq -r --arg k "rung_${n}_round" '.[$k]' <<<"$rung_doc")"
  series="$(jq -r --argjson at "$reached" '
    [ (.round_changelists // [])[] ] as $rounds
    | [ range(0; ($rounds | length)) as $i
        | { n: ($rounds[$i].round // ($i + 1)), b: (($rounds[$i].blocking // []) | length) } ]
    | (map(.n) | index($at)) as $k
    | .[0:($k + 1)] | map(.b | tostring) | join(" → ")' "$status_file")" || {
    print -u2 -- "post-rung-guidance: could not read the blocker series from $status_file"; exit 1 }
  local body="$work_dir/guidance-rung-$n.md" l
  {
    print -r -- "<!-- review-loop-guidance -->"
    print -r -- "<!-- review-loop-guidance-source: automatic -->"
    print -r -- "<!-- review-loop-guidance-rung: $n -->"
    print -r -- "## Automatic guidance — rung $n"
    print -r --
    print -r -- "_Posted by the pipeline, not by a human._ The review loop reached guidance rung $n at round ${reached}: blockers by round ${series}. From the next round on, ${who}"
    print -r --
    for l in "$@"; do print -r -- "> $l"; print -r -- ">"; done
  } > "$body" || { print -u2 -- "post-rung-guidance: could not write $body"; exit 1 }
  if ! gh issue comment "$issue" --body-file "$body" "${gh_repo[@]}" >/dev/null; then
    print -u2 -- "post-rung-guidance: gh issue comment failed for rung $n; the guidance is passed on, the post is tried again at the next boundary"
    state=failed; return 0
  fi
  jq -cn --argjson n "$n" --argjson at "$reached" --arg s "$series" '{rung: $n, round: $at, series: $s}' > "$record" || {
    print -u2 -- "post-rung-guidance: could not write $record"; exit 1 }
  state=posted
}

local comment=recorded
_post_rung 1 "every fix pass of this run is given this rule:" "${rule1#Guidance rung 1: }"
[[ "$state" == recorded ]] || comment="$state"
if [[ "$rung" == 2 ]]; then
  _post_rung 2 "every fix pass and every reviewer of this run is given these rules:" "${(@f)base_lines}"
  [[ "$state" == recorded || "$comment" == failed ]] || comment="$state"
fi

jq -cn --argjson r "$rung" --arg g "$guidance" --arg rv "$reviewer_guidance" --arg sw "$sweep_out" --arg c "$comment" \
  '{rung: $r, guidance: $g, reviewer_guidance: (if $rv == "" then null else $rv end),
    closing_sweep_lines: (if $sw == "" then null else $sw end), comment: $c}'
