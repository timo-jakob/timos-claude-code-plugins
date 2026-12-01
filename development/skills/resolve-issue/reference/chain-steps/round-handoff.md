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
   1's included, the step runs the round protocol's steps 1 and 2 itself: it
   mints `T` and starts the detached gate, the gate's directory under the
   work-dir. It writes the round's panel handoff, then the workflow's launch
   input, the `args` object `review-round.js` documents, to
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
   facts.
2. **The root launches the round.** When `<work_dir>/round-<R>-result.json`
   already exists beside the launch input, the round ran: the root launches
   nothing and goes to step 3. Otherwise it launches
   `<skill-base-dir>/workflows/review-round.js` with the Workflow tool, its
   `args` the launch input's object unchanged, and writes the workflow's
   returned document to `<work_dir>/round-<R>-result.json` before it does
   anything else.
3. **The root asks each open decision.** It sorts every entry of the result's
   `open_decisions` by ARCHITECTURE.md's *Decision rights* contract (#2898) and
   asks only the kinds that contract puts to a human, with AskUserQuestion, the
   entry's `options` as the choices and its `recommendation` marked. An
   unattended root, by the root mode it resolved with
   `scripts/resolve-session.zsh`, asks nothing. Every entry not asked takes its
   `recommendation` as its answer. Each answer goes into the next handoff's
   `answers` as `{issue, question, answer}`, with `question` the entry's
   `question` verbatim.
4. **The root re-dispatches a fresh step.** It dispatches a fresh
   `development:resolve-step`, never the agent that asked for the round, with
   the same handoff but `resume` set to the result file's absolute path and
   `answers` holding step 3's answers.

**A step's run state survives between dispatches only in its durable work-dir,
never in a step's context.** The launch input, the round's result, the loop's
status file and the gate's directory with its handle all live there, so a fresh
step needs nothing a previous one remembered.

**The re-dispatched step resumes from the result.** It takes the round's next
step from the loop status alone, as the round protocol's terminal arms say, and
never re-launches the round itself: every round it needs, the next one
included, is a new `round-requested` verdict. A fix pass the result's
`outcomes.fix` records is never run again: on `AWAITING_FIX` the step then goes
straight to the next round boundary. `development/agents/resolve-step.md`
states the step's side.

**A run stopped at a boundary resumes with no repeated round.** A run stopped
between the root's launch of round R and the step's re-dispatch resumes with
`--resume`, in the root session. The loop checkpoints every round it
consolidates, so a round R the workflow consolidated is `last_round: R` in the
restored work-dir, and `reference/checkpoint.md` § Resuming from a checkpoint
takes round R's exit from the status file and never launches round R again. A
round stopped before its loop consolidated left no checkpoint; relaunching it
is #3452's, not this hand-off's.

**A pipeline-started run, and an attended `--resume` run in the root session,
launch the round directly. They hand nothing off.** Each runs its rounds in its
own session, as §3.5 says, since neither has a root above it to launch them.
