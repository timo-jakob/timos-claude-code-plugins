#!/usr/bin/env zsh
# ensure-type-labels.zsh — give a repo the four filed issue types as labels
# (#3619, epic #3196).
#
# Every issue a person files carries at most one type label, applied by the
# issue form it was filed through (ARCHITECTURE.md, *Issue types*). This script
# creates each type label the repo is missing, with its fixed colour and
# description:
#
#   type:feature  a2eeef  Something a user can see or do
#   type:enabler  5319e7  Work no user sees that keeps the product on its target architecture
#   type:bug      d73a4a  It does not do what was specified
#   type:idea     fbca04  A thought, not yet analysed; invisible to the roadmap until promoted
#
# It only ever creates. A label that already exists, under any letter case, is
# left exactly as it is: never recoloured, renamed or deleted. GitHub's default
# `bug` and `enhancement` labels are not type labels and are never touched.
#
# Usage:
#   ensure-type-labels.zsh --repo <owner/name>
#
# Prints one line per type label: `created <label>` or `present <label>`.
#
# Exit codes:
#   0 — every type label exists (created now or already present)
#   2 — usage error
#   3 — a `gh` call failed (listing the labels, or creating one); stderr names it

set -euo pipefail

usage() {
  print -u2 "usage: ensure-type-labels.zsh --repo <owner/name>"
  exit 2
}

repo=""
while (( $# > 0 )); do
  case "$1" in
    --repo) (( $# > 1 )) || usage; repo="$2"; shift 2 ;;
    *) usage ;;
  esac
done
[[ "$repo" == ?*/?* && "$repo" != */*/* && "$repo" != *[[:space:]]* ]] || usage

# name|colour|description — the one statement of the four labels.
typeset -a TYPE_LABELS=(
  'type:feature|a2eeef|Something a user can see or do'
  'type:enabler|5319e7|Work no user sees that keeps the product on its target architecture'
  'type:bug|d73a4a|It does not do what was specified'
  'type:idea|fbca04|A thought, not yet analysed; invisible to the roadmap until promoted'
)

if ! existing="$(gh label list --repo "$repo" --limit 1000 --json name --jq '.[].name' 2>&1)"; then
  print -u2 "ensure-type-labels: gh label list failed for $repo: $existing"
  exit 3
fi

# GitHub label names are case-insensitive: `Type:Bug` already is `type:bug`.
typeset -A have
for name in ${(f)existing}; do
  have[${name:l}]=1
done

for entry in "${TYPE_LABELS[@]}"; do
  name="${entry%%|*}"
  rest="${entry#*|}"
  colour="${rest%%|*}"
  desc="${rest#*|}"
  if (( ${+have[${name:l}]} )); then
    print "present $name"
    continue
  fi
  if ! out="$(gh label create "$name" --repo "$repo" --color "$colour" --description "$desc" 2>&1)"; then
    # Created by someone else since the list: it exists, which is the goal.
    if [[ "$out" == *"already exists"* ]]; then
      print "present $name"
      continue
    fi
    print -u2 "ensure-type-labels: gh label create $name failed for $repo: $out"
    exit 3
  fi
  print "created $name"
done
