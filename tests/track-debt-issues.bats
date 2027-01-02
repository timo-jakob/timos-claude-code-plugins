#!/usr/bin/env bats
#
# Tests for track-debt-issues.zsh — the maintenance issue tracker (#58, #384).
# Argument-validation paths exit before any gh call; the main-path tests (#530)
# shadow `gh` with a fake via PATH so the abort regressions are exercised
# deterministically: a tool with exactly ONE finding must not kill the script
# (the plural command-substitution returned exit 1 under set -e), and a label
# that already exists must not either (the list|grep -q pipeline raced under
# pipefail via SIGPIPE and the fallback `gh label create` died on
# "already exists").

bats_require_minimum_version 1.5.0
load assertions

setup() {
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  TRACK="$REPO_ROOT/development/skills/maintenance/scripts/track-debt-issues.zsh"

  STUB="$BATS_TEST_TMPDIR/bin"
  TITLE_LOG="$BATS_TEST_TMPDIR/titles"
  mkdir -p "$STUB"
  CLOSE_LOG="$BATS_TEST_TMPDIR/closed"
  BODY_LOG="$BATS_TEST_TMPDIR/bodies"
  GH_LOG="$BATS_TEST_TMPDIR/gh-calls"
  : > "$GH_LOG"
  : > "$TITLE_LOG"
  : > "$CLOSE_LOG"
  # Fake gh: env toggles simulate label state; issue create/edit log --title
  # so tests can assert the singular/plural rendering, and the body.
  cat > "$STUB/gh" <<EOF
#!/usr/bin/env bash
echo "\$*" >> "$GH_LOG"
case "\$1 \$2" in
  "label create")
    if [ "\${GH_LABEL_EXISTS:-}" = "1" ]; then
      echo "label with name \"\$3\" already exists; use \\\`--force\\\` to update its color and description" >&2
      exit 1
    fi
    if [ "\${GH_LABEL_FAIL:-}" = "1" ]; then echo "HTTP 502: server error" >&2; exit 1; fi
    exit 0 ;;
  "label list") echo ""; exit 0 ;;
  "issue list")
    # GH_OPEN_TOOL: only that tool has an open debt issue, #7.
    case " \$* " in *" tool:\${GH_OPEN_TOOL:-none} "*) echo '[{"number":7,"title":"t"}]'; exit 0 ;; esac
    echo "\${GH_ISSUE_LIST:-[]}"; exit 0 ;;
  "issue create"|"issue edit")
    while [ \$# -gt 0 ]; do
      [ "\$1" = "--title" ] && echo "\$2" >> "$TITLE_LOG"
      [ "\$1" = "--body-file" ] && cat "\$2" >> "$BODY_LOG"
      shift
    done
    echo "https://github.com/x/y/issues/99"; exit 0 ;;
  "issue close") echo "\$3" >> "$CLOSE_LOG"; exit 0 ;;
  *) exit 0 ;;
esac
EOF
  chmod +x "$STUB/gh"
}

# run the main path against the fake gh (PATH shadowing — no network).
track() { run env PATH="$STUB:$PATH" "$@" zsh "$TRACK" --findings "$BATS_TEST_TMPDIR/f.json" --repo "$BATS_TEST_TMPDIR"; }

findings() { printf '%s' "$1" > "$BATS_TEST_TMPDIR/f.json"; }
ONE_HOTSPOT='{"findings_by_tool":{"sonarcloud":[{"type":"SECURITY_HOTSPOT","rule":"java:S6474","component":"build.gradle.kts","line":1,"message":"m"}]}}'

@test "track-debt-issues: --findings is required (exit 2)" {
  run zsh "$TRACK"
  [ "$status" -eq 2 ]
  contains "$output" "--findings is required"
}

@test "track-debt-issues: nonexistent findings file (exit 1)" {
  run zsh "$TRACK" --findings "$BATS_TEST_TMPDIR/nope.json"
  [ "$status" -eq 1 ]
  contains "$output" "findings file not found"
}

@test "track-debt-issues: unknown arg (exit 2)" {
  run zsh "$TRACK" --bogus x
  [ "$status" -eq 2 ]
  contains "$output" "unknown arg"
}

