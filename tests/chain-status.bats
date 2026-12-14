#!/usr/bin/env bats
#
# Behavioural tests for chain-status.zsh (#3549, epic #3550): the read-only
# report of where a resolve-issue chain run stands and what waits on the human.
# Each test builds a durable base under a scratch HOME (tests/chain-status-
# fixture.bash) and answers gh from a stub, so nothing reaches GitHub.
# The outside-in cases of the story's test_cases[] are in
# tests/acceptance/cli/chain-status.bats.

bats_require_minimum_version 1.5.0
load assertions
load chain-status-fixture

setup() {
  cs_setup
}

# the happy fixture: epic #3550, leaf #3549 in round 2 at the gate
happy_fixture() {
  cs_queue 3550 "[$(cs_entry 3550 named queued '' '[3580]')]"
  cs_epic 3550 '[[3546,"CLOSED"],[3549,"OPEN"],[3545,"OPEN"],[3548,"OPEN"]]'
  cs_issue 3546 CLOSED COMPLETED
  cs_issue 3549 OPEN ""
  cs_issue 3545 OPEN ""
  cs_issue 3548 OPEN ""
  LEAF="$(cs_base 3549)"
  GATE="$(cs_gate_round "$LEAF" 2 412 1630 20)"
  cs_status "$LEAF" AWAITING_FIX 3
}

leaf_line() { printf '%s\n' "$output" | grep '^  #3549 round\|^  #3549:'; }

# ---- the leaf in progress -------------------------------------------------

@test "a leaf at the gate: issue, round, gate done/total, heartbeat age and blocker count" {
  happy_fixture
  cs_run
  [ "$status" -eq 0 ]
  matches "$(leaf_line)" '^  #3549 round 2: gate 412/1630, heartbeat (19|2[0-9]) s ago, 3 blockers$'
  contains "$output" $'\nPull requests:\n  no open PRs\n'
  starts_with "$(printf '%s\n' "$output" | tail -n 1)" "Waiting on you:"
}

@test "phase: a clean-stop marker reads stopped, ahead of every other signal" {
  happy_fixture
  echo '{"schema":"clean-stop/v1","issue":3549}' > "$LEAF/clean-stop.json"
  cs_status "$LEAF" CONVERGED 0
  cs_run
  [ "$status" -eq 0 ]
  matches "$(leaf_line)" '^  #3549 round 2: stopped'
}

@test "phase: a CONVERGED status reads converged" {
  happy_fixture
  cs_status "$LEAF" CONVERGED 0
  cs_run
  [ "$status" -eq 0 ]
  [ "$(leaf_line)" = "  #3549 round 2: converged" ]
}

@test "phase: no round-1 launch reads building" {
  cs_queue 3549 "[$(cs_entry 3549 named queued)]"
  cs_base 3549 >/dev/null
  cs_run
  [ "$status" -eq 0 ]
  [ "$(leaf_line)" = "  #3549: building" ]
}

@test "phase: the highest launched round's result with no next launch reads between rounds" {
  happy_fixture
  echo '{"round":2,"clean":true,"open_decisions":[]}' > "$LEAF/work-dir/round-2-result.json"
  echo '{"status":"AWAITING_FIX","blocking":2}' > "$LEAF/status.json"
  cs_run
  [ "$status" -eq 0 ]
  [ "$(leaf_line)" = "  #3549 round 2: between rounds, 2 blockers" ]
}

@test "phase: a fix handoff with no fix outcome reads fix, ahead of an open loop directory" {
  happy_fixture
  echo '{}' > "$LEAF/work-dir/handoff-2-fix.json"
  mkdir -p "$LEAF/work-dir/loop-2"
  cs_run
  matches "$(leaf_line)" '^  #3549 round 2: fix, gate 412/1630'
}

@test "phase: a loop directory with no loop.done reads consolidate, ahead of decide and risk" {
  happy_fixture
  mkdir -p "$LEAF/work-dir/loop-2"
  echo '{}' > "$LEAF/work-dir/handoff-2-decide.json"
  echo '{}' > "$LEAF/work-dir/handoff-2-risk.json"
  cs_run
  matches "$(leaf_line)" '^  #3549 round 2: consolidate, '
}

