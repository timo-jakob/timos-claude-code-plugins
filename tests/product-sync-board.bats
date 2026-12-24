#!/usr/bin/env bats
#
# sync-board.zsh (#3621, epic #3196): applies board-status.zsh's rule to the
# board linked to a repository. A stub `gh` answers from fixtures and logs every
# call, its GraphQL query replaced by the query's kind, so no test reaches
# GitHub. The script runs from a copy beside a stub feature-defined.zsh and a
# stub groom-facts.zsh (#3793).

bats_require_minimum_version 1.5.0

load assertions

setup() {
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  BIN="$BATS_TEST_TMPDIR/bin"
  GH_DIR="$BATS_TEST_TMPDIR/gh"
  FIX="$BATS_TEST_TMPDIR/fix"
  mkdir -p "$BIN" "$GH_DIR" "$FIX" "$BATS_TEST_TMPDIR/s"
  export GH_DIR FIX
  cp "$REPO_ROOT/product/scripts/sync-board.zsh" "$REPO_ROOT/product/scripts/board-status.zsh" "$BATS_TEST_TMPDIR/s/"
  SCRIPT="$BATS_TEST_TMPDIR/s/sync-board.zsh"
  stub_defined "$BATS_TEST_TMPDIR/s" 1
  stub_facts "$BATS_TEST_TMPDIR/s"
  stub_gh
  jq -n '{data: {repository: {projectsV2: {nodes: [
    {id: "PVT_x", title: "widgets board", closed: true, field: null},
    {id: "PVT_o", title: "other board", closed: false, field: null},
    {id: "PVT_1", title: "widgets board", closed: false, field: {id: "F_1", options: [
      {id: "O_ta", name: "To analyse"}, {id: "O_def", name: "Defined"}, {id: "O_rdy", name: "Ready"},
      {id: "O_ip", name: "In progress"}, {id: "O_it", name: "In test"}, {id: "O_done", name: "Done"}]},
     fields: {nodes: [
      {id: "F_1", name: "Status", dataType: "SINGLE_SELECT", options: []},
      {id: "F_type", name: "Work type", dataType: "SINGLE_SELECT", options: [
        {id: "O_feat", name: "Feature"}, {id: "O_enab", name: "Enabler"}, {id: "O_bug", name: "Bug"}, {id: "O_idea", name: "Idea"}]},
      {id: "F_size", name: "Size", dataType: "SINGLE_SELECT", options: [
        {id: "O_s", name: "S"}, {id: "O_m", name: "M"}, {id: "O_l", name: "L"}, {id: "O_xl", name: "XL"}]},
      {id: "F_lane", name: "Lane", dataType: "TEXT"},
      {id: "F_title", name: "Title", dataType: "TITLE"}]}}]},
    marketplace: null}}}' \
    > "$FIX/projects.json"
  echo '{"data":{"addProjectV2ItemById":{"item":{"id":"PVTI_new"}}}}' > "$FIX/add.json"
  make_issue 7 .
}

# stub_defined <dir> <exit> — a feature-defined.zsh that logs its argv and exits <exit>
stub_defined() {
  mkdir -p "$1"
  printf '#!/bin/sh\necho "$@" >> "$GH_DIR/defined"\nexit %s\n' "$2" > "$1/feature-defined.zsh"
}

# stub_facts <dir> — a groom-facts.zsh that logs its argv to $GH_DIR/facts and
# prints $FIX/groom-<issue>.json, exit 0, or exits 1 (no facts comment) when
# that file is absent. GROOM_EXIT=<code> exits <code> with a stderr line instead.
stub_facts() {
  mkdir -p "$1"
  cat > "$1/groom-facts.zsh" <<'EOF'
#!/bin/sh
echo "$@" >> "$GH_DIR/facts"
[ -z "${GROOM_EXIT:-}" ] || { echo "groom-facts.zsh: acme/widgets#$5 has 2 facts comments: 11, 12" >&2; exit "$GROOM_EXIT"; }
[ -f "$FIX/groom-$5.json" ] || { echo "groom-facts.zsh: acme/widgets#$5 has no facts comment" >&2; exit 1; }
cat "$FIX/groom-$5.json"
EOF
  chmod +x "$1/groom-facts.zsh"
}

# make_groom <n> <jq update> — #n's groom/v1 facts: a kept feature, size M,
# touching acme/widgets' plugin product, then the update.
make_groom() {
  jq -nc '{schema: "groom/v1", verdict: "keep", type: "feature", evidence: ["Asks for it."], rests_on: ["S-1"],
    missing: [], estimate: {grade: "rough", size: "M", touches: {repo: "acme/widgets", plugins: ["product"]}, decisions: []},
    judged: {at: "2026-12-20T09:30:00Z", charter_version: ("a" * 64), by: "groom-judge"}}
    | '"$2" > "$FIX/groom-$1.json"
}

# plugin_repo — the repository carries .claude-plugin/marketplace.json
plugin_repo() {
  jq '.data.repository.marketplace = {__typename: "Blob"}' "$FIX/projects.json" > "$FIX/p" && mv "$FIX/p" "$FIX/projects.json"
}

# make_issue <n> <jq update> — the issue query's answer for #n: open, no labels,
# no PRs, no sub-issues, an unarchived item on PVT_1, then the update.
make_issue() {
  jq -n --argjson n "$1" '{data: {repository: {issue: {
    id: "I_\($n)", state: "OPEN", stateReason: null, body: "",
    labels: {nodes: []}, subIssuesSummary: {total: 0, completed: 0},
    closedByPullRequestsReferences: {nodes: []}, subIssues: {nodes: []},
    projectItems: {nodes: [{id: "PVTI_o", isArchived: false, project: {id: "PVT_o"}},
                           {id: "PVTI_\($n)", isArchived: false, project: {id: "PVT_1"}}]}}}}}
    | .data.repository.issue |= ('"$2"')' > "$FIX/issue-$1.json"
}

# gh: one $GH_DIR/log line per call, its argv joined by spaces with the
# query=… argument replaced by query=<kind> and saved whole to
# $GH_DIR/query-<kind>. It answers $FIX/<kind>.json (the
# issue query $FIX/issue-<number>.json), else {"data":{}}. GH_FAIL=<kind>
# fails that call; GH_SCOPE=<kind> refuses it for want of the project scope,
# printing $GH_SCOPE_OUT (when set) on stdout and $GH_SCOPE_ERR (default: gh's
# own GraphQL scope message) on stderr; GH_RAW=<kind> answers $GH_RAW_TEXT
# instead. A request given whole on --input is logged as <create:<name>> for a
# field creation, its file saved to $GH_DIR/create-<name>, and answered with
# $FIX/create-<name>.json.
stub_gh() {
  cat > "$BIN/gh" <<'EOF'
#!/bin/sh
kind=""; num=""; line=""; input=""
for a in "$@"; do
  if [ "$input" = next ]; then
    fname="$(jq -r '.variables.n' "$a")"
    cp "$a" "$GH_DIR/create-$fname"
    kind=create; num="$fname"; a="<create:$fname>"; input=""
  fi
  [ "$a" = --input ] && input=next
  case "$a" in
    query=*)
      case "$a" in
        *clearProjectV2ItemFieldValue*) kind=clear ;;
        *"value: {text:"*) kind=text ;;
        *unarchiveProjectV2Item*) kind=unarchive ;;
        *archiveProjectV2Item*) kind=archive ;;
        *addProjectV2ItemById*) kind=add ;;
        *updateProjectV2ItemFieldValue*) kind=status ;;
        *"items(first"*) kind=items ;;
        *"issue(number"*) kind=issue ;;
        *projectsV2*) kind=projects ;;
      esac
      printf '%s\n' "${a#query=}" > "$GH_DIR/query-$kind"
      a="query=<$kind>" ;;
    number=*) num="${a#number=}" ;;
  esac
  line="$line${line:+ }$a"
