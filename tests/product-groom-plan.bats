#!/usr/bin/env bats
#
# groom-plan.zsh (#3788, epic #3197): one order of work over a repository's open
# issues and the lanes it runs in. A stub `gh` answers the graphql issue list
# from $GH_DIR/issues.json and each issue's comment list from
# $GH_DIR/comments-<n>.json, so no test reaches GitHub. The facts are read
# through groom-facts.zsh read-all (#3825).

bats_require_minimum_version 1.5.0

load assertions

setup() {
  unset GITHUB_ACTIONS GIT_DIR GIT_WORK_TREE GIT_COMMON_DIR GIT_INDEX_FILE
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  SCRIPT="$REPO_ROOT/product/scripts/groom-plan.zsh"
  BLOCK="$REPO_ROOT/tests/fixtures/product-groom/block.json"
  BIN="$BATS_TEST_TMPDIR/bin"
  GH_DIR="$BATS_TEST_TMPDIR/gh"
  PLAN="$BATS_TEST_TMPDIR/plan.json"
  mkdir -p "$BIN" "$GH_DIR"
  export GH_DIR
  echo '[]' > "$GH_DIR/issues.json"
  echo 'true' > "$GH_DIR/marketplace"
  stub_gh
}

# gh: one $GH_DIR/log line per call, its argv joined by spaces. It answers
#   api graphql --paginate … (groom-plan's issue list)          the open issues, and a second page
#                                                               from $GH_DIR/issues-2.json when it exists
#   api graphql --paginate … comments(first: 100) … (read-all)  the same pages, each issue with the
#                                                               comments of $GH_DIR/comments-<n>.json, and
#                                                               a next comment page when
#                                                               $GH_DIR/comments2-<n>.json exists
#   api graphql --paginate … issue(number: …) … -F number=<n>   $GH_DIR/comments2-<n>.json
#   api --paginate repos/<r>/issues/<n>/comments?per_page=100   that issue's comments (groom-facts read)
# The comment files hold REST comments; the graphql answers carry them as
# graphql nodes, the App bot's login without `[bot]`. Anything else exits 1.
# GH_FAIL=graphql|comments|rest fails the issue list, every comment read, or
# only groom-facts read's; $GH_DIR/readall-skip names issues read-all does
# not list, and $GH_DIR/readall-extra.json issues only read-all lists.
stub_gh() {
  cat > "$BIN/gh" <<'EOF'
#!/bin/sh
printf '%s\n' "$*" | tr '\n' ' ' | sed 's/ $//' >> "$GH_DIR/log"; echo >> "$GH_DIR/log"
gql='def gql: {databaseId: .id, body, authorAssociation: (.author_association // "NONE"),
  author: (if .user then {__typename: (if .user.type == "Bot" then "Bot" else "User" end), login: (.user.login | sub("\\[bot\\]$"; ""))}
           else {__typename: "User", login: "octo"} end)};'
files() { ls "$GH_DIR" | sed -n "s/^$1-\([0-9]*\)\.json\$/\1/p"; }
map() {
  for n in $(files "$1"); do jq -c --arg n "$n" '{($n): .}' "$GH_DIR/$1-$n.json"; done | jq -cs 'add // {}'
}
case "$1 $2" in
  "api graphql")
    case "$*" in
      *"issue(number:"*)
        [ "${GH_FAIL:-}" != comments ] || { echo "HTTP 502: Bad Gateway" >&2; exit 1; }
        n="$(printf '%s\n' "$@" | sed -n 's/^number=//p')"
        jq -c "$gql"'{data: {repository: {issue: {comments: {pageInfo: {hasNextPage: false, endCursor: null},
          nodes: map(gql)}}}}}' "$GH_DIR/comments2-$n.json" ;;
      *"comments(first: 100)"*)
        [ "${GH_FAIL:-}" != comments ] || { echo "HTTP 502: Bad Gateway" >&2; exit 1; }
        c="$(map comments)"; c2="$(map comments2)"
        skip="$(cat "$GH_DIR/readall-skip" 2>/dev/null)"
        for page in "$GH_DIR/issues.json" "$GH_DIR/issues-2.json" "$GH_DIR/readall-extra.json"; do
          if [ -f "$page" ]; then
            jq -c --argjson c "$c" --argjson c2 "$c2" --arg skip " $skip " "$gql"'
              {data: {repository: {issues: {pageInfo: {hasNextPage: false, endCursor: null},
                nodes: [.[] | (.number | tostring) as $n | select($skip | contains(" \($n) ") | not)
                  | {number, comments: {pageInfo: {hasNextPage: ($c2[$n] != null), endCursor: "cursor-\($n)"},
                     nodes: ($c[$n] // [] | map(gql))}}]}}}}' "$page"
          fi
        done ;;
      *)
        [ "${GH_FAIL:-}" != graphql ] || { echo "HTTP 502: Bad Gateway" >&2; exit 1; }
        for page in "$GH_DIR/issues.json" "$GH_DIR/issues-2.json"; do
          if [ -f "$page" ]; then
            jq -c --argjson m "$(cat "$GH_DIR/marketplace")" \
              '{data: {repository: {marketplace: (if $m then {__typename: "Blob"} else null end),
                issues: {pageInfo: {hasNextPage: false, endCursor: null}, nodes: .}}}}' "$page"
          fi
        done ;;
    esac ;;
  "api --paginate")
    case "${GH_FAIL:-}" in comments|rest) echo "HTTP 502: Bad Gateway" >&2; exit 1 ;; esac
    n="${3%/comments*}"; n="${n##*/}"
    if [ -f "$GH_DIR/comments-$n.json" ]; then cat "$GH_DIR/comments-$n.json"; else echo '[]'; fi ;;
  *) echo "stub gh: unexpected call: $*" >&2; exit 1 ;;
esac
EOF
  chmod +x "$BIN/gh"
  export PATH="$BIN:$PATH"
}

