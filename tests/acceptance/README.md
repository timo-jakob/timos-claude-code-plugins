# Acceptance tests

Outside-in test cases spun out from a story's `story-spec/v1` block (the
`test-case` issue convention, #671 — see ARCHITECTURE.md). Each file here
implements one story's `test_cases[]`, one bats test per `tc-*` id, named for
that id so the mapping back to its issue is mechanical.

Layout follows the #243 convention — one directory per **surface**, keyed by the
case's `tooling`:

| `tooling` | directory |
| --- | --- |
| `curl` | `rest/` |
| `grpcurl` | `grpc/` |
| `playwright` | `web/` |
| `cli` | `cli/` |

## These are NOT part of the default gate — on purpose

`run-gate.zsh` runs `bats tests`, and **bats does not recurse without `-r`**, so
nothing under `tests/acceptance/` runs in the normal suite or in `script-tests`.
That is deliberate, not an oversight:

- these cases exercise a **running service** built from a bootstrap template, so
  they need a toolchain the default suite deliberately does not have
  (`tests/ops-api-language-payloads.bats` states the same rule for every ops-api
  payload). Note the default suite is not literally offline — it fetches the
  pinned IaC toolchain, and since #1360 the two `verify-python-state:` cases
  reach PyPI in the container too — but that is a short, declared list, not a
  package registry standing up a running service;
- **standing up this tier and its CI execution is #243's concern.** A story that
  writes cases into the tree does not also get to wire the runner.

So treat a green run here as *authoring-time and on-demand* evidence, not as a
gate. The always-on gate for these payloads is the grep-based structural suites —
`tests/ops-api-language-payloads.bats` for the ops surfaces and
`tests/swift-resilience-payload.bats` for the Swift resilience payload — plus the
`ops-conformance` CI job that
bootstrap installs in the **target** repo.

## Running them

Each suite provisions its **own** sandbox — one directory per test file, under a
cache directory **outside** the repository — and reuses it on later runs. First
run downloads dependencies.

The split is not tidiness: provisioning prunes `src/` and `dist/` before
recompiling, so one shared directory would let one suite's prune land while the
other's fixtures are executing `node dist/main.js`. The sandbox is therefore
keyed by **test file *and* worktree** — the second because this repo works in
`.claude/worktrees/`, and a run in one tree would otherwise recompile over
another tree's payload and report green about the wrong source. On top of that,
each provision takes an atomic lock on its own sandbox, so a re-run started
before the previous one finished cannot interleave two `npm install`s in one
tree.

The keying is what makes `--jobs` and concurrent runs safe; the lock only covers
provisioning, which is why it could not have done the job on its own.

One case neither can separate is a **re-run of the same suite in the same tree**
while the previous run's tests are still going — same key, and the lock is long
released. So the provisioner **refuses** rather than recompiling under a live
fixture: it exits `3` with `node-ops-sandbox: … is in use by a running fixture`.
Wait for that run to finish, or kill the fixture. (Exit `1` is a provisioning
failure on the harness's side and `2` means the inputs are wrong — bad usage, a
missing tool, or a missing/malformed template file — so a runner can tell the
three apart without matching on wording.)

```bash
# the Node ops-api payload (#936) — 15 story cases + 2 harness cases
# (this runs every cli/ suite below too — composition-renovate.bats's Docker
# dry-runs included, which pull ~1 GB on a host with Docker)
bats tests/acceptance/rest tests/acceptance/cli

# the Node resilience payload (#1145) — 9 story cases, 7 rest + 2 cli: builds
# BOTH templates (node-ops-sandbox.zsh --with-resilience), then kills real
# upstream processes to trip the breakers; one case waits out the 10s reset
bats tests/acceptance/rest/javascript-resilience.bats tests/acceptance/cli/javascript-resilience.bats

# the Swift resilience payload (#1146) — its 10 story cases, across rest/ and
# cli/; the cli half's Linux-parity case docker-builds the fixture
# on swift:6.2 (Docker required, ~2 GB on first pull)
SWIFT="$(xcrun --find swift)" bats tests/acceptance/rest/swift-resilience.bats \
  tests/acceptance/cli/swift-resilience.bats

# resolve-issue story-mode telemetry (#1226) — 13 story cases, offline:
# drives story-telemetry.zsh and the review loop against a scratch repo
bats tests/acceptance/cli/resolve-issue-story-telemetry.bats

# bootstrap's --iac-only gate-job probe (#1641) — 10 story cases, offline:
# drives branch-protection.sh against a scratch GitOps repo, gh/curl stubbed
bats tests/acceptance/cli/bootstrap-iac-gate-probe.bats

# development-opentofu's review panel (#1161) — 5 story cases, offline:
# drives the pre-dispatch gate against a stubbed tofu / tflint
bats tests/acceptance/cli/opentofu-review.bats

# the composition scaffold + promote-to-prod (#1745) — 6 story cases, offline:
# scaffolds an empty repo, then drives promote.zsh against a stubbed `docker`
bats tests/acceptance/cli/composition-scaffold.bats

# the composition scaffold's Renovate config (#1746) — 7 story cases; three
# run the PINNED renovate/renovate image against a local registry:3.1.2 (Docker,
# ~1 GB on first pull) and SKIP without a usable Docker
bats tests/acceptance/cli/composition-renovate.bats

# composition maintenance — marker, gather, dispatcher (#1747) — 6 story cases,
# offline: scaffolds the repo, then runs detect-stack, the orchestrator's marker
# and primary recipes, the gather against a stubbed `gh`, and the planner
bats tests/acceptance/cli/composition-maintenance.bats

# the semgrep gather of the Go, Java and Python gathers (#3962) — 7 story
# cases; four run the real semgrep, which downloads its rules from the registry
bats tests/acceptance/cli/maintenance-semgrep-gather.bats

# the Go gather's first-party .proto rule (#4062) — 6 story cases, needs no network
bats tests/acceptance/cli/maintenance-go-first-party-protos.bats

# the maintenance debt tracker on unusable findings files (#3987) — 4 story
# cases — and on a failed scan beside findings (#4002) — 5 story cases,
# offline: drives track-debt-issues.zsh against a stubbed `gh`
bats tests/acceptance/cli/maintenance-debt-tracker.bats

# the org API styleguide ruleset (#689 + #944) — 40 cases:
#   9 + 13 story, 15 clause-isolating, 2 #1330 premise, 1 seed-lint
bats tests/acceptance/cli/api-styleguide.bats
```

