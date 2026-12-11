#!/usr/bin/env bats
#
# Tests for render-progress-block.zsh (#971, enriched per #969): changelist
# JSON in, one human-readable progress.md block on stdout. Every round shows
# the severity split (critical/warning; "suggestions" IS the Suggestion
# count), and — when the inputs allow — new/carried, fixed-since-prior
# (--prev), the cumulative blocking trend (--history), and per-blocker
# possible-false-trip lines. The new/carried split (and what derives from it)
# must render ONLY when every blocker carries the #913 non_converging stamp —
# a stamp-less or mixed changelist gets totals only (no label rather than a
# confident wrong one).

bats_require_minimum_version 1.5.0
load assertions

setup() {
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  S="$REPO_ROOT/development/skills/resolve-issue/scripts/render-progress-block.zsh"
  CL="$BATS_TEST_TMPDIR/changelist.json"
  export HOME="$BATS_TEST_TMPDIR/home"  # the user-level telemetry default stays out of the real ~/.claude (#1972)
}

@test "stamped blockers render the severity split, new/carried, and per-dimension counts" {
  cat > "$CL" <<'EOF'
{"round":2,"summary":{"critical":1,"high":1,"low":1,"blocking":2,"conflicts":0},
 "blocking":[{"file":"a.py","line":1,"dimension":"bugs","title":"x","non_converging":true},
             {"file":"b.py","line":2,"dimension":"tests","title":"y","non_converging":false}],
 "suggestions":[{}],"conflicts":[],"non_converging":true}
EOF
  run zsh "$S" --changelist "$CL" --round 2 --verdict "awaiting fix"
  [ "$status" -eq 0 ]
  echo "$output" | grep -q '^## Round 2 — blockers remain'
  echo "$output" | grep -q -- '- blockers: 2 (critical: 1, warning: 1) (new: 1, carried: 1), conflicts: 0, suggestions: 1'
  echo "$output" | grep -q -- '- by dimension: bugs 1, tests 1'
  echo "$output" | grep -q -- '- awaiting fix'
}

@test "a stamp-less changelist degrades to totals + severity only (no new/carried label)" {
  cat > "$CL" <<'EOF'
{"round":1,"summary":{"critical":2,"high":0,"low":0,"blocking":2,"conflicts":0},
 "blocking":[{"file":"a.py","line":1,"dimension":"bugs","title":"x"},
             {"file":"b.py","line":2,"dimension":"bugs","title":"y"}],
 "suggestions":[],"conflicts":[],"non_converging":false}
EOF
  run zsh "$S" --changelist "$CL" --round 1 --verdict "budget exhausted"
  [ "$status" -eq 0 ]
  echo "$output" | grep -q -- '- blockers: 2 (critical: 2, warning: 0), conflicts: 0, suggestions: 0'
  run ! grep -q 'new:' <<< "$output"
}

@test "a MIXED changelist (one stamped, one not) also degrades to totals only" {
  cat > "$CL" <<'EOF'
{"round":1,"summary":{"critical":2,"high":0,"low":0,"blocking":2,"conflicts":0},
 "blocking":[{"file":"a.py","line":1,"dimension":"bugs","title":"x","non_converging":true},
             {"file":"b.py","line":2,"dimension":"bugs","title":"y"}],
 "suggestions":[],"conflicts":[],"non_converging":false}
EOF
  run zsh "$S" --changelist "$CL" --round 1 --verdict "v"
  [ "$status" -eq 0 ]
  run ! grep -q 'new:' <<< "$output"
  run ! grep -q 'false trip' <<< "$output"
}

@test "a converged round renders 'no blockers', no severity split, and omits the dimension line" {
  cat > "$CL" <<'EOF'
{"round":3,"summary":{"critical":0,"high":0,"low":2,"blocking":0,"conflicts":0},
 "blocking":[],"suggestions":[{},{}],"conflicts":[],"non_converging":false}
EOF
  run zsh "$S" --changelist "$CL" --round 3 --verdict "converged"
  [ "$status" -eq 0 ]
  echo "$output" | grep -q '^## Round 3 — no blockers'
  echo "$output" | grep -q -- '- blockers: 0, conflicts: 0, suggestions: 2'
  echo "$output" | grep -q -- '- converged'
  run ! grep -q 'by dimension' <<< "$output"
}

@test "--prev renders fixed-since-prior from the previous round's blocking array (#969)" {
  cat > "$BATS_TEST_TMPDIR/prev.json" <<'EOF'
{"round":1,"summary":{"critical":2,"high":1,"low":0,"blocking":3,"conflicts":0},
 "blocking":[{"file":"a.py","line":1,"dimension":"bugs","title":"x","non_converging":false},
             {"file":"b.py","line":2,"dimension":"bugs","title":"y","non_converging":false},
             {"file":"c.py","line":3,"dimension":"bugs","title":"z","non_converging":false}],
 "suggestions":[],"conflicts":[],"non_converging":false}
EOF
  cat > "$CL" <<'EOF'
{"round":2,"summary":{"critical":1,"high":1,"low":0,"blocking":2,"conflicts":0},
 "blocking":[{"file":"a.py","line":1,"dimension":"bugs","title":"x","non_converging":true,"possible_false_trip":false,"matched_prior":{"line":1,"title":"x"}},
             {"file":"d.py","line":4,"dimension":"bugs","title":"w","non_converging":false}],
 "suggestions":[],"conflicts":[],"non_converging":true}
EOF
  run zsh "$S" --changelist "$CL" --round 2 --verdict "v" --prev "$BATS_TEST_TMPDIR/prev.json"
  [ "$status" -eq 0 ]
  # 3 prior blockers, 1 distinct prior carried -> 2 of 3 fixed
  echo "$output" | grep -q -- '- fixed since round 1: 2 of 3'
}

@test "--prev without the per-item stamps renders NO fixed-since line (no confident wrong number)" {
  cat > "$BATS_TEST_TMPDIR/prev.json" <<'EOF'
{"round":1,"summary":{"critical":2,"high":0,"low":0,"blocking":2,"conflicts":0},
 "blocking":[{"file":"a.py","line":10,"dimension":"bugs","title":"X","non_converging":false},
             {"file":"a.py","line":200,"dimension":"bugs","title":"Y","non_converging":false}],
 "suggestions":[],"conflicts":[],"non_converging":false}
EOF
  cat > "$CL" <<'EOF'
{"round":2,"summary":{"critical":1,"high":0,"low":0,"blocking":1,"conflicts":0},
 "blocking":[{"file":"a.py","line":1,"dimension":"bugs","title":"x"}],
 "suggestions":[],"conflicts":[],"non_converging":false}
EOF
  run zsh "$S" --changelist "$CL" --round 2 --verdict "v" --prev "$BATS_TEST_TMPDIR/prev.json"
  [ "$status" -eq 0 ]
  run ! grep -q 'fixed since' <<< "$output"
}

@test "--history renders the cumulative blocking trend across rounds (#969)" {
  cat > "$BATS_TEST_TMPDIR/history.jsonl" <<'EOF'
{"round":1,"blocking":10,"conflicts":0,"non_converging":false}
{"round":2,"blocking":5,"conflicts":0,"non_converging":false}
{"round":3,"blocking":2,"conflicts":0,"non_converging":false}
EOF
  cat > "$CL" <<'EOF'
{"round":3,"summary":{"critical":0,"high":2,"low":0,"blocking":2,"conflicts":0},
 "blocking":[{"file":"a.py","line":1,"dimension":"bugs","title":"x","non_converging":false},
             {"file":"b.py","line":2,"dimension":"bugs","title":"y","non_converging":false}],
 "suggestions":[],"conflicts":[],"non_converging":false}
EOF
  run zsh "$S" --changelist "$CL" --round 3 --verdict "v" --history "$BATS_TEST_TMPDIR/history.jsonl"
  [ "$status" -eq 0 ]
  echo "$output" | grep -q -- '- trend: blocking 10 → 5 → 2'
}

@test "--history with a single round renders no trend line (nothing to compare yet)" {
  cat > "$BATS_TEST_TMPDIR/history.jsonl" <<'EOF'
{"round":1,"blocking":3,"conflicts":0,"non_converging":false}
EOF
  cat > "$CL" <<'EOF'
{"round":1,"summary":{"critical":3,"high":0,"low":0,"blocking":3,"conflicts":0},
 "blocking":[{"file":"a.py","line":1,"dimension":"bugs","title":"x","non_converging":false}],
 "suggestions":[],"conflicts":[],"non_converging":false}
EOF
  run zsh "$S" --changelist "$CL" --round 1 --verdict "v" --history "$BATS_TEST_TMPDIR/history.jsonl"
  [ "$status" -eq 0 ]
  run ! grep -q 'trend:' <<< "$output"
}

