#!/usr/bin/env bats
#
# groom-evidence.zsh (#3782, epic #3197): the backlog groomer's evidence, what can
# be proven about each open issue without AI. A stub `gh` answers the script's
# five named GraphQL queries from $GH_DIR/issues.json, a list of GraphQL issue
# nodes, and logs every call, so no test reaches GitHub.

bats_require_minimum_version 1.5.0

load assertions

setup() {
  unset GITHUB_ACTIONS GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  SCRIPT="$REPO_ROOT/product/scripts/groom-evidence.zsh"
  BIN="$BATS_TEST_TMPDIR/bin"
  GH_DIR="$BATS_TEST_TMPDIR/gh"
  BLOCK="$REPO_ROOT/tests/fixtures/product-groom/block.json"
  OUT="$BATS_TEST_TMPDIR/evidence.json"
  mkdir -p "$BIN" "$GH_DIR"
  export GH_DIR
  echo '[]' > "$GH_DIR/issues.json"
  stub_gh
}

# gh: one $GH_DIR/log line per call, naming the query and its -F number when it
# has one. It answers
#   GroomOpen      every OPEN node of issues.json, in pages of 25, as gh --paginate prints them
#   GroomIssue     the node -F number names, or a GraphQL error when there is none
#   GroomComments  $GH_DIR/comments-<n>.json, the issue's whole comment list, in one page
#   GroomTimeline  $GH_DIR/timeline-<n>.json, the issue's whole timeline, in one page
#   GroomStories   the state of each issue the query names, open or closed; as GitHub
#                  does, null and a NOT_FOUND error, and exit 1, for a number with no
#                  issue. GH_STORY_ERROR=<type> adds an error of that type.
# Without --paginate a paged query answers its first page only: 25 issues, 100
# comments or 100 events. GH_FAIL=<query name> fails that query, and
# GH_NULL=<query name> answers it with a null repository; anything else exits 1.
# Each query's text is kept in $GH_DIR/query-<query name>.
stub_gh() {
  cat > "$BIN/gh" <<'EOF'
#!/bin/sh
q=""; n=""; paged=""
for a in "$@"; do
  case "$a" in
    --paginate) paged=1 ;;
    query=*) q="$(printf '%s' "$a" | sed -n 's/^query=query \([A-Za-z]*\).*/\1/p' | head -n 1)"
      printf '%s' "${a#query=}" > "$GH_DIR/query-$q" ;;
    number=*) n="${a#number=}" ;;
  esac
done
echo "$1 $2 $q${n:+ $n}" >> "$GH_DIR/log"
[ "$1 $2" = "api graphql" ] || { echo "stub gh: unexpected call: $*" >&2; exit 1; }
[ "${GH_FAIL:-}" != "$q" ] || { echo "HTTP 502: Bad Gateway" >&2; exit 1; }
[ "${GH_NULL:-}" != "$q" ] || { echo '{"data":{"repository":null}}'; exit 0; }
i="$GH_DIR/issues.json"
case "$q" in
  GroomOpen)
    jq -c --arg p "$paged" '[.[] | select(.state == "OPEN")] | . as $all
      | [range(0; length; 25) | select($p != "" or . == 0)] as $starts
      | if length == 0 then {data: {repository: {issues: {pageInfo: {hasNextPage: false, endCursor: null},
          nodes: []}}}}
        else $starts[] as $s | {data: {repository: {issues: {pageInfo: {hasNextPage: ($s + 25 < ($all | length)),
          endCursor: "c\($s)"}, nodes: $all[$s:$s + 25]}}}} end' "$i" ;;
  GroomIssue)
    jq -e --argjson n "$n" 'any(.[]; .number == $n)' "$i" >/dev/null \
      || { echo "GraphQL: Could not resolve to an Issue with the number of $n." >&2; exit 1; }
    jq -c --argjson n "$n" '{data: {repository: {issue: (.[] | select(.number == $n))}}}' "$i" ;;
  GroomComments)
    jq -c --arg p "$paged" '{data: {repository: {issue: {comments: {pageInfo: {hasNextPage: false, endCursor: null},
      nodes: (if $p != "" then . else .[0:100] end)}}}}}' "$GH_DIR/comments-$n.json" ;;
  GroomTimeline)
    jq -c --arg p "$paged" '{data: {repository: {issue: {timelineItems: {pageInfo: {hasNextPage: false,
      endCursor: null}, nodes: (if $p != "" then . else .[0:100] end)}}}}}' "$GH_DIR/timeline-$n.json" ;;
  GroomStories)
    jq -c --arg q "$(cat "$GH_DIR/query-$q")" --arg extra "${GH_STORY_ERROR:-}" '. as $all
      | [$q | scan("s[0-9]+: issue\\(number: ([0-9]+)\\)") | .[0] | tonumber] as $want
      | [$want[] | . as $n | {key: "s\($n)", value: ([$all[] | select(.number == $n) | {number, state}] | first)}] as $got
      | ([$got[] | select(.value == null) | {type: "NOT_FOUND", path: ["repository", .key]}]
          + (if $extra == "" then [] else [{type: $extra}] end)) as $errors
      | {data: {repository: ($got | from_entries)}} + (if $errors == [] then {} else {errors: $errors} end)' \
      "$i" > "$GH_DIR/stories.out"
    cat "$GH_DIR/stories.out"
    if grep -q '"errors"' "$GH_DIR/stories.out"; then echo "gh: Could not resolve" >&2; exit 1; fi ;;
  *) echo "stub gh: unexpected query: $*" >&2; exit 1 ;;
esac
EOF
  chmod +x "$BIN/gh"
  export PATH="$BIN:$PATH"
}

calls() { cat "$GH_DIR/log" 2>/dev/null; }

# ago <days> [<extra seconds>] — the UTC time that long before now, as GitHub writes it
ago() {
  jq -nr --argjson d "$1" --argjson s "${2:-0}" 'now - $d * 86400 - $s | floor | todate'
}

# issue <number> [<jq update>] — add one open issue node to the stub, touched a day ago
issue() {
  local touched
  touched="$(ago 1)"
  jq --argjson n "$1" --arg t "$touched" ". + [{number: \$n, title: \"Widget export \(\$n)\",
    body: \"The export drops the last row.\", state: \"OPEN\", createdAt: \"2026-01-05T09:00:00Z\",
    updatedAt: \$t, lastEditedAt: null, labels: {nodes: []}, parent: null, subIssuesSummary: {total: 0},
    comments: {pageInfo: {hasNextPage: false}, nodes: []},
    timelineItems: {pageInfo: {hasNextPage: false}, nodes: []},
    closedByPullRequestsReferences: {nodes: []}} | (${2:-.})]" "$GH_DIR/issues.json" > "$GH_DIR/i.new"
  mv "$GH_DIR/i.new" "$GH_DIR/issues.json"
}

# pr <number> <merged> <title> <body> — a pull request as the timeline's cross-reference names it
pr() {
  jq -nc --argjson n "$1" --argjson m "$2" --arg t "$3" --arg b "$4" \
    '{__typename: "CrossReferencedEvent", source: {number: $n, title: $t, body: $b, merged: $m,
      repository: {nameWithOwner: "acme/widgets"}}}'
}

# merged_pr <number> <mergedAt> <title> <body> — a merged pull request, with its merge time, as a cross-reference
merged_pr() { pr "$1" true "$3" "$4" | jq -c --arg at "$2" '.source.mergedAt = $at'; }

# reopened <createdAt> — a reopen event of the issue
reopened() { jq -nc --arg at "$1" '{__typename: "ReopenedEvent", createdAt: $at}'; }

# entry <number> — the output's entry for that issue, compact
entry() { jq -c --argjson n "$1" '.issues[] | select(.number == $n)' "$OUT"; }

