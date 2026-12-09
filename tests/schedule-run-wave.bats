#!/usr/bin/env bats
#
# #3217: run-wave.zsh, the program the launchd agent starts. HOME is a temp
# directory, `claude` and the token mint are stubs, and the clock is the file
# MAINTENANCE_NOW_FILE names, which the session stub can advance. Every fixture
# is invented.

bats_require_minimum_version 1.5.0

load assertions

setup() {
  unset GIT_DIR GIT_WORK_TREE GIT_COMMON_DIR GIT_INDEX_FILE GITHUB_ACTIONS CLAUDE_MAINTENANCE_WINDOWS \
    CLAUDE_MAINTENANCE_REPORT_DIR CLAUDE_MAINTENANCE_REPORT_MAIL_TO CLAUDE_MAINTENANCE_REPORT_SMTP_URL \
    CLAUDE_MAINTENANCE_REPORT_SMTP_USER CLAUDE_MAINTENANCE_REPORT_MAIL_FROM
  ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  WAVE="$ROOT/development/skills/schedule-maintenance/scripts/run-wave.zsh"
  export HOME="$BATS_TEST_TMPDIR/home" TZ=UTC
  STATE="$HOME/.claude/maintenance-schedule"
  BIN="$BATS_TEST_TMPDIR/bin"
  CALLS="$BATS_TEST_TMPDIR/claude.log"
  mkdir -p "$STATE" "$BIN"
  NOW="$BATS_TEST_TMPDIR/now"
  # the session stub logs its start and end, copies the lock it sees and the pid
  # of the run-wave.zsh process above it (the topmost, not a forked subshell),
  # writes a completed record unless NO_RECORD is set, moves the clock to
  # ADVANCE_TO when that is set, and sends the lock's pid the signal KILL_WAVE names
  cat > "$BIN/claude" <<EOF
#!/bin/sh
printf 'start %s %s|%s|%s|%s\n' "\$(basename "\$PWD")" "\$1" "\$2" \
  "\$MAINTENANCE_CUTOFF_EPOCH" "\$MAINTENANCE_RUN_DIR" >> "$CALLS"
cp "$STATE/wave.lock" "$BATS_TEST_TMPDIR/lock-seen"
p=\$PPID
while [ "\${p:-1}" -gt 1 ]; do
  case "\$(ps -o args= -p "\$p")" in *run-wave.zsh*) printf '%s' "\$p" > "$BATS_TEST_TMPDIR/wave-pid" ;; esac
  p="\$(ps -o ppid= -p "\$p" | tr -d ' ')"
done
sleep 0.2
[ -n "\${NO_RECORD:-}" ] || zsh "$ROOT/development/skills/maintenance/scripts/write-run-record.zsh" \
  --repo "acme/\$(basename "\$PWD")" --outcome completed >/dev/null
[ -z "\${ADVANCE_TO:-}" ] || printf '%s' "\$ADVANCE_TO" > "$NOW"
[ -z "\${KILL_WAVE:-}" ] || kill -"\$KILL_WAVE" "\$(jq -r .pid "$STATE/wave.lock")"
printf 'end %s\n' "\$(basename "\$PWD")" >> "$CALLS"
EOF
  cat > "$BIN/mint" <<EOF
#!/bin/sh
if [ "\$(cat "$BATS_TEST_TMPDIR/mint-fails" 2>/dev/null)" = "\$(basename "\$PWD")" ]; then
  echo "Keychain is locked" >&2; exit 1
fi
f="\$(mktemp)"; printf 'token' > "\$f"; echo "\$f"
EOF
  chmod +x "$BIN/claude" "$BIN/mint"
  export PATH="$BIN:$PATH" MAINTENANCE_MINT_TOKEN="$BIN/mint"
  printf '[]' > "$STATE/registry.json"
}

