#!/usr/bin/env bats
#
# The grooming rules (#3781, task 2 of epic #3197):
# product/scripts/validate-grooming-rules.zsh checks one rules file against
# `grooming-rules/v1` (ARCHITECTURE.md, *Grooming rules contract*) and reports
# every violation as `grooming-rules: <rule>: <detail>`. The last tests pin the
# contract section's load-bearing sentences.
#
# One invented fixture is committed under tests/fixtures/product-grooming-rules/:
# a valid rules file with two active rules and one retired rule. setup() copies
# it into a throwaway directory, and each violating file is derived from the
# valid one by editing its block or its prose, so no violating file is committed.

bats_require_minimum_version 1.5.0

load assertions

setup() {
  # a git hook or `rebase --exec` exports these; nothing here may reach the
  # real repository, and CI's GITHUB_ACTIONS must not change any output
  unset GIT_DIR GIT_WORK_TREE GIT_COMMON_DIR GIT_INDEX_FILE GITHUB_ACTIONS
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  S="$REPO_ROOT/product/scripts/validate-grooming-rules.zsh"
  FIX="$REPO_ROOT/tests/fixtures/product-grooming-rules/grooming-rules.md"
  mkdir -p "$BATS_TEST_TMPDIR/docs/product"
  G="$BATS_TEST_TMPDIR/docs/product/grooming-rules.md"
  cp "$FIX" "$G"
}

# edit_block <jq-filter> — rewrite the file's json block through jq, leaving
# the prose (and so its hash) untouched
edit_block() {
  local block="$BATS_TEST_TMPDIR/block.json" out="$BATS_TEST_TMPDIR/rules.out"
  awk '/^```json$/ { f = 1; next } f && /^```$/ { exit } f' "$G" | jq "$1" > "$block"
  awk -v bf="$block" '
    /^```json$/ && !done { print; while ((getline l < bf) > 0) print l; skip = 1; done = 1; next }
    skip && /^```$/ { skip = 0 }
    !skip' "$G" > "$out"
  mv "$out" "$G"
}

# only_rule <rule> — the last run exited 1 with exactly one stderr line, for <rule>
only_rule() {
  [ "$status" -eq 1 ]
  [ -z "$output" ]
  [ "${#stderr_lines[@]}" -eq 1 ]
  starts_with "$stderr" "grooming-rules: $1: "
}

# valid — the last run exited 0 with the one success line
valid() {
  [ "$status" -eq 0 ]
  [ "$output" = "grooming-rules: valid" ]
  [ -z "$stderr" ]
}

@test "the valid fixture passes" {
  run --separate-stderr zsh "$S" "$G"
  valid
}

@test "a retired rule stays valid: the fixture's GR-2, and every rule retired" {
  awk '/^```json$/ { f = 1; next } f && /^```$/ { exit } f' "$G" > "$BATS_TEST_TMPDIR/block.json"
  run jq -r '.rules[] | select(.status == "retired") | .id' "$BATS_TEST_TMPDIR/block.json"
  [ "$output" = "GR-2" ]
  run --separate-stderr zsh "$S" "$G"
  valid
  edit_block '.rules |= map(.status = "retired")'
  run --separate-stderr zsh "$S" "$G"
  valid
}

@test "an empty rules list is valid" {
  edit_block '.rules = []'
  run --separate-stderr zsh "$S" "$G"
  valid
}