# spun_body <story> — the body the real test-case-spinout.zsh gives a test case of that story
spun_body() {
  local dir="$BATS_TEST_TMPDIR/spin"
  mkdir -p "$dir"
  printf '%s\n' '#!/bin/sh' 'while [ $# -gt 0 ]; do' \
    '  [ "$1" != --body ] || printf "%s" "$2" > "$SPIN_BODY"' '  shift' 'done' \
    'echo https://github.com/acme/widgets/issues/900' > "$dir/gh"
  chmod +x "$dir/gh"
  echo '{"test_cases": [{"id": "tc-happy-export", "kind": "happy", "tooling": "cli", "shape": "export -> exit 0"}]}' \
    > "$dir/spec.json"
  SPIN_BODY="$dir/body" PATH="$dir:$PATH" "$REPO_ROOT/development/skills/refine-issue/scripts/test-case-spinout.zsh" \
    --repo acme/widgets --story "$1" --spec "$dir/spec.json" >/dev/null 2>&1
  cat "$dir/body"
}

# test_case <number> <body> — add one open test-case issue with that body and no native parent
test_case() { issue "$1" ".labels.nodes = [{name: \"test-case\"}] | .body = $(jq -n --arg b "$2" '$b')"; }

run_evidence() { run --separate-stderr "$SCRIPT" --repo acme/widgets --out "$OUT" "$@"; }

# --- the document ---------------------------------------------------------------------

@test "the document: schema, repo, taken_at and one entry per open issue with every field (#3782)" {
  issue 7 '.labels.nodes = [{name: "bug"}, {name: "area:export"}]'
  issue 8 '.state = "CLOSED"'
  run_evidence
  [ "$status" -eq 0 ]
  [ "$(jq -r '.schema' "$OUT")" = groom-evidence/v1 ]
  [ "$(jq -r '.repo' "$OUT")" = acme/widgets ]
  [ "$(jq -r '.taken_at | test("^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$")' "$OUT")" = true ]
  [ "$(jq -c '[.issues[].number]' "$OUT")" = '[7]' ]
  [ "$(entry 7 | jq -c 'keys')" = \
    '["blocked_by","created_at","fingerprint","hints","labels","number","parent","proven","sub_issues","title","updated_at"]' ]
  [ "$(entry 7 | jq -c '[.title, .labels, .created_at, .parent, .sub_issues, .blocked_by, .proven, .hints]')" = \
    '["Widget export 7",["bug","area:export"],"2026-01-05T09:00:00Z",null,0,[],null,[]]' ]
  [ "$(entry 7 | jq -r '.fingerprint | test("^[0-9a-f]{64}$")')" = true ]
  [ "$(calls)" = 'api graphql GroomOpen' ]
}

@test "--issue reads only the named issues, once each, skips a closed one and never lists the backlog (#3782)" {
  issue 7
  issue 8
  issue 9 '.state = "CLOSED"'
  run_evidence --issue 8 --issue 9 --issue 8
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  [ "$(jq -c '[.issues[].number]' "$OUT")" = '[8]' ]
  contains "$stderr" "#9 is not open; skipped"
  [ "$(calls)" = "$(printf '%s\n' 'api graphql GroomIssue 8' 'api graphql GroomIssue 9')" ]
}

@test "an empty backlog, or --issue naming only a closed issue, writes an empty issue list (#3782)" {
  run_evidence
  [ "$status" -eq 0 ]
  [ "$(jq -c '.issues' "$OUT")" = '[]' ]
  rm -f "$OUT"
  issue 9 '.state = "CLOSED"'
  run_evidence --issue 9
  [ "$status" -eq 0 ]
  [ "$(jq -c '.issues' "$OUT")" = '[]' ]
  contains "$stderr" "#9 is not open; skipped"
}

@test "without --issue every open issue appears, paging past 1,000 (1,200 open issues) (#3782)" {
  jq -n '[range(1; 1201) | {number: ., title: "Report \(.)", body: "", state: "OPEN",
    createdAt: "2026-01-05T09:00:00Z", updatedAt: "2026-12-01T09:00:00Z", lastEditedAt: null,
    labels: {nodes: []}, parent: null, subIssuesSummary: {total: 0},
    comments: {pageInfo: {hasNextPage: false}, nodes: []},
    timelineItems: {pageInfo: {hasNextPage: false}, nodes: []},
    closedByPullRequestsReferences: {nodes: []}}]' > "$GH_DIR/issues.json"
  run_evidence
  [ "$status" -eq 0 ]
  [ "$(jq '.issues | length' "$OUT")" -eq 1200 ]
  [ "$(jq -c '[.issues[0].number, .issues[-1].number]' "$OUT")" = '[1,1200]' ]
  [ "$(jq '[.issues[].fingerprint] | unique | length' "$OUT")" -eq 1200 ]
}

# --- close-done -----------------------------------------------------------------------

@test "a merged pull request that closes the open issue with a closing keyword proves close-done (#3782)" {
  issue 12 ".timelineItems.nodes = [$(pr 40 true 'feat: export every row' 'Fixes: #12')]"
  run_evidence
  [ "$status" -eq 0 ]
  [ "$(entry 12 | jq -r '.proven.verdict')" = close-done ]
  [ "$(entry 12 | jq -c '.proven.evidence')" = \
    '["pull request #40, merged, closes the issue with a closing keyword: feat: export every row"]' ]
  [ "$(entry 12 | jq -c '.hints')" = '[]' ]
}

@test "every closing keyword and reference form proves close-done; a longer number does not (#3782)" {
  local i=0 text
  for text in 'Closes #12' 'closed #12' 'CLOSE #12' 'fix #12' 'Fixed #12' 'resolves #12' 'Resolved: #12' \
    'resolve acme/widgets#12' 'Fixes https://github.com/acme/widgets/issues/12'; do
    i=$(( i + 1 ))
    issue $(( 100 + i )) ".number = 12 | .timelineItems.nodes = [$(pr $(( 40 + i )) true 'a fix' "$text")]"
    run_evidence
    [ "$status" -eq 0 ]
    [ "$(entry 12 | jq -r '.proven.verdict')" = close-done ]
    echo '[]' > "$GH_DIR/issues.json"
  done
  issue 12 ".timelineItems.nodes = [$(pr 41 true 'a fix' 'Closes #123'), $(pr 42 true 'a fix' 'prefix #12')]"
  run_evidence
  [ "$status" -eq 0 ]
  [ "$(entry 12 | jq -c '.proven')" = null ]
}

@test "a pull request titled (#12 part 3) only names the issue: a hint with its title, proven null (#3782)" {
  issue 12 ".timelineItems.nodes = [$(pr 40 true 'feat: export rows (#12 part 3)' 'Part of #12.')]"
  run_evidence
  [ "$status" -eq 0 ]
  [ "$(entry 12 | jq -c '.proven')" = null ]
  [ "$(entry 12 | jq -c '[.hints[] | [.kind, .number, .repo, .closing_keyword]]')" = \
    '[["pull-request",40,"acme/widgets",false]]' ]
  [ "$(entry 12 | jq -r '.hints[0].title')" = 'feat: export rows (#12 part 3)' ]
  [ "$(entry 12 | jq -c '.hints[0] | keys')" = '["closing_keyword","kind","number","repo","title"]' ]
}

@test "an unmerged pull request with a closing keyword proves nothing and is no hint (#3782)" {
  issue 12 ".timelineItems.nodes = [$(pr 40 false 'feat: export rows' 'Closes #12')]"
  run_evidence
  [ "$(entry 12 | jq -c '[.proven, .hints]')" = '[null,[]]' ]
}

