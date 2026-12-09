#!/usr/bin/env bats
#
# round-heartbeat.zsh (#3446, epic #3441) — the heartbeat of a review round's
# gate and the stall report read from it. Three halves:
#
#   - `report` over a fresh, a stale, a missing and a finished heartbeat, its
#     exit codes and its one JSON line;
#   - `watch`, the writer a gate launch starts inside the gate's process group:
#     it writes only while the gate's output grows, writes the finished mark on
#     gate.done, ends when its launch is gone, and dies with the group;
#   - criterion 9: the interval and the threshold are fixed constants, with no
#     flag or environment variable that changes them.
#
# ANCHOR FORM: file names and quoted tokens only, never `path:line` (#1189).

bats_require_minimum_version 1.5.0

load assertions

setup() {
  unset GIT_DIR GIT_WORK_TREE GIT_COMMON_DIR GIT_INDEX_FILE
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  HB="$REPO_ROOT/development/skills/resolve-issue/scripts/round-heartbeat.zsh"
  D="$BATS_TEST_TMPDIR/g"; mkdir -p "$D"
  PIDS=""
  THRESHOLD="$(sed -n 's/^readonly GATE_THRESHOLD_S=\([0-9]*\)$/\1/p' "$HB")"
}

teardown() {
  [ -z "${GROUP:-}" ] || kill -- "-$GROUP" 2>/dev/null || true
  # a failed assertion skips a case's own cleanup: never leave a writer or its
  # holder running, since a live background job keeps bats waiting
  [ -z "${PIDS:-}" ] || kill $PIDS 2>/dev/null || true
}

# beat <seconds ago> <finished> — a heartbeat for the gate, written that long ago.
beat() {
  jq -cn --argjson ts "$(( $(date +%s) - $1 ))" --argjson f "$2" \
    '{leaf: "gate", ts: $ts, finished: $f}' > "$D/heartbeat-gate.json"
}

ts_of() { jq -r '.ts' "$D/heartbeat-gate.json"; }

# --- report ----------------------------------------------------------------------

@test "#3446 the threshold is one fixed positive constant in the script" {
  [ -n "$THRESHOLD" ]
  [ "$THRESHOLD" -gt 0 ]
  grep -q '^readonly INTERVAL_S=[0-9][0-9]*$' "$HB"
}

@test "#3446 report: a fresh heartbeat is live and exits 0" {
  beat 0 false
  run -0 "$HB" report --dir "$D"
  [ "$(jq -c '.leaves[0] | [.leaf, .state]' <<<"$output")" = '["gate","live"]' ]
  [ "$(jq -c '.silent' <<<"$output")" = '[]' ]
}

@test "#3446 report: a heartbeat at its threshold is still live" {
  # beat and report each read the clock: a try that crossed a second boundary
  # measured threshold + 1, so it is taken again
  local t0 i
  for i in 1 2 3 4 5; do
    t0="$(date +%s)"
    beat "$THRESHOLD" false
    run "$HB" report --dir "$D"
    if [ "$(date +%s)" = "$t0" ]; then break; fi
  done
  [ "$status" -eq 0 ]
  [ "$(jq -r '.leaves[0].state' <<<"$output")" = live ]
}

@test "#3446 report: a heartbeat older than the threshold is silent, with its seconds of silence, exit 3" {
  beat $(( THRESHOLD + 60 )) false
  run -3 "$HB" report --dir "$D"
  [ "$(jq -c '.leaves[0] | [.leaf, .state]' <<<"$output")" = '["gate","silent"]' ]
  [ "$(jq '.leaves[0].silent_s >= '"$(( THRESHOLD + 60 ))"' and .leaves[0].silent_s < '"$(( THRESHOLD + 120 ))" <<<"$output")" = true ]
  [ "$(jq -c '.silent' <<<"$output")" = '["gate"]' ]
}

@test "#3446 report: a leaf named as started with no heartbeat file is silent, exit 3" {
  run -3 "$HB" report --dir "$D" --started gate
  [ "$output" = '{"leaves":[{"leaf":"gate","state":"silent","silent_s":null}],"silent":["gate"]}' ]
  # not named as started: nothing to report
  run -0 "$HB" report --dir "$D"
  [ "$output" = '{"leaves":[],"silent":[]}' ]
}

