#!/usr/bin/env bats
#
# quality/scripts/build-bundle.zsh — the requirements bundle, the only input
# quality's agent gets (#3832, child 2 of epic #3830). ARCHITECTURE.md's
# *Requirements bundle contract (`requirements-bundle/v1`)* states the
# contract; this suite runs the script.
#
# Every case builds from a copy of tests/fixtures/quality-bundle/repo, an
# invented order-export product with a source tree, a contract, an API
# styleguide, a persona registry and one existing acceptance test, committed
# once in setup() so `$BASE` is its branch base. `$ISSUE` and `$TC` are the
# issue files the caller fetched: story #412 with one linked test case, #101.
#
# Each refusal is paired with the accepted twin that differs in one fact, and
# every refusal also asserts that --out was not left behind.

bats_require_minimum_version 1.5.0

load assertions

setup() {
  # a git hook or `rebase --exec` exports these, and `git -C` does not override
  # them: the fixture repo's init/add would land in the REAL index
  unset GIT_DIR GIT_WORK_TREE GIT_COMMON_DIR GIT_INDEX_FILE GITHUB_ACTIONS
  export HOME="$BATS_TEST_TMPDIR/home"
  mkdir -p "$HOME"
  printf '[user]\n\tname = Fixture\n\temail = fixture@example.invalid\n[commit]\n\tgpgsign = false\n' > "$HOME/.gitconfig"
  printf '[init]\n\tdefaultBranch = main\n' >> "$HOME/.gitconfig"
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  S="$REPO_ROOT/quality/scripts/build-bundle.zsh"
  FX="$REPO_ROOT/tests/fixtures/quality-bundle"
  # every path below is the real one, since the script names inputs by the
  # path they resolve to (on macOS the temp dir sits behind /var -> /private/var)
  TMP="$(cd "$BATS_TEST_TMPDIR" && pwd -P)"
  R="$TMP/repo"
  cp -R "$FX/repo" "$R"
  git -C "$R" init -q
  commit "the order-export product"
  BASE="$(git -C "$R" rev-parse HEAD)"
  ISSUE="$TMP/fetched/issue.json"
  TC="$TMP/fetched/test-cases"
  mkdir -p "$TC"
  cp "$FX/issue.json" "$ISSUE"
  cp "$FX/test-cases/101.json" "$TC/101.json"
  OUT="$TMP/bundle"
}

commit() {
  git -C "$R" add -A
  git -C "$R" commit -q -m "$1"
}

build() {
  run --separate-stderr zsh "$S" --repo "$R" --base "$BASE" --issue-file "$ISSUE" --test-case-dir "$TC" \
    --out "$OUT" "$@"
}

# The bundle's files, one relative path per line, sorted.
listing() {
  (cd "$OUT" && find . -type f | sed 's|^\./||' | LC_ALL=C sort)
}

# The bundle's directories, one relative path per line, sorted.
subdirs() {
  (cd "$OUT" && find . -mindepth 1 -type d | sed 's|^\./||' | LC_ALL=C sort)
}

sha() {
  if command -v shasum >/dev/null 2>&1; then
    shasum -a 256 < "$1" | awk '{ print $1 }'
  else
    sha256sum < "$1" | awk '{ print $1 }'
  fi
}

# refused <code> <stderr line>: the build failed with that code and line, and
# left nothing behind.
refused() {
  [ "$status" -eq "$1" ]
  [ -z "$output" ]
  [ "$stderr" = "$2" ]
  [ ! -e "$OUT" ]
}

# A PATH holding only the tools named in $@.
path_with() {
  local bin="$BATS_TEST_TMPDIR/bin-$RANDOM" tool
  mkdir -p "$bin"
  for tool in "$@"; do
    ln -s "$(command -v "$tool")" "$bin/$tool"
  done
  printf '%s' "$bin"
}

EXPECTED_FILES='acceptance/SEALED.json
acceptance/cli/export-orders.bats
bundle.json
contracts/api/openapi.yaml
personas/personas.md
story-spec.json
story.md
styleguide/docs/api-styleguide.md
test-cases/101.md'

# ---- the layout -------------------------------------------------------------

@test "the fixture bundle holds exactly the plan's layout" {
  build
  [ "$status" -eq 0 ]
  [ "$output" = "build-bundle: built: 8 inputs in $OUT" ]
  [ -z "$stderr" ]
  [ "$(listing)" = "$EXPECTED_FILES" ]
  contains "$(subdirs)" "out"
  [ -z "$(ls -A "$OUT/out")" ]
}

