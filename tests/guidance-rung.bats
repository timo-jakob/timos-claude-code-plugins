#!/usr/bin/env bats
#
# Behavioural tests for guidance-rung.zsh (#3613, part 1 of the guidance
# ladder, epic #3539): the review loop's guidance rung, computed from the
# blocker series of its status JSON. Rung 1 on the first reopen; rung 2 on the
# second reopen or the first non-falling step; rung 0 otherwise; and a rung,
# once reached, never falls.

bats_require_minimum_version 1.5.0
load assertions

setup() {
  export HOME="$BATS_TEST_TMPDIR/home"
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  S="$REPO_ROOT/development/skills/resolve-issue/scripts/guidance-rung.zsh"
  ST="$BATS_TEST_TMPDIR/status.json"
}

# A status JSON whose rounds carry the blocking counts given as a JSON array,
# numbered from 1.
series() {
  jq -n --argjson s "$1" '{status: "AWAITING_FIX",
    round_changelists: [ $s | to_entries[]
      | {round: (.key + 1),
         blocking: [ range(.value) as $j | {priority: "High", dimension: "bugs", file: "a.zsh", line: $j, title: "B"} ],
         suggestions: []} ]}' > "$ST"
}

# The rung, rung_1_round and rung_2_round of the series, one line.
rung_of() {
  series "$1"
  run zsh "$S" --status "$ST"
  [ "$status" -eq 0 ]
  output="$(jq -c '[.rung, .rung_1_round, .rung_2_round]' <<<"$output")"
}

@test "a series with no reopen gives rung 0" {
  rung_of '[4,2,1,0]'
  [ "$output" = '[0,null,null]' ]
}

@test "a series with one reopen gives rung 1, reached in the reopening round" {
  rung_of '[3,0,2,1]'
  [ "$output" = '[1,3,null]' ]
}

@test "a series with two reopens gives rung 2, reached in the second reopening round" {
  rung_of '[3,0,2,0,1]'
  [ "$output" = '[2,3,5]' ]
}

@test "a non-falling step with no reopen gives rung 2, and rung 1 is reached in that same round" {
  rung_of '[3,2,2]'
  [ "$output" = '[2,3,3]' ]
  rung_of '[2,3]'
  [ "$output" = '[2,2,2]' ]
}

@test "a rise after a zero that is the run's first reopen gives rung 1, not 2" {
  rung_of '[3,0,4]'
  [ "$output" = '[1,3,null]' ]
}

@test "a clean round after a clean round is not a reopen; a rise after two clean rounds is" {
  rung_of '[0,0,0]'
  [ "$output" = '[0,null,null]' ]
  rung_of '[2,0,0,1]'
  [ "$output" = '[1,4,null]' ]
}

@test "rung 2 is reached on whichever comes first, the second reopen or the first non-falling step" {
  # the non-falling step (round 2) comes before the only reopen (round 4)
  rung_of '[2,2,0,1]'
  [ "$output" = '[2,2,2]' ]
  # the second reopen (round 5) comes before the first non-falling step (round 6)
  rung_of '[1,0,1,0,1,1]'
  [ "$output" = '[2,3,5]' ]
  # the first non-falling step (round 4) comes before any second reopen
  rung_of '[3,0,1,1,0,1]'
  [ "$output" = '[2,3,4]' ]
}

@test "a series shorter than two rounds gives rung 0" {
  rung_of '[5]'
  [ "$output" = '[0,null,null]' ]
  rung_of '[]'
  [ "$output" = '[0,null,null]' ]
}

@test "a series that reaches rung 2 and then falls to zero still reports rung 2" {
  series '[3,0,1,2,0,0]'
  run zsh "$S" --status "$ST"
  [ "$status" -eq 0 ]
  [ "$(jq -c '[.rung, .rung_1_round, .rung_2_round]' <<<"$output")" = '[2,3,4]' ]
  [ "$(jq -c '[.by_round[].rung]' <<<"$output")" = '[0,0,1,2,2,2]' ]
}

@test "by_round carries the rung in force per round, keyed by the changelist's round" {
  series '[3,0,2,0,1]'
  run zsh "$S" --status "$ST"
  [ "$status" -eq 0 ]
  [ "$(jq -c '.by_round' <<<"$output")" = '[{"round":1,"rung":0},{"round":2,"rung":0},{"round":3,"rung":1},{"round":4,"rung":1},{"round":5,"rung":2}]' ]
}

@test "a changelist with no round number is numbered by its position" {
  printf '%s\n' '{"round_changelists":[{"blocking":[{}]},{"blocking":[]},{"blocking":[{}]}]}' > "$ST"
  run zsh "$S" --status "$ST"
  [ "$status" -eq 0 ]
  [ "$(jq -c '[.rung_1_round, [.by_round[].round]]' <<<"$output")" = '[3,[1,2,3]]' ]
}