@test "a pull request from another repository proves close-done only with this repository's full reference (#3782)" {
  local bare full text
  bare="$(pr 40 true 'a fix' 'Closes #12' | jq -c '.source.repository.nameWithOwner = "acme/other"')"
  issue 12 ".timelineItems.nodes = [$bare]"
  run_evidence
  [ "$(entry 12 | jq -c '.proven')" = null ]
  [ "$(entry 12 | jq -c '[.hints[] | [.number, .repo, .closing_keyword]]')" = '[[40,"acme/other",false]]' ]
  for text in 'Closes acme/widgets#12' 'Fixes https://github.com/acme/widgets/issues/12'; do
    full="$(pr 41 true 'a fix' "$text" | jq -c '.source.repository.nameWithOwner = "acme/other"')"
    echo '[]' > "$GH_DIR/issues.json"
    issue 12 ".timelineItems.nodes = [$full]"
    run_evidence
    [ "$status" -eq 0 ]
    [ "$(entry 12 | jq -r '.proven.verdict')" = close-done ]
  done
}

@test "a reopen later than the closing pull request's merge proves nothing; the pull request stays a hint (#3814)" {
  issue 12 ".timelineItems.nodes = [$(merged_pr 40 2026-03-01T10:00:00Z 'feat: export every row' 'Fixes #12'),
    $(reopened 2026-03-02T08:00:00Z)]"
  run_evidence
  [ "$status" -eq 0 ]
  [ "$(entry 12 | jq -c '.proven')" = null ]
  [ "$(entry 12 | jq -c '[.hints[] | [.kind, .number, .repo, .closing_keyword]]')" = \
    '[["pull-request",40,"acme/widgets",true]]' ]
  [ "$(entry 12 | jq -c '.hints[0] | keys')" = '["closing_keyword","kind","number","repo","title"]' ]
}

@test "a reopen earlier than the merge, at the same second, or none at all still proves close-done (#3814)" {
  local events
  for events in "$(reopened 2026-02-20T08:00:00Z), $(merged_pr 40 2026-03-01T10:00:00Z 'a fix' 'Closes #12')" \
    "$(merged_pr 40 2026-03-01T10:00:00Z 'a fix' 'Closes #12'), $(reopened 2026-03-01T10:00:00Z)" \
    "$(merged_pr 40 2026-03-01T10:00:00Z 'a fix' 'Closes #12')"; do
    echo '[]' > "$GH_DIR/issues.json"
    issue 12 ".timelineItems.nodes = [$events]"
    run_evidence
    [ "$status" -eq 0 ]
    [ "$(entry 12 | jq -r '.proven.verdict')" = close-done ]
    [ "$(entry 12 | jq -c '.hints')" = '[]' ]
  done
}

@test "only a closing pull request merged after the latest reopen proves close-done; the outdated one is a hint (#3814)" {
  issue 12 ".timelineItems.nodes = [$(reopened 2026-02-20T08:00:00Z),
    $(merged_pr 40 2026-03-01T10:00:00Z 'first fix' 'Closes #12'), $(reopened 2026-03-02T08:00:00Z),
    $(merged_pr 41 2026-03-05T10:00:00Z 'second fix' 'Closes #12'), $(reopened 2026-02-25T08:00:00Z)]"
  run_evidence
  [ "$(entry 12 | jq -r '.proven.verdict')" = close-done ]
  [ "$(entry 12 | jq -c '.proven.evidence')" = \
    '["pull request #41, merged, closes the issue with a closing keyword: second fix"]' ]
  [ "$(entry 12 | jq -c '[.hints[] | [.number, .closing_keyword]]')" = '[[40,true]]' ]
}

@test "a reopen outdates a pull request linked by closedByPullRequestsReferences too (#3814)" {
  issue 12 ".closedByPullRequestsReferences.nodes = [{number: 40, title: \"a fix\", body: \"Closes #12\", merged: true,
    mergedAt: \"2026-03-01T10:00:00Z\", repository: {nameWithOwner: \"acme/widgets\"}}]
    | .timelineItems.nodes = [$(reopened 2026-03-02T08:00:00Z)]"
  run_evidence
  [ "$(entry 12 | jq -c '.proven')" = null ]
  [ "$(entry 12 | jq -c '[.hints[] | [.number, .closing_keyword]]')" = '[[40,true]]' ]
}

@test "a reopen past the timeline's first 100 events still outdates the merge (#3814)" {
  issue 61 '.timelineItems.pageInfo.hasNextPage = true'
  { merged_pr 40 2026-03-01T10:00:00Z 'a fix' 'Closes #61'; reopened 2026-03-02T08:00:00Z; } \
    | jq -s '[range(0; 100) | {__typename: "LabeledEvent", createdAt: "2026-01-06T00:00:00Z"}] + .' \
    > "$GH_DIR/timeline-61.json"
  run_evidence
  [ "$(entry 61 | jq -c '.proven')" = null ]
  [ "$(entry 61 | jq -c '[.hints[] | [.number, .closing_keyword]]')" = '[[40,true]]' ]
  contains "$(calls)" 'api graphql GroomTimeline 61'
}

@test "the script's header says a later reopen outdates the closing pull request (#3814)" {
  local head
  head="$(sed -n '1,/^emulate/s/^#//p' "$SCRIPT" | tr -s '[:space:]' ' ')"
  contains "$head" 'A reopen of the issue later than the pull request'"'"'s merge means the issue was reopened on purpose: that pull request then proves nothing and stays a hint (#3814).'
  contains "$head" 'did not prove it closed, one a later reopen outdates included;'
}

@test "a pull request linked by closedByPullRequestsReferences is read like a cross-reference (#3782)" {
  issue 12 '.closedByPullRequestsReferences.nodes = [{number: 40, title: "a fix", body: "Closes #12", merged: true,
    repository: {nameWithOwner: "acme/widgets"}}]'
  run_evidence
  [ "$(entry 12 | jq -r '.proven.verdict')" = close-done ]
}

# --- the epic guard -------------------------------------------------------------------

@test "an issue with the epic label is never proven; its closing pull request is a hint (#3782)" {
  issue 12 ".labels.nodes = [{name: \"epic\"}] | .timelineItems.nodes = [$(pr 40 true 'a fix' 'Closes #12')]"
  issue 13 '.labels.nodes = [{name: "epic"}, {name: "test-case"}] | .parent = {number: 11, state: "OPEN"}'
  run_evidence
  [ "$status" -eq 0 ]
  [ "$(entry 12 | jq -c '.proven')" = null ]
  [ "$(entry 13 | jq -c '.proven')" = null ]
  [ "$(entry 12 | jq -c '[.hints[] | [.kind, .number, .closing_keyword]]')" = '[["pull-request",40,true]]' ]
}

