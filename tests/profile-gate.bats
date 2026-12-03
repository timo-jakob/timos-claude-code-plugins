#!/usr/bin/env bats
#
# Behavioural tests for profile-gate.zsh (#3004), the gate profiler. What these
# pin down:
#   * the PATH shim counts exactly the processes a test starts — jq twice and
#     git once for tests/fixtures/profile-gate/sample.bats — with bats' own
#     per-test processes subtracted, and the real tools still run;
#   * the report carries, per test: file, name, wall ms, process count and the
#     counts by executable; per file: the totals, the fork estimate and a class;
#   * the shim directory and its logs live in a mktemp dir outside the
#     repository and are removed on exit, and on SIGTERM, SIGINT and SIGHUP;
#   * usage errors exit 2 with an empty stdout, a report that cannot be written
#     exits 1, and a red bats file is recorded, not a profiler failure.
#
# The profiler runs the real bats on small fixture files, so each case takes a
# second or two. Fixture files with tests in them are written with printf, never
# a heredoc, so this file's own parser never sees their test lines.

bats_require_minimum_version 1.5.0
load assertions

setup() {
  unset GIT_DIR GIT_WORK_TREE GIT_COMMON_DIR GIT_INDEX_FILE
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  S="$REPO_ROOT/development/skills/resolve-issue/scripts/profile-gate.zsh"
  SAMPLE="$REPO_ROOT/tests/fixtures/profile-gate/sample.bats"
  export TMPDIR="$BATS_TEST_TMPDIR/tmp"; mkdir -p "$TMPDIR"
  OUT="$BATS_TEST_TMPDIR/out"
}

# One fixture bats file: _fixture NAME BODY-LINE... writes one test per call.
_fixture() {
  local f="$BATS_TEST_TMPDIR/$1.bats"; shift
  printf '@test "%s" {\n%s\n}\n' "$1" "$2" >> "$f"
  printf '%s\n' "$f"
}

# The profiler's workdir, from its first stderr line.
_workdir() {
  sed -n 's/^profile-gate: workdir=//p' "$1"
}

# A fixed cost table for PROFILE_GATE_FIXED_COSTS: _costs [KEY=MS ...], every
# cost 0 unless given. A class test feeds the rule fixed inputs this way, so its
# class never rests on how loaded the host is.
_costs() {
  local kv t='{"zsh":0,"bash":0,"jq":0,"git":0,"sed":0,"awk":0,"other":0,"shim":0}'
  for kv in "$@"; do t=$(jq -c --arg k "${kv%%=*}" --argjson v "${kv#*=}" '.[$k] = $v' <<<"$t"); done
  printf '%s\n' "$t"
}

# A fixed wall time for PROFILE_GATE_FIXED_WALL_MS: _wall FILE MS [FILE MS ...].
_wall() {
  local t='{}'
  while [ "$#" -ge 2 ]; do t=$(jq -c --arg f "$1" --argjson v "$2" '.[$f] = $v' <<<"$t"); shift 2; done
  printf '%s\n' "$t"
}

@test "sample: jq twice and git once, bats' own processes subtracted, the real tools ran" {
  export SAMPLE_OUT="$BATS_TEST_TMPDIR/sample.out"
  run --separate-stderr "$S" --out "$OUT" "$SAMPLE"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  run jq -c '[.tests[] | select(.number == 1) | .by_exe]' "$OUT/report.json"
  [ "$output" = '[{"git":1,"jq":2}]' ]
  run jq -r '.tests[] | select(.number == 1) | .processes' "$OUT/report.json"
  [ "$output" = 3 ]
  run jq -c '[.tests[] | select(.number == 2) | .processes, .by_exe]' "$OUT/report.json"
  [ "$output" = '[0,{}]' ]
  # the tools' output is what they print without the shim
  printf '%s\n' 2 ledger-export "$(git --version)" > "$BATS_TEST_TMPDIR/direct.out"
  cmp "$SAMPLE_OUT" "$BATS_TEST_TMPDIR/direct.out"
  run jq -r '.files[0] | "\(.exit) \(.tests) \(.processes) \(.by_exe.jq) \(.by_exe.git)"' "$OUT/report.json"
  [ "$output" = "0 2 3 2 1" ]
  # report.md's row: tests, procs/test, then jq, git, interp and other in that order
  run grep -c "^| $SAMPLE | [0-9.]* | 2 | 1.5 | 2 | 1 | 0 | 0 | " "$OUT/report.md"
  [ "$output" = 1 ]
  # the Fork est share: the fork estimate over wall time less the shim overhead
  pct="$(jq -r '.files[0] | (.fork_ms_est / (.wall_ms - .shim_overhead_ms_est) * 100 | round | tostring) + "%"' "$OUT/report.json")"
  run grep -c "^| $SAMPLE | .* ($pct) | " "$OUT/report.md"
  [ "$output" = 1 ]
}

