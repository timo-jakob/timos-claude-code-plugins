#!/usr/bin/env bats
#
# The product gate (#3599, task 2 of #3199): the definition-gate agent judges a
# Feature definition and writes nothing, product/scripts/stamp-definition-gate.zsh
# stamps its verdict into the file's `gate` section, and
# product/scripts/definition-digest.zsh is the one recipe for the digest that
# binds the verdict to the content (ARCHITECTURE.md, *The gate and Defined*).
#
# setup() copies the invented Courtside fixtures of the validator's tests
# (tests/fixtures/product-feature-definition/) into a throwaway git repo, the
# definition under docs/product/features/12/.

bats_require_minimum_version 1.5.0

load assertions

setup() {
  unset GIT_DIR GIT_WORK_TREE GIT_COMMON_DIR GIT_INDEX_FILE GITHUB_ACTIONS
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  P="$REPO_ROOT/product/scripts"
  STAMP="$P/stamp-definition-gate.zsh"
  DIGEST="$P/definition-digest.zsh"
  VALIDATE="$P/validate-feature-definition.zsh"
  AGENT="$REPO_ROOT/product/agents/definition-gate.md"
  FIX="$REPO_ROOT/tests/fixtures/product-feature-definition"
  R="$BATS_TEST_TMPDIR/repo"
  mkdir -p "$R/docs/product/features/12"
  cp "$FIX/charter.md" "$R/docs/product/charter.md"
  cp "$FIX/personas.md" "$R/docs/personas.md"
  cp "$FIX/definition.md" "$R/docs/product/features/12/definition.md"
  git -C "$R" init -q
  D="$R/docs/product/features/12/definition.md"
  DEFINED="$BATS_TEST_TMPDIR/defined.json"
  NEEDS_WORK="$BATS_TEST_TMPDIR/needs-work.json"
  printf '{"verdict":"defined","findings":[],"summary":"Ready."}\n' > "$DEFINED"
  printf '{"verdict":"needs-work","findings":[{"check":"measure","detail":"NF-1"}],"summary":"No."}\n' \
    > "$NEEDS_WORK"
}

# block <file> — the file's json block
block() { awk '/^```json$/ { f = 1; next } f && /^```$/ { exit } f' "$1"; }

# edit_block <jq-filter> — rewrite the definition's json block through jq
edit_block() {
  local b="$BATS_TEST_TMPDIR/block.json" out="$BATS_TEST_TMPDIR/definition.out"
  block "$D" | jq "$1" > "$b"
  awk -v bf="$b" '
    /^```json$/ && !done { print; while ((getline l < bf) > 0) print l; skip = 1; done = 1; next }
    skip && /^```$/ { skip = 0 }
    !skip' "$D" > "$out"
  mv "$out" "$D"
}

# outside_block <file> — every line but the json block's
outside_block() { awk '/^```json$/ { print; f = 1; next } f && /^```$/ { f = 0 } !f' "$1"; }

# charter_digest — the fixture charter's provenance.prose_sha256
charter_digest() {
  awk '/^```json$/ { f = 1; next } f && /^```$/ { exit } f' "$R/docs/product/charter.md" \
    | jq -r '.provenance.prose_sha256'
}

@test "the stamp writes the digest definition-digest.zsh recomputes, and the stamped file validates" {
  run --separate-stderr zsh "$STAMP" --file "$D" --verdict-file "$DEFINED"
  [ "$status" -eq 0 ]
  [ -z "$stderr" ]
  local digest
  digest="$(zsh "$DIGEST" "$D")"
  matches "$digest" '^[0-9a-f]{64}$'
  [ "$output" = "definition-gate: stamped defined $digest" ]
  [ "$(block "$D" | jq -r '.gate.sha256')" = "$digest" ]
  [ "$(block "$D" | jq -r '.gate.verdict')" = "defined" ]
  [ "$(block "$D" | jq -r '.gate.charter_version')" = "$(charter_digest)" ]
  matches "$(block "$D" | jq -r '.gate.judged_at')" '^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$'
  run --separate-stderr zsh "$VALIDATE" "$D"
  [ "$status" -eq 0 ]
}

@test "the stamp keeps every line outside the json block byte for byte" {
  outside_block "$D" > "$BATS_TEST_TMPDIR/before"
  run --separate-stderr zsh "$STAMP" --file "$D" --verdict-file "$DEFINED"
  [ "$status" -eq 0 ]
  outside_block "$D" > "$BATS_TEST_TMPDIR/after"
  cmp "$BATS_TEST_TMPDIR/before" "$BATS_TEST_TMPDIR/after"
  # only the gate moved: the rest of the block is the same JSON
  [ "$(block "$D" | jq -cS 'del(.gate)')" = "$(block "$FIX/definition.md" | jq -cS 'del(.gate)')" ]
}

