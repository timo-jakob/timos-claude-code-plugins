#!/usr/bin/env zsh
# plugin-sync-check.zsh — the planned stop for a plugin update between an epic's
# leaves (#3548).
#
# Why: an epic whose acceptance depends on the plugin's own behaviour cannot be
# accepted while the installed plugin is older than the merged code, and a
# session cannot update its plugins mid-run: the plugin cache path is
# versioned, and the old directory goes away. So a leaf or an epic labelled
# `needs-plugin-sync` declares a point where the Epic flow checks the installed
# versions against origin/main and, when one is behind, stops between leaves
# with the update steps. Without the label nothing is checked.
#
# What is compared: every entry of `${CLAUDE_CONFIG_DIR:-$HOME/.claude}/plugins/
# installed_plugins.json` keyed `<plugin>@<marketplace>`, where <marketplace>
# is the `name` of this repo's `.claude-plugin/marketplace.json` on origin/main
# and <plugin> is one of its plugins, against `<source>/.claude-plugin/
# plugin.json`'s `version` on origin/main after a fetch. An entry applies when
# it has no `projectPath` (a user-wide install) or its `projectPath` is the
# project dir (default: the repo's main checkout, never a worktree). A plugin is
# behind only when installed < merged by numeric X.Y.Z comparison; an equal or
# newer install is current, and a marketplace plugin with no installed entry is
# ignored, as is an installed plugin the marketplace no longer lists or lists
# with a source that is not a path in this repo.
#
# Usage:
#   plugin-sync-check.zsh check  --repo-dir DIR [--project-dir DIR]
#       Fetch origin main and compare. Prints {marketplace, compared, behind},
#       each item {plugin, scope, installed, merged}. Exit 0 when nothing is
#       behind, 10 when at least one entry is.
#   plugin-sync-check.zsh render --check FILE --invocation TEXT
#       Print the stop text for check's document in FILE: the line
#       `plugin sync needed: <plugin> <installed> → <merged>, …`, then the
#       update steps in order — `claude plugin marketplace update <marketplace>`;
#       `claude plugin update <plugin>@<marketplace> --scope <scope>` for each
#       behind entry; restart the Claude Code session; TEXT, the run's own
#       invocation, verbatim. Exit 3 when the document lists nothing behind.
#   plugin-sync-check.zsh gate   --repo OWNER/NAME --issue N --repo-dir DIR
#                                --invocation TEXT [--project-dir DIR]
#       Read issue N's labels. Without `needs-plugin-sync`, check nothing and
#       print {labelled:false, checked:false, behind:[], reason:null}, exit 0.
#       With it, run check: nothing behind prints {labelled:true, checked:true,
#       behind:[], reason:null}, exit 0; something behind prints the same with
#       `behind` and `reason`, render's text, exit 10.
#
# Exit codes: 0 go on · 1 internal (jq missing, the fetch failed, a manifest or
# installed_plugins.json unreadable, a version that is not X.Y.Z, gh failed) ·
# 2 usage · 3 render: nothing behind · 10 a plugin is behind: stop
emulate -L zsh
setopt err_return no_unset pipe_fail

local usage="usage: plugin-sync-check.zsh check|render|gate [flags] (see the header)"
local LABEL="needs-plugin-sync"

_die() { print -u2 -- "plugin-sync-check: $2"; exit "$1" }
_need_val() { [[ $2 -ge 2 && -n "$3" ]] || _die 2 "$1 needs a value" }

(( $# > 0 )) || { print -u2 -- "$usage"; exit 2 }
local cmd="$1"; shift
case "$cmd" in
  check|render|gate) ;;
  -h|--help) print -r -- "$usage"; exit 0 ;;
  *) print -u2 -- "plugin-sync-check: unknown subcommand: $cmd"; print -u2 -- "$usage"; exit 2 ;;
esac

