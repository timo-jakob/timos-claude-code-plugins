#!/usr/bin/env zsh
# The per-user registry of checkouts this Mac maintains on a schedule (#3217):
# ~/.claude/maintenance-schedule/registry.json, a JSON array of
# {"dir", "repo", "added_at"} entries in the order they were added, which is
# the order a wave walks them.
#
# Usage: registry.zsh add <checkout-dir> | remove <checkout-dir> | list
# add and remove are idempotent; stdout is the registry after the action. `add`
# stores one main checkout per owner/name (from its `origin` remote), by its top
# level, only when maintenance/scripts/read-schedule.zsh says `enabled: true`;
# an entry for the same owner/name whose checkout is gone is replaced. `remove`
# drops the entry of that checkout and of its owner/name, so any clone clears it.
#
# Exit codes: 0 done · 1 jq missing, an unreadable registry, a failed write, or
# read-schedule.zsh refusing the declaration (its stderr kept) · 2 usage ·
# 3 add refused: not a git checkout, no owner/name origin, no schedule declared
# (the message offers the short form), or the owner/name already maintained from
# another checkout that still exists (the message names it)

set -uo pipefail

usage() { print -u2 "usage: registry.zsh add <checkout-dir> | remove <checkout-dir> | list"; exit 2; }
die() { print -u2 -r -- "registry.zsh: $1"; exit 1; }
refuse() { print -u2 -r -- "registry.zsh: $1"; exit 3; }

READ_SCHEDULE="${0:A:h}/../../maintenance/scripts/read-schedule.zsh"
state="$HOME/.claude/maintenance-schedule"
file="$state/registry.json"

command -v jq >/dev/null 2>&1 || die "jq not found"
main_top() { git -C "$1" worktree list --porcelain 2>/dev/null | sed -n '1s/^worktree //p'; }
# repo_of <top>: owner/name from its origin remote, a host's URL; refuses otherwise
repo_of() {
  local url
  url="$(git -C "$1" remote get-url origin 2>/dev/null)" || refuse "$1 has no origin remote"
  url="${url%.git}"
  [[ "$url" =~ '^([a-z+]+://[^/]+/|[^@/:]+@[^:/]+:)([A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+)$' ]] ||
    refuse "cannot read owner/name from the origin remote $url"
  print -r -- "${match[2]}"
}

current() {
  if [[ -e "$file" ]]; then
    jq -ce 'if type == "array" then . else error("not an array") end' "$file" 2>/dev/null ||
      die "$file is not a JSON array"
  else
    print -r -- '[]'
  fi
}

save() {
  local tmp
  { mkdir -p -- "$state" && tmp="$(mktemp "$state/.registry.XXXXXX")"; } 2>/dev/null || die "cannot write in $state"
  print -r -- "$1" > "$tmp" && mv -f -- "$tmp" "$file" || { rm -f -- "$tmp"; die "cannot write $file"; }
  print -r -- "$1"
}

case "${1:-}" in
  list)
    (( $# == 1 )) || usage
    current
    ;;
  add)
    (( $# == 2 )) || usage
    top="$(main_top "$2")" || refuse "$2 is not a git checkout"
    top="${top:A}"
    repo="$(repo_of "$top")" || exit $?
    schedule="$(zsh "$READ_SCHEDULE" --repo-dir "$top")" || exit 1
    [[ "$(print -r -- "$schedule" | jq -r .enabled)" == true ]] ||
      refuse "$repo declares no schedule — add the short form \`schedule: true\` to its .maintenance.yml"
    registry="$(current)" || exit 1
    held="$(jq -r --arg r "$repo" '.[] | select(.repo == $r) | .dir' <<<"$registry")"
    if [[ "$held" == "$top" ]]; then
      print -r -- "$registry"
    elif [[ -n "$held" && -d "$held" ]]; then
      refuse "$repo is already maintained from $held — run disable, then enable again"
    else
      save "$(print -r -- "$registry" | jq -c --arg d "$top" --arg r "$repo" \
        --arg t "$(date -u +%Y-%m-%dT%H:%M:%SZ)" 'map(select(.dir != $d and .repo != $r)) + [{dir: $d, repo: $r, added_at: $t}]')"
    fi
    ;;
  remove)
    (( $# == 2 )) || usage
    # a checkout that still exists is matched by its main top level, as `add` stored it
    dir="$(main_top "$2")" || dir="$2"
    repo="$(repo_of "$dir" 2>/dev/null)" || repo=""
    registry="$(current)" || exit 1
    save "$(print -r -- "$registry" | jq -c --arg d "${dir:A}" --arg r "$repo" 'map(select(.dir != $d and .repo != $r))')"
    ;;
  *) usage ;;
esac
