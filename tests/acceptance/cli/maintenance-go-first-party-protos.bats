#!/usr/bin/env bats
#
# Acceptance cases for "a vendored .proto is not the repo's contract" (#4062) —
# the `cli`-tooled test_cases[] of its story-spec, one test per `tc-*` id:
#
#   tc-happy-first-party-beside-vendored  #4068
#   tc-corner-vendored-only               #4069
#   tc-corner-vendored-annotation-only    #4070
#   tc-corner-nested-module-vendor        #4071
#   tc-corner-vendor-domain-directory     #4072
#   tc-error-unreadable-directory         #4073
#
# The use case: a maintainer runs /development:maintenance on a Go repository
# that vendors its dependencies and gets gRPC and REST contract findings only
# for the protos the repository owns. No case needs the network.

bats_require_minimum_version 1.5.0
load ../../assertions

setup() {
  export HOME="$BATS_TEST_TMPDIR/home"
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/../../.." && pwd)"
  R="$BATS_TEST_TMPDIR/job-service"
  mkdir -p "$HOME" "$R"
  printf 'module github.com/acme/job-service\n\ngo 1.24\n' > "$R/go.mod"
}

teardown() { [ ! -d "$R/restricted" ] || chmod 700 "$R/restricted"; }

gather() {
  run --separate-stderr bash "$REPO_ROOT/development/skills/maintenance/scripts/gather-go-findings.sh" "$R"
  [ "$status" -eq 0 ]
}

# plain_proto <path> — a message-only .proto, as gogo.proto or an internal ledger.
plain_proto() {
  mkdir -p "$(dirname "$R/$1")"
  printf 'syntax = "proto3";\npackage ledger.v1;\n\nmessage Entry {\n  string id = 1;\n}\n' > "$R/$1"
}

# rest_proto <path> — a .proto that declares a REST route.
rest_proto() {
  mkdir -p "$(dirname "$R/$1")"
  printf 'syntax = "proto3";\npackage job.v1;\n\nimport "google/api/annotations.proto";\n\nservice JobService {\n  rpc GetJob(GetJobRequest) returns (Job) {\n    option (google.api.http) = { get: "/v1/jobs/{id}" };\n  }\n}\n' > "$R/$1"
}

# configured <grpc> <api_contract> — both flags, and a findings key exactly where true.
configured() {
  [ "$(jq -c '[.tooling_configured | .grpc, .api_contract]' <<<"$output")" = "[$1,$2]" ]
  [ "$(jq -c '[.findings_by_tool | has("grpc", "api_contract")]' <<<"$output")" = "[$1,$2]" ]
}

# components — each finding's component, grpc first.
components() { jq -c '[.findings_by_tool | .grpc[]?, .api_contract[]? | .component]' <<<"$output"; }

@test "tc-happy-first-party-beside-vendored: both findings name the repo's own proto (#4068)" {
  rest_proto proto/job/v1/job.proto
  rest_proto vendor/github.com/grpc-ecosystem/grpc-gateway/examples/echo.proto
  gather
  configured true true
  [ "$(components)" = '["proto/job/v1/job.proto","proto/job/v1/job.proto"]' ]
}

@test "tc-corner-vendored-only: vendored protos alone configure neither tool (#4069)" {
  plain_proto vendor/github.com/gogo/protobuf/gogoproto/gogo.proto
  rest_proto vendor/github.com/grpc-ecosystem/grpc-gateway/examples/echo.proto
  gather
  configured false false
}

@test "tc-corner-vendored-annotation-only: a vendored annotation declares no REST surface (#4070)" {
  plain_proto proto/ledger.proto
  rest_proto vendor/github.com/grpc-ecosystem/grpc-gateway/examples/echo.proto
  gather
  configured true false
}

@test "tc-corner-nested-module-vendor: a nested module's vendor directory is ignored (#4071)" {
  rest_proto services/foo/vendor/github.com/grpc-ecosystem/grpc-gateway/examples/echo.proto
  printf 'module github.com/acme/job-service/services/foo\n\ngo 1.24\n' > "$R/services/foo/go.mod"
  gather
  configured false false
}

@test "tc-corner-vendor-domain-directory: a vendor domain directory is the repo's own (#4072)" {
  rest_proto proto/vendor/v1/vendor.proto
  gather
  configured true true
  [ "$(components)" = '["proto/vendor/v1/vendor.proto","proto/vendor/v1/vendor.proto"]' ]
}

@test "tc-error-unreadable-directory: the repo's own proto is found past an unreadable directory (#4073)" {
  [ "$(id -u)" -ne 0 ] || skip "root reads a mode-000 directory"
  mkdir "$R/restricted"
  plain_proto vendor/github.com/gogo/protobuf/gogoproto/gogo.proto
  plain_proto proto/ledger.proto
  chmod 000 "$R/restricted"
  gather
  configured true false
  [ "$(components)" = '["proto/ledger.proto"]' ]
}