@test "the fixture passes this repo's markdownlint" {
  command -v markdownlint >/dev/null 2>&1 || skip "markdownlint not installed"
  run markdownlint --config "$REPO_ROOT/.markdownlint.jsonc" "$FIX"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "the fixture carries the two MD033 disable comments, one before <details> and one before <summary>" {
  run grep -c -x '<!-- markdownlint-disable-next-line MD033 -->' "$FIX"
  [ "$output" = "2" ]
  run grep -A1 -x '<!-- markdownlint-disable-next-line MD033 -->' "$FIX"
  contains "$output" $'<!-- markdownlint-disable-next-line MD033 -->\n<details>'
  [ "$(grep -B1 '^<summary>' "$FIX" | head -1)" = '<!-- markdownlint-disable-next-line MD033 -->' ]
}

@test "schema: a block whose schema is not grooming-rules/v1" {
  edit_block '.schema = "grooming-rules/v2"'
  run --separate-stderr zsh "$S" "$G"
  only_rule schema
  contains "$stderr" 'schema is grooming-rules/v2, expected "grooming-rules/v1"'
}

@test "schema: a block with no schema" {
  edit_block 'del(.schema)'
  run --separate-stderr zsh "$S" "$G"
  only_rule schema
  contains "$stderr" 'schema is missing'
}

@test "schema: no prose sentinels, a duplicated one, or swapped ones" {
  cp "$G" "$BATS_TEST_TMPDIR/valid.md"
  grep -v '^<!-- grooming-rules:prose:' "$G" > "$G.new"
  mv "$G.new" "$G"
  run --separate-stderr zsh "$S" "$G"
  only_rule schema
  contains "$stderr" 'found 0 and 0'
  awk '{ print } /^<!-- grooming-rules:prose:start -->$/ { print }' "$BATS_TEST_TMPDIR/valid.md" > "$G"
  run --separate-stderr zsh "$S" "$G"
  only_rule schema
  contains "$stderr" 'found 2 and 1'
  awk '/^<!-- grooming-rules:prose:start -->$/ { print "<!-- grooming-rules:prose:end -->"; next }
       /^<!-- grooming-rules:prose:end -->$/ { print "<!-- grooming-rules:prose:start -->"; next } 1' \
    "$BATS_TEST_TMPDIR/valid.md" > "$G"
  run --separate-stderr zsh "$S" "$G"
  only_rule schema
  contains "$stderr" 'comes before'
}

@test "schema: no fenced json block after the prose" {
  awk '/^```json$/ { f = 1; next } f && /^```$/ { f = 0; next } !f' "$G" > "$G.new"
  mv "$G.new" "$G"
  run --separate-stderr zsh "$S" "$G"
  only_rule schema
  contains "$stderr" 'no fenced json block follows the prose'
}

@test "schema: a json block that is not valid JSON" {
  awk '/^```json$/ { print; print "{ not json"; f = 1; next } f && /^```$/ { f = 0 } !f' "$G" > "$G.new"
  mv "$G.new" "$G"
  run --separate-stderr zsh "$S" "$G"
  only_rule schema
  contains "$stderr" 'the json block is not one valid JSON object'
}

@test "schema: a json block that is valid JSON but not one object" {
  local f
  for f in '[]' '., .' '[], .'; do
    cp "$FIX" "$G"
    edit_block "$f"
    run --separate-stderr zsh "$S" "$G"
    only_rule schema
    contains "$stderr" 'the json block is not one valid JSON object'
  done
}

@test "schema: a json block outside a <details> element" {
  grep -v '^</*details>$' "$G" > "$G.new"
  mv "$G.new" "$G"
  run --separate-stderr zsh "$S" "$G"
  only_rule schema
  contains "$stderr" 'not inside a <details> element'
  cp "$FIX" "$G"
  grep -v '^</details>$' "$G" > "$G.new"
  mv "$G.new" "$G"
  run --separate-stderr zsh "$S" "$G"
  only_rule schema
  contains "$stderr" 'not inside a <details> element'
  cp "$FIX" "$G"
  grep -v '^<details>$' "$G" > "$G.new"
  mv "$G.new" "$G"
  run --separate-stderr zsh "$S" "$G"
  only_rule schema
  contains "$stderr" 'not inside a <details> element'
}

@test "schema: a status that is neither active nor retired" {
  edit_block '.rules[0].status = "paused"'
  run --separate-stderr zsh "$S" "$G"
  only_rule schema
  contains "$stderr" 'GR-1: status is paused, expected active or retired'
}

@test "schema: an approved_at that is not a UTC time" {
  edit_block '.rules[2].approved_at = "2026-12-20"'
  run --separate-stderr zsh "$S" "$G"
  only_rule schema
  contains "$stderr" 'GR-3: approved_at 2026-12-20 is not a UTC time YYYY-MM-DDTHH:MM:SSZ'
  local t
  for t in 2026-12-20T10:00:00+02:00 2026-12-20T10:00:00 2026-13-20T10:00:00Z; do
    cp "$FIX" "$G"
    edit_block ".rules[2].approved_at = \"$t\""
    run --separate-stderr zsh "$S" "$G"
    only_rule schema
    contains "$stderr" "GR-3: approved_at $t is not a UTC time YYYY-MM-DDTHH:MM:SSZ"
  done
  cp "$FIX" "$G"
  edit_block '.rules[2].approved_at += "\n"'
  run --separate-stderr zsh "$S" "$G"
  only_rule schema
  contains "$stderr" 'grooming-rules: schema: GR-3: approved_at 2026-12-20T10:05:00Z  is not a UTC time'
}

@test "schema: an empty rule text" {
  edit_block '.rules[1].text = " "'
  run --separate-stderr zsh "$S" "$G"
  only_rule schema
  contains "$stderr" 'GR-2: text is empty or not a string'
}

@test "schema: a field the contract does not name, on the block and on a rule" {
  edit_block '.owner = "sam"'
  run --separate-stderr zsh "$S" "$G"
  only_rule schema
  contains "$stderr" 'owner is not a field of grooming-rules/v1'
  edit_block 'del(.owner) | .rules[0].scope = "settings"'
  run --separate-stderr zsh "$S" "$G"
  only_rule schema
  contains "$stderr" 'GR-1: scope is not a field of a rule'
}

@test "schema: rules that is not an array, and a rule that is not an object" {
  edit_block '.rules = {}'
  run --separate-stderr zsh "$S" "$G"
  only_rule schema
  contains "$stderr" 'rules is not an array'
  edit_block '.rules = ["GR-1"]'
  run --separate-stderr zsh "$S" "$G"
  only_rule schema
  contains "$stderr" 'rules[0] is not an object'
}

@test "schema: a prose_sha256 that is not 64 lowercase hex digits" {
  edit_block '.provenance.prose_sha256 = "ABC"'
  run --separate-stderr zsh "$S" "$G"
  only_rule schema
  contains "$stderr" 'provenance.prose_sha256 is not 64 lowercase hex digits'
  cp "$FIX" "$G"
  edit_block '.provenance.prose_sha256 += "\n"'
  run --separate-stderr zsh "$S" "$G"
  only_rule schema
  contains "$stderr" 'provenance.prose_sha256 is not 64 lowercase hex digits'
}

@test "schema: a provenance that is not an object, and an empty generated_by" {
  edit_block '.provenance = "x"'
  run --separate-stderr zsh "$S" "$G"
  only_rule schema
  contains "$stderr" 'provenance is not an object'
  cp "$FIX" "$G"
  edit_block '.provenance.generated_by = ""'
  run --separate-stderr zsh "$S" "$G"
  only_rule schema
  contains "$stderr" 'provenance.generated_by is empty or not a string'
}

@test "stale-prose: the prose changed and the hash did not" {
  sed 's/^\(- \*\*GR-2\*\* .*\) a new colour theme\.$/\1 a dark theme./' "$G" > "$G.new"
  run cmp -s "$G" "$G.new"
  [ "$status" -eq 1 ]
  mv "$G.new" "$G"
  run --separate-stderr zsh "$S" "$G"
  only_rule stale-prose
  contains "$stderr" 'regenerate the block'
}

@test "missing-field: a rule with no approved_at" {
  edit_block '.rules[2] |= del(.approved_at)'
  run --separate-stderr zsh "$S" "$G"
  only_rule missing-field
  [ "$stderr" = "grooming-rules: missing-field: GR-3.approved_at" ]
}

@test "missing-field: each of a rule's four fields, the rules list and the provenance" {
  local f
  for f in text status; do
    cp "$FIX" "$G"
    edit_block ".rules[0] |= del(.$f)"
    run --separate-stderr zsh "$S" "$G"
    only_rule missing-field
    [ "$stderr" = "grooming-rules: missing-field: GR-1.$f" ]
  done
  cp "$FIX" "$G"
  edit_block '.rules[1] |= del(.id)'
  run --separate-stderr zsh "$S" "$G"
  only_rule missing-field
  [ "$stderr" = "grooming-rules: missing-field: rules[1].id" ]
  cp "$FIX" "$G"
  edit_block 'del(.rules)'
  run --separate-stderr zsh "$S" "$G"
  only_rule missing-field
  [ "$stderr" = "grooming-rules: missing-field: rules" ]
  cp "$FIX" "$G"
  edit_block 'del(.provenance.generated_at)'
  run --separate-stderr zsh "$S" "$G"
  only_rule missing-field
  [ "$stderr" = "grooming-rules: missing-field: provenance.generated_at" ]
  cp "$FIX" "$G"
  edit_block 'del(.provenance.prose_sha256)'
  run --separate-stderr zsh "$S" "$G"
  only_rule missing-field
  [ "$stderr" = "grooming-rules: missing-field: provenance.prose_sha256" ]
  cp "$FIX" "$G"
  edit_block 'del(.provenance)'
  run --separate-stderr zsh "$S" "$G"
  only_rule missing-field
  [ "$stderr" = "grooming-rules: missing-field: provenance" ]
}

@test "bad-id-shape: an id that is not GR-<n>" {
  local id
  for id in GR-01 GR-0 R-1 gr-1; do
    cp "$FIX" "$G"
    edit_block ".rules[1].id = \"$id\""
    run --separate-stderr zsh "$S" "$G"
    only_rule bad-id-shape
    [ "$stderr" = "grooming-rules: bad-id-shape: $id does not match GR-<n>" ]
  done
}

@test "bad-id-shape: an id that is not a string" {
  edit_block '.rules[1].id = 2'
  run --separate-stderr zsh "$S" "$G"
  only_rule bad-id-shape
  contains "$stderr" 'rules[1].id is 2, not a string'
}

@test "bad-id-shape: an id with a trailing newline" {
  edit_block '.rules[1].id += "\n"'
  run --separate-stderr zsh "$S" "$G"
  only_rule bad-id-shape
  [ "$stderr" = "grooming-rules: bad-id-shape: GR-2  does not match GR-<n>" ]
}

# every_line_documented — the last run exited 1, wrote nothing on stdout, and
# every stderr line names one of the five documented rules
every_line_documented() {
  [ "$status" -eq 1 ]
  [ -z "$output" ]
  local l
  for l in "${stderr_lines[@]}"; do
    [[ "$l" =~ ^grooming-rules:\ (schema|stale-prose|missing-field|bad-id-shape|duplicate-id):\  ]]
  done
}

@test "a newline, carriage return or tab in a quoted document string keeps each violation on one line (#3936)" {
  local c
  for c in '\n' '\r' '\t' '\r\n'; do
    cp "$FIX" "$G"
    edit_block ".schema += \"$c\""
    run --separate-stderr zsh "$S" "$G"
    only_rule schema
    [ "$stderr" = 'grooming-rules: schema: schema is grooming-rules/v1 , expected "grooming-rules/v1"' ]
  done
  cp "$FIX" "$G"
  edit_block '.["own\ner"] = "sam"'
  run --separate-stderr zsh "$S" "$G"
  only_rule schema
  [ "$stderr" = "grooming-rules: schema: own er is not a field of grooming-rules/v1" ]
  cp "$FIX" "$G"
  edit_block '.rules[0]["sco\npe"] = "settings"'
  run --separate-stderr zsh "$S" "$G"
  only_rule schema
  [ "$stderr" = "grooming-rules: schema: GR-1: sco pe is not a field of a rule" ]
  cp "$FIX" "$G"
  edit_block '.rules[0].status = "act\nive"'
  run --separate-stderr zsh "$S" "$G"
  only_rule schema
  [ "$stderr" = "grooming-rules: schema: GR-1: status is act ive, expected active or retired" ]
  cp "$FIX" "$G"
  edit_block '.rules[0].id = "GR-9\n" | .rules[1].id = "GR-9\n" | .rules[1].text = " "'
  run --separate-stderr zsh "$S" "$G"
  every_line_documented
  [ "${#stderr_lines[@]}" -eq 4 ]
  contains "$stderr" 'grooming-rules: duplicate-id: GR-9  is used 2 times'
  contains "$stderr" 'grooming-rules: schema: GR-9 : text is empty or not a string'
}

@test "duplicate-id: one id on two rules, a retired one included" {
  edit_block '.rules[2].id = "GR-2"'
  run --separate-stderr zsh "$S" "$G"
  only_rule duplicate-id
  [ "$stderr" = "grooming-rules: duplicate-id: GR-2 is used 2 times" ]
}

@test "reports every violation, not only the first" {
  edit_block '.rules[2].id = "GR-1" | .rules[0].status = "paused" | .rules[1] |= del(.approved_at)'
  run --separate-stderr zsh "$S" "$G"
  [ "$status" -eq 1 ]
  [ "${#stderr_lines[@]}" -eq 3 ]
  contains "$stderr" 'grooming-rules: duplicate-id: GR-1 is used 2 times'
  contains "$stderr" 'grooming-rules: schema: GR-1: status is paused'
  contains "$stderr" 'grooming-rules: missing-field: GR-2.approved_at'
}

@test "CRLF prose hashes the same as LF, and does not hide a stale prose" {
  sed 's/$/\r/' "$G" > "$G.new"
  mv "$G.new" "$G"
  run grep -c $'\r$' "$G"
  [ "$output" -gt 0 ]
  run --separate-stderr zsh "$S" "$G"
  valid
  sed 's/new colour theme/dark theme/' "$G" > "$G.new"
  mv "$G.new" "$G"
  run --separate-stderr zsh "$S" "$G"
  [ "$status" -eq 1 ]
  contains "$stderr" 'grooming-rules: stale-prose: '
}

@test "spaces in the file's path" {
  local sp="$BATS_TEST_TMPDIR/a dir with spaces/grooming rules.md"
  mkdir -p "${sp%/*}"
  cp "$FIX" "$sp"
  run --separate-stderr zsh "$S" "$sp"
  valid
}

@test "usage errors and an unreadable file exit 2" {
  run --separate-stderr zsh "$S"
  [ "$status" -eq 2 ]
  starts_with "$stderr" 'validate-grooming-rules.zsh: a grooming-rules file is required'
  run --separate-stderr zsh "$S" "$G" "$G"
  [ "$status" -eq 2 ]
  contains "$stderr" 'more than one file given'
  run --separate-stderr zsh "$S" --strict "$G"
  [ "$status" -eq 2 ]
  contains "$stderr" 'unknown flag: --strict'
  run --separate-stderr zsh "$S" "$BATS_TEST_TMPDIR/no-such-file.md"
  [ "$status" -eq 2 ]
  contains "$stderr" 'cannot read:'
}

@test "with jq missing from PATH it exits 2, not a verdict" {
  local bin="$BATS_TEST_TMPDIR/bin"
  mkdir -p "$bin"
  ln -s "$(command -v zsh)" "$bin/zsh"
  ln -s "$(command -v tr)" "$bin/tr"
  run --separate-stderr env PATH="$bin" "$bin/zsh" "$S" "$G"
  [ "$status" -eq 2 ]
  contains "$stderr" 'jq is not on PATH'
}

@test "a jq that fails reading the block exits 2, not a verdict" {
  local bin="$BATS_TEST_TMPDIR/bin" real
  real="$(command -v jq)"
  mkdir -p "$bin"
  printf '%s\n' '#!/bin/sh' '[ "$1" = -r ] && exit 3' "exec \"$real\" \"\$@\"" > "$bin/jq"
  chmod +x "$bin/jq"
  run --separate-stderr env PATH="$bin:$PATH" zsh "$S" "$G"
  [ "$status" -eq 2 ]
  [ -z "$output" ]
  contains "$stderr" 'jq failed reading the block'
}

@test "--help prints the usage on stdout and exits 0" {
  run --separate-stderr zsh "$S" --help
  [ "$status" -eq 0 ]
  [ "$output" = "usage: validate-grooming-rules.zsh <grooming-rules.md>" ]
}

# --- the contract section's load-bearing sentences ----------------------------

section() {
  sed -n '/^## Grooming rules contract (`grooming-rules\/v1`)/,/^## Grooming report contract/p' \
    "$REPO_ROOT/ARCHITECTURE.md"
}

flat() { section | tr -s '[:space:]' ' '; }

@test "the contract section exists once, after the grooming facts contract (#3781)" {
  [ "$(grep -c '^## Grooming rules contract (`grooming-rules/v1`)$' "$REPO_ROOT/ARCHITECTURE.md")" -eq 1 ]
  [ "$(section | wc -l | tr -d ' ')" -gt 50 ]
  contains "$(sed -n '/^## Grooming facts contract/,/^## Agent model selection/p' "$REPO_ROOT/ARCHITECTURE.md")" \
    '## Grooming rules contract (`grooming-rules/v1`)'
}

@test "the contract: a rule only closes as not worth building, never an epic, security or an observable defect" {
  local s
  s="$(flat)"
  contains "$s" 'that lets backlog grooming (epic #3197) close an issue it catches as not worth building.'
  contains "$s" 'never an epic, an issue that touches security, or a defect with an effect a user or operator'
  contains "$s" 'or a defect with an effect a user or operator can observe. The rules live in'
}

@test "the contract: the file, its sentinels, its MD033 comments and its lookup" {
  local s
  s="$(flat)"
  contains "$s" '`docs/product/grooming-rules.md` in a target repo, found through the product-document lookup'
  contains "$s" 'sits between `<!-- grooming-rules:prose:start -->` and `<!-- grooming-rules:prose:end -->`.'
  contains "$s" 'each follow a `<!-- markdownlint-disable-next-line MD033 -->` comment, as in the persona registry'
  contains "$s" '`provenance.prose_sha256` hashes the bytes between the two sentinels'
}

@test "the contract: ids are never reused, a rule is retired, never deleted, and never reworded in place (#3811)" {
  local s
  s="$(flat)"
  contains "$s" '**A rule is retired, never deleted.**'
  contains "$s" 'A retired rule is still valid.'
  contains "$s" '**An id is unique in the file, and never reused or renumbered.**'
  contains "$s" '**An active rule'"'"'s text is never changed in place.**'
  contains "$s" 'A rule whose wording must change, a typo fix included, is retired, and the new sentence is a new rule with a new id and its own `approved_at`.'
  contains "$s" 'Regenerating a stale block never carries a changed sentence onto an existing id: where the prose words an active rule differently from the block'"'"'s `text`, that rule is retired under its old text and the new sentence becomes a new rule, in the prose and the block alike.'
  contains "$s" 'A field the contract does not name, on the block or on a rule, is refused.'
  contains "$s" '| `rules` | the rules, below; may be empty |'
  contains "$s" 'has four fields, all required: `id` (`GR-<n>`, `n` a positive integer with no leading zero)'
  contains "$s" 'and `approved_at` (when the maintainer approved it, a UTC time `YYYY-MM-DDTHH:MM:SSZ`).'
}

@test "the contract: the validator's exits and its five rules, each in the rules table" {
  local s rule
  s="$(flat)"
  contains "$s" 'It exits 0 on a valid file, printing `grooming-rules: valid`, and 1 on an invalid one'
  contains "$s" 'with one stderr line `grooming-rules: <rule>: <detail>` for every violation, not only the first.'
  contains "$s" 'It exits 2 on a usage error or an unreadable file'
  contains "$s" 'The validator checks a single file, so it cannot see a rule deleted, an id reused or renumbered, or an active rule reworded in place.'
  contains "$s" 'the human who approves the PR reads the diff for each of them.'
  for rule in schema stale-prose missing-field bad-id-shape duplicate-id; do
    [ "$(section | sed -n '/^### The validator/,$p' | grep -c "^| \`$rule\` |")" -eq 1 ]
  done
}

@test "the validator's header names the same three things it cannot see (#3811)" {
  local h
  h="$(sed -n '2,/^$/p' "$S" | sed 's/^# \{0,1\}//' | tr -s '[:space:]' ' ')"
  contains "$h" 'so it cannot see a rule deleted, an id reused or renumbered, or an active rule reworded in place, which only the file'"'"'s history would show.'
}
