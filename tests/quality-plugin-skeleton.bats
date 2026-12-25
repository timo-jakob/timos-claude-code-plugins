#!/usr/bin/env bats
#
# The `quality` plugin skeleton (#3831, child 1 of epic #3830).
#
# `quality` is the family's third part: it reads requirements and never
# implementation code. This suite pins the shell this story ships — the
# manifest, the marketplace entry and the registries a new plugin must appear
# in — plus the ARCHITECTURE.md section that states the plugin's one rule,
# scoped to that section so a clause stated elsewhere in the document cannot
# satisfy it.
#
# It also holds the sweep that guards the rule itself: no skill or agent under
# quality/ may name a source path, a diff or a commit log as its input. It runs
# over the plugin's one agent, acceptance-author (#3833), and is proved on a
# fixture too, so a sweep that matches nothing is still seen to match.
#
# No version prefix is asserted here on purpose. A skeleton suite that pins one
# puts its plugin under the shipped-slice override (MAINTAINING.md), and
# `quality` versions by the ordinary tiers.

bats_require_minimum_version 1.5.0

load assertions

setup() {
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  PLUGIN_DIR="$REPO_ROOT/quality"
  PLUGIN_JSON="$PLUGIN_DIR/.claude-plugin/plugin.json"
  MARKETPLACE="$REPO_ROOT/.claude-plugin/marketplace.json"
  ENTRY='.plugins[] | select(.name == "quality")'
  ARCH="$REPO_ROOT/ARCHITECTURE.md"
  # terminated by a generic `^##` so the scope stops at the next heading of any
  # level, never widening into a sibling section
  SECTION="$(sed -n '/^### The `quality` plugin — reads requirements, never implementation code/,/^##/p' "$ARCH" \
               | tr -s '[:space:]' ' ')"
  PLUGINS_SECTION="$(awk '/^## quality$/ { on = 1; print; next } on && /^## / { exit } on' \
                       "$REPO_ROOT/docs/reference/plugins.md" | tr -s '[:space:]' ' ')"
}

# source_inputs <plugin dir> — every line of a skill or agent under it that
# names a source path, a diff or a commit log. Prints nothing for a clean plugin.
source_inputs() {
  local dir="$1" f
  for f in "$dir"/agents/*.md "$dir"/skills/*/SKILL.md; do
    [ -f "$f" ] || continue
    grep -nH -e 'src/' -e 'git diff' -e 'git log' -e 'git show' -e '--diff' "$f" || true
  done
}

@test "quality's plugin.json names the plugin and a version" {
  run jq -r .name "$PLUGIN_JSON"
  [ "$status" -eq 0 ]
  [ "$output" = "quality" ]
  run jq -r .version "$PLUGIN_JSON"
  [ "$status" -eq 0 ]
  matches "$output" '^[0-9]+\.[0-9]+\.[0-9]+$'
}

@test "the marketplace lists quality from ./quality with category quality and plugin.json's version" {
  run jq -r "[$ENTRY] | length" "$MARKETPLACE"
  [ "$output" = "1" ]
  run jq -r "$ENTRY | .source" "$MARKETPLACE"
  [ "$output" = "./quality" ]
  run jq -r "$ENTRY | .category" "$MARKETPLACE"
  [ "$output" = "quality" ]
  local pv mv
  pv="$(jq -r .version "$PLUGIN_JSON")"
  mv="$(jq -r "$ENTRY | .version" "$MARKETPLACE")"
  [ -n "$pv" ]
  [ "$pv" = "$mv" ]
  [ "$(jq -r .description "$PLUGIN_JSON")" = "$(jq -r "$ENTRY | .description" "$MARKETPLACE")" ]
}

@test "the manifest's description states the plugin's one rule" {
  contains "$(jq -r .description "$PLUGIN_JSON")" 'it reads requirements and never implementation code'
  contains "$(jq -r .description "$PLUGIN_JSON")" 'acceptance-seal/v1'
}

@test "quality ships no gather script, maintenance dispatcher, resolve profile or review panel" {
  [ -d "$PLUGIN_DIR" ]
  run bash -c "ls -d '$PLUGIN_DIR'/scripts/gather-* 2>/dev/null"
  [ -z "$output" ]
  [ ! -e "$PLUGIN_DIR/skills/maintenance" ]
  [ ! -e "$PLUGIN_DIR/skills/resolve-profile" ]
  [ ! -e "$PLUGIN_DIR/skills/review" ]
  local mscripts="$REPO_ROOT/development/skills/maintenance/scripts"
  [ -d "$mscripts" ]
  [ ! -e "$mscripts/gather-quality-findings.zsh" ]
  [ ! -e "$mscripts/gather-quality-findings.sh" ]
}

@test "the seal script ships executable, as a zsh script" {
  local script="$PLUGIN_DIR/scripts/acceptance-seal.zsh"
  [ -x "$script" ]
  [ "$(head -n 1 "$script")" = "#!/usr/bin/env zsh" ]
}

