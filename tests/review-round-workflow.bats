#!/usr/bin/env bats
#
# review-round.js and round-op.zsh (#3444, epic #3441) — one review round as a
# checked-in workflow script. Three halves:
#
#   - the workflow's branches, driven under node by
#     tests/helpers/review-round-harness.mjs with stubbed agents and no model:
#     converged, awaiting fix, stale findings, a subagent returning nothing or
#     an invalid document, an open decision, and the gate's non-green states.
#     Every case is the fixture's converged round changed by ONE jq edit, so
#     reverting the branch under test reds its case;
#   - round-op.zsh's operations run for real against a scratch work-dir, the
#     contracts' own scripts included;
#   - two rounds run end to end with the harness executing round-op.zsh for
#     their command agents (the gate wait, the result reads, the handoff writes
#     and the loop), so the commands the workflow composes are proven to parse
#     and run.
#
# ANCHOR FORM: file names and quoted tokens only, never `path:line` (#1189).

bats_require_minimum_version 1.5.0

load assertions

setup() {
  # The fixture names resolve-story-loop.zsh; no case runs it, but every suite
  # that names a telemetry-writing script isolates HOME (#1972).
  export HOME="$BATS_TEST_TMPDIR/home"
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  WF="$REPO_ROOT/development/skills/resolve-issue/workflows/review-round.js"
  OP="$REPO_ROOT/development/skills/resolve-issue/workflows/round-op.zsh"
  SCRIPTS="$REPO_ROOT/development/skills/resolve-issue/scripts"
  HARNESS="$REPO_ROOT/tests/helpers/review-round-harness.mjs"
  FIX="$REPO_ROOT/tests/fixtures/review-round-workflow/scenario.json"
  T="$(printf 'a%.0s' {1..40})"
}

# scenario <jq edit> — the fixture with one edit applied, on stdout. `.library`
# holds the responses a case swaps in.
scenario() {
  jq "${1:-.}" "$FIX" > "$BATS_TEST_TMPDIR/scenario.json"
}

# round — run the workflow on $BATS_TEST_TMPDIR/scenario.json into $OUT.
round() {
  OUT="$(node "$HARNESS" "$WF" "$BATS_TEST_TMPDIR/scenario.json")"
  [ "$(jq -r '.error' <<<"$OUT")" = null ] || {
    printf 'workflow error: %s\n' "$(jq -r '.error' <<<"$OUT")" >&2; return 1; }
}

labels() { jq -c '[.calls[].label]' <<<"$OUT"; }
res() { jq -c ".result$1" <<<"$OUT"; }

# --- the fixed file ------------------------------------------------------------

@test "#3444 the workflow script and its op script are tracked files in the development plugin" {
  git -C "$REPO_ROOT" ls-files --error-unmatch \
    development/skills/resolve-issue/workflows/review-round.js \
    development/skills/resolve-issue/workflows/round-op.zsh >/dev/null
  [ -x "$OP" ]
  head -n 1 "$WF" | grep -q '^export const meta = {'
}

@test "#3444 no skill or reference text names the script, so none asks a model to write or change it" {
  # #3493's round hand-off names it, to launch it as checked in, and #3449's
  # SKILL.md §3.5 and workflow-round.md name it as the round both launch paths run;
  # #3452's checkpoint.md and resolve-step.md name round-op.zsh resume-point, to run it
  local hits handoff="$REPO_ROOT/development/skills/resolve-issue/reference/chain-steps/round-handoff.md"
  local skill="$REPO_ROOT/development/skills/resolve-issue/SKILL.md"
  local wr="$REPO_ROOT/development/skills/resolve-issue/reference/review-loop/workflow-round.md"
  local cp="$REPO_ROOT/development/skills/resolve-issue/reference/checkpoint.md"
  local rs="$REPO_ROOT/development/agents/resolve-step.md"
  hits="$(grep -rln -e 'review-round\.js' -e 'round-op\.zsh' \
    "$REPO_ROOT/development/skills" "$REPO_ROOT/development/agents" \
    --include='*.md' | grep -vxF -e "$handoff" -e "$skill" -e "$wr" -e "$cp" -e "$rs" || true)"
  # those two name the script only to run resume-point, never to write it
  run -1 grep -n 'review-round\.js' "$cp" "$rs"
  [ "$(grep -ho 'round-op\.zsh [a-z-]*' "$cp" "$rs" | sort -u)" = 'round-op.zsh resume-point' ]
  [ -z "$hits" ] || { printf 'named in: %s\n' "$hits" >&2; return 1; }
  contains "$(tr '\n' ' ' < "$handoff" | tr -s ' ')" 'The workflow is launched as it is checked in, never written or changed at run time.'
}

@test "#3444 SKILL.md and the round protocol do not reference the workflow in this story" {
  # #3449 made workflow-round.md the round protocol's one shard that names the
  # workflow's path; every other shard and brief still does not.
  local f
  for f in "$REPO_ROOT/development/skills/resolve-issue/SKILL.md" \
           "$REPO_ROOT/development/skills/resolve-issue/reference/review-loop.md" \
           "$REPO_ROOT"/development/skills/resolve-issue/reference/review-loop/*.md \
           "$REPO_ROOT"/development/skills/resolve-issue/reference/review-loop/briefs/*.md; do
    [ "${f##*/}" = workflow-round.md ] && continue
    lacks "$(cat "$f")" 'workflows/'
  done
}

@test "#3444 the script uses no clock or randomness, which the Workflow runtime refuses" {
  lacks "$(cat "$WF")" 'Date.now('
  lacks "$(cat "$WF")" 'Math.random('
  lacks "$(cat "$WF")" 'new Date()'
}

# --- branches, stubbed --------------------------------------------------------

@test "#3444 converged: one round in protocol order, every outcome returned, no fix and no second panel" {
  scenario
  round
  [ "$(labels)" = '["panel-plan","panel-dispatch","reviewer:prose_logic","reviewer:tests","panel","panel-result","gate-wait","gate-read","handoffs","decide","decide-result","risk","risk-result","loop"]' ]
  [ "$(res .clean)" = true ]
  [ "$(res .stopped_at)" = null ]
  [ "$(res .loop.status)" = '"CONVERGED"' ]
  [ "$(res .loop.exit_code)" = 0 ]
  [ "$(res '.outcomes | [.panel.kind, .decide.kind, .risk.kind, .fix]')" = '["panel","decide","risk",null]' ]
  [ "$(jq '[.calls[] | select(.label == "panel")] | length' <<<"$OUT")" = 1 ]
  [ "$(jq -r '[.calls[] | select(.label == "panel" or .label == "decide" or .label == "risk")] | map(.agentType) | join(",")' <<<"$OUT")" \
    = "development:round-panel,development:round-decide,development:round-risk" ]
}

@test "#3444 converged: the loop gets the panel aggregate, the risk file, T and the gate's reported attestation" {
  scenario
  round
  local cmd
  cmd="$(jq -r '.calls[] | select(.label == "loop") | .cmd' <<<"$OUT")"
  contains "$cmd" "'--findings-file' '/wd/findings-round-1.json'"
  contains "$cmd" "'--risk' '/wd/risk-1.json'"
  contains "$cmd" "'--findings-tree' '$T'"
  contains "$cmd" "'--gate-attest' 'selected:$T'"
  contains "$cmd" "'--gate-summary' '/g/gate.json'"
  contains "$cmd" "'/sbd/scripts/resolve-story-loop.zsh' '--repo' '/repo'"
}

@test "#3444 a panel verdict that names a carry-accounting file passes it to the loop" {
  scenario '.stubs["panel-result"][0].stdout.verdict.carry_accounting_file = "/wd/carry-1.json"'
  round
  contains "$(jq -r '.calls[] | select(.label == "loop") | .cmd' <<<"$OUT")" "'--carry-accounting' '/wd/carry-1.json'"
}

@test "#3444 awaiting fix with blockers: the fix pass runs from the loop status, then the round returns" {
  scenario '.stubs.loop = [.library.loop_awaiting_fix]
            | .stubs["fix-handoff"] = [.library.fix_handoff]
            | .stubs.fix = [.library.fix] | .stubs["fix-result"] = [.library.fix_result]'
  round
  [ "$(labels)" = '["panel-plan","panel-dispatch","reviewer:prose_logic","reviewer:tests","panel","panel-result","gate-wait","gate-read","handoffs","decide","decide-result","risk","risk-result","loop","fix-handoff","fix","fix-result"]' ]
  [ "$(res .clean)" = true ]
  [ "$(res .loop.status)" = '"AWAITING_FIX"' ]
  [ "$(res .outcomes.fix.kind)" = '"fix"' ]
  local h
  h="$(jq -r '.calls[] | select(.label == "fix-handoff") | .cmd' <<<"$OUT" | sed -n "s/.*--json '\\(.*\\)'\$/\\1/p")"
  [ "$(jq -c '.[0] | [.kind, .trigger, .changelist, .rule2_mandatory, .acceptance_criteria_file]' <<<"$h")" \
    = '["fix","awaiting-fix","/wd/changelist-1.json",true,"/wd/acceptance-criteria.md"]' ]
}

@test "#3444 awaiting fix with zero blockers and a green suite: no fix pass, the closing sweep is the root's next boundary" {
  scenario '.stubs.loop = [.library.loop_awaiting_fix_zero]'
  round
  lacks "$(labels)" '"fix'
  [ "$(res .loop.status)" = '"AWAITING_FIX"' ]
  [ "$(res .clean)" = true ]
}

@test "#3444 awaiting fix with zero blockers on a red whole suite (#2926) is not clean and stops at red-suite" {
  scenario '.stubs.loop = [.library.loop_awaiting_fix_zero | .stdout.suite_red = true]'
  round
  lacks "$(labels)" '"fix'
  [ "$(res .clean)" = false ]
  [ "$(res .stopped_at)" = '"red-suite"' ]
  [ "$(res .failed_steps)" = '[]' ]
}

@test "#3444 awaiting fix without an integer blocking count is a failed loop step, never a clean round" {
  scenario '.stubs.loop = [.library.loop_awaiting_fix_zero | .stdout.blocking = null]'
  round
  lacks "$(labels)" '"fix'
  [ "$(res .clean)" = false ]
  [ "$(res '.failed_steps[0].step')" = '"loop"' ]
}

@test "#3444 stale findings: the round returns the loop status and runs no fix" {
  scenario '.stubs.loop = [.library.loop_stale]'
  round
  [ "$(labels | jq -r 'last')" = loop ]
  [ "$(res .loop.status)" = '"STALE_FINDINGS"' ]
  [ "$(res .loop.exit_code)" = 2 ]
}

