#!/usr/bin/env bats
#
# The linked reference documents pages (#3358, epic #3198): the how-to, the
# target-architecture format reference and the explanation.
#
# The strict docs build catches an omitted nav entry and a broken link, but not a
# page that drops a step, a rule it no longer names, a URL that points at a real
# docs repository, or a pillar link in a form that does not resolve from
# docs/explanation/. These cases pin those claims.

bats_require_minimum_version 1.5.0

load assertions

setup() {
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  HOWTO="$REPO_ROOT/docs/how-to/link-your-reference-documents.md"
  REFERENCE="$REPO_ROOT/docs/reference/target-architecture.md"
  EXPLAIN="$REPO_ROOT/docs/explanation/linked-reference-documents.md"
  VALIDATOR="$REPO_ROOT/development/scripts/reference-docs/validate-target-architecture.zsh"
}

# foreign_urls <file> — print every absolute URL in <file>, a `git@host:path`
# remote included, whose host is not example.com (or a subdomain of it) and
# which does not start with one of this repository's two own prefixes. An empty
# output is a clean page.
foreign_urls() {
  local url host
  grep -oE "[a-zA-Z][a-zA-Z0-9+.-]*://[^[:space:]<>()\`\"']+" "$1" | while IFS= read -r url; do
    case "$url" in
      https://github.com/timo-jakob/timos-claude-code-plugins/*) continue ;;
      https://timo-jakob.github.io/timos-claude-code-plugins/*) continue ;;
    esac
    host="${url#*://}"
    host="${host%%/*}"
    host="${host##*@}"
    host="${host%%:*}"
    case "$host" in
      example.com|*.example.com) ;;
      *) printf '%s\n' "$url" ;;
    esac
  done
  grep -oE "[A-Za-z0-9._-]+@[A-Za-z0-9.-]+:[^[:space:]<>()\`\"']+" "$1" | while IFS= read -r url; do
    host="${url#*@}"
    host="${host%%:*}"
    case "$host" in
      example.com|*.example.com) ;;
      *) printf '%s\n' "$url" ;;
    esac
  done
}

# validator_rules — the rule names the validator's header comment lists, one per
# line: the comma-separated list after `where <rule> is one of`, up to its full
# stop.
validator_rules() {
  sed -n '/^# where <rule> is one of/,/\.$/p' "$VALIDATOR" \
    | sed -e 's/^# //' -e 's/where <rule> is one of//' -e 's/\.$//' \
    | tr ',' '\n' | tr -d ' ' | grep -v '^$'
}

@test "the three pages exist and each is in the mkdocs nav and in its bucket's index" {
  [ -f "$HOWTO" ]
  [ -f "$REFERENCE" ]
  [ -f "$EXPLAIN" ]
  run grep -cE 'how-to/link-your-reference-documents\.md|reference/target-architecture\.md|explanation/linked-reference-documents\.md' "$REPO_ROOT/mkdocs.yml"
  [ "$status" -eq 0 ]
  [ "$output" -eq 3 ]
  run grep -qF '(link-your-reference-documents.md)' "$REPO_ROOT/docs/how-to/index.md"
  [ "$status" -eq 0 ]
  run grep -qF '(target-architecture.md)' "$REPO_ROOT/docs/reference/index.md"
  [ "$status" -eq 0 ]
  run grep -qF '(linked-reference-documents.md)' "$REPO_ROOT/docs/explanation/index.md"
  [ "$status" -eq 0 ]
}

@test "every absolute URL on the three pages is invented or this repository's own" {
  local page
  for page in "$HOWTO" "$REFERENCE" "$EXPLAIN"; do
    run foreign_urls "$page"
    [ "$status" -eq 0 ]
    [ -z "$output" ]
  done
  # The how-to shows both remote forms, so both branches of the check are live.
  run grep -cE 'https://example\.com/|git@[a-z.]*example\.com:' "$HOWTO"
  [ "$output" -ge 2 ]
}

