#!/usr/bin/env zsh
# Is a Feature Defined (#3599)?
#
#   feature-defined.zsh --repo-dir <dir> --issue <N> [--ref <ref>]
#
# The contract is ARCHITECTURE.md, *The gate and Defined*: a Feature is Defined
# only when a valid `docs/product/features/<N>/definition.md` whose gate verdict
# is `defined` and whose gate hash matches its content is on the default branch.
# This script is that check. It reads every file at <ref> (default
# `origin/HEAD`, the remote's default branch) with git, never the working tree,
# so a definition only on a branch, or only on disk, is not Defined.
#
# The definition, the charter and the persona registry at <ref> are written to
# a scratch tree and `validate-feature-definition.zsh` (beside this script)
# judges them there. A product document a linked submodule carries is read at
# the commit <ref> pins that submodule to, from the submodule's local checkout;
# a submodule that may hold one and has no local checkout cannot be read, and
# the check cannot complete (exit 3).
#
# The reasons, in the order they are checked — the first that holds is given:
#   missing     no definition at <ref>
#   invalid     the definition fails the validator (its violations on stderr)
#   not-gated   its `gate` is null
#   stale-gate  `gate.sha256` is not `definition-digest.zsh`'s digest of the
#               content: it was edited after the gate ran
#   needs-work  the gate's verdict is `needs-work`
# A stale gate is reported before its verdict, because a verdict judged on
# other content says nothing about this content.
#
# Exit codes:
#   0 Defined      (stdout: {"defined":true,"path":<path>,"sha256":<gate.sha256>})
#   1 not Defined  (stdout: {"defined":false,"reason":<reason>})
#   2 usage error
#   3 a git failure (a ref that does not resolve, a repo-dir that is not a git
#     work tree, a submodule that cannot be read) or a check that cannot
#     complete (jq or a sibling script missing, a validator that cannot
#     complete)

emulate -L zsh
setopt extended_glob
set -uo pipefail

local me="${0:t}"
local here="${0:A:h}"

usage() {
  print -r -- "usage: $me --repo-dir <dir> --issue <N> [--ref <ref>]" >&2
  exit 2
}

local repo="" issue="" ref="origin/HEAD"
while (( $# > 0 )); do
  case "$1" in
    --repo-dir|--issue|--ref)
      (( $# >= 2 )) && [[ -n "$2" ]] || { print -r -- "$me: $1 needs a value" >&2; usage; }
      case "$1" in
        --repo-dir) repo="$2" ;;
        --issue)    issue="$2" ;;
        --ref)      ref="$2" ;;
      esac
      shift 2 ;;
    -h|--help)
      print -r -- "usage: $me --repo-dir <dir> --issue <N> [--ref <ref>]"
      exit 0 ;;
    *) print -r -- "$me: unknown argument: $1" >&2; usage ;;
  esac
