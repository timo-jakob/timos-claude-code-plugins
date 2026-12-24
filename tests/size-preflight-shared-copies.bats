#!/usr/bin/env bats
#
# The size pre-flight's shared-copies exemption (#3848). Some scripts ship as
# byte-identical copies in two plugins, and a fix must change both in one PR,
# so a plugin that owns only sides of pairs the inventory lists in full, and
# its own plugin.json, takes no part in the plugin trigger. Every path still
# counts toward the files total. The registry is
# .claude-plugin/shared-copies.json, or --copies.

bats_require_minimum_version 1.5.0

load assertions

setup() {
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  S="$REPO_ROOT/development/skills/resolve-issue/scripts/size-preflight.zsh"
  ARCH="$REPO_ROOT/ARCHITECTURE.md"
  MANIFEST="$REPO_ROOT/.claude-plugin/marketplace.json"
  INV="$BATS_TEST_TMPDIR/inventory.json"
  REG="$BATS_TEST_TMPDIR/shared-copies.json"
  NOREG="$BATS_TEST_TMPDIR/no-pairs.json"
  DEV_COPY="development/scripts/protection/validate-protection-scheme.zsh"
  PROD_COPY="product/scripts/validate-protection-scheme.zsh"
  printf '{"copies": [["%s", "%s"]]}\n' "$PROD_COPY" "$DEV_COPY" > "$REG"
  printf '{"copies": []}\n' > "$NOREG"
}

# Write an inventory from the given paths.
inventory() {
  printf '%s\n' "$@" | jq -R . | jq -s '{files: .}' > "$INV"
}

# preflight <registry> — judge $INV against the real manifest and that registry.
preflight() {
  run --separate-stderr zsh "$S" --file "$INV" --manifest "$MANIFEST" --copies "$1"
}

# The inventory around one registered pair: development's manifest beside its
# copy, so development owns the most files, and one unowned test.
pair_inventory() {
  inventory "$DEV_COPY" "$PROD_COPY" development/.claude-plugin/plugin.json \
    .claude-plugin/marketplace.json tests/protection-technical-stage.bats "$@"
}


@test "both sides of a registered pair, nothing else outside the primary plugin: pass, both paths counted" {
  pair_inventory
  preflight "$REG"
  [ "$status" -eq 0 ]
  printf '%s' "$output" | jq -e '.verdict == "pass" and .triggers == [] and .files == 5
    and .primary_plugin == "development" and .plugins == 2 and .shared_copies == 1' >/dev/null
}

@test "the same inventory without the registry entry stops on the plugin trigger" {
  pair_inventory
  preflight "$NOREG"
  [ "$status" -eq 1 ]
  printf '%s' "$output" | jq -e '.verdict == "stop" and .triggers == ["plugin"] and .shared_copies == 0' >/dev/null
}

@test "only the non-primary side of a registered pair stops on the plugin trigger" {
  inventory "$PROD_COPY" development/.claude-plugin/plugin.json \
    development/skills/resolve-issue/SKILL.md
  preflight "$REG"
  [ "$status" -eq 1 ]
  printf '%s' "$output" | jq -e '.verdict == "stop" and .triggers == ["plugin"]
    and .primary_plugin == "development" and .shared_copies == 0' >/dev/null
}

@test "a registered pair exempts no other file: one extra non-primary file stops" {
  pair_inventory development/skills/resolve-issue/SKILL.md product/scripts/duration-seconds.zsh
  preflight "$REG"
  [ "$status" -eq 1 ]
  printf '%s' "$output" | jq -e '.verdict == "stop" and .triggers == ["plugin"]
    and .primary_plugin == "development" and .shared_copies == 0' >/dev/null
}

@test "#3570's shape passes: both copies, both plugin.json, the marketplace and a test" {
  pair_inventory product/.claude-plugin/plugin.json
  preflight "$REG"
  [ "$status" -eq 0 ]
  printf '%s' "$output" | jq -e '.verdict == "pass" and .triggers == [] and .files == 6
    and .primary_plugin == "development" and .plugins == 2 and .shared_copies == 1' >/dev/null
}

@test "a pair side, its plugin.json and one other owned file is not copy-only: plugin stops" {
  pair_inventory product/.claude-plugin/plugin.json product/scripts/duration-seconds.zsh \
    development/skills/resolve-issue/SKILL.md
  preflight "$REG"
  [ "$status" -eq 1 ]
  printf '%s' "$output" | jq -e '.verdict == "stop" and .triggers == ["plugin"] and .shared_copies == 0' >/dev/null
}

@test "a pair registered in the other order, in a product-primary story: pass" {
  printf '{"copies": [["%s", "%s"]]}\n' "$DEV_COPY" "$PROD_COPY" > "$REG"
  inventory "$PROD_COPY" "$DEV_COPY" product/.claude-plugin/plugin.json product/skills/define-feature/SKILL.md
  preflight "$REG"
  [ "$status" -eq 0 ]
  printf '%s' "$output" | jq -e '.verdict == "pass" and .primary_plugin == "product" and .shared_copies == 1' >/dev/null
}

@test "a copy-only plugin's path still counts toward the bootstrap-straddle rule" {
  printf '{"copies": [["development/skills/bootstrap/templates/x.zsh", "product/x.zsh"]]}\n' > "$REG"
  inventory development/skills/bootstrap/templates/x.zsh product/x.zsh development/skills/bootstrap/templates/y.zsh
  preflight "$REG"
  [ "$status" -eq 1 ]
  printf '%s' "$output" | jq -e '.triggers == ["bootstrap-straddle"] and .shared_copies == 1' >/dev/null
}

