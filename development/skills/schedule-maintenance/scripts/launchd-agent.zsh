#!/usr/bin/env zsh
# The one launchd agent per Mac that starts the nightly wave (#3217): label
# com.claude-plugins.development.maintenance, plist in ~/Library/LaunchAgents/,
# running run-wave.zsh with one StartCalendarInterval per day that is not off.
# launchd sees no `env` block of Claude Code's settings.json, so `install`
# writes CLAUDE_MAINTENANCE_WINDOWS and PATH into the plist and records the
# windows in ~/.claude/maintenance-schedule/agent.json: a changed variable takes
# effect only when `install` runs again.
#
# Usage: launchd-agent.zsh install | remove | status
#   install prints the installed windows (parse-windows.zsh's array); status
#   prints {"installed", "installed_windows", "current_windows", "agree"}.
#
# Exit codes: 0 done (status: installed and agreeing) · 1 windows refused (the parse-windows.zsh line
# kept), a failed write or load, or jq missing · 2 usage · 3 install: every day off, any agent removed;
# status: no agent · 4 status: the installed windows differ from the variable's — run install again

set -uo pipefail

usage() { print -u2 "usage: launchd-agent.zsh install | remove | status"; exit 2; }
die() { print -u2 -r -- "launchd-agent.zsh: $1"; exit 1; }

(( $# == 1 )) || usage
here="${0:A:h}"
LABEL=com.claude-plugins.development.maintenance
plist="$HOME/Library/LaunchAgents/$LABEL.plist"
state="$HOME/.claude/maintenance-schedule"
agent="$state/agent.json"
domain="gui/$(id -u)"
command -v jq >/dev/null 2>&1 || die "jq not found"

case "$1" in
  install)
    windows="$(zsh "$here/parse-windows.zsh")" || exit 1
    intervals="$(print -r -- "$windows" | jq -r '
      to_entries[] | select(.value.off | not)
      | "    <dict><key>Weekday</key><integer>\((.key + 1) % 7)</integer>"
        + "<key>Hour</key><integer>\(.value.start[0:2] | tonumber)</integer>"
        + "<key>Minute</key><integer>\(.value.start[3:5] | tonumber)</integer></dict>"')"
    [[ -n "$intervals" ]] || { zsh "$0" remove; print -u2 "launchd-agent.zsh: every day is off"; exit 3; }
    xml() { jq -rn --arg s "$1" '$s | @html'; }
    mkdir -p -- "${plist:h}" "$state/logs" 2>/dev/null || die "cannot create ${plist:h} or $state/logs"
    cat > "$plist" <<EOF || die "cannot write $plist"
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>$LABEL</string>
  <key>ProgramArguments</key>
  <array><string>/bin/zsh</string><string>$(xml "$here/run-wave.zsh")</string></array>
  <key>StartCalendarInterval</key>
  <array>
$intervals
  </array>
  <key>EnvironmentVariables</key>
  <dict>
    <key>PATH</key><string>$(xml "$PATH")</string>
    <key>CLAUDE_MAINTENANCE_WINDOWS</key><string>$(xml "${CLAUDE_MAINTENANCE_WINDOWS:-}")</string>
  </dict>
  <key>StandardOutPath</key><string>$(xml "$state/logs/launchd.log")</string>
  <key>StandardErrorPath</key><string>$(xml "$state/logs/launchd.log")</string>
</dict>
</plist>
EOF
    print -r -- "$windows" | jq -c '{windows: .}' > "$agent" || die "cannot write $agent"
    launchctl bootout "$domain/$LABEL" >/dev/null 2>&1
    launchctl bootstrap "$domain" "$plist" || { rm -f -- "$plist" "$agent"; die "launchctl could not load $plist"; }
    print -r -- "$windows"
    ;;
  remove)
    launchctl bootout "$domain/$LABEL" >/dev/null 2>&1
    rm -f -- "$plist" "$agent" || die "cannot delete $plist or $agent"
    ;;
  status)
    [[ -f "$plist" && -f "$agent" ]] || { print -r -- '{"installed":false}'; exit 3; }
    current="$(zsh "$here/parse-windows.zsh")" || exit 1
    # the source of a day does not matter, only the window launchd starts it at
    doc="$(jq -c --argjson c "$current" '
      {installed: true, installed_windows: .windows, current_windows: $c,
       agree: ((.windows | map(del(.source))) == ($c | map(del(.source))))}' "$agent" 2>/dev/null)" ||
      die "cannot read $agent"
    print -r -- "$doc"
    [[ "$(print -r -- "$doc" | jq -r .agree)" == true ]] || exit 4
    ;;
  *) usage ;;
esac
