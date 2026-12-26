#!/usr/bin/env bats
#
# groom-facts.zsh (#3780, epic #3197): the one reader and writer of an issue's
# groom/v1 facts comment. A stub `gh` keeps the issue's comments in a JSON file
# and logs every call, so no test reaches GitHub and every test can see that the
# issue body and labels are never touched.

bats_require_minimum_version 1.5.0

load assertions

setup() {
  unset GITHUB_ACTIONS
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  SCRIPT="$REPO_ROOT/product/scripts/groom-facts.zsh"
  BLOCK="$REPO_ROOT/tests/fixtures/product-groom/block.json"
  BIN="$BATS_TEST_TMPDIR/bin"
  GH_DIR="$BATS_TEST_TMPDIR/gh"
  mkdir -p "$BIN" "$GH_DIR"
  export GH_DIR
  echo '[]' > "$GH_DIR/comments.json"
  stub_gh
}

# gh: one $GH_DIR/log line per call, its argv joined by spaces. It answers
#   api --paginate repos/<r>/issues/<n>/comments?per_page=100  the comment list
#   api -X POST repos/<r>/issues/<n>/comments --input -        adds a comment
#   api -X PATCH repos/<r>/issues/comments/<id> --input -      replaces its body
#   api -X DELETE repos/<r>/issues/comments/<id>               removes it
# from $GH_DIR/comments.json; anything else exits 1. GH_FAIL=list|post|patch|delete
# fails that call; GH_RAW_LIST answers the list with that text instead;
# GH_POST_AS is the new comment's author association, OWNER when unset;
# GH_POST_TYPE and GH_POST_LOGIN are its author's type and login, User and
# octo-writer when unset.
stub_gh() {
  cat > "$BIN/gh" <<'EOF'
#!/bin/sh
echo "$*" >> "$GH_DIR/log"
c="$GH_DIR/comments.json"
case "$1 $2 $3" in
  "api --paginate repos/"*"/comments?per_page=100")
    [ "${GH_FAIL:-}" != list ] || { echo "HTTP 502: Bad Gateway" >&2; exit 1; }
    if [ -n "${GH_RAW_LIST:-}" ]; then printf '%s\n' "$GH_RAW_LIST"; else cat "$c"; fi ;;
  "api -X POST")
    [ "${GH_FAIL:-}" != post ] || { echo "HTTP 502: Bad Gateway" >&2; exit 1; }
    body="$(jq -r .body)"
    jq --arg b "$body" --arg a "${GH_POST_AS:-OWNER}" \
      --arg t "${GH_POST_TYPE:-User}" --arg l "${GH_POST_LOGIN:-octo-writer}" \
      '. + [{id: (100 + length), body: $b, author_association: $a, user: {type: $t, login: $l}}]' \
      "$c" > "$c.new" \
      && mv "$c.new" "$c"
    jq -c '.[-1]' "$c" ;;
  "api -X PATCH")
    [ "${GH_FAIL:-}" != patch ] || { echo "HTTP 502: Bad Gateway" >&2; exit 1; }
    id="${4##*/}"; body="$(jq -r .body)"
    jq --argjson id "$id" --arg b "$body" 'map(if .id == $id then .body = $b else . end)' "$c" > "$c.new" \
      && mv "$c.new" "$c"
    jq -c --argjson id "$id" '.[] | select(.id == $id)' "$c" ;;
  "api -X DELETE")
    [ "${GH_FAIL:-}" != delete ] || { echo "HTTP 502: Bad Gateway" >&2; exit 1; }
    id="${4##*/}"
    jq --argjson id "$id" 'map(select(.id != $id))' "$c" > "$c.new" && mv "$c.new" "$c" ;;
  *) echo "stub gh: unexpected call: $*" >&2; exit 1 ;;
esac
EOF
  chmod +x "$BIN/gh"
  export PATH="$BIN:$PATH"
}

calls() { cat "$GH_DIR/log" 2>/dev/null; }
LIST='api --paginate repos/acme/widgets/issues/7/comments?per_page=100'