# issue <n> [<labels, comma-separated>] [<blocker numbers, comma-separated>] — one open issue
issue() {
  jq --argjson n "$1" --arg l "${2:-}" --arg b "${3:-}" \
    '. + [{number: $n,
       labels: {nodes: [$l | split(",")[] | select(. != "") | {name: .}]},
       blockedBy: {nodes: [$b | split(",")[] | select(. != "")
         | {number: tonumber, state: "OPEN", repository: {nameWithOwner: "acme/widgets"}}]}}]' \
    "$GH_DIR/issues.json" > "$GH_DIR/i.new"
  mv "$GH_DIR/i.new" "$GH_DIR/issues.json"
}

# facts <n> <plugins, comma-separated> [<jq update>] — a facts comment on issue <n>
facts() {
  local b
  b="$(jq -c --arg p "$2" '.estimate.touches.plugins = ($p | split(",") | map(select(. != "")))
    | .estimate.decisions = [] | '"${3:-.}" "$BLOCK")"
  jq -n --arg b "$(printf '<!-- groom/v1 -->\nOwned.\n\n<details>\n<summary>f</summary>\n\n```json\n%s\n```\n\n</details>' "$b")" \
    '[{id: 1, body: $b, author_association: "OWNER"}]' > "$GH_DIR/comments-$1.json"
}

plan() { run --separate-stderr "$SCRIPT" --repo acme/widgets --out "$PLAN" "$@"; }
q() { jq -c "$1" "$PLAN"; }

# --- the order ---------------------------------------------------------------------

@test "a blocked issue never precedes its blocker, whatever its priority (#3788)" {
  issue 1 'priority: high' 2; issue 2 'priority: low'; issue 3
  facts 1 orders; facts 2 orders; facts 3 orders
  plan
  [ "$status" -eq 0 ]
  [ "$(q '.lanes')" = '[{"lane":"orders","now":3,"queue":[2,1]}]' ]
}

@test "a blocked issue does not run now even when its own lane is free (#3788)" {
  issue 1 '' 2; issue 2
  facts 1 billing; facts 2 orders
  plan
  [ "$status" -eq 0 ]
  [ "$(q '.lanes')" = '[{"lane":"billing","now":null,"queue":[1]},{"lane":"orders","now":2,"queue":[]}]' ]
}

@test "priority: high comes before no priority, which comes before priority: low (#3788)" {
  issue 1 'priority: low'; issue 2; issue 3 'priority: high,bug'
  facts 1 orders; facts 2 orders; facts 3 orders
  plan
  [ "$status" -eq 0 ]
  [ "$(q '.lanes[0] | [.now] + .queue')" = '[3,2,1]' ]
}

@test "with equal priority the issue filed first comes first (#3788)" {
  issue 9; issue 4
  facts 9 orders; facts 4 orders
  plan
  [ "$status" -eq 0 ]
  [ "$(q '.lanes[0] | [.now] + .queue')" = '[4,9]' ]
}

