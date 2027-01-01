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
# And of "a failed vendor PR listing reads as no open vendor PRs" (#4061):
#
#   tc-happy-listings-succeed                #4076
#   tc-corner-no-open-prs                    #4077
#   tc-corner-one-snyk-search-fails          #4078
#   tc-corner-swift-gh-unauthenticated       #4079
#   tc-error-listing-fails-with-message      #4080
#   tc-error-listing-fails-silently          #4081
#   tc-error-spring-listing-fails            #4082
#
# There, the maintainer trusts that an empty vendor PR list means that no
# vendor pull request is open.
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

@test "tc-happy-listings-succeed: an open Dependabot PR is listed in all four (#4076)" {
  vendor_setup
  stub "$STUB/gh-dependabot" 0 '[{"number":12,"title":"Bump swift-log from 1.5.0 to 1.6.0","body":"","headRefName":"dependabot/swift/swift-log-1.6.0"}]' ''
  for lang in swift go java python; do
    vendor_gather "$lang"
    [ "$(vendor_prs dependabot)" = "[12]" ]
    vendor_noted "$lang"
  done
}

@test "tc-corner-no-open-prs: no open vendor PR gives [] and no failure note (#4077)" {
  vendor_setup
  vendor_gather swift
  for tool in dependabot snyk_prs renovate; do
    [ "$(vendor_prs "$tool")" = "[]" ]
  done
  vendor_noted swift
}

@test "tc-corner-one-snyk-search-fails: the other search's PR is kept in all four (#4078)" {
  vendor_setup
  stub "$STUB/gh-snyk-fix" 1 '' 'API rate limit exceeded'
  stub "$STUB/gh-snyk-upgrade" 0 '[{"number":15,"title":"[Snyk] Upgrade swift-nio","body":"","headRefName":"snyk-upgrade-15"}]' ''
  for lang in swift go java python; do
    vendor_gather "$lang"
    [ "$(vendor_prs snyk_prs)" = "[15]" ]
    vendor_noted "$lang" "Snyk PR listing (failed): API rate limit exceeded (search: head:snyk-fix-)"
  done
}

@test "tc-corner-swift-gh-unauthenticated: the Swift gather says gh is not authenticated (#4079)" {
  vendor_setup
  stub "$STUB/gh-auth" 1 '' 'You are not logged into any GitHub hosts.'
  vendor_gather swift
  for tool in dependabot snyk_prs renovate; do
    [ "$(vendor_prs "$tool")" = "[]" ]
  done
  [ "$(jq -r '.notes[] | select(contains("'"'gh' is not available/authenticated"'"))' "$OUT")" = \
"dependabot is configured but 'gh' is not available/authenticated; can't list open Dependabot PRs.
.snyk file present but 'gh' is not available/authenticated; can't list open Snyk PRs.
renovate is configured but 'gh' is not available/authenticated; can't list open Renovate PRs." ]
}

@test "tc-error-listing-fails-with-message: every failed listing quotes gh's error in all four (#4080)" {
  vendor_setup
  vendor_fail 1 'API rate limit exceeded'
  for lang in swift go java python; do
    vendor_gather "$lang"
    renovate=("Renovate PR listing (failed): API rate limit exceeded")
    # The Python gather has no Renovate source.
    [ "$lang" != python ] || renovate=()
    for tool in dependabot snyk_prs ${renovate:+renovate}; do
      [ "$(vendor_prs "$tool")" = "[]" ]
    done
    vendor_noted "$lang" "Dependabot PR listing (failed): API rate limit exceeded" \
      "Snyk PR listing (failed): API rate limit exceeded (search: head:snyk-fix-)" \
      "Snyk PR listing (failed): API rate limit exceeded (search: head:snyk-upgrade-)" \
      ${renovate[@]+"${renovate[@]}"}
  done
}

@test "tc-error-listing-fails-silently: a silent failure is noted by its exit status in all four (#4081)" {
  vendor_setup
  stub "$STUB/gh-dependabot" 4 '' ''
  for lang in swift go java python; do
    vendor_gather "$lang"
    [ "$(vendor_prs dependabot)" = "[]" ]
    vendor_noted "$lang" "Dependabot PR listing (failed): exit status 4 with no error output"
  done
}

@test "tc-error-spring-listing-fails: the Renovate upgrade is kept, the failed listing noted (#4082)" {
  vendor_setup
  stub "$STUB/gh-dependabot" 1 '' 'API rate limit exceeded'
  stub "$STUB/gh-renovate" 0 '[{"number":21,"title":"Update spring boot to v4.1.0","body":"","headRefName":"renovate/spring-boot"}]' ''
  vendor_gather spring
  [ "$(jq -c '[.findings_by_tool.spring_boot_upgrade[] | [.from_version, .to_version, .pr_number]]' "$OUT")" = '[["4.0.1","4.1.0",21]]' ]
  vendor_noted spring "spring_boot_upgrade: Dependabot PR listing (failed): API rate limit exceeded"
}
