#!/usr/bin/env bats
#
# board-status.zsh (#3621, epic #3196): the one rule that derives a board
# item's Status from issue facts. Every rule row, #1171's five rows, the
# zero-children epic, Ready against needs-refinement and Defined only for
# type:feature, plus every refusal of the input.

bats_require_minimum_version 1.5.0

load assertions

setup() {
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  SCRIPT="$REPO_ROOT/product/scripts/board-status.zsh"
}

# status_of <jq update> — the status of an open, unlabelled, childless issue
# with no PR, no spec and not Defined, after the update is applied.
status_of() {
  jq -cn "{state: \"OPEN\", state_reason: null, labels: [], closing_pr_open: false,
    closing_pr_merged: false, sub_issues_total: 0, sub_issues_closed: 0,
    child_pr_open: false, story_spec: false, defined: false} | ${1:-.}" > "$BATS_TEST_TMPDIR/facts.json"
  run "$SCRIPT" < "$BATS_TEST_TMPDIR/facts.json"
}

# --- rule 1: closed -------------------------------------------------------------

@test "rule 1: closed as completed is Done, whatever else holds (#3621)" {
  status_of '.state = "CLOSED" | .state_reason = "COMPLETED" | .closing_pr_open = true | .story_spec = true'
  [ "$status" -eq 0 ]
  [ "$output" = "Done" ]
}

@test "rule 1: closed as not planned or duplicate, or with no reason, is archive (#3621)" {
  local reason
  for reason in '"NOT_PLANNED"' '"DUPLICATE"' 'null'; do
    status_of ".state = \"CLOSED\" | .state_reason = $reason | .sub_issues_total = 2 | .sub_issues_closed = 2"
    [ "$status" -eq 0 ]
    [ "$output" = "archive" ]
  done
}

# --- rule 2: In test ------------------------------------------------------------

@test "rule 2: open with every one of its sub-issues closed is In test (#1171 row 4, #3621)" {
  status_of '.sub_issues_total = 3 | .sub_issues_closed = 3 | .child_pr_open = true'
  [ "$output" = "In test" ]
}

@test "rule 2: open with a merged closing PR is In test, ahead of an open one (#3621)" {
  status_of '.closing_pr_merged = true | .closing_pr_open = true'
  [ "$output" = "In test" ]
}

@test "the zero-children epic is never In test: 0 of 0 closed is not all closed (#1171 row 1, #3621)" {
  status_of '.labels = ["epic"]'
  [ "$status" -eq 0 ]
  [ "$output" = "To analyse" ]
}

# --- rule 3: In progress --------------------------------------------------------

@test "rule 3: an open closing PR is In progress (#3621)" {
  status_of '.closing_pr_open = true | .story_spec = true'
  [ "$output" = "In progress" ]
}

@test "rule 3: no child closed but a child PR open is In progress (#1171 row 2, #3621)" {
  status_of '.sub_issues_total = 5 | .child_pr_open = true'
  [ "$output" = "In progress" ]
}

@test "rule 3: some but not all sub-issues closed is In progress, with or without a child PR (#1171 row 3, #3621)" {
  status_of '.sub_issues_total = 5 | .sub_issues_closed = 1'
  [ "$output" = "In progress" ]
  status_of '.sub_issues_total = 5 | .sub_issues_closed = 4 | .child_pr_open = true'
  [ "$output" = "In progress" ]
}

@test "#1171 row 1: an open epic with children, none closed and no child PR, is not started (#3621)" {
  status_of '.labels = ["epic"] | .sub_issues_total = 5'
  [ "$output" = "To analyse" ]
}

@test "#1171 row 5: a closed epic is Done (#3621)" {
  status_of '.labels = ["epic"] | .state = "CLOSED" | .state_reason = "COMPLETED" | .sub_issues_total = 5 | .sub_issues_closed = 2'
  [ "$output" = "Done" ]
}

# --- rule 4: Ready --------------------------------------------------------------

@test "rule 4: a story-spec block and no needs-refinement label is Ready, ahead of Defined (#3621)" {
  status_of '.story_spec = true | .labels = ["type:feature"] | .defined = true'
  [ "$output" = "Ready" ]
}

@test "rule 4: a story-spec block with needs-refinement, in any case, is not Ready (#3621)" {
  status_of '.story_spec = true | .labels = ["Needs-Refinement"]'
  [ "$output" = "To analyse" ]
  status_of '.story_spec = true | .labels = ["needs-refinement", "type:feature"] | .defined = true'
  [ "$output" = "Defined" ]
}

# --- rule 5: Defined ------------------------------------------------------------

@test "rule 5: an open type:feature that is Defined is Defined, the label in any case (#3621)" {
  status_of '.labels = ["Type:Feature"] | .defined = true'
  [ "$output" = "Defined" ]
}

@test "rule 5: Defined only for type:feature; an enabler, a bug, an idea or an untyped issue is To analyse (#3621)" {
  local label
  for label in '["type:enabler"]' '["type:bug"]' '["type:idea"]' '[]' '["feature"]'; do
    status_of ".labels = $label | .defined = true"
    [ "$output" = "To analyse" ]
  done
}

@test "rule 6: a type:feature that is not Defined is To analyse (#3621)" {
  status_of '.labels = ["type:feature"]'
  [ "$status" -eq 0 ]
  [ "$output" = "To analyse" ]
}

# --- the input ------------------------------------------------------------------

@test "exactly one line is printed (#3621)" {
  status_of '.closing_pr_open = true'
  [ "${#lines[@]}" -eq 1 ]
}

