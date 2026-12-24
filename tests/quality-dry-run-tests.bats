#!/usr/bin/env bats
#
# quality/scripts/dry-run-tests.zsh — the format and collect-only dry run of
# the tests quality:acceptance-author wrote, before they are sealed (#3833,
# child 3 of epic #3830). ARCHITECTURE.md's *Acceptance author verdict
# (`acceptance-author/v1`)*, *The dry run*, states the rules.
#
# bats runs for real. pytest, ruff, Playwright and prettier are stubs on PATH
# or in the fixture repo's node_modules/.bin: each records its call, and a
# collect fails when the test file holds the word BROKEN (and finds no test
# when it holds NOTEST), so every case asserts what the script did with the
# runner's answer rather than what a real runner would say.

bats_require_minimum_version 1.5.0

load assertions

setup() {
  unset GIT_DIR GIT_WORK_TREE GIT_COMMON_DIR GIT_INDEX_FILE GITHUB_ACTIONS
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  S="$REPO_ROOT/quality/scripts/dry-run-tests.zsh"
  # the real path, since the script resolves its paths (on macOS the temp dir
  # sits behind /var -> /private/var)
  TMP="$(cd "$BATS_TEST_TMPDIR" && pwd -P)"
  R="$TMP/repo"
  OUT="$TMP/bundle/out"
  CALLS="$BATS_TEST_TMPDIR/calls"
  STUBS="$BATS_TEST_TMPDIR/stubs"
  mkdir -p "$R" "$OUT/cli" "$STUBS"
  : > "$CALLS"
  export CALLS
  # python3 -m pytest: --version answers, a collect reads the file it is given
  printf '%s\n' '#!/bin/sh' 'echo "python3 $*" >> "$CALLS"' \
    '[ "$3" = "--version" ] && exit "${PYTEST_MISSING:-0}"' \
    'for f; do last="$f"; done' \
    'if grep -q BROKEN "$last"; then echo "$last:4: in <module>"; echo "E   SyntaxError: invalid syntax"; exit 2; fi' \
    'if grep -q NOTEST "$last"; then echo "no tests ran"; exit 5; fi' \
    'exit 0' > "$STUBS/python3"
  printf '%s\n' '#!/bin/sh' 'echo "ruff $*" >> "$CALLS"' 'for f; do last="$f"; done' \
    'echo "# formatted" >> "$last"' > "$STUBS/ruff"
  chmod +x "$STUBS/python3" "$STUBS/ruff"
  export PATH="$STUBS:$PATH"
}

dry() { run --separate-stderr zsh "$S" --repo "$R" --from "$OUT" --tooling "${1:-cli}"; }

good_bats() { printf '%s\n' '#!/usr/bin/env bats' '@test "tc-1 exports one row per order" {' '  true' '}' > "$1"; }
broken_bats() { printf '%s\n' '#!/usr/bin/env bats' '@test "tc-2 an unknown day" {' '  if true; then' '  echo x' '}' > "$1"; }

playwright_stubs() {
  mkdir -p "$R/node_modules/.bin"
  printf '%s\n' '#!/bin/sh' 'echo "playwright $*" >> "$CALLS"' 'for f; do last="$f"; done' \
    'if grep -q BROKEN "$last"; then echo "Error: $last:7:3: Unexpected token"; exit 1; fi' 'exit 0' \
    > "$R/node_modules/.bin/playwright"
  printf '%s\n' '#!/bin/sh' 'echo "prettier $*" >> "$CALLS"' > "$R/node_modules/.bin/prettier"
  chmod +x "$R/node_modules/.bin/playwright" "$R/node_modules/.bin/prettier"
}

# ---- bats -------------------------------------------------------------------

