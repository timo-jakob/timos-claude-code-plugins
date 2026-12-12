#!/usr/bin/env bats
#
# The Feature definition validator (#3598, task 1 of #3199):
# product/scripts/validate-feature-definition.zsh checks one definition against
# `feature-definition/v1` (ARCHITECTURE.md, *Feature definition contract*) and
# reports every violation as `feature-definition: <rule>: <detail>`.
#
# Three invented fixtures are committed under
# tests/fixtures/product-feature-definition/: a valid definition, the charter
# whose ids it serves and the persona registry it names. setup() copies them
# into a throwaway git repo, the definition under docs/product/features/12/,
# and each violating definition is derived from the valid one by a helper named
# after its rule (`derive_<rule>`), so no violating file is committed and none
# can go stale against the valid one.

bats_require_minimum_version 1.5.0

load assertions

setup() {
  # a git hook or `rebase --exec` exports these, and `git -C` does not override
  # them: the throwaway repo's init would land in the real repository
  unset GIT_DIR GIT_WORK_TREE GIT_COMMON_DIR GIT_INDEX_FILE GITHUB_ACTIONS
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  S="$REPO_ROOT/product/scripts/validate-feature-definition.zsh"
  FIX="$REPO_ROOT/tests/fixtures/product-feature-definition"
  R="$BATS_TEST_TMPDIR/repo"
  build_repo "$R" 12
  D="$R/docs/product/features/12/definition.md"
}

# build_repo <dir> <issue> — a git repo holding the three fixtures where a
# target repo keeps them, the definition under features/<issue>/
build_repo() {
  mkdir -p "$1/docs/product/features/$2"
  cp "$FIX/charter.md" "$1/docs/product/charter.md"
  cp "$FIX/personas.md" "$1/docs/personas.md"
  cp "$FIX/definition.md" "$1/docs/product/features/$2/definition.md"
  git -C "$1" init -q
}

# edit_block <jq-filter> — rewrite the definition's json block through jq,
# leaving the prose (and so its hash) untouched
edit_block() {
  local block="$BATS_TEST_TMPDIR/block.json" out="$BATS_TEST_TMPDIR/definition.out"
  awk '/^```json$/ { f = 1; next } f && /^```$/ { exit } f' "$D" | jq "$1" > "$block"
  awk -v bf="$block" '
    /^```json$/ && !done { print; while ((getline l < bf) > 0) print l; skip = 1; done = 1; next }
    skip && /^```$/ { skip = 0 }
    !skip' "$D" > "$out"
  mv "$out" "$D"
}

# One helper per rule, each breaking exactly that rule.
derive_schema()            { edit_block '.schema = "feature-definition/v2"'; }
derive_missing_field()     { edit_block 'del(.use_case.goal)'; }
derive_bad_id_shape()      { edit_block '.acceptance_criteria[1].id = "AC-02"'; }
derive_duplicate_id()      { edit_block '.acceptance_criteria[2].id = "AC-1"'; }
derive_unresolved_serves() { edit_block '.problem.serves += ["V-9"]'; }
derive_unknown_persona()   { edit_block '.personas += ["omar-groundskeeper"]'; }
derive_issue_mismatch()    { edit_block '.issue = 13'; }
# the prose changes and the stored hash does not
derive_stale_prose() {
  local from='^- \*\*AC-3\*\* A member cannot free a court another member holds\.$'
  sed "s/$from/- **AC-3** A member cannot free any court another member holds./" "$D" > "$D.new"
  if cmp -s "$D" "$D.new"; then
    echo "derive_stale_prose: sed left the definition unchanged" >&2
    return 1
  fi
  mv "$D.new" "$D"
}
derive_two_violations() { derive_duplicate_id; derive_unknown_persona; }
derive_crlf()           { sed 's/$/\r/' "$D" > "$D.new"; mv "$D.new" "$D"; }

# only_rule <rule> — the last run exited 1 with exactly one stderr line, for <rule>
only_rule() {
  [ "$status" -eq 1 ]
  [ -z "$output" ]
  [ "${#stderr_lines[@]}" -eq 1 ]
  starts_with "$stderr" "feature-definition: $1: "
}

# valid — the last run passed
valid() {
  [ "$status" -eq 0 ]
  [ "$output" = "feature-definition: valid" ]
  [ -z "$stderr" ]
}

@test "the valid definition passes" {
  run --separate-stderr zsh "$S" "$D"
  valid
}