@test "phase: a risk handoff with no outcome reads risk once decide has its outcome" {
  happy_fixture
  echo '{}' > "$LEAF/work-dir/handoff-2-decide.json"
  echo '{}' > "$LEAF/work-dir/outcome-2-decide.json"
  echo '{}' > "$LEAF/work-dir/handoff-2-risk.json"
  cs_run
  matches "$(leaf_line)" '^  #3549 round 2: risk, '
}

@test "phase: a decide handoff with no outcome reads decide, though the risk handoff is written with it" {
  happy_fixture
  echo '{}' > "$LEAF/work-dir/handoff-2-decide.json"
  echo '{}' > "$LEAF/work-dir/handoff-2-risk.json"
  cs_run
  matches "$(leaf_line)" '^  #3549 round 2: decide, '
}

@test "phase: no panel verdict yet reads panel, with the gate running beside it" {
  happy_fixture
  rm "$LEAF/work-dir/outcome-2-panel.json"
  cs_run
  matches "$(leaf_line)" '^  #3549 round 2: panel, gate 412/1630, heartbeat'
}

@test "phase: a finished gate is no longer the phase" {
  happy_fixture
  touch "$GATE/gate.done"
  cs_run
  [ "$(leaf_line)" = "  #3549 round 2: panel, gate 412/1630 finished, 3 blockers" ]
}

@test "a gate whose heartbeat is past its threshold is said to look stalled" {
  happy_fixture
  jq -n --argjson ts "$(( $(date +%s) - 5000 ))" '{leaf: "gate", ts: $ts, finished: false}' > "$GATE/heartbeat-gate.json"
  cs_run
  matches "$(leaf_line)" 'no heartbeat for 50[0-9][0-9] s \(the gate looks stalled\)'
  rm "$GATE/heartbeat-gate.json" "$GATE/gate.pgid"
  cs_run
  [ "$(leaf_line)" = "  #3549 round 2: gate 412/1630, no heartbeat yet, 3 blockers" ]
}

@test "a gate with no plan line yet reads gate starting" {
  happy_fixture
  : > "$GATE/gate.log"
  cs_run
  matches "$(leaf_line)" '^  #3549 round 2: gate starting, heartbeat'
  rm "$GATE/gate.log"
  cs_run
  matches "$(leaf_line)" '^  #3549 round 2: gate starting, heartbeat'
}

# ---- the queue and an epic's children -------------------------------------

@test "child states: done entry, closed completed, not planned, duplicate, work-dir, needs-refinement, neither" {
  cs_queue 3550 "[$(cs_entry 3550 named queued),$(cs_entry 3601 follow-up "done" 3700)]"
  cs_epic 3550 '[[3601,"OPEN"],[3602,"CLOSED"],[3603,"CLOSED"],[3604,"CLOSED"],[3605,"OPEN"],[3606,"OPEN"],[3607,"OPEN"]]'
  cs_issue 3602 CLOSED COMPLETED
  cs_issue 3603 CLOSED NOT_PLANNED
  cs_issue 3604 CLOSED DUPLICATE
  cs_issue 3605 OPEN ""
  cs_issue 3606 OPEN "" '["needs-refinement"]'
  cs_issue 3607 OPEN "" '["enhancement"]'
  cs_base 3605 >/dev/null
  cs_run
  [ "$status" -eq 0 ]
  contains "$output" "    #3601: merged"
  contains "$output" "    #3602: merged"
  contains "$output" "    #3603: skipped"
  contains "$output" "    #3604: skipped"
  contains "$output" "    #3605: in progress"
  contains "$output" "    #3606: in progress (being refined)"
  contains "$output" "    #3607: queued"
}

@test "queue entries: done with its PR, the first open one in progress, the rest queued" {
  cs_queue 3500 "[$(cs_entry 3499 blocker "done" 3510),$(cs_entry 3500 named queued),$(cs_entry 3520 follow-up queued)]"
  cs_run
  [ "$status" -eq 0 ]
  contains "$output" "  #3499, a blocker: done, PR #3510"
  contains "$output" "  #3500, the named issue: in progress"
  contains "$output" "  #3520, a follow-up: queued"
  contains "$output" $'\nIn progress:\n  nothing is being built right now\n'
}

