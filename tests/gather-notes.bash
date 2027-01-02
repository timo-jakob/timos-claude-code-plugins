# Shared fixture for the gathers' failure notes (#3989): a repository with
# SonarCloud, Code Scanning, container scan and ruff configured, a copy of the
# gather scripts whose helpers are stubs, and the debt tracker run on the output.
# Loaded by gather-failure-notes.bats and
# acceptance/cli/maintenance-gather-failure-notes.bats.
#
# The vendor_* helpers run the gathers on failing vendor PR listings (#4061).
#
# bats' `run` assigns `status` and `output`.
# shellcheck disable=SC2154

SONAR_CLEAN='SonarCloud: gathered 0 findings (0 issues + 0 hotspots). Quality Gate (main): PASS.'

# gather_notes_setup <repo root>
gather_notes_setup() {
  export HOME="$BATS_TEST_TMPDIR/home"
  TRACK="$1/development/skills/maintenance/scripts/track-debt-issues.zsh"
  SCRIPTS="$BATS_TEST_TMPDIR/scripts"
  R="$BATS_TEST_TMPDIR/invoice-service"
  STUB="$BATS_TEST_TMPDIR/bin"
  GH_LOG="$BATS_TEST_TMPDIR/gh-calls"
  OUT="$BATS_TEST_TMPDIR/findings.json"
  mkdir -p "$HOME" "$R/.github/workflows" "$STUB"
  cp -R "$1/development/skills/maintenance/scripts" "$SCRIPTS"
  printf 'sonar.organization=acme\nsonar.projectKey=acme_invoice-service\n' > "$R/sonar-project.properties"
  printf 'name: CodeQL\non: [push]\njobs: {}\n' > "$R/.github/workflows/codeql.yml"
  printf 'FROM python:3.14-slim\n' > "$R/Dockerfile"
  printf 'version: v1.25.0\n' > "$R/.snyk"
  printf '[lint]\nselect = ["ZZZ999"]\n' > "$R/ruff.toml"
  # Issue #7 is open for the tool GH_OPEN_TOOL names, and no PR is open.
  printf '%s\n' '#!/usr/bin/env bash' "echo \"\$*\" >> '$GH_LOG'" \
    'case "$*" in "issue list "*"tool:$GH_OPEN_TOOL "*) echo "[{\"number\":7}]" ;; *" list "*) echo "[]" ;; esac' \
    > "$STUB/gh"
  chmod +x "$STUB/gh"
  # Every tool scans clean until a test makes one fail.
  stub "$SCRIPTS/gather-sonarcloud.zsh" 0 '{"findings":[],"quality_gate":{"status":"OK"}}' "$SONAR_CLEAN"
  stub "$SCRIPTS/gather-github-security.zsh" 0 '{"code_scanning_alerts":[]}' ''
  stub "$SCRIPTS/gather-container-scan.zsh" 0 '{"container_scan":[]}' ''
  stub "$STUB/ruff" 0 '[]' ''
}

# stub <path> <exit> <stdout> <stderr> — an empty <stderr> writes no byte to it.
stub() {
  printf '%s' "$3" > "$1.out"
  printf '%s' "$4" > "$1.err"
  printf '#!/usr/bin/env bash\ncat %q\ncat %q >&2\nexit %d\n' "$1.out" "$1.err" "$2" > "$1"
  chmod +x "$1"
}

# gather <language> <tool> — the gather exits 0 and reports [] for the tool.
gather() {
  PATH="$STUB:$PATH" bash "$SCRIPTS/gather-$1-findings.sh" "$R" > "$OUT" || { echo "$1 gather failed"; return 1; }
  [ "$(jq -c --arg t "$2" '.findings_by_tool[$t]' "$OUT")" = "[]" ]
}

# tool_notes <prefix> — the notes starting with it, in any case, one a line.
tool_notes() { jq -r --arg p "$1" '.notes[] | select(ascii_downcase | startswith($p | ascii_downcase))' "$OUT"; }

# track <tool> — the tracker runs on the gather's output, issue #7 open for <tool>.
track() {
  : > "$GH_LOG"
  run env PATH="$STUB:$PATH" GH_OPEN_TOOL="$1" zsh "$TRACK" --findings "$OUT" --repo "$R"
  [ "$status" -eq 0 ]
}

