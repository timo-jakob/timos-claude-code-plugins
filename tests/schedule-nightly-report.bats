#!/usr/bin/env bats
#
# #3218: build-nightly-report.zsh, the night's HTML report across every repo a
# wave maintained. HOME is a temp directory and the report goes to a temp
# directory; the three records under tests/fixtures/nightly-report/ are
# invented: acme/widgets (completed, an attacker-shaped title), acme/gadgets
# (cut-off) and acme/sprockets (could-not-start).

bats_require_minimum_version 1.5.0

load assertions

setup() {
  unset GIT_DIR GIT_WORK_TREE GIT_COMMON_DIR GIT_INDEX_FILE GITHUB_ACTIONS CLAUDE_MAINTENANCE_REPORT_DIR
  ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  REPORT="$ROOT/development/skills/schedule-maintenance/scripts/build-nightly-report.zsh"
  FIX="$ROOT/tests/fixtures/nightly-report"
  export HOME="$BATS_TEST_TMPDIR/home" TZ=UTC
  mkdir -p "$HOME/.claude/maintenance-schedule"
  OUT="$BATS_TEST_TMPDIR/reports"
  RUNS="$BATS_TEST_TMPDIR/runs"
  mkdir -p "$RUNS"
  cp "$FIX"/*.json "$RUNS/"
}

# registry <repo>…: the Mac's registry, in that order
registry() {
  local r list='[]'
  for r in "$@"; do list="$(jq -c --arg r "$r" '. + [{dir: "/nowhere", repo: $r, added_at: "2026-11-01T00:00:00Z"}]' <<<"$list")"; done
  printf '%s' "$list" > "$HOME/.claude/maintenance-schedule/registry.json"
}

# build [<args>…]: the report of $RUNS for 2026-11-28 into $OUT
build() {
  run --separate-stderr env CLAUDE_MAINTENANCE_REPORT_DIR="$OUT" zsh "$REPORT" "$RUNS" --date 2026-11-28 "$@"
}

# row <label>: the summary's figure for that row
row() {
  grep -o "<tr><th>$1</th><td>[0-9]*</td>" "$OUT/2026-11-28.html" | sed 's/.*<td>\([0-9]*\)<.*/\1/'
}

# repos: the repo sections' headings, in document order, comma-separated
repos() {
  grep -o '<section class="repo"><h2>[^<]*</h2>' "$1" | sed 's/.*<h2>\(.*\)<\/h2>/\1/' | paste -sd, -
}

@test "the summary's totals are the sums over every repo's record" {
  build
  [ "$status" -eq 0 ]
  [ "$(row Merged)" = 3 ]
  [ "$(row 'Waiting for a human')" = 2 ]
  [ "$(row 'Bugs awaiting confirmation')" = 4 ]
  [ "$(row Parked)" = 6 ]
  [ "$(row Deferred)" = 5 ]
  [ "$(row 'Could not start')" = 1 ]
  # the summary comes before the first repo section
  [ "$(grep -n -m1 '<h2>Summary</h2>' "$OUT/2026-11-28.html" | cut -d: -f1)" -lt \
    "$(grep -n -m1 '<section class="repo">' "$OUT/2026-11-28.html" | cut -d: -f1)" ]
}

@test "one section per repo, in registry order; a repo outside the registry follows by name" {
  registry acme/widgets acme/sprockets acme/gadgets
  build
  [ "$(repos "$OUT/2026-11-28.html")" = "acme/widgets,acme/sprockets,acme/gadgets" ]
  registry acme/sprockets
  build
  [ "$(repos "$OUT/2026-11-28.html")" = "acme/sprockets,acme/gadgets,acme/widgets" ]
  rm "$HOME/.claude/maintenance-schedule/registry.json"
  build
  [ "$status" -eq 0 ]
  [ "$(repos "$OUT/2026-11-28.html")" = "acme/gadgets,acme/sprockets,acme/widgets" ]
}

@test "a repo that could not start has a section with its reason" {
  build
  contains "$(cat "$OUT/2026-11-28.html")" '<section class="repo"><h2>acme/sprockets</h2><p><span class="outcome outcome-could-not-start">could not start</span></p><p class="reason">the token mint failed: Keychain is locked</p>'
  contains "$(cat "$OUT/2026-11-28.html")" '<p class="nothing">Nothing to report.</p>'
}