# repo <name> <.maintenance.yml body>: a clone of a bare origin, registered as acme/<name>
repo() {
  local bare="$BATS_TEST_TMPDIR/origin/$1.git" seed="$BATS_TEST_TMPDIR/seed-$1"
  git init -q -b main "$seed"
  printf '%s\n' "$2" > "$seed/.maintenance.yml"
  git -C "$seed" add .maintenance.yml
  git -C "$seed" -c user.name=t -c user.email=t@example.invalid commit -q -m seed
  git clone -q --bare "$seed" "$bare"
  git clone -q "$bare" "$BATS_TEST_TMPDIR/$1"
  jq -c --arg d "$BATS_TEST_TMPDIR/$1" --arg r "acme/$1" '. + [{dir: $d, repo: $r, added_at: "2026-11-01T00:00:00Z"}]' \
    "$STATE/registry.json" > "$STATE/r.json"
  mv "$STATE/r.json" "$STATE/registry.json"
}

# epoch "<YYYY-MM-DD HH:MM>" [<TZ>]: that wall-clock time as an epoch
epoch() {
  TZ="${2:-UTC}" zsh -c 'zmodload zsh/datetime; strftime -r "%Y-%m-%d %H:%M" "$1"' _ "$1"
}

# wave <epoch>: a wave whose clock reads <epoch> until the session stub moves it
wave() {
  printf '%s' "$1" > "$NOW"
  run --separate-stderr env MAINTENANCE_NOW_FILE="$NOW" zsh "$WAVE"
}

# advance_origin <name>: a new commit on the bare origin's main
advance_origin() (
  export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@x GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@x
  o="$BATS_TEST_TMPDIR/origin/$1.git"
  git -C "$o" update-ref refs/heads/main "$(git -C "$o" commit-tree -p main -m up 'main^{tree}')"
)

# outcome <name> [<window date>]: the record's outcome and reason
outcome() {
  jq -r '"\(.outcome): \(.reason)"' "$STATE/runs/${2:-2026-11-30}/acme__$1.json"
}

# 2026-11-30 is a Monday.

@test "two due repos run in registry order, one after the other, each as a scheduled session" {
  repo alpha 'schedule: true'
  repo beta 'schedule: true'
  wave "$(epoch '2026-11-30 02:00')"
  [ "$status" -eq 0 ]
  [ "$(cut -d' ' -f1,2 "$CALLS" | paste -sd, -)" = "start alpha,end alpha,start beta,end beta" ]
  [ "$(sed -n 1p "$CALLS" | cut -d' ' -f3-)" = \
    "-p|/development:maintenance --scheduled|$(epoch '2026-11-30 07:00')|$STATE/runs/2026-11-30" ]
  [ "$(outcome alpha)" = "completed: null" ]
  [ "$(outcome beta)" = "completed: null" ]
  # the lock is the wave's own: its pid is the run-wave.zsh process, and it is released
  [ -s "$BATS_TEST_TMPDIR/wave-pid" ]
  [ "$(jq -r .pid "$BATS_TEST_TMPDIR/lock-seen")" = "$(cat "$BATS_TEST_TMPDIR/wave-pid")" ]
  [ "$(jq -r .started_at "$BATS_TEST_TMPDIR/lock-seen")" = "$(epoch '2026-11-30 02:00')" ]
  [ ! -e "$STATE/wave.lock" ]
}

@test "a checkout behind its origin is fast-forwarded before its session" {
  repo alpha 'schedule: true'
  advance_origin alpha
  wave "$(epoch '2026-11-30 02:00')"
  [ "$(outcome alpha)" = "completed: null" ]
  [ "$(git -C "$BATS_TEST_TMPDIR/alpha" rev-parse HEAD)" = \
    "$(git -C "$BATS_TEST_TMPDIR/origin/alpha.git" rev-parse main)" ]
}

