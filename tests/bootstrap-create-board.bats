#!/usr/bin/env bats
#
# create-board.zsh (#3622, epic #3196): bootstrap creates, or reuses, the
# repository's board through the GraphQL API and fills it from issue state. A
# stub `gh` answers from fixtures and logs every call, its GraphQL query
# replaced by the query's kind, so no test reaches GitHub. The script runs from
# a copy beside a stub sync-board.zsh. The second half pins development's
# byte-identical copies of the board and product scripts, sync-board.zsh once
# its Work type rename is undone (#3846), and the docs.

bats_require_minimum_version 1.5.0

load assertions

setup() {
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  BIN="$BATS_TEST_TMPDIR/bin"
  GH_DIR="$BATS_TEST_TMPDIR/gh"
  FIX="$BATS_TEST_TMPDIR/fix"
  S="$BATS_TEST_TMPDIR/s"
  mkdir -p "$BIN" "$GH_DIR" "$FIX" "$S"
  export GH_DIR FIX
  cp "$REPO_ROOT/development/scripts/board/create-board.zsh" "$S/"
  SCRIPT="$S/create-board.zsh"
  stub_sync 0
  stub_gh
  # a repository with no board: a closed one and another title only
  jq -n '{data: {repository: {id: "R_1", nameWithOwner: "acme/widgets", owner: {id: "U_1"},
    projectsV2: {nodes: [{id: "PVT_x", title: "widgets board", closed: true},
                         {id: "PVT_o", title: "other board", closed: false}]}}}}' > "$FIX/lookup.json"
  echo '{"data":{"createProjectV2":{"projectV2":{"id":"PVT_new"}}}}' > "$FIX/create.json"
  # a new project: GitHub's default Status options and its default view
  jq -n '{data: {node: {field: {id: "F_1", options: [
    {id: "o_todo", name: "Todo"}, {id: "o_ip", name: "In Progress"}, {id: "o_done", name: "Done"}]},
    fields: {nodes: [{name: "Title", dataType: "TITLE"}, {name: "Status", dataType: "SINGLE_SELECT"}]},
    views: {nodes: [{id: "V_0", name: "View 1", layout: "TABLE_LAYOUT", filter: null}]}}}}' > "$FIX/read.json"
  six_options > "$FIX/options.json"
  readback V_Ideas_inbox 'Ideas inbox' TABLE_LAYOUT 'is:open label:"type:idea"'
  readback V_Backlog Backlog BOARD_LAYOUT 'is:open -label:"type:idea"'
  readback V_Epics Epics BOARD_LAYOUT 'is:open label:epic'
}

SIX='["To analyse","Defined","Ready","In progress","In test","Done"]'

# six_options [names-json] — the Status-options mutation's answer
six_options() {
  jq -n --argjson n "${1:-$SIX}" '{data: {updateProjectV2Field: {projectV2Field: {options: [$n[] | {name: .}]}}}}'
}

# readback <view id> <name> <layout> <filter> — the filter mutation's answer for that view
readback() {
  jq -n --arg n "$2" --arg l "$3" --arg q "$4" \
    '{data: {updateProjectV2View: {projectV2View: {name: $n, layout: $l, filter: $q}}}}' > "$FIX/filter-$1.json"
}

# stub_sync <exit> — a sync-board.zsh beside the script that logs its argv and exits <exit>
stub_sync() {
  printf '#!/bin/sh\necho "$@" >> "$GH_DIR/sync"\necho "#7 To analyse"\nexit %s\n' "$1" > "$S/sync-board.zsh"
}

# gh: one $GH_DIR/log line per call, its argv joined by spaces with the
# query=… argument replaced by query=<kind> and saved whole to
# $GH_DIR/query-<kind>; an --input file is logged as --input <options> and
# saved to $GH_DIR/input-options, unless it creates a field: then it is logged
# as --input <field NAME>, saved to $GH_DIR/input-field-NAME, and answered with
# $FIX/field-NAME.json, else with the field it asked for, id PVTF_NAME (its
# kind is field-NAME). It answers $FIX/<kind>.json (a view's
# creation answers its id, V_<name with _ for spaces>; a filter answers
# $FIX/filter-<view id>.json), else {"data":{}}. GH_FAIL=<kind> fails that
# call; GH_SCOPE=<kind> refuses it for want of the project scope, printing
# $GH_SCOPE_OUT (when set) on stdout and $GH_SCOPE_ERR (default: gh's message);
# GH_NO_VIEW_ID=1 makes a view's creation answer with no id.
stub_gh() {
  cat > "$BIN/gh" <<'EOF'
#!/bin/sh
kind=""; view=""; vname=""; line=""; next_input=0
for a in "$@"; do
  if [ "$next_input" = 1 ]; then
    if grep -q createProjectV2Field "$a"; then
      fn="$(jq -r '.variables.n' "$a")"
      cp "$a" "$GH_DIR/input-field-$fn"; kind="field-$fn"; a="<field $fn>"
      [ -f "$FIX/field-$fn.json" ] || jq '{data: {createProjectV2Field: {projectV2Field: ({id: ("PVTF_" + .variables.n),
        name: .variables.n, dataType: .variables.d} + if .variables.d == "SINGLE_SELECT"
        then {options: [.variables.o[] | {name}]} else {} end)}}}' "$GH_DIR/input-field-$fn" > "$GH_DIR/answer-$fn"
    else
      cp "$a" "$GH_DIR/input-options"; kind=options; a="<options>"
    fi
    next_input=0
  fi
  case "$a" in
    --input) next_input=1 ;;
    query=*)
      case "$a" in
        *createProjectV2View*) kind=view ;;
        *updateProjectV2View*) kind=filter ;;
        *createProjectV2*) kind=create ;;
        *"views(first"*) kind=read ;;
        *projectsV2*) kind=lookup ;;
      esac
      printf '%s\n' "${a#query=}" > "$GH_DIR/query-$kind"
      a="query=<$kind>" ;;
    v=*) view="${a#v=}" ;;
    n=*) vname="${a#n=}" ;;
  esac
  line="$line${line:+ }$a"
done
echo "$line" >> "$GH_DIR/log"
[ "${GH_SCOPE:-}" != "$kind" ] || {
  [ -z "${GH_SCOPE_OUT:-}" ] || printf '%s\n' "$GH_SCOPE_OUT"
  printf '%s\n' "${GH_SCOPE_ERR-GraphQL: Your token has not been granted the required scopes to execute this query. The 'projectsV2' field requires one of the following scopes: ['read:project'], but your token has only been granted the: ['repo'] scopes.}" >&2
  exit 1
}
[ "${GH_FAIL:-}" != "$kind" ] || { echo "HTTP 502: Bad Gateway" >&2; exit 1; }
if [ "$kind" = view ] && [ -n "${GH_NO_VIEW_ID:-}" ]; then
  echo '{"data":{"createProjectV2View":null}}'
  exit 0
fi
if [ "$kind" = view ]; then
  printf '{"data":{"createProjectV2View":{"projectV2View":{"id":"V_%s"}}}}\n' "$(printf '%s' "$vname" | tr ' ' _)"
  exit 0
fi
f="$FIX/$kind.json"; [ "$kind" = filter ] && f="$FIX/filter-$view.json"
case "$kind" in field-*) [ -f "$f" ] || f="$GH_DIR/answer-${kind#field-}" ;; esac
if [ -f "$f" ]; then cat "$f"; else echo '{"data":{}}'; fi
EOF
  chmod +x "$BIN/gh"
  export PATH="$BIN:$PATH"
}

