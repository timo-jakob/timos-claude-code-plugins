#!/usr/bin/env bats
#
# The round hand-off in a human-started resolve-issue run (#3493, epic #3441).
#
# Only the root session can launch a workflow, so in a human-started run the
# root launches every review round and the issue step it dispatched hands the
# round over at each boundary: the step ends with a `round-requested` verdict
# naming the round and its launch input, the root launches the checked-in
# workflow, writes the round's result to the durable work-dir and re-dispatches
# a fresh step whose handoff's `resume` names that result.
#
# The verdict check is extracted from reference/chain-steps.md and RUN, so the
# new arm's field rules red here rather than in a live chain. The prose pins are
# anchored by content, never by line number (#1189).

bats_require_minimum_version 1.5.0

load assertions

setup() {
  export HOME="$BATS_TEST_TMPDIR/home"
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  STEPS="$REPO_ROOT/development/skills/resolve-issue/reference/chain-steps.md"
  HANDOFF="$REPO_ROOT/development/skills/resolve-issue/reference/chain-steps/round-handoff.md"
  RSTEP="$REPO_ROOT/development/agents/resolve-step.md"
  ARCH="$REPO_ROOT/ARCHITECTURE.md"
}

# A file's text on one line, whitespace squeezed, so a wrapped phrase matches.
flat() { tr '\n' ' ' < "$1" | tr -s ' '; }

# The ARCHITECTURE.md section from a `### ` heading to the next `##`/`###`.
arch_section() {
  awk -v h="$1" 'index($0, "### " h) == 1 { f = 1; print; next } f && /^##/ { exit } f' "$ARCH"
}

# The round hand-off shard, on one line (#3493).
steps_section() { flat "$HANDOFF"; }

verdict_filter() {
  perl -0ne "print \$1 if /jq -e -s --argjson n <N> --arg kind <issue\\|refinement> '(length == 1 and .*?)' <scratch_dir>\\/step-<N>-verdict\\.json/s" "$STEPS"
}

check() {  # <verdict json> [issue|refinement] -> exit status of the documented check
  local f; f="$(verdict_filter)"
  [ -n "$f" ] || { echo "could not extract the verdict check from $STEPS" >&2; return 99; }
  printf '%s' "$1" | jq -e -s --argjson n 3493 --arg kind "${2:-issue}" "$f" >/dev/null
}

rr() {  # <jq object of fields> -> a round-requested verdict document
  jq -cn --argjson x "$1" \
    '{schema: "step-verdict/v1", issue: 3493, verdict: "round-requested", follow_ups: []} + $x'
}

refuse() {  # <issue|refinement> <doc>: the check must answer false (1), never break
  run check "$2" "$1"
  [ "$status" -eq 1 ] || { echo "accepted or broke on ($1): $2 (status $status)"; return 1; }
}

# --- AC1: the verdict arm --------------------------------------------------------

@test "#3493 the verdict check accepts a well-formed round-requested verdict from an issue step" {
  check "$(rr '{"round": 1, "launch_input": "/h/.claude/resolve-issue/r/3493/work-dir/round-1-launch.json"}')"
  check "$(rr '{"round": 7, "launch_input": "/w/round-7-launch.json", "run_id": "resolve-issue-1-abcd"}')"
}

@test "#3493 the verdict check rejects round-requested with a field missing or malformed" {
  local doc
  for doc in \
    "$(rr '{"launch_input": "/w/round-1-launch.json"}')" \
    "$(rr '{"round": 1}')" \
    "$(rr '{}')" \
    "$(rr '{"round": 0, "launch_input": "/w/round-0-launch.json"}')" \
    "$(rr '{"round": 1.5, "launch_input": "/w/round-1-launch.json"}')" \
    "$(rr '{"round": "1", "launch_input": "/w/round-1-launch.json"}')" \
    "$(rr '{"round": null, "launch_input": "/w/round-1-launch.json"}')" \
    "$(rr '{"round": 1, "launch_input": "w/round-1-launch.json"}')" \
    "$(rr '{"round": 1, "launch_input": ""}')" \
    "$(rr '{"round": 1, "launch_input": null}')" \
    "$(rr '{"round": 1, "launch_input": 7}')" \
    "$(rr '{"round": 1, "launch_input": "/w/round-1-launch.json", "deferred": {"suggested_follow_ups": []}}')"
  do
    refuse issue "$doc"
  done
}

@test "#3493 a refinement step never ends round-requested" {
  refuse refinement "$(rr '{"round": 1, "launch_input": "/w/round-1-launch.json"}')"
}