@test "dirty, diverged, on another branch, failed fetch, failed mint: each could-not-start with its reason, and the wave continues" {
  local r
  for r in alpha beta epsilon zeta gamma delta; do repo "$r" 'schedule: true'; done
  printf 'work in progress\n' > "$BATS_TEST_TMPDIR/alpha/notes.txt"
  advance_origin beta
  git -C "$BATS_TEST_TMPDIR/beta" -c user.name=t -c user.email=t@x commit -q --allow-empty -m local  # diverged
  git -C "$BATS_TEST_TMPDIR/epsilon" checkout -qb feature
  git -C "$BATS_TEST_TMPDIR/zeta" remote set-url origin "$BATS_TEST_TMPDIR/origin/gone.git"
  printf 'gamma' > "$BATS_TEST_TMPDIR/mint-fails"
  wave "$(epoch '2026-11-30 02:00')"
  [ "$status" -eq 0 ]
  [ "$(outcome alpha)" = "could-not-start: the checkout has uncommitted changes" ]
  [ "$(outcome beta)" = "could-not-start: main cannot fast-forward to origin/main" ]
  [ "$(outcome epsilon)" = "could-not-start: the checkout is not on main" ]
  matches "$(outcome zeta)" '^could-not-start: git fetch failed: .+'
  [ "$(outcome gamma)" = "could-not-start: the token mint failed: Keychain is locked" ]
  [ "$(cut -d' ' -f1,2 "$CALLS" | paste -sd, -)" = "start delta,end delta" ]
}

@test "a cutoff reached partway through the wave: the repos after it are outside-window" {
  repo alpha 'schedule: true'
  repo beta 'schedule: true'
  ADVANCE_TO="$(epoch '2026-11-30 07:05')" wave "$(epoch '2026-11-30 02:00')"
  [ "$status" -eq 0 ]
  [ "$(outcome alpha)" = "completed: null" ]
  [ "$(outcome beta)" = "outside-window: reached at 07:05, at or after the cutoff 07:00" ]
  [ "$(cut -d' ' -f1,2 "$CALLS" | paste -sd, -)" = "start alpha,end alpha" ]
}

@test "a session that ends without its record is could-not-start" {
  repo alpha 'schedule: true'
  NO_RECORD=1 wave "$(epoch '2026-11-30 02:00')"
  [ "$(outcome alpha)" = "could-not-start: the session ended (exit 0) without writing its record; see $STATE/logs/2026-11-30.log" ]
}

@test "woken at or after the cutoff: outside-window for every due repo and no session" {
  repo alpha 'schedule: true'
  repo beta 'schedule: true'
  wave "$(epoch '2026-11-30 07:00')"
  [ "$status" -eq 0 ]
  [ "$(outcome alpha)" = "outside-window: reached at 07:00, at or after the cutoff 07:00" ]
  [ "$(outcome beta)" = "outside-window: reached at 07:00, at or after the cutoff 07:00" ]
  # woken before today's start, after yesterday's cutoff: yesterday's window, outside-window
  wave "$(epoch '2026-11-30 01:00')"
  [ "$(outcome alpha 2026-11-29)" = "outside-window: reached at 01:00, at or after the cutoff 07:00" ]
  [ ! -e "$CALLS" ]
}

@test "a window across midnight still runs after midnight, as the day it started" {
  repo alpha $'schedule:\n  days: [sun]'
  CLAUDE_MAINTENANCE_WINDOWS='sun=22:00-02:00' wave "$(epoch '2026-11-30 00:30')"
  [ "$(cut -d' ' -f1,2 "$CALLS" | paste -sd, -)" = "start alpha,end alpha" ]
  [ "$(outcome alpha 2026-11-29)" = "completed: null" ]
}

@test "a repo not due today is not touched" {
  repo alpha $'schedule:\n  days: [tue]'
  repo beta 'primary: python'
  wave "$(epoch '2026-11-30 02:00')"
  [ "$status" -eq 0 ]
  [ ! -e "$CALLS" ]
  [ ! -e "$STATE/runs/2026-11-30/acme__alpha.json" ]
  [ ! -e "$STATE/runs/2026-11-30/acme__beta.json" ]
}

@test "a day with no window and none carried over from yesterday starts nothing" {
  repo alpha 'schedule: true'
  CLAUDE_MAINTENANCE_WINDOWS='mon=off,sun=off' wave "$(epoch '2026-11-30 03:00')"
  [ "$status" -eq 0 ]
  [ ! -e "$CALLS" ]
  [ ! -d "$STATE/runs" ]
}

