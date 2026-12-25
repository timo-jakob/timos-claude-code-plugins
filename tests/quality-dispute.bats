#!/usr/bin/env bats
#
# quality/scripts/validate-dispute.zsh — the checker of an acceptance-dispute/v1
# document (#3833, child 3 of epic #3830). ARCHITECTURE.md's *Acceptance
# dispute (`acceptance-dispute/v1`)* states the contract; this suite runs the
# script.
#
# Every case runs against an invented order-export product: a git checkout
# with a source tree, docs and one sealed acceptance test, and the
# requirements bundle of story #412. Each refusal asserts its rule's exact
# stderr line and is paired with the accepted twin that differs in one fact.

bats_require_minimum_version 1.5.0

load assertions

setup() {
  # a git hook or `rebase --exec` exports these, and `git -C` does not override
  # them: the fixture repo's init/add would land in the REAL index
  unset GIT_DIR GIT_WORK_TREE GIT_COMMON_DIR GIT_INDEX_FILE GITHUB_ACTIONS
  export HOME="$BATS_TEST_TMPDIR/home"
  mkdir -p "$HOME"
  printf '[user]\n\tname = Fixture\n\temail = fixture@example.invalid\n[commit]\n\tgpgsign = false\n' > "$HOME/.gitconfig"
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  S="$REPO_ROOT/quality/scripts/validate-dispute.zsh"
  R="$BATS_TEST_TMPDIR/repo"
  mkdir -p "$R/src/orders" "$R/docs" "$R/tests/acceptance/cli" "$R/tests/unit"
  printf 'def export(day): ...\n' > "$R/src/orders/export.py"
  printf '# Orders export\n' > "$R/README.md"
  printf 'How to export\n' > "$R/docs/export.md"
  printf 'def test_rows(): ...\n' > "$R/tests/unit/test_rows.py"
  printf '%s\n' '@test "tc-1 exports one row per order" { true; }' > "$R/tests/acceptance/cli/export-orders.bats"
  printf '%s\n' '{"schema": "acceptance-seal/v1", "files": {"cli/export-orders.bats":
    {"sha256": "0a1b2c3d0a1b2c3d0a1b2c3d0a1b2c3d0a1b2c3d0a1b2c3d0a1b2c3d0a1b2c3d", "story": 412}}}' \
    > "$R/tests/acceptance/SEALED.json"
  git -C "$R" init -q
  git -C "$R" add -A
  git -C "$R" commit -q -m "the order-export product"
  B="$BATS_TEST_TMPDIR/bundle"
  mkdir -p "$B/test-cases" "$B/personas" "$B/contracts/api" "$B/styleguide" "$B/acceptance/cli" "$B/out"
  printf '{"schema": "requirements-bundle/v1", "issue": 412, "base": "x", "plan": [], "inputs": []}\n' > "$B/bundle.json"
  printf '%s\n' '# Export a day of orders (#412)' '' 'Exporting a day'"'"'s orders writes one' \
    'CSV row per order, in the order they were placed.' > "$B/story.md"
  printf '%s\n' '{"schema": "story-spec/v1", "acceptance_criteria":
    ["An unknown day answers \"no orders on that day\" and exits 3"]}' > "$B/story-spec.json"
  printf '%s\n' '# tc-2: an unknown day (#102)' '' 'Run orders-export --day 1999-01-01.' > "$B/test-cases/102.md"
  printf '%s\n' '# Personas' '' 'Mara Lindqvist runs the shop in Malmö.' > "$B/personas/personas.md"
  printf '%s\n' 'openapi: 3.0.3' 'paths:' '  /orders/export: {}' > "$B/contracts/api/openapi.yaml"
  printf '%s\n' '@test "tc-1 exports exactly two rows" { true; }' > "$B/acceptance/cli/export-orders.bats"
  D="$BATS_TEST_TMPDIR/dispute.json"
}

