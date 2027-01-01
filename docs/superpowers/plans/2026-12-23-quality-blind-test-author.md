# Quality Blind Test Author Implementation Plan

> **For agentic workers:** this plan is executed through the repo's own pipeline, not through a superpowers execution
> skill. Each task below is one child story of epic #3830 ("Epic: the quality part, step 1 — a blind test author"),
> Tasks 1 to 9 being #3831 to #3839 in order,
> filed as a native sub-issue with the `blockedBy` edges named in each task; refine it with
> `/development:refine-issue` when the readiness gate asks, and build it with `/development:resolve-issue`. Every
> task stays inside one plugin (plus root files), because the size pre-flight stops a story that owns files in two
> plugins. Tasks run in sequence, each off fresh `origin/main`: they collide on `ARCHITECTURE.md`, the marketplace
> manifest and `resolve-issue`'s `SKILL.md`.

**Goal:** In a repo that has adopted quality, a story's acceptance tests are written by a `quality` agent that sees
only requirements, are sealed, and can be changed only by quality or by a human whose PR a human approves.

**Architecture:** A new plugin `quality` owns three things: the seal (`acceptance-seal/v1`, a manifest of hashes
committed beside the tests), the requirements bundle (the only input its agent gets), and the agent
`quality:acceptance-author`. `resolve-issue` dispatches that agent before its first implementation edit, seals what
it returns, and checks the seal before opening the PR. A seeded CI check and the Approver policy check the same
manifest in the target repo.

**Tech Stack:** zsh, bats (`tests/assertions.bash`, stub `gh`), jq, `shasum`, Markdown skills and agents.

**Spec:** `docs/superpowers/specs/2026-12-22-quality-blind-test-author-design.md`

