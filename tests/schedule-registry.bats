#!/usr/bin/env bats
#
# #3217: registry.zsh keeps the checkouts this Mac maintains on a schedule, and
# launchd-agent.zsh installs the one launchd agent per Mac. HOME is a temp
# directory and launchctl a stub: no test loads a real agent. Every fixture is
# invented.

bats_require_minimum_version 1.5.0

load assertions

setup() {
  unset GIT_DIR GIT_WORK_TREE GIT_COMMON_DIR GIT_INDEX_FILE GITHUB_ACTIONS CLAUDE_MAINTENANCE_WINDOWS
  SCRIPTS="$(cd "$BATS_TEST_DIRNAME/.." && pwd)/development/skills/schedule-maintenance/scripts"
  export HOME="$BATS_TEST_TMPDIR/home"
  mkdir -p "$HOME" "$BATS_TEST_TMPDIR/bin"
  REG="$HOME/.claude/maintenance-schedule/registry.json"
  PLIST="$HOME/Library/LaunchAgents/com.claude-plugins.development.maintenance.plist"
  LAUNCHCTL_LOG="$BATS_TEST_TMPDIR/launchctl.log"
  printf '#!/bin/sh\nprintf "%%s\\n" "$*" >> "%s"\n[ "$1" != bootstrap ] || [ ! -e "%s-fails" ]\n' \
    "$LAUNCHCTL_LOG" "$LAUNCHCTL_LOG" > "$BATS_TEST_TMPDIR/bin/launchctl"
  chmod +x "$BATS_TEST_TMPDIR/bin/launchctl"
  export PATH="$BATS_TEST_TMPDIR/bin:$PATH"
}

# checkout <dir> <owner/name> [<.maintenance.yml body>]
checkout() {
  mkdir -p "$1"
  git -C "$1" init -q
  git -C "$1" remote add origin "git@github.com:$2.git"
  [ -z "${3:-}" ] || printf '%s\n' "$3" > "$1/.maintenance.yml"
}

registry() { run --separate-stderr zsh "$SCRIPTS/registry.zsh" "$@"; }
agent() { run --separate-stderr zsh "$SCRIPTS/launchd-agent.zsh" "$@"; }

@test "list is empty at first; add registers the top level with owner/name from origin; list shows it" {
  registry list
  [ "$status" -eq 0 ]
  [ "$output" = "[]" ]
  checkout "$BATS_TEST_TMPDIR/widgets" acme/widgets 'schedule: true'
  mkdir -p "$BATS_TEST_TMPDIR/widgets/src"
  registry add "$BATS_TEST_TMPDIR/widgets/src"
  [ "$status" -eq 0 ]
  local top
  top="$(cd "$BATS_TEST_TMPDIR/widgets" && pwd -P)"
  [ "$(jq -c 'map([.dir, .repo])' "$REG")" = "$(jq -nc --arg d "$top" '[[$d, "acme/widgets"]]')" ]
  [ "$(jq -r '.[0].added_at | test("^[0-9-]+T[0-9:]+Z$")' "$REG")" = true ]
  registry list
  [ "$output" = "$(jq -c . "$REG")" ]
}

@test "add twice and remove twice are idempotent, and entries keep the order they were added in" {
  checkout "$BATS_TEST_TMPDIR/a" acme/alpha 'schedule: true'
  checkout "$BATS_TEST_TMPDIR/b" acme/beta 'schedule: {days: [mon]}'
  git -C "$BATS_TEST_TMPDIR/b" remote set-url origin "https://github.com/acme/beta"
  registry add "$BATS_TEST_TMPDIR/a"
  registry add "$BATS_TEST_TMPDIR/b"
  registry add "$BATS_TEST_TMPDIR/a"
  [ "$status$output" = "0$(jq -c . "$REG")" ]
  [ "$(jq -c 'map(.repo)' "$REG")" = '["acme/alpha","acme/beta"]' ]
  registry remove "$BATS_TEST_TMPDIR/a"
  [ "$status$output" = "0$(jq -c . "$REG")" ]
  [ "$(jq -c 'map(.repo)' "$REG")" = '["acme/beta"]' ]
  registry remove "$BATS_TEST_TMPDIR/a"
  [ "$status$output" = "0$(jq -c . "$REG")" ]
  [ "$(jq -c 'map(.repo)' "$REG")" = '["acme/beta"]' ]
}

@test "a path with spaces is added and removed" {
  checkout "$BATS_TEST_TMPDIR/my repos/the widgets" acme/widgets 'schedule: true'
  registry add "$BATS_TEST_TMPDIR/my repos/the widgets"
  [ "$status" -eq 0 ]
  [ "$(jq -r '.[0].dir | endswith("/my repos/the widgets")' "$REG")" = true ]
  registry remove "$BATS_TEST_TMPDIR/my repos/the widgets"
  [ "$(jq -c . "$REG")" = "[]" ]
}