done
[ "$1 $2" = "issue list" ] && kind=list
echo "$line" >> "$GH_DIR/log"
[ "${GH_SCOPE:-}" != "$kind" ] || {
  [ -z "${GH_SCOPE_OUT:-}" ] || printf '%s\n' "$GH_SCOPE_OUT"
  printf '%s\n' "${GH_SCOPE_ERR-GraphQL: Your token has not been granted the required scopes to execute this query. The 'projectsV2' field requires one of the following scopes: ['read:project'], but your token has only been granted the: ['repo'] scopes.}" >&2
  exit 1
}
[ "${GH_FAIL:-}" != "$kind" ] || { echo "HTTP 502: Bad Gateway" >&2; exit 1; }
[ "${GH_RAW:-}" != "$kind" ] || { printf '%s\n' "$GH_RAW_TEXT"; exit 0; }
f="$FIX/$kind.json"; [ "$kind" = issue ] && f="$FIX/issue-$num.json"; [ "$kind" = create ] && f="$FIX/create-$num.json"
if [ -f "$f" ]; then cat "$f"; else echo '{"data":{}}'; fi
EOF
  chmod +x "$BIN/gh"
  export PATH="$BIN:$PATH"
}

calls() { cat "$GH_DIR/log"; }
LOOKUP='api graphql -f query=<projects> -f owner=acme -f name=widgets'
q_issue() { echo "api graphql -f query=<issue> -f owner=acme -f name=widgets -F number=$1"; }
q_status() { echo "api graphql -f query=<status> -f p=PVT_1 -f i=$1 -f f=F_1 -f o=$2"; }
q_set() { echo "api graphql -f query=<status> -f p=PVT_1 -f i=$1 -f f=$2 -f o=$3"; }
q_clear() { echo "api graphql -f query=<clear> -f p=PVT_1 -f i=$1 -f f=$2"; }
q_lane() { echo "api graphql -f query=<text> -f p=PVT_1 -f i=$1 -f f=F_lane -f t=$2"; }
# q_clears <item> — the three clears of an issue with no grooming facts
q_clears() { printf '%s\n' "$(q_clear "$1" F_type)" "$(q_clear "$1" F_size)" "$(q_clear "$1" F_lane)"; }

# --- syncing one issue ------------------------------------------------------------

@test "--issue N on the board: finds the open '<name> board', reads the facts, sets Status, exit 0 (#3621)" {
  run "$SCRIPT" --repo acme/widgets --issue 7
  [ "$status" -eq 0 ]
  [ "$output" = "#7 To analyse" ]
  [ "$(calls)" = "$(printf '%s\n' "$LOOKUP" "$(q_issue 7)" "$(q_status PVTI_7 O_ta)" "$(q_clears PVTI_7)")" ]
  [ ! -e "$GH_DIR/defined" ]
  local q f
  q="$(cat "$GH_DIR/query-issue")"
  for f in 'id state stateReason body' 'labels(first: 100) { nodes { name } }' 'subIssuesSummary { total completed }' \
    'includeClosedPrs: true' 'includeArchived: true' 'nodes { id isArchived project { id } }' \
    'subIssues(first: 100) { nodes { closedByPullRequestsReferences(first: 20) { nodes { state } } } }'; do
    contains "$q" "$f"
  done
  q="$(cat "$GH_DIR/query-projects")"
  for f in 'projectsV2(first: 100) { nodes {' 'id title closed' \
    'field(name: "Status") { ... on ProjectV2SingleSelectField { id options { id name } } }' \
    'fields(first: 100) { nodes { ... on ProjectV2FieldCommon { id name dataType }' \
    '... on ProjectV2SingleSelectField { options { id name } } } }' \
    'marketplace: object(expression: "HEAD:.claude-plugin/marketplace.json") { __typename }'; do
    contains "$q" "$f"
  done
  q="$(cat "$GH_DIR/query-status")"
  contains "$q" 'projectId: $p, itemId: $i, fieldId: $f,'
  contains "$q" 'value: {singleSelectOptionId: $o}'
}

@test "a missing open issue is added to the board, then its Status is set (#3621)" {
  make_issue 7 '.projectItems.nodes = [{id: "PVTI_o", isArchived: false, project: {id: "PVT_o"}}]'
  run "$SCRIPT" --repo acme/widgets --issue 7
  [ "$status" -eq 0 ]
  [ "$output" = "#7 To analyse" ]
  [ "$(calls)" = "$(printf '%s\n' "$LOOKUP" "$(q_issue 7)" \
    'api graphql -f query=<add> -f p=PVT_1 -f c=I_7' "$(q_status PVTI_new O_ta)" "$(q_clears PVTI_new)")" ]
  contains "$(cat "$GH_DIR/query-add")" 'addProjectV2ItemById(input: {projectId: $p, contentId: $c}) { item { id } }'
}

@test "the facts reach the rule: an open closing PR, a merged one, sub-issue counts, a child PR, a story-spec (#3621)" {
  make_issue 7 '.closedByPullRequestsReferences.nodes = [{state: "CLOSED"}, {state: "OPEN"}]'
  run "$SCRIPT" --repo acme/widgets --issue 7
  [ "$output" = "#7 In progress" ]
  make_issue 7 '.closedByPullRequestsReferences.nodes = [{state: "MERGED"}]'
  run "$SCRIPT" --repo acme/widgets --issue 7
  [ "$output" = "#7 In test" ]
  make_issue 7 '.subIssuesSummary = {total: 2, completed: 2}'
  run "$SCRIPT" --repo acme/widgets --issue 7
  [ "$output" = "#7 In test" ]
  make_issue 7 '.subIssuesSummary = {total: 2, completed: 0} | .subIssues.nodes = [{closedByPullRequestsReferences: {nodes: [{state: "OPEN"}]}}]'
  run "$SCRIPT" --repo acme/widgets --issue 7
  [ "$output" = "#7 In progress" ]
  make_issue 7 '.body = "x\n```json\n{ \"schema\" : \"story-spec/v1\" }\n```"'
  run "$SCRIPT" --repo acme/widgets --issue 7
  [ "$output" = "#7 Ready" ]
  [ "$(tail -n 4 "$GH_DIR/log" | head -n 1)" = "$(q_status PVTI_7 O_rdy)" ]
  make_issue 7 '.body = "mentions story-spec/v1 in prose" | .labels.nodes = [{name: "epic"}]'
  run "$SCRIPT" --repo acme/widgets --issue 7
  [ "$output" = "#7 To analyse" ]
}