@test "track-debt-issues: --run-ref is recognized, not treated as unknown (#384)" {
  # With --run-ref parsed and --findings still absent, it must fail on the
  # missing --findings — NOT complain about an unknown arg.
  run zsh "$TRACK" --run-ref "2026-06-20 (branch test)"
  [ "$status" -eq 2 ]
  contains "$output" "--findings is required"
  lacks "$output" "unknown arg"
}

@test "#530 a tool with exactly ONE finding is processed (singular title) and later tools still run" {
  # The plural substitution `$([[ $count -ne 1 ]] && print -- s)` exited 1 for
  # count == 1 and set -e killed the script silently — sonarcloud's single
  # hotspot aborted the tick-client-snapper run before container_scan.
  findings "$ONE_HOTSPOT"
  track
  [ "$status" -eq 0 ]
  grep -qx "\[maintenance\] sonarcloud debt (1 finding)" "$TITLE_LOG"
  contains "$output" "created:"
  contains "$output" "no-op:     container_scan"   # the loop CONTINUED past count==1
}

@test "#530 plural stays plural (2 findings)" {
  findings '{"findings_by_tool":{"sonarcloud":[{"type":"BUG","rule":"r1","component":"a","line":1,"message":"m"},{"type":"BUG","rule":"r2","component":"b","line":2,"message":"m"}]}}'
  track
  [ "$status" -eq 0 ]
  grep -qx "\[maintenance\] sonarcloud debt (2 findings)" "$TITLE_LOG"
}

@test "#530 pre-existing labels are not fatal (ensure_label is idempotent)" {
  # `gh label list | grep -qx` raced under pipefail (grep -q exits at first
  # match → gh takes SIGPIPE → pipeline "fails" → create runs → "already
  # exists" → set -e death). The create must treat an existing label as
  # success instead.
  findings '{"findings_by_tool":{}}'
  track GH_LABEL_EXISTS=1
  [ "$status" -eq 0 ]
  contains "$output" "no-op"
}

@test "#530 a genuine label-create failure is still fatal and surfaced" {
  findings '{"findings_by_tool":{}}'
  track GH_LABEL_FAIL=1
  [ "$status" -ne 0 ]
  contains "$output" "HTTP 502"
}

# --- #3976: a failed gather is not a clean scan -------------------------------

# unscanned <tool> <note>: that tool reports [] plus the note, issue #7 is open.
unscanned() {
  jq -n --arg t "$1" --arg n "$2" '{findings_by_tool: {($t): []}, notes: [$n]}' > "$BATS_TEST_TMPDIR/f.json"
  : > "$CLOSE_LOG"
  track GH_OPEN_TOOL="$1"
  [ "$status" -eq 0 ] || return 1
}

# stays_open <tool> <note>: the issue is not closed and the skip is reported.
stays_open() {
  unscanned "$1" "$2" || return 1
  [ ! -s "$CLOSE_LOG" ] || { echo "closed on: $2"; return 1; }
  contains "$output" "skipped:   #7 ($1 gather failed or did not run, issue left open) — $2"
}

# closes <tool> <note>: the note does not stop the close.
closes() {
  unscanned "$1" "$2" || return 1
  [ "$(cat "$CLOSE_LOG")" = "7" ] || { echo "not closed on: $2"; return 1; }
  contains "$output" "closed:    #7 ($1 → 0 findings)"
  lacks "$output" "skipped:"
}

@test "#3976 a failed semgrep scan leaves the semgrep debt issue open" {
  stays_open semgrep "Semgrep gather (failed): registry unreachable"
}

@test "#3976 a missing semgrep binary leaves the semgrep debt issue open" {
  stays_open semgrep "semgrep is configured but the 'semgrep' binary is not on PATH; install with 'brew install semgrep' or 'pip install semgrep'."
}

@test "#3976 a scanned tool with zero findings is still closed as resolved" {
  findings '{"findings_by_tool":{"semgrep":[]}}'
  track GH_OPEN_TOOL=semgrep
  [ "$status" -eq 0 ]
  [ "$(cat "$CLOSE_LOG")" = "7" ]
  lacks "$output" "skipped:"
}

@test "#3976 the note of a successful gather does not stop the close" {
  closes sonarcloud "SonarCloud: gathered 0 findings (0 issues + 0 hotspots). Quality Gate (main): OK."
  closes code_scanning_alerts "Code Scanning gather (ok): Code Scanning fetched 0 open alerts from x/y"
  closes container_scan "Container scan gather (ok): container scan: 0 CVEs as of the latest main push run — NOT a live scan."
}