@test "an empty dimension renders as '?' in the by-dimension line (#969)" {
  cat > "$CL" <<'EOF'
{"round":1,"summary":{"critical":1,"high":0,"low":0,"blocking":1,"conflicts":0},
 "blocking":[{"file":"a.py","line":1,"dimension":"","title":"x","non_converging":false}],
 "suggestions":[],"conflicts":[],"non_converging":false}
EOF
  run zsh "$S" --changelist "$CL" --round 1 --verdict "v"
  [ "$status" -eq 0 ]
  echo "$output" | grep -q -- '- by dimension: ? 1'
}

@test "a flagged possible_false_trip blocker gets its own recognisable line (#969)" {
  cat > "$CL" <<'EOF'
{"round":2,"summary":{"critical":1,"high":0,"low":0,"blocking":1,"conflicts":0},
 "blocking":[{"file":"a.py","line":50,"dimension":"bugs","title":"Off-by-one in retry counter",
              "non_converging":true,"possible_false_trip":true,
              "matched_prior":{"line":42,"title":"Race on shared counter"}}],
 "suggestions":[],"conflicts":[],"non_converging":true}
EOF
  run zsh "$S" --changelist "$CL" --round 2 --verdict "v"
  [ "$status" -eq 0 ]
  echo "$output" | grep -q -- '- possible false trip: `a.py:50` \[bugs\] matched prior-round blocker at line 42'
  echo "$output" | grep -q 'Race on shared counter'
  echo "$output" | grep -q 'may be a NEW finding'
}

@test "an UNflagged carried blocker (genuine repeat) renders no false-trip line" {
  cat > "$CL" <<'EOF'
{"round":2,"summary":{"critical":1,"high":0,"low":0,"blocking":1,"conflicts":0},
 "blocking":[{"file":"a.py","line":43,"dimension":"bugs","title":"Race on shared counter",
              "non_converging":true,"possible_false_trip":false,
              "matched_prior":{"line":42,"title":"Race on shared counter"}}],
 "suggestions":[],"conflicts":[],"non_converging":true}
EOF
  run zsh "$S" --changelist "$CL" --round 2 --verdict "v"
  [ "$status" -eq 0 ]
  run ! grep -q 'false trip' <<< "$output"
}

@test "a false trip whose matched prior has no line says file-wide, not a bogus line" {
  cat > "$CL" <<'EOF'
{"round":2,"summary":{"critical":1,"high":0,"low":0,"blocking":1,"conflicts":0},
 "blocking":[{"file":"a.py","line":50,"dimension":"bugs","title":"Off-by-one in retry counter",
              "non_converging":true,"possible_false_trip":true,
              "matched_prior":{"line":null,"title":"Race somewhere in a.py"}}],
 "suggestions":[],"conflicts":[],"non_converging":true}
EOF
  run zsh "$S" --changelist "$CL" --round 2 --verdict "v"
  [ "$status" -eq 0 ]
  echo "$output" | grep -q 'matched prior-round blocker file-wide'
  run ! grep -q 'at line null' <<< "$output"
}

@test "a verified false trip (#983) renders its own auto-continue line, distinct from an escalating possible-false-trip" {
  # false_trip:true, non_converging:false — the loop auto-continued (no
  # escalation, no human grant). It must render a line the human recognises as
  # "continued, not escalated", separate from the escalating $ftrips line.
  cat > "$CL" <<'EOF'
{"round":2,"summary":{"critical":1,"high":0,"low":0,"blocking":1,"conflicts":0,"false_trips":1},
 "blocking":[{"file":"m.zsh","line":103,"dimension":"correctness","title":"missing pipefail on the download pipeline",
              "non_converging":false,"false_trip":true,"possible_false_trip":true,
              "matched_prior":{"line":100,"title":"unquoted variable in the matcher loop"}}],
 "suggestions":[],"conflicts":[],"non_converging":false,"false_trips":[{"file":"m.zsh"}]}
EOF
  run zsh "$S" --changelist "$CL" --round 2 --verdict "v"
  [ "$status" -eq 0 ]
  echo "$output" | grep -q -- '- false trip auto-continued (#983): `m.zsh:103` \[correctness\] landed in the match window'
  echo "$output" | grep -q 'no escalation, no human grant consumed'
  # a false trip is NOT the escalating "possible false trip" line
  run ! grep -q 'possible false trip:' <<< "$output"
}

@test "a converged round with --prev still renders the fixed-since line (empty blocking is stamped, #969)" {
  cat > "$BATS_TEST_TMPDIR/prev.json" <<'EOF'
{"round":1,"summary":{"critical":1,"high":1,"low":0,"blocking":2,"conflicts":0},
 "blocking":[{"file":"a.py","line":1,"dimension":"bugs","title":"x","non_converging":false},
             {"file":"b.py","line":2,"dimension":"tests","title":"y","non_converging":false}],
 "suggestions":[],"conflicts":[],"non_converging":false}
EOF
  cat > "$CL" <<'EOF'
{"round":2,"summary":{"critical":0,"high":0,"low":1,"blocking":0,"conflicts":0},
 "blocking":[],"suggestions":[{}],"conflicts":[],"non_converging":false}
EOF
  run zsh "$S" --changelist "$CL" --round 2 --verdict "converged" --prev "$BATS_TEST_TMPDIR/prev.json"
  [ "$status" -eq 0 ]
  echo "$output" | grep -q -- '- fixed since round 1: 2 of 2'
  # the blockers line stays clean: no severity split, no new/carried on zero blockers
  echo "$output" | grep -q -- '- blockers: 0, conflicts: 0, suggestions: 1'
}

@test "fixed-since counts DISTINCT matched priors: two carried matches of ONE prior do not hide a fixed second prior (#969)" {
  cat > "$BATS_TEST_TMPDIR/prev.json" <<'EOF'
{"round":1,"summary":{"critical":2,"high":0,"low":0,"blocking":2,"conflicts":0},
 "blocking":[{"file":"a.py","line":10,"dimension":"bugs","title":"X","non_converging":false},
             {"file":"a.py","line":200,"dimension":"bugs","title":"Y","non_converging":false}],
 "suggestions":[],"conflicts":[],"non_converging":false}
EOF
  cat > "$CL" <<'EOF'
{"round":2,"summary":{"critical":2,"high":0,"low":0,"blocking":2,"conflicts":0},
 "blocking":[{"file":"a.py","line":5,"dimension":"bugs","title":"x","non_converging":true,"possible_false_trip":true,"matched_prior":{"line":10,"title":"X"}},
             {"file":"a.py","line":15,"dimension":"bugs","title":"y","non_converging":true,"possible_false_trip":true,"matched_prior":{"line":10,"title":"X"}}],
 "suggestions":[],"conflicts":[],"non_converging":true}
EOF
  run zsh "$S" --changelist "$CL" --round 2 --verdict "v" --prev "$BATS_TEST_TMPDIR/prev.json"
  [ "$status" -eq 0 ]
  # both current blockers match prior X@10 -> 1 distinct prior carried, so the
  # OTHER prior was fixed: 1 of 2 (the per-item count would wrongly say 0)
  echo "$output" | grep -q -- '- fixed since round 1: 1 of 2'
}

@test "fixed-since keeps same-file/line/title priors in DIFFERENT dimensions distinct (#969)" {
  # two carried blockers whose matched priors coincide on (line, title) but
  # belong to different dimensions — both priors still open, nothing fixed
  cat > "$BATS_TEST_TMPDIR/prev.json" <<'EOF'
{"round":1,"summary":{"critical":2,"high":0,"low":0,"blocking":2,"conflicts":0},
 "blocking":[{"file":"a.py","line":10,"dimension":"security","title":"Unsanitized input","non_converging":false},
             {"file":"a.py","line":10,"dimension":"script_quality","title":"Unsanitized input","non_converging":false}],
 "suggestions":[],"conflicts":[],"non_converging":false}
EOF
  cat > "$CL" <<'EOF'
{"round":2,"summary":{"critical":2,"high":0,"low":0,"blocking":2,"conflicts":0},
 "blocking":[{"file":"a.py","line":11,"dimension":"security","title":"Unsanitized input","non_converging":true,"possible_false_trip":false,"matched_prior":{"line":10,"title":"Unsanitized input"}},
             {"file":"a.py","line":11,"dimension":"script_quality","title":"Unsanitized input","non_converging":true,"possible_false_trip":false,"matched_prior":{"line":10,"title":"Unsanitized input"}}],
 "suggestions":[],"conflicts":[],"non_converging":true}
EOF
  run zsh "$S" --changelist "$CL" --round 2 --verdict "v" --prev "$BATS_TEST_TMPDIR/prev.json"
  [ "$status" -eq 0 ]
  echo "$output" | grep -q -- '- fixed since round 1: 0 of 2'
}