@test "#3444 loop status allow-list: each finished status is clean, ERROR, STALE_FINDINGS and an unknown status stop at loop" {
  # One row per status: <status> <expected clean> <expected stopped_at>.
  # AWAITING_FIX runs on its zero-blocker green arm, so no fix pass is stubbed.
  local row st want_clean want_stop
  for row in \
    'CONVERGED true null' \
    'AWAITING_FIX true null' \
    'BUDGET_EXHAUSTED true null' \
    'ESCALATE_CONFLICT true null' \
    'ESCALATE_NO_CONVERGENCE true null' \
    'ESCALATE_AMBIGUOUS true null' \
    'ERROR false "loop"' \
    'STALE_FINDINGS false "loop"' \
    'NOT_A_LOOP_STATUS false "loop"'; do
    read -r st want_clean want_stop <<<"$row"
    scenario ".stubs.loop = [.library.loop_awaiting_fix_zero | .stdout.status = \"$st\"]"
    round
    [ "$(res .clean)" = "$want_clean" ] || { printf '%s: clean is %s\n' "$st" "$(res .clean)" >&2; return 1; }
    [ "$(res .stopped_at)" = "$want_stop" ] || { printf '%s: stopped_at is %s\n' "$st" "$(res .stopped_at)" >&2; return 1; }
    [ "$(res .failed_steps)" = '[]' ] || { printf '%s: failed_steps %s\n' "$st" "$(res .failed_steps)" >&2; return 1; }
    [ "$(labels | jq -r 'last')" = loop ] || { printf '%s: ran past the loop\n' "$st" >&2; return 1; }
  done
}

@test "#3444 a panel that returns nothing is a failed step: no gate wait, no loop, not clean" {
  scenario '.stubs.panel = [null]'
  round
  [ "$(labels)" = '["panel-plan","panel-dispatch","reviewer:prose_logic","reviewer:tests","panel"]' ]
  [ "$(res .clean)" = false ]
  [ "$(res '.failed_steps[0].step')" = '"panel"' ]
  contains "$(res '.failed_steps[0].reason')" 'returned nothing'
  [ "$(res .gate.state)" = '"unobserved"' ]
  [ "$(res .loop)" = null ]
}

@test "#3444 a decide subagent that returns nothing stops the round before the loop" {
  scenario '.stubs.decide = [""]'
  round
  [ "$(labels | jq -r 'last')" = decide ]
  [ "$(res .clean)" = false ]
  [ "$(res '.failed_steps[0].step')" = '"decide"' ]
  [ "$(res .outcomes.panel.kind)" = '"panel"' ]
}

@test "#3444 a returned text that is no JSON document is a failed step" {
  scenario '.stubs.risk = ["I assessed the blockers."]'
  round
  [ "$(res .clean)" = false ]
  [ "$(res '.failed_steps[0].step')" = '"risk"' ]
  contains "$(res '.failed_steps[0].reason')" 'no JSON document'
  lacks "$(labels)" '"loop"'
}

@test "#3444 a subagent document returned as a JSON string, bare or after prose, is handled like the object" {
  scenario '.stubs.panel = [.stubs.panel[0] | tojson]'
  round
  [ "$(res .clean)" = true ]
  [ "$(res .outcomes.panel.kind)" = '"panel"' ]
  scenario '.stubs.decide = ["Settled every claim.\n\n" + (.stubs.decide[0] | tojson)]'
  round
  [ "$(res .clean)" = true ]
  [ "$(res .outcomes.decide.kind)" = '"decide"' ]
}

@test "#3444 a returned string that holds braces but is not valid JSON is a failed step" {
  scenario '.stubs.panel = ["{\"schema\": \"round-outcome/v1\",}"]'
  round
  [ "$(res .clean)" = false ]
  [ "$(res '.failed_steps[0].step')" = '"panel"' ]
  contains "$(res '.failed_steps[0].reason')" 'no JSON document'
}

@test "#3444 a bad arg is one thrown error naming it, before any agent is dispatched" {
  local edit field
  while IFS='|' read -r field edit; do
    scenario "$edit"
    OUT="$(node "$HARNESS" "$WF" "$BATS_TEST_TMPDIR/scenario.json")"
    contains "$(jq -r '.error' <<<"$OUT")" "bad args.$field:"
    [ "$(jq '.calls | length' <<<"$OUT")" = 0 ]
  done <<'EOF'
round|.args.round = "1"
skill_base_dir|del(.args.skill_base_dir)
work_dir|.args.work_dir = "wd"
status_file|del(.args.status_file)
worktree_root|.args.worktree_root = null
panel_handoff|.args.panel_handoff = "handoff-1-panel.json"
tree_id|.args.tree_id = ""
gate|del(.args.gate)
gate.dir|del(.args.gate.dir)
gate.kind|.args.gate.kind = "full"
loop_argv|.args.loop_argv = []
loop_argv|.args.loop_argv[-1] = "/elsewhere/status.json"
loop_argv|.args.loop_argv[6] = "/other-wd"
gate_wait_calls|.args.gate_wait_calls = 0
gate_wait_s|.args.gate_wait_s = "540"
resume_from|.args.resume_from = "fix"
resume_from|.args.resume_from = 1
resume_from|.args.resume_from = "loop"
EOF
}

@test "#3444 an outcome file round-outcome.zsh rejects is a failed step" {
  scenario '.stubs["panel-result"][0].stdout |= (.outcome = null
            | .outcome_error = "round-outcome: open_decisions[0]: recommendation is not one of the options")'
  round
  [ "$(res .clean)" = false ]
  [ "$(res '.failed_steps[0].step')" = '"panel"' ]
  contains "$(res '.failed_steps[0].reason')" 'recommendation is not one of the options'
  lacks "$(labels)" '"decide"'
}

@test "#3444 a returned document that differs from its validated outcome file is a failed step" {
  scenario '.stubs.decide[0].notices = ["a line the file does not hold"]'
  round
  [ "$(res .clean)" = false ]
  [ "$(res '.failed_steps[0].step')" = '"decide"' ]
  contains "$(res '.failed_steps[0].reason')" 'not its validated outcome file'
}

@test "#3444 an outcome with no verdict is a failed step" {
  scenario '.stubs["risk-result"][0].stdout.outcome |= (.status = "no_verdict" | .verdict_file = null)
            | .stubs.risk[0] |= (.status = "no_verdict" | .verdict_file = null)'
  round
  [ "$(res .clean)" = false ]
  [ "$(res '.failed_steps[0].step')" = '"risk"' ]
  contains "$(res '.failed_steps[0].reason')" 'wrote no verdict'
}

@test "#3444 an open decision on the panel does not stop the round's other items" {
  scenario '.stubs.panel[0].open_decisions = [.library.open_decision]
            | .stubs["panel-result"][0].stdout.outcome.open_decisions = [.library.open_decision]
            | .stubs.loop = [.library.loop_awaiting_fix]
            | .stubs["fix-handoff"] = [.library.fix_handoff]
            | .stubs.fix = [.library.fix] | .stubs["fix-result"] = [.library.fix_result]'
  round
  [ "$(labels | jq -r 'last')" = fix-result ]
  [ "$(res .clean)" = true ]
  [ "$(res '.open_decisions | length')" = 1 ]
  [ "$(res '.open_decisions[0] | [.kind, .id]')" = '["panel","od-1"]' ]
}

@test "#3444 a red gate stops the round at the gate: no decided pass and no loop" {
  scenario '.stubs["gate-read"][0].stdout.exit = 1'
  round
  [ "$(labels)" = '["panel-plan","panel-dispatch","reviewer:prose_logic","reviewer:tests","panel","panel-result","gate-wait","gate-read"]' ]
  [ "$(res .gate.state)" = '"red"' ]
  [ "$(res .stopped_at)" = '"gate"' ]
  [ "$(res .clean)" = false ]
  [ "$(res .outcomes.panel.kind)" = '"panel"' ]
}

@test "#3444 a green gate that reported another tree is drift, never consolidated" {
  scenario '.stubs["gate-read"][0].stdout.summary.tree = "selected:bbbb"'
  round
  [ "$(res .gate.state)" = '"drifted"' ]
  lacks "$(labels)" '"loop"'
}

@test "#3444 a gate that ended on a signal has no verdict" {
  scenario '.stubs["gate-read"][0].stdout.exit = 137'
  round
  [ "$(res .gate.state)" = '"no-verdict"' ]
  lacks "$(labels)" '"loop"'
}

@test "#3444 a compound gate consolidates on green without --gate-attest" {
  scenario '.args.gate.kind = "compound"'
  round
  [ "$(res .gate.state)" = '"green"' ]
  lacks "$(jq -r '.calls[] | select(.label == "loop") | .cmd' <<<"$OUT")" '--gate-attest'
}

@test "#3444 a gate whose group is gone stops the round; a gate still running after every wait stops it too" {
  scenario '.stubs["gate-wait"] = [{"exit_code":0,"stdout":{"state":"gate-gone"}}]'
  round
  [ "$(res .gate.state)" = '"gate-gone"' ]
  [ "$(res .stopped_at)" = '"gate"' ]
  lacks "$(labels)" '"decide"'
  scenario '.stubs["gate-wait"] = [range(3) | {"exit_code":0,"stdout":{"state":"gate-pending"}}]'
  round
  [ "$(jq '[.calls[] | select(.label == "gate-wait")] | length' <<<"$OUT")" = 3 ]
  [ "$(res .gate.state)" = '"gate-pending"' ]
  lacks "$(labels)" '"decide"'
}

@test "#3446 a stalled gate stops the round at the gate, naming the silent leaf and its seconds" {
  scenario '.stubs["gate-wait"] = [{"exit_code":0,"stdout":{"state":"gate-stalled","leaf":"gate","silent_s":1260}}]'
  round
  [ "$(labels)" = '["panel-plan","panel-dispatch","reviewer:prose_logic","reviewer:tests","panel","panel-result","gate-wait"]' ]
  [ "$(res .gate)" = '{"state":"gate-stalled","leaf":"gate","silent_s":1260}' ]
  [ "$(res .stopped_at)" = '"gate"' ]
  [ "$(res .clean)" = false ]
  [ "$(res .failed_steps)" = '[]' ]
}

@test "#3446 a gate-stalled state with no seconds of silence is no state, a failed step" {
  scenario '.stubs["gate-wait"] = [{"exit_code":0,"stdout":{"state":"gate-stalled","leaf":"gate"}}]'
  round
  [ "$(res .gate.state)" = '"unobserved"' ]
  [ "$(res '.failed_steps[0].step')" = '"gate"' ]
}

@test "#3444 a gate wait that reports no state is a failed step, never another wait" {
  scenario '.stubs["gate-wait"] = [{"exit_code":1,"stdout":""}, {"exit_code":0,"stdout":{"state":"gate-done"}}]'
  round
  [ "$(jq '[.calls[] | select(.label == "gate-wait")] | length' <<<"$OUT")" = 1 ]
  [ "$(res .gate.state)" = '"unobserved"' ]
  [ "$(res '.failed_steps[0].step')" = '"gate"' ]
  [ "$(res .clean)" = false ]
  lacks "$(labels)" '"decide"'
}