@test "spring forward: a start that does not exist yields exactly one wave" {
  repo alpha 'schedule: true'
  export TZ=Europe/Berlin CLAUDE_MAINTENANCE_WINDOWS='sun=02:30-07:00'
  # 2026-03-29: clocks jump from 02:00 to 03:00; launchd fires at 03:00 and may fire again
  wave "$(epoch '2026-03-29 03:00' Europe/Berlin)"
  wave "$(epoch '2026-03-29 03:01' Europe/Berlin)"
  [ "$(grep -c '^start alpha' "$CALLS")" -eq 1 ]
  [ "$(grep "^start" "$CALLS" | cut -d"|" -f3)" = "$(epoch '2026-03-29 07:00' Europe/Berlin)" ]
}

@test "autumn: a start that happens twice yields exactly one wave" {
  repo alpha 'schedule: true'
  export TZ=Europe/Berlin CLAUDE_MAINTENANCE_WINDOWS='sun=02:30-07:00'
  # 2026-10-25: 02:30 local happens at 00:30 and again at 01:30 UTC
  wave "$(epoch '2026-10-25 00:30')"
  wave "$(epoch '2026-10-25 01:30')"
  [ "$(grep -c '^start alpha' "$CALLS")" -eq 1 ]
}

@test "a lock held by a live wave: every due repo is skipped-running and nothing starts" {
  repo alpha 'schedule: true'
  repo beta $'schedule:\n  days: [tue]'
  printf '{"pid":%s,"started_at":%s}' "$$" "$(epoch '2026-11-30 01:00')" > "$STATE/wave.lock"
  wave "$(epoch '2026-11-30 02:00')"
  [ "$status" -eq 0 ]
  [ "$(outcome alpha)" = "skipped-running: the wave of pid $$ is still running" ]
  [ ! -e "$STATE/runs/2026-11-30/acme__beta.json" ]
  [ ! -e "$CALLS" ]
  [ "$(jq -r .pid "$STATE/wave.lock")" = "$$" ]
}

@test "a lock left by a dead wave is taken over, and released at the end" {
  repo alpha 'schedule: true'
  sh -c 'exit 0' &
  local dead=$!
  wait "$dead"
  printf '{"pid":%s,"started_at":1}' "$dead" > "$STATE/wave.lock"
  wave "$(epoch '2026-11-30 02:00')"
  [ "$status" -eq 0 ]
  [ "$(outcome alpha)" = "completed: null" ]
  contains "$(cat "$STATE/logs/2026-11-30.log")" "taking over the lock left by a wave that is gone (pid $dead)"
  [ ! -e "$STATE/wave.lock" ]
}

@test "a lock held by a live pid for a day or more is taken over" {
  repo alpha 'schedule: true'
  printf '{"pid":%s,"started_at":%s}' "$$" "$(epoch '2026-11-29 02:00')" > "$STATE/wave.lock"
  wave "$(epoch '2026-11-30 02:00')"
  [ "$status" -eq 0 ]
  [ "$(outcome alpha)" = "completed: null" ]
  contains "$(cat "$STATE/logs/2026-11-30.log")" "taking over the lock left by a wave that is gone (pid $$)"
}

@test "no wave, exit 1: invalid windows, an unreadable registry, no log directory; exit 2: an argument, no clock" {
  repo alpha 'schedule: true'
  CLAUDE_MAINTENANCE_WINDOWS='mon=09:00-09:00' wave "$(epoch '2026-11-30 10:00')"
  [ "$status" -eq 1 ]
  contains "$(cat "$STATE/logs/2026-11-30.log")" "no wave: windows: mon: the cutoff equals the start"
  printf '{"not":"a list"}' > "$STATE/registry.json"
  wave "$(epoch '2026-11-30 03:00')"
  [ "$status" -eq 1 ]
  contains "$(cat "$STATE/logs/2026-11-30.log")" "no wave: registry.zsh: $STATE/registry.json is not a JSON array"
  rm -rf "$STATE/logs"
  printf 'x' > "$STATE/logs"
  wave "$(epoch '2026-11-30 03:00')"
  [ "$status$stderr" = "1run-wave.zsh: cannot create $STATE/logs" ]
  [ ! -e "$CALLS" ]
  [ ! -e "$STATE/last-wave" ]
  run --separate-stderr zsh "$WAVE" --now 1
  [ "$status" -eq 2 ]
  wave 'tomorrow'
  [ "$status$stderr" = "2run-wave.zsh: MAINTENANCE_NOW_FILE holds no epoch" ]
}