@test "a closed blocker or one in another repository orders nothing (#3788)" {
  issue 1
  jq '.[0].blockedBy.nodes = [{number: 5, state: "CLOSED", repository: {nameWithOwner: "acme/widgets"}},
    {number: 2, state: "OPEN", repository: {nameWithOwner: "acme/other"}}]' "$GH_DIR/issues.json" > "$GH_DIR/i.new"
  mv "$GH_DIR/i.new" "$GH_DIR/issues.json"
  issue 2 'priority: low'
  facts 1 orders; facts 2 billing
  plan
  [ "$status" -eq 0 ]
  [ "$(q '[.lanes[] | {lane, now}]')" = '[{"lane":"billing","now":2},{"lane":"orders","now":1}]' ]
}

@test "a dependency cycle exits 4, names the cycle on stderr and writes no plan (#3788)" {
  issue 1 '' 2; issue 2 '' 3; issue 3 '' 2; issue 4
  facts 1 orders; facts 2 orders; facts 3 orders; facts 4 orders
  plan
  [ "$status" -eq 4 ]
  [ "$stderr" = 'groom-plan.zsh: dependency cycle: #2 is blocked by #3 is blocked by #2' ]
  [ ! -e "$PLAN" ]
}

# --- the lanes ---------------------------------------------------------------------

@test "two issues in one plugin queue, two in different plugins both run now (#3788)" {
  issue 1; issue 2; issue 3
  facts 1 orders; facts 2 orders; facts 3 billing
  plan
  [ "$status" -eq 0 ]
  [ "$(q '.lanes')" = '[{"lane":"billing","now":3,"queue":[]},{"lane":"orders","now":1,"queue":[2]}]' ]
}

@test "an issue that names two plugins holds both lanes (#3788)" {
  issue 1; issue 2; issue 3
  facts 1 'orders,billing'; facts 2 orders; facts 3 billing
  plan
  [ "$status" -eq 0 ]
  [ "$(q '.lanes')" = '[{"lane":"billing","now":1,"queue":[3]},{"lane":"orders","now":1,"queue":[2]}]' ]
}

@test "an issue that names two plugins queues in both when one of them is taken (#3788)" {
  issue 1; issue 2
  facts 1 orders; facts 2 'orders,billing'
  plan
  [ "$status" -eq 0 ]
  [ "$(q '.lanes')" = '[{"lane":"billing","now":null,"queue":[2]},{"lane":"orders","now":1,"queue":[2]}]' ]
}

@test "outside a plugin repository, and for an issue naming no plugin, the lane is the repository (#3788)" {
  issue 1; issue 2
  facts 1 ''; facts 2 orders
  plan
  [ "$status" -eq 0 ]
  [ "$(q '[.lanes[].lane]')" = '["acme/widgets","orders"]' ]
  echo false > "$GH_DIR/marketplace"
  plan
  [ "$status" -eq 0 ]
  [ "$(q '.lanes')" = '[{"lane":"acme/widgets","now":1,"queue":[2]}]' ]
}

@test "an issue touching another repository takes that repository as its lane (#3788)" {
  issue 1; issue 2
  facts 1 api '.estimate.touches.repo = "acme/backend"'; facts 2 orders
  plan
  [ "$status" -eq 0 ]
  [ "$(q '[.lanes[] | {lane, now}]')" = '[{"lane":"acme/backend","now":1},{"lane":"orders","now":2}]' ]
}

# --- the document ------------------------------------------------------------------

@test "the plan is groom-plan/v1 with the repository, a UTC time and a summary line (#3788)" {
  issue 1
  facts 1 orders
  plan
  [ "$status" -eq 0 ]
  [ "$output" = 'groom-plan: 1 lanes, 1 placed, 0 unplaced' ]
  [ "$(q 'keys')" = '["lanes","repo","schema","taken_at","unplaced","waiting_on_person"]' ]
  [ "$(q '[.schema, .repo]')" = '["groom-plan/v1","acme/widgets"]' ]
  jq -e '.taken_at | test("^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$")' "$PLAN"
}

@test "an issue without facts is unplaced, and one whose facts cannot be read says why (#3788)" {
  issue 1; issue 2; issue 3
  facts 1 orders
  jq -n '[{id: 1, body: "<!-- groom/v1 -->\nx", author_association: "OWNER"},
    {id: 2, body: "<!-- groom/v1 -->\ny", author_association: "OWNER"}]' > "$GH_DIR/comments-3.json"
  plan
  [ "$status" -eq 0 ]
  [ "$(q '.unplaced[0]')" = '{"number":2,"reason":"no grooming facts"}' ]
  [ "$(q '.unplaced[1].number')" = '3' ]
  jq -e '.unplaced[1].reason | startswith("facts unreadable: acme/widgets#3 has 2 facts comments")' "$PLAN"
  [ "$(q '.lanes')" = '[{"lane":"orders","now":1,"queue":[]}]' ]
}

