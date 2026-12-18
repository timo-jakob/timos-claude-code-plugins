#!/usr/bin/env bats
#
# Behavioral tests for record-grant.zsh (#1576): the writer half of the human
# grant ceiling. It turns "the human granted +3" into a fact on disk
# (`<work-dir>/.max-rounds`) that `resolve-story-loop.zsh --resume` adopts, so a
# conductor whose context compacts cannot resume under the old ceiling — the
# #1558 failure this story exists for.
#
# The reader half (adoption, the four refusal arms, the fresh-run clear, the
# adoption order against #1434, and the end-to-end write-then-resume) lives in
# tests/resolve-story-loop-grant.bats, written against the hook-mode seam.

bats_require_minimum_version 1.5.0
load assertions

setup() {
  export HOME="$BATS_TEST_TMPDIR/home"  # the user-level telemetry default stays out of the real ~/.claude (#1972)
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  S="$REPO_ROOT/development/skills/resolve-issue/scripts/record-grant.zsh"
  W="$BATS_TEST_TMPDIR/wd"
  mkdir -p "$W"
  ST="$W/status.json"
}

# a status JSON with the two fields the writer reads
seed_status() {   # seed_status <max_rounds> <closing_sweep_granted>
  printf '{"status":"BUDGET_EXHAUSTED","rounds":%s,"max_rounds":%s,"closing_sweep_granted":%s}\n' \
    "$1" "$1" "$2" > "$ST"
}

# The loop's own sidecar slack, read from source so a retune moves the fixtures
# with it. Fails loudly rather than yielding an empty string.
sidecar_slack() {
  local v
  v=$(sed -n 's/^typeset -gr MAX_ROUNDS_SIDECAR_SLACK=\([0-9]*\)$/\1/p' "$REPO_ROOT/development/skills/resolve-issue/scripts/resolve-story-loop.zsh")
  [ -n "$v" ] || { echo "could not read MAX_ROUNDS_SIDECAR_SLACK" >&2; return 1; }
  printf '%s' "$v"
}

@test "#1576 a happy grant exits 0, writes .max-rounds and prints ONLY the ceiling" {
  seed_status 5 false
  run --separate-stderr zsh "$S" --work-dir "$W" --status "$ST" --add 3
  [ "$status" -eq 0 ]
  # stdout is the ceiling and nothing else — the conductor echoes it to the
  # human, and a stray diagnostic on stdout would be read as part of the number
  [ "$output" = "8" ]
  [ "$(cat "$W/.max-rounds")" = "8" ]
}

@test "#1576 base+delta: a plain BUDGET_EXHAUSTED at 5 plus 3 is 8" {
  seed_status 5 false
  run zsh "$S" --work-dir "$W" --status "$ST" --add 3
  [ "$status" -eq 0 ]
  [ "$(cat "$W/.max-rounds")" = "8" ]
}

@test "#1576 base+delta: a GRANTED closing sweep is already one past max_rounds, so 5+3 is 9" {
  # reference/interactive/extension-grant.md step 5 says so in prose ("already one past
  # max_rounds"); taking .max_rounds alone would silently buy one round fewer
  # than the human was told they were getting.
  seed_status 5 true
  run zsh "$S" --work-dir "$W" --status "$ST" --add 3
  [ "$status" -eq 0 ]
  [ "$(cat "$W/.max-rounds")" = "9" ]
}

@test "#1576 base+delta: a REPEAT grant compounds off the existing sidecar (8 + 3 = 11)" {
  # The base is max(existing sidecar, status-derived). Recomputing from the
  # command line would make every later grant a no-op at 8, silently capping a
  # run the human kept extending.
  seed_status 5 false
  printf '8\n' > "$W/.max-rounds"
  run zsh "$S" --work-dir "$W" --status "$ST" --add 3
  [ "$status" -eq 0 ]
  [ "$(cat "$W/.max-rounds")" = "11" ]
}

@test "#1576 non-vacuity: without the existing-sidecar base the repeat case would read 8" {
  # Pins that the previous test is really exercising the compounding branch:
  # the SAME invocation with no sidecar present yields 8, not 11.
  seed_status 5 false
  run zsh "$S" --work-dir "$W" --status "$ST" --add 3
  [ "$status" -eq 0 ]
  [ "$(cat "$W/.max-rounds")" = "8" ]
}