local repo_dir="" project_dir="" check_file="" invocation="" repo="" issue=""
_only() { [[ " $2 " == *" $cmd "* ]] || _die 2 "$1 is not a flag of $cmd" }
while (( $# > 0 )); do
  case "$1" in
  --repo-dir) _only "$1" "check gate"; _need_val "$1" $# "${2:-}"; repo_dir="$2"; shift 2 ;;
  --project-dir) _only "$1" "check gate"; _need_val "$1" $# "${2:-}"; project_dir="$2"; shift 2 ;;
  --check) _only "$1" "render"; _need_val "$1" $# "${2:-}"; check_file="$2"; shift 2 ;;
  --invocation) _only "$1" "render gate"; _need_val "$1" $# "${2:-}"; invocation="$2"; shift 2 ;;
  --repo) _only "$1" "gate"; _need_val "$1" $# "${2:-}"; repo="$2"; shift 2 ;;
  --issue) _only "$1" "gate"; _need_val "$1" $# "${2:-}"; issue="$2"; shift 2 ;;
  -*) _die 2 "unknown flag: $1" ;;
  *) _die 2 "unexpected argument: $1" ;;
  esac
done

case "$cmd" in
check) [[ -n "$repo_dir" ]] || _die 2 "check needs --repo-dir" ;;
render) [[ -n "$check_file" && -n "$invocation" ]] || _die 2 "render needs --check and --invocation" ;;
gate)
  [[ -n "$repo" && -n "$issue" && -n "$repo_dir" && -n "$invocation" ]] || \
    _die 2 "gate needs --repo, --issue, --repo-dir and --invocation"
  [[ "$issue" == <-> && "$issue" != 0* ]] || _die 2 "--issue must be an issue number (got: $issue)" ;;
esac
[[ -z "$repo_dir" || -d "$repo_dir" ]] || _die 2 "--repo-dir is not a directory: $repo_dir"
command -v jq >/dev/null 2>&1 || _die 1 "jq is required"

# 0 when $1 is X.Y.Z, plain non-negative integers.
_semver() { [[ "$1" =~ '^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$' ]] }

# 0 when version $1 < version $2, compared numerically part by part.
_older() {
  local -a a b
  a=("${(@s:.:)1}"); b=("${(@s:.:)2}")
  local i
  for i in 1 2 3; do
    (( a[i] < b[i] )) && return 0
    (( a[i] > b[i] )) && return 1
  done
  return 1
}