# comment <id> <body> [<author_association>] — append one comment to the stub's list,
# its author an OWNER unless the third argument names another association
comment() {
  jq --argjson id "$1" --arg b "$2" --arg a "${3:-OWNER}" '. + [{id: $id, body: $b, author_association: $a}]' \
    "$GH_DIR/comments.json" > "$GH_DIR/c.new"
  mv "$GH_DIR/c.new" "$GH_DIR/comments.json"
}

# block <jq update> — the fixture block after the update, in $BATS_TEST_TMPDIR/block.json
block() {
  jq "${1:-.}" "$BLOCK" > "$BATS_TEST_TMPDIR/block.json"
}

# facts_body <block file> — a facts comment's body holding that file's block
facts_body() {
  printf '<!-- groom/v1 -->\nOwned by the groomer.\n\n<details>\n<summary>f</summary>\n\n```json\n%s\n```\n\n%s' \
    "$(cat "$1")" "</details>"
}

# --- write and read ---------------------------------------------------------------

@test "write then read round-trips the block, and write prints the new comment's id (#3780)" {
  comment 1 'an ordinary comment'
  run --separate-stderr "$SCRIPT" write --repo acme/widgets --issue 7 --file "$BLOCK"
  [ "$status" -eq 0 ]
  [ "$output" = "groom-facts: created 101" ]
  run --separate-stderr "$SCRIPT" read --repo acme/widgets --issue 7
  [ "$status" -eq 0 ]
  [ "$output" = "$(jq -c . "$BLOCK")" ]
  [ "$(calls)" = "$(printf '%s\n' "$LIST" 'api -X POST repos/acme/widgets/issues/7/comments --input -' "$LIST")" ]
}

@test "the facts comment: marker first line, one owner sentence, a collapsed details holding one json fence (#3780)" {
  run --separate-stderr "$SCRIPT" write --repo acme/widgets --issue 7 --file "$BLOCK"
  [ "$status" -eq 0 ]
  local body
  body="$(jq -r '.[0].body' "$GH_DIR/comments.json")"
  [ "$(printf '%s\n' "$body" | sed -n 1p)" = '<!-- groom/v1 -->' ]
  [ "$(printf '%s\n' "$body" | sed -n 2p)" = \
    'The backlog groomer (`/product:groom-backlog`) owns this comment and edits it in place.' ]
  [ "$(printf '%s\n' "$body" | sed -n 4p)" = '<details>' ]
  [ "$(printf '%s\n' "$body" | grep -c '^```json$')" -eq 1 ]
  [ "$(printf '%s\n' "$body" | tail -n 1)" = '</details>' ]
  [ "$(printf '%s\n' "$body" | awk '/^```json$/{f=1;next} /^```$/{f=0} f' | jq -c .)" = "$(jq -c . "$BLOCK")" ]
}

@test "a second write edits the same comment in place and creates none (#3780)" {
  "$SCRIPT" write --repo acme/widgets --issue 7 --file "$BLOCK"
  block '.verdict = "refine" | .missing = ["No acceptance criteria"]'
  run --separate-stderr "$SCRIPT" write --repo acme/widgets --issue 7 --file "$BATS_TEST_TMPDIR/block.json"
  [ "$status" -eq 0 ]
  [ "$output" = "groom-facts: edited 100" ]
  [ "$(jq 'length' "$GH_DIR/comments.json")" -eq 1 ]
  [ "$(calls | grep -c 'X POST')" -eq 1 ]
  [ "$(calls | tail -n 1)" = 'api -X PATCH repos/acme/widgets/issues/comments/100 --input -' ]
  run --separate-stderr "$SCRIPT" read --repo acme/widgets --issue 7
  [ "$(printf '%s' "$output" | jq -r .verdict)" = refine ]
}

@test "a write of the block the comment already holds makes no edit (#3780)" {
  "$SCRIPT" write --repo acme/widgets --issue 7 --file "$BLOCK"
  run --separate-stderr "$SCRIPT" write --repo acme/widgets --issue 7 --file "$BLOCK"
  [ "$status" -eq 0 ]
  [ "$output" = "groom-facts: unchanged 100" ]
  lacks "$(calls)" 'PATCH'
}