@test "an unplaced blocker still holds back the issue it blocks (#3788)" {
  issue 1 '' 2; issue 2
  facts 1 orders
  plan
  [ "$status" -eq 0 ]
  [ "$(q '.lanes')" = '[{"lane":"orders","now":null,"queue":[1]}]' ]
}

@test "an issue with decisions for a person is listed under waiting_on_person, in plan order (#3788)" {
  issue 1; issue 2 'priority: high'; issue 3
  facts 1 orders '.estimate.decisions = ["Which columns the export carries"]'
  facts 2 billing '.estimate.decisions = ["Whether refunds count"]'
  facts 3 orders
  plan
  [ "$status" -eq 0 ]
  [ "$(q '.waiting_on_person')" = '[{"number":2,"decisions":["Whether refunds count"]},{"number":1,"decisions":["Which columns the export carries"]}]' ]
}

@test "an issue on a later page of the issue list is placed (#3788)" {
  issue 1
  cp "$GH_DIR/issues.json" "$GH_DIR/issues-2.json"
  echo '[]' > "$GH_DIR/issues.json"
  issue 2
  facts 1 orders; facts 2 orders
  plan
  [ "$status" -eq 0 ]
  [ "$(q '.lanes')" = '[{"lane":"orders","now":1,"queue":[2]}]' ]
}

@test "no open issue gives a plan with no lanes (#3788)" {
  plan
  [ "$status" -eq 0 ]
  [ "$(q '[.lanes, .waiting_on_person, .unplaced]')" = '[[],[],[]]' ]
}

# --- the facts read (#3825) ----------------------------------------------------------

# many <from> <to> <file> — open issues <from>..<to>, no labels and no blockers, as one page
many() {
  jq -n --argjson a "$1" --argjson b "$2" \
    '[range($a; $b + 1) | {number: ., labels: {nodes: []}, blockedBy: {nodes: []}}]' > "$GH_DIR/$3"
}

@test "over 100 open issues on two pages make no per-issue call, and more issues on the same pages add none (#3825)" {
  many 1 3 issues.json
  facts 1 orders
  plan
  [ "$status" -eq 0 ]
  local few
  few="$(wc -l < "$GH_DIR/log" | tr -d ' ')"
  [ "$few" -eq 2 ]
  rm "$GH_DIR/log"
  many 1 100 issues.json; many 101 150 issues-2.json
  facts 150 billing
  plan
  [ "$status" -eq 0 ]
  [ "$output" = 'groom-plan: 2 lanes, 2 placed, 148 unplaced' ]
  [ "$(wc -l < "$GH_DIR/log" | tr -d ' ')" -eq "$few" ]
  contains "$(tr -s ' ' < "$GH_DIR/log")" \
    'issues(states: OPEN, first: 100, after: $endCursor) { pageInfo { hasNextPage endCursor } nodes { number labels(first: 100)'
  run grep -c 'issues/[0-9]*/comments' "$GH_DIR/log"
  [ "$output" = 0 ]
}

@test "an issue with more than 100 comments adds one call for that issue, whose later page holds its facts (#3825)" {
  issue 1; issue 2
  echo '[{"id": 1, "body": "ordinary", "author_association": "OWNER"}]' > "$GH_DIR/comments-1.json"
  facts 1 orders
  mv "$GH_DIR/comments-1.json" "$GH_DIR/comments2-1.json"
  echo '[{"id": 9, "body": "ordinary", "author_association": "OWNER"}]' > "$GH_DIR/comments-1.json"
  facts 2 billing
  plan
  [ "$status" -eq 0 ]
  [ "$(q '.lanes')" = '[{"lane":"billing","now":2,"queue":[]},{"lane":"orders","now":1,"queue":[]}]' ]
  [ "$(wc -l < "$GH_DIR/log" | tr -d ' ')" -eq 3 ]
  [ "$(grep -c 'issue(number: \$number)' "$GH_DIR/log")" -eq 1 ]
  contains "$(grep 'issue(number: \$number)' "$GH_DIR/log")" '-F number=1 -f endCursor=cursor-1'
}