@test "an epic whose children cannot be read still prints the rest of the report" {
  cs_queue 3550 "[$(cs_entry 3550 named queued)]"
  echo 'not json' > "$CS_STUB/epic-3550.json"
  cs_run
  [ "$status" -eq 0 ]
  contains "$output" "#3550, the named issue: in progress (its children could not be read)"
  # #3642: a failed read never ends in the affirmative lines
  lacks "$output" "nothing is being built right now"
  contains "$output" $'\nIn progress:\n  nothing that could be checked is being built (could not check: the children of #3550)\n'
  [ "$(printf '%s\n' "$output" | tail -n 1)" = "Waiting on you: nothing that could be checked (could not check: the children of #3550)." ]
}

@test "a nested epic is descended: its leaf in progress, its clean stop and its PR are all reported (#3641)" {
  cs_queue 3550 "[$(cs_entry 3550 named queued)]"
  cs_epic 3550 '[[3546,"CLOSED"],[3560,"OPEN"]]'
  cs_epic 3560 '[[3561,"OPEN"],[3562,"OPEN"]]'
  cs_issue 3546 CLOSED COMPLETED
  cs_issue 3561 OPEN ""
  cs_issue 3562 OPEN ""
  cs_gate_round "$(cs_base 3561)" 1 5 10 20 >/dev/null
  echo '{"schema":"clean-stop/v1"}' > "$(cs_base 3562)/clean-stop.json"
  echo '[{"number":3590,"closingIssuesReferences":[{"number":3561}],"reviewDecision":"REVIEW_REQUIRED"}]' > "$CS_STUB/pr-list.json"
  echo '[{"name":"bats","state":"SUCCESS","bucket":"pass"}]' > "$CS_STUB/checks-3590.json"
  cs_run
  [ "$status" -eq 0 ]
  contains "$output" $'  #3550, the named issue (an epic): in progress\n    #3546: merged\n    #3560 (an epic)\n      #3561: in progress\n      #3562: in progress\n'
  contains "$output" $'\n  #3561 round 1: gate 5/10, heartbeat '
  contains "$output" "  PR #3590 for #3561: checks green — 1 pass; review required"
  [ "$(printf '%s\n' "$output" | tail -n 1)" = "Waiting on you: a clean stop on #3562; approval of PR #3590." ]
}

@test "a nested epic that is closed is not descended, and a node whose read fails is named as unread" {
  cs_queue 3550 "[$(cs_entry 3550 named queued)]"
  cs_epic 3550 '[[3560,"CLOSED"],[3570,"OPEN"]]'
  cs_epic 3560 '[[3561,"CLOSED"]]'
  jq '.data.repository.issue.state = "CLOSED"' "$CS_STUB/epic-3560.json" > "$CS_STUB/x" && mv "$CS_STUB/x" "$CS_STUB/epic-3560.json"
  echo 'not json' > "$CS_STUB/epic-3570.json"
  cs_run
  [ "$status" -eq 0 ]
  contains "$output" "    #3560 (an epic): closed"
  lacks "$output" "#3561"
  contains "$output" "    #3570: state unavailable (it could not be read)"
  contains "$output" "  nothing that could be checked is being built (could not check: the state of #3570)"
  [ "$(printf '%s\n' "$output" | tail -n 1)" = "Waiting on you: nothing that could be checked (could not check: the state of #3570)." ]
}

@test "an epic's child in another repository is left out of the run" {
  cs_queue 3550 "[$(cs_entry 3550 named queued)]"
  cs_epic 3550 '[[3601,"OPEN"],[77,"OPEN","other/repo"]]'
  cs_issue 3601 OPEN ""
  cs_run
  [ "$status" -eq 0 ]
  contains "$output" $'  #3550, the named issue (an epic): in progress\n    #3601: queued\n\n'
  run grep -c '^issue view 77 ' "$CS_STUB/calls.log"
  [ "$output" = 0 ]
}

@test "a tree deeper than the depth limit names the unread levels" {
  cs_queue 3550 "[$(cs_entry 3550 named queued)]"
  cs_epic 3550 '[[3560,"OPEN"]]'
  cs_epic 3560 '[[3561,"OPEN"]]'
  RESOLVE_ISSUE_MAX_EPIC_DEPTH=1 cs_run
  [ "$status" -eq 0 ]
  contains "$output" "    #3560 (an epic)"
  lacks "$output" "#3561"
  [ "$(printf '%s\n' "$output" | tail -n 1)" = "Waiting on you: nothing that could be checked (could not check: the children below #3560)." ]
}

