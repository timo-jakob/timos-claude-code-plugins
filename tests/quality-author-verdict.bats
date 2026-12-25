#!/usr/bin/env bats
#
# quality/scripts/validate-author-verdict.zsh — the checker of the verdict
# quality:acceptance-author writes into a requirements bundle (#3833, child 3
# of epic #3830). ARCHITECTURE.md's *Acceptance author verdict
# (`acceptance-author/v1`)* states the contract; this suite runs the script.
#
# Every case builds a small bundle by hand: story #412 of an invented
# order-export product, with two planned test cases — TC-1 on the cli surface
# and TC-2 on the rest surface — and one existing sealed test. Each refusal
# asserts its rule's exact stderr line, and each is paired with the accepted
# twin that differs in one fact.

bats_require_minimum_version 1.5.0

load assertions

setup() {
  unset GIT_DIR GIT_WORK_TREE GIT_COMMON_DIR GIT_INDEX_FILE GITHUB_ACTIONS
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  S="$REPO_ROOT/quality/scripts/validate-author-verdict.zsh"
  B="$BATS_TEST_TMPDIR/bundle"
  mkdir -p "$B/out/cli" "$B/out/rest" "$B/acceptance/cli"
  jq -n '{schema: "requirements-bundle/v1", issue: 412, base: "7d15a9c01b9545f807fe68f4ab4519af622d0d21",
    plan: [{issue: 101, id: "TC-1", kind: "happy", tooling: "cli", dir: "tests/acceptance/cli"},
           {issue: 102, id: "TC-2", kind: "error", tooling: "curl", dir: "tests/acceptance/rest"}],
    inputs: ["acceptance/cli/export-orders.bats", "story.md"]}' > "$B/bundle.json"
  printf '%s\n' '@test "tc-0 lists orders" { true; }' > "$B/acceptance/cli/export-orders.bats"
  printf 'tc-1\n' > "$B/out/cli/test_tc_1_export.py"
  printf 'tc-2\n' > "$B/out/rest/test_tc_2_unknown_day.py"
  T1='{"path": "tests/acceptance/cli/test_tc_1_export.py", "test_case": "TC-1", "criterion": "AC 1"}'
  T2='{"path": "tests/acceptance/rest/test_tc_2_unknown_day.py", "test_case": "TC-2", "criterion": "AC 2"}'
}

# verdict <json>: write it as the agent's verdict.
verdict() { printf '%s\n' "$1" > "$B/out/verdict.json"; }

# written <test entries…>: a written verdict with those tests.
written() {
  local IFS=,
  verdict "{\"schema\": \"acceptance-author/v1\", \"verdict\": \"written\", \"tests\": [$*]}"
}

dispute() {
  printf '%s\n' '{"schema": "acceptance-dispute/v1", "kind": "wrong",
    "test": "tests/acceptance/cli/export-orders.bats",
    "requirement": "Listing orders prints one line per order", "observed": "it prints a header line first"}' \
    > "$B/dispute.json"
}

check() { run --separate-stderr zsh "$S" "$B"; }

# refused <stderr>: exit 1, nothing on stdout, exactly that stderr.
refused() {
  [ "$status" -eq 1 ]
  [ -z "$output" ]
  [ "$stderr" = "$1" ]
}

# ---- written ----------------------------------------------------------------

@test "a written verdict that covers every planned test case is valid" {
  written "$T1" "$T2"
  check
  [ "$status" -eq 0 ]
  [ "$output" = "acceptance-author: valid: written" ]
  [ -z "$stderr" ]
}

@test "unplanned-test: a test for no planned test case" {
  written "$T1" "$T2" '{"path": "tests/acceptance/cli/test_tc_9.py", "test_case": "TC-9", "criterion": "AC 1"}'
  printf 'tc-9\n' > "$B/out/cli/test_tc_9.py"
  check
  refused "acceptance-author: unplanned-test: tests/acceptance/cli/test_tc_9.py is for TC-9, which is no planned test case"
}