@test "#1576 a garbage existing sidecar is ignored, not fatal, and the status JSON becomes the base" {
  seed_status 5 false
  printf 'eight\n' > "$W/.max-rounds"
  run --separate-stderr zsh "$S" --work-dir "$W" --status "$ST" --add 3
  [ "$status" -eq 0 ]
  contains "$stderr" "ignoring an unreadable ceiling"
  [ "$(cat "$W/.max-rounds")" = "8" ]
}

@test "#1576 an older status JSON with no closing_sweep_granted key reads as no grant" {
  # `// false` is the correct reading of a file that predates #1434, not an
  # error — the writer must stay usable against an older work-dir.
  printf '{"status":"BUDGET_EXHAUSTED","max_rounds":5}\n' > "$ST"
  run zsh "$S" --work-dir "$W" --status "$ST" --add 3
  [ "$status" -eq 0 ]
  [ "$(cat "$W/.max-rounds")" = "8" ]
}

@test "#1576 --add must be a positive integer: usage exit 2 and NO file written" {
  seed_status 5 false
  local bad
  for bad in three 0 -1 '' 99999999999999999999; do
    run --separate-stderr zsh "$S" --work-dir "$W" --status "$ST" --add "$bad"
    [ "$status" -eq 2 ]
    # a refused invocation must never leave a ceiling behind
    [ ! -e "$W/.max-rounds" ]
  done
}

@test "#1576 a missing required flag is exit 2, and an unknown flag is exit 2" {
  seed_status 5 false
  run --separate-stderr zsh "$S" --status "$ST" --add 3
  [ "$status" -eq 2 ]
  contains "$stderr" "--work-dir is required"

  run --separate-stderr zsh "$S" --work-dir "$W" --add 3
  [ "$status" -eq 2 ]
  contains "$stderr" "--status is required"

  run --separate-stderr zsh "$S" --work-dir "$W" --status "$ST"
  [ "$status" -eq 2 ]
  contains "$stderr" "--add is required"

  run --separate-stderr zsh "$S" --work-dir "$W" --status "$ST" --add 3 --bogus
  [ "$status" -eq 2 ]
  contains "$stderr" "unknown flag"

  [ ! -e "$W/.max-rounds" ]
}

@test "#1576 a --work-dir that is not a directory is exit 2" {
  seed_status 5 false
  run --separate-stderr zsh "$S" --work-dir "$BATS_TEST_TMPDIR/nope" --status "$ST" --add 3
  [ "$status" -eq 2 ]
  contains "$stderr" "not a directory"
}

@test "#1576 a missing or unusable status JSON is exit 1, not a silent default" {
  # 1 (internal), not 2 (usage): the invocation was well-formed, the input was
  # not. A default here would mint a ceiling from a number nobody supplied.
  run --separate-stderr zsh "$S" --work-dir "$W" --status "$BATS_TEST_TMPDIR/absent.json" --add 3
  [ "$status" -eq 1 ]
  contains "$stderr" "status file missing or empty"

  printf '{"status":"BUDGET_EXHAUSTED"}\n' > "$ST"
  run --separate-stderr zsh "$S" --work-dir "$W" --status "$ST" --add 3
  [ "$status" -eq 1 ]
  contains "$stderr" "no usable max_rounds"
  [ ! -e "$W/.max-rounds" ]
}

@test "#1576 --help prints the signature and exits 0" {
  run zsh "$S" --help
  [ "$status" -eq 0 ]
  contains "$output" "--work-dir DIR --status FILE --add N"
}

@test "#1576 the delta is EXPLICIT: the writer never reads the cumulative grants counter" {
  # AC 3. The conductor's counter is cumulative and stateless, so two
  # invocations at the same count are indistinguishable and no delta can be
  # inferred from it. Pinned as a needle so a later "convenience" reading of
  # that flag cannot creep in.
  run grep -c -- '--grants' "$S"
  [ "$output" = "0" ]
}

@test "#1576 non-vacuity: the grants needle would catch the flag if it were read" {
  # Without this, a renamed flag (or a grep that silently errors) would leave
  # the assertion above passing for the wrong reason.
  local fake="$BATS_TEST_TMPDIR/fake.zsh"
  printf '#!/usr/bin/env zsh\n# reads --grants\n' > "$fake"
  run grep -c -- '--grants' "$fake"
  [ "$output" = "1" ]
}

@test "#1576 a STALE LOWER sidecar never lowers the base — the rule is max(), not assignment" {
  # The compounding branch is a max(): a smaller sidecar left in a re-used
  # work-dir (or a hand-edit) must not drag the grant DOWN. An unconditional
  # `base=$existing` would write 6 here instead of 8, silently buying two
  # rounds fewer than the human was told they were getting.
  seed_status 5 false
  printf '3\n' > "$W/.max-rounds"
  run zsh "$S" --work-dir "$W" --status "$ST" --add 3
  [ "$status" -eq 0 ]
  [ "$(cat "$W/.max-rounds")" = "8" ]
}