@test "#3493 ARCHITECTURE.md's step verdict contract carries the round-requested arm" {
  local t; t="$(arch_section 'Step verdict contract (#2940)' | tr '\n' ' ' | tr -s ' ')"
  contains "$t" '| `round-requested` | `round` (int ≥ 1), the review round the step asks the root to launch, and `launch_input`, the absolute path of that round'"'"'s launch input (#3493) |'
  contains "$t" 'An issue-run step hands each review round to the root with round-requested, which ends its dispatch but not its run (#3493): only the root session can launch a workflow, so the root launches the round, writes its result to the run'"'"'s durable work-dir and re-dispatches a fresh step whose handoff'"'"'s resume is that result'"'"'s absolute path.'
  contains "$t" 'A refinement step never ends round-requested.'
}

# --- AC2: the root launches the round and relays ----------------------------------

@test "#3493 chain-steps.md § The issue step routes round-requested to the hand-off shard" {
  local t; t="$(flat "$STEPS")"
  contains "$t" '`round-requested` at each review round boundary, which is not an ending.'
  contains "$t" '**`round-requested`** → the root launches the round with the checked-in workflow, asks each open decision and re-dispatches a fresh step whose `resume` names the round'"'"'s result. The run goes on, so nothing is counted: see `reference/chain-steps/round-handoff.md` § The round hand-off (#3493)'
  # the pointer sits inside § The issue step, and its target heading exists
  local i h r
  i="$(grep -n '^## The issue step (#2940)' "$STEPS" | cut -d: -f1)"
  h="$(grep -n 'reference/chain-steps/round-handoff.md' "$STEPS" | head -1 | cut -d: -f1)"
  r="$(grep -n '^## The chained refinement step (#2940)' "$STEPS" | cut -d: -f1)"
  [ -n "$i" ] && [ -n "$h" ] && [ -n "$r" ]
  [ "$i" -lt "$h" ]
  [ "$h" -lt "$r" ]
  grep -qx '## The round hand-off (#3493)' "$HANDOFF"
}

@test "#3493 the root launches the checked-in workflow, asks each open decision and re-dispatches a fresh step" {
  local t; t="$(steps_section 'The round hand-off (#3493)')"
  local needle
  for needle in \
    '**In a human-started run, the root launches every review round, and the step it dispatched hands the round over at each boundary.**' \
    'Only the root session can launch a workflow: a subagent is never given the Workflow tool, so a step cannot run the checked-in round workflow (`development/skills/resolve-issue/workflows/review-round.js`, #3444) itself.' \
    'the step runs the round protocol'"'"'s boundary itself, as that protocol states it for that kind of round. On most rounds that is its steps 1 and 2: it mints `T` and starts the detached gate, the gate'"'"'s directory under the work-dir.' \
    'On a boundary with no fix pass since the last one it mints nothing and starts no gate, and the launch input carries `gate: null` and the attestation it holds as `held_gate_attest`.' \
    'On a `<full gate>` suite that writes into the tree it starts the gate first and mints `T` once the gate settles.' \
    'When the launch input cannot be read as one JSON object, or the launch throws or returns no JSON object with `round` and `clean`, the root writes `{round: R, clean: false, stopped_at: "launch", failed_steps: ["launch"], open_decisions: [], error: <message>}` to that file in its place and goes on as below.' \
    'The root stops nothing itself: the fresh step reads that result and stops the run.' \
    'The root classifies each entry'"'"'s question itself as `intent`, `gap` or `implementation`, by that contract'"'"'s tie-break: an entry'"'"'s own `kind` field names the round step that raised it, never that classification.' \
    'The root prints the one-line notice for each `implementation` entry. **The root classifies each open decision once, and that classification is final.**' \
    'It writes the round'"'"'s panel handoff, then the workflow'"'"'s launch input, the `args` object `review-round.js` documents, its `loop_argv` holding `--resume` and no `--t0` after round 1 (#3843), to `<work_dir>/round-<R>-launch.json` in the run'"'"'s durable work-dir.' \
    'Before it writes the launch input, it deletes any `<work_dir>/round-<R>-result.json` an earlier launch of round R left, so a round asked for again is launched again.' \
    'It ends with verdict `round-requested`, carrying `round` (R) and `launch_input`, that file'"'"'s absolute path, and no `deferred`: the run'"'"'s deferred follow-ups go on the verdict that ends it. It emits no story record, since the run has not ended.' \
    'It first writes the record facts it noted so far, the state `reference/telemetry.md` step 4 describes with its `outcome` left `null`, to `<work_dir>/story-state.json`; a resumed step reads them back, so the record its run ends with keeps the first dispatch'"'"'s facts.' \
    'It also appends each implementation decision it took in that dispatch, §2'"'"'s included, to `<work_dir>/decisions-taken.json` in the four-field form *An answer that differs from its recommendation* gives.' \
    'The workflow is launched as it is checked in, never written or changed at run time.' \
    'When `<work_dir>/round-<R>-result.json` already exists beside the launch input, the round ran: the root launches nothing and goes to step 3.' \
    'Otherwise it launches `<skill-base-dir>/workflows/review-round.js` with the Workflow tool, its `args` the launch input'"'"'s object unchanged, and writes the workflow'"'"'s returned document to `<work_dir>/round-<R>-result.json` before it does anything else.' \
    'It sorts every entry of the result'"'"'s `open_decisions` by ARCHITECTURE.md'"'"'s *Decision rights* contract (#2898) and asks only the kinds that contract puts to a human, with AskUserQuestion, the entry'"'"'s `options` as the choices and its `recommendation` marked.' \
    'An unattended root, by the root mode it resolved with `scripts/resolve-session.zsh`, asks nothing. Every entry not asked takes its `recommendation` as its answer.' \
    'Each entry it asks goes into the next handoff'"'"'s `answers` as `{issue, question, kind, answer}`: `question` the entry'"'"'s `question` verbatim, `kind` the class it asked the entry as, and `answer` the human'"'"'s choice, in the field step-handoff/v1 requires.' \
    'An entry the root does not ask goes into no `answers` entry.' \
    'It dispatches a fresh `development:resolve-step`, never the agent that asked for the round, with the same handoff but `resume` set to the result file'"'"'s absolute path and `answers` holding step 3'"'"'s answers.' \
    '**A step'"'"'s run state survives between dispatches only in its durable work-dir, never in a step'"'"'s context.**' \
    'The launch input, the round'"'"'s result, the loop'"'"'s status file and the gate'"'"'s directory with its handle all live there, so a fresh step needs nothing a previous one remembered.'
  do
    contains "$t" "$needle"
  done
}

