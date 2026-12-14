#!/usr/bin/env bats
#
# Acceptance cases for "a read-only chain status command: where the run stands
# and what waits on the human" (#3549, epic #3550) — the `cli`-tooled
# test_cases[] of its story-spec, one test per `tc-*` id:
#
#   tc-happy-leaf-at-gate               #3580
#   tc-corner-no-run                    #3581
#   tc-corner-open-decision             #3582
#   tc-corner-clean-stop-and-approval   #3583
#   tc-corner-nothing-waiting           #3584
#   tc-corner-cancelled-check-neutral   #3585
#   tc-corner-private-product-repo      #3586
#   tc-corner-no-run-recorded           #3587
#   tc-corner-gh-failure-no-token       #3588
#   tc-error-corrupt-queue              #3589
#   tc-error-bad-argument               #3590
#
# The use case: timo-platform-builder wants to see at a glance where a long
# chain run stands and whether anything waits on him. The chain is epic #3550:
# #3546 merged (PR #3580), #3549 in progress in round 2 at the gate (412 of 1630
# tests, a heartbeat 20 s old, 3 blockers), #3545 and #3548 queued; open PR
# #3581 has bats-macos passing and approver-gate cancelled.
#
# The durable base is built under a scratch HOME and gh is a stub
# (tests/chain-status-fixture.bash), so nothing reaches GitHub. The default
# gate's tests/chain-status.bats covers the same criteria.

bats_require_minimum_version 1.5.0
load ../../assertions
load ../../chain-status-fixture

setup() {
  cs_setup
}

chain_3550() {
  cs_queue 3550 "[$(cs_entry 3550 named queued '' '[3580]')]"
  cs_epic 3550 '[[3546,"CLOSED"],[3549,"OPEN"],[3545,"OPEN"],[3548,"OPEN"]]'
  cs_issue 3546 CLOSED COMPLETED
  cs_issue 3549 OPEN ""
  cs_issue 3545 OPEN ""
  cs_issue 3548 OPEN ""
  LEAF="$(cs_base 3549)"
  cs_gate_round "$LEAF" 2 412 1630 20 >/dev/null
  cs_status "$LEAF" AWAITING_FIX 3
  echo '[{"number":3581,"closingIssuesReferences":[{"number":3549}],"reviewDecision":"APPROVED"}]' > "$CS_STUB/pr-list.json"
  echo '[{"name":"bats-macos","state":"SUCCESS","bucket":"pass"},{"name":"approver-gate","state":"CANCELLED","bucket":"cancel"}]' > "$CS_STUB/checks-3581.json"
}

last_line() { printf '%s\n' "$output" | tail -n 1; }

@test "tc-happy-leaf-at-gate (#3580)" {
  chain_3550
  local before gate="$BATS_TEST_TMPDIR/gate-3549-2"
  before="$(cs_tree_sum "$CS_HOME"; cs_tree_sum "$gate"; cs_tree_sum "$CS_REPO")"
  cs_run
  [ "$status" -eq 0 ]
  contains "$output" "    #3546: merged"
  contains "$output" "    #3549: in progress"
  contains "$output" "    #3545: queued"
  contains "$output" "    #3548: queued"
  matches "$output" $'\n  #3549 round 2: gate 412/1630, heartbeat (19|2[0-9]) s ago, 3 blockers\n'
  contains "$output" "  PR #3581 for #3549: checks green"
  starts_with "$(last_line)" "Waiting on you:"
  [ "$(printf '%s\n' "$output" | grep -c '^Waiting on you:')" -eq 1 ]
  [ "$before" = "$(cs_tree_sum "$CS_HOME"; cs_tree_sum "$gate"; cs_tree_sum "$CS_REPO")" ]
}

@test "tc-corner-no-run (#3581)" {
  cs_queue 3550 "[$(cs_entry 3550 named "done" 3600)]"
  cs_run
  [ "$status" -eq 0 ]
  [ "$output" = "No chain run in progress for acme/widget." ]
}

@test "tc-corner-open-decision (#3582)" {
  chain_3550
  echo '[]' > "$CS_STUB/pr-list.json"
  echo '{"round":2,"clean":true,"open_decisions":[
    {"question":"Should a ksh script count as a shell script?","recommendation":"no"},
    {"question":"Keep the old flag as an alias?","recommendation":"yes"}]}' > "$LEAF/work-dir/round-2-result.json"
  echo '[{"question":"Keep the old flag as an alias?","kind":"intent","choice":"yes"}]' > "$LEAF/work-dir/decisions-asked.json"
  cs_run
  [ "$status" -eq 0 ]
  [ "$(last_line)" = "Waiting on you: 1 open decision on #3549 round 2." ]
}