@test "a child whose issue read fails says its state is unavailable" {
  cs_queue 3550 "[$(cs_entry 3550 named queued)]"
  cs_epic 3550 '[[3601,"OPEN"]]'
  cs_gate_round "$(cs_base 3601)" 1 5 10 20 >/dev/null
  cs_run
  [ "$status" -eq 0 ]
  contains "$output" "    #3601: state unavailable: issue 3601 not found"
  contains "$output" $'\n  #3601 round 1: gate 5/10, heartbeat '
}

# ---- which run -------------------------------------------------------------

@test "no argument: of two open queues, the most recently modified is reported" {
  cs_queue 3100 "[$(cs_entry 3100 named queued)]"
  cs_queue 3200 "[$(cs_entry 3200 named queued)]"
  touch -t 202001010000 "$CS_SLUG_DIR/3100/chain-queue.json"
  cs_run
  [ "$status" -eq 0 ]
  starts_with "$output" "Chain run #3200 in acme/widget"
}

@test "no argument: a queue whose every entry is done is not in progress" {
  cs_queue 3100 "[$(cs_entry 3100 named "done" 3101)]"
  cs_run
  [ "$status" -eq 0 ]
  [ "$output" = "No chain run in progress for acme/widget." ]
}

@test "N: the chain whose queue names N is reported" {
  cs_queue 3100 "[$(cs_entry 3099 blocker queued),$(cs_entry 3100 named queued)]"
  cs_run 3099
  [ "$status" -eq 0 ]
  starts_with "$output" "Chain run #3100 in acme/widget"
}

@test "N: with no queue naming it, N's own base is reported" {
  cs_base 3300 >/dev/null
  cs_run 3300
  [ "$status" -eq 0 ]
  starts_with "$output" "Run #3300 in acme/widget"
  contains "$output" "  #3300: building"
}

@test "N: no base at all prints No run recorded and exits 0" {
  cs_run 9999
  [ "$status" -eq 0 ]
  [ "$output" = "No run recorded for #9999." ]
}

# ---- the PRs ---------------------------------------------------------------

@test "a cancelled check is neutral: the PR reads green" {
  happy_fixture
  echo '[{"number":3581,"closingIssuesReferences":[{"number":3549}],"reviewDecision":"APPROVED"}]' > "$CS_STUB/pr-list.json"
  echo '[{"name":"approver-gate","state":"CANCELLED","bucket":"cancel"},{"name":"bats-macos","state":"SUCCESS","bucket":"pass"},{"name":"docs","state":"SKIPPED","bucket":"skipping"}]' > "$CS_STUB/checks-3581.json"
  cs_run
  contains "$output" "  PR #3581 for #3549: checks green — 1 pass, 1 neutral (approver-gate cancelled), 1 skipped; approved"
}

@test "a pending check makes the PR pending even beside a failure; gh's exit 8 is not an error" {
  happy_fixture
  echo '[{"number":3581,"closingIssuesReferences":[{"number":3549}],"reviewDecision":"REVIEW_REQUIRED"}]' > "$CS_STUB/pr-list.json"
  echo '[{"name":"a","state":"FAILURE","bucket":"fail"},{"name":"b","state":"IN_PROGRESS","bucket":"pending"}]' > "$CS_STUB/checks-3581.json"
  echo 8 > "$CS_STUB/checks-3581.rc"
  cs_run
  contains "$output" "  PR #3581 for #3549: checks pending — 1 fail (a), 1 pending; review required"
  [ "$(printf '%s\n' "$output" | tail -n 1)" = "Waiting on you: nothing." ]
}

@test "a failing check makes the PR failing and asks no approval" {
  happy_fixture
  echo '[{"number":3581,"closingIssuesReferences":[{"number":3549}],"reviewDecision":"REVIEW_REQUIRED"}]' > "$CS_STUB/pr-list.json"
  echo '[{"name":"bats-linux","state":"FAILURE","bucket":"fail"},{"name":"b","state":"SUCCESS","bucket":"pass"}]' > "$CS_STUB/checks-3581.json"
  echo 1 > "$CS_STUB/checks-3581.rc"
  cs_run
  contains "$output" "  PR #3581 for #3549: checks failing — 1 pass, 1 fail (bats-linux); review required"
  [ "$(printf '%s\n' "$output" | tail -n 1)" = "Waiting on you: nothing." ]
}