@test "read with no facts comment exits 1; a comment that only mentions the marker is not one (#3780)" {
  comment 1 'see the <!-- groom/v1 --> comment below'
  comment 2 "$(printf 'quoting it:\n<!-- groom/v1 -->')"
  run --separate-stderr "$SCRIPT" read --repo acme/widgets --issue 7
  [ "$status" -eq 1 ]
  [ -z "$output" ]
  [ "$stderr" = "groom-facts.zsh: acme/widgets#7 has no facts comment" ]
}

@test "two facts comments: read and write both exit 3 naming both, and nothing is written (#3780)" {
  facts_body "$BLOCK" > "$BATS_TEST_TMPDIR/body"
  comment 11 "$(cat "$BATS_TEST_TMPDIR/body")"
  comment 12 'ordinary'
  comment 13 "$(cat "$BATS_TEST_TMPDIR/body")"
  run --separate-stderr "$SCRIPT" read --repo acme/widgets --issue 7
  [ "$status" -eq 3 ]
  [ "$stderr" = "groom-facts.zsh: acme/widgets#7 has 2 facts comments: 11, 13" ]
  run --separate-stderr "$SCRIPT" write --repo acme/widgets --issue 7 --file "$BLOCK"
  [ "$status" -eq 3 ]
  [ "$stderr" = "groom-facts.zsh: acme/widgets#7 has 2 facts comments: 11, 13" ]
  [ "$(calls)" = "$(printf '%s\n' "$LIST" "$LIST")" ]
}

@test "a marker comment from an untrusted author is not a facts comment; the maintenance App bot's is (#3780)" {
  facts_body "$BLOCK" > "$BATS_TEST_TMPDIR/body"
  comment 31 "$(cat "$BATS_TEST_TMPDIR/body")" NONE
  comment 32 "$(cat "$BATS_TEST_TMPDIR/body")" CONTRIBUTOR
  run --separate-stderr "$SCRIPT" read --repo acme/widgets --issue 7
  [ "$status" -eq 1 ]
  [ "$stderr" = "groom-facts.zsh: acme/widgets#7 has no facts comment" ]
  run --separate-stderr "$SCRIPT" write --repo acme/widgets --issue 7 --file "$BLOCK"
  [ "$status" -eq 0 ]
  [ "$output" = "groom-facts: created 102" ]
  [ "$(jq -r '.[0].body, .[1].body' "$GH_DIR/comments.json")" = "$(cat "$BATS_TEST_TMPDIR/body"; echo; cat "$BATS_TEST_TMPDIR/body")" ]
  local bot fake
  bot="$(jq -cn --arg b "$(facts_body "$BLOCK")" \
    '[{id: 41, body: $b, author_association: "NONE", user: {type: "Bot", login: "claude-maintenance-Acme[bot]"}}]')"
  fake="$(jq -cn --arg b "$(facts_body "$BLOCK")" \
    '[{id: 42, body: $b, author_association: "NONE", user: {type: "User", login: "claude-maintenance-acme"}}]')"
  GH_RAW_LIST="$bot" run --separate-stderr "$SCRIPT" read --repo acme/widgets --issue 7
  [ "$status" -eq 0 ]
  [ "$output" = "$(jq -c . "$BLOCK")" ]
  GH_RAW_LIST="$fake" run --separate-stderr "$SCRIPT" read --repo acme/widgets --issue 7
  [ "$status" -eq 1 ]
}

@test "write by an author the trust rule does not cover is exit 3 naming the author, and deletes the comment it created (#3780, #3807)" {
  comment 1 'an ordinary comment'
  GH_POST_AS=NONE run --separate-stderr "$SCRIPT" write --repo acme/widgets --issue 7 --file "$BLOCK"
  [ "$status" -eq 3 ]
  [ -z "$output" ]
  [ "$stderr" = "$(printf '%s\n%s' \
    'groom-facts.zsh: the comment 101 created on acme/widgets#7 is not a facts comment: its author octo-writer is not trusted' \
    'groom-facts.zsh: deleted the comment 101')" ]
  [ "$(jq -c 'map(.id)' "$GH_DIR/comments.json")" = '[1]' ]
  [ "$(calls | tail -n 1)" = 'api -X DELETE repos/acme/widgets/issues/comments/101' ]
}

