#!/usr/bin/env zsh
# create-board.zsh — give a repository its product board (#3622, epic #3196).
#
# Usage:
#   create-board.zsh --repo <owner/name> [--repo-dir <dir>]
#
# The board is the open project linked to <owner/name> whose title is
# `<name> board` (ARCHITECTURE.md, *Product board*). Through the GraphQL API,
# with no template copy, this script:
#   - finds that project, or creates it under the repository's owner and links
#     it to the repository (one `createProjectV2` call with the repository id);
#   - sets the built-in Status field's options to To analyse, Defined, Ready,
#     In progress, In test and Done, in that order. An option whose name already
#     matches, ignoring case, keeps its id, so the cards that carry it keep it;
#     any other option is removed. Options already exactly these six, in this
#     order, are left alone;
#   - creates each of these fields the project lacks, matched by exact name
#     (#3794):
#       Work type  SINGLE_SELECT  Feature, Enabler, Bug, Idea
#       Size       SINGLE_SELECT  S, M, L, XL
#       Lane       TEXT
#     with the options, colours and kinds sync-board.zsh gives a field it
#     creates. The type field is named Work type because GitHub reserves the
#     name Type for a project field (#3845, #3847). A field the project
#     already has is reused as it is, and must be of that kind. Every field it
#     creates is read back from the API's answer with its name, kind and
#     options, and must match;
#   - creates each of these views the project lacks, matched by exact name, and
#     sets its filter:
#       Ideas inbox  TABLE  is:open label:"type:idea"
#       Backlog      BOARD  is:open -label:"type:idea"
#       Epics        BOARD  is:open label:epic
#     A view the project already has is left as it is, unless its filter is
#     empty: then the filter is set. Every filter it sets is read back from the
#     API's answer with the view's name and layout, and must match;
#   - then runs `sync-board.zsh --all` (beside this script), which fills the
#     board from issue state.
# A re-run creates nothing twice.
#
# GitHub matches <owner/name> without regard to case, so the script takes the
# repository's own spelling (`nameWithOwner`) from the lookup and uses it from
# then on, as sync-board.zsh does. --repo-dir is passed on to sync-board.zsh,
# default `.`.
#
# The credential is the person's own `gh auth` with the `project` scope.
#
# Prints, in order: `project created <title>` or `project present <title>`;
# `status options set` or `status options present`; for each field, in the
# order above, `field created <name>` or `field present <name>`; for each view,
# in the order above, `view created <name>`, `view filter set <name>` or
# `view present <name>`; then sync-board.zsh's own lines.
#
# Exit codes:
#   0 — the board exists, has its options, fields and views, and was synced
#   2 — usage error
#   3 — a `gh` call failed or answered with no single JSON object, the project
#       has no single-select Status field, a Work type, Size or Lane field is
#       of another kind, a read-back does not match, sync-board.zsh failed, or
#       gh, jq or sync-board.zsh is missing
#   4 — the gh token lacks the `project` scope; stderr names
#       `gh auth refresh -h github.com -s project`

emulate -L zsh
setopt extended_glob
set -uo pipefail

me="${0:t}"
here="${0:A:h}"

usage() {
  [[ -n "${1:-}" ]] && print -r -u2 -- "$me: $1"
  print -r -u2 -- "usage: $me --repo <owner/name> [--repo-dir <dir>]"
  exit 2
}

repo="" repo_dir="."
while (( $# > 0 )); do
  case "$1" in
    --repo|--repo-dir)
      (( $# >= 2 )) && [[ -n "$2" ]] || usage "$1 needs a value"
      case "$1" in
        --repo)     repo="$2" ;;
        --repo-dir) repo_dir="$2" ;;
      esac
      shift 2 ;;
    *) usage "unknown argument: $1" ;;
  esac