calls() { cat "$GH_DIR/log"; }
LOOKUP='api graphql -f query=<lookup> -f owner=acme -f name=widgets'
q_read() { echo "api graphql -f query=<read> -f p=$1"; }
q_view() { echo "api graphql -f query=<view> -f p=$1 -f n=$2 -f l=$3"; }
q_filter() { echo "api graphql -f query=<filter> -f v=$1 -f q=$2"; }

# a board that is already complete: linked, six options, three filtered views
complete_board() {
  jq '.data.repository.projectsV2.nodes += [{id: "PVT_1", title: "widgets board", closed: false}]' \
    "$FIX/lookup.json" > "$FIX/l2" && mv "$FIX/l2" "$FIX/lookup.json"
  jq -n --argjson n "$SIX" '{data: {node: {field: {id: "F_1", options: [$n[] | {id: ("o_" + .), name: .}]},
    fields: {nodes: [{name: "Title", dataType: "TITLE"}, {name: "Status", dataType: "SINGLE_SELECT"},
      {name: "Type", dataType: "SINGLE_SELECT"}, {name: "Size", dataType: "SINGLE_SELECT"}, {name: "Lane", dataType: "TEXT"}]},
    views: {nodes: [
      {id: "V_i", name: "Ideas inbox", layout: "TABLE_LAYOUT", filter: "is:open label:\"type:idea\""},
      {id: "V_b", name: "Backlog", layout: "BOARD_LAYOUT", filter: "is:open -label:\"type:idea\""},
      {id: "V_e", name: "Epics", layout: "BOARD_LAYOUT", filter: "is:open label:epic"}]}}}}' > "$FIX/read.json"
}

# --- creation ---------------------------------------------------------------------

@test "creation: no linked board, so it creates and links one, sets the six options in order, creates the three views, then syncs (#3622)" {
  run "$SCRIPT" --repo acme/widgets
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf '%s\n' 'project created widgets board' 'status options set' \
    'field created Type' 'field created Size' 'field created Lane' \
    'view created Ideas inbox' 'view created Backlog' 'view created Epics' '#7 To analyse')" ]
  [ "$(calls)" = "$(printf '%s\n' "$LOOKUP" \
    'api graphql -f query=<create> -f o=U_1 -f r=R_1 -f t=widgets board' \
    "$(q_read PVT_new)" 'api graphql --input <options>' \
    'api graphql --input <field Type>' 'api graphql --input <field Size>' 'api graphql --input <field Lane>' \
    "$(q_view PVT_new 'Ideas inbox' TABLE_LAYOUT)" "$(q_filter V_Ideas_inbox 'is:open label:"type:idea"')" \
    "$(q_view PVT_new Backlog BOARD_LAYOUT)" "$(q_filter V_Backlog 'is:open -label:"type:idea"')" \
    "$(q_view PVT_new Epics BOARD_LAYOUT)" "$(q_filter V_Epics 'is:open label:epic')")" ]
  [ "$(cat "$GH_DIR/sync")" = "--repo acme/widgets --all --repo-dir ." ]
  local q f
  q="$(cat "$GH_DIR/query-lookup")"
  for f in 'repository(owner: $owner, name: $name) { id nameWithOwner owner { id }' \
    'projectsV2(first: 100) { nodes { id title closed } }'; do
    contains "$q" "$f"
  done
  contains "$(cat "$GH_DIR/query-create")" 'createProjectV2(input: {ownerId: $o, repositoryId: $r, title: $t}) { projectV2 { id } }'
  q="$(cat "$GH_DIR/query-read")"
  for f in 'node(id: $p) { ... on ProjectV2 {' \
    'field(name: "Status") { ... on ProjectV2SingleSelectField { id options { id name } } }' \
    'fields(first: 100) { nodes { ... on ProjectV2FieldCommon { name dataType } } }' \
    'views(first: 100) { nodes { id name layout filter } }'; do
    contains "$q" "$f"
  done
  contains "$(cat "$GH_DIR/query-view")" 'createProjectV2View(input: {projectId: $p, name: $n, layout: $l}) { projectV2View { id } }'
  contains "$(cat "$GH_DIR/query-filter")" 'updateProjectV2View(input: {viewId: $v, filter: $q}) { projectV2View { name layout filter } }'
}

@test "option order: the six options go in order with colour and description, a same-named option keeps its id, others are dropped (#3622)" {
  run "$SCRIPT" --repo acme/widgets
  [ "$status" -eq 0 ]
  local in="$GH_DIR/input-options"
  [ "$(jq -r '.variables.f' "$in")" = F_1 ]
  [ "$(jq -c '[.variables.o[].name]' "$in")" = "$SIX" ]
  [ "$(jq -c '[.variables.o[].color]' "$in")" = '["GRAY","BLUE","PURPLE","YELLOW","ORANGE","GREEN"]' ]
  [ "$(jq -c '[.variables.o[] | .id // null]' "$in")" = '[null,null,null,"o_ip",null,"o_done"]' ]
  [ "$(jq '[.variables.o[] | select((.description | type) == "string" and (.description | length) > 0)] | length' "$in")" -eq 6 ]
  contains "$(jq -r '.query' "$in")" 'updateProjectV2Field(input: {fieldId: $f, singleSelectOptions: $o})'
  contains "$(jq -r '.query' "$in")" 'mutation($f: ID!, $o: [ProjectV2SingleSelectFieldOptionInput!])'
}

@test "option order as read back: an answer not in the six-option order exits 3 and creates no view (#3622)" {
  six_options '["Defined","To analyse","Ready","In progress","In test","Done"]' > "$FIX/options.json"
  run "$SCRIPT" --repo acme/widgets
  [ "$status" -eq 3 ]
  [ "$output" = "$(printf '%s\n' 'project created widgets board' \
    'create-board.zsh: the Status options read back are not To analyse, Defined, Ready, In progress, In test, Done')" ]
  run grep -c '<view>' "$GH_DIR/log"
  [ "$output" = 0 ]
  [ ! -e "$GH_DIR/sync" ]
}

@test "each view's name, layout and filter as read back: a mismatch exits 3 naming the view (#3622)" {
  readback V_Backlog Backlog TABLE_LAYOUT 'is:open -label:"type:idea"'
  run "$SCRIPT" --repo acme/widgets
  [ "$status" -eq 3 ]
  ends_with "$output" "create-board.zsh: the view 'Backlog' read back is not BOARD_LAYOUT with the filter is:open -label:\"type:idea\""
  readback V_Backlog Backlog BOARD_LAYOUT 'is:open'
  run "$SCRIPT" --repo acme/widgets
  [ "$status" -eq 3 ]
  readback V_Backlog Backlogs BOARD_LAYOUT 'is:open -label:"type:idea"'
  run "$SCRIPT" --repo acme/widgets
  [ "$status" -eq 3 ]
  [ ! -e "$GH_DIR/sync" ]
}

# --- reuse ------------------------------------------------------------------------

@test "reuse on a re-run: a complete board gets no mutation at all, and is still synced (#3622)" {
  complete_board
  run "$SCRIPT" --repo acme/widgets
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf '%s\n' 'project present widgets board' 'status options present' \
    'field present Type' 'field present Size' 'field present Lane' \
    'view present Ideas inbox' 'view present Backlog' 'view present Epics' '#7 To analyse')" ]
  [ "$(calls)" = "$(printf '%s\n' "$LOOKUP" "$(q_read PVT_1)")" ]
  [ "$(cat "$GH_DIR/sync")" = "--repo acme/widgets --all --repo-dir ." ]
}