@test "#3444 a round with no gate waits on nothing and passes the held attestation" {
  scenario ".args.gate = null | .args.held_gate_attest = \"$T\" | del(.stubs[\"gate-wait\"], .stubs[\"gate-read\"])"
  round
  lacks "$(labels)" '"gate-wait"'
  contains "$(jq -r '.calls[] | select(.label == "loop") | .cmd' <<<"$OUT")" "'--gate-attest' '$T'"
}

@test "#3444 the risk pass and the decided pass run only when the round asks for them" {
  scenario '.args.risk = false | .args.decide = false'
  round
  [ "$(labels)" = '["panel-plan","panel-dispatch","reviewer:prose_logic","reviewer:tests","panel","panel-result","gate-wait","gate-read","loop"]' ]
  lacks "$(jq -r '.calls[] | select(.label == "loop") | .cmd' <<<"$OUT")" '--risk'
}

@test "#3444 a loop invocation cut short is re-issued once; a second cut is a failed step" {
  scenario '.stubs.loop = [{"exit_code":0,"stdout":{"state":"loop-gone"}}, .stubs.loop[0]]'
  round
  [ "$(jq '[.calls[] | select(.label == "loop")] | length' <<<"$OUT")" = 2 ]
  [ "$(res .loop.status)" = '"CONVERGED"' ]
  scenario '.stubs.loop[0] as $d | .stubs.loop = [range(2) | $d | .stdout |= (.exit_code = 137 | .status = null)]'
  round
  [ "$(jq '[.calls[] | select(.label == "loop")] | length' <<<"$OUT")" = 2 ]
  [ "$(res .clean)" = false ]
  [ "$(res '.failed_steps[0].step')" = '"loop"' ]
}

@test "#3444 a detached loop still running is waited on with bounded calls, never restarted" {
  scenario '.stubs.loop[0] as $d | .stubs.loop = [{"exit_code":0,"stdout":{"state":"loop-pending"}}]
            | .stubs["loop-wait"] = [{"exit_code":0,"stdout":{"state":"loop-pending"}}, $d]'
  round
  [ "$(labels | jq -c '.[-3:]')" = '["loop","loop-wait","loop-wait"]' ]
  [ "$(res .loop.status)" = '"CONVERGED"' ]
  contains "$(jq -r '.calls[] | select(.label == "loop") | .cmd' <<<"$OUT")" \
    "--run-dir '/wd/loop-1' --max-s 1 --start --"
  lacks "$(jq -r '[.calls[] | select(.label == "loop-wait") | .cmd] | join(" ")' <<<"$OUT")" '--start'
  scenario '.stubs.loop = [{"exit_code":0,"stdout":{"state":"loop-pending"}}]
            | .stubs["loop-wait"] = [range(2) | {"exit_code":0,"stdout":{"state":"loop-pending"}}]'
  round
  [ "$(res '.failed_steps[0].step')" = '"loop"' ]
  contains "$(res '.failed_steps[0].reason')" 'still running after 3 waits'
  [ "$(res '.loop | [.state, .run_dir]')" = '["loop-pending","/wd/loop-1"]' ]
}

@test "#3444 a loop wait that reports no state, or a refused second start, hands the root the run's handle" {
  scenario '.stubs.loop = [{"exit_code":0,"stdout":{"state":"loop-pending"}}]
            | .stubs["loop-wait"] = [{"exit_code":1,"stdout":""}]'
  round
  [ "$(res '.failed_steps[0].step')" = '"loop"' ]
  [ "$(res '.loop | [.state, .run_dir]')" = '["unobserved","/wd/loop-1"]' ]
  scenario '.stubs.loop = [{"exit_code":0,"stdout":{"state":"loop-running"}}]'
  round
  [ "$(jq '[.calls[] | select(.label == "loop")] | length' <<<"$OUT")" = 1 ]
  [ "$(res '.failed_steps[0].step')" = '"loop"' ]
  [ "$(res '.loop | [.state, .run_dir]')" = '["loop-running","/wd/loop-1"]' ]
}

@test "#3444 a loop that writes no status is a failed step carrying its stderr reason, and no fix runs" {
  scenario '.stubs.loop[0].stdout |= (.exit_code = 2 | .status = null | .blocking = null
            | .stderr_reason = "resolve-story-loop: --risk: not a risk file")'
  round
  [ "$(res .clean)" = false ]
  [ "$(res '.failed_steps[0].step')" = '"loop"' ]
  contains "$(res '.failed_steps[0].reason')" 'resolve-story-loop: --risk: not a risk file'
  lacks "$(labels)" '"fix'
}

@test "#3444 a panel verdict that is not ok stops the round at once: no gate wait, the root stops the gate" {
  scenario '.stubs["panel-result"][0].stdout.verdict |= (.outcome = "failed" | .cause = "plan-failed")'
  round
  [ "$(labels)" = '["panel-plan","panel-dispatch","reviewer:prose_logic","reviewer:tests","panel","panel-result"]' ]
  [ "$(res .stopped_at)" = '"panel"' ]
  [ "$(res .gate.state)" = '"unobserved"' ]
  [ "$(res .clean)" = false ]
}

@test "#3444 a decide verdict that is not ok stops the round before the risk pass and the loop" {
  scenario '.stubs["decide-result"][0].stdout.verdict |= (.outcome = "failed" | .cause = "malformed")'
  round
  [ "$(labels | jq -r 'last')" = decide-result ]
  [ "$(res .stopped_at)" = '"decide"' ]
  [ "$(res .clean)" = false ]
}

@test "#3444 a fix verdict that is not ok leaves the round not clean" {
  scenario '.stubs.loop = [.library.loop_awaiting_fix]
            | .stubs["fix-handoff"] = [.library.fix_handoff] | .stubs.fix = [.library.fix]
            | .stubs["fix-result"] = [.library.fix_result | .stdout.verdict.outcome = "failed"]'
  round
  [ "$(res .stopped_at)" = '"fix"' ]
  [ "$(res .clean)" = false ]
}

@test "#3444 an ok fix that changed nothing stops at fix unless it parked every blocker" {
  scenario '.stubs.loop = [.library.loop_awaiting_fix]
            | .stubs["fix-handoff"] = [.library.fix_handoff] | .stubs.fix = [.library.fix]
            | .stubs["fix-result"] = [.library.fix_result | .stdout.verdict |= (.fix_applied = false | .files_changed = 0)]'
  round
  [ "$(res .stopped_at)" = '"fix"' ]
  [ "$(res .clean)" = false ]
  scenario '.stubs.loop = [.library.loop_awaiting_fix]
            | .stubs["fix-handoff"] = [.library.fix_handoff] | .stubs.fix = [.library.fix]
            | .stubs["fix-result"] = [.library.fix_result | .stdout.verdict |= (.fix_applied = false | .files_changed = 0
                | .parked = [{issue: 1, ac_check: "checked"}, {issue: 2, ac_check: "checked"}])]'
  round
  [ "$(res .stopped_at)" = null ]
  [ "$(res .clean)" = true ]
}

@test "#3444 the fix prompt carries the profile's Fix-pass rules; a missing body is a failed step, never a dispatch" {
  scenario '.stubs.loop = [.library.loop_awaiting_fix]
            | .stubs["fix-handoff"] = [.library.fix_handoff]
            | .stubs.fix = [.library.fix] | .stubs["fix-result"] = [.library.fix_result]
            | .args.fix.profile_fix_rules = "Fix-pass rules"
            | .args.fix.profile_fix_rules_body = "Never widen a public signature."'
  round
  contains "$(jq -r '.calls[] | select(.label == "fix") | .prompt' <<<"$OUT")" 'Never widen a public signature.'
  [ "$(res .clean)" = true ]
  scenario '.stubs.loop = [.library.loop_awaiting_fix] | .args.fix.profile_fix_rules = "Fix-pass rules"'
  round
  [ "$(labels | jq -r 'last')" = loop ]
  [ "$(res '.failed_steps[0].step')" = '"fix"' ]
  contains "$(res '.failed_steps[0].reason')" 'body is missing'
}

@test "#3614 the fix handoff carries the rung-1 rule the round after a first reopen, and not the round before" {
  # the boundary reads the rung with post-rung-guidance.zsh, whose guidance is
  # the first line of the launch input's fix.guidance (workflow-round.md)
  local wd="$BATS_TEST_TMPDIR/rung-wd" st="$BATS_TEST_TMPDIR/rung-status.json" g
  mkdir -p "$wd" "$BATS_TEST_TMPDIR/bin"
  printf '%s\n' '#!/usr/bin/env bash' 'exit 0' > "$BATS_TEST_TMPDIR/bin/gh"
  chmod +x "$BATS_TEST_TMPDIR/bin/gh"
  fixg() { jq -r '.calls[] | select(.label == "fix-handoff") | .cmd' <<<"$OUT" | sed -n "s/.*--json '\\(.*\\)'\$/\\1/p" | jq -r '.[0].guidance'; }
  for counts in '[2,0]' '[2,0,1]'; do
    jq -n --argjson s "$counts" '{round_changelists: [ $s | to_entries[] | {round: (.key + 1), blocking: [range(.value) | {title: "B"}]} ]}' > "$st"
    g="$(PATH="$BATS_TEST_TMPDIR/bin:$PATH" zsh "$SCRIPTS/post-rung-guidance.zsh" --status "$st" --work-dir "$wd" --issue 7 | jq -c '.guidance')"
    scenario '.stubs.loop = [.library.loop_awaiting_fix]
              | .stubs["fix-handoff"] = [.library.fix_handoff]
              | .stubs.fix = [.library.fix] | .stubs["fix-result"] = [.library.fix_result]
              | .args.fix.guidance = '"$g"
    round
    if [ "$counts" = '[2,0]' ]; then
      [ "$(fixg)" = null ]
    else
      [ "$(fixg)" = 'Guidance rung 1: fix by deleting or narrowing. Add no new arm, flag, option or normative paragraph. Where a rule is restated in several places, keep one and point to it from the others.' ]
    fi
  done
}