@test "no skill or agent under quality/ names a source path, a diff or a commit log as input" {
  [ -d "$PLUGIN_DIR" ]
  [ -f "$PLUGIN_DIR/agents/acceptance-author.md" ]
  run source_inputs "$PLUGIN_DIR"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "that sweep flags an agent and a skill that do name one" {
  local fx="$BATS_TEST_TMPDIR/plugin"
  mkdir -p "$fx/agents" "$fx/skills/author-tests"
  printf '%s\n' '---' 'name: clean-author' '---' 'Work only from the bundle directory.' > "$fx/agents/clean-author.md"
  run source_inputs "$fx"
  [ -z "$output" ]
  printf '%s\n' '---' 'name: peeking-author' '---' 'Read src/orders/export.py for context.' > "$fx/agents/peeking-author.md"
  printf '%s\n' '---' 'name: author-tests' '---' 'Start from the output of git diff main.' > "$fx/skills/author-tests/SKILL.md"
  run source_inputs "$fx"
  [ "${#lines[@]}" -eq 2 ]
  contains "$output" "agents/peeking-author.md:4:Read src/orders/export.py for context."
  contains "$output" "skills/author-tests/SKILL.md:4:Start from the output of git diff main."
}

@test "ARCHITECTURE.md lists quality in the plugin family tree" {
  local tree
  tree="$(awk '/^## Plugin family$/ { on = 1; next } on && /^```$/ { exit } on' "$ARCH")"
  contains "$tree" 'quality                  ← outside the language/topic model: the seal on acceptance tests (see below)'
}

@test "ARCHITECTURE.md states quality's one rule, what it owns and that it is outside the language/topic model" {
  [ -n "$SECTION" ]
  contains "$SECTION" '`quality` (directory `quality/`, epic #3830) is the third part of the family, beside `product` and `development`.'
  contains "$SECTION" '**A `quality` skill or agent takes documents that describe behaviour from outside as its input, and never implementation code.**'
  contains "$SECTION" 'A diff, a commit log, a source path or an implementing session'"'"'s plan is not an input either.'
  contains "$SECTION" 'the manifest `tests/acceptance/SEALED.json` and `quality/scripts/acceptance-seal.zsh`, the manifest'"'"'s only writer and its checker.'
  contains "$SECTION" '**It is neither a language plugin nor a topic plugin.**'
  contains "$SECTION" 'so maintenance discovery never sees it'
}

@test "ARCHITECTURE.md no longer calls product the one plugin outside the development* naming" {
  local product
  product="$(sed -n '/^### The `product` plugin — outside the language\/topic model/,/^##/p' "$ARCH" | tr -s '[:space:]' ' ')"
  contains "$product" 'is one of the two plugins in this marketplace that are not `development*` plugins (`quality`, below, is the other)'
  lacks "$product" 'is the one plugin in this marketplace'
}

@test "README's plugin table has a quality row" {
  local row
  row="$(grep '^| \*\*quality\*\* |' "$REPO_ROOT/README.md")"
  [ -n "$row" ]
  contains "$row" 'it reads requirements and never implementation code'
  contains "$row" '`acceptance-seal/v1`'
}

@test "docs/reference/plugins.md has a quality section naming the script's four modes" {
  [ -n "$PLUGINS_SECTION" ]
  contains "$PLUGINS_SECTION" 'it reads documents that describe behaviour from outside, and never implementation code'
  contains "$PLUGINS_SECTION" 'A repo has adopted quality when that manifest exists on its default branch.'
  contains "$PLUGINS_SECTION" '| `acceptance-seal.zsh seal` |'
  contains "$PLUGINS_SECTION" '| `acceptance-seal.zsh check --repo` |'
  contains "$PLUGINS_SECTION" '| `acceptance-seal.zsh check --repo --base --ledger` |'
  contains "$PLUGINS_SECTION" '| `acceptance-seal.zsh evidence` |'
  contains "$PLUGINS_SECTION" '| `acceptance-seal.zsh approval` |'
}

@test "docs/reference/plugins.md names the agent and its three scripts" {
  contains "$PLUGINS_SECTION" '| `validate-author-verdict.zsh` |'
  contains "$PLUGINS_SECTION" '| `validate-dispute.zsh` |'
  contains "$PLUGINS_SECTION" '| `dry-run-tests.zsh` |'
  contains "$PLUGINS_SECTION" 'The plugin ships one agent, `acceptance-author`'
  contains "$PLUGINS_SECTION" 'Its tools are Read, Write, Glob and Grep, so it has no shell.'
  lacks "$PLUGINS_SECTION" 'ships no skill and no agent yet'
}

@test "the agent's three scripts ship executable, as zsh scripts" {
  local s
  for s in validate-author-verdict.zsh validate-dispute.zsh dry-run-tests.zsh; do
    [ -x "$PLUGIN_DIR/scripts/$s" ]
    [ "$(head -n 1 "$PLUGIN_DIR/scripts/$s")" = "#!/usr/bin/env zsh" ]
  done
}

@test "the C4 Container diagram declares quality inside the marketplace boundary" {
  local line
  line="$(grep -F 'Container(quality, "quality", "Claude Code plugin",' "$REPO_ROOT/docs/architecture/c4-container.md")"
  [ -n "$line" ]
  contains "$line" 'outside the language/topic model, never dispatched'
}
