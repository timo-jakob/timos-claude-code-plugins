#!/usr/bin/env zsh
# Move a linked docs repository's pin to a version tag (#3357, epic #3198).
#
# A linked docs repository is a submodule marked `reference-docs = true` in
# `.gitmodules` (ARCHITECTURE.md, *Linked reference documents*). The docs gather
# reports one whose pin is behind its remote's newest version tag as a
# `linked_docs_pin` finding (#3356); the `docs-pin-mover` agent runs this script
# once per finding, in its worktree, to move that pin.
#
# Usage:
#   move-docs-pin.zsh --repo-dir <dir> --submodule <path> --to <tag>
#
# It checks the submodule out at the tag's commit, stages the gitlink, commits
# nothing, and prints one JSON object on stdout:
#   submodule        the mount path
#   from_commit      the gitlink HEAD records for the submodule
#   to_commit        the commit the tag points at
#   to_tag           the tag
#   from_block       `read`, `absent` or `unreadable`: the old version's
#                    target-architecture block
#   changes_crossed  the change ids of the new version's block that the old one
#                    does not have, in file order
#
# The target architecture is `docs/architecture/target-architecture.md` of the
# submodule, read from git objects at the old and the new commit. Its block is
# readable when the fenced `json` block after the prose-end sentinel is one JSON
# object whose `schema` is `target-architecture/v1` and whose `changes` is an
# array in which every `id` is a string of the form TC-<yyyy>-<mm>-<n>. An absent
# or unreadable old block counts as no ids, so every change id of the new version
# is listed. No file at the new tag gives []. This is the script's own reading:
# it calls no script outside development-docs/.
#
# A mount that is not initialised is initialised from the URL in `.gitmodules`
# at the recorded pin first, and stays initialised whatever follows. Nothing is
# ever prompted for: no terminal prompt, no askpass helper, ssh in batch mode,
# no stdin.
#
# The script prints ids, tags, commits and paths only, never a word of a linked
# document.
#
#   exit 0 — moved, or already at the tag (nothing staged, changes_crossed [])
#   exit 1 — internal failure: git or jq missing, or a git step that fails after
#            the checks (what the run changed is undone)
#   exit 2 — usage error; a --repo-dir that is not the top of a git work tree,
#            and a --to that is not a valid tag name, included
#   exit 3 — the submodule is not marked `reference-docs`
#   exit 4 — the tag does not exist in the remote
#   exit 5 — the submodule has local changes: uncommitted or untracked files, a
#            staged gitlink, a checkout that is not at the recorded pin, an
#            uninitialised mount that holds files, or no pin committed in HEAD
#            at all
#   exit 6 — the target architecture file at the new tag has no readable block;
#            the pin is not moved
#   exit 7 — the remote cannot be reached, credentials the session lacks
#            included
# A non-zero exit prints nothing on stdout and one reason line on stderr, and
# leaves `git status --porcelain`, the index and, for a mount initialised before
# the call, the submodule's HEAD as they were.

emulate -L zsh
setopt pipefail

readonly ME=move-docs-pin
readonly TA_PATH=docs/architecture/target-architecture.md
readonly PROSE_END='<!-- target-architecture:prose:end -->'

# One reason line on stderr, then the stop's exit code.
stop() {
  print -u2 -r -- "$ME: $2"
  exit "$1"
}

usage() {
  print -u2 -r -- "$ME: ${1:-usage error}; usage: move-docs-pin.zsh --repo-dir <dir> --submodule <path> --to <tag>"
  exit 2
}

