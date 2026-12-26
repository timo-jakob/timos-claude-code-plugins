#!/usr/bin/env bats
#
# The acceptance seal contract (#3831, child 1 of epic #3830): ARCHITECTURE.md's
# section *Acceptance seal contract (`acceptance-seal/v1`)*.
#
# tests/quality-acceptance-seal.bats runs the script; this suite pins the
# sentences the later children of the epic build on, and keeps the section and
# the script saying the same thing:
#   * the load-bearing sentences — what adopted means, what the seal covers,
#     that only `seal` writes the manifest, that a human may reseal and a human
#     then approves — each scoped to the contract's own section, so a clause
#     stated elsewhere in the document cannot satisfy it;
#   * the section's examples, which are fed to the script: a documented
#     manifest or ledger line the script refuses would be a contract nobody
#     implements;
#   * the rule names, exit codes and usage lines, read from both sides.

bats_require_minimum_version 1.5.0

load assertions

setup() {
  unset GIT_DIR GIT_WORK_TREE GIT_COMMON_DIR GIT_INDEX_FILE GITHUB_ACTIONS
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  ARCH="$REPO_ROOT/ARCHITECTURE.md"
  S="$REPO_ROOT/quality/scripts/acceptance-seal.zsh"
  # the section as written, and flattened for needles that span a line break;
  # the terminator is the next H2, so the section's own H3s stay inside it
  RAW="$(awk '/^## Acceptance seal contract \(`acceptance-seal\/v1`\)$/ { on = 1; print; next } on && /^## / { exit } on' "$ARCH")"
  SECTION="$(printf '%s' "$RAW" | tr -s '[:space:]' ' ')"
}

# The Nth fenced block of the section whose info string is $1, without its fences.
block() {
  printf '%s\n' "$RAW" | awk -v lang="$1" -v want="$2" '
    $0 == "```" lang { n++; on = (n == want); next }
    on && $0 == "```" { on = 0; next }
    on'
}

@test "the section exists under its exact heading, and the plugin section links its anchor" {
  [ -n "$SECTION" ]
  starts_with "$SECTION" '## Acceptance seal contract (`acceptance-seal/v1`)'
  contains "$(tr -s '[:space:]' ' ' < "$ARCH")" '([`acceptance-seal/v1`](#acceptance-seal-contract-acceptance-sealv1), #3831)'
}

@test "the section says what adopted means, and that nothing else does" {
  contains "$SECTION" '**A repo has adopted quality when `tests/acceptance/SEALED.json` exists on its default branch.** Nothing else means adopted.'
  contains "$SECTION" '**Exit 4 describes the checkout, never adoption.** `seal` and `check` exit 4 and change nothing when the checkout at `--repo` has no manifest.'
  contains "$SECTION" 'A caller decides adoption from the default branch. In an adopted repo an exit 4 is a broken seal: the checkout deleted the manifest.'
  contains "$SECTION" 'Adoption adds the manifest once, with `"files": {}`, or, when bootstrap renders a first set of acceptance tests, with one `story` 0 entry per rendered file.'
}

@test "the section says what the seal covers and what it leaves out" {
  contains "$SECTION" '**The seal covers every file under `tests/acceptance/` except `SEALED.json` itself**: the tests, and the helpers and fixtures beside them.'
  contains "$SECTION" 'Only the `SEALED.json` directly under `tests/acceptance/` is the manifest; a file of that name in a subdirectory is a file like any other.'
  contains "$SECTION" 'A file git ignores and the manifest does not list, such as a test runner'"'"'s cache, is not counted.'
  contains "$SECTION" 'How the system under test is started, and the CI job that runs the tree, live outside `tests/acceptance/` and are not sealed.'
}