@test "#1576 the base prefers effective_max_rounds — the ceiling actually in force" {
  # A status JSON that carries the #1576 key is authoritative: it already
  # counts any grant AND the #1434 sweep round, so the increment lands on what
  # the human was just told the run was working under.
  printf '{"status":"BUDGET_EXHAUSTED","max_rounds":5,"effective_max_rounds":9,"closing_sweep_granted":true}\n' > "$ST"
  run zsh "$S" --work-dir "$W" --status "$ST" --add 3
  [ "$status" -eq 0 ]
  [ "$(cat "$W/.max-rounds")" = "12" ]
}

@test "#1576 non-vacuity: without effective_max_rounds the same fixture falls back to max_rounds+1" {
  # Pins that the test above really exercises the preferred path: drop the key
  # and the fallback reconstructs 5+1, giving 9 rather than 12.
  printf '{"status":"BUDGET_EXHAUSTED","max_rounds":5,"closing_sweep_granted":true}\n' > "$ST"
  run zsh "$S" --work-dir "$W" --status "$ST" --add 3
  [ "$status" -eq 0 ]
  [ "$(cat "$W/.max-rounds")" = "9" ]
}

@test "#1576 a DANGLING value flag is a usage error, never an infinite loop" {
  # `shift 2` with fewer than two positionals leaves the parameters UNCHANGED
  # in zsh, so an unguarded parser re-enters the same arm forever and HANGS the
  # conductor's tool call. The reachable shape is an unquoted empty variable:
  # `--add $N` with N unset leaves `--add` as the last word.
  seed_status 5 false
  # Wrap in a timeout WHERE ONE EXISTS, so a regression fails the test instead
  # of hanging the suite. macOS ships neither `timeout` nor `gtimeout` by
  # default, so the wrapper is optional — the assertions below are the contract
  # either way.
  local -a TO=()
  if command -v timeout >/dev/null 2>&1; then TO=(timeout 10)
  elif command -v gtimeout >/dev/null 2>&1; then TO=(gtimeout 10)
  fi
  local flag
  for flag in --work-dir --status --add; do
    run --separate-stderr "${TO[@]}" zsh "$S" --work-dir "$W" --status "$ST" "$flag"
    printf 'dangling: %s\n' "$flag" >&2
    # 124 would be a timeout killing a hung parser — the regression this pins
    [ "$status" -eq 2 ]
    contains "$stderr" "requires a value"
  done
  [ ! -e "$W/.max-rounds" ]
}

@test "#1576 a flag where a value belongs is refused, not silently consumed" {
  seed_status 5 false
  run --separate-stderr zsh "$S" --work-dir "$W" --status "$ST" --add --work-dir "$W"
  [ "$status" -eq 2 ]
  contains "$stderr" "requires a value"
  [ ! -e "$W/.max-rounds" ]
}

@test "#1576 a stray positional argument is a usage error" {
  seed_status 5 false
  run --separate-stderr zsh "$S" --work-dir "$W" --status "$ST" --add 3 4
  [ "$status" -eq 2 ]
  contains "$stderr" "unexpected argument"
  [ ! -e "$W/.max-rounds" ]
}

@test "#1576 MALFORMED status JSON is diagnosed as invalid, not as a missing key" {
  # The two exit-1 arms send the operator to different remedies: 'invalid JSON'
  # means the file is corrupt, 'no usable max_rounds' means it is well-formed
  # but wrong. Collapsing them would misdirect.
  printf '{"max_rounds": 5\n' > "$ST"
  run --separate-stderr zsh "$S" --work-dir "$W" --status "$ST" --add 3
  [ "$status" -eq 1 ]
  contains "$stderr" "invalid status JSON"
  [ ! -e "$W/.max-rounds" ]
}

@test "#1576 a failed write exits 1, writes no ceiling and leaves no temp debris" {
  # The header contracts `1 internal (… a write that failed)`. An exit 0 here
  # would have the conductor echo an empty ceiling to the human and resume
  # under the old one — #1558's loss, failing silently instead of loudly.
  [ "$(id -u)" -ne 0 ] || skip "runs as root: chmod a-w cannot make the work-dir unwritable"
  seed_status 5 false
  chmod 555 "$W"
  run --separate-stderr zsh "$S" --work-dir "$W" --status "$ST" --add 3
  chmod 755 "$W"
  [ "$status" -eq 1 ]
  contains "$stderr" "could not write"
  [ ! -e "$W/.max-rounds" ]
  # the atomic-write contract's cleanup half
  run bash -c 'ls "$1"/.max-rounds.tmp.* 2>/dev/null | wc -l' _ "$W"
  [ "$(echo "$output" | tr -d '[:space:]')" = "0" ]
}