@test "only an OPEN PR is an open one: a closed or merged PR alone never makes an issue or its child In progress (#3621)" {
  # the issue's own closing PR, closed unmerged: not open, not merged
  make_issue 7 '.closedByPullRequestsReferences.nodes = [{state: "CLOSED"}]'
  run "$SCRIPT" --repo acme/widgets --issue 7
  [ "$status" -eq 0 ]
  [ "$output" = "#7 To analyse" ]
  # a sub-issue whose closing PRs are closed or merged, none of the sub-issues closed
  make_issue 7 '.subIssuesSummary = {total: 2, completed: 0}
    | .subIssues.nodes = [{closedByPullRequestsReferences: {nodes: [{state: "CLOSED"}]}},
                          {closedByPullRequestsReferences: {nodes: [{state: "MERGED"}]}}]'
  run "$SCRIPT" --repo acme/widgets --issue 7
  [ "$status" -eq 0 ]
  [ "$output" = "#7 To analyse" ]
  [ "$(tail -n 4 "$GH_DIR/log" | head -n 1)" = "$(q_status PVTI_7 O_ta)" ]
}

@test "closed as completed sets Done; closed otherwise archives the item (#3621)" {
  make_issue 7 '.state = "CLOSED" | .stateReason = "COMPLETED"'
  run "$SCRIPT" --repo acme/widgets --issue 7
  [ "$output" = "#7 Done" ]
  [ "$(tail -n 4 "$GH_DIR/log" | head -n 1)" = "$(q_status PVTI_7 O_done)" ]
  : > "$GH_DIR/log"
  make_issue 7 '.state = "CLOSED" | .stateReason = "NOT_PLANNED"'
  run "$SCRIPT" --repo acme/widgets --issue 7
  [ "$status" -eq 0 ]
  [ "$output" = "#7 archive" ]
  [ "$(calls)" = "$(printf '%s\n' "$LOOKUP" "$(q_issue 7)" 'api graphql -f query=<archive> -f p=PVT_1 -f i=PVTI_7')" ]
  contains "$(cat "$GH_DIR/query-archive")" 'archiveProjectV2Item(input: {projectId: $p, itemId: $i}) { item { id } }'
}

@test "an item already archived is not archived again; a closed issue not on the board is left off it and says so (#3621)" {
  make_issue 7 '.state = "CLOSED" | .stateReason = "DUPLICATE" | .projectItems.nodes[1].isArchived = true'
  run "$SCRIPT" --repo acme/widgets --issue 7
  [ "$output" = "#7 archive" ]
  [ "$(wc -l < "$GH_DIR/log")" -eq 2 ]
  : > "$GH_DIR/log"
  make_issue 7 '.state = "CLOSED" | .stateReason = "COMPLETED" | .projectItems.nodes = []'
  run "$SCRIPT" --repo acme/widgets --issue 7
  [ "$status" -eq 0 ]
  [ "$output" = "#7 not on the board" ]
  [ "$(wc -l < "$GH_DIR/log")" -eq 2 ]
  : > "$GH_DIR/log"
  make_issue 7 '.state = "CLOSED" | .stateReason = "NOT_PLANNED" | .projectItems.nodes = []'
  run "$SCRIPT" --repo acme/widgets --issue 7
  [ "$status" -eq 0 ]
  [ "$output" = "#7 not on the board" ]
  [ "$(calls)" = "$(printf '%s\n' "$LOOKUP" "$(q_issue 7)")" ]
}

@test "the archived item of a reopened issue is restored, then its Status is set (#3621)" {
  make_issue 7 '.projectItems.nodes[1].isArchived = true'
  run "$SCRIPT" --repo acme/widgets --issue 7
  [ "$status" -eq 0 ]
  [ "$output" = "#7 To analyse" ]
  [ "$(tail -n 5 "$GH_DIR/log" | head -n 2)" = "$(printf '%s\n' 'api graphql -f query=<unarchive> -f p=PVT_1 -f i=PVTI_7' "$(q_status PVTI_7 O_ta)")" ]
  contains "$(cat "$GH_DIR/query-unarchive")" 'unarchiveProjectV2Item(input: {projectId: $p, itemId: $i}) { item { id } }'
}

@test "every call re-derives the item from scratch: a second run makes the same calls (#3621)" {
  make_issue 7 '.closedByPullRequestsReferences.nodes = [{state: "OPEN"}]'
  run "$SCRIPT" --repo acme/widgets --issue 7
  cp "$GH_DIR/log" "$BATS_TEST_TMPDIR/first"
  : > "$GH_DIR/log"
  run "$SCRIPT" --repo acme/widgets --issue 7
  [ "$output" = "#7 In progress" ]
  [ "$(calls)" = "$(cat "$BATS_TEST_TMPDIR/first")" ]
}

# --- Defined ----------------------------------------------------------------------

@test "an open type:feature asks feature-defined.zsh: exit 0 is Defined, exit 1 is not (#3621)" {
  make_issue 7 '.labels.nodes = [{name: "Type:Feature"}]'
  stub_defined "$BATS_TEST_TMPDIR/s" 0
  run "$SCRIPT" --repo acme/widgets --issue 7 --repo-dir /some/checkout
  [ "$output" = "#7 Defined" ]
  [ "$(cat "$GH_DIR/defined")" = "--repo-dir /some/checkout --issue 7" ]
  stub_defined "$BATS_TEST_TMPDIR/s" 1
  run "$SCRIPT" --repo acme/widgets --issue 7
  [ "$output" = "#7 To analyse" ]
  [ "$(tail -n 1 "$GH_DIR/defined")" = "--repo-dir . --issue 7" ]
  # the type label sets no Work type: with no grooming facts all three are cleared (#3793)
  [ "$(tail -n 3 "$GH_DIR/log")" = "$(q_clears PVTI_7)" ]
}

@test "a Defined check that cannot complete is exit 3; a closed feature is never checked (#3621)" {
  make_issue 7 '.labels.nodes = [{name: "type:feature"}]'
  stub_defined "$BATS_TEST_TMPDIR/s" 3
  run -3 "$SCRIPT" --repo acme/widgets --issue 7
  [ "$output" = "sync-board.zsh: the Defined check for #7 could not complete (exit 3): " ]
  rm -f "$GH_DIR/defined"
  make_issue 7 '.labels.nodes = [{name: "type:feature"}] | .state = "CLOSED" | .stateReason = "COMPLETED"'
  run "$SCRIPT" --repo acme/widgets --issue 7
  [ "$output" = "#7 Done" ]
  [ ! -e "$GH_DIR/defined" ]
}

