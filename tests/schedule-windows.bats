#!/usr/bin/env bats
#
# #3217: parse-windows.zsh reads this Mac's working windows from
# CLAUDE_MAINTENANCE_WINDOWS — default 02:00 to 07:00 on every day, a day can be
# off, a window may cross midnight, and a bad window is refused naming its day.

bats_require_minimum_version 1.5.0

load assertions

setup() {
  unset GIT_DIR GIT_WORK_TREE GIT_COMMON_DIR GIT_INDEX_FILE GITHUB_ACTIONS CLAUDE_MAINTENANCE_WINDOWS
  PARSE="$(cd "$BATS_TEST_DIRNAME/.." && pwd)/development/skills/schedule-maintenance/scripts/parse-windows.zsh"
  [ -x "$PARSE" ]
}

windows() {
  run --separate-stderr env CLAUDE_MAINTENANCE_WINDOWS="$1" zsh "$PARSE"
}

# one day's window as `start-cutoff-off-source`
day() {
  printf '%s' "$output" | jq -r --arg d "$1" '.[] | select(.day == $d) | "\(.start)-\(.cutoff)-\(.off)-\(.source)"'
}

@test "unset or empty: seven days, mon to sun, each 02:00 to 07:00 from the default" {
  run --separate-stderr zsh "$PARSE"
  [ "$status" -eq 0 ]
  [ "$(printf '%s' "$output" | jq -c 'map(.day)')" = '["mon","tue","wed","thu","fri","sat","sun"]' ]
  [ "$(printf '%s' "$output" | jq -c 'map("\(.start)-\(.cutoff)-\(.off)-\(.source)") | unique')" = \
    '["02:00-07:00-false-default"]' ]
  windows ''
  [ "$(day sun)" = "02:00-07:00-false-default" ]
}

@test "a weekday and weekend split gives each range its window, as an override" {
  windows 'mon-fri=02:00-07:00,sat-sun=03:00-12:00'
  [ "$status" -eq 0 ]
  [ "$(day mon)" = "02:00-07:00-false-override" ]
  [ "$(day fri)" = "02:00-07:00-false-override" ]
  [ "$(day sat)" = "03:00-12:00-false-override" ]
  [ "$(day sun)" = "03:00-12:00-false-override" ]
}

@test "a single-day override changes that day and every other day keeps the default" {
  windows ' thu=01:30-05:45 '
  [ "$status" -eq 0 ]
  [ "$(day thu)" = "01:30-05:45-false-override" ]
  [ "$(day wed)" = "02:00-07:00-false-default" ]
  [ "$(day fri)" = "02:00-07:00-false-default" ]
}

@test "off switches a day off with no start and no cutoff" {
  windows 'wed=off'
  [ "$status" -eq 0 ]
  [ "$(day wed)" = "null-null-true-override" ]
}

@test "a window across midnight belongs to the day it starts, ending at the next day's start" {
  windows 'fri=22:00-02:00'
  [ "$status" -eq 0 ]
  [ "$(day fri)" = "22:00-02:00-false-override" ]
  [ "$(day sat)" = "02:00-07:00-false-default" ]
  # running past an off day's start is no overlap
  windows 'fri=22:00-06:00,sat=off'
  [ "$status" -eq 0 ]
  [ "$(day fri)" = "22:00-06:00-false-override" ]
}

@test "refused, exit 1, naming the day: each problem; jq missing exits 1; any argument is a usage error, exit 2" {
  local spec want
  while IFS='|' read -r spec want; do
    windows "$spec"
    [ "$status" -eq 1 ] || { printf 'spec %s: status %s\n' "$spec" "$status" >&2; return 1; }
    [ "$stderr" = "$want" ] || { printf 'spec %s: stderr %s\n' "$spec" "$stderr" >&2; return 1; }
    [ -z "$output" ]
  done <<'EOF'
mon=02:00-02:00|windows: mon: the cutoff equals the start
mon=02:00-07:00,mon-tue=off|windows: mon: named more than once
fri=22:00-06:00|windows: fri: the window to 06:00 runs past sat's start at 02:00
sun=23:00-03:00|windows: sun: the window to 03:00 runs past mon's start at 02:00
moon=02:00-07:00|windows: moon: not a day or a range in week order — use mon … sun or a range such as mon-fri
fri-mon=off|windows: fri-mon: not a day or a range in week order — use mon … sun or a range such as mon-fri
tue=24:00-07:00|windows: tue: 24:00 is not a time HH:MM
tue=02:00|windows: tue: 02:00 is not HH:MM-HH:MM or off
nightly|windows: nightly: cannot read the entry — use <days>=HH:MM-HH:MM or <days>=off
EOF
  mkdir -p "$BATS_TEST_TMPDIR/no-jq"
  run --separate-stderr env PATH="$BATS_TEST_TMPDIR/no-jq" "$(command -v zsh)" "$PARSE"
  [ "$status$stderr" = "1parse-windows.zsh: jq not found" ]
  run --separate-stderr zsh "$PARSE" --windows x
  [ "$status" -eq 2 ]
}