@test "#1576 a successful write leaves no temp debris either" {
  seed_status 5 false
  run zsh "$S" --work-dir "$W" --status "$ST" --add 3
  [ "$status" -eq 0 ]
  run bash -c 'ls "$1"/.max-rounds.tmp.* 2>/dev/null | wc -l' _ "$W"
  [ "$(echo "$output" | tr -d '[:space:]')" = "0" ]
}

@test "#1576 a zero-byte sidecar is treated as absent by the writer, not as garbage" {
  # Both ends gate on `-s`, so an empty file left by a truncated write must
  # simply not participate — no diagnostic, and the status JSON is the base.
  seed_status 5 false
  : > "$W/.max-rounds"
  run --separate-stderr zsh "$S" --work-dir "$W" --status "$ST" --add 3
  [ "$status" -eq 0 ]
  lacks "$stderr" "ignoring an unreadable ceiling"
  [ "$(cat "$W/.max-rounds")" = "8" ]
}

@test "#1576 the --add width boundary is pinned at 18 digits, both sides" {
  seed_status 5 false
  # 19 digits: refused
  run --separate-stderr zsh "$S" --work-dir "$W" --status "$ST" --add 9999999999999999999
  [ "$status" -eq 2 ]
  contains "$stderr" "at most 18 digits"
  [ ! -e "$W/.max-rounds" ]
  # 18 digits: accepted (the boundary is inclusive)
  run zsh "$S" --work-dir "$W" --status "$ST" --add 999999999999999999
  [ "$status" -eq 0 ]
}

@test "#1576 an over-wide max_rounds in the status JSON is refused, not adopted" {
  printf '{"status":"BUDGET_EXHAUSTED","max_rounds":9999999999999999999}\n' > "$ST"
  run --separate-stderr zsh "$S" --work-dir "$W" --status "$ST" --add 3
  [ "$status" -eq 1 ]
  contains "$stderr" "no usable max_rounds"
  [ ! -e "$W/.max-rounds" ]
}

@test "#1576 the positive-integer arm and the required arm are DISTINCT diagnostics" {
  # `--add ''` is an EXPLICITLY empty value — the `--add "$VAR"` shape with VAR
  # unset — so it lands on its own arm rather than on 'is required', which would
  # read as though the flag was never passed. A non-numeric value lands on
  # 'must be a positive integer'. The earlier loop asserted only the shared exit
  # code, so none of the three messages was actually exercised.
  seed_status 5 false
  run --separate-stderr zsh "$S" --work-dir "$W" --status "$ST" --add ''
  [ "$status" -eq 2 ]
  contains "$stderr" "requires a value (got an empty one)"

  local bad
  for bad in three 0 -1; do
    run --separate-stderr zsh "$S" --work-dir "$W" --status "$ST" --add "$bad"
    printf 'case: %s\n' "$bad" >&2
    [ "$status" -eq 2 ]
    contains "$stderr" "must be a positive integer"
  done
  [ ! -e "$W/.max-rounds" ]
}

@test "#1576 jq missing is the typed exit-1 diagnostic, not a raw zsh error" {
  local BIN="$BATS_TEST_TMPDIR/emptybin"
  mkdir -p "$BIN"
  # zsh itself must still be reachable; jq must not be
  ln -sf "$(command -v zsh)" "$BIN/zsh"
  seed_status 5 false
  run --separate-stderr env PATH="$BIN" zsh "$S" --work-dir "$W" --status "$ST" --add 3
  [ "$status" -eq 1 ]
  contains "$stderr" "jq is required"
  [ ! -e "$W/.max-rounds" ]
}

