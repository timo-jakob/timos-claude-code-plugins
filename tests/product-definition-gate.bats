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
  contains "$section" '**The product gate** is the `definition-gate` agent (`product/agents/definition-gate.md`)'
  contains "$section" 'Given `{ repo, issue, definition_path }`'
  contains "$section" 'returns one JSON object, `{ "verdict": "defined" | "needs-work" | "cannot-judge", "findings": [{ "check", "detail" }], "summary" }`'
  contains "$section" 'It writes nothing: its tools are read-only.'
  contains "$section" '**It rejects an acceptance criterion that names an implementation, a Feature that serves no active charter entry or hits an active non-goal, an unknown persona, and a non-functional target with no measure**'
  contains "$section" 'as well as a field that is not specific and a criterion that is not testable.'
  contains "$section" 'Serving a retired charter entry is a finding too.'
  contains "$section" 'Its checks, by name, are stated in the agent and nowhere else.'
  contains "$section" 'Keys under `extensions` are not judged until the epic that adds a key adds its check to the gate.'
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

@test "ARCHITECTURE.md's The gate and Defined pins the gate's scope and its cannot-judge sentence" {
  local section
  section="$(awk '/^### The gate and Defined$/ { f = 1; next } f && /^##/ { exit } f' "$REPO_ROOT/ARCHITECTURE.md" \
    | tr -s '[:space:]' ' ')"
  [ -n "$section" ]
  contains "$section" 'Three parts of the `product` plugin decide whether a Feature is Defined (#3599).'
  contains "$section" 'it judges a definition the validator has passed from the product side only'
  contains "$section" 'When it cannot read the definition, the charter, the persona registry or the page an active non-goal'"'"'s `ref` names it returns `"verdict": "cannot-judge"` with no findings, which the stamp refuses, so an input it could not read never becomes a `defined`.'
}

@test "ARCHITECTURE.md's The gate and Defined pins the digest's recipe and what moves it" {
  local section
  section="$(awk '/^### The gate and Defined$/ { f = 1; next } f && /^##/ { exit } f' "$REPO_ROOT/ARCHITECTURE.md" \
    | tr -s '[:space:]' ' ')"
  [ -n "$section" ]
  contains "$section" '**The digest** that binds a verdict to the content is `product/scripts/definition-digest.zsh <definition.md>`, the one recipe both other scripts call: the prose region between the sentinels, then one line holding the json block'
  contains "$section" 'So the block'"'"'s layout, its key order and its `gate` section never move the digest, and any change to the prose or to any other block field does.'
}

@test "ARCHITECTURE.md's The gate and Defined pins the stamp's invocation, fields, rewrite and exits" {
  local section
  section="$(awk '/^### The gate and Defined$/ { f = 1; next } f && /^##/ { exit } f' "$REPO_ROOT/ARCHITECTURE.md" \
    | tr -s '[:space:]' ' ')"
  [ -n "$section" ]
  contains "$section" '**The stamp**, `product/scripts/stamp-definition-gate.zsh --file <definition.md> --verdict-file <verdict.json>`, is the one writer of the `gate` section.'
  contains "$section" 'It sets `verdict` from the gate'"'"'s verdict, `sha256` to the digest, `charter_version` to the charter'"'"'s `provenance.prose_sha256` (the charter found as the validator finds it) and `judged_at` to the time it ran, in UTC.'
  contains "$section" 'It rewrites only the json block and keeps every other line byte for byte.'
  contains "$section" 'It exits 0 on a stamp, 2 on a usage error or a check that cannot complete, and 3 when the file fails the validator, which it then leaves byte-identical.'
}