# #3218: the night's report, built at the end of every wave that chose a window
REPORTS="Documents/Maintenance Reports"

@test "the wave ends by building the night's report, dated for its window, and logs its path" {
  repo alpha 'schedule: true'
  repo beta 'schedule: true'
  wave "$(epoch '2026-11-30 02:00')"
  [ "$status" -eq 0 ]
  local html="$HOME/$REPORTS/2026-11-30.html"
  cmp "$html" "$HOME/$REPORTS/latest.html"
  [ "$(grep -o '<section class="repo"><h2>[^<]*</h2>' "$html" | paste -sd, -)" = \
    '<section class="repo"><h2>acme/alpha</h2>,<section class="repo"><h2>acme/beta</h2>' ]
  contains "$(cat "$STATE/logs/2026-11-30.log")" "report: $html"
  # building the report is the wave's last logged act
  [ "$(tail -n 1 "$STATE/logs/2026-11-30.log" | cut -d' ' -f2-)" = "report: $html" ]
}

@test "a night where nothing could start still gets a report, each repo with its reason" {
  repo alpha 'schedule: true'
  repo beta 'schedule: true'
  wave "$(epoch '2026-11-30 07:00')"
  [ "$status" -eq 0 ]
  [ ! -e "$CALLS" ]
  local html
  html="$(cat "$HOME/$REPORTS/2026-11-30.html")"
  contains "$html" '<h2>acme/alpha</h2><p><span class="outcome outcome-outside-window">outside the window</span></p><p class="reason">reached at 07:00, at or after the cutoff 07:00</p>'
  contains "$html" '<h2>acme/beta</h2>'
  printf 'work in progress\n' > "$BATS_TEST_TMPDIR/alpha/notes.txt"
  rm "$STATE/last-wave"
  wave "$(epoch '2026-11-30 02:00')"
  contains "$(cat "$HOME/$REPORTS/2026-11-30.html")" '<p class="reason">the checkout has uncommitted changes</p>'
  [ "$(grep -o '<tr><th>Could not start</th><td>[0-9]*</td>' "$HOME/$REPORTS/2026-11-30.html")" = \
    '<tr><th>Could not start</th><td>1</td>' ]
}

@test "a skipped-running wave builds the report too, and a failed report never changes the exit" {
  repo alpha 'schedule: true'
  printf '{"pid":%s,"started_at":%s}' "$$" "$(epoch '2026-11-30 01:00')" > "$STATE/wave.lock"
  wave "$(epoch '2026-11-30 02:00')"
  [ "$status" -eq 0 ]
  contains "$(cat "$HOME/$REPORTS/2026-11-30.html")" 'outcome-skipped-running'
  # nothing due: no record, so no report, logged and exit 0
  rm -rf "$STATE/runs" "$STATE/wave.lock" "$HOME/Documents"
  printf '[]' > "$STATE/registry.json"
  wave "$(epoch '2026-12-01 02:00')"
  [ "$status" -eq 0 ]
  [ ! -e "$HOME/Documents" ]
  contains "$(cat "$STATE/logs/2026-12-01.log")" "no report: build-nightly-report.zsh: no maintenance-run/v1 record in $STATE/runs/2026-12-01; no report written"
  # an unreadable registry is still exit 1 after the report step
  printf '{"not":"a list"}' > "$STATE/registry.json"
  wave "$(epoch '2026-12-02 02:00')"
  [ "$status" -eq 1 ]
  contains "$(cat "$STATE/logs/2026-12-02.log")" "no report: "
}