@test "every test row carries file, number, name, wall_ms, processes and by_exe" {
  run --separate-stderr "$S" --out "$OUT" "$SAMPLE"
  [ "$status" -eq 0 ]
  run jq -r '.schema' "$OUT/report.json"
  [ "$output" = gate-profile/v1 ]
  run jq -e --arg f "$SAMPLE" '.tests | length == 2 and all(
      (keys == ["by_exe","file","name","number","processes","wall_ms"])
      and .file == $f and (.wall_ms | type == "number" and . >= 0)
      and (.processes | type == "number"))' "$OUT/report.json"
  [ "$status" -eq 0 ]
  run jq -r '[.tests[].name] | join("|")' "$OUT/report.json"
  [ "$output" = "jq twice and git once|starts nothing" ]
}

@test "the file row carries the totals, the fork estimate and its split, and the measured costs" {
  run --separate-stderr "$S" --out "$OUT" "$SAMPLE"
  [ "$status" -eq 0 ]
  run jq -e '.files[0] | (.processes_per_test == 1.5)
      and (.fork_split_ms | keys == ["git","interpreter","jq","other"])
      and (.fork_split_ms.jq > 0) and (.fork_split_ms.git > 0)
      and (.fork_split_ms.interpreter == 0) and (.fork_split_ms.other == 0)
      and (.fork_ms_est > 0) and (.shim_overhead_ms_est >= 0)
      and (.class | IN("fork-bound","wait-bound","compute-bound"))' "$OUT/report.json"
  [ "$status" -eq 0 ]
  # the estimates are count x the report's own measured costs, so they are exact
  run jq -e '.files[0].fork_split_ms.jq == (2 * .startup_ms.jq * 10 | round / 10)' "$OUT/report.json"
  [ "$status" -eq 0 ]
  run jq -e '.files[0].fork_split_ms.git == (1 * .startup_ms.git * 10 | round / 10)' "$OUT/report.json"
  [ "$status" -eq 0 ]
  run jq -e '.files[0].shim_overhead_ms_est == (.files[0].processes * .shim_ms * 10 | round / 10)' "$OUT/report.json"
  [ "$status" -eq 0 ]
  run jq -e '(.startup_ms | keys == ["awk","bash","git","jq","other","sed","zsh"])
      and (.startup_ms.jq > 0) and (.shim_ms >= 0) and (.jobs == 1)
      and (.unseen | length == 3 and (.[0] | test("absolute_path_refs"))
        and (.[1] | test("env -i")) and (.[2] | test("builtins")))' "$OUT/report.json"
  [ "$status" -eq 0 ]
}

@test "zsh, bash and sh are costed as interpreter: zsh at its own start-up cost, sh at bash's" {
  local f; f=$(_fixture interp "one zsh, one bash, one sh" '  zsh -c :; bash -c :; sh -c :')
  run --separate-stderr "$S" --out "$OUT" "$f"
  [ "$status" -eq 0 ]
  run jq -c '.files[0].by_exe' "$OUT/report.json"
  [ "$output" = '{"bash":1,"sh":1,"zsh":1}' ]
  run jq -e '.files[0].fork_split_ms.interpreter == ((.startup_ms.zsh + 2 * .startup_ms.bash) * 10 | round / 10)' "$OUT/report.json"
  [ "$status" -eq 0 ]
  # report.md counts sh as interp, not other: jq 0, git 0, interp 3, other 0
  run grep -c "^| $f | [0-9.]* | 1 | 3 | 0 | 0 | 3 | 0 | " "$OUT/report.md"
  [ "$output" = 1 ]
}

@test "a process started in setup_file is reported in outside_tests, not on a test" {
  local f="$BATS_TEST_TMPDIR/outside.bats"
  printf 'setup_file() { jq -n 1 >/dev/null; }\n@test "empty" {\n  :\n}\n' > "$f"
  run --separate-stderr "$S" --out "$OUT" "$f"
  [ "$status" -eq 0 ]
  run jq -c '[.files[0].outside_tests, .tests[0].by_exe]' "$OUT/report.json"
  [ "$output" = '[{"jq":1},{}]' ]
}

@test "a two-test file with no setup_file has an empty outside_tests: the bash bats starts per test is subtracted per test" {
  # bats starts each test with a bash that has no test number yet, so it is
  # logged outside the tests: a one-test baseline would leave one per further
  # test in outside_tests.
  run --separate-stderr "$S" --out "$OUT" "$SAMPLE"
  [ "$status" -eq 0 ]
  run jq -c '[.files[0].tests, .files[0].outside_tests]' "$OUT/report.json"
  [ "$output" = '[2,{}]' ]
}

@test "a test that runs a tool bats also runs keeps its own count after the subtraction" {
  # Which tools bats runs per test differs between bats versions, so take one
  # from this bats' own baseline rather than assuming one.
  local e; e=$(_fixture empty "empty" '  :')
  run --separate-stderr "$S" --out "$OUT" "$e"
  [ "$status" -eq 0 ]
  local tool; tool=$(jq -r '.bats_baseline | keys[0] // empty' "$OUT/report.json")
  [ -n "$tool" ]
  local f; f=$(_fixture tool "one $tool" "  $tool --version >/dev/null 2>&1 || :")
  run --separate-stderr "$S" --out "$OUT" "$f"
  [ "$status" -eq 0 ]
  run jq -c '.tests[0].by_exe' "$OUT/report.json"
  [ "$output" = "{\"$tool\":1}" ]
  run jq -r --arg t "$tool" '.bats_baseline[$t]' "$OUT/report.json"
  [ "$output" -ge 1 ]
}