@test "unplanned-test: a file in out/ that no test or helper names" {
  written "$T1" "$T2"
  printf 'stray\n' > "$B/out/cli/test_extra.py"
  check
  refused "acceptance-author: unplanned-test: out/cli/test_extra.py is named by no test or helper"
}

@test "a helper the verdict lists is no unplanned file" {
  mkdir -p "$B/out/lib"
  printf 'helper\n' > "$B/out/lib/orders.py"
  verdict "{\"schema\": \"acceptance-author/v1\", \"verdict\": \"written\", \"tests\": [$T1, $T2],
    \"helpers\": [\"tests/acceptance/lib/orders.py\"]}"
  check
  [ "$status" -eq 0 ]
  # the same helper at a path the existing acceptance files hold
  mkdir -p "$B/acceptance/lib"
  printf 'sealed\n' > "$B/acceptance/lib/orders.py"
  check
  refused "acceptance-author: unplanned-test: helper tests/acceptance/lib/orders.py is an existing acceptance file, which no verdict rewrites"
}

@test "wrong-dir: a helper inside a surface directory, where the dry run would take it for a test" {
  printf 'helper\n' > "$B/out/cli/helpers.py"
  verdict "{\"schema\": \"acceptance-author/v1\", \"verdict\": \"written\", \"tests\": [$T1, $T2],
    \"helpers\": [\"tests/acceptance/cli/helpers.py\"]}"
  check
  refused "acceptance-author: wrong-dir: helper tests/acceptance/cli/helpers.py is inside a surface directory"
}

@test "unplanned-test: a new test at an existing test's path, and a path in both tests and removed" {
  printf 'old\n' > "$B/acceptance/cli/test_tc_1_export.py"
  written "$T1" "$T2"
  check
  refused "acceptance-author: unplanned-test: tests/acceptance/cli/test_tc_1_export.py is an existing acceptance test, which only a corrected verdict rewrites, the disputed one"
  rm "$B/acceptance/cli/test_tc_1_export.py" "$B/out/cli/test_tc_1_export.py" "$B/out/rest/test_tc_2_unknown_day.py"
  printf 'fixed\n' > "$B/out/cli/export-orders.bats"
  dispute
  verdict '{"schema": "acceptance-author/v1", "verdict": "corrected", "tests": [{"path":
    "tests/acceptance/cli/export-orders.bats", "test_case": "TC-0", "criterion": "AC 1"}],
    "removed": ["tests/acceptance/cli/export-orders.bats"]}'
  check
  refused "acceptance-author: unplanned-test: tests/acceptance/cli/export-orders.bats is in both tests and removed"
}

@test "uncovered-case: a planned test case with no test" {
  written "$T1"
  rm "$B/out/rest/test_tc_2_unknown_day.py"
  check
  refused "acceptance-author: uncovered-case: planned test case TC-2 has no test"
}

@test "wrong-dir: a test outside its plan entry's directory" {
  printf 'tc-2\n' > "$B/out/cli/test_tc_2_unknown_day.py"
  rm "$B/out/rest/test_tc_2_unknown_day.py"
  written "$T1" '{"path": "tests/acceptance/cli/test_tc_2_unknown_day.py", "test_case": "TC-2", "criterion": "AC 2"}'
  check
  refused "acceptance-author: wrong-dir: tests/acceptance/cli/test_tc_2_unknown_day.py is not in tests/acceptance/rest"
}

@test "wrong-dir: a test in a subdirectory of its plan entry's directory is in it" {
  mkdir -p "$B/out/rest/orders"
  mv "$B/out/rest/test_tc_2_unknown_day.py" "$B/out/rest/orders/"
  written "$T1" '{"path": "tests/acceptance/rest/orders/test_tc_2_unknown_day.py", "test_case": "TC-2", "criterion": "AC 2"}'
  check
  [ "$status" -eq 0 ]
}