@test "#3976 one tool's failure note does not stop another tool's close" {
  closes ruff "Semgrep gather (failed): registry unreachable"
  closes semgrep "ruff is configured (config file present) but the 'ruff' binary is not on PATH"
}

@test "#3976 a container scan with no artifact to read is not a clean scan" {
  # The helper's own line, read from it, so a reworded one fails here.
  local line
  line="$(sed -nE 's/^ *print -u2 -- "(container scan: NO .*)"$/\1/p' \
    "$REPO_ROOT/development/skills/maintenance/scripts/gather-container-scan.zsh")"
  [ -n "$line" ]
  stays_open container_scan "Container scan gather (ok): $line"
}

@test "#3976 a tool the findings file has no entry for keeps its debt issue open" {
  # A gather leaves out a tool that is not configured: nothing was scanned.
  findings '{"findings_by_tool":{"semgrep":[]},"notes":[]}'
  track GH_OPEN_TOOL=ruff
  [ "$status" -eq 0 ]
  [ ! -s "$CLOSE_LOG" ]
  contains "$output" "skipped:   #7 (ruff gather failed or did not run, issue left open) — no findings file has a ruff entry"
}

# two <python file> <go file>: one run over both languages' files, issue #7 open.
two() {
  findings "$1"
  printf '%s' "$2" > "$BATS_TEST_TMPDIR/go.json"
  run env PATH="$STUB:$PATH" GH_OPEN_TOOL=semgrep zsh "$TRACK" --findings "$BATS_TEST_TMPDIR/f.json" \
    --findings "$BATS_TEST_TMPDIR/go.json" --repo "$BATS_TEST_TMPDIR"
  [ "$status" -eq 0 ] || return 1
}

@test "#3976 a tool two languages scan is judged on both files together" {
  local a='{"check_id":"a","path":"a.py"}' b='{"check_id":"b","path":"b.go"}'
  # The other language's clean scan does not close it.
  two "{\"findings_by_tool\":{\"semgrep\":[$a]}}" '{"findings_by_tool":{"semgrep":[]}}'
  [ ! -s "$CLOSE_LOG" ]
  contains "$output" "updated:   #7 (semgrep → 1 findings)"
  # Both languages' findings count, and one that both report counts once.
  two "{\"findings_by_tool\":{\"semgrep\":[$a]}}" "{\"findings_by_tool\":{\"semgrep\":[$b,$a]}}"
  contains "$output" "updated:   #7 (semgrep → 2 findings)"
  # One language's failed scan keeps it open beside the other's clean one.
  two '{"findings_by_tool":{"semgrep":[]},"notes":["Semgrep gather (failed): x"]}' '{"findings_by_tool":{"semgrep":[]}}'
  [ ! -s "$CLOSE_LOG" ]
  contains "$output" "skipped:   #7 (semgrep gather failed"
  # Two clean scans close it.
  two '{"findings_by_tool":{"semgrep":[]}}' '{"findings_by_tool":{"semgrep":[]}}'
  [ "$(cat "$CLOSE_LOG")" = "7" ]
}

@test "#3976 ruff and semgrep findings render an issue body" {
  # Their filters held an escape jq rejects, which ended the run.
  findings '{"findings_by_tool":{"ruff":[{"code":"F401"}],"semgrep":[{"check_id":"a"}]}}'
  track
  [ "$status" -eq 0 ]
  grep -qx "\[maintenance\] ruff debt (1 finding)" "$TITLE_LOG"
  grep -qx "\[maintenance\] semgrep debt (1 finding)" "$TITLE_LOG"
  grep -qF -- '- [ ] **F401**' "$BODY_LOG"
  grep -qF -- '- [ ] **a**' "$BODY_LOG"
  # Past the cap of 50, each body ends its list with the count left out.
  jq -n '[range(51) | {code: "F\(.)", check_id: "c\(.)"}] | {findings_by_tool: {ruff: ., semgrep: .}}' \
    > "$BATS_TEST_TMPDIR/f.json"
  track
  [ "$status" -eq 0 ]
  grep -qF -- '+ 1 more — re-run' "$BODY_LOG"
  grep -qF -- '+ 1 more in this category — re-run' "$BODY_LOG"
}

