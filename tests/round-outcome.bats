#!/usr/bin/env bats
#
# round-outcome.zsh (#3443, epic #3441) — the write/validate door for a round
# subagent's round-outcome/v1 document. Two halves:
#
#   - a write -> validate round-trip for a document under each status, with
#     and without open decisions and notices;
#   - one case per validator rejection, each asserting exit 3, exactly one
#     `round-outcome:` stderr line naming the violation, and no file written.
#
# Every fixture is the valid document below broken by ONE jq edit, so each
# rejection case differs from a passing round-trip by exactly the rule under
# test, and reverting that rule's check in the validator reds the case.

bats_require_minimum_version 1.5.0

load assertions

setup() {
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  S="$REPO_ROOT/development/skills/resolve-issue/scripts/round-outcome.zsh"
  WD="$BATS_TEST_TMPDIR/work"
  mkdir -p "$WD"
  # The script resolves paths with :A, so compare against the resolved form
  # (macOS puts TMPDIR under a /var -> /private/var symlink).
  WD_REAL="$(cd "$WD" && pwd -P)"
}

# --- the valid fixture ------------------------------------------------------

# A fix step that wrote its verdict and parked one decision for a human.
outcome_ok() {
  jq -n --arg wd "$WD" '{
    schema: "round-outcome/v1", round: 2, kind: "fix", status: "verdict_written",
    verdict_file: ($wd + "/verdict-2-fix.json"),
    open_decisions: [{
      id: "d-1",
      question: "Should the retired --legacy-sink flag keep a deprecation warning for one release?",
      options: ["keep the warning for one release", "remove the flag now"],
      recommendation: "keep the warning for one release",
      blocks: "the CHANGELOG line for --legacy-sink" }],
    notices: [] }'
}

# --- drivers ----------------------------------------------------------------

write_outcome() {
  run --separate-stderr zsh "$S" write --work-dir "$WD" <<<"$1"
}

# Assert a contract rejection: exit 3, one `round-outcome:` stderr line naming
# $1, nothing on stdout, and no outcome file left in the work-dir.
rejected() {
  [ "$status" -eq 3 ]
  [ -z "$output" ]
  [ "$(printf '%s\n' "$stderr" | wc -l | tr -d ' ')" -eq 1 ]
  starts_with "$stderr" "round-outcome: "
  contains "$stderr" "$1"
  [ -z "$(find "$WD" -name 'outcome-*' -print)" ]
}

# round_trip <json> <expected file name>
round_trip() {
  write_outcome "$1"
  [ "$status" -eq 0 ]
  [ "$output" = "$WD_REAL/$2" ]
  [ -f "$WD/$2" ]
  run --separate-stderr zsh "$S" validate --file "$WD/$2"
  [ "$status" -eq 0 ]
  [ "$(jq -S . <<<"$output")" = "$(jq -S . <<<"$1")" ]
}

# --- round-trips ------------------------------------------------------------

@test "a valid document is written to outcome-<N>-<kind>.json and validates" {
  round_trip "$(outcome_ok)" outcome-2-fix.json
}

@test "a no_verdict document with a null verdict_file is valid" {
  round_trip "$(outcome_ok | jq '.kind = "decide" | .round = 4 | .status = "no_verdict" | .verdict_file = null')" \
    outcome-4-decide.json
}

@test "a panel document carrying a notice and no open decision is valid" {
  round_trip "$(outcome_ok | jq --arg wd "$WD" '.kind = "panel" | .verdict_file = ($wd + "/verdict-2-panel.json")
    | .open_decisions = [] | .notices = ["fallback engaged: development-go:review is NOT APPLICABLE, development-claude-plugin:review reviews this round"]')" \
    outcome-2-panel.json
}

@test "write overwrites an earlier outcome file atomically, leaving no temp file" {
  write_outcome "$(outcome_ok | jq '.open_decisions = []')"
  [ "$status" -eq 0 ]
  write_outcome "$(outcome_ok)"
  [ "$status" -eq 0 ]
  [ "$(jq '.open_decisions | length' "$WD/outcome-2-fix.json")" -eq 1 ]
  [ -z "$(find "$WD" -name '.outcome-*' -print)" ]
}

# --- required keys and closed lists ------------------------------------------

@test "rejects a missing required field" {
  write_outcome "$(outcome_ok | jq 'del(.notices)')"
  rejected "missing key: notices"
}

@test "rejects an omitted verdict_file as missing, even under no_verdict" {
  write_outcome "$(outcome_ok | jq '.status = "no_verdict" | del(.verdict_file)')"
  rejected "missing key: verdict_file"
}