@test "the run's PRs: an entry's PR and a recorded child PR still open, and one closing a run issue; others are left out" {
  cs_queue 3550 "[$(cs_entry 3499 blocker "done" 3585),$(cs_entry 3550 named queued '' '[3580]')]"
  echo '[{"number":3580,"closingIssuesReferences":[],"reviewDecision":""},
         {"number":3585,"closingIssuesReferences":[],"reviewDecision":""},
         {"number":3590,"closingIssuesReferences":[{"number":3550}],"reviewDecision":"REVIEW_REQUIRED"},
         {"number":3599,"closingIssuesReferences":[{"number":1}],"reviewDecision":""}]' > "$CS_STUB/pr-list.json"
  # gh's own answer for a PR with no checks: this text, with exit 1
  echo "no checks reported on the 'x' branch" > "$CS_STUB/checks-3590.json"; echo 1 > "$CS_STUB/checks-3590.rc"
  cs_run
  contains "$output" "  PR #3580: checks no checks"
  contains "$output" "  PR #3585: checks no checks"
  contains "$output" "  PR #3590 for #3550: checks no checks; review required"
  lacks "$output" "#3599"
  [ "$(printf '%s\n' "$output" | tail -n 1)" = "Waiting on you: approval of PR #3590." ]
}

@test "a failing pr checks read names the PR and keeps the rest of the report" {
  happy_fixture
  echo '[{"number":3581,"closingIssuesReferences":[{"number":3549}],"reviewDecision":""}]' > "$CS_STUB/pr-list.json"
  printf 'HTTP 502\n' > "$CS_STUB/checks-3581.json"; echo 1 > "$CS_STUB/checks-3581.rc"
  cs_run
  [ "$status" -eq 0 ]
  contains "$output" "  PR #3581 for #3549: PR state unavailable: HTTP 502"
  [ "$(printf '%s\n' "$output" | tail -n 1)" = "Waiting on you: nothing that could be checked (could not check: the checks of PR #3581)." ]
  echo '{"schema":"clean-stop/v1"}' > "$LEAF/clean-stop.json"
  cs_run
  [ "$(printf '%s\n' "$output" | tail -n 1)" = "Waiting on you: a clean stop on #3549 (could not check: the checks of PR #3581)." ]
}

@test "a failing pr list prints PR state unavailable, redacted, and the report still ends with the waiting line" {
  happy_fixture
  printf 'HTTP 401: Bad credentials (tokens ghp_aA1 gho_bB2 ghu_cC3 ghs_dD4 ghr_eE5 github_pat_fF6_gG7)\nsecond line\n' > "$CS_STUB/pr-list.fail"
  GH_TOKEN=ghs_example cs_run
  [ "$status" -eq 0 ]
  contains "$output" "  PR state unavailable: HTTP 401: Bad credentials (tokens [redacted] [redacted] [redacted] [redacted] [redacted] [redacted])"
  local prefix
  for prefix in ghp_ gho_ ghu_ ghs_ ghr_ github_pat_; do lacks "$output$stderr" "$prefix"; done
  lacks "$output$stderr" "second line"
  [ "$(printf '%s\n' "$output" | tail -n 1)" = "Waiting on you: nothing that could be checked (could not check: the run's PRs)." ]
  : > "$CS_STUB/pr-list.fail"
  cs_run
  contains "$output" "  PR state unavailable: no reason given"
}

# ---- what waits on the human ----------------------------------------------

@test "open decisions: only those no decisions file names are counted" {
  happy_fixture
  echo '{"round":2,"open_decisions":[{"question":"A?"},{"question":"B?"},{"question":"C?"}]}' > "$LEAF/work-dir/round-2-result.json"
  echo '[{"question":"A?","kind":"gap","choice":"x"}]' > "$LEAF/work-dir/decisions-asked.json"
  echo '[{"question":"B?","choice":"y","evidence":"e","how_to_overrule":"h"}]' > "$LEAF/work-dir/decisions-taken.json"
  cs_run
  [ "$(printf '%s\n' "$output" | tail -n 1)" = "Waiting on you: 1 open decision on #3549 round 2." ]
}