@test "write by the maintenance App bot is kept; by a user with the bot's name it is refused and deleted (#3807)" {
  GH_POST_AS=NONE GH_POST_TYPE=Bot GH_POST_LOGIN='claude-maintenance-Acme[bot]' \
    run --separate-stderr "$SCRIPT" write --repo acme/widgets --issue 7 --file "$BLOCK"
  [ "$status" -eq 0 ]
  [ "$output" = "groom-facts: created 100" ]
  lacks "$(calls)" 'X DELETE'
  [ "$(jq -c 'map(.id)' "$GH_DIR/comments.json")" = '[100]' ]
  echo '[]' > "$GH_DIR/comments.json"
  GH_POST_AS=NONE GH_POST_LOGIN=claude-maintenance-acme \
    run --separate-stderr "$SCRIPT" write --repo acme/widgets --issue 7 --file "$BLOCK"
  [ "$status" -eq 3 ]
  [ "$(jq -c 'map(.id)' "$GH_DIR/comments.json")" = '[]' ]
  [ "$(calls | tail -n 1)" = 'api -X DELETE repos/acme/widgets/issues/comments/100' ]
}

# authored <id> <body> <type> <login> — append one comment by that author, association NONE,
# as the maintenance App bot's comments and a mimicking user's both carry
authored() {
  jq --argjson id "$1" --arg b "$2" --arg t "$3" --arg l "$4" \
    '. + [{id: $id, body: $b, author_association: "NONE", user: {type: $t, login: $l}}]' \
    "$GH_DIR/comments.json" > "$GH_DIR/c.new"
  mv "$GH_DIR/c.new" "$GH_DIR/comments.json"
}

@test "a second write edits the maintenance App bot's facts comment in place and creates none (#3934)" {
  authored 41 "$(facts_body "$BLOCK")" Bot 'claude-maintenance-Acme[bot]'
  block '.verdict = "refine" | .missing = ["No acceptance criteria"]'
  run --separate-stderr "$SCRIPT" write --repo acme/widgets --issue 7 --file "$BATS_TEST_TMPDIR/block.json"
  [ "$status" -eq 0 ]
  [ "$output" = "groom-facts: edited 41" ]
  [ "$(calls)" = "$(printf '%s\n' "$LIST" 'api -X PATCH repos/acme/widgets/issues/comments/41 --input -')" ]
  [ "$(jq -c 'map(.id)' "$GH_DIR/comments.json")" = '[41]' ]
  run --separate-stderr "$SCRIPT" read --repo acme/widgets --issue 7
  [ "$status" -eq 0 ]
  [ "$output" = "$(jq -c . "$BATS_TEST_TMPDIR/block.json")" ]
}

@test "beside the bot's facts comment, one from a user whose login mimics the bot is never edited (#3934)" {
  authored 41 "$(facts_body "$BLOCK")" Bot 'claude-maintenance-Acme[bot]'
  authored 42 "$(facts_body "$BLOCK")" User claude-maintenance-acme
  block '.verdict = "refine" | .missing = ["No acceptance criteria"]'
  run --separate-stderr "$SCRIPT" write --repo acme/widgets --issue 7 --file "$BATS_TEST_TMPDIR/block.json"
  [ "$status" -eq 0 ]
  [ "$output" = "groom-facts: edited 41" ]
  [ "$(calls)" = "$(printf '%s\n' "$LIST" 'api -X PATCH repos/acme/widgets/issues/comments/41 --input -')" ]
  lacks "$(calls)" 'comments/42'
  [ "$(jq -r '.[] | select(.id == 42) | .body' "$GH_DIR/comments.json")" = "$(facts_body "$BLOCK")" ]
  [ "$(jq -c 'map(.id)' "$GH_DIR/comments.json")" = '[41,42]' ]
}