@test "#1576 the writer CLAMPS a ceiling the loop would reduce, and says so" {
  # "Never echo a ceiling the loop would not honour." The writer reads
  # MAX_ROUNDS_SIDECAR_SLACK out of the loop and bounds what it writes AND
  # echoes, so the number the human is told is the number that will be in force.
  local slack cap
  slack=$(sidecar_slack)
  [ -n "$slack" ]
  cap=$(( 5 + slack ))
  seed_status 5 false
  # an existing sidecar already at the cap, plus another +3, would overshoot
  printf '%s\n' "$cap" > "$W/.max-rounds"
  run --separate-stderr zsh "$S" --work-dir "$W" --status "$ST" --add 3
  [ "$status" -eq 0 ]
  contains "$stderr" "clamping the new ceiling to the loop's soft cap"
  # BOTH the echoed value and the written file are the cap — not base+add
  [ "$output" = "$cap" ]
  [ "$(cat "$W/.max-rounds")" = "$cap" ]
}

@test "#1576 non-vacuity: just below the cap the writer does NOT clamp" {
  # Without this the clamp could fire unconditionally (or the cap be computed
  # wrongly) and the assertion above would still pass.
  local slack cap
  slack=$(sidecar_slack)
  cap=$(( 5 + slack ))
  seed_status 5 false
  printf '%s\n' "$(( cap - 3 ))" > "$W/.max-rounds"
  run --separate-stderr zsh "$S" --work-dir "$W" --status "$ST" --add 3
  [ "$status" -eq 0 ]
  lacks "$stderr" "clamping the new ceiling"
  [ "$(cat "$W/.max-rounds")" = "$cap" ]
}

@test "#1576 an OVER-WIDE existing sidecar is refused by the width guard, not overflowed" {
  # The guard is two-part (`<->` AND 18 digits); the garbage case above exercises
  # only the first. A 19-digit value is all digits, so dropping the width half
  # would take it into the numeric branch and overflow zsh's 64-bit arithmetic
  # to a negative number, silently losing to the status-JSON base with no
  # diagnostic telling the operator the work-dir holds a corrupt ceiling.
  seed_status 5 false
  printf '9999999999999999999\n' > "$W/.max-rounds"
  run --separate-stderr zsh "$S" --work-dir "$W" --status "$ST" --add 3
  [ "$status" -eq 0 ]
  contains "$stderr" "ignoring an unreadable ceiling"
  [ "$(cat "$W/.max-rounds")" = "8" ]
}

@test "#1576 the writer survives without the loop beside it, and says the cap is unenforced" {
  # The slack is read from the sibling script; if it cannot be read the writer
  # must still record the grant (the loop enforces its own cap) — but never
  # silently, since an unreadable constant disables the one guard that keeps
  # this script from echoing a number the loop will reduce.
  local lonely="$BATS_TEST_TMPDIR/lonely"
  mkdir -p "$lonely"
  cp "$S" "$lonely/record-grant.zsh"
  seed_status 5 false
  run --separate-stderr zsh "$lonely/record-grant.zsh" --work-dir "$W" --status "$ST" --add 3
  [ "$status" -eq 0 ]
  [ "$(cat "$W/.max-rounds")" = "8" ]
  contains "$stderr" "could not read MAX_ROUNDS_SIDECAR_SLACK"
}

# --- the grant's source, its ledger and the automatic cap (#2576) -------------

# grant <add> <source> — one grant, with the escalated status at the ceiling now
# in force (the loop's effective_max_rounds), as each resume would leave it
grant() {
  local eff="${3:-}"
  if [ -n "$eff" ]; then
    printf '{"status":"BUDGET_EXHAUSTED","rounds":%s,"max_rounds":5,"effective_max_rounds":%s,"closing_sweep_granted":false}\n' "$eff" "$eff" > "$ST"
  fi
  run --separate-stderr zsh "$S" --work-dir "$W" --status "$ST" --add "$1" --source "$2"
}

@test "#2576 a grant defaults to source human and is appended to the ledger" {
  seed_status 5 false
  run zsh "$S" --work-dir "$W" --status "$ST" --add 3
  [ "$status" -eq 0 ]
  [ "$(jq -c . "$W/grants.jsonl")" = '{"source":"human","add":3,"ceiling":8,"original_max_rounds":5,"round":5}' ]
}

@test "#2576 --max-rounds 5: automatic ceilings are 8, then 10 (cut to the cap), then no grant" {
  grant 3 automatic 5
  [ "$status" -eq 0 ]
  [ "$output" = "8" ]
  grant 3 automatic 8
  [ "$status" -eq 0 ]
  [ "$output" = "10" ]
  contains "$stderr" "cutting the automatic grant to the remaining headroom (would have been 11, cap 10)"
  [ "$(cat "$W/.max-rounds")" = "10" ]
  grant 3 automatic 10
  [ "$status" -eq 3 ]
  [ -z "$output" ]
  contains "$stderr" "no automatic grant"
  # nothing written on the refused grant: two ledger lines, ceiling unchanged
  [ "$(grep -c '' "$W/grants.jsonl")" -eq 2 ]
  [ "$(cat "$W/.max-rounds")" = "10" ]
  [ "$(jq -sc '[.[] | [.source, .add]]' "$W/grants.jsonl")" = '[["automatic",3],["automatic",2]]' ]
}

