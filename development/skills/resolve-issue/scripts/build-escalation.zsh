#!/usr/bin/env zsh
# build-escalation.zsh — turn a review-loop status JSON (from
# resolve-story-loop.zsh, #562) into a typed, decision-ready escalation comment
# for a GitHub issue (epic #557, issue #564).
#
# Why: escalation quality decides whether a human interruption costs two minutes
# or an afternoon. Every non-CONVERGED loop exit must produce ONE issue comment
# that states the escalation type, summarises the blocker/ambiguity, lists the
# round history, and offers 2-3 concrete decision-ready options — so the human
# can answer in the thread and re-run `/development:resolve-issue <N>` to resume.
# This script only BUILDS the comment body (deterministic, testable); the skill
# posts it, applies the `needs-human-decision` label, and pushes the branch
# (no PR — a draft would trigger CI and defeat the local loop).
#
# Usage:
#   build-escalation.zsh --status FILE [--issue N] [--branch NAME] [--compare-url URL]
#                        [--format comment|summary|verdict|clean-stop|guidance|drafted-guidance] [--grants N]
#                        [--cap-reached] [--work-dir DIR]
#     --status       the loop's status JSON (required)
#     --issue        issue number (for the header, optional)
#     --branch       pushed branch holding the diff-so-far (optional, linked)
#     --compare-url  a compare/tree URL for the branch (optional, linked)
#     --format       `comment` (default) for the issue comment the skill posts,
#                    or `summary` for the in-session grant prompt — same data,
#                    minus the options list, branch note and marker. Both render
#                    the #1435 blocker-class histogram. `verdict` (#2576) prints
#                    ONLY the machine-readable convergence verdict, one JSON
#                    object (see below), for the automatic grants (#3541:
#                    attended and unattended runs alike).
#                    `clean-stop` (#2579) is the comment an unattended run posts
#                    when it stops without converging: the failing convergence
#                    conditions (or the automatic-grant cap), the remaining
#                    blockers, round history and class histogram, the branch,
#                    and the exact attended resume command. Only a
#                    BUDGET_EXHAUSTED or ESCALATE_NO_CONVERGENCE status is
#                    accepted, and a passing verdict needs --cap-reached.
#                    `guidance` (#3076) is the automatic guidance comment of the
#                    self-guided retry (below): the carried blockers' own
#                    suggested_fix and evidence, tagged as automatic. It needs
#                    --work-dir and refuses (exit 2) unless the retry is eligible.
#                    `drafted-guidance` (#3731) is the comment of the
#                    drafted-guidance grant (below): the carried blockers that
#                    are not parked, each with its own suggested_fix and
#                    evidence, tagged as drafted. It needs --work-dir and
#                    refuses (exit 2) unless that grant is eligible.
#     --cap-reached  clean-stop and summary: the automatic grant was refused
#                    for want of headroom (record-grant.zsh exit 3). clean-stop
#                    names `cap`; summary (#3541) says the critical line is
#                    reached and recommends stopping, as it does whenever the
#                    verdict's `critical_line.reached` is true
#     --work-dir     the loop's work-dir. clean-stop: the kept durable work-dir,
#                    named in the comment so the human can find it. A path under
#                    $HOME is printed as `~/…`: the comment is posted to an
#                    issue, often on a public repo, and the expanded home
#                    directory names the local account. verdict, guidance and
#                    summary (#3076, #3541): read for its grant ledger
#                    (grants.jsonl), which says whether this run already took
#                    its self-guided retry, which rungs already bought a grant
#                    and the run's original --max-rounds, and for its
#                    progress.md `- parked:` notes
#     --grants       interactive-extension grants already consumed (optional;
#                    rendered against the soft cap so the human sees the
#                    context at the grant prompt, #969)
#
# The convergence verdict (#2576) is the one judgement both the attended grant
# prompt (`summary`) and the automatic grant (`verdict`) read:
#   {"converging": bool, "failures": [...], "series": [N, ...],
#    "trend": "improving"|"flat"|"regressing"|null, "carried": N|null,
#    "false_trips": N, "critical": N}
# It passes (`converging: true`, `failures: []`) only when all three hold:
#   falling   the last round's blocking count is strictly below the round
#             before it — the assessment's `improving` trend. Fewer than two
#             rounds fails as `too-few-rounds`; anything else as `trend`.
#   unstuck   no carried blocker remains on the last round other than matches
#             flagged possible_false_trip (carried minus false trips is 0). An
#             unstamped last round cannot show that, so it fails as `stuck`.
#   no CRITICAL  the last round's Critical count is 0, else `critical`.
# `failures` lists every failing condition, in that order.
#
# The self-guided retry (#3076): the verdict also carries
#   "self_guided": {"eligible": bool, "refusals": [...], "used": N|null}
# for an unattended run whose only failing condition is `stuck`. It is eligible
# (`refusals: []`) only when all of these hold, and each failing one is named in
# `refusals`, in this order:
#   not-stuck         `stuck` is not among the failures — nothing to retry
#   trend             the trend is not falling (too-few-rounds included)
#   critical          the last round has a Critical, or a carried blocker is one
#   unstamped         the last round is unstamped, so its carried set is unknown
#   no-suggested-fix  a carried blocker has no non-blank suggested_fix
#   already-retried   the grant ledger already holds a guided grant: once per run
#   no-work-dir       no --work-dir, so "once per run" cannot be checked
# The carried blockers are the ones `stuck` counts: non_converging, not flagged
# possible_false_trip. `used` counts the ledger's guided grants (null without
# --work-dir).
#
# The critical line (#3541): the verdict also carries
#   "critical_line": {"line": N, "ceiling": N, "reached": bool}
# `line` is 2 x the run's original --max-rounds (the ledger's first line's
# `original_max_rounds`, else the status JSON's `max_rounds`), `ceiling` the one
# in force (`effective_max_rounds`, else `max_rounds`, floored by the work-dir's
# .max-rounds), and `reached` is ceiling >= line: no automatic grant crosses it.
#
# The rung-bought grant (#3541): the verdict also carries
#   "rung_grant": {"eligible": bool, "rung": 0|1|2|null, "refusals": [...],
#                  "spent": [N, ...]|null}
# `rung` is the guidance rung in force after the last round (guidance-rung.zsh,
# null when it cannot be read), `spent` the rungs the grant ledger already names
# (null without --work-dir). The rung in force buys one grant at a failing
# boundary that fails only on `trend`, only on `stuck`, or on both. It is
# eligible (`refusals: []`) only when all of these hold, each failing one named
# in `refusals`, in this order:
#   passing        the verdict passes — the automatic grant applies instead
#   critical       the last round has a Critical, or a carried blocker is one
#   other-failure  a failure other than trend, stuck or critical (too-few-rounds)
#   no-rung        no rung is in force (rung 0), or the rung cannot be read
#   spent          the ledger already names the rung in force: a rung buys once,
#                  and only the rung in force buys, so rung 1 buys nothing once
#                  rung 2 is in force
#   critical-line  the critical line is reached: there is no headroom to buy
#   no-work-dir    no --work-dir, so the ledger cannot say what is spent
#
# The drafted-guidance grant (#3731): the verdict also carries
#   "drafted_grant": {"eligible": bool, "refusals": [...], "blockers": [KEY, ...],
#                     "spent": [KEY, ...]|null}
# where a KEY is "<file>|<dimension>|<title>". `blockers` are the carried
# blockers that are not parked (the ones `stuck` counts, less any stamped
# `parked_issue`), `spent` the keys the grant ledger's `drafted` lines already
# name (null without --work-dir). The reviewers drafted a fix for every one of
# them, so the run takes those fixes as its own guidance. An open or carried
# Critical does not bar it. It is eligible (`refusals: []`) only when all of
# these hold, each failing one named in `refusals`, in this order:
#   status            the status is not BUDGET_EXHAUSTED or ESCALATE_NO_CONVERGENCE
#   passing           the verdict passes — the automatic grant applies instead
#   unstamped         the last round is unstamped, so its carried set is unknown
#   no-carried        no carried blocker is left once parked ones and possible
#                     false trips are set aside
#   no-suggested-fix  a carried blocker that is not parked has no non-blank
#                     suggested_fix
#   already-guided    the ledger already names a carried blocker, by its own key
#                     or its matched prior's: the grant is once per blocker
#   critical-line     the critical line is reached: no grant crosses it
#   no-work-dir       no --work-dir, so the ledger cannot say what was guided
#
# Settled parks (#3560): a park a human settled is not a carried blocker. The
# consolidator lists an exact re-raise of one below Critical under the last
# changelist's `parked`, so no count, verdict or guidance entry here sees it;
# `comment` and `clean-stop` list those parks on their own, each with its
# follow-up's #<issue>. A settled parked Critical stays in `blocking`, stamped
# `parked_issue`: every render names its follow-up, and none proposes a fix for
# it — it is a Critical, so the self-guided retry always refuses, and the
# guidance refusal names its follow-up. A park no human answer settles is
# carried as before, and the guidance keeps its re-judge line.
#
# Exit codes: 0 ok · 2 usage · 1 internal (unreadable / invalid status JSON)