@test "#3976 a failed gather with no open issue is a no-op that claims no zero" {
  findings '{"findings_by_tool":{"semgrep":[]},"notes":["Semgrep gather (failed): x"]}'
  track
  [ "$status" -eq 0 ]
  contains "$output" "no-op:     semgrep gather failed or did not run, no existing issue"
  lacks "$output" "semgrep has zero findings"
  # A clean scan does claim it.
  findings '{"findings_by_tool":{"semgrep":[]}}'
  track
  contains "$output" "no-op:     semgrep has zero findings, no existing issue"
}

@test "#3976 findings beside a failure note still update the issue" {
  findings '{"findings_by_tool":{"sonarcloud":[{"type":"BUG","rule":"r1","component":"a","line":1,"message":"m"}]},"notes":["SonarCloud gather: x"]}'
  track GH_OPEN_TOOL=sonarcloud
  [ "$status" -eq 0 ]
  contains "$output" "updated:   #7 (sonarcloud → 1 findings)"
}

@test "#3976 every failure note the gathers write for a tracked tool is recognised" {
  # Read from the gather scripts themselves, so a reworded note fails here
  # rather than closing an issue again. A label variable stands for "failed".
  local dir="$REPO_ROOT/development/skills/maintenance/scripts" note tool n=0
  sed -nE 's/^.*notes\+=\("((ruff|[Ss]emgrep|sonarcloud|SonarCloud|Code Scanning|Container scan)[^A-Za-z].*)"\).*$/\1/p' \
    "$dir"/gather-*-findings.* > "$BATS_TEST_TMPDIR/notes"
  # The labels that variable can hold are these two, and no third.
  [ "$(sed -nE 's/^[[:space:]]*(cs_label|cs_exit_label|csc_exit_label)="([^"]*)"$/\2/p' \
    "$dir"/gather-*-findings.* | sort -u | tr '\n' ' ')" = "failed ok " ]
  sed -nE 's/^.*final_note "(SonarCloud.*)"$/\1/p' "$dir/gather-sonarcloud.zsh" | grep -v '^SonarCloud: gathered ' \
    >> "$BATS_TEST_TMPDIR/notes"
  while IFS= read -r note; do
    case "$note" in
      ruff*) tool=ruff ;;
      [Ss]emgrep*) tool=semgrep ;;
      [Ss]onar*) tool=sonarcloud ;;
      Code*) tool=code_scanning_alerts ;;
      Container*) tool=container_scan ;;
    esac
    note="$(printf '%s' "$note" | sed -E 's/\(\$[a-z_]*label\)/(failed)/')"
    stays_open "$tool" "$note"
    echo "$tool" >> "$BATS_TEST_TMPDIR/seen"
    n=$((n + 1))
  done < "$BATS_TEST_TMPDIR/notes"
  # The extraction itself must not go empty: all five tools were seen.
  [ "$(sort -u "$BATS_TEST_TMPDIR/seen" | wc -l | tr -d ' ')" -eq 5 ]
  [ "$n" -ge 20 ]
}

@test "#3976 the Phase 10a table names both skips and the close" {
  grep -qxF '| 0, a note says the tool'"'"'s gather failed or did not run | yes | Leave open, print a `skipped:` line |' \
    "$REPO_ROOT/development/skills/maintenance/SKILL.md"
  grep -qxF '| 0, no file has an entry for the tool | yes | Leave open, print a `skipped:` line |' \
    "$REPO_ROOT/development/skills/maintenance/SKILL.md"
  grep -qxF '| 0, the tool was scanned | yes | Close with "All `<tool>` findings resolved" comment |' \
    "$REPO_ROOT/development/skills/maintenance/SKILL.md"
}

# --- #4002: findings beside a failure note are marked as incomplete ------------

INCOMPLETE="This list may be incomplete."
TWO_GO='{"findings_by_tool":{"semgrep":[{"check_id":"a","path":"cmd/server/main.go"},{"check_id":"b","path":"internal/store/query.go"}]}}'

# body_has <line>: the issue body holds exactly this line, once.
body_has() {
  [ "$(grep -cxF -- "$1" "$BODY_LOG")" -eq 1 ] || { echo "not once: $1"; cat "$BODY_LOG"; return 1; }
}