@test "an issue with sub-issues is never proven, whatever else holds (#3782)" {
  issue 12 ".subIssuesSummary.total = 1 | .labels.nodes = [{name: \"type:idea\"}, {name: \"test-case\"}]
    | .parent = {number: 11, state: \"OPEN\"} | .updatedAt = \"$(ago 400)\"
    | .timelineItems.nodes = [$(pr 40 true 'a fix' 'Closes #12'),
      {__typename: \"MarkedAsDuplicateEvent\", createdAt: \"2026-02-01T00:00:00Z\",
        canonical: {number: 9}, duplicate: {number: 12}}]"
  run_evidence
  [ "$(entry 12 | jq -c '.proven')" = null ]
}

@test "sub_issues is the native sub-issue count, with or without the epic label, and 0 for none (#3816)" {
  issue 12 '.subIssuesSummary.total = 3'
  issue 13 '.subIssuesSummary.total = 1 | .labels.nodes = [{name: "epic"}]'
  issue 14 '.labels.nodes = [{name: "epic"}]'
  issue 15
  run_evidence
  [ "$status" -eq 0 ]
  [ "$(jq -c '[.issues[] | [.number, .sub_issues, .proven]]' "$OUT")" = \
    '[[12,3,null],[13,1,null],[14,0,null],[15,0,null]]' ]
}

@test "the contract in the script's header documents sub_issues (#3816)" {
  local head
  head="$(sed -n '/^emulate/q; s/^# *//p' "$SCRIPT" | tr -s '[:space:]' ' ')"
  contains "$head" '"fingerprint", "parent", "sub_issues", "blocked_by": [], "proven", "hints": []'
  contains "$head" 'sub_issues how many native sub-issues the issue has, open and closed: 0 for none. Above 0 the issue is an epic, with or without the `epic` label.'
  contains "$head" 'An issue with the `epic` label or with `sub_issues` above 0 is never proven.'
}

# --- blocked_by -----------------------------------------------------------------------

# blockers <number> <blocker>... — sets the native blockers of issue <number>, each <n> or <owner/name>#<n>
blockers() {
  local n="$1" b nodes='[]'
  shift
  for b in "$@"; do
    if [[ "$b" == *'#'* ]]; then
      nodes="$(jq -c --arg r "${b%%#*}" --argjson m "${b#*#}" '. + [{number: $m, repository: {nameWithOwner: $r}}]' <<< "$nodes")"
    else
      nodes="$(jq -c --argjson m "$b" '. + [{number: $m, repository: {nameWithOwner: "acme/widgets"}}]' <<< "$nodes")"
    fi
  done
  jq --argjson n "$n" --argjson b "$nodes" 'map(if .number == $n then .blockedBy = {nodes: $b} else . end)' \
    "$GH_DIR/issues.json" > "$GH_DIR/i.new"
  mv "$GH_DIR/i.new" "$GH_DIR/issues.json"
}

@test "an issue natively blocked by #5 carries blocked_by [5], an unblocked one [], with no per-issue call (#3878)" {
  issue 5
  issue 6
  blockers 6 5
  run_evidence
  [ "$status" -eq 0 ]
  [ "$(entry 6 | jq -c '.blocked_by')" = '[5]' ]
  [ "$(entry 5 | jq -c '.blocked_by')" = '[]' ]
  [ "$(calls)" = 'api graphql GroomOpen' ]
  contains "$(cat "$GH_DIR/query-GroomOpen")" 'blockedBy(first: 100) { nodes { number repository { nameWithOwner } } }'
}

@test "--issue reads blocked_by in the issue's own call, and no dependency call follows (#3878)" {
  issue 5
  issue 6
  blockers 6 5
  run_evidence --issue 6 --issue 5
  [ "$status" -eq 0 ]
  [ "$(jq -c '[.issues[] | [.number, .blocked_by]]' "$OUT")" = '[[5,[]],[6,[5]]]' ]
  [ "$(calls)" = "$(printf '%s\n' 'api graphql GroomIssue 6' 'api graphql GroomIssue 5')" ]
  contains "$(cat "$GH_DIR/query-GroomIssue")" 'blockedBy(first: 100) { nodes { number repository { nameWithOwner } } }'
}

@test "blocked_by keeps every same-repository blocker, closed ones too, sorted with no repeats (#3878)" {
  issue 9
  issue 3 '.state = "CLOSED"'
  issue 7
  blockers 9 7 3 7 Acme/Widgets#4
  run_evidence
  [ "$status" -eq 0 ]
  [ "$(entry 9 | jq -c '.blocked_by')" = '[3,4,7]' ]
}

@test "a blocker in another repository is left out of blocked_by (#3878)" {
  issue 9
  blockers 9 acme/gadgets#5 other/widgets#2 8
  run_evidence
  [ "$status" -eq 0 ]
  [ "$(entry 9 | jq -c '.blocked_by')" = '[8]' ]
  blockers 9 acme/gadgets#5
  run_evidence
  [ "$(entry 9 | jq -c '.blocked_by')" = '[]' ]
}

@test "blocked_by is not part of the fingerprint (#3878)" {
  issue 70
  run_evidence
  local base
  base="$(entry 70 | jq -r '.fingerprint')"
  blockers 70 5
  run_evidence
  [ "$(entry 70 | jq -c '.blocked_by')" = '[5]' ]
  [ "$(entry 70 | jq -r '.fingerprint')" = "$base" ]
}

@test "the contract in the script's header documents blocked_by (#3878)" {
  local head
  head="$(sed -n '/^emulate/q; s/^# *//p' "$SCRIPT" | tr -s '[:space:]' ' ')"
  contains "$head" 'blocked_by the numbers of the issue'"'"'s native blockers that are issues of this repository, open or closed, sorted ascending with no repeats: [] for none. Always present.'
  contains "$head" 'A blocker in another repository is left out, since a bare number cannot name it.'
  contains "$head" 'is not part of the fingerprint (#3878).'
}

# --- follows-parent -------------------------------------------------------------------

@test "a test-case issue is proven follows-parent, its evidence naming the parent and its state (#3782)" {
  issue 20 '.labels.nodes = [{name: "test-case"}] | .parent = {number: 19, state: "OPEN"}'
  issue 21 '.labels.nodes = [{name: "test-case"}] | .parent = {number: 18, state: "CLOSED"}'
  run_evidence
  [ "$(entry 20 | jq -c '[.parent, .proven]')" = \
    '[{"number":19,"state":"open"},{"verdict":"follows-parent","evidence":["a test-case of #19, which is open"]}]' ]
  [ "$(entry 21 | jq -c '.proven')" = \
    '{"verdict":"follows-parent","evidence":["a test-case of #18, which is closed"]}' ]
}

@test "a closed parent proves nothing for an issue that is not a test-case (#3782)" {
  issue 22 '.parent = {number: 18, state: "CLOSED"}'
  run_evidence
  [ "$(entry 22 | jq -c '[.parent, .proven]')" = '[{"number":18,"state":"closed"},null]' ]
}

@test "a test-case issue follows its parent even when a pull request closes it (#3782)" {
  issue 20 ".labels.nodes = [{name: \"test-case\"}] | .parent = {number: 19, state: \"OPEN\"}
    | .timelineItems.nodes = [$(pr 40 true 'a fix' 'Closes #20')]"
  run_evidence
  [ "$(entry 20 | jq -r '.proven.verdict')" = follows-parent ]
}

@test "a spun-out test-case with no native parent follows the open story its marker names (#3782)" {
  issue 19
  test_case 20 "$(spun_body 19)"
  run_evidence
  [ "$status" -eq 0 ]
  [ "$(entry 20 | jq -c '[.parent, .proven]')" = \
    '[{"number":19,"state":"open"},{"verdict":"follows-parent","evidence":["a test-case of #19, which is open"]}]' ]
  lacks "$(calls)" GroomStories
}

@test "a spun-out test-case follows a closed story, which the open issues do not hold (#3782)" {
  issue 18 '.state = "CLOSED"'
  test_case 21 "$(spun_body 18)"
  run_evidence
  [ "$status" -eq 0 ]
  [ "$(entry 21 | jq -c '[.parent, .proven]')" = \
    '[{"number":18,"state":"closed"},{"verdict":"follows-parent","evidence":["a test-case of #18, which is closed"]}]' ]
  [ "$(jq -c '[.issues[].number]' "$OUT")" = '[21]' ]
}

@test "--issue looks up a story it was not asked to read, and reads a marker with CRLF line ends (#3782)" {
  issue 19
  test_case 20 "$(spun_body 19 | sed $'s/$/\r/')"
  run_evidence --issue 20
  [ "$status" -eq 0 ]
  [ "$(entry 20 | jq -c '.proven.evidence')" = '["a test-case of #19, which is open"]' ]
  [ "$(jq -c '[.issues[].number]' "$OUT")" = '[20]' ]
}

@test "a native parent wins over the marker, and the marker's story is not looked up (#3782)" {
  issue 18 '.state = "CLOSED"'
  issue 19
  test_case 20 "$(spun_body 18)"
  test_case 21 "$(spun_body 19)"
  jq 'map(if .number == 20 or .number == 21 then .parent = {number: 17, state: "OPEN"} else . end)' "$GH_DIR/issues.json" \
    > "$GH_DIR/i.new"
  mv "$GH_DIR/i.new" "$GH_DIR/issues.json"
  run_evidence
  [ "$(entry 20 | jq -c '[.parent.number, .proven.evidence]')" = '[17,["a test-case of #17, which is open"]]' ]
  [ "$(entry 21 | jq -c '[.parent.number, .proven.evidence]')" = '[17,["a test-case of #17, which is open"]]' ]
  lacks "$(calls)" GroomStories
}

@test "a test-case with no marker, or a malformed or misplaced one, stays unproven (#3782)" {
  issue 18 '.state = "CLOSED"'
  local n=20 good='<!-- test-case: story=18 id=tc-happy-export -->' body
  for body in '' 'Parent story: #18' '<!-- test-case: story= id=tc-a -->' '<!-- test-case: story=x18 id=tc-a -->' \
    '<!-- test-case: story=018 id=tc-a -->' '<!-- test-case: story=18 -->' '<!-- test-case: story=18 id= -->' \
    '<!-- test-case: story=99999999999 id=tc-a -->' "The marker is $good" "$good trailing text" \
    $'## Shape\n\n'"$good" '<!-- test-case: story=18 id=tc-a'; do
    test_case "$n" "$body"
    n=$((n + 1))
  done
  run_evidence
  [ "$status" -eq 0 ]
  [ "$(jq -c '[.issues[] | select(.parent != null or .proven != null) | .number]' "$OUT")" = '[]' ]
  [ "$(jq '.issues | length' "$OUT")" -eq 12 ]
  lacks "$(calls)" GroomStories
  test_case 40 "$good"
  run_evidence
  [ "$(entry 40 | jq -r '.proven.verdict')" = follows-parent ]
}

@test "a marker proves nothing for an issue without the test-case label (#3782)" {
  issue 18 '.state = "CLOSED"'
  issue 20 ".body = $(jq -n --arg b "$(spun_body 18)" '$b')"
  run_evidence
  [ "$status" -eq 0 ]
  [ "$(entry 20 | jq -c '[.parent, .proven]')" = '[null,null]' ]
  lacks "$(calls)" GroomStories
}

@test "an epic with the test-case label and a marker is never proven (#3782)" {
  issue 19
  test_case 20 "$(spun_body 19)"
  jq 'map(if .number == 20 then .labels.nodes += [{name: "epic"}] else . end)' "$GH_DIR/issues.json" > "$GH_DIR/i.new"
  mv "$GH_DIR/i.new" "$GH_DIR/issues.json"
  run_evidence
  [ "$(entry 20 | jq -c '.proven')" = null ]
}

@test "a story that does not exist, or the test case itself, stays unproven beside one that resolves (#3782)" {
  issue 18 '.state = "CLOSED"'
  test_case 20 "$(spun_body 404)"
  test_case 21 "$(spun_body 18)"
  test_case 22 "$(spun_body 22)"
  run_evidence
  [ "$status" -eq 0 ]
  [ "$(jq -c '[.issues[] | [.number, .parent.number, .proven.verdict]]' "$OUT")" = \
    '[[20,null,null],[21,18,"follows-parent"],[22,null,null]]' ]
}

@test "stories are looked up once each, 50 to a call (#3782)" {
  jq -n --arg t "$(ago 1)" '
    def node: {title: "t", body: "", createdAt: "2026-01-05T09:00:00Z", updatedAt: $t, lastEditedAt: null,
      labels: {nodes: []}, parent: null, subIssuesSummary: {total: 0},
      comments: {pageInfo: {hasNextPage: false}, nodes: []},
      timelineItems: {pageInfo: {hasNextPage: false}, nodes: []}, closedByPullRequestsReferences: {nodes: []}};
    [range(1; 61) | . as $n | node + {number: $n, state: "CLOSED"}]
    + [range(0; 120) | . as $k | node + {number: (100 + $k), state: "OPEN", labels: {nodes: [{name: "test-case"}]},
        body: "<!-- test-case: story=\(1 + $k % 60) id=tc-a -->"}]' > "$GH_DIR/issues.json"
  run_evidence
  [ "$status" -eq 0 ]
  [ "$(jq '[.issues[] | select(.proven.verdict == "follows-parent" and .parent.state == "closed")] | length' "$OUT")" -eq 120 ]
  [ "$(calls | grep -c 'GroomStories')" -eq 2 ]
}

@test "a failed or unreadable story lookup exits 3 and leaves no output file (#3782)" {
  issue 18 '.state = "CLOSED"'
  test_case 20 "$(spun_body 18)"
  test_case 21 "$(spun_body 404)"
  GH_FAIL=GroomStories run_evidence
  [ "$status" -eq 3 ]
  [ ! -e "$OUT" ]
  contains "$stderr" "gh failed reading the test cases' stories of acme/widgets: HTTP 502"
  GH_STORY_ERROR=RATE_LIMITED run_evidence
  [ "$status" -eq 3 ]
  [ ! -e "$OUT" ]
  GH_NULL=GroomStories run_evidence
  [ "$status" -eq 3 ]
  [ ! -e "$OUT" ]
  contains "$stderr" "unreadable answer for the test cases' stories"
}

# --- close-duplicate ------------------------------------------------------------------

@test "an issue GitHub marks as a duplicate is proven close-duplicate, naming the issue that carries on (#3782)" {
  issue 30 '.timelineItems.nodes = [{__typename: "MarkedAsDuplicateEvent", createdAt: "2026-03-01T00:00:00Z",
    canonical: {number: 9}, duplicate: {number: 30}}]'
  run_evidence
  [ "$(entry 30 | jq -c '.proven')" = '{"verdict":"close-duplicate","evidence":["marked as a duplicate of #9"]}' ]
}

