# The quality part, step 1: a blind test author

Date: 2026-12-22. Status: design, awaiting approval.

## Intent and why

Today the session that implements a story also writes the story's acceptance
tests, in the same context and the same PR. Tests written by the author of the
code, with the code in view, tend to confirm the code instead of the
requirement. A fix pass may also edit an acceptance test until it passes, so
the generator decides what counts as passed.

The maintainer wants code and tests to come from the specification
independently, so that they check each other. The trigger was an article on
testing trends (iX Developer 2026, "Generieren und Prüfen werden wieder strikt
getrennt"): the checking instance must be independent of the generating one,
and the generator must not control the chain that decides what passes.

This design adds a third part to the family beside `product` and
`development`: **`quality`**. Its rule is that it reads requirements and never
implementation code. This document designs its first capability, the **blind
test author**. Three further steps are agreed and listed under *Roadmap*; each
gets its own design.

## Goals

- Acceptance tests for a story are written by a `quality` agent that sees the
  requirements and nothing of the implementation.
- Once written, those tests are **sealed**: the implementing session may read
  and run them and may not change them.
- A sealed test the implementing session believes wrong goes back to quality
  as a dispute about the requirement. It is never edited in place.
- Every run of `resolve-issue`, with or without new tests, leaves all sealed
  tests unchanged and green. This covers refactorings.
- Tests and feature still land in one PR.

## Non-goals

- No test on a deployed system. That is roadmap step 3.
- No change to bug fixes (decided by the maintainer). Today's bug reports are
  drafted by `bug-analyst`, which reads code, and their falsifying test is
  often a unit test against internals. They stay entirely with development,
  and `fail-first` is untouched. Quality writes the failing test only for bugs
  it finds itself from outside, which arrives with roadmap step 3.
- No change for stories with no outside behaviour (refactorings, chores, docs,
  and performance work without a stated measurable target). They get no new
  tests; they only have to respect the seal.
- No change to unit tests. They stay with the implementing session and the
  review panel.
- No sealing of acceptance tests that exist before a repo adopts this. They
  stay editable until quality rewrites them in a later story.
- No change to this plugin repo's own bats suite. Its stories touch no runtime
  surface.

## Anti-goals

- A fallback in which the implementing session writes acceptance tests after
  all. If quality cannot write them, the run stops; it never falls back to the
  circular path silently or otherwise.
- A quality agent that receives a diff, a source path or an implementation
  summary "for context".
- A seal that the implementing session can renew itself.
- A new place where the run asks the human a "how" question. Unclear
  requirements go to refinement, which already exists.

## Constraints

- `resolve-issue` implements in the session (§2); the quality agent is a
  subagent with a fresh context, dispatched by that session or by its root.
- The family prefers one blessed path over options.
- New shell scripts are zsh, macOS only.
- The plugin repo is public.
- A pillar that justifies a decision is linked to
  `docs/explanation/philosophy.md`, never restated.
- Existing prior art to build on: `plan-acceptance-tests.zsh` already decides
  which stories carry linked test cases and where each test goes
  (`tests/acceptance/<surface>/`); `fail-first.zsh` already hashes a bug's
  falsifying test and refuses a PR whose test changed after it last failed on
  the base.

## Approaches

1. **Inside the story's run, sealed (chosen).** Before implementing,
   `resolve-issue` dispatches the quality agent with only the requirements.
   The agent writes the tests, a script seals them, and the gate, CI and the
   Approver refuse a broken seal. One PR, as today.
2. **A separate test PR first.** Strongest separation, since quality's PR
   merges before implementation starts. Rejected: failing or skipped tests sit
   on `main`, every story needs two PRs, and tests and feature no longer land
   together.
3. **At refinement.** Tests are written when the test cases are defined.
   Rejected: refinement becomes much heavier and the tests age before anyone
   builds against them.

The maintainer chose 1: it breaks the circle with the least change to the
delivery flow, and the seal is a deterministic check.

## Design

### The `quality` plugin

A new plugin `quality`, listed in the marketplace like `product`. In this step
it ships one agent, its scripts, and the docs. The plugin's one rule, stated in
its agent and its docs: **inputs are documents that describe behaviour from
outside; implementation code is never an input.**

### When the blind author runs

In `resolve-issue` §2, where `plan-acceptance-tests.zsh` exits 0 (the story has
linked test cases) and the repo has adopted quality (below), the run dispatches
the quality agent *before the first implementation edit*. The planner's exit 1
keeps today's story-only path, with no dispatch.

A later story that deliberately changes or removes behaviour an earlier sealed
test pins is handled the same way: its requirements state the change, the
existing tests are in the bundle, and the quality agent rewrites or deletes
them as part of its `written` verdict.

### What the agent sees: the requirements bundle

A script builds a **bundle** directory outside the repository and the agent
works only from it. The bundle holds:

- the story's `story-spec/v1` block and prose, and each linked test-case
  issue's body;
- the Feature definition the story belongs to, where there is one;
- the personas the story references;
- the repo's published contracts (OpenAPI, proto) as they are on the branch
  base, since a contract is a specification;
- the UI styleguide and the API styleguide, where the repo links them;
- the existing `tests/acceptance/` tree, which is quality's own earlier work
  and shows the harness and conventions.

The bundle never holds source files, a diff, a commit log or anything the
implementing session wrote about its plan. The agent has no shell and is told
the bundle is its whole world. This is a strong convention, not a sandbox; the
design does not claim more.

### What the agent returns

One verdict per dispatch:

- **`written`** — one test per planned test case, in the planned directory,
  each traceable to its test-case id and acceptance criterion. Test data comes
  from the use case and personas, as today's rule says.
- **`unclear`** — the requirements do not pin down the outside interface or
  the expected result well enough to write a test without guessing. The
  verdict carries the questions. The run ends as a readiness failure does
  today: questions posted, `needs-refinement`, and in a human-started run the
  chained refinement step. No test is guessed.

The agent never invents an interface. A command name, path, status code or
visible label has to come from the bundle.

### The seal

**What is sealed.** Everything under `tests/acceptance/`: the per-case tests
and the shared helpers and fixtures. Quality owns that tree and may write
helpers in it. How the system under test is started, and the CI job that runs
the tree, stay with development and live outside it. A generator could still
weaken the check there; that limit is accepted in this step, and workflow
changes already draw the Approver's attention.

**Checked before sealing.** The agent has no shell, so the seal script first
formats the new tests and runs the surface's runner in its collect-only or
dry-run mode. No implementation exists yet, so nothing can leak. Errors go
back to the agent, at most twice; a third failure stops the run as a tooling
failure.

After a `written` verdict that passes this check, the script copies the tests
from the bundle into the worktree and **seals** them: a manifest committed with
the tests records each sealed file's hash and the story that produced it. Three
checks read it:

1. **In the run**, before the PR is opened: every sealed file matches its
   hash, and no manifest entry that existed on the branch base changed unless
   a quality dispute (below) changed it.
2. **In CI**, as a required check in repos that have adopted quality: every
   file under `tests/acceptance/` matches the manifest. This is an integrity
   check only; it knows nothing of ledgers, so it cannot deadlock a PR.
3. **At approval**: a PR that changes a manifest entry existing on its base,
   without the run's quality evidence in the PR body, is never approved by the
   AI Approver and goes to a human. One shared script in `quality` decides
   this, and each language Approver calls it among its local checks.

Only the seal script writes the manifest, and a run calls it only directly
after a quality agent's verdict. The run keeps a ledger of those calls in its
durable folder; check 1 requires every manifest change to have a ledger entry,
and the PR body carries the ledger as the quality evidence check 3 reads.

**Changes outside a story's run.** A human is not the generator: a human may
edit a sealed test and run the seal script by hand, and their PR then needs a
human approval by check 3. Automated PRs (maintenance, Renovate, a CI fixer)
never edit sealed files and never reseal; one that cannot go green without
doing so goes to human review. Formatters and linters exclude
`tests/acceptance/`, since the seal script formats before sealing.

### Disputes

The implementing session may read and run sealed tests. When it believes one
is wrong, it writes a **dispute**: the test's id, the requirement text it
believes the test contradicts, and what the product does at the outside
interface. A dispute contains no code and no implementation reasoning.

The run dispatches the quality agent again with the bundle plus the dispute.
Outcomes:

- **`corrected`** — the test was wrong against the requirement. Quality
  rewrites it and it is sealed again.
- **`stands`** — the test matches the requirement. The implementation has to
  conform. If the run then cannot make it pass, it ends as any red gate it
  could not fix ends today.
- **`unclear`** — the requirement itself is ambiguous. Ends as `unclear`
  above.

A sealed test can also be **broken** rather than wrong: it passed the dry run
but fails to run once the product exists, for a reason in the test itself. The
session files a dispute of kind `defect` that carries only the runner's error
lines located in the test file. Quality repairs and reseals, at most twice per
test; after that the run stops as a tooling failure.

Nothing here asks the human how to proceed.

### Effects on the review loop

- A fix pass never edits a sealed file. A reviewer finding that targets a
  sealed test becomes a dispute.
- The panel's test reviewer no longer judges sealed acceptance tests. It keeps
  unit tests and everything else.
- The gate runs the sealed tests as it runs acceptance tests today.

### The readiness gate

Check 5 already requires use case, test cases of all three kinds and linked
test-case issues for a surface-touching story. It gains one condition: the
test cases name the outside interface concretely (command and flags, path and
status, visible label or role), or point at the contract that does. Quality's
`unclear` verdict is the backstop for what the gate lets through.

### Adoption

A repo **has adopted quality** when it carries the seal manifest.

- Bootstrap seeds the manifest and the CI check in every new repo with a
  runtime surface, so adoption is the default.
- An existing repo adopts through a maintenance finding that files one
  adoption issue: add the manifest (empty, so legacy tests stay unsealed) and
  the CI check.
- Until a repo has adopted, its runs behave as today. This is a transition
  state that ends with the adoption issue, not a second supported path.
- In an adopted repo, a story with linked test cases in a session without the
  `quality` plugin stops with a plain message naming the missing plugin. See
  anti-goals.

### Records

The run's telemetry record gains the counts needed to judge this later: tests
written, `unclear` verdicts, disputes and their outcomes, and seal refusals.

### Docs

An explanation page for the quality part and why generation and checking are
separated; a reference for the seal manifest and the agent's verdicts; the
plugin listed in the plugin and agent references; ARCHITECTURE.md gains the
seal contract and the bundle contract. `resolve-issue`'s §2 changes
accordingly.

## Calls made by the designer

These were not decided by the maintainer and are open to correction:

- The agent's name is `quality:acceptance-author`.
- Blindness is enforced by the bundle and a shell-less agent, not a sandbox.
- No fallback without the plugin in an adopted repo: the run stops.
- Adoption means the repo carries the manifest; bootstrap seeds it, and a
  maintenance finding brings existing repos over.
- Existing acceptance tests are not sealed retroactively.
- The seal covers the whole `tests/acceptance/` tree, helpers included, and
  not the start hook or the CI job.
- New tests are formatted and dry-run before sealing; a test that breaks later
  takes a `defect` dispute, at most two repairs.
- A human may edit and reseal by hand, and such a PR needs a human approval.
  Automated PRs never touch sealed files.
- CI checks integrity only; the Approver check is one shared script.
- `stands` is final within a run; a test that still fails ends the run as a
  red gate.
- The contract files in the bundle are taken from the branch base. A story
  that changes the contract states the change in its requirements, and the
  agent tests against the stated change.
- The seal has three checkpoints (run, CI, Approver).

## Left to the builder

- The manifest's file name and schema, and the ledger's shape.
- The bundle script's layout and how each input is resolved.
- How the story is split into children and their order.
- The exact wording of the new check-5 condition and of the agent.
- Which test bed proves it end to end (the family's usual one is
  ai-doc-organizer).

## Roadmap

Agreed with the maintainer, each to be designed on its own:

1. **Blind test author** — this document.
2. **A complete staging system**, stood up from the target architecture on
   every merge to `main`: every member with its datastores, messaging,
   ingress, identity and observability. The compose and Kubernetes renderers
   (#719, #720) are one piece of it. Owned by the development side.
3. **Black-box verification on staging** by `quality`: acceptance criteria,
   the rendered UI against the UI styleguide, the public API against the API
   styleguide, and measurable non-functional targets. It files bugs as
   `bug-spec/v1` issues for development and writes their failing test itself,
   blind. An open one blocks promotion to production.
4. **A `security` part** that penetration-tests the staging system. Unlike
   quality it reads the target architecture, which names the attack surface.

## Amendments after refinement and build (2027-01-01)

Refining and building epic #3830 changed these decisions. The body above is kept as it was approved. Where it
disagrees with this section, this section and the story it names decide. The shipped behaviour is in
[the seal reference](../../reference/acceptance-seal.md) and [the adoption how-to](../../how-to/adopt-quality.md).

- **An unlisted file breaks the seal.** Every file under `tests/acceptance/` must be listed in the manifest. A new
  repo's first manifest therefore lists the tests bootstrap rendered, sealed as story 0 (#3850, #3929).
- **Existing tests are sealed once, at adoption.** This replaces "existing acceptance tests are not sealed
  retroactively" and the empty manifest in *Adoption*. The adoption issue has a human seal every file under
  `tests/acceptance/` by hand in the adoption pull request (#3837).
- **The CI check is required in both paths.** `acceptance-seal` is a required check in a new repo (#3851). In an
  existing repo it becomes required once the adoption pull request has merged and the check reports intact on the
  default branch. The adopted repo also gets the Approver policy line (#3837, #3852).
- **A change to the seeded check script or workflow goes to a human.** A pull request that changes or removes them
  is never approved by the AI Approver (#3852).
- **A test that fails the dry run is not a dispute.** The dry run only reports. Its error lines go back to the test
  author, who may rewrite the test (#3833, #3834).
- **No harness for a surface means `unclear`.** When neither the bundle nor an existing harness says how a new test
  reaches the product, the author returns `unclear` with that question. The agent file fixes no convention of its
  own (#3833).