@test "a changelist's own round number is reported, not its position" {
  # a resumed run whose changelists are numbered from 4
  jq -n '{round_changelists: [
    {round: 4, blocking: [{}, {}]}, {round: 5, blocking: []},
    {round: 6, blocking: [{}]}, {round: 7, blocking: [{}]}]}' > "$ST"
  run zsh "$S" --status "$ST"
  [ "$status" -eq 0 ]
  [ "$(jq -c '[.rung, .rung_1_round, .rung_2_round, [.by_round[].round]]' <<<"$output")" = '[2,6,7,[4,5,6,7]]' ]
}

@test "the same series always gives the same output" {
  series '[2,0,3,3,0,1]'
  run zsh "$S" --status "$ST"
  [ "$status" -eq 0 ]
  local first="$output"
  run zsh "$S" --status "$ST"
  [ "$status" -eq 0 ]
  [ "$output" = "$first" ]
  [ "$(printf '%s' "$output" | grep -c '')" -eq 1 ]
}

@test "usage: --status is required, and an empty or flag-shaped value is a usage error (exit 2)" {
  run zsh "$S"
  [ "$status" -eq 2 ]
  run zsh "$S" --status
  [ "$status" -eq 2 ]
  run zsh "$S" --status ""
  [ "$status" -eq 2 ]
  run zsh "$S" --status --other
  [ "$status" -eq 2 ]
  run zsh "$S" --bogus x
  [ "$status" -eq 2 ]
  run zsh "$S" stray
  [ "$status" -eq 2 ]
}

@test "usage: a missing path or a directory is exit 2; --help exits 0" {
  run zsh "$S" --status "$BATS_TEST_TMPDIR/nope.json"
  [ "$status" -eq 2 ]
  contains "$output" "does not exist"
  run zsh "$S" --status "$BATS_TEST_TMPDIR"
  [ "$status" -eq 2 ]
  contains "$output" "is a directory"
  run zsh "$S" --help
  [ "$status" -eq 0 ]
  contains "$output" "usage: guidance-rung.zsh --status FILE"
}

@test "usage: an unreadable --status file is exit 2" {
  [ "$(id -u)" -ne 0 ] || skip "root reads a mode-000 file"
  series '[1]'
  chmod 000 "$ST"
  run zsh "$S" --status "$ST"
  chmod 600 "$ST"
  [ "$status" -eq 2 ]
  contains "$output" "not readable"
}

@test "internal: jq missing from PATH is exit 1" {
  series '[1,0]'
  mkdir -p "$BATS_TEST_TMPDIR/empty-bin"
  local zsh_bin
  zsh_bin="$(command -v zsh)"
  run env PATH="$BATS_TEST_TMPDIR/empty-bin" "$zsh_bin" "$S" --status "$ST"
  [ "$status" -eq 1 ]
  contains "$output" "jq not found"
}

@test "ARCHITECTURE.md and the telemetry how-to state the rung's rules as the script computes them" {
  local arch howto
  arch="$(tr '\n' ' ' < "$REPO_ROOT/ARCHITECTURE.md" | tr -s ' ')"
  contains "$arch" '`guidance_rung` (#3613) is `{rung, rung_1_round, rung_2_round, by_round}`, the output of `guidance-rung.zsh --status` on the same status JSON'
  contains "$arch" 'A **reopen** is a round with one or more blockers directly after a round with none; a **non-falling step** is a round whose blocking count is at or above the previous round'"'"'s, when the previous round'"'"'s was above zero.'
  contains "$arch" 'Rung 1 is reached on the first reopen, rung 2 on the second reopen or the first non-falling step, and rung 0 is neither.'
  contains "$arch" 'A rung, once reached, holds for the rest of the run, and so does every rung below it, so `rung_1_round` is never later than `rung_2_round`.'
  contains "$arch" '`rung` is the rung in force after the last round, `rung_1_round` and `rung_2_round` the round each was reached in (`null` when it was not), and `by_round` is `[{round, rung}]`, the rung in force per round, joining the findings on `round`.'
  contains "$arch" 'A run with fewer than two rounds is rung 0, and one with no round has an empty `by_round`.'
  howto="$(cat "$REPO_ROOT/docs/how-to/read-pipeline-telemetry.md")"
  contains "$howto" '| `guidance_rung` | object | `rung`, `rung_1_round`, `rung_2_round`, `by_round`; the guidance rung computed from the blocker series (rung 1 on the first reopen, rung 2 on the second reopen or the first non-falling step, 0 otherwise, never falling)'
  contains "$howto" 'reaching rung 2 also reaches rung 1, so a run whose first trigger is a non-falling step has both in that round'
}

@test "internal: an empty, non-object or multi-document status file is exit 1" {
  : > "$ST"
  run zsh "$S" --status "$ST"
  [ "$status" -eq 1 ]
  printf '[1,2]\n' > "$ST"
  run zsh "$S" --status "$ST"
  [ "$status" -eq 1 ]
  printf '{}\n{}\n' > "$ST"
  run zsh "$S" --status "$ST"
  [ "$status" -eq 1 ]
  printf '{"round_changelists":7}\n' > "$ST"
  run zsh "$S" --status "$ST"
  [ "$status" -eq 1 ]
  contains "$output" "invalid status JSON"
}