@test "wrong-dir: a path that climbs out of tests/acceptance/" {
  written "$T1" '{"path": "tests/acceptance/rest/../../unit/test_tc_2.py", "test_case": "TC-2", "criterion": "AC 2"}'
  rm "$B/out/rest/test_tc_2_unknown_day.py"
  check
  [ "$status" -eq 1 ]
  contains "$stderr" "acceptance-author: wrong-dir: tests/acceptance/rest/../../unit/test_tc_2.py is no path under tests/acceptance/"
  written "$T1" '{"path": "tests/acceptance/rest//test_tc_2.py", "test_case": "TC-2", "criterion": "AC 2"}'
  check
  contains "$stderr" "acceptance-author: wrong-dir: tests/acceptance/rest//test_tc_2.py is no path under tests/acceptance/"
  written "$T1" '{"path": "tests/acceptance/./rest/test_tc_2.py", "test_case": "TC-2", "criterion": "AC 2"}'
  check
  contains "$stderr" "acceptance-author: wrong-dir: tests/acceptance/./rest/test_tc_2.py is no path under tests/acceptance/"
  verdict "{\"schema\": \"acceptance-author/v1\", \"verdict\": \"written\", \"tests\": [$T1],
    \"removed\": [\"tests/acceptance/../unit/test_rows.py\"]}"
  check
  contains "$stderr" "acceptance-author: wrong-dir: removed tests/acceptance/../unit/test_rows.py is no path under tests/acceptance/"
}

@test "wrong-dir: the manifest is never a helper" {
  printf '{}\n' > "$B/out/SEALED.json"
  verdict "{\"schema\": \"acceptance-author/v1\", \"verdict\": \"written\", \"tests\": [$T1, $T2],
    \"helpers\": [\"tests/acceptance/SEALED.json\"]}"
  check
  [ "$status" -eq 1 ]
  contains "$stderr" "acceptance-author: wrong-dir: helper tests/acceptance/SEALED.json is no path under tests/acceptance/"
}

@test "file-missing: a test the verdict names that is not in out/" {
  rm "$B/out/rest/test_tc_2_unknown_day.py"
  written "$T1" "$T2"
  check
  refused "acceptance-author: file-missing: tests/acceptance/rest/test_tc_2_unknown_day.py is not in out/"
}

@test "a written verdict may remove an existing test, and removing one that is not there is file-missing" {
  verdict "{\"schema\": \"acceptance-author/v1\", \"verdict\": \"written\", \"tests\": [$T1, $T2],
    \"removed\": [\"tests/acceptance/cli/export-orders.bats\"]}"
  check
  [ "$status" -eq 0 ]
  verdict "{\"schema\": \"acceptance-author/v1\", \"verdict\": \"written\", \"tests\": [$T1, $T2],
    \"removed\": [\"tests/acceptance/cli/import-orders.bats\"]}"
  check
  refused "acceptance-author: file-missing: removed tests/acceptance/cli/import-orders.bats is not in the existing acceptance tests"
}

@test "missing-field: a test with no criterion, and a written verdict with nothing" {
  written "$T1" '{"path": "tests/acceptance/rest/test_tc_2_unknown_day.py", "test_case": "TC-2", "criterion": " "}'
  check
  refused "acceptance-author: missing-field: tests[1].criterion"
  written "$T1" "$T2" '{"test_case": "TC-2", "criterion": "AC 2"}'
  check
  refused "acceptance-author: missing-field: tests[2].path"
  printf 'tc-2\n' > "$B/out/rest/test_tc_2_known_day.py"
  written "$T1" "$T2" '{"path": "tests/acceptance/rest/test_tc_2_known_day.py", "test_case": "", "criterion": "AC 2"}'
  check
  refused "acceptance-author: missing-field: tests[2].test_case"
  rm "$B/out/rest/test_tc_2_known_day.py"
  rm "$B/out/cli/test_tc_1_export.py" "$B/out/rest/test_tc_2_unknown_day.py"
  verdict '{"schema": "acceptance-author/v1", "verdict": "written", "tests": []}'
  check
  [ "$status" -eq 1 ]
  contains "$stderr" "acceptance-author: missing-field: a written verdict needs tests or removed"
}

# ---- unclear ----------------------------------------------------------------