@test "NON-VACUITY: the URL check names a real host in either form, and passes the allowed ones" {
  local fixture="$BATS_TEST_TMPDIR/page.md"
  printf '%s\n' 'See https://docs.example.com/x and https://example.com/y.' \
    'Our [contract](https://github.com/timo-jakob/timos-claude-code-plugins/blob/main/ARCHITECTURE.md).' \
    'Not https://github.com/acme/platform-docs.git nor git@gitlab.acme.io:acme/platform-docs.git.' \
    'Nor https://example.com.evil.io/z or git@sub.example.com:fine/repo.git.' > "$fixture"
  run foreign_urls "$fixture"
  [ "$status" -eq 0 ]
  contains "$output" 'https://github.com/acme/platform-docs.git'
  contains "$output" 'git@gitlab.acme.io:acme/platform-docs.git'
  contains "$output" 'https://example.com.evil.io/z'
  lacks "$output" 'docs.example.com'
  lacks "$output" 'timos-claude-code-plugins'
  lacks "$output" 'sub.example.com'
}

@test "every rule the validator's header names appears in backticks on the reference page" {
  run validator_rules
  [ "$status" -eq 0 ]
  local -a rules=()
  local rule
  while IFS= read -r rule; do rules+=("$rule"); done <<< "$output"
  # the header lists ten today; fewer means the parse broke, not that rules went
  [ "${#rules[@]}" -ge 10 ]
  contains "$output" 'schema'
  contains "$output" 'stale-prose'
  for rule in "${rules[@]}"; do
    run grep -qF "\`$rule\`" "$REFERENCE"
    [ "$status" -eq 0 ] || { echo "missing rule on the reference page: $rule"; return 1; }
  done
}

@test "the reference page states the validator's three exit codes" {
  local page
  page="$(tr -s '[:space:]' ' ' < "$REFERENCE")"
  contains "$page" '| 0 | valid'
  contains "$page" '| 1 | invalid'
  contains "$page" '| 2 | a usage error'
  contains "$page" 'docs/architecture/target-architecture.md'
}

@test "the reference page's worked example follows the contract the page describes" {
  local example="$BATS_TEST_TMPDIR/example.json"
  sed -n '/^```json$/,/^```$/p' "$REFERENCE" | sed -e '1d' -e '$d' > "$example"
  run jq -e '.schema == "target-architecture/v1" and (.clauses | length) >= 2 and ([.changes[].affects[]] | length) >= 1' "$example"
  [ "$status" -eq 0 ]
  run jq -e 'all(.clauses[]; (.id | test("^TA-[0-9]+$")) and (has("statement") != has("ref")))' "$example"
  [ "$status" -eq 0 ]
  run jq -e 'all(.changes[]; (.id | test("^TC-[0-9]{4}-[0-9]{2}-[0-9]+$")) and .id[3:10] == .date[0:7])' "$example"
  [ "$status" -eq 0 ]
  run jq -e '[.clauses[].id] as $ids | all(.changes[].affects[]; IN($ids[]))' "$example"
  [ "$status" -eq 0 ]
}

@test "the how-to names the flag, the mount, the marker, the CLAUDE.md section and the init line" {
  contains "$(cat "$HOWTO")" '--docs-repo'
  contains "$(cat "$HOWTO")" 'linked-docs/'
  contains "$(cat "$HOWTO")" 'reference-docs = true'
  contains "$(cat "$HOWTO")" '## Linked reference documents'
  contains "$(cat "$HOWTO")" 'git submodule update --init'
  contains "$(tr -s '[:space:]' ' ' < "$HOWTO")" 'A Dependabot pull request that moves the pin is closed, not merged.'
}

@test "the explanation page links Which document decides and every pillar link resolves from docs/explanation/" {
  run grep -cF 'ARCHITECTURE.md#which-document-decides' "$EXPLAIN"
  [ "$output" -ge 1 ]
  # at least one pillar link, so the form check below is not vacuous
  run grep -oE '\]\([^)]*pillar-[^)]*\)' "$EXPLAIN"
  [ "$status" -eq 0 ]
  [ -n "$output" ]
  local link
  while IFS= read -r link; do
    run grep -qxE '\]\(philosophy\.md#pillar-[1-6]\)' <<< "$link"
    [ "$status" -eq 0 ] || { echo "pillar link in the wrong form: $link"; return 1; }
  done < <(grep -oE '\]\([^)]*pillar-[^)]*\)' "$EXPLAIN")
}

@test "the explanation page names the three stops a repo owner fixes" {
  local page
  page="$(tr -s '[:space:]' ' ' < "$EXPLAIN")"
  contains "$page" 'a submodule declared in `.gitmodules` is not initialised'
  contains "$page" 'checked out at a commit other than its pin'
  contains "$page" 'the target architecture is rejected by the validator'
  contains "$page" 'never quotes the clause'
}