done
[[ "$repo" == [A-Za-z0-9._-]##/[A-Za-z0-9._-]## ]] || usage "--repo must be <owner/name>"

fail() { print -r -u2 -- "$me: $1"; exit 3; }

command -v gh >/dev/null 2>&1 || fail "gh is not on PATH"
command -v jq >/dev/null 2>&1 || fail "jq is not on PATH"
sync="$here/sync-board.zsh"
[[ -r "$sync" ]] || fail "sync-board.zsh is missing beside $me"

owner="${repo%%/*}"
name="${repo#*/}"
board_title="$name board"

# The six Status options, in order: name|colour|description.
typeset -a OPTIONS=(
  'To analyse|GRAY|Not yet analysed'
  'Defined|BLUE|A Feature whose definition passed the gate'
  'Ready|PURPLE|Refined: a story-spec/v1 block and no needs-refinement label'
  'In progress|YELLOW|An open closing PR, or some sub-issues done'
  'In test|ORANGE|Merged, or every sub-issue closed, and still open'
  'Done|GREEN|Closed as completed'
)
# The fields: name|kind|options, each option name:colour (#3794). sync-board.zsh
# creates a field it finds missing with these same options and colours.
typeset -a FIELDS=(
  'Work type|SINGLE_SELECT|Feature:BLUE Enabler:PURPLE Bug:RED Idea:YELLOW'
  'Size|SINGLE_SELECT|S:GREEN M:YELLOW L:ORANGE XL:RED'
  'Lane|TEXT|'
)
# The views: name|layout|filter.
typeset -a VIEWS=(
  'Ideas inbox|TABLE_LAYOUT|is:open label:"type:idea"'
  'Backlog|BOARD_LAYOUT|is:open -label:"type:idea"'
  'Epics|BOARD_LAYOUT|is:open label:epic'
)

tmp="$(mktemp -d "${TMPDIR:-/tmp}/create-board.XXXXXX")" || fail "mktemp failed"
trap 'rm -rf -- "$tmp"' EXIT

# gh_call <what> <gh args…> — runs gh; its stdout lands in REPLY. A refusal for
# want of the project scope exits 4, any other failure 3.
gh_call() {
  local what="$1"; shift
  local -i rc=0
  REPLY="$(gh "$@" 2>"$tmp/err")" || rc=$?
  (( rc == 0 )) && return 0
  local err="$(<"$tmp/err")"
  if [[ "$err" == *(INSUFFICIENT_SCOPES|required scopes|read:project)* ]] \
    || print -r -- "$REPLY" | jq -e 'any(.errors[]?; .type == "INSUFFICIENT_SCOPES")' >/dev/null 2>&1; then
    print -r -u2 -- "$me: the gh token lacks the project scope; run: gh auth refresh -h github.com -s project"
    exit 4
  fi
  fail "gh $what failed for $repo: ${${err:-$REPLY}%%$'\n'*}"
}

# graphql <what> <query> [-f|-F key=value…] — one GraphQL call; REPLY must be
# exactly one JSON object
graphql() {
  local what="$1" query="$2"; shift 2
  gh_call "$what" api graphql -f query="$query" "$@"
  print -r -- "$REPLY" | jq -es 'length == 1 and (.[0] | type == "object")' >/dev/null 2>&1 \
    || fail "gh $what answered with no single JSON object"
}

# --- the project ------------------------------------------------------------
graphql "project lookup" 'query($owner: String!, $name: String!) {
  repository(owner: $owner, name: $name) { id nameWithOwner owner { id }
    projectsV2(first: 100) { nodes { id title closed } } } }' \
  -f owner="$owner" -f name="$name"
print -r -- "$REPLY" | jq -e '.data.repository.projectsV2.nodes | type == "array"' >/dev/null 2>&1 \
  || fail "gh project lookup answered with no project list for $repo"
canonical="$(print -r -- "$REPLY" | jq -r '.data.repository.nameWithOwner // empty | strings')"
if [[ "$canonical" == [A-Za-z0-9._-]##/[A-Za-z0-9._-]## && "${(L)canonical}" == "${(L)repo}" ]]; then
  repo="$canonical"
  name="${repo#*/}"
  board_title="$name board"
fi
project_id="$(print -r -- "$REPLY" | jq -r --arg t "$board_title" \
  'first(.data.repository.projectsV2.nodes[] | select(.title == $t and (.closed | not)) | .id) // empty')"
if [[ -n "$project_id" ]]; then
  print -r -- "project present $board_title"
else
  repo_id="$(print -r -- "$REPLY" | jq -r '.data.repository.id // empty')"
  owner_id="$(print -r -- "$REPLY" | jq -r '.data.repository.owner.id // empty')"
  [[ -n "$repo_id" && -n "$owner_id" ]] || fail "gh project lookup answered with no repository or owner id for $repo"
  graphql "project creation" 'mutation($o: ID!, $r: ID!, $t: String!) {
    createProjectV2(input: {ownerId: $o, repositoryId: $r, title: $t}) { projectV2 { id } } }' \
    -f o="$owner_id" -f r="$repo_id" -f t="$board_title"
  project_id="$(print -r -- "$REPLY" | jq -r '.data.createProjectV2.projectV2.id // empty')"
  [[ -n "$project_id" ]] || fail "gh project creation answered with no project id"
  print -r -- "project created $board_title"
fi

graphql "project read" 'query($p: ID!) { node(id: $p) { ... on ProjectV2 {
  field(name: "Status") { ... on ProjectV2SingleSelectField { id options { id name } } }
  fields(first: 100) { nodes { ... on ProjectV2FieldCommon { name dataType } } }
  views(first: 100) { nodes { id name layout filter } } } } }' -f p="$project_id"
