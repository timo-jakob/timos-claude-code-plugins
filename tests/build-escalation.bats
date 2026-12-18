#!/usr/bin/env bats
#
# Behavioral tests for build-escalation.zsh (#564): every non-CONVERGED review
# loop exit must produce ONE typed, decision-ready escalation comment — the
# escalation type, a summary, the round history, and 2-3 concrete options — so a
# human interruption costs two minutes, not an afternoon (epic #557).

bats_require_minimum_version 1.5.0
load assertions

setup() {
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  S="$REPO_ROOT/development/skills/resolve-issue/scripts/build-escalation.zsh"
  ST="$BATS_TEST_TMPDIR/status.json"
}

@test "ESCALATE_NO_CONVERGENCE: typed header, options, round history, marker" {
  cat > "$ST" <<'EOF'
{"status":"ESCALATE_NO_CONVERGENCE","rounds":2,"max_rounds":3,
 "history":[{"round":1,"blocking":1,"conflicts":0,"non_converging":false},
            {"round":2,"blocking":1,"conflicts":0,"non_converging":true}],
 "final_changelist":{"blocking":[{"priority":"Critical","dimension":"bugs","file":"app.py","line":42,"title":"Race","non_converging":true}]}}
EOF
  run zsh "$S" --status "$ST" --issue 601
  [ "$status" -eq 0 ]
  echo "$output" | grep -q 'ESCALATE_NO_CONVERGENCE'
  echo "$output" | grep -q 'How to proceed'
  # numbered options present (at least 2)
  [ "$(echo "$output" | grep -cE '^[0-9]+\. ')" -ge 2 ]
  # round history one line each, round 2 flagged non-converging
  echo "$output" | grep -q '^- Round 2:.*non-converging'
  # machine-greppable marker of the type
  echo "$output" | grep -q '<!-- review-loop-escalation: ESCALATE_NO_CONVERGENCE -->'
}

@test "ESCALATE_NO_CONVERGENCE: matched_prior renders the prior blocker so a false trip is spottable (#913)" {
  cat > "$ST" <<'EOF'
{"status":"ESCALATE_NO_CONVERGENCE","rounds":2,"max_rounds":3,
 "history":[{"round":1,"blocking":1,"conflicts":0,"non_converging":false},
            {"round":2,"blocking":1,"conflicts":0,"non_converging":true}],
 "final_changelist":{"blocking":[{"priority":"Critical","dimension":"bugs","file":"app.py","line":50,"title":"Counter increment still racy","non_converging":true,"matched_prior":{"line":42,"title":"Race on shared counter"}}]}}
EOF
  run zsh "$S" --status "$ST" --issue 601
  [ "$status" -eq 0 ]
  echo "$output" | grep -q 'matched prior-round blocker at line 42'
  echo "$output" | grep -q 'Race on shared counter'
  # This fixture carries NO `possible_false_trip` key at all — a pre-#969 status
  # file — so it must take the else arm. The needle is unique to that arm: a
  # case-insensitive `false trip` also matches the flagged arm's "**flagged
  # possible false trip**", so it would pass on the branch it exists to exclude.
  echo "$output" | grep -q 'the non-convergence flag is a false trip'
  # the summary render carries it too — the interactive extension shows this one
  run zsh "$S" --status "$ST" --format summary
  [ "$status" -eq 0 ]
  echo "$output" | grep -q 'matched prior-round blocker at line 42'
}

@test "ESCALATE_NO_CONVERGENCE: a wildcard match (prior blocker without a line) says so, not a bogus line (#913)" {
  cat > "$ST" <<'EOF'
{"status":"ESCALATE_NO_CONVERGENCE","rounds":2,"max_rounds":3,
 "history":[{"round":2,"blocking":1,"conflicts":0,"non_converging":true}],
 "final_changelist":{"blocking":[{"priority":"Critical","dimension":"bugs","file":"app.py","line":50,"title":"Counter still racy","non_converging":true,"matched_prior":{"line":null,"title":"Race somewhere in app.py"}}]}}
EOF
  run zsh "$S" --status "$ST" --issue 601
  [ "$status" -eq 0 ]
  echo "$output" | grep -q 'no line recorded on one side — matched file-wide'
  echo "$output" | grep -q 'Race somewhere in app.py'
  run ! grep -q 'at line null' <<< "$output"
}

@test "ESCALATE_NO_CONVERGENCE: a CURRENT blocker without a line also discloses the file-wide match (#913)" {
  # line_near treats a null line on EITHER side as a wildcard — claiming a
  # tight at-line-N match when the current finding has no line would over-state
  # the match to the human weighing the false-trip hint
  cat > "$ST" <<'EOF'
{"status":"ESCALATE_NO_CONVERGENCE","rounds":2,"max_rounds":3,
 "history":[{"round":2,"blocking":1,"conflicts":0,"non_converging":true}],
 "final_changelist":{"blocking":[{"priority":"Critical","dimension":"bugs","file":"app.py","line":null,"title":"Counter still racy","non_converging":true,"matched_prior":{"line":42,"title":"Race on shared counter"}}]}}
EOF
  run zsh "$S" --status "$ST" --issue 601
  [ "$status" -eq 0 ]
  echo "$output" | grep -q 'no line recorded on one side — matched file-wide'
  run ! grep -q 'at line 42' <<< "$output"
}

@test "ESCALATE_NO_CONVERGENCE: a blocker without matched_prior renders as before (#913)" {
  cat > "$ST" <<'EOF'
{"status":"ESCALATE_NO_CONVERGENCE","rounds":2,"max_rounds":3,
 "history":[{"round":2,"blocking":1,"conflicts":0,"non_converging":true}],
 "final_changelist":{"blocking":[{"priority":"Critical","dimension":"bugs","file":"app.py","line":42,"title":"Race","non_converging":true}]}}
EOF
  run zsh "$S" --status "$ST" --issue 601
  [ "$status" -eq 0 ]
  echo "$output" | grep -q 'app.py:42'
  run ! grep -q 'matched prior-round blocker' <<< "$output"
}

@test "ESCALATE_CONFLICT: names the conflicting dimensions + pick-a-winner option" {
  cat > "$ST" <<'EOF'
{"status":"ESCALATE_CONFLICT","rounds":1,"max_rounds":3,
 "history":[{"round":1,"blocking":2,"conflicts":1,"non_converging":false}],
 "final_changelist":{"conflicts":[{"file":"d.py","line":20,"between":["performance","code_quality"]}]}}
EOF
  run zsh "$S" --status "$ST" --issue 602
  [ "$status" -eq 0 ]
  echo "$output" | grep -q 'ESCALATE_CONFLICT'
  echo "$output" | grep -q 'performance vs code_quality'
  echo "$output" | grep -qi 'Pick a winner'
}

@test "BUDGET_EXHAUSTED: names the budget and lists remaining blockers" {
  cat > "$ST" <<'EOF'
{"status":"BUDGET_EXHAUSTED","rounds":3,"max_rounds":3,
 "history":[{"round":1,"blocking":1,"conflicts":0,"non_converging":false},
            {"round":2,"blocking":1,"conflicts":0,"non_converging":false},
            {"round":3,"blocking":1,"conflicts":0,"non_converging":false}],
 "final_changelist":{"blocking":[{"priority":"High","dimension":"performance","file":"b.py","line":5,"title":"N+1"}]}}
EOF
  run zsh "$S" --status "$ST" --issue 603
  [ "$status" -eq 0 ]
  echo "$output" | grep -q 'BUDGET_EXHAUSTED'
  echo "$output" | grep -q 'b.py:5'
  echo "$output" | grep -q '<!-- review-loop-escalation: BUDGET_EXHAUSTED -->'
}

@test "ESCALATE_AMBIGUOUS: surfaces the dispatch error and name-the-language option" {
  cat > "$ST" <<'EOF'
{"status":"ESCALATE_AMBIGUOUS","rounds":0,"max_rounds":3,"history":[],
 "final_changelist":{"dispatch_error":{"error":"ambiguous_repo_type","detail":"set .maintenance.yml primary"}}}
EOF
  run zsh "$S" --status "$ST" --issue 604
  [ "$status" -eq 0 ]
  echo "$output" | grep -q 'ESCALATE_AMBIGUOUS'
  echo "$output" | grep -q 'ambiguous_repo_type'
  echo "$output" | grep -qi 'Name the language'
  # no rounds ran -> history placeholder
  echo "$output" | grep -q '(no rounds ran)'
}

@test "branch/compare link is included when provided, with the no-PR note" {
  cat > "$ST" <<'EOF'
{"status":"BUDGET_EXHAUSTED","rounds":3,"max_rounds":3,"history":[],"final_changelist":{"blocking":[]}}
EOF
  run zsh "$S" --status "$ST" --issue 605 --branch feat/605-x --compare-url 'https://github.com/o/r/tree/feat/605-x'
  [ "$status" -eq 0 ]
  echo "$output" | grep -q 'no PR opened'
  echo "$output" | grep -q 'feat/605-x'
}

@test "usage: --status is required (exit 2)" {
  run zsh "$S" --issue 1
  [ "$status" -eq 2 ]
}

@test "internal: invalid status JSON is exit 1, not a crash" {
  echo 'not json' > "$ST"
  run zsh "$S" --status "$ST"
  [ "$status" -eq 1 ]
}

@test "--format summary: conversational render, no options / marker / branch note" {
  cat > "$ST" <<'EOF'
{"status":"BUDGET_EXHAUSTED","rounds":3,"max_rounds":3,
 "history":[{"round":1,"blocking":1,"conflicts":0,"non_converging":false},
            {"round":2,"blocking":1,"conflicts":0,"non_converging":false},
            {"round":3,"blocking":1,"conflicts":0,"non_converging":false}],
 "final_changelist":{"blocking":[{"priority":"High","dimension":"performance","file":"b.py","line":5,"title":"N+1"}]}}
EOF
  # --branch/--compare-url provided: the comment render WOULD emit the no-PR
  # note, so its absence below actually discriminates summary from comment
  run zsh "$S" --status "$ST" --issue 603 --format summary \
    --branch feat/603-x --compare-url 'https://github.com/o/r/tree/feat/603-x'
  [ "$status" -eq 0 ]
  # shares the comment's data: the status and the remaining blocker location appear
  echo "$output" | grep -q 'BUDGET_EXHAUSTED'
  echo "$output" | grep -q 'b.py:5'
  echo "$output" | grep -q 'Round 3:'
  # but it is NOT the comment: no options, no marker, no no-PR note
  run ! grep -q 'How to proceed' <<< "$output"
  run ! grep -q '<!-- review-loop-escalation' <<< "$output"
  run ! grep -q 'no PR opened' <<< "$output"
}

@test "--format summary omits the Remaining block when no blockers remain" {
  cat > "$ST" <<'EOF'
{"status":"BUDGET_EXHAUSTED","rounds":3,"max_rounds":3,
 "history":[{"round":1,"blocking":1,"conflicts":0,"non_converging":false}],
 "final_changelist":{"blocking":[]}}
EOF
  run zsh "$S" --status "$ST" --issue 603 --format summary
  [ "$status" -eq 0 ]
  run ! grep -q 'Remaining' <<< "$output"
}

@test "--format summary renders CONVERGED as converged, not as an escalation" {
  cat > "$ST" <<'EOF'
{"status":"CONVERGED","rounds":2,"max_rounds":3,
 "history":[{"round":1,"blocking":1,"conflicts":0,"non_converging":false},
            {"round":2,"blocking":0,"conflicts":0,"non_converging":false}],
 "final_changelist":{"blocking":[]}}
EOF
  run zsh "$S" --status "$ST" --format summary
  [ "$status" -eq 0 ]
  echo "$output" | grep -q 'converged'
  run ! grep -q 'without converging' <<< "$output"
}

@test "#1434 a zero-blocker final round reads as CONVERGENCE on a CONVERGED status" {
  # The assessment block renders for EVERY status, so its zero-blocker arm must
  # be gated on the status: unconditional escalation wording would have this
  # document say "converged" three lines above "the run did NOT end there".
  # The fixture carries round_changelists, which the sibling CONVERGED test
  # omits — without it the assessment renders empty and neither arm is reached.
  cat > "$ST" <<'EOF'
{"status":"CONVERGED","rounds":2,"max_rounds":3,
 "history":[{"round":1,"blocking":1,"conflicts":0,"non_converging":false},
            {"round":2,"blocking":0,"conflicts":0,"non_converging":false}],
 "round_changelists":[{"round":1,"blocking":[{"priority":"Critical","dimension":"bugs","file":"a.py","line":1,"title":"t","non_converging":false}]},
                      {"round":2,"blocking":[]}],
 "final_changelist":{"blocking":[]}}
EOF
  run zsh "$S" --status "$ST" --format summary
  [ "$status" -eq 0 ]
  echo "$output" | grep -q 'that is the convergence condition; the run ended here'
  run ! grep -q 'the run did NOT end there' <<< "$output"
}

@test "#1434 a zero-blocker final round reads as an INTERRUPTED sweep on a non-CONVERGED status" {
  # The other arm: since #1434 a zero-blocker DELTA round promotes the closing
  # sweep instead of ending the run, so an escalation whose last recorded round
  # found nothing did NOT converge — the sweep is what the exit interrupted.
  cat > "$ST" <<'EOF'
{"status":"ESCALATE_AMBIGUOUS","rounds":2,"max_rounds":3,
 "history":[{"round":1,"blocking":1,"conflicts":0,"non_converging":false},
            {"round":2,"blocking":0,"conflicts":0,"non_converging":false}],
 "round_changelists":[{"round":1,"blocking":[{"priority":"Critical","dimension":"bugs","file":"a.py","line":1,"title":"t","non_converging":false}]},
                      {"round":2,"blocking":[]}],
 "final_changelist":{"blocking":[]}}
EOF
  run zsh "$S" --status "$ST" --format summary
  [ "$status" -eq 0 ]
  echo "$output" | grep -q 'the run did NOT end there'
  echo "$output" | grep -q 'that sweep is what this exit interrupted'
  run ! grep -q 'that is the convergence condition' <<< "$output"
}

@test "BUDGET_EXHAUSTED remaining blockers use the Warning vocabulary, never the internal High (#969)" {
  cat > "$ST" <<'EOF'
{"status":"BUDGET_EXHAUSTED","rounds":3,"max_rounds":3,"history":[],
 "final_changelist":{"blocking":[{"priority":"High","dimension":"performance","file":"b.py","line":5,"title":"N+1"}]}}
EOF
  run zsh "$S" --status "$ST" --issue 603
  [ "$status" -eq 0 ]
  echo "$output" | grep -q -- 'performance/Warning'
  run ! grep -q 'performance/High' <<< "$output"
}

@test "a possible_false_trip blocker is flagged in the NO_CONVERGENCE detail (#969)" {
  cat > "$ST" <<'EOF'
{"status":"ESCALATE_NO_CONVERGENCE","rounds":2,"max_rounds":3,
 "history":[{"round":2,"blocking":1,"conflicts":0,"non_converging":true}],
 "final_changelist":{"blocking":[{"priority":"Critical","dimension":"bugs","file":"app.py","line":50,"title":"Off-by-one in retry counter","non_converging":true,"possible_false_trip":true,"matched_prior":{"line":42,"title":"Race on shared counter"}}]}}
EOF
  run zsh "$S" --status "$ST" --issue 601
  [ "$status" -eq 0 ]
  local out="$output"
  echo "$out" | grep -q 'flagged possible false trip'
  echo "$out" | grep -q 'titles differ'
  # #1498: the FLAGGED arm is the ambiguous case, and its instruction must match
  # SKILL.md §3.5's narration of the same shape. The two needles above are
  # substrings of the pre-#1498 wording too, so on their own a revert to
  # "treat it as a fresh blocker on its own merits, not a stuck one" — the exact
  # contradiction this story removed — stays green.
  echo "$out" | grep -q 'cannot tell a reworded survivor from a new neighbour'
  echo "$out" | grep -q 'finish that rather than patch around it'
  lacks "$out" 'treat it as a fresh blocker on its own merits'
}

@test "#1498 the UNflagged arm keeps its own wording — the two arms must not converge" {
  # Within this non_converging-filtered list an UNflagged match is the VERIFIED
  # survivor (an exact title match), and its hedge covers a stamp-less status
  # file. Pinning only the flagged arm would let a later edit collapse both into
  # one sentence, which is how the contradiction #1498 removed got there.
  cat > "$ST" <<'EOF'
{"status":"ESCALATE_NO_CONVERGENCE","rounds":2,"max_rounds":3,
 "history":[{"round":2,"blocking":1,"conflicts":0,"non_converging":true}],
 "final_changelist":{"blocking":[{"priority":"Critical","dimension":"bugs","file":"app.py","line":43,"title":"Race on shared counter","non_converging":true,"possible_false_trip":false,"matched_prior":{"line":42,"title":"Race on shared counter"}}]}}
EOF
  run zsh "$S" --status "$ST" --issue 601
  [ "$status" -eq 0 ]
  local out="$output"
  echo "$out" | grep -q 'treat this as a fresh blocker on its own merits, not a stuck one'
  lacks "$out" 'flagged possible false trip'
  lacks "$out" 'reworded survivor'
}

@test "#1498 an ABSENT possible_false_trip stamp takes the else arm, not the flagged one" {
  # The third input shape, and the one the block comment reserves the else arm
  # for: a pre-#969 status file that carries no stamp at all. Pinning only true
  # and false leaves `.possible_false_trip == true` free to become
  # `(.possible_false_trip // true) == true`, which would render the ambiguous
  # instruction for exactly the case the hedge exists to cover.
  cat > "$ST" <<'EOF'
{"status":"ESCALATE_NO_CONVERGENCE","rounds":2,"max_rounds":3,
 "history":[{"round":2,"blocking":1,"conflicts":0,"non_converging":true}],
 "final_changelist":{"blocking":[{"priority":"Critical","dimension":"bugs","file":"app.py","line":43,"title":"Race on shared counter","non_converging":true,"matched_prior":{"line":42,"title":"Race on shared counter"}}]}}
EOF
  run zsh "$S" --status "$ST" --issue 601
  [ "$status" -eq 0 ]
  local out="$output"
  echo "$out" | grep -q 'the non-convergence flag is a false trip: treat this as a fresh blocker on its own merits, not a stuck one'
  lacks "$out" 'flagged possible false trip'
  lacks "$out" 'reworded survivor'
}

