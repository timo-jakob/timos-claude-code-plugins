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
  status_of '.sub_issues_total = 1 | .sub_issues_closed = 1'
  [ "$output" = "In test" ]
}

@test "rule 2: open with a merged closing PR is In test, ahead of an open one (#3621)" {
  status_of '.closing_pr_merged = true | .closing_pr_open = true'
  [ "$output" = "In test" ]
}

@test "the zero-children epic is never In test by its sub-issues: 0 of 0 closed is not all closed (#1171 row 1, #3621)" {
  status_of '.labels = ["epic"]'
  [ "$status" -eq 0 ]
  [ "$output" = "To analyse" ]
  status_of '.labels = ["epic"] | .closing_pr_merged = true'
  [ "$output" = "In test" ]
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

@test "each fact of the wrong type is refused with exit 2, naming that fact (#3621)" {
  status_of '.state = "open"'
  [ "$status" -eq 2 ]
  [ "$output" = "board-status.zsh: state must be OPEN or CLOSED" ]
  status_of '.state_reason = 1'
  [ "$status" -eq 2 ]
  [ "$output" = "board-status.zsh: state_reason must be a string or null" ]
  local bad
  # an object, whose values map would accept, and a non-string member are refused
  # by the labels check itself, not by a later step of the rule
  for bad in '.labels = "epic"' '.labels = [1]' '.labels = {}' '.labels = {"a": "epic"}' '.labels = null'; do
    status_of "$bad"
    [ "$status" -eq 2 ]
    [ "$output" = "board-status.zsh: labels must be an array of strings" ]
  done
}

@test "every boolean fact is type-checked: a truthy non-boolean in any of the five is exit 2 (#3621)" {
  local bad
  for bad in '.closing_pr_open = "yes"' '.closing_pr_merged = "yes"' '.child_pr_open = "yes"' \
             '.story_spec = "yes"' '.defined = "yes"' '.defined = null'; do
    status_of "$bad"
    [ "$status" -eq 2 ]
    [ "$output" = "board-status.zsh: closing_pr_open, closing_pr_merged, child_pr_open, story_spec and defined must be booleans" ]
  done
}

@test "both counts must be non-negative integers, refused ahead of the exceeds check (#3621)" {
  local bad
  for bad in '.sub_issues_total = 3 | .sub_issues_closed = 1.5' '.sub_issues_total = 2.5' \
             '.sub_issues_total = -1' '.sub_issues_closed = -1' '.sub_issues_total = "3"'; do
    status_of "$bad"
    [ "$status" -eq 2 ]
    [ "$output" = "board-status.zsh: sub_issues_total and sub_issues_closed must be non-negative integers" ]
  done
  status_of '.sub_issues_closed = 2 | .sub_issues_total = 1'
  [ "$output" = "board-status.zsh: sub_issues_closed exceeds sub_issues_total" ]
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
  sed -n '/^## Product board (#3621)/,/^## Grooming facts contract/p' "$REPO_ROOT/ARCHITECTURE.md"
}

@test "ARCHITECTURE.md's Product board states the board, the columns, the credential and skip-with-warning (#3621)" {
  local s
  s="$(arch_section | tr -s '[:space:]' ' ')"
  contains "$s" 'the open project linked to the repository whose title is `<name> board`'
  contains "$s" 'When the run itself creates the GitHub repository, bootstrap creates it, its Status options, its Work type, Size and Lane fields and its views with `development/scripts/board/create-board.zsh` (#3622, #3794), which then runs `sync-board.zsh --all`.'
  contains "$s" '**The board is a view of issue state, never a second source of truth: nobody moves a card by hand.**'
  contains "$s" 'Its Status column has six options, in this order: To analyse, Defined, Ready, In progress, In test and Done.'
  contains "$s" 'An epic with no sub-issues is never In test by its sub-issues: none closed of none is not all closed, so only a merged closing PR puts it there.'
  contains "$s" 'It keeps no state: every call derives each item again from issue state.'
  contains "$s" '**The credential** is the person'"'"'s own `gh auth` with the `project` scope. Nothing is stored, and no App, workflow or repository secret is used.'
  contains "$s" 'reports a failed sync as one warning line and still succeeds'
  contains "$s" '4 when the token lacks the `project` scope, with a stderr line naming `gh auth refresh -h github.com -s project`, and 5 when no board is linked, with a stderr line naming the development plugin'"'"'s `create-board.zsh`.'
  contains "$s" '3 when it cannot complete the sync (a `gh` call that fails or gives an answer it cannot read, an issue that does not exist, a board with no Status field or no option the rule named, facts the rule refuses, a Defined check that cannot complete, grooming facts it cannot read, a Work type, Size or Lane field of another kind or with no option the facts named, or a missing `gh`, `jq` or sibling script)'
}

@test "ARCHITECTURE.md and the reference page state Work type, Size and Lane, their sources, the lane rule and the clearing rule (#3793)" {
  local a p rec
  a="$(arch_section | tr -s '[:space:]' ' ')"
  p="$(tr -s '[:space:]' ' ' < "$REPO_ROOT/docs/reference/product-board.md")"
  rec='The board'"'"'s Lane text field shows the lanes an issue occupies by the rule of *Grooming plan (`groom-plan/v1`)*, derived from its `groom/v1` facts'"'"' `estimate.touches` on every sync: one lane alone, several in `touches.plugins` order joined by ", ", and empty when the issue has no facts.'
  contains "$a" "$rec"
  contains "$p" "$rec"
  contains "$a" 'Beside Status the board has three fields: Work type, a single-select with Feature, Enabler, Bug and Idea; Size, a single-select with S, M, L and XL; and Lane, a text field.'
  contains "$a" 'The sync creates any of them the board lacks before it syncs the first issue, and on every sync it sets each one from the issue'"'"'s `groom/v1` facts (*Grooming facts contract*), read with `groom-facts.zsh read`, and from nothing else: Work type from `type` (feature, enabler, bug and idea are Feature, Enabler, Bug and Idea), Size from `estimate.size`, and Lane from `estimate.touches`.'
  contains "$a" '**The clearing rule:** with no facts the sync clears all three, and a fact that is absent, such as `type: null`, clears its own field, so no field keeps a value its facts no longer support.'
  contains "$a" 'Lane is derived, never stored in `groom/v1`.'
  contains "$a" 'Bootstrap'"'"'s `create-board.zsh` creates the three fields, with these options, when it creates a board, and reuses any the board already has, so a re-run never duplicates one (#3794).'
  contains "$a" 'Development'"'"'s copy of `sync-board.zsh` is byte-identical to product'"'"'s, and development carries a copy of `groom-facts.zsh` in `development/scripts/product/`, so the development skills set and clear the three fields with no product plugin installed.'
  lacks "$a" 'lags product'"'"'s'
  contains "$p" '| Work type | single-select: Feature, Enabler, Bug, Idea | the facts'"'"' `type`: feature, enabler, bug and idea are Feature, Enabler, Bug and Idea |'
  contains "$p" '| Size | single-select: S, M, L, XL | the facts'"'"' `estimate.size` |'
  contains "$p" '| Lane | text | the lanes the issue occupies, from the facts'"'"' `estimate.touches` |'
  contains "$p" 'an issue that touches this repository has one lane per plugin it names, so one touching `product` and `development` shows `product, development`; any other issue'"'"'s lane is its `touches.repo`.'
  contains "$p" '**The clearing rule.** An issue with no facts has all three fields cleared, and a fact that is absent, such as `type: null`, clears its own field while the others are set, so no field keeps a value its facts no longer support.'
  contains "$p" 'A board that lacks any of the three gets it created on the next sync.'
  contains "$p" 'Bootstrap'"'"'s `create-board.zsh` creates the three fields when it creates a board, and reuses any the board already has, so a re-run never duplicates one.'
  contains "$p" 'The `development` plugin'"'"'s copy of the sync is byte-identical to this one, so the development skills set and clear the three fields with no `product` plugin installed.'
  lacks "$p" 'sets Status alone'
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
  grep -qF '| 5 | no board is linked to the repository: stderr names `create-board.zsh` of the `development` plugin, which creates it, or create it by hand as [The board](#the-board) says |' "$page"
  contains "$(tr -s '[:space:]' ' ' < "$page")" 'When the run itself creates the GitHub repository, bootstrap creates it with `development/scripts/board/create-board.zsh` (#3622); otherwise, run that script as [Set up the product board](../how-to/set-up-the-product-board.md) says.'
  grep -qF '| 3 | the sync cannot complete: a `gh` call failed or gave an answer it cannot read, the issue does not exist, the board has no Status field or no option the rule named, the rule refused the facts, the Defined check could not complete, the grooming facts could not be read, a Work type, Size or Lane field is of another kind or has no option the facts named, or `gh`, `jq` or a sibling script is missing |' "$page"
  contains "$(tr -s '[:space:]' ' ' < "$page")" '`#<N> <status>`, `#<N> archive`, or `#<N> not on the board` for a closed issue the board does not hold.'
  contains "$(tr -s '[:space:]' ' ' < "$page")" '`--repo` is matched without regard to case: the sync takes the repository'"'"'s own spelling from GitHub, so the board it looks for is `<name> board` in that spelling.'
  contains "$(tr -s '[:space:]' ' ' < "$page")" '2 when it is given an argument or stdin is not exactly one object holding every fact with its type'
  grep -qF -- '- [Product board](product-board.md)' "$REPO_ROOT/docs/reference/index.md"
  grep -qF '      - Product board: reference/product-board.md' "$REPO_ROOT/mkdocs.yml"
  grep -qF '[Product board](product-board.md)' "$REPO_ROOT/docs/reference/plugins.md"
}

@test "the --repo-dir requirement is stated alike in ARCHITECTURE.md, the reference page and the sync's header (#3621)" {
  local a p h
  a="$(arch_section | tr -s '[:space:]' ' ')"
  contains "$a" 'The Defined check reads the checkout at `--repo-dir`, which must be a fetched checkout of the repository `--repo` names: the default `.` is right only when the current directory is that checkout.'
  contains "$a" 'Idea capture passes no `--repo-dir`: it syncs only the idea it has just filed, which carries `type:idea` alone and so is never checked.'
  p="$(tr -s '[:space:]' ' ' < "$REPO_ROOT/docs/reference/product-board.md")"
  contains "$p" 'The Defined check reads the checkout at `--repo-dir`, which must be a fetched checkout of the repository `--repo` names: the default `.` is right only when the current directory is that checkout.'
  contains "$p" '`/product:capture-idea` passes no `--repo-dir`: it syncs only the idea it has just filed, which carries `type:idea` alone and so is never checked.'
  h="$(sed -n '2,/^# Exit codes:/p' "$REPO_ROOT/product/scripts/sync-board.zsh" | sed 's/^# *//' | tr -s '[:space:]' ' ')"
  contains "$h" '--repo-dir is the local checkout feature-defined.zsh reads, default `.`. It must be a fetched checkout of <owner/name>: the script does not check that it is.'
}

@test "the header of each script states its exits as the docs do (#3621)" {
  grep -qF '#   3 — jq is not on PATH' "$SCRIPT"
  local sync="$REPO_ROOT/product/scripts/sync-board.zsh"
  grep -qF '#   4 — the gh token lacks the `project` scope; stderr names' "$sync"
  grep -qF '#   5 — no open project titled `<name> board` is linked to the repository;' "$sync"
}