@test "a needs-work verdict is stamped as needs-work, with the same digest" {
  run --separate-stderr zsh "$STAMP" --file "$D" --verdict-file "$NEEDS_WORK"
  [ "$status" -eq 0 ]
  [ "$(block "$D" | jq -r '.gate.verdict')" = "needs-work" ]
  [ "$(block "$D" | jq -r '.gate.sha256')" = "$(zsh "$DIGEST" "$D")" ]
}

@test "re-stamping a stamped definition keeps its digest: the gate section is not hashed" {
  run --separate-stderr zsh "$STAMP" --file "$D" --verdict-file "$NEEDS_WORK"
  [ "$status" -eq 0 ]
  local first
  first="$(block "$D" | jq -r '.gate.sha256')"
  run --separate-stderr zsh "$STAMP" --file "$D" --verdict-file "$DEFINED"
  [ "$status" -eq 0 ]
  [ "$(block "$D" | jq -r '.gate.sha256')" = "$first" ]
  [ "$(block "$D" | jq -r '.gate.verdict')" = "defined" ]
}

@test "outside git the stamp finds the charter from the current directory" {
  rm -rf "$R/.git"
  cd "$R"
  run --separate-stderr env GIT_CEILING_DIRECTORIES="$BATS_TEST_TMPDIR" \
    zsh "$STAMP" --file "$D" --verdict-file "$DEFINED"
  [ "$status" -eq 0 ]
  [ "$(block "$D" | jq -r '.gate.charter_version')" = "$(charter_digest)" ]
}

@test "a stamped copy that does not validate exits 2 and is never written" {
  local bin="$BATS_TEST_TMPDIR/bin"
  mkdir -p "$bin"
  cp "$STAMP" "$DIGEST" "$P/prose-hash.zsh" "$P/resolve-product-doc.zsh" "$bin/"
  printf '%s\n' '#!/usr/bin/env zsh' \
    'case "$1" in *.stamp.*) exit 1 ;; esac' \
    'exec zsh "$REAL_VALIDATOR" "$@"' > "$bin/validate-feature-definition.zsh"
  cp "$D" "$BATS_TEST_TMPDIR/before.md"
  run --separate-stderr env REAL_VALIDATOR="$VALIDATE" \
    zsh "$bin/stamp-definition-gate.zsh" --file "$D" --verdict-file "$DEFINED"
  [ "$status" -eq 2 ]
  contains "$stderr" 'the stamped definition does not validate'
  cmp "$BATS_TEST_TMPDIR/before.md" "$D"
  run ls -A "${D%/*}"
  [ "$output" = "definition.md" ]
}

@test "stamping an invalid definition exits 3 and leaves it byte-identical" {
  edit_block '.personas += ["omar-groundskeeper"]'
  cp "$D" "$BATS_TEST_TMPDIR/before.md"
  run --separate-stderr zsh "$STAMP" --file "$D" --verdict-file "$DEFINED"
  [ "$status" -eq 3 ]
  [ -z "$output" ]
  contains "$stderr" 'feature-definition: unknown-persona: omar-groundskeeper'
  contains "$stderr" 'is not a valid feature definition; nothing stamped'
  cmp "$BATS_TEST_TMPDIR/before.md" "$D"
  run ls -A "${D%/*}"
  [ "$output" = "definition.md" ]
}

@test "a verdict file that is not a gate verdict exits 2 and writes nothing" {
  cp "$D" "$BATS_TEST_TMPDIR/before.md"
  local bad="$BATS_TEST_TMPDIR/bad.json" v
  for v in '{"verdict":"maybe"}' '{"findings":[]}' '["defined"]' 'not json' \
           '{"verdict":"cannot-judge","findings":[],"summary":"No charter at docs/product/charter.md"}' \
           '{"verdict":"defined","findings":[{"check":"behaviour","detail":"AC-2"}],"summary":"x"}'; do
    printf '%s\n' "$v" > "$bad"
    run --separate-stderr zsh "$STAMP" --file "$D" --verdict-file "$bad"
    [ "$status" -eq 2 ]
    contains "$stderr" 'is not a gate verdict'
  done
  cmp "$BATS_TEST_TMPDIR/before.md" "$D"
}