@test "bats tests that collect cleanly exit 0 with nothing on stdout" {
  good_bats "$OUT/cli/tc-1-export.bats"
  dry
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "a bats test that does not parse is one JSON error line naming its sealed path and line" {
  good_bats "$OUT/cli/tc-1-export.bats"
  broken_bats "$OUT/cli/tc-2-unknown-day.bats"
  dry
  [ "$status" -eq 1 ]
  [ "${#lines[@]}" -eq 1 ]
  [ "$(jq -r .path <<< "$output")" = "tests/acceptance/cli/tc-2-unknown-day.bats" ]
  [ "$(jq -r .line <<< "$output")" = "5" ]
  contains "$(jq -r .message <<< "$output")" "tests/acceptance/cli/tc-2-unknown-day.bats: line 5: syntax error"
}

@test "a bats file that declares no test is an error, and two bad files are both reported" {
  printf '%s\n' '#!/usr/bin/env bats' '# nothing yet' > "$OUT/cli/tc-1-export.bats"
  broken_bats "$OUT/cli/tc-2-unknown-day.bats"
  dry
  [ "$status" -eq 1 ]
  [ "${#lines[@]}" -eq 2 ]
  contains "$output" '{"path":"tests/acceptance/cli/tc-1-export.bats","line":null,"message":"no test found"}'
  contains "$output" '"path":"tests/acceptance/cli/tc-2-unknown-day.bats"'
}

# ---- pytest -----------------------------------------------------------------

@test "a pytest test is formatted, then collected from the repo" {
  printf 'def test_tc_1():\n    pass\n' > "$OUT/cli/test_tc_1.py"
  dry
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  [ "$(tail -n 1 "$OUT/cli/test_tc_1.py")" = "# formatted" ]
  contains "$(cat "$CALLS")" "ruff format --quiet -- $OUT/cli/test_tc_1.py"
  contains "$(cat "$CALLS")" "python3 -m pytest --collect-only -q -p no:cacheprovider --rootdir $OUT -- $OUT/cli/test_tc_1.py"
}

@test "a pytest collect error is a JSON line with the runner's line and message" {
  printf 'BROKEN\n' > "$OUT/cli/test_tc_2.py"
  dry
  [ "$status" -eq 1 ]
  [ "$output" = '{"path":"tests/acceptance/cli/test_tc_2.py","line":4,"message":"SyntaxError: invalid syntax"}' ]
}

@test "a pytest file with no test is an error" {
  printf 'NOTEST\n' > "$OUT/cli/test_tc_2.py"
  dry
  [ "$status" -eq 1 ]
  [ "$output" = '{"path":"tests/acceptance/cli/test_tc_2.py","line":null,"message":"no test found"}' ]
}

# ---- no runner --------------------------------------------------------------

@test "exit 3: the repo has no pytest, checked before any file is formatted" {
  printf 'def test_tc_1():\n    pass\n' > "$OUT/cli/test_tc_1.py"
  PYTEST_MISSING=1 dry
  [ "$status" -eq 3 ]
  [ -z "$output" ]
  [ "$stderr" = "dry-run-tests: no runner for pytest tests: python3 -m pytest fails" ]
  [ "$(cat "$OUT/cli/test_tc_1.py")" = "$(printf 'def test_tc_1():\n    pass')" ]
}

@test "exit 3: a file of a kind the tooling has no runner for" {
  good_bats "$OUT/cli/tc-1-export.bats"
  printf 'rows\n' > "$OUT/cli/expected.txt"
  dry
  [ "$status" -eq 3 ]
  [ "$stderr" = "dry-run-tests: no runner for cli/expected.txt (cli)" ]
  mkdir -p "$OUT/web"
  printf 'def test_tc_3(): ...\n' > "$OUT/web/test_tc_3.py"
  dry playwright
  [ "$status" -eq 3 ]
  [ "$stderr" = "dry-run-tests: no runner for web/test_tc_3.py (playwright)" ]
}

@test "exit 3: Playwright tests in a repo with no Playwright" {
  mkdir -p "$OUT/web"
  printf 'test("tc-3", async () => {});\n' > "$OUT/web/tc-3.spec.ts"
  dry playwright
  [ "$status" -eq 3 ]
  contains "$stderr" "dry-run-tests: no runner for Playwright tests: "
}

# ---- Playwright -------------------------------------------------------------

@test "Playwright tests are formatted with the repo's prettier and listed by its playwright" {
  playwright_stubs
  mkdir -p "$OUT/web"
  printf 'test("tc-3", async () => {});\n' > "$OUT/web/tc-3.spec.ts"
  printf 'BROKEN\n' > "$OUT/web/tc-4.spec.ts"
  dry playwright
  [ "$status" -eq 1 ]
  [ "$output" = '{"path":"tests/acceptance/web/tc-4.spec.ts","line":7,"message":"Error: '"$OUT"'/web/tc-4.spec.ts:7:3: Unexpected token"}' ]
  contains "$(cat "$CALLS")" "prettier --write -- $OUT/web/tc-3.spec.ts"
  contains "$(cat "$CALLS")" "playwright test --list -- $OUT/web/tc-3.spec.ts"
}

# ---- the surface directory --------------------------------------------------

@test "only the tooling's surface directory is collected, and an empty one is exit 0" {
  broken_bats "$OUT/cli/tc-2-unknown-day.bats"
  dry curl
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  mkdir -p "$OUT/rest"
  broken_bats "$OUT/rest/tc-5-export-api.bats"
  dry curl
  [ "$status" -eq 1 ]
  [ "$(jq -r .path <<< "$output")" = "tests/acceptance/rest/tc-5-export-api.bats" ]
}

@test "usage errors exit 2" {
  dry ssh
  [ "$status" -eq 2 ]
  [ -z "$output" ]
  run --separate-stderr zsh "$S" --repo "$R" --tooling cli
  [ "$status" -eq 2 ]
  run --separate-stderr zsh "$S" --repo "$R" --from "$BATS_TEST_TMPDIR/none" --tooling cli
  [ "$status" -eq 2 ]
}