@test "#2576 the cap is 2 x the ORIGINAL max_rounds, read from the ledger's first line" {
  # a later status JSON whose max_rounds was raised by the caller must not move
  # the cap: the first grant recorded the original
  grant 3 automatic 5
  [ "$status" -eq 0 ]
  printf '{"status":"BUDGET_EXHAUSTED","rounds":8,"max_rounds":8,"effective_max_rounds":8,"closing_sweep_granted":false}\n' > "$ST"
  run --separate-stderr zsh "$S" --work-dir "$W" --status "$ST" --add 3 --source automatic
  [ "$status" -eq 0 ]
  [ "$output" = "10" ]
}

@test "#2576 human grants are not capped by the automatic cap" {
  grant 3 human 5
  grant 3 human 8
  grant 3 human 11
  [ "$status" -eq 0 ]
  [ "$output" = "14" ]
  [ "$(jq -sc '[.[] | .source]' "$W/grants.jsonl")" = '["human","human","human"]' ]
}

@test "#2576 an unknown --source is a usage error and writes nothing" {
  seed_status 5 false
  run --separate-stderr zsh "$S" --work-dir "$W" --status "$ST" --add 3 --source robot
  [ "$status" -eq 2 ]
  [ -z "$output" ]
  contains "$stderr" "--source must be human or automatic"
  [ ! -e "$W/.max-rounds" ]
  [ ! -e "$W/grants.jsonl" ]
}

@test "#2576 the cap bounds grants only, and both statements of it say the closing sweep may still follow" {
  grep -qF '# grants keep today'"'"'s rules. The cap bounds the GRANTS only: the one' "$S"
  grep -qF '# follow a capped grant, once — the safety net is never skipped for the cap.' "$S"
  local arch
  arch="$(tr '\n' ' ' < "$REPO_ROOT/ARCHITECTURE.md" | tr -s ' ')"
  contains "$arch" 'The cap bounds the grants only: the one closing-sweep round the loop grants beyond its ceiling (#1434) may still follow a capped grant, once, as the safety net it is'
}

# --- #3076: the self-guided retry's ledger line --------------------------------

@test "#3076 --guided marks the automatic grant's ledger line, and only that one" {
  seed_status 5 false
  run --separate-stderr zsh "$S" --work-dir "$W" --status "$ST" --add 3 --source automatic --guided
  [ "$status" -eq 0 ]
  [ "$output" = "8" ]
  [ "$(jq -c . "$W/grants.jsonl")" = '{"source":"automatic","add":3,"ceiling":8,"original_max_rounds":5,"round":5,"guided":true}' ]
}

@test "#3076 a second --guided grant in one run is refused with exit 4 and writes nothing" {
  grant 3 automatic 5
  [ "$status" -eq 0 ]
  # the guided grant compounds off the first one's 8 and is cut to the cap of 10
  run --separate-stderr zsh "$S" --work-dir "$W" --status "$ST" --add 3 --source automatic --guided
  [ "$status" -eq 0 ]
  [ "$output" = "10" ]
  printf '{"status":"ESCALATE_NO_CONVERGENCE","rounds":6,"max_rounds":5,"effective_max_rounds":8,"closing_sweep_granted":false}\n' > "$ST"
  run --separate-stderr zsh "$S" --work-dir "$W" --status "$ST" --add 3 --source automatic --guided
  [ "$status" -eq 4 ]
  [ -z "$output" ]
  contains "$stderr" "no self-guided retry — this run already took its one"
  [ "$(grep -c '' "$W/grants.jsonl")" -eq 2 ]
  [ "$(cat "$W/.max-rounds")" = "10" ]
}

@test "#3076 --guided on a human grant is a usage error and writes nothing" {
  seed_status 5 false
  run --separate-stderr zsh "$S" --work-dir "$W" --status "$ST" --add 3 --guided
  [ "$status" -eq 2 ]
  [ -z "$output" ]
  contains "$stderr" "--guided is for --source automatic only"
  [ ! -e "$W/.max-rounds" ]
  [ ! -e "$W/grants.jsonl" ]
}

# --- #3541: the rung-bought grant and the round on every ledger line ----------