@test "#3615 the fix handoff carries the rung-2 bar and limit the round after rung 2 is reached, and not the round before" {
  local wd="$BATS_TEST_TMPDIR/rung2-wd" st="$BATS_TEST_TMPDIR/rung2-status.json" g
  mkdir -p "$wd" "$BATS_TEST_TMPDIR/bin"
  printf '%s\n' '#!/usr/bin/env bash' 'exit 0' > "$BATS_TEST_TMPDIR/bin/gh"
  chmod +x "$BATS_TEST_TMPDIR/bin/gh"
  # the guidance holds an apostrophe, so read the shell-quoted handoff command whole
  fixc() { jq -r '.calls[] | select(.label == "fix-handoff") | .cmd' <<<"$OUT"; }
  for counts in '[2,0,1]' '[2,0,1,1]'; do
    jq -n --argjson s "$counts" '{round_changelists: [ $s | to_entries[] | {round: (.key + 1), blocking: [range(.value) | {title: "B"}]} ]}' > "$st"
    g="$(PATH="$BATS_TEST_TMPDIR/bin:$PATH" zsh "$SCRIPTS/post-rung-guidance.zsh" --status "$st" --work-dir "$wd" --issue 7 | jq -c '.guidance')"
    scenario '.stubs.loop = [.library.loop_awaiting_fix]
              | .stubs["fix-handoff"] = [.library.fix_handoff]
              | .stubs.fix = [.library.fix] | .stubs["fix-result"] = [.library.fix_result]
              | .args.fix.guidance = '"$g"
    round
    if [ "$counts" = '[2,0,1]' ]; then
      [ -n "$(fixc)" ]
      [ "$(fixc | grep -c 'Guidance rung 2')" -eq 0 ]
    else
      contains "$(fixc)" '\nGuidance rung 2, severity bar: a finding that says a rule'
      contains "$(fixc)" '\nGuidance rung 2, scope limit: a finding that reopens a decision'
    fi
  done
}

# --- the resume point (#3452), stubbed -------------------------------------------

# the fields an uninterrupted round and a resumed one must agree on
same() { jq -c '.result | {clean, stopped_at, loop, verdicts, outcomes, open_decisions}' <<<"$OUT"; }
subagents() { jq -c '[.calls[] | select(.agentType != null) | .label]' <<<"$OUT"; }

@test "#3452 resume_from panel: no panel dispatch, the gate still observed, the rest dispatched, the result an uninterrupted run's" {
  scenario
  round
  local whole; whole="$(same)"
  scenario '.args.resume_from = "panel"'
  round
  [ "$(labels)" = '["panel-result","gate-wait","gate-read","handoffs","decide","decide-result","risk","risk-result","loop"]' ]
  [ "$(subagents)" = '["decide","risk"]' ]
  [ "$(same)" = "$whole" ]
  [ "$(res .gate.state)" = '"green"' ]
  contains "$(jq -r '.calls[] | select(.label == "panel-result") | .cmd' <<<"$OUT")" "step-result --work-dir '/wd' --round 1 --kind panel"
}

@test "#3452 a kept step's open decisions and notices reach the result" {
  scenario '.args.resume_from = "panel" | .stubs["panel-result"][0].stdout.outcome.open_decisions = [.library.open_decision] | .stubs["panel-result"][0].stdout.outcome.notices = ["a kept notice"]'
  round
  [ "$(res '.open_decisions[0] | [.kind, .id]')" = '["panel","od-1"]' ]
  [ "$(res '.notices')" = '["a kept notice"]' ]
}

@test "#3452 resume_from decide and risk: neither is dispatched again nor has its handoff rewritten" {
  scenario '.args.resume_from = "decide" | .stubs.handoffs = [.stubs.handoffs[0] | .stdout.written = ["/wd/handoff-1-risk.json"]]'
  round
  [ "$(subagents)" = '["risk"]' ]
  local h; h="$(jq -r '.calls[] | select(.label == "handoffs") | .cmd' <<<"$OUT" | sed -n "s/.*--json '\\(.*\\)'\$/\\1/p")"
  [ "$(jq -c 'map(.kind)' <<<"$h")" = '["risk"]' ]
  scenario '.args.resume_from = "risk" | del(.stubs.handoffs)'
  round
  [ "$(subagents)" = '[]' ]
  [ "$(labels)" = '["panel-result","gate-wait","gate-read","decide-result","risk-result","loop"]' ]
  [ "$(res .clean)" = true ]
}

@test "#3452 resume_from loop with gate null on an AWAITING_FIX round dispatches only the fix subagent" {
  scenario '.args.resume_from = "loop" | .args.gate = null
            | del(.stubs["gate-wait"], .stubs["gate-read"], .stubs.loop)
            | .stubs["loop-result"] = [.library.loop_awaiting_fix]
            | .stubs["fix-handoff"] = [.library.fix_handoff]
            | .stubs.fix = [.library.fix] | .stubs["fix-result"] = [.library.fix_result]'
  round
  [ "$(subagents)" = '["fix"]' ]
  [ "$(labels)" = '["panel-result","decide-result","risk-result","loop-result","fix-handoff","fix","fix-result"]' ]
  local cmd; cmd="$(jq -r '.calls[] | select(.label == "loop-result") | .cmd' <<<"$OUT")"
  contains "$cmd" "loop --status-file '/wd/status.json' --run-dir '/wd/loop-1'"
  lacks "$cmd" '--start'
  [ "$(res .clean)" = true ]
  [ "$(res .loop.status)" = '"AWAITING_FIX"' ]
}

@test "#3452 no resume point, null or absent, dispatches every step as before" {
  scenario '.args.resume_from = null'
  round
  [ "$(subagents)" = '["panel-plan","reviewer:prose_logic","reviewer:tests","panel","decide","risk"]' ]
  [ "$(labels | jq -r 'first')" = panel-plan ]
}

@test "#3452 a kept result that cannot be read is a failed step, never a dispatch" {
  scenario '.args.resume_from = "decide" | .stubs["decide-result"][0].stdout |= (.outcome = null
            | .outcome_error = "round-outcome: cannot read outcome-1-decide.json")'
  round
  [ "$(subagents)" = '[]' ]
  [ "$(res .clean)" = false ]
  [ "$(res '.failed_steps[0].step')" = '"decide"' ]
  contains "$(res '.failed_steps[0].reason')" 'its kept result could not be read: round-outcome: cannot read'
  lacks "$(labels)" '"loop"'
  scenario '.args.resume_from = "panel" | .stubs["panel-result"][0].stdout.verdict = null
            | .stubs["panel-result"][0].stdout.verdict_error = "round-handoff: missing --file"'
  round
  [ "$(res '.failed_steps[0].step')" = '"panel"' ]
  [ "$(labels)" = '["panel-result"]' ]
  scenario '.args.resume_from = "loop" | .args.gate = null
            | del(.stubs.loop)
            | .stubs["loop-result"] = [{"exit_code":0,"stdout":{"state":"loop-gone"}}]'
  round
  [ "$(res '.failed_steps[0].step')" = '"loop"' ]
  contains "$(res '.failed_steps[0].reason')" 'its kept result could not be read'
  [ "$(jq '[.calls[] | select(.label == "loop" or .label == "loop-result")] | length' <<<"$OUT")" = 1 ]
}

# --- the panel step: plan, dispatch, aggregate (#3536) ----------------------------

# prompt <label> [n] — the prompt of the n-th (0-based) call with that label.
prompt() { jq -r --arg l "$1" --argjson n "${2:-0}" '[.calls[] | select(.label == $l)][$n].prompt' <<<"$OUT"; }

@test "#3536 the panel plans, the workflow dispatches every listed reviewer at once, then the panel aggregates their replies" {
  scenario
  round
  [ "$(res .clean)" = true ]
  # the reviewers are the workflow's own dispatches, each on the agentType its list names
  [ "$(jq -c '[.calls[] | select(.label | startswith("reviewer:")) | .agentType]' <<<"$OUT")" \
    = '["development-claude-plugin:claude-plugin-prose-logic","development-claude-plugin:claude-plugin-test-reviewer"]' ]
  contains "$(prompt reviewer:tests)" 'Read the file /wd/panel-1-1-tests.prompt.md with the Read tool'
  contains "$(jq -r '.calls[] | select(.label == "panel-dispatch") | .cmd' <<<"$OUT")" \
    "panel-dispatch --work-dir '/wd' --round 1 --pass 1"
  # both panel phases are round-panel subagents, and neither is told to dispatch
  [ "$(jq -r '[.calls[] | select(.label == "panel-plan" or .label == "panel") | .agentType] | unique | join(",")' <<<"$OUT")" \
    = development:round-panel ]
  contains "$(prompt panel-plan)" "Run round 1's panel step, its plan phase,"
  contains "$(prompt panel)" "its aggregate phase after dispatch pass 1,"
  contains "$(prompt panel-plan)" 'Your handoff is /wd/handoff-1-panel.json. <skill-base-dir> is /sbd.'
  contains "$(prompt panel)" 'Your handoff is /wd/handoff-1-panel.json. <skill-base-dir> is /sbd.'
  contains "$(prompt decide)" 'Your handoff is /wd/handoff-1-decide.json. <skill-base-dir> is /sbd.'
  contains "$(prompt risk)" 'Your handoff is /wd/handoff-1-risk.json. <skill-base-dir> is /sbd.'
  local p
  for p in "$(prompt panel-plan)" "$(prompt panel)" "$(prompt decide)" "$(prompt risk)"; do
    contains "$p" 'You dispatch no subagent'
    lacks "$p" 'Dispatch every subagent you dispatch'
  done
  # every reply reaches the aggregate phase under its own header
  contains "$(prompt panel)" '=== reviewer prose_logic (development-claude-plugin:claude-plugin-prose-logic), dispatch pass 1 ===
No findings.'
  contains "$(prompt panel)" '=== reviewer tests (development-claude-plugin:claude-plugin-test-reviewer), dispatch pass 1 ===
One finding.'
  lacks "$(prompt panel-plan)" '=== reviewer'
  # one pass is one parallel() over the whole list, never a dispatch per reviewer in turn
  grep -qF 'const got = await parallel(listed.map(r => () => agent(' "$WF"
}

@test "#3536 the fix subagent's prompt names the fix handoff, never another step's" {
  scenario '.args.resume_from = "loop" | .args.gate = null
            | del(.stubs["gate-wait"], .stubs["gate-read"], .stubs.loop)
            | .stubs["loop-result"] = [.library.loop_awaiting_fix]
            | .stubs["fix-handoff"] = [.library.fix_handoff]
            | .stubs.fix = [.library.fix] | .stubs["fix-result"] = [.library.fix_result]'
  round
  [ "$(subagents)" = '["fix"]' ]
  contains "$(prompt fix)" 'Your handoff is /wd/handoff-1-fix.json. <skill-base-dir> is /sbd.'
}

@test "#3536 an object reply reaches the aggregate phase as its JSON, and a blank one marked as returned nothing" {
  scenario '.stubs["reviewer:tests"] = [{"note":"x"}] | .stubs["reviewer:prose_logic"] = ["   "]'
  round
  contains "$(prompt panel)" '=== reviewer tests (development-claude-plugin:claude-plugin-test-reviewer), dispatch pass 1 ===
{"note":"x"}'
  contains "$(prompt panel)" '=== reviewer prose_logic (development-claude-plugin:claude-plugin-prose-logic), dispatch pass 1 ===
(returned nothing)'
}