@test "reuse: only the missing view is created, and an existing view with an empty filter gets the filter, keeping its layout (#3622)" {
  complete_board
  jq '.data.node.views.nodes |= map(select(.name != "Epics")) | (.data.node.views.nodes[] | select(.name == "Backlog")) |= (.filter = "" | .layout = "TABLE_LAYOUT")' \
    "$FIX/read.json" > "$FIX/r2" && mv "$FIX/r2" "$FIX/read.json"
  readback V_b Backlog TABLE_LAYOUT 'is:open -label:"type:idea"'
  run "$SCRIPT" --repo acme/widgets --repo-dir /co
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf '%s\n' 'project present widgets board' 'status options present' \
    'field present Type' 'field present Size' 'field present Lane' \
    'view present Ideas inbox' 'view filter set Backlog' 'view created Epics' '#7 To analyse')" ]
  [ "$(calls)" = "$(printf '%s\n' "$LOOKUP" "$(q_read PVT_1)" \
    "$(q_filter V_b 'is:open -label:"type:idea"')" \
    "$(q_view PVT_1 Epics BOARD_LAYOUT)" "$(q_filter V_Epics 'is:open label:epic')")" ]
  [ "$(cat "$GH_DIR/sync")" = "--repo acme/widgets --all --repo-dir /co" ]
}

@test "reuse: a null filter counts as empty too (#3622)" {
  complete_board
  jq '(.data.node.views.nodes[] | select(.name == "Epics")) |= (.filter = null)' "$FIX/read.json" > "$FIX/r2" && mv "$FIX/r2" "$FIX/read.json"
  readback V_e Epics BOARD_LAYOUT 'is:open label:epic'
  run "$SCRIPT" --repo acme/widgets
  [ "$status" -eq 0 ]
  contains "$output" 'view filter set Epics'
  [ "$(sed -n 3p "$GH_DIR/log")" = "$(q_filter V_e 'is:open label:epic')" ]
}

@test "reuse: an existing view with a different, non-empty filter is left as it is (#3622)" {
  complete_board
  jq '(.data.node.views.nodes[] | select(.name == "Backlog")) |= (.filter = "is:open label:team-a")' "$FIX/read.json" > "$FIX/r2" && mv "$FIX/r2" "$FIX/read.json"
  run "$SCRIPT" --repo acme/widgets
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf '%s\n' 'project present widgets board' 'status options present' \
    'field present Type' 'field present Size' 'field present Lane' \
    'view present Ideas inbox' 'view present Backlog' 'view present Epics' '#7 To analyse')" ]
  [ "$(calls)" = "$(printf '%s\n' "$LOOKUP" "$(q_read PVT_1)")" ]
}

@test "reuse: options that are the six in another order, or differ only in case, are set again (#3622)" {
  complete_board
  jq '.data.node.field.options |= reverse' "$FIX/read.json" > "$FIX/r2" && mv "$FIX/r2" "$FIX/read.json"
  run "$SCRIPT" --repo acme/widgets
  [ "$status" -eq 0 ]
  contains "$output" 'status options set'
  [ "$(jq -c '[.variables.o[].id]' "$GH_DIR/input-options")" = '["o_To analyse","o_Defined","o_Ready","o_In progress","o_In test","o_Done"]' ]
  complete_board
  jq '.data.node.field.options[0].name = "To Analyse"' "$FIX/read.json" > "$FIX/r2" && mv "$FIX/r2" "$FIX/read.json"
  run "$SCRIPT" --repo acme/widgets
  [ "$status" -eq 0 ]
  contains "$output" 'status options set'
}

@test "the repository's own spelling: a mistyped case finds 'Widgets board' and syncs ACME/Widgets (#3622)" {
  jq '.data.repository.nameWithOwner = "ACME/Widgets" | .data.repository.projectsV2.nodes += [{id: "PVT_1", title: "Widgets board", closed: false}]' \
    "$FIX/lookup.json" > "$FIX/l2" && mv "$FIX/l2" "$FIX/lookup.json"
  run "$SCRIPT" --repo acme/widgets
  [ "$status" -eq 0 ]
  starts_with "$output" 'project present Widgets board'
  [ "$(cat "$GH_DIR/sync")" = "--repo ACME/Widgets --all --repo-dir ." ]
}

# --- the Type, Size and Lane fields -------------------------------------------------

# has_fields <name:kind…> — the complete board's read answer with exactly these custom fields beside Title and Status
has_fields() {
  complete_board
  jq '.data.node.fields.nodes = [{name: "Title", dataType: "TITLE"}, {name: "Status", dataType: "SINGLE_SELECT"}]
    + [$ARGS.positional[] | split(":") | {name: .[0], dataType: .[1]}]' "$FIX/read.json" --args "$@" > "$FIX/r2" \
    && mv "$FIX/r2" "$FIX/read.json"
}

@test "fields on a new board: Type and Size are single-selects with their options and colours in order, Lane a text field with none (#3794)" {
  run "$SCRIPT" --repo acme/widgets
  [ "$status" -eq 0 ]
  local t="$GH_DIR/input-field-Type" z="$GH_DIR/input-field-Size" l="$GH_DIR/input-field-Lane"
  [ "$(jq -c '.variables | [.p, .n, .d]' "$t")" = '["PVT_new","Type","SINGLE_SELECT"]' ]
  [ "$(jq -c '[.variables.o[] | .name + ":" + .color]' "$t")" = '["Feature:BLUE","Enabler:PURPLE","Bug:RED","Idea:YELLOW"]' ]
  [ "$(jq -c '.variables | [.p, .n, .d]' "$z")" = '["PVT_new","Size","SINGLE_SELECT"]' ]
  [ "$(jq -c '[.variables.o[] | .name + ":" + .color]' "$z")" = '["S:GREEN","M:YELLOW","L:ORANGE","XL:RED"]' ]
  [ "$(jq -c '.variables | [.p, .n, .d, has("o")]' "$l")" = '["PVT_new","Lane","TEXT",false]' ]
  contains "$(jq -r '.query' "$t")" 'createProjectV2Field(input: {projectId: $p, name: $n, dataType: $d, singleSelectOptions: $o})'
  contains "$(jq -r '.query' "$t")" 'mutation($p: ID!, $n: String!, $d: ProjectV2CustomFieldType!, $o: [ProjectV2SingleSelectFieldOptionInput!])'
  contains "$(jq -r '.query' "$t")" 'projectV2Field { ... on ProjectV2FieldCommon { id name dataType }'
  contains "$(jq -r '.query' "$t")" '... on ProjectV2SingleSelectField { options { name } } } } }'
}

@test "fields on a new board are the ones sync-board.zsh creates on a board that lacks them, option for option (#3794)" {
  run "$SCRIPT" --repo acme/widgets
  [ "$status" -eq 0 ]
  local sync f want
  sync="$(cat "$REPO_ROOT/development/scripts/board/sync-board.zsh")"
  for f in Type Size Lane; do
    want="$(jq -r '"ensure_field " + .variables.n + " " + .variables.d
      + ([.variables.o[]? | " '"'"'" + .name + "|" + .color + "'"'"'"] | join(""))' "$GH_DIR/input-field-$f")"
    contains "$sync" "$want"$'\n'
  done
}

@test "fields on a re-run: only the missing ones are created, and none is created twice (#3794)" {
  has_fields Type:SINGLE_SELECT Lane:TEXT
  run "$SCRIPT" --repo acme/widgets
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf '%s\n' 'project present widgets board' 'status options present' \
    'field present Type' 'field created Size' 'field present Lane' \
    'view present Ideas inbox' 'view present Backlog' 'view present Epics' '#7 To analyse')" ]
  [ "$(calls)" = "$(printf '%s\n' "$LOOKUP" "$(q_read PVT_1)" 'api graphql --input <field Size>')" ]
  [ ! -e "$GH_DIR/input-field-Type" ]
  [ ! -e "$GH_DIR/input-field-Lane" ]
}

