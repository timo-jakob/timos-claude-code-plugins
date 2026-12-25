#!/usr/bin/env zsh
# quality-plugin.zsh — find the installed `quality` plugin, whose scripts a
# resolve-issue run in an adopted repo calls (#3834, child 4 of epic #3830).
#
# Why: `development` never copies a `quality` script (ARCHITECTURE.md, *The
# `quality` plugin*). Installed, each plugin lands in its own versioned cache
# directory, so the run asks Claude Code's own install record where `quality`
# is, exactly as §E4 reads it, and never guesses from the cache: stale version
# directories stay there after an update.
#
# What is read: `${CLAUDE_CONFIG_DIR:-$HOME/.claude}/plugins/installed_plugins.json`,
# the entries keyed `quality@timos-claude-code-plugins`. An entry applies when it
# has no `projectPath` (a user-scope install) or its `projectPath` is the
# project: the main checkout of --repo-dir, never a worktree. A project-scope
# entry wins over a user-scope one. The entry's `installPath` must be a
# directory holding `.claude-plugin/plugin.json`; an entry whose directory is
# gone is no install.
#
# Usage:
#   quality-plugin.zsh path [--repo-dir DIR]
#       Print the installed quality plugin's directory, one line. --repo-dir
#       defaults to the current directory.
#
# Exit codes: 0 found · 1 internal (jq missing, installed_plugins.json not
# JSON or with no plugins object, no git work tree at --repo-dir) · 2 usage ·
# 3 not installed (no install record, no applicable entry, or an entry whose
# directory is gone); stderr names which. Nothing is printed on stdout but on 0.
emulate -L zsh
setopt no_unset pipe_fail

local me="quality-plugin"
local usage="usage: quality-plugin.zsh path [--repo-dir DIR]"
local KEY="quality@timos-claude-code-plugins"

_die() { print -u2 -r -- "$me: $2"; exit "$1" }

(( $# > 0 )) || { print -u2 -r -- "$usage"; exit 2 }
case "$1" in
  path) shift ;;
  -h|--help) print -r -- "$usage"; exit 0 ;;
  *) print -u2 -r -- "$me: unknown subcommand: $1"; print -u2 -r -- "$usage"; exit 2 ;;
esac

local repo_dir="." seen_repo=0
while (( $# > 0 )); do
  case "$1" in
    --repo-dir)
      (( $# >= 2 )) && [[ -n "$2" && "$2" != --* ]] || _die 2 "--repo-dir needs a value"
      (( ! seen_repo )) || _die 2 "--repo-dir given twice"
      repo_dir="$2"; seen_repo=1; shift 2 ;;
    -*) _die 2 "unknown flag: $1" ;;
    *) _die 2 "unexpected argument: $1" ;;
  esac
done
[[ -d "$repo_dir" ]] || _die 2 "--repo-dir is not a directory: $repo_dir"
command -v jq >/dev/null 2>&1 || _die 1 "jq is required"

local common
common="$(git -C "$repo_dir" rev-parse --path-format=absolute --git-common-dir 2>/dev/null)" || \
  _die 1 "no git work tree at $repo_dir"
local project="${${common:h}:A}"

local installed="${CLAUDE_CONFIG_DIR:-$HOME/.claude}/plugins/installed_plugins.json"
[[ -e "$installed" ]] || _die 3 "not installed: no install record at $installed"
[[ -r "$installed" ]] || _die 1 "cannot read $installed"
jq -e '.plugins | type == "object"' "$installed" >/dev/null 2>&1 || _die 1 "$installed has no plugins object"

# One line per entry: scope rank (0 project, 1 user) <TAB> installPath <TAB> projectPath.
# The possibly-empty projectPath is last: `read` folds two adjacent tabs into one.
local rows
rows="$(jq -r --arg k "$KEY" '
  (.plugins[$k] // []) | if type == "array" then .[] else empty end
  | select(type == "object")
  | [ (if (.projectPath // "") == "" then 1 else 0 end),
      ((.installPath // "") | tostring), (.projectPath // "") ] | @tsv' "$installed")" || \
  _die 1 "cannot read the entries of $installed"

local best="" best_rank=9 rank ppath ipath
while IFS=$'\t' read -r rank ipath ppath; do
  [[ -n "$rank" ]] || continue
  # a project entry applies only to this project; paths compare resolved, so a
  # symlinked prefix (/var vs /private/var) still matches
  [[ -z "$ppath" || "${ppath:A}" == "$project" ]] || continue
  (( rank < best_rank )) || continue
  best="$ipath"; best_rank=$rank
done <<< "$rows"

[[ -n "$best" ]] || _die 3 "not installed: no $KEY entry applies to $project"
[[ -f "$best/.claude-plugin/plugin.json" ]] || _die 3 "not installed: the $KEY entry's directory is gone: $best"
print -r -- "${best:A}"