@test "schema: a block whose schema is not feature-definition/v1" {
  derive_schema
  run --separate-stderr zsh "$S" "$D"
  only_rule schema
  contains "$stderr" 'schema is feature-definition/v2, expected "feature-definition/v1"'
}

@test "schema: no prose sentinels, a duplicated one, or swapped ones" {
  cp "$D" "$BATS_TEST_TMPDIR/valid.md"
  grep -v '^<!-- feature-definition:prose:' "$D" > "$D.new"
  mv "$D.new" "$D"
  run --separate-stderr zsh "$S" "$D"
  only_rule schema
  contains "$stderr" 'found 0 and 0'
  awk '{ print } /^<!-- feature-definition:prose:start -->$/ { print }' "$BATS_TEST_TMPDIR/valid.md" > "$D"
  run --separate-stderr zsh "$S" "$D"
  only_rule schema
  contains "$stderr" 'found 2 and 1'
  awk '/^<!-- feature-definition:prose:start -->$/ { print "<!-- feature-definition:prose:end -->"; next }
       /^<!-- feature-definition:prose:end -->$/ { print "<!-- feature-definition:prose:start -->"; next } 1' \
    "$BATS_TEST_TMPDIR/valid.md" > "$D"
  run --separate-stderr zsh "$S" "$D"
  only_rule schema
  contains "$stderr" 'comes before'
}

@test "schema: no fenced json block after the prose, or one outside <details>" {
  cp "$D" "$BATS_TEST_TMPDIR/valid.md"
  awk '/^```json$/ { f = 1; next } f && /^```$/ { f = 0; next } !f' "$D" > "$D.new"
  mv "$D.new" "$D"
  run --separate-stderr zsh "$S" "$D"
  only_rule schema
  contains "$stderr" 'no fenced json block follows the prose'
  grep -v -e '^<details>$' -e '^</details>$' "$BATS_TEST_TMPDIR/valid.md" > "$D"
  run --separate-stderr zsh "$S" "$D"
  only_rule schema
  contains "$stderr" 'not inside a <details> element'
  grep -v '^</details>$' "$BATS_TEST_TMPDIR/valid.md" > "$D"
  run --separate-stderr zsh "$S" "$D"
  only_rule schema
  contains "$stderr" 'not inside a <details> element'
}

@test "schema: a json block that is not one valid JSON object" {
  awk '/^```json$/ { print; print "{ not json"; f = 1; next } f && /^```$/ { f = 0 } !f' "$D" > "$D.new"
  mv "$D.new" "$D"
  run --separate-stderr zsh "$S" "$D"
  only_rule schema
  contains "$stderr" 'the json block is not one valid JSON object'
}

@test "schema: a field present with the wrong type" {
  edit_block '.issue = "12"'
  run --separate-stderr zsh "$S" "$D"
  only_rule schema
  contains "$stderr" 'issue is "12", expected a positive integer'
  edit_block '.issue = 12 | .extensions = []'
  run --separate-stderr zsh "$S" "$D"
  only_rule schema
  contains "$stderr" 'extensions is not an object'
  edit_block '.extensions = {} | .personas = "ines-club-player"'
  run --separate-stderr zsh "$S" "$D"
  only_rule schema
  contains "$stderr" 'personas is not an array of strings'
  edit_block '.personas = ["ines-club-player"] | .non_functional = {}'
  run --separate-stderr zsh "$S" "$D"
  only_rule schema
  contains "$stderr" 'non_functional is not an array of objects'
}

@test "schema: provenance whose prose_sha256 is not a hex digest" {
  edit_block '.provenance.prose_sha256 = "ABC"'
  run --separate-stderr zsh "$S" "$D"
  only_rule schema
  contains "$stderr" 'provenance.prose_sha256 is not 64 lowercase hex digits'
  cp "$FIX/definition.md" "$D"
  edit_block '.provenance.prose_sha256 += "\n"'
  run --separate-stderr zsh "$S" "$D"
  only_rule schema
  contains "$stderr" 'provenance.prose_sha256 is not 64 lowercase hex digits'
}

