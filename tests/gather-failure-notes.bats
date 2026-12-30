#!/usr/bin/env bats
#
# A failed helper always leaves a failure note the debt tracker recognises, in
# gather-python-findings.sh, gather-java-findings.sh, gather-go-findings.sh and
# gather-swift-findings.sh (#3989). Without one, its [] reads as a clean scan
# and track-debt-issues.zsh closes the tool's debt issue.
#
# gather-notes.bash builds the script paths, so select-tests.zsh cannot extract
# them from this file; these headers map them.
# covers: development/skills/maintenance/scripts/gather-python-findings.sh
# covers: development/skills/maintenance/scripts/gather-java-findings.sh
# covers: development/skills/maintenance/scripts/gather-go-findings.sh
# covers: development/skills/maintenance/scripts/gather-swift-findings.sh
# covers: development/skills/maintenance/scripts/track-debt-issues.zsh

bats_require_minimum_version 1.5.0
load assertions
load gather-notes

setup() { gather_notes_setup "$(cd "$BATS_TEST_DIRNAME/.." && pwd)"; }

@test "#3989 a failed Code Scanning helper is always noted, by its error or its exit status" {
  for lang in python java go swift; do
    stub "$SCRIPTS/gather-github-security.zsh" 1 '' $'gh: Not Found\n(HTTP 404)\n'
    noted_and_open "$lang" code_scanning_alerts "code scanning" "Code Scanning gather (failed): gh: Not Found (HTTP 404)"
    # Blank output is no error text either.
    for err in '' $'\n \n'; do
      stub "$SCRIPTS/gather-github-security.zsh" 3 '' "$err"
      noted_and_open "$lang" code_scanning_alerts "code scanning" \
        "Code Scanning gather (failed): exit status 3 with no error output"
    done
  done
}

@test "#3989 a failed container scan helper is always noted, by its error or its exit status" {
  stub "$SCRIPTS/gather-container-scan.zsh" 1 '' 'gh: HTTP 502'
  noted_and_open python container_scan "container scan" "Container scan gather (failed): gh: HTTP 502"
  stub "$SCRIPTS/gather-container-scan.zsh" 3 '' ''
  noted_and_open python container_scan "container scan" \
    "Container scan gather (failed): exit status 3 with no error output"
}

@test "#3989 a failed SonarCloud helper is always noted as failed, whatever its last line says" {
  local own="SonarCloud issues fetch failed; see errors above."
  for lang in python java go swift; do
    # The helper's own failure line, after other output.
    stub "$SCRIPTS/gather-sonarcloud.zsh" 1 '{"findings":[],"quality_gate":null}' $'Fetching open issues...\n'"$own"$'\n'
    noted_and_open "$lang" sonarcloud sonarcloud "SonarCloud gather (failed): $own"
    # A death outside its error handling, its last line followed by a blank one.
    stub "$SCRIPTS/gather-sonarcloud.zsh" 5 '' $'Fetching open issues...\njq: error: Cannot index number\n\n'
    noted_and_open "$lang" sonarcloud sonarcloud "SonarCloud gather (failed): jq: error: Cannot index number"
    # A death right after the success line is still a failure.
    stub "$SCRIPTS/gather-sonarcloud.zsh" 5 '' "$SONAR_CLEAN"
    noted_and_open "$lang" sonarcloud sonarcloud "SonarCloud gather (failed): $SONAR_CLEAN"
    stub "$SCRIPTS/gather-sonarcloud.zsh" 3 '' ''
    noted_and_open "$lang" sonarcloud sonarcloud "SonarCloud gather (failed): exit status 3 with no error output"
  done
}

@test "#3989 a clean scan keeps its note, or none, and its debt issue is closed" {
  local ok="Code Scanning fetched 0 open alerts from acme/invoice-service"
  for lang in python java go swift; do
    clean_and_closed "$lang" sonarcloud sonarcloud "$SONAR_CLEAN"
    clean_and_closed "$lang" code_scanning_alerts "code scanning" ""
  done
  clean_and_closed python container_scan "container scan" ""
  stub "$SCRIPTS/gather-sonarcloud.zsh" 0 '{"findings":[],"quality_gate":null}' ''
  stub "$SCRIPTS/gather-github-security.zsh" 0 '{"code_scanning_alerts":[]}' "$ok"
  stub "$SCRIPTS/gather-container-scan.zsh" 0 '{"container_scan":[]}' 'container scan: 0 CVEs'
  for lang in python java go swift; do
    clean_and_closed "$lang" sonarcloud sonarcloud ""
    clean_and_closed "$lang" code_scanning_alerts "code scanning" "Code Scanning gather (ok): $ok"
  done
  clean_and_closed python container_scan "container scan" "Container scan gather (ok): container scan: 0 CVEs"
}

@test "#3989 a failed swift-format run is noted, and a clean or violating one is not" {
  printf '{ "version": 1 }\n' > "$R/.swift-format"
  # The error names a Swift file, but no line of it is a violation.
  stub "$STUB/swift-format" 70 '' $'error: ./Sources/App.swift: could not be opened\n'
  gather swift format_lint
  [ "$(tool_notes format_lint)" = "format_lint: swift-format lint exited 70 without a violation signature; findings could not be collected." ]
  stub "$STUB/swift-format" 0 '' ''
  gather swift format_lint
  [ -z "$(tool_notes format_lint)" ]
  stub "$STUB/swift-format" 1 '' $'Sources/App.swift:3:1: warning: [Indentation] indent by 2 spaces\n'
  PATH="$STUB:$PATH" bash "$SCRIPTS/gather-swift-findings.sh" "$R" > "$OUT"
  [ "$(jq -c '[.findings_by_tool.format_lint[].component]' "$OUT")" = '["Sources/App.swift"]' ]
  [ -z "$(tool_notes format_lint)" ]
}
