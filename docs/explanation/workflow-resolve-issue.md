# How resolve-issue works

`/development:resolve-issue` takes a GitHub issue — or an epic of issues — and drives it to a merge-ready PR authored
by the Maintenance App. It never pushes to the default branch, and it never opens a PR it has not reviewed and tested
locally first. It works the same way on every repo type the family supports: what differs per type (the test gate, the
version bump, the review panel) comes from a *resolve-profile* the skill loads for that type.

The colour key for the diagrams is on [How the plugins work](how-the-plugins-work.md).

![resolve-issue's gates: a pipeline-started run stops, a human-started run clears blockers and refines first](diagrams/resolve-issue.svg)

## The gates before any code {#resolve-the-gates-before-any-code}

Nothing is branched or built until the story has passed three checks.

1. **Step 0 — classify.** The issue is an *epic* when it has native sub-issues, carries the `epic` label, or its body
   declares child issues as a task list; epics take the [epic path](#resolve-epics). A closed issue stops the run
   here, unless a run you started kept its queue (#2942).
2. **Step 0a — dependency precheck.** A script reads the issue's native *blocked by* links. If a blocker is still
   open, or the links form a cycle, a maintenance-pipeline run stops: it labels the issue `blocked` and comments why,
   and never starts the blocking issue on its own. A run you start clears the open blockers first, without asking, in
   either mode (#2941). It resolves them deepest-first, one PR each, merged before the next one branches, then
   re-checks the links and builds the issue. An open blocker in another repository is watched for up to half an hour
   first, and the run carries on if it closes (#3078). A cycle, a foreign blocker still open after that wait, or a
   blocker that cannot finish stops the run: the issue gets one `blockers first stopped:` comment and the `blocked`
   label. When that foreign blocker is a sibling under the same epic, the run also reads the epic's children in every
   repository and names the sibling to run first, and its repository (#3082).
3. **Step 0b — readiness gate.** The `story-readiness` agent judges whether the story is specified well enough to
   build: testable acceptance criteria, bounded scope, declared dependencies, and — for a story that touches an
   interface — a use case and test cases. On NEEDS_REFINEMENT the run labels the issue `needs-refinement`, posts the
   gate's questions as a comment and stops without branching; [refine-issue](workflow-refine-issue.md) is the way back.
   That stop is a pipeline run's. In a run you started, the skill refines the story in the same run instead: it
   dispatches a chained refinement, asks you only the questions the refinement cannot answer itself, and then builds
   the story, or the children it was split into. A refinement that stops ends the run with one
   `chained refinement stopped:` comment, and the issue keeps its label.
   On READY the gate's risk classification is carried forward to the PR and the Approver. The gate's verdict is
   stamped on the issue as a comment, and it is reused while the gate's inputs are unchanged: the title, the body,
   the issue's own *blocked by* links, its labels, and the gate's own instructions. A re-run over an unchanged story
   spends no gate agent. Deleting the stamp comment forces a fresh gate.

## From branch to merge {#resolve-from-branch-to-merge}

![resolve-issue from branch to merge: the review loop, the bot-authored PR and its Decisions taken, and the follow-up chain](diagrams/resolve-issue-ship.svg)

1. **Step 1 — branch.** A branch named `<type>/<issue>-<slug>` is created off a freshly fetched `main`.
2. **Step 1b — load the profile.** The skill detects the repo type and loads `development-<type>:resolve-profile`. The
   profile says which test gate is blessed, what a version bump means here, which review panel applies, and how a fix
   pass and the docs are handled. A type without a profile falls back to generic rules.
3. **Step 2 — implement.** The change is written from the issue's `story-spec/v1` block, or from its prose when there
   is none. Acceptance tests for the story's test cases ship in the same PR, and so do the user docs the change needs.
   In a repo that has adopted [the quality part](quality-part.md), the run does not write those tests itself: before
   its first edit, `quality:acceptance-author` writes them from the requirements alone, the run seals them, and it
   checks the seal before it opens the PR. An `unclear` answer sends the story back to refinement. A size pre-flight
   runs before the first edit: a change that would touch too many files, or straddle plugins, stops and parks the
   story with the `needs-split` label without asking. In a run you started, a chained refinement then files the split
   and the run builds the children. A pipeline run stops there. No run offers to build it as one change any more.
4. **Step 3 — test gate.** The profile's gate runs: the whole test suite plus the repo's own checks (pre-commit, the C4
   currency check, a strict docs build where it applies). A red gate that cannot be fixed abandons the run.
5. **Step 3.5 — the local review loop.** A panel of reviewers examines the change, a fix pass addresses what they
   find, and the loop repeats until it converges — described in [The review loop](#resolve-the-review-loop) below.
6. **Step 4 — version bump.** Whatever the profile defines: for a Claude-plugin repo, the changed plugin's
   `plugin.json` and its marketplace entry.
7. **Step 5 — commit.** A Conventional Commit that closes the issue, with pre-commit hooks run and never skipped.
8. **Step 6 — open the PR as the bot.** The branch is rebased onto `main`, a Maintenance App token is minted, and the
   bot pushes the branch, opens the PR with a review dossier in its body, and arms squash auto-merge. The PR body's
   `## Decisions taken` section records each decision the run took without asking (#2899). A maintenance-pipeline run
   that parked follow-ups records there that it refines them without asking, then refines them as the run ends and
   prints a `Decision taken (not asked)` line (#2903).
9. **Approval and merge.** On an app repository the Approver bot reviews and approves; on a Claude-plugin repository a
   human does, unless the plugin Approver has been opted in for the session. The PR merges once it is approved and CI
   is green. A run you started then keeps going through every follow-up the build files, each refined, built and
   merged in turn, until its queue is empty (#2942); the first failure stops it with one `chain stopped:` comment, and
   a re-run resumes the queue.
10. **Step 7 — telemetry.** Every ending after step 0a — a PR, a stop, an escalation — writes exactly one record.

## The review loop {#resolve-the-review-loop}

Before any PR exists, the change goes through up to five review rounds on your machine. Each round reviews an exact,
named snapshot of the working tree, so its findings can never be about code that has since changed. The full story —
budgets, promotion, what you see while it runs — is in [The local review loop](review-loop.md).

Each round is one background workflow, the checked-in `review-round.js` (#3449). The run prepares the round, launches
the workflow and waits for its result. It never dispatches the round's subagents itself.

1. **Mint the tree identity.** Before the launch, the run records exactly which tree this round reviews.
2. **Start the full test gate,** in the background, against that tree. Then it launches the round's workflow.
3. **Run the panel,** while the gate runs. Inside the workflow, `round-panel` plans one reviewer for each dimension of
   the repo type's review (bugs, security, tests and so on). The workflow starts those reviewers, and `round-panel`
   collects their findings.
4. **Wait for the gate.** The workflow waits for the gate the run started. A red gate ends the round: the run has it
   fixed, that round's findings are thrown away, because they were about a tree that failed its tests, and the round
   starts again.
5. **Decide tool claims.** `round-decide` runs the commands reviewers attached to claims about what a tool would
   report, and keeps only the claims that hold.
6. **Weigh risk (optional).** When a risk threshold is set, `round-risk` weighs probability against impact and demotes
   a low-risk WARNING to a suggestion. A CRITICAL is never demoted.
7. **Consolidate.** A script merges duplicates and counts **blockers**: CRITICAL and WARNING findings. Suggestions are
   logged and waived.
8. **Fix.** With blockers left, `round-fix` applies a fix pass, bounded by the rule
   [The local review loop](review-loop.md) states for what a fix may change. The next round is a *delta*: it reviews
   only what the fix changed, and re-checks the previous round's blockers.

The workflow then returns its result and ends. **Between rounds, the run you are attending asks you** each open
decision the round raised that is yours to make, then prepares and launches the next round. In a run you started, the
issue's own step prepares each round and hands it to that attending session, which launches it: a step cannot launch
a workflow itself (#3493). A round step that fails relaunches its round once, from the last step that finished; a
second failure for the same cause stops the run.

### How the loop ends {#resolve-how-the-loop-ends}

- **CONVERGED** — zero blockers on a *full* sweep of the change. A delta round can never converge on its own: when a
  delta finds nothing, the loop promotes one closing full sweep to confirm it. **This is the only ending that opens a
  PR.**
- **Out of budget, or not converging** — attended or not, the run first grants itself three more rounds, asking
  nobody: when its blockers are falling (#2576), or when a guidance rung in force has not bought its one grant yet
  (#3541). No grant it takes itself crosses the critical line, twice the original budget. Only when it can grant
  itself nothing does it hand over: with you present, the skill asks whether to give guidance and retry, grant more
  rounds, or stop, and at the critical line it recommends stopping. Unattended, it stops cleanly (#2579): no PR, and
  its state is kept for a later run. When you stop, or an unattended run cannot extend, it **escalates**: the branch
  is pushed, no PR is opened, and the issue gets a `needs-human-decision` comment describing what is unresolved.

## Epics {#resolve-epics}

1. **E1 — enumerate the children** from the epic's native sub-issues. An epic that only lists its children in a task
   list is vetted before it is converted; the skill never closes an epic without proof its work merged.
2. **E1b — readiness pre-flight.** `story-readiness` judges every open child, in parallel. If any child is not ready,
   nothing is built: the unready children are labelled and the epic gets a halt summary. As in step 0b, a child whose
   inputs are unchanged keeps its stamped verdict, so a re-run over an unchanged epic spends no gate agent. Whether
   the children's *blocked by* links form a cycle is checked afresh on every run, never taken from a stamp.
3. **E2 — order and overlap.** Children are ordered by their dependencies, by the files they would touch, and by PRs
   already in flight. Children that bump the same plugin's version always collide on that line, so they serialise.
   An epic with children in other repositories also gets a cross-repo plan: the full order across its repositories,
   and the next session to start in each other one. The run resolves only its own repository's children (#3082).
4. **E3 — resolve.** Children that are provably disjoint run in parallel, each in its own worktree. Everything else
   runs sequentially: each child goes through the single-issue flow, its PR merges, and the next child branches off
   that merge. A child that escalates is parked along with the children that depend on it; independent children keep
   going.
5. **E4 — holistic test.** Once the children have merged, the profile's gate runs over the merged result. A
   regression is filed and the epic stays open.
6. **E5 — close the epic,** with a checklist of its children and the E4 result. A child still open — one that stopped
   cleanly, say — keeps it open for the next run.

## Who does what {#resolve-who-does-what}

| Actor | Does |
| --- | --- |
| You | Start the run; answer questions about a blocker the run cannot classify, a round's open decisions between rounds, and extension questions; approve PRs on a Claude-plugin repo |
| `resolve-issue` (conductor) | Branches, implements, starts each round's gate, launches each round's workflow and reads its result, commits, mints the writer token |
| `story-readiness` | Gates every story, and every child of an epic, before any code |
| `quality:acceptance-author` | In a repo that has adopted quality, writes the story's acceptance tests from the requirements alone, before any code |
| `review-round.js` | Runs one review round as a background workflow: dispatches the round's subagents in order and returns the round's result |
| `round-panel` and its reviewers | Review each round's tree, one reviewer per dimension |
| `round-decide`, `round-risk` | Settle tool claims; optionally weigh risk |
| `round-fix` | Apply each fix pass; never commits, pushes or runs the gate |
| Maintenance App | Pushes the branch, authors the PR, arms auto-merge |
| Approver App, or a human | Approves the PR |