@test "an exec by absolute path is not counted, and the file's static references are" {
  local f; f=$(_fixture abs "absolute" '  /usr/bin/true')
  run --separate-stderr "$S" --out "$OUT" "$f"
  [ "$status" -eq 0 ]
  run jq -c '[.tests[0].processes, .files[0].absolute_path_refs]' "$OUT/report.json"
  [ "$output" = '[0,1]' ]
}

@test "sleep is summed into sleep_s, and a file that sleeps for 30% of its time or more is wait-bound" {
  # 2 s slept by the file's one process, at a fixed shim cost of 1000 ms, and
  # the wall time fixed: 7600 ms less the 1000 ms shim overhead makes it 30.3%
  # (wait-bound), 7700 ms 29.9% (not), so the 30% threshold is pinned from both
  # sides whatever the host's load. On the wall time alone 7600 ms is 26.3%: the
  # rule's "less shim_overhead_ms_est" is pinned too.
  local f; f=$(_fixture slow "sleeps" '  sleep 2')
  run --separate-stderr env PROFILE_GATE_FIXED_COSTS="$(_costs shim=1000)" \
    PROFILE_GATE_FIXED_WALL_MS="$(_wall "$f" 7600)" "$S" --out "$OUT" "$f"
  [ "$status" -eq 0 ]
  run jq -r '.files[0] | "\(.sleep_s) \(.wall_ms) \(.shim_overhead_ms_est) \(.class) \(.by_exe.sleep)"' "$OUT/report.json"
  [ "$output" = "2 7600 1000 wait-bound 1" ]
  # report.md's Wall s is in seconds, and its Sleep s is sleep_s
  run grep -c "^| $f | 7.6 | .* | 2 | wait-bound |$" "$OUT/report.md"
  [ "$output" = 1 ]
  run --separate-stderr env PROFILE_GATE_FIXED_COSTS="$(_costs shim=1000)" \
    PROFILE_GATE_FIXED_WALL_MS="$(_wall "$f" 7700)" "$S" --out "$OUT" "$f"
  [ "$status" -eq 0 ]
  run jq -r '.files[0] | "\(.sleep_s) \(.class)"' "$OUT/report.json"
  [ "$output" = "2 compute-bound" ]
  # wait-bound is checked before fork-bound: the sleep at a fixed 2000 ms
  # against a wall time of 4000 ms is 50% and fork-bound too, and wait-bound wins
  run --separate-stderr env PROFILE_GATE_FIXED_COSTS="$(_costs other=2000)" \
    PROFILE_GATE_FIXED_WALL_MS="$(_wall "$f" 4000)" "$S" --out "$OUT" "$f"
  [ "$status" -eq 0 ]
  run jq -r '.files[0] | "\(.fork_ms_est) \(.class)"' "$OUT/report.json"
  [ "$output" = "2000 wait-bound" ]
}

@test "sleep_s sums each test's own sleep, leaves out setup_file's, and is wait-bound at exactly 30%" {
  # 0.15 s in each of two tests is 0.3 s, against a wall time fixed at 1000 ms
  local f="$BATS_TEST_TMPDIR/sleeps.bats"
  printf 'setup_file() { sleep 0.5; }\n@test "one" {\n  sleep 0.15\n}\n@test "two" {\n  sleep 0.15\n}\n' > "$f"
  run --separate-stderr env PROFILE_GATE_FIXED_COSTS="$(_costs)" \
    PROFILE_GATE_FIXED_WALL_MS="$(_wall "$f" 1000)" "$S" --out "$OUT" "$f"
  [ "$status" -eq 0 ]
  run jq -r '.files[0] | "\(.sleep_s) \(.class)"' "$OUT/report.json"
  [ "$output" = "0.3 wait-bound" ]
}

@test "a sleep killed early counts for no more than its test's wall time" {
  # 30.3 s asked for (sleep 30, killed, and sleep 0.3) and the file's wall time
  # fixed at 100 s: uncapped that is 30.3% and wait-bound. Capped at the test's
  # own wall time, a few seconds even on a loaded host, it is neither.
  local f; f=$(_fixture killed "placeholder sleep" '  sleep 30 & local p=$!; sleep 0.3; kill "$p"; wait "$p" || true')
  run --separate-stderr env PROFILE_GATE_FIXED_COSTS="$(_costs)" \
    PROFILE_GATE_FIXED_WALL_MS="$(_wall "$f" 100000)" "$S" --out "$OUT" "$f"
  [ "$status" -eq 0 ]
  run jq -r '.files[0] | "\(.by_exe.sleep) \(.class)"' "$OUT/report.json"
  [ "$output" = "2 compute-bound" ]
  # the cap is exactly the test's own wall time
  run jq -e '.files[0].sleep_s == (.tests[0].wall_ms / 1000 | . * 1000 | round / 1000)
      and .files[0].sleep_s < 30.3' "$OUT/report.json"
  [ "$status" -eq 0 ]
}

