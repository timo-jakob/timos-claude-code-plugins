#!/usr/bin/env zsh
# capture-idea.zsh — park an idea as one `type:idea` issue (#3620, epic #3196).
#
# An Idea is a thought, not yet analysed. Filing one asks nothing and judges
# nothing: no interview, no readiness gate, no story-spec/v1 block. The text is
# stored exactly as given and is never validated, so a persona id or a missing
# acceptance criterion in it is filed as it stands.
#
# Usage:
#   capture-idea.zsh [--repo <owner/name>] (--text <text> | --text-file <path>)
#
# --repo defaults to the current repository (`gh repo view`). --text-file reads
# the text from a file, so a caller never has to quote it for a shell; give
# exactly one of --text and --text-file.
#
# The issue it files:
#   title  the text's first sentence: everything up to and including the first
#          `.`, `!` or `?` followed by whitespace or the end of the text, and
#          never past the first line. Longer than 72 characters, it is cut to
#          71 and ends with `…`, 72 in all.
#   body   `## Idea`, a blank line, then the text verbatim.
#   label  `type:idea` and nothing else. The label is created when the repo
#          lacks it, with the colour and description below; an existing one is
#          never recoloured or edited.
#
# The text is data: it reaches `gh` only as one argv element (the title) and on
# stdin (the body), and is never evaluated.
#
# Prints the new issue's URL.
#
# Then it puts the issue on the repository's board (#3621):
# `product/scripts/sync-board.zsh --repo <owner/name> --issue <N>`, or the
# script PRODUCT_SYNC_BOARD names. When the sync exits non-zero — 4 no
# `project` scope, 5 no board, or any other — it prints one warning line on
# stderr, `warning: the board was not synced: <the sync's first stderr line>`,
# and the capture still exits 0: the issue is filed. It passes no --repo-dir:
# the sync reads that checkout only for an open `type:feature`, and an issue
# filed here carries `type:idea` alone, so --repo may name a repository with no
# checkout here.
#
# Exit codes:
#   0 — the issue was filed, whether or not the board was synced
#   2 — usage error: no text, text that is only whitespace, an unreadable
#       --text-file, both or neither of --text and --text-file, an unknown flag;
#       nothing is filed
#   3 — a `gh` call failed (resolving the repo, listing or creating the label,
#       filing the issue); stderr names it

emulate -L zsh
setopt extended_glob
set -uo pipefail

# Count and cut the title in characters, not bytes: a byte cut could split a
# multibyte character. Only a non-UTF-8 locale is overridden.
if [[ "$(locale charmap 2>/dev/null)" != UTF-8 ]]; then
  for loc in C.UTF-8 en_US.UTF-8; do
    if LC_ALL="$loc" locale charmap 2>/dev/null | grep -qx UTF-8; then
      export LC_ALL="$loc"
      break
    fi
  done
fi

# type:idea's colour and description. ARCHITECTURE.md, *Issue types*, states
# them; bootstrap's ensure-type-labels.zsh creates the same label, and
# tests/product-capture-idea.bats keeps this copy equal to that one.
IDEA_LABEL='type:idea'
IDEA_COLOUR='fbca04'
IDEA_DESCRIPTION='A thought, not yet analysed; invisible to the roadmap until promoted'
TITLE_MAX=72

me="${0:t}"

usage() {
  [[ -n "${1:-}" ]] && print -r -u2 -- "$me: $1"
  print -r -u2 -- "usage: $me [--repo <owner/name>] (--text <text> | --text-file <path>)"
  exit 2
}

