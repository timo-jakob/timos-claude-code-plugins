#!/usr/bin/env bats
#
# govulncheck's standard-library advisories go to go-runtime-upgrade (#3972).
#
# govulncheck names the standard library with the pseudo-module `stdlib` and a
# Go release as the fix. `go get stdlib@v1.24.5` names no module, so routing
# such a finding to go-major-upgrade could never fix it. These pin the routing
# by content: the planner's one stdlib group and what it carries, the unchanged
# per-module rule beside it, the runtime agent's inputs and output without a
# vendor PR, and the documents that state the routing.

load assertions

setup() {
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  PLANNER="$REPO_ROOT/development-go/agents/go-maintenance-planner.md"
  AGENT="$REPO_ROOT/development-go/agents/go-runtime-upgrade.md"
  SKILL="$REPO_ROOT/development-go/skills/maintenance/SKILL.md"
}

# A file's lines from the first matching $2 up to (not including) the next one
# matching $3, joined into one line so a needle survives re-wrapping.
_section() {
  awk -v from="$2" -v to="$3" '$0 ~ from { on = 1; print; next } on && $0 ~ to { exit } on' "$1" |
    tr -s '[:space:]' ' '
}

_stdlib_rule() {
  _section "$PLANNER" '^[*][*]`govulncheck` findings on `stdlib`' '^### 5a[.]'
}

@test "#3972 the planner puts all stdlib findings into one go-runtime-upgrade group, never go-major-upgrade" {
  local rule
  rule="$(_stdlib_rule)"
  contains "$rule" '**`govulncheck` findings on `stdlib` → ONE `go-runtime-upgrade` group (#3972).**'
  contains "$rule" 'a `stdlib` finding never goes to `go-major-upgrade`.'
  contains "$rule" 'Put all `stdlib` findings of the run into one group'
}

@test "#3972 the stdlib group targets the highest fixed version, without the v prefix" {
  local rule
  rule="$(_stdlib_rule)"
  contains "$rule" '`from_version` — their `current_version`, the Go that was scanned'
  contains "$rule" '`to_version` — the **highest** `target_version` among them, both without the `v` prefix (`v1.24.5` → `1.24.5`)'
}

@test "#3972 the stdlib group carries source, advisory ids and the runtime hook, and no pr_number" {
  local rule
  rule="$(_stdlib_rule)"
  contains "$rule" '- `source: "govulncheck"`;'
  contains "$rule" '- `cve_reference` — the advisory ids of all its findings, comma-separated;'
  contains "$rule" '- the `pre_dispatch_hook` of § 5a, as on a vendor runtime group.'
  contains "$rule" 'It has no `pr_number`.'
}

@test "#3972 the stdlib group is ranked by its findings' scores, not the fixed 0.7" {
  contains "$(_stdlib_rule)" 'Its priority is the max of its findings'"'"' § 2 scores, like every other govulncheck group, never the fixed 0.7 of a vendor runtime group.'
  contains "$(_section "$PLANNER" '^[*][*]Fixed group priority' '^## Output')" \
    'each vendor major/runtime group `0.7` (a standalone dependency migration is higher-value than routine triage), and a govulncheck group, the `stdlib` one included, the max of its findings'"'"' § 2 scores.'
}

@test "#3972 a vendor PR that raises Go in the same run keeps its own group" {
  contains "$(_stdlib_rule)" 'A vendor PR that raises Go in the same run keeps its own § 5a group.'
}

@test "#3972 every other govulncheck module still routes to go-major-upgrade, one group per module" {
  local planner rule
  planner="$(cat "$PLANNER")"
  contains "$planner" '| `govulncheck`, `package` is `stdlib` | `go-runtime-upgrade` (**one** group — see below) | `true` |'
  contains "$planner" '| `govulncheck`, any other `package` | `go-major-upgrade` (one group **per vulnerable module** — see below) | `true` |'
  rule="$(_section "$PLANNER" '^[*][*]`govulncheck` → `go-major-upgrade`' '^[*][*]`govulncheck` findings on `stdlib`')"
  contains "$rule" 'This holds for every module but `stdlib`, which the next paragraph routes.'
  contains "$rule" 'emit **one group per distinct vulnerable module**'
  contains "$(_section "$PLANNER" '^> [*][*]Two exceptions' '^### 4[.]')" \
    'The standard library (`stdlib`) is one of those modules, and its group goes > to `go-runtime-upgrade` instead.'
}

