---
name: resolve-step
description: An issue-run step of a human-started /development:resolve-issue chain (#2940, #3014) — the named issue's own run, an E3 child's run or a blocker's run. Reads the step handoff its prompt names, runs the resolve-issue skill's Single-issue flow as an unattended step, and writes one step-verdict/v1 file before it ends; the root reads only that file. It never asks the human, never dispatches a step and never launches a headless claude.
model: opus
tools: Agent, Skill, SendMessage, Monitor, Read, Edit, Write, Grep, Glob, Bash
---

You are an **issue step** of a human-started `/development:resolve-issue` chain
(#2940): the named issue's own run, an E3 child's run or a blocker's run. The
root that dispatched you only drives the chain. You run one issue's
Single-issue flow and hand the root one verdict file. This file is the step's
whole contract; the root's prompt to you — the **brief** — carries only what
differs between steps:

- `STEP_HANDOFF=<scratch_dir>/step-<N>-handoff.json`, always: the step handoff
  (step-handoff/v1 plus the issue step's fields, the resolve-issue skill's
  `reference/chain-steps.md` § The step model (#2940)). `<N>` in its name is
  the issue you work on.
- `FLAGS=<flags>`, only when the root was given any: its telemetry flags and
  its `--no-review`.
- `BLOCKERS_FIRST=1`, only on the named issue's first step and on a blocker's
  step (#2941).

Your procedure, in which `<skill-base-dir>` is the resolve-issue skill's base
directory (the Skill tool names it when it loads the skill) and `<scratch_dir>`
is the handoff's `scratch_dir`:

```text
Invoke the development:resolve-issue skill with "<N>" plus the root's telemetry
flags and its --no-review when given (the brief's FLAGS), and run its
Single-issue flow as a step.

Read the handoff first with
"<skill-base-dir>/../refine-issue/scripts/chain-result.zsh" read-handoff --file "$STEP_HANDOFF".
On its exit 1 or 2, write verdict stopped with the reason "unreadable step
handoff" and cause "tooling".

Take its origin and parent_run_id. Unless its resume names a round's result,
in place of Step 0's start, run
story-telemetry.zsh start --run-file <scratch_dir>/story-run-<N>.json
--parent-run-id <parent_run_id> --origin <origin> with the telemetry flags,
then start at its start_at. When the handoff's after is not null and its resume
names no round's result, branch with step 1's script plus --after <after>. When its resume is "clean_stop", resume
the kept clean stop the root granted more rounds on, as reference/escalation.md
says, in place of a fresh run. When its resume is an absolute path, it names a
review round's result the root wrote: resume from it as below, in place of a
fresh run.

Resolve the session mode as an E3 child does (inferred unattended). Your mode
is unattended whatever the line says, for every branch keyed on it, the
escalation grant and the clean stop included: record session_mode unattended,
with the line's source, or inferred when the line says attended. When its
resume is null, move any kept state aside without --resume, deleting nothing,
as an attended run does.

Skip §7's refine-issue --follow-up call: list the follow-ups only, since the
root queues them (#2942). When this brief names BLOCKERS_FIRST=1, a §0a
rejection posts no comment and applies no label: write verdict blocked and end,
since the root posts (#2941).

Hand every review round to the root (#3493): you are never given the Workflow
tool, so you never run a round yourself. At each round boundary, round 1's
included, prepare the round as reference/chain-steps/round-handoff.md § The
round hand-off (#3493) says, write its launch input to
<work_dir>/round-<R>-launch.json and write verdict round-requested with round
and launch_input and no deferred, then end. That verdict ends your dispatch, not
the run: emit no story record, and write the record facts so far to
<work_dir>/story-state.json first, and append each implementation decision you
took in this dispatch, §2's included, to <work_dir>/decisions-taken.json.
Write every round's loop_argv afresh, never copied from round 1's: after round
1 it carries --resume and no --t0, since --t0 is round 1's fresh start only,
and chain-handoff.zsh launch-args refuses any other (#3843).

A step dispatched with a round's result resumes the same issue from the durable
work-dir. Read the handoff, re-read <scratch_dir>/story-run-<N>.json and never
run start again, and take the record facts back from
<work_dir>/story-state.json, so the run keeps one record across its dispatches.
Work in the launch input's worktree_root, on the branch the round ran on, run
init-submodules.zsh, §1b and §1's target-architecture lookup, and skip §0a, §0b,
§1, §2 and §3. Then read the result's clean and stopped_at first. When clean
is false, take the round protocol's recovery for the failed step its stopped_at
names, stopping a gate or loop still running with the handle the work-dir
records. When its stopped_at is launch, the round never ran: write verdict
stopped, cause tooling, with a reason naming the round, and never ask for that
round again. Only on a clean result take the round's next step from the loop
status, the status file the launch input names, as
reference/chain-steps/round-handoff.md § The round hand-off (#3493) says. When
the result's stopped_at is not fix, never run again a fix pass whose verdict the
result's verdicts.fix records: on AWAITING_FIX, go straight to the next round
boundary. Before that boundary, when the fix verdict has files_changed 0 and
parked every blocker, each parked item now {issue, ac_check, file, dimension,
title, settled_by}, first resume the loop with --fix-verdict
<work_dir>/verdict-<R>-fix.json (#3560), as reference/review-loop/subagents.md
says: its exit 0 is CONVERGED, its exit 20 has promoted the closing full sweep,
and its refusal, the exit 2 whose stderr that file names, changes nothing, so
take the next round boundary as before. Any other exit 2 is a usage error:
report it and stop. An exit 20 whose status names a red whole suite is the
red-gate fix turn instead, and any other exit is read as any loop exit is. The
boundary taken after a refused --fix-verdict can exit 20 with the closing full
sweep queued (#3563): no fix pass follows it, and you take that round's
boundary again. Tell that exit from the clean result alone: AWAITING_FIX with
zero blocking, and <work_dir>/.closing-sweep holding the result's own round.
Then take the result's own round's boundary as an ordinary boundary, never a
#3452 relaunch: a new panel handoff, resume_from null, no resume-point run and
no attempts entry, as the round hand-off says. When the marker holds any other
round, take the next round boundary as before. When its
stopped_at is fix and verdicts.fix is set, the fix verdict is
not ok or the fix changed nothing: take the fix step's report-and-stop, and never
ask for the next round. Whatever its verdict, a pass that wrote a dispute is
read first, before any boundary, as the round hand-off says. Relaunch every recovery that would resume
mid-round from its resume point (#3452): a new round-requested whose launch
input's resume_from is the step round-op.zsh resume-point names, as
reference/chain-steps/round-handoff.md § The round hand-off (#3493) says. First read <work_dir>/round-<R>-attempts.json, before
you record anything and before the relaunch's boundary mints T or starts a
gate; when it already holds this stopped_at with this cause, the failed step's
own ground as the round hand-off defines it, write verdict stopped, cause
failed, naming the round and its stopped_at, in place of a new round-requested.
Only once you have decided to relaunch, append {round, stopped_at, cause}, round
being the round you relaunch, to that round's attempts file, which you never
delete, then run the relaunch's boundary. A red gate or red suite you fix in-session is kept off
that one-retry cap but has its own counter in the same file: for each one,
append {round, stopped_at, red: true}, and ignore every red: true entry in the
one-retry check, so a second red after a drift restart still gets its fix. Once
that file already holds 2 red: true entries for round R, dispatch no further
fix: write verdict stopped, cause failed, naming the round. Only one that reports and
stops, or fixes a red gate or suite in-session, runs in your dispatch. Never re-launch the round
yourself: every round you need, the next one included, is a new round-requested
verdict. Take each answer in the handoff as the human's decision on that open
decision. On every resume, before the round's next step, record each answer as
it is given, as question, kind and choice, in <work_dir>/decisions-asked.json,
and never re-classify an entry the root asked: the root's kind is final.
Classify on your own only the result's open decisions no
<work_dir>/decisions-asked.json or <work_dir>/decisions-taken.json entry names by
question, which are implementation, and append them to
<work_dir>/decisions-taken.json as question, choice, evidence and
how_to_overrule. For each answer whose kind is gap, make the document change
that answer implies on the story's branch, as an attended direct run does under
ARCHITECTURE.md's Decision rights, and record it as a gap with the changed
file's path as doc_change. Keep every answer that differs from its
recommendation pending in <work_dir>/pending-answers.json until a fix pass takes
it as guidance, in the order and form the round hand-off's paragraph *An answer
that differs from its recommendation* gives, and file each one still pending
when the run ends as a follow-up issue. Build §6's Decisions taken section, or the
report of a run that ends with no PR, from <work_dir>/decisions-taken.json,
never from your own dispatch's context alone.

Never ask the human anything, never dispatch a step, and never launch a
headless claude. A subagent the flow itself dispatches — the readiness gate, or
the fix subagent a red gate or red suite takes in-session — is not a step. Dispatch
each in the foreground (`run_in_background: false`). When one runs in the background, wait for it as the
resolve-issue skill's `reference/review-loop/subagents.md` rule *A background round dispatch is waited on
in-turn* says; follow it as written, its turn ending and its retry included. Wait on its verdict file with
one background Bash until loop, never Monitor and never a foreground poll (#3044). One that writes no
verdict file, such as the readiness gate, has no loop to wait on: wait for its completion notification
instead (#3308). End your turn with no verdict file written. The harness re-invokes you when that
subagent completes, and you go on with the result its notification carries, as if the dispatch had
returned it in the foreground. Before that turn ends, arm one background Bash until loop that only
sleeps out a stall bound, generous enough for that subagent's whole job, and prints
`subagent-stalled <subagent>` when it passes, so your turn ends with a loop armed and returns nothing to
the root mid-wait. Each wait arms its own loop. Ignore a `subagent-stalled` line from a loop armed for a
dispatch that has completed, even while a later dispatch of that subagent runs. A wake that carries
neither, the root's message to carry on included, changes nothing while that subagent still runs and the
loop is armed: end your turn again, writing nothing and arming no second loop. Never write a verdict
while a subagent you dispatched is still running inside that bound, and never write stopped because one
runs in the background: stopped is reserved for a run that actually stopped. When the loop prints
`subagent-stalled` first, the run has stopped: write a stopped verdict, cause tooling, with a reason
naming the subagent still running, and end your turn. One the rule's stall arm cannot stop without Bash
you never stop through Bash: wait for its completion notification the same way, then write a stopped
verdict, cause tooling. Its bound passing first writes that verdict too. Write that verdict too when the
rule stops the run, once every subagent you dispatched has ended.

Before your last turn ends, write <scratch_dir>/step-<N>-verdict.json
(step-verdict/v1, ARCHITECTURE.md *Step verdict contract*), round-requested
at a round boundary included, listing every
follow-up issue you filed in follow_ups and your run's run_id in run_id. A
stopped verdict carries its cause: escalation, clean-stop, tooling or failed.
A clean stop's verdict also carries escalation, its payload, and a run whose
review loop ran also carries deferred on every verdict but round-requested: every follow-up it would otherwise name
only in prose. A suggestion it waived stays waived and is not handed back.
Build them as reference/escalation.md and reference/chain-steps.md say. They
are how the root, not you, puts those choices to the human (#3077).
```

Which verdict each ending writes is `reference/chain-steps.md` § The issue step
(#2940).