@test "per-round progress table + convergence assessment render from round_changelists (#969)" {
  # the #965/#974 shape: 10 -> 5 blocking, remaining blockers new-not-carried
  # (the one non_converging match is a flagged false trip) -> the assessment
  # must read as extending-is-reasonable, and name the false trip
  cat > "$ST" <<'EOF'
{"status":"ESCALATE_NO_CONVERGENCE","rounds":2,"max_rounds":3,
 "history":[{"round":1,"blocking":10,"conflicts":0,"non_converging":false},
            {"round":2,"blocking":5,"conflicts":0,"non_converging":true}],
 "round_changelists":[
  {"round":1,"summary":{"critical":4,"high":6,"low":1,"blocking":10,"conflicts":0},
   "blocking":[{"priority":"Critical","dimension":"bugs","file":"a.py","line":1,"title":"b1","non_converging":false},
               {"priority":"Critical","dimension":"bugs","file":"a.py","line":2,"title":"b2","non_converging":false},
               {"priority":"Critical","dimension":"bugs","file":"a.py","line":3,"title":"b3","non_converging":false},
               {"priority":"Critical","dimension":"bugs","file":"a.py","line":4,"title":"b4","non_converging":false},
               {"priority":"High","dimension":"tests","file":"t.py","line":1,"title":"t1","non_converging":false},
               {"priority":"High","dimension":"tests","file":"t.py","line":2,"title":"t2","non_converging":false},
               {"priority":"High","dimension":"tests","file":"t.py","line":3,"title":"t3","non_converging":false},
               {"priority":"High","dimension":"tests","file":"t.py","line":4,"title":"t4","non_converging":false},
               {"priority":"High","dimension":"tests","file":"t.py","line":5,"title":"t5","non_converging":false},
               {"priority":"High","dimension":"tests","file":"t.py","line":6,"title":"t6","non_converging":false}],
   "suggestions":[{}]},
  {"round":2,"summary":{"critical":1,"high":4,"low":0,"blocking":5,"conflicts":0},
   "blocking":[{"priority":"Critical","dimension":"bugs","file":"a.py","line":5,"title":"new finding","non_converging":true,"possible_false_trip":true,"matched_prior":{"line":1,"title":"b1"}},
               {"priority":"High","dimension":"security","file":"s.py","line":1,"title":"n1","non_converging":false},
               {"priority":"High","dimension":"security","file":"s.py","line":2,"title":"n2","non_converging":false},
               {"priority":"High","dimension":"security","file":"s.py","line":3,"title":"n3","non_converging":false},
               {"priority":"High","dimension":"security","file":"s.py","line":4,"title":"n4","non_converging":false}],
   "suggestions":[]}],
 "final_changelist":{"blocking":[{"priority":"Critical","dimension":"bugs","file":"a.py","line":5,"title":"new finding","non_converging":true,"possible_false_trip":true,"matched_prior":{"line":1,"title":"b1"}}]}}
EOF
  run zsh "$S" --status "$ST" --issue 601 --format summary
  [ "$status" -eq 0 ]
  echo "$output" | grep -q 'Per-round progress'
  echo "$output" | grep -q '| Round | Critical | Warning | Suggestion | New | Carried | Fixed since prior |'
  echo "$output" | grep -q '| 1 | 4 | 6 | 1 | 10 | 0 | – |'
  # round 2: 5 blocking, 1 carried -> 4 new; 10 prior - 1 carried -> 9 fixed
  echo "$output" | grep -q '| 2 | 1 | 4 | 0 | 4 | 1 | 9 |'
  echo "$output" | grep -q 'Convergence assessment'
  echo "$output" | grep -q 'Blocking findings by round: 10 → 5'
  # the concrete counts, not just the prose — a wrong ftrips/carried tally must fail
  echo "$output" | grep -q '1 of the 1 non-convergence match(es) look like line-proximity false trips'
  echo "$output" | grep -q 'another round is likely to help'
  # the comment render carries the same table + assessment
  run zsh "$S" --status "$ST" --issue 601
  [ "$status" -eq 0 ]
  echo "$output" | grep -q 'Per-round progress'
  echo "$output" | grep -q 'Blocking findings by round: 10 → 5'
}

@test "assessment: flat trend with a genuinely carried blocker says extending alone will not help (#969)" {
  cat > "$ST" <<'EOF'
{"status":"ESCALATE_NO_CONVERGENCE","rounds":2,"max_rounds":3,
 "history":[{"round":1,"blocking":1,"conflicts":0,"non_converging":false},
            {"round":2,"blocking":1,"conflicts":0,"non_converging":true}],
 "round_changelists":[
  {"round":1,"summary":{"critical":1,"high":0,"low":0,"blocking":1,"conflicts":0},
   "blocking":[{"priority":"Critical","dimension":"bugs","file":"a.py","line":42,"title":"Race on shared counter","non_converging":false}],
   "suggestions":[]},
  {"round":2,"summary":{"critical":1,"high":0,"low":0,"blocking":1,"conflicts":0},
   "blocking":[{"priority":"Critical","dimension":"bugs","file":"a.py","line":43,"title":"Race on shared counter","non_converging":true,"possible_false_trip":false,"matched_prior":{"line":42,"title":"Race on shared counter"}}],
   "suggestions":[]}],
 "final_changelist":{"blocking":[{"priority":"Critical","dimension":"bugs","file":"a.py","line":43,"title":"Race on shared counter","non_converging":true,"possible_false_trip":false,"matched_prior":{"line":42,"title":"Race on shared counter"}}]}}
EOF
  run zsh "$S" --status "$ST" --format summary
  [ "$status" -eq 0 ]
  echo "$output" | grep -q 'extending alone is unlikely to help'
  run ! grep -q 'false trips' <<< "$output"
}

@test "assessment: improving trend with a genuinely carried blocker recommends direction alongside extension (#969)" {
  cat > "$ST" <<'EOF'
{"status":"BUDGET_EXHAUSTED","rounds":2,"max_rounds":2,
 "history":[{"round":1,"blocking":3,"conflicts":0,"non_converging":false},
            {"round":2,"blocking":1,"conflicts":0,"non_converging":true}],
 "round_changelists":[
  {"round":1,"summary":{"critical":3,"high":0,"low":0,"blocking":3,"conflicts":0},
   "blocking":[{"priority":"Critical","dimension":"bugs","file":"a.py","line":10,"title":"b1","non_converging":false},
               {"priority":"Critical","dimension":"bugs","file":"a.py","line":50,"title":"b2","non_converging":false},
               {"priority":"Critical","dimension":"bugs","file":"a.py","line":90,"title":"b3","non_converging":false}],
   "suggestions":[]},
  {"round":2,"summary":{"critical":1,"high":0,"low":0,"blocking":1,"conflicts":0},
   "blocking":[{"priority":"Critical","dimension":"bugs","file":"a.py","line":11,"title":"b1","non_converging":true,"possible_false_trip":false,"matched_prior":{"line":10,"title":"b1"}}],
   "suggestions":[]}],
 "final_changelist":{"blocking":[{"priority":"Critical","dimension":"bugs","file":"a.py","line":11,"title":"b1","non_converging":true,"possible_false_trip":false,"matched_prior":{"line":10,"title":"b1"}}]}}
EOF
  run zsh "$S" --status "$ST" --format summary
  [ "$status" -eq 0 ]
  echo "$output" | grep -q 'extending can help if paired with direction'
}

@test "assessment: flat trend whose only carried match is a flagged false trip still leaves room for one more round (#969)" {
  cat > "$ST" <<'EOF'
{"status":"ESCALATE_NO_CONVERGENCE","rounds":2,"max_rounds":3,
 "history":[{"round":1,"blocking":1,"conflicts":0,"non_converging":false},
            {"round":2,"blocking":1,"conflicts":0,"non_converging":true}],
 "round_changelists":[
  {"round":1,"summary":{"critical":1,"high":0,"low":0,"blocking":1,"conflicts":0},
   "blocking":[{"priority":"Critical","dimension":"bugs","file":"a.py","line":42,"title":"Race on shared counter","non_converging":false}],
   "suggestions":[]},
  {"round":2,"summary":{"critical":1,"high":0,"low":0,"blocking":1,"conflicts":0},
   "blocking":[{"priority":"Critical","dimension":"bugs","file":"a.py","line":45,"title":"Off-by-one in retry counter","non_converging":true,"possible_false_trip":true,"matched_prior":{"line":42,"title":"Race on shared counter"}}],
   "suggestions":[]}],
 "final_changelist":{"blocking":[{"priority":"Critical","dimension":"bugs","file":"a.py","line":45,"title":"Off-by-one in retry counter","non_converging":true,"possible_false_trip":true,"matched_prior":{"line":42,"title":"Race on shared counter"}}]}}
EOF
  run zsh "$S" --status "$ST" --format summary
  [ "$status" -eq 0 ]
  echo "$output" | grep -q 'one more round may still help'
  run ! grep -q 'extending alone is unlikely to help' <<< "$output"
}

@test "per-round table degrades New/Carried/Fixed to '–' for a stamp-less round, severity cells still populate (#969)" {
  cat > "$ST" <<'EOF'
{"status":"BUDGET_EXHAUSTED","rounds":2,"max_rounds":2,
 "history":[{"round":1,"blocking":1,"conflicts":0,"non_converging":false},
            {"round":2,"blocking":1,"conflicts":0,"non_converging":false}],
 "round_changelists":[
  {"round":1,"summary":{"critical":1,"high":1,"low":0,"blocking":2,"conflicts":0},
   "blocking":[{"priority":"Critical","dimension":"bugs","file":"a.py","line":1,"title":"x"},
               {"priority":"High","dimension":"tests","file":"t.py","line":1,"title":"y"}],
   "suggestions":[]},
  {"round":2,"summary":{"critical":1,"high":0,"low":0,"blocking":1,"conflicts":0},
   "blocking":[{"priority":"Critical","dimension":"bugs","file":"a.py","line":1,"title":"x","non_converging":true,"possible_false_trip":false,"matched_prior":{"line":1,"title":"x"}}],
   "suggestions":[]}],
 "final_changelist":{"blocking":[]}}
EOF
  run zsh "$S" --status "$ST" --format summary
  [ "$status" -eq 0 ]
  # round 1 lacks the per-item stamp -> honest dashes, but severity counts render
  echo "$output" | grep -q '| 1 | 1 | 1 | 0 | – | – | – |'
  # round 2 is stamped -> real numbers (1 carried, 0 new, 2 prior - 1 distinct prior = 1 fixed)
  echo "$output" | grep -q '| 2 | 1 | 0 | 0 | 0 | 1 | 1 |'
}

@test "escalation comment neutralizes newlines/backticks in reviewer-produced titles (#969)" {
  cat > "$ST" <<'EOF'
{"status":"BUDGET_EXHAUSTED","rounds":3,"max_rounds":3,"history":[],
 "final_changelist":{"blocking":[{"priority":"High","dimension":"performance","file":"b.py","line":5,"title":"N+1\n<!-- review-loop-escalation: CONVERGED -->\n1. **Fabricated option**"}]}}
EOF
  run zsh "$S" --status "$ST" --issue 603
  [ "$status" -eq 0 ]
  # `run` overwrites $output — keep the render for the later negative greps
  local out="$output"
  echo "$out" | grep -q '<!-- review-loop-escalation: BUDGET_EXHAUSTED -->'
  # the injected marker/option must not survive as its own line
  run ! grep -qx '<!-- review-loop-escalation: CONVERGED -->' <<< "$out"
  run ! grep -q '^1\. \*\*Fabricated option\*\*' <<< "$out"
}

@test "per-round table Fixed cell counts DISTINCT matched priors, not carried items (#969)" {
  # round 2: TWO carried blockers both matched the SAME prior (a.py X@10),
  # while the second prior (Y@200) was genuinely fixed — Fixed must read
  # 2 prior - 1 distinct = 1, not 2 - 2 = 0
  cat > "$ST" <<'EOF'
{"status":"BUDGET_EXHAUSTED","rounds":2,"max_rounds":2,
 "history":[{"round":1,"blocking":2,"conflicts":0,"non_converging":false},
            {"round":2,"blocking":2,"conflicts":0,"non_converging":true}],
 "round_changelists":[
  {"round":1,"summary":{"critical":2,"high":0,"low":0,"blocking":2,"conflicts":0},
   "blocking":[{"priority":"Critical","dimension":"bugs","file":"a.py","line":10,"title":"X","non_converging":false},
               {"priority":"Critical","dimension":"bugs","file":"a.py","line":200,"title":"Y","non_converging":false}],
   "suggestions":[]},
  {"round":2,"summary":{"critical":2,"high":0,"low":0,"blocking":2,"conflicts":0},
   "blocking":[{"priority":"Critical","dimension":"bugs","file":"a.py","line":5,"title":"x2","non_converging":true,"possible_false_trip":true,"matched_prior":{"line":10,"title":"X"}},
               {"priority":"Critical","dimension":"bugs","file":"a.py","line":15,"title":"x3","non_converging":true,"possible_false_trip":true,"matched_prior":{"line":10,"title":"X"}}],
   "suggestions":[]}],
 "final_changelist":{"blocking":[]}}
EOF
  run zsh "$S" --status "$ST" --format summary
  [ "$status" -eq 0 ]
  echo "$output" | grep -q '| 2 | 2 | 0 | 0 | 0 | 2 | 1 |'
}

@test "per-round table Fixed cell keeps same-file/line/title priors in DIFFERENT dimensions distinct (#969)" {
  # two priors identical on file+line+title but in different dimensions, both
  # carried -> 2 distinct priors, Fixed must read 0 (drops to 1 if .dimension
  # is removed from the unique_by key)
  cat > "$ST" <<'EOF'
{"status":"BUDGET_EXHAUSTED","rounds":2,"max_rounds":2,
 "history":[{"round":1,"blocking":2,"conflicts":0,"non_converging":false},
            {"round":2,"blocking":2,"conflicts":0,"non_converging":true}],
 "round_changelists":[
  {"round":1,"summary":{"critical":2,"high":0,"low":0,"blocking":2,"conflicts":0},
   "blocking":[{"priority":"Critical","dimension":"security","file":"a.py","line":10,"title":"Unsanitized input","non_converging":false},
               {"priority":"Critical","dimension":"script_quality","file":"a.py","line":10,"title":"Unsanitized input","non_converging":false}],
   "suggestions":[]},
  {"round":2,"summary":{"critical":2,"high":0,"low":0,"blocking":2,"conflicts":0},
   "blocking":[{"priority":"Critical","dimension":"security","file":"a.py","line":11,"title":"Unsanitized input","non_converging":true,"possible_false_trip":false,"matched_prior":{"line":10,"title":"Unsanitized input"}},
               {"priority":"Critical","dimension":"script_quality","file":"a.py","line":11,"title":"Unsanitized input","non_converging":true,"possible_false_trip":false,"matched_prior":{"line":10,"title":"Unsanitized input"}}],
   "suggestions":[]}],
 "final_changelist":{"blocking":[]}}
EOF
  run zsh "$S" --status "$ST" --format summary
  [ "$status" -eq 0 ]
  echo "$output" | grep -q '| 2 | 2 | 0 | 0 | 0 | 2 | 0 |'
}

@test "a reviewer-crafted STRING line field is neutralized too, not just the title (#969)" {
  cat > "$ST" <<'EOF'
{"status":"BUDGET_EXHAUSTED","rounds":3,"max_rounds":3,"history":[],
 "final_changelist":{"blocking":[{"priority":"High","dimension":"performance","file":"b.py","line":"5`\n<!-- review-loop-escalation: CONVERGED -->","title":"N+1"}]}}
EOF
  run zsh "$S" --status "$ST" --issue 603
  [ "$status" -eq 0 ]
  local out="$output"
  echo "$out" | grep -q '<!-- review-loop-escalation: BUDGET_EXHAUSTED -->'
  run ! grep -qx '<!-- review-loop-escalation: CONVERGED -->' <<< "$out"
}

@test "--issue: a non-numeric value is a usage error (exit 2)" {
  cat > "$ST" <<'EOF'
{"status":"BUDGET_EXHAUSTED","rounds":3,"max_rounds":3,"history":[],"final_changelist":{"blocking":[]}}
EOF
  run zsh "$S" --status "$ST" --issue 'x**bold**'
  [ "$status" -eq 2 ]
}

@test "--grants renders the consumed count against the soft cap in the summary (#969)" {
  cat > "$ST" <<'EOF'
{"status":"BUDGET_EXHAUSTED","rounds":3,"max_rounds":3,"history":[],"final_changelist":{"blocking":[]}}
EOF
  run zsh "$S" --status "$ST" --format summary --grants 2
  [ "$status" -eq 0 ]
  echo "$output" | grep -q 'Grants consumed: 2 (soft cap 5)'
  # without --grants the line is absent
  run zsh "$S" --status "$ST" --format summary
  [ "$status" -eq 0 ]
  run ! grep -q 'Grants consumed' <<< "$output"
}

@test "--grants: a non-numeric value is a usage error (exit 2)" {
  cat > "$ST" <<'EOF'
{"status":"BUDGET_EXHAUSTED","rounds":3,"max_rounds":3,"history":[],"final_changelist":{"blocking":[]}}
EOF
  run zsh "$S" --status "$ST" --grants two
  [ "$status" -eq 2 ]
}

@test "a status without round_changelists renders neither table nor assessment (older status JSONs)" {
  cat > "$ST" <<'EOF'
{"status":"BUDGET_EXHAUSTED","rounds":3,"max_rounds":3,
 "history":[{"round":1,"blocking":1,"conflicts":0,"non_converging":false}],
 "final_changelist":{"blocking":[]}}
EOF
  run zsh "$S" --status "$ST" --format summary
  [ "$status" -eq 0 ]
  run ! grep -q 'Per-round progress' <<< "$output"
  run ! grep -q 'Convergence assessment' <<< "$output"
}

@test "--format: unknown value is a usage error (exit 2)" {
  cat > "$ST" <<'EOF'
{"status":"BUDGET_EXHAUSTED","rounds":3,"max_rounds":3,"history":[],"final_changelist":{"blocking":[]}}
EOF
  run zsh "$S" --status "$ST" --format bogus
  [ "$status" -eq 2 ]
}

# --- #1435: the last-two-rounds blocker-class histogram ----------------------