@test "two JSON objects on stdin are refused with exit 2 (#3621)" {
  status_of
  local one="$output"
  [ "$one" = "To analyse" ]
  run -2 "$SCRIPT" < <(cat "$BATS_TEST_TMPDIR/facts.json" "$BATS_TEST_TMPDIR/facts.json")
  [ "$output" = "board-status.zsh: stdin must hold exactly one JSON object" ]
}

@test "empty stdin, garbage, a non-object and a missing fact are refused with exit 2 (#3621)" {
  run -2 "$SCRIPT" < /dev/null
  [ "$output" = "board-status.zsh: stdin must hold exactly one JSON object" ]
  run -2 "$SCRIPT" <<< 'not json'
  starts_with "$output" "board-status.zsh: parse error"
  run -2 "$SCRIPT" <<< '[1]'
  [ "$output" = "board-status.zsh: the facts must be a JSON object" ]
  run -2 "$SCRIPT" <<< '{"state": "OPEN"}'
  starts_with "$output" "board-status.zsh: missing fact: state_reason, labels,"
}

@test "each fact of the wrong type is refused with exit 2 (#3621)" {
  local bad
  for bad in '.state = "open"' '.state_reason = 1' '.labels = "epic"' '.labels = [1]' \
             '.closing_pr_open = "no"' '.defined = null' '.sub_issues_total = -1' \
             '.sub_issues_closed = 1.5' '.sub_issues_closed = 2 | .sub_issues_total = 1'; do
    status_of "$bad"
    [ "$status" -eq 2 ]
    starts_with "$output" "board-status.zsh: "
  done
}

@test "an argument is a usage error, exit 2 (#3621)" {
  run -2 "$SCRIPT" --all
  [ "${lines[0]}" = "board-status.zsh: takes no arguments (the facts come on stdin)" ]
  [ "${lines[1]}" = "usage: board-status.zsh < facts.json" ]
}

@test "no jq on PATH is exit 3 (#3621)" {
  mkdir -p "$BATS_TEST_TMPDIR/bin"
  ln -s "$(command -v cat)" "$BATS_TEST_TMPDIR/bin/cat"
  PATH="$BATS_TEST_TMPDIR/bin" run -3 /bin/zsh "$SCRIPT" < /dev/null
  [ "$output" = "board-status.zsh: jq is not on PATH" ]
}

# --- the contract, stated once in ARCHITECTURE.md and on the reference page -----

arch_section() {
  sed -n '/^## Product board (#3621)/,/^## Agent model selection/p' "$REPO_ROOT/ARCHITECTURE.md"
}

@test "ARCHITECTURE.md's Product board states the board, the columns, the credential and skip-with-warning (#3621)" {
  local s
  s="$(arch_section | tr -s '[:space:]' ' ')"
  contains "$s" 'the open project linked to the repository whose title is `<name> board`'
  contains "$s" 'Bootstrap will create it (#3622); until then it is created by hand.'
  contains "$s" '**The board is a view of issue state, never a second source of truth: nobody moves a card by hand.**'
  contains "$s" 'Its Status column has six options, in this order: To analyse, Defined, Ready, In progress, In test and Done.'
  contains "$s" 'An epic with no sub-issues is never In test: none closed of none is not all closed.'
  contains "$s" 'It keeps no state: every call derives each item again from issue state.'
  contains "$s" '**The credential** is the person'"'"'s own `gh auth` with the `project` scope. Nothing is stored, and no App, workflow or repository secret is used.'
  contains "$s" 'reports a failed sync as one warning line and still succeeds'
  contains "$s" '4 when the token lacks the `project` scope, with a stderr line naming `gh auth refresh -h github.com -s project`, and 5 when no board is linked, with a stderr line naming bootstrap.'
}

@test "the rule table is the same six rows in ARCHITECTURE.md and on the reference page (#3621)" {
  local page="$REPO_ROOT/docs/reference/product-board.md"
  local a b
  a="$(arch_section | grep -E '^\| [1-6] \|')"
  b="$(sed -n '/^## The rule/,/^## /p' "$page" | grep -E '^\| [1-6] \|')"
  [ "$(printf '%s\n' "$a" | wc -l)" -eq 6 ]
  [ "$a" = "$b" ]
  contains "$a" '| 4 | open, with a story-spec/v1 block and no `needs-refinement` label | Ready |'
  contains "$a" '| 5 | an open `type:feature` that is Defined | Defined |'
}

@test "the reference page states every fact and every sync exit, and is registered in the index and the nav (#3621)" {
  local page="$REPO_ROOT/docs/reference/product-board.md" f
  for f in state state_reason labels closing_pr_open closing_pr_merged sub_issues_total sub_issues_closed child_pr_open story_spec defined; do
    grep -qE "^\| \`$f\` \|" "$page"
  done
  grep -qF '| 4 | the `gh` token lacks the `project` scope: run `gh auth refresh -h github.com -s project` |' "$page"
  grep -qF '| 5 | no board is linked to the repository: bootstrap will create it (#3622) |' "$page"
  contains "$(tr -s '[:space:]' ' ' < "$page")" 'Bootstrap will create it (#3622); until then, create it by hand.'
  grep -qF -- '- [Product board](product-board.md)' "$REPO_ROOT/docs/reference/index.md"
  grep -qF '      - Product board: reference/product-board.md' "$REPO_ROOT/mkdocs.yml"
  grep -qF '[Product board](product-board.md)' "$REPO_ROOT/docs/reference/plugins.md"
}

@test "the header of each script states its exits as the docs do (#3621)" {
  grep -qF '#   3 — jq is not on PATH' "$SCRIPT"
  local sync="$REPO_ROOT/product/scripts/sync-board.zsh"
  grep -qF '#   4 — the gh token lacks the `project` scope; stderr names' "$sync"
  grep -qF '#   5 — no open project titled `<name> board` is linked to the repository;' "$sync"
}
