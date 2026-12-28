#!/usr/bin/env bats
#
# Acceptance cases for "semgrep gather always fails" (#3962) — the `cli`-tooled
# test_cases[] of its story-spec, one test per `tc-*` id:
#
#   tc-happy-go-finding                 #3964
#   tc-happy-java-finding               #3965
#   tc-happy-python-finding             #3966
#   tc-corner-clean-repo                #3967
#   tc-corner-finding-with-parse-error  #3968
#   tc-error-stderr-message             #3969
#   tc-error-json-only-message          #3970
#
# The use case: a maintainer runs /development:maintenance on a Go, Java or
# Python repository and sees the real semgrep findings, or the real reason the
# scan failed, with no usage metrics sent from the repository.
#
# The happy and clean cases run the REAL semgrep, which downloads its rules, so
# they need the binary and network access and fail loudly without them. The
# others need a semgrep that fails on demand, so they stub it.

bats_require_minimum_version 1.5.0
load ../../assertions

setup() {
  export HOME="$BATS_TEST_TMPDIR/home"
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/../../.." && pwd)"
  SCRIPTS="$REPO_ROOT/development/skills/maintenance/scripts"
  R="$BATS_TEST_TMPDIR/invoice-service"
  STUB="$BATS_TEST_TMPDIR/bin"
  mkdir -p "$HOME" "$R" "$STUB"
  printf 'repos:\n  - repo: https://github.com/semgrep/semgrep\n    rev: v1.190.0\n    hooks:\n      - id: semgrep\n' \
    > "$R/.pre-commit-config.yaml"
}

gather() { run --separate-stderr env PATH="$STUB:$PATH" bash "$SCRIPTS/gather-$1-findings.sh" "$R"; }
semgrep_notes() { jq -r '.notes[] | select(test("semgrep"; "i"))' <<<"$output"; }

# stub_semgrep <exit> <stdout> <stderr>
stub_semgrep() {
  printf '%s' "$2" > "$STUB/out"
  printf '%s' "$3" > "$STUB/err"
  printf '#!/usr/bin/env bash\ncat %q\ncat %q >&2\nexit %d\n' "$STUB/out" "$STUB/err" "$1" > "$STUB/semgrep"
  chmod +x "$STUB/semgrep"
}

# reports_md5 <file> — the gather succeeded and holds an MD5 finding in <file>.
reports_md5() {
  [ "$status" -eq 0 ]
  [ "$(jq --arg f "$1" '[.findings_by_tool.semgrep[] | select((.check_id | test("md5")) and .path == $f)] | length > 0' <<<"$output")" = "true" ]
  [ -z "$(semgrep_notes)" ]
}

@test "tc-happy-go-finding: the Go gather reports the MD5 finding (#3964)" {
  printf 'module github.com/acme/invoice-service\n\ngo 1.24\n' > "$R/go.mod"
  printf 'package main\n\nimport (\n\t"crypto/md5"\n\t"fmt"\n)\n\nfunc main() {\n\tfmt.Printf("%%x\\n", md5.Sum([]byte("invoice-4711")))\n}\n' > "$R/main.go"
  gather go
  reports_md5 main.go
}

@test "tc-happy-java-finding: the Java gather reports the MD5 finding (#3965)" {
  printf 'import java.security.MessageDigest;\n\npublic class InvoiceDigest {\n  static byte[] digest(byte[] invoice) throws Exception {\n    return MessageDigest.getInstance("MD5").digest(invoice);\n  }\n}\n' > "$R/InvoiceDigest.java"
  gather java
  reports_md5 InvoiceDigest.java
}

@test "tc-happy-python-finding: the Python gather reports the MD5 finding (#3966)" {
  printf 'import hashlib\n\n\ndef digest(invoice):\n    return hashlib.md5(invoice).hexdigest()\n' > "$R/invoice_digest.py"
  gather python
  reports_md5 invoice_digest.py
}

@test "tc-corner-clean-repo: a completed scan with no results is [] and unnoted in all three (#3967)" {
  printf 'def total(amounts):\n    return sum(amounts)\n' > "$R/invoice.py"
  for lang in go java python; do
    gather "$lang"
    [ "$status" -eq 0 ]
    [ "$(jq -c '.findings_by_tool.semgrep' <<<"$output")" = "[]" ]
    [ -z "$(semgrep_notes)" ]
  done
}

@test "tc-corner-finding-with-parse-error: a syntax-error entry does not fail the scan (#3968)" {
  stub_semgrep 1 '{"results":[{"check_id":"insecure-hash-algorithm-md5","path":"invoice_digest.py"}],"errors":[{"code":3,"level":"warn","type":"Syntax error","message":"Syntax error at line legacy.py:3"}]}' ''
  for lang in go java python; do
    gather "$lang"
    reports_md5 invoice_digest.py
  done
}

@test "tc-error-stderr-message: a failure on stderr is quoted in a note of each gather (#3969)" {
  stub_semgrep 2 '' '[ERROR]: Cannot create auto config when metrics are off. Please allow metrics or run with a specific config.'
  for lang in go java python; do
    gather "$lang"
    [ "$status" -eq 0 ]
    [ "$(jq -c '.findings_by_tool.semgrep' <<<"$output")" = "[]" ]
    contains "$(semgrep_notes)" "Cannot create auto config when metrics are off. Please allow metrics or run with a specific config."
  done
}

@test "tc-error-json-only-message: a failure only in the JSON errors list is quoted too (#3970)" {
  for pair in go:golang java:java python:python; do
    message="Failed to download configuration from https://semgrep.dev/c/p/${pair##*:} HTTP 404."
    stub_semgrep 7 "{\"results\":[],\"errors\":[{\"code\":2,\"level\":\"error\",\"type\":\"SemgrepError\",\"message\":\"$message\"}]}" ''
    gather "${pair%%:*}"
    [ "$status" -eq 0 ]
    [ "$(jq -c '.findings_by_tool.semgrep' <<<"$output")" = "[]" ]
    contains "$(semgrep_notes)" "$message"
  done
}