print -r -- "$REPLY" > "$tmp/project.json"
jq -e '.data.node.views.nodes | type == "array"' "$tmp/project.json" >/dev/null 2>&1 \
  || fail "gh project read answered with no view list for '$board_title'"
jq -e '.data.node.fields.nodes | type == "array"' "$tmp/project.json" >/dev/null 2>&1 \
  || fail "gh project read answered with no field list for '$board_title'"
field_id="$(jq -r '.data.node.field.id // empty' "$tmp/project.json")"
[[ -n "$field_id" ]] || fail "the board '$board_title' has no single-select Status field"

# --- the Status options -----------------------------------------------------
local entry rest oname have six choices='[]'
local -a want=( ${OPTIONS%%|*} )
six="$(jq -cn '$ARGS.positional' --args "${want[@]}")"
have="$(jq -c '[.data.node.field.options[]?.name]' "$tmp/project.json")"
if [[ "$have" == "$six" ]]; then
  print -r -- "status options present"
else
  for entry in "${OPTIONS[@]}"; do
    oname="${entry%%|*}" rest="${entry#*|}"
    choices="$(jq -c --arg n "$oname" --arg c "${rest%%|*}" --arg d "${rest#*|}" \
      --slurpfile p "$tmp/project.json" \
      '. + [{name: $n, color: $c, description: $d}
        + ([$p[0].data.node.field.options[]? | select((.name | ascii_downcase) == ($n | ascii_downcase)) | {id}] | first // {})]' \
      <<< "$choices")" || fail "jq cannot build the Status options"
  done
  # an array of objects is no -f/-F value, so the request goes whole on --input
  jq -n --arg f "$field_id" --argjson o "$choices" '{query: "mutation($f: ID!, $o: [ProjectV2SingleSelectFieldOptionInput!]) {
    updateProjectV2Field(input: {fieldId: $f, singleSelectOptions: $o}) {
      projectV2Field { ... on ProjectV2SingleSelectField { options { name } } } } }",
    variables: {f: $f, o: $o}}' > "$tmp/options.json" || fail "jq cannot build the Status options request"
  gh_call "Status options" api graphql --input "$tmp/options.json"
  print -r -- "$REPLY" | jq -es 'length == 1 and (.[0] | type == "object")' >/dev/null 2>&1 \
    || fail "gh Status options answered with no single JSON object"
  [[ "$(print -r -- "$REPLY" | jq -c '[.data.updateProjectV2Field.projectV2Field.options[]?.name]' 2>/dev/null)" == "$six" ]] \
    || fail "the Status options read back are not To analyse, Defined, Ready, In progress, In test, Done"
  print -r -- "status options set"
fi