@test "a duplicate mark that was undone later, or one without its canonical issue, proves nothing (#3782)" {
  issue 30 '.timelineItems.nodes = [{__typename: "MarkedAsDuplicateEvent", createdAt: "2026-03-01T00:00:00Z",
    canonical: {number: 9}, duplicate: {number: 30}},
    {__typename: "UnmarkedAsDuplicateEvent", createdAt: "2026-03-02T00:00:00Z", duplicate: {number: 30}}]'
  issue 31 '.timelineItems.nodes = [{__typename: "MarkedAsDuplicateEvent", createdAt: "2026-03-01T00:00:00Z",
    canonical: null, duplicate: {number: 31}}]'
  run_evidence
  [ "$(entry 30 | jq -c '.proven')" = null ]
  [ "$(entry 31 | jq -c '.proven')" = null ]
}

@test "the issue others were marked duplicates of is not itself a duplicate (#3782)" {
  issue 9 '.timelineItems.nodes = [{__typename: "MarkedAsDuplicateEvent", createdAt: "2026-03-01T00:00:00Z",
    canonical: {number: 9}, duplicate: {number: 30}}]'
  run_evidence
  [ "$(entry 9 | jq -c '.proven')" = null ]
}

@test "a later mark of another issue as this one's duplicate does not undo this issue's own mark (#3782)" {
  issue 9 '.timelineItems.nodes = [{__typename: "MarkedAsDuplicateEvent", createdAt: "2026-03-01T00:00:00Z",
    canonical: {number: 5}, duplicate: {number: 9}}, {__typename: "MarkedAsDuplicateEvent",
    createdAt: "2026-04-01T00:00:00Z", canonical: {number: 9}, duplicate: {number: 30}}]'
  run_evidence
  [ "$(entry 9 | jq -c '.proven')" = '{"verdict":"close-duplicate","evidence":["marked as a duplicate of #5"]}' ]
}

# --- idea-idle ------------------------------------------------------------------------

@test "a type:idea untouched for 90 days is idea-idle at the default; for 89 days it is not (#3782)" {
  issue 40 ".labels.nodes = [{name: \"type:idea\"}] | .updatedAt = \"$(ago 90 60)\""
  issue 41 ".labels.nodes = [{name: \"type:idea\"}] | .updatedAt = \"$(ago 89)\""
  issue 42 ".updatedAt = \"$(ago 400)\""
  run_evidence
  [ "$(entry 40 | jq -r '.proven.verdict')" = idea-idle ]
  local since
  since="$(entry 40 | jq -r '.updated_at[0:10]')"
  [ "$(entry 40 | jq -r '.proven.evidence[0]')" = "a type:idea untouched for 90 days, since $since" ]
  [ "$(entry 41 | jq -c '.proven')" = null ]
  [ "$(entry 42 | jq -c '.proven')" = null ]
}

