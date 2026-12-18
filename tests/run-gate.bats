#!/usr/bin/env bats
#
# Behavioural tests for run-gate.zsh (#980): the single blessed bats-gate
# runner for /development:resolve-issue. What these pin down:
#   * the suite runs EXACTLY ONCE per invocation (no double-run for counting),
#     across the green, red AND degraded paths;
#   * ok/not-ok counts come from the TAP and are correct (asserted with jq on
#     the machine-readable stdout summary, not a substring grep);
#   * STREAM SEPARATION: the JSON summary is the sole thing on stdout, while the
#     TAP mirror and the DEGRADED warning go to stderr;
#   * run-gate exits with the suite's REAL exit code (green 0, red non-zero),
#     and a run that reports ZERO tests is FORCED to a non-zero (red) exit;
#   * job count is derived from the CPU count (getconf), floored/guarded, and
#     passed to bats as --jobs;
#   * GNU parallel absent (or a non-GNU `parallel`, e.g. moreutils) ->
#     sequential-degraded: real exit, a LOUD stderr warning, and the machine
#     marker — while a 1-core host is plain `sequential`, never degraded.
#
# `bats` is stubbed via GATE_BATS_BIN (fast, deterministic; the stub records
# each call, emits a canned TAP fixture, exits a chosen code). `parallel`
# GNU-ness is forced via GATE_PARALLEL_BIN (a stub whose --version prints "GNU
# parallel" = present; a non-GNU stub or a missing name = absent), and the core
# count via GATE_NPROC — so the tests never depend on the host.

bats_require_minimum_version 1.5.0
load assertions