@test "an issue opened between the two reads is read on its own, one closed between them is left out (#3825)" {
  issue 1; issue 2
  facts 1 orders; facts 2 billing
  echo 2 > "$GH_DIR/readall-skip"
  jq -n '[{number: 9}]' > "$GH_DIR/readall-extra.json"
  plan
  [ "$status" -eq 0 ]
  [ "$output" = 'groom-plan: 2 lanes, 2 placed, 0 unplaced' ]
  [ "$(q '.lanes')" = '[{"lane":"billing","now":2,"queue":[]},{"lane":"orders","now":1,"queue":[]}]' ]
  [ "$(q '.unplaced')" = '[]' ]
  [ "$(grep -c '^api --paginate repos/acme/widgets/issues/2/comments?per_page=100$' "$GH_DIR/log")" -eq 1 ]
  [ "$(grep -c 'issues/[0-9]*/comments' "$GH_DIR/log")" -eq 1 ]
}

@test "an issue opened between the two reads with no facts, or with two facts comments, is unplaced with read's reason (#3825)" {
  issue 1; issue 2
  facts 1 orders
  echo 2 > "$GH_DIR/readall-skip"
  plan
  [ "$status" -eq 0 ]
  [ "$output" = 'groom-plan: 1 lanes, 1 placed, 1 unplaced' ]
  [ "$(q '.unplaced')" = '[{"number":2,"reason":"no grooming facts"}]' ]
  jq -n '[{id: 1, body: "<!-- groom/v1 -->\nx", author_association: "OWNER"},
    {id: 2, body: "<!-- groom/v1 -->\ny", author_association: "OWNER"}]' > "$GH_DIR/comments-2.json"
  plan
  [ "$status" -eq 0 ]
  [ "$(q '.unplaced')" = '[{"number":2,"reason":"facts unreadable: acme/widgets#2 has 2 facts comments: 1, 2"}]' ]
}

@test "a gh failure reading an issue opened between the two reads is exit 3 naming it, and writes no plan (#3825)" {
  issue 1; issue 2
  facts 1 orders; facts 2 billing
  echo 2 > "$GH_DIR/readall-skip"
  GH_FAIL=rest plan
  [ "$status" -eq 3 ]
  [ "$stderr" = 'groom-plan.zsh: gh failed reading the facts of acme/widgets#2' ]
  [ ! -e "$PLAN" ]
}

# --- --inputs ----------------------------------------------------------------------

@test "--inputs with empty arrays gives the same plan as no --inputs (#3788)" {
  issue 1 '' 3; issue 2 'priority: high'; issue 3; issue 4
  facts 1 orders; facts 2 orders; facts 3 billing; facts 4 'orders,billing'
  plan
  [ "$status" -eq 0 ]
  jq -c 'del(.taken_at)' "$PLAN" > "$BATS_TEST_TMPDIR/without.json"
  echo '{"marks": [], "dates": []}' > "$BATS_TEST_TMPDIR/inputs.json"
  plan --inputs "$BATS_TEST_TMPDIR/inputs.json"
  [ "$status" -eq 0 ]
  [ "$(jq -c 'del(.taken_at)' "$PLAN")" = "$(cat "$BATS_TEST_TMPDIR/without.json")" ]
}

@test "--inputs that is not { marks: [], dates: [] } is a usage error (#3788)" {
  issue 1
  facts 1 orders
  printf '{"marks": []}' > "$BATS_TEST_TMPDIR/inputs.json"
  plan --inputs "$BATS_TEST_TMPDIR/inputs.json"
  [ "$status" -eq 2 ]
  contains "$stderr" '--inputs must be one object'
  printf '{"marks": [{"before": 1}], "dates": []}' > "$BATS_TEST_TMPDIR/inputs.json"
  plan --inputs "$BATS_TEST_TMPDIR/inputs.json"
  [ "$status" -eq 2 ]
  contains "$stderr" 'marks and dates are defined by #3200; only empty arrays are accepted'
  plan --inputs "$BATS_TEST_TMPDIR/absent.json"
  [ "$status" -eq 2 ]
  contains "$stderr" 'cannot read --inputs'
  [ ! -e "$PLAN" ]
}

# --- usage and failures ------------------------------------------------------------

