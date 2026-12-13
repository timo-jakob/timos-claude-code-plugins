#!/usr/bin/env zsh
# approver-can-judge.zsh — can the Claude Approver judge this repo's PRs (#3660)?
# The one place a flow asks. The rule is ARCHITECTURE.md's, *Primary / auxiliary
# model*: it can when the repo type ships an approve skill, the repo has its
# Approver policy, and the Approver App is registered for the repo's owner and
# installed on the repo. Otherwise every PR needs a human, for one named reason.
#
# CLAUDE_PLUGIN_APPROVER and a recorded `approval:` value decide nothing here.
# An `approval:` line left in .maintenance.yml only adds the notice below.
#
# Usage: approver-can-judge.zsh        (no arguments; run anywhere inside the repo)
#
# Checks run in this order, and the first one that fails decides:
#   1. the repo type (review-dispatch.zsh detect)    else repo-unreadable or
#                                                    repo-type-ambiguous
#   2. that type ships an approve skill              else no-approve-skill
#   3. <repo root>/.claude/approver-policy.md exists,
#      or the type's approve skill ships the policy  else no-policy
#   4. claude-apps-owner.zsh status claude-approver  else app-not-registered,
#                                                    app-key-missing or
#                                                    app-registry-unusable
#   5. mint-approver-token.zsh --check-installed     else app-not-installed
#                                                    or app-lookup-failed
#
# Stdout: `judge=approver`, or `judge=human` then `reason=<slug>`; then, when
# .maintenance.yml carries an `approval:` line, one `notice=<text>` line.
# Only an exact `judge=approver` line means the Approver can judge.
#
# Exit codes:
#   0 — the answer is a decision: judge=approver, or judge=human for
#       no-approve-skill | repo-type-ambiguous | no-policy | app-not-registered |
#       app-not-installed (stderr empty)
#   1 — judge=human because something is broken: repo-unreadable,
#       app-key-missing, app-registry-unusable or app-lookup-failed. The failed
#       probe's diagnostic is relayed on stderr.
#   2 — usage error: an argument was given; no answer on stdout

setopt err_exit nounset pipefail

(( $# == 0 )) || { print -u2 -r -- "usage: ${0:t} (no arguments; run inside the repo)"; exit 2; }

# A git hook exports these, and they would point git at another repository.
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE

# The repo types whose plugin ships skills/approve, and those whose approve skill
# also ships the Approver policy. An installed plugin cannot see its siblings, so
# the two facts are listed here; tests/approver-can-judge.bats holds both lists
# against the plugins' own trees.
approve_skill_types=(claude-plugin go java python swift)
policy_in_skill_types=(claude-plugin)

script_dir="${0:A:h}"
detector="$script_dir/../../skills/resolve-issue/scripts/review-dispatch.zsh"
owner_helper="$script_dir/../../skills/bootstrap/scripts/claude-apps-owner.zsh"
mint="$script_dir/../../skills/maintenance/scripts/mint-approver-token.zsh"
root=""

# answer <judge> [<reason> [<exit code>]]
answer() {
  print -r -- "judge=$1"
  [[ -z "${2:-}" ]] || print -r -- "reason=$2"
  if [[ -n "$root" ]] && grep -q '^approval[[:space:]]*:' "$root/.maintenance.yml" 2>/dev/null; then
    print -r -- "notice=this answer ignores the approval: line in .maintenance.yml"
  fi
  exit "${3:-0}"
}

diag_file=$(mktemp "${TMPDIR:-/tmp}/approver-can-judge.XXXXXX")
trap 'rm -f "$diag_file"' EXIT

# broken <reason>: relay the failed probe's diagnostic, then answer.
broken() {
  cat "$diag_file" >&2
  answer human "$1" 1
}

root=$(git rev-parse --show-toplevel 2>"$diag_file") || broken repo-unreadable

rc=0
report=$(zsh "$detector" detect --repo "$root" 2>"$diag_file") || rc=$?
case $rc in
  0) repo_type=$(jq -r '.repo_type // error("no repo_type")' <<<"$report" 2>"$diag_file") || broken repo-unreadable ;;
  3)
    # No supported type is no approve skill; several are nobody's to pick from.
    [[ "$report" == *'"ambiguous_repo_type"'* ]] && answer human repo-type-ambiguous
    answer human no-approve-skill
    ;;
  *) broken repo-unreadable ;;
esac

(( ${approve_skill_types[(Ie)$repo_type]} )) || answer human no-approve-skill
(( ${policy_in_skill_types[(Ie)$repo_type]} )) || [[ -f "$root/.claude/approver-policy.md" ]] ||
  answer human no-policy

rc=0
report=$(zsh "$owner_helper" status claude-approver 2>"$diag_file") || rc=$?
case $rc in
  0) ;;
  3)
    if grep -q '^approver: key missing' <<<"$report"; then
      {
        print -r -- "The Claude Approver is registered but its Keychain key is missing."
        grep '^fix: ' <<<"$report" || true
      } >"$diag_file"
      broken app-key-missing
    fi
    answer human app-not-registered
    ;;
  *) broken app-registry-unusable ;;
esac

rc=0
zsh "$mint" --check-installed >/dev/null 2>"$diag_file" || rc=$?
case $rc in
  0) answer approver ;;
  3) answer human app-not-installed ;;
  *) broken app-lookup-failed ;;
esac