# --- the Work type, Size and Lane fields (#3794, #3847) -------------------
local fname dtype kind opts names listed have_type
for entry in "${FIELDS[@]}"; do
  fname="${entry%%|*}" rest="${entry#*|}"
  dtype="${rest%%|*}" rest="${rest#*|}"
  kind="${${dtype:l}//_/-}"
  have_type="$(jq -r --arg n "$fname" 'first(.data.node.fields.nodes[] | select(.name? == $n) | .dataType) // empty' \
    "$tmp/project.json")"
  if [[ -n "$have_type" ]]; then
    [[ "$have_type" == "$dtype" ]] || fail "the board's $fname field is not a $kind field"
    print -r -- "field present $fname"
    continue
  fi
  opts="$(jq -cn '[$ARGS.positional[] | split(":") | {name: .[0], color: .[1], description: ""}]' \
    --args ${=rest})" || fail "jq cannot build the $fname options"
  names="$(print -r -- "$opts" | jq -c 'map(.name)')"
  listed="$(print -r -- "$opts" | jq -r 'map(.name) | join(", ")')"
  # an array of objects is no -f/-F value, so the request goes whole on --input
  jq -n --arg p "$project_id" --arg n "$fname" --arg d "$dtype" --argjson o "$opts" '{query: "mutation($p: ID!, $n: String!, $d: ProjectV2CustomFieldType!, $o: [ProjectV2SingleSelectFieldOptionInput!]) {
    createProjectV2Field(input: {projectId: $p, name: $n, dataType: $d, singleSelectOptions: $o}) {
      projectV2Field { ... on ProjectV2FieldCommon { id name dataType }
        ... on ProjectV2SingleSelectField { options { name } } } } }",
    variables: ({p: $p, n: $n, d: $d} + if $d == "SINGLE_SELECT" then {o: $o} else {} end)}' \
    > "$tmp/field.json" || fail "jq cannot build the $fname field request"
  gh_call "creation of the $fname field" api graphql --input "$tmp/field.json"
  print -r -- "$REPLY" | jq -es 'length == 1 and (.[0] | type == "object")' >/dev/null 2>&1 \
    || fail "gh creation of the $fname field answered with no single JSON object"
  print -r -- "$REPLY" | jq -e --arg n "$fname" --arg d "$dtype" --argjson o "$names" \
    '.data.createProjectV2Field.projectV2Field | (.id | type == "string") and .name == $n and .dataType == $d
      and ([.options[]?.name] == $o)' >/dev/null 2>&1 \
    || fail "the $fname field read back is not a $kind field${listed:+ with the options $listed}"
  print -r -- "field created $fname"
done

# --- the views --------------------------------------------------------------
# set_filter <view id> <name> <layout> <filter> — sets the filter and checks the
# view the API answers with
set_filter() {
  graphql "filter of '$2'" 'mutation($v: ID!, $q: String!) {
    updateProjectV2View(input: {viewId: $v, filter: $q}) { projectV2View { name layout filter } } }' \
    -f v="$1" -f q="$4"
  print -r -- "$REPLY" | jq -e --arg n "$2" --arg l "$3" --arg q "$4" \
    '.data.updateProjectV2View.projectV2View | .name == $n and .layout == $l and .filter == $q' >/dev/null 2>&1 \
    || fail "the view '$2' read back is not $3 with the filter $4"
}

local vname layout filter view_id current
for entry in "${VIEWS[@]}"; do
  vname="${entry%%|*}" rest="${entry#*|}"
  layout="${rest%%|*}" filter="${rest#*|}"
  view_id="$(jq -r --arg n "$vname" 'first(.data.node.views.nodes[] | select(.name == $n) | .id) // empty' "$tmp/project.json")"
  if [[ -z "$view_id" ]]; then
    graphql "creation of '$vname'" 'mutation($p: ID!, $n: String!, $l: ProjectV2ViewLayout!) {
      createProjectV2View(input: {projectId: $p, name: $n, layout: $l}) { projectV2View { id } } }' \
      -f p="$project_id" -f n="$vname" -f l="$layout"
    view_id="$(print -r -- "$REPLY" | jq -r '.data.createProjectV2View.projectV2View.id // empty')"
    [[ -n "$view_id" ]] || fail "gh creation of '$vname' answered with no view id"
    set_filter "$view_id" "$vname" "$layout" "$filter"
    print -r -- "view created $vname"
    continue
  fi
  current="$(jq -r --arg n "$vname" 'first(.data.node.views.nodes[] | select(.name == $n) | .filter) // empty' "$tmp/project.json")"
  if [[ -z "$current" ]]; then
    layout="$(jq -r --arg n "$vname" 'first(.data.node.views.nodes[] | select(.name == $n) | .layout)' "$tmp/project.json")"
    set_filter "$view_id" "$vname" "$layout" "$filter"
    print -r -- "view filter set $vname"
  else
    print -r -- "view present $vname"
  fi
done

# --- fill it ----------------------------------------------------------------
local -i rc=0
zsh "$sync" --repo "$repo" --all --repo-dir "$repo_dir" || rc=$?
case $rc in
  0) exit 0 ;;
  4) exit 4 ;;
  *) fail "sync-board.zsh --all failed (exit $rc)" ;;
esac