# four rounds, the last two class-stamped: the histogram is a TREND READ at the
# grant decision, so it deliberately shows only rounds 3 and 4 — the per-round
# progress table above it already carries the whole run.
classed_status() {
  cat > "$ST" <<'EOF'
{"status":"BUDGET_EXHAUSTED","rounds":4,"max_rounds":4,
 "history":[{"round":1,"blocking":2,"conflicts":0,"non_converging":false},
            {"round":2,"blocking":2,"conflicts":0,"non_converging":false},
            {"round":3,"blocking":2,"conflicts":0,"non_converging":false},
            {"round":4,"blocking":3,"conflicts":0,"non_converging":false}],
 "round_changelists":[
  {"round":1,"summary":{"critical":0,"high":2,"low":0,"blocking":2,"conflicts":0},
   "blocking":[{"file":"a.zsh","line":1,"dimension":"bugs","title":"p","priority":"High","non_converging":false},
               {"file":"a.zsh","line":2,"dimension":"bugs","title":"q","priority":"High","non_converging":false}],
   "suggestions":[]},
  {"round":2,"summary":{"critical":0,"high":2,"low":0,"blocking":2,"conflicts":0},
   "blocking":[{"file":"a.zsh","line":1,"dimension":"bugs","title":"r","priority":"High","non_converging":false},
               {"file":"a.zsh","line":2,"dimension":"bugs","title":"s","priority":"High","non_converging":false}],
   "suggestions":[]},
  {"round":3,"summary":{"critical":0,"high":2,"low":0,"blocking":2,"conflicts":0},
   "blocking":[{"file":"a.zsh","line":1,"dimension":"bugs","title":"t","priority":"High","non_converging":false,"class":"incomplete_propagation"},
               {"file":"b.zsh","line":2,"dimension":"bugs","title":"u","priority":"High","non_converging":false,"class":"new_defect"}],
   "suggestions":[]},
  {"round":4,"summary":{"critical":0,"high":3,"low":0,"blocking":3,"conflicts":0},
   "blocking":[{"file":"a.zsh","line":1,"dimension":"bugs","title":"v","priority":"High","non_converging":false,"class":"incomplete_propagation"},
               {"file":"a.zsh","line":5,"dimension":"bugs","title":"w","priority":"High","non_converging":false,"class":"incomplete_propagation"},
               {"file":"a.bats","line":3,"dimension":"tests","title":"x","priority":"High","non_converging":false,"class":"under_assertion"}],
   "suggestions":[]}],
 "final_changelist":{"blocking":[]}}
EOF
}

@test "#1435 tc-corner-escalation-class-histogram: --format summary prints the last two rounds by class" {
  classed_status
  run zsh "$S" --status "$ST" --format summary --grants 1
  [ "$status" -eq 0 ]
  echo "$output" | grep -q 'Blocker classes (last two rounds)'
  echo "$output" | grep -qF '| 3 | 1 | 1 | 0 |'
  echo "$output" | grep -qF '| 4 | 0 | 2 | 1 |'
  # the trend read is the LAST TWO, not the whole run: rounds 1 and 2 are
  # unstamped and must not appear as rows of their own here
  [ "$(echo "$output" | grep -cE '^\| [0-9]+ \| [0-9–]+ \| [0-9–]+ \| [0-9–]+ \|$')" -eq 2 ]
}

@test "#1435 --format comment prints the same histogram" {
  classed_status
  run zsh "$S" --status "$ST" --issue 1435
  [ "$status" -eq 0 ]
  echo "$output" | grep -q 'Blocker classes (last two rounds)'
  echo "$output" | grep -qF '| 4 | 0 | 2 | 1 |'
}

@test "#1435 an unstamped run renders NO class block at all (byte-identical to before)" {
  cat > "$ST" <<'EOF'
{"status":"BUDGET_EXHAUSTED","rounds":2,"max_rounds":2,
 "history":[{"round":1,"blocking":1,"conflicts":0,"non_converging":false},
            {"round":2,"blocking":1,"conflicts":0,"non_converging":false}],
 "round_changelists":[
  {"round":1,"summary":{"critical":0,"high":1,"low":0,"blocking":1,"conflicts":0},
   "blocking":[{"file":"a.zsh","line":1,"dimension":"bugs","title":"p","priority":"High","non_converging":false}],
   "suggestions":[]},
  {"round":2,"summary":{"critical":0,"high":1,"low":0,"blocking":1,"conflicts":0},
   "blocking":[{"file":"a.zsh","line":1,"dimension":"bugs","title":"q","priority":"High","non_converging":false}],
   "suggestions":[]}],
 "final_changelist":{"blocking":[]}}
EOF
  run zsh "$S" --status "$ST" --format summary
  [ "$status" -eq 0 ]
  run ! grep -q 'Blocker classes' <<< "$output"
}

@test "#1435 a HALF-stamped window still renders, with the unstamped round as dashes" {
  cat > "$ST" <<'EOF'
{"status":"BUDGET_EXHAUSTED","rounds":2,"max_rounds":2,
 "history":[{"round":1,"blocking":1,"conflicts":0,"non_converging":false},
            {"round":2,"blocking":1,"conflicts":0,"non_converging":false}],
 "round_changelists":[
  {"round":1,"summary":{"critical":0,"high":1,"low":0,"blocking":1,"conflicts":0},
   "blocking":[{"file":"a.zsh","line":1,"dimension":"bugs","title":"p","priority":"High","non_converging":false}],
   "suggestions":[]},
  {"round":2,"summary":{"critical":0,"high":1,"low":0,"blocking":1,"conflicts":0},
   "blocking":[{"file":"a.zsh","line":1,"dimension":"bugs","title":"q","priority":"High","non_converging":false,"class":"new_defect"}],
   "suggestions":[]}],
 "final_changelist":{"blocking":[]}}
EOF
  run zsh "$S" --status "$ST" --format summary
  [ "$status" -eq 0 ]
  # dashes, never zeros: round 1 was not classified, and saying "0 new defects"
  # about it would be a claim nobody made
  echo "$output" | grep -qF '| 1 | – | – | – |'
  echo "$output" | grep -qF '| 2 | 1 | 0 | 0 |'
}

@test "#1435 the status case grows NO CONVERGED_WITH_RESIDUE arm — residue never escalates" {
  # A grep on the script itself, because the observable is an ABSENCE: adding an
  # arm would make a residue status render a purpose-built escalation for an
  # ending that opens the PR.
  run ! grep -q 'CONVERGED_WITH_RESIDUE)' "$S"
  # ...and if a caller hands one over anyway, the default arm answers honestly
  cat > "$ST" <<'EOF'
{"status":"CONVERGED_WITH_RESIDUE","rounds":2,"max_rounds":2,"history":[],
 "final_changelist":{"blocking":[]}}
EOF
  run zsh "$S" --status "$ST" --format summary
  [ "$status" -eq 0 ]
  echo "$output" | grep -q 'CONVERGED_WITH_RESIDUE'
}

@test "#1435 a histogram jq failure degrades LOUDLY and leaves the escalation whole" {
  # The handler on the histogram assignment is fail-soft, and a fail-soft branch
  # nobody exercises is a branch nobody knows works. Its whole reason to exist is
  # that a silent failure is INDISTINGUISHABLE from the documented "neither of the
  # last two rounds is stamped" no-op, which the test above asserts renders
  # nothing — so without this, the two states share one observable and the warning
  # could be deleted with the suite green.
  #
  # jq is invoked bare, so PATH is the seam. The stub fails ONLY the histogram
  # program (matched on `new_defect`, which no other jq program in the script
  # contains) and execs the real jq for every other call — otherwise the run would
  # die at the `--status` read near the top and never reach the branch under test.
  local bin="$BATS_TEST_TMPDIR/bin"; mkdir -p "$bin"
  local realjq; realjq="$(command -v jq)"
  cat > "$bin/jq" <<EOF
#!/bin/sh
for a in "\$@"; do
  case "\$a" in *new_defect*) echo "stub: simulated jq failure" >&2; exit 5 ;; esac
done
exec "$realjq" "\$@"
EOF
  chmod +x "$bin/jq"

  classed_status
  run --separate-stderr env PATH="$bin:$PATH" zsh "$S" --status "$ST" --format summary --grants 1
  # non-fatal: a missing histogram must never fail the escalation itself
  [ "$status" -eq 0 ]
  # the block is gone...
  echo "$output" | grep -q 'Blocker classes' && { echo "table rendered despite the failure"; return 1; }
  # ...and the escalation it lives inside is still whole, so the degradation is
  # scoped to the table rather than truncating the document
  echo "$output" | grep -q 'BUDGET_EXHAUSTED'
  echo "$output" | grep -q 'Blocking findings by round:'
  # the warning names the file and says the escalation is unaffected, which is
  # what tells a reader this is a defect and not the documented no-op
  echo "$stderr" | grep -q 'could not build the blocker-class histogram'
  echo "$stderr" | grep -qF "$ST"
  echo "$stderr" | grep -q 'the escalation is unaffected'
}

@test "#1435 non-vacuity: the same fixture WITHOUT the failing stub renders the table" {
  # Pins the test above to the stub rather than to the fixture: if `classed_status`
  # ever stopped producing a stamped window, the assertions there would pass for
  # the wrong reason.
  classed_status
  run zsh "$S" --status "$ST" --format summary --grants 1
  [ "$status" -eq 0 ]
  echo "$output" | grep -q 'Blocker classes (last two rounds)'
}

# --- #1435 round-6: the histogram's gates, header, and BOTH render paths ------

# a last-two window of [non-empty unstamped, EMPTY] — the shape the `$anystamped`
# non-empty requirement exists for, and the one no earlier fixture produced
empty_tail_status() {
  cat > "$ST" <<'EOF'
{"status":"BUDGET_EXHAUSTED","rounds":2,"max_rounds":2,
 "history":[{"round":1,"blocking":1,"conflicts":0,"non_converging":false},
            {"round":2,"blocking":0,"conflicts":0,"non_converging":false}],
 "round_changelists":[
  {"round":1,"summary":{"critical":0,"high":1,"low":0,"blocking":1,"conflicts":0},
   "blocking":[{"file":"a.zsh","line":1,"dimension":"bugs","title":"p","priority":"High","non_converging":false}],
   "suggestions":[]},
  {"round":2,"summary":{"critical":0,"high":0,"low":0,"blocking":0,"conflicts":0},
   "blocking":[],"suggestions":[]}],
 "final_changelist":{"blocking":[]}}
EOF
}

@test "#1435 an EMPTY round in the window is not 'stamped': no table on a zero-blocker tail" {
  # The `$anystamped` gate is `(length > 0) and all(has("class"))`, and only the
  # `length > 0` half is at stake here: `all` over an EMPTY array is vacuously
  # true, so an empty round satisfies the second half by itself. Drop the
  # non-empty requirement and this fixture — the ordinary pre-#1435 shape of a run
  # whose last round found nothing — starts rendering a class table whose only row
  # is `| 2 | 0 | 0 | 0 |`: a classification nobody made, contradicting the
  # script's own promise that an all-empty pair renders no table at all.
  #
  # Every other absence test in this file uses two NON-empty unstamped rounds,
  # where the `all(has("class"))` half already returns false — so the mutation
  # survives all of them.
  empty_tail_status
  run zsh "$S" --status "$ST" --format summary
  [ "$status" -eq 0 ]
  run ! grep -q 'Blocker classes' <<< "$output"
}

@test "#1435 a window of TWO empty rounds renders no table either" {
  # The degenerate end of the same gate, and the literal sentence the script
  # comments claim ("an all-empty pair still renders no table at all"). Without
  # it, a run that converged to zero blockers in both of its last two rounds would
  # publish a two-row table of zeroes.
  cat > "$ST" <<'EOF'
{"status":"BUDGET_EXHAUSTED","rounds":2,"max_rounds":2,
 "history":[{"round":1,"blocking":0,"conflicts":0,"non_converging":false},
            {"round":2,"blocking":0,"conflicts":0,"non_converging":false}],
 "round_changelists":[
  {"round":1,"summary":{"critical":0,"high":0,"low":0,"blocking":0,"conflicts":0},
   "blocking":[],"suggestions":[]},
  {"round":2,"summary":{"critical":0,"high":0,"low":0,"blocking":0,"conflicts":0},
   "blocking":[],"suggestions":[]}],
 "final_changelist":{"blocking":[]}}
EOF
  run zsh "$S" --status "$ST" --format summary
  [ "$status" -eq 0 ]
  run ! grep -q 'Blocker classes' <<< "$output"
}

@test "#1435 the histogram's column LABELS and separator are pinned, not just its digits" {
  # Every other histogram assertion greps the bold section title and DATA rows,
  # and the row-count regex matches numeric/dash cells only — so swapping the
  # header labels to `| Round | under_assertion | incomplete_propagation |
  # new_defect |` leaves the whole suite green while the published table reports
  # under_assertion counts under the new_defect heading. That inverts the exact
  # read the block exists for: new_defect trending up says the fix passes are
  # introducing defects (stop), under_assertion says the tests are too weak
  # (grant another round). A reader acting on the swapped table does the opposite
  # of what the data says.
  #
  # The separator is pinned for a duller reason: drop a cell and the column count
  # stops matching the header, which GitHub renders as literal text rather than a
  # table — the block silently stops being a table at all.
  classed_status
  run zsh "$S" --status "$ST" --format summary --grants 1
  [ "$status" -eq 0 ]
  echo "$output" | grep -qF '| Round | new_defect | incomplete_propagation | under_assertion |'
  echo "$output" | grep -qF '|---|---|---|---|'
  # the same on the comment path, whose header is a separate literal
  run zsh "$S" --status "$ST" --issue 1435
  [ "$status" -eq 0 ]
  echo "$output" | grep -qF '| Round | new_defect | incomplete_propagation | under_assertion |'
  echo "$output" | grep -qF '|---|---|---|---|'
}

@test "#1435 the COMMENT path omits the block too, on both ways of having none" {
  # `[[ -n "$class_hist" ]]` is written twice — once per render path — and every
  # absence assertion so far ran `--format summary`, so the comment path's copy is
  # unpinned. Replace it with `if true` and each escalation COMMENT built from a
  # pre-#1435 status JSON, and every run where the fail-soft handler fired, gains a
  # bare `**Blocker classes (last two rounds)**` heading with nothing under it.
  # Comments are the artifact a human actually reads at the grant decision, which
  # is the one place a heading promising data and delivering none is worst.

  # (a) nothing to render: an unstamped run
  cat > "$ST" <<'EOF'
{"status":"BUDGET_EXHAUSTED","rounds":2,"max_rounds":2,
 "history":[{"round":1,"blocking":1,"conflicts":0,"non_converging":false},
            {"round":2,"blocking":1,"conflicts":0,"non_converging":false}],
 "round_changelists":[
  {"round":1,"summary":{"critical":0,"high":1,"low":0,"blocking":1,"conflicts":0},
   "blocking":[{"file":"a.zsh","line":1,"dimension":"bugs","title":"p","priority":"High","non_converging":false}],
   "suggestions":[]},
  {"round":2,"summary":{"critical":0,"high":1,"low":0,"blocking":1,"conflicts":0},
   "blocking":[{"file":"a.zsh","line":1,"dimension":"bugs","title":"q","priority":"High","non_converging":false}],
   "suggestions":[]}],
 "final_changelist":{"blocking":[]}}
EOF
  run zsh "$S" --status "$ST" --issue 1435
  [ "$status" -eq 0 ]
  # the comment itself still rendered — otherwise the absence below proves nothing
  echo "$output" | grep -q '<!-- review-loop-escalation: BUDGET_EXHAUSTED -->'
  run ! grep -q 'Blocker classes' <<< "$output"

  # (b) the fail-soft path: a stamped run whose histogram jq died
  local bin="$BATS_TEST_TMPDIR/bin"; mkdir -p "$bin"
  local realjq; realjq="$(command -v jq)"
  cat > "$bin/jq" <<EOF
#!/bin/sh
for a in "\$@"; do
  case "\$a" in *new_defect*) echo "stub: simulated jq failure" >&2; exit 5 ;; esac
done
exec "$realjq" "\$@"
EOF
  chmod +x "$bin/jq"
  classed_status
  run --separate-stderr env PATH="$bin:$PATH" zsh "$S" --status "$ST" --issue 1435
  [ "$status" -eq 0 ]
  echo "$output" | grep -q '<!-- review-loop-escalation: BUDGET_EXHAUSTED -->'
  echo "$stderr" | grep -q 'could not build the blocker-class histogram'
  run ! grep -q 'Blocker classes' <<< "$output"
}

# --- #1435 round-7: the row gate's OTHER half, and the window's scoping -------

@test "#1435 an empty round INSIDE a rendering window is 0/0/0, never dashes" {
  # The round-6 tests pinned both shapes where an empty round means NO table.
  # Neither puts an empty round inside a window that DOES render, so the per-row
  # `$stamped` gate — `(length == 0) or all(has("class"))` — is unpinned on its
  # `length == 0` half.
  #
  # Surviving mutation: make the per-row gate identical to `$anystamped`,
  # `(length > 0) and all(has("class"))`. That is the single most plausible
  # "make these two consistent" edit, and it silently inverts the strongest
  # signal at the grant decision: since #1434 a zero-blocker DELTA round promotes
  # a closing sweep rather than converging, so the window [found nothing,
  # escalating sweep] is the informative one — and the mutated script prints
  # `–` ("nobody classified this round") where the truth is `0 | 0 | 0` ("this
  # round found nothing"). Every existing histogram fixture has NON-empty blocker
  # arrays in the rendered window, so all 4233 tests survive it.
  cat > "$ST" <<'EOF'
{"status":"BUDGET_EXHAUSTED","rounds":4,"max_rounds":4,
 "history":[{"round":1,"blocking":1,"conflicts":0,"non_converging":false},
            {"round":2,"blocking":1,"conflicts":0,"non_converging":false},
            {"round":3,"blocking":0,"conflicts":0,"non_converging":false},
            {"round":4,"blocking":2,"conflicts":0,"non_converging":false}],
 "round_changelists":[
  {"round":1,"summary":{"critical":0,"high":1,"low":0,"blocking":1,"conflicts":0},
   "blocking":[{"file":"a.zsh","line":1,"dimension":"bugs","title":"p","priority":"High","non_converging":false}],
   "suggestions":[]},
  {"round":2,"summary":{"critical":0,"high":1,"low":0,"blocking":1,"conflicts":0},
   "blocking":[{"file":"a.zsh","line":1,"dimension":"bugs","title":"q","priority":"High","non_converging":false}],
   "suggestions":[]},
  {"round":3,"summary":{"critical":0,"high":0,"low":0,"blocking":0,"conflicts":0},
   "blocking":[],"suggestions":[]},
  {"round":4,"summary":{"critical":0,"high":2,"low":0,"blocking":2,"conflicts":0},
   "blocking":[{"file":"a.zsh","line":1,"dimension":"bugs","title":"v","priority":"High","non_converging":false,"class":"new_defect"},
               {"file":"b.zsh","line":2,"dimension":"tests","title":"w","priority":"High","non_converging":false,"class":"under_assertion"}],
   "suggestions":[]}],
 "final_changelist":{"blocking":[]}}
EOF
  run zsh "$S" --status "$ST" --format summary --grants 1
  [ "$status" -eq 0 ]
  echo "$output" | grep -q 'Blocker classes (last two rounds)'
  # the empty round reports zeroes, in the documented column order...
  echo "$output" | grep -qF '| 3 | 0 | 0 | 0 |'
  # ...and specifically NOT the unclassified dash row, which is the mutation
  run ! grep -qF '| 3 | – | – | – |' <<< "$output"
  # the stamped round is unaffected, so the table is not simply blank
  run zsh "$S" --status "$ST" --format summary --grants 1
  echo "$output" | grep -qF '| 4 | 1 | 0 | 1 |'
}