emulate -L zsh
setopt nounset pipefail

# Every value flag is guarded (#1481), the same helper consolidate-findings.zsh
# and resolve-story-loop.zsh use. A bare `$2` under `nounset` aborts a trailing
# `--status` with zsh's raw "parameter not set" and exit 1 — the code reserved
# above for an unreadable status JSON, not a bad call — and the unquoted
# `--branch $VAR` idiom with VAR unset makes the next flag the value:
# `--branch --compare-url URL` names the branch `--compare-url` and silently
# drops the URL from the rendered comment.
_need_val() {  # $1 = flag, $2 = remaining arg count, $3 = candidate value
  [[ $2 -ge 2 ]] || {
    print -u2 -- "build-escalation: $1 requires a value"; exit 2 }
  [[ "$3" != --* ]] || {
    print -u2 -- "build-escalation: $1 requires a value (got the flag $3)"; exit 2 }
  [[ -n "$3" ]] || {
    print -u2 -- "build-escalation: $1 requires a non-empty value"; exit 2 }
}

local status_file="" issue="" branch="" compare_url="" fmt="comment" grants="" cap=0 kept_wd=""
while [[ $# -gt 0 ]]; do
  case "$1" in
  --status) _need_val "$1" $# "${2:-}"; status_file="$2"; shift 2 ;;
  --issue) _need_val "$1" $# "${2:-}"; issue="$2"; shift 2 ;;
  --branch) _need_val "$1" $# "${2:-}"; branch="$2"; shift 2 ;;
  --compare-url) _need_val "$1" $# "${2:-}"; compare_url="$2"; shift 2 ;;
  --format) _need_val "$1" $# "${2:-}"; fmt="$2"; shift 2 ;;
  --grants) _need_val "$1" $# "${2:-}"; grants="$2"; shift 2 ;;
  --cap-reached) cap=1; shift ;;
  --work-dir) _need_val "$1" $# "${2:-}"; kept_wd="$2"; shift 2 ;;
  -h|--help) print -r -- "usage: build-escalation.zsh --status FILE [--issue N] [--branch NAME] [--compare-url URL] [--format comment|summary|verdict|clean-stop|guidance|drafted-guidance] [--grants N] [--cap-reached] [--work-dir DIR]"; exit 0 ;;
  -*) print -u2 -- "unknown flag: $1"; exit 2 ;;
  *) print -u2 -- "unexpected argument: $1"; exit 2 ;;
  esac
done
[[ -n "$status_file" ]] || { print -u2 -- "usage: build-escalation.zsh --status FILE [--issue N] [--branch NAME] [--compare-url URL] [--format comment|summary|verdict|clean-stop|guidance|drafted-guidance] [--grants N] [--cap-reached] [--work-dir DIR]"; exit 2 }
[[ "$fmt" == "comment" || "$fmt" == "summary" || "$fmt" == "verdict" || "$fmt" == "clean-stop" || "$fmt" == "guidance" || "$fmt" == "drafted-guidance" ]] || {
  print -u2 -- "build-escalation: --format must be 'comment', 'summary', 'verdict', 'clean-stop', 'guidance' or 'drafted-guidance'"; exit 2 }
[[ "$fmt" == "clean-stop" || "$fmt" == "summary" || $cap -eq 0 ]] || {
  print -u2 -- "build-escalation: --cap-reached is for --format clean-stop or summary only"; exit 2 }
[[ "$fmt" == "clean-stop" || "$fmt" == "verdict" || "$fmt" == "guidance" || "$fmt" == "drafted-guidance" || "$fmt" == "summary" || -z "$kept_wd" ]] || {
  print -u2 -- "build-escalation: --work-dir is for --format clean-stop, verdict, guidance, drafted-guidance or summary only"; exit 2 }
[[ "$fmt" != "guidance" || -n "$kept_wd" ]] || {
  print -u2 -- "build-escalation: --format guidance needs --work-dir (its grant ledger proves the retry is the run's first)"; exit 2 }
[[ "$fmt" != "drafted-guidance" || -n "$kept_wd" ]] || {
  print -u2 -- "build-escalation: --format drafted-guidance needs --work-dir (its grant ledger proves no carried blocker was guided before)"; exit 2 }
[[ -z "$grants" || "$grants" == <-> ]] || {
  print -u2 -- "build-escalation: --grants must be a non-negative integer (got: $grants)"; exit 2 }
[[ -z "$issue" || "$issue" == <-> ]] || {
  print -u2 -- "build-escalation: --issue must be an issue number (got: $issue)"; exit 2 }
[[ -s "$status_file" ]] || { print -u2 -- "build-escalation: status file missing or empty: $status_file"; exit 1 }

local st="" rounds="" max_rounds=""
st=$(jq -r '.status // "UNKNOWN"' "$status_file" 2>/dev/null) || { print -u2 -- "build-escalation: invalid status JSON"; exit 1 }
rounds=$(jq -r '.rounds // 0' "$status_file")
max_rounds=$(jq -r '.max_rounds // 0' "$status_file")