@test "a profiled run keeps the caller's priority: the background job is not niced" {
  export NICE_OUT="$BATS_TEST_TMPDIR/nice.out"
  local f; f=$(_fixture nice "nice" '  ps -o nice= -p $$ | tr -d " " > "$NICE_OUT"')
  run --separate-stderr "$S" --out "$OUT" "$f"
  [ "$status" -eq 0 ]
  [ "$(<"$NICE_OUT")" = "$(ps -o nice= -p $$ | tr -d ' ')" ]
}

@test "a file that only computes in the shell is compute-bound" {
  local f; f=$(_fixture busy "busy" '  local end=$((SECONDS + 2)); while [ "$SECONDS" -lt "$end" ]; do :; done')
  run --separate-stderr "$S" --out "$OUT" "$f"
  [ "$status" -eq 0 ]
  run jq -r '.files[0] | "\(.processes) \(.class)"' "$OUT/report.json"
  [ "$output" = "0 compute-bound" ]
}

@test "a file that mostly starts processes is fork-bound" {
  # 100 `env true` and the `seq` that counts them: 201 processes at a fixed 5 ms
  # is 1005 ms, and at a fixed shim cost of 1 ms 201 ms of shim overhead. A wall
  # time fixed at 2201 ms leaves 2000 ms, so 50.25% (fork-bound); 2221 ms leaves
  # 2020 ms, 49.75% (not). The 50% threshold is pinned from both sides, and so
  # is "less shim_overhead_ms_est": on the wall time alone 2201 ms is 45.7%.
  local f; f=$(_fixture forks "forks" '  local i; for i in $(seq 100); do env true; done')
  run --separate-stderr env PROFILE_GATE_FIXED_COSTS="$(_costs other=5 shim=1)" \
    PROFILE_GATE_FIXED_WALL_MS="$(_wall "$f" 2201)" "$S" --out "$OUT" "$f"
  [ "$status" -eq 0 ]
  run jq -r '.files[0] | "\(.by_exe.env) \(.by_exe.true) \(.by_exe.seq) \(.fork_ms_est) \(.shim_overhead_ms_est) \(.class)"' "$OUT/report.json"
  [ "$output" = "100 100 1 1005 201 fork-bound" ]
  run --separate-stderr env PROFILE_GATE_FIXED_COSTS="$(_costs other=5 shim=1)" \
    PROFILE_GATE_FIXED_WALL_MS="$(_wall "$f" 2221)" "$S" --out "$OUT" "$f"
  [ "$status" -eq 0 ]
  run jq -r '.files[0] | "\(.fork_ms_est) \(.class)"' "$OUT/report.json"
  [ "$output" = "1005 compute-bound" ]
  # 2211 ms leaves 2010 ms, so 1005 ms is exactly 50%: "at least" is fork-bound
  run --separate-stderr env PROFILE_GATE_FIXED_COSTS="$(_costs other=5 shim=1)" \
    PROFILE_GATE_FIXED_WALL_MS="$(_wall "$f" 2211)" "$S" --out "$OUT" "$f"
  [ "$status" -eq 0 ]
  run jq -r '.files[0].class' "$OUT/report.json"
  [ "$output" = fork-bound ]
}

@test "a fixed cost table is the report's costs, each key where it belongs" {
  local f; f=$(_fixture fixed "sed and awk" '  sed -n 1p </dev/null; awk "BEGIN{}"')
  run --separate-stderr env PROFILE_GATE_FIXED_COSTS="$(_costs zsh=1 bash=2 jq=3 git=4 sed=5 awk=6 other=7 shim=8)" \
    "$S" --out "$OUT" "$f"
  [ "$status" -eq 0 ]
  run jq -cS '[.startup_ms, .shim_ms]' "$OUT/report.json"
  [ "$output" = '[{"awk":6,"bash":2,"git":4,"jq":3,"other":7,"sed":5,"zsh":1},8]' ]
  # sed and awk are each costed at their own start-up cost, 5 + 6, never other's
  run jq -c '.files[0] | [.by_exe, .fork_split_ms.other]' "$OUT/report.json"
  [ "$output" = '[{"awk":1,"sed":1},11]' ]
  run grep -cx 'Start-up cost per process (ms): zsh 1, bash 2, jq 3, git 4, sed 5, awk 6, other 7; shim 8. Jobs: 1.' "$OUT/report.md"
  [ "$output" = 1 ]
}

@test "the fixed inputs and the pairs file are not passed on to a profiled test" {
  export SEEN="$BATS_TEST_TMPDIR/seen"
  local f; f=$(_fixture seen "sees" '  printf "%s %s %s\n" "${PROFILE_GATE_FIXED_COSTS-unset}" "${PROFILE_GATE_FIXED_WALL_MS-unset}" "${PROFILE_GATE_SHIM_PAIRS-unset}" > "$SEEN"')
  run --separate-stderr env PROFILE_GATE_FIXED_COSTS="$(_costs)" PROFILE_GATE_FIXED_WALL_MS='{}' \
    PROFILE_GATE_SHIM_PAIRS="$BATS_TEST_TMPDIR/pairs" "$S" --out "$OUT" "$f"
  [ "$status" -eq 0 ]
  [ "$(cat "$SEEN")" = "unset unset unset" ]
  # with the costs fixed, nothing is measured, so no pair is written
  [ ! -e "$BATS_TEST_TMPDIR/pairs" ]
}