@test "schema: a gate whose verdict or hash has the wrong shape" {
  edit_block '.gate.verdict = "ready"'
  run --separate-stderr zsh "$S" "$D"
  only_rule schema
  contains "$stderr" 'gate.verdict is ready, expected defined or needs-work'
  edit_block '.gate.verdict = "needs-work" | .gate.sha256 = "123"'
  run --separate-stderr zsh "$S" "$D"
  only_rule schema
  contains "$stderr" 'gate.sha256 is not 64 lowercase hex digits'
  cp "$FIX/definition.md" "$D"
  edit_block '.gate.charter_version = 5'
  run --separate-stderr zsh "$S" "$D"
  only_rule schema
  contains "$stderr" 'gate.charter_version is not a non-empty string'
  cp "$FIX/definition.md" "$D"
  edit_block '.gate.judged_at = 5'
  run --separate-stderr zsh "$S" "$D"
  only_rule schema
  contains "$stderr" 'gate.judged_at is not a non-empty string'
  edit_block '.gate = "defined"'
  run --separate-stderr zsh "$S" "$D"
  only_rule schema
  contains "$stderr" 'gate is not an object or null'
}

@test "a gate that is null is valid: the product gate has not run yet" {
  edit_block '.gate = null'
  run --separate-stderr zsh "$S" "$D"
  valid
}

@test "the gate's hash is never compared with the content" {
  edit_block '.gate.sha256 = "2222222222222222222222222222222222222222222222222222222222222222"'
  run --separate-stderr zsh "$S" "$D"
  valid
}

@test "missing-field: a required field that is absent" {
  derive_missing_field
  run --separate-stderr zsh "$S" "$D"
  only_rule missing-field
  contains "$stderr" 'use_case.goal is missing'
  cp "$FIX/definition.md" "$D"
  edit_block 'del(.gate.charter_version)'
  run --separate-stderr zsh "$S" "$D"
  only_rule missing-field
  contains "$stderr" 'gate.charter_version is missing'
  cp "$FIX/definition.md" "$D"
  edit_block 'del(.gate.judged_at)'
  run --separate-stderr zsh "$S" "$D"
  only_rule missing-field
  contains "$stderr" 'gate.judged_at is missing'
}

@test "missing-field: every top-level field, the gate included, is required" {
  local k
  for k in schema provenance issue title personas problem use_case acceptance_criteria non_functional \
           out_of_scope extensions gate; do
    cp "$FIX/definition.md" "$D"
    edit_block "del(.$k)"
    run --separate-stderr zsh "$S" "$D"
    only_rule missing-field
    contains "$stderr" "$k is missing"
  done
}

@test "missing-field: an empty string and an empty required list" {
  edit_block '.title = "  "'
  run --separate-stderr zsh "$S" "$D"
  only_rule missing-field
  contains "$stderr" 'title is empty'
  edit_block '.title = "Free a held court" | .acceptance_criteria = []'
  run --separate-stderr zsh "$S" "$D"
  only_rule missing-field
  contains "$stderr" 'acceptance_criteria is empty'
  cp "$FIX/definition.md" "$D"
  edit_block '.problem.serves = []'
  run --separate-stderr zsh "$S" "$D"
  only_rule missing-field
  contains "$stderr" 'problem.serves is empty'
  cp "$FIX/definition.md" "$D"
  edit_block '.personas = []'
  run --separate-stderr zsh "$S" "$D"
  only_rule missing-field
  contains "$stderr" 'personas is empty'
  cp "$FIX/definition.md" "$D"
  edit_block '.out_of_scope = ["  "]'
  run --separate-stderr zsh "$S" "$D"
  only_rule missing-field
  contains "$stderr" 'out_of_scope holds an empty string'
}

@test "missing-field: the prose hash, the problem statement, and each use_case and target field" {
  local k
  edit_block 'del(.provenance.prose_sha256)'
  run --separate-stderr zsh "$S" "$D"
  only_rule missing-field
  contains "$stderr" 'provenance.prose_sha256 is missing'
  cp "$FIX/definition.md" "$D"
  edit_block 'del(.problem.statement)'
  run --separate-stderr zsh "$S" "$D"
  only_rule missing-field
  contains "$stderr" 'problem.statement is missing'
  for k in actor goal scenario; do
    cp "$FIX/definition.md" "$D"
    edit_block "del(.use_case.$k)"
    run --separate-stderr zsh "$S" "$D"
    only_rule missing-field
    contains "$stderr" "use_case.$k is missing"
  done
  for k in target measure reason; do
    cp "$FIX/definition.md" "$D"
    edit_block ".non_functional[0] |= del(.$k)"
    run --separate-stderr zsh "$S" "$D"
    only_rule missing-field
    contains "$stderr" "NF-1.$k is missing"
  done
}