@test "--idle-days moves the idle threshold (#3782)" {
  issue 41 ".labels.nodes = [{name: \"type:idea\"}] | .updatedAt = \"$(ago 31)\""
  run_evidence --idle-days 30
  [ "$(entry 41 | jq -r '.proven.verdict')" = idea-idle ]
}

# --- hints ----------------------------------------------------------------------------

# stamp_node <at> <association> [<login> <type>] — a readiness-stamp comment node
stamp_node() {
  local body
  body="$(printf '<!-- readiness-stamp/v1 key=aaa gate=bbb at=%s -->\n<details>\n\n```json\n%s\n```\n\n</details>' \
    "$1" '{"issue":50,"verdict":"NEEDS_REFINEMENT","risk":"normal"}')"
  jq -nc --arg b "$body" --arg a "$2" --arg l "${3:-maintainer}" --arg t "${4:-User}" \
    '{body: $b, authorAssociation: $a, author: {login: $l, __typename: $t}}'
}

@test "an untrusted stamp, or one an edit of the body postdates, is no hint (#3782)" {
  issue 51 ".comments.nodes = [$(stamp_node 2026-06-02T10:00:00Z NONE)]"
  issue 52 ".comments.nodes = [$(stamp_node 2026-05-01T10:00:00Z OWNER)] | .lastEditedAt = \"2026-06-01T00:00:00Z\""
  issue 53 ".comments.nodes = [$(stamp_node 2026-06-02T10:00:00Z NONE claude-maintenance-acme User)]"
  issue 54 ".comments.nodes = [$(stamp_node 2026-06-02T10:00:00Z NONE claude-maintenance-other Bot)]"
  run_evidence
  [ "$status" -eq 0 ]
  [ "$(entry 51 | jq -c '.hints')" = '[]' ]
  [ "$(entry 52 | jq -c '.hints')" = '[]' ]
  [ "$(entry 53 | jq -c '.hints')" = '[]' ]
  [ "$(entry 54 | jq -c '.hints')" = '[]' ]
}

@test "a label change after the stamp makes it stale, except of needs-refinement or blocked (#3782)" {
  local node kind
  node="$(stamp_node 2026-06-02T10:00:00Z OWNER)"
  for kind in LabeledEvent UnlabeledEvent; do
    echo '[]' > "$GH_DIR/issues.json"
    issue 55 ".comments.nodes = [$node] | .timelineItems.nodes = [{__typename: \"$kind\",
      createdAt: \"2026-06-03T00:00:00Z\", label: {name: \"bug\"}}]"
    issue 56 ".comments.nodes = [$node] | .timelineItems.nodes = [{__typename: \"$kind\",
      createdAt: \"2026-06-03T00:00:00Z\", label: {name: \"needs-refinement\"}}]"
    issue 57 ".comments.nodes = [$node] | .timelineItems.nodes = [{__typename: \"$kind\",
      createdAt: \"2026-06-03T00:00:00Z\", label: {name: \"blocked\"}}]"
    run_evidence
    [ "$status" -eq 0 ]
    [ "$(entry 55 | jq -c '.hints')" = '[]' ]
    [ "$(entry 56 | jq -c '[.hints[] | [.kind, .at]]')" = '[["readiness-stamp","2026-06-02T10:00:00Z"]]' ]
    [ "$(entry 57 | jq -c '[.hints[] | [.kind, .at]]')" = '[["readiness-stamp","2026-06-02T10:00:00Z"]]' ]
  done
}

@test "the readiness hint carries the newest trusted stamp's verdict, risk and time (#3782)" {
  local older node
  older="$(stamp_node 2026-05-25T10:00:00Z MEMBER | jq -c '.body |= sub("NEEDS_REFINEMENT"; "READY")')"
  node="$(stamp_node 2026-06-02T10:00:00Z NONE claude-maintenance-acme Bot)"
  issue 50 ".comments.nodes = [$older, $node] | .lastEditedAt = \"2026-06-01T00:00:00Z\"
    | .timelineItems.nodes = [{__typename: \"LabeledEvent\", createdAt: \"2026-05-20T00:00:00Z\"}]"
  run_evidence
  [ "$(entry 50 | jq -c '.hints')" = \
    '[{"kind":"readiness-stamp","verdict":"NEEDS_REFINEMENT","risk":"normal","at":"2026-06-02T10:00:00Z"}]' ]
  echo '[]' > "$GH_DIR/issues.json"
  issue 50 ".comments.nodes = [$node] | .timelineItems.nodes = [{__typename: \"RenamedTitleEvent\",
    createdAt: \"2026-06-03T00:00:00Z\"}]"
  run_evidence
  [ "$(entry 50 | jq -c '.hints')" = '[]' ]
}

@test "an existing groom/v1 block is a hint, read from a trusted facts comment past the first 100 (#3782)" {
  local facts
  facts="$(printf '<!-- groom/v1 -->\nOwned by the groomer.\n\n<details>\n<summary>f</summary>\n\n%s\n%s\n%s\n\n%s' \
    '```json' "$(jq -c . "$BLOCK")" '```' '</details>')"
  issue 60 '.comments.pageInfo.hasNextPage = true | .comments.nodes = [range(0; 100) | {body: "a remark",
    authorAssociation: "NONE", author: {login: "someone", __typename: "User"}}]'
  jq -n --arg f "$facts" '[range(0; 100) | {body: "a remark", authorAssociation: "NONE",
    author: {login: "someone", __typename: "User"}}] + [{body: $f, authorAssociation: "NONE",
    author: {login: "claude-maintenance-acme", __typename: "Bot"}}]' > "$GH_DIR/comments-60.json"
  run_evidence
  [ "$status" -eq 0 ]
  [ "$(entry 60 | jq -c '.hints')" = "$(jq -c '[{kind: "groom-facts", block: .}]' "$BLOCK")" ]
  contains "$(calls)" 'api graphql GroomComments 60'
}

# facts_node <fenced text, or - for no fence> [<association>] — a groom/v1 facts comment node
facts_node() {
  local body
  body="$(printf '<!-- groom/v1 -->\nOwned by the groomer.')"
  if [ "$1" != - ]; then
    body="$(printf '%s\n\n<details>\n<summary>f</summary>\n\n```json\n%s\n```\n\n</details>' "$body" "$1")"
  fi
  jq -nc --arg b "$body" --arg a "${2:-OWNER}" \
    '{body: $b, authorAssociation: $a, author: {login: "maintainer", __typename: "User"}}'
}

@test "a facts comment groom-facts.zsh would not read is a hint whose block is null (#3782)" {
  local valid
  valid="$(jq -c . "$BLOCK")"
  issue 62 ".comments.nodes = [$(facts_node '[1]')]"
  issue 63 ".comments.nodes = [$(facts_node '{"schema": ')]"
  issue 64 ".comments.nodes = [$(facts_node -)]"
  issue 65 ".comments.nodes = [$(facts_node "$(jq -c '.schema = "groom/v2"' "$BLOCK")")]"
  issue 66 ".comments.nodes = [$(facts_node "$valid"), $(facts_node "$valid")]"
  run_evidence
  [ "$status" -eq 0 ]
  local n
  for n in 62 63 64 65; do
    [ "$(entry "$n" | jq -c '.hints')" = '[{"kind":"groom-facts","block":null}]' ]
  done
  [ "$(entry 66 | jq -c '.hints')" = '[{"kind":"groom-facts","block":null},{"kind":"groom-facts","block":null}]' ]
}