@test "shim_ms is the median of 21 back-to-back pairs, each the shimmed true less the real one" {
  local pairs="$BATS_TEST_TMPDIR/pairs"
  run --separate-stderr env PROFILE_GATE_SHIM_PAIRS="$pairs" "$S" --out "$OUT" "$SAMPLE"
  [ "$status" -eq 0 ]
  run wc -l < "$pairs"
  [ "$output" -eq 21 ]
  # each line is one pair: its difference is its shimmed time less its real one
  run awk 'NF != 3 || ($2 - $1 - $3) > 0.0002 || ($3 - $2 + $1) > 0.0002 { bad++ } END { print bad + 0 }' "$pairs"
  [ "$output" = 0 ]
  # shim_ms is the 11th of the 21 differences in order, never below 0, to the
  # script's 3 decimals. Compared with a tolerance on the unrounded median, not
  # by rounding it here: bash's printf and the script's zsh one can round a
  # 4th-decimal 5 to opposite sides of the tie.
  local median; median=$(awk '{ print $3 }' "$pairs" | LC_ALL=C sort -g | sed -n 11p)
  run jq -r --argjson m "$median" \
    '(.shim_ms - ([$m, 0] | max)) as $d | (if $d < 0 then -$d else $d end) <= 0.0006' \
    "$OUT/report.json"
  [ "$output" = true ]
}

@test "a negative shim_ms median is reported as 0" {
  # A stub `true` first on PATH sleeps when started as itself (the real leg)
  # and returns at once when reached through the shim (the shim puts its own
  # directory first on PATH), so every shimmed leg is the faster one and the
  # median difference is below 0.
  local stub="$BATS_TEST_TMPDIR/stub"; mkdir -p "$stub"
  local pairs="$BATS_TEST_TMPDIR/pairs"
  printf '%s\n' '#!/bin/bash' 'case "${PATH%%:*}" in */shim) ;; *) sleep 0.02 ;; esac' > "$stub/true"
  chmod +x "$stub/true"
  run --separate-stderr env PATH="$stub:$PATH" PROFILE_GATE_SHIM_PAIRS="$pairs" "$S" --out "$OUT" "$SAMPLE"
  [ "$status" -eq 0 ]
  local median; median=$(awk '{ print $3 }' "$pairs" | LC_ALL=C sort -g | sed -n 11p)
  run awk -v m="$median" 'BEGIN { print (m < 0) ? "negative" : "not negative" }'
  [ "$output" = negative ]
  run jq -e '.shim_ms == 0' "$OUT/report.json"
  [ "$status" -eq 0 ]
}

@test "shim_ms times the real true first and the shimmed true right after it, 21 times over" {
  # A stub `true` first on PATH logs S when it was reached through the shim (the
  # shim puts its own directory first on PATH) and R when it was started as
  # itself. measure() starts the real true 20 times; the pairs must follow as
  # R then S, 21 times, never two of a kind in a row.
  local stub="$BATS_TEST_TMPDIR/stub"; mkdir -p "$stub"
  export TRUE_LOG="$BATS_TEST_TMPDIR/true.log"
  printf '%s\n' '#!/bin/bash' 'case "${PATH%%:*}" in */shim) echo S ;; *) echo R ;; esac >> "$TRUE_LOG"' > "$stub/true"
  chmod +x "$stub/true"
  run --separate-stderr env PATH="$stub:$PATH" "$S" --out "$OUT" "$SAMPLE"
  [ "$status" -eq 0 ]
  run sed -n '1,20p' "$TRUE_LOG"
  [ "$output" = "$(printf 'R\n%.0s' {1..20})" ]
  run sed -n '21,62p' "$TRUE_LOG"
  [ "$output" = "$(printf 'R\nS\n%.0s' {1..21})" ]
}

@test "a file whose fork estimate is under half its time is compute-bound" {
  # 20 jq starts at a fixed 100 ms each, 2000 ms, against a wall time fixed at
  # 5000 ms less a shim overhead of 21 × 10 ms: 41.7%, well over 5% and under
  # half. The estimate is jq's count × jq's cost, not the `other` cost.
  local f; f=$(_fixture some "forks and computes" '  local i; for i in $(seq 20); do jq -n 1 >/dev/null; done')
  run --separate-stderr env PROFILE_GATE_FIXED_COSTS="$(_costs jq=100 other=0 shim=10)" \
    PROFILE_GATE_FIXED_WALL_MS="$(_wall "$f" 5000)" "$S" --out "$OUT" "$f"
  [ "$status" -eq 0 ]
  run jq -r '.files[0] | "\(.by_exe.jq) \(.fork_ms_est) \(.shim_overhead_ms_est) \(.class)"' "$OUT/report.json"
  [ "$output" = "20 2000 210 compute-bound" ]
}

@test "a red bats file is recorded in its exit, and the profiler still exits 0" {
  local f; f=$(_fixture red "fails" '  false')
  run --separate-stderr "$S" --out "$OUT" "$f"
  [ "$status" -eq 0 ]
  run jq -r '.files[0].exit' "$OUT/report.json"
  [ "$output" -ne 0 ]
  run grep -c '(exit ' "$OUT/report.md"
  [ "$output" = 1 ]
}

