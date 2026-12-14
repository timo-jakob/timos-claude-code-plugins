#!/usr/bin/env bats
#
# approver-result.zsh (#3668): the one form that states an Approver's result for a
# script to read — approved, or needs a human with the reason.

bats_require_minimum_version 1.5.0
load assertions

REPO_ROOT="$BATS_TEST_DIRNAME/.."

setup() {
  RESULT="$REPO_ROOT/development/scripts/approval/approver-result.zsh"
  CHECK="$BATS_TEST_TMPDIR/check.json"
  check_doc clear '[]' '[]'
}

# check_doc <result> <hits> <reasons>: what always-human/check.zsh printed.
check_doc() {
  printf '{"schema":"always-human-check/v1","result":"%s","head":"1111111111111111111111111111111111111111","hits":%s,"reasons":%s}\n' "$@" > "$CHECK"
}
state() { run --separate-stderr zsh "$RESULT" "$@"; }
# assert_result <result> <reason as JSON>
assert_result() {
  [ "$status" -eq 0 ] || return 1
  [ "$output" = "$(printf '{"schema":"approver-result/v1","result":"%s","reason":%s}' "$1" "$2")" ]
}

@test "APPROVE on a clear PR is approved" {
  state --verdict APPROVE --check "$CHECK"
  assert_result approved null
}

@test "every other verdict needs a human, with the reason" {
  state --verdict COMMENT --check "$CHECK" --reason "confidence is LOW"
  assert_result needs-human "\"the Approver's verdict is COMMENT: confidence is LOW\""
  state --verdict REQUEST_CHANGES --check "$CHECK"
  assert_result needs-human "\"the Approver's verdict is REQUEST_CHANGES\""
  state --verdict APPROVED --check "$CHECK"
  assert_result needs-human "\"the Approver's verdict is APPROVED\""
  state --verdict approve --check "$CHECK"
  assert_result needs-human "\"the Approver's verdict is approve\""
}

@test "a run that posted nothing needs a human, with the reason" {
  state --verdict none
  assert_result needs-human '"the Approver posted no verdict"'
  state --verdict none --check "$CHECK" --reason "the PR has a conflict"
  assert_result needs-human '"the PR has a conflict"'
}

@test "a hit needs a human whatever the verdict, and names each entry once" {
  check_doc hit '[{"entry":"workflow"},{"entry":"approval-machinery"},{"entry":"workflow"}]' '[]'
  state --verdict APPROVE --check "$CHECK"
  assert_result needs-human '"the PR touches changes that always need a human: approval-machinery, workflow"'
  state --verdict COMMENT --check "$CHECK"
  assert_result needs-human "\"the Approver's verdict is COMMENT; the PR touches changes that always need a human: approval-machinery, workflow\""
}

@test "a check that cannot judge needs a human, with its reasons" {
  check_doc cannot-judge '[]' '["the matcher failed","yq is missing"]'
  state --verdict APPROVE --check "$CHECK"
  assert_result needs-human '"the list of changes that always need a human cannot be judged: the matcher failed; yq is missing"'
}

@test "an APPROVE with no check, or one that is not readable, needs a human" {
  local doc
  state --verdict APPROVE
  assert_result needs-human '"the PR was not checked for changes that always need a human"'
  for doc in '' 'clear' '{}' \
    '{"schema":"v2","result":"clear","head":"1111111111111111111111111111111111111111","hits":[],"reasons":[]}' \
    '{"schema":"always-human-check/v1","result":"clear","head":"1111111111111111111111111111111111111111","hits":[{"entry":"x"}],"reasons":[]}' \
    '{"schema":"always-human-check/v1","result":"clear","head":"1111111111111111111111111111111111111111","hits":[],"reasons":["x"]}' \
    '{"schema":"always-human-check/v1","result":"clear","head":null,"hits":[],"reasons":[]}' \
    '{"schema":"always-human-check/v1","result":"clear","head":"x","hits":[],"reasons":[]}' \
    '{"schema":"always-human-check/v1","result":"hit","hits":[],"reasons":[]}' \
    '{"schema":"always-human-check/v1","result":"cannot-judge","hits":[],"reasons":[]}'; do
    printf '%s' "$doc" > "$CHECK"
    state --verdict APPROVE --check "$CHECK"
    assert_result needs-human '"the check for changes that always need a human is not readable"'
  done
  state --verdict APPROVE --check "$BATS_TEST_TMPDIR/missing.json"
  assert_result needs-human '"the check for changes that always need a human is not readable"'
}

@test "a malformed call is a usage error with no result" {
  local args
  for args in "" "--check $CHECK" "--verdict" "--verdict APPROVE --other x" "APPROVE"; do
    # shellcheck disable=SC2086 # each word is one argument
    state $args
    [ "$status" -eq 2 ]
    [ -z "$output" ]
    contains "$stderr" "usage: approver-result.zsh"
  done
  state --verdict ""
  [ "$status" -eq 2 ]
}

@test "the form reads the document the check prints" {
  local repo="$BATS_TEST_TMPDIR/repo" base
  unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE
  git init -q "$repo"
  cd "$repo"
  git -c user.name=t -c user.email=t@example.com commit -q --allow-empty -m base
  base=$(git rev-parse HEAD)
  printf 'x\n' > CODEOWNERS
  git add -A
  git -c user.name=t -c user.email=t@example.com commit -q -m head
  jq -n --arg b "$base" --arg h "$(git rev-parse HEAD)" \
    '{author: {login: "timo"}, body: "", baseRefOid: $b, headRefOid: $h}' > "$BATS_TEST_TMPDIR/pr.json"
  run zsh "$REPO_ROOT/development/scripts/approval/always-human/check.zsh" \
    --pr "$BATS_TEST_TMPDIR/pr.json" --story-risk none
  [ "$status" -eq 3 ]
  printf '%s\n' "$output" > "$CHECK"
  state --verdict APPROVE --check "$CHECK"
  assert_result needs-human '"the PR touches changes that always need a human: approval-machinery"'
}