@test "a copy under development/scripts/board/ finds feature-defined.zsh in ../product/ (#3621)" {
  local dev="$BATS_TEST_TMPDIR/development/scripts"
  mkdir -p "$dev/board"
  cp "$BATS_TEST_TMPDIR/s/sync-board.zsh" "$BATS_TEST_TMPDIR/s/board-status.zsh" "$dev/board/"
  stub_defined "$dev/product" 0
  stub_facts "$dev/product"
  make_issue 7 '.labels.nodes = [{name: "type:feature"}]'
  make_groom 7 .
  run "$dev/board/sync-board.zsh" --repo acme/widgets --issue 7
  [ "$output" = "#7 Defined" ]
  [ "$(cat "$GH_DIR/facts")" = "read --repo acme/widgets --issue 7" ]
}

# --- --all ------------------------------------------------------------------------

@test "--all syncs the open issues and the board's unarchived items of this repo, each once, in order (#3621)" {
  echo '[{"number": 9}, {"number": 3}]' > "$FIX/list.json"
  printf '%s\n' \
    '{"data":{"node":{"items":{"nodes":[{"isArchived":false,"content":{"number":3,"repository":{"nameWithOwner":"acme/widgets"}}},{"isArchived":true,"content":{"number":11,"repository":{"nameWithOwner":"acme/widgets"}}}]}}}}' \
    '{"data":{"node":{"items":{"nodes":[{"isArchived":false,"content":{"number":12,"repository":{"nameWithOwner":"acme/widgets"}}},{"isArchived":false,"content":{"number":4,"repository":{"nameWithOwner":"acme/other"}}},{"isArchived":false,"content":{}}]}}}}' \
    > "$FIX/items.json"
  make_issue 3 .; make_issue 9 .
  make_issue 12 '.state = "CLOSED" | .stateReason = "COMPLETED"'
  run "$SCRIPT" --repo acme/widgets --all
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf '%s\n' '#3 To analyse' '#9 To analyse' '#12 Done')" ]
  [ "$(sed -n 2p "$GH_DIR/log")" = 'issue list --repo acme/widgets --state open --limit 10000 --json number' ]
  [ "$(sed -n 3p "$GH_DIR/log")" = 'api graphql --paginate -f query=<items> -f p=PVT_1' ]
  contains "$(cat "$GH_DIR/query-items")" 'nodes { isArchived content { ... on Issue { number repository { nameWithOwner } } } }'
  contains "$(cat "$GH_DIR/query-items")" 'items(first: 100, after: $endCursor) {'
  contains "$(cat "$GH_DIR/query-items")" 'pageInfo { hasNextPage endCursor }'
}

@test "--all with no open issue and no unarchived item of this repo syncs nothing and prints nothing (#3621)" {
  echo '[]' > "$FIX/list.json"
  echo '{"data":{"node":{"items":{"nodes":[{"isArchived":true,"content":{"number":11,"repository":{"nameWithOwner":"acme/widgets"}}}]}}}}' \
    > "$FIX/items.json"
  run "$SCRIPT" --repo acme/widgets --all
  [ "$status" -eq 0 ]
  [ "$output" = "" ]
  [ "$(wc -l < "$GH_DIR/log")" -eq 3 ]
}

# --- --repo spelling ----------------------------------------------------------------

@test "--repo in another case takes the repository's own spelling from the lookup, for the board, its items and every line (#3621)" {
  jq '.data.repository.nameWithOwner = "acme/widgets"' "$FIX/projects.json" > "$FIX/p" && mv "$FIX/p" "$FIX/projects.json"
  run "$SCRIPT" --repo ACME/Widgets --issue 7
  [ "$status" -eq 0 ]
  [ "$output" = "#7 To analyse" ]
  [ "$(calls)" = "$(printf '%s\n' 'api graphql -f query=<projects> -f owner=ACME -f name=Widgets' "$(q_issue 7)" "$(q_status PVTI_7 O_ta)" "$(q_clears PVTI_7)")" ]
  contains "$(cat "$GH_DIR/query-projects")" 'repository(owner: $owner, name: $name) { nameWithOwner projectsV2(first: 100)'
  # --all keeps the board's items of this repository whatever their spelling
  echo '[]' > "$FIX/list.json"
  echo '{"data":{"node":{"items":{"nodes":[{"isArchived":false,"content":{"number":3,"repository":{"nameWithOwner":"Acme/WIDGETS"}}},{"isArchived":false,"content":{"number":4,"repository":{"nameWithOwner":"acme/gadgets"}}}]}}}}' \
    > "$FIX/items.json"
  make_issue 3 .
  run "$SCRIPT" --repo ACME/Widgets --all
  [ "$status" -eq 0 ]
  [ "$output" = "#3 To analyse" ]
  # a failure names the repository's own spelling
  GH_FAIL=status run -3 "$SCRIPT" --repo ACME/Widgets --issue 7
  [ "$output" = "sync-board.zsh: gh status of #7 failed for acme/widgets: HTTP 502: Bad Gateway" ]
}

@test "--repo stays as typed when the lookup gives no spelling, or one that is another repository (#3621)" {
  run -5 "$SCRIPT" --repo ACME/Widgets --issue 7
  [ "$output" = "sync-board.zsh: no open project titled 'Widgets board' is linked to ACME/Widgets; create it with the development plugin's create-board.zsh --repo ACME/Widgets" ]
  jq '.data.repository.nameWithOwner = "acme/gadgets"' "$FIX/projects.json" > "$FIX/p" && mv "$FIX/p" "$FIX/projects.json"
  : > "$GH_DIR/log"
  run "$SCRIPT" --repo acme/widgets --issue 7
  [ "$status" -eq 0 ]
  [ "$output" = "#7 To analyse" ]
  [ "$(sed -n 2p "$GH_DIR/log")" = "$(q_issue 7)" ]
}

@test "--all refuses an issue list or an item list it cannot read, exit 3 (#3621)" {
  local raw
  for raw in '[{"number":1}] [{"number":2}]' '{"number":1}' '[{"number":"1"}]'; do
    GH_RAW=list GH_RAW_TEXT="$raw" run -3 "$SCRIPT" --repo acme/widgets --all
    [ "$output" = "sync-board.zsh: gh issue list answered with no single JSON list of issues" ]
  done
  echo '[]' > "$FIX/list.json"
  for raw in '{"data":{"node":null}}' ''; do
    GH_RAW=items GH_RAW_TEXT="$raw" run -3 "$SCRIPT" --repo acme/widgets --all
    [ "$output" = "sync-board.zsh: gh project items answered with no item list for 'widgets board'" ]
  done
  GH_FAIL=items run -3 "$SCRIPT" --repo acme/widgets --all
  [ "$output" = "sync-board.zsh: gh project items failed for acme/widgets: HTTP 502: Bad Gateway" ]
}

# --- exit 4 and 5 -----------------------------------------------------------------

