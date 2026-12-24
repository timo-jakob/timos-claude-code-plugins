#!/usr/bin/env zsh
# sync-board.zsh — keep a repository's board equal to its issue state (#3621).
#
# Usage:
#   sync-board.zsh --repo <owner/name> (--issue <N> | --all) [--repo-dir <dir>]
#
# It finds the open project linked to <owner/name> whose title is
# `<name> board` (the development plugin's create-board.zsh creates it), then
# for each issue it syncs:
#   - reads the facts with one `gh api graphql` call: state and close reason,
#     labels, the closing PRs, the sub-issue counts, an open closing PR on a
#     sub-issue, and whether the body holds a story-spec/v1 block (a
#     `"schema": "story-spec/v1"` line);
#   - for an open `type:feature`, asks `feature-defined.zsh --repo-dir <dir>`
#     (#3599) whether it is Defined; every other issue counts as not Defined;
#   - hands the facts to `board-status.zsh`, the one rule (ARCHITECTURE.md,
#     *Product board*);
#   - adds the issue when it is open and not on the board, restores an
#     archived item, and sets Status to the option the rule named, or archives
#     the item when the rule says `archive`. A closed issue that is not on the
#     board is left off it;
#   - then sets the item's Work type, Size and Lane from the issue's groom/v1 facts,
#     read with `groom-facts.zsh read` (ARCHITECTURE.md, *Grooming facts
#     contract*): Work type from `type` (feature, enabler, bug and idea are Feature,
#     Enabler, Bug and Idea), Size from `estimate.size`, and Lane from
#     `estimate.touches` by the lane rule of ARCHITECTURE.md's *Grooming plan
#     (`groom-plan/v1`)*: in a plugin repository (one with
#     `.claude-plugin/marketplace.json`) whose own name `touches.repo` is, each
#     plugin `touches.plugins` names, in that order, joined by ", "; otherwise
#     `touches.repo`. With no facts all three are cleared, and a fact that is
#     absent, such as `type: null`, clears its own field.
# Before the first issue it creates any of Work type (single-select: Feature,
# Enabler, Bug, Idea), Size (single-select: S, M, L, XL) and Lane (text) that
# the board lacks.
# GitHub matches <owner/name> without regard to case, so the script takes the
# repository's own spelling (`nameWithOwner`) from the project lookup and uses
# it from then on: for the board title, the board's items and every message.
# When the lookup gives none, the typed value stands.
# Nothing is remembered between calls: every call derives each item again from
# issue state, so a card someone moved by hand is moved back.
#
# --issue N syncs that issue. --all syncs every open issue of the repository
# and every issue of the repository the board holds unarchived. --repo-dir is
# the local checkout feature-defined.zsh reads, default `.`. It must be a
# fetched checkout of <owner/name>: the script does not check that it is.
#
# The credential is the person's own `gh auth` with the `project` scope.
# Nothing is stored, and no App or workflow token is used.
#
# board-status.zsh is read beside this script; feature-defined.zsh beside it or
# in ../product/, so the copy under development/scripts/board/ finds it too;
# groom-facts.zsh beside it or in ../product/, which development/scripts/product/
# does not carry until part 2 of #3789 lands.
#
# Prints one line per synced issue: `#<N> <status>` when it set Status,
# `#<N> archive` when the board holds the item and the rule says `archive`, or
# `#<N> not on the board` for a closed issue the board does not hold. `--all`
# with nothing to sync prints nothing.
#
# Exit codes:
#   0 — synced
#   2 — usage error
#   3 — a `gh` call failed or answered with no single JSON object, the issue
#       does not exist, the board has no Status option the rule named, the
#       Defined check could not complete, the grooming facts could not be read,
#       a Work type, Size or Lane field is of another kind or lacks the option the
#       facts named, or gh, jq or a sibling script is missing
#   4 — the gh token lacks the `project` scope; stderr names
#       `gh auth refresh -h github.com -s project`
#   5 — no open project titled `<name> board` is linked to the repository;
#       stderr names the development plugin's create-board.zsh

emulate -L zsh
setopt extended_glob
set -uo pipefail

me="${0:t}"
here="${0:A:h}"

usage() {
  [[ -n "${1:-}" ]] && print -r -u2 -- "$me: $1"
  print -r -u2 -- "usage: $me --repo <owner/name> (--issue <N> | --all) [--repo-dir <dir>]"
  exit 2
}

