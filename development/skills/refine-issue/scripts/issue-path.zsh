#!/usr/bin/env zsh
# Which refinement path does an issue take (#3601)?
#
#   issue-path.zsh --repo <owner/name> --issue <N> [--json]
#
# The contract is ARCHITECTURE.md, *Issue types (#3619)*: a type label names an
# issue's type, and the refinement split (#3199) puts a typed issue on a path
# of its own. This script reads the issue's labels and its native parent's, and
# prints one word:
#
#   feature        the issue carries `type:feature`
#   enabler        the issue carries `type:enabler`
#   bug            the issue carries `type:bug`
#   feature-story  the issue carries no type label of its own, and its native
#                  parent, in the same repository, carries `type:feature`
#   legacy         anything else: an untyped issue, a `type:idea`, or a story
#                  whose parent is no Feature
#
# Its own label decides before its parent's. The contract allows at most one
# type label; should an issue carry more, `type:feature` wins over
# `type:enabler`, which wins over `type:bug`. A parent in another repository is
# not followed: cross-repo Features are not this script's (#3199, Task 7).
#
# With --json it prints one object instead, {"path": <word>, "feature": <N>},
# where `feature` is the Feature issue whose definition the path reads: the
# issue itself for `feature`, its parent for `feature-story`, and null for the
# other three.
#
# Exit codes: 0 classified · 2 usage error · 3 the gh call failed, or its
# answer names no such issue (nothing is classified).

emulate -L zsh
setopt extended_glob
set -uo pipefail

local me="${0:t}"
local gh_bin="${GH_BIN:-gh}"

usage() { print -u2 -r -- "usage: $me --repo <owner/name> --issue <N> [--json]"; exit 2; }

local repo="" issue="" as_json=0
while (( $# > 0 )); do
  case "$1" in
    --repo)  (( $# >= 2 )) || usage; repo="$2"; shift 2 ;;
    --issue) (( $# >= 2 )) || usage; issue="$2"; shift 2 ;;
    --json)  as_json=1; shift ;;
    *) print -u2 -r -- "$me: unknown argument: $1"; usage ;;
  esac
done
[[ "$repo" == [^/]##/[^/]## ]] || { print -u2 -r -- "$me: --repo must be owner/name"; usage; }
[[ "$issue" == <1-> ]] || { print -u2 -r -- "$me: --issue must be a positive issue number"; usage; }
command -v jq >/dev/null 2>&1 || { print -u2 -r -- "$me: jq is not on PATH"; exit 3; }
command -v "$gh_bin" >/dev/null 2>&1 || { print -u2 -r -- "$me: gh is not on PATH: $gh_bin"; exit 3; }

local raw
raw="$("$gh_bin" api graphql \
  -f query='query($owner:String!,$name:String!,$number:Int!){
    repository(owner:$owner,name:$name){
      issue(number:$number){
        number
        labels(first:100){nodes{name}}
        parent{number repository{nameWithOwner} labels(first:100){nodes{name}}}
      }
    }
  }' \
  -f owner="${repo%%/*}" -f name="${repo#*/}" -F number="$issue" 2>/dev/null)" || {
  print -u2 -r -- "$me: gh api graphql failed for $repo#$issue"; exit 3
}

local result
result="$(print -r -- "$raw" | jq -ce --arg repo "$repo" '
  .data.repository.issue
  | if . == null then error("no such issue") else . end
  | ([.labels.nodes[]?.name]) as $own
  | (.parent) as $p
  | (if $p == null then false
     else (($p.repository.nameWithOwner // "" | ascii_downcase) == ($repo | ascii_downcase))
          and ([$p.labels.nodes[]?.name] | index("type:feature") != null) end) as $feature_parent
  | if ($own | index("type:feature")) != null then {path: "feature", feature: .number}
    elif ($own | index("type:enabler")) != null then {path: "enabler", feature: null}
    elif ($own | index("type:bug")) != null then {path: "bug", feature: null}
    elif ($own | index("type:idea")) != null then {path: "legacy", feature: null}
    elif $feature_parent then {path: "feature-story", feature: $p.number}
    else {path: "legacy", feature: null} end' 2>/dev/null)" || {
  print -u2 -r -- "$me: $repo#$issue not found, or the gh answer could not be read"; exit 3
}

if (( as_json )); then
  print -r -- "$result"
else
  print -r -- "$(print -r -- "$result" | jq -r '.path')"
fi
exit 0