@test "exit 4: no project scope names gh auth refresh, on the lookup and on a write (#3621)" {
  GH_SCOPE=projects run -4 "$SCRIPT" --repo acme/widgets --issue 7
  [ "$output" = "sync-board.zsh: the gh token lacks the project scope; run: gh auth refresh -h github.com -s project" ]
  GH_SCOPE=status run -4 "$SCRIPT" --repo acme/widgets --issue 7
  ends_with "$output" "gh auth refresh -h github.com -s project"
}

@test "exit 4: each scope signal alone is recognised, the error type on stdout included, a scope word in the reply's data not (#3621)" {
  GH_SCOPE=projects GH_SCOPE_OUT='{"errors":[{"type":"INSUFFICIENT_SCOPES"}]}' GH_SCOPE_ERR='gh: exit status 1' \
    run -4 "$SCRIPT" --repo acme/widgets --issue 7
  [ "$output" = "sync-board.zsh: the gh token lacks the project scope; run: gh auth refresh -h github.com -s project" ]
  GH_SCOPE=projects GH_SCOPE_ERR='GraphQL: this query needs required scopes the token lacks' \
    run -4 "$SCRIPT" --repo acme/widgets --issue 7
  GH_SCOPE=projects GH_SCOPE_ERR='HTTP 403: the field needs read:project' \
    run -4 "$SCRIPT" --repo acme/widgets --issue 7
  GH_SCOPE=projects GH_SCOPE_ERR='HTTP 403: Forbidden' run -3 "$SCRIPT" --repo acme/widgets --issue 7
  [ "$output" = "sync-board.zsh: gh project lookup failed for acme/widgets: HTTP 403: Forbidden" ]
  GH_SCOPE=projects GH_SCOPE_OUT='{"data":{"body":"needs read:project"},"errors":[{"type":"NOT_FOUND"}]}' GH_SCOPE_ERR='HTTP 404: Not Found' \
    run -3 "$SCRIPT" --repo acme/widgets --issue 7
  [ "$output" = "sync-board.zsh: gh project lookup failed for acme/widgets: HTTP 404: Not Found" ]
}

@test "exit 5: no open '<name> board' linked to the repository names create-board.zsh (#3621)" {
  jq '.data.repository.projectsV2.nodes |= map(select(.id != "PVT_1"))' "$FIX/projects.json" > "$FIX/p" && mv "$FIX/p" "$FIX/projects.json"
  run -5 "$SCRIPT" --repo acme/widgets --issue 7
  [ "$output" = "sync-board.zsh: no open project titled 'widgets board' is linked to acme/widgets; create it with the development plugin's create-board.zsh --repo acme/widgets" ]
  [ "$(wc -l < "$GH_DIR/log")" -eq 1 ]
  echo '{"data":{"repository":{"projectsV2":{"nodes":[]}}}}' > "$FIX/projects.json"
  run -5 "$SCRIPT" --repo acme/widgets --all
}

# --- exit 3 -----------------------------------------------------------------------

@test "exit 3: a failed gh call names it and its first stderr line (#3621)" {
  GH_FAIL=projects run -3 "$SCRIPT" --repo acme/widgets --issue 7
  [ "$output" = "sync-board.zsh: gh project lookup failed for acme/widgets: HTTP 502: Bad Gateway" ]
  GH_FAIL=status run -3 "$SCRIPT" --repo acme/widgets --issue 7
  [ "$output" = "sync-board.zsh: gh status of #7 failed for acme/widgets: HTTP 502: Bad Gateway" ]
}

@test "exit 3: an answer that is empty, garbled or two JSON documents is refused (#3621)" {
  local raw
  for raw in '' 'not json' '{"data":{}} {"data":{}}' '[1]'; do
    GH_RAW=projects GH_RAW_TEXT="$raw" run -3 "$SCRIPT" --repo acme/widgets --issue 7
    [ "$output" = "sync-board.zsh: gh project lookup answered with no single JSON object" ]
  done
  GH_RAW=projects GH_RAW_TEXT='{"data":{"repository":null}}' run -3 "$SCRIPT" --repo acme/widgets --issue 7
  [ "$output" = "sync-board.zsh: gh project lookup answered with no project list for acme/widgets" ]
  make_issue 8 '.projectItems.nodes = []'
  GH_RAW=add GH_RAW_TEXT='{"data":{}}' run -3 "$SCRIPT" --repo acme/widgets --issue 8
  [ "$output" = "sync-board.zsh: gh add of #8 answered with no item id" ]
}

@test "exit 3: an issue that does not exist, a board with no Status field or no option the rule named (#3621)" {
  run -3 "$SCRIPT" --repo acme/widgets --issue 99
  [ "$output" = "sync-board.zsh: no issue #99 in acme/widgets" ]
  echo '{"data":{"repository":{"issue":null}}}' > "$FIX/issue-98.json"
  run -3 "$SCRIPT" --repo acme/widgets --issue 98
  [ "$output" = "sync-board.zsh: no issue #98 in acme/widgets" ]
  jq '.data.repository.projectsV2.nodes[2].field.options |= map(select(.name != "To analyse"))' "$FIX/projects.json" > "$FIX/p" && mv "$FIX/p" "$FIX/projects.json"
  run -3 "$SCRIPT" --repo acme/widgets --issue 7
  [ "$output" = "sync-board.zsh: the board's Status field has no option 'To analyse'" ]
  jq '.data.repository.projectsV2.nodes[2].field = null' "$FIX/projects.json" > "$FIX/p" && mv "$FIX/p" "$FIX/projects.json"
  run -3 "$SCRIPT" --repo acme/widgets --issue 7
  [ "$output" = "sync-board.zsh: the board 'widgets board' has no single-select Status field" ]
}

@test "exit 3: a missing sibling script, gh or jq, before any gh call (#3621)" {
  mv "$BATS_TEST_TMPDIR/s/groom-facts.zsh" "$BATS_TEST_TMPDIR/groom-facts.zsh"
  run -3 "$SCRIPT" --repo acme/widgets --issue 7
  [ "$output" = "sync-board.zsh: groom-facts.zsh is missing beside sync-board.zsh and in $(cd "$BATS_TEST_TMPDIR" && pwd -P)/product" ]
  mv "$BATS_TEST_TMPDIR/groom-facts.zsh" "$BATS_TEST_TMPDIR/s/groom-facts.zsh"
  rm "$BATS_TEST_TMPDIR/s/feature-defined.zsh"
  run -3 "$SCRIPT" --repo acme/widgets --issue 7
  [ "$output" = "sync-board.zsh: feature-defined.zsh is missing beside sync-board.zsh and in $(cd "$BATS_TEST_TMPDIR" && pwd -P)/product" ]
  rm "$BATS_TEST_TMPDIR/s/board-status.zsh"
  run -3 "$SCRIPT" --repo acme/widgets --issue 7
  [ "$output" = "sync-board.zsh: board-status.zsh is missing beside sync-board.zsh" ]
  local bare="$BATS_TEST_TMPDIR/bare"
  mkdir -p "$bare"
  PATH="$bare" run -3 /bin/zsh "$SCRIPT" --repo acme/widgets --issue 7
  [ "$output" = "sync-board.zsh: gh is not on PATH" ]
  ln -s "$BIN/gh" "$bare/gh"
  PATH="$bare" run -3 /bin/zsh "$SCRIPT" --repo acme/widgets --issue 7
  [ "$output" = "sync-board.zsh: jq is not on PATH" ]
  [ ! -e "$GH_DIR/log" ]
}