@test "#3536 a reviewer that returns nothing reaches the aggregate phase marked so, and the round is not dispatched again" {
  scenario '.stubs["reviewer:tests"] = [null]'
  round
  contains "$(prompt panel)" '=== reviewer tests (development-claude-plugin:claude-plugin-test-reviewer), dispatch pass 1 ===
(returned nothing)'
  contains "$(prompt panel)" '=== reviewer prose_logic (development-claude-plugin:claude-plugin-prose-logic), dispatch pass 1 ===
No findings.'
  [ "$(jq '[.calls[] | select(.label == "panel")] | length' <<<"$OUT")" = 1 ]
  [ "$(jq '[.calls[] | select(.label == "panel-dispatch")] | length' <<<"$OUT")" = 1 ]
}

@test "#3536 a carry re-dispatch is the aggregate's one pass-2 request: the workflow dispatches it, then aggregates every reply" {
  scenario '.stubs.panel = [.library.carry_request] + .stubs.panel
            | .stubs["panel-dispatch"] += [.library.carry_dispatch]
            | .stubs["reviewer:tests"] += ["Second reply.\n\n```json\n[]\n```"]'
  round
  [ "$(labels | jq -c '.[:9]')" \
    = '["panel-plan","panel-dispatch","reviewer:prose_logic","reviewer:tests","panel","panel-dispatch","reviewer:tests","panel","panel-result"]' ]
  [ "$(res .clean)" = true ]
  contains "$(jq -r '[.calls[] | select(.label == "panel-dispatch")][1].cmd' <<<"$OUT")" '--round 1 --pass 2'
  local agg2; agg2="$(prompt panel 1)"
  contains "$agg2" 'its aggregate phase after dispatch pass 2,'
  contains "$agg2" '=== reviewer tests (development-claude-plugin:claude-plugin-test-reviewer), dispatch pass 1 ===
One finding.'
  contains "$agg2" '=== reviewer tests (development-claude-plugin:claude-plugin-test-reviewer), dispatch pass 2 ===
Second reply.'
}

@test "#3536 a third dispatch pass is refused: the carry re-dispatch runs at most once per round" {
  scenario '.stubs.panel = [.library.carry_request, (.library.carry_request | .pass = 3)] + .stubs.panel
            | .stubs["panel-dispatch"] += [.library.carry_dispatch]
            | .stubs["reviewer:tests"] += ["Second reply."]'
  round
  [ "$(res .clean)" = false ]
  [ "$(res '.failed_steps[0].step')" = '"panel"' ]
  contains "$(res '.failed_steps[0].reason')" 'the carry re-dispatch and the fallback panel each run at most once'
  [ "$(jq '[.calls[] | select(.label == "panel-dispatch")] | length' <<<"$OUT")" = 2 ]
  [ "$(labels | jq -r 'last')" = panel ]
}

@test "#3536 a fallback engagement is dispatched in the plan's own pass, beside the topic panel, with no pass of its own" {
  scenario '.stubs["panel-dispatch"] = [.library.fallback_dispatch]
            | del(.stubs["reviewer:prose_logic"], .stubs["reviewer:tests"])
            | .stubs["reviewer:fallback:script_quality"] = ["Fallback reply."]
            | .stubs["reviewer:resilience"] = ["Topic reply."]'
  round
  [ "$(res .clean)" = true ]
  [ "$(labels | jq -c '.[:5]')" \
    = '["panel-plan","panel-dispatch","reviewer:fallback:script_quality","reviewer:resilience","panel"]' ]
  [ "$(jq -c '[.calls[] | select(.label | startswith("reviewer:")) | .agentType]' <<<"$OUT")" \
    = '["development-claude-plugin:claude-plugin-script-reviewer","development-go:go-resilience-reviewer"]' ]
  [ "$(jq '[.calls[] | select(.label == "panel-dispatch")] | length' <<<"$OUT")" = 1 ]
  contains "$(prompt panel)" '=== reviewer fallback:script_quality (development-claude-plugin:claude-plugin-script-reviewer), dispatch pass 1 ===
Fallback reply.'
}

@test "#3536 a plan that ends the panel step itself returns its outcome: no reviewer and no aggregate is dispatched" {
  scenario '.stubs["panel-plan"] = .stubs.panel | del(.stubs.panel, .stubs["panel-dispatch"], .stubs["reviewer:prose_logic"], .stubs["reviewer:tests"])'
  round
  [ "$(labels | jq -c '.[:2]')" = '["panel-plan","panel-result"]' ]
  [ "$(res .clean)" = true ]
  [ "$(res .outcomes.panel.kind)" = '"panel"' ]
}

@test "#3536 a reviewer list round-op refuses is a failed panel step: no reviewer and no aggregate is dispatched" {
  scenario '.stubs["panel-dispatch"] = [{exit_code: 0, stdout: {dispatch: null, error: "no reviewer list at /wd/panel-dispatch-1-1.json"}}]'
  round
  [ "$(labels)" = '["panel-plan","panel-dispatch"]' ]
  [ "$(res .clean)" = false ]
  [ "$(res '.failed_steps[0].step')" = '"panel"' ]
  contains "$(res '.failed_steps[0].reason')" "dispatch pass 1's reviewer list could not be read: no reviewer list at"
  [ "$(res .gate.state)" = '"unobserved"' ]
  # stdout that is not JSON, then a non-zero exit that printed nothing
  local stub
  for stub in '{exit_code: 0, stdout: "garbage"}' '{exit_code: 2, stdout: ""}'; do
    scenario ".stubs[\"panel-dispatch\"] = [$stub]"
    round
    [ "$(labels)" = '["panel-plan","panel-dispatch"]' ]
    [ "$(res '.failed_steps[0].step')" = '"panel"' ]
    contains "$(res '.failed_steps[0].reason')" "dispatch pass 1's reviewer list could not be read: helper reported exit"
  done
}

@test "#3536 no round agent review-round.js starts with agentType declares the Agent tool" {
  local kinds n f tools parts names=()
  kinds="$(sed -n "s/^const KINDS = \[\(.*\)\]$/\1/p" "$WF" | tr -d "' ")"
  IFS=, read -r -a parts <<<"$kinds"
  [ "${#parts[@]}" -eq 4 ]
  # the template agentType names development:round-<kind>, one per KINDS entry
  grep -qF 'agentType: `development:round-${kind}`' "$WF"
  for n in "${parts[@]}"; do names+=("round-$n"); done
  # every literal agentType too
  while IFS= read -r n; do names+=("${n#development:}"); done \
    < <(grep -o "agentType: 'development:[a-z-]*'" "$WF" | sed "s/^agentType: '//; s/'$//")
  [ "${#names[@]}" -ge 5 ]
  for n in "${names[@]}"; do
    f="$REPO_ROOT/development/agents/$n.md"
    [ -f "$f" ] || { printf 'no agent file for %s\n' "$n" >&2; return 1; }
    tools="$(sed -n 's/^tools: //p' "$f")"
    [ -n "$tools" ] || { printf '%s declares no tools line\n' "$n" >&2; return 1; }
    case ", $tools," in
      *', Agent,'*) printf '%s declares the Agent tool: %s\n' "$n" "$tools" >&2; return 1 ;;
    esac
  done
}

# --- round-op.zsh, for real -----------------------------------------------------

@test "#3444 round-op gate-wait: done, gone (no pgid), and pending while the group lives" {
  local g="$BATS_TEST_TMPDIR/g"; mkdir -p "$g"
  : > "$g/gate.done"
  [ "$("$OP" gate-wait --gate-dir "$g" --max-s 0)" = '{"state":"gate-done"}' ]
  rm "$g/gate.done"
  [ "$("$OP" gate-wait --gate-dir "$g" --max-s 0)" = '{"state":"gate-gone"}' ]
  ps -o pgid= -p $$ | tr -d ' ' > "$g/gate.pgid"
  "$SCRIPTS/round-heartbeat.zsh" write --dir "$g" --leaf gate
  [ "$("$OP" gate-wait --gate-dir "$g" --max-s 0)" = '{"state":"gate-pending"}' ]
}

@test "#3446 round-op gate-wait: a heartbeat silent past its threshold is gate-stalled, its seconds named" {
  local g="$BATS_TEST_TMPDIR/g"; mkdir -p "$g"
  ps -o pgid= -p $$ | tr -d ' ' > "$g/gate.pgid"
  jq -cn --argjson ts "$(( $(date +%s) - 5000 ))" '{leaf: "gate", ts: $ts, finished: false}' > "$g/heartbeat-gate.json"
  out="$("$OP" gate-wait --gate-dir "$g" --max-s 0)"
  [ "$(jq -c '[.state, .leaf]' <<<"$out")" = '["gate-stalled","gate"]' ]
  [ "$(jq '.silent_s >= 5000 and .silent_s < 5100' <<<"$out")" = true ]
  # a live group with no heartbeat at all is measured from gate.pgid: pending
  # while that is fresh, stalled once its age passes the threshold
  rm "$g/heartbeat-gate.json"
  [ "$("$OP" gate-wait --gate-dir "$g" --max-s 0)" = '{"state":"gate-pending"}' ]
  perl -e 'my $t = time - 5000; utime($t, $t, shift) or die' "$g/gate.pgid"
  out="$("$OP" gate-wait --gate-dir "$g" --max-s 0)"
  [ "$(jq -r '.state' <<<"$out")" = gate-stalled ]
  [ "$(jq '.silent_s >= 5000 and .silent_s < 5100' <<<"$out")" = true ]
  # a finished mark is never a stall, and gate.done still wins
  "$SCRIPTS/round-heartbeat.zsh" write --dir "$g" --leaf gate --finished
  [ "$("$OP" gate-wait --gate-dir "$g" --max-s 0)" = '{"state":"gate-pending"}' ]
  rm "$g/heartbeat-gate.json"; : > "$g/gate.done"
  [ "$("$OP" gate-wait --gate-dir "$g" --max-s 0)" = '{"state":"gate-done"}' ]
}

@test "#3444 round-op usage errors exit 2" {
  run -2 "$OP" gate-wait
  run -2 "$OP" step-result --work-dir /x --round 0 --kind panel
  run -2 "$OP" write-handoffs --work-dir /x --json '{}'
  run -2 "$OP" loop --status-file /x
  run -2 "$OP" loop --status-file /x --run-dir /y --start
  run -2 "$OP" gate-read
  run -2 "$OP" frobnicate
  run -2 "$OP" gate-wait --gate-dir
  run -2 "$OP" gate-wait --gate-dir /x --max-s soon
  run -2 "$OP" gate-wait --gate-dir /x --colour red
  run -2 "$OP" write-handoffs --work-dir /x
  run -2 "$OP"
  run -0 "$OP" --help
  run -0 "$OP" gate-wait --help
}