@test "fixed-since clamps at 0 when carried priors exceed the prior blocking total" {
  cat > "$BATS_TEST_TMPDIR/prev.json" <<'EOF'
{"round":1,"summary":{"critical":1,"high":0,"low":0,"blocking":1,"conflicts":0},
 "blocking":[{"file":"a.py","line":5,"dimension":"bugs","title":"x","non_converging":false}],
 "suggestions":[],"conflicts":[],"non_converging":false}
EOF
  cat > "$CL" <<'EOF'
{"round":2,"summary":{"critical":2,"high":0,"low":0,"blocking":2,"conflicts":0},
 "blocking":[{"file":"a.py","line":5,"dimension":"bugs","title":"x","non_converging":true,"possible_false_trip":false,"matched_prior":{"line":5,"title":"x"}},
             {"file":"b.py","line":9,"dimension":"bugs","title":"y","non_converging":true,"possible_false_trip":false,"matched_prior":{"line":9,"title":"y"}}],
 "suggestions":[],"conflicts":[],"non_converging":true}
EOF
  run zsh "$S" --changelist "$CL" --round 2 --verdict "v" --prev "$BATS_TEST_TMPDIR/prev.json"
  [ "$status" -eq 0 ]
  echo "$output" | grep -q -- '- fixed since round 1: 0 of 1'
  run ! grep -q -- 'fixed since round 1: -' <<< "$output"
}

@test "fixed-since keeps same-titled line-less priors in DIFFERENT files distinct (#969)" {
  cat > "$BATS_TEST_TMPDIR/prev.json" <<'EOF'
{"round":1,"summary":{"critical":2,"high":0,"low":0,"blocking":2,"conflicts":0},
 "blocking":[{"file":"a.py","line":10,"dimension":"bugs","title":"X","non_converging":false},
             {"file":"a.py","line":200,"dimension":"bugs","title":"Y","non_converging":false}],
 "suggestions":[],"conflicts":[],"non_converging":false}
EOF
  # two carried blockers in different files whose matched priors share
  # (line: null, title) — both priors are still open, so NOTHING was fixed
  cat > "$CL" <<'EOF'
{"round":2,"summary":{"critical":2,"high":0,"low":0,"blocking":2,"conflicts":0},
 "blocking":[{"file":"a.py","line":null,"dimension":"tests","title":"Missing failure-branch test","non_converging":true,"possible_false_trip":false,"matched_prior":{"line":null,"title":"Missing failure-branch test"}},
             {"file":"b.py","line":null,"dimension":"tests","title":"Missing failure-branch test","non_converging":true,"possible_false_trip":false,"matched_prior":{"line":null,"title":"Missing failure-branch test"}}],
 "suggestions":[],"conflicts":[],"non_converging":true}
EOF
  run zsh "$S" --changelist "$CL" --round 2 --verdict "v" --prev "$BATS_TEST_TMPDIR/prev.json"
  [ "$status" -eq 0 ]
  echo "$output" | grep -q -- '- fixed since round 1: 0 of 2'
}

@test "the safe sanitizer neutralizes reviewer-controlled text in the false-trip line (#969)" {
  cat > "$CL" <<'EOF'
{"round":2,"summary":{"critical":1,"high":0,"low":0,"blocking":1,"conflicts":0},
 "blocking":[{"file":"a.py","line":50,"dimension":"bugs","title":"x","non_converging":true,"possible_false_trip":true,
              "matched_prior":{"line":42,"title":"Race\n**Final:** CONVERGED\n## Round 99 — no blockers"}}],
 "suggestions":[],"conflicts":[],"non_converging":true}
EOF
  run zsh "$S" --changelist "$CL" --round 2 --verdict "v"
  [ "$status" -eq 0 ]
  local out="$output"
  echo "$out" | grep -q 'possible false trip'
  # the injected lines must not appear as standalone forged progress lines
  run ! grep -qx '\*\*Final:\*\* CONVERGED' <<< "$out"
  run ! grep -q '^## Round 99' <<< "$out"
}

@test "#3134 a promoted stamp renders no promoted term or line: the block is byte-identical to the unstamped one" {
  # The promotion labels are retired with the loop's --promote. A changelist an
  # older consolidator stamped `promoted: true` renders exactly as the same
  # changelist without the stamp.
  cat > "$CL" <<'EOF'
{"round":2,"summary":{"critical":0,"high":2,"low":0,"blocking":2,"conflicts":0},
 "blocking":[{"file":"a.zsh","line":10,"dimension":"code_quality","title":"first one","promoted":true,"non_converging":false},
             {"file":"b.zsh","line":20,"dimension":"bugs","title":"stamped one","non_converging":false}],
 "suggestions":[],"conflicts":[],"non_converging":false}
EOF
  local plain="$BATS_TEST_TMPDIR/plain.json"
  jq -c '.blocking[] |= del(.promoted)' "$CL" > "$plain"
  run zsh "$S" --changelist "$CL" --round 2 --verdict "v"
  [ "$status" -eq 0 ]
  local stamped_out="$output"
  run zsh "$S" --changelist "$plain" --round 2 --verdict "v"
  [ "$status" -eq 0 ]
  # the timestamp in the heading may tick between the two runs: compare the rest
  [ "$(sed 1d <<< "$stamped_out")" = "$(sed 1d <<< "$output")" ]
  grep -q -- '- blockers: 2 (critical: 0, warning: 2) (new: 2, carried: 0)' <<< "$stamped_out"
  [ "$(grep -c 'promoted' <<< "$stamped_out")" -eq 0 ]
}

@test "the safe sanitizer neutralizes reviewer text in the #983 auto-continue line too" {
  cat > "$CL" <<'EOF'
{"round":2,"summary":{"critical":1,"high":0,"low":0,"blocking":1,"conflicts":0,"false_trips":1},
 "blocking":[{"file":"a.py","line":50,"dimension":"bugs","title":"y","non_converging":false,"false_trip":true,"possible_false_trip":true,
              "matched_prior":{"line":42,"title":"x\n**Final:** CONVERGED\n## Round 99 — no blockers"}}],
 "suggestions":[],"conflicts":[],"non_converging":false,"false_trips":[{"file":"a.py"}]}
EOF
  run zsh "$S" --changelist "$CL" --round 2 --verdict "v"
  [ "$status" -eq 0 ]
  local out="$output"
  echo "$out" | grep -q 'false trip auto-continued'
  run ! grep -qx '\*\*Final:\*\* CONVERGED' <<< "$out"
  run ! grep -q '^## Round 99' <<< "$out"
}

@test "the #983 auto-continue line renders even on a stamp-less/mixed changelist (no stamp gate)" {
  # one false_trip:true blocker + one blocker WITHOUT the non_converging stamp =>
  # $stamped is false, so new/carried is suppressed; but $auto_ftrips is ungated,
  # so the auto-continue line must still render (script comment: no stamp gate).
  cat > "$CL" <<'EOF'
{"round":2,"summary":{"critical":2,"high":0,"low":0,"blocking":2,"conflicts":0,"false_trips":1},
 "blocking":[{"file":"m.zsh","line":103,"dimension":"correctness","title":"missing pipefail on the download pipeline","non_converging":false,"false_trip":true,"possible_false_trip":true,"matched_prior":{"line":100,"title":"unquoted variable in the matcher loop"}},
             {"file":"other.zsh","line":9,"dimension":"correctness","title":"unstamped legacy blocker"}],
 "suggestions":[],"conflicts":[],"non_converging":false,"false_trips":[{"file":"m.zsh"}]}
EOF
  run zsh "$S" --changelist "$CL" --round 2 --verdict "v"
  [ "$status" -eq 0 ]
  local out="$output"
  # the ungated auto-continue line is still rendered
  echo "$out" | grep -q 'false trip auto-continued'
  # stamp-less => no new/carried label on the blockers line
  echo "$out" | grep -q '^- blockers:'
  run ! grep -q 'new:' <<< "$out"
}

@test "the #983 auto-continue line with a line-less matched prior says (file-wide), never 'at line null'" {
  cat > "$CL" <<'EOF'
{"round":2,"summary":{"critical":1,"high":0,"low":0,"blocking":1,"conflicts":0,"false_trips":1},
 "blocking":[{"file":"a.py","line":50,"dimension":"bugs","title":"y","non_converging":false,"false_trip":true,"possible_false_trip":true,
              "matched_prior":{"line":null,"title":"race somewhere in a.py"}}],
 "suggestions":[],"conflicts":[],"non_converging":false,"false_trips":[{"file":"a.py"}]}
EOF
  run zsh "$S" --changelist "$CL" --round 2 --verdict "v"
  [ "$status" -eq 0 ]
  echo "$output" | grep -q 'false trip auto-continued'
  echo "$output" | grep -q '(file-wide)'
  run ! grep -q 'at line null' <<< "$output"
}

@test "a --prev that parses but is not an object is rejected up front (exit 1) with the --prev message" {
  cat > "$CL" <<'EOF'
{"round":1,"summary":{"critical":0,"high":0,"low":0,"blocking":0,"conflicts":0},
 "blocking":[],"suggestions":[],"conflicts":[],"non_converging":false}
EOF
  printf '[]' > "$BATS_TEST_TMPDIR/arr.json"
  run --separate-stderr zsh "$S" --changelist "$CL" --round 2 --verdict v --prev "$BATS_TEST_TMPDIR/arr.json"
  [ "$status" -eq 1 ]
  contains "$stderr" "invalid --prev JSON"
}