@test "tc-corner-clean-stop-and-approval (#3583)" {
  chain_3550
  echo '{"schema":"clean-stop/v1","issue":3549,"status":"BUDGET_EXHAUSTED"}' > "$LEAF/clean-stop.json"
  echo '[{"number":3580,"closingIssuesReferences":[{"number":3546}],"reviewDecision":"REVIEW_REQUIRED"}]' > "$CS_STUB/pr-list.json"
  echo '[{"name":"bats-macos","state":"SUCCESS","bucket":"pass"}]' > "$CS_STUB/checks-3580.json"
  cs_run
  [ "$status" -eq 0 ]
  matches "$output" $'\n  #3549 round 2: stopped'
  [ "$(last_line)" = "Waiting on you: a clean stop on #3549; approval of PR #3580." ]
}

@test "tc-corner-nothing-waiting (#3584)" {
  chain_3550
  cs_run
  [ "$status" -eq 0 ]
  [ "$(last_line)" = "Waiting on you: nothing." ]
}

@test "tc-corner-cancelled-check-neutral (#3585)" {
  chain_3550
  cs_run
  [ "$status" -eq 0 ]
  contains "$output" "  PR #3581 for #3549: checks green — 1 pass, 1 neutral (approver-gate cancelled)"
  lacks "$output" "fail"
}

@test "tc-corner-private-product-repo (#3586)" {
  git -C "$CS_REPO" remote set-url origin git@github.com:acme-private/product.git
  local mine="$CS_HOME/.claude/resolve-issue/acme-private-product/412"
  mkdir -p "$mine/work-dir" "$CS_HOME/.claude/resolve-issue/timo-jakob-timos-claude-code-plugins/412/work-dir"
  echo '{"schema":"clean-stop/v1"}' > "$CS_HOME/.claude/resolve-issue/timo-jakob-timos-claude-code-plugins/412/clean-stop.json"
  cs_run 412
  [ "$status" -eq 0 ]
  starts_with "$output" "Run #412 in acme-private/product"
  contains "$output" "  #412: building"
  [ "$(last_line)" = "Waiting on you: nothing." ]
  contains "$(cat "$CS_STUB/calls.log")" "--repo acme-private/product"
  lacks "$(cat "$CS_STUB/calls.log")" "timos-claude-code-plugins"
}

@test "tc-corner-no-run-recorded (#3587)" {
  cs_run 9999
  [ "$status" -eq 0 ]
  [ "$output" = "No run recorded for #9999." ]
}

@test "tc-corner-gh-failure-no-token (#3588)" {
  chain_3550
  printf 'HTTP 401: Bad credentials (https://api.github.com/graphql) token=ghs_example\n' > "$CS_STUB/pr-list.fail"
  GH_TOKEN=ghs_example cs_run
  [ "$status" -eq 0 ]
  contains "$output" "  PR state unavailable: HTTP 401: Bad credentials"
  matches "$output" $'\n  #3549 round 2: gate 412/1630'
  starts_with "$(last_line)" "Waiting on you:"
  lacks "$output" "ghs_"
  lacks "$stderr" "ghs_"
}

@test "tc-error-corrupt-queue (#3589)" {
  mkdir -p "$CS_SLUG_DIR/3550"
  printf '{"schema":"chain-queue/v1","named":3550,"entries":[{"issue":3550,"kind":' > "$CS_SLUG_DIR/3550/chain-queue.json"
  local before
  before="$(cs_tree_sum "$CS_HOME")"
  cs_run
  [ "$status" -eq 3 ]
  starts_with "$stderr" "chain-status: cannot read $CS_SLUG_DIR/3550/chain-queue.json: "
  [ "$before" = "$(cs_tree_sum "$CS_HOME")" ]
}

@test "tc-error-bad-argument (#3590)" {
  cs_run abc
  [ "$status" -eq 2 ]
  [ -z "$output" ]
  contains "$stderr" "usage:"
  cs_run 3549 3550
  [ "$status" -eq 2 ]
  [ -z "$output" ]
  contains "$stderr" "usage:"
}