@test "an unclear verdict carries the questions refinement has to answer" {
  rm "$B/out/cli/test_tc_1_export.py" "$B/out/rest/test_tc_2_unknown_day.py"
  verdict '{"schema": "acceptance-author/v1", "verdict": "unclear",
    "questions": ["TC-2: which status does an export of an unknown day answer?"]}'
  check
  [ "$status" -eq 0 ]
  [ "$output" = "acceptance-author: valid: unclear" ]
}

@test "missing-field: an unclear verdict without questions" {
  rm "$B/out/cli/test_tc_1_export.py" "$B/out/rest/test_tc_2_unknown_day.py"
  verdict '{"schema": "acceptance-author/v1", "verdict": "unclear", "questions": ["  "]}'
  check
  refused "acceptance-author: missing-field: an unclear verdict needs questions"
}

@test "schema: an unclear verdict that writes a test" {
  rm "$B/out/rest/test_tc_2_unknown_day.py"
  verdict "{\"schema\": \"acceptance-author/v1\", \"verdict\": \"unclear\", \"tests\": [$T1],
    \"questions\": [\"TC-2: which status?\"]}"
  check
  refused "acceptance-author: schema: an unclear verdict writes and removes no test"
}

# ---- corrected and stands ---------------------------------------------------

@test "no-dispute: corrected without a dispute in the bundle" {
  rm "$B/out/cli/test_tc_1_export.py" "$B/out/rest/test_tc_2_unknown_day.py"
  verdict '{"schema": "acceptance-author/v1", "verdict": "corrected", "removed": ["tests/acceptance/cli/export-orders.bats"]}'
  check
  refused "acceptance-author: no-dispute: a corrected verdict needs a dispute in the bundle"
  dispute
  check
  [ "$status" -eq 0 ]
  [ "$output" = "acceptance-author: valid: corrected" ]
}

@test "no-dispute: stands without a dispute in the bundle" {
  rm "$B/out/cli/test_tc_1_export.py" "$B/out/rest/test_tc_2_unknown_day.py"
  verdict '{"schema": "acceptance-author/v1", "verdict": "stands", "reason": "AC 1 asks for one line per order"}'
  check
  refused "acceptance-author: no-dispute: a stands verdict needs a dispute in the bundle"
  dispute
  check
  [ "$status" -eq 0 ]
  [ "$output" = "acceptance-author: valid: stands" ]
}

@test "missing-field: stands with no reason" {
  rm "$B/out/cli/test_tc_1_export.py" "$B/out/rest/test_tc_2_unknown_day.py"
  dispute
  verdict '{"schema": "acceptance-author/v1", "verdict": "stands"}'
  check
  refused "acceptance-author: missing-field: a stands verdict needs a reason"
}

@test "schema: a stands verdict that removes the disputed test" {
  rm "$B/out/cli/test_tc_1_export.py" "$B/out/rest/test_tc_2_unknown_day.py"
  dispute
  verdict '{"schema": "acceptance-author/v1", "verdict": "stands", "reason": "AC 1",
    "removed": ["tests/acceptance/cli/export-orders.bats"]}'
  check
  refused "acceptance-author: schema: a stands verdict writes and removes no test"
}