@test "#4002 a failed scan beside another language's findings marks the updated issue as incomplete" {
  two '{"findings_by_tool":{"semgrep":[]},"notes":["Semgrep gather (failed): registry unreachable"]}' "$TWO_GO"
  contains "$output" "updated:   #7 (semgrep → 2 findings) — semgrep gather failed or did not run, the list may be incomplete"
  [ "$(cat "$TITLE_LOG")" = "[maintenance] semgrep debt (2 findings, incomplete)" ]
  grep -qF -- "$INCOMPLETE" "$BODY_LOG"
  body_has "    Semgrep gather (failed): registry unreachable"
  grep -qF -- 'cmd/server/main.go' "$BODY_LOG"
  grep -qF -- 'internal/store/query.go' "$BODY_LOG"
  # The next complete run takes the statement back.
  : > "$TITLE_LOG"; : > "$BODY_LOG"
  two '{"findings_by_tool":{"semgrep":[]}}' "$TWO_GO"
  printf '%s\n' "$output" | grep -qxF "updated:   #7 (semgrep → 2 findings)"
  [ "$(cat "$TITLE_LOG")" = "[maintenance] semgrep debt (2 findings)" ]
  grep -qF -- 'cmd/server/main.go' "$BODY_LOG"
  lacks "$(cat "$BODY_LOG")" "incomplete"
}

@test "#4002 a created issue is marked as incomplete too, one finding included" {
  findings '{"findings_by_tool":{"ruff":[{"code":"F401"}]},"notes":["ruff gather (failed): exit 2"]}'
  track
  [ "$status" -eq 0 ]
  contains "$output" "created:   https://github.com/x/y/issues/99 (ruff → 1 findings) — ruff gather failed or did not run, the list may be incomplete"
  [ "$(cat "$TITLE_LOG")" = "[maintenance] ruff debt (1 finding, incomplete)" ]
  grep -qF -- "$INCOMPLETE" "$BODY_LOG"
  body_has "    ruff gather (failed): exit 2"
}

@test "#4002 every distinct failure note is quoted once, literally and on one line" {
  # Two notes differ, one is in both files, and one spans lines.
  two '{"findings_by_tool":{"semgrep":[]},"notes":["Semgrep gather (failed): `x` @y \\n <z>","Semgrep gather (failed): one\n\ttwo"]}' \
    "$(jq -c '.notes = ["Semgrep gather (failed): one\n\ttwo", "semgrep is configured but the binary is not on PATH"]' <<< "$TWO_GO")"
  body_has '    Semgrep gather (failed): `x` @y \n <z>'
  body_has "    Semgrep gather (failed): one two"
  body_has "    semgrep is configured but the binary is not on PATH"
  [ "$(grep -ciE '^ *semgrep (gather|is configured)' "$BODY_LOG")" -eq 3 ]
}

@test "#4002 a very long failure note is cut at 1000 characters in the body" {
  # A note holds a tool's whole stderr, and GitHub refuses a body past 65536.
  jq -n '{findings_by_tool: {semgrep: [{check_id: "a"}]}, notes: ["Semgrep gather (failed): " + ("é" * 70000)]}' \
    > "$BATS_TEST_TMPDIR/f.json"
  track
  [ "$status" -eq 0 ]
  body_has "$(jq -nr '"    Semgrep gather (failed): " + ("é" * 975) + "…"')"
}

@test "#4002 another tool's note, a successful gather's note or a missing entry adds no statement" {
  two '{"findings_by_tool":{"ruff":[],"semgrep":[]},"notes":["ruff gather (failed): exit 2"]}' "$TWO_GO"
  two '{"findings_by_tool":{"ruff":[]},"notes":[]}' "$TWO_GO"
  lacks "$output" "incomplete"
  [ "$(sort -u "$TITLE_LOG")" = "[maintenance] semgrep debt (2 findings)" ]
  lacks "$(cat "$BODY_LOG")" "incomplete"
  findings '{"findings_by_tool":{"sonarcloud":[{"rule":"r1","component":"a"}]},"notes":["SonarCloud: gathered 1 findings (1 issues + 0 hotspots)."]}'
  track GH_OPEN_TOOL=sonarcloud
  printf '%s\n' "$output" | grep -qxF "updated:   #7 (sonarcloud → 1 findings)"
  lacks "$(cat "$BODY_LOG")" "incomplete"
}