@test "bundle.json lists every input, the issue, the full base and the acceptance-test plan" {
  build
  [ "$status" -eq 0 ]
  [ "$(jq -r '.schema' "$OUT/bundle.json")" = "requirements-bundle/v1" ]
  [ "$(jq -r '.issue' "$OUT/bundle.json")" = "412" ]
  [ "$(jq -r '.base' "$OUT/bundle.json")" = "$BASE" ]
  [ "$(jq -c '.plan' "$OUT/bundle.json")" = '[{"issue":101,"id":"TC-1","kind":"happy","tooling":"cli","dir":"tests/acceptance/cli"}]' ]
  [ "$(jq -r '.inputs[]' "$OUT/bundle.json")" = "$(listing | grep -vx 'bundle.json')" ]
}

@test "the story and the test case are their title and body, and the story-spec block is its own file" {
  build
  [ "$status" -eq 0 ]
  [ "$(head -1 "$OUT/story.md")" = "# feat(export): export one day of orders as CSV (#412)" ]
  [ "$(sed -n '3,$p' "$OUT/story.md")" = "$(jq -r '.body' "$ISSUE")" ]
  [ "$(head -1 "$OUT/test-cases/101.md")" = "# TC-1: export one day (#101)" ]
  [ "$(jq -r '.schema' "$OUT/story-spec.json")" = "story-spec/v1" ]
  [ "$(jq -c '.test_cases[0].issue' "$OUT/story-spec.json")" = "101" ]
}

@test "pasted code in a test-case issue body is requirement text and passes" {
  build
  [ "$status" -eq 0 ]
  contains "$(cat "$OUT/test-cases/101.md")" 'subprocess.run(["orderctl", "export", "--day", "2026-03-02"])'
}

@test "no file of the fixture's src/ tree is in the bundle, by listing and by content" {
  build
  [ "$status" -eq 0 ]
  lacks "$(listing)" "src/"
  local src f
  src="$(cd "$R/src" && find . -type f | while read -r f; do sha "$f"; done)"
  [ -n "$src" ]
  while read -r f; do
    lacks "$src" "$(sha "$OUT/$f")"
  done < <(listing)
}

@test "the definition and the dispute, when given, are in the bundle and in inputs" {
  mkdir -p "$R/docs/product/features/400"
  printf '# Feature: order exports\n' > "$R/docs/product/features/400/definition.md"
  printf '{"schema":"acceptance-dispute/v1","kind":"wrong","test":"cli/export-orders.bats"}\n' \
    > "$TMP/fetched/dispute.json"
  build --definition "$R/docs/product/features/400/definition.md" --dispute "$TMP/fetched/dispute.json"
  [ "$status" -eq 0 ]
  cmp "$OUT/definition.md" "$R/docs/product/features/400/definition.md"
  cmp "$OUT/dispute.json" "$TMP/fetched/dispute.json"
  [ "$(jq -c '[.inputs[] | select(. == "definition.md" or . == "dispute.json")]' "$OUT/bundle.json")" = '["definition.md","dispute.json"]' ]
}

@test "a git-ignored file under tests/acceptance/ is not copied" {
  printf '.cache/\n' > "$R/.gitignore"
  mkdir -p "$R/tests/acceptance/.cache"
  printf 'runner state\n' > "$R/tests/acceptance/.cache/state"
  build
  [ "$status" -eq 0 ]
  lacks "$(listing)" ".cache"
}

@test "the acceptance tree is copied as it is in the working tree" {
  printf '# a helper quality wrote\n' > "$R/tests/acceptance/cli/helpers.bash"
  build
  [ "$status" -eq 0 ]
  cmp "$OUT/acceptance/cli/helpers.bash" "$R/tests/acceptance/cli/helpers.bash"
}

# ---- contracts come from the base -------------------------------------------

@test "a contract changed in the working tree is in the bundle as it is at the base commit" {
  local at_base="$TMP/openapi.base"
  cp "$R/api/openapi.yaml" "$at_base"
  printf 'openapi: "3.0.3"\ninfo: {title: changed, version: "2.0.0"}\npaths: {}\n' > "$R/api/openapi.yaml"
  build
  [ "$status" -eq 0 ]
  cmp "$OUT/contracts/api/openapi.yaml" "$at_base"
}

@test "a contract deleted in the working tree is still in the bundle, and one only in the working tree is not" {
  rm "$R/api/openapi.yaml"
  mkdir -p "$R/contracts/v1"
  printf 'syntax = "proto3";\n' > "$R/contracts/v1/orders.proto"
  build
  [ "$status" -eq 0 ]
  [ -f "$OUT/contracts/api/openapi.yaml" ]
  lacks "$(listing)" "orders.proto"
}

