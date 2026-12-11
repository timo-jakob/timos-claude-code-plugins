#!/usr/bin/env bats
#
# A refined story states the outcome, our decisions and what must not happen,
# not the implementation (#3597). The issue-refiner drafts toward that: no
# unrequired file, test name or wording, an aim of about 400 words that nothing
# enforces, a link to the deciding clause instead of a restatement, no file list
# in a story body, and exact detail kept where it is our opinion or a contract.
# ARCHITECTURE.md's Story-spec contract records where the declared inventory
# comes from. These pins are prose pins: the agent is a model, so the suite
# holds the rule's text in place, sentence by sentence.

bats_require_minimum_version 1.5.0

load assertions

setup() {
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  AGENT="$REPO_ROOT/development/agents/issue-refiner.md"
  # hard wraps joined, so a sentence is pinned whole wherever it wraps
  FLAT="$(tr '\n' ' ' < "$AGENT" | tr -s ' ')"
}

# The #3597 section, from its heading to the next H2.
section() {
  awk '/^## Draft the outcome, not the implementation \(#3597\)$/ { on = 1; next }
       on && /^## / { exit }
       on { print }' "$AGENT" | tr '\n' ' ' | tr -s ' '
}

# ARCHITECTURE.md's Story-spec contract, from its heading to the next H2.
story_spec_contract() {
  awk '/^## Story-spec contract \(`story-spec\/v1`, #574\)$/ { on = 1; next }
       on && /^## / { exit }
       on { print }' "$REPO_ROOT/ARCHITECTURE.md" | tr '\n' ' ' | tr -s ' '
}

@test "the section exists and sits between the turn steps and repo mining (#3597)" {
  local steps rule mining
  steps="$(grep -n '^## What you do each turn$' "$AGENT" | cut -d: -f1)"
  rule="$(grep -n '^## Draft the outcome, not the implementation (#3597)$' "$AGENT" | cut -d: -f1)"
  mining="$(grep -n '^## Repo mining — ground the outside-in draft$' "$AGENT" | cut -d: -f1)"
  [ -n "$steps" ]
  [ -n "$rule" ]
  [ -n "$mining" ]
  [ "$steps" -lt "$rule" ]
  [ "$rule" -lt "$mining" ]
  [ "$(grep -o ' - \*\*' <<<"$(section)" | wc -l | tr -d ' ')" = "5" ]
  starts_with "$(section)" ' Every `proposed_prose` you draft follows these rules, on every turn:'
}

@test "a draft states the outcome and adds no unrequired file, test name or wording (#3597)" {
  contains "$(section)" '**State the outcome, our decisions and what must not happen.** A drafted story says what is true when it is done, the decisions we took, and what must not happen. Everything else is the implementer'"'"'s call: add no file, no test name and no exact wording that no architecture position, requirement or external interface requires.'
}

@test "about 400 words is an aim that nothing enforces (#3597)" {
  contains "$(section)" '**Draft toward about 400 words of prose.** The story-spec block is not counted. This is an aim, not a limit: nothing trims, warns or fails on length, and a story that needs more words to state its decisions keeps them.'
}

@test "a deciding clause is linked, never restated (#3597)" {
  contains "$(section)" '**Link the clause, never restate it.** Where an active target-architecture clause decides a point — in the repo'"'"'s own file or a linked one, a UI or API styleguide page included through its `ref` clause — the draft links the clause by citing it in the evidence form of *The Decisions-taken record* (*Decide from the target architecture first*, below) and does not repeat what it says.'
}

@test "a story body lists no files, and a split child's files stay in the payload (#3597)" {
  contains "$(section)" '**Do not list the files the story will touch.** The declared inventory is derived when the story is sized, from the prose and the areas `scope_boundaries.in` names. A split child'"'"'s file list goes in its `proposed_split` entry'"'"'s `files`, never in its `body`.'
  contains "$FLAT" 'never empty; the file list stays here and never enters the child'"'"'s `body` (#3597).'
}

@test "exact stays exact for opinions and contracts, and surface cases stay required (#3597)" {
  contains "$(section)" '**Exact stays exact where it is our opinion or a contract.** A tool choice, a threshold, a security rule and an external interface are stated exactly, and so is the wording an answered `gap` question records in a document. A point a cited clause decides is cited by the rule above, not restated. A surface-touching story still carries its `use_case` and its happy, corner and error `test_cases`: they are observable behaviour, never implementation.'
}

@test "proposed_prose points at the drafting rules (#3597)" {
  contains "$FLAT" '`proposed_story_spec`. Draft it by *Draft the outcome, not the implementation* (above). Emit `null` on an early turn'
}

@test "ARCHITECTURE.md's Story-spec contract carries the declared-inventory sentence (#3597)" {
  local block
  block="$(story_spec_contract)"
  [ -n "$block" ]
  contains "$block" 'A story body does not list the files it will touch. The declared inventory is derived when the story is sized, from the prose and `scope_boundaries.in`, which names areas. A split child'"'"'s inventory travels in the split payload, not in the child'"'"'s prose (#3597).'
}