done
[[ -n "$repo" ]] || { print -r -- "$me: --repo-dir is required" >&2; usage; }
[[ "$issue" == [1-9][0-9]# ]] || { print -r -- "$me: --issue must be a positive integer" >&2; usage; }
[[ "$ref" != -* ]] || { print -r -- "$me: --ref must not start with -" >&2; usage; }

fail() { print -r -- "$me: $1" >&2; exit 3; }

command -v jq >/dev/null 2>&1 || fail "jq is not on PATH"
command -v git >/dev/null 2>&1 || fail "git is not on PATH"
local validator="$here/validate-feature-definition.zsh" digester="$here/definition-digest.zsh"
[[ -r "$validator" && -r "$digester" ]] || fail "a sibling script is missing in $here"

[[ -d "$repo" ]] || fail "not a directory: $repo"
git -C "$repo" rev-parse --git-dir >/dev/null 2>&1 || fail "not a git repository: $repo"
local commit
commit="$(git -C "$repo" rev-parse --verify --quiet "$ref^{commit}" 2>/dev/null)" \
  || fail "the ref $ref does not resolve to a commit in $repo (for origin/HEAD: git remote set-head origin --auto)"

local rel="docs/product/features/$issue/definition.md"

not_defined() {
  jq -cn --arg r "$1" '{defined: false, reason: $r}'
  exit 1
}

# blob_type <commit> <path> — the object type at <path>, or nothing
blob_type() { git -C "$repo" cat-file -t "$1:$2" 2>/dev/null; }

[[ "$(blob_type "$commit" "$rel")" == blob ]] || not_defined missing

local tmp
tmp="$(mktemp -d "${TMPDIR:-/tmp}/feature-defined.XXXXXX")" || fail "mktemp failed"
trap 'rm -rf -- "$tmp"' EXIT
local tree="$tmp/tree"

# put <commit> <path> <dest> — the blob at <path> into <dest>; a git failure
# stops the check
put() {
  mkdir -p -- "${3:h}" || fail "cannot create ${3:h}"
  git -C "$repo" cat-file blob "$1:$2" > "$3" 2>/dev/null || fail "git cannot read $2 at $ref"
}

put "$commit" "$rel" "$tree/$rel"
# need: the product documents the repo itself does not carry at <ref>
local doc
local -a need=()
for doc in docs/product/charter.md docs/personas.md; do
  if [[ "$(blob_type "$commit" "$doc")" == blob ]]; then put "$commit" "$doc" "$tree/$doc"; else need+=( "$doc" ); fi
done
[[ "$(blob_type "$commit" .gitmodules)" == blob ]] && put "$commit" .gitmodules "$tree/.gitmodules"

# Every submodule <ref> declares, in file order, while a document is still
# needed: that document at the commit <ref> pins the submodule to, read from its
# local checkout. The repo's own file and an earlier submodule's win, as in the
# lookup, so a submodule no needed document can come from is never read. A
# placeholder file keeps every declared directory non-empty, so the lookup takes
# it for initialised and walks on when it holds neither document.
if [[ -f "$tree/.gitmodules" ]]; then
  local -a subs=()
  subs=( "${(@f)$(git config -f "$tree/.gitmodules" --get-regexp '^submodule\..*\.path$' 2>/dev/null \
                  | sed 's/^[^ ]* //')}" )
  local sub pin
  for sub in ${subs:#}; do
    [[ "$sub" != /* && "/$sub/" != */../* ]] || fail "the submodule path $sub in .gitmodules leaves the repo"
    mkdir -p -- "$tree/$sub" || fail "cannot create $tree/$sub"
    : > "$tree/$sub/.feature-defined"
    (( ${#need} > 0 )) || continue
    # a path .gitmodules declares with no submodule at <ref> holds nothing
    pin="$(git -C "$repo" ls-tree "$commit" -- "$sub" 2>/dev/null | awk '$2 == "commit" { print $3 }')"
    [[ -n "$pin" ]] || continue
    # an empty mount has no .git, and git -C would read the superproject instead
    [[ -e "$repo/$sub/.git" ]] && git -C "$repo/$sub" cat-file -e "$pin^{commit}" 2>/dev/null \
      || fail "the submodule $sub has no local checkout holding $pin (run git submodule update --init)"
    for doc in $need; do
      if [[ "$(git -C "$repo/$sub" cat-file -t "$pin:$doc" 2>/dev/null)" == blob ]]; then
        mkdir -p -- "$tree/$sub/${doc:h}" || fail "cannot create $tree/$sub/${doc:h}"
        git -C "$repo/$sub" cat-file blob "$pin:$doc" > "$tree/$sub/$doc" 2>/dev/null \
          || fail "git cannot read $doc in the submodule $sub at $pin"
        need=( ${need:#$doc} )
      fi
    done
  done
fi

# The scratch tree is no git work tree, so the validator takes the current
# directory as the repo; the ceiling keeps git from finding one above it.
local -i rc=0
( cd -- "$tree" && GIT_CEILING_DIRECTORIES="${tmp:A}" zsh "$validator" "$tree/$rel" >/dev/null ) || rc=$?
case $rc in
  0) ;;
  1) not_defined invalid ;;
  *) fail "the validator could not complete (exit $rc)" ;;
esac

local block gate
block="$(awk '
  { line = $0; sub(/\r$/, "", line); sub(/[[:space:]]+$/, "", line); sub(/^[[:space:]]+/, "", line) }
  !after && line == "<!-- feature-definition:prose:end -->" { after = 1; next }
  after && !inside && line == "```json" { inside = 1; next }
  inside && line == "```" { exit }
  inside { print }' "$tree/$rel" | tr -d '\r')"
gate="$(print -r -- "$block" | jq -c '.gate' 2>/dev/null)" || fail "jq cannot read the definition's block"
[[ "$gate" != null ]] || not_defined not-gated

local digest stamped verdict
rc=0
digest="$(zsh "$digester" "$tree/$rel")" || rc=$?
(( rc == 0 )) || fail "definition-digest.zsh failed (exit $rc)"
stamped="$(print -r -- "$gate" | jq -r '.sha256')"
verdict="$(print -r -- "$gate" | jq -r '.verdict')"
[[ "$stamped" == "$digest" ]] || not_defined stale-gate
[[ "$verdict" == defined ]] || not_defined needs-work

jq -cn --arg p "$rel" --arg s "$stamped" '{defined: true, path: $p, sha256: $s}'
exit 0
