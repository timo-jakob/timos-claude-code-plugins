# Maintaining this plugin repo

Five things live here: **who holds the CISO role**, **per-merge plugin version bumps** (critical, every PR
that changes plugin content), a **quarterly template refresh** (slower-paced,
the original purpose of this doc), **hunting load-dependent flakes** in the bats
suite, and the **propagation-invariant pattern**
plus the registry of invariants in force — a repo-wide testing convention rather
than a template task, at the end of this file, which two bats suites assert
against.

> **Writing or moving documentation?** See the
> [Authoring guide](docs/how-to/authoring-guide.md) for where each kind of page
> belongs (the Diátaxis buckets) and the repo-specific docs mechanics — nav
> registration, strict link checking, and the generated command/agent reference
> (don't hand-edit `docs/reference/commands.md` or `agents.md`).
>
> **Adding a repo type?** It needs a `resolve-profile` skill in its plugin —
> `development-<repo_type>/skills/resolve-profile/SKILL.md`, carrying the six
> contract headings — so `/development:resolve-issue` loads that type's driver
> rules at §1b instead of accreting them in the shared conductor (ARCHITECTURE.md,
> *Resolve profile contract*).

## Who holds the CISO role

Timo Jakob (`timo-jakob`), the maintainer, holds the CISO role for this repo, since 2026-12-19 and until someone else
takes it. The [product charter](docs/product/charter.md) says what the role owns (V-12) and what it signs (S-9). When
the holder changes, update this section in a pull request.

## Per-merge: bump plugin versions whenever you change a plugin

**Every PR that modifies content under `<plugin>/`** (a SKILL.md, an agent
file, a script, anything Claude Code loads at plugin install time) must
bump that plugin's `version` field in **both**:

- `<plugin>/.claude-plugin/plugin.json`
- `.claude-plugin/marketplace.json` (the entry for that plugin)

SemVer-ish:

- **Patch** (`1.1.0 → 1.1.1`) — bug fix in an existing SKILL, agent, or
  script. No new capability.
- **Minor** (`1.1.0 → 1.2.0`) — new agent, new skill, new script, or a
  meaningful behavior change in an existing one.
- **Major** (`1.x → 2.0.0`) — breaking change to a plugin's external
  contract (input schema, response shape, expected file layout).

**One plugin-local override.** A plugin whose version prefix is pinned to a
**shipped-slice label** moves only its patch digit until the slice itself grows,
whatever the table above would say. **Membership is a condition, not a list**:
any plugin whose `tests/<topic>-plugin-skeleton.bats` asserts a version prefix
is under it, because that assertion is what reds when the label and the manifest
disagree. Today three are — `development-kubernetes` (`0.3.`),
`development-opentofu` (`0.3.`) and `development-composition` (`0.2.`) — each
with its label reproduced in `README.md` and `docs/reference/plugins.md`. So a
`development`-side story that also edits that plugin's review SKILL.md takes a
patch there and a minor in `development` — moving its minor means moving both
label sites in the same PR, and the test enforces it.

**Why this matters.** Claude Code caches plugins by version in
`~/.claude/plugins/cache/<marketplace>/<plugin>/<version>/`. If you ship a
change without bumping the version, end users (including you on subsequent
test runs) keep loading the stale cached copy — even after `update`. Bugs
"come back from the dead" and fixes appear inert. We've been bitten by this.

The change is one line per file. Make the version bump part of the same
commit as the content change, never a follow-up — that way the cache
boundary lines up with the content boundary.

Plugins that didn't change in a given PR keep their existing version
(don't blanket-bump everything).

**This rule is enforced in CI** by `.github/workflows/marketplace-sync.yml`,
which runs `scripts/check-marketplace-sync.zsh` on every PR touching a
`plugin.json` or `marketplace.json`. If `plugin.json`'s `version` and
`marketplace.json`'s entry for the same plugin disagree, the workflow
fails the PR with a diagnostic showing both versions. Run the script
locally before pushing to catch drift early:

```sh
./scripts/check-marketplace-sync.zsh
```

The check was added in #188 after eight bumps of drift accumulated
silently across PRs #177 → #186 and #187 reset the baseline.

### Two-stage refresh: what end users (including you) need to know

The per-merge version bump above invalidates the per-version cache so
Claude Code stops serving stale content. But the cache is only ONE of
TWO local copies of your plugin source. The other is the marketplaces
clone:

```text
~/.claude/plugins/marketplaces/<marketplace>/
```

This is a git clone of the marketplace repo, checked out to whatever
commit `/plugin marketplace add` initially pulled. Claude Code reads
plugin source from there, not from GitHub directly. Without an explicit
pull, this clone stays at a stale commit indefinitely — even after the
maintainer bumps the version on `main`. The user sees the old templates
even though `git log` on `main` shows the fix landed.

**The end-user-side dance, after a release ships:**

```sh
# In Claude Code (the slash command):
/plugin marketplace update <marketplace>
```

This `git pull`s the marketplaces clone, picking up the new commit
(with the version bump). The version-keyed cache invalidation then
takes effect on next plugin load.

**Verification command** — confirm the marketplaces clone has the
expected version after the refresh:

```sh
grep version ~/.claude/plugins/marketplaces/<marketplace>/<plugin>/.claude-plugin/plugin.json
```

If the version is still the old one, the marketplace refresh hasn't
happened yet. Re-run `/plugin marketplace update`.

**Why this is easy to misdiagnose.** When a published fix appears
inert, the cache is the natural first suspect. But removing a stale
cache directory just causes Claude Code to re-populate it from the
marketplaces clone — which is itself stale — so the next load still
serves old content. Order matters: marketplace refresh first, cache
second (if needed). Diagnosing this in reverse order can burn
substantial time. This was the root cause of the
[ai-doc-organizer 1.3.3 → 1.3.4 misadventure on 2026-06-04](https://github.com/timo-jakob/timos-claude-code-plugins/issues/100).

**Recovery if a release shipped without a version bump.** Past PRs
have occasionally landed without the corresponding version bump (the
exact failure mode the per-merge rule above is designed to prevent).
If a user is stuck on a cached version and `/plugin marketplace update`
alone doesn't dislodge it because the version field on `main` matches
the cached one:

```sh
# Force-invalidate the cache after refreshing the marketplaces clone
rm -rf ~/.claude/plugins/cache/<marketplace>/<plugin>/<stale-version>
```

Then re-invoke any plugin command to re-extract from the (now refreshed)
marketplaces source. This is a hack, not a fix — the right answer is
to land a follow-up release PR that bumps the version. See PR #94 for
the canonical example of a one-line catch-up release.

---

## Quarterly: refresh pinned versions inside `bootstrap` templates

The bootstrap skill generates projects from pinned templates — GitHub Actions
versions, pre-commit hook revs, Docker image tags, brew formulas, language
runtime versions. **GitHub Action `uses:` pins are now tracked automatically
by Renovate** — the custom regex manager in `renovate.json` watches the `.tmpl`
files and raises PRs (see #110), so they're no longer part of this manual pass.
Everything else still lives in `.tmpl` files that neither Dependabot nor any
Renovate manager scans, so the rest of this checklist stays manual.

The pragmatic solution is a manual refresh, roughly **once per quarter**.
Run through this checklist; expect ~10–15 minutes end-to-end.

A newly-bootstrapped project will pick up the latest versions for *its own*
files via its own Dependabot config, so template drift only affects the
moment of first bootstrap — not the ongoing life of any project. Don't lose
sleep if a refresh slips by a month.

## When to refresh

- **Default cadence**: quarterly. Pick a date (e.g., the 1st of every March,
  June, September, December) and stick to it.
- **Trigger refresh sooner if**: a major security advisory affects something
  we pin (rare), or a contributor reports that a bootstrapped project starts
  with conspicuously stale tooling.

## Setup

Make sure these CLIs are available:

```sh
brew install jq gh
```

`gh auth login` if you haven't.

## Step 1 — Inventory what's pinned

```sh
# GitHub Actions versions
grep -rhn -E "uses:\s+[^@\s]+@" development/skills/bootstrap/templates/ | sort -u

# Pre-commit hook revisions
grep -rhn -E "^\s*rev:\s+" development/skills/bootstrap/templates/ | sort -u

# Docker images (FROM and image: fields)
grep -rhn -E "^\s*(image|FROM):\s+" development/skills/bootstrap/templates/ | sort -u

# Runtime versions in setup-* actions
grep -rhn -E "(python|node|go|java)-version:" development/skills/bootstrap/templates/ | sort -u

# brew formula names referenced in preflight.sh
{ grep -E '"[a-z-]+"' development/skills/bootstrap/scripts/preflight.sh | grep -v "^\s*#"; sed -n 's/^iac_brews=(\(.*\))$/\1/p' development/skills/bootstrap/scripts/preflight.sh | tr ' ' '\n'; } | sort -u

# CLI tool versions a workflow template downloads itself (the IaC kubernetes-ci's
# one `gate` job installs every tool its gate script runs by release URL, #1604 —
# these are NOT `uses:` pins, so Renovate never sees them and Step 2 never covers
# them). tests/iac-tools.zsh reads its fixture-harness pins from those same lines.
# The Go and JavaScript Makefiles' `_VERSION :=` pins and the shared gate checkers' Spectral pin
# (check-contracts-lint.zsh) and pandoc pin (check-docs.zsh, #2640) are the same
# class; its GITLEAKS_VERSION mirrors the gitleaks hook `rev:` (Step 3).
grep -rhn -E "^\s*[A-Z_]+_VERSION\s*:=?\s+|^(spectral_cli|pandoc_image)=" development/skills/bootstrap/templates/ | sort -u

# …and the two sites that MIRROR the templates' yq pin. Both exist so the bats
# suite exercises the same mikefarah yq the shipped workflows use (their own
# comments say so), and neither lives under templates/, so the sweep above
# cannot see them. YQ_VERSION is a FIVE-site lockstep — kubernetes-ci.yml.tmpl,
# no-cluster-deploy.yml.tmpl (#1206), the JavaScript gate's
# templates/languages/javascript/Makefile.tmpl (#2513) and these two. Bump all
# five together or the suite stops testing what ships.
grep -rn -E "YQ_VERSION[:=]" tests/Dockerfile .github/workflows/script-tests.yml

# …and a GUARD, not a to-do list: the IaC docs must name NO version literal.
# They used to, and it was a standing drift hazard — bumping a template pin left
# four documents telling the next reader to reproduce at the old version and to
# treat a red there as a regression, with nothing asserting them. They now point
# at `tests/iac-tools.zsh --print-pins` instead, which cannot drift. This grep
# must print NOTHING; a hit means a literal has crept back in and should be
# replaced by the command, not updated. tests/iac-tools.bats enforces the same
# rule, so a reappearance reds the suite rather than waiting for this sweep.
# The pattern tolerates a backtick/quote around the tool name and a `v` prefix
# on the version, because those are the two shapes a reintroduction most likely
# takes in prose that writes tool names as `code`.
grep -rn -E "(helm|kustomize|kubeconform|kube-linter|kyverno|trivy|yq)[\`'\"]?[[:space:]]+v?[0-9]+\.[0-9]+\.[0-9]+" \
  tests/README.md tests/fixtures/kubernetes-repo*/README.md
```

Capture the output in a scratch file. You'll compare it to upstream below.

## Step 2 — GitHub Actions versions (now automated by Renovate)

You no longer refresh these by hand. Since #541 every template ref is pinned to
a full commit SHA with a `# <tag>` comment (the shipped semgrep gate blocks
mutable tags in downstream repos, so templates can't float on major tags).
Renovate's custom regex manager watches those pins in the `.tmpl` templates and
opens a batched **github-actions** PR covering digest refreshes and tag bumps
alike. Your job is to **review and merge** those PRs; for a major bump, read
the release notes first.

Renovate covers **two** things here, in two separate PRs: the batched
**github-actions** PR above, and its own **api-styleguide** PR bumping the org
Spectral pin (#689). That second one is deliberately kept out of the batch — it
changes what every **newly** bootstrapped repo's CI enforces (existing repos keep
their own pin until a human bumps it, #1359), so it gets its own review —
and it moves a **three-site lockstep**: `templates/common/.spectral.yaml`,
`styleguide/spectral/ruleset.yaml` and `docs/how-to/adopt-the-api-styleguide.md`
must all quote the SAME pin. A repo-wide sweep in
`tests/api-styleguide-ruleset.bats` fails any partial bump, so if you ever move
the pin by hand, move all three.

The remaining steps below (pre-commit revs, Docker tags, runtime strings, brew
formulas, and the `*_VERSION:` CLI pins a template downloads by release URL)
Renovate doesn't see, so those stay manual. The `*_VERSION:` class is worth a deliberate look each pass:
`YQ_VERSION` is a **five-site lockstep** — `kubernetes-ci.yml.tmpl`,
`no-cluster-deploy.yml.tmpl` (#1206), `tests/Dockerfile`,
`.github/workflows/script-tests.yml` and the JavaScript gate's
`templates/languages/javascript/Makefile.tmpl` (#2513) — because the bats suite
asserts both templates' `yq -o=json` behaviour, and the JavaScript gate must run
the yq the `no-cluster-deploy` check runs in CI; move all five or the suite
validates the shipped workflows under a different yq than they ship with. Its
`OASDIFF_VERSION` likewise equals `contracts-semver.yml.tmpl`'s pin.

The IaC toolchain has **no pin outside that sweep** (#1604): `kubernetes-ci.yml.tmpl`'s
one `gate` job installs all seven tools its gate script runs — helm and kustomize
included, rather than taking the runner image's — and `tests/iac-tools.zsh` reads
the fixture harness's pins from those `install <tool>` steps. Bump a
`*_VERSION:` there and the harness moves with it.

Actions to pay particular attention to when reviewing a major bump (most likely
to ship breaking changes between majors):

| Action | Major bumps usually need |
| --- | --- |
| `actions/checkout` | Node version bumps — usually safe |
| `actions/setup-*` | Verify the cache key format hasn't changed |
| `docker/build-push-action` | Read release notes — output and input names change |
| `docker/metadata-action` | Tag pattern syntax sometimes evolves |
| `SonarSource/sonarqube-scan-action` | New majors often require config changes — read notes |
| `ossf/scorecard-action` | Check the v2 → v3 if/when it happens |
| `sigstore/cosign-installer` | Stable; minor cosmetic changes only |

## Step 3 — Refresh pre-commit hook versions

Inside `development/skills/bootstrap/templates/common/.pre-commit-config.yaml.tmpl`,
each hook block has a `rev: vX.Y.Z`. Compare each `repo:` URL against:

```sh
# Latest release tag for the upstream pre-commit hook repo
gh api repos/<owner>/<repo>/releases/latest --jq '.tag_name'
```

Repos to check:

- `pre-commit/pre-commit-hooks` — standard hooks, very stable
- `gitleaks/gitleaks` — adds new secret patterns regularly
- `returntocorp/semgrep` — fast-moving; check for new rules
- `astral-sh/ruff-pre-commit` — fast-moving Python linter
- `golangci/golangci-lint` — major bumps sometimes change config schema
- `pre-commit/mirrors-eslint` — eslint+TS plugins, version-matched

After bumping, run `pre-commit run --all-files` against a sample bootstrapped
project to verify nothing breaks. New rule additions in ruff/semgrep
sometimes produce surprise warnings; that's a feature, not a bug.

## Step 4 — Refresh Docker image tags

Look for `image: <name>:<tag>` in the templates. Current pins:

| Image | Where | Refresh policy |
| --- | --- | --- |
| `sonarqube:community` | `templates/private/infra/sonarqube/docker-compose.yml.tmpl` | Stable tag; pulls latest on `docker compose pull`. No template change needed unless SonarQube introduces a breaking change. |
| `postgres:16-alpine` | same | Bump major (16 → 17) once per Postgres release cycle (~yearly). Test that SonarQube CE still works against it. |
| `cyclonedx/cyclonedx-cli:latest` | quality workflows | `:latest` is intentional — we want fresh CycloneDX validation. No bump needed. |
| `returntocorp/semgrep` | quality-public.yml | Same — using floating tag. No bump needed. |

Always read upstream release notes before bumping a major like Postgres.

## Step 5 — Refresh runtime versions

These are language version strings, NOT actions. Dependabot doesn't know
about them and neither does Renovate's stock managers.

Locations:

```sh
grep -rn "python-version\|node-version\|go-version\|java-version" development/skills/bootstrap/templates/
```

Decisions:

- `python-version: "3.12"` — bump to a new minor when one is released and a
  reasonable rollout window has passed (3 months after release is a safe
  default). Verify your default linter (ruff) and test runner support it.
- `node-version: "20"` — Node ships major LTS releases yearly. Bump when the
  current LTS hits maintenance mode (consult
  [nodejs.org/en/about/previous-releases](https://nodejs.org/en/about/previous-releases)).
- `go-version: "stable"` — evergreen, no bump needed.
- `java-version` — bump on LTS releases (8, 11, 17, 21, 25 …).

Be conservative. A runtime version bump in the template forces every newly
bootstrapped project onto that version; existing projects keep their own.

## Step 6 — Refresh brew formula names

The bootstrap preflight script (`scripts/preflight.sh`) installs brew
formulas by name. Names occasionally change (we hit this with
`snyk` → `snyk-cli`). Spot-check:

```sh
# Show the current required formulas
{ grep -E '"[a-z-]+"' development/skills/bootstrap/scripts/preflight.sh | grep -v "^\s*#"; sed -n 's/^iac_brews=(\(.*\))$/\1/p' development/skills/bootstrap/scripts/preflight.sh | tr ' ' '\n'; }

# For any formula you suspect, confirm it still exists and has the same name
brew search <name>
brew info <name>
```

If a formula has been renamed, update `preflight.sh` and verify the binary
name still maps correctly via the `bin=...` case statement.

## Step 7 — Verify nothing broke

```sh
# Shell scripts still parse
find development/skills/bootstrap/scripts -name "*.sh" -exec bash -n {} \;

# YAML templates would still parse if you stripped placeholders
# (manual; quick visual scan is usually enough)

# Run preflight in dry-run mode
./development/skills/bootstrap/scripts/preflight.sh \
  --static-analysis sonarcloud --vulnerabilities snyk --languages "" --has-dockerfile false
```

If you can spin up a test project, run `/development:bootstrap` against it
and confirm:

- All generated files have no remaining `{{PLACEHOLDER}}` text.
- A `gh workflow view` of the generated workflows shows no parse errors
  on GitHub's side.

## Step 8 — Commit

Open a single PR per quarter titled `chore/template-refresh-YYYY-Qn`. Body
lists the bumps and any notes (deprecations seen, breaking changes
avoided, runtime versions deferred and why). Self-review through the
existing bootstrap-* review agents if the changes are significant.

---

## What this checklist explicitly skips

- **Renovate in the bootstrap templates** — deliberately not done. Renovate now
  runs on *this* repo to track the GitHub Action pins inside the `.tmpl`
  templates (the gap Dependabot can't cover — see #110), but we do **not** swap
  Dependabot for Renovate in the templates we ship downstream. Bootstrapped
  projects have standard manifests Dependabot handles well, without imposing a
  third-party bot (Mend, Inc.). Renovate here, Dependabot everywhere we ship.
- **Self-hosted updater workflow** — possible but adds ~150 lines of
  code to maintain. The manual cadence is cheaper at our throughput.
- **Automated runtime-version policy** — `python-version` and friends are
  judgment calls, not pure version bumps. Manual review per release.

If the manual cadence ever starts feeling tedious, revisit the
self-hosted-updater option. Until then, this checklist is the cheapest
path.

## When you change a javascript config template: keep the React overlay in step

The React overlay (#957) lives at
`development/skills/bootstrap/templates/languages/javascript/react/` and holds
**full copies** of the configs beneath it, not patches: `react/eslint.config.js`
and `react/vitest.config.ts` are the base javascript configs plus React, and the
`react/contract-consumer/` pair is the contract-consumer configs plus React.
Bootstrap renders them **last** (SKILL.md §3k.5) and they replace the file on
disk, so the rule is **React composes, it does not clobber** — every earlier
layer must survive in the React variant. ARCHITECTURE.md's *React bootstrap
overlay* section states the layer-ordering rule and why.

- **A change to `languages/javascript/eslint.config.js` or `vitest.config.ts`**
  (the base) must be repeated in `react/` — and, through the consumer variant,
  in `react/contract-consumer/`.
- **A change to `contract-consumer/eslint.config.js` or `vitest.config.ts`**
  must be repeated in `react/contract-consumer/`. Dropping the ACL
  `no-restricted-imports` block, the `no-deprecated` block, the
  `./src/test/msw-setup.ts` setup file (listed **before** the React setup
  module) or the `src/api/generated/**` coverage exclude silently disables the
  MSW wiring #958 depends on.

- **A change to `contract-consumer/src/api/index.ts`** (the ACL barrel) must be
  repeated in `react/src/api/index.ts`, the third compose-don't-clobber file: the
  React barrel (#958, SKILL.md §3k.6) keeps every export of the consumer barrel
  and adds `export * from "./hooks"`. A rename of the illustrative `orders`
  target in `client.ts` or `msw-setup.ts` must reach `react/src/api/hooks.ts`
  and `hooks.test.tsx` too.

**The React Query binding** (§3k.6) is the one place a caller changes what the
shared seeder writes: `seed-orval-targets.zsh --client react-query`, passed by
§3k.6 alone and only on a fresh seed. Keep the seeder's default `fetch` — the
Angular and plain-TS consumers depend on it — and keep `hooks.ts` a list of
`export { … } from "./generated/…"` re-exports: a wrapper function would hide a
deprecated operation's `@deprecated` JSDoc from `no-deprecated`. Its
prerequisites are two installs, `npm i @tanstack/react-query` and
`npm i -D @testing-library/react`, plus the confirmed `QueryClientProvider` edit
in `src/main.tsx`; none is pinned here.

**The shell overlay** (#1124, SKILL.md §3k.7) is a sibling tree,
`languages/javascript/react-shell/`, that renders after §3k.6 and shares no path
with any layer beneath it, so a base, consumer or React config change never has
to be repeated there. What it does depend on is the `mfe-contract/v1` types: its
six framework-free modules import `@{{NPM_SCOPE}}/mfe-contract`, and
`tests/react-shell-templates.bats` type-checks them against the contract's
`index.d.ts`, so a contract change that breaks the shell reds there. Keep
`src/shell/loader.ts` as the shape marker — `recommend-ui-shape.zsh` (#1127)
and State D's adoption gap read that path — and keep each `loader.test.ts` case title in step with the
suite's pinned list.

The shell's auth module (#1326) is the one shell file with a third-party import,
`oidc-client-ts`. bats installs nothing, so the suite type-checks `auth.ts`
against `tests/fixtures/react-shell/oidc-client-ts.d.ts`, a stand-in declaring
only the members `auth.ts` uses. **When `auth.ts` starts using another
`oidc-client-ts` member, copy that member's signature into the stand-in from the
real package's types, narrowing it and never widening it.** A stand-in that drifts
from the package would let bats pass code the rendered app cannot compile. Keep
each `auth.test.ts` case title in step with the suite's pinned list too.

**The canvas overlay** (#1939, SKILL.md §3k.8) is a sibling tree,
`languages/javascript/react-canvas/`, that renders after §3k.7 and reuses the
shell's loader rather than a copy of it, so a change to the loader's procedure
or to its slot-agnostic context type reaches the canvas too.
`tests/react-canvas-templates.bats` type-checks `canvas.ts`, `store.ts`,
`validate.ts` and `widgets.ts` against the contract and pins each
`canvas.test.ts` case title. Keep `src/canvas/canvas.ts` as the shape marker,
and keep the four shared specifiers in step across `vite.shared.config.ts`, the
`shared/` entries and §3k.8's import map.

**The remote overlay** (#1125, SKILL.md §3k.9) is a sibling tree,
`languages/javascript/react-remote/`, with a `page/` and a `widget/` subtree that
render after §3k.6 in place of the shell. `tests/react-remote-templates.bats`
type-checks `router.ts` and `manifest.ts` against the contract and pins each
`entry.test.ts` case title. Keep `src/remote/entry.tsx` and
`src/remote/manifest.ts` as the shape markers — `recommend-ui-shape.zsh` (#1127)
and State D's adoption gap read those paths — and keep the widget build's four
external specifiers in step with §3k.8's import map.

**The UI shape recommender** (#1127, `scripts/recommend-ui-shape.zsh`, SKILL.md
Q7) reads the shell and remote markers above, so a renamed marker changes it
too. Its exit codes are a contract with §3k.7: 0 shows the shell plan line, 3
shows none, 2 is a malformed call. Keep its `plan_line` byte-identical to
§3k.7's plan line, which `tests/recommend-ui-shape.bats` pins; the Q7 row
carries the question's own wording, pinned separately.

**The MFE conformance check** (#1126, SKILL.md §3k.10) is a sibling tree,
`languages/javascript/mfe-conformance/`, rendered only for a repo carrying the
remote marker. `tests/check-mfe-conformance.bats` runs the checker with real
`node` against small ES-module fixtures and a stubbed `curl`, with a negative
case per check. Keep the checker's export arities in step with the contract's
`MfeModule` and its widget marker in step with §3k.9's `src/remote/manifest.ts`.

`tests/react-templates.bats` checks the load-bearing tokens of each layer
against that layer's own template, so a forgotten copy usually reds there — but
it checks tokens, not whole files, so read the diff side by side as well.

**No npm version is pinned in the overlay**, so the quarterly refresh above has
nothing to bump for it. It ships no `package.json`: bootstrap installs the test
pyramid with `npm i -D`, and the app itself comes from
`npm create vite@latest <app> -- --template react-ts` (the prerequisite §3k.5
names), which owns the React dependency set. What **can** go stale is the
**create-vite fingerprint** in §3k.5's known-predecessor rule — the stock
`eslint.config.js` content it recognises as safe to overwrite. When create-vite
changes its react-ts template, re-check that rule against the new release.
create-vite 9 already replaced ESLint with oxlint, which is why the step also
installs `eslint-plugin-react-hooks`, `eslint-plugin-react-refresh` and
`globals` when the app does not list them.

## Hunting load-dependent flakes

Some bats tests pass on a quiet host and fail only when it is busy — typically a
race such as a `producer | grep -q` pipe, which load merely exposes (epic #1795).
Waiting for load to reproduce them proves nothing, so `scripts/flake-hunt.zsh`
forces it: it runs the suite, or the `.bats` files you name, `--iterations`
times under an oversubscribed `bats --jobs`, one busy loop per CPU and
`LC_ALL=C`, then prints every test that failed at least once with its failure
count and the first failure's TAP diagnostics. Its header documents the flags,
the report format and the exit codes.

```sh
scripts/flake-hunt.zsh --iterations 20 tests/reference-pointer-sweeps.bats
scripts/flake-hunt.zsh --iterations 3            # the whole suite: slow
```

The `producer | grep -q` race itself is also guarded statically:
`tests/early-exit-reader-guard.bats` reds on a producer piped into an
early-exit reader wherever the race can fail a test, and its header states the
rule, the closed reader set, the fixes and the exception list (#1797).

**Reading a hunt.** Decide by the exit status first. Only `0` (nothing failed)
and `1` (the report lists what failed) mean the hunt finished. Any other status
means it did not finish, even when stdout is empty, so it tells you nothing: fix
the cause and hunt again. Then judge each test by **its own**
`<file>: <test name>: <fails>/<iterations>` line, never by whether the report
as a whole is empty.

**Comparing two hunts.** The decisions below compare one test's failure counts
in two hunts, A and B. Both hunts use the same targets and the same number of
iterations, and both finished. **A fails more than B** when A's count is at
least 3 higher than B's: 18 against 1, or 3 against 0, both qualify. When the
gap is smaller and both counts are below 3 (1 against 0, 2 against 1), the
hunts are too small to tell. For hunts of named files, rerun both at 100
iterations, once, and apply the same rule to the new counts. Never rerun
whole-suite hunts that way, which would take many hours: their answer stays
**undecided**. In every other case, including counts still too small after the
rerun, A and B fail **alike**.

**Branch or main?** A test that fails in a hunt on a change's branch is not yet
known to be a flake. The change may have broken it, or made it flakier. Rerun
the same hunt on a checkout of `origin/main` and compare the two:

- **the branch fails more than `origin/main`** — the change caused it. Rework
  the change;
- **they fail alike** — the test was already broken or flaky before the change.
  Record it on the flake-fix epic (#1795) with both hunts' lines, and do not
  rework the change for it;
- **undecided** — post both hunts' lines on the change's issue and ask a human
  whether to merge.

This applies to **every** test in a branch hunt's report, not only the one you
were asking about.

**Run it:**

- **Before closing a flake fix.** Hunt the unfixed tree first: the test's file
  for 20 iterations, or the whole suite for 5 if the file alone gives the test
  no line. Then run the same hunt on the fixed tree. Close the issue as verified
  only when the fixed-tree hunt gives the test no line **and** the unfixed hunt
  fails more than it. If *Comparing two hunts* called for the 100-iteration
  rerun, both conditions are judged on the rerun. A hunt that never reproduced the flake cannot prove it
  fixed. In **every** other case, post both hunts' lines on the issue and leave
  the decision to close it to a human. That includes an unfixed tree that gives
  the test no line even on the whole suite, and an unfixed hunt that does not
  fail more.
- **After a gate reds on a test the change did not touch.** Hunt that test's
  file on the change's branch for 20 iterations. If the test has a line, settle
  it by *Branch or main?* If it has no line, hunt the whole suite for 5
  iterations and, if it has a line there, settle it the same way with whole-suite
  hunts. If it still has no line, the red is unexplained. Post both hunts'
  outputs on the change's issue and ask a human whether to merge. Do not merge
  past an unexplained red on your own.

It saturates every core for as long as it runs, so it slows any other session's
gate on the same machine. When it exits, including on Ctrl-C or a closed pipe,
it ends every process group it started. Its header names the one narrow case a
process can still escape.

## Profiling the gate

Before deciding to batch a script's `jq` calls or to move it out of zsh, measure
where the gate's time goes. `development/skills/resolve-issue/scripts/profile-gate.zsh`
runs the `.bats` files you name under a PATH shim and writes `report.json` and
`report.md` to `--out`: per test, the wall time and the processes it started by
executable; per file, the totals, an estimate of the fork overhead (process
count × the start-up cost it measured) and a class, `fork-bound`,
`wait-bound` or `compute-bound`. It is a measuring tool, never a gate. Its
header documents the flags, the report and what the shim cannot see (#3004).

```sh
development/skills/resolve-issue/scripts/profile-gate.zsh --out /tmp/gate-profile \
  tests/resolve-story-loop.bats tests/resolve-story-loop-step.bats
```

It runs one file at a time by default, so contention does not distort the wall
times; `--jobs N` is faster and still counts exactly. To pick the files, take
the heaviest from a full gate's summary: `jq -r '.files | sort_by(-.wall_s) |
.[:20][].file'` on `run-gate.zsh`'s stdout. Record a decision drawn from a
report on its own issue, citing the report. The profiler exits 0 once the
report is written, even when a profiled file failed: a file whose `exit` is not
0 (`(exit N)` in the table) failed under the shim, and its counts and class
describe a failed run. Draw no decision from that row. Run the file alone with
plain `bats` to tell a real red from one the shim caused, and say which it was
on the issue. On a green row, every count and the fork estimate are lower
bounds: the shim misses what the header lists as unseen, such as a test that
replaces PATH. `compute-bound` is the class left when neither estimate reaches
its threshold, so it never shows that process creation is cheap in that file.
Decide against batching or a rewrite from such a row only after reading the
file's tests for a replaced PATH and its `absolute_path_refs` in `report.json`.

## Propagation invariants

This repo deliberately **restates** each cross-cutting rule in many artifacts —
a skill, a template, a workflow header, a script header, a how-to,
`ARCHITECTURE.md`, this file. The redundancy is a feature for whoever is reading
one of those artifacts and a trap for whoever is editing the rule: a change is
an N-site edit, and the sites that lag get found **one review round at a time**.
The #687 review loop spent rounds 7, 8 *and* 9 on a single partially-propagated
clause; roughly 20 of its 49 blocking findings across those rounds were one rule.

A **propagation invariant** is the fix. It is a test that **derives** a rule's
restatement sites and holds every site that *states* a clause to that clause,
gating on the sites that do, so a half-finished propagation reds the suite
rather than surfacing as a review finding a round later.

**When to add one.** A rule restated in **three or more** artifacts, or **any**
rule a review has already caught partially propagated. Add the assertion in the
**same PR that introduces the clause** — a sweep only pins the clauses someone
thought to pin, and #687's escapee was a clause added to a rule that already had
a sweep.

**Name the authoritative site.** Exactly one artifact states the rule; the others
follow it. Name it in the test and in the table below, so a disagreement has a
defined winner instead of a debate about which copy is right.

**Derive the roster, never transcribe it.** A closed hand-written file list rots
— #936 broke #1188's within a week, and #1206's own round 3 found this file
naming four sites when there were seven. Four discovery mechanisms are in use (two of them `find`, at different scopes)
and the criterion is neutral among them; which one fits is a property of the
rule:

| Mechanism | Fits a rule whose sites | In use by |
| --- | --- | --- |
| `git ls-files` | span the repo, or share a filename token | `tests/messaging-position.bats`, `tests/no-inert-permission-barriers.bats` |
| `find` over a named tree | are confined to one tree | `tests/kubernetes-plugin-skeleton.bats`, `tests/no-inert-bracket-assertions.bats`, `tests/render-docs-templates.bats` |
| `find` over the repo root | span the repo, where untracked files must count | `tests/api-styleguide-ruleset.bats` |
| `grep -rl` over named directories (fixed string or ERE) | are identified by a distinctive phrase | `tests/no-cluster-deploy.bats`, `tests/iac-selection-rule.bats` |

**`git ls-files` has one live caveat, and one that is now historical.**
`api-styleguide-ruleset.bats` uses `find` over the repo root *deliberately*,
because `git ls-files` skips **untracked** files — a new doc quoting a stale pin
then passes locally and fails in CI (#1189's lesson). That reason is live: weigh
it whenever untracked files must count. It also *used* to fatal in the Docker
lane's worktree checkout, inspecting nothing while reporting success (#1330);
**#1360 repaired that** by bind-mounting the git dir and the git common dir in
`tests/run-script-tests.zsh`, and two sweeps in the table above rely on it
working there today. So a `git ls-files` sweep is fine — it just has to run
under that runner.

**One rule, one discovery.** A rule that already has a derived roster gets its
new clause added to *that* sweep. Two rosters for one rule can disagree, and a
site would then be swept by one clause test and not another.

**Scope the needle to the statement, not the file.** In an artifact large enough
that an unrelated paragraph could satisfy the needle — a 5000-line `SKILL.md`, a
2000-line `ARCHITECTURE.md` — a file-scoped sweep reports green having proved
nothing about the statement it was written to pin. Locate the gate phrase's line
with `prose_gate_lines` and assert over `prose_window`; `prose_body` is safe only
on a file whose whole subject is the rule. The same applies to a needle *inside*
the authoritative site: pin the full clause, because a short phrase that recurs
elsewhere in the file survives the rule statement losing it.

**Gate on every spelling the sites use.** A gate is a literal, and one literal
finds one wording. If the rule is stated three ways across the roster, gate on
all three — a statement written in an ungated spelling is invisible to the sweep
*and* to the tripwire, so the file looks covered while its other restatements
drift freely. Keep each gate short enough to survive a reflow: `prose_gate_lines`
matches per line, so a gate phrase that wraps stops matching silently.

**Gate the clause, and prove the gate fired.** Not every roster member restates
every clause — a summary that points elsewhere ("see `SETUP.md` §3h for the three
exemptions") should not be forced to carry one. So gate each clause on a needle
that identifies the sites which do state it, and assert `gated >= 1` as the
anti-no-op floor, or a needle that quietly stopped matching turns the sweep into
a green no-op. A floor alone is weak, though — it is satisfied by one surviving
site — so **record the exact gated count in the table below** and tie it to the
derivation, as the invariants in force do.

**Carry a roster tripwire.** A derived sweep answers *do the sites I found
agree?* and never *did a site appear or vanish?* — so a new restatement can land
tomorrow, carry every clause, and pass in silence. Record the derived count and
tie the recorded figure to the derivation, so adding or removing a site reds
until this file is updated in the same PR. Record every figure that moves
independently: a roster count alone will not notice a seventh *statement* inside
files already on the roster.

**Carry a non-vacuity control.** Mutate at least two real sites — **one prose
site and one code/template site** — and assert the sweep reds on each. Two file
kinds, because the normalisation these sweeps depend on (stripping comment
markers, so a clause wrapped across two `#` lines still reads as prose) can fail
on one kind and not the other. Record both mutations in the test file, or the
control rots into a tautology nobody can audit. Cover each distinct *gap kind*
the sweep can report, too — an arm no control exercises is an arm that can rot
unnoticed.

**These sweeps pin WORDING, not meaning.** A needle is a literal, so a
substantively-correct rephrase at one site reds the suite. That is the intended
cost: the red is telling you to reword all N sites, not reporting a bug. Say so
to yourself before "fixing" the test.

### Invariants in force

| Invariant | Authoritative site | Sweep | Derived roster |
| --- | --- | --- | --- |
| **#1206 direct-to-cluster gate** — the v1 command set and the three exemptions, including the guarded-creator narrowing (#1432) | `templates/common/scripts/check-no-cluster-deploy.zsh` header | `tests/no-cluster-deploy.bats` | `grep -rln 'no-cluster-deploy'` over `development/skills/bootstrap docs MAINTAINING.md ARCHITECTURE.md`, minus wiring, index and authoritative sites — 6 restatements plus the authoritative header, 5 enumerating the ephemeral exemption (gated on `ctlptl`), 5 ephemeral-exemption statements |
| **IaC selection rule** — at most one IaC workflow per repo; the condition is the marker, not merely the absence of a language, with the explicit empty-GitOps-repo confirmation at bootstrap Q4 as the one exception (#1605) (the dual-marker halt is a #1162 specification, not current behaviour) (#1432) | `ARCHITECTURE.md` | `tests/iac-selection-rule.bats` | `grep -rlE 'iac[-_]only'` over `development docs ARCHITECTURE.md`, minus the authoritative site and `docs/superpowers/` — 7 roster files, 4 stating the selection, 8 selection statements |
| **Closing-sweep grant** — the review loop's closing full sweep gets a one-round grant past the ceiling, once (#1434). *(Summarised, not restated: carrying the pinned clause here would make this registry a fourth governed site.)* | `development/skills/resolve-issue/scripts/resolve-story-loop.zsh` — `closing_sweep_round=$(( round + 1 ))`, the line the sweep derives its increment from rather than transcribing it. The one-round bound is *also* enforced by the `--resume` adoption clamp (`closing_sweep_round > effective_max + 1`), which the sweep does not derive from — see residue 4 | `tests/review-loop-budget-consistency.bats` | `git ls-files '*.md'` minus `docs/superpowers/**`, kept to the sites carrying the literal grant clause — 3 roster files (`development/skills/resolve-issue/reference/review-loop/exit-20-awaiting-fix.md` — the grant moved into `review-loop.md` with the AWAITING_FIX branch in #1503, and into this shard of it when #2055 split that file, `docs/explanation/review-loop.md`, `ARCHITECTURE.md`), each gated on exactly 1 statement, so gated == roster == 3 |
| **Resolve profile contract** — every `development-<repo_type>:resolve-profile` skill matches the contract stated at the authoritative site: its `##` heading roster in the declared order, each heading carrying a body (one with nothing to say says `none`), a `name: resolve-profile`, and a description beginning `Loaded by /development:resolve-issue — not for direct use` (#1504). *(Summarised, not restated: the heading strings live in the authoritative site, in every shipped profile, and in this sweep's own `HEADINGS` array. Naming them here would add one more governed site, which is the drift this column exists to avoid.)* | `ARCHITECTURE.md` — *Resolve profile contract* | `tests/resolve-profile-contract.bats` | `git ls-files 'development-*/skills/resolve-profile/SKILL.md'` — 9 profiles today (`development-claude-plugin`, `development-python`, `development-java`, `development-go`, `development-swift`, `development-kubernetes`, `development-javascript`, `development-composition`, `development-shell` — every `repo_type` the dispatcher can emit, #1505, #1071, #3030, #3631; `shell`'s profile shipped first as a **pending** type, #3630), gated on every clause above, so gated == roster == 9. The sweep reads that figure back **out of this row** and compares it to the derived count — and does the same for `ARCHITECTURE.md`'s `Profiles populated today: **N**` sentence, so **three** figures move together or the PR reds: the test's own count, this row, and that sentence. Since #1505 the set is also gated **both ways** against the dispatcher's own `repo_type` list, so a new repo type without a profile reds the suite; the one exception is the sweep's `_pending_types` list (#3630), whose tripwire reds once a pending type lacks its profile or the dispatcher emits it |
| **Review-panel loop duties** — every review panel states that an EMPTY scope from the loop is never a licence to widen, and that on a **delta** round **carrying nothing** it must still write `[]` — never on a full round, and never against a non-empty (or, on a round >= 2, null) carry — and that it reports how many carried entries it confirmed on any round whose carry is non-empty, whatever it writes to the findings file, and that from round 2 on it forwards the plan's carry path into every agent's prompt (#1434). *(The invariant is the two duties, not the wording: each panel spells them in its own scope vocabulary.)* | `ARCHITECTURE.md` — *the emission directive lives in one place* | `tests/review-loop-budget-consistency.bats` | `git ls-files 'development-*/skills/review/SKILL.md'` — 9 panels, each gated on both duties, so gated == roster == 9 |
| **#1584 evidence rule** — every read-only reviewer (frontmatter tool set `Read, Grep, Glob`) not named in `tests/reviewer-evidence-rule.exemptions` carries the rule under one heading, byte-identically, and gives `decides:` / `proposed-severity:` a slot in its Reporting Format; a claim about a tool RUN is capped at `SUGGESTION` while a defect read out of the artifacts is not. *(Summarised, not restated: the heading string and every operative clause live in the agents and in this sweep's own needle lists. Naming them here would add one more governed site.)* | `ARCHITECTURE.md` — *Terminating severity bars (#1433)*, the evidence-rule paragraph | `tests/reviewer-evidence-rule.bats`; the `ARCHITECTURE.md` statement itself is gated by `tests/claude-plugin-review-severity-bars.bats`, which reads the heading back out of the sweep rather than re-typing it | every tracked `*/agents/*.md` outside `tests/` (`git ls-files`, repo-wide since #1644) filtered on the NORMALISED read-only tool set (order- and spacing-insensitive), so roster == 52; the roster minus the exemption list is gated on every clause above, so gated == 46; each exemption must be a derived agent, state a reason and not carry the rule. The sweep reads both figures back OUT of this row and compares them to the derived counts, so a new read-only reviewer reds rather than shipping ruleless |
| **#3122 no plain suggestion** — outside its evidence-rule section, no read-only reviewer has a line that opens on the word `SUGGESTION` and then defines it (`:`, `(`, `=`, a dash or a cell separator) — a rung where `SUGGESTION` is not the line's leading word is outside the guard; and no panel review skill or review-loop shard mentions the removed suggestion carry (`adjudicated_path`, `REVIEW_ADJUDICATED`, waived suggestions). *(Summarised, not restated: the rung shape and the needles live in the sweep.)* | `ARCHITECTURE.md` — *Terminating severity bars (#1433)* | `tests/reviewer-no-plain-suggestion.bats` (#3171), each guard mutation-checked in a fixture repo | guard 1: the #1584 roster minus its exemptions (the same derivation as `tests/reviewer-evidence-rule.bats`, and asserted equal to the agents carrying the evidence-rule heading); guard 2: `git ls-files '*/skills/review/SKILL.md'` plus every tracked `.md` under `development/skills/resolve-issue/reference/review-loop/`, `briefs/` included, each list asserted non-empty |
| **resolve-issue section pointers** — every `§N.M` pointer resolves to a `### N.M` heading in resolve-issue's `SKILL.md`, unless its own line names another document (`design doc`, `design spec`, `SETUP.md`), which makes it foreign and exempt; every step-2 spelling resolves to the round protocol's `2. **One loop invocation.**` item, found by that title, whose span still carries the not-applicable-on-a-full-round and `STALE_FINDINGS` arms; and the `### 3.5` section still routes to that protocol (#1492). Pointers to other steps index a different numbered list and are out of scope | `development/skills/resolve-issue/SKILL.md` — its `### N.M` headings; the step-2 item in `development/skills/resolve-issue/reference/review-loop/step-2-invocation.md`, whose recovery arms continue in `development/skills/resolve-issue/reference/review-loop/exit-2-stale-findings.md` since #2055 split the round protocol | `tests/reference-pointer-sweeps.bats` | `git ls-files '*.md' '*.zsh' '*.sh' '*.json'` minus `docs/superpowers/**` and `tests/**` — 105 resolve-issue pointers, 3 foreign pointers and 19 step-2 pointers (a step-2 pointer wrapped across two lines counts: each file is flattened first). The sweep reads all three figures back out of this row |
| **Work-dir artifact names** — every `<work-dir>/`-prefixed artifact the swept markdown names, normalised (prefix dropped, round token rewritten to `<N>`), is a stem the loop script writes, or a recorded session-written exception (#1492). Bare mentions without the prefix are out of scope | `development/skills/resolve-issue/scripts/resolve-story-loop.zsh` — every `$work_dir/…` stem it names | `tests/reference-pointer-sweeps.bats` | the `*.md` half of the section-pointer roster — 20 instruction-site files naming 34 distinct stems, with these session-written exceptions: `decided-<N>.log`, `risk-<N>.json`, `handoff-<N>-<N>.json`, `verdict-<N>-<N>.json`, `findings-round-<N>.json`, `carry-lines-<N>.txt`, `carry-round-<N>.json`, `decides-retired.txt`, `decides-ran-<N>.txt`, `findings-round-<N>-carry.json`, `verify-<N>-carry.json`, `gate-<N>.stderr`, `outcome-<N>-<N>.json`, `decisions-asked.json` (the first two written in *The decided pass* and *The risk pass*, the next two through `round-handoff.zsh`, #1934, whose `<kind>` segment the sweep's normalisation also reads as `<N>`, the next three by the panel subagent, *Round subagents*, #1935, the next two by the conductor and the decide subagent, *Decide subagent brief*, #1936, the next two by the panel subagent's `carry-redispatch` mode, *Verdict recovery arms*, #1937, the next by the round gate's launch, *Narrating long waits*, #2198, the next through `round-outcome.zsh`, *Round outcome contract*, #3443, whose `<kind>` segment the sweep also reads as `<N>`, and the last by the re-dispatched step or a root in session, *The round hand-off*, #3493). The sweep reads both figures and the exception list back out of this row; `scripts/recount-pins.zsh` derives the two figures, and its `--write` moves them (#3546) |
| **resolve-issue reference pointers** — every `reference/<path>.md` mention resolves to an existing file under `development/skills/resolve-issue/`, and every `§ <title>` that follows one names a heading in that file: equal to it, or sharing a word-bounded prefix with it (#2055). Mentions of `docs/reference/` are out of scope, by the pattern's left boundary | the files themselves — each mention's target and that target's headings | `tests/reference-pointer-sweeps.bats` | `git ls-files` over resolve-issue's `SKILL.md`, every file under its `reference/`, its `scripts/`, `development/agents/round-*.md`, every `*/skills/resolve-profile/SKILL.md`, `ARCHITECTURE.md` and `MAINTAINING.md` — 332 reference mentions, of which 69 titled pointers carry a `§ <title>`. The sweep reads both figures back out of this row; `scripts/recount-pins.zsh` derives them, and its `--write` moves them (#3546) |
| **Philosophy-page links** — every absolute repo link out of the docs resolves to a tracked path, and every shipped-plugin citation into the page resolves to a `{#pillar-N}` id; the red on a moved or renamed mechanism is the page's docs-impact signal (#1627, #1631). *(Pins resolution, not wording.)* | `docs/explanation/philosophy.md` | `tests/philosophy-links.bats` | `git ls-files docs \| grep -E '\.md$'` minus `docs/superpowers/**`, kept to pages carrying a `blob/main/` or `tree/main/` link — 28 pages, 115 links (113 `blob/main/` + 2 `tree/main/`), 57 distinct paths; and `git ls-files 'development*/**'` kept to files carrying `explanation/philosophy/#pillar-<digit>` — 5 files, 7 citations. The sweep reads all five figures back out of this row |

**Every roster is deliberately scoped, and no scope is an accident.** The
closing-sweep roster (#1434) is the widest and the simplest: every tracked
`*.md` outside `docs/superpowers/**`, narrowed to the sites that carry the
literal grant clause. It can afford that width because the clause is a distinct
sentence rather than a flag name, so membership needs no proxy — and it must
have it, because the rule's restatements are spread across an instruction skill,
a user-facing explanation and the contract doc rather than clustered in one
plugin. The panel-duties roster (#1434) is the narrowest and needs no clause
proxy at all: its members are identified by *path* — every
`development-*/skills/review/SKILL.md` — so the roster cannot drift from the
population, and the needles it then applies are load-bearing fragments rather
than whole sentences, because the two duties are deliberately worded per panel.
The profile roster (#1504) is the same path-identified shape, one directory
over: every `development-*/skills/resolve-profile/SKILL.md`. It is the only one
whose population is expected to *grow on a schedule* — #1505 adds five profiles
at once — which is why its count is recorded here and asserted exactly rather
than as a floor: the growth has to be a deliberate edit to this row, not a
silent widening.
The other two are narrower than the closing sweep's, for the reasons below. The
gate's own roster (#1206) sweeps `development/skills/bootstrap`, `docs/`, this file and
`ARCHITECTURE.md`; a restatement of the gate's rules landing in the root
`README.md`, a sibling topic plugin or `tests/` is out of roster on purpose,
because those describe the gate rather than state its rules. Widen it if that
stops being true.

**The IaC roster is scoped to the `development` plugin and `docs/`, and that is
a decision.** Membership is decided by naming the *flag*; the clause is judged on
how the site states the *rule*. Sibling topic plugins
(`development-kubernetes/`, `development-opentofu/`) and `README.md` describe
primary-**eligibility** — which plugin may declare `primary:` for a
language-less repo — rather than which CI workflow gets rendered, so they are
out of roster on purpose. Widen the roster if that ever stops being true.

**Known residue, so the registry is not read as stronger than it is.** The
entries below are recorded here rather than fixed, each wanting its own issue —
stated without a count so the next addition cannot desynchronise it:

1. `tests/bootstrap-iac-pipeline.bats`'s *the `--iac-only` qualifier is stated
   identically at every restatement* (#1154) walks a **closed, hand-written
   three-file list**. It predates this pattern and should be converted to a
   derived roster.
2. **The three pre-#1432 clause sweeps in `tests/no-cluster-deploy.bats` are
   still file-scoped** — the three-exemptions, `--dry-run`-value and
   command-set sweeps flatten the whole file and needle it. On
   `bootstrap/SKILL.md` that is near-vacuous for the command-set sweep, whose
   needles include bare `create`, `delete` and `install`: dropping a verb from
   §3a's restatement is satisfied by any other use of the word in a 5000-line
   document. Only the #1432 guarded-creator sweep is statement-scoped. So
   *Scope the needle to the statement* describes where this invariant is going,
   not everywhere it already is.
3. The **IaC roster is derived from sites naming the `--iac-only` flag**, not
   from the rule's own spellings, so sibling topic plugins, the plugin
   manifests, `README.md` and `development/skills/maintenance/SKILL.md` state
   the selection outside its reach. `tests/iac-selection-rule.bats`'s header
   enumerates them.
4. **Both #1434 sweeps are file-scoped and carry no recorded mutation
   control.** The closing-sweep grant sweep and the panel-duties sweep in
   `tests/review-loop-budget-consistency.bats` needle whole files — including a
   5000-line `SKILL.md` and `ARCHITECTURE.md` — rather than the statement, and
   neither records the two-site mutation control *Carry a non-vacuity control*
   asks for. What each does carry is a **derived roster with an asserted size**,
   which is the property that stops a new site landing unguarded; the needles
   are then load-bearing fragments of the rules themselves (`exactly one round` … `beyond`,
   `never a licence to`, `fix_verification_path` — split here on purpose: the
   grant sweep derives its roster by grepping every tracked `*.md` for that
   needle as ONE line, so quoting it whole would add this file to the roster
   and red the test with no rule having changed), not incidental
   words, so file scope costs less here than it does for the command-set sweep
   in residue 2. Read the two rows as "the roster cannot rot", not as "the
   statement cannot drift within a file". The closing-sweep row carries a
   second, narrower gap of the same kind: the grant's one-round size is stated
   twice in the script — once as the promotion's `round + 1`, which the sweep
   derives from, and once as the `--resume` adoption clamp's `effective_max + 1`,
   which nothing derives from. A retune would have to move both.

### The #1206 lockstep, in detail

**The #1206 gate has a prose lockstep of its own.** Its v1 command set and its
three exemptions are restated in **seven** places — the checker's header
(`templates/common/scripts/check-no-cluster-deploy.zsh`) is the authoritative
one, and the other six must follow it:

| Site | Carries |
| --- | --- |
| `templates/common/scripts/check-no-cluster-deploy.zsh` header | **authoritative** — full command set, three exemptions, known gaps, the guarded-creator narrowing |
| `templates/common/.github/workflows/no-cluster-deploy.yml.tmpl` header | the three exemptions, in summary + the guarded-creator clause (#1432) |
| `templates/common/SETUP.md.tmpl` §3h | the consumer-facing table + all three exemptions + known gaps + the guarded-creator clause |
| `templates/common/CLAUDE.md.tmpl` | the agent-facing CI bullet + the guarded-creator clause (#1432) |
| `templates/common/CONTRIBUTING.md.tmpl` | the contributor-facing CI bullet — a summary that points at §3h, so deliberately outside the exemption-enumerating gate |
| `development/skills/bootstrap/SKILL.md` §3a | the bootstrap instruction's own restatement + the guarded-creator clause (#1432) |
| `docs/how-to/keep-app-repos-out-of-the-cluster.md` | this repo's how-to + the guarded-creator clause + **its own `Known gaps (v1)` mirror** (#1432) |

Widening the command set or changing an exemption's scope moves all seven; the
checker's header says "anywhere this script's rules are restated, all three have
to be", and this is the list of where. **Rebuild the list rather than trusting
it** — a prose lockstep rots exactly as this one did (#1206's own round 3 found
it naming four sites when there were seven, after a `--dry-run` rule change
reached only two):

```sh
grep -rln 'no-cluster-deploy' development/skills/bootstrap docs MAINTAINING.md \
  ARCHITECTURE.md | LC_ALL=C sort \
  | grep -vE '^(MAINTAINING|ARCHITECTURE)\.md$|/scripts/|^docs/(how-to/index|reference/repo-scripts)\.md$'
```

The bare `grep` returns fifteen paths; the filter above drops the **nine** that
are **wiring, index or authoritative** sites and carry no restatement —
`MAINTAINING.md`, `ARCHITECTURE.md`, `docs/how-to/index.md`,
`docs/reference/repo-scripts.md`, and five paths under a `scripts/` directory
(four wiring scripts plus the authoritative header) — leaving the six the table
lists. `restatement_sites()` in `tests/no-cluster-deploy.bats` is the
authoritative filter — this snippet mirrors it, so if the two ever disagree,
the test wins.

`tests/no-cluster-deploy.bats` pins the substantive clauses across the
restatements, so a rule change that misses one reds rather than drifting. And
`kubernetes-ci.yml.tmpl` pins `KYVERNO_VERSION`, where a Kyverno minor can add
policy *kinds* the pinned CLI cannot evaluate — which the gate script that
workflow runs reports as a failure rather than silently passing, so a stale pin
surfaces as a red check in a consumer repo.