@test "a pair is matched after path normalisation" {
  printf '{"copies": [["./%s", "%s/"]]}\n' "$PROD_COPY" "$DEV_COPY" > "$REG"
  pair_inventory
  preflight "$REG"
  [ "$status" -eq 0 ]
  printf '%s' "$output" | jq -e '.verdict == "pass" and .shared_copies == 1' >/dev/null
}

@test "the default registry is .claude-plugin/shared-copies.json under the cwd" {
  local w="$BATS_TEST_TMPDIR/repo"
  mkdir -p "$w/.claude-plugin"
  cp "$MANIFEST" "$w/.claude-plugin/marketplace.json"
  pair_inventory
  run --separate-stderr bash -c 'cd "$1" && zsh "$2" --file "$3"' _ "$w" "$S" "$INV"
  [ "$status" -eq 1 ]
  printf '%s' "$output" | jq -e '.triggers == ["plugin"]' >/dev/null
  cp "$REG" "$w/.claude-plugin/shared-copies.json"
  run --separate-stderr bash -c 'cd "$1" && zsh "$2" --file "$3"' _ "$w" "$S" "$INV"
  [ "$status" -eq 0 ]
  printf '%s' "$output" | jq -e '.verdict == "pass" and .shared_copies == 1' >/dev/null
}

@test "a default registry that exists but cannot be read is a usage error (exit 2)" {
  [ "$(id -u)" -ne 0 ] || skip "root reads a mode-000 file"
  local w="$BATS_TEST_TMPDIR/locked-repo"
  mkdir -p "$w/.claude-plugin"
  cp "$MANIFEST" "$w/.claude-plugin/marketplace.json"
  cp "$REG" "$w/.claude-plugin/shared-copies.json"
  chmod 000 "$w/.claude-plugin/shared-copies.json"
  pair_inventory
  run --separate-stderr bash -c 'cd "$1" && zsh "$2" --file "$3"' _ "$w" "$S" "$INV"
  chmod 600 "$w/.claude-plugin/shared-copies.json"
  [ "$status" -eq 2 ]
  [ -z "$output" ]
  contains "$stderr" 'shared-copies registry unreadable'
}

@test "a malformed registry is a runtime error: exit 3, nothing on stdout" {
  local bad
  pair_inventory
  for bad in '[]' '{}' '{"copies": {}}' '{"copies": [["a"]]}' '{"copies": [["a", "b", "c"]]}' \
    '{"copies": [["a", 1]]}' '{"copies": ["a", "b"]}' '{"copies": []} {"copies": []}' 'not json'; do
    printf '%s\n' "$bad" > "$REG"
    preflight "$REG"
    [ "$status" -eq 3 ] || { echo "registry $bad exited $status"; false; }
    [ -z "$output" ]
    contains "$stderr" 'shared-copies registry is not one object with a copies array of two-element string arrays'
  done
}

@test "an explicit --copies naming a missing file is a usage error: exit 2, nothing on stdout" {
  pair_inventory
  preflight "$BATS_TEST_TMPDIR/absent.json"
  [ "$status" -eq 2 ]
  [ -z "$output" ]
  contains "$stderr" 'shared-copies registry not found or unreadable'
}

@test "--copies with no value is a usage error" {
  pair_inventory
  run --separate-stderr zsh "$S" --file "$INV" --copies
  [ "$status" -eq 2 ]
  [ -z "$output" ]
  contains "$stderr" '--copies needs a value'
}

@test "-h lists --copies" {
  run --separate-stderr zsh "$S" -h
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  contains "$stderr" '[--copies <shared-copies.json>]'
}

@test "ARCHITECTURE.md's size pre-flight states the exemption and the registry" {
  local s
  s="$(awk '/^## Story size pre-flight/{f=1; next} f && /^## /{exit} f' "$ARCH" | tr '\n' ' ' | tr -s ' ')"
  contains "$s" '**Shared copies (#3848).**'
  contains "$s" '`.claude-plugin/shared-copies.json`'
  contains "$s" 'an explicit `--copies` that is missing is a usage error (exit 2), and a registry of any other shape a runtime error (exit 3)'
  contains "$s" 'A pair is *listed* when the inventory lists both of its paths; listing one side alone changes nothing.'
  contains "$s" 'A plugin is *copy-only* when it owns a side of a listed pair and every file it owns in the inventory is either such a side or its own `<plugin>/.claude-plugin/plugin.json`'
  contains "$s" 'Copy-only plugins take no part in the plugin trigger, which is judged, with the primary plugin, among the plugins that remain.'
  contains "$s" 'When every owning plugin is copy-only the trigger cannot fire, and `primary_plugin` is the one owning the most files, a tie going to the first in name order.'
  contains "$s" 'A plugin with any other owned file is not copy-only and counts in full.'
  contains "$s" 'Every path still counts toward the file total and the bootstrap rule.'
  contains "$s" 'The verdict'"'"'s `shared_copies` counts the listed pair sides in copy-only plugins other than the primary plugin.'
  contains "$s" '`tests/shared-copies-sweep.bats` asserts that every registered pair is byte-identical on the tree'
}

@test "SKILL.md section 2's plugin trigger names the shared-copy exemption" {
  local s
  s="$(tr '\n' ' ' < "$REPO_ROOT/development/skills/resolve-issue/SKILL.md" | tr -s ' ')"
  contains "$s" 'but never for a plugin whose only owned files are both-sides-listed shared copies (`.claude-plugin/shared-copies.json`, #3848) and its own `plugin.json`;'
}