@test "add refuses, exit 3 and writing nothing, a non-checkout and a repo with no schedule, offering the short form" {
  mkdir -p "$BATS_TEST_TMPDIR/plain"
  registry add "$BATS_TEST_TMPDIR/plain"
  [ "$status" -eq 3 ]
  contains "$stderr" "is not a git checkout"
  checkout "$BATS_TEST_TMPDIR/a" acme/alpha 'primary: python'
  registry add "$BATS_TEST_TMPDIR/a"
  [ "$status" -eq 3 ]
  [ "$stderr" = 'registry.zsh: acme/alpha declares no schedule — add the short form `schedule: true`'\
' to its .maintenance.yml' ]
  [ ! -e "$REG" ]
}

@test "add passes on an invalid declaration as exit 1 with read-schedule's line" {
  checkout "$BATS_TEST_TMPDIR/a" acme/alpha $'schedule:\n  time: "02:00"'
  registry add "$BATS_TEST_TMPDIR/a"
  [ "$status" -eq 1 ]
  contains "$stderr" "schedule: time:"
  [ ! -e "$REG" ]
}

@test "a registry that is not a JSON array is an internal failure, exit 1, and is left alone" {
  mkdir -p "${REG%/*}"
  printf '{"not": "a list"}\n' > "$REG"
  registry remove /nowhere
  [ "$status" -eq 1 ]
  [ "$(cat "$REG")" = '{"not": "a list"}' ]
}

@test "install writes one start per enabled day, records the windows and loads the agent" {
  CLAUDE_MAINTENANCE_WINDOWS='mon-fri=02:00-07:00,sat=03:30-12:00,sun=off' agent install
  [ "$status" -eq 0 ]
  [ "$(printf '%s' "$output" | jq -r '.[5].start')" = "03:30" ]
  local p
  p="$(cat "$PLIST")"
  [ "$(grep -c '<key>Weekday</key>' "$PLIST")" -eq 6 ]
  contains "$p" "<key>Weekday</key><integer>6</integer><key>Hour</key><integer>3</integer><key>Minute</key><integer>30<"
  contains "$p" "<key>Weekday</key><integer>1</integer><key>Hour</key><integer>2</integer><key>Minute</key><integer>0<"
  lacks "$p" "<key>Weekday</key><integer>0</integer>"
  contains "$p" "/schedule-maintenance/scripts/run-wave.zsh</string>"
  contains "$p" "<key>CLAUDE_MAINTENANCE_WINDOWS</key><string>mon-fri=02:00-07:00,sat=03:30-12:00,sun=off<"
  contains "$p" "<key>PATH</key><string>$PATH</string>"
  [ "$(sed -n 2p "$LAUNCHCTL_LOG")" = "bootstrap gui/$(id -u) $PLIST" ]
}

@test "install installs nothing on invalid windows (exit 1, naming the day), every day off (exit 3) or a failed load" {
  CLAUDE_MAINTENANCE_WINDOWS='tue=05:00-05:00' agent install
  [ "$status" -eq 1 ]
  [ "$stderr" = "windows: tue: the cutoff equals the start" ]
  [ ! -e "$LAUNCHCTL_LOG" ]
  CLAUDE_MAINTENANCE_WINDOWS='mon-sun=off' agent install
  [ "$status" -eq 3 ]
  touch "$LAUNCHCTL_LOG-fails"
  agent install
  [ "$status" -eq 1 ]
  [ ! -e "$PLIST" ]
}

@test "status: no agent exits 3; agreeing exits 0; a changed variable exits 4 and shows both" {
  agent status
  [ "$status" -eq 3 ]
  [ "$output" = '{"installed":false}' ]
  CLAUDE_MAINTENANCE_WINDOWS='sat-sun=03:00-12:00' agent install
  CLAUDE_MAINTENANCE_WINDOWS='sat-sun=03:00-12:00' agent status
  [ "$status" -eq 0 ]
  [ "$(printf '%s' "$output" | jq -r .agree)" = true ]
  agent status
  [ "$status" -eq 4 ]
  [ "$(printf '%s' "$output" | jq -r '"\(.agree) \(.installed_windows[5].start) \(.current_windows[5].start)"')" = \
    "false 03:00 02:00" ]
  CLAUDE_MAINTENANCE_WINDOWS='tue=05:00-05:00' agent status
  [ "$status$stderr" = "1windows: tue: the cutoff equals the start" ]
  # only the source differs: an override equal to the installed default agrees
  agent install
  CLAUDE_MAINTENANCE_WINDOWS='mon=02:00-07:00' agent status
  [ "$status" -eq 0 ]
}

@test "remove unloads the agent and deletes the plist" {
  agent install
  agent remove
  [ "$status" -eq 0 ]
  [ ! -e "$PLIST" ]
  [ "$(tail -n 1 "$LAUNCHCTL_LOG")" = "bootout gui/$(id -u)/com.claude-plugins.development.maintenance" ]
  agent status
  [ "$status" -eq 3 ]
}

@test "a usage error exits 2 for both scripts" {
  local a
  for a in frobnicate add 'list extra' remove 'remove a b'; do registry $a; [ "$status" -eq 2 ]; done
  for a in '' restart; do agent $a; [ "$status" -eq 2 ]; done
}
