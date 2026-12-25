# resolve-issue — the blind test author

On-demand reference for `development/skills/resolve-issue/SKILL.md` — read it
when §2's *Same-PR test-case lifecycle*, §6 or a resume points here, never up
front. The seal, the requirements bundle, the agent's verdict and the dry run
are `quality`'s contracts, stated in ARCHITECTURE.md (*Acceptance seal contract
(`acceptance-seal/v1`)*, *Requirements bundle contract
(`requirements-bundle/v1`)*, *Acceptance author verdict
(`acceptance-author/v1`)*); this file is only the procedure a run follows
(#3834, epic #3830).

## Adopted or not (#3834)

**A repo has adopted quality when `tests/acceptance/SEALED.json` exists on its
default branch**, read after §1's fetch with
`git cat-file -e origin/<default>:tests/acceptance/SEALED.json`. Nothing else
means adopted, and the checkout's own manifest never decides it: an exit 4 of
`acceptance-seal.zsh` describes the checkout, never adoption.

**In a repo that has not adopted quality, the run is exactly today's flow.**
Nothing in this file applies: no plugin lookup, no bundle, no seal check, no
counts file, and the story record carries no `quality` object.

In an adopted repo, every run takes this file, with or without new tests. Its
files live in `<durable>`, the run's durable folder, the `base` path
`clean-stop.zsh dir --repo-dir <worktree> --issue <N>` prints (create it when
absent), so a checkpointed or resumed run finds them:

| File | What it holds |
| --- | --- |
| `<durable>/seal-ledger.jsonl` | the seal ledger `acceptance-seal.zsh seal` appends to |
| `<durable>/quality-counts.json` | the run's quality counts, for the story record |
| `<durable>/bundle-input/` | the issue and test-case documents the run fetched |
| `<durable>/bundle/` | the requirements bundle, rebuilt on every build |
| `<durable>/author-verdict.json` | the verdict that was sealed, taken out of the bundle's `out/` |
| `<durable>/disputes/` | each dispute the run wrote, and the verdict that answered it (#3835) |

**A run that is not a resume starts these files fresh.** A step of a
human-started chain is a resume whenever its handoff `resume` is not `null`,
whatever flags it was invoked with; any other run is a resume only with
`--resume`. At its first adoption check, and at no later one, a run that is
not a resume removes `<durable>/seal-ledger.jsonl`, `quality-counts.json`,
`bundle-input/`, `bundle/`, `author-verdict.json` and `disputes/`, whatever an earlier run
on this issue left there, and writes the counts file, every count 0:
`{"unclear":0,"disputes":{"wrong":0,"defect":0},"corrected":0,"stands":0,"seal_refusals":0}`.
**Only a resumed run keeps the files it finds**, so its record counts the
stopped run's verdicts and seals together with its own.

`<base>` below is the commit the branch started from: the merge base of `HEAD`
and `origin/<default>`, computed again after a rebase.

## The quality plugin (#3834)

In an adopted repo, once the counts file is written and before any other step
of this file, find the installed plugin:

```bash
Q="$("<skill-base-dir>/scripts/quality-plugin.zsh" path --repo-dir <worktree>)"
```

**Exit 3 stops the run with reason `quality-plugin-missing`**: post nothing,
record the run `failed`, and a step of a human-started chain writes verdict
`stopped`, cause `tooling`, reason `quality-plugin-missing`. Exit 1 is the
same tooling stop with its stderr line as the reason; exit 2 is your own
malformed call: fix it and re-run once.

**There is no fallback: in an adopted repo the session never writes an
acceptance test.** A missing plugin, a missing agent type or a tool that
cannot run stops the run; it never hands the tests to the session, to another
agent type or to a general-purpose agent given the agent's file as its brief,
because the agent's own tool list is what keeps it blind.

## Before the first implementation edit (#3834)

When §2's `plan-acceptance-tests.zsh` exits 0 in an adopted repo, these steps
run in order, after §2's size pre-flight has passed and before the first
implementation edit. The pre-flight's inventory lists
`tests/acceptance/SEALED.json` and one file per plan entry in its `dir`, so a
size stop ends the run before anything is sealed. With the planner's exit 1
none of them runs: the story only has to pass the run check before its PR.

1. **Check the seal.** `"$Q/scripts/acceptance-seal.zsh" check --repo
   <worktree>` must exit 0 before a bundle is built. Any other exit stops the
   run, recorded `failed`; a step writes `stopped`, cause `failed`, with the
   stderr line as the reason (cause `tooling` on exit 2 twice or exit 3).
2. **Build the bundle outside the worktree.** Fetch the story to
   `<durable>/bundle-input/issue.json` with `gh issue view <N> --json
   number,title,body`, and each plan entry's `issue` the same way to
   `<durable>/bundle-input/test-cases/<issue>.json`. Remove any earlier
   `<durable>/bundle`, which is rebuilt on every build, then run:

   ```bash
   "$Q/scripts/build-bundle.zsh" --repo <worktree> --base <base> \
     --issue-file <durable>/bundle-input/issue.json \
     --test-case-dir <durable>/bundle-input/test-cases \
     --out <durable>/bundle --development "<skill-base-dir>/../.."
   ```

   Add `--definition <path>` when the story's parent issue has a Feature
   definition at `docs/product/features/<parent>/definition.md`. Exit 0 goes
   on. Exit 5 (an input outside the allow-list) stops the run as a broken seal
   does in step 1; exit 3, or exit 2 twice, is the tooling stop.
3. **Dispatch the author.** Dispatch `quality:acceptance-author` with the
   Agent tool, in the foreground, and a brief of one line: the absolute path
   of `<durable>/bundle`. Nothing else goes into the brief: no plan, no file
   of the worktree, no note of your own. **A session whose Agent tool does not
   know `quality:acceptance-author` stops as a missing plugin does**, with
   reason `quality-plugin-missing`.
4. **Validate the verdict.** `"$Q/scripts/validate-author-verdict.zsh"
   <durable>/bundle` must exit 0. **An invalid verdict re-dispatches once**:
   rebuild the bundle as step 2 does and dispatch again, with the bundle path
   on the brief's first line and the validator's stderr lines after it. A
   second invalid verdict stops the run with cause `tooling`, its first stderr
   line the reason. Exit 2 twice or exit 3 is the same tooling stop.
5. **`unclear` ends the run as a §0b `NEEDS_REFINEMENT` ends.** Post the
   verdict's `questions` as one issue comment, with the one-line why
   `quality:acceptance-author could not write the acceptance tests without
   guessing`, apply `needs-refinement` and sync the board, exactly as §0b's
   block does. Add 1 to `unclear` in the counts file, record the run
   `gate-parked` with `gate_verdict: READY` (the story record builder accepts
   that pair only with an `unclear` count of at least 1), and a step writes
   verdict `needs-refinement` with `reason: "gate"`, so the root chains the
   refinement as it does after §0b. **No test exists and no implementation
   edit was made**: nothing was sealed, and the worktree is as §1 left it.
   **The run leaves no branch behind, as a §0b park leaves none**: when the
   branch holds no commit of its own, which is every run but a resumed one,
   run `git switch --detach origin/<default>` and `git branch -D
   <type>/<N>-<slug>`, so the step the refinement's `ready` starts at §1 can
   cut the branch again. A resumed run's branch holds its checkpoints and
   stays.
6. **`written` → the dry run, then the seal.** For each distinct `tooling` of
   `bundle.json`'s `plan`, run `"$Q/scripts/dry-run-tests.zsh" --repo
   <worktree> --from <durable>/bundle/out --tooling <tooling>`.
   - **Exit 1: the error lines go back to the author directly, with no
     dispute file.** A test that fails the dry run was never sealed, so it is
     no subject of a dispute (ARCHITECTURE.md, *The dry run*). Re-dispatch
     `quality:acceptance-author` with the bundle path on the brief's first
     line and the dry run's JSON lines after it, leaving the bundle as it is:
     the author rewrites the failing tests at their paths under `out/` and
     writes its verdict again. Validate it as step 4 does (an invalid verdict
     here is the tooling stop) and dry-run again. **The errors go back at most
     twice; a third failing dry run stops the run with cause `tooling`**, its
     first error line the reason.
   - **Exit 3** (no runner for this tooling in the repo), or exit 2 twice, is
     the tooling stop with the stderr line as the reason.
   - **Exit 0 for every tooling**: move `out/verdict.json` to
     `<durable>/author-verdict.json`, then seal:

     ```bash
     "$Q/scripts/acceptance-seal.zsh" seal --repo <worktree> --story <N> \
       --from <durable>/bundle/out --ledger <durable>/seal-ledger.jsonl \
       --verdict written [--remove <path>]…
     ```

     one `--remove` per entry of the verdict's `removed`, written relative to
     `tests/acceptance/`. **A story that removes behaviour removes its old
     test here**: the manifest entry goes, `seal` appends its `removed` ledger
     line, and the run check before the PR accepts it. Exit 0 goes on: stage
     `tests/acceptance/` with `git add`. Any other exit is the tooling stop.
7. **Implementation starts.** **The session may read and run sealed tests and
   never edits them**: no file under `tests/acceptance/`, the manifest
   included, is written by the session or any script but `seal`. A sealed
   test the session believes wrong or broken is disputed, as *Disputes*
   below says; one it cannot pass and does not dispute is a red gate the run
   could not fix, as §3 says. The review loop's fix pass is bound the same
   way, and the run check before the PR refuses a sealed test anyone else
   edited.

## Disputes (#3835)

In an adopted repo, only quality edits a sealed acceptance test: a file the
checkout's `tests/acceptance/SEALED.json` lists. **A sealed path is never
edited**, by the session or by the review loop's fix pass on either trigger,
and neither is the manifest. A reviewer finding on a sealed path reaches the
round's changelist under `sealed_findings[]`, never as a blocker: the loop
passes the checkout's manifest to `consolidate-findings.zsh` as
`--sealed-manifest`. A finding on a file under `tests/acceptance/` that the
manifest does not list is fixed as any other. **No step of this section asks
the human a question**: each ending below is a stop, a red gate or a
readiness failure.

**Writing a dispute.** For each `sealed_findings[]` item of a round's
changelist, and whenever it believes a sealed test wrong or broken, the fix
pass writes one `acceptance-dispute/v1` document (ARCHITECTURE.md,
*Acceptance dispute (`acceptance-dispute/v1`)*) to
`<durable>/disputes/<R>-<n>.json`, `<R>` the round (0 before round 1) and
`<n>` the lowest number no `<R>-*.json` in `<durable>/disputes/` already
uses, `<durable>` being the parent of the loop's work-dir.
A round with no blocker has no fix pass, so the session writes its disputes
itself, the same way; so does the session at any other point it believes a
sealed test wrong or broken. **A dispute must pass `validate-dispute.zsh`**:

```bash
"$Q/scripts/validate-dispute.zsh" --repo <worktree> --bundle <durable>/bundle \
  <durable>/disputes/<R>-<n>.json
```

A dispute it refuses is rewritten from the stderr lines and validated once
more; a second refusal deletes it, and the test stands. With no
`<durable>/bundle`, which only a story with planned tests has, no dispute is
written, and the test stands.

**The run dispatches the author with the bundle plus the dispute.** The run
takes the disputes in name order once their writer is done: after a fix
pass's verdict, on either trigger, and before the boundary that follows it;
after the result of a round with no fix pass, and before §4 or that round's
next boundary; and round 0's before round 1's boundary. **A fix pass that
changed nothing and wrote a dispute is not report-and-stop**: its disputes
are dispatched first. When one is answered `corrected`, the run takes the
boundary again from its first step; when none is, the pass is read as any
fix that changed nothing is, and on `gate-red` that is a red gate the run
could not fix. For each
dispute, the run rebuilds the bundle as step 2 of *Before the first
implementation edit* does, adding `--dispute
<durable>/disputes/<R>-<n>.json`, dispatches `quality:acceptance-author` as
step 3 does, validates its verdict as step 4 does, adds 1 to the dispute's
`kind` under `disputes` in the counts file, and moves `out/verdict.json` to
`<durable>/disputes/<R>-<n>.verdict.json`. The answer decides the rest:

- **`corrected`** → the dry run as step 6 does, with its two re-dispatches;
  after a re-dispatch, move the rewritten `out/verdict.json` over
  `<durable>/disputes/<R>-<n>.verdict.json`, never to
  `<durable>/author-verdict.json`. Then `seal` as step 6 does with `--verdict
  corrected`, `--from <durable>/bundle/out` and one `--remove` per entry of
  that last verdict's `removed`, and stage `tests/acceptance/`. Add 1 to
  `corrected`. The next round reviews the re-sealed tree, and the re-seal
  moved the tree: the next boundary mints a new `T`, starts the full gate
  and holds no attestation, the zero-blocker closing-sweep promotion
  included. When the round's loop exit was `CONVERGED`, the run runs §3's
  gate once more on it before §4, and a red there ends the run as a red gate
  it could not fix.
- **`stands`** → **final for the run**: add 1 to `stands`, and no later
  dispute on that test is dispatched. The implementation conforms to the
  test, and a test that still fails ends the run as a red gate it could not
  fix ends today (§3).
- **`unclear`** → **the run ends as a readiness failure**, as step 5 says,
  except that the branch and its commits stay.

**A `defect` dispute is repaired at most twice per test.** Once two `defect`
disputes on a test have been answered `corrected` in this run, a third is not
dispatched: the run stops with cause `tooling`, its reason naming the test.

## Before the PR — the run check (#3834)

Every run in an adopted repo, with or without new tests, runs the run check at
§6, beside fail-first's check: after open-pr's Step 1b and before its Step 2,
so the tree checked is the one the PR carries:

```bash
"$Q/scripts/acceptance-seal.zsh" check --repo <worktree> --base <base> \
  --ledger <durable>/seal-ledger.jsonl
```

**It must exit 0 before a PR is opened.** Exit 1, or exit 4 (the checkout
deleted the manifest), **opens no PR**: add 1 to `seal_refusals` in the counts
file, record the run `failed`, and a step writes `stopped`, cause `failed`,
with the check's first stderr line as the reason. Exit 3, or exit 2 twice, is
the tooling stop.

On exit 0, `"$Q/scripts/acceptance-seal.zsh" evidence --ledger
<durable>/seal-ledger.jsonl` prints the **Quality evidence** section, or
nothing when the run sealed nothing. **The PR body carries it once**, as
open-pr's *Quality evidence (#3834)* paragraph places it.

## Resuming in an adopted repo (#3834)

A resumed run, from a checkpoint, a kept clean stop or a review round's
result, finds its ledger, its counts and its bundle in `<durable>`. After §1b
it runs the adoption check and the plugin lookup above. **When the story's acceptance-test plan exits 0 and
the ledger holds no line whose `story` is this issue, the run re-enters
*Before the first implementation edit* at step 1, never at implementation**,
before the round it would resume: a run never resumes into implementation with
planned tests unsealed. An `unclear` there ends the resumed run as step 5
says.

## The record (#3834)

In an adopted repo, the run's `emit` (`reference/telemetry.md`, step 4) adds
`--quality-counts <durable>/quality-counts.json --seal-ledger
<durable>/seal-ledger.jsonl`, and the record carries the `quality` object
(ARCHITECTURE.md, *Resolve-issue telemetry (#1226)*). **A run that ended
before it wrote its counts file passes neither flag**, and its record has no
`quality` object: a §0a or §0b park ends before the adoption check. In a repo
that has not adopted quality it passes neither, and the record has no
`quality` object.
`disputes`, `corrected` and `stands` count the dispute flow (*Disputes*); a dry
run's re-dispatch counts nothing.