@test "#3446 report: a started leaf with no heartbeat is measured from its gate.pgid, silent only past the threshold" {
  : > "$D/gate.pgid"
  run -0 "$HB" report --dir "$D" --started gate
  [ "$(jq -c '.leaves[0] | [.leaf, .state]' <<<"$output")" = '["gate","live"]' ]
  perl -e 'my $t = time - shift; utime($t, $t, shift) or die' "$(( THRESHOLD + 60 ))" "$D/gate.pgid"
  run -3 "$HB" report --dir "$D" --started gate
  [ "$(jq -c '.leaves[0] | [.leaf, .state]' <<<"$output")" = '["gate","silent"]' ]
  [ "$(jq '.leaves[0].silent_s >= '"$(( THRESHOLD + 60 ))"' and .leaves[0].silent_s < '"$(( THRESHOLD + 120 ))" <<<"$output")" = true ]
}

@test "#3446 report: a finished leaf is finished and never silent, however old" {
  beat $(( THRESHOLD * 10 )) true
  run -0 "$HB" report --dir "$D" --started gate
  [ "$(jq -c '.leaves | map([.leaf, .state])' <<<"$output")" = '[["gate","finished"]]' ]
  [ "$(jq -c '.silent' <<<"$output")" = '[]' ]
}

@test "#3446 report: an unreadable heartbeat is an internal error, exit 1" {
  printf 'not json' > "$D/heartbeat-gate.json"
  run -1 "$HB" report --dir "$D"
  contains "$output" 'unreadable heartbeat'
  run -1 "$HB" report --dir "$BATS_TEST_TMPDIR/absent"
  run -1 "$HB" write --dir "$BATS_TEST_TMPDIR/absent" --leaf gate
  run -1 "$HB" watch --dir "$BATS_TEST_TMPDIR/absent" --leaf gate --output /x --done /y --pid $$
}

@test "#3446 write: one heartbeat, then its finished mark, renamed into place" {
  run -0 "$HB" write --dir "$D" --leaf gate
  [ "$(jq -c '[.leaf, .finished, (.ts | type)]' "$D/heartbeat-gate.json")" = '["gate",false,"number"]' ]
  run -0 "$HB" write --dir "$D" --leaf gate --finished
  [ "$(jq -r '.finished' "$D/heartbeat-gate.json")" = true ]
  [ "$(find "$D" -name '.heartbeat-*' | wc -l | tr -d ' ')" = 0 ]
}

@test "#3446 usage errors exit 2" {
  run -2 "$HB"
  run -2 "$HB" frobnicate --dir "$D"
  run -2 "$HB" report
  run -2 "$HB" write --dir "$D"
  run -2 "$HB" write --dir "$D" --leaf fix
  run -2 "$HB" report --dir "$D" --started panel
  run -2 "$HB" report --dir "$D" --leaf gate
  run -2 "$HB" report --dir "$D" --finished
  run -2 "$HB" write --dir "$D" --leaf gate --output /x
  run -2 "$HB" watch --dir "$D" --leaf gate --output /x --done /y
  run -2 "$HB" watch --dir "$D" --leaf gate --output /x --done /y --pid soon
  run -0 "$HB" --help
}

# --- criterion 9: no option ------------------------------------------------------

@test "#3446 no flag and no environment variable changes the interval or the threshold" {
  run -2 "$HB" report --dir "$D" --threshold 1
  run -2 "$HB" report --dir "$D" --threshold-s 1
  run -2 "$HB" watch --dir "$D" --leaf gate --output /x --done /y --pid 1 --interval 1
  beat 60 false
  GATE_THRESHOLD_S=1 ROUND_HEARTBEAT_THRESHOLD_S=1 INTERVAL_S=1 run -0 "$HB" report --dir "$D"
  [ "$(jq -r '.leaves[0].state' <<<"$output")" = live ]
  # the constants are read nowhere but their one readonly line
  [ "$(grep -c 'THRESHOLD_S=' "$HB")" = 1 ]
  [ "$(grep -c 'INTERVAL_S=' "$HB")" = 1 ]
  lacks "$(cat "$HB")" '${GATE_THRESHOLD_S:-'
  lacks "$(cat "$HB")" '${INTERVAL_S:-'
}

# --- watch -------------------------------------------------------------------------

@test "#3446 watch: writes at once, not again while the output has not grown, again once it grows" {
  local out="$D/gate.log"; : > "$out"
  sleep 300 >/dev/null 2>&1 3>&- & local holder=$!; PIDS="$PIDS $holder"
  "$HB" watch --dir "$D" --leaf gate --output "$out" --done "$D/gate.done" --pid "$holder" >/dev/null 2>&1 3>&- &
  local w=$!; PIDS="$PIDS $w"
  local i; for (( i = 0; i < 50; i++ )); do [ -s "$D/heartbeat-gate.json" ] && break; sleep 0.1; done
  local first; first="$(ts_of)"
  [ -n "$first" ]
  sleep 7
  [ "$(ts_of)" = "$first" ]
  printf 'ok 1 a test\n' >> "$out"
  sleep 7
  [ "$(ts_of)" -gt "$first" ]
  [ "$(jq -r '.finished' "$D/heartbeat-gate.json")" = false ]
  kill "$holder" "$w" 2>/dev/null || true
}