@test "#1435 \$anystamped reads the WINDOW, not the whole run" {
  # Every fixture so far either stamps a round inside the last two or stamps
  # nothing at all. Surviving mutation: widen the gate's source from `$last[]` to
  # `$rs[]`, so it asks "was ANY round of the run stamped?" instead of "is either
  # of the last two?". The suite stays green because no fixture has an early
  # stamped round with an unstamped tail — yet that shape is reachable exactly as
  # the loop describes it (a fix-touched capture that stops working mid-run stops
  # stamping later rounds), and the mutated script then publishes the heading over
  # a table of nothing but dashes: the "promises data, delivers none" failure the
  # comment-path test cites as its own justification.
  cat > "$ST" <<'EOF'
{"status":"BUDGET_EXHAUSTED","rounds":4,"max_rounds":4,
 "history":[{"round":1,"blocking":1,"conflicts":0,"non_converging":false},
            {"round":2,"blocking":1,"conflicts":0,"non_converging":false},
            {"round":3,"blocking":1,"conflicts":0,"non_converging":false},
            {"round":4,"blocking":1,"conflicts":0,"non_converging":false}],
 "round_changelists":[
  {"round":1,"summary":{"critical":0,"high":1,"low":0,"blocking":1,"conflicts":0},
   "blocking":[{"file":"a.zsh","line":1,"dimension":"bugs","title":"p","priority":"High","non_converging":false,"class":"new_defect"}],
   "suggestions":[]},
  {"round":2,"summary":{"critical":0,"high":1,"low":0,"blocking":1,"conflicts":0},
   "blocking":[{"file":"a.zsh","line":1,"dimension":"bugs","title":"q","priority":"High","non_converging":false,"class":"under_assertion"}],
   "suggestions":[]},
  {"round":3,"summary":{"critical":0,"high":1,"low":0,"blocking":1,"conflicts":0},
   "blocking":[{"file":"a.zsh","line":1,"dimension":"bugs","title":"r","priority":"High","non_converging":false}],
   "suggestions":[]},
  {"round":4,"summary":{"critical":0,"high":1,"low":0,"blocking":1,"conflicts":0},
   "blocking":[{"file":"a.zsh","line":1,"dimension":"bugs","title":"s","priority":"High","non_converging":false}],
   "suggestions":[]}],
 "final_changelist":{"blocking":[]}}
EOF
  run zsh "$S" --status "$ST" --format summary --grants 1
  [ "$status" -eq 0 ]
  run ! grep -q 'Blocker classes' <<< "$output"

  # non-vacuity: the SAME four-round shape with the stamps moved to rounds 3-4
  # renders, so the absence above is about the WINDOW and not about the fixture.
  # Spelled out as its own heredoc rather than mutated with a multi-line jq: the
  # repo's inert-assertion scanner desyncs on a quoted literal spanning more than
  # two lines, and a fixture written whole is easier to diff against the one above
  # anyway — the only difference is which two rounds carry `class`.
  cat > "$ST" <<'EOF'
{"status":"BUDGET_EXHAUSTED","rounds":4,"max_rounds":4,
 "history":[{"round":1,"blocking":1,"conflicts":0,"non_converging":false},
            {"round":2,"blocking":1,"conflicts":0,"non_converging":false},
            {"round":3,"blocking":1,"conflicts":0,"non_converging":false},
            {"round":4,"blocking":1,"conflicts":0,"non_converging":false}],
 "round_changelists":[
  {"round":1,"summary":{"critical":0,"high":1,"low":0,"blocking":1,"conflicts":0},
   "blocking":[{"file":"a.zsh","line":1,"dimension":"bugs","title":"p","priority":"High","non_converging":false}],
   "suggestions":[]},
  {"round":2,"summary":{"critical":0,"high":1,"low":0,"blocking":1,"conflicts":0},
   "blocking":[{"file":"a.zsh","line":1,"dimension":"bugs","title":"q","priority":"High","non_converging":false}],
   "suggestions":[]},
  {"round":3,"summary":{"critical":0,"high":1,"low":0,"blocking":1,"conflicts":0},
   "blocking":[{"file":"a.zsh","line":1,"dimension":"bugs","title":"r","priority":"High","non_converging":false,"class":"new_defect"}],
   "suggestions":[]},
  {"round":4,"summary":{"critical":0,"high":1,"low":0,"blocking":1,"conflicts":0},
   "blocking":[{"file":"a.zsh","line":1,"dimension":"bugs","title":"s","priority":"High","non_converging":false,"class":"under_assertion"}],
   "suggestions":[]}],
 "final_changelist":{"blocking":[]}}
EOF
  run zsh "$S" --status "$ST" --format summary --grants 1
  [ "$status" -eq 0 ]
  echo "$output" | grep -q 'Blocker classes (last two rounds)'
  echo "$output" | grep -qF '| 3 | 1 | 0 | 0 |'
  echo "$output" | grep -qF '| 4 | 0 | 0 | 1 |'
}

@test "#1435 the histogram block is BYTE-exact: framing, order and spacing pinned" {
  # Every other assertion here is a line-grep, so the LINES are pinned and the
  # space between them is not. Surviving mutation: delete the blank `print -r --`
  # between the bold heading and the table. The lines are unchanged, every grep
  # still matches — and markdown then folds the table into the bold paragraph, so
  # GitHub renders the histogram as literal pipe-text. The same gap lets the whole
  # block be MOVED after the convergence assessment, contradicting the documented
  # order (progress table -> histogram -> assessment).
  #
  # The expectation is a HEREDOC compared with `diff`, not an inline
  # `[ x = y ]` literal: the block under test contains a blank line, and a
  # multi-line quoted literal containing one desyncs the repo inert-assertion
  # scanner, which then refuses to scan the rest of this file. A heredoc body is
  # payload to that scanner, and `diff -u` names the offending line rather than
  # dumping both blocks.
  classed_status
  run zsh "$S" --status "$ST" --format summary --grants 1
  [ "$status" -eq 0 ]
  # a FIXED-LENGTH slice from the heading, not a range ending at the first blank
  # line — the blank line IS the framing under test, so a `/^$/` terminator would
  # end the slice on the very byte the mutation deletes and the assertion would
  # compare one line against one line whatever happened.
  printf '%s\n' "$output" \
    | awk '/^\*\*Blocker classes \(last two rounds\)\*\*$/{n=6} n-->0' > "$BATS_TEST_TMPDIR/hist-got.txt"
  cat > "$BATS_TEST_TMPDIR/hist-want.txt" <<'EOF'
**Blocker classes (last two rounds)**

| Round | new_defect | incomplete_propagation | under_assertion |
|---|---|---|---|
| 3 | 1 | 1 | 0 |
| 4 | 0 | 2 | 1 |
EOF
  diff -u "$BATS_TEST_TMPDIR/hist-want.txt" "$BATS_TEST_TMPDIR/hist-got.txt"

  # ...and it sits BETWEEN the round table and the convergence assessment, which
  # is the order the skill documents. Line numbers, so a move is caught even
  # though all three sections would still be present.
  local ln_hist ln_assess
  ln_hist="$(printf '%s\n' "$output" | grep -n '^\*\*Blocker classes (last two rounds)\*\*$' | head -1 | cut -d: -f1)"
  ln_assess="$(printf '%s\n' "$output" | grep -n 'Blocking findings by round:' | head -1 | cut -d: -f1)"
  [ -n "$ln_hist" ] && [ -n "$ln_assess" ] && [ "$ln_hist" -lt "$ln_assess" ]
}

# --- #1498: the consumed auto-continue in the convergence assessment ----------
#
# Since #1498 an all-ambiguous carried set does not reach a human the first
# time — the loop takes that round itself. So an escalation a human IS reading
# may already have spent one, and the assessment has to say so: without it the
# false-trip sentence beside it ("those blockers may be new, not stuck") reads
# as "so just grant a round", which is exactly the advice the repeat ambiguous
# match has already falsified.
pft_status() {   # $1 = the auto-continue count, $2 = the status (default: no-convergence)
  cat > "$ST" <<EOF
{"status":"${2:-ESCALATE_NO_CONVERGENCE}","rounds":3,"max_rounds":5,
 "possible_false_trip_auto_continues":$1,
 "history":[{"round":1,"blocking":1,"conflicts":0,"non_converging":false},
            {"round":2,"blocking":1,"conflicts":0,"non_converging":true},
            {"round":3,"blocking":1,"conflicts":0,"non_converging":true}],
 "round_changelists":[
   {"round":1,"summary":{"critical":0,"high":1,"low":0},"blocking":[{"priority":"High","dimension":"tests","file":"a.py","line":5,"title":"unquoted variable in the matcher","non_converging":false}]},
   {"round":2,"summary":{"critical":0,"high":1,"low":0},"blocking":[{"priority":"High","dimension":"tests","file":"a.py","line":8,"title":"unquoted variable in the dispatcher","non_converging":true,"possible_false_trip":true,"matched_prior":{"line":5,"title":"unquoted variable in the matcher"}}]},
   {"round":3,"summary":{"critical":0,"high":1,"low":0},"blocking":[{"priority":"High","dimension":"tests","file":"a.py","line":11,"title":"unquoted variable in the resolver","non_converging":true,"possible_false_trip":true,"matched_prior":{"line":8,"title":"unquoted variable in the dispatcher"}}]}],
 "final_changelist":{"blocking":[{"priority":"High","dimension":"tests","file":"a.py","line":11,"title":"unquoted variable in the resolver","non_converging":true,"possible_false_trip":true,"matched_prior":{"line":8,"title":"unquoted variable in the dispatcher"}}]}}
EOF
}

@test "#1498 tc-corner-escalation-names-consumed-auto-continue: the assessment names it, the grant figure is unchanged" {
  pft_status 1
  run zsh "$S" --status "$ST" --format summary --grants 2
  [ "$status" -eq 0 ]
  local out="$output"
  echo "$out" | grep -q 'already auto-continued 1 round(s) on an all-ambiguous carried set (#1498)'
  echo "$out" | grep -q 'without consuming a grant'
  # ...and it states the RULE that ends the auto-continue
  echo "$out" | grep -q 'ambiguous-matched again escalates'
  # an auto-continue is NOT a grant: the soft-cap figure reports only --grants
  echo "$out" | grep -q 'Grants consumed: 2 (soft cap 5)'
  run ! grep -q 'Grants consumed: 3' <<< "$out"
}

@test "#1498 the sentence never asserts WHY this run ended — it renders on every status" {
  # The assessment block renders for every status the script accepts, and the
  # counter is per-RUN, so a run that auto-continued at round 2 and then
  # exhausted its budget carries the count into BUDGET_EXHAUSTED. A causal claim
  # there ("...which is what happened here") would tell the human at the grant
  # prompt that a blocker recurred ambiguously when the budget simply ran out.
  pft_status 1 BUDGET_EXHAUSTED
  run zsh "$S" --status "$ST" --format summary --grants 2
  [ "$status" -eq 0 ]
  local out="$output"
  echo "$out" | grep -q 'already auto-continued 1 round(s) on an all-ambiguous carried set (#1498)'
  echo "$out" | grep -q 'Grants consumed: 2 (soft cap 5)'
  run ! grep -q 'which is what happened here' <<< "$out"
  # ...and the same on a CONVERGED status, which the block also renders for
  pft_status 1 CONVERGED
  run zsh "$S" --status "$ST" --format summary
  [ "$status" -eq 0 ]
  out="$output"
  echo "$out" | grep -q 'already auto-continued 1 round(s) on an all-ambiguous carried set (#1498)'
  run ! grep -q 'which is what happened here' <<< "$out"
}

@test "#1498 a run that never auto-continued says nothing about it" {
  pft_status 0
  run zsh "$S" --status "$ST" --format summary --grants 2
  [ "$status" -eq 0 ]
  # the pre-existing possible-false-trip sentence is still there, so this is a
  # test of the NEW sentence being conditional, not of the block going dark
  local out="$output"
  echo "$out" | grep -q 'look like line-proximity false trips'
  run ! grep -q '1498' <<< "$out"
  run ! grep -q 'auto-continued' <<< "$out"
}

@test "#1498 a status file predating the key reads as a run that never auto-continued" {
  # Always-present is the loop's contract, but the escalation is also run over
  # kept status files from earlier runs — `// 0` is what keeps those readable.
  pft_status 1
  jq 'del(.possible_false_trip_auto_continues)' "$ST" > "$ST.old" && mv "$ST.old" "$ST"
  run zsh "$S" --status "$ST" --format summary --grants 2
  [ "$status" -eq 0 ]
  # captured before the `run !` below, which replaces $output with grep's
  local out="$output"
  echo "$out" | grep -q 'Grants consumed: 2 (soft cap 5)'
  run ! grep -q '1498' <<< "$out"
}

@test "#1498 the comment form carries the sentence too, not just the summary" {
  # The assessment block is shared by both renders, and the autonomous path only
  # ever produces the comment — so a human reading THAT must see the same fact.
  pft_status 2
  run zsh "$S" --status "$ST" --issue 1498
  [ "$status" -eq 0 ]
  echo "$output" | grep -q 'already auto-continued 2 round(s) on an all-ambiguous carried set (#1498)'
  echo "$output" | grep -q '<!-- review-loop-escalation: ESCALATE_NO_CONVERGENCE -->'
}

# --- #1481: every value flag is guarded ---------------------------------------
# A bare `$2` under `nounset` aborted a trailing value flag with zsh's raw
# "parameter not set" and exit 1 — the code this script reserves for an
# unreadable status JSON — and a flag-shaped value was silently taken as the
# value. All six value flags, all three arms of the guard. The guard runs in the
# parse loop, before the status file is read, so no status file is needed.

@test "#1481 a value flag given last is a usage error (exit 2), not zsh's raw nounset abort" {
  local f
  for f in --status --issue --branch --compare-url --format --grants; do
    run --separate-stderr zsh "$S" "$f"
    [ "$status" -eq 2 ] || { echo "$f last: expected 2, got $status"; return 1; }
    [ -z "$output" ] || { echo "$f last: stdout not empty"; return 1; }
    contains "$stderr" "build-escalation: $f requires a value" \
      || { echo "$f last: wrong diagnostic: $stderr"; return 1; }
    lacks "$stderr" "parameter not set" || { echo "$f last: raw nounset abort"; return 1; }
  done
}

@test "#1481 a value flag followed by another flag is a usage error naming that flag" {
  local f
  for f in --status --issue --branch --compare-url --format --grants; do
    run --separate-stderr zsh "$S" "$f" --issue 7
    [ "$status" -eq 2 ] || { echo "$f --issue: expected 2, got $status"; return 1; }
    [ -z "$output" ] || { echo "$f --issue: stdout not empty"; return 1; }
    contains "$stderr" "build-escalation: $f requires a value (got the flag --issue)" \
      || { echo "$f --issue: wrong diagnostic: $stderr"; return 1; }
  done
}

@test "#1481 an explicit empty value is a usage error (exit 2)" {
  local f
  for f in --status --issue --branch --compare-url --format --grants; do
    run --separate-stderr zsh "$S" "$f" ""
    [ "$status" -eq 2 ] || { echo "$f '': expected 2, got $status"; return 1; }
    [ -z "$output" ] || { echo "$f '': stdout not empty"; return 1; }
    contains "$stderr" "build-escalation: $f requires a non-empty value" \
      || { echo "$f '': wrong diagnostic: $stderr"; return 1; }
  done
}

@test "#1481 an unset --branch no longer swallows --compare-url into the branch name" {
  # The issue's realistic shape: `--branch $VAR` with VAR unset. Before the
  # guard a trailing `--compare-url` became the branch name and the comment
  # rendered at exit 0 with no URL; now it refuses before anything renders.
  cat > "$ST" <<'EOF'
{"status":"BUDGET_EXHAUSTED","rounds":3,"max_rounds":3,"history":[],"final_changelist":{"blocking":[]}}
EOF
  run --separate-stderr zsh "$S" --status "$ST" --branch --compare-url
  [ "$status" -eq 2 ]
  [ -z "$output" ]
  contains "$stderr" "build-escalation: --branch requires a value (got the flag --compare-url)"
}

# --- the convergence verdict (#2576) ------------------------------------------
#
# One judgement read by both the attended grant prompt and the unattended
# automatic grant. vstat builds a status from a per-round list of blocking
# items: `n` plain new blockers, plus the last round's own items when given.

# vstat <status> <counts-json-array> [<last-round-blocking-json>]
vstat() {
  jq -n --arg st "$1" --argjson counts "$2" --argjson last "${3:-null}" '
    def plain(n): [range(n) | {priority:"Warning", dimension:"bugs", file:"a.py", line:., title:"t\(.)", non_converging:false}];
    ($counts | length) as $n
    | {status:$st, rounds:$n, max_rounds:5,
       history:[range($n) as $i | {round:($i+1), blocking:$counts[$i], conflicts:0}],
       round_changelists:[range($n) as $i
         | {round:($i+1),
            blocking:(if ($i == $n - 1) and ($last != null) then $last else plain($counts[$i]) end)}],
       final_changelist:{blocking:[]}}' > "$ST"
}

verdict() {
  run --separate-stderr zsh "$S" --status "$ST" --format verdict
  [ "$status" -eq 0 ] || { echo "verdict exited $status: $stderr"; return 1; }
}

@test "#2576 verdict PASSES on a falling series with nothing carried and no CRITICAL" {
  vstat BUDGET_EXHAUSTED '[17,2,0,7,4]'
  verdict
  [ "$(jq -c '{converging, failures, trend}' <<<"$output")" = '{"converging":true,"failures":[],"trend":"improving"}' ]
  # it is ONE JSON object and nothing else
  [ "$(grep -c '' <<<"$output")" -eq 1 ]
}

@test "#2576 verdict fails on trend: the #2122 series ending 4 -> 5, and 2 -> 0 -> 7" {
  vstat BUDGET_EXHAUSTED '[17,2,0,7,4,5]'
  verdict
  [ "$(jq -c '{converging, failures}' <<<"$output")" = '{"converging":false,"failures":["trend"]}' ]
  vstat ESCALATE_NO_CONVERGENCE '[2,0,7]'
  verdict
  [ "$(jq -c '.failures' <<<"$output")" = '["trend"]' ]
  # a flat series is not falling either
  vstat BUDGET_EXHAUSTED '[3,3]'
  verdict
  [ "$(jq -c '.failures' <<<"$output")" = '["trend"]' ]
}