@test "clean stop and approval are both named, in that order, separated by '; '" {
  happy_fixture
  echo '{"schema":"clean-stop/v1"}' > "$LEAF/clean-stop.json"
  echo '[{"number":3580,"closingIssuesReferences":[{"number":3549}],"reviewDecision":"REVIEW_REQUIRED"}]' > "$CS_STUB/pr-list.json"
  echo '[{"name":"bats","state":"SUCCESS","bucket":"pass"}]' > "$CS_STUB/checks-3580.json"
  cs_run
  [ "$(printf '%s\n' "$output" | tail -n 1)" = "Waiting on you: a clean stop on #3549; approval of PR #3580." ]
}

@test "nothing waiting prints exactly Waiting on you: nothing." {
  happy_fixture
  cs_run
  [ "$(printf '%s\n' "$output" | tail -n 1)" = "Waiting on you: nothing." ]
  [ "$(printf '%s\n' "$output" | grep -c '^Waiting on you:')" -eq 1 ]
}

# ---- reads only ------------------------------------------------------------

@test "the durable base is byte-identical after a run and every gh call is a read" {
  happy_fixture
  echo '[{"number":3581,"closingIssuesReferences":[{"number":3549}],"reviewDecision":"REVIEW_REQUIRED"}]' > "$CS_STUB/pr-list.json"
  local before after
  before="$(cs_tree_sum "$CS_HOME"; cs_tree_sum "$GATE"; cs_tree_sum "$CS_REPO")"
  cs_run
  [ "$status" -eq 0 ]
  after="$(cs_tree_sum "$CS_HOME"; cs_tree_sum "$GATE"; cs_tree_sum "$CS_REPO")"
  [ "$before" = "$after" ]
  [ -s "$CS_STUB/calls.log" ]
  run grep -cvE '^(api graphql -f query=query|issue view |pr list |pr checks )' "$CS_STUB/calls.log"
  [ "$output" = "0" ]
  lacks "$(cat "$CS_STUB/calls.log")" "mutation"
}

@test "normal output names no work-dir file" {
  happy_fixture
  echo '{"schema":"clean-stop/v1"}' > "$LEAF/clean-stop.json"
  cs_run
  [ "$status" -eq 0 ]
  lacks "$output" "round-"
  lacks "$output" "handoff-"
  lacks "$output" "outcome-"
  lacks "$output" ".json"
  lacks "$output" "$CS_HOME"
}

@test "another repo's base is never read: only the invoking repo's slug" {
  mkdir -p "$CS_HOME/.claude/resolve-issue/timo-jakob-timos-claude-code-plugins/3550"
  jq -n '{schema: "chain-queue/v1", named: 3550, entries: [{issue: 3550, kind: "named", state: "queued"}]}' \
    > "$CS_HOME/.claude/resolve-issue/timo-jakob-timos-claude-code-plugins/3550/chain-queue.json"
  cs_run
  [ "$status" -eq 0 ]
  [ "$output" = "No chain run in progress for acme/widget." ]
}

# ---- errors ----------------------------------------------------------------

@test "a corrupt chain queue exits 3 naming its absolute path" {
  mkdir -p "$CS_SLUG_DIR/3550"
  printf '{"schema":"chain-queue/v1","named":3550,"entries":[{"issue":' > "$CS_SLUG_DIR/3550/chain-queue.json"
  cs_run
  [ "$status" -eq 3 ]
  [ -z "$output" ]
  starts_with "$stderr" "chain-status: cannot read $CS_SLUG_DIR/3550/chain-queue.json: "
}

@test "a corrupt leaf run file exits 3 naming its absolute path" {
  local f
  for f in status.json checkpoint.json work-dir/round-2-launch.json work-dir/round-2-result.json \
           work-dir/handoff-2-fix.json work-dir/outcome-2-panel.json \
           work-dir/decisions-asked.json work-dir/decisions-taken.json; do
    happy_fixture
    echo '{oops' > "$LEAF/$f"
    cs_run
    [ "$status" -eq 3 ]
    [ -z "$output" ]
    starts_with "$stderr" "chain-status: cannot read $LEAF/$f: "
    rm "$LEAF/$f"
  done
  happy_fixture
  : > "$LEAF/status.json"
  cs_run
  [ "$status" -eq 3 ]
  [ "$stderr" = "chain-status: cannot read $LEAF/status.json: empty file" ]
}