@test "repeated refused writes leave no comment behind (#3807)" {
  GH_POST_AS=CONTRIBUTOR run "$SCRIPT" write --repo acme/widgets --issue 7 --file "$BLOCK"
  [ "$status" -eq 3 ]
  GH_POST_AS=CONTRIBUTOR run "$SCRIPT" write --repo acme/widgets --issue 7 --file "$BLOCK"
  [ "$status" -eq 3 ]
  [ "$(jq 'length' "$GH_DIR/comments.json")" -eq 0 ]
  [ "$(calls | grep -c 'X DELETE')" -eq 2 ]
}

@test "a refused write whose delete fails is still exit 3, and says to delete the comment by hand (#3807)" {
  GH_POST_AS=NONE GH_FAIL=delete run --separate-stderr "$SCRIPT" write --repo acme/widgets --issue 7 --file "$BLOCK"
  [ "$status" -eq 3 ]
  [ -z "$output" ]
  [ "$stderr" = "$(printf '%s\n%s' \
    'groom-facts.zsh: the comment 100 created on acme/widgets#7 is not a facts comment: its author octo-writer is not trusted' \
    'groom-facts.zsh: could not delete the comment 100: delete it by hand')" ]
}

@test "a comment list of two pages: read finds a facts comment on page 2, and one on each page is exit 3 (#3780)" {
  local one two
  one="$(jq -cn --arg b "$(facts_body "$BLOCK")" '[{id: 21, body: $b, author_association: "MEMBER"}]')"
  two="$(jq -cn --arg b "$(facts_body "$BLOCK")" '[{id: 22, body: $b, author_association: "MEMBER"}]')"
  GH_RAW_LIST="$(printf '%s\n%s' '[{"id":20,"body":"ordinary"}]' "$two")" \
    run --separate-stderr "$SCRIPT" read --repo acme/widgets --issue 7
  [ "$status" -eq 0 ]
  [ "$output" = "$(jq -c . "$BLOCK")" ]
  GH_RAW_LIST="$(printf '%s\n%s' "$one" "$two")" run --separate-stderr "$SCRIPT" read --repo acme/widgets --issue 7
  [ "$status" -eq 3 ]
  [ "$stderr" = "groom-facts.zsh: acme/widgets#7 has 2 facts comments: 21, 22" ]
}

@test "read: a facts comment whose block is not JSON, or fails validation, is unreadable, exit 3 (#3780)" {
  comment 5 "$(printf '<!-- groom/v1 -->\nOwned.\n\n```json\n{ not json\n```')"
  run --separate-stderr "$SCRIPT" read --repo acme/widgets --issue 7
  [ "$status" -eq 3 ]
  [ -z "$output" ]
  contains "$stderr" "the facts comment 5 on acme/widgets#7 holds an unreadable block"
  contains "$stderr" "groom: schema: the block is not readable JSON"
  echo '[]' > "$GH_DIR/comments.json"
  block '.verdict = "close"'
  comment 6 "$(facts_body "$BATS_TEST_TMPDIR/block.json")"
  run --separate-stderr "$SCRIPT" read --repo acme/widgets --issue 7
  [ "$status" -eq 3 ]
  contains "$stderr" 'groom: bad-value: .verdict is "close", not one of "keep", "refine"'
}

@test "a gh failure is exit 3: listing, creating, editing, or a list gh cannot give as JSON (#3780)" {
  GH_FAIL=list run --separate-stderr "$SCRIPT" read --repo acme/widgets --issue 7
  [ "$status" -eq 3 ]
  [ "$stderr" = "groom-facts.zsh: gh failed reading the comments of acme/widgets#7" ]
  GH_RAW_LIST='<html>' run --separate-stderr "$SCRIPT" read --repo acme/widgets --issue 7
  [ "$status" -eq 3 ]
  [ "$stderr" = "groom-facts.zsh: gh gave an unreadable comment list for acme/widgets#7" ]
  GH_FAIL=post run --separate-stderr "$SCRIPT" write --repo acme/widgets --issue 7 --file "$BLOCK"
  [ "$status" -eq 3 ]
  [ "$stderr" = "groom-facts.zsh: gh failed creating the facts comment on acme/widgets#7" ]
  "$SCRIPT" write --repo acme/widgets --issue 7 --file "$BLOCK"
  block '.type = "enabler" | .rests_on = []'
  GH_FAIL=patch run --separate-stderr "$SCRIPT" write --repo acme/widgets --issue 7 \
    --file "$BATS_TEST_TMPDIR/block.json"
  [ "$status" -eq 3 ]
  [ "$stderr" = "groom-facts.zsh: gh failed editing the facts comment 100 on acme/widgets#7" ]
}