@test "missing-field: a criterion with no text, and a target with no measure" {
  edit_block '.acceptance_criteria[0] |= del(.text)'
  run --separate-stderr zsh "$S" "$D"
  only_rule missing-field
  contains "$stderr" 'AC-1.text is missing'
  cp "$FIX/definition.md" "$D"
  edit_block '.non_functional[0].measure = ""'
  run --separate-stderr zsh "$S" "$D"
  only_rule missing-field
  contains "$stderr" 'NF-1.measure is empty'
}

@test "an empty non_functional and an empty out_of_scope are valid" {
  edit_block '.non_functional = [] | .out_of_scope = []'
  run --separate-stderr zsh "$S" "$D"
  valid
}

@test "bad-id-shape: a criterion id that is not AC-<n>" {
  derive_bad_id_shape
  run --separate-stderr zsh "$S" "$D"
  only_rule bad-id-shape
  contains "$stderr" 'AC-02 in acceptance_criteria does not match AC-<n>'
}

@test "bad-id-shape: a target id that is not NF-<n>, and a serves id that is not V-<n> or S-<n>" {
  edit_block '.non_functional[0].id = "NFR-1"'
  run --separate-stderr zsh "$S" "$D"
  only_rule bad-id-shape
  contains "$stderr" 'NFR-1 in non_functional does not match NF-<n>'
  cp "$FIX/definition.md" "$D"
  edit_block '.problem.serves = ["NG-1"]'
  run --separate-stderr zsh "$S" "$D"
  only_rule bad-id-shape
  contains "$stderr" 'NG-1 in problem.serves does not match V-<n> or S-<n>'
}

@test "duplicate-id: one id on two criteria" {
  derive_duplicate_id
  run --separate-stderr zsh "$S" "$D"
  only_rule duplicate-id
  contains "$stderr" 'AC-1 is used 2 times'
}

@test "unresolved-serves: a serves id the charter does not have" {
  derive_unresolved_serves
  run --separate-stderr zsh "$S" "$D"
  only_rule unresolved-serves
  contains "$stderr" 'V-9 is not a value or scope id in the charter'
}

@test "a serves id that names a retired charter entry resolves" {
  local c="$R/docs/product/charter.md"
  sed 's/"id": "V-1", "status": "active"/"id": "V-1", "status": "retired"/' "$c" > "$c.new"
  run cmp -s "$c" "$c.new"
  [ "$status" -ne 0 ]
  mv "$c.new" "$c"
  run --separate-stderr zsh "$S" "$D"
  valid
}

@test "unresolved-serves: no charter anywhere" {
  rm "$R/docs/product/charter.md"
  run --separate-stderr zsh "$S" "$D"
  [ "$status" -eq 1 ]
  [ "${#stderr_lines[@]}" -eq 2 ]
  contains "$stderr" 'feature-definition: unresolved-serves: V-1: no charter (docs/product/charter.md) was found'
  contains "$stderr" 'feature-definition: unresolved-serves: S-1: no charter'
}

@test "unresolved-serves: a charter with no readable block" {
  printf '# Charter\n\nNo block here.\n' > "$R/docs/product/charter.md"
  run --separate-stderr zsh "$S" "$D"
  [ "$status" -eq 1 ]
  [ "${#stderr_lines[@]}" -eq 2 ]
  contains "$stderr" 'feature-definition: unresolved-serves: V-1: the charter '
  contains "$stderr" 'has no readable block with ids'
}

@test "a charter path under a submodule's mount that no submodule holds is unresolved-serves and unknown-persona" {
  mkdir -p "$R/docs/product/features/12"
  rm "$R/docs/product/charter.md" "$R/docs/personas.md"
  printf '[submodule "docs"]\n\tpath = docs\n\turl = https://example.invalid/d.git\n' > "$R/.gitmodules"
  run --separate-stderr zsh "$S" "$D"
  [ "$status" -eq 1 ]
  contains "$stderr" 'unresolved-serves: V-1: no charter (docs/product/charter.md) was found'
  contains "$stderr" 'unknown-persona: ines-club-player: no persona registry'
}

@test "a lookup that fails internally exits 2, not unresolved-serves" {
  printf '[submodule\n' > "$R/.gitmodules"
  run --separate-stderr zsh "$S" "$D"
  [ "$status" -eq 2 ]
  [ -z "$output" ]
  contains "$stderr" 'the charter lookup failed (exit 1)'
}