local repo="" sub="" tag=""
local -i have_repo=0 have_sub=0 have_tag=0
while (( $# > 0 )); do
  case "$1" in
    --repo-dir)  (( $# >= 2 )) || usage "--repo-dir needs a value"; (( have_repo )) && usage "--repo-dir given twice"
                 repo="$2"; have_repo=1; shift 2 ;;
    --submodule) (( $# >= 2 )) || usage "--submodule needs a value"; (( have_sub )) && usage "--submodule given twice"
                 sub="$2"; have_sub=1; shift 2 ;;
    --to)        (( $# >= 2 )) || usage "--to needs a value"; (( have_tag )) && usage "--to given twice"
                 tag="$2"; have_tag=1; shift 2 ;;
    *) usage "unknown argument: $1" ;;
  esac
done
[[ -n "$repo" ]] || usage "--repo-dir is required"
[[ -n "$sub" ]] || usage "--submodule is required"
[[ -n "$tag" ]] || usage "--to is required"

command -v git >/dev/null 2>&1 || stop 1 "git is not installed"
command -v jq >/dev/null 2>&1 || stop 1 "jq is not installed"

[[ "$tag" != -* ]] && git check-ref-format "refs/tags/$tag" 2>/dev/null ||
  usage "--to is not a valid tag name: $tag"
[[ -d "$repo" ]] || usage "--repo-dir is not a directory: $repo"
repo="${repo:A}"
local top
top="$(git -C "$repo" rev-parse --show-toplevel 2>/dev/null)" || top=""
[[ -n "$top" && "${top:A}" == "$repo" ]] || usage "--repo-dir is not the top of a git work tree: $repo"

while [[ "$sub" == */ && "$sub" != / ]]; do sub="${sub%/}"; done
[[ "$sub" != /* && "$sub" != ../* && "$sub" != .. ]] || usage "--submodule must be a path inside the repository: $sub"

g() { git -C "$repo" "$@"; }
m() { git -C "$repo/$sub" "$@"; }

# --- the marker ----------------------------------------------------------------------

# The submodule's name: the entry of .gitmodules whose path is the mount.
local name="" rec key value entries lf=$'\n'
if [[ -f "$repo/.gitmodules" ]]; then
  entries="$(git config -f "$repo/.gitmodules" -z --get-regexp '^submodule\..*\.path$' 2>/dev/null || true)"
  for rec in "${(@0)entries}"; do
    [[ -n "$rec" && "$rec" == *$lf* ]] || continue
    key="${rec%%$lf*}" value="${rec#*$lf}"
    while [[ "$value" == */ && "$value" != / ]]; do value="${value%/}"; done
    [[ "$value" == "$sub" ]] || continue
    name="${key#submodule.}"; name="${name%.path}"
    break
  done
fi
[[ -n "$name" && "$(git config -f "$repo/.gitmodules" --type=bool --get "submodule.$name.reference-docs" 2>/dev/null)" == true ]] ||
  stop 3 "$sub is not a submodule marked reference-docs = true in .gitmodules"

# --- the recorded pin ----------------------------------------------------------------

local lsline pinned tab=$'\t'
lsline="$(g --literal-pathspecs ls-tree HEAD -- "$sub" 2>/dev/null || true)"
[[ "$lsline" == 160000\ commit\ * ]] || stop 5 "$sub has no pin committed in HEAD"
pinned="${${lsline#160000 commit }%%$tab*}"

# Never prompt: no terminal prompt, no askpass helper, ssh in batch mode, no stdin.
# A caller's own GIT_SSH_COMMAND / GIT_SSH is kept, and core.sshCommand carried.
export GIT_TERMINAL_PROMPT=0 GIT_ASKPASS=false SSH_ASKPASS=false
if [[ -z "${GIT_SSH_COMMAND-}" && -z "${GIT_SSH-}" ]]; then
  local ssh_cmd
  ssh_cmd="$(g config --get core.sshCommand 2>/dev/null || true)"
  export GIT_SSH_COMMAND="${ssh_cmd:-ssh} -o BatchMode=yes"
fi

# --- initialise an empty mount at the recorded pin -----------------------------------

initialised() {
  local t
  t="$(m rev-parse --show-toplevel 2>/dev/null)" || return 1
  [[ -d "$repo/$sub" && "${t:A}" == "${${:-$repo/$sub}:A}" ]]
}

if ! initialised; then
  local modules_dir="" had_modules=0 had_mount=0
  modules_dir="$(g rev-parse --path-format=absolute --git-path "modules/$name" 2>/dev/null || true)"
  [[ -n "$modules_dir" && -e "$modules_dir" ]] && had_modules=1
  [[ -e "$repo/$sub" ]] && had_mount=1
  # Only an empty mount is initialised, so the cleanup below removes nothing
  # but what this run created.
  local -a pre
  pre=( "$repo/$sub"/*(DN) )
  (( ${#pre} == 0 )) || stop 5 "$sub is not initialised but its mount is not empty"
  if ! g submodule --quiet update --init -- "$sub" </dev/null >/dev/null 2>&1; then
    # The mount is left empty, as it was: a partial clone is removed.
    if (( had_mount )); then
      rm -rf -- "$repo/$sub"/*(DN) 2>/dev/null
    else
      rm -rf "$repo/$sub" 2>/dev/null
    fi
    (( had_modules )) || [[ -z "$modules_dir" ]] || rm -rf "$modules_dir" 2>/dev/null
    stop 7 "the remote of $sub cannot be reached, so the submodule cannot be initialised"
  fi
  initialised || stop 1 "$sub is still not initialised after git submodule update --init"
fi

# --- local changes -------------------------------------------------------------------

[[ -z "$(m status --porcelain --untracked-files=all 2>/dev/null)" ]] ||
  stop 5 "$sub has uncommitted or untracked files"
local head
head="$(m rev-parse HEAD 2>/dev/null)" || stop 1 "cannot read the HEAD of $sub"
[[ "$head" == "$pinned" ]] || stop 5 "the checkout of $sub is not at the pin HEAD records"
g --literal-pathspecs diff --cached --quiet -- "$sub" 2>/dev/null ||
  stop 5 "a change to the gitlink of $sub is staged already"

# --- the tag, from the remote --------------------------------------------------------

local refs rc=0 line
refs="$(m ls-remote --tags origin "refs/tags/$tag" </dev/null 2>/dev/null)" || rc=$?
(( rc == 0 )) || stop 7 "the remote of $sub cannot be reached"
local found=0
for line in ${(f)refs}; do
  [[ "${line#*$tab}" == "refs/tags/$tag" ]] && found=1
done
(( found )) || stop 4 "the tag $tag does not exist in the remote of $sub"

m fetch --quiet --no-tags origin "refs/tags/$tag" </dev/null >/dev/null 2>&1 ||
  stop 7 "the tag $tag cannot be fetched from the remote of $sub"
local to
to="$(m rev-parse --verify --quiet 'FETCH_HEAD^{commit}' 2>/dev/null)" ||
  stop 1 "the fetched tag $tag does not name a commit"

# --- the two target-architecture blocks ----------------------------------------------

# The change ids of the block at commit $1, one per line, in file order. Returns
# 3 when the file is absent, 4 when it has no readable block.
block_ids() {
  local commit="$1" text json
  m cat-file -e "$commit:$TA_PATH" 2>/dev/null || return 3
  text="$(m cat-file blob "$commit:$TA_PATH" 2>/dev/null)" || return 4
  # The first fenced `json` block after the first prose-end sentinel line.
  json="$(awk -v s="$PROSE_END" '
    { sub(/\r$/, ""); l = $0; sub(/[ \t]+$/, "", l) }
    !after { if (l == s) after = 1; next }
    !open { t = l; sub(/^[ \t]+/, "", t); if (t == "```json") open = 1; next }
    { t = l; sub(/^[ \t]+/, "", t); if (t == "```") { closed = 1; exit } print }
    END { exit (closed ? 0 : 1) }' <<<"$text")" || return 4
  # "end" closes the list, so a block with no change still prints a line and
  # `jq -e` passes on it.
  jq -e -s -r '
    if length == 1
       and (.[0] | type == "object" and .schema == "target-architecture/v1"
                   and (.changes | type == "array")
                   and all(.changes[]; type == "object" and (.id | type == "string"
                     and test("^TC-[0-9]{4}-(0[1-9]|1[0-2])-[1-9][0-9]*$"))))
    then (.[0].changes[].id, "end") else error("unreadable") end' <<<"$json" 2>/dev/null || return 4
}

local new_out="" old_out="" from_block
local -i nrc=3 orc=0
if [[ "$to" != "$pinned" ]]; then
  nrc=0
  new_out="$(block_ids "$to")" || nrc=$?
  (( nrc == 0 || nrc == 3 )) ||
    stop 6 "$TA_PATH of $sub at $tag has no readable target-architecture/v1 block; the pin is not moved"
fi
old_out="$(block_ids "$pinned")" || orc=$?
case $orc in
  0) from_block=read ;;
  3) from_block=absent ;;
  *) from_block=unreadable ;;
esac

# Already at the tag (nrc stays 3) and no file at the new tag both cross nothing.
local -a new_ids old_ids crossed
crossed=()
if (( nrc == 0 )); then
  new_ids=( ${(f)new_out} ); new_ids=( ${new_ids:#end} )
  old_ids=()
  (( orc == 0 )) && { old_ids=( ${(f)old_out} ); old_ids=( ${old_ids:#end} ); }
  local id
  for id in "${new_ids[@]}"; do
    (( ${old_ids[(Ie)$id]} )) || crossed+=("$id")
  done
fi

# --- the move ------------------------------------------------------------------------

if [[ "$to" != "$pinned" ]]; then
  local index snap
  index="$(g rev-parse --path-format=absolute --git-path index 2>/dev/null)" ||
    stop 1 "cannot locate the git index"
  snap="$(mktemp "${TMPDIR:-/tmp}/$ME.XXXXXX")" || stop 1 "cannot create a scratch file"
  cp -p "$index" "$snap" 2>/dev/null || { rm -f "$snap"; stop 1 "cannot snapshot the git index"; }
  undo() {
    m -c advice.detachedHead=false checkout --quiet --detach "$pinned" >/dev/null 2>&1
    cp -p "$snap" "$index" 2>/dev/null
    rm -f "$snap"
  }
  abort() { undo; stop 1 "$1; nothing was changed"; }
  trap 'undo; exit 130' INT TERM
  m -c advice.detachedHead=false checkout --quiet --detach "$to" >/dev/null 2>&1 ||
    abort "cannot check $sub out at $tag"
  [[ "$(m rev-parse HEAD 2>/dev/null)" == "$to" ]] || abort "the checkout of $sub is not at $tag"
  g --literal-pathspecs add -- "$sub" >/dev/null 2>&1 || abort "cannot stage the gitlink of $sub"
  trap - INT TERM
  rm -f "$snap"
fi

jq -n --arg s "$sub" --arg fc "$pinned" --arg tc "$to" --arg tt "$tag" --arg fb "$from_block" \
  --args '{submodule: $s, from_commit: $fc, to_commit: $tc, to_tag: $tt, from_block: $fb,
           changes_crossed: $ARGS.positional}' "${crossed[@]}"
