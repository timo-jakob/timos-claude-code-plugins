#!/usr/bin/env bats
#
# #3217: registry.zsh keeps the checkouts this Mac maintains on a schedule, and
# launchd-agent.zsh installs the one launchd agent per Mac. HOME is a temp
# directory and launchctl a stub: no test loads a real agent. Every fixture is
# invented.

bats_require_minimum_version 1.5.0

load assertions

setup() {
  unset GIT_DIR GIT_WORK_TREE GIT_COMMON_DIR GIT_INDEX_FILE GITHUB_ACTIONS CLAUDE_MAINTENANCE_WINDOWS \
    CLAUDE_MAINTENANCE_REPORT_DIR CLAUDE_MAINTENANCE_REPORT_MAIL_TO CLAUDE_MAINTENANCE_REPORT_SMTP_URL \
    CLAUDE_MAINTENANCE_REPORT_SMTP_USER CLAUDE_MAINTENANCE_REPORT_MAIL_FROM
  SCRIPTS="$(cd "$BATS_TEST_DIRNAME/.." && pwd)/development/skills/schedule-maintenance/scripts"
  export HOME="$BATS_TEST_TMPDIR/home"
  mkdir -p "$HOME" "$BATS_TEST_TMPDIR/bin" "$BATS_TEST_TMPDIR/no-jq"
  STATE="$HOME/.claude/maintenance-schedule"
  REG="$STATE/registry.json"
  AGENT="$STATE/agent.json"
  PLIST="$HOME/Library/LaunchAgents/com.claude-plugins.development.maintenance.plist"
  LAUNCHCTL_LOG="$BATS_TEST_TMPDIR/launchctl.log"
  printf '#!/bin/sh\nprintf "%%s\\n" "$*" >> "%s"\n[ "$1" != bootstrap ] || [ ! -e "%s-fails" ]\n' \
    "$LAUNCHCTL_LOG" "$LAUNCHCTL_LOG" > "$BATS_TEST_TMPDIR/bin/launchctl"
  chmod +x "$BATS_TEST_TMPDIR/bin/launchctl"
  # a PATH with no jq: only what the scripts run before their jq check
  ln -s "$(command -v id)" "$BATS_TEST_TMPDIR/no-jq/id"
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
top() { (cd "$1" && pwd -P); }

@test "list is empty at first; add registers the top level with owner/name from origin; list shows it" {
  registry list
  [ "$status" -eq 0 ]
  [ "$output" = "[]" ]
  checkout "$BATS_TEST_TMPDIR/widgets" acme/widgets 'schedule: true'
  mkdir -p "$BATS_TEST_TMPDIR/widgets/src"
  registry add "$BATS_TEST_TMPDIR/widgets/src"
  [ "$status" -eq 0 ]
  [ "$(jq -c 'map([.dir, .repo])' "$REG")" = "$(jq -nc --arg d "$(top "$BATS_TEST_TMPDIR/widgets")" '[[$d, "acme/widgets"]]')" ]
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

@test "remove finds the entry from a subdirectory, and removes a checkout that is gone" {
  checkout "$BATS_TEST_TMPDIR/a" acme/alpha 'schedule: true'
  mkdir -p "$BATS_TEST_TMPDIR/a/src"
  registry add "$BATS_TEST_TMPDIR/a"
  registry remove "$BATS_TEST_TMPDIR/a/src"
  [ "$status$(jq -c . "$REG")" = "0[]" ]
  registry add "$BATS_TEST_TMPDIR/a"
  local gone
  gone="$(top "$BATS_TEST_TMPDIR/a")"
  rm -rf "$BATS_TEST_TMPDIR/a"
  registry remove "$gone"
  [ "$status$(jq -c . "$REG")" = "0[]" ]
}

@test "one checkout per owner/name: a second live clone is refused naming the first, a gone one is replaced" {
  checkout "$BATS_TEST_TMPDIR/a" acme/alpha 'schedule: true'
  checkout "$BATS_TEST_TMPDIR/a2" acme/alpha 'schedule: true'
  registry add "$BATS_TEST_TMPDIR/a"
  local first second
  first="$(top "$BATS_TEST_TMPDIR/a")" second="$(top "$BATS_TEST_TMPDIR/a2")"
  registry add "$BATS_TEST_TMPDIR/a2"
  [ "$status" -eq 3 ]
  [ "$stderr" = "registry.zsh: acme/alpha is already maintained from $first — run disable, then enable again" ]
  [ "$(jq -c 'map([.dir, .repo])' "$REG")" = "$(jq -nc --arg d "$first" '[[$d, "acme/alpha"]]')" ]
  # disable from any clone of the repo clears its entry
  registry remove "$BATS_TEST_TMPDIR/a2"
  [ "$status$(jq -c . "$REG")" = "0[]" ]
  registry add "$BATS_TEST_TMPDIR/a"
  rm -rf "$BATS_TEST_TMPDIR/a"
  registry add "$BATS_TEST_TMPDIR/a2"
  [ "$status" -eq 0 ]
  [ "$(jq -c 'map([.dir, .repo])' "$REG")" = "$(jq -nc --arg d "$second" '[[$d, "acme/alpha"]]')" ]
}

@test "add refuses, exit 3 and writing nothing: no checkout, no owner/name origin, no schedule declared" {
  local dir want
  mkdir -p "$BATS_TEST_TMPDIR/plain"
  checkout "$BATS_TEST_TMPDIR/no-origin" acme/x 'schedule: true'
  git -C "$BATS_TEST_TMPDIR/no-origin" remote remove origin
  checkout "$BATS_TEST_TMPDIR/local" acme/x 'schedule: true'
  git -C "$BATS_TEST_TMPDIR/local" remote set-url origin file:///srv/x
  checkout "$BATS_TEST_TMPDIR/ownerless" acme/x 'schedule: true'
  git -C "$BATS_TEST_TMPDIR/ownerless" remote set-url origin git@github.com:widgets.git
  checkout "$BATS_TEST_TMPDIR/undeclared" acme/alpha 'primary: python'
  while IFS='|' read -r dir want; do
    registry add "$BATS_TEST_TMPDIR/$dir"
    [ "$status" -eq 3 ] || { printf '%s: status %s\n' "$dir" "$status" >&2; return 1; }
    contains "$stderr" "$want"
    [ ! -e "$REG" ]
  done <<'EOF'
plain|is not a git checkout
no-origin|/no-origin has no origin remote
local|registry.zsh: cannot read owner/name from the origin remote file:///srv/x
ownerless|registry.zsh: cannot read owner/name from the origin remote git@github.com:widgets
undeclared|registry.zsh: acme/alpha declares no schedule — add the short form `schedule: true` to its .maintenance.yml
EOF
}

@test "exit 1, the registry left alone: an invalid declaration, jq missing, an unreadable registry, a failed write" {
  checkout "$BATS_TEST_TMPDIR/bad" acme/alpha $'schedule:\n  time: "02:00"'
  registry add "$BATS_TEST_TMPDIR/bad"
  [ "$status" -eq 1 ]
  contains "$stderr" "schedule: time:"
  [ ! -e "$REG" ]
  run --separate-stderr env PATH="$BATS_TEST_TMPDIR/no-jq" "$(command -v zsh)" "$SCRIPTS/registry.zsh" list
  [ "$status$stderr" = "1registry.zsh: jq not found" ]
  checkout "$BATS_TEST_TMPDIR/a" acme/alpha 'schedule: true'
  mkdir -p "$STATE"
  printf '{"not": "a list"}\n' > "$REG"
  local a
  for a in "remove /nowhere" "add $BATS_TEST_TMPDIR/a" list; do
    # shellcheck disable=SC2086
    registry $a
    [ "$status$stderr" = "1registry.zsh: $REG is not a JSON array" ] || { printf '%s: %s\n' "$a" "$stderr" >&2; return 1; }
    [ "$(cat "$REG")" = '{"not": "a list"}' ]
  done
  rm -rf "$STATE"
  mkdir -p "${STATE%/*}"
  printf 'not a directory\n' > "$STATE"
  registry add "$BATS_TEST_TMPDIR/a"
  [ "$status$stderr" = "1registry.zsh: cannot write in $STATE" ]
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
  contains "$p" "<string>$SCRIPTS/run-wave.zsh</string>"
  contains "$p" "<key>CLAUDE_MAINTENANCE_WINDOWS</key><string>mon-fri=02:00-07:00,sat=03:30-12:00,sun=off<"
  contains "$p" "<key>PATH</key><string>$PATH</string>"
  contains "$p" "<key>CLAUDE_MAINTENANCE_REPORT_DIR</key><string></string>"
  contains "$p" "<key>CLAUDE_MAINTENANCE_REPORT_MAIL_TO</key><string></string>"
  contains "$p" "<key>CLAUDE_MAINTENANCE_REPORT_SMTP_URL</key><string></string>"
  contains "$p" "<key>CLAUDE_MAINTENANCE_REPORT_SMTP_USER</key><string></string>"
  contains "$p" "<key>CLAUDE_MAINTENANCE_REPORT_MAIL_FROM</key><string></string>"
  [ "$(sed -n 2p "$LAUNCHCTL_LOG")" = "bootstrap gui/$(id -u) $PLIST" ]
}

@test "install carries the report folder into the agent, escaped, since launchd sees no settings env (#3218)" {
  CLAUDE_MAINTENANCE_REPORT_DIR="$HOME/Night & Day <reports>" agent install
  [ "$status" -eq 0 ]
  contains "$(cat "$PLIST")" "<key>CLAUDE_MAINTENANCE_REPORT_DIR</key><string>$HOME/Night &amp; Day &lt;reports&gt;</string>"
}

@test "install carries the report's mail settings into the agent, escaped (#3220)" {
  CLAUDE_MAINTENANCE_REPORT_MAIL_TO=me@example.test CLAUDE_MAINTENANCE_REPORT_SMTP_URL=smtps://smtp.example.test:465 \
    CLAUDE_MAINTENANCE_REPORT_SMTP_USER='relay&<account>' CLAUDE_MAINTENANCE_REPORT_MAIL_FROM=night@example.test agent install
  [ "$status" -eq 0 ]
  local p
  p="$(cat "$PLIST")"
  contains "$p" "<key>CLAUDE_MAINTENANCE_REPORT_MAIL_TO</key><string>me@example.test</string>"
  contains "$p" "<key>CLAUDE_MAINTENANCE_REPORT_SMTP_URL</key><string>smtps://smtp.example.test:465</string>"
  contains "$p" "<key>CLAUDE_MAINTENANCE_REPORT_SMTP_USER</key><string>relay&amp;&lt;account&gt;</string>"
  contains "$p" "<key>CLAUDE_MAINTENANCE_REPORT_MAIL_FROM</key><string>night@example.test</string>"
}

@test "install, exit 1: invalid windows, jq missing, a failed write and a failed load; remove: a failed delete" {
  local case want
  while IFS='|' read -r case want; do
    rm -rf "$HOME" "$LAUNCHCTL_LOG" "$LAUNCHCTL_LOG-fails"
    mkdir -p "$HOME"
    case "$case" in
      windows) export CLAUDE_MAINTENANCE_WINDOWS='tue=05:00-05:00' ;;
      no-jq) ;;
      no-dir) printf 'x' > "$HOME/Library" ;;
      plist) mkdir -p "$PLIST" ;;
      agent) mkdir -p "$AGENT" ;;
      load) touch "$LAUNCHCTL_LOG-fails" ;;
    esac
    if [ "$case" = no-jq ]; then
      run --separate-stderr env PATH="$BATS_TEST_TMPDIR/no-jq" "$(command -v zsh)" "$SCRIPTS/launchd-agent.zsh" install
    else
      agent install
    fi
    unset CLAUDE_MAINTENANCE_WINDOWS
    [ "$status" -eq 1 ] || { printf '%s: status %s\n' "$case" "$status" >&2; return 1; }
    contains "$stderr" "$want"
    [ ! -f "$PLIST" ]
    [ ! -f "$AGENT" ]
    if [ "$case" != load ]; then lacks "$(cat "$LAUNCHCTL_LOG" 2>/dev/null)" bootstrap; fi
  done <<EOF
