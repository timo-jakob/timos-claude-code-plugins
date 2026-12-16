#!/usr/bin/env zsh
# board-status.zsh — the one rule that derives a board item's Status (#3621).
#
# The board is a view of issue state, never a second source of truth: nobody
# moves a card by hand. ARCHITECTURE.md, *Product board*, states the columns
# and this rule; docs/reference/product-board.md states the same table.
#
# Usage:
#   board-status.zsh < facts.json
#
# stdin holds exactly one JSON object, the issue's facts, every key required:
#   state              "OPEN" or "CLOSED"
#   state_reason       the close reason, e.g. "COMPLETED", "NOT_PLANNED",
#                      "DUPLICATE"; null when there is none
#   labels             array of label names (compared case-insensitively)
#   closing_pr_open    a PR that closes the issue is open
#   closing_pr_merged  a PR that closes the issue has merged
#   sub_issues_total   number of sub-issues
#   sub_issues_closed  number of those that are closed
#   child_pr_open      a sub-issue has an open closing PR
#   story_spec         the body holds a story-spec/v1 block
#   defined            feature-defined.zsh says the Feature is Defined
#
# It prints exactly one status. The first matching rule wins:
#   1. CLOSED as COMPLETED → Done; any other close → archive
#   2. OPEN, at least one sub-issue and all closed, or a merged closing PR
#      → In test
#   3. OPEN, an open closing PR, some sub-issues closed, or a child PR open
#      → In progress
#   4. OPEN, a story-spec/v1 block and no `needs-refinement` label → Ready
#   5. OPEN `type:feature` that is Defined → Defined
#   6. anything else → To analyse
#
# Exit codes:
#   0 — the status was printed
#   2 — usage error: an argument, or stdin that is not exactly one JSON object
#       holding every fact with its type
#   3 — jq is not on PATH

emulate -L zsh
set -uo pipefail

local me="${0:t}"
if (( $# > 0 )); then
  print -r -u2 -- "$me: takes no arguments (the facts come on stdin)"
  print -r -u2 -- "usage: $me < facts.json"
  exit 2
fi
command -v jq >/dev/null 2>&1 || { print -r -u2 -- "$me: jq is not on PATH"; exit 3; }

local facts
facts="$(cat)"
local -i rc=0
local out
out="$(print -r -- "$facts" | jq -rs '
  def bool: type == "boolean";
  def count: type == "number" and . >= 0 and . == floor;
  if length != 1 then error("stdin must hold exactly one JSON object") else .[0] end
  | if type != "object" then error("the facts must be a JSON object") else . end
  | (["state", "state_reason", "labels", "closing_pr_open", "closing_pr_merged", "sub_issues_total",
      "sub_issues_closed", "child_pr_open", "story_spec", "defined"] - keys) as $missing
  | if $missing != [] then error("missing fact: \($missing | join(", "))")
    elif (.state | IN("OPEN", "CLOSED")) | not then error("state must be OPEN or CLOSED")
    elif (.state_reason | type | IN("string", "null")) | not then error("state_reason must be a string or null")
    elif (.labels | type == "array" and all(.[]; type == "string")) | not then error("labels must be an array of strings")
    elif ([.closing_pr_open, .closing_pr_merged, .child_pr_open, .story_spec, .defined] | all(bool)) | not
      then error("closing_pr_open, closing_pr_merged, child_pr_open, story_spec and defined must be booleans")
    elif ([.sub_issues_total, .sub_issues_closed] | all(count)) | not
      then error("sub_issues_total and sub_issues_closed must be non-negative integers")
    elif .sub_issues_closed > .sub_issues_total then error("sub_issues_closed exceeds sub_issues_total")
    else . end
  | (.labels | map(ascii_downcase)) as $l
  | if .state == "CLOSED" then (if .state_reason == "COMPLETED" then "Done" else "archive" end)
    elif (.sub_issues_total >= 1 and .sub_issues_closed == .sub_issues_total) or .closing_pr_merged then "In test"
    elif .closing_pr_open or .sub_issues_closed >= 1 or .child_pr_open then "In progress"
    elif .story_spec and ($l | index("needs-refinement") | not) then "Ready"
    elif ($l | index("type:feature")) and .defined then "Defined"
    else "To analyse" end' 2>&1)" || rc=$?
if (( rc != 0 )); then
  out="${out#jq: }"
  print -r -u2 -- "$me: ${out#error \(at *\): }"
  exit 2
fi
print -r -- "$out"