@test "#3493 the handoff's resume may name a round's result" {
  local t; t="$(flat "$STEPS")"
  contains "$t" '`resume` is `null`, or `"clean_stop"` on a step an attended root re-dispatches to resume a granted clean stop (`reference/escalation.md`, #3077), or the absolute path of a review round'"'"'s result (#3493).'
}

# --- AC3: the step resumes from the result ----------------------------------------

@test "#3493 chain-steps.md: the re-dispatched step takes its next step from the loop status and never re-launches the round" {
  local t; t="$(steps_section 'The round hand-off (#3493)')"
  contains "$t" '**The re-dispatched step resumes from the result.** It reads the result'"'"'s `clean` and `stopped_at` first. When `clean` is false, it takes the round protocol'"'"'s recovery for the step `stopped_at` names.'
  contains "$t" 'Only on a clean result does it take the round'"'"'s next step from the loop status, as the round protocol'"'"'s terminal arms say. It never re-launches the round itself: every round it needs, the next one included, is a new `round-requested` verdict.'
  # the clean:false recovery is stated before the loop-status rule, and 'alone' is gone
  local before="${t%%Only on a clean result does it take*}"
  contains "$before" 'When `clean` is false, it takes the round protocol'"'"'s recovery for the step `stopped_at` names.'
  lacks "$t" 'from the loop status alone'
  lacks "$t" '`recommendation` to the file.'
  lacks "$t" '`{question, answer}` objects'
  contains "$t" 'When the result'"'"'s `stopped_at` is not `fix`, a fix pass whose verdict the result'"'"'s `verdicts.fix` records is never run again: on `AWAITING_FIX` the step then goes straight to the next round boundary.'
  contains "$t" 'A result stopped at `fix` with `verdicts.fix` set, a fix verdict that is not `ok` or a fix that changed nothing and parked fewer than every blocker, takes the fix step'"'"'s report-and-stop and never asks for the next round.'
  lacks "$t" 'A fix pass whose verdict the result'"'"'s `verdicts.fix` records is never run again'
  contains "$t" '`development/agents/resolve-step.md` states the step'"'"'s side.'
  local needle
  for needle in \
    'A result whose `stopped_at` is `launch` means the round never ran: the step stops the gate the work-dir records with its handle and writes verdict `stopped`, cause `tooling`, with a reason naming the round, and never asks for that round again.' \
    'Only a recovery that reports and stops, or fixes a red gate or suite in-session, runs in the step'"'"'s own dispatch.' \
    '**An answer that differs from its recommendation is kept until a fix pass takes it.**' \
    'The resumed step handles the result'"'"'s decisions first, in this order. When the result'"'"'s `verdicts.fix` is set and its `stopped_at` is not `fix`, it removes from `<work_dir>/pending-answers.json` the answers that round'"'"'s launch input carried in `fix.guidance`; an answer given after a round'"'"'s fix pass is never removed by that round'"'"'s result.' \
    'Then it records each of the handoff'"'"'s `answers` as it is given, as a `{question, kind, choice}` object whose `choice` is its `answer`, in the JSON array `<work_dir>/decisions-asked.json`, and never re-classifies an entry the root asked.' \
    'It classifies on its own only the entries of the result'"'"'s `open_decisions` that no `<work_dir>/decisions-asked.json` or `<work_dir>/decisions-taken.json` entry names by `question`: each is `implementation`, and the step appends it to `<work_dir>/decisions-taken.json`, a JSON array of the *Decisions-taken record*'"'"'s four fields as `{question, choice, evidence, how_to_overrule}` objects, its `choice` the entry'"'"'s `recommendation`.' \
    'The step writes `evidence` and `how_to_overrule` itself when it appends the entry, since an `open_decisions` entry carries neither.' \
    'Last, it adds each answer that differs from its entry'"'"'s `recommendation` to `<work_dir>/pending-answers.json`.' \
    'Each entry'"'"'s four fields are written as they are.' \
    '**A relaunch keeps each recovery'"'"'s one-retry cap.** The step first reads `<work_dir>/round-<R>-attempts.json`, before it records anything and before the relaunch'"'"'s boundary mints `T` or starts a gate.' \
    'A result'"'"'s cause is its failed step'"'"'s own ground: that step'"'"'s verdict `cause` in `verdicts`, the result'"'"'s `gate.state`, or its `loop.status`, else `null`.' \
    'When that file already holds an entry with the result'"'"'s `stopped_at` and cause, the same cause has come back: the step takes the recovery'"'"'s report-and-stop instead, writing verdict `stopped`, cause `failed`, with a reason naming the round and its `stopped_at`, and never asks for round R again.' \
    'Only once it has decided to relaunch does it append `{round, stopped_at, cause}`, `round` being the round it relaunches, to that round'"'"'s attempts file, which no step deletes, and then run the relaunch'"'"'s boundary.' \
    'A red gate or red suite the step fixes in-session is kept off that one-retry cap but has its own counter in the same file: for each one, the step appends `{round, stopped_at, red: true}`, and the one-retry check ignores every `red: true` entry, so a second red after a drift restart still gets its fix.' \
    'Once that file already holds 2 `red: true` entries for round R, the step dispatches no further fix: it writes verdict `stopped`, cause `failed`, with a reason naming the round.' \
    '**The decisions taken are durable.** §6'"'"'s PR body builds its `## Decisions taken` section from `<work_dir>/decisions-taken.json`, and a run that ends with no PR reports that file'"'"'s entries, never only the entries of the dispatch that ends it.' \
    'The next launch input'"'"'s `fix.guidance` is one string: the guidance rung'"'"'s lines (`workflow-round.md`, #3614), any granted-round guidance, then one line per pending answer, `Decision: <question> — the human chose: <answer>`, and `null` only when all are empty.' \
    'When the run ends with any verdict but `round-requested` and answers are still pending, CONVERGED, a clean stop and `stopped` included, the step files each one as a follow-up issue listed in `follow_ups`.'
  do
    contains "$t" "$needle"
  done
}