# wrong <requirement> <observed> [test]: write a wrong dispute.
wrong() {
  jq -n --arg r "$1" --arg o "$2" --arg t "${3:-tests/acceptance/cli/export-orders.bats}" \
    '{schema: "acceptance-dispute/v1", kind: "wrong", test: $t, requirement: $r, observed: $o}' > "$D"
}

# defect <error line…>: write a defect dispute on the sealed test.
defect() {
  printf '%s\n' "$@" | jq -Rn '{schema: "acceptance-dispute/v1", kind: "defect",
    test: "tests/acceptance/cli/export-orders.bats", errors: [inputs]}' > "$D"
}

check() { run --separate-stderr zsh "$S" --repo "$R" --bundle "$B" "$D"; }

refused() {
  [ "$status" -eq 1 ]
  [ -z "$output" ]
  [ "$stderr" = "$1" ]
}

REQ="CSV row per order, in the order they were placed."
OBS="orders-export --day 2026-03-02 writes a header row first"

# ---- a valid dispute --------------------------------------------------------

@test "a wrong dispute on a sealed test, quoting the story, is valid" {
  wrong "$REQ" "$OBS"
  check
  [ "$status" -eq 0 ]
  [ "$output" = "acceptance-dispute: valid: wrong: tests/acceptance/cli/export-orders.bats" ]
  [ -z "$stderr" ]
}

# ---- not-sealed -------------------------------------------------------------

@test "not-sealed: a dispute on a test the manifest does not list" {
  printf '%s\n' '@test "tc-2" { true; }' > "$R/tests/acceptance/cli/unknown-day.bats"
  wrong "$REQ" "$OBS" tests/acceptance/cli/unknown-day.bats
  check
  refused "acceptance-dispute: not-sealed: tests/acceptance/cli/unknown-day.bats is not in tests/acceptance/SEALED.json"
}

@test "not-sealed: a checkout with no manifest seals nothing" {
  rm "$R/tests/acceptance/SEALED.json"
  wrong "$REQ" "$OBS"
  check
  refused "acceptance-dispute: not-sealed: tests/acceptance/cli/export-orders.bats (the checkout has no manifest)"
}

# ---- requirement-not-found --------------------------------------------------

@test "requirement-not-found: a quoted requirement in none of the story's documents" {
  wrong "Every export is signed by the shop owner" "$OBS"
  check
  refused "acceptance-dispute: requirement-not-found: the quoted requirement is in none of the story's requirement documents"
}

@test "requirement-not-found: text found only in the existing acceptance tests is no requirement" {
  wrong "exports exactly two rows" "$OBS"
  check
  refused "acceptance-dispute: requirement-not-found: the quoted requirement is in none of the story's requirement documents"
}

@test "a quote across a line break of the story, and a quote from the story-spec block, are found" {
  wrong "writes one CSV row per order" "$OBS"
  check
  [ "$status" -eq 0 ]
  wrong 'An unknown day answers "no orders on that day" and exits 3' "$OBS"
  check
  [ "$status" -eq 0 ]
  wrong "Mara Lindqvist runs the shop in Malmö." "$OBS"
  check
  [ "$status" -eq 0 ]
  # an issue body edited on github.com breaks its lines with CR LF
  printf 'Exporting a day'"'"'s orders writes one\r\nCSV row per order.\r\n' > "$B/story.md"
  wrong "writes one CSV row per order" "$OBS"
  check
  [ "$status" -eq 0 ]
}

# ---- foreign-error-line -----------------------------------------------------

@test "foreign-error-line: a defect line that does not name the test file" {
  defect "cli/export-orders.bats: line 3: syntax error near unexpected token" \
    "src/orders/export.py: line 9: NameError"
  check
  [ "$status" -eq 1 ]
  contains "$stderr" "acceptance-dispute: foreign-error-line: src/orders/export.py: line 9: NameError"
  lacks "$stderr" "foreign-error-line: cli/export-orders.bats"
}

