#!/usr/bin/env bats
#
# The grooming facts contract (#3780, epic #3197): ARCHITECTURE.md's
# *Grooming facts contract (`groom/v1`)* states where the facts live and why,
# the block, the estimate's sizes and the script's interface. These pins hold
# its load-bearing sentences, so a rewording that drops one reds here.

bats_require_minimum_version 1.5.0

load assertions

setup() {
  unset GITHUB_ACTIONS
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
}

section() {
  sed -n '/^## Grooming facts contract (`groom\/v1`)/,/^## Grooming rules contract/p' "$REPO_ROOT/ARCHITECTURE.md"
}

flat() { section | tr -s '[:space:]' ' '; }

@test "the section exists once, between the Product board and Agent model selection (#3780)" {
  [ "$(grep -c '^## Grooming facts contract (`groom/v1`)$' "$REPO_ROOT/ARCHITECTURE.md")" -eq 1 ]
  [ "$(section | wc -l | tr -d ' ')" -gt 50 ]
  contains "$(sed -n '/^## Product board (#3621)/,/^## Agent model selection/p' "$REPO_ROOT/ARCHITECTURE.md")" \
    '## Grooming facts contract (`groom/v1`)'
}

@test "the facts are a comment and never the body, no label on an open issue, the type is not a type: label (#3780)" {
  local s
  s="$(flat)"
  contains "$s" '**The facts are a comment on the issue, never part of its body**: one facts comment per issue, which the script edits in place.'
  contains "$s" '**The groomer adds no label to an issue that stays open**'
  contains "$s" '**the approved type is recorded in the facts, never applied as a `type:` label**.'
}

@test "and why: the readiness stamp's key hashes the body and the labels (#3780)" {
  local s
  s="$(flat)"
  contains "$s" "The reason is the readiness stamp's key (*Readiness stamp contract*): it hashes the issue's body and its labels, so a grooming write to either would make every Ready issue look changed and send it through the readiness gate again, at an agent's cost each time."
  contains "$s" 'A `type:` label would also change how `refine-issue` and the readiness gate treat the issue.'
}

@test "the comment's shape: the marker first line, one owner sentence, a collapsed details with one json fence (#3780)" {
  local s
  s="$(flat)"
  contains "$s" "The comment's first line is exactly \`<!-- groom/v1 -->\`. One sentence follows, saying the grooming skill owns the comment, then a collapsed \`<details>\` holding one fenced \`json\` object, the block:"
  contains "$s" 'The no-argument `/product:groom-backlog` sweep writes the facts comment of an issue that has none, through `apply-groom-report.zsh`, and leaves an issue that already has one alone.'
  contains "$s" '`/product:groom-backlog --changed <id>[,<id>...]` (#3790) judges again the open issues whose facts name one of those ids in `rests_on`, and writes over their facts through that same script. Any other correction of an existing facts comment goes through `groom-facts.zsh`.'
  contains "$s" 'The skill'"'"'s intake of one issue, `/product:groom-backlog <N>` (#3787), goes through that script: it judges the issue again and writes over its facts, and `--firm` replaces only the estimate'"'"'s grade, size and touches.'
  contains "$s" "A comment is a facts comment only when its first line is the marker and its author is trusted by the readiness stamp's rule (*Readiness stamp contract*); one that merely quotes the marker further down, or comes from anyone else, is not."
  contains "$s" 'An issue with two facts comments is an error that `read` and `write` both report, naming both, and neither picks one.'
}

@test "the block's fields and the sizes are stated (#3780)" {
  local s
  s="$(flat)"
  contains "$s" '| `rests_on` | the charter scope ids (`S-<n>`) the issue rests on; empty unless `type` is `"feature"` |'
  contains "$s" '| `missing` | what a `refine` lacks, as non-empty strings: at least one for `refine`, none for `keep` |'
  contains "$s" 'Every field is required, and a field the table does not name is refused.'
  contains "$s" '- `S`: one concern in one plugin or repo area;'
  contains "$s" '- `M`: several files in one plugin or repo area;'
  contains "$s" '- `L`: more than one plugin or repo area;'
  contains "$s" '- `XL`: must be split before it is built.'
  contains "$s" 'The estimate stores no duration: turning a size into one belongs to the forecast (#3200).'
  contains "$s" '`touches.plugins` the plugins it touches there. Outside a plugin repo it is empty at grade `rough`, and at grade `firm` it names the top-level directories the files lie in.'
}

@test "the example is the test fixture, and it validates (#3780)" {
  local ex
  ex="$(section | awk '/^\*\*An example\*\*/{f=1} f && /^```json$/{g=1; next} g && /^```$/{exit} g')"
  [ -n "$ex" ]
  [ "$(printf '%s\n' "$ex" | jq -c .)" = "$(jq -c . "$REPO_ROOT/tests/fixtures/product-groom/block.json")" ]
  printf '%s\n' "$ex" > "$BATS_TEST_TMPDIR/example.json"
  run "$REPO_ROOT/product/scripts/groom-facts.zsh" validate --file "$BATS_TEST_TMPDIR/example.json"
  [ "$status" -eq 0 ]
}

@test "the script's exits and violation rules are stated as the script implements them (#3780)" {
  local s h
  s="$(flat)"
  contains "$s" 'A violation is one stderr line `groom: <rule>: <detail>`, and every violation is reported, not only the first.'
  contains "$s" 'The rules are `schema`'
  contains "$s" '`missing-field` (a required field absent, named by its path), `bad-value`'
  contains "$s" 'and `bad-id-shape` (a charter id, repository, plugin name, time or charter digest of the wrong shape).'
  contains "$s" 'The script never edits the issue body and never adds or removes a label: every `gh` call it makes lists, creates, edits or deletes a comment.'
  contains "$s" 'and 4 on an invalid block, in which case it makes no `gh` call at all.'
  contains "$s" 'so that write deletes the comment it created, and a refused write leaves no comment behind unless that delete fails, when the script names the comment to delete by hand (#3807).'
  h="$(sed -n '1,/^emulate/p' "$REPO_ROOT/product/scripts/groom-facts.zsh" | sed 's/^#//' | tr -s '[:space:]' ' ')"
  contains "$h" "It never edits the issue body and never adds or removes a label: both are in the readiness stamp's key."
  contains "$h" 'read 0 the block · 1 no facts comment · 2 usage · 3 a gh failure'
  contains "$h" 'write 0 written · 2 usage · 3 a gh failure, two facts comments or a writer the trust rule does not cover · 4 an invalid block'
  contains "$h" 'A writer the trust rule does not cover leaves no comment: the one it created is deleted, unless that delete fails, when the script names the comment to delete by hand.'
}