@test "usage errors exit 2 and make no gh call (#3788)" {
  run --separate-stderr "$SCRIPT" --out "$PLAN"
  [ "$status" -eq 2 ]
  contains "$stderr" '--repo is required'
  run --separate-stderr "$SCRIPT" --repo acme --out "$PLAN"
  [ "$status" -eq 2 ]
  run --separate-stderr "$SCRIPT" --repo acme/widgets
  [ "$status" -eq 2 ]
  contains "$stderr" '--out is required'
  run --separate-stderr "$SCRIPT" --repo acme/widgets --out "$BATS_TEST_TMPDIR/no/such/plan.json"
  [ "$status" -eq 2 ]
  run --separate-stderr "$SCRIPT" --repo acme/widgets --out "$PLAN" --bogus
  [ "$status" -eq 2 ]
  run --separate-stderr "$SCRIPT" --repo acme/widgets --out
  [ "$status" -eq 2 ]
  contains "$stderr" '--out needs a value'
  [ ! -e "$GH_DIR/log" ]
  run --separate-stderr "$SCRIPT" --help
  [ "$status" -eq 0 ]
  contains "$output" 'usage: groom-plan.zsh --repo <owner/name> [--inputs <inputs.json>] --out <plan.json>'
}

@test "a gh failure on the issue list or on an issue's comments exits 3 and writes no plan (#3788)" {
  issue 1
  facts 1 orders
  GH_FAIL=graphql plan
  [ "$status" -eq 3 ]
  contains "$stderr" 'gh failed listing the open issues of acme/widgets'
  GH_FAIL=comments plan
  [ "$status" -eq 3 ]
  [ "$stderr" = 'groom-plan.zsh: gh failed reading the facts of acme/widgets' ]
  [ ! -e "$PLAN" ]
}

@test "it writes nothing to GitHub: every gh call is a read (#3788)" {
  issue 1; issue 2
  facts 1 orders
  plan
  [ "$status" -eq 0 ]
  run grep -cv -e '^api graphql --paginate ' -e '^api --paginate repos/acme/widgets/issues/[0-9]*/comments?per_page=100$' "$GH_DIR/log"
  [ "$output" = 0 ]
}

@test "an --out it cannot write exits 2 and leaves no plan or temporary file (#3826)" {
  issue 1
  facts 1 orders
  mkdir "$BATS_TEST_TMPDIR/ro"
  chmod 555 "$BATS_TEST_TMPDIR/ro"
  if [ -w "$BATS_TEST_TMPDIR/ro" ]; then
    chmod 755 "$BATS_TEST_TMPDIR/ro"
    skip "a mode-555 directory is still writable here (running as root)"
  fi
  run --separate-stderr "$SCRIPT" --repo acme/widgets --out "$BATS_TEST_TMPDIR/ro/plan.json"
  chmod 755 "$BATS_TEST_TMPDIR/ro"
  [ "$status" -eq 2 ]
  contains "$stderr" 'groom-plan.zsh: cannot write --out: '"$BATS_TEST_TMPDIR/ro/plan.json"
  [ -z "$(ls -A "$BATS_TEST_TMPDIR/ro")" ]
  run --separate-stderr "$SCRIPT" --repo acme/widgets --out "$BATS_TEST_TMPDIR/no/such/plan.json"
  [ "$status" -eq 2 ]
  contains "$stderr" '--out names a file in a directory that does not exist'
}

@test "a missing jq or groom-facts.zsh exits 3 before any gh call (#3826)" {
  mkdir "$BATS_TEST_TMPDIR/nojq"
  ln -s "$BIN/gh" "$BATS_TEST_TMPDIR/nojq/gh"
  run --separate-stderr /usr/bin/env PATH="$BATS_TEST_TMPDIR/nojq" /bin/zsh "$SCRIPT" --repo acme/widgets --out "$PLAN"
  [ "$status" -eq 3 ]
  [ "$stderr" = 'groom-plan.zsh: jq is not on PATH' ]
  mkdir "$BATS_TEST_TMPDIR/alone"
  cp "$SCRIPT" "$BATS_TEST_TMPDIR/alone/groom-plan.zsh"
  run --separate-stderr "$BATS_TEST_TMPDIR/alone/groom-plan.zsh" --repo acme/widgets --out "$PLAN"
  [ "$status" -eq 3 ]
  [ "$stderr" = 'groom-plan.zsh: groom-facts.zsh is missing beside groom-plan.zsh' ]
  [ ! -e "$GH_DIR/log" ]
  [ ! -e "$PLAN" ]
}

@test "a plan build that fails exits 3 and writes no plan (#3826)" {
  issue 1
  facts 1 orders
  local real
  real="$(command -v jq)"
  printf '#!/bin/sh\ncase "$*" in *groom-plan/v1*) echo "jq: error: boom" >&2; exit 5 ;; esac\nexec "%s" "$@"\n' "$real" > "$BIN/jq"
  chmod +x "$BIN/jq"
  plan
  [ "$status" -eq 3 ]
  contains "$stderr" 'groom-plan.zsh: building the plan failed: jq: error: boom'
  [ ! -e "$PLAN" ]
}

