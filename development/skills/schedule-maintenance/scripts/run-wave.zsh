#!/usr/bin/env zsh
# The nightly maintenance wave (#3217), the program the launchd agent starts —
# armed by a human's /development:schedule-maintenance enable, never by a
# Claude session. State lives in ~/.claude/maintenance-schedule/.
#
# 1. The window: today's once its start has passed on the wall clock, else
#    yesterday's (crossing midnight, or a start missed in sleep). Its cutoff is
#    computed once, as an absolute instant. A window a wave already started is
#    never started again, so a daylight-saving night runs exactly once.
# 2. The lock wave.lock ({"pid", "started_at"}): held by a live pid for under a
#    day, every due repo is `skipped-running`; otherwise it is taken over.
# 3. The registry, in order, one repo at a time. Due: `schedule:` enabled and listing the window's
#    day, read before the checkout is updated. Reached at or after the cutoff: `outside-window`. A
#    gone or dirty checkout, one not on its default branch, a failed git fetch, a branch unable to
#    fast-forward, or a failed token mint: `could-not-start`. Otherwise a headless Claude Code session runs
#    `/development:maintenance --scheduled` in the checkout, with MAINTENANCE_CUTOFF_EPOCH and
#    MAINTENANCE_RUN_DIR (runs/<window date>/) exported; ending without writing its record is
#    `could-not-start`. Records go through write-run-record.zsh; the log is logs/<date>.log.
# 4. The report: once the window is chosen and is not one a wave already started, every exit
#    builds the night's HTML report from runs/<window date>/ with build-nightly-report.zsh
#    (#3218) — a night where nothing could start, a skipped-running wave and a wave stopped by
#    SIGTERM, SIGHUP or SIGINT included — and logs
#    its path, or why there is none; it never changes the wave's exit code.
# 5. The mail (#3220): a built report goes to send-nightly-report.zsh, which sends nothing and
#    prints nothing unless CLAUDE_MAINTENANCE_REPORT_MAIL_TO is set; a send is logged as
#    "mail: …", a failed one as "no mail: <reason>", and neither changes the exit code.
#
# Usage: run-wave.zsh   (no arguments). Environment: CLAUDE_MAINTENANCE_WINDOWS;
#   MAINTENANCE_NOW_FILE, for tests, a file whose epoch is the clock each time
#   the wave reads it; MAINTENANCE_MINT_TOKEN, the mint script (default
#   maintenance/scripts/mint-maintenance-token.zsh).
#
# Exit codes: 0 the wave ran, skipped or had no window · 1 the windows refused,
# the registry unreadable or no log directory · 2 usage, or a clock file that
# holds no epoch · 143, 129, 130 stopped by SIGTERM, SIGHUP, SIGINT

set -uo pipefail
zmodload zsh/datetime
export LC_ALL=C