@test "rejects an unlisted key" {
  write_outcome "$(outcome_ok | jq '.outcome = "ok"')"
  rejected "unlisted key: outcome"
}

@test "rejects an unknown schema" {
  write_outcome "$(outcome_ok | jq '.schema = "round-verdict/v1"')"
  rejected "schema is not round-outcome/v1"
}

@test "rejects a round that is not a positive integer" {
  write_outcome "$(outcome_ok | jq '.round = 0')"
  rejected "round is not an integer >= 1"
  write_outcome "$(outcome_ok | jq '.round = 2.0')"
  rejected "round is not an integer >= 1"
}

@test "rejects a kind outside the list" {
  write_outcome "$(outcome_ok | jq '.kind = "judge"')"
  rejected "kind is not one of panel, fix, decide, risk"
}

@test "rejects a status outside the list" {
  write_outcome "$(outcome_ok | jq '.status = "awaiting_human"')"
  rejected "status is not one of verdict_written, no_verdict"
}

# --- verdict_file fits the status ---------------------------------------------

@test "rejects a verdict_file path under no_verdict" {
  write_outcome "$(outcome_ok | jq '.status = "no_verdict"')"
  rejected "verdict_file is not null under status no_verdict"
}

@test "rejects a null verdict_file under verdict_written" {
  write_outcome "$(outcome_ok | jq '.verdict_file = null')"
  rejected "verdict_file is not an absolute path under status verdict_written"
}

@test "rejects a relative verdict_file under verdict_written" {
  write_outcome "$(outcome_ok | jq '.verdict_file = "verdict-2-fix.json"')"
  rejected "verdict_file is not an absolute path under status verdict_written"
}

@test "rejects a verdict_file whose N is not the round" {
  write_outcome "$(outcome_ok | jq --arg wd "$WD" '.verdict_file = ($wd + "/verdict-3-fix.json")')"
  rejected "verdict_file is not named verdict-2-fix.json"
}

@test "rejects a verdict_file whose kind is not the document's" {
  write_outcome "$(outcome_ok | jq --arg wd "$WD" '.verdict_file = ($wd + "/verdict-2-panel.json")')"
  rejected "verdict_file is not named verdict-2-fix.json"
}

@test "rejects a verdict_file outside the work-dir" {
  write_outcome "$(outcome_ok | jq --arg wd "$WD" '.verdict_file = ($wd + "/../verdict-2-fix.json")')"
  rejected "verdict_file is not in the work-dir"
}

@test "never opens the verdict file: a verdict_file that does not exist is valid" {
  [ ! -e "$WD/verdict-2-fix.json" ]
  write_outcome "$(outcome_ok)"
  [ "$status" -eq 0 ]
}

# --- open decisions -----------------------------------------------------------

@test "rejects open_decisions that is not an array" {
  write_outcome "$(outcome_ok | jq '.open_decisions = {}')"
  rejected "open_decisions is not an array"
}

@test "rejects an open decision with a missing field" {
  write_outcome "$(outcome_ok | jq 'del(.open_decisions[0].blocks)')"
  rejected "open_decisions[0]: missing key: blocks"
}

@test "rejects an open decision with an unlisted field" {
  write_outcome "$(outcome_ok | jq '.open_decisions[0].answer = "remove the flag now"')"
  rejected "open_decisions[0]: unlisted key: answer"
}

@test "rejects an open decision with a blank question" {
  write_outcome "$(outcome_ok | jq '.open_decisions[0].question = "  "')"
  rejected "open_decisions[0]: question is not a non-blank string"
}

@test "rejects an open decision with a blank id" {
  write_outcome "$(outcome_ok | jq '.open_decisions[0].id = ""')"
  rejected "open_decisions[0]: id is not a non-blank string"
}

@test "rejects an open decision with a blank blocks" {
  write_outcome "$(outcome_ok | jq '.open_decisions[0].blocks = ""')"
  rejected "open_decisions[0]: blocks is not a non-blank string"
}

@test "rejects an open decision with fewer than two options" {
  write_outcome "$(outcome_ok | jq '.open_decisions[0].options = ["keep the warning for one release"]')"
  rejected "open_decisions[0]: options is not an array of two or more non-blank strings"
}

@test "rejects an open decision with a blank option" {
  write_outcome "$(outcome_ok | jq '.open_decisions[0].options[1] = ""')"
  rejected "open_decisions[0]: options is not an array of two or more non-blank strings"
}

