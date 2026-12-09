#!/usr/bin/env bats
#
# Acceptance cases for "a progress block at every round boundary with a sourced
# time estimate or none" (#3447, epic #3441) — the `cli`-tooled test_cases[] of
# its story-spec, one test per `tc-*` id:
#
#   tc-happy-block-sourced-estimate          #3456
#   tc-happy-one-line-per-step-in-order      #3457
#   tc-corner-estimate-withheld              #3458
#   tc-corner-last-round-budget-exhausted    #3459
#   tc-corner-last-round-converged           #3460
#   tc-corner-closing-sweep-round            #3461
#   tc-corner-no-new-flags-byte-identical    #3462
#   tc-error-unsourced-estimate-refused      #3463
#   tc-error-estimate-with-ending            #3464
#   tc-error-budget-not-an-integer           #3465
#
# The use case: timo-platform-builder runs /development:resolve-issue 412; round
# 2 of 5 has just returned with 3 blockers (1 new, 2 carried). The block he sees
# names the finished and the next step and carries `estimate for panel: prior —
# median 11m40s, p80 15m00s over 6 past runs` and `estimate for fix: no estimate
# (no data)`; after round 5 of 5 it names the ending BUDGET_EXHAUSTED and
# carries no estimate line.
#
# render-progress-block.zsh runs on fixture changelists. Nothing reaches
# GitHub. The default gate's tests/render-progress-block.bats covers the same
# criteria.

bats_require_minimum_version 1.5.0
load ../../assertions

setup() {
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/../../.." && pwd)"
  S="$REPO_ROOT/development/skills/resolve-issue/scripts/render-progress-block.zsh"
  CL="$BATS_TEST_TMPDIR/changelist-2.json"
  PANEL='estimate for panel: prior — median 11m40s, p80 15m00s over 6 past runs'
}

# one round's changelist: <blocking total> <of them carried>
changelist() {
  jq -n --argjson n "$1" --argjson c "$2" '
    {round: 2, summary: {critical: 0, high: $n, low: 0, blocking: $n, conflicts: 0},
     blocking: [range($n) | {file: "development/skills/resolve-issue/scripts/run-gate.zsh",
                             line: (. + 10), dimension: "bugs", title: "gate \(.)",
                             non_converging: (. < $c)}],
     suggestions: [], conflicts: [], non_converging: ($c > 0)}' > "$CL"
}

@test "tc-happy-block-sourced-estimate (#3456)" {
  changelist 3 2
  run --separate-stderr zsh "$S" --changelist "$CL" --round 2 --verdict 'blockers remain' \
    --budget 5 --finished decide --next panel --estimate "$PANEL"
  [ "$status" -eq 0 ]
  echo "$output" | grep -qxF -- '- round 2 of 5'
  echo "$output" | grep -qxF -- '- finished: decide'
  echo "$output" | grep -qxF -- '- next: panel'
  echo "$output" | grep -qF -- '- blockers: 3 (critical: 0, warning: 3) (new: 1, carried: 2)'
  echo "$output" | grep -qxF -- "$PANEL"
}

@test "tc-happy-one-line-per-step-in-order (#3457)" {
  changelist 3 2
  run --separate-stderr zsh "$S" --changelist "$CL" --round 2 --verdict 'blockers remain' \
    --budget 5 --finished decide --next panel --estimate "$PANEL" \
    --estimate 'estimate for risk: prior — median 2m10s, p80 3m05s over 7 past runs' \
    --estimate 'estimate for fix: no estimate (no data)'
  [ "$status" -eq 0 ]
  [ "$(echo "$output" | grep '^estimate for ' | cut -d: -f1 | tr '\n' ',')" = "estimate for panel,estimate for risk,estimate for fix," ]
  run ! grep -qiE 'total|in all|sum' <<< "$output"
  run ! grep -q '13m50s' <<< "$output"   # panel + risk medians, never added up
}

@test "tc-corner-estimate-withheld (#3458)" {
  changelist 3 2
  run --separate-stderr zsh "$S" --changelist "$CL" --round 2 --verdict 'blockers remain' \
    --budget 5 --finished decide --next panel --estimate 'estimate for panel: no estimate (no data)'
  [ "$status" -eq 0 ]
  echo "$output" | grep -qxF -- 'estimate for panel: no estimate (no data)'
  run ! grep -qE '[0-9]+m[0-9]+s' <<< "$output"
}

@test "tc-corner-last-round-budget-exhausted (#3459)" {
  changelist 2 2
  run --separate-stderr zsh "$S" --changelist "$CL" --round 5 --verdict 'blockers remain' \
    --budget 5 --finished decide --ending BUDGET_EXHAUSTED
  [ "$status" -eq 0 ]
  echo "$output" | grep -qxF -- '- round 5 of 5'
  echo "$output" | grep -qxF -- '- next: none, the loop ended BUDGET_EXHAUSTED'
  run ! grep -q '^estimate for' <<< "$output"
}

@test "tc-corner-last-round-converged (#3460)" {
  changelist 0 0
  run --separate-stderr zsh "$S" --changelist "$CL" --round 3 --verdict 'no blockers' \
    --budget 5 --finished decide --ending CONVERGED
  [ "$status" -eq 0 ]
  echo "$output" | grep -qxF -- '- next: none, the loop ended CONVERGED'
  run ! grep -q '^estimate for' <<< "$output"
}

@test "tc-corner-closing-sweep-round (#3461)" {
  changelist 0 0
  run --separate-stderr zsh "$S" --changelist "$CL" --round 6 --verdict 'no blockers' \
    --budget 5 --closing-sweep --finished decide --ending CONVERGED
  [ "$status" -eq 0 ]
  echo "$output" | grep -qxF -- '- round 6 of 5 (closing sweep)'
}

@test "tc-corner-no-new-flags-byte-identical (#3462)" {
  local F="$REPO_ROOT/tests/fixtures/promotion-labelling"
  run --separate-stderr zsh "$S" --changelist "$F/changelist-unstamped.json" --round 2 --verdict 'blockers remain'
  [ "$status" -eq 0 ]
  printf '%s\n\n' "$output" | sed -E '1s/\([0-9]{2}:[0-9]{2}:[0-9]{2}\)$/(TS)/' > "$BATS_TEST_TMPDIR/got.md"
  cmp "$BATS_TEST_TMPDIR/got.md" "$F/golden-progress-unstamped.md"
}

@test "tc-error-unsourced-estimate-refused (#3463)" {
  changelist 3 2
  run --separate-stderr zsh "$S" --changelist "$CL" --round 2 --verdict 'blockers remain' \
    --budget 5 --finished decide --next panel --estimate '~10 min'
  [ "$status" -eq 2 ]
  [ -z "$output" ]
  [ -n "$stderr" ]
}

@test "tc-error-estimate-with-ending (#3464)" {
  changelist 2 2
  run --separate-stderr zsh "$S" --changelist "$CL" --round 5 --verdict 'blockers remain' \
    --budget 5 --finished decide --ending BUDGET_EXHAUSTED --estimate "$PANEL"
  [ "$status" -eq 2 ]
  [ -z "$output" ]
}

@test "tc-error-budget-not-an-integer (#3465)" {
  changelist 3 2
  run --separate-stderr zsh "$S" --changelist "$CL" --round 2 --verdict 'blockers remain' \
    --budget five --finished decide --next panel
  [ "$status" -eq 2 ]
  [ -z "$output" ]
  contains "$stderr" "--budget"
}
