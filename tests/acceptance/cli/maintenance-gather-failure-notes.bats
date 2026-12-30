#!/usr/bin/env bats
#
# Acceptance cases for "a failed gather closes debt issues" (#3989) — the
# `cli`-tooled test_cases[] of its story-spec, one test per `tc-*` id:
#
#   tc-happy-clean-ruff-closes               #4020
#   tc-happy-clean-sonarcloud-closes         #4021
#   tc-corner-code-scanning-silent-failure   #4022
#   tc-corner-container-scan-silent-failure  #4023
#   tc-error-ruff-unknown-rule               #4024
#   tc-error-sonarcloud-unexpected-death     #4025
#
# The use case: a maintainer runs /development:maintenance on invoice-service
# and trusts that a debt issue closed as resolved means its tool really scanned
# the repository. Each case runs a gather and then the debt tracker on its
# output, with issue #7 open for the tool.
#
# The gathers' helpers, ruff and `gh` are stubs, so the cases run offline.

bats_require_minimum_version 1.5.0
load ../../assertions
load ../../gather-notes

setup() { gather_notes_setup "$(cd "$BATS_TEST_DIRNAME/../../.." && pwd)"; }

@test "tc-happy-clean-ruff-closes: a clean ruff scan closes the ruff issue (#4020)" {
  clean_and_closed python ruff ruff ""
}

@test "tc-happy-clean-sonarcloud-closes: a clean fetch closes the sonarcloud issue in all four (#4021)" {
  for lang in python java go swift; do
    clean_and_closed "$lang" sonarcloud sonarcloud \
      "SonarCloud: gathered 0 findings (0 issues + 0 hotspots). Quality Gate (main): PASS."
  done
}

@test "tc-corner-code-scanning-silent-failure: a silent failure leaves the issue open in all four (#4022)" {
  stub "$SCRIPTS/gather-github-security.zsh" 1 '' ''
  for lang in python java go swift; do
    noted_and_open "$lang" code_scanning_alerts "code scanning" \
      "Code Scanning gather (failed): exit status 1 with no error output"
  done
}

@test "tc-corner-container-scan-silent-failure: a silent failure leaves the issue open (#4023)" {
  stub "$SCRIPTS/gather-container-scan.zsh" 1 '' ''
  noted_and_open python container_scan "container scan" \
    "Container scan gather (failed): exit status 1 with no error output"
}

@test "tc-error-ruff-unknown-rule: a rejected ruff config leaves the ruff issue open (#4024)" {
  stub "$STUB/ruff" 2 '' $'ruff failed\n  Cause: Unknown rule selector: `ZZZ999`\n'
  noted_and_open python ruff ruff 'ruff gather (failed): ruff failed   Cause: Unknown rule selector: `ZZZ999`'
}

@test "tc-error-sonarcloud-unexpected-death: a helper that dies leaves the issue open in all four (#4025)" {
  local line='jq: error (at <stdin>:1): Cannot index number with "type"'
  stub "$SCRIPTS/gather-sonarcloud.zsh" 5 '' $'Fetching open issues...\n'"$line"$'\n'
  for lang in python java go swift; do
    noted_and_open "$lang" sonarcloud sonarcloud "SonarCloud gather (failed): $line"
  done
}
