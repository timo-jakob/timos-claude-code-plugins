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

# incomplete_scan <exit> <swift-format output> <error> — App.swift is the only
# finding, and the note says the scan was incomplete and why.
incomplete_scan() {
  stub "$STUB/swift-format" "$1" '' "$2"
  PATH="$STUB:$PATH" bash "$SCRIPTS/gather-swift-findings.sh" "$R" > "$OUT" || return 1
  [ "$(jq -c '[.findings_by_tool.format_lint[].component]' "$OUT")" = '["Sources/App.swift"]' ] || return 1
  [ "$(tool_notes format_lint)" = "format_lint: the swift-format lint scan was incomplete, so files with violations may be missing from the findings: $3" ] || return 1
  # No second line of the output leaked in as a note of its own.
  [ -z "$(tool_notes '<unknown>')" ]
}

@test "#4035 a swift-format run that fails partway lists its violations and notes the incomplete scan" {
  printf '{ "version": 1 }\n' > "$R/.swift-format"
  # The lines are swift-format 6.3's own, and it exits 1 for all of them.
  local bad=$'Sources/App.swift:3:1: error: [Indentation] indent by 2 spaces\n'
  local unreadable='<unknown>: error: Unable to open Sources/Invoice.swift: file is not readable or does not exist'
  local unparsable="$R/Sources/Tax.swift:1:8: error: expected ')' to end parameter clause"
  incomplete_scan 1 "$unreadable"$'\n'"$bad" "$unreadable"
  # A file it could not parse was not checked, so it is no finding. The note
  # quotes the first error only.
  incomplete_scan 1 "$bad$unparsable"$'\n'"$unreadable"$'\n' "$unparsable"
  # A crash after the first violations.
  incomplete_scan 133 "$bad" "exit status 133 with no error output"
}

@test "#4035 violations alone leave no incomplete-scan note, whatever their text says" {
  printf '{ "version": 1 }\n' > "$R/.swift-format"
  stub "$STUB/swift-format" 1 '' $'Sources/App.swift:3:1: error: [NoBlockComments] replace "error: " comment\nSources/Tax.swift:9:5: warning: [Spacing] add 1 space\n'
  PATH="$STUB:$PATH" bash "$SCRIPTS/gather-swift-findings.sh" "$R" > "$OUT"
  [ "$(jq -c '[.findings_by_tool.format_lint[].component]' "$OUT")" = '["Sources/App.swift","Sources/Tax.swift"]' ]
  [ -z "$(tool_notes format_lint)" ]
}

@test "#4035 a run that only fails to parse a file lists no finding and is noted as failed" {
  printf '{ "version": 1 }\n' > "$R/.swift-format"
  stub "$STUB/swift-format" 1 '' "$R/Sources/Tax.swift:1:8: error: expected ')' to end parameter clause"$'\n'
  gather swift format_lint
  [ "$(tool_notes format_lint)" = "format_lint: swift-format lint exited 1 without a violation signature; findings could not be collected." ]
}