@test "ARCHITECTURE.md's The gate and Defined pins the Defined check's invocation, output, reasons in order and exits" {
  local raw section
  raw="$(awk '/^### The gate and Defined$/ { f = 1; next } f && /^##/ { exit } f' "$REPO_ROOT/ARCHITECTURE.md")"
  section="$(printf '%s' "$raw" | tr -s '[:space:]' ' ')"
  [ -n "$section" ]
  contains "$section" '**The Defined check**, `product/scripts/feature-defined.zsh --repo-dir <dir> --issue <N> [--ref <ref>]`, reads the definition, the charter and the persona registry at `<ref>` with git, `origin/HEAD` by default, and **never the working tree**.'
  contains "$section" 'A document a linked submodule carries is read at the commit `<ref>` pins it to.'
  contains "$section" 'It exits 0 with `{"defined":true,"path","sha256"}` only for a valid definition whose gate verdict is `defined` and whose `gate.sha256` is the digest of its content.'
  contains "$section" 'Otherwise it exits 1 with `{"defined":false,"reason"}`, the first of these that holds:'
  contains "$section" '| `missing` | no definition at `<ref>` |'
  contains "$section" '| `invalid` | the definition fails the validator, whose violations go to stderr |'
  contains "$section" '| `not-gated` | its `gate` is `null` |'
  contains "$section" '| `stale-gate` | `gate.sha256` is not the digest of the content: it was edited after the gate ran |'
  contains "$section" '| `needs-work` | the gate'"'"'s verdict is `needs-work` |'
  # "the first of these that holds": the table's order is the check's order
  [ "$(printf '%s\n' "$raw" | sed -n 's/^| `\([a-z-]*\)` | .*/\1/p' | tr '\n' ' ')" = "missing invalid not-gated stale-gate needs-work " ]
  contains "$section" 'A stale gate is reported before its verdict, because a verdict judged on other content says nothing about this content.'
  contains "$section" 'It exits 2 on a usage error and 3 on a git failure or a check that cannot complete: a ref that does not resolve, a directory that is no git repository, or a submodule that may hold the charter or the registry and has no local checkout.'
  contains "$section" '**`charter_version` is recorded, not compared.** The Defined check does not re-judge a Feature when the charter changes; a later check that does reads it from there.'
}

@test "the definition-gate agent pins its stance, its input and where it reads" {
  local body
  body="$(tr -s '[:space:]' ' ' < "$AGENT")"
  [ "$(awk 'NR == 1 && /^---$/ { f = 1; next } f && /^---$/ { exit } f && /^model:/' "$AGENT")" = "model: fable" ]
  contains "$body" 'You judge it from the product side only. How the Feature is built is the technical stage'"'"'s question, never yours.'
  contains "$body" 'You are a pure function. You read files and return one JSON object.'
  contains "$body" '`product/scripts/stamp-definition-gate.zsh` stamps your verdict into the definition'"'"'s `gate` section, and `product/scripts/feature-defined.zsh` reads it back from the default branch.'
  contains "$body" '{ "repo": "owner/name", "issue": 12, "definition_path": "/abs/repo/docs/product/features/12/definition.md" }'
  contains "$body" '`definition_path` is the definition to judge, in the repo'"'"'s work tree.'
  contains "$body" 'You judge what that validator cannot.'
  contains "$body" 'the path with `docs/product/features/<issue>/definition.md` removed.'
  contains "$body" 'The prose is the human-authoritative text; the block mirrors it. Judge both, and treat a block field that disagrees with the prose as a finding of check `specific`; a field the prose merely does not word (an id, the title, a goal) is no finding.'
  contains "$body" 'Each is the repo'"'"'s own file, or else the file at the same relative path in the first submodule `.gitmodules` declares that carries it, in file order.'
  contains "$body" 'Read each one'"'"'s json block: the charter'"'"'s `values`, `scope` and `non_goals` entries, each with an `id`, a `status` of `active` or `retired`, and either a `statement` or a `ref`; the registry'"'"'s `personas`, each with an `id`.'
  contains "$body" 'An `active` non-goal with a `ref` is stated on the page at `ref.path`, at `ref.anchor`, and `ref.title` is only the link'"'"'s title: read that page, from the root of the repo or submodule the charter was found in.'
  contains "$body" 'When the page has no heading at `ref.anchor`, the whole page is the non-goal.'
  contains "$body" 'Only an `active` non-goal'"'"'s wording is judged: no check reads what a value or a scope item says, by `statement` or by `ref`, only its `id` and `status`.'
}