@test "#3446 watch: writes the finished mark and exits when gate.done appears" {
  local out="$D/gate.log"; : > "$out"
  sleep 300 >/dev/null 2>&1 3>&- & local holder=$!; PIDS="$PIDS $holder"
  "$HB" watch --dir "$D" --leaf gate --output "$out" --done "$D/gate.done" --pid "$holder" >/dev/null 2>&1 3>&- &
  local w=$!; PIDS="$PIDS $w"
  sleep 1
  : > "$D/gate.done"
  local i; for (( i = 0; i < 50; i++ )); do kill -0 "$w" 2>/dev/null || break; sleep 0.1; done
  run -1 kill -0 "$w"
  [ "$(jq -r '.finished' "$D/heartbeat-gate.json")" = true ]
  kill "$holder" 2>/dev/null || true
}

@test "#3446 watch: ends with no finished mark when its launch is gone without gate.done" {
  local out="$D/gate.log"; : > "$out"
  sleep 300 >/dev/null 2>&1 3>&- & local holder=$!; PIDS="$PIDS $holder"
  "$HB" watch --dir "$D" --leaf gate --output "$out" --done "$D/gate.done" --pid "$holder" >/dev/null 2>&1 3>&- &
  local w=$!; PIDS="$PIDS $w"
  sleep 1
  kill "$holder"; wait "$holder" 2>/dev/null || true
  local i; for (( i = 0; i < 50; i++ )); do kill -0 "$w" 2>/dev/null || break; sleep 0.1; done
  run -1 kill -0 "$w"
  [ "$(jq -r '.finished' "$D/heartbeat-gate.json")" = false ]
}

@test "#3446 watch: stopping the gate's process group with gate.pgid stops the writer too" {
  # A launch in the shape core.md requires: a group of its own whose id is
  # gate.pgid, the writer started in the background inside it, then the suite.
  perl -e 'setpgrp(0, 0) or die; open(my $f, ">", shift) or die; print $f "$$\n"; close $f; exec @ARGV' \
    "$D/gate.pgid" zsh -c \
    '"$1" watch --dir "$2" --leaf gate --output "$2/gate.log" --done "$2/gate.done" --pid $$ & sleep 300' \
    _ "$HB" "$D" </dev/null >/dev/null 2>&1 3>&- &
  local i; for (( i = 0; i < 50; i++ )); do [ -s "$D/heartbeat-gate.json" ] && break; sleep 0.1; done
  GROUP="$(cat "$D/gate.pgid")"
  [ "$(pgrep -g "$GROUP" -f 'round-heartbeat.zsh watch' | wc -l | tr -d ' ')" -ge 1 ]
  kill -- "-$GROUP"
  for (( i = 0; i < 50; i++ )); do kill -0 -- "-$GROUP" 2>/dev/null || break; sleep 0.1; done
  run -1 kill -0 -- "-$GROUP"
  GROUP=""
}

# --- criterion 12: the new prose, pinned by content ---------------------------------

# A file's text on one line, whitespace squeezed, so a wrapped phrase matches.
flat() { tr '\n' ' ' < "$1" | tr -s ' '; }

@test "#3446 SKILL.md names the stalled gate's one relaunch and stop" {
  contains "$(flat "$REPO_ROOT/development/skills/resolve-issue/SKILL.md")" \
    'A gate whose heartbeat is silent past its fixed threshold ends its round as `gate-stalled`, which the run relaunches once and then stops on, asking no one (#3446).'
}

