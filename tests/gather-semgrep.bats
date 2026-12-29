#!/usr/bin/env bats
#
# Tests for gather-semgrep.zsh (#3962) and for the three gathers that call it:
# Go, Java and Python. semgrep is a stub on an isolated PATH, so nothing here
# needs the real binary or the registry. The stub refuses `--config=auto` with
# `--metrics=off` as semgrep 1.190.0 does, which is the bug the story fixes.
# tests/acceptance/cli/maintenance-semgrep-gather.bats runs the real one.

bats_require_minimum_version 1.5.0
load assertions

setup() {
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  SCRIPTS="$REPO_ROOT/development/skills/maintenance/scripts"
  HELPER="$SCRIPTS/gather-semgrep.zsh"
  WORK="$BATS_TEST_TMPDIR/repo"
  STUB="$BATS_TEST_TMPDIR/bin"
  ISO="$BATS_TEST_TMPDIR/iso-bin"
  ARGV="$BATS_TEST_TMPDIR/argv"
  mkdir -p "$WORK" "$STUB" "$ISO"
  for util in bash zsh env cat rm mv dirname basename ls find mktemp grep sed awk sort uniq tail cut head tr wc jq \
    python3 date uname; do
    ln -sf "$(command -v "$util")" "$ISO/$util"
  done
  printf 'repos:\n  - repo: https://github.com/semgrep/semgrep\n' > "$WORK/.pre-commit-config.yaml"
  FINDING='{"check_id":"use-of-md5","path":"main.go","start":{"line":9},"extra":{"severity":"WARNING"}}'
}

# stub_semgrep <exit> <stdout> <stderr> — a fake semgrep that records its
# arguments and working directory and answers as told.
stub_semgrep() {
  printf '%s' "$2" > "$STUB/out"
  printf '%s' "$3" > "$STUB/err"
  {
    printf '#!/usr/bin/env bash\n'
    printf 'printf "%%s\\n" "$@" > %q\n' "$ARGV"
    printf 'pwd -P > %q\n' "$ARGV.pwd"
    printf 'case " $* " in *" --config=auto "*) echo "Cannot create auto config when metrics are off." >&2; exit 2 ;; esac\n'
    printf 'cat %q\ncat %q >&2\nexit %d\n' "$STUB/out" "$STUB/err" "$1"
  } > "$STUB/semgrep"
  chmod +x "$STUB/semgrep"
}

helper() { run --separate-stderr env PATH="$STUB:$ISO" zsh "$HELPER" "$@"; }

# gather <go|java|python> — run that language's gather on $WORK.
gather() { run --separate-stderr env PATH="$STUB:$ISO" bash "$SCRIPTS/gather-$1-findings.sh" "$WORK"; }

# semgrep_notes — the payload's notes that speak of a failed semgrep scan.
semgrep_notes() { jq -r '.notes[] | select(test("semgrep"; "i"))' <<<"$output"; }

# --- the helper ---------------------------------------------------------------

@test "gather-semgrep: scans with metrics off, p/default and the language pack, never with auto or --quiet" {
  stub_semgrep 0 '{"results":[],"errors":[]}' ''
  helper "$WORK" p/golang
  [ "$status" -eq 0 ]
  [ "$(cat "$ARGV")" = "$(printf '%s\n' --config=p/default --config=p/golang --json --error --metrics=off .)" ]
  [ "$(cat "$ARGV.pwd")" = "$(cd "$WORK" && pwd -P)" ]
}

@test "gather-semgrep: a clean scan prints [] and no message" {
  stub_semgrep 0 '{"results":[],"errors":[]}' 'Scan completed successfully.'
  helper "$WORK" p/java
  [ "$status" -eq 0 ]
  [ "$output" = "[]" ]
  [ -z "$stderr" ]
}

