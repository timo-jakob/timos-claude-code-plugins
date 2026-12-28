#!/usr/bin/env bats
#
# apply-groom-report.zsh (#3785, epic #3197): applying an approved grooming
# report. It closes only the numbers the maintainer approved and only issues
# unchanged since the report, writes the facts of the issues that stay open, and
# is safe to run again after it stopped halfway. A stub `gh` keeps the issues and
# their comments in JSON files and logs every call, so no test reaches GitHub.

bats_require_minimum_version 1.5.0

load assertions

setup() {
  unset GITHUB_ACTIONS GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_COMMON_DIR
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  SCRIPT="$REPO_ROOT/product/scripts/apply-groom-report.zsh"
  BLOCK="$REPO_ROOT/tests/fixtures/product-groom/block.json"
  BIN="$BATS_TEST_TMPDIR/bin"
  GH_DIR="$BATS_TEST_TMPDIR/gh"
  REPORT="$BATS_TEST_TMPDIR/report.md"
  APPROVED="$BATS_TEST_TMPDIR/approved.json"
  mkdir -p "$BIN" "$GH_DIR"
  export GH_DIR
  echo '[]' > "$GH_DIR/issues.json"
  echo '{}' > "$GH_DIR/comments.json"
  echo '[]' > "$GH_DIR/items.json"
  stub_gh
}

# gh: one $GH_DIR/log line per call — `graphql <n>` for a GraphQL read, else its
# argv joined by spaces. It answers
#   api graphql ... -F number=<n>                          the node of issues.json, any query
#   api --paginate repos/<r>/issues/<n>/comments?per_page=100   that issue's comments
#   api -X POST repos/<r>/issues/<n>/comments --input -    adds a comment, author OWNER
#   api -X PATCH repos/<r>/issues/comments/<id> --input -  replaces a comment's body
#   api -X PATCH repos/<r>/issues/<n> -f state=closed -f state_reason=<r>   closes the issue
#   api -X DELETE repos/<r>/issues/comments/<id>           removes a comment
# GH_FAIL=read|comments|post|close fails that call; GH_FAIL_CLOSES_AFTER=<k>
# fails every close once <k> issues were closed. GH_POST_AS is a new comment's
# author association, OWNER when unset, and GH_POST_LOGIN its author's login,
# octo-writer when unset. Anything else exits 1.
stub_gh() {
  cat > "$BIN/gh" <<'EOF'
#!/bin/sh
i="$GH_DIR/issues.json"; c="$GH_DIR/comments.json"
fail() { echo "HTTP 502: Bad Gateway" >&2; exit 1; }
if [ "$1 $2" = "api graphql" ]; then
  n=""
  for a in "$@"; do case "$a" in number=*) n="${a#number=}" ;; esac; done
  echo "graphql $n" >> "$GH_DIR/log"
  [ "${GH_FAIL:-}" != read ] || fail
  jq -e --argjson n "$n" 'any(.[]; .number == $n)' "$i" >/dev/null \
    || { echo "GraphQL: Could not resolve to an Issue with the number of $n." >&2; exit 1; }
  jq -c --argjson n "$n" '{data: {repository: {issue: (.[] | select(.number == $n))}}}' "$i"
  exit 0
fi
echo "$*" >> "$GH_DIR/log"
case "$1 $2 $3" in
  "api --paginate repos/"*"/comments?per_page=100")
    [ "${GH_FAIL:-}" != comments ] || fail
    n="$(printf '%s' "$3" | sed -n 's|.*/issues/\([0-9]*\)/comments.*|\1|p')"
    jq -c --arg n "$n" '.[$n] // []' "$c" ;;
  "api -X POST")
    [ "${GH_FAIL:-}" != post ] || fail
    n="$(printf '%s' "$4" | sed -n 's|.*/issues/\([0-9]*\)/comments$|\1|p')"
    body="$(jq -r .body)"
    jq --arg n "$n" --arg b "$body" --arg a "${GH_POST_AS:-OWNER}" --arg l "${GH_POST_LOGIN:-octo-writer}" \
      '([.[][]] | length) as $k | .[$n] = ((.[$n] // [])
        + [{id: (100 + $k), body: $b, author_association: $a, user: {type: "User", login: $l}}])' "$c" > "$c.new" \
      && mv "$c.new" "$c"
    jq -c --arg n "$n" '.[$n][-1]' "$c" ;;
  "api -X DELETE")
    id="${4##*/}"
    jq --argjson id "$id" 'map_values(map(select(.id != $id)))' "$c" > "$c.new" && mv "$c.new" "$c" ;;
  "api -X PATCH")
    case "$4" in
      */issues/comments/*)
        id="${4##*/}"; body="$(jq -r .body)"
        jq --argjson id "$id" --arg b "$body" 'map_values(map(if .id == $id then .body = $b else . end))' "$c" \
          > "$c.new" && mv "$c.new" "$c"
        jq -c --argjson id "$id" '.[][] | select(.id == $id)' "$c" ;;
      */issues/*)
        [ "${GH_FAIL:-}" != close ] || fail
        done_so_far="$(cat "$GH_DIR/closes" 2>/dev/null | wc -l | tr -d ' ')"
        [ -z "${GH_FAIL_CLOSES_AFTER:-}" ] || [ "$done_so_far" -lt "$GH_FAIL_CLOSES_AFTER" ] || fail
        n="${4##*/}"; reason=""
        for a in "$@"; do case "$a" in state_reason=*) reason="${a#state_reason=}" ;; esac; done
        jq --argjson n "$n" --arg r "$reason" 'map(if .number == $n then .state = "CLOSED" | .closed_as = $r
          else . end)' "$i" > "$i.new" && mv "$i.new" "$i"
        echo "$n" >> "$GH_DIR/closes"
        echo '{}' ;;
      *) echo "stub gh: unexpected call: $*" >&2; exit 1 ;;
    esac ;;
  *) echo "stub gh: unexpected call: $*" >&2; exit 1 ;;