@test "fields are matched by exact name: a 'type' field is another field, so Type is created (#3794)" {
  has_fields type:SINGLE_SELECT Size:SINGLE_SELECT Lane:TEXT
  run "$SCRIPT" --repo acme/widgets
  [ "$status" -eq 0 ]
  contains "$output" 'field created Type'
  [ "$(calls)" = "$(printf '%s\n' "$LOOKUP" "$(q_read PVT_1)" 'api graphql --input <field Type>')" ]
}

@test "exit 3: a present field of another kind names it, and no view is created and nothing synced (#3794)" {
  has_fields Type:SINGLE_SELECT Size:SINGLE_SELECT Lane:SINGLE_SELECT
  jq '.data.node.views.nodes = []' "$FIX/read.json" > "$FIX/r2" && mv "$FIX/r2" "$FIX/read.json"
  run --separate-stderr "$SCRIPT" --repo acme/widgets
  [ "$status" -eq 3 ]
  [ "$stderr" = "create-board.zsh: the board's Lane field is not a text field" ]
  run grep -c '<view>' "$GH_DIR/log"
  [ "$output" = 0 ]
  [ ! -e "$GH_DIR/sync" ]
  has_fields Type:TEXT
  run --separate-stderr "$SCRIPT" --repo acme/widgets
  [ "$status" -eq 3 ]
  [ "$stderr" = "create-board.zsh: the board's Type field is not a single-select field" ]
  [ ! -e "$GH_DIR/input-field-Size" ]
}

@test "exit 3: a created field read back with another name, kind, options or no id names it, and no view is created (#3794)" {
  echo '{"data":{"createProjectV2Field":{"projectV2Field":{"id":"F_s","name":"Size","dataType":"SINGLE_SELECT","options":[{"name":"S"},{"name":"M"},{"name":"L"}]}}}}' > "$FIX/field-Size.json"
  run --separate-stderr "$SCRIPT" --repo acme/widgets
  [ "$status" -eq 3 ]
  [ "$stderr" = "create-board.zsh: the Size field read back is not a single-select field with the options S, M, L, XL" ]
  run grep -c '<view>' "$GH_DIR/log"
  [ "$output" = 0 ]
  [ ! -e "$GH_DIR/sync" ]
  rm "$FIX/field-Size.json"
  echo '{"data":{"createProjectV2Field":{"projectV2Field":{"id":"F_l","name":"Lane","dataType":"SINGLE_SELECT","options":[]}}}}' > "$FIX/field-Lane.json"
  run --separate-stderr "$SCRIPT" --repo acme/widgets
  [ "$status" -eq 3 ]
  [ "$stderr" = "create-board.zsh: the Lane field read back is not a text field" ]
  echo '{"data":{"createProjectV2Field":{"projectV2Field":{"id":"F_l","name":"Lanes","dataType":"TEXT"}}}}' > "$FIX/field-Lane.json"
  run --separate-stderr "$SCRIPT" --repo acme/widgets
  [ "$status" -eq 3 ]
  echo '{"data":{"createProjectV2Field":{"projectV2Field":{"name":"Lane","dataType":"TEXT"}}}}' > "$FIX/field-Lane.json"
  run --separate-stderr "$SCRIPT" --repo acme/widgets
  [ "$status" -eq 3 ]
  [ "$stderr" = "create-board.zsh: the Lane field read back is not a text field" ]
  echo '{"data":{"createProjectV2Field":{"projectV2Field":{"id":"F_l","name":"Lane","dataType":"TEXT"}}}}' > "$FIX/field-Lane.json"
  run --separate-stderr "$SCRIPT" --repo acme/widgets
  [ "$status" -eq 0 ]
}

@test "exit 3: a field creation failing, or answering with no single object, names the field and creates no view (#3794)" {
  GH_FAIL=field-Type run --separate-stderr "$SCRIPT" --repo acme/widgets
  [ "$status" -eq 3 ]
  [ "$stderr" = "create-board.zsh: gh creation of the Type field failed for acme/widgets: HTTP 502: Bad Gateway" ]
  [ ! -e "$GH_DIR/input-field-Size" ]
  printf '{}\n{}\n' > "$FIX/field-Type.json"
  run --separate-stderr "$SCRIPT" --repo acme/widgets
  [ "$status" -eq 3 ]
  [ "$stderr" = "create-board.zsh: gh creation of the Type field answered with no single JSON object" ]
  run grep -c '<view>' "$GH_DIR/log"
  [ "$output" = 0 ]
  [ ! -e "$GH_DIR/sync" ]
}

@test "exit 4: a field creation refused for want of the project scope is exit 4 (#3794)" {
  GH_SCOPE=field-Lane run --separate-stderr "$SCRIPT" --repo acme/widgets
  [ "$status" -eq 4 ]
  [ "$stderr" = "create-board.zsh: the gh token lacks the project scope; run: gh auth refresh -h github.com -s project" ]
  [ ! -e "$GH_DIR/sync" ]
}

@test "exit 3: a project read with no field list creates no field and no view (#3794)" {
  jq '.data.node.fields = null' "$FIX/read.json" > "$FIX/r2" && mv "$FIX/r2" "$FIX/read.json"
  run --separate-stderr "$SCRIPT" --repo acme/widgets
  [ "$status" -eq 3 ]
  [ "$output" = 'project created widgets board' ]
  [ "$stderr" = "create-board.zsh: gh project read answered with no field list for 'widgets board'" ]
  [ "$(tail -n 1 "$GH_DIR/log")" = "$(q_read PVT_new)" ]
  [ ! -e "$GH_DIR/sync" ]
}

# --- exits --------------------------------------------------------------------------

@test "exit 4: no project scope prints the one line naming gh auth refresh, and nothing more is tried (#3622)" {
  GH_SCOPE=lookup run --separate-stderr "$SCRIPT" --repo acme/widgets
  [ "$status" -eq 4 ]
  [ "$output" = "" ]
  [ "$stderr" = "create-board.zsh: the gh token lacks the project scope; run: gh auth refresh -h github.com -s project" ]
  [ "$(calls)" = "$LOOKUP" ]
  [ ! -e "$GH_DIR/sync" ]
}

@test "exit 4 from a later call, and from sync-board.zsh, is exit 4 too (#3622)" {
  GH_SCOPE=create run "$SCRIPT" --repo acme/widgets
  [ "$status" -eq 4 ]
  GH_SCOPE=create GH_SCOPE_OUT='{"errors":[{"type":"INSUFFICIENT_SCOPES"}]}' GH_SCOPE_ERR='gh: exit status 1' run "$SCRIPT" --repo acme/widgets
  [ "$status" -eq 4 ]
  GH_SCOPE=create GH_SCOPE_OUT='{"data":{"body":"needs read:project"},"errors":[{"type":"NOT_FOUND"}]}' GH_SCOPE_ERR='HTTP 404: Not Found' run --separate-stderr "$SCRIPT" --repo acme/widgets
  [ "$status" -eq 3 ]
  [ "$stderr" = "create-board.zsh: gh project creation failed for acme/widgets: HTTP 404: Not Found" ]
  stub_sync 4
  complete_board
  run "$SCRIPT" --repo acme/widgets
  [ "$status" -eq 4 ]
}

@test "exit 3: a failed gh call names it; a failed sync names its exit (#3622)" {
  GH_FAIL=lookup run --separate-stderr "$SCRIPT" --repo acme/widgets
  [ "$status" -eq 3 ]
  [ "$stderr" = "create-board.zsh: gh project lookup failed for acme/widgets: HTTP 502: Bad Gateway" ]
  GH_FAIL=view run --separate-stderr "$SCRIPT" --repo acme/widgets
  [ "$status" -eq 3 ]
  [ "$stderr" = "create-board.zsh: gh creation of 'Ideas inbox' failed for acme/widgets: HTTP 502: Bad Gateway" ]
  complete_board
  stub_sync 5
  run --separate-stderr "$SCRIPT" --repo acme/widgets
  [ "$status" -eq 3 ]
  [ "$stderr" = "create-board.zsh: sync-board.zsh --all failed (exit 5)" ]
}

