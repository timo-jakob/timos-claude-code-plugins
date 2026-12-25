<!-- Shard of reference/review-loop.md (#2055), read in its index's order:
     round subagents. Their verdict recovery arms are in recovery-arms.md. -->

### Round subagents — the conductor reads only verdicts (#1935)

Each round's heavy work runs in **fresh subagents**, not in the conductor's
context: a **panel** subagent plans the review and aggregates the reviewers'
replies, while the round workflow dispatches the reviewers it lists (#3536), a **decide** subagent settles the
round's `decides:` claims, a **risk** subagent assesses its blockers while
`corner_case_risk_threshold` is on and in an extension round (#2577), a **fix**
subagent fixes. The conductor
keeps the round boundary and every human decision, exchanging work with subagents only through the `round-handoff/v1` and
`round-verdict/v1` files (ARCHITECTURE.md, *Round handoff and verdict
contracts*).

**Depth budget.** No implementation adds a layer:

- every round: the round workflow → each round subagent and each reviewer,
  side by side at one level; no round subagent dispatches another (#3536);
- the panel subagent dispatches nothing;
- the fix subagent dispatches nothing;
- the decide subagent dispatches nothing;
- the risk subagent dispatches nothing.

A subagent the round workflow starts is given no `Agent` tool, so no round
subagent declares one, and the panel lists its reviewers for the workflow to
dispatch rather than dispatching them (#3536). The `no-agent-tool` cause stays
in the panel's closed set, but no panel raises it any more.

**Dispatch mechanism.** ARCHITECTURE.md's *Subagent dispatch mechanism*
paragraph records a probe **pass**, so the four kinds ship as plugin agents:
`development/agents/round-risk.md` and its `round-panel.md`, `round-fix.md` and
`round-decide.md` siblings;
the risk kind is dispatched per *Risk subagent brief* below. The round
workflow makes every dispatch of a step it owns (`workflow-round.md`); the
conductor's own is the `round-fix` dispatch on a red gate. Each is one fresh
subagent per job — a recovery or a retry is a **new**
dispatch, never a resumed one — with a prompt that names the handoff file and
`<skill-base-dir>`. Make every `round-panel`, `round-fix`, `round-decide` and
`round-risk` dispatch in the foreground (`run_in_background: false`), as
ARCHITECTURE.md's *Subagent dispatch mechanism* records: in the epic E3 child
flow the conductor is itself a subagent, so its own dispatch is nested and
defaults to a background launch, which returns before the verdict is written.
A foreground dispatch returns its verdict in the same turn, so the conductor
carries straight on: **How to wait** governs only the gate — it is not restated
here. A round dispatch that launched in the background anyway is waited on
in-turn, as *A background round dispatch* below says. Each agent body only
points at its brief.

**Contract usage.** The conductor writes every handoff with `round-handoff.zsh
write-handoff` and reads every verdict with `round-handoff.zsh read-verdict`;
a subagent reads its handoff with `read-handoff` and writes its verdict only
with `round-handoff.zsh write-verdict`, each writer passing `--work-dir
<work-dir>`. Neither side hand-writes or hand-parses those files.

**The round boundary is unchanged, and the conductor owns all of it.** It mints
`T` and launches the detached gate — *The round boundary is concurrent* above, or
`reference/sequential.md`'s serial boundary when that mode is on. No subagent
launches or waits on the gate. The panel handoff's `tree_id` is `T`.

**The carry precondition stays with the conductor.** Before writing a panel
handoff for any round ≥ 2, run step 1's read-before-plan check — `jq length` on
`<work-dir>/verify-<R>.json`. An absent, zero-byte or unreadable carry is
report-and-stop.

**What the conductor puts in a handoff.** Every key ARCHITECTURE.md's
`round-handoff/v1` table lists for the kind — the table is the key set. The
values only the conductor can supply:

- **every kind:** `round`; `tree_id` is the round's `T`; `worktree_root` is the
  implementation worktree (*Build each reviewer's scope block* above),
  resolved with `:A`;
- **panel:** `base` is the loop's `--base`, resolved to a commit; `mode` is
  `round`, so `carry_entries` is `[]`, on every panel handoff the conductor
  writes, a relaunched round's included; `delta_base` is the tree identity
  **read from** `<work-dir>/tree-<R-1>.txt` on every round ≥ 2 — its content,
  never the path — and `null` on round 1; `carried_finding_ids` names the
  entries of `verify-<R>.json`, and is `[]` when it holds none.

A non-zero `round-handoff.zsh write-handoff` exit, or a `read-verdict` exit 1 or
2, is report-and-stop.

**The conductor narrates the round** from the panel verdict's
`findings_count`, the status JSON and the loop's progress block; the round
workflow consolidates (`workflow-round.md`). When the line naming both
panels arrives in the `notices` of the panel's outcome document beside an `ok`
verdict, the fallback engaged this round (#2909): print that line first, as
`reference/ask-branches.md` § RS-06a
says. A non-`ok` panel verdict takes *Verdict recovery arms (#1937)* below.

**When the fix subagent runs.** On exit 20, read `final_changelist.summary.blocking`
from the status JSON:

- **non-zero** → the round workflow runs the fix pass (`workflow-round.md`).
  After its `ok` verdict, take the next round's boundary.
- **zero** → the closing-sweep promotion (step 3). No fix runs; take the next
  round's boundary as step 3 says.
- **zero, with a verdict naming a red whole suite (#2926)** → not the zero arm:
  the conductor fixes it in-session (the red-suite note in
  `exit-20-awaiting-fix.md`), and a no-edit re-run of a flaky red is exempt
  from the *changed nothing* stop below.

On a **red gate** (the boundary's step 6), dispatch the fix subagent with
`trigger: gate-red` and `gate_log` naming the gate's recorded output. After an
`ok` verdict, the conductor restarts the boundary from its step 1.

The gate-red handoff the conductor writes, and the launch input's `fix` object
the round workflow builds the awaiting-fix handoff from, both carry the round's
`grant` (or `null`) and its `guidance` (composed as `round-handoff.md` says of
`fix.guidance`), and `profile_fix_rules` — the loaded profile's *Fix-pass rules*
reference, or `null` when that heading begins with `none` (§1b's test). The
gate-red handoff also carries `rule2_mandatory` (step 3's histogram trigger);
the round workflow reads it from the loop. When `profile_fix_rules` is non-null,
the dispatch prompt carries that heading's body, since the subagent cannot load
a skill; on the workflow route the root passes that body as
`fix.profile_fix_rules_body`, and the workflow's fix prompt carries it. Both
also carry `acceptance_criteria_file` (#3074): `acceptance-criteria.md` in the
handoff's work-dir, which the conductor composes once per run from the issue
body it already fetched — the body's acceptance criteria verbatim, followed by
its `story-spec/v1` block when one exists — and writes into the blocking loop's
work-dir before the first round launch or fix handoff of the run, whichever
comes first, replacing any copy an earlier run left. With neither, as on
a run on a bare branch, the field is `null` and any copy an earlier run left is
deleted.

**A fix verdict that is not `ok` is report-and-stop**, on either trigger; on
`gate-red` it is §3's *abandon and report*. **A fix that changed nothing is
report-and-stop** too: an `ok` verdict with `fix_applied: false` or
`files_changed: 0` never restarts the boundary on an unchanged tree. The one
exception is an `awaiting-fix` pass that parked every blocker under step 3's
rule 1 — the `- parked:` notes in `<work-dir>/progress.md` name each of the
round's blocking items. Take the next boundary there, so the parked items are
re-raised as step 3 says.
A pass that wrote a dispute is exempt (`reference/blind-tests.md`, *Disputes*).

**A fix pass that changed nothing and parked every blocker ends the round by
what the parks are (#3560).** When every blocker of the round is a parked
blocker below Critical that a human answer in `<work-dir>/decisions-asked.json`
settles, the gate is green and the round was full-scope, the step resumes the
loop and the round ends `CONVERGED` with no further panel: a panel on an
unchanged tree can raise nothing the round has not already seen. On a delta
round the next round is the closing full sweep, as for any delta round with no
blockers. When any parked blocker is unsettled or Critical, the step takes the
next boundary as before, so that blocker is re-raised. The resume is
`resolve-story-loop.zsh --resume --fix-verdict <work-dir>/verdict-<R>-fix.json`
with the run's `--repo`, `--base`, `--issue`, `--work-dir`, `--status-file`,
`--test-cmd`, `--checkpoint` and `loop_args`, and none of `--findings-file`,
`--findings-tree`, `--carry-accounting`, `--risk`, `--step-timings` or `--t0`.
The loop refuses it, exit 2 with nothing written, wherever those conditions do
not hold, and its stderr then begins `resolve-story-loop: --fix-verdict
refused:`. That refusal changes nothing, and the conductor takes the next
boundary. An exit 2 with any other stderr is a usage error of the resume:
report it and stop, and never take the next boundary on it. Any other exit is
read as any loop exit is.
**The boundary taken after a refused `--fix-verdict` can queue the closing full
sweep (#3563).** When every blocker of round R was a park a human settled, that
boundary's delta and carry are both empty, and the loop exits 20
`AWAITING_FIX` with round R+1 queued as the closing full sweep and its status
reporting R rounds. No fix pass follows that exit, since no blocker is left:
the conductor takes round R+1's boundary again, and that round is the closing
full sweep. The conductor tells that exit by its zero blocking and by
`<work-dir>/.closing-sweep` holding R+1, the round whose boundary it just took,
never by the refusal, which writes nothing. When the marker holds R+2, round
R+1 was consolidated as a delta round with no blockers, and the next boundary
is round R+2's. Taking round R+1's boundary again is an ordinary boundary with
no fix pass since the last one, never a relaunch of the round: the conductor
clears as below and writes a new round-mode panel handoff, the launch input's
`resume_from` is `null`, and it runs no `resume-point` and records no attempts
entry. That panel plans with `--final`.

**Before every dispatch, clear what an earlier dispatch of the same round and
kind left behind**: delete `<work-dir>/verdict-<R>-<kind>.json` and, for a
panel, what its mode replaces:

- a **`round`**-mode panel also deletes `findings-round-<R>.json`,
  `carry-lines-<R>.txt` and `carry-round-<R>.json`;
- a **`carry-repair`** panel deletes nothing more;
- a **`carry-redispatch`** panel also deletes
  `<work-dir>/findings-round-<R>-carry.json` and
  `<work-dir>/verify-<R>-carry.json`, and keeps `findings-round-<R>.json`,
  `carry-lines-<R>.txt` and `carry-round-<R>.json`.

The conductor still owns this clear for a round-mode panel the round workflow
dispatches: it clears before it writes a new panel handoff at a round boundary,
a relaunched round's included. A boundary that keeps the round's kept panel
handoff, a `resume_from` of panel, decide, risk or loop, deletes none of these
files.

A delete that fails is report-and-stop. Without it, a re-dispatch that dies
reads back as the earlier verdict.

**Stall retry.** It covers only the conductor's own dispatches, the `round-fix`
dispatch on a red gate: a step the round workflow owns is never re-dispatched
alone, and its round is relaunched as `workflow-round.md` says. For the
conductor's own, a missing or invalid verdict is exactly a `round-handoff.zsh
read-verdict` exit 3, a missing file included. It gets exactly one re-dispatch,
then report-and-stop — a fresh subagent with a freshly written handoff. A
verdict that validates but is not `ok` is not a stall, and recovery dispatches
(#1937's) don't count against the retry.

**A background round dispatch is waited on in-turn (#2034).** When a
`round-panel`, `round-fix`, `round-decide` or `round-risk` dispatch launched in
the background anyway — the flag left out, or ignored —
the conductor waits for that dispatch's `<work-dir>/verdict-<R>-<kind>.json`
with the verdict-file loop of `core.md`'s end-the-turn wait rule — one background
`until` loop on that file, never `Monitor` and never a foreground Bash poll
(#3044) — then reads it with `round-handoff.zsh read-verdict`. The loop ends
when the file exists, printing `verdict-written`, or when its stall bound
passes, printing `verdict-stalled`:

```bash
V=<work-dir>/verdict-<R>-<kind>.json end=$(( $(date +%s) + <bound in seconds> ))
until [ -e "$V" ]; do
  [ "$(date +%s)" -lt "$end" ] || { echo "verdict-stalled: $V"; exit 3; }
  sleep 15
done
echo "verdict-written: $V"
```

The loop's last printed line decides, as `core.md`'s wait rule says:
`verdict-written` takes the `read-verdict` read, and `verdict-stalled` takes the
stall below. A call that returns with neither line is a waiter that died, not a
stall: re-test the verdict file, read it when it is there, and otherwise re-arm
the same loop once. A second early return is report-and-stop, with the
background dispatch left running.

Its completion notice is a second wake source: with the loop still
armed, re-test the verdict file. Present, read it; the loop's later
`verdict-written` exit is already handled: no re-read, no re-consolidation.
Missing, it is a stall now: stop the loop, take the stall arm. A dispatch
completion notice is not a call that returns with neither line, and it never
re-arms the loop.

The bound is an elapsed-time ceiling inside the loop: set it generous enough
for that kind's whole job — a panel, which fans out to reviewers, is routinely
the longest — since a bound that expires on a healthy subagent spends the stall
retry. This holds on the single-issue flow and the
epic E3 child flow alike: an E3 child conductor is itself a subagent, and one
that ended its turn would return to its parent mid-round, with no verdict read
and its gate left running, and never be re-invoked. That is an ending with no
loop armed: once the loop is launched the turn ends, and the harness re-invokes
the conductor, a subagent included, when the loop exits. A verdict still missing
when the loop prints `verdict-stalled` is a stall, but the stall retry above applies to it only
once that background dispatch is stopped and confirmed ended, so no two
subagents of one round and kind ever run at once; the re-dispatch is made in
the foreground. A background dispatch that cannot be stopped is
report-and-stop, never re-dispatched.

**Everything else is unchanged.** Exit codes 0, 14, 10, 11, 12, 13, 2 and 1 take
their existing paths, from the status JSON alone — except a mid-run exit 2 on
the CARRY-UNACCOUNTED, CADENCE or never-ran arm, which takes
`#### Verdict recovery arms (#1937)`.
Residue and escalation
stay in the conductor, because each needs a human.

**The structural criterion.** The conductor reads only verdicts, status JSON and
its work-dir state — never reviewer output, a findings file's contents or a
diff. There is one named exception, human-driven: NOT APPLICABLE option (2) on
a full round (step 2), *"you read the story diff yourself"*, which only the
human can choose. The risk pass (#1921) is not an
exception: while `corner_case_risk_threshold` is on, the risk subagent assesses
the aggregate and the round workflow passes its verdict's `risk_file` as
`--risk` unopened; when the threshold is off or ignored, no risk subagent is dispatched.
An extension round (#2577) is the exception: it is assessed even then, as *The
risk pass* says.

The verdict recovery arms come next, in their own shard:
see `reference/review-loop/recovery-arms.md` § Verdict recovery arms (#1937)