**Prerequisites:** none. The acceptance-test convention (#243, #696) and the story-spec `test_cases[]` (#670, #671)
are merged.

## Global Constraints

- `quality` reads documents that describe behaviour from outside. Implementation code, a diff, a commit log or the
  implementing session's plan is never an input to its agent, in any task.
- No fallback: where the blind author applies and cannot write the tests, the run stops. No task adds a path in
  which the implementing session writes acceptance tests in an adopted repo.
- A repo **has adopted quality** when `tests/acceptance/SEALED.json` exists on its default branch. Nothing else
  means adopted. A repo that has not adopted runs exactly today's flow.
- The seal covers every file under `tests/acceptance/` except `SEALED.json` itself.
- Only `acceptance-seal.zsh seal` writes the manifest.
- Bug fixes and `fail-first` are not touched. `story-spec/v1` is not changed.
- Stories with no linked test cases (`plan-acceptance-tests.zsh` exit 1) get no dispatch; they only have to pass the
  seal check.
- Nothing in this epic asks the human a question. Unclear requirements end `needs-refinement`.
- `development` finds `quality`'s scripts through the installed plugin's path; no script is copied between the two.
  The one copy that exists is the CI check seeded into target repos (Task 6), pinned by a `cmp` test.
- Pillars are linked, never restated (`CLAUDE.md`).
- This repo is public: every product, persona and story in fixtures, examples and docs is invented.
- New scripts are zsh; line length 120; macOS + Homebrew locally, ubuntu in CI.
- Every task bumps the version of each plugin it touches, with the marketplace entry.
- Repo test conventions apply to every new bats file: bump `SWEPT_FILES`, no `[[ ]]` assertions, unset `GIT_*` and
  `GITHUB_ACTIONS` in fixture `setup()`, single-line jq assertions, `git add` new files before the gate,
  MAINTAINING.md figures.

## Review Focus

1. **A sealed file edited with the manifest edited to match by hand.** Hashes agree, so the integrity check passes.
   The run check must refuse it for lack of a ledger entry, and the approval check must send it to a human. → Tasks
   1 and 6.
2. **A file added under `tests/acceptance/` that the manifest does not list**, or a listed file deleted. Both are a
   broken seal, never ignored. → Task 1.
3. **A bundle input that resolves outside the allow-list** — a symlinked contract, a styleguide path pointing into
   `src/`, a test-case issue body that pastes code. The path cases are refused; pasted text in an issue is
   requirement text and passes. → Task 2.
4. **An `unclear` verdict on a resumed or checkpointed run.** The run must not resume into implementation with no
   sealed tests. → Task 4.
5. **A story that removes behaviour.** Quality deletes the old test in its `written` verdict; the manifest entry
   goes with a ledger line, and the run check accepts it. → Tasks 1 and 4.

---

### Task 1: The `quality` plugin and the seal

**Files:**

- Create: `quality/.claude-plugin/plugin.json` (0.1.0), `quality/scripts/acceptance-seal.zsh`,
  `tests/quality-acceptance-seal.bats`, `tests/acceptance-seal-contract.bats`, `tests/quality-plugin-skeleton.bats`
- Modify: `.claude-plugin/marketplace.json`, `ARCHITECTURE.md` — new section *Acceptance seal contract
  (`acceptance-seal/v1`)*, `docs/reference/plugins.md`

**Interfaces:**

- Manifest `tests/acceptance/SEALED.json`: `{ "schema": "acceptance-seal/v1", "files": { "<path relative to
  tests/acceptance>": { "sha256": "<hex>", "story": <issue> } } }`, keys sorted. An adopted repo with nothing sealed
  yet has `"files": {}`.
- Ledger (JSON Lines, in the run's durable folder): one line per manifest change,
  `{ "ts", "story", "path", "change": "added"|"changed"|"removed", "sha256": "<hex>"|null, "verdict":
  "written"|"corrected" }`.
- `acceptance-seal.zsh seal --repo <dir> --story <N> --from <dir> --ledger <file> --verdict written|corrected
  [--remove <path>]…` copies every file under `--from` to the same relative path under `tests/acceptance/`, removes
  each `--remove` path, rewrites the manifest and appends the ledger. Exit 0 · 2 usage · 3 runtime.
- `acceptance-seal.zsh check --repo <dir>` — integrity: every file under `tests/acceptance/` is listed and matches,
  and every listed file exists. Exit 0 (stdout `acceptance-seal: intact`) · 1 broken, one stderr line per file
  `acceptance-seal: <rule>: <path>` with rules `changed`, `unlisted`, `missing` · 2 usage · 3 runtime · 4 the repo
  has not adopted (no manifest).
- `acceptance-seal.zsh check --repo <dir> --base <sha> --ledger <file>` — the run check: integrity, plus every
  manifest difference against `<sha>` has a matching ledger line. Extra rule `unaccounted`.
- `acceptance-seal.zsh evidence --ledger <file>` prints the PR-body section *Quality evidence* ending in one hidden
  line `<!-- quality-evidence/v1: <compact JSON array of the ledger lines> -->`. An empty or absent ledger prints
  nothing and exits 0.
- `acceptance-seal.zsh approval --repo <dir> --base <sha> --body-file <pr-body.md>` — exit 0 when no entry that
  exists on `<sha>` differs, or every such difference appears in the body's `quality-evidence/v1` line; exit 1
  (`acceptance-seal: human-approval: <path>`) otherwise.

- [ ] **Step 1: Write `tests/quality-acceptance-seal.bats`**, failing: seal then check is intact; one test per rule
  with its exact prefix; two broken files are both reported; no manifest is exit 4; the run check accepts an added,
  a changed and a removed entry with ledger lines and refuses each without (`unaccounted`); Review Focus 1 (hash
  and manifest hand-edited to agree → `unaccounted`) and 2; `approval` exit 0 for a PR that only adds entries, 1
  for a changed base entry without evidence, 0 with it; paths with spaces; a nested directory under
  `tests/acceptance/web/`.
- [ ] **Step 2: Write `tests/acceptance-seal-contract.bats`**, failing: pins the section's load-bearing sentences —
  what adopted means, what the seal covers, only `seal` writes the manifest, a human may reseal and then a human
  approves.
- [ ] **Step 3: Write `tests/quality-plugin-skeleton.bats`**, failing: manifest and marketplace entry agree, the
  plugin has no skill or agent that names a source path as input.
- [ ] **Step 4: Run all three** — expect failures.
- [ ] **Step 5: Write the contract section and the plugin skeleton.**
- [ ] **Step 6: Implement `acceptance-seal.zsh`.**
- [ ] **Step 7: Run all three** — expect green. Mutation-check each rule.

### Task 2: The requirements bundle

Blocked by Task 1.

**Files:**

- Create: `quality/scripts/build-bundle.zsh`, `tests/quality-build-bundle.bats`, fixtures under
  `tests/fixtures/quality-bundle/` (one invented repo tree with sources, a contract, a styleguide and acceptance
  tests)
- Modify: `ARCHITECTURE.md` — new section *Requirements bundle contract (`requirements-bundle/v1`)*

**Interfaces:**

- `build-bundle.zsh --repo <dir> --base <sha> --issue-file <issue.json> --test-case-dir <dir> --out <dir>
  [--definition <definition.md>] [--dispute <dispute.json>]` — `<issue.json>` is `gh issue view --json
  number,title,body`; `--test-case-dir` holds one such file per linked test-case issue. The caller fetches; the
  script never calls `gh`.
- Layout under `--out`: `story.md`, `story-spec.json`, `test-cases/<issue>.md`, `definition.md` (when given),
  `personas/`, `contracts/` (OpenAPI and proto files as they are at `<sha>`), `styleguide/` (UI and API styleguide,
  resolved with `development/scripts/reference-docs/resolve-reference-doc.zsh`), `acceptance/` (a copy of
  `tests/acceptance/` at the working tree), `dispute.json` (when given), `out/` (empty; the agent writes here), and
  `bundle.json` = `{ "schema": "requirements-bundle/v1", "issue", "base", "plan": <plan-acceptance-tests output>,
  "inputs": [ paths ] }`.
- `--out` must not exist and must lie outside `--repo`. Exit 0 · 2 usage · 3 runtime · 5 an input resolves outside
  the allow-list (stderr names it).
- Allow-list: the six input kinds above and nothing else. Symlinks are resolved before the check.

- [ ] **Step 1: Write `tests/quality-build-bundle.bats`**, failing: the fixture bundle holds exactly the listed
  layout; no file from the fixture's `src/` is in it (assert by listing, not by name); contracts come from `<sha>`
  even when the working tree changed them; Review Focus 3, each path case exit 5; an `--out` inside the repo is
  exit 2; a repo with no contract and no styleguide still builds; a story with no linked test case is exit 3.
- [ ] **Step 2: Run it** — expect failures.
- [ ] **Step 3: Write the contract section.**
- [ ] **Step 4: Implement `build-bundle.zsh`.**
- [ ] **Step 5: Run it** — expect green. Mutation-check the allow-list.

### Task 3: The `acceptance-author` agent, its verdict and the dispute

Blocked by Task 2.

**Files:**

- Create: `quality/agents/acceptance-author.md`, `quality/scripts/validate-author-verdict.zsh`,
  `quality/scripts/validate-dispute.zsh`, `quality/scripts/dry-run-tests.zsh`, `tests/quality-author-verdict.bats`,
  `tests/quality-dispute.bats`, `tests/quality-acceptance-author-agent.bats`
- Modify: `ARCHITECTURE.md` — sections *Acceptance author verdict (`acceptance-author/v1`)* and *Acceptance dispute
  (`acceptance-dispute/v1`)*, `docs/reference/agents.md`

**Interfaces:**

- Agent `quality:acceptance-author`: tools `Read, Write, Glob, Grep` (no shell). Its brief is one line, the bundle
  path. It writes tests under `<bundle>/out/<surface>/…` and its verdict to `<bundle>/out/verdict.json`.
- Verdict: `{ "schema": "acceptance-author/v1", "verdict": "written"|"unclear"|"corrected"|"stands", "tests":
  [ { "path", "test_case": "<id>", "criterion": "<AC id or quoted text>" } ], "removed": [ paths ], "questions":
  [ text ], "reason": text }`. `written`/`corrected` need non-empty `tests` or `removed`; `unclear` needs
  `questions`; `stands` needs `reason`. `corrected` and `stands` are valid only with a dispute in the bundle.
- `validate-author-verdict.zsh <bundle>` — exit 0 · 1 invalid (`acceptance-author: <rule>: <detail>`; rules
  `schema`, `missing-field`, `unplanned-test` (a test for no planned case), `uncovered-case` (a planned case with no
  test, on `written`), `wrong-dir`, `no-dispute`, `file-missing`) · 2 usage.
- Dispute: `{ "schema": "acceptance-dispute/v1", "kind": "wrong"|"defect", "test": "<path>", "requirement":
  "<quoted requirement text>" (wrong), "observed": "<what the product does at the outside interface>" (wrong),
  "errors": [ "<runner line naming the test file>" ] (defect) }`.
- `validate-dispute.zsh --repo <dir> <dispute.json>` — exit 0 · 1 (`acceptance-dispute: <rule>`; rules `schema`,
  `not-sealed` (the test is not in the manifest), `requirement-not-found` (the quoted text is in none of the
  story's requirement documents), `foreign-error-line` (a `defect` line that does not name the test file),
  `source-path` (any field names a tracked path outside `tests/acceptance/`)) · 2 usage.
- `dry-run-tests.zsh --repo <dir> --from <bundle>/out --tooling <cli|curl|grpcurl|playwright>` formats the new tests
  and runs the surface's runner in collect-only mode. Exit 0 · 1 with the errors on stdout as JSON lines
  `{ path, line, message }` · 3 no runner for this tooling in this repo.

- [ ] **Step 1: Write the three bats files**, failing: one test per verdict rule and per dispute rule with exact
  prefixes; a `written` verdict that covers every planned case passes; the agent file's frontmatter lists exactly
  the four tools, and its body states the bundle rule, the two refusals (never invent an interface, never guess an
  expected result) and all four verdicts.
- [ ] **Step 2: Run them** — expect failures.
- [ ] **Step 3: Write the two contract sections.**
- [ ] **Step 4: Write the agent and implement the three scripts.**
- [ ] **Step 5: Run them** — expect green. Mutation-check each rule.

### Task 4: `resolve-issue` dispatches the blind author and checks the seal

Blocked by Task 3.

**Files:**

- Create: `development/skills/resolve-issue/reference/blind-tests.md`,
  `development/skills/resolve-issue/scripts/quality-plugin.zsh`, `tests/resolve-blind-tests.bats`,
  `tests/resolve-quality-plugin.bats`
- Modify: `development/skills/resolve-issue/SKILL.md` (§2 *Same-PR test-case lifecycle*, §6), the reference files
  that restate who writes acceptance tests (`chain-steps.md`, `checkpoint.md`), `development/skills/open-pr/SKILL.md`
  (the *Quality evidence* paragraph), `build-story-telemetry-record.zsh`, `ARCHITECTURE.md` (the story record's new
  fields)

**Interfaces:**

- `quality-plugin.zsh path` prints the installed `quality` plugin's directory, read from `installed_plugins.json` as
  §E4 reads it. Exit 0 · 3 not installed.
- The procedure in `blind-tests.md`, in order. In an adopted repo (`acceptance-seal.zsh check` not exit 4), when
  `plan-acceptance-tests.zsh` exits 0, before the size pre-flight's first implementation edit:
  1. `quality-plugin.zsh path`; exit 3 stops the run (record `failed`, step `stopped`, cause `tooling`, reason
     `quality-plugin-missing`).
  2. Fetch the issue and its test-case issues, build the bundle outside the worktree.
  3. Dispatch `quality:acceptance-author` with the bundle path. A session without that agent type stops as step 1.
  4. `validate-author-verdict.zsh`; an invalid verdict re-dispatches once, then stops with cause `tooling`.
  5. `unclear` → post the questions, `needs-refinement`, end as §0b's `NEEDS_REFINEMENT` ends, chained refinement
     included. No test exists and no implementation edit was made.
  6. `written` → `dry-run-tests.zsh`; errors go back to the agent as a `defect` dispute, at most twice, then a
     tooling stop. On exit 0, `acceptance-seal.zsh seal`, and the sealed files join the size inventory.
  7. Implementation starts. The session may read and run sealed tests and never edits them.
- Every run in an adopted repo, with or without new tests: `acceptance-seal.zsh check --base <base> --ledger
  <durable>/seal-ledger.jsonl` must exit 0 before a PR is opened (§6, beside fail-first's check). Exit 1 opens no PR:
  record `failed`, reason the stderr line.
- The PR body carries `acceptance-seal.zsh evidence` once.
- The seal ledger and the bundle path live in the run's durable folder, so a checkpointed or resumed run finds
  them; a resume with a plan and no ledger line for it re-enters at step 1, never at implementation.
- Story record gains `quality`: `{ tests_written, unclear, disputes: { wrong, defect }, corrected, stands,
  seal_refusals }`, all integers, absent in a repo that has not adopted.

- [ ] **Step 1: Write `tests/resolve-blind-tests.bats`**, failing: pins every numbered step's rule sentence in
  `blind-tests.md` and the SKILL.md pointers; a repo without the manifest is pinned as "exactly today's flow"; the
  no-fallback sentence; Review Focus 4 and 5; the record builder emits the `quality` object from a ledger and a
  counts file and omits it without them.
- [ ] **Step 2: Write `tests/resolve-quality-plugin.bats`**, failing: user-scope entry found, project-scope entry
  found, no entry exit 3, a stale cache directory with no entry is exit 3.
- [ ] **Step 3: Run both** — expect failures.
- [ ] **Step 4: Write `blind-tests.md`, edit SKILL.md and the reference files, implement the script and the record
  fields.**
- [ ] **Step 5: Run both, then the pin check** — expect green.

### Task 5: Disputes in the review loop

Blocked by Task 4.

**Files:**

- Create: `tests/resolve-blind-test-disputes.bats`
- Modify: `development/skills/resolve-issue/reference/blind-tests.md` (section *Disputes*),
  `development/skills/resolve-issue/scripts/consolidate-findings.zsh`,
  `development/skills/resolve-issue/reference/review-loop/exit-20-awaiting-fix.md`, `ARCHITECTURE.md`
  (consolidation's new output field)

**Interfaces:**

- `consolidate-findings.zsh` gains `--sealed-manifest <SEALED.json>`: a finding whose file is a sealed path is taken
  out of the blockers and suggestions and listed under `sealed_findings[]` in its output. Without the flag its
  output is byte-identical to today's.
- The fix pass never edits a sealed path. For each `sealed_findings[]` entry, and whenever the session itself
  believes a sealed test wrong or broken, it writes an `acceptance-dispute/v1` file; `validate-dispute.zsh` must
  pass; the run rebuilds the bundle with `--dispute` and dispatches the agent.
- `corrected` → dry run, `seal --verdict corrected`. `stands` → the implementation conforms; a test that still
  fails is the existing red-gate ending. `unclear` → Task 4's step 5. A `defect` dispute is repaired at most twice
  per test, then a tooling stop. A second `wrong` dispute on a test that already `stands` in this run is not
  dispatched.
- A dispute that fails validation is fixed by the session and re-validated once; a second failure drops the dispute
  and the test stands.

- [ ] **Step 1: Write `tests/resolve-blind-test-disputes.bats`**, failing: a finding on a sealed file lands in
  `sealed_findings` and in neither other list; a finding on an unsealed file under `tests/acceptance/` (legacy) is
  untouched; byte-identical output without the flag; each rule sentence above pinned.
- [ ] **Step 2: Run it** — expect failures.
- [ ] **Step 3: Implement the flag, write the *Disputes* section, edit the fix-pass reference.**
- [ ] **Step 4: Run it and `tests/consolidate-findings*.bats`** — expect green.

### Task 6: Adoption in new repos — bootstrap, CI check, Approver policy

Blocked by Task 1. Split from Task 7 because the size pre-flight stops a story that changes a bootstrap template
and a file outside the bootstrap skill.

**Files:**

- Create: `development/skills/bootstrap/templates/common/scripts/check-acceptance-seal.zsh` (byte-identical to
  `quality/scripts/acceptance-seal.zsh`), `…/templates/common/.github/workflows/acceptance-seal.yml.tmpl`,
  `…/templates/common/tests/acceptance/SEALED.json`, `tests/bootstrap-acceptance-seal.bats`
- Modify: `development/skills/bootstrap/templates/common/approver-policy-core.md.tmpl`, the bootstrap render list,
  the formatter and linter template configs (exclude `tests/acceptance/`), `ARCHITECTURE.md`

**Interfaces:**

- Bootstrap seeds the three files in every repo whose detected stack has a runtime surface. The workflow's job is
  named `acceptance-seal` and runs `scripts/check-acceptance-seal.zsh check --repo .`; exit 4 cannot occur there.
- Approver policy, core template: a never-approve line that runs
  `scripts/check-acceptance-seal.zsh approval --repo . --base <base> --body-file <pr body>` and posts COMMENT for a
  human on exit 1.

- [ ] **Step 1: Write `tests/bootstrap-acceptance-seal.bats`**, failing: `cmp` of the seeded script against
  `quality/scripts/acceptance-seal.zsh`; a rendered surface repo has the three files and a rendered no-surface repo
  has none; the seeded manifest validates and `check` is intact on a fresh render; the policy line is present; the
  formatter configs exclude the tree.
- [ ] **Step 2: Run it** — expect failures.
- [ ] **Step 3: Add the templates, the policy line and the excludes.**
- [ ] **Step 4: Run it and the template-drift tests** — expect green.

### Task 7: Adoption in existing repos — the maintenance finding

Blocked by Task 6.

**Files:**

- Create: `tests/maintenance-quality-adoption.bats`
- Modify: the maintenance gather and categorisation for the shared finding source,
  `development/skills/maintenance/SKILL.md`, `ARCHITECTURE.md`

**Interfaces:**

- Maintenance finding `quality_adoption`: a repo with a `tests/acceptance/` tree and no `SEALED.json` gets one
  issue, filed once (deduplicated by title), whose body is the adoption steps: add the manifest with `"files": {}`,
  the script, the workflow, the formatter excludes, and make `acceptance-seal` a required check.

- [ ] **Step 1: Write `tests/maintenance-quality-adoption.bats`**, failing: tree without manifest → one finding;
  with manifest → none; no tree → none; an open adoption issue → no second one.
- [ ] **Step 2: Run it** — expect failures.
- [ ] **Step 3: Add the finding.**
- [ ] **Step 4: Run it and the maintenance suites** — expect green.

### Task 8: The readiness gate names the outside interface

Blocked by Task 3.

**Files:**

- Create: `tests/story-readiness-outside-interface.bats`
- Modify: `development/agents/story-readiness.md` (check 5), the gate version constant the readiness stamp keys on

**Interfaces:**

- Check 5 gains one failing case: a test case that does not name its outside interface concretely — command and
  flags (`cli`), method, path and status (`rest`), service and method (`grpc`), visible label or role (`web-ui`) —
  and does not point at the contract that does. The refinement question names the test case and what is missing.
- The gate version moves, so every existing stamp is a miss and re-judged once.

- [ ] **Step 1: Write the bats file**, failing: the new case and its question wording pinned; the proportionality
  paragraph still exempts `none`-surface stories; the gate version changed.
- [ ] **Step 2: Run it** — expect failures.
- [ ] **Step 3: Edit check 5 and the version.**
- [ ] **Step 4: Run it and the readiness suites** — expect green.

### Task 9: Explanation, reference and how-to pages

Blocked by Tasks 5, 6, 7 and 8.

**Files:**

- Create: `docs/explanation/quality-part.md`, `docs/reference/acceptance-seal.md`,
  `docs/how-to/adopt-quality.md`, `tests/quality-docs.bats`
- Modify: `mkdocs.yml` nav, `docs/index.md`, `docs/explanation/workflow-resolve-issue.md`,
  `docs/reference/commands.md`, `README.md` plugin list

**Interfaces:**

- The explanation page states why generation and checking are separated, what quality may read, what the seal
  does and does not guarantee (a convention plus three checks, not a sandbox; the start hook and the CI job are
  outside it), and the roadmap's three further steps as planned, not built.
- The how-to is the adoption steps of Task 7 for an existing repo, and how a human edits and reseals a test.

- [ ] **Step 1: Write `tests/quality-docs.bats`**, failing: pages exist and are in the nav; the limits sentence and
  the human-reseal steps are pinned; no pillar wording is restated.
- [ ] **Step 2: Write the pages.** Diagrams in plain ASCII (the PDF build has no box-drawing glyphs).
- [ ] **Step 3: Run it and the docs build** — expect green.

## Epic verification (E4)

After the last child merges: the whole suite on `main`; then, against a scratch target outside the repo, the scripts
end to end (bundle → a hand-written verdict → dry run → seal → run check → evidence → approval check, and each
refusal); then one foreground subagent dispatching `quality:acceptance-author` on the fixture bundle. The first real
story in an adopted app repo (the family's test bed is ai-doc-organizer) is measured after the epic, not part of
E4.

## Follow-ups (filed with the children, not part of this epic)

- Design roadmap step 2: a complete staging system from the target architecture on every merge to `main`.
- Design roadmap step 3: black-box verification on staging by `quality`, including blind failing tests for the
  bugs it files.
- Design roadmap step 4: the `security` part.
- Seal the start hook and the acceptance CI job, the limit this step accepts.

## Amendments after refinement and build (2027-01-01)

The tasks above are kept as they were approved. The epic was built from its refined stories, and where those differ
from a task, the story decided. The design document's amendments section lists the changed decisions. This section
records how the plan's shape changed:

- **Task 6 became an inner epic.** The size check split bootstrap adoption (#3836) into four stories:
  - the first manifest, check script and workflow (#3850);
  - the required check (#3851);
  - the Approver policy line (#3852);
  - the formatter and linter excludes (#3853).
- **One story was added.** The seal accepts story 0 as sealed by bootstrap (#3929).
- **Task 7 seals the existing tests.** An empty manifest is no longer what merges. The adoption pull request adds it,
  a human seals the existing tests into it by hand before the merge, and `acceptance-seal` becomes required once
  the pull request has merged (#3837).
- **E4 had no model-driven half.** The quality plugin ships an agent and no skill, so E4 ran the scripts end to end
  against a scratch target and the whole suite on `main`. Dispatching the agent on the fixture bundle was left out.
- **Follow-ups.** The review of the epic's stories filed them as separate issues, listed on #3830. Roadmap steps 2 to 4
  are not filed yet.