@test "exit 3: no Status field, an answer with no project list, no created id, or no single object (#3622)" {
  jq '.data.node.field = null' "$FIX/read.json" > "$FIX/r2" && mv "$FIX/r2" "$FIX/read.json"
  run --separate-stderr "$SCRIPT" --repo acme/widgets
  [ "$status" -eq 3 ]
  [ "$stderr" = "create-board.zsh: the board 'widgets board' has no single-select Status field" ]
  echo '{"data":{"repository":null}}' > "$FIX/lookup.json"
  run --separate-stderr "$SCRIPT" --repo acme/widgets
  [ "$status" -eq 3 ]
  [ "$stderr" = "create-board.zsh: gh project lookup answered with no project list for acme/widgets" ]
  jq -n '{data: {repository: {id: "R_1", nameWithOwner: "acme/widgets", owner: {id: "U_1"}, projectsV2: {nodes: []}}}}' > "$FIX/lookup.json"
  echo '{"data":{"createProjectV2":null}}' > "$FIX/create.json"
  run --separate-stderr "$SCRIPT" --repo acme/widgets
  [ "$status" -eq 3 ]
  [ "$stderr" = "create-board.zsh: gh project creation answered with no project id" ]
  printf '{}\n{}\n' > "$FIX/create.json"
  run --separate-stderr "$SCRIPT" --repo acme/widgets
  [ "$status" -eq 3 ]
  [ "$stderr" = "create-board.zsh: gh project creation answered with no single JSON object" ]
}

@test "exit 3: sync-board.zsh missing beside the script (#3622)" {
  rm "$S/sync-board.zsh"
  run --separate-stderr "$SCRIPT" --repo acme/widgets
  [ "$status" -eq 3 ]
  [ "$stderr" = "create-board.zsh: sync-board.zsh is missing beside create-board.zsh" ]
  [ ! -e "$GH_DIR/log" ]
}

@test "exit 2: usage errors call no gh (#3622)" {
  local args
  for args in "" "--repo" "--repo acme" "--repo acme/widgets --bogus" "--repo-dir" "--repo a/b/c"; do
    # shellcheck disable=SC2086 # word-splitting the argument list is the point
    run --separate-stderr "$SCRIPT" $args
    [ "$status" -eq 2 ]
    ends_with "$stderr" 'usage: create-board.zsh --repo <owner/name> [--repo-dir <dir>]'
  done
  [ ! -e "$GH_DIR/log" ]
}

@test "the title is matched exactly: an open 'Widgets Board' is another project, so 'widgets board' is created (#3622)" {
  jq '.data.repository.projectsV2.nodes += [{id: "PVT_c", title: "Widgets Board", closed: false}, {id: "PVT_s", title: "widgets board ", closed: false}]' \
    "$FIX/lookup.json" > "$FIX/l2" && mv "$FIX/l2" "$FIX/lookup.json"
  run "$SCRIPT" --repo acme/widgets
  [ "$status" -eq 0 ]
  starts_with "$output" 'project created widgets board'
  [ "$(sed -n 2p "$GH_DIR/log")" = 'api graphql -f query=<create> -f o=U_1 -f r=R_1 -f t=widgets board' ]
  [ "$(sed -n 3p "$GH_DIR/log")" = "$(q_read PVT_new)" ]
}

@test "views are matched by exact name: a 'backlog' view is another view, so Backlog is created (#3622)" {
  complete_board
  jq '(.data.node.views.nodes[] | select(.name == "Backlog")) |= (.name = "backlog")' "$FIX/read.json" > "$FIX/r2" && mv "$FIX/r2" "$FIX/read.json"
  run "$SCRIPT" --repo acme/widgets
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf '%s\n' 'project present widgets board' 'status options present' \
    'field present Type' 'field present Size' 'field present Lane' \
    'view present Ideas inbox' 'view created Backlog' 'view present Epics' '#7 To analyse')" ]
  [ "$(calls)" = "$(printf '%s\n' "$LOOKUP" "$(q_read PVT_1)" \
    "$(q_view PVT_1 Backlog BOARD_LAYOUT)" "$(q_filter V_Backlog 'is:open -label:"type:idea"')")" ]
}

@test "exit 3: a lookup with no repository id, or with no owner id on its own, creates nothing (#3622)" {
  local drop
  cp "$FIX/lookup.json" "$FIX/lookup.orig"
  for drop in '.data.repository.id = null' '.data.repository.owner = null' '.data.repository.owner.id = null'; do
    # each edit starts from the intact lookup, so each missing id is tested on its own
    jq "$drop" "$FIX/lookup.orig" > "$FIX/lookup.json"
    [ "$(jq -c '[.data.repository.id, .data.repository.owner.id]' "$FIX/lookup.json" | grep -o null | wc -l | tr -d ' ')" = 1 ]
    : > "$GH_DIR/log"
    run --separate-stderr "$SCRIPT" --repo acme/widgets
    [ "$status" -eq 3 ]
    [ "$output" = "" ]
    [ "$stderr" = "create-board.zsh: gh project lookup answered with no repository or owner id for acme/widgets" ]
    [ "$(calls)" = "$LOOKUP" ]
    [ ! -e "$GH_DIR/sync" ]
  done
}

@test "exit 3: a project read with no view list sets no option and creates no view (#3622)" {
  jq '.data.node.views = null' "$FIX/read.json" > "$FIX/r2" && mv "$FIX/r2" "$FIX/read.json"
  run --separate-stderr "$SCRIPT" --repo acme/widgets
  [ "$status" -eq 3 ]
  [ "$output" = 'project created widgets board' ]
  [ "$stderr" = "create-board.zsh: gh project read answered with no view list for 'widgets board'" ]
  [ "$(tail -n 1 "$GH_DIR/log")" = "$(q_read PVT_new)" ]
  [ ! -e "$GH_DIR/sync" ]
}

@test "exit 3: the Status options call failing, or answering with no single object, creates no view (#3622)" {
  GH_FAIL=options run --separate-stderr "$SCRIPT" --repo acme/widgets
  [ "$status" -eq 3 ]
  [ "$stderr" = "create-board.zsh: gh Status options failed for acme/widgets: HTTP 502: Bad Gateway" ]
  printf '{}\n{}\n' > "$FIX/options.json"
  : > "$GH_DIR/log"
  run --separate-stderr "$SCRIPT" --repo acme/widgets
  [ "$status" -eq 3 ]
  [ "$output" = 'project created widgets board' ]
  [ "$stderr" = "create-board.zsh: gh Status options answered with no single JSON object" ]
  [ "$(tail -n 1 "$GH_DIR/log")" = 'api graphql --input <options>' ]
  [ ! -e "$GH_DIR/sync" ]
}

@test "exit 3: a view creation answering with no view id sets no filter (#3622)" {
  GH_NO_VIEW_ID=1 run --separate-stderr "$SCRIPT" --repo acme/widgets
  [ "$status" -eq 3 ]
  [ "$stderr" = "create-board.zsh: gh creation of 'Ideas inbox' answered with no view id" ]
  run grep -c '<filter>' "$GH_DIR/log"
  [ "$output" = 0 ]
  [ ! -e "$GH_DIR/sync" ]
}