@test "a corrupt heartbeat exits 3" {
  happy_fixture
  echo 'nope' > "$GATE/heartbeat-gate.json"
  cs_run
  [ "$status" -eq 3 ]
  contains "$stderr" "heartbeat-gate.json"
}

@test "usage: a non-numeric, a zero-led or an extra argument exits 2 with nothing on stdout" {
  local a
  for a in abc 0 012 --help; do
    cs_run "$a"
    [ "$status" -eq 2 ]
    [ -z "$output" ]
    contains "$stderr" "usage: chain-status.zsh [N]"
  done
  cs_run 3549 3550
  [ "$status" -eq 2 ]
  [ -z "$output" ]
}

@test "a missing gh exits 1" {
  run --separate-stderr bash -c 'cd "$CS_REPO" && HOME="$CS_HOME" GH_BIN=/nonexistent/gh exec zsh "$CS"'
  [ "$status" -eq 1 ]
  contains "$stderr" "gh not found"
}

@test "a missing jq exits 1" {
  mkdir -p "$BATS_TEST_TMPDIR/nojq"
  local t
  for t in git dirname basename; do ln -sf "$(command -v "$t")" "$BATS_TEST_TMPDIR/nojq/$t"; done
  run --separate-stderr bash -c 'cd "$CS_REPO" && HOME="$CS_HOME" GH_BIN="$CS_STUB/gh" PATH="$1" exec '"$(command -v zsh)"' "$CS"' _ "$BATS_TEST_TMPDIR/nojq"
  [ "$status" -eq 1 ]
  contains "$stderr" "jq not found"
}

@test "a repo slug it cannot derive exits 1: a clone with no origin remote" {
  git -C "$CS_REPO" remote remove origin
  cs_run
  [ "$status" -eq 1 ]
  [ -z "$output" ]
  contains "$stderr" "could not derive the repo slug"
}

@test "a PR with changes requested says so and asks no approval" {
  happy_fixture
  echo '[{"number":3581,"closingIssuesReferences":[{"number":3549}],"reviewDecision":"CHANGES_REQUESTED"}]' > "$CS_STUB/pr-list.json"
  echo '[{"name":"bats","state":"SUCCESS","bucket":"pass"}]' > "$CS_STUB/checks-3581.json"
  cs_run
  contains "$output" "  PR #3581 for #3549: checks green — 1 pass; changes requested"
  [ "$(printf '%s\n' "$output" | tail -n 1)" = "Waiting on you: nothing." ]
}

# ---- the skill that relays it ---------------------------------------------

@test "SKILL.md: a thin conductor over the one script, relaying its report and its exit codes" {
  local skill
  skill="$(cat "${CS%/scripts/*}/SKILL.md")"
  contains "$skill" "name: chain-status"
  contains "$skill" '`scripts/chain-status.zsh` inside'
  contains "$skill" "Never read the run files yourself alongside it, and never change any of them."
  contains "$skill" "A cancelled check is neutral, never a failure."
  contains "$skill" 'the section says `PR state unavailable:` with the'
  contains "$skill" 'stops and approvals that need the user, or `nothing.` It counts only what'
  contains "$skill" 'could be read. When a GitHub read failed, the script says so itself: the'
  contains "$skill" 'line ends `(could not check: …)`, naming what it could not read, and reads'
  contains "$skill" '`nothing that could be checked` in place of `nothing.` Relay it as it is,'
  contains "$skill" 'and tell the user below the code block that what it names was not checked,'
  contains "$skill" 'so the list may be incomplete.'
  contains "$skill" 'A child that is itself an epic reads'
  contains "$skill" '`(an epic)`, with its own children indented below it, at any depth.'
  contains "$skill" '`No chain run in progress for'
  contains "$skill" '`No run recorded for #N.`'
  contains "$skill" "**2** — the argument was not one issue number."
  contains "$skill" "**3** — a run file exists but is not readable JSON."
  contains "$skill" "**1** — jq or gh is missing, or the repository's slug cannot be derived"
}