@test "#3493 resolve-step.md hands every round to the root and resumes from a round's result" {
  local t; t="$(flat "$RSTEP")"
  local needle
  for needle in \
    'When its resume is an absolute path, it names a review round'"'"'s result the root wrote: resume from it as below, in place of a fresh run.' \
    'Hand every review round to the root (#3493): you are never given the Workflow tool, so you never run a round yourself.' \
    'At each round boundary, round 1'"'"'s included, prepare the round as reference/chain-steps/round-handoff.md § The round hand-off (#3493) says, write its launch input to <work_dir>/round-<R>-launch.json and write verdict round-requested with round and launch_input and no deferred, then end.' \
    'That verdict ends your dispatch, not the run: emit no story record, and write the record facts so far to <work_dir>/story-state.json first, and append each implementation decision you took in this dispatch, §2'"'"'s included, to <work_dir>/decisions-taken.json.' \
    'A step dispatched with a round'"'"'s result resumes the same issue from the durable work-dir.' \
    'Read the handoff, re-read <scratch_dir>/story-run-<N>.json and never run start again, and take the record facts back from <work_dir>/story-state.json, so the run keeps one record across its dispatches.' \
    'Take its origin and parent_run_id. Unless its resume names a round'"'"'s result, in place of Step 0'"'"'s start, run' \
    'a run whose review loop ran also carries deferred on every verdict but round-requested:' \
    'Work in the launch input'"'"'s worktree_root, on the branch the round ran on, run init-submodules.zsh, §1b and §1'"'"'s target-architecture lookup, and skip §0a, §0b, §1, §2 and §3.' \
    'Then read the result'"'"'s clean and stopped_at first.' \
    'Only on a clean result take the round'"'"'s next step from the loop status, the status file the launch input names, as reference/chain-steps/round-handoff.md § The round hand-off (#3493) says.' \
    'Relaunch every recovery that would resume mid-round from its resume point (#3452): a new round-requested whose launch input'"'"'s resume_from is the step round-op.zsh resume-point names, as reference/chain-steps/round-handoff.md § The round hand-off (#3493) says.' \
    'Only one that reports and stops, or fixes a red gate or suite in-session, runs in your dispatch.' \
    'Build §6'"'"'s Decisions taken section, or the report of a run that ends with no PR, from <work_dir>/decisions-taken.json, never from your own dispatch'"'"'s context alone.' \
    'When the result'"'"'s stopped_at is not fix, never run again a fix pass whose verdict the result'"'"'s verdicts.fix records: on AWAITING_FIX, go straight to the next round boundary.' \
    'When its stopped_at is fix and verdicts.fix is set, the fix verdict is not ok or the fix changed nothing: take the fix step'"'"'s report-and-stop, and never ask for the next round.' \
    'When clean is false, take the round protocol'"'"'s recovery for the failed step its stopped_at names, stopping a gate or loop still running with the handle the work-dir records.' \
    'Never re-launch the round yourself: every round you need, the next one included, is a new round-requested verdict.' \
    'Take each answer in the handoff as the human'"'"'s decision on that open decision.' \
    'On every resume, before the round'"'"'s next step, record each answer as it is given, as question, kind and choice, in <work_dir>/decisions-asked.json, and never re-classify an entry the root asked: the root'"'"'s kind is final.' \
    'Classify on your own only the result'"'"'s open decisions no <work_dir>/decisions-asked.json or <work_dir>/decisions-taken.json entry names by question, which are implementation, and append them to <work_dir>/decisions-taken.json as question, choice, evidence and how_to_overrule.' \
    'For each answer whose kind is gap, make the document change that answer implies on the story'"'"'s branch, as an attended direct run does under ARCHITECTURE.md'"'"'s Decision rights, and record it as a gap with the changed file'"'"'s path as doc_change.' \
    'Keep every answer that differs from its recommendation pending in <work_dir>/pending-answers.json until a fix pass takes it as guidance, in the order and form the round hand-off'"'"'s paragraph *An answer that differs from its recommendation* gives, and file each one still pending when the run ends as a follow-up issue.' \
    'First read <work_dir>/round-<R>-attempts.json, before you record anything and before the relaunch'"'"'s boundary mints T or starts a gate; when it already holds this stopped_at with this cause, the failed step'"'"'s own ground as the round hand-off defines it, write verdict stopped, cause failed, naming the round and its stopped_at, in place of a new round-requested.' \
    'Only once you have decided to relaunch, append {round, stopped_at, cause}, round being the round you relaunch, to that round'"'"'s attempts file, which you never delete, then run the relaunch'"'"'s boundary.' \
    'A red gate or red suite you fix in-session is kept off that one-retry cap but has its own counter in the same file: for each one, append {round, stopped_at, red: true}, and ignore every red: true entry in the one-retry check, so a second red after a drift restart still gets its fix.' \
    'Once that file already holds 2 red: true entries for round R, dispatch no further fix: write verdict stopped, cause failed, naming the round.' \
    'When the handoff'"'"'s after is not null and its resume names no round'"'"'s result, branch with step 1'"'"'s script plus --after <after>.' \
    'When its stopped_at is launch, the round never ran: write verdict stopped, cause tooling, with a reason naming the round, and never ask for that round again.' \
    'A subagent the flow itself dispatches — the readiness gate, or the fix subagent a red gate or red suite takes in-session — is not a step.' \
    '(step-verdict/v1, ARCHITECTURE.md *Step verdict contract*), round-requested at a round boundary included,' \
    'When its resume is null, move any kept state aside without --resume, deleting nothing, as an attended run does.'
  do
    contains "$t" "$needle"
  done
  # the clean:false recovery precedes the loop-status rule; no dangling #3449 pointer
  local before="${t%%Only on a clean result take the round*}"
  contains "$before" 'When clean is false, take the round protocol'"'"'s recovery for the failed step its stopped_at names'
  lacks "$t" 'from the loop status alone'
  lacks "$t" '#3449'
  # a round-result resume must never move the run's kept state aside
  lacks "$t" 'Unless its resume is "clean_stop", move any kept state aside'
  # the step dispatches no round subagent: the workflow runs them
  lacks "$t" 'panel, fix, decide or risk subagent'
}

