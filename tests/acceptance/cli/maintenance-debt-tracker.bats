#!/usr/bin/env bats
#
# Acceptance cases for "an unusable findings file closes debt issues" (#3987) —
# the `cli`-tooled test_cases[] of its story-spec, one test per `tc-*` id:
#
#   tc-happy-two-clean-files-close   #4005
#   tc-corner-empty-tool-object      #4006
#   tc-error-unusable-beside-valid   #4007
#   tc-error-single-unusable         #4008
#
# and for "the debt issue drops a language's findings when its scan failed"
# (#4002):
#
#   tc-happy-complete-run-no-statement          #4086
#   tc-corner-failed-scan-updates-open-issue    #4087
#   tc-corner-failed-scan-creates-issue         #4088
#   tc-corner-other-tools-note                  #4089
#   tc-error-unusable-file-beside-failure-note  #4090
#
# The use case: a maintainer runs /development:maintenance on a repository with
# Python and Go. The Go gather aborted and left a 0-byte findings-go.json, and
# the semgrep debt issue #7 is open. A closed debt issue must mean that every
# language of the run was scanned.
#
# `gh` is a stub that logs every call, so the cases run offline.

bats_require_minimum_version 1.5.0
load ../../assertions

setup() {
  export HOME="$BATS_TEST_TMPDIR/home"
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/../../.." && pwd)"
  TRACK="$REPO_ROOT/development/skills/maintenance/scripts/track-debt-issues.zsh"
  R="$BATS_TEST_TMPDIR/invoice-service"
  PY="$BATS_TEST_TMPDIR/findings-python.json"
  GO="$BATS_TEST_TMPDIR/findings-go.json"
  STUB="$BATS_TEST_TMPDIR/bin"
  GH_LOG="$BATS_TEST_TMPDIR/gh-calls"
  mkdir -p "$HOME" "$R" "$STUB"
  : > "$GH_LOG"
  ISSUE="$BATS_TEST_TMPDIR/issue"
  # Issue #7 is open for semgrep unless NO_OPEN_ISSUE is set, and no other tool
  # has one. ISSUE holds the title and the body of the last create or edit.
  cat > "$STUB/gh" <<EOF
#!/usr/bin/env bash
echo "\$*" >> "$GH_LOG"
case "\$*" in
  "issue list "*"tool:semgrep "*) [ -z "\${NO_OPEN_ISSUE:-}" ] || { echo '[]'; exit 0; } ;;
  "issue create "*|"issue edit "*)
    [ "\$2" = edit ] || echo "https://github.com/acme/invoice-service/issues/12"
    while [ \$# -gt 0 ]; do
      [ "\$1" = "--title" ] && echo "\$2" > "$ISSUE"
      [ "\$1" = "--body-file" ] && cat "\$2" >> "$ISSUE"
      shift
    done ;;
esac
case "\$*" in
  "issue list "*"tool:semgrep "*) echo '[{"number":7,"title":"[maintenance] semgrep debt (2 findings)"}]' ;;
  "issue list "*) echo '[]' ;;
esac
EOF
  chmod +x "$STUB/gh"
}

# track <findings file>… — one tracker run over these files.
track() {
  local f args=()
  for f in "$@"; do args+=(--findings "$f"); done
  run --separate-stderr env PATH="$STUB:$PATH" zsh "$TRACK" "${args[@]}" --repo "$R"
}

# rejects_go <findings file>… — the run stops on findings-go.json, no gh call.
rejects_go() {
  track "$@"
  [ "$status" -eq 1 ] || return 1
  contains "$stderr" "$GO" || return 1
  [ ! -s "$GH_LOG" ]
}

@test "tc-happy-two-clean-files-close: two clean scans close the semgrep issue (#4005)" {
  printf '{"findings_by_tool":{"semgrep":[]}}' | tee "$PY" > "$GO"
  track "$PY" "$GO"
  [ "$status" -eq 0 ]
  contains "$output" "closed:    #7 (semgrep → 0 findings)"
  grep -q '^issue close 7 --comment All `semgrep` findings resolved' "$GH_LOG"
}

@test "tc-corner-empty-tool-object: a file with no tool entry leaves the issue open (#4006)" {
  printf '{"findings_by_tool":{},"notes":[]}' > "$GO"
  track "$GO"
  [ "$status" -eq 0 ]
  contains "$output" "skipped:   #7 (semgrep "
  [ "$(grep -c '^issue close' "$GH_LOG")" -eq 0 ]
}

@test "tc-error-unusable-beside-valid: the run stops in either file order (#4007)" {
  local content
  printf '{"findings_by_tool":{"ruff":[],"semgrep":[]},"notes":[]}' > "$PY"
  for content in '' '{}' 'null' '{"findings_by_tool":[]}'; do
    printf '%s' "$content" > "$GO"
    rejects_go "$PY" "$GO"
    rejects_go "$GO" "$PY"
  done
}

