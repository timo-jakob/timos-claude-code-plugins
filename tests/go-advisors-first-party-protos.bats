#!/usr/bin/env bats
#
# The Go proto advisors audit first-party protos only (#4062, #4063).
#
# gather-go-findings.sh leaves vendored protos out when it decides whether
# `grpc` and `api_contract` are configured. Both advisors look for protos
# themselves, so each states the same rule once, under *Inputs*, and points to
# it from the steps that locate protos. These pin that text by content.

load assertions

setup() {
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  GRPC="$REPO_ROOT/development-go/agents/go-grpc-advisor.md"
  API="$REPO_ROOT/development-go/agents/go-api-contract-advisor.md"
  SKILL="$REPO_ROOT/development-go/skills/maintenance/SKILL.md"
  RULE="First-party means outside \`.git/\`, any \`third_party/\`, and a \`vendor/\` directory beside a \`go.mod\` or \`go.work\`; a \`vendor/\` directory with neither beside it is the repo's own."
}

# A file's text on one line, so a needle survives re-wrapping. A blockquote's
# leading `>` goes too.
_flat() {
  sed 's/^ *> //' "$1" | tr -s '[:space:]' ' '
}

# The same for the `## ` section whose heading line starts with $2.
_section() {
  awk -v h="## $2" 'index($0, h) == 1 { on = 1; next } /^## / { on = 0 } on' "$1" |
    tr -s '[:space:]' ' '
}

@test "#4063 go-grpc-advisor states the first-party rule under Inputs and audits no other proto" {
  local inputs
  inputs="$(_section "$GRPC" 'Inputs')"
  contains "$inputs" 'whether **first-party** `.proto` files exist'
  contains "$inputs" "$RULE"
  contains "$inputs" "Only these are the repo's contract: audit no other \`.proto\`."
}

@test "#4063 go-grpc-advisor locates only first-party protos, in the decision and in the procedure" {
  contains "$(_section "$GRPC" 'Decision per finding')" \
    '**Locate the first-party `.proto` files** (`**/*.proto`, less what *Inputs* leaves out)'
  contains "$(_section "$GRPC" 'Decision per finding')" 'First-party `.proto` files exist but there'"'"'s no `buf.gen.yaml`'
  contains "$(_section "$GRPC" 'Procedure')" 'Locate the first-party `.proto` files (*Inputs*)'
}

@test "#4063 go-api-contract-advisor states the first-party rule under Inputs, for every stage" {
  local inputs
  inputs="$(_section "$API" 'Inputs')"
  contains "$inputs" 'at least one **first-party** `.proto` carries a `google.api.http` annotation'
  contains "$inputs" "$RULE"
  contains "$inputs" 'In every stage only first-party protos count. The others stay readable as imports and are never audited.'
}

@test "#4063 go-api-contract-advisor judges annotations and registration on first-party protos only" {
  local decision
  decision="$(_section "$API" 'Decision per finding')"
  contains "$decision" '**Locate the first-party protos (*Inputs*) + their `google.api.http` annotations.** For each service they declare'
  contains "$decision" 'handler for **each** service the first-party protos declare? Such a service'"'"'s `*.pb.gw.go` whose `Register…Handler` is never called is a dead facade'
  contains "$decision" 'A service the first-party protos declare has generated gateway output but is never registered'
  contains "$decision" 'sits next to annotated first-party protos'
  contains "$(_section "$API" 'Procedure')" 'Locate the first-party protos + their `google.api.http` annotations'
}

@test "#4063 a gateway route for a vendored service is no dead route" {
  contains "$(_section "$API" 'Decision per finding')" \
    'a registration points at a service that no proto, vendored or not, declares any more (dead route)'
}

@test "#4063 an unconfigured repo is told that no first-party proto was found" {
  contains "$(_section "$GRPC" 'If `configured == false`')" '"summary": "No first-party .proto files found.'
  contains "$(_section "$API" 'If `configured == false`')" '"summary": "No google.api.http annotations found in first-party protos'
  contains "$(_flat "$SKILL")" 'render "`<X>`: no first-party `.proto` / no first-party `google.api.http` — nothing to audit'
}