@test "exit 3: an issue answer whose facts jq cannot read is refused (#3621)" {
  make_issue 7 '.labels = null'
  run -3 "$SCRIPT" --repo acme/widgets --issue 7
  [ "$output" = "sync-board.zsh: gh issue #7 answered with facts jq cannot read" ]
  [ "$(calls)" = "$(printf '%s\n' "$LOOKUP" "$(q_issue 7)")" ]
}

@test "exit 3: facts the rule refuses name board-status.zsh's own line (#3621)" {
  make_issue 7 '.subIssuesSummary = null'
  run -3 "$SCRIPT" --repo acme/widgets --issue 7
  [ "$output" = "sync-board.zsh: board-status.zsh refused the facts of #7: board-status.zsh: sub_issues_total and sub_issues_closed must be non-negative integers" ]
}

# --- Work type, Size and Lane (#3793) ---------------------------------------------------

@test "Work type, Size and Lane are set from the groom/v1 facts, after Status, from groom-facts.zsh read (#3793)" {
  make_groom 7 .
  run "$SCRIPT" --repo acme/widgets --issue 7
  [ "$status" -eq 0 ]
  [ "$output" = "#7 To analyse" ]
  [ "$(calls)" = "$(printf '%s\n' "$LOOKUP" "$(q_issue 7)" "$(q_status PVTI_7 O_ta)" \
    "$(q_set PVTI_7 F_type O_feat)" "$(q_set PVTI_7 F_size O_m)" "$(q_lane PVTI_7 acme/widgets)")" ]
  [ "$(cat "$GH_DIR/facts")" = "read --repo acme/widgets --issue 7" ]
  local q
  q="$(cat "$GH_DIR/query-text")"
  contains "$q" 'updateProjectV2ItemFieldValue(input: {projectId: $p, itemId: $i, fieldId: $f,'
  contains "$q" 'value: {text: $t}}) { projectV2Item { id } }'
  q="$(cat "$GH_DIR/query-status")"
  contains "$q" 'updateProjectV2ItemFieldValue(input: {projectId: $p, itemId: $i, fieldId: $f,'
  contains "$q" 'value: {singleSelectOptionId: $o}}) { projectV2Item { id } }'
  local t s
  for t in feature:O_feat enabler:O_enab bug:O_bug idea:O_idea; do
    for s in S:O_s M:O_m L:O_l XL:O_xl; do
      make_groom 7 ".type = \"${t%%:*}\" | .rests_on = [] | .estimate.size = \"${s%%:*}\""
      : > "$GH_DIR/log"
      run "$SCRIPT" --repo acme/widgets --issue 7
      [ "$status" -eq 0 ]
      [ "$(tail -n 3 "$GH_DIR/log" | head -n 2)" = "$(printf '%s\n' "$(q_set PVTI_7 F_type "${t#*:}")" "$(q_set PVTI_7 F_size "${s#*:}")")" ]
    done
  done
}

@test "with no grooming facts all three are cleared; an absent fact clears only its own field (#3793)" {
  run "$SCRIPT" --repo acme/widgets --issue 7
  [ "$status" -eq 0 ]
  [ "$(tail -n 3 "$GH_DIR/log")" = "$(q_clears PVTI_7)" ]
  contains "$(cat "$GH_DIR/query-clear")" 'clearProjectV2ItemFieldValue(input: {projectId: $p, itemId: $i, fieldId: $f}) { projectV2Item { id } }'
  make_groom 7 '.type = null | .rests_on = []'
  : > "$GH_DIR/log"
  run "$SCRIPT" --repo acme/widgets --issue 7
  [ "$status" -eq 0 ]
  [ "$(tail -n 3 "$GH_DIR/log")" = "$(printf '%s\n' "$(q_clear PVTI_7 F_type)" "$(q_set PVTI_7 F_size O_m)" "$(q_lane PVTI_7 acme/widgets)")" ]
}

@test "Lane follows the lane rule: a plugin repo's own plugins in touches order, joined by \", \"; otherwise touches.repo (#3793)" {
  plugin_repo
  make_groom 7 '.estimate.touches.plugins = ["product", "development"]'
  run "$SCRIPT" --repo acme/widgets --issue 7
  [ "$status" -eq 0 ]
  [ "$(tail -n 1 "$GH_DIR/log")" = "$(q_lane PVTI_7 'product, development')" ]
  make_groom 7 .
  run "$SCRIPT" --repo acme/widgets --issue 7
  [ "$(tail -n 1 "$GH_DIR/log")" = "$(q_lane PVTI_7 product)" ]
  make_groom 7 '.estimate.touches.plugins = ["product", "development", "product"]'
  run "$SCRIPT" --repo acme/widgets --issue 7
  [ "$(tail -n 1 "$GH_DIR/log")" = "$(q_lane PVTI_7 'product, development')" ]
  # a plugin repo matched without regard to case
  make_groom 7 '.estimate.touches.repo = "Acme/Widgets"'
  run "$SCRIPT" --repo acme/widgets --issue 7
  [ "$(tail -n 1 "$GH_DIR/log")" = "$(q_lane PVTI_7 product)" ]
  # no plugin named: the repository is the lane
  make_groom 7 '.estimate.touches.plugins = []'
  run "$SCRIPT" --repo acme/widgets --issue 7
  [ "$(tail -n 1 "$GH_DIR/log")" = "$(q_lane PVTI_7 acme/widgets)" ]
  # another repository: that repository is the lane, whatever plugins it names
  make_groom 7 '.estimate.touches = {repo: "acme/gadgets", plugins: ["orders"]}'
  run "$SCRIPT" --repo acme/widgets --issue 7
  [ "$(tail -n 1 "$GH_DIR/log")" = "$(q_lane PVTI_7 acme/gadgets)" ]
  # not a plugin repo: the repository is the lane, whatever plugins it names
  jq '.data.repository.marketplace = null' "$FIX/projects.json" > "$FIX/p" && mv "$FIX/p" "$FIX/projects.json"
  make_groom 7 '.estimate.touches.plugins = ["product", "development"]'
  run "$SCRIPT" --repo acme/widgets --issue 7
  [ "$(tail -n 1 "$GH_DIR/log")" = "$(q_lane PVTI_7 acme/widgets)" ]
}