@test "--jobs 2 counts the same, files are sorted heaviest first, and --top bounds the table" {
  # The fixture's wall time is fixed at 10 minutes, far above the sample's,
  # which is given first: the order is the sort's, never the host's. The table
  # does not name the sample, so the sample keeps its measured wall time.
  local f; f=$(_fixture slow "quick" '  :')
  run --separate-stderr env PROFILE_GATE_FIXED_WALL_MS="$(_wall "$f" 600000)" \
    "$S" --out "$OUT" --jobs 2 --top 1 "$SAMPLE" "$f"
  [ "$status" -eq 0 ]
  run jq -c '[.jobs, [.files[].file] == [$f, $s]]' --arg f "$f" --arg s "$SAMPLE" "$OUT/report.json"
  [ "$output" = '[2,true]' ]
  run jq -e '.files[0].wall_ms == 600000 and (.files[1].wall_ms | type == "number" and . > 0 and . < 600000)' "$OUT/report.json"
  [ "$status" -eq 0 ]
  run jq -c '[.tests[] | select(.file == $s and .number == 1) | .by_exe]' --arg s "$SAMPLE" "$OUT/report.json"
  [ "$output" = '[{"git":1,"jq":2}]' ]
  # the one row is the heaviest file's
  run grep -c '^| .*\.bats |' "$OUT/report.md"
  [ "$output" = 1 ]
  run grep -c "^| $f | " "$OUT/report.md"
  [ "$output" = 1 ]
  run grep -c '^| File | Wall s | Tests | Procs/test | jq | git | interp | other | Fork est | Sleep s | Class |$' "$OUT/report.md"
  [ "$output" = 1 ]
}

@test "without --top the table holds the 20 heaviest files" {
  local -a fs=(); local i
  for i in $(seq 21); do fs+=("$(_fixture "f$i" "quick" '  :')"); done
  run --separate-stderr "$S" --out "$OUT" --jobs 4 "${fs[@]}"
  [ "$status" -eq 0 ]
  run jq -r '.files | length' "$OUT/report.json"
  [ "$output" = 21 ]
  run grep -c '^| .*\.bats |' "$OUT/report.md"
  [ "$output" = 20 ]
}