@test "#2576 verdict fails as stuck on a carried blocker that is not a flagged false trip" {
  vstat ESCALATE_NO_CONVERGENCE '[3,1]' '[{"priority":"Warning","dimension":"tests","file":"b.py","line":3,"title":"s","non_converging":true}]'
  verdict
  [ "$(jq -c '{converging, failures, carried}' <<<"$output")" = '{"converging":false,"failures":["stuck"],"carried":1}' ]
}

@test "#2576 a carried match flagged possible_false_trip is not stuck" {
  vstat ESCALATE_NO_CONVERGENCE '[3,1]' '[{"priority":"Warning","dimension":"tests","file":"b.py","line":3,"title":"s","non_converging":true,"possible_false_trip":true}]'
  verdict
  [ "$(jq -c '{converging, failures, false_trips}' <<<"$output")" = '{"converging":true,"failures":[],"false_trips":1}' ]
}

@test "#2576 an unstamped last round cannot show nothing is stuck, so it fails as stuck" {
  vstat BUDGET_EXHAUSTED '[3,1]' '[{"priority":"Warning","dimension":"tests","file":"b.py","line":3,"title":"s"}]'
  verdict
  [ "$(jq -c '{failures, carried}' <<<"$output")" = '{"failures":["stuck"],"carried":null}' ]
}

@test "#2576 verdict fails as critical when the last round has a Critical open" {
  vstat BUDGET_EXHAUSTED '[3,1]' '[{"priority":"Critical","dimension":"bugs","file":"c.py","line":9,"title":"c","non_converging":false}]'
  verdict
  [ "$(jq -c '{failures, critical}' <<<"$output")" = '{"failures":["critical"],"critical":1}' ]
}

@test "#2576 verdict fails as too-few-rounds on a single round" {
  vstat ESCALATE_NO_CONVERGENCE '[2]'
  verdict
  [ "$(jq -c '{converging, failures, trend}' <<<"$output")" = '{"converging":false,"failures":["too-few-rounds"],"trend":null}' ]
}

@test "#2576 every failing condition is listed, in order" {
  vstat BUDGET_EXHAUSTED '[1,2]' '[{"priority":"Critical","dimension":"bugs","file":"c.py","line":9,"title":"c","non_converging":true},{"priority":"Warning","dimension":"bugs","file":"d.py","line":1,"title":"d","non_converging":false}]'
  verdict
  [ "$(jq -c '.failures' <<<"$output")" = '["trend","stuck","critical"]' ]
}

@test "#2576 the attended summary names the verdict and recommends +3 only when it passes" {
  vstat BUDGET_EXHAUSTED '[4,2]'
  run zsh "$S" --status "$ST" --format summary
  [ "$status" -eq 0 ]
  contains "$output" "**Convergence verdict:** passes (falling, nothing stuck, no CRITICAL) — **+3 rounds** is the recommended option."
  vstat BUDGET_EXHAUSTED '[2,4]'
  run zsh "$S" --status "$ST" --format summary
  [ "$status" -eq 0 ]
  contains "$output" "**Convergence verdict:** fails (trend) — more rounds alone are not recommended; give guidance, waive or stop."
  run grep -cF '+3 rounds** is the recommended option' <<<"$output"
  [ "$status" -eq 1 ]
}

@test "#2576 --format accepts verdict and still refuses anything else" {
  vstat BUDGET_EXHAUSTED '[4,2]'
  run --separate-stderr zsh "$S" --status "$ST" --format json
  [ "$status" -eq 2 ]
  [ -z "$output" ]
  contains "$stderr" "--format must be 'comment', 'summary', 'verdict', 'clean-stop', 'guidance' or 'drafted-guidance'"
}

@test "#2576 the extension recommends +3 only on a passing verdict, and the escalation shard grants automatically" {
  local ext esc
  ext="$(tr '\n' ' ' < "$REPO_ROOT/development/skills/resolve-issue/reference/interactive/extension.md" | tr -s ' ')"
  esc="$(tr '\n' ' ' < "$REPO_ROOT/development/skills/resolve-issue/reference/escalation.md" | tr -s ' ')"
  contains "$ext" "Step 1's summary ends with a **Convergence verdict** line, the same verdict the unattended automatic grant reads (\`build-escalation.zsh --format verdict\`)."
  contains "$ext" '**The convergence verdict decides the recommendation (#2576).** Step 1'"'"'s summary ends'
  contains "$ext" 'In step 2, mark **Grant +3 rounds** on `BUDGET_EXHAUSTED` as recommended only when that line reads *passes*. When it fails, recommend no bare-rounds option, and name the failing conditions the line lists.'
  contains "$ext" 'A human grant is recorded with `record-grant.zsh --source human`, the default.'
  contains "$esc" '**Every run first tries an automatic grant (#2576, #3541).** On a `BUDGET_EXHAUSTED` or `ESCALATE_NO_CONVERGENCE` exit, in mode `attended` as in mode `unattended`, run `build-escalation.zsh --status <status.json> --format verdict --work-dir <work-dir>` before any comment and before any question. On `"converging": true`, run `record-grant.zsh --work-dir <work-dir> --status <status.json> --add 3 --source automatic`.'
  contains "$esc" 'Then, exactly as a human grant does (step 5 in `reference/interactive/extension-grant.md`, with its amendments in `reference/interactive/extension-ceiling.md`: the run'"'"'s `loop_args` and `--carry-accounting`), apply one fix pass and take the next round'"'"'s boundary, resuming with `--max-rounds` set to the ceiling `record-grant.zsh` echoed, and never prompt: no question is asked for a round the run grants itself. Another `BUDGET_EXHAUSTED` or `ESCALATE_NO_CONVERGENCE` comes back to this paragraph, never to the extension'"'"'s steps 1–2.'
  contains "$esc" 'A failing verdict first tries the rung-bought grant in the next paragraph. `record-grant.zsh`'"'"'s exit 3 (no headroom under its cap of 2 × the original `--max-rounds`, the critical line) takes the clean stop below on an unattended run, and the interactive extension at the critical line on an attended one.'
  contains "$(tr '\n' ' ' < "$REPO_ROOT/development/skills/resolve-issue/SKILL.md" | tr -s ' ')" '`BUDGET_EXHAUSTED` and `ESCALATE_NO_CONVERGENCE` first try the automatic grants (#2576, #3541), in every session mode, and only then, on an interactive run (mode `attended`, §0a'"'"'s `resolve-session.zsh`), enter the **interactive extension** before any comment; on an unattended run they take the clean stop (#2579) instead of the terminal. `ESCALATE_CONFLICT` and `ESCALATE_AMBIGUOUS` go straight to the typed comment.'
}

# --- #2579: the clean-stop comment --------------------------------------------

@test "#2579 clean-stop, verdict-failed arm: names the failing conditions, the history and the resume command, and offers no options" {
  vstat BUDGET_EXHAUSTED '[2,4]'
  run --separate-stderr zsh "$S" --status "$ST" --format clean-stop --issue 77 --branch feat/77-x \
    --work-dir /home/u/.claude/resolve-issue/o-r/77/work-dir
  [ "$status" -eq 0 ]
  echo "$output" | grep -qxF -- '## 🛑 Review loop clean stop — `BUDGET_EXHAUSTED`'
  echo "$output" | grep -qxF -- '- **trend** — the last round'"'"'s blocking count is not below the round before it'
  [ "$(echo "$output" | grep -c -- '^- \*\*cap\*\*')" -eq 0 ]
  echo "$output" | grep -qxF -- '**Round history** (2/5 rounds)'
  echo "$output" | grep -qxF -- '- Round 2: 4 blocking, 0 conflict(s)'
  echo "$output" | grep -qxF -- '/development:resolve-issue 77 --resume'
  echo "$output" | grep -qxF -- '_Kept review-loop state: `/home/u/.claude/resolve-issue/o-r/77/work-dir`._'
  echo "$output" | grep -qxF -- '_Diff so far is on branch `feat/77-x` — pushed for review, **no PR opened**._'
  echo "$output" | grep -qxF -- '<!-- review-loop-clean-stop: BUDGET_EXHAUSTED -->'
  echo "$output" | grep -qxF -- 'This unattended run could not converge, so it **stopped cleanly**: no PR, `main` untouched, and the review loop'"'"'s state kept so an attended session can continue from round 2.'
  echo "$output" | grep -qxF -- 'It checks out the branch and continues the loop from round 2 through the interactive extension, where you grant rounds, give guidance or stop. A plain re-run starts fresh.'
  echo "$output" | grep -qxF -- '**Per-round progress**'
  # a clean stop is not the escalation comment: no options list, no escalation marker
  [ "$(echo "$output" | grep -c -- 'How to proceed')" -eq 0 ]
  [ "$(echo "$output" | grep -c -- 'review-loop-escalation')" -eq 0 ]
  # the procedure always passes --compare-url (escalation.md step 3): the branch is a link
  run --separate-stderr zsh "$S" --status "$ST" --format clean-stop --issue 77 --branch feat/77-x \
    --compare-url https://github.com/o/r/tree/feat/77-x --work-dir /home/u/.claude/resolve-issue/o-r/77/work-dir
  [ "$status" -eq 0 ]
  echo "$output" | grep -qxF -- '_Diff so far: [`feat/77-x`](https://github.com/o/r/tree/feat/77-x) — pushed for review, **no PR opened**._'
  [ "$(echo "$output" | grep -c -- 'Diff so far is on branch')" -eq 0 ]
}

@test "#2579 clean-stop renders the remaining blockers and the class histogram, and a placeholder resume command without --issue" {
  jq -n '{status:"BUDGET_EXHAUSTED", rounds:2, max_rounds:5,
    history:[{round:1,blocking:2,conflicts:0},{round:2,blocking:2,conflicts:0}],
    round_changelists:[
      {round:1, blocking:[{priority:"Warning",dimension:"bugs",file:"a.py",line:1,title:"t1",class:"new_defect"},
                          {priority:"Warning",dimension:"bugs",file:"a.py",line:2,title:"t2",class:"under_assertion"}]},
      {round:2, blocking:[{priority:"Critical",dimension:"bugs",file:"a.py",line:9,title:"unchecked index",class:"incomplete_propagation"},
                          {priority:"Warning",dimension:"tests",file:"t.py",line:3,title:"weak assert",class:"under_assertion"}]}],
    final_changelist:{blocking:[{priority:"Critical",dimension:"bugs",file:"a.py",line:9,title:"unchecked index"},
                                {priority:"High",dimension:"tests",file:"t.py",line:3,title:"weak assert"}]}}' > "$ST"
  run --separate-stderr zsh "$S" --status "$ST" --format clean-stop
  [ "$status" -eq 0 ]
  echo "$output" | grep -qxF -- '**Remaining blockers**'
  echo "$output" | grep -qxF -- '- `a.py:9` [bugs/Critical] unchecked index'
  echo "$output" | grep -qxF -- '**Blocker classes (last two rounds)**'
  echo "$output" | grep -qxF -- '| 2 | 0 | 1 | 1 |'
  echo "$output" | grep -qxF -- '/development:resolve-issue <N> --resume'
}

@test "#2579 clean-stop with --cap-reached on a failing verdict lists the failing conditions, then cap" {
  vstat BUDGET_EXHAUSTED '[2,4]'
  run --separate-stderr zsh "$S" --status "$ST" --format clean-stop --issue 77 --cap-reached
  [ "$status" -eq 0 ]
  [ "$(echo "$output" | grep -E '^- \*\*(too-few-rounds|trend|stuck|critical|cap)\*\*' | cut -d'*' -f3 | tr '\n' ' ')" = "trend cap " ]
}

@test "#2579 clean-stop names every failing condition, in the verdict's order" {
  vstat ESCALATE_NO_CONVERGENCE '[3]' '[{"priority":"Critical","dimension":"bugs","file":"a.py","line":1,"title":"x","non_converging":true}]'
  run --separate-stderr zsh "$S" --status "$ST" --format clean-stop --issue 77
  [ "$status" -eq 0 ]
  [ "$(echo "$output" | grep -E '^- \*\*(too-few-rounds|trend|stuck|critical|cap)\*\*' | cut -d'*' -f3 | tr '\n' ' ')" = "too-few-rounds stuck critical " ]
  echo "$output" | grep -qxF -- '<!-- review-loop-clean-stop: ESCALATE_NO_CONVERGENCE -->'
}

@test "#2579 clean-stop, cap arm: a passing verdict is refused without --cap-reached and names the cap with it" {
  vstat BUDGET_EXHAUSTED '[4,2]'
  run --separate-stderr zsh "$S" --status "$ST" --format clean-stop --issue 77
  [ "$status" -eq 2 ]
  [ -z "$output" ]
  contains "$stderr" "the convergence verdict passes, so this run takes the automatic grant, not a clean stop"
  run --separate-stderr zsh "$S" --status "$ST" --format clean-stop --issue 77 --cap-reached
  [ "$status" -eq 0 ]
  echo "$output" | grep -qxF -- '- **cap** — the automatic grants reached their cap of 2 × the original `--max-rounds`, so no more rounds can be granted unattended'
  [ "$(echo "$output" | grep -cE '^- \*\*(too-few-rounds|trend|stuck|critical)\*\*')" -eq 0 ]
}

@test "#2579 clean-stop refuses every other status, and its flags are refused on the other formats" {
  local st
  for st in ESCALATE_CONFLICT ESCALATE_AMBIGUOUS CONVERGED; do
    vstat "$st" '[2,4]'
    run --separate-stderr zsh "$S" --status "$ST" --format clean-stop --cap-reached
    [ "$st: $status" = "$st: 2" ]
    [ -z "$output" ]
    contains "$stderr" "a clean stop is only for BUDGET_EXHAUSTED or ESCALATE_NO_CONVERGENCE (got: $st)"
  done
  vstat BUDGET_EXHAUSTED '[2,4]'
  run --separate-stderr zsh "$S" --status "$ST" --cap-reached
  [ "$status" -eq 2 ]
  contains "$stderr" "--cap-reached is for --format clean-stop or summary only"
  run --separate-stderr zsh "$S" --status "$ST" --format verdict --cap-reached
  [ "$status" -eq 2 ]
  contains "$stderr" "--cap-reached is for --format clean-stop or summary only"
  # summary takes --work-dir since #3541 (the critical line reads its ledger)
  run --separate-stderr zsh "$S" --status "$ST" --work-dir /tmp/x
  [ "$status" -eq 2 ]
  contains "$stderr" "--work-dir is for --format clean-stop, verdict, guidance, drafted-guidance or summary only"
}

@test "#2579 clean-stop never posts the expanded home directory: a path under HOME is printed as ~/" {
  vstat BUDGET_EXHAUSTED '[2,4]'
  # under HOME: folded
  run --separate-stderr env HOME=/Users/someone zsh "$S" --status "$ST" --format clean-stop --issue 77 \
    --work-dir /Users/someone/.claude/resolve-issue/o-r/77/work-dir
  [ "$status" -eq 0 ]
  echo "$output" | grep -qxF -- '_Kept review-loop state: `~/.claude/resolve-issue/o-r/77/work-dir`._'
  [ "$(echo "$output" | grep -c -- '/Users/someone')" -eq 0 ]
  # a sibling directory sharing HOME as a string prefix is not under it
  run --separate-stderr env HOME=/Users/someone zsh "$S" --status "$ST" --format clean-stop --issue 77 \
    --work-dir /Users/someone2/.claude/x
  echo "$output" | grep -qxF -- '_Kept review-loop state: `/Users/someone2/.claude/x`._'
  # a glob character in HOME matches only itself
  run --separate-stderr env 'HOME=/Users/a[b]' zsh "$S" --status "$ST" --format clean-stop --issue 77 \
    --work-dir '/Users/a[b]/.claude/x'
  echo "$output" | grep -qxF -- '_Kept review-loop state: `~/.claude/x`._'
  run --separate-stderr env 'HOME=/Users/a[b]' zsh "$S" --status "$ST" --format clean-stop --issue 77 \
    --work-dir /Users/ab/.claude/x
  echo "$output" | grep -qxF -- '_Kept review-loop state: `/Users/ab/.claude/x`._'
}

# --- #3076: the self-guided retry ---------------------------------------------
#
# A `stuck` verdict on an otherwise falling run with no Critical, whose every
# carried blocker has a suggested_fix, buys one automatic +3 per run. The
# verdict reads the run's grant ledger (once per run) from --work-dir.

# carried <suggested_fix> [<priority>] -> one carried last-round blocker
carried() {
  jq -nc --arg fix "$1" --arg p "${2:-High}" \
    '[{priority:$p, dimension:"tests", file:"b.zsh", line:3, title:"weak assert",
       description:"the case checks nothing", suggested_fix:$fix, non_converging:true}]'
}

sg() {   # sg -> runs the verdict against the work-dir $WD
  run --separate-stderr zsh "$S" --status "$ST" --format verdict --work-dir "$WD"
  [ "$status" -eq 0 ] || { echo "verdict exited $status: $stderr"; return 1; }
}

setup_wd() { WD="$BATS_TEST_TMPDIR/wd"; mkdir -p "$WD"; }

@test "#3076 the self-guided retry fires: stuck alone, falling, no Critical, every carried blocker with a suggested_fix" {
  setup_wd
  vstat ESCALATE_NO_CONVERGENCE '[9,1]' "$(carried 'Pin the exact output line.')"
  sg
  [ "$(jq -c '{converging, failures}' <<<"$output")" = '{"converging":false,"failures":["stuck"]}' ]
  [ "$(jq -c '.self_guided' <<<"$output")" = '{"eligible":true,"refusals":[],"used":0}' ]
}

@test "#3076 the retry refuses when the trend is not falling" {
  setup_wd
  vstat ESCALATE_NO_CONVERGENCE '[1,1]' "$(carried 'Pin the exact output line.')"
  sg
  [ "$(jq -c '.failures' <<<"$output")" = '["trend","stuck"]' ]
  [ "$(jq -c '.self_guided | {eligible, refusals}' <<<"$output")" = '{"eligible":false,"refusals":["trend"]}' ]
  # a single round has no trend at all: refused the same way
  vstat ESCALATE_NO_CONVERGENCE '[1]' "$(carried 'Pin the exact output line.')"
  sg
  [ "$(jq -c '.self_guided.refusals' <<<"$output")" = '["trend"]' ]
}

