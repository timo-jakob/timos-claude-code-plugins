<!-- Shard of reference/review-loop.md (#2055), read in its index's order first:
     every review round is the checked-in workflow, on both launch paths (#3449). -->

### Workflow rounds — every round is the checked-in workflow (#3449)

**Every review round is the checked-in round workflow,
`<skill-base-dir>/workflows/review-round.js`, on both launch paths, round 1 and
every later round alike.** The workflow dispatches and sequences every round
step #3442's split assigns to it. `review-round.js`'s header records that split.

**Two launch paths, one round.**

- **A chain step hands the round off.** A step of a human-started run cannot
  launch a workflow, so it hands each round to its root as
  `reference/chain-steps/round-handoff.md` says.
- **A root in session launches the round itself.** A run whose root is in
  session, pipeline-started or an attended `--resume`, has no re-dispatched
  step, so its root does all of it. It runs the round boundary and writes the
  launch input as `round-handoff.md` step 1 says, and launches
  `review-round.js` as its step 2 says. It then reads the result and takes its
  recoveries as that file's re-dispatched step does, with no other change. On a
  clean result that carries an open decision, an attended root in session takes
  step 3 itself and an unattended one takes the plain stop below. Where that
  step would end by asking for the next round, a root in session runs that
  round's boundary as step 1 says and launches it as step 2 says, since no
  root above it will.

**The guidance rung is read at every round boundary after round 1 (#3614).**
On both launch paths, in every session mode, the party that writes round
R's launch input first runs `<skill-base-dir>/scripts/post-rung-guidance.zsh
--status <status_file> --work-dir <work_dir> --issue <N>` on the loop status
round R-1 left. It never stops the run: a run with budget left goes on to round
R. Its `guidance`, when not null, leads the launch input's `fix.guidance`, so
from the round after rung 1 is reached every fix pass carries the rung-1 rule,
and from the round after rung 2 is reached its severity bar and scope limit too
(#3615). At rung 2 it also writes `<work_dir>/guidance-rung-2-reviewers.md`,
which the panel brief passes to every reviewer. Pass it `--repo-dir
<worktree_root>` too: at a rung-2 boundary that opens the closing full sweep it
also writes the lines changed since the last full review to
`<work_dir>/closing-sweep-lines-<R>.json` and lists them at the end of the
reviewers' file, and the loop files a sweep finding on any other line as a
follow-up (#3616). The script posts each rung's
guidance on the issue once, recorded in the work-dir; on a `comment` of
`failed`, relay its stderr line once. Its exit 2 is your own call: fix it.
On its exit 1, relay its stderr line and pass no rung line on.

**A round's result is read as `round-handoff.md` says, on both launch paths,
and so are its recoveries.** This shard restates none of those rules. No root
and no step re-derives a verdict from a subagent's prose.
see `reference/chain-steps/round-handoff.md` § The round hand-off (#3493)

**A failed step relaunches its round once, from its resume point, then the run
stops.** When a
round's result reports a round subagent's step as failed (it returned nothing,
or a document `round-outcome/v1` rejects), the round is relaunched once, from its
resume point as `round-handoff.md` says, under the one-retry cap
`round-handoff.md` keeps. Every other failed step, a launch included, takes
the recovery `round-handoff.md` names for its `stopped_at`. If the same cause fails again, the run names the
failed step and its round, opens no PR and stops, and its checkpoint (#2920)
keeps it resumable. This is the same on both launch paths. No root and no
step re-dispatches a single round subagent of a step the workflow owns:
`**Stall retry.**` in `reference/review-loop/subagents.md` covers only the
conductor's own dispatch on a red gate.

**A stalled gate is told to the human on both launch paths (#3446).** A root
in session that reads a result whose `gate.state` is `"gate-stalled"` prints the
same one line a chain step's root prints when it writes the result, naming the
silent leaf and its seconds of silence, then takes the stalled gate's recovery
arm `round-handoff.md` gives: no party stops a running workflow from outside,
and no wait runs beside an open Workflow call.

**A progress block at every round boundary (#3447).** On both launch paths,
once a clean round result is read, and before the next round's boundary or the
run's ending, the root prints one block to the human: the stdout of
`<skill-base-dir>/scripts/render-progress-block.zsh`, verbatim, called with

- `--changelist <work-dir>/changelist-<R>.json --round <R>` and `--verdict` the
  loop status;
- `--budget` the loop status's `effective_max_rounds`, less one when its
  `closing_sweep_granted` is true, since that figure then counts the sweep's
  extra round, and `--closing-sweep` when `closing_sweep_granted` is true and
  `R` equals `effective_max_rounds`;
- `--finished` the round's last step by #3442's names: `fix` when the result's
  `verdicts.fix` is set, else `loop`;
- `--next panel` when the loop status is `AWAITING_FIX` and the run goes on to
  the next round, with one `--estimate` for each step that round runs, in the
  round's order, `gate`, `panel`, `decide`, `risk`, `fix`: each the stdout of
  `narrate-estimate.zsh --step <step>` with the `--repo-type` and `--sink`
  `estimates.md` names. A step that round does not run, `decide` when round
  R's launch input has `decide: false` and `risk` when it lacks `risk: true`
  (`risk-pass.md` says when), gets no line: the next round's launch input does
  not exist yet when the block is printed. The next gate has no log
  yet, so its line is the literal `estimate for gate: no estimate (no data)`,
  and the gate is narrated once more when it starts, as `estimates.md` says.
  When `--finished` is `loop` and the attestation round R holds, the result's
  `gate.attest` or, with its `gate` null, the one its launch input holds in
  place of a gate, is a full run's bare tree id, the next boundary starts
  no gate and holds that green one, so its gate line is the literal
  `gate: reused (tree <T>)`, `T` that id. When that attestation is `selected:`,
  the next boundary holds no full run's green result and starts the full gate
  (`delta-rounds.md`, item 3), so the gate line stays the `estimate for gate:`
  one; when it is null, that boundary starts no gate at all (`core.md`, *No fix
  pass ran since the last boundary*). The loop step then runs the whole suite
  itself, and the block shows that wait as the gate's no-data line: the root
  passes `--estimate 'estimate for gate: no estimate (no data)'`.
  The `loop` step has no estimator and gets no line;
- or `--ending <the loop status>`, with no `--estimate`, whenever no further
  round follows: on every other loop status, and on an `AWAITING_FIX` round
  that ends in the unattended plain stop below. On a status that escalates, the block is printed before the
  escalation question, and a round the human then grants reports its budget in
  its own block.

The root adds no figure, sum or round-off of its own. The block the loop
appends to `<work-dir>/progress.md` is unchanged. A non-zero exit is a call
built wrong: fix it and run it again. It never stops the round. A clean result
of whose round the loop consolidated nothing gets no block (#3563): when the
loop status is `AWAITING_FIX` with zero blocking and `<work-dir>/.closing-sweep`
holds the result's own round, no `changelist-<R>.json` exists and the root
prints nothing.

**A launch that cannot start is reported, never worked around.** When the
workflow cannot be launched, the run reports the launch error and stops, as
`round-handoff.md` says for a result whose `stopped_at` is `launch`. It never
falls back to dispatching the round subagents itself.

**On a run whose root is in session, a clean round's open decisions follow its
root mode (#3450).** An attended root in session, by the root mode it resolved
with `scripts/resolve-session.zsh`, asks and records them in its own session as
`round-handoff.md` has the chain root do in its step 3 and the re-dispatched
step do under *An answer that differs from its recommendation is kept until a
fix pass takes it*, *A gap answer becomes a document change in this story's PR*
and *The decisions taken are durable*. It skips each open decision
`round-handoff.md` step 3 finds already answered, as that step says. With no handoff to carry them, it records
each answer it was given in `decisions-asked.json` itself, in the form the
re-dispatched step records a handoff's `answers`. Once every open decision of
the round is answered or taken, the root takes the loop status's own path, as
that step does: a `CONVERGED` round goes on to §4 and the PR, an `AWAITING_FIX`
round to the next round, whose launch carries the pending answers in
`fix.guidance`, and every other status to its own terminal path. An answer still
pending when the run ends is filed as a follow-up issue, as `round-handoff.md`
says.

**An unattended root in session, which is a pipeline-started run, takes the
plain stop.** When a clean round result carries an open decision, such a run
ends as a plain stop and prints each decision's question, options and
recommendation. It also posts them as one comment on the issue, which says that
a human answers them with an attended `--resume`. That holds whatever the loop
status, `CONVERGED` included: no PR opens from that round. The round's
checkpoint (#2920) keeps the run resumable until an unattended run without
`--resume` clears it, as §0a says. The stop writes no clean-stop marker, since
writing one deletes the checkpoint, and emits the run's record (§7). It records
no answer.

**The plain stop's one escalation step is posting the typed comment.** When
the loop status goes to *Escalation* (`ESCALATE_*` or `BUDGET_EXHAUSTED`), the
plain stop also posts the typed comment `reference/escalation.md` describes
and takes no other step of that file: it writes no clean-stop marker, clears
no checkpoint, and keeps the round's checkpoint (#2920). Before posting it, the
root replaces that comment's *How to proceed* line and its re-run options with
one line telling the human to answer with
`/development:resolve-issue <N> --resume`, which resumes from that checkpoint.

**A round whose result is not clean has none of its open decisions asked.** The
root takes the recovery `round-handoff.md` names for its `stopped_at` and
neither asks nor records any of its open decisions, in either root mode. A
relaunched round that raises one again is handled as above, and a run that ends
in report-and-stop prints each one's question, options and recommendation with
its report.
On a clean result, a chain root keeps asking each open decision as
`round-handoff.md` step 3 says; on a result that is not clean it asks none, as
above.