@test "the definition-gate agent pins every check's whole row and the rules beside the table" {
  local body
  body="$(tr -s '[:space:]' ' ' < "$AGENT")"
  contains "$body" 'Each check has a name, and every finding names the check it fails.'
  [ "$(sed -n '/^| Check | A finding when |$/,/^$/p' "$AGENT" | grep -c '^| `')" -eq 7 ]
  contains "$body" '| `specific` | a field says nothing a reader could act on: a problem statement with no user and no consequence, a use case with no concrete scenario, a goal that restates the title, an out-of-scope item no one could test against, or a block field that disagrees with the prose |'
  contains "$body" '| `testable` | an acceptance criterion an observer could not check by using the product: no observable outcome, or a vague one ("fast", "easy", "works well") with no threshold |'
  contains "$body" '| `behaviour` | an acceptance criterion names an implementation instead of behaviour: a file, a module, a class, a library, a framework, a database table or column, an endpoint path, a queue, or how parts are wired together |'
  contains "$body" '| `serves` | `problem.serves` names a charter entry whose `status` is `retired`, or names no entry at all that is `active` |'
  contains "$body" '| `non-goal` | the Feature, read as a whole — its problem, use case and criteria — does what an `active` charter non-goal says the product deliberately does not do |'
  contains "$body" '| `persona` | a `personas` id, or the `use_case.actor`, that is not a persona id in the registry |'
  contains "$body" '| `measure` | a `non_functional` target whose `measure` does not say how it is measured — no percentile, rate, sample, tool, standard or condition a tester could reproduce — or whose target has no threshold |'
  contains "$body" 'A retired non-goal is not hit: the charter'"'"'s direction change took it back.'
  contains "$body" 'A criterion that names a user-visible surface by what the user sees ("the booking page shows …") describes behaviour and is no `behaviour` finding; one that names the code behind it ("the `BookingController` returns …") is.'
  contains "$body" 'Keys under `extensions` are not judged here. Each epic that adds a key to `extensions` adds its own check to this gate when it ships; until then, an `extensions` key is neither a reason to pass nor to fail.'
}

@test "the definition-gate agent pins its cannot-judge branch, its verdict and its output rules in full" {
  local body
  body="$(tr -s '[:space:]' ' ' < "$AGENT")"
  contains "$body" 'If the definition, the charter, the persona registry or the page an `active` non-goal'"'"'s `ref` names cannot be found where the section above says to look, or the json block of the definition, the charter or the registry cannot be read, you cannot apply every check. Return no verdict, and no finding against the definition, which may be sound:'
  contains "$body" '`summary` names each file that could not be read and where it was looked for.'
  contains "$body" 'The stamp refuses this object and writes nothing, so the Feature stays not Defined until the gate runs where it can read its inputs.'
  contains "$body" 'Every finding is reported, not only the first, so one pass of the definer can address them all.'
  contains "$body" 'Return exactly one JSON object and nothing else:'
  contains "$body" '`findings` is an array of `{ "check", "detail" }`, `check` being one of the seven names above.'
  contains "$body" '`detail` names the field or id it is about (`AC-2`, `NF-1`, `problem.serves`, `use_case.actor`) and says, in the user'"'"'s terms, what would resolve it. It never proposes an implementation.'
  contains "$body" '`summary` is one or two sentences a product owner reads first.'
}

@test "--help prints the usage line on stdout and exits 0, for the stamp and the digest" {
  run --separate-stderr zsh "$STAMP" --help
  [ "$status" -eq 0 ]
  [ "$output" = "usage: stamp-definition-gate.zsh --file <definition.md> --verdict-file <verdict.json>" ]
  run --separate-stderr zsh "$DIGEST" -h
  [ "$status" -eq 0 ]
  [ "$output" = "usage: definition-digest.zsh <definition.md>" ]
}