windows|windows: tue: the cutoff equals the start
no-jq|launchd-agent.zsh: jq not found
no-dir|launchd-agent.zsh: cannot create $HOME/Library/LaunchAgents or $STATE/logs
plist|launchd-agent.zsh: cannot write $PLIST
agent|launchd-agent.zsh: cannot write $AGENT
load|launchd-agent.zsh: launchctl could not load $PLIST
EOF
  agent remove
  [ "$status" -eq 0 ]
  mkdir -p "$AGENT"
  agent remove
  [ "$status" -eq 1 ]
  contains "$stderr" "launchd-agent.zsh: cannot delete $PLIST or $AGENT"
}

@test "install with every day off removes an installed agent, exit 3" {
  agent install
  [ -f "$PLIST" ]
  CLAUDE_MAINTENANCE_WINDOWS='mon-sun=off' agent install
  [ "$status$stderr" = "3launchd-agent.zsh: every day is off" ]
  [ ! -e "$PLIST" ]
  [ ! -e "$AGENT" ]
  [ "$(tail -n 1 "$LAUNCHCTL_LOG")" = "bootout gui/$(id -u)/com.claude-plugins.development.maintenance" ]
}

@test "status: no agent exits 3; agreeing exits 0; a changed variable exits 4 and shows both" {
  agent status
  [ "$status" -eq 3 ]
  [ "$output" = '{"installed":false}' ]
  CLAUDE_MAINTENANCE_WINDOWS='sat-sun=03:00-12:00' agent install
  CLAUDE_MAINTENANCE_WINDOWS='sat-sun=03:00-12:00' agent status
  [ "$status" -eq 0 ]
  [ "$(printf '%s' "$output" | jq -r '"\(.installed) \(.agree) \(.program_current) \(.program)"')" = \
    "true true true $SCRIPTS/run-wave.zsh" ]
  agent status
  [ "$status" -eq 4 ]
  [ "$stderr" = "launchd-agent.zsh: the installed windows differ from CLAUDE_MAINTENANCE_WINDOWS — run enable again" ]
  [ "$(printf '%s' "$output" | jq -r '"\(.agree) \(.installed_windows[5].start) \(.current_windows[5].start)"')" = \
    "false 03:00 02:00" ]
  CLAUDE_MAINTENANCE_WINDOWS='tue=05:00-05:00' agent status
  [ "$status$stderr" = "1windows: tue: the cutoff equals the start" ]
  # only the source differs: an override equal to the installed default agrees
  agent install
  CLAUDE_MAINTENANCE_WINDOWS='mon=02:00-07:00' agent status
  [ "$status" -eq 0 ]
  # a changed report folder is drift too, and status names the folder the agent writes to (#3218)
  CLAUDE_MAINTENANCE_REPORT_DIR="$HOME/new" agent status
  [ "$status$stderr" = "4launchd-agent.zsh: the installed report folder differs from CLAUDE_MAINTENANCE_REPORT_DIR — run enable again" ]
  [ "$(printf '%s' "$output" | jq -r '"\(.report_dir_agrees) [\(.installed_report_dir)] \(.current_report_dir)"')" = "false [$HOME/Documents/Maintenance Reports] $HOME/new" ]
  # only the spelling differs: the default folder named outright agrees with an unset install
  CLAUDE_MAINTENANCE_REPORT_DIR="$HOME/Documents/Maintenance Reports" agent status
  [ "$status" -eq 0 ]
  # install records the report folder, and status reads it back
  CLAUDE_MAINTENANCE_REPORT_DIR="$HOME/r" agent install
  [ "$(jq -r .report_dir "$AGENT")" = "$HOME/r" ]
  CLAUDE_MAINTENANCE_REPORT_DIR="$HOME/r" agent status
  [ "$status" -eq 0 ]
  [ "$(printf '%s' "$output" | jq -r '"\(.report_dir_agrees) \(.installed_report_dir)"')" = "true $HOME/r" ]
  # a leading ~/ names the folder under $HOME, as build-nightly-report.zsh resolves it
  CLAUDE_MAINTENANCE_REPORT_DIR='~/r' agent install
  CLAUDE_MAINTENANCE_REPORT_DIR="$HOME/r" agent status
  [ "$status $(printf '%s' "$output" | jq -r .installed_report_dir)" = "0 $HOME/r" ]
}