@test "one issue's hints of every kind come in the documented order, the refused block alone null (#3782)" {
  issue 69 ".comments.nodes = [$(stamp_node 2026-06-02T10:00:00Z OWNER),
    $(facts_node "$(jq -c '.schema = "groom/v2"' "$BLOCK")")]
    | .timelineItems.nodes = [$(pr 40 true 'a step (#69 part 3)' '')]"
  run_evidence
  [ "$status" -eq 0 ]
  [ "$(entry 69 | jq -c '.hints')" = "$(jq -nc '[
    {kind: "pull-request", number: 40, repo: "acme/widgets", title: "a step (#69 part 3)", closing_keyword: false},
    {kind: "readiness-stamp", verdict: "NEEDS_REFINEMENT", risk: "normal", at: "2026-06-02T10:00:00Z"},
    {kind: "groom-facts", block: null}]')" ]
}

@test "an untrusted groom/v1 comment is no hint (#3782)" {
  issue 67 ".comments.nodes = [$(facts_node "$(jq -c . "$BLOCK")" NONE)]"
  run_evidence
  [ "$status" -eq 0 ]
  [ "$(entry 67 | jq -c '.hints')" = '[]' ]
}

@test "a timeline past its first 100 events is read in full (#3782)" {
  issue 61 '.timelineItems.pageInfo.hasNextPage = true'
  pr 40 true 'a fix' 'Closes #61' | jq -s '[range(0; 100) | {__typename: "LabeledEvent",
    createdAt: "2026-01-06T00:00:00Z"}] + .' > "$GH_DIR/timeline-61.json"
  run_evidence
  [ "$(entry 61 | jq -r '.proven.verdict')" = close-done ]
  contains "$(calls)" 'api graphql GroomTimeline 61'
}

# --- the fingerprint ------------------------------------------------------------------

@test "the fingerprint changes with the title, the body or a label, and not with a comment (#3782)" {
  fp() { run_evidence; entry 70 | jq -r '.fingerprint'; }
  issue 70
  local base
  base="$(fp)"
  jq 'map(.comments.nodes += [{body: "me too", authorAssociation: "NONE", author: {login: "x", __typename: "User"}}]
    | .updatedAt = "2026-12-20T00:00:00Z")' "$GH_DIR/issues.json" > "$GH_DIR/i.new"
  mv "$GH_DIR/i.new" "$GH_DIR/issues.json"
  [ "$(fp)" = "$base" ]
  jq 'map(.title = "Widget export, renamed")' "$GH_DIR/issues.json" > "$GH_DIR/t.json"
  jq 'map(.body = "The export drops two rows.")' "$GH_DIR/issues.json" > "$GH_DIR/b.json"
  jq 'map(.labels.nodes = [{name: "bug"}])' "$GH_DIR/issues.json" > "$GH_DIR/l.json"
  local f
  for f in t b l; do
    cp "$GH_DIR/$f.json" "$GH_DIR/issues.json"
    [ "$(fp)" != "$base" ]
  done
}

@test "the fingerprint is the sha256 of the issue's title, body, sorted labels and state (#3782)" {
  issue 70 '.labels.nodes = [{name: "zeta"}, {name: "alpha"}]'
  run_evidence
  local want
  local doc='{"body":"The export drops the last row.","labels":["alpha","zeta"],'
  doc+='"state":"OPEN","title":"Widget export 70"}'
  want="$(printf '%s' "$doc" | shasum -a 256 | cut -d' ' -f1)"
  [ "$(entry 70 | jq -r '.fingerprint')" = "$want" ]
}

# --- failures and usage ---------------------------------------------------------------

@test "a failing gh call exits 3 and leaves no output file (#3782)" {
  issue 7
  run_evidence
  rm -f "$OUT"
  local q
  for q in GroomOpen GroomComments GroomTimeline; do
    if [ "$q" != GroomOpen ]; then
      jq 'map(.comments.pageInfo.hasNextPage = true | .timelineItems.pageInfo.hasNextPage = true)' \
        "$GH_DIR/issues.json" > "$GH_DIR/i.new"
      mv "$GH_DIR/i.new" "$GH_DIR/issues.json"
      echo '[]' > "$GH_DIR/comments-7.json"
      echo '[]' > "$GH_DIR/timeline-7.json"
    fi
    GH_FAIL="$q" run_evidence
    [ "$status" -eq 3 ]
    [ ! -e "$OUT" ]
    contains "$stderr" "gh failed"
  done
  GH_FAIL=GroomIssue run_evidence --issue 7
  [ "$status" -eq 3 ]
  [ ! -e "$OUT" ]
  [ -z "$(find "$BATS_TEST_TMPDIR" -maxdepth 1 -name '.groom-evidence.*')" ]
}

@test "an unreadable gh answer exits 3 and leaves no output file (#3782)" {
  issue 7 '.comments.pageInfo.hasNextPage = true'
  issue 8 '.timelineItems.pageInfo.hasNextPage = true'
  echo '[]' > "$GH_DIR/comments-7.json"
  local q
  for q in GroomOpen GroomComments GroomTimeline; do
    GH_NULL="$q" run_evidence
    [ "$status" -eq 3 ]
    [ ! -e "$OUT" ]
    contains "$stderr" "unreadable"
  done
  GH_NULL=GroomIssue run_evidence --issue 7
  [ "$status" -eq 3 ]
  [ ! -e "$OUT" ]
  contains "$stderr" "unreadable"
}

@test "groom-facts.zsh failing to run exits 3 and leaves no output file (#3782)" {
  local dir="$BATS_TEST_TMPDIR/scripts"
  mkdir -p "$dir"
  cp "$SCRIPT" "$dir/groom-evidence.zsh"
  printf '%s\n' '#!/bin/sh' 'exit 3' > "$dir/groom-facts.zsh"
  chmod +x "$dir/groom-facts.zsh"
  issue 68 ".comments.nodes = [$(facts_node "$(jq -c . "$BLOCK")")]"
  run --separate-stderr "$dir/groom-evidence.zsh" --repo acme/widgets --out "$OUT"
  [ "$status" -eq 3 ]
  [ ! -e "$OUT" ]
  contains "$stderr" "groom-facts.zsh could not validate the facts of #68"
}