@test "proto and OpenAPI files under contracts/ are contracts, other files there are not" {
  mkdir -p "$R/contracts/v1"
  printf 'syntax = "proto3";\n' > "$R/contracts/v1/orders.proto"
  printf '{"openapi":"3.0.3"}\n' > "$R/contracts/v1/billing.openapi.json"
  printf '# notes\n' > "$R/contracts/README.md"
  commit "more contracts"
  BASE="$(git -C "$R" rev-parse HEAD)"
  build
  [ "$status" -eq 0 ]
  contains "$(listing)" "contracts/contracts/v1/orders.proto"
  contains "$(listing)" "contracts/contracts/v1/billing.openapi.json"
  lacks "$(listing)" "README.md"
}

@test "a symlinked contract that resolves to another contract at the base is taken" {
  mkdir -p "$R/contracts/v1"
  ln -s ../../api/openapi.yaml "$R/contracts/v1/openapi.yaml"
  commit "a contract alias"
  BASE="$(git -C "$R" rev-parse HEAD)"
  build
  [ "$status" -eq 0 ]
  cmp "$OUT/contracts/contracts/v1/openapi.yaml" "$R/api/openapi.yaml"
}

# ---- the allow-list ---------------------------------------------------------

@test "a symlinked contract that resolves into src/ exits 5 and names the input" {
  ln -s ../src/app/handler.py "$R/api/orders.openapi.yaml"
  commit "a contract pointing into the source"
  BASE="$(git -C "$R" rev-parse HEAD)"
  build
  refused 5 "build-bundle: outside the allow-list: api/orders.openapi.yaml (resolves to src/app/handler.py)"
}

@test "a symlinked contract that leaves the repository exits 5" {
  ln -s ../../outside.yaml "$R/api/orders.openapi.yaml"
  commit "a contract pointing out of the repo"
  BASE="$(git -C "$R" rev-parse HEAD)"
  build
  refused 5 "build-bundle: outside the allow-list: api/orders.openapi.yaml (resolves to ../../outside.yaml)"
}

@test "a styleguide path that resolves into src/ exits 5 and names the input" {
  rm "$R/docs/api-styleguide.md"
  ln -s ../src/app/handler.py "$R/docs/api-styleguide.md"
  build
  refused 5 "build-bundle: outside the allow-list: docs/api-styleguide.md (resolves to $R/src/app/handler.py)"
}

@test "a persona registry that resolves into src/ exits 5 and names the input" {
  rm "$R/docs/personas.md"
  ln -s ../src/app/handler.py "$R/docs/personas.md"
  build
  refused 5 "build-bundle: outside the allow-list: docs/personas.md (resolves to $R/src/app/handler.py)"
}

@test "a file under tests/acceptance/ that resolves into src/ exits 5 and names it" {
  ln -s ../../../src/app/handler.py "$R/tests/acceptance/cli/helper.py"
  build
  refused 5 "build-bundle: outside the allow-list: tests/acceptance/cli/helper.py (resolves to $R/src/app/handler.py)"
}

@test "a symlinked directory under tests/acceptance/ exits 5" {
  ln -s ../../src/app "$R/tests/acceptance/web"
  build
  refused 5 "build-bundle: outside the allow-list: tests/acceptance/web (resolves to $R/src/app)"
}

@test "a tests/acceptance/ that is itself a symlink exits 5" {
  mv "$R/tests/acceptance" "$R/src/acceptance"
  ln -s ../src/acceptance "$R/tests/acceptance"
  build
  refused 5 "build-bundle: outside the allow-list: tests/acceptance (resolves to $R/src/acceptance)"
}

@test "a definition outside docs/product/features/<issue>/definition.md exits 5" {
  build --definition "$R/src/app/handler.py"
  refused 5 "build-bundle: outside the allow-list: $R/src/app/handler.py (resolves to $R/src/app/handler.py)"
}

@test "a definition under a non-numeric feature directory exits 5" {
  mkdir -p "$R/docs/product/features/abc"
  printf '# Feature: order exports\n' > "$R/docs/product/features/abc/definition.md"
  build --definition "$R/docs/product/features/abc/definition.md"
  refused 5 "build-bundle: outside the allow-list: $R/docs/product/features/abc/definition.md (resolves to $R/docs/product/features/abc/definition.md)"
}