@test "#3446 the round protocol requires the launch to start the gate's heartbeat writer" {
  local body; body="$(flat "$REPO_ROOT/development/skills/resolve-issue/reference/review-loop/core.md")"
  contains "$body" "**The gate's launch also starts its heartbeat writer (#3446).**"
  contains "$body" 'The launch has one more duty: it writes its output to `gate.log` and starts the gate'"'"'s heartbeat writer, as *The gate'"'"'s launch also starts its heartbeat writer (#3446)* below says. A launch that starts no writer reads as a silent gate.'
  contains "$body" 'The launch writes the suite'"'"'s output to `gate.log` in `G`: its whole output, or `run-gate.zsh`'"'"'s stderr where its stdout is the JSON summary.'
  contains "$body" '`<skill-base-dir>/scripts/round-heartbeat.zsh watch --dir "$G" --leaf gate --output "$G/gate.log" --done "$G/gate.done" --pid <the launch'"'"'s own pid>` in the background.'
  contains "$body" 'A launch that also captures that stderr as `gate-<R>.stderr` for *Narrating long waits* writes the one stream to both files, never to one of them alone: a `gate.log` that does not grow reads as a silent gate.'
  contains "$body" 'The launch first deletes any `heartbeat-gate.json` an earlier gate left in `G`, whose finished mark would hide a gate that wrote none.'
  contains "$body" 'That pid is the group'"'"'s own shell, the process that runs the suite and lives until `gate.done` is written: `$$` evaluated inside that shell, never the pid of the shell that issued the detach.'
  contains "$body" 'A pid that ends before the suite does ends the writer with it, and the gate then reads as silent.'
  contains "$body" 'A gate that has written no heartbeat is measured from its launch, the time `gate.pgid` was written, so it too is reported only past the threshold.'
  contains "$body" 'only while `gate.log` has grown since its last write, and writes the finished mark when `gate.done` appears.'
  contains "$body" 'Stopping the group with `gate.pgid` stops the writer too.'
  contains "$body" 'a gate silent past its fixed threshold ends the round with `stopped_at` `"gate"` and `gate.state` `"gate-stalled"`'
  contains "$body" 'A strictly-sequential round runs its gate in the foreground: it starts no writer, its launch input carries `gate: null`, and it is never reported stalled.'
}

@test "#3446 round-handoff.md: the root's stall line and the stalled gate's recovery arm" {
  local body; body="$(flat "$REPO_ROOT/development/skills/resolve-issue/reference/chain-steps/round-handoff.md")"
  contains "$body" 'When the result'"'"'s `gate.state` is `"gate-stalled"` (#3446), the root tells the human which leaf is silent and for how long once it has written the file, in one line:'
  contains "$body" '`round <R>: the <gate.leaf> heartbeat has been silent for <gate.silent_s> s`'
  contains "$body" '**A stalled gate is relaunched once, then the run stops (#3446).**'
  contains "$body" 'A result whose `stopped_at` is `"gate"` and whose `gate.state` is `"gate-stalled"` names the silent leaf in `gate.leaf` and its seconds of silence in `gate.silent_s`.'
  contains "$body" 'The party that reads it takes this recovery arm, the re-dispatched step on the chain path and the root on the root-in-session path, and asks the human nothing.'
  contains "$body" 'It first stops the gate'"'"'s process group with the `gate.pgid` handle in the launch input'"'"'s `gate.dir`.'
  contains "$body" 'The stall counts against the one-retry cap below, its cause `gate-stalled` read from the result'"'"'s `gate.state`:'
  contains "$body" 'a second stall in the same round takes the cap'"'"'s report-and-stop, with the round'"'"'s checkpoint (#2920) kept resumable.'
  contains "$body" 'A `gate-gone` or `gate-pending` result keeps the recovery it had before.'
}

@test "#3446 workflow-round.md: a root in session tells the human of a stalled gate too" {
  local body; body="$(flat "$REPO_ROOT/development/skills/resolve-issue/reference/review-loop/workflow-round.md")"
  contains "$body" '**A stalled gate is told to the human on both launch paths (#3446).**'
  contains "$body" 'prints the same one line a chain step'"'"'s root prints when it writes the result, naming the silent leaf and its seconds of silence'
  contains "$body" 'no party stops a running workflow from outside, and no wait runs beside an open Workflow call.'
}

@test "#3446 ARCHITECTURE.md records a stalled gate under round-handoff/v1" {
  local sect
  sect="$(awk 'index($0, "### `round-handoff/v1`") == 1 { f = 1; next } f && /^### / { exit } f' "$REPO_ROOT/ARCHITECTURE.md" | tr '\n' ' ' | tr -s ' ')"
  contains "$sect" '**A stalled gate (#3446).** A round'"'"'s gate whose heartbeat is silent past its fixed threshold ends the round inside the workflow: the result is stopped_at "gate" with gate.state "gate-stalled", naming the silent leaf and its seconds of silence.'
  contains "$sect" 'The party that reads the result stops the gate'"'"'s process group with its handle and relaunches the round once from its resume point, under the one-retry cap `round-<R>-attempts.json` keeps.'
  contains "$sect" 'A second stall of the same cause reports and stops with the checkpoint (#2920) intact.'
  contains "$sect" 'No party stops a running workflow from outside, and no wait runs beside an open Workflow call.'
}