@test "usage errors exit 2: a missing flag, a flag with no value, an unknown argument, an unreadable file" {
  run --separate-stderr zsh "$STAMP" --verdict-file "$DEFINED"
  [ "$status" -eq 2 ]
  contains "$stderr" '--file is required'
  run --separate-stderr zsh "$STAMP" --file "$D"
  [ "$status" -eq 2 ]
  contains "$stderr" '--verdict-file is required'
  run --separate-stderr zsh "$STAMP" --file
  [ "$status" -eq 2 ]
  contains "$stderr" '--file needs a value'
  run --separate-stderr zsh "$STAMP" --file "$D" --verdict-file "$DEFINED" --force
  [ "$status" -eq 2 ]
  contains "$stderr" 'unknown argument: --force'
  run --separate-stderr zsh "$STAMP" --file "$BATS_TEST_TMPDIR/none.md" --verdict-file "$DEFINED"
  [ "$status" -eq 2 ]
  contains "$stderr" 'cannot read and write'
  run --separate-stderr zsh "$STAMP" --file "$D" --verdict-file "$BATS_TEST_TMPDIR/none.json"
  [ "$status" -eq 2 ]
  contains "$stderr" 'cannot read:'
}

@test "a charter with no readable prose digest exits 2 and writes nothing" {
  # the validator reads only the charter's ids, so the file stays valid
  sed 's/"prose_sha256": "[0-9a-f]*"/"prose_sha256": "none"/' "$R/docs/product/charter.md" > "$R/c.md"
  mv "$R/c.md" "$R/docs/product/charter.md"
  cp "$D" "$BATS_TEST_TMPDIR/before.md"
  run --separate-stderr zsh "$STAMP" --file "$D" --verdict-file "$DEFINED"
  [ "$status" -eq 2 ]
  contains "$stderr" 'has no readable provenance.prose_sha256; nothing stamped'
  cmp "$BATS_TEST_TMPDIR/before.md" "$D"
}

@test "the digest ignores the block's layout, key order and gate, and moves with the prose and the block" {
  local base
  base="$(zsh "$DIGEST" "$D")"
  # the documented recipe, computed here without the script
  [ "$base" = "$({ awk '/^<!-- feature-definition:prose:end -->$/ { exit } f { print } /^<!-- feature-definition:prose:start -->$/ { f = 1 }' "$D"
                   block "$D" | jq -cS '.gate = null'; } | zsh "$P/prose-hash.zsh")" ]
  edit_block '.gate = null'
  [ "$(zsh "$DIGEST" "$D")" = "$base" ]
  edit_block '. as $d | {issue: $d.issue} + $d'
  [ "$(zsh "$DIGEST" "$D")" = "$base" ]
  edit_block '.title = "Free a held court today"'
  [ "$(zsh "$DIGEST" "$D")" != "$base" ]
  cp "$FIX/definition.md" "$D"
  sed 's/^Ines opens her bookings, picks the held court and frees it\. Anyone looking at$/Ines opens her bookings and frees the held court. Anyone looking at/' "$D" > "$D.new"
  run cmp -s "$D" "$D.new"
  [ "$status" -ne 0 ]
  mv "$D.new" "$D"
  [ "$(zsh "$DIGEST" "$D")" != "$base" ]
}

@test "the digest hashes CRLF and trailing whitespace as the LF file does" {
  local base
  base="$(zsh "$DIGEST" "$D")"
  sed 's/$/ \r/' "$D" > "$D.new"
  mv "$D.new" "$D"
  [ "$(zsh "$DIGEST" "$D")" = "$base" ]
}

@test "definition-digest.zsh: exit 1 with no prose region or no json object, exit 2 on usage" {
  printf 'no sentinels here\n' > "$BATS_TEST_TMPDIR/plain.md"
  run --separate-stderr zsh "$DIGEST" "$BATS_TEST_TMPDIR/plain.md"
  [ "$status" -eq 1 ]
  contains "$stderr" 'no feature-definition prose region'
  awk '/^```json$/ { print; print "{ not json"; f = 1; next } f && /^```$/ { f = 0 } !f' "$D" > "$D.new"
  mv "$D.new" "$D"
  run --separate-stderr zsh "$DIGEST" "$D"
  [ "$status" -eq 1 ]
  contains "$stderr" 'no json object follows the prose'
  run --separate-stderr zsh "$DIGEST"
  [ "$status" -eq 2 ]
  run --separate-stderr zsh "$DIGEST" "$D" "$D"
  [ "$status" -eq 2 ]
  contains "$stderr" 'more than one definition given'
  run --separate-stderr zsh "$DIGEST" --what
  [ "$status" -eq 2 ]
  run --separate-stderr zsh "$DIGEST" "$BATS_TEST_TMPDIR/none.md"
  [ "$status" -eq 2 ]
  contains "$stderr" 'cannot read'
}