# A real work-dir with a panel verdict and outcome written through the
# contracts' own doors.
real_wd() {
  WD="$BATS_TEST_TMPDIR/wd"; mkdir -p "$WD"; WD="$(cd "$WD" && pwd -P)"
  jq -n --arg w "$WD" '{schema:"round-verdict/v1",kind:"panel",round:1,outcome:"ok",cause:null,
    aggregate_findings_file:($w+"/findings-round-1.json"),carry_accounting_file:null,
    carry_lines_file:null,findings_count:0}' | "$SCRIPTS/round-handoff.zsh" write-verdict --work-dir "$WD" >/dev/null
  jq -n --arg w "$WD" '{schema:"round-outcome/v1",round:1,kind:"panel",status:"verdict_written",
    verdict_file:($w+"/verdict-1-panel.json"),open_decisions:[],notices:[]}' \
    | "$SCRIPTS/round-outcome.zsh" write --work-dir "$WD" >/dev/null
}

@test "#3444 round-op step-result validates the outcome file and reads its verdict" {
  real_wd
  out="$("$OP" step-result --work-dir "$WD" --round 1 --kind panel)"
  [ "$(jq -c '[.outcome.kind, .outcome_error, .verdict.outcome, .verdict_error]' <<<"$out")" \
    = '["panel",null,"ok",null]' ]
  jq '.notices = ["two\nlines"]' "$WD/outcome-1-panel.json" > "$WD/o" && mv "$WD/o" "$WD/outcome-1-panel.json"
  out="$("$OP" step-result --work-dir "$WD" --round 1 --kind panel)"
  [ "$(jq -c '.outcome' <<<"$out")" = null ]
  contains "$(jq -r '.outcome_error' <<<"$out")" 'round-outcome:'
}

@test "#3444 round-op gate-read reads the exit and the summary, each null when missing" {
  local g="$BATS_TEST_TMPDIR/g"; mkdir -p "$g"
  echo 0 > "$g/gate.exit"
  printf '{"scope":"full","tree":"%s"}\n' "$T" > "$g/gate.json"
  out="$("$OP" gate-read --gate-dir "$g")"
  [ "$(jq -c '[.exit, .summary_file, .summary.tree]' <<<"$out")" \
    = "[0,\"$(cd "$g" && pwd -P)/gate.json\",\"$T\"]" ]
  rm "$g/gate.exit" "$g/gate.json"
  [ "$("$OP" gate-read --gate-dir "$g")" = '{"exit":null,"summary_file":null,"summary":null}' ]
}

@test "#3444 round-op write-handoffs clears the earlier dispatch's files and stops at the first rejection" {
  real_wd
  : > "$WD/decided-1.log"; echo old > "$WD/decides-ran-1.txt"; echo stale > "$WD/verdict-1-decide.json"
  local h
  h="$(jq -cn --arg w "$WD" '[{schema:"round-handoff/v1",kind:"decide",round:1,tree_id:"t",work_dir:$w,
    status_file:($w+"/status.json"),worktree_root:"/repo",aggregate_findings_file:($w+"/findings-round-1.json"),
    retired_file:($w+"/decides-retired.txt")}, {kind:"risk",round:1}]')"
  out="$("$OP" write-handoffs --work-dir "$WD" --json "$h")"
  [ "$(jq -c '.written' <<<"$out")" = "[\"$WD/handoff-1-decide.json\"]" ]
  contains "$(jq -r '.error' <<<"$out")" 'round-handoff:'
  [ ! -e "$WD/verdict-1-decide.json" ]
  [ ! -s "$WD/decides-ran-1.txt" ]
  [ ! -e "$WD/handoff-1-risk.json" ]
}

# rp_step KIND [TREE] — round 3's KIND step finished in a real work-dir: its
# handoff (for TREE, default $T), ok verdict and outcome, each written through
# the contracts' own doors.
rp_step() {
  local k="$1" tree="${2:-$T}" own verdict
  case "$k" in
    panel) own='{mode:"round",delta_base:null,carried_finding_ids:[],carry_entries:[],base:"main"}'
           verdict='{aggregate_findings_file:($w+"/findings-round-3.json"),carry_accounting_file:null,carry_lines_file:null,findings_count:1}' ;;
    decide) own='{aggregate_findings_file:($w+"/findings-round-3.json"),retired_file:($w+"/decides-retired.txt")}'
            verdict='{decided_red:0,decided_green:1,malformed:0,ran_commands_file:($w+"/decides-ran-3.txt")}' ;;
    risk) own='{aggregate_findings_file:($w+"/findings-round-3.json")}'
          verdict='{risk_file:($w+"/risk-3.json"),assessed_count:1}' ;;
  esac
  jq -n --arg w "$WD" --arg k "$k" --arg t "$tree" "{schema:\"round-handoff/v1\",kind:\$k,round:3,tree_id:\$t,
    work_dir:\$w,status_file:(\$w+\"/status.json\"),worktree_root:\"/repo\"} + $own" \
    | "$SCRIPTS/round-handoff.zsh" write-handoff --work-dir "$WD" >/dev/null
  jq -n --arg w "$WD" --arg k "$k" "{schema:\"round-verdict/v1\",kind:\$k,round:3,outcome:\"ok\",cause:null} + $verdict" \
    | "$SCRIPTS/round-handoff.zsh" write-verdict --work-dir "$WD" >/dev/null
  jq -n --arg w "$WD" --arg k "$k" '{schema:"round-outcome/v1",round:3,kind:$k,status:"verdict_written",
    verdict_file:($w+"/verdict-3-"+$k+".json"),open_decisions:[],notices:[]}' \
    | "$SCRIPTS/round-outcome.zsh" write --work-dir "$WD" >/dev/null
}
rp_wd() { WD="$BATS_TEST_TMPDIR/rp"; mkdir -p "$WD"; WD="$(cd "$WD" && pwd -P)"; }
# rp_loop BLOCKING [ROUND] — round 3's detached loop finished on AWAITING_FIX
rp_loop() {
  mkdir -p "$WD/loop-3"; : > "$WD/loop-3/loop.done"
  jq -n --argjson b "$1" --argjson r "${2:-3}" '{status:"AWAITING_FIX",rounds:$r,final_changelist:{summary:{blocking:$b}}}' \
    > "$WD/status.json"
}
rp() { "$OP" resume-point --work-dir "$WD" --round 3 --status-file "$WD/status.json" --tree "$T"; }

# dispatch_list <pass> [jq edit] — a panel-dispatch/v1 list for round 1 in $WD,
# its one prompt file written.
dispatch_list() {
  printf 'Review scope: x\n' > "$WD/panel-1-$1-tests.prompt.md"
  jq -n --arg w "$WD" --argjson p "$1" '{schema:"panel-dispatch/v1",round:1,pass:$p,reviewers:[
      {id:"tests",agent_type:"development-claude-plugin:claude-plugin-test-reviewer",
       prompt_file:($w+"/panel-1-\($p)-tests.prompt.md"),dimension:"tests"}]}' \
    | jq "${2:-.}" > "$WD/panel-dispatch-1-$1.json"
}

@test "#3536 round-op panel-dispatch prints a checked reviewer list, and an error for any list it refuses" {
  WD="$BATS_TEST_TMPDIR/wd"; mkdir -p "$WD"; WD="$(cd "$WD" && pwd -P)"
  local out
  dispatch_list 1
  out="$("$OP" panel-dispatch --work-dir "$WD" --round 1 --pass 1)"
  [ "$(jq -c '[.dispatch.reviewers[].id, .dispatch.pass, .error]' <<<"$out")" = '["tests",1,null]' ]
  dispatch_list 2
  out="$("$OP" panel-dispatch --work-dir "$WD" --round 1 --pass 2)"
  [ "$(jq -c '[.dispatch.pass, .error]' <<<"$out")" = '[2,null]' ]
  rm -f "$WD/panel-dispatch-1-2.json"
  # each refusal is one edit away from the list above
  local edit why
  while IFS='|' read -r edit why; do
    dispatch_list 1 "$edit"
    out="$("$OP" panel-dispatch --work-dir "$WD" --round 1 --pass 1)"
    [ "$(jq -c '.dispatch' <<<"$out")" = null ] || { printf 'accepted: %s\n' "$edit" >&2; return 1; }
    contains "$(jq -r '.error' <<<"$out")" "$why"
  done <<'CASES'
.pass = 2|is not a panel-dispatch/v1 list for round 1, pass 1
.schema = "panel-dispatch/v2"|is not a panel-dispatch/v1 list
.reviewers = []|is not a panel-dispatch/v1 list
.reviewers += .reviewers|is not a panel-dispatch/v1 list
.reviewers[0].id = "Tests"|is not a panel-dispatch/v1 list
.reviewers[0].agent_type = "two words"|is not a panel-dispatch/v1 list
.reviewers[0].prompt_file = "panel-1-1-tests.prompt.md"|is not a panel-dispatch/v1 list
.reviewers[0].extra = 1|is not a panel-dispatch/v1 list
.reviewers[0].dimension = ""|is not a panel-dispatch/v1 list
.extra = 1|is not a panel-dispatch/v1 list
.reviewers[0].prompt_file = "/etc/hosts"|is not inside the work-dir
.reviewers[0].prompt_file += ".gone"|is missing or empty
CASES
  dispatch_list 1
  : > "$WD/panel-1-1-tests.prompt.md"
  contains "$("$OP" panel-dispatch --work-dir "$WD" --round 1 --pass 1)" 'is missing or empty'
  # no list for the pass, or one that is not JSON
  contains "$("$OP" panel-dispatch --work-dir "$WD" --round 1 --pass 2)" '"error":"no reviewer list at '
  printf 'not json' > "$WD/panel-dispatch-1-1.json"
  contains "$("$OP" panel-dispatch --work-dir "$WD" --round 1 --pass 1)" 'is not JSON'
  # usage
  run -2 "$OP" panel-dispatch --work-dir "$WD" --round 1
  run -2 "$OP" panel-dispatch --work-dir "$WD" --round 0 --pass 1
  run -2 "$OP" panel-dispatch --round 1 --pass 1
}

@test "#3452 round-op resume-point: null with no finished step; panel, decide, risk and loop as each is the last finished" {
  rp_wd
  [ "$(rp)" = '{"resume_from":null}' ]
  rp_step panel
  [ "$(rp)" = '{"resume_from":"panel"}' ]
  rp_step decide
  [ "$(rp)" = '{"resume_from":"decide"}' ]
  rp_step risk
  [ "$(rp)" = '{"resume_from":"risk"}' ]
  rp_loop 2
  [ "$(rp)" = '{"resume_from":"loop"}' ]
}

