# Claude Code Plugins

A collection of plugins for [Claude Code](https://docs.anthropic.com/en/docs/claude-code)
that **bootstrap new projects with a quality + security toolchain baked in**,
then **maintain, review, and ship** changes with maximum safe automation —
pulling a human into the loop only when human judgment is genuinely required.

## Why

Bootstrap projects fast, ship high-quality and secure-by-default software, and
use Claude for maximum automation — building the seams, gates, and policies
today so that as the model gets stronger, the share of work it can safely close
out without a human grows automatically.

Read more: [The six pillars](docs/explanation/philosophy.md) ·
[Motivation & current gaps](docs/explanation/motivation.md) ·
[Why per-language plugins?](docs/explanation/why-per-language-plugins.md) ·
[The Claude Approver](docs/explanation/claude-approver.md).

## What's in the box

| Plugin | Purpose |
| --- | --- |
| **development** | Language-agnostic workflow tooling — bootstrap, maintenance orchestrator, scheduled maintenance, commit, resolve-issue, refine-issue, open-pr, branch naming |
| **development-python** | Full Python maintenance tier — triage, autonomous upgrades, coverage, review, Approver |
| **development-java** | Full Java/Gradle maintenance tier (Gradle + Kotlin DSL only) |
| **development-swift** | Full Swift maintenance tier — incl. Swift 6 migration |
| **development-go** | Full Go maintenance tier — triage, coverage, autonomous upgrades, review, Approver, proto-first advisors |
| **development-javascript** | JavaScript/TypeScript language plugin (Node + browser) — maintenance dispatch (ESLint + Prettier), CI fixing, the `/development-javascript:review` panel and the resolve profile; contract-consumer machinery, coverage, vendor PRs and the approver come later |
| **development-spring** | Topic plugin for Spring Boot 4+ (composes alongside development-java) |
| **development-claude-plugin** | Topic plugin for repos that *are* Claude Code plugins — validators + test harness |
| **development-docs** | Topic plugin for documentation (C4 architecture docs; marker `docs/architecture/`) — dispatch path only in v1 |
| **development-react** | Topic plugin for React (composes alongside development-javascript; marker `react` in a `package.json`'s runtime deps) — composition wiring, plus the `/development-react:review` topic panel (#959) that runs beside the JavaScript panel |
| **development-kubernetes** | Topic plugin for infrastructure-as-code (Kubernetes manifests, Helm, Kustomize, Argo CD; may be *primary* for a repo with no application language) — ownership boundary, maintenance dispatch, and the agents and review panel in v0.3; its CI pipeline ships as a `development` bootstrap template (one requirable check, `gate`, over *rendered* output); test fixtures still to come |
| **development-opentofu** | Topic plugin for cloud provisioning (OpenTofu + Terraform-compatible HCL; may be *primary* for a repo with no application language) — ownership boundary, marketplace registration, maintenance dispatch and the agents and review panel only in v0.3 (the CI check pipeline and test fixtures follow); no approver agent, because a provisioning change can destroy state no rollback recovers |
| **development-composition** | Topic plugin for the composition repo type — one repo per constellation that pins its members' published images in a `.claude-workspace.yaml` manifest and owns promotion (*primary*-eligible: `primary: composition`) — ownership boundary, the `claude-workspace/v1` contract, its validator, the bootstrap scaffold with its promote-to-prod workflow and Renovate image-tag config, and the maintenance gather and dispatcher (manifest findings escalated to a human, Renovate bumps triaged by an injection-hardened agent), and the `/development:resolve-issue` repo type with its review panel and resolve profile, only in v0.2; `deploy_target` accepts only `none`, so nothing deploys, until the compose and Kubernetes renderers exist |
| **development-shell** | Topic plugin for the shell repo type — a repo whose content is shell scripts, container files and bats tests, with no application language of its own. Opinionated: zsh preferred, sh strictly POSIX, a new bash script is a finding (bats exempt), and a secret written into a script is always the most serious finding — the `/development-shell:review` panel (script logic and the shell policy, security, bats tests) with the three agents it owns (v0.1), and the resolve profile whose gate runs gitleaks, the shebang syntax check, shellcheck, hadolint and the whole bats suite (v0.2); since #3631 `/development:resolve-issue` types a repo with shell scripts and no detected language as `shell`, so it loads both on its own |
| **product** | The product side — the product charter, the persona registry and PDF + ePub rendering of product documents. Not a language or topic plugin: it takes no part in maintenance, review or resolve. It ships `/product:define-charter` with its `charter-definer` agent, which write a product's charter (`docs/product/charter.md`), and `/product:define-personas` with its `persona-definer` agent, which write the persona registry (`docs/personas.md`); both render their document to a PDF and an ePub ([how-to](docs/how-to/write-and-send-your-product-charter.md)). `/product:capture-idea` parks an idea as one `type:idea` issue, with no interview and no readiness gate ([how-to](docs/how-to/capture-an-idea.md)) |
| **quality** | The quality part — it reads requirements and never implementation code. Not a language or topic plugin: it takes no part in maintenance discovery or review. It ships the seal on a repo's acceptance tests (`acceptance-seal/v1`): the manifest `tests/acceptance/SEALED.json` and `quality/scripts/acceptance-seal.zsh`, the manifest's only writer and its checker, and the agent `quality:acceptance-author`, which writes a story's acceptance tests from requirements alone. Why, and how a repo adopts it: [The quality part](docs/explanation/quality-part.md) and [Adopt quality](docs/how-to/adopt-quality.md) |

Full command + agent inventory: **[docs/reference/plugins.md](docs/reference/plugins.md)**.

## Install & use

```sh
claude --plugin-dir ./development --plugin-dir ./development-python
```

```bash
/development:bootstrap        # install the quality + security toolchain
/development:maintenance      # fix everything safely fixable on this project
/development:resolve-issue 42 # drive an issue (or epic) to a merge-ready PR
/development:schedule-maintenance enable  # run maintenance every night on this Mac
```

Maintenance works security, dependency updates, bugs and code quality in that
order, and each one alone with `--concern=<name>`. To run it unattended every
night, see **[Run maintenance on a schedule](docs/how-to/run-maintenance-on-a-schedule.md)**.

New here? Start with the **[Getting started tutorial](docs/tutorials/getting-started.md)**.
Prerequisites (macOS + Homebrew, `gh`): **[Requirements](docs/reference/requirements.md)**.

## Documentation

Full documentation lives under **[`docs/`](docs/index.md)** and follows the
[Diátaxis](https://diataxis.fr/) framework:

- 📚 **[Tutorials](docs/tutorials/index.md)** — learning-oriented
- 🔧 **[How-to guides](docs/how-to/index.md)** — task-oriented
- 📖 **[Reference](docs/reference/index.md)** — lookup
- 💡 **[Explanation](docs/explanation/index.md)** — concepts & rationale
- 🏗 **[Architecture](docs/architecture/index.md)** — C4 System Context + Container diagrams

Contributor-facing contracts stay at the repo root:
[`ARCHITECTURE.md`](ARCHITECTURE.md) (architecture & schema) and
[`MAINTAINING.md`](MAINTAINING.md) (quarterly template refresh).

## Contributing

`main` is protected: PRs only, 1 approving review, all required checks green, and
**cryptographically signed commits required**. See
**[How-to: contribute](docs/how-to/contributing.md)** for the SSH-signing setup.

## License

MIT