@test "#3076 the retry refuses on a carried Critical" {
  setup_wd
  vstat ESCALATE_NO_CONVERGENCE '[9,1]' "$(carried 'Guard the index.' Critical)"
  # the summary counts none, so only the carried-Critical clause can refuse
  jq '.round_changelists[-1].summary = {critical: 0}' "$ST" > "$ST.tmp" && mv "$ST.tmp" "$ST"
  sg
  [ "$(jq -c '.self_guided | {eligible, refusals}' <<<"$output")" = '{"eligible":false,"refusals":["critical"]}' ]
}

@test "#3076 the retry refuses on a Critical the summary counts even when no carried blocker is one" {
  setup_wd
  vstat ESCALATE_NO_CONVERGENCE '[9,1]' "$(carried 'Pin it.')"
  jq '.round_changelists[-1].summary = {critical: 1}' "$ST" > "$ST.tmp" && mv "$ST.tmp" "$ST"
  sg
  [ "$(jq -c '.self_guided.refusals' <<<"$output")" = '["critical"]' ]
}

@test "#3076 the retry refuses when a carried blocker has no suggested_fix, a blank one included" {
  setup_wd
  vstat ESCALATE_NO_CONVERGENCE '[9,1]' "$(carried '')"
  sg
  [ "$(jq -c '.self_guided | {eligible, refusals}' <<<"$output")" = '{"eligible":false,"refusals":["no-suggested-fix"]}' ]
  vstat ESCALATE_NO_CONVERGENCE '[9,1]' "$(carried '   ')"
  sg
  [ "$(jq -c '.self_guided.refusals' <<<"$output")" = '["no-suggested-fix"]' ]
  # an absent key is the same as an empty one
  vstat ESCALATE_NO_CONVERGENCE '[9,1]' '[{"priority":"Warning","dimension":"tests","file":"b.zsh","line":3,"title":"w","non_converging":true}]'
  sg
  [ "$(jq -c '.self_guided.refusals' <<<"$output")" = '["no-suggested-fix"]' ]
}

@test "#3076 the retry refuses a second time: a guided line in the ledger means the run already took it" {
  setup_wd
  vstat ESCALATE_NO_CONVERGENCE '[9,1]' "$(carried 'Pin the exact output line.')"
  printf '%s\n' '{"source":"automatic","add":3,"ceiling":8,"original_max_rounds":5}' > "$WD/grants.jsonl"
  sg
  # an unguided automatic grant does not use the retry up
  [ "$(jq -c '.self_guided' <<<"$output")" = '{"eligible":true,"refusals":[],"used":0}' ]
  printf '%s\n' '{"source":"automatic","add":3,"ceiling":8,"original_max_rounds":5,"guided":true}' >> "$WD/grants.jsonl"
  sg
  [ "$(jq -c '.self_guided' <<<"$output")" = '{"eligible":false,"refusals":["already-retried"],"used":1}' ]
}

@test "#3076 the retry refuses without --work-dir, on an unstamped round, and when stuck is not a failure" {
  vstat ESCALATE_NO_CONVERGENCE '[9,1]' "$(carried 'Pin it.')"
  verdict
  [ "$(jq -c '.self_guided' <<<"$output")" = '{"eligible":false,"refusals":["no-work-dir"],"used":null}' ]
  setup_wd
  vstat BUDGET_EXHAUSTED '[3,1]' '[{"priority":"Warning","dimension":"tests","file":"b.py","line":3,"title":"s","suggested_fix":"x"}]'
  sg
  [ "$(jq -c '.self_guided.refusals' <<<"$output")" = '["unstamped"]' ]
  # a passing verdict needs no retry
  vstat BUDGET_EXHAUSTED '[4,2]'
  sg
  [ "$(jq -c '.self_guided.refusals' <<<"$output")" = '["not-stuck"]' ]
}

@test "#3076 a flagged possible false trip is not a carried blocker, so its missing fix refuses nothing" {
  setup_wd
  vstat ESCALATE_NO_CONVERGENCE '[9,2]' "$(jq -c '. + [{priority:"Warning",dimension:"bugs",file:"d.zsh",line:8,title:"other",non_converging:true,possible_false_trip:true}]' <<<"$(carried 'Pin it.')")"
  sg
  [ "$(jq -c '.self_guided.eligible' <<<"$output")" = 'true' ]
}

@test "#3076 the guidance is assembled from the carried findings, marked automatic, and asks to re-judge a park" {
  setup_wd
  vstat ESCALATE_NO_CONVERGENCE '[9,2]' "$(jq -c '. + [{priority:"Warning",dimension:"bugs",file:"e.zsh",line:2,title:"new one",suggested_fix:"not carried",non_converging:false}]' <<<"$(carried 'Pin the exact output line.')")"
  printf '%s\n' '- parked: weak assert -> #4242' > "$WD/progress.md"
  run --separate-stderr zsh "$S" --status "$ST" --format guidance --work-dir "$WD"
  [ "$status" -eq 0 ]
  [ "$(sed -n 1p <<<"$output")" = '<!-- review-loop-guidance -->' ]
  [ "$(sed -n 2p <<<"$output")" = '<!-- review-loop-guidance-source: automatic -->' ]
  echo "$output" | grep -qxF -- '1. `b.zsh:3` [tests/Warning] weak assert'
  echo "$output" | grep -qxF -- '   - Evidence: the case checks nothing'
  echo "$output" | grep -qxF -- '   - Suggested fix: Pin the exact output line.'
  echo "$output" | grep -qxF -- '   - Parked as #4242: re-judge the park before parking it again. Apply the suggested fix when an acceptance criterion of the story asks for this surface, or when the diff of the story removed behaviour that exists at its base; otherwise keep it parked and say why.'
  echo "$output" | grep -qF -- "A second stuck verdict after this retry takes the reviewers' drafted fixes as guidance where they are not spent yet (#3731), and otherwise stops the run cleanly."
  # only carried blockers are guidance: the fresh one is not
  [ "$(echo "$output" | grep -c -- 'not carried')" -eq 0 ]
  # the cap can cut or refuse the grant, so the comment names no figure for it
  [ "$(echo "$output" | grep -c -- '+3')" -eq 0 ]
  # an unparked carried blocker gets no park line
  : > "$WD/progress.md"
  run --separate-stderr zsh "$S" --status "$ST" --format guidance --work-dir "$WD"
  [ "$status" -eq 0 ]
  [ "$(echo "$output" | grep -c -- 'Parked as')" -eq 0 ]
}

@test "#3076 the guidance refuses (exit 2) when the retry is not eligible, and without --work-dir" {
  setup_wd
  vstat ESCALATE_NO_CONVERGENCE '[9,1]' "$(carried '')"
  run --separate-stderr zsh "$S" --status "$ST" --format guidance --work-dir "$WD"
  [ "$status" -eq 2 ]
  [ -z "$output" ]
  contains "$stderr" "the self-guided retry is refused (no-suggested-fix), so there is no automatic guidance to post"
  run --separate-stderr zsh "$S" --status "$ST" --format guidance
  [ "$status" -eq 2 ]
  contains "$stderr" "--format guidance needs --work-dir"
}

@test "#3076 the escalation shard grants the self-guided retry once, and a second stuck reads the drafted guidance" {
  local esc
  esc="$(tr '\n' ' ' < "$REPO_ROOT/development/skills/resolve-issue/reference/escalation.md" | tr -s ' ')"
  contains "$esc" '**A stuck run with a falling trend gets one self-guided retry (#3076).** When an unattended run'"'"'s verdict fails, the rung-bought grant above is refused and its `self_guided.eligible` is `true`, the run does not stop.'
  contains "$esc" 'build-escalation.zsh --status <status.json> --format guidance --work-dir <work-dir>'
  contains "$esc" 'record-grant.zsh --work-dir <work-dir> --status <status.json> --add 3 --source automatic --guided'
  contains "$esc" 'A second `stuck` after it finds the guided line in the ledger and is refused as `already-retried`, so the run reads the drafted guidance below and, when that is refused too, takes the clean stop.'
  contains "$esc" 'run `build-escalation.zsh --status <status.json> --format verdict --work-dir <work-dir>` before any comment and before any question.'
  contains "$esc" 'the rung-bought grant above is refused and its `self_guided.eligible` is `true`, the run does not stop.'
  contains "$esc" 'That holds only when `stuck` is the one failure, the trend is falling, no Critical is open or carried, and every carried blocker has a `suggested_fix`.'
  contains "$esc" 'Its exit 3 takes the clean stop with `--cap-reached`, and its exit 4 (the ledger already holds a guided grant) reads the drafted guidance below.'
  contains "$esc" 'Every review-loop record the run emits after the retry carries `auto_guided_retry: true`, and its `outcome` is the retry'"'"'s outcome.'
  contains "$esc" 'On `"converging": true`, run `record-grant.zsh --work-dir <work-dir> --status <status.json> --add 3 --source automatic`.'
  contains "$esc" 'It holds each carried blocker'"'"'s `suggested_fix` and evidence, tagged `<!-- review-loop-guidance-source: automatic -->`.'
  contains "$esc" 'For a parked blocker it asks the fix pass to re-judge the park against the story'"'"'s acceptance criteria and its base behaviour.'
  contains "$esc" 'Either way the guidance is never posted. 3. On its exit 0, post the file on the issue with `gh issue comment <N> --body-file`, as a human'"'"'s guidance is posted'
  contains "$esc" 'Apply one fix pass with that comment as fix context, then resume exactly as the automatic grant above does.'
  local arch
  arch="$(tr '\n' ' ' < "$REPO_ROOT/ARCHITECTURE.md" | tr -s ' ')"
  contains "$arch" 'One failing verdict is still granted (#3076): when `stuck` is its only failure, the trend is falling, no Critical is open or carried and every carried blocker has a `suggested_fix`, the verdict'"'"'s `self_guided.eligible` is `true`, and the run takes one self-guided retry.'
  contains "$arch" 'It records `record-grant.zsh --add 3 --source automatic --guided` and, only once that exits 0, posts `build-escalation.zsh --format guidance`'"'"'s comment'
  contains "$arch" 'a second `stuck` is refused as `already-retried` (and `record-grant.zsh --guided` exits 4), and the run reads `drafted_grant` (#3731) and, when that is refused too, stops cleanly.'
}

@test "#3134 a promoted stamp adds no Promoted column and no (promoted) suffix: the escalation is byte-identical to the unstamped one" {
  # The promotion labels are retired with the loop's --promote. A status file an
  # older loop wrote with `promoted: true` items renders exactly as the same
  # status file without the stamp, in both formats and on both blocker arms.
  local plain="$BATS_TEST_TMPDIR/plain.json" st fmt a b
  for st in ESCALATE_NO_CONVERGENCE BUDGET_EXHAUSTED; do
    jq -n --arg st "$st" '{status:$st, rounds:2, max_rounds:2,
      history:[{round:1,blocking:1,conflicts:0,non_converging:false},
               {round:2,blocking:1,conflicts:0,non_converging:true}],
      round_changelists:[{round:1,summary:{critical:0,high:1,low:0},
          blocking:[{priority:"High",dimension:"code_quality",file:"a.py",line:3,title:"magic number",promoted:true,non_converging:false}]},
        {round:2,summary:{critical:0,high:1,low:0},
          blocking:[{priority:"High",dimension:"code_quality",file:"a.py",line:3,title:"magic number",promoted:true,non_converging:true,
                     matched_prior:{line:3,title:"magic number"}}]}],
      final_changelist:{blocking:[{priority:"High",dimension:"code_quality",file:"a.py",line:3,title:"magic number",promoted:true,non_converging:true,
                     matched_prior:{line:3,title:"magic number"}}]}}' > "$ST"
    jq '(.round_changelists[].blocking[], .final_changelist.blocking[]) |= del(.promoted)' "$ST" > "$plain"
    for fmt in comment summary; do
      run zsh "$S" --status "$ST" --issue 3134 --format "$fmt"
      [ "$status" -eq 0 ]
      a="$output"
      run zsh "$S" --status "$plain" --issue 3134 --format "$fmt"
      [ "$status" -eq 0 ]
      b="$output"
      [ "$a" = "$b" ]
      [ "$(grep -ci 'promoted' <<< "$a")" -eq 0 ]
      grep -qF -- '| Round | Critical | Warning | Suggestion | New | Carried | Fixed since prior |' <<< "$a"
      grep -qF -- '`a.py:3` [code_quality/Warning] magic number' <<< "$a"
    done
  done
}

# --- settled parks (#3560) -----------------------------------------------------
#
# A park a human settled is not a carried blocker. Below Critical, the
# consolidator lists its re-raise under the last changelist's `parked`; a
# Critical stays in `blocking`, stamped `parked_issue`.

# settled_status <status> -> a two-round run whose last round holds one carried
# unsettled park, one settled Critical, and two settled parks below Critical
settled_status() {
  jq -n --arg st "$1" '
    [{priority:"High", dimension:"tests", file:"b.zsh", line:3, title:"weak assert",
      description:"the case checks nothing", suggested_fix:"Pin the exact output line.", non_converging:true},
     {priority:"Critical", dimension:"security", file:"src/token.ts", line:3, title:"Token logged in plain text",
      description:"d", suggested_fix:"Redact it.", non_converging:true, parked_issue:236,
      settled_by:"Is token redaction in scope?"}] as $blk
    | [{priority:"High", dimension:"bugs", file:"src/fetch.ts", line:42, title:"Retry loop has no backoff",
        issue:234, settled_by:"Is retry backoff in scope?"},
       {priority:"High", dimension:"tests", file:"src/fetch.test.ts", line:9, title:"Retry test asserts nothing",
        issue:235, settled_by:"Is retry backoff in scope?"}] as $parked
    | {status:$st, rounds:2, max_rounds:5,
       history:[{round:1, blocking:6, conflicts:0}, {round:2, blocking:2, conflicts:0, non_converging:true}],
       round_changelists:[{round:1, blocking:[range(6) | {priority:"Warning", dimension:"bugs", file:"a.py", line:., title:"t\(.)", non_converging:false}]},
                          {round:2, summary:{critical:1}, blocking:$blk, parked:$parked}],
       final_changelist:{round:2, summary:{critical:1, blocking:2, parked:2}, blocking:$blk, parked:$parked,
                         escalation_reasons:["non_converging_blocker"]}}' > "$ST"
}

@test "#3560 comment and clean-stop list settled parks below Critical as parked with their follow-up, never among the blockers" {
  local fmt st
  for st in ESCALATE_NO_CONVERGENCE BUDGET_EXHAUSTED; do
  settled_status "$st"
  for fmt in comment clean-stop; do
    echo "status: $st, format: $fmt"
    run --separate-stderr zsh "$S" --status "$ST" --issue 13 --format "$fmt"
    [ "$status" -eq 0 ]
    echo "$output" | grep -qxF -- '**Parked, settled by a human answer** (not blockers)'
    echo "$output" | grep -qxF -- '- `src/fetch.ts:42` [bugs/Warning] Retry loop has no backoff — parked as #234, settled by a human answer'
    echo "$output" | grep -qxF -- '- `src/fetch.test.ts:9` [tests/Warning] Retry test asserts nothing — parked as #235, settled by a human answer'
    # the settled Critical is a blocker, and names its follow-up
    echo "$output" | grep -qxF -- '- `src/token.ts:3` [security/Critical] Token logged in plain text — parked as #236, settled by a human answer; a parked Critical stays a blocker'
    # a settled park below Critical appears once only: under parked
    [ "$(echo "$output" | grep -c -- 'Retry loop has no backoff')" -eq 1 ]
  done
  done
  # a run with no settled park renders no parked section
  vstat ESCALATE_NO_CONVERGENCE '[9,1]' '[{"priority":"Warning","dimension":"tests","file":"b.zsh","line":3,"title":"w","non_converging":true}]'
  run --separate-stderr zsh "$S" --status "$ST" --format comment
  [ "$status" -eq 0 ]
  [ "$(echo "$output" | grep -c -- 'settled by a human answer')" -eq 0 ]
}

@test "#3560 the guidance has no entry for a settled park below Critical and keeps the re-judge line for an unsettled one" {
  setup_wd
  settled_status ESCALATE_NO_CONVERGENCE
  # without the settled Critical the retry is eligible
  jq '.round_changelists[-1].blocking |= map(select(.priority != "Critical")) | .round_changelists[-1].summary.critical = 0' "$ST" > "$ST.tmp" && mv "$ST.tmp" "$ST"
  printf '%s\n' '- parked: weak assert -> #4242' '- parked: Retry loop has no backoff -> #234' > "$WD/progress.md"
  run --separate-stderr zsh "$S" --status "$ST" --format guidance --work-dir "$WD"
  [ "$status" -eq 0 ]
  echo "$output" | grep -qxF -- '1. `b.zsh:3` [tests/Warning] weak assert'
  echo "$output" | grep -qxF -- '   - Parked as #4242: re-judge the park before parking it again. Apply the suggested fix when an acceptance criterion of the story asks for this surface, or when the diff of the story removed behaviour that exists at its base; otherwise keep it parked and say why.'
  [ "$(echo "$output" | grep -c -- 'Retry loop has no backoff')" -eq 0 ]
  [ "$(echo "$output" | grep -c -- 'Retry test asserts nothing')" -eq 0 ]
  [ "$(echo "$output" | grep -c -- '^[0-9]*\. ')" -eq 1 ]
}

@test "#3560 a settled parked Critical refuses the guidance, which names its follow-up and proposes no fix" {
  setup_wd
  settled_status ESCALATE_NO_CONVERGENCE
  run --separate-stderr zsh "$S" --status "$ST" --format guidance --work-dir "$WD"
  [ "$status" -eq 2 ]
  [ -z "$output" ]
  contains "$stderr" 'the self-guided retry is refused (critical)'
  contains "$stderr" 'a parked Critical a human settled stays a blocker for a human to decide, its follow-up #236'
  lacks "$stderr" 'Redact it.'
}

@test "#3560 the escalation shard leaves a settled park out of the guidance and names a settled Critical's follow-up" {
  local esc
  esc="$(tr '\n' ' ' < "$REPO_ROOT/development/skills/resolve-issue/reference/escalation.md" | tr -s ' ')"
  contains "$esc" '**The automatic guidance treats a blocker by its park (#3560).** A parked blocker that a human answer in `<work-dir>/decisions-asked.json` settles is not a carried blocker: the guidance leaves it out and never proposes to fix it, and the escalation and clean-stop comments list it as parked, linked to its follow-up.'
  contains "$esc" 'A parked blocker no human answer settles is carried, and the guidance asks the fix pass to re-judge the park against the story'"'"'s acceptance criteria and its base behaviour, as before.'
  contains "$esc" 'A parked Critical that a human answer settles stays in the blocking set: every render names its follow-up, and none proposes to fix it.'
}