**The styleguide suite stands up no service.** It
lints committed fixtures with `npx --yes @stoplight/spectral-cli@<pinned>`, so
it needs `node`, `npx`, `jq` and network access on the first run (to fetch
spectral) — but none of the sandbox machinery below. It pins spectral to an
exact version rather than the shipped job's floating `@6`, because an upstream
minor can retire an inherited `spectral:oas` rule and change these fixtures'
verdicts with no change in this repo. Note that the `bats tests/acceptance/cli`
invocation above also runs it.

**The composition suite stands up no service or registry.** It needs `zsh`,
`jq`, mikefarah `yq` and `actionlint`, and resolves digests through a stubbed
`docker`, so it runs offline.

**The composition Renovate suite is the one that needs Docker.** Its dry-run
cases start the pinned `registry:3.1.2`, push one or two tags to it with `curl`, and
run the pinned `renovate/renovate:44.115.13` with `--platform=local
--dry-run=full` inside the registry's network namespace, judging Renovate's JSON
update records. Without a usable Docker those three cases skip with one agreed
reason — a deliberate exception to the fail-loudly rule below, which the story
(#1746) chose so the suite still runs its Docker-free cases anywhere — and
`tc-error-docker-absent` pins that skip so it can never pass silently. It also
needs `zsh`, `jq`, mikefarah `yq`, `python3`, `curl` and `sha256sum` or
`shasum`.

**The story-telemetry suite stands up no service either.** It needs only `zsh`,
`jq` and `git`, runs fully offline against a scratch repo (detection stubbed,
nothing reaching GitHub), and is likewise also run by the
`bats tests/acceptance/cli` invocation above. The requirements below are the
Node payloads' — the ops-api one (#936) and the resilience one (#1145), which
share the sandbox.

Requirements: `node` (24+, and for the resilience suites a major inside the
payloads' joint floor `^22 || ^24 || ^26`), `npm`, `curl`, `jq`, `zsh`, `pgrep` (procps), and
network access on the first run. `pgrep` is what the in-use refusal above is
built on, so a missing one is a hard error rather than a silently disarmed guard.
A suite whose toolchain is missing **fails loudly** rather than skipping — a
skipped check that reads as green is the failure mode this repo's test
conventions are written against.

**The Swift resilience suites build a real Swift service.**
`lib/swift-ops-sandbox.zsh` compiles the shipped ops-api and resilience payloads
into ONE executable target — the bootstrapped layout — beside
`lib/swift-fixture-main.swift`, which adds only the world around the service: a
fake `pricing-api` upstream that counts its hits, a simulated `orders-db`, and an
app port. Every breaker state the cases observe is reached by real failing calls
through the payload's catalog. They need a Swift 6.2+ toolchain (`$SWIFT`, default
`swift` — point it at a working one when the shim on `PATH` is broken): the sandbox
manifest declares tools-version 6.1, the payloads' floor, but the ops-api payload's
dependency graph (through swift-otel) now resolves packages that need a 6.2 toolchain
to build. Beyond that they need `curl`,
`jq`, `zsh` and `pgrep`, plus Docker for the parity case. The sandbox follows the
Node one's keying, locking and in-use refusal, with the same typed exit codes.

Override the cache location with `$ACCEPTANCE_CACHE` (default:
`${TMPDIR:-/tmp}/claude-acceptance-cache`). Delete it to force a clean rebuild.