@test "#3493 blockers-first takes round-requested as no ending, on a blocker's step and the named issue's" {
  local t; t="$(flat "$REPO_ROOT/development/skills/resolve-issue/reference/interactive/blockers-first.md")"
  contains "$t" '- `round-requested` → not an ending: take the issue step'"'"'s own `round-requested` arm (#3493), and read the re-dispatched step'"'"'s verdict here.'
  contains "$t" 'Its `round-requested` is not an ending either: it takes the issue step'"'"'s own arm, and the re-dispatched step'"'"'s verdict comes back here.'
}

@test "#3493 decision 5: the root classifies each open decision once and the resumed step never re-classifies it" {
  local t; t="$(steps_section)"
  contains "$t" '**The root classifies each open decision once, and that classification is final.**'
  contains "$t" 'Each entry it asks goes into the next handoff'"'"'s `answers` as `{issue, question, kind, answer}`'
  contains "$t" 'and never re-classifies an entry the root asked.'
  contains "$t" 'It classifies on its own only the entries of the result'"'"'s `open_decisions` that no `<work_dir>/decisions-asked.json` or `<work_dir>/decisions-taken.json` entry names by `question`: each is `implementation`'
  # the step no longer classifies the result's entries a second time
  lacks "$t" 'Then it classifies each entry of the result'"'"'s `open_decisions` as step 3 says'
  local r; r="$(flat "$RSTEP")"
  contains "$r" 'and never re-classify an entry the root asked: the root'"'"'s kind is final.'
  contains "$r" 'Classify on your own only the result'"'"'s open decisions no <work_dir>/decisions-asked.json or <work_dir>/decisions-taken.json entry names by question, which are implementation,'
}