@test "gather-semgrep: exit 1 with findings is a completed scan, a syntax-error entry included" {
  stub_semgrep 1 "{\"results\":[$FINDING],\"errors\":[{\"level\":\"warn\",\"type\":\"Syntax error\",\"message\":\"Syntax error at line a.py:3\"}]}" ''
  helper "$WORK" p/python
  [ "$status" -eq 0 ]
  [ "$(jq -r '.[].check_id' <<<"$output")" = "use-of-md5" ]
  [ -z "$stderr" ]
}

@test "gather-semgrep: an error on stderr is quoted on one line, with the exit code" {
  stub_semgrep 2 '' $'[ERROR]: Cannot create auto config\n  when metrics are off.\n'
  helper "$WORK" p/golang
  [ "$status" -eq 1 ]
  [ "$output" = "[]" ]
  [ "$stderr" = "semgrep scan failed (exit 2), so its findings can't be collected: [ERROR]: Cannot create auto config when metrics are off." ]
}

@test "gather-semgrep: a long stderr keeps its end, where a traceback names the cause" {
  long="$(printf 'frame %.0s' {1..200})"
  stub_semgrep 2 '' "Traceback starts here $long ProxyError: Unable to connect to proxy"
  helper "$WORK" p/golang
  [ "$status" -eq 1 ]
  ends_with "$stderr" "ProxyError: Unable to connect to proxy"
  lacks "$stderr" "Traceback starts here"
  [ "${#stderr}" -lt 750 ]
}

@test "gather-semgrep: every error of the JSON report is quoted, ahead of stderr and without its warnings" {
  stub_semgrep 7 '{"results":[],"errors":[{"level":"warn","message":"a mere warning"},{"level":"error","message":"Failed to download configuration from https://semgrep.dev/c/p/golang HTTP 404."},{"level":"error","message":"invalid configuration\nfile found"}]}' 'scan banner'
  helper "$WORK" p/golang
  [ "$status" -eq 1 ]
  [ "$output" = "[]" ]
  [ "$stderr" = "semgrep scan failed (exit 7), so its findings can't be collected: Failed to download configuration from https://semgrep.dev/c/p/golang HTTP 404.; invalid configuration file found" ]
}

@test "gather-semgrep: a failure with only a warning quotes the warning, and a silent one says so" {
  stub_semgrep 3 '{"results":[],"errors":[{"level":"warn","message":"only a warning"}]}' ''
  helper "$WORK" p/golang
  [ "$status" -eq 1 ]
  ends_with "$stderr" "collected: only a warning"
  stub_semgrep 2 '' ''
  helper "$WORK" p/golang
  [ "$status" -eq 1 ]
  ends_with "$stderr" "collected: semgrep printed no error."
}

@test "gather-semgrep: exit 0 or 1 without one readable report is a failure, never a clean scan" {
  for report in '' 'not json' '{"results":[]}{"results":[]}' '{"results":null}' '[]' '{}'; do
    for code in 0 1; do
      stub_semgrep "$code" "$report" 'boom'
      helper "$WORK" p/golang
      [ "$status" -eq 1 ]
      [ "$output" = "[]" ]
      [ "$stderr" = "semgrep scan failed (exit $code), so its findings can't be collected: boom" ]
    done
  done
}

@test "gather-semgrep: a results list next to a failing exit is not reported" {
  stub_semgrep 2 "{\"results\":[$FINDING],\"errors\":[]}" 'boom'
  helper "$WORK" p/golang
  [ "$status" -eq 1 ]
  [ "$output" = "[]" ]
}

@test "gather-semgrep: bad arguments are a usage error, exit 2, and run no scan" {
  stub_semgrep 0 '{"results":[]}' ''
  for args in "" "$WORK" "$WORK auto" "$WORK p/" "$WORK/missing p/golang" "$WORK p/golang extra"; do
    # shellcheck disable=SC2086  # the words are split on purpose
    helper $args
    [ "$status" -eq 2 ]
    contains "$stderr" "usage: "
    [ -z "$output" ]
  done
  [ ! -e "$ARGV" ]
}