@test "#3452 round-op resume-point: the loop counts only with loop.done, AWAITING_FIX, blocking > 0 and its own round" {
  rp_wd; rp_step panel; rp_step decide; rp_step risk
  rp_loop 0
  [ "$(rp)" = '{"resume_from":"risk"}' ]
  rp_loop 2 2
  [ "$(rp)" = '{"resume_from":"risk"}' ]
  rp_loop 2; jq '.status = "STALE_FINDINGS"' "$WD/status.json" > "$WD/s" && mv "$WD/s" "$WD/status.json"
  [ "$(rp)" = '{"resume_from":"risk"}' ]
  rp_loop 2; rm "$WD/loop-3/loop.done"
  [ "$(rp)" = '{"resume_from":"risk"}' ]
}

@test "#3452 round-op resume-point: a half-written verdict, a verdict not ok and a verdict for another tree do not count" {
  rp_wd; rp_step panel; rp_step decide
  # half-written: the verdict file is cut short
  head -c 20 "$WD/verdict-3-decide.json" > "$WD/v" && mv "$WD/v" "$WD/verdict-3-decide.json"
  [ "$(rp)" = '{"resume_from":"panel"}' ]
  rp_step decide
  jq '.outcome = "failed" | .cause = "wrong-worktree-root"' "$WD/verdict-3-decide.json" > "$WD/v" \
    && mv "$WD/v" "$WD/verdict-3-decide.json"
  [ "$(rp)" = '{"resume_from":"panel"}' ]
  rp_step decide "$(printf 'b%.0s' {1..40})"
  [ "$(rp)" = '{"resume_from":"panel"}' ]
  rp_step panel "$(printf 'b%.0s' {1..40})"
  [ "$(rp)" = '{"resume_from":null}' ]
}

@test "#3452 round-op resume-point: no step after the first unfinished one counts, and a step the round did not run is passed over" {
  rp_wd; rp_step panel; rp_step decide; rp_step risk; rp_loop 2
  rm "$WD/outcome-3-decide.json"
  [ "$(rp)" = '{"resume_from":"panel"}' ]
  # decide off this round: no decide handoff, so it is passed over
  rm "$WD/handoff-3-decide.json" "$WD/verdict-3-decide.json"
  [ "$(rp)" = '{"resume_from":"loop"}' ]
  rm "$WD/handoff-3-risk.json"
  [ "$(rp)" = '{"resume_from":"loop"}' ]
  rm "$WD/outcome-3-panel.json"
  [ "$(rp)" = '{"resume_from":null}' ]
}

@test "#3452 round-op resume-point: usage errors exit 2, and it changes no file" {
  rp_wd; rp_step panel
  run -2 "$OP" resume-point --work-dir "$WD" --round 3 --status-file "$WD/status.json"
  run -2 "$OP" resume-point --work-dir "$WD" --round 0 --status-file "$WD/status.json" --tree "$T"
  run -2 "$OP" resume-point --round 3 --status-file "$WD/status.json" --tree "$T"
  run -2 "$OP" resume-point --work-dir "$WD" --round 3 --tree "$T"
  run -2 "$OP" resume-point --work-dir "$WD" --round 3 --status-file "$WD/status.json" --tree
  # no relaunch counter: round-op has no record or reset
  run -2 "$OP" record --work-dir "$WD" --round 3
  run -2 "$OP" reset --work-dir "$WD" --round 3
  local before; before="$(ls -l "$WD")"
  run -0 "$OP" resume-point --work-dir "$WD" --round 3 --status-file "$WD/status.json" --tree "$T"
  [ "$(ls -l "$WD")" = "$before" ]
}

# A stub loop that writes the status the test names to its --status-file.
stub_loop() {
  STUB="$BATS_TEST_TMPDIR/stub-loop.zsh"
  cat > "$STUB" <<'EOF'
#!/usr/bin/env zsh
sf=""; while (( $# )); do [[ "$1" == --status-file ]] && sf="$2"; shift; done
cat "$STUB_STATUS" > "$sf"
[[ -n "$STUB_ERR" ]] && print -u2 -r -- "$STUB_ERR"
exit "${STUB_EXIT:-0}"
EOF
  chmod +x "$STUB"
}

@test "#3444 round-op loop captures the exit code and projects the status file the loop wrote" {
  stub_loop
  local sf="$BATS_TEST_TMPDIR/status.json" st="$BATS_TEST_TMPDIR/st.json"
  jq -n '{status:"AWAITING_FIX",next_ref:"reference/review-loop/exit-20-awaiting-fix.md",
    final_changelist:{summary:{blocking:2}},
    round_changelists:[{blocking:[{class:"new_defect"}]},
                       {blocking:[{class:"incomplete_propagation"},{class:"under_assertion"}]}]}' > "$st"
  out="$(STUB_STATUS="$st" STUB_EXIT=20 STUB_ERR="last reason" "$OP" loop --status-file "$sf" \
    --run-dir "$BATS_TEST_TMPDIR/run" --max-s 30 --start -- "$STUB" --status-file "$sf")"
  [ "$(jq -c '[.state, .exit_code, .stderr_reason, .status, .blocking, .rule2_mandatory, .status_file, .suite_red]' <<<"$out")" \
    = "[\"loop-done\",20,\"last reason\",\"AWAITING_FIX\",2,true,\"$sf\",false]" ]
  cmp -s "$st" "$sf"
}

@test "#3444 round-op loop marks suite_red from the loop's own #2926 red whole-suite line" {
  local line='resolve-story-loop: --test-cmd red on round '
  # the needle is the loop's own line, so a reworded loop reds this case
  contains "$(cat "$SCRIPTS/resolve-story-loop.zsh")" "print -u2 -- \"$line"
  stub_loop
  local sf="$BATS_TEST_TMPDIR/status.json" st="$BATS_TEST_TMPDIR/st.json"
  jq -n '{status:"AWAITING_FIX",final_changelist:{summary:{blocking:0}}}' > "$st"
  out="$(STUB_STATUS="$st" STUB_EXIT=20 STUB_ERR="${line}3's tree (#2926)" "$OP" loop --status-file "$sf" \
    --run-dir "$BATS_TEST_TMPDIR/run" --max-s 30 --start -- "$STUB" --status-file "$sf")"
  [ "$(jq -c '[.status, .blocking, .suite_red]' <<<"$out")" = '["AWAITING_FIX",0,true]' ]
}

@test "#3444 round-op loop never reports an earlier run's status when this run writes none" {
  local sf="$BATS_TEST_TMPDIR/status.json" quiet="$BATS_TEST_TMPDIR/quiet.zsh"
  jq -n '{status:"AWAITING_FIX",final_changelist:{summary:{blocking:3}}}' > "$sf"
  printf '#!/usr/bin/env zsh\nprint -u2 "resolve-story-loop: usage"\nexit 2\n' > "$quiet"; chmod +x "$quiet"
  out="$("$OP" loop --status-file "$sf" --run-dir "$BATS_TEST_TMPDIR/run" --max-s 30 --start -- "$quiet")"
  [ "$(jq -c '[.state, .exit_code, .status, .blocking, .stderr_reason]' <<<"$out")" \
    = '["loop-done",2,null,null,"resolve-story-loop: usage"]' ]
}

@test "#3444 round-op loop runs detached: pending while its group lives, gone when it dies without loop.done" {
  local sf="$BATS_TEST_TMPDIR/status.json" slow="$BATS_TEST_TMPDIR/slow.zsh" run="$BATS_TEST_TMPDIR/run"
  printf '#!/usr/bin/env zsh\nsleep 30\n' > "$slow"; chmod +x "$slow"
  [ "$("$OP" loop --status-file "$sf" --run-dir "$run" --max-s 0 --start -- "$slow")" = '{"state":"loop-pending"}' ]
  [ "$("$OP" loop --status-file "$sf" --run-dir "$run" --max-s 0)" = '{"state":"loop-pending"}' ]
  # A second start beside the live group is refused and leaves its handle alone.
  local pgid; pgid="$(cat "$run/loop.pgid")"
  [ "$("$OP" loop --status-file "$sf" --run-dir "$run" --max-s 0 --start -- "$slow")" = '{"state":"loop-running"}' ]
  [ "$(cat "$run/loop.pgid")" = "$pgid" ]
  kill -TERM -- "-$pgid"
  # A bounded wait, so a group member not yet reaped is waited out, not raced.
  [ "$("$OP" loop --status-file "$sf" --run-dir "$run" --max-s 20)" = '{"state":"loop-gone"}' ]
}

@test "#3444 round-op loop: rule 2 is advisory below the threshold, on an unstamped round and before two rounds" {
  stub_loop
  local sf="$BATS_TEST_TMPDIR/status.json" st="$BATS_TEST_TMPDIR/st.json"
  rule2() {
    STUB_STATUS="$st" "$OP" loop --status-file "$sf" --run-dir "$BATS_TEST_TMPDIR/run" --max-s 30 \
      --start -- "$STUB" --status-file "$sf" | jq .rule2_mandatory
  }
  jq -n '{status:"AWAITING_FIX",final_changelist:{summary:{blocking:2}},
    round_changelists:[{blocking:[{class:"new_defect"}]},{blocking:[{class:"new_defect"},{class:"under_assertion"}]}]}' > "$st"
  [ "$(rule2)" = false ]
  jq -n '{status:"AWAITING_FIX",round_changelists:[{blocking:[{title:"x"}]},{blocking:[{class:"under_assertion"}]}]}' > "$st"
  [ "$(rule2)" = false ]
  jq -n '{status:"AWAITING_FIX",round_changelists:[{blocking:[{class:"under_assertion"}]}]}' > "$st"
  [ "$(rule2)" = false ]
  jq -n '{status:"AWAITING_FIX",round_changelists:[{blocking:[]},{blocking:[{class:"under_assertion"}]}]}' > "$st"
  [ "$(rule2)" = true ]
}

@test "#3444 round-op loop: rule 2 sums ip and ua, holds at equality, and reads only the last two rounds" {
  stub_loop
  local sf="$BATS_TEST_TMPDIR/status.json" st="$BATS_TEST_TMPDIR/st.json"
  rule2() {
    STUB_STATUS="$st" "$OP" loop --status-file "$sf" --run-dir "$BATS_TEST_TMPDIR/run" --max-s 30 \
      --start -- "$STUB" --status-file "$sf" | jq .rule2_mandatory
  }
  # ip alone and ua alone each equal nd: both terms count, and >= holds at equality.
  jq -n '{status:"AWAITING_FIX",round_changelists:[{blocking:[{class:"incomplete_propagation"}]},{blocking:[{class:"new_defect"}]}]}' > "$st"
  [ "$(rule2)" = true ]
  jq -n '{status:"AWAITING_FIX",round_changelists:[{blocking:[{class:"under_assertion"}]},{blocking:[{class:"new_defect"}]}]}' > "$st"
  [ "$(rule2)" = true ]
  # Three rounds: the first two stay below the threshold, the last two cross it.
  jq -n '{status:"AWAITING_FIX",round_changelists:[{blocking:[{class:"new_defect"},{class:"new_defect"},{class:"new_defect"}]},
    {blocking:[{class:"under_assertion"}]},{blocking:[{class:"incomplete_propagation"}]}]}' > "$st"
  [ "$(rule2)" = true ]
}

