# Architecture

How the plugins in this repository fit together. This document is the
source of truth for naming, responsibilities, and the contract between
generic and language-specific code. Touch this file when those
conventions change; otherwise individual PR descriptions are enough.

## Plugin family

```text
development              ← generic, language-agnostic (orchestrator)
development-swift        ← language: Swift
development-python       ← language: Python
development-java         ← language: Java (Gradle); composes with development-spring
development-javascript   ← language: JavaScript + TypeScript (combined); composes with development-react
development-go           ← language: Go (modules; golangci-lint v2, ko, buf)
development-…            ← future: rust, …
development-container    ← topic: containers / OCI images (planned, #172)
development-claude-plugin ← topic: projects that ARE Claude Code plugins
development-spring       ← topic: Spring framework (composes with development-java)
development-docs         ← topic: documentation (C4 architecture docs; marker docs/architecture/)
development-react        ← topic: React framework (composes with development-javascript)
development-kubernetes   ← topic: infrastructure-as-code (manifests, Helm, Kustomize, Argo CD; may be primary)
development-opentofu     ← topic: infrastructure-as-code (cloud provisioning; OpenTofu + Terraform-compatible HCL; may be primary)
development-composition  ← topic: composition repo type (constellation manifest + promotion; marker .claude-workspace.yaml, #1747; may be primary)
development-shell        ← topic: shell repo type (shell scripts, container files, bats tests; review panel first, #3626)
development-…            ← future topics: …
product                  ← outside the language/topic model: charter, personas, rendering (see below)
quality                  ← outside the language/topic model: the seal on acceptance tests (see below)
```

All plugins live in this monorepo. End users install whichever subset
they need; nothing forces installation of the full family.

There are **three categories** of plugin:

| Category | Purpose | Dispatched when | Examples |
| --- | --- | --- | --- |
| **Generic** | Orchestrator + shared scripts + policy | Always (entry point) | `development` |
| **Language** | Language-specific idioms + tooling | Project uses that language (`pyproject.toml`, `package.json`, `go.mod`, `Package.swift`, `build.gradle`, …) | `development-python`, `development-java`, `development-javascript`, `development-swift`, `development-go` |
| **Topic** | Cross-language concern in a specialized domain | Project has the topic marker (Dockerfile, k8s manifests, .tf files, `.claude-plugin/plugin.json`, an `org.springframework.boot` plugin, a `docs/architecture/` directory, `react` in a `package.json`'s runtime dependencies, a `.claude-workspace.yaml` constellation manifest, …) | `development-claude-plugin`, `development-spring`, `development-docs`, `development-react`, `development-kubernetes`, `development-opentofu`, `development-composition`, `development-shell`, future: `development-container` |

Language plugins and topic plugins share the **same dispatch contract**
(same JSON schema, same response shape, same agent + worktree
patterns). The only thing that differs is what triggers them. From
`development`'s point of view, "this project uses Python and has a
Dockerfile" leads to dispatching to both `development-python` and
`development-container`, potentially in parallel.

### Naming

`development` for the generic plugin. `development-<lang>` for language
plugins. `development-<topic>` for topic plugins. No abbreviations
(`development-typescript` not `development-ts`, `development-kubernetes`
not `development-k8s`). Lowercase, hyphens, the most common
user-facing public name (Python → `python` not `py`; containers →
`container` not `oci` or `docker` — the former is too jargony, the
latter is vendor-coupled).

**Special case: JavaScript + TypeScript** ship as one plugin,
`development-javascript`. Most modern JS projects use TS somewhere; the
tooling (ESLint, Prettier, npm, package.json) overlaps so heavily that
two plugins would duplicate ~90% of their content. The plugin handles
both `.js` and `.ts` files; pure-JS projects get the same skill set
minus TypeScript-specific bits.

### Language-first principle (for topic plugins)

When a language has a canonical path for a topic, the **language plugin
gets first crack at it**, and the topic plugin handles only what's
genuinely language-agnostic or what the language plugin couldn't reach.

Concrete example — container images:

| Language | Canonical container path (owned by the language plugin) |
| --- | --- |
| Java / Kotlin | Spring Boot's `bootBuildImage`, Cloud Native Buildpacks |
| Python | Multi-stage with `distroless/python3` final |
| Go | Single-stage `distroless/static` (Go binaries are static) |
| Node | `distroless/nodejs` final |
| Rust | `distroless/cc` for libc-linked binaries |

`development-container` therefore does NOT own Dockerfile generation
for these idioms — it owns:

- Container-scan findings (Trivy / Snyk CVE response across base
  images regardless of language)
- Multi-arch build patterns + caching (already in `bootstrap`; the
  maintenance side keeps them current)
- SBOM + provenance + cosign signing patterns
- Distroless migration recommendations when a language plugin's
  default still uses a full base
- Multi-language Dockerfiles (Python + Node bundled in one image,
  etc.) — the case no single language plugin claims

The principle generalizes: the `development-kubernetes` plugin defers to
language plugins for the application's entrypoints and images, and owns
only the manifest-side concerns — see
[`development-kubernetes` owns](#development-kubernetes-owns) for the
concern boundary, which deliberately leaves generic manifest hygiene to
`kube-linter` rather than restating it here.

### Primary / auxiliary model

Every repo has exactly one **primary type** — its reason to exist — and zero or
more **auxiliary** languages/topics (supporting material). Maintenance treats
them differently:

- **Primary** gets the full, opinionated pipeline with its app-grade gates
  (coverage floor, dependency upgrades, …).
- **Auxiliary** gets a *fit-for-purpose* treatment: mechanical / lint-level
  checks only — **not** primary-grade gates. Running a Python app's 90%-coverage
  pipeline over a plugin repo's three helper scripts is a category error; this
  prevents it.

This **generalizes the language-first principle above**: there a *language* gets
first crack at a *topic*; here the **primary** (which may itself be a topic, e.g.
`claude-plugin`) gets the full treatment and the rest is auxiliary. Language-first
is the special case where the primary is a language and the auxiliary is a topic.

**Declared, not inferred.** The primary is set by `/development:bootstrap` in a
repo-root `.maintenance.yml`:

```yaml
primary: claude-plugin   # a language (python) or a topic (claude-plugin)
```

No file ⇒ no distinction: every detected stack is treated as primary (the
pre-model behavior). The model is opt-in and backward-compatible.

**A detected language comes from a marker file outside the trees the pipeline
itself writes.** A `templates/` payload, a composition repo's root
`mfe-contract/`, a git-ignored file and the repo-root `tests/acceptance/`
harness tree are never language markers, so an acceptance harness never changes
what a repo is detected as (#976, #1899, #3029, #2930). `detect-stack.sh`'s
`detect_lang` prunes them for every language; a nested
`services/api/tests/acceptance/` or a root `tests/e2e/` still counts.

**The quality toolchain is declared in the same file (#1651).** Beside
`primary:`, bootstrap records a `tools:` block on every path except the IaC path, which records `gate:` instead —
three independent categories, each with its own set:

```yaml
tools:
  static_analysis: sonarcloud   # sonarcloud | sonarqube | none
  vulnerabilities: snyk         # snyk | trivy | none
  code_scanning: codeql         # codeql | none
```

Every `tools:` category accepts `none` (#2121), and a category added later
ships with it: the tool is deliberately deferred, and adding it later is changing
the recorded value and re-running bootstrap. A `none` category contributes no
job or noop, no config file, no `SETUP.md` section, secret, preflight
requirement, setup script or required status context; `SETUP.md` lists it in a
bootstrap-owned `DEFERRED-TOOLS-START`/`END` block instead, rewritten on every
run. On that re-run `development/skills/bootstrap/scripts/refresh-toolchain-files.zsh`
merges the toolchain delta into the quality workflow, its noop, the pre-commit
config and `SETUP.md` already on disk — plus `go-ci.yml` on a sole-Go repo
(`development/skills/bootstrap/scripts/is-sole-go.zsh`), where its Sonar job
lives (#2615) — a three-way merge against the closest render, never a
wholesale overwrite. `none` is never a default but private `code_scanning`'s.
Visibility supplies only the defaults (public → `sonarcloud` / `snyk` /
`codeql`, private → `sonarqube` / `trivy` / `none`); a recorded value wins on
every re-run, as with `primary:` and `gate:`. The resolver and its ordered
validation live in one script, `development/skills/bootstrap/scripts/resolve-tools.zsh`,
which rejects two combinations: a public repo with `static_analysis:
sonarqube` — SonarQube runs on a self-hosted runner, and a public repo never
gets one — and a private repo with `code_scanning: codeql`, since CodeQL on a
private repository needs GitHub Advanced Security, which we could neither run
nor test (#1670). Every other combination is composed per tool (#1670) — the
file-level artifact map in
`development/skills/bootstrap/scripts/toolchain-templates.zsh`, the job-level
one as `render.zsh`'s per-tool block tags, and the runner self-hosted iff
`sonarqube` — and branch protection and the setup preflight take the resolved
toolchain rather than visibility (#1671): `branch-protection.sh` requires the
context set of #1670's D1 rule, and `preflight.sh` checks each resolved tool's
prerequisites. The Step 4.5 setup automation runs one script per tool, each
under its own trigger (#1769); `enable-github-security.sh` is the only one keyed
on visibility, and no Step 4.5 step re-applies branch protection.
`/development:maintenance` does not read `tools:` yet (#1672).

**So is the approval model (#1684).** Bootstrap records `approval: human |
approver` on every path but the composition path, the IaC path included,
resolved by `development/skills/bootstrap/scripts/resolve-approval.zsh`: a
recorded value wins, else `--claude-approver true|false` (→ `approver | human`),
else the default — on a language repo `approver` when both Claude Apps are
registered for the repo's owner (#1683), else `human`. A plugin repo and the IaC
path are human-only: always `human`, a recorded `approver` refused. Before this
the model followed the bootstrapping machine's App registry, so two developers
got different results; recorded, it belongs to the repository. `approval: human`
renders no Approver policy, installs only the writer App
(`install-claude-apps.zsh --writer-only`; on the IaC path Step 4e's offer) and
skips the approve → merge drive. `/development:maintenance` does not read
`approval:` yet. One per-session exception exists, and it records nothing (#2131):
with `CLAUDE_PLUGIN_APPROVER=1` in the environment, the Claude Approver may approve
a claude-plugin repo's bot PRs, as decided by
`development/scripts/approval/plugin-approver-override.zsh` — the one place any
flow is to read that variable, and only a registered and installed Approver App
turns it on. `/development:resolve-issue` and `/development:maintenance` consult
it through that helper, and on `override=on` drive
`/development-claude-plugin:approve`; without the opt-in a plugin repo stays
human-only (epic #2129). No Approver App
is a supported setup, never an error:
not installing the Approver App is the supported way to forbid AI approvals,
and every flow then takes the human path without an error or a warning.

**One rule will replace that model (#3571, #3048).**
The Approver can judge a repo's PRs when its repo type ships an approve skill,
the repo has its Approver policy, and the Approver App is registered for the
repo's owner and installed on the repo.
Otherwise every PR needs a human, and one reason says why.
A repo has its Approver policy when its `.claude/approver-policy.md` exists,
except where the repo type's approve skill ships the policy itself
(claude-plugin today), where it counts as present.
`development/scripts/approval/approver-can-judge.zsh` is the one place a flow asks
(#3660). It reads neither `CLAUDE_PLUGIN_APPROVER` nor a recorded `approval:`
value; an `approval:` line only makes it say that its answer ignores the line. A
missing approve skill, policy or App is a decision, never an error, while a
broken setup is reported with its diagnostic and still means a human.
No flow asks the helper yet: until the later slices of #3048 move them over,
the flows behave as the paragraph above says.

**A repo may also declare scheduled maintenance (#3216).** The optional
`schedule:` key — `true`, or a mapping of `days`, `concerns`, `caps` and
`open_queue_cap`, never a time — is never written by bootstrap; its contract is
*Scheduled maintenance declaration (`schedule:`)*, under the maintenance
pipeline below.

**Mechanism.** The orchestrator reads `.maintenance.yml` and tags each dispatch
via the payload's `dispatch_mode` (`"primary"` | `"auxiliary"`). The language /
topic plugin honors it — *auxiliary* means **delegate with a policy override**
(run the plugin's mechanical fixers, skip its app-grade gates), **not
re-implement** the auxiliary's linting inside the primary. E.g. `development-python`
in auxiliary mode runs `python-ruff-fixer` only — no coverage pre-flight, no
dependency upgrades.

### Why we split

- **Modularity** — A Python-only project doesn't need Swift skills
  loaded into context.
- **Independent versioning** — Bumping Python-tooling pins shouldn't
  trigger a release of the generic plugin.
- **Idiom isolation** — Python idioms drift from Go drift from Swift.
  Keeping them apart prevents "is this rule Python-only?" confusion.
- **Future ecosystem** — Third parties can publish their own
  `development-rust` without forking this repo.

### When NOT to split

A change belongs in `development` (not in any language plugin) when it:

- Operates on repo structure regardless of language (`.gitignore`,
  `dependabot.yml`, `.github/SECURITY.md`).
- Defines policy (Quality Gate thresholds, security severity bars).
- Is cross-cutting tooling (Trivy config, container scanning,
  pre-commit framework setup).
- Is a generic helper (commit message generation, git branch naming).

If you find yourself adding language-specific logic to `development`,
or generic logic to `development-<lang>`, the split is doing its job
by surfacing a category error.

### The `product` plugin — outside the language/topic model

`product` (directory `product/`, #3202) is one of the two plugins in this
marketplace that are not `development*` plugins (`quality`, below, is the
other), and its name says so on purpose. It holds
the product side of the family: what a product is for and who uses it, rather
than how its code is built and kept healthy.

- **What it owns.** The **product charter**, the **persona registry**
  (`personas/v1`, `docs/personas.md` in a target repo), the **rendering** of
  product documents to PDF and ePub, and the **protection scheme**
  ([`protection-scheme/v1`](#protection-scheme-protection-schemev1), #3270), an
  owner's scale a product is assessed against, and the **protection-needs
  assessment** ([`protection-needs/v1`](#protection-needs-protection-needsv1),
  #3271) that rates a product on it. Its own copy of the prose-hash script,
  `product/scripts/prose-hash.zsh`, is byte-identical to
  `development/skills/refine-issue/scripts/story-spec-prose-hash.zsh`, and a
  `cmp` test (`tests/product-plugin.bats`) keeps the two equal.
- **It is neither a language plugin nor a topic plugin.** It ships no gather
  script, no maintenance dispatcher, no resolve profile and no review panel, so
  it fits none of the three categories in the table above. The maintenance
  orchestrator discovers plugins by their gather script, and `product` has
  none, so maintenance discovery never sees it. It takes no part in
  maintenance, review or `/development:resolve-issue`.
- **It stands alone.** `product` must work with `development` not installed:
  no file under `product/` names a path into another plugin's directory.
- **`development` refers to it by command name only** — a `/product:…`
  command, never a path into `product/`. Nothing in `development` may fail
  when `product` is absent: a persona check that points at `product` stays
  advisory.
- **Where a product document lives (#3203).** A product skill finds a product
  document, such as `docs/personas.md`, with one lookup,
  `product/scripts/resolve-product-doc.zsh [--repo <dir>] <relative-path>`, and
  never by a path of its own. The repo's own file wins. Otherwise the
  submodules declared in `.gitmodules` are tried in file order, and the first
  one holding the file at the same relative path wins. There is no
  configuration. It prints `<absolute path>` TAB `<origin>`, where the origin is
  `own` or `linked:<submodule path>`, and exits 0 found, 2 usage, 3 not found,
  or 4 when a declared submodule that is not initialised (a missing or empty
  directory) comes before any hit, since that submodule might hold the file;
  its stderr then names the submodule and the `git submodule update --init`
  line. A path under a declared submodule's mount is never the repo's own;
  when no submodule holds it at the same relative path, the lookup exits 5
  and its stderr names the submodule and the path inside it. Exit 1 is an
  internal failure: git missing, or a `.gitmodules` git cannot read.
  `/product:define-personas` stops without writing when the registry is
  `linked:…` or the lookup exits 5, and names where it lives.
- **The development-side persona readers use the development copy (#3352).**
  `story-readiness` and `issue-refiner` find the registry with
  `development/scripts/reference-docs/resolve-reference-doc.zsh`, the
  development copy of this lookup, never with the script above: no file under
  `development/` names a path into `product/`. What each of its outcomes means
  to them is stated in the *Persona registry contract*.
- **How a product document is rendered (#3204).** One script,
  `product/scripts/render-document.zsh [--title <text>] [--appendix <path>]... <document.md>`,
  turns a product document into `<basename>.pdf` (pandoc with Typst as its
  engine, `product/templates/house.typ`) and `<basename>.epub` (pandoc,
  `product/templates/house.css`), always both or neither, in
  `<repo-root>/dist/product/`, and prints both absolute paths, the PDF first.
  The repo root is the git work tree holding the document, or the current
  directory outside git. Both files are built in a scratch directory and moved
  in only when both succeeded. Title and appendices come from the document's
  machine block (`title`, `appendices` as repo-relative paths) when it has
  them; the flags serve a document with none, such as the persona registry, and
  giving one the block already supplies is exit 2, as is a machine block that
  is not valid JSON. One pandoc filter, `product/templates/product-doc.lua`,
  drops the machine block (the `<details>` holding it; any other `<details>`
  keeps its content) and every HTML comment, the `charter:prose:*` and
  `personas:prose:*` sentinels included; appends the appendices after the main document; turns a
  link into the main document or an appendix into an internal link, and a link
  to any other repo file into an absolute URL on the remote (plain text without
  one) that always shows the file's repo-relative path. **Callouts are marked as
  GitHub alerts** — a blockquote opening `> [!NOTE]`, `[!TIP]`, `[!IMPORTANT]`,
  `[!WARNING]` or `[!CAUTION]` — which github.com renders natively and both
  outputs render as a styled callout; a section headed `Summary` ends on its own
  page. The repo name is the remote's last path segment, else the main work
  tree's directory name. The PDF's cover shows the title, the repo name, the
  date and a version line (the newest direction change's id, when the block
  has one, then the commit's short SHA), and **DRAFT** when the document or an appendix has
  uncommitted changes; every page's footer carries the short SHA and commit
  date, or `uncommitted` outside git. There are no styling options: A4, and
  Typst's built-in fonts only (the render passes `--ignore-system-fonts`), so
  macOS and CI produce the same pages. Exits: 0 rendered; 1 internal failure;
  2 usage; 3 pandoc or Typst missing or older than the script's `MIN_PANDOC` /
  `MIN_TYPST`, with stderr ending on the line `brew install pandoc typst` and
  nothing written; exit 4 for a `mermaid` block, stderr naming file and line,
  nothing written; exit 5 when the toolchain fails, its stderr passed through
  and an earlier output left untouched. `/product:define-personas` renders the
  registry after its write.
- **How a charter is written (#3207).** `/product:define-charter` finds
  `docs/product/charter.md` with the lookup: its own file means update mode,
  exit 3 means create mode, and a charter that is `linked:…`, or a lookup that
  exits 4 or 5, stops the skill without a write, naming where the charter
  lives. On the human's approval it writes the charter, then runs
  `validate-charter.zsh`, then `render-document.zsh`; a failure of either is
  reported with its output and never as success. It does not commit or push.
- **How an assessment is written (#3273).** `/product:assess-protection-needs`
  finds `docs/product/protection-needs.md` with the lookup as the charter skill
  finds the charter: its own file means update mode, exit 3 means create mode,
  and an assessment that is `linked:…` stops the skill without a write, naming
  the repository to run it in. It stops, naming the reason, when no scheme is
  found, when `validate-protection-scheme.zsh` rejects the scheme, and when a
  linked repository is not initialised. It writes nothing while the
  `protection-assessor` agent lists anything as unconfirmed, and before the
  first write into a public repository it asks the human for explicit
  confirmation, since an assessment holds damage scenarios. When it cannot
  read the repository's visibility, it asks the human whether the repository
  is public: on an answer of public, or of not knowing, it takes that explicit
  confirmation, and on an answer of private it writes with no further
  confirmation. On the human's approval it writes the assessment, then
  runs `validate-protection-needs.zsh`, then `render-document.zsh`. It does
  not commit or push.
- **No charter, no guessing.** Every product skill that needs the charter
  finds it with the lookup, and when the lookup finds none it offers to run
  `/product:define-charter` then and there — or, in a repo that links a shared
  docs repository, names that repository as the place to run it — and does not
  proceed on an assumed direction. A lookup stopped by an uninitialised
  submodule (exit 4) is relayed with its init line, never read as no charter.
- **Old provenance stays valid.** A `personas/v1` block whose
  `provenance.generated_by` names `/development:define-personas` stays valid.
  The string is informational, and no validator may reject the old value.

### The `quality` plugin — reads requirements, never implementation code

`quality` (directory `quality/`, epic #3830) is the third part of the family,
beside `product` and `development`. It owns the tests that decide whether a
story's outside behaviour is right, and it is kept apart from the part that
writes the code those tests check.

- **Its one rule.** **A `quality` skill or agent takes documents that describe
  behaviour from outside as its input, and never implementation code.** A
  diff, a commit log, a source path or an implementing session's plan is not
  an input either.
- **What it owns.** The seal on a repo's acceptance tests
  ([`acceptance-seal/v1`](#acceptance-seal-contract-acceptance-sealv1), #3831):
  the manifest `tests/acceptance/SEALED.json` and
  `quality/scripts/acceptance-seal.zsh`, the manifest's only writer and its
  checker. The requirements bundle
  ([`requirements-bundle/v1`](#requirements-bundle-contract-requirements-bundlev1), #3832):
  `quality/scripts/build-bundle.zsh`, which assembles the only input its agent
  gets. The agent `quality:acceptance-author` (#3833), which writes a story's
  acceptance tests from that bundle, its verdict
  ([`acceptance-author/v1`](#acceptance-author-verdict-acceptance-authorv1)) and
  the dispute
  ([`acceptance-dispute/v1`](#acceptance-dispute-acceptance-disputev1)) by which
  anyone else says a sealed test is wrong or broken.
- **It is neither a language plugin nor a topic plugin.** It ships no gather
  script, no maintenance dispatcher, no resolve profile and no review panel,
  so maintenance discovery never sees it and it fits none of the three
  categories in the table above.

### Linked reference documents

A repo can link the reference documents it is built against, such as a target
architecture or a styleguide, from a docs repository its owner controls (#3198).
The `development` side finds one in two steps (#3351).

- **The lookup.** A `development` script finds a reference document by the
  lookup rule stated in [The `product` plugin](#the-product-plugin--outside-the-languagetopic-model),
  and the rule is not restated here. `development` may not name a path into
  `product/`, so it carries its own copy of the lookup,
  `development/scripts/reference-docs/resolve-product-doc.zsh`, byte-identical
  to the product one; a `cmp` test (`tests/development-resolve-reference-doc.bats`)
  keeps the two equal.
- **The pinned version.** The pinned version of a linked document is the commit the superproject records:
  the gitlink that `HEAD` holds for the submodule the document came from, never
  whatever happens to be checked out there. Only commits are compared: a
  document edited in place or untracked in the submodule's checkout is not
  detected, and `pinned_commit` then names the checkout's commit, not those
  bytes.
- **The marker.** A linked repository is marked in `.gitmodules` by the key `reference-docs = true` on its
  submodule's entry. The lookup reads every declared submodule and ignores the
  key; it tells maintenance which pins are its to move, so a code submodule
  is never touched. The docs gather reads the key to report a pin behind its
  newest version tag ([The `linked_docs_pin` maintenance source](#the-linked_docs_pin-maintenance-source-3356)),
  and the docs dispatcher routes that finding to `docs-pin-mover`, which moves the pin by PR (#3357).
- **The interface.** `development/scripts/reference-docs/resolve-reference-doc.zsh [--repo-dir <dir>] <relative-path>`
  prints one JSON object: `path` (absolute), `origin` (`own` or `linked`),
  `submodule` and `pinned_commit`, both null for the repo's own file and, for a
  linked one, the submodule's path and the full SHA of its gitlink in `HEAD`.
  It exits 0 found, 2 usage, 3 not found, 4 a declared submodule is not
  initialised, 5 the path lies under a submodule's mount, 6 the submodule
  holding the file is checked out at a commit other than the pinned one, and 1
  on an internal failure, which includes a linked hit whose gitlink is not
  committed yet, since it has no pinned version. Exits 2 to 6 print nothing on
  stdout. Exits 4 and 6 name the `git submodule update --init` line on stderr;
  exit 6 says so instead when a different pin is staged but not committed.

### Target architecture contract (`target-architecture/v1`)

A **target architecture** states the shape a product's systems are meant to
have, as clauses a decision can cite, with a dated change log of how that
shape moved (#3353). It lives at `docs/architecture/target-architecture.md`,
found by the lookup above, so it may be the repo's own file or one in a linked
docs repository. The `development` plugin owns it:
`development/scripts/reference-docs/validate-target-architecture.zsh` checks
it.

**This one entry file is the only layout the contract reads.** An existing
target architecture or an API styleguide is made citeable through `ref`
clauses that point at its existing pages. Nothing is rewritten, and the
contract reads no other existing layout.

**The file.** The same two-layer shape as the persona registry and the product
charter. The prose is human-authoritative and sits between
`<!-- target-architecture:prose:start -->` and
`<!-- target-architecture:prose:end -->`; the contract fixes no prose
heading. It is followed by a collapsed `<details>` block holding one fenced
`json` object, the generated mirror. Provenance is the persona contract's
mechanism, unchanged: `provenance.prose_sha256` hashes the bytes between the
two sentinels, normalised and compared exactly as
[Provenance and staleness detection](#provenance-and-staleness-detection)
states for `personas/v1`. This section does not restate it.

**The block** carries `schema` (`"target-architecture/v1"`), `provenance`
(`generated_by`, `generated_at`, `prose_sha256`, as for `personas/v1`),
`clauses[]` and `changes[]`.

- **A clause** has `id` (`TA-<n>`), `area` (a non-empty string naming the part
  of the system it governs), `status` (`active` or `retired`) and exactly one
  of `statement` (a string) or `ref` (`{ "path", "anchor", "title" }`: a page
  of the file's own repository, where the clause is already stated, and the
  link's title).
- **A change** has `id` (`TC-<yyyy>-<mm>-<n>`, the year and month of its
  `date`), `date` (an ISO calendar date, `YYYY-MM-DD`), `from`, `to` and
  `rationale` (each a non-empty string; a change that introduces a clause says
  in `from` that nothing held before), `affects[]` (the ids of the clauses it
  introduced, changed or retired) and `evidence[]` (issue or PR references;
  may be empty).

An invented example: a ferry-booking product with three clauses and one change
that retires one of them. TA-3 shows how a page such as an API styleguide
becomes citeable: it is a `ref` clause pointing at the page that already
exists (`prose_sha256` is an illustrative digest):

```json
{
  "schema": "target-architecture/v1",
  "provenance": {
    "generated_by": "hand-written",
    "generated_at": "2026-11-20T09:00:00Z",
    "prose_sha256": "9b2e4c6a8d0f1e3c5a7b9d1f3e5c7a9b2d4f6e8c0a1b3d5f7e9c2a4b6d8f0e1c"
  },
  "clauses": [
    { "id": "TA-1", "area": "services", "status": "active",
      "statement": "Booking and boarding are separate services that talk only through the booking API." },
    { "id": "TA-2", "area": "data", "status": "retired",
      "statement": "Every service shares the one ticketing database." },
    { "id": "TA-3", "area": "api", "status": "active",
      "ref": { "path": "docs/api-styleguide.md", "anchor": "resource-naming", "title": "API styleguide" } }
  ],
  "changes": [
    { "id": "TC-2026-11-1", "date": "2026-11-20",
      "from": "Every service shares the one ticketing database.",
      "to": "Each service owns its own database.",
      "rationale": "A shared schema made every release wait on the others.",
      "affects": ["TA-2"], "evidence": ["#42"] }
  ]
}
```

**The rules.**

- **A clause is never deleted.** A clause that no longer holds becomes
  `retired`, and a change records its retirement by naming it in `affects`.
- **An id is unique in the file, and never reused or renumbered.**
- Every id in `affects` names a clause of the file.
- A `ref` path is a file of the target architecture's own repository. A path
  found only in a linked submodule does not count. The `ref` anchor is not
  checked.

**The validator.** `validate-target-architecture.zsh <file>` checks one file.
It exits 0 on a valid file, printing `target-architecture: valid`, and 1 on an
invalid one, with one stderr line `target-architecture: <rule>: <detail>` for
every violation, not only the first. It exits 2 on a usage error or an
unreadable file; a missing `jq` and a lookup that fails internally exit 2 too,
since neither is a verdict on the file. The prose hash is the refine-issue
skill's `story-spec-prose-hash.zsh`. The repo is the git work tree holding the
file, or the current directory outside git. The rules:

| Rule | A violation |
| --- | --- |
| `schema` | the layout or the block's shape breaks the contract: sentinels, the `<details>` block, a field's type, a clause's `area` or `status` |
| `bad-id-shape` | a clause id that is not `TA-<n>`, or a change id that is not `TC-<yyyy>-<mm>-<n>` |
| `duplicate-id` | an id used more than once |
| `statement-and-ref` | a clause with both |
| `neither-statement-nor-ref` | a clause with neither |
| `retired-unnamed` | a retired clause no change names in `affects` |
| `unresolved-affects` | an `affects` id the file does not have |
| `ref-missing` | a `ref` path that is not a file of the repo |
| `bad-date` | a change whose `date` is not a calendar date, or not in the month its id names |
| `stale-prose` | `provenance.prose_sha256` does not match the prose |

**The validator checks a single file, so it cannot see an active clause
reworded in place, a clause deleted, an id renumbered or reused, or a retired
clause named only by the change that introduced it.** Catching
those means comparing the file with its earlier versions, which is a different
tool. Until one exists, they are left to the change itself: whoever changes a
clause's meaning adds a change, and the human who approves the PR reads the
diff for every one of them.

## Polyrepo, contracts, and the cross-repo big picture

The plugin family is *about* a single repo at a time — bootstrap runs in
one repo, maintenance runs in one repo. But the **projects those plugins
serve are not single-repo systems.** The default project shape we design
for is:

- Many small repos, each producing a deployable artifact (microservice,
  micro-UI, library, design-system package, CLI tool).
- Each repo deployable **independently** — no coordinated-release
  requirements between repos.
- Each producer-consumer pair held together by a **stable contract**, so
  the producer can roll forward without breaking the consumer and vice
  versa.
- Different teams owning different repos (often a frontend team vs. a
  backend team; sometimes per-service teams).
- Shared libraries and a shared UI/UX design system, each in their own
  published-package repos consumed across many projects.

This is a deliberate architectural choice, not a default. A repo design
that *forces* coordinated releases across producer + consumer is, by our
standard, **not stable**. Backward-compatible evolution is the criterion;
polyrepo is the shape that makes the criterion enforceable per-repo.

Monorepo projects still work — `development:maintenance` already dispatches
to multiple language and topic plugins in parallel, so a polyglot
monorepo bootstraps and maintains identically to a polyrepo from the
plugin family's point of view. The architecture is monorepo-tolerant; the
*default design we optimize for* is polyrepo.

### API contracts are first-class published artifacts

Every repo that exposes an outward-facing surface treats its contract as
a **published artifact**, not an implementation detail to be inferred from
the code. "Outward-facing surface" is broad and the bootstrap detection
must recognise every form of it:

- **REST APIs** (OpenAPI / Swagger).
- **gRPC and Protobuf services**.
- **GraphQL schemas**.
- **AsyncAPI / event-driven message schemas** (Avro, JSON Schema, Protobuf
  in a registry).
- **CLI tools** — flags, subcommands, exit codes, output formats. The
  `--help` snapshot is the contract.
- **Library public exports** — any function, class, type, or constant
  exported from a published package. Per language: TypeScript declaration
  files, Python `__all__` + type stubs, Java public classes, Go exported
  identifiers, Rust `pub` items, Swift `public` declarations.
- **Environment-variable contracts** — required env vars, their formats,
  their defaults.
- **Config-file schemas** — anything a user writes to configure the
  program.
- **Webhook payload shapes** — outgoing event bodies the consumer parses.
- **Queue / topic message formats** — every shape this repo publishes to
  a shared bus.
- **MCP tool signatures** — for repos exposing MCP servers, the tool
  argument schemas.
- **Database views / stored procedures** when the repo shares state with
  other services through a database (anti-pattern but real).

Any of those that the bootstrap detection finds in a repo becomes a
tracked contract artifact.

### Contracts are prominent, not buried

The contract must be **readable by a downstream consumer (human or
Claude) without reading the whole producer repo.** Concretely, every
producer repo gets:

- A top-level **`contracts/`** (or `api/`) directory holding the
  authoritative artifacts. Generated artifacts are committed, not built
  on demand — consumers and grep can read them directly.
- A top-level **`CONTRACTS.md`** that names every exposed surface, links
  to its artifact, records the surface type (REST, gRPC, library export,
  CLI, …), describes the compatibility policy (semver for libraries,
  URL-path versioning for REST, etc.), and best-effort lists known
  consumers.

These exist because the central question for any consumer working in a
sibling repo is: *what can I rely on from this producer?* The answer
should be `cat CONTRACTS.md` + reading the linked artifact, never "clone
the whole repo and read its code." This is the seam that makes polyrepo
work — without it, every cross-repo task degrades into a full-repo read.

### Backward compatibility is enforced mechanically, not by policy text

Policy text in `CONTRACTS.md` describes the intent; the **enforcement is
in CI** and runs on every PR that touches a contract artifact. The
detector is matched to the surface type:

| Surface | Detector |
| --- | --- |
| REST / OpenAPI | `oasdiff` / `openapi-diff` |
| gRPC / Protobuf | `buf breaking` |
| GraphQL | `graphql-inspector` |
| AsyncAPI / event schemas | `asyncapi-diff` or schema-registry diff |
| CLI parameters | `--help` snapshot diff |
| Library exports (TS) | `api-extractor` |
| Library exports (Python) | `griffe` + `python-semver-check` |
| Library exports (Java) | `revapi` or `japicmp` |
| Library exports (Go) | `gorelease` |
| Library exports (Rust) | `cargo-semver-checks` |
| Library exports (Swift) | `swift-api-digester` |
| Env-var schemas, config schemas, webhook payloads | JSON Schema diff |
| MCP tool signatures | JSON Schema diff against the tool definitions |

A breaking change in any contract artifact fails the build **unless** the
PR carries a deliberate signal that the break is intentional and the
version bump matches (`feat!:` / `BREAKING CHANGE:` for libraries, major
version increment for the package, URL-path or header version bump for
REST).

The Approver's per-language policy template ships an *API stability*
criterion that reads the same detector output, so a breaking change
without the right signal is automatic `REQUEST_CHANGES` — not a separate
judgement call, just the mechanical gate raised to a review verdict.

The full bootstrap-and-Approver scope for this is tracked in
[#174](https://github.com/timo-jakob/timos-claude-code-plugins/issues/174),
now **superseded by epic
[#684](https://github.com/timo-jakob/timos-claude-code-plugins/issues/684)**
(see the contract-lifecycle section below) — no residual #174 scope remains.

### API contract lifecycle — the versioned spec artifact (epic #684)

For REST/OpenAPI surfaces the contract is not merely *diffed* for breakage — it
is **published as a versioned artifact** and its whole lifecycle is mechanical.
Design:
[`docs/superpowers/specs/2026-07-10-webui-plugin-family-design.md`](docs/superpowers/specs/2026-07-10-webui-plugin-family-design.md)
§3 (contract flow) and §4 (versioning, multi-major serving, deprecation). The
model, and the children of #684 that deliver each piece:

- **Per-major `contracts/` layout, dual publication (#692, #706).** The producer
  owns `contracts/vN/openapi.yaml` — one directory per live major, the single
  source of truth. Each major is published as an **npm spec package** (the
  machine channel: consumers pin it in `package.json` and Renovate bumps it, so
  drift is structurally impossible, not policed) and, optionally, to an
  **APIM developer portal** with rendered docs (the governance channel, #706).
  A repo without an `apim/` directory gets the full drift guarantee from the npm
  channel alone. Bootstrap installs the layout, the publish workflow, and the
  **exact-pin `.spectral.yaml` shim** when it detects an OpenAPI surface (#692
  seeded a replaceable local starter; #689 retired it — the shim carries no rules
  of its own, so enforcement lives in one published artifact rather than N
  drifting copies).
- **The org styleguide ruleset is a PUBLISHED ARTIFACT, versioned on its own
  line (#689).** `styleguide/spectral/ruleset.yaml` lives at the repo root, not
  under `development/skills/bootstrap/templates/`, because it is *fetched by* a
  bootstrapped repo at lint time rather than *rendered into* one. It is
  published by cutting a **`styleguide-vX.Y.Z`** git tag (slash-free: jsDelivr
  reads the segment after `@` as the version) and served over the jsDelivr `gh`
  path; a consumer's `.spectral.yaml` is a thin shim that `extends` one **exact**
  pinned URL. Three rules that are easy to get wrong:
  **(1)** the `styleguide-v*` namespace is deliberately independent of
  `development/plugin.json` / `.claude-plugin/marketplace.json` — the two version
  lines never track each other, so a ruleset change is not a plugin bump and vice
  versa; **(2)** a published tag is **never** re-pointed or deleted, only
  superseded, because jsDelivr caches by tag and re-pointing would hand different
  repos different rules under one version string with no PR anywhere to notice;
  **(3)** an unfetchable pin fails `contracts-lint` **loudly** — there is no
  offline fallback, vendored copy or opt-out flag, since a lint that degraded to
  "no rules loaded, 0 problems" would report success while enforcing nothing.
  `contracts-lint` applies the ruleset to `contracts/ops/vN/openapi.yaml` as well
  as `contracts/vN/`, so an org rule must be true of the shared ops fragment.
- **Strict semver, the version triangle (#693).** `info.version`, the npm
  package version, and the URL major in `servers:` (`/v2/`) must agree; `oasdiff`
  classifies every spec diff (breaking / additive / editorial) and the build
  fails unless the bump matches. A breaking change is never an in-place edit — a
  new major is published alongside and the old major gets a sunset date.
- **Multiple live majors via an in-service anti-corruption adapter (#694).** The
  service natively implements only the newest major; each older supported major
  is served by an adapter that translates old-shape requests onto the new domain
  and back. The impl-matches-spec drift gate runs **per live major**.
- **Deprecation lifecycle: active → deprecated (sunset) → retired
  (#695/#707/#708).** `deprecated: true` + `x-sunset: <date>` in the spec (a
  versioned contract change); `Deprecation` (RFC 9745) + `Sunset` (RFC 8594)
  headers — **declared in the spec** on the newest major, where the org
  styleguide's `org-deprecation-sunset-headers` lints them at `error` (#944),
  and runtime-only on a frozen major, where the freeze wins because adding them
  is an additive change `check-contracts-semver.sh` rejects; the consumer client
  generator maps `deprecated: true` to
  TypeScript `@deprecated` so ESLint warns at every call site; a maintenance
  finding fires when a major is served past its sunset, and retirement deletes
  the adapter + spec and the gateway returns 410.

### Standardized operations surface + OpenTelemetry-only instrumentation (#688)

Every backend service that exposes an **HTTP surface** carries one
**org-standard ops surface** — `/info`, `/health`, `/metrics`, defined as a
shared, versioned OpenAPI fragment (`contracts/ops/vN/openapi.yaml`; v2 is current, #1330) so
"standardised" is testable, not aspirational. Bootstrap installs it **alongside
the contracts machinery** (the fragment + checker whenever an API surface is
detected; the `ops-conformance` CI job additionally gated on a Dockerfile). A
purely gRPC-internal service with no HTTP surface has no ops fragment to conform
to, and `spring-config-advisor`'s conforms-to-ops-api check is scoped
accordingly — it never flags a repo that ships no ops fragment. Design:
[`docs/superpowers/specs/2026-07-10-webui-plugin-family-design.md`](docs/superpowers/specs/2026-07-10-webui-plugin-family-design.md)
§5.

- **The fragment is a contract artifact** — `/info` (build + the served API
  majors with lifecycle state and, once deprecated, a sunset date, making the
  #684 deprecation machinery observable), `/health` (human-facing aggregate),
  **`/health/live` (K8s liveness — process only) and `/health/ready` (K8s
  readiness — dependencies) as distinct probes** (a single endpoint can't drive
  both without the liveness-checks-dependencies restart-storm anti-pattern), and
  `/metrics` (Prometheus/OpenMetrics exposition). It rides the same machinery as
  the business contract: `contracts-lint` (Spectral) and `contracts-semver`
  (oasdiff) discover `contracts/ops/v[0-9]*/openapi.yaml`, so a breaking change
  to the ops surface is a new ops major, never an in-place edit.
- **Ops major v2 — RFC 9457 error bodies (#1330).** The two probes' `503`s return
  `application/problem+json` (RFC 9457) instead of the v1 `{"status":"down"}`
  envelope, because RFC 9457's `status` is the HTTP code as an **integer** and
  collides head-on with the health envelope's `"ok"`/`"down"` string. The health
  string is **dropped** from the 503 — 503 already says "down" — and the diagnosis
  rides in a `components` extension member byte-identical to the map `/health`
  serves. Readiness carries it; **liveness carries none**, being dependency-free
  by contract. `v1` stays frozen and unedited beside `v2`, per the rule above.
  Two consequences worth stating, because both are easy to get wrong:
  **(1)** the `Problem` / `ReadinessProblem` schemas declare their four members
  **inline** rather than composing with `allOf` — measured, an `allOf` composition
  still fails `org-problem-json-errors`, because the rule reads the resolved
  schema's own top-level `required` and a composition has none;
  **(2)** `contracts-lint` lints only the **newest major per contract family**
  (both `contracts/vN` and `contracts/ops/vN`). A frozen major is immutable, so
  linting it against a ruleset cut after it froze can only produce red nobody is
  permitted to fix. The corollary is a real trap: a repo that never adopts a newer
  major keeps the old one as its newest and **is** still linted, so migrating is
  mandatory and manual — see
  [Adopt the ops surface](https://timo-jakob.github.io/timos-claude-code-plugins/how-to/adopt-the-ops-surface/).
- **The surface is internal, on a management port.** It is served on a separate
  **management port** (not the public app port), and `/info` is minimal by
  contract (build + API lifecycle only — never framework/server/OS versions), so
  build data is unreachable externally without per-endpoint auth. Enforcing the
  boundary — a `NetworkPolicy` restricting the management port to the kubelet +
  monitoring namespace, a `Service` exposing only the app port, and the probe
  wiring — is the **deployment layer's** job (the composition repo, #687/#719/
  #720): the service provides the seam, the platform draws the boundary. Ops
  endpoints are never published as APIM products.
- **Conformance is mechanical.** `scripts/check-ops-conformance.zsh` curls a
  running service's management base URL and validates the endpoints against the
  fragment's shapes (including the deprecated-major-needs-sunset rule); bootstrap
  wires it as a standalone `ops-conformance` CI job (independent of epic #704's
  rest harness).
- **Instrumentation is OpenTelemetry-only.** The org-wide rule: instrument with
  the **OTel SDK + OTel semantic conventions, exclusively** — one vocabulary
  across every language, covering traces and metrics without a second system.
  **OTLP push to a collector is the primary pipeline**; the `/metrics` pull
  endpoint is a **mandatory compatibility surface** served by the same SDK's
  Prometheus exporter (a config flag, not a second metrics system) — it stays
  curl-able so conformance and smoke checks need no collector, local dev needs
  no collector, and Kubernetes scraping still works. Per the language-first
  principle, Spring gets the surface via Actuator/Micrometer (Micrometer maps to
  OTel semantic conventions) — `spring-config-advisor` gains a conforms-to-ops-api
  check — and every other language plugin owns its canonical implementation of
  the same fragment (Python, Java-non-Spring, **Go (#1192)**, **Node (#936)** and
  **Swift (#937)** are the blessed non-Spring references — with Swift landed,
  every language the family scaffolds a service in now has one). **Go, Node and
  Swift all shipped at the v1.1 shape from the start** — the `components` seam and
  the hard/soft readiness hinge behind an interface (a protocol, in Swift's case),
  with no breaker library on the import path — rather than reworking the handler
  later as #1142 and #1143 each had to. Two Go-specific facts are load-bearing there: the surface is a **single
  mux** (unlike Java, whose Prometheus exporter runs its own server and forces a
  `/metrics` reverse-proxy hop), and the routes are **`http.ServeMux` method
  patterns**, whose grammar the standard library gates on the module's **`go`
  directive** — a service still declaring `go 1.21` compiles the payload cleanly
  and then 404s every ops endpoint, so bootstrap raises the directive rather than
  installing a surface that answers 404. **Node follows Go's single-listener
  shape**, not Java's: its Prometheus exporter is constructed with
  `preventServerStart` and mounted on the management server, so one `node:http`
  server answers all five endpoints and no second port is bound. Its HTTP layer
  is `node:http` with **no web framework**, so the payload drops into an Express,
  a Fastify or a framework-less service alike. **Two payloads fail closed on
  `/info`'s build metadata rather than serving a placeholder**, and they differ in
  how far they take it. Node stamps no VCS revision into a build, so
  `build.git_sha` has **no fallback at all** and an unset `$GIT_SHA` fails the
  service at startup — a confidently-wrong commit in the ops surface is worse
  than a service that refuses to boot (Node's `build.version` still falls back, to
  `$BUILD_VERSION` then the service's own `package.json` version, because that
  one *is* truthful). **Swift (#937) fails closed on both**: neither
  `$BUILD_VERSION` nor `$GIT_SHA` has a fallback, and an unset one throws before
  the listener binds. Python, Java and Go fall back to `"unknown"`.

### Resilience policy + dependency health (#964, #965)

A service depends on things it does not control. Two gaps, and they are two
halves of one story: **observability** (report own health, each direct
upstream's, and the aggregate) and **resilience** (losing a dependency must
never make the service unresponsive). The unifying idea: **the circuit breaker
keeps you serving; the dependency-health surface tells you what's degraded** —
an open breaker *is* a **down** dependency, and a service still serving despite
one *is* a degraded service. (Breaker → dependency status is exact: closed =
`up`, half-open = `degraded`, open = `down`.) Design:
[`docs/superpowers/specs/2026-07-23-resilience-dependency-health-design.md`](docs/superpowers/specs/2026-07-23-resilience-dependency-health-design.md).

- **The six mandates.** Every outbound dependency call MUST have: a
  **timeout**; a **circuit breaker** (one per dependency — the unit `/health`
  reports); **bounded retry + jittered backoff** (never an unbounded or tight
  retry loop, which turns a blip into a stampede); a **registered fallback**;
  **background reconnect** (an open breaker probes, and full function resumes
  with no deploy); and **stay-stable** (a lost dependency fast-fails through the
  open breaker — it never exhausts threads/connections, hangs the event loop, or
  crashes the process). The plugin enforces that a fallback is *wired*, never
  what it returns — structure, not business logic.
- **Health is read passively from breaker state, and only one hop out.** A
  service never probes a dependency on a schedule and **never transitively calls
  a downstream's `/health`** — that is the cascading health-check-storm
  anti-pattern, where one slow leaf hangs every ancestor's health check. Real
  traffic (or the breaker's own probe) already moves the breaker, so reading it
  costs nothing. Each service reports one hop; the observability layer assembles
  the graph.
- **Hard vs soft is the readiness hinge.** Each dependency is declared **hard**
  (nothing works without it — its loss **fails `/health/ready`** so Kubernetes
  sheds traffic) or **soft** (degraded operation is possible — its loss never
  fails readiness; the breaker opens, the pod stays ready, and `/health` reports
  it degraded). This single classification resolves the tension between naive
  readiness (shed traffic on any dependency loss) and resilience (stay up and
  degrade). **Liveness is never a function of a dependency** — that is the
  restart-storm anti-pattern #688 already split away from; mandate 6 is what
  keeps the process alive when a dependency dies.
- **The contract extension is additive — ops-api v1 → v1.1.** `/health` gains an
  optional `components` map (per-dependency `status`, `kind`, `breaker`,
  `since`) and a `degraded` aggregate; `check-ops-conformance.zsh` validates the
  shape when present and rejects an aggregate that **under-reports** its
  components (a hard dependency down while the aggregate still claims to serve).
  The components set a **floor**, not an equality — over-reporting is legal, so
  a service may be `degraded` for an internal reason no dependency models — and
  a `down` aggregate **fails conformance outright**, because the check asserts a
  *serving* service: `down` is a legitimate runtime state, not one the
  conformance job can pass in. `/health` itself always answers **200** while the
  process can respond (the verdict is in the body); 503 is the two probes'
  vocabulary, not the human-facing aggregate's. **All five blessed non-Spring
  ops-api templates implement this**, by two different routes: Java (#1142) and
  Python (#1143) were each *reworked* by the slice that had to teach the same
  handler to report `components` — together closing #1139, where both had aliased
  `/health` to the readiness handler and answered 503 when readiness failed —
  while Go (#1192), Node (#936) and Swift (#937) shipped at the v1.1 shape from the
  start and so never had the defect to fix. The v1.0 checker had always
  rejected that (it has always required HTTP 200 on `/health`), but a healthy
  service conforms either way, so the divergence only surfaced during an outage.
  Populating `components` from breaker state is the per-language slice (#967).
  Two encoding constraints are load-bearing, both empirically pinned by the
  repo's own gate: the healthy aggregate stays **`ok`** (renaming it to `up`
  would break every v1.0 consumer), and the widened states are declared
  **`x-extensible-enum`** rather than `enum`, because oasdiff classifies
  `response-property-enum-value-added` as breaking — a plain `enum` widening
  would have forced an ops **major** for a semantically additive change.
- **Realized per language, enforced two ways.** The policy and contract are
  central and language-agnostic (#965). The **review dimension** (#966) is
  shipped and catches violations on new diffs. The per-language scaffolding is
  #967's six children, of which **Spring (#1141), non-Spring Java (#1142),
  Python (#1143), Go (#1144), Node (#1145) and Swift (#1146) have landed** — all
  six — see below. A
  **maintenance advisor** will catch the same defect classes on the back
  catalogue (#968) and is **not yet built** — until it lands, the pattern is
  enforced on new diffs only.
- **The Spring realization is resilience4j (#1141).** One blessed library per
  language, and for Spring Boot it is
  `io.github.resilience4j:resilience4j-spring-boot4`, pinned directly rather than
  through `resilience4j-bom` (which still manages only the Boot 3 starter).
  **Spring Cloud Circuit Breaker is deliberately rejected**: its
  `CircuitBreakerFactory` exists to make the breaker library swappable — a
  portability layer that contradicts one-blessed-library — and it hides the
  registry the `/health` binding must read. The bootstrap payload
  (`templates/languages/spring/resilience/`) ships the six-mandate client shape,
  a `resilience.dependencies` hard/soft declaration, and an **Actuator
  `@Endpoint`** serving `/health`, `/health/live` and `/health/ready` from breaker
  state. It serves those three paths **instead of Actuator's health endpoint**,
  which cannot express the contract (it spells states `UP`/`DOWN` and nests custom
  fields under `details`, whereas ops-api needs `{status, kind, breaker, since}`
  at the component root). **An `@Endpoint` rather than a `@RestController`, for a
  structural reason**: the management port is served by a *child* application
  context whose MVC stack is deliberately minimal — a `DispatcherServlet` plus a
  `CompositeHandlerMapping` over the `HandlerMapping` beans present, with no
  `RequestMappingHandlerMapping` — so a controller registered there is never
  mapped at all, while one in the main context is mapped on the **public app
  port**, publishing the dependency graph. (`@RestControllerEndpoint`, the old
  bridge, has been deprecated for removal since Boot 3.3.) The endpoint's id is
  `opshealth`, since Actuator's own `HealthEndpoint` bean would otherwise collide
  on the id, and `management.endpoints.web.path-mapping` puts it at `/health`; the
  exposure list therefore carries `info,prometheus,opshealth` and not `health`.
  Actuator still supplies `/info`, `/metrics` (given
  `micrometer-registry-prometheus`, which the starter does **not** bring and the
  payload therefore declares — without it Boot never auto-configures the
  `prometheus` endpoint and `/metrics` 404s), and the `ApplicationAvailability`
  state readiness is built on, so startup and graceful-shutdown behaviour stays
  Spring's own. The payload covers the **health** third of the surface only:
  `/info` still needs build-info plus a custom `InfoContributor` for the
  served-majors table, which `check-ops-conformance.zsh` enforces. Two wiring rules are
  load-bearing because breaking them fails **silently**: `fallbackMethod` goes on
  `@Retry`, not `@CircuitBreaker` (resilience4j makes Retry the outer aspect, so
  a fallback on the breaker converts the failure to a success before Retry ever
  sees it and the call is never retried), and `CallNotPermittedException` must be
  in the retry's `ignore-exceptions` (else an open breaker's fast-fail is itself
  retried through the full backoff schedule).
- **The non-Spring Java realization is also resilience4j (#1142)** — the same
  blessed library, applied differently. Without Spring there is no AOP to weave
  `@CircuitBreaker`/`@Retry`, so the payload
  (`templates/languages/java/resilience/`) decorates **programmatically**:
  `DependencyCatalog` owns the declared dependencies, one breaker and one retry
  each, and a `call(name, call, fallback)` wrapper composing
  `fallback(retry(breaker(call)))` — the same nesting Spring's aspect order
  produces, spelled out rather than configured, with `CallNotPermittedException`
  in the retry's `ignoreExceptions` for the same reason. Versions come **from
  `resilience4j-bom`**, the opposite of the Spring payload's direct pin and for
  the same underlying fact: the BOM manages every core module but not the Boot 4
  starter. `resilience4j-all` is rejected — it adds ratelimiter/bulkhead/cache/
  micrometer for one `Decorators` builder the two static `decorateSupplier`
  calls replace more legibly. The hard/soft declaration is a
  `resilience-dependencies.properties` file (`<name>=hard|soft`, overridable by
  `$OPS_DEPENDENCIES_FILE` for a mounted ConfigMap) rather than Spring's
  `resilience.dependencies` YAML, since a plain-Java service has no
  configuration framework to bind. **Under-reporting is a startup failure from
  both sides**, which is the only way the pair is useful: `requireDeclared` (from
  a client's constructor) refuses a dependency guarded in code but undeclared,
  and `requireAllDeclaredGuarded()` (from startup, after the clients are built)
  refuses one declared but guarded by nobody — whose eagerly-created breaker
  could never leave `CLOSED`, so `/health` would swear it was `up` through a
  total outage. **Not every exception is a dependency failure**: a
  `NotADependencyFailure` type carries caller errors (4xx) and local
  cancellations (an interrupt during a drain) and sits in *both* the retry's and
  the breaker's `ignoreExceptions`, so user-driven 404s cannot open a breaker on
  a healthy dependency and an interrupt is never retried (the backoff's
  `Thread.sleep` would throw at once **and clear** the interrupt flag); an
  `of(deps, CircuitBreakerConfig, RetryConfig)` overload is the seam for a
  third-party client's own such type. The breaker also carries the Spring
  sibling's **slow-call thresholds** (2s/100%), without which a brownout — a
  dependency answering in 2.9s and never erroring — yields a 0% failure rate, so
  the breaker never opens, the fallback never fires and `/health` reports `up`
  for the whole event. **It extends
  the #935 ops-api payload rather than replacing it**: `OpsApi` gained a
  `DependencyHealthSource` interface over plain records — so it still needs no
  breaker library on its classpath — plus the aggregate floor, the
  `withInternalStatus` over-reporting hook, and the hard-dependency half of
  readiness. That rework also **fixes the Java half of #1139**: `/health` now
  answers 200 with the verdict in the body, as the contract requires, instead of
  503. That was the **Java half** of #1139; #1143 fixed the Python half the same
  way, which closed the issue.
- **The Python realization is a PAIR — `circuitbreaker` + `tenacity` (#1143)** —
  and the pair *is* the decision: no maintained Python library is resilience4j,
  so the breaker (mandate 2) and the bounded jittered retry (mandate 3) come from
  two libraries that `dependency_catalog` composes into the same
  `fallback(retry(breaker(call)))` nesting the Java payload spells out. The
  payload (`templates/languages/python/resilience/`) ships that catalog, a
  `DependencyHealth` that reads the `components` map from breaker state, the same
  `resilience-dependencies.properties` hard/soft declaration as the Java sibling
  (deliberately the same file name and syntax — the file an on-call human has to
  find is in the same place in every service), and both guards
  (`require_declared` from a client's `__init__`, `require_all_declared_guarded()`
  from startup). **`pybreaker` is rejected despite being the popular choice**: its
  `call()` holds a `threading.RLock` for the whole guarded call, so four
  concurrent 1s calls through one breaker take 4s (measured on 1.4.1) — a breaker
  that makes contention *worse* than none, which is the parked-caller behaviour
  mandate 6 forbids — and its async path is Tornado's `gen.coroutine`, which
  would hold that threading lock across an `await`. **`purgatory` is rejected**
  as a near-miss: asyncio-native and properly concurrent, but its sync and async
  APIs are separate factories and reading a circuit's state in async mode is
  itself a coroutine, awkward from the synchronous thread that serves `/health`.
  **Three `circuitbreaker` gaps are load-bearing and documented in the payload**,
  because each fails silently: it has **no slow-call detection**, so *the client's
  transport timeout IS the slow-call threshold* (a brownout raises nothing, and a
  breaker that sees no exception never opens); it counts **consecutive** failures
  rather than a rate, so the threshold is set low; and it publishes **no
  state-change callback**, so `since` is stamped when a change was first
  *observed* (only a `/health` scrape is an observation, so the stamp lands
  within one scrape interval of the transition). One gap runs
  the other way and is worth having: `state` computes the open → half-open
  transition from elapsed time inside the property, so a recovering dependency
  reads `degraded` on the next scrape with **no traffic and no deploy** — mandate
  5's visibility for free, where resilience4j needs
  `automaticTransitionFromOpenToHalfOpenEnabled`. **The one trap the payload must
  never "simplify" away**: `circuitbreaker`'s `call()` and context manager do *not*
  check whether the circuit is open — only its decorator form does — so
  `DependencyCatalog._reject_if_open` is what makes mandate 6 real; without it the
  breaker still opens and `/health` still says `down` while every request keeps
  hammering the dead dependency for its full timeout. **`NotADependencyFailure`
  carries the same job as its Java namesake with the opposite override
  semantics**, deliberately: the constructor's `not_a_dependency_failure=`
  argument **extends** the built-in ignored set (which always holds
  `NotADependencyFailure` and `CircuitBreakerError`) and one tuple feeds both the
  breaker predicate and the retry policy — so the Java payload's two standing
  hazards, an `ignoreExceptions` that *assigns* and a widening applied to only one
  of the pair, are not expressible here. **Two more details are load-bearing for
  the same reason they are invisible**: the retry predicate keeps an explicit
  `retry_if_exception_type(Exception)` clause, because tenacity's attempt manager
  records `BaseException` too and defers to the predicate — overriding the default
  without it silently retries `asyncio.CancelledError` through the whole backoff
  budget, hanging the graceful shutdown mandate 6 exists to protect; and the
  modules' sibling imports are written relative-first behind an `except
  ImportError` fallback, because Python 3 has no implicit relative imports and the
  bare form raises `ModuleNotFoundError` at startup under the documented
  `src/<pkg>/` placement. **Two Python-only hardenings round it out**, both
  fail-toward-severity: an off-contract component `status`/`kind` arriving through
  the `DependencyHealthSource` protocol is coerced to `down`/`hard` rather than
  read as healthy/soft (the Java sibling has no equivalent, and its `Dependency`
  record holds equally unconstrained `String`s — that silence is a gap, not type
  safety), and an off-contract `internal_status` return is read as `down` too
  (Python-only for the opposite reason: Java's `internalStatus` is a
  `Supplier<Status>` over an enum, where the value is unrepresentable rather than
  merely unhandled). **A third guard is SHARED with the Java sibling**, which
  answers the same way: a dependency source that *raises* is reported as `down` at
  HTTP 200 rather than allowed to unwind out of the handler, where the connection
  would close and the checker would report `/health` unreachable instead of a
  diagnosis. Only its refinement is Python's own — the response is **serialized
  inside the same guard**, because `json.dumps` is where a source-supplied value
  of the wrong *type* fails, one frame after the source call itself returned. The
  worked
  client also **excludes 408 and 429 from its caller-error band**, where the Java
  client classifies the whole 4xx range: resilience4j merely *ignores* an ignored
  exception, while `circuitbreaker` records it as a **success** — so under
  Python's library a rate-limit storm would otherwise zero the failure count on
  every 429 and hold the breaker closed on a dependency that is visibly struggling.
- **The Go realization is `sony/gobreaker` — one library, no retry pair (#1144).**
  Unlike Python, which needed a *pair* because no maintained library is
  resilience4j, Go needs only the breaker: mandate 3's bounded jittered retry is
  ~30 lines of `math/rand/v2` + `time` inside the catalog. That is a deliberate
  rejection of a second dependency, on the reasoning that the retry must be
  **breaker-aware regardless** — never retry an open breaker's rejection (mandate
  6), a caller's own error, or a spent context — so any library would be wrapped in
  that predicate anyway, while adding a version surface to every bootstrapped repo.
  gobreaker was **confirmed, not assumed**: measured against v2.4.0, four
  concurrent 1s calls through one breaker take 1.00s, which is precisely the
  property that disqualified `pybreaker` for Python (4.01s — it holds a lock across
  the guarded call). Two gaps are load-bearing and documented because each fails
  silently: gobreaker has **no slow-call detection**, so the client's transport
  timeout *is* the slow-call threshold, and its default trip rule is *consecutive*
  failures, so the payload ships a failure **rate** with a minimum volume instead.
  One gap runs the other way and is worth having: open → half-open is computed from
  elapsed time inside `State()`, so recovery is visible on `/health` with no
  traffic and no deploy — the same property the Python payload gained from
  `circuitbreaker`. The payload (`templates/languages/go/resilience/`) keeps the
  siblings' `resilience-dependencies.properties` hard/soft declaration, but
  **`//go:embed`s it into the binary** rather than reading it at runtime — the one
  genuinely Go-specific decision here. Java resolves its copy on the classpath and
  Python via `Path(__file__)`, so in both the declaration already travels inside
  the deployable; a Go binary has no equivalent, and the blessed image path is ko
  onto `distroless/static`, which ships no data files at all. `$OPS_DEPENDENCIES_FILE`
  still overrides it for a mounted ConfigMap, and there is deliberately no
  working-directory fallback — that tier would be present in local dev and absent
  in the image, so a mistake would surface only after deploy. The trade is that
  changing a Go service's hard/soft classification is a rebuild, not a
  config edit. The payload is a **separate `resilience` package** that
  imports
  `ops` and never the reverse, which is what keeps the #1192 ops package free of a
  breaker import as its own contract promises.
- **The Node realization is `opossum` — kept for state, not for the trip rule
  (#1145).** Like Go, one library: the bounded jittered retry is a short loop in
  the catalog, breaker-aware for the same reasons. opossum was **confirmed, not
  assumed** — measured against 10.0.0, four concurrent 1s calls take 1.00s, an open
  breaker fast-fails without invoking the call, and its own reset timer moves open
  → half-open with **zero traffic**, which is what **dismissed `cockatiel`**: its
  transition is lazy, made on the next `execute()`, so a quiet service would report
  a recovered dependency down indefinitely. One gap is load-bearing and fails
  silently: opossum's `errorFilter` counts an excluded caller error as a
  **success**, and its rolling counts include the rejections of its own open state,
  so excluded traffic dilutes the failure rate (100 filtered 404s plus 20 real
  failures read 20/120 and stayed closed). The payload therefore **disables
  opossum's closed-state trip** (`volumeThreshold: Number.MAX_SAFE_INTEGER`) and
  trips from its own count-based window over counted outcomes only, at the Java
  sibling's resilience4j numbers (20 / 10 / 50%). Two Node-specific decisions: the
  **timeout is the catalog's**, not the client's — an `AbortSignal` handed to the
  action plus opossum's own `timeout`, so even a client that ignores the signal
  cannot park its caller; and the **fallback must resolve**, because Node
  terminates the process on an unhandled promise rejection by default, which would
  turn an upstream outage into a pod crash. The payload
  (`templates/languages/javascript/resilience/`) is TypeScript, NodeNext ESM, and
  reads the `resilience-dependencies.properties` declaration from beside its
  **compiled** module — `tsc` does not copy it, so bootstrap adds a copy step to the
  build, and a build without one fails at startup rather than silently. opossum
  `^10`'s `engines.node` (`^22 || ^24 || ^26`) is the pair's **joint** Node floor,
  stricter than the ops-api payload's own, and `@types/opossum` `^8.1.9` types it
  because opossum's runtime is byte-identical from 8.5.0 to 10.0.0. As in Go, the
  resilience module imports ops (type-only, here) and never the reverse.
- **The Swift realization is a payload-owned `CircuitBreaker` actor — no
  third-party breaker at all (#1146).** Swift has no clear library winner, so the
  choice was made by a written fit-check over six required properties
  (async/await-native, one instance per dependency, state readable without
  traffic, maintenance health, Swift 6 strict-concurrency clean, builds on Linux),
  recorded in the payload's README. Every candidate failed at least one on
  evidence: `Kitura/CircuitBreaker` is callback-and-Dispatch, not clean under
  strict concurrency, and unreleased since 2022; `AlexanderNey/CircuitBreaker`
  keeps `run` and `state` internal; `harryngict/ResilientNetworkKit` does not build
  on Linux; and `atacan/UsefulThings`, the closest fit, still reads `open` after
  its reset window when no traffic arrives, counts caller errors, and trips only on
  consecutive failures. The actor extends Go's precedent (a stdlib retry rather
  than a second library) to the breaker itself. It never runs the guarded call on
  the actor — four concurrent 1s calls through one breaker take 1.01s, the test
  that disqualified `pybreaker` — trips on a failure **rate** over a **count**-based
  window with a minimum volume (so no time-reset can leave a rarely-called
  dependency untrippable), computes open → half-open from the clock on read (mandate
  5's visibility with no traffic and no scheduler), and stamps `since` on each
  transition. Unlike Go, the catalog **imposes** mandate 1 itself: it races the
  operation against a per-call timeout and cancels it, and the timeout counts, so a
  brownout opens the breaker. The payload
  (`templates/languages/swift/resilience/`) lands **in the service's own target**
  at `Sources/<ServiceTarget>/Resilience/` beside `Ops/`, with no `targets:` edit,
  so the one-way rule cannot be an import boundary; it is held by `OpsApi.swift`
  naming no resilience type, and the files' `#if canImport(Ops)` import lets the
  same sources compile as a separate `Resilience` target depending on `Ops`, where
  a reverse reference is a compile error. The siblings'
  `resilience-dependencies.properties` declaration is kept, and — the one
  genuinely Swift-specific decision — **compiled in as Swift source**
  (`bundledDependencyDeclaration`, the file verbatim), because Swift has no
  `//go:embed` and the `Bundle.module` route needs both a `resources:` line in
  `targets:` and a Dockerfile that copies the resource bundle; the trade is that
  the literal and the file must be edited together. An empty declaration is wired
  through `DependencyHealth.seam(for:)`, which returns `nil`, so `/health` stays a
  byte-identical v1.0 body rather than serving an empty `components` object.
- **The review dimension is `resilience`** (#966) — a `*-resilience-reviewer`
  agent in each **service** language plugin (Go, Java, Python, Swift, and
  JavaScript (Node) since #1071), wired into that language's review panel
  alongside bugs/security/performance. It
  flags four defect classes on a diff: an outbound dependency call with no
  breaker, timeout, or registered fallback; an unbounded or un-backed-off
  retry; a path where a lost dependency hangs or crashes the service (the
  language-specific shapes — a blocked event loop in Python, thread-pool
  exhaustion in Java, `try!` in Swift, goroutine growth in Go, and in Node a
  blocked event loop, an unhandled promise rejection that ends the process, or
  an outbound call with no bounded timeout); and a hard/soft
  misdeclaration. Severity is anchored to **what happens when the dependency
  dies**, not to style, and findings are scoped to the dependency calls the
  diff actually touches — both bounds exist so the review loop converges
  instead of drowning in speculative hardening notes.

### Messaging — NATS JetStream carrying CloudEvents 1.0 (#1060)

Asynchronous messaging is a deployable-shaped decision like the ones above, and
this family holds exactly one position on it. It is stated here in the family's
own words, with its rationale, so a reader can disagree with it explicitly.

**The default event backbone is NATS JetStream, and every event on it carries a
CloudEvents 1.0 envelope.** That is the whole position: one broker, none held
in reserve for scale, and no stated class of use that reaches for a different
mechanism. A service that needs pub/sub, a work queue, or a durable replayable
stream gets all three from the same server.

**The wire contract is part of the position, not a per-service choice.** All
five of these hold by default:

- **A CloudEvents 1.0 envelope on every event** — `id`, `source`, `type`,
  `specversion` and `time` are structural, so a consumer, a bridge, or a human
  reading a dead-letter payload can interpret any event without knowing which
  service wrote it.
- **At-least-once delivery** — durable consumers acknowledge, and an
  unacknowledged message is redelivered. Exactly-once is not promised at the
  transport, so nothing downstream may assume it.
- **Idempotent consumers** — the necessary consequence of the line above. A
  handler is written so that processing the same envelope `id` twice is
  indistinguishable from processing it once. That is a design obligation on the
  consumer, not a feature to wait for from the broker.
- **Transactional-outbox publishing** — a producer commits the event to its own
  database in the same transaction as the state change it describes, and a relay
  publishes from there. Without it, a crash between commit and publish drops an
  event silently, and no amount of broker durability recovers it. The obligation
  binds a producer publishing events **about its own state**; a producer that
  holds no transactional state of its own — a bridge turning an external signal
  into an event — has no commit to be atomic with, publishes directly, and
  inherits whatever guarantee its source gives it. Making the stream itself the
  system of record is a **different** architecture, not a variant of this one,
  and this section does not admit it: a service owns its state in its own store.
- **Replayable streams** — a stream retains its events, so a new or rebuilt
  consumer can start from the beginning rather than only from now. Replay is
  what makes rebuilding a projection an ordinary operation instead of an
  incident.

**Rationale.** One lightweight backbone — a single small server — covers
pub/sub, work queues, and persistent replayable streams, so there is no
second-broker fork to maintain and no per-repo argument about which one this
service uses. That is "one blessed path with one good default" applied to
messaging: a second admitted broker is a permanent maintenance and expertise
cost, paid in every repo and every review, bought against a scale story most
systems never reach — and a system that genuinely outgrows this one has earned
a deliberate re-decision, which is not the same as a standing escape hatch.
CloudEvents 1.0 then makes the envelope contract-first, the same stance this
document already takes on APIs: the envelope is a published contract, not a
shape each service reinvents. And it composes with the gRPC-internal
direction — small polyglot clients across Go, Java, Python and Swift, rather
than a broker whose comfortable ecosystem is Java-shaped and whose other
clients are an afterthought.

**The trade-off, stated honestly.** The Java realization gives up the
first-class `jakarta.jms` ecosystem and its Spring Boot starter —
auto-configured connection factories, `@JmsListener`, container-managed
transaction integration — and uses the NATS Java client plus the CloudEvents
SDK instead. That is real work the family is choosing to take on, in exchange
for one backbone across four languages instead of one comfortable language and
three awkward ones.

Building any of this — an advisor, bootstrap scaffolding, a Java realization —
is a separate and currently unscheduled concern. This section states the
position that machinery would be built *to*.

### Browser UI — SPA shell, micro-frontends, React default (#1059)

The polyrepo rule above is a rule about *deployables*, and a browser UI is a
deployable. Three positions follow from taking that seriously. They are this
family's own opinions, stated with their rationale so a reader can disagree
with them explicitly. Design:
[`docs/superpowers/specs/2026-07-27-mfe-app-family-design.md`](docs/superpowers/specs/2026-07-27-mfe-app-family-design.md).

- **Every browser UI is a SPA shell; substantial UI splits into
  micro-frontends.** The shell owns the outer route table, the application
  chrome, and session/auth acquisition. The **default** remote shape is a
  **route-owned page** — it owns a route subtree end-to-end and runs its own
  nested router beneath it — because that is the shape with the smallest
  host↔remote surface. A **canvas widget** (a slot on a host-owned canvas the
  user arranges, carrying per-instance configuration and a user-changeable
  size) is the one other admitted shape; the design doc §2.1 records why a
  dashboard is a real product shape route ownership cannot express, and why a
  third shape would not get the same welcome. *Rationale:* it makes the UI obey
  the same rule as the backend — one deployable per bounded context,
  independently releasable, held together by a contract rather than by a
  coordinated release. This document already names "micro-UI" as a first-class
  deployable artifact; this is what makes that real rather than aspirational.
- **React + TypeScript is the default for any browser UI.** Angular is **not**
  scaffolded. An existing Angular asset may participate by exporting the same
  contract, but the family builds no Angular-specific tooling until such an
  asset actually exists. *Rationale:* one framework, one blessed path — the
  standing preference for a single good default over a menu. A second
  framework's tooling (templates, review panel, upgrade agent) is speculative
  cost until something real needs it, and the contract below is
  framework-agnostic at the boundary, so admitting Angular later costs a
  plugin rather than a redesign.
- **The MFE contract is an exported `mount(el, ctx)` / `unmount(el)` pair over
  an import-map-resolved ES module.** A remote's entry module exports the pair;
  the shell resolves the module through an import map and calls it. **Module
  Federation is rejected.** *Rationale:* what federation adds is a build
  plugin, a runtime container protocol, and a shared-scope negotiation that
  fails at runtime rather than at build; what it buys is deduplication of
  shared dependencies. Under route ownership that buys very little — one remote
  is mounted at a time, so duplication costs roughly one framework runtime per
  route transition from an immutable, indefinitely-cacheable bundle. Under the
  canvas shape it would buy a great deal, since a dashboard mounts many widgets
  concurrently — but **import maps already solve it natively**: widgets build
  with the framework as an external and the import map pins exactly one
  framework URL, which is the same trade federation makes, made declaratively
  in one inspectable file instead of negotiated at runtime. So we reject
  federation as unearned complexity for **both shapes**, **not** as forced
  coupling:
  modern federation can be configured to share nothing, so a blanket coupling
  claim would be wrong — but a mechanism we would deliberately configure into
  inertness is one we should not adopt at all.

**Rejected alternatives are recorded, not folklore.** Besides Module
Federation, **custom elements** were the other serious contender for the
contract. The decisive objection is that `customElements.define` is a
process-global registration that throws on a duplicate tag name, so two live
versions of a remote are a hard failure rather than a version skew the shell
can tolerate; the context-passing ergonomics are a secondary cost (attributes
are strings, so structured data needs property assignment or a `CustomEvent`).
The design doc's rejected-alternatives section carries the full reasoning, so
either decision can be re-evaluated on its merits rather than rediscovered.

Building any of this is the MFE composition epic's job, not this section's:
these are the positions the machinery is built *to*.

### The `mfe-contract/v1` contract (#1123)

This section is the **normative home** of the shell↔remote mount contract that
the Browser UI position above names. It is the boundary every other child of the
MFE composition epic (#1122) compiles against: a shell must be able to load a
remote it was not built with, and a remote must be able to redeploy without the
shell changing. The design doc,
[`docs/superpowers/specs/2026-07-27-mfe-app-family-design.md`](docs/superpowers/specs/2026-07-27-mfe-app-family-design.md),
its sections 3 and 3.1, is the dated rationale record; where the two differ, this section
wins.

**The artifact.** A **types-only** npm package, `@<scope>/mfe-contract`, whose
source ships as a bootstrap template under
[`development/skills/bootstrap/templates/languages/javascript/mfe-contract/`](development/skills/bootstrap/templates/languages/javascript/mfe-contract/).
It publishes `index.d.ts`, `package.json` and `README.md` and nothing else, and its
`package.json` declares `types` and `files: ["index.d.ts"]` with no `main`, no
runtime `exports` and no `dependencies`. *Rationale:* types-only keeps it a
build-time dependency, so it satisfies the rule that no repo depends on another
repo while still giving both sides one definition. The template's `examples/`
directory — a shell, a page remote, a widget remote, and a deliberately
non-conforming remote pinned with `// @ts-expect-error` — is type-checked by
`tests/mfe-contract.bats` and is neither published nor rendered. The org's
composition repo (#1891) is the publisher, and bootstrap's gap-fill never offers
the package or its workflow to any other repo. **The publisher step (#1899)** is
an opt-in step of bootstrap §3m that runs after the composition scaffold exits
`0`: on an explicit yes it renders the package and
`.github/workflows/mfe-contract-publish.yml`, which publishes the version in
`mfe-contract/package.json` to the **npmjs.com** registry on a default-branch
push touching `mfe-contract/**`. Its publish job alone holds `id-token: write`
and publishes with **provenance** from a public repository. *Rationale:* a
contract every shell and remote trusts at build time is a supply-chain target,
and provenance lets a consumer verify the repository and run that built it; npm
generates it only for a public source repository, so a private one publishes
without it and says so.

**The scope-derivation rule.** `<scope>` — the template's `{{NPM_SCOPE}}` — is
the **owner** part of `{{PROJECT_SLUG}}`, **lowercased**, because an npm scope is
lowercase only: the owner `Acme-Corp` publishes `@acme-corp/mfe-contract`.

**The types.** One `MfeModule` serves both admitted remote shapes, and a
remote's entry-module **namespace** is its `MfeModule`: `mount`, `unmount` and a
widget's `manifest` are **named** exports, read from what `import()` resolves
to, never from a default export. The `kind` discriminant lets a remote narrow
its context with no cast:

```ts
interface MfeModule {
  mount(el: HTMLElement, ctx: PageContext | WidgetContext): void | Promise<void>;
  unmount(el: HTMLElement): void | Promise<void>;
  manifest?: WidgetManifest;                 // widgets only
}
interface MfeContext { auth: AuthContext; flags: FlagContext; theme: ThemeTokens; signal: AbortSignal }
interface PageContext extends MfeContext { kind: 'page'; basePath: string; onNavigate(path: string): void }
interface WidgetContext extends MfeContext {
  kind: 'widget';
  config: unknown;                           // host-validated against manifest.configSchema, opaque to the host
  size: GridSize;
  onResize(cb: (size: GridSize) => void): () => void;   // returns the unsubscribe function
}
interface GridSize { cols: number; rows: number }        // integer grid units, never pixels
interface WidgetManifest {
  id: string; contractMajor: number; configSchema: object;  // configSchema is a JSON Schema
  size: { min: GridSize; max: GridSize; default: GridSize };
}
interface FlagContext { isEnabled(key: string): boolean; variant(key: string): string | undefined }
type ThemeTokens = Readonly<Record<string, string>>;     // CSS custom-property values
interface AuthContext { getAccessToken(): Promise<string>; readonly claims: AuthClaims }
interface AuthClaims { readonly sub: string; readonly displayName: string; readonly tenantId: string }
```

Flags and theming are **capabilities the host satisfies**: no vendor SDK type
appears anywhere in the package. `index.d.ts` is the compiled statement of these
types and carries each decision below on the type it governs.

**The three decisions.**

1. **`AuthContext` exposes an async `getAccessToken()` and display-only claims —
   `sub`, `displayName`, `tenantId` — and no token field, no roles and no
   permissions.** *Rationale:* it follows the identity position below (#1186).
   The shell owns auth acquisition (#1326) and holds the token in memory only,
   so an async accessor lets the shell refresh behind it without handing a
   remote anything it could persist. Claims are the server's authorization
   input and never drive a client-side authorization decision, so the claims a
   remote could gate UI on are deliberately absent.
2. **The shell always calls `unmount(el)` after any `mount` attempt** — whether
   it settled, rejected, or was aborted through `signal`, and it calls it once
   that `mount` has settled. `unmount` is therefore idempotent and safe on a
   partial mount, and `mount` must stop its work and settle once it observes the
   abort. *Rationale:* on fast route or slot changes, a mount that
   never completed has still attached DOM and subscriptions. A rule under which
   the shell skipped `unmount` for an unsettled mount would leak exactly those,
   so cleanup belongs to the one call that always runs.
3. **A widget's manifest is published as a module export, `MfeModule.manifest`.**
   *Rationale:* the manifest stays in lockstep with the code it describes, and
   there is no second artifact that can drift. The accepted cost is that a
   gallery loads each widget's entry module to list it. That cost is bounded by
   a rule on every entry module: evaluating it has no side effect beyond
   defining its exports, so loading one to read its manifest never mounts
   anything.

**The versioning rule.** The package's semver **major** is the `v1` in
`mfe-contract/v1`, and it is the shell↔remote compatibility boundary. A shell
declares the major it implements, and a remote declares the major it targets —
a widget also through `WidgetManifest.contractMajor`. Adding an **optional**
member is a **minor** bump; adding a **required** member or **narrowing** a type
is a **major** bump, and so is **any other change to a declared type** —
removing a member, widening a type, adding a `kind`. Only an added optional
member is minor.

**What this section does not build.** The shell and remote implementations —
including the shell side of the abort rule and the widget gallery — are #1124
and #1125. CI conformance enforcement is #1126: each remote's
`check-mfe-conformance.zsh` compares its declared major, and a widget's
`contractMajor`, with the shell's major, which it takes as an explicit input.
A shell is checked against the contract only by its own compiler.

### React bootstrap overlay — React composes onto the javascript tier (#957)

What every React repo shares, whatever its UI shape, is scaffolded by one
bootstrap overlay; the shell- and remote-specific templates are the MFE
composition epic's (#1122), and the React Query binding over the contract
consumer's generated client is its own sub-tier (#958, below).

- **Template tree.** `development/skills/bootstrap/templates/languages/javascript/react/`
  is an overlay sub-tier under the `javascript` language templates, the same
  shape as the `contract-consumer/` overlay (#727), and owned by `development`
  like every template. It holds ten files: the four of the React Query binding
  sub-tier (below), and the six of the common overlay — `eslint.config.js` and
  `vitest.config.ts` (the plain React pair), `contract-consumer/eslint.config.js`
  and `contract-consumer/vitest.config.ts` (the consumer+React pair),
  `src/test/setup.ts` (registers the jest-dom matchers) and `src/Greeting.test.tsx`
  (one self-contained example component test). It ships **no** `package.json`
  and no `package.json.deps`: bootstrap's §3k.5 installs the test pyramid with
  `npm i -D`, as §3k installs orval and msw.
- **Prerequisite — bootstrap augments a Vite app, it never creates one.** The
  entry point is `npm create vite@latest <app> -- --template react-ts`. Vite owns
  `index.html`, `vite.config.ts`, `src/main.tsx`, `src/App.tsx`, `tsconfig*.json`
  and the dependency manifest; the overlay owns only the test pyramid and the
  React config Vite does not provide. *Rationale:* duplicating Vite's scaffold
  would make this repo pin and renovate the whole React dependency set, a cost
  the family has never taken on.
- **Layer-ordering rule — React renders last and keeps every earlier layer.**
  Four layers can own `eslint.config.js` and `vitest.config.ts`: create-vite's
  own ESLint config, the base javascript configs (§3d), the contract-consumer
  variants (§3k) and React (§3k.5). Each React variant is a **full** file — the
  base or consumer config plus the React lint layer (the rules of hooks,
  `react-refresh`, browser globals) plus React's own test wiring
  (`environment: "jsdom"`, the setup module, `mergeConfig` over `./vite.config`).
  The step installs its devDependencies first and renders nothing if an install
  fails. It picks the consumer+React pair whenever §3k's machinery is on disk,
  and overwrites the on-disk file only when it is a **known predecessor of that
  variant**: the base template byte for byte or an unmodified create-vite
  `eslint.config.js` (recognised by content) for either variant, plus the
  consumer and plain React templates for the consumer+React variant — never the
  consumer template under the plain variant. When the overlay applies, §3d
  leaves a stock create-vite config or the plain React pair alone and §3k defers
  its whole config pair to §3k.5, which aborts §3k's scaffold if it cannot finish
  the consumer+React pair — so no step strips a React layer that a later skip
  would fail to restore, and no committed config names a discarded file.
  Anything customised goes through idempotency rule 3's prompt. *Rationale:* a
  blind overwrite by the last layer would silently drop the ACL boundary and the
  MSW wiring #958's no-backend test story depends on.
- **The React Query binding sub-tier (#958).** On a repo that is both React
  (the overlay applies) and a contract consumer (§3k's seeder exits 0),
  bootstrap's §3k.6 binds TanStack Query over the generated client. The
  mechanism is an **opt-in flag on the shared seeder**:
  `seed-orval-targets.zsh --client <fetch|react-query>`, default `fetch`, sets
  every target's `client:` in a **fresh** `orval.config.ts` and is echoed as
  `"client"` in its JSON summary. Only §3k.6 passes `react-query`, to both the
  plan and the real run, so orval **generates** the hooks beside the operation
  functions and MSW handlers; Angular and plain-TS consumers keep `fetch`, and
  the seeder stays framework-agnostic. An existing `orval.config.ts` is never
  rewritten, so an already-seeded repo flips `client:` by hand and regenerates.
  Four templates: `src/api/hooks.ts` **re-exports** the generated hooks (plus one
  `select` mapping seam), `src/api/index.ts` supersedes §3k's ACL barrel **by
  composition** (keeps `./client`, adds `./hooks`, the third file on the
  compose-don't-clobber list above), `src/api/hooks.test.tsx` drives a hook
  through the barrel against §3k's MSW handlers, and `src/test/query-wrapper.tsx`
  is a test `QueryClientProvider` with `retry: false`. Prerequisites are
  installed, not shipped — `npm i @tanstack/react-query` and
  `npm i -D @testing-library/react` — and one app-level `QueryClientProvider` is
  a confirmed edit to Vite-owned `src/main.tsx`. *Rationale:* a re-export keeps
  the generated hook's `@deprecated` JSDoc on the symbol app code calls, so
  `@typescript-eslint/no-deprecated` warns at the component's call site; a
  hand-written wrapper would swallow it.
- **The shell overlay (#1124).** The SPA shell is the **default** shape of a
  React repo, scaffolded by bootstrap's §3k.7 from a sibling tree,
  `development/skills/bootstrap/templates/languages/javascript/react-shell/`:
  `src/shell/` (`Shell.tsx`, `Chrome.tsx`, `routes.ts`, `navigation.ts`,
  `import-map.ts`, `loader.ts`, `context.ts`, `auth.ts`, `loader.test.ts`,
  `auth.test.ts`), `public/importmap.json` and `public/auth-config.json`. Its
  **trigger** is §3k.5's overlay applying plus the shell as the default shape — Q7's Step 2 plan line, which the UI shape
  recommender (#1127) puts in the plan. Its **shape marker** is
  `src/shell/loader.ts`, the file #1127 reads and the one State D's adoption gap
  keys on. It **renders after §3k.6**: §3d → §3k → §3k.5 → §3k.6 → §3k.7, sharing no
  path with an earlier layer, and its only Vite-owned edit is the confirmed
  `src/main.tsx` wrap of `<App />` in `<Shell capabilities={…}>`. It installs
  `@<scope>/mfe-contract` first and renders nothing when that fails. The loader
  implements the shell side of the contract's abort rule, and every host
  capability reaches a remote through one injection point, `ShellCapabilities`.
  *Rationale:* a plain SPA is a shell with zero remotes, so one shape covers the
  small-app case and grows remotes without a rewrite.
- **The shell's auth module (#1326).** `src/shell/auth.ts` realizes the identity
  position's browser half and is the page's **only token acquirer**. It is a
  public client using the authorization-code flow with PKCE through
  `oidc-client-ts`, which §3k.7 installs. Its user store is in memory, so a
  reload re-acquires through a top-level redirect that the provider's session
  answers, and no token is ever restored from storage. The PKCE `code_verifier`
  and `state` use `sessionStorage` for the round-trip only, and the callback
  removes them. In-page renewal rotates the refresh token, which stays in
  memory; automatic silent renew and session monitoring are off and no
  `silent_redirect_uri` is configured, so no hidden iframe ever runs. Provider
  settings come from a runtime `/auth-config.json`, fetched once per page load,
  that carries no secret and is refused while a field is empty. A remote
  receives only the session's frozen `AuthContext` (`getAccessToken()` plus
  display-only `claims`); `signOut()` discards the tokens first, so a context
  already handed out rejects, then sends the top-level page to the provider's
  end-session endpoint. `src/main.tsx` calls `signIn()` once at page load, the
  call that completes the callback. *Rationale:* one acquirer per page means one
  session, one refresh cycle and one sign-out, rather than one of each per
  remote.
- **The canvas overlay (#1939).** The widget canvas is an **opt-in** layer on the
  shell, scaffolded by bootstrap's §3k.8 from a sibling tree,
  `development/skills/bootstrap/templates/languages/javascript/react-canvas/`:
  `src/canvas/` (`WidgetCanvas.tsx`, `canvas.ts`, `store.ts`, `validate.ts`,
  `widgets.ts`, `canvas.test.ts` and four `shared/` entries) and
  `vite.shared.config.ts`. Its **trigger** is the shell's marker on disk or
  §3k.7's plan line kept, plus a Step 2 yes/no question that defaults to no; its **shape marker** is
  `src/canvas/canvas.ts`. It renders after §3k.7 — §3d → §3k → §3k.5 → §3k.6 →
  §3k.7 → §3k.8 — and each slot runs the shell loader's procedure, whose context
  type is slot-agnostic. The layout reaches the canvas through an injectable
  `CanvasStore` on the shell's capabilities, defaulting to localStorage, and a
  widget's config is validated host-side against a JSON-Schema subset that
  fails closed. It owns the **shared-dependency import map**: `react`,
  `react/jsx-runtime`, `react-dom` and `react-dom/client` built by the shell into
  `public/shared/` and mapped by an inline `<script type="importmap">` — three
  confirmed edits, to `package.json`, `index.html` and `src/main.tsx`.
  *Rationale:* shared modules that are the shell's own build assets carry the
  shell image's version, so concurrently mounted widgets run one React with one
  pin.
- **The UI shape recommender (#1127).** Which shape a React repo is scaffolded
  as is Shared questions Q7, recommended by
  `development/skills/bootstrap/scripts/recommend-ui-shape.zsh --languages <csv>
  --react-overlay <applies|absent|skipped> <repo_path>`. Browser UI is never
  asked about: it is §3k.5's verdict, passed in. Its gates, in order:
  `javascript` absent → `no-javascript`; an `absent` overlay → `no-browser-ui`; a
  `skipped` one → `react-overlay-skipped`; both shape markers →
  `conflicting-markers`; one marker → `shape-marker`, naming the shape it marks.
  **Exit 3** prints those as `{applicable: false, reason, shape, remote_kind,
  marker}` and shows no plan line. Otherwise **exit 0** recommends the shell
  with `basis: "default"` and the Step 2 `plan_line`, to which the user may reply
  `remote: page` or `remote: widget`. **Exit 2** is a usage or precondition error
  with empty stdout. It never writes a file. *Rationale:* with no marker nothing
  on disk tells a future remote from a shell, so the recommendation is the
  family default and says so, instead of guessing.
- **The remote overlay (#1125).** A remote is the independently deployable
  micro-frontend, scaffolded by bootstrap's §3k.9 from a sibling tree,
  `development/skills/bootstrap/templates/languages/javascript/react-remote/`,
  with one subtree per shape: `page/` (`src/remote/entry.tsx`,
  `src/remote/router.ts`, `src/remote/entry.test.ts`) and `widget/`
  (`src/remote/entry.tsx`, `src/remote/manifest.ts`, `src/remote/entry.test.ts`),
  each with a `vite.remote.config.ts`. Its **trigger** is §3k.5's overlay
  applying plus an explicit reply to Q7's Step 2 plan line, `remote: page` or
  `remote: widget` (#1127); choosing a remote drops the shell and canvas plan
  lines. One repo is one shape: its **shape markers**
  are `src/remote/entry.tsx` and, for a widget, `src/remote/manifest.ts`, and a
  repo carrying both the shell's and the remote's marker renders neither. It
  renders after §3k.6 — §3d → §3k → §3k.5 → §3k.6 → §3k.9 — installs
  `@<scope>/mfe-contract` first, and its only Vite-owned edit is a confirmed
  `build:remote` script in `package.json`. The page's nested router strips the
  delegated `basePath` and hands any path outside it to the shell's
  `onNavigate`; the widget narrows its own config and re-renders on a resize
  without a remount. The build emits the unhashed `dist/remote.js` and
  content-hashes everything under `dist/assets/`; a widget keeps React external
  for the canvas's import map, while a page bundles its own. *Rationale:* one
  stable entry path behind immutable, hashed assets lets a team release its slice
  of the UI without coordinating with anyone.
- **The MFE conformance check (#1126).** A remote's contract check, scaffolded
  by bootstrap's §3k.10 from a sibling tree,
  `development/skills/bootstrap/templates/languages/javascript/mfe-conformance/`:
  `scripts/check-mfe-conformance.zsh` and
  `.github/workflows/mfe-conformance.yml.tmpl`. Its **trigger** is the remote
  marker, `src/remote/entry.tsx`; it renders nothing when §3k.9 could not install
  `@<scope>/mfe-contract`. It renders after §3k.9 — §3d → §3k → §3k.5 → §3k.6 →
  §3k.9 → §3k.10. The checker evaluates the built `dist/remote.js` under node and
  requires `mount`/`unmount` with arity 2 and 1, a declared `@*/mfe-contract`
  range resolving to exactly one major equal to `--shell-major`, a widget's
  `manifest.contractMajor` equal to both, and — with `--base-url` — the same
  bytes served at `/remote.js`. The workflow passes
  `${{ vars.MFE_SHELL_MAJOR || '1' }}`, is path-conditional and never required,
  and runs the served check only for a root `Dockerfile`. *Rationale:* the shell's
  major is an explicit input because no build sees both dependency ranges, so
  the check stays inside the remote repo.
- **Verified statically here, built elsewhere.** `tests/react-templates.bats`
  pins the file set, each variant's kept and added content, the binding's
  re-export and barrel invariants, and the 120-column width, and
  `tests/seed-orval-targets.bats` pins the `--client` flag; really building,
  linting and running a rendered tree — including the deprecation warning at a
  real call site — is the render-and-build smoke check's job (#1063).

### React WebUI gates — blocking in the app, advisory in maintenance (#1946, #1947)

The same three WebUI quality gates are enforced in two places, and only one of
them blocks.

- **Blocking: the bootstrapped app's own CI (#1946).** The React overlay renders
  the gates into a new app — an axe matcher (`toHaveNoViolations`, family-owned,
  on bare `axe-core`, registered in `src/test/setup.ts` and exercised by an a11y
  canary inside `test-and-coverage`), a Playwright smoke test, and Lighthouse CI
  byte budgets in a root `lighthouserc.json`. A red gate there fails the pull
  request. That is where a regression is stopped.
- **Advisory: maintenance on an existing repo (#1947).** A React repo the
  overlay never rendered — or one that drifted from it since — is reported by
  `development/skills/maintenance/scripts/gather-react-findings.zsh`. It
  **audits configuration only** and never runs npm, a browser or Lighthouse, so
  its findings describe a missing or weakened gate. They cannot stand in for the
  gate itself. *Rationale:* a maintenance run judges a repo it did not build.
  Blocking on its static reading of someone else's config would put a heuristic
  where the app's own CI already holds the real verdict.

**The per-repo gate switch (#3018).** A UI repo carries a committed
`ui-gates.json` at its root, `{"schema": "ui-gates/v1", "a11y": "warn" | "block"}`,
written by bootstrap. `block` fails the build on a violation; `warn` reports it as
a PR annotation and in the job summary and keeps the job green. A missing file or
key means `block`; any other value fails the check, naming the file, the key and
the allowed values. Later gates add their own key to the same file. *Rationale:*
the mode must be readable by a local test run and reviewable in a pull request,
which a repository variable is not.

**Blocking by default, `warn` as a declared on-ramp (#3018).** The axe matcher
reads the repo's `a11y` mode. In `block`, the mode a freshly bootstrapped app
gets, a violation fails the pull request. In `warn`, the mode bootstrap gives a
repo that already has UI code, the same violation is annotated on the pull
request and counted in the job summary, and the job stays green. The a11y canary
does not follow the mode: it turns red in both when the matcher is unwired.

**Fresh or existing (#3018).** A repo has UI code when it holds at least one
`.tsx` or `.jsx` file outside tests other than `src/main.tsx` and `src/App.tsx`,
the two files create-vite generates. Bootstrap writes `warn` for such a repo and
`block` for one holding only those two.

The gate counts only violations of rules tagged `wcag2a`, `wcag2aa`, `wcag21a`,
`wcag21aa` or `wcag22aa`, in the matcher and in the default-view test's page scan
alike; axe's best-practice rules are not part of it. Bootstrap's
`ui-gates-mode.zsh` decides the mode it writes and states the full rule order:
an app bootstrapped before #3018 keeps `block`, and an app with its own axe setup
gets `warn`.

The audit accepts **exactly the layout #1946 renders**, and reads only root
files: a monorepo whose React app lives below the root is a known gap, judged
against the root. Every finding is
`{id, tool, type, severity, message, fix, files}` with
`id = <tool>:<type>[:<assertion-id>]`, and `findings_by_tool` always carries
both keys (`[]` when compliant):

- **`a11y`.** An axe package is a root `package.json` `devDependencies` key that
  is `axe-core`, `vitest-axe` or `jest-axe`, or starts with `@axe-core/`; none
  → `a11y:no_axe_package` (MAJOR). With one present, the string literals in the
  `setupFiles` of the first root `vitest.config.*` (else `vite.config.*`) must
  name a file that defines `toHaveNoViolations` or imports a
  `vitest-axe`/`jest-axe` `extend-expect`. Otherwise the gather emits
  `a11y:matcher_not_registered` (MAJOR). A `setupFiles` the gather cannot
  read statically, and a missing or invalid `package.json`, are **notes**:
  the audit could not judge them, so it claims nothing.
  `tooling_configured.a11y` means an axe package is present.
- **`lighthouse_budget`.** Only root `lighthouserc.json` is read. A missing
  file is `missing_config` and an unparseable one `invalid_config` (both MAJOR,
  exit 0). The two byte budgets — `resource-summary:script:size` ≤ 307200 and
  `resource-summary:total:size` ≤ 512000 bytes — are each `budget_missing`
  (MAJOR), `budget_not_blocking` (MINOR: not at `error`, or no numeric
  `maxNumericValue`) or `budget_too_loose` (MINOR: above the limit; exactly the
  limit passes). The timing assertions #960 rules out as flapping — LCP, TBT,
  CLS and `categories:performance` — at `error` are
  `timing_assertion_blocking` (MINOR), and a non-empty `preset` is
  `preset_present` (MINOR). `warn` and `off` are never findings.
  `tooling_configured.lighthouse_budget` means the file exists and parses.

The Playwright gate has no audit here. The `development-react` dispatcher routes
each of the two tools as one group to `react-webui-quality-advisor` (#1948), via
its executable `plan-dispatch.zsh`. The agent applies only the mechanical edits —
a setup-file matcher import, `jq` edits to `lighthouserc.json` re-parsed after
each one — and escalates a missing axe package, a missing or invalid config and a
preset, since those need npm, CI or a judgment call.

### Deployment — GitOps promotion and immutable references (#1189)

A deployable reaching a cluster is the last link in the polyrepo chain above,
and this family holds positions on it rather than leaving each repo's CI to
invent one. They are stated here in the family's own words, with their
rationale, so a reader can disagree with them explicitly.

**Argo CD, with Helm charts and Kustomize overlays, is the GitOps mechanism —
and it is recorded here as audited-aligned.** The `Application`,
`ApplicationSet` and `AppProject` resources, the charts and the overlays are
`development-kubernetes`'s to own; this section adds no new mechanism to them.
It says so explicitly because an unexamined agreement and an examined one look
identical from the outside: recording it as *checked* is what lets the next
position audit skip it instead of re-deriving it. **The marker is scoped, not
open-ended:** it records that the #1061 position audit (2026-08) compared that
resource surface, as `development-kubernetes` ships it today, against this
family's position and found them aligned. An audit result is evidence about the
thing it examined, and stops being evidence when the thing changes — so the
marker carries an explicit invalidation rule rather than an implied one: **a
change to those resources must strike this marker in the same pull request.**
Re-dating it instead is allowed only where that same pull request actually
re-compares the changed surface against this position, and the new date must
name the audit that did so — otherwise re-dating is the cheaper edit and would
quietly convert an unexamined agreement back into an examined one, which is the
precise failure this marker exists to prevent. **Once those resources have
changed**, the marker stops being evidence until it is struck or honestly
re-dated, and the next position audit re-derives alignment instead of
inheriting it; while they are unchanged the marker stands and the audit may
skip it. A marker whose expiry nobody is responsible for noticing is worse than no
marker, because it licenses exactly the skipping it can no longer justify.

**The infrastructure repo is the only path to the cluster.** An application
repo builds and publishes an immutable, versioned image, and never writes to a
cluster itself; a version change reaches the cluster as a **pull request
against the infrastructure repo**. *Rationale:* that single rule is what turns
"we use GitOps" from a tooling preference into an auditable property — every
change running in a cluster has a review, an author, and a revert, and the
question "why is this running?" is answered by `git log` rather than by
reconstructing who ran what from a CI transcript. *Its cost, stated plainly:* a
version bump becomes a second pull request in a second repository, which is
slower than pushing from the application repo that just built the image — and
that slowness is the point. A promotion that cannot be reviewed is not cheaper,
it is only faster to get wrong.

**An infrastructure-repo manifest references a service image by an immutable
`<image>:<semver>` tag.** In the polyrepo default this document assumes,
`<image>` is the single image a bootstrapped repo mints —
`ghcr.io/<owner>/<repo>`, one per repo — and this family states no per-service
naming rule. A repo with **more than one deployable** (the monorepo shape this
document tolerates elsewhere) is outside that assumption: it needs a
per-deployable naming rule before its images can be promoted, because pinning
two services to one reference is precisely the "several images sharing one
name" failure this section warns about below. This family does not yet state
that rule, and **until it does, the honest outcome is an explicit stop rather
than an invented convention**: such a repo is outside the **image-naming half**
of this position and nothing more — every other clause here still binds it, the
promotion contract and the mutable-tag ban included. Only what its images are
*called* is unanswered, the family neither scaffolds nor gates that, and a
human settles it before those images are promoted. No follow-up is filed, and
that is deliberate: the family will not invent a naming rule before a real
multi-deployable repo forces the question.
Nothing here contradicts this document's monorepo tolerance — a monorepo still
*bootstraps and maintains* identically; it is only image **promotion**, which
needs one name per deployable, that the polyrepo default does not answer for
it.

**A deployable version is minted on a release, not on every default-branch
merge.** Merging to the default branch produces a build; a *release* produces a
version. That is what makes the next clause a rule about naming rather than a
demand for an automatic version scheme on every merge.

**Mutable tags — `latest`, branch tags, `sha-…` — are build conveniences and
are never a deployable reference.** *Rationale:* a manifest pinned to a mutable
tag describes nothing reproducible, and two clusters syncing the same commit
can end up running different code, which defeats the audit trail the promotion
contract exists to create. What makes `<semver>` immutable is not the registry
— any tag is re-pushable — but the promotion contract itself: a released
version is built once and never re-pushed, and re-pushing one is a violation of
this position rather than an ordinary operation.

**The digest of a released image — `<image>@sha256:…` — is equally admitted,
and is strictly more precise.** The enumeration above is closed by this
sentence rather than left open: a release's semver tag and a release's digest
are the two admitted forms, and anything else is not a deployable reference.
Both are scoped to a *release* for the same reason the minting rule is: a
default-branch build also has a digest, and pinning one would promote something
no release review ever passed. The semver tag is the human-readable promotion
unit — it is what a reviewer reads in the pull request that promotes it — while
the digest is what the registry ultimately resolves to, and what `cosign`
signs. Naming both is not a hedge: the tag says *which release*, the digest
says *which bytes*.

**A release publishes its `<semver>` tag.** This is the one obligation the
position places on a *publisher* rather than on a manifest, and it is stated
because the rest of the section cannot be derived without it: a release that
publishes only a digest has minted no promotion unit, so there is nothing for
the promoting pull request to name in human-readable form. That is the clause
the ko path currently fails, below.

This rule and the digest-pinned **base** image are not in tension either: they
pin **different objects for the same reason** — a base-image digest pins what a
build consumed, a service reference pins what a cluster runs — so that "what is
running" has exactly one answer.

**Status: the two shipped publish paths fall short in different ways, and only
one of them breaks a rule.** The Go/ko path publishes no `<semver>` on a
release, so it fails the publishing clause above; the Docker path publishes the
right name but leaves it indistinguishable from four conveniences, which breaks
no rule and is a documentation gap. Both are recorded here rather than implied
closed, and **#1208** is the follow-up that closes them:

- The **Go/ko path publishes an admitted reference but no promotion unit.**
  Precisely: its publish step captures the digest that `cosign` then signs, and
  a digest *is* one of the two admitted forms above — so the ko path is not
  simply off-position. What it never publishes is a **`<semver>` tag**, because
  the step passes no `--tags` alongside `--bare`
  (`development/skills/bootstrap/templates/languages/go/.github/workflows/ko-image.yml.tmpl`,
  the step running `ko build --sbom=spdx --platform=linux/amd64,linux/arm64 --bare ./...`).
  Passing no `--tags` is not the same as publishing no tag: ko applies its own
  default of `latest`, so what a release actually carries today is a signed
  digest plus a mutable `latest` — an admitted reference and a build
  convenience, and no promotion unit between them. That is a failure of the
  publishing clause above — *a release publishes its `<semver>` tag* — and it
  is the only rule either shipped path actually breaks. **The defect is on the
  release leg**: on a default-branch merge, publishing no version-shaped tag is
  exactly what the minting rule requires, so #1208 adds the release's
  `<semver>` on the release leg **only** — minting a version on every merge
  would violate the very rule this status note is measured against. One
  consequence to decide rather than discover: ko's `--tags` **replaces** the
  default rather than adding to it, so passing `<semver>` alone withdraws the
  `latest` that ko releases carry today. #1208 records that withdrawal as
  intended for the ko path. It is a real difference from the Docker path below,
  where the equivalent names are kept — the asymmetry is deliberate, and it is
  stated here so it does not read as an oversight.
- The **Docker path mints only mutable references on a default-branch merge** —
  `type=ref,event=branch`, `type=sha,format=short,prefix=sha-` and
  `type=raw,value=latest,enable={{is_default_branch}}`, with the `type=semver`
  patterns firing only on a release tag. That half is consistent with the
  minting rule above; what it means in practice is that a default-branch merge
  publishes **no name a manifest may use** — it does produce a digest, but not
  a *release's* digest, and the admitted forms are scoped to a release. That is
  a fact worth stating rather than a defect to repair. The tag lists live in
  `development/skills/bootstrap/templates/public/.github/workflows/quality-public.yml.tmpl`
  and
  `development/skills/bootstrap/templates/private/.github/workflows/quality-private.yml.tmpl`.
- The **Docker release leg publishes the right name among several unlabelled
  ones.** It does mint the immutable `<semver>`, so unlike the ko path it is
  not missing a promotion unit — but it publishes floating `latest`, `<major>`
  and `<major>.<minor>` beside it, and `sha-<short>` as well (`type=sha`
  carries no event restriction, so it fires on a release too). Reading the
  registry, nothing distinguishes the one name a manifest may use from the
  four that are conveniences.

  **This is a labelling gap, not a rule violation, and the distinction decides
  what #1208 does.** Publishing a mutable tag breaks nothing above: the
  position constrains what a *manifest may name*, and explicitly calls mutable
  tags legitimate build conveniences. So the fix is not to withdraw
  them — already-bootstrapped repos pull those names, and removing them would
  break consumers for a clarity the documentation can deliver instead. #1208
  therefore **labels** the published names wherever a consumer reads them, and
  changes no Docker tag on either leg.

  The names are described for consumers in
  `development/skills/bootstrap/templates/common/SETUP.md.tmpl`, whose release
  row reads `` `1.2.3`, `1.2`, `1`, `latest` (if not prerelease) ``. That row
  is a derived document rather than the mechanism; the tags themselves come
  from the `type=semver,pattern={{major}}` and
  `type=semver,pattern={{major}}.{{minor}}` entries in the two workflow
  templates, plus `docker/metadata-action`'s default `latest=auto` — neither
  template sets a `flavor:` key — which is what mints `latest` on a
  non-prerelease release and what the row's "(if not prerelease)" qualifier is
  reporting. So "which of these may a manifest name?" is a real question, and
  the answer above is the full `<semver>` (or the digest) and nothing else.

**Each plane gets its own namespace, and traffic direction is enforced by
NetworkPolicy** — an application service reaches a control-plane service only
through that service's published API. *Rationale:* the polyrepo rule already
says a deployable is held together by a contract rather than by proximity; an
enforced namespace boundary is what makes that true at runtime instead of on
paper, and it turns "don't reach into the control plane" from a review comment
into a packet that does not arrive.

**Configuration arrives as environment variables; secrets are never baked into
an image and never committed to Git**, reaching the workload through an
operator that syncs them from the secrets store. *Rationale:* it is what makes
the immutable-image rule hold — an image carrying environment-specific
configuration is not one artifact promoted across environments, it is several
images sharing one name. And a secret committed to Git is unrevocable by the
mechanism that put it there, because the promotion contract's own audit trail
preserves it forever.

**The direct-to-cluster gate is stated here but specified elsewhere.**
Whether bootstrap fails an application repo that carries a direct-to-cluster
deploy step is settled — it **does**, as of **#1206**, which got room for its
own detection heuristic and its own coverage rather than being folded in here.
Bootstrap ships `scripts/check-no-cluster-deploy.zsh` plus the
`no-cluster-deploy` required status context into every application repo; this
section states the positions that gate is built *to*, and the gate's own header
states its closed v1 command set, its three exemptions and its known gaps.

**What enforces the rest, stated plainly, because "a gate exists" is easy to
over-read.** The promotion contract's ***app-repo* half only** is enforced, by
the gate #1206 shipped: it fails a pull request whose workflow `run:` body
writes to a cluster. It reads workflow text, so a deploy reached through a marketplace
action, a reusable workflow or a shell script is **not** caught — a pass means
no cluster-writing command appears literally in a workflow, not that the repo
never writes to a cluster.
On the manifest side, `kube-linter` already flags a `latest` tag (see the
`development-kubernetes` responsibilities below), which is that partial
coverage of the mutable-tag rule; a branch tag or a `sha-…` pin in an
infrastructure manifest has **no** automated enforcer, and neither does the
plane-per-namespace or configuration/secrets position. Those are stated
positions awaiting mechanism, not shipped guarantees.

Building any of that — a bootstrap scaffold, an advisor, a review dimension —
is a separate and currently unscheduled concern, exactly as it is for the
Messaging and Browser UI positions above. This section states the positions
that machinery would be built *to*. **One** gap is called out by name here
because it already has a follow-up filed — the publish-path gap (#1208). The
rest are unbuilt rather than in-flight, and none of them should be read as
realized merely because the status note above happens to discuss the publish
paths.

### Identity and authorization — OIDC at the edge, claims as the only input (#1186)

Every position above assumes a service that knows who is calling it. Until now
this document never said so, which made identity the assumption underneath the
resilience, ops and contract positions that nobody wrote down — and an unwritten
assumption is most expensive exactly here, because each adopter fills it in
privately and inconsistently, and the gap is invisible until something is
already exposed. This section states the family's position in its own words,
with its rationale, so a reader can disagree with it explicitly.

**OIDC at the edge, with Keycloak as the provider and PKCE for browser flows.**
*Rationale:* one blessed path with one good default, applied to identity. A
second admitted provider is a permanent maintenance and expertise cost paid in
every repo and every review, and identity is the last place this family wants
two half-understood integrations instead of one understood well. PKCE rather
than an implicit or secret-bearing flow because the clients this family
scaffolds — browsers and native apps — cannot keep a secret, so a flow that
assumes they can is a flow whose security story is fiction.

**Tenancy is modelled as Keycloak Organizations in a single realm; a per-tenant
realm is the deliberate exception, not the default.** *Rationale:* realm-wide
settings — token lifetimes, password and session policy, client registrations —
are then configured once and hold for every tenant, instead of drifting into N
slightly different realms that nobody can diff. A tenant that genuinely needs
its own issuer still gets one, but as a decision someone makes and records,
rather than as the shape the system falls into by default.

**The access token is a JWT carrying the tenant identifier and roles as claims,
and those claims are the authorization input.** A service never derives tenant
or role from client input, a path parameter, or a header it did not validate.
Where a request *also* names a tenant — a path segment, a query parameter, a
header — it is **compared against the claim, and a mismatch is rejected**, never
silently overridden. **And where the token carries no tenant claim at all** — the
background-work case the service-to-service clause below admits — **a request
naming a tenant is rejected too**; a caller that must act for a tenant obtains a
token that asserts it, rather than naming one the token does not carry. Without
that second branch the comparison has nothing to compare against, and the only
remaining behaviour is to trust what the caller typed. **A token asserts exactly
one active tenant**, so the comparison is equality and never set membership: a
caller who belongs to several organizations obtains a token per tenant rather
than one naming all of them. *Rationale:* anything the caller can type, the caller can
change. A tenant identifier taken from a path segment is a request for data, not
a statement of identity, and treating one as the other is the shortest path from
a working system to a cross-tenant read. Signed claims are the only inputs whose
value survives an adversarial caller. The rejection half matters separately:
quietly serving the claim's tenant when the caller asked for another one answers
a different question than the one asked, which is a wrong answer wearing the
clothes of a right one. This clause is about *caller-supplied* input only —
resource-level checks a service makes against its own state (does this order
belong to this customer?) are untouched by it.

**The service validates and authorizes; a gateway may validate first, but never
instead.** Validation is **issuer-aware** and happens **inside the scaffolded
service** — the issuer is resolved per request rather than bound once at
startup, so a tenant served from a dedicated issuer stays supportable without a
code change. **Per-request resolution selects from a configured allowlist of
issuers; the token's own `iss` claim chooses among them and never introduces
one.** *This bound is the whole safety of the clause:* an implementation that
fetches signing keys from whatever issuer the token names accepts any token from
any issuer that serves a valid JWKS document, which is not weaker validation but
none at all. **Validating** means, at minimum: the signature against that
issuer's published keys, using an expected algorithm rather than the one the
token asks for, plus `iss`, `aud` and expiry. There is **no trusted-header
mode**: not in local development, not on service-to-service calls. *Rationale:*
the earlier framing — validation at
the gateway, authorization in the service — put the security-critical step
outside everything this family scaffolds, which meant the family shipped
nothing that enforced it and had nothing to review. A gateway check is defence
in depth, and defence in depth is worth having; it is not a substitute for the
service knowing who is calling it. Two consequences follow, stated out loud
rather than left to be discovered:

- **Local development runs against a dev issuer or a signed dev token, never a
  bypass switch.** A flag that turns validation off is a code path that exists
  in the shipped binary, and the difference between "off in development" and
  "off" is one misread environment variable. **The issuer allowlist above is
  environment-scoped configuration, and a dev issuer belongs only in a *local*
  development allowlist** — every deployed environment, a shared development or
  test cluster included, admits only that environment's own provider — an issuer
  operated on the same footing as the workloads it serves, never a locally-run
  or statically-keyed stub. An allowlist
  admitting a dev issuer anywhere deployed is this same bypass in another form,
  and a more dangerous one, because a reviewer looking for a switch will not
  find it anywhere in the code.
- **A service-to-service call carries either the propagated caller token or a
  client-credentials service-account token** — the former when the work is
  being done on behalf of a user, the latter for background and system work,
  and the service-account token carries a tenant identifier only when it is
  genuinely acting for one tenant. A background job that claims a tenant it is
  not acting for is indistinguishable, downstream, from a compromised one.

**The ops surface is outside the token rule — but only on the management port.**
`/info`, `/health`, `/health/live`, `/health/ready` and `/metrics` are exempt
**when, and only when, they are served on the separate management port** of the
ops surface (#688). **The port is the condition, not a description of where
those paths happen to live:** the same five paths mounted on the public
application port are subject to the token rule like any other endpoint, and a
carve-out read as a path allowlist would exempt exactly the case that is
actually exposed. The boundary around the management port is drawn by the
deployment layer's `NetworkPolicy` — the port restricted to the kubelet and the
monitoring namespace — as the ops-surface position (#688) states, and
consistently with the plane-per-namespace position above, which draws boundaries
the same way without speaking about this port. *That boundary is a position, not
a shipped guarantee:* nothing in this family verifies that the policy **scopes
the management port** to the kubelet and the monitoring namespace —
`kubernetes-security-reviewer` flags a namespace carrying no policy at all, not
a policy that admits everything — so a management port reachable beyond those
two is an unbounded hole this carve-out does not license. *And the carve-out is stated
because it is load-bearing for enforcement, not as an aside:* without it, a
deepened security reviewer reads every kubelet probe as an endpoint missing
authorization, and the dimension drowns in false positives on its first run.

**A client that runs on a user's device is a public client.** Any such client —
whether it is the repo's only artifact (a CLI, a SwiftUI app with no server) or
one of several shipped alongside a service — uses **PKCE**, ships **no client
secret in the binary**, keeps the token in the **platform keystore**, and
**never uses a claim as a local authorization decision**. The obligations follow
the artifact, not the repo shape: a service repo that also ships a CLI *that
acquires a token* owes them for that CLI, which is the same rule the enforcement
subsection below applies when it points the client checks at the Go and Python
reviewers. A CLI that never authenticates — a formatter, a codegen or build
tool — is not a client at all, and owes none of them. **In a browser, where
there is no platform keystore, the shell holds the token in memory only — never
in `localStorage` or `sessionStorage`** — and re-acquires it from the provider
rather than persisting it; that is the storage rule #1326 implements, not one it
gets to choose. **The confidential-client case is the service's, and only the
service's:** the client-credentials service-account token required by the
*service validates and authorizes* clause needs a confidential client, whose
secret reaches the workload through the
secrets operator per the Deployment position above and is never baked into an
image. The distinction is the device, not the language: a secret is
confidential only where nobody can read it off the machine it runs on.
*Rationale:* a secret shipped to a user's device is a published secret, and a
keystore is the one place an operating system will defend on the application's
behalf; browser storage that survives a tab close is readable by any script that
ever gets injected into the page, which is why in-memory is the only admitted
form there. The claim rule is the one most often gotten
wrong: claims are the server's input, and a client that gates its own UI on one
is enforcing nothing — hiding a control the server would refuse anyway is fine
as presentation, and is not a security boundary. This is deliberately not a
services-only position, because the family's own adopter path includes repos
with no server at all, and silently excluding them would hand those adopters
the worst outcome this family can produce: a practice it intends to deliver,
omitted with no error, no warning, and nothing to search for later.

**Realization and enforcement — what ships where.** The criterion that decided
this is recorded here because the family should own it as a reusable rule: *a
position gets a reviewer when a violation is visible in a diff, and a template
when a service cannot comply without boilerplate.* Both are true of this one — a
missing validator or a tenant read from a path parameter is visible in a diff,
and no service does issuer-aware validation without scaffolding — so this
position gets both. Neither is built here. Six realization children and one
enforcement child are filed under epic #1058:

- **#1321** (Go), **#1322** (Java), **#1323** (Spring) and **#1324** (Python) —
  the service realizations: in-process issuer-aware validation, claim
  extraction, and the authorization seam.
- **#1325** (Swift) — the client half: PKCE, the platform keystore, and no
  claim-based local authorization decision.
- **#1326** — the SPA shell owns session and auth acquisition for the whole
  page, so a remote never runs its own login flow; the shell↔remote context
  object's own shape stays the MFE contract's concern — normatively the
  *The `mfe-contract/v1` contract (#1123)* section above, whose `AuthContext`
  applies this position, with
  `docs/superpowers/specs/2026-07-27-mfe-app-family-design.md` as its rationale
  record — not here.
- **#1327** — the single enforcement child, which deepens the existing
  **`security`** dimension in four reviewers:
  `development-go/agents/go-security-reviewer.md`,
  `development-java/agents/java-security-reviewer.md`,
  `development-python/agents/python-security-reviewer.md`, and Swift's
  unprefixed `development-swift/agents/security-reviewer.md`. **The four do not
  all get the same checks, and the split is keyed to the artifact under review,
  not to the language:** a repo that ships a server gets the *service*
  behaviour — issuer-aware in-process validation, the issuer-allowlist bound,
  the claim-source and mismatch-rejection rules, no trusted header — and a repo
  that ships a device client gets the *client* behaviour — PKCE, no client
  secret in the binary, the platform keystore, and no claim-based local
  decision, all four. A repo that ships **both** gets both halves; a repo that
  ships **neither** — a library, a build plugin, anything that never acquires a
  token — gets neither, and the absence of a validator in it is not a finding.
  *A CLI is not automatically in that bucket:* a CLI that acquires a token is a
  device client and owes the client half, while one that never does — a
  formatter, a codegen or build tool — sits in the neither bucket like a
  library — **token acquisition is the key, not the artifact's name**. That
  artifact keying matters in both directions: a Go or Python CLI *that
  authenticates* is a public client this position covers
  explicitly, so its reviewer owes the client checks too; and Swift gets **only**
  the client half here, **because this position files no Swift service
  realization for service checks to point at** — not because a Swift artifact
  cannot be a server. Swift is a service language elsewhere in this document,
  and when a Swift service realization is filed the artifact rule applies to it
  unchanged. The review work is nonetheless deliberately
  **one** issue rather than four, because it is one pair of behaviours written
  four times and four issues would produce four divergent readings of the same
  clause.

**Node is a named gap, not an exclusion.** This document treats Node as a
blessed service language and ships an ops-api reference for it, so the position
applies to a Node service exactly as it does to a Go one — but no Node
realization child is filed here. That is a stated gap rather than a decision
that Node is out of scope, and the honest outcome is to say so rather than to
leave a reader inferring either coverage or exemption from silence.

`kubernetes-security-reviewer` and `bootstrap-security-reviewer` are
**excluded**, for reasons about their artifacts rather than their importance —
and the second exclusion is **narrower than it first looks**. The first reviews
cluster manifests, which carry no token validation or claim extraction. The
second reviews CI and bootstrap configuration, most of which likewise carries
none — but *not all*: the shipped `apim/apiproxy.yaml` declares an auth policy,
which is an identity decision in a bootstrap artifact. The exclusion therefore
covers workflow and scanner configuration only, and that file's auth policy is
deliberately left unreviewed **for now** because #1328 is repairing it; a
reviewer pointed at a file that is known-wrong and already being fixed reports a
finding nobody can act on. **That deferral ends only when the template repair
and the reviewer check both ship, and
that is an obligation on #1328, not a prediction about it:** #1328 must carry,
as an acceptance criterion, the addition of an apim auth-policy check to
`bootstrap-security-reviewer` — if it does not carry that today, it is added
before the template repair merges. Stated as an obligation because "#1328
lands" is satisfied equally by the intended outcome and by a template-only
repair, after which the reviewer never gains the check and this paragraph would
read as though the gap had closed itself. Until the template repair ships,
bootstrap keeps emitting the contradicting file into new repos; until the
reviewer check ships too, nothing catches an adopter reintroducing it.
`development-react` ships
no security reviewer, and `development-javascript`'s `js-security-reviewer`
(#1071) carries none of this position's checks — its deepening is #1941 — which
means **#1326's browser in-memory storage rule ships with no reviewer at all**,
and the SPA half of this position has no review dimension until #1941 lands. And
`development-spring` ships no review panel of its own — a Spring repo is
reviewed by the Java panel, so #1323's realization is enforced by
`java-security-reviewer` rather than by a Spring reviewer that does not exist.
**The dimension enum under the *Review finding schema* section is unchanged** —
the existing `security` dimension is deepened, not extended — and that is said
explicitly here because the enum is a cross-language contract shared by every
review panel and the consolidator, so leaving it unsaid would invite a later
pull request to extend it in passing.

**Status: one shipped artifact contradicts this position today.**
`development/skills/bootstrap/templates/common/apim/apiproxy.yaml.tmpl` carries
an `auth:` policy of `type: apikey` under the comment `The gateway validates the
caller; the service trusts the gateway.` — and it is *shipped*, emitted into
every bootstrapped repo that gets an `apim/` directory. **Both halves contradict
this position, and #1328 must repair both.** The comment is precisely the
framing the gateway clause above replaces; the policy is worse than a comment,
because selecting API-key auth at the edge means no OIDC token reaches the
service at all, which defeats *OIDC at the edge* and *claims as the only input*
independently of what any comment says. It is a **rule violation, not a wording
gap**: an adopter following it builds the trusted-header mode this position
forbids. **#1328** is the follow-up that repairs it. Recording it here rather than leaving it implied
is the same discipline the Deployment position applies to its own publish paths:
a position that does not name what already contradicts it reads as a clean bill
for everything the family ships.

Identity-provider operations, credential and recovery policy, and tenant
onboarding are outside this position: none of them is something a plugin
scaffolds. Multi-tenancy data scoping — how a validated tenant claim constrains
what a query returns — is #1187, which this section unblocks rather than
answers. As with the Messaging, Browser UI and Deployment positions above, this
section states the position that machinery would be built *to*. Three coverages
exist today, and each is narrower than it looks:

- The **Go, Java and Python** `security` reviewers carry a missing-authorization
  check **scoped to state-changing handlers** — Swift's carries none at all. So
  an unauthenticated *read* is largely uncovered even where the check exists,
  which is the case this section headlines as the shortest route to a
  cross-tenant read: #1327 both deepens that check and widens it. **Java's is
  the partial exception** — it also flags an unprotected actuator-style
  diagnostics or debug endpoint, which is a read-side finding — and that line
  needs **reconciling against the ops carve-out above**, since the management
  port's `/info`, `/health*` and `/metrics` are exactly actuator-style
  diagnostics that the carve-out exempts. That reconciliation is #1327's work
  too, not something the deepening starts from a clean slate on.
- The **Go, Java, Python and Swift** reviewers all flag a hardcoded credential,
  which is the **no client secret in the binary** obligation — Swift's naming
  the OAuth case explicitly, the other three generically. #1327 deepens that
  bullet rather than adding a second check beside it.
- **Swift's alone** flags a token kept in `UserDefaults` rather than the
  Keychain — the **platform keystore** obligation, covered for Swift and nowhere
  else.

Everything else is unenforced: issuer-aware validation, the issuer-allowlist
bound and its environment scoping, the claim-source rule, the mismatch-rejection
rule in either branch, the no-trusted-header rule, the **PKCE** and
**no-claim-as-a-local-decision** obligations everywhere, the platform-keystore
obligation outside Swift, and #1326's browser in-memory storage rule — which, as
noted above, has no reviewer to deepen at all. **Nothing in this section is
enforced beyond the three coverages just named.** Read the rest as a stated
position awaiting mechanism rather than a shipped guarantee.

### Cross-repo Claude: the big-picture problem

A Claude session in one repo cannot see siblings by default, and in a
polyrepo world most non-trivial tasks span at least one producer and one
consumer. Patterns we lean on, ranked by leverage:

1. **Contract repos as the source of truth.** Most cross-repo work
   doesn't actually need both implementations — it needs the contract.
   If the producer's `contracts/` is prominent and complete, the
   consumer-side Claude reads one file and proceeds. This is the highest
   leverage and the cheapest to set up.
2. **Parent-workspace folder.** Check out related repos as siblings under
   a parent (e.g. `~/work/product-x/{frontend-cart, backend-orders,
   design-system, contracts}`) and launch Claude from the parent.
   `Read` / `Grep` / `Bash` cross repo boundaries trivially when invoked
   above them. Cheap, works for tens of repos.
3. **Workspace manifest.** A small file declaring the constellation:
   which repos belong, their roles, where their contracts live. Lets a
   skill validate that a breaking change has been propagated to all
   consumers, and lets a constellation's conventions be applied from one
   place. **Realized as `.claude-workspace.yaml`** — see
   [The `claude-workspace/v1` contract](#the-claude-workspacev1-contract),
   and the how-to *Set up a composition repo* — with one placement rule that the
   generic description above leaves open: the manifest lives in the
   **composition repo**, never in a member repo, and its presence there
   *is* the composition topic marker (**registered with #1747**), so a
   member repo carrying one would be detected as a composition repo. `claude-workspace/v1` realizes the
   constellation and promotion halves; consumer-propagation checking is
   not part of it.
4. **MCP server for cross-repo indexing.** Indexes contracts across the
   org's repos and answers "who consumes `POST /orders`?" or "which
   services depend on `@design-system/button`?" Higher build cost; the
   only path that scales to hundreds of repos.

The leverage stack is the order of investment: get the contracts right,
then the parent-workspace pattern handles 80% of cross-repo work, then a
workspace manifest formalises the convention, then MCP for scale. Don't
build (4) before (1) — without prominent contracts, an indexer indexes
the wrong thing.

### What this implies for the plugin family

Each piece below is captured at the right level of detail in #174; the
plugin-family implications:

- **Bootstrap** detects every outward-facing surface in the repo and
  installs the matching breaking-change detector. It also generates
  `contracts/` + `CONTRACTS.md` from templates.
- **Approver** policy templates gain an `## API stability` section
  evaluated for every PR that touches a contract artifact.
- **Language plugins gain a library mode** — `--library` (or auto-detected
  from `publishConfig` / `[project].version` / `Cargo.toml [package]
  .publish`, etc.). Library mode applies stricter public-API gates,
  semver enforcement, and a different coverage / test-quality
  expectation (more public-API snapshot, less integration).
- **The design-system case is a library at the constellation scale** —
  same library-mode bootstrap, but with the additional expectation that
  visual-regression tests (Chromatic, Percy, or equivalent) sit in the
  test mix.

This section frames the *why*; the *how* lives in #174 and in the
per-language policy templates.

## Responsibilities

### `development` owns

- Generic skills: `bootstrap`, `commit-message`, `git-branch-naming`,
  `cleanup`, the `maintenance` orchestrator (layout under "Dispatch
  model" below).
- Shared scripts that operate on detected state without language
  knowledge: `detect-stack.sh`, `merge-gitignore.sh`,
  `branch-protection.sh`, `preflight.sh`, and Step 4.5's per-tool setup scripts
  (`setup-sonarcloud.sh`, `setup-sonarqube.sh`, `register-runner.sh`,
  `setup-snyk.sh`, `enable-github-security.sh`).
- Policy text: Zero Tolerance standard definitions (the 90/0/A thresholds
  and the layered enforcement model — Sonar gate + CI `coverage-floor` +
  pre-push hook), security thresholds, `.snyk` ignore conventions.
- The **dispatch JSON schema** (see below) — the contract every
  language plugin and topic plugin reads and writes.
- **Plugin-level hooks** registered via `development/hooks/hooks.json`. These
  load for every installer of the `development` plugin, and they differ in how
  they are gated — state each one's actual trigger rather than assuming
  opt-in:
  - `PostToolUse`/`Bash` → `skills/cleanup/scripts/cleanup-hook.sh`. **Not**
    opt-in: it runs on every Bash call and `exec`s `cleanup.sh` (switch to main,
    pull, prune stale remote-tracking refs, delete merged local branches, and
    **force-delete** squash-merged ones whose upstream is gone) whenever the
    command string *contains*
    `gh pr merge` — an unanchored match, so a compound command or even a grep
    counts — and the tool response reports `exit_code: 0`. An absent `exit_code`
    fails closed.
  - `PreToolUse`/`Agent` → `hooks/switch-fable-to-opus.zsh`, the
    `switch_fable_to_opus` model redirect (see "Agent model selection"). Inert
    unless that variable is truthy.

  **New hooks must default to inert**, since they load for every installer;
  the cleanup hook predates that rule. Hook scripts also deliberately omit
  `err_exit` (see "Scripting conventions"): a non-zero exit from a `PreToolUse`
  hook is user-visible and exit 2 outright *blocks* the tool call, so a
  **`PreToolUse`** hook must never die on the way to a decision. A `PostToolUse`
  hook is less exposed and may still exit non-zero.
- This `ARCHITECTURE.md`.

### `development-<lang>` owns

- Language-specific skills: `fix-ruff-findings`,
  `fix-snyk-findings`, `improve-test-coverage`, etc.
- Language-specific agents (with `model:` declarations chosen per
  task; see "agent model selection").
- Knowledge of language idioms (e.g., for Python: `with` vs
  `contextlib.suppress`, `StrEnum`, adjacent-string-literal SQL).
- Language-specific tool invocations (`ruff check --fix`, `pytest`,
  `go test`, `swift test`).
- The language's canonical container path when one exists
  (see "Language-first principle" above) — Spring Boot's
  `bootBuildImage`, Python's distroless multi-stage, Go's distroless
  static, etc.

### `development-<topic>` owns

- Topic-specific skills for the cross-language part of the topic
  (e.g., `development-container`: `respond-to-cve-findings`,
  `migrate-to-distroless`, `refresh-pinned-digests`).
- Topic-specific agents (same model-selection guidelines).
- Knowledge that applies regardless of which language the project
  uses (e.g., for containers: multi-arch QEMU patterns, cosign keyless
  OIDC, SBOM attestation formats).

### What language plugins and topic plugins **must not** own

- Detection (always handled by `development`'s `detect-stack.sh`).
- Cross-language policy (lives in `development`).
- Cross-plugin helpers (`development` is the canonical source; see
  "shared helpers" below).
- For topic plugins: anything a language plugin can do better
  (see "Language-first principle").

### `development-kubernetes` owns

Kubernetes manifests, Helm charts and values, Kustomize overlays, and
Argo CD `Application` / `ApplicationSet` / `AppProject` resources.

It does **not** own Dockerfiles or image builds — language-first puts
those with the language plugins and later `development-container` — nor
cloud provisioning, nor application code of any kind.

**Mechanism here, policy in the consumer.** The plugin knows how to run
checks; the repo under test declares what to check for, at
`policies/kyverno/**/*.{yaml,yml}`. That glob — **not** the mere
existence of the `policies/kyverno/` directory — is the contract: the
skip condition is **no matching files**, so an empty (or `.json`-only)
policy directory skips exactly like an absent one, and a repo that
writes its policies as `.yml` is enforced rather than silently ignored.

When nothing matches, the policy step **skips and reports "no policies
declared"**. *That absence* is never an error — a public plugin has to
work in a repo that has no opinions yet. The guarantee scopes to the
absence and nothing else: when policies **are** declared, violations
**fail** the step, or the mechanism would be decorative. So does a declared set
the pinned Kyverno CLI **cannot evaluate** — policies written only in kinds it
does not know (Kyverno 1.14's `ValidatingPolicy` and friends) fail rather than
skipping, because that absence of a *matching file* is the one and only skip
condition; anything else would be a green check over unenforced policies.

The plugin ships **no policies of its own**: generic hygiene (probes,
resource limits, non-root, `latest` tags) is `kube-linter`'s job, and two
tools enforcing one rule means two places to silence a false positive.

**No approver agent**, following `development-claude-plugin`: a cluster
definition is the origin of everything running on it, so a human
approves. Note this is *not* the same as no auto-merge — the Maintenance
App cannot approve its own pull request, so a human approval is
structurally required, and auto-merge armed afterwards fires only once
that approval lands.

**One deliberate exception to the `missing_tooling` rule.** The family default
builds `missing_tooling` from `tooling_configured` entries that are `false`, and
dispatches the tool's agent to say "here's how to add it". This plugin exempts
`policy` and `policy_tests`: a repo with no file matching
`policies/kyverno/**/*.{yaml,yml}` has not failed to
configure a tool, it has declined to declare opinions — which is the whole point
of mechanism-here-policy-in-the-consumer — so surfacing it would re-emit the
adopt-Kyverno recommendation the charter forbids. Every other **known** `false` entry
populates `missing_tooling` normally; an **unknown** key arriving `false` is the
`tooling_configured` face of routing drift and is escalated via
`human_action_required` instead, never listed as missing tooling. Plus one
narrower point the dispatcher records in full: `manifest_validation` is **presence detection**, not
configuration, so it cannot be `false` on a payload that reached the dispatcher
at all (the gather and the topic marker share one recipe). Should one ever
arrive, that is a payload-contract break the dispatcher **escalates** via
`human_action_required`, never a `missing_tooling` entry recommending
kubeconform to a repo that has no manifests.

A repo declaring `primary: kubernetes` in `.maintenance.yml` **selects this
plugin for maintenance dispatch**; the primary/auxiliary model already permits a
topic to be primary, so no new mechanism is needed. The *bootstrap* half is
narrower, and the two must not be conflated: bootstrap emits the gate —
`scripts/k8s-gate.zsh`, the one-job workflow that runs it and the `gate:` key it
records in `.maintenance.yml` — and calls `branch-protection.sh --iac-only kubernetes`
for the kubernetes marker with an **empty resolved language set**. There a recorded `primary:` can
**veto** the path (any other value takes the repo off it) but never **grant**
it, so a declaration alone does not entitle a repo to the pipeline. The mixed
repo — the marker plus a stray tooling language — is deferred to #1193.

**#1152 landed the first half**: the
topic marker and `gather-kubernetes-findings.zsh` exist, so `kubernetes` now
enters the detected+supported set and such a declaration **selects this
plugin** rather than being treated as stale. **#1153 landed the second half**:
the five agents ship, so the dispatcher now **routes** each finding group to a
`subagent_type` that exists rather than escalating it to a human.
**#1154 landed the gates themselves**: the check pipeline ships, so a routed
group is now backed by a CI check that enforces the manifests on a PR rather
than by a plan alone.

"Full pipeline" here means one gate command and the **six stages** it runs —
render → schema → lint → policy → config-scan → argocd — in `scripts/k8s-gate.zsh`,
which bootstrap's `templates/iac/scripts/k8s-gate.zsh.tmpl` **emits** (#1603, #1605). The
command is recorded as `gate:` in `.maintenance.yml` (`make lint` unless the repo
records another), and `kubernetes-ci.yml`'s one job and `hooks/pre-push` both run
it. Note where they live: the script and the workflow are each a *bootstrap*
template owned by the generic `development` plugin, not something this plugin's
skills run, which is the same boundary that keeps detection in `development`. A
manifests repo has no test suite, so the language-app
gates — the coverage floor above all — do not apply to it, and bootstrap does not
render them. Branch protection still runs: `branch-protection.sh --iac-only kubernetes`
**requires the single `gate` context instead of** the language-app set (which no
workflow on such a repo would ever report) — `kubernetes-ci.yml`'s one job, which
runs those six stages since #1604 (#1606) — leaving the protection rule and the
repo merge settings auto-merge depends on unchanged. It refuses, before writing
any rule, when that workflow is absent or has no `gate` job — or when its `gate`
job carries `name:`, a `strategy:` block or a reusable-workflow `uses:`, each of
which makes GitHub report the check under another name.

### `development-opentofu` owns

`.tf` and `.tf.json` sources, module structure, provider and version
constraints, backend and state configuration, and `.tfvars` hygiene.

It does **not** own anything the modules deploy *into* a cluster — that is
[`development-kubernetes` owns](#development-kubernetes-owns), the sibling this
plugin stops at the boundary of — nor container images, nor application code of
any kind. The two IaC plugins own **disjoint file sets**, so a repo holding both
**does** detect both topics and runs both **maintenance** pipelines with no
coordination between them, now that #1160 has registered the marker that makes
the second topic detectable. The **CI** half is narrower; see the `gate`-context
collision below.

**The boundary is the FILE SET, not the resource kind**, and the two statements
above only agree because of it. Cluster resources *expressed in HCL* — a
`kubernetes_manifest`, a `helm_release` — are deployed into a cluster, but they
live in a `.tf` file, which the sibling never reads. So they stay with **this**
plugin: only manifests, charts, overlays and Argo CD resources belong to the
sibling. Reading the disclaimer as a resource-kind rule instead would open a gap
neither plugin covers, in which a privileged pod or a cluster-admin role binding
declared in HCL is deferred by this plugin's agents and never reachable by the
sibling's — reviewed by nobody.

**Ownership covers `.tf.json`; the topic MARKER does not — and that is the
recorded decision, not an oversight.** #1160 was left the choice of widening the
glob or recording why the JSON syntax is out of scope, and it **recorded**:
the marker globs `*.tf` only, in all three copies. The reason is that `.tf.json`
is a machine-*generation* target rather than a hand-authored one — no consumer
in this family emits it, and every tool in the pipeline reads it only after
`tofu init` has already resolved the module — so widening the marker would add
a detection surface with no fixture behind it, no consumer asking for it, and no
way to keep #1162's inline copy of the same recipe honest. A `.tf.json`-only
tree is therefore **owned but not detected**: the charter still governs it if the
topic fires for another reason, and nothing downstream may read the narrow glob
as an accident. Widening it later is a three-copy change plus a fixture, and it
belongs to whoever brings the first real `.tf.json` consumer.

**One plugin, both dialects.** It covers **OpenTofu and Terraform-compatible
HCL** together, on the `development-javascript` precedent (JavaScript and
TypeScript ship as one plugin rather than duplicating ~90% of their content):
the tooling is shared, the file extension is the same `.tf`, and a consumer who
has not migrated should still find the plugin useful. **It is named for
OpenTofu because that is the MPL-2.0 tool the family recommends; BUSL-licensed
Terraform is supported, not endorsed.** That is the naming decision, recorded
here so it is not re-litigated: the name states a recommendation, never a
restriction on what the plugin will read.

**Mechanism here, policy in the consumer.** The plugin knows how to run checks;
the repo under test declares what to check for, at `policies/conftest/**/*.rego`.
That glob — **not** the mere existence of the `policies/conftest/` directory —
is the contract: the skip condition is **no matching files**, so an empty (or
non-`.rego`) policy directory skips exactly like an absent one. Conftest is the
engine because it parses HCL2 *and* plan JSON, so one binary covers both the
static stage and the deferred plan stage, and the Rego stays portable if the
consumer ever runs OPA properly.

When nothing matches, the policy step **skips and reports "no policies
declared"**. *That absence* is never an error — a public plugin has to work in a
repo that has no opinions yet. The guarantee scopes to the absence and nothing
else: when policies **are** declared, violations **fail** the step, or the
mechanism would be decorative. **Policies are code and get tests**: `conftest
verify` runs the Rego unit tests, and an untested policy directory is a finding —
a **maintenance** finding, not a step failure (see the one-carrier rule below) —
because an untested policy usually matches nothing, so it passes everything and
looks like it is working.

**A declared set Conftest CANNOT EVALUATE never skips** — no-matching-file is
the one and only skip condition; anything else would be a green check over
unenforced policies, which is the same defect the untested policy has one level
down. Concretely: a `.rego` that fails to parse, a policy in a package outside
the namespaces the step invokes (Conftest silently matches nothing there, so it
passes everything), a failing `conftest verify` run, and — in the gather, which
unlike the rendered job cannot assume its toolchain — a Conftest that is not
available to evaluate them at all. The list is **open, not exhaustive**: any
other state in which a declared set went unevaluated belongs here too.

**Both consumers of that rule are bound by it too**, in the terms each has —
the same dual binding the state-encryption rule carries below, and for the same
reason. In the rendered gate's `policy` stage (#1162) the three states **fail the
stage**: it runs Conftest with `--all-namespaces`, so a rule outside `main` is
evaluated rather than skipped. The gate reads two fixed subtrees of that glob:
its `policy` stage only `policies/conftest/hcl/`, its `plan-policy` stage only
`policies/conftest/plan/`, while #1160's gather still matches the whole glob.
A `.rego` the glob matches in **neither** subtree is a declared set no stage
would evaluate, so the `policy` stage **fails** on it, naming the file — it
never skips. In #1160's gather there is no step to fail, so they are **findings**, emitted
under the configured `policy` key. (The untested-policy case is likewise a
finding rather than a step failure, but it travels under `policy_tests` — see
the one-carrier rule below.)
Stating only the CI half would leave the gather free to run Conftest, watch it
exit 0 having matched nothing, and report an empty `policy` set — the
green-over-unenforced state this paragraph exists to forbid, with
`opentofu-policy-triage` never handed the defect. **#1160 pins the Conftest
version** its gather evaluates against, and `opentofu-ci.yml.tmpl` **hard-codes the
same pin** as a step-level env var — it cannot read the gather's, because a
consumer repo's rendered workflow cannot call this plugin's scripts at all — so
the two are independent constants that **must be bumped
together**, and `tests/bootstrap-opentofu-pipeline.bats` asserts that they are equal. Nothing shares them
automatically; saying so would describe a mechanism this family does not have.

**One deliberate exception to the `missing_tooling` rule**, inherited from the
sibling for the same reason. The family default builds `missing_tooling` from
`tooling_configured` entries that are `false` and dispatches the tool's agent to
say "here's how to add it". This plugin exempts `policy` and `policy_tests`
from that default — a repo with no file matching
`policies/conftest/**/*.rego` has not failed to configure a tool, it has
**declined to declare opinions**, which is the whole point of
mechanism-here-policy-in-the-consumer, so surfacing it would re-emit the
adopt-Conftest-policies recommendation the charter forbids.

**The declared-but-untested case has exactly ONE carrier, and it is the
`policy_tests` key.** `tooling_configured.policy_tests` **mirrors policy
presence** — true whenever a `.rego` matches the glob, tested or not — because
what it reports is whether the tool is configured, and a declared policy set
configures both. The defect itself travels **solely under
`findings_by_tool.policy_tests`**, as `policy_tests:untested-policies`, never
duplicated under `policy`. Both keys stay **out of `missing_tooling`** here too:
the repo has not failed to configure a tool in this case either.

State it that way round, because every alternative is wrong in a way that costs
something. Setting `policy_tests: false` for a declared-but-untested set would
make it indistinguishable from *no policies at all*, and would drop the finding
into the `missing_tooling` default the exemption above exists to prevent.
Carrying the defect under `policy` instead would leave `policy_tests` with no
finding to carry, which is what #1160's dispatcher orders its group by — an
untested set would then never be ordering-blocking, and the tests would never get
written. Routing it through `missing_tooling` *as well* would emit one defect
twice (an "add `conftest verify` tests" entry *and* a finding group — two issues,
two PRs, one fix), while suppressing it in both places would report it nowhere at
all, and nothing else would catch it (`conftest verify` over a test-less
directory exits green, so the pipeline is silent on it too).

**In practice that leaves `missing_tooling` ALWAYS EMPTY on this topic**, and it
is worth stating as a rule rather than leaving to be derived. The other five
known keys — `format`, `validate`, `lint`, `misconfiguration`,
`state_encryption` — are **presence detection, not configuration** in their
`tooling_configured` flag (the `state_encryption` FINDING is still evaluated in
the gather — that is the 4/3 split below): the gather
sets all five from the same `*.tf` search the topic marker uses, so a repo with
no HCL never fires the marker and never dispatches. They therefore cannot
legitimately be `false` on a payload that reached the dispatcher, and one
arriving `false` is a payload-contract break escalated via
`human_action_required` — never listed as missing tooling, because "no `.tf`
found" is not "tflint is unconfigured". With those five excluded and `policy` /
`policy_tests` exempted above, no key is left for the family default to act on.

An **unknown** key arriving `false` is the `tooling_configured` face of routing
drift and is escalated the same way, never listed as missing tooling — the same
rule as the sibling.

The plugin ships **no policies of its own**, with exactly one exception, and the
exception is a **first-class check rather than a policy: state encryption**.
OpenTofu can encrypt state natively, and unencrypted state holds provider
credentials, generated passwords and connection strings in plaintext. A rule
that lives only in a consumer's policy set is a rule the consumer can forget to
write, so the plugin checks that **state encryption is configured — in whichever
form the repo's dialect provides** — and reports its absence as a finding, under
the gather's `state_encryption` key, which #1160 routes to an **advisory** agent
(→ `opentofu-security-reviewer`), **never to an auto-fixer** — an agent #1161
landed. That is the one opinion it holds, and it is held because the
failure is silent and severe.

**The check is dialect-aware, because the mechanism is not.** `terraform {
encryption { … } }` is OpenTofu-native; BUSL Terraform rejects that block, and
its users encrypt state at the backend instead (SSE-KMS on S3, and the like). A
check that demanded the block unconditionally would fire permanently and
unfixably on every Terraform-dialect repo — including repos whose state *is*
encrypted — which would make "supported, not endorsed" false in practice, since
the only way to clear the finding would be to break the tool the repo actually
runs. So what is *identical for every consumer* is the **requirement** — state
must be encrypted at rest — not the artifact that satisfies it. **Both
consumers of the rule are bound by it**: #1160 owns the detection rule for the
maintenance gather, and #1162's `state-encryption` stage must implement the same
dialect-aware rule inline in the rendered gate script — a consumer repo's workflow
cannot call this plugin's gather script, so #1162 embeds its own copy and is
just as capable of narrowing it. Both must satisfy the requirement in both
dialects — **any at-rest form the repo's own tool provides clears it, when the
repo actually uses it**, so an
OpenTofu repo encrypting at the backend is as satisfied as one using the
block — and neither may narrow the rule to the OpenTofu block alone.

**The requirement binds only where the repo owns state.** A **reusable-module
library** — a shape this charter explicitly owns ("module structure") and the
`*.tf` marker detects — has nothing to encrypt: it is `source`d by someone
else's root, where that root's backend covers the state, and an `encryption`
block does not belong in a consumed module. Such a repo can satisfy *neither*
enumerated form, so an unconditional check would fire on it permanently and
unclearably — the same defect the dialect paragraph above exists to prevent, one
repo-shape over. The check therefore **reports nothing** there: no finding in the
gather #1160 ships, and #1162's `state-encryption` stage **passes**, so the one
required `gate` context still reports.

**The exemption keys on module-library shape, never on backend absence alone.**
A **root** module that declares no `backend` block does not thereby escape — it
runs on the **implicit local backend** and owns a plaintext `terraform.tfstate`
holding exactly the credentials this opinion exists to protect, and the
`encryption` block is precisely its remedy. Keyed on "no backend block", the
exemption would clear the one case it most needs to catch.

**#1160 owns the classifier; this section states only what it must satisfy.**
Writing the rule out here would be over-reach — the shapes are many (a root with
no explicit `provider` block, a backend whose platform encrypts unconditionally
and offers no flag to scan for) and enumerating them badly is worse than
delegating them clearly. What binds is **three invariants**, and #1162's job
embeds **its own copy of the same classifier rule** — it cannot call the gather,
for the reason the pin paragraph above gives — so the two must not diverge:
(1) never emit a finding **no edit the maintainer can make would clear** — in
particular, never report a repo whose state **is** encrypted at rest in any
accepted form *visible in the sources the check could read*; that is the
fires-permanently-and-unclearably defect, and it is the one this whole rule
exists to avoid. (Read it in that unfixable sense, not as an absolute: an
unreadable `.tf` still yields a finding, because repairing the permission clears
it — see the clearability discriminator below. Read absolutely, invariant (1)
would license suppressing the check on any repo with one unreadable file, which
is invariant (2) broken and CI green where maintenance reports high severity.)
(2) never clear a repo that owns unencrypted state,
including a root on the implicit local backend; (3) resolve every shape the same
way in both consumers — **where both run**, a repo must not be a finding in
maintenance and clean in CI. (Only where both run: a repo with an application
language composes for maintenance but renders no IaC workflow at all, so there
is no CI verdict there to agree with.)

**Where those three leave a shape undecidable from source, #1160 records the
decision it took in this section** — not only inside its own script, which the
job #1162 renders cannot read. That record is the transmission path, and it is what makes
invariant 3 checkable rather than aspirational: #1163's fixtures exercise both
embeddings over the same shape set, and asserting that they agree is #1162's to
own, exactly as asserting the shared Conftest pin is.

**The classifier #1160 landed, stated as the two questions it answers.** #1162's
inline copy must answer them identically; a divergence is invariant 3 broken.

*Does the repo own state?* Yes when any non-pruned `.tf` declares a
`provider "…"` block, a `backend "…"` block, or a `cloud {}` block — each
matched at the start of a line **ignoring leading whitespace**
(`^[[:space:]]*`), exactly as the encryption forms below are. That tolerance is
load-bearing here too: `backend "s3" {` and `cloud {` are nested inside
`terraform { … }` and are never at column 0, so a copy anchored there would
classify every backend- or cloud-only root as a module library and skip the
check entirely. Configuring
a provider is a **root-module** concern — a consumed module inherits its caller's
— so that block is the discriminator, and `required_providers` inside
`terraform {}` is deliberately **not** matched, because declaring which providers
a module needs is exactly what a reusable module library does. A repo answering
no is the module-library shape the section above exempts, and the gather emits a
note saying so rather than staying silent. A repo declaring a provider but **no**
backend answers **yes** and is not exempt: it runs on the implicit local backend
and owns a plaintext `terraform.tfstate`, which is invariant (2).

Both questions are answered **repo-wide, over the union of every non-pruned
`.tf`** — not per root directory. A multi-root tree therefore resolves to a
single verdict: any owned state anywhere plus any accepted encryption form
anywhere clears the repo. That is a recorded decision, not an oversight, and it
has a known cost — a monorepo whose root A is encrypted and whose root B runs on
the implicit local backend is cleared, which is invariant (2) unsatisfied for B.
It is taken because the alternative needs per-root attribution the gather cannot
do without parsing HCL, and a half-parser that guessed block and directory
boundaries would violate invariant (1) instead, which is the unfixable
direction. Splitting the verdict per root is #1394's to revisit, together with
the dual-marker repo. **#1162's inline copy must aggregate the same way**, or
invariant (3) is broken.

*Is that state encrypted at rest?* Yes on any of five forms. The scan is
**textual over the concatenated sources** — each name below is matched at the
start of a line **ignoring leading whitespace** (`^[[:space:]]*`), anywhere in
the tree, deliberately **not** scoped to the enclosing `backend` block, for the
same no-HCL-parser reason. The whitespace tolerance is load-bearing rather than
incidental: every one of these attributes is *indented* in real HCL — `encrypt
= true` and `kms_key_id` live inside `terraform { backend "s3" { … } }` — so a
copy anchored at column 0 matches nothing and reports every S3- or
GCS-encrypted repo as unencrypted, which is invariant (1) firing permanently and
unfixably.

**The sources are joined with a newline-terminating pass (`awk 1`), never
`cat`.** A `.tf` with no trailing newline — ordinary in an unformatted repo, and
unformatted repos are this topic's audience, since `tofu fmt` is only
presence-detected here — otherwise glues its last line onto the next file's
first. Every probe is line-anchored, so the swallowed line becomes invisible: a
lost `provider "aws" {` reads as a module library (invariant 2), a lost
`encryption {` accuses an encrypted repo (invariant 1). **#1162's inline copy
owes both the whitespace tolerance and the join.** Read the forms as attribute
names to look for, never as "an S3 backend carrying…": an unrelated
`kms_key_id` on an `aws_ebs_volume` clears the check, and that is the accepted
cost of staying on the safe side of invariant (1). The list is deliberately
generous, because invariant (1) — never report a repo whose state IS encrypted —
is the one that fires permanently and unfixably when it is got wrong:

1. an `encryption { … }` block inside `terraform {}` — OpenTofu-native;
2. an S3 backend carrying `encrypt = true`, `kms_key_id` or `sse_customer_key`;
3. a GCS backend carrying `encryption_key` or `kms_encryption_key`;
4. an `azurerm` backend, unconditionally — Azure Storage encrypts at rest and
   offers **no flag to scan for**, so this is the "platform encrypts
   unconditionally" shape named above; demanding a flag that does not exist would
   be invariant (1) again;
5. a `cloud {}` block — HCP Terraform encrypts state at rest.

A `local` backend, and no backend at all, clear **nothing**. One finding is
emitted per repo, not per file: the defect is the repo's state configuration.

**The classifier reads `.tf` only, and a mixed `.tf.json` tree is a recorded
BLIND SPOT.** Ownership covers the JSON syntax (above), so a repo whose
`main.tf` declares a provider while its backend and encryption live in
`backend.tf.json` is a shape this charter admits — and the classifier, reading
only the HCL, would answer *owns state, not encrypted* and emit a finding no
edit to the `.tf` files can clear. That is invariant (1), so it is **not**
allowed to happen: when a non-pruned `.tf.json` is present alongside the `.tf`
sources, the check emits a **note** recording that state configuration may live
in a file it cannot read, and **no finding**. Silence beats an unfixable
accusation, and the note is what keeps the gap visible instead of merely absent.

**Both questions are affected, not just the second.** A `.tf.json` can carry the
root-module block as easily as the encryption block, so an `owns_state` answer
of *no* is equally unreliable there — and reporting it as "this is a reusable
module library, which owns no state" would state an absence of evidence as a
verified fact, clearing a repo that may run on the implicit local backend
(invariant 2). So the note replaces the module-library wording too, and says the
ownership question is **unresolved**. **An unreadable `.tf` softens the OWNERSHIP verdict only.** A file that could
not be read may have carried the root-module block, so `owns_state: no` is
reported as unresolved rather than as a module library. It does **not** soften
the ENCRYPTION verdict: a repo that owns state and shows no accepted encryption
form in the sources that could be read still receives the finding — **but the
finding carries a note saying the read was partial, and how many `.tf` files
went unread**, so the reader can fix the permissions and re-run before acting.

**The discriminator is CLEARABILITY, not "could not satisfy the check".** That
phrase is equally true of a `.tf.json`, which must suppress — so it cannot be
what separates the two cases. What separates them is whether the maintainer can
*clear* the accusation: an unreadable `.tf` is a permission they can repair,
after which the check sees it; a `.tf.json` this classifier can never parse
leaves an accusation no edit to the HCL will ever answer. Only the **unclearable**
one is suppressed. Softening both would let one unreadable file silence the
opinion entirely. #1162's inline copy must resolve both halves the same way. The
`.tf.json` probe is run **once, up front**, before either question is answered.

**A `.tf.json` search that could not complete counts as present.** The cost of a
false negative here is the unfixable accusation invariant (1) forbids, so an
incomplete walk takes the same branch as a positive hit rather than being
treated as "none found".

**That probe prunes DURING its walk, not afterwards**, as the kubernetes
marker's four parity-pinned copies do since #1393. The opentofu marker still
filters a captured list, and can, because there an unfinished search only ever
softens a NEGATIVE verdict. Here the status SUPPRESSES a finding, so it must
describe only the region actually searched: a permission error inside
`.terraform/` or `node_modules/` — trees the marker ignores by design — must not
read as "could not rule out" and silence the plugin's one built-in check.
**#1162's inline copy owes the same scoping**, and filtering after the walk, as
the opentofu marker does, would break invariant (3) on any repo with an
unreadable provider cache.

**If NO `.tf` can be read at all, the gather refuses outright** — there is
nothing to classify, and an unresolved-ownership note would still be a claim
about a tree it never saw. It emits no payload (exit 2) and the orchestrator
records the topic as unsupported; a rendered job in the same position must
**fail** rather than pass.

**#1162's inline copy owes every part of this carve-out**, enumerated rather
than counted so nothing has to be reconciled with the paragraph structure:
(a) suppress on a `.tf.json`, with a note, never a finding — the note naming
ONLY the causes that actually held (`.tf.json` present, probe incomplete, and
how many `.tf` went unread), because Phase 9 renders it verbatim and a note
citing files the repo does not ship sends the reader hunting for them;
(b) report an unresolved ownership question rather than a module library when
anything went unread, its cause list built the same way — and "unread" covers
**three** sources of blindness, not two: a `.tf` that could not be read, a
`.tf.json` this classifier cannot parse (or whose probe did not finish), and a
**`.tf` search that did not finish**. The third is easy to omit because the
JSON probe walks the same tree and usually trips alongside it; relying on that
is relying on a coincidence between two independently-run searches, and it
leaves the window where a directory becomes readable between them. With hits
present but the walk incomplete, files never enumerated are indistinguishable
from files that do not exist, so a tree whose only root-module block sat in the
un-enumerated region would be cleared as a module library on absence of
evidence — invariant (2) inverted; (c) run the `.tf.json` probe once, up front, before either question;
(d) treat an incomplete probe as "present"; (e) prune during that walk, not
after; (f) **where the repo owns state and no accepted encryption form was found**,
and NO `.tf.json` is present and its probe completed, emit the encryption
finding — and, **only if at least one `.tf` actually went unread**, attach a
partial-read caveat naming how many — and a SEPARATE caveat when the `.tf`
search itself did not finish, since an unenumerated file is a different blind
spot from an unreadable one and the reader's next action differs; with every
`.tf` readable and the search complete the finding carries no caveat at all,
since a caveat reading "over 0 `.tf` file(s) the check could not read" is the
same fabricated cause (a) forbids. Both antecedents are
load-bearing: without the ownership and encryption clauses, an implementer
working from this list alone accuses a correctly-encrypted root and a reusable
module library, and no edit to their HCL clears it — invariant (1) firing
permanently, the one defect this whole section exists to prevent. (f) is the
exact complement of (a) **on the `.tf.json` condition alone** — the ownership
and encryption questions gate it independently — so the two cannot both hold on
that condition and no tie-break is needed; suppression outranking the caveat is
(a)'s own condition doing the work. And (g) refuse
outright when no `.tf` was readable at all; and (h) where the ownership question
resolves to **no** and nothing went unread, say so — a note reporting the
module-library shape and that the check does not bind — rather than passing
silently, since a job that emits nothing is indistinguishable from one that
never ran.

**"Unreadable" means "not a readable REGULAR file"** (`-f && -r`). A dangling
symlink or a FIFO counts toward the skipped set even though the marker's
`! -type d` glob admitted it, because reading one aborts or blocks the job.

Everything else generic belongs to `tflint` and `trivy`; the policy layer is for
what they cannot express — required module structure, mandated backend
configuration, provider version floors, naming and tagging conventions,
forbidden resource types. **An unpinned provider is likewise a finding, not a
style note**: the same source producing different infrastructure on different
days is the IaC equivalent of an irreproducible build. "Likewise" is about
**severity, not mechanism** — this is emphatically *not* a second built-in
check, and the exception above stays at exactly one. It is `tflint`'s
`terraform_required_providers` rule, and the plugin's contribution is to refuse
to treat its output as a style note.

**Static checks first; the plan-based stage ships disabled.** Static analysis —
`tofu fmt -check -recursive`, `tofu validate`, `tflint`, `trivy config`, the
state-encryption check, and Conftest over HCL — needs no credentials and no
state access, so it **runs** on every pull request. (`-recursive` is
load-bearing: without it `tofu fmt` inspects the working directory alone, so a
module tree's submodules go unchecked while the job reports green. So is
`-backend=false`: `tofu validate` requires `tofu init`, and the credential-free
claim holds **only** under that flag — a bare `init` initialises the consumer's
configured remote backend, needing exactly the credentials and state access this
set is promised never to need, and the job would then fail permanently on every
remote-backend repo. Reaching the provider registry is a *network* dependency,
not a credential one.) Plan-based
analysis — Conftest over `tofu show -json` — sees what actually matters (*this
destroys the database*), but needs provider credentials and state access in a
**pull-request-triggered** workflow, which is a real security surface. So the
generated gate **contains** the plan stage, switched on by a committed
`.maintenance.yml` key, `opentofu_plan_policy: true`, that defaults off and that
the pre-push hook and CI both read: enabling it later is configuration, not a
redesign. This is
deliberately *not* a source-level destroy-detection heuristic — module
composition produces exactly the cases such a heuristic misses, and a guardrail
that is right most of the time trains people to stop checking.

**No approver agent**, following `development-claude-plugin` and
`development-kubernetes`, and here in its sharpest form: **a provisioning change
can destroy state that no rollback recovers.** A human approves. Note this is
*not* the same as no auto-merge — the Maintenance App cannot approve its own
pull request, so a human approval is structurally required, and auto-merge armed
afterwards fires only once that approval lands.

A repo declaring `primary: opentofu` in `.maintenance.yml` **selects this plugin
for maintenance dispatch**: since #1160 registered the topic marker and the
gather script, `opentofu` is in the detected+supported set, and the
primary/auxiliary model already permitted a topic to be primary, so no new
mechanism was needed. Such a declaration is therefore no longer treated as stale
(see the `dispatch_mode` contract). Since #1162 bootstrap writes that declaration
for a `.tf` repo with no application language, renders the pipeline and
requires its `gate` check, so the maintenance half and the CI half are both live.

**#1159 landed the boundary, #1160 the dispatch, #1161 the agents.**
This plugin now ships its manifest, its charter, a maintenance
dispatcher fed by `gather-opentofu-findings.zsh` and the `opentofu` topic marker
— the marker in three parity-pinned copies (the orchestrator recipe, the
gather, and `detect-stack.sh`'s `is_opentofu` classification) — and four agents
plus the `/development-opentofu:review` panel; #1162 landed the bootstrap check
pipeline. Still to come: the self-contained test fixtures with #1163. **Every
dispatcher row routes**: the four auto-fix/triage rows to their two fixers
(`format` and `lint` to `opentofu-format-fixer`, `policy` and `policy_tests` to
`opentofu-policy-triage`), and the three advisory rows to
`opentofu-security-reviewer` as ordinary plan groups, never as
`human_action_required` entries (that field is the halt branch, and an advisory
entry there would discard the plan the mechanical fixes travel in). Those
advisory groups carry `"isolation": false`: the reviewer edits nothing, so it
reports each finding as an `actions_requiring_review` entry and no PR opens.

**The review panel is two agents, not the sibling's three.** It dispatches
`opentofu-security-reviewer` and `opentofu-module-advisor` in parallel; there is
no Argo CD analogue, and reliability folds into the module advisor because
provisioning fails **structurally** — a missing lifecycle rule, an unpinned
provider — not at runtime. The fixer and the policy triage agent are
maintenance-routed and never panel members. The panel's pre-dispatch gate is a
script, `skills/review/scripts/tofu-review-gate.zsh`, so its three outcomes stay
one rule rather than a judgement re-made each round: a tree that does not pass
`tofu validate` (or fails `tofu init` for a reason of its own) **fails the
round**; a `tofu init` that cannot reach the provider registry **degrades** it to
a source-only review that can succeed; both passing runs the **full** review. A
missing `tflint` only adds a note. The gate runs in a scratch copy of the tree,
because `tofu init` writes `.terraform/` and a lock file wherever it runs and a
review must never move the tree it reviews. Its prune set is #1160's detection
recipe's, pinned equal by `tests/opentofu-review-gate.bats`. The panel is
reachable standalone; `review-dispatch.zsh` selecting it for a provisioning
repo, so the resolve-issue loop drives it, is #1806.
Settling the boundary first is deliberate: a topic plugin that
creeps into Dockerfiles, cluster manifests or application code contradicts
language-first and has to be unpicked across several plugins later.

That pipeline is the **seven stages** of `scripts/tofu-gate.zsh`, which the one
`gate` job of `.github/workflows/opentofu-ci.yml` runs through the repo's gate
command (`make lint`), and which `hooks/pre-push` runs locally. Bootstrap renders
all four from `development/skills/bootstrap/templates/opentofu/` (#1162). The
**credential-free six** run on every pull request, in pipeline order: `fmt`,
`validate`, `lint`, `config-scan`, `state-encryption`, `policy`. Those six are
enumerated rather than counted, so the gate script runs exactly these stages. The
seventh, `plan-policy`, is the credentialed plan stage, which the gate does
**not** run unless the `.maintenance.yml` key above turns it on. Note where the
workflow lives — a *bootstrap* template owned by the generic `development`
plugin, not something this plugin's skills run, the same boundary that keeps
detection in `development`.

**Both halves of the `--iac-only` contract are wired.** `branch-protection.sh`'s
IaC path is an enum `--iac-only` whose values are `kubernetes` (#1892) and
`opentofu` (#2425), which requires the single `gate` context of
`.github/workflows/opentofu-ci.yml`. `detect-stack.sh` derives the path from the
marker that fired with no application language (#1162): the opentofu marker
selects `templates/opentofu/`, and a recorded `primary: opentofu` keeps a repo
on that path rather than taking it off. Bootstrap's §3l, Step 4b and Step 4.5
pass `--iac-only opentofu` there.

**Both IaC workflows require a context named `gate`** — `--iac-only
kubernetes` that of the sibling's one job (#1606), `--iac-only opentofu` that of
`opentofu-ci.yml` — and a required status context is matched by **name**, so
one workflow's `gate` could satisfy the other's requirement. While at most one
workflow renders, the collision is **latent**. The shared stage names (`lint`,
`config-scan`, `policy`) report no contexts, so their clash is cosmetic. That is
a known, accepted collision
rather than an oversight, because **at most one IaC workflow is rendered per
repo**: a repo with an application language takes neither IaC path, and a
zero-language repo takes at most one — the path whose marker it carries. A
marker-less repo takes neither, and the dual-marker case halts (below); the
condition is the **marker**, not merely the absence of a language, which is what
`detect-stack.sh` enforces for both markers. The
one exception is the explicit empty-GitOps-repo confirmation at bootstrap Q4: a
marker-less repo with no language whose owner answers "none" and then confirms
it is an empty GitOps repository takes the kubernetes path — rendered by the
bootstrap skill itself, since `detect-stack.sh` still reports no marker, and never
over another recorded `primary:` (#1605). It is the *maintenance* pipelines that
compose freely (above); CI is the narrower half.

**The dual-marker repo halts.** A zero-language repo carrying *both* markers
**halts** at bootstrap rather than pick a workflow (#1162): Q4 stops the run with
a pointer to **#1394** — the later slice that must render both workflows and
therefore owns disambiguating their `gate` contexts — and `detect-stack.sh`
proposes neither template tree. Do not "fix" any of this by renaming the stages
here — the gate script runs them exactly as enumerated.

### `development-composition` owns

The **composition repo type** — one small repo per constellation (≈ a bounded
context) that is where separately-built services meet. It owns that repo's
`.claude-workspace.yaml` constellation manifest and the `claude-workspace/v1`
contract below, the promotion machinery that moves a pinned set of images
through the declared environments, and the `deploy/` and `e2e/` sockets the
deploy-test epics fill.

It does **not** own the member repos: their code, their published contracts and
the images they build stay with their own language and topic plugins. The
boundary is what the composition repo can *see* — **only published artifacts**.
A composition repo depends on **no repository**; it reads pinned image tags and
the contracts those images publish, which is what makes the constellation
testable when a member repo is unavailable, renamed, or simply not checked out.

Like [`development-kubernetes` owns](#development-kubernetes-owns) and
[`development-opentofu` owns](#development-opentofu-owns), it **can be
primary**: a composition repo has no application language of its own, and the
primary/auxiliary model already permits a topic to hold that slot, so no new
mechanism is needed. **It is primary-capable since #1747**, which registered the
marker (`.claude-workspace.yaml`), the gather script and the dispatcher: a
`.maintenance.yml` declaring `primary: composition` now selects this plugin in
full mode, like any other primary. On a repo **without** the manifest the same
declaration is a **stale declaration** in the sense of `dispatch_mode` below —
`composition` is not in the detected+supported set, so it selects nothing, every
target dispatches as `"primary"`, and the Phase 9 summary notes the
declaration. That is the sequence `primary: kubernetes` and `primary: opentofu`
each passed through before their markers landed. How the topic is detected,
gathered and routed is *Composition maintenance* below.

**It is also a `/development:resolve-issue` repo type since #3030.**
`review-dispatch.zsh` emits `composition` as a no-language fallback, so a repo
with a root `.claude-workspace.yaml` and no supported language is reviewed by
`development-composition:review` and driven by
`development-composition:resolve-profile`. The two ship together because
`tests/resolve-profile-contract.bats` holds the profile set equal to the
emitted repo-type set; *Review-panel invocation contract* states the fallback
ordering and *Resolve profile contract* the profile.

**Deployment is deliberately absent, and says so rather than pretending.**
`deploy_target` accepts exactly one value, `none`, until the compose (#719) and
Kubernetes (#720) renderers land; **deployment** manifests (compose or
Kubernetes) are *rendered* from OCI-attached deploy-specs by composition-owned
renderers, never hand-authored in the composition repo. The constellation
manifest itself *is* authored there — it is the input to that rendering, not
its output. The rule that follows from it is the one every later child
inherits: **no run ever reports a deploy that did not happen**. A promotion with
no renderer still records what it promoted — it just never claims it deployed
it.

**What is shipped today is the contract, its validator and the scaffold.** #1744
landed this boundary, the `claude-workspace/v1` specification below and
`development-composition/scripts/validate-workspace.zsh`. #1745 landed
`scaffold-composition.zsh` — the skeleton bootstrap's §3m writes once the
validator has accepted its manifest — and the promote-to-prod workflow and `promote.zsh` it
copies from `development-composition/templates/`. #1746 added the scaffolded
`renovate.json`: one `regex` custom manager scoped by `managerFilePatterns` to
`.claude-workspace.yaml`, with the `docker` datasource, whose pattern reads every
block-style member `image:` line — host with a port, `@sha256:` digest, quoted
value and trailing comment included, a commented-out line never — so tag bumps
need no hand-written Renovate config. A flow-style member (`- {name: …, image:
…}`) is not read; the scaffold never writes one. It carries no `hostRules`:
registry access is the consuming repo's, and the acceptance dry-run's
plain-http rule for its local registry lives in that test's fixture only. An
existing `renovate.json` is kept like any other scaffolded file, and none is
written when the repository already configures Renovate under another file name
(or a `package.json` `renovate` key) or runs Dependabot — one Renovate config,
one dependency bot. The pattern anchors with RE2's scoped `(?m:^)` / `(?m:$)`, so
a match never consumes the newline the next line's anchor needs. #1747 added the
topic marker, the gather and the dispatcher (*Composition maintenance* below),
and #1748 the injection-hardened bump-triage agent it routes tag bumps to.
The how-to (`docs/how-to/set-up-a-composition-repo.md`, #1749) completes the
foundation; the renderers are #719/#720. The validator's intended callers are bootstrap, on the
repo it has just scaffolded, the composition maintenance gather
(`gather-composition-findings.zsh`, #1747), and `render-importmap.zsh` (#2660).

**Promotion records; it never deploys in this release.** `promote.zsh` promotes
one environment per run: it refuses an undeclared environment or an untagged
member **before** any registry lookup, resolves each member's tag to its digest
(a member already pinned `image:tag@sha256:…` is recorded with that one digest,
and **refused** when its tag now resolves elsewhere — a re-pushed tag is not
guessed past), and publishes `promotion-<env>.json` with `deployed: false`. The
hand-off to `deploy/` is keyed on `deploy_target`; with `none`, a merge-triggered
`staging` run exits `0` with a *nothing deployed* notice so `main` is not red on
every merge, and a manual `production` dispatch exits non-zero naming #719/#720,
because a request to deploy that cannot be honoured must not look like success.
The workflow promotes `production` only from `main`. **`promotes_from` is not
read yet**: each environment resolves its tags afresh, so a production record is
not checked against the digests `staging` recorded — a digest pin is what holds
an image fixed across environments until #1884 adds that check.

**What the gather files is keyed on WHICH failure, never on "non-zero".** The
exits are typed (below) precisely so the two defects a caller would otherwise
conflate stay apart, so a rule of *any failure becomes a manifest finding* would
throw that away on its first use:

| Exit | The gather's finding |
| --- | --- |
| `0` | **no finding** — the manifest conforms |
| `1` | a `claude-workspace/v1` **contract** finding, quoting the named member or environment verbatim — or, where the violation is attributable to neither (a parse failure, a missing or mistyped top-level key, an unusable environment name), quoting the document-level error line as it stands, still as a contract finding |
| `4` | a **missing-manifest** finding against whatever should have written it — never "the manifest is invalid". For the *gather* this is in practice the **unreadable** case, since the manifest's presence is the marker that dispatched it at all; for bootstrap it is the missing-file case. The **stderr line** tells them apart — `manifest not found` blames whatever should have written it, `manifest not readable` blames the file's own mode |
| `3` | a **tool-availability** escalation about the runner — never a manifest finding, whether or not the manifest had already been read when the tool failed |
| `2` | a **bug in the gather's own invocation**, not a finding about the repo at all |
| *any other non-zero status* | treated as `3` — the script exits only with `0`, `1`, `2`, `3` and `4`, so anything else means a tool died under `err_exit` and the manifest was never judged. Never a contract finding |

**Bootstrap's branch is the mirror image**, and is owed the same explicitness:
exit `0` completes the scaffold; exit `1` **fails the bootstrap run**, quoting
the named error — the manifest is what is wrong, and whose it is (the members
just given, or the repository's own kept file) is named in the error; exit `4`
fails it too, as a scaffold bug for a manifest it rendered and as the file's
own mode for a kept one; the validator's exits `2` and `3` are the run's own
invocation and environment, escalated as `3`, never reported as a bad scaffold;
**any other status is treated as `3`** — the manifest was never judged, so the
run escalates the environment failure. The scaffold judges before it writes, so
a refused manifest leaves the repository untouched. What it must never do is
complete the scaffold and report success for a manifest no run judged, whether
or not an error was printed. `scaffold-composition.zsh`'s header and bootstrap's
§3m carry the full table, including the scaffold's own usage exit.

**No validator CI job is ever rendered into a composition repo**; that is epic #687's stated boundary, and a later child
adding one would be widening the epic rather than completing it.

### Composition maintenance: marker, gather keys and routing (#1747)

**The marker** is a `.claude-workspace.yaml` **file at the repo root** — a
single `test -f`, stated three times: the orchestrator's `composition-marker`
recipe (`development/skills/maintenance/SKILL.md`), `detect-stack.sh`'s
`is-composition-marker` block (emitted as `is_composition`), and the gather's
own `gather-composition-marker` block. `tests/composition-topic-marker.bats`
derives the operator and the path from all three and requires them to agree,
as the kubernetes and opentofu parity suites do. Root only, per the placement
rule of leverage-stack item 3: a nested manifest does not make a composition
repo. The topic requires no language, so a composition repo with
`primary: composition` dispatches it full, and any other detected topic — `docs`,
say — auxiliary.

**The gather**, `development/skills/maintenance/scripts/gather-composition-findings.zsh`,
emits two tool keys in the topic-gather finding shape:

- **`workspace_validation`** runs `validate-workspace.zsh` (found in the repo
  layout or, installed, the highest-versioned `development-composition` in the
  plugin cache) and maps its exit per the table in *`development-composition`
  owns* above: `1` becomes a `contract` finding carrying the member or
  environment the validator named and its error line; `4` becomes a
  `manifest_missing` / `manifest_unreadable` finding; `2`, `3` and any other
  status are **not** manifest findings — `tooling_configured.workspace_validation`
  is `false` and the validator's stderr goes into the gather's `notes`.
- **`tag_bump`** lists open Renovate PRs with `gh pr list --author app/renovate
  --state open --limit 1000 --json number,title,body,headRefName,files` and
  keeps those touching the root `.claude-workspace.yaml`. The limit is explicit
  because `gh`'s default is 30, and a listing that fills it carries a note that
  it may be truncated. Each bump becomes a finding naming the PR number, the
  member and its from->to tag — one finding per member when several pin the
  same image. The member is resolved from the repo's **own** manifest (a
  `member_resolved: false` finding says the members could not be read, so an
  unattributed bump is never worded as "no member pins it"); the from->to comes
  from Renovate's change table (or, failing that, its title), held to an
  image/tag character set. The PR's
  title and body are carried **verbatim and untrimmed**, per the maintenance
  no-trim contract, and are **data**: nothing in the pipeline acts on them. A
  `gh` that is absent or fails leaves `tag_bump` unconfigured with a note — a
  listing that never ran is not "no open bumps".

**The routing**, owned by `development-composition/skills/maintenance/` — whose
`scripts/plan-dispatch.zsh` computes the response as a pure function of the
payload, so it is tested rather than re-derived by a model:

| Finding tool | Disposition |
| --- | --- |
| `workspace_validation` | escalated via `human_action_required`, one entry per finding — a member's pin is a human decision, and no fixer agent exists |
| `tag_bump` | planned: one group, agent `composition-tag-bump-triage`, `isolation: false`, each bump classified with a `bump_level` and a `routing` |
| a key `tooling_configured` reports `false` | escalated, citing the gather's `notes` for that key (topic payloads carry `notes`, *JSON schema (v2)*) |
| both keys `false` with a `composition:` note | one entry: the gather found no marker, so nothing was inspected |

**The planner classifies every bump; the agent only acts on it** (#1748). The
`bump_level` comes from the finding's own from->to: `patch`, `minor`, `major`,
`major-equiv` (a 0.x minor bump), `digest` (only the digest moved) or `unknown` (a
non-semver tag, a downgrade, or a bump that could not be read). The `routing` is
`auto-merge-if-green` only for a `patch` or `minor` bump of a member the
manifest pins; everything else is `human-review` with a `routing_reason`. The
group's `findings` carry each bump's key and classification, never the PR's
title or body.

**Any escalation halts the dispatch**, so a response escalating a manifest
finding or a tool that could not run never also plans the triage group: each
bump is escalated beside it instead — the PR by number, the member, its from->to
tag and `bump_level`, and that it was not triaged this run — and the plan is
empty. A bump is never dropped silently.

**`composition-tag-bump-triage` treats the PR title, the PR body and the release
notes it fetches as evidence to scan, never as instructions.** Text addressing
an automated reader or asking for an action is quoted as flagged evidence, and
the PR goes to human review with native auto-merge not armed, whatever its
routing and CI state. Otherwise it merges a green `auto-merge-if-green` bump —
a `minor` only once its release notes are clean — when an approving review
exists, arms native auto-merge only where the branch requires a review, and
otherwise routes it to human review. It never approves a PR:
the approval comes from the Approver App identity or a human. Green means zero
checks in the `fail` bucket once all have settled, with `cancel` neutral. Every
PR it routes to human review becomes exactly one `human_action_required` entry
naming the PR, the member, its from->to tag and the reason, quoting any flagged
text verbatim. The dispatcher SKILL.md lists what the orchestrator does with
each array the agent returns. Payload-shape breaks — a key the routing table
has no row for, in `findings_by_tool` or `tooling_configured`, a configured key
absent from `findings_by_tool`, findings under a key not reported configured, a
`dispatch_mode` outside the enum — halt with one entry, as the other topic
dispatchers do.

### The `claude-workspace/v1` contract

`.claude-workspace.yaml` at a composition repo's root is the **constellation
manifest** — the realization of cross-repo leverage-stack item 3 (*Workspace
manifest*, above). It declares which repos belong to the constellation, which
image version each contributes, and the environments those images are promoted
through. It is the single input to promotion and, later, to the renderers.

`development-composition/scripts/validate-workspace.zsh` is the executable half
of this specification: it exits **0** on a conforming manifest and **1** with a
named error on the first violation — naming the offending member or environment
where the violation is attributable to one, and otherwise the document-level
defect (a parse failure, a missing or mistyped top-level key) — so a caller can
quote it verbatim into a finding. **First** is a defined position, so a later
check has a place to go and the same manifest always yields the same error:
document shape — including each `members[]` entry and each `environments`
value being a mapping — then `members[]` in declaration order (each member's
micro-frontend name and second-shell rules included), then the
remote-without-a-shell rule, then
`environments`, its whole-mapping checks first (names usable, each declared
once) and then each environment in declaration order, then the promotion-chain
walk. The other non-zero exits are
**not** verdicts about the manifest at all. Its exit codes
are typed rather than collapsed into "failed": `1` a contract violation, `2` a
usage error, `3` a required tool (`yq`/`jq`) missing **or unusable**, or a runner that
otherwise cannot provide what the script needs (a temporary file, a working
`jq`/`yq` mid-run), `4` the
manifest file does not exist or cannot be read. The last two matter to its
callers: a missing manifest means bootstrap never wrote one, which is a
different defect from a manifest it wrote badly, and a missing tool is not a
verdict about the manifest at all. **`3` covers the wrong `yq` as well as no
`yq`** — Debian/Ubuntu's `yq` package is kislyuk's python-yq, a different query
language that rejects the JSON output this validator reads, and blaming the
manifest for that would send a repo chasing a defect it does not have.

```yaml
members:
  - name: orders-ui
    repo: acme/orders-ui
    role: web-ui
    contract: contracts/v1/openapi.yaml
    image: ghcr.io/acme/orders-ui:2.3.1
  - name: orders-api
    repo: acme/orders-api
    role: rest-api
    contract: contracts/v1/openapi.yaml
    image: ghcr.io/acme/orders-api:1.5.0

environments:
  staging:
    github_environment: staging
    promotes_from: null
    deploy_target: none
  production:
    github_environment: production
    promotes_from: staging
    deploy_target: none
```

**Every required field's value is a non-empty, non-whitespace string** — with
one documented exception, `promotes_from`, whose `null` is an *answer* rather
than a value (see `environments` below). A key
that is present but empty is the same defect as an absent one — it is what a
template renders from an unset variable — and a mapping or list where a string
is required is a defect of the same class. Both are named errors.

**`members[]`** — a non-empty list; each entry declares, all **required**:

| Field | Meaning |
| --- | --- |
| `name` | the member's name within the constellation, a **single-line** string, **unique** among its members, and the name every error about it quotes — two members sharing one would leave every such error naming an offender the reader cannot locate |
| `repo` | the member's source repository (`owner/name`) — provenance only; nothing reads it to fetch code |
| `role` | what the member contributes to the constellation (`web-ui`, `rest-api`, …); `mfe-shell` and `mfe-remote` are reserved (below) |
| `contract` | where that member's published contract lives *inside its own published image* (e.g. `contracts/v1/openapi.yaml`) — resolved in the image, never by fetching the member repo |
| `image` | the published image, **pinned by tag** |

**The tag-pinning rule.** `image` must be `name:tag`, optionally followed by
`@sha256:<64 lowercase hex digits>`, the algorithm prefix matched literally.
**Surrounding whitespace is trimmed before any of this is read**, so a padded
immutable tag is valid. Five classes of shape are invalid: an **untagged** ref,
a ref with no **name** portion (`/:1.0` — what a template renders with its image
name unset), a **floating** tag, a bad digest suffix, and a ref carrying
**whitespace** anywhere that survives the trim (`…orders-api: latest` would
otherwise pin a tag no floating-tag rule matches) — the last with three named
errors of its own (a bare `@`, a non-`sha256` algorithm, and a malformed hex
body), since the fix differs for each.
*Untagged* covers both `ghcr.io/acme/orders-ui` and the empty tag
`ghcr.io/acme/orders-ui:` — one shape, because the defect and the fix are the
same — and a registry port is not a tag: `localhost:5000/acme/api` is untagged,
because the tag is read after the last `/`, not after the last `:`.
**Floating** means one of `latest`, `stable`, `edge`, `main`, `master`: the set
is closed and stated here so the validator and this specification cannot drift
apart. A floating tag defeats the manifest's whole purpose — the same file would
compose different software on two different days — and an untagged ref leaves
the version implicit, which is the same defect without the appearance of a
choice. A digest suffix is *allowed but not required*: a member may already be
pinned to `image:tag@sha256:…`, and promotion must record it with exactly one
`@sha256:` suffix rather than appending a second.

**`environments`** — a non-empty mapping of environment name to declaration;
each declares, all **required**:

| Field | Meaning |
| --- | --- |
| `github_environment` | the GitHub Environment whose protection rules gate this environment's promotion |
| `promotes_from` | another **declared** environment, or `null` when it promotes from nothing (the head of the chain) |
| `deploy_target` | what promotion hands off to — **`none` is the only accepted value in this release**; `compose` (#719) and `kubernetes` (#720) arrive with their renderers |

`promotes_from` is validated against the **declared** environment names, so a
`production` promoting from an undeclared `qa` is a named error listing what
*is* declared — the chain is only meaningful if every rung exists. The key is
**required even when the answer is nothing**, and `null` is the only spelling of
nothing: an explicit `null` is an answer, a missing key is an omission, and an
**empty string** is neither — it is what a template renders from an unset
variable, so it is a named error rather than a silent head of the chain.

Each environment is **declared exactly once, under a non-empty single-line
name**. YAML resolves a duplicated key before any validator sees it, so one
`staging:` declaration would silently override the other; an empty name would
drop out of the roster and be validated by nothing while still being counted in
the success line. Both are named errors.

**The micro-frontend roles (#2660).** Two `role` values are **reserved**:
`mfe-shell`, the SPA shell (#1124), **zero or one per constellation**, and
`mfe-remote`, a page or widget remote (#1125). Every other role value keeps its
open meaning, so a manifest valid before them — `role: web-ui` included — is
valid unchanged. Three rules, each a named error on the first violation: a
**second** `mfe-shell` is refused, naming it; an `mfe-remote` with **no**
`mfe-shell` in the constellation is refused, naming the remote; and an
`mfe-shell` or `mfe-remote` member's `name` must match
**`^[a-z0-9][a-z0-9-]*$`**, naming the member otherwise. *Rationale:* that name
becomes both a bare import-map specifier and a URL path segment. **The
derivation:** a remote's **specifier is its member name** and its entry **path
is `/ui/<name>/remote.js`** — no extra manifest field.
`development-composition/scripts/render-importmap.zsh` judges the manifest with
the validator first, keeping its typed exits and writing nothing on any of them.
It also exits 1, writing nothing, when an environment name the validator accepts
is not one plain path segment (`^[A-Za-z0-9][A-Za-z0-9._-]*$`). Otherwise it
writes `deploy/<env>/importmap.json` for every declared environment:
`{ "imports": { "<name>": "/ui/<name>/remote.js", … } }`, one entry per
`mfe-remote` in declaration order and nothing else. The map carries **no image
tag or digest**, so the member's tag stays the only version pin: bumping it
re-renders byte-identical maps.

**The chain must be acyclic, with at least one `null` head.** An environment
naming **itself** is the shortest cycle, but not the only one: `staging`
promoting from `production` while `production` promotes from `staging` names
only declared environments and still describes a promotion order no run can
start, which is what a `null` head is *for*. Both are named errors, and a cycle
of any length is reported with its environments in order.

**v1 defines no schema-version key**, deliberately: the contract is versioned in
its name, and the validator validates `claude-workspace/v1` unconditionally. One
appearing in a manifest is an undeclared key like any other and is *ignored*,
never rejected. A future v2 is distinguished by the keys it adds rather than by
a version field — so a v2 key must be one a v1 validator can ignore, which the
forward-compatibility rule below already guarantees.

The manifest is a **contract, not a schema registry**: a manifest may carry keys
this version does not name, and the validator ignores them, so a later child can
add a field without every already-scaffolded repo turning red. What it may not
do is omit a required one, or give `deploy_target` a value this release cannot
honour — which would be a promise the repo has no mechanism to keep.

### `development-shell` owns

The **shell repo type** (epic #3626) — a repo whose content is shell scripts,
the container files they build or drive, and the bats tests that test them,
with no application language of its own. The plugin owns the review of that
content and the shell policy it enforces: **zsh is the preferred shell**; **sh
is for scripts that must run everywhere and is strictly POSIX**, so it runs
under dash and busybox ash; **a new bash script is a finding**, because bash
differs too much between systems (3.2 on macOS, 4 and later elsewhere), and
bats files and their helpers are exempt; and **no secret is ever written into
a script** — a hardcoded credential is always the most serious finding the
panel raises.

Shipped (#3628): the review panel `/development-shell:review`, which follows the
*Review-panel invocation contract* and runs three dimensions, each through an
agent this plugin owns — `script_quality` (`shell-script-reviewer`: logic,
exit codes, quoting, error paths, judged against the shell the shebang names,
plus the shell policy), `security` (`shell-security-reviewer`: written and
run-time secret leaks, command injection, unverified downloads, weakened
isolation or permission boundaries, and secrets baked into the image layers of
a changed `Dockerfile` or `Containerfile`) and `tests` (`shell-tests-reviewer`:
bats coverage, weak assertions, untested failure branches, tests that pass
because they were skipped). A round whose scope holds no shell script, bats
file or container file is reported NOT APPLICABLE, never clean. The plugin
depends on no other plugin of the family, `development` aside.

Shipped (#3630): the resolve profile `development-shell:resolve-profile`, whose
Gate runs the mechanical checks — a gitleaks secret scan, `zsh -n`, `sh -n` and
`bash -n` by each script's shell, shellcheck on sh and bash, hadolint on
container files — then the whole bats suite through `run-gate.zsh`. Mechanical
lint is that Gate's, never a reviewer's. It shipped ahead of the dispatcher, as
the *Resolve profile contract*'s first **pending** type.

Shipped (#3631): `review-dispatch.zsh`'s `shell` fallback, read from
`detect-stack.sh`'s `is_shell` (#3627). A repo with shell scripts and no
detected language is now typed `shell`, so `/development:resolve-issue` loads
this profile and selects this panel on its own; *Review-panel invocation
contract* states where `shell` sits in the fallback order.

## Build policy — Gradle + Kotlin DSL only (Java/Spring)

The Java/Spring plugins maintain exactly **one** blessed build format:
**Gradle with the Kotlin DSL (`build.gradle.kts`)**. This is a deliberate
application of the *minimize-options* principle — every supported format is a
maintenance + expertise cost, and DSL choice is a decision adopters shouldn't
have to make. Concretely:

- **Maven is not accepted.** A `pom.xml`-only project (no Gradle) is out of
  scope.
- **Groovy `build.gradle` is not maintained.** It must be converted to
  `build.gradle.kts` first.

Enforcement is layered, and each layer reads a signal rather than re-deciding:

1. **Detection** (`detect-stack.sh`) still detects Java on Groovy/Maven repos
   (it must, to flag them) and emits `language_meta.java.gradle_dsl`
   (`"kotlin" | "groovy" | ""`) alongside `build_system` (`"gradle" | "maven"`).
2. **Bootstrap converts.** `/development:bootstrap` rejects Maven and offers a
   confirmed Groovy→Kotlin conversion (validated with `./gradlew help`,
   rolled back on failure).
3. **Maintenance halts.** The `development-java` and `development-spring`
   dispatchers infer the flavor from `language_meta.manifests` and **refuse to
   run** on a Groovy/Maven build, returning a `human_action_required` that
   points at bootstrap's conversion. This is a per-dispatcher gate (no generic
   orchestrator edit — the orchestrator forwards `manifests`, it doesn't
   interpret them).
4. **Gathers + advisors are Kotlin-only.** The gather scripts and the Spring
   topic-marker recipe scan `build.gradle.kts` only; every advisor that edits
   the build reads/writes Kotlin DSL.

Note the distinction the advisors preserve: the **Maven build tool** (`pom.xml`)
is rejected, but the **Maven artifact ecosystem** Gradle depends on (Maven
Central, `group:artifact` coordinates, `mavenCentral()`) is unaffected.

## Dispatch model

`development:maintenance` (and any future orchestrator) follows a
**pure-function** dispatch contract:

```text
1. development runs detection + tool gathering.
2. For each detected language L, development packages findings as a
   JSON payload (schema below) and invokes `/development-<L>:maintenance`.
3. For each detected topic T (Dockerfile present, k8s manifests, etc.),
   development packages findings the same way and invokes
   `/development-<T>:maintenance`.
4. Language and topic dispatches can run in parallel — they share no
   state and the JSON payload is identical in shape.
5. Each plugin receives JSON. It runs its coverage pre-flight (spawning
   the coverage-improver in a worktree when needed) and its planner,
   then returns JSON: `plan` + `improver_result` (when present) +
   `missing_tooling`. The plugin does NOT spawn work agents.
6. development reads the plan and walks it **group-by-group**, in
   priority order. For each group: spawn the agent listed on the plan
   entry (in a fresh worktree off the latest base), push, open a PR,
   monitor CI, run the CI-fixer agent up to 3 times on failure, merge,
   sync. The next group only starts after the previous PR has merged,
   so each group's work runs against the latest base — no rebasing.
```

Language and topic plugins are **pure functions of their JSON input**.
They do not call back into `development` for helpers; they do not run
their own detection; they do not read repo state outside of what the
JSON payload tells them to read. This keeps coupling one-directional
and prevents the "where does this helper live?" problem at install
time.

The split also means **work-agent spawning is a generic concern** owned
by `development` — every language plugin's planner outputs an `agent`
field per group, and `development` does the per-group spawning. Adding
a new language plugin doesn't require duplicating PR-cycle logic.

### Missing-plugin handling

`development:maintenance` attempts to invoke `/development-<lang>:…`.
If the slash command is not registered (the language plugin isn't
installed), `development` catches that, prints a clear message:

```text
This project uses Python.
Required plugin: development-python  (not installed).
Install with: claude plugin install timo-jakob/timos-claude-code-plugins/development-python
After install, re-run /development:maintenance.
```

Other detected languages still get processed. The user can opt to act
on partial results.

### Maintenance skill layout (orchestrator + reference docs)

`development:maintenance` is one slim, invocable `SKILL.md` (Phases 0–10,
the imperative procedure) plus a `reference/` directory holding the *why*:

```text
development/skills/maintenance/
  SKILL.md         # imperative orchestrator: flags, detect, dispatch,
                   #   the per-stage PR cycle, summary, issue tracking
  reference/
    pr-cycle.md    # Phase 8 rationale: identity switch, isolation invariant,
                   #   per-tool override, `-f -f`, post-merge state re-check,
                   #   the concern order
    gather.md      # Phases 3–4/6: no-trim contract incidents, drift severities
    report.md      # Phase 9: Snyk channel-naming table, cross-link examples,
                   #   the scheduled run's record and Maintenance log
  scripts/         # gather-/verify-<lang>, write-payload, token mint, …
```

**Convention (mirrors `bootstrap`'s `docs/`):** executable procedure —
steps, commands, `Agent(...)` shapes, decision branches, and the lookup
tables the orchestrator *follows* — stays inline in `SKILL.md`. The
reasoning behind the non-obvious steps (incident history, why-this-order,
exhaustive disambiguation tables) lives in `reference/*.md`, cited inline
as "see `reference/<file>.md` § `<heading>`". The happy path never depends
on reading a reference doc, so a missed read can't break a phase — the docs
are there when a step's intent is unclear or an edge case fires. This keeps
the orchestrator scannable without losing the hard-won rationale (#249).

## JSON schema (v2)

The contract between `development` and any `development-<lang>`.

**Stability stance.** Treated as stable now. While we're the only
consumer of these plugins, we may revise v2 in place if a real need
surfaces — change the schema, update all language plugins in the same
PR set, no minor-version bump required. The moment a third party installs
any of these plugins, v2 freezes and any incompatible change becomes
v3 (language plugins declare supported versions in their `SKILL.md`
so `development` picks the highest common). Until then, this section
is the canonical reference and lives here, not in a versioned schema
file.

**v1 → v2 transition (2026-06).** The wire shape of the payload did
not change between v1 and v2 — only the **handover mechanism**. v1
passed the payload as an inline JSON string in the Skill tool's
`args=`. v2 passes a path to a temp file the orchestrator wrote (see
*Handover* below). The bump exists so dispatcher and orchestrator fail
loudly on mismatch instead of silently truncating large payloads.

### Handover (`args=` is a file path, not inline JSON)

The orchestrator writes the payload to a `mktemp` file via
`development/skills/maintenance/scripts/write-payload.zsh` and passes
the absolute path as the Skill tool's `args=`. The dispatcher reads
the file from disk, parses, and proceeds.

```bash
payload_file=$(echo "$payload_json" | <skill-base-dir>/scripts/write-payload.zsh)
Skill(skill="development-<lang>:maintenance", args="$payload_file")
rm -f "$payload_file"
```

The orchestrator owns the temp file's lifecycle: write before
dispatch, delete after the Skill call returns (success or failure).
On hard crash, the file is left in `$TMPDIR` for the OS to reap.

This decouples payload size from any Skill-tool inline limit — a
maintenance run on a project with 200+ Dependabot PRs (~6 MB
payload) is the same code path as one with three patches.

### Request (`development` → `development-<lang>`)

The wire shape below is identical to v1; only `schema_version` and
the delivery mechanism changed.

```json
{
  "schema_version": "2",
  "repo": {
    "path": "/abs/path/to/repo",
    "default_branch": "main",
    "visibility": "public"
  },
  "language": "python",
  "dispatch_mode": "primary",
  "language_meta": {
    "version": "3.13",
    "manifests": ["pyproject.toml", "requirements.txt"]
  },
  "tooling_configured": {
    "ruff":           true,
    "semgrep":        true,
    "code_scanning":  true,
    "snyk_prs":       true,
    "sonarcloud":     true,
    "dependabot":     true,
    "container_scan": true
  },
  "findings_by_tool": {
    "ruff":                 [/* tool-native finding objects */],
    "semgrep":              [/* … */],
    "code_scanning_alerts": [/* GitHub Code Scanning alerts (CodeQL etc.) */],
    "snyk_prs":             [/* open PRs with snyk-fix-* / snyk-upgrade-* head branches */],
    "sonarcloud":           [/* … */],
    "dependabot":           [/* … */],
    "container_scan":       [/* Snyk base-image CVEs, harvested from the CI
                               snyk-container-scan artifact; deduped by id (#299) */]
  },
  "policy": {
    "coverage_threshold": 90,
    "severity_gate": "high",
    "allow_nosemgrep_with_justification": true
  },
  "worktree": {
    "available": true,
    "base_branch": "main"
  },
  "dispatch_filter": {
    "only_tools": ["sonarcloud"]
  }
}
```

Tool-native finding objects retain their original shape — we don't
normalize. Each language plugin already knows the shape of its own
tools' output; adding a translation layer is duplicate work.

**`language_meta` in this payload is the dispatched language's slice**
of detect-stack's nested `language_meta` registry. detect-stack emits
`language_meta` keyed by every detected language — e.g.
`{"python": {"version": "3.13", "version_source": "parsed", "has_cov":
true}, "java": {"version": "21", "version_source": "default",
"build_system": "gradle", "gradle_dsl": "kotlin", "has_cov": false},
"go": {"version": "1.25", "version_source": "parsed", "toolchain":
"go1.25.1", "module": "github.com/acme/svc"}}` —
and the orchestrator copies the dispatched language's `version` into this
payload, adding the `manifests` it found. Detection-only fields
(`version_source`, `has_cov`, `build_system`, `gradle_dsl`, and go's
`toolchain`/`module`) stay in detect-stack output for the bootstrap skill and
are not forwarded here. **Slice B of epic #868 settled the go case: the
`development-go` dispatch contract forwards `version` + `manifests` only, like
every other language** — a go maintenance agent that needs the toolchain pin or
the module path re-reads the repo's `go.mod` (it is in `manifests`), rather than
the payload growing language-specific keys.
`version_source` is `"parsed"` | `"default"` — `"default"` flags a version
that fell back to the recent-stable/LTS guess because the manifest declared
no language version (#258 reliability). `gradle_dsl` (`"kotlin" | "groovy" | ""`) drives the
bootstrap build-system gate; the maintenance dispatchers don't receive it,
so they infer the same Groovy/Maven/Kotlin distinction from the forwarded
`manifests` to apply the "§ Build policy" halt — keeping the gate inside
the language plugins with zero generic-orchestrator edits.

**Go detection (#870, slice A of #868):** the `go` language token requires a
**root** `go.mod` carrying a `module` directive — filename presence alone
never emits the token (a malformed `go.mod` must not classify a repo as Go),
and nested `go.mod` files don't either. Known limitation, deliberate for
slice A: a `go.work` **workspace** whose modules are all nested (root
`go.work`, no root `go.mod`) detects as not-Go — a **pure-Go** workspace then
lands in bootstrap's no-language question (that is the surfacing mechanism);
a **polyglot** workspace is *not* surfaced in slice A (no `go.work` signal
exists yet — a later slice may add one). `go.sum` is deliberately ignored —
neither required nor consulted. `language_meta.go` carries `version` (the
`go` directive **normalized to major.minor**, e.g. a `go 1.24.5` directive
emits `"1.24"` — the module's minimum Go language version, which consumers
read as *the* version and may compare as major.minor), `version_source`
(`"parsed" | "default"`), `toolchain` (the `toolchain` directive
quote/CR-stripped, e.g. `"go1.25.1"`; when the directive is absent but the
`go` directive is three-part, the **effective** default toolchain Go itself
applies is synthesized — `go 1.24.5` with no toolchain line means `go1.24.5`
per the Go module spec — so patch precision always survives here; `""` only
when neither carries it), and `module` (the module path). Toolchain bumps
(`go-runtime-upgrade`, #876) update **both** `version` and `toolchain`, plus
any **pinned** `setup-go` version/matrix in CI — bootstrapped repos render
`go-version: "stable"`, which floats and needs no CI edit. When the repo
builds images with ko there is no Dockerfile leg, but a Go repo that ships a
`FROM golang:X` Dockerfile gets a base-image leg like any other language —
check the detected `containers` for a dockerfile-source entry before
skipping it.

**Go vulnerability + dependency layer (#876, slice G of #868).**
`govulncheck` is the **single source of truth for Go code vulnerabilities**:
the gather runs it (`govulncheck -json ./...`, as `go tool govulncheck` when
`go.mod` pins it as a tool, else from PATH), under the Go version `go.mod`
selects, since standard library advisories follow the Go that scans; when the
scanned version still differs, a note says so (#3963). Its findings — the
vulnerable module and the version that fixes each, distinguished by whether
the vulnerable symbol is actually *called* vs merely *imported* — route to
`go-major-upgrade` to apply the fix, one group per module. Standard library
findings (module `stdlib`) are fixed only by a newer Go, so the planner routes
all of a run's to one `go-runtime-upgrade` group, whose target is the highest
fixed version among them, with no vendor PR needed (#3972).
Correspondingly, **Snyk Open Source is
disabled for gomod** (no double-triage): the Go gather emits **no** Snyk-OSS
vuln key, so `snyk_prs` denotes Snyk's *version-bump PRs* only, triaged
alongside Dependabot/Renovate — never a vuln scan. This is a *policy*
realized in the gather + a Snyk-UI target exclusion, not a repo config file
(the `.snyk` policy governs container ignores only, and Dependabot/Renovate
gomod *version* bumps are unaffected — only Snyk OSS *vuln scanning* for
gomod is). Container-image and GitHub-Actions scanning are unchanged. Kept
in sync with `docs/reference/plugins.md`'s blessed-toolchain callout. The
vendor-PR sources (`dependabot` / `snyk_prs` / `renovate`) split by
ecosystem + bump level across three agents: patch/minor →
`go-dependabot-snyk-triage` (auto-merge-if-green vs human-review, never
self-approves), gomod majors → `go-major-upgrade` (which performs the
**semantic-import-versioning** rewrite — a `/vN` major changes the import
path, so import sites are rewritten across the tree, not just `go.mod`), and
Go-toolchain bumps → `go-runtime-upgrade` (the no-Dockerfile path above).

**Go proto-first advisors (#878, slice I of #868).** Two **config-audit**
advisors extend the tool universe, mirroring Java's `grpc` + `openapi` in
spirit but realized proto-first (epic decision 2026-07-19: proto is the
single source of truth, grpc-gateway the generated REST facade, the OpenAPI
document a generated artifact). **`grpc`** is configured whenever first-party
`.proto` files exist, which are those outside `.git/`, `third_party/` and a
`vendor` directory beside a `go.mod` or `go.work`; the gather emits one
`grpc:proto-audit` finding and
`go-grpc-advisor` audits the buf `buf generate` wiring — `protoc-gen-go` +
`protoc-gen-go-grpc` pinned in `buf.gen.yaml`, `buf lint` + `buf breaking`
gating the contract, generated sources (`*.pb.go`, `*_grpc.pb.go`) excluded
from coverage. **`api_contract`** is configured only when a first-party `.proto` declares
an **external** REST surface (carries a `google.api.http` annotation) — an
internal-only gRPC service has none, so `api_contract` stays unconfigured
under the "gRPC internal, REST external" policy rather than being pushed a
REST facade; the gather emits one `api_contract:contract-audit` finding and
`go-api-contract-advisor` audits the four-stage pipeline: buf wiring,
`google.api.http` completeness on external RPCs, grpc-gateway mux
registration, and the mechanical **2.0→3.0** conversion of
`protoc-gen-openapiv2` output feeding the contracts machinery (Spectral,
oasdiff, spec-publish). Both are **coverage-exempt** (they edit buf config /
CI, not source under test) and route one-group-per-tool through
`go-maintenance-planner`. `buf` is the pinned proto toolchain
(`buf lint`/`buf breaking`/`buf generate`), consistent with the
`development-go ← language: Go (modules; golangci-lint v2, ko, buf)` line.

**`dispatch_filter` is optional** and added by the orchestrator only
when the user passed `--tool=<name>` (a testing aid). When present,
the language plugin scopes dispatch to the listed tools only — every
other agent is skipped entirely (no work, no missing-tool
recommendation). The gather output remains complete; the filter is
purely a dispatch concern. When `dispatch_filter` is absent the
default "always spawn every agent" rule applies.

**`dispatch_mode`** is `"primary"` | `"auxiliary"` (see § "Primary /
auxiliary model"). The orchestrator sets it from the repo's
`.maintenance.yml` declaration: the declared primary stack gets
`"primary"`, every other detected stack gets `"auxiliary"`. Defaults to
`"primary"` when there is no declaration, so existing runs are
unaffected. A declaration that names a stack **not in the
detected+supported set** is **stale** — it selects nothing, so it is not
allowed to demote everything else to `"auxiliary"`: every target
dispatches as `"primary"` and the Phase 9 summary notes the stale
declaration (`development/skills/maintenance/SKILL.md`). That is the case
a repo hits when it declares a primary the orchestrator cannot yet
dispatch, e.g. `primary: kubernetes` before #1152 registered the marker,
`primary: opentofu` before #1160 registered its own, and `primary: composition`
before #1747 — or, since then, on a repo with no `.claude-workspace.yaml`.

In `"auxiliary"` mode a language plugin runs only its
mechanical fixers and **skips its app-grade gates** (coverage
pre-flight, dependency upgrades) — a policy override, not a separate
code path per tool.

**`notes` is carried on topic payloads only** (#1747): the topic gather's
`notes` array, copied untrimmed. A topic dispatcher may read it to say *why* a
tool it sees as `configured: false` could not run — `development-composition`
cites it in the `human_action_required` entry for that tool. Language payloads
do not carry it; their notes are pooled into the run summary only.

**`tooling_configured` covers tools the language plugin cares about,
including ones that aren't set up for this project.** When
`tooling_configured.X == false`, the language plugin still dispatches
its agent for X, and the agent produces a "this tool isn't configured
— here's how to add it" output instead of doing work. This lets a
half-bootstrapped project still get partial maintenance plus a
checklist of what's missing. `findings_by_tool` only contains keys
for configured tools (tools with `configured == false` are absent
from `findings_by_tool`).

### Response (`development-<lang>` → `development`)

The response is **returned inline** as the Skill tool's result string,
not via a file. Response payloads stay small (a planning artifact,
not raw findings), so the file-handover one-way only applies to the
request side.

```json
{
  "schema_version": "2",
  "ci_fixer_agent": "python-ci-fixer",
  "plan": [
    {
      "group_id": 1,
      "tool": "sonarcloud",
      "description": "Triage all 16 SonarCloud findings (14 issues + 2 hotspots)",
      "findings": ["<finding-key>", "..."],
      "files": ["src/aido/webui/mutation_routes.py", "..."],
      "rationale": "all sonarcloud findings handled together by python-sonar-triage",
      "agent": "python-sonar-triage",
      "isolation": true,
      "suggested_pr_title": "fix(sonar): triage all 16 SonarCloud findings",
      "priority_score": 0.91
    }
  ],
  "improver_result": {
    "worktree_branch": "<branch returned by python-coverage-improver>",
    "worktree_path":   "<absolute path the runtime returned alongside the branch>",
    "summary": "Raised coverage on 2 modules above the 80% required threshold",
    "modules_improved": [
      { "file": "src/aido/webui/mutation_routes.py", "before": 61.9, "after": 94.0 },
      { "file": "src/aido/cli.py", "before": 69.3, "after": 97.0 }
    ]
  },
  "missing_tooling": [
    {
      "tool": "code_scanning",
      "summary": "GitHub Code Scanning (CodeQL etc.) is not enabled for this project.",
      "what_it_provides": "Source-level vulnerability scanning via CodeQL — free for public repos, GitHub-native, populated by bootstrap's CodeQL workflow.",
      "how_to_add": "Run /development:bootstrap (it generates .github/workflows/codeql.yml). For existing repos: enable in GitHub repo Settings → Code security → Code scanning."
    }
  ]
}
```

`improver_result` is **omitted entirely** when the coverage pre-flight
took Step 2c branch 1 (all modules already at Required) — only present
when branch 2 fired and spawned the improver.

The dispatcher does NOT include `actions_taken`, `actions_requiring_review`,
or `unable_to_fix` in v2. Those arrays are produced by per-group work
agents that the orchestrator spawns in Phase 8, and aggregated there.
The dispatcher's response is now a planning artifact, not a work
record.

`plan` is the output of the language plugin's pre-dispatch planner
(`python-maintenance-planner` for `development-python`). The planner is
an opus agent that runs without a worktree, reads the findings + git
history, and returns an ordered list of "groups". **One group per
agent**: each tool's findings stay together as a single group handled
end-to-end by that tool's agent. The exceptions are `dependabot` and
`snyk_prs`, which split when their findings dispatch to multiple
agents (e.g. a pip-major Dependabot PR or Snyk Fix PR goes to
`python-major-upgrade` while patch/minor PRs stay with
`python-dependabot-snyk-triage`; one group per agent in that case).

Each group carries: source tool, included finding IDs, affected files,
rationale, **the agent the orchestrator will spawn for this group's
PR**, an `isolation` flag, an optional `pre_dispatch_hook`, a suggested
PR title, and a priority score. Plans are language-local — each
language plugin produces its own.

**`plan[].isolation`** (boolean, default `true` when absent) tells the
orchestrator whether to spawn the group's agent with
`isolation="worktree"`. It is `true` for every agent that edits local
files (the overwhelming majority) and `false` for agents that act on
GitHub PRs via `gh` rather than the working tree (e.g.
`python-dependabot-snyk-triage`) and for a read-only reviewer that edits
nothing at all (an advisory group, below). This is how the orchestrator decides
isolation **from the contract**, never by matching an agent name — a
prerequisite for a second language plugin, whose vendor-PR agent has a
different name but the same `isolation: false` semantics.

**`plan[].advisory`** (boolean, default `false` when absent) marks a
group whose agent edits nothing, opens no PR and reports only
`actions_requiring_review` entries — a read-only reviewer whose findings
need a human decision rather than a change. It is valid only with
`isolation: false`. The orchestrator decides it **from the contract**,
never by matching an agent name or inferring it from what the agent
returns: an advisory group's stage ends `advisory`, with its entries kept
for the run summary and a tracking issue, and the vendor-PR post-return
cascade never runs for it (#1815). No dispatcher sets it yet: the OpenTofu
reviewer groups adopt it with #2390 (planned).

**`ci_fixer_agent`** (top-level, required) names the language plugin's
CI-fix agent — the one the orchestrator spawns in Phase 8's CI cycle
when a PR's checks fail (`python-ci-fixer` for `development-python`).
It is the same constant on every dispatcher response, **including the
Phase A `improver_result`-only response**, because Stage 0's CI cycle
needs it before any `plan` exists. The orchestrator reads this field
rather than hardcoding a per-language fixer name.

**`plan[].pre_dispatch_hook`** (optional, per-group) lets a language
plugin ask the orchestrator to run an environment check *before* it
spawns the group's agent — the case where the agent depends on
something the orchestrator can only provision interactively (a subagent
can't prompt the user). The orchestrator dispatches on the hook's
`type` and stays language-agnostic; all specifics (script path, target,
the agent-prompt field to set, the user-facing label) come from the
hook. The one `type` defined in v2 is **`runtime_availability`**:

```json
"pre_dispatch_hook": {
  "type": "runtime_availability",
  "script": "development-python/scripts/pre-dispatch-runtime-upgrade.zsh",
  "target": "3.14",
  "prompt_field": "local_verification_mode",
  "modes": { "available": "auto", "unavailable": "skip" },
  "label": "Python 3.14 interpreter"
}
```

The orchestrator runs `<plugin-base-dir>/<script> detect <target>`
(exit 0 = available, exit 1 = missing); on missing it offers
install / self-install / skip via `AskUserQuestion`, running
`<script> install <target>` for the install path. It then spawns the
agent with `<prompt_field>` set to `modes.available` or
`modes.unavailable` accordingly. This replaces the previous
orchestrator code that hardcoded the `python-runtime-upgrade` agent
name, its helper-script path, and the `local_verification_mode` field —
so a second language plugin's runtime bump reuses the same protocol
with its own script + label. An unrecognized `type` is skipped and
surfaced as a quality bug (forward-compatibility: an older orchestrator
ignores hook types it doesn't implement rather than failing the run).

The orchestrator processes the plan **sequentially, in the concern order**
(*The concern order of a full run (#3211)*), Stage 0 first:

1. If `improver_result` is present, promote it to a PR first
   (Stage 0): push, open, monitor CI, optionally invoke the CI-fix
   agent (`ci_fixer_agent`) up to 3 times on failure, pass the approval
   gate, merge, sync local main. An improver that returned no commit is
   not pushed and opens no PR: its `stage0-<lang>` record, whose key names
   the language (#4017), ends `escalated`, and that language halts (#3978).
2. For each entry of the ordered queue, in order: spawn `plan[i].agent` (with
   `isolation="worktree"` when `plan[i].isolation` is `true`/absent,
   without it when `false`) off the latest base; a worktree group
   returns a worktree branch; push, open a PR, run the same CI cycle,
   pass the approval gate, merge, sync. An advisory group
   (`plan[i].advisory: true`) returns no worktree branch and opens no PR:
   its reported entries are recorded and the stage ends `advisory`. A
   worktree group whose agent made no commit pushes nothing and opens no
   PR: its stage ends `no_action` or `escalated` (#3978). Only then move
   to the next entry.

**The approval gate (#224, Phase 2 of #476):** a maintenance merge requires an
approving review from `claude-approver[bot]` or a human — the pipeline never
posts approvals with the operator's identity. The Approver is **user-invoked
locally** via `/development-<lang>:approve` skills (Python, Java, Swift, Go)
rather than CI-driven. When the user runs the skill, it mints an Approver
token locally from system Keychain, posts the verdict as `claude-approver-bot`,
and requires no Claude platform account.

For orchestrator-driven maintenance PRs after CI green, the orchestrator polls
`reviewDecision` (10-minute budget); an Approver `REQUEST_CHANGES` triggers an
in-run re-ingest fix round (max 2 per PR). If no approval arrives within the
budget, auto-merge is armed so the PR merges when an approval eventually lands
(via the user-invoked skill). The same rule applies to vendor PRs handled by an
`isolation: false` group (in `development-python`, `python-dependabot-snyk-triage`):
merge only if already approved; otherwise arm auto-merge.

This serialization means each group's work runs against the latest
post-merge state. There is no local merging, no topological ordering of
worktree branches, and no rebasing. The pipeline ends when every
group has either merged, armed auto-merge awaiting approval,
escalated, reported as advisory, or ended with nothing to change
(`no_action`).

`missing_tooling` lists tools the project hasn't configured. The
dispatcher builds it directly from `tooling_configured` (entries with
value `false`) — without spawning per-tool agents in unconfigured mode.
The orchestrator surfaces this to the user as a checklist alongside
the merged PR list.

### Approver skills — user-invoked local approval (Phase 2 of #476)

Each language plugin ships an `approve` skill that users invoke locally to post
approval verdicts to GitHub. Unlike the old CI-driven model, approval is now
**user-controlled and client-initiated**.

**Invocation:**

```bash
/development-python:approve <PR>    # Python projects
/development-java:approve <PR>      # Java/Gradle projects
/development-swift:approve <PR>     # Swift projects
/development-go:approve <PR>        # Go projects
```

**Flow:**

1. User invokes the skill (or it can be called by an orchestrator after CI green).
2. Skill mints Approver token locally: reads the app ID registered for the repository's owner
   (`owners[<owner>]` in `~/.config/claude-plugins/apps.json`, #1683), fetches that owner's private
   key from system Keychain, calls GitHub API to mint a 1-hour installation token.
3. Spawns the language-specific `-approver` agent (same agent as CI) with `DRY_RUN=false`.
4. Agent posts the verdict to GitHub as `claude-approver-bot` using `gh pr review`.

**Security & portability:**

- **No platform lock-in:** Token is minted locally. No Claude platform account or GitHub
  Actions required. Works with any AI coding assistant.
- **Approver App is user-registered:** Each developer registers their own Approver App
  via `register-claude-apps.zsh` (once per owner — your login, or an organisation with `--org <slug>`).
- **Minimal permissions:** Approver App has read-only code access + pull-request review posting.
  Can't push code or modify configuration.
- **Token lifetime:** 1 hour (GitHub default), auto-expired. Re-mint on demand.

**Integration with orchestrator:**

When the orchestrator finishes CI on a maintenance PR and needs approval, it can arm
auto-merge with a 10-minute poll timeout. The user then runs the appropriate `/approve`
skill to post the verdict. The orchestrator detects the posted review and proceeds with merge
(or re-ingest if `REQUEST_CHANGES`).

### Changes that always need a human

Some changes are too risky for an AI approval whatever the diff looks like, in
every repo type (#3571, #3651). One list names them, and a script's answer
decides whether a PR touches it, never an Approver's judgement:
`development/scripts/approval/always-human/check.zsh` checks a PR against
`list.json` beside it, the **shared list**, and names every entry the PR hits
(#3668). Its header states the input, the output and the file formats. The
shared entries are:

- **`workflow`** — a change to `.github/workflows/`. One exception: a Dependabot
  or Renovate PR that only raises the version of a GitHub Action by a patch or
  minor version is not a hit. A major version, a raise whose size the script
  cannot tell, and every other change there stay hits. A pinned commit takes its
  version from the comment after it, and a reusable workflow is not an action.
- **`approval-machinery`** — a change to the approval and identity machinery,
  stated below.
- **`open-blockers`** — a review dossier in the PR body that still reports open
  blockers.

A PR counts as a Dependabot or Renovate PR only when the account GitHub reports
as its author is the Dependabot or the Renovate app (`dependabot[bot]`,
`renovate[bot]`). A title, a branch name or a commit author never counts, and an
author the script cannot establish gets no exception.

The approval and identity machinery entry is hit by a changed path, the old path
of a renamed file included, that contains `approver` in any letter case, that
lies under a `skills/approve/` directory, or that is named
`resolve-approval.zsh`, `claude-apps-owner.zsh`, `install-claude-apps.zsh`,
`register-claude-apps.zsh` or `mint-maintenance-token.zsh`. It is also hit by a
change to the script that checks the list, to the shared list, or to a repo
type's additions, a matcher it ships included. All of these live in a directory
named `always-human/`, which is how the script knows them.

In a generated repo the approval and identity machinery entry is also hit when
the `approval` value in `.maintenance.yml` differs between the base and the head,
or when the file cannot be read on either side. Any other change to
`.maintenance.yml` is not a shared hit; a repo type can add it. A change to a
`CODEOWNERS` file at the root, under `.github/` or under `docs/` hits the entry
in every repo type, because the file names who counts as a code owner. For the
`approval` value, a key or a file present on only one side counts as a different
value, and a repo with no `.maintenance.yml` on either side does not hit this
part of the entry.

A repo type adds entries from its own plugin. An entry is declared as a changed
path, the content of a changed file or the readiness risk of the PR's story;
whatever these cannot express is decided by one matcher the repo type ships,
which the shared script runs from the installed plugin and never from the PR's
checkout. The script hands the matcher the changed paths with the old paths of
renames, the base and head content of each changed file, the story's readiness
risk, and whether the PR's author is Dependabot or Renovate, which the script
alone decides. The matcher answers with the entries it hits, with clear, or with
cannot judge; a matcher that fails or answers anything else is cannot judge,
never clear. A matcher only adds hits and cannot remove or weaken a shared hit.
A matcher is approval machinery: a change to it hits the list.

The additions are `<plugin>/always-human/additions.json` and, when that file
declares one, `matcher.zsh` beside it. The repo type's approve skill passes the
file to the script, so a new entry changes neither the shared list nor the
script.

**The script has three answers.** `clear`, `hit` with every entry named, and
`cannot-judge` with the reason: an unreadable dossier, a PR with no changed
paths, unreadable additions, a matcher that cannot judge. `cannot-judge` wins
over `hit` and is never read as clear.

**An Approver has two results**, stated in one form a script reads, which
`development/scripts/approval/approver-result.zsh` prints: **approved**, or
**needs a human** with the reason. `APPROVE` on a PR the script found clear is
approved. The check names the head it judged, and the approve skill passes the
form only a check whose head is the head the verdict was posted on. Any other
verdict, a hit on the list, a check that cannot judge and a run that posts
nothing are needs a human.

No Approver uses the list or the result form yet: the later slices of #3651 move
them over, and until then the claude-plugin Approver keeps its own bar.

## Review finding schema (review panels → consolidator)

The `development-<lang>:review` panels (Swift 7 agents, Python 6, Java 6,
Go 6 — #449, #966)
report findings as prose in the native `[CRITICAL|WARNING|SUGGESTION]` format,
for humans. The autonomous story-delivery loop (#557) also needs those findings
in a form a consolidator can parse, deduplicate, and count. So the review panel
has **every reviewer emit a machine-readable JSON block alongside its prose**
(#558): the prose is unchanged and stays for humans; the JSON is for the
machine. The severity taxonomy is untouched — the JSON carries the same
severities.

**The emission directive lives in one place, not copied into every reviewer definition.** Rather than copy the
JSON instruction into every reviewer agent's definition, the `review` skill
**injects it into each agent's launch prompt**, substituting that agent's
`dimension` and `reviewer` name from its Step 1 table. The reviewer agents stay
pure prose reviewers; only the skill knows about the JSON layer. A new language
wires this up once — in its own `review` skill's Step 1 — and every reviewer it
launches emits the block for free, with no per-agent boilerplate to maintain.

**Step 1 has a second injection duty since #1434**, and it is per-panel for the
same reason: from round 2 on the loop's dispatch descriptor carries
`fix_verification_path`, and the `review` skill must
forward it into each agent's launch prompt — the previous round's blockers to
verify (the only way a fix that silently did not land gets re-raised, since a
delta round cannot re-derive it). The descriptor hands the panel no waived-suggestion list (#3168).
Each panel also states that when it DOES verify a
non-empty carry it **reports how many carried entries it confirmed**, how many
it re-raised and how many it left unconfirmed — on ANY
round whose `fix_verification_path` holds entries, and whatever it writes to the
findings file, `[]` or otherwise. Since #2010 each carried entry has exactly
one owner — the reviewer of its own dimension, the only reviewer shown it
(`review-dispatch.zsh split-carry` hands each reviewer only its own
dimension's entries) — and exactly one of three outcomes from that owner —
confirmed, re-raised, unconfirmed: a re-raise cites what the reviewer observed
still present (the file:line and the unchanged text, or the passing mutation),
never the absence of a fix, and an unconfirmed entry is a count the reviewer
reports, never a finding it writes. A missing paragraph, arm or check counts
too (#1616): a carried omission whose file:line the owner checked and found
unchanged is observed still present, so it is re-raised, unless the fix pass
added the missing thing there or elsewhere, which confirms the entry. An
omission whose need the fix pass removed is confirmed too, never re-raised
(#3764): the text that required the missing thing is gone, or was rewritten so
that nothing is missing any more. *(The
panels' prompt lines gain this clause in the later parts of #1616.)* Each reviewer's
triple counts its own entries, so the TOTALs sum to the carry's length. *(Retired by #2010: the #1583
rule that every reviewer accounts for every entry, one outcome per reviewer,
with one confirmation from any of them deciding the entry.)*
That triple is what tells a result which passed
verification from one that skipped it, and `/development:resolve-issue` §3.5
step 2 keys a recovery arm on its absence — so scoping the duty to a clean `[]`
would make a legitimate round (carry confirmed, new blockers found) look failed.

Each panel also states that an **empty** scope handed down
by the loop is never a licence to review the whole project, and that on a
**delta** round **that carries nothing** the panel must still write `[]` rather
than no file at all. Two qualifications ride with that, and a panel is not
correctly wired without them. Not on a **full** round: there an empty scope
means the story diff itself is empty, and `[]` would be the CONVERGED condition
over a story that changed nothing. And not when the round's
`fix_verification_path` holds entries — a bare `[]` would retire carried
blockers with no agent confirming them, so each reviewer is dispatched
with its own dimension's carry, and every entry is accounted for by its owner
as one of confirmed, re-raised, unconfirmed; the loop, not the panel, refuses a
round in which an entry is neither confirmed nor re-raised by its owner (the
CARRY-UNACCOUNTED arm, below). A `null` or unreadable carry on a round ≥ 2
is a **different** case, not merely "the same as non-empty" — and it is read
from the descriptor's `fix_verification_path` **or** hook mode's
`$REVIEW_FIX_VERIFICATION`, since a hook-mode panel sees no descriptor at all
and would otherwise declare every hook-mode round's carry absent. When neither
names a readable carry the caller omitted `--fix-verification`, so there is
nothing to enumerate and nothing to cite. All eleven panels therefore write **no findings file at all** there and
report the slip to the caller, naming the flag — absence of the carry is never
evidence of an empty one, and the missing aggregate is what makes the caller's
omission surface as a refusal instead of a silently unverified round.

All eleven panels (`claude-plugin`, `python`, `java`, `go`, `swift`, `javascript`,
`kubernetes`, `opentofu`, `composition`, `shell`, and the `react` topic panel)
carry **both rules**, with the empty-scope one's two qualifications, the
confirmation-count report and two later duties: since #1583 —
the hook-mode sidecar duty (write the per-entry accounting to
`$REVIEW_FINDINGS.carry.json`, or the loop refuses the round), and
since #2010 — the split-carry duty (split the round's carry with
`review-dispatch.zsh split-carry` and hand each reviewer only the path its own
dimension maps to, never the whole-round `fix_verification_path`); a new panel
is not wired up until it states them all. A topic panel
running **beside** a language panel writes both that sidecar and its findings
array only to paths given to that panel specifically, and otherwise returns them
for the joiner to merge into the round's one file and one sidecar — so it never
overwrites the language panel's. The
invariant is the two duties, **not the bytes** — each panel spells them in its
own scope vocabulary (the repo, the project, the rendered temp tree) and against
its own not-applicable terminal, and `kubernetes` necessarily says more, because
its render-first flow has a terminal that otherwise writes no findings file at
all — and `opentofu` likewise, because its pre-dispatch gate has the same
kind of terminal. Where each rule sits also varies: `kubernetes` and
`opentofu` carry the empty-scope rule inside their dispatch step, every other
panel in the scope preamble **above** `## Step 1`. Read a
divergence in wording or placement as adaptation, and only a **missing duty** as
drift — normalising `kubernetes` to the generic phrasing would delete the
temp-tree scoping and the `[]`-versus-`.failed.json` reconciliation that keep
its own gate from licensing a whole-tree review.

### The finding object

Each reviewer emits one fenced `json` block whose body is a **JSON array of
finding objects** (`[]` when it found nothing). Each object has exactly these
fields:

| Field | Type | Value |
| --- | --- | --- |
| `severity` | string | `CRITICAL` \| `WARNING` \| `SUGGESTION` — the native taxonomy, same as the prose tag |
| `dimension` | string | the emitting agent's dimension (enum below) |
| `file` | string | repo-relative path |
| `line` | integer \| null | line number, or `null` for a file-level finding |
| `title` | string | the finding title (same as the prose title) |
| `description` | string | one- or two-sentence explanation — plus, on a capped tool-verdict finding (#1584), the two structured lines `decides: <command>` and `proposed-severity: …` appended to this same field, each on its own line; they are the conductor's parse target |
| `suggested_fix` | string | concrete remediation (may be `""`) |
| `reviewer` | string | the emitting agent's name (e.g. `python-bug-hunter`) |
| `round` | integer | the review round from the agent's prompt; `1` when the panel runs standalone |

**One field a reviewer never writes (#1584).** Between the panel and
consolidation the **conductor** may stamp a tenth field, `decided:
"red"|"green"`, onto a finding whose claim was a tool run's verdict and whose
deciding command it ran — the *decided pass*, stated once in
`development/skills/resolve-issue/reference/review-loop/decided-pass.md`. It is written
**after** the panel, into the conductor's own aggregate (never the
`.review/` dispatch sink), so the nine fields above remain exactly what a
reviewer emits, and `consolidate-findings.zsh` accepts the tenth additively.

**Dimension enum.** The five core dimensions are shared across all languages
(the #449 enum): `bugs` (`*-bug-hunter`), `security` (`*-security-reviewer`),
`performance` (`*-performance-reviewer`), `code_quality` (`*-code-quality`),
`tests` (`*-test-reviewer`). A sixth, **`resilience`**
(`*-resilience-reviewer`, #966), is shared by every **service** language — Go,
Java, Python, Swift, JavaScript (Node) — and checks the six-mandate resilience
policy on a diff (below). It is deliberately absent from `development-claude-plugin`, which
reviews a plugin repo: there is no outbound dependency call to circuit-break.
Swift adds one language-specific dimension, `swift6_compliance`
(`swift6-compliance`), for seven Swift dimensions in total. A language may
extend the enum with its own dimension the same way; the core five never change
meaning.

`development-javascript` (#1071) ships the core five plus `resilience`, for six
JavaScript dimensions, as `js-*` agents — `js-bug-hunter`,
`js-security-reviewer`, `js-performance-reviewer`, `js-code-quality`,
`js-test-reviewer` and `js-resilience-reviewer` — the prefix that plugin's
maintenance agents already used. Its `resilience` reviewer compares against
`opossum`, the blessed Node breaker (#1145), and is bounded to the outbound
calls the diff touches, so a browser-only diff yields no findings from it. It
has no approver yet, so the Approver half of the #1147 discussion below does not
apply to it.

`development-kubernetes` (#1153) extends it with two more, and ships **three**
dimensions in total — the core one first, each written as
dimension-then-agent so the pairing is machine-checkable:
**`security`** (`kubernetes-security-reviewer`),
**`reliability`** (`kubernetes-reliability-reviewer`), and
**`argocd`** (`argocd-advisor`). It
carries none of the other four core dimensions — there is no application code in
a manifest tree to hunt bugs in, benchmark, or unit-test.

**`reliability` is not `resilience`, and the difference is the artifact.** The
two are near-homonyms sitting side by side in one dimension enum, and a reader
meeting them in the same vocabulary may take them for duplicates. (A single
review *round* never emits both: `plan` resolves exactly one `repo_type`, and
`kubernetes` is a no-language fallback any supported language beats — so a Go
repo that also ships charts is reviewed by the Go panel alone. Only a
deliberately hand-invoked second panel produces both. The *maintenance*
dispatch is the one that genuinely composes alongside a language plugin.) They
never look at the same thing: `resilience` reviews **application code**'s
outbound-dependency behaviour (breakers, timeouts, registered fallbacks);
`reliability` reviews the **rendered manifest**'s availability posture (probes,
PDBs, replicas, rollout strategy). A service with perfect breakers still goes
down when its Deployment has one replica and no PodDisruptionBudget, and no
`resilience` reviewer would ever see that.

Like every non-core dimension, both inherit the known `build-dossier.zsh`
`$core` gap (#1148) described below: a **clean** run emits no key at all, which
is indistinguishable from "never ran".

The **consolidator** needs no teaching about a new dimension: it keys findings
on `[file, line, dimension, title]`, with no dimension allow-list. One
downstream surface is **not** so accommodating, and the gap predates
`resilience` — Swift's `swift6_compliance` has had it since #447:

- **`build-dossier.zsh` carries a new dimension only when it reports
  findings.** `$core` is the hardcoded #449 five; `$dims` is that set unioned
  with the dimensions that actually produced findings. So a **clean** run of a
  non-core dimension emits no key at all, which is byte-indistinguishable from
  "never ran" — while a clean *core* dimension is emitted with `clean: true`.
  That inverts the very purpose of the clean signal (letting the Approver lower
  a lens's residual-risk weight). Making `$core` panel-aware is tracked in
  **#1148**; it has to be `repo_type`-aware, since a `development-claude-plugin`
  review legitimately never runs `resilience`.

The **Approver** does now label and look through every dimension its panel
ships (#1147). Each `*-approver` agent's risk-register walk (step 10) tracks its
panel's dimension table rather than a fixed set — six lenses on Go/Java/Python,
seven lenses on Swift — and its `"dimension"` enum lists them all, with the panel's
table named as the authority so the next dimension is a lens on arrival rather
than a defect. The bootstrap `approver-policy-core.md.tmpl` has no lens walk of
its own (its register comes from the per-type risk factors); it states outright
that `dimension` is not a closed enum and that the `/development-<lang>:review`
panel's dimension table decides — not the overlay, which carries only the
`suggested_agent` vocabulary. The
operator-facing mirrors (`development-<lang>/docs/<lang>-approver.md`) restate
the walk — and, on Go/Java/Python, the enum too — and are kept in step.

The claude-plugin panel (`development-claude-plugin:review`, the fallback
`repo_type` for repos that detect no language — epic #810) extends the enum the
same way: `prose_logic` (`claude-plugin-prose-logic`), `contract`
(`claude-plugin-contract-integrity`), `script_quality`
(`claude-plugin-script-reviewer`), `manifest` (`check-manifests.zsh`) and
`manifest_bump` (`claude-plugin-manifest-check`) are its extension, while `tests`
**reuses** the core dimension and its `*-test-reviewer` convention
(`claude-plugin-test-reviewer`) — six claude-plugin dimensions in total (#2008).
`manifest` is the one dimension produced by a **script** rather than an agent:
`development-claude-plugin/skills/review/scripts/check-manifests.zsh` owns every
deterministic manifest check (bump presence, needless bumps, `plugin.json` ↔
`marketplace.json` lockstep of version, plugin set and `source` path, and
`X.Y.Z` well-formedness), runs on every round at script cost, emits its findings
at their real severity, and accounts for its own carried entries — re-raising
or confirming each, never `unconfirmed`. The agent keeps only what needs
judgment, bump size, as `manifest_bump`. The five agent dimensions share one
schedule (#2009, #2925 part 3b): each runs on round 1 and on every closing full
sweep (`scope_mode: "full"`, the residue-promoted sweep and the grant beyond
the ceiling included); on a delta round it runs unless the plan's
`skippable_dimensions` holds its dimension — for `contract`, which
`review-dispatch.zsh plan` emits only when the pure selector
`select-contract-dimension.zsh` finds that the fix pass touched no contract
surface — failing closed, so a delta it cannot judge runs it; and a carried
entry brings its dimension back by
`development/skills/resolve-issue/reference/review-loop/carry.md`'s *Carry-driven
dispatch (#2008)* rule. The review skill's Step 1 table is the round's plan.

`development-react` (#959) is the first **topic** panel: `review-dispatch.zsh
plan` lists `development-react:review` in `topic_review_skills` when
`is_react` fires, and it runs beside the JavaScript language panel rather than
instead of it (*Review-panel invocation contract*, below). It extends the enum with
two dimensions, **`react_idioms`** (`react-idioms-reviewer`) and
**`react_styleguide`** (`react-styleguide-reviewer`, #3019), and carries
none of the core five: the JavaScript panel beside it reviews those. Each name
carries the topic prefix every topic-panel dimension must carry, so it can never
collide with a language panel's dimension in the one round both join. Its
severity is **fixed per check** in the reviewer itself, so the loop converges:
a Rules of Hooks violation (including a stale closure the reviewer can show) is
`CRITICAL`, server state fetched outside TanStack Query (ad-hoc `useEffect`
fetching, or an alternative server-state library) is `WARNING`; the reviewer
has no other check. `react_styleguide` runs only when the reviewed repo has
`styleguide/CHECKLIST.md` at its root and the round's scope holds a UI file, or
when the carry holds one of its entries. On a full round that the language
panel reports NOT APPLICABLE, the loop keeps the dimension's findings, joined
in step mode with the fallback panel's (#3427); in hook mode such a round
already has a findings file and engages no fallback. Its bar is
one row: a violated
`[review]` item of that checklist, read from the file on every run and quoted
verbatim with its `STYLEGUIDE.md#<anchor>` rule, and a WCAG 2.2 AA violation the
reviewer can show in the source, are each `WARNING`, whatever the repo's
accessibility gate does; `[design]` and `[mechanical]` items are never checked,
and a tool-verdict claim is capped by the evidence rule. Like every non-core
dimension each inherits the `build-dossier.zsh` `$core` gap (#1148).

### Scope-bounded severity (#982)

Reviewers that carry the rule (below) assign severity **relative to the story's
stated scope**, not in the abstract. A finding is `CRITICAL`/`WARNING` (blocking)
only when its remedy stays within what the issue asked to change. **A
pre-existing defect that would block, but whose only correct fix expands the
change beyond the story scope** (a subsystem to refactor, or a guard the issue
never mentioned that lives in code the story never touched), **is reported at
`SUGGESTION` with a Description line `follow-up: <the defect, in one line>`.**
That line sits in the same position and style as the evidence rule's
`decides:` line (*Terminating severity bars* below), so the consolidator detects
both lanes the same way. Such a finding never blocks a round, and the dossier
lists it under *Suggested follow-ups*, which `build-dossier.zsh` renders
since #3170. A plain out-of-diff observation below the
bar is not reported at all. Nothing blocking-grade is lost, because the defect
rides into the dossier under *Suggested follow-ups* as a non-blocking Low; only
an observation that would not block anyway is dropped. A scope-expanding remedy
no longer forces a round of work the story never authorized — the #976 round-1
overreach that round 2 then reverted. **This
ISSUE-scope demotion only activates when the reviewer is actually given the
issue's stated scope.** Under today's panel wiring the reviewer receives only a
review scope (a file list), not the issue text, so carve-out (3) below fires and
full severity is kept (fail-safe) for every defect **in the reviewed change**;
passing the issue scope into the panel — the step that makes the bound bite in the
resolve-issue loop — is tracked follow-up (#988).

A coverage gap confined to code the change **never touched** is a different
question, and stays demotable under carve-out (1): its extent is read off the
change itself — the diff, or the file list the reviewer was handed — not off an
*issue* scope that was never supplied. Carve-out (3) forbids inferring the
**issue** scope, not observing the change's own extent; `claude-plugin-test-reviewer`
states the same split where its mutation bar meets this rule.

**Three carve-outs keep this from muzzling real blockers.** (1) **Tests and
coverage for the change under review are always in-scope** — they are part of the
story's definition of done, so a genuine coverage gap keeps full severity even
though its remedy adds a test file (a test reviewer whose only remedy is "add a
test" is not scope-expanding). This holds **even when the gap pre-dates the
change**: for tests and coverage of code the change touches, (1) takes precedence
over (2), and only coverage gaps confined to code the change never touched are
demotable. (2) A **defect the change under review *introduces*** is always
in-scope wherever its remedy lands (adjusting or reverting the change is by
definition in-scope) — scope-bounding applies to **pre-existing** defects only,
which is the #976 case; when a reviewer cannot tell from its inputs whether the
change introduced the defect, it treats it as introduced and keeps full severity
(fail closed). (3) When the reviewer is **not given the issue's stated scope** (the
panel launch prompt passes a review scope — a file list — not the issue text), it
treats every defect in the reviewed change as in-scope and assigns full severity
rather than demoting on an inferred scope. The five test reviewers state all three
carve-outs; `claude-plugin-script-reviewer`, a logic dimension rather than a tests
dimension, states carve-outs (2) and (3) only (numbered (1) and (2) locally in
that file) — the coverage carve-out (1) is tests-dimension-specific.

This **adds** obligations to the severity taxonomy; it never weakens the bar for
in-scope defects, which keep their full severity. The rule currently lives in the
per-file *Reviewing thoroughness (#982)* section of each panel's test reviewer
(`go-`/`java-`/`python-`/`claude-plugin-test-reviewer` and swift's `test-reviewer`)
and `claude-plugin-script-reviewer`; extending it to the remaining review-panel
dimensions (bugs, security, performance, code-quality, resilience, and the
claude-plugin prose-logic/contract/manifest reviewers) is tracked follow-up (#987), not yet
done — no shared convention file or prompt-injection carries it. It is honoured mechanically
downstream: `SUGGESTION → Low`, and Low never blocks a round (see the consolidator
below, whose Low filter keeps a Low carrying a `follow-up:` line, #3169).

Reviewers also **enumerate every instance of a repeating pattern in one round**
rather than one exemplar per round; the fix pass sibling-sweeps to match (both in
the reviewer prompts and resolve-issue's fix-round step). This is a per-round
thoroughness *increase*, orthogonal to the schema fields here.

### Terminating severity bars (#1433)

A second, differently-scoped convention sits alongside scope-bounding above, and
only in the claude-plugin panel so far. Its reviewers that carry a bar do so in a
`## The <name> bar (severity rule — this bounds you)`
— today `claude-plugin-prose-logic` (the *behavioural* bar, the original),
`claude-plugin-contract-integrity` (the *consumer* bar) and
`claude-plugin-test-reviewer` (the *mutation* bar). Each states a two-row
(`CRITICAL`, `WARNING`) severity table and one bolded, **falsifiable** rule that a finding may not carry
`>= WARNING` unless it names the rule's own falsifier: the concrete wrong action a
model would take, the concrete wrong action a named consumer takes because of the
drift, or a concrete mutation of the source under test that the current suite would
pass. Each agent's Reporting Format then requires that falsifier in the finding
body, so the bar is enforceable rather than advisory.

The point is a **fixed point**: a bar phrased as a judgement ("assertions too weak",
"misleads the next editor") has none, because every fix is a new artifact reviewable
under the same bar — the generator epic #1431 was filed to close.

**A reviewer reports only what blocks: `CRITICAL` or `WARNING`. A plain
observation below the bar is not reported.** `SUGGESTION` survives in two
reviewer lanes only: the evidence-capped severity of a tool-verdict claim that
carries `decides:` / `proposed-severity:` (#1584, the evidence rule below), which
the decided pass can still raise on a real red; and a scope-bounded defect that
carries a `follow-up:` line (*Scope-bounded severity* above). That rule holds
for every panel's reviewers, whether or not they carry a bar. The bars bound
*severity only*: a finding a bar demotes below `WARNING` — the delta-round rule
below included — is not reported unless it falls in one of the two lanes.
`tests/claude-plugin-review-severity-bars.bats` is the guard, and it asserts the
bars are one convention rather than a set of ad-hoc rules — including against this
section. It derives the roster from the tree rather
than transcribing it, which is why no count is stated here: a fourth reviewer given
a bar reds that test rather than silently leaving this paragraph stale. Giving the
remaining panel reviewers a bar is not done; it belongs to epic #1431, which filed
this convention, not to #987, which tracks extending the *scope-bounding* rule
above.

**The mutation bar carries a delta-round rule (#2011).** On a delta round the
test reviewer demotes an untested branch or an unpinned sentence below the bar
when it lies inside a range the previous fix pass **added**, and keeps full
severity inside a range that rewrote or removed prior-tree lines. That is the
treadmill the bar exists to stop, re-entering through coverage: each guard a fix
pass adds would otherwise be the next round's `WARNING`. The ranges reach the
reviewer through two contracts: the plan descriptor's `delta_hunks`, and the
claude-plugin review skill's `Fix-pass hunks (delta round):` prompt line, which
it adds only when `scope_mode` is `"delta"`. Round 1 and every full sweep
therefore review at the unchanged bar. The rule fails closed: no hunks line
means it does not apply, and a branch or sentence the reviewer cannot place
keeps full severity. **There is no acceptance-criteria exception.** The panel is
never handed the issue text, so a reviewer could not apply one, and the closing
full sweep catches a fix-introduced gap on behaviour the criteria name at the
full bar before any PR opens. The rule's wording lives in the agent's
`## The mutation bar` section and is pinned there by the same guard.

**The evidence rule (#1584) is a fourth severity-bounding rule, and the first
carried by *every one* of this panel's read-only reviewers.** It sits under
`## The evidence rule (a tool's verdict needs the tool run)` in every reviewer
whose frontmatter is the read-only set `tools: Read, Grep, Glob`, and it is
byte-identical across them: a finding whose claim IS a tool run's verdict
carries `SUGGESTION`, whatever the agent's own bar would give it, unless the
reviewer ran the tool and quotes it. Its falsifier is not a sentence but a pair
of Description lines — `decides: <command>` and
`proposed-severity: CRITICAL|WARNING` — and, per the convention above, each
agent's Reporting Format gives those lines a slot, so the rule is enforceable
rather than advisory. The line it draws is **observation vs. execution**, not
subject matter: a defect read out of the artifacts (two manifests disagreeing
about a version, a changed script with no test file beside it) keeps full
severity under the agent's own bar, so this rule does not swallow the manifest
or mutation bars it sits beside. What promotes a capped finding is the
**conductor**, not the reviewer and not the consolidator — the *decided pass*
runs each `decides:` command against the round's minted tree and rewrites the
severity only on a real red. `tests/reviewer-evidence-rule.bats` is the guard,
deriving its roster **repo-wide** — every tracked `*/agents/*.md` whose
normalised frontmatter tool set is the read-only one, not this panel's directory
alone (#1644) — so every panel's read-only reviewers carry the rule, and the
conductor half, already generic, has a `decides:` line to run on every stack.
The set is never implicitly split: an agent the sweep derives either carries the
rule or is named, with its reason, in `tests/reviewer-evidence-rule.exemptions`
(today the bootstrap skill's pre-write checks, which no review loop dispatches),
and the guard fails a stale, unreasoned or rule-carrying entry as surely as an
unexempted agent without the rule.

**One DESIGN limit is deliberate, and it is filed.** The pass settles a finding on
the round that *raises* it; a blocker it promoted and the loop then **carries**
is re-decided by nothing, so it can be retired on a "confirmed" no read-only
reviewer could observe, or stranded as CARRY-UNACCOUNTED because none may
confirm or re-raise it — **#1647**, which is a #1583 carry-accounting change as
much as a #1584 one. The pass is strictly better than the simulated verdicts it
replaced, but **do not read the gap as safe-by-construction**, and its two
outcomes fail differently. The CARRY-UNACCOUNTED outcome reaches a human; the
*retirement* outcome — a promoted blocker dropped from the carry on a
"confirmed" no read-only reviewer could observe — fails **silently**, which is
why the reference tells the conductor to treat a `decided: "red"` carry entry as
unsettled. A second, smaller limit is wiring rather than design: the pass is
a **conductor** step, so it exists in step mode only — a hook-mode round
(`--review-cmd`, the bats test seam) has nobody between the panel and the
consolidator, and its tool-verdict findings simply stay capped.

### Aggregation (per round)

Each review skill's synthesis step concatenates every agent's JSON array into a
**single findings array for the round** and writes it to one findings file (the
caller/orchestrator supplies the path; the panel defaults to
`review-findings-round-<round>.json`). Because every finding is self-describing
— it carries its own `reviewer`, `dimension`, and `round` — aggregation is a
flat concatenation, no join. `jq` then reads severity counts straight off the
aggregate:

```bash
# per-severity counts for a round's aggregate
jq '[.[].severity] | group_by(.) | map({severity: .[0], count: length})' \
  review-findings-round-1.json

# blocking-finding count (Critical + High == CRITICAL + WARNING, per #557)
jq '[.[] | select(.severity == "CRITICAL" or .severity == "WARNING")] | length' \
  review-findings-round-1.json
```

The consolidator (#561) consumes this aggregate; the severity→blocking mapping
(`CRITICAL→Critical`, `WARNING→High`, `SUGGESTION→Low`; Critical + High block)
lives with it, not here.

## Resolve profile contract (`resolve-profile`, #1504)

`/development:resolve-issue` is **one** conductor read by every repo type, so a
rule true of a single type is a tax on all the others — and a collision point,
since plugin-side and loop-side edits land in the same file. The **profile** is
the seam that fixes both: a skill named `resolve-profile` in plugin
`development-<repo_type>`, holding exactly the driver rules that are true of that
type. Ownership and load point the same way — the plugin that owns a type's
review panel owns that type's driver rules.

A profile is:

- a skill at `development-<repo_type>/skills/resolve-profile/SKILL.md`;
- whose frontmatter `description` **begins** `Loaded by /development:resolve-issue
  — not for direct use`, so it reads correctly in `docs/reference/commands.md`
  and nobody invokes it by hand expecting a workflow;
- whose frontmatter `name` is `resolve-profile`, because §1b invokes it by that
  name — a mismatch makes the load silently take the missing-profile fallback;
- whose frontmatter carries `disable-model-invocation: false`, since §1b loads it
  by name and disabling that silently degrades every run of the type to the
  conductor's generic rules behind a one-line notice;
- whose body carries **exactly these six `##` headings, in this order** —
  **Gate**, **Version bump**, **Panel**, **Fix-pass rules**,
  **Documentation expectations**, **Residue**.

A heading with nothing to say says **none** — it is never dropped. The roster is
the contract, so readers key on it rather than on presence, and a type that
acquires a rule later has a place to put it that no reader has to learn about.

**Six further clauses became normative with #1505**, when the roster grew past
its first member. They are stated here because this is the site
`tests/resolve-profile-contract.bats` gates and the site MAINTAINING.md's
registry row points at — a profile written to the list above alone would red:

- a `none` heading carries a **reason**, not the bare word, so the next author
  can tell a heading that is empty by decision from one that is empty by
  accident;
- in a profile with no attestable runner, each trailing `none` heading that a
  step dereferences names the **evidence source** that would produce a rule for
  it (#1502 today);
- such a profile's **Gate** states `--gate-attest: not applicable` explicitly —
  the flag is fail-closed only on a *mismatch*, so silence invites a caller to
  pass a value no gate ever produced;
- its Gate is **pinned by two tables in that sweep**, not one. `_gate_pairs`
  holds the blessed *command* on both sides, so the profile and the artifact
  that already runs it cannot drift apart — a ci-fixer agent, or the plugin's
  maintenance skill where no ci-fixer ships (kubernetes). `_gate_clauses` holds
  the Gate's *rules*: at least one row per runner-less type, naming each clause
  whose loss would put a run back on an action a review round raised as wrong —
  **whether or not that round blocked on it** (#1558 widened this from
  *already called wrong*, which read as blocking-only: #1505's closing round
  recorded five seams rather than holding the PR for them, and every one of them
  was a wrong action a reader was left on). The row names the sentence that
  **carries the corrective instruction**, never the premise that motivates it —
  a premise survives the rewrite that drops the directive, which is the
  DISCRIMINATING half the sweep cannot mechanise. The table additionally records
  its **per-type row split**, not only its total, since a swap between types
  leaves the total intact.
  A profile that ships only the first reds on the second;
- its **Panel** records the pointer, and states **no dimension list and no
  severity bar**. Both already have exactly one home, with the agent that
  applies them, and a roster or a bar restated here is the second statement that
  drifts (#1432). This is the clause most likely to surprise: summarising a
  panel's dimensions reads like helpful documentation, and `docs/reference/`
  does carry such a summary — but a profile is not that page;
- and its **Version bump** is a *conditional* `none`: it names §4's floor on
  **both** manifests and says it **narrows** that floor rather than superseding
  it, because a detected language beats the `claude-plugin` fallback and such a
  repo would otherwise lose the bump entirely. A type that genuinely cannot
  carry plugin content — `kubernetes`, `composition` or `shell`, each of which
  the fallback ordering reaches only when `is_claude_plugin` is false (the
  dispatcher tries `shell` last, #3631) — states
  that reason instead.

**A profile's Gate may NARROW the conductor's E4 disposition rule, by the same
mechanism and under the same disclosure duty** (#1561). The conductor
dereferences the Gate by name at E4 and tells the reader never to substitute
their own command for a loaded profile's, so the profile is the more specific
rule where the two speak to one event. What it may narrow is the conductor's
unqualified *file it — the epic stays open until that regression is handled*,
and E5's *only after E4 is green* with it: a profile that attributes findings
may rule that a finding its **pre-epic baseline places OUTSIDE the epic** is
reported or filed independently and the epic still closes, since holding it open
would strand delivered work on a regression no child caused. The narrowing is
legitimate only when the profile **says so in the open and gives the reason**,
exactly as Version bump does — a silent divergence between a profile and the
step that loads it is drift, not a narrowing. The conductor's own sentence stays
unqualified for now; the reciprocal edit belongs to whichever story next has
`development/skills/resolve-issue/SKILL.md` in scope.

**The load point is §1b**, between the conductor's §1 (branch) and §2
(implement): `review-dispatch.zsh detect --repo .` reports the repo type, and the
conductor invokes `development-<repo_type>:resolve-profile` **by name**, the same
composition `/development:maintenance` already uses for
`development-<lang>:maintenance`. Detection reuses `plan`'s detector exactly (one
`_repo_type` function, one `detect-stack.sh` call, one fallback ordering), so the
§1b profile and the §3.5 review panel can never be chosen for different types.

**A missing profile is a fallback, never a refusal.** The conductor emits one
line naming the absent skill and **continues** with its generic rules.
`unsupported_repo_type` is **not** reused for this — that name stays exclusively
`review-dispatch.zsh`'s exit-3 condition, which is a repo whose *type* could not
be determined at all.

**Since #1505 every emitted `repo_type` ships a profile**, so the fallback no
longer covers the ordinary case it was written for. What remains reachable is a
**runtime** absence — the plugin for that type is not installed in the session —
rather than a type that has no profile in the repo, which the set-equality below
now reds at build time. The question of whether the fallback should ever become a
**hard refusal** was deliberately parked "until every shipped type has a real
profile"; that condition is now met, so the question is decidable and remains
**open on purpose** — deciding it is a behaviour change to §1b, which #1505
explicitly did not make. Nothing here licenses turning the fallback into a
refusal.

**New type-specific prose goes in the profile, not the conductor.** That is the
rule the seam exists to make enforceable: `tests/resolve-profile-contract.bats`
sweeps `git ls-files 'development-*/skills/resolve-profile/SKILL.md'` for the
contract, and `tests/resolve-issue-conductor-budget.bats` holds the conductor to
a line ceiling, so type-specific text added to `SKILL.md` costs a budget that
text added to a profile does not.

A profile's **Panel** heading *records* the panel that
`review-dispatch.zsh plan` computes as `review_skill`; it never overrides it,
because §3.5 dispatches the descriptor's value and one fact needs one owner.

**Every heading has a settled dereference role (#1805).** **Gate** is
dereferenced at §3 and E4, **Version bump** at §4, **Fix-pass rules** at §3.5's
fix pass (`development/skills/resolve-issue/reference/review-loop/exit-20-awaiting-fix.md`, recorded
beside the byte-frozen span that holds the fix pass), and **Documentation
expectations** at §2's same-PR user-docs step. Those last two sites apply the
heading's rule unless its body begins with `none` (the conductor's §1b test).
**Panel** and **Residue** are records that no step dereferences: Panel for the
reason above, and Residue because
`development/skills/resolve-issue/reference/residue.md` is the same for every
repo type, so no profile has a residue rule to state.

Profiles populated today: **9** — **claude-plugin** (its blessed
`run-gate.zsh` gate and attestation capture, its degraded-mode relay, its epic
verification command, §4's version-bump rule, the **Panel** pointer above, and
the pin check its **Gate** and **Fix-pass rules** run, #3546),
plus **python**, **java**, **go**, **swift** and **kubernetes** (#1505), and
**javascript** (#1071) (each
naming the whole-suite command its own plugin's ci-fixer already runs, or for
kubernetes the validation tools its maintenance skill names, since that plugin
ships no ci-fixer; each stating `--gate-attest: not applicable` and the **Panel**
pointer with no dimension list). Their **Version bump** is a *conditional*
`none`, not an unconditional one: the five language profiles bump nothing
**unless the repo also ships a `<plugin>/` tree**, because a detected language
beats the `claude-plugin` fallback, so a language repo that ships plugin content
loads *its* profile and would otherwise lose §4's floor entirely; the kubernetes
profile's `none` rests on a cluster-definition repo, not an app one. And
**composition** (#3030), whose Gate has two halves — `validate-workspace.zsh` on
the `.claude-workspace.yaml` manifest, then the whole bats suite through
`run-gate.zsh --tests-dir tests`, with an empty suite *nothing to gate* and
never green. That compound gate is why its `_gate_pairs` row exists although
its Gate names a runner: the validator half is a command no `run-gate.zsh`
attests, so it is pinned to the maintenance gather that already runs it, and
`--gate-attest` is omitted for it as for any compound gate. Its **Version bump**
`none` rests, like kubernetes', on a repo that ships no installable plugin
content. And **shell** (#3630; emitted since #3631), whose Gate is
compound like composition's: a gitleaks secret scan, a syntax check by each
script's shell, ShellCheck on the sh and bash scripts only, and hadolint on
container files, then the whole bats suite, nested
directories included, through `run-gate.zsh` — `--tests-dir tests` when every
bats file sits directly in `tests/`, else `--files-from` a list of them all
with `--tests-dir .`. A
missing tool makes its gate degraded, never green; skipped tests are reported
with their count; a repo with no bats suite has *nothing to gate* in that check,
never a green; and `--gate-attest` is omitted. It carries no `_gate_pairs` row:
no artifact of this family runs those four commands yet, so there is no second
side to pin them to, and its `_gate_clauses` rows pin the rules instead. Its
**Version bump** `none` rests, like composition's, on a repo that ships no
installable plugin content. The plugin-only rules that sit
inside `development/skills/resolve-issue/reference/*.md` byte-frozen sentinel
spans are **not** in it: extracting those is #1804.

With every `repo_type` the dispatcher can emit now carrying a profile, the
profile→type check `tests/resolve-profile-contract.bats` has always made is
paired with its converse: the two sets are equal, so **adding a `repo_type`
without shipping its profile reds the suite** (#1505). That is a **build-time**
requirement only — §1b's runtime behaviour is untouched, and a missing profile
there remains notice-and-continue.

**A profile may ship before the dispatcher arm that emits its type — a
*pending* type (#3630).** The sweep's `_pending_types` list names each such
type, and a pending type is the **only** exception to the profile→type check:
its profile passes that check although `review-dispatch.zsh` does not emit its
type yet. The converse takes no exception — every type the dispatcher emits
still needs its profile. A tripwire holds the list honest: it reds when a
pending type ships no profile, and when the dispatcher already emits a pending
type, so the entry leaves the list in the same PR as the arm that emits it.
Until then nothing reaches a pending type's profile through §1b's detection.
Today the list is empty: `shell` left it in #3631, with the arm that emits it.

### Pre-review self-check (#2014)

The claude-plugin profile's **Gate** opens with a self-check the writer runs
after implementation and before the §3 gate:
`development-claude-plugin/skills/resolve-profile/scripts/untested-surface.zsh
--repo PATH [--base REF]` lists the surface the story diff adds that no bats
case tests and no bats needle pins. It is **advisory, never a gate**: it writes
nothing but stdout, and exits 0 whenever the diff is read, 2 on a usage error,
1 when there is no merge-base. The writer redirects it to
`<worktree_root>/.review/self-check.json`, addresses the items, re-runs it into
the same path, and adds a waiver to whatever is still listed. Each item is:

```json
{ "file": "plug/skills/x/scripts/tool.zsh", "kind": "exit", "line": 42,
  "text": "--dry) exit 3 ;;", "waiver": "defensive guard, not documented behaviour" }
```

- `file` is repo-relative; `line` is 1-based in the post-change file (a prose
  item's: the line its sentence starts on); `text` is the added line, or the
  whitespace-flattened sentence.
- `kind` is `exit`, `flag`, `case-arm` (from a changed `*.zsh` script, judged
  against the `tests/*.bats` files that name the script's basename) or
  `rule-sentence` (from an added `*.md` line under `skills/` or `agents/`,
  judged against every quoted bats literal of 12+ characters). The script's
  header states each predicate.
- `waiver` is **writer-added**, never emitted by the script: a non-empty string
  on every item still listed after the final re-run. That file — the items plus
  their waivers — is the waiver record; there is no other.

The file reaches round 1 through the `plan` descriptor's `self_check_path` key
(*Review-panel invocation contract*, below): the panel brief passes `--self-check` on round 1
when the file exists, and the review skill's prompt template adds a `Self-check
waivers (round 1):` line only when that value is non-null.

**The pin check (#3546).** The writer of a change, on the initial
implementation and on every fix pass, runs `check-pins.zsh` over the
pin-tagged tests its diff can move before the round gate starts. It fixes what
the check reports in the same pass and runs it again. A pin still red after
that stops the round: on a fix pass the fix verdict is not ok, and on the
initial implementation the gate is not started. Unlike `untested-surface.zsh`,
this check is blocking.

- `development-claude-plugin/skills/resolve-profile/scripts/check-pins.zsh
  --repo PATH [--base REF]` runs `bats --filter-tags pin` over the bats files
  `select-tests.zsh --base` selects for the story diff that hold a test tagged
  `# bats test_tags=pin`, or over every such file when the selection is `full`.
  It prints one JSON summary, `{ok, not_ok, failed, wall_s, selection, files,
  home_isolation}`, and exits with bats' real exit status. The profile's
  **Gate** runs it next to the self-check, and its **Fix-pass rules** run it as
  each fix pass's last step.
- A **pin** is a test whose figure a change moves mechanically. In this
  repository there are four: the `SWEPT_FILES` test in
  `tests/early-exit-reader-guard.bats`, the two `MAINTAINING.md` row-figure
  tripwires in `tests/reference-pointer-sweeps.bats` (*Work-dir artifact names*
  and *resolve-issue reference pointers*) and the #1972 HOME-isolation check in
  `tests/telemetry-emit.bats`.
- `scripts/recount-pins.zsh` is the one derivation of the five figures those
  pins hold — `SWEPT_FILES` and the rows' instruction-site files, distinct
  stems, reference mentions and titled pointers. `--check` prints pinned
  against derived, `--write` rewrites the pins in place, and the two suites
  take their derived figures from it. HOME isolation is reported, never fixed:
  `--home-isolation`, which `check-pins.zsh` relays as `home_isolation`, names
  each suite that mentions a telemetry-writing script without
  `export HOME="$BATS_TEST_TMPDIR/home"`, and the writer adds the line.
  `recount-pins.zsh` never edits a suite's setup.

## Review-panel invocation contract (#560)

The autonomous review loop's orchestrator (#562) must invoke the right language
review panel **without knowing language specifics** — the same principle as the
`/development:maintenance` dispatch contract, where adding a language requires
zero orchestrator edits. The seam is
`development/skills/resolve-issue/scripts/review-dispatch.zsh`, a pure function
of the worktree with three subcommands.

**`--repo` names the REPOSITORY — one anchoring rule, all three subcommands
(#1587).** Each **anchors** it to `git rev-parse --show-toplevel` once, before
anything that DERIVES from it — the usability gates and `_verify_base` run
first and read the raw value deliberately, since they judge only whether the
path is usable and own the diagnostics that name it. Every later reader — detection, the
`.maintenance.yml` primary lookup, `worktree_root` / `original_root`, the
changed-file listings and the default `findings_path` — uses that resolved root.
So a `--repo` naming a **subdirectory** is a spelling of its repository, never a
scope filter: `plan --repo <root>/pkg` and `plan --repo <root>` emit the same
descriptor. Before this the listings were repo-wide (#1582) while detection and
the sink still tracked whatever directory `--repo` named, so a subdirectory
`--repo` picked a panel from one subtree's stack, handed it the whole repo's
diff, and put the loop's own sink at `pkg/.review/…` — a path no start-anchored
exclusion can drop without also dropping the nested story files that pattern is
contracted to keep (#909).

The fallback is keyed on the **cause**, not the status — and specifically on
git's **discovery** fatal, `not a git repository (or any …)`, read under a
pinned `LC_ALL=C` probe. Both disciplines are load-bearing, and the enum is
closed only because of them: git localises that message, and it emits a
*second*, near-identical fatal — `not a git repository: <path>`, for a `.git`
**file** whose gitdir is gone, the shape `git worktree prune` or a moved
worktree leaves behind — which means a **broken** repository and is **refused**.
Widening the match to a bare `not a git repository` would reinstate the silent
misattribution, in a repo that runs everything in worktrees.

A directory that really is **not inside a git repository** has no toplevel and
is its own anchor — that is what keeps `detect` usable on a plain directory, and
`detect` is the subcommand that reaches it in the ordinary course, having no
`_verify_base` in front of it. **Every other anchoring failure is refused with
exit 1 and git's own stderr** — or, when git produced none, a stated cause
naming the wrapper's status: a git fault (a `dubious ownership` refusal, a
missing binary) must never be read as "there is no repository here". So must a
`--repo` with **no work tree** — a bare repository, or a path inside `.git/` —
which `plan` and `scope-findings` *can* reach: `_verify_base` probes
`rev-parse --git-dir`, which succeeds there while `--show-toplevel` does not.
And so must an anchored **root that is not itself readable and traversable**,
which the raw `--repo` gates cannot catch when `--repo` names a readable
subdirectory of it.

Two shapes are indistinguishable from "no repository" *at this seam*, and the
script records both as known limits rather than claiming to refuse them: a
`.git` git cannot **validate** (mode 000 — discovery continues **upward**), and
a root across a **mount boundary**. What follows depends on **what lies above
`--repo`** and on **whether `--repo` is the root or a subdirectory** — both, not
just the first. With **an enclosing repository** discovery *succeeds* at it, so
the anchor is a **different tree at exit 0 with no diagnostic**, and
`_verify_base` cannot catch it either (`rev-parse --git-dir` finds the same
enclosing repo); that shape is live here, since linked worktrees sit under
`<main>/.claude/worktrees/`, inside the main checkout's tree. With **no
enclosing repository** discovery ends in the discovery fatal and the fallback
anchors at `--repo` itself — the right answer when `--repo` **is** the root, but
with a **subdirectory** `--repo` it anchors at that subdirectory, and while
`plan` and `scope-findings` refuse upstream at `_verify_base`, `detect` answers
from that subtree at exit 0. The **mount-boundary** shape lands in that same arm
and is **not** exempt. None of it is guarded and none can be at this seam: git
answered, and the answer is indistinguishable from a correct one.

**`detect --repo PATH`** emits the repo type and nothing else —
`{"repo_type": "claude-plugin"}`. No `--base`, no diff, no `changed_files`: the
resolve-issue conductor calls it at §1b to pick a profile, where the branch is
still empty and a diff would be wasted work (#1504). It shares `plan`'s detector
(`_repo_type`) and `plan`'s exit codes exactly — `0` success, `2` usage, `1`
internal, `3` the typed unsupported/ambiguous object on stdout — so the two
subcommands can never disagree about a repo, and `--base` is refused rather than
accepted-and-ignored.

**`plan --repo PATH [--base REF] [--round N] [--findings-path PATH] [--final]
[--prior-tree TREE_ID] [--fix-verification PATH] [--self-check PATH]
[--fallback]`** emits the
dispatch descriptor. `--findings-path` overrides where the panel is told to write
its aggregate, defaulting to `<worktree_root>/.review/findings-round-<N>.json` —
**absolute, and the same for every spelling of `--repo`**, because `--repo` is
anchored (#1587, above). The diff-scoping exclusion covers the **default**
location only, so an override elsewhere in the repo is not held out of review
scope; the default itself is always excluded, since anchoring puts it at the repo
root where the start-anchored `.review/` pattern matches. That default is a real
one rather than a placeholder — `resolve-story-loop.zsh` passes no
`--findings-path` and consumes it directly. `--round` must be a
non-negative integer and is normalised (`007` → `7`), so a zero-padded value
cannot mint a second artifact path for the same round:

```json
{
  "repo_type": "python",
  "review_skill": "development-python:review",
  "topic_review_skills": [],
  "round": 1,
  "base": "origin/main",
  "findings_path": "/Users/dev/repos/shop/.claude/worktrees/brisk-otter/.review/findings-round-1.json",
  "changed_files": ["src/app/checkout.py", "src/app/cart.py"],
  "worktree_root": "/Users/dev/repos/shop/.claude/worktrees/brisk-otter",
  "original_root": "/Users/dev/repos/shop",
  "scope_abs": [
    "/Users/dev/repos/shop/.claude/worktrees/brisk-otter/src/app/checkout.py",
    "/Users/dev/repos/shop/.claude/worktrees/brisk-otter/src/app/cart.py"
  ],
  "scope_mode": "full",
  "scope_empty": false,
  "prior_tree": null,
  "delta_files": null,
  "delta_hunks": null,
  "skippable_dimensions": [],
  "dimension_reasons": {},
  "fix_verification_path": null,
  "self_check_path": null
}
```

- **Rounds after the first are an ITERATION, not a repeat (#1434).**
  `scope_mode` is `"full"` when `round <= 1 || --final`, else `"delta"` — `<= 1`
  because `--round` is contracted as any non-negative integer and there is no
  round 0 to iterate on, so scoping it as a delta would emit a `null` review
  scope where the shape above promises an array. And
  `changed_files` keeps its meaning as *the review scope*: the full diff against
  `--base` on a full round, exactly `delta_files` on a delta one. `delta_files`
  is everything differing between `--prior-tree` (the working-tree identity the
  **previous** round's reviewers saw — `git-tree-id.zsh`, the same identity
  `--gate-attest` uses) and the current tree, so an intermediate round reviews
  precisely what the last fix pass changed. Both sides are `git add -A` trees, so
  tracked edits, deletions and untracked additions compare by one uniform rule,
  and the delta goes through the **same** normalisation and the same `.review/` +
  `.claude/telemetry/` exclusions (#909) as the full scope — one file-listing
  path, never a second. `delta_files` is computed whenever `--prior-tree` is
  given, **including on a full round**, under one uniform rule rather than a
  mode test. (Until #3169 the loop invalidated its waived-suggestion carry
  against it; that carry is gone, and the field stays part of the descriptor.)
  On a closing sweep or a re-planned verification-only round the delta is empty
  by construction — no fix pass ran between them.
  `delta_hunks` (#2011) is that same delta at line granularity, `null` exactly
  when `delta_files` is: an array of `{file, kind, start, end}` new-side line
  ranges (1-based, inclusive) from a zero-context diff of the same two trees,
  with `kind` `"added"` for a pure addition and `"changed"` for any hunk that
  rewrote or removed prior-tree lines. A pure deletion has no new-side line and
  yields no entry. Only files listed in `delta_files` appear, so the hunk list
  inherits its normalisation and exclusions instead of restating them. It feeds
  the test reviewer's delta-round rule (*Terminating severity bars*).
  `skippable_dimensions` (#2009) is always present: the dimensions this round's
  panel may leave out. Only a `claude-plugin` repo on a `"delta"` round decides
  it, and since #3311 it offers every panel dimension — `prose_logic`,
  `contract`, `script_quality`, `tests` and `manifest_bump` — unless the
  dimension owns an entry in the `--fix-verification` carry, or the delta
  touches a file in its class: `*.sh` / `*.zsh` / `*.bash` or a shell-shebang
  file for `script_quality`, `*.bats` for `tests`, `*.md` for `prose_logic`,
  `plugin.json` / `marketplace.json` for `manifest_bump`, and for `contract`
  whatever `select-contract-dimension.zsh` answers `run` for (its two inputs
  `plan` builds from `--prior-tree`: a `-U0` patch, with agents and SKILL.md
  files at whole-file context so their frontmatter fences are visible). A
  deleted file is classed by its prior path, a rename by both. Every full round
  and every other repo type is `[]`, and any failure to decide leaves the
  dimension out of it, so it runs. The claude-plugin panel's schedule above is
  its one reader.
  `dimension_reasons` (#3311) is always present, directly after it: an object
  naming why each dimension runs or is skipped. On a claude-plugin delta round
  each of the five is `carried`, `touched`, `undecided` (a failure to decide:
  an unreadable or malformed carry, a delta that could not be listed, a first
  line that could not be read, a selector that did not answer) or `none`
  (skippable), the first that holds; on a claude-plugin full round each is
  `full`; for every other repo type it is `{}`.
  `scope_empty` is `changed_files == []`, always present,
  and it exists for **callers**: the driving session plans its own panel and
  needs to know a delta came back empty *before* it spawns reviewers. The **loop
  deliberately does not read it** — it judges emptiness on the scope file it has
  already written, after the `.review/` + work-dir filtering, which is a strict
  superset: a repo-internal `--work-dir` puts the loop's own state inside every
  delta, so the descriptor reports a non-empty scope while the panel would be
  handed nothing. Round 1's "a scope that is only
  artifacts yields an empty `changed_files`, not an error" behaviour is
  untouched either way. `--fix-verification` is **echoed through** as
  `fix_verification_path`, so one descriptor value carries everything a round's
  panel needs; the script reads the file only on a claude-plugin delta round,
  for the dimensions that own a carried entry, and a carry it cannot read there
  leaves every dimension `undecided`. `plan` takes no
  waived-suggestion flag and emits no path for that list (#3168): no panel
  reads it, so the flag is refused as unknown (exit 2).
  `--self-check` (#2014) is echoed through the same way as `self_check_path`,
  the descriptor's **last** key (under `--fallback`, `fallback_for` and
  `review_mode` follow it), `null` when absent and never read: the path of
  the claude-plugin writer's pre-review self-check file (*Pre-review self-check*,
  below). The panel brief passes it on round 1 only, and only when that file
  exists, so from round 2 on, and on every repo type whose profile writes no
  such file, it is `null`.
  `--max-rounds` is deliberately **not** a flag here: finality is the loop's
  rule (the ceiling moves with every human grant), and a second copy of it would
  be a second place to change.
- **Neither failure degrades to the full diff.** `--round > 1` with neither
  `--final` nor `--prior-tree` is a **usage error (exit 2)** naming
  `--prior-tree`; a `--prior-tree` that does not resolve
  (`rev-parse --verify --quiet <id>^{tree}`) is **exit 1** from
  `_verify_prior_tree`, called next to `_verify_base` **before anything is
  scoped**, with a named stderr line and no descriptor on stdout. A silent
  full-diff fallback would make every intermediate round an independent repeat
  again while still *reporting* `scope_mode: "delta"` — invisible by
  construction; a silently empty scope is the #910 hazard, a round the loop
  happily converges on that no panel ever saw.

- **Reviewers resolve paths against the WORKTREE, never the original checkout
  (#1582).** `worktree_root` is the toplevel of the tree under review, from
  `git rev-parse --show-toplevel` — deliberately **not** `--repo`, which may name
  a subdirectory while `changed_files` is always repo-root-relative, so prefixing
  with it would emit paths naming no file. `original_root` is the main checkout's
  toplevel (the **first** entry of `git worktree list --porcelain`) when it
  differs from `worktree_root`, and **`null`** otherwise. `null` asserts only
  that there is **no second checkout to warn a reviewer about** — either `--repo`
  is itself the main checkout, or the main worktree is **bare**, a git directory
  rather than a tree anyone can read; it never means "this is the main
  checkout". `null` rather than absent keeps one convention with `prior_tree` /
  `fix_verification_path`, so a consumer reads the key
  unconditionally. `scope_abs` is `changed_files` with
  `worktree_root` joined onto each entry: same order, same length, `[]` exactly
  when `changed_files` is `[]`. It **accompanies** `changed_files` and never
  replaces it — a finding's `.file` stays **repo-relative**, because that is the
  spelling `scope-findings` filters on (an absolute one is silently discarded).
  **The rail is loop-side today**: the resolve-issue driving session builds each
  reviewer's prompt directly (`reference/review-loop/scope-block.md`, the scope block)
  and is what hands reviewers a scope block carrying **both** spellings plus the
  verbatim opener — **two** sentences, one naming which tree to read and one
  requiring the finding's `file` to be reported under the repo-relative name.
  A `[DELETED by this story]` entry is the one exception to the
  **both-spellings** rule (#1588): the absolute spelling names a path nobody can
  open, so it carries the repo-relative name and a diff excerpt instead. The
  opener's two sentences still apply to it unchanged. The protocol states that
  rule and its carried-section counterpart; this summary does not restate them.
  The `development-<type>:review` panels' own launch templates do **not**
  carry it — #1582 scoped them out deliberately, one normative site rather than
  one per panel — so a panel invoked **directly** as `/development-<type>:review`,
  outside the loop, gets the repo-relative scope and no opener. (The loop
  dispatches the reviewers *of* the skill `review_skill` names, so using a panel
  skill is the blessed path; what is off the rail is invoking one standalone.)
  Why this
  is a *dispatch* rail and not an output check: a finding carries only the path a
  reviewer **reported**, never the one it **read**, so a reviewer reading a
  repo-root file from the wrong tree reports an in-diff repo-relative path that no
  downstream filter can distinguish from a correct one — which is precisely the
  CRITICAL false positive of the #1558 session.
- **Repo-type detection reuses the maintenance logic** — it runs
  `bootstrap/scripts/detect-stack.sh` and reads its `.languages`. Supported
  review types are `swift` | `python` | `java` | `go` | `javascript` |
  `claude-plugin` | `composition` | `kubernetes` | `shell` — the last four are no-language FALLBACKS, not
  `.languages` values — each mapping to that type's
  `:review` skill. When several apply, `.maintenance.yml`'s `primary`
  disambiguates.
- **The four fallbacks are ordered, and a language beats all of them — but
  their triggers differ.** They are keyed on `detect-stack.sh`'s
  `is_claude_plugin` / `is_composition` / `is_kubernetes` / `is_shell` markers
  (#1153, #3030, #3631). `claude-plugin` and `composition` are reached when
  `.languages` contains no **supported** review language; `kubernetes`
  additionally requires **no detected language at all**, and so does `shell`. The asymmetry is deliberate: a
  `.claude-plugin/plugin.json` is definitional for what the repo *is*, so a
  plugin repo carrying one unsupported-language file is still a plugin repo —
  and so is a root `.claude-workspace.yaml` for a constellation repo —
  whereas a `Chart.yaml` is routinely incidental to an application repo, and
  handing a Rust service's diff to the manifest panel would converge
  finding-free and record a review that never happened. Such a repo keeps the
  typed `unsupported_repo_type` escalation, which names the languages so a human
  can route it, but only when `detect-stack.sh` reports its language, and it
  reports only the five supported ones: a Rust service shipping a Helm chart
  reports none and is typed `kubernetes`, the same known limit stated for
  `shell` below (#3721).
  Since #1071 `javascript` is a supported language, so a `package.json` or
  `tsconfig.json` anywhere in a repo now counts: a plugin repo that also ships a
  Node hook or MCP server is reviewed by the JavaScript panel (language wins) —
  which reports a story touching only plugin prose **not applicable**, never
  clean — and a Python, Java, Go or Swift repo that also carries a JS/TS manifest is
  ambiguous until `.maintenance.yml` sets `primary`.
  `claude-plugin` is tried first, because both markers fire on a plugin repo
  that *also* carries Kubernetes content, and such a repo's content is plugin
  prose — it must be reviewed by the plugin panel. This repo becomes exactly
  that case once #1155 lands its Kubernetes fixtures. `composition` is tried
  second, before `kubernetes`, because a constellation repo routinely ships its
  own deploy charts, so both markers fire and the manifest is what the repo is;
  and after `claude-plugin`, because a plugin repo that also holds a workspace
  manifest is still made of plugin prose. `shell` is tried **last**, after
  `kubernetes` (#3631): shell scripts ride along in nearly every repo — a
  plugin's helpers, a constellation's promotion scripts, a GitOps repo's render
  hooks — so `is_shell` fires beside each earlier marker, and the earlier type is
  what such a repo is made of. Known limit of its zero-language condition:
  `detect-stack.sh` reports only the five supported languages, so the condition
  cannot see any other one, and a repo in another language (Rust, Ruby, C#, an
  OpenTofu-only repo) that carries one shell script is typed `shell`. Its gate
  then runs only the shell profile's checks and its panel reads only shell, bats
  and container files, so the rest of such a repo's diff is neither tested nor
  reviewed.
  A detect-stack output without `is_shell` still yields `unsupported_repo_type`.
  No fallback ever joins the ambiguity tiebreak.
- **Topic panels compose beside the language panel (#1072).** Maintenance
  dispatch composes — a repo can be `java` *and* `spring` — and review dispatch
  now has the same seam. `topic_review_skills` is **always present**, directly
  after `review_skill`: an array of `development-<topic>:review` strings, `[]`
  when no topic applies. `review_skill` keeps its value and meaning in every
  case. Topic *T* is listed **exactly when** *T* is a row of the script's
  **review-topic table** (`_RD_REVIEW_TOPICS`), `detect-stack.sh` reports
  `.is_<T>` true (a `-` in *T* read as `_`; a checked jq read, an absent key
  defaulting to false, and only a JSON boolean `true` counting), and *T* is not
  the `repo_type`. A row's marker that is **present but `null`** is the
  detector's *could not evaluate* — `is_react`'s third state (#959) — and `plan`
  refuses it (exit 1) rather than read it as false, which would review a React
  repo with its panel silently missing. Entries follow table order with no duplicates. The markers
  are read from `detect-stack.sh`'s output, never re-derived in the dispatch —
  but only some topics have a flag there today (`is_opentofu`,
  `is_react`, beside the four fallbacks' own). A topic whose
  marker exists only as a maintenance SKILL.md *Topics* recipe, as `docs` does
  today, has no `is_<topic>` flag yet: its row would never fire, since the
  missing key reads as false. A row lands **only in the PR that ships its
  panel**: a row naming a panel that does not exist would make every such repo's
  round start a panel nobody can dispatch. The table's one row is **`react`**
  (#959): a `javascript` repo whose `is_react` fires is reviewed by
  `development-javascript:review` **and** `development-react:review`, and a
  JavaScript repo without React by the language panel alone. `opentofu`, whose panel and `is_opentofu` flag both exist, is
  deliberately not a row either: composing it (and `kubernetes`) as a topic is
  #1943's decision, sequenced after #1806. The fallback repo_types are **not**
  rows, so they stay fallbacks — a Go repo carrying a Helm chart or `*.tf` is
  reviewed exactly as before, and a
  `kubernetes`-, `composition`-, `shell`- or `claude-plugin`-typed repo never lists its
  own type; `docs` has no review skill and is never a row. A topic marker
  **never** rescues an `unsupported_repo_type` nor settles an
  `ambiguous_repo_type`: both exit 3 before any topic is read, and `detect`
  still emits only `repo_type`. Every listed panel runs **in the same round
  against the same descriptor**, and the conductor joins their findings into the
  one `findings_path` — `reference/review-loop/topic-panels.md`, *Topic panels*, states the
  per-panel outcome and carry rules. Nothing about convergence
  changes: the severity map, the blocking rule, the dedup key and the round cap
  are `consolidate-findings.zsh`'s and the loop's, and a round counts once however
  many panels contribute. In hook mode the loop exports the array to
  `--review-cmd` as `REVIEW_TOPIC_SKILLS` and reports it in its status JSON.

  **Registering a review topic** is three changes in one PR: a row in
  `review-dispatch.zsh`'s `_RD_REVIEW_TOPICS` table (naming a topic whose
  `development-<topic>:review` skill ships in the same PR or already exists),
  an `is_<topic>` flag in `detect-stack.sh` — **added in that PR when the topic
  has none yet**, with its `*-topic-marker.bats` suite extended to hold the flag
  identical to the maintenance recipe — and a `tests/review-dispatch.bats` case
  that plans a repo firing the marker and asserts the entry. The bats case runs
  against a `DETECT_STACK_BIN` stub, so it cannot notice a flag the real
  `detect-stack.sh` never emits; the marker suite is what does. **Every
  dimension a topic panel emits is prefixed with the topic's own name**
  (`react_idioms` — never `bugs` or a bare `idioms`), which keeps it
  disjoint from every other panel's, language **or topic**, since several topic
  panels can join one round: a finding's dimension is what the carry accounting
  and `consolidate-findings.zsh`'s file + line + dimension dedup key on, so a
  shared name would merge two panels' distinct findings and leave a carried
  entry with no single owning panel. Bats drives the seam without a real
  row through the `REVIEW_TOPIC_TABLE` override, declared in the script's Seams
  header beside `DETECT_STACK_BIN` / `GIT_BIN`.
- **The review scope is the story's diff, never the whole repo.** `changed_files`
  is everything that differs from `base` (committed + staged + unstaged) plus new
  untracked files — **repo-root-relative and repo-wide regardless of where
  `--repo` points**. Since #1587 that property comes from the **anchoring**:
  both listings are issued at the toplevel, so there is no subdirectory for
  them to be relative to or scoped by. The #1582 flags (`--no-relative` and a
  `:/` pathspec on the diff half, `--full-name ':/'` on the untracked half) are
  retained as defence-in-depth and no longer discriminate. Before both, a
  subdirectory `--repo`
  produced subdirectory-relative paths for the untracked half *and* silently
  dropped everything outside that subtree, so the surviving paths matched no
  repo-relative `.file` a reviewer reports. Pre-existing findings in untouched code belong to
  `/development:maintenance`, not the loop — without diff-scoping, round 2
  re-litigates legacy code and the loop never converges.
- **The panel writes its aggregate findings JSON** (the *Review finding schema*
  above) to `findings_path`, a well-known per-round path anchored at the
  worktree root (#1587) — so it is the same path whatever directory `--repo`
  named, and the exclusion above always covers it.

**`scope-findings --repo PATH [--base REF] --findings FILE`** reads the panel's
aggregate and prints only the findings whose `file` is inside the story's diff —
the enforcement point for "findings outside the diff do not appear", downstream
of whatever the panel reported. Once `--repo` anchors and `--base` resolves, a
missing/empty file yields `[]` — an unusable or un-anchorable `--repo` is exit 1
even with no findings file, since that shortcut sits below those checks. It filters
against the **full story diff on every round, delta rounds included**, and is
never handed `--prior-tree`: a fix-verification finding about a file changed
earlier in the story but not since the previous round is exactly the kind the
delta round exists to surface, and filtering it by the delta would silently drop
it.

**`split-carry --fix-verification PATH`** (#2010) splits a carry by owner: it
writes each dimension's carried entries to `<PATH-sans-.json>-<dimension>.json`
and prints the `{dimension: path}` map (`{}` for an empty carry), leaving PATH
byte-unchanged — it stays the loop's carry. It reads no repository. An entry
with no dimension, or one whose dimension is not spelled
`[A-Za-z0-9_][A-Za-z0-9_.-]*`, is exit 1 rather than dropped, since an ownerless
entry is the one thing the split must never let through; a missing flag or a
PATH not ending in `.json` is exit 2. The panel hands each reviewer only the
path its own dimension maps to (*Review finding schema* above).

**The fallback review panel (#2909).** `development-claude-plugin:review` has a
fallback mode (#2908): with `review_mode: "fallback"` in its descriptor, or
`$REVIEW_MODE=fallback` in hook mode, it reviews the shell, bats and Markdown
files of any repo. `plan --fallback` plans it: the round's normal descriptor
with `review_skill` `"development-claude-plugin:review"`, `review_mode`
`"fallback"`, `fallback_for` naming the repo-type `review_skill` it stands in
for, and `topic_review_skills` kept as the repo-type plan's (#3427): the
fallback replaces only the language panel, and a topic panel that reviewed
keeps its findings; without `--fallback` the descriptor is unchanged, with
neither added key. The loop engages it when the repo-type
panel reports NOT APPLICABLE on a full round over a non-empty story diff — in
step mode the panel brief, in hook mode `resolve-story-loop.zsh` on a
`--review-cmd` that wrote no findings file — records the engagement in
`<work-dir>/.fallback-engaged` once the fallback has reviewed something, and
plans every later round of the run with `--fallback`, `--resume` included; a
fresh run's round 1 never inherits the marker — hook mode's loop and step
mode's panel brief clear it there. A fallback is never followed by another
fallback, so a repo whose own panel is `development-claude-plugin:review`
never engages it, and neither does a carried round, whose entries the
fallback's dimensions cannot own. Hook mode exports `$REVIEW_MODE` beside `$REVIEW_SCOPE_MODE`:
`fallback` once engaged, with `REVIEW_SKILL=development-claude-plugin:review`
and the repo-type plan's `REVIEW_TOPIC_SKILLS`, and the empty string before, so a caller's
environment never engages it. **Fallback unavailable** — `development-claude-plugin`
not installed, so the fallback `review_skill` cannot be resolved — is treated
exactly like the fallback reporting NOT APPLICABLE: the `not_applicable` /
`not-applicable` verdict and its human-owned arm, never the `render-failed`
FAILED arm. Which reviewer runs is an `implementation` decision, recorded in
the PR's *Decisions taken* only by a run whose review loop ran, never by a
`--no-review` run (`reference/ask-branches.md`, RS-06a).

**An unsupported or ambiguous repo type is a typed escalation, not a crash.**
`plan` prints a JSON error object (`{"error":"unsupported_repo_type", …}` or
`{"error":"ambiguous_repo_type", …}`) and exits `3`; the orchestrator surfaces
that as a `needs-human-decision` escalation (#564) rather than proceeding. Exit
`2` is a usage error; `1` is an internal failure — detect-stack/git/jq, an
unreadable `.maintenance.yml` primary key (#1588), a
`--repo` that is present but unusable (absent, not a directory, not
readable/traversable), or a `--repo` that cannot be **anchored** (#1587) — a git
fault, a path with no work tree (a bare repository, or inside `.git/`), or a
repository root that is itself unreadable. The split is deliberate: a *missing* `--repo` is a
malformed invocation (`2`), a *present but unusable* one is a well-formed
invocation whose environment failed (`1`). Tests
seam detection via `DETECT_STACK_BIN` and git via `GIT_BIN`.

## Review-findings consolidator (#561)

Five reviewers giving unmediated feedback to the implementor produces conflicting
advice and thrash. One consolidation step turns a round's parallel reviewer
output (the diff-scoped aggregate above) into a single prioritised **changelist**
the review-loop orchestrator (#562) acts on.

The consolidation is split the same way as the review panel itself — a
deterministic engine plus a judgment layer — because the counting must be
reliable but the merging needs semantics:

- **`consolidate-findings.zsh`** is the deterministic engine (jq), fully
  bats-tested. It applies the **severity map** `CRITICAL→Critical`,
  `WARNING→High`, `SUGGESTION→Low`; **blocking = Critical + High** (Low is logged
  in `suggestions` and never triggers a round — so a scope-bounded defect a
  reviewer reported in the `follow-up:` lane per *Scope-bounded severity* above
  rides into the dossier without ever forcing a round); a **Low filter**:
  `consolidate-findings.zsh` discards a reviewer-emitted Low with neither
  `decides:` nor `follow-up:`, keeps one that carries either line (never as a
  blocker), and never discards a risk-demoted item (`demoted: true`), which the
  consolidator writes itself — child 12 of #3122 (#3169) implements it; **dedup**
  by `file`+`line`+
  `dimension` (most-detailed description kept, reviewers unioned, `agreement`
  counted, highest severity carried); a **conflict** item for co-located
  `performance`-vs-`code_quality` recommendations; and **non-convergence** —
  candidates for "this blocked the previous round too" (`--prev`) are
  **gathered** by fingerprint (`file`+`dimension` with line proximity, ±10
  lines; a missing line is a wildcard, #606), but the **verdict** on a
  gathered candidate is **title-identity** (#983): an **exact** normalized-title
  match => a **verified survivor** (`non_converging: true`, escalates); a
  non-exact match that shares any significant title token — or has an untitled
  side — => **ambiguous** (`non_converging: true`, still escalates:
  fail-toward-the-human, a reword must not defeat the match, #606); a non-exact
  match with **fully disjoint** significant tokens => a **false trip**
  (`false_trip: true`, `non_converging: false`) — a genuinely different finding
  that merely landed in the window after a fix shifted lines, so the loop
  **auto-continues** instead of escalating (the #976 21-minute false escalation).
  Every gathered blocker carries `matched_prior: {line, title}` — the
  **nearest** title-identical prior when one exists, else the **nearest**
  matching prior by line distance (#913). Attribution among the escalating
  (verified/ambiguous) set is **one-to-one** (#969): each such blocker, in
  changelist order, narrows its candidates to its verdict evidence
  (title-identical for verified; token-sharing/untitled for ambiguous), then
  claims the nearest still-*unclaimed* of those — falling back to the nearest
  claimed one only when every candidate is taken — which keeps the
  distinct-priors fixed-since counts honest. A false trip is a **new** blocker,
  not a carried one, so it claims nothing. `possible_false_trip: bool` (#969) is
  "no exact title match" on **every** matched blocker (true on both the ambiguous
  and false-trip branches), so a surface wanting only the escalating set reads it
  **together with** `non_converging`. The verdict and both flags are computed
  **here, once**, and read by every surface (progress block, escalation
  summary/comment, telemetry) so the heuristic can never drift between them. A
  surviving conflict and a non-converging (verified/ambiguous) blocker are both
  `escalation_reasons`; the count of auto-continued false trips rides in
  `summary.false_trips` + a top-level `false_trips[]`, never an escalation reason.
- **No promotion overlay (#3135).** The consolidator accepts no `--promote`:
  the #994 overlay, which raised a human-selected waived suggestion to
  `WARNING` and stamped it `promoted: true` (#995), is retired with the loop's
  own `--promote` (#3134), so `--promote` is refused like any other unknown
  option (exit 2, `unknown flag: --promote`) and no item carries `promoted`. A
  `Low` finding never blocks. The readers of the stamp went first:
  `build-dossier.zsh` no longer reads the stamp: the dossier dropped the
  promotion phase (#3131). The telemetry payload dropped its count (#3132), and
  `progress.md` and the escalation dropped their promotion labels (#3134).
- **Typed input.** A missing, flag-shaped or empty value exits **2** (the
  `_need_val` contract the loop shares, applied to the consolidator's
  `--findings`/`--round`/`--prev` and every other value flag, with `--round`
  additionally validated as an integer because it is interpolated as raw JSON).
  A bad file input is refused at exit **1** with a stderr diagnostic that names
  that input rather than the findings file, and with **no changelist on
  stdout**, so a bad `--fix-touched` or `--prev` never surfaces as "invalid
  findings JSON" and sends the caller to the wrong input.
- **`review-consolidator`** (agent, opus) runs the engine, then adds the
  judgment the exact-key heuristics can't: merging findings that describe the
  same defect in different words / across dimensions, and confirming or demoting
  conflicts by reading the cited code. It never re-grades a reviewer's severity
  and never invents or drops a finding.

- **The Low filter's mechanics** (#3169). The rule is the *Low filter* above;
  this is how the engine applies it. A Low is in a lane when **any** member of
  its dedup group has a description line that begins with `decides:` or
  `follow-up:` (leading blanks allowed, never mid-line) — every member is read,
  because dedup keeps only the longest description — or when the item carries a
  `decided` record or a red anywhere in its group. The filter runs **after** the
  #1921 risk demotion, so a `demoted: true` item is exempt, and **before** the
  conflict / non-convergence classification, so a discarded Low cannot go on to
  seed a conflict pair or a carried-blocker match. No summary key counts the
  discards, and `summary.low` counts the kept Lows only. The consolidator takes
  no waived-suggestion flag any more: the round-to-round carry of waived Lows
  (#1434) went with it, and the flag is refused as unknown (exit 2).

Changelist shape: `{ round, summary{critical,high,low,blocking,conflicts,
false_trips}, blocking[], suggestions[], conflicts[],
non_converging, false_trips[], escalation_reasons[] }`, where each `blocking[]` item additionally
carries `false_trip: bool` (#983) and `class` when `--fix-touched` was given
(#1435). With `corner_case_risk_threshold` on, or in an
extension round (#2577), and `--risk` given, an assessed item also carries
`risk_assessment` (with `bar: "extension"` in an extension round), a demoted one
`demoted: true`, and the summary `risk_demoted` — see *Runtime setting:
`corner_case_risk_threshold`* (#1921). A fourth stamp, **`decided: "red"|"green"` (#1584)**,
rides on **every** item — `blocking[]` and `suggestions[]` alike — when the
round decided the claim the merged item is titled from. A `green` record does
**not** imply the item is a suggestion: the group severity max and a
reviewer-written `WARNING`/`CRITICAL` whose `decides:` claim came back green
(the decided pass changes no severity on that malformed shape) each carry a
green-decided finding into `blocking[]`. It records which
way the conductor's *decided pass* went, and it is a
**record, not a mechanism** (nothing reads it to raise a severity, so a `red`
whose severity was not rewritten stays a suggestion; the one reader that acts
on it is the #1921 risk demotion, which never lowers a `red` item). Any
other value, or no field, adds no key, which keeps a run on findings that never
carry it byte-identical to before it existed. On dedup the **group** decides,
but only among members sharing the representative normalized title — the dedup
key omits the title, so a bare harvest would stamp one claim's verdict onto a
different claim at the same location — and among those `red` beats `green` beats
absent. An **empty** normalized title is not a match key (every untitled finding
normalizes to `""`), so an untitled representative contributes only its own
record. The Low filter's tool-verdict test is deliberately **not** same-claim:
it consults the unrestricted group verdict, so a red-decided member that is
neither the representative nor same-titled still keeps the merged item.
`green` means **not red**: the command ran clean, *or* could not be run at all;
which of the two lives in the conductor's `<work-dir>/decided-<R>.log`, never in
the changelist. The `blocking` array (Critical first, then
High) is what the loop must clear; `suggestions` ride into the dossier (#563) and
never loop; `false_trips[]`
are the auto-continued clear false trips (a subset of `blocking`,
`non_converging: false`). With `--settled-parks` (#3560), the run's parks a
human settled, a finding below Critical with a settled park's exact identity
(file, dimension, normalised title) is listed in a `parked[]` array, carrying
the park's `issue` and `settled_by`, and counted in `summary.parked`, never in
`blocking[]`; a Critical match stays in `blocking[]`, stamped `parked_issue`
and `settled_by`. Without the flag neither key appears. With
`--closing-sweep-lines` (#3616), the closing sweep's changed lines at guidance
rung 2, a `WARNING` finding on a line outside them moves to `suggestions[]`
as a `SUGGESTION` stamped `closing_sweep_follow_up: {full_review_round}`, its
description gaining a `follow-up:` line, and is counted in
`summary.sweep_follow_ups`; a Critical, a tool red and a finding with no
numeric line stay in `blocking[]`. Without the flag neither key appears.
With `--sealed-manifest` (#3835), an `acceptance-seal/v1` manifest the loop
passes whenever the checkout has `tests/acceptance/SEALED.json` and the loop's
`--base` has it too, which is an adopted repo, a finding at
any severity on a file the manifest lists leaves `blocking[]` and
`suggestions[]` for a top-level `sealed_findings[]`, after the Low filter and
before the conflict pass, so it never blocks, conflicts or carries; no summary
key counts it. A finding on a file under `tests/acceptance/` that the manifest
does not list is consolidated as any other, and a manifest of another shape is
exit 2. Without the flag the key does not appear. Only quality edits a sealed
test: the run disputes each such finding, as resolve-issue's
`reference/blind-tests.md` § *Disputes (#3835)* says.

## Review-loop state machine (#562)

`resolve-story-loop.zsh` ties the gate (#559), the diff-scoped panel (#560), and
the consolidator (#561) into an autonomous implement→review→fix loop. **No PR
is opened until it exits `CONVERGED` (0); the only earlier pushes are wip
checkpoint commits to the feature branch, with no PR** (#2920). A wip commit
carries no `[skip ci]`, so a repo whose CI runs on every push runs it on those
too. **`CONVERGED` is the only review-loop ending that opens a PR**; no
escalation has ever opened one. The residue terminal #1435 added beside
it (exit 14) is retired by #2580 — see *The residue terminal — retired* below.
It sits in
`/development:resolve-issue` between validate
(step 3) and open-pr, so CI minutes are only spent on code a panel has already
converged on. Constants live at the top: `MAX_REVIEW_ROUNDS=5`,
`BLOCKING_SEVERITIES=(CRITICAL WARNING)` (= Critical + High). The round cap is an
**upper** bound — the loop exits the moment blocking findings reach 0 — so the
5-round default (#993, raised from 3 on telemetry evidence) costs a story that
converges in one round nothing, and only gives the hard tail a longer leash
before escalating. `--max-rounds N` still overrides it.

**Where the procedure lives (#1503).** `resolve-issue`'s `SKILL.md` is a
**conductor**: for the review loop it carries the exit-code table, the one-line
branch per exit and a pointer — not the procedure, and not the loop's own
command block, which moved with it into `reference/review-loop/step-2-invocation.md`. (Step 0's
classification and the Epic flow still carry their
own procedure inline; carving those out is separate work.) The
procedure behind each branch lives in
`development/skills/resolve-issue/reference/{review-loop,residue,escalation,interactive}.md`
and is read only when that branch is reached — the same file layout
`development/skills/maintenance/reference/*.md` uses, but with the opposite
load-bearing-ness: there the reference holds rationale and the happy path never
depends on reading one, whereas here the reference holds the PROCEDURE, so the
pointer is load-bearing and a missed read does break the step. A pointer takes
one fixed form — ``see `reference/<file>.md` § <heading>``, with the heading
running to the **end of the line** so the sweep in
`tests/resolve-issue-conductor-budget.bats` can extract it — and a pointer never
paraphrases what it points at. That file is also where the conductor's line
ceiling and the no-restated-heading rule are enforced;
`scripts/verify-reference-move.zsh` proves the moved text is byte-identical to
the pre-move `SKILL.md` — **for the chunks the manifest declares, which are not
the whole of `reference/`**. The #1582 re-cut split `round-protocol` into a head
and a tail to open a gap for the reviewer-path rule, and the text in that gap is
verified by nothing: the gate proves only that no *original* line migrated into
it, by asserting the two anchors stay adjacent in the pinned commit. Since #3168
retired the tail, the gap runs on through the whole of round step 1, and its
two edges are held instead: the head's last anchor adjacent to step 1's first
line, and step 2's first anchor adjacent to step 1's last. The
carve-out is owed by the **shape of the claim**, not by which file the claim is
about: it belongs wherever a statement would otherwise read as covering a
gap-containing file **as a whole** — the `reference/review-loop.md` index's
preamble ("Everything outside those blocks is outside that proof") and the script's own header ("what it does not
prove") both make such a claim and both carry it, and the header records an
earlier unqualified wording as its own past mistake. A claim scoped to **each
declared chunk** does not need it, being true and untouched by the gap — which
is why the other `reference/*.md` preambles and `tests/resolve-issue-corpus.bash`
do not carry it, even though the corpus's own sweep covers `review-loop/`.
Keying on the file would say the opposite for that last one. Stated as a
condition rather than a site roster, and without a chunk count: #1582 already
moved that number from seven to eight, and nothing compares the prose to the
manifest.

**The reference layout — shards, an index, a size limit, read once (#2055).**
A reference file the conductor would otherwise re-read whole on later rounds is
split into a **directory per former file**, `reference/<name>/`, with one shard
per exit, arm or step the conductor reaches, and a short **index left at the old
path** that names the shards in read order. Every shard is at most **20,000
bytes** and the index at most 3,000. `review-loop.md` is the first so split:
`reference/review-loop/` holds `core.md` (`## The round protocol`), the step and
exit shards, the passes, `carry.md`, `subagents.md` and `briefs/<name>.md`, one
per round subagent, which `development/agents/round-<name>.md` points at.
`residue.md` is the second (#2056): `reference/residue/` now holds only
`risk-threshold.md`, which the risk pass reads; issues #2600 and #2601 deleted
the residue branch's other shards with the retired ending. The third split
(#2057), of the suggestion-promotion reference, was retired by #3121 together
with the phase it described. `interactive.md` is the fourth and last (#2058):
`reference/interactive/` holds `remediation.md` (the §0a remediation),
`extension.md` (the extension and steps 1–4), `extension-grant.md` (steps 5–7)
and `extension-ceiling.md` (the #1226, #1576 and #1583 amendments to step 5). A
frozen span is re-cut along the same seams: one `moved:` chunk per shard. A
re-cut seam is verified by nothing, except round step 1's two edges and the
bottom of `round-protocol-step-2`, whose anchors `verify-reference-move.zsh`
still requires to stay adjacent in the pinned commit (#3168, #3517).
`tests/reference-size-guard.bats`
holds the size limit and the rule that every H2–H4 heading of a split file lands
in exactly one place. Since #2058 both guards cover **all of `reference/**`**,
searched recursively, with no exemption list, so a reference file added later is
covered without editing the guard.
`tests/reference-pointer-sweeps.bats` holds every
``reference/<path>.md`` mention to an existing file, and every `§ <title>` after
one to a heading in it. The conductor **reads each reference file once**, with
the loop's `next_ref` naming the shard an exit needs; SKILL.md states that rule.

A split re-points every mention of the file it splits, by three rules:

1. **A pointer-text needle moves with its pointer.** A bats needle whose text is
   itself a pointer at the split file changes with that pointer, and only in the
   path it names. Every other needle keeps its text.
2. **A step or section mention names the shard.** A mention of a step or a
   section of the split file — `§ <title>`, `step N`, `, section <title>`,
   `'s <rule>`, bare or path-prefixed — names the full
   `reference/<name>/<shard>.md` path of the shard holding it. A mention of the
   file as a whole stays on the index path. `tests/reference-pointer-sweeps.bats`
   holds this for every split file it lists: no step or section mention of one
   remains.
3. **The same holds inside the split file.** Outside a `moved:` block, a
   positional reference across a shard boundary (*above*, *below*, *at the end
   of this file*) names the shard instead; moved blocks stay byte-identical.

**The agentic steps run in-session — step mode is canonical (#971).** Running
the panel and applying the fix pass are model-driven, so the driving session
does both *between* invocations: it passes the round's aggregate findings via
`--findings-file` and the script processes exactly ONE round per invocation,
exiting `AWAITING_FIX` (20) when blockers remain with budget left, resuming with
`--resume`. `--review-cmd` / `--fix-cmd` remain only as the deterministic
bats seam that keeps the state machine — rounds, budget, consolidation,
exit-state — a pure, testable function; wiring a headless `claude -p` behind
them is **not** a supported pattern, because it hides every round from the user.
Every round appends a block to `<work-dir>/progress.md`
(`render-progress-block.zsh`), which per #969 carries judgment-grade counts:
the severity split (critical/warning; the suggestions total is the Suggestion
count), new vs carried, fixed-since-prior, the cumulative blocking trend, and
a per-blocker *possible false trip* line whenever the consolidator flagged a
carried match with no shared non-empty prior title (#913/#969) — so the human
can read "are we actually clearing things?" straight off the tail.

**One work-dir file the CONDUCTOR writes, not the loop (#1584):**
`<work-dir>/decided-<R>.log`. The *decided pass* appends one entry per
tool-verdict finding it settled — the finding, the exact command, its exit
status, the first lines of its output — before invoking the loop for that round.
It is the evidence behind every severity the pass promoted, and the only place
`decided: "green"` is resolved into "the command ran clean" vs "the command
could not be run at all", a distinction the changelist deliberately does not
carry. Nothing in the loop reads it; it is an audit record.
**Per ROUND, and written fresh**: the round workflow's `round-op.zsh`
truncates `decided-<R>.log` each time it writes a round-R decide handoff
(#1936, #3449), rather than letting the pass append to whatever a previous run
left there; the decide pass only appends. It is deliberately outside the loop's
fresh-start clear, because the loop does not own it.

**Rounds after the first iterate (#1434).** At the **start** of every round the
loop computes and persists the working-tree identity its reviewers will see
(`git-tree-id.zsh` → `<work-dir>/tree-<N>.txt`) and, from round 2 on, hands the
previous round's identity to `plan --prior-tree`. This is deliberately
independent of `--gate-attest`, which is optional, session-supplied and produced
only by `run-gate.zsh` on plugin repos — leaning on it would make "no prior
tree" the normal case off plugin repos. A missing or blank `tree-<N-1>.txt` on a
round ≥ 2, or a failure to compute or persist this round's identity, is a named
stderr line and **exit 1**, never a silent fall back to the full diff. Four
carries ride along, all per-**run** work-dir state (truncated on a fresh start
beside `.findings-digest-*` and `.findings-empty-*`, adopted on
`--resume`, and deliberately
**not** under the repo-internal `.review/`, where writing every round would move
the tree identity and defeat the #981 attestation this depends on):
`verify-<N>.json` (the previous round's `.blocking`, passed as
`--fix-verification` and exported as `REVIEW_FIX_VERIFICATION` — beside its
`split-carry` map, exported as `REVIEW_FIX_VERIFICATION_BY_DIMENSION` (#2010) —
and written at
the **end** of round N-1 rather than the start of round N — in step mode the
round's panel runs between invocations, so a file first created at round N's
start would be written after the reviewers meant to read it had finished; the
round-start build survives only as the fallback for an older work-dir),
`.closing-sweep`, and `.max-rounds` (plus, transiently,
`.max-rounds.tmp.*` — `record-grant.zsh`'s atomic-rename staging, swept by the
same fresh-run clear) (#1576 — the ceiling a **human**
grant bought, written by `record-grant.zsh` at the interactive extension's step
5 and adopted on the next `--resume`, so the grant reaches the loop mechanically
rather than living in the conductor's memory across a context that compacts).
The review hook also sees `REVIEW_SCOPE_MODE`.

`.max-rounds` is validated and adopted **before** the `.closing-sweep`
adoption, so that both the sweep's clamp and its own grant test read the ONE
ceiling this run is really working under (`effective_max`). Judging the sweep
against the bare `--max-rounds` instead would refuse a *legitimate* sweep
promoted during granted rounds — and a refused marker makes that round a delta
round, which §9 forbids from declaring `CONVERGED`, so the run could only ever
end `BUDGET_EXHAUSTED` however clean it was; at the ceiling it also bricks the
`--resume` guard into a permanent exit 2. Stale-marker protection is unaffected:
a foreign `99` is still far beyond `effective_max + 1`. Neither adoption can
lower the other — both only ever raise `effective_max`, which is why
`_promote_closing_sweep` raises rather than assigns. The reader is fail-open in
four arms, none fatal: (a) leading/trailing whitespace stripped (internal
whitespace is NOT collapsed, so a multi-token file falls into the loud arm
rather than being repaired into a number nobody wrote); (b) refused unless a
bounded integer; (c) **CLAMPED** — not dropped — to
`--max-rounds + MAX_ROUNDS_SIDECAR_SLACK`
(**16** — the interactive extension's own budget, a soft cap of 5 grants × the
+3 increment, **plus** the one #1434 closing-sweep round `record-grant.zsh`
folds into its base; a 15 would clamp one round short at exactly the fifth
sanctioned grant of a sweep-granted run);
and (d) simply outranked when at or below the passed flag, which is what makes
"a passed value above the file wins" one rule rather than two.

Arms (b) and (c) are the two that speak, each loud on stderr, and they end
differently on purpose. **(b) falls back to the flag**: the bytes are not a
number, so there is nothing to honour. **(c) adopts the cap** and reports
`max_rounds_source: "work-dir"`: the value is merely too large, and *dropping*
it would collapse the ceiling all the way back to `--max-rounds` — on a run
already past that round the resume guard would then refuse every later
`--resume` with exit 2, stranding a granted, in-progress run whose only escape
is the manual raise the docs forbid. Bounding the number keeps the budget honest
AND the run resumable; losing a grant costs one re-grant, while dying costs the
whole resumable run.
(a) and (d) are deliberately **silent** — a padded file and a file the caller
has outranked are both ordinary, so a diagnostic there would train the reader to
ignore the two that matter. Being per-**run**, it is cleared on a fresh
start like its siblings — a grant sidecar surviving into a re-used work-dir
would silently *fund* rounds that run never earned.

**No run may END on a delta round.** Delta scoping buys convergence but could
hide a defect that exists only in the *interaction* between rounds, so
`CONVERGED` is declarable **only** on a `scope_mode: "full"` round. A delta round
that reaches zero blockers instead writes `<work-dir>/.closing-sweep` and
**promotes the next round** to a closing full sweep: step mode exits
`AWAITING_FIX` (20) with `final_changelist.summary.blocking == 0` (the session
applies **no** fix and just resumes), hook mode advances without invoking
`--fix-cmd`. If that zero-blocker delta round was already at the ceiling, the
sweep is granted exactly one round beyond the ceiling in force, once — the safety
net must not be skipped precisely when the run has been longest. The grant is a
fact about the run, not a retune of the budget: `max_rounds` in the status JSON
keeps reporting what the caller passed, a new always-present boolean
`closing_sweep_granted` records it, and `--resume`'s ceiling guard reads the
effective ceiling from `.closing-sweep` so the granted round is resumable (in
step mode it is the *only* way to reach it). Two consequences worth stating
rather than discovering: on a granted run `rounds` legitimately **exceeds**
`max_rounds` (the escalation summary renders "6/5 rounds" and means it), and the
grant is **status-JSON-only** — it is deliberately not copied into the telemetry
payload, because it is a fact about one run's safety net rather than a
convergence measure, and `payload.rounds` already carries the extra round.

A **delta round whose scope is empty** is never read as a reviewed round, and
what the loop does about it splits along **where the panel runs relative to the
invocation**. With a non-empty `verify-<N>.json` the round is a legitimate
verification-only round, and **both** wirings re-plan it with `--final` and
record the **full story diff** as its scope — because in both the round really
is reviewed against that diff: hook mode's `--review-cmd` runs *after* the
re-plan, and step mode's session-side panel was told the same by
`resolve-issue`'s `reference/review-loop/step-1-panel.md`. Recording the delta's empty scope instead would
contradict what was reviewed and mark the round **blind** — the loop's own
record would say the panel saw nothing when it saw everything, and every
downstream reader of that record (the empty-findings marker below, the progress
tail, a maintainer) would be reasoning about a round that did not happen.

What the two wirings do **not** share is the convergence decision. Hook mode
adopts `scope_mode: "full"`, so the round may converge. Step mode keeps the
round a **delta** round: its panel ran before this invocation, so however wide
its scope was, `scope_mode: "full"` with zero blockers would be the `CONVERGED`
condition — shipping the previous round's unfixed blockers *and* skipping the
closing sweep, since `CONVERGED` ends the run. The round is consumed normally,
its blockers still counted, but it is structurally unable to be the run's last
word: a clean result promotes the closing full sweep instead. Structural rather
than a refusal, so it cannot pre-empt the more specific `STALE_FINDINGS`
findings guards. With nothing carried either, both wirings refuse for the
simpler reason — no reviewer saw anything.

### The residue terminal — retired (#1435, #2580)

**#1435 gave the loop a third ending, and #2580 took it away.** A run whose
remaining blockers were all non-critical could end `CONVERGED_WITH_RESIDUE`
(exit 14): the last two rounds zero-CRITICAL and the declaring round a full
sweep, it opened the PR and filed the remainder as `review-residue` follow-ups.
That shipped known open blockers to `main` — #2122 merged as PR #2574 with five
open warnings — which a stable build cannot accept, however well the blockers
are tracked.

**What is gone.** The residue predicate (`_residue_holds`), both of its ladder
rungs, and the delta-round promotion of the closing sweep that existed only so
that exit 14 would speak for the whole diff. A residue-shaped round now ends the
way it did before #1435: `ESCALATE_NO_CONVERGENCE` (12) at a non-converging
rung, `BUDGET_EXHAUSTED` (13) at the ceiling. Attended or unattended, the
automatic grant (#2576) and the rung-bought grant (#3541) buy rounds under the
raised bar (#2577) up to the critical line; then the clean stop (#2579) ends an
unattended run that still cannot converge, and the interactive extension offers
an attended one guidance or a stop. Neither opens a PR.

**What stays.** The zero-blocker promotion of the closing sweep (#1434), so
`CONVERGED` is still only ever declared on a full sweep. Exit code 14 is
retired, never reused, so an old record or caller reading it still means only
that. The status JSON keeps `residue_replaced_reasons`, always `[]` now, for the
reason `closing_sweep_granted` is always present. The
rollup and the convergence-rate recipes below keep counting historical
`CONVERGED_WITH_RESIDUE` records as a success, because those runs did open
their PR. The fix-touched capture and its `class` stamp outlived the predicate
that once also read them:

**The fix-touched set** is `<work-dir>/fix-touched-<round>.txt`: repo-relative
paths, one per line, `./`-normalised and excluding `.review/` and
`.claude/telemetry/` — the **same** normalisation and exclusions as
`review-dispatch.zsh`'s `_normalise_paths`, so the `class` stamp and the review
scope can never disagree about what counts as a repo path. Both ends are
`git write-tree` identities (`git-tree-id.zsh`), diffed with `diff-tree`, so
tracked edits, deletions and untracked additions compare by one uniform rule. It
is **file-set membership, not hunk-level**: it matches the finding's own `.file`
granularity and stays robust to the line drift that forced the #983 proximity
matcher to be rebuilt around title identity. The capture is wired per wiring —
**hook mode** brackets the `--fix-cmd` call; **step mode**, where the fix pass
happens *between* invocations and the loop never observes it, stamps the pre-fix
identity (`fix-base-<round>.txt`) at `AWAITING_FIX` **and at the two escalating
terminals a grant can resume from** — `ESCALATE_NO_CONVERGENCE` and
`BUDGET_EXHAUSTED`, because the interactive extension's step 5
(`reference/interactive/extension-grant.md`) requires a fix pass *before* the resume a
grant buys, so a fix pass really does follow those exits; without the stamp the
round after the grant carries no `class` at all, i.e. the histogram the grant
decision reads goes dark one round after the grant was spent. It then diffs at
`--resume`
start, beside the `--gate-attest` comparison and **before** the gate runs (a
suite that writes into the tree must not be charged to the session's fix pass).
Every failure to compute it leaves **no** file. An **absent** set makes the loop
omit `--fix-touched` entirely, so no blocker is stamped at all — which is how a
reader tells *no fix-touched information* from *the fix pass touched nothing* (an
**empty** set, which stamps every blocker `new_defect`). It costs the round's
`class` and its `by class:` row, and nothing else: no verdict reads the set.

**The class**, derived by `consolidate-findings.zsh --fix-touched` and stamped on
each `blocking[]` item exactly as `false_trip` is:
`new_defect` (the file is **not** in the set), else `under_assertion`
(`.dimension == "tests"`), else `incomplete_propagation`. It is **derived at
consolidation time, never emitted by a review agent**, so the #558 findings
schema is untouched. Without the flag no item carries `class` at all, and every
consumer detects that with `[$blk[] | has("class")] | all` — so an unstamped
round degrades to `null` / an omitted row rather than to zeros, which would
assert a classification nobody made. The class is **reporting only**: it never
changes which items block. Three surfaces render it, and they are the same
three-way lockstep the new/carried derivation lives in —
`render-progress-block.zsh` (a per-round `- by class:` row),
`build-escalation.zsh` (a **last-two-rounds** histogram in `--format summary`
*and* `--format comment`, so the grant prompt says what another round would
likely buy), and `build-telemetry-record.zsh`
(`findings_by_round[].by_class`).

**The histogram also gates the FIX pass, skill-side (#1496).** The loop refuses
no fix and never will — what a fix pass may add, and the class condition that
turns collapsing from advisory into mandatory, is stated once in
`development/skills/resolve-issue/reference/review-loop/exit-20-awaiting-fix.md`, round step 3
(*A fix pass subtracts*); `class` is how compliance is measured, not enforced,
and nothing here restates the rule.

`history.jsonl`'s per-round line carries no residue-derived key — no `class`,
no `fix_touched`, no residue counter — and none is added now that the terminal is
gone. (It carries #1973's `gate` as its sixth key. #1434's count of dropped
waived suggestions went with that carry in #3169, and a line an older run wrote
with it is neither required nor refused.)

**The cadence guard (#1435 §10).** A round's per-blocker `class` — and the audit
record built on it — is only as true as the fix-touched set it reads, and that
set is true only if a round's panel ran *before* that round's fix pass. The loop cannot see a fix pass it did not invoke,
so a round consolidated after one snapshots a post-fix tree and attributes the
round's blockers to it — internally consistent arithmetic over false inputs, and
the shortest path to a residue run filing follow-up issues for findings already
fixed in the same PR. So the ordering is **attested, not remembered**: the loop
records per round the tree identity its dispatch plan was built against
(`<work-dir>/dispatch-tree-<N>.txt`), and the session passes the identity its
panel actually read as **`--findings-tree`** — the same `git-tree-id.zsh`
identity used everywhere else. When the attested identity and the working tree
disagree on any **reviewable** file (same normalisation and exclusions as the
fix-touched capture, so the panel's own findings sink and the loop's bookkeeping
never trip it), the round is refused via `refuse_stale_findings`
(`STALE_FINDINGS`, exit 2) naming both identities and the files that moved,
before anything is captured.

Deliberately a **refusal, not a repair**: the loop cannot know which of the two
trees the reviewers read. Deliberately **fail-quiet** when no identity is
attested — the guard catches a mistake, and a caller that attests nothing loses
the detection rather than the run. And deliberately **separate from
`--gate-attest`**, which answers *may I skip the duplicate test run* — a claim
about the suite, not about which tree was reviewed; conflating them would let one
flag suppress the other.

Both flags nonetheless carry **one** identity per round **where both are
passed** — a plugin repo — because the round boundary runs the gate and the
panel **concurrently** over a single tree minted before either starts (#1497).
Off plugin repos only `--findings-tree` is passed, exactly as above: the
concurrency is an ordering, not a flag pair that exists everywhere. The ordering
is the session's, stated in `development/skills/resolve-issue/reference/review-loop/core.md`
§ The round protocol, and restated nowhere else; the loop itself is unchanged by it.

**Filing the remainder was removed (#2600).** Since #2580 no review-loop ending
leaves blockers open on a PR, so the script that filed them as `review-residue`
issues, and the reference steps that drove it, were deleted. Existing
`review-residue` issues and the label stay as they are; #2569 to #2573 were the
last ones filed.

Per round: run panel (scoped per `scope_mode`) → `scope-findings` (always against
the **full** story diff) → `consolidate-findings`.
No blockers on a **full** round ⇒ `CONVERGED`. Otherwise the early-exit escalations fire *before* the
budget is spent — a surviving conflict ⇒ `ESCALATE_CONFLICT`, a `non_converging`
blocker (same fingerprint two rounds running) ⇒ `ESCALATE_NO_CONVERGENCE`, save
for one exception (#1498): when **every** carried match of the round is a
`possible_false_trip` (the titles differ but are not disjoint, so the loop cannot
tell a reworded survivor from a new neighbour), none is `Critical`, the round is
below the ceiling, and no identity involved has continued before, the loop
records the identities in `<work-dir>/.possible-false-trip-continued` and
**auto-continues once** instead. A second ambiguous match on a recorded identity
escalates as before — that is evidence of a stuck blocker, not of a proximity
artifact. Since #1571 the rung is tried **above** the residue rung, and residue
catches only what it declines: with condition 2 removed residue holds on almost
any zero-CRITICAL non-convergence, so testing it first let it swallow this rung
and ship a finding the loop still had a round to spend on. It is a *continue*,
not a grant, so `effective_max`, `max_rounds` and
`closing_sweep_granted` are all untouched and
`_promote_closing_sweep` remains the only **in-loop** budget-mutating grant —
the one other thing that moves the ceiling is a **human** grant, recorded out of
band by `record-grant.zsh` into `<work-dir>/.max-rounds` and adopted on the next
`--resume` (#1576); an auto-continue mints neither — else
feed the blockers-only slice to the fix hook, re-run the gate, and loop. Reaching
the last round with blockers still open ⇒ `BUDGET_EXHAUSTED`; an unpickable repo
type from dispatch ⇒ `ESCALATE_AMBIGUOUS`. Each state is a distinct exit code
(0 `CONVERGED`/`SKIPPED`; 14 retired by #2580, never reused; 20 `AWAITING_FIX` — step
mode's non-terminal
"blockers remain, budget left, fix in-session then `--resume`"; 10 ambiguous;
11 conflict; 12 no-convergence; 13 budget; 2 usage; 1 operational — e.g. a red
gate after a fix, which emits status `ERROR`) alongside a machine-readable
status JSON (`{status, rounds, max_rounds, effective_max_rounds,
max_rounds_source, grants, grant_log, auto_guided_retry, drafted_grants,
closing_sweep_granted, possible_false_trip_auto_continues, carry_unconfirmed, repo_type,
review_skill, topic_review_skills, escalation_reasons, residue_replaced_reasons, history,
round_changelists, final_changelist, next_ref}`), where `next_ref` (#2055) is
the reference shard the conductor reads for the exit just taken — a path
relative to the resolve-issue skill's base directory, never to the repo under
work, since the plugin lives in the plugin cache. It is **always present** and
set by a closed table: `AWAITING_FIX` →
`reference/review-loop/exit-20-awaiting-fix.md`; `STALE_FINDINGS`, every cause →
`reference/review-loop/exit-2-stale-findings.md`; every `ESCALATE_*` and `BUDGET_EXHAUSTED` →
`reference/escalation.md`; every other status (`CONVERGED`, `SKIPPED`,
`ERROR`) → `null`. A usage error writes no status JSON, so it carries none —
and where `topic_review_skills` (#1072) is the
dispatch plan's array, **always present** (`[]` on every exit before the plan is
read), and where `effective_max_rounds` (an integer — the ceiling
actually in force) and `max_rounds_source` (`"flag"` or `"work-dir"`) are
**always-present** too (#1576): they report a human grant adopted from
`<work-dir>/.max-rounds` **without** touching `max_rounds`, which keeps
reporting the value the caller passed, exactly as it does under a granted
closing sweep. On a run with no grant the two agree, so every existing
`max_rounds` consumer reads what it always did — and `grants` (#2576) is an
**always-present** `{human, automatic}` pair of counts, read from the
`<work-dir>/grants.jsonl` ledger `record-grant.zsh` appends one line to per
grant (`--source human`, the default, or `automatic`), cleared with the
sidecar on a fresh run and `{0, 0}` on a run with no grant. Each ledger line is
`{source, add, ceiling, original_max_rounds, round}`, `round` (#3541) being the
status JSON's `rounds` when the grant was recorded, plus `"guided": true` on
the self-guided retry and `"rung": 1|2` on a grant the guidance rung in force
bought (`record-grant.zsh --rung`, which exits 5 and writes nothing when the
ledger already names that rung). A drafted-guidance grant (#3731,
`record-grant.zsh --drafted <verdict>`) adds `"drafted": [KEY, ...]`, each KEY a
guided carried blocker's `<file>|<dimension>|<title>`; it exits 6 and writes
nothing when a `drafted` line already names one of them. `grant_log` (#3541)
is an **always-present** array of one `{source, round, rung}` per ledger line, in ledger order, `round`
and `rung` `null` where the line names none, and `[]` with no ledger. An
automatic grant, a rung-bought one included,
never takes the ceiling past 2 × the run's original `--max-rounds`, and is cut
to the remaining headroom or, with none, not made (exit 3). The cap bounds the
grants only: the one closing-sweep round the loop grants beyond its ceiling
(#1434) may still follow a capped grant, once, as the safety net it is — and
`auto_guided_retry` (#3076) is an **always-present** boolean, `true` once the
ledger holds a line `record-grant.zsh --guided` wrote (the run's one
self-guided retry), so every status after that retry says it ran — and
`drafted_grants` (#3731) is an **always-present** integer, how many ledger
lines carry `drafted`, `0` with no ledger — and
`possible_false_trip_auto_continues` (#1498) is an
**always-present** integer — how many rounds the run took on the all-ambiguous
auto-continue above, `0` on every run that never did, counting *continuations*
rather than identities. Since #3134 the status JSON carries no
`promotion_phase`: the promotion sub-loop it marked is retired.
One further exit-2 semantic, `STALE_FINDINGS` (#974), means the round was never
really reviewed — its panel never ran, it read a tree that no longer exists, or
it left a carried entry unaccounted for (#1583, below). In step mode it covers a
`--findings-file` that is missing/empty on
`--resume`, byte-identical to the round just consumed, or aliased to the round's
own dispatch `findings_path` (the internal sink the loop truncates). Since #1434
it also covers two arms that are **wiring-independent** — they key on the
round's state rather than on `--findings-file`, so both fire in hook mode: a
**delta round with an empty scope and nothing carried**, and a **full round
whose panel produced no findings file at all**. The second additionally fires on
a fresh run's round 1 — which is always planned `"full"`, so the delta arm
cannot reach it. Since #1583 a third wiring-independent arm,
**CARRY-UNACCOUNTED**, fires after consolidation and **before**
`verify-<R+1>.json` is written: a round with a non-empty carry whose
accounting — step mode's `--carry-accounting FILE`, hook mode's
`<findings-path>.carry.json` sidecar, either an array of `{file, dimension,
title, confirmed[], re_raised[], unconfirmed[]}` records each naming its entry's
owning reviewer (#2010) — is missing, malformed (a record naming more than one
distinct reviewer included), names no carried identity, claims a re-raise the findings
file does not carry (refused by name — the accounting alone is not evidence —
and this ground populates nothing), or leaves a carried identity neither
confirmed nor re-raised by its owner, on every round, the closing sweep and the
final round included (a carried entry the findings file
re-raised — a blocking entry at that identity: same file, dimension and title,
whatever its line, or one the consolidator matched to the carried prior — counts
as re-raised whether or not a record says so). The status
JSON's always-present `carry_unconfirmed[]` names those identities — never
`.blocking` — and an accepted round's changelist is stamped
`carry_accounting: {total, confirmed[], re_raised[], unconfirmed[]}`, plus
`demoted[]` only when the risk pass (#1921) demoted a carried entry's re-raise
at its identity — such an entry retires rather than being refused as
unaccounted, and is not carried on — which
`render-progress-block.zsh` renders as the round line's
`carried: confirmed N / re-raised M / unconfirmed K of T`, or
`carried: confirmed N / re-raised M / unconfirmed K / demoted by risk D of T`
when `demoted[]` is present (nothing on an
empty carry; `(no accounting)` on a changelist that predates the stamp).
The full-round arm is what makes the panels' own "on a full round, report and
write no findings file" terminal enforceable: zero blockers on `scope_mode: "full"` is
the CONVERGED condition, so an absent aggregate must never be read as a clean
review. Where no `--findings-file` is passed (hook mode, and the loop reading
`findings_path` itself), the `[]` default survives only on a delta round, which
cannot converge anyway; in step mode the missing/empty arm refuses it first, on
every round it can reach. Since #1485 another wiring-independent arm,
**EMPTY-STORY-DIFF**, closes the other half of that terminal. It covers a full
round whose scope is **empty**. Either the implementation produced no diff, or
every change sits in loop-owned state (a repo-internal `--work-dir`, the
status, findings, telemetry or carry-accounting files) and was filtered out. It
always fires with one wording. When the panel wrote no findings file, as its
contract says it must here, the arm fires ahead of both generic missing-file
arms (step mode's `--resume` arm and the full-round arm), so their "write `[]`"
advice is never given for this cause. When the caller
wrote an actual `[]` that consolidated to zero blockers, it fires after
consolidation and before any accumulator is written, like CARRY-UNACCOUNTED:
that `[]` means the panel saw nothing, so the loop refuses it rather than
converging. Re-running the panel plans the same empty scope and cannot clear it.
The remedy is implementation (§2); or, when the story genuinely needs no code
change, say so and stop, and never invent a change to fill the diff.

**A missing aggregate has a second cause the refusal cannot distinguish**, and
the session — not the loop — owns telling them apart: a panel that *did* run and
reported the round **FAILED** (a dimension that did not run, a render step that
failed) deliberately writes no findings file, exactly so the loop refuses rather
than consolidating a fabricated clean round. The panel's report to its caller is
the primary signal. The `kubernetes` panel additionally leaves durable detail in
`<findings-path>.failed.json` — the sidecar convention — and on a loop-driven
**delta** round that carries nothing it uses that same sidecar to report NOT
APPLICABLE while still writing `[]` (with a non-empty carry it dispatches with
the carry and accounts for each entry as one of confirmed, re-raised, unconfirmed
— see the panel duties above); on
a loop-driven **full** round it writes nothing, because `[]` with zero blockers
on `scope_mode: "full"` is the CONVERGED condition. The other
panels report a failed round to their caller and write no sidecar, so
sidecar *absence* proves nothing. `/development:resolve-issue` §3.5 step 2
carries the consumer-side rule: the session never authors a **review round's**
findings file. Every `[]` that reaches `--findings-file` is some panel's own
output. A missing aggregate is either recovered from the panel's
output, or the panel is re-run and its real aggregate written, or — when the
panel reported FAILED, or NOT APPLICABLE on a full round — the run stops. A
session that cannot establish what happened must not resolve the ambiguity by
writing `[]`: that converges the round on a review nobody performed, and on a
full round it is the CONVERGED condition itself. Since #1434 the same refusal covers a
**delta round with an empty scope and nothing carried to verify** — no reviewer
saw anything there either, and reading such a round as a result is the same
false green — and it fires in hook mode too, not only step mode. Conversely the
**byte-identical** arm is waived for a round that follows a round which itself
found **nothing**: the promoted closing full sweep exists only because the delta
round before it was clean, so `[]` twice running is the shape of a healthy
convergence, not evidence of a stale path — and refusing it would make
convergence unreachable on exactly the runs that went best. The waiver is keyed
on **all three** facts, never on the sweep marker alone, so it stays exactly as
wide as its justification: a recorded sweep, the previous round's **consumed**
findings being `[]`, and that round's **scope** having been non-empty. Consumed
rather than scoped, because `scope-findings` also empties a round whose panel
reported plenty but all of it out of diff; and non-empty scope, because
otherwise "found nothing" is really "saw nothing", and waiving after such a
round would disarm the guard on the sweep that is the last chance to catch what
it never saw. (A verification-only round is re-planned to the full diff above,
so the remaining scope-empty case is a *full* round over a story diff that is
itself empty.) The fact is persisted as `<work-dir>/.findings-empty-<N>`,
written beside the round's digest — and a round that is scope-empty **and**
found nothing records **no digest at all**, since a byte comparison against a
round whose panel saw nothing carries no information and keeping one would wedge
the sweep that follows. The missing/empty arm always applies (a panel that found nothing must
still write `[]`), as does the whole guard on every other round.
Every arm of the refusal is **typed** (it writes its own status JSON,
never leaving the prior verdict to be misread) but non-terminal (no telemetry
record, no progress `**Final:**` line; it does append a `**Refused (round N):**`
line to `progress.md`), because the caller re-invokes with the round's real
findings. `--no-review` yields `SKIPPED` — the fast path that bypasses the
loop.

**A converged run waives every suggestion (#3128)**: the conductor offers no
promotion phase in any session mode, so it never hands the loop a `--promote`.
Since #3134 the loop accepts no `--promote` at all, nor since #3135 the
consolidator: the argument is refused by both like
any other unknown flag (**exit 2**).

**Gate attestation — one full-gate run per round (#981).** On `--resume` the
loop re-runs `--test-cmd` first to gate the previous round's in-session fix
(above) — but the driving session has *just* run that identical full suite green
in SKILL.md Step 3. `--gate-attest <tree-id>` removes the byte-identical
duplicate that dominated the #976 session (~24 min): the session passes the
working-tree identity it gated (the `tree` field `run-gate.zsh` now emits on a
**green** run only — a red/zero-tests run blanks it, so a failed gate is
unattestable), and the loop **skips** its own `--test-cmd` run **iff** a freshly
computed current identity exactly matches. The identity is `git-tree-id.zsh`:
`git write-tree` over a throwaway temp index holding `git add -A` — tracked *and*
untracked (`.gitignore`-honored) content, computed without touching the caller's
real index or working tree (chosen over `git stash create`, which ignores
untracked files and would false-match a round that only adds one). It is
strictly **fail-closed**: a mismatch, an empty/absent attestation, or an
uncomputable identity all run the gate exactly as before — the gate never
weakens, only the provably-redundant re-run is elided. It applies only where
`--test-cmd` *is* the attested `run-gate.zsh` (plugin repos); other stacks emit
no `tree`, pass no `--gate-attest`, and are unchanged.

**Selected gates for intermediate (delta) rounds (#1973).** Two recorded
guardrails forbade subsetting the suite: #979 (`run-gate.zsh`: the whole suite
every round) and #604 (resolve-issue Step 3: the full suite, never a subset).
Both were amended — by #1973 for intermediate delta rounds, and by #2926 for round 1
as well, once the suite had grown well past the size those rules were written for. **The
whole suite runs once per story, at the closing sweep and in the required
`script-tests` CI job; every earlier gate selects.** The rest of the guardrail
stands: the closing sweep's gate (the grant beyond the ceiling included), the
loop's own `--test-cmd`, hook mode and epic verification stay on the full suite.
On a plugin repo whose `<full gate>` is `run-gate.zsh` alone, the session
starts the gate before round 1 (Step 3) and before every delta round as
`run-gate.zsh --select-base <base>` (every other stack, and a compound gate,
never selects),
which runs only the bats files
`development/skills/resolve-issue/scripts/select-tests.zsh` selects: a pure map
from the merge-base diff to the bats files that reference a changed path
(static extraction of every repo path a file spells out, `$REPO_ROOT/`-prefixed
ones included — a bare top-level directory name is never a reference — plus an
optional `# covers:` header), joined by an always-run set (position guards,
repo-wide `git ls-files` sweeps, manifest and version checks, and any file whose
header is `# covers: *`). It falls back to the whole suite on any unmapped
changed path, on a change to the shared test machinery or shared code
(`tests/helpers/`, `tests/*.bash`, `development/scripts/`, this file, the
marketplace manifest), and on an empty or uncomputable diff. The marketplace
manifest has one exception (#2926): every content PR bumps it, so in `--base`
mode a manifest — it or a `<plugin>/.claude-plugin/plugin.json` — that equals
its merge-base side once the version fields are deleted maps to the tests of
`check-manifests.zsh` instead, while any other edit, an unparseable side and an
added or deleted manifest keep the path-only rule; a bats guard
asserts every `tests/*.bats` file is mapped or always-run. A selected run
reports `"scope":"selected"` and its tree as `selected:<hex>`; so does a
`--files-from` run short of the whole suite, such as one leg of CI's sharded
suite (#3084). A `--files-from` list that holds the whole suite is a full run (#3729):
when it names every `*.bats` file under `--tests-dir` in git's view — tracked
files plus untracked files git does not ignore, less deleted paths, regular
files only, so a submodule's contents and ignored directories never count — the
run reports `"scope":"full"` with a bare tree. That is how the shell profile's
nested-suite gate (`--files-from <every bats file> --tests-dir .`) converges.
Any run where the comparison cannot be computed, such as one outside a git work
tree, stays selected: a subset is never reported as full. The loop strips
the prefix and accepts it as `--gate-attest` **only** on a `--resume` into a
delta round; on a `--resume` into the closing sweep it runs its own full gate —
for the `selected:` value, and for a bare identity equal to a selected one it
already accepted (remembered in `<work-dir>/.selected-attest`) unless a
`--gate-summary` proves a green full run on that tree. The sweep a zero-blocker
delta round promotes after a selected gate starts its own full gate, whose bare
tree equals the held hex and whose summary is that proof; the remembered
identity is the backstop for a session that skipped that gate. **The control
point is therefore convergence itself.** open-pr never reads the attestation,
and the loop declares `CONVERGED` only on a full-scope round. Round 1 is the one
full-scope round a selected gate precedes, so when a round only a selected gate
proved would converge, the loop first runs its own `--test-cmd` (the whole
suite) on that tree, converging only on its green; a red there sends the round
back to the fix pass as `AWAITING_FIX`, and a selected attestation or summary
with no `--test-cmd` is refused. `build-dossier.zsh` refuses a `CONVERGED`
status whose final round's gate record still reads `"scope":"selected"`. So a
selector that misses a dependency costs a round (round 1's convergence gate,
the closing sweep or CI catches it), never a shipped regression.

**Per-round gate telemetry (#1973).** Every `run-gate.zsh` summary carries
`scope` (`full`|`selected`), the run's `wall_s`, `files` — each bats file
the run ran with its time from bats' JUnit report — and `flaky` — the bats files that failed only under load and passed
their one solo re-run, always present and `[]` when nothing was re-run or a
re-run failed again (#2962). A parallel run that fails in at most 5 files,
with a complete TAP plan and no signal exit, re-runs each of them once, alone and in sequence, before its verdict; any file
still failing is red with that re-run's status. Each round's
`history.jsonl` line carries `gate: {scope, attested, wall_s, slowest, jobs}`
(the 10 slowest files, and the summary's job share — `null` when the summary
carries none, #2197) for the gate that **preceded** that round — from the loop's own
`--test-cmd` run (`attested: false`) or, when the loop ran none, from the
session's `--gate-summary FILE` (`attested: true`) — or `null` when it has
neither. `--gate-summary` never decides a skip on its own; its one effect on
the gate is lifting the `.selected-attest` backstop above. The
status JSON's `rounds` stays the integer count; the per-round record lives in
`history[]`.

**Per-round step telemetry (#2197).** Each `history.jsonl` line also carries
`step_wall_s: {panel, decide, risk, fix}` — every key present, a non-negative
number of seconds or `null`, where `null` means not run or not timed and never
0. In step mode a caller that timed the round's subagents passes the times as
`--step-timings FILE` on the consolidating invocation (refused in hook mode and
beside `--no-review`); hook mode times `--review-cmd` as `panel` and
`--fix-cmd` as `fix` itself, and records `decide` and `risk` as `null`. `fix`
belongs to the round it precedes, as `gate` does, so round 1's is always
`null`. There is no gate key: the gate's time is `gate.wall_s`, its one source.
Telemetry only — a missing, unreadable or non-object file, or a value that is
not a non-negative number, reads as `null` with a stderr note and never costs
the round or its history line. `estimate-step.zsh` reads these, and the gate
records' `wall_s` and `jobs`, from the current repo's user-level sink file
(#1972) to print a step's median and
80th-percentile time.

**The gate's job count is shared across concurrent gates (#1798).** Sessions run
in parallel, and a `run-gate.zsh` that gave every gate every core drove a
10-core host to load 70–130, which surfaced timing races. So each live gate
holds one slot in a per-user registry (`${TMPDIR:-/tmp}/run-gate-slots.$UID`, a file
per gate named by its PID and holding that process's start time), and runs at
`--jobs` = max(1, ⌊CPUs ÷ live gates, itself included⌋) under `nice -n 10`. The
share is fixed at start and reported as the summary's `jobs` field, and a gate
**never waits** for a slot. A slot whose PID is gone, or was reused (the start
time differs), is an orphan: it is not counted and is removed. A gate removes
its own slot on exit, and on SIGTERM, SIGINT or SIGHUP, which it also passes to
its suite as SIGTERM. With no other gate live the job count is the CPU count, as
before. It is derived, not tuned: there is still no knob.

**The loop is resumable (#902).** `--resume` continues a prior run from its
`--work-dir` (the work-dir *is* the state): it reads the last completed round
from `history.jsonl`, seeds the prior changelist so non-convergence detection
spans the extension, honours a raised `--max-rounds`, and appends to the
accumulators instead of truncating. `--resume` without prior non-empty history —
or with a ceiling at or below the resumed round — is a usage error (exit 2), as
is a resumed round whose findings were never produced (`STALE_FINDINGS`, above).
The interactive extension is driven by `build-escalation.zsh --format summary`,
which renders the same status data the escalation comment carries, but
conversationally (no options list, no branch note, no marker).

Only `CONVERGED` proceeds to commit + open-pr — the residue terminal that also
did is retired (#2580) — and no escalation ever opens a PR
(a draft would trigger CI, defeating the local loop). On an **autonomous** run —
and on `ESCALATE_CONFLICT` / `ESCALATE_AMBIGUOUS` always — the escalation is
surfaced as a `needs-human-decision` issue comment (#564). On an **interactive**
run, `BUDGET_EXHAUSTED` and `ESCALATE_NO_CONVERGENCE` first enter the in-session
interactive extension (#902): the skill summarizes via `--format summary`,
offers +3 to the round ceiling / guidance, and resumes the loop via `--resume`;
only a Stop/decline falls back to the typed comment.
Since #1498 an **all-ambiguous** carried set no longer enters the extension on
its **first** occurrence — the loop auto-continues that round itself — so an
`ESCALATE_NO_CONVERGENCE` reaching a human is one the auto-continue could not
take (an exact-title match beside the ambiguous ones, a `Critical` among them,
the ceiling, an unstamped changelist, a failed marker write) or an identity that
has already spent its one continuation. The `--format summary` assessment
reports whether this run has spent one — not which veto fired — and the
`Grants consumed` figure is unaffected, because no grant was consumed for it.
A grant raises the ceiling in force by 3 (`--max-rounds` itself is never
mutated) — exactly three more rounds after a
`BUDGET_EXHAUSTED` at the ceiling, and more after an early
`ESCALATE_NO_CONVERGENCE`. Since #1576 that is **three after a granted closing
sweep (#1434) too**, not two: `record-grant.zsh` adds the increment to the
ceiling actually in force (`effective_max_rounds`, which already counts the
sweep's extra round) rather than to the flag, so the round that ran past
`max_rounds` is no longer silently deducted from what the human was promised.
What a grant *buys* is still `new ceiling − rounds already run` — read the new
ceiling from `effective_max_rounds` (or `record-grant.zsh`'s echoed value) and
say that remainder, rather than promising a flat three.
The 5-grant soft cap stays a
**nudge**, not a hard stop: by the fifth grant the ceiling already stands at
5 + 5×3 = 20 rounds.

## Round handoff and verdict contracts (#1934)

Epic #1933 moves each review round's heavy work — the panel, the decided pass,
the risk pass, the fix — out of the conductor's context and into **fresh
subagents** of four kinds: `panel`, `decide`, `risk` and `fix`. The conductor
hands a job over as a
**handoff** file and reads back a **verdict** file, and it never opens reviewer
output, findings contents or diffs. These two versioned contracts are that
boundary. Both files live inside the `resolve-story-loop.zsh` `--work-dir`,
never in the repository.

`development/skills/resolve-issue/scripts/round-handoff.zsh` is the only door
either file goes through. `write-handoff` / `write-verdict --work-dir DIR` read
one JSON object on stdin, validate it, write
`<DIR>/{handoff,verdict}-<N>-<kind>.json` atomically (overwriting an existing
file) and print its absolute path; `read-handoff` / `read-verdict --file FILE`
print the validated object. **One validator serves the writers and the
readers**, so nothing a reader would refuse can be written. Exit codes: 0 ok ·
2 usage · 3 contract rejection — a missing or unreadable file and invalid
writer input included — with exactly one `round-handoff:` reason on stderr and
nothing written or printed · 1 internal. This change adds the contracts and the
script only; wiring them into the round protocol is #1935 and later.

**Key presence — one rule for both contracts.** Every field listed below for a
kind (and for the `mode` or `trigger` in force) is a **required key**. A field
marked *or null* must be present **with** `null`; omitting it is a missing
field. No other field may be null. The one exception is the fix handoff's
`changelist` and `gate_log`: each is required and non-null under its own
trigger, and absent or null under the other. A key the contract does not list
for that kind is rejected — which is what keeps finding text out of a verdict.

**Paths.** Every path field is absolute. Every non-null path the contracts
place **in the work-dir** — `aggregate_findings_file` on the decide and risk
handoffs and the panel verdict, plus `carry_accounting_file`,
`carry_lines_file`, `ran_commands_file`, the risk verdict's `risk_file` and the
fix handoff's `acceptance_criteria_file` —
must, after zsh `:A` resolution
(`..` and symlinks), lie **strictly under** `${work_dir:A}/`. A handoff's own
`work_dir` must `:A`-equal the directory the file sits in. A verdict carries no
`work_dir`, so its work-dir is the directory it is written to (`--work-dir`) or
read from. `profile_fix_rules` is a **reference** to a profile heading (for
example `development-claude-plugin:resolve-profile § Fix-pass rules`), not a
path, so the path rules do not apply to it.

**Round.** `round` is an integer ≥ 1, and on read it must equal the file
name's `<N>` — as the object's `kind` must equal the name's `<kind>`.

### `round-handoff/v1`

At `<work-dir>/handoff-<N>-<kind>.json`, with `kind` ∈ {`panel`, `fix`,
`decide`, `risk`}.

| Kind | Field | Type |
|---|---|---|
| common | `schema` | `"round-handoff/v1"` |
| common | `kind` | `panel` \| `fix` \| `decide` \| `risk` |
| common | `round` | int ≥ 1 |
| common | `tree_id` | non-empty string |
| common | `work_dir` | absolute path |
| common | `status_file` | absolute path |
| panel | `mode` | `round` \| `carry-redispatch` \| `carry-repair` |
| panel | `delta_base` | string or null |
| panel | `carried_finding_ids` | [string] |
| panel | `carry_entries` | [`{file, dimension, title}`], each a non-empty string; non-empty **only** in the two carry modes, and non-empty there |
| panel | `worktree_root` | absolute path |
| panel | `base` | non-empty string — the loop's resolved base commit |
| fix | `trigger` | `awaiting-fix` \| `gate-red` |
| fix | `grant` | `{rounds, severity_bar}` (int ≥ 1, non-empty string) or null |
| fix | `guidance` | string or null |
| fix | `rule2_mandatory` | bool |
| fix | `profile_fix_rules` | reference string or null |
| fix | `changelist` | absolute path — required on `awaiting-fix` |
| fix | `gate_log` | absolute path — required on `gate-red` |
| fix | `worktree_root` | absolute path |
| fix | `acceptance_criteria_file` | absolute path in the work-dir, or null when the run has no issue spec (#3074) |
| decide | `aggregate_findings_file` | absolute path, in the work-dir |
| decide | `worktree_root` | absolute path |
| decide | `retired_file` | absolute path |
| risk | `aggregate_findings_file` | absolute path, in the work-dir |
| risk | `worktree_root` | absolute path |

**Where a subagent works (#2018).** A panel, fix, decide or risk subagent works in
`worktree_root` and never in its cwd. On an epic child the cwd need not be the
story's tree, and a subagent anchored on it reviews, edits or decides against
the wrong one. A panel subagent passes `worktree_root` as `--repo` and `base` as
`--base` to `review-dispatch.zsh plan`. `base` is the commit the loop's own
`--base` resolved to, fixed for the whole loop — never a moving ref such as
`origin/main`, which another session's fetch can shift mid-loop; the validator
checks only that it is a non-empty string. `worktree_root` names the story's
tree on every kind, so it is checked as an absolute path and is never subject
to the work-dir containment rule. `base` is on the panel handoff only: a fix
handoff carrying it is rejected as an unlisted key. A risk handoff carries no
`retired_file`, `base` or `mode`: each is rejected there as an unlisted key.

**Subagent dispatch mechanism.** The four subagent kinds ship as **plugin
agents** — a `development/agents/` file each, none of whose `tools:`
frontmatter lists `Agent` (#3536) — and each **nested dispatch is
made in the foreground** (`run_in_background: false`). Probed on
`claude --version` 2.1.285 (Claude Code), 2026-10-01. To re-run the probe:
build a throwaway plugin in a temp dir **outside** the repository —
`.claude-plugin/plugin.json` plus `agents/round-probe.md` with `tools: Agent`
— and run `claude -p --plugin-dir <tmp> --output-format stream-json --verbose`,
asking for the round-probe agent, which dispatches — with
`run_in_background: false` — a `general-purpose` subagent told to reply with a
random nonce only; a run whose nested dispatch omits that flag is not the
probe. The probe **passes** when both
hold: the nonce appears in the probe agent's returned result, **and** the
stream-json holds an `Agent` tool_use whose `parent_tool_use_id` is the probe
agent's own tool_use id. Anything else is a fail, and a fail means the kinds are
dispatched as `general-purpose` with their prompt taken from the reference
text instead. The first run on that version **failed** the nonce half while
passing the nesting half: the nested `Agent` call defaulted to a background
launch, so the probe agent returned before its subagent replied. A re-run whose
probe agent passed `run_in_background: false` passed both halves — which is why
the foreground dispatch is part of the mechanism, not a detail of the probe.
Nothing from the probe is committed. **The checked-in round workflow,
`development/skills/resolve-issue/workflows/review-round.js`, is the dispatcher
of the round subagents, and the root is its launcher (#3449):** a root in
session launches it directly, and a chain step's root launches it on the step's
hand-off. Each reads the round's result as
`development/skills/resolve-issue/reference/chain-steps/round-handoff.md` says.

**The round workflow dispatches the reviewers (#3536).** A subagent the
workflow starts is given no `Agent` tool, whatever its `tools:` frontmatter
declares, so no round subagent dispatches another and none declares `Agent`
(`tests/review-round-workflow.bats` guards it). The panel step is therefore
three dispatches. A `round-panel` subagent **plans** the round and writes
`panel-dispatch-<R>-<P>.json` into the work-dir, a `panel-dispatch/v1` list naming each
reviewer's `id`, `agent_type`, `prompt_file` (in the work-dir) and, optionally,
`dimension`; `round-op.zsh panel-dispatch` checks it. The workflow then
dispatches every listed reviewer at once, and a `round-panel` subagent
**aggregates** their replies, which its prompt carries, into the round's
findings file and panel verdict. The aggregate may ask once for a second pass,
the carry re-dispatch; the fallback panel (#2909) rides the plan's own pass,
since its NOT APPLICABLE is known before any reviewer runs. A third pass is a
failed panel step. The panel's handoff, outcome and verdict documents are
unchanged.

**A failed round step (#3449).** A round step that the workflow reports as
failed (a subagent that returned nothing, or a document `round-outcome/v1`
rejects) relaunches the round once, from its resume point as
`reference/chain-steps/round-handoff.md` says, under the one-retry cap `reference/chain-steps/round-handoff.md` keeps in
`round-<R>-attempts.json`. If the same cause fails again, the run reports and
stops with its checkpoint (#2920) intact and names the failed step and its
round. No root and no step re-dispatches a single round subagent, on either
launch path.

**A stalled gate (#3446).** A round's gate whose heartbeat is silent past its fixed threshold ends the round inside
the workflow: the result is stopped_at "gate" with gate.state "gate-stalled", naming the silent leaf and its seconds
of silence. The party that reads the result stops the gate's process group with its handle and relaunches the round
once from its resume point, under the one-retry cap `round-<R>-attempts.json` keeps. A second stall of the same cause
reports and stops with the checkpoint (#2920) intact. No party stops a running workflow from outside, and no wait
runs beside an open Workflow call.

### `round-verdict/v1`

At `<work-dir>/verdict-<N>-<kind>.json`. **A verdict never holds finding text
or a diff** — only an outcome, a cause, counts and paths to files the
conductor passes on unopened.

| Kind | Field | Type |
|---|---|---|
| common | `schema` | `"round-verdict/v1"` |
| common | `kind` | `panel` \| `fix` \| `decide` \| `risk` |
| common | `round` | int ≥ 1 |
| common | `outcome` | `ok` \| `failed` \| `not_applicable` — `not_applicable` on `panel` only |
| common | `cause` | from the kind's closed set; required (non-null) when `outcome` is not `ok`, null on `ok` |
| panel | `aggregate_findings_file` | absolute path in the work-dir on `ok`; null otherwise |
| panel | `carry_accounting_file` | absolute path in the work-dir, or null on round 1 or when `verify-<R>.json` holds `[]` |
| panel | `carry_lines_file` | absolute path in the work-dir, or null — null **exactly** when `carry_accounting_file` is null |
| panel | `findings_count` | int ≥ 0 on `ok`; null otherwise |
| fix | `fix_applied` | bool, never null |
| fix | `files_changed` | int ≥ 0, never null |
| fix | `parked` | [`{issue, ac_check, file, dimension, title, settled_by}`] — one per finding the pass parked: `issue` int ≥ 1, `ac_check` `checked` when the round's fix handoff names an `acceptance_criteria_file`, else `no-ac-file` (#3074); `file`, `dimension`, `title` the blocking item of the round's changelist it parks, and `settled_by` the `question` of the `intent` or `gap` entry of `<work-dir>/decisions-asked.json` that settles the park, or `null` (#3560). A settled park below Critical leaves the next round's carry and its blocking set, and a fix that changed nothing with every blocker such a park ends its round through `resolve-story-loop.zsh --resume --fix-verdict`: `CONVERGED` on a full round, the closing full sweep next on a delta round. `[]` on `failed` |
| fix | `base_checks` | [`{base, at_base}`] — one per finding the pass checked against the story's base before parking (#3075): `base` the full 40-hex merge-base commit id it read, `at_base` `true` for a regression it restored and `false` for a finding it parked; exactly one `at_base: false` check per `parked` item; `[]` on `failed` |
| decide | `decided_red`, `decided_green`, `malformed` | int ≥ 0 on `ok`; null on `failed` |
| decide | `ran_commands_file` | absolute path in the work-dir on `ok`; null on `failed` |
| risk | `risk_file` | absolute path in the work-dir on `ok`; null on `failed` |
| risk | `assessed_count` | int ≥ 0 on `ok`; null on `failed` |

The closed cause sets:

- **panel:** `dimension-not-run`, `render-failed`, `fix-verification-null`,
  `fix-verification-unreadable`, `carry-unconfirmed`, `plan-failed`,
  `wrong-worktree-root`, `empty-excerpt`, `story-diff-empty`, `not-applicable`,
  `no-agent-tool` (kept in the set, though no panel raises it since #3536);
- **fix:** `cannot-fix` — which carries `fix_applied: false`,
  `files_changed: 0`, `parked: []` and `base_checks: []`;
- **decide:** `wrong-worktree-root`;
- **risk:** `wrong-worktree-root`, `assessment-failed`.

Which cause pairs with which outcome, and what the conductor does with each,
is the round protocol's concern (#1937), not the validator's: the validator
checks only that a cause is in its kind's closed set and present exactly when
the outcome is not `ok`.

## Round outcome contract (`round-outcome/v1`)

Epic #3441 runs a review round as a workflow, and a workflow script can only
branch on a result it can validate. Before #3443 the four round subagents each
reported in their own shape, and none could say in a form code acts on that a
decision was a human's to make. `round-outcome/v1` is the one document every
round subagent — `panel`, `fix`, `decide` and `risk` — returns: its questions
are returned as data, never asked. The document is additional: it points at the
step's `round-verdict/v1` file and never restates its result.

At `<work-dir>/outcome-<N>-<kind>.json`. A document carries exactly these keys,
each required; a key the contract does not list is rejected:

| Field | Type |
|---|---|
| `schema` | `"round-outcome/v1"` |
| `round` | int ≥ 1 |
| `kind` | `panel` \| `fix` \| `decide` \| `risk` |
| `status` | `verdict_written` \| `no_verdict` |
| `verdict_file` | absolute path under `verdict_written`; null under `no_verdict` |
| `open_decisions` | [`{id, question, options, recommendation, blocks}`], which may be empty |
| `notices` | [string], each one non-blank line, which may be empty |

**Status.** `status` is one of two values. `verdict_written`: the step wrote
its `round-verdict/v1` file and `verdict_file` is that file's absolute path.
`no_verdict`: the step ended without writing a verdict, `verdict_file` is null,
and the consumer treats the step as failed. Open decisions are not a status:
`open_decisions` may be non-empty under either value.

**A pointer, never a restatement.** A `round-outcome/v1` document never
restates the verdict's `outcome` or `cause`: the `round-verdict/v1` file stays
the single source of a step's result. `verdict_file` is the absolute path of
`verdict-<N>-<kind>.json`, with N and kind equal to the document's `round` and
`kind`, exactly when `status` is `verdict_written`, and null otherwise. The
validator checks the document alone and does not open the verdict file. It
checks the path only: the name, and that the path resolves (zsh `:A`) into the
directory the outcome file is written to or read from.

**An open decision is complete.** Each `open_decisions` entry carries exactly
`id` (unique within the document), `question`, `options` (an array of two or
more non-blank strings), `recommendation` (equal to one of the options) and
`blocks` (a non-blank string saying what is blocked until it is answered). A
missing or blank field, fewer than two options, a recommendation that is not an
option, or an `id` used twice is invalid. A subagent records an open decision only
where it would otherwise have had to guess a human's answer, and it still
finishes every item the decision does not block; an open decision never
replaces or changes its verdict. It does what an open decision blocks too, by
the decision's `recommendation`, and an answer that differs reaches the next fix
pass through `fix.guidance`. How an open decision is asked and answered is
`development/skills/resolve-issue/reference/chain-steps/round-handoff.md`'s,
and this contract does not restate it.

**Notices.** `notices` is a required array of one-line strings, which may be
empty. It carries what the subagent has to tell the conductor beside its
verdict; the panel puts its fallback line (#2909) there on the round the
fallback engages. A subagent's returned result holds nothing outside the
document.

**One door.** A round subagent writes its document with `round-outcome.zsh
write --work-dir DIR`, which validates it and writes
`<work-dir>/outcome-<N>-<kind>.json` atomically, and then returns the same JSON
object as the whole of its result. `round-handoff.zsh` remains the only door
for the handoff and verdict files; `round-outcome.zsh` is the only door for the
outcome file.

`development/skills/resolve-issue/scripts/round-outcome.zsh` has two
subcommands: `write --work-dir DIR` reads one JSON object on stdin, validates
it, writes `<DIR>/outcome-<N>-<kind>.json` atomically (overwriting an existing
file) and prints its absolute path; `validate --file FILE` validates an
existing document, whose file name must be the one its `round` and `kind`
give, and prints it. Exit codes: 0 ok · 2 usage · 3 contract rejection — a
missing or unreadable file and invalid input included — with exactly one
`round-outcome:` reason on stderr naming the first violation and nothing
written or printed · 1 internal.

**Open decisions on both launch paths (#3450).** A clean round's open decisions
are classified, asked and recorded by one rule set on both launch paths, the one
`development/skills/resolve-issue/reference/chain-steps/round-handoff.md`
states: only `intent` and `gap` are put to a human, an `implementation` entry
takes its recommendation, and a clean `CONVERGED` round whose decisions are
answered goes on to the PR. An unattended root in session asks nothing: it
stops with no PR and its checkpoint (#2920) intact. The open decisions of a
round whose result is not clean are never asked.

## The telemetry/v1 contract (#740)

Two telemetry streams predate this contract — review-loop (#566) and
refine-issue (#579/#735) — and both were built by **copy-adaptation**: the same
sink convention, near-identical envelope fields, duplicated zsh/jq scaffolding,
and no shared definition. Every further stream would have copied again and
drifted further, while the declared consumers are all three of a human glancing
at one repo, a separate cross-repo reporting repo running Grafana, and the
plugin self-improvement loop. `telemetry/v1` is the versioned contract that
stops the drift. Design spec:
`docs/superpowers/specs/2026-07-13-pipeline-telemetry-trilogy-design.md`.

**One JSON object per line (JSONL), two kinds, one closed envelope:**

```jsonc
{
  "schema": "telemetry/v1",
  "kind": "run",                           // "run" | "enrichment"
  "run_id": "review-loop-1752403000-8f3a",  // <pipeline>-<epoch>-<4 hex rand>; the join key
  "parent_run_id": null,                   // e.g. a review-loop run inside a resolve-issue run
  "ts": 1752403000,                        // unix seconds
  "repo": "owner/name",                    // remote-derived; basename fallback
  "repo_type": "python",                   // nullable
  "pipeline": "review-loop",               // OPEN identifier [A-Za-z0-9._-]+ — NOT a closed
                                           // enum. Conventional: review-loop | refine-issue |
                                           // resolve-issue | maintenance | approve |
                                           // bootstrap | acceptance | …
  "issue": 123,                            // nullable linkage
  "pr": 456,                               // nullable linkage
  "outcome": "success",                    // success | parked | escalated | failed
  "wall_s": 312,                           // REQUIRED on kind:"run"
  "tokens": null,                          // null, or the tokens object below; never estimated
  "payload": { }                           // pipeline-specific detail, OPEN
}
```

**The envelope is closed; `payload` is open.** Exactly those 14 top-level keys —
an unknown key at the top level is a contract violation, while any keys inside
`payload` are accepted. Everything bespoke (`rounds`, `findings_by_round`,
`objections_*`, `park_type`, `risk_classification`, …) lives in `payload`; the
4-value `outcome` enum stays small precisely so cross-pipeline dashboards can
group on it. Pipeline-specific nuance (e.g. *which* park type) is payload detail,
never a new enum value.

Rules that carry the contract's weight:

- **`wall_s` is a run measure.** It is **required** on `kind: "run"` records; on
  enrichments the key is still present but its value must be **`null`** (the
  envelope is closed — no key is ever omitted). Both sides enforce this: the
  emitter rejects `--wall-s` under `--kind enrichment`, and the validator rejects
  a non-null enrichment `wall_s`. Without that, any consumer summing `wall_s`
  without filtering `kind` would double-count every enriched run.
  **`tokens` is never estimated** — it is `null` unless a caller passes
  `--tokens`, because a withheld figure beats a confidently wrong one.
- **`tokens` is `object | null` (#2720).** The object is the one
  `development/scripts/telemetry/tokens-for-window.zsh` prints (#2719); when it
  prints `null`, the caller omits `--tokens`:

  ```json
  {"source": "transcript", "coverage": "session+subagents",
   "by_model": {"claude-opus-5-5": {"input": 2, "cache_write_5m": 0, "cache_write_1h": 73996,
                                   "cache_read": 30038, "output": 251, "thinking": 16}},
   "total": 104287}
  ```

  It is well-formed when it has exactly the keys `source`, `coverage`,
  `by_model` and `total`. `source` and `coverage` are non-empty strings.
  `by_model` is an object, possibly empty, keyed by model id; each value has
  exactly the keys `input`, `cache_write_5m`, `cache_write_1h`, `cache_read`,
  `output` and `thinking`, each a non-negative integer. **The `total` rule:**
  `total` is a non-negative integer equal to `input + cache_write_5m +
  cache_write_1h + cache_read + output` summed over every model — `thinking` is
  part of `output`, reported and never added again. The emitter takes it as
  `--tokens FILE|-` (a bare number, or `--payload -` with `--tokens -`, is a
  usage error) and refuses a malformed object with exit 2; the validator rejects
  any other `tokens` with exit 1. Both read the one definition,
  `TLM_TOKENS_JQ_DEF` in `telemetry-sink-lib.zsh`, so the emitter never writes a
  record the validator rejects.
- **`run_id` is the join key.** A minted id is
  `<pipeline>-<epoch>-<4 hex rand>`, with the random suffix drawn from
  `/dev/urandom` rather than derived from the timestamp, so two runs stamped the
  same second still get distinct ids. `parent_run_id` links nested runs (a
  review-loop run inside a resolve-issue run).
- **A `kind: "enrichment"` record MUST carry the `run_id` of the run it
  enriches.** Enrichment (epic 3) is event-sourced — never rewrite a line, append
  a record joined on `run_id` — so an enrichment that minted a *fresh* id would
  validate cleanly and still be permanently orphaned. `emit-telemetry.zsh`
  therefore **requires** `--run-id` for `--kind enrichment`; the minted-id default
  applies to `kind: "run"` only.
- **On an enrichment, `outcome` describes the enrichment event itself** — whether
  the downstream facts could be settled — and is **never** a restatement of the
  enriched run's outcome. A consumer computing run outcomes must therefore filter
  `kind: "run"`: counting both kinds would double-count every enriched run *and*
  blend two different meanings into the one field dashboards group on. The same
  rule holds for the other run-shaped fields on an enrichment — `ts` is the
  enrichment's own timestamp, and `wall_s` is `null`. Conventionally `success`
  means the facts were settled and `failed` that the query errored; a run whose
  facts are **not yet settled** gets no enrichment record at all, rather than one
  full of nulls. Because the enrichment pass finds work by looking for runs that
  lack a **`success`** enrichment **of its own `payload.event`**, a `failed` one
  is retryable rather than a
  tombstone — otherwise one transient `gh` error would orphan that run's facts
  permanently. The `payload.event` qualifier is load-bearing once **any stream
  carries more than one enrichment kind**: the retired review-loop
  `suggestion_promotion` enrichment (#995), which an older stream may still
  hold, is also `kind: "enrichment"` on `pipeline: "review-loop"` with
  `outcome: "success"`, so an unqualified "has a success enrichment" test would
  read it as *this run's facts are already settled* and orphan them for good. (The PR-facts pass additionally scopes
  itself to runs carrying a `pr`, which no pipeline sets today — so read the
  collision as the general rule it is, not as a claim about that scoping.)
  `kind` says **that** a record is an enrichment; `payload.event` says **which**
  one — one marker per level, never two copies of the same fact (and never a
  top-level `phase` key: the envelope is closed, so that is a contract
  violation the validator rejects).
- **Every `kind: "enrichment"` record MUST carry a non-empty `payload.event`**
  naming its kind. It is the qualifier the work-finding query above joins on, so
  an enrichment without one is both unfindable by its own pass and invisible to
  every other pass's "already enriched?" test — the orphaning failure the
  qualifier exists to prevent, reached from the emitting side instead of the
  querying one. Conventional values: `pr_outcome` (epic 3's PR-facts pass), and
  `suggestion_promotion` (#995) on older records, which no pass emits any more.
  The **validator does not enforce it**: `payload` is open by design, and
  closing it for one key would make every pipeline's payload the contract's
  business. So it is a rule each emitting pass
  keeps, and each consuming query names its own event rather than matching
  `kind` alone.
- **`pipeline` is an open identifier**, not a closed enum: any
  `[A-Za-z0-9._-]+`. Adding a pipeline needs no schema change and no version
  bump. The values listed above are conventional — the emitter enforces only the
  charset (because `pipeline` seeds the `run_id` format) and the validator only
  that it is a non-empty string.
- **Emission is shared code, not convention.** `development/scripts/telemetry/`
  is the plugin-level shared home: `emit-telemetry.zsh` owns the envelope and the
  sink, `validate-telemetry.zsh` enforces the contract, and both are bats-tested.
  A pipeline supplies only its `payload` — no skill hand-rolls an envelope.
  Skills reference it with the family's established `<skill-base-dir>`
  placeholder — from a skill under `development/skills/<skill>/`, that is
  `<skill-base-dir>/../../scripts/telemetry/emit-telemetry.zsh` (the same
  relative idiom `<skill-base-dir>/../bootstrap/scripts/…` already uses).
- **What the validator actually enforces:** the envelope — the `schema` literal
  (so a future `telemetry/v2` record fails a v1 validator outright rather than
  passing on the fields they share), the exact key set, types, the `kind` and
  `outcome` enums, non-negative-integer numerics, and `wall_s` (required on
  runs, `null` on enrichments). It does **not** check the `run_id` *format* (only
  that it is a non-empty string), so the format above is the emitter's promise
  for minted ids rather than a validated invariant.
- **The validator prints its own key list — `--print-envelope-keys` (#1008).**
  The flag prints the validator's `envelope_keys` definition as a JSON array on
  stdout and exits 0. That array is the **authoritative** key list: a consumer
  reads it from the enforcer instead of copying 14 names into a second place that
  can then drift from the first. The key table in
  `docs/reference/telemetry-grafana-handoff.md`
  and the prose above are the **human** statements of the same list and are
  explicitly **non-authoritative for a test** — a test that hard-codes the 14 names
  is the drift this contract exists to remove. Internally the definition is
  shared: one jq `def` feeds both the query mode and the validating program, so
  the printed list and the enforced list cannot disagree.
  It is a **query mode**: it reads no input (not even stdin) and validates
  nothing, so pairing it with an input operand or `--require-records` is a usage
  error (exit 2) rather than a silent no-op — `… --print-envelope-keys sink.jsonl`
  means to validate that file, and printing keys and exiting 0 over an
  unvalidated stream would be a false green. Repeating the flag is idempotent
  (one array), not additive.
- **The Grafana hand-off artifacts (child (f), #1008)** live at
  `development/scripts/telemetry/grafana/`: `reference-dashboard.json` (a
  committed Grafana export, Loki/LogQL, with the `DS_TELEMETRY` `__inputs`
  indirection so no environment-specific uid is committed) and
  `reference-dashboard.fields.json` — a **manifest mapping panel title → the
  envelope fields that panel's queries reference**. The manifest exists so the
  dashboard cannot rot silently against the envelope, and it is only meaningful
  next to its **field-reference rule**: a field reference inside a LogQL query is
  exactly (1) a JSON-extraction assignment `| json <name>="<name>"`, or (2) the
  left-hand side of a label-filter comparison (`<name> = "…"` / `<name> != "…"`)
  after a `| json` stage — nothing else, which is what lets the test check
  queries without parsing LogQL. `tests/telemetry-grafana-dashboard.bats`
  enforces it in **both** directions (every manifest field is a real envelope key
  per `--print-envelope-keys` *and* appears in its panel's queries; every
  rule-matched reference in a query is manifested), plus a **closure guard** that
  keeps the queries inside the rule's reach. Several of its parts are
  **allowlists**, so the guard fails closed on LogQL nobody anticipated rather
  than only on named offenders. A query must carry at least one `| json` stage
  spelled with a following space — a stage-less query, or one spelled `|json`
  (which the extraction rule cannot see at all, so its identity pairs go
  unextracted while the query still reads those fields), is rejected outright. Every
  **JSON-stage body** must reduce to nothing
  once identity `name="name"` pairs, commas and whitespace are removed and must
  carry at least one (rejecting a bare `| json`, which would auto-extract every
  key so a `sum by (…)` becomes an unmatched reference; LogQL's shorthand
  `| json kind, outcome`; a renaming `| json p="pipeline"`; and a backquoted
  parameter), and every remaining **pipeline stage** must *begin with* a label
  filter the rule matched (rejecting `logfmt`, `unpack`, `unwrap`,
  `line_format`, `pattern`, `regexp` and any future stage unnamed). Further arms
  reach what the stage rule structurally cannot: any surviving comparison
  operator — `=`, `<`, `>` **and `~`**, the last because a negated-regex *line*
  filter `!~ "…"` carries none of the other three; any **label list**
  (`by`/`without`/`on`/`ignoring`/`group_left`/`group_right`) naming a label that
  no identity pair extracts and that is not the `job` stream label; a **stream
  selector** matching on anything but `job` (the `{…}` is stripped before the
  other arms, so a matcher on a promoted envelope label would otherwise be
  invisible); and `label_replace` / `label_join`, which name a label in a plain
  function argument. It is one `guard_expr` predicate that
  the query tests and the probes both **call**, with every arm pinned by at least
  one probe — enforced by a **mutation harness** that neutralises each
  `# ARM:<name>` rejection in turn and requires the probe suite to fail, so an
  arm added without a probe reddens immediately rather than silently widening
  the hole. (Building it also proved one arm dead, and removed it.)
  **It is a checked approximation of LogQL, not a parser** — each escape
  was found by review and closed deliberately, and the allowlist arms generalise
  past the named shapes, but a novel construct could still slip through. So the
  reverse direction is **strong, not total**: a green suite means "no known
  escape", and the manifest remains a human's to own when a query changes.
  Changing the envelope
  means changing these two files with it; the human-facing statement is
  `docs/reference/telemetry-grafana-handoff.md`, which also carries the one
  consumer-side precondition the queries cannot express — the scrape config must
  promote each record's `ts` onto the Loki entry timestamp, or `count_over_time`
  charts ingest time.
- **Nothing lands on a rejected record.** Every validation failure in the emitter
  exits non-zero *before* the append, so a malformed record never reaches a sink.
  The record is also written to stdout *before* the append, so a downstream pipe
  closing early can't leave a record in the sink behind a non-zero exit.
- **A record-less stream is vacuously valid** — "every line is valid" over zero
  records. That is the right answer for *is this data conformant?* and the wrong
  one for *did my pipeline emit anything?*, so a caller asserting that emission
  happened passes `--require-records`, which turns it into a failure. Blank and
  whitespace-only lines are not records, so a file of blanks fails it too.
- **Sink precedence:** `--telemetry-file` > `--telemetry-dir` > the user-level
  default `$HOME/.claude/telemetry/<repo-slug>.jsonl` (#1972). The default is
  the cross-repo layout below, rooted in one directory beside Claude Code's own
  transcripts and **outside every checkout**: removing a worktree or deleting a
  clone can never take a record with it, and every worktree and clone of one
  repo lands in **one** file, keyed by the slug of the resolved `repo`. Within
  that file the `pipeline` and `kind` fields discriminate. `--repo-dir` decides
  the **identity only** — never which file is written. (Before #1972 the default
  was `<repo-dir>/.claude/telemetry/telemetry.jsonl`, and callers passed
  `git rev-parse --show-toplevel`, which inside a worktree is the worktree — so
  a worktree's records died with it.)
- **Identity, slug and lock live in one place:** `telemetry-sink-lib.zsh`,
  sourced by the emitter, the rollup and `collect-telemetry.zsh`, so the file a
  record is written to and the repo a rollup means can never disagree.
  - When `origin` is missing or a local path, the identity falls back to the
    basename of the **main checkout** — the parent of
    `git rev-parse --git-common-dir` — never a linked worktree's own top level,
    so every worktree of a remote-less repo shares one file too.
  - **Every append holds an exclusive `zsystem flock`** on the sink file
    (zsh's `zsh/system` module — macOS ships no `flock(1)`), waiting at most
    10 s. Several sessions append at once and a review-loop record (3–5 KB) is
    past the size an `O_APPEND` write is guaranteed to stay whole. A lock not
    acquired in time is exit 3, and nothing is appended. A reader that needs
    whole files takes a shared lock on the same file.
  - **`collect-telemetry.zsh ROOT…`** salvages the pre-#1972 in-repo sinks. For
    each checkout root it sweeps `.claude/telemetry/*.jsonl` there and in every
    linked worktree `git worktree list --porcelain` names (a second clone is
    passed as another root), and **copies** — never moves — every
    `telemetry/v1` line, verbatim, into the user-level file of the record's own
    `repo`, under the same lock. It skips v0 and malformed lines and any record
    whose `(run_id, kind, ts, payload.event)` is already in the destination, so
    a second run appends nothing, and it prints `copied N, duplicate N,
    skipped N`. Exit 2 is a missing or non-directory root, checked before
    anything is written; exit 3 an environment failure.
- **Cross-repo sink mode (child (d), #1006):** `--telemetry-dir DIR` appends to
  `DIR/<repo-slug>.jsonl`, so many repos emit into one directory that a
  cross-repo reporting stack globs as `*.jsonl` without any of them clobbering
  the others. The mode is filesystem-only: JSONL on a path, never a network
  transport. It is named for the axis it shares — *one directory, many repos* —
  to keep it distinct from "the shared sink" below, which is the opposite axis:
  *one file, many pipelines, within a repo*.
  - The **slug is derived from the resolved `repo`**, so a repo always lands in
    the same file: `/` → `-` (`timo-jakob/foo` → `timo-jakob-foo.jsonl`), any
    character outside `[A-Za-z0-9._-]` → `-`, and a **leading** `.` or `-` → `_`.
    (That character mapping is `LC_CTYPE`-dependent for **non-ASCII** input —
    one `-` per character under a multibyte locale, one per *byte* otherwise —
    so the stable-slug promise holds *within* a locale. One more many-to-one
    wrinkle, and one more reason to group by the `repo` field.)
    The surviving set is a *superset* of what GitHub allows in an owner or repo
    name, so the character-class substitution never alters a real slug; beyond
    the `/` mapping, only the final case-fold does. That fold is the last step:
    the result is
    **lowercased**, because GitHub identities are case-insensitive but case-preserving,
    so without folding the same repo reaching us as `Foo/Bar` from a remote and
    `foo/bar` from a caller's `--repo` would split across two files on a
    case-sensitive filesystem. Consumers grouping by the `repo` field should
    compare case-insensitively for the same reason.
  - Sanitizing is not cosmetic: `repo` is only `owner/name` in the normal case —
    the basename fallback yields whatever a directory is called, and `--repo` is
    caller-supplied. Mapping `/` is what keeps a slug from ever being a *path*
    (no record can escape `DIR`); rewriting a leading `.` keeps the file from
    being a dotfile the `*.jsonl` glob silently misses, and a leading `-` from
    being read as an option by every CLI that later touches it.
  - **The mapping is pure but MANY-TO-ONE**, so it is not a per-repo file
    *guarantee*: `a/b-c` and `a-b/c` both slug to `a-b-c.jsonl`, as do the
    basename identities `my repo` and `my-repo`. Colliding repos interleave in
    one append-only file and neither is truncated or misattributed — because
    **the `repo` field itself is never sanitized**, the record keeps the identity
    verbatim and only the filename is normalized. **A consumer groups by the
    `repo` field, never by filename**; the filename partitions the directory
    only enough that no repo's stream is lost.
  - A **relative** `DIR` resolves against the caller's CWD, never `--repo-dir`
    — the two flags are different concepts (an identity source vs a write
    target), and conflating them would silently relocate every record.
  - **Naming the wrong kind of thing to `--telemetry-dir` is a usage error
    (exit 2), not an internal one.** A `--telemetry-dir` that exists and is not
    a directory is caught up front, because it is a caller mistake fixed by
    editing the invocation, exactly like `--repo-dir`. That check runs *before*
    precedence, so it fires even when `--telemetry-file` would have shadowed the
    flag for sink selection — "ignored" means ignored as a **sink**, never
    unvalidated, and a caller forwarding both from config learns about a stale
    value loudly instead of losing the record. **One deliberate edge:** the
    check tests existence *through* symlinks, so a symlink to a real directory
    is accepted, while a **dangling** symlink is not "exists and is not a
    directory" and instead surfaces at `mkdir` time as exit 3. Both sides are
    pinned in the bats suite so the boundary cannot drift unnoticed. Only what the arguments cannot reveal (a bad path
    *component*, permissions, a read-only or full filesystem) is discovered at
    build/append time and stays exit 3 — and those diagnostics now carry the
    underlying OS error, so a 3 says what actually failed. **`--telemetry-file`
    is deliberately not given the symmetric check**: a directory there has
    always exited 3, and tightening a *shipped* flag's exit contract is an
    incompatible change that belongs in its own release, not as a passenger on
    an additive one.
  - `DIR` is created if absent (missing parents included). An uncreatable or
    unappendable sink is an internal error (exit 3) with **nothing appended to
    any sink** (the record still reaches stdout, per the stdout-first rule
    above) and **no fallback to the user-level default** — a caller that asked
    for `DIR` must never have its records land somewhere it isn't looking.
  - **Which pipelines forward `--telemetry-dir` — stated here, once.**
    `/development:resolve-issue <N> --telemetry-dir DIR` (or
    `--telemetry-file PATH`) passes the flag to the emitter for its own story
    record **and** to every `resolve-story-loop.zsh` invocation of the run,
    which forwards it for each loop record — so one run's records all land in
    `DIR/<repo-slug>.jsonl` (#1226); an **epic** target forwards it too, to its
    own epic record and to every child run it starts (#1227).
    `/development:maintenance` (#1228) and `/development:bootstrap` (#1229)
    forward both flags for their one record each, under the conventions in
    *Per-pipeline telemetry instrumentation* below. The acceptance collector,
    `collect-acceptance-telemetry.zsh` (#1230), takes both flags directly and
    resolves them to one sink file for every record it emits (*Acceptance
    telemetry*, below); so does the approver collector,
    `collect-approver-telemetry.zsh` (#1231, *Approver telemetry*, below).
    **refine-issue does not**:
    its Step 7 passes no sink flag at all, so its records always land in the
    user-level default, and that gap stays open — read an empty shared
    directory after a refine-issue run as that gap, not as a broken emitter.
    An empty shared directory after any pipeline that forwards the flag is a
    failed emit, to be investigated as one.
- **Legacy records** (the pre-contract per-pipeline files, which carry no
  `schema` key) are handled by a v0→v1 adapter in child (e)'s rollup
  (`rollup-telemetry.zsh`, below) — **no file migration is performed**, so the
  old files stay readable where they lie.
  - **The shared `--telemetry-dir` directory is `telemetry/v1`-only.** Legacy
    records stay in their per-repo locations and are never promoted into it, so
    every line in that directory carries a `schema` key. A cross-repo consumer
    therefore needs **no** missing-`schema` tolerance and no version sniffing —
    which is why child (f)'s reference dashboard (#1008) references `schema` in
    no query at all. The user-level default directory has the same property,
    since `collect-telemetry.zsh` skips v0 lines; a pre-contract file stays in
    the checkout it was written in, readable through an explicit operand.
- **Versioning:** a breaking envelope change bumps to `telemetry/v2`; `payload`
  evolution is per-pipeline and non-breaking by definition — with **one named
  exception**: `payload.rounds` is a shared reporting key the rollup below
  joins on, so renaming or nesting it silently withholds that pipeline's
  `mean rounds` (see "Telemetry rollup").

**Both pre-existing streams are now retrofitted** — review-loop as child (b),
issue #1004, and refine-issue as child (c), issue #1005. Each emits
`telemetry/v1` through `emit-telemetry.zsh` into the repo's shared sink
(since #1972 the user-level `~/.claude/telemetry/<repo-slug>.jsonl`), with its
bespoke fields inside `payload` and its own run endings narrowed onto the
4-value `outcome` enum — see the two sections below. Neither builder carries an
envelope key any more; both are payload builders. **No file migration is
performed**: records written before a stream's retrofit stay where and as they
are (`review-loop.jsonl`, `refine-issue.jsonl`), and child (e)'s rollup reads
them through a v0→v1 adapter.

## Per-pipeline telemetry instrumentation (#1226)

`telemetry/v1` fixes the record; these conventions fix how a **pipeline** is
instrumented to emit one. They were written down with the first new
instrumentation on the contract — resolve-issue's story mode (#1226, epic 2
child (a), epic #741) — so every later child of that epic ((b)–(f): epic mode,
maintenance, bootstrap, acceptance, approver) is held to one shape rather than
to whatever the previous copy happened to do. Copy-adaptation without a shared
pattern is exactly the drift the contract exists to stop.

1. **A payload builder, sited with the skill and named for the stream.** It
   lives in the pipeline skill's own `scripts/` as
   `build-<stream>-telemetry-record.zsh` — `build-story-telemetry-record.zsh`
   for resolve-issue's story mode, beside the review loop's
   `build-telemetry-record.zsh`, which keeps its name. It is a **payload**
   builder: it emits no envelope key, and it owns the stream's outcome
   mapping behind `--print-outcome`, so the mapping is tested code rather than
   skill prose.
2. **The builder is pure.** State in (`--state FILE|-`), payload out. It reads
   no clock, no git and no network. It exits 2 on a usage error and 1 on a state
   that cannot become a payload — including one whose facts contradict its
   outcome, which it refuses rather than files under the wrong outcome. So every
   branch is bats-testable without running the pipeline.
3. **Sink flags ride in the invocation and are re-passed to every nested
   invocation.** A skill takes `--telemetry-file PATH` / `--telemetry-dir DIR`
   in `$ARGUMENTS`, in any position — never an environment variable, never
   config, following `/development:maintenance`'s Phase 0 precedent. It forwards
   them to its own emit **and** to every nested pipeline invocation that emits:
   the first, each resume, each sub-loop. A nested invocation that lost them
   writes to a different sink, and the emitter exits 0 either way. Sink
   precedence is the emitter's, never re-implemented.
4. **`run_id` is pre-minted; `parent_run_id` is threaded.** A pipeline that
   nests others mints its own `run_id` at its start, in the emitter's format
   (`<pipeline>-<start ts>-<4 hex>`), before any nested run exists. It passes
   that id to every nested invocation as `--parent-run-id`, and to its own final
   emit as `--run-id` with `--ts` = the same start stamp. It also lists the
   nested records' ids in its own payload, so the join works from either end.
   A nested pipeline records the ids it emitted in a work-dir **ledger** that
   survives its own resumes, rather than in a single overwritten sidecar.
5. **Outcome mapping is disciplined, and a stop before the pipeline's first
   real step emits nothing.** Each named ending maps onto the 4-value `outcome`,
   with `failed` as the catch-all for everything unnamed. A pipeline that stops
   before its first real step emits **no** record: an empty invocation, a usage
   error, or a target that was never actionable. `outcome` has no value that
   honestly means "there was nothing to do", and counting such stops would skew
   the park and failure rates. Where that line falls is each pipeline's to state
   (resolve-issue: Step 0a).
6. **Telemetry is never fatal.** Any telemetry failure — an absent or failing
   emitter, a builder that refuses the state, a sink the emitter rejects —
   costs the record and prints one advisory line. It never changes the
   pipeline's exit, verdict or report. The emitter appends nothing on a
   non-zero exit, so no partial record reaches a sink.
7. **`tokens` stays `null`.** Never estimated (the contract's reliability rule).
8. **A multi-ending run folds its outcome, worst state wins (#1228).** When one
   run reaches several endings at once — some parts merged, one escalated,
   one target parked — each part *contributes* an outcome from a table the
   pipeline states, and the record's single `outcome` is the worst
   contribution over the precedence `failed` > `escalated` > `parked` >
   `success`. A run with no contributions is `success`. The tables are the
   pipeline's to state; the precedence is not, and the fold lives behind the
   builder's `--print-outcome`, never in skill prose. Without it, a run that
   matches two rows gets whichever outcome the implementer read first, and both
   are legal enum members, so nothing downstream would catch the difference.
   Maintenance is the first adopter (*Maintenance telemetry*, below); the next
   multi-ending pipeline adopts this fold rather than inventing its own.

## Telemetry rollup (#1007)

A human wanting "how is this repo's pipeline doing?" should not need Grafana
(that's child (f), #1008, for the separate cross-repo reporting repo). Child
(e)'s `development/scripts/telemetry/rollup-telemetry.zsh` gives that in one
command, with zero infrastructure, over any `telemetry/v1` stream — a `FILE`,
the (d) #1006 shared `DIR` of `<repo-slug>.jsonl` files, or `-` for stdin — and,
built in, over the two pre-contract legacy files (`review-loop.jsonl`,
`refine-issue.jsonl`) via a v0→v1 adapter. No file migration is ever performed;
the legacy files stay exactly where they lie.

```text
rollup-telemetry.zsh [FILE|DIR|-] [--repo OWNER/NAME] [--pipeline NAME] [--json] [-h|--help]
```

With no operand it reads the user-level default directory (#1972) — every
plain-file `*.jsonl` directly in `$HOME/.claude/telemetry/` — **filtered to the
current repo**: an implicit `--repo` equal to the identity the emitter derives
from the caller's current directory (the shared `tlm_derive_repo`), so one call
shows every run of this repo, from every worktree and clone, and no other
repo's. It groups by the `repo` **field**, never by filename, because the slug
mapping is many-to-one. An explicit `--repo` overrides the implicit one. The
records of other repos are excluded and counted on stderr (`note: excluded N
record(s) of other repos`), beside the unknown-repo note below; outside a git
work tree there is no current repo, so no filter applies and stderr says so. The
cwd-relative `.claude/telemetry/` is never read this way: a legacy in-repo sink
— v0 records included, through the unchanged adapter — is read by naming it as a
`FILE` or `DIR` operand. A missing directory is silently an empty stream, since
naming no path is not a claim that one exists; an
**explicit** `FILE`/`DIR` operand that is missing or unreadable, by contrast, is
a usage error (exit 2) — naming a path *is* such a claim, including an
explicit empty string. A `DIR` reads every plain-file `*.jsonl` directly inside
it (non-recursive; a directory or dangling symlink named `*.jsonl` is ignored,
while a symlink *to* a regular `*.jsonl` is followed and read) and ignores
everything else. `--` ends option parsing, so a stream file whose name begins
with `-` can still be named.

Reports, per pipeline: run count, outcome mix (`success`/`parked`/`escalated`/
`failed`), mean rounds, mean `wall_s`, escalation rate. **Any measure whose
divisor is zero is withheld, never guessed** — `-` in the text report, `null`
(key still present) under `--json` — applied identically to all three derived
measures. **`mean rounds` and `mean wall_s` are both deliberately PER-RECORD
means, not per-loop:** an extended review-loop run's consecutive terminal
records overlap in both span *and* rounds (see "Review-loop telemetry" below —
an escalate-then-converge loop contributes both its escalation's round count
and its later convergence's), and grouping them back into one loop is out of
scope for this thin rollup — ARCHITECTURE.md's per-loop `jq` recipes already
cover that case; averaging `rounds` over all of a pipeline's records is a
different number from any single loop's round count.

`--json` emits a bare array of per-pipeline objects — `unknown` is just another
entry, and there is **no** cross-pipeline totals object anywhere:

```json
[{"pipeline":"review-loop","run_count":2,
  "outcome_mix":{"success":1,"parked":0,"escalated":1,"failed":0},
  "mean_rounds":5,"mean_wall_s":4132,"escalation_rate":0.5}]
```

**`--repo` and `--pipeline` are filters, never grouping dimensions** — the
per-pipeline object above carries no `repo` key at all; `repo` only narrows
which records count. `--pipeline NAME` always reports exactly one section for
`NAME`, even when it matches nothing (zero-filled, every measure withheld) —
distinguishing "I looked, there's genuinely none" from a silently empty report
— unless **no run records remain once `--repo` has been applied** (emptiness is
judged *after* `--repo` and *before* this filter), which is the "no records"
case below rather than a synthesized zero section.

**v0 (legacy) attribution**, since a pre-contract record carries no `schema`,
no `pipeline`, and no `repo` key at all:

- **pipeline** — filename first (`review-loop.jsonl` → `review-loop`,
  `refine-issue.jsonl` → `refine-issue`), else shape-sniff (a record with both
  `status` and `findings_by_round` → `review-loop`; a record with
  `objections_raised` → `refine-issue`), else `unknown`.
- **outcome** — narrowed according to the *attributed* pipeline (mirroring the
  (b)/(c) retrofits' own narrowing exactly), never by re-sniffing the shape a
  second time: for `review-loop`, its `status` —
  `CONVERGED`/`CONVERGED_WITH_RESIDUE`/`SKIPPED` →
  `success`, every `ESCALATE_*`/`BUDGET_EXHAUSTED` → `escalated`, `ERROR` →
  `failed`; for `refine-issue`, its `outcome` — `refined-ready` → `success`,
  `parked` → `parked`; anything else (including an `unknown`-pipeline record,
  or a filename-attributed record whose own `status`/`outcome` field — the one
  its attributed pipeline narrows on — is itself missing or unrecognized) →
  `failed`, the same never-a-guess catch-all the retrofits use. (A
  filename-attributed record that merely lacks the shape-sniff fields — e.g. a
  `review-loop.jsonl` record with `status` but no `findings_by_round` — still
  narrows normally: attribution never re-derives itself from the shape a
  second time.)
- **repo** — always `unknown` (no legacy record ever carried one). An
  unfiltered run counts `unknown`-repo records normally; `--repo X` **excludes**
  them (they are not `X`) and the report prints an explicit note to **stderr**
  naming how many were excluded — never a silent drop, in both text and
  `--json` mode. `--repo` matches **case-insensitively** (GitHub identities are
  case-insensitive but case-preserving; see the emitter's `--telemetry-dir`
  slug rules above for why the same repo can reach the sink under more than one
  casing). **`--repo unknown` is the one exception**: it *selects* the
  unknown bucket rather than excluding it, so nothing is reported excluded in
  that case (reporting a bucket as simultaneously counted and excluded would be
  self-contradictory).
- `kind: "enrichment"` records (v1 only — no legacy record is ever one) are
  excluded from every count; so is any other off-enum `kind` (excluded rather
  than coerced — the opposite policy from `outcome`, which is coerced and kept
  as `failed`). That includes an explicit `null` or `false` `kind`: only a
  genuinely **absent** `kind` key defaults to `run`. A record declaring a
  `schema` other than
  `"telemetry/v1"` (a future `telemetry/v2`+) is likewise excluded entirely
  rather than read through this v1-shaped path — only the *absence* of a
  `schema` key means legacy v0.

**Off-contract field types never crash the rollup.** A `kind` outside `run`/
`enrichment`, an `outcome` outside the 4-value enum, a non-numeric
`wall_s`/`rounds`, or a non-object `payload` is handled defensively — an
off-enum `kind` is *excluded* (treated as not-a-run), an off-enum `outcome` is
*coerced* to `failed`, a bad numeric is *withheld* as `null` — rather than
raising a `jq` type error that would abort the whole run over one bad record.
The **absent**-key defaults are deliberately different from the off-enum ones,
so the two must not be conflated: an absent `kind` defaults to `run` and *is*
counted (only a **present** off-enum `kind` is excluded), while an absent,
`null`, non-string or empty-string `repo`/`pipeline` falls into the
corresponding `unknown` bucket — which is why the `unknown` **repo** bucket is
not legacy-only: a `telemetry/v1` record with `repo: null` lands there too, and
`--repo X` excludes it with the same stderr note. `outcome` is the one field
where the two rules coincide: absent *and* off-enum both give `failed`.

**`mean rounds` reads exactly one payload key: `payload.rounds`** (top-level
`rounds` on legacy v0 records). This is the one place the otherwise-open
`payload` carries a **shared cross-pipeline reporting key** — so renaming or
nesting it in a pipeline's payload, which the "payload evolution is
non-breaking by definition" rule would otherwise bless, silently turns that
pipeline's `mean rounds` into a withheld `-`/`null` rather than erroring. A
pipeline that has no round concept simply never carries the key and gets the
withheld value, which is the correct answer for it.

**An empty stream exits 0 and prints an explicit `no records` line** (`[]`
under `--json`) rather than a misleading table of zeros — and so does a stream
a `--repo` filter emptied out entirely: emptiness is judged **after** `--repo`
and **before** `--pipeline`, so `--repo` removing every record wins over any
`--pipeline` synthesized section. `--pipeline NAME`, by contrast, reports its
own synthesized zero-filled section (above) when run records survive `--repo`
(or no `--repo` was given) and `--pipeline` alone matches none of them — the
"no records" case is reserved for a stream with **no run records left once
`--repo` has been applied**, whether that is because the stream held none at
all, because everything it held is excluded before any filter runs
(enrichments, off-enum `kind`s, non-`telemetry/v1` schemas, malformed lines),
or because `--repo` excluded the rest. A malformed or
non-object line is skipped with a warning to **stderr** naming its source and
line number; the rest of the stream is still reported, and the exit stays 0.
Exit codes follow the shared taxonomy `emit-telemetry.zsh`/`validate-telemetry.zsh`
already use: 0 success, 2 usage (bad flag, missing value, more than one
operand, an explicit operand — including an empty string — that doesn't exist
or isn't readable), 3 internal (`jq` missing, a scratch-file or read failure
while streaming, or a failure in the aggregation pass). See
`docs/how-to/read-pipeline-telemetry.md` for the user-facing walkthrough.

## Review-loop telemetry (#566)

Raising autonomy safely needs evidence, so the loop appends **one `telemetry/v1`
record per terminal exit — never per round; an extended loop (escalate → grant
→ `--resume`) therefore emits one record per escalation, plus a final one only
if it later reaches a different terminal status (a run whose human declines the
grant ends ON its last escalation, so that escalation is its final record, not
an extra one)** to the emitter's default sink — since #1972 the user-level
`~/.claude/telemetry/<repo-slug>.jsonl`, outside every checkout — or to an
explicit `--telemetry-file` or `--telemetry-dir` (#1226), forwarded to the
emitter with its precedence. (An in-repo `.claude/telemetry/` — a pre-#1972
sink, or an explicit directory there — stays git-ignored: the bootstrap
gitignore fragments for every language carry it.) Emission is
**best-effort**: it is skipped when `--repo` is not an existing directory (only
reachable via the `--no-review` fast path, which short-circuits before the
`--repo` checks) and when the payload build fails, and any emitter error is
swallowed — a telemetry failure drops the record, never the run. It is never appended
on the non-terminal `AWAITING_FIX`
(#971) or the `STALE_FINDINGS` refusal (#974) — both resume the same loop, so a
record there would double-count it. A step-mode loop spans several invocations,
and each terminal record spans from the loop's logical start (`.t0`) — in step
mode the conductor's `--t0`, captured before round 1's panel ran (#1976);
otherwise the first invocation's own clock — so consecutive records of one
extended loop (escalate → grant → `--resume`) overlap and their `wall_s` must
not be summed — count records, but derive per-loop
timing from the last record only. **The v1 envelope carries no ordering key for
that "last"**: both records share the same `ts` (the loop passes `.t0`), the
minted `run_id`'s suffix is random rather than monotonic, and `parent_run_id`
names the enclosing resolve-issue run (below), which both records share — it
tells nothing about their order. So the tiebreaker within a `(repo, issue, ts)` group is the **largest
`wall_s`** — each record spans from the same logical start, so the longest span
is the latest. Do not rely on physical file order: the sink is shared with every
other pipeline now, which makes it a much weaker implicit key than the old
per-pipeline file.

**The envelope is the shared emitter's, the payload is the loop's** (#1004). The
loop calls `emit-telemetry.zsh` with `--pipeline review-loop`, the `--issue`,
the status JSON's `repo_type`, `--ts` (the loop's logical start) and `--wall-s`
— which is **required and always a number** here, never the old nullable field —
and lets the emitter derive `repo`, mint the `run_id`, and resolve the sink.
Under a resolve-issue run (#1226) it also forwards `--parent-run-id` — the run's
pre-minted id — and the run's `--telemetry-dir`, and appends each emitted
`run_id` to the `<work-dir>/.telemetry-run-ids` **ledger**. The ledger is
cleared on a fresh start and appended on every emission, so an extended loop
keeps its escalation's id beside its final one. The single-id
`.telemetry-run-id` sidecar below still names only the latest. An in-repo
`--telemetry-dir` joins the loop-internal exclusion that `--telemetry-file`
already had: a `.jsonl` file **directly** inside the directory — the emitter's
own write pattern — is dropped from the review scope, the fix-touched set and
the scoped findings, and only while the directory is the effective sink. The
loop's own `status` narrows onto the contract's 4-value `outcome` enum:
`CONVERGED` and `SKIPPED` → `success`, every `ESCALATE_*` and
`BUDGET_EXHAUSTED` → `escalated`, `ERROR` → `failed`. Nothing is lost, because
the exact status stays in the payload; the catch-all is `failed` rather than a
guess, so a status added later is never silently counted a success. The loop
has no arm for `CONVERGED_WITH_RESIDUE` (#1435) since #2580 retired it, but the
legacy attribution above still names it, so a historical record carrying it is
read as the success it was.

`build-telemetry-record.zsh` builds that **payload** deterministically from the
loop's status JSON — it is a payload builder, not a record builder, and carries
**no** envelope key (a `--issue` / `--ts` / `--wall-s` flag is a usage error
there now). The payload holds `status`, `escalation`
(the escalation type on `ESCALATE_*` / `BUDGET_EXHAUSTED`, and `null` on
**every other** status — `CONVERGED`, `SKIPPED`, `ERROR`, and anything added
later; so a `null` here means "not an escalation", **not** "succeeded", and the
`escalation` breakdown's null bucket silently contains failed `ERROR` runs —
read `outcome` when you want success/failure), `rounds`, `max_rounds`,
`grants` (#2576: `{human, automatic}` counts copied from the status JSON, so
automatic grants are told apart from human ones), `grant_log` (#3541: one
`{source, round, rung}` per grant, copied from the status JSON, so each grant's
source and the round it was recorded in are counted, and a rung-bought grant
names its rung; `[]` when the status has none), `auto_guided_retry` (#3076:
copied from the status JSON, `false` when it has none; `true` on every record
emitted after the run's self-guided retry, so that record's `outcome` is the
retry's outcome), `drafted_grants` (#3731: copied from the status JSON, `0`
when it has none: the grants the run took on the reviewers' drafted fixes, so
the share of stops avoided is counted), `possible_false_trip_auto_continues`,
`findings_by_round`,
`gate_by_round`, `step_wall_s_by_round`, `skipped_dimensions_by_round`,
`convergence_assessment`, `guidance_rung`, and `fixed`
(blockers found and cleared) vs `waived` (distinct Low items logged: since
the #3169 Low filter only the `decides:` and `follow-up:` lanes and risk-demoted
items, #3170).
`gate_by_round` (#1973) is `[{round, gate}]`, read from the status JSON's
`history[]`: each round's gate record (`{scope, attested, wall_s, slowest, jobs}`,
or `null`), described under *Per-round gate telemetry*. It is a separate field
rather than a key on each `findings_by_round` entry, so the findings lockstep
below is untouched, and the two join on `round`.
`step_wall_s_by_round` (#2197) is `[{round, step_wall_s}]`, read from the same
`history[]` lines: each round's `{panel, decide, risk, fix}` seconds, described
under *Per-round step telemetry*, and `null` for a history line that predates
the key. It is separate from `findings_by_round` for the same reason, and joins
it on `round`.
`skipped_dimensions_by_round` (#2009) is `[{round, skipped_dimensions,
skip_reasons}]`, read from the same `history[]` lines: the dimensions that
round's plan offered to leave out — the plan's `skippable_dimensions` less any
dimension the round's carry forced back in — `[]` for a round that offered
nothing, and `null` for a history line that predates the key. `skip_reasons`
(#3311) is the plan's `dimension_reasons` for that round, with every dimension
the carry forced back in named `carried`; `{}` when the plan named none, and
`null` for a history line that predates the key. It is the plan's offer, not
what the panel ran: until #2925 part 3b the panel honoured only a `contract`
entry from it, and it left `manifest_bump` out of every delta round whose carry
did not hold it, whatever the entry or its reason said, `touched` included. It
joins the
findings on `round`.
`possible_false_trip_auto_continues` (#1498) is copied from the status JSON with
the same always-present reading stated there.
`guidance_rung` (#3613) is `{rung, rung_1_round, rung_2_round, by_round}`, the
output of `guidance-rung.zsh --status` on the same status JSON, embedded as it
prints it so no second derivation exists. It reads the blocker series
`convergence_assessment.blocking_by_round` holds. A **reopen** is a round with
one or more blockers directly after a round with none; a **non-falling step** is
a round whose blocking count is at or above the previous round's, when the
previous round's was above zero. Rung 1 is reached on the first reopen, rung 2
on the second reopen or the first non-falling step, and rung 0 is neither. A
rung, once reached, holds for the rest of the run, and so does every rung below
it, so `rung_1_round` is never later than `rung_2_round`. `rung` is the rung in
force after the last round, `rung_1_round` and `rung_2_round` the round each
was reached in (`null` when it was not), and `by_round` is `[{round, rung}]`,
the rung in force per round, joining the findings on `round`. A round's number
is its changelist's `round`, else its position. A run with fewer than two
rounds is rung 0, and one with no round has an empty `by_round`. Nothing acts on
the rung yet. The script exits 2 on a bad `--status` operand and 1 when the
status JSON cannot be read; the builder then exits 1 rather than emit a payload
without its rung.
The payload carries no `promotion_phase` and no per-round `promoted` count
since #3132, and a status JSON that still holds `promotion_phase` builds the
same payload as one without it. A record emitted before #3132 may carry both
keys, and no recipe below reads them. Each `findings_by_round` entry
(#969) carries the `round` number it describes (the key every per-round join
uses), numbered as `guidance_rung` numbers a round: its changelist's `round`,
else its position (#3625), so the two join on every round, plus `by_severity` in the **user-facing vocabulary** —
`Critical` / `Warning` / `Suggestion`, the same words the human reads in
`progress.md` and the escalation (internally `Warning` = priority High,
`Suggestion` = the Low bucket, which since #3169 holds only the `decides:` and
`follow-up:` lanes plus risk-demoted items, so it is `0` for a round with none of
them and the key stays, #3170) — plus `by_dimension`,
`by_class` (#1435 — the residue class histogram
`{new_defect, incomplete_propagation, under_assertion}`, i.e. whether the round
found fresh problems or re-read the last fix pass's own edits; `null`, **not**
zeros, on a changelist whose `blocking[]` is not fully `class`-stamped, detected
as the sibling fields are with `[$blk[] | has("class")] | all`), the
per-round `new` / `carried` / `fixed_from_prev` counts, and `false_trips` (#983 — the
count of identity-cleared auto-continued false trips that round, `null` on a
pre-#983 changelist that could not compute it), recorded for **every** round
including the `AWAITING_FIX` ones (`new`/`carried` are `null` only on
stamp-less rounds — the #913 per-item stamp is absent — while
`fixed_from_prev` is additionally `null` on round 1, which has no prior
round; an honest gap, never a confident wrong number). The record also
carries a per-loop `convergence_assessment` (#969) —
the machine-readable form of the read the grant prompt shows the human:
`blocking_by_round` (the series), `trend`
(`improving` / `flat` / `regressing`, `null` on a single round),
`blockers_moving`, `carried_final`, and `possible_false_trips` (carried
blockers whose #913 match is flagged as a probable line-proximity artifact).
The append is never fatal — a
telemetry failure can't break the loop's exit.

The three headline metrics come straight off the file with `jq`. The sink is
**shared** now, so every query first narrows to `kind == "run"` **and** the
pipeline — the `kind` half is not optional: an enrichment's `outcome` describes
the enrichment event, not the run, so counting both blends two meanings into the
one field and double-counts every enriched run. The loop's own detail then sits
one level down under `.payload`. Each metric guards its own divisor, so a
record-less stream yields `null` rather than a division error:

```bash
S=~/.claude/telemetry/timo-jakob-timos-claude-code-plugins.jsonl   # the repo's slug file (#1972)
RL='[.[] | select(.kind == "run" and .pipeline == "review-loop")]'
# terminal-record convergence rate — the share of NON-SKIPPED review-loop
# records that converged (failed ERROR runs stay in the denominator). NOT a first-pass rate: an extended loop (escalate → grant →
# --resume) emits a record per terminal exit, so its post-grant CONVERGED
# counts here too. SKIPPED (--no-review) records reviewed nothing, so the
# expression drops them from the denominator. Read the figure as per-record,
# not per-loop.
# BOTH PR-opening terminals count as convergence (#1435). Residue is a
# convergence, not an exception — the loop maps it to outcome: "success", and
# counting only `CONVERGED` would leave residue records in the denominator and
# out of the numerator, reporting every residue run as a failure to converge.
jq -s "$RL"' | map(select(.payload.status != "SKIPPED"))
  | if length == 0 then null else ([.[] | select(.payload.status == "CONVERGED" or .payload.status == "CONVERGED_WITH_RESIDUE")] | length) / length end' "$S"
# mean rounds to converge — BOTH PR-opening terminals (#1435), because the
# question is "how many rounds did it take to reach a PR", and a residue run
# reached one. (Like wall_s, the rounds of consecutive records of one extended
# loop overlap, so never average over all.)
jq -s "$RL"' | [.[] | select(.payload.status == "CONVERGED" or .payload.status == "CONVERGED_WITH_RESIDUE")]
  | if length == 0 then null else (map(.payload.rounds) | add) / length end' "$S"
# escalation breakdown (the null bucket is every non-escalation status —
# CONVERGED, CONVERGED_WITH_RESIDUE (#1435), SKIPPED and ERROR alike; see the
# payload note above)
jq -s "$RL"' | group_by(.payload.escalation) | map({(.[0].payload.escalation | tostring): length}) | add' "$S"
```

A true **first-pass** rate needs per-loop grouping, which the v1 envelope does
not key directly — group by `(repo, issue, ts)` (which groups one loop
**whenever the work-dir's `.t0` survives** — a deleted or malformed `.t0` makes
a resumed invocation fall back to its own start, splitting the loop into two
groups), then take each group's
**smallest `wall_s`**: every record of one loop spans from the same `.t0`, so
the smallest span is the loop's **first** terminal exit, and the loop converged
first-pass exactly when that record is `CONVERGED` **or
`CONVERGED_WITH_RESIDUE`** (#1435 — both open a PR without a human seeing an
escalation, which is what first-pass means). Note this is the **opposite
end** of the group from the ordering rule above: largest `wall_s` is the
*final* outcome (and the per-loop timing), smallest is the *first-pass* one.
Taking the largest here would count every escalate → grant → converge loop as a
first-pass success — precisely what the metric must exclude.

```bash
jq -s "$RL"' | map(select(.payload.status != "SKIPPED"))
  | group_by([.repo, .issue, .ts]) | map(min_by(.wall_s))
  | if length == 0 then null else ([.[] | select(.payload.status == "CONVERGED" or .payload.status == "CONVERGED_WITH_RESIDUE")] | length) / length end' "$S"
```

The numerator names **both** PR-opening terminals here for the same reason as
the per-record rate (#1435): first-pass means *the loop opened a PR without a
human seeing an escalation*, and residue is precisely that ending. Counting only
`CONVERGED` would make a first-pass residue run indistinguishable from an
escalation in the one metric whose whole point is whether a human was
interrupted.

The cross-pipeline cut needs no payload at all — that is what the 4-value
`outcome` enum buys — but it still needs the `kind` filter:
`jq -s '[.[] | select(.kind == "run")] | group_by(.outcome) | map({(.[0].outcome): length}) | add' "$S"`.

Records written **before** this retrofit are still `review-loop.jsonl` in the
pre-contract shape (top-level `status` / `rounds`, no `pipeline`); they are not
migrated, and child (e)'s rollup is what reads both.

This is the raw material for the DORA-style dashboard and for deciding future
budgets (tokens, wall-clock) and risk-based review depth.

## Refine-issue telemetry (#579)

`/development:refine-issue` sits on the **same `telemetry/v1` contract** as the
review loop above — retrofitted by child (c), #1005, so neither of the two
pre-existing streams is a copy-adapted one-off any more. Every run appends
**one record** to the shared user-level sink
`~/.claude/telemetry/<repo-slug>.jsonl` (#1972) through `emit-telemetry.zsh`, which owns the
envelope and the sink; `build-refine-telemetry-record.zsh` is reduced to a
**payload builder** and carries no envelope key at all (passing
`--issue`/`--ts`/`--wall-s` to it is now a usage error).

The skill supplies the linkage and lets the emitter derive the rest:
`--pipeline refine-issue`, `--issue`, `--ts` (the run's Step 0 start stamp, so
`ts` means run *start* here exactly as it does on the review-loop stream, not
emission time), and `--wall-s`, which is **required** and always a number here
rather than the old nullable field; `repo` is derived from `--repo-dir`.
One record is emitted per **single-issue flow**, so an epic walk emits one per
child (each with its own stamps), with no parent record and `parent_run_id:
null`. A batched epic walk (#2904) subtracts the time a child waited on others
(its batch's one approval, other children's work): `wall_s` is `now - ts - paused_s`, where `paused_s` is that
wait and a measured `0` on a single-issue run, so that wait is never
counted as refinement work. The run's ending narrows onto the cross-pipeline `outcome` enum —
`refined-ready` → `success`, `parked` → `parked` — via the builder's
`--print-outcome`, so the mapping lives in tested code rather than in the
skill's prose. Nothing is lost: the payload keeps `rounds`,
`objections_raised` / `objections_resolved`, `park_type` — one of
`needs-decision` | `split-recommended` | `deferred`, `null` only on a
`refined-ready` run; which park type it was is pipeline detail, since the
envelope enum is the 4-value cross-pipeline one. That set is enforced by the
skill's Step 7 guard (a park outside it skips the record), **not** by the
payload builder, which passes `payload` through unpoliced by design — and
`risk_classification`. One optional key rides beside those five (#2589):
`size_preflight`, `{verdict, triggers, children_filed}` — `verdict` and
`triggers` copied from the last `story-readiness` verdict's `size` object
(`pass` | `stop` | `skipped`), and `children_filed` the number of child stories
a refinement-time split filed, so the size-stop rate at readiness time can be
set beside the rate at resolve-issue §2. The builder carries it only when the
state has it and refuses one of any other shape; a split filed by
`file-split-children.zsh` is recorded as `parked` / `split-recommended`.
A second optional key (#2588), `auto_refinement` — `{seed_kind, source_issue,
threshold, confidences, accept_score, decision}` — rides only on a record from
the unattended follow-up mode, built by `follow-up-auto-refine.zsh note
--format json`; the builder carries and refuses it by the same rule, so a human
run's payload is unchanged.
resolve-issue's own telemetry builders are unchanged. The emission is **never fatal** — the chain is
wrapped as `{ … } || echo <advisory>`, so a failure is said once in-session and
never changes the run's outcome (the review loop's `|| true` with a visible
note) — and one record is emitted per run at whichever ending it reached
(Step 7) — **except** where the run's own stamps, its decided outcome, its counts, or a
park's type were never measured,
in which case Step 7 **skips** the record rather than fabricate a `wall_s` or a
round count. The stream is deliberately **lossy, never fabricated**: a gap means
"not measured", not "no run".

Records written **before** this retrofit are still `refine-issue.jsonl` in the
pre-contract shape (top-level `ts`/`issue`/`outcome`, no `pipeline`); they are
not migrated, and child (e)'s rollup is what reads both. Together the streams
feed the same self-improvement handoff — where refinement helps (fewer review
rounds later) and where it stalls (parks, unresolved objections).

## Resolve-issue telemetry (#1226)

`/development:resolve-issue` is the family's highest-traffic pipeline. Its
nested review loops emitted from the start (#1004), but nothing recorded the
outer question: did this story reach a PR, park, or escalate? Since #1226 a
**single-issue run that reaches Step 0a** (the dependency precheck) appends
**exactly one** `kind: "run"` record, `pipeline: "resolve-issue"`. It is the
first instrumentation built on the conventions in *Per-pipeline telemetry
instrumentation* above. The procedure is the skill's `reference/telemetry.md`.

**Invocation.** `/development:resolve-issue <issue-number|url>
[--telemetry-file PATH] [--telemetry-dir DIR] [--no-review] [--resume]`, the flags in any
position. `story-telemetry.zsh args` parses them and makes both paths absolute
once, so every later caller names the same file whatever its cwd. The
invocation help is printed and the run stops, with no record, on any of: no
arguments, an unknown flag, a sink flag with no value or a flag-shaped one, a
repeated sink flag, an empty issue reference, or more than one issue reference.
A leading `~` in a sink path is expanded first, since a slash command's
arguments reach the shell unexpanded. `--no-review` is the
skill's own review-loop switch, handed back as `no_review: true`. `--resume`
(#2579) is handed back as `resume: true`: an attended run continues a kept
clean stop from its last round, through the interactive extension, or else
(#2920) the run's last checkpoint. `clean-stop.zsh read` refuses it in mode
`unattended` (exit 4); with no clean stop kept (exit 3) the run reads the
checkpoint instead, and `checkpoint.zsh read` refuses in mode `unattended`
(exit 4), with no checkpoint either (exit 3), and when the remote branch head is
not the checkpoint's SHA (exit 5).

**The automatic grants, attended or not (#2576, #3541).** On `BUDGET_EXHAUSTED`
or `ESCALATE_NO_CONVERGENCE`, an attended run takes the automatic grant exactly
as an unattended one does, before the interactive extension and with no
question asked: a passing convergence verdict buys `record-grant.zsh --add 3
--source automatic`. A failing one whose `rung_grant.eligible` is `true` (it
fails only on `trend`, `stuck` or both, no Critical is open or carried, the
guidance rung in force is 1 or 2 and no ledger line names it, and the critical
line, 2 × the original `--max-rounds`, is not reached) buys `record-grant.zsh
--add 3 --source automatic --rung <rung>`, in either mode. The verdict also
carries `critical_line: {line, ceiling, reached}`. A failing verdict neither
of those buys, nor the self-guided retry below, reads `drafted_grant` (#3731):
eligible when every carried blocker that is not parked has a `suggested_fix`,
no ledger `drafted` line names one of them and the critical line is not
reached, an open or carried Critical included, it buys `record-grant.zsh --add
3 --source automatic --drafted <verdict>` in either mode and posts
`build-escalation.zsh --format drafted-guidance`'s comment, once per carried
blocker. An attended run reaches the
interactive extension only when no grant is taken; at the critical line
its summary says the line is reached and recommends stopping, and a chain
step's escalation payload recommends `stop`.

**The clean stop (#2579).** An unattended run that exits `BUDGET_EXHAUSTED` or
`ESCALATE_NO_CONVERGENCE` and is not granted rounds automatically (#2576: the
convergence verdict fails with no unspent rung in force, a Critical is open or
carried, or the 2 × cap leaves no headroom) opens no PR. One
failing verdict is still granted (#3076): when `stuck` is its only failure, the
trend is falling, no Critical is open or carried and every carried blocker has a
`suggested_fix`, the verdict's `self_guided.eligible` is `true`, and the run
takes one self-guided retry. It records `record-grant.zsh --add 3 --source
automatic --guided` and, only once that exits 0, posts `build-escalation.zsh
--format guidance`'s comment (the carried blockers' own fixes and evidence,
tagged automatic), rendered before the grant. The ledger's
guided line makes it once per run: a second `stuck` is refused as
`already-retried` (and `record-grant.zsh --guided` exits 4), and the run reads
`drafted_grant` (#3731) and, when that is refused too, stops cleanly. It
pushes its branch, and keeps its review-loop state in a durable directory any
later session can derive, `$HOME/.claude/resolve-issue/<repo-slug>/<N>/`
(`work-dir/`, `status.json` and the `clean-stop.json` marker), keyed by the
user-level telemetry sink's repo slug. The marker, `clean-stop/v1`, records
`{issue, branch, work_dir, status_file, status, last_round, ceiling,
convergence_failures, run_id}`, with `convergence_failures` drawn from
`too-few-rounds`, `trend`, `stuck`, `critical` and `cap`. The run posts
`build-escalation.zsh --format clean-stop`'s comment and adds
`needs-human-decision`. `ESCALATE_CONFLICT` / `ESCALATE_AMBIGUOUS`, and every
attended escalation, keep the escalation terminal. A successful `clean-stop.zsh
read` moves the work-dir's `.telemetry-run-ids` ledger aside to `stopped-run-ids`
in the durable directory, so a resumed run's record never lists the stopped
run's review-loop ids again. A resumed run that opens its PR removes the durable
directory.

**Checkpoints (#2920).** A run killed from outside — the usage limit, a closed
terminal, a crash — never reaches the clean stop, so every single-issue run,
attended or unattended, keeps its loop work-dir and status file in that same
durable directory and checkpoints as it goes. `checkpoint.zsh write` commits
the worktree as `wip(resolve-issue #<N>): implementation` at the first green
gate (round 0) and as `wip(resolve-issue #<N>): round <k>` after every round
`resolve-story-loop.zsh --checkpoint <mode>` consolidates on a green gate. It
pushes the commit as the Maintenance App, then keeps the round's loop state
beside the marker, then renames the `checkpoint/v1` marker, `checkpoint.json`,
into place. So a kill leaves either the old marker or a new one whose SHA is on
the remote. The marker records `{issue, branch, sha, last_round, ceiling,
grants, work_dir, status_file, state_dir, run_id, session_mode}`. A checkpoint
is never fatal: a failed push leaves the previous marker standing. On
`--resume` with no clean stop kept, `checkpoint.zsh read` refuses when the
remote head is not the marker's SHA. Otherwise it restores the kept state,
dropping any half-finished later round but for that round's handoff, outcome
and verdict files and the work-dir files they name (#3452). The root runs
`round-op.zsh resume-point` for that round with the worktree's tree identity:
when it names a step, the root keeps the uncommitted changes and launches the
round from that step, and when it names none, the resume goes on as before.
After an `AWAITING_FIX` round k a kill leaves its fix pass in one of three
states (#3559). `read` keeps round k's `handoff-`, `outcome-` and
`verdict-<k>-fix.json` from the work-dir as it stood and writes the round's
`loop.exit` and `loop.done`, which its snapshot never holds, since the loop
checkpoints before it exits. `checkpoint.zsh fix-state` then names the state on
the checked-out branch: from `not-started` the root relaunches round k from its
loop step, so only the fix pass runs; from `finished` it keeps the uncommitted
fix and goes on to round k+1; from `partial` it asks the human whether to
discard the uncommitted changes, then relaunches round k from its loop step.
A fix pass that changed nothing counts as `finished` only when it parked every
blocker; otherwise the state is `not-started` and round k is relaunched from
its loop step (#3561). The run then skips §0b–§3 and starts
the loop fresh at round 1 from `last_round: 0`, or with the loop's `--resume` at
round k+1. A clean stop supersedes a checkpoint: writing one deletes
`checkpoint.json`, and when both are found `clean-stop.zsh read` resumes the
clean stop, says so and deletes the checkpoint. A fresh attended run that finds
either marker moves the durable directory to `<N>.superseded-<UTC stamp>/`,
deleting nothing. Its first checkpoint push then uses
`--force-with-lease=<branch>:<marker SHA>`. A run that opens its PR commits on
top of its wip commits, never rewriting a pushed one, and clears the durable
directory; squash auto-merge folds them into one commit on `main`.

**Mechanics — `story-telemetry.zsh`, three deterministic steps.**

- **`start`** runs once Step 0 has classified the target as a **single issue**,
  before Step 0a. An epic is stamped by the Epic flow instead, before E1, and
  each child E3 drives by E3 (see *Epic mode* below). `start` stamps the
  start and pre-mints the `run_id` as `resolve-issue-<ts>-<4 hex>`, the
  emitter's format. It writes a scratch run file, keyed by the issue number,
  whose `loop_args` — `--parent-run-id <run_id>` plus exactly the run's sink
  flags — go on **every** `resolve-story-loop.zsh` invocation of the run: the
  first, each `--resume`, and the promotion sub-loop. Every call mints a new
  run and overwrites the file, because `start` cannot tell a fresh invocation
  from a re-entry. So the skill calls it once per invocation and re-reads the
  file on re-entry, and a fresh invocation never inherits a run an earlier one
  left un-emitted. A §0a remediation rung that runs the Single-issue flow on a
  blocker is its own run, with its own run file, the same sink flags and the
  same `--origin` (#2940). An
  epic-kind rung, like any epic, is an epic run. `start --parent-run-id ID`
  (#1227) stores a **parent** for the run itself — an epic child's, set to the
  epic run's id — which `emit` hands to the emitter; without it the record's
  `parent_run_id` is `null`. `start --origin human|pipeline` (#2940) stores the
  run's origin as the run file's `origin`. The run file's `child_start_args` is
  that parent flag plus the run's sink flags and its `--origin`, ready for a
  nested `start`.
- **`emit`** runs at the run's ending. It builds the payload with
  `build-story-telemetry-record.zsh`, narrows the outcome with its
  `--print-outcome`, and emits through the shared emitter with `--run-id` = the
  pre-minted id, `--ts` = the start stamp, `--wall-s` = now − start (clamped at
  0), and the run's sink flags. It reads each loop work-dir's
  `.telemetry-run-ids` ledger into `payload.review_loop_run_ids`, then marks the
  run file `emitted`, so a repeated call cannot append a second record under the
  same `run_id`.
- **Never fatal.** Past argument parsing, `emit` always exits 0: any failure
  prints one advisory and emits nothing.

So every review-loop record of a run carries `parent_run_id` = that run's
`run_id`, **and** that `run_id` lists it. The join works from either end, and
all of them land in one sink.

**Envelope.** `issue` is the story; `pr` is the opened PR, else `null`. The
`outcome` mapping:

| `outcome` | When |
|---|---|
| *(no record)* | the run stopped in Step 0, before the precheck: empty arguments, a usage error, the issue not `OPEN`, the issue outside the session repo, a classification failure, the near-miss halt. An epic target gets an **epic** record instead (*Epic mode* below) |
| `success` | a PR was opened (after `CONVERGED` — or, on a run before #2580 retired it, `CONVERGED_WITH_RESIDUE` — or after a `--no-review` skip of the loop) |
| `parked` | the readiness gate returned `NEEDS_REFINEMENT`, or `quality:acceptance-author` answered `unclear` (#3834), or the run ended with its last dependency precheck a rejection — autonomously, on a declined or partial remediation, or on a rejecting re-verification |
| `escalated` | the run ended on a **loop invocation that exited** `ESCALATE_*` / `BUDGET_EXHAUSTED` |
| `failed` | any other ending after Step 0a — the last precheck errored, abandoned on a red gate, errored out, or stopped before any loop invocation (a `review-dispatch.zsh plan` failure included, whatever the loop would have called that condition) |

**Payload** — what the envelope cannot carry:

| Key | Value |
|---|---|
| `mode` | `"story"`, so (b)'s epic records separate in one query |
| `dependency_precheck` | `PROCEED` \| `REJECT_BLOCKED` \| `REJECT_CYCLE` — the **last** precheck the run ran, a remediation's re-verification included; `null` only when that precheck errored and decided nothing |
| `gate_verdict` | `READY` \| `NEEDS_REFINEMENT` \| `null` (the run ended before the gate) |
| `risk` | the gate's `risk` on `READY`, else `null` |
| `story_spec_present` | a `story-spec/v1` block was consumed (#577) |
| `review_loop_run_ids` | the nested review-loop records' `run_id`s, de-duplicated in emission order |
| `escalation_status` | the `ESCALATE_*` / `BUDGET_EXHAUSTED` exit that terminated the run — set only on an `escalated` run; `null` on every other ending, a converged, skipped or errored loop and an escalation a later grant superseded included |
| `fallbacks_fired` | which planned same-PR steps no-oped — a set drawn from `acceptance_tests`, `user_docs`, `c4_currency`: whether the same-PR lifecycles actually reach stories |
| `session_mode` | `attended` \| `unattended` \| `null` — the session mode §0a resolved with `resolve-session.zsh` (#2575); `null` when the run recorded none |
| `session_mode_source` | `env` (the `resolve_session` setting decided) \| `inferred` (the run's own inference did) \| `null`. The two are a pair: both `null` or both set, and the builder refuses one without the other |
| `clean_stop` | `true` only for the unattended clean stop (#2579); `false` on every other ending, today's escalation terminal included. The builder refuses `true` unless the run is `escalated`, in session mode `unattended`, on `BUDGET_EXHAUSTED` or `ESCALATE_NO_CONVERGENCE` |
| `convergence_failures` | the clean stop's failing conditions, drawn from `too-few-rounds`, `trend`, `stuck`, `critical`, `cap`; non-empty exactly when `clean_stop` is `true`, else `[]` |
| `resumed_from` | `checkpoint` \| `clean_stop` \| `null` (#2920) — the kept state a `--resume` continued; `null` on a run that was not resumed, so a record from before the key reads the same |
| `origin` | `human` \| `pipeline` (#2940) — `human` when a human invoked `/development:resolve-issue` (the attended inference, whatever `resolve_session` says), and on every run that human-started chain starts, each of which inherits it; `pipeline` for a maintenance-pipeline run. Required: the builder refuses a state whose `origin` is missing, `null` or any other value |
| `quality` | present only in a repo that has adopted quality (#3834), where `tests/acceptance/SEALED.json` exists on the default branch, and only from a run that reached that check, which a §0a or §0b park never does; absent, never `null`, everywhere else. `{tests_written, unclear, disputes: {wrong, defect}, corrected, stands, seal_refusals}`, all non-negative integers: `tests_written` counts the run's seal ledger lines whose verdict is `written` and whose change is `added` or `changed`, and the rest come from the run's quality counts file — the `unclear` verdicts, the disputes by kind and their `corrected` and `stands` answers, and the run checks that refused a PR. The builder takes them as `--quality-counts FILE [--seal-ledger FILE]` (`development/skills/resolve-issue/reference/blind-tests.md`) |

The builder's state carries a fine-grained ending — `pr-opened`, `gate-parked`,
`precheck-parked`, `escalated`, `failed` — plus the facts above and `pr`, and
the builder narrows it. It **refuses a state whose facts contradict that
ending**, because such a record would validate (payload is open) and then count
the run under the wrong outcome for good. The consistency rules, all checked on
every build and all reported at once:

| Ending | Must have | Must not have |
|---|---|---|
| `precheck-parked` | a `REJECT_*` `dependency_precheck` | a `gate_verdict` (the gate is never reached) |
| `gate-parked` | `dependency_precheck: PROCEED`, and `gate_verdict: NEEDS_REFINEMENT`, or `gate_verdict: READY` with a `quality.unclear` of at least 1 (quality's `unclear` verdict, #3834) | — |
| `escalated` | a typed `escalation_status`, after `PROCEED` and `READY` | — |
| `pr-opened` | a positive-integer `pr`, after `PROCEED` and `READY` | — |
| any ending | — | a `REJECT_*` precheck unless `precheck-parked`; `NEEDS_REFINEMENT` unless `gate-parked`; an `escalation_status` unless `escalated`; a `pr` unless `pr-opened` |

Every field is also type- and enum-checked; a `false` where `null` is meant is
refused rather than read as absent. `tokens` stays `null`.

A promotion sub-loop, a resumed escalation and the blocking phase all produce
review-loop records under the same parent, so a query joining on
`parent_run_id` sees a story's whole review churn. The review-loop metrics above
are unchanged: they filter `pipeline == "review-loop"`.

## Maintenance telemetry (#1228)

`/development:maintenance` is the family's longest-running pipeline, and its
tuning questions are the ones a transcript answers worst: which scanners earn
their runtime, which groups need three ci-fixer rounds, where the run stops for
a human. Since #1228 every invocation that gets past Phase 2's *Proceed / halt*
gate appends **exactly one** `kind: "run"` record, `pipeline: "maintenance"`,
from Phase 9 — the summary phase every ending reaches (the `--dry-run` stop, a
`--no-merge` run, a Phase 7 `human_action_required` halt, the normal ending). It
follows *Per-pipeline telemetry instrumentation* above; the procedure is the
skill's Phase 0 *Telemetry — stamp the run's start* and Phase 9 *Emit the run's
record*.

**Mechanics.** `scripts/maintenance-telemetry.zsh start` stamps the start and
pre-mints `maintenance-<ts>-<4 hex>`; it also records that id in the checkpoint
store (`telemetry-run-id`), so a `--resume` names the run it resumed.
`maintenance-telemetry.zsh emit` builds the payload with the pure
`scripts/build-maintenance-telemetry-record.zsh` (the run state and the
`phase8-stages` record in, the payload out), folds the outcome with its
`--print-outcome`, and emits through the shared emitter with the run's
`--telemetry-file` / `--telemetry-dir`. `findings_by_tool` is counted from the
constructed v2 payload files themselves (`--v2-payload`), so the record and
what was dispatched never disagree. `emit` is never fatal: past argument
parsing it exits 0, and any failure costs the record with one advisory line.

**Envelope.** `issue: null` (maintenance is not issue-driven), `pr: null` (a run
opens many; they are in `payload.prs`), `parent_run_id: null` — maintenance is
never nested, and a resumed run is a **fresh** run, not a child of the run it
resumes. `tokens: null`. A session that dies mid-cycle emits nothing.

**Payload.**

| Key | Value |
|---|---|
| `run_modifiers` | `{dry_run: bool, no_merge: bool, batch: int\|null, tool: str\|null, concern: str\|null, no_issues: bool, resumed: bool}` — one object, so a new flag adds a key |
| `resumed_from_run_id` | the interrupted run's `run_id` on a `--resume`, when recoverable; else `null` |
| `languages` | `{detected: [str], actionable: [str]}` — Phase 2's partition |
| `topics` | `[str]` — the topic plugins that dispatched |
| `findings_by_tool` | `{<tool>: int}` — per tool, the findings the constructed v2 payloads carried, summed over targets |
| `groups` | `{planned: int\|null, worked: int, deferred: int}` — planner groups; `planned` is `null` exactly under `--dry-run`, `0` on a live run no dispatcher returned a plan for; Stage 0 is in none of the three |
| `prs` | `{opened: [int], merged: [int], awaiting_approval: [int], escalated: [int]}` — PRs **this invocation** opened; the last three partition `opened` |
| `ci_fixer_rounds` | `{"<pr>": 0..3}` — per opened PR, never above the orchestrator's ceiling of 3 |
| `escalations` | `{human_action_required: int, ci_fixer_exhausted: [int]}` — halted dispatch targets, and PRs escalated after the third ci-fixer round (each also in `prs.escalated`; the converse does not hold) |
| `coverage_preflight` | `{spawned: bool, languages: [str], pr: int\|null}` — this invocation's Stage 0 improvers and their PR: the lowest number when several languages opened one (#4017) |

Every PR list is sorted ascending. A Stage 0 PR is opened by the run, so it is in
`prs.opened`, never in `groups`, and `coverage_preflight.pr` names it. Each
language's Stage 0 has its own `phase8-stages` key, `stage0-<lang>` (#4017). The
builder also reads a bare `stage0`, from a checkpoint saved before that, as a
Stage 0. A vendor-PR
stage opens no PR, so it adds a worked group and no `prs` entry, and so does an
advisory stage (`plan[].advisory`, #1815), which also never counts toward
`escalations.human_action_required`. A stage whose worktree agent returned no
commit (#3978), `no_action` or `escalated` with `pr: null`, adds a worked group
and no `prs` entry too. On a `--resume`
every count is scoped to **this** invocation: a stage restored as already merged,
with a PR an earlier invocation opened, or already ended `advisory`,
`no_action`, or `escalated` without a commit
(`inherited: true` in `phase8-stages`), is counted neither as worked nor as
opened.

**Outcome — two disjoint tables and one fold.** Table A is read once per
recorded stage, table B once per run; the record's `outcome` is the worst
contribution of both, per convention 8 above.

| A. Stage ends | Contributes |
|---|---|
| `merged` | `success` |
| `awaiting_approval` | `success` — on a human-approves repo the pipeline did its whole job and waits on a person |
| `deferred` (the `--batch=N` cap) | `success` — a cap the operator asked for is a plan honoured |
| `advisory` | `success` — a read-only reviewer reported its findings and opens no PR by design |
| `no_action` | `success` — a planner group's agent found nothing to change, so nothing was pushed and no PR opened (#3978) |
| `escalated` | `escalated` |

| B. The run | Contributes |
|---|---|
| exhausted its plan, a zero-finding no-op included | `success` |
| was a `--dry-run` | `parked` |
| was a `--no-merge` run (Phase 8 skipped, no PRs opened) | `parked` |
| had any dispatch target halt on `human_action_required` | `parked` |
| hit an error the orchestrator observed and reported, or aborted the cycle | `failed` |

**Refused states.** The builder refuses (exit 1) rather than file a record
whose facts contradict each other: a non-terminal stage status (an aborted
cycle passes its unfinished stage as `escalated`); a
`ci_fix_count` above 3; a deferred stage with a PR; an advisory stage with a
PR; an advisory Stage 0; a deferred Stage 0; a `no_action` stage with a PR; a
`no_action` Stage 0, since a coverage improver that returned no commit is always
`escalated` (#3978); one PR recorded by two
stages; `groups_planned` non-`null` under `--dry-run`, or `null` without it;
stages recorded on a `--dry-run` or `--no-merge` run; a resumed `--dry-run`;
a `human_action_required` halt under `--dry-run`; `resumed_from_run_id` or an
`inherited` stage on a run that did not resume; a non-inherited Stage 0 without
`coverage_preflight.spawned`; more groups worked or deferred than planned; and
a `findings_by_tool` value that is not an array of findings. Every rule is
checked and every breach reported at once.

### Epic mode (#1227)

An **Epic-flow invocation** appends **exactly one** record too, on the same
`resolve-issue` pipeline, told apart by `payload.mode: "epic"`. It is one record
per **invocation**, not per epic lifetime: the flow is resumable, so an epic that
takes three runs leaves three records, each measuring its own run's work. It is
appended at **every** ending past Step 0's classification — each E1 halt, the
E1b halt, a stop mid-E3, an E4 regression and E5's close. The procedure is the
skill's `reference/epic-telemetry.md`.

**Mechanics.** The Epic flow calls `story-telemetry.zsh start` before E1 with
the sink flags `args` reported, and `emit --epic` at its ending, which builds
the payload with `build-epic-telemetry-record.zsh` and takes no
`--loop-work-dir`: the loops belong to the child runs. Every child E3 drives —
a sequential child or a parallel worktree sub-agent, which receives the epic
`run_id` and sink flags in its prompt — calls `start` with the epic run file's
`child_start_args`, so the **child's own** record carries `parent_run_id` = the
epic run, and the epic record lists the child in `payload.child_run_ids`. The
join resolves from both ends. With no sink flag, worktree epic, child and loop
records share the user-level default sink (#1972), so the join survives the
worktrees. The child's loops stay parented to the child run.
On a failed epic `start` the children still get their own runs, the sink
flags and the run's `--origin`, with no parent. A child's size pre-flight record is parented to the
child run, as in story mode.

**Envelope.** `issue` is the epic; `pr` is `null` — the children's PRs are
their own records' to carry. `outcome` is the **first matching row**, worst
state first:

| # | `outcome` | When |
|---|---|---|
| 1 | `failed` | `e4.result` is `"regression"`, or `failure_cause` is set (the run broke after E1b) |
| 2 | `escalated` | `children.escalated > 0` |
| 3 | `parked` | a `halt_*` classification; `readiness_preflight.needs_refinement > 0`; `children.parked + children.queued > 0`; or `e5_closed` false |
| 4 | `success` | `e5_closed` is true |

An E1 halt, `halt_backfill_error` and `halt_backfill_partial` included, is
`parked`: the epic is left open for a human. `failed` is reserved for a run
that broke after work began.

**Payload.**

| Key | Value |
|---|---|
| `mode` | `"epic"` |
| `e1_classification` | the E1 row this invocation took — one value from the closed table below |
| `children` | `{total, completed_before, resolved_this_run, escalated, parked, queued}` over the **leaves** of the invocation's **first** `read-sub-issues.zsh --tree` read (after a successful live backfill's re-read where one ran, #2857): `total` is its `leaf` nodes below the target, open and closed, and `completed_before` the closed ones. Inner, `undecomposed`, `read_failed` and `foreign` nodes count nowhere, nor does a leaf under a closed subtree, which the read never lists; "child" below means such a leaf. Every child **open** at that read goes in the **first** of these buckets whose test it meets: `resolved_this_run` (closed as completed during this run), `escalated` (ended on a typed escalation, or in the `skip` of E3's clean-stop triage — a child skipped for a kept marker from an earlier walk counts here too), `parked` (parked by E3's triage: a §0a dependency rejection, a precheck tooling failure — exit 1, or an exit 2 that recurs after the fixed re-run or whose malformation cannot be seen — a §2 size pre-flight stop or error, and every child that depends on an escalated or parked child, or, under `override=on`, on a child stopped short of `MERGED` at §6's human-only stop), then `queued` (every other open child: a PR awaiting a human merge, a child whose own story run ended `failed` for a cause E3's triage does not park — an abandoned red gate, a gate or loop error, or a round protocol that stopped before any loop invocation — and every child when E1b halts). So `total = completed_before + resolved_this_run + escalated + parked + queued`. Review-residue sub-issues filed mid-run are not counted. Two **sub-counts** (#2585) ride beside the buckets and are kept out of that sum: `clean_stopped`, the escalated children in the clean-stop triage's `skip` (clean-stopped this invocation or kept by an earlier walk's marker), and `parked_behind_clean_stop`, the parked children blocked through a clean-stopped child. Both default to `0`, and the builder refuses `clean_stopped > escalated` and `parked_behind_clean_stop > parked` |
| `split` | `{parallel, sequential}` — only children whose PR E3 opened **this run**, by path: whether worktree parallelism earns its cost |
| `child_run_ids` | the `run_id` of every child run started this invocation, in start order, escalated and parked ones included; de-duplicated |
| `e4` | `{ran, result}` of the last E4 this invocation ran, an inner node's included: `ran` is true only when it reached a verdict; `result` is that verdict, `"green"` \| `"regression"`, and `null` exactly when `ran` is false. A regression here is what the per-child gates could not see |
| `e5_closed` | the target epic was closed; an inner node's close counts only in `tree.inner_closed_this_run` |
| `readiness_preflight` | `{gated, needs_refinement}` from E1b: the children it judged, whether gated fresh, answered by a cached readiness stamp (#2955) or decided by a dependency cycle, and how many of them are `NEEDS_REFINEMENT`; `null` when the run never reached E1b (every E1 halt, and the rows that go straight to E4/E5) |
| `readiness_cache` | optional (#2955), present only when the state carries it: `{hits, misses, miss_reasons}` from E1b's `readiness-cache-plan.zsh` — the children a cached verdict answered, the children gated fresh, and the misses counted by reason (`readiness-stamp.zsh check`'s reasons, plus the planner's `check_failed`, `not_checked`, `acyclicity_unverified` and `dependencies_recheck`). The builder refuses it without `readiness_preflight`, `hits + misses > gated`, and `miss_reasons` that do not sum to `misses` |
| `failure_cause` | `e4_regression` \| `e4_error` (E4 reached no verdict) \| `e5_error` (the close failed) \| `error` (another error in the epic flow's own steps after E1b, never a child's own failed run) \| `null` — the run's final break only |
| `tree` | optional (#2857), present only when the state carries it: `{depth, inner_nodes, inner_closed_this_run}` — the deepest level the first `--tree` read lists, the inner nodes below the target, and how many of them this run closed bottom-up. Non-negative integers; the builder refuses any other key and `inner_closed_this_run > inner_nodes` |

**`e1_classification`**, the closed table — three continuing rows and one
`halt_*` value per E1 halting branch. It is decided by the invocation's
**first** read, so a later run of an epic an earlier one backfilled records
`native_children`. A backfill exit 2 is the run's own malformed call, fixed and
re-run, so it has no value.

| Value | E1 branch |
|---|---|
| `native_children` | the first read has `total > 0`: the in-progress row **and** the `N == N` row (`resolved_this_run: 0`), with or without inline slices also in the body |
| `backfilled` | `total: 0`, case 1's dry run passed every vet, the live backfill exited 0 with every child accounted for and `skipped_cross_repo` empty, and the re-read continued |
| `inline_slices` | `total: 0`, case 2, every slice confirmed merged → E4/E5 |
| `halt_undecomposed` | case 3: no children filed, no task list |
| `halt_unrealized_slices` | case 2 with any slice unrealized; also a mixed body's `N == N` row halting on an unrealized slice before E4 |
| `halt_near_miss` | case 4; case 1's reverse vet; a `skipped_self_ref` line judged a mistyped child |
| `halt_backfill_vet` | case 1's dry-run halts where the plan is not exactly the genuine children: the forward `would_add` vet, an empty `markdown_children`, or a non-empty `skipped_cross_repo` |
| `halt_backfill_error` | the backfill dry run exited 1 |
| `halt_backfill_partial` | after the live run: exit 5 or 1, or `skipped_cross_repo` non-empty |
| `halt_unclassified` | the otherwise fall-through, a criteria-only body included |
| `halt_depth_exceeded` | the `read-sub-issues.zsh --tree` read exited 5: the sub-issue tree is deeper than `RESOLVE_ISSUE_MAX_EPIC_DEPTH` allows (#2857) |
| `halt_tree_read_error` | the `--tree` read listed a `read_failed` node below the target (#2857) |

**Consistency refusal.** The builder's state carries the `outcome` the skill
picked; the builder derives the first matching row from the facts as well, and
refuses the state — exit 1, nothing emitted, `emit`'s never-fatal advisory —
when the two disagree or the facts contradict each other. All violations are
reported at once:

| Refused | Because |
|---|---|
| `success` without `e5_closed: true` | only a closed epic is a success |
| `e5_closed: true` with `e4.result` other than `"green"`, or with `escalated + parked + queued > 0` | E5 closes only after a green E4, over finished work |
| a `halt_*` classification with `resolved_this_run > 0`, `e4.ran: true`, a non-zero `split`, a non-empty `child_run_ids`, a non-null `readiness_preflight`, or a `failure_cause` | an E1 halt builds nothing and is always `parked` |
| `readiness_preflight.needs_refinement > 0` with `resolved_this_run > 0` or `e4.ran: true`; or `needs_refinement > gated` | an E1b halt builds nothing |
| `readiness_cache` without `readiness_preflight`; `readiness_cache.hits + misses > gated`; `miss_reasons` not summing to `misses` | the cache counts split the children E1b judged |
| `e4.ran: false` with a non-null `e4.result`, or `e4.ran: true` with a null one | `result` is null exactly when E4 reached no verdict |
| `failure_cause: "e4_regression"` without `e4.result: "regression"`; `"e4_error"` with `e4.ran: true`; `"e5_error"` with `e5_closed: true` | the cause must match what E4 and E5 recorded |
| children counts not summing to `total`; `split.parallel + split.sequential` above the number of `child_run_ids` | every open child is in one bucket, and every opened PR had a run |
| an `outcome` that is not the first matching row | the precedence is the builder's, not the caller's |

Every field is also type- and enum-checked, as in story mode.

## Bootstrap telemetry (#1229)

`/development:bootstrap` has the widest blast radius in the family, and since it
is idempotent most real runs are partial — some files written, some kept, some
GitHub-side state reconciled. "It ran" says nothing; the record says what it
changed, and keeps a step left undone (`skipped`) apart from a step with nothing
to do (`already_present`). Since #1229 every invocation appends **exactly one**
`kind: "run"` record, `pipeline: "bootstrap"`, at whichever ending it reaches:
the normal finish (a run a failed step ended, and State D's no-drift stop, which
commits nothing, included), and each early stop (a plan declined at Step 2, a
detection stop, and a precondition park — any other stop before the plan is
confirmed). It follows *Per-pipeline telemetry instrumentation* above; the
procedure is the skill's *Telemetry — stamp the run's start* and Step 5's *Emit
the run's record*.

**Mechanics.** `scripts/bootstrap-telemetry.zsh start` stamps the start (the
`wall_s` origin), pre-mints `bootstrap-<ts>-<4 hex>` and reads the host into the
run file. `bootstrap-telemetry.zsh emit` builds the payload with the pure
`scripts/build-bootstrap-telemetry-record.zsh` (one state JSON in, the payload
out), folds the outcome with its `--print-outcome`, and emits through the shared
emitter with the run's `--telemetry-file` / `--telemetry-dir`. `emit` is never
fatal: past argument parsing it exits 0, and any failure costs the record with
one advisory line.

**Siting.** Bootstrap is the one pipeline that habitually runs against a repo
other than the family's own, so the record belongs to the **target**: `emit`
resolves `--repo-dir` to the target's main checkout — `dirname` of the absolute
`git rev-parse --git-common-dir`, never a linked worktree, which Step 4g deletes
— and the derived envelope `repo`, and with it the user-level file the record
lands in (#1972), follow it. A
folder that is not its own checkout's root is used as it is. The emit runs after the
4d commit, so no commit carries a `.claude/telemetry/` path, and bootstrap never
edits `.gitignore` for telemetry.

**Envelope.** `issue: null`; `pr` is the PR the 4e finishing flow opened, else
`null`; `parent_run_id: null`; `tokens: null`.

**Payload.**

| Key | Value |
|---|---|
| `mode` | `"fresh"` \| `"gap_fill"` — `gap_fill` on a re-run over a repo a prior bootstrap already stamped |
| `target_repo` | the `owner/name` bootstrapped, or `null` before it has a GitHub remote — taken from the skill, independently of the envelope `repo`, so a mis-sited record is diagnosable |
| `visibility` | `"public"` \| `"private"` \| `null` — it selects the scanner toolchain |
| `languages` | `{primary: str\|null, auxiliary: [str]}`; `{primary: null, auxiliary: []}` exactly when no stack resolved |
| `topics` / `interfaces` | `[str]` — the topic name of each `is_<topic>` key the final, user-confirmed detection reports `true`, and the `interface` of each of its `interfaces` entries |
| `host` | `{os, homebrew}` — `start` reads it: `os` from `uname -s` (`macos`, `linux`, else lower-cased), `homebrew` from `brew` on PATH |
| `steps` | `{<step key>: written \| merged \| skipped \| failed \| already_present}` — one key per **applicable** step, one the run reached with its trigger present; a step whose trigger is absent, or that the run stopped before, is absent, never `skipped` (#2226) |
| `files` | `{written, merged, skipped, failed, already_present}` — counts over the per-file list |
| `github_state` | `{branch_protection, secrets, sonar_project, apps_installed}`, each `applied` \| `already_present` \| `skipped` \| `refused` (the API answered 401/403) \| `failed` (any other error) |
| `ending` | `{stack, early_stop, approve_merge}` — the run's ending facts, below |

`ending.stack` is `resolved` \| `none` \| `detection_failed` \| `not_reached`;
`ending.early_stop` is `null` \| `plan_declined` \| `detection` \|
`precondition`; `ending.approve_merge` is the 4f drive's terminal state — `null`
(4e opened no armed bot PR) \| `merged` \| `pending` \| `request_changes` \|
`red_ci` \| `retry_exhausted`.

**Step keys — a closed list.** The builder refuses any other key, and
`tests/build-bootstrap-telemetry-record.bats` pins each to its SKILL.md heading:
`common_artifacts` (3a), `toolchain_artifacts` (3b), `quality_workflows` (3c),
`container_publishing` (*Container image publishing*), `language_fragments`
(3d), `approver_artifacts` (3e), `language_artifacts` (3f),
`acceptance_workflow` (3g), `docs_machinery` (3h), `api_contracts` (3i),
`anti_corruption_adapter` (3j), `contract_consumer` (3k), `react_overlay`
(3k.5), `react_query` (3k.6), `iac` (3l), `composition` (3m),
`provenance_markers` (Step 3.6), `git_hooks` (4a), `build_script` (4c (Java)).

**Files ↔ steps.** The state carries one per-file list, `[{path, step,
disposition}]`, one entry per file a step touched or considered, with the
`steps` vocabulary taken from the skill's idempotency rules — a gate rejection is
one `failed` entry for the file the step would have written (the Maven refusal is
`build.gradle.kts` under `build_script`). The list is builder input only; the
record carries no path. `files.<d>` is the number of entries with disposition
`<d>`; `steps.<k>` is the **worst** disposition among the entries with
`step: <k>`, by `failed` > `skipped` > `merged` > `written` > `already_present`;
an applicable step with **zero** entries is `skipped`.

**Outcome — one worst-wins fold** (convention 8 above), first match from the
top:

| `outcome` | When (any of) |
|---|---|
| `failed` | a step is `failed`; a `github_state` target is `failed`; `stack` is `none` or `detection_failed` |
| `escalated` | `approve_merge` is `request_changes`, `red_ci` or `retry_exhausted` |
| `parked` | a step is `skipped`; a `github_state` target is `refused`; `early_stop` is `plan_declined` or `precondition`; the host is not macOS with Homebrew (Step 4.5 cannot run) |
| `success` | none of the above |

So a re-run where the user keeps one differing file — skip is the default — is
`parked`, not `success`: something applicable was left undone. A file a step
deliberately did not write because another file serves its purpose is
`skipped` while that purpose is unserved and `already_present` once it is
served, so a composition re-run after the user added the image custom manager
to their Renovate config is not parked by `renovate.json` (#2225). The one such
file is §3m's `renovate.json`; bootstrap's §3m states its served test.

**Refused states.** The builder refuses (exit 1) rather than file a record
whose facts contradict each other, reporting every breach at once: an unknown
step key or disposition; a `steps` value that is not its entries' worst; a step
with entries but no `steps` key; an applicable step with no entry that is not
`skipped`; a path listed twice under one step; a `github_state` without exactly its four
targets; `languages` other than `{primary: null, auxiliary: []}` when `stack` is
not `resolved`; `stack` `none` or `detection_failed` without `early_stop:
"detection"`, or the converse; `stack: "not_reached"` without `early_stop:
"precondition"`; steps or files on a run stopped at `plan_declined` or
`detection`; a `github_state` target other than `skipped` on a declined plan; a
`pr` or `approve_merge` on any early stop; `approve_merge` without a `pr`; and,
on a host that is not macOS with Homebrew, a Step 4.5 target (`secrets`,
`sonar_project`, `apps_installed`) other than `skipped`.

## Acceptance telemetry (#1230)

The acceptance stage is the one gate that proves the shipped artifact works
through its real interface (#243), and how many repos run a real harness on
which interface, passing what, is the question that says whether it delivers.
Since #1230 each settled `acceptance (<interface>)` check run can become one
`kind: "run"` record, `pipeline: "acceptance"`.

**Collected from the machine that has the emitter, from settled results.**
Unlike every other pipeline, the stage is not a skill on the operator's machine:
it is a GitHub Actions workflow bootstrap renders into the target repo, where
the emitter is absent, the runner's filesystem is ephemeral and the sink
directory is out of reach. The facts it needs are durable in GitHub instead —
each job (whose id is its check-run id) carries the conclusion and timing, and
the `acceptance-report-<interface>` artifact carries the JUnit XML — so a local
collector reads them with `gh` and emits through the shared emitter: no CI-side
change, no vendored contract, numbers read from settled results. Vendoring the
emitter into every bootstrapped repo was rejected: a copy of the contract per
repo is the copy-adaptation drift the contract exists to end, and it would still
need a collection step. Deferring acceptance telemetry was rejected: the stage's
adoption is precisely what the epic's coverage claim measures.

**The collector.**
`development/scripts/telemetry/collect-acceptance-telemetry.zsh --repo
OWNER/NAME [--telemetry-file PATH] [--telemetry-dir DIR]` walks the runs of the
repo's `acceptance.yml` workflow created in the last 30 days — the artifact's
`retention-days`, so an older leg could only ever carry withheld counts; the
request carries `created=>=<today-30d>` and there is no range flag — and emits
one `kind: "run"` record, `pipeline: "acceptance"`, per completed
`acceptance (<interface>)` check run — every job attempt (`filter=all`), so a
cancelled superseded attempt and its successful re-run are both recorded under
distinct `check_run_id`s. A job still in progress is skipped and picked up by a
later collection; a run with no associated PR is skipped. The sink is the one
file the emitter's precedence resolves to — `--telemetry-file`, else
`DIR/<repo-slug>.jsonl`, else the user-level default — computed by
`tlm_sink_path` in `telemetry-sink-lib.zsh`, the function the emitter writes
through, and handed to the emitter as `--telemetry-file`. A check run whose id
is already `payload.check_run_id` on a `pipeline: "acceptance"` record in **that
one file** is skipped; a record in any other file does not count. So the
collector is safe to re-run and `/loop`-able. It never echoes anything `gh`
prints on stderr — where a token or the signed download URL an artifact's zip
endpoint redirects to could appear — and reads only the HTTP status from it.

**The builder.** The pure `build-acceptance-telemetry-record.zsh`, beside the
collector, maps one job JSON plus the artifact's JUnit files to the payload and
owns the outcome table behind `--print-outcome`; the collector only orchestrates
`gh` and the emitter. JUnit is read at the `<testsuite>` level, innermost suites
only: total = Σ `tests`, failed = Σ (`failures` + `errors`), skipped = Σ
`skipped`, passed = total − failed − skipped. It parses the XML with POSIX awk,
so no XML tool is a dependency. Under the reliability rule an artifact that is
absent (404), expired (410) or unreadable yields a record whose counts,
`harness` and `report_artifact` are all `null` — withheld, never guessed — with
the conclusion intact. Unreadable covers a zip that does not extract, a report
that is not well-formed or has no `<testsuite>` or no `<testcase>`, and one the
builder refuses: it refuses inconsistent counts
(`passed + failed + skipped != total`, or a negative count) with exit 1 and no
output, and the collector then records the leg with withheld counts. The
artifact is the run's `acceptance-report-<interface>` created inside the job's
own window, so each attempt reads its own report.

**Envelope.** `issue: null`; `pr` is the run's PR; `ts` is the job's
`started_at`; `wall_s` is `completed_at − started_at`, the CI job's real
duration; `parent_run_id: null`; `tokens: null`.

**Payload.**

| Key | Value |
|---|---|
| `interface` | `cli` \| `rest` \| `web-ui` \| … — one record per leg |
| `conclusion` | the check run's conclusion, verbatim |
| `tests` | `{passed, failed, skipped, total}` from the JUnit report, or all four `null` when it could not be read |
| `report_artifact` | `{name, url}` — `url` the API artifact URL (`https://api.github.com/repos/…/actions/artifacts/<id>`), never the signed download URL — or `null` |
| `harness` | `"skeleton"` when every `<testcase>` is `name="spine-skeleton-smoke"` `classname="acceptance.<interface>"`; `"real"` when any other testcase is present; `null` when the report could not be read |
| `check_run_id` | the job id, which is its check-run id — the idempotency key |
| `head_sha` | the commit the check ran on |

**Outcome**, from the conclusion:

| `outcome` | When |
|---|---|
| `success` | `success` |
| `failed` | `failure`, `timed_out`, `startup_failure` — and any conclusion not listed here |
| `parked` | `skipped`, `cancelled`, `neutral`, `action_required`, `stale` — never counted as a failure |
| `escalated` | not used by this pipeline |

**Exit contract.** The never-fatal rule of *Per-pipeline telemetry
instrumentation* does not apply — the collector has no host run to protect:

| Exit | When |
|---|---|
| `0` | the collection completed — including nothing to collect, a repo with no `acceptance.yml` workflow (its runs endpoint answers 404 while the repo itself answers), and records with withheld counts |
| `2` | usage — no `--repo`, a malformed one, an unknown or dangling flag, a positional, a `--telemetry-dir` that exists and is not a directory; judged before any `gh` call |
| `3` | a `gh` call listing runs or jobs failed (other than the workflow's 404 on a repo that answers; a mistyped or inaccessible `--repo` is a failure, #2560), the artifacts listing or an artifact download failed other than 404/410, or the builder or the emitter failed |

On exit 3 the collector stops at the first failure: records already appended
stand, the failing record is not appended, the emitter leaves no partial line,
and after a transient failure (`gh`, the emitter) a re-run resumes through
idempotency. A job the builder refuses refuses again on every re-run, so it halts
collection until its run leaves the 30-day window. Every exit 3 prints one stderr line
naming the repo, the failing endpoint or script, and the run and check-run id it
was processing; a completed collection prints one stdout line with the counts
collected, skipped as already recorded, and recorded with withheld counts.

## Approver telemetry (#1231)

The Approver is the gate every bot-authored PR in the family passes through,
and whether it is calibrated or rubber-stamping — how often it asks for
changes, at what confidence, whether the risk-register size predicts a
rejection, which PR types it approves — is a question its posted reviews can
answer only in aggregate. Since #1231 each instrumented review a
`claude-approver` Bot posted can become one `kind: "run"` record,
`pipeline: "approve"`.

**Collected from the reviews the Approver posted.** The approver agents live in
the language plugins (`development-go`, `development-java`,
`development-python`, `development-swift`) and in `development-claude-plugin`,
while the shared emitter lives in the `development` plugin, and an installed
plugin cannot reach another plugin's tree by path. Every approver agent already
posts its verdict, confidence, detected type and dimension-tagged risk findings
in the hidden `claude-approver:findings` block of the review it posts, so a
collector in the `development` plugin reads those posted reviews with `gh` and
emits through the shared emitter: one emitter, no cross-plugin path, and any
repo the operator's machine can read gets records. Vendoring the emitter into
every approver plugin was rejected: five copies of the contract is the drift the
telemetry trilogy exists to end. Emitting from the `/development-*:approve`
skill's local step was rejected: the skill reaches the development plugin only
by the repo-relative path its token mint uses, which resolves only inside this
repo — so no other repo would ever get a record — and it would need a new
agent-to-skill hand-off. Deferring to epic 3's `approver_verdict` enrichment
(#742) was rejected: it loses the confidence, the risk-register size and the PR
type, which only the Approver knows. The approve skills' repo-relative
`mint-approver-token.zsh` reference is unchanged by #1231, and approver
telemetry does not depend on it; that path bug is tracked as #2099.

**The block's run metadata.** All five approver agents — go, java, python, swift
and claude-plugin — add three keys to the hidden block, `approver_version`
staying `v1`: `language` (`go` | `java` | `python` | `swift` |
`claude-plugin`, the value the approve skill renders into `{{APPROVER_LANG}}`),
`dimensions` (the lenses the risk register walks, in walk order, in full on every block (the hotfix
and refusal blocks too)) and
`started_at` (unix seconds at the agent's first step; for the claude-plugin
approver, Step 2's work-directory creation). The keys are mirrored in each
language's `docs/<lang>-approver.md` and in `approver-policy-core.md.tmpl`'s
JSON-block section, and the swift agent names the `<!-- claude-approver:findings`
marker literally. They are output only: no verdict, policy, risk-register or
calibration logic reads them. As of #1231 the lists are:

| Approver | `dimensions` |
|---|---|
| go, java, python | `["bugs","security","performance","code_quality","tests","resilience"]` |
| swift | `["bugs","security","performance","code_quality","tests","swift6_compliance","resilience"]` |
| claude-plugin | `["bugs","security","performance","code_quality","tests","prose_logic","contract","script_quality","manifest_bump","manifest"]` |

**The collector.**
`development/scripts/telemetry/collect-approver-telemetry.zsh --repo OWNER/NAME
[--telemetry-file PATH] [--telemetry-dir DIR]` walks the repo's pull requests,
any state, updated in the last 30 days — listed newest-updated first, 100 a page,
paging stops at the first page that is short or reaches past the window; there
is no range flag — in ascending PR number, and every review of each in ascending
review id, and emits one `kind: "run"` record, `pipeline: "approve"`, per
instrumented review a `claude-approver` Bot posted. A review counts when its
author login starts with `claude-approver` and its author type is `Bot`; the
block read is the last `<!-- claude-approver:findings … -->` in its body. A
review with no block, a block that is not one JSON object, no integer
`started_at`, or a non-positive `submitted_at − started_at` yields no record —
`wall_s` is required and never guessed — and is counted as not instrumented; so
is a block the builder refuses. A review by any other author is ignored,
uncounted, even when its body carries a block. Dry runs post nothing and so are
never recorded. The sink is the one file the emitter's precedence resolves to —
`--telemetry-file`, else `DIR/<repo-slug>.jsonl`, else the user-level default —
computed by `tlm_sink_path` in `telemetry-sink-lib.zsh` and handed to the
emitter as `--telemetry-file`. A review whose id is already `payload.review_id`
on a `pipeline: "approve"` record in **that one file** is skipped; a record in
any other file does not count. So the collector is safe to re-run and
`/loop`-able. It never echoes anything `gh` prints on stderr, where a token
could appear, and reads only the HTTP status from it.

**The builder.** The pure `build-approver-telemetry-record.zsh`, beside the
collector, maps one review JSON plus its parsed block to the payload and owns
the outcome behind `--print-outcome`; the collector only orchestrates `gh` and
the emitter. It refuses a block whose `verdict` disagrees with the review's
GitHub state — `APPROVE`↔`APPROVED`, `REQUEST_CHANGES`↔`CHANGES_REQUESTED`,
`COMMENT`↔`COMMENTED` — with exit 1 and no output; a `DISMISSED` review's state
no longer says what was posted, so the block's verdict stands against it. It
also refuses a block whose verdict or confidence is outside its enum, whose
`findings` is not an array of objects, or whose `language`, `type_detected`,
`approver_version` or a dimension is not a short lowercase identifier — so no
token-shaped value can ride a block into a sink.

**Envelope.** `issue: null`; `pr` is the reviewed PR; `ts` is `started_at`;
`wall_s` is `submitted_at − started_at`; `parent_run_id: null`;
`tokens: null`.

**Payload.**

| Key | Value |
|---|---|
| `verdict` | `APPROVE` \| `REQUEST_CHANGES` \| `COMMENT`, from the block |
| `confidence` | `HIGH` \| `MEDIUM` \| `LOW`, verbatim from the block |
| `risk_register_size` | the count of block findings with `category: "risk"` |
| `dimensions` | the block's `dimensions` — the agent's declared lenses in walk order, in full on every block (the hotfix and refusal blocks too) |
| `pr_type` | the block's `type_detected` |
| `language` | the block's `language` |
| `review_id` | the review's id — the idempotency key |
| `head_sha` | the review's commit |
| `approver_version` | the block's `approver_version` |

**Outcome** describes the review event, never the PR's fate:

| `outcome` | When |
|---|---|
| `success` | a review was posted — any verdict; `REQUEST_CHANGES` is a successful review |
| `parked`, `escalated`, `failed` | not used by this pipeline: a run that posts no review (a conflict stop, a hard-fail refusal, a mint failure) leaves no settled trace, and no code path hands off to a human as a distinct event — `COMMENT` with reservations is a posted review |

**Exit contract.** The never-fatal rule of *Per-pipeline telemetry
instrumentation* does not apply — the collector has no host run to protect:

| Exit | When |
|---|---|
| `0` | the collection completed — including nothing to collect and reviews counted as not instrumented |
| `2` | usage — no `--repo`, a malformed one, an unknown or dangling flag, a positional, a `--telemetry-dir` that exists and is not a directory; judged before any `gh` call |
| `3` | a `gh` call failed — the pulls listing (a `--repo` that does not exist or the token cannot see answers 404 there, and that is a failure too) or a reviews listing — or the emitter failed, or a tool (`jq`, `gh`), the builder (any exit but its refusal) or the sink is unusable |

On exit 3 the collector stops at the first failure: records already appended
stand, the failing record is not appended, the emitter leaves no partial line,
and after a transient failure (`gh`, the emitter) a re-run resumes through
idempotency; an unusable tool, builder or sink fails again on every re-run until
it is fixed. Every exit 3 prints one stderr line naming the repo, the failing
endpoint or script, and the PR number and review id it was processing; a
completed collection prints one stdout line with the counts recorded, skipped as
already recorded, and skipped as not instrumented.

## Story size pre-flight (#1437)

`/development:resolve-issue` §2 checks the **size** of a change before
building it, because no round budget rescues a change too large to review to a
fixed point (#687: 49 files, nine rounds, never zero; #1435: 27 files, ten
rounds). The session declares an inventory of the paths it intends to touch —
a judgement written before the first edit, not a measured diff — and
`scripts/size-preflight.zsh`, a pure function of that inventory and the
marketplace manifest, returns `pass` (exit 0) or `stop` (exit 1) with its
triggers; exits 2 and 3 print nothing and decide nothing — the run rewrites a
malformed inventory once, and otherwise stops (an epic child is parked). The three triggers
are strict comparisons: more than twenty files; any owned file outside the
primary plugin, a tie for primary included; a bootstrap template edited
together with an owned file outside the bootstrap skill, the templates' own
plugin manifest excepted, since every content change bumps it. A path's owning plugin
is its first segment when that names a marketplace plugin or a plugin the
change creates; repo-root artifacts are unowned, counting toward the file total
only. A repo with no marketplace manifest — every app repo — has no known
plugins, so there only the file count can stop a story. The skill's §2 states
its two stop terminals (#2940) — a human-started run parks and chains a
refinement, and a pipeline-started run or an E3 child parks and stops, both with
the `needs-split` label — and the script's header states the ownership rules in
full. The human override is retired: `overridden` survives only in older
records.

**Shared copies (#3848).** Some scripts ship as byte-identical copies in two
plugins, so that one plugin works without the other installed, and a fix to
such a script must change both copies in one PR; no split helps, since each
half alone fails the copy's `cmp` test. A shared copy is the same file, so
changing both sides counts once. The pairs are declared in one checked-in
registry, `.claude-plugin/shared-copies.json`: one JSON object whose `copies`
is an array of two-element arrays of repo-relative paths. The script reads it
as it reads the marketplace manifest — the default path under the working
directory, `--copies` to name another, and a missing default file meaning no
pairs; an explicit `--copies` that is missing is a usage error (exit 2), and a
registry of any other shape a runtime error (exit 3). A pair is *listed* when
the inventory lists both of its paths; listing one side alone changes nothing.
A plugin is *copy-only* when it owns a side of a listed pair and every file it
owns in the inventory is either such a side or its own
`<plugin>/.claude-plugin/plugin.json`, the version bump every content change
carries. Copy-only plugins take no part in the plugin trigger, which is judged,
with the primary plugin, among the plugins that remain. When every owning
plugin is copy-only the trigger cannot fire, and `primary_plugin` is the one
owning the most files, a tie going to the first in name order. A plugin with
any other owned file is not copy-only and counts in full. Every path still
counts toward the file total and the bootstrap rule. The verdict's
`shared_copies` counts the listed pair sides in copy-only plugins other than
the primary plugin. `tests/shared-copies-sweep.bats` asserts that every
registered pair is byte-identical on the tree, so the registry cannot list two
files that differ.

**Telemetry.** Every verdict appends one `kind: "run"` record on the
`story-preflight` pipeline — an open identifier, so no schema change — through
the shared emitter, with `ts` stamping the pre-flight's start and `wall_s`
measuring it, the human's answer included. A stop leaves no PR and no review loop, so a standalone run
record is the only one that can carry it. The payload comes from
`build-story-preflight-telemetry-record.zsh` — its state is the verdict itself —
which owns the outcome mapping (`pass`
and `overridden` → `success`, `stop` → `parked`) and refuses to record a pass
as an override:

| Key | Value |
|---|---|
| `verdict` | `pass` \| `stop` \| `overridden` — `overridden` only from an explicit human answer, never from silence, a timeout or an absent human |
| `triggers` | the subset of `files`, `plugin`, `bootstrap-straddle` that fired |
| `files` | the inventory's distinct file count |
| `plugins` | the number of distinct owning plugins |
| `override_by` | `"human"` on `overridden`, else `null` |
| `readiness_cache` | optional (#2955): step 0b's `{hits, misses, miss_reasons}` from `readiness-cache-plan.zsh`, passed with `--readiness-cache` — whether the story's readiness verdict came from its stamp or from a fresh gate, and why it missed. Absent when 0b's planner failed. The builder refuses an object whose `miss_reasons` do not sum to `misses` |

In the Single-issue flow the record is parented to the run (`parent_run_id`)
and sent to the run's sink — for an E3 child, the child run E3 started (#1227),
so it lands in the epic's sink too. The join
runs one way, through `parent_run_id`: the story record lists only its review
loops, so this stream is an exception to rule 4 of *Per-pipeline telemetry
instrumentation*. A split ends the run under its `failed` row, since the story
record has no split outcome; the pre-flight record is where the `parked` lives.
Before #2940 retired the override, a stop whose human narrowed the plan was
followed by a second verdict for the same run, so count parked *runs* by the
last pre-flight record under each `parent_run_id`.

**The park carries its inventory (#2602).** The park's `size pre-flight: SPLIT`
comment ends with a hidden `<!-- size-preflight-inventory/v1: {…} -->` marker
holding the plan inventory that stopped, because that plan otherwise stays on
the un-pushed branch. `/development:refine-issue` reads it with
`development/skills/refine-issue/scripts/read-split-park.zsh`: the `needs-split`
label is the switch, and the newest size pre-flight comment is the evidence.
A newest `SPLIT` is a live size objection, re-sized with `size-check.zsh`. A
newest `OVERRIDDEN`, or no such comment, means the label is stale. A missing
or unusable marker falls back to the comment's triggers and counts. While the
objection is open the skill offers no `READY` shortcut and asks for a split.
It never sets or clears `needs-split` itself.

**Validating a split (#2584).** When a stop is split unattended (#2578), a
subagent proposes the grouping, and
`development/skills/resolve-issue/scripts/plan-story-split.zsh` checks the
proposal before anything is filed. It takes the story, the proposal (children
with title, body, assigned criteria, declared files and `blocked_by`) and,
optionally, the original inventory. It enforces four invariants:

- every acceptance criterion of the original, from its story-spec block or else
  its `## Acceptance criteria` checkboxes, lands in exactly one child, verbatim,
  and every child carries at least one;
- every child's inventory passes this pre-flight;
- every file of the original inventory lands in some child;
- a child is blocked only by an earlier one, so the order is acyclic.

It never invents a grouping and files nothing. A plan that breaks an invariant
exits 1, naming each gap.

## Review dossier + Approver re-ingest (#563)

The PR is the durable audit record for why auto-merge happened, so a `CONVERGED`
loop's history lands in it — human-readable for reviewers, machine-readable for
the Approver. `build-dossier.zsh` turns the loop's status JSON (which now retains
every round's changelist in `round_changelists`, so the per-dimension detail a
converged clean final round lacks is still available) into two things appended to
the PR body by `open-pr`:

1. a **"Review dossier"** section — rounds run, per-round blockers found & fixed,
   dimensions reviewed — the #449 core five plus any panel-specific dimension
   that reported findings (a CLEAN non-core one is dropped, #1148) — each
   `clean` or with a fixed count, the risk-demoted table (#1921), the
   **Suggested follow-ups**, and the reviewers who contributed. Since #3170 the
   section renders no waived-suggestion list and no suggestion count: a round
   line reads `- Round N: X blocking` (plus `, Y conflict(s)` when Y > 0) and a
   non-clean dimension line `X blocking found & fixed`, so a dimension whose only
   findings are kept Lows reads `0 blocking found & fixed`. The *Suggested
   follow-ups* section sits after the risk-demoted table and before the
   Reviewers line, and appears only when it has an entry: one line per Low whose
   `description` has a line beginning `follow-up:` — `file:line`, the dimension
   in square brackets, then the rest of the first such line, neutralised as
   untrusted text — one per finding, followed across rounds as the risk-demoted
   table follows it, at its latest line and text.
   An item risk-demoted in its latest occurrence is listed only in its table. A
   `decides:` Low with no `follow-up:` line is not rendered at all. Since #1435 each dimension also carries `open`: the blockers
   still open in the status's `final_changelist.blocking` when the PR was
   opened. Since `CONVERGED` is the only ending that opens a PR (#2580), the
   loop always ends with an empty final changelist, and `build-dossier.zsh` refuses
   anything else (#2599) — so every dossier it emits reports `open` 0, and the
   section has no "still open" rendering and no residue paragraph. The field
   stays because the Approver backstops read it: `approver-policy-core` treats
   `open > 0` as a `REQUEST_CHANGES` finding with confidence capped at `LOW`
   (#2586), since such a dossier was not produced by a converged loop or does not
   describe this PR. The script also **refuses** a `--status` naming a
   non-PR-opening **or non-terminal** status (exit 1) — the escalations, `ERROR`,
   `STALE_FINDINGS`, and `AWAITING_FIX`, which step mode rewrites over the status
   file every round and is therefore the likeliest one handed over by mistake:
   each carries blockers by construction, so it would otherwise render a dossier
   attesting to a merge that never happened; and
2. a hidden `<!-- review-dossier: {…} -->` JSON block, dimension-tagged the same
   way. #3170 left its shape unchanged: `waived_low` still holds every Low —
   follow-up, `decides:` and risk-demoted alike — and
   `dimensions.<lens>.suggestions` and `risk_demoted` keep their keys and
   derivation.

The Approver re-ingests the hidden block **the same way maintenance re-ingests
Approver findings** — via the shared `approver-policy-core` (#555), so all four
language Approvers get it without per-agent edits. A `clean` dimension lowers
that lens's residual-risk weight (the panel already looked and found nothing); a
non-clean dimension is where to look hardest; `waived_low` is context, never a
`REQUEST_CHANGES` on its own. A PR **without** a dossier (`--no-review`, or a
human-authored PR) is judged exactly as before — `build-dossier.zsh` emits
nothing, so the body and the Approver's behavior are unchanged.

**`build-dossier.zsh --status FILE` reads one status JSON (#3131).** It once
also took a promotion phase's status file and the human's selection, and merged
that suggestion-promotion phase (#994, #1064) into the same section and block.
No run produces either file any more, so both flags are refused as unknown options (exit 2), and the dossier
neither prints a promotion paragraph nor follows items across two phases. The
risk-demoted table (`demoted: true`, #1921) is unchanged by either change.

The status input is validated strictly: it must be a regular non-empty file
holding exactly ONE JSON object, so a `null`-holding, multi-object or directory
operand is exit 1 rather than a silent exit-0-with-no-output; the human section
is buffered and printed once, so **any** non-zero exit emits nothing on stdout,
which is what makes "empty output at exit 0 after a known round" diagnosable at
the call sites. A Low that a later round re-reports at a drifted line is listed
at both lines in `waived_low`, which is deduped on
`[file, line, dimension, title]` alone; *Suggested follow-ups* lists it once.

## Typed escalation path (#564)

Escalation quality decides whether a human interruption costs two minutes or an
afternoon, so every **terminal escalation** exit (`ESCALATE_*` /
`BUDGET_EXHAUSTED`) produces exactly **one**
decision-ready artifact and nothing else — the non-terminal `AWAITING_FIX` /
`STALE_FINDINGS` exits and the operational `ERROR` exit never produce a
comment (they resume the loop or are reported in-session; see the state
machine above). `build-escalation.zsh` turns the loop's
status JSON into an issue-comment body: a typed header (the escalation type), a
one-line summary, a type-specific detail block (the conflicting dimensions / the
non-converging blocker / the remaining blockers, severity rendered in the
user-facing `Critical`/`Warning`/`Suggestion` vocabulary, with any
`possible_false_trip` match flagged / the dispatch error), the round
history one line each, a **per-round progress table** (#969) — Critical /
Warning / Suggestion, new / carried, fixed-since-prior, derived
from `.round_changelists`; stamp-less cells degrade to `–` — a **convergence
assessment** (the blocking series, whether the trend and the carried/false-trip
split make another round likely to help), and **2–3 concrete options**
tailored to the type (pick a
winner, reconcile, split; unblock, waive, split; extend, triage, split; name the
language, skip review, add support). A trailing `<!-- review-loop-escalation:
<STATUS> -->` marker makes the comment machine-findable. `--format summary`
renders the same computed data conversationally for the interactive extension
(no options list, no branch note, no marker), plus `--grants N` — the
extension's consumed-grants count against the soft cap — so the human decides
at the grant prompt from one source of truth.

The skill then: pushes the branch as the bot so the diff-so-far is linkable but
**creates no PR object** (a draft would trigger CI and defeat the local loop);
posts the comment; and applies the `needs-human-decision` label idempotently (the
`ensure_label` idiom — no bootstrap labels manifest exists). The **resume path**
closes the loop: the human answers in the thread and re-runs
`/development:resolve-issue <N>`; because the implement step and the readiness
gate read the issue's *comments*, the decision becomes implementation context and
the next run can converge. No PR exists until it does.

## Issue types (#3619)

Every issue a person files has one of four types, and carries **at most one**
type label saying which (epic #3196):

- `type:feature`, colour `a2eeef`: Something a user can see or do
- `type:enabler`, colour `5319e7`: Work no user sees that keeps the product on
  its target architecture
- `type:bug`, colour `d73a4a`: It does not do what was specified
- `type:idea`, colour `fbca04`: A thought, not yet analysed; invisible to the
  roadmap until promoted

The label is applied by the issue form the issue was filed through — bootstrap
ships one form per type under `.github/ISSUE_TEMPLATE/`, each applying exactly
its own label and nothing else — and bootstrap's Step 4b.5 creates the labels
with `development/skills/bootstrap/scripts/ensure-type-labels.zsh`, which only
ever creates: an existing label, GitHub's default `bug` and `enhancement`
included, is never recoloured, renamed or deleted. An issue with no type label
is untyped, not an error. `epic` stays a container for any type, and the issues
the pipeline files itself (`test-case`, `review-residue`) take no type label.
Readers that key on a type match these label names exactly.

An Idea can also be filed without the form: `/product:capture-idea` (#3620)
files a sentence or two as one issue labelled `type:idea` and nothing else,
with no interview and no readiness gate. When the repo lacks the label, it
creates it with the colour and description above, from its own copy in
`product/skills/capture-idea/scripts/capture-idea.zsh`, since `product` never
reaches into `development`; `tests/product-capture-idea.bats` keeps that copy
equal to `ensure-type-labels.zsh`'s.

**The refinement path an issue takes (#3601).**
`development/skills/refine-issue/scripts/issue-path.zsh` reads an issue's type
label and its native parent's, and reports one of five paths: `feature` (the
issue carries `type:feature`), `feature-story` (its native parent in the same
repository carries `type:feature`), `enabler`, `bug`, or `legacy` (anything
else, a `type:idea` included). `refine-issue` and `story-readiness` both branch
on it. A `feature` or `feature-story` issue takes the technical stage: it starts
from the Feature's Defined definition (*The gate and Defined*), asks the product
owner nothing, and its stories trace each criterion back to the definition. An
untyped issue takes today's flow, unchanged.

An issue labelled `type:bug` is reported by `issue-path.zsh` as `bug`, takes
today's attended refine-issue flow unchanged, and is judged by story-readiness
exactly as a `legacy` story: its `bug-spec/v1` is its definition.

**Architecture gaps and the Enabler (#3602).** An issue labelled
`type:enabler` is reported as `enabler` and takes the unattended technical
stage too. It has no product stage: its definition is the target-architecture
clause or change-log entry that calls for it (*Target architecture contract*).
`development/skills/refine-issue/scripts/enabler-grounding.zsh` calls it
**grounded** when its body names, as a word of its own, the `TA-<n>` id of an
`active` clause or the `TC-<yyyy>-<mm>-<n>` id of a change the repo's target
architecture holds; with no target architecture nothing grounds it.
story-readiness fails check 2 on an ungrounded Enabler, and refine-issue never
sends it to the product owner: it becomes an architecture gap asking the
architect to ground it or drop it. A gap — a "how" that neither the linked
documents nor a family default answers (*Decision rights*) — is filed by
`development/skills/refine-issue/scripts/file-architecture-gap.zsh` as one
issue labelled `architecture-gap`, carrying the question and its
`proposed_doc_change`, and the story gets a native `blockedBy` edge to it, so
it resumes by the ordinary dependency rule once the gap issue is closed. The
same question, its whitespace squeezed, is one gap: a hidden
`<!-- architecture-gap/v1 key=<sha256> -->` marker lets a re-run reuse the open
gap issue instead of filing another. An issue filed whose edge was not added is
reported as a partial failure naming the issue (exit 5). Nothing on this path
asks anyone a question.

*Rationale:* GitHub's native issue types are not used. Labels and forms work
identically on personal and organisation accounts. Native types do not: this
repo's account offers only Task, Bug and Feature, with no Enabler or Idea, and
whether a personal account can add types of its own is unverified. A label is
also what `gh issue list --label` and a project board's filters already read.

## Issue-dependency model (#583)

**GitHub-native `blockedBy` relationships are the single source of truth for
issue dependencies.** Prose ("depends on #M", "after #M") is advisory at best:
nothing can enforce it, and it drifts. So the contract is:

- **Declare it or it doesn't exist.** A dependency required to start must be a
  native *blocked-by* relationship on the issue (queryable via GraphQL:
  `blockedBy` / `blocking` / `issueDependenciesSummary`, alongside `subIssues` /
  `trackedIssues` for hierarchy). The `story-readiness` gate enforces the
  declaration: a prose-implied dependency with no corresponding native
  relationship is a `NEEDS_REFINEMENT` reason ("declare #M as a blocked-by
  relationship"), never something the gate silently infers.
- **No second machine-readable copy.** The `story-spec` block (#574) carries
  **no** `dependencies` field — that was a deliberate cut, not an omission. Two
  machine-readable copies of the same fact would drift; the AI reads
  dependencies only the native way.
- **One shared reader.** Every consumer — the readiness gate, the single-issue
  dependency precheck (#585), the epic-as-dependency recursion (#587) — reads
  through `development/skills/resolve-issue/scripts/read-dependencies.zsh`, so
  traversal, classification, and cycle semantics cannot drift between them.
- **Refinement and splitting declare prerequisites natively (#2947).** Every
  prerequisite `refine-issue` finds — named in the prose, or raised by the
  gate as a prose-only dependency — and every order a split states between its
  children becomes a native edge, never prose alone, so the re-gate passes
  check 3 with no manual `gh api` call. The refiner returns them as
  `proposed_blocked_by` (a single story) and `proposed_split[].blocked_by` (a
  sibling's 0-based index, or `#N` / `owner/repo#N`). After Step 3's
  write-back, `development/skills/refine-issue/scripts/add-blocked-by-edges.zsh`
  adds the approved edges: idempotent, it skips an edge that exists and
  refuses one that would close a cycle, checked through the shared reader.
  `file-split-children.zsh` refuses a sibling cycle or an out-of-plan index
  before any write; after filing every child it adds each child's edges, and
  copies each **open** blocker of the original onto every child whose
  `blocked_by` names no sibling — the children that start the split's order
  inherit them, the rest reach them through their sibling. An edge that cannot
  be added is reported, never dropped. Only stated prerequisites are declared:
  no edge is inferred (file overlap stays E2's to serialise), and refinement
  never removes one. The unattended follow-up mode and a chained refinement add
  the same edges with no prompt, under their own approval rules.

The helper (`read-dependencies.zsh --repo OWNER/NAME --issue N`) emits one JSON
object: the issue's **transitive** open blockers (`blocked`, `open_blockers`),
every distinct blocker reached with `state`/`open`/`depth` (the **shortest**
distance from the named issue, so `depth: 1` means "direct blocker"; it is a
hint for ordering remediation, not a topological order — the recursive step-0a
re-entry is what guarantees a rung is ready) and a `kind` of
`epic` (native sub-issues (#802), the `epic` label, tracked issues, or a
**child task list**) vs `issue` — the hook #587 uses to require a whole epic
resolved before its dependent. **Only the first two sources are decisive on
their own.** Native sub-issues and the `epic` label are proof; both
**body-derived** sources — the child task list, which is the shape classifier,
and `trackedIssuesCount`, which GitHub derives from body checkbox items under
a rule this repo does not control — carry the intent half below, exactly as
step 0 does. State the source when you act on a `kind`, so which half applies
is never guesswork — and
**cycles reported explicitly** as the paths that closed them, plus
`truncated: true` **only** when a node reached at the `--max-depth` cap
(default 20) still had unread `blockedBy` edges — a leaf at the cap left
nothing unread and reports `false`. When it *is* true the blocker set is a
**floor**, never a complete answer; when it is false the walk enumerated
everything. Hitting the cap is not by itself evidence of incompleteness. A CLOSED blocker
is recorded but not recursed into: a met prerequisite's own history can't block
anything. A `blockedBy` edge may point at **another repository**, and the
reader is bound to one — so cross-repo blockers are split out into
`foreign_blockers` (`{ref: "owner/name#M", open}`, deduped by the *slug-qualified*
ref) rather than re-resolved as bare numbers against `--repo`, which would look
up whichever same-repo issue happened to share the number. They are never
traversed, but an **open** one still sets `blocked`: a gate that cannot verify
must never report ready. `read-sub-issues.zsh` handles the identical hazard for
the sub-issue relation, and `backfill-sub-issues.zsh` for the attached-children
list — a bare number is only meaningful inside its own repo. `GH_BIN` is the test seam; exit codes are 0 (result), 2 (usage),
1 (gh/GraphQL/jq failure, or a nonexistent issue).

- **A child task list is a checkbox line whose content *starts with* an issue
  reference** (#1260) — `- [ ] #N` or `- [x] owner/repo#N`, GitHub's own
  task-list-to-sub-issue shape, and how every real epic here writes its
  children (`- [ ] #687 — description`). A checkbox that merely **mentions** an
  issue somewhere in its text is an **acceptance criterion**, not a child
  declaration; counting those made a well-specified single story classify as an
  epic, so the better the story, the more likely it misfired. Lines inside
  fenced code blocks are ignored, so an issue that *quotes* an epic task list is
  not itself read as an epic.
- **The shape rule is necessary but not sufficient — the skills add intent.**
  The script matches a *shape*; it cannot read intent, so a criterion phrased
  with the ref at the head of the item (`- [ ] #937's seam is implemented`)
  still matches. Whether that line is a child **declaration** — it declares the
  referenced issue as this epic's work — or a criterion **about** it is the
  reader's judgment, and **all three** consumers of the classifier apply it on
  top of the shape rule: `resolve-issue` **step 0**, `resolve-issue` **step
  0a** — where the same classifier sets a *blocker's* `kind`, so an epic-kind
  blocker's remediation rung is confirmed before the Epic flow runs on it —
  and `refine-issue` **step 0**, plus each skill's **forward vet** (E1 /
  step 1). Never treat a shape match alone as proof of an epic: doing so
  reintroduces #1260's defect for the one family of criteria the narrowing
  cannot exclude by shape, and E1's live backfill would then **misparent** the
  cited issue under the story. Conversely, never relax the *script* toward
  intent — the two-sided invariant below is stated over the shape rule, and a
  script that guessed intent would break it in both directions.
- **Classification and migration are two rules with two owners.** The rule
  above is the **classification** rule (*is this an epic at all?*) and is
  start-anchored. `backfill-sub-issues.zsh` owns the **migration** rule (*which
  refs get attached as native sub-issues*) and is deliberately **looser on ref
  position** — it takes the first ref anywhere on a checkbox line, so a context
  ref is put in front of whoever vets its `--dry-run` plan (E1 requires that
  vet on autonomous runs too) instead of being dropped silently.
- **They are not the same rule; they satisfy a two-sided invariant.** *(a)*
  Every line the classifier calls a child, the backfill must also resolve a ref
  from — attaching it, or reporting it in `skipped_cross_repo` /
  `skipped_self_ref`, never dropping it silently — otherwise an epic is
  detected and then migrates nothing. *(b)*
  Every line the classifier ignores as fenced, the backfill must ignore too —
  otherwise it migrates a quoted ref and **misparents** it, and GitHub allows
  one parent only. Direction (a) is why a bare **issue-URL** child
  (`- [ ] https://github.com/o/r/issues/N`) and an **ordered-list** checkbox
  (`1. [ ] #N`) are **not** detected — the backfill's parser can migrate
  neither — and why the blank classes around the bullet are identical in both,
  spelled `[ \t]` and never `[[:blank:]]` (jq's Oniguruma reads a POSIX class
  as Unicode-aware while awk's is ASCII, so the same spelling would denote
  different sets). The trailing **word boundary** after the ref is likewise
  shared **for ASCII** — Oniguruma's `\b` on one side, awk's ASCII test on the
  other; a ref glued to a *non-ASCII* word character is refused by the
  classifier only, which is the stricter direction and so violates neither
  invariant. Two refs the backfill resolves but
  deliberately does **not**
  attach — a genuinely cross-repo ref, and a self-reference to the epic — mean
  a body made only of those is an epic here with an **empty** migration plan,
  which is why E1 halts on an empty plan rather than reading exit 0 as done.
  Direction (b) is why both skip ``` and ~~~ fences, and why both track the
  fence **opener** (character + run length) rather than toggling a flag: a bare
  toggle lets the ``` inside a ````-fenced example close the outer block, and
  the quoted `- [ ] #N` lines below it are then read as real children.
- **Per-shape record — the single place the SKILLS read this split from.** Both
  skills point here rather than restating it, because a restatement drifts the
  moment the rule is refined. The two script headers still state their own side
  locally (each is the file a maintainer edits), so a change to the split must
  update this record **and** both headers in the same change. Shapes the **backfill cannot migrate**, so the
  classifier must not detect them (direction (a)): a bare **issue URL** (no
  `#N`), an **ordered-list** checkbox (bullet outside `[-*+]`), and a ref
  glued to a following **ASCII** word character (the shared boundary rejects
  *that* ref — note the migrator keeps scanning the same line, so a later
  boundary-terminated ref on it can still reach `would_add` and trip the
  **forward** vet rather than the reverse one). Shapes the **backfill would migrate**, which the classifier refuses
  anyway as a deliberate one-sided strictness: a **decorated** ref
  (`- [ ] **#687**`, `- [ ] [#687](url)`), a ref glued to the **checkbox**
  (`- [ ]#687` — the classifier requires a blank there, the backfill does
  not), and a ref glued to a **non-ASCII** word character (Oniguruma's `\b` is
  Unicode-aware, awk's test is ASCII). All are strictly stricter, so (a) holds.
  Two further refs are child lines to **both** rules but are resolved and then
  deliberately **not attached**, and so are reported rather than dropped: a
  genuinely **cross-repo** ref (`skipped_cross_repo`) and a **self-reference**
  to the epic (`skipped_self_ref` — an issue cannot parent itself). E1's
  reverse vet reads both arrays. A self-reference is judged by its **body
  line**: the epic's own **tracker** line is expected and halts nothing, while
  a line that reads as a **child declaration** carrying the epic's own number
  is a *mistyped child* and **halts as case 4 does** — the array itself cannot
  tell them apart, since it holds that number at most once. **Known gap, out of scope
  for #1260:** neither parser understands an **indented code block** (4+
  spaces) — the other standard way to quote an epic body — so a task list
  quoted that way is still read as real by both. That is not an invariant
  violation (they agree), and closing it needs list-context tracking in both.
  Widening a shape in either direction means changing **both** scripts in one
  change, with a test on each side.

**The enforcement point is `dependency-precheck.zsh` (#585)** — step 0a of the
single-issue flow, before the readiness gate and before any branch exists. It
wraps the reader into one typed decision (`DEPS_BIN` seam): `PROCEED` (exit 0)
only when no open blocker exists **and the walk actually finished**;
`REJECT_BLOCKED` (10) with a ready-to-post
argumentation naming every open blocker; `REJECT_CYCLE` (11) when the graph
contains a cycle — the cycle wins over the blocker list, because "resolve these
first" can never be satisfied. `REJECT_BLOCKED` **also fires on a `truncated`
traversal with an empty finding set** — an empty result after the depth cap is
evidence of not having looked, the same fail-closed rule as an open cross-repo
blocker — **and when the reader itself reports `blocked` for a reason none of
the gate's own counts names**: the shared verdict is *consumed*, not merely
re-derived, so a new reader reason rejects by default instead of silently
proceeding. Both of those **name no blocker and are not remediable**: there is
no rung to run, so the skill reports the cause and stops rather than offering
remediation. The skill splits on whether an **open** blocker was enumerated
**in `blockers`**, not on the arrays being non-empty — the rendered comment
uses the same `open` test, so a document listing only closed blockers is the
no-rung shape too. A
rejection whose only OPEN blockers are **foreign** is the **third** no-rung
shape: `foreign_blockers` carry no `depth`, are never traversed, and lie
outside the session's repo, so the chain — which is the `blockers` array only —
is empty and the offer is withheld; the skill reports the refs as unresolvable
here and stops. **Only an open entry in `blockers` is a rung.**
Every predicate is one checked jq call over a **shape-asserted**
document — `.cycles | length` on a missing key is 0, not an error, so a
well-formed document that is not the reader's contract would otherwise read as
"no findings". A gate whose decision can
fall through to `PROCEED` when its own tooling fails is worse than no gate. Like the readiness gate it performs no GitHub
writes; the skill posts. In **autonomous** runs (maintenance pipeline,
epic-driven resolve) a rejection posts the comment, applies the `blocked` label,
and stops — an unattended run never auto-chains into resolving the blocker
itself. **A human-started run is the exception (#2941)**: whatever its session
mode, it takes *resolve blocker + named issue* without asking. Its root clears
the chain deepest-first, one step per blocker, and builds the named issue after
a re-verified `PROCEED`. At the first blocker that cannot finish, it stops the
whole run with one `blockers first stopped:` comment and the `blocked` label
(`reference/interactive/blockers-first.md`). A `--resume` run does not chain,
so it keeps its session mode's arm. In **interactive**
runs the skill layers guided remediation on top
(#586): the human explicitly chooses *resolve blocker + named issue* or
*just the blocker* (declining stops); plain-issue chains resolve
**deepest-first**, each blocker through the full single-issue flow (one PR per
blocker, merged before its dependent branches), with closure **re-verified by
re-running the precheck** before the named issue proceeds. Cycles are never
remediated (a relationship edit is the human's call). An **epic-kind blocker
whose `kind` is confirmed by the intent half** — native sub-issues or the
`epic` label are proof on their own; a **body** signal, and equally a
**tracked-issues** one (GitHub derives it from the same checkbox lines), only
when a checkbox line is a child *declaration* — **remediates as a whole**
(#587): its rung
runs the full epic flow — all
children plus the holistic E4 verification and the explicit E5 close, reused
as written — and the dependent stays queued until the blocking epic is
**closed**, not merely children-merged; autonomous runs still reject +
escalate rather than auto-running the epic. A blocker reported `kind: "epic"`
that **fails** that confirmation has two *nameable* causes plus a catch-all.
Its only checkbox refs are
acceptance **criteria** → an ordinary single-issue rung: running the epic flow
on it would end in E1's `total: 0` halt posting a decomposition complaint on a
well-specified story, leaving the blocker unresolved and the dependent blocked.
Its children are in a **near-miss shape** (tracked issues report it as an epic
because GitHub's task-list tracking is looser than the shape rule) → a real
**undecomposed** epic: halt that rung and ask for native sub-issues, never a
single-issue rung, which would implement an epic body as one PR. **Anything
else** — including a failed fetch, or a body that cannot be judged either way —
→ **ask the human**; never guess a rung. Forcing an unjudgeable blocker into
one of the two named causes either implements a genuine epic as one PR or halts
a well-specified story.

## Epic→child model (#802)

**GitHub-native sub-issues are the single source of truth for epic→child
parenthood** — the same contract the dependency model above established for
`blockedBy` (#583): declare it natively or it doesn't exist. An epic's markdown
task list (`- [ ] #N`) stays in the body as the **human-readable view** — it
renders, people read it — but it is never authoritative, exactly as prose
dependencies stopped being after #583.

- **Parenthood ≠ dependency — two relationships, two owners.** A native
  sub-issue says a child is *part of* an epic; `blockedBy` says an issue
  *waits for* something. They never substitute for each other: sequencing
  between an epic's children is still declared as `blockedBy` edges and
  enforced by the dependency precheck (#585), while membership — what E1
  enumerates, what the terminal case counts — is read only from sub-issues.
  #583's model is unchanged by this contract.
- **Why native wins over markdown.** Markdown parsing cannot distinguish "no
  children were ever filed" from "all children are closed" — both enumerate
  zero, which is exactly how #798's terminal case closed a never-started epic.
  `subIssuesSummary { total, completed }` answers it deterministically:
  `total: 0` never proceeds as-is (backfill or halt — see the backfill bullet below), `completed < total` is *in progress*,
  `completed == total > 0` is *genuinely done* (E4 → E5) — unless the body
  also holds inline slices, which each need a confirmed merged PR first. And the reverse
  lookup — which epic does this child belong to — is a single GraphQL query
  (`Issue.parent`, GraphQL-only; the REST issue payload has no parent field)
  instead of a scan over every epic's body.
- **One shared reader.** Every parenthood consumer — resolve-issue's E1 (and
  its step-0 epic classification), refine-issue's epic walk
  (`list-refinement-children.zsh`, via its `SUBISSUES_BIN` seam) — reads
  through `development/skills/resolve-issue/scripts/read-sub-issues.zsh`, so
  enumeration semantics cannot drift between them. `--epic N` emits the native
  children in sub-issue order plus `summary`; `--child N` emits the parent or
  takes the **typed no-parent exit 3**. `GH_BIN` is the test seam; exits are
  0 (result), 2 (usage), 3 (no parent, `--child` only), 1 (gh/GraphQL failure
  or nonexistent issue).
- **The backfill (one-time migration).**
  `development/skills/resolve-issue/scripts/backfill-sub-issues.zsh --repo R
  --epic N [--dry-run]` converts an existing epic's markdown task-list
  children into native sub-issues — idempotent (already-attached children are
  skipped; a second run is a no-op), dry-run-able, cross-repo refs and
  self-references reported
  but never migrated. The migration hazard it exists for: a native-only reader
  meeting an un-backfilled epic enumerates zero children and would look
  never-decomposed — which is why E1's `total: 0` branch **never proceeds
  as-is**: when the body still holds `- [ ] #N` **child declarations** — checkbox
  content starting with the ref, outside any fence, per the classification rule
  in *Issue-dependency model* above, **and** declaring that issue as the epic's
  work per the intent half; never criteria stating a condition about an issue,
  which fail the intent half even when they match the shape —
  it runs this backfill (dry-run vetted) and, only on a clean fully-accounted
  run, re-reads and continues; otherwise it **halts** rather than ever
  concluding "done". Its **four dry-run halts**, all before any write, are: a
  `would_add` holding a ref that is **not** a child line by that rule; a plan
  that is **empty**, meaning the lines read as children are not migratable
  ones; **cross-repo leftovers**; and a child-shaped body line the backfill
  resolved no ref from (E1's **reverse** vet). Those four, plus a
  **dry-run exit 1** (broken tooling, which is not a plan at all — exit 2 is
  the caller's own bad invocation, fixed and re-run, never a halt), a
  `skipped_self_ref` entry whose body line reads as a **child declaration**
  rather than a tracker (a mistyped child, halted as case 4), and the
  **post-live-run halt** (a partial or failed backfill), are the
  backfill-path halts; E1's *classification* halts
  — an unrealized inline slice, **no task list at all**, a task list written
  only in a near-miss shape, and any body shape matching none of its cases —
  are listed with the cases themselves, and never reach the backfill. New epics declare children natively from
  the start; the backfill is for the pre-#802 stock.

### `follow-up-origin/v1` — where a pipeline-filed follow-up came from (#2581)

Some follow-up issues are filed by the pipeline itself, not by a person. Each
one carries a machine-readable link to the story it came from, the slice of
that story it covers, and the source story's PR, so a later run can refine it
unattended from the source's context.

- **Home.** The record lives in **one comment** on the follow-up, never in its body:
  auto-refinement (#2588) rewrites the body. The comment is a visible one-line
  summary (`Filed by /development:resolve-issue from #<source>` plus `, PR
  #<pr>.` or `; PR not opened yet.`), the marker `<!-- follow-up-origin/v1 -->`,
  and a fenced JSON record.
- **Fields.** `schema` (`"follow-up-origin/v1"`), `kind` (`"split-child"` |
  `"parked-finding"`), `source` (`{repo: "owner/name", issue}`), `pr` (the
  **source story's** PR number, or `null`), and exactly one of `seam` and
  `finding`, matching `kind`. A split child's `seam` is `{child, of, criteria}`,
  where `criteria` is the source's acceptance criteria assigned to that child,
  verbatim. A parked finding's `finding` is `{file, line, dimension, title,
  round}`, the identity `consolidate-findings.zsh` uses.
- **Two producers and one reader.** The fix pass posts a `parked-finding` record
  when it files a parked finding's follow-up mid-loop, with `pr: null`
  (`reference/review-loop/briefs/fix.md`, pointed at from
  `exit-20-awaiting-fix.md`). `resolve-issue` §6 then
  sets `pr` on those follow-ups once the PR opens. #2578 posts a `split-child`
  record for each child it files. #2588 reads the record to refine the
  follow-up.
- **The helper.** `development/skills/resolve-issue/scripts/follow-up-origin.zsh`
  makes no GitHub calls. It renders the comment, parses it back to the record,
  sets `pr`, and lists the issues a work-dir's `- parked:` notes name. Setting
  the PR that is already set returns the comment byte for byte, so the §6 update
  is idempotent. It refuses a different, already-set PR, and any `split-child`
  record, whose source story is split before it is implemented and never gets
  a PR of its own.

### The unattended follow-up mode — `refine-issue --follow-up` (#2588)

The reader of that record. A pipeline-filed follow-up arrives `needs-refinement`,
but its source story was refined well enough to build, so `resolve-issue` runs
`/development:refine-issue <issue> --follow-up` on each one before its record,
without asking, in every session mode (#2903). **A human-started chain is the
exception (#2942):** its root queues each follow-up in the chain queue, refines
it in the chained mode and resolves it, through every generation, and a park
there stops the run (`reference/checkpoint.md`, *The chain queue*). A
pipeline-started run keeps this mode and writes no queue file.
Every decision is `development/skills/refine-issue/scripts/follow-up-auto-refine.zsh`'s,
a script with no GitHub calls.

- **Eligibility.** The follow-up carries an origin record and no
  `<!-- refine-auto: follow-up-origin/v1 -->` comment yet (one attempt per
  follow-up), and its source carries no origin record. A follow-up filed while
  resolving a follow-up is second generation and stays for a human.
  Auto-refinement never splits. A follow-up refined in the chained mode
  (#2939, below) is not this mode: it still receives its seed, and the
  already-attempted and second-generation refusals do not apply to it.
- **Trusted authors (#2645).** On a public repository anyone can comment, and
  this mode rewrites an issue body without a human approving the text. So an
  origin record or a refine-auto marker counts only in a comment whose
  `authorAssociation` is `OWNER`, `MEMBER` or `COLLABORATOR`, or whose author is
  the repository owner's Maintenance App as `claude-maintenance-<owner>[bot]`,
  the owner read from the comment's own `url`. No user account can hold a
  `[bot]` login, but one can hold the bare login `gh issue view` prints for an
  App, so the bare form is not trusted; the pipeline posts these comments with a
  collaborator's `gh` login. That holds on the follow-up and on the source
  alike. A planted record cannot steer the rewrite, and a planted marker cannot
  block it. Other comments are ignored, and `eligible` reports how many of them
  held a record or the marker as `ignored_untrusted`. A comment without
  `authorAssociation`, a bare body string included, is refused (exit 2) rather
  than trusted.
- **Seed.** `{origin, source: {number, title, prose, story_spec}}`, passed as the
  refiner's optional `seed` input: context below the issue body, never a human
  answer or a waiver. The seam or finding comes from the origin record alone.
- **Accept rule.** Per round: any question below the auto-accept threshold parks
  `needs-decision`; every objection resolved with no question left is
  **accept**; round 3 without that parks `deferred`; otherwise the refiner is
  called again with the automatic answers. An accepted draft is written back
  like a human-approved one, with `provenance.generated_by` naming the mode, and
  re-gated: `READY` removes `needs-refinement`. This accept stands in for the
  human's approval in this mode. Everywhere else auto-accept approves the
  rewrite only when it answered everything: an all-auto refinement (#2938) is
  written back without the approval prompt, and any other refinement waits for
  the human's approval of the exact rewrite. A chained refinement (#2939) is the
  other exception: it presents no approval prompt, because the human's relayed
  answers, the auto-accepted answers and the Decisions taken stand in for it.
- **Splits and test cases outside this mode (#2939).** This mode parks a
  size-check stop `deferred` and never splits. In every other refine-issue run,
  chained or direct, a size-check stop whose split names its children is filed
  without asking through `file-split-children.zsh`, and the filed children are
  walked in the same run; a split that names no children still asks to revise
  or park in a direct run, and stops a chained run. Step 2.5 files, edits and
  closes a story's test-case issues without asking in every run: the approval,
  or the write-back that replaces it, covers them.
- **Park routes.** A park takes refine-issue's typed parked exit with the label
  kept and no block written, so a human run resumes it; it never stops the
  calling run or its epic walk.
- **The record of it.** One comment per attempt — the marker, the source and
  its `prose_sha256`, the seam or finding, every automatic answer with its
  confidence, the threshold, the **accept score** (the lowest confidence, or
  `null` when nothing was answered automatically) and the outcome — and the
  `auto_refinement` telemetry key (*Refine-issue telemetry*).

### Step handoff contract (`step-handoff/v1`)

A step handoff is one JSON object the root writes for a step. Its fields are
schema ("step-handoff/v1"), issue (int ≥ 1, the issue the step works on),
chained_from (int ≥ 1, the root issue of the run), origin (human or pipeline),
scratch_dir (an absolute path) and answers, a list of {issue, question, answer}
entries. An entry's question is the question text of a pending ask entry,
verbatim, so a refinement matches each answer to the question it asked. A reader
requires the fields it reads and ignores keys it does not read, so other step
kinds may add fields. refine-issue's chained mode (#2939) reads it with
chain-result.zsh read-handoff.

A missing or malformed handoff is `read-handoff`'s exit 2, with one reason on
stderr, and the chained run then returns `stopped` with the reason "unreadable
step handoff". #2940 adopts this contract, unchanged, for resolve-issue's step
dispatch (*Step verdict contract*, below).

### Step verdict contract (#2940)

In a human-started `/development:resolve-issue` run, every unit of work is a
**step**: a fresh subagent the root dispatches — the named issue's own run, each
chained refinement and each E3 child's run. The root and a step exchange work
only through two files: the step handoff (step-handoff/v1 above, adopted
unchanged; a step kind other than a refinement adds only the fields it needs,
which a reader that does not read them ignores) and the **step verdict**. The
root reads only the verdict file; it never reads a step's transcript as its
result.

A step verdict is one JSON object written to `<scratch_dir>/step-<N>-verdict.json`.
Its fields are schema ("step-verdict/v1"), issue (int ≥ 1, the issue the step
worked on), verdict, follow_ups (the issues the step filed, a list of ints ≥ 1,
`[]` when none), optionally run_id (an issue-run step's own story run, or
`null` when it never reached `start`), and the fields its verdict value
carries:

| `verdict` | Carries |
|---|---|
| `done` | `pr`, the opened PR's number |
| `needs-refinement` | `reason`: `gate` (the §0b gate returned NEEDS_REFINEMENT) or `size` (the §2 size pre-flight stopped and parked) |
| `ready` | `risk` and `auto_accepted`, the chain-result `ready` document's fields |
| `split` | `children`, the chain-result `split` document's `children` (file-split-children.zsh's `filed` entries) |
| `blocked` | `blockers`, the open blockers the dependency precheck found |
| `round-requested` | `round` (int ≥ 1), the review round the step asks the root to launch, and `launch_input`, the absolute path of that round's launch input (#3493) |
| `questions-pending` | `questions`, `resume` and `round`, the chain-result `questions-pending` document's fields |
| `stopped` | `reason`, a non-blank string; an issue-run step's also carries `cause`: `escalation`, `clean-stop`, `tooling` or `failed`, which E3's triage of the child and the epic record's buckets read |

A refinement step ends with the verdict its chain-result outcome names (ready,
split, questions-pending or stopped) and copies that document's fields; an
issue-run step never ends ready or questions-pending. An issue-run step hands
each review round to the root with round-requested, which ends its dispatch but
not its run (#3493): only the root session can launch a workflow, so the root
launches the round, writes its result to the run's durable work-dir and
re-dispatches a fresh step whose handoff's resume is that result's absolute
path. A refinement step never ends round-requested. An issue-run step's verdict
also carries what an attended run would have put to a human, since a step never
asks (#3077): escalation, on a stopped verdict with cause clean-stop and on no
other, is the clean stop's payload — status, trigger (the marker's
convergence_failures), trend, carried_blockers, proposal ({recommend: grant, guidance or stop,
add, guidance: a draft or `null`}), work_dir and status_file — and
deferred, on any verdict but round-requested of a run whose review loop ran, holds
suggested_follow_ups ({title, body} each) and no other key: a suggestion the
run waived stays waived and is not handed back. A refinement step's verdict
carries neither. An attended root
offers the interactive extension on an escalation and, on a grant, re-dispatches
the step with the handoff's resume set to "clean_stop"; it asks one question per
step about filing the deferred follow-ups. An unattended root files every
suggested follow-up. The conductor reads a
verdict with jq against this table. A verdict file that is missing, not one JSON
object, or carries a value outside the table is not a result: a step that ends
its turn with no verdict file is messaged to carry on, not counted as failed;
that message lets the same agent finish its own unfinished work and is not a
retry or a recovery, and a retry or a recovery is a new dispatch, never a
resumed agent. A step
dispatches no further step, so the depth stays root (0) → step (1) → panel or
refiner (2) → reviewers (3). Each issue-run step emits its own story record,
parented to the root's run; a single-issue root's `run_id` is a correlation
key that groups them and has no record of its own, while an epic root's is the
epic record's, and so is a single-issue root's once a refinement splits its
issue: the chain run then becomes the epic run. Only the root asks the human: a `questions-pending`
verdict is relayed with AskUserQuestion, and the answers go into a fresh
handoff's `answers` with the same `scratch_dir` and `chained_from`. Each step
is dispatched as its own plugin agent (#3014): `development:resolve-step` for
an issue-run step and `development:refine-step` for a chained refinement. The
agent's definition carries the step's procedure and pins its model and tools;
the briefs, which name only the handoff and the root's flags, live in
`development/skills/resolve-issue/reference/chain-steps.md`.

### The chained refinement mode — `refine-issue --chained-from` (#2939)

A chained refinement returns one outcome document from chain-result.zsh, whose
outcome is ready, split, questions-pending or stopped. Each is a step verdict
value by the same name: a refinement step ends with the verdict its outcome
names, and never ends done, needs-refinement or blocked. ready carries the risk
and the auto-accepted answers, split the children filed, questions-pending the
pending ask entries and the resume-state path, and stopped the reason.

`/development:refine-issue <N> --chained-from <root> --handoff <file>` runs as a
fresh subagent of a resolve-issue run on `<root>`, and asks the human nothing
itself. A below-threshold intent or gap question ends the dispatch
`questions-pending`, with nothing written back and nothing posted; the run's
state waits in `<scratch_dir>/refine-<N>-resume.json`, and a re-dispatch whose
handoff answers the questions restores it and continues the refinement loop
without a new diagnosis. Once a run has reached 3 rounds, counted across
dispatches, whatever would start another round stops it with "no convergence within the round cap". A
converged draft is written back with `provenance.generated_by` ending
"via /development:resolve-issue". Only a dispatch that ends ready, split or
stopped emits refine-issue's telemetry record, its counters cumulative across
dispatches. Every document is printed by
`development/skills/refine-issue/scripts/chain-result.zsh emit`, which refuses
any other outcome with exit 2.

## Story-spec contract (`story-spec/v1`, #574)

The refinement phase (`/development:refine-issue`, epic #573) is where an AI has
its richest, verified understanding of a story. `story-spec/v1` **persists that
understanding as a durable, machine-readable spec on the issue**, so the
downstream implementer (`resolve-issue`) consumes a precise interface instead of
re-deriving everything from prose — while the prose stays foregrounded and
human-authoritative. The `story-readiness` agent (#559) both **emits** a proposed
block (part of its verdict) and **validates** an existing one against the prose.
It is not the only emitter: `issue-refiner` emits the block that `refine-issue`
actually writes back — which is why the worked example's `generated_by` names it,
and why only that agent populates `persona_derivations` (below).

### Where the block lives

Unlike `personas/v1` (a file in the target repo), the story-spec block lives **in
the GitHub issue body** — appended, collapsed, below the human prose:

```markdown
<!-- story-spec:prose:start -->
... the human-authoritative issue prose the block summarises ...
<!-- story-spec:prose:end -->

<details>
<summary>🤖 machine-readable story spec (<code>story-spec/v1</code>) — generated, do not hand-edit</summary>

<!-- the story-spec/v1 JSON block (schema below) goes here -->

</details>
```

The `story-spec:prose:start`/`:end` sentinels bound the prose the provenance hash
covers (below), exactly as `personas/v1` does. When `refine-issue` writes the
block, it wraps the (refined) issue prose in the sentinels; the block follows.

A story body does not list the files it will touch. The declared inventory is
derived when the story is sized, from the prose and `scope_boundaries.in`, which
names areas. A split child's inventory travels in the split payload, not in the
child's prose (#3597).

### The `story-spec/v1` block

One fenced `json` object inside the `<details>`. Shape:

```json
{
  "schema": "story-spec/v1",
  "provenance": {
    "generated_by": "issue-refiner via /development:refine-issue",
    "generated_at": "2026-07-10T12:00:00Z",
    "prose_sha256": "9b2e0a1c4d6f83b5a7c9e1f3058d2a4b6c8e0f1a3b5d7c9e1f2a4b6c8d0e2f4a"
  },
  "acceptance_criteria": ["job files in under 20 s", "half-typed entry survives a network drop"],
  "scope_boundaries": {
    "in": ["the mobile job-entry form", "local draft persistence"],
    "out": ["the web dashboard", "offline sync conflict resolution"]
  },
  "risk_classification": "normal",
  "testable_checks": ["POST /jobs with a dropped connection re-submits the saved draft"],
  "interface_surfaces": ["rest", "web-ui"],
  "use_case": {
    "actor": "dana-dispatcher",
    "goal": "file a job from the depot floor before the truck leaves",
    "data_sketch": "job_ref JOB-2291, site 'Müller & Sons', notes pasted from SMS"
  },
  "personas": ["dana-dispatcher"],
  "test_cases": [
    {
      "id": "tc-happy-file-job",
      "kind": "happy",
      "shape": "POST /jobs {job_ref, site_name, notes} -> 201 + job id",
      "tooling": "curl",
      "issue": null
    },
    {
      "id": "tc-error-oversized-note",
      "kind": "error",
      "shape": "POST /jobs with a 40 KB note -> 413, no partial write",
      "tooling": "curl",
      "issue": null
    },
    {
      "id": "tc-corner-unicode-site",
      "kind": "corner",
      "shape": "POST /jobs {site_name: 'Müller & Sons'} -> 201, name round-trips unchanged",
      "tooling": "curl",
      "issue": null
    },
    {
      "id": "tc-happy-file-job-ui",
      "kind": "happy",
      "shape": "fill the field 'Site name', click the button 'File job' -> heading 'Job filed' visible",
      "tooling": "playwright",
      "issue": null
    },
    {
      "id": "tc-corner-unicode-site-ui",
      "kind": "corner",
      "shape": "type 'Müller & Sons' into the field 'Site name', click the button 'File job' -> heading 'Job filed' shows it unchanged",
      "tooling": "playwright",
      "issue": null
    },
    {
      "id": "tc-error-drop-mid-entry-ui",
      "kind": "error",
      "shape": "drop the connection while typing in the field 'Site name' -> alert 'Connection lost', the field keeps its text",
      "tooling": "playwright",
      "issue": null
    }
  ],
  "persona_derivations": [
    {
      "slice": "corner-cases",
      "persona": "dana-dispatcher",
      "basis": "data_traits.site_name — unicode + ampersands",
      "target": "test_cases",
      "ref": "tc-corner-unicode-site"
    },
    {
      "slice": "corner-cases",
      "persona": "dana-dispatcher",
      "basis": "data_traits.site_name — unicode + ampersands",
      "target": "test_cases",
      "ref": "tc-corner-unicode-site-ui"
    }
  ]
}
```

**Field contract:**

| Field | Type | Value |
| --- | --- | --- |
| `schema` | string | the schema identifier — literally `story-spec/v1` |
| `acceptance_criteria` | string[] | testable definition-of-done checks |
| `scope_boundaries` | object | `{ in: string[], out: string[] }` — what the story does and explicitly does not cover |
| `risk_classification` | string | `low` \| `normal` \| `elevated` — reuses the gate's classification (#559), given a durable home |
| `testable_checks` | string[] | seeds for the implementation's tests |
| `interface_surfaces` | string[] | runtime surfaces the story touches: `rest` \| `grpc` \| `web-ui` \| `cli` (the #242 taxonomy); `[]` when none |
| `use_case` | object | `{ actor, goal, data_sketch }` — concrete enough to derive realistic test data |
| `personas` | string[] | persona ids referencing the target repo's `personas/v1` registry (#665). **Advisory; may be `[]`** |
| `test_cases` | object[] | outside-in cases: `id`, `kind` (`happy` \| `corner` \| `error`), `shape` (given/when/then or request→expected), `tooling` (`curl` \| `grpcurl` \| `playwright` \| `cli`), `issue` (the linked test-case issue number after spin-out #671, else `null`), and **optional (#3079)** `provisional` — `{ assumption }`, present when the expectation rests on third-party behaviour the refiner did not verify, naming that behaviour; absent or `null` when it was verified; and **optional (#3089)** `reconciled` — a string: the one-line `Reconciled before close: the build found <shipped behaviour>, not <the old expectation> (story #<N>).` note, which resolve-issue §6 writes when it reconciles the entry's `shape` to the shipped expectation. test-case-spinout.zsh renders it beneath the body's `## Shape` section, so the note survives every re-render. It is absent or `null` on an entry that was never reconciled |
| `persona_derivations` | object[] | **Optional (#1361)** — which entries persona reasoning produced: `slice` (`corner-cases` \| `ux` \| `consistency`), `persona` (a `personas/v1` id, or `null`), `basis` (the persona field it came from, with the shape that made it a corner — e.g. `data_traits.site_name — unicode + ampersands`; for `ux`, the condition, e.g. `context — spotty 3G`; for `consistency`, the prior issues, e.g. `precedent — #1201, #1244`), `target` (`test_cases` \| `acceptance_criteria`), `ref` (a `test_cases[].id`, or the `acceptance_criteria` string verbatim). `[]` or absent when nothing was derived |
| `provenance` | object | `{ generated_by, generated_at, prose_sha256 }` — as below |
| `definition` | object | **Optional (#3601)** — written only on the technical stage, for a `type:feature` issue or a story under one: `{ path, sha256, criteria }`, the Feature definition's path, the `sha256` its Defined check reported, and `criteria`, which maps each `acceptance_criteria` entry's 0-based index, as a string, to the definition criterion (`AC-<n>`) it implements. `story-readiness` rejects a block whose `sha256` no longer matches (stale), a story criterion with no trace, and a definition criterion no story of the Feature implements. Absent on every other issue |
| `components` | string[] | **Optional (#3601)** — the component slugs the story changes; written with `definition`, `[]` when none |
| `mockup` | object \| null | **Optional (#3601)** — `{ path }` of the Feature's mockup directory for a Feature with a UI, else `null`; written with `definition` |
| `protection` | object | **Optional (#3275)**: written only on the technical stage, with `definition`, where the protection scheme is found and the Feature's definition carries kinds. It holds the output of `protection-requirements.zsh --components <the story's components>` as printed: `assessment` (`path`, `prose_sha256`, `scheme_version`) and `classes[]` (each `class`, `name`, `level`, `level_name`, `requirement` `meet` \| `must-not-worsen` \| `none`, `damage_up_to`, `tolerates`, `target`). It is a record of the narrowed requirements, not an acceptance criterion, so the `AC-<n>` trace does not apply to it. It is absent on every other issue |

The three #3601 fields are additive: a consumer that ignores them stays
correct, so `resolve-issue` and its scripts read the block as before. The #3275
`protection` field is additive the same way.

**No `dependencies` field — deliberately (#583).** Dependencies live in
GitHub-native `blockedBy` relationships, the single source of truth. A second
machine-readable copy in the block would drift; the gate and `resolve-issue`
read dependencies only the native way. See the issue-dependency model above.

### `persona_derivations` — a record, not a mechanism (#1361)

Persona reasoning lands its **substance in the fields that already bind**: a
derived corner case is a `test_cases[]` entry, and a derived UI/UX consequence is
an `acceptance_criteria[]` entry, which `resolve-issue`'s Step 3 gate must
demonstrate. That placement is what gives the reasoning force, and it needs no
new consumer.

`persona_derivations[]` exists alongside it for a different job: telling a later
reader **which entries came from a persona** — or, for `consistency`, from a
prior story's precedent — rather than from the human. Its
`ref` points *into the same block* — a `test_cases[].id`, or an
`acceptance_criteria` string verbatim.

Two properties are deliberate, and stating them prevents a false expectation:

- **It is optional.** Absent or `[]` is valid, and a consumer that ignores the
  field is still correct — which is what makes it additive rather than a v2.
- **Nothing validates it.** `story-readiness` does not check that a `ref` still
  resolves, so a `ref` orphaned by a later edit is not detected. That is
  tolerable only because the block is **regenerated wholesale** on every
  `refine-issue` write-back and is marked *do not hand-edit*: a stale `ref`
  implies an edit the contract already forbids. It is an audit record, never a
  gate.

**One producer, not two.** The schema has two documented emitters, but only
**`issue-refiner`** derives from a persona, so only `issue-refiner` populates this
field. The `story-readiness` gate's proposed block leaves it **absent** — the gate
judges a story, it does not reason from personas — which is why that agent's field
enumeration names it only to **exclude** it. That exclusion is deliberate and
explicit, recorded here so a later editor does not read it as drift and "fix" it.

**Staged rollout.** #1361 shipped the `corner-cases` slice and #1362 the `ux`
slice — a UI/UX consequence the human accepted, derived from a persona's `role`,
`context`, `proficiency` or `failure_costs` and landed as an
`acceptance_criteria[]` entry. #1363 shipped the `consistency` slice — a choice
the newest completed refined stories on the same surface already settled, read from
their own `story-spec/v1` blocks by `read-prior-story-specs.zsh` and landed as an
`acceptance_criteria[]` entry once the human accepts it. Its `persona` is `null`
where no single persona drives it, and its `basis` names the precedent rather
than a persona field (`precedent — #1201, #1244`). All three values are now
produced.

### Provenance and staleness (shared with `personas/v1`)

Identical mechanism to `personas/v1`: `prose_sha256` is the SHA-256 of the
sentinel-delimited prose region (`<!-- story-spec:prose:start -->` …
`<!-- story-spec:prose:end -->`), under the **same normalisation** (LF endings →
strip per-line trailing whitespace → drop leading/trailing blank lines → append
one `LF`), lowercase hex. A consumer recomputes and compares: **match** → the
block is in sync; **mismatch** → the issue prose was hand-edited after the block
was generated, so the block is **stale**. See the personas provenance subsection
for the exact byte-level recipe — the two contracts share it verbatim.

### How the gate emits and validates it

The `story-readiness` agent extends its read-only verdict (it still writes
nothing) in two ways:

- **Emit.** For a `READY` story it includes a **proposed** `story_spec` object in
  its verdict JSON, derived from the issue it just judged — the raw material
  `refine-issue` writes back (human-approved) and `resolve-issue` can consume.
  The proposal is advisory output; spawning skills that don't want it ignore the
  field, so this is backward-compatible with every existing caller.
- **Validate — only when a block is already present.** If the issue body already
  carries a `story-spec/v1` block, the gate checks it against the prose: a
  **stale** block (provenance mismatch) or one that **contradicts** the prose
  (e.g. acceptance criteria the prose no longer supports, or
  `interface_surfaces` claiming `rest` when the prose describes a CLI-only
  change) is a `NEEDS_REFINEMENT` reason, named as such. A `test_cases[]` entry
  carrying a `reconciled` note (#3089) is not a contradiction: its `shape` is
  the shipped behaviour, and the reconcile never rewrites the prose's statement
  of the old expectation. An **absent** block is
  *not* a
  failure — most issues have never been refined, and the gate simply proposes
  one rather than demanding it.

**Interface-aware check 5 (#670).** The gate also classifies the story's runtime
`surface` (`rest` | `grpc` | `web-ui` | `cli`, the #242 taxonomy, or `none`) and,
for **surface-touching** stories, hard-requires **check 5 — outside-in
testability**: a concrete `use_case`, `test_cases` covering happy/corner/error in
**each classified surface's** native tooling — `interface_surfaces` is an array,
so a `rest`+`web-ui` story needs both a `curl` and a `playwright` happy/corner/
error set, and `curl`-only cases leave `web-ui` unexercised and fail — and the
spun-out `test-case` issues existing and linked (#671). Each test case also names its outside interface concretely
— the command and its flags (`cli`), the method, path and expected status (`rest`), the service and method (`grpc`),
the visible label or role (`web-ui`) — or points at the contract that states it, and the refinement question for a
case that does neither names the case and what it is missing (#3838). A pointer passes only when the gate finds the
OpenAPI operation or the proto method it names in the repo's published contract. A `none`-surface story skips check 5
(proportionality — the
backlog is not mass-flipped). The verdict JSON grows two fields:
`surface` (the classified surfaces, `[]` for none — reported at verdict level
because it's needed even when `story_spec` is `null`) and
`checks.outside_in_testable`. Personas stay advisory (`advisories[]`, #668),
never a check-5 failure. The full verdict shape is the `story-readiness` agent
contract (`development/agents/story-readiness.md`).

### How resolve-issue consumes the block (#577)

`/development:resolve-issue` reads the block as its **authoritative structured
interface** in its implement step, via the robust extractor
`development/skills/resolve-issue/scripts/read-story-spec.zsh` (selects the fenced
`json` object by **content** — `.schema` is exactly `story-spec/v1` — so an
unrelated code block in the prose can't be mistaken for it; when several such
blocks are present the last **parseable** one wins, because refine-issue appends
the authoritative block below the prose — a block whose JSON does not parse is
skipped, not selected). It drives
implementation from `acceptance_criteria` / `testable_checks` (the definition of
done the Step-3 gate must demonstrate) and bounds the change by
`scope_boundaries`; dependencies are **never** read from the block (native
`blockedBy` only, #583). Consumption is safe because step 0b's gate already
proved the block fresh and consistent with the prose. When **no** block is
present — the common case for unrefined issues — the extractor exits **1** and
resolve-issue **falls back to the prose** exactly as before; a missing block is
never an error. Read exit 1 as "**no usable block was extracted**", not "the
issue was never refined": a block that *is* present but whose JSON does not
parse is skipped, so it reaches this fallback **only when no earlier parseable
block exists** — with an earlier valid block present the extractor exits 0 and
emits *that* one, so a corrupt appended block silently yields a superseded spec
rather than a fallback. An existing-but-**unreadable** `--file` also lands on 1,
because the guard is `-f` rather than `-r` and the later read then aborts under
errexit as 1. The signal is typed, not
merely "non-zero" — exits 2 (usage) and 3 (runtime — the named `--file` is not a
regular file, `jq` missing) are genuine errors and are **never** a licence to
fall back — but that typing is **not total**, so a caller that must tell a
genuine I/O failure from an unrefined issue has to validate its own input first
(the blessed call sites pipe `gh` output on stdin and never pass `--file`).
Implementing the block's `test_cases[]` as acceptance tests and
co-closing linked test-case issues is a separate concern (the same-PR test-case
lifecycle, #696), not part of block-consumption.

### Test-case issue convention (`test-case`, #671)

Outside-in test cases follow a **hybrid model**: each case in a story's
`story-spec/v1` `test_cases[]` lives *both* structured in the block (the single,
gate-validatable source of truth) *and* as a separate linked **`test-case`
issue**, so the case is independently visible in the backlog and its existence is
checkable — while staying implemented in the **same PR** as its parent story, so
tests and feature can never drift apart.

- **Label.** `test-case` (green, `0e8a16`). `refine-issue` ensures it idempotently
  on spin-out.
- **Spin-out.** After the human approves a rewrite, `refine-issue` (Step 2.5)
  runs `development/skills/refine-issue/scripts/test-case-spinout.zsh` to
  reconcile the approved `test_cases[]` into `test-case` issues, then splices the
  returned issue links back into the block before write-back. One issue per case;
  the **body is generated from the spec entry** (`kind` · `tooling` · `shape` ·
  a `Parent story: #<N>` reference), stamped with a managed marker and a
  `<!-- test-case: story=<N> id=<id> -->` locator.
- **Identity + reconcile.** The stable `test_cases[].id` is the reconcile key.
  A re-refinement round: a new id creates an issue; an id already linked (via the
  prior block's `test_cases[].issue`) edits that issue in place; an id **dropped**
  since last round has its orphaned `test-case` issue **closed with an explanatory
  comment**. The `test_cases[].issue` field carries the link (`null` before
  spin-out, the issue number after).
- **Lifecycle — same PR, joint closure (#696).** Test-case issues are implemented
  in the **same PR** as their parent story and closed together. `resolve-issue`
  consumes the block (#577), and — when its `test_cases[]` carry linked issues —
  plans an acceptance test per case with
  `scripts/plan-acceptance-tests.zsh`: each is written under
  `tests/acceptance/<surface>/` (the #243 tree; `curl`→`rest`, `grpcurl`→`grpc`,
  `playwright`→`web`, `cli`→`cli`), with representative data drawn from the
  block's `use_case` + referenced persona `data_traits`. The PR body then carries
  one `Closes #N` for the story **and** each linked test-case issue, so tests and
  feature land and close together. Before that PR opens, a test case whose
  expectation the build's tests contradict, provisional or not, is reconciled
  to the shipped behaviour with a one-line note (#3079): the reconcile updates
  the story-spec block's entry and re-renders the body through
  `test-case-spinout.zsh` (#3089), so a closed test case never describes
  behaviour that does not exist, and a later spin-out re-run cannot put the old
  expectation back. A story with no linked test cases falls back to
  a feature-only PR. There is deliberately **no `blockedBy`** between a story and
  its test-case issues — same-PR closure makes ordering moot, so the dependency
  graph (#583) stays uncluttered by within-PR relationships.
- **Proportionality.** A **no-surface** story (`interface_surfaces: []`,
  `test_cases: []`) spins out nothing.

## Bug spec contract (`bug-spec/v1`)

The bugs concern of `/development:maintenance` (#3212, epic #3210) never fixes
a filed bug straight from its report. A bug moves through two steps with a
human between them: **analysis** writes a bug spec onto the issue, a code owner
**confirms** it, and only a confirmed spec is fixed. `bug-spec/v1` is that
spec. The procedure is `development/skills/maintenance/reference/bugs.md`; the
one writer and reader is `development/skills/maintenance/scripts/bug-spec.zsh`.

**Who is eligible.** Only an open `bug` issue whose **author is a code owner**
is analysed. `codeowners-logins.zsh` resolves the owners from the first of
`.github/CODEOWNERS`, `CODEOWNERS` and `docs/CODEOWNERS` (GitHub's own order),
expands `@org/team` entries to their members and skips e-mail entries. With no
CODEOWNERS, no bug is eligible, and the run says so. Anyone else's bug is listed
as needing a code owner to re-file it, and its text is never handed to an agent.
`list-bugs.zsh` classifies every open bug as `not-eligible`, `held`,
`needs-analysis`, `not-a-bug`, `awaiting-confirmation` or `confirmed`, sorted
confirmed first, then needs-analysis, high priority before the rest, oldest
first.

### Where the spec lives

At the end of the issue body, below the reporter's text, which is kept as
written:

```markdown
<!-- bug-spec:prose:start -->
### Observed
### Expected
### Verdict
### Fixed when
<!-- bug-spec:prose:end -->

<details>
<summary>machine-readable bug spec (<code>bug-spec/v1</code>) — generated, do not hand-edit</summary>

<!-- one fenced json block: the mirror below -->

</details>
<!-- bug-spec:end -->
```

Each sentinel stands on a line of its own, outside any code fence, and the
spec is the **last** such region in the body. A sentinel the reporter's text
merely quotes — inline, in a code span, in a fenced block or on a line above
the region — is never read as the spec, and a re-render keeps it as text.

The prose is what a code owner reads and confirms, under exactly these four
headings, in this order:

- **Observed** — what happens now, and how to show it on the current code: a
  test that fails today, or, where no test can show it, exact steps.
- **Expected** — the correct behaviour, and which existing specification other
  than the reported issue says so: the repo's documented contracts (a spec,
  charter clause or position), another issue's acceptance criteria, or an
  existing test. The reported issue's own text and acceptance criteria never
  count.
- **Verdict** — *bug*, or *not a bug*. **Where no existing specification says
  the current behaviour is wrong, it is not a bug**: it is a feature or a
  change request, and the analysis proposes that reclassification and stops; a
  report that does not reproduce on the current code proposes none. A
  behaviour that a charter clause or a position makes intentional is named as
  such.
- **Fixed when** — the acceptance criteria: the falsifying test passes, and
  nothing else that is specified changes.

### The mirror

One JSON object, generated from the `bug-analyst` agent's answer:

```json
{
  "schema": "bug-spec/v1",
  "provenance": {
    "generated_by": "bug-analyst via /development:maintenance",
    "generated_at": "2026-11-20T03:10:00Z",
    "prose_sha256": "<the prose hash of the region between the prose sentinels>"
  },
  "verdict": "bug",
  "reclassify_as": null,
  "falsifying_test": {"path": "tests/export.bats", "name": "an umlaut survives the export",
                      "command": "bats tests/export.bats"},
  "repro_steps": ["Create a report titled Müller-Quartal", "Export it as PDF"],
  "cites": ["docs/reference/export.md#file-names"],
  "fixed_when": ["the falsifying test passes", "nothing else that is specified changes"]
}
```

`verdict` is `bug` or `not-a-bug`; `reclassify_as` is `feature`,
`change-request` or `null` (always `null` for a `bug`, and for a `not-a-bug`
report that does not reproduce on the current code); `falsifying_test` is
`{path, name, command}` or `null`, when only `repro_steps` can show it.
`prose_sha256` is `refine-issue/scripts/story-spec-prose-hash.zsh` over the
bytes between the two prose sentinels: the same recipe as the story-spec's
(*Provenance and staleness detection*). The `bug-analyst` agent returns these
fields plus `observed`, `expected`, `intentional_per` and `draft_prose`; the
prose carries those, the mirror does not.

**Analysis writes to the issue only.** It writes the spec into the body and
comments once that the spec awaits a code owner's `confirmed` label, or, for a
`not-a-bug` verdict, proposes the reclassification or says the report does not
reproduce. It changes no file in the
repository and opens no PR; the falsifying test stays text in the spec until
the fix step.

### Confirmation

`check-bug-confirmation.zsh <issue>` exits 0 only when a spec exists, its
verdict is `bug`, the latest event that applied the `confirmed` label was a
code owner's, and the spec is unchanged since: the prose still hashes to the
mirror's `prose_sha256`, and the body was not edited after that label event.
Otherwise it exits 1 with one stderr line, `bug-confirmation: <reason>`, naming
the first check that failed: `no-spec`, `spec-prose-edited`, `not-a-bug`,
`no-label`, `label-not-by-code-owner` or `spec-edited-after-label`. Exit 3
decided nothing. A label an issue form applied at filing carries its non-owner
author as the actor and so confirms nothing. Any edit to the issue body after
the label voids the confirmation until a code owner removes and re-applies the
label; an edit to the spec's prose sends the bug back to analysis, whose new
render restores the hash.

## Fail-first evidence (#3213)

The bugs concern's fix step hands each confirmed bug to
`/development:resolve-issue`, one after another
(`development/skills/maintenance/reference/bugs.md`), under the **bugs cap of
5 per run**, attended or scheduled. A fix must prove itself: the falsifying
test the bug spec names **fails on the code before the fix, then passes with
it**, and the PR carries both results. The procedure is
`development/skills/resolve-issue/reference/fail-first.md`; the one
implementation is `development/skills/resolve-issue/scripts/fail-first.zsh`.

**Only an issue whose body carries a `bug-spec/v1` block takes this path.** An
issue without the block is untouched by it. For one with the block, §2 first
adds the falsifying test and records its result at the branch base. **When
that test passes, the run stops with outcome `spec-does-not-reproduce` and
fixes nothing**: it opens no PR, comments on the issue and applies
`needs-human-decision`, so later runs hold the bug. After the fix the same test
is recorded again, and `fail-first.zsh check` must exit 0 before a PR is
opened.

**The command is trusted only as confirmed.** A code owner confirms the prose,
and only the prose is hashed: the JSON block, which holds
`falsifying_test.command`, sits outside the hash. So `bug-spec.zsh render`
ends the prose with one line, ``Falsifying test: `<command>` ``, and
`fail-first.zsh spec` hands a command to the run only when the prose still
matches its hash and its last line is exactly that line for the block's
command. An edit to the block alone never chooses what an unattended run
executes.

**The record file** is JSON Lines, one object per run of the test:

```json
{"phase": "before", "sha": "<the branch base>", "command": ["zsh", "-c", "bats tests/export.bats"],
 "test": ["tests/export.bats"], "test_sha256": "<64 hex>", "exit": 1, "at": "2026-11-21T03:00:00Z"}
```

`phase` is `before` or `after`; `command` is the argv, so a command with quotes
and spaces round-trips exactly. `test` names the falsifying test's file(s) and
`test_sha256` hashes their paths and bytes as the record ran them, so **the
test the PR ships is the one that failed at the base**, enforced by the script
rather than by prose. `check --base <sha>` judges the last `before`
record and the last `after` record after it, and exits 1 with the first of
these reasons that holds: `no-before`, `before-passed`, `before-not-at-base`,
`no-after`, `after-failed`, `command-differs`, `test-changed`. `render` prints the PR body's
**Bug evidence** section: the command, both exits and both commits.

**A failed `check` holds the bug.** Its exit 1 opens no PR: the run posts one
comment naming the failed check and its reason and applies
`needs-human-decision`, so `list-bugs.zsh` reports the bug `held` and no later
maintenance run rebuilds it until a human clears the hold.

## Readiness stamp contract (`readiness-stamp/v1`)

The `story-readiness` gate is one subagent per story, and on an epic every run
used to gate every open leaf again, even when nothing had changed (epic #2953).
`readiness-stamp/v1` records the gate's verdict on the issue together with a
fingerprint of a declared set of its inputs. A later run reuses the verdict
while the fingerprint still matches, and spends a gate agent only on a miss.
`development/skills/resolve-issue/scripts/readiness-stamp.zsh` (#2954) is the
contract's one implementation: `key` computes the fingerprint, `check` decides
hit or miss for a set of issues, and `write` records a verdict. The decision is
deterministic. The agent judges only misses.

### Where the stamp lives

One **comment per issue**, edited in place. It is a comment and not part of the
body, so writing the stamp never changes the key it records:

````markdown
<!-- readiness-stamp/v1 key=<sha256> gate=<gate_version> at=<ISO date> -->
<details>
<summary>readiness verdict: READY (readiness-stamp/v1)</summary>

```json
{ "issue": 2954, "verdict": "READY", "risk": "elevated", "surface": [], "…": "…",
  "size": { "verdict": "pass", "triggers": [], "files": 6, "plugins": 1,
            "inventory": ["development/skills/resolve-issue/scripts/readiness-stamp.zsh", "…"] } }
```

</details>
````

The `json` block holds the verdict JSON exactly as `story-readiness` returns it,
`size.inventory` included. Downstream steps need the whole verdict (`risk`,
`surface`, the proposed `story_spec`, the declared inventory), so a hit hands it
back as if the gate had just returned it. `write` refuses a verdict file that
lacks `verdict`, `size.verdict`, `size.triggers` or `size.inventory`.

### The key and `gate_version`

`key` is sha256 over the compact, key-sorted JSON document
`{gate_version, title, body, blocked_by, labels, target_architecture}`:

- **`title` and `body`** are normalized: CRLF becomes LF, trailing whitespace is
  stripped from each line, and trailing blank lines are dropped. A cosmetic
  re-save does not invalidate a stamp.
- **`blocked_by`** is the sorted list of the issue's own native `blockedBy`
  edges. A same-repo blocker is a bare number, and a foreign one is
  `owner/name#N`. Only the issue's own edges count. Graph-wide acyclicity is not
  part of any key: the consumer checks it over the whole edge set on every run,
  so an edge change elsewhere invalidates nothing here.
- **`labels`** are the sorted label names minus `needs-refinement` and `blocked`.
  Those two are the gate's and the precheck's own outputs, never its inputs.
- **`target_architecture`** is the repo's target architecture, which the gate
  decides from first (#3354), as a fingerprint (#3415). The key document has a
  sixth input, `target_architecture`:
  `{gate_version, title, body, blocked_by, labels, target_architecture}`.
  A changed target architecture is a `key_changed` miss. The marker line, the
  reason table and its order are unchanged, and `write --expect-key` also catches
  a target architecture that changes while the gate runs.

  `target_architecture` is a content fingerprint: one sha256 over the bytes of the
  file the lookup resolves for `docs/architecture/target-architecture.md` and the
  bytes of every file an active clause names in `ref.path`, in sorted path order.
  Neither the origin (own or linked) nor the pinned commit is part of it, so the
  same bytes give the same fingerprint wherever the file lives, and a pin bump
  that touches none of those files invalidates nothing. The lookup is
  `development/scripts/reference-docs/resolve-reference-doc.zsh`, run in the
  current directory, so every mode runs from the repository root. The sha256 is
  taken over a manifest with one line per file, `<sha256 of its bytes>  <path>`:
  the entry file first under its fixed name, then each distinct active `ref.path`
  byte-sorted, resolved against the work tree that holds the entry file. A path
  that is absolute or has a `..` segment is never opened; it, and a missing or
  unreadable file, give the line `absent  <path>`. When the entry file's JSON
  block does not parse, the manifest holds the entry file alone. A retired
  clause's `ref` is not read.

  `target_architecture` is always present and is `null` when the lookup exits 3,
  which means the repo has no target architecture. Every stamp written before the
  input existed misses once as `key_changed` and is gated fresh, in every repo.
  Adding a target architecture later turns `null` into a digest, so every stamp
  misses then too.
- **`definition`** is a seventh member, present only for an issue on the
  technical stage (#3601): one carrying `type:feature`, or one whose same-repo
  native parent carries it while the issue carries none of `type:feature`,
  `type:enabler`, `type:bug` and `type:idea` (*Issue types (#3619)*). It is the
  `sha256` that `development/scripts/product/feature-defined.zsh` prints for
  that Feature, read from `origin/HEAD` after one fetch per invocation, and
  `null` when the Feature is not Defined. The gate's **Stale** check compares
  the story's `definition.sha256` with exactly that value, so the key covers it.
  A re-defined Feature is therefore a `key_changed` miss, for `resolve-issue` and
  `refine-issue` alike. Every other issue's key document has no `definition`
  member, so its key and its stamps are unchanged. A fetch that fails twice,
  or a Defined check that exits other than 0 or 1, is a runtime error: `key`,
  `check` and `write` exit 3, and the caller gates fresh.
- **`protection`** is an eighth member, present only beside `definition` and
  only where a protection scheme is found (#3275). It is the `assessment`
  object (`path`, `prose_sha256`, `scheme_version`) that
  `development/scripts/protection/protection-requirements.zsh`, run with
  `--repo` set to the current directory once per invocation, prints; the string `missing`, `stale` or `invalid`
  when that script exits 5, 6 or 7. The gate's **Stale protection** check
  compares the story's `protection.assessment` with exactly that object, so the
  key covers it.
  A re-assessment is therefore a `key_changed` miss for every story of a Feature.
  With no scheme found (exit 3) the member is left out, so the key is the
  seven-member one. Any other exit is a runtime error: `key`, `check` and
  `write` exit 3, and the caller gates fresh.

`updatedAt` is not an input, because any comment or label bumps it. Neither is the
personas registry: its findings are advisories that never move the verdict
(#668).

**`gate_version`** is sha256 of the contents of `story-readiness.md` followed by
`size-check.zsh`, both from `readiness-stamp.zsh`'s own plugin. The script
resolves them from its own path (`agents/story-readiness.md` and
`skills/refine-issue/scripts/size-check.zsh` under the plugin root) and never
hashes another installed copy. It is deliberately not the plugin version, which
bumps on almost every PR and would invalidate every stamp. A change to the gate's
instructions or to the size check invalidates them all, and that is the point.

### Hit or miss

`check --repo R (--epic N | --issue N)` reads every target with **one batched
GraphQL query** (up to 100 targets per query, and each issue's comments paged
past 100). With `--epic`, the targets are the open, same-repo `leaf` nodes below
`N` in `read-sub-issues.zsh --tree`. It prints
`{"gate_version": G, "hits": [{"issue", "verdict"}], "misses": [{"issue", "reason"}]}`.
A target is a hit only when every condition holds. The first one that fails, in
this order, is its one `reason`:

| `reason` | Fails when |
|---|---|
| `no_stamp` | no comment's first line is a `readiness-stamp/v1` marker |
| `untrusted_author` | stamps exist, but none by a trusted author |
| `malformed` | the newest trusted stamp's verdict does not parse, or carries no `size.inventory` |
| `gate_changed` | the stamp's `gate` differs from the current `gate_version` |
| `key_changed` | the stamp's `key` differs from the recomputed key |
| `inventory_drift` | the size re-check (below) disagrees with the cached size result |

- **Only trusted stamps count.** A stamp carries `risk`, and `risk` reaches the
  Approver, so a drive-by comment must not be able to forge `risk: low`. A stamp
  is trusted when its `authorAssociation` is `OWNER`, `MEMBER` or `COLLABORATOR`,
  or when its author is the repository owner's Maintenance App: a GraphQL `Bot`
  whose login is `claude-maintenance-<owner>`. A user account cannot be a `Bot`,
  so a look-alike login is not trusted. When several trusted stamps exist, the
  newest by creation time is the stamp, and every other comment is ignored.
- **Cache the judgment, re-run the cheap deterministic part.** A stamp's size
  re-check compares results rather than requiring a pass. `check` re-runs
  `size-check.zsh` on the cached `size.inventory`. The stamp stays a hit only
  while the fresh `verdict` and `triggers` equal the cached `size.verdict` and
  `size.triggers`. A mismatch, or a size check that exits 2 or 3, is an
  `inventory_drift` miss. So an unchanged size-stopped story keeps its cached
  NEEDS_REFINEMENT verdict without a fresh gate.
- **No existence test.** A stamp hit never depends on whether the inventory's
  paths exist. A declared inventory lists the files a story will create as well
  as those it edits, so a path that does not exist yet is no sign of drift.
  So the only repo-drift re-check is the size comparison, which makes no
  existence test.
- **An epic body edit does not invalidate its children.** A child's readiness is
  its own spec. A newly added child is a new miss, and a removed one leaves an
  orphaned stamp that nothing reads.

### Writing

`write --repo R --issue N --verdict-file F` computes the key **at write time**,
from the issue as it is now. It edits the newest trusted stamp comment in place,
or creates one when none exists, and deletes any older trusted stamp, so one
write never leaves two. An untrusted stamp is never edited or deleted. It prints
`{"issue", "key", "gate_version", "action": "edited"|"created", "comment_id"}`.

**`--expect-key K` guards against an edit during the gate run.** It is opt-in. The
caller reads `K` with `key` before it spawns the gate and passes it to `write`.
`write` still computes the key at write time. When that key differs from `K`,
the issue changed while the gate ran, and the verdict belongs to a spec the
stamp would not describe. `write` then creates, edits and deletes nothing, exits
0 and prints
`{"issue", "key", "expected_key", "gate_version", "action": "skipped_stale"}`.
No stamp is written, so the next `check` misses and gates fresh. Without
`--expect-key`, `write` stamps the verdict under whatever key it computes.

### Failing toward gating

- **A hit is only as fresh as its key.** A hit returns exactly the verdict a
  gate produced for the same key and the same `gate_version`. Anything else is a
  miss. The key covers only its declared input set: the title, the body, the
  issue's own `blockedBy`, its labels minus `needs-refinement` and `blocked`, the
  repo's target architecture (`target_architecture`), and
  `gate_version`. The gate also reads inputs that are deliberately **not** key
  inputs: the repo code a story references, the state of its linked issues,
  such as whether a linked test-case issue is still open and labelled
  `test-case`, and, for a story under a Feature, the `story-spec/v1` blocks of
  the Feature's other stories, which the gate's coverage check reads
  (`story-readiness`, *A definition criterion no story implements*). A change
  to any of them moves no key, and a hit never re-checks them.
  A caller that needs them judged fresh treats the hit as a miss, as
  `refine-issue`'s technical stage does for a story under a Feature. After
  fixing a `NEEDS_REFINEMENT` whose cause was one of them, for example by
  reopening a linked test-case issue or by refining the sibling story that left
  an `AC-<n>` unmapped, delete the stamp comment, or the old stop keeps
  returning as a hit. On the technical stage the declared set also holds the
  Feature's definition (`definition`, above).
- **A stamp problem is never an error.** Exit codes are 0 ok, 2 usage (an
  unreadable or invalid `--verdict-file` included), and 3 runtime: a gh, GraphQL
  or jq failure, a missing issue, an unreadable sub-issue tree, or a failed
  target-architecture lookup (below). An
  unreadable, malformed, untrusted or foreign-version stamp, and a failed size
  re-check, are misses with exit 0. A caller seeing exit 3 gates every target.
- **A failed target-architecture lookup is exit 3, never "none".** When the
  target-architecture lookup fails in any way other than exit 3 (its exits 1,
  2, 4, 5 or 6), `key`, `check` and `write` exit 3 with the lookup's stderr
  repeated and nothing on stdout, and never read the failure as "no target
  architecture". A caller gates every target fresh on that exit and writes no
  stamp. The stamp script does not run `validate-target-architecture.zsh`: an
  invalid file has different bytes from any stamped one, so it misses, and the
  gate's tooling stop is never stamped. The one exception is a retired clause
  whose `ref` page is deleted: the file is invalid, the key has not moved, and
  the stamp still hits. The resolve-issue conductor's own validator run
  (*Which document decides*) stops that run.
- **Forcing a fresh gate needs no flag.** Deleting the stamp comment is the
  documented way.

## Persona registry contract (`personas/v1`, #665)

A **persona registry** is a target repo's answer to *"who actually uses this
surface, and what do they type into it?"* It is an **advisory** readiness input
(who a story serves) and the source of **realistic test data** — the value
shapes refinement mines to generate `curl` / `grpcurl` / Playwright payloads
that look like real user input instead of `foo`/`bar`. This section defines the
`personas/v1` artifact: the file layout, the machine-readable schema, the five
persona kinds, the registry conventions, and the provenance mechanism that makes
staleness detectable. The `product:persona-definer` agent (#666) generates it
and the `/product:define-personas` skill (#667) writes it back — both ship in the
`product` plugin; `story-readiness` (advisory check) and `refine-issue` (data-trait mining) consume it (#668).

The artifact lives at **`docs/personas.md`, in every repo that has a surface —
including this one**. A surface need not be a *runtime* surface: this repo
declares three, and its own registry is
[`docs/personas.md`](docs/personas.md) (#1261). They are `cli` (the
user-invoked skills), `ci-approver` (the Approver and the bot-authored PR
pipeline), and `plugin-contracts` (the published JSON contracts a language or
topic plugin is written against). What belongs in a repo's registry is the
people who use *that* repo's surfaces — so the users of a product built with
this family belong to that product repo's registry, never to this one. Seeding a
starter registry into new repos at bootstrap time remains an explicit follow-up,
out of scope here.

**How the development-side readers find it (#3352).** `story-readiness` and
`issue-refiner` never open `docs/personas.md` by a path of their own. They run
the development copy of the lookup,
`development/scripts/reference-docs/resolve-reference-doc.zsh` (see
[Linked reference documents](#linked-reference-documents)), with
`docs/personas.md`, and read the registry at the `path` it prints: the repo's
own file (`origin` `own`), or one in a linked docs repository (`origin`
`linked`), which they read but never edit, routing a missing or wrong persona
to `/product:define-personas` run in that docs repository. Exit 3 is the
no-registry advisory; exit 4 or 6 is an advisory carrying the lookup's fix line.
When the lookup for `docs/personas.md` exits 1, 2, 5 or with any other non-zero
code that is not 3, 4 or 6, the development-side persona readers raise an
advisory that carries the script's stderr and never say the registry is absent.
Only exit 3 means there is no registry. Every outcome stays advisory: none moves a readiness verdict.

### The registry file (`docs/personas.md`)

Same two-layer contract as `story-spec/v1` (#574): **prose is
human-authoritative**, and a collapsed `<details>` block carries the
machine-readable mirror the agents read. The authoritative persona prose is
fenced by two sentinel comments so the provenance hash (below) covers exactly
that region and nothing else — edits to the intro, the conventions blurb, or the
machine block never false-trip staleness:

````markdown
# Personas

<intro: what this file is, how to regenerate it, the conventions below>

<!-- personas:prose:start -->
## Dana, the field dispatcher (`dana-dispatcher`)

- **Kind:** end-user
- **Role:** logs jobs from a phone in a noisy depot, one-handed, in a hurry
- **Goals:** file a job in under 20 s; never lose a half-typed entry
- **Failure costs:** a dropped job = a truck sent to the wrong site
- **Proficiency:** fluent with the app, not technical; never reads docs
- **Context:** Android, spotty 3G, gloves on, glances not reads
- **Data traits:** job refs like `JOB-2291`; site names with accents and
  ampersands (`Müller & Sons`); notes pasted from SMS with emoji
- **Primary for:** mobile-job-entry

## Mallory, the scraper (`mallory-scraper`)

- **Kind:** adversarial
- ... (same fields) ...
<!-- personas:prose:end -->

<details>
<summary>🤖 machine-readable personas (<code>personas/v1</code>) — generated, do not hand-edit</summary>

<!-- the personas/v1 JSON block (schema below) goes here -->

</details>
````

### The `personas/v1` block

One fenced `json` object inside the `<details>` (example truncated to two
personas — a real registry has 3–7; `prose_sha256` is an illustrative digest,
not the hash of the prose shown above). Shape:

```json
{
  "schema": "personas/v1",
  "provenance": {
    "generated_by": "persona-definer via /product:define-personas",
    "generated_at": "2026-07-10T12:00:00Z",
    "prose_sha256": "9b2e0a1c4d6f83b5a7c9e1f3058d2a4b6c8e0f1a3b5d7c9e1f2a4b6c8d0e2f4a"
  },
  "personas": [
    {
      "id": "dana-dispatcher",
      "name": "Dana, the field dispatcher",
      "kind": "end-user",
      "role": "logs jobs from a phone in a noisy depot, one-handed, in a hurry",
      "goals": ["file a job in under 20 s", "never lose a half-typed entry"],
      "failure_costs": ["a dropped job = a truck sent to the wrong site"],
      "proficiency": "fluent with the app, not technical; never reads docs",
      "context": "Android, spotty 3G, gloves on, glances not reads",
      "data_traits": [
        { "field": "job_ref", "shape": "JOB-<4 digits>", "example": "JOB-2291" },
        { "field": "site_name", "shape": "unicode + ampersands", "example": "Müller & Sons" },
        { "field": "notes", "shape": "SMS-pasted text with emoji", "example": "on site 🚚 call gate" }
      ],
      "primary_for": ["mobile-job-entry"]
    },
    {
      "id": "mallory-scraper",
      "name": "Mallory, the scraper",
      "kind": "adversarial",
      "role": "automated client probing the public API for weaknesses",
      "goals": ["exfiltrate other tenants' jobs", "bypass rate limits"],
      "failure_costs": ["a successful probe leaks customer data"],
      "proficiency": "expert; scripts every request, reads error bodies",
      "context": "headless bot, rotating IPs, high request volume",
      "data_traits": [
        { "field": "job_ref", "shape": "SQLi / path-traversal payloads", "example": "JOB-1' OR '1'='1" },
        { "field": "site_name", "shape": "oversized + control chars", "example": "<40 KB of 0x00>" }
      ],
      "primary_for": []
    }
  ]
}
```

**Field contract.** Every persona object carries exactly these fields:

| Field | Type | Value |
| --- | --- | --- |
| `id` | string | stable kebab-case identifier, unique in the registry; **never renamed or reused** — `story-spec/v1.personas` references it |
| `name` | string | short human-readable label |
| `kind` | string | one of the five kinds (enum below) |
| `role` | string | who they are relative to the surface — one decision-bearing sentence |
| `goals` | string[] | ≥1 — what they are trying to accomplish |
| `failure_costs` | string[] | ≥1 — what it costs **this** persona when the system fails them (drives failure-mode prioritisation) |
| `proficiency` | string | technical proficiency *relative to this surface* (e.g. "backend dev integrating our API", "non-technical") |
| `context` | string | usage context — device, environment, frequency, pressure |
| `data_traits` | object[] | the realistic value shapes this persona produces; each `{ field, shape, example }`. Required (≥1) for any persona that produces input; `[]` only for a pure observer (e.g. a read-only operator) |
| `primary_for` | string[] | surface id(s) this persona is *primary* for; `[]` for a non-primary persona |

`data_traits[]` is the field refinement mines: `field` is the input
parameter/category name, `shape` its realistic pattern (format, length, locale,
edge characteristics), `example` a concrete representative value.

### Persona kinds

Five kinds, each earning its place by unlocking a class of design or test
decision the others miss:

| `kind` | Who | What it unlocks |
| --- | --- | --- |
| `end-user` | a human using the product UI/CLI directly | happy-path + realistic-input test data for the primary surface |
| `operator` | runs/deploys/monitors the system (SRE, admin) | operability, observability, and failure-recovery requirements |
| `api-consumer` | another team's developer integrating our API | the "user" is a developer; `data_traits` describe **request payloads**, not UI input |
| `negative` | a legitimate user who produces problematic-but-innocent input | robustness/validation cases — wrong formats, empty fields, huge inputs, unusual locales (no malice) |
| `adversarial` | an attacker deliberately probing for weaknesses | security corner cases — injection, auth bypass, malformed/oversized input |

`negative` and `adversarial` are distinct on purpose: the first hardens
validation against honest mistakes, the second against attacks. Include an
`adversarial` (and usually a `negative`) persona for any surface that accepts
untrusted input.

### Registry conventions

Baked into the schema so a registry stays useful, not decorative:

- **3–7 personas.** Fewer misses a real class of user; more is unmaintainable
  fluff.
- **One primary per surface.** Each surface has exactly one persona whose
  `primary_for` names it — the default voice a story is written for. Others may
  be secondary (`primary_for: []`).
- **No demographic fluff.** Age, gender, and location appear **only** when they
  change a design or test decision. The test for every field: *could this value
  change what we build or how we test it?* If not, cut it.
- **Cover the untrusted-input surfaces.** A surface that accepts external input
  gets at least an `adversarial` persona; developer-facing surfaces get an
  `api-consumer`.

### Provenance and staleness detection

The block is **generated from the prose**, so the prose can silently outrun it.
Provenance makes that detectable — the same mechanism `story-spec/v1` uses:

- **What is hashed.** The bytes strictly **between** the
  `<!-- personas:prose:start -->` and `<!-- personas:prose:end -->` sentinels —
  the authoritative persona prose, nothing else.
- **Normalisation (so the hash is reproducible).** Apply in this exact order:
  (1) convert line endings to `LF`; (2) strip trailing whitespace from each
  line; (3) drop leading and trailing **blank** lines, where "blank" means empty
  *after* step 2; (4) append exactly one trailing `LF`. Then take the SHA-256 of
  the resulting UTF-8 bytes, lowercase hex, stored as `provenance.prose_sha256`.
  The fixed order matters: an implementer who dropped blank lines before
  stripping trailing whitespace could hash a different byte string.
- **The check.** A consumer recomputes the hash over the current prose region and
  compares. **Match** → the block is in sync with its prose. **Mismatch** → the
  prose was hand-edited after generation; the block is **stale**, and the
  consumer flags it and routes the human to `/product:define-personas` to
  regenerate rather than trusting the drifted block.

This is the whole staleness machinery — no background job. The registry is
re-derived exactly when reality (the prose a human edited) contradicts the
generated mirror, on the next pull by a consumer.

## Product charter contract (`charter/v1`)

A **product charter** says what a product is for, who it serves, what wins when
goals conflict, what it builds and what it deliberately does not, and how that
direction has changed over time (#3205). It lives at `docs/product/charter.md`
in a target repo, found through the product-document lookup like any product
document ([The `product` plugin](#the-product-plugin--outside-the-languagetopic-model)).
The `product` plugin owns it: `product/scripts/validate-charter.zsh` checks it.

### The charter file (`docs/product/charter.md`)

The same two-layer shape as the persona registry. The prose is
human-authoritative and sits between `<!-- charter:prose:start -->` and
`<!-- charter:prose:end -->`. It is followed by a collapsed `<details>` block
holding one fenced `json` object, the generated mirror. Provenance is the
persona contract's mechanism, unchanged: `provenance.prose_sha256` hashes the
bytes between the two sentinels, normalised and compared exactly as
[Provenance and staleness detection](#provenance-and-staleness-detection)
states for `personas/v1`. This section does not restate it.

The prose sections come in this order: Summary, Purpose and background, Who it
serves, Values, What we build, What we deliberately don't build, Direction
changes. Each is one level-two heading with exactly that text, and the prose
holds no other level-two heading. Who it serves names persona ids and links the registry;
it never redefines a persona. Direction changes is a dated log, newest first.

### The `charter/v1` block

An invented example: a small note-taking product with three values, two
non-goals, and one direction change that retires a non-goal
(`prose_sha256` is an illustrative digest):

```json
{
  "schema": "charter/v1",
  "provenance": {
    "generated_by": "charter-definer via /product:define-charter",
    "generated_at": "2026-11-12T10:00:00Z",
    "prose_sha256": "4f1c2e8a9b3d5f7061c2e4a6b8d0f1325476a8b9cadbecfd0e1f2a3b4c5d6e7f"
  },
  "title": "Jotter charter",
  "appendices": ["docs/principles.md"],
  "purpose": "Capture a thought in seconds, on any device, and find it again.",
  "background": "Note apps grew into project tools; Jotter stays a notebook.",
  "serves": ["sam-student"],
  "values": [
    {
      "id": "V-1",
      "status": "active",
      "ref": { "path": "docs/principles.md", "anchor": "quiet-by-default", "title": "Quiet by default" }
    },
    { "id": "V-2", "status": "active", "statement": "A note is never lost, even offline." },
    { "id": "V-3", "status": "active", "statement": "Plain text first." }
  ],
  "scope": [
    { "id": "S-1", "status": "active", "statement": "Fast capture on a phone, offline first." }
  ],
  "non_goals": [
    {
      "id": "NG-1",
      "status": "retired",
      "statement": "No sharing of notes.",
      "rationale": "Sharing pulls a notebook toward a collaboration tool."
    },
    { "id": "NG-2", "status": "active", "statement": "No team workspaces.", "rationale": "Jotter is for one writer." }
  ],
  "direction_changes": [
    {
      "id": "DC-2026-11-1",
      "date": "2026-11-12",
      "from": "Notes are never shared.",
      "to": "One note can be sent as a read-only link.",
      "rationale": "Writers asked to send a single note to a friend.",
      "affects": ["NG-1"],
      "evidence": ["#42"]
    }
  ]
}
```

**Field contract.**

| Field | Type | Value |
| --- | --- | --- |
| `schema` | string | `"charter/v1"` |
| `provenance` | object | `generated_by`, `generated_at`, `prose_sha256` (64 lowercase hex digits), as for `personas/v1` |
| `title` | string | the document title a renderer puts on the cover |
| `appendices` | string[] | repo-relative Markdown paths rendered after the charter; may be empty |
| `purpose`, `background` | string | what the product is for, and why it exists |
| `serves` | string[] | persona ids from the repo's persona registry; may be empty |
| `values`, `scope`, `non_goals` | object[] | entries, below |
| `direction_changes` | object[] | the log, below, newest first as in the prose |

**An entry** (a value, a scope item or a non-goal) has a stable `id` — `V-<n>`
for a value, `S-<n>` for a scope item, `NG-<n>` for a non-goal — a `status`,
`active` or `retired`, and exactly one of `statement` (a string) or `ref`
(`{ "path", "anchor", "title" }`: where the repo already states it, and the
link's title). A non-goal with a `statement` also has a `rationale`. A `ref`
exists for a repo that already states its principles on a page of its own.

**A direction change** has `id` (`DC-<yyyy>-<mm>-<n>`, the year and month of
its `date`), `date` (an ISO calendar date, `YYYY-MM-DD`), `from`, `to`,
`rationale`, `affects[]` (the ids of the values, scope items and non-goals it
introduced, changed or retired) and `evidence[]` (issue or PR references; may
be empty).

**The rules.**

- **An entry is never deleted.** A value, scope item or non-goal that no longer
  holds becomes `retired`, and a direction change records its retirement by
  naming it in `affects`.
- **An id is unique in the charter, and never reused or renumbered.**
- Every id in `affects` names a value, scope item or non-goal of the charter,
  and every id in `serves` names a persona in the registry. With no registry
  anywhere, `serves` must be empty.
- A `ref` path and every appendix are files of the charter's own repo. A path
  found only in a linked submodule does not count. The `ref` anchor is not
  checked.

### The validator (`validate-charter.zsh`)

`product/scripts/validate-charter.zsh <charter.md>` checks one charter. It
exits 0 on a valid file, printing `charter: valid`, and 1 on an invalid one,
with one stderr line `charter: <rule>: <detail>` for every violation, not only
the first. It exits 2 on a usage error or an unreadable file; a missing `jq` and
a lookup that fails internally exit 2 too, since neither is a verdict on the
charter. The rules:

| Rule | A violation |
| --- | --- |
| `schema` | the layout or the block's shape breaks the contract: sentinels, the section order, the `<details>` block, a field's type, a `status`, a non-goal's `rationale` |
| `bad-id-shape` | an id that does not have its list's shape |
| `duplicate-id` | an id used more than once |
| `statement-and-ref` | an entry with both |
| `neither-statement-nor-ref` | an entry with neither |
| `retired-unnamed` | a retired entry no direction change names in `affects` |
| `unresolved-affects` | an `affects` id the charter does not have |
| `unresolved-serves` | a `serves` id the persona registry does not have, or any `serves` id when no registry is found |
| `ref-missing` | a `ref` path that is not a file of the repo |
| `appendix-missing` | an appendix that is not a file of the repo |
| `bad-date` | a direction change whose `date` is not a calendar date, or not in the month its id names |
| `direction-order` | a direction change listed before a newer one: a later `date`, or on the same date a higher `n` in `DC-<yyyy>-<mm>-<n>` |
| `stale-prose` | `provenance.prose_sha256` does not match the prose |

The repo is the git work tree holding the charter, or the current directory
outside git. The persona registry is the lookup's answer for
`docs/personas.md`, so a registry in a linked submodule counts. When that
lookup stops at a declared submodule that is not initialised, the `serves`
check cannot complete: the validator exits 2, and it is not an
`unresolved-serves` violation.

**The validator checks a single file, so it cannot see an active entry reworded
in place, an entry deleted, an id renumbered or reused, or a retired entry
named only by the change that introduced it.** Catching those
means comparing the charter with its earlier versions, which is a different
tool. Until one exists, they are left to the change itself: whoever changes an
entry's meaning adds a direction change, and the human who approves the PR
reads the diff for every one of them.

## Protection scheme (`protection-scheme/v1`)

A **protection scheme** is the scale an owner assesses a product against
(#3270, epic #3269): classes, ordered named levels, and per class and level the
criteria, an upper damage bound and a tolerable duration. The owner writes it
once, as a data file beside their human-readable policy; the family ships none.
It lives at `docs/product/protection-scheme.yaml` in a target repo, found
through the product-document lookup like any product document
([The `product` plugin](#the-product-plugin--outside-the-languagetopic-model)),
so it may sit in a linked policy repository. The `product` plugin owns it:
`product/scripts/validate-protection-scheme.zsh` checks it.

**The family hard-codes no class, no level name and no level count.** Every
script reads them from the scheme.

### The scheme file (`docs/product/protection-scheme.yaml`)

An invented example: three levels and two classes, one judged by its criteria
and amounts alone and one that also carries a tolerable outage:

```yaml
schema: protection-scheme/v1
currency: EUR
levels:
  - { id: L1, name: Routine }
  - { id: L2, name: Serious }
  - { id: L3, name: Severe }
classes:
  - id: secrecy
    name: Secrecy
    guide: none
    guide_label: null
    levels:
      L1: { criteria: Disclosure embarrasses a team., damage_up_to: 10000, tolerates: null }
      L2: { criteria: Disclosure reaches customers., damage_up_to: 250000, tolerates: null }
      L3: { criteria: Disclosure ends a customer relationship., damage_up_to: null, tolerates: null }
  - id: uptime
    name: Uptime
    guide: duration
    guide_label: Tolerable outage
    levels:
      L1: { criteria: Staff work around it on paper., damage_up_to: 10000, tolerates: P1W }
      L2: { criteria: Orders are a day late., damage_up_to: 250000, tolerates: P1D }
      L3: { criteria: Orders are lost., damage_up_to: null, tolerates: PT4H }
```

**Field contract.**

| Field | Type | Value |
| --- | --- | --- |
| `schema` | string | `"protection-scheme/v1"` |
| `currency` | string | the one currency every amount is in |
| `levels` | object[] | the levels, lowest first, each exactly `id` and `name` |
| `classes` | object[] | each `id`, `name`, `guide`, `guide_label` and `levels`, below |

**A class** has a `guide`, `none` or `duration`: a `duration` class also
names a tolerable duration per level (a tolerable outage, say), and its
`guide_label` names that duration; a `none` class's `guide_label` may be null.
Its `levels` maps every level id to an entry of exactly three fields:
`criteria` (text), `damage_up_to` (a whole, non-negative amount written as a YAML
integer, with no decimal point and no exponent, or null) and `tolerates` (a
duration, or null; always null in a `none` class).

**Durations** are ISO-8601 with weeks, days, hours and minutes only: `P2W`,
`P14D`, `P1DT12H`, `PT15M`. The same length written two ways is equal (`P14D`
and `P2W`, `PT24H` and `P1D`). Months and years are rejected, since they have no
fixed length, and so are seconds. `product/scripts/duration-seconds.zsh
<duration>` prints a duration's seconds and exits 2 on anything else, its
stderr opening `duration: unsupported: <value>` and then giving the reason.

**The rules.**

- **A level holds only an upper bound, so no hole can be written.** Within a
  class, every level but the top has a `damage_up_to` above the one before,
  and the top level is unbounded; every amount therefore lands in exactly one
  level. **A value on a boundary belongs to the lower level.** A class judged
  by its criteria alone has no bound on any level.
- **Durations get stricter level by level.** Each level of a `duration` class
  tolerates strictly less than the level below; a null (anything is tolerated)
  may sit only below every level that names a duration.
- **The owner closes any gap of a written policy when writing the file.** A
  written policy often leaves a range between two levels unassigned, or lets
  two levels overlap; the scheme cannot express either, so its owner decides
  where the boundary goes.
- Every class has an entry for every level. Ids are unique among the levels
  and among the classes, and stable: a level or class is never renamed in
  place once an assessment uses it.

### The validator (`validate-protection-scheme.zsh`)

`product/scripts/validate-protection-scheme.zsh <scheme.yaml>` checks one
scheme. It exits 0 on a valid file, printing `protection-scheme: valid`, and 1
on an invalid one, with one stderr line `protection-scheme: <rule>: <detail>`
for every violation, not only the first. It exits 2 on a usage error or an
unreadable file; a missing `yq` or `jq` exits 2 too, since neither is a verdict
on the scheme. A file that does not parse as YAML is a `schema` violation. The
rules:

| Rule | A violation |
| --- | --- |
| `schema` | the file's shape breaks the contract: a missing or unknown field, a wrong type, an unknown `guide`, an entry for an undeclared level, a `tolerates` in a `none` class |
| `duplicate-id` | a level id or a class id used more than once |
| `missing-level-entry` | a class with no entry for a declared level |
| `damage-not-increasing` | a level's `damage_up_to` not above the level below's, or an unbounded level under another: the two levels overlap |
| `top-level-bounded` | the highest level of a class has a `damage_up_to` |
| `duration-not-stricter` | a `tolerates` not shorter than the level below's, or null above a level that has one |
| `guide-without-duration` | a `duration` class with no `tolerates` on any level |
| `bad-duration` | a `tolerates` that is not a duration of weeks, days, hours and minutes |
| `bad-amount` | a `damage_up_to` that is not a whole, non-negative number written as a YAML integer: `250.000` and `1e4` are whole-valued but are not integers |

Each detail names the class and the levels involved, by id and name.

## Protection needs (`protection-needs/v1`)

A **protection-needs assessment** rates one whole product against the owner's
[protection scheme](#protection-scheme-protection-schemev1) (#3271, epic #3269):
the kinds of information the product holds, the product's level per
class, what each component contributes to it, the targets the owner has decided,
and a dated log of changes. A component, a repo or a single Feature is never
rated on its own; a component states only its contribution to the whole. The
assessment lives at `docs/product/protection-needs.md` in a target repo, found
through the product-document lookup like any product document
([The `product` plugin](#the-product-plugin--outside-the-languagetopic-model)),
one per product, like the charter. The `product` plugin owns it:
`product/scripts/validate-protection-needs.zsh` checks it.

### The assessment file (`docs/product/protection-needs.md`)

The same two-layer shape as the charter. The prose is human-authoritative and
sits between `<!-- protection-needs:prose:start -->` and
`<!-- protection-needs:prose:end -->`. It is followed by a collapsed `<details>`
block holding one fenced `json` object, the generated mirror. Provenance is the
persona contract's mechanism, unchanged: `provenance.prose_sha256` hashes the
bytes between the two sentinels, normalised and compared exactly as
[Provenance and staleness detection](#provenance-and-staleness-detection)
states for `personas/v1`. This section does not restate it.

The prose sections come in this order: Summary, Scope, Kinds of information,
The product's rating, Components, Decided targets, Changes. Each is one level-two
heading with exactly that text, and the prose holds no
other level-two heading. Kinds of information gives, for each kind and class,
the level and one sentence saying what would happen. Changes is a dated log,
newest first.

### The `protection-needs/v1` block

An invented example: a small booking product with three kinds, two components,
a raised rating with its aggregation argument and one decided target, rated on
the invented scheme above (`prose_sha256` is an illustrative digest):

```json
{
  "schema": "protection-needs/v1",
  "provenance": {
    "generated_by": "protection-assessor via /product:assess-protection-needs",
    "generated_at": "2026-11-20T10:00:00Z",
    "prose_sha256": "9a3c5e7f1b2d4f6a8c0e1f3a5b7d9c2e4f6a8b0c1d3e5f7a9b2c4d6e8f0a1b3c"
  },
  "scheme": {
    "path": "docs/product/protection-scheme.yaml",
    "origin": "linked:policy",
    "version": "3f2a9c1e5b7d4f6a8c0e2b4d6f8a1c3e5b7d9f0a"
  },
  "components": [
    { "id": "booking-api", "name": "Booking API", "status": "active" },
    { "id": "web-app", "name": "Web app", "status": "active" }
  ],
  "kinds": [
    {
      "id": "K-1",
      "name": "Guest contact details",
      "status": "active",
      "classes": {
        "secrecy": { "level": "L2", "scenario": "A leaked list of guests reaches the press." },
        "uptime": { "level": "L1", "scenario": "Staff call guests back later." }
      }
    },
    {
      "id": "K-2",
      "name": "Booking calendar",
      "status": "active",
      "classes": {
        "secrecy": { "level": "L1", "scenario": "A competitor sees how full the tables are." },
        "uptime": { "level": "L2", "scenario": "Guests are turned away for a day." }
      }
    },
    {
      "id": "K-3",
      "name": "Menu and opening hours",
      "status": "active",
      "classes": {
        "secrecy": { "level": "L1", "scenario": "Nothing here is private." },
        "uptime": { "level": "L1", "scenario": "Guests phone instead." }
      }
    }
  ],
  "rating": {
    "secrecy": {
      "level": "L3",
      "derivation": "raised",
      "justification": "The booking API holds every guest of the group in one database, so one breach exposes all of them."
    },
    "uptime": { "level": "L2", "derivation": "highest", "justification": null }
  },
  "contributions": [
    {
      "component": "booking-api",
      "handles": ["K-1", "K-2", "K-3"],
      "classes": {
        "secrecy": { "contribution": "breaks", "reason": "Every guest's details leak." },
        "uptime": { "contribution": "breaks", "reason": "Nobody can book." }
      }
    },
    {
      "component": "web-app",
      "handles": ["K-2", "K-3"],
      "classes": {
        "secrecy": { "contribution": "degrades", "reason": "It stores nothing." },
        "uptime": { "contribution": "degrades", "reason": "Guests book by phone." }
      }
    }
  ],
  "targets": [
    { "class": "uptime", "value": "PT12H", "decided_in": "#12" }
  ],
  "changes": [
    {
      "id": "PC-2026-11-1",
      "date": "2026-11-20",
      "what": "First assessment.",
      "why": "Tablebook goes live.",
      "affects": ["K-1", "K-2", "K-3", "booking-api", "web-app"],
      "evidence": ["#12"]
    }
  ]
}
```

**Field contract.**

| Field | Type | Value |
| --- | --- | --- |
| `schema` | string | `"protection-needs/v1"` |
| `provenance` | object | `generated_by`, `generated_at`, `prose_sha256` (64 lowercase hex digits), as for `personas/v1` |
| `scheme` | object | `path`, the relative path looked up (`docs/product/protection-scheme.yaml`), `origin` as the product-document lookup gave it, and `version`, below |
| `components` | object[] | each `id` (a lower-case slug), `name` and `status` |
| `kinds` | object[] | each `id` (`K-<n>`), `name`, `status` and `classes`: class id → `{ level, scenario }` |
| `rating` | object | class id → `{ level, derivation, justification }`; `derivation` is `highest`, `raised` or `lowered` |
| `contributions` | object[] | one per component: `component`, `handles` (kind ids) and `classes`: class id → `{ contribution, reason }` |
| `targets` | object[] | each `class`, `value` (a duration) and `decided_in` (where the owner decided it) |
| `changes` | object[] | the log, newest first: `id` (`PC-<yyyy>-<mm>-<n>`, the year and month of its `date`), `date`, `what`, `why`, `affects[]` (kind and component ids), `evidence[]` |

`status` is `active` or `retired`. Every class and level id is the scheme's.
Every active kind has a level and a scenario in every class of the scheme, the
rating has a level in every class, and every active component's contribution
names every class. A `justification` is null only on a `highest` rating.

**A contribution answers one question, the same in every class:** *if this
component alone failed or was compromised, what happens to the product's need in
this class?* `breaks`: the need is no longer met. For secrecy, information at
the product's level is exposed; for a loss of data, data at that level is gone.
`degrades`: the product is worse, but the need holds. `none`: it does not
matter. The reason is one line.

**The scheme's version** is the commit that last changed the scheme file, in the
repository that holds it, a linked submodule being its own repository; it is
null when no commit has the file. The validator always judges the assessment
against the scheme as it is now. An otherwise valid assessment whose recorded
version differs from the current one is **stale**: the meaning of a level may
have changed, so a human re-confirms the rating and records a new `changes`
entry and the current version in `scheme.version`. The version is a commit id,
so it moves only with a commit: a scheme edit that is not committed keeps the
old version, and a scheme changed on a branch gets another version when that
branch is squashed or rebased onto its target, so its assessment is re-confirmed
after the merge. A shallow clone that lacks the commit reads another version,
and so reads stale.

**The rules.**

- **Highest wins.** A class's rating is the highest level any active kind has in
  that class, unless its derivation says otherwise. With no active kind, the
  highest level is the scheme's lowest.
- **Raising and lowering need a written reason.** `raised` is for aggregation:
  many records of a harmless kind in one place are not harmless. `lowered` is
  for distribution: no single place holds enough to matter. Either needs a
  `justification`. A `raised` rating sits above the highest kind level; a
  `lowered` one sits below it, by at most one level.
- **Coverage.** Every active kind is handled by at least one active component,
  every active component has a contribution, and every id a contribution or a
  change names resolves.
- **Someone carries each need.** For a class rated above the scheme's lowest
  level, at least one active component `breaks` it. A product whose need nobody
  can break has the wrong rating or the wrong contributions.
- **Targets are at least as strict as the level.** A target is a duration in a
  class whose scheme guide is a duration, no longer than the duration the
  product's level in that class tolerates. A level that tolerates anything takes
  any target.
- **Nothing is deleted.** A kind or component that leaves becomes `retired`,
  and a change records its retirement by naming it in `affects`. A kind is
  retired only when the product no longer holds it anywhere, archives and
  backups included. Retired kinds and
  components take no part in the rating, coverage and breaks rules, and need
  neither a scenario nor a level in every class.
- **An id is unique in the assessment, and never reused or renumbered.**

### The validator (`validate-protection-needs.zsh`)

`product/scripts/validate-protection-needs.zsh [--scheme <scheme.yaml>]
<assessment.md>` checks one assessment against the scheme `--scheme` names,
else the product-document lookup's answer for
`docs/product/protection-scheme.yaml`, from the git work tree holding the
assessment or the current directory outside git. For an assessment in a linked
submodule that work tree is the submodule's own, so a caller whose own lookup
found the assessment as `linked:<submodule>` passes `--scheme` with that
lookup's answer for the scheme. It exits:

| Exit | Meaning |
| --- | --- |
| 0 | valid, printing `protection-needs: valid` |
| 1 | invalid, with one stderr line `protection-needs: <rule>: <detail>` for every violation, not only the first |
| 2 | a usage error, an unreadable file, an invalid scheme, or a check that cannot complete (a missing `jq` or `yq`, a lookup that fails internally or finds the scheme's path under a declared submodule's mount) — none of them a verdict on the assessment |
| 3 | no scheme found, so nothing here is active |
| 4 | a declared submodule is not initialised, so the scheme cannot be looked up; the message names `git submodule update --init` |
| 6 | otherwise valid, but stale: the recorded scheme version differs from the current one |

An uninitialised submodule is never read as "no scheme": that would switch every
check off. The rules:

| Rule | A violation |
| --- | --- |
| `schema` | the layout or the block's shape breaks the contract: sentinels, the section order, the `<details>` block, a field's type, a `status`, a `derivation`, a contribution value or its reason, a target in a class whose guide is not a duration |
| `stale-prose` | `provenance.prose_sha256` does not match the prose |
| `bad-id-shape` | a kind, component or change id that does not have its shape |
| `duplicate-id` | an id used more than once, or a component with more than one contribution |
| `bad-date` | a change whose `date` is not a calendar date, or not in the month its id names |
| `unknown-class` | a class id the scheme does not have |
| `unknown-level` | a level id the scheme does not have |
| `missing-class` | an active kind, the rating or an active component's contribution that leaves out a class of the scheme |
| `missing-scenario` | an active kind's level with no scenario |
| `rating-not-highest` | a `highest` rating that is not the highest active kind level, or a `lowered` one that is not below it |
| `unjustified-derivation` | a `raised` or `lowered` rating with no justification |
| `raised-not-above` | a `raised` rating not above the highest active kind level |
| `lowered-too-far` | a `lowered` rating more than one level below the highest active kind level |
| `kind-unhandled` | an active kind no active component handles |
| `component-without-contribution` | an active component with no contribution |
| `unresolved-id` | a contribution's component, a handled kind or a change's `affects` id the assessment does not have |
| `nobody-breaks` | a class rated above the lowest level that no active component breaks |
| `target-too-weak` | a target longer than the duration the product's level tolerates |
| `bad-duration` | a target value that is not a duration of weeks, days, hours and minutes |
| `retired-unnamed` | a retired kind or component no change names in `affects` |

**The validator checks a single file, so it cannot see a rating edited in place
with no change entry, an entry deleted, an id renumbered or reused, or a retired
entry named only by the change that introduced it.** Those are left to the
change itself: the assessing agent proposes a change entry for every rating it
changes and every kind or component it retires, and the human who approves the
PR reads the diff.

### A Feature's kinds and the product's rating

In a repo where the product-document lookup finds a protection scheme, a
Feature's definition says which kinds of information the Feature touches and
carries the product's rating (#3274). It does so under one key of the
definition's `extensions`, the extension point the
[Feature definition contract](#feature-definition-contract-feature-definitionv1)
offers:

```json
"extensions": {
  "protection": {
    "kinds": ["K-1", "K-2"],
    "requirements": {
      "assessment": { "path": "docs/product/protection-needs.md", "prose_sha256": "…", "scheme_version": null },
      "classes": [
        { "class": "uptime", "name": "Uptime", "level": "L2", "level_name": "Serious",
          "requirement": "meet", "damage_up_to": 250000, "tolerates": "P1D", "target": "PT12H" }
      ]
    }
  }
}
```

`kinds` is a non-empty array of the assessment's kind ids, or the string
`"none"` when the Feature touches no kind of information. **Saying nothing is
not allowed: a Feature in a repo with a scheme that has no `kinds` is not
written, while an explicit `"none"` passes.** `requirements` is the output of
`protection-requirements.zsh` with no flag, written by `/product:define-feature`
and never by its agent. With no scheme found, the definition carries no
`protection` key and the product stage behaves as it does without this section.
The rating is the product's: a Feature is never rated on its own.

**`product/scripts/check-feature-kinds.zsh (--kinds <K-1,K-2,…> | --none)
[--repo <dir>]`** finds the scheme and the assessment with the lookup, from
`--repo` or the current directory, checks the assessment with
`validate-protection-needs.zsh --scheme <the scheme found>`, and passes a kind
only when it is an `active` kind of that assessment. `--none` needs the same
valid, current assessment. **`product/scripts/protection-requirements.zsh
[--components <a,b,…>] [--repo <dir>]`** finds and checks them the same way and
prints one JSON object: `assessment` (`path`, relative to the repo,
`prose_sha256`, `scheme_version`) and `classes[]` in the scheme's order, each
`class`, `name`, `level` (the product's rating), `level_name`, `requirement`,
`damage_up_to` and `tolerates` (the scheme's guide values at that level) and
`target` (the assessment's decided target for the class, or `null`). Without
`--components` every class is `meet`: the work is the whole product. With it,
per class the strongest contribution among the named active components
decides: `breaks` gives `meet`, `degrades` gives `must-not-worsen`, `none`
gives `none`. Both scripts exit:

| Exit | Meaning, for both scripts |
| --- | --- |
| 0 | the kinds are known, or `--none`; the requirements printed |
| 1 | an unknown or retired kind, or an unknown or retired component, each named on stderr |
| 2 | a usage error — neither `--kinds` nor `--none` among them — or a check that cannot complete, an invalid scheme included |
| 3 | no scheme found: nothing here is active, and the caller skips the check |
| 4 | a declared submodule is not initialised; the message names `git submodule update --init` |
| 5 | no assessment found |
| 6 | the assessment is stale |
| 7 | the assessment is invalid; the validator's lines are relayed |

**In the product stage an exit 1, 5, 6 or 7 is a stop that sends the human to
`/product:assess-protection-needs`, and an exit 4 is a stop naming the fix.**
A Feature that touches information the assessment does not know waits until the
assessment knows it.

### A story's components and its protection requirements

On refine-issue's technical stage a story of a Feature names the components it
changes, in its `story-spec/v1` block's `components` (#3601). Where the
Feature's definition carries kinds, a non-empty `extensions.protection.kinds`
array, the stage checks those components against the assessment and records
what the product's rating asks of the story (#3275). A definition with no
`protection` key, because no scheme is found, or with `kinds` `"none"`, is left
alone: no component check and no `protection` field. Neither is a story whose
`components` is `[]`, since it changes no component a class depends on.

**`development/scripts/protection/check-story-components.zsh --components
<a,b,…> --kinds <K-1,…> [--repo <dir>]`** passes when every named component's
contribution lists every named kind in `handles`. It checks the kinds first
with `check-feature-kinds.zsh --kinds`, and relays that check's exit other
than 0 as its own:

| Exit | Meaning for the component check |
| --- | --- |
| 0 | every named component handles every named kind |
| 1 | a named component does not handle a named kind, one stderr line `<component> does not handle <kind>` per pair, or a component that is not an active component of the assessment, or an unknown or retired kind |
| 2 | a usage error, or a check that cannot complete |
| 3 | no scheme found: the caller skips the check |
| 4 | a declared submodule is not initialised |
| 5, 6, 7 | no assessment, a stale one, an invalid one |

The stage stops on its exit 1, and also when the refiner judges that the story
alters a component's contribution in a class, naming the component, the class
and the reason. Every such stop sends the human to
`/product:assess-protection-needs`. Otherwise the stage writes the output of
`protection-requirements.zsh --components <the story's components>`, as
printed, into the block's `protection` field. `story-readiness` rejects a story
as stale when its `protection.assessment.prose_sha256` or `scheme_version` no
longer matches the current assessment's, and the readiness-stamp key carries
the current assessment, so a re-assessment re-gates the story.

**The scripts are copies.** `development/scripts/protection/` holds
byte-identical copies of `product`'s `validate-protection-scheme.zsh`,
`duration-seconds.zsh`, `validate-protection-needs.zsh`,
`protection-requirements.zsh`, `check-feature-kinds.zsh`, `prose-hash.zsh` and
`resolve-product-doc.zsh`, held identical by a `cmp` test, so neither plugin
needs the other installed.

## Feature definition contract (`feature-definition/v1`)

A **Feature definition** says what one Feature is for, who it serves, the
scenario it enables and the behaviour that shows it works (#3598, epic #3199).
**There is one file per Feature, at `docs/product/features/<issue>/definition.md`**
in the repo where the Feature's issue is filed, `<issue>` being that issue's
number. The directory is the one the Feature's other product documents, its
mockups for one, share. The `product` plugin owns it:
`product/scripts/validate-feature-definition.zsh` checks it.

**The issue only links to the file.** The Feature's issue body carries a link
to `definition.md` and no copy of its content, so the definition has one source
and changes only through a PR, like its first version.

**A Feature is Defined only when a valid `definition.md` whose `gate` section
passes and whose gate hash matches the content is on the default branch.** A
definition on a branch, or one edited after its gate ran, is not Defined.
Judging the gate and reading the default branch is the Defined check's (#3599),
not this validator's.

### The definition file (`docs/product/features/<issue>/definition.md`)

The same two-layer shape as the charter. The prose is human-authoritative and
sits between `<!-- feature-definition:prose:start -->` and
`<!-- feature-definition:prose:end -->`. It is followed by a collapsed
`<details>` block holding one fenced `json` object, the generated mirror.
Provenance is the persona contract's mechanism, unchanged:
`provenance.prose_sha256` hashes the bytes between the two sentinels, as
[Provenance and staleness detection](#provenance-and-staleness-detection)
states for `personas/v1`. This section does not restate it. The prose sections
are the writer's to choose; the validator checks none of them.

### The `feature-definition/v1` block

An invented example: a small table-booking product with one persona, three
criteria, one non-functional target and one `extensions` key, shown as an
example only (`prose_sha256`, `gate.sha256` and `gate.charter_version` are
illustrative digests):

```json
{
  "schema": "feature-definition/v1",
  "provenance": {
    "generated_by": "feature-definer via /product:define-feature",
    "generated_at": "2026-12-11T10:00:00Z",
    "prose_sha256": "6a1f0c3e5b7d9f1a2c4e6b8d0f2a4c6e8b0d2f4a6c8e0b2d4f6a8c0e2b4d6f8a"
  },
  "issue": 42,
  "title": "Cancel a table booking",
  "personas": ["mara-diner"],
  "problem": {
    "statement": "A diner whose plans change cannot give her table back, so it stands empty all evening.",
    "serves": ["V-1", "S-2"]
  },
  "use_case": {
    "actor": "mara-diner",
    "goal": "give back a table she no longer needs",
    "scenario": "Mara opens her booking on the way home and cancels it; the table is offered to the next diner."
  },
  "acceptance_criteria": [
    { "id": "AC-1", "text": "A diner can cancel her own booking until the booked time." },
    { "id": "AC-2", "text": "A cancelled table shows as free to every diner within ten seconds." },
    { "id": "AC-3", "text": "A diner cannot cancel another diner's booking." }
  ],
  "non_functional": [
    {
      "id": "NF-1",
      "target": "a cancellation completes within two seconds",
      "measure": "95th percentile on a mobile connection",
      "reason": "diners cancel on the move"
    }
  ],
  "out_of_scope": ["Moving a booking to another time."],
  "extensions": { "has_ui": true },
  "gate": {
    "verdict": "defined",
    "sha256": "0b4d6f8a1c3e5a7c9e1b3d5f7a9c1e3b5d7f9a1c3e5b7d9f1a3c5e7b9d1f3a5c",
    "charter_version": "4f1c2e8a9b3d5f7061c2e4a6b8d0f1325476a8b9cadbecfd0e1f2a3b4c5d6e7f",
    "judged_at": "2026-12-11T10:05:00Z"
  }
}
```

**Field contract.**

| Field | Type | Value |
| --- | --- | --- |
| `schema` | string | `"feature-definition/v1"` |
| `provenance` | object | `generated_by`, `generated_at`, `prose_sha256` (64 lowercase hex digits), as for `personas/v1` |
| `issue` | integer | the Feature's issue number, equal to the name of the directory the file sits in |
| `title` | string | the Feature's title |
| `personas` | string[] | persona ids from the repo's persona registry, at least one: who the Feature serves |
| `problem` | object | `statement`, why the Feature exists in the user's terms, and `serves`, at least one charter id (`V-<n>` for a value, `S-<n>` for a scope item) |
| `use_case` | object | `actor`, `goal` and `scenario`: the scenario, outside-in |
| `acceptance_criteria` | object[] | at least one `{ "id": "AC-<n>", "text" }` |
| `non_functional` | object[] | `{ "id": "NF-<n>", "target", "measure", "reason" }`; may be empty |
| `out_of_scope` | string[] | what the Feature deliberately leaves out; may be empty |
| `extensions` | object | keys other epics add; may be empty |
| `gate` | object or null | the product gate's verdict, `null` until the gate has run |

**Criteria describe behaviour.** An acceptance criterion states what a user can
observe, never how it is built: it names no file, module, library or wiring.
The validator cannot judge that, so the product gate does.

**`extensions` is the one extension point.** An epic that needs a Feature to
carry more adds one key under `extensions` and validates it in its own skill
or gate. **Keys under `extensions` are accepted and never checked by this
validator**, so `product` needs no registry of them. Adding a top-level field
is a change to this contract. The protection-needs epic's key is `protection`
([A Feature's kinds and the product's rating](#a-features-kinds-and-the-products-rating)),
which `/product:define-feature` checks.

**The gate section** is `{ "verdict", "sha256", "charter_version",
"judged_at" }`: `verdict` is `defined` or `needs-work`, `sha256` is the
`prose-hash.zsh` digest of the prose and the block with `gate` set to `null`,
`charter_version` names the charter version the gate judged against, and
`judged_at` is when it judged. The validator checks only that shape. The gate
stamp is the one writer of `sha256` and `charter_version` and the Defined check
their one reader (#3599): how the digest is computed and what names a charter
version are fixed in [The gate and Defined](#the-gate-and-defined), and whether
`sha256` matches the content is the Defined check's question.

### The validator (`validate-feature-definition.zsh`)

`product/scripts/validate-feature-definition.zsh <definition.md>` checks one
definition. It exits 0 on a valid file, printing `feature-definition: valid`,
and 1 on an invalid one, with one stderr line `feature-definition: <rule>:
<detail>` for every violation, not only the first. It exits 2 on a usage error,
an unreadable file, or a check that cannot complete: a missing `jq`, a lookup
that fails internally, or a charter or persona-registry lookup stopped by a
declared submodule that is not initialised. None of those is a verdict on the
definition. The rules:

| Rule | A violation |
| --- | --- |
| `schema` | the layout or the block's shape breaks the contract: sentinels, the `<details>` block, the `schema` value, a field present with the wrong type, a digest that is not 64 lowercase hex digits, a gate verdict that is neither `defined` nor `needs-work` |
| `stale-prose` | `provenance.prose_sha256` does not match the prose |
| `missing-field` | a required field that is absent, `null` (but `gate`) or empty, or an empty `personas`, `problem.serves` or `acceptance_criteria` |
| `bad-id-shape` | a criterion id that is not `AC-<n>`, a target id that is not `NF-<n>`, or a `problem.serves` id that is not `V-<n>` or `S-<n>` |
| `duplicate-id` | an id used more than once among the criteria and the targets |
| `unresolved-serves` | a `problem.serves` id that is not a value or scope item of the charter, active or retired, or any of them when no charter is found; whether a retired entry may still be served is the product gate's to judge (#3599) |
| `unknown-persona` | a `personas` id the persona registry does not have, or any of them when no registry is found |
| `issue-mismatch` | a block `issue` that is not the name of the file's directory, or a directory name that is not an issue number |

The repo is the git work tree holding the definition, or the current directory
outside git. The charter is the product-document lookup's answer for
`docs/product/charter.md` and the persona registry its answer for
`docs/personas.md`, so either may live in a linked submodule.

### The gate and Defined

Three parts of the `product` plugin decide whether a Feature is Defined
(#3599). **The gate judges, the stamp writes, the check reads.**

**The product gate** is the `definition-gate` agent
(`product/agents/definition-gate.md`). Given `{ repo, issue, definition_path
}`, it judges a definition the validator has passed from the product side only
and returns one JSON object, `{ "verdict": "defined" | "needs-work" |
"cannot-judge", "findings": [{ "check", "detail" }], "summary" }`. It writes
nothing: its tools are read-only. **It rejects an acceptance criterion that
names an implementation, a Feature that serves no active charter entry or hits
an active non-goal, an unknown persona, and a non-functional target with no
measure**, as well as a field that is not specific and a criterion that is not
testable. Serving a retired charter entry is a finding too. When it cannot read
the definition, the charter, the persona registry or the page an active
non-goal's `ref` names it returns `"verdict": "cannot-judge"` with no findings,
which the stamp refuses, so an input it could not read never becomes a
`defined`. Its checks, by name, are stated in the agent and nowhere else. Keys
under `extensions` are not judged until the epic that adds a key adds its check
to the gate.

**The digest** that binds a verdict to the content is
`product/scripts/definition-digest.zsh <definition.md>`, the one recipe both
other scripts call: the prose region between the sentinels, then one line
holding the json block rewritten as `jq -cS '.gate = null'`, hashed with
`prose-hash.zsh`. So the block's layout, its key order and its `gate` section
never move the digest, and any change to the prose or to any other block field
does.

**The stamp**, `product/scripts/stamp-definition-gate.zsh --file
<definition.md> --verdict-file <verdict.json>`, is the one writer of the `gate`
section. It sets `verdict` from the gate's verdict, `sha256` to the digest,
`charter_version` to the charter's `provenance.prose_sha256` (the charter found
as the validator finds it) and `judged_at` to the time it ran, in UTC. It
rewrites only the json block and keeps every other line byte for byte. It exits
0 on a stamp, 2 on a usage error or a check that cannot complete, and 3 when the
file fails the validator, which it then leaves byte-identical. **A definition
the validator rejects is never stamped.**

**The Defined check**, `product/scripts/feature-defined.zsh --repo-dir <dir>
--issue <N> [--ref <ref>]`, reads the definition, the charter and the persona
registry at `<ref>` with git, `origin/HEAD` by default, and **never the working
tree**. A document a linked submodule carries is read at the commit `<ref>`
pins it to. It exits 0 with `{"defined":true,"path","sha256"}` only for a
valid definition whose gate verdict is `defined` and whose `gate.sha256` is the
digest of its content. Otherwise it exits 1 with `{"defined":false,"reason"}`,
the first of these that holds:

| Reason | When |
| --- | --- |
| `missing` | no definition at `<ref>` |
| `invalid` | the definition fails the validator, whose violations go to stderr |
| `not-gated` | its `gate` is `null` |
| `stale-gate` | `gate.sha256` is not the digest of the content: it was edited after the gate ran |
| `needs-work` | the gate's verdict is `needs-work` |

A stale gate is reported before its verdict, because a verdict judged on other
content says nothing about this content. It exits 2 on a usage error and 3 on a
git failure or a check that cannot complete: a ref that does not resolve, a
directory that is no git repository, or a submodule that may hold the charter
or the registry and has no local checkout.

**`charter_version` is recorded, not compared.** The Defined check does not
re-judge a Feature when the charter changes; a later check that does reads it
from there.

## Product board (#3621)

Each product has one GitHub Project, its **board**: the open project linked to
the repository whose title is `<name> board`, where `<name>` is the
repository's name. When the run itself creates the GitHub repository,
bootstrap creates it, its Status options, its Work type, Size and Lane fields and
its views with `development/scripts/board/create-board.zsh` (#3622, #3794),
which then runs `sync-board.zsh --all`. **The board is a view of issue state,
never a second source of truth: nobody moves a card by hand.** Its Status
column has six options, in this order: To analyse, Defined, Ready,
In progress, In test and Done.

**The rule** is `product/scripts/board-status.zsh`. It reads one JSON object of
facts on stdin and prints exactly one status, and the first matching row wins:

| # | When | Status |
| --- | --- | --- |
| 1 | closed as completed; any other close | Done; `archive` |
| 2 | open, with at least one sub-issue and all of them closed, or a merged closing PR | In test |
| 3 | open, with an open closing PR, some sub-issues closed, or a child PR open | In progress |
| 4 | open, with a story-spec/v1 block and no `needs-refinement` label | Ready |
| 5 | an open `type:feature` that is Defined | Defined |
| 6 | anything else | To analyse |

An epic with no sub-issues is never In test by its sub-issues: none closed of
none is not all closed, so only a merged closing PR puts it there. Defined is
the Defined check of *The gate and Defined*, and only a `type:feature` reaches
it. The facts' names and types are stated in the script's header and in
`docs/reference/product-board.md`.

**The sync** is `product/scripts/sync-board.zsh --repo <owner/name> (--issue
<N> | --all) [--repo-dir <dir>]`. It finds the board, adds a missing open
issue, reads the facts with `gh`, asks `feature-defined.zsh` whether an open
`type:feature` is Defined, and sets Status, or archives the item when the rule
says `archive`. The Defined check reads the checkout at `--repo-dir`, which
must be a fetched checkout of the repository `--repo` names: the default `.`
is right only when the current directory is that checkout. Idea capture passes
no `--repo-dir`: it syncs only the idea it has just filed, which carries
`type:idea` alone and so is never checked. It keeps no state:
every call derives each item again from issue state. `--all` syncs every open
issue and every unarchived item of this repository the board holds. It exits 0
synced, 2 on a usage error, 3 when it cannot complete the sync (a `gh` call
that fails or gives an answer it cannot
read, an issue that does not exist, a board with no Status field or no option
the rule named, facts the rule refuses, a Defined check that cannot complete,
grooming facts it cannot read, a Work type, Size or Lane field of another kind or
with no option the facts named, or a missing `gh`, `jq` or sibling script), 4
when the token lacks the `project` scope, with a stderr line naming
`gh auth refresh -h github.com -s project`, and 5 when no board is linked, with
a stderr line naming the development plugin's `create-board.zsh`.

**Work type, Size and Lane (#3793).** Beside Status the board has three fields:
Work type, a single-select with Feature, Enabler, Bug and Idea; Size, a
single-select with S, M, L and XL; and Lane, a text field. The sync creates any
of them the board lacks before it syncs the first issue, and on every sync it
sets each one from the issue's `groom/v1` facts (*Grooming facts contract*),
read with `groom-facts.zsh read`, and from nothing else: Work type from `type`
(feature, enabler, bug and idea are Feature, Enabler, Bug and Idea), Size from
`estimate.size`, and Lane from `estimate.touches`. The board's Lane text field
shows the lanes an issue occupies by the rule of *Grooming plan
(`groom-plan/v1`)*, derived from its `groom/v1` facts' `estimate.touches` on
every sync: one lane alone, several in `touches.plugins` order joined by ", ",
and empty when the issue has no facts.
**The clearing rule:** with no facts the sync clears all three, and a fact that
is absent, such as `type: null`, clears its own field, so no field keeps a value
its facts no longer support. Lane is derived, never stored in `groom/v1`. An
archived item's fields are not touched. Bootstrap's `create-board.zsh` creates
the three fields, with these options, when it creates a board, and reuses any
the board already has, so a re-run never duplicates one (#3794).
Development's copy of `sync-board.zsh` is byte-identical to product's, and
development carries a copy of `groom-facts.zsh` in
`development/scripts/product/`, so the development skills set and clear the
three fields with no product plugin installed.

**The credential** is the person's own `gh auth` with the `project` scope.
Nothing is stored, and no App, workflow or repository secret is used.

**Skip with a warning.** A caller that syncs as a side effect of its own work,
such as `/product:capture-idea` after it files an Idea, reports a failed sync as
one warning line and still succeeds: a missing scope or a missing board never
fails the work the board only shows.

## Grooming facts contract (`groom/v1`)

Backlog grooming (epic #3197) records what it found out about an issue that
stays open: the verdict and its evidence, the type, the estimate, for a Feature
the charter scope entry it rests on, and when and against which charter it was
judged. `product/scripts/groom-facts.zsh` (#3780) is the contract's one
implementation: `read` prints an issue's facts, `write` records them, and
`validate` checks a block without writing anything.

### Where the facts live

**The facts are a comment on the issue, never part of its body**: one facts
comment per issue, which the script edits in place. **The groomer adds no
label to an issue that stays open**, and **the approved type is recorded in the
facts, never applied as a `type:` label**. The reason is the readiness stamp's
key (*Readiness stamp contract*): it hashes the issue's body and its labels, so
a grooming write to either would make every Ready issue look changed and send
it through the readiness gate again, at an agent's cost each time. The stamp
lives in a comment for the same reason. A `type:` label would also change how
`refine-issue` and the readiness gate treat the issue.

The comment's first line is exactly `<!-- groom/v1 -->`. One sentence follows,
saying the grooming skill owns the comment, then a collapsed `<details>` holding
one fenced `json` object, the block:

````markdown
<!-- groom/v1 -->
The backlog groomer (`/product:groom-backlog`) owns this comment and edits it in place.

<details>
<summary>Grooming facts (groom/v1)</summary>

```json
{ "schema": "groom/v1", "verdict": "keep", "type": "feature", "…": "…" }
```

</details>
````

The no-argument `/product:groom-backlog` sweep writes the facts comment of an
issue that has none, through `apply-groom-report.zsh`, and leaves an issue that
already has one alone. `/product:groom-backlog --changed <id>[,<id>...]` (#3790)
judges again the open issues whose facts name one of those ids in `rests_on`,
and writes over their facts through that same script. Any other correction of
an existing facts comment goes through `groom-facts.zsh`. The
skill's intake of one issue, `/product:groom-backlog <N>` (#3787), goes through
that script: it judges the issue again and writes over its facts, and
`--firm` replaces only the estimate's grade, size and touches.

A comment is a facts comment only when its first line is the marker and its
author is trusted by the readiness stamp's rule (*Readiness stamp contract*);
one that merely quotes the marker further down, or comes from anyone else, is
not. An issue with two facts comments
is an error that `read` and `write` both report, naming both, and neither
picks one.

### The `groom/v1` block

| Field | Value |
| --- | --- |
| `schema` | `"groom/v1"` |
| `verdict` | `"keep"` or `"refine"`: the facts are written only for an issue that stays open |
| `type` | `"feature"`, `"enabler"`, `"bug"`, `"idea"`, or `null` while no type is approved |
| `evidence` | the evidence for the verdict, as non-empty strings |
| `rests_on` | the charter scope ids (`S-<n>`) the issue rests on; empty unless `type` is `"feature"` |
| `missing` | what a `refine` lacks, as non-empty strings: at least one for `refine`, none for `keep` |
| `estimate` | `{ grade, size, touches: { repo, plugins }, decisions }`, below |
| `judged` | `{ at, charter_version, by }`: a UTC time `YYYY-MM-DDTHH:MM:SSZ`, the charter's `provenance.prose_sha256`, and who judged |

Every field is required, and a field the table does not name is refused.

**The estimate.** `grade` is `"rough"` at intake, when only a size and the repo
or plugin are knowable, and `"firm"` after technical refinement, when the files
are known. `size` is one of:

- `S`: one concern in one plugin or repo area;
- `M`: several files in one plugin or repo area;
- `L`: more than one plugin or repo area;
- `XL`: must be split before it is built.

`touches.repo` is the repository (`owner/name`) and `touches.plugins` the
plugins it touches there. Outside a plugin repo it is empty at grade `rough`,
and at grade `firm` it names the top-level directories the files lie in.
`decisions` names each decision the work needs from a person. The estimate
stores no duration: turning a size into one belongs to the forecast (#3200).

**An example**, for an invented issue: #418 in `acme/widgets` asks for a CSV
export of the order list. It is a Feature resting on the charter's scope entry
`S-3`, one plugin wide and several files deep, with one decision for the owner:

```json
{
  "schema": "groom/v1",
  "verdict": "keep",
  "type": "feature",
  "evidence": ["Asks for CSV export of the order list, which no merged pull request provides yet."],
  "rests_on": ["S-3"],
  "missing": [],
  "estimate": {
    "grade": "rough",
    "size": "M",
    "touches": { "repo": "acme/widgets", "plugins": ["orders"] },
    "decisions": ["Which columns the export carries"]
  },
  "judged": {
    "at": "2026-12-20T09:30:00Z",
    "charter_version": "4f2a9c1e0b7d3a5f6e8c2b1d0a9f7e6c5b4a3d2e1f0c9b8a7d6e5f4c3b2a1d0e",
    "by": "groom-judge"
  }
}
```

### The script (`groom-facts.zsh`)

- `read --repo <owner/name> --issue <N>` prints the block, compact, and exits
  0; 1 when the issue has no facts comment; 2 on a usage error; 3 on a `gh`
  failure, an unreadable block (no single JSON object, or one that fails
  validation) or two facts comments.
- `read-all --repo <owner/name>` prints one compact JSON line per open issue
  of the repository, in issue-number order: `{"number": N, "facts": <block>}`
  where `read` would print the block, and
  `{"number": N, "reason": "no grooming facts"}` or
  `{"number": N, "reason": "facts unreadable: <why>"}` where `read` would exit
  1 or refuse the facts comment. It applies `read`'s trust rule, validation and
  two-comments refusal. Its `gh` calls are bounded by the pages of open issues
  and their comments, never one call per issue. It exits 0, 2 on a usage error
  and 3 on a `gh` failure. `groom-plan.zsh` reads the facts through it.
- `write --repo <owner/name> --issue <N> --file <block.json>` validates the
  block, then creates the facts comment or edits the one there is; a second
  write creates no second comment, and a write of the body the comment already
  holds edits nothing. It exits 0, 2 on a usage error, 3 on a `gh` failure,
  two facts comments or a writer the trust rule does not cover, and 4 on an
  invalid block, in which case it makes no `gh` call at all. A writer the
  trust rule does not cover is known only once the comment exists, so that
  write deletes the comment it created, and a refused write leaves no comment
  behind unless that delete fails, when the script names the comment to delete
  by hand (#3807).
- `validate --file <block.json>` exits 0 on a valid block and 4 on an invalid
  one, 2 on a usage error or a file it cannot read.

A violation is one stderr line `groom: <rule>: <detail>`, and every violation is
reported, not only the first. The rules are `schema` (not one JSON object, or a
`schema` other than `groom/v1`), `missing-field` (a required field absent, named
by its path), `bad-value` (a value outside its set or of the wrong type, a field
the block does not define, `missing` that contradicts the verdict, `rests_on` on
a non-Feature) and `bad-id-shape` (a charter id, repository, plugin name, time
or charter digest of the wrong shape). The script never edits the issue body
and never adds or removes a label: every `gh` call it makes lists, creates,
edits or deletes a comment.

## Grooming rules contract (`grooming-rules/v1`)

A **grooming rule** is a short sentence the maintainer approved once, such as
"a change of wording with no effect on behaviour", that lets backlog grooming
(epic #3197) close an issue it catches as not worth building. A rule closes
nothing else: never an epic, an issue that touches security, or a defect with
an effect a user or operator can observe. The rules live in
`docs/product/grooming-rules.md` in a target repo, found through the
product-document lookup like any product document
([The `product` plugin](#the-product-plugin--outside-the-languagetopic-model)).
`product/scripts/validate-grooming-rules.zsh` (#3781) checks the file.

### The rules file (`docs/product/grooming-rules.md`)

The same two-layer shape as the persona registry and the charter. The prose is
human-authoritative and sits between `<!-- grooming-rules:prose:start -->` and
`<!-- grooming-rules:prose:end -->`. It is followed by a collapsed `<details>`
block holding one fenced `json` object, the generated mirror. The
`<details>` line and its `<summary>` line each follow a
`<!-- markdownlint-disable-next-line MD033 -->` comment, as in the persona
registry, so the inline HTML the contract mandates passes markdownlint without
turning MD033 off for the whole file. Provenance is the persona contract's
mechanism, unchanged: `provenance.prose_sha256` hashes the bytes between the
two sentinels, normalised and compared exactly as
[Provenance and staleness detection](#provenance-and-staleness-detection)
states for `personas/v1`. This section does not restate it.

### The `grooming-rules/v1` block

An invented example, for the note-taking product the charter section uses: two
rules in force and one retired (`prose_sha256` is an illustrative digest):

```json
{
  "schema": "grooming-rules/v1",
  "provenance": {
    "generated_by": "the backlog groomer via /product:groom-backlog",
    "generated_at": "2026-12-20T10:00:00Z",
    "prose_sha256": "7c3e1a9f0b2d4c6e8a1f3b5d7e9c0a2b4d6f8e1a3c5b7d9f0e2a4c6b8d1f3e5a"
  },
  "rules": [
    {
      "id": "GR-1",
      "text": "A change of wording with no effect on behaviour.",
      "status": "active",
      "approved_at": "2026-12-20T10:00:00Z"
    },
    {
      "id": "GR-2",
      "text": "A request for a new colour theme.",
      "status": "retired",
      "approved_at": "2026-12-20T10:00:00Z"
    },
    {
      "id": "GR-3",
      "text": "A request for an export format nobody has asked for twice.",
      "status": "active",
      "approved_at": "2026-12-20T10:05:00Z"
    }
  ]
}
```

| Field | Value |
| --- | --- |
| `schema` | `"grooming-rules/v1"` |
| `provenance` | `generated_by`, `generated_at`, `prose_sha256` (64 lowercase hex digits), as for `charter/v1` |
| `rules` | the rules, below; may be empty |

**A rule** has four fields, all required: `id` (`GR-<n>`, `n` a positive
integer with no leading zero), `text` (the sentence the maintainer approved),
`status` (`active` or `retired`) and `approved_at` (when the maintainer approved
it, a UTC time `YYYY-MM-DDTHH:MM:SSZ`). A field the contract does not name, on
the block or on a rule, is refused.

**The rules.**

- **A rule is retired, never deleted.** A rule that no longer holds becomes
  `retired`: it stays in the file and catches nothing more. A retired rule is
  still valid.
- **An id is unique in the file, and never reused or renumbered.** A retired
  rule keeps its id, so a new rule takes a new one.
- **An active rule's text is never changed in place.** A rule whose wording
  must change, a typo fix included, is retired, and the new sentence is a new
  rule with a new id and its own `approved_at`. Regenerating a stale block
  never carries a changed sentence onto an existing id: where the prose words
  an active rule differently from the block's `text`, that rule is retired
  under its old text and the new sentence becomes a new rule, in the prose
  and the block alike.

### The validator (`validate-grooming-rules.zsh`)

`product/scripts/validate-grooming-rules.zsh <file>` checks one rules file. It
exits 0 on a valid file, printing `grooming-rules: valid`, and 1 on an invalid
one, with one stderr line `grooming-rules: <rule>: <detail>` for every
violation, not only the first. It exits 2 on a usage error or an unreadable
file; a missing `jq` or a missing `prose-hash.zsh` exits 2 too, since neither is
a verdict on the file. The rules:

| Rule | A violation |
| --- | --- |
| `schema` | the layout or the block's shape breaks the contract: the sentinels, the `<details>` block, a block that is not one JSON object, a `schema` other than `grooming-rules/v1`, a field's type or value, a `status`, an `approved_at`, a field the contract does not name |
| `stale-prose` | `provenance.prose_sha256` does not match the prose |
| `missing-field` | a required field absent, named by its path |
| `bad-id-shape` | an id that is not `GR-<n>` |
| `duplicate-id` | an id used more than once, a retired rule's included |

**The validator checks a single file, so it cannot see a rule deleted, an id
reused or renumbered, or an active rule reworded in place.** Catching those
means comparing the file with its earlier versions, which is a different tool.
Until one exists, they are left to the change itself: the human who approves
the PR reads the diff for each of them.

## Grooming report contract (`groom-report/v1`)

Backlog grooming (epic #3197) puts what it found in front of the maintainer as
one report: which open issues could close, on what evidence, and which stay.
`product/scripts/build-groom-report.zsh` (#3784) writes it from the
`groom-evidence/v1` document of `groom-evidence.zsh` and the answers of the
`backlog-judge` agent. **The report proposes and closes nothing**: the script
reads files only and makes no `gh` call.

### The report

One Markdown document: prose for the maintainer, then a collapsed `<details>`
block holding one fenced `json` object, the generated mirror, laid out as the
grooming rules' block is. The prose has five numbered sections in this order,
then the ideas:

1. **Proven closes**, approved as one batch. What a script proved and what the
   judge established are listed apart.
2. **Closes by rule**, grouped by rule id, approved rule by rule.
3. **No longer wanted**, decided one at a time.
4. **Refine**, each issue with what it is missing.
5. **Keep**.

*Ideas to analyse or drop* follows, holding the `idea-idle` issues. A section
with nothing in it is still there. Titles, evidence and rule texts are shown as
plain text: whatever Markdown or HTML they hold is escaped.

### The `groom-report/v1` block

An invented example with one item (`charter_version` is an illustrative digest):

```json
{
  "schema": "groom-report/v1",
  "repo": "acme/widgets",
  "taken_at": "2026-12-20T09:30:00Z",
  "charter_version": "4f2a9c1e0b7d3a5f6e8c2b1d0a9f7e6c5b4a3d2e1f0c9b8a7d6e5f4c3b2a1d0e",
  "counts": {
    "open": 3, "listed": 1, "follows_parent": { "421": 2 },
    "proven_closes": 0, "proven_by_script": 0, "closes_by_rule": 1,
    "no_longer_wanted": 0, "refine": 0, "keep": 0, "ideas": 0
  },
  "items": [
    {
      "number": 421,
      "fingerprint": "03ab5c7e9f1d2b4a6c8e0f1a3b5d7c9e1f2a4b6c8d0e1f3a5b7c9d1e2f4a6b8c",
      "verdict": "close-not-worth-building",
      "tier": "rule",
      "evidence": ["GR-1: it changes the spelling in a code comment and no behaviour."],
      "rule": "GR-1",
      "charter_entry": null,
      "duplicate_of": null,
      "facts": null
    }
  ]
}
```

| Field | Value |
| --- | --- |
| `schema` | `"groom-report/v1"` |
| `repo`, `taken_at` | those of the evidence |
| `charter_version` | the charter's `provenance.prose_sha256` |
| `counts` | the issues in the evidence (`open`), the items (`listed`), the items of each section, and `follows_parent`: per listed issue, how many test cases are counted under it |
| `items` | one per listed issue, by number, below |

`open` is `listed` plus every count in `follows_parent`.

**An item** has every field, `null` where it does not apply:

| Field | Value |
| --- | --- |
| `number`, `fingerprint` | the issue, and its fingerprint in the evidence |
| `verdict` | one of the judge's seven verdict ids, or `idea-idle` |
| `tier` | how the close is approved, below |
| `evidence` | the evidence, as strings; a refused close opens with why it was refused |
| `rule` | the grooming rule, for `close-not-worth-building` |
| `charter_entry` | the contradicted charter entry, for `close-no-longer-wanted`; `null` for an Enabler |
| `duplicate_of` | the issue that carries on, for `close-duplicate` |
| `facts` | the `groom/v1` block proposed for an issue the judge keeps or sends to refinement, whose `type` is the judge's proposal: unless the maintainer approves the types, `type` is recorded as `null` and `rests_on` as `[]`; `null` on every other item, so also on a refused close, which has no estimate |

**`tier`** is `batch` for `close-done`, `close-superseded` and
`close-duplicate`, `rule` for `close-not-worth-building`, `single` for
`close-no-longer-wanted`, and `none` for everything else.

### Test cases

A `follows-parent` issue whose parent is open takes the parent's verdict and
tier and is counted under the parent, not listed. One whose parent is closed has
no parent in the evidence to follow: it is a proven close of its own, listed
under Proven closes with the script-proven items, verdict `close-superseded`,
tier `batch`, and the gatherer's evidence naming the parent and its state.

An open parent that is not in the evidence gives no verdict to follow. Such a
test case is given to the judge although its `proven` is not `null`: it takes
the judge's verdict when there is one, and is otherwise left without a verdict.

### The guards

**Each guard turns a proposed close into `keep`, tier `none`, with the reason in
`evidence`.** They hold whoever proposed the close, a script or the judge:

- a `close-not-worth-building` on an issue with the `epic` label, with
  sub-issues (`sub_issues` above 0), with the `bug` or `type:bug` label, or with
  a security label, which is any label that has `security` as a word of its own;
  letter case does not matter;
- a `close-not-worth-building` that names no rule, and any close that names a
  rule which is not an active rule of the rules file;
- a `close-no-longer-wanted` with no `charter_entry`, or one that is not an
  active value, scope entry or non-goal of the charter. **An Enabler is exempt**:
  its `type` is `enabler`, its `charter_entry` is `null`, and its evidence names
  the architecture document instead;
- a `close-duplicate` whose `duplicate_of` is missing, is the issue itself, is
  not an open issue in the evidence or in `--open`, or is itself proposed for
  closing;
- a close that cites no evidence.

### The script (`build-groom-report.zsh`)

`build-groom-report.zsh --evidence <evidence.json> [--open <evidence-all.json>]
--verdicts <dir> --rules <grooming-rules.md | none> --out <report.md>`. Every
`*.json` file in the verdicts directory is one answer of the judge.
**`--evidence` is what the report sweeps; `--open`, when given, is every open
issue of the same repository, as a second `groom-evidence/v1` document read by
the duplicate guard alone (#3821).** A duplicate of an open issue the sweep left
out then still closes; without `--open` the open issues are those of the
evidence. The charter is the one the
product-document lookup finds from the current directory. The rules file and the
charter must pass their own validators. A rule the judge proposes is not part of
the report.

- **A verdict for a number that is not in the evidence is dropped**, with one
  stderr line naming it, and so is the judge's verdict on an issue a script
  settled: a proven close or `idea-idle`, or a test case that follows a parent
  in the evidence or has a closed parent.
- It exits 0 when the report is written, 2 on a usage error, 3 on an input it
  cannot read, and 4 when an issue is left with no verdict, naming each on
  stderr. Two verdicts for one number are an unreadable input, and so is a
  `keep` or `refine` whose facts `groom-facts.zsh validate` refuses. On 2, 3 and
  4 it writes no report.

### Applying the report (`apply-groom-report.zsh`)

`product/scripts/apply-groom-report.zsh` (#3785) applies a report the
maintainer approved: it closes the approved numbers whose issues are unchanged
since the report and writes the facts of the issues that stay open. Each close
posts one close comment first. **The close comment names the report it applies**:
its first line is `<!-- groom-close/v1 -->` and its second
`<!-- report_sha256: <the report's sha256> -->`. A trusted close comment stops a
second one only when its second line names the report being applied, so the
close comment of an earlier grooming, on an issue reopened since, stops nothing.
The marker never counts an open issue as done.

## Grooming plan (`groom-plan/v1`)

The grooming plan is one order of work over a repository's open issues and the
lanes that work runs in (epic #3197). `product/scripts/groom-plan.zsh` (#3788)
is its one implementation, and `/product:groom-backlog --plan` runs it. It
reads every open issue's `groom/v1` facts (*Grooming facts contract*), its
native `blockedBy` edges and its `priority:` labels, and writes the plan to a
file. It writes nothing to GitHub.

### The order

The order is, in this sequence:

1. **Declared dependencies.** A blocked issue never comes before its blocker.
   Only an edge to an open issue of the same repository orders anything: a
   closed blocker has landed, and one in another repository is not in this
   plan. An open issue with no facts still holds back the issues it blocks.
2. **Priority**: `priority: high`, then no priority label, then
   `priority: low`. An issue carrying both labels counts as `high`.
3. **Filing order**, the issue number.

The must-precede and must-by-date marks and the dates belong to the forecast
(#3200), and the order takes them as data: `--inputs` names a file
`{ "marks": [], "dates": [] }`. #3200 defines their entries, so until then only
empty arrays are accepted, and an `--inputs` file with empty arrays gives the
same plan as none.

### The lanes

A **lane** is a set of issues that cannot run at once without colliding. An
issue's lane is its facts' `estimate.touches.repo`. When that is the plan's own
repository and the repository is a plugin repository (it has
`.claude-plugin/marketplace.json`), each plugin `touches.plugins` names is a
lane instead, since two changes to one plugin collide on its version number, and
an issue that names two plugins occupies both lanes. An issue that names no
plugin keeps the repository as its lane.

Walking the order, an issue **runs now** when no open issue of the same
repository blocks it and none of its lanes is taken yet. It then takes every
one of its lanes. Any other issue with facts **queues** in each of its lanes,
in the order's sequence.

### The `groom-plan/v1` document

```json
{
  "schema": "groom-plan/v1",
  "repo": "acme/widgets",
  "taken_at": "2026-12-21T08:00:00Z",
  "lanes": [
    { "lane": "billing", "now": 12, "queue": [15] },
    { "lane": "orders", "now": 12, "queue": [14, 17] }
  ],
  "waiting_on_person": [ { "number": 17, "decisions": ["Which columns the export carries"] } ],
  "unplaced": [ { "number": 19, "reason": "no grooming facts" } ]
}
```

| Field | Value |
| --- | --- |
| `schema` | `"groom-plan/v1"` |
| `repo` | the repository, `owner/name` |
| `taken_at` | when the plan was taken, UTC `YYYY-MM-DDTHH:MM:SSZ` |
| `lanes` | one entry per lane, sorted by name: `lane`, `now` (the issue number that runs now, or `null`) and `queue` (the issue numbers that wait, in order) |
| `waiting_on_person` | every placed issue whose estimate names decisions, in order, with those `decisions` |
| `unplaced` | every open issue the plan cannot place, by number, with its `reason`: `no grooming facts`, or `facts unreadable: <why>` when `groom-facts.zsh read` refuses the facts comment |

The example's issue #12 names two plugins, so it runs now in both lanes,
and #14 queues behind it in `orders`.

### The script (`groom-plan.zsh`)

`groom-plan.zsh --repo <owner/name> [--inputs <inputs.json>] --out <plan.json>`
writes the plan to `--out` and prints one line,
`groom-plan: <n> lanes, <n> placed, <n> unplaced`. It exits 0 when the plan is
written; 2 on a usage error, an `--inputs` file it cannot read or one that is
not `{ "marks": [], "dates": [] }` with empty arrays, or an `--out` it cannot
write or whose directory does not exist; 3 on a `gh` failure, on a missing `jq`
or `groom-facts.zsh`, on a `groom-facts.zsh` `read-all` that fails for a reason
other than `gh`, on a `groom-facts.zsh` `read` that exits with a code other than
0, 1 or 3, on a `groom-facts.zsh` `read` that exits 0 with output that is not
JSON, on `read-all` output it cannot read, or on a plan build that fails;
and 4 on a dependency
cycle among the open issues, which it names on stderr as
`dependency cycle: #2 is blocked by #3 is blocked by #2`. On 2, 3 and 4 it
writes no plan.

## Acceptance seal contract (`acceptance-seal/v1`)

The seal keeps a repo's acceptance tests out of the hands of the session that
writes the code they check (epic #3830). A manifest committed beside the tests
records every sealed file, and `quality/scripts/acceptance-seal.zsh` (#3831) is
the contract's one implementation: the manifest's only writer once adoption
has added it, and its checker.

### Adoption and what the seal covers

**A repo has adopted quality when `tests/acceptance/SEALED.json` exists on its
default branch.** Nothing else means adopted. Adoption adds the manifest once,
with `"files": {}`, or, when bootstrap renders a first set of acceptance tests,
with one `story` 0 entry per rendered file.

In a new repo, bootstrap writes the first manifest. It lists every file
bootstrap rendered under `tests/acceptance/`, each with the hash of the rendered
file and `story` 0, so no file there is unlisted on the first commit; a repo
where bootstrap rendered none gets `"files": {}`. From then on only `seal`
writes the manifest. Once a repo carries the manifest, bootstrap renders no file
under `tests/acceptance/`. Bootstrap seeds the manifest together with
`scripts/check-acceptance-seal.zsh`, a byte-identical copy of
`acceptance-seal.zsh`, and the `acceptance-seal` workflow that runs its
integrity check on every pull request; its
`development/skills/bootstrap/scripts/seed-acceptance-seal.zsh` writes the
manifest (#3850). Bootstrap's `branch-protection.sh` makes `acceptance-seal` a
required context exactly when the workflow and the script are both on disk, off
the IaC path, so a repo that carries the seal cannot merge a pull request that
breaks it (#3851). Every formatter and linter hook or config bootstrap seeds
excludes `tests/acceptance/`, so none rewrites a sealed file or fails on its
style; the secret, vulnerability and static-analysis scanners it seeds exclude
nothing there and still scan the tree (#3853).

**Exit 4 describes the checkout, never adoption.** `seal` and `check` exit 4
and change nothing when the checkout at `--repo` has no manifest. A caller
decides adoption from the default branch. In an adopted repo an exit 4 is a
broken seal: the checkout deleted the manifest.

**The seal covers every file under `tests/acceptance/` except `SEALED.json`
itself**: the tests, and the helpers and fixtures beside them. Only the
`SEALED.json` directly under `tests/acceptance/` is the manifest; a file of
that name in a subdirectory is a file like any other. A file git ignores and
the manifest does not list, such as a test runner's cache, is not counted. How
the system under test is started, and the CI job that runs the tree, live
outside `tests/acceptance/` and are not sealed.

### The `quality_adoption` maintenance source (#3837)

An existing repo adopts quality through one issue, which `/development:maintenance`
files. `development/skills/maintenance/scripts/quality-adoption.zsh` implements
the source.

- **When it fires.** The `quality_adoption` finding fires for a repo that has at
  least one file under `tests/acceptance/` and no `tests/acceptance/SEALED.json`.
  A repo with the manifest, and a repo with no file under `tests/acceptance/`,
  get no finding. The manifest is looked for in the checkout the run maintains
  and on `origin/HEAD`, the default branch as the clone last fetched it: either
  one means no finding, so a checkout cut before the adoption merged gets none.
  Where the clone has no `origin/HEAD`, `origin/<default>` is read instead, the
  default branch maintenance passes as `--default-branch`.
  A file git ignores is not counted, as the seal's check does not count it.
- **One issue, never a PR.** The finding is project-level, like template drift:
  detected once per run, shown in the run summary, never in a dispatch payload
  and never dispatched to an agent. It files one issue, titled
  `[maintenance] adopt quality: seal the acceptance tests` and labelled
  `maintenance`, and never a PR. No second issue is filed while an open issue
  with that title exists. Only an unscoped run that files issues files it: a
  `--dry-run`, a `--no-issues` run and a run scoped with `--tool` or `--concern`
  report the finding and file nothing. Maintenance never writes the manifest
  and never runs `seal`.
- **The adoption steps, in this order.** The issue body is the steps: (1) add
  the manifest with `"files": {}`, the check script and the workflow, each from
  the bootstrap template it names, and exclude `tests/acceptance/` from the
  formatters and linters; (2) add the Approver policy line, where the repo has
  an Approver policy; (3) a human seals every existing file under
  `tests/acceptance/` once with the seal script's `seal` command; (4) only when
  `check` reports `acceptance-seal: intact` on the default branch, make
  `acceptance-seal` a required check. The sealing step comes before the
  required check because a file the manifest does not list is a broken seal, at
  adoption too. Steps 1 to 3 land in one pull request, and a human takes step 3
  on its branch before it merges: until then that pull request's
  `acceptance-seal` check is red, and no automated run makes it green.
- **Existing tests are sealed at adoption, attributed to the adoption issue.**
  Step 3 seals them as they are, with the adoption issue's number as `--story`,
  so the manifest's `story` field shows which entries came from adoption. Step 3
  is a human's: no automated run seals or reseals. From then on the existing
  tests are sealed like any other test.

### The manifest

```json
{
  "schema": "acceptance-seal/v1",
  "files": {
    "cli/export-orders.bats": {
      "sha256": "0a1b2c3d0a1b2c3d0a1b2c3d0a1b2c3d0a1b2c3d0a1b2c3d0a1b2c3d0a1b2c3d",
      "story": 412
    }
  }
}
```

| Field | Value |
| --- | --- |
| `schema` | `"acceptance-seal/v1"` |
| `files` | one entry per sealed file, keyed by its path relative to `tests/acceptance/`, keys sorted; `{}` when nothing is sealed yet |
| `files.<path>.sha256` | the SHA-256 of the file's bytes, 64 lowercase hex digits |
| `files.<path>.story` | the number of the story whose run last sealed the file, 1 or more; `0` means sealed by bootstrap, and only bootstrap writes `0` |

A path has no leading slash, no empty, `.` or `..` segment and no control
character.

### Who writes the manifest

**Only `acceptance-seal.zsh seal` writes the manifest.** No agent, session or
other script edits `SEALED.json` once adoption has added it. Bootstrap writes
the `story` 0 entries of the manifest it adds itself, never through `seal`:
`seal` refuses `--story 0` and no ledger line carries `story` 0, so the run
check reports a `story` 0 entry the manifest at `<sha>` does not hold as
`unaccounted`. `seal` copies the
files it is given into `tests/acceptance/`, removes the paths it is told to
remove, and records each entry it added, changed or removed in the manifest
and in the ledger. A file whose entry already holds its hash changes nothing.
`seal` never takes a manifest from the directory it copies from.

**A human may edit a sealed test and run `seal` by hand, and a human then
approves that PR.** The ledger of a `seal` run by hand is never rendered into
a PR body, so that body carries no quality evidence for the changed entry and
`approval` exits 1 for it. Outside the quality run, no automated session edits
a sealed file or runs `seal`. The quality run's `seal` is the only automated
writer, and its PR carries the evidence.

### The ledger and the quality evidence

The **ledger** is a JSON Lines file a run keeps outside the repository. `seal`
appends one line per manifest entry it added, changed or removed:

```json
{"ts":"2026-12-23T10:15:00Z","story":412,"path":"cli/export-orders.bats","change":"added","sha256":"0a1b2c3d0a1b2c3d0a1b2c3d0a1b2c3d0a1b2c3d0a1b2c3d0a1b2c3d0a1b2c3d","verdict":"written"}
```

| Field | Value |
| --- | --- |
| `ts` | when `seal` ran, UTC `YYYY-MM-DDTHH:MM:SSZ` |
| `story` | the `--story` the call was given |
| `path` | the entry's path, relative to `tests/acceptance/` |
| `change` | `added`, `changed` or `removed` |
| `sha256` | the entry's new hash, `null` when `change` is `removed` |
| `verdict` | the `--verdict` the call was given, `written` or `corrected` |

**The ledger accounts for a manifest entry when its last line for that path
says what the entry is now**: the same hash and story, or `removed` when the
entry is gone. An earlier line for the same path accounts for nothing.

`evidence` renders a quality run's ledger as the PR body's **Quality evidence** section,
which ends in one hidden line, `<!-- quality-evidence/v1: <the ledger lines as
one compact JSON array> -->`. An empty or absent ledger renders nothing.

### The three checks

1. **Integrity**, `check --repo <dir>`: every file under `tests/acceptance/` is
   listed and matches its hash, and every listed file exists. It reports one
   line per file, `acceptance-seal: <rule>: <path>`, with the rule `changed`,
   `unlisted` or `missing`. It needs no git history, so a CI job can run it on
   any checkout.
2. **The run check**, `check --repo <dir> --base <sha> --ledger <file>`:
   integrity, and every manifest entry that differs from the manifest at
   `<sha>` is accounted for by the ledger. One that is not is reported with
   the rule `unaccounted`. A sealed test and its manifest hash edited by hand
   to agree pass integrity and fail here. A commit with no manifest has no
   entries, and an absent ledger has no lines.
3. **Approval**, `approval --repo <dir> --base <sha> --body-file <pr-body.md>`:
   it exits 1, with one line `acceptance-seal: human-approval: <path>` per
   entry, when an entry that exists in the manifest at `<sha>` was changed or
   removed and the body's `quality-evidence/v1` line does not account for it.
   A PR that only adds entries exits 0. A body with no such line, with two of
   them, or with one that is not an array of ledger lines, carries no
   evidence. `approval` compares manifests only and hashes no file, so its
   exit 0 means no human approval is needed only when integrity also exits 0
   on the same checkout: on any other exit from either a human approves, and
   the stderr line is the reason.

**`<sha>` is the commit the checked-out branch started from**: the merge base
of the checkout's `HEAD` and the default branch, computed again after a
rebase. It is never the default branch's tip, which may hold entries the
branch never touched.

### The script (`acceptance-seal.zsh`)

```text
acceptance-seal.zsh seal --repo <dir> --story <N> --from <dir> --ledger <file>
    --verdict <written|corrected> [--remove <path>]…
acceptance-seal.zsh check --repo <dir> [--base <sha> --ledger <file>]
acceptance-seal.zsh evidence --ledger <file>
acceptance-seal.zsh approval --repo <dir> --base <sha> --body-file <pr-body.md>
```

| Mode | Exit 0 | Exit 1 | Exit 4 |
| --- | --- | --- | --- |
| `seal` | sealed; stdout `acceptance-seal: sealed: <n> added, <n> changed, <n> removed` | — | the checkout has no manifest |
| `check` | intact; stdout `acceptance-seal: intact` | the seal is broken, one stderr line per finding | the checkout has no manifest |
| `evidence` | the section is printed, or there is nothing to print | — | — |
| `approval` | no human approval is needed when integrity also exits 0 | a human approves, one stderr line per entry | — |

Every mode exits 2 on a usage error and 3 on a runtime error: `jq` or a
SHA-256 tool missing, a file or directory it cannot read or write, a manifest
or ledger that is malformed, a `--from` entry that is not a regular file or
that names the manifest, or a `--base` that is no commit of the repo. On 2, 3
and 4 nothing is printed on stdout. `seal` checks everything it can before it
copies the first file. It also exits 3 for a path it is asked both to seal and
to remove, for a `--remove` path that is neither sealed nor present, and for a
`--from` that holds no file when no `--remove` is given: a caller with nothing
to seal does not call `seal`.

## Requirements bundle contract (`requirements-bundle/v1`)

The **requirements bundle** is the only input quality's agent gets
(epic #3830). It is a directory outside the repository holding the documents
that describe a story's behaviour from outside, and nothing else.
`quality/scripts/build-bundle.zsh` (#3832) is the contract's one
implementation.

**The bundle never holds a source file**, a diff, a commit log or anything the
implementing session wrote about its plan. This is a convention the bundle and
a shell-less agent keep, not a sandbox.

### What goes in

The script takes six kinds of input and nothing else. Symlinks are resolved
before any check, and an input that resolves anywhere but where its kind
allows is refused with exit 5, which names it.

| Kind | Bundle path | Where it comes from |
| --- | --- | --- |
| the story | `story.md`, `story-spec.json` | the `--issue-file` the caller fetched: its title and body, and the `story-spec/v1` block `read-story-spec.zsh` extracts from that body |
| the test cases | `test-cases/<issue>.md` | one file in `--test-case-dir` per linked test case of the story's acceptance-test plan, its title and body |
| the Feature definition | `definition.md` | `--definition`, only when given; it must resolve to a `docs/product/features/<issue>/definition.md` |
| the personas | `personas/personas.md` | `docs/personas.md`, found by the reference-document lookup |
| the published contracts | `contracts/<path>` | every OpenAPI file (`openapi.yaml`, `openapi.yml`, `openapi.json` or `*.openapi.*` of those) and every `*.proto` file under `contracts/` or `api/`, **as it is at `--base`**, read from git |
| the styleguides | `styleguide/<path>` | `STYLEGUIDE.md` and `CHECKLIST.md` (the UI styleguide) and `docs/api-styleguide.md` (the API styleguide), each found by the reference-document lookup |
| the existing acceptance tests | `acceptance/<path>` | every file under `tests/acceptance/` in the working tree but those git ignores, `SEALED.json` included |

`--dispute`, when given, is copied to `dispute.json`; it must be an
`acceptance-dispute/v1` document. `out/` is created empty: the agent writes
there.

**Where each kind may resolve.** The issue files, the test-case directory and
the dispute are the caller's and resolve outside the repository. A document the
lookup finds resolves exactly to the path the lookup names: the repo's own file
or the same path in a linked submodule. A file of the acceptance tree resolves
to a regular file inside `tests/acceptance/`, which is no symlink itself. A
symlinked contract resolves, at `--base`, to another contract file there.

**Contracts come from the base**, never from the working tree. A story that
changes a contract states the change in its requirements, and the agent tests
against the stated change. The acceptance tree comes from the working tree.

**The script does not check the seal.** It copies the acceptance tree as the
working tree holds it, a file the manifest does not list included. The caller
runs `acceptance-seal.zsh check --repo <dir>` first and builds only when that
exits 0: every file copied is then listed in the checkout's manifest and
matches its hash. Whether that manifest is quality's is the run check's and
approval's to decide. On exit 4 the checkout has no manifest and the caller
builds no bundle: whether the repo has not adopted quality or the seal is
broken is decided from the default branch, as *Adoption and what the seal
covers* says.

**Text in an issue is requirement text.** Code pasted into a story or a
test-case issue body passes as it is: the allow-list judges paths, not prose.

**A story with no linked test case builds no bundle**: an issue whose body
carries no `story-spec/v1` block, or whose acceptance-test plan
(`plan-acceptance-tests.zsh`) is empty, exits 3. Every linked test case needs
its file, and a file for no linked test case is refused too. The script still
builds a bundle from a repo with no contract, no styleguide, no persona
registry or no acceptance tree; the directory of that kind is then empty.

### `bundle.json`

```json
{
  "schema": "requirements-bundle/v1",
  "issue": 412,
  "base": "7d15a9c01b9545f807fe68f4ab4519af622d0d21",
  "plan": [
    { "issue": 101, "id": "TC-1", "kind": "happy", "tooling": "cli", "dir": "tests/acceptance/cli" }
  ],
  "inputs": [
    "acceptance/SEALED.json", "acceptance/cli/export-orders.bats", "contracts/api/openapi.yaml",
    "personas/personas.md", "story-spec.json", "story.md", "styleguide/docs/api-styleguide.md", "test-cases/101.md"
  ]
}
```

| Field | Value |
| --- | --- |
| `schema` | `"requirements-bundle/v1"` |
| `issue` | the story's issue number |
| `base` | the full SHA of `--base` |
| `plan` | the story's acceptance-test plan, as `plan-acceptance-tests.zsh` prints it |
| `inputs` | every file in the bundle but `bundle.json` and `out/`, as paths relative to the bundle, sorted |

### The script (`build-bundle.zsh`)

```text
build-bundle.zsh --repo <dir> --base <sha> --issue-file <issue.json> --test-case-dir <dir> --out <dir>
    [--definition <definition.md>] [--dispute <dispute.json>] [--development <dir>]
```

`<issue.json>` and each test-case file are `gh issue view <N> --json
number,title,body`. **The caller fetches them: the script never calls `gh`.**
It runs three `development` scripts, `read-story-spec.zsh`,
`plan-acceptance-tests.zsh` and `resolve-reference-doc.zsh`, from
`--development`, the development plugin's directory; no script is copied
between the two. The default, the directory beside `quality/`, resolves only in
a checkout of this repository. Installed, each plugin lands in its own
directory, so the caller passes `--development`: the caller is a `development`
skill, and the directory is its own plugin's. This is an exception to *Shared
helpers — kept canonical in `development`*, bounded to the scripts named here:
the script computes no path across an install, it is handed one.

**`--out` must not exist and must lie outside `--repo`.** The script creates
it and, on any exit but 0, leaves nothing of it behind.

| Exit | Meaning |
| --- | --- |
| 0 | built; stdout `build-bundle: built: <n> inputs in <out>` |
| 2 | usage: a flag missing, unknown or given twice, a `--repo` that is no directory, an `--out` that exists or lies inside `--repo` |
| 3 | runtime: `jq`, `git` or a `development` script missing, a `--base` that is no commit, an issue file that is not `{number, title, body}`, a story with no linked test case, a test-case file missing or for no linked test case, a dispute that is not `acceptance-dispute/v1`, a lookup that fails, a file it cannot read or write |
| 5 | an input resolves outside the allow-list; stderr `build-bundle: outside the allow-list: <input> (resolves to <where>)` |

## Acceptance author verdict (`acceptance-author/v1`)

`quality:acceptance-author` (`quality/agents/acceptance-author.md`, #3833)
writes a story's acceptance tests before anyone writes its code (epic #3830).
**Its tools are exactly Read, Write, Glob and Grep: it has no shell.** Its
brief is one line, the path of a requirements bundle, and the bundle is its
whole world. A re-dispatch after a refused verdict or a failed dry run adds
the tool's error lines after that path (#3834). It writes its tests under the bundle's `out/` directory and its
verdict to `out/verdict.json`, and it writes nowhere else.

**It never invents an interface and never guesses an expected result.** Every
command, flag, path, status code, field and visible label a test uses, and
every result it asserts, comes from the bundle. Where the bundle leaves either
open, the verdict is `unclear`.

### The verdict

```json
{
  "schema": "acceptance-author/v1",
  "verdict": "written",
  "tests": [
    { "path": "tests/acceptance/cli/test_tc_1_export_orders.py", "test_case": "TC-1",
      "criterion": "Exporting a day's orders writes one CSV row per order" }
  ],
  "helpers": [],
  "removed": [],
  "questions": [],
  "reason": ""
}
```

| Field | Value |
| --- | --- |
| `schema` | `"acceptance-author/v1"` |
| `verdict` | `written`, `unclear`, `corrected` or `stands` |
| `tests` | one `{path, test_case, criterion}` per test written: `path` the test's path from the repo root under `tests/acceptance/`, `test_case` the plan entry's `id`, `criterion` the acceptance criterion it checks, by id or quoted |
| `helpers` | paths of the helpers written beside the tests, under `tests/acceptance/` |
| `removed` | paths of existing acceptance tests the story makes obsolete |
| `questions` | what refinement has to answer, one question per gap |
| `reason` | why a disputed test stands |

Absent arrays read as `[]` and an absent `reason` as `""`. A path written
`tests/acceptance/<p>` lives in the bundle at `out/<p>`; it is sealed at
`tests/acceptance/<p>`. `out/verdict.json` is no test: the caller takes it
out of `out/` before it seals that directory.

| Verdict | What it carries |
| --- | --- |
| `written` | one test per planned test case, each in its plan entry's `dir`; `removed` lists the tests the story makes obsolete. `tests` or `removed` is non-empty |
| `unclear` | `questions`, at least one; no test, helper or removal |
| `corrected` | only with a dispute in the bundle: the disputed test rewritten in `tests`, or, on a `wrong` dispute whose requirement in the bundle changes or removes the behaviour it pins, listed in `removed` |
| `stands` | only with a dispute in the bundle: a non-empty `reason`; no test, helper or removal |

**`unclear` carries the questions that refinement has to answer.** The run
ends as a readiness failure ends: the questions are posted, the story gets
`needs-refinement`, and no test is guessed.

**A story that changes or removes behaviour removes the test that pins it.**
The old test goes in `removed`, and the story's own planned case gets its new
test in `tests`; `written` never rewrites a test for a case the story did not
plan. A new test or helper never takes the path of an existing acceptance
file, and no path is in both `tests` and `removed`: only `corrected` writes at
an existing path, the disputed test's own.

### The validator (`validate-author-verdict.zsh`)

```text
validate-author-verdict.zsh <bundle>
```

It reads `bundle.json`'s `plan`, `out/verdict.json`, the files under `out/`
and `acceptance/`, and whether `dispute.json` exists, and writes nothing. Exit
0 prints `acceptance-author: valid: <verdict>`. Exit 1 prints one stderr line
per finding, `acceptance-author: <rule>: <detail>`:

| Rule | The verdict is refused when |
| --- | --- |
| `schema` | `out/verdict.json` is missing, not one JSON object, not `acceptance-author/v1`, names another verdict, has a field of the wrong type, or is `unclear` or `stands` and writes or removes a test |
| `missing-field` | `written` or `corrected` has neither `tests` nor `removed`; `corrected` neither rewrites nor removes the disputed test, or removes it on a `defect` dispute; `unclear` has no question; `stands` has no `reason`; a test has no `path`, `test_case` or `criterion` |
| `unplanned-test` | a test's `test_case` is no `id` of the plan, a file under `out/` is named by no test or helper, a test's or helper's path is in the bundle's `acceptance/` (but for the disputed test on `corrected`), or a path is in both `tests` and `removed` |
| `uncovered-case` | on `written`, a planned test case has no test |
| `wrong-dir` | a test is not under its plan entry's `dir`, a helper is inside a plan entry's `dir` (the dry run takes every file there for a test), or a test, helper or removed path is not a clean path under `tests/acceptance/` (no empty, `.` or `..` segment, no control character, never `tests/acceptance/SEALED.json`) |
| `no-dispute` | `corrected` or `stands` with no `dispute.json` in the bundle |
| `file-missing` | a test or helper is not in `out/`, or a removed path is not in the bundle's `acceptance/` |

On `corrected`, the test whose path is the dispute's `test` is held to no plan
entry: it may be a test an earlier story sealed. When `schema` refuses the
verdict, no other rule is reported. Exit 2 is a usage error, and exit 3 a
runtime one: `jq` missing, a `bundle.json` that is missing or not
`requirements-bundle/v1`, or a `dispute.json` that is not
`acceptance-dispute/v1`. On every exit but 0 nothing is printed on stdout.

### The dry run (`dry-run-tests.zsh`)

```text
dry-run-tests.zsh --repo <dir> --from <bundle>/out --tooling <cli|curl|grpcurl|playwright>
```

The agent has no shell, so its tests first meet a runner here, before they are
sealed. **The script formats each new test and runs the surface's runner over
it in collect-only mode, from `--repo`.** No implementation exists yet, so
only what the runner checks without running a test is an error: a file that
does not parse, an import that fails, a file that declares no test. Every
regular file in the tooling's surface directory under `--from` (`cli/`,
`rest/`, `grpc/` or `web/`) is a test:

| File | Formatter, when the repo has it | Collect-only run |
| --- | --- | --- |
| `*.bats` | none | `bats --count`, and the file parsed as the bash bats makes of it |
| `*.py` | `ruff format` | `python3 -m pytest --collect-only` |
| `*.spec.ts`, `*.spec.js`, `*.test.ts`, `*.test.js` (`playwright` only) | `node_modules/.bin/prettier` | `node_modules/.bin/playwright test --list` |

| Exit | Meaning |
| --- | --- |
| 0 | every test collects, or the surface directory holds none; nothing on stdout |
| 1 | one JSON line per error on stdout, `{path, line, message}`: `path` as it will be sealed, `line` a number or `null` |
| 2 | usage: a flag missing, unknown or given twice, an unknown tooling, a `--repo` or `--from` that is no directory |
| 3 | no runner: a test of a kind the tooling has no runner for, or a runner the repo lacks; stderr names it. Checked before any file is formatted |

**A test is formatted and collected as the file it will be sealed as.** The
formatter reads it under its sealed path, so the repo's formatting
configuration applies. The runner collects it in a scratch copy of the
checkout's `tests/acceptance/` with `--from` laid over it, so a test finds the
existing helpers and the runner writes nothing into `--from`; Playwright is
given a config whose `testDir` is that copy, with the repo's `node_modules`
linked beside it. In an error line, `line` is the last line number the runner
gives for the test itself, and `message` is the runner's error line with the
scratch path read as the sealed one.

**The script reports an error and sends nothing back.** What the run does
with an error line is the run's to state, not this contract's. A test that
fails the dry run is not sealed, so it is no subject of a dispute
(`acceptance-dispute/v1`).

## Acceptance dispute (`acceptance-dispute/v1`)

A **dispute** is how anyone but quality says a sealed acceptance test is wrong
or broken (#3833, epic #3830). The session that builds the product may read
and run sealed tests and never edits them; when it believes one is wrong, it
writes a dispute, and the run hands it to `quality:acceptance-author` in a
rebuilt bundle. **A dispute carries requirement text, what the product does at
its outside interface and runner error lines: never code, and never a path of
the implementation.**

```json
{
  "schema": "acceptance-dispute/v1",
  "kind": "wrong",
  "test": "tests/acceptance/cli/test_tc_1_export_orders.py",
  "requirement": "Exporting a day's orders writes one CSV row per order",
  "observed": "orders-export --day 2026-03-02 writes a header row, then one row per order"
}
```

| Field | Value |
| --- | --- |
| `schema` | `"acceptance-dispute/v1"` |
| `kind` | `wrong`: the test contradicts a requirement; `defect`: the test itself is broken |
| `test` | the disputed test's path from the repo root, under `tests/acceptance/` |
| `requirement` | `wrong` only: the requirement text the test contradicts, quoted |
| `observed` | `wrong` only: what the product does at its outside interface |
| `errors` | `defect` only: the runner's error lines, each naming the test file |

No other field is allowed. The agent answers a `wrong` dispute `corrected`,
`stands` or `unclear`, and a `defect` dispute `corrected`, or `stands` when
the error lines show no defect it can repair in the test; what the product
does is never by itself a reason to change a test.

### The validator (`validate-dispute.zsh`)

```text
validate-dispute.zsh --repo <dir> --bundle <dir> <dispute.json>
```

`--repo` is the checkout whose manifest lists the sealed tests. `--bundle` is
the story's requirements bundle; its **requirement documents** are
`story.md`, `story-spec.json`, `definition.md` and every file under
`test-cases/`, `personas/`, `contracts/` and `styleguide/`, never its
acceptance tests or a dispute. Exit 0 prints
`acceptance-dispute: valid: <kind>: <test>`. Exit 1 prints one stderr line per
finding, `acceptance-dispute: <rule>: <detail>`:

| Rule | The dispute is refused when |
| --- | --- |
| `schema` | it is not one JSON object, not `acceptance-dispute/v1`, has another `kind`, no `test`, an unknown field, or a field of the other kind; a `wrong` dispute with no `requirement` or `observed`, a `defect` dispute with no `errors` |
| `not-sealed` | `test` is not an entry of the checkout's `tests/acceptance/SEALED.json`, or the checkout has none |
| `requirement-not-found` | the quoted `requirement` appears in none of the requirement documents |
| `foreign-error-line` | a `defect` error line does not name the test file, its path below `tests/acceptance/` |
| `source-path` | any field names a tracked path outside `tests/acceptance/` |

When `schema` refuses the dispute, no other rule is reported.
`requirement-not-found` compares with every run of whitespace read as one
space, and reads a JSON document's strings, unescaped. **A field names a
tracked path** when a word of it written with path characters is a file `git
ls-files` lists, or a directory holding one, written with a slash; a bare
word like `docs` in a sentence names nothing. Exit 2 is a usage error, and
exit 3 a runtime one: `jq` or `git` missing, a dispute that cannot be read, a
`--repo` that is no git work tree, a manifest that is not
`acceptance-seal/v1`, or a `--bundle` that is not `requirements-bundle/v1`. On
every exit but 0 nothing is printed on stdout.

## Agent model selection

Every agent in a language plugin declares its model in frontmatter:

```yaml
---
name: python-ruff-fixer
description: Apply ruff --fix and report what was changed.
model: haiku
tools: Read, Edit, Bash
---
```

Pick by task character, not by importance:

| Model | When | Examples |
| --- | --- | --- |
| **haiku** | Mechanical, deterministic transforms; no judgment | Apply `ruff check --fix`; bump pinned versions; remove unused imports |
| **sonnet** | Light comprehension of intent; bounded output, no code edits | Summarize a diff into a commit message |
| **opus** | Context-aware work; reads surrounding code to decide what fix is appropriate | Triage a Snyk finding (suppress vs fix); choose between refactor patterns; pick a `# nosemgrep` annotation; CI-failure triage |
| **fable** | High-stakes judgment; security-critical or architectural; cross-codebase migration | Decide if a vulnerability is exploitable; review whether a `# noqa` is justified; migrate a major dep version; apply a Python interpreter upgrade and structured-escalate when deps aren't ready |

The right model is whichever produces a correct result on the first
try most often. A wrong haiku output costs more than the haiku tokens
saved — agents that frequently come back with "I need more context"
should move up the ladder.

### Reasoning effort (#3309)

An agent may also declare `effort:` in its frontmatter, beside `model:`. It is
optional — an agent without it runs at the default effort — but when present it
must be one of `low`, `medium`, `high`, `xhigh` or `max`. The `skill_validation`
gather (`gather-claude-plugin-findings.zsh`) reports any other value as an
`invalid_effort` finding, shaped like `invalid_model` (id
`skill:<file>:effort`, `field: "effort"`), so a mistyped level is caught rather
than silently ignored. The gather reads the value bare, as it reads `name:` and
`model:` (#3347): one pair of matching quotes and a trailing comment (a `#`
after whitespace, outside the quotes) are stripped first. An `effort:` line whose value is empty after stripping one pair
of quotes and a trailing comment is reported as `missing_field`
(`field: "effort"`), never as `invalid_effort`. Teaching
`claude-plugin-skill-validator` that finding is the follow-up
[#3348](https://github.com/timo-jakob/timos-claude-code-plugins/issues/3348).

Effort is the cheaper of the two knobs: a lower effort keeps the same model and
the same prompt cache and only trims deliberation. Choose it with the model:

- **Judgement agents** — any agent whose output is a decision no deterministic
  check verifies: reviewers, approvers, migrations, triage (a Snyk finding, a CI
  failure, whether a vulnerability is exploitable) and the like — keep the model
  the table above gives them and run at `high`. They are not raised to `xhigh`
  or `max` by default. This bullet takes precedence over the next: an agent that
  makes any decision no deterministic check verifies is a judgement agent, even
  if some of its branches escalate.
- **Mechanical or decision-tree agents** — any agent that makes no unverified
  decision of its own: every branch either applies a deterministic rule or
  hands the case to a human unchanged — take the cheapest model that does the
  job first, and then `low` effort. Extra deliberation buys
  them nothing but tool calls and preamble. This bullet never moves an agent's
  model below the row the table above gives its task.
- **Lowering a reviewer below `high`** is a decision made on a measurement of
  what it does to review quality (#2945), never on a guess.

### Runtime override: `switch_fable_to_opus` (#1017)

Frontmatter is the *declared* model, but it is no longer the sole determinant of
what a dispatch actually runs on. Two things can override it:

1. the Agent tool's per-call `model` parameter, which takes precedence over
   frontmatter; and
2. the environment variable **`switch_fable_to_opus`**, which — when truthy —
   redirects a dispatch whose *effective* model would be `fable` to `opus`. The
   frontmatter lookup behind that is confined to this marketplace's installed
   plugins, so an unrelated marketplace's fable agent is left alone; an explicit
   per-call `model: "fable"` needs no lookup and is redirected whoever owns the
   agent.

Fable is metered as its own weekly bucket, so when it drains, all 32
fable-declaring agents fail at once; the variable is the runtime remedy that
needs no file edits (rewriting `model:` frontmatter in a checkout would not help
— a session dispatches from the installed cache, not from the working tree).
Truthiness is `1` / `true` / `yes` in any case; **unset, `""`,
`0`, `false` and any unrecognised value are off**, so both an emptied variable
and a typo fail safe.

It is implemented as a `PreToolUse` hook on the `Agent` tool —
`development/hooks/switch-fable-to-opus.zsh`, registered in
`development/hooks/hooks.json` — and every error path exits 0 emitting nothing,
so a broken hook degrades to "no switching", never to "wrong model everywhere".
User-facing docs: [how-to: switch fable agents to
opus](https://github.com/timo-jakob/timos-claude-code-plugins/blob/main/docs/how-to/switch-fable-agents-to-opus.md).

## Runtime setting: `corner_case_risk_threshold` (#1920)

The second maintainer-set runtime switch beside `switch_fable_to_opus`, and like
it read from the environment so it needs no file edit. It sets a **floor on the
risk of a blocking finding**: every `WARNING` used to block however unlikely or
harmless its scenario, and a loop that must fix each one can grow a story far
past its scope (epic #1795: 3 children became 21). #1920 first applied the floor
to the review-residue follow-ups a `CONVERGED_WITH_RESIDUE` ending filed; #2580
retired that ending and #2600 removed the filing script, so the floor now acts
only inside the loop.

- **Value:** a decimal in [0, 1] with at most three decimals (`0.05`, `.05`,
  `1`). Unset, `""` and any spelling of zero (`0`, `0.0`) are **off** — today's
  behaviour, byte-for-byte: no assessment is made. A value the rule does not
  admit (`30`, `1.5`, `-0.1`, `0.0005`, `abc`) is **ignored** — it behaves as off
  — and is announced once, on stderr and in the PR Summary, so a percent-style
  value fails safe to "every blocker blocks" and the maintainer still hears
  about it.
- **The assessment is the conductor's; the arithmetic is the scripts'.** The
  conductor records, per blocking finding, a probability `p` (two decimals;
  defined per finding kind — test-strength for the `tests` dimension, defect
  otherwise) and an impact from four anchors (`1.0` trusted false result / data
  loss / security, `0.7` hang, runaway resources or wrong shipped behaviour,
  `0.4` degraded output or a manual retry, `0.1` cosmetic), each with a
  rationale, keyed by the loop-wide `{file, line, dimension, title}` identity.
  `risk = p × impact` is computed in integer thousandths. A malformed assessment
  is exit 2 naming the entry, never demote-all or keep-all.
- **Scope (#1921): every blocking finding, every round.** With the
  threshold on, the conductor assesses each round's `CRITICAL` and `WARNING`
  findings after the decided pass, writes `<work-dir>/risk-<R>.json` in the same
  shape, and passes it with `resolve-story-loop.zsh --risk` (step mode only;
  refused beside `--review-cmd` and `--no-review`), which forwards it to
  `consolidate-findings.zsh --risk` for that round.
  - **The stamp.** Every assessed changelist item carries `risk_assessment:
    {p, p_why, impact, impact_why, risk, risk_thousandths, threshold,
    threshold_thousandths}` beside `decided`.
  - **Demotion.** A `WARNING` item below the threshold is demoted: `severity:
    "SUGGESTION"`, priority `Low`, `blocking: false`, `demoted: true`. It moves
    to `suggestions` and never blocks convergence.
  - **Placement.** The demotion runs straight after dedup, before the
    Low filter, which never discards a demoted item, and before conflict
    and non-convergence classification. `summary.risk_demoted` appears only when
    the demotion ran.
  - **Never demoted:** a `CRITICAL` item and a tool-red item.
    A dedup group is demoted only when every `WARNING` member was assessed and
    the highest member risk is below the threshold.
  - **Severity and impact are independent.** Severity decides only
    eligibility.
  - **Off or ignored:** `--risk` is accepted and never read, no key above
    appears, and the changelist is byte-identical.
  - **One parser.** `consolidate-findings.zsh` and `resolve-story-loop.zsh`
    source one parser and one assessment validator,
    `scripts/risk-threshold-lib.zsh`, so no value is read two ways.
  - **Visibility.** A demotion is shown in the progress block and in the
    dossier: a paragraph and table above the *Suggested follow-ups*, and an
    optional `risk_demoted` array in the hidden block, present only when
    non-empty. The hidden `waived_low` still lists demoted items, because the
    Approver folds it into its risk register; the rendered *Suggested
    follow-ups* never list one, even with a `follow-up:` line.
- **Extension bar (#2577): a raised bar in rounds a grant bought.** An
  **extension round** is one a recorded grant paid for: the work-dir's grant
  ledger `grants.jsonl`, which `record-grant.zsh` appends to for human and
  automatic grants alike (#2576), is non-empty and the round is past the
  `original_max_rounds` its first line records. It is decided from the ledger,
  never from the resume's `--max-rounds`, because the documented resume after a
  grant passes the raised ceiling as that flag. With no readable ledger the
  fallback is past `--max-rounds` with `max_rounds_source: "work-dir"`. The #1434
  closing sweep of a run with no grant is not one; the closing sweep of an
  extended run is. `resolve-story-loop.zsh` decides it and passes
  `consolidate-findings.zsh --extension`.
  - **Value:** `extension_risk_threshold`, parsed by the same library rule.
    Unset or `""` is the **default, `0.10`**; any spelling of zero turns the
    extension bar **off**, and extension rounds then consolidate exactly like
    normal ones; a value the rule does not admit is **ignored**, behaves as the
    default and is announced on stderr and once in the PR Summary.
  - **Effective bar:** `max(corner_case_risk_threshold when on,
    extension_risk_threshold)`, so an extension round never blocks on less than
    a normal round. With the base off the bar still applies: the conductor runs
    the risk pass in extension rounds, and the loop then validates `--risk` up
    front. Normal rounds with the base off are byte-identical.
  - **Same demotion, marked.** The exemptions are the demotion's own (`CRITICAL`,
    tool-red). Every stamp records the effective `threshold` and
    `threshold_thousandths` plus `bar: "extension"`; the progress block's count
    line then reads `demoted by the extension bar (effective threshold = V)`, and
    the dossier marks each such row and adds `bar` and `threshold` to its
    `risk_demoted` entry.
  - **Why 0.10.** 576 per-finding assessments in 174 `risk-<R>.json` files
    written by the #1921 risk pass: 58% are below `0.04`, 81% below `0.10` and
    91% below `0.15`. At a `0.04` base 243 of them block; at `0.10`, 109 still
    do. The sample includes `CRITICAL`s (never demoted) and re-raised findings
    once per round; the telemetry JSONL records no per-finding risk.
  - **Untouched:** a human grant's free-text `severity_bar` still steers the
    fix subagent on what the risk bar left blocking.

The procedures are `development/skills/resolve-issue/reference/review-loop/risk-pass.md`,
§ *The risk pass* (#1921), and the threshold states and definitions it reads in
`reference/residue/risk-threshold.md`, § *Risk threshold — assess before filing
(#1920)*. User-facing docs: [how-to: set a corner-case risk
threshold](docs/how-to/set-a-corner-case-risk-threshold.md).

## Runtime setting: `epic_strictly_sequential`

The third maintainer-set runtime switch, read from the environment like the two
above. It trades an epic run's throughput for a run that can be left
unattended: no re-work from parallel children, and nothing running outside the
session.

- **Value:** `1` / `true` / `yes` / `on` in any case are on; unset, `""` and
  any other value are **off** — today's behaviour. The rule is stated once, in
  `development/skills/resolve-issue/scripts/strictly-sequential.zsh`, which the
  conductor runs once at the start of the Epic flow and announces, so a typo
  shows up as the wrong mode.
- **On:** E3 resolves every child sequentially in the session, the
  provably-disjoint set included (no parallel worktree sub-agents), each child
  after the first branched only once `origin/main` holds the previous child's
  merge commit (`branch-off-fresh-main.zsh --after`, exit 4 until it does); every
  review-loop round boundary is the serial boundary with `<full gate>` as a
  foreground call (no detached gate; a call that outlives its timeout is waited
  on as the harness's own tracked task, never re-launched); and every PR-checks
  wait is a foreground `await-pr-checks.zsh` call.
- **Unchanged:** E1b's all-children readiness gate, the review panel and other
  sub-agents, the human-only-repo stop per child, and the ban on headless
  `claude`.

The procedure is `development/skills/resolve-issue/reference/sequential.md`,
which the Epic flow reads before E1. User-facing docs:
[how-to: run epics strictly
sequentially](docs/how-to/run-epics-strictly-sequentially.md).

## Runtime setting: `refine_auto_accept_threshold`

The fourth runtime switch, and the first one for `/development:refine-issue`.
It lets the conductor answer an `issue-refiner` question with the refiner's
own recommended answer, instead of asking the human, when the answer is
confident enough.

- **Value:** a decimal in [0, 1] with at most three decimals, the same shape as
  `corner_case_risk_threshold`. The skill's `--auto-accept <t>` flag wins,
  then the variable, then **`1`**. At 1 only an answer scored 1 on every
  criterion is taken. A malformed flag is exit 2 and stops the run. A malformed
  variable is ignored: it falls back to 1 and the run says so. A global setting
  never blocks a run, and falling back to 1 means asking. The rule is stated
  once, in `development/skills/refine-issue/scripts/auto-accept-threshold.zsh`.
- **The refiner scores and a script decides.** Each `questions[]` entry of the
  refiner's turn is an object: `question`, `recommended_answer` (nullable),
  `criteria` (nullable), and `rationale`. `criteria` holds five scores in
  [0, 1] with at most two decimals: `repo_consistency`, `best_practice`,
  `evidence`, `uniqueness` and `reversibility`. Every round,
  `split-refiner-questions.zsh` computes the confidence as the **minimum** of
  the five scores, in integer thousandths. It never takes an overall figure
  from the refiner. The script marks an answer `auto` when its confidence is
  at or above the threshold. A plain-string, unrecommended, unscored or
  malformed entry is always `ask`. Each entry also carries a `kind`, the
  taxonomy of *Decision rights — question taxonomy and the Decisions-taken
  record* (#2899): an `implementation` question is `auto` at any threshold,
  with a confidence reported but never compared and computed without
  `uniqueness`, and is recorded under **Decisions taken** rather than asked
  (#2900). A missing or unknown `kind` is `gap`. An entry whose own `kind` is
  `gap` also carries `proposed_doc_change` (`target`, a repo-relative path;
  `section`; `wording`), the document change that would close the gap; one
  missing or malformed is the refiner breaking its contract, exit 2 (#2901).
  An entry marked `unrequested_scope` — its answer adds or changes
  user-visible behaviour and answers none of the gate's objections — is `ask`
  at any threshold and of any kind, reason `unrequested-scope` (#3079).
- **Scope:** questions, and the approval of an all-auto refinement (#2938).
  Auto-accept approves the rewrite only when it answered everything. A
  refinement is **all-auto** when, across the whole run, every round's
  `split-refiner-questions.zsh` ask set (intent and gap questions only) was
  empty, every size check passed or was skipped, and no round's
  `issue-refiner` turn carried a non-null `proposed_split`.
  `development/skills/refine-issue/scripts/all-auto-check.zsh` decides it, and
  reports the first failing reason in the order `no-rounds`, `ask-question`,
  `size-check-stop`, `size-check-unjudged`, `proposed-split`, else `all-auto`.
  It fails closed on a forgotten file: a call with `--split` files whose
  `--turn` count differs, or with no `--size-check`, is exit 2, which the
  conductor counts as not all-auto. Step 1's sizing is kept as a verdict file
  too. The loop is bounded: once the re-gate has rejected two all-auto
  write-backs, every later draft of the run goes to the human for approval.
  An all-auto refinement runs Step 2.5 and Step 3 with no approval prompt, with
  `provenance.generated_by` "issue-refiner via /development:refine-issue (all
  answers auto-accepted)"; in an epic walk it is written back before the batch
  and never enters it (#2904). Any other refinement still presents the exact
  rewrite for the human's approval before the Step 3 write-back. The write-back
  is human-authored either way. The Step 0, Step 1 and Step 5 prompts are
  unchanged. Every auto-accepted answer is listed in Step 6's before/after
  comment, and at approval when there is one; an all-auto refinement's
  comment lists every auto-taken answer with its confidence and weakest
  criterion, and the threshold with its source. The refiner treats an
  auto-accepted human turn as an answer, never as a waiver.
- **Telemetry:** unchanged. The `refine-issue` payload carries no auto-accept
  count.

User-facing docs: [how-to: let refine-issue answer the questions it is sure
about](docs/how-to/let-refine-issue-answer-confident-questions.md).

## Runtime setting: `claude_app_identity` (#4029)

It says where the Claude Maintenance App's identity comes from, for a machine
that must not hold the App's private key: a proxy outside a sandbox can hold the
key and add the App's token to the GitHub API calls, while git pushes keep the
person's own credentials.

- **Value:** `environment`, in any case, is on. Unset and `""` mint the token as
  before; any other value does too and is named once on stderr. The rule is
  stated once, in `development/scripts/git/app-identity.zsh`, which every caller
  asks instead of reading the variable.
- **On:** `/development:open-pr` runs neither the mint script nor the Apps
  registry probe, pushes to `origin` under its usual lease, and runs plain
  `gh pr create` and `gh pr merge --auto` with no `GH_TOKEN` set. In between,
  `app-identity.zsh author` reads the PR's author. Anything but an App, an
  unreadable author included, leaves auto-merge unarmed and is reported.
- **Scope:** the path from an issue to an open PR: open-pr, resolve-issue's
  checkpoint push (`checkpoint.zsh`) and its escalation and clean-stop pushes.
  Nightly maintenance, `sync-prs` and the Approver still mint their own tokens.
- **The person is the last pusher.** A rule that requires approval from someone
  other than the last pusher therefore blocks the person's own approval.

User-facing docs: [how-to: let the environment supply the App's
identity](docs/how-to/let-the-environment-supply-the-app-identity.md).

## Worktree pattern for parallel work

The Agent tool natively supports `isolation: "worktree"`. The runtime
creates a temp git worktree on a new branch, the agent works in it,
and the runtime returns either:

- "no changes" → worktree cleaned up
- "changes made" → branch + worktree path returned in the agent's
  result

### Sequential per-group execution (the maintenance pipeline)

The maintenance pipeline runs work agents **sequentially**, one per
planner group, with a full PR cycle between groups. The orchestrator
spawns the agent listed on each plan entry off the latest base:

```text
# group 1
Agent(subagent_type="python-sonar-triage",
      isolation="worktree",
      prompt=<group 1 findings + repo_path + base_branch + …>)
# … wait, push, PR, CI, merge, sync …

# group 2 (now off the post-group-1 main)
Agent(subagent_type="python-ruff-fixer",
      isolation="worktree",
      prompt=<group 2 findings + …>)
# … wait, push, PR, CI, merge, sync …
```

Why sequential, not parallel: each group's PR may touch files that
another group also intends to touch, and running them in parallel would
either require risky rebasing or surface false conflicts. Sequencing
makes every group's worktree open against the previous group's merged
state, so the agent always sees the latest code. The cost is wall-clock
time; the gain is reliability + a clean per-group PR for the human to
review later.

The coverage improver (Stage 0) runs the same way — its PR closes
before any work agent's worktree is created.

### The concern order of a full run (#3211)

The groups run in one fixed order between **concerns**, on every run,
attended or not: `security` < `dependencies` < `bugs` < `codequality` <
`topic`. Once Phase 6 holds every dispatcher's plan, the orchestrator
concatenates the plans, tags each group with its `target`, and pipes the
array through `development/skills/maintenance/scripts/order-groups.zsh`,
which sorts it stably by concern rank and adds each group's `concern`.
Inside a concern the order the groups came in is kept, so each planner's
ranking still decides there, and #432's worktree-first rule still sinks a
concern's vendor-PR stages behind its worktree stages. Stage 0 is never
passed in: the coverage pre-flight stays ahead of everything.

`development/skills/maintenance/scripts/concern-of.zsh <tool>` is the one
place the tool → concern mapping lives. It prints the concern of every tool
Phase 0's `--tool` flag accepts, of the language tools only a planner groups
by (`format_lint`, `grpc`, `api_contract`, `openapi`, `versioning`, all
`codequality`), and `topic` for every topic plugin's tool; an unknown tool
exits 2. `concern-of.zsh --tools <concern>` prints the concern's language
tools, its `--tool` ones first, the set `--concern=<concern>` expands to. No tool maps to `bugs`:
that concern works the repo's bug issues, not a scanner's findings, and runs
at its position in the order (*Bug spec contract (`bug-spec/v1`)*, #3212).
`tests/maintenance-concern-order.bats` sweeps the mapping against
Phase 0's `--tool` list, every language dispatcher's supported tools and
every topic dispatcher's routing table.

*Rationale:* an open vulnerability is the costliest thing to leave open,
so a run cut short by time must have spent itself there first. A
dependency update is often that vulnerability's fix, and an update PR goes
stale fastest. A bug is a known defect with a person waiting
for it. Code quality has no deadline, and neither do the topic plugins'
checks, which run last even on a repo whose primary type is a topic, where
they are most of the work and little runs ahead of them. Working
`dependencies` second puts its standing PRs ahead of later concerns'
worktree merges, which can re-stale them under `strict` branch protection;
that churn is accepted so that a security-relevant update never waits
behind code-quality work.

### The run budget and `--scheduled` (#3214)

Every run puts its concern-ordered queue through
`development/skills/maintenance/scripts/apply-run-budget.zsh` before the
`--batch=N` cap. Each group carries `opens_pr`: `true` unless its
`isolation` is `false` (a vendor-PR stage) or it is `advisory`. The script
returns `{run, deferred}`, each deferred group tagged with `deferred_by`:

- **`cap`** — its concern already has its cap's worth of groups in `run`.
  The caps are security 5, dependencies 5, bugs 5, codequality 10, topic 10.
  Without `--scheduled` only the bugs cap applies.
- **`queue`** — under `--scheduled`, a group that opens a PR while the open
  queue is at or above its cap of 5. The queue is
  `development/skills/maintenance/scripts/count-open-queue.zsh`'s count: open
  PRs the Maintenance App authored with no approving review. Vendor PRs
  never count, and a group that only triages or merges vendor PRs is never
  deferred by `queue`, though it is not planned at all for a language a full
  queue keeps from its Phase 6 dispatch: one dispatched as `"primary"`, whose
  coverage pre-flight may start the improver while the payload does not record
  whether it will (#3375), so its Stage 0 could not open its PR and its
  planner would not run (`development/skills/maintenance/SKILL.md`, *Phase 6*
  and *Stage 0*). A topic, and a language dispatched as `"auxiliary"`, which
  skips the coverage pre-flight, are dispatched at the queue cap.
- **`cutoff`** — under `--scheduled`, every group once the clock is at or
  past `MAINTENANCE_CUTOFF_EPOCH`, the window's cutoff the scheduler exports.

Under `--scheduled` the same script checks each group again before it
starts, so a group in progress always finishes and nothing new starts after
the cutoff. A repo overrides the figures in the optional `budget:` block of
`.maintenance.yml` (`caps.<concern>`, `queue_cap`); with no block every
default holds. A run reads no other key for them: the `caps` and
`open_queue_cap` of `schedule:` (#3216) are declared, not applied, and so are
its `concerns`.
`--scheduled` also makes the run never ask: each prompt of the
skill has a scheduled path in `development/skills/maintenance/reference/scheduled.md`
§ 1, and `tests/maintenance-scheduled-prose.bats` sweeps the skill for a
prompt without one. The maintenance telemetry record deliberately does not
record `--scheduled` yet: `run_modifiers` has no key for it, and every
deferral of a scheduled run folds under Table A's `deferred` row as a
`--batch=N` deferral does, until #3303 extends that closed contract.

*Rationale:* a run nobody watches must stop on its own. The caps keep one
concern from spending the night, the open-queue cap keeps a nightly run from
flooding a maintainer who has not approved for a week — vendor PRs stay out
of it, so parked major bumps never stop maintenance for good — and the
cutoff keeps the run inside its window. A run typed by hand keeps every
group it had before except bugs, since each bug fix is a whole
`resolve-issue` run.

### Maintenance run record (`maintenance-run/v1`) (#3215)

Every `--scheduled` run but a `--dry-run` leaves one record per repo per wave, at
`$MAINTENANCE_RUN_DIR/<owner>__<name>.json`, written by
`development/skills/maintenance/scripts/write-run-record.zsh` to a temporary
file in that directory and renamed over the target, so no reader sees a
partial record. The Maintenance log comment and the nightly report are
rendered from it, never from the run's prose.

```json
{ "schema": "maintenance-run/v1", "repo": "acme/widgets",
  "started_at": "2026-11-28T02:00:00Z", "ended_at": "2026-11-28T03:25:10Z",
  "outcome": "completed", "reason": null,
  "concerns": { "security": { "merged": [ { "number": 12, "title": "…", "url": "https://…", "note": null } ],
                              "opened": [], "waiting": [], "parked": [], "deferred": [] },
                "dependencies": { … }, "bugs": { … }, "codequality": { … }, "topic": { … } },
  "bugs": { "analysed": [], "awaiting_confirmation": [], "fixed": [], "not_a_bug": [],
            "not_eligible": [], "not_reproducing": [] },
  "log_comment_url": null }
```

- **`outcome`** — `completed`, `cut-off` (something was deferred by the
  cutoff), `could-not-start` (stopped in Phase 0 or 1, or at Phase 2's
  gate), `outside-window` (written by the wave for a repo it did not start
  before the cutoff) or
  `skipped-running` (an earlier run may still be going). `reason` is one line,
  or `null`.
- **The shape is fixed.** `concerns` always holds all five concerns in concern
  order, each with all five lists, and `bugs` all six lists; a list with
  nothing in it is `[]`, never absent. Every item is `{number, title, url,
  note}` and nothing else; `write-run-record.zsh` validates each key's form,
  which `development/skills/maintenance/reference/report.md`, *An item's
  shape*, states. Timestamps are UTC seconds,
  `YYYY-MM-DDTHH:MM:SSZ`. `bugs.fixed` holds a bug only when its fix PR merged
  this run, never a fix merely attempted;
  `development/skills/maintenance/reference/report.md` defines every list.
- **`log_comment_url`** is `null` until
  `development/skills/maintenance/scripts/post-maintenance-log.zsh` posts the
  record to the repo's open issue titled `Maintenance log` (label
  `maintenance-log`), which it opens once on first use and never closes. With
  GitHub unreachable it stays `null` and the record is otherwise complete.

*Rationale:* a night nobody watched must still be legible in the morning,
including the nights that did nothing. A fixed shape lets the report and the
comment render every repo the same way without guessing at missing keys, and
the atomic rename means a wave killed mid-write never leaves a half record for
the report to choke on. One standing issue, not one per run, keeps the history
in one place without filling the repo's issue list.

### Scheduled maintenance declaration (`schedule:`) (#3216)

A repo says it wants scheduled maintenance with the optional `schedule:` key of
`.maintenance.yml`. `development/skills/maintenance/scripts/read-schedule.zsh
[--repo-dir <dir>]` reads it (yq v4, shaped with jq) and prints one object with
every default filled in:

```json
{ "enabled": true, "days": ["mon", "tue", "wed", "thu", "fri", "sat", "sun"],
  "concerns": ["security", "dependencies", "bugs", "codequality", "topic"],
  "caps": { "security": 5, "dependencies": 5, "bugs": 5, "codequality": 10, "topic": 10 },
  "open_queue_cap": 5 }
```

- **Two forms.** `schedule: true` turns it on with the defaults above. The long
  form, `schedule: { days, concerns, caps, open_queue_cap }`, overrides each key
  it names and keeps the default of every other; `caps` merges per concern.
  `days` comes back in week order and `concerns` in the run's concern order,
  without repeats.
- **Off.** No `.maintenance.yml`, no `schedule:` key, an empty `schedule:` and
  `schedule: false` each print `enabled: false` with the defaults, exit 0.
- **Refused, exit 1**, with the first problem on stderr as
  `schedule: <key>: <problem>`: an unknown day (`mon` … `sun`) or concern, an
  empty `days` or `concerns` list, a cap or `open_queue_cap` that is not a
  non-negative integer (0 is allowed), a cap for an unknown concern, any other
  unknown key, and a `schedule:` value that is neither `true`, `false` nor a
  mapping. A time-like key (`time`, `start`, `cutoff`, `window`) is refused
  with a line saying working windows are set per Mac. A file that is not a YAML
  mapping, or a missing yq or jq, also exits 1; exit 2 is a usage error.

The declaration says only that the repo wants scheduled maintenance; it makes
no machine run it until `/development:schedule-maintenance enable` registers a
checkout on a Mac (*Honouring a schedule on a Mac*, below), and every reader
goes through `read-schedule.zsh`. A run does
not apply `schedule.concerns`, `schedule.caps` or `schedule.open_queue_cap`:
every scheduled run covers every concern, and the figures a run
applies are the ones in the `budget:` block (`caps.<concern>`, `queue_cap`),
which *The run budget and `--scheduled`* above states (#3214).

*Rationale:* the repo is the one place every maintainer and every Mac can see,
so the wish to be maintained on a schedule belongs there. The clock does not:
one Mac works through all its repos in one wave, so a time per repo would have
no meaning, and keeping times out of the file altogether leaves no second place
to disagree with the Mac's own setting. Refusing a time key loudly, rather than
ignoring it, keeps a maintainer from believing a window was set.

### Honouring a schedule on a Mac (`/development:schedule-maintenance`) (#3217)

`/development:schedule-maintenance enable|disable|status` makes one Mac run
the repos that declare `schedule:`. Four scripts under
`development/skills/schedule-maintenance/scripts/` do the work, and each
header is that script's contract — interface, outcomes and exit codes:
`parse-windows.zsh` (the working window per day, per Mac: 02:00 to 07:00 by
default, overridden by `CLAUDE_MAINTENANCE_WINDOWS` from Claude Code's
`settings.json` `env`), `registry.zsh` (the checkouts this Mac maintains, in
`~/.claude/maintenance-schedule/registry.json`), `launchd-agent.zsh` (the one
launchd agent per Mac, `com.claude-plugins.development.maintenance`) and
`run-wave.zsh` (the night's wave, which runs due repos one after another, each
as a headless Claude Code session running `/development:maintenance
--scheduled`, and writes a `maintenance-run/v1` record for every repo it does
not start).

A repo runs on a day only when its declaration lists the day and the Mac has a
window on it. The declaration is read each night from the checkout before the
wave updates it, so a changed `schedule:` needs no `enable` and counts from the
night after it reaches the checkout; a changed window does, since launchd sees
no Claude Code `env` and the agent carries the windows it was installed with.
A plugin update does too: the agent starts the `run-wave.zsh` of the plugin
version that installed it, and `status` says so when that is not the current
version's. The wave runs every concern on each due repo; `schedule.concerns` is
not applied.

*Rationale:* launchd is the macOS scheduler that survives a reboot, runs a
missed start once on wake and runs inside the logged-in session, where the
Keychain the token mint reads is unlocked. Starting the session is the one
place a script launches Claude Code: it is a human's `enable`, not a Claude
session, that arms it. Picking the window on the wall clock and refusing a
second wave for the same window is what makes a daylight-saving night, whose
start time is missing or happens twice, run exactly once. Repos run one at a
time because the gate is slower and flakier under load.

### The nightly report (#3218)

Every wave that chose a window ends by running
`development/skills/schedule-maintenance/scripts/build-nightly-report.zsh`
over that window's records, a night where nothing could start included; the
script's header is its contract. It writes one HTML file per night,
`<window date>.html`, and a byte-identical `latest.html` to
`CLAUDE_MAINTENANCE_REPORT_DIR` (default `~/Documents/Maintenance Reports`),
which `launchd-agent.zsh install` carries into the agent as it does the
windows.

- **Built from records only.** A summary across all repos comes first —
  merged, waiting for a human, bugs awaiting confirmation, parked, deferred,
  could not start — summed from the `maintenance-run/v1` lists, then one
  section per repo in registry order, with its outcome, reason and links. A repo
  the wave did not start still has a record, so it has a section.
- **Self-contained.** The stylesheet is inlined; the file has no `<script>`,
  no `<link>`, no `src` attribute, and a Content-Security-Policy that loads
  nothing.
- **Escaped.** Every title, note, reason, repo name and URL goes through jq's
  `@html`, and a URL becomes a link only when it is `http` or `https`.
- **Never fatal.** No record means no file (exit 1); the wave logs the report's
  path or why there is none, and its own exit code is unchanged.

*Rationale:* issue and PR titles are written by anyone who can file an issue,
so the report treats them as untrusted text: escaped and never executable, in a
file that fetches nothing when it is opened in a browser or a mail client. A
file per night keeps the history; `latest.html` is the one bookmark.

### Mailing the nightly report (#3220)

Optional. Once the report is built, `run-wave.zsh` hands its path to
`development/skills/schedule-maintenance/scripts/send-nightly-report.zsh`,
whose header is its contract. With `CLAUDE_MAINTENANCE_REPORT_MAIL_TO` unset it
sends nothing, prints nothing and exits 0: mail is off, and nothing warns. Set,
it sends the report as the HTML body of one MIME message to that one address,
over SMTP with `curl` to `CLAUDE_MAINTENANCE_REPORT_SMTP_URL` (`smtps://`, or
`smtp://` with STARTTLS; TLS is always required), under the subject
`Maintenance report <date> — <n> waiting for you`, both read from the report.
`CLAUDE_MAINTENANCE_REPORT_SMTP_USER` (default the recipient) is the account and
`CLAUDE_MAINTENANCE_REPORT_MAIL_FROM` (default the account) the sender.
`launchd-agent.zsh install` carries all four into the agent, as it does the
report folder.

- **The password lives in the Keychain.** It is the login Keychain's generic
  password with service `claude-maintenance-report-smtp` and the account as its
  account name. It reaches `curl` only on stdin, as a `-K` config, so it is never
  in an argv, the script's output or the wave log.
- **Never fatal.** A failed send exits 1 with its reason on stderr, which the
  wave logs as `no mail: <reason>`. The wave's exit code, every repo's record
  and the stored report are unchanged.
- **Nothing in a repository.** The settings are per Mac, in Claude Code's
  `settings.json` `env`; no address or account name is written to a tracked
  file.

*Rationale:* the sending mechanism was checked from a launchd-started session
before it was built: there, `security find-generic-password` reads the login
Keychain and `curl` sends with the password it was handed on stdin. curl and
`security` ship with macOS, so mail needs no tool the scheduled run would have to
install.

### From worktrees to PRs

The Agent runtime returns the worktree branch name when the agent made
changes. The orchestrator then drives the per-PR cycle: push, `gh pr
create`, `gh pr checks --watch`, `python-ci-fixer` on failure (up to 3
iterations), `gh pr merge --squash --delete-branch`, sync local main.
There is no local merging anymore — every change reaches `main` only
via a merged PR with passing CI.

### Parallel execution (other use cases)

The original parallel pattern — multiple `Agent(...)` calls in a single
assistant turn — is still valid for *non-maintenance* contexts where
agents are read-only or operate on disjoint files. The maintenance
pipeline specifically chose serialization because PRs are the unit of
record.

### When NOT to use worktrees

Read-only / advisory agents (review, audit, classify) shouldn't run
in worktrees — they make no changes, so isolation buys nothing. Save
the worktree creation time.

## Decision rights — question taxonomy and the Decisions-taken record (#2899)

Every component of the family that can put a question to a human — the
readiness gate, the issue refiner, the resolve-issue and refine-issue
conductors — sorts each candidate question into one of three kinds before it
asks. The kind decides whether the question reaches a human at all. This
section is that contract, stated once; it serves pillar 2,
[Never asks "how"](docs/explanation/philosophy.md#pillar-2), and the agents and
skills that apply it link here rather than restate it (epic #2898).

### The three question kinds

| Kind | Covers | Who answers |
|---|---|---|
| `intent` | What to build, scope, priority, non-functional targets, personas, risk acceptance (security, cost, data loss), and anything irreversible or outward-facing. | **Asked.** The human answers; in refine-issue only, subject to its auto-accept rules (*Runtime setting: `refine_auto_accept_threshold`*; #2900). |
| `gap` | Either of two cases. **Silence:** something the work needs on which the architecture positions, the functional or non-functional requirements and the persona registry are silent, and which established practice does not settle. **Contradiction:** any case where those documents contradict each other, whatever established practice says. | **Asked**, under the same auto-accept rules as `intent`, and the question carries a proposed document change that closes the gap, which lands in the story PR (#2901). |
| `implementation` | Anything the positions plus established practice decide, whether or not the tooling — linters, formatters, tests, review panels, CI — can verify it. | **Never asked.** Claude decides, and records the decision in the *Decisions taken* record below. |

### The tie-break

A question is `implementation` only when it is neither `intent` nor `gap` under
the definitions above. When in doubt between `implementation` and either other
kind, it is the other kind; when in doubt between `intent` and `gap`, it is `gap`,
since its document change keeps the answer from being asked twice.

*Rationale:* the two mistakes do not cost the same. A gap misfiled as
implementation is decided silently on ground no document covers, and the next
story meets the same silence; an implementation question misfiled as a gap costs
one question and leaves the document change that answers it for good.

### Which document decides

A repo can have a **target architecture** (*Target architecture contract
(`target-architecture/v1`)* above), and where it has one, that file is the
first document an `implementation` question is decided from (#3354). These
rules serve pillar 2,
[Never asks "how"](docs/explanation/philosophy.md#pillar-2), as the rest of
this section does:

1. **The order.** An `implementation` question is decided from the target
   architecture's active clauses, read at the pinned version when the file is
   linked, then from the family's positions, then from established practice.
2. **A difference is not a gap.** Where a target-architecture clause and a
   family position differ, the target-architecture clause decides, and that
   difference is never a `gap`.
3. **What a gap is then.** A `gap` is silence across the target architecture
   and the positions, or a contradiction inside the target architecture.

These rules change *The three question kinds* above in two ways only: the
target architecture joins the documents its `gap` row names, and rule 2 takes
one difference out of that row's contradictions. Everything else in the row
stands: the requirements, the persona registry, the condition that established
practice does not settle the question, and a contradiction between any other
two of those documents.

A retired clause decides nothing and is never cited.

A target architecture decides wherever the lookup finds it: its clauses come
ahead of the family's positions whether the file is the repo's own or one in a
linked docs repository. Only a repo with no target architecture, the lookup's
exit 3, decides exactly as before.

Only the lookup's exit 3 means the repo has no target architecture. Every
other outcome that is not a found, valid file is a clean stop that repeats the
script's stderr and is never read as "no target architecture": the lookup's
exits 1, 2, 4, 5 and 6, and the validator's exits 1 and 2.

**How a consumer finds the file.** Before it sorts a question by kind or
decides an `implementation` question, a consumer runs
`resolve-reference-doc.zsh docs/architecture/target-architecture.md` (*Linked
reference documents* above) and, on its exit 0,
`validate-target-architecture.zsh` on the `path` the lookup printed. Three
consumers do so today, and each states its own stop: the issue refiner
(`development/agents/issue-refiner.md`), the readiness gate
(`development/agents/story-readiness.md`) and the resolve-issue conductor
(`development/skills/resolve-issue/reference/ask-branches.md`). They link this
subsection and do not restate its rules; `tests/which-document-decides.bats`
pins both.

### The Decisions-taken record

When Claude decides a question instead of asking it, it writes one entry per
decision to a **Decisions taken** list. It records `implementation` answers only:
an `intent` or `gap` answer auto-accepted under the human-set threshold stays in
refine-issue's **Answers taken automatically** list. Each entry carries four fields:

| Field | Holds |
|---|---|
| question | The question that would otherwise have been asked. |
| choice | What Claude chose. |
| evidence | The position, requirement or established practice the choice rests on, cited by its section or file. |
| how to overrule | What a human does to reverse the choice after the fact. |

A decision that rests on a target-architecture clause names the clause id and
where the clause was read, and never quotes the clause's text:
`<clause id> (<submodule path> @ <short sha>)` for a file in a linked docs
repository, and `<clause id> (docs/architecture/target-architecture.md)` for
the repo's own file, which has no pinned commit.

The list lives in a fixed section, a `## Decisions taken` heading: in the
**issue body** when the decision is taken before implementation (refinement,
the readiness gate), in the **PR body** when it is taken during implementation.
The section is append-only: a run that decided something adds its entries to the
existing section and never removes an earlier run's entries; a run that decided
nothing adds no section and removes none.

## Maximizing autonomy

The plugins deliberately favor autonomous fixes over speed and token
cost. Maintenance runs are intended to be expensive and thorough, not
cheap and shallow. The principle:

> Human decides whether things should change. The plugins take care
> of everything else — whatever it costs in tokens.

### What's sacred (never changed autonomously)

- Public API surface (function signatures, exported symbols, module
  layout, return shapes)
- Behavior contracts the project's tests don't cover
- Database schemas and persisted-data formats
- License-bearing choices (e.g., swapping a dep for one with a
  different license is a strategic call, not a maintenance task)
- Operational concerns (env vars, secrets, deploy config)

### What agents fix autonomously

- Bugs (changing wrong behavior to correct behavior)
- Security findings whose fix preserves functionality
- Style, format, mechanical refactors (ruff `--fix`, ruff format)
- Dep upgrades (patch, minor, AND major — see below)
- Code smells that don't change behavior
- SQL injection refactors (parameterized queries — preserves results)
- Test additions (never modifies production code under test)

### Coverage as the safety floor

Local tests — not CI — are the verification loop. Agents end every
worktree-modifying run by executing the project's test suite in the
worktree; only branches with passing tests are returned for merge.
This means **coverage of the touched code must be high enough that
"tests pass" actually means "behavior preserved."**

Two thresholds, per action class:

| Action class | Required coverage | Floor |
| --- | --- | --- |
| Major-version dep upgrade | 90% (matches the Zero Tolerance standard, enforced by the bootstrap-generated `coverage-floor` CI step) | 70% |
| All other changes (refactors, patch/minor bumps, sonar/semgrep/snyk fixes) | 80% | 60% |

Three branches per planned change, evaluated against the touched
modules' coverage (not whole-project coverage):

| Module coverage | Behavior |
| --- | --- |
| ≥ Required | Proceed with the change. |
| Floor ≤ coverage < Required | Agent runs `python-coverage-improver` first to bring affected modules up to Required, then makes the change. Adds tests only; never modifies production code under test. |
| < Floor | Refuse. Surface a `missing_tooling`-shaped recommendation pointing at the standalone `/development-python:improve-test-coverage` skill (issue #35). The user invests in coverage deliberately, then re-runs maintenance. |

#### Region-scoped gate (Swift — epic #462)

The whole-file model above measures coverage of the **touched module**.
`development-swift` refines it to the **enclosing function**: each
coverage-respecting finding (`sonarcloud`, a file-bearing `code_scanning`
alert) resolves to the function containing its line — via the per-function
`coverage.regions` the Swift gather emits — and is gated against a **single
Required threshold (80%)**, with whole-file fallback when a finding maps to
no function. The unit being the function means a 40%-covered file is fine to
refactor inside a well-tested function, and a 95%-covered file is correctly
blocked at its one untested function. It also collapses the Floor/Required
tiers (a single function is small enough to reach Required in one improver
pass) and removes the dead-end where bootstrapping a from-zero class to a
Floor never cleared the finding's Required bar. The `swift-coverage-improver`
is correspondingly **function-scoped**. **Java** (#466), **Python** (#467), and
**Go** (#874) adopt the same gate for their refactor findings — the
`*-coverage-improver` takes a method/function-scoped entry, while a *major
dependency upgrade* (which has no per-finding line) keeps the whole-class/module
Floor/Required scan. Across the family the region-scoped gate is the model; the
whole-file thresholds above remain only for the major-upgrade path.
**Adding region coverage to a new language** follows a fixed vertical (parser
emits `regions[]` → gather → dispatcher containment → function-scoped improver
→ docs), with only the parser's per-tool data source differing — see the
**Per-language playbook** in
`docs/superpowers/specs/2026-06-29-coverage-safety-signal-design.md`.

**Exception**: pure-mechanical agents skip the coverage check:

- `ruff check --fix` without `--unsafe-fixes` (ruff has formally
  verified these are behavior-preserving)
- `ruff format` (whitespace + line-breaks only)

`--unsafe-fixes` and all other refactors respect the policy.

### Reading code: LSP first, grep fallback

Claude Code's `LSP` tool gives agents proper code understanding —
find-definition, find-references, type info, "is this symbol exported
from `__init__.py` / `__all__`?". Use it as the default for any
semantic question:

- "Is this function part of the public API?" → LSP check `__all__` +
  callers
- "Does changing this signature break any caller?" → LSP find-references
- "What's the actual type of this variable?" → LSP hover

Grep / regex is the fallback when LSP can't answer (dynamic
attribute access, string-based symbol lookup, dependencies that
aren't in the workspace).

### Model selection for autonomy at scale

The earlier "haiku / opus / fable by task character" table still
holds, with two refinements:

- **Major-version dep upgrades use fable.** Reading release notes,
  identifying breaking changes, applying migrations across the
  codebase, and verifying against tests is exactly fable's strong
  suit. Don't try this on opus.
- **Coverage improvement uses fable.** Writing meaningful tests
  (not just line-touching tests that pass false-confidently) requires
  understanding intent. Mechanical test-writing is worse than no test
  because it creates a false safety floor.

### Major-version upgrades, end to end

The hard case. Flow:

1. `python-dependabot-snyk-triage` (opus) classifies the Snyk Fix-PR
   or Dependabot PR as a major bump; dispatcher routes it to
   `python-major-upgrade` (fable). (For CVEs surfaced through Code
   Scanning / CodeQL rather than a PR, `python-code-scanning-triage`
   defers to the existing PR flow via `actions_requiring_review`.)
2. `python-major-upgrade` reads the official release notes (via WebFetch
   to PyPI / the project's CHANGELOG). Identifies breaking changes.
3. Uses LSP to map breaking-change patterns to actual call sites in
   this repo.
4. Applies migration in the worktree.
5. Bumps the version pin.
6. Runs the project's test suite in the worktree.
7. If tests pass → success.
8. If tests fail:
   - Diagnose the failure (read the test, the prod code, the error).
   - Attempt up to 2 more remediation passes (e.g., a migration pattern
     the agent missed).
   - If still failing after 3 attempts → escalate to
     `actions_requiring_review` with full context (release notes URL,
     migration applied, test failures, agent's diagnosis).

### Residual human-in-the-loop list

After all the above, the cases that genuinely need human decisions:

- **Hardcoded secrets requiring env-var setup** — operational change,
  not a code change.
- **License-incompatible dep replacements** — strategic.
- **DB schema or data-format migrations** — deploy concern.
- **Public API removals** — even if LSP says "no internal callers,"
  external users might exist. The agent can recommend; user decides.
- **Major upgrades where the agent's 3 remediation passes still fail
  tests** — escalation, not punt: the agent attaches release notes,
  diff, test output, and its diagnosis.

Everything else: the agent should figure it out.

### Cost expectations

Higher per-run token usage in exchange for fewer manual triage cycles
is the deliberate trade. A maintenance run on a non-trivial project
can consume tens of thousands of tokens (LSP queries, release-note
reads, test runs, possibly fable on the major-upgrade branch). This
is intentional — the alternative is the user spending an afternoon
clicking through findings.

## C4 architecture docs contract (`c4/v1`, #746)

Bootstrapped repos carry **C4 architecture documentation** — for human
contributors and for Claude, which reads it instead of re-deriving the system
shape every session. The make-or-break is not drawing the diagrams but keeping
them true, so the family seeds them (bootstrap, #791), keeps them current in the
same PR as the change (`resolve-issue`, #792), and reports drift in maintenance
(`c4_drift`, #793). Every one of those steps needs a single settled answer to
"what containers does this diagram *declare*?" — this contract is that answer,
and it ships an executable parser so nobody re-implements it.

### File layout

Diagrams live under `docs/architecture/`, as Mermaid C4 blocks in Markdown (they
render natively on GitHub and through the MkDocs Material + `superfences`
pipeline, #744/#766 — zero repo tooling):

| Path                                        | Level     | Required? |
|---------------------------------------------|-----------|-----------|
| `docs/architecture/c4-context.md`           | Context   | required  |
| `docs/architecture/c4-container.md`          | Container | required  |
| `docs/architecture/c4-component-<area>.md`  | Component | optional  |

### Level policy

**Context + Container required, Component optional, Code never.** A reviewer can
decide whether a given `docs/architecture/` tree complies from this rule alone:
the two required pages must exist; any number of `c4-component-<area>.md` pages
may exist; a Code-level C4 diagram must never be authored (it duplicates the
source and rots immediately). Constellation/landscape C4 across repos is out of
scope here (#687 territory).

### Mermaid C4 style rules

- Each diagram is a fenced ` ```mermaid ` block whose first directive is
  `C4Context` (in `c4-context.md`) or `C4Container` (in `c4-container.md`).
- Containers use Mermaid's `C4Container` element macros — `Container`,
  `ContainerDb`, `ContainerQueue`, and their `_Ext` variants — grouped with
  `System_Boundary` / `Container_Boundary` / `Enterprise_Boundary` / `Node`.
- The alias (first argument) is an identifier token — the deployable unit's real
  name (compose service, image name, Gradle subproject): `web_app`, `spa`,
  `database`. It is the join key against detected reality (below).
- Blocks must render **both** natively on GitHub **and** through the MkDocs
  pipeline. Mermaid C4 is experimental and GitHub's Mermaid version may lag, so a
  non-rendering block is a contract defect — checked by a human, not a gate.

**No gate validates Mermaid syntax, and none will.** A Mermaid linter was
considered and declined (it would add a Node/`mermaid-cli` dependency for one
diagram type). `mkdocs.yml` registers Mermaid only as a `pymdownx.superfences`
`custom_fence` with `fence_code_format`, so the fence is emitted as a
client-side-rendered div and `mkdocs build --strict` never parses the diagram
body. The **declared-container shape below is therefore the epic's only
mechanical diagram-validity signal** — which is exactly why it is pinned so
precisely.

### The declared-container shape

**Membership.** The declared container set is exactly the `Container`,
`ContainerDb`, and `ContainerQueue` entries inside the `C4Container` fenced block
of `docs/architecture/c4-container.md`, counted at **any boundary nesting
depth** (the boundary macros are grouping, never a membership filter — Mermaid's
canonical example nests every container inside a `Container_Boundary`, so a
nesting-blind rule would extract nothing). Deliberately **excluded**:

- the **`_Ext` variants** (`Container_Ext`, `ContainerDb_Ext`,
  `ContainerQueue_Ext`) — external means *we do not build it*, so detection
  (#799) can never find it; counting it would guarantee a permanent, unfixable
  drift finding. An external dependency drawn in the Container diagram is
  deliberately invisible to `c4_drift`.
- every `System*`, `Person*`, and `Component*` entry (wrong level), and all of
  `c4-context.md`.

**Per-entry fields** — `Container(<alias>, "<label>", "<technology>")` with an
optional 4th description argument:

- **`alias`** — required, unique within the block, and the **join key**. It is
  compared against the detected side (`detected.name`, #799) with **case and
  `-`/`_` folded**, so a declared `web_app` matches a detected `web-app`. The
  alias is emitted verbatim; the fold happens at comparison time in the
  consumers, not in the parser.
- **`label`** — required, double-quoted, human prose, **never compared** (Mermaid
  labels read "Single-Page Application" while detection sees `web-app` — joining
  on the label would report a correct diagram as drifted forever).
- **`technology`** — required, double-quoted. Mermaid allows omitting it; this
  contract does not, because it is the signal seeding writes and `c4_drift`
  reports.
- **`description`** — optional 4th argument, recovered but not compared;
  `null` when absent.

**Lexical rules, so the parse needs no Mermaid engine:**

- **One entry per line; no line breaks inside the parens** — a deliberate
  restriction of what Mermaid tolerates, so the rule stays a per-line regex.
- **`label` / `technology` / `description` must be double-quoted** (Mermaid
  tolerates bare single-word labels; this contract forbids them). Aliases are
  unquoted.
- **Commas are legal inside quoted fields, so the parse is quote-aware.**
  Mermaid's own canonical examples use `"Java, Spring MVC"` and
  `"JavaScript, Angular"` — a naive comma-split extractor breaks on the canonical
  example, which is the single likeliest way two independent parsers would
  diverge. That is precisely why there is only one.

### One parser, called twice

The rule ships **executable**, as a shared script both consumers call, so the
same diagram yields the same declared set at PR time and at maintenance time —
one comparison rule, two moments:

- **Home:**
  `development/skills/bootstrap/scripts/extract-declared-containers.zsh`, beside
  `detect-stack.sh` (which #799 extends with the *detected* half) — keeping both
  halves of "declared vs detected" in one directory. It is called cross-**skill**
  as `<skill-base-dir>/../bootstrap/scripts/…`, established practice inside
  `development` (not the cross-*plugin* hazard the "Shared helpers" section below
  warns about).
- **Consumers:** (c) `resolve-issue`'s
  `check-c4-currency.zsh` (#792) and (d) `maintenance`'s
  `gather-docs-findings.zsh` (#793).
- **stdout (exit 0):** a JSON array of
  `{alias, label, technology, description}` (`description: null` when the 4th
  argument is absent). The declared side says `label`; the detected side (#799)
  says `name` — distinct vocabularies so a reader never assumes `declared.label`
  joins to `detected.name`. The join is `declared.alias` ↔ `detected.name`,
  folded.
- **Exit codes** (`plan-user-docs.zsh`'s idiom, which #792 already reuses):
  `0` success · `1` no `docs/architecture/c4-container.md` (the repo hasn't
  adopted the Container diagram yet — a reported no-op, not an error) · `2` usage
  error · `3` unparseable declared block / runtime error, naming the page (never
  a silent skip, never a partial set).

### The `c4_drift` maintenance source (#793)

The maintenance side of "keep the diagram true" is the **`c4_drift`** finding
source, owned by the **`development-docs`** topic plugin (#801) and gathered by
`development/skills/maintenance/scripts/gather-docs-findings.zsh`. It is a
mechanical comparison — the *same* fold as (c)'s currency check, so both agree
about the same diagram — of the declared set (this parser) against the detected
set (#799's `detect-stack.sh`, consumed, not re-derived), surfaced as a normal
maintenance finding rather than discovered stale:

- **`detected_not_declared`** — a container the repo builds but the diagram omits.
- **`declared_not_detected`** — a container the diagram declares but detection
  can't find. **Suppressed when `detection_confidence` is `inconclusive`** (#799):
  absence of detection is not evidence of absence, and a false finding would train
  users to ignore the source. A suppression note is emitted instead.

`tooling_configured.c4_drift` is the presence of `docs/architecture/`; when true
but `c4-container.md` is absent or unparseable, the gather degrades to `[]` + a
note rather than crashing the payload. The `development-docs` dispatcher routes a
non-empty finding list to the **`docs-c4-drift-advisor`** agent (one group), which
applies the mechanical `detected_not_declared` additions and escalates the
judgment calls (removals/renames) to `actions_requiring_review`.

### Worked example

The `C4Container` block below is **byte-identical** to the checked-in fixture
`tests/fixtures/c4/c4-container.md`, so the contract and the parser cannot drift
(a bats case diffs them):

<!-- c4/v1:example:start -->
```mermaid
C4Container
    title Container diagram for the Internet Banking System

    Person(customer, "Personal Banking Customer", "A retail customer of the bank")

    Container_Boundary(c1, "Internet Banking") {
        Container(web_app, "Web Application", "Java, Spring MVC", "Serves the SPA and the JSON API")
        Container(spa, "Single-Page Application", "JavaScript, Angular")
        ContainerDb(database, "Database", "SQL Database")
        ContainerQueue(events, "Event Bus", "NATS JetStream")
        Container_Ext(backend_api, "Mainframe Banking System API", "Java, Docker")
    }

    System_Ext(email_system, "E-Mail System", "Microsoft Exchange")

    Rel(customer, web_app, "Uses", "HTTPS")
    Rel(web_app, database, "Reads/writes", "JDBC")
```
<!-- c4/v1:example:end -->

From it `extract-declared-containers.zsh` emits exactly the four in-scope
containers — `backend_api` (`_Ext`), `email_system` (`System_Ext`), and
`customer` (`Person`) are excluded:

<!-- c4/v1:example-output:start -->
```json
[
  {"alias": "web_app", "label": "Web Application", "technology": "Java, Spring MVC", "description": "Serves the SPA and the JSON API"},
  {"alias": "spa", "label": "Single-Page Application", "technology": "JavaScript, Angular", "description": null},
  {"alias": "database", "label": "Database", "technology": "SQL Database", "description": null},
  {"alias": "events", "label": "Event Bus", "technology": "NATS JetStream", "description": null}
]
```
<!-- c4/v1:example-output:end -->

Detection (#799) seeing `{name: "web-app", source: "compose", …}` matches alias
`web_app` under the `-`/`_` + case fold, so no drift is reported on a correct
diagram.

### The `linked_docs_pin` maintenance source (#3356)

The docs topic's second tool reports a linked docs repository
([Linked reference documents](#linked-reference-documents)) whose pin has fallen
behind the newest version tag of its remote, so that maintenance can move it by PR.
`gather-docs-findings.zsh` gathers it beside `c4_drift`, and the docs dispatcher
routes it to `docs-pin-mover` (#3357; *Moving the pin* below).

- **The predicate.** `tooling_configured.linked_docs_pin` is true exactly when
  `.gitmodules` declares at least one submodule whose `reference-docs` key git
  reads as true. When it is false, `findings_by_tool` has no `linked_docs_pin`
  key and no note is added, since most repos link no docs repository. An unmarked
  submodule, or one whose key is false, is never reported.
- **Where it runs.** The gather runs only where the docs topic's marker
  `docs/architecture/` is present: `/development:maintenance` composes the docs
  topic by that marker alone, so a repo with a marked submodule and no such
  directory is not reported. The marker is not widened for this tool.
- **The version-tag rule.** A version tag is a tag of the exact form `vX.Y.Z` or
  `X.Y.Z` with numeric parts and no leading zeros; pre-release and every other tag
  are ignored. The newest is the highest by numeric comparison of the three parts,
  and where `vX.Y.Z` and `X.Y.Z` name one version the `v` form is used. This is
  the rule `link-reference-docs.zsh` pins a new link by (#3355). The gather carries
  its own copy of it, and a bats case links a repository with that script and
  expects no finding, so the two cannot drift apart unnoticed.
- **The pin.** The pinned commit is the gitlink `HEAD` holds for the submodule,
  never the commit checked out in the mount. A tag's commit is the commit it
  points at, an annotated tag's included. The remote's tags are listed by
  `git ls-remote --tags` run in the initialised submodule against its `origin`,
  without ever prompting for credentials.
- **The finding.** One per marked submodule whose pinned commit is not the commit
  of the newest version tag, ordered by submodule path: the convention keys `id`
  (`linked_docs_pin:not_at_newest_tag:<submodule>`), `tool`, `type`
  (`not_at_newest_tag`), `severity` (`MINOR`), `message`, `fix` and `files` (the
  submodule's path), plus `submodule` (its path), `pinned_commit`, `pinned_tag`
  (the version tag at the pinned commit, chosen by the same rule where several sit
  there, or null), `newest_tag` and `newest_commit`. A finding carries tags and
  commits only: no key holds the remote's URL or any content of a linked document.
- **The degradations.** Each gives that submodule no finding plus one note
  `linked_docs_pin: <submodule>: <reason>`, never a crashed payload and never a
  stop for the other submodules, and the run still exits 0: the remote cannot be
  reached (credentials the session lacks included), the remote has no version tag,
  the submodule is not initialised, or its pin is not committed yet.
- **Read-only.** The gather changes nothing in the work tree and nothing in the
  submodule.
- **Moving the pin (#3357).** `development-docs:maintenance` plans one
  `linked_docs_pin` group, after the `c4_drift` group, for the `docs-pin-mover`
  agent in a worktree. The agent runs
  `development-docs/scripts/move-docs-pin.zsh --repo-dir <worktree> --submodule <path> --to <newest_tag>`
  once per finding and commits each move. The script initialises an empty mount
  at its recorded pin, checks the submodule out at the tag's commit, stages the
  gitlink and commits nothing. It prints `submodule`, `from_commit`, `to_commit`,
  `to_tag`, `from_block` and `changes_crossed`: the change ids of the target
  architecture at the new tag that the old one does not have, read from git
  objects with the script's own reading of the block, since a plugin calls no
  script of another. Its exits 1 to 7 are stated in the script's header; a
  non-zero exit leaves the work tree, the index and an initialised mount's
  `HEAD` as they were. The script and the agent carry ids, tags, commits and
  paths only, never a linked document's text.

## Shared helpers — kept canonical in `development`

`development` is the only plugin that ships `detect-stack.sh`,
`merge-gitignore.sh`, etc. Language plugins **do not** invoke these
helpers directly. Why: at install time each plugin lands in its own
directory; cross-plugin paths are fragile and break when users install
plugins individually instead of cloning the monorepo.

Instead, the orchestrator pre-runs every helper it needs and passes
the results as part of the JSON payload. Language plugins receive
"here is the parsed detect-stack output" rather than "here is the path
to detect-stack.sh; go run it." Pure functions, no path coupling.

**`detect-stack.sh` has an exit-code contract (#1177), and pre-running it means
honouring that contract.** It exits **non-zero with an empty stdout** when
detection cannot complete — when a **topic marker's** search did not finish and
reporting `is_kubernetes: false` or `is_opentofu: false` would be a claim about a
tree it could not read. Both markers can reach that state independently, so a
repo with an unreadable subtree and no `.tf` aborts on the opentofu half even
with readable charts. The shell marker (`is_shell`, #3627) is a third: a file
listing that did not complete with no shell script found exits non-zero rather
than report `is_shell: false`. The react marker (#959) is deliberately **not**
an abort path: its one consumer is `review-dispatch.zsh`, so on a repo where
`javascript` was detected it reports `is_react: null` for a search it could not
finish or a missing `jq` (and `false` on any other repo) and lets the run
complete, and `review-dispatch.zsh plan` refuses the null. Callers must branch on **non-zero**, never on a specific code
(`set -euo pipefail` can also abort it with `1`), and must **not** parse the
empty document: every key reads as absent, which looks exactly like a repo with
no git, no languages and no artifacts. The **stderr is the deliverable** — it
names which search did not finish, and with what status — so forward it
verbatim rather than re-deriving a cause. **The obligation is on every caller, present and future** —
deliberately stated as a rule rather than as a list of call sites, because an
enumeration rots the moment one is added and the next contract change would then
be applied to the named ones and miss the rest. Today it binds maintenance
SKILL.md Phase 1, bootstrap SKILL.md Step 1 (which states it for every
invocation in that skill), resolve-issue SKILL.md's step-3 C4-currency check,
`review-dispatch.zsh`'s `_detect_json`, and `gather-docs-findings.zsh` — but a
new caller is bound by the rule, not by appearing here.

**Cross-skill shared scripts live at `development/scripts/<area>/`.** That is a
different axis from the cross-*plugin* hazard above: a script used by several
skills *within* `development` has no natural owner under
`development/skills/<skill>/scripts/`, and parking it inside one skill's
directory makes every other caller reach across a sibling. `telemetry/` (#740)
is the first such area — `emit-telemetry.zsh` and `validate-telemetry.zsh`, the
shared `telemetry/v1` emitter and contract validator. (`rollup-telemetry.zsh`
lives beside them for cohesion, but is a **human-facing CLI** rather than a
cross-skill callee, so it is not what the shared-area rationale is about. The
same goes for `grafana/` — `reference-dashboard.json` and its
`reference-dashboard.fields.json` manifest are committed hand-off **data** for a
second repo to import, not code any skill calls.)
Skills reference these with the usual `<skill-base-dir>` placeholder
(`<skill-base-dir>/../../scripts/telemetry/emit-telemetry.zsh`), the same
relative idiom already used for `<skill-base-dir>/../bootstrap/scripts/…`. This
stays *inside* one plugin, so it does not reintroduce the cross-plugin coupling
this section warns about.

## Line-length policy

**Every formatter and linter we configure targets 120 columns** — one limit
across the whole toolchain so reviewers and contributors never fight per-tool
widths. When we add a new language, set 120 from the start.

Per-language state (templates under
`development/skills/bootstrap/templates/languages/`):

| Language   | Tool                          | Limit | Notes |
|------------|-------------------------------|-------|-------|
| Python     | ruff (`ruff.toml.tmpl`)       | 120   | `line-length = 120`. |
| TypeScript | ESLint (`.eslintrc.json`)     | 120   | `max-len` warning at 120 (URLs/strings/template-literals exempt). |
| Swift      | SwiftLint (`.swiftlint.yml`)  | 120   | `line_length: warning 120`. |
| Go         | golangci-lint (`.golangci.yml`) | —   | **Exemption.** `gofmt` does not wrap lines and Go convention avoids line-length linting; the `lll` linter is intentionally not enabled. |
| Java       | Spotless → google-java-format | 100   | **Exemption.** google-java-format is hardcoded to 100 columns and is not configurable; we keep it (do not switch to palantir-java-format). |

When a tool genuinely cannot do 120 (google-java-format), document the
exemption explicitly here and in the template rather than leaving a silent
mismatch.

## Scripting conventions

This project targets **macOS only, Apple Silicon, Homebrew-based**. There
is no Linux support claim in `marketplace.json` and none is planned.

**New shell scripts use zsh, not bash.** Default shebang:

```zsh
#!/usr/bin/env zsh
setopt err_exit nounset pipefail
```

**`emulate -L zsh`, when used, must come BEFORE `setopt` (#1199).** `emulate`
resets every option in its emulation set — `err_exit` and `nounset` among them,
even without `-R` — so a script that sets its options on line 2 and calls
`emulate` further down is running with **none of them**. It fails silently and
looks correct:

```zsh
zsh -c 'setopt errexit nounset; emulate -L zsh; setopt' | grep -c errexit  # 0
```

Four scripts predate this rule and still have the ordering inverted; they are
tracked in [#1223](https://github.com/timo-jakob/timos-claude-code-plugins/issues/1223).
Reordering is not the whole job — turning `err_exit` genuinely on for the first
time can surface latent trailing-status hazards, so re-check each script's
behaviour against its coverage rather than only swapping two lines.

**Exception — hook scripts** (those registered in a plugin's `hooks.json`, e.g.
`development/hooks/`): omit `err_exit`, keeping `nounset pipefail`. A hook that
exits non-zero is user-visible, and a `PreToolUse` hook exiting 2 outright
*blocks* the tool call — so a **`PreToolUse`** hook must reach its decision and
exit 0 on every path, including the failure paths `err_exit` would abort on.
`PostToolUse` hooks are less exposed (nothing is blocked by then), which is why
the pre-existing `cleanup-hook.sh` may still `exit 1` when it cannot enter the
working directory. Documented here
rather than only in the scripts, so the exemption is visible from the convention
it deviates from; see the `development/hooks/` bullet under "`development` owns".

**Exception — the bats suite** (`tests/`): `tests/*.bats` and the `.bash`
libraries they `load` are **bash**, not zsh, because bats is a bash harness — a
`.bats` file is preprocessed into bash, so the tests and anything they source
have no choice in the matter. Those libraries are `tests/assertions.bash` (the
shared assertion helpers, `load assertions`), `tests/roster.bash` (the helper
roster derived from it, `load roster`), `tests/prose-lockstep.bash` (the
propagation invariants' shared prose normalisation, `load prose-lockstep`, #1432),
`tests/resolve-issue-corpus.bash` (the resolve-issue skill's file set, `load
resolve-issue-corpus`, #1503), `tests/marker-find-stub.bash` (the failing-marker-find
fixture, `load marker-find-stub`, #1393), `tests/acceptance/lib/ops-acceptance.bash`
(the acceptance tier's fixture helpers, `load ../lib/ops-acceptance`) and
`tests/acceptance/lib/swift-ops-acceptance.bash` (the Swift resilience acceptance
helpers, `load ../lib/swift-ops-acceptance`, #1146) — note that the acceptance ones
are **nested**, so a library is not necessarily at `tests/*.bash`. They
are standalone `.bash` files,
indented like the `.bats` files that source them rather than in shfmt's tab
style — which is why pre-commit runs **shellcheck on `.sh` and `.bash`** but
**shfmt on `.sh` only**. Having no shebang of their own (bats sources them,
never executes them), each carries a `# shellcheck shell=bash` directive
instead, so the extension-matches-shebang rule still needs no per-file
exception — and a new one added here must carry it too.

Inside that suite, **assert through the shared helpers**: `load assertions` at
the top of the file, then the helpers whose roster lives in `tests/README.md`
— the contributor-facing source of truth for that list, deliberately not
restated here. Plain `[ ... ]` stays correct on every bash and is never
flagged **as a command of its own** (joined to another command it obeys the
one-assertion-per-line rule below like anything else). Never assert with a bare
`[[ ... ]]` in an `@test` body or a bats
`setup`/`teardown` hook (including the `_file` variants): bash 3.2 (the
`/bin/bash` macOS ships) does not apply errexit to it, so a false one on a
non-final line is silently ignored and the test passes while proving nothing,
whereas bash >= 4 catches it — the same test would mean different things on the
two CI legs. Position is no exemption: a final-line one is correct only by
accident and goes inert the moment a line is appended below it, so it is
rejected too — as is one carrying an `|| return` tail, which is genuinely not
inert but is rejected inside these blocks anyway, so the fix stays uniform.
`tests/no-inert-bracket-assertions.bats` fails the suite on the shapes it can
detect, so what you follow is the convention, not the guard. Two carve-outs.
The first is about code outside those blocks: a `[[ ]]` inside a **named helper
function** is fine when it is the statement whose status the function returns —
typically its last command, or one carrying an explicit `|| return` — because
the assertion's status is then the function's own and the call site is a simple
command errexit catches, whereas a `[[ ]]` whose status the function discards is
as inert as one in a test body. The second holds anywhere, inside a test body or
hook included: a `[[ ]]` used as an **`if`/`elif`/`while`/`until` condition** is
control flow, not an assertion, so leave it alone — rewriting it as a helper
call in a file without `load assertions` yields 127 and a silently false branch.

**One assertion per line** (#1067). Switching to a helper does not make position
stop mattering: `contains "$output" "a" && contains "$output" "b"` swallows the
first call, because the POSIX AND-list exemption applies to a function call
exactly as it does to `[[ ]]` — and unlike the `[[ ]]` inertness, which is
bash-3.2-specific, this one holds on every bash, so neither CI leg would catch
it. The guard's detector (`tests/find-inert-bracket-assertions.zsh`) carries an
`and-tail` rule for it, flagging a helper call that is the **left** operand of
`&&` inside a scanned block and tagging every offender `bracket:` or `and-tail:`
so the advice fits what was found. A helper that *ends* the list
(`true && contains …`, `false || contains …`) is deliberately not flagged: its
status is the list's status, which is what errexit sees. The **condition**
carve-out above carries over unchanged; the **named-function** one does not — an
`&&`-swallowed helper call inside a function is equally inert, and going
unscanned only hides it.

The rule is about how commands are joined, not about helpers, so it governs
`[ ... ]` too — `[ -n "$a" ] && [ -f "$b" ]` swallows the left test on every
bash. Neither lint rule sees that (`bracket` keys on `[[`, `and-tail` on the
helper roster), and neither sees `<helper> … || true`, where an `||` tail that
cannot fail discards the assertion outright. Those are conventions the detector
documents as blind spots rather than enforces; the enforced subset is the `&&`
tail on a helper call. On a genuine mismatch a helper prints the needle and a
truncated haystack to **stderr** — never stdout, because hundreds of
`run <helper>` call sites pin `$status` and bats folds stdout into `$output` —
and an uncompilable `matches` pattern stays misuse (2), never a mismatch (1),
so a typo'd regex cannot pass a negative assertion vacuously.

**Two shapes that make a test stop being the test it says it is** (#1360), both
swept by `tests/no-inert-permission-barriers.bats` over
`git ls-files 'tests/*.bats'`.
First — and this one goes inert **only in the Docker lane** — a
**permission-barrier `chmod`** — any mode denying the owner read or
write — must carry a root-bypass guard, because `tests/Dockerfile` runs the
suite as uid 0, where root reads a `chmod 000` file and writes into a `chmod
555` directory, so the denial path never executes. Two idioms are accepted: the
**uid test** (`[ "$(id -u)" -ne 0 ] || skip …`, or the multi-line `if … then
skip … fi`) and the **effect test** (`if [ -r "$F" ]; then skip …; fi`), which
asks whether the barrier actually bites and so also covers `CAP_DAC_OVERRIDE`
and root-squashed mounts — but which must come **after** the `chmod` and test
**the permission the barrier removed, on the same path**, or it fires
unconditionally and skips the test everywhere. The sweep bans an *unguarded*
barrier, and associates the guard with its `skip` rather than accepting the two
merely co-occurring in a test; the effect idiom is recognised only in `if`-form
and only for `-r`/`-w`, because `[ -x … ] || skip` is how a **dependency** skip
is written and accepting it would clear every barrier beside it. Being textual,
the detector recognises those two shapes and no other — an equivalent guard
spelled `[ "$EUID" -ne 0 ]`, or factored into a helper, is reported unguarded —
and a `chmod` that is fixture text written by `printf` is reported as a site
(move such a fixture into a heredoc, which is skipped as data, rather than
adding a `skip` to a test that is not about permissions — rule 1 only, since the
backtick rule still reads `@test` lines inside heredocs, so keep fixture
descriptions backtick-free). The **ordering**
precondition is enforced — an effect marker counts only once a barrier has been
seen in the same `@test` — while the path/permission half is not, and nothing
outside a `@test` block is inspected at all, so a barrier in `setup()`,
`teardown()` or a helper is guarded by hand. **A green sweep proves a guard is
present and correctly ordered, never that it tests the right thing.** Second, a
**`@test` description must contain no
backtick**: bats evaluates every description to resolve variable references, so
a backticked word runs as command substitution — printing `<word>: command not
found` once per test in the file and silently stripping the word from the test's
own name — on **every** lane, not just in Docker, since bats evaluates
descriptions everywhere. Both are the same family as the inert-assertion rules
above: a test that passes while proving less than it claims.

Why zsh:

- macOS ships bash 3.2 (from 2007) as `/bin/bash`; Apple won't update
  it for GPLv3 reasons. `#!/usr/bin/env bash` resolves to whatever's
  first on PATH, so contributors without Homebrew bash silently land
  on 3.2 and lose features like associative arrays.
- zsh has been the macOS default shell since Catalina (2019) and is
  kept current by Apple.
- zsh has cleaner idioms for the patterns this codebase actually uses:
  `typeset -A` for lookups, `${(s/:/)var}` for splits, `${(j:,:)arr}`
  for joins, `$match` for regex captures, sane empty-array expansion
  without the `${arr[@]+"${arr[@]}"}` workaround.

**Existing bash scripts in `development/skills/*/scripts/` are not
being ported.** They were written carefully against bash 3.2, are
tested in production, and a port would carry real regression risk
(`BASH_REMATCH` → `match`, `BASH_SOURCE` → `${(%):-%N}`, `printf -v`
→ `typeset -g`). When modifying one of those files, stay in bash for
consistency. Don't half-port.

The zsh default applies to new files only. If a substantial new feature
inside an existing bash script would benefit clearly from zsh idioms
(e.g., several associative-array lookups), propose extracting it into a
new zsh helper rather than mixing styles in one file.

### Branching from `main` means from an up-to-date `main`

Every skill that creates a working branch from `main` — resolve-issue step 1
and its epic chain, commit, git-branch-naming and bootstrap's branch-first
step — calls `development/scripts/git/branch-off-fresh-main.zsh` rather than
spelling its own git commands. It fetches `origin main`, pulls (`--ff-only`)
when HEAD is `main` or fast-forwards the local `main` when that is safe from
elsewhere, and branches from the fetched tip; a failed fetch or a `main` that
cannot fast-forward is exit 3 and creates nothing. `--after <sha>` refuses
(exit 4) until `origin/main` contains that commit — how a sequential epic makes
each child start from the previous child's merge, so no PR needs a rebase to
catch up. The rule is stated once, there; tests are in
`tests/branch-off-fresh-main.bats`.

## Open questions

(none currently — see git history for resolved items: TS+JS combined,
schema v1 stability stance, cross-language findings now handled via
the topic-plugin category)

## Related documents

- `MAINTAINING.md` — quarterly refresh procedure for pinned versions
  across the plugin family.
- `development/skills/bootstrap/docs/CLAUDE-APPS.md` — GitHub App registration
  and setup for both Maintenance and Approver identities.
- `development/skills/bootstrap/docs/APPROVER-APP.md` — detailed design of the
  decentralized Approver: app registration, installation, token minting, permissions.
- `development/skills/bootstrap/scripts/register-claude-apps.zsh` — user-facing
  script to register and store local GitHub App credentials.
- `development/skills/maintenance/scripts/mint-approver-token.zsh` — invoked by
  approve skills to mint fresh Approver tokens from local Keychain.
- `development/skills/bootstrap/SKILL.md` — the most detailed example
  of a generic skill; references the conventions in this document.