@test "#3493 decision 6: a gap answer becomes a document change in this story's PR" {
  local t; t="$(steps_section)"
  contains "$t" '**A gap answer becomes a document change in this story'"'"'s PR.** For each answer whose `kind` is `gap`, the resumed step makes the document change that answer implies on the story'"'"'s branch, before the round'"'"'s next step, as an attended direct run does under ARCHITECTURE.md'"'"'s *Decision rights* `gap` row, so the change lands in the story PR.'
  contains "$t" 'It records the decision as a gap: its `<work_dir>/decisions-asked.json` entry keeps `kind` `gap` and names the changed file'"'"'s repo-relative path as `doc_change`.'
  local r; r="$(flat "$RSTEP")"
  contains "$r" 'For each answer whose kind is gap, make the document change that answer implies on the story'"'"'s branch, as an attended direct run does under ARCHITECTURE.md'"'"'s Decision rights, and record it as a gap'
}

# --- AC4 and the decision's point 4: resumable, and who hands off ------------------

@test "#3493 a run stopped at a boundary resumes from the work-dir with no repeated round" {
  local t; t="$(steps_section 'The round hand-off (#3493)')"
  contains "$t" '**A run stopped at a boundary resumes with no repeated round.** A run stopped between the root'"'"'s launch of round R and the step'"'"'s re-dispatch resumes with `--resume`, in the root session.'
  contains "$t" 'The loop checkpoints every round it consolidates, so a round R the workflow consolidated is `last_round: R` in the restored work-dir, and `reference/checkpoint.md` § Resuming from a checkpoint takes round R'"'"'s exit from the status file and never runs round R'"'"'s panel, decide, risk or loop again; in fix states `not-started` and `partial` it relaunches round R from `loop`, so only its fix pass runs (#3559).'
  contains "$t" 'A round stopped before its loop consolidated left no checkpoint of its own: `checkpoint.zsh read` keeps its handoff, outcome and verdict files, and the root launches it from the step `resume-point` names, as that section says.'
  lacks "$t" 'relaunching it is #3452'
  # the section it names states that resume
  local c; c="$(flat "$REPO_ROOT/development/skills/resolve-issue/reference/checkpoint.md")"
  contains "$c" '## Resuming from a checkpoint (#2920)'
  contains "$c" 'round k ended on the restored status file'"'"'s `status`.'
}

@test "#3493 a pipeline-started run and an attended --resume run launch the round directly" {
  local t; t="$(steps_section 'The round hand-off (#3493)')"
  contains "$t" '**A pipeline-started run, and an attended `--resume` run in the root session, launch the round directly. They hand nothing off.** Each runs its rounds in its own session, as §3.5 says, since neither has a root above it to launch them.'
}

@test "#3493 each round hand-off rule sentence is pinned on its own" {
  local t; t="$(steps_section)"
  local needle
  for needle in \
    'Every entry not asked takes its `recommendation` as its answer.' \
    '**A pipeline-started run, and an attended `--resume` run in the root session, launch the round directly.'
  do
    contains "$t" "$needle"
  done
}

# --- #3503: an answered open decision is never asked again ----------------------
#
# round-handoff.md step 3 sets aside an entry decisions-asked.json or
# decisions-taken.json already names, the answers file reaches the panel, decide
# and risk subagents through work_dir, and the resumed step classifies only what
# neither file names. resolve-step.md restates the classification sentence.

H3503_NEEDLES=(
  '3. **The root asks each open decision.** It first sets aside each entry whose `question` an entry of `<work_dir>/decisions-asked.json` or `<work_dir>/decisions-taken.json` already names, as `reference/checkpoint.md`'"'"'s resume step 5 does: that question is answered, so the root neither asks nor classifies it, prints no notice for it and puts it into no `answers` entry, and the rest of this step speaks only of the entries left.'
  'and never re-classifies an entry the root asked. The panel, decide and risk subagents of every later round read that file through their handoff'"'"'s `work_dir`, so an answer reaches the step that raised its decision, and no step removes an entry from it. It classifies on its own only the entries of the result'"'"'s `open_decisions`'
  'It classifies on its own only the entries of the result'"'"'s `open_decisions` that no `<work_dir>/decisions-asked.json` or `<work_dir>/decisions-taken.json` entry names by `question`: each is `implementation`, and the step appends it to `<work_dir>/decisions-taken.json`'
)
R3503_NEEDLE='Classify on your own only the result'"'"'s open decisions no <work_dir>/decisions-asked.json or <work_dir>/decisions-taken.json entry names by question, which are implementation, and append them to <work_dir>/decisions-taken.json as question, choice, evidence and how_to_overrule.'
H3503_RETIRED='that no answer names by `question`, the entries the root did not ask'
R3503_RETIRED='open decisions no answer names by question'