@test "a file beside the definition that is not definition.md exits 5" {
  mkdir -p "$R/docs/product/features/400"
  printf '# notes\n' > "$R/docs/product/features/400/notes.md"
  build --definition "$R/docs/product/features/400/notes.md"
  refused 5 "build-bundle: outside the allow-list: $R/docs/product/features/400/notes.md (resolves to $R/docs/product/features/400/notes.md)"
}

@test "a symlinked definition is checked where it resolves" {
  mkdir -p "$R/docs/product/features/400"
  ln -s ../../../../src/app/handler.py "$R/docs/product/features/400/definition.md"
  build --definition "$R/docs/product/features/400/definition.md"
  refused 5 "build-bundle: outside the allow-list: $R/docs/product/features/400/definition.md (resolves to $R/src/app/handler.py)"
}

@test "an issue file inside the repository exits 5" {
  cp "$ISSUE" "$R/issue.json"
  ISSUE="$R/issue.json"
  build
  refused 5 "build-bundle: outside the allow-list: $R/issue.json (resolves to $R/issue.json)"
}

@test "a test-case directory inside the repository exits 5" {
  mkdir -p "$R/tc"
  cp "$TC/101.json" "$R/tc/101.json"
  TC="$R/tc"
  build
  refused 5 "build-bundle: outside the allow-list: $R/tc (resolves to $R/tc)"
}

@test "a test-case file symlinked into the repository exits 5" {
  cp "$TC/101.json" "$R/tc.json"
  rm "$TC/101.json"
  ln -s "$R/tc.json" "$TC/101.json"
  build
  refused 5 "build-bundle: outside the allow-list: $TC/101.json (resolves to $R/tc.json)"
}

@test "a dispute inside the repository exits 5" {
  printf '{"schema":"acceptance-dispute/v1"}\n' > "$R/dispute.json"
  build --dispute "$R/dispute.json"
  refused 5 "build-bundle: outside the allow-list: $R/dispute.json (resolves to $R/dispute.json)"
}

# ---- a repo with less -------------------------------------------------------

@test "a repo with no contract and no styleguide still builds a bundle" {
  rm -r "$R/api" "$R/docs/api-styleguide.md"
  commit "no contract, no styleguide"
  BASE="$(git -C "$R" rev-parse HEAD)"
  build
  [ "$status" -eq 0 ]
  [ -z "$(ls -A "$OUT/contracts")" ]
  [ -z "$(ls -A "$OUT/styleguide")" ]
  [ -f "$OUT/story.md" ]
}

@test "a repo with no persona registry and no acceptance tree still builds a bundle" {
  rm -r "$R/docs/personas.md" "$R/tests/acceptance"
  build
  [ "$status" -eq 0 ]
  [ -z "$(ls -A "$OUT/personas")" ]
  [ -z "$(ls -A "$OUT/acceptance")" ]
}

@test "the UI styleguide and its checklist are found through the reference-document lookup" {
  printf '# UI styleguide\n' > "$R/STYLEGUIDE.md"
  printf '# UI checklist\n' > "$R/CHECKLIST.md"
  build
  [ "$status" -eq 0 ]
  cmp "$OUT/styleguide/STYLEGUIDE.md" "$R/STYLEGUIDE.md"
  cmp "$OUT/styleguide/CHECKLIST.md" "$R/CHECKLIST.md"
}

@test "a story with no linked test case builds no bundle" {
  jq '.body |= sub("\"issue\":101,"; "")' "$FX/issue.json" > "$ISSUE"
  build
  refused 3 "build-bundle: issue #412 has no linked test case: a story with no linked test case builds no bundle"
}

@test "a story with no story-spec block builds no bundle" {
  jq '.body = "An operator exports one day of orders."' "$FX/issue.json" > "$ISSUE"
  build
  refused 3 "build-bundle: issue #412 carries no story-spec/v1 block: a story with no linked test case builds no bundle"
}

@test "a linked test case with no file exits 3" {
  rm "$TC/101.json"
  build
  refused 3 "build-bundle: no file for linked test case #101 in $TC"
}

@test "a file for no linked test case exits 3" {
  jq '.number = 102' "$TC/101.json" > "$TC/102.json"
  build
  refused 3 "build-bundle: not a linked test case of #412: $TC/102.json (#102)"
}

@test "an issue file that is not {number, title, body} exits 3" {
  printf '{"number":412,"title":"no body"}\n' > "$ISSUE"
  build
  refused 3 "build-bundle: not an issue file ({number, title, body}): $ISSUE"
}

@test "a dispute that is not acceptance-dispute/v1 exits 3" {
  printf '{"schema":"something/v1"}\n' > "$TMP/fetched/dispute.json"
  build --dispute "$TMP/fetched/dispute.json"
  refused 3 "build-bundle: not an acceptance-dispute/v1 document: $TMP/fetched/dispute.json"
}