# Print check's document on stdout; return 0 (nothing behind) or 10.
_check() {
  git -C "$repo_dir" fetch -q origin main 2>/dev/null || _die 1 "git fetch origin main failed in $repo_dir"
  local ref="origin/main" mkt_json
  mkt_json="$(git -C "$repo_dir" show "$ref:.claude-plugin/marketplace.json" 2>/dev/null)" || \
    _die 1 "cannot read .claude-plugin/marketplace.json on $ref"
  local mkt
  mkt="$(print -r -- "$mkt_json" | jq -er '.name | strings')" || _die 1 "marketplace.json on $ref has no name"

  if [[ -z "$project_dir" ]]; then
    local common
    common="$(git -C "$repo_dir" rev-parse --path-format=absolute --git-common-dir 2>/dev/null)" || \
      _die 1 "cannot find the main checkout of $repo_dir"
    project_dir="${common:h}"
  fi
  project_dir="${project_dir:A}"

  local installed="${CLAUDE_CONFIG_DIR:-$HOME/.claude}/plugins/installed_plugins.json"
  [[ -r "$installed" ]] || _die 1 "cannot read $installed"
  jq -e '.plugins | type == "object"' "$installed" >/dev/null 2>&1 || _die 1 "$installed has no plugins object"

  # One line per applicable installed entry of a marketplace plugin:
  # plugin <TAB> source <TAB> scope <TAB> installed version <TAB> projectPath.
  local rows
  rows="$(jq -r --arg m "$mkt" --argjson mk "$mkt_json" '
    ($mk.plugins // []
      | map(select((.name | type) == "string" and (.source | type) == "string"))
      | map({key: .name, value: (.source | sub("^\\./"; ""))}) | from_entries) as $src
    | .plugins | to_entries[]
    | select(.key | endswith("@" + $m))
    | (.key | sub("@[^@]*$"; "")) as $name
    | select($src[$name] != null)
    | .value[]
    | [$name, $src[$name], (.scope // "user"), ((.version // "") | tostring), (.projectPath // "")] | @tsv' "$installed")" || \
    _die 1 "cannot read the entries of $installed"

  local -a compared=()
  local behind=0 name src scope have ppath merged pj
  while IFS=$'\t' read -r name src scope have ppath; do
    [[ -n "$name" ]] || continue
    # An entry with a projectPath applies only to the project dir; paths are
    # compared resolved, so a symlinked prefix (/var vs /private/var) matches.
    [[ -z "$ppath" || "${ppath:A}" == "$project_dir" ]] || continue
    pj="$(git -C "$repo_dir" show "$ref:$src/.claude-plugin/plugin.json" 2>/dev/null)" || \
      _die 1 "cannot read $src/.claude-plugin/plugin.json on $ref"
    merged="$(print -r -- "$pj" | jq -r '.version // ""')"
    _semver "$have" || _die 1 "$name@$mkt ($scope): installed version is not X.Y.Z: '$have'"
    _semver "$merged" || _die 1 "$name: merged version on $ref is not X.Y.Z: '$merged'"
    local is_behind=false
    if _older "$have" "$merged"; then is_behind=true; behind=1; fi
    compared+=("$(jq -cn --arg n "$name" --arg s "$scope" --arg i "$have" --arg m "$merged" \
      --argjson b "$is_behind" '{plugin: $n, scope: $s, installed: $i, merged: $m, behind: $b}')")
  done <<< "$rows"

  print -rl -- "${compared[@]}" | jq -cs --arg m "$mkt" '{
    marketplace: $m,
    compared: map(del(.behind)),
    behind: map(select(.behind) | del(.behind))}'
  (( behind )) && return 10
  return 0
}

# Print the stop text for check's document $1 (a JSON string).
_render() {
  print -r -- "$1" | jq -er --arg inv "$invocation" '
    .marketplace as $m
    | if (.behind | length) == 0 then error("nothing behind") else . end
    | "plugin sync needed: " + (.behind | map("\(.plugin) \(.installed) → \(.merged)") | join(", "))
      + "\n\nUpdate the installed plugins, then re-run:\n\n"
      + "1. `claude plugin marketplace update \($m)`\n"
      + "2. Once for each plugin that is behind:\n"
      + (.behind | map("   - `claude plugin update \(.plugin)@\($m) --scope \(.scope)`") | join("\n")) + "\n"
      + "3. Restart the Claude Code session: the running session still points at the old plugin cache path.\n"
      + "4. `\($inv)`"' 2>/dev/null
}

case "$cmd" in
check)
  local rc=0
  _check || rc=$?
  exit $rc ;;
render)
  [[ -r "$check_file" ]] || _die 1 "cannot read $check_file"
  local doc
  doc="$(<"$check_file")"
  print -r -- "$doc" | jq -e '(.marketplace | strings) and (.behind | type == "array")' >/dev/null 2>&1 || \
    _die 1 "$check_file is not a check document"
  _render "$doc" || { print -u2 -- "plugin-sync-check: nothing is behind in $check_file"; exit 3 }
  ;;
gate)
  local labels
  labels="$(gh issue view "$issue" --repo "$repo" --json labels -q '[.labels[].name]' 2>/dev/null)" || \
    _die 1 "cannot read the labels of $repo#$issue"
  if ! print -r -- "$labels" | jq -e --arg l "$LABEL" 'index($l) != null' >/dev/null 2>&1; then
    print -r -- '{"labelled":false,"checked":false,"behind":[],"reason":null}'
    exit 0
  fi
  local doc rc=0
  doc="$(_check)" || rc=$?
  (( rc == 0 || rc == 10 )) || exit $rc
  if (( rc == 0 )); then
    print -r -- "$doc" | jq -c '{labelled: true, checked: true, behind: [], reason: null}'
    exit 0
  fi
  local reason
  reason="$(_render "$doc")" || _die 1 "cannot render the stop text"
  print -r -- "$doc" | jq -c --arg r "$reason" '{labelled: true, checked: true, behind: .behind, reason: $r}'
  exit 10 ;;
esac