@test "the workdir is a mktemp dir under TMPDIR, outside the repository, removed on exit" {
  run --separate-stderr "$S" --out "$OUT" "$SAMPLE"
  [ "$status" -eq 0 ]
  printf '%s\n' "$stderr" > "$BATS_TEST_TMPDIR/err"
  local w; w=$(_workdir "$BATS_TEST_TMPDIR/err")
  [ -n "$w" ]
  case "$w" in "$(cd "$TMPDIR" && pwd -P)"/profile-gate.*) ;; *) false ;; esac
  case "$w" in "$REPO_ROOT"/*) false ;; esac
  [ ! -e "$w" ]
  run ls -A "$TMPDIR"
  [ -z "$output" ]
  run ls -A "$OUT"
  [ "$output" = "$(printf '%s\n' report.json report.md)" ]
}

@test "SIGTERM, SIGINT or SIGHUP mid-run ends the run, removes the workdir, writes no report, exits 143, 130 or 129" {
  local f; f=$(_fixture hang "hangs" '  sleep 30')
  # Each signal writes its own stderr file: a reused one can still hold the
  # previous run's lines, removed workdir included, before the new run's
  # redirection truncates it. Both waits are bounded at 60 s.
  local sig pid i w rc err
  for sig in TERM:143 INT:130 HUP:129; do
    err="$BATS_TEST_TMPDIR/err.${sig%:*}"
    "$S" --out "$OUT" "$f" 2> "$err" &
    pid=$!
    i=0; w=
    until w=$(_workdir "$err"); [ -n "$w" ]; do
      i=$((i + 1)); [ "$i" -lt 600 ]; sleep 0.1
    done
    [ -d "$w" ]
    i=0
    until grep -q '^profile-gate: \[1/1\]' "$err"; do
      i=$((i + 1)); [ "$i" -lt 600 ]; sleep 0.1
    done
    sleep 1
    kill "-${sig%:*}" "$pid"
    rc=0; wait "$pid" || rc=$?
    [ "$rc" -eq "${sig#*:}" ]
    [ ! -e "$w" ]
    [ ! -e "$OUT/report.json" ]
    run pgrep -f "$f"
    [ "$status" -ne 0 ]
  done
}

@test "a report that cannot be written, or a failed calibration run, exits 1 with an empty stdout" {
  mkdir -p "$OUT/report.md"
  run --separate-stderr "$S" --out "$OUT" "$SAMPLE"
  [ "$status" -eq 1 ]
  [ -z "$output" ]
  [ "$(printf '%s\n' "$stderr" | tail -n 1)" = "profile-gate: cannot write $OUT/report.md" ]
  # a failed calibration run is exit 1 too: a bats that always fails
  local stub="$BATS_TEST_TMPDIR/stub"; mkdir -p "$stub"
  printf '%s\n' '#!/bin/bash' 'exit 1' > "$stub/bats"; chmod +x "$stub/bats"
  run --separate-stderr env PATH="$stub:$PATH" "$S" --out "$BATS_TEST_TMPDIR/out2" "$SAMPLE"
  [ "$status" -eq 1 ]; [ -z "$output" ]
  printf '%s\n' "$stderr" | grep -q '^profile-gate: the calibration run failed'
  [ ! -e "$BATS_TEST_TMPDIR/out2/report.json" ]
  [ -z "$(ls -A "$TMPDIR")" ]
}

@test "usage errors exit 2 with an empty stdout" {
  run --separate-stderr "$S" "$SAMPLE"
  [ "$status" -eq 2 ]; [ -z "$output" ]
  run --separate-stderr "$S" --out "$OUT"
  [ "$status" -eq 2 ]; [ -z "$output" ]
  run --separate-stderr "$S" --out "$OUT" "$BATS_TEST_TMPDIR/missing.bats"
  [ "$status" -eq 2 ]; [ -z "$output" ]
  run --separate-stderr "$S" --out "$OUT" --jobs 0 "$SAMPLE"
  [ "$status" -eq 2 ]; [ -z "$output" ]
  run --separate-stderr "$S" --out "$OUT" --top x "$SAMPLE"
  [ "$status" -eq 2 ]; [ -z "$output" ]
  run --separate-stderr "$S" --out "$OUT" --bogus "$SAMPLE"
  [ "$status" -eq 2 ]; [ -z "$output" ]
  # a value-taking flag given last, with no value
  run --separate-stderr "$S" --out
  [ "$status" -eq 2 ]; [ -z "$output" ]; [ "$stderr" = "profile-gate: --out needs a directory" ]
  local flag
  for flag in --jobs --top; do
    run --separate-stderr "$S" --out "$OUT" "$SAMPLE" "$flag"
    [ "$status" -eq 2 ]; [ -z "$output" ]; [ "$stderr" = "profile-gate: $flag needs a positive integer" ]
  done
  touch "$BATS_TEST_TMPDIR/file"
  run --separate-stderr "$S" --out "$BATS_TEST_TMPDIR/file/sub" "$SAMPLE"
  [ "$status" -eq 2 ]; [ -z "$output" ]
  # a fixed input that is set but malformed: a cost missing, a negative cost, a
  # wall table that is not an object
  run --separate-stderr env PROFILE_GATE_FIXED_COSTS='{"jq":1}' "$S" --out "$OUT" "$SAMPLE"
  [ "$status" -eq 2 ]; [ -z "$output" ]
  [ "$stderr" = "profile-gate: PROFILE_GATE_FIXED_COSTS is not a cost table" ]
  # ... a negative, a non-number, an extra key, an empty value, two documents
  local bad
  for bad in "$(_costs jq=-1)" "$(_costs jq='"x"')" "$(_costs extra=1)" '' "$(_costs) $(_costs)"; do
    run --separate-stderr env PROFILE_GATE_FIXED_COSTS="$bad" "$S" --out "$OUT" "$SAMPLE"
    [ "$status" -eq 2 ]; [ -z "$output" ]
    [ "$stderr" = "profile-gate: PROFILE_GATE_FIXED_COSTS is not a cost table" ]
  done
  for bad in '[1]' '{"a.bats":-5}' '{"a.bats":"x"}' '' '{} {}'; do
    run --separate-stderr env PROFILE_GATE_FIXED_WALL_MS="$bad" "$S" --out "$OUT" "$SAMPLE"
    [ "$status" -eq 2 ]; [ -z "$output" ]
    [ "$stderr" = "profile-gate: PROFILE_GATE_FIXED_WALL_MS is not a table of wall times" ]
  done
  [ ! -e "$OUT/report.json" ]
}

@test "--help prints the header and exits 0" {
  run --separate-stderr "$S" --help
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "profile-gate.zsh — attribute the bats gate's time to files, tests and the" ]
}

# A PATH holding only zsh, and jq or bats when asked, so the other is missing.
_bin_without() {
  local b="$BATS_TEST_TMPDIR/bin-$1"; mkdir -p "$b"
  ln -s "$(command -v zsh)" "$b/zsh"
  [ "$1" = jq ] || ln -s "$(command -v jq)" "$b/jq"
  [ "$1" = bats ] || ln -s "$(command -v bats)" "$b/bats"
  printf '%s\n' "$b"
}

@test "bats or jq missing from PATH exits 127 with an empty stdout and no report" {
  local b; b=$(_bin_without bats)
  run -127 --separate-stderr env PATH="$b" "$S" --out "$OUT" "$SAMPLE"
  [ "$status" -eq 127 ]; [ -z "$output" ]
  [ "$stderr" = "profile-gate: bats not found" ]
  b=$(_bin_without jq)
  run -127 --separate-stderr env PATH="$b" "$S" --out "$OUT" "$SAMPLE"
  [ "$status" -eq 127 ]; [ -z "$output" ]
  [ "$stderr" = "profile-gate: jq not found" ]
  [ ! -e "$OUT/report.json" ]
}

@test "a stub that calls back into the shim by absolute path reaches the real tool, with the shim on PATH or not" {
  # the shape of tests/marker-find-stub.bash: the stub captured `command -v`
  # with the shim first on PATH, so it delegates to the shim's own entry. The
  # shim must never resolve back to the stub, whether PATH still holds the shim
  # directory or dropped it; the stub gives up at depth 3 so a regression reds
  # instead of hanging.
  local f; f=$(_fixture stubbed "stub delegates" '  local stub="$BATS_TEST_TMPDIR/stub" real
  mkdir -p "$stub"; real=$(command -v jq)
  printf '"'"'#!/bin/bash\nn=$((${STUB_DEPTH:-0} + 1)); [ "$n" -le 3 ] || exit 99\nSTUB_DEPTH=$n exec "%s" "$@"\n'"'"' "$real" > "$stub/jq"
  chmod +x "$stub/jq"
  run env PATH="$stub:$PATH" jq -n 7
  [ "$status" -eq 0 ]
  [ "$output" = 7 ]
  run env PATH="$stub:/usr/bin:/bin" jq -n 7
  [ "$status" -eq 0 ]
  [ "$output" = 7 ]')
  run --separate-stderr "$S" --out "$OUT" "$f"
  [ "$status" -eq 0 ]
  run jq -r '"\(.files[0].exit) \(.tests[0].by_exe.jq)"' "$OUT/report.json"
  [ "$output" = "0 2" ]
}

@test "--jobs 2 starts the next file as soon as one ends, while another still runs" {
  # A waits for a mark only C writes; with two slots, C can start only once B
  # ends while A still runs. A scheduler that waits for A first fails A.
  export PG_MARK="$BATS_TEST_TMPDIR/mark"
  local a b c
  a=$(_fixture a "waits for c" '  local i=0; while [ ! -e "$PG_MARK" ]; do i=$((i + 1)); [ "$i" -lt 300 ]; sleep 0.1; done')
  b=$(_fixture b "quick" '  :')
  c=$(_fixture c "writes the mark" '  touch "$PG_MARK"')
  run --separate-stderr "$S" --out "$OUT" --jobs 2 "$a" "$b" "$c"
  [ "$status" -eq 0 ]
  run jq -cS '[.files[] | {key: (.file | sub(".*/"; "")), value: .exit}] | from_entries' "$OUT/report.json"
  [ "$output" = '{"a.bats":0,"b.bats":0,"c.bats":0}' ]
}