@test "a board lacking Work type, Size or Lane gets each created before the first issue, and the new ids are used (#3793)" {
  jq '.data.repository.projectsV2.nodes[2].fields.nodes |= map(select(.name == "Status"))' "$FIX/projects.json" > "$FIX/p" && mv "$FIX/p" "$FIX/projects.json"
  jq -n '{data: {createProjectV2Field: {projectV2Field: {id: "N_type", name: "Work type", dataType: "SINGLE_SELECT",
    options: [{id: "NO_feat", name: "Feature"}, {id: "NO_enab", name: "Enabler"}, {id: "NO_bug", name: "Bug"}, {id: "NO_idea", name: "Idea"}]}}}}' > "$FIX/create-Work type.json"
  jq -n '{data: {createProjectV2Field: {projectV2Field: {id: "N_size", name: "Size", dataType: "SINGLE_SELECT",
    options: [{id: "NO_s", name: "S"}, {id: "NO_m", name: "M"}, {id: "NO_l", name: "L"}, {id: "NO_xl", name: "XL"}]}}}}' > "$FIX/create-Size.json"
  jq -n '{data: {createProjectV2Field: {projectV2Field: {id: "N_lane", name: "Lane", dataType: "TEXT"}}}}' > "$FIX/create-Lane.json"
  make_groom 7 .
  run "$SCRIPT" --repo acme/widgets --issue 7
  [ "$status" -eq 0 ]
  [ "$output" = "#7 To analyse" ]
  [ "$(calls)" = "$(printf '%s\n' "$LOOKUP" 'api graphql --input <create:Work type>' 'api graphql --input <create:Size>' \
    'api graphql --input <create:Lane>' "$(q_issue 7)" "$(q_status PVTI_7 O_ta)" \
    'api graphql -f query=<status> -f p=PVT_1 -f i=PVTI_7 -f f=N_type -f o=NO_feat' \
    'api graphql -f query=<status> -f p=PVT_1 -f i=PVTI_7 -f f=N_size -f o=NO_m' \
    'api graphql -f query=<text> -f p=PVT_1 -f i=PVTI_7 -f f=N_lane -f t=acme/widgets')" ]
  [ "$(jq -c '.variables' "$GH_DIR/create-Work type")" = '{"p":"PVT_1","n":"Work type","d":"SINGLE_SELECT","o":[{"name":"Feature","color":"BLUE","description":""},{"name":"Enabler","color":"PURPLE","description":""},{"name":"Bug","color":"RED","description":""},{"name":"Idea","color":"YELLOW","description":""}]}' ]
  [ "$(jq -c '.variables' "$GH_DIR/create-Size")" = '{"p":"PVT_1","n":"Size","d":"SINGLE_SELECT","o":[{"name":"S","color":"GREEN","description":""},{"name":"M","color":"YELLOW","description":""},{"name":"L","color":"ORANGE","description":""},{"name":"XL","color":"RED","description":""}]}' ]
  [ "$(jq -c '.variables' "$GH_DIR/create-Lane")" = '{"p":"PVT_1","n":"Lane","d":"TEXT"}' ]
  contains "$(jq -r '.query' "$GH_DIR/create-Lane")" 'createProjectV2Field(input: {projectId: $p, name: $n, dataType: $d, singleSelectOptions: $o})'
  contains "$(jq -r '.query' "$GH_DIR/create-Work type")" 'mutation($p: ID!, $n: String!, $d: ProjectV2CustomFieldType!, $o: [ProjectV2SingleSelectFieldOptionInput!]) {'
  contains "$(jq -r '.query' "$GH_DIR/create-Work type")" 'projectV2Field { ... on ProjectV2FieldCommon { id name dataType }'
  contains "$(jq -r '.query' "$GH_DIR/create-Work type")" '... on ProjectV2SingleSelectField { options { id name } } } } }'
  # only the missing one is created; --all with nothing to sync still creates it
  jq '.data.repository.projectsV2.nodes[2].fields.nodes += [{id: "F_type", name: "Work type", dataType: "SINGLE_SELECT", options: []},
    {id: "F_size", name: "Size", dataType: "SINGLE_SELECT", options: []}]' "$FIX/projects.json" > "$FIX/p" && mv "$FIX/p" "$FIX/projects.json"
  echo '[]' > "$FIX/list.json"
  echo '{"data":{"node":{"items":{"nodes":[]}}}}' > "$FIX/items.json"
  : > "$GH_DIR/log"
  run "$SCRIPT" --repo acme/widgets --all
  [ "$status" -eq 0 ]
  [ "$output" = "" ]
  [ "$(sed -n 2p "$GH_DIR/log")" = 'api graphql --input <create:Lane>' ]
  [ "$(wc -l < "$GH_DIR/log")" -eq 4 ]
}

@test "the sync never sends a field create named Type: a fresh board, or one holding a Type field, gets Work type, from product's copy and development's (#3846, #3847)" {
  local orig="$FIX/projects.orig" f s dev="$BATS_TEST_TMPDIR/development/scripts"
  # development's own copy, beside board-status.zsh, with the stubs in ../product/
  mkdir -p "$dev/board"
  cp "$REPO_ROOT/development/scripts/board/sync-board.zsh" "$REPO_ROOT/development/scripts/board/board-status.zsh" "$dev/board/"
  stub_defined "$dev/product" 1
  stub_facts "$dev/product"
  cp "$FIX/projects.json" "$orig"
  jq -n '{data: {createProjectV2Field: {projectV2Field: {id: "N_type", name: "Work type", dataType: "SINGLE_SELECT",
    options: [{id: "NO_feat", name: "Feature"}, {id: "NO_enab", name: "Enabler"}, {id: "NO_bug", name: "Bug"}, {id: "NO_idea", name: "Idea"}]}}}}' > "$FIX/create-Work type.json"
  jq -n '{data: {createProjectV2Field: {projectV2Field: {id: "N_size", name: "Size", dataType: "SINGLE_SELECT",
    options: [{id: "NO_s", name: "S"}, {id: "NO_m", name: "M"}, {id: "NO_l", name: "L"}, {id: "NO_xl", name: "XL"}]}}}}' > "$FIX/create-Size.json"
  jq -n '{data: {createProjectV2Field: {projectV2Field: {id: "N_lane", name: "Lane", dataType: "TEXT"}}}}' > "$FIX/create-Lane.json"
  make_groom 7 '.type = "bug" | .rests_on = []'
  # a fresh board with only Status; then one whose type field is still named Type
  for s in "$SCRIPT" "$dev/board/sync-board.zsh"; do
    for f in '. |= map(select(.name == "Status"))' \
      'map(if .name == "Work type" then .name = "Type" else . end)'; do
      jq ".data.repository.projectsV2.nodes[2].fields.nodes |= ($f)" "$orig" > "$FIX/projects.json"
      rm -f "$GH_DIR"/create-*
      : > "$GH_DIR/log"
      run "$s" --repo acme/widgets --issue 7
      [ "$status" -eq 0 ]
      [ "$output" = "#7 To analyse" ]
      [ "$(grep -c '<create:Work type>' "$GH_DIR/log")" -eq 1 ]
      run grep -c '<create:Type>' "$GH_DIR/log"
      [ "$output" = 0 ]
      [ ! -e "$GH_DIR/create-Type" ]
      run jq -s 'map(.variables.n) | index("Type")' "$GH_DIR"/create-*
      [ "$output" = null ]
      contains "$(calls)" 'api graphql -f query=<status> -f p=PVT_1 -f i=PVTI_7 -f f=N_type -f o=NO_bug'
    done
  done
}