# --- the three gathers --------------------------------------------------------

@test "gathers: each scans with its own language pack and reports the finding with no semgrep note" {
  for pair in go:golang java:java python:python; do
    stub_semgrep 1 "{\"results\":[$FINDING],\"errors\":[]}" ''
    gather "${pair%%:*}"
    [ "$status" -eq 0 ]
    [ "$(jq -r '.findings_by_tool.semgrep[].check_id' <<<"$output")" = "use-of-md5" ]
    [ -z "$(semgrep_notes)" ]
    [ "$(grep '^--config' "$ARGV")" = "$(printf '%s\n' --config=p/default "--config=p/${pair##*:}")" ]
    [ "$(grep -c '^--metrics=off$' "$ARGV")" -eq 1 ]
  done
}

@test "gathers: a clean scan reports [] with no semgrep note" {
  for lang in go java python; do
    stub_semgrep 0 '{"results":[],"errors":[]}' ''
    gather "$lang"
    [ "$status" -eq 0 ]
    [ "$(jq -c '.findings_by_tool.semgrep' <<<"$output")" = "[]" ]
    [ -z "$(semgrep_notes)" ]
  done
}

@test "gathers: a failed scan keeps the gather going, with [] and one note quoting semgrep's error" {
  for lang in go java python; do
    stub_semgrep 2 '' 'no route to the registry'
    gather "$lang"
    [ "$status" -eq 0 ]
    [ "$(jq -c '.findings_by_tool.semgrep' <<<"$output")" = "[]" ]
    [ "$(semgrep_notes)" = "Semgrep gather (failed): semgrep scan failed (exit 2), so its findings can't be collected: no route to the registry" ]

    stub_semgrep 7 '{"results":[],"errors":[{"level":"error","message":"HTTP 404 for the pack"}]}' ''
    gather "$lang"
    [ "$status" -eq 0 ]
    [ "$(jq -c '.findings_by_tool.semgrep' <<<"$output")" = "[]" ]
    [ "$(semgrep_notes)" = "Semgrep gather (failed): semgrep scan failed (exit 7), so its findings can't be collected: HTTP 404 for the pack" ]
  done
}

@test "gathers: a configured semgrep with no binary on PATH reports [] and says so in a note" {
  # No stub is installed, so the isolated PATH holds no semgrep at all.
  for lang in go java python; do
    gather "$lang"
    [ "$status" -eq 0 ]
    [ "$(jq -c '.findings_by_tool.semgrep' <<<"$output")" = "[]" ]
    [ "$(semgrep_notes)" = "semgrep is configured but the 'semgrep' binary is not on PATH; install with 'brew install semgrep' or 'pip install semgrep'." ]
  done
}

@test "gathers: no gather script runs semgrep itself" {
  # The one invocation lives in the helper, where the metrics rule is kept.
  run grep -lE '^[^#]*semgrep +--config' "$SCRIPTS"/gather-*
  [ "$output" = "$HELPER" ]
}

# --- the development-go wording (#3971) ---------------------------------------

@test "development-go: the prose names the gather's rulesets, and --config=auto only for the rendered CI job" {
  agent="$REPO_ROOT/development-go/agents/go-semgrep-triage.md"
  skill="$REPO_ROOT/development-go/skills/maintenance/SKILL.md"
  grep -qF 'routes semgrep findings (from the `p/default` and `p/golang` rulesets;' "$agent"
  grep -qF '**`semgrep`** (the `p/default` and `p/golang` rulesets).' "$skill"
  grep -qF 'community Go rules in `p/default` and `p/golang`).' "$skill"
  run grep -cF -e '--config=auto' "$skill"
  [ "$output" = "0" ]
  run grep -F -e '--config=auto' "$agent"
  [ "${#lines[@]}" -eq 1 ]
  contains "$output" '"how_to_add": "Run /development:bootstrap'
}