# noted_and_open <language> <tool> <prefix> <note> — the gather writes exactly
# <note> for the tool, and the tracker leaves #7 open and quotes it.
noted_and_open() {
  gather "$1" "$2" || return 1
  [ "$(tool_notes "$3")" = "$4" ] || { echo "$1: got '$(tool_notes "$3")', want '$4'"; return 1; }
  track "$2" || return 1
  contains "$output" "skipped:   #7 ($2 gather failed or did not run, issue left open) — $4" || return 1
  [ "$(grep -c '^issue close' "$GH_LOG")" -eq 0 ]
}

# clean_and_closed <language> <tool> <prefix> <note> — a clean scan's notes are
# exactly <note>, and the tracker closes #7.
clean_and_closed() {
  gather "$1" "$2" || return 1
  [ "$(tool_notes "$3")" = "$4" ] || { echo "$1: got '$(tool_notes "$3")', want '$4'"; return 1; }
  track "$2" || return 1
  contains "$output" "closed:    #7 ($2 → 0 findings)" || return 1
  [ "$(grep -c '^issue close 7 ' "$GH_LOG")" -eq 1 ]
}

# vendor_setup — every vendor source is configured, in a Spring Boot 4.0.1
# repository, and no vendor PR is open. Each listing is a stub of its own:
# gh-dependabot, gh-renovate, gh-snyk-fix, gh-snyk-upgrade and, for Spring's one
# search, gh-snyk; gh-auth answers `gh auth status`.
vendor_setup() {
  local listing
  printf 'version: 2\nupdates: []\n' > "$R/.github/dependabot.yml"
  printf '{ "extends": ["config:recommended"] }\n' > "$R/renovate.json"
  printf 'plugins { id("org.springframework.boot") version "4.0.1" }\n' > "$R/build.gradle.kts"
  cat > "$STUB/gh" <<'GH'
#!/usr/bin/env bash
case "$* " in
  "auth status "*) exec "${0%/*}/gh-auth" ;;
  "pr list "*"--author app/dependabot "*) exec "${0%/*}/gh-dependabot" ;;
  "pr list "*"--author app/renovate "*) exec "${0%/*}/gh-renovate" ;;
  "pr list "*"--search head:snyk-fix- "*) exec "${0%/*}/gh-snyk-fix" ;;
  "pr list "*"--search head:snyk-upgrade- "*) exec "${0%/*}/gh-snyk-upgrade" ;;
  "pr list "*"--search head:snyk- "*) exec "${0%/*}/gh-snyk" ;;
esac
echo "unexpected gh call: $*" >&2
exit 99
GH
  stub "$STUB/gh-auth" 0 '' ''
  for listing in dependabot renovate snyk-fix snyk-upgrade snyk; do
    stub "$STUB/gh-$listing" 0 '[]' ''
  done
}

# vendor_fail <exit> <stderr> — every vendor PR listing fails that way.
vendor_fail() {
  local listing
  for listing in dependabot renovate snyk-fix snyk-upgrade snyk; do
    stub "$STUB/gh-$listing" "$1" '' "$2"
  done
}

# vendor_gather <language> — the gather exits 0.
vendor_gather() {
  local script=(bash "$SCRIPTS/gather-$1-findings.sh")
  [ "$1" != spring ] || script=(zsh "$SCRIPTS/gather-spring-findings.zsh")
  PATH="$STUB:$PATH" "${script[@]}" "$R" > "$OUT" || { echo "$1 gather failed"; return 1; }
}

# vendor_prs <tool> — the PR numbers in the tool's findings, as one JSON array.
vendor_prs() { jq -c --arg t "$1" '[.findings_by_tool[$t][].number]' "$OUT"; }

# vendor_noted <language> [<note>...] — the gather's listing failure notes are
# exactly these, in this order.
vendor_noted() {
  local lang="$1" got want
  shift
  got="$(jq -c '[.notes[] | select(contains("PR listing (failed)"))]' "$OUT")"
  want="$(jq -cn '$ARGS.positional' --args -- "$@")"
  [ "$got" = "$want" ] || { echo "$lang: got $got, want $want"; return 1; }
}