repo="" issue="" repo_dir="."
integer all=0
while (( $# > 0 )); do
  case "$1" in
    --repo|--issue|--repo-dir)
      (( $# >= 2 )) && [[ -n "$2" ]] || usage "$1 needs a value"
      case "$1" in
        --repo)     repo="$2" ;;
        --issue)    issue="$2" ;;
        --repo-dir) repo_dir="$2" ;;
      esac
      shift 2 ;;
    --all) all=1; shift ;;
    *) usage "unknown argument: $1" ;;
  esac
done
[[ "$repo" == [A-Za-z0-9._-]##/[A-Za-z0-9._-]## ]] || usage "--repo must be <owner/name>"
if (( all )); then
  [[ -z "$issue" ]] || usage "give exactly one of --issue and --all"
else
  [[ -n "$issue" ]] || usage "give exactly one of --issue and --all"
  [[ "$issue" == [1-9][0-9]# ]] || usage "--issue must be a positive integer"
fi

fail() { print -r -u2 -- "$me: $1"; exit 3; }

command -v gh >/dev/null 2>&1 || fail "gh is not on PATH"
command -v jq >/dev/null 2>&1 || fail "jq is not on PATH"
rule="$here/board-status.zsh"
[[ -r "$rule" ]] || fail "board-status.zsh is missing beside $me"
defined_check="$here/feature-defined.zsh"
[[ -r "$defined_check" ]] || defined_check="${here:h}/product/feature-defined.zsh"
[[ -r "$defined_check" ]] || fail "feature-defined.zsh is missing beside $me and in ${here:h}/product"
facts_reader="$here/groom-facts.zsh"
[[ -r "$facts_reader" ]] || facts_reader="${here:h}/product/groom-facts.zsh"
[[ -r "$facts_reader" ]] || fail "groom-facts.zsh is missing beside $me and in ${here:h}/product"

owner="${repo%%/*}"
name="${repo#*/}"
board_title="$name board"

tmp="$(mktemp -d "${TMPDIR:-/tmp}/sync-board.XXXXXX")" || fail "mktemp failed"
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

# one_object <what> — REPLY must be exactly one JSON object
one_object() {
  print -r -- "$REPLY" | jq -es 'length == 1 and (.[0] | type == "object")' >/dev/null 2>&1 \
    || fail "gh $what answered with no single JSON object"
}

# graphql <what> <query> [-f|-F key=value…] — one GraphQL call, its object in REPLY
graphql() {
  local what="$1" query="$2"; shift 2
  gh_call "$what" api graphql -f query="$query" "$@"
  one_object "$what"
}

# --- the board --------------------------------------------------------------
graphql "project lookup" 'query($owner: String!, $name: String!) {
  repository(owner: $owner, name: $name) { nameWithOwner projectsV2(first: 100) { nodes {
    id title closed
    field(name: "Status") { ... on ProjectV2SingleSelectField { id options { id name } } }
    fields(first: 100) { nodes { ... on ProjectV2FieldCommon { id name dataType }
      ... on ProjectV2SingleSelectField { options { id name } } } } } }
  marketplace: object(expression: "HEAD:.claude-plugin/marketplace.json") { __typename } } }' \
  -f owner="$owner" -f name="$name"
print -r -- "$REPLY" | jq -e '.data.repository.projectsV2.nodes | type == "array"' >/dev/null 2>&1 \
  || fail "gh project lookup answered with no project list for $repo"
canonical="$(print -r -- "$REPLY" | jq -r '.data.repository.nameWithOwner // empty | strings')"
if [[ "$canonical" == [A-Za-z0-9._-]##/[A-Za-z0-9._-]## && "${(L)canonical}" == "${(L)repo}" ]]; then
  repo="$canonical"
  owner="${repo%%/*}"
  name="${repo#*/}"
  board_title="$name board"
fi
board="$(print -r -- "$REPLY" | jq -c --arg t "$board_title" \
  'first(.data.repository.projectsV2.nodes[] | select(.title == $t and (.closed | not))) // empty')"
if [[ -z "$board" ]]; then
  print -r -u2 -- "$me: no open project titled '$board_title' is linked to $repo; create it with the development plugin's create-board.zsh --repo $repo"
  exit 5
fi
project_id="$(print -r -- "$board" | jq -r '.id')"
field_id="$(print -r -- "$board" | jq -r '.field.id // empty')"
[[ -n "$field_id" ]] || fail "the board '$board_title' has no single-select Status field"
plugin_repo="$(print -r -- "$REPLY" | jq -r '.data.repository.marketplace != null')"

# --- the Work type, Size and Lane fields -----------------------------------------
# ensure_field <name> <SINGLE_SELECT|TEXT> [<option>|<color>…] — the board's
# field of that name as one JSON object {id, name, dataType, options?} in
# FIELD, created first when the board lacks it
ensure_field() {
  local fname="$1" dtype="$2"; shift 2
  local entry opts='[]'
  FIELD="$(print -r -- "$board" | jq -c --arg n "$fname" 'first(.fields.nodes[]? | select(.name? == $n)) // empty')"
  if [[ -z "$FIELD" ]]; then
    for entry in "$@"; do
      opts="$(jq -c --arg n "${entry%%|*}" --arg c "${entry#*|}" \
        '. + [{name: $n, color: $c, description: ""}]' <<< "$opts")" || fail "jq cannot build the $fname options"
    done
    # an array of objects is no -f/-F value, so the request goes whole on --input
    jq -n --arg p "$project_id" --arg n "$fname" --arg d "$dtype" --argjson o "$opts" '{query: "mutation($p: ID!, $n: String!, $d: ProjectV2CustomFieldType!, $o: [ProjectV2SingleSelectFieldOptionInput!]) {
      createProjectV2Field(input: {projectId: $p, name: $n, dataType: $d, singleSelectOptions: $o}) {
        projectV2Field { ... on ProjectV2FieldCommon { id name dataType }
          ... on ProjectV2SingleSelectField { options { id name } } } } }",
      variables: ({p: $p, n: $n, d: $d} + if $d == "SINGLE_SELECT" then {o: $o} else {} end)}' \
      > "$tmp/field.json" || fail "jq cannot build the $fname field request"
    gh_call "creation of the $fname field" api graphql --input "$tmp/field.json"
    one_object "creation of the $fname field"
    FIELD="$(print -r -- "$REPLY" | jq -c '.data.createProjectV2Field.projectV2Field // empty | select(.id | type == "string")')"
    [[ -n "$FIELD" ]] || fail "gh creation of the $fname field answered with no field id"
  fi
  [[ "$(print -r -- "$FIELD" | jq -r '.dataType')" == "$dtype" ]] \
    || fail "the board's $fname field is not a ${${dtype:l}//_/-} field"
}
ensure_field 'Work type' SINGLE_SELECT 'Feature|BLUE' 'Enabler|PURPLE' 'Bug|RED' 'Idea|YELLOW'
type_field="$FIELD"
ensure_field Size SINGLE_SELECT 'S|GREEN' 'M|YELLOW' 'L|ORANGE' 'XL|RED'
size_field="$FIELD"
ensure_field Lane TEXT
lane_field="$FIELD"

# --- the issues to sync -----------------------------------------------------
local -a numbers
if (( all )); then
  gh_call "issue list" issue list --repo "$repo" --state open --limit 10000 --json number
  print -r -- "$REPLY" | jq -es 'length == 1 and (.[0] | type == "array" and all(.[]; .number | type == "number"))' \
    >/dev/null 2>&1 || fail "gh issue list answered with no single JSON list of issues"
  numbers=( ${(f)"$(print -r -- "$REPLY" | jq -r '.[].number')"} )
  # the board's own items: one JSON object a page
  gh_call "project items" api graphql --paginate -f query='query($p: ID!, $endCursor: String) {
    node(id: $p) { ... on ProjectV2 { items(first: 100, after: $endCursor) {
      pageInfo { hasNextPage endCursor }
      nodes { isArchived content { ... on Issue { number repository { nameWithOwner } } } } } } } }' \
    -f p="$project_id"
  local items
  items="$(print -r -- "$REPLY" | jq -rn --arg r "$repo" '[inputs] as $pages
    | if ($pages | length) > 0 and ($pages | all(.data.node.items.nodes | type == "array"))
      then $pages[] | .data.node.items.nodes[] | select(.isArchived | not) | .content
           | select((.repository.nameWithOwner? // "" | ascii_downcase) == ($r | ascii_downcase)) | .number
      else error("no item list") end' 2>/dev/null)" \
    || fail "gh project items answered with no item list for '$board_title'"
  numbers+=( ${(f)items} )
  numbers=( ${(onu)numbers} )
else
  numbers=( "$issue" )
fi

# --- one issue at a time ----------------------------------------------------
local n facts state item_id archived col option_id groom values fname field value fid
local -i rc
for n in $numbers; do
  graphql "issue #$n" 'query($owner: String!, $name: String!, $number: Int!) {
    repository(owner: $owner, name: $name) { issue(number: $number) {
      id state stateReason body
      labels(first: 100) { nodes { name } }
      subIssuesSummary { total completed }
      closedByPullRequestsReferences(first: 50, includeClosedPrs: true) { nodes { state } }
      subIssues(first: 100) { nodes { closedByPullRequestsReferences(first: 20) { nodes { state } } } }
      projectItems(first: 100, includeArchived: true) { nodes { id isArchived project { id } } } } } }' \
    -f owner="$owner" -f name="$name" -F number="$n"
  print -r -- "$REPLY" > "$tmp/issue.json"
  jq -e '.data.repository.issue | type == "object"' "$tmp/issue.json" >/dev/null 2>&1 \
    || fail "no issue #$n in $repo"
  facts="$(jq -c '.data.repository.issue | {
      state, state_reason: .stateReason,
      labels: [.labels.nodes[].name],
      closing_pr_open: any(.closedByPullRequestsReferences.nodes[]; .state == "OPEN"),
      closing_pr_merged: any(.closedByPullRequestsReferences.nodes[]; .state == "MERGED"),
      sub_issues_total: .subIssuesSummary.total,
      sub_issues_closed: .subIssuesSummary.completed,
      child_pr_open: any(.subIssues.nodes[].closedByPullRequestsReferences.nodes[]; .state == "OPEN"),
      story_spec: ((.body // "") | test("\"schema\"\\s*:\\s*\"story-spec/v1\"")),
      defined: false }' "$tmp/issue.json" 2>/dev/null)" || fail "gh issue #$n answered with facts jq cannot read"
  state="$(print -r -- "$facts" | jq -r '.state')"

  if [[ "$state" == OPEN ]] && print -r -- "$facts" | jq -e '.labels | map(ascii_downcase) | index("type:feature")' >/dev/null; then
    rc=0
    zsh "$defined_check" --repo-dir "$repo_dir" --issue "$n" >/dev/null 2>"$tmp/err" || rc=$?
    case $rc in
      0) facts="$(print -r -- "$facts" | jq -c '.defined = true')" ;;
      1) ;;
      *) fail "the Defined check for #$n could not complete (exit $rc): $(head -n 1 "$tmp/err")" ;;
    esac
  fi

  rc=0
  col="$(print -r -- "$facts" | zsh "$rule" 2>"$tmp/err")" || rc=$?
  (( rc == 0 )) || fail "board-status.zsh refused the facts of #$n: $(head -n 1 "$tmp/err")"

  item_id="$(jq -r --arg p "$project_id" \
    'first(.data.repository.issue.projectItems.nodes[] | select(.project.id == $p) | .id) // empty' "$tmp/issue.json")"
  archived="$(jq -r --arg p "$project_id" \
    'first(.data.repository.issue.projectItems.nodes[] | select(.project.id == $p) | .isArchived) // false' "$tmp/issue.json")"

  if [[ "$col" == archive ]]; then
    if [[ -n "$item_id" && "$archived" != true ]]; then
      graphql "archive of #$n" 'mutation($p: ID!, $i: ID!) {
        archiveProjectV2Item(input: {projectId: $p, itemId: $i}) { item { id } } }' \
        -f p="$project_id" -f i="$item_id"
    fi
    if [[ -n "$item_id" ]]; then
      print -r -- "#$n archive"
    else
      print -r -- "#$n not on the board"
    fi
    continue
  fi

  if [[ -z "$item_id" && "$state" != OPEN ]]; then
    print -r -- "#$n not on the board"
    continue
  fi

  # the grooming facts, read before any write so a failed read changes nothing
  rc=0
  groom="$(zsh "$facts_reader" read --repo "$repo" --issue "$n" 2>"$tmp/err")" || rc=$?
  case $rc in
    0) ;;
    1) groom='null' ;;
    *) fail "the grooming facts of #$n could not be read (exit $rc): $(head -n 1 "$tmp/err")" ;;
  esac
  values="$(print -r -- "$groom" | jq -c --arg r "$repo" --argjson plugin_repo "$plugin_repo" '
    (if type == "object" then . else {} end) as $g
    | ($g.estimate.touches // null) as $t
    | { type: ({feature: "Feature", enabler: "Enabler", bug: "Bug", idea: "Idea"}[$g.type // ""] // ""),
        size: ($g.estimate.size // ""),
        lane: (if $t == null then ""
               elif $plugin_repo and (($t.repo // "") | ascii_downcase) == ($r | ascii_downcase)
                    and ($t.plugins // [] | length) > 0
               then $t.plugins | reduce .[] as $p ([]; if index([$p]) then . else . + [$p] end) | join(", ")
               else $t.repo // "" end) }' 2>/dev/null)" \
    || fail "the grooming facts of #$n are not a groom/v1 block jq can read"

  if [[ -z "$item_id" ]]; then
    graphql "add of #$n" 'mutation($p: ID!, $c: ID!) {
      addProjectV2ItemById(input: {projectId: $p, contentId: $c}) { item { id } } }' \
      -f p="$project_id" -f c="$(jq -r '.data.repository.issue.id' "$tmp/issue.json")"
    item_id="$(print -r -- "$REPLY" | jq -r '.data.addProjectV2ItemById.item.id // empty')"
    [[ -n "$item_id" ]] || fail "gh add of #$n answered with no item id"
  elif [[ "$archived" == true ]]; then
    graphql "unarchive of #$n" 'mutation($p: ID!, $i: ID!) {
      unarchiveProjectV2Item(input: {projectId: $p, itemId: $i}) { item { id } } }' \
      -f p="$project_id" -f i="$item_id"
  fi

  option_id="$(print -r -- "$board" | jq -r --arg s "$col" 'first(.field.options[] | select(.name == $s) | .id) // empty')"
  [[ -n "$option_id" ]] || fail "the board's Status field has no option '$col'"
  graphql "status of #$n" 'mutation($p: ID!, $i: ID!, $f: ID!, $o: String!) {
    updateProjectV2ItemFieldValue(input: {projectId: $p, itemId: $i, fieldId: $f,
      value: {singleSelectOptionId: $o}}) { projectV2Item { id } } }' \
    -f p="$project_id" -f i="$item_id" -f f="$field_id" -f o="$option_id"

  # Work type, Size and Lane: set from the facts, or cleared when the fact is absent
  for fname in 'Work type' Size Lane; do
    case $fname in
      'Work type') field="$type_field" value="$(print -r -- "$values" | jq -r '.type')" ;;
      Size) field="$size_field" value="$(print -r -- "$values" | jq -r '.size')" ;;
      Lane) field="$lane_field" value="$(print -r -- "$values" | jq -r '.lane')" ;;
    esac
    fid="$(print -r -- "$field" | jq -r '.id')"
    if [[ -z "$value" ]]; then
      graphql "clear of $fname on #$n" 'mutation($p: ID!, $i: ID!, $f: ID!) {
        clearProjectV2ItemFieldValue(input: {projectId: $p, itemId: $i, fieldId: $f}) { projectV2Item { id } } }' \
        -f p="$project_id" -f i="$item_id" -f f="$fid"
    elif [[ $fname == Lane ]]; then
      graphql "Lane of #$n" 'mutation($p: ID!, $i: ID!, $f: ID!, $t: String!) {
        updateProjectV2ItemFieldValue(input: {projectId: $p, itemId: $i, fieldId: $f,
          value: {text: $t}}) { projectV2Item { id } } }' \
        -f p="$project_id" -f i="$item_id" -f f="$fid" -f t="$value"
    else
      option_id="$(print -r -- "$field" | jq -r --arg s "$value" 'first(.options[]? | select(.name == $s) | .id) // empty')"
      [[ -n "$option_id" ]] || fail "the board's $fname field has no option '$value'"
      graphql "$fname of #$n" 'mutation($p: ID!, $i: ID!, $f: ID!, $o: String!) {
        updateProjectV2ItemFieldValue(input: {projectId: $p, itemId: $i, fieldId: $f,
          value: {singleSelectOptionId: $o}}) { projectV2Item { id } } }' \
        -f p="$project_id" -f i="$item_id" -f f="$fid" -f o="$option_id"
    fi
  done
  print -r -- "#$n $col"
done
exit 0