@test "an issue list with no repository object exits 3 and writes no plan (#3826)" {
  printf '#!/bin/sh\necho '"'"'{"data":{"repository":null}}'"'"'\n' > "$BIN/gh"
  plan
  [ "$status" -eq 3 ]
  [ "$stderr" = 'groom-plan.zsh: gh gave an unreadable issue list for acme/widgets' ]
  [ ! -e "$PLAN" ]
}

@test "a read-all that fails for a reason other than gh exits 3 and writes no plan (#3826)" {
  mkdir "$BATS_TEST_TMPDIR/stubbed"
  cp "$SCRIPT" "$BATS_TEST_TMPDIR/stubbed/groom-plan.zsh"
  printf '#!/bin/sh\necho "groom-facts.zsh: boom" >&2\nexit 2\n' > "$BATS_TEST_TMPDIR/stubbed/groom-facts.zsh"
  chmod +x "$BATS_TEST_TMPDIR/stubbed/groom-facts.zsh"
  run --separate-stderr "$BATS_TEST_TMPDIR/stubbed/groom-plan.zsh" --repo acme/widgets --out "$PLAN"
  [ "$status" -eq 3 ]
  [ "$stderr" = 'groom-plan.zsh: groom-facts.zsh read-all failed for acme/widgets (exit 2): groom-facts.zsh: boom' ]
  [ ! -e "$PLAN" ]
}

@test "read-all output that cannot be read exits 3 and writes no plan (#3958)" {
  issue 1
  mkdir "$BATS_TEST_TMPDIR/stubbed"
  cp "$SCRIPT" "$BATS_TEST_TMPDIR/stubbed/groom-plan.zsh"
  printf '#!/bin/sh\necho "not a facts line"\n' > "$BATS_TEST_TMPDIR/stubbed/groom-facts.zsh"
  chmod +x "$BATS_TEST_TMPDIR/stubbed/groom-facts.zsh"
  run --separate-stderr "$BATS_TEST_TMPDIR/stubbed/groom-plan.zsh" --repo acme/widgets --out "$PLAN"
  [ "$status" -eq 3 ]
  [ "$(printf '%s\n' "$stderr" | tail -n 1)" = 'groom-plan.zsh: groom-facts.zsh read-all gave unreadable lines for acme/widgets' ]
  [ ! -e "$PLAN" ]
}

@test "a read of one issue that fails for a reason other than gh exits 3 and writes no plan (#3958)" {
  issue 1
  mkdir "$BATS_TEST_TMPDIR/stubbed"
  cp "$SCRIPT" "$BATS_TEST_TMPDIR/stubbed/groom-plan.zsh"
  printf '#!/bin/sh\ncase "$1" in read-all) exit 0 ;; esac\necho "groom-facts.zsh: boom" >&2\nexit 2\n' \
    > "$BATS_TEST_TMPDIR/stubbed/groom-facts.zsh"
  chmod +x "$BATS_TEST_TMPDIR/stubbed/groom-facts.zsh"
  run --separate-stderr "$BATS_TEST_TMPDIR/stubbed/groom-plan.zsh" --repo acme/widgets --out "$PLAN"
  [ "$status" -eq 3 ]
  [ "$stderr" = 'groom-plan.zsh: groom-facts.zsh read failed for acme/widgets#1 (exit 2): groom-facts.zsh: boom' ]
  [ ! -e "$PLAN" ]
}

@test "a read of one issue that exits 0 with output that is not JSON exits 3 and writes no plan (#3980)" {
  issue 1
  issue 2
  mkdir "$BATS_TEST_TMPDIR/stubbed"
  cp "$SCRIPT" "$BATS_TEST_TMPDIR/stubbed/groom-plan.zsh"
  printf '#!/bin/sh\ncase "$1" in read-all) exit 0 ;; esac\necho "not a facts block"\n' \
    > "$BATS_TEST_TMPDIR/stubbed/groom-facts.zsh"
  chmod +x "$BATS_TEST_TMPDIR/stubbed/groom-facts.zsh"
  run --separate-stderr "$BATS_TEST_TMPDIR/stubbed/groom-plan.zsh" --repo acme/widgets --out "$PLAN"
  [ "$status" -eq 3 ]
  [ "$stderr" = 'groom-plan.zsh: groom-facts.zsh read gave unreadable facts for acme/widgets#1' ]
  [ -z "$output" ]
  [ ! -e "$PLAN" ]
}

# --- the contract ------------------------------------------------------------------

