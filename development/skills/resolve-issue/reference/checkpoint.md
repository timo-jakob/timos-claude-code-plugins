# resolve-issue — checkpoints

On-demand reference for `development/skills/resolve-issue/SKILL.md` — read it
when the step that points here is reached, never up front. The marker contract
is stated once in `scripts/checkpoint.zsh`'s header and in ARCHITECTURE.md,
*Resolve-issue telemetry (#1226)*.

## Checkpoints — the recoverable round (#2920)

A run killed from outside — the usage limit, a closed terminal, a crash — never
reaches the clean stop, so without a checkpoint it loses everything it has not
committed and pushed. A checkpoint caps that loss at the round in progress.

**The contract.** No PR is opened until the loop exits `CONVERGED`. The only
earlier pushes are wip checkpoint commits to the feature branch, with no PR. A
wip commit carries no `[skip ci]`: in a repo whose CI runs on every push, the
push-time run is accepted. Squash auto-merge folds the wip commits into one when
the PR merges.

**Every single-issue run checkpoints, attended or unattended.** Its loop
work-dir and status file are the durable pair `clean-stop.zsh dir` prints, so
the state a checkpoint keeps is one a later session can find.

- **Round 0 — the first green gate.** When §3's first gate reports green,
  before round 1 consolidates, run:

  ```bash
  "<skill-base-dir>/scripts/checkpoint.zsh" write --repo-dir <worktree> --issue <N> \
    --round 0 --mode <mode> --run-id <the run's run_id>
  ```

  It commits `wip(resolve-issue #<N>): implementation`, pushes it as the
  Maintenance App and records `last_round: 0`. Omit `--run-id` when `start`
  failed and there is no run id.
- **Round k — every round the loop consolidates.** Pass `--checkpoint <mode>`
  on every invocation of the blocking loop, round 1 and every `--resume` alike.
  After a round consolidates on a green gate, the loop commits
  `wip(resolve-issue #<N>): round <k>`, pushes it and records `last_round: k`.
  A red-gate round never consolidates, so it commits nothing and the marker
  stays.

**A checkpoint is never fatal.** On exit 0 it printed the marker. On exit 1 (a
failed push, say) the previous marker stands and the commit stays local for the
next checkpoint to push. Relay the stderr line once and carry on:
the run loses only that recovery point. When no Maintenance App token can be
minted, the script pushes to `origin` as the user and says so; open-pr still
pushes the final commit as the bot. Under `claude_app_identity=environment`
both push to `origin`, minting nothing. Exit 2 is your own malformed call: fix
it and re-run once.

## Resuming from a checkpoint (#2920)

Reached from §0a when `--resume` finds no kept clean stop (`clean-stop.zsh read`
exit 3). The marker written last wins, because writing either one deletes the
other. When both are found anyway, `clean-stop.zsh read` resumes the clean
stop, says so and deletes the checkpoint.

From `last_round: k`, with k >= 1, step 5 runs before step 4's path: the root
takes the path step 4 names only once step 5 has handled round k's open
decisions (#3450).

1. **Read the checkpoint:**

   ```bash
   "<skill-base-dir>/scripts/checkpoint.zsh" read --repo-dir <worktree> --issue <N> --mode <mode>
   ```

   Exit 3 (no checkpoint either) and exit 4 (mode `unattended`) refuse the
   resume. Exit 5 refuses it too: the remote branch head is not the marker's
   SHA. Exit 1 is an internal failure. On any of them, relay the stderr line,
   emit the run's record as `failed` and stop. Exit 2 is your own malformed
   call: fix it and re-run once.
2. **On exit 0**, the script has already dropped any half-finished later round
   from the work-dir and restored the checkpoint's work-dir and status file. It
   kept round `next_round`'s `handoff-`, `outcome-` and `verdict-` files and
   every work-dir file they name (#3452), and round k's three `fix` files as
   they stood, and marked an `AWAITING_FIX` round k's loop finished (#3559).
   Note `resumed_from: checkpoint` for the run's record, run §0a's dependency
   precheck and, on `PROCEED`, check out the marker's `branch` from `origin`.
   A kill after round k's `AWAITING_FIX` checkpoint leaves its fix pass in one
   of three states: on that checkout run
   `"<skill-base-dir>/scripts/checkpoint.zsh" fix-state --repo-dir <worktree>
   --issue <N>` (#3559), whose exit 1 stops the run as step 1's do.
   - **`not-started`** (no fix pass started, or its changes are not in the
     tree): step 4 relaunches round k from `loop` by the relaunch paragraph
     named below, with the kept `handoff-<k>-panel.json`'s `tree_id`,
     `gate: null` and `resume_from: "loop"`, so only the fix pass runs, before
     round k+1's boundary.
   - **`finished`** (its changes sit uncommitted in the tree): keep them and
     go on to round k+1 from the resume point below; never relaunch round k.
     A fix pass that changed nothing counts as `finished` only when it parked
     every blocker; otherwise the state is `not-started` and round k is
     relaunched from `loop` (#3561).
   - **`partial`** (a changed tree, no finished fix outcome):
     ask the human whether to discard the uncommitted changes. On discard,
     restore the worktree to the checkpoint commit, tracked and untracked
     changes alike (`git reset --hard <sha>`, `git clean -fd`); on keep, leave
     them. Step 4 then relaunches round k from `loop`.

   With `finished` or `null`, first run
   `"<skill-base-dir>/workflows/round-op.zsh" resume-point --work-dir <work_dir>
   --round <next_round> --status-file <status_file> --tree <T>`, with the
   marker's `work_dir` and `status_file` and T the worktree's `git-tree-id.zsh`
   identity. When it names a step, keep the uncommitted changes: steps 3 and 4
   launch round `next_round` from it as the relaunch paragraph (#3452) of
   `reference/chain-steps/round-handoff.md` says, never as its step 1 says.
   When it names none after `AWAITING_FIX`, keep them too: step 4 runs round
   k+1's boundary on that tree by that paragraph's **Otherwise** sentence: new
   T, new gate, panel at T. Other k >= 1 statuses take step 4's terminal path.
   Only from `last_round: 0` with no step named does step 3 run round 1's
   boundary as step 1 says; ask the human whether to discard them first, and
   on "keep" launch it with them.
   The rest of this step runs in every fix state. Then make
   its submodules ready with `init-submodules.zsh`, as §1 does after a fresh
   branch (#3080): its exit 3 is an environment error, never a red gate, so
   report it as one, emit the run's record as `failed` and stop. Then run
   §1b. Skip §0b, §1, §2 and §3, and record `gate_verdict: READY`: the
   interrupted run passed readiness and built the story. An adopted repo also
   takes `reference/blind-tests.md`'s resume rule (#3834). The
   skip of §1 does not leave out its target-architecture lookup (#3354): run it
   right after `init-submodules.zsh`.
3. **From `last_round: 0`** (`loop_resume: false`), enter §3.5 at round 1 and
   start the loop fresh, **without** the loop's `--resume`, from round 1's
   boundary as step 2 says.
4. **From `last_round: k`, with k >= 1** (`loop_resume: true`), round k ended
   on the restored status file's `status`. Take that exit's branch in §3.5,
   exactly as the interrupted run would have: an `AWAITING_FIX` goes on to
   round k+1 from step 2's resume point, so run round k+1's boundary as step 2
   says and invoke the loop **with** `--resume` and
   `--max-rounds <the marker's ceiling>`. That holds as it stands in fix state
   `finished`; in states `not-started` and `partial` round k's fix pass runs
   first, relaunched from `loop` as step 2 says, and round k+1's boundary
   follows that round's result (#3559). Every other status is
   that terminal's own path with the restored status file. Pass the marker's
   `work_dir` and `status_file`, `--checkpoint <mode>` and the run's
   `loop_args` on every invocation. The loop adopts any grant in the restored
   work-dir.
5. **Before step 4's path, the restored round's open decisions (#3450).**
   From `last_round: k`, with k >= 1, before the root takes the restored
   status's path, it reads round k's open decisions from the
   `outcome-<k>-<kind>.json` files in the restored work-dir, each checked with
   `round-outcome.zsh validate`. Each one that no
   `decisions-asked.json` or `decisions-taken.json` entry names by `question`
   it asks and records as `reference/review-loop/workflow-round.md` has an
   attended root in session do. When the validator rejects a file, the root
   relays its stderr line, emits the run's record as `failed` and stops. A
   restored `CONVERGED` status whose decisions are all answered goes on to the
   PR. A kept `outcome-<k>-fix.json` whose `handoff-<k>-fix.json` has
   `trigger: awaiting-fix` is read only in state `finished`: the root then
   asks its open decisions with round k's others, by this step's rule, before
   it goes on to round k+1. In states `not-started` and `partial` the root
   neither validates that file nor asks from it: the relaunched fix pass
   writes it again, and its open decisions come with that round's result
   (#3559). Round k+1's open decisions come with its own result, and the root
   never dispatches a fix pass on its own: round k's runs only in the round
   step 2 relaunches.

The run's record passes the marker's `work_dir` as `--loop-work-dir`.

## A fresh run on kept state (#2920)

A run without `--resume` never adopts kept state. An unattended one has already
cleared the durable folder (§0a); an attended one deletes nothing. Once §1 has
cut the branch, and before §2, either one runs:

```bash
"<skill-base-dir>/scripts/checkpoint.zsh" supersede --repo-dir <worktree> --issue <N> --branch <branch>
```

- **Exit 3** — nothing is kept and the branch is not on the remote. Start fresh.
- **Exit 0** — when a clean-stop marker or `checkpoint.json` was kept, the
  script moved the whole durable folder to `<N>.superseded-<UTC stamp>/` and
  printed it as `superseded_to`; say once that kept state existed and where it
  went. With nothing kept, the branch's remote head is a killed run's own
  `wip(resolve-issue #<N>)` commit and no PR is open on it. The new durable
  folder holds a `lease.json` naming the head the run's first checkpoint push
  may replace — the kept checkpoint's SHA, else the branch's remote head — and
  that push uses
  `--force-with-lease=<branch>:<that SHA>`. It can replace only that head, so a
  branch pushed to since is refused.
- **Exit 1** — report the stderr line and stop before round 1. One cause is a
  branch on the remote with nothing kept whose head is not a killed run's wip
  checkpoint, or has an open PR: no lease may replace it, so the run could
  neither checkpoint nor open its PR. Exit 2 is your own malformed call:
  fix it and re-run once.

§1's branch script stops when the old run's branch still exists locally. In an
attended run, ask the human whether to delete it: its loop state stays in the
superseded folder, and the run's first checkpoint push replaces its remote branch.

## The final commit and the PR (#2920)

A run that pushed checkpoints has wip commits on its branch, and they stay
there. **Never rewrite a pushed checkpoint** — no `reset`, no amend, no rebase
of your own. open-pr's Step 1b refuses to push when the remote branch holds a
commit HEAD does not contain, so folding the wip commits into one would stop
every converged run without a PR. At §5, make the one Conventional Commit **on
top of** them:

```bash
git add -A
git commit --allow-empty   # §5's message, with `Closes #N`
```

`--allow-empty` is for the run whose last checkpoint already holds the whole
change: the commit then carries only the message. Pre-commit runs. Squash
auto-merge folds the wip commits and this one into a single commit on `main`, titled from the PR.

**Once the run's record is emitted (§7), clear the durable folder** —
checkpoint, work-dir and status file together. §6's dossier and parked-issue
links and §7's follow-up refinement and record all read that work-dir, so the
clear is the run's last step:

```bash
"<skill-base-dir>/scripts/clean-stop.zsh" clear --repo-dir <worktree> --issue <N>
```

Every other ending keeps the folder, so a later `--resume` can find it.

## The chain queue in a human-started run (#2942)

**Only the root of a human-started run keeps a queue.** It holds every pending
issue of the run: the named issue's open blockers, the named issue, and every
follow-up filed while building, through every generation. A pipeline-started
run writes no queue file and keeps §7's `refine-issue --follow-up` call and its
rule that a follow-up that parks never stops the run. The root keeps the queue
with `<skill-base-dir>/scripts/chain-queue.zsh`, whose `--repo-dir` and
`--issue` always name the **named** issue. Its file, `chain-queue.json`, lives
in the named issue's durable base, the one `clean-stop.zsh dir` prints, and
`clean-stop.zsh clear` keeps it, so an entry's own run never deletes it, nor
does `checkpoint.zsh supersede` move it. An exit 2 is your own malformed call:
fix it and re-run once. An exit 1 or 5 stops the run (step 5) and keeps the
file; never re-add an entry under another kind.

1. **Start or resume.** Test for the file in that base. **With no queue file**,
   start one: `add --entry <N> --kind named`. **With one**, this run resumes
   (step 7) and starts nothing new.
2. **Queue what the run finds.** When blockers first (#2941) lists the named
   issue's open blockers, `add` each one `--kind blocker --depth <its depth>`;
   a blocker of a later entry is added `--before <that entry>`. When any step's
   verdict lists `follow_ups`, an E3 child's included, `add` each one
   `--kind follow-up --after <the entry that filed it>` with `--finding`: the
   `finding` of its follow-up-origin/v1 comment (`follow-up-origin.zsh parse`),
   or, with no parked-finding record, `{"file": "follow-up", "line": null,
   "dimension": "follow-up", "title": <its title>}`. An E3 child is never an
   entry: its follow-ups go `--after` the epic-kind entry it belongs to, a
   named issue, blocker or follow-up that runs the Epic flow, a refinement
   split's included, and its PR takes E3's own wait. There is no numeric cap.
   `add`'s exit 3 refuses a follow-up whose identity matches one already
   resolved in this run: that is a follow-up cycle, and it stops the run
   (step 5).
3. **Work the queue in order.** Take `next` and run its entry. A follow-up is
   first refined in chained mode (#2939, #2940) by the chained refinement step,
   then built by the issue step, through every generation. This replaces §7's
   `refine-issue --follow-up` call in a human-started run. Each entry's PR
   merges before the next entry branches off fresh main: record it with
   `add --entry <I> --pr <P>` as soon as the step reports it, wait for it as
   blockers first's step 4 waits, then `done --entry <I> --pr <P>`. An
   epic-kind entry has no PR of its own: once the Epic flow closes its epic,
   `done --entry <I>` without `--pr`; an Epic flow that ends with the epic still
   open is a park (step 5). Take `next` once the entry is `done`. Its E3
   children's PRs are recorded on it instead (#3081): as soon as E3 sees a
   child's PR merge, a leaf at any depth of an epic tree included, the root runs
   `add --entry <I> --child-pr <P>`, whether or not the entry ends `done`.

   **Where the PR cannot advance by itself, wait for it before pausing
   (#3078).** It cannot when its checks are green and it has not merged: a
   `REVIEW_REQUIRED` PR on a repo with no Approver, or one still unmerged after
   blockers first's step 4's thirty re-reads in an Approver or override repo.
   The root watches it for 60 minutes, a fixed bound with no option, as
   two bounded `Monitor` calls of `timeout_ms` `1800000` each. The command of
   each is `"<skill-base-dir>/scripts/bounded-wait.zsh" pr --repo <owner/name>
   --pr <P>`, which reads `gh pr view <P> --json state` once a minute and prints
   one line when it ends. The second call runs only when the first ends
   `timeout`. Its `result` decides:
   - `merged` or `already-merged` → close the entry out with
     `chain-queue.zsh close-out --entry <I> --pr <P>`, in place of `done`. It
     prints `cleared: true` when no entry is left and has then deleted the queue
     file: the run is done (step 4) without a question. Otherwise take the
     `next` it prints.
   - `timeout` after the second call → stop (step 5) with `--pause` and the
     reason that PR #P awaits a merge: the report lists that stop as a pause,
     not a failure.
   - `closed-unmerged`, `unreadable`, a script exit 1 or 2, or a `Monitor` call
     that expires with no line → stop (step 5), without `--pause`, naming the
     result.

   A blocker entry, before the named issue's precheck returns `PROCEED`, takes
   only the wait: `merged` or `already-merged` marks it `done` and blockers
   first's step 3 or 5 goes on, and any other ending is blockers first's step 6,
   never `--pause`.
4. **Done.** `next`'s exit 4 means every queued issue is closed and the queue is
   empty. The run is done: `chain-queue.zsh clear` deletes the queue file.
5. **Stop at the first permanent failure.** The run stops at an escalation, CI
   that will not go green, a `blockedBy` cycle, an open foreign blocker, a
   follow-up cycle, or a park. A park is an entry whose own run ends without a
   merged PR on a needs-refinement, needs-split or blocked terminal, #2940's
   `chained refinement stopped:` outcome at §0b, §2 or E1b included, and an
   epic-kind entry that ends with a child still parked. A finding the review
   loop parks as a follow-up is not a park: step 2 queues it. The run never
   skips ahead to independent work in the queue. Inside an epic-kind entry, E3
   keeps #2940's rule and carries on with the children that do not depend on a
   parked child, and then the entry stops the run.
6. **Report every stop once.** A stop before the named issue's precheck returns
   `PROCEED` is blockers first's step 6, unchanged: the `blockers first stopped:`
   comment with `comment_md`, the `blocked` label, and the named issue's
   `precheck-parked` outcome. Every later stop posts one comment on the named
   issue, open or closed, whose body is `chain-queue.zsh report --stopped <I>
   --reason <why>`, beginning `chain stopped:`, and prints the same text in the
   run's report. It applies no label, because the stopping issue keeps what its
   own run posted. Its `Merged in this run:` line lists the PRs recorded on
   `done` entries and includes every merged PR of an epic-kind entry's E3
   children, whether or not that entry is `done`, each PR once.
   Every record keeps its own run's outcome, and no telemetry
   outcome or field is added. The queue file is kept.
7. **Resume from the queue.** A re-run on the named issue that finds the file
   resumes with `next`, the entry that stopped the run. An entry whose recorded
   PR is open, or merged, is waited on as step 3 waits, never a rebuild: a PR
   that merged while the run was paused reads `already-merged`
   at once and is closed out with `close-out`, so a paused last entry clears the
   queue and ends the run with no question asked (#3078). A recorded PR whose
   checks end red stops the run again (step 5) without `--pause`, and one closed
   unmerged makes its entry run again. Any other entry that is now closed is
   marked `done`, and an entry with no recorded PR runs again.

**One status line per transition.** Print one line when a refinement starts or
ends, a split is filed, a build starts, a PR merges, a follow-up is queued, and
the run stops or is done. Each line names the issue and the queue length, the
entries not yet done. An intent or gap answer appears in full, with who gave
it, the human or the refinement's threshold. Implementation decisions appear
only as a count, with a pointer to the issue's *Decisions taken*.