@test "the issue body and labels are never touched: every gh call is a comment list, create, edit or delete (#3780)" {
  "$SCRIPT" write --repo acme/widgets --issue 7 --file "$BLOCK"
  block '.verdict = "refine" | .missing = ["A size"]'
  "$SCRIPT" write --repo acme/widgets --issue 7 --file "$BATS_TEST_TMPDIR/block.json"
  "$SCRIPT" read --repo acme/widgets --issue 7
  run "$SCRIPT" validate --file "$BLOCK"
  [ "$(calls | wc -l | tr -d ' ')" -eq 5 ]
  [ -z "$(calls | grep -v -e "^$LIST\$" -e '^api -X POST repos/acme/widgets/issues/7/comments --input -$' \
    -e '^api -X PATCH repos/acme/widgets/issues/comments/100 --input -$')" ]
  lacks "$(calls)" 'label'
  lacks "$(calls)" 'issue edit'
}

# --- validation, one test per rule -------------------------------------------------

@test "validate: the fixture block is valid, exit 0, nothing printed (#3780)" {
  run --separate-stderr "$SCRIPT" validate --file "$BLOCK"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  [ -z "$stderr" ]
}

@test "rule schema: a block whose schema is not groom/v1, or no JSON object, is exit 4 (#3780)" {
  block '.schema = "groom/v2"'
  run --separate-stderr "$SCRIPT" validate --file "$BATS_TEST_TMPDIR/block.json"
  [ "$status" -eq 4 ]
  [ "$stderr" = 'groom: schema: schema is "groom/v2", not "groom/v1"' ]
  echo '["groom/v1"]' > "$BATS_TEST_TMPDIR/block.json"
  run --separate-stderr "$SCRIPT" validate --file "$BATS_TEST_TMPDIR/block.json"
  [ "$status" -eq 4 ]
  [ "$stderr" = 'groom: schema: the block is not one JSON object' ]
}

@test "rule missing-field: each missing field is one line, nested ones by path (#3780)" {
  block 'del(.judged) | del(.estimate.touches.plugins)'
  run --separate-stderr "$SCRIPT" validate --file "$BATS_TEST_TMPDIR/block.json"
  [ "$status" -eq 4 ]
  [ "$stderr" = "$(printf '%s\n' 'groom: missing-field: .judged' 'groom: missing-field: .estimate.touches.plugins')" ]
}

@test "rule bad-value: a value outside its set, a refine with nothing missing, rests_on on a non-feature (#3780)" {
  block '.estimate.size = "XXL"'
  run --separate-stderr "$SCRIPT" validate --file "$BATS_TEST_TMPDIR/block.json"
  [ "$status" -eq 4 ]
  [ "$stderr" = 'groom: bad-value: .estimate.size is "XXL", not one of "S", "M", "L", "XL"' ]
  block '.verdict = "refine"'
  run --separate-stderr "$SCRIPT" validate --file "$BATS_TEST_TMPDIR/block.json"
  [ "$stderr" = 'groom: bad-value: .missing must name what a refine lacks' ]
  block '.missing = ["A size"]'
  run --separate-stderr "$SCRIPT" validate --file "$BATS_TEST_TMPDIR/block.json"
  [ "$stderr" = 'groom: bad-value: .missing must be empty when the verdict is keep' ]
  block '.type = "bug"'
  run --separate-stderr "$SCRIPT" validate --file "$BATS_TEST_TMPDIR/block.json"
  [ "$stderr" = 'groom: bad-value: .rests_on must be empty unless the type is feature' ]
  block '.type = "chore" | .rests_on = []'
  run --separate-stderr "$SCRIPT" validate --file "$BATS_TEST_TMPDIR/block.json"
  [ "$stderr" = 'groom: bad-value: .type is "chore", not one of "feature", "enabler", "bug", "idea", null' ]
  block '.type = null | .rests_on = [] | .evidence = [""] | .judged.extra = 1'
  run --separate-stderr "$SCRIPT" validate --file "$BATS_TEST_TMPDIR/block.json"
  [ "$status" -eq 4 ]
  [ "$stderr" = "$(printf '%s\n' 'groom: bad-value: .evidence[0] must be a non-empty string' \
    'groom: bad-value: .judged.extra is not a groom/v1 field')" ]
}