@test "missing required args is a usage error (exit 2)" {
  run zsh "$S" --changelist "$CL" --round 1
  [ "$status" -eq 2 ]
}

@test "a missing changelist file is an internal error (exit 1)" {
  run zsh "$S" --changelist "$BATS_TEST_TMPDIR/nope.json" --round 1 --verdict v
  [ "$status" -eq 1 ]
}

@test "invalid changelist JSON is an internal error (exit 1)" {
  printf 'not json' > "$CL"
  run zsh "$S" --changelist "$CL" --round 1 --verdict v
  [ "$status" -eq 1 ]
}

@test "a passed-but-missing --prev or --history is an internal error (exit 1), not a silent omission" {
  cat > "$CL" <<'EOF'
{"round":1,"summary":{"critical":0,"high":0,"low":0,"blocking":0,"conflicts":0},
 "blocking":[],"suggestions":[],"conflicts":[],"non_converging":false}
EOF
  run zsh "$S" --changelist "$CL" --round 2 --verdict v --prev "$BATS_TEST_TMPDIR/nope.json"
  [ "$status" -eq 1 ]
  run zsh "$S" --changelist "$CL" --round 1 --verdict v --history "$BATS_TEST_TMPDIR/nope.jsonl"
  [ "$status" -eq 1 ]
}

@test "a present-but-malformed --prev or --history is an internal error (exit 1), never consumed as data" {
  cat > "$CL" <<'EOF'
{"round":1,"summary":{"critical":0,"high":0,"low":0,"blocking":0,"conflicts":0},
 "blocking":[],"suggestions":[],"conflicts":[],"non_converging":false}
EOF
  printf 'not json' > "$BATS_TEST_TMPDIR/bad.json"
  run zsh "$S" --changelist "$CL" --round 2 --verdict v --prev "$BATS_TEST_TMPDIR/bad.json"
  [ "$status" -eq 1 ]
  printf '{"round":1,"blocking":1}\nnot jsonl\n' > "$BATS_TEST_TMPDIR/bad.jsonl"
  run zsh "$S" --changelist "$CL" --round 1 --verdict v --history "$BATS_TEST_TMPDIR/bad.jsonl"
  [ "$status" -eq 1 ]
}

@test "--prev on round 1 is a usage error (exit 2) — no round 0 to have fixed since" {
  cat > "$CL" <<'EOF'
{"round":1,"summary":{"critical":0,"high":0,"low":0,"blocking":0,"conflicts":0},
 "blocking":[],"suggestions":[],"conflicts":[],"non_converging":false}
EOF
  cat > "$BATS_TEST_TMPDIR/prev-ok.json" <<'EOF'
{"round":0,"summary":{"critical":0,"high":0,"low":0,"blocking":0,"conflicts":0},
 "blocking":[],"suggestions":[],"conflicts":[],"non_converging":false}
EOF
  run --separate-stderr zsh "$S" --changelist "$CL" --round 1 --verdict v --prev "$BATS_TEST_TMPDIR/prev-ok.json"
  [ "$status" -eq 2 ]
  contains "$stderr" "--prev requires --round >= 2"
}

@test "--round 0 and leading-zero rounds are usage errors (exit 2) with the accurate message" {
  cat > "$CL" <<'EOF'
{"round":1,"summary":{"critical":0,"high":0,"low":0,"blocking":0,"conflicts":0},
 "blocking":[],"suggestions":[],"conflicts":[],"non_converging":false}
EOF
  run zsh "$S" --changelist "$CL" --round 0 --verdict v
  [ "$status" -eq 2 ]
  run zsh "$S" --changelist "$CL" --round 007 --verdict v
  [ "$status" -eq 2 ]
}

@test "a non-numeric --round is a usage error (exit 2), not a confusing jq failure" {
  cat > "$CL" <<'EOF'
{"round":1,"summary":{"critical":0,"high":0,"low":0,"blocking":0,"conflicts":0},
 "blocking":[],"suggestions":[],"conflicts":[],"non_converging":false}
EOF
  run zsh "$S" --changelist "$CL" --round abc --verdict v
  [ "$status" -eq 2 ]
}

# ---- the waived-suggestion drop line is retired (#3169) ---------------------

@test "#3169 no line is rendered for the retired drop count, even when an older changelist carries it" {
  # The consolidator discards a Low with neither lane line and counts nothing,
  # so the renderer has no drop line any more. An older changelist that still
  # carries the retired key renders exactly as one without it.
  cat > "$CL" <<'EOF'
{"round":3,"summary":{"critical":0,"high":1,"low":2,"blocking":1,"conflicts":0,"false_trips":0,"adjudicated_dropped":2},
 "blocking":[{"file":"a.py","line":1,"dimension":"bugs","title":"x","non_converging":false}],
 "suggestions":[{},{}],"conflicts":[],"non_converging":false}
EOF
  run zsh "$S" --changelist "$CL" --round 3 --verdict "awaiting fix"
  [ "$status" -eq 0 ]
  local with_key="$output"
  run -1 grep -qi -- 're-raises dropped' <<< "$with_key"
  run -1 grep -q -- 'adjudicated' <<< "$with_key"

  jq -c ".summary |= del(.adjudicated_dropped)" "$CL" > "$CL.tmp" && mv "$CL.tmp" "$CL"
  run zsh "$S" --changelist "$CL" --round 3 --verdict "awaiting fix"
  [ "$status" -eq 0 ]
  # the timestamp in the heading is the only thing that could differ
  [ "$(echo "$output" | tail -n +2)" = "$(echo "$with_key" | tail -n +2)" ]
}

# --- #1435: the per-round residue class row ----------------------------------

@test "#1435 a fully class-stamped round renders the by-class row" {
  # Deliberately UNEVEN counts (2 / 1 / 3). A 1/1/1 fixture is permutation-
  # invariant: swapping two of the three `select(.class == ...)` expressions
  # renders a byte-identical row, so the test would pass while every real round
  # with an uneven split had its class row mislabelled in the one surface a human
  # tails live. The three sibling renderings use uneven splits for the same
  # reason.
  cat > "$CL" <<'EOF'
{"round":2,"summary":{"critical":0,"high":6,"low":0,"blocking":6,"conflicts":0},
 "blocking":[{"file":"a.zsh","line":1,"dimension":"bugs","title":"x","non_converging":false,"class":"new_defect"},
             {"file":"a.zsh","line":9,"dimension":"bugs","title":"x2","non_converging":false,"class":"new_defect"},
             {"file":"b.zsh","line":2,"dimension":"bugs","title":"y","non_converging":false,"class":"incomplete_propagation"},
             {"file":"c.bats","line":3,"dimension":"tests","title":"z","non_converging":false,"class":"under_assertion"},
             {"file":"c.bats","line":30,"dimension":"tests","title":"z2","non_converging":false,"class":"under_assertion"},
             {"file":"d.bats","line":4,"dimension":"tests","title":"z3","non_converging":false,"class":"under_assertion"}],
 "suggestions":[],"conflicts":[],"non_converging":false}
EOF
  run zsh "$S" --changelist "$CL" --round 2 --verdict "awaiting fix"
  [ "$status" -eq 0 ]
  contains "$output" "- by class: new_defect 2, incomplete_propagation 1, under_assertion 3"
}

@test "#1435 tc-corner-class-unstamped-null: an unstamped round OMITS the row rather than printing zeros" {
  # a pre-#1435 changelist, or one the loop had no fix-touched set for: three
  # zeros here would assert a classification nobody made
  cat > "$CL" <<'EOF'
{"round":2,"summary":{"critical":0,"high":1,"low":0,"blocking":1,"conflicts":0},
 "blocking":[{"file":"a.zsh","line":1,"dimension":"bugs","title":"x","non_converging":false}],
 "suggestions":[],"conflicts":[],"non_converging":false}
EOF
  run zsh "$S" --changelist "$CL" --round 2 --verdict "awaiting fix"
  [ "$status" -eq 0 ]
  lacks "$output" "by class:"
}

@test "#1435 a PARTIALLY stamped round omits the row too — all or nothing" {
  cat > "$CL" <<'EOF'
{"round":2,"summary":{"critical":0,"high":2,"low":0,"blocking":2,"conflicts":0},
 "blocking":[{"file":"a.zsh","line":1,"dimension":"bugs","title":"x","non_converging":false,"class":"new_defect"},
             {"file":"b.zsh","line":2,"dimension":"bugs","title":"y","non_converging":false}],
 "suggestions":[],"conflicts":[],"non_converging":false}
EOF
  run zsh "$S" --changelist "$CL" --round 2 --verdict "awaiting fix"
  [ "$status" -eq 0 ]
  lacks "$output" "by class:"
}

@test "#1435 a converged (zero-blocker) round renders no class row" {
  # counting three zeros on a clean round is noise, not information — and the
  # empty array trivially satisfies the "every item is stamped" predicate
  cat > "$CL" <<'EOF'
{"round":3,"summary":{"critical":0,"high":0,"low":0,"blocking":0,"conflicts":0},
 "blocking":[],"suggestions":[],"conflicts":[],"non_converging":false}
EOF
  run zsh "$S" --changelist "$CL" --round 3 --verdict "converged"
  [ "$status" -eq 0 ]
  lacks "$output" "by class:"
}

