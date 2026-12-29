<!-- Part of reference/chain-steps.md, kept in its own file because chain-steps.md
     sits at the 20,000-byte reference cap: how the root runs a review round its
     issue step hands over (#3493), which chain-steps.md § The issue step points at. -->

## The round hand-off (#3493)

**In a human-started run, the root launches every review round, and the step it
dispatched hands the round over at each boundary.** Only the root session can
launch a workflow: a subagent is never given the Workflow tool, so a step cannot
run the checked-in round workflow
(`development/skills/resolve-issue/workflows/review-round.js`, #3444) itself.
The workflow is launched as it is checked in, never written or changed at run
time.

1. **The step prepares the round and ends.** At each §3.5 round boundary, round
   1's included, the step runs the round protocol's boundary itself, as that
   protocol states it for that kind of round. On most rounds that is its steps
   1 and 2: it mints `T` and starts the detached gate, the gate's directory
   under the work-dir. On a boundary with no fix pass since the last one it
   mints nothing and starts no gate, and the launch input carries `gate: null`
   and the attestation it holds as `held_gate_attest`. On a `<full gate>` suite
   that writes into the tree it starts the gate first and mints `T` once the
   gate settles. In strictly-sequential mode the gate runs in the foreground,
   so the launch input carries `gate: null` and the `held_gate_attest`
   `reference/sequential.md` gives. It writes the round's panel handoff, then the workflow's launch
   input, the `args` object `review-round.js` documents, its `loop_argv`
   holding `--resume` and no `--t0` after round 1 (#3843), to
   `<work_dir>/round-<R>-launch.json` in the run's durable work-dir. Before it
   writes the launch input, it deletes any `<work_dir>/round-<R>-result.json`
   an earlier launch of round R left, so a round asked for again is launched
   again. It ends with verdict `round-requested`, carrying `round` (R) and
   `launch_input`, that file's absolute path, and no `deferred`: the run's
   deferred follow-ups go on the verdict that ends it. It emits no story
   record, since the run has not ended. It first writes the record facts it
   noted so far, the state `reference/telemetry.md` step 4 describes with its
   `outcome` left `null`, to `<work_dir>/story-state.json`; a resumed step
   reads them back, so the record its run ends with keeps the first dispatch's
   facts. It also appends each implementation decision it took in that
   dispatch, §2's included, to `<work_dir>/decisions-taken.json` in the
   four-field form *An answer that differs from its recommendation* gives.
2. **The root launches the round.** When `<work_dir>/round-<R>-result.json`
   already exists beside the launch input, the round ran: the root launches
   nothing and goes to step 3. Otherwise it launches
   `<skill-base-dir>/workflows/review-round.js` with the Workflow tool, its
   `args` the launch input's object unchanged, and writes the workflow's
   returned document to `<work_dir>/round-<R>-result.json` before it does
   anything else. When the launch input cannot be read as one JSON object, or
   the launch throws or returns no JSON object with `round` and `clean`, the
   root writes `{round: R, clean: false, stopped_at: "launch", failed_steps:
   ["launch"], open_decisions: [], error: <message>}` to that file in its
   place and goes on as below. The root stops nothing itself: the fresh step
   reads that result and stops the run. Each of these is one
   `scripts/chain-handoff.zsh` call (#3545), which checks its input and, on its
   exit 3, writes nothing and names why: the `args` are what `launch-args
   --launch <launch input>` prints, the result is written by `record-result
   --launch <launch input> --from <the Workflow task's output file>`, and the
   failure document by `record-result --launch <launch input> --launch-error
   <message>`. A `--from` refusal, a round mismatch included, is a launch that
   returned no usable result: its reason is the `--launch-error` message. So is
   every `launch-args` refusal but the one for a result that already exists.
   When the `--launch-error` call itself exits non-zero, the root takes the
   arms `chain-steps.md` gives a step that still writes no valid verdict.
   When the result's `gate.state` is
   `"gate-stalled"` (#3446), the root tells the human which leaf is silent and
   for how long once it has written the file, in one line:
   `round <R>: the <gate.leaf> heartbeat has been silent for <gate.silent_s> s`.
   When the result is clean, the root then prints the round's progress block
   (#3447) before step 3, as the review loop's `workflow-round.md` says under
   *A progress block at every round boundary*.
3. **The root asks each open decision.** It first sets aside each entry whose
   `question` an entry of `<work_dir>/decisions-asked.json` or
   `<work_dir>/decisions-taken.json` already names, as `reference/checkpoint.md`'s
   resume step 5 does: that question is answered, so the root neither asks nor
   classifies it, prints no notice for it and puts it into no `answers` entry,
   and the rest of this step speaks only of the entries left. It sorts every
   entry of the result's
   `open_decisions` by ARCHITECTURE.md's *Decision rights* contract (#2898) and
   asks only the kinds that contract puts to a human, with AskUserQuestion, the
   entry's `options` as the choices and its `recommendation` marked. The root
   classifies each entry's question itself as `intent`, `gap` or
   `implementation`, by that contract's tie-break: an entry's own `kind` field
   names the round step that raised it, never that classification. An
   unattended root, by the root mode it resolved with
   `scripts/resolve-session.zsh`, asks nothing. Every entry not asked takes its
   `recommendation` as its answer. The root prints the one-line notice for each
   `implementation` entry. **The root classifies each open decision once, and
   that classification is final.** Each entry it asks goes into the next
   handoff's `answers` as `{issue, question, kind, answer}`: `question` the
   entry's `question` verbatim, `kind` the class it asked the entry as, and
   `answer` the human's choice, in the field step-handoff/v1 requires. An entry
   the root does not ask goes into no `answers` entry.
4. **The root re-dispatches a fresh step.** It dispatches a fresh
   `development:resolve-step`, never the agent that asked for the round, with
   the same handoff but `resume` set to the result file's absolute path and
   `answers` holding step 3's answers. `scripts/chain-handoff.zsh prepare-step
   --handoff <scratch_dir>/step-<N>-handoff.json --result <the result's path>
   --answers <a file holding step 3's answers as a JSON array>` writes that
   handoff, replacing `answers`, and moves the step's old verdict file aside.
   Its exit 3 writes nothing: it refuses a verdict other than the
   `round-requested` that asked for this round, an answer with no `kind`, one
   whose `question` is no open decision's verbatim, and one a decisions file
   already names. On an answer refusal the root corrects the answers file
   from step 3's entries and calls again. On any other it reports the reason,
   dispatches nothing and takes the arms `chain-steps.md` gives a step that
   still writes no valid verdict.

**A step's run state survives between dispatches only in its durable work-dir,
never in a step's context.** The launch input, the round's result, the loop's
status file and the gate's directory with its handle all live there, so a fresh
step needs nothing a previous one remembered.

**The re-dispatched step resumes from the result.** It reads the result's
`clean` and `stopped_at` first. When `clean` is false, it takes the round
protocol's recovery for the step `stopped_at` names. A result whose `stopped_at`
is `launch` means the round never ran: the step stops the gate the work-dir
records with its handle and writes verdict `stopped`, cause `tooling`, with a
reason naming the round, and never asks for that round again. Only on a clean
result does it take the round's next step from the loop status, as the round
protocol's terminal arms say. It never re-launches the round itself: every round
it needs, the next one included, is a new `round-requested` verdict. When the
result's `stopped_at` is not `fix`, a fix pass whose verdict the result's
`verdicts.fix` records is never run again: on `AWAITING_FIX` the step then goes
straight to the next round boundary. A result stopped at `fix` with
`verdicts.fix` set, a fix verdict that is not `ok` or a fix that changed nothing
and parked fewer than every blocker, takes the fix step's report-and-stop and
never asks for the next round.
Whatever its verdict, a pass that wrote a dispute takes
`reference/blind-tests.md`, *Disputes*, first, before the next round boundary
or this report-and-stop.
**A fix that changed nothing and parked every blocker may end its round
(#3560).** Each `parked` item of a fix verdict is `{issue, ac_check, file,
dimension, title, settled_by}`, `settled_by` naming the `question` of the human
answer in `<work_dir>/decisions-asked.json` that settles the park, or `null`.
Before that next boundary, when `verdicts.fix` has `files_changed: 0` and parked
every blocker, the step first resumes the loop with `--fix-verdict
<work_dir>/verdict-<R>-fix.json`, as `reference/review-loop/subagents.md` says.
Its exit 0 is `CONVERGED`, and the step goes on to §4. Its exit 20 has promoted
the closing full sweep, and the step takes that round's boundary. Its refusal,
the exit 2 whose stderr `reference/review-loop/subagents.md` names, changes
nothing, and the step takes the next boundary as before. Any other exit 2 is a
usage error: the step reports it and stops. An exit 20 whose status names a red
whole suite is the red-gate fix turn instead, and any other exit is read as any
loop exit is.
The boundary the step takes after a refused `--fix-verdict` can exit 20 with
the closing full sweep queued (#3563): when every blocker was a park a human
settled, that round's delta and carry are empty, so no fix pass follows, and
the step takes that round's boundary again, as a new `round-requested`.
The step tells that exit from the clean result alone, since a refusal writes
nothing: the loop status is `AWAITING_FIX` with zero blocking, and
`<work_dir>/.closing-sweep` holds the result's own round, the status's `rounds`
being one less. The loop consumed nothing of that round, so the boundary the
step takes is the result's own round's. When the marker holds any other round,
the step takes the next round's boundary as before. Taking the result's round
again is an ordinary round boundary with no fix pass since the last one, never
the #3452 relaunch below: the step writes a new round-mode panel handoff, the
launch input's `resume_from` is `null`, and the step runs no `resume-point` and
records no attempts entry. That round's panel plans with `--final`, because the
marker names it.
`development/agents/resolve-step.md` states the step's side.

**A stalled gate is relaunched once, then the run stops (#3446).** A result
whose `stopped_at` is `"gate"` and whose `gate.state` is `"gate-stalled"` names
the silent leaf in `gate.leaf` and its seconds of silence in `gate.silent_s`.
The party that reads it takes this recovery arm, the re-dispatched step on the
chain path and the root on the root-in-session path, and asks the human
nothing. It first stops the gate's process group with the `gate.pgid` handle in
the launch input's `gate.dir`. The stall counts against the one-retry cap below,
its cause `gate-stalled` read from the result's `gate.state`: the first stall of
a round relaunches it once from its resume point, as the next paragraph says,
and a second stall in the same round takes the cap's report-and-stop, with the
round's checkpoint (#2920) kept resumable. A `gate-gone` or `gate-pending`
result keeps the recovery it had before.

**A recovery that would resume mid-round relaunches the round from its resume
point (#3452).** A recovery that resumes or restarts a round, such as a re-run
panel, a restarted boundary, a findings-file or loop re-invoke, a CADENCE
discard or a re-dispatched fix pass, is a new `round-requested` through this
same hand-off, and the relaunched round starts after its last finished step.
A recovery whose remedy is to run a step again first deletes that step's
`<work_dir>/outcome-<R>-<kind>.json`, so the step no longer counts as finished.
A recovery that dispatches a panel in any mode, a CARRY-UNACCOUNTED
`carry-repair` or `carry-redispatch` included, deletes `outcome-<R>-panel.json`,
and the relaunch's round-mode panel stands in for that panel.
The step then runs `<skill-base-dir>/workflows/round-op.zsh resume-point` for
the result's round R, with `--tree` the `tree_id` of the kept
`handoff-<R>-panel.json`. **When it names `loop`, the relaunch is round R
itself, not the next round.** Its boundary mints no new tree identity and
starts no gate. It writes no panel handoff and deletes none of round R's
handoff, outcome, verdict or findings files, so they stay as they are, but it
still deletes the earlier `round-<R>-result.json` before it writes the launch
input, as step 1 says. The launch input carries
that `tree_id`, `gate: null` and `resume_from: "loop"`, and the workflow
dispatches only the fix pass.
**Otherwise the round the loop's status expects next is relaunched through the
usual boundary, in this order.** The boundary always mints `T` and starts the
gate as step 1 says for a round after a fix pass, even with no fix pass since
the last boundary: step 1's no-fix-pass arm, and the round protocol's
findings-file arm, never apply to a relaunch. A gate from the earlier launch is
never reused. Then the step runs `resume-point` for that round again with
`--tree T` and puts the step it names, or `null`, into the launch input's
`resume_from`. When it names a panel, decide or risk step, the boundary
keeps the round's kept panel handoff in place of writing a new one, and the
workflow observes the new gate right after the skipped panel, as it does after a
dispatched one. When it names none, the round starts at the panel on `T`, with
that gate. A round can be resumed from its panel, decide, risk or loop step,
never from its fix step, because a finished fix ends the round. On a
findings-file alias refusal, the recovery deletes `outcome-<R>-panel.json`, so
the relaunched round re-runs the panel into its own findings path; this replaces
that recovery's re-invoke without a panel re-run.
Only a recovery that reports and stops, or fixes a red gate or suite in-session,
runs in the step's own dispatch.

**A relaunch keeps each recovery's one-retry cap.** The step first reads
`<work_dir>/round-<R>-attempts.json`, before it records anything and before the
relaunch's boundary mints `T` or starts a gate. A result's cause is its failed
step's own ground: that step's verdict `cause` in `verdicts`, the result's
`gate.state`, or its `loop.status`, else `null`. When that file already holds an
entry with the result's `stopped_at` and cause, the same cause has come back:
the step takes the recovery's report-and-stop instead, writing verdict
`stopped`, cause `failed`, with a reason naming the round and its `stopped_at`,
and never asks for round R again. Only once it has decided to relaunch does it
append `{round, stopped_at, cause}`, `round` being the round it relaunches, to
that round's attempts file, which no step deletes, and then run the relaunch's
boundary. A red gate or red suite the step fixes
in-session is kept off that one-retry cap but has its own counter in the same
file: for each one, the step appends `{round, stopped_at, red: true}`, and the
one-retry check ignores every `red: true` entry, so a second red after a drift
restart still gets its fix. Once that file already holds 2 `red: true` entries
for round R, the step dispatches no further fix: it writes verdict `stopped`,
cause `failed`, with a reason naming the round.

**An answer that differs from its recommendation is kept until a fix pass
takes it.** The resumed step handles the result's decisions first, in this
order. When the result's `verdicts.fix` is set and its `stopped_at` is not
`fix`, it removes from `<work_dir>/pending-answers.json` the answers that
round's launch input carried in `fix.guidance`; an answer given after a round's
fix pass is never removed by that round's result. Then it records each of the
handoff's `answers` as it is given, as a `{question, kind, choice}` object whose
`choice` is its `answer`, in the JSON array `<work_dir>/decisions-asked.json`,
and never re-classifies an entry the root asked. The panel, decide and risk
subagents of every later round read that file through their handoff's
`work_dir`, so an answer reaches the step that raised its decision, and no step
removes an entry from it. It classifies on its own only the entries of the
result's `open_decisions` that no `<work_dir>/decisions-asked.json` or
`<work_dir>/decisions-taken.json` entry names by `question`: each is
`implementation`, and the
step appends it to `<work_dir>/decisions-taken.json`, a JSON array of the
*Decisions-taken record*'s four fields as
`{question, choice, evidence, how_to_overrule}` objects, its `choice` the
entry's `recommendation`. The step writes
`evidence` and `how_to_overrule` itself when it appends the entry, since an
`open_decisions` entry carries neither. Last, it adds each answer that differs
from its entry's `recommendation` to `<work_dir>/pending-answers.json`.
The next launch input's `fix.guidance` is one string: the guidance rung's
lines (`workflow-round.md`, #3614), any granted-round guidance, then one line per
pending answer, `Decision: <question> — the human
chose: <answer>`, and `null` only when all are empty. When the run ends with
any verdict but `round-requested` and answers are still pending, CONVERGED, a
clean stop and `stopped` included, the step files each one as a follow-up
issue listed in `follow_ups`.

**A gap answer becomes a document change in this story's PR.** For each answer
whose `kind` is `gap`, the resumed step makes the document change that answer
implies on the story's branch, before the round's next step, as an attended
direct run does under ARCHITECTURE.md's *Decision rights* `gap` row, so the
change lands in the story PR. It records the decision as a gap: its
`<work_dir>/decisions-asked.json` entry keeps `kind` `gap` and names the
changed file's repo-relative path as `doc_change`.

**The decisions taken are durable.** §6's PR body builds its
`## Decisions taken` section from `<work_dir>/decisions-taken.json`, and a run
that ends with no PR reports that file's entries, never only the entries of the
dispatch that ends it. Each entry's four fields are written as they are.

**A run stopped at a boundary resumes with no repeated round.** A run stopped
between the root's launch of round R and the step's re-dispatch resumes with
`--resume`, in the root session. The loop checkpoints every round it
consolidates, so a round R the workflow consolidated is `last_round: R` in the
restored work-dir, and `reference/checkpoint.md` § Resuming from a checkpoint
takes round R's exit from the status file and never runs round R's panel,
decide, risk or loop again; in fix states `not-started` and `partial` it
relaunches round R from `loop`, so only its fix pass runs (#3559). A
round stopped before its loop consolidated left no checkpoint of its own:
`checkpoint.zsh read` keeps its handoff, outcome and verdict files, and the
root launches it from the step `resume-point` names, as that section says.

**A pipeline-started run, and an attended `--resume` run in the root session,
launch the round directly. They hand nothing off.** Each runs its rounds in its
own session, as §3.5 says, since neither has a root above it to launch them.