@test "the section says only seal writes the manifest" {
  contains "$SECTION" '**Only `acceptance-seal.zsh seal` writes the manifest.** No agent, session or other script edits `SEALED.json` once adoption has added it.'
  contains "$SECTION" 'Bootstrap writes the `story` 0 entries of the manifest it adds itself, never through `seal`: `seal` refuses `--story 0` and no ledger line carries `story` 0, so the run check reports a `story` 0 entry the manifest at `<sha>` does not hold as `unaccounted`.'
  contains "$SECTION" 'A file whose entry already holds its hash changes nothing.'
  contains "$SECTION" '`seal` never takes a manifest from the directory it copies from.'
}

@test "the section says a human may reseal and that a human then approves" {
  contains "$SECTION" '**A human may edit a sealed test and run `seal` by hand, and a human then approves that PR.** The ledger of a `seal` run by hand is never rendered into a PR body, so that body carries no quality evidence for the changed entry and `approval` exits 1 for it.'
  contains "$SECTION" 'Outside the quality run, no automated session edits a sealed file or runs `seal`. The quality run'"'"'s `seal` is the only automated writer, and its PR carries the evidence.'
  contains "$SECTION" '`evidence` renders a quality run'"'"'s ledger as the PR body'"'"'s **Quality evidence** section,'
}

@test "the section says when the ledger accounts for an entry" {
  contains "$SECTION" '**The ledger accounts for a manifest entry when its last line for that path says what the entry is now**: the same hash and story, or `removed` when the entry is gone. An earlier line for the same path accounts for nothing.'
  contains "$SECTION" 'which ends in one hidden line, `<!-- quality-evidence/v1: <the ledger lines as one compact JSON array> -->`. An empty or absent ledger renders nothing.'
}

@test "the section states the three checks, their rules and the hand-edit case" {
  contains "$SECTION" '1. **Integrity**, `check --repo <dir>`: every file under `tests/acceptance/` is listed and matches its hash, and every listed file exists.'
  contains "$SECTION" '`acceptance-seal: <rule>: <path>`, with the rule `changed`, `unlisted` or `missing`.'
  contains "$SECTION" '2. **The run check**, `check --repo <dir> --base <sha> --ledger <file>`: integrity, and every manifest entry that differs from the manifest at `<sha>` is accounted for by the ledger. One that is not is reported with the rule `unaccounted`.'
  contains "$SECTION" 'A sealed test and its manifest hash edited by hand to agree pass integrity and fail here.'
  contains "$SECTION" 'A commit with no manifest has no entries, and an absent ledger has no lines.'
  contains "$SECTION" 'it exits 1, with one line `acceptance-seal: human-approval: <path>` per entry, when an entry that exists in the manifest at `<sha>` was changed or removed and the body'"'"'s `quality-evidence/v1` line does not account for it.'
  contains "$SECTION" 'A PR that only adds entries exits 0. A body with no such line, with two of them, or with one that is not an array of ledger lines, carries no evidence.'
  contains "$SECTION" '`approval` compares manifests only and hashes no file, so its exit 0 means no human approval is needed only when integrity also exits 0 on the same checkout: on any other exit from either a human approves, and the stderr line is the reason.'
  contains "$SECTION" '**`<sha>` is the commit the checked-out branch started from**: the merge base of the checkout'"'"'s `HEAD` and the default branch, computed again after a rebase. It is never the default branch'"'"'s tip, which may hold entries the branch never touched.'
}

@test "every rule the section names is one the script reports, and the script reports no other" {
  local rule
  for rule in changed unlisted missing unaccounted; do
    contains "$SECTION" "\`$rule\`"
    contains "$(cat "$S")" "rule: \"$rule\""
  done
  [ "$(grep -o 'rule: "[a-z-]*"' "$S" | sort -u | wc -l | tr -d ' ')" = "4" ]
  contains "$(cat "$S")" 'human-approval: \(.)'
}