@test "exit 3: a failed sync's own message reaches stderr ahead of the script's line naming its exit (#3622)" {
  complete_board
  printf '#!/bin/sh\necho "$@" >> "$GH_DIR/sync"\necho "sync-board.zsh: the Defined check for #9 could not complete (exit 3): feature-defined.zsh: the ref origin/HEAD does not resolve to a commit in . (for origin/HEAD: git remote set-head origin --auto)" >&2\nexit 3\n' > "$S/sync-board.zsh"
  run --separate-stderr "$SCRIPT" --repo acme/widgets
  [ "$status" -eq 3 ]
  [ "$stderr" = "$(printf '%s\n' 'sync-board.zsh: the Defined check for #9 could not complete (exit 3): feature-defined.zsh: the ref origin/HEAD does not resolve to a commit in . (for origin/HEAD: git remote set-head origin --auto)' \
    'create-board.zsh: sync-board.zsh --all failed (exit 3)')" ]
}

@test "exit 3: gh or jq not on PATH stops before any call (#3622)" {
  local d="$BATS_TEST_TMPDIR/path" t
  mkdir -p "$d"
  for t in zsh mktemp rm; do ln -s "$(command -v "$t")" "$d/$t"; done
  ln -s "$(command -v jq)" "$d/jq"
  run --separate-stderr env PATH="$d" "$SCRIPT" --repo acme/widgets
  [ "$status" -eq 3 ]
  [ "$output" = "" ]
  [ "$stderr" = "create-board.zsh: gh is not on PATH" ]
  rm "$d/jq"
  ln -s "$BIN/gh" "$d/gh"
  run --separate-stderr env PATH="$d" "$SCRIPT" --repo acme/widgets
  [ "$status" -eq 3 ]
  [ "$output" = "" ]
  [ "$stderr" = "create-board.zsh: jq is not on PATH" ]
  [ ! -e "$GH_DIR/log" ]
  [ ! -e "$GH_DIR/sync" ]
}

# --- the copies -----------------------------------------------------------------------

@test "development's board and product scripts but sync-board.zsh are byte-identical copies of product's, and executable (#3622)" {
  local f
  for f in board/board-status product/feature-defined product/validate-feature-definition \
    product/definition-digest product/prose-hash product/resolve-product-doc product/groom-facts; do
    [ -x "$REPO_ROOT/development/scripts/$f.zsh" ]
    cmp "$REPO_ROOT/development/scripts/$f.zsh" "$REPO_ROOT/product/scripts/${f#*/}.zsh"
  done
  [ -x "$REPO_ROOT/development/scripts/board/create-board.zsh" ]
}

# normalise_sync <file> — product's sync-board.zsh with the #3846 rename undone:
# every 'Work type' (quotes included) becomes Type, then every remaining
# Work type becomes Type. Interim, until #3847 copies development's again.
normalise_sync() { sed -e "s/'Work type'/Type/g" -e 's/Work type/Type/g' "$1"; }
# same_sync <product copy> <development copy> — cmp's exit on the two, normalised
same_sync() { normalise_sync "$1" | cmp -s - "$2"; }

@test "sync-board.zsh: product's copy with the Work type rename undone is byte-identical to development's (#3622, #3846)" {
  local p="$REPO_ROOT/product/scripts/sync-board.zsh" d="$REPO_ROOT/development/scripts/board/sync-board.zsh"
  [ -x "$d" ]
  normalise_sync "$p" | cmp - "$d"
  contains "$(cat "$p")" "ensure_field 'Work type' SINGLE_SELECT"
}

@test "the normalised sync-board.zsh pin fails when either copy changes in any other way (#3846)" {
  local p="$REPO_ROOT/product/scripts/sync-board.zsh" d="$REPO_ROOT/development/scripts/board/sync-board.zsh"
  local a="$BATS_TEST_TMPDIR/a.zsh" b="$BATS_TEST_TMPDIR/b.zsh" e
  cp "$d" "$b"
  same_sync "$p" "$b"
  # product's copy: a reordered word, the name double-quoted, an appended line
  for e in 's/Size Lane/Lane Size/' "s/'Work type' SINGLE_SELECT/\"Work type\" SINGLE_SELECT/" '$s/$/ # drift/'; do
    sed -e "$e" "$p" > "$a"
    run cmp -s "$a" "$p"
    [ "$status" -eq 1 ]
    run same_sync "$a" "$b"
    [ "$status" -eq 1 ]
  done
  # development's copy: an appended line, and a Type renamed there alone
  printf '# drift\n' >> "$b"
  run same_sync "$p" "$b"
  [ "$status" -eq 1 ]
  sed -e 's/^ensure_field Type /ensure_field Kind /' "$d" > "$b"
  run cmp -s "$b" "$d"
  [ "$status" -eq 1 ]
  run same_sync "$p" "$b"
  [ "$status" -eq 1 ]
}

@test "the product copies are every product script feature-defined.zsh invokes, directly or through another, and the groom-facts.zsh the sync reads (#3622, #3794)" {
  local f got
  got="$(cd "$REPO_ROOT/development/scripts/product" && for f in *.zsh; do
    grep -o '\$here/[a-z-]*\.zsh' "$f"; done | sed 's|\$here/||' | LC_ALL=C sort -u | tr '\n' ' ')"
  [ "$got" = "definition-digest.zsh prose-hash.zsh resolve-product-doc.zsh validate-feature-definition.zsh " ]
  contains "$(cat "$REPO_ROOT/development/scripts/board/sync-board.zsh")" 'facts_reader="${here:h}/product/groom-facts.zsh"'
  [ "$(ls "$REPO_ROOT/development/scripts/product" | LC_ALL=C sort | tr '\n' ' ')" = \
    "definition-digest.zsh feature-defined.zsh groom-facts.zsh prose-hash.zsh resolve-product-doc.zsh validate-feature-definition.zsh " ]
}

@test "the cmp pin fails when either side of a copy changes alone (#3622)" {
  local a="$BATS_TEST_TMPDIR/a.zsh" b="$BATS_TEST_TMPDIR/b.zsh"
  cp "$REPO_ROOT/product/scripts/board-status.zsh" "$a"
  cp "$REPO_ROOT/development/scripts/board/board-status.zsh" "$b"
  cmp "$a" "$b"
  printf '# drift\n' >> "$b"
  run cmp "$a" "$b"
  [ "$status" -eq 1 ]
}

@test "the development copy of sync-board.zsh finds feature-defined.zsh and groom-facts.zsh in ../product/ (#3622, #3794)" {
  local d="$BATS_TEST_TMPDIR/dev"
  mkdir -p "$d/board" "$d/product"
  cp "$REPO_ROOT/development/scripts/board/sync-board.zsh" "$REPO_ROOT/development/scripts/board/board-status.zsh" "$d/board/"
  printf '#!/bin/sh\nexit 1\n' > "$d/product/feature-defined.zsh"
  printf '#!/bin/sh\nexit 1\n' > "$d/product/groom-facts.zsh"
  GH_FAIL=lookup run --separate-stderr "$d/board/sync-board.zsh" --repo acme/widgets --all
  [ "$status" -eq 3 ]
  contains "$stderr" 'gh project lookup failed'
  rm "$d/product/groom-facts.zsh"
  run --separate-stderr "$d/board/sync-board.zsh" --repo acme/widgets --all
  [ "$status" -eq 3 ]
  starts_with "$stderr" 'sync-board.zsh: groom-facts.zsh is missing beside sync-board.zsh and in /'
  ends_with "$stderr" '/dev/product'
  rm "$d/product/feature-defined.zsh"
  run --separate-stderr "$d/board/sync-board.zsh" --repo acme/widgets --all
  [ "$status" -eq 3 ]
  starts_with "$stderr" 'sync-board.zsh: feature-defined.zsh is missing beside sync-board.zsh and in /'
  ends_with "$stderr" '/dev/product'
}

# --- bootstrap and the docs -----------------------------------------------------------