# --- #1498: --possible-false-trip-continued -----------------------------------
#
# The renderer is a pure function of the changelist, and the changelist carries
# no record of which way the ladder went — an escalating all-ambiguous round and
# an auto-continued one are byte-identical documents. So the LOOP supplies the
# fact, and these pin both halves: the flag changes the line, and its absence
# leaves the output exactly as it was before the flag existed.
pft_changelist() {   # $1 = target file
  cat > "$1" <<'EOF'
{"round":2,"summary":{"critical":0,"high":1,"low":0,"blocking":1,"conflicts":0},
 "blocking":[{"file":"a.py","line":50,"dimension":"bugs","title":"Off-by-one in the retry counter",
              "non_converging":true,"false_trip":false,"possible_false_trip":true,
              "matched_prior":{"line":42,"title":"Off-by-one in the backoff counter"}}],
 "suggestions":[],"conflicts":[],"non_converging":true}
EOF
}

@test "#1498 --possible-false-trip-continued renders the auto-continued line" {
  pft_changelist "$CL"
  run zsh "$S" --changelist "$CL" --round 2 --verdict "v" --possible-false-trip-continued
  [ "$status" -eq 0 ]
  echo "$output" | grep -q -- '- possible false trip auto-continued (#1498): `a.py:50` \[bugs\] matched prior-round blocker at line 42'
  # the evidence a human needs to judge it is still there...
  echo "$output" | grep -q 'Off-by-one in the backoff counter'
  echo "$output" | grep -q 'may be a NEW finding'
  # ...plus what the flag exists to say: the run did not stop, and it gets one
  # such round per identity
  echo "$output" | grep -q 'continued once without a human grant, and a second ambiguous match on this identity escalates'
}

@test "#1498 without the flag the output is byte-identical to before the flag existed" {
  pft_changelist "$CL"
  # `--verdict` is fixed and the only other varying input is the timestamp, so
  # the two runs are compared with it stripped — an unflagged run must not
  # differ from the flagged one by anything BUT the marked line.
  local plain flagged
  plain="$(zsh "$S" --changelist "$CL" --round 2 --verdict "v" | sed 's/([0-9][0-9]:[0-9][0-9]:[0-9][0-9])/(TS)/')"
  flagged="$(zsh "$S" --changelist "$CL" --round 2 --verdict "v" --possible-false-trip-continued | sed 's/([0-9][0-9]:[0-9][0-9]:[0-9][0-9])/(TS)/')"
  # the unflagged render is exactly today's wording
  grep -q -- '- possible false trip: `a.py:50` \[bugs\] matched prior-round blocker at line 42' <<< "$plain"
  run ! grep -q '1498' <<< "$plain"
  run ! grep -q 'auto-continued' <<< "$plain"
  # ...and the ONLY difference between the two is that one line
  [ "$(diff <(printf '%s\n' "$plain") <(printf '%s\n' "$flagged") | grep -c '^[<>]')" -eq 2 ]
}

@test "#1498 the auto-continued line stays distinct from #983's verified false-trip line" {
  # A round can legitimately carry BOTH: one identity-cleared disjoint match
  # (#983, non_converging false) and one ambiguous match the loop continued on
  # (#1498, non_converging true). Collapsing them would tell the human the wrong
  # thing about half the round.
  cat > "$CL" <<'EOF'
{"round":2,"summary":{"critical":0,"high":2,"low":0,"blocking":2,"conflicts":0,"false_trips":1},
 "blocking":[{"file":"a.py","line":50,"dimension":"bugs","title":"Off-by-one in the retry counter",
              "non_converging":true,"false_trip":false,"possible_false_trip":true,
              "matched_prior":{"line":42,"title":"Off-by-one in the backoff counter"}},
             {"file":"m.zsh","line":103,"dimension":"correctness","title":"missing pipefail on the download pipeline",
              "non_converging":false,"false_trip":true,"possible_false_trip":true,
              "matched_prior":{"line":100,"title":"unquoted variable in the matcher loop"}}],
 "suggestions":[],"conflicts":[],"non_converging":true,"false_trips":[{"file":"m.zsh"}]}
EOF
  run zsh "$S" --changelist "$CL" --round 2 --verdict "v" --possible-false-trip-continued
  [ "$status" -eq 0 ]
  echo "$output" | grep -q -- '- possible false trip auto-continued (#1498): `a.py:50`'
  echo "$output" | grep -q -- '- false trip auto-continued (#983): `m.zsh:103`'
  # exactly one of each — neither line rendered for the other one's blocker
  [ "$(grep -c -- '(#1498)' <<< "$output")" -eq 1 ]
  [ "$(grep -c -- '(#983)' <<< "$output")" -eq 1 ]
}

@test "#1498 the flag renders NOTHING on a round with no escalating possible-false-trip set" {
  # The flag is a fact about the ladder, not a line to print unconditionally: a
  # round the loop could never have auto-continued must look the same either way.
  cat > "$CL" <<'EOF'
{"round":2,"summary":{"critical":0,"high":1,"low":0,"blocking":1,"conflicts":0},
 "blocking":[{"file":"a.py","line":43,"dimension":"bugs","title":"Race on shared counter",
              "non_converging":true,"false_trip":false,"possible_false_trip":false,
              "matched_prior":{"line":42,"title":"Race on shared counter"}}],
 "suggestions":[],"conflicts":[],"non_converging":true}
EOF
  run zsh "$S" --changelist "$CL" --round 2 --verdict "v" --possible-false-trip-continued
  [ "$status" -eq 0 ]
  run ! grep -q 'false trip' <<< "$output"
}

@test "#1498 the flag takes no value, and an unknown flag is still a usage error" {
  pft_changelist "$CL"
  # it is a BOOLEAN: the next argument must still be parsed as a flag, not eaten
  run zsh "$S" --changelist "$CL" --possible-false-trip-continued --round 2 --verdict "v"
  [ "$status" -eq 0 ]
  echo "$output" | grep -q '^## Round 2'
  run zsh "$S" --changelist "$CL" --round 2 --verdict "v" --possible-false-trip
  [ "$status" -eq 2 ]
}

# --- #1583: the carry-accounting triple on the round line ---------------------

@test "#1583 AC 5: a stamped carry renders 'carried: confirmed N / re-raised M / unconfirmed K of T' on the round line" {
  cat > "$CL" <<'EOF'
{"round":2,"summary":{"critical":0,"high":0,"low":0,"blocking":0,"conflicts":0},
 "blocking":[],"suggestions":[],"conflicts":[],"non_converging":false,
 "carry_accounting":{"total":3,
   "confirmed":[{"file":"a.py","dimension":"bugs","title":"x"},{"file":"b.py","dimension":"tests","title":"y"}],
   "re_raised":[{"file":"c.py","dimension":"bugs","title":"z"}],
   "unconfirmed":[]}}
EOF
  run zsh "$S" --changelist "$CL" --round 2 --verdict "awaiting fix"
  [ "$status" -eq 0 ]
  echo "$output" | grep -q -- '- blockers: 0, conflicts: 0, suggestions: 0, carried: confirmed 2 / re-raised 1 / unconfirmed 0 of 3'
}

@test "#1583 AC 5: an empty carry (total 0) renders NO carried fragment — there was nothing to account for" {
  cat > "$CL" <<'EOF'
{"round":1,"summary":{"critical":0,"high":0,"low":0,"blocking":0,"conflicts":0},
 "blocking":[],"suggestions":[],"conflicts":[],"non_converging":false,
 "carry_accounting":{"total":0,"confirmed":[],"re_raised":[],"unconfirmed":[]}}
EOF
  run zsh "$S" --changelist "$CL" --round 1 --verdict "converged"
  [ "$status" -eq 0 ]
  echo "$output" | grep -q -- '- blockers: 0, conflicts: 0, suggestions: 0$'
  run -1 grep -q 'carried:' <<< "$output"
}

@test "#1583 AC 5: a changelist WITHOUT the stamp renders '(no accounting)', never three zeros" {
  cat > "$CL" <<'EOF'
{"round":2,"summary":{"critical":0,"high":0,"low":0,"blocking":0,"conflicts":0},
 "blocking":[],"suggestions":[],"conflicts":[],"non_converging":false}
EOF
  run zsh "$S" --changelist "$CL" --round 2 --verdict "converged"
  [ "$status" -eq 0 ]
  echo "$output" | grep -q -- '- blockers: 0, conflicts: 0, suggestions: 0, carried: (no accounting)$'
  run -1 grep -q 'unconfirmed 0' <<< "$output"
}