@test "each query asks GitHub for every field and event type the script reads (#3782)" {
  local pull='{ ... on PullRequest { number title body merged mergedAt repository { nameWithOwner } } }'
  local either='{ ... on Issue { number } ... on PullRequest { number } }'
  local comment='nodes { body authorAssociation author { login __typename } }'
  local -a events=('[CROSS_REFERENCED_EVENT,' ', CONNECTED_EVENT,' ', MARKED_AS_DUPLICATE_EVENT,'
    ' UNMARKED_AS_DUPLICATE_EVENT,' ', LABELED_EVENT,' ', UNLABELED_EVENT,' ', RENAMED_TITLE_EVENT,' ' REOPENED_EVENT]'
    "... on CrossReferencedEvent { source $pull }" "... on ConnectedEvent { subject $pull }"
    "... on MarkedAsDuplicateEvent { createdAt canonical $either duplicate $either }"
    "... on UnmarkedAsDuplicateEvent { createdAt duplicate $either }"
    '... on LabeledEvent { createdAt label { name } }' '... on UnlabeledEvent { createdAt label { name } }'
    '... on RenamedTitleEvent { createdAt }' '... on ReopenedEvent { createdAt }' 'nodes { __typename')
  local -a fields=('number title body state createdAt updatedAt lastEditedAt' 'labels(first: 100) { nodes { name } }'
    'parent { number state }' 'subIssuesSummary { total }'
    "comments(first: 100) { pageInfo { hasNextPage } $comment"
    'REOPENED_EVENT]) { pageInfo { hasNextPage } nodes { __typename'
    "closedByPullRequestsReferences(first: 25, includeClosedPrs: true) { nodes ${pull#*PullRequest }")
  local vars='$owner: String!, $name: String!' at='repository(owner: $owner, name: $name)'
  local paged='pageInfo { hasNextPage endCursor }'
  issue 7 '.comments.pageInfo.hasNextPage = true | .timelineItems.pageInfo.hasNextPage = true'
  echo '[]' > "$GH_DIR/comments-7.json"
  echo '[]' > "$GH_DIR/timeline-7.json"
  run_evidence
  [ "$status" -eq 0 ]
  run_evidence --issue 7
  [ "$status" -eq 0 ]
  local q needle
  for q in GroomOpen GroomIssue GroomComments GroomTimeline; do
    tr -s '[:space:]' ' ' < "$GH_DIR/query-$q" > "$GH_DIR/flat-$q"
  done
  for q in GroomOpen GroomIssue GroomTimeline; do
    for needle in "${events[@]}"; do
      contains "$(cat "$GH_DIR/flat-$q")" "$needle"
    done
  done
  for q in GroomOpen GroomIssue; do
    for needle in "${fields[@]}"; do
      contains "$(cat "$GH_DIR/flat-$q")" "$needle"
    done
  done
  contains "$(cat "$GH_DIR/flat-GroomOpen")" "query GroomOpen($vars, \$endCursor: String) { $at {"
  contains "$(cat "$GH_DIR/flat-GroomOpen")" 'issues(states: OPEN, first: 25, after: $endCursor'
  contains "$(cat "$GH_DIR/flat-GroomOpen")" "$paged nodes { number title"
  contains "$(cat "$GH_DIR/flat-GroomIssue")" \
    "query GroomIssue($vars, \$number: Int!) { $at { issue(number: \$number) { number title"
  contains "$(cat "$GH_DIR/flat-GroomComments")" "query GroomComments($vars, \$number: Int!, \$endCursor: String) {"
  contains "$(cat "$GH_DIR/flat-GroomComments")" \
    "$at { issue(number: \$number) { comments(first: 100, after: \$endCursor) { $paged $comment"
  contains "$(cat "$GH_DIR/flat-GroomTimeline")" "query GroomTimeline($vars, \$number: Int!, \$endCursor: String) {"
  contains "$(cat "$GH_DIR/flat-GroomTimeline")" \
    "$at { issue(number: \$number) { timelineItems(first: 100, after: \$endCursor, itemTypes: ["
  contains "$(cat "$GH_DIR/flat-GroomTimeline")" "$paged nodes { __typename"
  test_case 20 "$(spun_body 18)"
  run_evidence
  contains "$(tr -s '[:space:]' ' ' < "$GH_DIR/query-GroomStories")" \
    "query GroomStories($vars) { $at { s18: issue(number: 18) { number state } } }"
}

@test "an issue that does not exist exits 3 and leaves no output file (#3782)" {
  run_evidence --issue 404
  [ "$status" -eq 3 ]
  [ ! -e "$OUT" ]
}

@test "a usage error exits 2 and calls no gh (#3782)" {
  local args
  for args in '' '--out x' '--repo acme/widgets' '--repo acme --out x' '--repo acme/widgets --out x --issue 0' \
    '--repo acme/widgets --out x --issue x' '--repo acme/widgets --out x --idle-days 0' \
    '--repo acme/widgets --out x --idle-days' '--repo acme/widgets --out /no/such/dir/x' \
    '--repo acme/widgets --out x --bogus'; do
    # shellcheck disable=SC2086
    run --separate-stderr "$SCRIPT" $args
    [ "$status" -eq 2 ]
  done
  [ -z "$(calls)" ]
}

@test "-h and --help print the usage on stdout and exit 0 (#3782)" {
  local flag
  for flag in -h --help; do
    run --separate-stderr "$SCRIPT" "$flag"
    [ "$status" -eq 0 ]
    contains "$output" "usage: groom-evidence.zsh --repo <owner/name>"
  done
}

# --- --rests-on: judging again after a direction change (#3790) --------------------------

# rests_on_facts <id>... — a trusted facts comment node whose block rests on those ids, [] with none
rests_on_facts() {
  local ids
  ids="$(jq -nc '$ARGS.positional' --args "$@")"
  facts_node "$(jq -c --argjson r "$ids" '.rests_on = $r | if $r == [] then .type = "bug" else . end' "$BLOCK")"
}

@test "--rests-on selects exactly the open issues whose facts name one of the ids (#3790)" {
  issue 70 ".comments.nodes = [$(rests_on_facts S-3)]"
  issue 71 ".comments.nodes = [$(rests_on_facts S-5)]"
  issue 72 ".comments.nodes = [$(rests_on_facts S-7 S-3)]"
  issue 73
  issue 74 ".comments.nodes = [$(rests_on_facts)]"
  issue 75 ".comments.nodes = [$(facts_node "$(jq -c '.schema = "groom/v2"' "$BLOCK")")]"
  issue 76 ".comments.nodes = [$(facts_node "$(jq -c . "$BLOCK")" NONE)]"
  issue 77 ".comments.nodes = [$(rests_on_facts S-3), $(rests_on_facts S-3)]"
  issue 78 ".state = \"CLOSED\" | .comments.nodes = [$(rests_on_facts S-3)]"
  issue 79 ".comments.nodes = [$(rests_on_facts S-30)]"
  run_evidence --rests-on S-3,S-7
  [ "$status" -eq 0 ]
  [ "$(jq -c '[.issues[].number]' "$OUT")" = '[70,72]' ]
  [ "$(entry 70 | jq -c '.hints')" = "$(jq -c '[{kind: "groom-facts", block: .}]' "$BLOCK")" ]
  [ "$(calls)" = 'api graphql GroomOpen' ]
  rm -f "$OUT"
  run_evidence --rests-on S-5 --rests-on S-7
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  [ "$(jq -c '[.issues[].number]' "$OUT")" = '[71,72]' ]
}

@test "--rests-on an id no issue rests on writes an empty issue list (#3790)" {
  issue 70 ".comments.nodes = [$(rests_on_facts S-3)]"
  issue 73
  run_evidence --rests-on S-9,NG-2
  [ "$status" -eq 0 ]
  [ "$(jq -c '.issues' "$OUT")" = '[]' ]
  [ "$(jq -r '.schema' "$OUT")" = groom-evidence/v1 ]
}

@test "--rests-on refuses a malformed id list, and --issue beside it, calling no gh (#3790)" {
  local ids
  for ids in '' 's-3' 'S-0' 'S-3,' ',S-3' 'S-3,,S-4' 'S3' 'S-3 S-4' '--out'; do
    run --separate-stderr "$SCRIPT" --repo acme/widgets --out "$OUT" --rests-on "$ids"
    [ "$status" -eq 2 ]
  done
  run --separate-stderr "$SCRIPT" --repo acme/widgets --out "$OUT" --rests-on S-3 --issue 7
  [ "$status" -eq 2 ]
  contains "$stderr" '--rests-on and --issue cannot be combined'
  run --separate-stderr "$SCRIPT" --repo acme/widgets --out "$OUT" --issue 7 --rests-on S-3
  [ "$status" -eq 2 ]
  [ -z "$(calls)" ]
  [ ! -e "$OUT" ]
}

@test "the usage and the header document --rests-on (#3790)" {
  run --separate-stderr "$SCRIPT" --help
  [ "$status" -eq 0 ]
  contains "$output" '[--issue <N>... | --rests-on <id>[,<id>...]]'
  contains "$(sed -n 's/^#  *//p' "$SCRIPT" | tr -s '[:space:]' ' ')" '--rests-on reads every open issue and keeps only those with a readable facts block whose rests_on names one of the ids, given comma-separated, each a charter entry id such as S-3, and repeatable (#3790)'
  contains "$(sed -n 's/^#  *//p' "$SCRIPT" | tr -s '[:space:]' ' ')" 'An id no issue rests on keeps none, and the issue list is empty. --rests-on and --issue are not combined.'
}