@test "the shim never resolves to itself: a link a test made to it, and env -i, both reach the real tool" {
  # each call is killed after 10 s, so a shim that execs itself again reds its
  # test instead of hanging the run (an exec keeps the pid)
  local guard='  local p=$! i=0
  while kill -0 "$p" 2>/dev/null; do i=$((i + 1)); [ "$i" -lt 100 ] || kill -9 "$p"; sleep 0.1; done
  wait "$p"
  [ "$(cat "$BATS_TEST_TMPDIR/o")" = 7 ]'
  local f; f=$(_fixture self "a bin dir of links, as PATH" '  local b="$BATS_TEST_TMPDIR/b"; mkdir -p "$b"
  ln -s "$(command -v jq)" "$b/jq"
  env PATH="$b" jq -n 7 > "$BATS_TEST_TMPDIR/o" &
'"$guard")
  _fixture self "env -i with the shim still first on PATH" '  env -i PATH="$PATH" jq -n 7 > "$BATS_TEST_TMPDIR/o" &
'"$guard" >/dev/null
  run --separate-stderr "$S" --out "$OUT" "$f"
  [ "$status" -eq 0 ]
  run jq -c '[.files[0].exit, .tests[0].by_exe.jq]' "$OUT/report.json"
  [ "$output" = '[0,1]' ]
}

@test "processes that overlap past the wall time make the file fork-bound with its share shown as overlap" {
  # 50 `env true` side by side and their `seq`: 101 processes at a fixed shim
  # cost of 100 ms is 10100 ms of shim overhead. A wall time fixed at 10100 ms
  # leaves nothing (fork-bound, shown as overlap); 10101 ms leaves 1 ms. The
  # fork estimate is held at 0, so only the overlap rule can call it fork-bound.
  local f; f=$(_fixture overlap "side by side" '  local i; for i in $(seq 50); do env true & done; wait')
  run --separate-stderr env PROFILE_GATE_FIXED_COSTS="$(_costs shim=100)" \
    PROFILE_GATE_FIXED_WALL_MS="$(_wall "$f" 10100)" "$S" --out "$OUT" "$f"
  [ "$status" -eq 0 ]
  run jq -r '.files[0] | "\(.processes) \(.fork_ms_est) \(.class) \(.shim_overhead_ms_est >= .wall_ms)"' "$OUT/report.json"
  [ "$output" = "101 0 fork-bound true" ]
  run grep -c '(overlap) | 0 | fork-bound |$' "$OUT/report.md"
  [ "$output" = 1 ]
  run --separate-stderr env PROFILE_GATE_FIXED_COSTS="$(_costs shim=100)" \
    PROFILE_GATE_FIXED_WALL_MS="$(_wall "$f" 10101)" "$S" --out "$OUT" "$f"
  [ "$status" -eq 0 ]
  run jq -r '.files[0].class' "$OUT/report.json"
  [ "$output" = compute-bound ]
  run grep -c '(overlap)' "$OUT/report.md"
  [ "$output" = 0 ]
}