@test "#1583 AC 5: three DISTINCT non-zero counts render in their own positions — no term can be hardcoded or swapped" {
  cat > "$CL" <<'EOF'
{"round":2,"summary":{"critical":0,"high":0,"low":0,"blocking":0,"conflicts":0},
 "blocking":[],"suggestions":[],"conflicts":[],"non_converging":false,
 "carry_accounting":{"total":6,
   "confirmed":[{"file":"a.py","dimension":"bugs","title":"a"}],
   "re_raised":[{"file":"b.py","dimension":"bugs","title":"b"},{"file":"c.py","dimension":"bugs","title":"c"}],
   "unconfirmed":[{"file":"d.py","dimension":"tests","title":"d"},{"file":"e.py","dimension":"tests","title":"e"},{"file":"f.py","dimension":"tests","title":"f"}]}}
EOF
  run zsh "$S" --changelist "$CL" --round 2 --verdict "awaiting fix"
  [ "$status" -eq 0 ]
  echo "$output" | grep -q -- ', carried: confirmed 1 / re-raised 2 / unconfirmed 3 of 6$'
}

@test "#1583 AC 5: on a round that HAS blockers the triple sits beside the new/carried split, on the same line" {
  cat > "$CL" <<'EOF'
{"round":2,"summary":{"critical":1,"high":1,"low":0,"blocking":2,"conflicts":0},
 "blocking":[{"file":"a.py","line":1,"dimension":"bugs","title":"x","non_converging":true},
             {"file":"b.py","line":2,"dimension":"tests","title":"y","non_converging":false}],
 "suggestions":[],"conflicts":[],"non_converging":true,
 "carry_accounting":{"total":2,"confirmed":[{"file":"c.py","dimension":"bugs","title":"c"}],"re_raised":[{"file":"a.py","dimension":"bugs","title":"x"}],"unconfirmed":[]}}
EOF
  run zsh "$S" --changelist "$CL" --round 2 --verdict "awaiting fix"
  [ "$status" -eq 0 ]
  echo "$output" | grep -q -- '^- blockers: 2 (critical: 1, warning: 1) (new: 1, carried: 1), conflicts: 0, suggestions: 0, carried: confirmed 1 / re-raised 1 / unconfirmed 0 of 2$'
}

@test "a carried entry the risk pass retired renders as 'demoted by risk N' inside the triple, before the total" {
  cat > "$CL" <<'EOF'
{"round":2,"summary":{"critical":0,"high":0,"low":1,"blocking":0,"conflicts":0},
 "blocking":[],"suggestions":[],"conflicts":[],"non_converging":false,
 "carry_accounting":{"total":3,
   "confirmed":[{"file":"a.py","dimension":"bugs","title":"a"}],
   "re_raised":[],"unconfirmed":[],
   "demoted":[{"file":"b.py","dimension":"bugs","title":"b"},{"file":"c.py","dimension":"bugs","title":"c"}]}}
EOF
  run zsh "$S" --changelist "$CL" --round 2 --verdict "awaiting fix"
  [ "$status" -eq 0 ]
  echo "$output" | grep -q -- ', carried: confirmed 1 / re-raised 0 / unconfirmed 0 / demoted by risk 2 of 3$'
}

# --- #1481: every value flag is guarded ---------------------------------------
# A bare `$2` under `nounset` aborted a trailing value flag with zsh's raw
# "parameter not set" and exit 1 — the code this script reserves for bad input
# — and a flag-shaped value was silently taken as the value. Every value
# flag, every arm of the guard. The guard runs in the parse loop, before
# any file is read, so no changelist is needed.

@test "#1481 a value flag given last is a usage error (exit 2), not zsh's raw nounset abort" {
  local f
  for f in --changelist --round --verdict --prev --history --budget --finished --next --ending --estimate; do
    run --separate-stderr zsh "$S" "$f"
    [ "$status" -eq 2 ] || { echo "$f last: expected 2, got $status"; return 1; }
    [ -z "$output" ] || { echo "$f last: stdout not empty"; return 1; }
    contains "$stderr" "render-progress-block: $f requires a value" \
      || { echo "$f last: wrong diagnostic: $stderr"; return 1; }
    lacks "$stderr" "parameter not set" || { echo "$f last: raw nounset abort"; return 1; }
  done
}

@test "#1481 a value flag followed by another flag is a usage error naming that flag" {
  local f
  for f in --changelist --round --verdict --prev --history --budget --finished --next --ending --estimate; do
    run --separate-stderr zsh "$S" "$f" --round 1
    [ "$status" -eq 2 ] || { echo "$f --round: expected 2, got $status"; return 1; }
    [ -z "$output" ] || { echo "$f --round: stdout not empty"; return 1; }
    contains "$stderr" "render-progress-block: $f requires a value (got the flag --round)" \
      || { echo "$f --round: wrong diagnostic: $stderr"; return 1; }
  done
}

@test "#1481 an explicit empty value is a usage error (exit 2)" {
  local f
  for f in --changelist --round --verdict --prev --history --budget --finished --next --ending --estimate; do
    run --separate-stderr zsh "$S" "$f" ""
    [ "$status" -eq 2 ] || { echo "$f '': expected 2, got $status"; return 1; }
    [ -z "$output" ] || { echo "$f '': stdout not empty"; return 1; }
    contains "$stderr" "render-progress-block: $f requires a non-empty value" \
      || { echo "$f '': wrong diagnostic: $stderr"; return 1; }
  done
}

@test "#1481 an unset --prev no longer swallows --history as the previous changelist" {
  # `--prev $VAR` with VAR unset: before the guard `--history` became the prev
  # path and the history file an unexpected argument. Now the refusal names the
  # real mistake.
  echo '{"round":2,"summary":{"blocking":0},"blocking":[]}' > "$CL"
  echo '{"blocking":0}' > "$BATS_TEST_TMPDIR/h.jsonl"
  run --separate-stderr zsh "$S" --changelist "$CL" --round 2 --verdict ok \
    --prev --history "$BATS_TEST_TMPDIR/h.jsonl"
  [ "$status" -eq 2 ]
  [ -z "$output" ]
  contains "$stderr" "render-progress-block: --prev requires a value (got the flag --history)"
}

# --- #1921: risk-demoted findings in the round block ---------------------------

@test "#1921 AC8 demoted suggestions render a count line and one line per finding" {
  cat > "$CL" <<'EOF'
{"round":2,"summary":{"critical":0,"high":1,"low":3,"blocking":1,"conflicts":0,"risk_demoted":2},
 "blocking":[{"file":"a.zsh","line":1,"dimension":"bugs","title":"kept","non_converging":false,
   "risk_assessment":{"p":0.5,"impact":0.7,"risk":0.35,"threshold":"0.05"}}],
 "suggestions":[
   {"file":"tests/a.bats","line":10,"dimension":"tests","title":"mutation drops the `newline` check","demoted":true,
    "risk_assessment":{"p":0.07,"p_why":"w","impact":0.7,"impact_why":"w","risk":0.049,"risk_thousandths":49,"threshold":"0.05","threshold_thousandths":50}},
   {"file":"src/b.zsh","line":null,"dimension":"code_quality","title":"line-less\nforged: line","demoted":true,
    "risk_assessment":{"p":0.01,"p_why":"w","impact":1.0,"impact_why":"w","risk":0.01,"risk_thousandths":10,"threshold":"0.05","threshold_thousandths":50}},
   {"file":"c.zsh","line":3,"dimension":"docs","title":"an ordinary suggestion"}],
 "conflicts":[],"non_converging":false}
EOF
  run zsh "$S" --changelist "$CL" --round 2 --verdict "awaiting fix"
  [ "$status" -eq 0 ]
  [ "$(echo "$output" | grep -c -- '^- demoted by risk threshold (corner_case_risk_threshold = 0.05): 2$')" -eq 1 ]
  echo "$output" | grep -qxF -- '- demoted suggestion: `tests/a.bats:10` [tests] "mutation drops the  newline  check" — p 0.07 × impact 0.7 = risk 0.049 < 0.05'
  # a null line renders no line part, and a newline in the title cannot forge a line
  echo "$output" | grep -qxF -- '- demoted suggestion: `src/b.zsh` [code_quality] "line-less forged: line" — p 0.01 × impact 1.0 = risk 0.01 < 0.05'
  [ "$(echo "$output" | grep -c '^forged')" -eq 0 ]
  # an ordinary suggestion is not listed
  lacks "$output" "an ordinary suggestion"
}

@test "#1921 AC8 with no demoted item the block is byte-identical — stamps alone render nothing" {
  cat > "$CL" <<'EOF'
{"round":1,"summary":{"critical":0,"high":1,"low":1,"blocking":1,"conflicts":0},
 "blocking":[{"file":"a.zsh","line":1,"dimension":"bugs","title":"kept","non_converging":false}],
 "suggestions":[{"file":"c.zsh","line":3,"dimension":"docs","title":"an ordinary suggestion"}],
 "conflicts":[],"non_converging":false}
EOF
  jq '.summary.risk_demoted = 0
      | .blocking[0].risk_assessment = {p: 0.5, impact: 0.7, risk: 0.35, threshold: "0.05"}
      | .suggestions[0].demoted = false' "$CL" > "$BATS_TEST_TMPDIR/stamped.json"
  run zsh "$S" --changelist "$CL" --round 1 --verdict "v"
  [ "$status" -eq 0 ]
  local plain="${output#*$'\n'}"   # drop the heading line, which carries a clock time
  run zsh "$S" --changelist "$BATS_TEST_TMPDIR/stamped.json" --round 1 --verdict "v"
  [ "$status" -eq 0 ]
  [ "${output#*$'\n'}" = "$plain" ]
  lacks "$output" "demoted"
}