esac
EOF
  chmod +x "$BIN/gh"
  export PATH="$BIN:$PATH"
}

calls() { cat "$GH_DIR/log" 2>/dev/null; }
writes() { calls | grep -E -- '-X (POST|PATCH)' || true; }

# issue <number> [<jq update>] — one open issue node, shaped as groom-evidence.zsh reads it
issue() {
  jq --argjson n "$1" ". + [{number: \$n, title: \"Order export \(\$n)\",
    body: \"The CSV export of the order list drops the last row.\", state: \"OPEN\",
    createdAt: \"2026-01-05T09:00:00Z\", updatedAt: \"2026-12-01T09:00:00Z\", lastEditedAt: null,
    labels: {nodes: [{name: \"orders\"}]}, parent: null, subIssuesSummary: {total: 0},
    comments: {pageInfo: {hasNextPage: false}, nodes: []},
    timelineItems: {pageInfo: {hasNextPage: false}, nodes: []},
    closedByPullRequestsReferences: {nodes: []}} | (${2:-.})]" "$GH_DIR/issues.json" > "$GH_DIR/i.new"
  mv "$GH_DIR/i.new" "$GH_DIR/issues.json"
}

# edit <number> <jq update> — change an issue after the report was written
edit() {
  jq --argjson n "$1" "map(if .number == \$n then ($2) else . end)" "$GH_DIR/issues.json" > "$GH_DIR/i.new"
  mv "$GH_DIR/i.new" "$GH_DIR/issues.json"
}

# fp <number> — the issue's fingerprint as groom-evidence.zsh defines it: the sha256
# of the compact JSON {body, labels, state, title}, the labels sorted
fp() {
  jq -j --argjson n "$1" '.[] | select(.number == $n)
    | {body: .body, labels: ([.labels.nodes[].name] | sort), state: .state, title: .title} | tojson' \
    "$GH_DIR/issues.json" | shasum -a 256 | cut -d ' ' -f 1
}

# comment <number> <body> [<association> [<user object>]] — a comment already on the issue
comment() {
  jq --arg n "$1" --arg b "$2" --arg a "${3:-OWNER}" --argjson u "${4:-null}" '([.[][]] | length) as $k
    | .[$n] = ((.[$n] // []) + [{id: (500 + $k), body: $b, author_association: $a, user: $u}])' \
    "$GH_DIR/comments.json" > "$GH_DIR/c.new"
  mv "$GH_DIR/c.new" "$GH_DIR/comments.json"
}
comments_of() { jq -c --arg n "$1" '.[$n] // []' "$GH_DIR/comments.json"; }
markers_on() { jq --arg n "$1" '[(.[$n] // [])[] | select(.body | startswith("<!-- groom-close/v1 -->\n"))] | length' \
  "$GH_DIR/comments.json"; }
state_of() { jq -r --argjson n "$1" '.[] | select(.number == $n) | "\(.state) \(.closed_as // "-")"' "$GH_DIR/issues.json"; }

# item <number> <verdict> [<jq update>] — one report item for an issue already in the
# stub, its fingerprint the issue's now. A keep or refine carries the fixture's facts.
item() {
  local f
  f="$(fp "$1")"
  jq --argjson n "$1" --arg v "$2" --arg f "$f" --slurpfile b "$BLOCK" "(. + [{number: \$n, fingerprint: \$f,
    verdict: \$v, tier: (if \$v | IN(\"close-done\", \"close-superseded\", \"close-duplicate\") then \"batch\"
      elif \$v == \"close-not-worth-building\" then \"rule\" elif \$v == \"close-no-longer-wanted\" then \"single\"
      else \"none\" end),
    evidence: [\"Evidence for #\(\$n).\"], rule: null, charter_entry: null, duplicate_of: null,
    facts: (if \$v | IN(\"keep\", \"refine\") then \$b[0] + {verdict: \$v}
      + (if \$v == \"refine\" then {missing: [\"No acceptance criteria\"]} else {} end) else null end)}])
    | (${3:-.})" "$GH_DIR/items.json" > "$GH_DIR/items.new"
  mv "$GH_DIR/items.new" "$GH_DIR/items.json"
}

# write_report [<jq update of the block>] — the report: a heading, the summary line,
# one groom-report/v1 fence
write_report() {
  jq -c "{schema: \"groom-report/v1\", repo: \"acme/widgets\", taken_at: \"2026-12-20T09:30:00Z\",
    charter_version: \"4f2a9c1e0b7d3a5f6e8c2b1d0a9f7e6c5b4a3d2e1f0c9b8a7d6e5f4c3b2a1d0e\",
    counts: {open: length, listed: length}, items: .} | (${1:-.})" "$GH_DIR/items.json" > "$GH_DIR/block.json"
  {
    printf '# Backlog grooming, 2026-12-20\n\n## 1. Proven closes\n\nNone.\n\n'
    printf '<!-- markdownlint-disable-next-line MD033 -->\n<details>\n'
    printf '<!-- markdownlint-disable-next-line MD033 -->\n'
    printf '<summary>machine-readable grooming report (groom-report/v1) — generated, do not hand-edit</summary>\n\n'
    printf '```json\n%s\n```\n\n</details>\n' "$(cat "$GH_DIR/block.json")"
  } > "$REPORT"
}

# approve <close numbers, a JSON array> [<types_approved>] — the approval of the report as written now
approve() {
  local sha
  sha="$(shasum -a 256 < "$REPORT" | cut -d ' ' -f 1)"
  jq -n --arg s "$sha" --argjson c "$1" --argjson t "${2:-true}" \
    '{schema: "groom-approval/v1", report_sha256: $s, close: $c, types_approved: $t}' > "$APPROVED"
}

# close_comment [<report sha256>] — a close comment as apply writes it, of the report
# as written now unless another report's sha256 is given
close_comment() {
  printf '<!-- groom-close/v1 -->\n<!-- report_sha256: %s -->\nThe backlog groomer closed this issue.' \
    "${1:-$(shasum -a 256 < "$REPORT" | cut -d ' ' -f 1)}"
}

run_apply() { run --separate-stderr "$SCRIPT" --report "$REPORT" --approved "$APPROVED" "$@"; }

# The use case: five items, two close-duplicate, one close-done and two keep; three approved.
five() {
  local n
  for n in 11 12 13 14 15; do issue "$n"; done
  item 11 close-duplicate '.[-1].duplicate_of = 13'
  item 12 close-duplicate '.[-1].duplicate_of = 14'
  item 13 close-done
  item 14 keep
  item 15 keep
  write_report
  approve '[11, 12, 13]'
}

# --- a full apply ----------------------------------------------------------------

@test "a full apply closes the approved numbers and writes the facts of the issues kept (#3785)" {
  five
  run_apply
  [ "$status" -eq 0 ]
  [ "$(printf '%s' "$output" | jq -c .)" = \
    '{"closed":[11,12,13],"facts_written":[14,15],"skipped_changed":[],"already_done":[],"facts_kept":[]}' ]
  [ "$(state_of 11)" = "CLOSED duplicate" ]
  [ "$(state_of 13)" = "CLOSED completed" ]
  [ "$(state_of 14)" = "OPEN -" ]
  [ "$(markers_on 11)" -eq 1 ]
  [ "$(markers_on 14)" -eq 0 ]
  [ "$(comments_of 14 | jq -r '.[0].body' | head -n 1)" = '<!-- groom/v1 -->' ]
}

@test "stdout is one JSON object with exactly the five lists (#3785, #3828)" {
  five
  run_apply
  [ "$status" -eq 0 ]
  [ "$(printf '%s\n' "$output" | jq -s 'length')" -eq 1 ]
  [ "$(printf '%s' "$output" | jq -c 'keys')" = '["already_done","closed","facts_kept","facts_written","skipped_changed"]' ]
}

@test "an approved close the report proposes but the maintainer left out stays open (#3785)" {
  five
  approve '[11]'
  run_apply
  [ "$status" -eq 0 ]
  [ "$(printf '%s' "$output" | jq -c .closed)" = '[11]' ]
  [ "$(state_of 12)" = "OPEN -" ]
  [ "$(state_of 13)" = "OPEN -" ]
  [ "$(markers_on 13)" -eq 0 ]
}

@test "--dry-run makes no write call and reports what it would do (#3785)" {
  five
  run_apply --dry-run
  [ "$status" -eq 0 ]
  [ "$(printf '%s' "$output" | jq -c .)" = \
    '{"closed":[11,12,13],"facts_written":[14,15],"skipped_changed":[],"already_done":[],"facts_kept":[]}' ]
  [ -z "$(writes)" ]
  [ "$(state_of 11)" = "OPEN -" ]
  [ "$(jq '[.[][]] | length' "$GH_DIR/comments.json")" -eq 0 ]
}

# --- an issue changed since the report ---------------------------------------------

@test "an issue whose body changed since the report is not closed and is skipped, exit 5 (#3785)" {
  five
  edit 12 '.body = "Also the totals row is wrong."'
  run_apply
  [ "$status" -eq 5 ]
  [ "$(printf '%s' "$output" | jq -c .)" = \
    '{"closed":[11,13],"facts_written":[14,15],"skipped_changed":[12],"already_done":[],"facts_kept":[]}' ]
  [ "$(state_of 12)" = "OPEN -" ]
  [ "$(markers_on 12)" -eq 0 ]
}

@test "a label or a title changed since the report is a change too (#3785)" {
  five
  edit 11 '.labels.nodes += [{name: "needs-design"}]'
  edit 13 '.title = "Order export: totals"'
  run_apply
  [ "$status" -eq 5 ]
  [ "$(printf '%s' "$output" | jq -c .skipped_changed)" = '[11,13]' ]
  [ "$(state_of 11)" = "OPEN -" ]
}

@test "a kept issue changed since the report gets no facts and is listed as changed (#3785)" {
  five
  edit 15 '.body = "Now about invoices."'
  run_apply
  [ "$status" -eq 5 ]
  [ "$(printf '%s' "$output" | jq -c '[.facts_written, .skipped_changed]')" = '[[14],[15]]' ]
  [ "$(comments_of 15)" = '[]' ]
}

@test "a comment added since the report does not count as a change (#3785)" {
  five
  comment 11 'Any news on this one?'
  run_apply
  [ "$status" -eq 0 ]
  [ "$(state_of 11)" = "CLOSED duplicate" ]
}

@test "the fingerprint apply compares is the one groom-evidence.zsh writes (#3785)" {
  issue 21
  "$REPO_ROOT/product/scripts/groom-evidence.zsh" --repo acme/widgets --issue 21 \
    --out "$BATS_TEST_TMPDIR/evidence.json"
  item 21 close-done ".[-1].fingerprint = \"$(jq -r '.issues[0].fingerprint' "$BATS_TEST_TMPDIR/evidence.json")\""
  write_report
  approve '[21]'
  run_apply
  [ "$status" -eq 0 ]
  [ "$(printf '%s' "$output" | jq -c .closed)" = '[21]' ]
}

# --- a run that stopped halfway ------------------------------------------------------

@test "a gh failure after three closes exits 3; a second run closes the rest with no second comment (#3785)" {
  local n
  for n in 31 32 33 34 35; do issue "$n"; item "$n" close-superseded; done
  write_report
  approve '[31, 32, 33, 34, 35]'
  GH_FAIL_CLOSES_AFTER=3 run_apply
  [ "$status" -eq 3 ]
  [ -z "$output" ]
  contains "$stderr" '#34'
  [ "$(state_of 33)" = "CLOSED not_planned" ]
  [ "$(state_of 34)" = "OPEN -" ]
  [ "$(state_of 35)" = "OPEN -" ]
  run_apply
  [ "$status" -eq 0 ]
  [ "$(printf '%s' "$output" | jq -c .)" = \
    '{"closed":[34,35],"facts_written":[],"skipped_changed":[],"already_done":[31,32,33],"facts_kept":[]}' ]
  for n in 31 32 33 34 35; do
    [ "$(markers_on "$n")" -eq 1 ]
    [ "$(state_of "$n")" = "CLOSED not_planned" ]
  done
}

@test "an open issue that already carries a groom-close comment is closed with no second comment (#3785)" {
  five
  comment 13 "$(close_comment)"
  run_apply
  [ "$status" -eq 0 ]
  [ "$(printf '%s' "$output" | jq -c .closed)" = '[11,12,13]' ]
  [ "$(state_of 13)" = "CLOSED completed" ]
  [ "$(markers_on 13)" -eq 1 ]
  [ "$(calls | grep -c 'X POST repos/acme/widgets/issues/13/comments')" -eq 0 ]
}

@test "a groom-close comment of another report, on an issue reopened since, stops no comment (#3785)" {
  five
  comment 13 "$(close_comment 0000000000000000000000000000000000000000000000000000000000000000)"
  run_apply
  [ "$status" -eq 0 ]
  [ "$(state_of 13)" = "CLOSED completed" ]
  [ "$(markers_on 13)" -eq 2 ]
  [ "$(calls | grep -c 'X POST repos/acme/widgets/issues/13/comments')" -eq 1 ]
}

@test "a groom-close marker from an author the trust rule does not cover stops no comment (#3785)" {
  five
  comment 13 "$(close_comment)" NONE
  comment 12 "$(close_comment)" NONE '{"type": "Bot", "login": "dependabot[bot]"}'
  run_apply
  [ "$status" -eq 0 ]
  [ "$(markers_on 13)" -eq 2 ]
  [ "$(calls | grep -c 'X POST repos/acme/widgets/issues/13/comments')" -eq 1 ]
  [ "$(calls | grep -c 'X POST repos/acme/widgets/issues/12/comments')" -eq 1 ]
}

@test "a groom-close marker from a member, a collaborator or the maintenance bot stops a second comment (#3785)" {
  five
  comment 11 "$(close_comment)" MEMBER
  comment 12 "$(close_comment)" COLLABORATOR
  comment 13 "$(close_comment)" NONE '{"type": "Bot", "login": "claude-maintenance-Acme[bot]"}'
  run_apply
  [ "$status" -eq 0 ]
  [ "$(printf '%s' "$output" | jq -c .closed)" = '[11,12,13]' ]
  [ "$(calls | grep -c 'X POST repos/acme/widgets/issues/1[123]/comments')" -eq 0 ]
}

@test "a gh failure reading the comments exits 3 and posts no comment (#3785)" {
  five
  GH_FAIL=comments run_apply
  [ "$status" -eq 3 ]
  [ -z "$output" ]
  contains "$stderr" 'comments of #11'
  [ -z "$(writes)" ]
  [ "$(state_of 11)" = "OPEN -" ]
}

@test "an issue closed by hand before the apply is already done: no comment, no close, exit 0 (#3785)" {
  five
  edit 11 '.state = "CLOSED"'
  run_apply
  [ "$status" -eq 0 ]
  [ "$(printf '%s' "$output" | jq -c '[.closed, .already_done, .skipped_changed]')" = '[[12,13],[11],[]]' ]
  [ "$(comments_of 11)" = '[]' ]
  [ "$(calls | grep -c 'issues/11')" -eq 0 ]
}

@test "the comment marker only stops a second comment: a changed open issue that carries one stays open (#3785)" {
  five
  comment 12 "$(close_comment)"
  edit 12 '.body = "Reworded since."'
  run_apply
  [ "$status" -eq 5 ]
  [ "$(printf '%s' "$output" | jq -c '[.closed, .skipped_changed, .already_done]')" = '[[11,13],[12],[]]' ]
  [ "$(state_of 12)" = "OPEN -" ]
}

@test "a gh failure reading an issue exits 3 and prints no result (#3785)" {
  five
  GH_FAIL=read run_apply
  [ "$status" -eq 3 ]
  [ -z "$output" ]
  [ -z "$(writes)" ]
}

@test "a gh failure posting the close comment exits 3 before the close (#3785)" {
  five
  GH_FAIL=post run_apply
  [ "$status" -eq 3 ]
  [ "$(state_of 11)" = "OPEN -" ]
  [ "$(calls | grep -c -- '-X PATCH repos/acme/widgets/issues/11 ')" -eq 0 ]
}

# --- what is refused ----------------------------------------------------------------

@test "a report_sha256 that does not match the report exits 2 and applies nothing (#3785)" {
  five
  printf '\nA line added after the approval.\n' >> "$REPORT"
  run_apply
  [ "$status" -eq 2 ]
  contains "$stderr" 'report_sha256'
  [ -z "$output" ]
  [ -z "$(calls)" ]
}

@test "a number in close whose report verdict is not a close exits 2 and applies nothing (#3785)" {
  five
  approve '[11, 14]'
  run_apply
  [ "$status" -eq 2 ]
  contains "$stderr" '#14'
  [ -z "$(calls)" ]
}

@test "a refused close, which the report lists as keep, cannot be approved (#3785)" {
  issue 41
  item 41 keep '.[-1].facts = null | .[-1].evidence = ["close-done was proposed and refused: it cites no evidence."]'
  write_report
  approve '[41]'
  run_apply
  [ "$status" -eq 2 ]
  [ -z "$(calls)" ]
}

@test "a number in close that the report does not list exits 2 and applies nothing (#3785)" {
  five
  approve '[11, 99]'
  run_apply
  [ "$status" -eq 2 ]
  contains "$stderr" '#99'
  [ -z "$(calls)" ]
}

@test "an approval that is not groom-approval/v1 exits 2 and applies nothing (#3785)" {
  five
  local bad
  for bad in '.schema = "groom-approval/v2"' '.close = ["11"]' '.close = [11, 11]' '.types_approved = "yes"' \
    'del(.report_sha256)' '. + {extra: 1}'; do
    jq "$bad" "$APPROVED" > "$APPROVED.new"
    run --separate-stderr "$SCRIPT" --report "$REPORT" --approved "$APPROVED.new"
    [ "$status" -eq 2 ]
  done
  [ -z "$(calls)" ]
}

@test "a report with no groom-report/v1 block exits 2 (#3785)" {
  printf '# Backlog grooming\n\nNo block here.\n' > "$REPORT"
  approve '[]'
  run_apply
  [ "$status" -eq 2 ]
  [ -z "$(calls)" ]
}

@test "a groom-report block of another schema, or one that breaks the contract, exits 2 (#3785)" {
  five
  local bad
  for bad in '.schema = "groom-report/v2"' '.items += [.items[0]]' '.repo = "not a repo"' \
    '.items[0].fingerprint = "abc"'; do
    write_report "$bad"
    approve '[]'
    run_apply
    [ "$status" -eq 2 ]
    contains "$stderr" 'no readable groom-report/v1 block'
  done
  [ -z "$(calls)" ]
}

@test "facts that groom-facts.zsh would refuse exit 2 before anything is applied (#3785)" {
  five
  jq '(.[] | select(.number == 15) | .facts.estimate.size) = "XXL"' "$GH_DIR/items.json" > "$GH_DIR/items.new"
  mv "$GH_DIR/items.new" "$GH_DIR/items.json"
  write_report
  approve '[11, 12, 13]'
  run_apply
  [ "$status" -eq 2 ]
  contains "$stderr" '#15'
  [ -z "$(calls)" ]
}

@test "usage: a missing or unknown argument exits 2 (#3785)" {
  run --separate-stderr "$SCRIPT" --report "$REPORT"
  [ "$status" -eq 2 ]
  run --separate-stderr "$SCRIPT" --report "$REPORT" --approved "$APPROVED" --force
  [ "$status" -eq 2 ]
  run --separate-stderr "$SCRIPT" --report "$BATS_TEST_TMPDIR/none.md" --approved "$APPROVED"
  [ "$status" -eq 2 ]
  run --separate-stderr "$SCRIPT" --help
  [ "$status" -eq 0 ]
  starts_with "$output" 'usage: apply-groom-report.zsh'
}

# --- the close ------------------------------------------------------------------------

@test "close-done closes as completed, close-duplicate as duplicate, every other close as not planned (#3785, #3877)" {
  local n=50 v
  for v in close-done close-superseded close-duplicate close-not-worth-building close-no-longer-wanted; do
    n=$((n + 1)); issue "$n"; item "$n" "$v"
  done
  jq '(.[] | select(.verdict == "close-duplicate") | .duplicate_of) = 51
    | (.[] | select(.verdict == "close-not-worth-building") | .rule) = "GR-1"
    | (.[] | select(.verdict == "close-no-longer-wanted") | .charter_entry) = "NG-1"' "$GH_DIR/items.json" \
    > "$GH_DIR/items.new"
  mv "$GH_DIR/items.new" "$GH_DIR/items.json"
  write_report
  approve '[51, 52, 53, 54, 55]'
  run_apply
  [ "$status" -eq 0 ]
  [ "$(state_of 51)" = "CLOSED completed" ]
  [ "$(state_of 53)" = "CLOSED duplicate" ]
  for n in 52 54 55; do [ "$(state_of "$n")" = "CLOSED not_planned" ]; done
  [ "$(calls | grep -c -- '-X PATCH repos/acme/widgets/issues/51 -f state=closed -f state_reason=completed$')" -eq 1 ]
  [ "$(calls | grep -c -- '-X PATCH repos/acme/widgets/issues/53 -f state=closed -f state_reason=duplicate$')" -eq 1 ]
  for n in 52 54 55; do
    [ "$(calls | grep -c -- "-X PATCH repos/acme/widgets/issues/$n -f state=closed -f state_reason=not_planned\$")" -eq 1 ]
  done
}

@test "the close comment opens with the marker and carries the reason, the evidence and the reopen sentence (#3785)" {
  five
  jq --argjson ev '["Marked as a duplicate of #13 on 2026-11-02.", "Both ask for the same CSV column."]' \
    '(.[] | select(.number == 11) | .evidence) = $ev' "$GH_DIR/items.json" > "$GH_DIR/items.new"
  mv "$GH_DIR/items.new" "$GH_DIR/items.json"
  write_report
  approve '[11]'
  run_apply
  [ "$status" -eq 0 ]
  local body
  body="$(comments_of 11 | jq -r '.[0].body')"
  [ "$(printf '%s\n' "$body" | head -n 1)" = '<!-- groom-close/v1 -->' ]
  contains "$body" 'a duplicate of #13'
  contains "$body" '- Marked as a duplicate of #13 on 2026-11-02.'
  contains "$body" '- Both ask for the same CSV column.'
  [ "$(printf '%s\n' "$body" | tail -n 1)" = 'Reopen it if you want it after all.' ]
}

@test "the close comment names the rule, the charter entry, or done (#3785)" {
  issue 61; issue 62; issue 63; issue 64
  item 61 close-not-worth-building '.[-1].rule = "GR-2"'
  item 62 close-no-longer-wanted '.[-1].charter_entry = "NG-1"'
  item 63 close-no-longer-wanted
  item 64 close-done
  write_report
  approve '[61, 62, 63, 64]'
  run_apply
  [ "$status" -eq 0 ]
  contains "$(comments_of 61 | jq -r '.[0].body')" 'not worth building, by the grooming rule GR-2'
  contains "$(comments_of 62 | jq -r '.[0].body')" 'it contradicts the charter entry NG-1'
  contains "$(comments_of 63 | jq -r '.[0].body')" 'no longer wanted'
  contains "$(comments_of 64 | jq -r '.[0].body')" 'closed this issue as done'
}

@test "evidence is plain text in the comment: Markdown, HTML and mentions are escaped (#3785)" {
  five
  jq '(.[] | select(.number == 13) | .evidence) = ["<b>done</b> @someone in [PR](https://x.example)"]' \
    "$GH_DIR/items.json" > "$GH_DIR/items.new"
  mv "$GH_DIR/items.new" "$GH_DIR/items.json"
  write_report
  approve '[13]'
  run_apply
  [ "$status" -eq 0 ]
  local body
  body="$(comments_of 13 | jq -r '.[0].body')"
  lacks "$body" '<b>'
  lacks "$body" ' @someone'
  contains "$body" '\<b\>done\</b\> \@someone in \[PR\]'
}

# --- the facts ------------------------------------------------------------------------

@test "types_approved false writes the facts with type null and no rests_on (#3785)" {
  five
  approve '[11, 12, 13]' false
  run_apply
  [ "$status" -eq 0 ]
  local block
  block="$(comments_of 14 | jq -r '.[0].body' | awk '/^```json$/{f=1;next} /^```$/{f=0} f' | jq -c '[.type, .rests_on]')"
  [ "$block" = '[null,[]]' ]
}

@test "types_approved true writes the judge's type (#3785)" {
  five
  run_apply
  [ "$status" -eq 0 ]
  local block
  block="$(comments_of 14 | jq -r '.[0].body' | awk '/^```json$/{f=1;next} /^```$/{f=0} f' | jq -c '[.type, .rests_on]')"
  [ "$block" = '["feature",["S-3"]]' ]
}

@test "a refine item gets its facts, and a keep with no facts gets nothing (#3785)" {
  issue 71; issue 72
  item 71 refine
  item 72 keep '.[-1].facts = null'
  write_report
  approve '[]'
  run_apply
  [ "$status" -eq 0 ]
  [ "$(printf '%s' "$output" | jq -c .facts_written)" = '[71]' ]
  [ "$(comments_of 72)" = '[]' ]
}

@test "a second apply edits the facts comment in place and posts no second one (#3785)" {
  five
  run_apply
  [ "$status" -eq 0 ]
  run_apply
  [ "$status" -eq 0 ]
  [ "$(printf '%s' "$output" | jq -c '[.closed, .already_done, .facts_written]')" = '[[],[11,12,13],[14,15]]' ]
  [ "$(comments_of 14 | jq 'length')" -eq 1 ]
}

@test "a facts write groom-facts.zsh refuses, two facts comments on a kept issue, exits 3 with no result (#3807)" {
  issue 14
  item 14 keep
  write_report
  approve '[]'
  comment 14 "$(printf '<!-- groom/v1 -->\nOwned by the groomer.')"
  comment 14 "$(printf '<!-- groom/v1 -->\nOwned by the groomer.')"
  run_apply
  [ "$status" -eq 3 ]
  [ -z "$output" ]
  contains "$stderr" 'groom-facts.zsh could not write the facts of #14 of acme/widgets'
}

@test "a facts write refused for an untrusted author passes groom-facts.zsh's refusal line to stderr, exit 3 (#3917)" {
  issue 14
  item 14 keep
  write_report
  approve '[]'
  GH_POST_AS=NONE run_apply
  [ "$status" -eq 3 ]
  [ -z "$output" ]
  contains "$stderr" \
    'groom-facts.zsh: the comment 100 created on acme/widgets#14 is not a facts comment: its author octo-writer is not trusted'
  contains "$stderr" 'groom-facts.zsh could not write the facts of #14 of acme/widgets'
  [ "$(comments_of 14)" = '[]' ]
}

# --- a decline at Approval 5 keeps the facts approved earlier (#3828) -----------

# groomed <number> — the issue already holds readable facts: the fixture's, type
# feature and rests_on ["S-3"], written by groom-facts.zsh through the stub
groomed() {
  jq '. + {verdict: "keep"}' "$BLOCK" > "$BATS_TEST_TMPDIR/facts-$1.json"
  "$REPO_ROOT/product/scripts/groom-facts.zsh" write --repo acme/widgets --issue "$1" \
    --file "$BATS_TEST_TMPDIR/facts-$1.json" >/dev/null
  rm -f "$GH_DIR/log"
}
facts_of() {
  comments_of "$1" | jq -r '.[0].body' | awk '/^```json$/{f=1;next} /^```$/{f=0} f' | jq -c '[.type, .rests_on]'
}

# with_facts_log — run apply from a copy whose groom-facts.zsh logs each subcommand
# to $GH_DIR/facts-log, then runs the real one
with_facts_log() {
  local d="$BATS_TEST_TMPDIR/scripts"
  mkdir -p "$d"
  cp "$REPO_ROOT/product/scripts/apply-groom-report.zsh" "$d/"
  printf '#!/bin/sh\necho "$1" >> "$GH_DIR/facts-log"\nexec "%s" "$@"\n' \
    "$REPO_ROOT/product/scripts/groom-facts.zsh" > "$d/groom-facts.zsh"
  chmod +x "$d/groom-facts.zsh" "$d/apply-groom-report.zsh"
  SCRIPT="$d/apply-groom-report.zsh"
}

@test "types_approved false keeps an issue's readable facts: no write, facts_kept, exit 0 (#3828)" {
  issue 14; issue 15
  item 14 keep; item 15 refine
  groomed 14; groomed 15
  write_report
  approve '[]' false
  run_apply
  [ "$status" -eq 0 ]
  [ "$output" = '{"closed":[],"facts_written":[],"skipped_changed":[],"already_done":[],"facts_kept":[14,15]}' ]
  [ "$(facts_of 14)" = '["feature",["S-3"]]' ]
  [ "$(facts_of 15)" = '["feature",["S-3"]]' ]
  [ "$(comments_of 14 | jq 'length')" -eq 1 ]
  [ -z "$(writes)" ]
}

@test "types_approved false: a groomed issue keeps its facts, one with no facts comment gets type null (#3828)" {
  issue 14; issue 15; issue 16
  item 14 keep; item 15 keep; item 16 refine
  groomed 14; groomed 15
  write_report
  approve '[]' false
  run_apply
  [ "$status" -eq 0 ]
  [ "$(printf '%s' "$output" | jq -c '[.facts_kept, .facts_written, .skipped_changed]')" = '[[14,15],[16],[]]' ]
  [ "$(facts_of 14)" = '["feature",["S-3"]]' ]
  [ "$(facts_of 16)" = '[null,[]]' ]
  [ "$(writes | grep -c 'issues/16/comments')" -eq 1 ]
  [ "$(writes | grep -c 'issues/1[45]/')" -eq 0 ]
}

@test "types_approved false: a groomed issue after one with no facts comment still keeps its facts (#3828)" {
  issue 14; issue 15
  item 14 keep; item 15 keep
  groomed 15
  write_report
  approve '[]' false
  run_apply
  [ "$status" -eq 0 ]
  [ "$(printf '%s' "$output" | jq -c '[.facts_kept, .facts_written]')" = '[[15],[14]]' ]
  [ "$(facts_of 15)" = '["feature",["S-3"]]' ]
  [ "$(writes | grep -c 'issues/15/')" -eq 0 ]
}

@test "types_approved false: a facts read that exits 3 stops apply, exit 3, the issue named, no facts written (#3828)" {
  issue 14
  item 14 keep
  write_report
  approve '[]' false
  comment 14 "$(printf '<!-- groom/v1 -->\nOwned by the groomer.')"
  comment 14 "$(printf '<!-- groom/v1 -->\nOwned by the groomer.')"
  run_apply
  [ "$status" -eq 3 ]
  [ -z "$output" ]
  contains "$stderr" 'groom-facts.zsh could not read the facts of #14 of acme/widgets, so none were written for it'
  [ "$(comments_of 14 | jq 'length')" -eq 2 ]
  [ -z "$(writes)" ]
}

@test "types_approved false: a gh failure inside the facts read stops apply, exit 3, nothing written (#3828)" {
  issue 14
  item 14 keep
  write_report
  approve '[]' false
  GH_FAIL=comments run_apply
  [ "$status" -eq 3 ]
  [ -z "$output" ]
  contains "$stderr" 'groom-facts.zsh: gh failed reading the comments of acme/widgets#14'
  contains "$stderr" 'groom-facts.zsh could not read the facts of #14 of acme/widgets'
  [ "$(comments_of 14)" = '[]' ]
}

@test "types_approved false: a facts read that exits 2 stops apply too, exit 3, the facts left as they were (#3828)" {
  issue 14
  item 14 keep
  groomed 14
  write_report
  approve '[]' false
  with_facts_log
  printf '#!/bin/sh\n[ "$1" != read ] || exit 2\nexec "%s" "$@"\n' \
    "$REPO_ROOT/product/scripts/groom-facts.zsh" > "$BATS_TEST_TMPDIR/scripts/groom-facts.zsh"
  run_apply
  [ "$status" -eq 3 ]
  [ -z "$output" ]
  contains "$stderr" 'groom-facts.zsh could not read the facts of #14 of acme/widgets, so none were written for it'
  [ -z "$(writes)" ]
  [ "$(facts_of 14)" = '["feature",["S-3"]]' ]
}

@test "types_approved false: --dry-run reads the facts and names what it would keep and write (#3828)" {
  issue 14; issue 15
  item 14 keep; item 15 keep
  groomed 14
  write_report
  approve '[]' false
  run_apply --dry-run
  [ "$status" -eq 0 ]
  [ "$(printf '%s' "$output" | jq -c '[.facts_kept, .facts_written]')" = '[[14],[15]]' ]
  [ -z "$(writes)" ]
  [ "$(comments_of 15)" = '[]' ]
}

@test "types_approved false runs groom-facts.zsh read once per unchanged keep or refine item (#3828)" {
  issue 14; issue 15
  item 14 keep; item 15 keep
  groomed 14
  write_report
  approve '[]' false
  with_facts_log
  run_apply
  [ "$status" -eq 0 ]
  [ "$(grep -c '^read$' "$GH_DIR/facts-log")" -eq 2 ]
}

@test "types_approved false: a changed or closed groomed issue is skipped_changed, and its facts are not read (#3828)" {
  issue 14; issue 15
  item 14 keep; item 15 keep
  groomed 14; groomed 15
  write_report
  approve '[]' false
  edit 14 '.body = "Reworded since."'
  edit 15 '.state = "CLOSED"'
  with_facts_log
  run_apply
  [ "$status" -eq 5 ]
  [ "$output" = '{"closed":[],"facts_written":[],"skipped_changed":[14,15],"already_done":[],"facts_kept":[]}' ]
  [ "$(grep -c '^read$' "$GH_DIR/facts-log" || true)" -eq 0 ]
}

@test "types_approved true runs no groom-facts.zsh read and overwrites the facts as before (#3828)" {
  issue 14; issue 15
  item 14 keep; item 15 keep
  groomed 14
  write_report
  approve '[]' true
  with_facts_log
  run_apply
  [ "$status" -eq 0 ]
  [ "$output" = '{"closed":[],"facts_written":[14,15],"skipped_changed":[],"already_done":[],"facts_kept":[]}' ]
  [ "$(grep -c '^read$' "$GH_DIR/facts-log" || true)" -eq 0 ]
  [ "$(grep -c '^write$' "$GH_DIR/facts-log")" -eq 2 ]
  [ "$(comments_of 14 | jq 'length')" -eq 1 ]
}

# --- the contract ---------------------------------------------------------------

@test "the contract: the close comment names the report it applies, and only that report's stops a second (#3785)" {
  local s
  s="$(awk 'f && /^## /{exit} /^### Applying the report \(`apply-groom-report.zsh`\)$/{f=1} f' \
    "$REPO_ROOT/ARCHITECTURE.md" | tr '\n' ' ' | tr -s ' ')"
  contains "$s" '**The close comment names the report it applies**: its first line is `<!-- groom-close/v1 -->` and its second `<!-- report_sha256: <the report'"'"'s sha256> -->`.'
  contains "$s" 'A trusted close comment stops a second one only when its second line names the report being applied, so the close comment of an earlier grooming, on an issue reopened since, stops nothing.'
  contains "$s" 'The marker never counts an open issue as done.'
}