@test "rejects an open decision whose recommendation is not an option" {
  write_outcome "$(outcome_ok | jq '.open_decisions[0].recommendation = "deprecate it in the README"')"
  rejected "open_decisions[0]: recommendation is not one of the options"
}

@test "rejects an open decision id used twice" {
  write_outcome "$(outcome_ok | jq '.open_decisions += [.open_decisions[0] | .question = "And the man page?"]')"
  rejected "open_decisions: id used twice: d-1"
}

@test "names the failing entry's index" {
  write_outcome "$(outcome_ok | jq '.open_decisions += [.open_decisions[0] | .id = "d-2" | .recommendation = "neither"]')"
  rejected "open_decisions[1]: recommendation is not one of the options"
}

# --- notices ------------------------------------------------------------------

@test "rejects notices that is not an array" {
  write_outcome "$(outcome_ok | jq '.notices = "fallback engaged"')"
  rejected "notices is not an array"
}

@test "rejects a notice that is not a string" {
  write_outcome "$(outcome_ok | jq '.notices = [42]')"
  rejected "notices is not an array of one-line non-blank strings"
}

@test "rejects a notice spanning two lines" {
  write_outcome "$(outcome_ok | jq '.notices = ["fallback engaged\nsecond line"]')"
  rejected "notices is not an array of one-line non-blank strings"
}

@test "rejects a blank notice" {
  write_outcome "$(outcome_ok | jq '.notices = [" "]')"
  rejected "notices is not an array of one-line non-blank strings"
}

# --- input shape --------------------------------------------------------------

@test "rejects input that is not JSON" {
  write_outcome 'not json'
  rejected "input is not exactly one valid JSON document"
}

@test "rejects a stream of two documents" {
  write_outcome "$(outcome_ok)$(outcome_ok)"
  rejected "input is not exactly one valid JSON document"
}

@test "rejects a document that is not an object" {
  write_outcome '[]'
  rejected "not a JSON object"
}

# --- validate -----------------------------------------------------------------

@test "validate rejects a missing file" {
  run --separate-stderr zsh "$S" validate --file "$WD/outcome-2-fix.json"
  [ "$status" -eq 3 ]
  starts_with "$stderr" "round-outcome: file missing or unreadable"
}

@test "validate rejects a file named for another round or kind" {
  outcome_ok > "$WD/outcome-3-fix.json"
  run --separate-stderr zsh "$S" validate --file "$WD/outcome-3-fix.json"
  [ "$status" -eq 3 ]
  [ -z "$output" ]
  [ "$stderr" = "round-outcome: file name outcome-3-fix.json does not match its round and kind (expected outcome-2-fix.json)" ]
}

@test "validate rejects an invalid document with one reason" {
  outcome_ok | jq '.status = "done"' > "$WD/outcome-2-fix.json"
  run --separate-stderr zsh "$S" validate --file "$WD/outcome-2-fix.json"
  [ "$status" -eq 3 ]
  [ -z "$output" ]
  [ "$stderr" = "round-outcome: status is not one of verdict_written, no_verdict" ]
}

# --- usage --------------------------------------------------------------------

@test "usage: no subcommand, an unknown subcommand or an unknown flag exits 2; --help exits 0" {
  run --separate-stderr zsh "$S" --help
  [ "$status" -eq 0 ]
  starts_with "$stderr" "usage: round-outcome.zsh write --work-dir DIR"
  run --separate-stderr zsh "$S"
  [ "$status" -eq 2 ]
  run --separate-stderr zsh "$S" read --file "$WD/x.json"
  [ "$status" -eq 2 ]
  run --separate-stderr zsh "$S" write --work-dir "$WD" --force
  [ "$status" -eq 2 ]
}

@test "usage: write needs an existing --work-dir and no --file; validate needs --file" {
  run --separate-stderr zsh "$S" write --work-dir "$WD/absent"
  [ "$status" -eq 2 ]
  run --separate-stderr zsh "$S" write --work-dir "$WD" --file "$WD/x.json"
  [ "$status" -eq 2 ]
  run --separate-stderr zsh "$S" validate --work-dir "$WD"
  [ "$status" -eq 2 ]
  run --separate-stderr zsh "$S" validate --file
  [ "$status" -eq 2 ]
}

@test "a missing jq is an internal failure, exit 1" {
  run --separate-stderr env PATH="/nonexistent" "$(command -v zsh)" "$S" validate --file "$WD/x.json"
  [ "$status" -eq 1 ]
  contains "$stderr" "jq not found on PATH"
}