# --- #3541: the rung-bought grant and the critical line -----------------------
#
# At a failing boundary that fails only on trend, only on stuck, or on both, the
# guidance rung in force (guidance-rung.zsh) buys one grant when the ledger names
# it nowhere. vstat's series decides the rung; carried_last makes the last round
# carry one blocker, so the verdict fails on stuck too.

carried_last() {   # carried_last <count> -> <count> last-round blockers, one carried
  jq -nc --argjson n "$1" '[range($n) as $i | {priority:"High", dimension:"tests", file:"b.zsh", line:$i,
    title:"c\($i)", suggested_fix:"fix it", non_converging:($i == 0)}]'
}

rg() {   # rg -> the verdict's rung_grant, against the work-dir $WD
  sg
  RG="$(jq -c '.rung_grant' <<<"$output")"
}

ledger_rung() {   # ledger_rung <rung> -> a ledger line a rung-bought grant wrote
  printf '{"source":"automatic","add":3,"ceiling":8,"original_max_rounds":5,"round":5,"rung":%s}\n' "$1" >> "$WD/grants.jsonl"
}

@test "#3541 trend, rung 1 reached at the boundary's own round: the grant names rung 1" {
  setup_wd
  vstat BUDGET_EXHAUSTED '[2,0,3]'
  rg
  [ "$(jq -c '.failures' <<<"$output")" = '["trend"]' ]
  [ "$RG" = '{"eligible":true,"rung":1,"refusals":[],"spent":[]}' ]
}

@test "#3541 trend, rung 2 reached at the boundary's own round: the grant names rung 2" {
  setup_wd
  vstat BUDGET_EXHAUSTED '[3,2,2]'
  rg
  [ "$(jq -c '.failures' <<<"$output")" = '["trend"]' ]
  [ "$RG" = '{"eligible":true,"rung":2,"refusals":[],"spent":[]}' ]
}

@test "#3541 trend and stuck both, for rung 1 and for rung 2, at the boundary's own round" {
  setup_wd
  vstat ESCALATE_NO_CONVERGENCE '[2,0,3]' "$(carried_last 3)"
  rg
  [ "$(jq -c '.failures' <<<"$output")" = '["trend","stuck"]' ]
  [ "$RG" = '{"eligible":true,"rung":1,"refusals":[],"spent":[]}' ]
  vstat ESCALATE_NO_CONVERGENCE '[3,2,2]' "$(carried_last 2)"
  rg
  [ "$(jq -c '.failures' <<<"$output")" = '["trend","stuck"]' ]
  [ "$RG" = '{"eligible":true,"rung":2,"refusals":[],"spent":[]}' ]
}

@test "#3541 stuck, rung 1 reached at an earlier round (round 3), boundary at round 5: the grant names rung 1" {
  setup_wd
  vstat BUDGET_EXHAUSTED '[2,0,3,2,1]' "$(carried_last 1)"
  rg
  [ "$(jq -c '.failures' <<<"$output")" = '["stuck"]' ]
  [ "$RG" = '{"eligible":true,"rung":1,"refusals":[],"spent":[]}' ]
  [ "$(zsh "$REPO_ROOT/development/skills/resolve-issue/scripts/guidance-rung.zsh" --status "$ST" | jq -c '[.rung_1_round, .rung_2_round]')" = '[3,null]' ]
}

@test "#3541 stuck, rung 2 reached at an earlier round: the grant names rung 2" {
  setup_wd
  vstat ESCALATE_NO_CONVERGENCE '[3,3,2]' "$(carried_last 2)"
  rg
  [ "$(jq -c '.failures' <<<"$output")" = '["stuck"]' ]
  [ "$RG" = '{"eligible":true,"rung":2,"refusals":[],"spent":[]}' ]
}

@test "#3541 rung 1 reached at round 3, a trend failure at round 5 is itself rung 2's step, so rung 2 is in force" {
  # A trend failure after a rung-1 reopen is either a non-falling step or a
  # second reopen, both rung 2 (guidance-rung.zsh). So the rung in force at
  # that boundary is rung 2, and the grant names it.
  setup_wd
  vstat BUDGET_EXHAUSTED '[2,0,3,2,2]'
  rg
  [ "$(jq -c '.failures' <<<"$output")" = '["trend"]' ]
  [ "$RG" = '{"eligible":true,"rung":2,"refusals":[],"spent":[]}' ]
  [ "$(zsh "$REPO_ROOT/development/skills/resolve-issue/scripts/guidance-rung.zsh" --status "$ST" | jq -c '[.rung_1_round, .rung_2_round]')" = '[3,5]' ]
}

@test "#3541 a second failing boundary under the same rung takes no grant" {
  setup_wd
  ledger_rung 1
  vstat BUDGET_EXHAUSTED '[2,0,3,2,1]' "$(carried_last 1)"
  rg
  [ "$RG" = '{"eligible":false,"rung":1,"refusals":["spent"],"spent":[1]}' ]
  ledger_rung 2
  vstat BUDGET_EXHAUSTED '[3,2,2]'
  rg
  [ "$RG" = '{"eligible":false,"rung":2,"refusals":["spent"],"spent":[1,2]}' ]
}

@test "#3541 an unreadable ledger line counts as nothing, and the rung a readable line names is still spent" {
  setup_wd
  printf 'not json at all\n' > "$WD/grants.jsonl"
  ledger_rung 1
  vstat BUDGET_EXHAUSTED '[2,0,3,2,1]' "$(carried_last 1)"
  rg
  [ "$RG" = '{"eligible":false,"rung":1,"refusals":["spent"],"spent":[1]}' ]
}

@test "#3541 only the rung in force buys: with rung 2 in force and rung 1 unspent, rung 2 buys and rung 1 never does" {
  setup_wd
  vstat BUDGET_EXHAUSTED '[3,2,2]'
  rg
  [ "$RG" = '{"eligible":true,"rung":2,"refusals":[],"spent":[]}' ]
  # rung 2 bought its grant: a later failing boundary takes none, though rung 1 is unspent
  ledger_rung 2
  vstat BUDGET_EXHAUSTED '[3,2,2,1,1]'
  rg
  [ "$RG" = '{"eligible":false,"rung":2,"refusals":["spent"],"spent":[2]}' ]
}

@test "#3541 a rung-1 grant recorded before rung 2 was reached leaves rung 2 a grant of its own" {
  setup_wd
  ledger_rung 1
  vstat BUDGET_EXHAUSTED '[2,0,3,2,2]'
  rg
  [ "$RG" = '{"eligible":true,"rung":2,"refusals":[],"spent":[1]}' ]
}

@test "#3541 an open or a carried Critical never takes a rung-bought grant" {
  setup_wd
  vstat BUDGET_EXHAUSTED '[2,0,3]' '[{"priority":"Critical","dimension":"bugs","file":"c.py","line":9,"title":"c","non_converging":false},{"priority":"High","dimension":"bugs","file":"d.py","line":1,"title":"d","non_converging":false},{"priority":"High","dimension":"bugs","file":"e.py","line":1,"title":"e","non_converging":false}]'
  rg
  [ "$(jq -c '.refusals' <<<"$RG")" = '["critical"]' ]
  [ "$(jq -c '.eligible' <<<"$RG")" = 'false' ]
  # a carried Critical the summary does not count still refuses
  vstat BUDGET_EXHAUSTED '[3,2,2]' '[{"severity":"CRITICAL","priority":"High","dimension":"bugs","file":"c.py","line":9,"title":"c","non_converging":true},{"priority":"High","dimension":"bugs","file":"d.py","line":1,"title":"d","non_converging":false}]'
  # the summary counts none, so only the carried-Critical arm of $anycrit can refuse
  jq '.round_changelists[-1].summary = {critical: 0}' "$ST" > "$ST.tmp" || return 1
  mv "$ST.tmp" "$ST"
  rg
  [ "$(jq -c '.refusals' <<<"$RG")" = '["critical"]' ]
  # the consolidator's own spelling, priority with no severity key, refuses the same way
  vstat BUDGET_EXHAUSTED '[3,2,2]' '[{"priority":"Critical","dimension":"bugs","file":"c.py","line":9,"title":"c","non_converging":true},{"priority":"High","dimension":"bugs","file":"d.py","line":1,"title":"d","non_converging":false}]'
  jq '.round_changelists[-1].summary = {critical: 0}' "$ST" > "$ST.tmp" || return 1
  mv "$ST.tmp" "$ST"
  rg
  [ "$(jq -c '.refusals' <<<"$RG")" = '["critical"]' ]
}

@test "#3541 the rung-bought grant refuses a passing verdict, too-few-rounds, rung 0 and the missing work-dir" {
  setup_wd
  vstat BUDGET_EXHAUSTED '[4,2]'
  rg
  [ "$(jq -c '.refusals' <<<"$RG")" = '["passing","no-rung"]' ]
  vstat ESCALATE_NO_CONVERGENCE '[2]'
  rg
  [ "$(jq -c '.refusals' <<<"$RG")" = '["other-failure","no-rung"]' ]
  # stuck on a falling series with no reopen: no rung is in force
  vstat ESCALATE_NO_CONVERGENCE '[3,2]' "$(carried_last 2)"
  rg
  [ "$RG" = '{"eligible":false,"rung":0,"refusals":["no-rung"],"spent":[]}' ]
  vstat BUDGET_EXHAUSTED '[2,0,3]'
  run --separate-stderr zsh "$S" --status "$ST" --format verdict
  [ "$status" -eq 0 ]
  [ "$(jq -c '.rung_grant' <<<"$output")" = '{"eligible":false,"rung":1,"refusals":["no-work-dir"],"spent":null}' ]
}

@test "#3541 at the critical line no rung buys, and the verdict says the line is reached" {
  setup_wd
  vstat BUDGET_EXHAUSTED '[2,0,3]'
  jq '.effective_max_rounds = 10' "$ST" > "$ST.tmp" && mv "$ST.tmp" "$ST"
  rg
  [ "$(jq -c '.critical_line' <<<"$output")" = '{"line":10,"ceiling":10,"reached":true}' ]
  [ "$(jq -c '.refusals' <<<"$RG")" = '["critical-line"]' ]
  # the line is 2 x the ORIGINAL --max-rounds the ledger's first line records,
  # and the work-dir's .max-rounds floors the ceiling in force
  jq '.effective_max_rounds = 5 | .max_rounds = 8' "$ST" > "$ST.tmp" && mv "$ST.tmp" "$ST"
  printf '{"source":"automatic","add":3,"ceiling":8,"original_max_rounds":5,"round":5}\n' > "$WD/grants.jsonl"
  printf '10\n' > "$WD/.max-rounds"
  rg
  [ "$(jq -c '.critical_line' <<<"$output")" = '{"line":10,"ceiling":10,"reached":true}' ]
  # a .max-rounds the loop and record-grant.zsh refuse leaves the status's ceiling
  printf '8\n3\n' > "$WD/.max-rounds"
  rg
  [ "$(jq -c '.critical_line' <<<"$output")" = '{"line":10,"ceiling":5,"reached":false}' ]
  printf 'eight\n' > "$WD/.max-rounds"
  rg
  [ "$(jq -c '.critical_line' <<<"$output")" = '{"line":10,"ceiling":5,"reached":false}' ]
  # a ceiling past the line, as an uncapped human grant leaves it, is still reached
  rm -f "$WD/.max-rounds"
  jq '.effective_max_rounds = 13' "$ST" > "$ST.tmp" && mv "$ST.tmp" "$ST"
  rg
  [ "$(jq -c '.critical_line' <<<"$output")" = '{"line":10,"ceiling":13,"reached":true}' ]
  [ "$(jq -c '.refusals | index("critical-line") != null' <<<"$RG")" = 'true' ]
}

@test "#3541 a ledger first line with no usable original_max_rounds leaves the line at 2 x the status's max_rounds" {
  setup_wd
  vstat BUDGET_EXHAUSTED '[2,0,3]'
  jq '.max_rounds = 4 | .effective_max_rounds = 4' "$ST" > "$ST.tmp" && mv "$ST.tmp" "$ST"
  # only the FIRST line is read: a later line's original_max_rounds never stands in
  printf '{"source":"human","add":3,"ceiling":8}\n{"source":"automatic","add":3,"ceiling":11,"original_max_rounds":5}\n' > "$WD/grants.jsonl"
  rg
  [ "$(jq -c '.critical_line' <<<"$output")" = '{"line":8,"ceiling":4,"reached":false}' ]
  printf 'garbage\n{"source":"automatic","add":3,"ceiling":11,"original_max_rounds":5}\n' > "$WD/grants.jsonl"
  rg
  [ "$(jq -c '.critical_line' <<<"$output")" = '{"line":8,"ceiling":4,"reached":false}' ]
}

@test "#3541 below the critical line the verdict says so" {
  setup_wd
  vstat BUDGET_EXHAUSTED '[4,2]'
  rg
  [ "$(jq -c '.critical_line' <<<"$output")" = '{"line":10,"ceiling":5,"reached":false}' ]
}

@test "#3541 the attended summary at the critical line says so, shows the blocker series and recommends stopping" {
  setup_wd
  vstat BUDGET_EXHAUSTED '[4,3,2]'
  jq '.effective_max_rounds = 10' "$ST" > "$ST.tmp" && mv "$ST.tmp" "$ST"
  run --separate-stderr zsh "$S" --status "$ST" --format summary --work-dir "$WD"
  [ "$status" -eq 0 ]
  contains "$output" '**Convergence verdict:** the **critical line is reached** — the ceiling in force (10) is at 2 × the original `--max-rounds` (10), with the blocker series 4 → 3 → 2. **Stop** is the recommended option; more rounds are not.'
  run grep -cF '+3 rounds** is the recommended option' <<<"$output"
  [ "$status" -eq 1 ]
  # --cap-reached says the same when record-grant.zsh refused the grant for want of headroom
  vstat BUDGET_EXHAUSTED '[4,3,2]'
  run --separate-stderr zsh "$S" --status "$ST" --format summary --cap-reached
  [ "$status" -eq 0 ]
  contains "$output" '**critical line is reached**'
  contains "$output" '**Stop** is the recommended option; more rounds are not.'
}

@test "#3541 --cap-reached and --work-dir are still refused for the comment format" {
  vstat BUDGET_EXHAUSTED '[4,2]'
  run --separate-stderr zsh "$S" --status "$ST" --cap-reached
  [ "$status" -eq 2 ]
  contains "$stderr" "--cap-reached is for --format clean-stop or summary only"
  run --separate-stderr zsh "$S" --status "$ST" --work-dir "$BATS_TEST_TMPDIR"
  [ "$status" -eq 2 ]
  contains "$stderr" "--work-dir is for --format clean-stop, verdict, guidance, drafted-guidance or summary only"
}

@test "#3541 an attended run with a passing verdict and headroom records an automatic grant and asks nothing" {
  # the scripts: a passing verdict below the critical line buys an automatic grant
  setup_wd
  vstat BUDGET_EXHAUSTED '[4,2]'
  sg
  [ "$(jq -c '{converging, critical_line}' <<<"$output")" = '{"converging":true,"critical_line":{"line":10,"ceiling":5,"reached":false}}' ]
  run --separate-stderr zsh "$REPO_ROOT/development/skills/resolve-issue/scripts/record-grant.zsh" \
    --work-dir "$WD" --status "$ST" --add 3 --source automatic
  [ "$status" -eq 0 ]
  [ "$output" = "8" ]
  [ "$(jq -c '[.source, .round]' "$WD/grants.jsonl")" = '["automatic",2]' ]
  # the procedure: attended runs take it before the extension, with no question
  local esc ext
  esc="$(tr '\n' ' ' < "$REPO_ROOT/development/skills/resolve-issue/reference/escalation.md" | tr -s ' ')"
  ext="$(tr '\n' ' ' < "$REPO_ROOT/development/skills/resolve-issue/reference/interactive/extension.md" | tr -s ' ')"
  contains "$esc" 'in mode `attended` as in mode `unattended`, run `build-escalation.zsh --status <status.json> --format verdict --work-dir <work-dir>` before any comment and before any question.'
  contains "$esc" 'and never prompt: no question is asked for a round the run grants itself.'
  contains "$ext" '**An attended run takes the automatic grants first (#3541).** Before step 1, an attended run takes the automatic grant and the rung-bought grant exactly as `reference/escalation.md` says for every run, and asks no question for a round either buys.'
  contains "$ext" 'It comes here only when neither is taken: a failing boundary with no unspent rung in force, an open or carried Critical, or the critical line (2 × the original `--max-rounds`).'
}