@test "rule bad-id-shape: a charter id, a repo, a plugin, a time or a charter digest of the wrong shape (#3780)" {
  block '.rests_on = ["S-3", "scope-4", "S-0"] | .estimate.touches = {repo: "widgets", plugins: ["Orders"]}'
  jq '.judged.at = "2026-12-20" | .judged.charter_version = "v7"' "$BATS_TEST_TMPDIR/block.json" \
    > "$BATS_TEST_TMPDIR/b2"
  mv "$BATS_TEST_TMPDIR/b2" "$BATS_TEST_TMPDIR/block.json"
  run --separate-stderr "$SCRIPT" validate --file "$BATS_TEST_TMPDIR/block.json"
  [ "$status" -eq 4 ]
  [ "$stderr" = "$(printf '%s\n' \
    'groom: bad-id-shape: .rests_on[1] is "scope-4", not a charter scope id S-<n>' \
    'groom: bad-id-shape: .rests_on[2] is "S-0", not a charter scope id S-<n>' \
    'groom: bad-id-shape: .estimate.touches.repo is "widgets", not owner/name' \
    'groom: bad-id-shape: .estimate.touches.plugins[0] is "Orders", not a plugin name' \
    'groom: bad-id-shape: .judged.at is "2026-12-20", not a UTC time YYYY-MM-DDTHH:MM:SSZ' \
    'groom: bad-id-shape: .judged.charter_version is "v7", not a charter prose digest (64 hex)')" ]
}

@test "write: an invalid block is exit 4, its violations on stderr, and no gh call is made (#3780)" {
  block '.schema = "groom/v0" | del(.missing)'
  run --separate-stderr "$SCRIPT" write --repo acme/widgets --issue 7 --file "$BATS_TEST_TMPDIR/block.json"
  [ "$status" -eq 4 ]
  [ -z "$output" ]
  [ "$stderr" = "$(printf '%s\n' 'groom: schema: schema is "groom/v0", not "groom/v1"' \
    'groom: missing-field: .missing')" ]
  [ -z "$(calls)" ]
  [ "$(cat "$GH_DIR/comments.json")" = '[]' ]
}

# --- usage ---------------------------------------------------------------------------

@test "usage errors are exit 2 and make no gh call (#3780)" {
  local args
  for args in '' 'groom' 'read' 'read --repo acme/widgets' 'read --repo widgets --issue 7' \
    'read --repo acme/widgets --issue 0' 'read --repo acme/widgets --issue 7 --file x' \
    'write --repo acme/widgets --issue 7' 'validate' 'validate --file' "validate --repo acme/widgets --file $BLOCK" \
    'validate --file /nonexistent/block.json' 'read --repo acme/widgets --issue 7 --bogus'; do
    run --separate-stderr "$SCRIPT" $args
    [ "$status" -eq 2 ]
  done
  [ -z "$(calls)" ]
}

@test "-h and --help print the usage on stdout and exit 0 (#3780)" {
  local flag
  for flag in -h --help; do
    run --separate-stderr "$SCRIPT" "$flag"
    [ "$status" -eq 0 ]
    [ "$(printf '%s\n' "$output" | sed -n 1p)" = "usage: groom-facts.zsh read --repo <owner/name> --issue <N>" ]
    [ -z "$stderr" ]
  done
}