SKILL_BLOCK() { sed -n '/^\*\*Then the product board (#3622)\.\*\*/,/^### 4c/p' "$REPO_ROOT/development/skills/bootstrap/SKILL.md" | tr -s '[:space:]' ' '; }

@test "bootstrap runs create-board.zsh in Step 4b.5, after the type labels, and states each exit (#3622)" {
  local b s
  b="$(SKILL_BLOCK)"
  starts_with "$b" '**Then the product board (#3622).**'
  contains "$b" '"<skill-base-dir>/../../scripts/board/create-board.zsh" --repo "<owner>/<repo>" --repo-dir "<repo-path>"'
  [ -x "$REPO_ROOT/development/skills/bootstrap/../../scripts/board/create-board.zsh" ]
  contains "$b" 'Except on a State D run, after the type-labels call, whatever its exit, give the repo its product board (ARCHITECTURE.md, *Product board*) — the project the views filter by those labels:'
  contains "$b" 'A State D run never runs this board call, not even after the type-labels call its issue-forms gap-fill runs, and its plan shows no Product board line. That holds for a repo'"'"'s first bootstrap too, when its GitHub repo already existed. Every State D run reports this one line in Step 5 instead, as a note and not a TODO: ```text product board: this run did not set it up; if the repo has no board, run create-board.zsh --repo <owner>/<repo> as https://timo-jakob.github.io/timos-claude-code-plugins/how-to/set-up-the-product-board/ describes ```'
  contains "$b" 'Through the GraphQL API, with no template copy, the script finds the open project titled `<repo> board` linked to the repo, or creates one under the repo'"'"'s owner and links it; sets the Status options to To analyse, Defined, Ready, In progress, In test and Done, in that order, removing any other option the project has; creates any missing field — Type, Size and Lane; creates any missing view — Ideas inbox, Backlog and Epics — and sets its filter; then runs `sync-board.zsh --all`. A re-run creates nothing twice. Relay its output lines.'
  contains "$b" '**Exit 0** — the board is set up and synced.'
  contains "$b" '**Exit 4** — the `gh` token lacks the `project` scope, whether the first call or a later one met it, so the board may be absent or only partly set up. Print exactly this one warning line, and complete the rest of the run: ```text warning: the product board was not set up: the gh token lacks the project scope; run gh auth refresh -h github.com -s project, then re-run create-board.zsh ``` '
  contains "$b" '**Exit 3** — a `gh` call that failed or gave an answer the script cannot read, a project with no Status field, a read-back that does not match, a failed sync, or a missing `gh`, `jq` or `sync-board.zsh` (stderr names it): do not retry; report it in Step 5 as a TODO to re-run the command. When stderr names `origin/HEAD`, the TODO is `git -C "<repo-path>" remote set-head origin --auto` first, then the re-run. When stderr says the board'"'"'s Type, Size or Lane field is not a single-select or a text field, the TODO is to rename or remove that field on the board first, then the re-run.'
  contains "$b" '**Exit 2** — your own malformed call: fix it and re-run once.'
  contains "$b" '**Any other exit** — the script did not run to its end: do not retry; report it in Step 5 as a TODO naming the exit, to re-run the command.'
  lacks "$b" 'was not created'
  contains "$b" 'When no GitHub repo exists at this point, there is no repo to give a board: do not run the script, and report it in Step 5 as a TODO to run the command once the GitHub repo exists — the same rule as the labels above.'
  s="$(tr -s '[:space:]' ' ' < "$REPO_ROOT/development/skills/bootstrap/SKILL.md")"
  contains "$s" '**4b** branch protection, **4b.5** labels and the product board, and the **4d** commit.'
  contains "$s" 'GitHub-side Step 4 actions (4b branch protection, 4b.5 labels and board, secret storage) will fail without auth'
  contains "$s" 'The 4b.5 board, which `SETUP.md` does not cover either, goes to the Step 5 TODO its own paragraph gives a `gh` failure.'
  # the board paragraph sits inside 4b.5, after the type labels' call, before 4c
  local l5 l6 l4c
  l5="$(grep -n 'ensure-type-labels.zsh" --repo' "$REPO_ROOT/development/skills/bootstrap/SKILL.md" | cut -d: -f1)"
  l6="$(grep -n '^\*\*Then the product board (#3622)\.\*\*' "$REPO_ROOT/development/skills/bootstrap/SKILL.md" | cut -d: -f1)"
  l4c="$(grep -n '^### 4c (Java)' "$REPO_ROOT/development/skills/bootstrap/SKILL.md" | cut -d: -f1)"
  [ "$l5" -lt "$l6" ]
  [ "$l6" -lt "$l4c" ]
}

@test "the exit-4 warning names the same command the script's exit-4 line names (#3622)" {
  GH_SCOPE=lookup run --separate-stderr "$SCRIPT" --repo acme/widgets
  [ "$status" -eq 4 ]
  contains "$stderr" 'gh auth refresh -h github.com -s project'
  contains "$(SKILL_BLOCK)" 'run gh auth refresh -h github.com -s project, then re-run create-board.zsh'
}

PAGE() { tr -s '[:space:]' ' ' < "$REPO_ROOT/docs/how-to/set-up-the-product-board.md"; }

@test "the how-to page covers the scope, the command and each view, and is registered in the index and the nav (#3622)" {
  local p
  p="$(PAGE)"
  starts_with "$p" '# Set up the product board'
  run grep -cxF -- '- [Set up the product board (`create-board.zsh`)](set-up-the-product-board.md)' "$REPO_ROOT/docs/how-to/index.md"
  [ "$output" = 1 ]
  run grep -cxF -- '      - Set up the product board: how-to/set-up-the-product-board.md' "$REPO_ROOT/mkdocs.yml"
  [ "$output" = 1 ]
  contains "$p" 'Every product has one board: a GitHub Project linked to the repository, where each issue'"'"'s Status is worked out from the issue itself ([Product board](../reference/product-board.md)). Bootstrap creates the board in its Step 4 when the run itself creates the GitHub repository.'
  contains "$p" 'This page covers running the same script yourself, to set up the board on a repository that was already on GitHub when bootstrap ran, or to repair one.'
  contains "$p" 'A GitHub Project needs the `project` scope, which `gh auth login` does not grant by default:'
  contains "$p" 'gh auth refresh -h github.com -s project'
  contains "$p" 'Without that scope the script exits 4 and prints the same command. Bootstrap then prints one warning line naming it, and finishes the rest of its run without the board.'
  contains "$p" '"<development-plugin-dir>/scripts/board/create-board.zsh" --repo acme/widgets'
  contains "$p" '`<development-plugin-dir>` is the installed `development` plugin'"'"'s directory. `--repo-dir <dir>` names the checkout that the sync reads to decide whether a Feature is Defined. It defaults to `.`.'
  contains "$p" '1. It looks for an open project titled `widgets board` that is linked to `acme/widgets`. When there is none, it creates one under `acme` and links it to the repository.'
  contains "$p" '2. It sets the Status field'"'"'s options to To analyse, Defined, Ready, In progress, In test and Done, in that order. An existing option with the same name, ignoring case, keeps its identity, so cards already showing it keep it. Any other option is removed.'
  contains "$p" 'The script does five things, in order:'
  contains "$p" '3. It creates each of the Work type, Size and Lane fields the project lacks: Work type with the options Feature, Enabler, Bug and Idea, Size with S, M, L and XL, and Lane as a text field. A field you already have is kept as it is.'
  contains "$p" '4. It creates each view the project lacks, and sets its filter.'
  contains "$p" '5. It runs `sync-board.zsh --all`, which puts every open issue on the board and sets each card'"'"'s Status.'
  contains "$p" 'Each step prints one line: `project created widgets board` or `project present widgets board`; `status options set` or `status options present`; for each field `field created <name>` or `field present <name>`; and for each view `view created <name>`, `view filter set <name>` or `view present <name>`. The sync'"'"'s own lines follow, one per issue. Running it again creates nothing twice. A view you already have is left alone, unless its filter is empty: then the script sets the filter.'
  contains "$p" '| Ideas inbox | table | `is:open label:"type:idea"` | the open Ideas, waiting to be promoted or dropped |'
  contains "$p" '| Backlog | board | `is:open -label:"type:idea"` | every other open issue, in Status columns |'
  contains "$p" '| Epics | board | `is:open label:epic` | the open epics, in Status columns |'
  contains "$p" 'The script cannot set a board view'"'"'s grouping or its column field, because the GitHub API does not offer either. A new board view takes GitHub'"'"'s default columns. If Backlog or Epics does not show the six Status columns, open the view'"'"'s menu and set **Column by** to **Status**.'
  contains "$p" 'The script changes only the project it finds or creates. Linking the other repositories of a multi-repository product to the board is not covered here.'
}