h3503_pins() {  # <round-handoff.md squeezed> <resolve-step.md squeezed>
  local n
  for n in "${H3503_NEEDLES[@]}"; do contains "$1" "$n" || return 1; done
  contains "$2" "$R3503_NEEDLE" || return 1
  lacks "$1" "$H3503_RETIRED" || return 1
  lacks "$2" "$R3503_RETIRED" || return 1
}

@test "#3503 AC2-AC5: step 3 skips an answered question, the answers file reaches every later round, and only unnamed entries are classified" {
  h3503_pins "$(steps_section)" "$(flat "$RSTEP")"
  contains "$(steps_section)" "The panel, decide and risk subagents of every later round read that file through their handoff's \`work_dir\`, so an answer reaches the step that raised its decision, and no step removes an entry from it."
}

@test "#3503 MUTATION: cutting each new sentence, or restoring a retired clause, reds the pins" {
  local t r n
  t="$(steps_section)"; r="$(flat "$RSTEP")"
  for n in "${H3503_NEEDLES[@]}"; do
    run h3503_pins "${t//"$n"/}" "$r"
    [ "$status" -ne 0 ] || { echo "still held after cutting: $n"; return 1; }
  done
  run h3503_pins "$t" "${r//"$R3503_NEEDLE"/}"
  [ "$status" -ne 0 ] || { echo "still held after cutting the resolve-step.md sentence"; return 1; }
  run h3503_pins "$t $H3503_RETIRED" "$r"
  [ "$status" -ne 0 ] || { echo "still held with the round-handoff.md clause restored"; return 1; }
  run h3503_pins "$t" "$r $R3503_RETIRED"
  [ "$status" -ne 0 ] || { echo "still held with the resolve-step.md clause restored"; return 1; }
}

# --- #3452: a relaunch resumes from the round's last finished step -----------------

@test "#3452 round-handoff.md: a recovery relaunches the round from its resume point, and the old whole-round rule is gone" {
  local t; t="$(steps_section 'The round hand-off (#3493)')"
  local needle
  for needle in \
    '**A recovery that would resume mid-round relaunches the round from its resume point (#3452).** A recovery that resumes or restarts a round, such as a re-run panel, a restarted boundary, a findings-file or loop re-invoke, a CADENCE discard or a re-dispatched fix pass, is a new `round-requested` through this same hand-off, and the relaunched round starts after its last finished step.' \
    'A recovery whose remedy is to run a step again first deletes that step'"'"'s `<work_dir>/outcome-<R>-<kind>.json`, so the step no longer counts as finished.' \
    'A recovery that dispatches a panel in any mode, a CARRY-UNACCOUNTED `carry-repair` or `carry-redispatch` included, deletes `outcome-<R>-panel.json`, and the relaunch'"'"'s round-mode panel stands in for that panel.' \
    'The step then runs `<skill-base-dir>/workflows/round-op.zsh resume-point` for the result'"'"'s round R, with `--tree` the `tree_id` of the kept `handoff-<R>-panel.json`.' \
    '**When it names `loop`, the relaunch is round R itself, not the next round.** Its boundary mints no new tree identity and starts no gate.' \
    'It writes no panel handoff and deletes none of round R'"'"'s handoff, outcome, verdict or findings files, so they stay as they are, but it still deletes the earlier `round-<R>-result.json` before it writes the launch input, as step 1 says.' \
    'The launch input carries that `tree_id`, `gate: null` and `resume_from: "loop"`, and the workflow dispatches only the fix pass.' \
    '**Otherwise the round the loop'"'"'s status expects next is relaunched through the usual boundary, in this order.** The boundary always mints `T` and starts the gate as step 1 says for a round after a fix pass, even with no fix pass since the last boundary: step 1'"'"'s no-fix-pass arm, and the round protocol'"'"'s findings-file arm, never apply to a relaunch. A gate from the earlier launch is never reused.' \
    'Then the step runs `resume-point` for that round again with `--tree T` and puts the step it names, or `null`, into the launch input'"'"'s `resume_from`.' \
    'When it names a panel, decide or risk step, the boundary keeps the round'"'"'s kept panel handoff in place of writing a new one, and the workflow observes the new gate right after the skipped panel, as it does after a dispatched one. When it names none, the round starts at the panel on `T`, with that gate.' \
    'A round can be resumed from its panel, decide, risk or loop step, never from its fix step, because a finished fix ends the round.' \
    'On a findings-file alias refusal, the recovery deletes `outcome-<R>-panel.json`, so the relaunched round re-runs the panel into its own findings path; this replaces that recovery'"'"'s re-invoke without a panel re-run.' \
    'Only a recovery that reports and stops, or fixes a red gate or suite in-session, runs in the step'"'"'s own dispatch.'
  do
    contains "$t" "$needle"
  done
  contains "$t" '**When it names `loop`, the relaunch is round R itself, not the next round.**'
  contains "$t" 'A gate from the earlier launch is never reused.'
  lacks "$t" 'relaunched as a whole new round, starting at the panel'
  lacks "$t" 'Until #3452'
  lacks "$t" 'takes no resume argument'
  lacks "$t" 'Once that boundary has minted'
  lacks "$t" 'and never on the loop relaunch, the boundary starts the gate'
  lacks "$(flat "$RSTEP")" 'Until #3452'
  # the bound is unchanged: the attempts file stays the only cap, and a failed launch still stops
  contains "$t" 'A result whose `stopped_at` is `launch` means the round never ran: the step stops the gate the work-dir records with its handle and writes verdict `stopped`, cause `tooling`'
  lacks "$t" 'reset'
  lacks "$t" 'clears no file'
}

