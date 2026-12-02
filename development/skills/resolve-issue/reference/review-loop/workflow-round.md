<!-- Shard of reference/review-loop.md (#2055), read in its index's order first:
     every review round is the checked-in workflow, on both launch paths (#3449). -->

### Workflow rounds — every round is the checked-in workflow (#3449)

**Every review round is the checked-in round workflow,
`<skill-base-dir>/workflows/review-round.js`, on both launch paths, round 1 and
every later round alike.** For every round step #3442's split assigns to the
workflow, the workflow governs wherever `SKILL.md` or another shard has the
conductor dispatch or sequence that step. `review-round.js`'s header records that split.
Those shards are superseded here rather than edited, the way *Round subagents*
(#1935) superseded steps 1 and 3: what they say a step must do still holds,
done by the workflow. The superseded prose is not an alternative a run may
take, and no sentence of it is a choice, a fallback or a flag.

**Two launch paths, one round.**

- **A chain step hands the round off.** A step of a human-started run cannot
  launch a workflow, so it hands each round to its root as
  `reference/chain-steps/round-handoff.md` says.
- **A root in session launches the round itself.** A run whose root is in
  session, pipeline-started or an attended `--resume`, has no re-dispatched
  step, so its root does all of it. It runs the round boundary and writes the
  launch input as `round-handoff.md` step 1 says, and launches
  `review-round.js` as its step 2 says. It then reads the result and takes its
  recoveries as that file's re-dispatched step does, with the open-decision
  stop below in place of step 3 and no other change. Where that step would end
  by asking for the next round, a root in session runs that round's boundary
  as step 1 says and launches it as step 2 says, since no root above it will.

**A round's result is read as `round-handoff.md` says, on both launch paths,
and so are its recoveries.** This shard restates none of those rules. No root
and no step re-derives a verdict from a subagent's prose.
see `reference/chain-steps/round-handoff.md` § The round hand-off (#3493)

**A failed step gets one whole-round relaunch, then the run stops.** When a
round's result reports a round subagent's step as failed (it returned nothing,
or a document `round-outcome/v1` rejects), the round is relaunched once, as a
whole new round starting at the panel, under the one-retry cap
`round-handoff.md` keeps. Every other failed step, a launch included, takes
the recovery `round-handoff.md` names for its `stopped_at`. If the same cause fails again, the run names the
failed step and its round, opens no PR and stops, and its checkpoint (#2920)
keeps it resumable. This is the same on both launch paths. **The one
re-dispatch of `**Stall retry.**` in `reference/review-loop/subagents.md` is
superseded for every step the workflow owns:** no root and no step
re-dispatches a single round subagent.

**A launch that cannot start is reported, never worked around.** When the
workflow cannot be launched, the run reports the launch error and stops, as
`round-handoff.md` says for a result whose `stopped_at` is `launch`. It never
falls back to dispatching the round subagents itself.

**On a run whose root is in session, an open decision stops the run, for
now.** Until #3450 lands, when a clean round result carries an open decision,
such a run ends as a plain stop and prints each decision's question, options
and recommendation. That holds when the loop status is `CONVERGED` too: no PR
opens from that round. The round's checkpoint (#2920) keeps the run resumable.
The stop writes no clean-stop marker, since writing one deletes the checkpoint,
and emits the run's record (§7). When the result is not clean, the root takes
the recovery `round-handoff.md` names for its `stopped_at` and neither asks nor
records any of its open decisions. A relaunched round that raises one again
stops as above, and a run that ends in report-and-stop prints each one's
question, options and recommendation with its report. A root in session asks
the human nothing here.
A chain root keeps asking each open decision as `round-handoff.md` step 3 says.