@test "a charter in a linked submodule resolves serves" {
  mkdir -p "$R/product-docs/docs/product"
  mv "$R/docs/product/charter.md" "$R/product-docs/docs/product/charter.md"
  printf '[submodule "product-docs"]\n\tpath = product-docs\n\turl = https://example.invalid/d.git\n' \
    > "$R/.gitmodules"
  run --separate-stderr zsh "$S" "$D"
  valid
}

@test "an uninitialised submodule before the charter exits 2, not unresolved-serves" {
  rm "$R/docs/product/charter.md"
  mkdir -p "$R/product-docs"
  printf '[submodule "product-docs"]\n\tpath = product-docs\n\turl = https://example.invalid/d.git\n' \
    > "$R/.gitmodules"
  run --separate-stderr zsh "$S" "$D"
  [ "$status" -eq 2 ]
  contains "$stderr" 'the charter cannot be looked up: a declared submodule is not initialised'
}

@test "unknown-persona: a persona id the registry does not have" {
  derive_unknown_persona
  run --separate-stderr zsh "$S" "$D"
  only_rule unknown-persona
  contains "$stderr" 'omar-groundskeeper is not a persona id in the registry'
}

@test "unknown-persona: no persona registry anywhere" {
  rm "$R/docs/personas.md"
  run --separate-stderr zsh "$S" "$D"
  only_rule unknown-persona
  contains "$stderr" 'ines-club-player: no persona registry (docs/personas.md) was found'
}

@test "unknown-persona: a persona registry with no readable block" {
  printf '# Personas\n\nNo block here.\n' > "$R/docs/personas.md"
  run --separate-stderr zsh "$S" "$D"
  only_rule unknown-persona
  contains "$stderr" 'ines-club-player: the persona registry '
  contains "$stderr" 'has no readable block with ids'
}

@test "an uninitialised submodule before the persona registry exits 2, not unknown-persona" {
  rm "$R/docs/personas.md"
  mkdir -p "$R/product-docs"
  printf '[submodule "product-docs"]\n\tpath = product-docs\n\turl = https://example.invalid/d.git\n' \
    > "$R/.gitmodules"
  run --separate-stderr zsh "$S" "$D"
  [ "$status" -eq 2 ]
  contains "$stderr" 'the persona registry cannot be looked up: a declared submodule is not initialised'
}

@test "issue-mismatch: a definition under features/12/ whose block says issue 13" {
  derive_issue_mismatch
  run --separate-stderr zsh "$S" "$D"
  only_rule issue-mismatch
  [ "$stderr" = "feature-definition: issue-mismatch: the block says issue 13, its directory is 12" ]
}

@test "issue-mismatch: a definition whose directory is not an issue number" {
  mkdir -p "$R/docs/product/features/free-a-court"
  mv "$D" "$R/docs/product/features/free-a-court/definition.md"
  run --separate-stderr zsh "$S" "$R/docs/product/features/free-a-court/definition.md"
  only_rule issue-mismatch
  contains "$stderr" 'directory free-a-court is not an issue number'
}

@test "a definition under a single-digit issue directory is valid" {
  local seven="$BATS_TEST_TMPDIR/seven"
  build_repo "$seven" 7
  D="$seven/docs/product/features/7/definition.md"
  edit_block '.issue = 7'
  run --separate-stderr zsh "$S" "$D"
  valid
}

@test "keys under extensions are accepted and never checked" {
  edit_block '.extensions += {"protection": {"kinds": 42}, "x-anything": [null, "", {}]}'
  run --separate-stderr zsh "$S" "$D"
  valid
  edit_block '.extensions = {}'
  run --separate-stderr zsh "$S" "$D"
  valid
}

@test "stale-prose: the prose changed and the hash did not" {
  derive_stale_prose
  run --separate-stderr zsh "$S" "$D"
  only_rule stale-prose
  contains "$stderr" 'regenerate the block'
}

@test "reports every violation, not only the first" {
  derive_two_violations
  run --separate-stderr zsh "$S" "$D"
  [ "$status" -eq 1 ]
  [ "${#stderr_lines[@]}" -eq 2 ]
  contains "$stderr" 'feature-definition: duplicate-id: '
  contains "$stderr" 'feature-definition: unknown-persona: '
}

