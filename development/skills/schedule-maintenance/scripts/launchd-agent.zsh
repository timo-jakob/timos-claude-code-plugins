#!/usr/bin/env zsh
# The one launchd agent per Mac that starts the nightly wave (#3217): label
# com.claude-plugins.development.maintenance, plist in ~/Library/LaunchAgents/,
# running run-wave.zsh with one StartCalendarInterval per day that is not off.
# launchd sees no `env` block of Claude Code's settings.json, so `install`
# writes CLAUDE_MAINTENANCE_WINDOWS, CLAUDE_MAINTENANCE_REPORT_DIR (#3218), the
# report's mail settings CLAUDE_MAINTENANCE_REPORT_MAIL_TO, _SMTP_URL, _SMTP_USER
# and _MAIL_FROM (#3220, empty when unset) and PATH into the plist and records the windows and the report folder in
# ~/.claude/maintenance-schedule/agent.json: a changed variable takes effect only
# when `install` runs again.
#
# Usage: launchd-agent.zsh install | remove | status
#   install prints the installed windows (parse-windows.zsh's array); status
#   prints {"installed", "program", "program_current", "installed_windows",
#   "current_windows", "agree", "installed_report_dir", "current_report_dir",
#   "report_dir_agrees"} (each report folder is the folder its value names, as
#   build-nightly-report.zsh resolves it: an empty value, or an agent.json from
#   before #3218, names the default): `program` is the run-wave.zsh the plist starts,
#   pinned to the plugin version that installed it, and `program_current` says
#   whether it is this version's (a plugin update or a removed version leaves it not).
#
# Exit codes: 0 done (status: installed, current and agreeing) · 1 windows refused (the parse-windows.zsh
# line kept), a failed write, load or delete, an unreadable agent.json, or jq missing · 2 usage ·
# 3 install: every day off, any agent removed; status: no agent · 4 status: the installed windows or
# report folder differ from the variable's, or the agent runs a run-wave.zsh that is not this version's or is gone — one
# stderr line per cause, each ending "run enable again"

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
xml() { jq -rn --arg s "$1" '$s | @html'; }

case "$1" in
  install)
    windows="$(zsh "$here/parse-windows.zsh")" || exit 1
    intervals="$(print -r -- "$windows" | jq -r '
      to_entries[] | select(.value.off | not)
      | "    <dict><key>Weekday</key><integer>\((.key + 1) % 7)</integer>"
        + "<key>Hour</key><integer>\(.value.start[0:2] | tonumber)</integer>"
        + "<key>Minute</key><integer>\(.value.start[3:5] | tonumber)</integer></dict>"')"
    [[ -n "$intervals" ]] || { zsh "$0" remove; print -u2 "launchd-agent.zsh: every day is off"; exit 3; }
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
    <key>CLAUDE_MAINTENANCE_REPORT_DIR</key><string>$(xml "${CLAUDE_MAINTENANCE_REPORT_DIR:-}")</string>
    <key>CLAUDE_MAINTENANCE_REPORT_MAIL_TO</key><string>$(xml "${CLAUDE_MAINTENANCE_REPORT_MAIL_TO:-}")</string>
    <key>CLAUDE_MAINTENANCE_REPORT_SMTP_URL</key><string>$(xml "${CLAUDE_MAINTENANCE_REPORT_SMTP_URL:-}")</string>
    <key>CLAUDE_MAINTENANCE_REPORT_SMTP_USER</key><string>$(xml "${CLAUDE_MAINTENANCE_REPORT_SMTP_USER:-}")</string>
    <key>CLAUDE_MAINTENANCE_REPORT_MAIL_FROM</key><string>$(xml "${CLAUDE_MAINTENANCE_REPORT_MAIL_FROM:-}")</string>
  </dict>
  <key>StandardOutPath</key><string>$(xml "$state/logs/launchd.log")</string>
  <key>StandardErrorPath</key><string>$(xml "$state/logs/launchd.log")</string>
</dict>
</plist>
EOF
    print -r -- "$windows" | jq -c --arg r "${CLAUDE_MAINTENANCE_REPORT_DIR:-}" '{windows: ., report_dir: $r}' > "$agent" || { rm -f -- "$plist"; die "cannot write $agent"; }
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
    program="$(sed -n 's|.*<string>/bin/zsh</string><string>\(.*\)</string></array>.*|\1|p' "$plist")"
    installed_r="$(jq -r '.report_dir // ""' "$agent" 2>/dev/null)" || die "cannot read $agent"
    # the folder a value names, as build-nightly-report.zsh resolves it
    folder() { local d="${1:-$HOME/Documents/Maintenance Reports}"; [[ "$d" != "~" && "$d" != "~/"* ]] || d="$HOME${d#\~}"
      [[ "$d" == /* ]] || d="$HOME/$d"; print -r -- "${d:a}"; }
    # the source of a day does not matter, only the window launchd starts it at;
    # the spelling of a report folder does not matter, only the folder it names
    doc="$(jq -c --argjson c "$current" --arg p "$program" --arg w "$(xml "$here/run-wave.zsh")" \
      --arg fi "$(folder "$installed_r")" --arg fc "$(folder "${CLAUDE_MAINTENANCE_REPORT_DIR:-}")" '
      {installed: true, program: $p, program_current: ($p == $w), installed_windows: .windows,
       current_windows: $c, agree: ((.windows | map(del(.source))) == ($c | map(del(.source)))),
       installed_report_dir: $fi, current_report_dir: $fc, report_dir_agrees: ($fi == $fc)}' \
      "$agent" 2>/dev/null)" || die "cannot read $agent"
    print -r -- "$doc"
    rc=0
    [[ "$(print -r -- "$doc" | jq -r .program_current)" == true ]] || {
      print -u2 -r -- "launchd-agent.zsh: the agent runs ${program:-nothing}, not $here/run-wave.zsh — run enable again"
      rc=4; }
    [[ "$(print -r -- "$doc" | jq -r .agree)" == true ]] || {
      print -u2 "launchd-agent.zsh: the installed windows differ from CLAUDE_MAINTENANCE_WINDOWS — run enable again"
      rc=4; }
    [[ "$(print -r -- "$doc" | jq -r .report_dir_agrees)" == true ]] || {
      print -u2 "launchd-agent.zsh: the installed report folder differs from CLAUDE_MAINTENANCE_REPORT_DIR — run enable again"
      rc=4; }
    exit $rc
    ;;
  *) usage ;;
esac