@test "#3972 go-runtime-upgrade accepts a govulncheck source with no vendor PR" {
  local inputs
  inputs="$(_section "$AGENT" '^## Inputs' '^## Procedure')"
  contains "$inputs" '`source` — `"dependabot"`, `"renovate"` or `"govulncheck"`, the trigger'
  contains "$inputs" '**Absent for a `govulncheck` source** (no PR triggered it); then `superseded_prs` is `[]`.'
  contains "$inputs" '`vendor_body` — the PR'"'"'s full body (context only). Absent for a `govulncheck` source.'
  contains "$inputs" '`cve_reference` — the advisory ids the upgrade fixes, comma-separated (context only). Present only for a `govulncheck` source.'
}

@test "#3972 go-runtime-upgrade reports the govulncheck source and no superseded PR" {
  local output_block
  output_block="$(_section "$AGENT" '^## Output' '^## Constraints')"
  contains "$output_block" "\"tool\": \"<source from input — 'dependabot', 'renovate' or 'govulncheck'>\""
  contains "$output_block" '"superseded_prs": [<input pr_number, or nothing for a govulncheck source>]'
}

@test "#3972 go-runtime-upgrade bounds the go floor by to_version, which a run without a PR has too" {
  local agent
  agent="$(tr -s '[:space:]' ' ' <"$AGENT")"
  contains "$agent" '**Bump the `go.mod` `go` floor beyond `to_version`.**'
  contains "$agent" '**Never raise the `go` floor beyond `to_version`** except'
  contains "$agent" 'Raise it to the target when `to_version` is a new minor/major; a patch-only bump may leave it and touch only `toolchain`.'
  contains "$agent" 'you bump the one runtime `to_version` names.'
  lacks "$agent" 'the PR targets'
}

@test "#3972 go-runtime-upgrade reports no action when it changed nothing" {
  contains "$(_section "$AGENT" '^### 7[.] Commit' '^## Escalation')" \
    'If `git status --porcelain` is empty, no pin was below `to_version`: commit nothing and return the output with `"actions_taken": []`, since there is no branch to open a PR from.'
}

@test "#3972 ARCHITECTURE.md states the stdlib routing and no longer calls it not applied" {
  local para
  para="$(_section "$REPO_ROOT/ARCHITECTURE.md" '^[*][*]Go vulnerability [+] dependency layer' '^[*][*]Go proto-first advisors')"
  contains "$para" 'Standard library findings (module `stdlib`) are fixed only by a newer Go, so the planner routes all of a run'"'"'s to one `go-runtime-upgrade` group, whose target is the highest fixed version among them, with no vendor PR needed (#3972).'
  lacks "$para" 'does not apply yet'
}

@test "#3972 the dispatcher skill and the reference docs state the stdlib routing" {
  contains "$(_section "$SKILL" '^- [*][*]govulncheck is the single source of truth' '^## ')" \
    'route to `go-major-upgrade`, one group per module. Findings on the standard library (module `stdlib`) are fixed only by a newer Go, so they route to `go-runtime-upgrade` as one group, with no vendor PR needed (#3972).'
  local plugins agents
  plugins="$(cat "$REPO_ROOT/docs/reference/plugins.md")"
  contains "$plugins" "govulncheck (one group per vulnerable module, the standard library's going to \`go-runtime-upgrade\`)"
  contains "$plugins" "from a vendor PR or from govulncheck's standard-library (\`stdlib\`) advisories"
  agents="$(cat "$REPO_ROOT/docs/reference/agents.md")"
  contains "$agents" 'its standard-library findings going to the runtime-upgrade agent'
  contains "$agents" 'or by govulncheck standard-library advisories that a newer Go fixes'
}

@test "#3990 the gather's govulncheck comment states the routing, no longer 'not routed yet'" {
  local gather comment
  gather="$REPO_ROOT/development/skills/maintenance/scripts/gather-go-findings.sh"
  comment="$(_section "$gather" '^# --- govulncheck' '^#$' | sed 's/ # / /g')"
  contains "$comment" 'Findings on the standard library (module `stdlib`) route to one go-runtime-upgrade group, since only a newer Go fixes them (#3972); every other module'"'"'s route to go-major-upgrade'
  lacks "$(cat "$gather")" 'not routed yet'
}
