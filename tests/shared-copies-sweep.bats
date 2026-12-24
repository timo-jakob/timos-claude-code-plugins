#!/usr/bin/env bats
#
# The shared-copies registry's invariant (#3848): every pair that
# .claude-plugin/shared-copies.json registers is byte-identical on the tree, so
# the size pre-flight's exemption never counts two different files as one. The
# per-pair cmp tests beside each copy stay as they are; this sweep covers the
# registry as a whole.

bats_require_minimum_version 1.5.0

setup() {
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  REG="$REPO_ROOT/.claude-plugin/shared-copies.json"
}

# sweep <root> <registry> — print each registered pair that is missing or
# differs under <root>; exit 1 when any does.
sweep() {
  local root="$1" registry="$2" a b bad=0
  while IFS=$'\t' read -r a b; do
    if [ ! -f "$root/$a" ] || [ ! -f "$root/$b" ]; then
      echo "missing: $a / $b"; bad=1
    elif ! cmp -s "$root/$a" "$root/$b"; then
      echo "differs: $a / $b"; bad=1
    fi
  done < <(jq -r '.copies[] | @tsv' "$registry")
  return "$bad"
}


@test "the registry is one object with a non-empty copies array of two-element string arrays" {
  jq -se 'length == 1 and (.[0].copies | type == "array" and length > 0
    and all(.[]; type == "array" and length == 2 and all(.[]; type == "string")))' "$REG" >/dev/null
}

@test "every registered pair is byte-identical on the tree" {
  run sweep "$REPO_ROOT" "$REG"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [ -z "$output" ]
}

@test "the sweep fails when a registered pair differs" {
  local w="$BATS_TEST_TMPDIR/tree"
  mkdir -p "$w/p" "$w/q"
  printf 'same\n' > "$w/p/a.zsh"
  printf 'same\n' > "$w/q/a.zsh"
  printf '{"copies": [["p/a.zsh", "q/a.zsh"]]}\n' > "$w/reg.json"
  run sweep "$w" "$w/reg.json"
  [ "$status" -eq 0 ]
  printf '# drift\n' >> "$w/q/a.zsh"
  run sweep "$w" "$w/reg.json"
  [ "$status" -eq 1 ]
  [ "$output" = "differs: p/a.zsh / q/a.zsh" ]
}

@test "the sweep fails when a registered path is missing" {
  local w="$BATS_TEST_TMPDIR/tree"
  mkdir -p "$w/p"
  printf 'same\n' > "$w/p/a.zsh"
  printf '{"copies": [["p/a.zsh", "q/a.zsh"]]}\n' > "$w/reg.json"
  run sweep "$w" "$w/reg.json"
  [ "$status" -eq 1 ]
  [ "$output" = "missing: p/a.zsh / q/a.zsh" ]
}

@test "the registry seeds every copy the existing cmp tests pin" {
  local f
  for f in validate-protection-scheme duration-seconds validate-protection-needs protection-requirements \
    check-feature-kinds prose-hash resolve-product-doc; do
    jq -e --arg a "product/scripts/$f.zsh" --arg b "development/scripts/protection/$f.zsh" \
      'any(.copies[]; . == [$a, $b])' "$REG" >/dev/null || { echo "unregistered: $f (protection)"; false; }
  done
  for f in board/board-status board/sync-board product/feature-defined product/validate-feature-definition \
    product/definition-digest product/prose-hash product/resolve-product-doc product/groom-facts; do
    jq -e --arg a "product/scripts/${f#*/}.zsh" --arg b "development/scripts/$f.zsh" \
      'any(.copies[]; . == [$a, $b])' "$REG" >/dev/null || { echo "unregistered: $f"; false; }
  done
  for f in emit-telemetry telemetry-sink-lib; do
    jq -e --arg a "development/scripts/telemetry/$f.zsh" --arg b "product/scripts/$f.zsh" \
      'any(.copies[]; . == [$a, $b])' "$REG" >/dev/null || { echo "unregistered: $f (telemetry)"; false; }
  done
  jq -e 'any(.copies[]; . == ["product/scripts/resolve-product-doc.zsh",
    "development/scripts/reference-docs/resolve-product-doc.zsh"])' "$REG" >/dev/null
  jq -e 'any(.copies[]; . == ["product/scripts/prose-hash.zsh",
    "development/skills/refine-issue/scripts/story-spec-prose-hash.zsh"])' "$REG" >/dev/null
}