@test "a wave stopped by SIGTERM, SIGHUP or SIGINT still builds the report and releases the lock" {
  repo alpha 'schedule: true'
  repo beta 'schedule: true'
  local html="$HOME/$REPORTS/2026-11-30.html" pair sig rc
  for pair in TERM:143 HUP:129 INT:130; do
    sig="${pair%:*}" rc="${pair#*:}"
    rm -rf "$STATE/runs" "$STATE/last-wave" "$STATE/logs" "$HOME/Documents" "$CALLS"
    KILL_WAVE="$sig" wave "$(epoch '2026-11-30 02:00')"
    [ "$sig $status" = "$sig $rc" ]
    # stopped after alpha's session: beta never starts, and alpha's record reaches the report
    [ "$(cut -d' ' -f1,2 "$CALLS" | paste -sd, -)" = "start alpha,end alpha" ]
    contains "$(cat "$html")" '<h2>acme/alpha</h2>'
    [ "$(tail -n 1 "$STATE/logs/2026-11-30.log" | cut -d' ' -f2-)" = "report: $html" ]
    [ ! -e "$STATE/wave.lock" ]
  done
}

# #3220: the report's mail, sent once the report is built; it never changes the wave's exit
@test "mail configured: the built report is mailed and logged; a failed send is logged and changes nothing" {
  repo alpha 'schedule: true'
  printf '#!/bin/sh\nprintf "%%s\\n" "w4ve-pass"\n' > "$BIN/security"
  cat > "$BIN/curl" <<EOF
#!/bin/sh
cat > /dev/null
while [ \$# -gt 0 ]; do [ "\$1" != --upload-file ] || cp "\$2" "$BATS_TEST_TMPDIR/sent.eml"; shift; done
[ ! -e "$BATS_TEST_TMPDIR/curl-fails" ] || { echo "curl: (7) Failed to connect" >&2; exit 7; }
EOF
  chmod +x "$BIN/security" "$BIN/curl"
  export CLAUDE_MAINTENANCE_REPORT_MAIL_TO=me@example.test CLAUDE_MAINTENANCE_REPORT_SMTP_URL=smtps://smtp.example.test
  # a file the report build skips with a warning: the mailer is still handed the path alone
  mkdir -p "$STATE/runs/2026-11-30"
  printf '{}' > "$STATE/runs/2026-11-30/junk.json"
  wave "$(epoch '2026-11-30 02:00')"
  [ "$status" -eq 0 ]
  local html="$HOME/$REPORTS/2026-11-30.html" log="$STATE/logs/2026-11-30.log"
  grep -q '^Subject: Maintenance report 2026-11-30 ' "$BATS_TEST_TMPDIR/sent.eml"
  contains "$(tail -n 2 "$log" | sed -n 1p)" "junk.json: not a maintenance-run/v1 record $html"
  [ "$(tail -n 1 "$log" | cut -d' ' -f2-)" = "mail: mailed the report for 2026-11-30" ]
  lacks "$(cat "$log")" "no mail:"
  touch "$BATS_TEST_TMPDIR/curl-fails"
  rm -f "$STATE/last-wave"
  wave "$(epoch '2026-11-30 02:00')"
  [ "$status" -eq 0 ]
  [ "$(outcome alpha)" = "completed: null" ]
  [ "$(tail -n 1 "$log" | cut -d' ' -f2-)" = \
    "no mail: send-nightly-report.zsh: the mail could not be sent (curl exit 7): curl: (7) Failed to connect" ]
  # the stored report is the one the failed send carried, byte for byte
  sed '1,/^\r$/d' "$BATS_TEST_TMPDIR/sent.eml" | tr -d '\r\n' | base64 -d > "$BATS_TEST_TMPDIR/carried.html"
  cmp "$html" "$BATS_TEST_TMPDIR/carried.html"
  lacks "$(cat "$log")" "w4ve-pass"
  # a night with no report sends nothing, mail still configured
  rm -f "$BATS_TEST_TMPDIR/sent.eml"
  printf '[]' > "$STATE/registry.json"
  wave "$(epoch '2026-12-01 02:00')"
  [ "$status" -eq 0 ]
  matches "$(tail -n 1 "$STATE/logs/2026-12-01.log" | cut -d' ' -f2-)" '^no report: '
  lacks "$(cat "$STATE/logs/2026-12-01.log")" "mail:"
  [ ! -e "$BATS_TEST_TMPDIR/sent.eml" ]
}