@test "the how-to page's exit table is every exit the script has, as the script's header states them (#3622)" {
  local p h
  p="$(PAGE)"
  contains "$p" '| 0 | the board exists, has its options, fields and views, and was synced |'
  contains "$p" '| 2 | usage error |'
  contains "$p" '| 3 | a `gh` call failed or gave an answer the script cannot read, the project has no Status field, a Work type, Size or Lane field it already has is of another kind, an option, field or view read back from GitHub does not match, the sync failed, or `gh`, `jq` or `sync-board.zsh` is missing |'
  contains "$p" '| 4 | the `gh` token lacks the `project` scope: run `gh auth refresh -h github.com -s project` |'
  [ "$(grep -cE '^\| [0-9] \|' "$REPO_ROOT/docs/how-to/set-up-the-product-board.md")" -eq 4 ]
  h="$(sed -n '/^# Exit codes:/,/^$/p' "$REPO_ROOT/development/scripts/board/create-board.zsh" | grep -oE '^#   [0-9]' | tr -d '# ' | tr '\n' ' ')"
  [ "$h" = "0 2 3 4 " ]
  # the views the page names are the script's, layout and filter alike
  h="$(tr -s '[:space:]' ' ' < "$REPO_ROOT/development/scripts/board/create-board.zsh")"
  contains "$h" "'Ideas inbox|TABLE_LAYOUT|is:open label:\"type:idea\"'"
  contains "$h" "'Backlog|BOARD_LAYOUT|is:open -label:\"type:idea\"'"
  contains "$h" "'Epics|BOARD_LAYOUT|is:open label:epic'"
  # and so are the fields
  contains "$h" "'Type|SINGLE_SELECT|Feature:BLUE Enabler:PURPLE Bug:RED Idea:YELLOW'"
  contains "$h" "'Size|SINGLE_SELECT|S:GREEN M:YELLOW L:ORANGE XL:RED'"
  contains "$h" "'Lane|TEXT|'"
  # the page says Work type, and names the script's own name for that field (#3846)
  h="$(sed -n "s/^  '\([^|]*\)|SINGLE_SELECT|Feature:.*/\1/p" "$REPO_ROOT/development/scripts/board/create-board.zsh")"
  contains "$p" "Until #3847, the script still names the Work type field \`$h\`."
}

@test "ARCHITECTURE.md and the reference page say when bootstrap creates the board with create-board.zsh (#3622)" {
  local a r
  a="$(sed -n '/^## Product board (#3621)/,/^## /p' "$REPO_ROOT/ARCHITECTURE.md" | tr -s '[:space:]' ' ')"
  contains "$a" 'When the run itself creates the GitHub repository, bootstrap creates it, its Status options, its Work type, Size and Lane fields and its views with `development/scripts/board/create-board.zsh` (#3622, #3794), which then runs `sync-board.zsh --all`.'
  contains "$a" 'Until #3847, `create-board.zsh` still names the Work type field `Type`.'
  lacks "$a" 'until then it is created by hand'
  r="$(tr -s '[:space:]' ' ' < "$REPO_ROOT/docs/reference/product-board.md")"
  contains "$r" 'When the run itself creates the GitHub repository, bootstrap creates it with `development/scripts/board/create-board.zsh` (#3622); otherwise, run that script as [Set up the product board](../how-to/set-up-the-product-board.md) says.'
  contains "$r" 'The script also creates the Work type, Size and Lane fields of [Work type, Size and Lane](#work-type-size-and-lane) (#3794).'
  contains "$r" 'Until #3847, the script still names the Work type field `Type`.'
}

@test "bootstrap fetches before the board call, passes the checkout, and its plan names the board (#3622)" {
  local b s
  b="$(SKILL_BLOCK)"
  contains "$b" '```bash git -C "<repo-path>" fetch origin "<skill-base-dir>/../../scripts/board/create-board.zsh" --repo "<owner>/<repo>" --repo-dir "<repo-path>" ```'
  contains "$b" 'The fetch is there because the sync reads `origin/HEAD` of `<repo-path>` to decide whether a Feature is Defined. Skip it for a repo Q1 just created; when it fails, run the board command all the same.'
  s="$(tr -s '[:space:]' ' ' < "$REPO_ROOT/development/skills/bootstrap/SKILL.md")"
  contains "$s" 'Product board: create or reuse the "<repo> board" GitHub Project under <owner>, linked to the repo: Status options set to To analyse, Defined, Ready, In progress, In test and Done, any other option removed; fields Type, Size and Lane; views Ideas inbox, Backlog and Epics; every open issue synced (Step 4b.5). Confirming the plan authorizes it. (Omit this line when no GitHub repo will exist, and on a State D run, which does not create the board: Step 4b.5 says how such a repo gets it.)'
  # the sync's Defined check is what reads origin/HEAD, and names set-head when it cannot
  contains "$(cat "$REPO_ROOT/development/scripts/product/feature-defined.zsh")" 'local repo="" issue="" ref="origin/HEAD"'
  contains "$(cat "$REPO_ROOT/development/scripts/product/feature-defined.zsh")" '(for origin/HEAD: git remote set-head origin --auto)'
}

@test "the how-to page says the sync reads origin/HEAD and what happens when it is not set (#3622)" {
  contains "$(PAGE)" 'The sync reads that checkout'"'"'s `origin/HEAD`, so run `git fetch origin` there first. When `origin/HEAD` is not set and the repository has an open `type:feature` issue, the sync fails, its message names `git remote set-head origin --auto`, and the script exits 3.'
}

@test "the reference page says how to create the board by hand, and its exit-5 row quotes the sync's message as it is (#3622)" {
  local r m
  r="$(tr -s '[:space:]' ' ' < "$REPO_ROOT/docs/reference/product-board.md")"
  contains "$r" 'To create the board by hand instead, give it that title, link it to the repository, and set those six options in that order.'
  contains "$r" '| 5 | no board is linked to the repository: stderr names `create-board.zsh` of the `development` plugin, which creates it, or create it by hand as [The board](#the-board) says |'
  run grep -cxF '## The board' "$REPO_ROOT/docs/reference/product-board.md"
  [ "$output" = 1 ]
  m="$(cat "$REPO_ROOT/development/scripts/board/sync-board.zsh")"
  contains "$m" 'is linked to $repo; create it with the development plugin'"'"'s create-board.zsh --repo $repo"'
  contains "$(tr -s '[:space:]' ' ' < "$REPO_ROOT/docs/how-to/capture-an-idea.md")" 'For the second, run the `development` plugin'"'"'s `create-board.zsh` as [Set up the product board](set-up-the-product-board.md) describes.'
}
