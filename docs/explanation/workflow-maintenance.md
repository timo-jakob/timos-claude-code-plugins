# How maintenance works

`/development:maintenance` is the entry point for *"fix everything you safely can on this project"*. It gathers what the
toolchain reports — scanner findings, dependency and vendor PRs, coverage — hands each language and topic its findings,
and works through the resulting plan **one PR at a time**: open, get CI green, get it approved, merge, sync, next.

It is split into three layers so that no layer hardcodes another's knowledge:

- the **orchestrator** (`development:maintenance`) owns detection, gathering, every git and GitHub action, and the PR
  cycle;
- a **dispatcher** per language or topic (`development-<target>:maintenance`) is a pure function of its findings: it
  validates them, runs a coverage pre-flight and returns a plan;
- **work agents** do one group of fixes each, in their own worktree.

The colour key for the diagrams is on [How the plugins work](how-the-plugins-work.md).

![maintenance end to end: gather findings, dispatch, then one PR per group through CI and approval](diagrams/maintenance.svg)

## From findings to a plan {#maintenance-from-findings-to-a-plan}

1. **Flags.** `--dry-run`, `--tool=<name>` or `--concern=security|dependencies|bugs|codequality` to narrow the run,
   `--batch=N` to cap the number of PRs, `--no-merge`, `--resume` to pick up an interrupted run from its
   checkpoint, and `--scheduled` for a run nobody watches ([Unattended runs](#maintenance-unattended-runs)).
2. **Phase 1 — detect.** `detect-stack.sh` finds the languages and markers. The `primary:` key in `.maintenance.yml`
   decides which stack gets the full pipeline; the rest are *auxiliary* and get lint-level fixes only.
3. **Phase 2 — discover targets.** A language is supported when a `gather-<lang>-findings` script exists for it. A
   topic — `claude-plugin`, `spring`, `docs`, `react`, `kubernetes`, `opentofu`, `composition` — is in play when its
   marker is present. Nothing is hardcoded: adding a gather script adds a language.
4. **Phase 2.5 — Approver feedback.** Open bot PRs on which the Approver requested changes are fixed first, by the
   agents its findings name. Bot PRs that have become conflicting are noted for the PR cycle.
5. **Phase 3 — gather findings.** Per target: a state pre-flight, then the gather script — formatters and linters,
   SonarCloud, Semgrep, CodeQL and Scorecard alerts, container scans, Dependabot, Renovate and Snyk PRs, and coverage,
   measured as part of the gather.
6. **Phase 4 — build one v2 payload per target:** the findings, the coverage, the policy (90% coverage threshold, a
   *high* severity gate) and the base branch. With `--dry-run` the payloads are printed and the run stops.
7. **Phase 6 — dispatch.** Each payload goes, unchanged, to `development-<target>:maintenance`. A dispatcher answers
   in one of three ways:
   - a **plan** — go to the PR cycle;
   - an **improver result** — coverage had to be raised first; that PR runs as *Stage 0*, and the target is
     dispatched again. Under `--no-merge` there is no Stage 0: the improver's branch stays local, the target is
     not planned, and the summary names the branch whose merge it waits on;
   - **human action required** — that target stops; the others continue.

### Inside a dispatcher {#maintenance-inside-a-dispatcher}

A dispatcher never edits code and never opens a PR. It runs the **coverage pre-flight**: a refactor finding needs the
enclosing function covered to 80%, and a major dependency upgrade needs the whole project at 90%, before either is
allowed to land. Below the bar, it spawns the coverage improver in a worktree and returns at once. Above it, the
**planner** ranks the findings by severity, file churn and closeness to entry points, and groups them — one group per
tool and agent, so each PR has a single purpose. Topic dispatchers work the same way and add their groups to the same
queue.

## The PR cycle {#maintenance-the-pr-cycle}

Groups run strictly one after another, so every PR branches off a `main` that already holds the previous one.

### The concern order {#maintenance-the-concern-order}

A full run, attended or not, works the plan in one fixed order between concerns:

1. **security** — vulnerabilities: Snyk, code scanning, Semgrep, container scans, `govulncheck`;
2. **dependencies** — Dependabot and Renovate updates;
3. **bugs** — open bug issues a code owner filed, each analysed into a bug spec that a code owner then confirms;
4. **code quality** — SonarCloud, linters and formatters;
5. **topic-plugin checks** — plugin validation, docs drift, manifest and policy checks.

An open vulnerability is the costliest thing to leave open, and a dependency update is often the vulnerability fix
itself and goes stale fastest. A bug is a known defect with someone waiting for its fix. Code quality and the topic
checks have no deadline. So a run that is cut short by time has spent itself on what matters most.
The coverage pre-flight still runs ahead of everything.

The order is between concerns only. Inside a concern each planner's ranking still decides, and the concern's
worktree groups run before its vendor-PR groups, which act on standing PRs that every merge would otherwise re-stale.
One script, `concern-of.zsh`, says which tool belongs to which concern; `--concern` reads the same mapping.

### The budget and the cutoff {#maintenance-the-budget-and-the-cutoff}

Once the queue is in concern order, and before `--batch=N`, the run applies its budget. One script,
`apply-run-budget.zsh`, decides it, and every group it does not start is recorded as deferred, with why:

- **A cap per concern**, counted in planner groups, one PR each: security 5, dependencies 5, bugs 5,
  code quality 10, topic-plugin checks 10. A run you type is held only to the bugs cap, since each bug fix is a whole
  `resolve-issue` run that can take hours. A scheduled run is held to every cap.
- **The open-queue cap**, under `--scheduled` only: with 5 Maintenance App PRs open and not approved, the run starts
  no group that would open another. An analysis, which opens no PR, still runs.
- **The cutoff**, under `--scheduled` only: the end of the Mac's working window. It is checked again before each
  group starts, because the clock moves; a group already under way, its CI and approval included, always finishes.

A repository changes the caps and the queue cap in the `budget:` block of `.maintenance.yml`. Unattended work is
cheap to start and costly to review, so the budget keeps a night from opening PRs faster than they can be approved;
the concern order then decides what the budget is spent on first.

### The bugs concern — analysis, confirmation, fix {#maintenance-the-bugs-concern}

The bugs concern works the repository's open issues labelled `type:bug` or `bug`, and never fixes one straight from its report.
A bug moves through two runs with a human between them:

1. **Analysis.** The `bug-analyst` agent reproduces the report against the current code and the repository's own
   specifications, and the run appends a bug spec to the issue: what is observed, with a test that fails today; what
   is expected, and which story, spec, charter clause or position says so; the verdict; and when it counts as fixed.
   It writes to the issue only, and changes no code.
2. **Confirmation.** A code owner applies the `confirmed` label. The run reads from the issue's history that a code
   owner applied it. Only the spec as the analysis wrote it can be confirmed: a spec whose text was edited is analysed
   again and replaced by the next run that reaches it, whether or not it carries the label. Any other edit to the
   issue body after the label voids the confirmation until the label is removed and applied again. A spec that is
   never confirmed is never fixed.
3. **Fix.** A later run hands the confirmed bug to `/development:resolve-issue`, which writes the falsifying test
   first, records it failing on the current code and passing with the fix, and opens a PR with that evidence. A test
   that already passes before the fix means the spec does not reproduce, and nothing is fixed.

Only a bug filed by a code owner is analysed; anyone else's is listed as needing a code owner to re-file it, and its
text is never handed to an agent. A run you type follows the same rules: the confirmation, not the absence of a human
at the keyboard, is what makes a bug fixable.

**Why two steps.** A bug report states what someone saw, not what the product should do. A "bug" that is really
intended behaviour, a feature request or a change request, once "fixed", moves the product against its own concept.
So the analysis names the specification the current behaviour breaks, and where none says it is wrong, the verdict
is *not a bug*: the run proposes a reclassification and stops. A code owner then checks that judgement before any
code changes, and the falsifying test proves the fix fixes the defect the spec describes. The split also keeps
analysis, which writes only to an issue, safe to run every night.

### One group, one PR {#maintenance-one-group-one-pr}

1. **Run the work agent** in its own worktree: a mechanical fixer (formatting, lint), a triage agent (Sonar, Semgrep,
   code scanning, container CVEs), an upgrade agent (a major dependency, a runtime, Spring Boot) or an advisor. Vendor
   PR triage is the exception: it acts on the existing Dependabot, Renovate or Snyk PRs directly. An agent that found
   nothing to change ends its group here: nothing is pushed, no PR is opened, and the summary says so. One that made
   no commit for any other reason is escalated without a PR. A coverage improver that made no commit is always
   escalated, and its language is not planned in this run.
2. **Open the PR as the Maintenance App,** with the repo's PR template filled in.
3. **Wait for CI.** CI is green when, once every check has settled, none is failing; a cancelled check is neutral,
   never a failure. A red run goes to the language's CI fixer, at most three times; after that the PR is escalated for
   human review and the cycle moves on.
4. **The approval gate.** With the Approver wired, it reviews and approves; without it, a human does. An Approver that
   requests changes gets two rounds of in-run fixes. If approval does not arrive in time, auto-merge is armed and the
   PR is recorded as *awaiting approval*.
5. **Merge, sync, re-verify.** Squash-merge with branch deletion, fast-forward `main`, and re-run the state pre-flight
   before the next group.

## After the queue {#maintenance-after-the-queue}

- **Phase 9 — summary.** What merged, what is awaiting approval, what needed no change, what was escalated or
  deferred, and one telemetry record for the run.
- **Phase 10 — issues.** One debt-tracking issue per scanner tool, kept up to date across runs, and one follow-up issue
  per PR that was deferred, escalated or merged with suppressions.

## Unattended runs {#maintenance-unattended-runs}

`/development:schedule-maintenance enable` makes a Mac run `/development:maintenance --scheduled` every night for the
repositories that declare `schedule:` in their `.maintenance.yml`, inside a working window set per Mac. The setup is
on [Run maintenance on a schedule](../how-to/run-maintenance-on-a-schedule.md). One launchd agent per Mac starts a
*wave* at the window's start; the wave walks the registered checkouts one after another, never at once, and starts
one headless Claude Code session per repository.

A run under `--scheduled` follows these rules:

- **It never asks.** Every place the skill would ask has a fixed path: a missing tool or runtime skips the work that
  needed it, and nothing is installed; an earlier run's checkpoint is discarded and the run starts fresh, unless it is
  young enough that a run may still be going, which ends this one untouched; any other prompt takes the choice that
  changes nothing. Each is reported.
- **It never resumes itself.** `--scheduled` with `--resume` is refused.
- **It never approves its own work.** Approval stays what the repository declares: the Approver where one is wired, a
  human otherwise. On a human-approved repository a night therefore ends with PRs waiting, which is what the
  open-queue cap is for.
- **It never works in a dirty checkout.** The wave fast-forwards the registered checkout to its default branch first,
  and leaves a checkout with uncommitted changes, or on another branch, untouched.
- **It is held to the whole budget**: every cap, the open-queue cap and the cutoff.
- **It always leaves a record.** Every ending writes a `maintenance-run/v1` record, whose outcome is one of
  `completed`, `cut-off`, `could-not-start`, `outside-window` or `skipped-running`. A run that writes its own
  record posts it as one comment on the repository's standing *Maintenance log* issue; a night the wave records
  itself is not posted there. The wave keeps a log on the Mac, and ends the night with one HTML report built from
  every record of the night. Nothing retries by itself: the next night is the retry.

These rules exist because nobody reads a prompt at 03:00. A run that stopped to ask would wait until morning; a run
that guessed would act on a choice nobody made. The order, the budget and the record are what make a night's work
reviewable the next morning.

## Who does what {#maintenance-who-does-what}

| Actor | Does |
| --- | --- |
| You | Start the run, answer resume and fallback questions, approve PRs when no Approver is wired, handle escalations, confirm bug specs |
| `maintenance` (orchestrator) | Detection, gathering, payloads, dispatch, every git and `gh` action, the PR cycle |
| `bug-analyst` | Analyse one eligible bug into a bug spec; read-only |
| `schedule-maintenance` and its launchd agent | Register checkouts, start each night's wave, write the nightly report |
| `development-<target>:maintenance` | Validate the payload, run the coverage pre-flight, return a plan |
| `<lang>-maintenance-planner` | Rank and group findings; read-only |
| `<lang>-coverage-improver` | Raise coverage where the pre-flight requires it |
| Work agents | Fix one group each, in its own worktree |
| `<lang>-ci-fixer` | Fix a red CI run, at most three times per PR |
| Maintenance App | Opens the PRs; force-pushes rebases of conflicting bot PRs |
| Approver App, or a human | Approves the PRs |