# rgrant <rung> <rounds> <effective> — one rung-bought grant at that boundary
rgrant() {
  printf '{"status":"BUDGET_EXHAUSTED","rounds":%s,"max_rounds":5,"effective_max_rounds":%s,"closing_sweep_granted":false}\n' "$2" "$3" > "$ST"
  run --separate-stderr zsh "$S" --work-dir "$W" --status "$ST" --add 3 --source automatic --rung "$1"
}

@test "#3541 every ledger line carries the round it was recorded in" {
  grant 3 automatic 5
  [ "$status" -eq 0 ]
  grant 3 human 8
  [ "$status" -eq 0 ]
  [ "$(jq -sc '[.[] | [.source, .round]]' "$W/grants.jsonl")" = '[["automatic",5],["human",8]]' ]
}

@test "#3541 a status JSON with no usable rounds records the round as null, never a guess" {
  printf '{"status":"BUDGET_EXHAUSTED","max_rounds":5,"closing_sweep_granted":false}\n' > "$ST"
  run --separate-stderr zsh "$S" --work-dir "$W" --status "$ST" --add 3
  [ "$status" -eq 0 ]
  [ "$(jq -c '.round' "$W/grants.jsonl")" = "null" ]
}

@test "#3541 --rung names the rung on the ledger line, rung 1 then rung 2" {
  rgrant 1 5 5
  [ "$status" -eq 0 ]
  [ "$output" = "8" ]
  [ "$(jq -c . "$W/grants.jsonl")" = '{"source":"automatic","add":3,"ceiling":8,"original_max_rounds":5,"round":5,"rung":1}' ]
  # a rung-1 grant recorded before rung 2 was reached: rung 2 buys a second one
  rgrant 2 8 8
  [ "$status" -eq 0 ]
  [ "$output" = "10" ]
  [ "$(jq -sc '[.[] | [.rung, .round, .add]]' "$W/grants.jsonl")" = '[[1,5,3],[2,8,2]]' ]
}

@test "#3541 a second grant bought by the same rung is refused with exit 5 and writes nothing" {
  rgrant 1 5 5
  [ "$status" -eq 0 ]
  rgrant 1 8 8
  [ "$status" -eq 5 ]
  [ -z "$output" ]
  contains "$stderr" "no rung-bought grant — rung 1 already bought this run"
  [ "$(grep -c '' "$W/grants.jsonl")" -eq 1 ]
  [ "$(cat "$W/.max-rounds")" = "8" ]
}

@test "#3541 a rung-bought grant is cut to the remaining headroom, and exits 3 at the cap" {
  grant 3 automatic 5
  [ "$status" -eq 0 ]
  rgrant 2 8 8
  [ "$status" -eq 0 ]
  [ "$output" = "10" ]
  contains "$stderr" "cutting the automatic grant to the remaining headroom (would have been 11, cap 10)"
  # at the critical line: a fresh rung buys nothing, and nothing is written
  rgrant 1 10 10
  [ "$status" -eq 3 ]
  [ -z "$output" ]
  [ "$(grep -c '' "$W/grants.jsonl")" -eq 2 ]
  [ "$(cat "$W/.max-rounds")" = "10" ]
}

@test "#3541 --rung is for automatic grants only, 1 or 2, and never with --guided" {
  seed_status 5 false
  run --separate-stderr zsh "$S" --work-dir "$W" --status "$ST" --add 3 --rung 1
  [ "$status" -eq 2 ]
  contains "$stderr" "--rung is for --source automatic only"
  run --separate-stderr zsh "$S" --work-dir "$W" --status "$ST" --add 3 --source automatic --rung 3
  [ "$status" -eq 2 ]
  contains "$stderr" "--rung must be 1 or 2 (got: 3)"
  run --separate-stderr zsh "$S" --work-dir "$W" --status "$ST" --add 3 --source automatic --rung 1 --guided
  [ "$status" -eq 2 ]
  contains "$stderr" "--rung and --guided are two different grants; pass one"
  run --separate-stderr zsh "$S" --work-dir "$W" --status "$ST" --add 3 --source automatic --rung
  [ "$status" -eq 2 ]
  contains "$stderr" "--rung requires a value"
  [ ! -e "$W/.max-rounds" ]
  [ ! -e "$W/grants.jsonl" ]
}

# --- #3731: the drafted-guidance grant's ledger line ---------------------------