@test "a repo's lists carry their links, numbers and notes, and its log comment is linked" {
  build
  local html
  html="$(cat "$OUT/2026-11-28.html")"
  contains "$html" '<h3>Dependencies</h3><h4>Waiting for a human (1)</h4><ul><li><a href="https://github.com/acme/widgets/pull/43">#43 chore(deps): bump express from 4 to 5</a> — major bump</li></ul>'
  contains "$html" '<h4>Parked (1)</h4><ul><li>gradle-wrapper — escalated: the build needs JDK 25</li></ul>'
  # every concern and every list renders under its own heading
  contains "$html" '<h3>Security</h3><h4>Merged (2)</h4><ul><li><a href="https://github.com/acme/widgets/pull/41">'
  contains "$html" '<h3>Security</h3><h4>Opened (1)</h4><ul><li><a href="https://github.com/acme/gadgets/pull/9">#9 fix: pin the TLS minimum</a></li></ul>'
  contains "$html" '<h3>Bugs</h3><h4>Deferred (1)</h4><ul><li><a href="https://github.com/acme/widgets/issues/17">#17 Totals are off by one</a> — deferred_by: bugs cap</li></ul>'
  contains "$html" '<h3>Code quality</h3><h4>Merged (1)</h4><ul><li><a href="https://github.com/acme/gadgets/pull/7">#7 refactor: split the parser</a></li></ul><h4>Deferred (2)</h4><ul><li>sonarcloud — deferred_by: cutoff</li><li>semgrep — deferred_by: cutoff</li></ul>'
  contains "$html" '<h3>Topic checks</h3><h4>Waiting for a human (1)</h4><ul><li><a href="https://github.com/acme/gadgets/pull/8">#8 docs: reconcile the C4 diagram</a></li></ul>'
  contains "$html" '<h3>Bug analysis</h3><h4>Fixed (1)</h4><ul><li><a href="https://github.com/acme/gadgets/issues/4">#4 Timeout ignored</a></li></ul><h4>Analysed (1)</h4>'
  contains "$html" '<h4>Not a bug (1)</h4><ul><li><a href="https://github.com/acme/gadgets/issues/5">#5 Works as designed</a></li></ul><h4>Not eligible (1)</h4><ul><li><a href="https://github.com/acme/gadgets/issues/6">#6 Feature request: dark mode</a></li></ul><h4>Spec does not reproduce (1)</h4><ul><li><a href="https://github.com/acme/gadgets/issues/10">#10 Flaky upload</a></li></ul>'
  contains "$html" '<a href="https://github.com/acme/widgets/issues/1#issuecomment-1001">Maintenance log comment</a>'
  contains "$html" '<p class="reason">the cutoff 07:00 was reached</p>'
}

@test "titles and notes are HTML-escaped, and a non-http URL is never a link" {
  build
  local html
  html="$(cat "$OUT/2026-11-28.html")"
  contains "$html" '#41 &lt;script&gt;alert(1)&lt;/script&gt; &amp; co</a>'
  contains "$html" 'Search ignores &lt;em&gt;accents&lt;/em&gt;'
  contains "$html" '<li>#42 fix(deps): bump left-pad to 1.3.1 — CVE-2026-0001 &quot;high&quot;</li>'
  [ "$(grep -ci '<script' "$OUT/2026-11-28.html")" -eq 0 ]
  [ "$(grep -ci 'javascript:' "$OUT/2026-11-28.html")" -eq 0 ]
  # an attacker-shaped repo name, reason and log URL are escaped or dropped too
  jq '.repo = "acme/<b>x</b>" | .reason = "<img src=x onerror=alert(3)>" | .log_comment_url = "javascript:alert(4)"' \
    "$FIX/acme__sprockets.json" > "$RUNS/acme__sprockets.json"
  build
  html="$(cat "$OUT/2026-11-28.html")"
  contains "$html" '<h2>acme/&lt;b&gt;x&lt;/b&gt;</h2>'
  contains "$html" '<p class="reason">&lt;img src=x onerror=alert(3)&gt;</p>'
  [ "$(grep -ci '<img\|javascript:' "$OUT/2026-11-28.html")" -eq 0 ]
}

@test "the file is self-contained: inline styles, no script, no link, no src, no remote resource" {
  build
  local html
  html="$(cat "$OUT/2026-11-28.html")"
  contains "$html" '<style>'
  contains "$html" '.outcome-could-not-start {'
  contains "$html" "<meta http-equiv=\"Content-Security-Policy\" content=\"default-src 'none'; style-src 'unsafe-inline'\">"
  [ "$(grep -ci '<script\|<link\|src=\|@import\|url(' "$OUT/2026-11-28.html")" -eq 0 ]
}

@test "latest.html is byte-identical to the dated file, and stdout is the dated file's path" {
  build
  [ "$output" = "$OUT/2026-11-28.html" ]
  cmp "$OUT/2026-11-28.html" "$OUT/latest.html"
  # a later night replaces latest.html
  run --separate-stderr env CLAUDE_MAINTENANCE_REPORT_DIR="$OUT" zsh "$REPORT" "$RUNS" --date 2026-11-29
  [ "$status" -eq 0 ]
  cmp "$OUT/2026-11-29.html" "$OUT/latest.html"
  [ "$(ls -A "$OUT" | paste -sd, -)" = "2026-11-28.html,2026-11-29.html,latest.html" ]
}