(( $# == 0 )) || { print -u2 "usage: run-wave.zsh   (no arguments)"; exit 2; }
here="${0:A:h}"
maint="$here/../../maintenance/scripts"
mint="${MAINTENANCE_MINT_TOKEN:-$maint/mint-maintenance-token.zsh}"
state="$HOME/.claude/maintenance-schedule"
lock="$state/wave.lock"

clock() {
  if [[ -n "${MAINTENANCE_NOW_FILE:-}" ]]; then print -r -- "$(<"$MAINTENANCE_NOW_FILE")"
  else print -r -- "$EPOCHSECONDS"; fi
}
now="$(clock 2>/dev/null)"
[[ "$now" == <-> ]] || { print -u2 "run-wave.zsh: MAINTENANCE_NOW_FILE holds no epoch"; exit 2; }
mkdir -p -- "$state/logs" 2>/dev/null || { print -u2 "run-wave.zsh: cannot create $state/logs"; exit 1; }
log="$state/logs/$(strftime %Y-%m-%d "$now").log"
say() { print -r -- "$(strftime %Y-%m-%dT%H:%M:%S "$(clock)") $*" >> "$log"; }

windows="$(zsh "$here/parse-windows.zsh" 2>&1)" || { say "no wave: $windows"; exit 1; }
noon() { strftime -r '%Y-%m-%d %H:%M' "$1 12:00"; }
day_of() { print -r -- "${(L)$(strftime %a "$(noon "$1")")}"; }
shift_day() { strftime %Y-%m-%d $(( $(noon "$1") + $2 * 86400 )); }
window_of() {
  print -r -- "$windows" | jq -r --arg d "$(day_of "$1")" \
    '.[] | select(.day == $d) | if .off then "off" else "\(.start) \(.cutoff)" end'
}

# 1. the window
today="$(strftime %Y-%m-%d "$now")" wdate="" w=""
w="$(window_of "$today")"
if [[ "$w" != off && ! "$(strftime %H:%M "$now")" < "${w% *}" ]]; then
  wdate="$today"
else
  wdate="$(shift_day "$today" -1)"
  w="$(window_of "$wdate")"
  [[ "$w" != off ]] || { say "no window has started; nothing to do"; exit 0; }
fi
start="${w% *}" cut="${w#* }" cdate="$wdate"
[[ "$cut" > "$start" ]] || cdate="$(shift_day "$wdate" 1)"
cutoff="$(strftime -r '%Y-%m-%d %H:%M' "$cdate $cut")"
wday="$(day_of "$wdate")"

# 2. one wave per window
[[ "$(cat -- "$state/last-wave" 2>/dev/null)" != "$wdate" ]] ||
  { say "a wave already started for the $wdate window; nothing to do"; exit 0; }

export MAINTENANCE_RUN_DIR="$state/runs/$wdate"
record() {  # <repo> <outcome> <reason>
  say "$1: $2 — $3"
  zsh "$maint/write-run-record.zsh" --repo "$1" --outcome "$2" --reason "$3" >/dev/null ||
    say "$1: the record could not be written"
}
report() {  # the night's report (#3218), from whatever records the window has, then its mail (#3220);
  local out mail    # neither ever changes the exit
  if out="$(zsh "$here/build-nightly-report.zsh" "$MAINTENANCE_RUN_DIR" --date "$wdate" 2>&1)"; then
    say "report: ${out//$'\n'/ }"
    if mail="$(zsh "$here/send-nightly-report.zsh" "${out##*$'\n'}" 2>&1)"; then
      [[ -z "$mail" ]] || say "mail: ${mail//$'\n'/ }"
    else
      say "no mail: ${mail//$'\n'/ }"
    fi
  else
    say "no report: ${out//$'\n'/ }"
  fi
}
trap report EXIT
# zsh skips the EXIT trap when an untrapped signal kills it; launchd's SIGTERM (bootout, logout,
# shutdown) must still build the report, so a signal becomes an ordinary exit
trap 'exit 143' TERM; trap 'exit 129' HUP; trap 'exit 130' INT

registry="$(zsh "$here/registry.zsh" list 2>&1)" || { say "no wave: $registry"; exit 1; }
due=()
while IFS=$'\t' read -r dir repo; do
  [[ -n "$dir" ]] || continue
  [[ -d "$dir" ]] || { due+=("$dir" "$repo" "the checkout $dir is gone"); continue; }
  if ! schedule="$(zsh "$maint/read-schedule.zsh" --repo-dir "$dir" 2>&1)"; then
    due+=("$dir" "$repo" "the schedule could not be read: ${schedule//$'\n'/ }")
  elif jq -e --arg d "$wday" '.enabled and (.days | index([$d]) != null)' <<<"$schedule" >/dev/null; then
    due+=("$dir" "$repo" "")
  fi
done < <(print -r -- "$registry" | jq -r '.[] | [.dir, .repo] | @tsv')

# 3. the lock
take_lock() { ( set -o noclobber; print -r -- "{\"pid\":$$,\"started_at\":$now}" > "$lock" ) 2>/dev/null; }
if ! take_lock; then
  read -r holder since < <(jq -r '"\(.pid) \(.started_at)"' "$lock" 2>/dev/null)
  if [[ "$holder" == <-> && "$since" == <-> ]] && (( now - since < 86400 )) && kill -0 "$holder" 2>/dev/null; then
    for dir repo problem in "${due[@]}"; do
      record "$repo" skipped-running "the wave of pid $holder is still running"
    done
    exit 0
  fi
  say "taking over the lock left by a wave that is gone (pid ${holder:-unknown})"
  rm -f -- "$lock"
  take_lock || { say "no wave: another wave took the lock first"; exit 0; }
fi
trap 'report; rm -f -- "$lock"' EXIT
print -r -- "$wdate" > "$state/last-wave"
say "wave for the $wdate window ($wday $start-$cut), $(( ${#due} / 3 )) repo(s) due"

# 4. the repos, one after another
preflight() {  # <dir>; prints the reason it cannot start
  local dir="$1" out branch tokfile
  out="$(git -C "$dir" status --porcelain 2>/dev/null)" || { print -r -- "git status failed in $dir"; return 1; }
  [[ -z "$out" ]] || { print -r -- "the checkout has uncommitted changes"; return 1; }
  branch="$(git -C "$dir" symbolic-ref --short refs/remotes/origin/HEAD 2>/dev/null)"
  branch="${branch#origin/}"
  [[ -n "$branch" ]] || { print -r -- "the default branch is unknown: origin/HEAD is not set"; return 1; }
  [[ "$(git -C "$dir" symbolic-ref --short -q HEAD)" == "$branch" ]] ||
    { print -r -- "the checkout is not on $branch"; return 1; }
  git -C "$dir" fetch -q origin "$branch" >/dev/null 2>"$state/.fetch.err" ||
    { print -r -- "git fetch failed: $(head -n 1 "$state/.fetch.err")"; return 1; }
  git -C "$dir" merge -q --ff-only "origin/$branch" >/dev/null 2>&1 ||
    { print -r -- "$branch cannot fast-forward to origin/$branch"; return 1; }
  tokfile="$(cd -- "$dir" && zsh "$mint" 2>"$state/.mint.err")" || {
    print -r -- "the token mint failed: $(head -n 1 "$state/.mint.err")"; return 1; }
  rm -f -- "$tokfile" "$state/.mint.err" "$state/.fetch.err"
}

for dir repo problem in "${due[@]}"; do
  if (( $(clock) >= cutoff )); then
    record "$repo" outside-window "reached at $(strftime %H:%M "$(clock)"), at or after the cutoff $cut"
  elif [[ -n "$problem" ]]; then
    record "$repo" could-not-start "$problem"
  elif ! problem="$(preflight "$dir")"; then
    record "$repo" could-not-start "$problem"
  else
    rm -f -- "${rf::=$MAINTENANCE_RUN_DIR/${repo%%/*}__${repo#*/}.json}"  # only this session's record counts
    say "$repo: starting the scheduled maintenance session"
    ( cd -- "$dir" && MAINTENANCE_CUTOFF_EPOCH="$cutoff" \
        claude -p "/development:maintenance --scheduled" ) >> "$log" 2>&1
    rc=$?
    [[ -f "$rf" ]] || record "$repo" could-not-start "the session ended (exit $rc) without writing its record; see $log"
  fi
done
say "wave for the $wdate window done"