@test "a newline or tab inside a reported value keeps its violation on one line" {
  edit_block '.schema = "x\ny"'
  run --separate-stderr zsh "$S" "$D"
  only_rule schema
  contains "$stderr" 'schema is x y, expected'
  edit_block '.schema = "feature-definition/v1" | .personas += ["omar\tground\nkeeper"]'
  run --separate-stderr zsh "$S" "$D"
  only_rule unknown-persona
  contains "$stderr" 'omar ground keeper is not a persona id in the registry'
}

@test "a failing prose-hash.zsh exits 2, never stale-prose" {
  local copy="$BATS_TEST_TMPDIR/scripts"
  mkdir -p "$copy"
  cp "$S" "$REPO_ROOT/product/scripts/resolve-product-doc.zsh" "$copy/"
  printf '#!/usr/bin/env zsh\nexit 3\n' > "$copy/prose-hash.zsh"
  run --separate-stderr zsh "$copy/validate-feature-definition.zsh" "$D"
  [ "$status" -eq 2 ]
  [ -z "$output" ]
  contains "$stderr" 'prose-hash.zsh failed'
  lacks "$stderr" 'stale-prose'
}

@test "CRLF prose hashes the same as LF: a CRLF copy of the valid definition is valid" {
  derive_crlf
  run grep -c $'\r$' "$D"
  [ "$output" -gt 0 ]
  run --separate-stderr zsh "$S" "$D"
  valid
}

@test "CRLF does not hide a stale prose" {
  derive_stale_prose
  derive_crlf
  run --separate-stderr zsh "$S" "$D"
  only_rule stale-prose
}

@test "spaces in the repo path" {
  local sp="$BATS_TEST_TMPDIR/a repo with spaces"
  build_repo "$sp" 12
  D="$sp/docs/product/features/12/definition.md"
  run --separate-stderr zsh "$S" "$D"
  valid
  derive_unresolved_serves
  run --separate-stderr zsh "$S" "$D"
  only_rule unresolved-serves
}

@test "outside git the repo is the current directory" {
  local plain="$BATS_TEST_TMPDIR/plain" elsewhere="$BATS_TEST_TMPDIR/elsewhere"
  mkdir -p "$plain/docs/product/features/12" "$elsewhere"
  cp "$FIX/charter.md" "$plain/docs/product/charter.md"
  cp "$FIX/personas.md" "$plain/docs/personas.md"
  cp "$FIX/definition.md" "$plain/docs/product/features/12/definition.md"
  export GIT_CEILING_DIRECTORIES="$BATS_TEST_TMPDIR"
  cd "$plain"
  run --separate-stderr zsh "$S" "$plain/docs/product/features/12/definition.md"
  valid
  cd "$elsewhere"
  run --separate-stderr zsh "$S" "$plain/docs/product/features/12/definition.md"
  [ "$status" -eq 1 ]
  contains "$stderr" 'unresolved-serves: V-1: no charter (docs/product/charter.md) was found'
}

@test "jq failing on the block exits 2, never valid" {
  local bin="$BATS_TEST_TMPDIR/bin" real
  real="$(command -v jq)"
  mkdir -p "$bin"
  printf '#!/bin/sh\ncase "$*" in *"def need("*) exit 5 ;; esac\nexec "%s" "$@"\n' "$real" > "$bin/jq"
  chmod +x "$bin/jq"
  run --separate-stderr env PATH="$bin:$PATH" zsh "$S" "$D"
  [ "$status" -eq 2 ]
  [ -z "$output" ]
  contains "$stderr" 'jq failed reading the block'
}

@test "usage errors and an unreadable file exit 2" {
  run --separate-stderr zsh "$S"
  [ "$status" -eq 2 ]
  starts_with "$stderr" 'validate-feature-definition.zsh: a definition file is required'
  run --separate-stderr zsh "$S" "$D" "$D"
  [ "$status" -eq 2 ]
  contains "$stderr" 'more than one definition given'
  run --separate-stderr zsh "$S" --strict "$D"
  [ "$status" -eq 2 ]
  contains "$stderr" 'unknown flag: --strict'
  run --separate-stderr zsh "$S" "$R/docs/product/features/12/no-such.md"
  [ "$status" -eq 2 ]
  contains "$stderr" 'cannot read:'
}

@test "--help prints the usage on stdout and exits 0" {
  run --separate-stderr zsh "$S" --help
  [ "$status" -eq 0 ]
  [ "$output" = "usage: validate-feature-definition.zsh <definition.md>" ]
}
