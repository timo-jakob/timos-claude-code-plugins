# Reference

Lookup-oriented material: what exists and exactly what it does. Reach for these
when you already know what you're looking for.

- [Plugin overview](plugins.md) — the narrative tour of each plugin and its
  purpose, policies, and composition.
- [Commands](commands.md) — every slash command, **generated from skill
  frontmatter** (kept in sync with the code by CI).
- [Agents](agents.md) — every agent with its model and tools, **generated from
  agent frontmatter**.
- [API styleguide](api-styleguide.md) — the org API conventions and the Spectral
  rules that enforce them, plus the ruleset's own versioning policy.
- [Target architecture format](target-architecture.md) — the
  `target-architecture/v1` file: its path, its two layers, the clause and
  change fields, and the validator's rules and exit codes.
- [Feature definition format](feature-definition.md) — the
  `feature-definition/v1` file: its path, its fields, the validator's rules, the
  gate, the stamp and the Defined check, with a worked example.
- [Protection contracts](protection-contracts.md) — the `protection-scheme/v1` and
  `protection-needs/v1` files: their paths, their fields, both validators' rules
  and exit codes, with a worked example.
- [Acceptance seal](acceptance-seal.md) — the `acceptance-seal/v1` manifest and
  ledger, the seal script's four modes, its three checks, their rules and exit
  codes.
- [`c4_drift` findings](c4-drift-findings.md) — the finding shape the docs topic
  plugin emits when the Container diagram and detection disagree.
- [Grafana hand-off contract](telemetry-grafana-handoff.md) — what the separate
  cross-repo reporting repo ingests: the shared directory, the glob, the closed
  `telemetry/v1` envelope, the join keys, and the reference dashboard.
- [Product board](product-board.md) — the rule that derives each board card's
  Status from issue state, and `sync-board.zsh`, which applies it.
- [Repo scripts](repo-scripts.md) — the helper scripts under `scripts/`, and the
  scripts bootstrap emits into a target repository.
- [`.maintenance.yml`](maintenance-yml.md) — the keys bootstrap records in a
  target repository: `primary:`, `approval:`, `gate:` and `tools:`.
- [Requirements](requirements.md) — platform and runtime dependencies.

For the authoritative architecture & schema contract, see
[`ARCHITECTURE.md`](https://github.com/timo-jakob/timos-claude-code-plugins/blob/main/ARCHITECTURE.md) at the repo root.