@test "#3560 the step ends a round whose fix parked every blocker through the loop's --fix-verdict" {
  local t; t="$(steps_section 'The round hand-off (#3493)')"
  contains "$t" '**A fix that changed nothing and parked every blocker may end its round (#3560).** Each `parked` item of a fix verdict is `{issue, ac_check, file, dimension, title, settled_by}`, `settled_by` naming the `question` of the human answer in `<work_dir>/decisions-asked.json` that settles the park, or `null`.'
  contains "$t" 'Before that next boundary, when `verdicts.fix` has `files_changed: 0` and parked every blocker, the step first resumes the loop with `--fix-verdict <work_dir>/verdict-<R>-fix.json`'
  contains "$t" 'Its exit 0 is `CONVERGED`, and the step goes on to §4. Its exit 20 has promoted the closing full sweep, and the step takes that round'"'"'s boundary. Its refusal, the exit 2 whose stderr `reference/review-loop/subagents.md` names, changes nothing, and the step takes the next boundary as before. Any other exit 2 is a usage error: the step reports it and stops. An exit 20 whose status names a red whole suite is the red-gate fix turn instead, and any other exit is read as any loop exit is.'
  local r; r="$(flat "$RSTEP")"
  contains "$r" 'Before that boundary, when the fix verdict has files_changed 0 and parked every blocker, each parked item now {issue, ac_check, file, dimension, title, settled_by}, first resume the loop with --fix-verdict <work_dir>/verdict-<R>-fix.json (#3560)'
  contains "$r" 'its exit 0 is CONVERGED, its exit 20 has promoted the closing full sweep, and its refusal, the exit 2 whose stderr that file names, changes nothing, so take the next round boundary as before. Any other exit 2 is a usage error: report it and stop. An exit 20 whose status names a red whole suite is the red-gate fix turn instead, and any other exit is read as any loop exit is.'
}

@test "#3563 the boundary the step takes after a refused --fix-verdict can queue the closing full sweep, with no fix pass" {
  local t; t="$(steps_section 'The round hand-off (#3493)')"
  contains "$t" 'The boundary the step takes after a refused `--fix-verdict` can exit 20 with the closing full sweep queued (#3563): when every blocker was a park a human settled, that round'"'"'s delta and carry are empty, so no fix pass follows, and the step takes that round'"'"'s boundary again, as a new `round-requested`.'
  local r; r="$(flat "$RSTEP")"
  contains "$r" 'The boundary taken after a refused --fix-verdict can exit 20 with the closing full sweep queued (#3563): no fix pass follows it, and you take that round'"'"'s boundary again.'
  contains "$t" 'The step tells that exit from the clean result alone, since a refusal writes nothing: the loop status is `AWAITING_FIX` with zero blocking, and `<work_dir>/.closing-sweep` holds the result'"'"'s own round, the status'"'"'s `rounds` being one less.'
  contains "$t" 'The loop consumed nothing of that round, so the boundary the step takes is the result'"'"'s own round'"'"'s. When the marker holds any other round, the step takes the next round'"'"'s boundary as before.'
  contains "$t" 'Taking the result'"'"'s round again is an ordinary round boundary with no fix pass since the last one, never the #3452 relaunch below: the step writes a new round-mode panel handoff, the launch input'"'"'s `resume_from` is `null`, and the step runs no `resume-point` and records no attempts entry. That round'"'"'s panel plans with `--final`, because the marker names it.'
  contains "$r" 'Tell that exit from the clean result alone: AWAITING_FIX with zero blocking, and <work_dir>/.closing-sweep holding the result'"'"'s own round. Then take the result'"'"'s own round'"'"'s boundary as an ordinary boundary, never a #3452 relaunch: a new panel handoff, resume_from null, no resume-point run and no attempts entry, as the round hand-off says. When the marker holds any other round, take the next round boundary as before.'
}
