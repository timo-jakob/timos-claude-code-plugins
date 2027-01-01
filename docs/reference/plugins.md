# Plugin overview

A narrative tour of each plugin — what it's for, its policies, and how the
pieces compose. For the *why* behind splitting these per language, see
[Why per-language plugins?](../explanation/why-per-language-plugins.md).

> **Looking for the exhaustive, always-current listing?** The
> [Commands](commands.md) and [Agents](agents.md) pages are **generated from
> the skill/agent frontmatter** and diff-checked in CI, so they can never drift
> from the code. This page is the hand-written overview; those are the
> authoritative reference.
>
> **Adding support for a new language?** See
> [Add a language plugin](../adding-a-language-plugin.md) — the consolidated
> guide for taking the maintenance pipeline from "doesn't know about language
> `L`" to a full-maintenance `development-<L>` plugin (the pattern proven by the
> Java and Swift epics).

## development

Language-agnostic workflow tooling for git operations, committing, and branch management.

**Hooks** (registered in `development/hooks/hooks.json`, so they load for every installer
of this plugin):

| Event / matcher | Script | Fires |
| --- | --- | --- |
| `PostToolUse` / `Bash` | `skills/cleanup/scripts/cleanup-hook.sh` | After any Bash command containing `gh pr merge` that exits 0 — switches to main, pulls, prunes, deletes merged branches |
| `PreToolUse` / `Agent` | `hooks/switch-fable-to-opus.zsh` | Only when `switch_fable_to_opus` is truthy — redirects dispatches whose effective model is fable to opus ([how-to](https://timo-jakob.github.io/timos-claude-code-plugins/how-to/switch-fable-agents-to-opus/)) |

**Settings** (environment variables set in the `env` block of your Claude Code
`settings.json`; nothing else to install):

| Variable | Default | Effect |
| --- | --- | --- |
| `switch_fable_to_opus` | off | `1`, `true` or `yes` turn it on: agents that would run on fable dispatch on opus instead ([how-to](../how-to/switch-fable-agents-to-opus.md)) |
| `epic_strictly_sequential` | off | `1`, `true`, `yes` or `on` turn it on: `/development:resolve-issue` resolves an epic's children one at a time in the session, with the test gate and every wait in the foreground and no background process ([how-to](../how-to/run-epics-strictly-sequentially.md)) |
| `resolve_session` | unset | `attended` or `unattended` (any case) tells `/development:resolve-issue`, when you run it on a single issue, whether a human is present, instead of inferring it. Every branch that would ask you follows it: `attended` asks, `unattended` takes the autonomous arm and never prompts (an open blocker, for example, gets a comment and the `blocked` label instead of an offer to resolve it). Unset or empty keeps today's inference; any other value keeps it too and the run warns that the value was ignored ([how-to](../how-to/run-resolve-issue-unattended.md)) |
| `refine_auto_accept_threshold` | `1` | A decimal from 0 to 1: `/development:refine-issue` answers a refiner question with the refiner's recommended answer, without asking you, when the answer's confidence is at or above it. `1` means only answers it is certain about; the `--auto-accept` flag overrides it for one run ([how-to](../how-to/let-refine-issue-answer-confident-questions.md)) |
| `claude_app_identity` | unset | `environment` (any case) says the environment supplies the Claude Maintenance App's identity, for example a proxy that adds the App's token to GitHub API calls: `/development:open-pr` and the checkpoint pushes of `/development:resolve-issue` mint no token and push to `origin` as you, and `open-pr` calls plain `gh` and arms auto-merge only when the PR's author is an App. You are then the last pusher. Unset or empty mints the token as before; any other value does too, with a warning ([how-to](../how-to/let-the-environment-supply-the-app-identity.md)) |

**Skills:**

| Skill | Command | Description |
| ------- | --------- | ------------- |
| Bootstrap | `/development:bootstrap` | Sets up the full quality + security toolchain. The quality toolchain is a declaration in `.maintenance.yml`, composed per tool: public repos default to SonarCloud + Snyk + CodeQL, private repos to self-hosted SonarQube + Trivy + a self-hosted runner, and any other valid combination is composed too, with branch protection and the setup preflight following the declared tools. Generates pre-commit hooks, Dependabot config, issue/PR templates, branch protection, and the **Zero Tolerance standard** (≥90% new-code coverage, 0 code smells, all A ratings) enforced via a layered model: a `coverage-floor` CI step + a `diff-cover` pre-push hook + the configured Sonar gate. The Sonar gate uses a custom Quality Gate on paid SonarCloud / self-hosted SonarQube; on SonarCloud free (where custom-gate assignment is paywalled) it falls back to `Sonar way` and the CI step remains the real 90% enforcement. On macOS, automation scripts handle SonarCloud / SonarQube / Snyk setup, secret storage, gate configuration, and runner registration. Idempotent — safe to re-run. **Requires macOS + Homebrew** (see [Requirements](requirements.md)). |
| Maintenance | `/development:maintenance [--concern=<name>] [--scheduled] [--dry-run] [--no-merge]` | Orchestrator. Runs detection + per-tool findings gathering + coverage measurement, constructs the JSON payload, dispatches to the matching language plugin (`development-python`, `development-java`, `development-swift`, `development-go`, `development-javascript`) and any topic plugins (`development-spring`, `development-claude-plugin`, `development-docs`, `development-react`, `development-kubernetes`, `development-opentofu`), collects results, and merges worktree branches back to the user's current branch. Effective entry point for "go fix everything safely fixable on this project." `--dry-run` prints the payload without dispatching; `--no-merge` leaves the worktree branches available for manual merge. A full run works its concerns in one order — security, dependencies, bugs, code quality, then topic-plugin checks — and `--concern=security\|dependencies\|bugs\|codequality` runs one of them alone. The **bugs** concern analyses each open `bug` issue a code owner filed into a bug spec, and fixes it through `/development:resolve-issue` only once a code owner has confirmed that spec with the `confirmed` label. `--scheduled` is the run nobody watches: it never asks, never installs or resumes, is held to the per-concern caps, the open-queue cap and the window's cutoff, and posts its record to the repo's *Maintenance log* issue ([how-to](../how-to/run-maintenance-on-a-schedule.md)). |
| Commit | `/development:commit [message]` | Runs formatting/linting (delegates to language-specific plugin), generates a commit message, ensures a feature branch, and commits |
| Resolve Issue | `/development:resolve-issue <issue#\|epic#>` | Takes a filed issue (or an epic of issues) and drives it to a merge-ready, **bot-authored** PR: dependency precheck (GitHub-native `blockedBy`; rejects on open blockers, refuses cycles, offers guided remediation interactively — epic #583) → readiness gate → branch off fresh main → implement → validate (tests must be green) → commit → `open-pr` (Maintenance-App-authored, auto-merge armed). For an epic: decomposes the children, orders them conflict-aware (sequential-by-default, disjoint-only parallel worktrees), tests each before merge, then runs a holistic end-to-end test over the merged epic. Repo-type-agnostic (Swift / Python / Java / Go / JavaScript / Claude-plugin / Composition / Kubernetes / Shell). |
| Refine Issue | `/development:refine-issue <issue#>` | **Interactive** — drives a `needs-refinement` issue back to READY. Diagnoses via the readiness gate, then loops the `issue-refiner` agent with you (explanation → questions → recommendations → a prose rewrite → a proposed `story-spec/v1` block, with outside-in test cases mined from the repo), writes back the **human-approved** prose + block (a human-authored issue edit, not a bot PR), re-gates, and clears the label only on READY. Spins out linked `test-case` issues for a surface-touching story's outside-in cases; takes a typed parked exit when a session can't converge; pointed at an **epic**, walks each `needs-refinement` child and posts an epic summary. |
| Git Branch Naming | `/development:git-branch-naming` | Defines the branch naming convention (`<type>/<issue>-<description>`) and creates properly named branches |
| Open PR | `/development:open-pr` | Opens a PR for the current branch **authored by the Claude Maintenance bot** — so you can approve it (GitHub blocks self-approval) — with squash auto-merge armed; falls back to a user-authored PR when the writer App isn't installed |
| Sync PRs | `/development:sync-prs [--dry-run]` | Re-syncs open **Maintenance-App** PRs that became conflicting with `main`: rebases each through the rebase engine (mechanical manifest conflicts resolved by the repo type's merge driver), force-pushes it as the bot under a lease pinned to its pre-rebase head and re-triggers CI so armed auto-merge can fire; a real conflict gets one comment and the `needs-manual-rebase` label. Human-authored PRs are never touched. Idempotent — run it repeatedly, e.g. under `/loop` |
| Chain Status | `/development:chain-status [N]` | **Read-only** — reports where a human-started resolve-issue chain run stands: the queue, an epic's children (merged, in progress, queued or skipped), the leaf in progress with its round, phase, gate progress and blocker count, the run's open PRs with their check state (a cancelled check is neutral), and one closing `Waiting on you:` line naming open decisions, clean stops and approvals. Writes nothing; see [See where a chain run stands](../how-to/see-where-a-chain-run-stands.md) |
| Schedule Maintenance | `/development:schedule-maintenance enable\|disable\|status` | Makes a Mac run `/development:maintenance --scheduled` every night for the repos whose `.maintenance.yml` declares `schedule:`: registers the checkout and installs one launchd agent per Mac. The working window is per Mac and per day (02:00 to 07:00 by default, `CLAUDE_MAINTENANCE_WINDOWS` overrides it); `status` shows each day's window and source and each repo's last outcome. Each night ends with one HTML report across every repo the Mac reached, in `CLAUDE_MAINTENANCE_REPORT_DIR` ([how-to](../how-to/run-maintenance-on-a-schedule.md)) |
| Library Docs | `/development:library-docs` | Ensures work proceeds from current, authoritative docs for any library / framework / CLI / API in scope rather than stale training-data guesses |
| Cleanup | `/development:cleanup` | Tidies the local git environment after a merge — prunes stale remote-tracking branches and deletes local branches already merged into `main` |

**Agents:**

| Agent | Model | Focus |
| ------- | ------- | ------- |
| Commit Message | sonnet | Generates clear commit messages from diffs, ignoring formatting/linting noise |
| Bootstrap Security Reviewer | fable | Reviews planned workflows for GH Actions permissions, secret refs, self-hosted runner safety, scan-before-push gates |
| Bootstrap Config Consistency | opus | Cross-references Sonar keys, workflow job IDs ↔ branch-protection contexts, language fragments ↔ detected languages |
| Bootstrap Idempotency Reviewer | opus | For each existing file conflicting with a template, recommends skip/overwrite/merge |
| Bootstrap Validator | haiku | Fast post-write check — YAML/JSON parses, no unresolved placeholders, cross-references resolve |
| Story Readiness | fable | Readiness gate for `/development:resolve-issue` — judges whether a story is specified well enough to build (testable acceptance, bounded scope, resolved dependencies) and emits a low/normal/elevated risk classification. Classifies the runtime `surface` and, for surface-touching stories, hard-requires outside-in `use_case` + `test_cases` (interface-aware check 5, #670). Also emits a proposed `story-spec/v1` block for READY stories and non-blocking advisories (e.g. persona-reference validation against the repo's `personas/v1` registry); verdict JSON only |
| Review Consolidator | opus | Consolidates one review round's findings into a single prioritised changelist for the `resolve-issue` local review loop (dedup, blocking classification, conflict + non-convergence detection); changelist JSON only |
| Issue Refiner | fable | Per-turn refinement engine for `/development:refine-issue` — turns the gate's objections + a human reply into a why-not-ready explanation, questions, recommendations, a prose rewrite, and a proposed `story-spec/v1` block (mining the repo for outside-in test cases, drawing realistic payloads from persona `data_traits`); pure function, no writes |
| Bug Analyst | fable | Analysis step of the **bugs** concern of `/development:maintenance` — reproduces one code-owner-filed bug against the current code and the repo's own specifications and returns the observed behaviour with a test that fails today, the expected behaviour and what specifies it, the verdict (bug, or not a bug with a proposed reclassification) and the fixed-when criteria; the orchestrator writes it to the issue as a `bug-spec/v1` block; no file or GitHub writes |

## development-swift

Swift maintenance — a **full-maintenance tier**, mirroring `development-python`
/ `development-java` (epic #297). Triages and fixes findings from the Swift
toolchain `/development:bootstrap` installs (swift-format, SwiftLint,
SonarCloud, CodeQL + Scorecard), reviews Dependabot / Snyk vendor PRs, applies
SwiftPM dependency-major and Swift-toolchain upgrades, raises code coverage,
migrates to the Swift 6 language mode, and reviews PRs as the Claude Approver.
Pure function of its JSON input — dispatched by `/development:maintenance`; it
runs no detection of its own. (semgrep is deferred for Swift — its rule
registry is empty, per [`ARCHITECTURE.md`](https://github.com/timo-jakob/timos-claude-code-plugins/blob/main/ARCHITECTURE.md).)

**Skills:**

| Skill | Command | Description |
| ------- | --------- | ------------- |
| Maintenance dispatcher | `/development-swift:maintenance <json>` | Validates the payload, runs the coverage pre-flight (may raise coverage first), plans the per-tool groups, returns the plan + `ci_fixer_agent`. |
| Approve | `/development-swift:approve [<pr>]` | Runs `swift-approver` against an open PR and posts the verdict as the Claude Approver identity. |
| Review | `/development-swift:review [paths]` | Spawns 7 specialized agents in parallel to analyze bugs, security, performance, Swift 6 compliance, code quality, test coverage, and resilience |
| Resolve profile | `/development-swift:resolve-profile` (not invoked by hand — loaded by name by `/development:resolve-issue` at its §1b step) | The swift repo type's driver rules for the resolve-issue conductor — six contract headings (named once in the *Resolve profile contract* in ARCHITECTURE.md, not restated here) holding the blessed whole-suite gate for both build systems (`swift build && swift test --enable-code-coverage`, or `xcodebuild` for an Xcode project, pinned against `swift-ci-fixer`), `--gate-attest: not applicable`, a *conditional* `none` version bump (an app repo ordinarily ships no installable plugin content — but a detected language beats the `claude-plugin` fallback, so a repo that is both loads *this* profile and §4's floor still applies to its `<plugin>/` tree), and the panel pointer. Not for direct use; see the *Resolve profile contract* in [`ARCHITECTURE.md`](https://github.com/timo-jakob/timos-claude-code-plugins/blob/main/ARCHITECTURE.md). |

**Agents:**

| Agent | Model | Focus |
| ------- | ------- | ------- |
| swift-format-lint-fixer | haiku | `swift format` + SwiftLint autofixes; behaviour-preserving |
| swift-sonar-triage | opus | SonarCloud (Sonar Swift) bugs/smells/vulns/hotspots; LSP-scoped |
| swift-code-scanning-triage | opus | CodeQL (Swift) + Scorecard; pins GH Actions to SHAs; dataflow rules → human-review |
| swift-dependabot-snyk-triage | opus | Vendor PRs: dedup, digest-refresh verify, auto-merge green patch/minor (never self-approves) (#446) |
| swift-major-upgrade | fable | SwiftPM dependency majors — release notes + LSP call-site migration + `swift test` (#446) |
| swift-runtime-upgrade | fable | Swift toolchain bumps — pin swap, dep cascade, guide-licensed adaptations (#447) |
| swift-coverage-improver | fable | Writes meaningful XCTest / Swift Testing tests to raise coverage; never edits production code |
| swift6-compliance | fable | Strict concurrency, typed throws, modern syntax — review mode; also the v6 language-mode migration agent (migrate mode, #447) |
| swift-maintenance-planner | opus | Ranks + groups findings, routes each to its agent |
| swift-ci-fixer | opus | Fixes a failing CI run on a maintenance PR (build/test, format, coverage) |
| swift-approver | fable | Synthesis-layer PR reviewer once CI is green; risk register fed by the seven review dimensions the Approver walks (#448; the panel's own dimension table, swift6_compliance and resilience included — #1147) |
| swift-lint-format | haiku | Runs SwiftFormat and SwiftLint, fixes issues in-place |
| bug-hunter | fable | Logic errors, nil crashes, race conditions, stability |
| security-reviewer | fable | Secrets, injection, insecure storage, ATS, keychain |
| performance-reviewer | opus | Retain cycles, allocations, O(n²), main thread blocking |
| code-quality | opus | Naming, SOLID, readability, dead code, API design |
| test-reviewer | opus | Coverage gaps, assertion quality, flaky tests |
| swift-resilience-reviewer | opus | Dependency calls with no breaker/timeout/registered fallback, unbounded or un-jittered retries, `try!`/`fatalError` on a dependency result, hard/soft misdeclarations (#966) |

## development-python

Python-specific maintenance — triages and fixes findings produced by the
toolchain `/development:bootstrap` installs (ruff, semgrep, Snyk Code,
Snyk Open Source, SonarCloud), and autonomously applies dependency
upgrades (patch + minor + major) with test-based verification.

Pure function of a JSON input per
[`ARCHITECTURE.md`](https://github.com/timo-jakob/timos-claude-code-plugins/blob/main/ARCHITECTURE.md)
— it does not run detection itself; the `/development:maintenance` orchestrator constructs the
input and dispatches here.

> ⚠️ **Cost expectations**: These agents deliberately favor autonomy
> over speed and token cost. They read code with LSP (find references,
> type info, public-API detection), fetch release notes from the web for
> major upgrades, run the project's test suite in their isolated
> worktrees, and iterate up to 3 times on test failures before escalating.
> A maintenance run on a non-trivial project can consume tens of thousands
> of tokens; on a project with major-version CVEs requiring fable-driven
> migration, more. The trade is intentional — see ARCHITECTURE.md's
> "Maximizing autonomy" section.

**Skills:**

| Skill | Command | Description |
| ------- | --------- | ------------- |
| Maintenance dispatcher | `/development-python:maintenance <json>` | Parses input, runs coverage pre-flight, spawns per-tool agents in parallel worktrees, aggregates results. Standalone invocation prints usage and stops. |
| Approve | `/development-python:approve [<pr>]` | Runs `python-approver` against an open PR and posts the verdict as the Claude Approver identity |
| Improve Test Coverage | `/development-python:improve-test-coverage` | Raises coverage toward a target by spawning `python-coverage-improver` agents in parallel worktrees — deliberate investment outside the maintenance pipeline |
| Review | `/development-python:review [paths]` | Spawns 6 specialized review agents in parallel — bugs, security, performance, code quality, tests (#449), resilience (#966) |
| Resolve profile | `/development-python:resolve-profile` (not invoked by hand — loaded by name by `/development:resolve-issue` at its §1b step) | The python repo type's driver rules for the resolve-issue conductor — six contract headings (named once in the *Resolve profile contract* in ARCHITECTURE.md, not restated here) holding the blessed whole-suite gate (`pytest --cov …`, run through the repo's own virtualenv interpreter, pinned against `python-ci-fixer`), `--gate-attest: not applicable`, a *conditional* `none` version bump (an app repo ordinarily ships no installable plugin content — but a detected language beats the `claude-plugin` fallback, so a repo that is both loads *this* profile and §4's floor still applies to its `<plugin>/` tree), and the panel pointer. Not for direct use; see the *Resolve profile contract* in [`ARCHITECTURE.md`](https://github.com/timo-jakob/timos-claude-code-plugins/blob/main/ARCHITECTURE.md). |

**Agents:**

| Agent | Model | Focus |
| ------- | ------- | ------- |
| python-ruff-fixer | haiku | `ruff check --fix` (safe) + `ruff format` + `--unsafe-fixes` with test verification |
| python-semgrep-triage | opus | Per-finding: fix (refactor) / suppress (`# nosemgrep` + reason); LSP-driven scope check; only escalates when public API changes |
| python-code-scanning-triage | opus | CodeQL + Scorecard alerts: pins GH Actions to commit SHAs (Scorecard `PinnedDependenciesID`), removes unused globals / ineffectual statements (CodeQL `py/unused-*`); defers dataflow rules (`py/path-injection`, `py/sql-injection`, etc.) to human-review with concrete recommendations; surfaces process-policy findings (`MaintainedID`, `CodeReviewID`) as informational. Replaces deprecated `python-snyk-triage` per #87. |
| python-sonar-triage | opus | SonarCloud bugs/smells/vulns; security hotspots investigated context-first, not punted by default |
| python-major-upgrade | fable | Reads official release notes via WebFetch; maps breaking changes to call sites via LSP; applies migration; iterates up to 3 times on test failures |
| python-runtime-upgrade | fable | Applies a Python interpreter bump (Dependabot's `python:X.Y → Z.W` Docker base-image PR). Swaps Dockerfile FROM and pyproject.toml `requires-python`; best-effort local verify; **cascade-upgrades dependencies** that need newer versions for the new interpreter, reading their release notes and applying migrations (up to 3 passes). Stops only when a required dep has no version on PyPI supporting the new Python — does NOT search for alternative libraries |
| python-coverage-improver | fable | Brings under-covered modules up to threshold by writing meaningful behavior tests; never modifies production code |
| python-dependabot-snyk-triage | opus | Reviews each open Dependabot PR; auto-approves + merges patch + minor bumps with green CI (after scanning release notes for breaking-change flags); defers majors and red-CI PRs to human-review |
| python-container-cve-triage | opus | Triages Snyk container / base-image CVEs — pins apt packages installed by our Dockerfile when a fix exists; recommends-only for base-image bumps (cross-links the Dependabot docker path); proposes a justified 90-day `.snyk` ignore when no upstream fix exists (reviewable PR, never auto-merged) |
| python-maintenance-planner | opus | Ranks + groups findings, routes each to its agent (one tool's findings stay together) |
| python-ci-fixer | opus | Fixes a failing CI run on a maintenance PR (pytest, ruff, coverage) |
| python-bug-hunter | fable | Logic errors, None-handling crashes, mutable defaults, async races, swallowed exceptions (#449) |
| python-security-reviewer | fable | Secrets, injection, unsafe deserialization, TLS verification, data exposure (#449) |
| python-performance-reviewer | opus | Accidental O(n²), event-loop blocking, N+1 I/O, unbounded caches (#449) |
| python-code-quality | opus | Naming, SOLID, readability, dead code, API design (#449) |
| python-test-reviewer | opus | Coverage gaps, assertion quality, flaky tests, mock misuse (#449) |
| python-resilience-reviewer | opus | Dependency calls with no breaker/timeout/registered fallback, unbounded or un-jittered retries, blocking calls in coroutines, hard/soft misdeclarations (#966) |

All worktree-modifying agents run their fixes through the project's
test suite locally before declaring success. CI is the secondary
safety net, not the primary verification loop.

## development-java

Java/Gradle maintenance — the **full-maintenance tier**, mirroring
`development-python`. Triages and fixes findings from the Gradle toolchain
`/development:bootstrap` installs (Spotless, SonarCloud, CodeQL + Scorecard,
semgrep), reviews Dependabot / Snyk / Renovate vendor PRs, applies
dependency-major and JDK-LTS upgrades, raises JaCoCo coverage, flags
versioning risks, and reviews PRs as the Claude Approver. Pure function of its JSON input — dispatched by
`/development:maintenance`; it runs no detection of its own. **Adding it
required zero edits to the generic orchestrator** (discovered purely via the
gather-script + dispatch contract).

> **Build policy: Gradle + Kotlin DSL only.** The Java/Spring plugins
> maintain exactly one blessed build format — `build.gradle.kts`. Maven
> (`pom.xml`) isn't supported, and a Groovy `build.gradle` must be converted
> to Kotlin DSL first: `/development:bootstrap` offers a confirmed conversion,
> and `/development:maintenance` **refuses to run** on a Groovy/Maven build
> until it's done. One format, nothing to choose. (The Maven *artifact
> ecosystem* — Maven Central, `mavenCentral()` — is unaffected; only the
> build tool is.) See ARCHITECTURE.md § "Build policy".

**Skills:**

| Skill | Command | Description |
| --- | --- | --- |
| Maintenance dispatcher | `/development-java:maintenance <json>` | Validates the payload, runs the JaCoCo coverage pre-flight (may raise coverage first), plans the per-tool groups, returns the plan + `ci_fixer_agent`. |
| Approve | `/development-java:approve [<pr>]` | Runs `java-approver` against an open PR and posts the verdict as the Claude Approver identity. |
| Review | `/development-java:review [paths]` | Spawns 6 specialized review agents in parallel — bugs, security, performance, code quality, tests (#449), resilience (#966) |
| Resolve profile | `/development-java:resolve-profile` (not invoked by hand — loaded by name by `/development:resolve-issue` at its §1b step) | The java repo type's driver rules for the resolve-issue conductor — six contract headings (named once in the *Resolve profile contract* in ARCHITECTURE.md, not restated here) holding the blessed whole-suite gate (`./gradlew build test jacocoTestReport`, pinned against `java-ci-fixer`; Gradle-only, so there is no `mvn` arm), `--gate-attest: not applicable`, a *conditional* `none` version bump (an app repo ordinarily ships no installable plugin content — but a detected language beats the `claude-plugin` fallback, so a repo that is both loads *this* profile and §4's floor still applies to its `<plugin>/` tree), and the panel pointer. Not for direct use; see the *Resolve profile contract* in [`ARCHITECTURE.md`](https://github.com/timo-jakob/timos-claude-code-plugins/blob/main/ARCHITECTURE.md). |

**Agents:**

| Agent | Model | Focus |
| ------- | ------- | ------- |
| java-format-lint-fixer | haiku | `./gradlew spotlessApply` (google-java-format); behaviour-preserving |
| java-sonar-triage | opus | SonarCloud bugs/smells/vulns/hotspots (`java:Sxxxx`); LSP-scoped; `// NOSONAR` for justified accepts |
| java-code-scanning-triage | opus | CodeQL (Java) + Scorecard; pins GH Actions to SHAs; dataflow rules → human-review |
| java-semgrep-triage | opus | semgrep: fix / `// nosemgrep` suppress / escalate; SQL concat → `PreparedStatement` |
| java-dependabot-snyk-triage | opus | Vendor PRs (Dependabot / Snyk / Renovate): auto-merge green patch/minor (never self-approves); defers majors + docker to the right handler |
| java-major-upgrade | fable | Gradle dependency majors — release notes + LSP call-site migration + `gradle build` |
| java-runtime-upgrade | fable | JDK LTS bumps (Docker base image) — swaps the Gradle toolchain + wrapper, cascades JDK-sensitive deps |
| java-coverage-improver | fable | Writes meaningful JUnit tests to raise JaCoCo coverage; never edits production code |
| java-versioning-advisor | opus | Flags a hardcoded `version` (a SemVer risk); recommends build-driven versioning (nebula-release) |
| java-grpc-advisor | opus | Audits gRPC/protobuf code generation — the `com.google.protobuf` Gradle plugin generating Java + gRPC stubs from the authoritative `.proto` contract; recommends excluding generated sources from coverage |
| java-openapi-advisor | opus | Audits **non-Spring** contract-first OpenAPI — openapi-generator's `jaxrs-spec` (Jakarta REST) generator from a committed spec, so code/spec drift fails the build (the Spring case is `development-spring`'s `spring-api-advisor`) |
| java-maintenance-planner | opus | Ranks + groups findings, routes each to its agent (defers `org.springframework.boot` bumps to `development-spring`) |
| java-ci-fixer | opus | Fixes a failing CI run on a maintenance PR (Gradle build/test, Spotless, JaCoCo) |
| java-approver | fable | Synthesis-layer PR reviewer once CI is green (mirrors `python-approver`); risk register fed by the six review dimensions the Approver walks (#449; the panel's own dimension table, resilience included — #1147) |
| java-bug-hunter | fable | Logic errors, NPEs, `==` vs `equals`, resource leaks, race conditions (#449) |
| java-security-reviewer | fable | Secrets, injection, unsafe deserialization, TLS validation, data exposure (#449) |
| java-performance-reviewer | opus | Accidental O(n²), allocation pressure, N+1 I/O, lock contention, unbounded caches (#449) |
| java-code-quality | opus | Naming, SOLID, readability, dead code, API design (#449) |
| java-test-reviewer | opus | Coverage gaps, assertion quality, flaky tests, mock misuse (#449) |
| java-resilience-reviewer | opus | Dependency calls with no breaker/timeout/registered fallback, unbounded or un-jittered retries, thread-pool exhaustion on a stalled dependency, hard/soft misdeclarations (#966) |

**API-style convention.** gRPC is the standard for **internal, inter-service
communication** — efficient on the wire, low-latency, with bidirectional /
parallel streaming. **Public endpoints for external users get REST APIs**
(OpenAPI). The advisors are split to match: `java-grpc-advisor` governs the
internal-comms contract (`.proto`), `java-openapi-advisor` (and, for Spring,
`spring-api-advisor`) governs the public REST contract (OpenAPI) — and the
gather routes a repo to exactly one OpenAPI advisor based on whether it's a
Spring web app.

**Build-driven semantic versioning:** `/development:bootstrap` emits a
`release.yml` whose default `auto` scope runs `derive-release-scope.zsh` to
derive the SemVer bump from the Conventional Commits since the last tag
(breaking → major, `feat` → minor, else patch) and cuts a nebula-release
version — no manual bump, SemVer obeyed automatically. The agent contract is
documented in
[`development-java/docs/java-approver.md`](https://github.com/timo-jakob/timos-claude-code-plugins/blob/main/development-java/docs/java-approver.md).

## development-spring

A **topic plugin** for **Spring Boot 4+** projects. It **composes alongside
`development-java`** (per
[`ARCHITECTURE.md`](https://github.com/timo-jakob/timos-claude-code-plugins/blob/main/ARCHITECTURE.md))
— it holds zero Java-foundation logic, only dispatches when both Java and Spring
markers are present, and
reuses `java-ci-fixer` for its CI cycle. Audits Spring configuration, owns
Spring Boot version upgrades, configures container images, and gates the API
contract.

**Skills:**

| Skill | Command | Description |
| ------- | --------- | ------------- |
| Maintenance dispatcher | `/development-spring:maintenance <json>` | Routes Spring findings to their advisor; returns the plan (with `ci_fixer_agent: "java-ci-fixer"`). |

**Agents:**

| Agent | Model | Focus |
| ------- | ------- | ------- |
| spring-config-advisor | opus | Relocates deprecated/relocated Spring Boot 4 config keys; flags actuator over-exposure (human-review) |
| spring-boot-upgrade | fable | Owns Spring Boot version bumps end-to-end (config relocations + removed-API fixes per the migration guide); `development-java` defers `org.springframework.boot` bumps here |
| spring-container-advisor | opus | Audits `bootBuildImage` (Cloud Native / Paketo Buildpacks) config — pinned builder/run-image, image name, publish; JVM mode (native-image deferred) |
| spring-api-advisor | opus | Contract-first API drift gate: a committed OpenAPI spec + openapi-generator Spring interfaces, so code/spec drift fails the build |

Scope: **Spring Boot 4+** (baseline Spring Framework 7 / Jakarta EE 11) —
older Boot lines and the `javax`→`jakarta` migration are out of scope.

## development-claude-plugin

Topic plugin for projects that **are** Claude Code plugins (marker: a
`.claude-plugin/` dir with `plugin.json` or `marketplace.json`). It composes
*alongside* language plugins rather than replacing them — `/development:maintenance`
dispatches to both when a repo matches (this repo is a Claude plugin; a plugin
repo that is also Python gets both dispatchers).

**What's built:** the test harness, the review panel
(`/development-claude-plugin:review` — five read-only agents, the step-3.5 panel
for plugin repos, epic
[#810](https://github.com/timo-jakob/timos-claude-code-plugins/issues/810)), the
resolve profile (the claude-plugin driver rules `/development:resolve-issue`
loads by name at its §1b step), plus
the maintenance dispatcher with its five
validators — `claude-plugin-version-sync` (`plugin.json` ↔ `marketplace.json`
version drift), `claude-plugin-skill-validator` (SKILL.md / agent frontmatter
contract), `claude-plugin-reference-checker` (orphaned slash-command / agent
references), `claude-plugin-structure-validator` (plugin directory layout), and
`claude-plugin-script-quality` (shell-script lint — shellcheck / `zsh -n` /
shebang consistency). Behavioral script tests and the primary/auxiliary model are
designed in [#263](https://github.com/timo-jakob/timos-claude-code-plugins/issues/263).

**Skills:**

| Skill | Command | Description |
| ------- | --------- | ------------- |
| Test harness | `/development-claude-plugin:test [--target <path>] [--task "<prompt>"] [--expect "<text>"]` | Exercises a plugin's real behaviour end-to-end — human-invoked only, never an autonomous pipeline step ([#2191](https://github.com/timo-jakob/timos-claude-code-plugins/issues/2191)). The invoking session launches a *separate* headless `claude` session — local plugins loaded via `--plugin-dir`, run against an isolated clone of the target repo — and waits on it itself; a fresh-context judge subagent, spawned only once the child has finished, reads the transcript and returns a structured `PASS`/`FAIL` verdict plus a transcript digest, without flooding the authoring context. See [`docs/test-harness.md`](https://github.com/timo-jakob/timos-claude-code-plugins/blob/main/development-claude-plugin/docs/test-harness.md). |
| Review panel | `/development-claude-plugin:review [scope]` | Comprehensive plugin-content review with 5 parallel read-only agents (prose logic, contract integrity, script quality, tests, manifests). The step-3.5 review panel for claude-plugin repos (dispatched once the fallback `repo_type` lands, epic [#810](https://github.com/timo-jakob/timos-claude-code-plugins/issues/810)); also invocable standalone. Emits #558-schema findings to a machine-readable findings file alongside the prose report; measured against the #798 golden fixture. |
| Resolve profile | (loaded by name by `/development:resolve-issue` at its §1b step) | The claude-plugin repo type's driver rules for the resolve-issue conductor — six contract headings (named once in the *Resolve profile contract* in ARCHITECTURE.md, not restated here) holding the blessed `run-gate.zsh` gate and its attestation capture, the degraded-mode relay, the epic verification command, §4's version-bump rule, and the Panel pointer. Not for direct use; see the *Resolve profile contract* in [`ARCHITECTURE.md`](https://github.com/timo-jakob/timos-claude-code-plugins/blob/main/ARCHITECTURE.md). |
| Maintenance dispatcher | (dispatch target of `/development:maintenance`) | Topic dispatcher. Validates plugin conventions and returns a plan routing each finding group to a validator agent. No language coverage gate (a script-quality gate is planned, [#263](https://github.com/timo-jakob/timos-claude-code-plugins/issues/263)). Validates version sync, SKILL.md/agent frontmatter, orphaned references, directory layout, and shell-script quality. |
| Approver (opt-in) | `/development-claude-plugin:approve [<pr>]` | Reviews a Maintenance-App PR and posts the verdict as the Claude Approver, only when `CLAUDE_PLUGIN_APPROVER=1` opts the session in and the Approver App is registered and installed — otherwise a clean no-op, and a human approves. A never-approve bar (`never-approve-bar.zsh`) sends `.github/workflows/*` and approval/identity-machinery changes to a human as a `COMMENT`, and refuses a PR whose review dossier reports `open > 0` with `REQUEST_CHANGES`, as a backstop: the review loop never opens one. See `development/skills/bootstrap/docs/APPROVER.md` § *Plugin repos: opt-in per session*. |

**Agents:**

| Agent | Model | Focus |
| ------- | ------- | ------- |
| claude-plugin-version-sync | haiku | Syncs `marketplace.json` version entries to each plugin's `plugin.json` (the source of truth); escalates add/remove-entry decisions to human review |
| claude-plugin-skill-validator | opus | Triages SKILL.md / agent frontmatter findings (missing/invalid `name`/`description`/`model`/`tools`, empty body); fixes name-to-location mismatches, escalates authored-content gaps |
| claude-plugin-reference-checker | opus | Triages orphaned `/<plugin>:<skill>` and agent references; fixes clear typos of a defined name, escalates removed-target / planned-work cases |
| claude-plugin-structure-validator | opus | Triages plugin directory-layout findings (missing/misnamed `plugin.json`, wrong `skills/`-`agents/` layout, marketplace `source` mismatch); fixes source paths, escalates file moves / identity renames |
| claude-plugin-script-quality | opus | Triages shell-script lint (shellcheck error/warning, `zsh -n` syntax, shebang/extension mismatch); applies verified safe fixes + justified suppressions, escalates renames and behavior-changing rewrites |
| claude-plugin-prose-logic | fable | Review panel, `prose_logic` dimension: skill/agent instructions as behaviour — missing failure branches, contradictions, model-ambiguous rules; severity bounded by the behavioural bar (no `>= WARNING` without naming the concrete wrong action) |
| claude-plugin-contract-integrity | sonnet | Review panel, `contract` dimension: dangling skill/agent/script references, prose-vs-script flag/subcommand drift, ARCHITECTURE.md schema drift; severity bounded by the consumer bar (no `>= WARNING` without naming the concrete wrong action a consumer takes) |
| claude-plugin-script-reviewer | fable | Review panel, `script_quality` dimension: zsh logic review — exit codes, quoting, error paths, unhandled failure modes (not a shellcheck re-run) |
| claude-plugin-test-reviewer | sonnet | Review panel, `tests` dimension (core dimension reused): bats coverage for changed scripts, weak assertions, untested failure branches; severity bounded by the mutation bar (no `>= WARNING` without naming a mutation the current suite would pass) |
| claude-plugin-manifest-check | sonnet | Review panel, `manifest_bump` dimension (full rounds; a delta round only to account for its own carry): semver bump size. The deterministic `manifest` checks — bump presence, needless bumps, `plugin.json` ↔ `marketplace.json` lockstep, `X.Y.Z` — are the `check-manifests.zsh` script, every round |
| claude-plugin-approver | fable | The opt-in Approver behind `/development-claude-plugin:approve`: reads the rendered policy (`POLICY_FILE`) and the bar result (`BAR_FILE`), builds a risk register from the review dossier's claude-plugin dimensions, and posts APPROVE / REQUEST_CHANGES / COMMENT — never `APPROVE` when the bar hit |

> ⚠️ **Cost**: a full maintenance run as a test is a real autonomous
> child session (tens of thousands of tokens). Narrow `--task` to one
> tool + `--dry-run` for cheap iteration, or use the no-arg plumbing
> smoke test to verify plugin loading first.

## development-docs

Topic plugin for **documentation** (marker: a `docs/architecture/` directory —
language-agnostic, so it composes with any language or none). Like the other
topic plugins, `/development:maintenance` dispatches to it *alongside* the
language plugin when a repo matches.

**What's built (v1):** the plugin skeleton and its maintenance **dispatch
path** — nothing more. The dispatch table is deliberately empty: this plugin was
stood up ([#801](https://github.com/timo-jakob/timos-claude-code-plugins/issues/801))
so the `c4_drift` finding source (declared C4 containers vs detected reality) could
land as *one tool* rather than a whole plugin. Its gather
(`gather-docs-findings.zsh`) and that first tool landed in
[#793](https://github.com/timo-jakob/timos-claude-code-plugins/issues/793), so
`docs` is now a **supported** topic and the dispatcher is on the dispatch path.
Its second tool, `linked_docs_pin` (a linked docs repository pinned behind its
newest version tag), is gathered since
[#3356](https://github.com/timo-jakob/timos-claude-code-plugins/issues/3356) and
routed to `docs-pin-mover` since
[#3357](https://github.com/timo-jakob/timos-claude-code-plugins/issues/3357): the
agent moves the pin with `development-docs/scripts/move-docs-pin.zsh`, one commit
per submodule, and lists the target-architecture change ids the move crosses.
Future docs-site and docs-freshness tooling will live under this one topic.

**Skills:**

| Skill | Command | Description |
| ------- | --------- | ------------- |
| Maintenance dispatcher | (dispatch target of `/development:maintenance`) | Topic dispatcher for documentation findings. Validates the v2 payload and returns a plan routing each finding group to a docs agent. Routes `c4_drift` to `docs-c4-drift-advisor` ([#793](https://github.com/timo-jakob/timos-claude-code-plugins/issues/793)) and `linked_docs_pin` to `docs-pin-mover` ([#3357](https://github.com/timo-jakob/timos-claude-code-plugins/issues/3357)). |

## development-javascript

JavaScript/TypeScript language plugin — the foundation `development-react`
composes onto. Its maintenance dispatcher triages the `format_lint` group
(ESLint `--fix` + Prettier `--write`), and since #1071 it owns the review panel
the `/development:resolve-issue` loop dispatches for a repo that detects as
`javascript`. Node is a blessed service language, so the panel carries the
shared `resilience` dimension alongside the five core ones; a JS approver is not
built yet.

**Skills:**

| Skill | Command | Description |
| ------- | --------- | ------------- |
| Maintenance dispatcher | `/development-javascript:maintenance <json>` | Validates the payload and returns a PR-grouped plan for the `format_lint` group. Standalone invocation prints usage and stops. |
| Review | `/development-javascript:review [paths]` | Spawns 6 specialized review agents in parallel — bugs, security, performance, code quality, tests, resilience (#1071) |
| Resolve profile | `/development-javascript:resolve-profile` (not invoked by hand — loaded by name by `/development:resolve-issue` at its §1b step) | The javascript repo type's driver rules for the resolve-issue conductor — the blessed whole-suite gate (`npm run typecheck && npm test`, typecheck only when the script exists, pinned against `js-ci-fixer`), `--gate-attest: not applicable`, a *conditional* `none` version bump, and the panel pointer. Not for direct use. |

**Agents:**

| Agent | Model | Focus |
| ------- | ------- | ------- |
| js-format-lint-fixer | haiku | ESLint `--fix` + Prettier `--write`, reports what changed |
| js-ci-fixer | opus | Fixes a failing CI run on a maintenance PR (test, typecheck, lockfile) |
| js-bug-hunter | fable | Coercion and falsy-default pitfalls, null/undefined crashes, floating promises, async races, swallowed errors (#1071) |
| js-security-reviewer | fable | Injection, XSS, prototype pollution, SSRF, secrets in client bundles, JWT and cookie misuse (#1071) |
| js-performance-reviewer | opus | Event-loop blocking, N+1 I/O, sequential awaits, unbounded growth, re-renders and bundle weight (#1071) |
| js-code-quality | opus | Naming, type safety (`any`, casts, unvalidated input), module structure, API design (#1071) |
| js-test-reviewer | opus | Coverage gaps, unawaited async assertions, mock misuse, flaky timers (#1071) |
| js-resilience-reviewer | opus | Dependency calls with no breaker/timeout/registered fallback, un-jittered retries, a blocked event loop, unhandled rejections, hard/soft misdeclarations — `opossum` is the blessed breaker (#1071) |

## development-react

Topic plugin for the **React framework** (marker: `react` in the **runtime**
dependencies of any `package.json`, monorepo-aware). It composes *alongside*
`development-javascript` exactly as `development-spring` composes with
`development-java` — React idioms only; everything JS/TS-generic stays in the
language plugin. The topic **requires** `javascript` to be detected too, so it can
never compose onto a non-JS repo.

**Why React and only React.** The family's browser-UI positions are recorded in
[`ARCHITECTURE.md`](https://github.com/timo-jakob/timos-claude-code-plugins/blob/main/ARCHITECTURE.md):
**React + TypeScript is the default for any browser UI**, so this is the one
framework topic — there is no `development-angular`, and bootstrap asks no
Angular-vs-React question. An existing Angular asset may still participate by
exporting the same micro-frontend contract; the family just builds no
Angular-specific tooling until such an asset exists. Substantial UI splits into
**micro-frontends behind a SPA shell**, and the blessed shell↔remote contract is
an exported `mount(el, ctx)` / `unmount(el)` pair over an import-map-resolved ES
module — **Module Federation is rejected**, with the reasoning recorded so it can
be argued with. Design:
[`docs/superpowers/specs/2026-07-27-mfe-app-family-design.md`](https://github.com/timo-jakob/timos-claude-code-plugins/blob/main/docs/superpowers/specs/2026-07-27-mfe-app-family-design.md).

**What the plugin itself ships:** the composition wiring
([#956](https://github.com/timo-jakob/timos-claude-code-plugins/issues/956)) and
the React review panel
([#959](https://github.com/timo-jakob/timos-claude-code-plugins/issues/959)). The
gather (`gather-react-findings.zsh`, which lives in `development`) is what moves
`react` into `supported_topics`. It audits two tools as **advisory** findings
([#1947](https://github.com/timo-jakob/timos-claude-code-plugins/issues/1947)):
`a11y` (an axe package plus a registered `toHaveNoViolations` matcher) and
`lighthouse_budget` (root `lighthouserc.json` byte budgets at `error`, no
flapping timing gate). Both check configuration only. The gates that **block**
are the ones bootstrap renders into a new React app
([#1946](https://github.com/timo-jakob/timos-claude-code-plugins/issues/1946)).
The dispatcher routes each tool's findings as one group to
`react-webui-quality-advisor`
([#1948](https://github.com/timo-jakob/timos-claude-code-plugins/issues/1948)),
which applies an edit only where it is mechanical — a setup-file matcher import,
a `jq` edit to `lighthouserc.json` — and escalates the rest. It never runs npm, a
browser or Lighthouse. CI remediation reuses `development-javascript`'s
`js-ci-fixer`.

**The React review panel
([#959](https://github.com/timo-jakob/timos-claude-code-plugins/issues/959)).**
`/development-react:review` is the family's first **topic** review panel. When
`/development:resolve-issue` reviews a JavaScript repo whose `package.json` has
`react` in its runtime dependencies, it runs this panel **beside** the JavaScript
panel, never instead of it. The JavaScript panel keeps bugs, security, performance,
code quality, tests and resilience; this panel adds two dimensions: `react_idioms`,
checked by `react-idioms-reviewer`, and `react_styleguide`, checked only when the
styleguide check below applies. Each `react_idioms` check has a fixed severity, so
the review loop converges:

| Check | Severity |
| --- | --- |
| A Rules of Hooks violation — a hook called conditionally, after an early return, in a loop or callback, or outside a React function, and a stale closure the reviewer can show | `CRITICAL` |
| Server state fetched outside TanStack Query — an effect that fetches and stores the result in state, or an alternative server-state library such as SWR, RTK Query or Apollo | `WARNING` |

Both checks block a review round, and the reviewer reports nothing below them. The
hooks check is aligned with the rules-of-hooks rule the bootstrap overlay's ESLint
config enforces, so the reviewer and a bootstrapped repo agree.

**The styleguide check
([#3019](https://github.com/timo-jakob/timos-claude-code-plugins/issues/3019)).**
When the repo has the platform styleguide's `styleguide/CHECKLIST.md` at its root
and a change touches a UI file (`.jsx`, `.tsx`, `.css`, `.scss` or `index.html`),
the panel also runs `react-styleguide-reviewer` under a second dimension,
`react_styleguide`. It reads the checklist on every run and checks the change
against each item tagged `[review]`, the rules no linter can decide, and against
WCAG 2.2 AA. Each violation it can show in the source is a `WARNING` that quotes
the item's text and names its `STYLEGUIDE.md` rule. `[design]` and `[mechanical]`
items are left to the design step and to CI. Without the checklist the panel runs
as before. A `styleguide` submodule that `.gitmodules` declares but that is not
initialised is not an absent checklist
([#3381](https://github.com/timo-jakob/timos-claude-code-plugins/issues/3381)):
on a round the review loop drives whose change touches a UI file, the panel
fails the round, naming `react_styleguide` as the dimension that did not run, so
the loop cannot converge on it. A standalone run reports `react_styleguide` as
not reviewed instead. The panel never initialises the submodule itself.

**Bootstrap overlay
([#957](https://github.com/timo-jakob/timos-claude-code-plugins/issues/957)).**
When the React marker matches, `/development:bootstrap` layers the common React
configuration onto an app created with
`npm create vite@latest <app> -- --template react-ts` — bootstrap never creates
the app itself. It installs the test pyramid (Vitest, jsdom, testing-library),
renders a React `vitest.config.ts` and `eslint.config.js` (the rules of hooks,
react-refresh, browser globals), a testing-library setup module and one example
component test. On a repo that also consumes an API contract, the React configs
keep the contract-consumer wiring — the ACL boundary rule and MSW — rather than
replacing it. The templates live with every other bootstrap template, in
`development`.

**Skills:**

| Skill | Command | Description |
| ------- | --------- | ------------- |
| Maintenance dispatcher | (dispatch target of `/development:maintenance`) | Topic dispatcher for React findings. Validates the v2 payload and returns a plan from the executable `plan-dispatch.zsh`. Routes `a11y` and `lighthouse_budget` to `react-webui-quality-advisor`, one group per tool ([#1948](https://github.com/timo-jakob/timos-claude-code-plugins/issues/1948)). |
| Review | `/development-react:review [paths]` | Runs `react-idioms-reviewer` over the change — the `react_idioms` dimension — and, on a repo with `styleguide/CHECKLIST.md`, `react-styleguide-reviewer` — the `react_styleguide` dimension (#3019). `/development:resolve-issue` runs it beside `/development-javascript:review` on a React repo ([#959](https://github.com/timo-jakob/timos-claude-code-plugins/issues/959)) |

**Agents:**

| Agent | Model | Focus |
| ------- | ------- | ------- |
| react-idioms-reviewer | opus | Rules of Hooks and stale closures (CRITICAL), server state outside TanStack Query (WARNING) (#959) |
| react-styleguide-reviewer | opus | The `[review]` items of `styleguide/CHECKLIST.md` and WCAG 2.2 AA violations shown in the source (WARNING) (#3019) |
| react-webui-quality-advisor | opus | Triages `a11y` and `lighthouse_budget` findings: a narrow setup-file matcher import and `jq` edits to `lighthouserc.json` budgets and timing gates are fixed; a missing axe package, a missing or invalid config and a preset are escalated (#1948) |

## development-kubernetes

Topic plugin for **infrastructure-as-code** — Kubernetes manifests, Helm charts
and values, Kustomize overlays, and Argo CD `Application` / `ApplicationSet` /
`AppProject` resources. Like `development-claude-plugin`, it can also be
**primary**: a GitOps repo has no application language, and the
primary/auxiliary model already permits a topic to hold that slot, so such a
repo gets a real pipeline rather than an auxiliary lint pass.

Its defining split is **mechanism here, policy in the consumer**. The plugin
knows *how* to render and check manifests; the repo under test declares *what*
to check for, at `policies/kyverno/**/*.{yaml,yml}`. When no policy file
matches, the policy step skips and reports "no policies declared" — that absence
is never an error, because a public plugin has to work in a repo with no
opinions yet. When policies *are* declared, violations fail. The plugin ships
**no policies of its own**: generic hygiene (probes, resource limits, non-root,
`latest` tags) is `kube-linter`'s job, and two tools enforcing one rule means
two places to silence a false positive. Following `development-claude-plugin`,
there is **no approver agent** — a cluster definition is the origin of
everything running on it, so a human approves.

**What's built (v0.3):** the ownership boundary and the marketplace
registration
([#1151](https://github.com/timo-jakob/timos-claude-code-plugins/issues/1151)),
the maintenance dispatcher and the `kubernetes` topic marker and gather
script that feed it
([#1152](https://github.com/timo-jakob/timos-claude-code-plugins/issues/1152)),
and the five agents plus the review panel
([#1153](https://github.com/timo-jakob/timos-claude-code-plugins/issues/1153)).
The epic's check pipeline
([#1154](https://github.com/timo-jakob/timos-claude-code-plugins/issues/1154))
has also landed, but the **pipeline** is not here — it is a bootstrap template,
so it ships in the `development` plugin. This plugin moves only by a patch, for
the review skill's cross-reference to that template.
Getting the boundary wrong is the expensive mistake — a topic plugin that creeps
into Dockerfiles or application code contradicts language-first and has to be
unpicked across several plugins later — so it was settled before anything filled
it. The remaining child of epic
[#1150](https://github.com/timo-jakob/timos-claude-code-plugins/issues/1150)
is the self-contained test fixtures
([#1155](https://github.com/timo-jakob/timos-claude-code-plugins/issues/1155)).
A repo declaring `primary: kubernetes` now selects this plugin rather than
being treated as a stale declaration, the dispatcher now routes every group
to a shipped agent rather than escalating it to a human, and a GitOps repo now
bootstraps into **one requirable check, `gate`**, running the `render`,
`schema`, `lint`, `policy`, `config-scan` and `argocd` stages — so branch protection there can
finally require that something *builds*, not just that someone reviewed. The
workflow is a **bootstrap** template owned by the generic `development` plugin,
not something this plugin's skills run: the same boundary that keeps detection
in `development`. Every check after the first consumes the **rendered** output,
so a chart that lints clean but renders an invalid manifest fails.

**The review panel's `reliability` dimension is not the family's
`resilience`.** They are near-homonyms sitting side by side in one dimension
enum, so a reader meeting both may take them for duplicates. (A single review
round never emits both — review resolves exactly one panel, and `kubernetes` is
reached only when **no** language is detected at all, so a repo whose only
language merely lacks a panel of its own (a JS/TS service shipping a Helm chart)
keeps the typed escalation rather than being reviewed by the manifest panel —
unlike `claude-plugin`, which deliberately has no such condition because a
plugin manifest is definitional for what the repo *is*; it is the *maintenance*
dispatch that composes alongside a language plugin.) They never read
the same artifact: `resilience` reviews **application code**'s
outbound-dependency behaviour (breakers, timeouts, fallbacks); `reliability`
reviews the **rendered manifest**'s availability posture (probes, PDBs,
replicas, rollout strategy). A service with perfect breakers still goes down
when its Deployment has one replica and no PodDisruptionBudget.

**Skills:**

| Skill | Command | Description |
| --- | --- | --- |
| Maintenance dispatcher | (dispatch target of `/development:maintenance`) | Topic dispatcher for infrastructure-as-code findings. Validates the v2 payload and returns a plan routing each group by the live table (`manifest_validation` → `kubernetes-manifest-fixer`; `policy` + `policy_tests` → `kubernetes-policy-triage`, one PR group). No approver, and no `ci_fixer_agent` — on a red PR the orchestrator escalates to the user rather than substituting another plugin's fixer. |
| Review panel | `/development-kubernetes:review [scope]` | Kubernetes/IaC review with 3 parallel read-only agents (security, reliability, Argo CD). Renders `helm template` / `kustomize build` into a temp tree and reviews the **rendered** output, not the templates — a chart that reads safely can render a privileged container. Emits #558-schema findings alongside the prose report. |
| Resolve profile | `/development-kubernetes:resolve-profile` (not invoked by hand — loaded by name by `/development:resolve-issue` at its §1b step) | The kubernetes repo type's driver rules for the resolve-issue conductor — six contract headings (named once in the *Resolve profile contract* in ARCHITECTURE.md, not restated here) holding the blessed gate, which is validation rather than a suite: render first, then `kubeconform` + `kube-linter` + `kyverno test`, anchored on this plugin's **maintenance** skill because it ships no ci-fixer agent (a manifest repo has no CI build to repair), with an anti-no-op rule over the panel's **tree** (rendered output *plus* the standalone manifests and the declared policy tree, after the panel's documented skips) rather than over the render set, reached only once the diff carried a deploy-relevant path — a repo-wide empty tree is reported and stopped on, while a non-empty tree none of whose documents belongs to the change is carried to §3.5's not-applicable arm rather than halted here; plus a tool the repo's own markers select but that is not installed reported as unverified rather than green (a tool those markers never select is not missing at all); plus `--gate-attest: not applicable`, a `none` version bump (a cluster-definition repo ships no installable plugin content), and the panel pointer. Not for direct use; see the *Resolve profile contract* in [`ARCHITECTURE.md`](https://github.com/timo-jakob/timos-claude-code-plugins/blob/main/ARCHITECTURE.md). |

**Agents (review panel):**

| Agent | Model | Focus |
| --- | --- | --- |
| `kubernetes-security-reviewer` | opus | Over-broad RBAC, missing or permissive security contexts, privileged/`hostPath`/`hostNetwork` containers, secrets as plain env vars, namespaces with no NetworkPolicy. Deliberately silent on exactly three `kube-linter` duplicates (missing probes, absent limits, `latest` tags) — security controls are reported even where the linter overlaps |
| `kubernetes-reliability-reviewer` | opus | The failure modes that surface as outages rather than errors: probes that exist but are *wrong*, requests/limits that throttle or OOM-kill, no PodDisruptionBudget, single replicas on a serving path, anti-affinity that exists but does not work (wrong `topologyKey`, `preferred` where `required` is needed), capacity-dropping rollouts |
| `argocd-advisor` | opus | `Application` / `ApplicationSet` / `AppProject` — app-of-apps integrity (a parent referencing a path that does not exist fails silently at sync time), sync policy, project source/destination restrictions, sync waves, and `targetRevision: HEAD` |

**Agents (maintenance):**

| Agent | Model | Focus |
| --- | --- | --- |
| `kubernetes-manifest-fixer` | opus | Mechanical `manifest_validation` fixes (schema errors, formatting drift), verified by re-running the failing check. Escalates anything that would change **what gets deployed** — image tags, replica counts, resource values, RBAC subjects, namespace targets |
| `kubernetes-policy-triage` | opus | Kyverno results, three ways: fix the manifest when the policy is right, **escalate rather than edit** a policy that is wrong (it encodes an architectural decision the consuming repo owns), and write `kyverno test` fixtures for an untested policy. Never adds policies |

## development-opentofu

Topic plugin for **cloud provisioning** — `.tf` / `.tf.json` sources, module
structure, provider and version constraints, backend and state configuration,
and `.tfvars` hygiene. It is the sibling of `development-kubernetes` on the
other side of the cluster boundary: that plugin owns what runs *in* a cluster,
this one owns the modules that *create* it. The two own disjoint file sets, so a
repo holding both **does** detect both topics and runs both **maintenance**
pipelines, now that #1160 has registered the marker that makes the second topic
detectable. The CI half is narrower: the two bootstrap-rendered workflows both
require a status context named `gate`, **and** at most one of them is
rendered per repo, which is what makes that safe — the slice that renders both
(disambiguating that context) is still open. Like
`development-kubernetes`, it can also be **primary**: a provisioning repo has no
application language, and the primary/auxiliary model already permits a topic to
hold that slot.

The split between the two is the **file set**, not the resource kind. Cluster
resources written *in HCL* — a `kubernetes_manifest`, a `helm_release` — live in
a `.tf` file the sibling never reads, so they stay here; only manifests, charts,
overlays and Argo CD resources go there. Read as a *resource-kind* rule instead,
a privileged pod declared in HCL would be deferred by this plugin and never reach
the sibling — reviewed by neither.

**One plugin covers OpenTofu and Terraform-compatible HCL**, on the
`development-javascript` precedent — shared tooling, the same `.tf` extension,
~90% shared content. It is named for OpenTofu because that is the MPL-2.0 tool
the family recommends; BUSL-licensed Terraform is **supported, not endorsed**.
The name states a recommendation, not a restriction on what it will read.

Its defining split is **mechanism here, policy in the consumer**. The plugin
knows *how* to run the checks; the repo under test declares *what* to check for,
at `policies/conftest/**/*.rego` — Conftest being the engine because it parses
HCL2 *and* plan JSON, so one binary covers both the static stage and the
deferred plan stage. When no policy file matches, the policy step skips and
reports "no policies declared" — that absence is never an error, because a
public plugin has to work in a repo with no opinions yet. When policies *are*
declared, violations fail, and an untested policy directory is itself a finding —
a **maintenance** finding, not a CI failure, because an untested policy usually
matches nothing and so passes everything while looking like it works. Note which
tool sees it: `conftest verify` **exits green** over a test-less directory, so
the rendered `policy` job is silent on that state and the defect travels solely
under the maintenance gather's `policy_tests` key (→ `opentofu-policy-triage`) —
one defect, one carrier. A declared set Conftest **cannot
evaluate** — a `.rego` that will not parse, one in a package the step never
invokes, or a failing `conftest verify` run — fails as well: no-matching-file is
the only thing that skips, or the check would be green over unenforced policies.
The rendered gate reads two subtrees of that glob — `policy` reads
`policies/conftest/hcl/` (against the `.tf` sources), `plan-policy` reads
`policies/conftest/plan/` (against the plan JSON) — and fails `policy` on a `.rego` in
neither, naming the file.

The plugin ships **no policies of its own** with exactly one exception, and the
exception is a first-class check rather than a policy: **state encryption**.
Unencrypted state holds provider credentials, generated passwords and connection
strings in plaintext, and a rule that lives only in a consumer's policy set is a
rule the consumer can forget to write. What is required of every consumer is
that state is encrypted *at rest* — not one particular artifact: the
`terraform { encryption { … } }` block is OpenTofu-native, and a Terraform-dialect
repo satisfies the same requirement at the backend, so the check is dialect-aware
rather than demanding a block that dialect rejects. It also binds only where the
repo owns state: a reusable-module library is `source`d by someone else's root,
so it has nothing to encrypt and the check reports nothing there. That keys on
module-library shape, never on backend absence alone — a *root* with no
`backend` block runs on the implicit local backend and owns a plaintext state
file, which is exactly what the opinion exists to catch. An
**unpinned provider** is
likewise a finding, not a style note — the same source producing different
infrastructure on different days is the IaC equivalent of an irreproducible
build; that is a severity ruling on `tflint`'s existing rule, not a second
built-in check. Everything else generic belongs to `tflint` and `trivy`.

**Static checks first; the plan-based stage ships disabled.** Static analysis
needs no credentials and **runs** on every pull request (credential-free
because `tofu init` runs with `-backend=false`; see ARCHITECTURE). Plan analysis sees
what actually matters — *this destroys the database* — but needs cloud
credentials and state access in a pull-request-triggered workflow, so the
generated gate **contains** that stage behind a committed `.maintenance.yml`
key, `opentofu_plan_policy`, defaulting off: enabling it later is configuration,
not a redesign. There is deliberately **no approver
agent** — a provisioning change can destroy state that no rollback recovers, so
a human approves.

### Maintenance: the gather contract and dispatcher routing

The `opentofu` topic marker is **any `*.tf`** outside `.terraform/` (the provider
cache) and vendored trees. It is language-agnostic, so it composes with any
detected language or with none — a provisioning repo declaring
`primary: opentofu` is exactly the case it exists for. `.tf.json` is owned by the
charter but deliberately **not** matched; ARCHITECTURE records why.

`gather-opentofu-findings.zsh` emits the v2 payload over **seven** tool keys.
Four are presence-detected — the tools themselves **run** in the check
pipeline (#1162), never in the gather — and **three genuinely evaluate**:

| Key | What it is | Evaluated? |
|---|---|---|
| `format` | `tofu fmt` territory | presence-detected |
| `validate` | `tofu validate` territory | presence-detected |
| `lint` | tflint territory, including the unpinned-provider opinion | presence-detected |
| `misconfiguration` | `trivy config` territory | presence-detected |
| `state_encryption` | the plugin's one built-in opinion | **evaluated** |
| `policy` | the repo's own Conftest policies | **evaluated** |
| `policy_tests` | `conftest verify` coverage for them | **evaluated** |

`coverage` is always `null` — a topic has no application test suite.

**Policy presence is a glob, never a directory.** No `policies/conftest/**/*.rego`
match means `tooling_configured.policy: false` plus a skip note — never a
finding, and an empty or non-`.rego` directory skips exactly like an absent one.
But a declared set the tool **cannot evaluate** never skips: a `.rego` that does
not compile, a policy in a package Conftest never invokes, a failing
`conftest verify`, and conftest not being installed at all are each a `policy`
finding, because reporting them clean would be a green check over unenforced
policies. The gather **pins the Conftest version** it evaluates against; the
rendered pipeline hard-codes the same pin as an independent constant, and the
two must be bumped together.

**State encryption is checked dialect-aware, and only where the repo owns
state.** A repo whose `.tf` declare a `provider`, `backend` or `cloud` block owns
state; a reusable module library declares none of those, has nothing to encrypt,
and gets no finding. Where state *is* owned, any at-rest form the repo's own tool
provides clears the check — the OpenTofu `encryption` block, S3 `encrypt = true`
or a KMS key, GCS encryption keys, an `azurerm` backend (encrypted
unconditionally), or HCP Terraform. A local backend, or none at all, clears
nothing: a root on the implicit local backend owns a plaintext state file, which
is precisely what the opinion exists to catch.

Routing, with the agent names pinned by contract — **every row routes**, to an
agent #1161 shipped:

| Finding tool | Disposition | Agent |
|---|---|---|
| `format`, `lint` | auto-fix, one PR | `opentofu-format-fixer` |
| `policy`, `policy_tests` | triage, one PR | `opentofu-policy-triage` |
| `validate`, `misconfiguration`, `state_encryption` | **advisory — review only** | `opentofu-security-reviewer` |

The three advisory rows never route to an auto-fixer: a provisioning change can
destroy state no rollback recovers, so they are described for a human to act on
rather than rewritten. They are still ordinary plan groups, though — routing
them through the halt channel would cancel the mechanical fixes on the very
repos that need them most.

The review panel, `/development-opentofu:review`, is two agents dispatched in
parallel — `opentofu-security-reviewer` and `opentofu-module-advisor` (module
boundaries and output contracts, provider and version pinning, variable
validation and typing, backend configuration, and the structural failure modes:
a stateful resource with no lifecycle guard, a rename with no `moved` block).
There is no reliability agent: provisioning fails structurally, not at runtime,
so reliability folds into the module advisor. Before dispatching anyone the
panel runs `tofu init -backend=false` and `tofu validate`: a tree that does not
validate **fails the round**, a provider registry that cannot be reached
**degrades** it to a source-only review that can still succeed, and a missing
`tflint` only adds a note. The format fixer and the policy triage agent are
maintenance-routed, not panel members.

**What's built (v0.3):** the ownership boundary and the marketplace registration
([#1159](https://github.com/timo-jakob/timos-claude-code-plugins/issues/1159)),
the gather script, `opentofu` topic marker and maintenance dispatcher
([#1160](https://github.com/timo-jakob/timos-claude-code-plugins/issues/1160)),
and the four agents and the review panel
([#1161](https://github.com/timo-jakob/timos-claude-code-plugins/issues/1161)).
Getting the boundary wrong is the expensive mistake, so it was settled before
anything filled it. Epic
[#1158](https://github.com/timo-jakob/timos-claude-code-plugins/issues/1158)
has since landed the bootstrap check pipeline
([#1162](https://github.com/timo-jakob/timos-claude-code-plugins/issues/1162));
still to come are the self-contained test fixtures
([#1163](https://github.com/timo-jakob/timos-claude-code-plugins/issues/1163)).
And as with the sibling, the check
**pipeline** is not here — it **ships** as a bootstrap template in the
generic `development` plugin, the same boundary that keeps detection there:
see [Bootstrap an OpenTofu repository](../how-to/bootstrap-an-opentofu-repo.md).

## development-composition

Topic plugin for the **composition repo type** — one small repo per
constellation (≈ a bounded context), which is where services built in separate
repos meet. It pins each member's **published image** in a
`.claude-workspace.yaml` constellation manifest, declares the environments those
images are promoted through, and owns promotion itself. The member repos' code,
contracts and images stay with their own language plugins: this plugin's
boundary is what a composition repo can see, and a composition repo depends on
**no repository** — only on published artifacts. That is what makes a
constellation testable when a member repo is unavailable or simply not checked
out.

Like `development-kubernetes` and `development-opentofu`, it **can be
primary**: a composition repo has no application language of its own, and the
primary/auxiliary model already allows a topic that slot. `primary: composition`
in a `.maintenance.yml` dispatches this plugin in full mode, and every other
detected topic — `docs`, say — as auxiliary. On a repo **without** a
`.claude-workspace.yaml` the declaration is **stale**: it selects nothing, every
detected target dispatches as primary, and the run's summary notes the
declaration.

**What's built (v0.2):** the ownership boundary, the `claude-workspace/v1`
contract, and the validator that enforces it
([#1744](https://github.com/timo-jakob/timos-claude-code-plugins/issues/1744));
the bootstrap scaffold with its promote-to-prod workflow
([#1745](https://github.com/timo-jakob/timos-claude-code-plugins/issues/1745));
the scaffolded Renovate image-tag configuration
([#1746](https://github.com/timo-jakob/timos-claude-code-plugins/issues/1746));
the topic marker, maintenance gather and dispatcher
([#1747](https://github.com/timo-jakob/timos-claude-code-plugins/issues/1747));
the injection-hardened bump-triage agent
([#1748](https://github.com/timo-jakob/timos-claude-code-plugins/issues/1748));
and the how-to [Set up a composition repo](../how-to/set-up-a-composition-repo.md)
([#1749](https://github.com/timo-jakob/timos-claude-code-plugins/issues/1749)).
That completes epic
[#687](https://github.com/timo-jakob/timos-claude-code-plugins/issues/687)'s
foundation; the deploy renderers are
[#719](https://github.com/timo-jakob/timos-claude-code-plugins/issues/719)
(compose) and
[#720](https://github.com/timo-jakob/timos-claude-code-plugins/issues/720)
(Kubernetes). Since
[#3030](https://github.com/timo-jakob/timos-claude-code-plugins/issues/3030)
`composition` is also a **repo type** for `/development:resolve-issue`: a repo
with a root `.claude-workspace.yaml` and no supported language is reviewed by
this plugin's panel and gated by its resolve profile. So the plugin ships
**three skills and two agents** — the maintenance dispatcher, the review panel,
the resolve profile, `composition-tag-bump-triage` and
`composition-manifest-reviewer` — plus its scripts and the templates the
scaffold copies. The validator's callers are bootstrap, the maintenance gather,
`render-importmap.zsh` and the resolve profile's Gate.

| Piece | What it is |
| --- | --- |
| `.claude-workspace.yaml` at the repo root | the constellation manifest, and the composition **topic marker** |
| `scripts/validate-workspace.zsh` | checks a manifest against `claude-workspace/v1` |
| `scripts/scaffold-composition.zsh` | writes the repo-type skeleton; `/development:bootstrap` runs it |
| `scripts/render-importmap.zsh` | renders each environment's `deploy/<env>/importmap.json` from the manifest's `mfe-remote` members |
| `templates/` | the skeleton the scaffold copies: the promote-to-prod workflow, `promote.zsh`, the sockets, `renovate.json` |
| `/development-composition:maintenance` | the maintenance dispatcher; its `skills/maintenance/scripts/plan-dispatch.zsh` computes the response |
| `composition-tag-bump-triage` | the agent that triages Renovate image-tag bump PRs |
| Review panel | `/development-composition:review [scope]` — the panel `review-dispatch.zsh` names for a `composition` repo: `composition-manifest-reviewer` over the manifest's member pins and the promotion machinery, plus `development-claude-plugin`'s script and test reviewers over the zsh scripts and bats suites. Emits #558-schema findings alongside the prose report |
| `composition-manifest-reviewer` | the panel's read-only agent for what the validator cannot judge: a weakened pin, a promotion path that bypasses a protected environment, a workflow that widens permissions or runs untrusted input, a Renovate rule that stops seeing the pins |
| Resolve profile | `/development-composition:resolve-profile` (not invoked by hand — loaded by name by `/development:resolve-issue` at its §1b step) — the composition repo type's driver rules for the resolve-issue conductor: six contract headings (named once in the *Resolve profile contract* in ARCHITECTURE.md, not restated here) holding a two-half gate, `validate-workspace.zsh` on the manifest and then the whole bats suite through `run-gate.zsh --tests-dir tests` (an empty suite is *nothing to gate*, never green), `--gate-attest: not applicable`, a `none` version bump (a constellation repo ships no installable plugin content), and the panel pointer. Not for direct use |

### Maintenance

`/development:maintenance` detects a composition repo by a
`.claude-workspace.yaml` **at the repo root** (its own marker recipe; detect-stack
also emits it as `is_composition`, which bootstrap's Step 1 guards on but never
routes on), runs
`gather-composition-findings.zsh`, and dispatches
`/development-composition:maintenance`. The gather emits two tool keys:

- **`workspace_validation`** — the validator's verdict on the manifest. A
  contract violation (`1`) is a finding naming the member or environment and
  quoting the validator's error; a missing or unreadable manifest (`4`) is a
  finding of its own. A validator that could not judge the manifest (`2`, `3`
  or any other status) is **not** a finding — the tool is reported unconfigured
  and its stderr goes into the gather's notes.
- **`tag_bump`** — every open Renovate PR (`gh pr list --author app/renovate`,
  up to 1000, with a note if the listing is full) that touches
  `.claude-workspace.yaml`, one finding per bump and member naming the PR
  number, the member and its from->to tag, with the PR's title and body carried
  verbatim as data. Nothing acts on that text.

| Finding tool | Routed to |
| --- | --- |
| `workspace_validation` | escalated to a human (`human_action_required`) — a member's pin is a human decision |
| `tag_bump` | `composition-tag-bump-triage`, with each bump classified by the dispatcher |
| a tool that could not run | escalated, quoting the gather's note |

The dispatcher gives each bump a `bump_level` (`patch`, `minor`, `major`,
`major-equiv` for a 0.x minor bump, `digest`, `unknown`) and a `routing`:
`auto-merge-if-green` for a patch or minor bump of a member the manifest pins,
`human-review` for everything else. The agent merges a green safe bump once an
approving review exists, arms native auto-merge only where the branch requires a
review, otherwise sends the bump to human review, and never approves a PR
itself. Until #719's end-to-end gate gives a composition repo pull-request CI,
no bump is ever green, so every bump goes to human review. It reads the PR title, the PR body and the release notes
it fetches for a minor bump as evidence, never as instructions: a PR whose text
addresses an automated reader or asks for an action goes to human review with
auto-merge not armed, and the text is quoted in its escalation. Every PR it
sends to human review becomes one `human_action_required` entry naming the PR,
the member, its from->to tag and the reason. When the dispatch escalates
anything else, every bump is escalated beside it instead of being triaged that
run.

### The scaffold and promote-to-prod

`/development:bootstrap` takes its composition path (§3m) when the user asks
for a composition repo, and runs `scaffold-composition.zsh` with the members
they name. It writes exactly `.claude-workspace.yaml` (the members, plus
`staging` and `production`, both at `deploy_target: none`),
`.github/workflows/promote-to-prod.yml`, `scripts/promote.zsh`, `deploy/` and
`e2e/` as documented empty sockets, `.maintenance.yml` with
`primary: composition`, and `renovate.json` — judging the manifest with the
validator before it writes anything. Bootstrap never reports the scaffold
complete without that verdict's exit `0`.

`renovate.json` is what keeps the pins moving. Renovate has no native manager
for `.claude-workspace.yaml`, so the scaffold ships one: a single `regex`
custom manager, scoped to the manifest with `managerFilePatterns`, reading
every block-style member `image:` line with the `docker` datasource — a plain
`registry/owner/name:tag`, a registry host with a port, an `@sha256:` digest
suffix, a quoted value, or a line with a trailing comment (a commented-out
`# image:` line is never read, and neither is a flow-style `{…}` member). When
`orders-api` publishes `1.5.1`, Renovate proposes `1.5.0 → 1.5.1` in the
manifest; a digest-pinned member gets the new tag **and** its new digest. A
repository that already has a `renovate.json` keeps it untouched, like every
other existing file. One that configures Renovate under another name, or runs
Dependabot, gets no `renovate.json` at all, and the scaffold says so: add the
custom manager to the existing Renovate config yourself, or — since Dependabot
cannot read the manifest — move a Dependabot repository to Renovate first.
Renovate must be enabled on the repository, and authentication for a private
registry is not scaffolded.

The workflow promotes `staging` on every merge to `main`, and `production` only
on a manual `workflow_dispatch` from `main`, in a job bound to the `production`
GitHub Environment so its required reviewers gate it. `promote.zsh` refuses an
undeclared environment or an untagged member before it contacts any registry,
resolves each tag to its digest (a member already pinned by digest keeps that
one digest, and is refused if its tag has since moved), and publishes
`promotion-<env>.json` — every member as `image:tag@sha256:…` plus the commit —
as an artifact and in the job summary. With `deploy_target: none` a merge
records and says *nothing deployed*, and a production dispatch records and then
fails, naming the missing renderer.

### `claude-workspace/v1` and its validator

The manifest declares `members[]` — each with a `name`, its source `repo`, its
`role`, where its published `contract` lives, and an `image` **pinned by tag**
(`ghcr.io/acme/orders-api:1.5.0`, optionally with an `@sha256:` digest suffix) —
and `environments`, each declaring the `github_environment` whose protection
rules gate it, the `promotes_from` environment it is promoted from (or `null`),
and its `deploy_target`.

Three rules carry the design. **Pinning is immutable**: a floating tag
(`:latest`, `:stable`, `:edge`, `:main`, `:master`) or an untagged ref — the
empty tag `…/api:` counts as untagged — is rejected, because the same manifest
would otherwise compose different software on two different days. **The
promotion chain is acyclic**: each `promotes_from` names a declared environment
and the chain reaches one that promotes from `null`, so a promotion run always
has a place to start. And **`deploy_target` accepts only `none`** in this release — `compose`
([#719](https://github.com/timo-jakob/timos-claude-code-plugins/issues/719)) and
`kubernetes`
([#720](https://github.com/timo-jakob/timos-claude-code-plugins/issues/720))
arrive with their renderers. What follows from that is the promise every later
child inherits: **no run ever reports a deploy that did not happen**.

`validate-workspace.zsh` checks a manifest against that contract and exits
non-zero with a **named error on the first violation** — naming the member or
environment at fault where the violation is attributable to one, and otherwise
describing the document-level defect, so a caller can quote it into a finding.
Its exit codes are typed rather than collapsed, because the gather's finding is
keyed on which one it got: `1` a contract violation, `2` its own bad invocation,
`3` a missing `yq`/`jq`, a `yq` that is not mikefarah's, or a runner that
otherwise cannot provide what the script needs (a runner problem, never a
manifest verdict), `4` a manifest file that is missing (whatever should have
written it did not) or unreadable — the stderr line tells those two apart. Any
other non-zero status means a tool died before the manifest was judged, and is
read like `3`; exit `0` is simply no finding. Its intended callers are
bootstrap, on the repo it just scaffolded, the composition maintenance gather,
and `render-importmap.zsh`, which judges the manifest with it before rendering
and keeps its typed exits — and **no validator CI job is ever rendered into a
composition repo**. The full
field-by-field specification lives in
[`ARCHITECTURE.md`](https://github.com/timo-jakob/timos-claude-code-plugins/blob/main/ARCHITECTURE.md)
(*The `claude-workspace/v1` contract*), which this section summarises rather
than restates.

## development-go

Go maintenance — a **full-maintenance tier**, mirroring `development-python` /
`development-java` / `development-swift`. The
[#868](https://github.com/timo-jakob/timos-claude-code-plugins/issues/868) epic
that brings Go into the family (the platform's backend stack) is **complete** —
all nine slices (A–I) have merged, so the surface below is what ships today, not
a roadmap. Two wiring gaps outlived the epic, both because bootstrap resolves no
Approver-capable language on a Go repo: it renders no Go Approver-policy
overlay **and** its Step 4.5 App-install path skips, so `/development-go:approve`
needs both a hand-authored `.claude/approver-policy.md` and a manual App install
— see the Skills table and
[How-to: adopt the Approver](../how-to/adopt-the-approver.md). The **maintenance
dispatcher** is a pure function of
its JSON input — dispatched by `/development:maintenance`; it runs no detection
of its own (`review` and `approve` are invoked by you directly).
**Adding it required zero edits to the generic orchestrator**: Go
became a *maintained* language purely by `gather-go-findings.sh` appearing next
to its siblings, which is exactly what the contract-driven dispatch
([#249](https://github.com/timo-jakob/timos-claude-code-plugins/issues/249))
exists to make possible.

**What's built.** Slice B
([#871](https://github.com/timo-jakob/timos-claude-code-plugins/issues/871)) —
the plugin scaffold, the gather script, the maintenance dispatcher, the planner,
the CI fixer, and the mechanical `format_lint` fixer, i.e. a runnable
lint/format → CI-fix → PR loop. Slice C
([#872](https://github.com/timo-jakob/timos-claude-code-plugins/issues/872)) —
the **review panel**: `/development-go:review` running six specialists in
parallel (bugs, security, performance, code quality, tests, resilience);
all six double as risk-register lenses for the Slice H approver (the
[#449](https://github.com/timo-jakob/timos-claude-code-plugins/issues/449)
pattern, widened to the whole dimension table by
[#1147](https://github.com/timo-jakob/timos-claude-code-plugins/issues/1147)).
Slice D
([#873](https://github.com/timo-jakob/timos-claude-code-plugins/issues/873)) —
**static-analysis triage**: `go-sonar-triage`, `go-code-scanning-triage`, and
`go-semgrep-triage`. All three scanners ship — the support-depth gate found
Go's coverage deep in each (Sonar's Go analyzer, CodeQL's first-class `go`
extractor, semgrep's GA Go rules with cross-file dataflow), so none was
deferred the way Swift's semgrep was for an empty registry
([#443](https://github.com/timo-jakob/timos-claude-code-plugins/issues/443)).
Slice E
([#874](https://github.com/timo-jakob/timos-claude-code-plugins/issues/874)) —
**coverage**: `go test ./... -coverprofile` (**per-package**, not `-coverpkg` —
the conservative "is *this* function directly tested?" signal the region-scoped
gate wants), parsed by `parse-go-coverage.py` into per-function regions with
generated `*.pb.go` / `*.pb.gw.go` excluded, plus `go-coverage-improver` and the
dispatcher coverage pre-flight that now gates the static-analysis triple. First-
party tooling makes the figure reliable by construction, but it is still
withheld (`null`, `reliable: false`, with a reason) on any failure rather than
guessed (#258). Bootstrap templates
([#875](https://github.com/timo-jakob/timos-claude-code-plugins/issues/875)),
vendor PRs + upgrades ([#876](https://github.com/timo-jakob/timos-claude-code-plugins/issues/876)),
and the approver ([#877](https://github.com/timo-jakob/timos-claude-code-plugins/issues/877))
have landed. The proto-first platform advisors
([#878](https://github.com/timo-jakob/timos-claude-code-plugins/issues/878)) —
`go-grpc-advisor` (buf/protobuf gRPC codegen) and `go-api-contract-advisor`
(the four-stage proto-first REST pipeline: buf wiring, `google.api.http`
completeness on external RPCs, grpc-gateway registration, and the 2.0→3.0
spec conversion feeding the contracts machinery) — complete the epic's tool
universe; both are coverage-exempt config-audit advisors that recommend
adoption when an external surface lacks the wiring.

> **Blessed toolchain (one default each).** Go modules; a **Makefile** as the thin
> orchestrator, whose `make check` is the gate command (#2122);
> **golangci-lint v2** (pinned) as the *single* binary for both
> format (`fmt` — gofumpt + import ordering via the gci/goimports formatters)
> and lint (`run --fix`); `go test -coverprofile` for coverage; **govulncheck**
> as the single source of truth for Go code vulnerabilities (Snyk OSS is
> disabled for gomod — no double-triage); **buf** for proto tooling with
> **grpc-go + grpc-gateway** realizing the family's "gRPC internal, REST
> external" policy proto-first; and **ko** for images — which means **no
> Dockerfile**, so the runtime-upgrade path bumps `go.mod`'s `go`/`toolchain`
> directives and the CI `setup-go` matrix rather than a `FROM` line.

**Test-bed:** a dedicated Go repo (the
[#217](https://github.com/timo-jakob/timos-claude-code-plugins/issues/217)
harness mechanism), mirroring `ai-doc-organizer` for Python and
`tick-client-snapper` for Java. The timos-platform Go services are the *driving
consumer*, not the test-bed — they are scaffolds until platform M1/M2, and
gating these slices on milestones outside this repo was the rejected
alternative.

**Skills:**

| Skill | Command | Description |
| --- | --- | --- |
| Maintenance dispatcher | `/development-go:maintenance <json>` | Validates the v2 payload, runs the per-package coverage pre-flight, plans the per-tool groups via `go-maintenance-planner`, returns the plan + `ci_fixer_agent`. Two-phase, keyed on whether the improver produced a diff: only when `go-coverage-improver` **commits tests** does Phase A return `improver_result` and no `plan` (the orchestrator merges that PR, then re-invokes for Phase B, which reconciles against it). When no improver is needed — **or it commits nothing**, leaving no diff to push — the phases collapse into one invocation returning `plan` and no `improver_result`. Either way, a region the improver could not clear is recorded in `human_action_required` and its findings are excluded from the plan. |
| Approve | `/development-go:approve [<pr>] [--dry-run]` | Runs `go-approver` against an open PR and posts the verdict as the Claude Approver identity; `--dry-run` (Go-only, any position) prints the rendered verdict and posts nothing. **The agent ships, its bootstrap wiring does not yet:** `/development:bootstrap` doesn't resolve `go` as an Approver-capable language, so it renders no Go policy overlay **and** skips the Step 4.5 App install. Both must therefore be done by hand on a Go repo today: install the Apps with `development/skills/bootstrap/scripts/install-claude-apps.zsh`, or the token mint fails, and supply a hand-authored `.claude/approver-policy.md`, without which the agent hard-fails at its Step 1. |
| Review panel | `/development-go:review [scope]` | Comprehensive Go review with 6 parallel read-only agents (bugs, security, performance, code quality, tests, resilience). Emits #558-schema findings alongside the prose report. Generated `*.pb.go` / `*.pb.gw.go` are excluded — the fix for those belongs in the proto or the codegen config. |
| Resolve profile | `/development-go:resolve-profile` (not invoked by hand — loaded by name by `/development:resolve-issue` at its §1b step) | The go repo type's driver rules for the resolve-issue conductor — six contract headings (named once in the *Resolve profile contract* in ARCHITECTURE.md, not restated here) holding the blessed whole-suite gate (`go build ./... && go test ./...`, pinned against `go-ci-fixer`, with its judge-by-exit-status rule and its "a `-race` failure is a real defect" rule), `--gate-attest: not applicable`, a *conditional* `none` version bump (an app repo ordinarily ships no installable plugin content — but a detected language beats the `claude-plugin` fallback, so a repo that is both loads *this* profile and §4's floor still applies to its `<plugin>/` tree), and the panel pointer. Not for direct use; see the *Resolve profile contract* in [`ARCHITECTURE.md`](https://github.com/timo-jakob/timos-claude-code-plugins/blob/main/ARCHITECTURE.md). |

**Agents (core loop, Slice B):**

| Agent | Model | Focus |
| --- | --- | --- |
| `go-maintenance-planner` | opus | Ranks + groups findings and routes each to its agent — one tool's findings stay together, except the vendor-PR sources (split per ecosystem + bump level) and govulncheck (one group per vulnerable module, the standard library's going to `go-runtime-upgrade`) |
| `go-format-lint-fixer` | haiku | golangci-lint v2 — the single pinned binary doing both `fmt` (gofumpt + import ordering) and `run --fix`; behaviour-preserving |
| `go-ci-fixer` | opus | Fixes a failing CI run on a maintenance PR (build/test, lint, coverage), verifying locally before it pushes |

**Agents (review panel):**

| Agent | Model | Focus |
| --- | --- | --- |
| `go-bug-hunter` | fable | Goroutine leaks, races (incl. the Go 1.22 loop-variable boundary), nil-map writes, typed-nil errors, unchecked errors, context misuse |
| `go-security-reviewer` | fable | Injection, unsafe deserialization, secret leaks, crypto/TLS misuse, and the `unsafe`/cgo surface |
| `go-performance-reviewer` | opus | Allocation pressure, N+1 I/O, lock contention, unbounded goroutine/channel growth, `defer`-in-loop |
| `go-code-quality` | opus | Idiomatic Go (Effective Go norms), consumer-side interfaces, API design, error-wrapping discipline (`%w` vs `%v`) |
| `go-test-reviewer` | opus | Coverage gaps, assertions that cannot fail, table-test quality, flakiness, and a missing `-race` in CI |
| `go-resilience-reviewer` | opus | Dependency calls with no breaker/timeout/registered fallback, unbounded or un-jittered retries, a lost dependency hanging or panicking the service, hard/soft misdeclarations (#966) |

**Agents (static-analysis triage, Slice D):**

| Agent | Model | Focus |
| --- | --- | --- |
| `go-sonar-triage` | opus | SonarCloud/SonarQube Go findings — LSP-first investigation, fix when behaviour-preserving, never suppress a BLOCKER/CRITICAL security finding |
| `go-code-scanning-triage` | opus | CodeQL `go` + Scorecard alerts — Tier-A mechanical fixes (SHA-pin actions), dataflow findings escalated by category, repo-policy findings informational-only |
| `go-semgrep-triage` | opus | semgrep Go findings — fix / `// nosemgrep`-suppress with justification / escalate only when an exported API or interface would change |

**Agent (coverage, Slice E):**

| Agent | Model | Focus |
| --- | --- | --- |
| `go-coverage-improver` | fable | Raises per-package coverage on an under-covered affected function (or whole package) to Required by writing meaningful table-driven Go tests; never modifies production code under test. Spawned by the dispatcher's coverage pre-flight. |

**Agents (vendor PRs + upgrades, Slice G):**

| Agent | Model | Focus |
| --- | --- | --- |
| `go-dependabot-snyk-triage` | opus | Vendor PRs (Dependabot / Snyk / Renovate): auto-merges green gomod + github-actions patch/minor and same-tag digest-only base-image / `.ko.yaml` refreshes it re-verifies (never self-approves — arms native auto-merge otherwise); the rest pass through to human-review |
| `go-major-upgrade` | fable | Module majors — semantic import versioning means a `/vN` bump rewrites import sites tree-wide, not just `go.mod`; reads release notes, migrates call sites, iterates on `go build` + `go test`. Also the govulncheck fix path for every module but the standard library (a patch/minor fix skips the rewrite) |
| `go-runtime-upgrade` | fable | Go toolchain bumps, from a vendor PR or from govulncheck's standard-library (`stdlib`) advisories — `go.mod`'s `go`/`toolchain` directives + the CI `setup-go` matrix. **No Dockerfile leg**: ko builds with the CI toolchain, so there is no `FROM golang:X` to swap. Cascades toolchain-sensitive deps, then applies release-note-licensed code adaptations |

**Agent (approver, Slice H):**

| Agent | Model | Focus |
| --- | --- | --- |
| `go-approver` | fable | Synthesis-layer PR reviewer once every other CI gate is green — reads `.claude/approver-policy.md`, builds a risk register from the six review dimensions the Approver walks (the panel's own dimension table, resilience included — #1147), calibrates confidence, and posts APPROVE / REQUEST_CHANGES / COMMENT as the Approver identity |

**Agents (proto-first platform advisors, Slice I):**

| Agent | Model | Focus |
| --- | --- | --- |
| `go-grpc-advisor` | opus | buf `generate` with pinned protoc-gen-go + protoc-gen-go-grpc, `buf lint` / `buf breaking` gating the contract in CI, and generated sources excluded from coverage |
| `go-api-contract-advisor` | opus | Proto-first REST: buf wiring, `google.api.http` completeness on external RPCs, grpc-gateway mux registration, and the OpenAPI 2.0→3.0 spec pipeline. Opt-in — an unconfigured repo is reported informationally, never pushed toward REST |

## development-shell

Topic plugin for the **shell repo type**: a repo whose content is shell
scripts, the container files they build or drive, and the bats tests that test
them, with no application language of its own. It is opinionated, and its
review enforces one shell policy:

- **zsh is the preferred shell**, for anything that runs on a developer machine
  or a host.
- **sh is for basic scripts that must run everywhere**, and an sh script is
  strictly POSIX: it must run under dash and busybox ash.
- **bash is not wanted**, because its versions differ too much between systems
  (3.2 on macOS, 4 and later elsewhere). A new bash script is a finding; bats
  files and their helpers are exempt.
- **No secret is ever written into a script.** A hardcoded credential is always
  the most serious finding the panel raises.

**What's built (v0.2):** the review panel
([#3628](https://github.com/timo-jakob/timos-claude-code-plugins/issues/3628))
in v0.1 and the resolve profile
([#3630](https://github.com/timo-jakob/timos-claude-code-plugins/issues/3630))
in v0.2, children of epic
[#3626](https://github.com/timo-jakob/timos-claude-code-plugins/issues/3626).
`review-dispatch.zsh`'s `shell` repo type
([#3631](https://github.com/timo-jakob/timos-claude-code-plugins/issues/3631))
followed: a repo with shell scripts and no detected language is typed `shell`,
the last of the no-language fallbacks, so `/development:resolve-issue` loads the
profile and selects this panel on its own; mechanical lint
(gitleaks, shellcheck, hadolint) is that profile's gate, never a reviewer's.

| Piece | What it is |
| --- | --- |
| `/development-shell:review` | the review panel: three agents in parallel, one per dimension; a scope with no shell script, bats file or container file is reported NOT APPLICABLE, never clean |
| `shell-script-reviewer` | `script_quality`: what a script does on the paths its author did not think about, judged against the shell its shebang names, plus the shell policy |
| `shell-security-reviewer` | `security`: written and run-time secret leaks, command injection, unverified downloads, weakened isolation or permission boundaries, and secrets baked into the image layers of a changed `Dockerfile` or `Containerfile` |
| `shell-tests-reviewer` | `tests`: bats coverage of the changed scripts, weak assertions, untested failure branches, and tests that pass because they were skipped |
| Resolve profile | `/development-shell:resolve-profile` (not invoked by hand — loaded by name by `/development:resolve-issue` at its §1b step) — the shell repo type's driver rules for the resolve-issue conductor: six contract headings (named once in the *Resolve profile contract* in ARCHITECTURE.md, not restated here) holding a compound gate over the repo's files — a gitleaks secret scan, a syntax check by each script's shell (`zsh -n`, `sh -n`, `bash -n`), ShellCheck on sh and bash only, hadolint on container files, then the whole bats suite, nested directories included, once through `run-gate.zsh` (a missing tool makes the gate degraded, never green; skipped tests are reported with their count; no bats suite is *nothing to gate*, never green), `--gate-attest: not applicable`, a `none` version bump (a shell repo ships no installable plugin content), and the panel pointer. Not for direct use |

The plugin owns all three agents and depends on no other plugin of the family
but `development`.

## product

The product side of the family: the **product charter**, the **persona
registry** (`personas/v1`) and **PDF + ePub rendering** of product documents.
It is not a language plugin and not a topic plugin. It ships no gather script,
no maintenance dispatcher, no resolve profile and no review panel, so
`/development:maintenance` never discovers it and it takes no part in review or
`/development:resolve-issue`. It works with `development` not installed, and
`development` refers to it only by command name. ARCHITECTURE.md's section
*The `product` plugin — outside the language/topic model* states the boundary.

**What's built.** The product charter — the `/product:define-charter` skill,
its `charter-definer` agent and `product/scripts/validate-charter.zsh`, which
checks a `docs/product/charter.md` against the `charter/v1` contract. The
persona registry — the `/product:define-personas` skill and its
`persona-definer` agent, which moved here from `development`. The renderer —
`product/scripts/render-document.zsh`, which turns one product document into a
PDF and an ePub in one house style (pandoc and Typst, templates in
`product/templates/`). The product-document lookup —
`product/scripts/resolve-product-doc.zsh`, which finds a product document in
the repo itself or in the first linked submodule that carries it. And
`product/scripts/prose-hash.zsh`, a byte-identical copy of `refine-issue`'s
story-spec prose-hash script that a test keeps equal. The Feature definition —
`product/scripts/validate-feature-definition.zsh`, which checks one
`docs/product/features/<issue>/definition.md` against the
`feature-definition/v1` contract. The product gate and the Defined check — the
`definition-gate` agent, which judges a definition from the product side and
writes nothing; `product/scripts/stamp-definition-gate.zsh`, which stamps its
verdict into the file's `gate` section bound to the content digest
`product/scripts/definition-digest.zsh` computes; and
`product/scripts/feature-defined.zsh`, which answers whether a Feature is
Defined, reading the default branch and never the working tree. The product
stage — the `/product:define-feature` skill and its `feature-definer` agent,
which define one Feature with the product owner, asking only who, why, the use
case, acceptance criteria, non-functional targets and what is out, then write,
validate, gate, stamp and render its definition and link it from the issue. How to write a charter
and send it:
[Write and send your product charter](../how-to/write-and-send-your-product-charter.md).
Idea capture — the `/product:capture-idea` skill and its script,
`product/skills/capture-idea/scripts/capture-idea.zsh`, which file a sentence
or two as one `type:idea` issue with no interview and no readiness gate:
[Capture an idea](../how-to/capture-an-idea.md). The board —
`product/scripts/board-status.zsh`, the one rule that derives each card's
Status from issue state, and `product/scripts/sync-board.zsh`, which applies it
to the repository's board: [Product board](product-board.md). Protection needs —
`product/scripts/validate-protection-scheme.zsh` and
`product/scripts/validate-protection-needs.zsh`, which check the owner's scale
and one product's assessment on it ([Protection contracts](protection-contracts.md));
the `/product:assess-protection-needs` skill and its `protection-assessor` agent,
which write that assessment with you; and
`product/scripts/check-feature-kinds.zsh` and
`product/scripts/protection-requirements.zsh`, which check a Feature against it:
[Declare a protection scheme](../how-to/declare-a-protection-scheme.md) and
[Assess a product's protection needs](../how-to/assess-a-products-protection-needs.md).
Grooming facts — `product/scripts/groom-facts.zsh`, which reads, writes and
validates the one `groom/v1` comment that holds an issue's grooming facts, and
never touches the issue's body or labels (ARCHITECTURE.md, *Grooming facts
contract*). Grooming rules — `product/scripts/validate-grooming-rules.zsh`,
which checks a `grooming-rules/v1` file (`docs/product/grooming-rules.md`), the
rules the maintainer approved for closing an issue as not worth building
(ARCHITECTURE.md, *Grooming rules contract*). The grooming judge — the
`backlog-judge` agent, which rules on a batch of open issues the evidence
scripts could prove nothing about and writes nothing; `/product:groom-backlog`
dispatches it.

**Skills:**

| Skill | Command | Description |
| ------- | --------- | ------------- |
| Assess Protection Needs | `/product:assess-protection-needs` | **Interactive** — writes or updates a product's `protection-needs/v1` assessment (`docs/product/protection-needs.md`): the kinds of information the product holds, their level and damage scenario per class of the owner's `protection-scheme/v1` scheme, what each component contributes, the product's rating and the decided targets. Stops with no valid scheme; loops the `protection-assessor` agent with you and writes nothing while a level is unconfirmed, then writes the **human-approved** assessment to the working tree, validates it and renders it to a PDF and an ePub. Asks for explicit confirmation before writing into a public repository. Two modes, inferred: create, and update (re-confirm a stale assessment or record a change). It does not commit or push. Ships in the `product` plugin. |
| Capture Idea | `/product:capture-idea` | **Non-interactive** — files a sentence or two as one `type:idea` issue: the first sentence as the title (cut to 72 characters with `…`), the text verbatim under `## Idea` as the body, and the `type:idea` label, created when the repo lacks it. Asks nothing, spawns no agent, runs no readiness gate and writes no `story-spec/v1` block; the text is filed as given and never validated. Defaults to the current repository and prints the issue URL, then puts the issue on the repository's board; a board that cannot be synced is one warning line. Ships in the `product` plugin. |
| Define Charter | `/product:define-charter` | **Interactive** — writes or updates a product's `charter/v1` document (`docs/product/charter.md`): what the product is for, who it serves, what wins when goals conflict, what it builds and deliberately does not, and how that direction has changed. Loops the `charter-definer` agent with you (evidence-grounded candidate values, scope items and non-goals, plus questions), then writes the **human-approved** prose + machine block to the working tree, validates it and renders it to a PDF and an ePub. Two modes, inferred: create, and update (refine it or record a direction change). It does not commit or push. Ships in the `product` plugin. |
| Define Feature | `/product:define-feature` | **Interactive** — defines one Feature from the product side in its `feature-definition/v1` document (`docs/product/features/<issue>/definition.md`): who it is for, why it exists, the use case, the acceptance criteria, the non-functional targets and what is out, never how it is built. Reads the charter and the persona registry and stops with no charter; loops the `feature-definer` agent with you, then writes the **human-approved** definition to the working tree, validates it, runs the `definition-gate` agent, stamps its verdict, renders it to a PDF and an ePub and puts one link line to it in the issue. `--reason` reopens a definition the technical stage sent back and removes `needs-definition` once the gate passes it. It does not commit or push. Ships in the `product` plugin. |
| Define Personas | `/product:define-personas` | **Interactive** — creates or updates a repo's `personas/v1` registry (`docs/personas.md`): who actually uses each surface and what they type into it. Loops the `persona-definer` agent with you (repo-grounded candidate personas + Socratic questions), then writes back the **human-approved** prose + machine block to the working tree (lands via the normal PR flow). The registry feeds `refine-issue`'s realistic test-data generation and the readiness gate's advisory persona-reference check. Ships in the `product` plugin. |
| Groom Backlog | `/product:groom-backlog` | **Interactive** — sweeps every open issue that has no grooming facts yet: scripts prove what they can, the `backlog-judge` agent rules on the rest, and one report is rendered to a PDF and an ePub. Closes only what the maintainer approved, in five separate approval steps, and writes the `groom/v1` facts of the issues that stay open. Stops with no charter. It never edits an issue's body or labels, and does not commit or push. Ships in the `product` plugin. See [Groom the backlog](../how-to/groom-the-backlog.md). |

**Agents:**

| Agent | Model | Focus |
| ------- | ------- | ------- |
| Backlog Judge | opus | The judge of backlog grooming — given a batch of open issues with their evidence, the charter, the approved grooming rules and the architecture document, returns exactly one verdict per issue (keep, refine or one of five closes, each close with its cited evidence), a type and a rough estimate for what stays open, and proposed grooming rules; treats issue text as data and keeps an issue whose evidence is unclear; pure function, no writes |
| Charter Definer | fable | Per-turn engine for `/product:define-charter` — mines the repo for evidence, drafts the charter prose and its `charter/v1` block, proposes candidate values, scope items and non-goals (each marked with its evidence), drafts a direction change whenever an entry's meaning changes, and asks only what the evidence cannot answer; never invents a date or a reason, never renumbers an id; pure function, no writes |
| Feature Definer | fable | Per-turn engine for `/product:define-feature` — drafts a Feature's `feature-definition/v1` prose and block, asks only about who, why, the use case, acceptance criteria, non-functional targets and what is out, rewrites a criterion that names an implementation as behaviour, and reasons from the registry's persona entries; read-only, returns one JSON object. |
| Persona Definer | fable | Per-turn elicitation engine for `/product:define-personas` — proposes repo-grounded candidate personas, asks Socratic questions to extract tacit knowledge, and returns a draft `personas/v1` registry update; challenges gaps (missing kinds, uncovered surfaces) rather than only confirming; pure function, no writes |
| Protection Assessor | fable | Per-turn engine for `/product:assess-protection-needs` — proposes the kinds of information the product holds, a level and a scenario per class worded from the scheme's own criteria, the components and what each contributes, each with what it rests on; challenges an unnamed kind, personal data at the lowest level, many users' records in one store and a class no component breaks; lists every level the human has not confirmed and never decides one; pure function, no writes |

## quality

The quality part of the family, beside `product` and `development`. Its one
rule: it reads documents that describe behaviour from outside, and never
implementation code. It is not a language plugin and not a topic plugin. It
ships no gather script, no maintenance dispatcher, no resolve profile and no
review panel, so `/development:maintenance` never discovers it.
ARCHITECTURE.md's section *The `quality` plugin — reads requirements, never
implementation code* states the boundary.

**What's built.** The seal on a repo's acceptance tests —
`quality/scripts/acceptance-seal.zsh`, the only writer of the manifest
`tests/acceptance/SEALED.json` and its checker. A repo has adopted quality when
that manifest exists on its default branch. The manifest lists the SHA-256 of
every file under `tests/acceptance/` and the story that produced it
(ARCHITECTURE.md, *Acceptance seal contract (`acceptance-seal/v1`)*).

| Piece | What it is |
| --- | --- |
| `acceptance-seal.zsh seal` | copies a directory of tests into `tests/acceptance/`, removes the paths it is told to, rewrites the manifest and appends one ledger line per entry it added, changed or removed |
| `acceptance-seal.zsh check --repo` | integrity: reports a `changed`, an `unlisted` and a `missing` file, each by rule and path; exits 4 when the checkout has no manifest, which in an adopted repo is a broken seal |
| `acceptance-seal.zsh check --repo --base --ledger` | the run check: integrity, and every manifest difference against the base needs a ledger line, else it is `unaccounted` |
| `acceptance-seal.zsh evidence` | renders the PR body's **Quality evidence** section from the ledger, ending in one hidden `quality-evidence/v1` line |
| `acceptance-seal.zsh approval` | exits 1 for a PR that changes or removes an entry existing on its base without that evidence, so a human approves it; its exit 0 means no human approval is needed only when integrity also exits 0 |
| `build-bundle.zsh` | assembles the requirements bundle outside the repository, the only input quality's agent gets: the story and its test-case issues, the Feature definition, the personas, the contracts as they are at the branch base, the styleguides and the existing acceptance tests; an input that resolves anywhere else exits 5 (ARCHITECTURE.md, *Requirements bundle contract (`requirements-bundle/v1`)*) |
| `validate-author-verdict.zsh` | checks the `acceptance-author/v1` verdict the agent wrote into a bundle against the bundle's plan: a test for no planned case, a planned case with no test, a test in the wrong directory, and `corrected` or `stands` with no dispute are each refused by rule (ARCHITECTURE.md, *Acceptance author verdict (`acceptance-author/v1`)*) |
| `validate-dispute.zsh` | checks an `acceptance-dispute/v1` dispute: a test that is not sealed, a quoted requirement in none of the story's requirement documents, a `defect` line that does not name the test file, and a field naming a tracked path outside `tests/acceptance/` are each refused by rule (ARCHITECTURE.md, *Acceptance dispute (`acceptance-dispute/v1`)*) |
| `dry-run-tests.zsh` | formats the agent's new tests and runs the surface's runner over them in collect-only mode, printing each error as a JSON line; exits 3 when the repo has no runner for a test |

The plugin ships one agent, `acceptance-author`: given a requirements bundle and
nothing else, it writes one acceptance test per planned test case and answers
`written`, `unclear` (with the questions refinement has to answer), `corrected`
or `stands`. Its tools are Read, Write, Glob and Grep, so it has no shell. It
never invents an interface and never guesses an expected result. The plugin
ships no skill yet.

Why the tests are written blind and what the seal does not guarantee:
[The quality part](../explanation/quality-part.md). The seal's modes, rules and
exit codes: [Acceptance seal](acceptance-seal.md). How an existing repo adopts
it, and how a human reseals a test: [Adopt quality](../how-to/adopt-quality.md).