# --- #2577: extension-bar demotions in the round block -------------------------

@test "#2577 AC6 an extension round's demotions name the extension bar and its effective threshold" {
  cat > "$CL" <<'EOF'
{"round":6,"summary":{"critical":0,"high":0,"low":1,"blocking":0,"conflicts":0,"risk_demoted":1},
 "blocking":[],
 "suggestions":[
   {"file":"app.py","line":2000,"dimension":"bugs","title":"stale cache never invalidated","demoted":true,
    "risk_assessment":{"p":0.15,"p_why":"w","impact":0.4,"impact_why":"w","risk":0.06,"risk_thousandths":60,"threshold":"0.10","threshold_thousandths":100,"bar":"extension"}}],
 "conflicts":[],"non_converging":false}
EOF
  run zsh "$S" --changelist "$CL" --round 6 --verdict "awaiting fix"
  [ "$status" -eq 0 ]
  [ "$(echo "$output" | grep -c -- '^- demoted by the extension bar (effective threshold = 0.10): 1$')" -eq 1 ]
  echo "$output" | grep -qxF -- '- demoted suggestion: `app.py:2000` [bugs] "stale cache never invalidated" — p 0.15 × impact 0.4 = risk 0.06 < 0.10'
  lacks "$output" "corner_case_risk_threshold"
}

# --- #3447: the root's block at every round boundary ----------------------------
# The root's second call, printed to the human after a round returns: the round
# against its budget, the step finished, the next step, and one
# narrate-estimate.zsh line per step of the next round, verbatim.

boundary_cl() {  # round 2: 3 blockers, 1 new, 2 carried
  cat > "$CL" <<'JSON'
{"round":2,"summary":{"critical":0,"high":3,"low":0,"blocking":3,"conflicts":0},
 "blocking":[{"file":"a.zsh","line":1,"dimension":"bugs","title":"x","non_converging":false},
             {"file":"b.zsh","line":2,"dimension":"bugs","title":"y","non_converging":true},
             {"file":"c.zsh","line":3,"dimension":"tests","title":"z","non_converging":true}],
 "suggestions":[],"conflicts":[],"non_converging":true}
JSON
}

PRIOR_PANEL='estimate for panel: prior — median 11m40s, p80 15m00s over 6 past runs'

@test "#3447 a sourced estimate is printed byte for byte under round N of M, the finished and the next step" {
  boundary_cl
  run --separate-stderr zsh "$S" --changelist "$CL" --round 2 --verdict "blockers remain" \
    --budget 5 --finished decide --next panel --estimate "$PRIOR_PANEL"
  [ "$status" -eq 0 ]
  echo "$output" | grep -qxF -- '- round 2 of 5'
  echo "$output" | grep -qxF -- '- finished: decide'
  echo "$output" | grep -qxF -- '- next: panel'
  echo "$output" | grep -qxF -- "$PRIOR_PANEL"
  echo "$output" | grep -qF -- '(new: 1, carried: 2)'
  # the round-boundary lines follow the verdict line, in this order
  local want; want="$(printf '%s\n' '- blockers remain' '- round 2 of 5' '- finished: decide' '- next: panel' "$PRIOR_PANEL")"
  [ "$(echo "$output" | sed -n '/^- blockers remain$/,$p')" = "$want" ]
}

@test "#3447 estimate lines keep the order given and an estimate that says none stays none" {
  boundary_cl
  run --separate-stderr zsh "$S" --changelist "$CL" --round 2 --verdict "blockers remain" \
    --budget 5 --finished decide --next panel --estimate "$PRIOR_PANEL" \
    --estimate 'estimate for risk: prior — median 2m10s, p80 3m05s over 7 past runs' \
    --estimate 'estimate for fix: no estimate (no data)'
  [ "$status" -eq 0 ]
  [ "$(echo "$output" | grep '^estimate for ' | cut -d: -f1 | tr '\n' ' ')" = "estimate for panel estimate for risk estimate for fix " ]
  echo "$output" | grep -qxF -- 'estimate for fix: no estimate (no data)'
  run --separate-stderr zsh "$S" --changelist "$CL" --round 2 --verdict "blockers remain" \
    --budget 5 --finished loop --next panel --estimate 'gate: reused (tree 56ae3440)' --estimate "$PRIOR_PANEL"
  [ "$status" -eq 0 ]
  echo "$output" | grep -qxF -- 'gate: reused (tree 56ae3440)'
}

@test "#3447 the last round of the budget names its ending and carries no estimate line" {
  boundary_cl
  run --separate-stderr zsh "$S" --changelist "$CL" --round 5 --verdict "blockers remain" \
    --budget 5 --finished decide --ending BUDGET_EXHAUSTED
  [ "$status" -eq 0 ]
  echo "$output" | grep -qxF -- '- round 5 of 5'
  echo "$output" | grep -qxF -- '- next: none, the loop ended BUDGET_EXHAUSTED'
  run ! grep -q '^estimate for' <<< "$output"
  run ! grep -qF 'no estimate' <<< "$output"
}

@test "#3447 a closing-sweep round beyond the budget is labelled as the closing sweep" {
  boundary_cl
  run --separate-stderr zsh "$S" --changelist "$CL" --round 6 --verdict "no blockers" \
    --budget 5 --closing-sweep --finished loop --ending CONVERGED
  [ "$status" -eq 0 ]
  echo "$output" | grep -qxF -- '- round 6 of 5 (closing sweep)'
  echo "$output" | grep -qxF -- '- next: none, the loop ended CONVERGED'
}

@test "#3447 gate, risk and fix are each accepted as the finished and as the next step" {
  boundary_cl
  local s
  for s in gate risk fix; do
    run --separate-stderr zsh "$S" --changelist "$CL" --round 2 --verdict "blockers remain" \
      --budget 5 --finished "$s" --next "$s"
    [ "$status" -eq 0 ]
    echo "$output" | grep -qxF -- "- finished: $s"
    echo "$output" | grep -qxF -- "- next: $s"
  done
}

@test "#3447 without the round-boundary inputs the block equals the golden progress block byte for byte" {
  local F="$REPO_ROOT/tests/fixtures/promotion-labelling"
  run --separate-stderr zsh "$S" --changelist "$F/changelist-unstamped.json" --round 2 --verdict "blockers remain"
  [ "$status" -eq 0 ]
  printf '%s\n' "$output" | sed -E '1s/\([0-9]{2}:[0-9]{2}:[0-9]{2}\)$/(TS)/' > "$BATS_TEST_TMPDIR/got.md"
  printf '\n' >> "$BATS_TEST_TMPDIR/got.md"   # $output drops the block's trailing blank line
  cmp "$BATS_TEST_TMPDIR/got.md" "$F/golden-progress-unstamped.md"
}

@test "#3447 an --estimate that is not a narrate-estimate line exits 2 with nothing on stdout" {
  boundary_cl
  run --separate-stderr zsh "$S" --changelist "$CL" --round 2 --verdict "blockers remain" \
    --budget 5 --finished decide --next panel --estimate '~10 min'
  [ "$status" -eq 2 ]
  [ -z "$output" ]
  contains "$stderr" "--estimate"
  run --separate-stderr zsh "$S" --changelist "$CL" --round 2 --verdict "blockers remain" \
    --budget 5 --finished decide --next panel --estimate 'estimate for panel: ~10 min'
  [ "$status" -eq 2 ]
  [ -z "$output" ]
  contains "$stderr" "--estimate must be a narrate-estimate.zsh line"
  run --separate-stderr zsh "$S" --changelist "$CL" --round 2 --verdict "blockers remain" \
    --budget 5 --finished decide --next panel --estimate $'estimate for panel: x\n- next: fix'
  [ "$status" -eq 2 ]
  [ -z "$output" ]
  contains "$stderr" "one line"
  # the header comment describes the whole-line check the script performs
  local hdr; hdr="$(sed -n '/^#   --estimate/,/^#   Without them/p' "$S" | sed 's/^#[[:space:]]*//' | tr '\n' ' ' | tr -s ' ')"
  contains "$hdr" "--estimate one line, printed verbatim and never added up, that as a whole must match one of narrate-estimate.zsh's own formats or be the literal 'gate: reused (tree <hex id>)': anything else, or a line break, exits 2. Refused with --ending, since no further round follows."
  lacks "$hdr" 'it must start with "estimate for "'
}