# One-line human summary + the concrete options, per escalation type.
#
# There is deliberately NO `CONVERGED_WITH_RESIDUE` arm here, and there must not
# be one (#1435): residue is a CONVERGENCE — it opens the PR and files the
# remainder — so it never escalates and never reaches this script through the
# escalation path. Should a caller hand one over anyway, the default arm below
# is the right answer: describe the status and ask, rather than pretend a
# purpose-built escalation exists for an ending that is not one.
local summary=""
local -a opts=()
case "$st" in
ESCALATE_CONFLICT)
  summary="Reviewers gave opposing recommendations on the same code that the loop could not reconcile."
  opts=(
    "**Pick a winner** — reply with which recommendation should stand (e.g. keep the performance change and accept the readability cost, or vice-versa); the next run applies your call."
    "**Reconcile** — describe a design that satisfies both (e.g. a documented fast-path helper) and the implementor will follow it."
    "**Split** — move the conflicting concerns into separate issues so each is decided on its own."
  ) ;;
ESCALATE_NO_CONVERGENCE)
  summary="A blocker survived two consecutive review rounds unchanged — the fix passes are not resolving it."
  opts=(
    "**Unblock it** — confirm the blocker is real and add the missing constraint or fix approach the fix passes lacked; re-run to converge."
    "**Waive it** — if it is acceptable for this story, say so with a rationale and it drops to a logged suggestion."
    "**Split** — carve the stubborn blocker into its own follow-up issue and let this story proceed without it."
  ) ;;
BUDGET_EXHAUSTED)
  summary="The round budget (${max_rounds}) was spent with blockers still open."
  opts=(
    "**Extend** — if it is genuinely close, raise the budget (\`--max-rounds\`) and re-run."
    "**Triage** — mark here which remaining blockers must block vs which can be waived, then re-run."
    "**Split** — move the remaining work to a follow-up issue and open the PR for what converged."
  ) ;;
ESCALATE_AMBIGUOUS)
  summary="The repository type could not be resolved to a single review panel."
  opts=(
    "**Name the language** — set \`.maintenance.yml\` \`primary\` to the intended language so dispatch can pick its review panel."
    "**Skip review** — if this repo is out of review scope, re-run with \`--no-review\`."
    "**Add support** — if it is a language we should review, file a follow-up to add its review panel."
  ) ;;
CONVERGED)
  summary="The loop converged — zero blockers remain."
  opts=() ;;
SKIPPED)
  summary="The review loop was skipped (\`--no-review\`)."
  opts=() ;;
*)
  summary="The review loop exited \`${st}\` without converging."
  opts=(
    "Review the status details below and advise how to proceed."
    "Re-run \`/development:resolve-issue\` once the underlying issue is addressed."
  ) ;;
esac