# --- end to end: the workflow's own commands, executed --------------------------

@test "#3444 end to end: the handoff and result commands run round-op.zsh for real" {
  real_wd
  local g="$BATS_TEST_TMPDIR/g"; mkdir -p "$g"
  : > "$g/gate.done"; echo 0 > "$g/gate.exit"
  printf '{"scope":"full","tree":"%s"}\n' "$T" > "$g/gate.json"
  # The decide subagent's stub writes nothing, so its outcome file is missing:
  # the round must stop there as a failed step, after the handoffs were written.
  # The panel's reviewer list is read for real (#3536).
  printf 'Review scope: x\n' | tee "$WD/panel-1-1-prose_logic.prompt.md" > "$WD/panel-1-1-tests.prompt.md"
  jq -n --arg w "$WD" '{schema:"panel-dispatch/v1",round:1,pass:1,reviewers:[
      {id:"prose_logic",agent_type:"development-claude-plugin:claude-plugin-prose-logic",
       prompt_file:($w+"/panel-1-1-prose_logic.prompt.md")},
      {id:"tests",agent_type:"development-claude-plugin:claude-plugin-test-reviewer",
       prompt_file:($w+"/panel-1-1-tests.prompt.md")}]}' > "$WD/panel-dispatch-1-1.json"
  jq --arg w "$WD" --arg g "$g" --arg op "$REPO_ROOT/development/skills/resolve-issue" '
    .args.work_dir = $w | .args.status_file = ($w + "/status.json") | .args.skill_base_dir = $op
    | .args.gate.dir = $g | .args.loop_argv = ["/sbd/scripts/resolve-story-loop.zsh"]
    | .stubs.panel = [{schema:"round-outcome/v1",round:1,kind:"panel",status:"verdict_written",
        verdict_file:($w+"/verdict-1-panel.json"),open_decisions:[],notices:[]}]
    | .exec = ["panel-dispatch","panel-result","gate-wait","gate-read","handoffs","decide-result"]
    | .stubs.decide = [{schema:"round-outcome/v1",round:1,kind:"decide",status:"verdict_written",
        verdict_file:($w+"/verdict-1-decide.json"),open_decisions:[],notices:[]}]' \
    "$FIX" > "$BATS_TEST_TMPDIR/scenario.json"
  round
  [ "$(labels)" = '["panel-plan","panel-dispatch","reviewer:prose_logic","reviewer:tests","panel","panel-result","gate-wait","gate-read","handoffs","decide","decide-result"]' ]
  contains "$(jq -r '[.calls[] | select(.label == "reviewer:tests")][0].prompt' <<<"$OUT")" "$WD/panel-1-1-tests.prompt.md"
  [ "$(res .gate.state)" = '"green"' ]
  [ "$(res .gate.attest)" = "\"$T\"" ]
  [ -s "$WD/handoff-1-decide.json" ]
  [ -s "$WD/handoff-1-risk.json" ]
  [ "$(res '.failed_steps[0].step')" = '"decide"' ]
  contains "$(res '.failed_steps[0].reason')" 'round-outcome:'
}

@test "#3444 end to end: the loop command runs the loop and the round returns its status" {
  real_wd
  stub_loop
  local g="$BATS_TEST_TMPDIR/g"; mkdir -p "$g"
  : > "$g/gate.done"; echo 0 > "$g/gate.exit"
  jq -n '{status:"CONVERGED",final_changelist:{summary:{blocking:0}},round_changelists:[]}' > "$BATS_TEST_TMPDIR/st.json"
  export STUB_STATUS="$BATS_TEST_TMPDIR/st.json"
  jq --arg w "$WD" --arg g "$g" --arg op "$REPO_ROOT/development/skills/resolve-issue" --arg stub "$STUB" '
    .args.work_dir = $w | .args.status_file = ($w + "/status.json") | .args.skill_base_dir = $op
    | .args.gate = {dir: $g, kind: "other"} | .args.decide = false | .args.risk = false
    | .args.gate_wait_s = 60
    | .args.loop_argv = [$stub, "--status-file", ($w + "/status.json")]
    | .stubs.panel = [{schema:"round-outcome/v1",round:1,kind:"panel",status:"verdict_written",
        verdict_file:($w+"/verdict-1-panel.json"),open_decisions:[],notices:[]}]
    | .exec = ["panel-result","gate-wait","gate-read","loop"]' \
    "$FIX" > "$BATS_TEST_TMPDIR/scenario.json"
  round
  [ "$(labels)" = '["panel-plan","panel-dispatch","reviewer:prose_logic","reviewer:tests","panel","panel-result","gate-wait","gate-read","loop"]' ]
  [ "$(res .clean)" = true ]
  [ "$(res '.loop | [.exit_code, .status]')" = '[0,"CONVERGED"]' ]
  cmp -s "$STUB_STATUS" "$WD/status.json"
}

# --- the helper's reported exit code decides nothing (#3552) --------------------

# poison — every command-agent stub reports exit 9 beside its unchanged stdout.
POISON='.stubs |= map_values(map(if type == "object" and has("stdout") then .exit_code = 9 else . end))'

@test "#3552 loop shape: a helper reporting the loop document's exit 20 still reaches the fix step" {
  scenario '.stubs.loop = [.library.loop_awaiting_fix | .exit_code = 20]
            | .stubs["fix-handoff"] = [.library.fix_handoff]
            | .stubs.fix = [.library.fix] | .stubs["fix-result"] = [.library.fix_result]'
  round
  [ "$(res .failed_steps)" = '[]' ]
  [ "$(labels | jq -c '.[-4:]')" = '["loop","fix-handoff","fix","fix-result"]' ]
  [ "$(res .loop.status)" = '"AWAITING_FIX"' ]
  [ "$(res .clean)" = true ]
}

@test "#3552 gate-read shape: a helper reporting the record's exit 1 is a red gate, never an unreadable record" {
  scenario '.stubs["gate-read"] = [{exit_code: 1, stdout: "{\"exit\":1,\"summary_file\":null,\"summary\":null}"}]'
  round
  [ "$(res .gate.state)" = '"red"' ]
  [ "$(res .stopped_at)" = '"gate"' ]
  [ "$(res .failed_steps)" = '[]' ]
  lacks "$OUT" "could not read the gate's record"
}

@test "#3552 every op: a non-zero reported exit beside a valid document fails no step and changes no result" {
  local base edit
  # gate-wait, gate-read, panel-dispatch, panel/decide/risk/fix-result, handoffs,
  # fix-handoff, loop and loop-wait
  edit='.stubs.loop = [{"exit_code":0,"stdout":{"state":"loop-pending"}}]
        | .stubs["loop-wait"] = [.library.loop_awaiting_fix]
        | .stubs["fix-handoff"] = [.library.fix_handoff]
        | .stubs.fix = [.library.fix] | .stubs["fix-result"] = [.library.fix_result]'
  scenario "$edit"
  round
  base="$(res)"
  [ "$(res .failed_steps)" = '[]' ]
  scenario "$edit | $POISON"
  round
  [ "$(labels)" = '["panel-plan","panel-dispatch","reviewer:prose_logic","reviewer:tests","panel","panel-result","gate-wait","gate-read","handoffs","decide","decide-result","risk","risk-result","loop","loop-wait","fix-handoff","fix","fix-result"]' ]
  [ "$(res)" = "$base" ]
  # loop-result and each kept step-result, on a resumed round
  edit='.args.resume_from = "loop" | .args.gate = null
        | del(.stubs["gate-wait"], .stubs["gate-read"], .stubs.loop)
        | .stubs["loop-result"] = [.library.loop_awaiting_fix]
        | .stubs["fix-handoff"] = [.library.fix_handoff]
        | .stubs.fix = [.library.fix] | .stubs["fix-result"] = [.library.fix_result]'
  scenario "$edit"
  round
  base="$(res)"
  scenario "$edit | $POISON"
  round
  [ "$(labels)" = '["panel-result","decide-result","risk-result","loop-result","fix-handoff","fix","fix-result"]' ]
  [ "$(res .failed_steps)" = '[]' ]
  [ "$(res)" = "$base" ]
}

@test "#3552 a real failure still fails: no document on stdout fails the step whatever exit is reported" {
  local stub
  for stub in '{exit_code: 0, stdout: ""}' '{exit_code: 0, stdout: "gate.exit: no such file"}' \
              '{exit_code: 0, stdout: "[1]"}' '{exit_code: 9, stdout: "{not json}"}'; do
    scenario ".stubs[\"gate-read\"] = [$stub]"
    round
    [ "$(res '.failed_steps[0].step')" = '"gate"' ]
    contains "$(res '.failed_steps[0].reason')" "could not read the gate's record (helper reported exit"
    [ "$(res .clean)" = false ]
    lacks "$(labels)" '"loop"'
  done
  scenario '.stubs["gate-read"] = [null]'
  round
  [ "$(res '.failed_steps[0].step')" = '"gate"' ]
  contains "$(res '.failed_steps[0].reason')" "could not read the gate's record (the helper returned nothing)"
}

@test "#3552 no failure reason presents the helper's number as round-op's exit" {
  lacks "$(cat "$WF")" 'round-op exit'
  # exit_code is read only in op() and in said(), the failure reasons' wording
  [ "$(grep -c 'exit_code' "$WF" | tr -d ' ')" -ge 1 ]
  run -1 grep -n -e '\.exit_code ===' -e '\.exit_code !==' -e 'exit_code === 0' "$WF"
}

@test "#3552 every round-op subcommand that exits non-zero prints nothing on stdout" {
  local ops sub
  ops="$(sed -n '/^case "\$op" in/,/^esac/p' "$OP" | sed -n 's/^  \([a-z][a-z-]*\))$/\1/p' | sort | tr '\n' ' ')"
  [ "$ops" = 'gate-read gate-wait loop panel-dispatch resume-point step-result write-handoffs ' ]
  for sub in $ops; do
    run -2 --separate-stderr "$OP" "$sub"
    [ -z "$output" ] || { printf '%s printed on stdout: %s\n' "$sub" "$output" >&2; return 1; }
    [ -n "$stderr" ]
  done
  run -2 --separate-stderr "$OP" frobnicate
  [ -z "$output" ]
  run -2 --separate-stderr "$OP" gate-wait --gate-dir /x --max-s soon
  [ -z "$output" ]
}