@test "a --base that is no commit exits 3" {
  run --separate-stderr zsh "$S" --repo "$R" --base 0000000 --issue-file "$ISSUE" --test-case-dir "$TC" --out "$OUT"
  refused 3 "build-bundle: not a commit of this repo: 0000000"
}

# ---- --out ------------------------------------------------------------------

@test "an --out inside the repository is refused with exit 2" {
  run --separate-stderr zsh "$S" --repo "$R" --base "$BASE" --issue-file "$ISSUE" --test-case-dir "$TC" \
    --out "$R/bundle"
  [ "$status" -eq 2 ]
  [ -z "$output" ]
  contains "$stderr" "build-bundle: --out lies inside --repo: $R/bundle"
  [ ! -e "$R/bundle" ]
}

@test "an --out that already exists is refused with exit 2 and left as it was" {
  mkdir -p "$OUT"
  printf 'keep\n' > "$OUT/keep"
  build
  [ "$status" -eq 2 ]
  contains "$stderr" "build-bundle: --out already exists: $OUT"
  [ "$(cat "$OUT/keep")" = "keep" ]
}

# ---- usage and the gh rule --------------------------------------------------

@test "a missing, unknown or repeated flag is a usage error" {
  run --separate-stderr zsh "$S" --repo "$R" --base "$BASE" --issue-file "$ISSUE" --out "$OUT"
  [ "$status" -eq 2 ]
  contains "$stderr" "build-bundle: --test-case-dir is required"
  build --colour
  [ "$status" -eq 2 ]
  contains "$stderr" "build-bundle: unknown argument: --colour"
  build --out "$OUT.2"
  [ "$status" -eq 2 ]
  contains "$stderr" "build-bundle: --out given twice"
  [ ! -e "$OUT" ]
  run --separate-stderr zsh "$S" --help
  [ "$status" -eq 2 ]
  starts_with "$stderr" "usage: build-bundle.zsh --repo <dir>"
}

@test "a --development directory without the development scripts exits 3, and the real one builds" {
  mkdir -p "$TMP/not-development"
  build --development "$TMP/not-development"
  refused 3 "build-bundle: development script missing: $TMP/not-development/skills/resolve-issue/scripts/read-story-spec.zsh (pass --development <dir>)"
  build --development "$REPO_ROOT/development"
  [ "$status" -eq 0 ]
  [ "$(listing)" = "$EXPECTED_FILES" ]
}

@test "a reference-document lookup that fails exits 3 and names the document" {
  local dev="$TMP/development" real="$REPO_ROOT/development/skills/resolve-issue/scripts"
  mkdir -p "$dev/skills/resolve-issue/scripts" "$dev/scripts/reference-docs"
  ln -s "$real/read-story-spec.zsh" "$real/plan-acceptance-tests.zsh" "$dev/skills/resolve-issue/scripts/"
  printf 'print -u2 boom\nexit 1\n' > "$dev/scripts/reference-docs/resolve-reference-doc.zsh"
  build --development "$dev"
  refused 3 "build-bundle: the lookup of docs/personas.md failed (1): boom"
}

@test "the script runs with no gh on PATH" {
  local bin
  bin="$(path_with zsh jq git mktemp rm mkdir cp cat awk)"
  PATH="$bin" run --separate-stderr "$bin/zsh" "$S" --repo "$R" --base "$BASE" --issue-file "$ISSUE" \
    --test-case-dir "$TC" --out "$OUT"
  [ "$status" -eq 0 ]
  [ "$(listing)" = "$EXPECTED_FILES" ]
}

@test "a build that fails after creating --out exits 3 and leaves nothing of it behind" {
  local bin
  bin="$(path_with zsh jq git mktemp rm mkdir cat awk)"
  printf '#!/bin/sh\nexit 1\n' > "$bin/cp"
  chmod +x "$bin/cp"
  PATH="$bin" run --separate-stderr "$bin/zsh" "$S" --repo "$R" --base "$BASE" --issue-file "$ISSUE" \
    --test-case-dir "$TC" --out "$OUT"
  refused 3 "build-bundle: cannot write: $OUT/personas/personas.md"
}

# ---- the contract -----------------------------------------------------------

@test "ARCHITECTURE.md carries the section Requirements bundle contract (requirements-bundle/v1)" {
  grep -qxF '## Requirements bundle contract (`requirements-bundle/v1`)' "$REPO_ROOT/ARCHITECTURE.md"
}
