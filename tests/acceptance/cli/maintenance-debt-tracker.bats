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
  # Issue #7 is open for semgrep, and no other tool has one.
  cat > "$STUB/gh" <<EOF
#!/usr/bin/env bash
echo "\$*" >> "$GH_LOG"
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