@test "Status is unchanged by the facts: the same results with and without them, and an archive reads no facts (#3793)" {
  local u with without
  for u in '.' '.closedByPullRequestsReferences.nodes = [{state: "OPEN"}]' '.closedByPullRequestsReferences.nodes = [{state: "MERGED"}]' \
    '.subIssuesSummary = {total: 2, completed: 2}' '.body = "\"schema\": \"story-spec/v1\""' \
    '.state = "CLOSED" | .stateReason = "COMPLETED"' '.labels.nodes = [{name: "needs-refinement"}] | .body = "\"schema\": \"story-spec/v1\""'; do
    make_issue 7 "$u"
    rm -f "$FIX/groom-7.json"
    run "$SCRIPT" --repo acme/widgets --issue 7
    without="$output"
    make_groom 7 '.type = "bug" | .rests_on = [] | .estimate.size = "XL"'
    run "$SCRIPT" --repo acme/widgets --issue 7
    with="$output"
    [ "$status" -eq 0 ]
    [ "$with" = "$without" ]
  done
  rm -f "$GH_DIR/facts"
  make_issue 7 '.state = "CLOSED" | .stateReason = "NOT_PLANNED"'
  run "$SCRIPT" --repo acme/widgets --issue 7
  [ "$output" = "#7 archive" ]
  [ ! -e "$GH_DIR/facts" ]
  make_issue 7 '.state = "CLOSED" | .stateReason = "COMPLETED" | .projectItems.nodes = []'
  run "$SCRIPT" --repo acme/widgets --issue 7
  [ "$output" = "#7 not on the board" ]
  [ ! -e "$GH_DIR/facts" ]
}

@test "exit 3: facts groom-facts.zsh cannot read change nothing on the board (#3793)" {
  make_groom 7 .
  GROOM_EXIT=3 run -3 "$SCRIPT" --repo acme/widgets --issue 7
  [ "$output" = "sync-board.zsh: the grooming facts of #7 could not be read (exit 3): groom-facts.zsh: acme/widgets#7 has 2 facts comments: 11, 12" ]
  [ "$(calls)" = "$(printf '%s\n' "$LOOKUP" "$(q_issue 7)")" ]
  : > "$GH_DIR/log"
  make_issue 7 '.projectItems.nodes = []'
  GROOM_EXIT=2 run -3 "$SCRIPT" --repo acme/widgets --issue 7
  [ "$(calls)" = "$(printf '%s\n' "$LOOKUP" "$(q_issue 7)")" ]
  make_issue 7 .
  echo 'not json' > "$FIX/groom-7.json"
  run -3 "$SCRIPT" --repo acme/widgets --issue 7
  [ "$output" = "sync-board.zsh: the grooming facts of #7 are not a groom/v1 block jq can read" ]
}

@test "exit 3: a Work type, Size or Lane field of another kind, one lacking the option the facts named, a creation with no id (#3793)" {
  local orig="$FIX/projects.orig"
  cp "$FIX/projects.json" "$orig"
  jq '(.data.repository.projectsV2.nodes[2].fields.nodes[] | select(.name == "Lane")).dataType = "SINGLE_SELECT"' "$orig" > "$FIX/projects.json"
  run -3 "$SCRIPT" --repo acme/widgets --issue 7
  [ "$output" = "sync-board.zsh: the board's Lane field is not a text field" ]
  jq '(.data.repository.projectsV2.nodes[2].fields.nodes[] | select(.name == "Work type")).dataType = "TEXT"' "$orig" > "$FIX/projects.json"
  run -3 "$SCRIPT" --repo acme/widgets --issue 7
  [ "$output" = "sync-board.zsh: the board's Work type field is not a single-select field" ]
  jq '(.data.repository.projectsV2.nodes[2].fields.nodes[] | select(.name == "Size")).options |= map(select(.name != "XL"))' "$orig" > "$FIX/projects.json"
  make_groom 7 '.estimate.size = "XL"'
  run -3 "$SCRIPT" --repo acme/widgets --issue 7
  [ "$output" = "sync-board.zsh: the board's Size field has no option 'XL'" ]
  jq '.data.repository.projectsV2.nodes[2].fields.nodes |= map(select(.name != "Work type"))' "$orig" > "$FIX/projects.json"
  echo '{"data":{"createProjectV2Field":{"projectV2Field":{}}}}' > "$FIX/create-Work type.json"
  run -3 "$SCRIPT" --repo acme/widgets --issue 7
  [ "$output" = "sync-board.zsh: gh creation of the Work type field answered with no field id" ]
  GH_FAIL=create run -3 "$SCRIPT" --repo acme/widgets --issue 7
  [ "$output" = "sync-board.zsh: gh creation of the Work type field failed for acme/widgets: HTTP 502: Bad Gateway" ]
}

# --- usage ------------------------------------------------------------------------

@test "usage errors exit 2 before any gh call (#3621)" {
  run -2 "$SCRIPT" --issue 7
  [ "${lines[0]}" = "sync-board.zsh: --repo must be <owner/name>" ]
  [ "${lines[1]}" = "usage: sync-board.zsh --repo <owner/name> (--issue <N> | --all) [--repo-dir <dir>]" ]
  run -2 "$SCRIPT" --repo acme --issue 7
  [ "${lines[0]}" = "sync-board.zsh: --repo must be <owner/name>" ]
  run -2 "$SCRIPT" --repo 'acme/wid gets' --issue 7
  run -2 "$SCRIPT" --repo acme/widgets
  [ "${lines[0]}" = "sync-board.zsh: give exactly one of --issue and --all" ]
  run -2 "$SCRIPT" --repo acme/widgets --issue 7 --all
  [ "${lines[0]}" = "sync-board.zsh: give exactly one of --issue and --all" ]
  run -2 "$SCRIPT" --repo acme/widgets --issue 07
  [ "${lines[0]}" = "sync-board.zsh: --issue must be a positive integer" ]
  run -2 "$SCRIPT" --repo acme/widgets --issue
  [ "${lines[0]}" = "sync-board.zsh: --issue needs a value" ]
  run -2 "$SCRIPT" --repo acme/widgets --all --repo-dir ''
  [ "${lines[0]}" = "sync-board.zsh: --repo-dir needs a value" ]
  run -2 "$SCRIPT" --repo acme/widgets --all --force
  [ "${lines[0]}" = "sync-board.zsh: unknown argument: --force" ]
  [ ! -e "$GH_DIR/log" ]
}