repo=""
text=""
text_file=""
integer have_text=0 have_file=0
while (( $# > 0 )); do
  case "$1" in
    --repo)
      (( $# >= 2 )) && [[ -n "$2" ]] || usage "--repo needs a value"
      repo="$2"; shift 2 ;;
    --text)
      (( $# >= 2 )) || usage "--text needs a value"
      text="$2"; have_text=1; shift 2 ;;
    --text-file)
      (( $# >= 2 )) && [[ -n "$2" ]] || usage "--text-file needs a value"
      text_file="$2"; have_file=1; shift 2 ;;
    *) usage "unknown argument: $1" ;;
  esac
done

(( have_text + have_file == 1 )) || usage "give exactly one of --text and --text-file"
if (( have_file )); then
  [[ -f "$text_file" && -r "$text_file" ]] || usage "cannot read --text-file: $text_file"
  # $(<file) would drop trailing newlines; read it whole and keep them.
  text="$(cat -- "$text_file"; print -n x)" || usage "cannot read --text-file: $text_file"
  text="${text%x}"
fi
[[ -n "${text//[[:space:]]/}" ]] || usage "the idea's text is empty"

if [[ -n "$repo" ]]; then
  [[ "$repo" == ?*/?* && "$repo" != */*/* && "$repo" != *[[:space:]]* ]] \
    || usage "--repo must be <owner/name>"
else
  if ! repo="$(gh repo view --json nameWithOwner --jq .nameWithOwner 2>&1)" || [[ -z "$repo" ]]; then
    print -r -u2 -- "$me: gh repo view failed (no --repo given): $repo"
    exit 3
  fi
fi

# The title: the first sentence of the text's first non-blank line.
first_line="${text##[[:space:]]#}"
first_line="${first_line%%$'\n'*}"
title="$first_line"
# The first `.`, `!` or `?` followed by whitespace or the end of the line.
integer i n=${#first_line}
for (( i = 1; i <= n; i++ )); do
  case "${first_line[i]}" in
    [.!?])
      if (( i == n )) || [[ "${first_line[i+1]}" == [[:space:]] ]]; then
        title="${first_line[1,i]}"
        break
      fi ;;
  esac
done
title="${title%%[[:space:]]#}"
if (( ${#title} > TITLE_MAX )); then
  title="${title[1,TITLE_MAX-1]}"
  title="${title%%[[:space:]]#}…"
fi

# Create the label only when it is missing; never --force, which would recolour
# an existing one. The list comes first: a caller who may apply labels but not
# create them still files into a repo that already has the label.
if ! labels="$(gh label list --repo "$repo" --limit 1000 --json name --jq '.[].name' 2>&1)"; then
  print -r -u2 -- "$me: gh label list failed for $repo: $labels"
  exit 3
fi
# GitHub label names are case-insensitive: `Type:Idea` already is `type:idea`.
if [[ $'\n'"${labels:l}"$'\n' != *$'\n'"${IDEA_LABEL:l}"$'\n'* ]]; then
  if ! out="$(gh label create "$IDEA_LABEL" --repo "$repo" --color "$IDEA_COLOUR" \
                --description "$IDEA_DESCRIPTION" 2>&1)"; then
    # Created by someone else since the list: it exists, which is the goal.
    if [[ "$out" != *"already exists"* ]]; then
      print -r -u2 -- "$me: gh label create $IDEA_LABEL failed for $repo: $out"
      exit 3
    fi
  fi
fi

if ! url="$(printf '## Idea\n\n%s' "$text" \
              | gh issue create --repo "$repo" --title="$title" --body-file - \
                  --label "$IDEA_LABEL" 2>&1)"; then
  print -r -u2 -- "$me: gh issue create failed for $repo: $url"
  exit 3
fi
url="${url##*$'\n'}"
print -r -- "$url"

# The board: a failed sync is one warning, never a failed capture.
sync="${PRODUCT_SYNC_BOARD:-${0:A:h}/../../../scripts/sync-board.zsh}"
if [[ "$url" != */issues/[1-9][0-9]# ]]; then
  print -r -u2 -- "warning: the board was not synced: no issue number in the URL $url"
else
  integer sync_rc=0
  sync_err="$(zsh "$sync" --repo "$repo" --issue "${url##*/}" 2>&1 >/dev/null)" || sync_rc=$?
  (( sync_rc == 0 )) || print -r -u2 -- "warning: the board was not synced: ${${sync_err%%$'\n'*}:-sync-board.zsh exited $sync_rc}"
fi
exit 0
