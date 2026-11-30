#!/usr/bin/env bats
#
# #3217: run-wave.zsh, the program the launchd agent starts. HOME is a temp
# directory, `claude` and the token mint are stubs, and the clock is injected
# through MAINTENANCE_NOW_EPOCH. Every fixture is invented.

bats_require_minimum_version 1.5.0

load assertions

setup() {
  unset GIT_DIR GIT_WORK_TREE GIT_COMMON_DIR GIT_INDEX_FILE GITHUB_ACTIONS CLAUDE_MAINTENANCE_WINDOWS
  ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  WAVE="$ROOT/development/skills/schedule-maintenance/scripts/run-wave.zsh"
  export HOME="$BATS_TEST_TMPDIR/home" TZ=UTC
  STATE="$HOME/.claude/maintenance-schedule"
  BIN="$BATS_TEST_TMPDIR/bin"
  CALLS="$BATS_TEST_TMPDIR/claude.log"
  mkdir -p "$STATE" "$BIN"
  # the session stub logs its start and end, then writes a completed record
  # unless NO_RECORD is set
  cat > "$BIN/claude" <<EOF
#!/bin/sh
printf 'start %s %s|%s|%s|%s\n' "\$(basename "\$PWD")" "\$1" "\$2" \
  "\$MAINTENANCE_CUTOFF_EPOCH" "\$MAINTENANCE_RUN_DIR" >> "$CALLS"
kill -0 "\$(jq -r .pid "$STATE/wave.lock")" 2>/dev/null && cp "$STATE/wave.lock" "$BATS_TEST_TMPDIR/lock-seen"
sleep 0.2
[ -n "\${NO_RECORD:-}" ] || zsh "$ROOT/development/skills/maintenance/scripts/write-run-record.zsh" \
  --repo "acme/\$(basename "\$PWD")" --outcome completed >/dev/null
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

wave() {
  run --separate-stderr env MAINTENANCE_NOW_EPOCH="$1" zsh "$WAVE"
}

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
  [ "$(jq -r .started_at "$BATS_TEST_TMPDIR/lock-seen")" = "$(epoch '2026-11-30 02:00')" ]
  [ ! -e "$STATE/wave.lock" ]
}

@test "dirty, not updatable, failed mint: each could-not-start with its reason, and the wave continues" {
  local r o="$BATS_TEST_TMPDIR/origin/beta.git"
  for r in alpha beta gamma delta; do repo "$r" 'schedule: true'; done
  printf 'work in progress\n' > "$BATS_TEST_TMPDIR/alpha/notes.txt"
  export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@x GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@x
  git -C "$o" update-ref refs/heads/main "$(git -C "$o" commit-tree -p main -m up 'main^{tree}')"
  git -C "$BATS_TEST_TMPDIR/beta" commit -q --allow-empty -m local  # beta and its origin diverge
  printf 'gamma' > "$BATS_TEST_TMPDIR/mint-fails"
  wave "$(epoch '2026-11-30 02:00')"
  [ "$status" -eq 0 ]
  [ "$(outcome alpha)" = "could-not-start: the checkout has uncommitted changes" ]
  [ "$(outcome beta)" = "could-not-start: the checkout is not on main or cannot fast-forward it" ]
  [ "$(outcome gamma)" = "could-not-start: the token mint failed: Keychain is locked" ]
  [ "$(cut -d' ' -f1,2 "$CALLS" | paste -sd, -)" = "start delta,end delta" ]
}

@test "a session that ends without its record is could-not-start" {
  repo alpha 'schedule: true'
  NO_RECORD=1 wave "$(epoch '2026-11-30 02:00')"
  [ "$(outcome alpha)" = "could-not-start: the session ended (exit 0) without writing its record" ]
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

@test "invalid windows start no wave, exit 1, and say why in the log; an argument is a usage error" {
  repo alpha 'schedule: true'
  CLAUDE_MAINTENANCE_WINDOWS='mon=09:00-09:00' wave "$(epoch '2026-11-30 10:00')"
  [ "$status" -eq 1 ]
  contains "$(cat "$STATE/logs/2026-11-30.log")" "no wave: windows: mon: the cutoff equals the start"
  [ ! -e "$CALLS" ]
  run --separate-stderr zsh "$WAVE" --now 1
  [ "$status" -eq 2 ]
}