@test "the section's exit codes are the script's" {
  contains "$SECTION" '| `seal` | sealed; stdout `acceptance-seal: sealed: <n> added, <n> changed, <n> removed` | — | the checkout has no manifest |'
  contains "$SECTION" '| `check` | intact; stdout `acceptance-seal: intact` | the seal is broken, one stderr line per finding | the checkout has no manifest |'
  contains "$SECTION" '| `evidence` | the section is printed, or there is nothing to print | — | — |'
  contains "$SECTION" '| `approval` | no human approval is needed when integrity also exits 0 | a human approves, one stderr line per entry | — |'
  contains "$SECTION" 'Every mode exits 2 on a usage error and 3 on a runtime error'
  contains "$SECTION" 'On 2, 3 and 4 nothing is printed on stdout.'
  contains "$SECTION" 'It also exits 3 for a path it is asked both to seal and to remove, for a `--remove` path that is neither sealed nor present, and for a `--from` that holds no file when no `--remove` is given: a caller with nothing to seal does not call `seal`.'
  # the script's own header states the same codes, mode by mode
  local header
  header="$(sed -n '/^# Exit codes:/,/^$/p' "$S" | sed 's/^# \{0,1\}//' | tr -s '[:space:]' ' ')"
  contains "$header" 'seal 0 sealed, stdout `acceptance-seal: sealed: <n> added, <n> changed, <n> removed` · 4 the checkout has no manifest'
  contains "$header" 'check 0 intact, stdout `acceptance-seal: intact` · 1 broken'
  contains "$header" '· 4 the checkout has no manifest evidence 0 printed, or nothing to print'
  contains "$header" 'approval 0 no human approval needed when check --repo also exits 0 · 1 a human approves'
  contains "$header" 'all 2 usage · 3 runtime'
}

@test "the section's usage block is the script's usage, line for line" {
  local doc usage
  doc="$(block text 1 | tr -s '[:space:]' ' ')"
  [ -n "$doc" ]
  usage="$(zsh "$S" 2>&1 >/dev/null | sed -e 's/^usage: //' -e 's/^ *//' | tr -s '[:space:]' ' ')"
  [ -n "$usage" ]
  [ "$doc" = "$usage" ]
}

@test "the schema string is the same in the section and in the script" {
  contains "$SECTION" '| `schema` | `"acceptance-seal/v1"` |'
  [ "$(grep -c '^schema="acceptance-seal/v1"$' "$S")" = "1" ]
}

@test "the section says an entry's story 0 means sealed by bootstrap, and that only bootstrap writes it (#3929)" {
  contains "$SECTION" '| `files.<path>.story` | the number of the story whose run last sealed the file, 1 or more; `0` means sealed by bootstrap, and only bootstrap writes `0` |'
}

@test "the section's example manifest is one the script reads" {
  local repo="$BATS_TEST_TMPDIR/repo"
  mkdir -p "$repo/tests/acceptance"
  block json 1 > "$repo/tests/acceptance/SEALED.json"
  [ "$(jq -r '.schema' "$repo/tests/acceptance/SEALED.json")" = "acceptance-seal/v1" ]
  [ "$(jq -r '.files | keys | join(" ")' "$repo/tests/acceptance/SEALED.json")" = "cli/export-orders.bats" ]
  # read as a manifest, its one listed file is simply not there: missing, never exit 3
  run --separate-stderr zsh "$S" check --repo "$repo"
  [ "$status" -eq 1 ]
  [ "$stderr" = "acceptance-seal: missing: cli/export-orders.bats" ]
}

@test "the section's example ledger line is one the script reads, with every field the table names" {
  local ledger="$BATS_TEST_TMPDIR/seal-ledger.jsonl" field
  block json 2 > "$ledger"
  [ "$(wc -l < "$ledger" | tr -d ' ')" = "1" ]
  [ "$(jq -r 'keys_unsorted | join(" ")' "$ledger")" = "ts story path change sha256 verdict" ]
  for field in ts story path change sha256 verdict; do
    contains "$SECTION" "| \`$field\` |"
  done
  run --separate-stderr zsh "$S" evidence --ledger "$ledger"
  [ "$status" -eq 0 ]
  contains "$output" '| `cli/export-orders.bats` | added | #412 | written |'
}