@test "the definition-gate agent declares read-only tools only" {
  local tools
  tools="$(awk 'NR == 1 && /^---$/ { f = 1; next } f && /^---$/ { exit } f && /^tools:/' "$AGENT")"
  [ "$tools" = "tools: Read, Grep, Glob" ]
  [ "$(awk 'NR == 1 && /^---$/ { f = 1; next } f && /^---$/ { exit } f && /^name:/' "$AGENT")" = "name: definition-gate" ]
}

@test "the definition-gate agent names each check, its two verdicts, and that it writes nothing" {
  local body c
  body="$(tr -s '[:space:]' ' ' < "$AGENT")"
  for c in specific testable behaviour serves non-goal persona measure; do
    contains "$body" "| \`$c\` |"
  done
  contains "$body" '**`defined`** when no check has a finding'
  contains "$body" '**`needs-work`** when any check has one'
  contains "$body" 'You write no file, edit no issue and run no command'
  contains "$body" 'names an implementation instead of behaviour: a file, a module, a class, a library'
  contains "$body" 'names a charter entry whose `status` is `retired`, or names no entry at all that is `active`'
  contains "$body" 'does what an `active` charter non-goal says the product deliberately does not do'
  contains "$body" 'that is not a persona id in the registry'
  contains "$body" 'whose `measure` does not say how it is measured'
}

@test "the definition-gate agent returns cannot-judge, never a verdict, on an input it cannot read" {
  local body
  body="$(tr -s '[:space:]' ' ' < "$AGENT")"
  contains "$body" 'The repo root is the work tree that holds `definition_path`'
  contains "$body" '`repo` names the repo; it is never where you read.'
  contains "$body" '## When an input cannot be read'
  contains "$body" '{ "verdict": "cannot-judge", "findings": [],'
  contains "$body" 'A check counts only once you have applied it to what you read.'
  contains "$body" '`verdict` is `defined` or `needs-work`, or `cannot-judge` as the section *When an input cannot be read* says.'
  contains "$body" 'It is `[]` exactly when the verdict is `defined` or `cannot-judge`.'
  # the cannot-judge branch comes before the verdict rules it guards
  [ "$(grep -n '^## When an input cannot be read$' "$AGENT" | cut -d: -f1)" -lt \
    "$(grep -n '^## The verdict$' "$AGENT" | cut -d: -f1)" ]
}

@test "ARCHITECTURE.md's The gate and Defined pins who judges, writes and reads, and every reason" {
  local section r
  section="$(awk '/^### The gate and Defined$/ { f = 1; next } f && /^##/ { exit } f' "$REPO_ROOT/ARCHITECTURE.md" \
    | tr -s '[:space:]' ' ')"
  [ -n "$section" ]
  contains "$section" '**The gate judges, the stamp writes, the check reads.**'
  contains "$section" '**It rejects an acceptance criterion that names an implementation, a Feature that serves no active charter entry or hits an active non-goal, an unknown persona, and a non-functional target with no measure**'
  contains "$section" 'holding the json block rewritten as `jq -cS '"'"'.gate = null'"'"'`, hashed with `prose-hash.zsh`'
  contains "$section" '`charter_version` to the charter'"'"'s `provenance.prose_sha256`'
  contains "$section" 'it returns `"verdict": "cannot-judge"` with no findings, which the stamp refuses'
  contains "$section" '**A definition the validator rejects is never stamped.**'
  contains "$section" '`origin/HEAD` by default, and **never the working tree**'
  for r in missing invalid not-gated stale-gate needs-work; do
    contains "$section" "| \`$r\` |"
  done
  contains "$section" 'A stale gate is reported before its verdict'
}

@test "--help prints the usage line on stdout and exits 0, for the stamp and the digest" {
  run --separate-stderr zsh "$STAMP" --help
  [ "$status" -eq 0 ]
  [ "$output" = "usage: stamp-definition-gate.zsh --file <definition.md> --verdict-file <verdict.json>" ]
  run --separate-stderr zsh "$DIGEST" -h
  [ "$status" -eq 0 ]
  [ "$output" = "usage: definition-digest.zsh <definition.md>" ]
}