@test "a report directory with spaces, the default directory, a leading ~/ and a relative path, taken from HOME" {
  OUT="$BATS_TEST_TMPDIR/Maintenance Reports/night one"
  build
  [ "$status" -eq 0 ]
  [ "$output" = "$OUT/2026-11-28.html" ]
  cmp "$OUT/2026-11-28.html" "$OUT/latest.html"
  run --separate-stderr zsh "$REPORT" "$RUNS" --date 2026-11-28
  [ "$status" -eq 0 ]
  [ "$output" = "$HOME/Documents/Maintenance Reports/2026-11-28.html" ]
  run --separate-stderr env CLAUDE_MAINTENANCE_REPORT_DIR='~/night reports' zsh "$REPORT" "$RUNS" --date 2026-11-28
  [ "$output" = "$HOME/night reports/2026-11-28.html" ]
  run --separate-stderr env CLAUDE_MAINTENANCE_REPORT_DIR='night reports' zsh "$REPORT" "$RUNS" --date 2026-11-28
  [ "$output" = "$HOME/night reports/2026-11-28.html" ]
}

@test "with no --date the report is named for today" {
  run --separate-stderr env CLAUDE_MAINTENANCE_REPORT_DIR="$OUT" zsh "$REPORT" "$RUNS"
  [ "$status" -eq 0 ]
  [ "$output" = "$OUT/$(date -u +%Y-%m-%d).html" ]
}

@test "no record: an empty or missing run directory exits 1 and writes nothing" {
  rm "$RUNS"/*.json
  build
  [ "$status" -eq 1 ]
  [ "$stderr" = "build-nightly-report.zsh: no maintenance-run/v1 record in $RUNS; no report written" ]
  [ ! -e "$OUT" ]
  run --separate-stderr env CLAUDE_MAINTENANCE_REPORT_DIR="$OUT" zsh "$REPORT" "$BATS_TEST_TMPDIR/none" --date 2026-11-28
  [ "$status" -eq 1 ]
  [ ! -e "$OUT" ]
}

@test "a file that is not a record is skipped with a line; only such files is no record" {
  printf '{"schema":"other/v1"}' > "$RUNS/stray.json"
  printf 'not json' > "$RUNS/broken.json"
  build
  [ "$status" -eq 0 ]
  contains "$stderr" "skipping $RUNS/stray.json: not a maintenance-run/v1 record"
  contains "$stderr" "skipping $RUNS/broken.json: not a maintenance-run/v1 record"
  [ "$(repos "$OUT/2026-11-28.html")" = "acme/gadgets,acme/sprockets,acme/widgets" ]
  rm "$RUNS"/acme__*.json
  build
  [ "$status" -eq 1 ]
}

@test "a record without lists still renders, with nothing to report" {
  rm "$RUNS"/*.json
  printf '{"schema":"maintenance-run/v1","repo":"acme/bare","outcome":"outside-window","reason":null,"started_at":"2026-11-28T07:00:00Z","ended_at":"2026-11-28T07:00:00Z"}' \
    > "$RUNS/acme__bare.json"
  build
  [ "$status" -eq 0 ]
  contains "$(cat "$OUT/2026-11-28.html")" '<span class="outcome outcome-outside-window">outside the window</span></p><p class="times">'
  contains "$(cat "$OUT/2026-11-28.html")" '<p class="nothing">Nothing to report.</p>'
  [ "$(row Merged)" = 0 ]
}

@test "a report directory that cannot be created exits 1" {
  printf 'x' > "$BATS_TEST_TMPDIR/file"
  OUT="$BATS_TEST_TMPDIR/file/reports"
  build
  [ "$status" -eq 1 ]
  [ "$stderr" = "build-nightly-report.zsh: cannot create $OUT" ]
}

@test "usage: exit 2 for no or two run directories, a file, an unknown flag, a bad or repeated --date" {
  run --separate-stderr zsh "$REPORT"
  [ "$status" -eq 2 ]
  [ "$stderr" = $'build-nightly-report.zsh: no run directory\nusage: build-nightly-report.zsh <run-dir> [--date <YYYY-MM-DD>]' ]
  run --separate-stderr zsh "$REPORT" "$RUNS" "$RUNS"
  [ "$status" -eq 2 ]
  run --separate-stderr zsh "$REPORT" "$RUNS/acme__widgets.json"
  [ "$status" -eq 2 ]
  contains "$stderr" "is not a directory"
  run --separate-stderr zsh "$REPORT" "$RUNS" --open
  [ "$status" -eq 2 ]
  local d
  for d in 2026-02-30 2026-1-05 tomorrow; do
    run --separate-stderr zsh "$REPORT" "$RUNS" --date "$d"
    [ "$status" -eq 2 ]
    contains "$stderr" "--date must be a real YYYY-MM-DD date, not '$d'"
  done
  run --separate-stderr zsh "$REPORT" "$RUNS" --date
  [ "$status" -eq 2 ]
  run --separate-stderr zsh "$REPORT" "$RUNS" --date 2026-11-28 --date 2026-11-29
  [ "$status" -eq 2 ]
  [ ! -e "$HOME/Documents" ]
}