setup() {
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  S="$REPO_ROOT/development/skills/resolve-issue/scripts/run-gate.zsh"

  TESTS_DIR="$BATS_TEST_TMPDIR/tests"; mkdir -p "$TESTS_DIR"

  CALLS="$BATS_TEST_TMPDIR/calls"      # one line appended per bats invocation
  ARGV="$BATS_TEST_TMPDIR/argv"        # argv of the last bats invocation
  TAPFIX="$BATS_TEST_TMPDIR/tap.fix"   # canned TAP the stub emits

  STUB="$BATS_TEST_TMPDIR/bats-stub.sh"
  cat > "$STUB" <<'EOF'
#!/usr/bin/env bash
# the signal the gate forwards to its suite (#1848)
trap 'echo TERM > "$BATS_TEST_TMPDIR/stub-sig"; exit 143' TERM
# a solo re-run (#2962): one file, no --jobs. Recorded apart from the parallel
# run's call; it fails when its file's basename is in STUB_SOLO_FAIL.
if [[ $# -eq 1 && "$1" == *.bats ]]; then
  echo "$1" >> "$BATS_TEST_TMPDIR/solo-calls"
  [[ -n "${STUB_SOLO_SLEEP:-}" ]] && { echo $$ > "$BATS_TEST_TMPDIR/solo-pid"; sleep "$STUB_SOLO_SLEEP" & wait; }
  if [[ " ${STUB_SOLO_FAIL:-} " == *" $(basename "$1") "* ]]; then
    printf '1..2\nok 1 solo\nnot ok 2 solo\n# (in test file %s, line 3)\n' "$1"
    exit "${STUB_SOLO_EXIT:-1}"
  fi
  printf '1..2\nok 1 solo\nok 2 solo\n'
  exit 0
fi
echo "call" >> "$CALLS"
printf '%s\n' "$*" > "$ARGV"
# what the suite saw while it ran: its niceness, and the slot registry
ps -o nice= -p $$ | tr -d ' ' > "$BATS_TEST_TMPDIR/stub-nice"
ls "${STUB_LS_DIR:-${GATE_SLOTS_DIR:-}}" > "$BATS_TEST_TMPDIR/stub-slots" 2>/dev/null
echo $$ > "$BATS_TEST_TMPDIR/stub-pid"
# the gate is the grandparent: gate -> the suite's subshell -> (nice exec) stub
ps -o ppid= -p "$PPID" | tr -d ' ' > "$BATS_TEST_TMPDIR/stub-gate-pid"
# the gate's own slot CONTENT, and the gate's true start time stamped the way a
# reader compares it — so a test can pin the writer half of the slot format (#1847)
gatepid="$(cat "$BATS_TEST_TMPDIR/stub-gate-pid")"
cat "${STUB_LS_DIR:-${GATE_SLOTS_DIR:-}}/$gatepid" > "$BATS_TEST_TMPDIR/stub-slot-content" 2>/dev/null
TZ=UTC LC_ALL=C ps -o lstart= -p "$gatepid" > "$BATS_TEST_TMPDIR/stub-gate-lstart"
cat "$TAPFIX"
# the JUnit report bats writes into --output DIR (#1973): a canned one, when set
prev=""; for a in "$@"; do [[ "$prev" == "--output" ]] && outdir="$a"; prev="$a"; done
[[ -n "${outdir:-}" && -n "${STUB_JUNIT:-}" ]] && cp "$STUB_JUNIT" "$outdir/report.xml"
# kill the suite's subshell, the one that writes bats' exit code, before it can
[[ -n "${STUB_KILL_PARENT:-}" ]] && kill -9 "$PPID"
# in the background: bash runs a trap only between commands, so a foreground
# sleep would hold the TERM until it ended
[[ -n "${STUB_SLEEP:-}" ]] && { sleep "$STUB_SLEEP" & wait; }
exit "${STUB_EXIT:-0}"
EOF
  chmod +x "$STUB"

  # The slot registry (#1798) is injected per test: the real one is shared by
  # every gate on the host — including the gate that may be running THIS suite,
  # whose own slot would otherwise halve every jobs assertion below.
  export GATE_SLOTS_DIR="$BATS_TEST_TMPDIR/slots"
  LIVE_PIDS=()

  # A "GNU parallel present" seam target: its --version says so.
  PAR_GNU="$BATS_TEST_TMPDIR/parallel-gnu"
  cat > "$PAR_GNU" <<'EOF'
#!/usr/bin/env bash
echo "GNU parallel 20260722"
EOF
  chmod +x "$PAR_GNU"

  # A NON-GNU `parallel` (moreutils-style): exists, but --version is not GNU.
  PAR_NONGNU="$BATS_TEST_TMPDIR/parallel-moreutils"
  cat > "$PAR_NONGNU" <<'EOF'
#!/usr/bin/env bash
echo "parallel from moreutils 0.68"
EOF
  chmod +x "$PAR_NONGNU"

  # default: a green 3-ok TAP
  cat > "$TAPFIX" <<'EOF'
1..3
ok 1 first
ok 2 second
ok 3 third
EOF
}

# run-gate with stdout/stderr SEPARATED ($output=stdout JSON, $stderr=TAP+warn).
# `env -u` clears any ambient GATE_* the host shell exported, so the unset-derivation
# test is honest; a caller re-setting them via "$@" still wins (env is left-to-right).
run_gate() {  # extra env pairs precede the fixed ones
  run --separate-stderr env -u GATE_NPROC -u GATE_PARALLEL_BIN \
    GATE_BATS_BIN="$STUB" CALLS="$CALLS" ARGV="$ARGV" TAPFIX="$TAPFIX" \
    "$@" \
    zsh "$S" --tests-dir "$TESTS_DIR"
}

calls() { wc -l < "$CALLS" | tr -d ' '; }

teardown() {
  (( ${#LIVE_PIDS[@]} )) && kill "${LIVE_PIDS[@]}" 2>/dev/null
  return 0
}

# Print the PID of a running process for the teardown to kill — the CALLER
# records it in LIVE_PIDS, since `$(spawn_live)` runs in a subshell. Spawned
# inside that substitution so it is not this shell's job (no "Terminated" noise
# when teardown kills it); its fds are closed so neither the substitution nor
# bats (fd 3) waits on it.
spawn_live() {
  (sleep 300 </dev/null >/dev/null 2>&1 3>&- & echo $!)
}

# Register one "other live gate": a real, running process (so its PID is alive)
# whose slot records its true start time — exactly what a live gate writes.
live_slot() {
  mkdir -p "$GATE_SLOTS_DIR"
  local p; p="$(spawn_live)"
  LIVE_PIDS+=("$p")    # spawn_live ran in a subshell: record the PID here
  TZ=UTC LC_ALL=C ps -o lstart= -p "$p" > "$GATE_SLOTS_DIR/$p"
}

# A slot whose gate is gone: its PID names no running process.
dead_pid() {
  sleep 0 3>&- &
  local p=$!
  wait "$p"
  echo "$p"
}

# ---- usage / preconditions --------------------------------------------------

@test "usage: unknown flag exits 2" {
  run env GATE_BATS_BIN="$STUB" CALLS="$CALLS" ARGV="$ARGV" TAPFIX="$TAPFIX" \
    zsh "$S" --bogus
  [ "$status" -eq 2 ]
}

@test "usage: missing tests dir exits 2" {
  run env GATE_BATS_BIN="$STUB" CALLS="$CALLS" ARGV="$ARGV" TAPFIX="$TAPFIX" \
    zsh "$S" --tests-dir "$BATS_TEST_TMPDIR/nope"
  [ "$status" -eq 2 ]
}

@test "usage: unwritable --tap-out exits 2 (not a misread red suite)" {
  run env GATE_BATS_BIN="$STUB" CALLS="$CALLS" ARGV="$ARGV" TAPFIX="$TAPFIX" \
    GATE_PARALLEL_BIN="$PAR_GNU" GATE_NPROC=4 \
    zsh "$S" --tests-dir "$TESTS_DIR" --tap-out "$BATS_TEST_TMPDIR/nodir/x.tap"
  [ "$status" -eq 2 ]
}

@test "usage: no TAP temp file (unusable TMPDIR) exits 2, not the bats-missing 127" {
  run_gate TMPDIR="$BATS_TEST_TMPDIR/no-such-dir" GATE_PARALLEL_BIN="$PAR_GNU" GATE_NPROC=4
  [ "$status" -eq 2 ]
  contains "$stderr" "could not create a TAP temp file"
}

@test "usage: no exit-code temp file (unusable TMPDIR, --tap-out given) exits 2" {
  run --separate-stderr env GATE_BATS_BIN="$STUB" CALLS="$CALLS" ARGV="$ARGV" TAPFIX="$TAPFIX" \
    GATE_PARALLEL_BIN="$PAR_GNU" GATE_NPROC=4 TMPDIR="$BATS_TEST_TMPDIR/no-such-dir" \
    zsh "$S" --tests-dir "$TESTS_DIR" --tap-out "$BATS_TEST_TMPDIR/out.tap"
  [ "$status" -eq 2 ]
  contains "$stderr" "could not create an exit-code temp file"
}

@test "missing bats binary exits 127 — fail-fast, with the install hint and no summary" {
  # `run -127` (not a bare `run` + status check): 127 is the EXPECTED exit here,
  # and declaring it inline is what tells bats the "command not found" is
  # deliberate rather than a typo'd command — otherwise every full-suite run
  # ends in a BW01 advisory block, training the reader to skim past warnings.
  run -127 --separate-stderr env GATE_BATS_BIN="$BATS_TEST_TMPDIR/no-such-bats" \
    zsh "$S" --tests-dir "$TESTS_DIR"
  # Status alone would NOT pin the contract: 127 is what the shell itself
  # returns for a not-found command, so deleting the `command -v` guard and
  # falling through to invoking $bats_bin would still exit 127 and keep this
  # test green. Assert what the guard is FOR — the actionable message, and a
  # fail-fast that emits no summary for a suite that never ran.
  contains "$stderr" "bats binary not found"
  contains "$stderr" "brew install bats-core"
  [ -z "$output" ]
}

@test "--help exits 0 and prints the usage header, not code" {
  run env GATE_BATS_BIN="$STUB" zsh "$S" --help
  [ "$status" -eq 0 ]
  echo "$output" | grep -q 'run-gate.zsh'
  # must NOT leak the code that follows the header
  run ! grep -q 'emulate -L zsh' <<< "$output"
}

# ---- green: single run, correct counts, clean stdout ------------------------

@test "green: exit 0, jq counts correct, bats invoked exactly ONCE, stdout is pure JSON" {
  run_gate GATE_PARALLEL_BIN="$PAR_GNU" GATE_NPROC=4 STUB_EXIT=0
  [ "$status" -eq 0 ]
  [ "$(calls)" -eq 1 ]
  # $output is stdout ONLY (separated) and must be a single well-formed JSON obj
  echo "$output" | jq -e '.mode=="parallel" and .ok==3 and .not_ok==0 and .total==3 and .exit==0 and .jobs==4'
  # the default (mktemp) tap path is a real file holding the TAP
  local tapf; tapf="$(echo "$output" | jq -r '.tap')"
  [ -f "$tapf" ]
  grep -q '^ok 1 first' "$tapf"
}

@test "green: TAP + human line go to STDERR, never stdout" {
  run_gate GATE_PARALLEL_BIN="$PAR_GNU" GATE_NPROC=4 STUB_EXIT=0
  # save captures — a later `run !` clobbers $output/$stderr
  local out="$output" err="$stderr"
  # stdout carries no TAP lines
  run ! grep -qE '^ok |^1\.\.' <<< "$out"
  # stderr carries the mirrored TAP (live progress) AND the human count line
  echo "$err" | grep -q '^ok 1 first'
  echo "$err" | grep -q '^1\.\.3'
  echo "$err" | grep -q 'run-gate: mode=parallel'
}

# ---- red: real exit propagated ----------------------------------------------

@test "red: propagates bats' real non-zero exit, not-ok counted, single run" {
  cat > "$TAPFIX" <<'EOF'
1..3
ok 1 first
not ok 2 second
ok 3 third
EOF
  run_gate GATE_PARALLEL_BIN="$PAR_GNU" GATE_NPROC=4 STUB_EXIT=1
  [ "$status" -eq 1 ]
  [ "$(calls)" -eq 1 ]
  echo "$output" | jq -e '.ok==2 and .not_ok==1 and .total==3 and .exit==1'
}

@test "red: a distinctive exit code is passed through verbatim" {
  run_gate GATE_PARALLEL_BIN="$PAR_GNU" GATE_NPROC=4 STUB_EXIT=7
  [ "$status" -eq 7 ]
  echo "$output" | jq -e '.exit==7'
}

# ---- zero tests must never read green ---------------------------------------

@test "zero tests (1..0) with a green bats exit is FORCED to a non-zero exit" {
  cat > "$TAPFIX" <<'EOF'
1..0
EOF
  run_gate GATE_PARALLEL_BIN="$PAR_GNU" GATE_NPROC=4 STUB_EXIT=0
  [ "$status" -ne 0 ]
  echo "$output" | jq -e '.total==0'
  echo "$stderr" | grep -qi '0 tests ran'
}

# ---- job derivation ---------------------------------------------------------

@test "parallel mode: GATE_NPROC jobs passed to bats as --jobs" {
  run_gate GATE_PARALLEL_BIN="$PAR_GNU" GATE_NPROC=6 STUB_EXIT=0
  [ "$status" -eq 0 ]
  echo "$output" | jq -e '.mode=="parallel" and .jobs==6'
  grep -q -- '--jobs 6' "$ARGV"
}

@test "job derivation: unset GATE_NPROC derives jobs from getconf (>=1)" {
  local expected; expected="$(getconf _NPROCESSORS_ONLN 2>/dev/null || echo 1)"
  run_gate GATE_PARALLEL_BIN="$PAR_GNU" STUB_EXIT=0
  [ "$status" -eq 0 ]
  echo "$output" | jq -e --argjson n "$expected" '.jobs==$n and .jobs>=1'
}

@test "job derivation: GATE_NPROC=0 is floored to 1 -> sequential, no --jobs" {
  run_gate GATE_PARALLEL_BIN="$PAR_GNU" GATE_NPROC=0 STUB_EXIT=0
  [ "$status" -eq 0 ]
  echo "$output" | jq -e '.jobs==1 and .mode=="sequential"'
  run ! grep -q -- '--jobs' "$ARGV"
}

@test "job derivation: non-numeric GATE_NPROC -> jobs=1, sequential" {
  run_gate GATE_PARALLEL_BIN="$PAR_GNU" GATE_NPROC=abc STUB_EXIT=0
  [ "$status" -eq 0 ]
  echo "$output" | jq -e '.jobs==1 and .mode=="sequential"'
}

@test "1 core with GNU parallel present: sequential (not degraded), no --jobs" {
  run_gate GATE_PARALLEL_BIN="$PAR_GNU" GATE_NPROC=1 STUB_EXIT=0
  local out="$output" err="$stderr"
  [ "$status" -eq 0 ]
  echo "$out" | jq -e '.mode=="sequential"'
  run ! grep -q -- '--jobs' "$ARGV"
  # a 1-core host must NOT emit the degraded nag
  run ! grep -q 'DEGRADED' <<< "$err"
}

# ---- shared CPU budget across concurrent gates (#1798) ----------------------
# The CPU count (GATE_NPROC) and the slot registry (GATE_SLOTS_DIR) are injected;
# "other live gates" are real sleeping processes with correctly-stamped slots,
# so no second gate ever runs.

@test "shared budget: no other live gate -> jobs = CPU count, summary keys unchanged" {
  run_gate GATE_PARALLEL_BIN="$PAR_GNU" GATE_NPROC=6 STUB_EXIT=0
  [ "$status" -eq 0 ]
  echo "$output" | jq -e '.mode=="parallel" and .jobs==6'
  grep -q -- '--jobs 6' "$ARGV"
  # the machine summary's key set is pinned — #1973 added scope, wall_s and
  # files, #2962 flaky, and the shared budget adds nothing of its own
  echo "$output" | jq -e 'keys == (["exit","files","flaky","jobs","mode","not_ok","ok","scope","tap","total","tree","wall_s"])'
  # a lone gate prints no sharing note
  run ! grep -q 'other live gate' <<< "$stderr"
}

@test "shared budget: the gate holds its own slot while the suite runs, and removes it on a normal exit" {
  # a non-UTC zone, so a writer that stops normalising to UTC fails on every
  # host — the UTC CI runner included — not only on a non-UTC one
  run_gate TZ=Pacific/Auckland GATE_PARALLEL_BIN="$PAR_GNU" GATE_NPROC=6 STUB_EXIT=0
  [ "$status" -eq 0 ]
  # the stub saw exactly one slot (the gate's own) while it ran ...
  [ "$(wc -l < "$BATS_TEST_TMPDIR/stub-slots" | tr -d ' ')" -eq 1 ]
  grep -qE '^[0-9]+$' "$BATS_TEST_TMPDIR/stub-slots"
  # ... named for the gate itself, and holding exactly the start time another
  # gate reads back for that PID — else each concurrent gate would prune the
  # other's slot as an orphan and take every core (#1847). -s first: cmp on two
  # empty files would pass on a slot the stub never managed to read.
  grep -qx "$(cat "$BATS_TEST_TMPDIR/stub-gate-pid")" "$BATS_TEST_TMPDIR/stub-slots"
  [ -s "$BATS_TEST_TMPDIR/stub-gate-lstart" ]
  cmp "$BATS_TEST_TMPDIR/stub-gate-lstart" "$BATS_TEST_TMPDIR/stub-slot-content"
  # ... and none is left behind
  [ -z "$(ls -A "$GATE_SLOTS_DIR")" ]
}

@test "shared budget: a red suite still removes the gate's own slot" {
  run_gate GATE_PARALLEL_BIN="$PAR_GNU" GATE_NPROC=6 STUB_EXIT=1
  [ "$status" -eq 1 ]
  [ -z "$(ls -A "$GATE_SLOTS_DIR")" ]
}

@test "shared budget: 3 other live gates on 10 CPUs -> jobs = floor(10/4) = 2, reported in the summary" {
  live_slot; live_slot; live_slot
  run_gate GATE_PARALLEL_BIN="$PAR_GNU" GATE_NPROC=10 STUB_EXIT=0
  [ "$status" -eq 0 ]
  echo "$output" | jq -e '.mode=="parallel" and .jobs==2'
  grep -q -- '--jobs 2' "$ARGV"
  contains "$stderr" "3 other live gate(s)"
  # live gates' slots are theirs — never pruned
  [ "$(ls "$GATE_SLOTS_DIR" | wc -l | tr -d ' ')" -eq 3 ]
}

@test "shared budget: 1 other live gate on 7 CPUs -> jobs = floor(7/2) = 3 (floor, not round)" {
  live_slot
  # a non-UTC zone for the gate: its slot comparison must not depend on TZ
  run_gate TZ=Pacific/Auckland GATE_PARALLEL_BIN="$PAR_GNU" GATE_NPROC=7 STUB_EXIT=0
  [ "$status" -eq 0 ]
  echo "$output" | jq -e '.jobs==3'
  grep -q -- '--jobs 3' "$ARGV"
}

@test "shared budget: more live gates than CPUs -> jobs floored to 1, sequential, and the gate never waits" {
  live_slot; live_slot; live_slot; live_slot; live_slot
  SECONDS=0
  run_gate GATE_PARALLEL_BIN="$PAR_GNU" GATE_NPROC=2 STUB_EXIT=0
  [ "$SECONDS" -lt 10 ]
  [ "$status" -eq 0 ]
  # it ran the suite at once, at a share of one job — no slot to wait for
  [ "$(calls)" -eq 1 ]
  echo "$output" | jq -e '.jobs==1 and .mode=="sequential" and .ok==3'
  run ! grep -q -- '--jobs' "$ARGV"
}

@test "shared budget: a one-job share on a multi-core host without GNU parallel is still DEGRADED" {
  live_slot; live_slot; live_slot
  run_gate GATE_PARALLEL_BIN="no-such-parallel-xyz" GATE_NPROC=2 STUB_EXIT=0
  [ "$status" -eq 0 ]
  echo "$output" | jq -e '.jobs==1 and .mode=="sequential-degraded"'
  # the slowdown is the CPU count's, not the one-job share's
  contains "$stderr" "2x slower on this 2-core machine"
}

@test "shared budget: an orphaned slot (dead PID) is NOT counted and is removed" {
  mkdir -p "$GATE_SLOTS_DIR"
  local dead; dead="$(dead_pid)"
  echo "Thu Jan  1 00:00:00 1970" > "$GATE_SLOTS_DIR/$dead"
  run_gate GATE_PARALLEL_BIN="$PAR_GNU" GATE_NPROC=8 STUB_EXIT=0
  [ "$status" -eq 0 ]
  # counting the orphan would halve the share to 4
  echo "$output" | jq -e '.jobs==8'
  [ ! -e "$GATE_SLOTS_DIR/$dead" ]
}

@test "shared budget: a slot whose PID was REUSED (start time differs) is an orphan too" {
  mkdir -p "$GATE_SLOTS_DIR"
  local p; p="$(spawn_live)"
  LIVE_PIDS+=("$p")
  # a live PID, but not the process that wrote this slot
  echo "Thu Jan  1 00:00:00 1970" > "$GATE_SLOTS_DIR/$p"
  run_gate GATE_PARALLEL_BIN="$PAR_GNU" GATE_NPROC=8 STUB_EXIT=0
  [ "$status" -eq 0 ]
  echo "$output" | jq -e '.jobs==8'
  [ ! -e "$GATE_SLOTS_DIR/$p" ]
}

@test "shared budget: a live gate beside an orphan counts once — the orphan is pruned, the live slot kept" {
  live_slot
  local live="${LIVE_PIDS[0]}" dead; dead="$(dead_pid)"
  echo "Thu Jan  1 00:00:00 1970" > "$GATE_SLOTS_DIR/$dead"
  run_gate GATE_PARALLEL_BIN="$PAR_GNU" GATE_NPROC=8 STUB_EXIT=0
  [ "$status" -eq 0 ]
  echo "$output" | jq -e '.jobs==4'
  [ -e "$GATE_SLOTS_DIR/$live" ]
  [ ! -e "$GATE_SLOTS_DIR/$dead" ]
}

@test "shared budget: a non-PID file in the registry is neither counted nor removed" {
  mkdir -p "$GATE_SLOTS_DIR"
  echo x > "$GATE_SLOTS_DIR/README"
  run_gate GATE_PARALLEL_BIN="$PAR_GNU" GATE_NPROC=8 STUB_EXIT=0
  [ "$status" -eq 0 ]
  echo "$output" | jq -e '.jobs==8'
  [ -e "$GATE_SLOTS_DIR/README" ]
}

@test "shared budget: an unusable registry is not fatal — all CPUs, unshared, said on stderr" {
  echo "not a dir" > "$BATS_TEST_TMPDIR/slotfile"
  run_gate GATE_SLOTS_DIR="$BATS_TEST_TMPDIR/slotfile" GATE_PARALLEL_BIN="$PAR_GNU" GATE_NPROC=6 STUB_EXIT=0
  [ "$status" -eq 0 ]
  echo "$output" | jq -e '.jobs==6 and .ok==3'
  contains "$stderr" "slot registry unusable"
}

@test "shared budget: the suite runs under nice (10 above the gate's own niceness, capped at the host's maximum)" {
  local base max; base="$(ps -o nice= -p $$ | tr -d ' ')"
  # the host's maximum niceness (19 on Linux, 20 on macOS): nice clamps to it
  max="$(nice -n 40 sh -c 'ps -o nice= -p $$' | tr -d ' ')"
  local want=$(( base + 10 )); (( want > max )) && want=$max
  run_gate GATE_PARALLEL_BIN="$PAR_GNU" GATE_NPROC=4 STUB_EXIT=0
  [ "$status" -eq 0 ]
  [ "$(cat "$BATS_TEST_TMPDIR/stub-nice")" -eq "$want" ]
}

# Start a gate in the background whose suite blocks, wait until the suite runs,
# send $1, and leave $gate_rc / $gate_pid / $suite_pid for the caller to assert.
signal_gate() {
  env -u GATE_NPROC -u GATE_PARALLEL_BIN \
    GATE_BATS_BIN="$STUB" CALLS="$CALLS" ARGV="$ARGV" TAPFIX="$TAPFIX" \
    GATE_PARALLEL_BIN="$PAR_GNU" GATE_NPROC=4 STUB_SLEEP=60 \
    zsh "$S" --tests-dir "$TESTS_DIR" >/dev/null 2>&1 3>&- &
  gate_pid=$!
  local i
  for i in $(seq 1 100); do
    [ -s "$BATS_TEST_TMPDIR/stub-pid" ] && break
    sleep 0.1
  done
  suite_pid="$(cat "$BATS_TEST_TMPDIR/stub-pid")"
  [ -e "$GATE_SLOTS_DIR/$gate_pid" ]     # registered while the suite runs
  kill -"$1" "$gate_pid"
  gate_rc=0
  wait "$gate_pid" || gate_rc=$?
  # the suite was forwarded the signal; give it a moment to go
  for i in $(seq 1 50); do
    kill -0 "$suite_pid" 2>/dev/null || break
    sleep 0.1
  done
}

@test "shared budget: SIGTERM removes the gate's own slot at once and stops its suite" {
  SECONDS=0
  signal_gate TERM
  [ "$gate_rc" -eq 143 ]
  [ ! -e "$GATE_SLOTS_DIR/$gate_pid" ]
  run ! kill -0 "$suite_pid"
  [ "$(cat "$BATS_TEST_TMPDIR/stub-sig")" = TERM ]
  # at once — not after the 60 s suite would have finished by itself
  [ "$SECONDS" -lt 30 ]
}

@test "shared budget: SIGINT removes the gate's own slot at once and stops its suite" {
  SECONDS=0
  signal_gate INT
  [ "$gate_rc" -eq 130 ]
  [ ! -e "$GATE_SLOTS_DIR/$gate_pid" ]
  run ! kill -0 "$suite_pid"
  [ "$(cat "$BATS_TEST_TMPDIR/stub-sig")" = TERM ]
  [ "$SECONDS" -lt 30 ]
}

@test "shared budget: SIGHUP removes the gate's own slot at once and stops its suite" {
  SECONDS=0
  signal_gate HUP
  [ "$gate_rc" -eq 129 ]
  [ ! -e "$GATE_SLOTS_DIR/$gate_pid" ]
  run ! kill -0 "$suite_pid"
  [ "$(cat "$BATS_TEST_TMPDIR/stub-sig")" = TERM ]
  [ "$SECONDS" -lt 30 ]
}

@test "shared budget: the default registry is TMPDIR's per-user run-gate-slots.<uid>" {
  local tmp="$BATS_TEST_TMPDIR/tmp"
  GATE_SLOTS_DIR="$tmp/run-gate-slots.$(id -u)"
  live_slot
  run --separate-stderr env -u GATE_SLOTS_DIR -u GATE_NPROC -u GATE_PARALLEL_BIN TMPDIR="$tmp" \
    GATE_BATS_BIN="$STUB" CALLS="$CALLS" ARGV="$ARGV" TAPFIX="$TAPFIX" \
    GATE_PARALLEL_BIN="$PAR_GNU" GATE_NPROC=8 STUB_EXIT=0 \
    zsh "$S" --tests-dir "$TESTS_DIR"
  [ "$status" -eq 0 ]
  echo "$output" | jq -e '.jobs==4'
  contains "$stderr" "1 other live gate(s)"
}

@test "shared budget: with TMPDIR unset the registry falls back to /tmp/run-gate-slots.<uid>" {
  run --separate-stderr env -u GATE_SLOTS_DIR -u TMPDIR -u GATE_NPROC -u GATE_PARALLEL_BIN \
    GATE_BATS_BIN="$STUB" CALLS="$CALLS" ARGV="$ARGV" TAPFIX="$TAPFIX" \
    STUB_LS_DIR="/tmp/run-gate-slots.$(id -u)" \
    GATE_PARALLEL_BIN="$PAR_GNU" GATE_NPROC=4 STUB_EXIT=0 \
    zsh "$S" --tests-dir "$TESTS_DIR"
  [ "$status" -eq 0 ]
  # the gate's own slot was in /tmp's registry while its suite ran
  grep -qx "$(cat "$BATS_TEST_TMPDIR/stub-gate-pid")" "$BATS_TEST_TMPDIR/stub-slots"
}

# ---- degraded mode (GNU parallel absent / non-GNU) --------------------------

@test "GNU parallel absent (multi-core): sequential-degraded marker, real exit, single run, no --jobs" {
  run_gate GATE_PARALLEL_BIN="no-such-parallel-xyz" GATE_NPROC=8 STUB_EXIT=0
  [ "$status" -eq 0 ]
  [ "$(calls)" -eq 1 ]
  echo "$output" | jq -e '.mode=="sequential-degraded"'
  run ! grep -q -- '--jobs' "$ARGV"
}

@test "non-GNU parallel (moreutils) does NOT count as present -> sequential-degraded" {
  run_gate GATE_PARALLEL_BIN="$PAR_NONGNU" GATE_NPROC=8 STUB_EXIT=0
  [ "$status" -eq 0 ]
  echo "$output" | jq -e '.mode=="sequential-degraded"'
}

@test "degraded: the LOUD warning + brew fix are on STDERR (not stdout)" {
  run_gate GATE_PARALLEL_BIN="no-such-parallel-xyz" GATE_NPROC=8 STUB_EXIT=0
  local out="$output" err="$stderr"
  echo "$err" | grep -q 'DEGRADED'
  echo "$err" | grep -q 'brew install parallel'
  # the machine marker is on stdout, the warning is not
  run ! grep -q 'DEGRADED' <<< "$out"
  echo "$out" | jq -e '.mode=="sequential-degraded"'
}

@test "degraded still fails closed: a red suite -> non-zero exit" {
  run_gate GATE_PARALLEL_BIN="no-such-parallel-xyz" GATE_NPROC=8 STUB_EXIT=1
  [ "$status" -eq 1 ]
  [ "$(calls)" -eq 1 ]
  echo "$output" | jq -e '.mode=="sequential-degraded" and .exit==1'
}

# ---- --tap-out --------------------------------------------------------------

@test "default --tests-dir 'tests' resolves relative to CWD" {
  mkdir -p "$BATS_TEST_TMPDIR/proj/tests"
  cd "$BATS_TEST_TMPDIR/proj"
  run --separate-stderr env -u GATE_NPROC -u GATE_PARALLEL_BIN \
    GATE_BATS_BIN="$STUB" CALLS="$CALLS" ARGV="$ARGV" TAPFIX="$TAPFIX" \
    GATE_PARALLEL_BIN="$PAR_GNU" GATE_NPROC=4 STUB_EXIT=0 \
    zsh "$S"
  [ "$status" -eq 0 ]
  echo "$output" | jq -e '.total==3'
}

@test "--tap-out: summary tap field equals the supplied path and the file holds the TAP" {
  local tap="$BATS_TEST_TMPDIR/out.tap"
  run --separate-stderr env \
    GATE_BATS_BIN="$STUB" CALLS="$CALLS" ARGV="$ARGV" TAPFIX="$TAPFIX" \
    GATE_PARALLEL_BIN="$PAR_GNU" GATE_NPROC=4 STUB_EXIT=0 \
    zsh "$S" --tests-dir "$TESTS_DIR" --tap-out "$tap"
  [ "$status" -eq 0 ]
  echo "$output" | jq -e --arg t "$tap" '.tap==$t'
  grep -q '^ok 1 first' "$tap"
}

# ---- gate attestation: the `tree` field (#981) ------------------------------
# run-gate captures the working-tree identity so a GREEN caller can hand it to
# the review loop's --gate-attest and skip the byte-identical duplicate re-run.

# a git repo fixture with a tests/ dir; $proj set for the caller to `cd` into.
mk_gitproj() {
  proj="$BATS_TEST_TMPDIR/gitproj"
  mkdir -p "$proj/tests"
  git -C "$proj" init -q
  git -C "$proj" config user.email t@example.com
  git -C "$proj" config user.name tester
  echo base > "$proj/f.txt"
  git -C "$proj" add -A && git -C "$proj" commit -qm base
}

@test "tree is EXACTLY git-tree-id's identity for the working tree (not just 40-hex-shaped)" {
  mk_gitproj
  local TID="$REPO_ROOT/development/skills/resolve-issue/scripts/git-tree-id.zsh"
  local want; want="$(zsh "$TID" "$proj")"
  [ -n "$want" ]
  cd "$proj"
  run --separate-stderr env -u GATE_NPROC -u GATE_PARALLEL_BIN \
    GATE_BATS_BIN="$STUB" CALLS="$CALLS" ARGV="$ARGV" TAPFIX="$TAPFIX" \
    zsh "$S" --tests-dir tests
  [ "$status" -eq 0 ]
  # the attestation must be the ACTUAL identity the loop will re-compute, else
  # exact-match never fires (or false-fires): assert equality, not just shape
  [ "$(echo "$output" | jq -r '.tree')" = "$want" ]
}

@test "tree tracks the working tree: an untracked change makes run-gate report a different tree" {
  mk_gitproj
  cd "$proj"
  run --separate-stderr env -u GATE_NPROC -u GATE_PARALLEL_BIN \
    GATE_BATS_BIN="$STUB" CALLS="$CALLS" ARGV="$ARGV" TAPFIX="$TAPFIX" \
    zsh "$S" --tests-dir tests
  local before; before="$(echo "$output" | jq -r '.tree')"
  echo dirty > "$proj/new-untracked.txt"
  run --separate-stderr env -u GATE_NPROC -u GATE_PARALLEL_BIN \
    GATE_BATS_BIN="$STUB" CALLS="$CALLS" ARGV="$ARGV" TAPFIX="$TAPFIX" \
    zsh "$S" --tests-dir tests
  local after; after="$(echo "$output" | jq -r '.tree')"
  [ -n "$before" ]
  [ "$before" != "$after" ]
}

@test "a RED run is UNATTESTABLE: tree is blanked even in a git repo" {
  mk_gitproj
  cd "$proj"
  run --separate-stderr env -u GATE_NPROC -u GATE_PARALLEL_BIN \
    GATE_BATS_BIN="$STUB" CALLS="$CALLS" ARGV="$ARGV" TAPFIX="$TAPFIX" \
    STUB_EXIT=1 \
    zsh "$S" --tests-dir tests
  [ "$status" -eq 1 ]
  # a failed gate must not yield a matchable attestation, regardless of caller care
  [ "$(echo "$output" | jq -r '.tree')" = "" ]
}

@test "the zero-tests forced-red also blanks tree (no attestation on a 1..0 run)" {
  mk_gitproj
  cat > "$TAPFIX" <<'EOF'
1..0
EOF
  cd "$proj"
  run --separate-stderr env -u GATE_NPROC -u GATE_PARALLEL_BIN \
    GATE_BATS_BIN="$STUB" CALLS="$CALLS" ARGV="$ARGV" TAPFIX="$TAPFIX" \
    zsh "$S" --tests-dir tests
  [ "$status" -ne 0 ]
  [ "$(echo "$output" | jq -r '.tree')" = "" ]
}

@test "a suite whose subshell died before writing its exit code reads RED, even on a green TAP" {
  mk_gitproj
  cd "$proj"
  run --separate-stderr env -u GATE_NPROC -u GATE_PARALLEL_BIN \
    GATE_BATS_BIN="$STUB" CALLS="$CALLS" ARGV="$ARGV" TAPFIX="$TAPFIX" \
    STUB_KILL_PARENT=1 \
    zsh "$S" --tests-dir tests
  [ "$status" -ne 0 ]
  echo "$output" | jq -e '.ok==3 and .exit!=0'
  [ "$(echo "$output" | jq -r '.tree')" = "" ]
}

@test "tree is the empty string outside a git repo (attestation simply unavailable, never fatal)" {
  local proj="$BATS_TEST_TMPDIR/nonrepo"
  mkdir -p "$proj/tests"
  cd "$proj"
  run --separate-stderr env -u GATE_NPROC -u GATE_PARALLEL_BIN \
    GATE_BATS_BIN="$STUB" CALLS="$CALLS" ARGV="$ARGV" TAPFIX="$TAPFIX" \
    zsh "$S" --tests-dir tests
  [ "$status" -eq 0 ]
  [ "$(echo "$output" | jq -r '.tree')" = "" ]
}

@test "git-tree-id.zsh missing next to run-gate: tree empty, LOUD stderr note, gate still runs (non-fatal)" {
  # copy run-gate.zsh into an isolated dir WITHOUT git-tree-id.zsh beside it, so
  # self_dir/git-tree-id.zsh is absent — the degradation branch (#981).
  local isolated="$BATS_TEST_TMPDIR/isolated"
  mkdir -p "$isolated/tests"
  cp "$S" "$isolated/run-gate.zsh"
  # a real git repo, so tree WOULD be computable were the helper present —
  # proving the empty tree is the missing helper, not a missing repo
  git -C "$isolated" init -q
  git -C "$isolated" config user.email t@example.com
  git -C "$isolated" config user.name tester
  echo x > "$isolated/f.txt"; git -C "$isolated" add -A && git -C "$isolated" commit -qm base
  cd "$isolated"
  run --separate-stderr env -u GATE_NPROC -u GATE_PARALLEL_BIN \
    GATE_BATS_BIN="$STUB" CALLS="$CALLS" ARGV="$ARGV" TAPFIX="$TAPFIX" \
    zsh "$isolated/run-gate.zsh" --tests-dir tests
  [ "$status" -eq 0 ]                                    # non-fatal: the gate verdict is untouched
  [ "$(echo "$output" | jq -r '.tree')" = "" ]          # no attestation
  contains "$stderr" "gate attestation unavailable"   # degradation is LOUD, not silent
}

# ---- scope, timings and the selected run (#1973) ----------------------------
# A plain run is scope "full" with a bare tree; --select-base runs only what the
# selector (stubbed through GATE_SELECT_BIN) chose, reports "selected", and
# marks its tree `selected:<hex>` so it can never attest a full-scope round.

# a canned JUnit report: one <testsuite> per bats file, as bats writes it
mk_junit() {
  STUB_JUNIT="$BATS_TEST_TMPDIR/report.xml"
  cat > "$STUB_JUNIT" <<'XML'
<?xml version="1.0" encoding="UTF-8"?>
<testsuites time="4.5">
<testsuite name="a.bats" tests="2" failures="0" errors="0" skipped="0" time="3.25" timestamp="2026-09-30T18:00:00" hostname="h">
    <testcase classname="a.bats" name="one" time="1.5" />
</testsuite>
<testsuite name="b.bats" tests="1" failures="0" errors="0" skipped="0" time=".75" timestamp="2026-09-30T18:00:00" hostname="h">
</testsuite>
</testsuites>
XML
}

# a selector stub printing $SEL_OUT and exiting $SEL_EXIT; records its argv
mk_selector() {
  SEL_STUB="$BATS_TEST_TMPDIR/select-stub.sh"
  cat > "$SEL_STUB" <<'SH'
#!/usr/bin/env bash
printf '%s\n' "$*" > "$BATS_TEST_TMPDIR/sel-argv"
printf '%s\n' "${SEL_OUT:-}"
exit "${SEL_EXIT:-0}"
SH
  chmod +x "$SEL_STUB"
}

@test "a plain run: scope full, a numeric wall_s, and per-file wall_s from the JUnit report" {
  mk_junit
  run_gate GATE_PARALLEL_BIN="$PAR_GNU" GATE_NPROC=4 STUB_EXIT=0 STUB_JUNIT="$STUB_JUNIT"
  [ "$status" -eq 0 ]
  echo "$output" | jq -e '.scope == "full" and (.wall_s | type == "number") and .wall_s >= 0'
  # the report's basenames are re-joined to the dir they ran from, and a
  # leading-dot time is normalised to valid JSON
  echo "$output" | jq -e --arg d "$TESTS_DIR" \
    '.files == [{file:($d + "/a.bats"), wall_s:3.25}, {file:($d + "/b.bats"), wall_s:0.75}]'
  # the report is requested from bats in a temp dir the gate cleans up
  grep -q -- '--report-formatter junit --output' "$ARGV"
  local outdir; outdir="$(sed -E 's/.*--output ([^ ]+).*/\1/' "$ARGV")"
  [ ! -e "$outdir" ]
}

@test "no JUnit report: files is empty and the verdict is untouched" {
  run_gate GATE_PARALLEL_BIN="$PAR_GNU" GATE_NPROC=4 STUB_EXIT=0
  [ "$status" -eq 0 ]
  echo "$output" | jq -e '.files == [] and .exit == 0 and .scope == "full"'
}

@test "--select-base: runs ONLY the selected files, scope selected, tree selected:<hex>" {
  mk_gitproj; mk_selector
  printf '1..1\nok 1 x\n' > "$TAPFIX"
  cd "$proj"
  local want; want="$(zsh "$REPO_ROOT/development/skills/resolve-issue/scripts/git-tree-id.zsh" .)"
  run --separate-stderr env -u GATE_NPROC -u GATE_PARALLEL_BIN \
    GATE_BATS_BIN="$STUB" CALLS="$CALLS" ARGV="$ARGV" TAPFIX="$TAPFIX" \
    GATE_SELECT_BIN="$SEL_STUB" SEL_OUT='{"selection":"selected","reason":null,"changed":["x"],"files":["tests/a.bats","tests/c.bats"]}' \
    zsh "$S" --tests-dir tests --select-base origin/main
  [ "$status" -eq 0 ]
  [ "$(calls)" -eq 1 ]
  echo "$output" | jq -e --arg t "selected:$want" '.scope == "selected" and .tree == $t'
  # bats got the two files and NOT the tests dir
  grep -qE 'tests/a\.bats tests/c\.bats$' "$ARGV"
  run ! grep -qE '(^| )tests$' "$ARGV"
  # the selector was asked about this tests dir and base
  grep -q -- '--tests-dir tests --base origin/main' "$BATS_TEST_TMPDIR/sel-argv"
}

@test "--select-base: a selected file's JUnit time keeps the file's own directory" {
  mk_gitproj; mk_selector; mk_junit
  cd "$proj"
  run --separate-stderr env -u GATE_NPROC -u GATE_PARALLEL_BIN \
    GATE_BATS_BIN="$STUB" CALLS="$CALLS" ARGV="$ARGV" TAPFIX="$TAPFIX" STUB_JUNIT="$STUB_JUNIT" \
    GATE_SELECT_BIN="$SEL_STUB" SEL_OUT='{"selection":"selected","reason":null,"changed":["x"],"files":["tests/a.bats"]}' \
    zsh "$S" --tests-dir tests --select-base origin/main
  [ "$status" -eq 0 ]
  echo "$output" | jq -e '.files[0] == {file:"tests/a.bats", wall_s:3.25}'
}

@test "--select-base: a RED selected run is unattestable — tree blank, never selected:" {
  mk_gitproj; mk_selector
  cd "$proj"
  run --separate-stderr env -u GATE_NPROC -u GATE_PARALLEL_BIN \
    GATE_BATS_BIN="$STUB" CALLS="$CALLS" ARGV="$ARGV" TAPFIX="$TAPFIX" STUB_EXIT=1 \
    GATE_SELECT_BIN="$SEL_STUB" SEL_OUT='{"selection":"selected","reason":null,"changed":["x"],"files":["tests/a.bats"]}' \
    zsh "$S" --tests-dir tests --select-base origin/main
  [ "$status" -eq 1 ]
  echo "$output" | jq -e '.scope == "selected" and .tree == ""'
}

@test "--select-base: the selector choosing the full suite is a FULL run with a bare tree" {
  mk_gitproj; mk_selector
  cd "$proj"
  run --separate-stderr env -u GATE_NPROC -u GATE_PARALLEL_BIN \
    GATE_BATS_BIN="$STUB" CALLS="$CALLS" ARGV="$ARGV" TAPFIX="$TAPFIX" \
    GATE_SELECT_BIN="$SEL_STUB" SEL_OUT='{"selection":"full","reason":"an unmapped path changed: x","changed":["x"],"files":["tests/a.bats"]}' \
    zsh "$S" --tests-dir tests --select-base origin/main
  [ "$status" -eq 0 ]
  echo "$output" | jq -e '.scope == "full" and (.tree | test("^[0-9a-f]{40}$"))'
  grep -qE '(^| )tests$' "$ARGV"
  contains "$stderr" "an unmapped path changed"
}

@test "--select-base: a failing or unreadable selector falls back to a full run" {
  mk_gitproj; mk_selector
  cd "$proj"
  local spec
  for spec in "1|{}" "0|not json" "0|"; do
    run --separate-stderr env -u GATE_NPROC -u GATE_PARALLEL_BIN \
      GATE_BATS_BIN="$STUB" CALLS="$CALLS" ARGV="$ARGV" TAPFIX="$TAPFIX" \
      GATE_SELECT_BIN="$SEL_STUB" SEL_EXIT="${spec%%|*}" SEL_OUT="${spec#*|}" \
      zsh "$S" --tests-dir tests --select-base origin/main
    [ "$status" -eq 0 ]
    echo "$output" | jq -e '.scope == "full" and (.tree | startswith("selected:") | not)'
    grep -qE '(^| )tests$' "$ARGV"
  done
}

@test "--select-base: a selection with NO files is a full run with a bare tree, never selected:" {
  mk_gitproj; mk_selector
  cd "$proj"
  run --separate-stderr env -u GATE_NPROC -u GATE_PARALLEL_BIN \
    GATE_BATS_BIN="$STUB" CALLS="$CALLS" ARGV="$ARGV" TAPFIX="$TAPFIX" \
    GATE_SELECT_BIN="$SEL_STUB" SEL_OUT='{"selection":"selected","reason":null,"changed":["x"],"files":[]}' \
    zsh "$S" --tests-dir tests --select-base origin/main
  [ "$status" -eq 0 ]
  echo "$output" | jq -e '.scope == "full" and (.tree | test("^[0-9a-f]{40}$"))'
  grep -qE '(^| )tests$' "$ARGV"
  contains "$stderr" "chose no files"
}

@test "--select-base with the REAL default selector beside the gate: selected end to end" {
  # no GATE_SELECT_BIN: run-gate must find select-tests.zsh next to itself, and
  # that file must be executable — the wiring every other case stubs out
  local iso="$BATS_TEST_TMPDIR/iso" d="$REPO_ROOT/development/skills/resolve-issue/scripts"
  mkdir -p "$iso"
  cp -p "$d/run-gate.zsh" "$d/select-tests.zsh" "$d/git-tree-id.zsh" "$iso/"
  mk_gitproj
  mkdir -p "$proj/src"
  echo x > "$proj/src/x.sh"; echo y > "$proj/src/y.sh"
  printf 'setup() { S="$REPO_ROOT/src/x.sh"; }\n' > "$proj/tests/a.bats"
  printf 'setup() { S="$REPO_ROOT/src/y.sh"; }\n' > "$proj/tests/b.bats"
  git -C "$proj" add -A && git -C "$proj" commit -qm fixture && git -C "$proj" branch base
  echo changed >> "$proj/src/x.sh"
  cd "$proj"
  run --separate-stderr env -u GATE_NPROC -u GATE_PARALLEL_BIN -u GATE_SELECT_BIN \
    GATE_BATS_BIN="$STUB" CALLS="$CALLS" ARGV="$ARGV" TAPFIX="$TAPFIX" \
    zsh "$iso/run-gate.zsh" --tests-dir tests --select-base base
  [ "$status" -eq 0 ]
  echo "$output" | jq -e '.scope == "selected" and (.tree | startswith("selected:"))'
  grep -qE 'tests/a\.bats$' "$ARGV"
  run ! grep -q 'tests/b.bats' "$ARGV"
}

@test "--select-base: a missing selector binary falls back to a full run" {
  mk_gitproj
  cd "$proj"
  run --separate-stderr env -u GATE_NPROC -u GATE_PARALLEL_BIN \
    GATE_BATS_BIN="$STUB" CALLS="$CALLS" ARGV="$ARGV" TAPFIX="$TAPFIX" \
    GATE_SELECT_BIN="$BATS_TEST_TMPDIR/no-such-selector" \
    zsh "$S" --tests-dir tests --select-base origin/main
  [ "$status" -eq 0 ]
  echo "$output" | jq -e '.scope == "full"'
  contains "$stderr" "test selection failed"
}

@test "--select-base without a ref is a usage error" {
  run env GATE_BATS_BIN="$STUB" zsh "$S" --tests-dir "$TESTS_DIR" --select-base
  [ "$status" -eq 2 ]
  run env GATE_BATS_BIN="$STUB" zsh "$S" --tests-dir "$TESTS_DIR" --select-base --tap-out x
  [ "$status" -eq 2 ]
}

@test "without --select-base the selector is never consulted" {
  mk_selector
  run_gate GATE_PARALLEL_BIN="$PAR_GNU" GATE_NPROC=4 STUB_EXIT=0 GATE_SELECT_BIN="$SEL_STUB"
  [ "$status" -eq 0 ]
  [ ! -e "$BATS_TEST_TMPDIR/sel-argv" ]
  echo "$output" | jq -e '.scope == "full"'
}

# ---- --files-from: one leg of CI's sharded suite (#3084) --------------------
# A leg runs exactly the files its list names. Every way the list can be wrong
# is a usage error before the suite starts — never a quiet fall-back to the
# whole suite, which would hide a broken split behind a slow green leg.

files_gate() {  # run-gate in $proj with --files-from LIST (plus extra args)
  run --separate-stderr env -u GATE_NPROC -u GATE_PARALLEL_BIN \
    GATE_BATS_BIN="$STUB" CALLS="$CALLS" ARGV="$ARGV" TAPFIX="$TAPFIX" \
    zsh "$S" --tests-dir tests "$@"
}

@test "--files-from: runs ONLY the listed files, scope selected, tree selected:<hex>" {
  mk_gitproj
  touch "$proj/tests/a.bats" "$proj/tests/b.bats" "$proj/tests/c.bats"
  printf 'tests/a.bats\n\ntests/c.bats\n' > "$BATS_TEST_TMPDIR/leg"
  cd "$proj"
  local want; want="$(zsh "$REPO_ROOT/development/skills/resolve-issue/scripts/git-tree-id.zsh" .)"
  files_gate --files-from "$BATS_TEST_TMPDIR/leg"
  [ "$status" -eq 0 ]
  [ "$(calls)" -eq 1 ]
  echo "$output" | jq -e --arg t "selected:$want" '.scope == "selected" and .tree == $t'
  contains "$stderr" "running the 2 bats file(s) --files-from lists (#3084)"
  # bats got the two listed files, the blank line dropped, and NOT the tests dir
  grep -qE 'tests/a\.bats tests/c\.bats$' "$ARGV"
  run ! grep -q 'tests/b.bats' "$ARGV"
  run ! grep -qE '(^| )tests$' "$ARGV"
}

@test "--files-from: a listed path that is not a file is a usage error, and no suite runs" {
  mk_gitproj
  touch "$proj/tests/a.bats"
  printf 'tests/a.bats\ntests/gone.bats\n' > "$BATS_TEST_TMPDIR/leg"
  cd "$proj"
  files_gate --files-from "$BATS_TEST_TMPDIR/leg"
  [ "$status" -eq 2 ]
  [ ! -e "$CALLS" ]
  contains "$stderr" "--files-from lists a path that is not a file: tests/gone.bats"
}

@test "--files-from: a list with no paths is a usage error, never a full run" {
  mk_gitproj
  touch "$proj/tests/a.bats"
  printf '\n  \n' > "$BATS_TEST_TMPDIR/leg"
  cd "$proj"
  files_gate --files-from "$BATS_TEST_TMPDIR/leg"
  [ "$status" -eq 2 ]
  [ ! -e "$CALLS" ]
  contains "$stderr" "--files-from lists no files"
}

@test "--files-from: a missing list, a missing value, or --select-base beside it is a usage error" {
  mk_gitproj
  touch "$proj/tests/a.bats"
  printf 'tests/a.bats\n' > "$BATS_TEST_TMPDIR/leg"
  cd "$proj"
  files_gate --files-from "$BATS_TEST_TMPDIR/no-such-list"
  [ "$status" -eq 2 ]
  contains "$stderr" "--files-from list not readable"
  files_gate --files-from
  [ "$status" -eq 2 ]
  contains "$stderr" "--files-from needs a file"
  files_gate --files-from --tap-out x
  [ "$status" -eq 2 ]
  contains "$stderr" "--files-from needs a file"
  files_gate --files-from "$BATS_TEST_TMPDIR/leg" --select-base origin/main
  [ "$status" -eq 2 ]
  contains "$stderr" "mutually exclusive"
  [ ! -e "$CALLS" ]
}

@test "--files-from: a RED leg keeps the suite's exit and is unattestable" {
  mk_gitproj
  touch "$proj/tests/a.bats" "$proj/tests/b.bats"
  printf 'tests/a.bats\n' > "$BATS_TEST_TMPDIR/leg"
  cd "$proj"
  run --separate-stderr env -u GATE_NPROC -u GATE_PARALLEL_BIN \
    GATE_BATS_BIN="$STUB" CALLS="$CALLS" ARGV="$ARGV" TAPFIX="$TAPFIX" STUB_EXIT=1 \
    zsh "$S" --tests-dir tests --files-from "$BATS_TEST_TMPDIR/leg"
  [ "$status" -eq 1 ]
  echo "$output" | jq -e '.scope == "selected" and .tree == "" and .exit == 1'
}

# ---- --files-from holding the whole suite is a full run (#3729) -------------
# The shell resolve profile gates a nested suite as --files-from <every bats
# file> --tests-dir . — a list that IS the whole suite in git's view (tracked
# plus untracked-not-ignored, less deleted paths, regular files only) reports
# "scope":"full" with a bare tree; anything short of it, or any run where the
# comparison cannot be computed, stays "selected".

# a nested suite: tracked tests/a.bats and lib/t/n.bats, untracked tests/b.bats
mk_nested_suite() {
  mk_gitproj
  mkdir -p "$proj/lib/t"
  touch "$proj/tests/a.bats" "$proj/lib/t/n.bats"
  git -C "$proj" add -A && git -C "$proj" commit -qm suite
  touch "$proj/tests/b.bats"
}

@test "#3729 --files-from: a list of every bats file, tracked and untracked, is scope full with a bare tree" {
  mk_nested_suite
  printf './tests/a.bats\nlib/t/n.bats\ntests/b.bats\n' > "$BATS_TEST_TMPDIR/all"
  cd "$proj"
  local want; want="$(zsh "$REPO_ROOT/development/skills/resolve-issue/scripts/git-tree-id.zsh" .)"
  run --separate-stderr env -u GATE_NPROC -u GATE_PARALLEL_BIN \
    GATE_BATS_BIN="$STUB" CALLS="$CALLS" ARGV="$ARGV" TAPFIX="$TAPFIX" \
    zsh "$S" --tests-dir . --files-from "$BATS_TEST_TMPDIR/all"
  [ "$status" -eq 0 ]
  echo "$output" | jq -e --arg t "$want" '.scope == "full" and .tree == $t'
  contains "$stderr" "the whole suite under ., a full run (#3729)"
  contains "$stderr" "scope=full"
  # it still runs exactly the listed files, never the --tests-dir
  grep -qE 'tests/a\.bats lib/t/n\.bats tests/b\.bats$' "$ARGV"
}

@test "#3729 --files-from: every bats file under a --tests-dir narrower than the repo is scope full" {
  mk_nested_suite
  # lib/t/n.bats sits outside --tests-dir tests, so it is no part of that suite
  printf 'tests/a.bats\ntests/b.bats\n' > "$BATS_TEST_TMPDIR/all"
  cd "$proj"
  local want; want="$(zsh "$REPO_ROOT/development/skills/resolve-issue/scripts/git-tree-id.zsh" .)"
  files_gate --files-from "$BATS_TEST_TMPDIR/all"
  [ "$status" -eq 0 ]
  echo "$output" | jq -e --arg t "$want" '.scope == "full" and .tree == $t'
}

@test "#3729 --files-from: a list missing one bats file stays selected with a selected:<hex> tree" {
  mk_nested_suite
  local want; want="$(zsh "$REPO_ROOT/development/skills/resolve-issue/scripts/git-tree-id.zsh" "$proj")"
  local omit
  for omit in tests/a.bats lib/t/n.bats tests/b.bats; do
    printf 'tests/a.bats\nlib/t/n.bats\ntests/b.bats\n' | grep -vxF "$omit" > "$BATS_TEST_TMPDIR/part"
    cd "$proj"
    run --separate-stderr env -u GATE_NPROC -u GATE_PARALLEL_BIN \
      GATE_BATS_BIN="$STUB" CALLS="$CALLS" ARGV="$ARGV" TAPFIX="$TAPFIX" \
      zsh "$S" --tests-dir . --files-from "$BATS_TEST_TMPDIR/part"
    [ "$status" -eq 0 ]
    echo "$output" | jq -e --arg t "selected:$want" '.scope == "selected" and .tree == $t'
  done
}

@test "#3729 --files-from: ignored, deleted, symlinked and submodule bats files never count toward the suite" {
  mk_nested_suite
  # ignored: a whole directory and a single file
  mkdir -p "$proj/build"; touch "$proj/build/gen.bats" "$proj/tests/skip.bats"
  printf 'build/\ntests/skip.bats\n' > "$proj/.gitignore"
  # deleted: tracked, then removed from the working tree
  touch "$proj/tests/gone.bats"; git -C "$proj" add tests/gone.bats .gitignore
  git -C "$proj" commit -qm gone; rm "$proj/tests/gone.bats"
  # not a regular file: a symlink named .bats
  ln -s a.bats "$proj/tests/link.bats"
  # a submodule's contents: an embedded repository holding its own bats file
  mkdir -p "$proj/sub"; git -C "$proj/sub" init -q
  git -C "$proj/sub" config user.email t@example.com; git -C "$proj/sub" config user.name tester
  touch "$proj/sub/s.bats"; git -C "$proj/sub" add -A; git -C "$proj/sub" commit -qm sub
  git -C "$proj" -c advice.addEmbeddedRepo=false add sub
  printf 'tests/a.bats\nlib/t/n.bats\ntests/b.bats\n' > "$BATS_TEST_TMPDIR/all"
  cd "$proj"
  run --separate-stderr env -u GATE_NPROC -u GATE_PARALLEL_BIN \
    GATE_BATS_BIN="$STUB" CALLS="$CALLS" ARGV="$ARGV" TAPFIX="$TAPFIX" \
    zsh "$S" --tests-dir . --files-from "$BATS_TEST_TMPDIR/all"
  [ "$status" -eq 0 ]
  echo "$output" | jq -e '.scope == "full" and (.tree | test("^[0-9a-f]{40}$"))'
}

@test "#3729 --files-from: a tests dir whose every bats file is ignored is no suite — selected" {
  mk_gitproj
  touch "$proj/tests/a.bats"
  printf 'tests/\n' > "$proj/.gitignore"
  printf 'tests/a.bats\n' > "$BATS_TEST_TMPDIR/all"
  cd "$proj"
  files_gate --files-from "$BATS_TEST_TMPDIR/all"
  [ "$status" -eq 0 ]
  echo "$output" | jq -e '.scope == "selected" and (.tree | startswith("selected:"))'
}

@test "#3729 --files-from: outside a git work tree the comparison cannot be computed — selected" {
  local proj="$BATS_TEST_TMPDIR/nonrepo"
  mkdir -p "$proj/tests"; touch "$proj/tests/a.bats"
  printf 'tests/a.bats\n' > "$BATS_TEST_TMPDIR/all"
  cd "$proj"
  run --separate-stderr env -u GATE_NPROC -u GATE_PARALLEL_BIN \
    GIT_CEILING_DIRECTORIES="$BATS_TEST_TMPDIR" \
    GATE_BATS_BIN="$STUB" CALLS="$CALLS" ARGV="$ARGV" TAPFIX="$TAPFIX" \
    zsh "$S" --tests-dir tests --files-from "$BATS_TEST_TMPDIR/all"
  [ "$status" -eq 0 ]
  echo "$output" | jq -e '.scope == "selected" and .tree == ""'
  contains "$stderr" "--files-from lists (#3084)"
}

@test "#3729 ARCHITECTURE.md's selected-gate contract says a whole-suite --files-from list is a full run" {
  local arch; arch="$(tr '\n' ' ' < "$REPO_ROOT/ARCHITECTURE.md" | tr -s ' ')"
  contains "$arch" 'A `--files-from` list that holds the whole suite is a full run (#3729)'
  contains "$arch" 'tracked files plus untracked files git does not ignore, less deleted paths, regular files only'
  contains "$arch" 'the run reports `"scope":"full"` with a bare tree.'
}

# ---- the stderr start line and the count line's wall_s (#2196) --------------
# gate-eta.zsh reads run-gate's captured stderr, so two lines there are a
# contract: one unconditional `run-gate: start …` line before the suite runs,
# carrying the summary's mode/scope/jobs, and the count line's trailing wall_s.

START_RE='^run-gate: start epoch=[0-9]+ mode=[a-z-]+ scope=(full|selected) jobs=[0-9]+$'

# assert_start_line <stdout json> <stderr>: exactly one start line, well-formed,
# printed before the TAP plan line, its mode/scope/jobs equal to the summary's.
assert_start_line() {
  local out="$1" err="$2" line n s p mode scope jobs
  n="$(grep -c '^run-gate: start ' <<< "$err")"
  [ "$n" -eq 1 ] || { echo "want exactly one start line, got $n" >&2; return 1; }
  line="$(grep '^run-gate: start ' <<< "$err")"
  matches "$line" "$START_RE" || return 1
  s="$(grep -n '^run-gate: start ' <<< "$err" | cut -d: -f1)"
  p="$(grep -m1 -n '^1\.\.' <<< "$err" | cut -d: -f1)"
  [ -n "$p" ] || { echo "no plan line on stderr" >&2; return 1; }
  [ "$s" -lt "$p" ] || { echo "start line ($s) not before the plan line ($p)" >&2; return 1; }
  mode="$(sed -E 's/.* mode=([^ ]+).*/\1/' <<< "$line")"
  scope="$(sed -E 's/.* scope=([^ ]+).*/\1/' <<< "$line")"
  jobs="$(sed -E 's/.* jobs=([0-9]+)$/\1/' <<< "$line")"
  jq -e --arg m "$mode" --arg s "$scope" --argjson j "$jobs" \
    '.mode == $m and .scope == $s and .jobs == $j' <<< "$out" >/dev/null \
    || { echo "start line disagrees with the summary: $line / $out" >&2; return 1; }
}

@test "#2196 start line: one per run, before the plan line, mode/scope/jobs equal the summary" {
  local before after epoch
  before="$(date +%s)"
  run_gate GATE_PARALLEL_BIN="$PAR_GNU" GATE_NPROC=4 STUB_EXIT=0
  after="$(date +%s)"
  [ "$status" -eq 0 ]
  assert_start_line "$output" "$stderr"
  contains "$stderr" " mode=parallel scope=full jobs=4"
  # the epoch is integer epoch seconds taken during this run
  epoch="$(grep '^run-gate: start ' <<< "$stderr" | sed -E 's/.*epoch=([0-9]+).*/\1/')"
  [ "$epoch" -ge "$before" ]
  [ "$epoch" -le "$after" ]
}

@test "#2196 start line is unconditional: degraded, 1-core, red, contended and zero-test runs print it" {
  run_gate GATE_PARALLEL_BIN="$BATS_TEST_TMPDIR/no-such-parallel" GATE_NPROC=4 STUB_EXIT=0
  assert_start_line "$output" "$stderr"
  contains "$stderr" "mode=sequential-degraded scope=full jobs=4"

  run_gate GATE_PARALLEL_BIN="$PAR_GNU" GATE_NPROC=1 STUB_EXIT=0
  assert_start_line "$output" "$stderr"
  contains "$stderr" "mode=sequential scope=full jobs=1"

  run_gate GATE_PARALLEL_BIN="$PAR_GNU" GATE_NPROC=4 STUB_EXIT=1
  [ "$status" -eq 1 ]
  assert_start_line "$output" "$stderr"

  live_slot
  run_gate GATE_PARALLEL_BIN="$PAR_GNU" GATE_NPROC=10 STUB_EXIT=0
  assert_start_line "$output" "$stderr"
  contains "$stderr" "mode=parallel scope=full jobs=5"

  printf '1..0\n' > "$TAPFIX"
  run_gate GATE_PARALLEL_BIN="$PAR_GNU" GATE_NPROC=4 STUB_EXIT=0
  [ "$status" -eq 1 ]
  assert_start_line "$output" "$stderr"
}

@test "#2196 start line on a selected run says scope=selected, as the summary does" {
  mk_gitproj; mk_selector
  printf '1..1\nok 1 x\n' > "$TAPFIX"
  cd "$proj"
  run --separate-stderr env -u GATE_NPROC -u GATE_PARALLEL_BIN \
    GATE_BATS_BIN="$STUB" CALLS="$CALLS" ARGV="$ARGV" TAPFIX="$TAPFIX" \
    GATE_SELECT_BIN="$SEL_STUB" SEL_OUT='{"selection":"selected","reason":null,"changed":["x"],"files":["tests/a.bats"]}' \
    zsh "$S" --tests-dir tests --select-base origin/main
  [ "$status" -eq 0 ]
  assert_start_line "$output" "$stderr"
  contains "$stderr" " scope=selected "
}

@test "#2196 count line ends in wall_s equal to the summary's wall_s, green and red" {
  local code n w
  for code in 0 1; do
    run_gate GATE_PARALLEL_BIN="$PAR_GNU" GATE_NPROC=4 STUB_EXIT="$code"
    [ "$status" -eq "$code" ]
    n="$(grep -cE '^run-gate: mode=.* exit=[0-9]+ wall_s=[0-9]+\.[0-9]{3}$' <<< "$stderr")"
    [ "$n" -eq 1 ]
    w="$(grep '^run-gate: mode=' <<< "$stderr" | sed -E 's/.* wall_s=//')"
    jq -e --argjson w "$w" '.wall_s == $w' <<< "$output"
  done
}

@test "#2196 stdout stays one JSON object with its keys unchanged" {
  run_gate GATE_PARALLEL_BIN="$PAR_GNU" GATE_NPROC=4 STUB_EXIT=0
  [ "$(jq -s 'length' <<< "$output")" -eq 1 ]
  jq -e '[keys_unsorted[]] == ["mode","jobs","scope","ok","not_ok","total","exit","wall_s","tap","tree","files","flaky"]' <<< "$output"
  run ! grep -q '^run-gate:' <<< "$output"
}

# ---- solo re-run of failing files, once (#2962) -----------------------------

solo_calls() { [ -f "$BATS_TEST_TMPDIR/solo-calls" ] && wc -l < "$BATS_TEST_TMPDIR/solo-calls" | tr -d ' ' || echo 0; }

# A parallel TAP whose failing tests sit in the named files ($@, basenames under
# $TESTS_DIR), one `not ok` each, attributed the way bats attributes them.
fail_tap() {
  local n=1 b
  { printf '1..%d\n' "$(( $# + 1 ))"; printf 'ok %d fine\n' "$n"
    for b in "$@"; do
      n=$((n + 1)); : > "$TESTS_DIR/$b"
      printf 'not ok %d broke\n# (in test file %s, line 4)\n#   `false'"'"' failed\n' "$n" "$TESTS_DIR/$b"
    done; } > "$TAPFIX"
}

@test "#2962 a file that fails only under load passes its solo re-run: green, flaky names it, stderr says so" {
  fail_tap a.bats
  run_gate GATE_PARALLEL_BIN="$PAR_GNU" GATE_NPROC=4 STUB_EXIT=1
  [ "$status" -eq 0 ]
  [ "$(solo_calls)" -eq 1 ]
  [ "$(cat "$BATS_TEST_TMPDIR/solo-calls")" = "$TESTS_DIR/a.bats" ]
  jq -e --arg f "$TESTS_DIR/a.bats" '.exit==0 and .not_ok==0 and .ok==.total and .flaky==[$f]' <<< "$output"
  contains "$stderr" "run-gate: flaky under load (passed on solo re-run): $TESTS_DIR/a.bats"
}

@test "#2962 a file that fails its solo re-run too stays red with that re-run's status, flaky empty" {
  fail_tap a.bats
  run_gate GATE_PARALLEL_BIN="$PAR_GNU" GATE_NPROC=4 STUB_EXIT=1 STUB_SOLO_FAIL=a.bats STUB_SOLO_EXIT=9
  [ "$status" -eq 9 ]
  [ "$(solo_calls)" -eq 1 ]
  jq -e '.exit==9 and .not_ok==1 and .flaky==[] and .tree==""' <<< "$output"
  run ! grep -q 'flaky under load' <<< "$stderr"
}

@test "#2962 one of two files fails again: red, both re-run, in sequence, flaky empty" {
  fail_tap a.bats b.bats
  run_gate GATE_PARALLEL_BIN="$PAR_GNU" GATE_NPROC=4 STUB_EXIT=1 STUB_SOLO_FAIL=b.bats
  [ "$status" -eq 1 ]
  printf '%s\n%s\n' "$TESTS_DIR/a.bats" "$TESTS_DIR/b.bats" | diff - "$BATS_TEST_TMPDIR/solo-calls"
  jq -e '.not_ok==1 and .flaky==[]' <<< "$output"
}

@test "#2962 five failing files are all re-run; six are not re-run at all and stay red" {
  fail_tap a.bats b.bats c.bats d.bats e.bats
  run_gate GATE_PARALLEL_BIN="$PAR_GNU" GATE_NPROC=4 STUB_EXIT=1
  [ "$status" -eq 0 ]
  [ "$(solo_calls)" -eq 5 ]
  jq -e '.flaky|length==5' <<< "$output"

  rm -f "$BATS_TEST_TMPDIR/solo-calls"
  fail_tap a.bats b.bats c.bats d.bats e.bats f.bats
  run_gate GATE_PARALLEL_BIN="$PAR_GNU" GATE_NPROC=4 STUB_EXIT=1
  [ "$status" -eq 1 ]
  [ "$(solo_calls)" -eq 0 ]
  jq -e '.not_ok==6 and .flaky==[]' <<< "$output"
  contains "$stderr" "6 files failed (> 5) — no solo re-run"
}

@test "#2962 two failing tests in one file re-run that file once" {
  : > "$TESTS_DIR/a.bats"
  printf '1..2\nnot ok 1 x\n# (in test file %s, line 2)\nnot ok 2 y\n# (from function `h'"'"' in file %s, line 1,\n#  in test file %s, line 5)\n' \
    "$TESTS_DIR/a.bats" "$TESTS_DIR/a.bats" "$TESTS_DIR/a.bats" > "$TAPFIX"
  run_gate GATE_PARALLEL_BIN="$PAR_GNU" GATE_NPROC=4 STUB_EXIT=1
  [ "$status" -eq 0 ]
  [ "$(solo_calls)" -eq 1 ]
}

@test "#2962 a green parallel run reports flaky [] and makes no solo invocation" {
  run_gate GATE_PARALLEL_BIN="$PAR_GNU" GATE_NPROC=4 STUB_EXIT=0
  [ "$status" -eq 0 ]
  [ "$(solo_calls)" -eq 0 ]
  jq -e '.flaky==[]' <<< "$output"
}

@test "#2962 a bats exit above 128 is never re-run, whatever it failed" {
  local code
  for code in 129 130 143 137 141; do
    rm -f "$BATS_TEST_TMPDIR/solo-calls"
    fail_tap a.bats
    run_gate GATE_PARALLEL_BIN="$PAR_GNU" GATE_NPROC=4 STUB_EXIT="$code"
    [ "$status" -eq "$code" ]
    [ "$(solo_calls)" -eq 0 ]
    jq -e '.flaky==[]' <<< "$output"
  done
}

@test "#2962 a signal during the solo re-run exits 143 at once, no verdict" {
  fail_tap a.bats
  env -u GATE_NPROC -u GATE_PARALLEL_BIN \
    GATE_BATS_BIN="$STUB" CALLS="$CALLS" ARGV="$ARGV" TAPFIX="$TAPFIX" \
    GATE_PARALLEL_BIN="$PAR_GNU" GATE_NPROC=4 STUB_EXIT=1 STUB_SOLO_SLEEP=60 \
    zsh "$S" --tests-dir "$TESTS_DIR" > "$BATS_TEST_TMPDIR/out" 2>/dev/null 3>&- &
  local gate_pid=$! i rc=0
  for i in $(seq 1 100); do [ -s "$BATS_TEST_TMPDIR/solo-pid" ] && break; sleep 0.1; done
  [ -s "$BATS_TEST_TMPDIR/solo-pid" ]
  SECONDS=0
  kill -TERM "$gate_pid"
  wait "$gate_pid" || rc=$?
  [ "$rc" -eq 143 ]
  [ "$SECONDS" -lt 30 ]
  [ ! -s "$BATS_TEST_TMPDIR/out" ]    # no summary: not a verdict
}

@test "#2962 a failing test that names no bats file is not re-run" {
  printf '1..1\nnot ok 1 x\n' > "$TAPFIX"
  run_gate GATE_PARALLEL_BIN="$PAR_GNU" GATE_NPROC=4 STUB_EXIT=1
  [ "$status" -eq 1 ]
  [ "$(solo_calls)" -eq 0 ]
  contains "$stderr" "a failing test names no bats file — no solo re-run"
}

@test "#2962 a failing test that names no bats file, followed by an attributed one, is not re-run" {
  : > "$TESTS_DIR/a.bats"
  printf '1..2\nnot ok 1 x\nnot ok 2 y\n# (in test file %s, line 3)\n' "$TESTS_DIR/a.bats" > "$TAPFIX"
  run_gate GATE_PARALLEL_BIN="$PAR_GNU" GATE_NPROC=4 STUB_EXIT=1
  [ "$status" -eq 1 ]
  [ "$(solo_calls)" -eq 0 ]
  contains "$stderr" "a failing test names no bats file — no solo re-run"
}

@test "#2962 a failing test naming a missing bats file is not re-run, even beside an existing one" {
  fail_tap a.bats
  printf 'not ok 3 ghost\n# (in test file /nope/ghost.bats, line 2)\n' >> "$TAPFIX"
  sed -i.bak '1s/.*/1..3/' "$TAPFIX"
  run_gate GATE_PARALLEL_BIN="$PAR_GNU" GATE_NPROC=4 STUB_EXIT=1
  [ "$status" -eq 1 ]
  [ "$(solo_calls)" -eq 0 ]
  jq -e '.flaky==[]' <<< "$output"
  contains "$stderr" "a failing test names no bats file — no solo re-run"
}

@test "#2962 a TAP plan larger than the tests reported is not re-run and stays red" {
  fail_tap a.bats
  sed -i.bak '1s/.*/1..3/' "$TAPFIX"
  run_gate GATE_PARALLEL_BIN="$PAR_GNU" GATE_NPROC=4 STUB_EXIT=1
  [ "$status" -eq 1 ]
  [ "$(solo_calls)" -eq 0 ]
  jq -e '.flaky==[] and .tree==""' <<< "$output"
}

@test "#2962 a sequential run is not re-run" {
  fail_tap a.bats
  run_gate GATE_PARALLEL_BIN="$PAR_GNU" GATE_NPROC=1 STUB_EXIT=1
  [ "$status" -eq 1 ]
  [ "$(solo_calls)" -eq 0 ]
  jq -e '.flaky==[]' <<< "$output"
}

@test "#2962 the header documents the re-run rule and the flaky field" {
  grep -qF 'Solo re-run of failing files (#2962). A parallel run that fails re-runs each' "$S"
  grep -qF '`flaky` (#2962) is always present: the bats files that failed only under' "$S"
}

@test "#2962 ARCHITECTURE.md lists the flaky field in the run-gate summary shape" {
  grep -qF 'and `flaky` — the bats files that failed only under load and passed' "$REPO_ROOT/ARCHITECTURE.md"
}
