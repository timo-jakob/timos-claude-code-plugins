#!/usr/bin/env zsh
# approver-result.zsh — states an Approver's result for a script to read (#3668).
# There are two: approved, or needs a human with the reason (ARCHITECTURE.md,
# *Changes that always need a human*). No approve skill ends with this form yet:
# the later slices of #3651 move them over.
#
# Usage: approver-result.zsh --verdict <verdict> [--check <file>] [--reason <text>]
#   --verdict  the verdict the Approver posted, or `none` when the run posted nothing
#   --check    the document always-human/check.zsh printed for this PR. The caller
#              passes it only when its "head" is the head the verdict was posted on
#   --reason   why the verdict is not APPROVE, or why the run posted nothing
#
# Approved is APPROVE on a PR the check found clear. Everything else needs a human:
# any other verdict, no verdict, a hit, a check that cannot judge, and an APPROVE
# whose check is missing or not readable.
#
# Stdout: one JSON document, and only an exact "result": "approved" is an approval
#   { "schema": "approver-result/v1", "result": "approved", "reason": null }
#   { "schema": "approver-result/v1", "result": "needs-human", "reason": "<why>" }
#
# Exit codes:
#   0 — the result is on stdout, either one
#   1 — jq is missing or failed; no result on stdout
#   2 — usage error; no result on stdout

setopt err_exit nounset pipefail

usage() {
  print -u2 -- "usage: approver-result.zsh --verdict <verdict|none> [--check <file>] [--reason <text>]"
  exit 2
}

verdict="" check="" reason=""
while (( $# )); do
  (( $# >= 2 )) || usage
  [[ -n "$2" ]] || usage
  case "$1" in
    --verdict) verdict="$2" ;;
    --check) check="$2" ;;
    --reason) reason="$2" ;;
    *) usage ;;
  esac
  shift 2
done
[[ -n "$verdict" ]] || usage

why=()
case "$verdict" in
  APPROVE) ;;
  none) why+=("${reason:-the Approver posted no verdict}") ;;
  *) why+=("the Approver's verdict is $verdict${reason:+: $reason}") ;;
esac

# The check's own words: clear, the entries it hit, or why it cannot judge.
if [[ -n "$check" ]]; then
  found=$(jq -ers 'if length == 1 then .[0] else error("one document") end
    | if .schema != "always-human-check/v1" then error("schema")
      elif .result == "clear" and .hits == [] and .reasons == []
        and (.head | type == "string" and test("^[0-9a-f]{40,64}$")) then "clear"
      elif .result == "hit" and (.hits | length > 0) then
        "the PR touches changes that always need a human: " + ([.hits[].entry] | unique | join(", "))
      elif .result == "cannot-judge" and (.reasons | length > 0) then
        "the list of changes that always need a human cannot be judged: " + (.reasons | join("; "))
      else error("result") end' "$check" 2>/dev/null) ||
    found="the check for changes that always need a human is not readable"
  [[ "$found" == clear ]] || why+=("$found")
elif [[ "$verdict" == APPROVE ]]; then
  why+=("the PR was not checked for changes that always need a human")
fi

jq -cn '{schema: "approver-result/v1"} + if $ARGS.positional == [] then {result: "approved", reason: null}
  else {result: "needs-human", reason: ($ARGS.positional | join("; "))} end' --args -- "${why[@]}" || exit 1