@test "#4002 the Phase 10a table names the outcome for findings beside a failure note" {
  local skill="$REPO_ROOT/development/skills/maintenance/SKILL.md" flat
  grep -qxF '| > 0, a note says the tool'"'"'s gather failed or did not run | yes | Edit as above, marked as incomplete |' "$skill"
  grep -qxF '| > 0, a note says the tool'"'"'s gather failed or did not run | no | Create as above, marked as incomplete |' "$skill"
  grep -qxF '| > 0, no note says the tool'"'"'s gather failed or did not run | yes | Edit body (title + checklist refresh) |' "$skill"
  grep -qxF '| > 0, no note says the tool'"'"'s gather failed or did not run | no | Create new issue |' "$skill"
  flat="$(tr '\n' ' ' < "$skill")"
  contains "$flat" 'Marked as incomplete means that the title, the body and the `updated:` or `created:` line say that the list may be incomplete, and the body quotes each distinct failure note once.'
  contains "$flat" 'acts based on the tool'"'"'s finding count over all the files and on whether the tool was scanned:'
  contains "$flat" 'Findings of the language that was not scanned leave the issue until a later run scans that language again.'
}

# --- #3987: an unusable findings file stops the run ---------------------------

# rejects <file>…: the run over these files stops on go.json before any gh call.
rejects() {
  local f args=()
  for f in "$@"; do args+=(--findings "$BATS_TEST_TMPDIR/$f"); done
  run --separate-stderr env PATH="$STUB:$PATH" GH_OPEN_TOOL=semgrep zsh "$TRACK" "${args[@]}" --repo "$BATS_TEST_TMPDIR"
  [ "$status" -eq 1 ] || { echo "exit $status on: $(cat "$BATS_TEST_TMPDIR/go.json")"; return 1; }
  [ ! -s "$GH_LOG" ] || { echo "gh called on: $(cat "$BATS_TEST_TMPDIR/go.json")"; return 1; }
  contains "$stderr" "unusable findings file (empty, or its findings_by_tool is not an object): $BATS_TEST_TMPDIR/go.json"
}

@test "#3987 an unusable findings file stops the run before any gh call, alone or beside a valid one" {
  local content
  findings '{"findings_by_tool":{"ruff":[],"semgrep":[]},"notes":[]}'
  # The last three: blank, not an object at the top, and two documents.
  for content in '' '{}' 'null' '{"findings_by_tool":[]}' '{"findings_by_tool":null}' \
    $'\n' '[{"findings_by_tool":{}}]' '{"findings_by_tool":{}} {"findings_by_tool":{}}'; do
    printf '%s' "$content" > "$BATS_TEST_TMPDIR/go.json"
    rejects go.json
    rejects f.json go.json
    rejects go.json f.json
  done
}

@test "#3987 a findings file that is not valid JSON still stops the run before any gh call" {
  findings '{"findings_by_tool":{"semgrep":[]}'
  track GH_OPEN_TOOL=semgrep
  [ "$status" -ne 0 ]
  [ ! -s "$GH_LOG" ]
}

@test "#3987 an empty findings_by_tool object is usable and closes nothing" {
  findings '{"findings_by_tool":{},"notes":[]}'
  track GH_OPEN_TOOL=semgrep
  [ "$status" -eq 0 ]
  [ -s "$GH_LOG" ]
  [ ! -s "$CLOSE_LOG" ]
  contains "$output" "skipped:   #7 (semgrep gather failed or did not run, issue left open) — no findings file has a semgrep entry"
}

@test "#3987 Phase 10a says an unusable findings file stops the tracker" {
  local skill
  skill="$(tr '\n' ' ' < "$REPO_ROOT/development/skills/maintenance/SKILL.md")"
  contains "$skill" 'A findings file that is missing, or unusable (empty, or its `findings_by_tool` is not an object), stops the tracker with exit 1 before any issue changes.'
  contains "$skill" 'Skip 10a when no language'"'"'s Phase 3 gather succeeded.'
  contains "$skill" 'Skip it too when Phase 3 dropped a language from `supported`, and report that the debt issues were left untouched because that language was not scanned.'
  contains "$skill" 'Otherwise invoke the tracker once, with one `--findings` for each language whose Phase 3 gather succeeded, one dropped later for a failed dispatch included.'
  contains "$skill" 'On a resumed run, Phase 3 dropped a language that is in `phase1-detect`'"'"'s `languages`, has a gather script and is missing from `phase3-gather`'"'"'s `supported`.'
  contains "$skill" 'On a resumed run, pass the copies in `checkpoint.zsh dir`, never the `/tmp` files:'
  contains "$skill" 'Its stderr names the file: report that line and go on with 10b, without calling the tracker again.'
}