# dverdict <eligible> <keys-json> — the verdict file --drafted reads
dverdict() {
  V="$BATS_TEST_TMPDIR/drafted-verdict.json"
  jq -nc --argjson e "$1" --argjson k "$2" \
    '{converging:false, failures:["stuck","critical"], drafted_grant:{eligible:$e, refusals:(if $e then [] else ["no-suggested-fix"] end), blockers:$k, spent:[]}}' > "$V"
}

@test "#3731 --drafted names the guided carried blockers on the automatic grant's ledger line" {
  seed_status 5 false
  dverdict true '["b.zsh|tests|weak assert","a.zsh|bugs|race"]'
  run --separate-stderr zsh "$S" --work-dir "$W" --status "$ST" --add 3 --source automatic --drafted "$V"
  [ "$status" -eq 0 ]
  [ "$output" = "8" ]
  [ "$(jq -c . "$W/grants.jsonl")" = '{"source":"automatic","add":3,"ceiling":8,"original_max_rounds":5,"round":5,"drafted":["a.zsh|bugs|race","b.zsh|tests|weak assert"]}' ]
}

@test "#3731 a second --drafted grant naming a guided blocker is refused with exit 6 and writes nothing" {
  seed_status 5 false
  dverdict true '["b.zsh|tests|weak assert"]'
  run --separate-stderr zsh "$S" --work-dir "$W" --status "$ST" --add 3 --source automatic --drafted "$V"
  [ "$status" -eq 0 ]
  dverdict true '["c.zsh|bugs|new","b.zsh|tests|weak assert"]'
  run --separate-stderr zsh "$S" --work-dir "$W" --status "$ST" --add 3 --source automatic --drafted "$V"
  [ "$status" -eq 6 ]
  [ -z "$output" ]
  contains "$stderr" "no drafted-guidance grant — a carried blocker it names already ran under its own drafted guidance"
  [ "$(grep -c '' "$W/grants.jsonl")" -eq 1 ]
  [ "$(cat "$W/.max-rounds")" = "8" ]
  # a wholly new carried set buys again, under the cap
  dverdict true '["c.zsh|bugs|new"]'
  run --separate-stderr zsh "$S" --work-dir "$W" --status "$ST" --add 3 --source automatic --drafted "$V"
  [ "$status" -eq 0 ]
  [ "$output" = "10" ]
}

@test "#3731 --drafted refuses a verdict that refused the grant, a missing one, a human grant and a second grant kind" {
  seed_status 5 false
  dverdict false '["b.zsh|tests|weak assert"]'
  run --separate-stderr zsh "$S" --work-dir "$W" --status "$ST" --add 3 --source automatic --drafted "$V"
  [ "$status" -eq 2 ]
  contains "$stderr" "--drafted needs a verdict whose drafted_grant is eligible and names its carried blockers"
  dverdict true '[]'
  run --separate-stderr zsh "$S" --work-dir "$W" --status "$ST" --add 3 --source automatic --drafted "$V"
  [ "$status" -eq 2 ]
  run --separate-stderr zsh "$S" --work-dir "$W" --status "$ST" --add 3 --source automatic --drafted "$BATS_TEST_TMPDIR/none.json"
  [ "$status" -eq 2 ]
  contains "$stderr" "--drafted verdict file missing or empty"
  dverdict true '["b.zsh|tests|weak assert"]'
  run --separate-stderr zsh "$S" --work-dir "$W" --status "$ST" --add 3 --drafted "$V"
  [ "$status" -eq 2 ]
  contains "$stderr" "--drafted is for --source automatic only"
  run --separate-stderr zsh "$S" --work-dir "$W" --status "$ST" --add 3 --source automatic --drafted "$V" --guided
  [ "$status" -eq 2 ]
  contains "$stderr" "--drafted, --guided and --rung are different grants; pass one"
  run --separate-stderr zsh "$S" --work-dir "$W" --status "$ST" --add 3 --source automatic --drafted "$V" --rung 1
  [ "$status" -eq 2 ]
  [ ! -e "$W/.max-rounds" ]
  [ ! -e "$W/grants.jsonl" ]
}

@test "#3731 --drafted at the critical line exits 3 and writes nothing" {
  printf '{"status":"ESCALATE_NO_CONVERGENCE","rounds":10,"max_rounds":5,"effective_max_rounds":10,"closing_sweep_granted":false}\n' > "$ST"
  dverdict true '["b.zsh|tests|weak assert"]'
  run --separate-stderr zsh "$S" --work-dir "$W" --status "$ST" --add 3 --source automatic --drafted "$V"
  [ "$status" -eq 3 ]
  [ -z "$output" ]
  [ ! -e "$W/grants.jsonl" ]
}