@test "corrected may rewrite the disputed test of an earlier story; written may not" {
  rm "$B/out/cli/test_tc_1_export.py" "$B/out/rest/test_tc_2_unknown_day.py"
  printf 'fixed\n' > "$B/out/cli/export-orders.bats"
  dispute
  verdict '{"schema": "acceptance-author/v1", "verdict": "corrected", "tests": [{"path":
    "tests/acceptance/cli/export-orders.bats", "test_case": "TC-0", "criterion": "Listing orders prints one line per order"}]}'
  check
  [ "$status" -eq 0 ]
  # the exemption is the disputed test's alone
  printf 'tc-9\n' > "$B/out/cli/test_tc_9.py"
  verdict '{"schema": "acceptance-author/v1", "verdict": "corrected", "tests": [{"path":
    "tests/acceptance/cli/export-orders.bats", "test_case": "TC-0", "criterion": "Listing orders prints one line per order"},
    {"path": "tests/acceptance/cli/test_tc_9.py", "test_case": "TC-9", "criterion": "AC 1"}]}'
  check
  refused "acceptance-author: unplanned-test: tests/acceptance/cli/test_tc_9.py is for TC-9, which is no planned test case"
  rm "$B/out/cli/test_tc_9.py"
  # and a corrected verdict that leaves the disputed test alone corrects nothing
  rm "$B/out/cli/export-orders.bats"
  printf 'tc-1\n' > "$B/out/cli/test_tc_1_export.py"
  verdict "{\"schema\": \"acceptance-author/v1\", \"verdict\": \"corrected\", \"tests\": [$T1]}"
  check
  refused "acceptance-author: missing-field: a corrected verdict rewrites or removes the disputed test tests/acceptance/cli/export-orders.bats"
  rm "$B/out/cli/test_tc_1_export.py"
  # removing the disputed test answers a wrong dispute, never a defect one
  verdict '{"schema": "acceptance-author/v1", "verdict": "corrected", "removed": ["tests/acceptance/cli/export-orders.bats"]}'
  check
  [ "$status" -eq 0 ]
  printf '%s\n' '{"schema": "acceptance-dispute/v1", "kind": "defect", "test": "tests/acceptance/cli/export-orders.bats",
    "errors": ["tests/acceptance/cli/export-orders.bats: line 1: syntax error"]}' > "$B/dispute.json"
  check
  refused "acceptance-author: missing-field: a corrected verdict on a defect dispute rewrites the disputed test tests/acceptance/cli/export-orders.bats"
  dispute
  printf 'fixed\n' > "$B/out/cli/export-orders.bats"
  verdict "{\"schema\": \"acceptance-author/v1\", \"verdict\": \"written\", \"tests\": [{\"path\":
    \"tests/acceptance/cli/export-orders.bats\", \"test_case\": \"TC-0\", \"criterion\": \"AC 1\"}]}"
  check
  [ "$status" -eq 1 ]
  contains "$stderr" "acceptance-author: unplanned-test: tests/acceptance/cli/export-orders.bats is for TC-0, which is no planned test case"
  # a planned case does not let a written verdict write there either
  printf 'tc-2\n' > "$B/out/rest/test_tc_2_unknown_day.py"
  written "$T2" '{"path": "tests/acceptance/cli/export-orders.bats", "test_case": "TC-1", "criterion": "AC 1"}'
  check
  refused "acceptance-author: unplanned-test: tests/acceptance/cli/export-orders.bats is an existing acceptance test, which only a corrected verdict rewrites, the disputed one"
}

# ---- schema and usage -------------------------------------------------------

@test "schema: no verdict at all" {
  check
  refused "acceptance-author: schema: no verdict at out/verdict.json"
}

@test "schema: another schema, another verdict, not JSON — and nothing else is reported" {
  verdict '{"schema": "acceptance-author/v2", "verdict": "written", "tests": []}'
  check
  refused "acceptance-author: schema: schema is not acceptance-author/v1"
  verdict '{"schema": "acceptance-author/v1", "verdict": "skipped"}'
  check
  refused "acceptance-author: schema: verdict is not written, unclear, corrected or stands"
  verdict 'not json {'
  check
  refused "acceptance-author: schema: out/verdict.json is not JSON"
  verdict '{"schema": "acceptance-author/v1", "verdict": "written", "tests": "all of them"}'
  check
  refused "acceptance-author: schema: tests is not an array of objects"
}

@test "usage and runtime errors" {
  run --separate-stderr zsh "$S"
  [ "$status" -eq 2 ]
  [ -z "$output" ]
  run --separate-stderr zsh "$S" "$B" "$B"
  [ "$status" -eq 2 ]
  run --separate-stderr zsh "$S" "$BATS_TEST_TMPDIR/no-such-bundle"
  [ "$status" -eq 2 ]
  rm "$B/bundle.json"
  written "$T1" "$T2"
  check
  [ "$status" -eq 3 ]
  [ -z "$output" ]
  contains "$stderr" "acceptance-author: cannot read: "
}