@test "status exits 4 when the agent runs another version's run-wave.zsh, or one that is gone" {
  local old="$BATS_TEST_TMPDIR/cache/development/1.0.0/run-wave.zsh" p
  mkdir -p "${old%/*}"
  touch "$old"
  agent install
  for p in "$old" "$BATS_TEST_TMPDIR/cache/development/0.9.0/run-wave.zsh"; do
    sed "s|<string>/bin/zsh</string><string>[^<]*</string>|<string>/bin/zsh</string><string>$p</string>|" \
      "$PLIST" > "$PLIST.new"
    mv "$PLIST.new" "$PLIST"
    agent status
    [ "$status" -eq 4 ] || { printf '%s: status %s\n' "$p" "$status" >&2; return 1; }
    [ "$stderr" = "launchd-agent.zsh: the agent runs $p, not $SCRIPTS/run-wave.zsh — run enable again" ]
    [ "$(printf '%s' "$output" | jq -r '"\(.program_current) \(.agree) \(.program)"')" = "false true $p" ]
  done
  agent install
  agent status
  [ "$status" -eq 0 ]
}

@test "status on an unreadable agent.json exits 1" {
  agent install
  printf 'not json\n' > "$AGENT"
  agent status
  [ "$status$stderr" = "1launchd-agent.zsh: cannot read $AGENT" ]
  [ -z "$output" ]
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
  # shellcheck disable=SC2086
  for a in frobnicate add 'list extra' remove 'remove a b'; do registry $a; [ "$status" -eq 2 ]; done
  # shellcheck disable=SC2086
  for a in '' restart; do agent $a; [ "$status" -eq 2 ]; done
}