# per-round history, one line each
local history_lines=""
history_lines=$(jq -r '
  (.history // []) | if length == 0 then "_(no rounds ran)_"
  else (.[] | "- Round \(.round): \(.blocking) blocking, \(.conflicts) conflict(s)"
        + (if .non_converging then ", **non-converging**" else "" end)) end' "$status_file")

# type-specific detail block from the final changelist
local detail=""
case "$st" in
ESCALATE_CONFLICT)
  detail=$(jq -r '
    def safe: tostring | gsub("[\r\n`]"; " ") | .[0:200];
    (.final_changelist.conflicts // []) | if length==0 then "" else
    (.[] | "- `\(.file | safe)\(if (.line | type) == "number" then ":\(.line)" else "" end)` — \(.between | join(" vs "))") end' "$status_file") ;;
ESCALATE_NO_CONVERGENCE)
  # matched_prior (#913): name the prior-round blocker the fingerprint matched
  # (line proximity, or file-wide when a side has no line), so a false trip — a
  # DIFFERENT finding that merely landed inside the match window after a fix
  # pass shifted lines — is spottable. The consolidator now stamps
  # possible_false_trip (#969) when the titles differ; render the flag so the
  # human never has to open the JSON. Deliberately option-agnostic: how to act
  # on it (fix, grant rounds, or waive on its own merits) belongs to the
  # surrounding options, which differ between the comment and the interactive
  # summary.
  #
  # The two arms read differently on purpose. This list is filtered to
  # `non_converging`, and the consolidator stamps `possible_false_trip` exactly
  # when NO exact title matched — so within it, FLAGGED is the ambiguous case,
  # where the loop cannot tell a reworded survivor from a new neighbour, and it
  # carries the same instruction `reference/review-loop/core.md` § The round protocol
  # gives that shape rather than the opposite one. UNFLAGGED is the VERIFIED
  # survivor, an exact-title match, and the arm's hedge below covers only a
  # pre-#969 status file carrying no stamp at all. A #983 identity-cleared
  # match reaches neither arm: it is stamped
  # `non_converging: false` and filtered out above.
  detail=$(jq -r '
    def sevword: if .=="Critical" then "Critical" elif .=="High" then "Warning" else "Suggestion" end;
    def safe: tostring | gsub("[\r\n`]"; " ") | .[0:200];
    ((.final_changelist.blocking // []) | map(select(.non_converging))) | if length==0 then "" else
    (.[] | "- `\(.file | safe)\(if (.line | type) == "number" then ":\(.line)" else "" end)` [\(.dimension | safe)/\((.priority // "High") | sevword)] \(.title | safe)"
      + (if (.parked_issue | type) == "number" then " — parked as #\(.parked_issue), settled by a human answer; a parked Critical stays a blocker" else "" end)
      + (if .matched_prior then
          "\n  - matched prior-round blocker "
          + (if ((.matched_prior.line | type) != "number" or (.line | type) != "number") then "(no line recorded on one side — matched file-wide)" else "at line \(.matched_prior.line)" end)
          + " (\"\(.matched_prior.title // "" | safe)\")"
          + (if .possible_false_trip == true then " — **flagged possible false trip**: the titles differ, so the loop cannot tell a reworded survivor from a new neighbour; treat it on its own merits, and where the previous fix for the matched prior was incomplete, finish that rather than patch around it"
             else " — if this is a DIFFERENT finding that only landed inside the match window, the non-convergence flag is a false trip: treat this as a fresh blocker on its own merits, not a stuck one" end)
        else "" end)) end' "$status_file") ;;
BUDGET_EXHAUSTED)
  detail=$(jq -r '
    def sevword: if .=="Critical" then "Critical" elif .=="High" then "Warning" else "Suggestion" end;
    def safe: tostring | gsub("[\r\n`]"; " ") | .[0:200];
    (.final_changelist.blocking // []) | if length==0 then "" else
    (.[] | "- `\(.file | safe)\(if (.line | type) == "number" then ":\(.line)" else "" end)` [\(.dimension | safe)/\((.priority // "High") | sevword)] \(.title | safe)"
      + (if (.parked_issue | type) == "number" then " — parked as #\(.parked_issue), settled by a human answer; a parked Critical stays a blocker" else "" end)
      + (if .false_trip == true then " — identity-cleared false trip (#983): landed in a prior-round blocker match window but shares no title terms, so it is a FRESH blocker, not a stuck one" else "" end)) end' "$status_file") ;;
ESCALATE_AMBIGUOUS)
  detail=$(jq -r '(.final_changelist.dispatch_error // {}) | if . == {} then "" else
    "- \(.error): \(.detail // "")" end' "$status_file") ;;
*) detail="" ;;
esac

# the last round's settled parks below Critical (#3560): listed as parked, never
# among the blockers. Empty when the last changelist has none.
local parked_lines=""
parked_lines=$(jq -r '
  def sevword: if .=="Critical" then "Critical" elif .=="High" then "Warning" else "Suggestion" end;
  def safe: tostring | gsub("[\r\n`]"; " ") | .[0:200];
  (.final_changelist.parked // []) | if length == 0 then "" else
  (.[] | "- `\(.file | safe)\(if (.line | type) == "number" then ":\(.line)" else "" end)` [\(.dimension | safe)/\((.priority // "High") | sevword)] \(.title | safe) — parked as #\(.issue), settled by a human answer") end' \
  "$status_file") || parked_lines=""

# --- per-round progress table + convergence assessment (#969) ----------------
# Both are derived from .round_changelists (the full per-round changelists the
# loop already retains for the dossier, #563), so the in-session summary, the
# grant prompt, the escalation comment, AND progress.md all read the SAME
# computed numbers — the stamped/carried/new/fixed derivation below is one of
# THREE copies kept in lockstep with render-progress-block.zsh and
# build-telemetry-record.zsh; change all three together. (build-dossier.zsh is
# NOT one of them — it has no such derivation.)
# The new/carried/fixed columns need the #913 per-item non_converging stamp;
# a stamp-less round degrades those cells to "–" rather than a confident wrong
# number. Fixed counts DISTINCT matched priors (two current blockers matching
# the same prior must not hide a genuinely fixed second one). An empty
# .round_changelists (older status JSONs, ambiguous-dispatch carriers) renders
# neither block — the round history above still carries the bare trend.
local round_table="" assessment=""
round_table=$(jq -r '
  (.round_changelists // []) as $rs
  | if ($rs | length) == 0 then "" else
    ( [ "| Round | Critical | Warning | Suggestion | New | Carried | Fixed since prior |",
          "|---|---|---|---|---|---|---|" ]
      + [ range(0; $rs | length) as $i | $rs[$i] as $r
          | ($r.blocking // []) as $blk
          | ((($blk | length) == 0) or ([ $blk[] | has("non_converging") ] | all)) as $stamped
          | (if $stamped then ([ $blk[] | select(.non_converging == true) ] | length) else null end) as $carried
          | (if $stamped then ($blk | map(select(.non_converging == true)
                | {file, dimension, mp: (.matched_prior // {line, title})})
              | unique_by([.file, .dimension, .mp.line, .mp.title]) | length)
             else null end) as $carried_priors
          | (if $carried != null then (($blk | length) - $carried) else null end) as $new
          | (if ($i > 0) and ($carried_priors != null)
             then (((($rs[$i-1].blocking // []) | length) - $carried_priors) | if . < 0 then 0 else . end)
             else null end) as $fixed
          | "| \($r.round // ($i + 1)) | \($r.summary.critical // 0) | \($r.summary.high // 0) | \($r.summary.low // 0) |"
            + " \($new // "–") | \($carried // "–") | \($fixed // "–") |"
        ]
      | join("\n") ) end' "$status_file")
# --- blocker-class histogram, last two rounds (#1435) ------------------------
# The grant decision is "would another round buy anything?", and the class split
# answers it more directly than any count of blockers can: a round of
# `new_defect`s is finding fresh problems, while a round of
# `incomplete_propagation` / `under_assertion` is re-reading the last fix pass's
# own edits. The #687 run asked a human for rounds twice on a signal that
# carried no such information.
#
# LAST TWO rounds only, deliberately: it is a trend read at the decision point,
# not an audit trail — the per-round table above already carries the full run.
# The derivation is the FOURTH copy of the round-classification logic kept in
# lockstep with render-progress-block.zsh and build-telemetry-record.zsh; move
# all of them together.
#
# An unstamped round (pre-#1435, or one the loop had no fix-touched set for)
# renders "–" per cell — never zeros, which would assert a classification nobody
# made. When NEITHER of the last two rounds is stamped the whole block is empty
# and its caller omits it, so an older status JSON reads exactly as before.
local class_hist=""
class_hist=$(jq -r '
  (.round_changelists // []) as $rs
  | if ($rs | length) == 0 then "" else
    ( $rs[-2:] ) as $last
    | ( [ $last[] | (.blocking // []) as $b
          | select((($b | length) > 0) and ([ $b[] | has("class") ] | all)) ] | length > 0 ) as $anystamped
    | if ($anystamped | not) then "" else
      ( [ "| Round | new_defect | incomplete_propagation | under_assertion |",
          "|---|---|---|---|" ]
        + [ range(0; $last | length) as $i | $last[$i] as $r
            | ($r.blocking // []) as $b
            # the whole conjunction is parenthesised before `as`: jq binds `as`
            # to the LAST term only, so `A and B as $x` would bind $x to B and
            # emit A as the row
            # An EMPTY blocker array is trivially stamped — there is nothing to
            # classify and 0/0/0 is the exact answer, where "–" means "nobody
            # classified this round" by the convention of this table. The shape is
            # reachable and it is the informative one: since #1434 a zero-blocker
            # DELTA round promotes a closing sweep rather than converging, so if
            # that sweep escalates the last two rounds ARE [found-nothing,
            # escalating sweep] — and printing a dash for the round that found
            # nothing hides the strongest signal at the grant decision. (The
            # `$anystamped` gate above keeps requiring a round with real stamped
            # blockers, so an all-empty pair still renders no table at all.)
            # (NB: no apostrophes in this block — the program is single-quoted.)
            | ((($b | length) == 0) or ([ $b[] | has("class") ] | all)) as $stamped
            | "| \($r.round // "?") | "
              + (if $stamped then "\([ $b[] | select(.class == "new_defect") ] | length)" else "–" end) + " | "
              + (if $stamped then "\([ $b[] | select(.class == "incomplete_propagation") ] | length)" else "–" end) + " | "
              + (if $stamped then "\([ $b[] | select(.class == "under_assertion") ] | length)" else "–" end) + " |"
          ]
        | join("\n") ) end end' "$status_file") || {
  # Announce the degradation rather than going dark. Without this the assignment
  # status is discarded, `class_hist` stays empty, and both render paths omit the
  # block — which reads exactly like the documented "neither of the last two
  # rounds is stamped" no-op. The histogram exists FOR the grant decision, so a
  # silent disappearance is worst precisely when it is most wanted. Non-fatal by
  # design: a missing histogram must never fail the escalation itself.
  print -u2 -- "build-escalation: could not build the blocker-class histogram from $status_file — the escalation is unaffected, but its class table will be missing"
  class_hist="" }

# --arg st: the zero-blocker arm below reads very differently on a CONVERGED
# status than on an escalation, and this block renders for EVERY status the
# script accepts (see the case arms above), not just the escalating ones.
assessment=$(jq -r --arg st "$st" '
  # #1498: how many automatic all-ambiguous continuations this run already
  # spent. Read straight off the status JSON — the input to this program IS the
  # status object — so there is no second source to drift. `// 0` keeps a status
  # file predating the key reading exactly as it does today.
  (.possible_false_trip_auto_continues // 0) as $pftc
  | (.round_changelists // []) as $rs
  | if ($rs | length) == 0 then "" else
    ( [ $rs[] | ((.blocking // []) | length) ] ) as $series
    | ($rs[-1].blocking // []) as $lastblk
    | ((($lastblk | length) == 0) or ([ $lastblk[] | has("non_converging") ] | all)) as $stamped
    | (if $stamped then ([ $lastblk[] | select(.non_converging == true) ] | length) else null end) as $carried
    | (if $stamped then ([ $lastblk[] | select((.non_converging == true) and (.possible_false_trip == true)) ] | length) else 0 end) as $ftrips
    | (if ($series | length) < 2 then null
       elif $series[-1] < $series[-2] then "improving"
       elif $series[-1] == $series[-2] then "flat"
       else "regressing" end) as $trend
    | "Blocking findings by round: " + ($series | map(tostring) | join(" → ")) + "."
      + (if $ftrips > 0 then
           " \($ftrips) of the \($carried) non-convergence match(es) look like line-proximity false trips (the matched prior blocker has a different title) — those blockers may be new, not stuck."
         else "" end)
      # #1498: an all-ambiguous carried set no longer stops the run the FIRST
      # time, so a run that reaches ANY ending may already have taken a free
      # round on this signal. Saying so is what stops the human reading the
      # false-trip sentence above as "so just grant a round" a second time. It
      # states only what is true on every status this block renders for — the
      # count, and the rule that ends the auto-continue — and never why THIS
      # run ended, which the status itself already says. No grant was consumed,
      # so the Grants-consumed line below is unaffected.
      # (NB: no apostrophes in this block — the jq program is single-quoted.)
      + (if $pftc > 0 then
           " This run already auto-continued \($pftc) round(s) on an all-ambiguous carried set (#1498) without consuming a grant; an identity that is ambiguous-matched again escalates."
         else "" end)
      + (if ($series[-1] == 0) then
           (if $st == "CONVERGED"
            then " The final round has zero blockers on a FULL round — that is the convergence condition; the run ended here."
            else " The final round has zero blockers, but the run did NOT end there: since #1434 a zero-blocker DELTA round promotes the closing full sweep rather than converging, and that sweep is what this exit interrupted."
            end)
         elif ($trend == null) or ($carried == null) then ""
         elif ($trend == "improving") and (($carried - $ftrips) == 0)
         then " Blockers are falling and the remaining \($series[-1]) are new rather than carried — another round is likely to help."
         elif ($trend != "improving") and (($carried - $ftrips) > 0)
         then " \($carried - $ftrips) blocker(s) carried across rounds unmoved by the fix pass — extending alone is unlikely to help; give direction, waive, or split."
         elif ($trend == "improving")
         then " Blockers are falling, but \($carried - $ftrips) genuinely carried one(s) remain — extending can help if paired with direction on the carried blocker(s)."
         else " Blockers are not falling, but the remaining ones are new rather than carried — one more round may still help; judge from the table."
         end)
    end' "$status_file")

# --- the convergence verdict (#2576): the header states the three conditions.
# It reuses the assessment's own reading of the last round — the stamped test,
# the carried and false-trip counts, the improving trend — so the prompt and
# the automatic grant cannot disagree with the prose above.
#
# The self-guided retry (#3076) reads two things only the work-dir holds: how
# many guided grants the run's ledger already records (once per run), and the
# `- parked: <title> -> #<issue>` notes the fix passes wrote to progress.md. An
# unreadable ledger line counts as nothing, the fail-quiet direction
# record-grant.zsh and the loop take with the same file; with no --work-dir the
# count is null and the retry refuses as `no-work-dir`.
local guided_used="null" parked_json="{}" spent_rungs="null" ledger_orig="null" sidecar_ceil="null" drafted_spent="null"
if [[ -n "$kept_wd" ]]; then
  guided_used=0
  spent_rungs="[]"
  drafted_spent="[]"
  if [[ -s "$kept_wd/grants.jsonl" ]]; then
    # the carried blockers a drafted-guidance grant already guided (#3731), read
    # as the guided count is: a line whose `drafted` is not an array names none
    drafted_spent=$(jq -R 'fromjson? | select(type == "object" and (.drafted | type) == "array") | .drafted[] | strings' \
      "$kept_wd/grants.jsonl" 2>/dev/null | jq -sc 'unique' 2>/dev/null) || drafted_spent="[]"
    [[ "$drafted_spent" == \[* ]] || drafted_spent="[]"
    guided_used=$(jq -R 'fromjson? | select(type == "object" and .guided == true)' \
      "$kept_wd/grants.jsonl" 2>/dev/null | jq -s 'length' 2>/dev/null) || guided_used=0
    [[ "$guided_used" == <-> ]] || guided_used=0
    # the rungs that already bought a grant (#3541), read as the guided count is
    spent_rungs=$(jq -R 'fromjson? | select(type == "object" and (.rung == 1 or .rung == 2)) | .rung' \
      "$kept_wd/grants.jsonl" 2>/dev/null | jq -sc 'unique' 2>/dev/null) || spent_rungs="[]"
    [[ "$spent_rungs" == \[* ]] || spent_rungs="[]"
    ledger_orig=$(head -n 1 -- "$kept_wd/grants.jsonl" | jq -r '.original_max_rounds // empty' 2>/dev/null) || ledger_orig=""
    [[ "$ledger_orig" == <-> ]] && (( ${#ledger_orig} <= 18 )) || ledger_orig="null"
  fi
  if [[ -s "$kept_wd/.max-rounds" ]]; then
    sidecar_ceil=$(<"$kept_wd/.max-rounds")
    # strip only the ENDS, as record-grant.zsh and the loop read this same file
    sidecar_ceil="${sidecar_ceil#"${sidecar_ceil%%[![:space:]]*}"}"
    sidecar_ceil="${sidecar_ceil%"${sidecar_ceil##*[![:space:]]}"}"
    [[ "$sidecar_ceil" == <-> ]] && (( ${#sidecar_ceil} <= 18 )) || sidecar_ceil="null"
  fi
  if [[ -s "$kept_wd/progress.md" ]]; then
    parked_json=$(jq -R -s '
      [ split("\n")[] | capture("^- parked: (?<title>.*) -> #(?<issue>[0-9]+)\\s*$")? ]
      | map({(.title): (.issue | tonumber)}) | add // {}' "$kept_wd/progress.md" 2>/dev/null) \
      || parked_json="{}"
    [[ -n "$parked_json" ]] || parked_json="{}"
  fi
fi

# The rung in force (#3541) is guidance-rung.zsh's, never recomputed here; when
# it cannot be read the rung-bought grant refuses as `no-rung`.
local rung_in_force="null"
rung_in_force=$("${0:A:h}/guidance-rung.zsh" --status "$status_file" 2>/dev/null | jq -r '.rung // empty' 2>/dev/null) || rung_in_force=""
[[ "$rung_in_force" == [012] ]] || rung_in_force="null"

local verdict=""
verdict=$(jq -c --argjson used "$guided_used" --argjson rung "$rung_in_force" --argjson spent "$spent_rungs" \
  --argjson lorig "$ledger_orig" --argjson sidecar "$sidecar_ceil" --argjson wd "$([[ -n "$kept_wd" ]] && print true || print false)" \
  --argjson dspent "$drafted_spent" --arg st "$st" '
  (.round_changelists // []) as $rs
  | ([ $rs[] | ((.blocking // []) | length) ]) as $series
  | (if ($rs | length) == 0 then [] else ($rs[-1].blocking // []) end) as $lastblk
  | ((($lastblk | length) == 0) or ([ $lastblk[] | has("non_converging") ] | all)) as $stamped
  | (if $stamped then ([ $lastblk[] | select(.non_converging == true) ] | length) else null end) as $carried
  | (if $stamped then ([ $lastblk[] | select((.non_converging == true) and (.possible_false_trip == true)) ] | length) else 0 end) as $ftrips
  | (if ($rs | length) == 0 then 0
     else ($rs[-1].summary.critical
           // ([ $lastblk[] | select(((.severity // .priority // "") | ascii_upcase) == "CRITICAL") ] | length)) end) as $crit
  | (if ($series | length) < 2 then null
     elif $series[-1] < $series[-2] then "improving"
     elif $series[-1] == $series[-2] then "flat"
     else "regressing" end) as $trend
  | [ (if ($series | length) < 2 then "too-few-rounds" else empty end),
      (if ($series | length) >= 2 and $trend != "improving" then "trend" else empty end),
      (if ($carried == null) or (($carried - $ftrips) > 0) then "stuck" else empty end),
      (if $crit > 0 then "critical" else empty end) ] as $f
  # the self-guided retry (#3076): the carried blockers are the ones `stuck`
  # counts — non_converging and not a flagged possible false trip
  | [ $lastblk[] | select((.non_converging == true) and (.possible_false_trip != true)) ] as $stuckblk
  | [ (if ($f | index("stuck")) == null then "not-stuck" else empty end),
      (if $trend != "improving" then "trend" else empty end),
      (if ($crit > 0) or ([ $stuckblk[] | select(((.severity // .priority // "") | ascii_upcase) == "CRITICAL") ] | length > 0)
       then "critical" else empty end),
      (if $carried == null then "unstamped" else empty end),
      (if [ $stuckblk[] | select(((.suggested_fix // "") | tostring | test("\\S")) | not) ] | length > 0
       then "no-suggested-fix" else empty end),
      (if ($used != null) and ($used > 0) then "already-retried" else empty end),
      (if $used == null then "no-work-dir" else empty end) ] as $refusals
  # the critical line (#3541): 2 x the run original --max-rounds
  | (($lorig // .max_rounds // 0) * 2) as $line
  | ([ (.effective_max_rounds // .max_rounds // 0), ($sidecar // 0) ] | max) as $ceil
  | ($ceil >= $line) as $at_line
  # the rung-bought grant (#3541): the rung in force, unspent, at a boundary
  # failing only on trend, stuck or both
  | ((($crit > 0) or ([ $stuckblk[] | select(((.severity // .priority // "") | ascii_upcase) == "CRITICAL") ] | length > 0))) as $anycrit
  | [ (if ($f | length) == 0 then "passing" else empty end),
      (if $anycrit then "critical" else empty end),
      (if [ $f[] | select(. != "trend" and . != "stuck" and . != "critical") ] | length > 0
       then "other-failure" else empty end),
      (if ($rung == null) or ($rung == 0) then "no-rung" else empty end),
      (if ($spent != null) and ($rung != null) and ($rung > 0) and (($spent | index($rung)) != null)
       then "spent" else empty end),
      (if $at_line then "critical-line" else empty end),
      (if $wd | not then "no-work-dir" else empty end) ] as $rrefusals
  # the drafted-guidance grant (#3731): the carried blockers that are not parked
  # all hold a reviewer fix, so the run takes those fixes as its guidance, once
  # per carried blocker. A Critical does not bar it; the critical line does.
  | [ $stuckblk[] | select((.parked_issue | type) != "number") ] as $dblk
  | [ $dblk[] | "\(.file)|\(.dimension)|\(.title)" ] as $dkeys
  | [ $dblk[] | select((.matched_prior.title // null) != null)
      | "\(.file)|\(.dimension)|\(.matched_prior.title)" ] as $dprior
  | [ (if ($st != "BUDGET_EXHAUSTED") and ($st != "ESCALATE_NO_CONVERGENCE") then "status" else empty end),
      (if ($f | length) == 0 then "passing" else empty end),
      (if $carried == null then "unstamped" else empty end),
      (if ($carried != null) and (($dblk | length) == 0) then "no-carried" else empty end),
      (if [ $dblk[] | select(((.suggested_fix // "") | tostring | test("\\S")) | not) ] | length > 0
       then "no-suggested-fix" else empty end),
      (if ($dspent != null) and ([ ($dkeys + $dprior)[] | select(. as $k | ($dspent | index($k)) != null) ] | length > 0)
       then "already-guided" else empty end),
      (if $at_line then "critical-line" else empty end),
      (if $wd | not then "no-work-dir" else empty end) ] as $drefusals
  | {converging: ($f | length == 0), failures: $f, series: $series, trend: $trend,
     carried: $carried, false_trips: $ftrips, critical: $crit,
     self_guided: {eligible: ($refusals | length == 0), refusals: $refusals, used: $used},
     critical_line: {line: $line, ceiling: $ceil, reached: $at_line},
     rung_grant: {eligible: ($rrefusals | length == 0), rung: $rung, refusals: $rrefusals, spent: $spent},
     drafted_grant: {eligible: ($drefusals | length == 0), refusals: $drefusals, blockers: $dkeys, spent: $dspent}}' "$status_file") || {
  print -u2 -- "build-escalation: could not build the convergence verdict from $status_file"; exit 1 }

if [[ "$fmt" == "verdict" ]]; then
  print -r -- "$verdict"
  exit 0
fi

# --- guidance render (#3076): the self-guided retry's automatic guidance. The
# conductor posts it on the issue exactly as a human's guidance is posted
# (`reference/interactive/extension.md` step 4), so the fix pass re-reads it as
# fix context. Everything in it is the reviewers' own words — each carried
# blocker's suggested_fix and its description as evidence — and nothing is
# invented here. A carried blocker the fix passes parked also gets the park
# re-judged against the story's acceptance criteria (#3074) and its base
# behaviour (#3075).
if [[ "$fmt" == "guidance" ]]; then
  # A parked Critical a human settled (#3560) is a Critical, so it always refuses
  # the retry: the refusal names its follow-up, and nothing proposes to fix it.
  local settled_crit=""
  settled_crit=$(jq -r '[ (.round_changelists[-1].blocking // [])[]
      | select((.parked_issue | type) == "number") | "#\(.parked_issue)" ] | unique | join(", ")' \
    "$status_file" 2>/dev/null) || settled_crit=""
  [[ "$(jq -r '.self_guided.eligible' <<< "$verdict")" == "true" ]] || {
    print -u2 -- "build-escalation: the self-guided retry is refused ($(jq -r '.self_guided.refusals | join(", ")' <<< "$verdict")), so there is no automatic guidance to post${settled_crit:+ — a parked Critical a human settled stays a blocker for a human to decide, its follow-up ${settled_crit}}"; exit 2 }
  local items=""
  items=$(jq -r --argjson parked "$parked_json" '
    def sevword: if .=="Critical" then "Critical" elif .=="High" then "Warning" else "Suggestion" end;
    def safe(n): tostring | gsub("[\r\n]"; " ") | gsub("`"; "'"'"'") | .[0:n];
    [ (.round_changelists[-1].blocking // [])[]
      | select((.non_converging == true) and (.possible_false_trip != true)) ]
    | to_entries[]
    | (.key + 1) as $i | .value as $b
    | "\($i). `\($b.file | safe(200))\(if ($b.line | type) == "number" then ":\($b.line)" else "" end)` [\($b.dimension | safe(80))/\(($b.priority // "High") | sevword)] \($b.title | safe(200))"
      + "\n   - Evidence: \(($b.description // "") | safe(600) | if . == "" then "_(the reviewer gave none)_" else . end)"
      + "\n   - Suggested fix: \($b.suggested_fix | safe(600))"
      + (if ($parked[$b.title // ""] // null) != null then
          "\n   - Parked as #\($parked[$b.title]): re-judge the park before parking it again. Apply the suggested fix when an acceptance criterion of the story asks for this surface, or when the diff of the story removed behaviour that exists at its base; otherwise keep it parked and say why."
         else "" end)' "$status_file") || {
    print -u2 -- "build-escalation: could not render the automatic guidance from $status_file"; exit 1 }
  {
    print -r -- "<!-- review-loop-guidance -->"
    print -r -- "<!-- review-loop-guidance-source: automatic -->"
    print -r -- "## 🤖 Automatic guidance — self-guided retry"
    print -r --
    print -r -- "_Posted by the pipeline, not by a human._ This unattended run's review loop exited \`${st}\` at round ${rounds} with its blockers falling ($(jq -r '.series | map(tostring) | join(" → ")' <<< "$verdict")), no Critical open, and every carried blocker holding a reviewer's suggested fix. So it grants itself more rounds **once per run**, guided by the reviewers' own fixes below. A second stuck verdict after this retry takes the reviewers' drafted fixes as guidance where they are not spent yet (#3731), and otherwise stops the run cleanly."
    print -r --
    print -r -- "**Carried blockers**"
    print -r --
    print -r -- "$items"
  }
  exit 0
fi

# --- drafted-guidance render (#3731): the reviewers drafted a fix for every
# carried blocker that is not parked, so the run takes those fixes as its own
# guidance instead of asking a human to confirm them. Posted on the issue as
# review-loop guidance, exactly as a human's is. A parked blocker never enters
# it; a park the fix passes wrote to progress.md gets its re-judge line, as the
# self-guided retry's guidance does.
if [[ "$fmt" == "drafted-guidance" ]]; then
  [[ "$(jq -r '.drafted_grant.eligible' <<< "$verdict")" == "true" ]] || {
    print -u2 -- "build-escalation: the drafted-guidance grant is refused ($(jq -r '.drafted_grant.refusals | join(", ")' <<< "$verdict")), so there is no drafted guidance to post"; exit 2 }
  local ditems=""
  ditems=$(jq -r --argjson parked "$parked_json" '
    def sevword: if .=="Critical" then "Critical" elif .=="High" then "Warning" else "Suggestion" end;
    def safe(n): tostring | gsub("[\r\n]"; " ") | gsub("`"; "'"'"'") | .[0:n];
    [ (.round_changelists[-1].blocking // [])[]
      | select((.non_converging == true) and (.possible_false_trip != true) and ((.parked_issue | type) != "number")) ]
    | to_entries[]
    | (.key + 1) as $i | .value as $b
    | "\($i). `\($b.file | safe(200))\(if ($b.line | type) == "number" then ":\($b.line)" else "" end)` [\($b.dimension | safe(80))/\(($b.priority // "High") | sevword)] \($b.title | safe(200))"
      + "\n   - Evidence: \(($b.description // "") | safe(600) | if . == "" then "_(the reviewer gave none)_" else . end)"
      + "\n   - Suggested fix: \($b.suggested_fix | safe(600))"
      + (if ($parked[$b.title // ""] // null) != null then
          "\n   - Parked as #\($parked[$b.title]): re-judge the park before parking it again. Apply the suggested fix when an acceptance criterion of the story asks for this surface, or when the diff of the story removed behaviour that exists at its base; otherwise keep it parked and say why."
         else "" end)' "$status_file") || {
    print -u2 -- "build-escalation: could not render the drafted guidance from $status_file"; exit 1 }
  {
    print -r -- "<!-- review-loop-guidance -->"
    print -r -- "<!-- review-loop-guidance-source: drafted -->"
    print -r -- "## 🤖 Drafted guidance — the reviewers' own fixes"
    print -r --
    print -r -- "_Posted by the pipeline, not by a human._ This run's review loop exited \`${st}\` at round ${rounds} with blockers carried across rounds, and the reviewers drafted a fix for every one of them. So the run takes those fixes as its own guidance and grants itself more rounds, asking no one. It does so **once per carried blocker**: a blocker carried again after this round takes the usual path, a question to a human when one is present and a clean stop when not."
    print -r --
    print -r -- "**Carried blockers**"
    print -r --
    print -r -- "$ditems"
  }
  exit 0
fi

# --- clean-stop render (#2579): the unattended run that cannot converge. It
# shares every extraction above, and replaces the options list with WHY the run
# stopped and HOW to resume it.
if [[ "$fmt" == "clean-stop" ]]; then
  [[ "$st" == BUDGET_EXHAUSTED || "$st" == ESCALATE_NO_CONVERGENCE ]] || {
    print -u2 -- "build-escalation: a clean stop is only for BUDGET_EXHAUSTED or ESCALATE_NO_CONVERGENCE (got: $st)"; exit 2 }
  local -a why=()
  local f=""
  for f in $(jq -r '.failures[]' <<< "$verdict"); do
    case "$f" in
      too-few-rounds) why+=( "**too-few-rounds** — fewer than two rounds ran, so no trend can show the run is converging" ) ;;
      trend) why+=( "**trend** — the last round's blocking count is not below the round before it" ) ;;
      stuck) why+=( "**stuck** — a blocker carried across rounds unmoved by the fix pass (or the last round is unstamped)" ) ;;
      critical) why+=( "**critical** — the last round still has a CRITICAL blocker" ) ;;
    esac
  done
  (( cap )) && why+=( "**cap** — the automatic grants reached their cap of 2 × the original \`--max-rounds\`, so no more rounds can be granted unattended" )
  (( ${#why} > 0 )) || {
    print -u2 -- "build-escalation: the convergence verdict passes, so this run takes the automatic grant, not a clean stop (pass --cap-reached when record-grant.zsh refused it)"; exit 2 }
  {
    print -r -- "## 🛑 Review loop clean stop — \`${st}\`"
    print -r --
    print -r -- "This unattended run could not converge, so it **stopped cleanly**: no PR, \`main\` untouched, and the review loop's state kept so an attended session can continue from round ${rounds}."
    print -r --
    print -r -- "**Why it stopped**"
    print -r --
    for f in "${why[@]}"; do print -r -- "- $f"; done
    if [[ -n "$detail" ]]; then
      print -r --
      print -r -- "**Remaining blockers**"
      print -r --
      print -r -- "$detail"
    fi
    if [[ -n "$parked_lines" ]]; then
      print -r --
      print -r -- "**Parked, settled by a human answer** (not blockers)"
      print -r --
      print -r -- "$parked_lines"
    fi
    print -r --
    print -r -- "**Round history** (${rounds}/${max_rounds} rounds)"
    print -r --
    print -r -- "$history_lines"
    if [[ -n "$round_table" ]]; then
      print -r --
      print -r -- "**Per-round progress**"
      print -r --
      print -r -- "$round_table"
    fi
    if [[ -n "$class_hist" ]]; then
      print -r --
      print -r -- "**Blocker classes (last two rounds)**"
      print -r --
      print -r -- "$class_hist"
    fi
    print -r --
    print -r -- "**Resume** — in an attended session, run:"
    print -r --
    print -r -- "\`\`\`text"
    print -r -- "/development:resolve-issue ${issue:-<N>} --resume"
    print -r -- "\`\`\`"
    print -r --
    print -r -- "It checks out the branch and continues the loop from round ${rounds} through the interactive extension, where you grant rounds, give guidance or stop. A plain re-run starts fresh."
    if [[ -n "$kept_wd" ]]; then
      # never the expanded home directory in a posted comment: it names the
      # local account. The prefix test quotes $HOME, so a glob character in it
      # matches only itself, and the fold slices by length rather than by
      # pattern; only a whole leading path component is folded.
      local shown_wd="$kept_wd"
      if [[ -n "${HOME:-}" && "$HOME" != "/" ]]; then
        if [[ "$kept_wd" == "$HOME" ]]; then
          shown_wd="~"
        elif [[ "$kept_wd" == "$HOME"/* ]]; then
          shown_wd="~/${kept_wd:$(( ${#HOME} + 1 ))}"
        fi
      fi
      print -r --
      print -r -- "_Kept review-loop state: \`${shown_wd}\`._"
    fi
    if [[ -n "$branch" || -n "$compare_url" ]]; then
      print -r --
      if [[ -n "$compare_url" ]]; then
        print -r -- "_Diff so far: [\`${branch:-branch}\`](${compare_url}) — pushed for review, **no PR opened**._"
      else
        print -r -- "_Diff so far is on branch \`${branch}\` — pushed for review, **no PR opened**._"
      fi
    fi
    print -r --
    print -r -- "<!-- review-loop-clean-stop: ${st} -->"
  }
  exit 0
fi

local verdict_line=""
if (( cap )) || [[ "$(jq -r '.critical_line.reached' <<< "$verdict")" == "true" ]]; then
  # the critical line (#3541): no grant the run can take itself crosses it, so
  # the one question left is put once, recommending a stop
  verdict_line="the **critical line is reached** — the ceiling in force ($(jq -r '.critical_line.ceiling' <<< "$verdict")) is at 2 × the original \`--max-rounds\` ($(jq -r '.critical_line.line' <<< "$verdict")), with the blocker series $(jq -r '.series | map(tostring) | join(" → ")' <<< "$verdict"). **Stop** is the recommended option; more rounds are not."
elif [[ "$(jq -r '.converging' <<< "$verdict")" == "true" ]]; then
  verdict_line="passes (falling, nothing stuck, no CRITICAL) — **+3 rounds** is the recommended option."
else
  verdict_line="fails ($(jq -r '.failures | join(", ")' <<< "$verdict")) — more rounds alone are not recommended; give guidance, waive or stop."
fi

# --- summary render (interactive, #562 resume): shares the extraction above,
# omits options / branch note / marker — the skill drives the live options.
if [[ "$fmt" == "summary" ]]; then
  {
    print -r -- "Review loop **\`${st}\`** — ${rounds}/${max_rounds} rounds."
    print -r --
    print -r -- "$summary"
    if [[ -n "$detail" ]]; then
      print -r --
      print -r -- "**Remaining**"
      print -r --
      print -r -- "$detail"
    fi
    print -r --
    print -r -- "**Round history**"
    print -r --
    print -r -- "$history_lines"
    if [[ -n "$round_table" ]]; then
      print -r --
      print -r -- "**Per-round progress**"
      print -r --
      print -r -- "$round_table"
    fi
    if [[ -n "$class_hist" ]]; then
      print -r --
      print -r -- "**Blocker classes (last two rounds)**"
      print -r --
      print -r -- "$class_hist"
    fi
    if [[ -n "$assessment" ]]; then
      print -r --
      print -r -- "**Convergence assessment**"
      print -r --
      print -r -- "$assessment"
    fi
    print -r --
    print -r -- "**Convergence verdict:** ${verdict_line}"
    if [[ -n "$grants" ]]; then
      print -r --
      print -r -- "Grants consumed: ${grants} (soft cap 5)."
    fi
  }
  exit 0
fi

# assemble the comment
{
  print -r -- "## 🚦 Review loop escalation — \`${st}\`"
  print -r --
  print -r -- "$summary"
  print -r --
  if [[ -n "$detail" ]]; then
    print -r -- "**Details**"
    print -r --
    print -r -- "$detail"
    print -r --
  fi
  if [[ -n "$parked_lines" ]]; then
    print -r -- "**Parked, settled by a human answer** (not blockers)"
    print -r --
    print -r -- "$parked_lines"
    print -r --
  fi
  print -r -- "**Round history** (${rounds}/${max_rounds} rounds)"
  print -r --
  print -r -- "$history_lines"
  print -r --
  if [[ -n "$round_table" ]]; then
    print -r -- "**Per-round progress**"
    print -r --
    print -r -- "$round_table"
    print -r --
  fi
  if [[ -n "$class_hist" ]]; then
    print -r -- "**Blocker classes (last two rounds)**"
    print -r --
    print -r -- "$class_hist"
    print -r --
  fi
  if [[ -n "$assessment" ]]; then
    print -r -- "**Convergence assessment**"
    print -r --
    print -r -- "$assessment"
    print -r --
  fi
  print -r -- "**How to proceed** — reply in this thread, then re-run \`/development:resolve-issue ${issue:-<N>}\` (the run re-reads this issue, including your comment, so your decision becomes implementation context):"
  print -r --
  local i=1 opt=""
  for opt in "${opts[@]}"; do
    print -r -- "${i}. ${opt}"
    (( i++ ))
  done
  if [[ -n "$branch" || -n "$compare_url" ]]; then
    print -r --
    if [[ -n "$compare_url" ]]; then
      print -r -- "_Diff so far: [\`${branch:-branch}\`](${compare_url}) — pushed for review, **no PR opened** (a draft would trigger CI and defeat the local loop)._"
    else
      print -r -- "_Diff so far is on branch \`${branch}\` — pushed for review, **no PR opened**._"
    fi
  fi
  print -r --
  print -r -- "<!-- review-loop-escalation: ${st} -->"
}
