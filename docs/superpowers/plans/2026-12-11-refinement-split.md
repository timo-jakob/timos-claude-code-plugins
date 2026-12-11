# Refinement Split Implementation Plan

> **For agentic workers:** this plan is executed through the repo's own pipeline, not through a superpowers execution
> skill. Each task below is one child story of the refinement-split epic (#3199, umbrella project 5, under super-epic
> #3194), filed as a native sub-issue with the `blockedBy` edges named in each task; refine it with
> `/development:refine-issue` when the readiness gate asks, and build it with `/development:resolve-issue`. Tasks
> touching the same plugin run in sequence, each off fresh `origin/main` — they collide on `ARCHITECTURE.md`, the
> plugin manifests and the marketplace manifest.

**Goal:** A Feature is defined with the product hat in `product` (Defined), then made ready with the technical hat in
`development`, unattended (Ready); a "how" nothing answers goes to the architect as its own item.

**Architecture:** A new contract, `feature-definition/v1`: one Markdown file per Feature under
`docs/product/features/<issue>/definition.md`, sentinel-fenced prose plus a fenced JSON block, rendered to PDF and
ePub. `product` gets a validator, a Defined check, a gate agent, and an attended skill with its agent. `development`'s
`refine-issue` and `story-readiness` take the new path for typed issues only, reading the definition through
byte-identical copies of the product scripts; untyped issues keep today's flow.

**Tech Stack:** zsh, bats (`tests/assertions.bash`, stub `gh`), jq, Markdown skills and agents.

**Spec:** `docs/superpowers/specs/2026-12-11-refinement-split-design.md` (umbrella:
`docs/superpowers/specs/2026-11-18-product-layer-umbrella-design.md`)

**Prerequisites:** #3195 and #3198, both merged. Tasks 4 and 6 also need #3196 (issue types).

## Global Constraints

- `product` works with `development` not installed, and the reverse. A script both need exists as two byte-identical
  copies with a `cmp` test, as `prose-hash.zsh` does.
- Product skills write files and render them; they never commit or push. `/product:define-feature` may edit its own
  issue (link, labels) with the human's `gh` auth.
- Definition path: `docs/product/features/<issue>/definition.md`, in the repo where the Feature is filed.
- A Feature is **Defined** when a valid `definition.md` with a passing gate section whose hash matches the content is
  on the default branch. Nothing else makes it Defined.
- The new path applies to an issue labelled `type:feature`, `type:enabler` or `type:bug`, or whose native parent is a
  `type:feature`. Every other issue keeps today's flow, unchanged. Label names are confirmed by #3196's design.
- The technical stage asks the product owner nothing. Intent → back to the product stage (`needs-definition`); gap →
  `architecture-gap` item; implementation → decided and recorded in "Decisions taken".
- `resolve-issue` and its scripts are not changed; `story-spec/v1` gains one optional field only.
- No charter, no guessing: a product skill that needs the charter and finds none stops as `define-charter` does.
- Pillars are linked, never restated (`CLAUDE.md`).
- This repo is public: every Feature, persona and product in fixtures, examples and docs is invented.
- New scripts are zsh; line length 120; macOS + Homebrew locally, ubuntu in CI.
- Every task bumps the version of each plugin it touches, with the marketplace entry.
- Repo test conventions apply to every new bats file: bump `SWEPT_FILES`, no `[[ ]]` assertions, unset `GIT_*` and
  `GITHUB_ACTIONS` in fixture `setup()`, single-line jq assertions, `git add` new files before the gate,
  MAINTAINING.md figures.

## Review Focus

1. **A definition edited after its gate ran** — in PR review, or by hand on main. Its hash no longer matches, so it
   is not Defined, and its unbuilt stories go stale. → Tasks 2 and 4.
2. **A definition that is valid on a branch but not yet merged.** It is not Defined: the check reads the default
   branch, never the working tree. → Task 2.
3. **An acceptance criterion that names an implementation** ("store it in Redis", "add a column"). The gate rejects
   it and the definer rewrites it as behaviour. → Tasks 2 and 3.
4. **A story criterion that traces to no definition criterion, or a definition criterion no story implements.**
   Both are a contradiction that sends the Feature back, never a guess. → Task 4.
5. **An untyped issue mid-transition.** It runs exactly today's flow; nothing on the new path touches it. → Task 4.

---

### Task 1: The `feature-definition/v1` contract and its validator

**Files:**

- Create: `product/scripts/validate-feature-definition.zsh`, `tests/product-feature-definition.bats`,
  `tests/feature-definition-contract.bats`, fixtures under `tests/fixtures/product-feature-definition/` (one valid
  invented Feature and one file per violation)
- Modify: `ARCHITECTURE.md` — new section *Feature definition contract (`feature-definition/v1`)*

**Interfaces:**

- The file: prose between `<!-- feature-definition:prose:start -->` and `<!-- feature-definition:prose:end -->`,
  then a collapsed `<details>` holding one fenced `json` object.
- The block: `schema` (`"feature-definition/v1"`), `provenance` (`generated_by`, `generated_at`, `prose_sha256`),
  `issue` (integer), `title`, `personas[]` (registry ids), `problem` (`{ statement, serves[] }` — `serves` holds
  charter ids `V-<n>` / `S-<n>`), `use_case` (`{ actor, goal, scenario }`), `acceptance_criteria[]`
  (`{ id: "AC-<n>", text }`), `non_functional[]` (`{ id: "NF-<n>", target, measure, reason }`), `out_of_scope[]`,
  `extensions` (object, any keys), `gate` (`{ verdict: "defined" | "needs-work", sha256, charter_version, judged_at }`
  or null).
- `gate.sha256` is the hash of the prose and the block with `gate` set to null, computed with `prose-hash.zsh`.
- `validate-feature-definition.zsh <definition.md>` → exit 0 (stdout `feature-definition: valid`) · 1 invalid, one
  stderr line per violation `feature-definition: <rule>: <detail>` · 2 usage, unreadable, or a check that cannot
  complete. Rules: `schema`, `stale-prose`, `missing-field`, `bad-id-shape`, `duplicate-id`, `unresolved-serves`
  (a charter id the charter does not have), `unknown-persona`, `issue-mismatch` (block `issue` ≠ the directory
  name). `extensions` keys are never checked.
- Consumes: `prose-hash.zsh`, `resolve-product-doc.zsh` (charter and persona registry).

- [ ] **Step 1: Write `tests/product-feature-definition.bats`**, failing: the valid fixture passes; one test per rule
  with its exact `feature-definition: <rule>:` prefix; two violations are both reported; an unknown key under
  `extensions` passes; a definition under `features/12/` whose block says `"issue": 13` is `issue-mismatch`; CRLF
  prose hashes as LF; a path with spaces works.
- [ ] **Step 2: Write `tests/feature-definition-contract.bats`**, failing: pins the section's load-bearing sentences
  — one file per Feature, the issue only links to it, criteria are behaviour, `extensions` is the one extension point,
  and Defined means the default branch.
- [ ] **Step 3: Run both** — expect failures.
- [ ] **Step 4: Write the contract section** with one invented Feature (a small booking product: one persona, three
  criteria, one non-functional target, one `extensions` key shown as an example only).
- [ ] **Step 5: Implement the validator** (jq over the extracted block).
- [ ] **Step 6: Run both** — expect green. Mutation-check each rule.

### Task 2: The product gate and the Defined check

`blockedBy`: Task 1.

**Files:**

- Create: `product/agents/definition-gate.md`, `product/scripts/feature-defined.zsh`,
  `product/scripts/stamp-definition-gate.zsh`, `tests/product-definition-gate.bats`,
  `tests/product-feature-defined.bats`
- Modify: `ARCHITECTURE.md` — the contract section gains *The gate and Defined*

**Interfaces:**

- `definition-gate` agent: input `{ repo, issue, definition_path }`; output one JSON object
  `{ verdict: "defined" | "needs-work", findings: [{ check, detail }], summary }`; writes nothing. Checks: every field
  specific; criteria testable and behavioural (no file, module, library, table or wiring named); `serves` names an
  active charter entry and no non-goal is hit; personas exist; every non-functional target has a measure.
- `stamp-definition-gate.zsh --file <definition.md> --verdict-file <verdict.json>` → writes `gate` with the content
  hash and the charter's current version; exit 0 · 2 usage · 3 the file fails the validator (nothing written).
- `feature-defined.zsh --repo-dir <dir> --issue <N> [--ref <ref>]` → reads the definition at `<ref>` (default
  `origin/HEAD`) with `git show`, never the working tree. Exit 0 Defined (stdout `{"defined":true,"path","sha256"}`)
  · 1 not Defined (stdout `{"defined":false,"reason"}`, reason one of `missing`, `invalid`, `not-gated`,
  `needs-work`, `stale-gate`) · 2 usage · 3 git failure.

- [ ] **Step 1: Write `tests/product-feature-defined.bats`**, failing: a merged, gated, matching definition → 0; a
  definition present only in the working tree → 1 `missing`; gate null → `not-gated`; verdict `needs-work` →
  `needs-work`; prose edited after stamping → `stale-gate`; invalid file → `invalid`.
- [ ] **Step 2: Write `tests/product-definition-gate.bats`**, failing: the stamper writes the hash the validator
  recomputes; stamping an invalid file exits 3 and leaves it byte-identical; the agent file declares its tools
  read-only and names each check.
- [ ] **Step 3: Run both** — expect failures.
- [ ] **Step 4: Implement the two scripts and write the agent.**
- [ ] **Step 5: Run both** — expect green.

### Task 3: `/product:define-feature` and the `feature-definer` agent

`blockedBy`: Tasks 1 and 2.

**Files:**

- Create: `product/skills/define-feature/SKILL.md`, `product/agents/feature-definer.md`,
  `tests/product-define-feature.bats`, `tests/product-feature-definer.bats`, an invented reference Feature under
  `tests/fixtures/product-feature-definition/reference/`
- Modify: `product/README.md`, `docs/reference/commands.md`

**Interfaces:**

- `/product:define-feature <issue> [--reason <text>]`: attended. Reads the charter and persona registry (stops with
  no charter, as `define-charter` does); loops the `feature-definer` agent, relaying; writes `definition.md`; runs
  `validate-feature-definition.zsh`, the `definition-gate` agent and `stamp-definition-gate.zsh`; renders with
  `render-document.zsh`; edits the issue body to carry one link line to the definition; removes `needs-definition`
  when present. No commit, no push.
- `feature-definer` agent: one turn in, `{ explanation, questions[], draft_prose, draft_block }` out; writes nothing.
  It asks only who / why / use case / criteria / non-functional / out of scope. It rewrites a criterion naming an
  implementation as behaviour, and reasons from the registry's persona entries.
- Re-entry: an existing definition is reopened from `--reason` (the technical stage's `needs-definition` comment).
- Consumes: Tasks 1 and 2.

- [ ] **Step 1: Write the suites**, failing: the skill names each script it runs and in that order; it never runs
  `git commit` or `git push`; the agent's prompt forbids technical questions and lists the six topics; the reference
  Feature passes the validator; a draft criterion "store bookings in Postgres" appears in the agent's examples as a
  rewrite to behaviour.
- [ ] **Step 2: Run** — expect failures.
- [ ] **Step 3: Write the skill and the agent.**
- [ ] **Step 4: Run** the suites and `reference-drift` — expect green.

### Task 4: The technical stage for typed issues

`blockedBy`: Tasks 1 and 2, and #3196.

**Files:**

- Create: `development/scripts/product/validate-feature-definition.zsh` and `feature-defined.zsh` (byte-identical
  copies), `development/skills/refine-issue/scripts/issue-path.zsh`, `tests/refine-issue-typed-path.bats`,
  `tests/feature-definition-copies.bats`
- Modify: `development/skills/refine-issue/SKILL.md`, `development/agents/issue-refiner.md`,
  `development/agents/story-readiness.md`, `ARCHITECTURE.md` (*Story-spec contract* gains the `definition` field)

**Interfaces:**

- `issue-path.zsh --repo <owner/name> --issue <N>` → stdout `legacy`, `feature`, `feature-story` (native parent is a
  Feature), `enabler` or `bug`; exit 0 · 2 usage · 3 `gh` failure.
- `story-spec/v1` optional fields, on the new path only: `definition`:
  `{ path, sha256, criteria: { "<story criterion index>": "AC-<n>" } }`; `components[]` — the component slugs the
  story changes (read by #3269); `mockup` — `{ path }` of the Feature's mockup directory, or null (filled for a
  Feature with a UI; read by #3261).
- For `feature` / `feature-story`: `refine-issue` requires `feature-defined.zsh` exit 0, else stops pointing to
  `/product:define-feature`. It runs in `--chained-from` mode semantics with no human loop: `intent` questions →
  `needs-definition` label plus a comment naming what is missing; `gap` → handed to Task 5's filer (until Task 5
  lands, a stop naming the gap); `implementation` → decided. A Feature that fits one story keeps its issue; a larger
  one becomes an epic with stories filed by `file-split-children.zsh`.
- `story-readiness` on the new path: checks the `definition` field's hash against `feature-defined.zsh`, the trace
  both ways (every story criterion maps to an `AC-<n>`, every `AC-<n>` is mapped by some story of the Feature), and
  drops checks the product gate owns. `legacy` is unchanged.

- [ ] **Step 1: Write the suites**, failing: copies are byte-identical (`cmp`); `issue-path.zsh` answers each of the
  five paths from stub `gh`; an untyped issue takes today's flow word for word (the existing refine-issue suites stay
  green untouched); a Feature not Defined stops with the pointer; a story criterion without a trace, and an
  `AC-<n>` no story maps, each fail the gate as a contradiction; a mismatched `definition.sha256` fails the gate as
  stale.
- [ ] **Step 2: Run** — expect failures.
- [ ] **Step 3: Implement `issue-path.zsh`, add the copies, edit the skill, the refiner and the gate.**
- [ ] **Step 4: Run** the new suites and every existing `refine-issue*` / `story-readiness*` suite — expect green.

### Task 5: Architect gap routing and the Enabler grounding check

`blockedBy`: Task 4.

**Files:**

- Create: `development/skills/refine-issue/scripts/file-architecture-gap.zsh`, `tests/refine-issue-architecture-gap.bats`
- Modify: `development/skills/refine-issue/SKILL.md`, `development/agents/story-readiness.md`

**Interfaces:**

- `file-architecture-gap.zsh --repo <owner/name> --story <N> --gap <gap.json>` — `gap.json` is the refiner's `gap`
  question with its `proposed_doc_change` (#2901 shape). Files one issue labelled `architecture-gap` (created
  idempotently) carrying the question and the proposed change, adds the native `blockedBy` edge story → gap with
  `add-blocked-by-edges.zsh`; a second run for the same question reuses the open gap issue. Exit 0 (stdout
  `{ gap_issue, reused }`) · 2 usage · 3 nothing written · 5 issue filed, edge failed.
- Enabler: grounded when its body names a target-architecture clause or change-log entry; ungrounded → the same filer
  with a "ground or drop" question.

- [ ] **Step 1: Write the suite**, failing: one gap files one issue and one edge; a rerun reuses it; exit 5 reports
  the filed issue; an ungrounded Enabler files a gap; a grounded one passes; nothing in the path asks a question.
- [ ] **Step 2: Run** — expect failures.
- [ ] **Step 3: Implement and wire.**
- [ ] **Step 4: Run** — expect green.

### Task 6: Promoting an Idea

`blockedBy`: Task 3 and #3196.

**Files:**

- Modify: `product/skills/define-feature/SKILL.md`, `tests/product-define-feature.bats`

**Interfaces:**

- `/product:define-feature` on a `type:idea` issue ends in one of: Feature (`type:idea` → `type:feature`, definition
  written), Enabler (`type:idea` → `type:enabler`, a note that the architect defines it, no definition), or drop
  (closed with the stated reason). Label names follow #3196's design.

- [ ] **Step 1: Extend the suite**, failing: each of the three endings and its label change or close; an Idea is never
  left with two type labels.
- [ ] **Step 2: Run, implement, run** — expect green.

### Task 7: The per-repo split of a cross-repo Feature

`blockedBy`: Task 4.

**Files:**

- Create: `development/skills/refine-issue/scripts/file-cross-repo-stories.zsh`, `tests/refine-issue-cross-repo.bats`
- Modify: `development/skills/refine-issue/SKILL.md`

**Interfaces:**

- Step 0 of the task, before any code: verify with the bot identity that a native sub-issue and a `blockedBy` link
  can be set across two repos of one owner. Record the result in the issue. If it fails, the task ships only the
  refusal below and stops.
- `file-cross-repo-stories.zsh --feature <owner/repo#N> --plan <plan.json>` — the plan lists stories with their
  member repo, the API-contract story first; files each as a native sub-issue in its repo with `blockedBy` edges.
  Same exit table as `file-split-children.zsh`.
- Until verified: a Feature whose stories span repos is refused with a pointer to the verification.

- [ ] **Step 1: Do the verification and record it.**
- [ ] **Step 2: Write the suite**, failing: contract story first; each story in its own repo; edges set; partial
  failure is exit 5; the refusal when unverified.
- [ ] **Step 3: Run, implement, run** — expect green.

### Task 8: How-to, reference and explanation pages

`blockedBy`: Tasks 3, 4 and 5.

**Files:**

- Create: `docs/how-to/define-a-feature.md`, `docs/how-to/make-a-feature-ready.md`,
  `docs/reference/feature-definition.md`, `docs/explanation/product-and-technical-stage.md`, `tests/refinement-split-docs.bats`
- Modify: `mkdocs.yml`, the three bucket indexes, `docs/reference/commands.md`

- [ ] **Step 1: Write the suite**, failing: each page exists and is registered; the reference page's rule list
  matches the validator's; the example definition passes the validator; pillars are linked, not restated.
- [ ] **Step 2: Write the pages.** The explanation page covers the two hats, why the technical stage never asks the
  product owner, the transition rule, and where the feature factory sits (later work).
- [ ] **Step 3: Run** the suite and the docs build — expect green.

## Follow-ups (filed with the children, not part of this epic)

- Wire `validate-feature-definition.zsh` and `feature-defined.zsh`'s stale-gate check into a target repo's PR CI via
  bootstrap (a bootstrap template change, kept separate by the size pre-flight's straddle rule). Until it lands, a
  re-edited definition still never counts as Defined: Task 2's check reads the hash.
- The feature factory: picks up Defined Features at any time, ordered by the roadmap, parallel only where `blockedBy`
  and source overlap allow. Overlaps umbrella project 7.