@test "#3447 --estimate with --ending exits 2 with nothing on stdout" {
  boundary_cl
  run --separate-stderr zsh "$S" --changelist "$CL" --round 5 --verdict "blockers remain" \
    --budget 5 --finished decide --ending BUDGET_EXHAUSTED --estimate "$PRIOR_PANEL"
  [ "$status" -eq 2 ]
  [ -z "$output" ]
  contains "$stderr" "refused with --ending"
}

@test "#3447 --help names the round-boundary inputs" {
  run --separate-stderr zsh "$S" --help
  [ "$status" -eq 0 ]
  contains "$output" "[--budget M --finished STEP (--next STEP | --ending STATUS) [--closing-sweep] [--estimate LINE]...]"
}

@test "#3447 a malformed or incomplete set of round-boundary inputs exits 2 naming the flag" {
  boundary_cl
  local -a base=(--changelist "$CL" --round 2 --verdict "blockers remain")
  run --separate-stderr zsh "$S" "${base[@]}" --budget five --finished decide --next panel
  [ "$status" -eq 2 ]; [ -z "$output" ]; contains "$stderr" "--budget"
  run --separate-stderr zsh "$S" "${base[@]}" --finished decide --next panel
  [ "$status" -eq 2 ]; [ -z "$output" ]; contains "$stderr" "need --budget"
  run --separate-stderr zsh "$S" "${base[@]}" --budget 5 --next panel
  [ "$status" -eq 2 ]; [ -z "$output" ]; contains "$stderr" "need --finished"
  run --separate-stderr zsh "$S" "${base[@]}" --budget 5 --finished decide
  [ "$status" -eq 2 ]; [ -z "$output" ]; contains "$stderr" "need --next or --ending"
  run --separate-stderr zsh "$S" "${base[@]}" --budget 5 --finished decide --next panel --ending CONVERGED
  [ "$status" -eq 2 ]; [ -z "$output" ]; contains "$stderr" "exclude each other"
  run --separate-stderr zsh "$S" "${base[@]}" --budget 5 --finished review --next panel
  [ "$status" -eq 2 ]; [ -z "$output" ]; contains "$stderr" "--finished must be a round step"
  run --separate-stderr zsh "$S" "${base[@]}" --budget 5 --finished decide --next later
  [ "$status" -eq 2 ]; [ -z "$output" ]; contains "$stderr" "--next must be a round step"
  run --separate-stderr zsh "$S" "${base[@]}" --budget 5 --finished decide --ending converged
  [ "$status" -eq 2 ]; [ -z "$output" ]; contains "$stderr" "--ending must be a loop status"
  run --separate-stderr zsh "$S" "${base[@]}" --closing-sweep
  [ "$status" -eq 2 ]; [ -z "$output" ]; contains "$stderr" "need --budget"
}

@test "#3447 estimates.md records narration at the round boundary and workflow-round.md says how the root builds the block" {
  local E="$REPO_ROOT/development/skills/resolve-issue/reference/review-loop/estimates.md"
  local W="$REPO_ROOT/development/skills/resolve-issue/reference/review-loop/workflow-round.md"
  local e; e="$(tr '\n' ' ' < "$E" | tr -s ' ')"
  contains "$e" "A round runs as one workflow, so the root narrates at the round boundary, not before each dispatch: the progress block it prints after a round returns carries one narrate-estimate.zsh line for each step of the next round, in the round's order, each printed verbatim and never added up."
  contains "$e" "When no further round follows, the block carries no estimate line."
  contains "$e" "closing-sweep and promotion-sub-loop rounds included, and the steps of the next round, at the boundary below. No other wait is covered"
  contains "$e" "How the root builds that block is \`reference/review-loop/workflow-round.md\`'s *A progress block at every round boundary*."
  lacks "$e" "immediately before their dispatch"
  local w; w="$(tr '\n' ' ' < "$W" | tr -s ' ')"
  contains "$w" "**A progress block at every round boundary (#3447).**"
  contains "$w" "On both launch paths, once a clean round result is read, and before the next round's boundary or the run's ending, the root prints one block to the human: the stdout of \`<skill-base-dir>/scripts/render-progress-block.zsh\`, verbatim, called with"
  contains "$w" "\`--changelist <work-dir>/changelist-<R>.json --round <R>\` and \`--verdict\` the loop status;"
  contains "$w" "\`--budget\` the loop status's \`effective_max_rounds\`, less one when its \`closing_sweep_granted\` is true, since that figure then counts the sweep's extra round, and \`--closing-sweep\` when \`closing_sweep_granted\` is true and \`R\` equals \`effective_max_rounds\`;"
  contains "$w" "\`--finished\` the round's last step by #3442's names: \`fix\` when the result's \`verdicts.fix\` is set, else \`loop\`;"
  contains "$w" "\`--next panel\` when the loop status is \`AWAITING_FIX\` and the run goes on to the next round, with one \`--estimate\` for each step that round runs, in the round's order, \`gate\`, \`panel\`, \`decide\`, \`risk\`, \`fix\`: each the stdout of \`narrate-estimate.zsh --step <step>\` with the \`--repo-type\` and \`--sink\` \`estimates.md\` names."
  contains "$w" "A step that round does not run, \`decide\` when round R's launch input has \`decide: false\` and \`risk\` when it lacks \`risk: true\` (\`risk-pass.md\` says when), gets no line: the next round's launch input does not exist yet when the block is printed."
  contains "$w" "When \`--finished\` is \`loop\` and the attestation round R holds, the result's \`gate.attest\` or, with its \`gate\` null, the one its launch input holds in place of a gate, is a full run's bare tree id, the next boundary starts no gate and holds that green one, so its gate line is the literal \`gate: reused (tree <T>)\`, \`T\` that id."
  contains "$w" "When that attestation is \`selected:\`, the next boundary holds no full run's green result and starts the full gate (\`delta-rounds.md\`, item 3), so the gate line stays the \`estimate for gate:\` one; when it is null, that boundary starts no gate at all (\`core.md\`, *No fix pass ran since the last boundary*)."
  contains "$w" "The next gate has no log yet, so its line is the literal \`estimate for gate: no estimate (no data)\`, and the gate is narrated once more when it starts, as \`estimates.md\` says."
  contains "$w" "The \`loop\` step has no estimator and gets no line;"
  contains "$w" "or \`--ending <the loop status>\`, with no \`--estimate\`, whenever no further round follows: on every other loop status, and on an \`AWAITING_FIX\` round that ends in the unattended plain stop below. On a status that escalates, the block is printed before the escalation question, and a round the human then grants reports its budget in its own block."
  contains "$w" "The root adds no figure, sum or round-off of its own."
  contains "$w" "The block the loop appends to \`<work-dir>/progress.md\` is unchanged."
  contains "$w" "A non-zero exit is a call built wrong: fix it and run it again. It never stops the round."
  local h; h="$(tr '\n' ' ' < "$REPO_ROOT/development/skills/resolve-issue/reference/chain-steps/round-handoff.md" | tr -s ' ')"
  contains "$h" "When the result is clean, the root then prints the round's progress block (#3447) before step 3, as the review loop's \`workflow-round.md\` says under *A progress block at every round boundary*."
}

# #3556: on a null attestation the next boundary starts no gate, but the loop
# step runs the whole suite itself, so the block names that wait with the
# gate's existing no-data line (est_re is not widened).
NULL_ATTEST_NEEDLE="The loop step then runs the whole suite itself, and the block shows that wait as the gate's no-data line: the root passes \`--estimate 'estimate for gate: no estimate (no data)'\`."

null_attest_pinned() {  # <workflow-round.md path>
  local w; w="$(tr '\n' ' ' < "$1" | tr -s ' ')"
  contains "$w" "$NULL_ATTEST_NEEDLE"
}

@test "#3556 workflow-round.md tells the root to pass the gate's no-data line on a null attestation" {
  local W="$REPO_ROOT/development/skills/resolve-issue/reference/review-loop/workflow-round.md"
  null_attest_pinned "$W"
  lacks "$(tr '\n' ' ' < "$W" | tr -s ' ')" "so the block gets no gate line"
}

@test "#3556 MUTATION: cutting the null-attestation sentence reds its pin" {
  local W="$REPO_ROOT/development/skills/resolve-issue/reference/review-loop/workflow-round.md"
  local cut="$BATS_TEST_TMPDIR/workflow-round-cut.md"
  tr '\n' ' ' < "$W" | tr -s ' ' | NEEDLE="$NULL_ATTEST_NEEDLE" perl -pe 's/\Q$ENV{NEEDLE}\E//g' > "$cut"
  run null_attest_pinned "$cut"
  [ "$status" -ne 0 ]
}

@test "#3556 the gate's no-data line renders unchanged after a loop-finished round" {
  boundary_cl
  run --separate-stderr zsh "$S" --changelist "$CL" --round 2 --verdict "blockers remain" \
    --budget 5 --finished loop --next panel \
    --estimate 'estimate for gate: no estimate (no data)' --estimate "$PRIOR_PANEL"
  [ "$status" -eq 0 ]
  echo "$output" | grep -qxF -- 'estimate for gate: no estimate (no data)'
}