@test "tc-error-single-unusable: the only file being unusable stops the run (#4008)" {
  local content
  for content in '' '{}' 'null' '{"findings_by_tool":[]}'; do
    printf '%s' "$content" > "$GO"
    rejects_go "$GO"
  done
}

# --- #4002 --------------------------------------------------------------------

NOTE="Semgrep gather (failed): registry unreachable"

# go_two: the Go scan worked and found two problems.
go_two() {
  printf '%s' '{"findings_by_tool":{"semgrep":[
    {"check_id":"go.lang.security.audit.net.use-tls","path":"cmd/server/main.go","start":{"line":41},"extra":{"severity":"WARNING","message":"Use TLS"}},
    {"check_id":"go.lang.security.audit.database.string-formatted-query","path":"internal/store/query.go","start":{"line":88},"extra":{"severity":"ERROR","message":"SQL built from a string"}}
  ]},"notes":[]}' > "$GO"
}

# lists_go: the issue lists both Go findings.
lists_go() {
  grep -qF 'cmd/server/main.go:41' "$ISSUE" && grep -qF 'internal/store/query.go:88' "$ISSUE"
}

@test "tc-happy-complete-run-no-statement: a complete run states nothing (#4086)" {
  printf '{"findings_by_tool":{"semgrep":[{"check_id":"python.lang.eval","path":"billing/rates.py"}]},"notes":[]}' > "$PY"
  go_two
  track "$PY" "$GO"
  [ "$status" -eq 0 ]
  grep -q '^issue edit 7 ' "$GH_LOG"
  [ "$(head -1 "$ISSUE")" = "[maintenance] semgrep debt (3 findings)" ]
  lists_go
  grep -qF 'billing/rates.py' "$ISSUE"
  lacks "$(cat "$ISSUE")" "incomplete"
  lacks "$output" "incomplete"
}

@test "tc-corner-failed-scan-updates-open-issue: the open issue says its list may be incomplete (#4087)" {
  printf '{"findings_by_tool":{"semgrep":[]},"notes":["%s"]}' "$NOTE" > "$PY"
  go_two
  track "$PY" "$GO"
  [ "$status" -eq 0 ]
  grep -q '^issue edit 7 ' "$GH_LOG"
  [ "$(head -1 "$ISSUE")" = "[maintenance] semgrep debt (2 findings, incomplete)" ]
  lists_go
  grep -qF 'This list may be incomplete.' "$ISSUE"
  grep -qF "$NOTE" "$ISSUE"
  printf '%s\n' "$output" | grep '^updated:   #7 (semgrep → 2 findings)' | grep -qF 'the list may be incomplete'
}

@test "tc-corner-failed-scan-creates-issue: a new issue says so too (#4088)" {
  printf '{"findings_by_tool":{"semgrep":[]},"notes":["%s"]}' "$NOTE" > "$PY"
  go_two
  export NO_OPEN_ISSUE=1
  track "$PY" "$GO"
  [ "$status" -eq 0 ]
  grep -q '^issue create ' "$GH_LOG"
  [ "$(head -1 "$ISSUE")" = "[maintenance] semgrep debt (2 findings, incomplete)" ]
  lists_go
  grep -qF 'This list may be incomplete.' "$ISSUE"
  grep -qF "$NOTE" "$ISSUE"
  printf '%s\n' "$output" | grep '^created:   https://github.com/acme/invoice-service/issues/12 (semgrep → 2 findings)' \
    | grep -qF 'the list may be incomplete'
}

@test "tc-corner-other-tools-note: another tool's failure adds no statement (#4089)" {
  printf '{"findings_by_tool":{"ruff":[],"semgrep":[]},"notes":["ruff gather (failed): exit 2"]}' > "$PY"
  go_two
  track "$PY" "$GO"
  [ "$status" -eq 0 ]
  grep -q '^issue edit 7 ' "$GH_LOG"
  [ "$(head -1 "$ISSUE")" = "[maintenance] semgrep debt (2 findings)" ]
  lists_go
  lacks "$(cat "$ISSUE")" "incomplete"
  printf '%s\n' "$output" | grep -qxF 'updated:   #7 (semgrep → 2 findings)'
}

@test "tc-error-unusable-file-beside-failure-note: the run stops before any gh call (#4090)" {
  printf '{"findings_by_tool":{"semgrep":[]},"notes":["%s"]}' "$NOTE" > "$PY"
  rejects_go "$PY" "$GO"
  : > "$GO"
  rejects_go "$PY" "$GO"
}