contract() {
  awk 'f && /^## /{exit} /^## Grooming plan \(`groom-plan\/v1`\)$/{f=1} f' "$REPO_ROOT/ARCHITECTURE.md" | tr -s '[:space:]' ' '
}

@test "the contract section exists once, after the grooming report contract (#3788)" {
  [ "$(grep -c '^## Grooming plan (`groom-plan/v1`)$' "$REPO_ROOT/ARCHITECTURE.md")" -eq 1 ]
  [ "$(awk '/^## /{n++} /^## Grooming report contract/{r=n} /^## Grooming plan \(/{p=n} END{print p - r}' "$REPO_ROOT/ARCHITECTURE.md")" = 1 ]
}

@test "the contract states the order, the lanes and the runs-now rule the script applies (#3788)" {
  local s
  s="$(contract)"
  contains "$s" '**Declared dependencies.** A blocked issue never comes before its blocker. Only an edge to an open issue of the same repository orders anything'
  contains "$s" 'An open issue with no facts still holds back the issues it blocks.'
  contains "$s" '**Priority**: `priority: high`, then no priority label, then `priority: low`. An issue carrying both labels counts as `high`.'
  contains "$s" '**Filing order**, the issue number.'
  contains "$s" 'until then only empty arrays are accepted, and an `--inputs` file with empty arrays gives the same plan as none.'
  contains "$s" 'each plugin `touches.plugins` names is a lane instead, since two changes to one plugin collide on its version number, and an issue that names two plugins occupies both lanes.'
  contains "$s" 'Walking the order, an issue **runs now** when no open issue of the same repository blocks it and none of its lanes is taken yet. It then takes every one of its lanes. Any other issue with facts **queues** in each of its lanes, in the order'"'"'s sequence.'
}

@test "the contract's example plan has the document's keys and follows its runs-now rule (#3788)" {
  local example
  example="$(contract_raw | sed -n '/^```json$/,/^```$/p' | sed '1d;$d')"
  [ "$(jq -c 'keys' <<< "$example")" = '["lanes","repo","schema","taken_at","unplaced","waiting_on_person"]' ]
  [ "$(jq -c '[.lanes[] | keys]' <<< "$example")" = '[["lane","now","queue"],["lane","now","queue"]]' ]
  [ "$(jq -c '[.lanes[].now]' <<< "$example")" = '[12,12]' ]
  contains "$(contract)" 'The example'"'"'s issue #12 names two plugins, so it runs now in both lanes, and #14 queues behind it in `orders`.'
  contains "$(contract)" 'It exits 0 when the plan is written; 2 on a usage error, an `--inputs` file it cannot read or one that is not `{ "marks": [], "dates": [] }` with empty arrays, or an `--out` it cannot write or whose directory does not exist; 3 on a `gh` failure, on a missing `jq` or `groom-facts.zsh`, on a `groom-facts.zsh` `read-all` that fails for a reason other than `gh`, on a `groom-facts.zsh` `read` that exits with a code other than 0, 1 or 3, on a `groom-facts.zsh` `read` that exits 0 with output that is not JSON, on `read-all` output it cannot read, or on a plan build that fails; and 4 on a dependency cycle among the open issues, which it names on stderr as `dependency cycle: #2 is blocked by #3 is blocked by #2`. On 2, 3 and 4 it writes no plan.'
  contains "$(contract)" 'writes the plan to `--out` and prints one line, `groom-plan: <n> lanes, <n> placed, <n> unplaced`.'
}

@test "the script's header lists the exits the contract names (#3826)" {
  local h
  h="$(sed -n '/^# Exit codes:$/,/^$/p' "$SCRIPT" | sed 's/^# *//' | tr -s '[:space:]' ' ')"
  contains "$h" '2 usage, an --inputs file that cannot be read or breaks its shape, or an --out it cannot write or whose directory does not exist'
  contains "$h" '3 a gh failure, jq or groom-facts.zsh missing, a groom-facts.zsh read-all that fails for a reason other than gh, a groom-facts.zsh read that exits with a code other than 0, 1 or 3, a groom-facts.zsh read that exits 0 with output that is not JSON, read-all output it cannot read, or a failed plan build'
  contains "$h" '4 a dependency cycle among the open issues, named on stderr'
  contains "$h" 'no plan is written on 2, 3 or 4'
}

contract_raw() {
  awk 'f && /^## /{exit} /^## Grooming plan \(`groom-plan\/v1`\)$/{f=1} f' "$REPO_ROOT/ARCHITECTURE.md"
}
