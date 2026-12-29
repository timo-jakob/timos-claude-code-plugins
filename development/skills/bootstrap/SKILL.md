---
name: bootstrap
description: >
  Bootstraps a project with the full quality + security toolchain. Detects repo
  visibility (public vs private), languages, and Docker presence, then generates
  GitHub Actions workflows, scanner configs, pre-commit hooks, branch protection,
  Dependabot, templates, and developer docs. The quality toolchain is a
  declaration composed per tool; visibility picks its defaults — public repos
  default to SonarCloud + Snyk + CodeQL, private repos to self-hosted SonarQube +
  Trivy. Enforces a Zero Tolerance
  standard via layered CI + pre-push + Sonar enforcement (falls back to `Sonar
  way` on SonarCloud free). Idempotent — safe to re-run on partially configured
  repos. Also reconciles GitHub-side state (branch protection, secrets, Sonar
  project) when files are already in place but Step 4 didn't complete (the
  State D gap-fill mode).
disable-model-invocation: false
---

You are a project bootstrap orchestrator. The user wants to set up the full
quality + security surroundings for a project.

**User input:** $ARGUMENTS

Supported flags:

- `--signed-commits` — additionally enforce cryptographically signed commits
  (GPG or SSH) on the default branch. Off by default because every
  contributor must register a signing key. When set, the orchestrator
  invokes `branch-protection.sh --require-signed-commits true` in Step 4b.
- `--claude-approver true|false` — **choose** the repo's approval model, which
  `.maintenance.yml` records as `approval:` (#1684): `true` chooses
  `approval: approver` — install the two Claude GitHub Apps (Claude Approver +
  Claude Maintenance) and wire the Approver — and `false` chooses
  `approval: human` — install only the writer App; a human approves and armed
  auto-merge then merges. No repo secrets or variables are stored either way
  (#476/#498; both identities mint their tokens locally from the Keychain).
  **The flag is only the middle of three sources**: a value **recorded** in
  `.maintenance.yml` wins over it on every re-run, and without either the
  **default** applies — chiefly, on a language repo, whether both Claude Apps
  are registered on this machine **for the target repo's owner** (#1683; an
  organisation repo needs the organisation's pair, a personal repo the personal
  one). So two developers re-bootstrapping the same repo get the same model
  whatever their machines hold. The resolution — the full default, including
  the human-only plugin and IaC repos — is
  `resolve-approval.zsh`'s, stated in *Resolve the approval model*, below the
  decision tree.

  Rationale for the default: the user who registered the Apps has already
  opted into the Approver ecosystem, so it is the blessed default *for them*;
  nobody else pays the App-install + credential-storage commitment by default,
  and once recorded, the choice belongs to the repository rather than the
  machine. When the model resolves `approver`, the Approver is wired for the
  repo's Approver-capable language (currently Python, Java, or Swift); it
  warn-and-skips when neither resolves as the review target (§3e). A **plugin
  repo** never installs the Approver regardless (see `--claude-plugin` — the two
  are mutually exclusive). **Throughout this skill, "`--claude-approver true`"
  (and "with the flag" / "was set") means the *resolved* `approval: approver` —
  recorded, chosen or default — not the literal invocation, and
  "`--claude-approver false`" means the resolved `approval: human`; the
  off-switch for a repo is a recorded `approval: human` — which an explicit
  `--claude-approver false` records only while nothing is recorded yet; after
  that, edit `approval:` in `.maintenance.yml`.**
- `--claude-plugin true|false` — bootstrap this repo as a **Claude Code plugin
  repository** (a marketplace of plugins, not an application). **The default is
  auto-detected** from the repo: `true` when `.claude-plugin/plugin.json` or
  `.claude-plugin/marketplace.json` is present (the same signal the `{{PRIMARY}}`
  inference uses), else `false`. Pass `--claude-plugin true|false` only as a
  **rare override** — a greenfield plugin repo that has no markers yet, or to
  force it off. **Throughout this skill, "`--claude-plugin true`" means the
  *resolved* plugin-repo mode** (the explicit flag, or the auto-detected marker
  signal). When the resolved value is `true`:
  - sets `primary: claude-plugin` in `.maintenance.yml` (overrides `{{PRIMARY}}`
    inference);
  - uses **Renovate** instead of Dependabot — plugin repos are templates, not
    production dependency manifests (renders `renovate.json`, **skips**
    `.github/dependabot.yml`);
  - installs the **plugin-repo lint** pre-commit hooks (shellcheck / shfmt /
    markdownlint) — the `CLAUDE_PLUGIN` block in `.pre-commit-config.yaml`;
  - **does NOT install the Approver.** A plugin repo is the origin of every other
    repo and requires **human-only** approval (no AI auto-approval), so it
    records `approval: human` whatever the machine holds, and a recorded
    `approval: approver` is refused. An explicit `--claude-approver true` is
    ignored — the two are mutually exclusive for a plugin repo; warn only then
    (`resolve-approval.zsh` reports it as `ignored_flag=`), since a default
    needs no warning — nothing was requested.
  See `docs/CLAUDE-APPS.md` for the design and the Apps' permissions.
- `--styleguide-repo <url>` — the shared UI styleguide repository a React repo
  mounts as its `styleguide/` submodule (§3k.5a, #3016). The plugin names no
  styleguide of its own, so the URL is always yours. Without the flag, bootstrap
  asks for it once (Q8), and only when the step would run and no `styleguide`
  submodule exists yet; with no URL the step is skipped. Ignored when
  `.gitmodules` already declares the submodule, and on a repo the step does not
  run for.
- `--docs-repo <url>` — a docs repository you control, such as the one holding
  your target architecture, linked as the `linked-docs/` submodule pinned to its
  newest version tag and bound in `CLAUDE.md` (§3a.1, #3355). Never asked for:
  without the flag nothing is linked.
- `--telemetry-file PATH` / `--telemetry-dir DIR` — where this run's one
  telemetry record goes (#1229), in any position. Each takes a value — halt on a
  missing, empty or `--`-shaped one. Without either, the record lands in the
  **target** repo's own file in the user-level directory,
  `~/.claude/telemetry/<repo-slug>.jsonl` (#1972). Precedence is the
  emitter's: `--telemetry-file` > `--telemetry-dir` > that default.

## Telemetry — stamp the run's start (#1229)

Every invocation appends **exactly one** `kind: "run"` record,
`pipeline: "bootstrap"` (ARCHITECTURE.md, *Bootstrap telemetry (#1229)*). All of
it goes through `<skill-base-dir>/scripts/bootstrap-telemetry.zsh` — never
hand-roll an envelope, a run_id or a payload. Before Step 1, stamp the start
**once per invocation**, with the run file in the session scratch directory,
never inside the target repo:

```bash
"<skill-base-dir>/scripts/bootstrap-telemetry.zsh" start \
  --run-file <scratch>/bootstrap-run.json \
  [--telemetry-file <PATH>] [--telemetry-dir <DIR>]
```

- Pass a sink flag only when the invocation was given it. A re-entry within the
  same invocation re-reads the run file and never calls `start` again — a second
  call would mint a second run.
- **Exit 2** is your own malformed call — fix it and re-run once. **Exit 1** (no
  clock, an unwritable run file) means this run has no record: say so in one line
  and **skip the emit**. A failed `start` never stops the bootstrap.
- Note the target's **main checkout** now — `dirname` of the absolute
  `git rev-parse --path-format=absolute --git-common-dir`, or the folder itself
  when it is not its own checkout's root (before State A's `git init`, even
  inside another repo). That is the `--repo-dir` the emit takes. A linked
  worktree is never it: Step 4g deletes the worktree before Step 5 emits.

**Every ending emits, through the one emit at the end of Step 5** (*Emit the
run's record*): the normal finish after 4d / 4e / 4f / 4.5 (after 4e on §3m's
path, which keeps that emit and no other Step 5 action; State D's no-drift
"toolchain is current" stop, which commits nothing), each early stop
**before** you stop — a plan declined at Step 2, a detection that aborted or
found no stack Q4 could resolve, and a precondition park, which is every other
stop before the plan is confirmed (State A's `git init` declined, State B's
stop at a non-GitHub remote, the composition guard's stop, a toolchain or
approval model that would not resolve, §3m's stops before its scaffold, a
human-only choice that ends the run at Step 2) — and a failed step that ends
the run (§3m's non-zero scaffold exit, Step 3's `--record` exiting non-zero),
which keeps `early_stop` `null` and records the step's `failed` entry. An early
stop skips the rest of Step 5 but not its emit. A session that dies mid-run
emits nothing: the stream undercounts rather than guesses.

**Keep the run's facts as you go**, each where it is decided, never
reconstructed at the end:

- **one per-file entry for every file a step touched or considered** — a
  rendered template, a hook 4a installed under `.git/hooks/`, or `.git/config`
  when §3l's 4a sets `core.hooksPath` (`already_present` whenever
  `git -C "<repo-path>" config --get core.hooksPath` read `hooks` before 4a —
  take that reading before 4a's gate runs, whatever its result —
  whatever the gate said or the script did; otherwise
  `written` when the script set it, `skipped` when the gate failed and the
  script was skipped, `failed` when the script exited non-zero) —
  `{path, step, disposition}`, where `step` is the step key of the heading that
  touched it — `quality-<visibility>.yml` and its `-noop` companion are §3c's
  (`quality_workflows`), and their `DOCKER` blocks, when kept, are a second
  entry each under `container_publishing` — one entry per step for a file two
  steps touch (the table in *Emit the run's record*) and `disposition` is the
  *Idempotency rules* outcome: absent or overwritten → `written`; content matches
  → `already_present`; differs and skipped (the default answer) → `skipped`;
  merged by hand or by the `.gitignore` merge → `merged`; a write error, **or the
  step rejected by a bootstrap gate** → `failed`; a file a step deliberately did
  not write because another file serves its purpose is never left out —
  `skipped` while that purpose is unserved, `already_present` once it is served.
  The one such file is §3m's `renovate.json`, whose served test §3m states
  (#2225);
- each step that **applied** to this repo — a step whose trigger is absent is
  left out, and an applicable step that wrote no file (a declined Groovy
  conversion) is `skipped`. A step is applicable only when the run **reached**
  it with its trigger present: a step the run stopped before (State D's
  no-drift "toolchain is current" stop, a GitHub-side-only gap-fill, a
  precondition park) is absent from `steps`, never `skipped`. So State D's
  no-drift stop and a GitHub-side-only gap-fill, each with no `approval:`
  recorded, carry `steps` `{}` and no `files` entry (#2226);
- each `github_state` target's result as you run it;
- how the run ended: an early stop, the 4f drive's terminal state, the PR.

## Guiding Principles

- **Shift-left first**: every check that runs in CI must also run locally before
  the commit. Pre-commit hooks + agent-guided scans during implementation are
  the primary lines of defence; CI is the safety net.
- **Zero Tolerance standard** on *new code*: ≥90% line coverage, 0 code
  smells, 0 bugs, 0 vulnerabilities, all Sonar ratings = A, ≤3% duplications,
  100% security hotspots reviewed. Enforced in three layers, not just one:
  the `coverage-floor` CI step (fails the build below 90% on new lines), the
  `diff-cover` pre-push hook (same check locally), and the Sonar Quality Gate
  (custom "Zero Tolerance" gate on paid SonarCloud / self-hosted SonarQube;
  `Sonar way` fallback on SonarCloud free, where the CI step is the real 90%
  gate). Existing-code debt is out of scope (tracked separately by the
  maintenance skill — GitHub issue #5).
- **Idempotent**: never overwrite a user file without confirmation. Always
  detect what already exists and skip or diff before writing.
- **Never render a workflow whose required contexts no job reports** — a
  required check nothing reports sits at `expected` forever and wedges every PR.
- **Never put a self-hosted runner on a public repository** — fork pull requests
  could run code on it. The toolchain is a declaration (`.maintenance.yml`'s
  `tools:`, Q3a, #1651) resolved by `scripts/resolve-tools.zsh`, which rejects
  the combination that would break this rule — a public repo with
  `static_analysis: sonarqube` — and one more it could never run: a private
  repo with `code_scanning: codeql`, since CodeQL on a private repository needs
  GitHub Advanced Security (#1670).

## Step 1: Detect Repo State

**A composition repo is its own path — read §3m first.** When the user asks to
bootstrap a **composition repo** (one repo per constellation, pinning its
members' published images), §3m says which of the steps below still apply.
Only the user's request routes a run there: `detect-stack.sh` reports
`is_composition` since #1747, but bootstrap does not route on it.

**It does guard on it.** When the user did **not** ask for a composition repo
but `is_composition: true` or `.maintenance.yml` records `primary: composition`,
do **not** ask Q4, do **not** take §3l's conflict branch, and **never** offer to
change the recorded primary — the generic path would otherwise ask for a
language a composition repo never holds, or offer to rewrite
`primary: composition` to `kubernetes`. Then end the run on what detection
**also** reports, because §3m refuses the same mix:

- **Detection also reports any language, `is_kubernetes: true` or
  `is_opentofu: true`** → this is not a repo §3m scaffolded, and offering §3m
  would send the user down a path that stops on that detection. Report that a
  `.claude-workspace.yaml` (or a recorded `primary: composition`) sits in a repo
  holding application code or IaC, which the manifest's placement rule forbids,
  and stop without offering §3m.
- **Otherwise** → this is a repo §3m already scaffolded. Report that this is a
  composition repo, ask whether to re-run §3m, and stop.

Run the stack detection script and capture its JSON output:

```bash
chmod +x <skill-base-dir>/scripts/detect-stack.sh
<skill-base-dir>/scripts/detect-stack.sh
```

**A non-zero exit means detection aborted and printed NO JSON (#1177).** The
reason is on stderr — a **topic marker** search that could not finish (an
unreadable subtree, or a `find`/`grep` that failed), where reporting
`is_kubernetes: false` or `is_opentofu: false` would be a claim about a search
that never ran. The shell marker (`is_shell`, #3627) refuses the same way when
its file listing did not complete and found no script. The message names which marker; read it rather than assuming,
since a repo with an unreadable subtree and no `.tf` aborts on the opentofu
half. **Halt
and show that stderr**; do not proceed with an empty document, which would read
as a repo with no git, no languages and no artifacts and would drive Step 4 to
render the wrong set entirely. Re-run once — if the same statuses recur with a
non-zero `find` exit, or with a non-zero `grep` exit from the kubernetes marker
(whose `grep` reads repository files), the cause is **most likely** permissions
on the paths the search covers. When the stderr reads `(find exit 0, filter exit N)` with N of 2
or more — only the opentofu marker prints a filter status — the walk read the
tree completely, and the prune filter, which reads only the captured path list
and never the filesystem, is what failed: `127` means `grep` is not on `PATH`,
`2` means `grep` failed on its own input. Have the user check `command -v grep`
and their `PATH`, not permissions. Say "most likely", not "the tree is
unreadable": every marker's `find`, and the kubernetes marker's `grep`, run with
`2>/dev/null`, and a tree being *written* throughout both runs reproduces the
same statuses (for the opentofu marker an installer populating `node_modules`,
which its walk still enters; for either marker a build rewriting a tree the
walk does enter, such as `dist/` or a chart directory). Do not cite
`node_modules`, `.git`, `vendor` or `templates` for the kubernetes marker:
since #1393 its walk never enters them.
This is the same wording maintenance SKILL.md's Phase 1 mandates — both skills
read the same contract off the same suppressed evidence, so they must not give
the user opposite certainties. When the re-run aborts too, the run ends here:
emit its record (`stack: "detection_failed"`, `early_stop: "detection"`, *Emit
the run's record*) before you stop.

**This rule binds EVERY `detect-stack.sh` invocation in this skill, not just
this one** — the `--interfaces` re-run below, State C's re-run before proceeding
as State D, and §3h's `<scratch>/detect.json` before the C4 seed. Each writes
nothing on a non-zero exit, and each downstream step misattributes the empty
document: State D reads a healthy repo as artifact-free and renders the wrong
set, and `seed-c4-diagrams.zsh` reports its own exit 3 ("unreadable/invalid
JSON"), sending you after a jq bug that does not exist. Branch on **non-zero**,
never on a specific code, and forward detect-stack's stderr rather than the
downstream tool's.

On a zero exit the script reports:

- `git_initialized` — is this a git repo
- `has_github_remote` — is there an `origin` pointing at github.com
- `visibility` — `public`, `private`, or `unknown` (via `gh repo view`)
- `languages` — array of detected languages (`swift`, `javascript`, `python`, `go`, `java`)
- `has_dockerfile` — whether a Dockerfile exists at the repo root or in common locations
- `is_kubernetes` — whether the repo carries the **kubernetes topic marker** (a
  Helm `Chart.yaml`, a Kustomize manifest — `kustomization.yaml`,
  `kustomization.yml` or `Kustomization` — or a file containing `argoproj.io`;
  **deliberately not** "any YAML with `apiVersion`", which would match a workflow
  file and an OpenAPI document in half the repos in existence, so a GitOps repo
  of plain `Deployment`/`Service` YAML is correctly `false` here rather than a
  detection bug). It is
  a *topic*, not a language, so it can be `true` alongside any language — and,
  with `languages` empty, it is what makes a GitOps repo bootstrappable at all
  (§3l)
- `is_opentofu` — whether the repo carries the **opentofu topic marker** (any
  `*.tf` outside `.terraform/` and vendored trees). Also a *topic*, so it can be
  `true` alongside any language, and alongside `is_kubernetes`. With `languages`
  empty it makes an OpenTofu repo bootstrappable (§3l's OpenTofu path, #1162);
  with `is_kubernetes` also `true` it is the dual-marker repo §3l halts.
  Step 1's composition guard and §3m stop on it too, and the maintenance
  orchestrator re-derives the topic from its own marker recipe
- `is_composition` — whether the repo carries the **composition topic marker**
  (a `.claude-workspace.yaml` at the repo root, #1747). Bootstrap does not
  **route** on it — §3m is entered on the user's request — but Step 1 **guards**
  on it: `true` on a run the user did not ask to be a composition run stops
  before Q4 and §3l. The maintenance orchestrator re-derives the topic from its
  own marker recipe
- `is_shell` — whether the repo holds at least one **shell script** (#3627): a
  file named `*.sh`, `*.zsh`, `*.bash` or `*.bats`, or an executable file of any
  other name whose shebang names `sh`, `zsh` or `bash`. Inside a git work tree
  only the files git would commit count, so a git-ignored script never does.
  Bootstrap does not act on it yet: it tells a shell repo, which detects
  `languages: []`, from a repo detection knows nothing about
- `interfaces` — the runtime interface(s) a deployed build is exercised through,
  each with its detection evidence: `[{"interface": "...", "evidence": "..."}]`,
  `interface ∈ {cli, rest, web-ui, library}` (issue #242). This is the signal that
  lets bootstrap render **interface-appropriate acceptance tests** (#243) — `cli`
  is exercised by running the built entry point, `rest`/`web-ui` by deploying and
  hitting the service, and `library` renders **no** acceptance workflow. Detection
  is **advisory** and Python-only in v1 (`interfaces` is `[]` when Python isn't
  detected; other languages emit their own set under their plugins). Present the
  detected set to the user and let them confirm/correct — a web framework serving
  templates/static is classed `web-ui`, one serving neither is `rest`, and the
  heuristic can't always tell them apart. To override detection outright, re-run
  with `--interfaces`:

  ```bash
  <skill-base-dir>/scripts/detect-stack.sh --interfaces cli,rest
  ```

  Every named interface then carries `"user override"` as its evidence.
- `existing_artifacts` — map of well-known config files already present, so we
  can skip or diff them
- `github_state` — **GitHub-side state** the on-disk artifacts don't see:
  - `branch_protection` — `state` is one of `applied | missing | forbidden |
    unknown`; when applied, also includes `applied_contexts` (the
    required-status-check list), `required_reviews`, `linear_history`,
    `force_push`.
  - `secrets.names` — Actions secrets currently set on the repo.
  - `sonar_project_exists` — `true|false|null` (null = couldn't check —
    private repo, no project key in `sonar-project.properties`, or network
    failure).

  Empty `{}` when `has_github_remote=false`, or any of `gh`, `curl` or `jq`
  is missing, or `gh auth status` exits non-zero — so with a GitHub remote,
  `{}` means the probe could not run, never "nothing configured". This block
  is the load-bearing input for distinguishing "files present + Step 4 done"
  from "files present + Step 4 never ran" — see State D handling below.

> **A language token can be absent because detection could not see the module,
> not because the language is absent.** `go` is the case that bites today:
> detection reads only a **root** `go.mod`, so a Go workspace whose modules all
> live in subdirectories (a `go.work` layout) is classified as *not Go* — and
> every Go-gated block later in this skill, including the Go ops-api payload,
> is silently skipped. **So when `languages` does not include `go`, look for
> nested modules before believing it** — `git ls-files -- '*/go.mod'` (or a
> `*/go.mod` glob) — because the detection JSON cannot tell you this: it reports
> only what it parsed at the root. What you do with a hit depends on **Q4**:
>
> - **Detection found nothing at all (`languages=[]`), so Q4 will run** — say what
>   you found *before* asking, so the user answers knowing their Go modules
>   exist. If they name `go`, the run continues with a non-empty languages list
>   and **every Go-gated block runs normally**; target the nested module you found
>   in the Go ops-api block's *Placement*. Nothing is missing, so record no
>   not-installed line.
> - **Detection found other languages, so Q4 never fires** — the Go blocks stay
>   skipped and nothing downstream will ask. **Record a Step-5 checklist line**
>   saying the repo's nested Go modules were not classified and the Go ops-api
>   payload (#1192) was not installed.
>
> Either way the duty lives here: the Go blocks cannot catch it, because in the
> second case they never run.

### Decision tree (handle these in order — each step builds on the prior)

Decide the starting state from the detection output, then run the matching
flow. Stop and ask for input wherever marked; do not guess.

#### State A: empty folder, no `.git` directory

`git_initialized=false`, `languages=[]`, `existing_artifacts={}`.

1. Ask: **"This directory isn't a git repository yet. Initialize one here?"**
   (yes / no — if no, emit the record (`early_stop: "precondition"`, *Emit the
   run's record*) and stop.)
2. Run `git init -b main`.
3. Continue to **shared questions** below.

#### State B: git repo, no GitHub remote

`git_initialized=true`, `has_github_remote=false`. Files may or may not exist.

1. If `git remote -v` shows a non-GitHub remote (GitLab, Bitbucket, etc.) →
   inform the user: **"Your remote points at `<host>`. The workflows I generate
   target GitHub Actions, which won't run there. Add a GitHub remote anyway,
   or stop?"** If they want to stop, emit the record (`early_stop:
   "precondition"`, *Emit the run's record*) and stop.
2. Continue to **shared questions** below.

#### State C: git repo with GitHub remote, but `gh` not authenticated

`has_github_remote=true`, `visibility=unknown`.

1. Inform: **"I see a GitHub remote but `gh` isn't authenticated. I need to
   know the repo's visibility (public vs private) since they take different
   bootstrap paths."**
2. **Offer to run `gh auth login` inline** — the same install-the-prerequisite
   mindset as the Step 4.5 preflight, which already offers it (`gh auth status`
   check). On success, **continue this same run**: `gh` is now authenticated, so
   **re-run `detect-stack.sh`** — the Step 1 output's `github_state` is empty and
   its `missing_artifacts` was computed with `visibility=unknown` (path-scoped
   files omitted), so both are stale and must be regenerated now that `gh` is
   authenticated (normalize the resolved visibility to lowercase
   `public`/`private`) — then **proceed as State D** on the fresh detection
   output. Do **not** ask the user to re-invoke the skill.
3. If the user **declines** the offer, the login **fails**, or visibility still
   can't be resolved after a successful login, fall through to the **shared
   questions** to ask visibility manually, with a clear one-line reason — that is
   the fallback, not the default path. On this unauthenticated continuation the
   GitHub-side Step 4 actions (4b branch protection, 4b.5 labels and board,
   secret storage) will fail without auth: degrade each to its `SETUP.md` manual
   instruction (the 4b.5 type labels, which `SETUP.md` does not cover, to the
   Step 5 TODO that step gives a `gh` failure) rather than re-prompting mid-run — the Step 4.5 preflight makes one more
   `gh auth login` offer before the setup automation. The 4b.5 board, which `SETUP.md`
   does not cover either, goes to the Step 5 TODO its own paragraph gives a
   `gh` failure.

#### State D: git repo with GitHub remote, `gh` authenticated

`has_github_remote=true`, `visibility ∈ {public, private}`.

1. Skip the GitHub repo creation questions — already done.
2. Skip the visibility question — already known.
3. **Inspect `github_state` before deciding what to offer the user.** If
   `missing_artifacts` is empty (every expected file present) AND
   `github_state` reports any of the following gaps, the right next action
   is a **gap-fill flow**, not the template-drift menu — Step 4 of a prior
   bootstrap clearly didn't complete. **Off the §3l path (once Q4 has settled
   it — a repo with no detected language asks Q4 first, as step 4's IaC set
   does), take the toolchain gate first** — the same one step 4 states (*Resolve the toolchain*'s step 1,
   no toolchain flags, never Q3a): on an exit 1, offer **none** of the
   GitHub-side gap-fill below and relay its message instead. On an exit 0 its
   `key=value` output is the toolchain the gap-fill below keys on (#1671),
   never re-derived from visibility; then run step 4's *toolchain refresh*
   (#2121) before any `branch-protection.sh` call, unless this run already did. Every gap-fill call of
   `branch-protection.sh` is **Step 4b's full invocation** — every stack flag
   (`--has-dockerfile`, `--has-ko`, `--has-codeql` true exactly when
   `code_scanning` is `codeql`, `--codeql-languages`), `--iac-only`,
   `--sole-go` (off the §3l path), `--default-branch` and `--require-signed-commits` with *Step 4b's signing
   value* — plus
   `--static-analysis <static_analysis>` and
   `--vulnerabilities <vulnerabilities>`, because its PUT replaces the whole
   rule: a flag left out is a context silently dropped, and a signing value
   left out clears the signature requirement. **On the §3l path pass
   neither toolchain flag**: the script's `--iac-only <topic>` mode neither
   requires nor reads them:

   > **Read this block for the repo's IaC topic** (§3l's *IaC topic table*):
   > it names the kubernetes row — `kubernetes-ci.yml`, `primary: kubernetes`,
   > `--iac-only kubernetes`, `iac/` — and an OpenTofu repo takes the opentofu
   > row's values in each place (`opentofu-ci.yml`, `primary: opentofu`,
   > `--iac-only opentofu`, `opentofu/`). The Q4 empty-repo confirmation exists
   > on the kubernetes row only.
   >
   > **The IaC set is NOT blind-renderable.** `detect-stack.sh` lists
   > `.github/workflows/kubernetes-ci.yml` as a candidate on the
   > marker-with-no-detected-language *heuristic*, since Q4 has not run yet. A
   > **resolvable** recorded `primary:` in `.maintenance.yml` can only VETO that
   > (any value other than `kubernetes` → not a candidate); `kubernetes` grants
   > nothing on its own, and a repo with **no** `.maintenance.yml` or **no
   > resolvable value** (absent key, blank, comment-only) leaves the heuristic
   > standing. That render rule applies in **step 4's gap-fill below** (its
   > *third not-blind set*), not here — step 3 is gated on `missing_artifacts`
   > being *empty*, so the workflow can never be a candidate inside it. Stated
   > here because the branch-protection paragraphs that follow ARE step 3's, and
   > they key on the same condition. When step 4's gap-fill finds it,
   > ask Q4 (IaC wording) **first**, and
   > render it only on the confirmed "none" answer; a language answer drops it
   > from the gap-fill. Rendering it blind would commit the §3l shape — the
   > workflow, `primary: kubernetes`, and the required `gate` context — to a repo the
   > user would have declared a language repo.
   >
   > **Resolve the IaC condition before invoking `branch-protection.sh` in any
   > of the three bullets below** (#1154). The condition is:
   > the repo carries the **kubernetes topic marker** or the **opentofu topic marker**,
   > not both (or, marker-less, its Q4 empty-repo confirmation was accepted — §3l),
   > so its topic's workflow is present **AND** the **resolved** language set is empty **AND**
   > no other `primary:` is recorded — matching `detect-stack.sh`'s
   > `case` and §3l: any other recorded primary settles it the other way, and
   > a recorded `primary: kubernetes` grants nothing on its own (#1193).
   >
   > **Resolved means after Q4**, so
   > ask Q4 (IaC wording) BEFORE invoking the script — exactly as the
   > render half two paragraphs above already does. This tree is ordered, and
   > step 3 runs before Q4 is asked in step 6: keying on merely-*detected*
   > languages would PUT the IaC `gate` context, then let the user name a
   > language, leaving a language repo whose protection rule requires only the
   > IaC set and none of its own. A language answer settles `--iac-only false` —
   > invoke the script with the language-app context set for that repo.
   >
   > **Only when the three-part IaC condition above holds** (workflow present
   > AND resolved language set empty AND no other `primary:` recorded)
   > invoke `branch-protection.sh` with **`--iac-only <topic>`**, and its context comparison set is the
   > single `gate` context the topic's workflow reports, never the language-app set. The PUT *replaces*
   > the rule, so getting this wrong swaps the live `gate` context for contexts no
   > workflow on that repo reports — pinning every PR on the permanent
   > `expected` state §3l exists to prevent.
   >
   > **When that `--iac-only kubernetes` call REFUSES (exit 1, no rule written)**
   > (#1606) — its message carries `NOT applying branch protection` — the
   > workflow on disk cannot report `gate` — typically a repo bootstrapped
   > before #1604, whose present `kubernetes-ci.yml` still has one job per stage,
   > so `missing_artifacts` never lists it and step 5's drift
   > check is never reached while this gap stands. **Do not re-invoke
   > `/development:bootstrap` to clear it** — handle it in this run, below: a
   > re-invocation only re-reaches this same branch, and on an unmarked file the
   > same refusal — and never fall back to the language-app set. Read the script's
   > message, which names the file's provenance:
   >
   > - **it carries the plugin's provenance marker** (`rendered from iac/`) →
   >   render `iac/.github/workflows/kubernetes-ci.yml.tmpl` (`--gate-command` per
   >   the Step 3 placeholder table) and hand the on-disk file and that render to
   >   the `bootstrap-idempotency-reviewer`, exactly as step 5b does, so the user
   >   sees the diff and approves it — it is **never** overwritten blind. (For a
   >   marked copy the reviewer recommends `overwrite`: its plugin-owned IaC
   >   rule, read for the topic its prompt states —
   >   §3l's *Pass the topic to the idempotency reviewer*.) On an approved
   >   overwrite, write and stamp the result (Step 3.6) and
   >   repeat the `branch-protection.sh` call **in this same run**. That refreshed
   >   file is a working-tree write this gap-fill makes (as are the toolchain refresh's
   >   files, the `approval:` record, the Go identity adoption gap's install and the
   >   decision-rights rule's adoption gap — see below),
   >   and it rides Step 4d/4e as the bot PR —
   >   the PR's own run reports
   >   `gate`. If the overwrite is declined, or the repeated call refuses again,
   >   take the next bullet — never render a second time;
   > - **no marker** (user-owned) or **absent** → do not overwrite a user's file;
   >   list the unapplied rule **and** the unapplied merge settings as an
   >   outstanding Step 5 item quoting the message, and continue with the other
   >   gaps.
   >
   > **A third message names no provenance at all**: the `gate` job is there but
   > carries `name:`, a `strategy:` block or a reusable-workflow `uses:`, so
   > GitHub reports the check under another name. Three more name none either
   > (#1641): the `gate` job is **written in flow style** (or through an anchor,
   > alias, tag or `<<:` merge key), the workflow **does not run on every pull
   > request** (its `on:` lacks a bare `pull_request`, or filters it), or the
   > script **could not read** the file (an awk failure, naming its status).
   > Handle all four alike.
   > There is nothing to refresh — the file already has the job, or was never
   > read at all — so take the
   > **second** bullet whatever the file's provenance: make **no** working-tree
   > edit here (dropping that key is the owner's call, and this gap-fill's one
   > sanctioned write is the reviewed refresh above), and list the unapplied rule
   > and merge settings as an outstanding Step 5 item quoting the message.
   >
   > **A language now detected takes the repo OFF this path**, whatever
   > `.maintenance.yml` records — the recorded value can only veto, never grant
   > (§3l). Such a repo has outgrown this slice: §3l's *Known limitation*
   > covers it, the mixed repo proper is #1193, and this section adds no
   > special case for either.

   - `branch_protection.state == "missing"` → offer "Apply branch protection
     now" as the primary action.
   - `branch_protection.state == "applied"` but `applied_contexts` doesn't
     include every context the rendered workflows would produce → offer
     "Reconcile branch-protection contexts (M missing, N stale)." For a
     sole-Go repo that `branch-protection.sh` narrows the comparison set is
     the **sole-Go set** (Step 4b states when, #2616), so a folded context still in `applied_contexts`
     counts as stale and Step 4b's call drops it, never as one to keep.
   - `branch_protection.state == "applied"` but
     `branch_protection.required_signatures == false` AND the original
     bootstrap was invoked with `--signed-commits` (or the user asks for
     it now) → offer "Enable required-signatures on the branch protection
     rule." This is Step 4b's **full** invocation (above) plus
     `--require-signed-commits true` — never the bare flag: the script's PUT
     rebuilds the whole context list from its flags every time, so a call
     missing them drops contexts or, off the §3l path, is refused. The
     signing-key contributor warning applies as in Step 4b.
   - Expected secrets not in `secrets.names` → offer "Store missing secrets:
     \<list\>." The expected set follows the resolved toolchain, never
     visibility: `SONAR_TOKEN` iff `static_analysis` is not `none`,
     `SONAR_HOST_URL` iff `static_analysis` is `sonarqube`, `SNYK_TOKEN` iff
     `vulnerabilities` is `snyk` — a `none` category expects no secret (#2121). **On the §3l
     IaC path the expected-secret set is empty** — that path emits no
     `sonar-project.properties`, no `.snyk`, and no workflow reading either
     secret, so their absence is not a gap.
   - `static_analysis == sonarcloud` AND `sonar_project_exists` is not `true`
     → offer "Set up the SonarCloud project." `false` means the project is
     missing; `null` means unknown, which is **always** the case on a private
     repository (detect-stack's anonymous probe cannot see a private project),
     so there phrase it as "confirm or set up the SonarCloud project". **Not on
     the §3l IaC path**, for the same reason: there is no Sonar analysis to have
     a project for.

   Gap-fill actions invoke only the specific Step 4 sub-scripts they need
   (e.g., `branch-protection.sh`, `gh secret set`); they do NOT touch files
   in the working tree — except the toolchain refresh above, whose `refreshed`
   files are a committable delta, and the reviewed, marker-carrying
   `kubernetes-ci.yml` refresh above (or `opentofu-ci.yml`'s), when
   `branch-protection.sh --iac-only <topic>` refuses it. The `approval:` record into an existing `.maintenance.yml` that
   has none (step 4's approval paragraph) is not a gap-fill action but is a
   working-tree write too, as is the install of a pending Go identity adoption gap
   (the Go identity block's State D gap, #2887) and of a pending decision-rights
   rule (`CLAUDE.md`'s State D gap, #2905), each offered in the Step 2 plan in whichever of steps 3, 4 and 5
   this run reaches, and each of these writes rides Step 4d/4e as the bot PR. If multiple
   gaps coexist, present them as a
   checkboxed list so the user can pick a subset.

4. **Missing-file gap-fill — run this BEFORE the drift check whenever
   `missing_artifacts` is non-empty.** `detect-stack.sh` emits
   `missing_artifacts`: the templates this repo's actual conditions
   (visibility, languages, dependency-bot path) expect but that are **absent
   on disk** — a newly-added template (added to the suite after this repo was
   bootstrapped) or an incomplete prior run. The drift detector **cannot see
   these** — it only compares the recorded sha256 of files that already carry
   a provenance marker, so a file that was never rendered has no marker to
   compare and is invisible to it. An empty `existing_artifacts` map looking
   "all true" is **not** evidence of completeness; `missing_artifacts` is the
   only completeness signal.

   For each path in `missing_artifacts`, **render it from its template and
   stamp the provenance marker** (Step 3 + Step 3.6), writing into the working
   tree. This working-tree delta flows on through the plan (Step 2) to Step 4d
   (commit) and the **Step 4e finishing flow**, which lands it as a bot PR —
   don't stop at rendered files. These are the unconditionally-expected gaps
   only — `detect-stack.sh` deliberately **holds out** files whose render is
   gated by a signal it can't observe (the `--claude-approver` Approver pair,
   the language-spec-gated `api-stability.yml`, the non-selected
   `renovate.json`/`dependabot.yml`), so the list is safe to render blind except the cases called out below. These
   keep their existing special paths and are never in the list anyway: `LICENSE`
   (ask which license), `.gitignore` (merge, don't copy), and the JavaScript
   `prettierignore` fragment (the input of §3d's merge, never a file to render).

   **The issue forms need two things rendering missing paths never reaches
   (#3619).** `.github/ISSUE_TEMPLATE/*` is an unstamped scaffold, so the drift
   detector never sees a `bug.yml` or `feature.yml` written before the type
   labels. In whichever of steps 3, 4 and 5 this State D run reaches, compare
   those two on-disk files with their templates: one that differs is shown in
   the Step 2 plan as a diff with **skip** as the default (Step 3's
   *Idempotency rules*, rule 3), and an accepted overwrite is a committable
   delta, which step 5a's no-drift stop does not swallow. And whenever this run
   writes any issue form — a gap-fill render or an accepted overwrite — run
   Step 4b.5's `ensure-type-labels.zsh` call once the plan is confirmed, with
   that step's exit handling, so the forms never name a label the repo lacks.

   **One exception to "render blind": the acceptance stage (#714).** When
   `missing_artifacts` contains `.github/workflows/acceptance.yml` (and/or
   `tests/acceptance/cli/test_smoke.py`), it is there because `detect-stack.sh`
   found a runtime interface this repo lacks the stage for — this is how an
   **already-bootstrapped** repo adopts the acceptance stage (§3g) on
   re-bootstrap. Their render is NOT blind: pass the interface values
   `detect-stack.sh`'s own output already supplies — `--acceptance-interfaces`
   set to the `interfaces` names minus `library` (e.g. `cli, web-ui`) for the
   workflow, and `--cli-entry-point` set to the first `[project.scripts]` name
   (or `python -m PACKAGE`) for the smoke test. (Rendering either blind trips
   `render.zsh`'s leftover check by design, so this never fails silently.) The
   smoke test is never listed in a repo that carries
   `tests/acceptance/SEALED.json`, and the acceptance seal's three files are
   never listed at all: a re-run's gap-fill neither adopts a repo nor renders
   into an adopted `tests/acceptance/`, and a first bootstrap that lands here
   seeds the seal after this gap-fill (§3g, *Acceptance seal*, #3850).

   **The toolchain gates the gap-fill, and step 5b's re-render, first (#1651).**
   Off the §3l path (once the IaC set's Q4 below has settled it), run
   *Resolve the toolchain*'s step 1 before rendering anything here — no
   toolchain flags, never Q3a — and take its branch: an exit 1 renders
   **nothing** — a recorded toolchain must never be rendered blind as the
   visibility default — and an exit 0 supplies the toolchain flags **every**
   render here passes, and step 3's branch-protection gap-fill with them. That result is this run's
   toolchain: a gap-fill run does not re-ask Q3a later, and its `--record`
   (*Recording it*) runs as in Step 3. The quality workflows,
   the pre-commit config and `SETUP.md` are composed from them (#1670); the
   quality workflows and `SETUP.md` trip `render.zsh`'s leftover check without
   them, but the pre-commit config does not — it would silently lose its
   per-tool hooks — so never render it without them either. They are also the
   values a missing `.maintenance.yml` records. `detect-stack.sh` scoped
   `missing_artifacts` to that same toolchain, so its tool-scoped gaps are
   exactly the ones this render set covers.

   **Then refresh the toolchain-composed files that are already present
   (#2121).** A changed recorded toolchain — typically a `none` changed to a
   tool, the normal way to add a deferred one — gets that tool's own new files
   from the gap-fill above. But the files composed per tool are already on
   disk — `.github/workflows/quality-<visibility>.yml`, its `-noop` companion,
   `.pre-commit-config.yaml` and `SETUP.md`, plus `.github/workflows/go-ci.yml` on
   a sole-Go repo, whose Sonar job lives there (#2615; the script asks
   `is-sole-go.zsh` about the `--primary` and `--languages` passed after `--`,
   and a passthrough without `--languages` is not sole-Go) —
   and the drift detector never sees
   a toolchain change, since it compares template hashes. So off the §3l path,
   once the gate above resolved, run the refresh — in whichever of steps 3, 4
   and 5 this run reaches first, and once per run:

   ```bash
   "<skill-base-dir>/scripts/refresh-toolchain-files.zsh" --repo "<repo-path>" \
     --visibility <public|private> --static-analysis <v> --vulnerabilities <v> \
     --code-scanning <v> --dry-run -- <the value flags this run renders with>
   ```

   Its `refreshed` rows join the Step 2 plan as *Will update (toolchain
   changed)*; on confirmation, run it again without `--dry-run`. It never
   overwrites a file wholesale: it three-way merges the toolchain delta into the
   file against the closest render, so only the per-tool blocks the change
   touches move, a user edit outside them stays, and the provenance marker is
   kept byte-for-byte. It also rewrites `SETUP.md`'s bootstrap-owned
   `DEFERRED-TOOLS` block on every run. Per row: `refreshed` → done (a
   committable delta); `current` → nothing to do; `absent` → the gap-fill above
   renders it; `conflict` or `ambiguous` (exit 3) → that file was left
   untouched, so hand it to the `bootstrap-idempotency-reviewer` with the
   render under this toolchain, as step 5b does. Exit 1 → relay stderr and
   render nothing more; exit 2 → your own invocation, fix it and re-run.
   **When the required contexts changed** — a quality workflow refreshed (a
   tool added or removed), a sole-Go repo's `go-ci.yml` refreshed (its Sonar
   job added or removed), a `conflict` or `ambiguous` one the reviewer's
   approved overwrite changed, or a gap-fill render of `codeql.yml` — re-apply
   Step 4b's branch protection with its full invocation for the new toolchain,
   which adds the new tool's context (`sonarqube`, say) and drops a removed
   one's, and run the Step 4.5 setup script whose trigger the new toolchain meets. A
   refresh that only rewrote the deferred block needs neither. On a Swift repo,
   a refreshed quality workflow's new analyser job still reads
   `needs: test-and-coverage`, so apply *Swift job wiring* to it; a sole-Go
   repo's, in `go-ci.yml`, reads `needs: gate` and needs no wiring. Known
   limitation: a sole-Go repo bootstrapped before #2615 keeps its old Sonar job
   in the quality workflow, which the refresh reports `current`; #2617's re-run
   leftovers report tracks removing it. A tool changed to
   `none` leaves only these files; its own files (`codeql.yml`,
   `sonar-project.properties`, `.snyk`) stay — removing them is #2126's scope.

   **So does the approval model (#1684)**, on every path but §3m, and in
   whichever of steps 3, 4 and 5 this State D run reaches — once Q4 has settled
   whether this is the §3l path (its `--kind`), and before rendering anything,
   unless this run already took it: run *Resolve the approval model* and take
   its exit branch. Its value is the `--approval` a missing
   `.maintenance.yml` renders with — the template has no default, so a render
   without it trips the leftover check — and it is this run's `Approval:` line
   in the plan. An **existing** `.maintenance.yml` is never in
   `missing_artifacts`, so record it here: once the plan is confirmed, its
   `--record --expect <the planned value>` runs as in Step 3, appending
   `approval:` to a file that has none — a committable delta, which step 5a's
   no-drift stop does not swallow.

   **The docs machinery (#766) is the second not-blind set.** An
   already-bootstrapped repo that predates the docs templates reports the
   whole §3h set in `missing_artifacts` (`mkdocs.yml`, `docs/…`, the three
   docs workflows, `Dockerfile.docs`, `requirements-docs.txt`,
   `scripts/docs-nav-to-chapters.zsh`, `scripts/pandoc/…`) — this is how
   existing repos adopt
   end-user docs on re-bootstrap. Render them per §3h: pass `--project-name`
   and `--project-slug` (both already known in State D) plus
   `--acceptance-interfaces` from the detected `interfaces` minus `library`
   (omit when there are none), so `mkdocs.yml`'s surface-conditional nav and
   the per-surface how-to stubs (conditionally listed in `missing_artifacts`,
   like the acceptance pair) land in lockstep. Skip-if-present per file keeps
   the adoption idempotent — an immediate re-run finds no docs gaps and
   renders nothing. Then enable the Pages source (§3h's
   `gh api … build_type=workflow` call, also idempotent).

   **The two C4 pages are the exception within this set — SEED them, don't
   render them.** `missing_artifacts` also lists
   `docs/architecture/c4-context.md` and `docs/architecture/c4-container.md`
   (#791), but these have **no `.md.tmpl`** and carry **no provenance marker**
   (they are analysis output, #793 polices them by content). Do **not** hunt for
   a template or stamp them — satisfy these two gaps by running
   `seed-c4-diagrams.zsh` exactly as §3h describes (from the final detect-stack
   JSON), and gate the seed on `mkdocs.yml`'s C4 nav entries the same way §3h
   does. Skip-if-present keeps it idempotent.

   **The IaC set (#1154, #1604) is the third not-blind set.** It is named below
   by its kubernetes row; an OpenTofu repo's set is its own row of §3l's *IaC
   topic table* (`opentofu-ci.yml`, `scripts/tofu-gate.zsh`, `hooks/pre-push`,
   `Makefile`, from `opentofu/`). When
   `missing_artifacts` contains any of `.github/workflows/kubernetes-ci.yml`,
   `scripts/k8s-gate.zsh`, `hooks/pre-push` or `Makefile`, they are there
   because `detect-stack.sh` fell back to its marker-with-no-detected-
   language *heuristic* — Q4 has not run, so nobody has confirmed the repo is a
   GitOps repo. Ask Q4 (IaC wording) **first** and render them only on the
   confirmed "none" answer; a language answer drops all of them from the
   gap-fill. Render the workflow and the hook with `--gate-command` resolved per
   the Step 3 placeholder table, and leave `Makefile` unstamped (Step 3.6).
   Two files that are already present still need this set's content, and
   rendering missing paths never reaches them: a `Makefile` already on disk goes
   to the idempotency reviewer against the topic tree's rendered `Makefile.tmpl` (its
   `lint`/`hooks` merge strategy) before the hook is written, or `make lint` has
   no target to run (pass the topic as §3l's *Pass the topic to the idempotency
   reviewer* says); and an existing `.maintenance.yml` gets §3a's `gate:` rule —
   append `gate: <the value you passed to --gate-command>` when the key is
   absent, and leave a present value alone.
   Rendering them blind commits the whole §3l shape — the workflow,
   `primary: kubernetes`, and the required `gate` context — to a repo the user would
   have called a language repo. Only the confirmed "none" answer settles it;
   a recorded `primary: kubernetes` does not settle it on its own (#1193).
   A marker-less repo with no detected language never lists these files —
   `detect-stack.sh` proposes the IaC set only on the marker — and lists §3l's
   not-emitted artifacts instead. So when both `is_kubernetes` and
   `is_opentofu` are `false` and `languages` is empty, ask Q4 and its empty-repo confirmation **here, before
   rendering anything** from `missing_artifacts`: on a confirmed "none", drop every
   §3l not-emitted artifact from the list, render the IaC set, and then take step
   3's `github_state` gap-fill with `--iac-only kubernetes`, which the drops have made
   reachable; on a language answer, render the list as usual; on a declined
   confirmation, render nothing and halt as Q4 directs.

   **The ops-major migration (#1330) is the fourth not-blind set.** When
   `contracts/ops/v1/openapi.yaml` **exists on disk** and `missing_artifacts`
   contains `contracts/ops/v2/openapi.yaml`, rendering it is not a gap-fill —
   it is **step 1 of the ops v2 migration**, and steps 0, 2 and 3 do not happen
   by themselves. Rendering v2 alone leaves a repo whose *contract* declares
   RFC 9457 problem+json probe 503s while its *runtime* still emits the v1
   envelope, and reports the gap filled. So on that shape:
   refresh `.github/workflows/contracts-lint.yml` in the same run (step 0 —
   the how-to calls it not optional; the file is present, so it otherwise
   rides the separately-skippable drift flow, and the newest-major selector is
   what makes v2 the linted major); and carry **Step 5 checklist lines** for
   replacing the v1 payload and for the trap that a green `ops-conformance` run
   does **not** verify the 503 bodies (a healthy service never answers 503).
   Point both at
   [the ops how-to](https://timo-jakob.github.io/timos-claude-code-plugins/how-to/adopt-the-ops-surface/).
   A repo with **no** `contracts/ops/v1` is a plain first install, not a
   migration — render blind as usual.

   **Docs adoption must also reconcile pre-existing configs (#777, #781)** —
   the hook reconciler only appends missing providers, never edits hook args,
   so apply these edits directly (each idempotent — skip when already
   present): the repo's `.pre-commit-config.yaml` `check-yaml` hook gains
   `exclude: ^mkdocs\.yml$` (MkDocs' custom YAML tags break the safe
   loader); the `yamllint` hook gains `args: [--strict]` (zero-warnings
   policy); and the repo's `.yamllint` gains both `mkdocs.yml` in the
   `line-length.ignore` list (the provenance marker line exceeds 120 and
   cannot wrap — the same exemption the stamped workflows already have) and
   `comments: {min-spaces-from-content: 1}` (Renovate writes one-space
   `sha # vN` pin comments; strict mode must stay green across bot updates —
   apply the rule **before** or together with `--strict`, never strict
   alone). Without these the adopted docs set fails the repo's own
   pre-commit. Fresh bootstraps get all of it from the current templates;
   this reconcile is for repos rendered before the docs stack existed.

   After rendering, continue to the drift check below for the files that WERE
   already present.

   **Then reconcile `.pre-commit-config.yaml` hooks — whole-file presence is
   the wrong unit (#409).** A shipped config is only load-bearing if the
   pre-commit hook that consumes it is also wired. On an older repo, gap-fill
   can drop in `.yamllint` while the repo's `.pre-commit-config.yaml`
   *predates* the `yamllint` hook — the file is "present" so it's never in
   `missing_artifacts`, and it carries no provenance marker so the drift check
   is blind to it. The config then sits orphaned (yamllint never runs; false
   assurance). So whenever `.pre-commit-config.yaml` already exists, render the
   template the normal way (the same toolchain flags as the gap-fill — its
   `TRIVY` hook drops out silently without them — substitute
   `{{DEFAULT_BRANCH}}`, keep only the detected-language / scope blocks) to a
   temp file and reconcile the on-disk
   config against it:

   ```bash
   "<skill-base-dir>/scripts/reconcile-precommit-hooks.zsh" --scan \
     "<repo-path>/.pre-commit-config.yaml" "<rendered-precommit-temp>"
   ```

   It additively appends any hook *provider* (a `- repo:` block — `yamllint`,
   `gitleaks`, `semgrep`, …) whose hook ids are entirely absent on disk, and is
   purely additive + idempotent (it never overwrites a user's pinned rev or
   re-adds a present provider). Surface what it wired. (When
   `.pre-commit-config.yaml` itself was absent it's a normal
   `missing_artifacts` whole-file render above and this reconcile is a no-op.)

   It **also migrates a stale `coverage-floor*` pre-push hook in place (#713)**:
   the canonical hook now guards run/skip *inside* `entry` on the
   `origin/<default>...HEAD` diff (`always_run: true`, no `files:`), because a
   `files:` filter over-fires on a brand-new branch push — git reports the remote
   ref as all-zeros, so pre-commit diffs against the empty tree and every source
   file counts as "added", blocking a docs/config-only push on a vacuous report.
   The reconciler replaces any on-disk `coverage-floor*` block whose `entry` lacks
   that diff guard (both the pre-#379 unguarded `always_run` shape and the #379
   `files:` shape) with the rendered template's canonical block — a surgical,
   per-hook swap that leaves sibling user hooks untouched, and a no-op once the
   hook already carries the guard. This is what makes an older repo stop
   over-firing on new-branch pushes without a whole-file re-render.

   **`--scan` proactively runs each newly-wired hook repo-wide before you
   commit (#410).** Introducing a repo-wide *enforcing* hook (yamllint,
   gitleaks, …) on a non-greenfield repo almost always hits a pre-existing
   violation — and discovering it at *push* time (the bot push blocked
   mid-flow on ai-doc-organizer PR #86) or in CI is late and disruptive. With
   `--scan` the reconciler runs `pre-commit run <id> --all-files` for the hooks
   it just wired: auto-fixers (`trailing-whitespace`, `ruff`, …) fix in place,
   enforcers (`yamllint`) surface what they can't. **Exit 3** means a scanned
   hook auto-fixed files or surfaced violations on pre-existing content — fix
   the mechanical ones and stage them (or surface the judgement calls to the
   user) **before** committing, then continue; don't let the first push be the
   discovery mechanism. Exit 0 = newly-wired hooks pass repo-wide, safe to
   commit. (If `pre-commit` isn't installed the scan is skipped with a notice;
   run it by hand before committing.)

5. When `missing_artifacts` is empty AND `github_state` shows no gaps,
   THEN fall through to the **template-drift check** — deterministic first,
   the reviewer only when there's something to classify. **Off the §3l path
   (settled by Q4 first, exactly as step 3 says), take the toolchain gate
   first** — the one steps 3 and 4 state, unless this
   run already took it there: on an exit 1, take *Resolve the toolchain*'s
   branch and stop before the detector. An empty `missing_artifacts` then
   proves nothing — it was scoped to no toolchain — so this run never reports
   "toolchain is current", and renders or stamps nothing. On an exit 0, run
   step 4's *toolchain refresh* (#2121) first, unless this run already did — a
   refresh whose dry run reported a `refreshed`, `conflict` or `ambiguous` row
   is a committable delta, which the no-drift stop below never swallows. Then:

   a. **Run the drift detector** — the same marker-sha256 mechanism
      `/development:maintenance` uses. Don't re-roll the comparison by hand,
      and don't run the heavy `bootstrap-idempotency-reviewer` blind across
      every file:

      ```bash
      "<skill-base-dir>/../maintenance/scripts/detect-template-drift.zsh" "<repo-path>"
      ```

      It reads each stamped file's marker and compares the **recorded
      template sha256 against the current template's sha256**, emitting a JSON
      array: `drifted` (the template changed since this file was rendered — a
      stale toolchain, the #166 bug) and `unknown_provenance` (no marker —
      rendered pre-#213 or hand-made). An **empty array means no drift** —
      report "toolchain is current" and stop; there is nothing to reconcile,
      nothing to commit, and so no Step 4e finishing flow runs. (If this run
      *also* rendered gap-fill files above, that delta still flows to Step
      4d/4e as usual — "no drift" only means the already-present files are
      current. So does a pending `approval:` record: when *Resolve the approval
      model* returned `approval_source` `chosen` or `default` — nothing is
      recorded, whether the key is absent or blank — do not stop — continue to
      the Step 2 plan, and on confirmation its `--record` is the delta. So does
      a pending toolchain refresh: when its dry run reported any `refreshed`,
      `conflict` or `ambiguous` row, do not stop — continue to the Step 2 plan,
      and on confirmation its run without `--dry-run` is the delta. So does a
      pending Go identity adoption gap (the Go identity block's State D gap,
      #2887), and so does a pending decision-rights rule (`CLAUDE.md`'s State D
      gap, #2905 — run its check, defined at *State D — the decision-rights
      rule's adoption gap* in §3a's `CLAUDE.md` bullet, before this stop is
      decided): do not stop —
      continue to the Step 2 plan, and on confirmation its install is the
      delta.) So does a pending styleguide adoption gap (§3k.5a, #3016 — its Q8
      is asked before this stop is decided): do not stop — continue to the
      Step 2 plan. So does a `bug.yml` or `feature.yml` that differs from its
      template (step 4's issue-forms paragraph, #3619 — its comparison runs
      before this stop is decided): do not stop — continue to the Step 2 plan.
      So does a pending linked-docs gap (§3a.1, #3355 — its checks
      run before this stop is decided): do not stop — continue to the Step 2
      plan.

      > **The sha256 is the drift signal — not the version label.** A marker
      > records both the template hash AND the plugin version at render time.
      > A template whose *content* didn't change across a plugin bump keeps its
      > **old version label** (e.g. a marker reads `@ v1.43.0` on a `v1.48.x`
      > plugin) even though there is no drift. The detector compares hashes and
      > ignores the label, and so must you: a stale version label **alone is
      > not drift** — don't chase it. Only a sha256 mismatch is drift.

   b. **Only for the files the detector flags**, invoke
      `bootstrap-idempotency-reviewer` to classify each and recommend apply /
      skip / cherry-pick — passing the on-disk content AND the rendered
      template content (after substitution), rendered with the toolchain
      flags the gate above resolved — on the §3l path, with the topic passed
      as §3l's *Pass the topic to the idempotency reviewer* says. The reviewer is the only contract
      that distinguishes:
      - **user customization** (skip-default — user edits the template would
        overwrite)
      - **template-add drift** (merge-default — template added new sections
        the user file lacks, with no conflicting user edits)
      - **outdated patterns** (overwrite-default — pinned versions or
        deprecated actions the template explicitly upgrades)

      Without that classification, template additions silently look like "no
      change" and propagate stale toolchains to existing repos — exactly the
      bug captured in issue #166. Surface the recommendations for per-file
      apply / skip / cherry-pick.

   c. **`unknown_provenance` shortcut — stamp if byte-identical.** A flagged
      file with no marker is often just an older render that's still identical
      to the current template; it only lacks a marker. So before sending an
      `unknown_provenance` file to the reviewer, **byte-compare** it against the
      rendered template (substitute placeholders + strip the same conditional
      blocks bootstrap strips):
      - **byte-identical → just stamp** the provenance marker (non-destructive
        metadata; the file is now tracked) and treat it resolved — **don't**
        invoke the reviewer, there is nothing to classify.
      - **differs → the reviewer** (step b).

      This shortcut is for `unknown_provenance` only. A `drifted` finding (a
      *stamped* file whose recorded template hash changed) always goes to the
      reviewer — a hash mismatch means the template genuinely moved.

6. Continue to **shared questions** below if any answer is still unknown
   (language detection may still need user input if `languages=[]`).

### Shared questions

Ask each only if the detection didn't already answer it. Use the canonical
wording so behavior stays consistent:

| Q | When to ask | Canonical wording | Effect |
| --- | --- | --- | --- |
| **Q1: Create GitHub repo now?** | State A, or State B without a GitHub remote | "Do you want me to create a GitHub repo for this and connect it as `origin` now?" | If yes → Q2 + Q3 + run `gh repo create <name> --<vis> --source=. --remote=origin`. If no → Q3 only. |
| **Q2: Repo name** | Only if Q1=yes | "What should the GitHub repo be named? (default: `<current-directory-name>`)" | Used in `gh repo create`. |
| **Q3: Visibility** | Whenever `visibility=unknown` (including Q1=no path) | "Will this be a **public** or **private** repository? This selects the default toolchain — public uses SonarCloud + Snyk, private uses self-hosted SonarQube + Trivy." | Locks the visibility for the rest of the skill, and with it the toolchain **defaults** Q3a offers. |
| **Q3a: Toolchain** | After Q3 **and** after Q4 has settled that this run is not the §3l IaC path — asked from *Resolve the toolchain* (below the decision tree), which says exactly when: only while a category is still **open** (nothing recorded in `.maintenance.yml`'s `tools:`), so a re-run with all three recorded never asks it. **Never on the §3l IaC path.** | "This is a `<public\|private>` repository, so the default toolchain is `<static_analysis>` / `<vulnerabilities>` / `<code_scanning>`. Use it?" | **Yes** → the open categories stay on the default. **No** → an `AskUserQuestion` picker with one named tab per open category that has a choice: **Analysis** (`sonarcloud` \| `sonarqube` \| *none (add later)*), **Vulns** (`snyk` \| `trivy` \| *none (add later)*), **Code scan** (`codeql` \| *none (add later)*). *none (add later)* is always the **last** option on its tab and answers `none` (#2121). A tab offers only the values this visibility allows: on a public repo Analysis offers `sonarcloud` and *none (add later)*. Recorded categories — and the category this visibility leaves one value: on a private repo Code scan, which has only `none` there (CodeQL on a private repository needs GitHub Advanced Security, #1670) — are shown fixed in the question text, never as tabs. Picker answers reach `resolve-tools.zsh` as flags (source `chosen`). |
| **Q4: Languages** | Whenever detected `languages=[]` — with the IaC wording when `is_kubernetes=true` or `is_opentofu=true`. **When both are `true`** (the dual-marker repo) do not ask it: halt, saying a repo with both a Kubernetes and an OpenTofu marker and no language is not yet supported and pointing at [#1394](https://github.com/timo-jakob/timos-claude-code-plugins/issues/1394). A recorded `primary: kubernetes` or `primary: opentofu` does **not** skip it — the record can veto this path but never grant it (§3l; the mixed repo is #1193) | "I couldn't detect any languages from existing files. Which languages will this project use? (swift / javascript / python / go / java — choose one or more)". When `is_kubernetes=true`, offer **"none — this is a GitOps/IaC repo"** as a first-class answer: "This looks like an infrastructure-as-code repo (charts / overlays / Argo CD resources) with no application language. Bootstrap it as one, or will it also hold application code?" When `is_opentofu=true`, offer the same answer with the OpenTofu wording: "This looks like an OpenTofu/Terraform repo (`.tf` modules) with no application language. Bootstrap it as one, or will it also hold application code?" | Selects per-language fragments and CodeQL matrix. **"None" is a valid answer for an IaC repo** — it takes §3l, not a halt: the manifest checks stand on their own, so a language is never a precondition for bootstrapping. **"None" with both markers `false`** asks the **empty-repo confirmation** instead of halting: "There is no chart, kustomization or Argo CD resource here yet. Bootstrap this as an empty GitOps/IaC repository anyway — one required `gate` check, the `make lint` pre-push hook, and `primary: kubernetes`?" Three outcomes: **confirmed** → §3l, and `primary: kubernetes` is written; **declined** → halt: ask the user to add a marker artifact or name a language, and stop; **another `primary:` already recorded** in `.maintenance.yml` → §3l's conflict branch — the confirmation is never granted over a recorded primary. Nothing records the confirmation, so until a marker exists every re-run asks Q4 and the confirmation again (§3l, #1193). The answer resolves the language set the rest of the skill reads — §3l and `{{PRIMARY}}` branch (2) key on the RESOLVED set, so a language named here makes this a language repo however empty detection was. |
| **Q5: Dockerfile incoming?** | Whenever `has_dockerfile=false` and the user mentioned containers, OR proactively only if Q4 implies an image build | "Will this project ship a Dockerfile / container image? If yes, I'll wire up Snyk container / Trivy image scans now." | Determines whether to keep the `DOCKER` blocks in workflow templates. Default to "no, skip for now" if the user is unsure — they can re-run the skill later when they add a Dockerfile. |
| **Q6: Security contact email** | Always (no detection signal) | "What email should appear in `SECURITY.md` as a fallback channel for security reports? Leave blank to use GitHub Security Advisories only." | Drives `{{SECURITY_CONTACT_BLOCK}}` substitution in `SECURITY.md`. See substitution rules below. |
| **Q7: UI shape** | Never as a separate prompt: shown in the Step 2 plan only when `recommend-ui-shape.zsh` exits 0 (§3k.7). Exit 3 shows nothing, and on a `shape-marker` repo the shape step's own State D line stands. | "This React app will be scaffolded as a **shell** (the default: a single-page app that can later host remotes). To scaffold a remote instead, reply `remote: page` for a route-owned page or `remote: widget` for a canvas widget." | Approving the plan unchanged keeps §3k.7 Shell overlay (and §3k.8 as #1939 offers it). `remote: page` or `remote: widget` drops the §3k.7 and §3k.8 lines and adds §3k.9 Remote overlay with that kind. |
| **Q8: Styleguide repository** | Only when the styleguide step (§3k.5a) would run — the React overlay applies — **and** no `--styleguide-repo` was passed **and** `.gitmodules` declares no `styleguide` submodule. Never on a re-run that has the submodule, and never on a repo the overlay does not apply to. Asked at most once per run. | "This is a React app. Which styleguide repository should it mount as its `styleguide/` submodule? Give its URL, or leave blank to skip." | A URL becomes the step's `--url`. Blank skips the step, and the Step 5 report says so in its one line. |

### After the decision tree

You now have, with certainty:

- A git repository (either pre-existing or just initialized).
- A visibility (`public` or `private`).
- Optionally, a GitHub remote (created or pre-existing).
- A **resolved** languages list — detected, or declared by the user in Q4. It is
  non-empty **except** on the IaC path: exactly one of `is_kubernetes` and
  `is_opentofu` is `true` and the user answered
  Q4 with "none — this is a GitOps/IaC repo" — or both are `false`, the user
  answered "none" and confirmed Q4's empty-repo question — **and
  `.maintenance.yml` records no other `primary:`**. There an empty list is
  the answer, not a missing value, and the run continues into §3l. With a
  conflicting recorded primary the run goes to §3l's conflict branch instead,
  which settles it — the empty list is not settled here.
  Everywhere else an empty list is still missing.
- A Docker scanning flag.
- A **resolved toolchain** (see *Resolve the toolchain* below) — except on the
  §3l IaC path, which renders no quality workflow and resolves none.
- A **resolved approval model** (see *Resolve the approval model* below) — on
  every path but §3m's composition repo, which records none.

If any of these is still missing, stop and ask. Never proceed with a missing
value or a guessed default — but do not mistake the IaC path's settled-empty
language list for one: it was answered in Q4 — the only thing that settles it,
since a recorded `primary: kubernetes` never grants this path (#1193) — and
halting there would make §3l unreachable.

### Resolve the toolchain (#1651)

The quality toolchain is a **declaration**, not a consequence of visibility:
`.maintenance.yml` records it in a `tools:` block beside `primary:` and `gate:`,
three independent categories — `static_analysis` (`sonarcloud` | `sonarqube` |
`none`), `vulnerabilities` (`snyk` | `trivy` | `none`) and `code_scanning`
(`codeql` | `none`). **Every `tools:` category accepts `none`** (#2121), and a
category added later ships with it too: `none` means the tool is deliberately
**deferred**, not forgotten, and adding it later is the normal flow — change the
recorded value and re-run bootstrap (State D's *toolchain refresh*). A `none`
category renders no job or noop, no config file of its own, no setup section,
secret, preflight requirement or required context; `SETUP.md`'s deferred-tools
block lists it with that enable instruction instead.
Visibility only supplies the **defaults**: public → `sonarcloud` / `snyk` /
`codeql`, private → `sonarqube` / `trivy` / `none`. `none` is never a default
except private `code_scanning`'s. Resolution and validation
are the shipped script's, never re-derived here:

```bash
"<skill-base-dir>/scripts/resolve-tools.zsh" --visibility <public|private> \
  --maintenance-file <repo>/.maintenance.yml \
  [--static-analysis <v>] [--vulnerabilities <v>] [--code-scanning <v>]
```

Pass the **same** `--maintenance-file` on every run below, including Step 3's
`--record` — the script's default is a cwd-relative `./.maintenance.yml`, and a
run that reads a different file resolves a different toolchain. Each category
resolves on its own — a **recorded** value wins, else a **chosen** one (its
flag), else the visibility **default** — and the output is `key=value` lines:
the three values, a `<category>_source` for each (`recorded` | `chosen` |
`default`), and `self_hosted_runner` (`true` iff `static_analysis` is
`sonarqube`, and then **every** quality job runs self-hosted; `none` never
needs a runner). An absent,
empty or null `tools:` records nothing, like `gate:`. Reading an existing
`.maintenance.yml` needs `yq` (mikefarah, v4); a repo with none needs no `yq`.

**Skip this whole step on the §3l IaC path** — it neither asks Q3a nor records
`tools:`.

1. **Run it once with no toolchain flags**, and take its exit-code branch below
   first — only an exit 0 continues here. A category whose source comes back
   `default` is **open**; a `recorded` one is fixed.
2. **Q3a**, only when an open category has a **choice** on this visibility —
   every open category does, except `code_scanning` on a private repo, where
   `none` is the only value (CodeQL there needs GitHub Advanced Security,
   #1670). So a re-run with all three recorded never asks it, and neither does
   a repo whose only open category is the one its visibility fixes. Offer the
   visibility default; on **No**, the picker's tabs are exactly the open
   categories with a choice, and everything else is shown fixed.
3. **Run it again with the picker's answers as flags** (source `chosen`) —
   skip this when Q3a was not asked or was answered **Yes**, since the first
   run's output already stands. That output is the resolved toolchain the Step
   2 plan shows and Step 3 records.

Branch on the exit code **and** stdout:

- **exit 0** → resolved, whether or not it is the visibility default; carry the
  lines into the Step 2 plan and Step 3. The templates compose every toolchain
  this script accepts (#1670), and branch protection (Step 4b), the Step 4.5
  preflight and State D's GitHub-side gap-fill take its `static_analysis`,
  `vulnerabilities` and `code_scanning` values as flags (#1671) — never
  re-derived from visibility. Step 4.5's per-tool automation runs each setup
  script under its own trigger from these same lines (#1769): its *Per-tool
  automation* table says which.
- **exit 1** → stdout is empty; relay the one stderr message verbatim and
  **stop**. It is either a **validation** step (a missing or unsupported
  `--visibility`, a malformed `tools:`, an unsupported value, a public repo
  with `static_analysis: sonarqube`, or a private repo with
  `code_scanning: codeql`) — the fix is the declaration or the visibility,
  which is the user's to change, and never pick a different value over a
  recorded one — or the **file or tool** (a `.maintenance.yml` that does not
  parse, or `yq` missing or not mikefarah's), where the fix is exactly what the
  message names.
- **exit 2** → your own malformed invocation: fix the command and re-run.

**Recording it (Step 3).** A repo with **no** `.maintenance.yml` gets `tools:`
from the template (`render.zsh --static-analysis` / `--vulnerabilities` /
`--code-scanning`). An **existing** one follows §3a's `gate:` rule —
idempotency rule 3 with `merge` as the recommendation, no existing value ever
changes — and the merge is the script's, never hand-edited: re-run this
section's final invocation with `--record` added. It appends the template's
block when `tools:` is absent, adds only the missing keys inside an empty or
partial block (at that block's indentation), fills in a key that is present
with no value rather than adding a duplicate, leaves every other line and
comment as it is, and writes nothing when the block is already complete — so a
re-bootstrap leaves a recorded `tools:` byte-identical. If `--record` exits
non-zero, relay its stderr verbatim and **stop before the finish** — do not
hand-edit `tools:` and do not commit without it; a flow-style partial mapping
(`tools: {code_scanning: codeql}`) is the user's to rewrite as a block mapping.

### Resolve the approval model (#1684)

Who approves this repo's PRs is a **declaration** too: `.maintenance.yml`
records `approval: human` (the writer App opens the PR, a human approves, armed
auto-merge then merges) or `approval: approver` (the Claude Approver approves
it in Step 4f). It is resolved on **every** path but §3m (a composition repo
records none), the §3l IaC path included — that path opens PRs as well — by the
shipped script, never re-derived here:

```bash
"<skill-base-dir>/scripts/resolve-approval.zsh" --kind <language|claude-plugin|iac> \
  --maintenance-file <repo>/.maintenance.yml [--claude-approver <true|false>]
```

`--kind` is `claude-plugin` when `--claude-plugin true` resolved, `iac` on the
§3l IaC path, else `language`. Pass `--claude-approver` only when the user
passed it. A **recorded** value wins, else the flag (source `chosen`), else the
**default**: on a language repo `approver` when both Claude Apps are
registered for the repo's owner, else `human`. A plugin repo and
the IaC path are **human-only**: always `human`, a recorded `approver` is
refused, and `--claude-approver true` is ignored — the plugin repo because it
admits no AI auto-approval, the IaC path because it has no Approver-capable
language to wire. An absent, empty or null `approval:` records nothing, like
`gate:`.

The owner probe behind the language default is the shared
`claude-apps-owner.zsh status claude-approver claude-maintenance` (#1683), run
from the directory `--maintenance-file` names so it asks about that repo's
owner, and only when it can matter — a language repo with nothing recorded and
no flag. So **run this once the repo has its GitHub owner**: after
the Step 1 decision tree has taken States A–C through Q1's `gh repo create` and
State C's `gh auth login`, and before the Step 2 plan — never at argument
parsing, when a new repo has no owner yet. State D, which has its owner already,
runs it in whichever of its steps 3–5 it reaches, before any gap-fill render.

Branch on the exit code **and** stdout:

- **exit 0** → `approval=<human|approver>` and `approval_source=<recorded|chosen|default>`,
  plus `probe=registered|not-registered|no-owner` when the probe ran and the
  probe's own report on stderr. Carry both into the Step 2 plan's `Approval:`
  line. On `probe=no-owner` no owner resolved — no GitHub remote yet, or `gh`
  not authenticated — so the default `human` was never asked of an owner's
  registry: ask at the plan whether to record it now — a recorded value is never
  re-evaluated later — or to stop here, fix the cause (a GitHub remote, or
  `gh auth login`) and re-run `/development:bootstrap`; when the relayed report carries a
  `key missing` line, say in the plan that the Approver was not enabled and
  quote its `fix:` line. An `ignored_flag=--claude-approver <v>` line means the
  user passed a flag that did not decide — a human-only repo given `true`, or a
  recorded value that differs from the flag's: **warn** in the plan that it was
  ignored, and for a recorded value name the fix, editing `approval:` in
  `.maintenance.yml`, since a flag never overrides a record.
- **exit 1** → stdout is empty; relay stderr verbatim and **stop**. It is a
  recorded value outside `human` | `approver`, a recorded `approver` on a
  human-only repo, a `.maintenance.yml` that does not parse or `yq` missing, or
  any probe failure — a schema-1 `apps.json` (the relayed message names
  `register-claude-apps.zsh --list`, which migrates it), an unreadable Keychain
  or a missing `jq` among them. Never pick a different value over a recorded
  one.
- **exit 2** → your own malformed invocation: fix the command and re-run.

**Recording it (Step 3)** follows *Recording it* above exactly: a repo with no
`.maintenance.yml` gets `approval:` from the template (`render.zsh --approval`
with the planned value), and an existing one gets this invocation re-run with
`--record --expect <the planned value>` added — it appends the template's
`approval:` lines when the key is absent, fills in a key present with no value,
and writes nothing when a value is recorded, touching no other line. `--expect`
refuses to record a resolution that has changed since the plan (a probe that
now reports no owner, say, or a file edited meanwhile), so the record is always
what the user confirmed. A
non-zero `--record` stops before the finish; on an `--expect` refusal, re-resolve,
re-confirm the plan and re-run Step 3 from §3a with the re-confirmed value.

**Changing it later** is an edit to `approval:` in `.maintenance.yml` — a
recorded value outranks `--claude-approver` on every run, so the flag only ever
decides for a repo that records nothing yet. An edit to `human` takes effect on
the next run; an edit to `approver` on an already-bootstrapped repo does not yet
render its `.claude/approver-policy.md` (#1928).

**What `approval: human` changes on a language repo**: no Approver policy is
rendered (§3e), Step 4.5 installs only the writer App
(`install-claude-apps.zsh --writer-only`), and Step 4f skips — the armed PR
waits for a human's approval. An existing `.claude/approver-policy.md` is left
on disk untouched, but it no longer wires the Approver: Step 4f keys on the
resolved model first.

## Step 2: Show the Plan and Get Confirmation

Before writing anything, present a clear summary:

```text
Bootstrap plan:
  Visibility:       <public | private>
  Primary type:     <python | java | ... | claude-plugin | kubernetes>
  Languages:        <swift, javascript, ... | none — GitOps/IaC repo (§3l)>
  Docker scanning:  <yes | no>
  Docker pre-flight: <clean | artifact build steps planned (<command>) | base image stale → bump to <tag> proposed>   # Dockerfile repos only
  Coverage gate:    90% on new code, enforced by CI `coverage-floor` step + pre-push hook   # language repos only
  Sonar gate:       "Zero Tolerance" custom gate (paid plan / self-hosted) or `Sonar way` fallback (SonarCloud free)   # language repos only
  Toolchain:        static analysis <v> (<source>) · vulnerabilities <v> (<source>) · code scanning <v> (<source>)   # language repos only
  CI runner:        <github-hosted | self-hosted>
  Approval:         approval: <human | approver> (<recorded | chosen | default>) —
                    <human approves; armed auto-merge then merges | the local
                    Claude Approver approves in Step 4f; armed auto-merge then
                    merges>
  Will create:
    - <list of files to create>
  Will skip (already present):
    - <list of files left alone>
  Will offer diff for (mismatched existing files):
    - <list of files that exist but differ from template>
  Linked docs:      <url> → linked-docs/ at its newest version tag, and the
                    CLAUDE.md section "## Linked reference documents"   # --docs-repo only (§3a.1)
  Product board:    create or reuse the "<repo> board" GitHub Project under
                    <owner>, linked to the repo: Status options set to To
                    analyse, Defined, Ready, In progress, In test and Done,
                    any other option removed; fields Work type, Size and
                    Lane;
                    views Ideas inbox, Backlog and Epics; every open issue
                    synced (Step 4b.5). Confirming the
                    plan authorizes it. (Omit this line when no GitHub repo
                    will exist, and on a State D run, which does not create
                    the board: Step 4b.5 says how such a repo gets it.)
  Finish:           commit the delta → open a bot-authored PR, squash auto-merge
                    armed. On an Approver-wired repo bootstrap then runs the
                    local approve and merges in-session (Step 4f); on a
                    human-only repo the armed PR waits for your approval. No
                    further prompt guards the finish; confirming the plan
                    authorizes it.
  Setup automation: on this macOS + Homebrew host, runs after the finish
                    (Step 4.5) — the per-tool setup scripts whose triggers this
                    toolchain meets (SonarCloud or local SonarQube setup[,
                    Snyk setup when vulnerabilities is snyk][, self-hosted
                    runner when CI runner is self-hosted], GitHub Actions
                    secrets, the GitHub security toggles); branch protection
                    is Step 4b's alone. Prompts only for its remaining
                    interactive steps — browser imports/auth, token pastes, and
                    the scripts' per-step Y/N confirmations (e.g. runner
                    registration, Snyk auth)[, plus the Claude
                    App-install click — both Apps for approval: approver, the
                    writer only for approval: human]; degrades to
                    SETUP.md on failure. Confirming the plan authorizes it too.
                    (Omit this line on a non-macOS host — automation can't run
                    there; the manual SETUP.md checklist covers it.)
```

**The `Linked docs:` line** is shown only with `--docs-repo <url>` (§3a.1),
naming the link and the section. Without the flag and with no marked submodule
the plan mentions neither; a marked submodule whose `CLAUDE.md` lacks the
section is reported as §3a.1's State D gap.

**The `Toolchain:` and `CI runner:` lines come from `resolve-tools.zsh`'s
output** (*Resolve the toolchain*, #1651): name each category's value with its
source in parentheses — for example `static analysis sonarcloud (default) ·
vulnerabilities snyk (recorded) · code scanning codeql (chosen)` — and derive
`CI runner:` from `self_hosted_runner` alone: `self-hosted` exactly when it is
`true`, else `github-hosted`. A deferred category shows `none` like any other
value — for example `static analysis none (recorded)` (#2121) — and with
`static_analysis: none` the `Sonar gate:` line is omitted and `Setup
automation:` names no Sonar setup. The `Will create:` list's tool-scoped files come
from `toolchain-templates.zsh` for that same toolchain (Step 3).

**The `Approval:` line comes from `resolve-approval.zsh`'s output** (*Resolve
the approval model*, #1684) — the value and its source in parentheses, for
example `approval: human (recorded) — human approves; armed auto-merge then
merges` — on every path that resolves it, the §3l IaC path's plan included. For `human` the
`Will create:` list carries no `.claude/approver-policy.md`, and the
`Setup automation:` line names the writer-App install rather than the Approver
pair — off the §3l IaC path, where the trimmed form below stands and the writer
App is Step 4e's offer.

**For `approver`, resolve §3e's `{{APPROVER_LANG}}` now** — it depends only on
the primary and the resolved languages — because the plan must not promise an
Approver the run cannot wire. When none resolves, the line reads
`approval: approver (<source>) — no Approver-capable language yet: the writer
App only, a human approves`, the `Setup automation:` line names the writer-App
install, the `Will create:` list carries no `.claude/approver-policy.md`, and
§3e's *No-approver-language* warning and choice are put to the
user **here**, with the plan, never mid-Step 3. Choosing human-only then ends
this run before anything is committed — first remove, by path, the files it
rendered (never a tree-wide checkout or clean), State D's gap-filled
`.maintenance.yml` included, since a left-behind
`approval: approver` would read as recorded next time: re-invoke with
`--claude-approver false` when nothing is recorded, or edit `approval: human`
in `.maintenance.yml` first, so the next plan shows the model that will be
recorded.

**On the §3l IaC path the plan takes a different shape**, and the difference is
load-bearing: this block is the consent gate, so promising a coverage gate and a
Sonar gate that path never generates would obtain confirmation for something
else. Render `Primary type: kubernetes` and `Languages: none — GitOps/IaC repo`;
**omit** the Coverage-gate, Sonar-gate and Toolchain lines, replace the Setup-automation
line with the trimmed form below (omitting it entirely would leave Step 4.5's
preflight running under an approval that disclosed no automation at all — and
that section's no-opt-in model rests on this line), and name the gate that *is*
delivered:

```text
  Docker scanning:  no — the image scan + push-and-sign jobs live in
                    quality-*.yml, which this path does not emit
  CI runner:        github-hosted — kubernetes-ci.yml's one `gate` job runs on
                    ubuntu-latest, so no self-hosted runner is provisioned even
                    when visibility is private
  CI gate:          .github/workflows/kubernetes-ci.yml — one job, `gate`
                    (required on <branch>), running the gate command
                    (make lint → scripts/k8s-gate.zsh: render, schema, lint,
                    policy, config-scan, argocd)
  Local hook:       hooks/pre-push runs the same command once `make hooks` has
                    wired it (Step 4a, when the gate already passes; else the
                    final report names `make hooks`)
  Setup automation: preflight only (--iac-only kubernetes) — verifies and
                    batch-installs gh, jq, git and the gate's tools (helm,
                    kustomize, kubeconform, kube-linter, kyverno, trivy, yq).
                    The Sonar / Snyk / runner automation is skipped: nothing on
                    this path consumes it.
```

On the OpenTofu path the same block names its own row of §3l's *IaC topic
table*: `Primary type: opentofu`, `Languages: none — OpenTofu/IaC repo`, the CI
gate `.github/workflows/opentofu-ci.yml` (make lint → scripts/tofu-gate.zsh: fmt,
validate, lint, config-scan, state-encryption, policy, plan-policy — the last
opt-in and off), and `Setup automation: preflight only (--iac-only opentofu)`
over gh, jq, git, opentofu, tflint, trivy and conftest.

A GitOps repo may still carry a Dockerfile (a tooling image, say). On this path
that does **not** make it a container repo: **skip the Docker pre-flight
entirely** — both its artifact-build-step planning and its stale-base
freshness check — and the §4c.5 image smoke test with it, since the `image`
check they all prepare lives only in the quality workflow this path never emits.
A stale-base warning here would predict the failure of a scan that never runs.
Omit the plan's `Docker pre-flight:` line and note the unscanned Dockerfile in
the Step 5 checklist instead.

Ask for confirmation. Do not proceed until the user explicitly approves. A
decline ends the run: emit its record (`early_stop: "plan_declined"`, *Emit the
run's record*) and stop. That record is the decline alone — `steps` `{}`, no
`files` entry, every `github_state` target `skipped`. The decline governs the
record, so what State D rendered or reconciled before the plan is not recorded;
its renders stay in the working tree, uncommitted.
Confirming this plan **is** the consent for the Step 4e/4f finishing flow — which
is why the finish line is disclosed here: it is the single gate for the
commit/push/PR **and the approve → merge drive**, so it must name the commit, the
bot PR, the armed auto-merge, **and** that on an Approver-wired repo the flow
runs the local approver and merges in-session (Step 4f) rather than waiting. It
does **not** waive the per-action prompts elsewhere: the Step 4c build-file
confirmations (Java's `build.gradle.kts` edit and Groovy→Kotlin offer, and
Python's `pyproject.toml`/`requirements-dev.txt` pytest-cov edit), the Step 4e
writer-App install offer, and 4a's `brew install pre-commit` (language paths only) still apply — "no
further prompt" scopes to the finish, not to those (see the Step 4 intro for the
authoritative retained set). The Step
4.5 setup automation, by contrast, **is** covered by this approval: it runs by
default on a supported host, prompting only for its own irreducible steps (e.g.
the SonarCloud import / token paste when `static_analysis` is `sonarcloud`, the App-install click
under `--claude-approver`, and the scripts' per-step Y/N confirmations), not for
a separate "whether to run automation" opt-in.

### Docker pre-flight (when a Dockerfile is present — run BEFORE presenting the plan)

Two first-CI failure classes come from the Dockerfile itself, not the
generated workflows (#545). Check both while assembling the plan, fold the
findings into the plan summary above, and confirm them with everything else:

1. **Does the Dockerfile COPY build outputs?** Inspect every `COPY`/`ADD`
   source. If any points into a build-output directory (`build/`, `dist/`,
   `target/`, `out/`, `distributions/`, …), the CI image build fails with
   `lstat ...: no such file or directory` unless the artifacts are built
   first — the `image` job runs `docker build` on a fresh checkout. Plan
   **artifact build steps** for the workflow (e.g. `setup-java` +
   `setup-gradle` + `./gradlew :app:distTar` for a Gradle dist), inserted at
   the marked anchor in **both** the `image` (scan) job — gated on
   `scan_decision` like the build they feed — and the `push-and-sign` job
   (both jobs build the image; step outputs and workspaces don't cross job
   boundaries). Include the planned steps in the workflow text that Step
   2.5's reviewers see.
2. **Is the pinned base image stale?** A pinned tag/digest ages: the Snyk /
   Trivy container gate this bootstrap installs scans the *pinned* bytes,
   so a months-old digest often fails the very first run on
   already-patched CVEs. Compare the `FROM` tag/digest against the
   registry's current tags (Docker Hub tags API for Hub images; if the
   registry can't be queried anonymously, skip the check and warn). If a
   newer same-line tag exists, **propose the bump as part of the bootstrap
   plan** — the user decides. If they decline (or the check was skipped),
   carry a prominent warning into the Step 5 checklist: the first image
   scan will likely fail on the stale base.

## Step 2.4: Gather workflow-replacement candidates

If the target repo already has workflows in `.github/workflows/` (e.g., a
hand-rolled `test.yml`, `ci.yml`, `lint.yml`) that are not part of the
planned generation set, the user usually wants the new workflow to subsume
them — but only after seeing what would be lost. Custom Python version
pins, apt-get system-dep installs, `timeout-minutes`, env vars, container
service definitions, etc., all live in user-authored workflows and DO NOT
live in our templates. Silently deleting them is the most expensive
bootstrap regret.

**Required action:** list every file under `.github/workflows/` in the
target repo. For each that is not part of the planned generation set:

1. Read its full content.
2. Tag it as `[REPLACE-CANDIDATE: <filename> — <one-line summary>]`.

The tagged set is fed into Step 2.5's idempotency-reviewer prompt; user
confirmation happens after the review surfaces what's at risk (see Step
2.5's aggregation step).

## Step 2.5: Plan Review (parallel agents)

Before writing any files, fan out three review agents **in parallel** in a
single message. They run against the **planned** output (template content
after placeholder substitution, but not yet written to disk).

Spawn all three in a single assistant turn with multiple `Task` tool calls:

| Agent | Model | What it reviews |
| --- | --- | --- |
| `bootstrap-security-reviewer` | fable | GH Actions permissions, secret references, runner-event safety, scan-gates-push, unpinned third-party actions |
| `bootstrap-config-consistency` | opus | Cross-references: Sonar keys, workflow job IDs ↔ branch-protection contexts, secret refs ↔ SETUP.md, language fragment ↔ detected languages |
| `bootstrap-idempotency-reviewer` | opus | For each existing file conflicting with a template, recommends skip/overwrite/merge |

Inputs to each agent are provided **in the agent's prompt**, not on disk
(files aren't written yet):

- Security reviewer: full text of each planned workflow file + the planned
  permission blocks + the runner choice (`ubuntu-latest` vs `self-hosted`).
- Consistency reviewer: full text of `sonar-project.properties`, the planned
  workflow file, `SETUP.md`, and the `checks` array `branch-protection.sh`
  would use given the resolved toolchain and the detection results. **On the §3l IaC path there is no
  `sonar-project.properties`** — pass the topic workflow (`kubernetes-ci.yml` or
  `opentofu-ci.yml`) and the `--iac-only`
  checks array (the single `gate` context) instead, and tell the reviewer the Sonar
  cross-references are intentionally absent, or it reports a plan that is
  correct by design as an inconsistency and returns `BLOCK`.
- Idempotency reviewer: for each entry in `existing_artifacts` from
  detection — the current on-disk content (read it) AND the planned
  template content. **Also pass the tagged `[REPLACE-CANDIDATE: ...]` set
  from Step 2.4.** Those won't appear in `existing_artifacts` because
  their filenames don't match our templates, but they're the most common
  source of "we silently lost a custom step" regret. The reviewer compares
  each candidate semantically against the planned `quality-*.yml` and
  surfaces what would be lost: Python version pins, system deps, custom
  timeouts, env vars, secret refs, container services. On the §3l IaC path,
  pass the topic as §3l's *Pass the topic to the idempotency reviewer* says.

Block on all three agents finishing. Aggregate their reports:

1. If any agent returns `Verdict: BLOCK` → present findings to the user, fix
   or override. Do not proceed to Step 3 without explicit user override.
2. If all return `PROCEED` or `PROCEED WITH WARNINGS` → surface a short
   summary to the user ("Plan review: 0 blockers, 2 warnings — proceeding").
3. For idempotency findings (including each replace-candidate from Step
   2.4): present per-file recommendations and confirm each `overwrite`,
   `merge`, or `delete` with the user before applying. **Default to
   keep-both for replace-candidates unless the user explicitly chose merge
   or delete** — least-destructive option. Example confirmation:
   *"Found `test.yml` with: Python 3.13, `apt-get install tesseract-ocr poppler-utils`, `timeout-minutes: 20`. Delete
   it, fold these into the new `quality-public.yml`, or keep both?"*

## Step 3: Generate Files

Use the templates in `<skill-base-dir>/templates/`. **Do NOT hand-write a
renderer** — the mechanical rendering (placeholder substitution + conditional
block stripping + leftover check) is done by the shipped, tested script
(#546):

```bash
"<skill-base-dir>/scripts/render.zsh" \
  --templates "<skill-base-dir>/templates" --out "<staging-dir>" \
  --project-name "<name>" --project-slug "<owner/repo>" \
  --project-key "<key>" --org-key "<org>" \
  --default-branch "<branch>" --languages "<a b c>" --primary "<primary>" \
  --static-analysis "<v>" --vulnerabilities "<v>" --code-scanning "<v>" \
  --approval "<human|approver>" \
  --python-version "<x.y>" --java-version "<n>" \
  --security-contact-email "<email-or-empty>" \
  --visibility "<public|private>" --docker "<true|false>" \
  --claude-plugin "<true|false>" --swift-build-system "<swiftpm|xcode>" \
  <template-relpath>...
```

Render into a **staging directory**, then apply the Step 2.5 idempotency
decisions when copying files into the repo. Pass only the flags whose
values you have — an unprovided value is never silently blanked: if a
selected template needs it, the script exits 1 listing the exact surviving
placeholder (GitHub `${{ ... }}` expressions and docker-metadata literals
like `{{version}}` are exempt by design). Spec defaults are built in
(`PYTHON_VERSION=3.12`, `JAVA_VERSION=21`, `COVERAGE_THRESHOLD=90`,
`DEFAULT_BRANCH=main`); `{{PYTHON_VERSION_COMPACT}}` and
`{{CODEQL_LANGUAGES}}` are derived automatically, and so are the four
toolchain-derived values (#1670) — each only when the toolchain flags it needs
were passed, so a quality template or `SETUP.md` rendered without the toolchain
fails loudly rather than guessing:

| Derived placeholder | Value |
| --- | --- |
| `{{RUNNER}}` / `{{SWIFT_RUNNER}}` | the quality workflows' runner rule, from `--static-analysis`: `self-hosted` / `[self-hosted, macos]` iff `sonarqube`, else `ubuntu-latest` / `macos-latest`. `codeql.yml` keeps its hard-coded `ubuntu-latest` — it renders only on public repos |
| `{{SAST_GATE}}` | the SAST gate Snyk Code defers to, from `--code-scanning`: CodeQL's `analyze (<lang>)` checks iff `codeql`, else the required `semgrep` check — on a **sole-Go** render (#2616) the semgrep stage of the required `gate` check instead |
| `{{REQUIRED_CONTEXTS}}` | `SETUP.md` §4's required-check list, one bullet per context, from all three toolchain flags plus `--languages` and `--docker`: `test-and-coverage`, the analyser's job, `trivy-fs` iff `trivy` (Snyk has no CI job), `semgrep`, `license-fs`, `pre-commit`, `no-cluster-deploy`, one `analyze (<lang>)` per CodeQL language iff `codeql`, and `image` iff a Dockerfile (D1 in #1670; a ko repo's `image` comes from `ko-image.yml`, which `SETUP.md` §4's `image` note covers). For a **sole-Go** render (render.zsh's own sole-Go derivation, #2615) the list is the sole-Go set instead (#2616): `gate`, the analyser's job, the `analyze (<lang>)` legs and `image` on the same conditions, plus `test-and-coverage` when `--languages` includes `swift` (its Swift job reports under that name and the gate runs no Swift). Either list adds `acceptance-seal` when `--acceptance-seal true` is passed, by §3g step 4's rule (#3851) |

Output is byte-identical across sessions for the same inputs.

**What stays your judgment:** WHICH templates apply (3a–3l below — except
the tool-scoped set, which is `toolchain-templates.zsh`'s, §3b —
dependabot-vs-renovate, per-language fragments), the idempotency decisions,
the `{{XCODE_SCHEME}}` resolution (`xcodebuild -list`, ask if ambiguous —
pass it via `--xcode-scheme`), `.gitignore` merging, the Swift `needs:`
rewiring below, and the #545 artifact-build-step insertion at the template
anchors (edit the rendered file after rendering).

The table below documents where each placeholder's **value** comes from:

| Placeholder | Value |
| --- | --- |
| `{{PROJECT_NAME}}` | display name — repo name from `gh repo view --json name` or the directory name. Use in titles, prose ("Contributing to X", "vulnerability in X"), and Sonar's `sonar.projectName`. |
| `{{PROJECT_SLUG}}` | `<owner>/<repo>` — full GitHub path. Use in URL contexts (`ghcr.io/<slug>`, `github.com/<slug>/security/advisories/new`, `scorecard.dev/viewer/?uri=github.com/<slug>`, cosign `--certificate-identity-regexp`). From `gh repo view --json nameWithOwner` or `<github_repo>` field of `detect-stack.sh`. |
| `{{PAGES_URL}}` | the repo's GitHub Pages site URL — **derived automatically** from `{{PROJECT_SLUG}}` (`owner/repo` → `https://owner.github.io/repo/`), never passed as a flag. Used by `mkdocs.yml.tmpl`'s `site_url` (§3h). |
| `{{PROJECT_KEY}}` | for Sonar — usually `<github-org>_<repo>` (SonarCloud convention) or `<repo>` (SonarQube) |
| `{{ORG_KEY}}` | initial value: `<github-org>`. **`setup-sonarcloud.sh` auto-detects the real SonarCloud org slug after token paste** (some accounts have a `-github` suffix) and patches `sonar-project.properties` in place. The placeholder here is the best-effort initial value; the script overrides it during automation. |
| `{{DEFAULT_BRANCH}}` | from `gh repo view --json defaultBranchRef` or `main` |
| `{{LANGUAGES}}` | space-separated **resolved** languages; **empty on the §3l IaC path** (`--languages ""`) |
| `{{PRIMARY}}` | the repo's **primary** type (its reason to exist) for `.maintenance.yml` — a language (`python`) or a topic (`claude-plugin`, `kubernetes`, `opentofu`). Determine: **(0)** if `--claude-plugin` resolves to `true` — the explicit flag, or its auto-detected default when `.claude-plugin/plugin.json` or `.claude-plugin/marketplace.json` is present → `claude-plugin`; **(1)** else if exactly one language was detected → that language (a detected language takes precedence over the kubernetes marker whatever `.maintenance.yml` records — the **mixed repo** is [#1193](https://github.com/timo-jakob/timos-claude-code-plugins/issues/1193), not this slice); **(2)** else if the **resolved** language set (after Q4) is **empty**, exactly one IaC topic marker fires — `is_kubernetes` or `is_opentofu` is `true`, not both (or, both `false`, the user confirmed Q4's empty-repo question, which is the kubernetes topic) — **and `.maintenance.yml` records no other `primary:`** (if it does, surface the conflict per §3l — never overwrite it silently) → that topic, `kubernetes` or `opentofu` (the IaC repo of §3l — a topic holds the primary slot, which the primary/auxiliary model already permits). Both markers `true` never reaches here: Q4 halts it (#1394). Resolved, not detected: a language the user names in Q4 takes branch (1), however empty detection was; **(3)** else (multiple languages) → **ask** the user which is primary (`AskUserQuestion`, options = the detected languages). Surface the chosen primary in the Step 2 plan ("Primary type: X") so the user confirms it there — it's a *declaration*, not a silent inference. |
| `{{GATE_COMMAND}}` | the repo's gate **command** on the §3l IaC path (#1604) and the Go path (#2122) — rendered into the gate workflow's last step (`.github/workflows/kubernetes-ci.yml`, `opentofu-ci.yml` or `go-ci.yml`), `hooks/pre-push` and `.maintenance.yml`'s `gate:` line. Resolve it as the **recorded** `gate:` value when `.maintenance.yml` already carries one, else the per-primary default: `make check` when the primary is `go`, else `make lint`. Read it with `yq -r .gate`; an absent key, `null` or a blank value is **not** a recorded value. Pass a recorded value via `render.zsh --gate-command`; without the flag render.zsh applies the same per-primary default itself (an explicit empty value is refused). |
| `{{STATIC_ANALYSIS}}` / `{{VULNERABILITIES}}` / `{{CODE_SCANNING}}` | the **resolved** toolchain from `resolve-tools.zsh` (*Resolve the toolchain*, #1651) — rendered into `.maintenance.yml`'s `tools:` block. Pass via `render.zsh --static-analysis` / `--vulnerabilities` / `--code-scanning`. No defaults: the block sits in the `TOOLCHAIN` block, kept on every path but §3l, so a language-path render that forgot them trips the leftover check. Not passed on the §3l IaC path. |
| `{{APPROVAL}}` | the **resolved** approval model from `resolve-approval.zsh` (*Resolve the approval model*, #1684) — `human` or `approver`, rendered into `.maintenance.yml`'s `approval:` line wherever *Resolve the approval model* runs. Pass via `render.zsh --approval`. No default, so a render that forgot it trips the leftover check; any other value is refused. |
| `{{COVERAGE_THRESHOLD}}` | always `90` |
| `{{PYTHON_VERSION}}` | from `detect-stack.sh` (`language_meta.python.version`) — parsed from `pyproject.toml`'s `requires-python`. Defaults to `3.12` when Python isn't detected or no `requires-python` is set. Substitute as-is (e.g., `3.13`). |
| `{{PYTHON_VERSION_COMPACT}}` | same as `{{PYTHON_VERSION}}` but with the dot stripped (e.g., `313`). Used in `ruff.toml`'s `target-version = "py{{PYTHON_VERSION_COMPACT}}"`. Compute as `language_meta.python.version.replace('.', '')`. |
| `{{JAVA_VERSION}}` | from `detect-stack.sh` (`language_meta.java.version`) — the JDK major (e.g. `21`, `17`). Defaults to the current LTS `21` when Java isn't detected or the build declares no toolchain (`language_meta.java.version_source == "default"`). Used in `setup-java`'s `java-version`. Substitute as-is. |
| `{{API_MAJOR}}` | multi-major adapter skeleton only (§3j, #694) — an old major `vN` from `detect-stack.sh`'s `live_majors` (e.g. `v1`). Render the skeleton once per old major with `--api-major`. `{{API_MAJOR_UPPER}}` (`V1`) is derived from it for the Java class name. |
| `{{XCODE_SCHEME}}` | Swift/Xcode only (`language_meta.swift.build_system == "xcode"`) — the scheme `xcodebuild test` runs. Resolve at render time via `xcodebuild -list -json` (take the single shared scheme; if several, ask the user which one carries the tests). Not used on SwiftPM repos — there the `SWIFT_XCODE` block is stripped and `swift test` needs no scheme. |
| `{{CODEQL_LANGUAGES}}` | comma-separated CodeQL language identifiers — map detected languages: `javascript` → `javascript-typescript`, `python` → `python`, `go` → `go`, `swift` → `swift`, `java` → `java`. Drop the codeql workflow entirely if the only detected language is one CodeQL does not support. |
| `{{ACCEPTANCE_INTERFACES}}` | comma-joined runtime interfaces from `detect-stack.sh`'s `interfaces` (#242), **minus `library`** — e.g. `cli` or `cli, web-ui`. Rendered inside literal brackets in the template (`interface: [{{ACCEPTANCE_INTERFACES}}]`, the `{{CODEQL_LANGUAGES}}` pattern) → a matrix leg per interface. Pass via `render.zsh --acceptance-interfaces`; **only** when rendering `acceptance.yml` (§3g). No default — omit it and the placeholder trips the leftover check, so the acceptance workflow is never rendered with an empty interface set. |
| `{{VITE_CONFIG_FILE}}` | React overlay only (§3k.5, #1967) — the file name of the Vite config at the repo root (`vite.config.ts`, `vite.config.mts`, `vite.config.js` or `vite.config.mjs`), which the React `vitest.config.ts` imports with its extension. Pass via `render.zsh --vite-config-file`; no default, so a React render that forgot it trips the leftover check, and any other value is refused. |
| `{{SECURITY_CONTACT_BLOCK}}` | substitute one of two blocks based on Q6 answer (security contact email). See below. |
| `{{APPROVER_LANG}}` | the resolved Approver language from Step 3e (`python` / `java` / `swift`) — used by `common/approver-policy-core.md.tmpl` for the `/development-<lang>:approve` and `<lang>-approver` references. Pass via `render.zsh --approver-lang`; only needed when rendering the Approver policy (#241). |

### Python-specific recommendation (when applicable)

If `language_meta.python.has_cov=false` from detection AND Python is in the
detected languages, **offer a confirmed, idempotent edit** to wire the coverage
prerequisite — the Python analogue of Step 4c's `build.gradle.kts` edit (a
CI/hook prerequisite the generated workflow and the coverage pre-push hook
depend on). Apply it **during Step 4, before the 4d bootstrap commit** (so the
dependency lands in that commit, exactly as 4c's does), following the same
confirmed-edit model:

1. **Determine what's missing.** If `pytest-cov` is already declared (in
   `[project.optional-dependencies].dev`, a `[dependency-groups].dev`, or
   `requirements-dev.txt`), print one line ("pytest-cov already declared —
   nothing to do") and skip — **do not** turn a satisfied check into a prompt
   or a TODO.
2. **Pick the edit target from what the project already uses**, then confirm
   before editing — show exactly what you'll add (`pytest-cov>=5.0.0`) and ask
   (a confirmed edit to the user's file, exactly as Step 4c is for
   `build.gradle.kts`):
   - `[dependency-groups].dev` (PEP 735) when the project declares dev deps
     there;
   - else `[project.optional-dependencies].dev` when `pyproject.toml` exists
     **and already has a `[project]` table**;
   - else append to `requirements-dev.txt` when it exists;
   - else **do not create a file or a `[project]` table** — this covers both a
     no-manifest repo and a `[build-system]`-only `pyproject.toml` (setup.py-
     driven) with no `requirements-dev.txt`, where adding
     `[project.optional-dependencies]` would introduce a `[project]` table with
     no `name` and break pip/build on a previously-working repo. Skip the edit
     and surface the Step 5 TODO below.
3. **Apply the missing entry only**, preserving the file's existing formatting;
   create the chosen dev-deps table only when its parent file already exists.
   **Capture the target file's exact pre-edit content first** — Step 4a.5 runs
   before this and may have left its own uncommitted fixups in `pyproject.toml`,
   so a failure must restore *that snapshot*, not `git checkout -- pyproject.toml`
   (which would discard the 4a.5 fixups the 4d commit still needs).
4. **Validate the file still parses** (for `pyproject.toml`) — `python3 -c
   "import tomllib, pathlib;
   tomllib.loads(pathlib.Path('pyproject.toml').read_text())"` (tomllib is stdlib
   on 3.11+; on an older interpreter, skip the parse check). No parse check is
   needed for a `requirements-dev.txt` append. If it fails, **restore the
   captured pre-edit content** and surface the wiring as the Step 5 TODO below
   instead of leaving the file malformed.

If the user **declines** the edit (or it was rolled back), surface it as a Step 5
(manual checklist) TODO instead:

> 🐍 **Add `pytest-cov` to your project's dev deps.** The generated workflow
> installs it inline in CI so coverage works there, but for local
> `pytest --cov` to work you need it in `[project.optional-dependencies].dev`
> or `[dependency-groups].dev` in `pyproject.toml`, or in your
> `requirements-dev.txt`. Recommended pin: `pytest-cov>=5.0.0`.

This mirrors Step 4c: the Java and Python coverage-prerequisite wiring now use
one consistent confirmed-edit model, rather than Java editing its build file
while Python only printed a TODO.

### Java-specific recommendation (when applicable)

> **Kotlin DSL only (family policy).** The Java/Spring plugins standardize
> on **`build.gradle.kts`** — one blessed build format, nothing to choose.
> Maven is not accepted, and a Groovy `build.gradle` must be converted to
> Kotlin DSL to be maintained (Step 4c offers the conversion). All wiring
> below is Kotlin DSL.

**Java build-system gate (do this first, from detection).** Read
`language_meta.java.build_system` and `language_meta.java.gradle_dsl`:

- **`build_system == "maven"`** → **reject the Java setup** with a clear
  message and skip all Java-specific generation + Step 4c: "This family is
  **Gradle + Kotlin DSL only** — Maven (`pom.xml`) isn't supported. Migrate
  to Gradle with a `build.gradle.kts`, then re-run /development:bootstrap."
  (Any non-Java languages detected still bootstrap normally.) Carry the
  rejection into the Step 5 checklist as a blocking item
  ([opinionated](https://timo-jakob.github.io/timos-claude-code-plugins/explanation/philosophy/#pillar-1)).
- **`gradle_dsl == "groovy"`** → Java is supported, but the build must be
  converted; **Step 4c** offers the Groovy→Kotlin conversion.
- **`gradle_dsl == "kotlin"`** → proceed normally.

If `java` is in the detected languages, the generated Gradle CI
(`./gradlew build jacocoTestReport`) and the pre-commit Spotless +
coverage-floor hooks **depend on `build.gradle.kts` applying the Spotless
and JaCoCo plugins**. Those plugins live in the build script — so without
them the **first CI run and the first `git push` both fail**
(`spotlessApply` / `jacocoTestReport` are unknown tasks; the coverage-floor
hook finds no JaCoCo XML). This is not optional polish: it's a prerequisite
for the very pipeline bootstrap just generated. So bootstrap **wires it for
you** — see **Step 4c**, a confirmed (you approve first), idempotent edit.
The canonical wiring 4c applies (Kotlin DSL):

```kotlin
plugins {
    id("com.diffplug.spotless") version "7.0.2"
    jacoco
}
spotless {
    java { googleJavaFormat() }
    // For Kotlin sources, also: kotlin { ktlint() }
}
tasks.jacocoTestReport {
    dependsOn(tasks.test)
    reports { xml.required = true }   // required by Sonar + diff-cover
}
tasks.test { finalizedBy(tasks.jacocoTestReport) }
```

**When the project uses gRPC / Protocol Buffers** (has `.proto` files),
Step 4c also adds the generated-sources coverage exclude so stubs don't
skew the gate:

```kotlin
// Top-level afterEvaluate — NOT nested inside `tasks.jacocoTestReport { }`.
// `tasks.test { finalizedBy(tasks.jacocoTestReport) }` realizes the report task
// after the project is evaluated; registering an afterEvaluate from inside a
// realized task block then fails ("project already evaluated"). At project scope
// it runs in the valid context, after the source-set class dirs are populated.
afterEvaluate {
    tasks.jacocoTestReport {
        classDirectories.setFrom(classDirectories.files.map {
            fileTree(it) { exclude("**/build/generated/**") }
        })
    }
}
// The Sonar side (sonar.coverage.exclusions=**/build/generated/**) is
// already in the generated sonar-project.properties.
```

Whether `build.gradle.kts` may be edited at all is the one line the rest of
bootstrap won't cross — **application logic and custom build config stay
the user's**. Step 4c's edit is scoped narrowly to the CI-prerequisite
plugins above, only with explicit confirmation, and it **skips anything
already applied** (so a repo that already has Spotless/JaCoCo gets no edit
and no prompt — a satisfied check produces nothing, not a TODO).

The remaining items below are **recommendations**, surfaced in Step 5 only
when genuinely outstanding — bootstrap does *not* auto-apply them (each is a
structural / architectural choice the user owns). **Gate every one on what
is actually missing; never print a recommendation for something already in
place.**

- **Build-driven versioning (nebula-release).** The generated
  `.github/workflows/release.yml` derives the version from git tags via the
  nebula plugin and assumes **no hardcoded `version = '...'`**. Recommend
  this **only when nebula isn't already applied** (check the build script;
  `language_meta` / the gather may also report it). When it's already wired,
  print **nothing** — it is not a follow-up.

  > ☕ **Adopt build-driven versioning (nebula-release).** Remove any
  > hardcoded `version = "..."` and apply the plugin (Kotlin DSL):
  >
  > ```kotlin
  > plugins {
  >     id("com.netflix.nebula.release") version "<latest>"
  > }
  > ```
  >
  > Then `./gradlew final -Prelease.scope=minor` cuts a release;
  > `./gradlew currentVersion` shows the derived version.

- **Full gRPC/protobuf code generation** (only when `.proto` files exist
  *and* the `com.google.protobuf` plugin isn't already wired). This is a
  structural choice (protoc + the gRPC plugin, transport deps) — recommend,
  don't auto-apply. The `java-grpc-advisor` audits it on each maintenance
  run. When the project already wires it (like tick-client-snapper), print
  nothing.

  > ☕ **Wire gRPC/protobuf code generation** via the `com.google.protobuf`
  > Gradle plugin (`protoc` + the gRPC plugin) so the generated stubs are
  > produced by the build from your authoritative `.proto` contract. See
  > `java-grpc-advisor` for the canonical block.

- **Optional — Gradle dependency locking** (the "built-in" half of
  dependency hygiene, alongside the Snyk App): add
  `dependencyLocking { lockAllConfigurations() }` and run
  `./gradlew dependencies --write-locks` to commit a `gradle.lockfile`.

### `{{SECURITY_CONTACT_BLOCK}}` substitution

Handled by `render.zsh` from `--security-contact-email` (pass the flag with
an empty value when Q6 was left blank — omitting it entirely leaves the
placeholder to the leftover check). If the user provided an email in Q6, it
substitutes the following block (4-space indented to fit the existing
markdown list level):

```text
   Email **<email-from-Q6>**. For sensitive material, include the line
   "Please respond via a private channel" in your subject so we route the
   reply appropriately.
```

If the user left Q6 blank, substitute this block instead:

```text
   No email channel is configured for this project. If you cannot reach us
   through GitHub Security Advisories, open a public issue *only* with the
   description "request to contact maintainers privately about a security
   matter" — do not include vulnerability details — and a maintainer will
   follow up over a private channel.
```

### Block stripping in templates

Several templates carry conditional blocks delimited by `# --- TAG-START ---`
and `# --- TAG-END ---` markers (including the surrounding comment lines).
`render.zsh` strips them mechanically from its flags (this table is the
keep-rule reference it implements; tag spellings normalize `-` to `_`, so
the pre-commit template's `CLAUDE-PLUGIN` matches `CLAUDE_PLUGIN`). Kept
blocks retain their marker lines, except `SOLE_GO`'s, `NOT_SOLE_GO`'s and
`NOT_GO`'s. The script **fails loudly on a tag it doesn't know** — when adding a new tag to a template, teach
`render.zsh`'s `keep_block` its rule (and `tests/render.bats` the case)
in the same PR:

| Tag | Keep when |
| --- | --- |
| `JAVASCRIPT` | javascript detected |
| `PYTHON` | python detected |
| `GO` | go detected |
| `NOT_GO` | go not detected (#2869) — wraps the `pre-commit` job's `pre-commit/action` step, which a Go render replaces; its marker lines are never emitted, so a render without Go is byte-identical to one without the tag |
| `JAVA` | java detected |
| `LINUX_TESTS` | any of javascript / python / go / java detected (the Linux `test-and-coverage` job — Swift has its own macOS job instead) |
| `SWIFT` | swift detected (in the quality workflows this is the whole macOS `test-and-coverage-swift` job) |
| `SWIFT_SWIFTPM` | swift detected AND `language_meta.swift.build_system == "swiftpm"` |
| `SWIFT_XCODE` | swift detected AND `language_meta.swift.build_system == "xcode"` |
| `DOCKER` | Dockerfile detected |
| `PUBLIC` | visibility == public — wraps only `SETUP.md`'s public-only parts (OpenSSF Scorecard, the Snyk import-while-public sentence) |
| `SONARCLOUD` | `--static-analysis sonarcloud` (the `sonarcloud` job + noop, `SETUP.md` §2) |
| `SONARQUBE` | `--static-analysis sonarqube` (the `sonarqube` job + noop, `SETUP.md` §3) |
| `SELF_HOSTED` | `self_hosted_runner` — `--static-analysis sonarqube` (the self-hosted `semgrep` shape, `SETUP.md`'s self-hosted-runner section) |
| `HOSTED` | its complement — `--static-analysis` is anything but `sonarqube`, `none` included (the private workflow's GitHub-hosted `semgrep` container and the pre-commit job's `SKIP: trivy-fs`, #2121) |
| `SNYK` | `--vulnerabilities snyk` (the `image` job's Snyk container scan, `SETUP.md` §2b; Snyk has no CI job of its own) |
| `TRIVY` | `--vulnerabilities trivy` (the `trivy-fs` job + noop, the `image` job's Trivy scan, the pre-commit `trivy-fs` hook, `SETUP.md`'s `brew install trivy`) |
| `CODEQL` | `--code-scanning codeql` |
| `DEFERRED_STATIC_ANALYSIS` / `DEFERRED_VULNERABILITIES` / `DEFERRED_CODE_SCANNING` | that category is `none` (#2121) — its entry in `SETUP.md`'s deferred-tools block; `DEFERRED_VULNERABILITIES` also carries the secrets table under `SETUP.md`'s *Add secrets to GitHub* heading and the `image` job's scanner-less `container_re` |
| `DEFERRED_TOOLS` | any category is `none` — `SETUP.md`'s `DEFERRED-TOOLS-START`/`END` block, omitted when nothing is deferred |
| `CLAUDE_PLUGIN` | `--claude-plugin true` |
| `STYLEGUIDE` | `--styleguide true` — `.gitmodules` declares the `styleguide` submodule once §3k.5a has run (#3016): the `gitsubmodule` entry in `.github/dependabot.yml` and the `## Read the styleguide before UI changes` section of `CLAUDE.md` |
| `ACCEPTANCE_SEAL` | `--acceptance-seal true` — §3g step 4's rule (#3851): `SETUP.md` §4's note on the `acceptance-seal` context |
| `SURFACE_CLI` | `cli` in `--acceptance-interfaces` |
| `SURFACE_REST` | `rest` in `--acceptance-interfaces` |
| `SURFACE_WEB_UI` | `web-ui` in `--acceptance-interfaces` |
| `SURFACE_GRPC` | `grpc` in `--acceptance-interfaces` |
| `GATE` | `--primary` is a gate primary — `kubernetes` (the §3l IaC path), `opentofu` or `go`, render.zsh's `gate_primaries` set, matched exactly (gates `.maintenance.yml`'s `gate:` line, #1604, #2425, #2122) |
| `TOOLCHAIN` | `--primary` is anything but an IaC topic (gates `.maintenance.yml`'s `tools:` block, #1651, and `SETUP.md` §4's `{{REQUIRED_CONTEXTS}}` list, #1670 — §3l renders no quality workflow, so it declares no toolchain) |
| `SOLE_GO` | the repo is **sole-Go** — `is-sole-go.zsh --primary <p> --languages "<l>"` exits 0: primary `go` and none of `javascript`, `python` or `java` (Swift does not count), read from render.zsh's own `--primary` and `--languages` (#2615); a render without `--languages` is not sole-Go. Wraps `go-ci.yml`'s Sonar jobs. **Its marker lines are never emitted, kept or stripped** |
| `NOT_SOLE_GO` | its complement (#2615) — wraps the quality workflows' and noops' Sonar jobs; its marker lines are never emitted either, so a non-sole-Go render is byte-identical to one without the tag |

The `SURFACE_*` tags (#766) gate the docs templates' per-interface nav/MOC
entries (§3h); when `--acceptance-interfaces` isn't passed at all, every
`SURFACE_*` block is stripped. **Markdown templates** spell the markers as
HTML comments — `<!-- --- TAG-START --- -->` / `<!-- --- TAG-END --- -->` —
because a `# --- … ---` line would render as a Markdown heading; the
stripping rules are identical, and a kept block's HTML-comment markers are
invisible on the rendered page.

The per-tool tags (#1670) — `SONARCLOUD`, `SONARQUBE`, `SELF_HOSTED`, `SNYK`,
`TRIVY`, `CODEQL` — are kept iff that tool is in the resolved toolchain passed
as `--static-analysis` / `--vulnerabilities` / `--code-scanning`; with none of
those flags (the §3l IaC path) every one of them strips, `HOSTED` and the
`DEFERRED_*` tags included. A category resolved to `none` keeps **none** of its
tool blocks (#2121): no job or noop, no config file, no setup section. `render.zsh` refuses a
value outside its category's set, and the two combinations `resolve-tools.zsh`
rejects (public + sonarqube, private + codeql), so a typo can never silently
strip a tool's jobs.

If a tag does not apply, the script deletes the START line, the END line,
and everything between them, then collapses any run of 3+ consecutive blank
lines down to one — adjacent stripped blocks otherwise leave a blank-line
pileup that fails the repo's yamllint (`empty-lines: max 2`).

**Swift job wiring (quality workflows).** Swift's lane is a separate
`test-and-coverage-swift` job on a macOS runner (`{{SWIFT_RUNNER}}`:
`macos-latest` on GitHub-hosted runners, a self-hosted runner labelled `macos`
when the toolchain is self-hosted) rather than steps in the
Linux job — `xcodebuild`/`xcrun` don't exist on Linux. Its `name:` is
`test-and-coverage`, so branch protection's required contexts are
unchanged. Render rules:

- **Swift-only repo**: the `LINUX_TESTS` block is stripped; update the
  analyser job's (`sonarcloud` or `sonarqube`)
  `needs: test-and-coverage` to `needs: test-and-coverage-swift`.
- **Swift + another test-lane language** (rare): keep both jobs, rename the
  Swift job's uploaded artifact (e.g. `coverage-reports-swift`) — two
  uploads must not share one artifact name — and, unless the repo is
  sole-Go (whose analyser job is `go-ci.yml`'s and takes no wiring), extend
  the analyser's `needs:` to both jobs and add a matching second download
  step.
- GitHub-hosted macOS minutes are free on public repos but bill at 10×
  Linux on private ones — say so in the Step 2 plan when a private repo on
  SonarCloud (GitHub-hosted runners) has Swift, so the runner cost is a
  conscious choice. A private repo on SonarQube runs the Swift job on its own
  self-hosted `macos` runner instead.
- The app-vs-container check separation applies unchanged: the `image`
  job stays path-conditional, so a Swift app PR is never blocked by
  Docker base-image findings.

### `.gitignore` merging

When the target repo already has a `.gitignore`, do **not** simply append
the language fragment — that produces a noisy diff full of duplicate
patterns the user already had. Use the deduping helper:

```bash
"<skill-base-dir>/scripts/merge-gitignore.sh" \
  "<target-repo>/.gitignore" \
  "<skill-base-dir>/templates/languages/<lang>/gitignore" \
  > /tmp/to-append.txt
```

`merge-gitignore.sh` reads the existing `.gitignore`, strips out any
pattern lines from the fragment that already match (exact-string
comparison, whitespace-trimmed), and emits the remaining lines —
preserving comments and blank lines from the fragment so the appended
block stays readable.

Wrap the helper's output in a short header comment so a future reader
knows where the appended entries came from:

```text
# <blank line>
# --- added by /development:bootstrap (Python fragment, deduped) ---
<helper output here>
```

If the target repo has no `.gitignore` yet, copy the language fragment
as-is (the helper handles that case too — pass a non-existent path as
the first arg and it emits the fragment unchanged).

### 3a. Common artifacts (both paths)

Copy from `templates/common/`:

- `.pre-commit-config.yaml` (merge language-specific hooks based on the **resolved** languages; keep the
  `CLAUDE_PLUGIN` block only when `--claude-plugin true`) — **not on the §3l IaC path**, whose hook is the
  version-controlled `hooks/pre-push` (#1604)
- **Dependency updates — pick ONE:**
  - default → `.github/dependabot.yml` (add an `updates:` entry per detected language ecosystem). Render it with
    `--styleguide true` exactly when `.gitmodules` declares the `styleguide` submodule once §3k.5a has run, else
    `--styleguide false`, so it gains one `gitsubmodule` entry (directory `/`, weekly) for a mounted styleguide and
    none otherwise — on a re-run too. On a React repo, render it after §3k.5a.
  - `--claude-plugin true` → copy `renovate.json` instead (static, no substitution) and **do NOT render
    `.github/dependabot.yml`**. A plugin repo is templates, not production dependency manifests; Renovate's
    github-actions manager (plus the `.tmpl` customManager in the config) covers its real moving surface.
  - **the repo already has a `renovate.json`** (a downstream app already on
    Renovate) → keep it; ask before adding Dependabot and **don't run both**
    (dueling bots create duplicate PRs). Do **not** render
    `.github/dependabot.yml`. Leave the config's substance alone, but if it
    `extends` the **deprecated `config:base`** preset, **offer a confirmed
    one-line swap** to `config:recommended` (Renovate renamed it; `config:base`
    is deprecated) — safe and opt-in. If declined, surface it as a Step 5 TODO.
- `.github/workflows/gitleaks.yml` (static copy — secret-scanning CI for **every** repo; defense in depth behind the
  gitleaks pre-commit hook. Note: repos owned by a GitHub Organization need a `GITLEAKS_LICENSE` repo secret — see the
  workflow comment.) **Not for a sole-Go repo**, whose gate runs gitleaks (§3b's sole-Go subtraction, #2617).
- `.github/workflows/template-drift-watch.yml` (render `common/.github/workflows/template-drift-watch.yml.tmpl` —
  substitute `{{CLAUDE_PLUGINS_REPO}}`). Scheduled (monthly) watcher for **every** repo: checks this repo's rendered
  files against the latest plugin templates and opens a tracking issue naming the fixes a re-bootstrap would deliver
  (#402). Unlike the approver, it tracks the moving `main` tip — drift means "newer templates exist". Stamp a provenance
  marker (Step 3.6) so it is itself drift-tracked.)
- `scripts/check-no-cluster-deploy.zsh` + `.github/workflows/no-cluster-deploy.yml` (#1206) — the **direct-to-cluster
  gate**, the application-repo half of the promotion contract #1189 states: the infrastructure repo is the only path to
  a cluster, so an application repo publishes versioned immutable images and never writes to a cluster itself. The
  checker (static copy from `common/scripts/`, `chmod +x`) scans `.github/workflows/**` for a step whose `run:` body
  invokes a cluster-writing command (`kubectl apply|create|replace|patch|delete`, `kubectl rollout restart`, `kubectl
  set image`, `kubectl scale`, `helm install|upgrade|rollback|uninstall`, `argocd app sync|create|set`, `flux
  reconcile|bootstrap`, and `helm delete|del|un` as documented aliases of `uninstall`) and exits 1 naming the file, job,
  step and command. **Three exemptions**, all in the checker's header: a job that stands up its **own** ephemeral
  cluster (`kind`/`k3d`/`minikube`/`ctlptl`), job-scoped — exempting the cluster-writing steps **at or after** the
  creating step, including the rest of that step's own body — keyed on the **earliest** creator in the job
  and its condition, so an unconditional one exempts every cluster-writing step at or after it, while one
  carrying an **`if:` guard exempts only a step carrying the byte-identical
  condition**, because the branch-per-environment shape (`if: pull_request` stands up kind, `if: ref == main`
  deploys) is exactly what this gate exists to catch, so a differing condition fails closed (both steps
  guarded alike keeps the exemption, and is the usual integration shape); a **command** carrying a **real dry-run value**
  (bare `--dry-run`, `--dry-run=client|server|true`, or the separate-argument `--dry-run client|server` — note that
  `--dry-run=none` and `--dry-run=false` mean the OPPOSITE and do **not** exempt), command-scoped (not step-scoped — a
  step-wide test would let one `--dry-run` silence every real deploy beside it, which is the standing escape hatch
  the checker's header forbids); and, repo-wide, a `.maintenance.yml` recording `primary: kubernetes`. There is
  deliberately **no escape hatch** — a repo with a genuine exception changes the check in a reviewed PR.
  Render `common/.github/workflows/no-cluster-deploy.yml.tmpl` (substitute `{{DEFAULT_BRANCH}}`) and stamp a provenance
  marker on **both halves** (Step 3.6) — the checker holds the command set, so it is the half that actually goes stale.
  Its `no-cluster-deploy` job becomes a **required context** (Step 4b) **when BOTH halves are on disk** — the script
  probes for the workflow *and* the checker, and warns-and-omits otherwise, so a repo predating this gate is never
  wedged at `expected`. It therefore
  carries **no `paths:` filter** either — a path-conditional required check sits at `expected` forever on every PR that
  misses the paths. **Not emitted on the
  §3l IaC path**: an infrastructure repo is the one place a cluster write belongs. On a **sole-Go** repo only the
  checker renders: its gate runs it, so the workflow is skipped (§3b's sole-Go subtraction, #2617).
  > **The repo-wide exemption reads `primary:` as a GRANT, which §3l's rule does not.** §3l and the `{{PRIMARY}}` table
  > let a recorded primary only *veto* the IaC path, never *grant* it; the checker runs inside a consumer repo with no
  > detector to consult, so it reads the human-approved record as a declaration. The consequence to watch for, judged
  > against the **final** on-disk value rather than the one you found on entry — this same step rewrites
  > `.maintenance.yml` from `{{PRIMARY}}`, whose branch (1) resolves a detected language *whatever the file recorded*.
  > So **after Step 3 has
  > written `.maintenance.yml`, re-read its `primary:`**. If it still reads `kubernetes` while this pair was rendered
  > (the user declined the overwrite at idempotency rule 3, or the file was left untouched), the required context is
  > installed but **permanently no-op**, because every run prints `EXEMPT` and scans nothing: say so in the Step 5
  > report and name the fix — correct the record, or wait for #1193. If Step 3 wrote the detected language, the gate is
  > live and no warning is due.
- `.gitleaks.toml` (static copy — gitleaks config used by **both** the pre-commit hook and the CI workflow; allowlists
  documented false positives like `curl -u "$VAR"` examples in `SETUP.md`).
- `scripts/update-claude-plugins.zsh` (static copy from `common/scripts/`, `chmod +x`). A one-command helper that
  refreshes the `timos-claude-code-plugins` marketplace and updates its installed plugins to the latest version
  **without changing which plugins are enabled/disabled** (#404). Run it before a `/development:maintenance` run to be
  sure you're on the latest maintenance behavior + templates. Static (no substitution); not drift-tracked.
- `.github/ISSUE_TEMPLATE/feature.yml`, `enabler.yml`, `bug.yml`, `idea.yml` — the four issue-type forms, each
  applying exactly its one `type:` label (ARCHITECTURE.md, *Issue types*; the labels are created in Step 4b.5).
- `.github/PULL_REQUEST_TEMPLATE.md`
- `CONTRIBUTING.md`
- `SETUP.md` (manual steps the user must do after bootstrap)
- `CLAUDE.md` (shift-left agent guidance — append a section if one already exists). Render it through `render.zsh`
  with `--styleguide true` exactly when `.gitmodules` declares the `styleguide` submodule once §3k.5a has run,
  whether or not this run renders `.github/dependabot.yml`, so its `STYLEGUIDE` block — the
  `## Read the styleguide before UI changes` section — is kept only for a mounted styleguide. Never append that
  block to an existing `CLAUDE.md`: it gets the section from §3k.5a's script instead, appended once.

  *State D — the decision-rights rule's adoption gap (#2905).* The template's
  `## Who decides what` section is the decision-rights rule: it tells every
  session in the repo, not only `/development:refine-issue` and
  `/development:resolve-issue` runs, which questions go to the human and which
  it decides itself. `CLAUDE.md` is a scaffold file, never stamped, so the drift
  detector cannot see a repo bootstrapped before the section existed. **Run the
  check in every State D run, before any of steps 3, 4 and 5 ends the run** —
  step 5a's no-drift stop included, since an older repo with no other gap is
  this gap's usual case:
  `"<skill-base-dir>/scripts/claude-md-decision-rights.zsh" check --claude-md "<repo-path>/CLAUDE.md"`,
  with the absolute path. Exit 0 means the rule is present and there is nothing
  to do; exit 1 is the **adoption gap** — report it in the Step 2 plan as
  "`CLAUDE.md` lacks the decision-rights rule" and, on confirmation, run the
  same script's `apply --claude-md "<repo-path>/CLAUDE.md" --template
  "<skill-base-dir>/templates/common/CLAUDE.md.tmpl"`. It appends the
  template's section and leaves every existing byte of the file unchanged, so a
  customised `CLAUDE.md` keeps its customisations. Exit 3 (no `CLAUDE.md`) is
  not this gap: the missing-file gap-fill renders the whole template, rule
  included. Exit 2 is your own malformed call, a `--template` path that does
  not exist included: fix it and re-run. An `apply` exit 4 means the shipped
  template lost its section or holds an unrendered placeholder, and an exit 5
  that the file or the template could not be read or written: report either as
  an outstanding Step 5 item and install nothing.
- `.gitignore` (merge language fragments from `templates/languages/<lang>/gitignore` — see `.gitignore` merging
  below)
- `.editorconfig` (cross-editor whitespace + encoding settings)
- `.yamllint` (YAML lint config — line-length 120, GitHub Actions `on:` allowed; used by the `yamllint` pre-commit
  hook and any YAML CI). Static copy, no substitution.
- `.maintenance.yml` (render `.maintenance.yml.tmpl` — substitute `{{PRIMARY}}`, `{{APPROVAL}}`). Declares the repo's
  primary type so `/development:maintenance` treats it as primary and everything else as auxiliary (ARCHITECTURE.md
  "Primary / auxiliary model"), and `approval:` (*Resolve the approval model*, #1684). On the §3l IaC path and a Go
  primary (#2122) it records `gate:`, the gate command (#1604): an existing `.maintenance.yml` **without** a `gate:`
  key gets the line appended — idempotency rule 3 with `merge` as the recommendation, since no existing value changes;
  an existing `gate:` value is **left alone** byte-for-byte and is the `--gate-command` value for this run's workflow
  and hook renders, so a consumer who renamed the command keeps the name. Off §3l (Go too) it records `tools:` (#1651).
- `LICENSE` — only if missing, ask which license (default MIT)
- `trivy.yaml` (shared Trivy config — license + vuln + secret + misconfig scanners; license policy customizable per project)
- `.github/SECURITY.md` (vulnerability disclosure policy — substitute `{{SECURITY_CONTACT_BLOCK}}` per Q6 answer)

**3a.1. Linked docs repository (`--docs-repo`, #3355).** Links a docs repository
the repo owner controls — the one holding the target architecture, say — as a
git submodule pinned to its newest version tag, marked `reference-docs = true`
in `.gitmodules` (ARCHITECTURE.md, *Linked reference documents*), and binds such
links in `CLAUDE.md`. Bootstrap ships no URL of its own and asks for none.

**Trigger.** `--docs-repo <url>`. Without the flag and with no marked submodule,
the plan mentions neither the link nor the section and nothing changes. A marked
submodule is one whose key git reads as true in
`git config -f .gitmodules --type=bool --get-regexp '^submodule\..*\.reference-docs$'`.

**Plan (Step 2).** With `--docs-repo <url>` the plan's `Linked docs:` line lists
the link (`.gitmodules` and `linked-docs/`) and the `CLAUDE.md` section.

**Run the script** in Step 3, once `CLAUDE.md` exists — after §3a's render of it
— from the repository root, with absolute paths:

```bash
"<skill-base-dir>/scripts/link-reference-docs.zsh" apply --repo-dir "<repo-path>" --url "<url>"
```

- **`apply` exit 0, `linked`** — the submodule is at the mount, checked out at
  the newest version tag, `.gitmodules` carries the key and no `branch` line, and
  both are **staged, never committed**: they land in bootstrap's one commit (4d).
  A re-run, or a submodule of that URL that only lacked the key, contacts no
  remote and keeps its pin. Then run `apply-section` — only after `apply`
  printed `linked`, never in the same shell call as `apply`:

  ```bash
  "<skill-base-dir>/scripts/link-reference-docs.zsh" apply-section --claude-md "<repo-path>/CLAUDE.md" \
    --template "<skill-base-dir>/templates/common/claude-md-linked-reference-docs.md.tmpl"
  ```

- **`apply` exit 3, 4, 5, 6 or 7** — a stop: the URL cannot be reached
  (credentials the session lacks included — the script never prompts), the
  repository has no version tag, the mount exists and is not a submodule of that
  URL, `--repo-dir` is not the root of a git work tree, or a git step failed and
  was undone. The script changed nothing. The Step 5 summary names the URL and
  the reason (its stderr line), **no section is appended**, and the rest of
  bootstrap continues.
- **exit 2** — a usage error. A `--docs-repo` value that is not absolute is the
  user's and is never rewritten: it is the stop above, its reason the first
  stderr line. Any other exit 2 is your own malformed call: fix it and re-run.
- **`apply-section`** takes the exit codes of the decision-rights rule's `apply`
  (*State D — the decision-rights rule's adoption gap*, §3a): exit 0 `applied` or
  `present`; exit 4 or 5 is an outstanding Step 5 item.

**State D.** A repo with a marked submodule whose `CLAUDE.md` lacks the section
is an **adoption gap**, closed like the decision-rights one: run
`link-reference-docs.zsh check-section --claude-md "<repo-path>/CLAUDE.md"` in
every State D run that has a marked submodule, before any of steps 3, 4 and 5
ends the run. Exit 1 is the gap — report it in the Step 2 plan as "`CLAUDE.md`
lacks the linked reference documents section" and, on confirmation, run
`apply-section` as above. With `--docs-repo <url>`, also run `check` with the
same `--repo-dir` and `--url` (it contacts no remote): exit 1 offers the link in
the plan, and `apply` closes it on confirmation; exit 0 needs nothing; exit 5 or
6 is the same stop as `apply`'s — the link is not offered, `apply` is not run,
and the URL and the reason are reported: in the Step 5 summary, or with the
no-drift stop's message when the run ends there.

A further docs repository is linked by running `link-reference-docs.zsh apply` with `--path <mount>`. The
`styleguide/` submodule of §3k.5a is mounted by its own script, does not carry the `reference-docs` key and is not
a linked docs repository: the `## Linked reference documents` section does not cover it.

A further docs repository mounted with `--path <mount>` is not excluded from the JavaScript gate automatically: the
templates exclude only `linked-docs/` (§3d, #3417). Bootstrap never passes `--path`, so its owner runs that `apply`
by hand and, in the same change, adds the mount to `.prettierignore`, the eslint ignores and the vitest exclude.

**Dependabot.** Where `.github/dependabot.yml` carries a `gitsubmodule` entry, Dependabot may propose a move of a
linked docs repository's pin, and such a PR is closed, not merged, because the pin moves to version tags only.

### 3b. Tool-scoped artifacts (the resolved toolchain, #1670)

WHICH of `templates/public/` and `templates/private/` render is keyed on the
**resolved toolchain** (*Resolve the toolchain*), never on visibility alone. The
file-level map is the shipped script's, never re-derived here — render exactly
what it prints, with the same toolchain flags:

```bash
"<skill-base-dir>/scripts/toolchain-templates.zsh" --visibility <public|private> \
  --static-analysis <v> --vulnerabilities <v> --code-scanning <v>
```

It prints one template relpath per line (exit 0), refuses the two combinations
`resolve-tools.zsh` rejects (exit 1 — unreachable after an exit-0 resolution),
and exits 2 on a malformed invocation (fix it and re-run). What it selects:

| Resolved | Renders |
| --- | --- |
| every combination | `.github/workflows/quality-<visibility>.yml` + its `-noop` companion — the file names stay keyed on visibility, so an existing repo's workflow never moves; a **sole-Go** repo drops both unless a Dockerfile or `swift` keeps them (the sole-Go subtraction below) |
| public | `.github/workflows/scorecard.yml` (OpenSSF Scorecard — weekly supply-chain health check; public-only because the score is publicly visible) |
| `sonarcloud` | the SonarCloud `sonar-project.properties` (`templates/public/`) |
| `sonarqube` | the SonarQube `sonar-project.properties` (`templates/private/`), `infra/sonarqube/docker-compose.yml`, `infra/sonarqube/README.md` |
| `self_hosted_runner` (iff `sonarqube`) | `infra/github-runner/README.md` |
| `snyk` | `.snyk` |
| `trivy` | no file of its own — `trivy.yaml` is common (§3a) |
| `codeql` (public only) | `.github/workflows/codeql.yml` + `codeql-noop.yml`, on their hard-coded `runs-on: ubuntu-latest` |
| `none` (any category, #2121) | no file of its own — the quality workflow and its noop still render, all three `none` included |

A template's tree (`public/`, `private/`) is where it was first written, not a
visibility rule: a private repo on SonarCloud renders
`public/sonar-project.properties.tmpl`. Every file deploys at its path relative
to its tree.

**The sole-Go subtraction (#2617).** For a **sole-Go** repo (`is-sole-go.zsh`
exits 0, #2615) the gate in `go-ci.yml` runs every source-only check (#2614), so
Step 3 renders and copies **none** of the templates this prints — in §3a, §3b,
§3h and §3i alike:

```bash
"<skill-base-dir>/scripts/sole-go-skipped-templates.zsh" --primary <primary> \
  --languages "<languages>" --visibility <public|private> --docker <true|false>
```

It prints one template relpath per line (exit 0), and nothing for a repo that is
not sole-Go. Exit 2 is your own malformed call: fix it and re-run. Exit 1 means
`is-sole-go.zsh` failed: stop and relay its message. For a sole-Go repo it always
prints `gitleaks.yml`, `no-cluster-deploy.yml`, `docs.yml`, `contracts-lint.yml`
and `contracts-semver.yml`. It prints both quality files too, unless a Dockerfile
or `swift` keeps them: a Dockerfile for the Docker lane (`image` and
`push-and-sign`, the noop `image` only), and `swift` for the
`test-and-coverage-swift` job and the noop's `test-and-coverage`, which report the
`test-and-coverage` check #2616 still requires for Go+Swift. Inside the kept
files, `render.zsh`'s `NOT_SOLE_GO` tags strip the folded jobs (§3c).
`toolchain-templates.zsh` keeps its contract; subtract this set from what it
prints. Everything else still renders, `scripts/check-no-cluster-deploy.zsh`,
`.github/scripts/check-contracts-semver.sh`, `.spectral.yaml`, `docs-deploy.yml`,
`docs-publish.yml` and `spec-publish.yml` included. A re-run deletes no file
(#2126 owns removal); Step 5 reports what is left over.

**A sole-Go render stops unless Step 4b will narrow (#2617).** Before Step 3
renders a sole-Go repo, check that the recorded `gate:` in `.maintenance.yml` is
absent or `make check` (read as `{{GATE_COMMAND}}`'s row reads it), and that the
`.pre-commit-config.yaml` this run writes or keeps carries the `id: semgrep` hook
(bootstrap's own `common/.pre-commit-config.yaml.tmpl` ships it). If either
fails, stop and render nothing, because the gate would not run the folded checks
and Step 4b's branch protection would require checks no workflow reports. Name
the fix: restore `gate: make check`, or add the semgrep hook from that template,
then re-run. This same run renders `go-ci.yml` and `scripts/go-gate.zsh`, so
only an older repo can still reach Step 4b's sole-Go fallbacks, and it still
carries its old workflows.

### 3c. The quality workflows are composed per tool

Inside the files, `render.zsh`'s per-tool block tags compose the jobs from the
same toolchain flags (*Block stripping in templates*):

- the analyser's job — `sonarcloud` or `sonarqube` — and its noop; none for
  `static_analysis: none`; for a **sole-Go** repo (#2615) the job is
  `go-ci.yml`'s instead, and neither the quality workflow nor its noop carries
  one (`NOT_SOLE_GO`, below);
- `trivy-fs` + its noop iff `trivy`; Snyk has **no** CI job (its GitHub App
  does the scanning), so `snyk` adds none, and neither does `none`;
- the `image` job's scanner (only with a Dockerfile): the Snyk container scan iff
  `snyk`, the Trivy image scan iff `trivy`, no scan step for
  `vulnerabilities: none` (the job still builds the image and reports `image`);
- every job's runner from `{{RUNNER}}` / `{{SWIFT_RUNNER}}`: self-hosted iff
  `sonarqube` (then **every** quality job, noop included, runs self-hosted), else
  GitHub-hosted — `static_analysis: none` included. CodeQL never follows it — it renders only on public repos, on
  `ubuntu-latest`.

`license-fs`, `semgrep`, `pre-commit` and `test-and-coverage` render for every
combination except a **sole-Go** repo, where `NOT_SOLE_GO` strips them and
`trivy-fs` with them (#2617), keeping only a Go+Swift noop's `test-and-coverage`;
`image` / `push-and-sign` iff a Dockerfile. The required contexts
these jobs report are exactly `SETUP.md` §4's composed list
(`{{REQUIRED_CONTEXTS}}`).

The `image` job (build → scan → conditional GHCR push) is only kept if
`has_dockerfile=true`, in both the workflow AND its noop — see "Container image
publishing" below.

The `-noop.yml` companion workflows define dummy jobs with the SAME
names as the required-status-check jobs in their main counterparts,
but trigger only on doc-only PRs (the inverse of the main workflow's
`paths-ignore`). Without these companions, doc-only PRs would sit
unmergeable forever because GitHub leaves a required check in the
`expected` state when its defining workflow is skipped via
`paths-ignore`. See issue #96. On a self-hosted runner the noop runs there
too, so it also catches runner-down failures on doc PRs.

### Container image publishing (both paths, if Dockerfile present)

The container pipeline is **two jobs** regardless of public/private (#547 —
job permissions can't be gated per-step, so the write grants live in a job
PR runs never execute):

| Job | Events | Permissions | Steps |
| --- | --- | --- | --- |
| `image` (scan) | PR + push + release | `contents: read` only | Buildx build (amd64), tags via `docker/metadata-action` (semver + `sha-<7>` + `latest`), scan (Snyk container iff `vulnerabilities: snyk`, Trivy image iff `trivy`) |
| `push-and-sign` | push / release only (`needs: image`) | `packages: write` + `id-token: write` | GHCR login with `GITHUB_TOKEN`, multi-arch push to `ghcr.io/<owner>/<repo>`, SBOM, provenance, cosign |

Behaviour summary:

- Scan **always** runs — even on PRs — so contributors know if their image is
  broken before merge. PR runs execute **no** job holding write/id-token
  permissions.
- Push **only** runs on `push` to the default branch and `release: published`,
  in `push-and-sign`; `needs: image` makes the scan gate the push. The job is
  never a required branch-protection check (it produces no PR check) and
  needs no noop mirror.
- The same Buildx cache (`type=gha`) is reused between the scan job's build
  and the push job's, so the second build is fast.
- **When the Dockerfile COPYs build outputs** (the Step 2 Docker pre-flight
  detected sources under `build/`, `dist/`, `target/`, …), insert the
  planned artifact build steps at the `ARTIFACT BUILD STEPS` anchor comment
  in **both** jobs — gated on `scan_decision` in `image`, unconditional in
  `push-and-sign`. A `docker build` on a fresh checkout fails its COPY
  otherwise (#545).
- **Published images are multi-arch**: `linux/amd64` + `linux/arm64`. The arm64
  build covers Apple Silicon Macs, AWS Graviton, and other ARM hosts. PR
  builds stay amd64-only for fast scan feedback.
- Multi-arch uses QEMU emulation on a single x86 runner (free on
  `ubuntu-latest`). Documented upgrade path: matrix with native
  `ubuntu-24.04-arm` runners if QEMU emulation becomes a bottleneck.
- **Every published image carries a CycloneDX JSON SBOM and SLSA provenance
  attestation**, attached as OCI artifacts via Buildx's `sbom: true` and
  `provenance: mode=max`. The SBOM is generated by Syft (BuildKit's bundled
  scanner) — one canonical source regardless of public/private path. The
  SBOM is independently validated with `cyclonedx-cli` after generation and
  also uploaded as a workflow artifact for human inspection.
- **Every published image is signed by cosign** using keyless OIDC against
  GitHub's token-issued identity. No key management. The signature proves
  the image came from this workflow on this repo — defeats the
  same-tag-substitution attack the SBOM and provenance alone don't address.
  Verifiable with `cosign verify --certificate-identity-regexp ... --certificate-oidc-issuer https://token.actions.githubusercontent.com`.
- Image visibility: GHCR defaults new packages to **private**, and GitHub offers
  **no API or CLI to change package visibility** — it is web-UI-only (and making
  a package public is **irreversible**). So this stays a one-time **manual** step
  after first publish; the generated `SETUP.md` (§5.2) gives the exact Danger-Zone
  path for both user- and org-owned repos. Do **not** attempt to automate it via
  `gh api` — no such endpoint exists (unlike the §3h Pages source, which is
  API-settable).

### CI trigger surface

All **language-app** workflows use:

```yaml
on:
  pull_request:    { branches: ["main"], paths-ignore: [docs + license] }
  push:            { branches: ["main"], paths-ignore: [docs + license] }
  release:         { types: [published] }   # workflows that produce artifacts
  schedule:        { cron: "0 6 * * 1" }    # weekly Monday 06:00 UTC drift
  workflow_dispatch:
```

- `pull_request` runs on every PR targeting main — gates merges.
- `push` runs on main — required for SonarCloud/SonarQube to maintain its
  "Clean as You Code" baseline.
- `release: published` runs on tag releases — drives semver image publishing.
- `schedule` re-runs the full quality pipeline weekly so newly-disclosed
  CVEs and license-database updates surface within ~7 days, even when no
  PR touches the affected area.
- `workflow_dispatch` enables manual reruns from the GitHub UI.
- `paths-ignore` skips doc/license-only changes.

**Exception — the §3l IaC workflow.** `kubernetes-ci.yml` (and, on the OpenTofu
path, `opentofu-ci.yml`) is `on: pull_request` only: no branch filter, no
`paths-ignore`, no `push`/`schedule`/`release`. It feeds no Sonar baseline and
scans no dependency database, so those triggers have no consumer there — and
its one job, `gate`, is a *required context* with no `-noop` companion, so a
`paths-ignore` would leave every doc-only PR pinned at `expected` forever. Do not "normalise" it to the shape above.

### Pre-commit CI backstop

Both quality workflows include a `pre-commit` job (using
`pre-commit/action@v3.0.1`) that runs the same hooks as locally. This
catches contributors who used `git commit --no-verify` or pushed from a
machine without pre-commit installed — local hooks are an honour system,
the CI job makes it enforced.

When Go is detected, the job's GO block sets up the Go that `go.mod` names
(`actions/setup-go` with `go-version-file: go.mod`) before the hooks run:
pre-commit builds the golangci-lint hook with the `go` on `PATH`, and a
golangci-lint built with an older Go than `go.mod` targets refuses the module
(#2621). The GO block also replaces `pre-commit/action` with its own four
steps — `pip install pre-commit`, pointing `PRE_COMMIT_HOME` at
`$RUNNER_TEMP/pre-commit`, an `actions/cache` of `${{ runner.temp }}/pre-commit`,
and `pre-commit run --show-diff-on-failure --color=always --all-files` — because
`pre-commit/action` keys its cache on `.pre-commit-config.yaml` alone. The GO
block's key is
`pre-commit-go|${{ env.pythonLocation }}|${{ hashFiles('.pre-commit-config.yaml', 'go.mod') }}`,
and every job starts with `runner.temp` empty, so a `go.mod` Go bump misses the
cache and rebuilds the hook with the new Go instead of reusing one built with
the old — even on a self-hosted runner, whose `~/.cache/pre-commit` persists
between jobs (#2869). A render without Go keeps `pre-commit/action` (`NOT_GO`).

Because this job runs with `--all-files` while local commits only check
staged files, it is *stricter* than the local hooks: pre-existing files the
bootstrap never touched can fail it. Step 4a.5 normalizes them before the
first push.

### 3d. Per-language fragments

For each detected language, merge in the appropriate config from
`templates/languages/<language>/`:

- Linter config (e.g., `.eslintrc.json`, `ruff.toml`, `.golangci.yml`)
- Coverage tooling note in `sonar-project.properties` (paths, report format)
- Pre-commit hook entries (already merged into `.pre-commit-config.yaml`)
- **Swift only:** render `templates/languages/swift/swiftlint.yml.tmpl` →
  `.swiftlint.yml` and `templates/languages/swift/swift-format.tmpl` →
  `.swift-format` (no placeholders in either — both encode the org-wide
  120-column line-length policy). The pre-commit SWIFT block's SwiftLint /
  swift-format hooks and the maintenance pipeline's
  `swift-format-lint-fixer` agent read exactly these files.
- **Java only:** render
  `templates/languages/java/.github/workflows/release.yml.tmpl` →
  `.github/workflows/release.yml` (substitute `{{JAVA_VERSION}}`) **and copy**
  `templates/languages/java/scripts/derive-release-scope.zsh` →
  `scripts/derive-release-scope.zsh` (verbatim, `chmod +x`; no substitution) —
  the build-driven semantic-versioning release workflow (nebula-release) plus
  its SemVer-scope deriver. The workflow's default `auto` scope runs the
  script to derive `major`/`minor`/`patch` from the Conventional Commits since
  the last tag, so releases **obey SemVer automatically**. Pair them with the
  nebula versioning TODO in the Java-specific recommendation above (the
  workflow assumes the plugin is applied + no hardcoded `version`). Apply the
  standard idempotency rules (skip/diff if either exists).
- **Go only (#875, #2122):** the `.golangci.yml` (with its `formatters:`
  section — gofumpt + gci) and the pre-commit GO block (golangci-lint only;
  the coverage floor is the gate's test stage, #2122) merge via the standard
  fragment + pre-commit merge above. **Additionally, when the primary is
  `go`**, render the Go gate (#2122, platform contract §12), every file
  through `render.zsh` with `--primary go` and — when `.maintenance.yml` records a `gate:` — that value
  as `--gate-command`, so the workflow, the hook and `.maintenance.yml` carry
  one command (`make check` unless one is recorded):
  - **Copy** `templates/common/scripts/check-contracts-lint.zsh` →
    `scripts/check-contracts-lint.zsh` and
    `templates/common/scripts/check-docs.zsh` → `scripts/check-docs.zsh`
    (verbatim, no placeholders, `chmod +x`; #2640) — the shared checkers the
    gate's contracts lint and docs stages call with `--caller go-gate`. They
    hold the newest-major selector, the Spectral pin and the pandoc image pin,
    so every language gate lints and builds the same way without a copy of
    its own. A missing one fails its stage naming
    `re-run /development:bootstrap`.
  - `templates/languages/go/Makefile.tmpl` → `Makefile` — the one place the
    gate's installed non-Go tools are pinned (golangci-lint, diff-cover,
    trivy, gitleaks and pre-commit, whatever `tools.vulnerabilities`
    declares, since the gate's license and secrets stages run under every
    declaration, #2614); its targets are `fmt`, `lint`,
    `test`, `generate`, `build`, `image`, `check` (runs
    `scripts/go-gate.zsh`), `hooks` (`git config core.hooksPath hooks`) and
    `setup` (`hooks`, then installs the pinned tools into `.tools/`). A
    `Makefile` already on disk goes to the idempotency reviewer, as on §3l,
    and so does any of the four files below or the two checkers above already
    on disk. Its prompt
    states the Go primary the way §3l's prompt states the IaC topic: the
    reviewer reads its kubernetes-tree rules
    with the Go row — `iac/` → `languages/go/`, or `common/scripts/` for the
    two checkers, whose markers name it — the plugin-owned set →
    `go-ci.yml`, `scripts/go-gate.zsh`, `scripts/check-contracts-lint.zsh`,
    `scripts/check-docs.zsh`, `hooks/pre-commit` and `hooks/pre-push`, and a
    `Makefile` merge that appends the `check`,
    `hooks` and `setup` targets and the variables they read when absent,
    with `check` running `zsh scripts/go-gate.zsh`.
  - `templates/languages/go/scripts/go-gate.zsh.tmpl` →
    `scripts/go-gate.zsh` (`chmod +x`) — stages 1–13 in order: format, lint,
    proto (`buf lint`, then `buf breaking` against the base branch; skipped
    with a notice when there is no `buf.yaml`, and `buf breaking` alone when
    the base branch has none), generation drift (skipped without
    `buf.gen.yaml`), tests with the 90% new-code floor (`diff-cover` against
    the base branch; skipped with a notice when no `*.go` file changed),
    vulnerabilities (`govulncheck`, plus `trivy fs --scanners
    vuln,secret,misconfig` when trivy is declared; skipped when
    `tools.vulnerabilities` is `none`), then the source-only checks CI runs
    (#2614): secrets (`gitleaks git` over the base branch's `..HEAD`), no
    cluster deploy (`scripts/check-no-cluster-deploy.zsh`), license (`trivy
    fs --scanners license`, under every `tools.vulnerabilities` value),
    pre-commit (`SKIP=gitleaks,trivy-fs pre-commit run --all-files`; skipped
    without `.pre-commit-config.yaml`), contracts lint and contracts semver
    (`contracts-lint.yml`'s Spectral run and `contracts-semver.yml`'s
    checker, each only when its paths or its checker changed against the base
    branch), and docs (`docs.yml`'s `mkdocs build --strict` and pandoc
    manuals, only when a docs source or its checker changed). Each skipped
    stage prints a notice. The first
    failing stage stops the run.
  - `templates/languages/go/hooks/pre-commit.tmpl` → `hooks/pre-commit` and
    `templates/languages/go/hooks/pre-push.tmpl` → `hooks/pre-push` (both
    `chmod +x`) — pre-commit runs the pre-commit framework's
    `pre-commit` stage; pre-push runs the gate command, then the framework's
    `pre-push` stage, which `core.hooksPath` would otherwise bypass.
  - `templates/languages/go/.github/workflows/go-ci.yml.tmpl` →
    `.github/workflows/go-ci.yml` — one job, `gate` (`fetch-depth: 0`,
    `make setup`, then the gate command), whose two `if: always()` upload
    steps keep the contract semver findings (`contracts-semver-<pr>`) and the
    coverage reports (`coverage-reports`) the gate wrote. Step 4 requires
    its `gate` context in addition to the existing Go contexts. On a
    **sole-Go** repo (*Block stripping in templates*, `SOLE_GO`, #2615) it
    also carries the Sonar job — `sonarcloud` or `sonarqube`, unchanged except
    `needs: gate`, downloading that same-workflow `coverage-reports` artifact —
    inside its `SONARCLOUD` / `SONARQUBE` markers, and the quality workflow and
    its noop carry none. So render `go-ci.yml` with this run's `--languages`,
    `--visibility` and toolchain flags too: without them its Sonar job strips
    silently.
  - Pin the gate's Go tools through the module's `tool` directives:
    `go get -tool golang.org/x/vuln/cmd/govulncheck@latest`,
    `go get -tool github.com/boumenot/gocover-cobertura@latest` and
    `go get -tool github.com/mikefarah/yq/v4@latest`, plus
    `go get -tool github.com/bufbuild/buf/cmd/buf@latest` only when
    `buf.yaml` or `buf.gen.yaml` is present, and
    `go get -tool github.com/oasdiff/oasdiff@latest` only when §3i renders
    the contracts machinery. The gate runs them as `go tool <name>`, and
    reaches the checker scripts that call `yq` and `oasdiff` by name through
    shims, so `go.mod` is their one pin. `make test` and the quality
    workflows' Go coverage step run `go tool gocover-cobertura` too, and that
    step fails with this `go get -tool` command as its fix when the directive
    is missing (#2864). Skip this when there is no `go.mod` yet, and name the
    commands in the final report.

  **Copy** three more files (no placeholders in the first; render the last
  two):
  - `templates/languages/go/.ko.yaml` → `.ko.yaml` (the digest-pinned static
    `defaultBaseImage`; verbatim — the `ko-base-digest-refresh` job below owns
    the periodic digest bump, Slice G #876).
  - `templates/languages/go/.github/workflows/ko-base-digest-refresh.yml.tmpl`
    → `.github/workflows/ko-base-digest-refresh.yml` (substitute
    `{{DEFAULT_BRANCH}}`) — the scheduled job that re-resolves the pinned
    base tag's digest and opens a digest-only refresh PR (epic hard part 6:
    neither Dependabot nor Renovate reliably bumps a `.ko.yaml` digest, so
    this owns it). Not a required check (scheduled, not PR-triggered); no
    branch-protection or detection change.
  - `templates/languages/go/.github/workflows/ko-image.yml.tmpl` →
    `.github/workflows/ko-image.yml` (substitute `{{DEFAULT_BRANCH}}`) — the
    ko build+publish+sign pipeline, path-conditional on `.ko.yaml` (the ko
    analogue of the Dockerfile-keyed DOCKER pipeline; **no Dockerfile**).
    Its `image` job becomes a required branch-protection context in Step 4,
    exactly like the DOCKER `image` job — a Go repo uses ko OR (the cgo
    exception) a Dockerfile, not both. `branch-protection.sh` backs that up at
    runtime: it requires the ko `image` context only when the `ko-image.yml`
    workflow that provides it is actually present, and `warn`s if a Dockerfile
    and a `.ko.yaml` are ever detected together (they share the `image` check
    name). Apply the standard idempotency rules (skip/diff if any exists).
    Go's coverage is measured **per-package** (`go test ./...
    -coverprofile`, matching the #874 gate) and its new-code figure feeds the
    same 90% `diff-cover` gate as the other languages, via a
    `gocover-cobertura` conversion the gate's test stage and `make test`
    perform.
- **JavaScript contract-consumer note (#727):** render the base
  `eslint.config.js` and `vitest.config.ts` **normally here** — unconditionally,
  with no dependence on the §3k seeder verdict. When the repo is a contract
  consumer, §3k **supersedes** them: it *overwrites* both with the consumer
  variants (each is the base config **plus** the ACL boundary / MSW wiring), a
  deliberate upgrade that §3k applies as an explicit overwrite when the on-disk
  file matches the base template (falling back to rule 3's prompt if the user
  customized it — see §3k for the full rule). Rendering the base here first is
  intentional and load-bearing: if §3k does not complete (not a consumer, or
  activation fails after seeding), the base configs are already in place, so the
  repo is **never left config-less**. A React app then takes one more layer on
  top — §3k.5 renders last and keeps every layer beneath it. **When the React
  overlay applies** (§3k.5's *Does the overlay apply?* check), §3d leaves an
  on-disk unmodified create-vite `eslint.config.js` (the fingerprint §3k.5
  states) or plain React template untouched, without a prompt — comparing a
  `vitest.config.ts` with its import line normalised as §3k.5 states (#1967):
  §3k.5 owns those files and replaces them itself. When the overlay does not apply they are
  ordinary on-disk files and take rule 3 as usual.
- **JavaScript linked docs exclusion (#3417):** the base `eslint.config.js`
  ignores `linked-docs/` in a global-ignores block, and the base
  `vitest.config.ts` excludes `linked-docs/**` on top of Vitest's defaults, so
  a gate that runs on these templates never lints or collects the linked docs
  repository of §3a.1; every variant that supersedes them (§3k, §3k.5) keeps
  the same exclusion. The templates carry it whether or not a docs repository
  is linked.
  Merge `languages/javascript/prettierignore` into `.prettierignore` on every
  JavaScript repo, with or without the React overlay, with the same helper as
  the `.gitignore` merge (see *`.gitignore` merging*): a missing
  `.prettierignore` gets the fragment as-is, and an existing one keeps every
  line it had and gains `linked-docs/` and `tests/acceptance/` under §3d's
  header, each only when it lacks it; when the helper prints nothing, append
  nothing.

### 3e. Claude Approver artifacts (when `--claude-approver true`)

**`approval: human` renders nothing here** (#1684) — however it resolved,
recorded, chosen or default: no `.claude/approver-policy.md` is written, and
the final report says so. The rest of this section applies only to a resolved
`approval: approver`.

**Plugin-repo exclusion:** if `--claude-plugin true` was set, **skip this section
entirely** — render no Approver workflow or policy, regardless of how
`--claude-approver` resolved. A plugin repo is the origin of every other repo and
is **human-only approval** (no AI auto-approval). Warn that the Approver flag was
ignored because of `--claude-plugin` **only when `resolve-approval.zsh` reported
`ignored_flag=`** — the flag was passed; a default needs no warning (nothing was
requested). Set up human approval the normal way (Step 4b branch protection
requires 1 review; no Approver bot to satisfy it).

When the orchestrator was invoked with `--claude-approver true` **and**
an **Approver-capable language** is in scope (currently `python`,
`java`, or `swift` — the languages that ship a `<lang>-approver`
agent), render the
Approver policy file. **No workflow is rendered** — since epic #476 the
Approver is user-invoked locally via `/development-{{APPROVER_LANG}}:approve`,
which mints its App token from the Keychain; there is no GitHub Actions
approver anymore (the old `claude-approver.yml.tmpl` was removed in #479).

**Resolve `{{APPROVER_LANG}}`** — the language whose approve skill will
review this repo's PRs:

1. If `{{PRIMARY}}` is an Approver-capable language (`python` /
   `java` / `swift`) →
   use it.
2. Else if exactly one detected language is Approver-capable → use it.
3. Else (primary is a topic or a no-approver language, and zero or
   multiple Approver-capable languages are detected) → **skip** the
   Approver, per the skip note below.

The policy is **core + overlay** (#241): a language-independent core
carrying the judgment criteria (type detection, baseline, test
representativeness, per-type must-haves/risks, calibration, verdict
protocol) and a per-language overlay carrying only fluency (paths,
tools, idioms, agent vocabulary). A new language plugin therefore needs
only an overlay file + an approver agent — never a policy re-write.
`{{APPROVER_LANG}}` selects the overlay:

| Template | Target path in repo | Placeholders to substitute |
| --- | --- | --- |
| `templates/common/approver-policy-core.md.tmpl` | `.claude/approver-policy.md` (first part) | `{{APPROVER_LANG}}` |
| `templates/languages/{{APPROVER_LANG}}/approver-policy-overlay.md.tmpl` | `.claude/approver-policy.md` (appended) | (none) |

Render both via `render.zsh --approver-lang {{APPROVER_LANG}}`, then
concatenate — core first, overlay second — into the single target file:

```bash
cat "<staging>/common/approver-policy-core.md" \
    "<staging>/languages/{{APPROVER_LANG}}/approver-policy-overlay.md" \
    > .claude/approver-policy.md
```

The **agent contract is unchanged**: the approve skill still reads ONE
policy file, whose marked sections (`<!-- approver-policy: core -->` /
`<!-- approver-policy: overlay (<lang>) -->`) come from the two
templates.

The policy file (`.claude/approver-policy.md`) is the source of truth for
the Approver's per-PR-type criteria — it defines what the approve skill
considers approvable. If it already exists at bootstrap time, default to
**skip** and tell the user that policy changes go through the normal
code-review process (a policy-change PR is evaluated by the *previous*
version of the policy). On a re-bootstrap where the user opts to
regenerate, the core/overlay render replaces the old single-template
render equivalently (same criteria, reorganized) — surface the diff via
the idempotency reviewer as usual.

Also confirm the existing `.github/PULL_REQUEST_TEMPLATE.md` (rendered in
3a) carries the `## Type` and `## Risk` sections that the Approver reads.
The shipped template already has them; if a user-customised template
exists and is missing either section, surface a finding via the
`bootstrap-idempotency-reviewer` agent rather than overwriting.

**No-approver-language skip.** If `--claude-approver true` was set but
`{{APPROVER_LANG}}` couldn't be resolved (no `python`/`java`/`swift` in scope, or
the primary is a topic / no-approver language with no single
Approver-capable language to fall back to), do **not** render the
policy file. Warn the user:

> The approval model resolved `approver` (recorded, chosen or default), but no
> Approver-capable language (currently Python, Java, or Swift) resolves as this
> repo's review target. The
> Claude Approver ships per-language; for other languages the policy file
> would be a no-op. To make this repo human-only, record `approval: human` —
> re-run with `--claude-approver false` if nothing is recorded yet, else edit
> `approval:` in `.maintenance.yml` — or wait for that language's Approver agent
> to ship.

The Step 2 plan already put this warning and choice to the user (*For
`approver`, resolve §3e's `{{APPROVER_LANG}}` now*), so confirming the plan was
the choice to continue: do not ask again here. Continuing records the resolved
`approval: approver` all the same: the declaration names who should approve,
and a later run picks the Approver up once that language's agent ships. The Step 4.5 install path
installs only the writer App then — the Approver App would be installed with no
approve skill to serve it.

### 3f. Language-specific bootstrap artifacts

For each detected language, check whether the language plugin publishes
a bootstrap-artifacts spec and render whatever it lists. The spec is
authoritative for the artifact set: file list with target paths,
placeholder substitutions, branch-protection stance, validator checks,
and idempotency notes. This SKILL only dispatches — the *what* lives in
the language plugin per the language-first principle in
`ARCHITECTURE.md`.

| Language | Plugin spec file | Renders when |
| --- | --- | --- |
| Python | `development-python/docs/api-stability.md` | `pyproject.toml` has a `[project]` table with `name` |
| *(future)* JavaScript / Go / Rust / Swift | *(per the plugin once it ships)* | … |

The Python plugin's API-stability spec is independent of
`--claude-approver`: it renders for any Python project that publishes a
package, regardless of whether the Approver is also enabled. When both
are enabled, the spec describes how the gate's artifact couples with
the Approver's per-type criteria.

### 3g. Acceptance-test workflow (when a runtime interface is detected)

Unit + integration tests and a coverage number don't prove the *shipped
artifact* works. `acceptance.yml` (the spine from #697,
`common/.github/workflows/acceptance.yml.tmpl`) adds the missing CI stage:
deploy/run the built artifact and exercise it through the interface a user
actually touches. It is a normal check, **not** an
Approver capability — the Approver later judges the evidence this stage produces,
and the #232 wait-for-CI gate picks the new check up automatically.

**Renders when** `detect-stack.sh`'s `interfaces` (#242) is non-empty **and not
solely `["library"]`** — a `library` project has no runtime interface, so it
renders **no** acceptance workflow. Pass the detected interfaces **minus
`library`**, comma-joined, via `--acceptance-interfaces`:

```bash
"<skill-base-dir>/scripts/render.zsh" \
  --templates "<skill-base-dir>/templates" --out "<staging-dir>" \
  --default-branch "<branch>" \
  --acceptance-interfaces "cli, web-ui" \
  common/.github/workflows/acceptance.yml.tmpl
```

Detection is **advisory** — present the detected set in the Step 2 plan and let
the user confirm/correct (a web framework serving templates is `web-ui`, one
serving neither is `rest`; the heuristic can't always tell), then render the
confirmed set. (An **already-bootstrapped** repo that predates the acceptance
stage gets it on re-bootstrap: `detect-stack.sh` lists `acceptance.yml` in
`missing_artifacts` when a non-`library` interface is detected (#714), and the
State-D gap-fill renders it with the interface flags — see State D step 4. It is
held out only when no interface warrants it.)

**The contract this spine establishes** (consumed by follow-up epic #704's
Approver-consumption child — keep it stable):

- **Check name** — the job is a matrix over `interface`, so the check surfaces as
  **`acceptance (<interface>)`** (`acceptance (cli)`, `acceptance (web-ui)`, …),
  one leg per detected interface.
- **Report artifact** — each leg uploads **`acceptance-report-<interface>`**
  (`if: always()`, so the evidence survives a failing exercise) containing
  **JUnit XML**. `acceptance-report-` is the stable prefix consumers glob.

The spine (#697) ships the structure; the exercise step is a **green-but-minimal
skeleton** for interfaces whose harness hasn't shipped yet (rest / web-ui, in
epic #704) — it writes a passing JUnit report so the check + report contract are
live.

**cli harness (#698).** When `cli` is in the interface set, also render the
`tests/acceptance/cli/` convention — a green-but-minimal pytest **smoke test**
that runs the built entry point and asserts exit code + output. The workflow's
cli leg installs the package and runs `pytest tests/acceptance/cli/
--junitxml=acceptance-report/acceptance-cli.xml`, so a failing acceptance test
fails the `acceptance (cli)` check. Pass the built command via
`--cli-entry-point` — the `[project.scripts]` name (e.g. `aido`) or `python -m
<package>` for a `__main__`-only cli:

```bash
"<skill-base-dir>/scripts/render.zsh" \
  --templates "<skill-base-dir>/templates" --out "<staging-dir>" \
  --cli-entry-point "aido" \
  languages/python/tests/acceptance/cli/test_smoke.py.tmpl
```

(v1's cli harness is Python — interface detection is Python-only, #242. Like
`acceptance.yml`, the smoke test is surfaced in `missing_artifacts` when `cli` is
detected and it's absent (#714) — so an existing repo adopts it on re-bootstrap —
and held out otherwise; State D step 4 renders it with `--cli-entry-point`.)
Projects grow real acceptance cases (fixture inputs → expected output + exit
code) into `tests/acceptance/cli/` alongside the seed. rest / web-ui harnesses
land with epic #704. See `docs/ACCEPTANCE-CLI-VALIDATION.md` for end-to-end
evidence on ai-doc-organizer and a fresh-reader guide to adding cli acceptance
tests (#699).

**Acceptance seal (#3850).** On a repo's first bootstrap, whenever the working
tree holds `.github/workflows/acceptance.yml` and `HEAD` does not, rendered by
this run or by an earlier attempt of it, bootstrap also makes the repo adopted — ARCHITECTURE.md,
*Acceptance seal contract (`acceptance-seal/v1`)*: it seeds
`tests/acceptance/SEALED.json`, `scripts/check-acceptance-seal.zsh` and
`.github/workflows/acceptance-seal.yml`, all three or none. A repo with no
interface or only `library`, and every repo on the §3l IaC path, gets none of
them. A run is a first bootstrap when `HEAD` holds no `.maintenance.yml` and no
file with a provenance marker (Step 3.6), or the repo has no commit; every other
run is a re-run. The detection state does not decide it: a first bootstrap that
lands in State D seeds too, once step 4's gap-fill has run.
In this order:

1. Copy every file this run renders under `tests/acceptance/` into the repo
   first — today the cli smoke test, when `cli` is in the set.
2. Write the first manifest, after that last render into `tests/acceptance/`:

   ```bash
   "<skill-base-dir>/scripts/seed-acceptance-seal.zsh" --repo "<repo-path>" \
     --rendered cli/test_smoke.py   # one --rendered per rendered file there HEAD does not hold; none → "files": {}
   ```

   It lists each rendered file with the SHA-256 of the file and `story` 0, and
   writes `"files": {}` when none was rendered. There is no manifest template.
3. Only on its exit 0, render the other two: the check script — a static copy of
   `common/scripts/check-acceptance-seal.zsh`, `chmod +x`, byte-identical to the
   quality plugin's `acceptance-seal.zsh` and the one copy of a quality script
   outside that plugin — and `common/.github/workflows/acceptance-seal.yml.tmpl`
   (`--default-branch`). Its job, `acceptance-seal`, runs
   `scripts/check-acceptance-seal.zsh check --repo .` on every pull request with
   no path filter and fails when the check does not exit 0. It reports on every
   pull request, and Step 4b makes it a required context (#3851). If either of
   the two cannot be rendered and copied, delete the `SEALED.json` step 2 wrote
   and whichever of the two was copied, and name it in the final report, so
   none of the three stays.
4. Once all three are in the repo, render `SETUP.md` with
   `render.zsh --acceptance-seal true`, replacing the copy this run or an
   earlier attempt of it wrote, so its §4 list of required checks names
   `acceptance-seal`. Every render of `SETUP.md` takes the flag from disk, on a
   re-run too, and the toolchain refresh passes it among its value flags:
   `--acceptance-seal true` exactly when `.github/workflows/acceptance-seal.yml`
   and `scripts/check-acceptance-seal.zsh` are both in the repo off the §3l
   path, the condition Step 4b's script requires the context on, and
   `--acceptance-seal false` otherwise.

On exit 1 — the repo already carries a manifest, or holds a file under
`tests/acceptance/` no `--rendered` names — render neither, and name it in the
final report: an existing repo adopts only through its adoption issue, never by
a bootstrap run. A manifest `HEAD` does not hold is not an adoption but what an
earlier attempt of this first bootstrap left: delete it and run step 2 again.
Exit 2 is your own malformed call: fix it and re-run once. Exit
3 is a runtime error: relay its stderr and render neither. None of the three
files is stamped with a provenance marker (Step 3.6): the check script stays
byte-identical to its source.

**A re-run never seeds, and never renders into an adopted tree.**
`detect-stack.sh` never lists one of the three in `missing_artifacts`, so a
re-run's gap-fill adds none of them. Once a repo carries the manifest,
`tests/acceptance/` belongs to quality: `detect-stack.sh` holds the cli smoke
test out of `missing_artifacts` whatever interfaces it detects, so a bootstrap
re-run renders no file there and the seal stays intact. A repo without the
manifest keeps the smoke test's gap-fill above.

**Formatters and linters leave `tests/acceptance/` alone (#3853).** A sealed
test must keep the bytes it was sealed with, so every formatter and linter hook
or config bootstrap seeds excludes `tests/acceptance/`: the pre-commit
whitespace fixers, yamllint, shellcheck, shfmt, markdownlint, ESLint, Prettier,
ruff, golangci-lint, SwiftLint and swift-format hooks, and the `.yamllint`,
`ruff.toml`, `.golangci.yml`, `eslint.config.js`, `.prettierignore` and
`.swiftlint.yml` they read. The secret, vulnerability and static-analysis
scanners (`detect-private-key`, gitleaks, semgrep, Trivy) exclude nothing and
still scan the tree. Spotless needs no exclude, since it formats only the
Gradle source sets. The templates carry the excludes in every repo, whether or
not it is adopted. This guarantee covers only the hooks and configs bootstrap
seeds: a pre-commit config the user kept, or a refresh declined on a re-run, is
outside it, and Step 4a.5 reverts any fixer change such a config makes to a
sealed file (#3961).

### 3h. End-user docs machinery (every repo, IaC included — #766, epic #745)

Every bootstrapped repo gets the Diátaxis docs machinery the plugin repo
proved in epic #744: a seeded `docs/` tree, `mkdocs.yml`, and three
path-conditional workflows (strict PR gate → Pages deploy → `docs-latest`
PDF/ePub assets + OCI `ghcr.io/<owner>/<repo>-docs` image). Docs that don't
compile don't merge; docs that merge publish themselves. **"Every" includes the
§3l IaC path** — the set is language-neutral, and §3l's emitted enumeration
names it for that reason; a zero-language repo simply renders the `none`-surface
shape, with no how-to stubs.

Render the whole set in one call — `{{PAGES_URL}}` derives from the slug, and
`--acceptance-interfaces` (the same value §3g uses, omit it when no interface
was detected) drives the `SURFACE_*` blocks in `mkdocs.yml`'s nav and the MOC
pages:

```bash
"<skill-base-dir>/scripts/render.zsh" \
  --templates "<skill-base-dir>/templates" --out "<staging-dir>" \
  --project-name "<name>" --project-slug "<owner/repo>" \
  --default-branch "<branch>" \
  --acceptance-interfaces "cli, web-ui" \
  common/mkdocs.yml.tmpl \
  common/docs/index.md.tmpl \
  common/docs/tutorials/index.md.tmpl \
  common/docs/tutorials/getting-started.md.tmpl \
  common/docs/how-to/index.md.tmpl \
  common/docs/reference/index.md.tmpl \
  common/docs/explanation/index.md.tmpl \
  common/docs/architecture/index.md.tmpl \
  common/.github/workflows/docs.yml.tmpl \
  common/.github/workflows/docs-deploy.yml.tmpl \
  common/.github/workflows/docs-publish.yml.tmpl \
  common/Dockerfile.docs \
  common/requirements-docs.txt \
  common/scripts/docs-nav-to-chapters.zsh \
  common/scripts/pandoc/break-long-tokens.lua \
  common/scripts/pandoc/manual-header.tex
```

On a **sole-Go** repo drop `common/.github/workflows/docs.yml.tmpl` from that
list: its gate runs the docs build (§3b's sole-Go subtraction, #2617).

- **Per-surface how-to stubs** — additionally render
  `common/docs/how-to/use-the-cli.md.tmpl` / `use-the-rest-api.md.tmpl` /
  `use-the-web-ui.md.tmpl` for **exactly** the detected interfaces (§3g's
  confirmed set, minus `library`). The stub files and the surface-conditional
  nav/MOC entries must agree: a stub without its nav line fails the strict
  build as an omitted page, a nav line without its stub as a broken link —
  render both from the same interface set and the gate proves the seed
  coherent.
- `chmod +x scripts/docs-nav-to-chapters.zsh` after copying (like
  `update-claude-plugins.zsh`). Stamping preserves file modes (#783), so
  chmod-then-stamp and stamp-then-chmod both work.
- **The two `scripts/pandoc/` assets are the PDF's page setup and layout fix** —
  a Lua filter and a LaTeX header the `docs.yml` / `docs-publish.yml` PDF build
  passes to pandoc. The header sets the page: A4, 25 mm margins, 30 mm foot,
  because pandoc sets neither papersize nor geometry and the article class's
  US-letter default leaves ~47 mm of white down each side. Without the rest of
  it xelatex prints a long path in a table cell over the neighbouring column,
  runs a long code line off the page, and drops a character it has no glyph for
  (`≥`, `↔`) silently. The `-V fontsize=11pt` that page is sized for lives on
  the pandoc invocation in both workflows, not here — `fontsize` is a
  document-class option, which a header include is too late to set. They are **data files, not scripts**:
  no `chmod +x`, and no provenance marker — like the rest of the docs machinery
  they are absent from Step 3.6's stamping table, and `stamp-marker.zsh` could
  not stamp them anyway (it handles `#`-comment files only; Lua and TeX comment
  with `--` and `%`).
- The docs checks are **path-conditional** — never add them to branch
  protection's required contexts (Step 4b), or every non-docs PR wedges.
- **Seed the C4 architecture diagrams** (#746 child (b), #791). After rendering
  the docs set above, generate `docs/architecture/c4-context.md` and
  `docs/architecture/c4-container.md` from the **detected structure** — the
  **final, user-confirmed** `detect-stack.sh` JSON from Step 1 (the one whose
  `interfaces` reflect the confirmed/overridden set, not a superseded first pass;
  it carries `containers`, `detection_confidence`, `interfaces`, `language_meta`,
  #799). These are analysis **output**, not templates, and carry **no provenance
  marker** (so #793's content-policed drift check ignores them).
  `architecture/index.md` (rendered above) links the two pages instead of being a
  placeholder.

  ```bash
  # detect.json is a WORKING INPUT — write it to a scratch path OUTSIDE the
  # staging dir so it is never copied into the target repo. Re-run with the SAME
  # --interfaces override the user confirmed in §3g if you regenerate it here.
  # check the status, per Step 1's rule — a non-zero exit writes NO JSON, and the
  # empty file below surfaces as seed-c4-diagrams' exit 3 ("invalid JSON"), which
  # sends you after a jq bug that does not exist
  "<skill-base-dir>/scripts/detect-stack.sh" [--interfaces "<confirmed set>"] > "<scratch>/detect.json" \
    || { echo "detection aborted — forward its stderr, do not read detect.json"; exit 1; }
  "<skill-base-dir>/scripts/seed-c4-diagrams.zsh" \
    --project-name "<name>" \
    --detect-json "<scratch>/detect.json" \
    --out "<staging-dir>"
  ```

  The Container diagram conforms to the c4/v1 declared-container shape (#790), so
  `extract-declared-containers.zsh` parses it and #793's `c4_drift` can compare it
  to reality. Seeding is honest about detection: a `complete` detection with no
  container gets exactly one container (project + primary interface); an
  `inconclusive` detection seeds **no** fabricated container — it seeds what it can
  evidence and leaves a note.
  - **The seed is mandatory once its nav is rendered — handle a non-zero exit.**
    The two pages are registered in `mkdocs.yml`'s nav and the `docs/index.md` MOC
    (both rendered above), so once the docs set is rendered the strict build
    **requires** both pages. If `seed-c4-diagrams.zsh` exits non-zero (1 = no/absent
    `--detect-json`; 2 = usage error — fix the invocation; 3 = unreadable/invalid
    JSON, jq missing, or a write failure — **check detect-stack's own exit first
    (Step 1): an aborted detection writes an empty file and produces exactly this
    exit 3, and the actionable message is on detect-stack's stderr, not this
    script's**), do **not** proceed with the docs commit —
    fix the cause and re-run until it exits 0.
  - **The seed is gated on `mkdocs.yml`'s C4 nav entries, and the two files move as
    one unit.** On a **re-bootstrap of a pre-#791 repo** the existing `mkdocs.yml` /
    `docs/index.md` differ (they lack the C4 entries) → idempotency rule 3,
    diff-and-ask; the C4 pages don't exist → rule 1, write. Accept or skip
    `mkdocs.yml` and `docs/index.md` **together as one unit** (never one without the
    other). **Seed the C4 pages iff the C4 nav entries land in `mkdocs.yml`** — if
    that update is skipped, skip the seed too (a seeded page with no nav entry is an
    orphan that fails the strict build); if it is accepted, the seed is mandatory
    (a nav entry with no page is a broken link). The `docs/index.md` MOC link
    follows the same accept/skip answer but does not itself gate the seed.
  - Apply the same **idempotency rules** as every other file write (skip if
    identical, diff-and-ask if it differs) — an immediate re-bootstrap is a no-op.
- **Enable the Pages source** so `docs-deploy.yml`'s first run doesn't fail
  (idempotent — POST 409s when Pages already exists, then verify/fix the
  build type):

  ```bash
  gh api "repos/<owner/repo>/pages" -X POST -f build_type=workflow 2>/dev/null ||
    gh api "repos/<owner/repo>/pages" -X PUT -f build_type=workflow
  ```

  If the token lacks admin on the repo, surface it in the Step 5 checklist
  instead (Settings → Pages → Source: GitHub Actions).

### 3i. API contracts machinery (when an OpenAPI surface is detected — #692, #693)

A backend's API contract must be a **published, versioned artifact**, not a file
consumers reach into the repo for. When `detect-stack.sh`'s `contracts` array
carries a `type: "openapi"` entry, install the contract-lifecycle foundation
(the npm machine channel — consumer pinning + Renovate bumps; drift is
structurally impossible, not policed):

Detection here is **advisory** (mirror §3g): present the detected contract
entry (type + evidence path) in the Step 2 plan and render §3i only for a
confirmed genuine API surface — a vendored or fixture `openapi.yaml` is not one.
The installed set:

- `contracts/v1/openapi.yaml` — the **per-major layout** SEED (one directory per
  live major; old majors frozen by convention here, mechanically with #693). A
  **scaffold**, not a drift-tracked artifact — never provenance-stamped.
- `.spectral.yaml` — the **exact-pin shim** (#689): a single `extends` of the
  published org styleguide ruleset at an immutable `styleguide-vX.Y.Z` tag. It
  carries **no rules of its own** and is **never edited locally** — the whole
  point is one org artifact instead of N drifting copies, so enforcement changes
  only when the pin moves. The #692 starter it replaced is retired and no longer
  shipped. **Drift-tracked and provenance-stamped** (#1358, decided here): as the
  #692 starter this file was the user's to own, so scaffold was right; as a shim
  it is OUR artifact. Unstamped it was also unreachable — present (so never a
  gap), unstamped and untracked (so never a drift finding) — which let State D
  report "toolchain is current" over a repo still running the retired starter,
  while both manifests promise *"a re-run replaces a local ruleset with a remote
  pin"*. Stamped and in `detect-template-drift.zsh`'s `tracked` array, a stale pin
  is exactly the drift a re-bootstrap surfaces.

  **On a RE-bootstrap, an on-disk #692 starter is overwrite-default.** Recognise
  it by shape: `extends: ["spectral:oas"]`, its own `rules:` block, and no
  jsDelivr pin. That file is **retired-template-superseded**, not a user
  customization — the shim template's own header says the starter is retired —
  so recommend **overwrite**, pointing at the api-styleguide how-to.
  `bootstrap-idempotency-reviewer` carries the matching carve-out — without it
  its "never overwrite a file holding content the template doesn't replicate"
  rule forces **`merge`** on the starter's `rules:` block, and merge is the
  harmful answer here: it folds local rules back beside the pin, recreating the N
  drifting copies the shim abolishes. The replacement the plugin's compatibility
  note promises — *"a re-run replaces a local ruleset with a remote pin"* —
  depends on both halves being in step.

  **A file that IS the shim but pins a different tag is neither.** It is a
  pin-version difference, not drift: **never overwrite in either direction.**
  Keep the on-disk pin when it is NEWER — that is the hand bump the
  api-styleguide how-to instructs, and overwriting it back to the template's
  older tag is the silent enforcement rollback both that page and the shim's own
  header forbid. When it is OLDER, surface an upgrade suggestion pointing at the
  how-to rather than rewriting it. Fall back to the generic diff-and-ask only
  when the file is neither the starter nor a shim of any pin — i.e. a genuinely
  hand-customized ruleset.
- `.github/workflows/contracts-lint.yml` — Spectral lints `contracts/` in CI,
  referencing `.spectral.yaml` **by path** so a ruleset swap never touches the
  wiring. Its check is **path-conditional** (`paths: contracts/**`) — like the
  docs checks (§3h), **never add it to branch protection's required contexts**,
  or every PR that doesn't touch `contracts/` wedges.
- `.github/workflows/spec-publish.yml` — publishes **each live major** as its own
  npm spec package (version = the spec's `info.version`, dist-tag `major-vN`).
  Its **APIM governance channel (#706)** is two **presence-gated** steps in the
  **same publish job** (never a separate pipeline): they publish the same
  `contracts/${major}/openapi.yaml` spec + docs to a human-facing portal and
  deploy the `apim/` proxy config-as-code — so once the org wires its portal CLI,
  the machine (npm) and governance (portal) channels can't drift (same job, same
  spec file). They run **only when an `apim/` directory
  exists** and **skip with no failure otherwise**, so a repo without APIM gets the
  full drift guarantee from the npm channel alone. The full spec is published
  verbatim, so a `deprecated: true` + `x-sunset` signal (#695) rides along for the
  portal to render. The portal/proxy commands are **org-specific reference
  placeholders** (an Apigee-style `apigeecli` example) the repo replaces with its
  platform's CLI — the plugin owns the wiring + activation, not the platform.
- `.github/workflows/contracts-semver.yml` + `.github/scripts/check-contracts-semver.sh`
  (#693) — the **mechanical API-semver gate**: the version triangle (info.version
  major == `vN` directory == `servers:` URL major) plus an oasdiff
  bump-classification per **changed** major (breaking → ship a **new major
  directory**, never an in-place edit; additive → at least a minor bump;
  editorial → at least a patch bump so the spec republishes). **Old majors are
  frozen** (editorial-only), and deleting a live major is rejected (retirement is
  #708). Also **path-conditional** (`paths: contracts/**` plus its own wiring
  files) — never a required context, same as contracts-lint.
- `CONTRACTS.md` (#695) — the top-level **contract + policy index**: URL-path
  versioning, the semver-triangle rules, and the **deprecation lifecycle** (spec
  signal `deprecated: true` + `x-sunset`; the `Deprecation` (RFC 9745) +
  `Sunset` (RFC 8594) response headers, which must be **declared in the spec**
  and then wired at runtime; a **minimum-deprecation-window** knob,
  default 6 months). The deprecation gate itself is enforced by the **pinned org
  ruleset**'s `org-deprecated-operation-has-sunset` rule (#695 via #689), scoped
  to **operations only**, and — since `styleguide-v2.0.0` (#944) —
  `org-deprecation-sunset-headers`, which requires both headers on every `2xx`
  of a deprecated operation, so header wiring alone leaves `contracts-lint` red.
  That one binds the **newest** major only (the one `contracts-lint` lints,
  #1330); on a **frozen** major the freeze wins and the headers stay
  runtime-only, since adding them there is an additive change
  `check-contracts-semver.sh` rejects. Nothing is added to `.spectral.yaml`,
  which carries no rules of its own. Documentation/policy — never provenance-stamped.
- `contracts/ops/v2/openapi.yaml` (#688, v2 per #1330) — the **org-standard ops
  surface**
  (`/info`, aggregate `/health`, split `/health/live` + `/health/ready` K8s
  probes, `/metrics`) as a **shared, versioned contract fragment**, so
  "standardised" is testable. It rides the SAME machinery as the business
  contract: both templates' spec discovery covers
  `contracts/ops/v[0-9]*/openapi.yaml`, with `contracts-semver` gating **every**
  major and `contracts-lint` linting only the **newest** per family (#1330), so a
  breaking change to the ops surface is a new ops major, never an in-place edit.
  **Install v2, not v1.** A fresh repo has no live v1 to preserve, and the ops-api
  payloads this skill installs beside it serve RFC 9457 problem+json on the two
  probe 503s — the v2 shape. Installing v1 here would make a brand-new repo both
  self-contradictory (a contract declaring `{"status":"down"}` beside a payload
  emitting problem details) and **born red** — the `.spectral.yaml` this skill
  installs is the exact-pin shim extending the org styleguide (#689), whose
  `org-problem-json-errors` rejects v1's 503s, and `contracts-lint` lints the
  newest major. Both halves of that now bite on the first PR.
  `contracts/ops/v1/openapi.yaml` still ships in the template tree for
  repos migrating an existing installation (see the ops how-to), but bootstrap
  never installs it.
  Installed verbatim (no placeholders — the ops contract is identical org-wide).
  The surface is **internal, on a separate management port** (never the public
  app port); `/info` is minimal by contract; enforcing the network boundary is
  the composition repo's job (#687/#719/#720). Never published as APIM products.
- `scripts/check-ops-conformance.zsh` (#688) — the **conformance checker**: curls
  a running service's `/info`, `/health`, `/health/live`, `/health/ready` and
  `/metrics` and validates them against the fragment's shapes (incl. the
  deprecated-major-needs-sunset rule). Since #1330 a probe answering **503** is
  validated as an RFC 9457 problem document, and a v1-envelope 503 is reported
  with a migration message pointing at the ops how-to. Exit 0 on conformance,
  non-zero naming the failing path. Installed verbatim. Note the checker only
  inspects a 503 it actually receives — a healthy service never emits one, so a
  green run does not prove the probe bodies were migrated.
- `.github/workflows/ops-conformance.yml` (#688) — a **standalone** job that
  builds the canonical container, waits for `/health/ready`, and runs the checker
  against the running service (independent of epic #704's rest harness; #704 may
  later fold it into the `acceptance (rest)` leg). Also **path-conditional**
  (`paths: contracts/ops/**` + its own wiring) — never a required context.
  **Render it only when the repo has a Dockerfile at its ROOT** — the job runs a
  bare `docker build .`, which reads `./Dockerfile` only. Do **not** key this on
  `has_dockerfile`: that flag is also true for `docker/Dockerfile` and for any
  Dockerfile at depth ≤ 3, so a repo whose container lives elsewhere would get a
  workflow that reds on its first run. When there is no root
  Dockerfile, **omit this workflow** (still install the fragment + checker) and
  add a Step 5 checklist TODO — *"wire `ops-conformance.yml` once the service has
  a canonical container"* — because its first step is `docker build .`, so
  shipping it into a Dockerfile-less repo is a guaranteed-red check on every PR.

```bash
"<skill-base-dir>/scripts/render.zsh" \
  --templates "<skill-base-dir>/templates" --out "<staging-dir>" \
  --project-name "<name>" --default-branch "<branch>" \
  common/contracts/v1/openapi.yaml.tmpl \
  common/.spectral.yaml \
  common/CONTRACTS.md.tmpl \
  common/.github/scripts/check-contracts-semver.sh \
  common/.github/workflows/contracts-lint.yml.tmpl \
  common/.github/workflows/spec-publish.yml.tmpl \
  common/.github/workflows/contracts-semver.yml.tmpl \
  common/contracts/ops/v2/openapi.yaml \
  common/scripts/check-ops-conformance.zsh
```

On a **sole-Go** repo drop `contracts-lint.yml.tmpl` and `contracts-semver.yml.tmpl`
from that list: its gate runs both checks (§3b's sole-Go subtraction, #2617).
`check-contracts-semver.sh`, `.spectral.yaml` and `spec-publish.yml` still render.

Then render the ops-conformance workflow **only when the repo has a ROOT
`Dockerfile`** (see the bullet above — omit it, with a Step 5 TODO, otherwise;
`has_dockerfile` is deliberately NOT the signal here):

```bash
"<skill-base-dir>/scripts/render.zsh" \
  --templates "<skill-base-dir>/templates" --out "<staging-dir>" \
  --default-branch "<branch>" \
  common/.github/workflows/ops-conformance.yml.tmpl
```

The ops surface (`contracts/ops/`, the checker, and its Dockerfile-gated
workflow) installs **alongside the contracts block** — it is a contract artifact
gated by the same lint/semver machinery. Spring gets `/info` and `/metrics` via
Actuator (`spring-config-advisor`'s conforms-to-ops-api check) and the three
health paths from the **Spring resilience payload below** (#1141); every other
language plugin owns its canonical implementation of the same fragment.

**Python canonical implementation (#688).** For a Python **service** repo, also
install the blessed non-Spring realization — a self-contained OTel-SDK +
Prometheus-exporter module serving `/info`, `/health`, `/metrics` (it passes
`check-ops-conformance.zsh` unchanged). Copied verbatim (no placeholders).

*Applicability — gate before you install.* Evaluate in order, first match wins:

1. **A Python LIBRARY rather than a service → skip this block**, and say so in the
   Step-5 checklist: a library has no ops surface to expose and no dependency
   clients to circuit-break, so a management port and a health endpoint are noise
   at best. Judge it from **runnable-service evidence** — a `__main__`, a console
   script / entry point, or the module a Dockerfile entrypoint runs — and from
   `interfaces`, which unlike the Java case **is** populated on Python (v1
   interface detection is Python-only). `interfaces` is a **set**, so
   `["rest", "library"]` is a service that also publishes a library and does
   **not** skip; only a library-only repo with no runnable artifact does.
2. **Genuinely ambiguous** (a library that also ships a demo entrypoint) →
   **surface the install-or-skip choice in the Step-2 plan** for the user to
   confirm, rather than defaulting either way.
3. **Otherwise (a runnable Python service)** → **install** per the render command
   below.

Unlike the `common/…` artifacts (whose relpath maps 1:1 into the repo), these need
an explicit destination — **detect the package directory** and place them there:
`ops_api.py` → `src/<package>/ops_api.py` (the package that `python -m
<package>.ops_api` resolves) — and **if zero or several candidate packages
qualify** (a multi-package `src/`, or a flat layout with no package at all),
**surface the destination choice in the Step-2 plan** for the user to confirm
rather than guessing: placed in a package the entrypoint never imports, the ops
surface and the resilience payload coupled to it are simply dead code nothing
detects. Then the shipped `README.md` alongside it, and **fold
`requirements.txt`'s three deps into the project's dependency set** (the existing
Python confirmed-edit model — `pyproject.toml`/`requirements.txt`) rather than
dropping a second root `requirements.txt`. Whenever this block installs, the
**Python resilience payload below** (#1143) installs with it — it supplies the
ops-api v1.1 `components` map and the hard/soft readiness hinge that `ops_api`
reports.

```bash
"<skill-base-dir>/scripts/render.zsh" \
  --templates "<skill-base-dir>/templates" --out "<staging-dir>" \
  languages/python/ops-api/ops_api.py \
  languages/python/ops-api/requirements.txt \
  languages/python/ops-api/README.md
```

**Python resilience + dependency health (#1143).** Whenever the Python ops-api
block above **installed**, also install the blessed resilience payload —
`circuitbreaker` + `tenacity` wired around dependency clients per the six-mandate
policy, plus the ops-api v1.1 `components` map on `/health` and the hard/soft
readiness hinge, both read passively from breaker state. It **extends** the
ops-api payload rather than standing alone: `dependency_health` imports
`Dependency` from `ops_api` and is passed to `OpsConfig`, so the two are placed
together or not at all.

*Applicability — gate before you install.* The gate is **the Python ops-api
block's own outcome and nothing else**, which is what makes "placed together or
not at all" true rather than aspirational — every condition that could skip this
payload is tested *there* (its cases 1 library and 2 ambiguous-so-ask), so there
is no second gate to disagree with. Two exhaustive cases:

1. **The Python ops-api block skipped** — its case 1, or its case 2 answered
   *skip* → **skip this too**, for the same reason it skipped. A library has
   nothing to circuit-break. That judgement is made *there*, never re-tested here.
2. **The Python ops-api block installed** → **install** per the render command
   below.

If you ever need a condition that skips *this* payload but not the ops-api one,
add it to the ops-api gate instead — a fresh condition here would silently
re-introduce the split this gate exists to prevent (an `OpsConfig` wired to
report `components` with no `DependencyHealth` to supply them).

**Deps — fold `requirements.txt`'s two pins into the project's dependency set**
(`pyproject.toml` / the existing `requirements.txt`), exactly as the ops-api
block's three were folded. Never drop a second `requirements.txt` at the repo
root, and never place `dependency_catalog.py` without its pins — its
`circuitbreaker` / `tenacity` imports won't resolve and the service stops starting.

Placement follows the ops-api block's rules, with these payload-specific ones:

- **`dependency_health.py` goes in the SAME package as `ops_api.py`** — it imports
  `Dependency` from it and is handed to `OpsConfig`. `dependency_catalog.py`
  normally sits there too; `pricing_api_client.py` takes whatever module its domain
  code lives in.
- **Leave the intra-payload imports alone — they are already placement-proof.**
  `dependency_health.py` and `pricing_api_client.py` import their siblings through
  a `try: from .sibling import X / except ImportError: from sibling import X`
  pair, relative FIRST. That is the Python counterpart of the Java payload's
  flagged `package` line, and it needs no fix-up: inside a package (the normal
  case) the relative form binds, and in a flat layout the fallback does. **Do not
  "tidy" it into a single bare `from ops_api import …`** — Python 3 has no
  implicit relative imports, so inside `src/<pkg>/` that raises
  `ModuleNotFoundError` at startup and the service never boots. If you place the
  three modules in *different* packages, that is the one case the pair cannot
  cover: qualify the imports to match.
- **`resilience-dependencies.properties` goes BESIDE `dependency_catalog.py`**,
  not at the repo root: `DependencyCatalog.load()` reads it from
  `Path(__file__).with_name(...)` so it resolves the same under any working
  directory. `$OPS_DEPENDENCIES_FILE` overrides it for a mounted ConfigMap.
- **`resilience-dependencies.properties` must reach the INSTALLED package (#2182).**
  Beside the module is where a source or editable run finds it, but a
  non-editable install (`pip install .`, the usual container `Dockerfile` shape)
  ships only the files the build backend packages, and setuptools packages no
  non-Python file it is not told about. A missing default file reads as *no
  dependencies declared*, so the first guarded client fails at wiring time with
  `dependency '<name>' is guarded in code but not declared`: the image cannot
  start, although every local and editable run works. So, as part of this
  payload's merge, by build backend:
  - **`pyproject.toml` builds with setuptools** (its `[build-system]` names
    setuptools, or it has none, which pip builds with setuptools) → as a
    confirmed edit under the Python confirmed-edit model (snapshot, parse check,
    restore), add `"resilience-dependencies.properties"` to the list of the package
    the file was placed in, under `[tool.setuptools.package-data]` (`aido =
    ["store/schema.sql", …]` gains it).
    Create the table, or the package's key, when absent. **Idempotent:** when that
    list already names the file, or a glob matching it (`"*.properties"`, `"*"`),
    add nothing, so a re-run never duplicates the entry.
  - **any other backend, setuptools configured outside `pyproject.toml`**
    (`setup.py`, `setup.cfg`, `MANIFEST.in`)**, or that edit declined or rolled
    back** → bootstrap does not edit it. Carry an explicit Step-5 checklist item
    naming `<package>/resilience-dependencies.properties`
    as a file the human must include in the built artifact, with this symptom.
    Never stay silent: the gap shows only in the image.
  - **no `pyproject.toml`, `setup.py` or `setup.cfg`** (nothing can install the
    service) → nothing to register; the file beside the module is what it reads.
- **The shipped `README.md` must NOT take the ops-api block's README rule.** That
  rule ("alongside `ops_api.py`") would put this payload's README at the exact
  path the ops-api payload's README already occupies, and whichever is staged
  second silently clobbers the other. Place this one beside it as
  **`RESILIENCE.md`** instead, and keep both.
- **Replace the two worked-example dependencies during placement.** `orders-db`
  and `pricing-api` are illustrations. Left verbatim they **fail startup** on
  `require_all_declared_guarded()`, because no client guards them — and if that
  call is skipped, `/health` instead reports two dependencies the service does not
  have as `up`: a conformant-shaped health surface that lies, which is the exact
  failure this payload exists to prevent. Substitute the service's real direct
  dependencies (ask, or derive them from the detected stack), classifying each
  `hard` or `soft`. If they genuinely cannot be determined during the run, carry an
  explicit Step-5 checklist item — and state **THIS payload's symptom**: startup
  will **fail** on `require_all_declared_guarded()` until the placeholders are
  replaced with guarded real dependencies, and skipping that guard instead yields a
  `/health` that reports dependencies the service does not have. Never leave them
  verbatim and unrecorded.
- **Record — do not perform — the `require_all_declared_guarded()` wiring.**
  Bootstrap does not edit the service entrypoint, and at staging time no
  dependency clients are routed through the catalog yet, so calling it here would
  only guarantee a startup failure in the adopter's deployable. Carry a Step-5
  checklist item instead: startup must call
  `DependencyCatalog.require_all_declared_guarded()` once the dependency clients
  are constructed (the placed `RESILIENCE.md` shows the four-line wiring). A
  declared dependency that no client guards keeps a breaker that can never leave
  `closed`, so `/health` would swear it is `up` straight through an outage — the
  mirror of the undeclared-in-code case, and the reason the two guards are only
  useful as a pair.

**`pricing_api_client.py` is rendered by its own command** so the omit path can
drop it. It cannot break startup (nothing imports it until you do, and it takes
its base URL as a constructor argument), so placing it unadapted leaves dead code
rather than a red build — but it still names a dependency the service does not
have. **Adapt** it to the real dependency, or **omit** it and point the Step-5
checklist at the placed `RESILIENCE.md` for the reference shape.

```bash
"<skill-base-dir>/scripts/render.zsh" \
  --templates "<skill-base-dir>/templates" --out "<staging-dir>" \
  languages/python/resilience/requirements.txt \
  languages/python/resilience/resilience-dependencies.properties \
  languages/python/resilience/dependency_catalog.py \
  languages/python/resilience/dependency_health.py \
  languages/python/resilience/README.md
```

```bash
# only on the ADAPT path -- see above
"<skill-base-dir>/scripts/render.zsh" \
  --templates "<skill-base-dir>/templates" --out "<staging-dir>" \
  languages/python/resilience/pricing_api_client.py
```

**Java canonical implementation (#935).** For a **non-Spring** Java service repo,
install the blessed realization — a self-contained OTel-SDK + Prometheus-exporter
class serving `/info`, `/health`, `/metrics` (it passes `check-ops-conformance.zsh`
unchanged). Whenever this block installs, the **Java resilience payload below**
(#1142) installs with it: it supplies the ops-api v1.1 `components` map and the
hard/soft readiness hinge that `OpsApi` reports.

*Applicability — gate before you install.* Evaluate these conditions **in order,
first match wins** — a *skip* always beats an *install*, so the Spring and Maven
checks are tested **before** the build-DSL branch (a Groovy-DSL Spring Boot repo
must skip, not install):

1. **Spring → skip this block**; Spring is handled by the **resilience payload
   below** (#1141, which serves the three health paths) plus
   `spring-config-advisor`'s conforms-to-ops-api check. *Spring* means the `org.springframework.boot`
   Gradle plugin is applied **or** any `org.springframework.boot` dependency
   appears in a build file (check the build files from Step-1 detection). Plain
   Spring *Framework* without Boot/Actuator is the ambiguous middle — treat it as
   non-Spring (fall through) and note the Actuator-absence assumption in the
   Step-5 checklist.
2. **A Java LIBRARY rather than a service → skip this block**, and say so in the
   Step-5 checklist: a library has no ops surface to expose and no dependency
   clients to circuit-break, so a management port and a health endpoint in one are
   noise at best. Judge it from **runnable-service evidence**, not from
   `interfaces` (interface detection is Python-only in v1, so on a Java repo
   `interfaces` is `[]` unless the user overrode it, and a `["library"]` test would
   never fire): a **service** applies the `application` (or shadow) Gradle plugin,
   has a `main` the Dockerfile entrypoint runs, or is the artifact a
   `bootJar`/container build produces; a published JAR with no runnable artifact is
   a library. When `interfaces` **is** populated, treat it as confirmation — it is
   a **set**, so `["rest", "library"]` is a service that also publishes a library
   and does **not** skip. If the evidence is genuinely ambiguous, surface the
   install-or-skip choice in the Step-2 plan rather than defaulting either way.
3. **Maven repo → skip this block entirely** — the Step-3 Java gate already
   rejected Java-specific generation (no `OpsApi.java`, no Gradle fragment; an
   orphan `build.gradle.kts` snippet in a Maven repo is worse than nothing).
4. **Groovy-DSL Gradle (Kotlin conversion declined in Step 4c)** → there is no
   `build.gradle.kts` to fold into, so pick **one** of:
   - **fold-and-install** — fold the dependencies into the existing
     `build.gradle` (Groovy syntax) **and** place `OpsApi.java` + `README.md`; or
   - **defer the ENTIRE payload** — no `OpsApi.java`, no `README.md`, no dep
     folding — behind a single Step-5 checklist TODO until the Kotlin conversion
     lands.

   **Never place `OpsApi.java` without its dependencies** (its
   `io.opentelemetry.*` imports won't resolve and the repo stops compiling), and
   never create a `build.gradle.kts` beside a `build.gradle` (a broken dual-DSL
   build).
5. **Kotlin-DSL Gradle, non-Spring service** → the standard path: install per the
   render command below.

The **render command below applies only to cases 4 (fold-and-install) and 5** —
in the skip/defer cases (1, 2, 3, and 4-defer) do **not** run it.

Like the Python payload these need an explicit destination, plus a Java-specific
`package` fix-up (Java couples a file's package to its directory):

- **Placement + package** — place `OpsApi.java` at
  `src/main/java/<base-pkg-path>/ops/OpsApi.java`, where `<base-pkg-path>` is
  **derived from the service's existing base package** (the common-ancestor
  package of its main source set) with `.ops` appended. In a **multi-module**
  build, target the module that produces the **runnable service artifact** — the
  one applying the `application` (or shadow) plugin, or referenced by the
  Dockerfile entrypoint — not the root aggregator (which has no compiled source
  set); if zero or several modules qualify, surface the choice in the Step-2 plan
  for the user to confirm rather than guessing. Then **set the `package` line to
  match** — the shipped `package com.example.ops;` is a flagged placeholder,
  never keep it.
- **Deps** — **fold `build.gradle.kts`'s dependency block into the module's own
  build script** — `build.gradle.kts` in case 5, or the existing Groovy
  `build.gradle` in case 4-fold-and-install (the shipped file is a fragment, not
  a standalone build file) — rather than dropping a second build script.
- Put the shipped `README.md` alongside `OpsApi.java`.

```bash
"<skill-base-dir>/scripts/render.zsh" \
  --templates "<skill-base-dir>/templates" --out "<staging-dir>" \
  languages/java/ops-api/OpsApi.java \
  languages/java/ops-api/build.gradle.kts \
  languages/java/ops-api/README.md
```

**Go canonical implementation (#1192).** For a Go **service** repo, also install
the blessed Go realization — a self-contained OTel-SDK + Prometheus-exporter
package serving all five endpoints on the management port (it passes
`check-ops-conformance.zsh` unchanged). Copied verbatim (no placeholders). Unlike
the Java payload there is no `package` fix-up: a Go file's package name is
declared, not derived from its directory, so `package ops` needs no edit — but
only because you give it **its own directory**. Dropped beside files that declare
a different package it is a hard compile error (`found packages … and ops`), so
the placement rule below is what makes the no-fix-up claim true.

*Applicability — gate before you install.* Evaluate in order, first match wins:

1. **A Go LIBRARY rather than a service → skip this block**, and say so in the
   Step-5 checklist: a library has no ops surface to expose and no dependency
   clients to circuit-break. Judge it from **runnable-service evidence** — a
   `package main` with a `func main()`, a `cmd/` tree, or the import path
   `.ko.yaml` builds — not from `interfaces` (interface detection is Python-only
   in v1, so on a Go repo it is `[]` unless the user overrode it, and a
   `["library"]` test would never fire). A module of packages with no `main` is a
   library.

   **Read `interfaces` only through its evidence, everywhere in this gate.** An
   entry counts as the user's word **only** when its evidence is
   `"user override"`. On a polyglot repo the Python-only detector populates
   `interfaces` from the *Python* half, so a detected `["library"]` describes a
   Python package and a detected `["rest"]` a Python service — neither says
   anything about the Go module beside it. **Detector-populated entries neither
   confirm nor contradict, in any case of this gate: judge from the
   runnable-service evidence alone.** Read the other way, a Python package's
   `["library"]` would stop the run to ask about a contradiction the user never
   made, and a Python service's `["rest"]` would install an ops surface into a Go
   library.

   With that scoping, a **user-override** `interfaces` behaves as you would
   expect: treat it as confirmation — it is a **set**, so `["rest", "library"]` is
   a service that also publishes a library and does **not** skip. **But a
   user-override `interfaces` that CONTRADICTS the evidence is case 2, not a
   skip** — if it carries any non-`library` entry while the evidence says library,
   do **not** skip here; fall through.
2. **Genuinely ambiguous** → **surface the install-or-skip choice in the Step-2
   plan** for the user to confirm, rather than defaulting either way. Three shapes
   qualify; the last two are the easily-missed ones, and they are **mirror images**
   of each other:
   - a library that also ships a demo `cmd/`;
   - **user says library, evidence says service** — a user-set `["library"]` on a
     repo with a `cmd/` tree. Without this the contradiction falls through to case
     3 and installs an ops surface into a repo the user explicitly called a
     library;
   - **user says service, evidence says library** — a user-set `["rest"]` on a
     repo with no `main`. This one reaches case *1* first, so case 1 carries the
     matching escape above; without it the payload is silently skipped for a repo
     the user explicitly called a service.

   The principle behind all three: a **user-override** `interfaces` is
   *confirmation* when it agrees with the evidence and an *ambiguity* when it does
   not, and is never overridden without asking, in **either** direction. A
   detector-populated one is neither — see case 1.
3. **Otherwise (a runnable Go service)** → **install** per the render command
   below.

**Check the `go` directive before you install, and fix it in the same pass.** The
payload registers `http.ServeMux` **method patterns** (`GET /health`), a grammar
the standard library gates on the module's **`go` directive** — not on the
installed toolchain. So a `go.mod` still declaring `go 1.21` compiles the payload
without error or warning and then answers **404 on every ops endpoint**.

**Read the directive of the `go.mod` you are actually folding the requires into**
— the module you chose in *Placement* below. `language_meta.go.version` from
Step-1 detection answers this **only for a single-module repo**: detection parses
the **root** `go.mod` and ignores nested ones, so in the multi-module case the
placement rule explicitly contemplates, a root saying `go 1.24` tells you nothing
about a service submodule still saying `go 1.21`. Re-read the target module's
directive there. (Detection only ever sees a **root** `go.mod`, so a repo whose
`go.mod`s all live in subdirectories is not classified as Go at all and this block
never runs for it *unless the user names `go` at Q4*, which is why **Step 1**
carries the rule: it surfaces the nested modules before Q4, and records the
not-installed checklist line only when Q4 never fires. Nothing here can catch it.)

Then branch on the directive you just read:

- **Detection reported `version_source == "default"` for the root, OR you could
  not read a directive from the target `go.mod`** → **you have a guess, not a
  directive.** Detection substitutes a default (`1.26`) when the `go` directive
  is missing or unparseable, and that guess sails through the `≥ 1.22` test below
  — while a `go.mod` with *no* `go` directive is treated by the toolchain as
  `go1.16`, precisely the 404 case this paragraph exists to prevent. So read the
  target `go.mod` directly and treat a missing directive exactly as `< 1.22`.
- **`go` ≥ 1.22 (parsed)** → install as normal.
- **`go` < 1.22, missing, or unparseable** → **raise the directive to at least
  `go 1.22`** — a routine, additive edit in that no syntax is removed, but **not
  a semantic no-op**: `go 1.22` also switches the module to per-iteration `for`-loop
  variable scoping, which applies to all of its existing code. Say so on the plan
  line rather than presenting the bump as inert, and run the module's tests after
  applying it. **Surface that bump as its own line in the Step-2 plan**: it edits a file
  the payload does not own, and it is the only place the user can say no —
  *declining that line* is exactly what triggers the deferral below. Note the
  applied bump in the Step-5 checklist too.

  **When the target module is itself a Step-2 question** (the *Placement* rule
  below surfaces the choice whenever zero or several modules qualify), the bump
  cannot name one module yet — so read the `go` directive of **every candidate**
  and put one line per candidate in the same plan, each giving its current
  directive and the bump that would apply if it is chosen. The user's decline of
  the bump **for the module they pick** is the deferral trigger. Never bump a
  directive that was not named in the plan, and never substitute the root's
  directive to have something concrete to show — that is the substitution the
  paragraph above forbids.

  If the user **declines**,
  **defer the ENTIRE payload** behind a Step-5 TODO rather than placing a package
  whose every route silently 404s — a surface that answers 404 is worse than an
  absent one, because the `ops-conformance` job then reports a *broken* service
  rather than a missing one.

Like the Python and Java payloads these need an explicit destination:

- **Placement** — `opsapi.go` → `internal/ops/opsapi.go` (the conventional spot;
  `internal/` keeps it unimportable outside the module, which is right for a
  management surface). It must land in a directory that is **empty or already
  `package ops`** — anywhere else the declared `package ops` collides with the
  neighbours' package and the module stops compiling. In a **multi-module** repo,
  or one whose layout puts service code elsewhere, target the module that produces
  the **runnable service binary** — the one `.ko.yaml` builds or that owns
  `cmd/<service>` — and if zero or several qualify, surface the choice in the
  Step-2 plan rather than guessing. That module is also the one whose `go`
  directive the check above must read. Put the shipped `README.md` **and
  `go.mod.deps`** alongside it — the README points at `go.mod.deps` "beside this
  file", so discarding the fragment after folding leaves that reference dangling.
- **Deps** — **place `opsapi.go` into the repo FIRST**, then **fold
  `go.mod.deps`' `require` block into that module's own `go.mod`** (the shipped
  file is a fragment, not a module file) and run `go mod tidy` **from the module
  directory** — or run the equivalent `go get` line from the README and let the
  toolchain write them.

  **The order is load-bearing: never run `go mod tidy` while `opsapi.go` is still
  only in the staging directory.** Tidy removes every requirement no package in
  the working tree imports, so it would silently strip the block you just folded
  and exit 0 — leaving the payload placed with unresolvable
  `go.opentelemetry.io/*` imports, which is exactly the never-place-without-its-
  requires failure below, arriving through the one door that rule does not guard.

  If `go mod tidy` **fails** (no module-proxy access in a sandboxed run, or a
  `vendor/` tree that also needs `go mod vendor`), **keep the folded `require`
  block** and record a Step-5 checklist line naming the command to re-run. Never
  drop requires to make the command succeed. **Never place `opsapi.go` without its
  requires** — its `go.opentelemetry.io/*` imports won't resolve and the module
  stops building.

```bash
"<skill-base-dir>/scripts/render.zsh" \
  --templates "<skill-base-dir>/templates" --out "<staging-dir>" \
  languages/go/ops-api/opsapi.go \
  languages/go/ops-api/go.mod.deps \
  languages/go/ops-api/README.md
```

Whenever this block installs, the **Go resilience payload below** (#1144) installs
with it — it supplies the ops-api v1.1 `components` map and the hard/soft readiness
hinge that `opsapi.go` reports.

**Go resilience + dependency health (#1144).** Whenever the Go ops-api block above
**installed**, also install the blessed resilience payload — `sony/gobreaker` wired
around dependency clients per the six-mandate policy, plus the `components` map and
the hard/soft readiness hinge, both read passively from breaker state. It
**extends** the ops-api payload rather than standing alone: `dependency_health.go`
implements that payload's `DependencyHealthSource` and returns its `Dependency`
values, so the two are placed together or not at all.

*Applicability — gate before you install.* The gate is **the Go ops-api block's own
outcome and nothing else**, which is what makes "placed together or not at all"
true rather than aspirational — every condition that could skip this payload is
tested *there* (its library case, its ambiguous-so-ask case, and the go-directive
deferral). Two exhaustive cases:

1. **The Go ops-api block skipped or deferred** → **skip this too**, for the same
   reason it skipped. A library has nothing to circuit-break, and a payload whose
   routes 404 has nothing to report to. That judgement is made *there*, never
   re-tested here.
2. **The Go ops-api block installed** → **install** per the render command below.

If you ever need a condition that skips *this* payload but not the ops-api one, add
it to the ops-api gate instead — a fresh condition here would silently re-introduce
the split this gate exists to prevent (a `Config.Dependencies` wired to report
`components` with no source to supply them).

This payload also shares the ops-api block's **`go` ≥ 1.22 floor** for a second,
independent reason — `dependency_catalog.go` imports `math/rand/v2` — so the
inherited gate is a requirement here, not a coincidence.

Placement follows the ops-api block's rules, with these payload-specific ones:

- **Every file you place goes in ONE directory of their own, conventionally
  `internal/resilience/`** — `dependency_catalog.go`, `dependency_health.go`,
  `resilience-dependencies.properties` and the shipped `README.md`, plus
  `pricing_api_client.go` **only on the adapt path** (see the adapt-or-omit bullet
  below). That directory must be **empty or already `package resilience`**:
  dropped beside files declaring any other package it is the same compile error,
  so pick a fresh directory rather than the nearest plausible one. Beside, not
  inside, the ops package: the import direction is one-way
  and load-bearing (`resilience` imports `ops`, never the reverse), which is what
  keeps the ops package free of any breaker library exactly as its own doc comment
  promises. Every `.go` file here declares `package resilience`, so splitting them
  across directories is a compile error (`found packages … and resilience`) and the
  unqualified `Call`/`Catalog`/`NotADependency` references stop resolving. **Unlike
  the Python payload, the worked-example client does NOT move next to its domain
  code** — adapt it in place.
- **This payload's `README.md` and `go.mod.deps` do NOT take the ops-api block's
  "alongside it" rule.** Both payloads ship files with those exact names; staged
  into `internal/ops/` the second silently clobbers the first, destroying the
  ops-api payload's own adoption doc and its OTel require fragment. Place this
  payload's `README.md` in `internal/resilience/` with its sources, and treat its
  `go.mod.deps` as a fold-only fragment (see *Deps*) — do not copy it anywhere the
  ops-api one already sits.
- **Fix the ONE flagged import.** `dependency_health.go` carries
  `ops "example.com/service/internal/ops"` with a `<-- CHANGE THIS IMPORT` marker;
  re-point it at the real module path **of the module you placed `opsapi.go` into**
  — its `go.mod` `module` line plus the path of the directory `opsapi.go`
  **actually landed in, relative to THAT MODULE'S root** (the directory holding
  the `go.mod` you folded into, *not* the repo root), normally `internal/ops`
  (the ops-api block allows another when `internal/ops/` is occupied). The
  distinction bites in a multi-module repo: for module
  `github.com/org/svc/services/api` with the file at
  `services/api/internal/ops/`, the import is
  `github.com/org/svc/services/api/internal/ops` — the repo-relative reading
  doubles the `services/api` segment and does not resolve.
  **Fix it BEFORE running `go mod tidy`**: an unfixed `example.com/service/…`
  makes tidy fail, and the failure branch below sends you straight back to this
  bullet rather than letting you defer it. It is the only *flagged* placeholder
  in this payload — a Go file declares its own package name, so unlike the Java
  sibling there is no `package` line to re-set.
- **`resilience-dependencies.properties` must sit in the SAME directory as the
  `.go` files**, because it is `//go:embed`-ed into the binary at build time — the
  compiler resolves that path, so it is a build-time requirement, not a convention.
  Embedding is what makes the declaration reach the runtime at all: the blessed Go
  image is ko onto `distroless/static`, which ships no data files, so a declaration
  read from the working directory would simply not exist there.
  `$OPS_DEPENDENCIES_FILE` still overrides it at runtime for a mounted ConfigMap.
- **Substitute the repo's real direct dependencies** for the two worked examples,
  **classifying each `hard` or `soft`** (ask, or derive them from the detected
  stack). **If they genuinely cannot be determined during the run, leave the
  examples and carry an explicit Step-5 checklist item** naming this payload's
  symptom: `/health` reports two dependencies the service does not have as `up`,
  and startup fails on `RequireAllDeclaredGuarded` once that call is wired. Never
  guess names or kinds, and never leave them verbatim and unrecorded.
- **Record — do not perform — the startup wiring.** Bootstrap does not edit the
  entrypoint, and at staging time no client is routed through the catalog, so
  calling the guard here would only guarantee a startup failure in the adopter's
  deployable. Carry Step-5 checklist items instead: (a) startup must call
  `catalog.RequireAllDeclaredGuarded()` once every client is built, and (b)
  `resilience.NewDependencyHealth(catalog)` must be passed to
  `ops.Config.Dependencies`, and (c) **each dependency client's constructor must
  call `catalog.RequireDeclared(<name>)`** — the only writer of the guarded set
  that (a) reads, so without it (a) refuses every declared dependency and the pod
  never boots. Without (b) `/health` stays a blind ops-api v1.0;
  without (a) a declared-but-unguarded dependency keeps a breaker that can never
  leave `closed`, so `/health` reports it `up` straight through an outage. The
  placed `README.md` shows both wirings.
- **`pricing_api_client.go` is a worked example, not service code.** **Decide
  adapt-or-omit in the Step-2 plan**, as its own line — the second render command
  below is keyed on that decision. On the **omit** path do not run it, and point a
  Step-5 checklist item at the placed `README.md` for the reference shape. On the
  **adapt** path rename it to the real dependency and keep its `DependencyName` in
  lockstep with the declaration file, or its `RequireDeclared` claim fails at
  startup. As shipped it requires `PRICING_API_BASE_URL` and refuses to construct
  without it.
- **Deps — the same rules as the ops-api block, not just its order rule.** Place
  the `.go` files first, then fold `go.mod.deps`' single `require` line into the
  same `go.mod`, then `go mod tidy` from the module directory. Run tidy first and
  it strips the gobreaker line (nothing in the tree imports it yet) and exits 0.
  **If `go mod tidy` fails, read the message before deciding.** When it names
  **any unresolvable import of the ops package** — the shipped
  `example.com/service/…` or a path you derived yourself — the flagged import
  was left unfixed or derived wrongly: re-derive it from the `module` line plus
  the placement directory relative to that module's root, fix it, and re-run.
  Only when it names module-proxy/network access or a `vendor/` tree that also
  needs `go mod vendor`, **keep the folded require** and record a Step-5 line
  naming the command to re-run. Any other failure: stop and surface it rather
  than deferring. Never drop the require to make the command
  succeed, and **never place these `.go` files without it** (the
  `github.com/sony/gobreaker/v2` import won't resolve and the module stops
  building).

```bash
"<skill-base-dir>/scripts/render.zsh" \
  --templates "<skill-base-dir>/templates" --out "<staging-dir>" \
  languages/go/resilience/dependency_catalog.go \
  languages/go/resilience/dependency_health.go \
  languages/go/resilience/go.mod.deps \
  languages/go/resilience/resilience-dependencies.properties \
  languages/go/resilience/README.md
```

Then the worked example, unless the Step-2 plan says to omit it:

```bash
"<skill-base-dir>/scripts/render.zsh" \
  --templates "<skill-base-dir>/templates" --out "<staging-dir>" \
  languages/go/resilience/pricing_api_client.go
```

**Both payloads ship a `go.mod.deps`, and they are different files** — the ops-api
one requires the OTel and Prometheus modules, this one requires `gobreaker`. Fold
**both** into the module's `go.mod`; taking only the second leaves the ops surface
without its exporters, and only the first leaves the catalog without its breaker.

**Go identity — in-process OIDC validation (#2861).** Whenever the Go ops-api block
above **installed** into a service with an HTTP or gRPC application surface, also
install the blessed identity payload: issuer-allowlisted
access-token validation with `coreos/go-oidc/v3`, claim extraction into a
request-scoped value, and the authorization seam a handler decides from. It realizes
the identity position (ARCHITECTURE.md, *Identity and authorization*, #1186): the
service validates and authorizes, a gateway never instead.

*Applicability — gate before you install.* The gate is **the Go ops-api block's own
outcome, then whether the service has an inbound application surface — routes
served over `net/http` or an application `grpc.Server`**. The first half is the
resilience payload's reason: the ops-surface carve-out this payload depends on is
the management port that block serves, and `carveout_test.go` imports that block's
package. The second half is the payload's shape: it ships the inbound token rule —
an `http.Handler` middleware, and for gRPC the server interceptors of
`interceptor.go` — plus the outbound token clients of `s2s.go`, so the gate keys
on the inbound half. A service with neither surface therefore gets no
`ServiceAccount` either; widening the gate to give workers and message consumers
that half is #2881:

- **The Go ops-api block skipped or deferred** → **skip this too**. A library has
  no inbound requests to validate, and a deferred ops surface has no management
  port to carve out.
- **The Go ops-api block installed, but the service serves application routes
  over neither `net/http` nor an application `grpc.Server`** — a message consumer,
  a worker → **skip this too**.
- **The Go ops-api block installed and the service serves application routes over
  `net/http`, an application `grpc.Server`, or both** → **install** per the base
  render command below, plus the gRPC render command when it runs an application
  `grpc.Server`.

Placement follows the ops-api block's rules, with these payload-specific ones:

- **Every file the render commands below list goes into ONE directory of its own,
  conventionally `internal/identity/` (package `identity`)**, of the module
  `opsapi.go` went into. The directory must be **empty or hold only an earlier copy
  of this payload**; anything else there, another `package identity` included, means
  a fresh directory, recorded in the Step-2 plan. Its `README.md` and
  `go.mod.deps` share names with the other Go payloads' files, so they go **only**
  here, never beside `opsapi.go`.
- **Fix the ONE flagged import** in `carveout_test.go`:
  `ops "example.com/service/internal/ops"` with a `<-- CHANGE THIS IMPORT` marker,
  re-pointed exactly as the resilience payload's (the `module` line of the module
  you placed `opsapi.go` into, plus its directory relative to that module's root).
  Fix it **before** `go mod tidy`.
- **Deps** — place the `.go` files first, then fold `go.mod.deps`' `require`
  lines into the same `go.mod`, then `go mod tidy` from the module
  directory, under the resilience payload's *Deps* rules unchanged: tidy run first
  strips the lines and exits 0, and a tidy failure is read before it is deferred.
  Never place the `.go` files without the require. `go.mod.deps` carries **no**
  `google.golang.org/grpc` require, on purpose: the interceptors are placed only
  for a service that builds a `grpc.Server`, which already requires grpc, and the
  Go ops-api payload's `otlpmetricgrpc` exporter brings it into the module graph
  regardless.
- **Record — do not perform — the wiring.** Bootstrap does not edit the entrypoint.
  Carry Step-5 checklist items instead: (a) set `OIDC_ISSUERS` and `OIDC_AUDIENCE`
  per environment, each deployed environment listing only its own provider; (b) by
  surface: for `net/http`, wrap the **application** handler — never the management
  server — with `identity.Middleware`; for gRPC, register
  `grpc.ChainUnaryInterceptor(identity.UnaryServerInterceptor(validator))` and
  `grpc.ChainStreamInterceptor(identity.StreamServerInterceptor(validator))` on the
  **application** `grpc.Server`, never on the management server, with no
  per-method exemption; a service serving both records both; (c) decide each tenant-naming route with
  `identity.RequireTenant`; (d) send each outbound HTTP service call through
  `identity.PropagatingTransport` or a `ServiceAccount` client, provisioning that
  client and its mounted secret per environment. The placed `README.md` shows the wiring and the local
  dev-issuer setup. **Never add a validation-disabling switch or a trusted-header
  mode to make a local run work**: the README's dev-issuer path is the only one.

```bash
"<skill-base-dir>/scripts/render.zsh" \
  --templates "<skill-base-dir>/templates" --out "<staging-dir>" \
  languages/go/identity/identity.go \
  languages/go/identity/claims.go \
  languages/go/identity/middleware.go \
  languages/go/identity/identity_test.go \
  languages/go/identity/carveout_test.go \
  languages/go/identity/s2s.go \
  languages/go/identity/s2s_test.go \
  languages/go/identity/go.mod.deps \
  languages/go/identity/README.md
```

Only for a service that runs an application `grpc.Server`, also render the gRPC
server interceptors into the same `internal/identity/` directory:

```bash
"<skill-base-dir>/scripts/render.zsh" \
  --templates "<skill-base-dir>/templates" --out "<staging-dir>" \
  languages/go/identity/interceptor.go \
  languages/go/identity/interceptor_test.go
```

*State D — an adoption gap, never a gap-fill candidate (#2887).* In State D the
payload is an **adoption gap** when this block's gate holds — the Go ops-api
payload is placed (`opsapi.go`) and the service serves application routes over
`net/http`, an application `grpc.Server`, or both — and the module holding
`opsapi.go` has no `package identity` directory at all. Offer it in the
Step-2 plan and install it as a fresh bootstrap would: the base render command
above, plus the gRPC render command when the service runs an application
`grpc.Server`, under this block's placement rules — never rendered blind at the
repo root, which is why `detect-stack.sh` never lists it in `missing_artifacts`.
A repo that already holds an earlier, partial copy of the payload is not this
adoption gap (follow-up #2892). The payload is placed, user-owned code, so it is neither stamped
(Step 3.6) nor tracked by `detect-template-drift.zsh`, and Step 3.6's table
carries no identity row.

**Node canonical implementation (#936).** For a Node **service** repo, also install
the blessed Node realization — a self-contained OTel-SDK + Prometheus-exporter
module serving all five endpoints on the management port from a single `node:http`
listener (it passes `check-ops-conformance.zsh` unchanged). Copied verbatim (no
placeholders). It is **TypeScript, NodeNext ESM**, type-checks clean under the
strict `tsconfig.json` this skill also installs (with `tsc --noEmit`, which is
that config's own bar — **emitting** from it additionally needs a
`"rootDir": "src"`, without which TypeScript 7 refuses with TS5011), and imports
**no web framework** — so it drops into an Express service, a Fastify service and
a service with no framework alike.

*Applicability — gate before you install.* Evaluate in order, first match wins.
Any outcome that leaves the repo **without** an ops surface — one of the five
skip shapes, or a case-6 ambiguity the user resolves as *skip* — gets a Step-5
checklist line naming which one fired (and, for case 6, that the user chose it),
because "no ops surface" is a decision a reader will otherwise read as an
omission, and the one the user personally made is the one most worth recording.

**Evaluate the gate against the candidate service PACKAGE, not the repo tree.**
In a single-package repo those are the same thing; in a workspace repo, *The
monorepo question* below identifies the package first, and cases 1-5 then
describe **that package**. This matters because the common workspace shape is an
SPA package beside a service package: judged per package it is an ordinary
case 7 install into the service, while judged tree-wide the same repo reads as
all three of case 1, case 6 and case 7 at once.

**Two escapes apply to the skip cases below, and they are load-bearing**: the
skips are evaluated *before* case 6, so without them the ambiguous shapes case 6
names would be unreachable and would silently skip a package the author means
you to ask about.

- **A user-override `interfaces` that contradicts the skip evidence is case 6,
  not a skip** — do not skip; fall through. Applies to all five, but what
  *contradicts* differs per case, so it is stated at each one; case 4 is the trap
  (a serverless HTTP handler is legitimately `rest`, so no interface value
  contradicts it — only the listener escape applies there). A
  **detector**-populated `interfaces` triggers nothing — see case 6.
- **A long-lived listener beats an absence-of-listener skip**, and it is judged
  by what the package **starts**, never by filenames. Cases 1, 3, 4 and 5 each
  presume no server entrypoint; a package that *also* has one is case 6, not a
  skip. Fall through. The evidence is a `start` script or image `CMD` that runs a
  long-lived HTTP server — `node dist/server.js`, but equally a framework server
  (`next start`, `nuxt start`, Angular SSR), which is exactly the shape a
  filename test misses. (Case 2 needs no such escape: it already requires "no
  server entrypoint" as its own evidence.)

1. **A frontend-only / SPA package (#683) → skip this block.** There is no server
   entrypoint to bind a management port to. Judge it from the absence of a
   long-lived listener together with the presence of a bundler/framework build
   (`vite`, `next`, `@angular/cli` and friends) — not from `interfaces`, whose
   detector is Python-only in v1 (on a JS repo it is `[]` unless the user
   overrode it, so a `["web-ui"]` test would never fire). *Both escapes apply.
   A `next`/`nuxt` package whose `start` script runs the framework's SSR server
   HAS a long-lived listener and is case 6, not a skip — only a static-export or
   bundle-only build skips. `web-ui` and `library` agree with this case; any
   other value — `rest`, `cli` — contradicts it.*
2. **A library-only package → skip this block.** A published package with no
   runnable service has no ops surface to expose and no dependency clients to
   circuit-break. The evidence is a `package.json` with `main`/`exports` and no
   long-lived listener — no `bin` that starts one, no `start` script that runs
   one, **no image `CMD` that runs one**, no `src/server.ts` / `src/main.ts` /
   `src/index.ts` that calls `listen`. (The `CMD` matters: a containerized service
   whose entrypoint is started only by its Dockerfile, with `main`/`exports`
   declared and no `start` script, otherwise satisfies every other negative here.)
   *`library` and `cli` agree with this case; any other value — `rest`, `web-ui`
   — contradicts it, and a contradiction is case 6, not a skip: do not skip here;
   fall through. (`cli` agrees because a package can publish a library and ship a
   command without ever starting a listener; case 5 covers the CLI half.)*
3. **A contract-consumer-only package (the §3k orval client) → skip this block.**
   It is a *caller* of an API, not a service that serves one. The evidence is an
   `orval` config and its generated client (§3k seeds it at `src/api/`) with no
   long-lived listener. *Both escapes apply: a package that consumes a contract
   **and** serves one is case 6, not a skip. `library`, `web-ui` and `cli` agree
   with this case; `rest` (or any other server-interface value) contradicts it.*
4. **A serverless / edge handler → skip this block.** It has no long-lived
   listener, so a management port is meaningless: the platform, not the process,
   owns liveness and readiness. The evidence is an exported handler plus a
   platform manifest (`serverless.yml`, `wrangler.toml`, `vercel.json`,
   `netlify.toml`, a `functions/` tree). *Only the listener escape applies here:
   skip only when there is no long-lived listener at all, and a package that also
   starts one is case 6 — fall through. **No `interfaces` value contradicts this
   case**, because an edge HTTP handler is legitimately `rest`; treating `rest` as
   a contradiction would send every serverless repo to case 6 and, on a "yes",
   install a management port into a function that cannot serve one.*
5. **A CLI-only package → skip this block.** A management port is meaningless in
   a process that runs and exits: there is nothing for a probe to reach between
   invocations. The evidence is a `bin` entry whose command completes and no
   long-lived listener. **This case is why the install arm is not a catch-all**: a
   `bin`-only CLI matches none of the four skips above (case 2's evidence is
   `main`/`exports`, which it need not have), so without it the gate would install
   a management listener and five OTel runtime dependencies into a process that
   exits. *Both escapes apply: a package that also starts a server is case 6, not
   a skip. `cli` and `library` agree with this case; any other value — `rest`,
   `web-ui` — contradicts it, and a contradiction is case 6, not a skip: do not
   skip here; fall through. (Case 4 is the only case no `interfaces` value
   contradicts, and it says so itself.)*
6. **Genuinely ambiguous** → **surface the install-or-skip choice in the Step-2
   plan** for the user to confirm, rather than defaulting either way. **Any shape
   an escape above routed here qualifies** — that list is open, not closed, or
   the escapes would dead-end at case 7 and install silently, which is the exact
   outcome they exist to prevent. The named shapes are the mirror-image pairs the
   sibling blocks warn about: a library that also ships a demo server; a
   frontend/SPA package that also runs a long-lived listener; a contract consumer
   that also serves an API; a package that is a service *and* ships an
   edge handler; a CLI that also starts a server; and a **user-override**
   `interfaces` that CONTRADICTS the evidence, in either direction. A
   user-override `interfaces` that AGREES is confirmation and does not reach here
   — it is a **set**, so `["rest", "library"]` is a service that also publishes a
   library and does **not** skip. A detector-populated `interfaces` is neither
   confirmation nor contradiction: judge from the runnable-service evidence alone.
7. **Otherwise (a runnable Node service)** → **install** per the render command
   below.

**The monorepo question — which package gets the payload.** Answer this FIRST in
a workspace repo: it names the package the gate above then judges. A workspace
repo has several `package.json`s, and only the one producing the **runnable
service** should receive the ops surface. Target the package that starts a
long-lived listener (the one the image's `CMD` runs, or that owns
`src/server.ts`). An SPA package sitting beside it is simply not the candidate —
that is an ordinary case 7 install into the service, not a case-6 ambiguity.

- **Several qualify** → **surface the choice in the Step-2 plan rather than
  guessing.**
- **Zero qualify** → **do not ask.** A workspace of an SPA package and a shared
  library has no candidate by construction, and it is a repo cases 1 and 2 mean
  to *skip*: asking which package should receive the ops surface invites an
  answer that installs a management port into one of them. Judge each package
  against cases 1-5 instead, and when every package skips, skip the block with
  the Step-5 checklist line the skip case owes. Ask only when no package starts a
  listener **and** at least one is a shape cases 1-5 do not cover — and then ask
  **the case-6 install-or-skip question for that package**, never "which package
  should receive the surface", which presumes an installation nothing here
  established.

Installing into the wrong workspace package puts the surface in a
process nothing deploys, and the `ops-conformance` job then reports a *missing*
surface on a repo that has one.

Like the Python, Java and Go payloads these need an explicit destination:

- **Precondition — the target package must be able to compile TypeScript.** The
  payload is a `.ts` module the service imports as compiled output
  (`./ops/opsApi.js`), and the shipped fragment carries **no compiler**: it
  declares only what the service needs at *runtime* plus `@types/node`. A repo
  `detect-stack.sh` classified `javascript` may well be plain JS (it classifies on
  `package.json` alone), and none of the five skips excludes one. So before
  placing anything, confirm `typescript` is **resolvable for** that package —
  its own `devDependencies`, **or the workspace root's** in a workspaces repo,
  where hoisting it to the root is the convention — **and** that the package has
  a build step that emits the tree the entrypoint imports. **If EITHER is
  missing**, treat it exactly like the `"type": "module"` case below: **surface it
  as its own line in the Step-2 plan**, naming the half that is absent — a package
  that type-checks in CI but has no `build` script is the common shape, and it
  fails this precondition just as squarely as one with no compiler at all. **On
  approval, add what was missing**: `typescript` to that package's
  `devDependencies`, and/or a `build` script running `tsc` — and if the build
  emits from the shipped `tsconfig.json`, add `"rootDir": "src"` to it, since that
  config is written for `--noEmit` and TypeScript 7 refuses to emit without one
  (TS5011). If the user declines, **defer the ENTIRE payload** behind a Step-5
  TODO. Placing a `.ts` file nothing compiles ships a surface that can never run.
- **Record — do not perform — the startup wiring.** Placing the module does not
  expose the surface: nothing imports it until the service's entrypoint calls
  `await serve(config)` (or mounts `createOpsHandler` with `installMetrics`'
  handler) and routes SIGTERM to the returned `close()`. Bootstrap does not edit
  entrypoints — the same rule the Go and Python resilience blocks state — so
  **carry it as a Step-5 checklist item**. Without it the adopter has a placed
  file and no ops surface, while every other artifact this run installs says they
  have one, and the `ops-conformance` job reports a *missing* surface rather than
  a broken one. **On a repo with a Dockerfile** that job is red on the bootstrap
  PR itself until this wiring and `$GIT_SHA` (below) both land — say so in the
  same checklist item, and see Step 4f, which treats that red as expected.
  **Without one** no `ops-conformance` job is installed at all, so say nothing
  about it: the item names only the wiring.
- **Placement** — `opsApi.ts` → `<target package>/src/ops/opsApi.ts`
  (`src/ops/opsApi.ts` in a single-package repo — the path is relative to the
  package root the monorepo question identified, not the repo root). **`src/` is
  the convention, not the rule: place it under the package's actual compiled
  source root** — whatever its `tsconfig.json`'s `include`/`rootDir` covers — as
  `<source root>/ops/opsApi.ts`. A package building from `lib/` or `app/` would
  otherwise never compile the placed file, so no `dist/ops/opsApi.js` is emitted
  and the wiring item points at an import that cannot resolve. When that root is
  not `src/`, say so in the Step-5 wiring item so the entrypoint's import path
  matches. Put
  the shipped `README.md` **and `package.json.deps`** beside it; the README is
  the reference for the seam #1145 implements, the `servedMajors` warning and the
  `$GIT_SHA` build plumbing, and it points at `package.json.deps` "beside this
  file", so discarding the fragment after folding leaves that reference dangling.
- **Deps** — merge `package.json.deps`' `dependencies` and `devDependencies`
  blocks into that package's own `package.json`, then run `npm install` — **from
  the workspace ROOT in a workspaces repo, and from the package's own directory
  otherwise**. npm resolves and locks workspace packages at the root, so a nested
  install writes a second `package-lock.json` and a second `node_modules` beside
  the hoisted tree, diverging from what CI installs while appearing to work
  locally. The shipped file is a fragment, not a package file;
  its prose rides in a `//` key, npm's own convention, so it stays valid JSON.
  **Never place `opsApi.ts` without its dependencies** — its `@opentelemetry/*`
  imports won't resolve and the build stops. **If `npm install` fails** (no
  registry access in a sandboxed run, a lockfile conflict, a private-registry
  `.npmrc`), keep the merged `dependencies`/`devDependencies` and record a Step-5
  checklist line naming the command to re-run and the directory to run it from.
  Never remove entries to make the command succeed, and never leave `opsApi.ts`
  placed without them. **Two entries are not a verbatim merge.**

  **`@opentelemetry/*` the package already declares — but only when its range
  admits NO version at or above the fragment's floor.** (Stated that way round,
  not as "does not admit the floor": a range *above* the floor, `sdk-metrics:
  "^2.11.0"` or the exporters coherently at `^0.230.0`, does not contain the floor
  version and yet satisfies the payload at every version it admits. Treating that
  as a conflict raises a plan line whose "raise them" is incoherent — the required
  range is *lower* — and whose decline defers a payload that would have built.) A
  service that is already instrumented is
  the likely adopter, and it may pin `@opentelemetry/sdk-metrics` on the 1.x line
  or the exporters on an older 0.x. That conflict must not be resolved silently in
  either direction: raising it moves the adopter's existing instrumentation across
  the SDK 2.x boundary, and keeping their 1.x floor leaves `opsApi.ts`'s
  `new MeterProvider({ readers })` — a 2.x constructor — unable to compile.
  Surface it as its own Step-2 plan line naming the declared and required ranges;
  on approval raise them, and if the user declines, **defer the ENTIRE payload**
  behind a Step-5 TODO rather than placing a module the package's own OTel major
  cannot build. **A range that admits versions on BOTH sides of the floor** —
  `">=1.0.0"`, `"1.x || 2.x"`, `"*"` — is settled by the version actually
  RESOLVED (the lockfile entry, or what is installed), not by the range: a
  `>=1.0.0` locked at 1.8.x satisfies the range test above while leaving the
  package on the 1.x line the payload cannot compile against, so a range-only
  reading would let exactly this conflict through unflagged. Resolved below the
  floor is the conflict case; resolved at or above it is the compatible one.
  **A declared range whose every admitted version is at or above the
  fragment's floor is not
  a conflict**: leave the adopter's range exactly as it is, merge nothing for that
  entry, and raise no plan line — asking about a compatible pin only invites a
  "no" that would defer a payload which would have built cleanly.

  **`@types/node`.** Its MAJOR types the Node release you RUN. Read the repo's
  **pre-existing** runtime pin — never the `.nvmrc` this run may have just staged,
  which would make the check circular and always read 26 — in this order:
  `engines.node`, an existing `.nvmrc`, the Dockerfile's `FROM node:<major>`, the
  CI `setup-node` version. For a containerized service the base image wins a
  disagreement. **Only an EXACT major counts as a pin.** A range —
  `engines.node: ">=20"`, `"^22 || ^24"` — is a *floor*, not the runtime, so fall
  through to the next source; taking its lower bound as the runtime is how a repo
  that actually runs 24 ends up typed against 20. **When none of the four yields
  an exact major** — every one is a range, or there is no source at all — fall
  back in this order, and say which rule you used in the Step-5 line: the shipped
  `.nvmrc` (26) if the ranges admit it; failing that, the highest major they
  admit; and with no source at all, the shipped 26. Then match the types to that
  runtime, in whichever direction it differs:
  - **Target major LOWER than the fragment's** (e.g. Node 22): **lower
    `@types/node` to the target's major.** That is the default because it is
    local and reversible, and for any target **inside the payloads' joint floor**
    (below) it is the whole answer: no Node-pin raise is offered, so there is no
    decline to handle, and this is never a reason to defer the payload. **Outside
    the floor is a different question** — there the raise is not a preference but
    the payload's precondition, so the floor rule below governs it, decline arm
    included. Either way, never merge a `@types/node` major above the runtime.
  - **Target major HIGHER** (e.g. a Node major newer than the shipped 26): **raise `@types/node` to match it**,
    so `tsc` does not reject APIs the service legitimately uses.

  Types ahead of the runtime is the silent direction — `tsc` accepts APIs that
  are absent at run time, so the failure lands in production rather than in the
  build.

  **The payloads' joint Node floor is `^22 || ^24 || ^26`** — not a house rule
  but the `engines.node` of `opossum` `^10.0.0`, which the **Node resilience
  payload** below (#1145) pins. This block's own OpenTelemetry packages declare a
  looser `^18.19.0 || >=20.6.0`, but the two payloads are placed together or not
  at all, so the stricter one governs both. Check the target's runtime against it
  **before placing anything**.

  **The floor is major-granular, and it is not a range.** Majors **22, 24 and 26**
  are inside it. Everything else is outside — **21 and below**, and the odd majors
  **23 and 25** between the listed ones, which is the easy one to miss if you read
  the floor as "22 and up". Under npm's default `engine-strict=false` an engines
  mismatch only **warns**, so a runtime outside the floor still installs: the
  payloads are *unsupported* there, not uninstallable — and that is exactly why
  the check is made here rather than left to `npm install`, which would not stop.

  Outside the floor, surface **one** Node-pin raise as its own Step-2 plan line —
  it covers both payloads, targets the shipped 26, and on approval moves
  every runtime source the repo has among the four above, the base image
  included — and if the user declines, **defer the ENTIRE ops-api
  payload** behind a Step-5 TODO, which defers the resilience payload with it
  (its gate is this block's outcome). Inside it, there is nothing to do.
- **`"type": "module"` is required, and it is the easily-missed one.** The payload
  is NodeNext ESM and reads `import.meta.url` to find the service's `package.json`
  for the `/info` version fallback; under CommonJS that is a compile error. The
  fragment declares `"type": "module"` for exactly this reason — but the merge
  above folds only the two dependency blocks, so it does **not** carry that key
  across. If the target `package.json` does not already declare
  `"type": "module"` — **an absent `type` key is CommonJS and counts** — **surface
  the switch as its own line in the Step-2 plan**: it is not inert (it changes how
  every existing `require` in the package resolves), and it is the only place the
  user can say no. **On approval, set `"type": "module"` in that package's
  `package.json` as part of the merge.** If they decline, **defer the ENTIRE
  payload** behind a Step-5 TODO rather than placing a module that cannot compile.
- **`$GIT_SHA` is build plumbing the adopter owes.** `/info`'s `build.git_sha`
  has **no fallback** in Node — an unset `$GIT_SHA` fails the service at startup
  rather than serving a placeholder. Node and Swift are the payloads that fail
  closed here (the Python, Java and Go ones fall back to `"unknown"`) — Node on
  `$GIT_SHA` alone, Swift on both build variables (#937), so
  record a Step-5 checklist line naming the variable. **Where the refusal lands
  first depends on whether the repo has a Dockerfile**, and so does the fix:
  - **With one** → the `ops-conformance` job this skill installs builds and runs
    the container **without** passing `GIT_SHA`, so *that job*, not the first
    deploy, is where the service refuses to start. Its headline failure is
    "service did not become ready"; the variable is named further down, in the
    `docker logs` dump the same step emits. Record the line as: wire an
    `ARG GIT_SHA` / `ENV GIT_SHA` pair into the Dockerfile with a CI-supplied
    value. Teaching the shared workflow template to pass it is **#1281** — one
    job for every language, and this block does not own it.
  - **Without one** → no `ops-conformance` job is installed at all, so the first
    *deploy* is where it lands. Record the line as: `GIT_SHA` must be supplied by
    whatever runs the service — the deployment environment, the process manager,
    or the image build once a Dockerfile exists. Do **not** write a checklist
    line pointing at a Dockerfile the repo does not have.

  (`build.version` does have a truthful fallback: `$BUILD_VERSION`, then the
  service's own `package.json` version.)

```bash
"<skill-base-dir>/scripts/render.zsh" \
  --templates "<skill-base-dir>/templates" --out "<staging-dir>" \
  languages/javascript/ops-api/opsApi.ts \
  languages/javascript/ops-api/package.json.deps \
  languages/javascript/ops-api/README.md
```

Whenever this block installs, the **Node resilience payload below** (#1145)
installs with it — it supplies the ops-api v1.1 `components` map and the
hard/soft readiness hinge that `opsApi.ts` reports.

**Node resilience + dependency health (#1145).** Whenever the Node ops-api block
above **installed**, also install the blessed resilience payload — `opossum` wired
around dependency clients per the six-mandate policy, plus the `components` map
and the hard/soft readiness hinge, both read passively from breaker state. It
**extends** the ops-api payload rather than standing alone: `dependencyHealth.ts`
implements that payload's `DependencyHealthSource` and returns its `Dependency`
values, so the two are placed together or not at all.

*Applicability — gate before you install.* The gate is **the Node ops-api block's
own outcome and nothing else**, which is what makes "placed together or not at
all" true rather than aspirational — every condition that could skip this payload
is tested *there* (its five skip cases, its ambiguous-so-ask case, and its
TypeScript, `"type": "module"`, OpenTelemetry-range and Node-floor deferrals —
the floor there is already this payload's). Two exhaustive cases:

1. **The Node ops-api block skipped or deferred** → **skip this too**, for the
   same reason it skipped. A package with no ops surface has nothing to report
   breaker state to. That judgement is made *there*, never re-tested here.
2. **The Node ops-api block installed** → **install** per the render command
   below.

If you ever need a condition that skips *this* payload but not the ops-api one,
add it to the ops-api gate instead — a fresh condition here would silently
re-introduce the split this gate exists to prevent (an `OpsConfig.dependencies`
wired to report `components` with no source to supply them).

Placement follows the ops-api block's rules, with these payload-specific ones:

- **Every file you place goes in ONE directory of their own, beside the ops
  directory** — `<source root>/resilience/`, i.e. `src/resilience/` next to
  `src/ops/` — `dependencyCatalog.ts`, `dependencyHealth.ts`,
  `resilience-dependencies.properties`, the shipped `README.md` and
  `package.json.deps`, plus
  `pricingApiClient.ts` **only on the adapt path** (see the adapt-or-omit bullet
  below). Beside, not inside, the ops directory: the import direction is one-way
  and load-bearing (`resilience` imports `ops`, never the reverse), which is what
  keeps the ops module free of any breaker library exactly as its own doc comment
  promises.
- **This payload's `README.md` and `package.json.deps` do NOT take the ops-api
  block's "beside it" rule.** Both payloads ship files with those exact names;
  staged into `src/ops/` the second silently clobbers the first, destroying the
  ops-api payload's own adoption doc and its OpenTelemetry fragment. Place both
  in `src/resilience/` with its sources, never in `src/ops/`: the README refers
  to the fragment "beside" it, exactly as the ops-api pair does.
- **Re-point the ONE flagged import only if the ops payload moved.**
  `dependencyHealth.ts` imports `../ops/opsApi.js` under a `<-- CHANGE THIS
  IMPORT` marker — correct as shipped when the two directories are siblings. If
  the ops-api block placed `opsApi.ts` anywhere else, fix the relative path, and
  keep its **`.js` specifier** (NodeNext resolution requires it on a relative
  import, even though the source file is `.ts`).
- **`resilience-dependencies.properties` must reach the COMPILED output.** It is
  read at startup from beside the compiled `dependencyCatalog.js`, and `tsc`
  copies no non-TypeScript file. So **append a copy step to the package's `build`
  script** that copies it into the directory the compiled `dependencyCatalog.js`
  lands in — `<outDir>/resilience/` for a plain `tsc` build, beside the bundle for
  a bundling one (esbuild, tsup, rollup) — as part of this payload's merge.
  A build without it fails **startup** loudly, naming the path it looked
  for, never a silent default. `$OPS_DEPENDENCIES_FILE` still overrides it at
  runtime for a mounted ConfigMap.
- **Substitute the repo's real direct dependencies** for the two worked examples,
  **classifying each `hard` or `soft`** (both are asked in the Step-2 plan, one
  `<name>=hard|soft` line per dependency, its name pre-filled where the detected
  stack supplies one). **If the plan leaves them unanswered, leave the examples and
  carry an explicit Step-5 checklist item** naming this payload's
  symptom: `/health` reports two dependencies the service does not have as `up`,
  and startup fails on `requireAllDeclaredGuarded` once that call is wired. Never
  guess names or kinds, and never leave them verbatim and unrecorded.
- **Record — do not perform — the startup wiring.** Bootstrap does not edit the
  entrypoint, and at staging time no client is routed through the catalog, so
  calling the guard here would only guarantee a startup failure in the adopter's
  deployable. Carry Step-5 checklist items instead: (a) startup must call
  `catalog.requireAllDeclaredGuarded()` once every client is built, (b)
  `new DependencyHealth(catalog)` must be passed as `OpsConfig.dependencies`, (c)
  every outbound call must go through `catalog.call`, which no guard checks, and
  (d) **each dependency client's constructor must call
  `catalog.requireDeclared(<name>)`** — the only writer of the guarded set that
  (a) reads, so without it (a) refuses every declared dependency and the pod never
  boots. Without (b) `/health` stays a blind ops-api v1.0; without (a) a
  declared-but-unguarded dependency keeps a breaker that can never leave `closed`,
  so `/health` reports it `up` straight through an outage — as it does for a
  claimed client whose calls bypass (c). The placed `README.md` shows each wiring.
- **`pricingApiClient.ts` is a worked example, not service code.** **Decide
  adapt-or-omit in the Step-2 plan**, as its own line — the second render command
  below is keyed on that decision. On the **omit** path — the default, taken
  unless the plan answers *adapt* naming a real dependency — do not run it, and
  point a Step-5 checklist item at the placed `README.md` for the reference shape. On the
  **adapt** path rename it to the real dependency and keep its `DEPENDENCY_NAME`
  in lockstep with the declaration file, or its `requireDeclared` claim fails at
  startup. As shipped it requires `PRICING_API_BASE_URL` and refuses to construct
  without it.
- **Deps — the ops-api block's install and failure rules.** Merge `package.json.deps`'
  `dependencies` (`opossum`) and `devDependencies` (`@types/opossum`) into the
  **same** `package.json` the ops-api fragment went into, then run `npm install`
  from the same directory that block used (the workspace root in a workspaces
  repo). **If `npm install` fails**, keep the merged entries and record a Step-5
  line naming the command and the directory, exactly as that block does. Never
  remove entries to make the command succeed, and **never place these `.ts` files
  without them** — the `opossum` import won't resolve, and without its types the
  strict config rejects it.

```bash
"<skill-base-dir>/scripts/render.zsh" \
  --templates "<skill-base-dir>/templates" --out "<staging-dir>" \
  languages/javascript/resilience/dependencyCatalog.ts \
  languages/javascript/resilience/dependencyHealth.ts \
  languages/javascript/resilience/package.json.deps \
  languages/javascript/resilience/resilience-dependencies.properties \
  languages/javascript/resilience/README.md
```

Then the worked example, only when the Step-2 plan answered *adapt*:

```bash
"<skill-base-dir>/scripts/render.zsh" \
  --templates "<skill-base-dir>/templates" --out "<staging-dir>" \
  languages/javascript/resilience/pricingApiClient.ts
```

**Both payloads ship a `package.json.deps`, and they are different files** — the
ops-api one brings the OpenTelemetry packages, this one `opossum` and its types.
Merge **both** into the package's `package.json`; taking only the second leaves
the ops surface without its exporters, and only the first leaves the catalog
without its breaker.

**Swift canonical implementation (#937).** For a Swift **service** repo, also install
the blessed Swift realization — a self-contained swift-nio listener serving all five
endpoints on the management port from ONE bound socket, with swift-prometheus and
swift-otel multiplexed behind the single `MetricsSystem.bootstrap` a process is
allowed (it passes `check-ops-conformance.zsh` unchanged). Copied verbatim (no
placeholders). It imports **no web framework**, so it drops into a Vapor service, a
Hummingbird service and a service with no framework alike.

*Applicability — CLASSIFY the repo, then act.* Swift applications in this org come in
two first-class shapes, and this gate's job is to say which one it found. Evaluate in
order, first match wins. **Neither outcome is ever a bare skip**: a `client`
classification is an answer, and it gets a Step-5 checklist line naming the
classification, the evidence that decided it, and where the client's own machinery
lives — because "no ops surface" read as an omission is exactly the confusion this
block exists to prevent.

**Platform connectivity is NEVER a gate input.** A standalone Swift app and one that
talks to our platform are the *same* shape, differing only in whether a connection is
configured. No case below branches on it, and a repo must never be reclassified
because it does or does not reach our services.

**Two escapes apply to the client cases below, and they are load-bearing** — they are
stated *before* the cases because the cases are pure evidence tests evaluated
first-match-wins, so without them every ambiguous shape case 5 names would be consumed
by an earlier case and case 5 would be unreachable prose:

- **A long-lived listener beats a client classification.** Cases 1-3 each presume the
  package starts nothing; a package that *also* starts a server is **case 5, not a
  client** — do not classify there, fall through. The evidence is what the package
  **starts**, never a filename.
- **A user-override `interfaces` that CONTRADICTS the evidence is case 5**, in either
  direction (user says `rest`, evidence says library; user says `library`, evidence
  says service) — do not classify on the evidence alone, fall through. One that
  AGREES is confirmation and does not reach case 5; it is a **set**, so
  `["rest", "library"]` is a service that also publishes a library. A
  **detector**-populated `interfaces` is neither confirmation nor contradiction —
  judge from the runnable-service evidence alone. (`interfaces` detection is
  Python-owned, so on a Swift repo it is `[]` unless the user overrode it.)

1. **An Xcode-backed app target** (an `.xcodeproj`/`.xcworkspace` producing an
   iOS/macOS application) → **client**. There is no long-lived listener to bind a
   management port to, and no orchestrator probing it. *Both escapes apply.*
2. **A library-only SwiftPM package** → **client**. The evidence is a `Package.swift`
   whose products are all `.library` and no executable target with a `@main`
   entrypoint that starts a listener. *Both escapes apply — a library that also ships
   a demo server is case 5.*
3. **A CLI tool** → **client**. An executable that runs and exits has nothing for a
   probe to reach between invocations. The evidence is an `.executable` product whose
   `@main` completes rather than serving. *Both escapes apply — a CLI that also
   starts a server is case 5.*
4. **A runnable Swift server, and exactly one candidate target** → **service** →
   **install** per the render command below. The evidence is an `.executable` product
   whose `@main` starts a long-lived listener (a Vapor/Hummingbird `app.run()`, a bare
   NIO `ServerBootstrap.bind`), or an image `CMD` that runs one. **If more than one
   target could be the service, that is case 5** — never silently pick the first.
5. **Genuinely ambiguous** → **surface the install-or-skip choice in the Step-2 plan**
   rather than defaulting either way. **Any shape an escape above routed here
   qualifies** — that list is open, not closed, or the escapes would dead-end at a
   client classification and skip silently. The named shapes: a package that is
   **both** shapes at once (a library that also ships a demo server, a CLI that also
   serves); a **user-override `interfaces`** that CONTRADICTS the evidence in either
   direction; and a **multi-target `Package.swift`** where more than one executable
   could be the service — there, ask which target hosts the surface, never assume the
   first.

   **Close case 5 on BOTH answers, and split the skip arm by WHY case 5 was
   reached** — the sub-cases are not the same repo. On **install** → treat it as
   case 4. On **skip**:

   - **Both-shapes-at-once, or a contradicting user override** → that IS a client
     classification: record the CLIENT arm's Step-5 line below (classification, the
     evidence, that the *user* resolved the ambiguity this way, the #1259 route and
     the settled non-offer of client telemetry).
   - **A multi-target server whose hosting target the user did not name** → this is
     **not** a client. The evidence says runnable service; the only open question was
     *which* target. Record "classification: **service**, install deferred — the user
     did not name the hosting target", with the evidence and a Step-5 TODO to install
     once a target is chosen. Do **not** emit the #1259 route or the client-telemetry
     non-offer here: both are about clients, and this repo is not one.

   Never write a bare "user declined; skipped" in either arm — a user-chosen skip is
   the one outcome most worth recording, and it is still not an omission.

**The CLIENT arm — what to record, and what NOT to promise.** A client repo gets no
ops payload, and its Step-5 line says so positively rather than as an absence. Two
facts belong in it, and they are different facts:

- **contract-consumer machinery for clients is tracked in #1259** — the Swift analogue
  of the JavaScript consumer work, and the one OPEN sibling a client repo should be
  routed to. This is where a Swift client's real machinery is coming from.
- **client-side telemetry is deliberately not offered by the family** — a settled
  decision, not a gap awaiting a payload. The family ships no client-side
  telemetry payload at all; #1245 was closed as descoped (2026-08-11) and is cited
  only as that decision record. Never present it as a pending destination, and never
  route a repo to it.

Keep those two separate. Pairing them as two live siblings tells a client-repo author
to wait for something that is never coming; naming the descoped decision as the route
sends them to a closed issue.

Like the Python, Java, Go and Node payloads these need an explicit destination:

- **Precondition — the repo must have a `Package.swift`.** Case 4 admits a service
  classified from an image `CMD` alone, and this skill elsewhere supports
  Xcode-built Swift repos (`language_meta.swift.build_system == "xcode"`), so the
  install arm is reachable with no SwiftPM manifest at all. **Without one, place
  nothing**: the deps fragment and the `.swiftLanguageMode(.v6)` bar are SwiftPM-only.
  Surface it in the Step-2 plan and record a Step-5 TODO. Never invent a
  `Package.swift`, and never drop the payload into a `Sources/` tree nothing compiles.
- **Precondition — the process must not already bootstrap a metrics system.**
  `OpsMetrics.bootstrap()` calls `MetricsSystem.bootstrap`, and swift-metrics permits
  exactly **one** per process — a second is a fatal error at startup, not a warning.
  So the "drops into a Vapor or Hummingbird service alike" claim above is about
  *imports*, not about an already-instrumented process. Before placing anything, search
  for an existing `MetricsSystem.bootstrap(` or `OTel.bootstrap()` call **across every
  module linked into the service executable** — the whole `Sources/` tree plus any
  local `.package(path:)` dependencies, **not** just the target that will hold the
  payload. The rule is per *process*, so a call in a sibling module trips it just the
  same, and a target-scoped grep is exactly how that gets missed.

  If one exists, **surface it as its own Step-2 plan line**: the supported resolution
  is to **replace** that call with `OpsMetrics.bootstrap()`. (Keeping a third backend
  alongside is *not* a bootstrap action — `OpsMetrics.bootstrap()` takes no factory
  argument, so folding one in means an adopter-owned edit to the payload's
  `MultiplexMetricsHandler(factories:)` list; the README's *single-bootstrap rule*
  section explains why exactly one call is allowed, not how to merge yours.) Record the
  resolution in the Step-5 wiring item. **If the user declines, defer the ENTIRE
  payload** behind a Step-5 TODO naming the existing bootstrap call: on *that* arm the
  payload would be placed into a process whose second bootstrap traps the moment the
  wiring lands. **On the approval arm, placing is correct** even though the existing
  call is still in the tree — the payload is inert until wired, and the same Step-5
  item carries the replacement, so a second bootstrap never exists at runtime. (Read
  the headline as the state the *wired* process must satisfy, not as a bar on placing
  a file.)
- **Placement.** `Sources/<ServiceTarget>/Ops/OpsApi.swift`, with the payload's
  `README.md` **and** `Package.swift.deps` beside it at `Sources/<ServiceTarget>/Ops/`
  — the same rule the Go and Node blocks use, and the README refers to the fragment as
  sitting beside it, so discarding it after pasting leaves that reference dangling.
  The file must land under the target's actual declared `path:` when it has one;
  `Sources/<ServiceTarget>/` is the convention, not a guarantee. When the path is
  occupied, ask in the Step-2 plan rather than overwriting.
- **Dependencies only — never a `targets:` edit.** Paste `Package.swift.deps`' two
  blocks into the manifest: the `.package(url:)` lines into the top-level
  `dependencies:`, the `.product(name:)` lines into the target that now holds the
  payload. **Do not restructure `targets:`** — whether the payload gets a dedicated
  target is a structural decision about the adopter's package, and a bootstrap that
  splits targets silently changes what every other target can import.
- **Precondition — the manifest's tools version must be `6.1` or newer.** The payload
  is verified under the Swift 6 language mode, and below tools-version 6.1 the
  per-target `.swiftLanguageMode(.v6)` setting cannot be expressed, so the strict
  concurrency checking it is written against silently does not happen. When the first
  line of `Package.swift` declares less, **surface the raise as its own Step-2 plan
  line** — it is not inert, since the language mode applies to the target's existing
  code too. **On approval, perform the raise as part of the deps paste**: the first
  line of `Package.swift` is a manifest edit, not a `targets:` edit, so it is
  bootstrap's to make. Recording it as a Step-5 TODO *instead* would place a payload
  that compiles outside the language mode it is verified under — the silent outcome
  this precondition exists to prevent. If the user declines, **defer the ENTIRE
  payload** behind a Step-5 TODO.
- **Precondition — the manifest's Apple platform floor must be at least
  `.macOS(.v13)` / `.iOS(.v16)`.** SwiftPM's `platforms:` covers Apple platforms only
  (Linux, the deployment target, has no floor to declare), so this looks irrelevant to
  a Linux service — but the Swift CI lane this skill installs runs on **macOS**, so a
  lower or absent floor fails dependency resolution *there*, reddening the bootstrap
  PR on a check Step 4f does not excuse. `platforms:` is a manifest edit, not a
  `targets:` edit: **surface the raise as its own Step-2 plan line** and, on approval,
  perform it with the deps paste. If the user declines, **defer the ENTIRE payload**
  behind a Step-5 TODO. The fragment deliberately has no paste site for it, so nothing
  else in the adoption path will catch this.
- **Precondition — the resilience payload below must be placeable too.** It lands in
  the same target at `Sources/<ServiceTarget>/Resilience/`, and its `public` types
  share that target's one module namespace — a directory isolates no names in Swift.
  So before placing anything, check that `Resilience/` is free, and that the target's
  sources (under its declared `path:`) declare none of the payload's top-level names:
  `CircuitBreaker`, `DependencyCatalog`, `DependencyHealth`, `BreakerConfiguration`,
  `BreakerSnapshot`, `CallOutcome`, `CallNotPermitted`, `DependencyTimeout`,
  `NotADependencyFailure`, `DependencyDeclarationError`, `ClaimRegistry`,
  `parseDependencyDeclaration` and `bundledDependencyDeclaration` — plus, on the
  worked example's adapt path, `PricingAPIClient`, `Price`, `PriceUnavailable`,
  `ConfigurationError` and `DependencyProtocolError`. A clash is an invalid-redeclaration
  compile error on the bootstrap PR. **Surface either as its own Step-2 plan line.**
  Bootstrap never renames the payload's own types and never edits the adopter's sources:
  a clash on one of the example's names is resolved by renaming the example on the adapt
  path, a clash on any other name only by the adopter renaming their own type, and an
  occupied `Resilience/` only by the adopter freeing it. **A promise to rename or free is
  not a resolution: re-run this check at placement time** against the names the pair will
  actually declare — on the adapt path, the example's *renamed* types, not the shipped
  ones — and place the pair only if none of them is in the tree by then. A clash confined
  to the example's *renamed* type never costs the pair: give the example a type name that
  is free (only its `dependencyName` must match the declaration) or take the omit path,
  and say which in the placement report. If a clash on any other name is still there, or
  the user declines, **defer the ENTIRE pair** behind a Step-5 TODO naming what blocked
  it — never place the ops half alone. Unlike the metrics-bootstrap arm above, a redeclaration does not sit inert until
  it is wired: it breaks the build the moment it is placed.
- **Bootstrap does NOT add `swiftSettings:` — that is a `targets:` edit**, which the
  rule above forbids. The tools-version raise is what makes the setting *expressible*;
  adding it is the adopter's. Record `swiftSettings: [.swiftLanguageMode(.v6)]` on the
  payload's target as a Step-5 checklist line beside the startup wiring, so the raise
  is not applied while the bar it was justified by never arrives.
- **Record — do not perform — the startup wiring.** Placing `OpsApi.swift` exposes
  nothing on its own: until the entrypoint calls `OpsMetrics.bootstrap()` **once** and
  then `await OpsApi.serve(config:metrics:)`, no port is bound and no endpoint answers.
  The config also needs a real `servedMajors` table — it has **no default** and refuses
  startup when empty. Record all three as a Step-5 checklist item; **with** a
  Dockerfile the `ops-conformance` job is red on the bootstrap PR until **both** that
  wiring and the `$BUILD_VERSION`/`$GIT_SHA` plumbing (next bullet) land — say so in
  the same checklist item, because the job builds and runs the container *without*
  passing either variable, so the wiring alone does not clear it (Step 4f covers
  reporting that expected-red). **Without** a Dockerfile no such job is installed, so
  the item names only the wiring. Reporting "ops surface installed" with no wiring
  item is a success a no-op satisfies.
- **`$BUILD_VERSION` and `$GIT_SHA` are build plumbing the adopter owes.** `/info` has
  **no fallback** for either — an unset one refuses startup by name rather than serving
  a placeholder. Swift fails closed on **both**, where Node fails closed on `$GIT_SHA`
  alone and the Python, Java and Go payloads fall back to `"unknown"`. Record a Step-5
  checklist line naming both variables, and follow the Node block's split: **with** a
  Dockerfile the `ops-conformance` job is where the refusal lands (wire an `ARG`/`ENV`
  pair with a CI-supplied value — teaching the shared workflow template to pass one is
  **#1281**, one job for every language, and not this block's to fix, so do not present
  the `ARG`/`ENV` line as a same-PR green); **without** one, the first deploy is, and
  whatever runs the service owes them. Do not write a checklist line pointing at a
  Dockerfile the repo does not have.

```bash
"<skill-base-dir>/scripts/render.zsh" \
  --templates "<skill-base-dir>/templates" --out "<staging-dir>" \
  languages/swift/ops-api/OpsApi.swift \
  languages/swift/ops-api/Package.swift.deps \
  languages/swift/ops-api/README.md
```

Whenever this block installs, the **Swift resilience payload below** (#1146) installs
with it — it supplies the ops-api v1.1 `components` map and the hard/soft readiness
hinge that `OpsApi.swift` reports.

With Swift landed, every language the family scaffolds a service in now has a
canonical ops-api implementation.

**Swift resilience + dependency health (#1146).** Whenever the Swift ops-api block
above **installed**, also install the blessed resilience payload — a payload-owned
`CircuitBreaker` **actor** (no third-party dependency; its `README.md` records the
fit-check every Swift breaker library failed) wired around dependency clients per the
six-mandate policy, plus the `components` map and the hard/soft readiness hinge, both
read passively from breaker state. It **extends** the ops-api payload rather than
standing alone: `DependencyHealth.swift` conforms to that payload's
`DependencyHealthSource` and returns its `Dependency` values, so the two are placed
together or not at all.

*Applicability — gate before you install.* The gate is **the Swift ops-api block's own
outcome and nothing else**, which is what makes "placed together or not at all" true
rather than aspirational — every condition that could skip this payload is tested
*there* (its client classification, its ambiguous-so-ask case, and its deferral
preconditions: no `Package.swift`, an existing metrics bootstrap, the tools-version, the
platform floor, and this payload's own placeability). Two exhaustive cases:

1. **The Swift ops-api block skipped, classified the repo a client, or deferred** →
   **skip this too**, for the same reason. A client has nothing to circuit-break on a
   server's behalf, and a payload with no ops surface has nothing to report to. That
   judgement is made *there*, never re-tested here. **A deferral there defers the pair:**
   whichever precondition deferred the ops block, its Step-5 TODO names this payload
   too, so resolving it later places both halves — never the ops half alone.
2. **The Swift ops-api block installed** → **install** per the render command below.

If you ever need a condition that skips *this* payload but not the ops-api one, add it
to the ops-api gate instead — a fresh condition here would silently re-introduce the
split this gate exists to prevent (an `OpsConfig.dependencies` wired to report
`components` with no source to supply them).

Placement follows the ops-api block's rules, with these payload-specific ones:

- **`Sources/<ServiceTarget>/Resilience/`, in the SAME target as `Ops/OpsApi.swift`** —
  `DependencyCatalog.swift`, `DependencyHealth.swift`,
  `resilience-dependencies.properties` and the shipped `README.md`, plus
  `PricingAPIClient.swift` **only on the adapt path** (see below). Beside, not inside,
  `Ops/`: the dependency direction is one-way and load-bearing (resilience depends on
  ops, never the reverse), which keeps `OpsApi.swift` free of any breaker exactly as its
  own header promises. Within one module imports cannot express that direction, so
  `DependencyCatalog.swift` and `DependencyHealth.swift` carry
  `#if canImport(Ops) import Ops #endif` and compile unchanged if the adopter
  later splits `Ops` and `Resilience` into two targets. Land under the target's declared
  `path:` when it has one, as the ops block does.
- **Still no `targets:` edit, and nothing to paste.** This payload has no third-party
  dependency, so its `Package.swift.deps` is a record of *why*, with no paste site — the
  ops-api block's own fragment is the one with packages in it. It shares that block's
  **tools-version 6.1 floor** and its `swiftSettings: [.swiftLanguageMode(.v6)]`
  Step-5 item, which covers this payload too since it sits in the same target; do not
  add a second checklist line for it. Add ONE line beside it, though: SwiftPM warns
  that the non-source files both payloads place inside the target (each `README.md`
  and `Package.swift.deps`, and `resilience-dependencies.properties`) are unhandled,
  and silencing that takes an `exclude:` list on the target — a `targets:` edit, so
  the adopter's, never bootstrap's.
- **This payload's `README.md` and `Package.swift.deps` do NOT take the ops-api block's
  "beside it" rule.** Both payloads ship files with those exact names; staged into
  `Ops/` the second silently clobbers the first, destroying the ops-api payload's
  adoption doc and its dependency fragment. Place this payload's pair in `Resilience/`.
- **The declaration is compiled in, as Swift source.** `resilience-dependencies.properties`
  is carried verbatim by `DependencyCatalog.swift` as `bundledDependencyDeclaration`,
  because Swift has no `//go:embed` and the resource-bundle route needs a `resources:`
  line in `targets:` (forbidden here) plus a Dockerfile that copies the `.resources`
  bundle — a declaration read from the working directory simply does not exist in the
  container image. `$OPS_DEPENDENCIES_FILE` still overrides it at runtime for a mounted
  ConfigMap. **When you substitute the dependencies, edit BOTH copies identically.**
- **Substitute the repo's real direct dependencies** (the **names** may be derived from
  the detected stack — a database URL, a configured client) for the two worked examples,
  **classifying each `hard` or `soft` — the kind comes from the user, never from a stack
  heuristic**.
  **If the names, or the kind of any one of them, cannot be determined during the run,
  leave BOTH examples in place and carry an explicit Step-5 checklist item** naming this
  payload's symptom: `/health` reports two dependencies the service does not have as
  `up`, and startup fails on `requireAllDeclaredGuarded()` once that call is wired. A
  name without a user-confirmed kind is never written: the declaration has no
  kind-unknown value, and a provisional `soft` disarms the readiness hinge. Never guess
  names or kinds, and never leave them verbatim and unrecorded.
- **Record — do not perform — the startup wiring.** Bootstrap does not edit the
  entrypoint, and at staging time no client is routed through the catalog, so calling the
  guard here would only guarantee a startup failure. Carry Step-5 checklist items
  instead, beside the ops block's own wiring item: (a) startup must call
  `try await catalog.requireAllDeclaredGuarded()` once every client is built; (b)
  `DependencyHealth.seam(for: catalog)` — **not** the initializer, which would serve
  `"components":{}` for an empty declaration — must be passed to
  `OpsConfig.dependencies`; and (c) **each dependency client's initializer must call
  `try await catalog.requireDeclared(<name>)`**, the only writer of the guarded set (a)
  reads, so without it (a) refuses every declared dependency and the pod never boots.
  Without (b) `/health` stays a blind ops-api v1.0; without (a) a declared-but-unguarded
  dependency keeps a breaker that can never leave `closed`, so `/health` reports it `up`
  straight through an outage. The placed `README.md` shows the wiring.
- **`PricingAPIClient.swift` is a worked example, not service code.** **Decide
  adapt-or-omit in the Step-2 plan**, as its own line — the second render command below
  is keyed on that decision. On the **omit** path do not run it, and point a Step-5
  checklist item at the placed `README.md` for the reference shape. On the **adapt** path
  rename it to the real dependency and keep its `dependencyName` in lockstep with the
  declaration, or its `requireDeclared` claim fails at startup. When the substitution
  bullet above left the examples in place — names or a kind undetermined — there is
  nothing to adapt it to: take the omit path. As shipped it requires
  `PRICING_API_BASE_URL` and refuses to construct without it.

```bash
"<skill-base-dir>/scripts/render.zsh" \
  --templates "<skill-base-dir>/templates" --out "<staging-dir>" \
  languages/swift/resilience/DependencyCatalog.swift \
  languages/swift/resilience/DependencyHealth.swift \
  languages/swift/resilience/Package.swift.deps \
  languages/swift/resilience/resilience-dependencies.properties \
  languages/swift/resilience/README.md
```

Then the worked example, unless the Step-2 plan says to omit it:

```bash
"<skill-base-dir>/scripts/render.zsh" \
  --templates "<skill-base-dir>/templates" --out "<staging-dir>" \
  languages/swift/resilience/PricingAPIClient.swift
```

**Java (non-Spring) resilience + dependency health (#1142).** Whenever the Java
ops-api block above **installed** (its cases 4-fold-and-install and 5), also
install the blessed resilience payload — resilience4j wired around dependency
clients per the six-mandate policy, plus the ops-api v1.1 `components` map on
`/health` and the hard/soft readiness hinge, both read passively from breaker
state. It **extends** the ops-api payload rather than standing alone:
`DependencyHealth` implements `OpsApi.DependencyHealthSource`, so the two are
placed together or not at all.

*Applicability — gate before you install.* The gate is **the ops-api block's own
outcome and nothing else**, which is what makes "placed together or not at all"
true rather than aspirational — every condition that could skip this payload
(Spring, library, Maven, Groovy-defer) is tested *there*, so there is no second
gate to disagree with:

1. **The Java ops-api block skipped or deferred** (its cases 1 Spring, 2 library,
   3 Maven, 4-defer) → **skip this too**, for the same reason it skipped. A Spring
   repo is covered by the Spring payload below; a library has nothing to
   circuit-break; a Maven repo gets no Kotlin-DSL fragment; a deferred Groovy repo
   defers both halves behind the one checklist TODO.
2. **The Java ops-api block installed** → **install** per the render command below.

If you ever need a condition that skips *this* payload but not the ops-api one,
add it to the ops-api gate instead — a fresh condition here would silently
re-introduce the split this gate exists to prevent (an `OpsApi` wired to report
`components` with no `DependencyHealth` to supply them).

**Deps — `build.gradle.kts` is a FRAGMENT**, and a *second* one: fold its
dependencies block into the **same** module's build script you folded the ops-api
fragment into. Never create a `build.gradle.kts` beside an existing
`build.gradle`, and never leave `DependencyCatalog.java` in a source set whose
build lacks these dependencies — its `io.github.resilience4j.*` imports won't
resolve and the repo stops compiling.

Placement follows the ops-api block's rules, with these payload-specific ones:

- **`DependencyHealth.java` goes in the SAME package as `OpsApi.java`**
  (`<base>.ops`) — it implements `OpsApi.DependencyHealthSource` and returns
  `OpsApi.Dependency` records. `DependencyCatalog.java` normally sits there too.
  All three `.java` files ship the flagged placeholder `package com.example.ops;`
  and **each one's `package` line must be re-set to match the directory it lands
  in** — which is not the same package for all three if you place the client
  beside its domain code.
- **`resilience-dependencies.properties` goes to `src/main/resources/`** (the
  module's resource root), not beside the sources — `DependencyCatalog.load()`
  reads it off the classpath.
- **The shipped `README.md` must NOT take the ops-api block's README rule.** That
  rule ("alongside `OpsApi.java`") would put this payload's README at the exact
  path the ops-api payload's README already occupies, and whichever is staged
  second silently clobbers the other. Place this one beside it as
  **`RESILIENCE.md`** instead, and keep both.
- **Replace the two worked-example dependencies during placement.** `orders-db`
  and `pricing-api` are illustrations. Left verbatim they now **fail startup** on
  `requireAllDeclaredGuarded()` (below), because no client guards them — and if
  that call is skipped, `/health` instead reports two dependencies the service
  does not have as `up`: a conformant-shaped health surface that lies, which is
  the exact failure this payload exists to prevent. Substitute the
  service's real direct dependencies (ask, or derive them from the detected
  stack), classifying each `hard` or `soft`. If they genuinely cannot be
  determined during the run, carry an explicit Step-5 checklist item — and state
  THIS payload's symptom, not the Spring block's: startup will **fail** on
  `requireAllDeclaredGuarded()` until the placeholders are replaced with guarded
  real dependencies, and skipping that guard instead yields a `/health` that reports
  dependencies the service does not have. Never leave them verbatim and unrecorded.
- **Record — do not perform — the `requireAllDeclaredGuarded()` wiring.** Bootstrap
  does not edit the service entrypoint, and at staging time no dependency clients
  are routed through the catalog yet, so calling it here would only guarantee a
  startup failure in the adopter's deployable. Carry a Step-5 checklist item
  instead: startup must call `DependencyCatalog.requireAllDeclaredGuarded()` once
  the dependency clients are constructed (the placed `RESILIENCE.md` shows the
  four-line wiring). A declared dependency that no client guards keeps a breaker
  that can never leave `CLOSED`, so `/health` would swear it is `up` straight
  through an outage — the mirror of the undeclared-in-code case, and the reason
  the two guards are only useful as a pair.

**`PricingApiClient.java` is rendered by its own command** so the omit path can
drop it. Unlike its Spring counterpart it cannot break application startup
(nothing scans it, and it takes its base URL as a constructor argument), so
placing it unadapted leaves dead code rather than a red build — but it still names
a dependency the service does not have. **Adapt** it to the real dependency, or
**omit** it and point the Step-5 checklist at the placed `RESILIENCE.md` for the
reference shape.

```bash
"<skill-base-dir>/scripts/render.zsh" \
  --templates "<skill-base-dir>/templates" --out "<staging-dir>" \
  languages/java/resilience/build.gradle.kts \
  languages/java/resilience/resilience-dependencies.properties \
  languages/java/resilience/DependencyCatalog.java \
  languages/java/resilience/DependencyHealth.java \
  languages/java/resilience/README.md
```

```bash
# only on the ADAPT path -- see above
"<skill-base-dir>/scripts/render.zsh" \
  --templates "<skill-base-dir>/templates" --out "<staging-dir>" \
  languages/java/resilience/PricingApiClient.java
```

**Spring resilience + dependency health (#1141).** For a **Spring Boot** service
repo, install the blessed resilience payload — resilience4j wired around
dependency clients per the six-mandate policy, plus the ops-api v2 `/health`,
`/health/live` and `/health/ready` (#1330 problem-details probe 503s) served from
breaker state. This is the block
the Java one above skips Spring *for*: Actuator gives Spring `/info` and
`/metrics`, but its health JSON spells states `UP`/`DOWN` and nests custom fields
under `details`, so it cannot express the ops-api `components` shape — the payload
serves those three paths itself.

*Applicability — gate before you install.* Evaluate in order, first match wins:

1. **Not Spring → skip** (the Java block above covers non-Spring). *Spring* is the
   same test that block uses: the `org.springframework.boot` Gradle plugin is
   applied **or** an `org.springframework.boot` dependency appears in a build file.
2. **A Spring LIBRARY rather than a service → skip**, and say so in the Step-5
   checklist: a library has no ops surface and no dependency clients to
   circuit-break, so installing a management port and a health endpoint into one
   is noise at best. Judge it from **runnable-service evidence**, not from
   `interfaces`: interface detection is Python-only in v1, so on a Spring repo
   `interfaces` is `[]` unless the user overrode it, and a `["library"]` test
   would never fire. A **service** applies the `org.springframework.boot` Gradle
   plugin (or `application`), has a `@SpringBootApplication` main class, or is the
   artifact a Dockerfile entrypoint runs; a shared starter with Boot only on the
   *dependency* path and no runnable artifact is a library. When `interfaces`
   **is** populated (Python in the same repo, or an explicit `--interfaces`), treat
   it as confirmation — it is a **set**, so `["rest", "library"]` is a service that
   also publishes a library and does **not** skip. If the evidence is genuinely
   ambiguous, surface the install-or-skip choice in the Step-2 plan rather than
   defaulting either way.
3. **Maven repo → skip entirely** — as for the Java payload, the Step-3 Java gate
   already rejected Java-specific generation; an orphan Kotlin-DSL dependency
   fragment in a Maven repo is worse than nothing. Note the unimplemented ops
   health surface in the Step-5 checklist, so the gap is recorded rather than
   silent.
4. **Groovy-DSL Gradle (Kotlin conversion declined in Step 4c)** → either fold the
   dependencies into the existing `build.gradle` (Groovy syntax) **and** place the
   sources, or **defer the ENTIRE payload** behind a single Step-5 checklist TODO.
   Never place the `.java` files without their dependencies — the
   `io.github.resilience4j.*` imports won't resolve and the repo stops compiling.
5. **Kotlin-DSL Gradle, Spring service → install** per the render command below.

**The render commands below apply only to cases 4 (fold-and-install) and 5** — in
the skip/defer cases (1, 2, 3, and 4-defer) do **not** run them.

**Deps — `build.gradle.kts` is a FRAGMENT, never a build file.** Fold its
dependencies block into the target module's own `build.gradle.kts` (case 5) or the
existing Groovy `build.gradle` (case 4-fold-and-install). Dropping it in as a second
build script shadows or clobbers the module's real one, and never create a
`build.gradle.kts` beside an existing `build.gradle`.

Placement mirrors the Java payload's rules — target the module producing the
runnable service artifact, and derive the ops package from the service's base
package with `.ops` appended. All four `.java` files ship the flagged placeholder
`package com.example.ops;`, and **each file's `package` line must be re-set to
match the directory it actually lands in** — which is *not* the same package for
all four: the three ops files (`DependencyCatalog`, `DependencyHealth`,
`OpsHealthEndpoint`) go to `<base>.ops`, while `PricingApiClient`, if placed at
all, takes the domain package it sits beside (next rule). Three payload-specific
rules:

- **`PricingApiClient.java` is a worked EXAMPLE, not service code — adapt it
  BEFORE the Step-4d commit, or do not place it.** It is a `@Component` reading
  `@Value("${pricing-api.base-url}")`, so dropping it into a scanned source set
  unadapted breaks every `@SpringBootTest` context load on a property nothing
  defines — a red bot PR in Step 4e, with the "adapt or delete" note sitting in a
  Step-5 checklist the user only reads afterwards. So pick one, in the plan:
  **adapt** it (repackage/rename to the real dependency and define that
  dependency's `base-url` in the merged config, replacing the `pricing-api`
  entries below with it), or **omit** it entirely and point the Step-5 checklist
  at the shipped `README.md` for the reference shape, and drop it from the render
  command below. Never place it as-is.
- **Merge `application-resilience.yml` into the service's own `application.yml`**
  (the existing confirmed-edit model) rather than dropping a second config file.
  Two keys in it are load-bearing and must survive the merge intact:
  `management.endpoints.web.exposure.include` lists **`opshealth`** (the payload's
  Actuator endpoint) and **not** Actuator's own `health`, and
  `management.endpoints.web.path-mapping.opshealth: health` is what puts that
  endpoint at the contract's `/health` (with `/health/live` and `/health/ready` as
  its selector paths). Exposing Actuator's `health` alongside it maps two
  endpoints onto the same path; dropping the path-mapping leaves the surface at
  `/opshealth`, which the conformance checker does not fetch.
- **Replace the worked-example dependencies during that merge.** `orders-db` and
  `pricing-api` appear four times each (the `resilience.dependencies` declaration
  plus the circuitbreaker/retry/timelimiter instance blocks) and are illustrations,
  not the service's dependencies. Merged verbatim they *work* — the breakers exist,
  so the startup guard passes — and `/health` then reports two dependencies the
  service does not have as `up`: a conformant-shaped health surface that lies,
  which is the exact failure this payload exists to prevent. Substitute the
  service's real direct dependencies (ask, or derive them from the detected
  clients), keeping every declared name in lockstep with its instance keys and with
  its `kind:`. If they genuinely cannot be determined during the run, carry an
  explicit Step-5 checklist item saying `/health` reports placeholder dependencies
  until they are replaced.

```bash
"<skill-base-dir>/scripts/render.zsh" \
  --templates "<skill-base-dir>/templates" --out "<staging-dir>" \
  languages/spring/resilience/build.gradle.kts \
  languages/spring/resilience/application-resilience.yml \
  languages/spring/resilience/DependencyCatalog.java \
  languages/spring/resilience/DependencyHealth.java \
  languages/spring/resilience/OpsHealthEndpoint.java \
  languages/spring/resilience/README.md
```

Render `PricingApiClient.java` **only when the Step-2 plan chose to adapt it** (the
first rule above) — it is the one payload file that must not be staged on the omit
path, since placing it unadapted is what breaks the context load:

```bash
"<skill-base-dir>/scripts/render.zsh" \
  --templates "<skill-base-dir>/templates" --out "<staging-dir>" \
  languages/spring/resilience/PricingApiClient.java
```

Put the shipped `README.md` alongside the placed sources — it carries the
hard/soft declaration model, the two silent-failure wiring rules (`fallbackMethod`
on `@Retry`, `CallNotPermittedException` in the retry's `ignore-exceptions`), and
why the health surface is an Actuator `@Endpoint` rather than a `@RestController`
(the management child context has no `RequestMappingHandlerMapping`, so a
controller there is never mapped — and one in the main context lands on the public
app port). Non-Spring Java (#1142), Python (#1143), Go (#1144), Node (#1145) and
Swift (#1146) have landed too — the blocks above, every child of epic #967.

`spec-publish.yml` needs an `NPM_TOKEN` repository secret with publish rights —
surface it in the Step 5 checklist (and, on State-D adoption, expect it in the
secrets gap check alongside `SONAR_TOKEN`/`SNYK_TOKEN`).

**APIM governance channel — opt-in (#706).** The two portal steps ship in
`spec-publish.yml` **always** (presence-gated), but the channel activates on the
mere existence of an `apim/` directory. So the model's actions key on **the gate
condition (`apim/` present), not on the opt-in question**:

- **If `apim/` does NOT exist:** ask an **explicit** APIM question in the Step 2
  plan, **default no**. Unlike §3g/§3i's advisory confirmations (detected sets
  are included-by-default and the user corrects), APIM is default-off — **silence
  or blanket plan approval is NOT an opt-in**. Render the scaffold (below) **only
  on an explicit yes**.
- **If `apim/` already exists** (a prior opt-in, or a directory that predates the
  plugin): treat APIM as **already on** — the shipped steps *will* run. Do not
  re-ask; add `APIM_ENDPOINT` + `APIM_TOKEN` to the Step 5 checklist and (on
  State-D) expect them in the secrets gap check alongside `NPM_TOKEN`. If the user
  says they *don't* want APIM, say plainly that the presence-gated steps run until
  `apim/` is removed — declining does not disable them while the directory exists.

Render the `apim/` scaffold (on the explicit-yes path, or to fill a gap in an
already-`apim/` repo):

```bash
"<skill-base-dir>/scripts/render.zsh" \
  --templates "<skill-base-dir>/templates" --out "<staging-dir>" \
  --project-name "<name>" --default-branch "<branch>" \
  common/apim/apiproxy.yaml.tmpl \
  common/apim/README.md.tmpl
```

`apim/apiproxy.yaml` is the gateway proxy **config-as-code** (one route per live
major, base paths in step with the spec's `servers:` block, starter policies);
`apim/README.md` explains the two-channel model + what the org must wire.
Whenever APIM is active (opted in, or `apim/` already present), add
`APIM_ENDPOINT` + `APIM_TOKEN` to the Step 5 checklist alongside `NPM_TOKEN`, and
note the portal/proxy `run:` blocks are reference placeholders the org replaces
with its platform's CLI (nothing is published until they do — the steps log
"would publish/deploy" and exit clean).

**Seed the layout only when the repo has no per-major spec yet.** Do not clobber
an existing `contracts/vN/openapi.yaml` (idempotency rule 3), and do not seed a
second spec: if the repo's detected spec lives elsewhere (e.g. `api/openapi.yaml`)
or a different major is already live, **omit `common/contracts/v1/openapi.yaml.tmpl`
from the render** and instead recommend a confirmed `git mv` of the real spec
under `contracts/v<major-of-its-info.version>/` (the #693 version triangle
requires the directory major to match `info.version`). The ruleset + the
lint/publish/semver workflows still install — they no-op cleanly on an empty
`contracts/`, so the pipeline is inert (not failing) until a spec lands; note
that in the Step 5 checklist.

(An **already-bootstrapped** repo that predates this stage adopts it on
re-bootstrap: `detect-stack.sh` lists `.spectral.yaml`, `CONTRACTS.md`, the three
workflows, and `check-contracts-semver.sh` in `missing_artifacts` when an OpenAPI
surface is detected — the **seed spec is held out unconditionally**, so gap-fill never
blind-installs a stub contract — and State-D renders that set with the core flags
above. This set is **not** a blind gap-fill: apply the advisory confirmation
first — a vendored or fixture `openapi.yaml` (e.g. under `tests/fixtures/`) is a
detected surface but not a genuine one, so confirm the contract's type + evidence
path before adopting. The deprecation lifecycle spans issues #695, #707, and #708;
the APIM portal + `apim/` deploy is #706 (opt-in, above). The `apim/` scaffold is
**not** in the auto-adopted `missing_artifacts` set — its presence is a user
choice, so State-D never **creates** `apim/` unasked. When adopting the §3i set, **offer
the APIM channel and render the scaffold only if the user says yes** — except on
a repo that already has an `apim/` directory, where APIM is already active (per
the opt-in rule above): there, fill any missing `apim/` scaffold file and add the
APIM secrets to the gap check without re-asking.)

### 3j. Multi-major anti-corruption adapter (when >1 live major — #694)

When a repo serves **more than one live major**, the service should natively
implement only the **newest** major; each **older** major is served by an
**anti-corruption adapter** that translates old-shape requests onto the current
domain and back (one codebase, N majors live — design spec §4.2). Bootstrap
scaffolds a green-but-minimal adapter skeleton per old major.

**Renders when** `detect-stack.sh`'s **`live_majors`** array has **more than one**
entry (`["v1","v2",…]` — the distinct `contracts/vN/` dirs carrying a canonical
openapi spec) **and** the primary backend is **Java/Spring** (the only backends
with contract-first generator machinery today; other languages are deferred with
the drift half). A single (or zero) major scaffolds **nothing**.

Scaffold one skeleton per **old** major — every `vN` in `live_majors` except the
highest (the newest is implemented natively, not adapted):

```bash
# for each OLD major vN (all but the newest in live_majors):
"<skill-base-dir>/scripts/render.zsh" \
  --templates "<skill-base-dir>/templates" --out "<staging-dir>" \
  --project-name "<name>" --api-major "vN" \
  languages/java/src/api/OldMajorAdapter.java.tmpl
# then place the rendered file at src/api/vN/<Vn>MajorAdapter.java in the repo.
```

The skeleton is a **scaffold seed**, not a drift-tracked artifact — never
provenance-stamped, and `detect-stack.sh` never reports it as a `missing`/
`existing` artifact (it is a per-major, not a fixed-path, file). **Do not
clobber** an existing `src/api/<vN>/` adapter (idempotency rule 3).

**The per-live-major drift gate is deferred to the language plugins** (the second
half of #694): the `java-openapi-advisor` / `spring-api-advisor` wire
`openapi-generator` to produce an interface from **each** `contracts/vN/openapi.yaml`
into its own source set, so the adapter `implements <Vn>Api` and a spec/adapter
drift **fails the build** — run once per live major. Until that lands, this
skeleton is illustrative; note it in the Step 5 checklist.

### 3k. API contract-consumer machinery (JS/TS repo consuming a spec — #727)

The mirror of §3i: where §3i makes a **producer** publish a versioned contract,
this makes a JavaScript/TypeScript **consumer** talk to that contract through a
**generated, drift-proof** client — with **zero repo-to-repo dependency**. A
consumer pins the producer's published `*-api-spec` npm package (the #684 machine
channel) and the plugin scaffolds generation of a typed `fetch` client + MSW
mocks from it. It is **framework-agnostic** — it owns *generation*; the React
Query *binding* is the framework topic's job (#686). React is the family's
single browser-UI default (#1059), so there is no second binding to own.

**Detection is the seed script's exit code, not a `detect-stack` field**, and it
slots into the Step 1→2→2.5→3 pipeline like every other artifact:

- **Step 2 (plan) — detect in `--plan` mode (writes NOTHING).** The seeder must
  run to build the plan entry, but it must not mutate the repo before approval,
  so run it read-only:

  ```bash
  "<skill-base-dir>/scripts/seed-orval-targets.zsh" --plan "<repo-path>"
  #   0 → ≥1 *-api-spec dependency found → this repo IS a contract consumer;
  #       plan §3k. The JSON `targets[]` are what WOULD be seeded (nothing written).
  #   3 → no *-api-spec dependency → NOT a consumer. Skip §3k (common case, not
  #       an error). Plan nothing below; the base javascript configs §3d renders
  #       unconditionally (independent of this verdict) simply remain the final state.
  #   2 → usage/precondition error (no package.json, malformed package.json, jq
  #       missing). Report it; do NOT treat as "not a consumer". Fix and re-run,
  #       or (if unfixable, e.g. the user won't install jq) skip §3k and record it
  #       in the Step 5 checklist as un-scaffolded.
  #   any other code → treat as a §3k failure: report it, render nothing for §3k,
  #       and note the skipped machinery in the Step 5 checklist.
  ```

  In a React app (§3k.5's overlay applies) add `--client react-query` to this
  run **and** to the Step 3 run below — §3k.6 states why and what it changes.
  The flag never changes the exit code.

  §3d renders the **base** javascript configs unconditionally; §3k (below)
  *overwrites* `eslint.config.js`/`vitest.config.ts` with the consumer variants
  when it completes. There is no ordering dependency between §3d and this plan
  run — the base configs are the floor, the consumer variants the upgrade.

- **Report the plan honestly from the JSON** (`planned`, `seeded`, `targets[]`,
  `reason` — the reliable-reporting principle): `seeded:false, planned:true`
  with a `reason` naming an existing `orval.config.ts` → present it as
  "existing `orval.config.ts` left untouched; detected spec deps: …", **not** as
  freshly-seeded targets. Otherwise present `targets[]` as what will be seeded.

- **Step 3 (write, after approval) — seed for real.** Run the seeder WITHOUT
  `--plan` so it writes `orval.config.ts`:

  ```bash
  "<skill-base-dir>/scripts/seed-orval-targets.zsh" "<repo-path>"
  # React overlay applies → add --client react-query here too (§3k.6)
  ```

  **Re-check this run's exit code.** The real run is as fallible as the plan run
  (exit 2 if `package.json` broke or `jq` vanished between plan and write; exit 3
  if the spec dep was removed after approval). On **any** non-zero exit, **stop
  and render nothing further for §3k** (do not render the consumer set with no
  `orval.config.ts` on disk) and record it in the Step 5 checklist. There is no
  config-gap risk: §3d already rendered the base `eslint.config.js`/`vitest.config.ts`,
  and §3k only overwrites them on completion — so a stopped §3k simply leaves the
  base configs in place.

  `orval.config.ts` is a **starter**: authoritative and **editable** thereafter
  (one target per spec; multiple specs → multiple targets). An existing one is
  **left untouched without prompting** — stronger than idempotency rule 3, because
  once seeded the file is the user's authoritative config, not a re-offerable
  scaffold.

Then render the consumer set. The two workflows carry `{{DEFAULT_BRANCH}}`; the
TS/config files carry no `{{…}}` placeholders, **but the ACL and MSW scaffolds
are NOT used byte-for-byte** — see the adaptation step below:

```bash
"<skill-base-dir>/scripts/render.zsh" \
  --templates "<skill-base-dir>/templates" --out "<staging-dir>" \
  --project-name "<name>" --default-branch "<branch>" \
  languages/javascript/contract-consumer/src/api/client.ts \
  languages/javascript/contract-consumer/src/api/index.ts \
  languages/javascript/contract-consumer/src/api/client.test.ts \
  languages/javascript/contract-consumer/src/test/msw-setup.ts \
  languages/javascript/contract-consumer/eslint.config.js \
  languages/javascript/contract-consumer/vitest.config.ts \
  languages/javascript/contract-consumer/orval-deprecation-transformer.mjs \
  languages/javascript/contract-consumer/.github/workflows/contracts-drift.yml.tmpl \
  languages/javascript/contract-consumer/.github/workflows/contracts-regen.yml.tmpl
```

(The fixture `contract-consumer/fixtures/deprecated-openapi.yaml` is **not
rendered by default** — it is a self-contained manual test aid, not part of the
running app, and nothing wires it automatically. Render it **only if the user
asks** for a ready-made end-to-end deprecation test during plan approval; when
you do, do not report it in the installed set as running machinery.)

**Adaptation step — retarget the illustrative `orders` scaffold.** `client.ts`
and `msw-setup.ts` hardcode an illustrative `orders` target
(`./generated/orders/…`, `getOrdersMock`). The seeder derives target names from
the repo's **actual** specs (e.g. `billing-api-spec` → `billing`), so after
rendering, **rewrite `orders` to the target name** — **in `client.ts` and
`msw-setup.ts` only** (§3k.6 applies the same rewrite to its binding files; for
a single spec, its name; for multiple, one ACL seam +
one `setupServer(...)` spread per target). Take the name from the seeded
`targets[].name` on the `seeded:true` path; on `seeded:false` take it from the
**existing** `orval.config.ts`'s actual targets (its `output` dirs under
`src/api/generated/`), since the JSON's would-be targets may not match what that
config generates.
The transformer is target-agnostic and the optional fixture is self-contained
(it uses `/orders`/`getOrders` deliberately) — **do not** rewrite either. Left
unedited, the scaffold imports a `generated/orders/` that generation never
creates.

**Activation — generate the client so the committed tree is green.** Everything
under the ACL/MSW scaffold imports generated code that does not exist until
`npm run generate` runs, and the drift/regen workflows run it too — so §3k is
completed by **generating and committing the client**, not just dropping the
scaffold. After approval, in Step 3:

```text
npm i -D orval msw                       # the generator + the mock library
npm i @tanstack/react-query              # react-query targets only (rule below) — §3k.6's binding
# add "generate": "orval" to package.json "scripts" (a §4c-class confirmed edit)
npm ci && npm run generate               # produce src/api/generated/
# commit src/api/generated/ ALONGSIDE the scaffold
```

**The effective client mode** is `react-query` when the React overlay applies
**and** either the Step 3 seeder JSON's `"client"` is `"react-query"` (a fresh
seed), or it is `null` (an existing `orval.config.ts` left untouched) and
**every** target in that existing config sets `client: "react-query"`. In every
other case, a mixed-target existing config included, it is not, and §3k.6
renders no binding. **§3k installs `@tanstack/react-query`** when the React
overlay applies, `package.json` lacks the package, and either the effective
client mode is `react-query` or **any** target in an existing config sets
`client: "react-query"` — that target's generated code imports it. Otherwise
§3k skips the install.

The committed tree then compiles, the MSW suite is green, and the drift gate
passes — a clean bootstrap PR.

**If an `npm i`, `npm ci` or `npm run generate` fails** — e.g. the pinned `*-api-spec`
package can't be resolved (a private registry isn't configured, or the producer
hasn't published the version yet) — **do NOT commit a partial scaffold.** The
ACL/MSW files and the drift workflow are all red without a generated client, and
the finish-flow would arm auto-merge on that red PR. The scaffold set was already
rendered into the working tree before this activation step ran, so **commit
disposition is explicit** — do not leave it to inference:

- **Discard from the commit** — the ACL (`src/api/**`), including the generated
  client under `src/api/generated/` if generation already produced it,
  `src/test/msw-setup.ts`, the sample test, and both `contracts-*.yml` workflows:
  `git checkout`/remove them from the staging + working tree (none of them is
  green without the rest of §3k's machinery), and rewrite each discarded path's
  per-file entry (*Keep the run's facts as you go*) to `failed` when an npm
  command failed (§3k's `npm i`/`npm ci`/`npm run generate`, or §3k.5's
  install), or to `skipped` when the abort came from a rule-3 prompt resolving
  to skip (§3k's own, or §3k.5's deferred abort) — those paths are discarded
  because the user declined, so the run parks rather than fails.
- **Commit only** the seeded `orval.config.ts` **and** its
  `orval-deprecation-transformer.mjs` (both already rendered; the `.mjs` is
  dependency-free and inert until `npm run generate`, and committing it keeps the
  config's `input.override.transformer` reference from dangling on the next run).
- The **base** `eslint.config.js`/`vitest.config.ts` §3d rendered stay in place
  (§3k only overwrites them on completion), so the repo keeps working configs —
  it is never left config-less by an abort.
- **Keep and commit** whichever of §3k's `package.json`/lockfile edits landed —
  the `orval` and `msw` devDependencies, the `generate` script and, when §3k
  installed it, the `@tanstack/react-query` dependency — so a re-run
  after the cause is fixed completes §3k without re-installing.

Record a **prominent Step 5 follow-up** quoting the command that failed and
naming the kept `package.json` edits; when it
is the spec package that cannot be resolved, it reads: "this repo pins `<spec-pkg>` but it
isn't installable yet; once it resolves, re-run `/development:bootstrap` to
scaffold + generate the contract-consumer machinery." Nothing else §3k lands
until generation succeeds.

The installed set (all committed together, once generation succeeds):

- `src/api/client.ts` + `src/api/index.ts` — the **anti-corruption layer (ACL)**:
  a hand-written starter (configured client + one worked mapping seam) that is
  the *only* module app code imports from. Adapt the target name (above); the
  worked seam is illustrative and is replaced with the spec's real operations.
- `src/test/msw-setup.ts` + `src/api/client.test.ts` — MSW wired into vitest so
  the whole suite runs **with no backend**, plus a sample test that exercises the
  ACL client against the generated handlers.
- `orval-deprecation-transformer.mjs` + `eslint.config.js`'s deprecation rule —
  the **consumer deprecation surface (#707)**. On the `seeded:true` path the seed
  script wires the transformer (`input.override.transformer`) and
  `output.override.useDeprecatedOperations`; the orval **input transformer** then
  prepends a deprecation notice + the `x-sunset` date (the #695 producer
  convention) to every operation the spec marks `deprecated: true`, so orval
  renders it into the generated method's `@deprecated` JSDoc. The consumer
  `eslint.config.js` enables **`@typescript-eslint/no-deprecated: "warn"`** in a
  block **scoped to `src/**`** (typed linting — `parserOptions.projectService`,
  which the rule **requires** — kept off the root config files the base tsconfig
  doesn't include). So every call site of a dying operation warns the moment a
  Renovate spec bump lands — fully generator-driven, no hand-written `@deprecated`.
  The **sunset date rides in the generated `@deprecated` method's JSDoc** (editor
  hover + the committed generated diff); orval emits a bare `@deprecated` tag, so
  the date is not guaranteed inside the bare ESLint message string itself. It is
  `warn`, not `error` — but note the bootstrapped pre-commit eslint hook runs
  `--max-warnings=0`, so a warning **does gate commits** touching a deprecated
  call site (deliberate migration pressure, consistent with `no-explicit-any:
  "warn"` in this stack); a team wanting it advisory-only relaxes that hook.
  **On the `seeded:false` path** (an existing `orval.config.ts` left untouched),
  check the existing config for `input.override.transformer` /
  `useDeprecatedOperations`: **if it already wires both**, the surface is
  installed — report it so and do nothing further. **If either is missing**, the
  rendered transformer is **unwired** — either offer the two-line edit (a §4c-class
  confirmed change) or record a Step 5 follow-up, and report "rendered but
  unwired" rather than installed.
  `fixtures/deprecated-openapi.yaml` is **optional** (see the render note above)
  and self-contained — a manual end-to-end fixture, not part of the running app.
- `eslint.config.js` — **supersedes** the base `languages/javascript/eslint.config.js`
  (base config **plus** the ACL boundary rule: `no-restricted-imports` forbids
  importing `src/api/generated/*` from anywhere except `src/api/**` (the ACL) and
  `src/test/**` (the MSW harness, which must wire up the generated mock handlers
  and has no ACL to route through), as an **error** so it fails CI — **and** the
  #707 deprecation rule above). It
  **overwrites** the base `eslint.config.js` §3d rendered — an explicit upgrade,
  stronger than idempotency rule 3's default-skip: default to **overwrite** when
  the on-disk file matches the base template, and fall back to rule 3's prompt
  only if the user has customized it. **When the React overlay applies**
  (§3k.5's *Does the overlay apply?* check), §3k **defers the pair**: it writes
  **neither** `eslint.config.js` nor `vitest.config.ts` — whatever each file on
  disk is — and completes everything else, and §3k.5 renders the consumer+React
  pair over both itself. When a deferred §3k does not end with that pair on disk
  (§3k.5's install fails, or its rule-3 prompt on either file resolves to skip),
  §3k.5 aborts this scaffold as the skip below does (see §3k.5). No prompt here,
  and no skip-abort of its own — the activation-failure abort above still
  applies to a deferred §3k, before §3k.5 reads what is on disk. **If rule 3's prompt resolves to skip** (or the
  no-answer default), do **not** proceed with §3k at all: committing the ACL/MSW
  scaffold beside the un-superseded base config would ship a red tree (no boundary
  gate, no MSW `setupFiles`). Treat it like the activation-failure abort above:
  apply that abort's commit disposition, from **Discard from the commit** on, and
  record a Step 5 follow-up offering rule 3's "merge manually" to unblock.
- `vitest.config.ts` — **supersedes** the base one (base **plus** `setupFiles`
  starting MSW, and generated code excluded from coverage). Same overwrite rule
  as `eslint.config.js` above — it upgrades the base §3d rendered.
- `.github/workflows/contracts-drift.yml` — the **drift gate**: CI regenerates
  with orval and fails when `git diff --exit-code src/api/generated/` is dirty, so
  "committed == pinned spec" is mechanical. **Path-conditional** (`paths:` on the
  contract inputs) — like §3i's contracts-lint, **never a required context**, or
  every PR that doesn't touch the contract wedges.
- `.github/workflows/contracts-regen.yml` — **regenerate-and-commit-back**: on a
  PR that bumps a `*-api-spec` dep, CI regenerates and pushes the diff back onto
  the PR branch, so one PR shows the version bump **and** the API-surface change.
  Needs `contents: write`; skips fork PRs (falls through to the drift gate).

The generated client under `src/api/generated/` is **committed** (so a spec-bump
PR diff shows the API-surface change) — do not gitignore it.

**State-D adoption (already-bootstrapped consumer repos).** §3k's detection lives
outside `detect-stack.sh`, so a State-D re-bootstrap won't surface it via
`missing_artifacts`. To adopt §3k on an existing javascript repo, run the seeder
in `--plan` mode as part of gap detection: exit 0 with the §3k artifacts absent
(no `orval.config.ts`, no ACL, no drift/regen workflows) is an **adoption gap** —
offer it in the plan and complete it (seed, render, generate + commit) exactly as
a fresh bootstrap would. Such a repo already has the **base**
`eslint.config.js`/`vitest.config.ts` on disk from its original bootstrap; the
consumer variants **overwrite** them per the installed-set rule above (default
overwrite when the on-disk file matches the base template — and, when the React
overlay applies, defer the pair to §3k.5 as above — rule-3 prompt only if
customized) — never commit the
ACL scaffold alongside a kept base config, which
would drop the boundary gate and the MSW wiring: if the prompt resolves to skip,
abort §3k's scaffold exactly as the installed-set rule directs. A repo that
already has the machinery present is not a gap; one whose generation previously
failed (Step-5 follow-up pending) is re-completed once the spec resolves, and so
is one whose scaffold an earlier run aborted — a seeded `orval.config.ts` with the
ACL/MSW scaffold absent is an adoption gap too.

### 3k.5. React overlay (a JS/TS repo carrying the React marker — #957)

The **common React overlay**: what every React repo the family bootstraps
shares, whatever its UI shape — the test pyramid (Vitest + jsdom +
testing-library), the rules-of-hooks ESLint layer, and the rule for layering
React config onto the javascript tier without clobbering it. Shell- and
remote-specific templates are the MFE composition epic's (#1122), and the React
Query binding over §3k's client is §3k.6 (#958) — neither is rendered here.

**Trigger.** Run this step when `javascript` is detected **and** the React
marker matches — the `react` row of the maintenance orchestrator's topic table,
whose recipe (`react` in the runtime `dependencies` of any `package.json`) is
stated once, in `development/skills/maintenance/SKILL.md` § *Topics* between the
`react-marker:begin`/`:end` sentinels (#956). Evaluate that recipe; do not
restate or loosen it here. Its three outcomes:

- **exit 0** (a match) → run this step;
- **exit 1** (no match) → No marker → skip this step entirely (the common case);
- **exit 2** (`react-marker: UNEVALUATED`, `jq` not on PATH) → **not** a
  no-match: nothing was decided. Skip the step and record a Step 5 item saying
  the React overlay was not evaluated and why.

`detect-stack.sh` reports the same marker as `is_react` (#959), the field
§3k.5a's trigger reads; this step, like §3k, evaluates the recipe itself. In
State D a marker match is an **adoption gap** when any of these holds:
`src/test/setup.ts` is missing, or the on-disk `eslint.config.js` or
`vitest.config.ts` is not the React variant the selection table below picks (for
example it is still a known predecessor). So is a missing
`.github/workflows/webui-quality.yml` or `.github/workflows/webui-quality-noop.yml`
— a React app bootstrapped before the WebUI gates (#1946), or one that lost the
noop — and a missing `ui-gates.json` or `a11y` key in it, `src/test/a11y-gate.ts`,
`scripts/a11y-report.mjs` or `tests/e2e/default-view.spec.ts`: a React app
bootstrapped before the WCAG gate switch (#3018), or one that deleted the
default-view test. Offer it in the plan and complete it as a fresh bootstrap would.

**Prerequisite — bootstrap augments a Vite app, it never creates one.** The
blessed entry point is

```bash
npm create vite@latest <app> -- --template react-ts
```

and bootstrap layers the family's configuration on top. Vite owns
`index.html`, `vite.config.ts`, `src/main.tsx`, `src/App.tsx`, `tsconfig*.json`
and the dependency manifest; this step never writes any of them, and ships no
`package.json`. The step works on the **repository root** only. Skip it, and
record a Step 5 item naming the `npm create vite` prerequisite, when either of
these holds:

- the root has **no Vite config** — none of `vite.config.ts`, `vite.config.mts`,
  `vite.config.js` or `vite.config.mjs` (the React `vitest.config.ts` imports
  the one found **by its full file name, extension included** — the render
  below passes it as `--vite-config-file` — because Vite's native config loader
  refuses an extensionless import, #1967; when more than one is present, pass
  the one Vite itself loads, first in the order `.js`, `.mjs`, `.ts`, `.mts`).
  That includes a monorepo whose
  React app lives in a sub-package: the marker matched there, but the overlay's
  root configs have nothing to merge over, so say so in the item rather than
  rendering;
- the Vite config **exports a function** (`defineConfig(({ mode }) => …)`)
  rather than an object — `mergeConfig` refuses a callback, so the rendered
  `vitest.config.ts` would fail at startup. Name the file in the item.

**Does the overlay apply?** It applies exactly when the marker recipe exits 0
**and** neither skip above holds. Decide it once, in Step 2, **before §3d
renders anything**: §3d reads the answer to decide whether it leaves the React
predecessors (the stock create-vite `eslint.config.js`, the plain React pair)
alone, and §3k to decide whether it defers its whole config pair to this step.
When it does not apply, nothing is deferred and those files are ordinary on-disk
files to every step.

**The a11y mode (#3018) is decided in Step 2 as well**, whenever the overlay
applies, for the same reason: it reads the repo as the user left it, before this
run renders a setup module, installs an axe package or adds a `.tsx` file.

```bash
"<skill-base-dir>/scripts/ui-gates-mode.zsh" mode --repo .
# {"mode":"warn"|"block","rule":"family-matcher"|"own-axe"|"ui-code"|"fresh"}
```

The script's header states the four rules in their order; the first match
decides. Keep the printed `mode` and `rule` for the render below, and list the
mode in the plan. When `ui-gates.json` already holds an `a11y` key, list that
value in the plan as kept, not the printed `mode`: `write` never changes it, and
`mode` then supplies only the `rule` for the render. Exit 3 (a root
`package.json` that is missing or not a JSON object) decides nothing: write no
`ui-gates.json`, take the `fresh` rule's render set, and record a Step 5 item
naming the file. A missing `ui-gates.json` reads as `block`, so the gate still
blocks. Exit 2 is your own malformed call: fix it and re-run once.

**Plan (Step 2).** List the overlay in the plan with its conditional variant —
*consumer+React if §3k's machinery will be present, else plain React* — and the
devDependencies the install below adds. The install edits `package.json` and
the lockfile, a §4c-class change the plan approval covers.

**Install first, render second.** The configs this step renders import packages
that may not be installed yet, so install **before** rendering anything — and
first **snapshot `package.json` and the lockfile**, since §3k's own
`npm i -D orval msw` may have edited them earlier in this run. Like
§3k's `npm i -D orval msw`, the step installs its devDependencies rather than
shipping a manifest:

```text
npm i -D vitest jsdom @testing-library/react @testing-library/dom @testing-library/jest-dom axe-core @playwright/test @lhci/cli @axe-core/playwright @types/node
npm i -D eslint-plugin-react-hooks eslint-plugin-react-refresh globals
```

Every package in **both** commands is installed **only if absent** from
`package.json`'s dependencies and devDependencies, so an app keeps its own pins —
create-vite 8 and earlier already list the second command's three (9+ does not),
and a re-run on a bootstrapped repo already lists most of the first command's
ten. `@axe-core/playwright` runs the default-view test's page scan, and
`@types/node` types `src/test/a11y-gate.ts`, which reads `ui-gates.json` (#3018);
create-vite's own `react-ts` template already lists `@types/node`. Presence
under any version range counts as listed: the step never compares a listed
range against another package's peer requirements.
**A kept `vitest` must be Vitest 5.** After the install, read the version
`package-lock.json` resolves for `vitest`; when its major is not 5, or the
lockfile resolves none, treat it as `vitest.config.ts`'s rule-3 prompt resolving
to skip (below) and name the upgrade to Vitest 5 in that Step 5 item —
`src/test/setup.ts` declares Vitest 5's two-parameter `Matchers<R, T>`, which an
older Vitest rejects under `tsc -b`.
`@testing-library/dom` is a required peer of `@testing-library/react` 16.x, so
install it when absent. A command whose filtered list is empty is **skipped,
never run bare** (a bare `npm i -D` is a full `npm install`, not a no-op); a
skipped command is not a failure and never takes the restore branch below. **If either
`npm i -D` exits non-zero**, render nothing from this step: restore
`package.json` and the lockfile **from that snapshot** (never from `HEAD`, which
would also drop §3k's edits), leave the `eslint.config.js` and `vitest.config.ts`
already on disk untouched, and record a Step 5 checklist item quoting the failed
command. If §3k deferred its pair to this step, abort §3k's scaffold as the
next paragraph says. Once the user has fixed the cause, a re-run of
`/development:bootstrap` sees the adoption gaps — §3k's and this step's — and
adds the whole overlay.

**When a deferred §3k does not get its pair.** §3k writes neither config when the
overlay applies (it *defers the pair*), so this step is what wires §3k's ACL/MSW
scaffold. Resolve both files' rule-3 prompts (below) **before** rendering either.
If §3k deferred and this step will not end with the consumer+React pair on disk
for **both** files — an install failed, or either prompt resolved to skip — abort
§3k's scaffold with the commit disposition of §3k's activation-failure abort, from
**Discard from the commit** on — it discards the generated client under
`src/api/generated/` that the deferred §3k already produced, and §3k's
`package.json` edits stay — and record §3k's Step 5 follow-up naming the abort
and the kept `package.json` edits: on an install failure it quotes the failed
command, and on a prompt skip it offers rule 3's "merge manually" on the
consumer+React diff to unblock. §3k's machinery is then
absent, so if the install succeeded, render the **plain React** pair under the
same rules instead. Because §3k wrote neither config, no committed config names
the discarded `src/test/msw-setup.ts`. The prompt answers given against the
consumer+React diff do **not** carry over to the plain pair: a file whose prompt
resolved to skip **stays skipped**, with its skip consequences below (for
`vitest.config.ts`, `src/test/setup.ts`, the example test and the WebUI gate set
withheld); a file
whose prompt resolved to overwrite gets a **fresh** rule-3 prompt showing the
plain React diff, since that consent was for different content; a known
predecessor of the plain variant is overwritten without a prompt.

**Variant selection — by what is on disk.** Pick the pair from whether §3k's
consumer machinery is present once §3k has run — this run's or an earlier
one's — which `orval.config.ts` and `src/test/msw-setup.ts` **both** on disk
show (a hand-written MSW setup alone is not §3k's machinery):

| §3k machinery on disk | Render (source → target) |
|---|---|
| present (`orval.config.ts` and `src/test/msw-setup.ts` exist) | `react/contract-consumer/eslint.config.js` → `eslint.config.js`, `react/contract-consumer/vitest.config.ts` → `vitest.config.ts` |
| absent (§3k skipped, stopped, aborted, or not a consumer) | `react/eslint.config.js` → `eslint.config.js`, `react/vitest.config.ts` → `vitest.config.ts` |

Both variants also render `react/src/test/setup.ts` → `src/test/setup.ts` (the
testing-library setup module, which also registers the family-owned
`toHaveNoViolations` axe matcher) and `react/src/Greeting.test.tsx` →
`src/Greeting.test.tsx` (one self-contained example component test), plus the
**WebUI gates** (#1946), the same in both variants:

| Source (under `react/`) | Target | Gate |
|---|---|---|
| `src/test/a11y-canary.test.tsx` | `src/test/a11y-canary.test.tsx` | axe, inside `test-and-coverage`: a known-bad render must report at least one violation, so an unwired matcher turns it red |
| `src/test/a11y-gate.ts` | `src/test/a11y-gate.ts` | axe (#3018): the WCAG tag set, the mode read from `ui-gates.json` and the report writer, shared by the matcher and the page scan |
| `scripts/a11y-report.mjs` | `scripts/a11y-report.mjs` | axe (#3018): one PR annotation per violation and the job summary's count, in both modes |
| `tests/e2e/playwright.config.ts`, `tests/e2e/smoke.spec.ts` | the same paths | `e2e (playwright)`: the production build served by `vite preview` on port 4173 |
| `tests/e2e/default-view.spec.ts` | the same path, **generated once** | `e2e (playwright)` (#3018): `/` shows content with no interaction, then the axe page scan under the repo's mode |
| `lighthouserc.json` | `lighthouserc.json` | `lighthouse (budgets)`: `@lhci/cli` fails the build above 307200 bytes of script or 512000 bytes in total; LCP/TBT/CLS are collected, never asserted |
| `.github/workflows/webui-quality.yml.tmpl` | `.github/workflows/webui-quality.yml` | runs both jobs, skipping the quality workflows' doc-only paths |
| `.github/workflows/webui-quality-noop.yml.tmpl` | `.github/workflows/webui-quality-noop.yml` | reports both job names on exactly those doc-only paths |

Both vitest variants exclude `tests/e2e/**`, so `test-and-coverage` never
collects the Playwright spec, and `styleguide/**`, so it never collects the
styleguide submodule's `node:test` suites; both eslint variants ignore
`styleguide/` (#3016). The variants carry these exclusions whether or not
§3k.5a mounts the submodule. Both variants also keep §3d's `linked-docs/`
exclusion (#3417), and once §3d's merge and the one below have both run, a
React repo's `.prettierignore` lists both `styleguide/` and `linked-docs/`.
The harness never writes into
`tests/acceptance/web/` (the deployed-UI spine, #702). **The two jobs are
required contexts:** `branch-protection.sh` adds `e2e (playwright)` and
`lighthouse (budgets)` whenever **both** `.github/workflows/webui-quality.yml` and
its noop are on disk (with one missing, it warns and requires neither, since the
PRs that half skips would never report them), and `SETUP.md` §4 names them.
Merge `react/gitignore` into `.gitignore` the way §3d merges a language
fragment (see *`.gitignore` merging*), so the app ignores `playwright-report/`,
`test-results/`, `.lighthouseci/` and the axe report `a11y-report.jsonl`. Merge `react/prettierignore` into
`.prettierignore` the same way, with the same helper: a missing
`.prettierignore` gets the fragment as-is, and an existing one keeps every line
it had and gains `styleguide/` under §3d's header only when it lacks it; when
the helper prints nothing, append nothing (#3016). Two kinds of file carry a placeholder: the
two workflows (`{{DEFAULT_BRANCH}}`) and the `vitest.config.ts` variant
(`{{VITE_CONFIG_FILE}}`, the Vite config file name found above, passed as
`--vite-config-file`); `render.zsh`'s leftover check proves every one resolved:

```bash
# §3k machinery present → the consumer+React pair
"<skill-base-dir>/scripts/render.zsh" \
  --templates "<skill-base-dir>/templates" --out "<staging-dir>" \
  --project-name "<name>" --default-branch "<branch>" \
  --vite-config-file "<vite.config.ts|.mts|.js|.mjs on disk>" \
  languages/javascript/react/contract-consumer/eslint.config.js \
  languages/javascript/react/contract-consumer/vitest.config.ts \
  languages/javascript/react/src/test/setup.ts \
  languages/javascript/react/src/Greeting.test.tsx \
  languages/javascript/react/src/test/a11y-canary.test.tsx \
  languages/javascript/react/src/test/a11y-gate.ts \
  languages/javascript/react/scripts/a11y-report.mjs \
  languages/javascript/react/tests/e2e/playwright.config.ts \
  languages/javascript/react/tests/e2e/smoke.spec.ts \
  languages/javascript/react/tests/e2e/default-view.spec.ts \
  languages/javascript/react/lighthouserc.json \
  languages/javascript/react/.github/workflows/webui-quality.yml.tmpl \
  languages/javascript/react/.github/workflows/webui-quality-noop.yml.tmpl

# §3k machinery absent → the plain React pair
"<skill-base-dir>/scripts/render.zsh" \
  --templates "<skill-base-dir>/templates" --out "<staging-dir>" \
  --project-name "<name>" --default-branch "<branch>" \
  --vite-config-file "<vite.config.ts|.mts|.js|.mjs on disk>" \
  languages/javascript/react/eslint.config.js \
  languages/javascript/react/vitest.config.ts \
  languages/javascript/react/src/test/setup.ts \
  languages/javascript/react/src/Greeting.test.tsx \
  languages/javascript/react/src/test/a11y-canary.test.tsx \
  languages/javascript/react/src/test/a11y-gate.ts \
  languages/javascript/react/scripts/a11y-report.mjs \
  languages/javascript/react/tests/e2e/playwright.config.ts \
  languages/javascript/react/tests/e2e/smoke.spec.ts \
  languages/javascript/react/tests/e2e/default-view.spec.ts \
  languages/javascript/react/lighthouserc.json \
  languages/javascript/react/.github/workflows/webui-quality.yml.tmpl \
  languages/javascript/react/.github/workflows/webui-quality-noop.yml.tmpl
```

**Layer ordering — React composes, it does not clobber.** Four layers can own
`eslint.config.js` and `vitest.config.ts`: create-vite's own ESLint config, §3d's
base, §3k's consumer variant, and this step. **This step renders last, and its
output keeps every earlier family layer**: each React variant is the full file —
the base (or consumer) config **plus** the React lint layer (the rules of hooks,
the `react-refresh` fast-refresh boundary, browser `globals`) **plus** React's
own test wiring (`environment: "jsdom"`, the setup module). Of create-vite's
layer it keeps those three things, stated as explicit rules rather than
`reactHooks.configs.flat.recommended`, whose rule set moves between
`eslint-plugin-react-hooks` majors — so overwriting a stock create-vite config
replaces that preset with the family's explicit rules. The consumer+React pair
keeps the ACL `no-restricted-imports` block, the `@typescript-eslint/no-deprecated`
block, `./src/test/msw-setup.ts` in `setupFiles` **before** the React setup
module, and the `src/api/generated/**` coverage exclude — dropping any of them
would silently disable the MSW wiring #958 depends on. Both `vitest.config.ts`
variants `mergeConfig` over the app's Vite config, because Vitest gives
`vitest.config.ts` priority over `vite.config.ts` and `@vitejs/plugin-react`
would otherwise not apply under test.

**The known-predecessor overwrite rule.** Overwrite the on-disk
`eslint.config.js` / `vitest.config.ts` without a prompt **only when it is a
known predecessor of the variant being rendered**:

- for **either** variant: the §3d base template **byte for byte**, or (for
  `eslint.config.js`) an **unmodified create-vite `eslint.config.js`** as
  fingerprinted below;
- for the **consumer+React** variant only, additionally: the §3k consumer
  template or the plain React template, byte for byte. The plain React variant
  never overwrites the consumer template — that is the one overwrite that
  would drop the ACL and MSW wiring.

**A React `vitest.config.ts` is compared with its import line normalised
(#1967).** Wherever the known-predecessor test above or §3d's React-overlay
skip compares an on-disk `vitest.config.ts` with a React template — the
variant being rendered, or the plain React template as the consumer+React
variant's predecessor — first replace the on-disk line
`import viteConfig from "./vite.config";`, or the same line naming any of the
four Vite config files, with the line this run renders, then compare byte for
byte. So a React app bootstrapped **before #1967**,
whose file still carries the extensionless `import viteConfig from "./vite.config";`,
is a known predecessor of the same variant and is upgraded **without a rule-3
prompt**; so is one rendered for a Vite config since renamed (`.js` → `.ts`). Only
that one line is normalised: any other difference still takes the prompt.

A file already byte-identical to the variant being rendered — raw bytes,
never normalised, as in the State D adoption-gap test — is idempotency
rule 2 (skip silently) — a re-run against the same Vite config renders the same
bytes, so it never rewrites the file.

A React app bootstrapped **before the WebUI gates (#1946)** carries the family's
earlier `vitest.config.ts` (no `tests/e2e/**` exclude) and `src/test/setup.ts`
(no axe matcher). Neither is a known predecessor, so each takes the rule-3
prompt below, whose diff is exactly those additions; a skip withholds the gates
as the skip paragraph below says.

**The #1946 axe files are known predecessors (#3018).** An on-disk
`src/test/setup.ts` or `src/test/a11y-canary.test.tsx` byte-identical to the
template #1946 shipped is overwritten **without a prompt**. Ask the script,
never compare by eye:

```bash
"<skill-base-dir>/scripts/ui-gates-mode.zsh" predecessor --file src/test/setup.ts
# {"known":true,"template":"src/test/setup.ts"} → overwrite; {"known":false} → the ordinary rules
```

A customised one takes idempotency rule 3's diff prompt, with the skip
consequences below. Either way the app gains the tag set, the reporting, the
switch with the mode `mode` printed (`block` for such an app, by its
`family-matcher` rule) and the default-view test.

**The per-repo switch, `ui-gates.json` (#3018).** Write it at the repo root with
the mode Step 2 decided:

```bash
"<skill-base-dir>/scripts/ui-gates-mode.zsh" write --repo . --mode <warn|block>
# {"action":"written"|"kept","a11y":"<value>"}
```

It writes `{"schema": "ui-gates/v1", "a11y": "<mode>"}` only when the file or its
`a11y` key is absent. An `a11y` value already in the file is never changed, and
every other key in the file is preserved. Exit 3 (a file that is not a JSON
object) leaves the file untouched: record a Step 5 item naming it. Write it
whenever the overlay applies, even when the skips below withhold the gate files.

**An app with its own axe setup** — Step 2's `own-axe` rule, mode `warn` — keeps
its tests, its setup file and its dependency entries as they are, and gets no
second matcher: drop `src/test/setup.ts`, the a11y canary and the example test
from the render list, and leave an on-disk `src/test/setup.ts` untouched, with no
prompt. The example test asserts with a jest-dom matcher that only the family
setup module is sure to register, so record a Step 5 item naming it as withheld.
Every other
file renders under its ordinary rules, so the app gains `ui-gates.json`, the
reporting and the default-view test, whose own scan uses the tag set. The switch
does not govern the app's own axe assertions. The React `vitest.config.ts` names
`./src/test/setup.ts` in `setupFiles`, so when that file is absent on such an
app, take the `vitest.config.ts` skip consequences below and name the missing
setup module in the Step 5 item. Treat that as `vitest.config.ts`'s rule-3
prompt resolving to skip, as the Vitest 5 rule above does: a deferred §3k is
aborted under *When a deferred §3k does not get its pair*, and its Step 5
follow-up names the missing setup module. On a re-run whose `ui-gates.json`
already holds an `a11y` key, the `own-axe` rule cannot tell the app's own axe
package from the one an earlier run of this step installed, so ask before
rendering `src/test/setup.ts` and the canary: idempotency rule 3's diff prompt
for a file on disk, and a render-or-skip question that defaults to skip for an
absent one. A skip keeps the withholding above.

**Generated once: `tests/e2e/default-view.spec.ts` (#3018).** It is the app's
own test to copy per view, not a family-owned file. Render it **only when the
file is absent**: drop it from the render list when it is on disk. An existing
file is never overwritten, diffed or prompted for, and it is not compared with
the template in State D. A deleted one is rendered again on the next run, since
bootstrap keeps no record of earlier runs.

**The create-vite fingerprint** — stated once here, and the definition §3d and
§3k point at. An **unmodified create-vite `eslint.config.js`** is the stock
file create-vite 8 and earlier generate for `react-ts`, recognised by content
and compared ignoring whitespace and quote style. It carries **no** family
header comment (the `// Flat ESLint config` banner every family variant opens
with), it imports `eslint-plugin-react-refresh`, and it consists of exactly
these elements and nothing else:

- imports of `@eslint/js`, `globals`, `eslint-plugin-react-hooks`,
  `eslint-plugin-react-refresh`, `typescript-eslint`, and `defineConfig` +
  `globalIgnores` from `eslint/config`;
- `export default defineConfig([...])` holding `globalIgnores(['dist'])` and
  one block with `files: ['**/*.{ts,tsx}']`, whose `extends` lists
  `js.configs.recommended`, `tseslint.configs.recommended`,
  `reactHooks.configs.flat.recommended` and `reactRefresh.configs.vite`, and
  whose `languageOptions` are `ecmaVersion: 2020` and `globals: globals.browser`.

Anything else — a file the user customised — goes through **idempotency rule
3's diff prompt**, never a blind overwrite. If the prompt for `eslint.config.js`
resolves to skip (or the no-answer default), keep the user's file and record a
Step 5 item naming the React layers it lacks. If the prompt for
`vitest.config.ts` resolves to skip, keep the user's file **and render neither
`src/test/setup.ts` nor the example test** — without jsdom and the setup module
the example cannot run — and record a Step 5 item naming the missing React test
wiring and the files withheld. **Withhold the whole WebUI gate set with them**:
the a11y canary, `src/test/a11y-gate.ts`, `scripts/a11y-report.mjs`,
`tests/e2e/playwright.config.ts`, `tests/e2e/smoke.spec.ts`,
`tests/e2e/default-view.spec.ts`, `lighthouserc.json` and both
`webui-quality*.yml` workflows. The user's config
has no `tests/e2e/**` exclude, so Vitest would collect the Playwright spec, and
no setup module registers the canary's matcher — either turns
`test-and-coverage` red — and with the workflows absent `branch-protection.sh`
requires neither WebUI context. Otherwise `src/test/setup.ts` and the example
test follow the ordinary idempotency rules, and the gate set renders — **except
the a11y canary whenever `src/test/setup.ts` does not end up as the variant's
template** (its own prompt resolved to skip): the matcher lives in that module,
so withhold the canary alone and name it in the Step 5 item. The render blocks
above list the full set; drop the withheld paths from the list before running
it.

create-vite 9 and later ship **oxlint** (`.oxlintrc.json`, a `lint: oxlint`
script) instead of an ESLint config, so on such an app the on-disk
`eslint.config.js` is §3d's base and the overwrite is the byte-for-byte case.
The family's lint gate is ESLint (the pre-commit hook); leave the oxlint files
in place — rule 4, never delete what the user has.

Really building the rendered tree — running the example test green, and
passing ESLint + Prettier at 120 — is not asserted in this repo's suite; it is
the render-and-build smoke check's job (#1063). So are the WebUI gates' rendered
runs: the skeleton and the canary green, the e2e smoke green, the over-budget
fixture failing `lighthouse (budgets)`, and the axe gate's two modes (#3018) — a
nameless `<button>` failing in `block`, and in `warn` passing with one
annotation and a count of 1. That fixture lives in this
repo under `tests/fixtures/react-webui/` and is never in a render list, because a
rendered over-budget build would turn the blocking gate red from day one.

### 3k.5a. Styleguide submodule (a React repo — #3016)

Mounts a shared UI styleguide — design and usage rules, plus the design tokens
a UI builds to — as the `styleguide/` git submodule, pinned to its newest
release, and binds it in `CLAUDE.md`. Bootstrap ships no styleguide URL of its
own: the plugin is public and every user has their own.

**Trigger.** The step applies exactly when the React overlay (§3k.5) applies —
`detect-stack.sh` reports `is_react: true` and none of §3k.5's skips holds.
That is decided once, in Step 2, and it is what "the step would run" means for
the flag, Q8, the plan and the State D gap. At its place in Step 3, after
§3k.5, mount only when the on-disk `eslint.config.js` and `vitest.config.ts`
are the variants §3k.5 selects, which carry the `styleguide/` excludes. When
they are not — §3k.5's install failed, or a rule-3 prompt resolved to skip —
mount nothing: §3k.5's own Step 5 item stands. A `web-ui` entry in `interfaces`
alone does not trigger it: a server-rendered Flask + Jinja repo, a plain
JavaScript library with no `react` dependency and a repo where `is_react` is
`null` get no submodule, no `CLAUDE.md` section and no `gitsubmodule` entry,
and are never asked for the URL.

**The URL.** `--styleguide-repo <url>`, else Q8's one question, asked in Step 2
only when the step would run and `.gitmodules` declares no `styleguide`
submodule. No URL skips the step.

**Plan (Step 2) and State D.** List `.gitmodules`, `styleguide/` and the
`CLAUDE.md` section in the plan whenever a URL was given. State D asks Q8 under
the same condition, before step 5a's no-drift stop is decided. There the step
is an **adoption gap** when the step applies and either a URL was given while
`.gitmodules` declares no `styleguide` submodule, or `.gitmodules` declares it
and an existing `CLAUDE.md` lacks the section's heading or an existing
`.github/dependabot.yml` lacks a `gitsubmodule` entry. Offer it in the plan and
complete it as a fresh bootstrap would: the script below, then
`.github/dependabot.yml` re-rendered as *The Dependabot entry* below says and
handed to the `bootstrap-idempotency-reviewer` as step 5b does. Step 5a's no-drift stop does
not swallow it. With no URL and no submodule it is not a gap: relay the
`skipped` line and let the stop stand.

**Run the script** from the repository root, after §3k.5 and before §3a's
`.github/dependabot.yml` and `CLAUDE.md` renders, passing `--url` only when a
URL was given:

```bash
"<skill-base-dir>/scripts/styleguide-submodule.zsh" --repo "<repo-path>" [--url "<url>"]
```

It prints exactly one status line, which the Step 5 report relays verbatim:

- **exit 0, `styleguide: added <url> at <tag>`** — `styleguide/` is a new
  submodule checked out at the commit of the remote's highest `vX.Y.Z` tag in
  semver order (`v0.10.0` beats `v0.9.0`; pre-release and other tags are
  ignored). `.gitmodules` carries `[submodule "styleguide"]` with
  `path = styleguide` and `url = <url>` and no `branch` line. The gitlink and
  `.gitmodules` are **staged, never committed**: they land in bootstrap's one
  commit (4d), which goes out through `/development:open-pr` (4e).
- **exit 0, `styleguide: present`** — `.gitmodules` already declares the
  submodule. The script contacts no remote, ignores `--url` and leaves the pin
  where it is; it only fills a missing `CLAUDE.md` section. Ask no question.
- **exit 0, `styleguide: skipped — no repository supplied; pass --styleguide-repo <url>`**
  — no URL. The Step 5 report says so in that one line.
- **exit 1, `styleguide: failed — <url>: <reason>`** — the URL is relative, the
  URL is unreachable, the remote has no `vX.Y.Z` tag, `styleguide/` exists and
  is not a submodule, or a git step failed. The step fails **as a unit**: the script has undone
  everything it did, so no `.gitmodules` entry, no gitlink and no `CLAUDE.md`
  section is left, and no `styleguide/` directory was created or changed. It
  never falls back to the default branch head. Relay the line as a Step 5 item
  and **continue the rest of bootstrap**. On a repo that already has the
  submodule the line is `styleguide: failed — CLAUDE.md: <reason>` instead: the
  missing section could not be appended, and the submodule stays mounted.
- **exit 2** — your own malformed call: fix it and re-run.

**`CLAUDE.md`.** The section `## Read the styleguide before UI changes` tells
every session to read `styleguide/STYLEGUIDE.md` before a UI change and to check
`styleguide/CHECKLIST.md` before declaring UI work done. An existing `CLAUDE.md`
gets it from the script, appended only when the heading is absent as its own
line, with every existing byte unchanged — the rule `claude-md-decision-rights.zsh`
applies to `## Who decides what`. A `CLAUDE.md` this run creates gets it from
the template's `STYLEGUIDE` block (§3a), so it appears exactly once either way.

**The Dependabot entry.** Render §3a's `.github/dependabot.yml` with
`--styleguide true` exactly when `.gitmodules` declares the `styleguide`
submodule after this step, and `--styleguide false` otherwise, so it carries
one `gitsubmodule` entry (directory `/`, weekly) for a mounted styleguide and
none otherwise. Bootstrap pins only
the first checkout; later bumps are the PRs Dependabot proposes against the
styleguide's default branch, which that repository keeps at released states.
**A repo that keeps its own Renovate config** renders no
`.github/dependabot.yml` (§3a): add no Dependabot entry, leave the Renovate
config alone, and on `added` or `present` print one Step 5 line,
`styleguide: submodule bumps are not configured — this repo keeps its own Renovate config`.

The lint and test ignores need no step of their own: every React variant
already excludes `styleguide/` (§3k.5). Fetching the submodule in CI and failing
early when it is missing belong to the first gate that reads it (#3017). Record
every file this step writes under the `react_overlay` telemetry step key
(*Keep the run's facts as you go*).

### 3k.6. React Query binding (a React repo consuming a spec — #958)

The **framework binding** over §3k's generated client: TanStack Query (React
Query) hooks reached through the `src/api/` anti-corruption layer, tested with
vitest against the MSW handlers §3k already registers — so a bootstrapped React
consumer's suite runs **with no backend anywhere**. orval **generates** the
hooks (`useGetOrders`) alongside the operation functions and the `*.msw.ts`
handlers; nothing here hand-writes a hook.

**Trigger — a conjunction.** Run this step only when **both** hold:

- the **React marker** (#956) matches and the overlay applies — §3k.5's *Does
  the overlay apply?* check, decided once in Step 2; **and**
- the **§3k seeder exited 0** — the repo is a contract consumer — on this run's
  Step 2 `--plan` run, and §3k's machinery is on disk once §3k has run (this
  run's or an earlier one's), read the way §3k.5's variant table reads it.

React without a spec dependency, or a spec dependency without React, skips the
step entirely: there are no generated hooks to bind, and it is **not an error**
— no Step 5 item. Skip it too, **with** a Step 5 item naming what is missing,
when §3k's machinery is absent after all (§3k stopped or aborted its scaffold)
or §3k.5 did not end with the consumer+React pair on disk: the binding's example
test needs `src/test/msw-setup.ts` and the React test wiring.

**Plan (Step 2) and State D.** List the four files below, the
`@tanstack/react-query` install and the `src/main.tsx` edit (confirmed on its
own, below); on the idempotency caveat's path, list the skip and its reason
instead. In State D the binding is an **adoption gap** when the trigger holds,
every `orval.config.ts` target is `client: "react-query"`, and
`src/api/hooks.ts` is missing — offer it in the plan and complete it as a fresh
bootstrap would. §3k's own real seeder run does not have to happen in that run,
so neither does its activation: snapshot `package.json`, the lockfile and
`src/api/generated/` as §3k.5 snapshots its install, install
`@tanstack/react-query` when `package.json` lacks it, then
`npm ci && npm run generate` and commit its output with the binding; if either
fails, restore all three from that snapshot (never from `HEAD`), render nothing,
and record a Step 5 item quoting the failed command.

**The seeder's client mode — `--client react-query`, on both runs.** When the
React half of the trigger holds, both of §3k's seeder runs take the flag
(flags precede the repo path):

```bash
"<skill-base-dir>/scripts/seed-orval-targets.zsh" --plan --client react-query "<repo-path>"   # Step 2
"<skill-base-dir>/scripts/seed-orval-targets.zsh" --client react-query "<repo-path>"          # Step 3
```

It sets every target's `client:` to `"react-query"`, so orval also generates the
hooks, and the JSON summary echoes it as `"client"` — `null` when an existing
config is left untouched (the caveat below).
Passing the same flag to both runs is what keeps the presented plan and the
written config from disagreeing. The flag never changes the exit code, so the
plan run's exit is still the §3k verdict this step's trigger reads. **Only this
step passes it**: Angular and plain-TS consumers keep the seeder's default
`client: "fetch"`. The seeder stays framework-agnostic; the caller is what is
React-aware.

**Idempotency caveat — the flag only shapes a fresh seed.** §3k never clobbers
an existing `orval.config.ts` (stronger than idempotency rule 3), so
`--client react-query` changes nothing in an already-seeded repo, and the JSON
`"client"` is then `null`. Read the existing config's `client:` values: if any target is not `"react-query"`,
render **nothing** from this step — `hooks.ts` would re-export hooks generation
never produced — and record a Step 5 item saying exactly this: *flip `client:`
to `"react-query"` by hand in each target of `orval.config.ts`, run
`npm i @tanstack/react-query`, re-run `npm run generate`, then re-run
`/development:bootstrap` to add the binding.*
That re-run finds the State-D adoption gap above.

**Prerequisites — installed before anything is rendered.** Mirroring §3k's
`npm i -D orval msw`, the binding installs rather than ships a manifest:

```text
npm i @tanstack/react-query        # runtime: the binding itself
npm i -D @testing-library/react    # the component/hook test harness
```

Outside State D's adoption gap (above), this step installs neither. `@tanstack/react-query` is installed in
**§3k's activation**, beside `npm i -D orval msw` and before
`npm run generate`, and only when a `react-query` target needs it (§3k states
the rule), because a `react-query` client imports it and cannot compile without
it. On the idempotency caveat's path (above) with no `react-query` target nothing
imports it, so the install is skipped there and a failed install cannot abort
§3k's scaffold. Where it runs, a failed install is §3k's own activation failure:
§3k aborts its scaffold, and §3k.5 then finds the machinery absent and renders
the plain React pair — so no committed config names a discarded file.
`@testing-library/react` is §3k.5's install. Bootstrap still **writes no
`package.json` and scaffolds no app** — it only edits.

**Render the binding set.** None carries a `{{…}}` placeholder:

```bash
"<skill-base-dir>/scripts/render.zsh" \
  --templates "<skill-base-dir>/templates" --out "<staging-dir>" \
  --project-name "<name>" --default-branch "<branch>" \
  languages/javascript/react/src/api/hooks.ts \
  languages/javascript/react/src/api/index.ts \
  languages/javascript/react/src/api/hooks.test.tsx \
  languages/javascript/react/src/test/query-wrapper.tsx
```

- `react/src/api/hooks.ts` → `src/api/hooks.ts` — the binding module, **inside**
  the ACL: it **re-exports** the generated hooks (`export { useGetOrders } from
  "./generated/orders/orders";`) and adds one domain-mapped seam,
  `selectOrderSummaries`, passed as a query's `select`.
- `react/src/api/index.ts` → `src/api/index.ts` — the React ACL barrel,
  superseding §3k's (below).
- `react/src/api/hooks.test.tsx` → `src/api/hooks.test.tsx` — the green example
  test: a component calling the hook through the barrel, against §3k's MSW
  handlers.
- `react/src/test/query-wrapper.tsx` → `src/test/query-wrapper.tsx` — a
  test-only `QueryClientProvider` whose `QueryClient` sets `retry: false` (and
  no refetch on window focus), so an MSW error handler fails a test at once.

**Retarget the illustrative `orders` scaffold** in `hooks.ts` and
`hooks.test.tsx` exactly as §3k's adaptation step does for `client.ts` and
`msw-setup.ts`; re-export (and import in the test) the hook orval generated for
the operation `client.ts`'s seam calls, and keep `selectOrderSummaries` in step
with that seam. #727's ESLint boundary already exempts `src/api/**` and `src/test/**`, so no
config layer changes here.

**Layer ordering — `src/api/index.ts` joins the compose-don't-clobber list.**
§3d base javascript → §3k contract-consumer → §3k.5 React overlay → **this
step**. Beside `eslint.config.js` and `vitest.config.ts`, the React barrel is the
third file a React layer supersedes by **composition**: it keeps
`export * from "./client"` (§3k's ACL seam) and **adds**
`export * from "./hooks"` — never replaces it, and never imports from
`generated/`. Overwrite the on-disk `src/api/index.ts` without a prompt only
when it is §3k's barrel template byte for byte (its known predecessor); a file
already identical to the React barrel is idempotency rule 2. Anything else takes
**idempotency rule 3's diff prompt**; if it resolves to skip, keep the user's
barrel, **withhold `src/api/hooks.test.tsx`** (it imports the hook through the
barrel), and record a Step 5 item asking for `export * from "./hooks"` to be
added.

**The app-level provider — a §4c-class confirmed edit in `src/main.tsx`.** The
hooks need one `QueryClientProvider` above them. Vite owns `src/main.tsx`, so
this is an **edit**, never a render:

```tsx
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";

const queryClient = new QueryClient();
// …wrap the rendered tree:
//   <QueryClientProvider client={queryClient}><App /></QueryClientProvider>
```

- **Idempotent skip** when `src/main.tsx` already mounts a
  `QueryClientProvider`.
- **Confirm before editing**: show the diff and ask; the plan approval alone
  does not cover it.
- **Snapshot `src/main.tsx` first.** On a failed edit, a decline, no answer, or
  no `<App />` to wrap, restore the pre-edit snapshot and record a Step 5 TODO
  naming the provider to mount by hand. The rest of the binding stays — the
  example test brings its own provider.

**Why the hooks are re-exported, not wrapped — the deprecation pass
condition.** With `useDeprecatedOperations: true` and #707's input transformer
in `orval.config.ts`, an operation the spec marks `deprecated: true` renders a
`@deprecated` JSDoc on the generated hook itself. `hooks.ts` **re-exports** that
hook, so the symbol — and its JSDoc — survives into app code; a wrapper
function would swallow the warning into its own body. **Pass condition:** given
a spec with a `deprecated: true` operation, `npx eslint src` reports
`@typescript-eslint/no-deprecated` on the line in the component that calls
`useGetOrders()` — and with the bootstrapped pre-commit hook's
`--max-warnings=0`, that fails the commit. It is **executed under #1063**.

**One thing #1063 must confirm first.** #727's `src/api/client.ts` imports the
operation function (`getOrders`) directly, and orval's `react-query` client
emits it alongside the hook, so that ACL seam should still resolve. If it ever
does not, the fix is local to `client.ts` — route its seam through the hook's
query function — not to this step.

Verification here is **structural** (`tests/react-templates.bats`); really
rendering, installing, generating and running the tree — the example test green
with no backend, the deprecation warning at the call site — is the
render-and-build smoke check's job (#1063).

### 3k.7. Shell overlay (the default shape of a React repo — #1124)

The **SPA shell** of the MFE composition epic (#1122): the outer route table, the
application chrome, the seam through which auth, flags and theme reach remotes,
`/importmap.json` resolution, and the loader that mounts a matched page remote
through `mfe-contract/v1` (ARCHITECTURE.md, *The `mfe-contract/v1` contract*). A
plain SPA is a shell with zero remotes, so this one shape also covers the
small-app case.

**Trigger.** Run this step after §3k.6 when §3k.5's overlay applies (its *Does
the overlay apply?* check, decided once in Step 2). The shell is the **default**
shape of a React repo; a remote (#1125) is the exception. The shape is Shared
questions **Q7**, recommended — never asked as a separate prompt — by
`recommend-ui-shape.zsh`, run while assembling the plan with detect-stack's
`languages` and §3k.5's verdict (`applies`, `absent` or `skipped`):

```bash
"<skill-base-dir>/scripts/recommend-ui-shape.zsh" \
  --languages "<languages, comma-separated>" --react-overlay <applies|absent|skipped> "<repo>"
```

**Exit 0** puts its `plan_line` in the Step 2 plan, and approving the plan
approves the shell:

```text
React UI shape: shell (default) — reply `remote: page` or `remote: widget` to scaffold a remote instead (#1127)
```

**Exit 3** shows no line. Its `reason` is `no-javascript`, `no-browser-ui` or
`react-overlay-skipped` when there is no shape to choose; `shape-marker` when the
shape is already on disk, so that shape step's own State D line stands; and
`conflicting-markers` for §3k.9's both-markers refusal. **Exit 2** is a
malformed call: fix it and re-run, never read it as "no UI here".

A dropped line — only the user dropping Q7's plan line — skips the step entirely:
not an error, no Step 5 item. A
`remote: page` or `remote: widget` reply drops it too, with §3k.8's line, and
adds §3k.9's instead; §3k.9 also refuses a repo carrying both shape markers.
Exit 3 is not a dropped line and follows its per-reason rules above: no shape to
choose; a `shape-marker` repo's own State D adoption gap still applies; and
`conflicting-markers` is §3k.9's refusal, with its Step 5 item.

**Shape marker — `src/shell/loader.ts`.** That file marks a repo as a shell, and
the recommender's (#1127) *shape already determined by an existing marker* gate
reads it. In State
D the step is an **adoption gap** only when the marker is present and another
shell file is missing: offer the missing files in the plan. A React repo with no
`src/shell/loader.ts` is offered the shell in State D only through Q7's
recommendation, the family default, since nothing on disk tells a future remote
from a shell — and a repo carrying the remote marker, `src/remote/entry.tsx`, is
never offered it at all.

**Install first, render second.** Snapshot `package.json` and the lockfile, then
install the contract package, its scope being the owner part of the repository
slug, lowercased (the contract's scope-derivation rule):

```text
npm i -D @<scope>/mfe-contract
npm i oidc-client-ts                     # runtime: src/shell/auth.ts's OIDC client (#1326)
```

Skip the install when `package.json` already lists the package. **If it fails —
the package is not published until #1899 — restore both files from the snapshot,
render nothing, and record a Step 5 item naming `@<scope>/mfe-contract` and the
publishing story, #1899.** No marker lands, so a plain re-run offers the shell
again through Q7's plan line; the item says that approving it adds the shell
once #1899 has published `@<scope>/mfe-contract`. `oidc-client-ts` installs
only after the contract package is in place, so a failed contract install never
reaches it; it follows the same skip rule, and **if its install fails, restore both files from the snapshot,
render nothing, and record a Step 5 item naming `oidc-client-ts`** — the shell's
auth module cannot build without it.

**Render the shell set** into a staging directory, then write each file under
the idempotency rules:

```bash
"<skill-base-dir>/scripts/render.zsh" \
  --templates "<skill-base-dir>/templates/languages/javascript/react-shell" \
  --out "<staging-dir>" --project-slug "<owner/repo>" \
  src/shell/Shell.tsx src/shell/Chrome.tsx src/shell/routes.ts \
  src/shell/navigation.ts src/shell/import-map.ts src/shell/loader.ts \
  src/shell/context.ts src/shell/auth.ts src/shell/loader.test.ts \
  src/shell/auth.test.ts public/importmap.json public/auth-config.json
```

`--project-slug` sets `{{NPM_SCOPE}}`, the only placeholder the set carries, so
no `{{PLACEHOLDER}}` survives; a non-zero `render.zsh` exit takes the failed
install's branch above — restore both files, render nothing, record a Step 5
item — and the run carries on. On either failure the `src/main.tsx` edit below
is not offered. **Withhold `src/shell/loader.test.ts`** — drop it from the list —
unless §3k.5 ended with its setup module, `src/test/setup.ts`, on disk, and
record a Step 5 item naming it: the test needs that jsdom wiring.
`src/shell/auth.test.ts` needs the same wiring and is withheld, with its own Step
5 item, under the same rule. Record every
file this step writes under the `react_overlay` telemetry step key (*Keep the
run's facts as you go*). Each file lands at its own relpath — `src/shell/…` and
`public/importmap.json` (`{ "imports": {} }`, the local-development map; each
environment serves its own `/importmap.json`, #1128).
`public/auth-config.json` is the auth module's provider config, with the
issuer, client id, redirect path and scopes as empty placeholders and no secret
field. Each environment serves its own `/auth-config.json` behind the gateway
(#1128), and the shell refuses to sign in while a field is empty. When this step
ends with the template's placeholder `public/auth-config.json` on disk, whether
it was just written or skipped as identical, record a Step 5 item to set
`issuer`, `clientId`, `redirectPath` and `scope` for local development, and to
have each environment serve its own `/auth-config.json` behind the gateway
(#1128). Record no such item when the user kept their own differing file at
idempotency rule 3's diff prompt, or when a failed install or render left the
file unwritten.

**Layer ordering — composition, not clobbering.** §3d base javascript → §3k
contract-consumer → §3k.5 React overlay → §3k.6 React Query binding → **this
step**. The shell set shares no path with any earlier layer, so this step leaves
every file §3d, §3k, §3k.5 and §3k.6 rendered untouched. An on-disk shell file
that differs from its template takes **idempotency rule 3's diff prompt**, never
a blind overwrite.

**The one Vite-owned edit — a §4c-class confirmed edit of `src/main.tsx`.** It
wraps `<App />` in the shell, with the capabilities created once at module
scope:

```tsx
import { signIn } from "./shell/auth";
import { defaultCapabilities } from "./shell/context";
import { Shell } from "./shell/Shell";

const capabilities = defaultCapabilities();
signIn().catch((error: unknown) => console.error("sign-in failed:", error));
// …wrap the rendered tree:
//   <Shell capabilities={capabilities}><App /></Shell>
```

The `signIn()` call starts the page's sign-in at load (#1326): it completes the
provider's callback on the redirect path, and otherwise sends the top-level page
to the provider. Without it, nothing completes the callback.

- **Idempotent skip** when `src/main.tsx` already imports `Shell`. When it
  imports `Shell` but not `signIn` — a shell bootstrapped before #1326 — offer
  the `signIn` import and call as their own edit, under the same confirm,
  snapshot and restore rules below.
- **Confirm before editing**: show the diff and ask; the plan approval alone
  does not cover it.
- **Snapshot `src/main.tsx` first.** On a failed edit, a decline, no answer, or
  no `<App />` to wrap, restore the pre-edit snapshot and record a Step 5 TODO
  naming the lines that edit would have added, to add by hand.
- **It composes with §3k.6's `QueryClientProvider` edit in either order**: wrap
  whichever element currently renders `<App />`, so the provider and the shell
  nest without either edit undoing the other.

No other Vite-owned file is written — `index.html` included. The browser-level
`<script type="importmap">` for dependencies shared with remotes belongs to the
canvas (#1939).

Verification here is **structural** and type-checked (`tests/react-shell-templates.bats`:
the six framework-free modules pass `tsc --noEmit --strict`, `auth.ts` against a
type-only `oidc-client-ts` stand-in); running `src/shell/loader.test.ts` and
`src/shell/auth.test.ts` against a rendered tree is the render-and-build smoke
check's job (#1063).

### 3k.8. Canvas overlay (a widget canvas on the shell — #1939)

The **widget canvas** of the MFE composition epic (#1122): a responsive grid on
which the user adds, moves, resizes and removes widget instances, each mounted
through `mfe-contract/v1`'s widget context, with the layout kept through an
injectable store. It also owns the browser-level import map through which
concurrently mounted widgets share one React.

**Trigger.** Offer this step only when the shell's marker, `src/shell/loader.ts`,
is already on disk or §3k.7's plan line is kept. It is **opt-in** — most shells
host no widgets — so it is its own Step 2 yes/no plan question, defaulting to no:

```text
React canvas overlay: add the widget canvas to this shell? (default: no, #1939)
```

Anything but an explicit yes skips the step entirely — not an error, no Step 5
item. A repo carrying the remote marker, `src/remote/entry.tsx`, is never
offered it (§3k.9's both-markers refusal).

**Shape marker — `src/canvas/canvas.ts`.** In State D the step is an **adoption
gap** only when that marker is present and another canvas file is missing: offer
the missing files in the plan. A shell with no `src/canvas/canvas.ts` is never
offered the canvas in State D.

**The loader is the shell's.** Each slot runs `src/shell/loader.ts`'s ordered
procedure, whose context type is slot-agnostic (`RemoteContext`, a page or a
widget context). A shell rendered before #1939 types it as a page context only,
so the canvas does not type-check against it: when the on-disk
`src/shell/loader.ts` differs from the `react-shell/` template, re-render it with
§3k.7's `render.zsh` command and take **idempotency rule 3's diff prompt** — the
one shell file this step may change. Settle that prompt before any canvas file
is written: a declined loader diff writes no canvas file and takes the
render-failure branch below.

**Render the canvas set** into a staging directory, then write each file under
the idempotency rules:

```bash
"<skill-base-dir>/scripts/render.zsh" \
  --templates "<skill-base-dir>/templates/languages/javascript/react-canvas" \
  --out "<staging-dir>" --project-slug "<owner/repo>" \
  src/canvas/WidgetCanvas.tsx src/canvas/canvas.ts src/canvas/store.ts \
  src/canvas/validate.ts src/canvas/widgets.ts src/canvas/canvas.test.ts \
  src/canvas/shared/react.ts src/canvas/shared/react-jsx-runtime.ts \
  src/canvas/shared/react-dom.ts src/canvas/shared/react-dom-client.ts \
  vite.shared.config.ts
```

The component lives in `WidgetCanvas.tsx`, never `Canvas.tsx`: beside the
`canvas.ts` marker the two names differ only in case, and on a case-insensitive
filesystem — macOS's default — `./Canvas` would resolve to the marker.
`--project-slug` sets `{{NPM_SCOPE}}` and `{{PROJECT_SLUG}}` — the store's
localStorage key is `<owner/repo>:canvas:v1` — so no `{{PLACEHOLDER}}` survives;
a non-zero `render.zsh` exit — or no `src/shell/loader.ts` on disk after §3k.7 —
renders nothing, records a Step 5 item, and the run carries on without the edits
below. **Withhold `src/canvas/canvas.test.ts`**
unless `src/test/setup.ts` is on disk, exactly as §3k.7 withholds
`src/shell/loader.test.ts`, and record a Step 5 item naming it. The canvas needs
no install of its own: the contract package is §3k.7's, and React is the app's.
Record every file this step writes under the `react_overlay` telemetry step key
(*Keep the run's facts as you go*).

**Layer ordering — composition, not clobbering.** §3d → §3k → §3k.5 → §3k.6 →
§3k.7 → **this step**, which shares no path with an earlier layer. It leaves
every file those layers wrote byte-identical, except the three confirmed edits
and the `.gitignore` line below, and the `src/shell/loader.ts` update above. An on-disk canvas
file that differs from its template takes **idempotency rule 3's diff prompt**,
never a blind overwrite.

**The shared-dependency import map — three §4c-class confirmed edits.**
`vite.shared.config.ts` builds `react`, `react/jsx-runtime`, `react-dom` and
`react-dom/client` as ES modules into the gitignored `public/shared/`, so the
dev server and the production build serve the same `/shared/<name>.js` paths and
the shared modules' version is the shell image's own — one pin. Append the
`public/shared/` line to `.gitignore` unless that line is already there; the plan
approval covers it. Each edit below
is **confirmed before it is made** (show the diff and ask; the plan approval
alone does not cover it), and on a failed edit, a decline or no answer the file
is **restored from its pre-edit snapshot** and a Step 5 TODO names the edit to
make by hand:

- **`package.json`** — add a `build:shared` script,
  `vite build -c vite.shared.config.ts`, chained from `predev` and `prebuild`
  (each added when absent, or run as `npm run build:shared` ahead of the existing
  command, joined by `&&`). Skipped
  when `build:shared` already exists.
- **`index.html`** — insert one inline `<script type="importmap">` before the
  first `<script type="module">`, mapping `react` → `/shared/react.js`,
  `react/jsx-runtime` → `/shared/react-jsx-runtime.js`, `react-dom` →
  `/shared/react-dom.js` and `react-dom/client` → `/shared/react-dom-client.js`.
  Skipped only when an existing import map already maps all four. When an
  import map exists but lacks some of them, add the missing entries to that same
  map instead — still a confirmed edit, and never a second import map.
- **`src/main.tsx`** — extend the shell's capabilities with the store and render
  the canvas beside `<App />` inside `<Shell>`:

  ```tsx
  import { Canvas } from "./canvas/WidgetCanvas";
  import { withCanvasStore } from "./canvas/store";

  const capabilities = withCanvasStore(defaultCapabilities());
  // …inside the shell:
  //   <Shell capabilities={capabilities}><App /><Canvas capabilities={capabilities} /></Shell>
  ```

  Skipped when `src/main.tsx` already imports `Canvas`. It composes with
  §3k.6's `QueryClientProvider` edit in either order and goes inside §3k.7's
  `<Shell>`: when `src/main.tsx` renders no `<Shell>` (that edit declined or
  failed), this edit is not offered and its Step 5 TODO is recorded.

Verification here is **structural** and type-checked
(`tests/react-canvas-templates.bats`: `canvas.ts`, `store.ts`, `validate.ts` and
`widgets.ts` pass `tsc --noEmit --strict`); running `src/canvas/canvas.test.ts`
against a rendered tree is the render-and-build smoke check's job (#1063).

### 3k.9. Remote overlay (a page or widget micro-frontend — #1125)

A **remote** of the MFE composition epic (#1122): the independently deployable
unit, a React app whose entry module exports `mfe-contract/v1`'s `MfeModule`
(ARCHITECTURE.md, *The `mfe-contract/v1` contract*) and builds to
content-hashed assets behind one stable entry path. A **page** remote owns a
route subtree beneath the `basePath` the shell delegates; a **widget** remote
owns no route, reads its config and grid size from the context, and is hosted by
§3k.8's canvas. One repo is one shape.

**Trigger.** Run this step after §3k.6 when §3k.5's overlay applies (its *Does
the overlay apply?* check) **and** either the user replied `remote: page` or
`remote: widget` to Q7's Step 2 plan line (§3k.7), or — in State D —
`src/remote/entry.tsx` is on disk and another file of its shape is missing (the
adoption gap below). The reply names the remote's kind, page or widget, and that
kind is the shape this step renders. **Choosing a remote drops the §3k.7 and §3k.8 plan lines** and adds
this step's, naming the shape:

```text
React remote overlay: <page|widget> (#1125)
```

With neither a `remote:` reply nor that adoption gap this step does not run —
not an error, no Step 5 item.

**Shape markers — `src/remote/entry.tsx` and `src/remote/manifest.ts`.**
`src/remote/entry.tsx` marks a repo as a remote, and `src/remote/manifest.ts`
additionally marks the widget shape; `recommend-ui-shape.zsh`'s `shape-marker`
gate (#1127) reads them. In State D the step is an **adoption gap**
only when the remote marker is present and another file of its shape is
missing: offer the missing files in the plan, the shape read from the widget
marker's presence. A repo with no `src/remote/entry.tsx` is never offered a
remote in State D, and a repo carrying it is never offered the shell.

**Both markers — refuse.** A repo carrying both `src/shell/loader.ts` and
`src/remote/entry.tsx` renders neither overlay — not §3k.7's shell, not §3k.8's
canvas, not this step's remote — and records a Step 5 item naming both files and
the conflict: one repo is one shape, and only a human can say which file is the
mistake. Step 2 checks this before any of the three plan lines is shown, and
refuses a `remote:` reply on a repo carrying `src/shell/loader.ts` the same way.

**Install first, render second.** Snapshot `package.json` and the lockfile, then
install the contract package exactly as §3k.7 does, its scope being the owner
part of the repository slug, lowercased (the contract's scope-derivation rule):

```text
npm i -D @<scope>/mfe-contract
```

Skip the install when `package.json` already lists the package. **If it fails —
the package is not published until #1899 — restore both files from the snapshot,
render nothing, and record a Step 5 item naming `@<scope>/mfe-contract` and the
publishing story, #1899.** No marker lands, so a plain re-run shows Q7's plan
line again; the item says that once #1899 has published `@<scope>/mfe-contract`,
replying `remote: page` or `remote: widget` to it renders the remote, while
approving that plan unchanged scaffolds the shell instead.

**Render the chosen shape's set** into a staging directory, then write each file
under the idempotency rules. A page remote:

```bash
"<skill-base-dir>/scripts/render.zsh" \
  --templates "<skill-base-dir>/templates/languages/javascript/react-remote/page" \
  --out "<staging-dir>" --project-slug "<owner/repo>" \
  src/remote/entry.tsx src/remote/router.ts src/remote/entry.test.ts \
  vite.remote.config.ts
```

A widget remote:

```bash
"<skill-base-dir>/scripts/render.zsh" \
  --templates "<skill-base-dir>/templates/languages/javascript/react-remote/widget" \
  --out "<staging-dir>" --project-slug "<owner/repo>" \
  src/remote/entry.tsx src/remote/manifest.ts src/remote/entry.test.ts \
  vite.remote.config.ts
```

`--project-slug` sets `{{NPM_SCOPE}}` and `{{PROJECT_SLUG}}` — the widget
manifest's `id` is `<owner/repo>` — so no `{{PLACEHOLDER}}` survives; a non-zero
`render.zsh` exit takes the failed install's branch above — restore both files,
render nothing, record a Step 5 item — and the run carries on. On either failure
the `build:remote` edit below is not offered. **Withhold `src/remote/entry.test.ts`** unless `src/test/setup.ts` is on
disk, exactly as §3k.7 withholds `src/shell/loader.test.ts`, and record a Step 5
item naming it. Record every file this step writes under the `react_overlay`
telemetry step key (*Keep the run's facts as you go*).

**Layer ordering — composition, not clobbering.** §3d → §3k → §3k.5 → §3k.6 →
**this step**; §3k.7 and §3k.8 do not run in a remote. The remote set shares no
path with an earlier layer, so this step leaves every file §3d, §3k, §3k.5 and
§3k.6 rendered byte-identical. An on-disk remote file that differs from its
template takes **idempotency rule 3's diff prompt**, never a blind overwrite.

**The one Vite-owned edit — a §4c-class confirmed edit of `package.json`.** It
adds a `build:remote` script, `vite build -c vite.remote.config.ts`, which
builds `src/remote/entry.tsx` to the unhashed `dist/remote.js` the gateway serves
and every other chunk and asset under `dist/assets/` with a content hash in its
name. The widget build keeps `react`, `react/jsx-runtime`, `react-dom` and
`react-dom/client` external, for §3k.8's import map to resolve; the page build
bundles its own React, since the shell mounts one page remote at a time.

- **Idempotent skip** when `package.json` already has a `build:remote` script.
- **Confirm before editing**: show the diff and ask; the plan approval alone
  does not cover it.
- **Snapshot `package.json` first.** On a failed edit, a decline or no answer,
  restore the pre-edit snapshot and record a Step 5 TODO naming the
  `build:remote` script to add by hand.

No other Vite-owned file is written — `vite.config.ts`, `index.html` and
`src/main.tsx` stay the app's own, so the remote still runs as a standalone dev
app. The container that serves `dist/` is #1062's.

Verification here is **structural** and type-checked
(`tests/react-remote-templates.bats`: `router.ts` and `manifest.ts` pass
`tsc --noEmit --strict`); running `src/remote/entry.test.ts` against a rendered
tree is the render-and-build smoke check's job (#1063).

### 3k.10. MFE conformance (a remote's contract check — #1126)

The **conformance check** of the MFE composition epic (#1122): a standalone
checker and a path-conditional workflow that prove a remote conforms to
`mfe-contract/v1` (ARCHITECTURE.md, *The `mfe-contract/v1` contract*). The
contract is types-only, so the compiler checks a remote against the contract but
nothing checks it against the shell's major. This step closes that gap per
remote repo, the same way `check-ops-conformance.zsh` proves a service's ops
surface.

**Trigger.** Run this step after §3k.9, and only for a repo carrying the remote
marker, `src/remote/entry.tsx` — on disk already or rendered by §3k.9 in this
run. A shell exports nothing to check, so a repo without the marker gets
nothing, and a repo carrying both markers was already refused by §3k.9. **When
§3k.9 rendered nothing because `@<scope>/mfe-contract` could not be installed
(#1899), this step renders nothing either** — no marker landed, and `npm ci`
could not resolve the package — and records no Step 5 item of its own beyond
§3k.9's. In State D the step is an **adoption gap** when the remote marker is
present and a conformance file is missing: offer the missing files in the plan.

**Render the conformance set** into a staging directory, then write each file
under the idempotency rules:

```bash
"<skill-base-dir>/scripts/render.zsh" \
  --templates "<skill-base-dir>/templates/languages/javascript/mfe-conformance" \
  --out "<staging-dir>" --default-branch "<branch>" \
  scripts/check-mfe-conformance.zsh .github/workflows/mfe-conformance.yml.tmpl
```

**Render the workflow only when `package.json` has a `build:remote` script**
(§3k.9's confirmed edit was made, or skipped as already present); otherwise
render only the checker and record a Step 5 TODO naming the `build:remote`
script, since the workflow runs it.
`--default-branch` sets `{{DEFAULT_BRANCH}}`, the only placeholder the set
carries, so no `{{PLACEHOLDER}}` survives; the checker is copied verbatim. A
non-zero `render.zsh` exit renders nothing, records a Step 5 item, and the run
carries on. Record every file this step writes under the `react_overlay`
telemetry step key (*Keep the run's facts as you go*).

- `scripts/check-mfe-conformance.zsh` — the **checker**:
  `--entry <dist/remote.js> --package <package.json> --shell-major <n>
  [--base-url <url>] [--timeout <seconds>]`. It evaluates the built entry under
  node and requires `mount` (2 parameters) and `unmount` (1) — `Function.length`,
  which a default value or a rest parameter lowers, so an entry must declare
  `mount(el, ctx)` and `unmount(el)` as plain parameters; it requires the
  declared `@*/mfe-contract` range to resolve to exactly one major, equal to
  `--shell-major`; a widget (`src/remote/manifest.ts` beside the package) must
  also export `manifest`, whose `contractMajor` equals both. With `--base-url`
  it also fetches `<base-url>/remote.js` and requires 200, a JavaScript content
  type and a body byte-identical to `--entry`. `--timeout` (default 10) bounds
  both the entry's evaluation and that fetch, so an entry that never finishes
  evaluating fails rather than hangs. Exit 0 when the remote conforms,
  1 when it does not (every failure an `::error::` line naming its check), 2
  for a usage or tooling error.
- `.github/workflows/mfe-conformance.yml` — runs on `pull_request` to the
  default branch for `src/remote/**`, `vite.remote.config.ts`, `package.json`,
  `package-lock.json`, `Dockerfile`, the checker and itself, plus
  `workflow_dispatch`, and is **never a required context**. It runs `npm ci`,
  `npm run build:remote` (§3k.9's script), then the checker with
  `--shell-major ${{ vars.MFE_SHELL_MAJOR || '1' }}` — a repository variable,
  defaulting to 1, the contract's only major today.

**The served check — a root `Dockerfile` only.** The workflow builds and starts
the container and passes `--base-url` **only when the repo has a root
`Dockerfile`**; without one it runs the static checks alone. Key this on a
`Dockerfile` at the repo root, not on `has_dockerfile`, exactly as the
`ops-conformance` workflow does. When the repo has no root `Dockerfile` at
bootstrap time, record a Step 5 TODO: *wire the served check once the
static-asset container (#1062) exists* — adding the `Dockerfile` later turns it
on with no workflow edit.

**Layer ordering — composition, not clobbering.** §3d → §3k → §3k.5 → §3k.6 →
§3k.9 → **this step**, which shares no path with an earlier layer and edits no
Vite-owned file. An on-disk conformance file that differs from its template
takes **idempotency rule 3's diff prompt**, never a blind overwrite.

Verification here is behavioural (`tests/check-mfe-conformance.bats`: real
`node` against small ES-module fixtures, a stubbed `curl`, and a negative case per
check); running the workflow against a rendered, built remote is the
render-and-build smoke check's job (#1063).

### 3l. Infrastructure-as-code repos (no application language) — #1154

Applies when exactly one of `is_kubernetes` and `is_opentofu` is `true`, **the resolved language set is empty**,
and `.maintenance.yml` records no other `primary:` — resolved meaning *after*
Q4, so a repo whose languages the detector missed and the user named in Q4 is a
language repo, not this path. The user confirmed "none — this is a GitOps/IaC
repo".

**The IaC topic table (#1162).** The marker that fired names the repo's **IaC
topic**, and the topic decides everything this path renders and passes. The
text below names the kubernetes row wherever it names a file, a flag or a
primary; on an OpenTofu repo read the opentofu row's value in its place.

| | kubernetes | opentofu |
| --- | --- | --- |
| Marker | `is_kubernetes` (or the Q4 empty-repo confirmation) | `is_opentofu` |
| `primary:` written | `kubernetes` | `opentofu` |
| `--iac-only` | `kubernetes` | `opentofu` |
| Template tree | `templates/iac/` | `templates/opentofu/` |
| Workflow | `.github/workflows/kubernetes-ci.yml` | `.github/workflows/opentofu-ci.yml` |
| Gate script | `scripts/k8s-gate.zsh` | `scripts/tofu-gate.zsh` |
| Policies (the consumer's, never created) | `policies/kyverno/` | `policies/conftest/hcl/` and `policies/conftest/plan/` |

**Pass the topic to the idempotency reviewer.** `bootstrap-idempotency-reviewer`'s
IaC rules name only the kubernetes row (making the agent itself topic-aware is
[#2426](https://github.com/timo-jakob/timos-claude-code-plugins/issues/2426)), and
this reading rule does not reach it. So every dispatch of it on this path states
the topic in its prompt. On the OpenTofu path the prompt says the topic is
`opentofu` and that the reviewer reads its kubernetes-tree rules with the opentofu
row: `iac/` → `opentofu/`, `kubernetes-ci.yml` → `opentofu-ci.yml`,
`scripts/k8s-gate.zsh` → `scripts/tofu-gate.zsh`. Its `Makefile` merge then adds
`zsh scripts/tofu-gate.zsh` to the `lint` recipe, and a file marked
`rendered from opentofu/` counts as plugin-owned.

**The dual-marker repo halts.** Both markers `true` with an empty language set
takes neither row: both workflows report a context named `gate`, and resolving
that is [#1394](https://github.com/timo-jakob/timos-claude-code-plugins/issues/1394)'s.
Q4 stops the run with that pointer, and `detect-stack.sh` proposes neither tree.

**The confirmed empty repo — the one exception to the marker (Q4).** This path
also applies when both markers are `false` but the user answered Q4 "none" and
then confirmed Q4's empty-repo question, provided `.maintenance.yml` records no
other `primary:` — a recorded one takes the conflict branch below, and the
confirmation is never granted over it. `detect-stack.sh` is unchanged and knows
nothing of the confirmation: it still reports `is_kubernetes: false`, so it
proposes none of this path's artifacts. On a confirmed repo **the skill renders
the IaC set itself** — the gate artifacts under *What this path emits* below —
and **leaves out every row of the not-emitted table below** — on a marker-less
repo `detect-stack.sh` holds none of them out, so `quality-*.yml`, `codeql.yml`,
`.pre-commit-config.yaml`, `scripts/check-no-cluster-deploy.zsh` and
`.github/workflows/no-cluster-deploy.yml` can all reach `missing_artifacts`
(State D step 4). The confirmation grants nothing beyond
this run — a recorded `primary: kubernetes` still never grants the path (#1193) —
so **until a marker exists, every re-run asks Q4 and the confirmation again**.

`detect-stack.sh` applies the same condition **internally**, on the pre-Q4
signal: the marker, no *detected* language, and the **same** recorded-primary
veto — only *detected* vs *resolved* differs. It is what puts `.github/workflows/kubernetes-ci.yml` in the candidate set
and holds the language-app artifacts out of `missing_artifacts`. There is **no
`iac_only` key in its JSON** (it is a private shell variable), so resolve the
condition yourself from `is_kubernetes` and `is_opentofu` (exactly one `true`)
plus the resolved language set. And it
is a heuristic, not this condition: Q4 has not run when it is computed, so
always confirm with Q4 before acting on it (Step 1's State-D branch and Step 4b
both re-resolve it for exactly this reason).

**A detected language takes the repo off this path, whatever `.maintenance.yml`
records.** A recorded `primary: kubernetes` does not override a detected
language: the **mixed repo** — the kubernetes marker plus a stray tooling
language (a `husky` `package.json`, a `pyproject.toml` for lint helpers) — is
[#1193](https://github.com/timo-jakob/timos-claude-code-plugins/issues/1193),
not this slice. Admitting one would make every *detection-keyed* decision in
this skill fire for a pipeline this path never generates — `{{APPROVER_LANG}}`
resolving an Approver for it, §3g/§3h/§3f rendering an acceptance stage and
how-to stubs off an interface derived from it, the per-language edit steps
offering to edit its build files — and `review-dispatch.zsh` cannot route such a
repo to the manifest panel at all. That is one coherent slice of work, not a
qualifier, which is why it is filed rather than partially handled here.

A recorded primary still settles the question in the **negative** direction: any
*other* value (a language, `claude-plugin`, the other IaC topic) means not this path, whatever the
marker says. **Surface that conflict rather than resolving it silently** — if
the repo looks like a GitOps repo but records another primary, say so and ask
the user whether to change the record; never let Q4's "none" answer overwrite a
recorded primary on its own. **Both answers have a defined outcome:**

- **They agree to change it** → rewrite `.maintenance.yml`'s `primary:` to the
  topic whose marker fired (`kubernetes` or `opentofu`, per the IaC topic table)
  and proceed on this path. The conflict is resolved, so the
  "never on the conflict path" restriction below no longer applies to this run.
- **They decline, or do not answer** → the recorded value stands, so this is
  not the IaC path: never emit the topic's workflow or pass `--iac-only <topic>`
  (`kubernetes` or `opentofu`). But do
  not simply "take that primary's path" either — this branch is only reachable
  with an **empty** resolved language set, so for a recorded *language* primary
  (or the other IaC topic, whose marker did not fire)
  there is no language path to fall back to: §3b/§3c key on the toolchain with
  no language condition, so continuing would render a `quality-*.yml` whose
  analyser job needs a `test-and-coverage` job the stripped `LINUX_TESTS`
  block never produced — a workflow GitHub refuses to run. **Stop and ask** the
  user to either change the record or name the language the repo will hold (the
  same halt Q4 takes for "none" with both markers `false`). The one exception
  is a recorded `primary: claude-plugin`, which needs no language — continue on
  the plugin-repo path. (A recorded `primary: composition` never reaches this
  branch: Step 1's composition guard stops the run first.) Say which outcome
  you took in the report.

**On this path** — and only here, never on the conflict path just described —
emit `templates/iac/.github/workflows/kubernetes-ci.yml.tmpl` as
`.github/workflows/kubernetes-ci.yml`, `templates/iac/scripts/k8s-gate.zsh.tmpl` as
`scripts/k8s-gate.zsh`, `templates/iac/hooks/pre-push.tmpl` as `hooks/pre-push`
and `templates/iac/Makefile.tmpl` as `Makefile`, and write `primary: kubernetes` into
`.maintenance.yml` (branch (2) of the `{{PRIMARY}}` table in Step 3 above). On
the OpenTofu path emit `templates/opentofu/.github/workflows/opentofu-ci.yml.tmpl`
as `.github/workflows/opentofu-ci.yml`, `templates/opentofu/scripts/tofu-gate.zsh.tmpl`
as `scripts/tofu-gate.zsh`, `templates/opentofu/hooks/pre-push.tmpl` as
`hooks/pre-push` and `templates/opentofu/Makefile.tmpl` as `Makefile`, write
`primary: opentofu`, and render with `--primary opentofu` — never one file of
the other tree. This path
records `approval:` too (#1684) — it opens PRs like any other: resolve it with
`resolve-approval.zsh --kind iac` (*Resolve the approval model*), whose default here
is `human`, and record it through `render.zsh --approval` or `--record` as that
section says.

Do **not** require an application language before bootstrapping. A repo of
charts and manifests has plenty to validate — rendering always produces
something to check, which is why this works before the first service exists.
It is also why the gate's first stage is `render`: every stage after it
consumes the **rendered** artifact, not the templates, so a chart that lints
clean but renders an invalid manifest fails.

The template carries one `{{UPPERCASE}}` placeholder, `{{GATE_COMMAND}}` (#1604) —
render it with `render.zsh --gate-command` resolved per the Step 3 placeholder
table, never as a static copy.

**One requirable check — `gate`.** `kubernetes-ci.yml` is a single job, `gate`,
that runs the repo's gate command (`make lint` unless `.maintenance.yml` records
another), which runs `scripts/k8s-gate.zsh`'s six stages — render, schema, lint,
policy, config-scan, argocd. `hooks/pre-push` runs the same command locally.
Producing a check a repo can *require* is the whole point of this path: branch
protection on a GitOps repo could previously demand a review but nothing that
builds. On the OpenTofu path `opentofu-ci.yml` is the same single `gate` job,
and the command runs `scripts/tofu-gate.zsh`'s seven stages — fmt, validate,
lint, config-scan, state-encryption (report-only), policy and plan-policy. The
last needs cloud and state credentials, so it is **opt-in and off**: it runs
only when `.maintenance.yml` records `opentofu_plan_policy: true`, which the
hook and CI both read. Bootstrap never writes that key.

**Local tools are Homebrew-current; CI and the harness run the pins.** Step 4.5's
preflight installs the gate's tools with `brew install`, which cannot pin a
version, so a developer's `make lint` runs whatever Homebrew ships today, while
`kubernetes-ci.yml` and the plugin's fixture harness run the pinned versions.

**The language set is empty, so every language-conditioned section is inert
here by construction** — the §3d toolchain fragments, the Python `pytest-cov` recommendation, the Java
build-system gate, and Step 4c all key on a detected language, and this path has
none. That equivalence is exactly what the mixed repo would break, which is why
[#1193](https://github.com/timo-jakob/timos-claude-code-plugins/issues/1193)
owns it: admitting a stray language turns each of those from inert into a
misfire, and closing them needs the rule stated once across every consumer
rather than a note per site.

**What this path emits, exactly** — an enumeration, not a rule to apply. The
§3a common artifacts **minus the rows in the table below**, plus the gate
artifacts — `.github/workflows/kubernetes-ci.yml`, `scripts/k8s-gate.zsh`,
`hooks/pre-push` and `Makefile` — plus the §3h
end-user docs machinery (a GitOps repo has users and runbooks like any other,
and §3h's set is language-neutral — its `surface: none` shape is exactly this
case). From §3b/§3c it emits **only** the language-agnostic supply-chain pieces
(`scorecard.yml` on the public path, rendered from
`public/.github/workflows/scorecard.yml.tmpl` directly — never through §3b's
selector, which needs a toolchain this path never resolves). It does **not** emit any of:

| Not emitted | Why |
| --- | --- |
| `quality-public.yml` / `quality-private.yml` (+ their `-noop` variants) | Their `sonarcloud` job declares `needs: test-and-coverage`, which only exists inside the stripped `LINUX_TESTS` block — rendering one on a zero-language repo produces a workflow GitHub refuses to run |
| `codeql.yml` **and `codeql-noop.yml`** | CodeQL has no language to analyse; the `-noop` companion exists to mirror `analyze (<lang>)` contexts that do not exist here, and its `{{CODEQL_LANGUAGES}}` placeholder cannot resolve on a zero-language repo, so `render.zsh`'s leftover check would hard-fail the render |
| `sonar-project.properties`, `.snyk` | No Sonar analysis and no dependency manifest to scan |
| `.maintenance.yml`'s `tools:` block, and the Q3a question that resolves it (#1651) | A toolchain declaration names the quality workflows' tools, and this path renders none of them. Pass `--primary kubernetes` and no toolchain flags — `render.zsh` strips the `TOOLCHAIN` block — and never run *Resolve the toolchain* or its `--record` here |
| `infra/sonarqube/**`, `infra/github-runner/README.md` (private path) | Scaffolding for a Sonar scan and a self-hosted runner this path never generates or uses |
| the §3d per-language fragments (`.nvmrc`, `eslint.config.js`, `ruff.toml`, `release.yml`, the `gitignore` fragments …) | There is no detected language to configure — the set is keyed on one, so it is inert here rather than suppressed. `detect-stack.sh` holds the fragments out of `missing_artifacts` on the same condition, so a State-D gap-fill cannot re-create them |
| `.pre-commit-config.yaml` — the whole file, not only its per-language hook blocks | This path's local hook is the version-controlled `hooks/pre-push`, which runs the same gate command CI's `gate` job runs; the file's CI backstop lives in `quality-*.yml`, which this path does not emit either. `detect-stack.sh` holds it out of `missing_artifacts` on this path (§3a) |
| `scripts/check-no-cluster-deploy.zsh` **and `.github/workflows/no-cluster-deploy.yml`** (#1206) | The gate exists to keep an APPLICATION repo out of the cluster; an infrastructure repo is the one place a cluster write belongs, so requiring it here would fail the repo for doing its job. `detect-stack.sh` holds **both** halves out of `missing_artifacts` on this path — never one without the other, since the workflow runs the script — and `branch-protection.sh --iac-only kubernetes` never adds the context |
| `SETUP.md`'s §3h section and its §1/§6 pre-commit steps, **and the `no-cluster-deploy` bullets in `CLAUDE.md` and `CONTRIBUTING.md`** (the direct-to-cluster rule) | All three scaffolds ARE emitted here, but each describes an installed, required gate this path does not install — and `CLAUDE.md`'s bullet actively tells the repo's agent never to write to a cluster, which is what a GitOps repo exists to do. Drop all three (`SETUP.md` §3h plus the `(§3h)` cross-reference in its §4 bullet; `CLAUDE.md`'s and `CONTRIBUTING.md`'s CI bullets) — and SETUP.md's §1 `pre-commit` install lines, its §1 cross-language `gitleaks`/`semgrep` installs, its §6 all-files `pre-commit` step and its §6 SonarCloud/Snyk first-run note with them, since this path emits neither a pre-commit config nor a quality workflow — or replace each with a one-line pointer to the required `gate` check and its local command, `make lint`. `SETUP.md` §3h opens with an IaC courtesy blockquote, but that is for an app repo's reader — it is not a substitute for removing the section here, and it does not exist in the other two |

**The final report names** the gate command (the resolved `{{GATE_COMMAND}}`,
`make lint` unless one is recorded), the single required `gate` context — or,
when `branch-protection.sh --iac-only kubernetes` exited 1 (whatever its message)
or fell back on a
403, that no rule was applied and `gate` is **not yet** required, quoting the
script's message as the Step 5 item — and
every artifact above that was skipped and why, on a confirmed empty repo too. An
explicit omission beats a silent one. Unless Step 4a's `install-iac-hooks.zsh`
ran and exited 0, it also says the
pre-push hook is **not wired** and names `make hooks` as the remedy — or, after a
declined `Makefile` merge, merging the topic tree's `Makefile.tmpl` `lint` and `hooks`
targets first. When Step 4a found the hook already wired, it says instead that the
hook is wired and rejects pushes until the gate command passes.

**Branch protection still runs — with the IaC context set.** Call Step 4b's
`branch-protection.sh` with `--iac-only kubernetes` and neither toolchain flag
(`--static-analysis`, `--vulnerabilities`). That swaps the language-app
contexts (`test-and-coverage`, `semgrep`, `pre-commit`, `no-cluster-deploy`,
plus the toolchain-specific Sonar/Trivy/CodeQL and the image contexts) for the single
`gate` context above — required contexts no workflow reports would
pin every PR on a permanent `expected` state — while everything else the script
applies is unchanged and still needed here: PR-required, linear history, no
force-push or deletion, and the repo-level `allow_auto_merge` /
`delete_branch_on_merge` settings **Step 4e's auto-merge arming depends on**.
Never skip the script on this path; skipping it would leave the default branch
unprotected and put every IaC bootstrap into Step 4e's *arming failed* branch.
**And do not let Step 4.5 undo it**: no Step 4.5 step calls
`branch-protection.sh` (#1769), and on this path Step 4.5 runs none of its
per-tool scripts either — see its IaC branch. A later standalone run of
`branch-protection.sh` without `--iac-only` would replace this rule with the
language-app contexts, so never run it that way here.

When the resolved language set is non-empty — detected, or declared in Q4 —
the repo is not on this path, **whatever `.maintenance.yml` records** (the
record vetoes, never grants — #1193). **Which of two things you do depends on whether
`kubernetes-ci.yml` is already on disk.** If it is **not**: bootstrap that
language normally and do not emit this template, write `primary: kubernetes`, or
pass `--iac-only kubernetes` — a mixed repo is a later slice, and
the language's own CI already gates its build. This slice covers the
no-language case only.

**Known limitation — a repo that outgrows this slice.** If `kubernetes-ci.yml`
is already present *and* application code has since appeared, re-running
bootstrap takes the language path throughout — **whatever `.maintenance.yml`
records**, since the record vetoes but never grants (#1193). Restated here
because this paragraph is a cross-reference target and is read standalone.
`branch-protection.sh --iac-only
false` then replaces the live `gate` context with the language-app set, which
will sit at `expected` until that language's workflow first reports. That is the
mixed repo the scope note above excludes, and this slice does **not** special-case
it — a rule spanning Step 4b, Step 4.5 and State D for an explicitly
out-of-scope shape would be more contradiction surface than protection. Say so in
the report when you meet one, and treat mixed-repo support as the later slice it
is.

Do not create `policies/kyverno/`. Policies are the consumer's; the workflow
skips cleanly when no `policies/kyverno/**/*.{yaml,yml}` file matches — the
glob is the contract, not the directory's existence. Once policies **are**
declared the step enforces them: violations fail it, and so does a policy set
the pinned Kyverno CLI cannot evaluate, because a green check over unenforced
policies is the one outcome the charter forbids.

On the OpenTofu path do not create `policies/conftest/` or either subtree. The
gate's `policy` stage reads only `policies/conftest/hcl/` and notices-and-passes
when it holds no `.rego`; `plan-policy` reads only `policies/conftest/plan/`.
A `.rego` under `policies/conftest/` in neither subtree fails `policy`.

### Idempotency rules (apply for every file write)

For each target file path:

1. If file does not exist → write the template as-is.
2. If file exists and content matches the template → skip silently.
3. If file exists and differs → show the user a diff, ask: overwrite, skip, or
   merge manually. Default to **skip** if the user does not answer clearly.
4. Never delete files the user has.

### 3m. Composition repos (a constellation's deployment repo) — #1745

A composition repo is one small repo per constellation: it holds no application
code, pins its members' **published images** in `.claude-workspace.yaml`
(`claude-workspace/v1`, ARCHITECTURE.md) and owns their promotion. The
`development-composition` plugin owns the skeleton; this path runs that
plugin's scaffold in place of the rest of Step 3.

**Entry is the user's request, never detection.** `detect-stack.sh` reports
`is_composition` (#1747) for maintenance's sake, but take this path only when
the user asks for a composition repo — `is_composition: true` on a re-run is the
repo this path already scaffolded, not a reason to enter it. Still run Step 1's detection, and when it reports any
language, `is_kubernetes: true` or `is_opentofu: true`, **stop the run** — do not
fall back to the language or §3l path — and report what was detected: a
composition repo holds no application code or infrastructure-as-code.

**An existing `.maintenance.yml` that does not record `primary: composition` —
another primary, or none — is a conflict: ask before the plan, never resolve it
silently.** The scaffold keeps an existing `.maintenance.yml` as it is. **Agree**
→ list the edit in the plan, and set `primary: composition` only after the
scaffold exits `0`, so a refused scaffold leaves the file untouched too.
**Decline, or no answer** → stop: do not run the scaffold, and report the
conflict.

**The steps this path runs, in order — every other step is skipped:**

1. From Step 1: `detect-stack.sh` (for the stop above) and the decision tree
   only as far as the repository itself — States A and B, State C's
   `gh auth login`, and State D's steps 1–2 — asking Q1, Q2 and Q3 only.
   State D's later steps (toolchain gate, gap-fill, drift check), Q3a–Q6,
   *After the decision tree*'s language, toolchain, Docker and approval-model
   requirements, *Resolve the toolchain* and *Resolve the approval model* do not
   apply: this path has none of those values, and its scaffold records no
   `approval:` (#1684).
2. The members (below), gathered **before** the plan, so the user approves the
   values the scaffold will write.
3. Step 2, presenting this plan and nothing from the generic template — the
   plan is the consent gate, so it promises only what this path does:

   ```text
   Primary type: composition        Languages: none
   Members:      <name> <image:tag> — one line per member
   Files:        the seven files the scaffold writes (below)
   Publish:      Publish @<scope>/mfe-contract from this repo? (default: no)
                 — on yes, the four files the publish step renders (below)
   Finish:       commit, then a bot-authored PR; auto-merge is attempted, and
                 with no branch protection it merges without review wherever
                 the repository allows auto-merge
   ```

   **The `Publish:` line asks only when `mfe-contract/package.json` is
   absent.** When it exists, the line reads `Publish: already on
   (mfe-contract/package.json present) — not re-asked` instead, so a re-run
   never meets a no.

   **Promise `renovate.json` only where the scaffold will write it.** Check,
   before the plan, the places the scaffold checks, in the scaffold's order: the
   Renovate configs first — `renovate.json5`, `.github/renovate.json(5)`,
   `.gitlab/renovate.json(5)`, `.renovaterc`, `.renovaterc.json(5)`, then a
   `renovate` key in `package.json` — and `.github/dependabot.y(a)ml` only when
   none of those exists. When any exists (and `renovate.json` itself does not),
   the plan lists the other six files plus `renovate.json: skipped — <the file>
   already configures Renovate / Dependabot`. **A Renovate config wins over
   Dependabot**: when one exists, the plan names that file — the same file the
   scaffold's `skipped renovate.json` line names — even when a Dependabot config
   is also present. Read it now: when it already carries a `customManagers`
   entry whose `managerFilePatterns` matches `.claude-workspace.yaml`, the plan
   says that entry already bumps the member pins and names no edit; otherwise
   it says to add the image custom manager from `templates/renovate.json` to
   it (#2225). Only when no Renovate config is found does the plan
   name the Dependabot file and say the member pins will not be bumped until the
   repository moves to Renovate.

4. This section, in place of the rest of Step 3.
5. Step 4d (initial commit), then Step 4e (the finishing flow), Step 4g where
   it applies, and Step 5's *Emit the run's record* — the one Step 5 action this
   path keeps. Step 4f does not apply: a composition repo has no Approver.

Steps 2.4–2.5, 3.5–3.6, 4a–4c, 4.5 and 5 key on a language, a toolchain or a
gate command this repo does not have, and this section's report replaces Step
5's checklist, not its emit. **Branch protection (4b) is not applied on this path yet** — the
skeleton renders no check to require. **Report the arming outcome open-pr
actually returned** — on a failure, that the PR needs a manual
merge; on a success, that auto-merge is armed on an unprotected branch — and
never point the user at `branch-protection.sh` here, which would require
contexts no composition workflow reports.

**The members.** When `.claude-workspace.yaml` does not exist yet, ask for each
member's `name`, source `repo`, `role`, published `contract` path and `image`
pinned as `image:tag` (an `@sha256:` suffix may follow; `:latest` and other
floating tags are refused by the contract), and pass them verbatim — never
invent a member or a tag. **When it already exists, do not ask**: run the
scaffold without `--member`, which refuses one there. Adding or changing a
member is an edit to the manifest, not something this run does.

**Run the scaffold** from the installed `development-composition` plugin — the
highest-versioned directory (`sort -V`) under
`~/.claude/plugins/cache/<marketplace>/development-composition/`. If the plugin
is not installed, or that directory has no `scripts/scaffold-composition.zsh`
(a version older than #1745) or no `templates/renovate.json` (older than #1746,
whose scaffold writes one file fewer than the plan above promises), stop and ask
the user to install or update it: bootstrap does not carry a copy of the
skeleton.

```bash
zsh "<development-composition-root>/scripts/scaffold-composition.zsh" --repo . \
  --member "name=orders-ui,repo=acme/orders-ui,role=web-ui,contract=contracts/v1/openapi.yaml,image=ghcr.io/acme/orders-ui:2.3.1" \
  --member "name=orders-api,repo=acme/orders-api,role=rest-api,contract=contracts/v1/openapi.yaml,image=ghcr.io/acme/orders-api:1.5.0"
```

It writes exactly `.claude-workspace.yaml` (the members, plus `staging` and
`production` at `deploy_target: none`), `.github/workflows/promote-to-prod.yml`,
`scripts/promote.zsh`, `deploy/README.md`, `e2e/README.md`,
`.maintenance.yml` (`primary: composition`) and `renovate.json` (a regex custom
manager over the manifest's member `image:` pins, #1746) — **no** compose or Kubernetes
manifest, **no** E2E harness and **no** validator workflow. It judges the
manifest with `validate-workspace.zsh` **before** writing anything, so a
refused manifest leaves the repo untouched. A kept manifest must also declare
`staging` (from nothing) and `production` (from `staging`), each with the
`github_environment` of the same name — the two GitHub Environments the workflow
binds. It skips `renovate.json` — and says so, exit `0` — when the repository
already configures Renovate under another file name or runs Dependabot, so it
never overrides a Renovate config or starts a second dependency bot. Record
that skipped `renovate.json` in `files`, never omit it: `skipped` while the
member `image:` pins have no bumper (Dependabot, or a Renovate config without
the image custom manager), and `already_present` once that Renovate config
carries a `customManagers` entry whose `managerFilePatterns` matches
`.claude-workspace.yaml` (#2225). It keeps
any file that already exists and says so; the
idempotency rules above decide what to do about a kept file that differs from
its template, under `<development-composition-root>/templates/`. A kept manifest
has no template: the checks above are what judge it.

**Exit with the verdict**, typed as ARCHITECTURE.md's *Bootstrap's branch*
states. A refusal names the manifest as `new` (the members the user gave) or
`kept` (the repository's own file):

| Exit | What the run does |
| --- | --- |
| `0` | the scaffold is complete and valid — continue |
| `1` | **fail the run**, quoting the named error — for a `new` manifest the members given were refused; for a `kept` one the user's manifest violates the contract or does not declare the staging → production chain |
| `4` | **fail the run** — the validator could not read the manifest: a scaffold bug for a `new` one, the file's own mode for a `kept` one |
| `2` | your own malformed invocation: fix the command and re-run **once**; a second `2` is reported as a failure |
| `3` | the environment failed — escalate it, quoting the message: a missing or non-mikefarah `yq`, a missing `jq`, the validator unable to run, or a file that could not be written (the message says whether the manifest had been judged and what is already on disk) |
| any other | treat as `3` |

Never continue past a non-zero exit, and never report a scaffold as complete
without the exit `0` that judged it.

**Publish `@<scope>/mfe-contract` — opt-in (#1899).** One org may run several
composition repos, and only one of them may own the `mfe-contract/v1` package
(ARCHITECTURE.md, *The `mfe-contract/v1` contract*). So the plan asks
`Publish @<scope>/mfe-contract from this repo?`, where `<scope>` is the owner
part of the repository slug, lowercased, and the answer **defaults to no**: only
an explicit yes opts in — silence or approving the plan as a whole is a no. **On
a re-run, an existing `mfe-contract/package.json` means publishing is already
on**: do not ask again, and treat it as a yes.

On a yes, and only after the scaffold exited `0`, render the package and its
workflow with bootstrap's own `render.zsh` into a scratch directory outside the
repository:

```bash
zsh "<skill-base-dir>/scripts/render.zsh" \
  --templates "<skill-base-dir>/templates/languages/javascript" \
  --out "<scratch>" --project-slug "<owner/repo>" --default-branch "<branch>" \
  mfe-contract/index.d.ts mfe-contract/package.json mfe-contract/README.md \
  .github/workflows/mfe-contract-publish.yml.tmpl
```

Then copy each of the four rendered files — `mfe-contract/index.d.ts`,
`mfe-contract/package.json`, `mfe-contract/README.md` and
`.github/workflows/mfe-contract-publish.yml` — to the same path in the
repository **only where no file exists there**; an existing file is kept, never
overwritten. The template's `examples/` directory is never rendered. A non-zero
`render.zsh` exit fails the run, quoting its message. Record the four files in
`files` under step `composition` — `written` when copied, `already_present`
when kept, whether or not it matches the render (a kept file is the package's
own evolution, never reconciled with the render) — and a failed render as one
`failed` entry for `mfe-contract/package.json`. Bootstrap never sets or
checks the `NPM_TOKEN` secret the workflow publishes with.

**The report names** what was written, what was kept and what was skipped, the
validator's verdict line, that branch protection was not applied and the arming
outcome, and the manual steps. **When the package was rendered**, they start
with: add the `NPM_TOKEN` repository secret with publish rights, and create (or
join) the npm org `<scope>` the package publishes into — when auto-merge was
armed, do both, then run *MFE Contract Publish* once from the **Actions** tab,
since the bootstrap PR's merge may already have run it without the token; when
arming failed, do both before merging, since that merge's push publishes the
package. **On every run, package or not**, the manual steps are:
create the GitHub Environments `staging` and `production` the workflow binds,
with required reviewers on `production` and its deployments restricted to
`main`; **when the scaffold printed `wrote renovate.json` or `kept renovate.json`**,
enable the Renovate GitHub App on the repository, without which
`renovate.json` proposes nothing and maintenance, which triages only the pull
requests the App opens, has no bump to triage — never when it
**skipped** the file, which the last sentence below covers; and, for any member
whose image is private, grant this repository read access to that package (or
add a login step for its registry) — the workflow's own token cannot read
another repository's private image. **Say it by the arming outcome**: when
auto-merge was armed, the bootstrap PR has most likely already merged and run
`promote-staging`, which failed to resolve that member's digest, so say to
re-run that run from the **Actions** tab once access is in place — a manual run
of the workflow promotes `production` only, so it cannot repair the failed
`staging` run; when arming failed and the PR still needs a manual merge, say to
grant access before merging, since that merge would otherwise fail to resolve a
digest — **and** give Renovate its own credentials for that registry,
since the scaffold writes no `hostRules` and Renovate's lookups do not use the
workflow's token. When you recorded the skipped `renovate.json` as
`already_present`, say that the named Renovate config's image custom manager
already bumps the member pins, and name no edit (#2225). When the scaffold
**skipped** `renovate.json` (its line says why) and you recorded it `skipped`,
say that the member pins will not be bumped until: for another **Renovate**
config, the image custom manager from
`<development-composition-root>/templates/renovate.json` is added to it (Renovate
is already set up — do not tell the user to enable it); for **Dependabot**, the
repository moves to Renovate — remove the Dependabot config, then enable
Renovate and add that custom manager, since Dependabot cannot read
`.claude-workspace.yaml`. **Whatever the scaffold printed for `renovate.json`** —
a kept one beside `.github/dependabot.y(a)ml` included — never tell the user to
enable Renovate while a Dependabot config stays: that is two dependency bots, so
tell them to remove the Dependabot config first.

## Step 3.5: Post-Write Validation

Run the `bootstrap-validator` agent (haiku — fast, cheap). It checks the
files **on disk**:

- All YAML and JSON parse.
- No `{{...}}` placeholders remain.
- Workflow `needs:` and `steps.<id>.outputs.*` references resolve.
- Sonar properties are sane (keys set, coverage paths plausible).
- If `pre-commit` is installed locally, validates the config.
- When `.claude/approver-policy.md` was rendered (3e): it has the
  load-bearing sections (`## Type detection`, `## Baseline criteria`,
  `## Per-type criteria`, `## Confidence calibration`).
- Language-specific bootstrap-artifact checks per each language
  plugin's spec file (see Step 3f). For Python, the spec is
  `development-python/docs/api-stability.md`.

If the agent returns `Verdict: BLOCK`, show errors to the user. Offer to:

- Re-run Step 3 (regenerate the offending files), or
- Manually fix individual files and re-run the validator.

Do not proceed to Step 4 until the validator returns `PROCEED`.

## Step 3.6: Stamp provenance markers on tracked files

Once the validator returns `PROCEED`, stamp each tracked rendered file
with a provenance marker. The marker captures which template the file
was rendered from, the `development` plugin version at render time,
and the template's sha256 at render time. `/development:maintenance`
reads the marker on subsequent runs to detect upstream template drift
(#213).

For each tracked target path that you actually rendered above, run:

```bash
"<skill-base-dir>/scripts/stamp-marker.zsh" \
  --repo "<repo-path>" \
  --target "<target-relpath>" \
  --template "<template-relpath>"
```

Pass the template path you used in Step 3 (e.g., `common/.github/dependabot.yml.tmpl`
— relative to `<skill-base-dir>/templates/`).

Tracked target/template pairs (only stamp the targets that were
actually rendered in Step 3 — §3a through §3l):

| Target | Template |
| --- | --- |
| `.github/dependabot.yml` | `common/.github/dependabot.yml.tmpl` |
| `.github/workflows/kubernetes-ci.yml` | `iac/.github/workflows/kubernetes-ci.yml.tmpl` |
| `scripts/k8s-gate.zsh` | `iac/scripts/k8s-gate.zsh.tmpl` (§3l kubernetes path only) |
| `hooks/pre-push` | `iac/hooks/pre-push.tmpl` (§3l kubernetes path only) |
| `.github/workflows/opentofu-ci.yml` | `opentofu/.github/workflows/opentofu-ci.yml.tmpl` (§3l OpenTofu path only) |
| `scripts/tofu-gate.zsh` | `opentofu/scripts/tofu-gate.zsh.tmpl` (§3l OpenTofu path only) |
| `hooks/pre-push` | `opentofu/hooks/pre-push.tmpl` (§3l OpenTofu path only) |
| `.github/workflows/go-ci.yml` | `languages/go/.github/workflows/go-ci.yml.tmpl` (Go primary only, #2122) |
| `scripts/go-gate.zsh` | `languages/go/scripts/go-gate.zsh.tmpl` (Go primary only) |
| `hooks/pre-push` | `languages/go/hooks/pre-push.tmpl` (Go primary only) |
| `hooks/pre-commit` | `languages/go/hooks/pre-commit.tmpl` (Go primary only) |
| `scripts/check-contracts-lint.zsh` | `common/scripts/check-contracts-lint.zsh` (Go primary only, #2640) |
| `scripts/check-docs.zsh` | `common/scripts/check-docs.zsh` (Go primary only, #2640) |
| `.github/workflows/no-cluster-deploy.yml` | `common/.github/workflows/no-cluster-deploy.yml.tmpl` (not on the §3l IaC path) |
| `scripts/check-no-cluster-deploy.zsh` | `common/scripts/check-no-cluster-deploy.zsh` (not on the §3l IaC path) |
| `.github/workflows/api-stability.yml` | `common/.github/workflows/api-stability.yml.tmpl` |
| `.github/workflows/codeql.yml` | `public/.github/workflows/codeql.yml.tmpl` |
| `.github/workflows/codeql-noop.yml` | `public/.github/workflows/codeql-noop.yml.tmpl` |
| `.github/workflows/quality-public.yml` | `public/.github/workflows/quality-public.yml.tmpl` |
| `.github/workflows/quality-public-noop.yml` | `public/.github/workflows/quality-public-noop.yml.tmpl` |
| `.github/workflows/quality-private.yml` | `private/.github/workflows/quality-private.yml.tmpl` |
| `.github/workflows/quality-private-noop.yml` | `private/.github/workflows/quality-private-noop.yml.tmpl` |
| `.github/workflows/scorecard.yml` | `public/.github/workflows/scorecard.yml.tmpl` |
| `.github/workflows/release.yml` | `languages/java/.github/workflows/release.yml.tmpl` (only when `java` is detected) |
| `.github/workflows/template-drift-watch.yml` | `common/.github/workflows/template-drift-watch.yml.tmpl` |
| `.github/workflows/contracts-lint.yml` | `common/.github/workflows/contracts-lint.yml.tmpl` (§3i) |
| `.github/workflows/contracts-semver.yml` | `common/.github/workflows/contracts-semver.yml.tmpl` (§3i) |
| `.github/workflows/spec-publish.yml` | `common/.github/workflows/spec-publish.yml.tmpl` (§3i) |
| `.github/workflows/ops-conformance.yml` | `common/.github/workflows/ops-conformance.yml.tmpl` (§3i, root-Dockerfile-gated) |
| `.spectral.yaml` | `common/.spectral.yaml` (§3i — the exact-pin shim, #689/#1358) |
| `trivy.yaml` | `common/trivy.yaml.tmpl` |

The four §3i **workflow** rows are what makes the **refresh** path both how-tos
describe real: `docs/how-to/adopt-the-ops-surface.md` step 0 and the api-styleguide
how-to each tell a reader to refresh `contracts-lint.yml` via
`/development:bootstrap` and say it re-stamps the provenance marker. Unstamped, the
drift detector has no recorded hash to compare, so the refresh would surface as an
unknown-provenance prompt every run instead of a drift finding — and the
placeholder trap those pages warn about (`{{DEFAULT_BRANCH}}`) is exactly what the
render path exists to avoid. The fifth §3i row, `.spectral.yaml`, is that same
mechanism applied to the pin itself (#1358): stamped and tracked, a stale pin
surfaces as drift instead of as nothing at all.

The `*-noop.yml` companions and `release.yml` are tracked, rendered files just
like their main counterparts — each renders from its **own** template (the
main file is never rendered from a noop template), so stamp each separately
(#371). That way `/development:maintenance`'s drift detector tracks them too.
The `.yamllint` `line-length` exemption (#356) already covers
`.github/workflows/*.yml`, so the new markers won't trip yamllint.

**Scaffold files are intentionally NOT stamped** — `CLAUDE.md`,
`CONTRIBUTING.md`, `SETUP.md`, `SECURITY.md`, `.github/PULL_REQUEST_TEMPLATE.md`,
`.github/ISSUE_TEMPLATE/*`, `.gitignore`, `.editorconfig`, `.yamllint`,
`.maintenance.yml`, `renovate.json`, `.gitleaks.toml`, `LICENSE`, `sonar-project.properties`,
`.snyk`, `.pre-commit-config.yaml`, `ruff.toml`, the §3l IaC `Makefile`, the Approver policy at
`.claude/approver-policy.md`. The
maintenance pipeline expects user customization on these and would
emit noisy drift findings every run.

The stamper is idempotent — running it a second time on an
already-stamped file is a silent no-op. Safe to call unconditionally
on every re-bootstrap.

## Step 4: Post-Write Actions (covered by the Step 2 plan approval)

Once the Step 2 plan is approved, the pure-automation sub-steps below run
**without a second confirmation** — the plan approval is their consent, the same
one-gate model as the Step 4e/4f finishing flow and the Step 4.5 setup
automation. That covers **4a** hook installation, **4a.5** normalization,
**4b** branch protection, **4b.5** labels and the product board, and the **4d**
commit.

A discrete confirmation is retained **only** where a real user asset or the
user's machine is at stake (this list is authoritative — the Step 2 and Step 4.5
restatements defer to it):

- **Tool / App installs on the user's machine** — 4a's `brew install pre-commit`
  when it's missing (language paths only: the §3l IaC path installs no
  pre-commit, so it has no such confirmation), and the **4e** writer-App install offer
  (`register-claude-apps.zsh` / `install-claude-apps.zsh`) — the same class as
  the Step 4.5 preflight's own install offers.
- **The 4c build-file edits** — Java's `build.gradle.kts` (and the Groovy→Kotlin
  offer) and Python's `pyproject.toml` / `requirements-dev.txt` pytest-cov edit.
- **The idempotency file-overwrite rule** — never *render a template over* a
  user's existing file without confirmation (the Step 2.4 per-file review).
  Mechanical 4a.5 fixer-hook normalization is **not** an overwrite and stays
  folded (its fixups ride the 4d commit and are visible in the PR).

### 4a. Install git hooks

**The §3l IaC path wires its hook differently.** That path emits no
`.pre-commit-config.yaml`, so none of the pre-commit steps below apply to it and
no install of that framework is offered. Wire the version-controlled pre-push
hook instead:

```bash
"<skill-base-dir>/scripts/install-iac-hooks.zsh" --repo "<repo-path>"
```

**Run it only once the gate already passes here:** run the resolved gate command
(`make lint` unless `.maintenance.yml` records another) in `<repo-path>` first.
The hook runs that same command on every push, so wiring it while the gate fails —
a gate tool not yet installed (Step 4.5 installs them only after Step 4e's push), a
`yq` the gate refuses, or findings in manifests the repo already has — would reject
Step 4e's bot push. When it fails, skip the script and show the gate's first
failure; the final report then names `make hooks` for once the gate command
passes — or, when the `Makefile` merge was declined and it has no `hooks` target,
merging the `lint` and `hooks` targets of the topic tree's `Makefile.tmpl`
(§3l's *IaC topic table*) into it first.
If `core.hooksPath` already reads `hooks` (`git -C "<repo-path>" config --get core.hooksPath`)
— an earlier run or a manual `make hooks` wired it — skipping the script leaves
that hook in place: the final report then says the hook **is wired** and rejects
every push, Step 4e's included, until the gate command passes, instead of naming
`make hooks`.

It checks that `Makefile` has a `hooks` target and `hooks/pre-push` is
executable, runs `make hooks`, and verifies that `core.hooksPath` is `hooks`; its
header states the exit codes. **On a non-zero exit, surface its stderr and
continue** — CI's required `gate` check still gates every PR — and the final
report says the pre-push hook is not wired and names `make hooks` as the remedy —
or, on exit 5 for a missing `hooks` target (a declined `Makefile` merge), merging
the topic tree's `Makefile.tmpl` `lint` and `hooks` targets first.
**Step 4a.5 does not run on this path.**

**Every other path:** if `pre-commit` is installed on the user's machine, run:

```bash
"<skill-base-dir>/scripts/install-precommit-hooks.zsh"
```

This installs the default `pre-commit` git hook AND every additional
hook type referenced by `stages:` entries in the rendered
`.pre-commit-config.yaml` (e.g., `pre-push` for the coverage-floor
hook). Running a plain `pre-commit install` would only install the
default type and silently leave pre-push (and any other stage) wired
up in config but missing from `.git/hooks/`.

If `pre-commit` is not installed, **install it** before running this step —
offer a confirmed `brew install pre-commit` (consistent with the macOS +
Homebrew scope; the Step 4.5 preflight batch-installs it the same way) — then
run the hook installation above, so the hooks and the 4a.5 normalization
actually execute rather than silently not firing until the first push. Only a
genuine failure to install *pre-commit itself* degrades: a declined install, a
failed `brew install`, or Homebrew/macOS being unavailable (the same host
refusal the Step 4.5 preflight makes — never fall back to `pip`/`apt`, which is
out of the macOS + Homebrew scope). On any of those, surface a one-line reason
and skip. (A failure of the hook-installation script itself is different —
surface it, but still run 4a.5, which works without wired hooks.)

Run this step again whenever `.pre-commit-config.yaml` changes — the
script is idempotent, and a refresh that adds a new stage won't fire
on push until the corresponding hook type is installed.

**A Go primary is the exception to *Every other path* (#2122): it wires its
hooks as the §3l IaC path does.** Its `hooks/` directory holds `pre-commit` (the
pre-commit framework's `pre-commit` stage) and `pre-push` (the gate command), so
run `install-iac-hooks.zsh` as the top of this step shows, under the same rule:
run the resolved gate command (`make check` unless `.maintenance.yml` records
another) first, and when it fails, skip the script and
the final report names `make setup`, which wires the hooks and then installs the
gate's tools — after which the hook rejects every push until the gate command
passes, so for a red stage other than a missing tool the report says to fix that
failure first. The same rule's already-wired case applies unchanged. Skip the
script too while `pre-commit` is not on PATH (its install declined or failed),
since `hooks/pre-commit` runs it; the report then names installing it before
`make setup`. On the script's exit 5 for a missing `hooks` target (a declined
`Makefile` merge), the remedy is merging the `check`, `hooks` and `setup` targets
and the variables they read from `languages/go/Makefile.tmpl` first; until then CI's `gate` fails on every PR.
Unless the hook was already wired, a red gate never blocks bootstrap or Step 4e's
push; CI's required `gate` check still gates every PR. **Never run
`install-precommit-hooks.zsh` on a Go primary:** with `core.hooksPath` set, git
ignores `.git/hooks/`, so its install would wire nothing. Of the steps above,
only the `pre-commit` install offer applies, since `hooks/pre-commit` calls it;
Step 4a.5 runs as on every other language path, but before that gate run, whose
`pre-commit` stage would otherwise fail on the files 4a.5 normalizes.

### 4a.5. Normalize pre-existing files: `pre-commit run --all-files` until clean

**Not on the §3l IaC path** (see 4a). The CI backstop job runs the hooks with `--all-files`, but local commits
only check *staged* files — so pre-existing repo files the bootstrap never
touched (a `Dockerfile` missing its trailing newline, a `.proto` with
trailing whitespace, …) will fail the first CI run even though every
bootstrap commit was hook-clean. Close that gap now, before anything is
committed or pushed:

1. Run `pre-commit run --all-files`.
2. If any hook failed by *modifying* files (the fixer hooks:
   `end-of-file-fixer`, `trailing-whitespace`, formatters), those fixes are
   already in the working tree — re-run until the pass is fully clean.
3. A fixer change to a sealed file under `tests/acceptance/` is never kept or
   committed: it is reverted, and the kept-config case is tracked in #3961.
   Leave every other fixup in the working tree: Step 4d includes them in the
   bootstrap commit. If the bootstrap commit has already been made on a
   re-run, commit them separately as
   `chore: normalize pre-existing files for pre-commit`.
4. If a hook fails *without* auto-fixing (e.g. a real gitleaks or yamllint
   finding in a pre-existing file), surface it to the user instead of
   guessing a fix — that's a genuine finding, not normalization.

Skip only when `pre-commit` couldn't be installed in 4a (a genuine install
failure, the user declined, or Homebrew/macOS was unavailable — so 4a was
skipped too); in that case warn the user that the first CI run may fail on
pre-existing files and that running these commands after installing pre-commit
closes the gap. **If the Step 4.5 preflight later installs `pre-commit`** (it
batch-installs the missing tools, pre-commit among them), return to 4a (hook
installation) and here (normalization) **immediately after that batch-install,
before the per-tool automation and its CI re-trigger** — so the normalization
fixups ride the bot PR the re-trigger then drives green. Push those fixups to
the open bot PR branch; if the PR has already merged (the gap-fill case where
the drive ran right after 4e), land them through the normal 4d/4e finishing flow
as a `chore/` delta **on a fresh branch off up-to-date `origin/main` — never by
reusing the merged PR's branch (the squash rewrote its SHAs, so a PR from it
would replay the whole merged delta)**. The skip is only permanent if pre-commit
is still absent when bootstrap ends.

### 4b. Branch protection on `main`

Call the helper script (no separate prompt — covered by the Step 2 plan
approval):

```bash
"<skill-base-dir>/scripts/branch-protection.sh" \
  --static-analysis "<static_analysis from resolve-tools.zsh — OMIT on the §3l IaC path>" \
  --vulnerabilities "<vulnerabilities from resolve-tools.zsh — OMIT on the §3l IaC path>" \
  --has-dockerfile "<true|false>" \
  --has-ko "<true|false — whether a root .ko.yaml exists (Go ko image path, #875)>" \
  --has-codeql "<true exactly when resolve-tools.zsh's code_scanning is codeql, else false>" \
  --codeql-languages "<CodeQL language list when has-codeql=true — the same mapped IDs as {{CODEQL_LANGUAGES}}, e.g. 'python javascript-typescript'; either form is accepted: space-separated, or comma-separated as {{CODEQL_LANGUAGES}} renders it; the script splits on commas and whitespace>" \
  --sole-go "<is-sole-go.zsh --primary <primary> --languages '<languages>': exit 0 → true, exit 1 → false, exit 2 → stop and relay its usage error — OMIT on the §3l IaC path>" \
  --iac-only "<the IaC topic on the §3l IaC path — kubernetes for the kubernetes topic marker, opentofu for the opentofu topic marker, exactly one of them firing, with an empty RESOLVED language set (after Q4) and no other `primary:` recorded; kubernetes for a marker-less repo whose Q4 empty-repo confirmation was accepted (§3l); else false. A detected language, or a recorded language / `claude-plugin` primary, settles it `false` whatever the marker says — §3l renders no workflow for the `gate` context to come from>" \
  --default-branch "<DEFAULT_BRANCH>" \
  --require-signed-commits "<Step 4b's signing value — below>"
```

**Step 4b's signing value** is the one derivation every
`--require-signed-commits` in this skill passes: `true` when `--signed-commits`
was passed at invocation or `github_state.branch_protection.required_signatures`
is `true`; `false` when neither holds and either that field is `false` or no
rule is known to exist (`branch_protection.state` is `missing`, or
`has_github_remote` is `false`). When the setting could not be read — the field
is `null`, `state` is `forbidden` or `unknown`, or `github_state` is `{}` while
`has_github_remote` is `true` (detection's GitHub probe could not run) — and the
flag was not passed, **ask the user** whether signed commits are required, once
per run — never default to `false`, because the script clears the requirement
on anything but `true`.

The script applies a single protection rule that:

- Requires PR before merge.
- Requires status checks — the script computes the exact contexts from
  the flags above (the resolved toolchain, has-dockerfile, has-codeql,
  codeql-languages), so they line up with the jobs the generated workflow
  produces: `test-and-coverage`, `semgrep`, `pre-commit` and `license-fs`
  always, the `static_analysis` job unless it is `none` (#2121), `trivy-fs` iff
  `vulnerabilities` is `trivy`, `image` when there is a Dockerfile (or a ko lane whose
  `ko-image.yml` is on disk), `analyze (<lang>)` per language when
  `--has-codeql` is true **and** `codeql.yml` is on disk, and
  `no-cluster-deploy` when both of its halves are on disk (#1670 D1), and a Go
  repo's `gate` in addition when `go-ci.yml` is on disk (#2122), and
  `acceptance-seal` when both `.github/workflows/acceptance-seal.yml` and
  `scripts/check-acceptance-seal.zsh` are on disk (#3851), on a sole-Go repo too,
  since its gate runs no seal check, and never on the IaC path. A **sole-Go**
  repo (`--sole-go true`, #2616) with `go-ci.yml` on disk, a
  `scripts/go-gate.zsh` that carries #2614's secrets stage (its `gitleaks git`
  line), a recorded `gate:` in `.maintenance.yml` that is absent or the default
  `make check` (read as `{{GATE_COMMAND}}`'s row reads it) and a
  `.pre-commit-config.yaml` on disk carrying the semgrep hook (`id: semgrep`)
  requires exactly
  `gate`, the `static_analysis` job unless it is `none`, `image` as above,
  the `analyze (<lang>)` legs as above and `acceptance-seal` as above: its gate runs the folded checks
  (`test-and-coverage`, `semgrep`, `pre-commit`, `license-fs`, `trivy-fs`,
  `no-cluster-deploy`), so none of them is required, and a re-run narrows an
  existing rule the same way. Otherwise the script keeps the full set. A narrowed
  Go+Swift repo still requires `test-and-coverage` when a `quality-*.yml` on disk
  carries the `test-and-coverage-swift` job: that job runs the Swift tests and
  coverage floor, reports as `test-and-coverage`, and the gate runs no Swift. The toolchain always comes from
  *Resolve the toolchain*'s `key=value` output, never from visibility — the
  script accepts no visibility at all. With
  `--iac-only kubernetes` it requires the `kubernetes-ci.yml` `gate` context **instead of**
  the language-app set (with `--iac-only opentofu`, `opentofu-ci.yml`'s), because §3l renders no `quality-*.yml` for those
  contexts to come from — so that path passes neither toolchain flag, and the
  script neither requires nor reads them there. Everything else in this list still applies on that
  path — the merge settings below above all, which Step 4e's arming needs.
- Requires linear history.
- Blocks force-push and deletion.
- When `--require-signed-commits true` is set, also enables
  `required_signatures: true`. Warn the user that every contributor must
  register a GPG or SSH signing key in their GitHub account before they
  can push to a protected branch; `SETUP.md` has the per-contributor
  setup recipe.

It also PATCHes two repo-level merge settings (#226):

- `allow_auto_merge: true` — the maintenance approval gate (plugins#224)
  arms GitHub native auto-merge when no approving review has landed yet;
  without this setting the arming fails and gated PRs degrade to
  leave-open + escalate.
- `delete_branch_on_merge: true` — head-branch cleanup for armed merges,
  which happen later when no gh process is around to `--delete-branch`.

In State D gap-fill mode, treat `github_state.merge_settings` from
detect-stack with either field `false` (or the object `null`) as a gap
that re-running `branch-protection.sh` closes.

If the user does not yet have any commits with the workflows present, point out
that the check names will not appear in the GitHub UI until at least one workflow
run completes — branch protection rules referencing them are still valid, but
GitHub displays them as "expected" until first run.

**A second non-fatal fallback, also detected from the OUTPUT (#1206).** The
script exits 0 after `WARN`ing that `.github/workflows/no-cluster-deploy.yml` is
absent, having applied the rule **without** that context — the same
provider-file guard `image`/`ko-image.yml` gets, so a repo predating the gate is
never wedged at `expected`. Watch for that warning on a non-IaC path: it means
the direct-to-cluster gate is **not enforced**. Render the pair (§3a) and re-run
the script; if you cannot, list it as an outstanding Step 5 item rather than
reporting the context as required. Never infer from exit 0 alone that every
context in §3a's list was applied — five of them (`image` on the ko lane,
`no-cluster-deploy`, `analyze (<lang>)`, Go's `gate` and `acceptance-seal`) are computed from
on-disk probes, not from the flags alone.

**The acceptance seal's fallback (#3851).** The script also exits 0 after
`WARN`ing that one of the seal's two halves, `.github/workflows/acceptance-seal.yml`
or `scripts/check-acceptance-seal.zsh`, is absent while the other is on disk,
having applied the rule **without** `acceptance-seal`. It means the seal is
**not enforced**. When `tests/acceptance/SEALED.json` is in the repo, restore
the missing half as §3g step 3 renders it and re-run the script, or list it as
an outstanding Step 5 item. When it is not, the half on disk is what a failed
seed left: delete it and report the seal as not seeded, never restore the other.
Never report `acceptance-seal` as required after that warning. A repo with
neither half and no `SEALED.json` was never sealed, and the script says nothing;
a `SEALED.json` with neither half is an outstanding Step 5 item.

**A third, for CodeQL (#1671).** With `--has-codeql true` the script also exits
0 after `WARN`ing that `.github/workflows/codeql.yml` is absent, having applied
the rule **without** any `analyze (<lang>)` context. Watch for it the same way:
it means CodeQL is **not** a required check. Render `codeql.yml` (§3b) and
re-run the script, or list it as an outstanding Step 5 item; never report the
`analyze` contexts as required after that warning.

**A sole-Go repo's fallbacks and refusal (#2616).** With `--sole-go true` and no
`go-ci.yml` on disk the script exits 0 after `WARN`ing that it is absent,
having applied the **full** language-app set: list the missing `go-ci.yml`
as an outstanding Step 5 item quoting the warning. With `go-ci.yml` on disk
but `scripts/go-gate.zsh` absent or predating #2614 (no `gitleaks git` secrets
stage), the gate does not yet run the folded checks: the script exits 0 after
`WARN`ing so, having applied the **full** language-app set — re-run
`/development:bootstrap` to refresh `scripts/go-gate.zsh`, or list it as an
outstanding Step 5 item quoting the warning. With a recorded `gate:` other than
`make check`, or no `.pre-commit-config.yaml` on disk, or one without the
semgrep hook (the gate runs semgrep only as that hook), the script likewise exits
0 after `WARN`ing which condition held, having applied the **full** language-app
set: list it as an outstanding Step 5 item quoting the warning. A fresh render
never gets here: §3b's sole-Go render stop comes first. When its `gate` job fails
the probes the script **refuses** — exit 1, `NOT applying branch protection`,
no rule written — as the IaC path does: list the unapplied rule and merge
settings as an outstanding Step 5 item quoting the message.

**One FATAL refusal, on the §3l IaC path only (#1606).** With `--iac-only kubernetes`
(or, on the OpenTofu path, `--iac-only opentofu` and `opentofu-ci.yml`)
the script exits **1** before writing anything — neither the rule nor the merge
settings — when the topic workflow (`.github/workflows/kubernetes-ci.yml` or
`opentofu-ci.yml`) cannot report `gate`: it is
absent, has no `gate` job, or its `gate` job carries `name:`, a `strategy:` block
or a reusable-workflow `uses:` (GitHub would then report the check under that
name, `gate (<leg>)` per matrix entry, or `gate / <called job>`). Three further
refusals (#1641) take the same exit: the `gate` job is **written in flow style**
or through an anchor, alias, tag or `<<:` merge key, which the script cannot read;
the workflow **does not run on every pull request** — its `on:` lacks a bare
`pull_request`, or filters it with `types:`, `branches:`, `branches-ignore:`,
`paths:` or `paths-ignore:` — so a PR it skips never reports `gate`; or awk
**could not read** the file (the message names the awk status).
Whichever arm fired, the handling below is the same. In a full run §3l has just rendered
that workflow, so the refusal means the idempotency reviewer **kept** the present
file — unmarked, or marked with its overwrite declined — or a render failed. The reviewer has
already decided about that file, so the message's refresh advice does **not**
apply in a full run: do not re-run bootstrap, do not re-render, and do not retry
the script on the same file. Report the script's message, list the unapplied
rule **and** merge settings as an outstanding Step 5 item, and expect Step 4e's
arming to take its *arming failed* branch, since `allow_auto_merge` was never
set. (State D's gap-fill has its own branch for this refusal — step 3.)

On a 403 (the user is not a repo admin) the script does **not** exit non-zero:
it warns `403 — your account does not have admin permission`, prints the
equivalent manual instructions itself (the required-check list plus the
auto-merge / delete-branch settings) and exits 0, because a hand-applied rule is
a legitimate outcome. So detect the fallback from that **output**, not from the
status — Step 5 keys its branch-protection checklist item on it. Do not retry.
**On the §3l IaC path, cite `SETUP.md`'s IaC context bullet, not its composed
§4 context list** — the single `kubernetes-ci.yml` context, `gate`, which is also what
`branch-protection.sh` itself prints on a 403 and what the Step 5 IaC checklist
carries (on the OpenTofu path, `opentofu-ci.yml`'s `gate`). Relaying the language-app list instead would hand the user two
conflicting recipes in one run.

### 4b.5. Workflow and type labels (`blocked`, `type:`)

Create the `blocked` label the `/development:resolve-issue` dependency
precheck applies when it rejects an issue with open GitHub-native blockers
(#583/#585), so a bootstrapped repo carries it from day one:

```bash
gh label create blocked --color b60205 \
  --description "Rejected by the dependency precheck — open blockers in its blocked-by graph" \
  2>/dev/null || true   # idempotent: ignore "already exists"
```

The other workflow labels (`needs-refinement`, `needs-human-decision`) stay
use-time-created by their skills via the same ensure-label idiom — this step
exists because an autonomous rejection should not depend on label-creation
permissions at rejection time.

Then create the four issue-type labels the issue forms apply
(ARCHITECTURE.md, *Issue types*, #3619):

```bash
"<skill-base-dir>/scripts/ensure-type-labels.zsh" --repo "<owner>/<repo>"
```

It creates each of `type:feature`, `type:enabler`, `type:bug` and `type:idea`
the repo is missing, with its fixed colour and description, prints `created` or
`present` per label, and never recolours, renames or deletes an existing label —
GitHub's default `bug` and `enhancement` included. Exit 0 means all four exist.
Exit 3 is a `gh` failure (stderr names the call): do not retry; report it in
Step 5 as a TODO to re-run the command once the account can create labels. Exit
2 is your own malformed call: fix it and re-run once.

When no GitHub repo exists at this point — `has_github_remote` was `false` at
detection and Q1 was answered no, or its `gh repo create` failed — there is no
repo to label: do not run the script, and never pass a guessed slug. Report it
in Step 5 as a TODO to run the command once the GitHub repo exists; that TODO is
left only when no repo exists. A repo Q1 just created is labelled as usual,
although detection's `has_github_remote` still reads `false`: pass the
`<owner>/<repo>` that `gh repo create` created.

The four issue forms themselves (`.github/ISSUE_TEMPLATE/feature.yml`,
`enabler.yml`, `bug.yml`, `idea.yml`) are written in Step 3 under the
*Idempotency rules*: a missing form is written, and an existing `bug.yml` or
`feature.yml` that differs — a repo bootstrapped before the type labels, or a
form the user customised — is shown as a diff with **skip** as the default.
A State D run never reaches Step 3 for a form already on disk, and makes the
same offer from its step 4's issue-forms paragraph.

**Then the product board (#3622).** Except on a State D run, after the
type-labels call, whatever its exit, give the repo its product board
(ARCHITECTURE.md, *Product board*) — the project the views filter by those
labels:

```bash
git -C "<repo-path>" fetch origin
"<skill-base-dir>/../../scripts/board/create-board.zsh" --repo "<owner>/<repo>" --repo-dir "<repo-path>"
```

The fetch is there because the sync reads `origin/HEAD` of `<repo-path>` to
decide whether a Feature is Defined. Skip it for a repo Q1 just created; when
it fails, run the board command all the same.

Through the GraphQL API, with no template copy, the script finds the open project
titled `<repo> board` linked to the repo, or creates one under the repo's owner
and links it; sets the Status options to To analyse, Defined, Ready,
In progress, In test and Done, in that order, removing any other option the
project has; creates any missing field — Work type, Size and Lane; creates
any missing view — Ideas inbox, Backlog and Epics — and sets its filter; then runs
`sync-board.zsh --all`. A re-run creates nothing twice. Relay its output lines.

- **Exit 0** — the board is set up and synced.
- **Exit 4** — the `gh` token lacks the `project` scope, whether the first
  call or a later one met it, so the board may be absent or only partly set
  up. Print exactly this one warning line, and complete the rest of the run:

  ```text
  warning: the product board was not set up: the gh token lacks the project scope; run gh auth refresh -h github.com -s project, then re-run create-board.zsh
  ```

- **Exit 3** — a `gh` call that failed or gave an answer the script cannot
  read, a project with no Status field, a read-back that does not match, a
  failed sync, or a missing `gh`, `jq` or `sync-board.zsh` (stderr names it):
  do not retry; report it in Step 5 as a TODO to re-run the command. When
  stderr names `origin/HEAD`, the TODO is
  `git -C "<repo-path>" remote set-head origin --auto` first, then the re-run.
  When stderr says the board's Work type, Size or Lane field is not a
  single-select or a text field, the TODO is to rename or remove that field on the board
  first, then the re-run.
- **Exit 2** — your own malformed call: fix it and re-run once.
- **Any other exit** — the script did not run to its end: do not retry; report
  it in Step 5 as a TODO naming the exit, to re-run the command.

When no GitHub repo exists at this point, there is no repo to give a board: do
not run the script, and report it in Step 5 as a TODO to run the command once
the GitHub repo exists — the same rule as the labels above.

A State D run never runs this board call, not even after the type-labels call
its issue-forms gap-fill runs, and its plan shows no Product board line. That
holds for a repo's first bootstrap too, when its GitHub repo already existed.
Every State D run reports this one line in Step 5 instead, as a note and not a
TODO:

```text
product board: this run did not set it up; if the repo has no board, run create-board.zsh --repo <owner>/<repo> as https://timo-jakob.github.io/timos-claude-code-plugins/how-to/set-up-the-product-board/ describes
```

### 4c (Java). Build script — enforce Kotlin DSL, then wire Java build plugins (Java only)

**Only when `java` is in the detected languages.** Two parts: first the
family's **Kotlin-DSL-only** policy is enforced on the build script, then the
CI-prerequisite plugins are wired into `build.gradle.kts`.

**Part 1 — Kotlin DSL gate.** The Java/Spring plugins maintain only
`build.gradle.kts`; this is deliberate (one blessed format — see
*Java-specific recommendation*). Branch on `language_meta.java.gradle_dsl`
(and `.build_system`) from detect-stack:

- **`gradle_dsl == "kotlin"`** → good, proceed to Part 2.
- **`gradle_dsl == "groovy"`** (a Groovy `build.gradle`, no `.kts`) →
  **offer to convert it** (confirmed action). Explain: the family
  standardizes on Kotlin DSL, and maintenance (`/development:maintenance`)
  will **refuse to run** on a Groovy build. On approval, rewrite
  `build.gradle` → `build.gradle.kts` (translate the plugins block,
  dependencies, `version`/config to Kotlin DSL syntax), `git rm` the old
  `build.gradle`, and **validate** with `./gradlew --no-daemon help -q`; if
  it fails, roll back the conversion (`git checkout -- build.gradle &&
  git rm -f build.gradle.kts`) and surface it as a blocking Step 5 TODO. If
  the user **declines**, stop here and record a blocking TODO ("convert
  build.gradle to build.gradle.kts — maintenance won't run until you do");
  skip Part 2.
- **`build_system == "maven"`** → out of scope; this is rejected at the
  Java build-system gate (see *Java-specific recommendation*). Do not wire
  anything.

**Part 2 — wire Spotless + JaCoCo into `build.gradle.kts`** (confirmed,
idempotent). The generated CI + hooks depend on these (without them the first
CI run and push fail):

1. **Determine what's missing.** Read `build.gradle.kts`. Skip each piece
   already present — check for the `com.diffplug.spotless` plugin, the
   `jacoco` plugin + `jacocoTestReport`, and (when `.proto` files exist) a
   generated-sources coverage exclude. `language_meta.java.has_cov` is a hint
   for JaCoCo. If **all** are already applied, print one line ("Spotless +
   JaCoCo already wired — nothing to do") and skip the rest — **do not** turn
   a satisfied check into a prompt or a TODO.
2. **Confirm before editing — and warn about the first Spotless run.** Show
   exactly what you'll add (the canonical Kotlin-DSL blocks from *Java-specific
   recommendation*) and ask. When the project already has Java sources, **warn
   upfront**: wiring Spotless means the first `spotlessApply` (the pre-commit
   hook, or the bootstrap commit if you run it) **reformats every existing file
   in `src/` to google-java-format** — a large but purely mechanical diff. It's
   expected, and including it in the bootstrap commit means the first PR won't
   fail the Spotless check. Tell the user so the big diff isn't a surprise. If
   the user declines the wiring, carry it into the Step 5 checklist as a TODO.
3. **Apply (Kotlin DSL).** Add the missing plugin entries into the existing
   `plugins { }` block (don't create a second one); append the `spotless` /
   `jacocoTestReport` / generated-sources-exclude blocks. Pin Spotless to a
   current version. Add **only** the missing pieces.
4. **Validate the script still parses** — a DSL slip breaks every Gradle
   invocation:

   ```bash
   ./gradlew --no-daemon help -q 2>&1 | tail -20
   ```

   If it fails, roll the edit back (`git checkout -- build.gradle.kts`) and
   surface the wiring as a Step 5 TODO instead of leaving the build broken.
   Do **not** run the full build here.

These are the **only** edits bootstrap makes to a hand-authored
`build.gradle.kts`, and only because the family policy (Kotlin DSL) and the
artifacts it just generated require them. The nebula / full-gRPC /
dependency-locking items stay recommendations (Step 5) — never auto-applied.

### 4c (Python). Coverage prerequisite — offer the confirmed `pytest-cov` edit (Python only)

The Python analogue of Part 2 above. When Python is detected and
`language_meta.python.has_cov=false`, apply the confirmed, idempotent edit
described under *Python-specific recommendation* — adding `pytest-cov>=5.0.0` to
`pyproject.toml`'s dev deps (or `requirements-dev.txt`) so local `pytest --cov`
and the coverage pre-push hook work. Same model as the Java 4c edit: idempotent
skip when already declared, confirm before editing, validate `pyproject.toml`
still parses (not needed for a `requirements-dev.txt` append), restore the
pre-edit snapshot + Step 5 TODO on failure or decline. Skip entirely for
non-Python repos, and never create a manifest that doesn't already exist. This is
the **only** edit bootstrap makes to a hand-authored
`pyproject.toml` / `requirements-dev.txt`.

### 4c.5. Docker build smoke test (when a Dockerfile is present)

**Skipped entirely on the §3l IaC path**, with the Docker pre-flight it
de-risks (see Step 2's IaC plan variant): the `image` check this test proves out
lives only in `quality-*.yml`, which that path never emits — so a GitOps repo
carrying a tooling Dockerfile would block its bootstrap on a build failure for a
check that will never exist.

Prove the CI image build will work **before** the first push, locally
(#545):

1. If the Step 2 Docker pre-flight planned artifact build steps, run their
   local equivalent first (e.g. `./gradlew :app:distTar`) — the Dockerfile's
   COPY needs the artifacts on disk, exactly as in CI.
2. Run `docker build .` (a plain single-arch build; no push, no scan).
3. If it fails, fix the cause before proceeding — a failing COPY here means
   the pre-flight missed a build output; add the missing steps at the
   template anchors and re-run.

If Docker isn't available locally, skip with a warning that the `image`
check is unverified until the first CI run.

### 4d. Initial commit

**Before committing — land on a convention-conforming branch (#835).** The
commit and its PR must come from a branch named per `/development:git-branch-naming`.
Check HEAD first:

- HEAD is **already a convention-conforming feature branch** (a real
  `<type>/<...>` name) → use it as-is.
- **Anything else → branch first.** That covers the **default branch**
  (`main`/`master`), a harness **`worktree-*`** branch (the auto-generated
  `EnterWorktree` name — it slips past a naive "not the default branch" check),
  **any other nonconforming name**, and a **detached HEAD**. Create a
  `<type>/<short-description>` branch (the no-issue form; `type` from the delta —
  `docs` for a docs-only delta like seeding the C4 pages, else `chore`, e.g.
  `chore/bootstrap-gap-fill`) and commit from it. In a worktree do this **in
  place** — the worktree stays (isolation is fine), only the branch is corrected.
  Branch from an **up-to-date `main`**: the family's script pulls it first, and
  the uncommitted generated files come along onto the new branch:

  ```bash
  "<skill-base-dir>/../../scripts/git/branch-off-fresh-main.zsh" "<type>/<short-description>"
  ```

  On exit 3 (the fetch failed, `main` cannot fast-forward, or a generated file
  conflicts with the newer `main`), report its message and stop. One exception:
  when HEAD already carries **commits** that `origin/main` lacks (`git rev-list
  origin/main..HEAD` is non-empty), branching from `main` would leave them
  behind, so correct the name in place instead with
  `git switch -c "<type>/<short-description>"`.

Never commit or open the PR from anything but a convention-conforming feature
branch — in particular never from `main`/`master` or a `worktree-*` branch.

Then **commit** the generated files (and any 4c (Java) build-script wiring, any
4c (Python) `pyproject.toml`/`requirements-dev.txt` edit, plus the
4a.5 normalization fixups to pre-existing files) using the `/development:commit`
flow with a suggested message like `Bootstrap project with quality and
security toolchain`. Whether pushing follows is the **Step 4e finishing
flow**'s decision — do not push here. **Never stage a `.claude/telemetry/`
path**: an earlier run's record sits there untracked, and a record is never
committed (*Emit the run's record*).

**Skip 4d when nothing was written.** If this run rendered, repaired,
generated or recorded nothing in the working tree — a **GitHub-side-only
gap-fill** (branch protection, secrets) or a no-drift **"toolchain is current"**
run, either one with no `approval:` recorded and no toolchain refresh written — there is nothing to commit: skip
4d (don't launch the commit flow against a clean tree) and, consequently, skip 4e (its precondition, below, fails too).

### 4e. Finishing flow — open the bot-authored PR

The blessed way to land the work is a **bot-authored PR with squash
auto-merge armed**, exactly as `/development:resolve-issue` finishes. This
mirrors that mindset for bootstrap deltas: after the Step 2 plan
confirmation, drive to an open PR without further per-step prompts.

**When this step runs — always, whenever there is a committable delta.** There
is no opt-in and no manual-PR path: a bootstrap that changed anything finishes
by opening the bot PR itself. This holds for **every** delta — a full initial
bootstrap the same as a State D gap-fill or a template-drift repair. The **Step
2 plan confirmation is the single consent gate**; after it, drive to the bot PR
with no further prompts. (A first bootstrap's larger blast radius needs no extra
gate here: the finishing flow only *opens* a bot PR with auto-merge *armed* —
auto-merge fires solely on green CI **and** approval, so shaky first-run CI
simply keeps it waiting; nothing merges recklessly, and nothing is ever handed
back for the user to push by hand.)

- **Precondition — a committable delta must exist.** 4e opens a PR only when
  Step 4d produced a commit (files were rendered, repaired, generated or
  recorded in the working tree). A **GitHub-side-only gap-fill** (branch
  protection, secrets — which by design *do not touch the working tree*) and a
  no-drift **"toolchain is current"** run, either one with no `approval:`
  recorded and no toolchain refresh written, commit nothing, so there is no PR to open: **skip 4e** and
  just report the GitHub-side reconciliation. Never manufacture an empty commit
  or a no-delta PR to satisfy this step.

**How it runs — delegate to `/development:open-pr`, never a hand-rolled PR:**

Follow the `/development:open-pr` procedure — mint the writer token, push the
branch **as the bot**, open the PR **as the bot**, then arm squash auto-merge
with branch deletion (`gh pr merge <n> --auto --squash --delete-branch` under
the bot token). The PR body follows open-pr's template (Type / Summary / Test
plan) and summarizes the bootstrap delta.

> **Never open the PR by hand.** Do **not** run a plain `gh pr create` under
> your own identity — that PR is self-authored (you can't approve it) and
> **auto-merge is never armed**, which is exactly the failure this step exists
> to prevent. The *only* PR-opening path is `/development:open-pr`. (open-pr
> itself calls `gh pr create` under the **bot** token with auto-merge arming —
> that is the delegated call, not a hand-rolled one.)

**The finishing flow lands a bot PR or nothing — never a user-authored PR.**
The writer App (the Claude Maintenance App) is the **prerequisite** of the
finishing flow, not an optional nicety: a bot-authored, auto-merge-armed PR is
the entire point, and a user-authored PR silently re-introduces the exact manual
merge this step exists to remove. So `/development:open-pr`'s own
degrade-to-user-authored fallbacks (writer App absent, and the #750
`workflows`-grant push rejection) are **not** acceptable outcomes here — when
open-pr would degrade, bootstrap fixes the prerequisite or stops. Handle each
bot-path blocker, in order:

1. **Writer App not registered / installed** → **offer to install it** with the
   same machinery the rest of bootstrap uses, chosen by what
   `claude-apps-owner.zsh status claude-maintenance` reports for this repo's
   owner:
   - `maintenance: not registered` with a `register-args:` line → run
     `register-claude-apps.zsh` with exactly those arguments (`--org <slug>`
     for an organisation), then `install-claude-apps.zsh --writer-only`
     (installs it on the repo, the `approval: human` extension);
   - exit 0 and the mint says `App is not installed on <repo>` — printed
     only for GitHub's own 404 (registered, not yet installed) → only
     `install-claude-apps.zsh --writer-only`; exit 0 with `GitHub rejected the
     … installation lookup` → `install-claude-apps.zsh --verify --fix`; with
     `Could not reach GitHub` (a network outage) → blocker 3, retry later;
   - `maintenance: key missing` → the `fix:` line's
     `install-claude-apps.zsh --verify --fix` (regenerates the key — never a
     re-registration, which would collide with the App's own name);
   - a `note:` line and no `register-args:` (a personal repo owned by another
     account), or exit 1 / 4 → blocker 3 below, relaying the note or stderr.

   Once installed, the finishing flow takes the bot path.
2. **Push rejected with the #750 stale `workflows` grant** → the App is
   installed but the installation hasn't accepted `workflows: write`; point the
   user at `install-claude-apps.zsh --verify` (it prints the re-accept steps).
   A re-accept, not a fresh install.
3. **The user declines / can't install, or any step through *opening* the PR
   still fails** → **stop and report the specific blocker as the outstanding
   action**, leaving the branch at the 4d commit. That committed delta lands
   later via **`/development:open-pr` on this branch** (which opens the bot PR
   straight from the existing commit) — never via a user-authored PR.

**Report the actual outcome — three cases (mind whether a PR now exists):**

- **Bot PR, auto-merge armed** (the blessed, expected outcome) → report the PR
  URL, that it's bot-authored, and that auto-merge is armed, then **continue to
  Step 4f**, which drives the cycle to merged: on an Approver-capable repo 4f
  awaits green CI and runs the local approver; on a human-only repo 4f skips and
  a human approves + merges.
- **Bot PR opened, but arming failed** (the PR exists — e.g. `allow_auto_merge`
  was never enabled because Step 4b's `branch-protection.sh` hit a 403 and
  continued) → report the PR URL and that auto-merge is **not** armed; the fix
  is to enable `allow_auto_merge` (re-run `branch-protection.sh` or the repo
  setting) and re-arm with `gh pr merge <n> --auto --squash --delete-branch`,
  or just approve + merge it. Do **not** send the user to re-run open-pr — the
  commit is already pushed, so its "no commits to PR" precondition would fail.
- **Blocked before a PR exists** (writer App not installed, #750 grant not
  re-accepted, or a push/create failure) → no PR was opened; name the specific
  blocker and its fix (install / `--verify` / the reported error), and say the
  4d commit stays on the branch to be landed via `/development:open-pr` once the
  blocker clears. Never report success when no bot PR exists, and never
  substitute a user-authored PR.

> **First-run CI vs secrets — the PR opens before the secrets exist, so
> re-trigger CI once they land.** On a **full initial bootstrap** the bot PR's
> first CI run happens here, *before* Step 4.5 stores `SONAR_TOKEN` /
> `SNYK_TOKEN` (or before the user completes the manual Step 5 secret steps), so
> the token-gated checks (Sonar, Snyk) will be **red on that first run**. This
> is expected and correct: the bot PR is open with auto-merge armed (the right
> end state), and armed auto-merge simply **waits** — nothing merges red. But a
> stored secret does **not** retroactively re-run a failed check, so whenever
> the secrets land (Step 4.5 automation below, or a manual Step 5 step)
> **re-trigger the PR's CI** so the now-available secrets take effect:
>
> ```bash
> "<skill-base-dir>/../maintenance/scripts/retrigger-pr-ci.zsh" --grace 0 <pr-number>
> ```
>
> Report this explicitly — "bot PR open, auto-merge armed; token-gated checks
> are red until you add the secrets in the checklist, then CI is re-triggered
> and it merges itself" — never a bare "it merges itself" that hides the
> secrets-then-retrigger dependency. (A **State D re-bootstrap** on an
> already-configured repo already has its secrets, so its first run is normally
> green and no re-trigger is needed.)

### 4f. Drive the approve → merge cycle (Approver-capable repos)

4e ends at "bot PR open, auto-merge armed" — but an armed PR still needs its
approving review, and on an **Approver-decentralized** repo the Approver runs
**locally** (the CI Approver was removed in #479), so a human-present bootstrap
session is the only place that review can happen. Bootstrap owns the drive here
— the same one the maintenance orchestrator's `merge-pr-cycle.zsh` performs — so
the run reaches a **merged** PR with no input after the Step 2 plan confirmation.

**Runs only when the repo's approval model resolved `approver` AND the Approver
is WIRED for it — detected from the resolved model and repo state, not from the
flag alone.** The
model is *Resolve the approval model*'s (#1684): a resolved `approval: human`
**skips this step** whatever else is on disk. The repo is wired when the
Approver policy/App is installed (**`.claude/approver-policy.md` present** —
from this run's §3e **or** a prior bootstrap) **and** an `{{APPROVER_LANG}}`
resolves (§3e: `python`/`java`/`swift`). This is the same condition 4e calls an
"Approver-capable repo" — one definition, not three.
**Otherwise skip cleanly, no drive** — a **human-only repo** (`approval: human`:
a plugin repo, a repo that recorded or chose it, or one whose owner has only the
writer; or one with no Approver policy / no-or-multiple Approver-capable
language) has a human approve, so report that the armed PR merges on their
approval and move on. The model is stable across machines because it is
**recorded**: a **State D re-bootstrap** of an already-wired repo resolves the
recorded `approval: approver` whatever this machine holds, so it still drives
its PR home. It also needs 4e to
have actually opened a bot PR with auto-merge **armed** (not the arming-failed or
blocked-before-a-PR cases — there's nothing to drive there). Never drive an
approver that isn't installed.

**When to run it** — the drive needs **green** CI, so run it at the point CI can
actually be green, which turns on whether **this run stored secrets *after* the
PR opened** (not on gap-fill vs full bootstrap):

- **CI can already go green** — the token-gated secrets (`SONAR_TOKEN` /
  `SNYK_TOKEN`) were already present when the PR opened (the common State D
  gap-fill case) → run it **now**, right after 4e.
- **This run stores secrets after the PR opened** — a full initial bootstrap,
  **or** a State D run whose gaps included **missing secrets** (State D's gap
  list explicitly can — see Step 1) → the bot PR's token-gated checks are red
  until those secrets land and CI is re-triggered, so **defer**: do not fail
  here; continue the bootstrap. The drive resumes once the secrets land and the
  re-trigger makes CI green — from **Step 4.5's re-trigger step** when its
  automation ran, or, if Step 4.5 didn't store secrets (preflight failed /
  non-macOS / automation degraded before storing secrets), from the
  **Step 5 checklist's secret + re-trigger item**, which surfaces the drive
  (`/development-<APPROVER_LANG>:approve <pr>` after green) as outstanding work.
  Either entry runs the same procedure below.

The procedure is the same from either entry point:

**1. Await CI settle — reuse the poller, never hand-roll `gh pr checks`:**

```bash
"<skill-base-dir>/../maintenance/scripts/await-pr-checks.zsh" <pr-number>
```

Exit 0 = settled (prints `… — GREEN|NOT-GREEN`, CANCELLED/STALE **neutral** per
the CLAUDE.md "green CI" definition — never re-derive it); 3 = timeout; 1 = gh
error.

- **GREEN** → go to step 2.
- **NOT-GREEN** → do **not** approve a red PR, and note that on an Approver repo
  **auto-merge will not fire on its own** — it still needs step 2's approval, so
  the drive must **return to step 1 once CI is green**. If the red is the
  token-gated checks still awaiting secrets (full initial bootstrap), this is the
  *defer* case: report "waiting on secrets — the drive resumes after Step
  4.5/Step 5 and the re-trigger," and **continue the bootstrap** (do not end the
  session). If the red is **`ops-conformance` on a repo where this run installed a
  canonical ops-api payload**, it is likewise *expected, not a blocker*: the
  payload's startup wiring is a Step-5 item bootstrap deliberately does not
  perform (it never edits entrypoints), so the surface is not serving yet — and
  the check is **not** a required context, so it does not gate the merge. **When
  that expected red is the ONLY thing in the fail bucket, treat the settle as
  GREEN for this drive and go to step 2** — run the approve. That is what makes
  the armed auto-merge fire on the contexts that do gate it; "report and carry on"
  alone would strand the PR open, because this red never clears in-session (the
  startup wiring is deliberately a post-merge Step-5 item, so there is no "return
  to step 1 once CI is green" to wait for). Note it beside the Step-5 wiring item.
  **Never** "fix" it by wiring the entrypoint yourself or by deleting the workflow
  this run installed. The do-not-approve-a-red-PR rule stands for every other red.
  Otherwise (a genuine failure) report the failing check as the blocker.
- **timeout (3) / gh error (1)** → report it and stop the drive (not the
  session); the resume command is **re-running this step** — `await-pr-checks.zsh
  <pr-number>`, then the approve in step 2. Do not loop.

**2. On GREEN, invoke the local approve skill, then verify the merge:**

```text
/development-<APPROVER_LANG>:approve <pr-number>
```

Its APPROVE verdict is the review the armed auto-merge is waiting for. **Then
confirm the merge actually completed** — but give armed auto-merge a moment: it
fires up to ~1 minute *after* the approving review lands, so an immediate check
usually catches it mid-merge. Re-check `gh pr view` a few times over that window:

```bash
gh pr view <pr-number> --json state,mergeStateStatus -q '.state + " / " + .mergeStateStatus'
```

- `state == "MERGED"` → report the PR **merged** (the blessed outcome).
- `OPEN` with `mergeStateStatus` **`CLEAN`/`UNKNOWN`** → not a hold — auto-merge
  is still computing/firing; **keep waiting** and re-check, don't report a
  phantom hold.
- `OPEN` with a **genuine hold** (`BEHIND`/`BLOCKED`/`DIRTY`/`UNSTABLE`, or it
  stays put past the window) → report that exact hold and the one action that
  clears it (`gh pr update-branch <pr-number>` for `BEHIND`; the failing/pending
  required check for `BLOCKED`/`UNSTABLE`; a conflict for `DIRTY`; and for a
  persisted `CLEAN`/`UNKNOWN` that never fired, verify the approving review
  landed and, if needed, re-arm `gh pr merge <pr-number> --auto --squash
  --delete-branch`). **Never report "merged" for an open PR.**

**3. Graceful degradation — distinguish the credits gate from a review verdict:**

- **Credits/billing gate** — the approve agent spawn dies with a *terminal API
  error* (e.g. `Usage credits are required for this model`) **before** any
  verdict. **Retry once.** If it fails the same way again, **stop the drive and
  report** the exact blocker and the one-line resume command
  (`/development-<APPROVER_LANG>:approve <pr-number>`) — never a silent stop.
- **Approver App not installed** — the wiring test keys on the **policy**
  (`.claude/approver-policy.md`), but the App install (Step 4e writer / Step 4.5
  approver) can have been declined, so a policy-present repo may still lack the
  App the approve skill needs to mint its token; the spawn then dies for lack of
  the App, not credits. **Do not retry** — report it as the blocker with the
  install action (`install-claude-apps.zsh`), then the resume command. (Same
  shape as the credits gate: stop the drive, report, resume once installed.)
- **REQUEST_CHANGES** — a genuine review verdict, **not** a spawn error. Do
  **not** retry. Report the requested changes; the PR stays open for the human,
  auto-merge still armed for when the fix lands and re-approval passes.

**"Stop the drive" ≠ end the session** — it means stop *this cycle* with a report
and continue the rest of bootstrap (Step 4.5/Step 5). Terminal states of the
drive: **merged**, or a **precise, actionable blocker report** (red CI + which
check, a merge hold + the clearing action, the credits gate + resume command, or
REQUEST_CHANGES + what to fix) — never a silent stop, never an approve on a red
PR, and never a "merged" claim without verifying `state`.

### 4g. Post-merge workspace closure (worktree runs) (#835)

When bootstrap ran inside a harness **worktree** (the `EnterWorktree` case), a
merged PR leaves a worktree and its main checkout behind — closing them was a
manual step the user had to ask for. The flow closes the workspace itself.

**Applies only when the run is in a worktree** (`git rev-parse
--git-common-dir` is outside the current toplevel — the #833 signal). In the
**main checkout** there is nothing to close: skip 4g.

**Runs once the PR has actually merged — from whichever step completed the
merge**, so it's reachable on every path: 4f driving it in-session
(Approver-wired gap-fill); 4f's **deferred** drive completing after Step
4.5/Step 5 stored the secrets and re-triggered CI (full initial bootstrap — the
deferred-4f step there ends by returning here); or a **human-only** approval
merging it later. Confirm the merge first (`gh pr view <pr> --json state` →
`MERGED`); **never close the workspace on an unmerged PR** — if you reach 4g in
sequence with the PR still open (deferred, or human-only), do **not** block:
leave the closure as the step that runs when the merge is confirmed (the
deferred-4f step reaches it, and a re-run performs it). On a re-run that opened
no PR of its own, find the PR by its branch (`gh pr list --head <branch> --state
all`).

Then, **operating from the main checkout** (you cannot remove the worktree you
are standing in — `cd` to the main checkout, `dirname` of `git rev-parse
--git-common-dir`, first):

1. **Sync the main checkout** to the merged commit:

   ```bash
   git -C "<main-checkout>" switch "<default-branch>"
   git -C "<main-checkout>" pull --ff-only
   ```

   If either fails — the main checkout has **uncommitted changes** (switch
   refuses) or its local default branch has **diverged** (`--ff-only` refuses) —
   **stop and report it**; do not `--force`, reset, or proceed to the removal
   against an unsynced main. The merge is safe on the remote; closure just needs
   a clean main the user resolves.

2. **Remove the worktree** (the squash merge's `--delete-branch` removed the
   **remote** branch; the local branch may linger harmlessly — `worktree remove`
   still succeeds, and you may `git -C "<main-checkout>" branch -D` it after):

   ```bash
   git -C "<main-checkout>" worktree remove "<worktree-path>"
   ```

   If the worktree still holds **uncommitted changes** (there should be none
   after a clean finish), do **not** `--force` silently — report them and let
   the user decide. If git refuses with `working trees containing submodules
   cannot be moved or removed` — the worktree holds the `styleguide/` submodule
   (§3k.5a) — run `git -C "<worktree-path>" status --porcelain`: when it prints
   nothing, repeat the removal with `--force`, which only this refusal
   sanctions; when it prints anything, report that instead. A linked docs
   repository's submodule (§3a.1) draws the same refusal and is handled the same way.
   Report the closed workspace: main synced, worktree removed.

## Step 4.5: Run Setup Automation (macOS + Homebrew only)

The bootstrap skill ships scripts that automate most of the manual steps in
`SETUP.md`. On a supported host they **run by default** — the Step 2 plan
approval is their consent, exactly as it is for the Step 4e/4f finishing flow
(the Step 2 plan template discloses the automation on its `Setup automation:`
line, so the approval names what it authorizes). There is no separate "do you
want to run the automation?" opt-in: preflight validates the host, and if it
passes, the per-tool automation runs. It is not prompt-free, though — the
interactions that remain are the irreducible ones: the external actions (the
SonarCloud browser import + token paste, the App-install click), the preflight's
own install/auth offers (brew install, `gh auth login`,
`register-claude-apps.zsh`), the setup scripts' own per-step Y/N confirmations
for high-consequence actions (self-hosted runner registration, Snyk auth), and
the per-asset confirmations kept elsewhere (the Step
4c build-file edits — Java and Python — the idempotency file-overwrite rule; see
the Step 4 intro for the authoritative retained set). Removing that separate
opt-in is this step's change; tightening the scripts' per-step confirmations is
out of scope here; the one confirmation that went away is the branch-protection
re-apply's, with the re-apply itself (#1769). The manual `SETUP.md`
path is the **degrade-on-failure** fallback, not a co-equal opt-out.

### Preflight check

Run the preflight script to validate the local toolchain and offer to brew-install
anything missing:

```bash
"<skill-base-dir>/scripts/preflight.sh" \
  --static-analysis "<static_analysis from resolve-tools.zsh — OMIT on the §3l IaC path>" \
  --vulnerabilities "<vulnerabilities from resolve-tools.zsh — OMIT on the §3l IaC path>" \
  --languages "<space-separated detected languages>" \
  --has-dockerfile "<true|false>" \
  --has-ko "<true|false — root .ko.yaml, #875>" \
  --iac-only "<the IaC topic on the §3l IaC path (kubernetes or opentofu), else false>" \
  --claude-approver "<true|false>"
```

Pass the **resolved** approval model as `--claude-approver` (*Resolve the
approval model*, #1684): `true` exactly when the full `install-claude-apps.zsh`
row below will run — `approval` resolved `approver` (recorded, chosen or
default) **and** an Approver-capable language resolves (§3e's
`{{APPROVER_LANG}}`) — so the preflight can verify the two Claude GitHub Apps
are registered locally and offer to run `register-claude-apps.zsh` when they
aren't; `false` otherwise, a plugin repo included, so it never demands an
Approver App nothing will install. A recorded `approval: human` passes `false`
even on a machine where both Apps are registered.

The script will:

1. Refuse to run on non-macOS hosts.
2. Refuse to run without Homebrew.
3. List missing tools (`gh`, `jq`, `pre-commit`, `gitleaks`, `semgrep`, plus
   per resolved tool: `sonar-scanner` for either analyser, `snyk` for `snyk`,
   `trivy` for `trivy` — whatever the visibility or Dockerfile; a `none`
   category requires nothing, #2121 — plus language-specific
   linters, plus `parallel` on claude-plugin repos — the bats review-loop gate
   parallelises via it, #980). With `--iac-only kubernetes` the list is `gh`, `jq`,
   `git` and the gate's tools (`helm`, `kustomize`, `kubeconform`,
   `kube-linter`, `kyverno`, `trivy`, `yq`) instead. With `--iac-only opentofu` it is `gh`,
   `jq`, `git`, `opentofu`, `tflint`, `trivy` and `conftest`.
4. Offer to `brew install` all missing pieces in one batch.
5. Verify `gh auth status`; offer to run `gh auth login` if not authenticated.
6. When `static_analysis` is `sonarqube`, `vulnerabilities` is `trivy`, or the
   repo has a Dockerfile (never with `--iac-only kubernetes` or `opentofu`): verify the Docker
   daemon is running and the docker compose plugin is present; offer to launch
   Docker.app if not.
7. When `--claude-approver true`: verify `python3` is present, verify both
   Claude Apps are registered locally **for the repo's owner** (the same
   `claude-apps-owner.zsh status` probe as the approval model's default, #1683), and
   offer to run `register-claude-apps.zsh` with exactly the missing Apps for
   that owner (`--org <slug>` for an organisation) when any is missing, then
   re-probe and stop unless the pair is now registered. It stops instead of
   offering a registration when none can help — an App that is registered
   but lost its Keychain key (the `fix:` line names
   `install-claude-apps.zsh --verify --fix`), or a personal repo owned by
   another account (the `note:` line) — and on a schema-1 `apps.json`, an
   unreadable Keychain or an unresolvable owner, with the helper's message.

If preflight fails (user declines installs, or non-macOS host), skip Step 4.5
entirely and go straight to Step 5 (manual checklist).

### Per-tool automation

If preflight passed, run the per-tool setup scripts — they are covered by the
Step 2 plan approval, not a separate opt-in prompt.

**Which script runs is decided by the resolved toolchain (#1769).** Each
operation has exactly one script, and each script runs under its own trigger —
read the triggers from `resolve-tools.zsh`'s `key=value` output
(`static_analysis`, `vulnerabilities`, `self_hosted_runner`), never from
visibility alone. Run them in this order, skipping each whose trigger does not
hold:

| Step 4.5 script | What it does | Runs iff |
| --- | --- | --- |
| `setup-sonarcloud.sh` | SonarCloud import walkthrough, org-slug resolution, Quality Gate (with the `Sonar way` fallback), `SONAR_TOKEN` | `static_analysis` is `sonarcloud` — public or private |
| `setup-sonarqube.sh` | `docker compose up`, health wait, Keychain admin password, project, analysis token, Quality Gate, `SONAR_TOKEN` + `SONAR_HOST_URL` | `static_analysis` is `sonarqube` |
| `register-runner.sh` | self-hosted runner download, registration, launchd service | `self_hosted_runner` is `true` |
| `setup-snyk.sh` | `snyk auth --auth-type=token`, `SNYK_TOKEN`, the GitHub-integration project import, the auto-Fix-PR and PR-status-check manual-step notices | `vulnerabilities` is `snyk` — whatever the visibility or Dockerfile |
| `enable-github-security.sh` | Dependabot alerts + automated security fixes always; secret scanning + push protection + Private Vulnerability Reporting iff public; the GitHub Advanced Security note iff private | every non-IaC repo |
| `install-claude-apps.zsh` | the Claude Apps install (the *`--claude-approver true` extension* below) | `--claude-approver` resolved `true` and an Approver-capable language resolves (§3e's `{{APPROVER_LANG}}`) |
| `install-claude-apps.zsh --writer-only` | the writer App install only (the *`approval: human` extension* below) | `approval` resolved `human` — a plugin repo, or a language repo that recorded, chose or defaulted to it — or resolved `approver` with no Approver-capable language resolving (#1684) — never on the §3l IaC path, whose writer App is Step 4e's offer |

A `none` category meets no trigger, so it runs no setup script (#2121): a private
repo with `static_analysis: none` and `vulnerabilities: trivy` runs
`enable-github-security.sh` alone. So a public SonarCloud + trivy repo runs `setup-sonarcloud.sh` and
`enable-github-security.sh` only (`trivy-fs` needs no account or secret), and a
private SonarCloud + Snyk repo runs `setup-sonarcloud.sh`, `setup-snyk.sh` and
`enable-github-security.sh` — no `register-runner.sh` and no
`setup-sonarqube.sh`, since neither of their triggers holds.

**No Step 4.5 step applies branch protection.** Step 4b is the only step that
applies it, once, with the resolved toolchain — or reports why it could not;
none of these scripts calls `branch-protection.sh`, so Step 4.5 never re-writes
the rule. Report Step 4b's actual outcome, a 403 fallback included, beside this
step's.

> **The §3l IaC path runs none of the per-tool steps.** Everything these
> scripts configure — the SonarCloud/SonarQube project, the Sonar gate,
> `SONAR_TOKEN`, Snyk auth and `SNYK_TOKEN`, the self-hosted runner —
> has **no consumer** on this path: §3l emits no
> `sonar-project.properties`, no `.snyk`, and no workflow that reads either
> secret. So on the IaC path:
> run no per-tool script — `enable-github-security.sh` included, which this
> path has never run (its toggles stay a repo-Settings choice) — and report that
> branch protection was already applied by Step 4b with `--iac-only kubernetes` (or `opentofu`) — **unless
> Step 4b exited 1 (whatever its message) or hit its
> 403 fallback**, in which case report it as
> **not** applied and carry Step 4b's outstanding Step 5 item (the rule **and**
> the merge settings) instead. Reaching this section is never itself evidence
> that the rule was written. (The
> `--claude-approver` extension below is likewise moot — a manifests repo has no
> Approver-capable language.) **Scope: this section only.** The *preflight
> check* above still runs, **with `--iac-only kubernetes` and neither toolchain flag**
> (`--iac-only opentofu` on the OpenTofu path) (`--static-analysis`, `--vulnerabilities`): it then requires `gh`, `jq`
> and `git` plus the gate's tools (`helm`, `kustomize`, `kubeconform`,
> `kube-linter`, `kyverno`, `trivy`, `yq`; with `--iac-only opentofu`,
> `opentofu`, `tflint`, `trivy` and `conftest`) — what `make lint` and the pre-push
> hook run locally — and none of the language-app scanners, so its one
> all-or-nothing install prompt carries nothing this path leaves unused.
> Declining it is a preflight *failure*, which by the rule above skips Step 4.5:
> CI's `gate` still gates, but `make lint` and the hook refuse on the first
> missing tool, so say so in the report. `--iac-only <topic>` also skips preflight's
> Docker-daemon check, which exists for image/Trivy/SonarQube consumers this path
> never emits.

**The invocations**, each run from the target repo's root and only under its
trigger above:

```bash
# static_analysis = sonarcloud
"<skill-base-dir>/scripts/setup-sonarcloud.sh" \
  --project-key "<PROJECT_KEY>" \
  --org-key "<ORG_KEY>" \
  --project-name "<PROJECT_NAME>"

# static_analysis = sonarqube
"<skill-base-dir>/scripts/setup-sonarqube.sh" \
  --project-key "<PROJECT_KEY>" \
  --project-name "<PROJECT_NAME>"

# self_hosted_runner = true
"<skill-base-dir>/scripts/register-runner.sh"

# vulnerabilities = snyk
"<skill-base-dir>/scripts/setup-snyk.sh"

# every non-IaC repo
"<skill-base-dir>/scripts/enable-github-security.sh" --visibility "<public|private>"

# --claude-approver resolved true and an Approver-capable language resolves
"<skill-base-dir>/scripts/install-claude-apps.zsh"

# approval resolved human, or approver with no Approver-capable language resolving
"<skill-base-dir>/scripts/install-claude-apps.zsh" --writer-only
```

`enable-github-security.sh` is the one script that takes visibility, because
GitHub prices the features it toggles per visibility, not per tool.

**A slug `setup-sonarcloud.sh` patched must reach the PR.** When the SonarCloud
org slug differs from the GitHub owner, the script rewrites
`sonar.organization` in `sonar-project.properties` — in the working tree, after
Step 4e already pushed the bot PR. So when `git status` shows that file modified
after the script ran, land it the way Step 4a.5 lands its late fixups (push to
the open bot PR branch, or a `chore/` delta once it has merged) **before** the
CI re-trigger below; otherwise the re-triggered SonarCloud check runs on the
unpatched slug and stays red.

What remains interactive, script by script: `setup-sonarcloud.sh` opens
SonarCloud for the one-time import (the only browser action it needs) and waits
for the user-token paste; it best-effort creates and assigns the "Zero
Tolerance" Sonar Quality Gate and falls back to `Sonar way` on SonarCloud free
(custom-gate assignment is paywalled — see *Guiding Principles → Zero Tolerance
standard* for the layered-enforcement model). `setup-sonarqube.sh` needs no
input: it stores the generated admin password in the macOS Keychain (`security`
command, service `sonarqube-local-admin`), and custom gates are unrestricted on
self-hosted SonarQube CE. `register-runner.sh` asks Y/N before registering the
runner. `setup-snyk.sh` asks before running `snyk auth --auth-type=token`
(token mode, not OAuth — GitHub Actions cannot refresh OAuth) and, when the
Snyk org has no GitHub integration yet, opens its integrations page and asks
again, up to three times.

If a script fails — or the user declines one of its irreducible external
actions (the SonarCloud import / token paste, Snyk auth, the runner
registration, which `register-runner.sh` declines with exit 0) — degrade **that
script's tool only** to its `SETUP.md` section, with a clear one-line reason, and
carry on with the next table row whose trigger holds: the scripts are
independent, so a declined Snyk auth never skips `enable-github-security.sh` or
the Apps install. A declined runner falls back to SETUP.md's runner section (3.3), and Step 5 names it as
why the self-hosted checks stay queued. An `install-claude-apps.zsh` that fails,
or whose App-install click the user declines, has no `SETUP.md` section, so
report it as an outstanding Step 5 item naming the command; the
no-Approver-language skip (below) is not outstanding work and gets no Step 5
item. Degrading ends
the failed script only; it does **not**
skip the re-trigger + deferred-4f-drive blocks below — those still run **iff this
run stored any token-gated secret before failing** (the re-trigger's
precondition). If the failure came *before* any secret was stored, leave both to
the Step 5 checklist (no secrets means nothing to re-trigger). This is the fallback path, not a routine
opt-out: on a supported host the automation otherwise runs to completion.

**After automation stores the secrets, re-trigger the finishing-flow PR's CI.**
If Step 4e already opened the bot PR (the normal case — 4e runs before this
step), its first CI run predates these secrets, so its token-gated checks
(Sonar, Snyk) are red. Now that `SONAR_TOKEN` / `SNYK_TOKEN` are stored,
re-trigger the PR's CI so they re-run green and armed auto-merge can fire:

```bash
"<skill-base-dir>/../maintenance/scripts/retrigger-pr-ci.zsh" --grace 0 <pr-number>
```

(When **no secrets were stored this run** — the common State D re-bootstrap,
where they already existed — the first CI run was already green, so there is
nothing to re-trigger and the 4f drive, if any, already ran right after 4e. This
step applies only when *this run* stored secrets after the PR opened, whatever
the state.)

**Then run the deferred Step 4f drive.** On an **Approver-wired repo** (per 4f's
repo-state test — a resolved `approval: approver` + `.claude/approver-policy.md`
present + a resolvable `{{APPROVER_LANG}}`, *not* `--claude-approver` on this
run), Step 4f deferred its
approve → merge cycle until the secrets landed and CI could go green. Now that
the re-trigger has run, **return to Step 4f** and run its await → approve →
verify procedure so the PR reaches **merged**. (This is the completion for any
run that stored secrets after the PR opened — a full initial bootstrap **or** a
State D run whose gaps included missing secrets. A run that stored **no** secrets
already ran 4f right after 4e; a human-only repo has no 4f to run.) Once it
merges, **run Step 4g** if this is a worktree run — the workspace closure belongs
at the end of whichever path completed the merge.

### `--claude-approver true` extension

When `--claude-approver` resolved `true`, Step 4.5 runs the Claude Apps install
as its last per-tool step (the *Per-tool automation* table), directly — no
setup script wraps it, so it runs whatever the toolchain and visibility — but
only when an Approver-capable language resolves, and never on the §3l IaC path.
When none resolves, skip it here without asking: §3e's *No-approver-language
skip* already warned the user and took their choice, and Apps no approve skill
would ever invoke are never installed. The step is:

```bash
"<skill-base-dir>/scripts/install-claude-apps.zsh"
```

which (idempotent):

- Reads the App IDs and private keys registered for **the repo's owner**
  (`owners[<owner>]` in `~/.config/claude-plugins/apps.json`, Keychain
  services `claude-plugins.<owner>.<app>` — populated by
  `register-claude-apps.zsh` in Phase 0, #1683).
- Opens `https://github.com/apps/<slug>/installations/new` per App so the
  user installs both Apps on the current repo.
- Stores **no repo secrets or variables** (#476/#498) — both identities
  mint their tokens locally from the Keychain. On a repo bootstrapped
  before #476 it flags the leftover CI-era secrets/variables;
  `--verify --fix` deletes the unambiguous ones.

### `approval: human` extension — install the WRITER App

When `approval` resolved `human` (#1684) — every plugin repo (`--claude-plugin
true`), and any language repo that recorded, chose or defaulted to it — the repo
is **human-only approval** (no Approver — §3e rendered nothing). The same
holds, for now, for an `approver` repo §3e warn-skipped because no
Approver-capable language resolves. Instead, install just the **writer** (the
Claude Maintenance App) so Claude's PRs are bot-authored and the human can
approve them. After the per-tool steps, delegate to:

```bash
"<skill-base-dir>/scripts/install-claude-apps.zsh" --writer-only
```

which installs **only** the Maintenance App on the repo (no Approver, no
`ANTHROPIC_API_KEY`, no repo secrets — `/development:open-pr` mints the writer
token locally from the Keychain). It never runs beside the full install: the two
table rows split the resolved model, and exactly one of them holds — this one
also for an `approver` repo whose Approver §3e warn-skipped for want of an
Approver-capable language, so that repo still gets its writer. Like every
per-tool step it never runs on the §3l IaC path, whose writer App is Step 4e's
offer.

The result: `/development:open-pr` opens PRs authored by
`claude-maintenance-<owner>[bot]`; the human approves; squash auto-merge +
branch deletion (the repo settings Step 4b configured). If the Maintenance App
isn't registered for this repo's owner yet, `install-claude-apps.zsh
--writer-only` stops naming the exact register command
(`register-claude-apps.zsh [--org <slug>] --apps claude-maintenance`) — run it,
then re-run the install. (The Step 4.5 preflight does not check the writer: its
Claude Apps block runs only when the full install's row holds, and this install
runs exactly when it does not.)

## Step 5: Print the Manual-Setup Checklist

Print a clear, ordered checklist of everything the user **still** has to do
manually — i.e., only the steps that automation didn't cover (a step that failed
or degraded to manual, or an irreducible external action not yet done). If
automation in Step 4.5 ran end-to-end, this checklist may be very short.
Reference `SETUP.md` for full details. **On the §3l IaC path, scope that
reference**: SETUP.md's SonarCloud/SonarQube, Snyk and secret-storage sections
describe artifacts this path never emitted, so cite only the sections the
checklist itself names — its branch-protection section carries the IaC context
list for exactly this reason.

**The report names the approval model** (#1684) wherever it was resolved: the resolved
`approval:` value and its source, as the plan showed it. For `approval: human`
it also says that **no Approver policy was written** — a human approves each PR
and armed auto-merge then merges it — and, when a `.claude/approver-policy.md`
from an earlier bootstrap is still on disk, that it was left untouched and no
longer wires the Approver.

**The report lists a sole-Go repo's leftover folded CI** (#2617). A re-run
deletes no file, so a repo bootstrapped before §3b's sole-Go subtraction may
still carry the workflows and jobs its gate now runs. Run, from the repository
root:

```bash
"<skill-base-dir>/scripts/sole-go-leftovers.zsh" --repo . --visibility <public|private> \
  --docker <true|false>
```

Quote its output verbatim under a **Leftover folded CI (removal: #2126)**
heading. Omit the heading when the output is empty, as it always is for a repo
that is not sole-Go. Exit 2 is your own malformed call: fix it and re-run. On
exit 1, say under that heading that the leftover check could not run, quoting
its stderr.

**The report relays the styleguide step's line** (§3k.5a, #3016) whenever the
step ran: `styleguide-submodule.zsh`'s one status line, verbatim — the `added`,
`present`, `skipped` (naming `--styleguide-repo`) or `failed` line, the last
naming the URL and the reason — plus, on `added` or `present` in a repo that keeps its own Renovate
config, the line `styleguide: submodule bumps are not configured — this repo keeps its own Renovate config`.
A `skipped` or `failed` line is an outstanding item; an `added` or `present`
line is reported once and is not a TODO.

**The report names a stopped docs link** (§3a.1, #3355): when
`link-reference-docs.zsh check` or `apply` stopped, one outstanding item names the URL and
the reason from its stderr line, and says that no `CLAUDE.md` section was
appended.

> **Key the checklist item on Step 4e's actual outcome — and always point at
> the blessed finish (the bot PR), never a manual "push and open a PR
> yourself."** Five cases:
>
> - **4e opened a bot PR with auto-merge armed, and Step 4f already merged it**
>   (gap-fill, or 4f ran after Step 4.5's re-trigger) → the work landed; omit any
>   PR/merge item.
> - **Bot PR armed but Step 4f hasn't completed** (deferred, or it ran and
>   stopped on a blocker) → key it on the repo's approval model **per 4f's
>   repo-state test** (a resolved `approval: approver` + `.claude/approver-policy.md`
>   present + a resolvable `{{APPROVER_LANG}}`), not this run's `--claude-approver`
>   flag. **Human-only repo** (`approval: human`, a plugin repo, or no Approver
>   policy / no-or-multiple Approver language): "approve PR #N — armed auto-merge
>   then merges it." **Approver-wired
>   repo whose 4f drive was deferred** (this run stored secrets after the PR
>   opened — a full initial bootstrap **or** a State D run with missing-secret
>   gaps — and Step 4.5 didn't run the drive): **keep** "after the secrets +
>   re-trigger item below, run the Step 4f drive — `await-pr-checks.zsh <pr>` then
>   `/development-<APPROVER_LANG>:approve <pr>` — so it merges" (an Approver repo
>   does **not** "merge itself" on the arm alone; it needs that local approval).
>   **Approver-wired repo whose 4f drive stopped on a blocker** (credits gate,
>   REQUEST_CHANGES, or a genuine red): carry 4f's own terminal blocker report as
>   the outstanding item (its resume command / the requested changes / the
>   failing check).
> - **Bot PR opened but arming failed** (the PR exists, auto-merge not armed) →
>   **keep** "enable `allow_auto_merge` (re-run `branch-protection.sh`) and
>   re-arm `gh pr merge <n> --auto --squash --delete-branch`, or approve +
>   merge PR #N." (Do not tell the user to re-run open-pr — the PR already
>   exists.)
> - **Blocked before a PR exists** (writer App not installed, #750 grant not
>   re-accepted, or a push/create failure) → **keep** "clear the blocker
>   (install the writer App / re-accept via `install-claude-apps.zsh --verify` /
>   fix the reported error), then run `/development:open-pr` on the bootstrap
>   branch to land the 4d commit as a bot PR." (Never a user-authored-PR item.)
> - **4e was skipped because there was no committable delta** (GitHub-side-only
>   gap-fill, or a no-drift "toolchain is current" run, either one with no
>   `approval:` recorded and no toolchain refresh written) → nothing was staged
>   and nothing is outstanding on the PR axis; **omit** the item entirely.
>
> **Only list genuinely outstanding work.** A checklist item is a TODO the
> user must act on — never a status report. Do **not** render an
> already-satisfied check (e.g. "nebula-release already applied ✅",
> "Spotless + JaCoCo already wired") as a `☕` follow-up; if it's done,
> it doesn't belong here at all. In particular: the Java build-plugin
> wiring (Spotless + JaCoCo + generated-sources exclude) is handled by
> **Step 4c** — include it here **only** when the user *declined* 4c or it
> was rolled back, as: "☕ Wire Spotless + JaCoCo into `build.gradle.kts`
> (CI + the pre-push coverage hook fail until you do)." If the user declined
> the Step 4c **Groovy→Kotlin conversion**, lead with that as a *blocking*
> item: "⛔ Convert `build.gradle` → `build.gradle.kts` —
> `/development:maintenance` will refuse to run until you do (family policy:
> Kotlin DSL only)." The nebula / full-gRPC / dependency-locking
> recommendations appear here only when actually missing (per the gating in
> *Java-specific recommendation*). If the user **declined the base-image
> bump** the Docker pre-flight proposed (or the freshness check couldn't
> run), lead the Docker items with: "⚠️ Base image `<tag>` is stale — the
> first `image` scan will likely fail on already-patched CVEs; bump the
> `FROM` pin to clear it." If the §3h **Pages-source enablement failed**
> (token lacks repo admin), include: "Enable GitHub Pages with Source:
> GitHub Actions (Settings → Pages) — `docs deploy` fails until you do."

Compose the list from the **resolved toolchain** (#1670), as `SETUP.md` is:
the SonarCloud items only with `sonarcloud`, the Snyk items only with `snyk`. A
`none` category contributes **no** item (#2121) — nothing is outstanding for a
deferred tool; instead name each deferred category once, pointing at `SETUP.md`'s
*Deferred tools* section for how to add it later.
Example for the public default toolchain (sonarcloud / snyk / codeql):

```text
NEXT STEPS:
1. Create a SonarCloud account → import this repo → copy SONAR_TOKEN.
2. Sign up for Snyk → copy SNYK_TOKEN.
3. In GitHub repo Settings → Secrets and variables → Actions:
   - Add SONAR_TOKEN
   - Add SNYK_TOKEN
4. SonarCloud paid plan: create the "Zero Tolerance" Quality Gate (see
   SETUP.md) and assign it. **SonarCloud free: skip this step** — custom-gate
   assignment is paywalled; the CI `coverage-floor` step + `Sonar way` gate
   together carry the standard (see *Guiding Principles* for details).
5. Enable Snyk auto-Fix-PRs in the Snyk UI (SETUP.md section 2b.2) — one-time
   UI step (Snyk org → Integrations → GitHub → Edit Settings → toggle on).
   Required because Snyk's API gates this behind paid plan; UI is the only
   path on free.
6. After the secrets above are in place, re-trigger the open bot PR's CI so the
   token-gated checks (Sonar, Snyk) re-run with them:
   `<skill-base-dir>/../maintenance/scripts/retrigger-pr-ci.zsh --grace 0 <pr>`.
7. **Approver-wired repo only** (per 4f's repo-state test — `approval: approver`,
   `.claude/approver-policy.md` present + a resolvable `<APPROVER_LANG>`, not this
   run's flag): once that CI is
   green, run the deferred **Step 4f** drive — `/development-<APPROVER_LANG>:approve <pr>`
   — so the armed PR gets its local approval and merges. (Human-only repos skip
   this — a human approves instead.)
8. **Worktree runs only**: once the PR has merged (step 7, or a human's
   approval), run **Step 4g** — sync the main checkout and remove the worktree.
```

> The Step 4e finishing flow already opened the bot PR with auto-merge armed —
> there is **no** "push the branch and open a PR" step. On a first bootstrap the
> token-gated checks are red until the secrets above are added, so step 6
> re-triggers CI once they are. What merges it then depends on the approval
> model: a **human-only** repo merges on the human's approval; an
> **Approver-wired** repo needs step 7's local approve (armed auto-merge alone
> won't merge it). The list is only the secrets/UI setup, the re-trigger, and
> (Approver repos) the approve drive that are genuinely outstanding.

For a SonarQube toolchain (`static_analysis: sonarqube` — self-hosted) the
checklist replaces the SonarCloud items with:

- Start SonarQube: `cd infra/sonarqube && docker compose up -d`
- Register self-hosted runner (see `infra/github-runner/README.md`).
- Mint SonarQube project token, store as `SONAR_TOKEN` secret.

For a **Go primary** (#2122) the checklist adds, each only when it is genuinely
outstanding:

- (unless Step 4a's gate ran its Go stages, not `skip format — no Go package yet`, and its
  install-iac-hooks.zsh exited 0 or found the hook already wired) Run `make setup`
  — it wires `core.hooksPath`, then installs the gate's pinned tools — then the gate command
  (`make check` unless one is recorded), which the pre-push hook runs on every
  push from then on. First install `pre-commit` if Step 4a found it missing, and
  merge the `check`, `hooks` and `setup` targets and the variables they read from
  languages/go/Makefile.tmpl if the `Makefile` merge was declined.
- (only when Step 4a found core.hooksPath already `hooks` and the gate failing)
  The pre-push hook IS wired and rejects every push until the gate command
  passes in this clone.
- (only when §3d skipped the `go get -tool` pins, as on a repo with no `go.mod`
  yet) Pin the gate's Go tools: the `go get -tool` commands §3d names.

For the **IaC path** (§3l — the kubernetes topic marker or the opentofu topic marker with an empty RESOLVED language set
and no other `primary:` recorded; a recorded
`primary: kubernetes` or `primary: opentofu` never grants this path on its own — #1193; a marker-less
repo reaches it only through Q4's empty-repo confirmation)
Step 4b already required the topic workflow's `gate` check (`kubernetes-ci.yml` or `opentofu-ci.yml`) via
`--iac-only <topic>`, so branch protection is **not** an outstanding item. What the
checklist carries instead is what the user cannot infer — **unless
Step 4b hit its 403 fallback** (no admin permission), in which case the general
rule wins and the manual branch-protection setup IS an outstanding item, listed
with the `gate` context — and so are the two repo merge settings (Allow
auto-merge, Automatically delete head branches), since the script exits before
applying them. **Or unless Step 4b exited 1** (whatever its message — a #1606
or #1641 refusal, or a failed API call): then
neither the rule nor the merge
settings were applied, and that is an outstanding item quoting the script's
message — fix what it names, then re-run `branch-protection.sh`:

```text
- (only when Step 4b applied the rule — not after it exited 1, whatever its
  message, or hit its 403 fallback) The required `gate` check shows as "expected" in Settings → Branches
  until the first PR runs the workflow. That is normal; the rule is already
  valid.
- (unless Step 4a's install-iac-hooks.zsh ran and exited 0, or found the hook
  already wired) The pre-push hook is NOT wired: run `make hooks` once the gate
  command (`make lint` unless one is recorded) passes in this clone — merging
  the lint and hooks targets of iac/Makefile.tmpl (kubernetes) or
  opentofu/Makefile.tmpl (OpenTofu) first if the Makefile merge was
  declined.
- (only when Step 4a found core.hooksPath already `hooks` and the gate failing)
  The pre-push hook IS wired and rejects every push until the gate command
  passes in this clone.
- (only on a confirmed empty repo) Until a chart, kustomization or Argo CD
  resource is committed, every bootstrap re-run asks Q4 and the empty-repo
  confirmation again.
- This repo has no application language, so the language-app gates were not
  generated: no quality-public/private workflow, no CodeQL, no Sonar project,
  no .snyk, no .pre-commit-config.yaml. The local gate is `make lint`, the same
  command CI's `gate` runs. Add a language later and re-run bootstrap to pick
  the language gates up — a detected language takes the repo off this path even
  though `.maintenance.yml` records `primary: kubernetes` (or `primary: opentofu`
  — print the one this run recorded). Expect that re-run to
  REPLACE the `gate` context with the language-app set, which show as
  "expected" until that language's workflow first reports.
- (only when the repo carries a Dockerfile) That image is NOT scanned in CI:
  the image build/scan/sign jobs live in `quality-*.yml`, which this path does
  not emit. Build and scan it yourself, or add the language whose pipeline owns
  it.
```

### Emit the run's record (#1229)

The last action of every run, **after** the checklist is printed — and, on an
early stop, the one action taken before stopping. It comes after 4d, so the
commit never carries a `.claude/telemetry/` path; bootstrap **never** edits
`.gitignore` for telemetry. Skip it only when `start` failed. Write the facts
kept since the start (*Telemetry — stamp the run's start*) to
`<scratch>/bootstrap-state.json`:

```json
{ "mode": "fresh", "target_repo": "acme/billing", "visibility": "private",
  "languages": { "primary": "java", "auxiliary": ["go"] },
  "topics": [], "interfaces": ["rest"],
  "host": { "os": "macos", "homebrew": true },
  "steps": { "common_artifacts": "written", "build_script": "failed" },
  "files": [ { "path": "README.md", "step": "common_artifacts", "disposition": "written" },
             { "path": "build.gradle.kts", "step": "build_script", "disposition": "failed" } ],
  "github_state": { "branch_protection": "applied", "secrets": "applied",
                    "sonar_project": "refused", "apps_installed": "already_present" },
  "stack": "resolved", "early_stop": null, "approve_merge": null, "pr": 412 }
```

- `mode` — `gap_fill` on a re-run over a repo a prior bootstrap already stamped
  (a provenance marker, Step 3.6, or its `.maintenance.yml` on disk), else
  `fresh` — a first bootstrap through State D's missing-file render included.
- `target_repo` — the `owner/name` this run bootstrapped (`null` before it has a
  GitHub remote); `visibility` — `public` | `private`, `null` if never decided.
- `languages` — `{primary, auxiliary}`: the declared primary and every other
  detected language; `{primary: null, auxiliary: []}` whenever no stack
  resolved. `topics` — the topic name of each `is_<topic>` key the final,
  user-confirmed detection (the one §3h reads) reports `true` (`is_kubernetes`
  → `kubernetes`); `interfaces` — the `interface` of each of its `interfaces`
  entries, `library` included.
- `host` — leave it as you like: `emit` takes it from the run file.
- `steps` — one key per **applicable** step — one the run reached with its
  trigger present; a step it stopped before is absent, never `skipped` (#2226)
  — from this closed list:

  | Key | SKILL.md heading |
  |---|---|
  | `common_artifacts` | 3a. Common artifacts |
  | `toolchain_artifacts` | 3b. Tool-scoped artifacts |
  | `quality_workflows` | 3c. The quality workflows are composed per tool |
  | `container_publishing` | Container image publishing |
  | `language_fragments` | 3d. Per-language fragments |
  | `approver_artifacts` | 3e. Claude Approver artifacts |
  | `language_artifacts` | 3f. Language-specific bootstrap artifacts |
  | `acceptance_workflow` | 3g. Acceptance-test workflow |
  | `docs_machinery` | 3h. End-user docs machinery |
  | `api_contracts` | 3i. API contracts machinery |
  | `anti_corruption_adapter` | 3j. Multi-major anti-corruption adapter |
  | `contract_consumer` | 3k. API contract-consumer machinery |
  | `react_overlay` | 3k.5. React overlay, 3k.5a. Styleguide submodule, 3k.7. Shell overlay, 3k.8. Canvas overlay, 3k.9. Remote overlay, and 3k.10. MFE conformance |
  | `react_query` | 3k.6. React Query binding |
  | `iac` | 3l. Infrastructure-as-code repos |
  | `composition` | 3m. Composition repos |
  | `provenance_markers` | Step 3.6: Stamp provenance markers on tracked files |
  | `git_hooks` | 4a. Install git hooks |
  | `build_script` | 4c (Java). Build script |

  Its value is the **worst** disposition among that step's `files` entries, by
  `failed` > `skipped` > `merged` > `written` > `already_present`; a step with no
  entry is `skipped` — it chose not to write. A step that failed before writing
  anything — a gate rejection, a refused scaffold, a render that exited non-zero
  — is one `failed` entry for the file it would have written: the Maven refusal
  at the Java build-system gate is `{"path": "build.gradle.kts", "step":
  "build_script", "disposition": "failed"}`.
- `files` — the per-file entries. They are builder input only: the record
  carries their counts, never a path.
- `github_state` — each of `branch_protection` (4b), `secrets`, `sonar_project`
  and `apps_installed`, recorded wherever the target was done — State D's
  gap-fill, 4e's writer install or Step 4.5: `applied`, `already_present`,
  `skipped` (not run; on a host Step 4.5 cannot run on, `secrets`, `sonar_project`
  and `apps_installed` are `skipped`, the one value the builder takes there),
  `refused` (the API
  answered 401 or 403 — missing credentials or admin rights) or `failed` (any
  other error).
- `stack` — `resolved` once the primary is known — as `{{PRIMARY}}` determines
  it (the placeholder table in Step 3: a language detected or answered at Q4,
  `claude-plugin`, §3l's `kubernetes` as Q4's IaC answer), as §3m's
  `composition` (the request that enters that path), or as an existing
  `.maintenance.yml` records it — and `languages.primary` is that primary;
  `none` when detection and Q4 resolved no primary; `detection_failed` when
  `detect-stack.sh` aborted; `not_reached` for a precondition stop before the
  primary is known (several detected languages, none yet declared), and for the
  composition guard's stop, which declares nothing.
- `early_stop` — `null` unless the run stopped at `plan_declined`, `detection`
  (`stack` is `none` or `detection_failed`) or `precondition`; a run a failed
  step ended keeps `null` — its `failed` entry is the record.
- `approve_merge` — the 4f drive's terminal state: `merged`; `request_changes`,
  `red_ci`, or `retry_exhausted` (the credits gate failed its one retry); or
  `pending` for a PR left open any other way (deferred, human approval, a merge
  hold, the Approver App missing) — a human-only repo's armed PR included; `null`
  only when 4e opened no armed bot PR (arming failed, blocked before a PR, no
  delta to commit).
- `pr` — the PR 4e opened, else `null`.

Then emit, with `--repo-dir` the main checkout noted at the start:

```bash
"<skill-base-dir>/scripts/bootstrap-telemetry.zsh" emit \
  --run-file <scratch>/bootstrap-run.json --state <scratch>/bootstrap-state.json \
  --repo-dir "<the target's main checkout>"
```

The builder folds the outcome — `failed` > `escalated` > `parked` > `success`,
first match wins — so never pick it yourself. **Telemetry is never fatal**: past
argument parsing `emit` exits 0 whatever happens; on any failure (a refused
state, an absent or failing emitter, a run already emitted) it prints one
`bootstrap record NOT emitted` advisory and appends nothing. Relay that line and
carry on — what the run wrote, reconciled and reported stands. An exit 2 is your
own malformed call: fix it and re-run once; a second costs the record.

## Important Rules

- NEVER overwrite a user's file without explicit confirmation.
- The **only** push bootstrap makes is the Step 4e finishing flow's — **as the
  bot**, to a PR branch, to open the auto-merge-armed PR. It is the normal end
  of every run that produced a committable delta, not an exception: the **Step 2
  plan confirmation is the consent** (it discloses the commit → bot PR →
  auto-merge, so confirming the plan authorizes the push). This *replaces* the
  old "never push unless the user asks" stop-at-staged behavior — confirming the
  plan **is** the ask. The genuine NEVERs are narrower: **never** push under the
  user's identity (the writer App is a prerequisite — installed when absent,
  never bypassed with a user-authored PR); **never** push before the Step 2
  confirmation; and a run with **no committable delta** (a GitHub-side-only
  gap-fill, or a no-drift "toolchain is current" run, either one with no
  `approval:` recorded and no toolchain refresh written) pushes nothing, because
  there is nothing to land.
- NEVER commit secrets or tokens to the repo. All credentials go to GitHub
  Actions secrets only.
- If the visibility detection fails or `gh` is not authenticated, ask the user
  directly; do not guess.
- The Zero Tolerance standard is non-negotiable. See *Guiding Principles →
  Zero Tolerance standard* for the layered-enforcement model and `SETUP.md`
  for the Sonar gate API recipe.
- Self-hosted runners are **only** used for private repos. Never configure a
  self-hosted runner for a public repo (forks can run arbitrary code).
