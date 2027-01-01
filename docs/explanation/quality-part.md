# The quality part

`quality` is the third part of the family, beside `product` and `development`. Its first capability is the **blind
test author**: in a repo that has adopted quality, a story's acceptance tests are written by the agent
`quality:acceptance-author` from the requirements alone, then sealed, so the session that writes the code cannot
change the tests that check it. This page explains why generation and checking are kept apart, what quality may read,
and what the seal does and does not guarantee. The commands and exit codes are on the
[acceptance seal reference](../reference/acceptance-seal.md); how a repo takes it up is
[Adopt quality](../how-to/adopt-quality.md).

## Why generation and checking are separated

Before quality, the session that implemented a story also wrote its acceptance tests, in the same context and the
same PR. Tests written by the author of the code, with that code in view, tend to describe what the code does rather
than what the story asked for. A fix pass could also edit an acceptance test until it passed, so the generator
decided what counted as passed.

The quality part breaks that circle. Code and tests both come from the specification, each without sight of the
other, so they check each other: a test that fails says the code and the requirement disagree, not that the code and
its own description of itself disagree. The checking side has to be independent of the generating side, and the
generating side must not control what decides a pass.

```text
                 the story's requirements
         (story, test cases, contracts, personas, ...)
                  |                      |
                  v                      v
      quality:acceptance-author    the implementing session
        writes the tests             writes the code
                  |                      |
                  v                      |
      acceptance-seal.zsh seal           |
        tests/acceptance/ + SEALED.json  |
                  |                      |
                  +----------+-----------+
                             v
               the gate runs the sealed tests
                 against the new code
```

There is no fallback. Where the blind author applies and cannot write the tests, the run stops; the implementing
session never writes acceptance tests in an adopted repo. That is the family's single blessed path
([opinionated](philosophy.md#pillar-1)): a second, silent route back to the circular one would undo the separation.

## What quality may read, and why

**Quality reads documents that describe behaviour from outside, and never implementation code.** Its agent works
only from a **requirements bundle**, a directory `quality/scripts/build-bundle.zsh` builds outside the repository.
The bundle holds:

- the story's prose and its `story-spec/v1` block, and the body of each linked test-case issue;
- the Feature definition the story belongs to, where there is one;
- the persona registry;
- the repo's published contracts, its OpenAPI and proto files, as they are at the branch base;
- the UI styleguide and the API styleguide, where the repo links them;
- the existing `tests/acceptance/` tree, which is quality's own earlier work and shows the harness and conventions.

It never holds a source file, a diff, a commit log, or anything the implementing session wrote about its plan. Each of
those would show the agent the code it is meant to check without seeing.

Contracts come from the branch base because a contract is a specification: a story that changes one states the change
in its requirements, and the agent tests against the stated change. The agent never invents an interface: a command,
a path, a status code or a visible label has to come from the bundle. When the bundle does not pin the interface or
the expected result down well enough to write a test without guessing, the agent answers `unclear` with its
questions, and the story goes back to refinement as it would from the readiness gate
([unclear requirements are refined with AI guidance](philosophy.md#pillar-4)).

## What the seal does

Once written and dry-run, the tests are copied into `tests/acceptance/` and sealed: the manifest
`tests/acceptance/SEALED.json`, committed beside them, records each file's SHA-256 and the story that produced it.
The implementing session may read and run sealed tests, and never edits them. A sealed test it believes wrong goes
back to quality as a **dispute** about the requirement; quality answers `corrected` and the test is sealed again, or
`stands` and the code has to conform.

Three checks read the manifest:

1. **In the run**, before the PR opens: every sealed file matches its hash, and every manifest change since the
   branch base was made by a quality verdict the run recorded in its ledger.
2. **In CI**, the `acceptance-seal` check: every file under `tests/acceptance/` matches the manifest. It knows
   nothing of ledgers, so it cannot block a PR for lack of one.
3. **At approval**: a PR that changes or removes an entry that existed on its base, without the run's quality
   evidence in its body, is never approved by the AI Approver and goes to a human.

## What the seal does not guarantee

**The seal is a convention plus three checks, not a sandbox.** Nothing stops a process on the machine from reading a
source file or writing a test; the bundle and a shell-less agent keep quality blind by construction, and the three
checks catch a sealed file that changed without a quality verdict. The design claims no more than that.

**The start hook and the acceptance CI job are outside the seal.** How the system under test is started, and the CI
job that runs `tests/acceptance/`, live outside that tree and stay with development. A generator could still weaken
the check there. This step accepts that limit; a change to a workflow already draws the Approver's attention, and
sealing both is left for later.

A human is not the generator. A human may edit a sealed test and reseal it by hand, and that PR then needs a human's
approval. Automated PRs, from maintenance, Renovate or a CI fixer, never edit a sealed file and never reseal.

## What comes next

The blind test author is the first of four steps. The other three are **planned, not built**; each will get its own
design:

1. **A complete staging system**, stood up from the target architecture on every merge to `main`, owned by the
   development side.
2. **Black-box verification on staging** by quality: acceptance criteria, the rendered UI against the UI styleguide,
   the public API against the API styleguide, and measurable non-functional targets, with bugs filed as
   `bug-spec/v1` issues whose failing test quality writes blind.
3. **A `security` part** that penetration-tests the staging system.