@test "a defect whose every line names the test file is valid" {
  defect "tests/acceptance/cli/export-orders.bats: line 3: syntax error near unexpected token" \
    "not ok 1 tc-1 in cli/export-orders.bats"
  check
  [ "$status" -eq 0 ]
  [ "$output" = "acceptance-dispute: valid: defect: tests/acceptance/cli/export-orders.bats" ]
}

# ---- source-path ------------------------------------------------------------

@test "source-path: a field that names a tracked source file" {
  wrong "$REQ" "the header comes from src/orders/export.py:1, which writes it first"
  check
  refused "acceptance-dispute: source-path: src/orders/export.py"
}

@test "source-path: a tracked file written with the checkout's absolute path" {
  wrong "$REQ" "see $(cd "$R" && pwd -P)/src/orders/export.py"
  check
  refused "acceptance-dispute: source-path: src/orders/export.py"
}

@test "source-path: a field that names a tracked directory, or a test outside tests/acceptance/" {
  wrong "$REQ" "everything under ./src/orders/ writes a header; see tests/unit/test_rows.py."
  check
  [ "$status" -eq 1 ]
  contains "$stderr" "acceptance-dispute: source-path: src/orders"
  contains "$stderr" "acceptance-dispute: source-path: tests/unit/test_rows.py"
}

@test "source-path: a top-level tracked file is a path too" {
  wrong "$REQ" "README.md says otherwise"
  check
  refused "acceptance-dispute: source-path: README.md"
}

@test "a bare word that matches a directory, an untracked path and the acceptance tree name nothing" {
  wrong "$REQ" "the docs say nothing about src; build/out.csv and tests/acceptance/cli/ hold a header row"
  check
  [ "$status" -eq 0 ]
}

# ---- schema -----------------------------------------------------------------

@test "schema: the shape of a dispute, reported alone" {
  printf '%s\n' '{"schema": "acceptance-dispute/v2", "kind": "wrong", "test": "src/orders/export.py"}' > "$D"
  check
  refused "acceptance-dispute: schema: schema is not acceptance-dispute/v1"
  printf '%s\n' '{"schema": "acceptance-dispute/v1", "kind": "flaky", "test": "tests/acceptance/cli/export-orders.bats"}' > "$D"
  check
  refused "acceptance-dispute: schema: kind is not wrong or defect"
  wrong "$REQ" " "
  check
  refused "acceptance-dispute: schema: a wrong dispute needs observed"
  jq '. + {patch: "diff"}' <<< '{"schema": "acceptance-dispute/v1", "kind": "wrong", "test": "t"}' > "$D"
  check
  refused "acceptance-dispute: schema: unknown field: patch"
  jq -n '{schema: "acceptance-dispute/v1", kind: "defect", test: "tests/acceptance/cli/export-orders.bats",
    errors: ["x"], requirement: "y"}' > "$D"
  check
  refused "acceptance-dispute: schema: a defect dispute carries no requirement and no observed"
  defect
  jq '.errors = []' "$D" > "$D.tmp" && mv "$D.tmp" "$D"
  check
  refused "acceptance-dispute: schema: a defect dispute needs errors, a non-empty array of lines"
  printf 'not json\n' > "$D"
  check
  refused "acceptance-dispute: schema: the dispute is not JSON"
}

# ---- usage and runtime ------------------------------------------------------

@test "usage and runtime errors" {
  wrong "$REQ" "$OBS"
  run --separate-stderr zsh "$S" --repo "$R" "$D"
  [ "$status" -eq 2 ]
  [ -z "$output" ]
  run --separate-stderr zsh "$S" --repo "$R" --bundle "$B"
  [ "$status" -eq 2 ]
  run --separate-stderr zsh "$S" --repo "$R" --repo "$R" --bundle "$B" "$D"
  [ "$status" -eq 2 ]
  rm "$B/bundle.json"
  check
  [ "$status" -eq 3 ]
  [ -z "$output" ]
  contains "$stderr" "acceptance-dispute: not a requirements-bundle/v1 bundle: "
}