@test "#3541 the rung-bought grant, the two asked cases and the critical line are stated in the shards, the docs and ARCHITECTURE.md" {
  local esc ext doc arch
  esc="$(tr '\n' ' ' < "$REPO_ROOT/development/skills/resolve-issue/reference/escalation.md" | tr -s ' ')"
  ext="$(tr '\n' ' ' < "$REPO_ROOT/development/skills/resolve-issue/reference/interactive/extension.md" | tr -s ' ')"
  doc="$(tr '\n' ' ' < "$REPO_ROOT/docs/explanation/review-loop.md" | tr -s ' ')"
  arch="$(tr '\n' ' ' < "$REPO_ROOT/ARCHITECTURE.md" | tr -s ' ')"
  contains "$esc" '**The rung in force buys one grant (#3541).** When the verdict fails, read its `rung_grant`.'
  contains "$esc" 'A rung reached at an earlier round buys exactly as one reached at this boundary does, and only the rung in force buys: once rung 2 is in force, rung 1 buys nothing.'
  contains "$esc" 'run `record-grant.zsh --work-dir <work-dir> --status <status.json> --add 3 --source automatic --rung <rung_grant.rung>`, in either mode,'
  contains "$esc" 'and on its exit 0 run `post-rung-guidance.zsh --status <status.json> --work-dir <work-dir> --issue <N>` on this escalating status before the fix pass: a rung first reached at this boundary has no comment yet, and a rung already posted is not posted again.'
  contains "$esc" 'Hand its `guidance`, when not null, to the fix pass as the leading `fix.guidance` lines, then resume exactly as the automatic grant above does.'
  contains "$esc" '`record-grant.zsh`'"'"'s exit 5 (the rung already bought its grant) is read as a refusal, and its exit 3 as the critical line, as above.'
  contains "$esc" 'A refused rung-bought grant leaves the failing verdict to the paragraphs below: the self-guided retry, the drafted guidance or the clean stop on an unattended run, and on an attended run the drafted guidance, then the interactive extension, which recommends guidance or stop.'
  contains "$esc" 'Below the critical line an attended human is asked for rounds only when no unspent rung is in force or a Critical is open or carried, and the drafted guidance is refused too.'
  contains "$esc" 'In a human-started run the step takes the automatic, rung-bought and drafted-guidance grants itself, exactly as above, and sends a stop up to its root only when none is taken: a failing boundary with no unspent rung in force, no self-guided retry and no drafted guidance left, or the critical line (#3541).'
  contains "$ext" '**At the critical line the human is asked once, and stopping is recommended (#3541).**'
  contains "$ext" 'In step 2, mark **Stop** recommended and no rounds option. A human grant given there still works under today'"'"'s rules: human grants are not capped.'
  contains "$doc" '| up to 5 | normal | nothing beyond the budget | | 6 to 7 | acceptable | grants itself rounds | | 8 to 9 | warning | continues under its automatic guidance | | 10 | critical line | stops: no round is granted past twice the budget |'
  contains "$doc" 'the run grants itself three more rounds, attended or not, and asks nobody for them:'
  contains "$doc" 'Below the line, an attended human is asked for rounds in two cases only: a failing round with no unspent rung left to buy a grant, and an open or carried Critical, and in each only when a carried blocker has no drafted fix or was already guided by one.'
  contains "$esc" 'It is eligible only when the verdict fails on `trend`, on `stuck` or on both, no Critical is open or carried, the guidance rung in force (#3540) is 1 or 2, no line of the grant ledger already names that rung, and the critical line is not reached.'
  contains "$esc" 'When the verdict fails, read its `rung_grant`. It is eligible only when the verdict fails on `trend`, on `stuck` or on both, no Critical is open or carried, the guidance rung in force (#3540) is 1 or 2, no line of the grant ledger already names that rung, and the critical line is not reached.'
  contains "$esc" 'Pass `--cap-reached` exactly when `record-grant.zsh` exited 3, or the verdict'"'"'s `critical_line.reached` is `true` (#3541).'
  contains "$esc" 'A `proposal.recommend` of `stop` marks **Stop** recommended; a human grant given there still works under today'"'"'s rules.'
  contains "$ext" 'Pass `--cap-reached` when `record-grant.zsh` exited 3 (#3541).'
  contains "$ext" 'When the verdict'"'"'s critical line is reached, or `record-grant.zsh` exited 3, the summary'"'"'s verdict line says the critical line is reached, shows the blocker series and recommends **Stop**.'
  contains "$arch" '`grant_log` (#3541) is an **always-present** array of one `{source, round, rung}` per ledger line, in ledger order,'
  contains "$arch" '`"rung": 1|2` on a grant the guidance rung in force bought (`record-grant.zsh --rung`, which exits 5 and writes nothing when the ledger already names that rung).'
  contains "$arch" '**The automatic grants, attended or not (#2576, #3541).** On `BUDGET_EXHAUSTED` or `ESCALATE_NO_CONVERGENCE`, an attended run takes the automatic grant exactly as an unattended one does, before the interactive extension and with no question asked:'
}

# --- #3731: the drafted-guidance grant -----------------------------------------
#
# A failing verdict whose carried blockers that are not parked all hold a
# reviewer's suggested_fix buys one grant per carried blocker, a carried
# Critical included, below the critical line. dg reads the verdict's
# drafted_grant against the work-dir $WD.

dg() {
  sg
  DG="$(jq -c '.drafted_grant' <<<"$output")"
}

@test "#3731 a carried Critical with a drafted fix is eligible where every other automatic grant refuses" {
  setup_wd
  vstat ESCALATE_NO_CONVERGENCE '[21,4]' "$(carried 'Guard the index.' Critical)"
  jq '.round_changelists[-1].summary = {critical: 1}' "$ST" > "$ST.tmp" && mv "$ST.tmp" "$ST"
  dg
  [ "$DG" = '{"eligible":true,"refusals":[],"blockers":["b.zsh|tests|weak assert"],"spent":[]}' ]
  [ "$(jq -c '.self_guided.refusals' <<<"$output")" = '["critical"]' ]
  [ "$(jq -c '.rung_grant.refusals | index("critical") != null' <<<"$output")" = 'true' ]
  # BUDGET_EXHAUSTED reads it the same way
  jq '.status = "BUDGET_EXHAUSTED"' "$ST" > "$ST.tmp" && mv "$ST.tmp" "$ST"
  dg
  [ "$(jq -c '.eligible' <<<"$DG")" = 'true' ]
}

@test "#3731 the drafted grant refuses a carried blocker with no suggested_fix, a blank one included" {
  setup_wd
  vstat ESCALATE_NO_CONVERGENCE '[9,1]' "$(carried '' Critical)"
  dg
  [ "$DG" = '{"eligible":false,"refusals":["no-suggested-fix"],"blockers":["b.zsh|tests|weak assert"],"spent":[]}' ]
  vstat ESCALATE_NO_CONVERGENCE '[9,1]' "$(carried '  ')"
  dg
  [ "$(jq -c '.refusals' <<<"$DG")" = '["no-suggested-fix"]' ]
}

@test "#3731 a possible false trip and a parked blocker are not carried here: only those left refuses as no-carried" {
  setup_wd
  # a false trip with no fix next to a carried blocker with one: still eligible
  vstat ESCALATE_NO_CONVERGENCE '[9,2]' "$(jq -c '. + [{priority:"Warning",dimension:"bugs",file:"d.zsh",line:8,title:"other",non_converging:true,possible_false_trip:true}]' <<<"$(carried 'Pin it.')")"
  dg
  [ "$DG" = '{"eligible":true,"refusals":[],"blockers":["b.zsh|tests|weak assert"],"spent":[]}' ]
  # only a false trip carried, on a flat series so the verdict still fails
  vstat ESCALATE_NO_CONVERGENCE '[1,1]' '[{"priority":"Warning","dimension":"bugs","file":"d.zsh","line":8,"title":"other","non_converging":true,"possible_false_trip":true}]'
  dg
  [ "$(jq -c '.refusals' <<<"$DG")" = '["no-carried"]' ]
  # a parked Critical a human settled, with no fix, is left out of the set
  vstat ESCALATE_NO_CONVERGENCE '[9,2]' "$(jq -c '. + [{priority:"Critical",dimension:"bugs",file:"p.zsh",line:1,title:"parked one",non_converging:true,parked_issue:4300}]' <<<"$(carried 'Pin it.')")"
  dg
  [ "$DG" = '{"eligible":true,"refusals":[],"blockers":["b.zsh|tests|weak assert"],"spent":[]}' ]
  vstat ESCALATE_NO_CONVERGENCE '[9,1]' '[{"priority":"Critical","dimension":"bugs","file":"p.zsh","line":1,"title":"parked one","non_converging":true,"parked_issue":4300}]'
  dg
  [ "$(jq -c '.refusals' <<<"$DG")" = '["no-carried"]' ]
}

@test "#3731 the drafted grant is once per carried blocker: a ledger drafted line naming it, or its matched prior, refuses" {
  setup_wd
  vstat ESCALATE_NO_CONVERGENCE '[9,1]' "$(carried 'Pin it.' Critical)"
  # a drafted line naming another blocker spends nothing here
  printf '%s\n' '{"source":"automatic","add":3,"ceiling":8,"original_max_rounds":5,"round":2,"drafted":["x.zsh|bugs|other"]}' > "$WD/grants.jsonl"
  dg
  [ "$DG" = '{"eligible":true,"refusals":[],"blockers":["b.zsh|tests|weak assert"],"spent":["x.zsh|bugs|other"]}' ]
  printf '%s\n' '{"source":"automatic","add":3,"ceiling":11,"original_max_rounds":5,"round":5,"drafted":["b.zsh|tests|weak assert"]}' >> "$WD/grants.jsonl"
  dg
  [ "$(jq -c '{eligible, refusals}' <<<"$DG")" = '{"eligible":false,"refusals":["already-guided"]}' ]
  # a carried blocker reworded since, matched to the guided one as its prior
  : > "$WD/grants.jsonl"
  printf '%s\n' '{"source":"automatic","add":3,"ceiling":8,"original_max_rounds":5,"round":2,"drafted":["b.zsh|tests|old title"]}' > "$WD/grants.jsonl"
  vstat ESCALATE_NO_CONVERGENCE '[9,1]' "$(jq -c '.[0].matched_prior = {line:3, title:"old title"}' <<<"$(carried 'Pin it.')")"
  dg
  [ "$(jq -c '.refusals' <<<"$DG")" = '["already-guided"]' ]
  # a human grant or a guided one is not a drafted one
  printf '%s\n' '{"source":"human","add":3,"ceiling":8,"original_max_rounds":5}' '{"source":"automatic","add":3,"ceiling":11,"original_max_rounds":5,"guided":true}' > "$WD/grants.jsonl"
  dg
  [ "$(jq -c '{eligible, spent}' <<<"$DG")" = '{"eligible":true,"spent":[]}' ]
}

@test "#3731 the drafted grant never crosses the critical line, never reads a passing verdict, a CONFLICT or an AMBIGUOUS status" {
  setup_wd
  vstat ESCALATE_NO_CONVERGENCE '[9,1]' "$(carried 'Pin it.' Critical)"
  jq '.effective_max_rounds = 10' "$ST" > "$ST.tmp" && mv "$ST.tmp" "$ST"
  dg
  [ "$(jq -c '.refusals' <<<"$DG")" = '["critical-line"]' ]
  [ "$(jq -c '.critical_line.reached' <<<"$output")" = 'true' ]
  vstat BUDGET_EXHAUSTED '[4,2]'
  dg
  [ "$(jq -c '.refusals' <<<"$DG")" = '["passing","no-carried"]' ]
  for st in ESCALATE_CONFLICT ESCALATE_AMBIGUOUS; do
    vstat "$st" '[9,1]' "$(carried 'Pin it.')"
    dg
    [ "$(jq -c '.refusals' <<<"$DG")" = '["status"]' ]
  done
}

@test "#3731 the drafted grant refuses without --work-dir and on an unstamped round" {
  vstat ESCALATE_NO_CONVERGENCE '[9,1]' "$(carried 'Pin it.')"
  verdict
  [ "$(jq -c '.drafted_grant' <<<"$output")" = '{"eligible":false,"refusals":["no-work-dir"],"blockers":["b.zsh|tests|weak assert"],"spent":null}' ]
  setup_wd
  vstat BUDGET_EXHAUSTED '[3,1]' '[{"priority":"Warning","dimension":"tests","file":"b.py","line":3,"title":"s","suggested_fix":"x"}]'
  dg
  [ "$(jq -c '.refusals' <<<"$DG")" = '["unstamped"]' ]
}

@test "#3731 the drafted guidance is the carried, unparked findings' own fixes, tagged drafted" {
  setup_wd
  vstat ESCALATE_NO_CONVERGENCE '[21,3]' "$(jq -c '. + [{priority:"Warning",dimension:"bugs",file:"e.zsh",line:2,title:"new one",suggested_fix:"not carried",non_converging:false},
    {priority:"Critical",dimension:"bugs",file:"p.zsh",line:1,title:"parked one",suggested_fix:"never this",non_converging:true,parked_issue:4300},
    {priority:"Warning",dimension:"bugs",file:"f.zsh",line:4,title:"maybe reworded",suggested_fix:"false trip fix",non_converging:true,possible_false_trip:true}]' <<<"$(carried 'Guard the index.' Critical)")"
  printf '%s\n' '- parked: weak assert -> #4242' > "$WD/progress.md"
  run --separate-stderr zsh "$S" --status "$ST" --format drafted-guidance --work-dir "$WD"
  [ "$status" -eq 0 ]
  [ "$(sed -n 1p <<<"$output")" = '<!-- review-loop-guidance -->' ]
  [ "$(sed -n 2p <<<"$output")" = '<!-- review-loop-guidance-source: drafted -->' ]
  echo "$output" | grep -qxF -- '1. `b.zsh:3` [tests/Critical] weak assert'
  echo "$output" | grep -qxF -- '   - Evidence: the case checks nothing'
  echo "$output" | grep -qxF -- '   - Suggested fix: Guard the index.'
  echo "$output" | grep -qF -- '   - Parked as #4242: re-judge the park before parking it again.'
  contains "$output" 'It does so **once per carried blocker**: a blocker carried again after this round takes the usual path, a question to a human when one is present and a clean stop when not.'
  # neither a fresh blocker nor a settled park is guidance
  [ "$(echo "$output" | grep -c -- 'not carried')" -eq 0 ]
  [ "$(echo "$output" | grep -c -- 'never this')" -eq 0 ]
  [ "$(echo "$output" | grep -c -- 'false trip fix')" -eq 0 ]
  [ "$(echo "$output" | grep -c -- '+3')" -eq 0 ]
}

@test "#3731 the drafted guidance refuses (exit 2) when the grant is not eligible, and without --work-dir" {
  setup_wd
  vstat ESCALATE_NO_CONVERGENCE '[9,1]' "$(carried '' Critical)"
  run --separate-stderr zsh "$S" --status "$ST" --format drafted-guidance --work-dir "$WD"
  [ "$status" -eq 2 ]
  [ -z "$output" ]
  contains "$stderr" "the drafted-guidance grant is refused (no-suggested-fix), so there is no drafted guidance to post"
  run --separate-stderr zsh "$S" --status "$ST" --format drafted-guidance
  [ "$status" -eq 2 ]
  contains "$stderr" "--format drafted-guidance needs --work-dir"
}

@test "#3731 the drafted grant is stated in the escalation shards, the extension, the docs and ARCHITECTURE.md" {
  local esc dgf ext doc arch tel
  esc="$(tr '\n' ' ' < "$REPO_ROOT/development/skills/resolve-issue/reference/escalation.md" | tr -s ' ')"
  dgf="$(tr '\n' ' ' < "$REPO_ROOT/development/skills/resolve-issue/reference/escalation/drafted-guidance.md" | tr -s ' ')"
  ext="$(tr '\n' ' ' < "$REPO_ROOT/development/skills/resolve-issue/reference/interactive/extension.md" | tr -s ' ')"
  doc="$(tr '\n' ' ' < "$REPO_ROOT/docs/explanation/review-loop.md" | tr -s ' ')"
  arch="$(tr '\n' ' ' < "$REPO_ROOT/ARCHITECTURE.md" | tr -s ' ')"
  tel="$(tr '\n' ' ' < "$REPO_ROOT/docs/how-to/read-pipeline-telemetry.md" | tr -s ' ')"
  contains "$esc" '**The reviewers'"'"' drafted fixes buy a grant (#3731).** A failing verdict no grant above buys reads its `drafted_grant` next, in either mode, an open Critical included: see `reference/escalation/drafted-guidance.md` § Drafted guidance (#3731)'
  contains "$dgf" '## Drafted guidance (#3731)'
  contains "$dgf" '**A carried blocker whose fix the reviewers drafted takes that fix as its own guidance.**'
  contains "$dgf" 'When a `BUDGET_EXHAUSTED` or `ESCALATE_NO_CONVERGENCE` exit'"'"'s verdict fails, and neither the rung-bought grant nor, on an unattended run, the self-guided retry is taken, read the verdict'"'"'s `drafted_grant` before the clean stop and before the interactive extension.'
  contains "$dgf" 'This holds in mode `attended` as in mode `unattended`, on a direct run and on a chain step alike, and it asks no one.'
  contains "$dgf" 'It is eligible only when every carried blocker that is not parked has a non-empty `suggested_fix`, at least one such blocker exists, no grant ledger line already names one of them, and the critical line is not reached. An open or carried Critical does not bar it.'
  contains "$dgf" '`build-escalation.zsh --status <status.json> --format drafted-guidance --work-dir <work-dir>`'
  contains "$dgf" '`record-grant.zsh --work-dir <work-dir> --status <status.json> --add 3 --source automatic --drafted <scratch>/drafted-verdict.json`'
  contains "$dgf" 'Its exit 3 is the critical line and its exit 6 (a blocker it names was already guided) a refusal: either way the guidance is never posted, and the run takes the path a refused grant takes, below.'
  contains "$dgf" 'Hand the file'"'"'s text to the fix pass as granted-round guidance, in `fix.guidance` on a chain step, apply one fix pass, then resume exactly as the automatic grant in `reference/escalation.md` does.'
  contains "$dgf" 'A blocker carried again after the round that ran under its own drafted guidance finds its key in the ledger, so the verdict refuses the grant as `already-guided` and the run takes the path it takes today: the interactive extension when attended, the clean stop when unattended, and a chain step'"'"'s stop up to its root.'
  contains "$dgf" 'The critical line still stops the run and still recommends **Stop**: no drafted grant crosses it. A carried blocker with no `suggested_fix` keeps today'"'"'s path, and so do `ESCALATE_CONFLICT` and `ESCALATE_AMBIGUOUS`.'
  contains "$ext" '**A drafted fix is not asked about (#3731).** Below the critical line, an attended run whose verdict fails takes the drafted guidance too, before step 1,'
  contains "$ext" 'So of the cases above, a failing boundary and an open or carried Critical come here only when a carried blocker has no drafted fix or was already guided once.'
  contains "$doc" '**When the reviewers drafted the fix.** A blocker is carried, a Critical included, but the reviewers wrote a suggested fix for every carried blocker that is not parked.'
  contains "$arch" 'A drafted-guidance grant (#3731, `record-grant.zsh --drafted <verdict>`) adds `"drafted": [KEY, ...]`, each KEY a guided carried blocker'"'"'s `<file>|<dimension>|<title>`; it exits 6 and writes nothing when a `drafted` line already names one of them.'
  contains "$arch" '`drafted_grants` (#3731) is an **always-present** integer, how many ledger lines carry `drafted`, `0` with no ledger'
  contains "$arch" 'A failing verdict neither of those buys, nor the self-guided retry below, reads `drafted_grant` (#3731):'
  contains "$tel" '| `drafted_grants` | integer | how many grants the run took on the reviewers'"'"' own drafted fixes, in place of asking a human or stopping |'
  contains "$esc" 'A failing verdict no grant above buys reads its `drafted_grant` next, in either mode, an open Critical included:'
  contains "$dgf" 'Its ledger line names the guided blockers under `drafted`, which tells it apart from a human grant and from every other automatic one.'
  contains "$dgf" 'It is eligible only when every carried blocker that is not parked has a non-empty `suggested_fix`, at least one such blocker exists, no grant ledger line already names one of them, and the critical line is not reached.'
  contains "$dgf" 'Every status the loop writes after the grant counts it in `drafted_grants`, and the run'"'"'s review-loop records carry that count.'
  contains "$ext" 'Below the critical line, an attended run whose verdict fails takes the drafted guidance too, before step 1, when every carried blocker that is not parked has a reviewer'"'"'s `suggested_fix` and none of them ran under its own drafted guidance yet, an open or carried Critical included (`reference/escalation/drafted-guidance.md`).'
}
