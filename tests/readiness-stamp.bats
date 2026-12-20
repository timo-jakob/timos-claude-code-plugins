#!/usr/bin/env bats
#
# Behavioral tests for readiness-stamp.zsh (#2954, epic #2953): the readiness
# key, the hit/miss decision of `check`, and the in-place `write`.
#
# The script resolves gate_version from its OWN plugin, so each test copies it
# with the files it hashes and calls (story-readiness.md, size-check.zsh,
# size-preflight.zsh, read-sub-issues.zsh, and scripts/reference-docs/ for the
# target-architecture lookup) into a scratch plugin tree; changing the copied
# agent file is how a test moves gate_version. gh is stubbed via the
# GH_BIN seam: a GraphQL call with `-F number=N` is read-sub-issues.zsh's tree
# read and serves tree-N.json, one with `-F num=N` is a comment page and serves
# page-N.json, and any other GraphQL call is the batched issue read and serves
# batch.json, which mk_batch assembles from the issue fixtures. REST writes are
# logged to calls.log and answered with a fixed comment id.

load assertions

setup() {
  unset GIT_DIR GIT_WORK_TREE GIT_COMMON_DIR GIT_INDEX_FILE
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"

  PLUG="$BATS_TEST_TMPDIR/plug/development"
  mkdir -p "$PLUG/agents" "$PLUG/skills/resolve-issue/scripts" "$PLUG/skills/refine-issue/scripts"
  cp "$REPO_ROOT/development/agents/story-readiness.md" "$PLUG/agents/"
  cp "$REPO_ROOT/development/skills/refine-issue/scripts/size-check.zsh" "$PLUG/skills/refine-issue/scripts/"
  for f in readiness-stamp.zsh size-preflight.zsh read-sub-issues.zsh; do
    cp "$REPO_ROOT/development/skills/resolve-issue/scripts/$f" "$PLUG/skills/resolve-issue/scripts/"
  done
  mkdir -p "$PLUG/scripts"
  cp -R "$REPO_ROOT/development/scripts/reference-docs" "$PLUG/scripts/"
  cp -R "$REPO_ROOT/development/scripts/protection" "$PLUG/scripts/"
  S="$PLUG/skills/resolve-issue/scripts/readiness-stamp.zsh"

  # The repo the script runs in: one local plugin, so size-check judges paths.
  WORK="$BATS_TEST_TMPDIR/work"
  mkdir -p "$WORK/.claude-plugin"
  printf '%s\n' '{"plugins":[{"name":"development","source":"./development"}]}' \
    > "$WORK/.claude-plugin/marketplace.json"

  FIX="$BATS_TEST_TMPDIR/fix"
  mkdir -p "$FIX/issues"

  STUB="$BATS_TEST_TMPDIR/gh-stub.sh"
  cat > "$STUB" <<'EOF'
#!/usr/bin/env bash
[ -n "${GH_FAIL:-}" ] && exit 1
if [ "$1" = api ] && [ "$2" = graphql ]; then
  prev="" num="" page=""
  for a in "$@"; do
    if [ "$prev" = "-F" ]; then
      case "$a" in number=*) num="${a#number=}" ;; num=*) page="${a#num=}" ;; esac
    fi
    prev="$a"
  done
  if [ -n "$num" ]; then cat "$FIX/tree-$num.json"
  elif [ -n "$page" ]; then cat "$FIX/page-$page.json"
  else echo batch >> "$FIX/calls.log"; cat "$FIX/batch.json"; fi
  exit 0
fi
echo "$*" >> "$FIX/calls.log"
cat > "$FIX/last-body.json"
case "$*" in *"-X POST"*) echo '{"id":999}' ;; esac
exit 0
EOF
  chmod +x "$STUB"
}

run_s() { run env GH_BIN="$STUB" FIX="$FIX" bash -c 'cd "$1" && shift && zsh "$@"' _ "$WORK" "$S" "$@"; }

gate_now() { cat "$PLUG/agents/story-readiness.md" "$PLUG/skills/refine-issue/scripts/size-check.zsh" | shasum -a 256 | awk '{print $1}'; }

# mk_issue <num> <title> <body> <labels-json> <blockedBy-json: [[n,repo]...]> [comments-json]
mk_issue() {
  jq -n --argjson n "$1" --arg t "$2" --arg b "$3" --argjson l "$4" --argjson bb "$5" \
        --argjson c "${6:-[]}" --argjson more "${MORE:-false}" \
    '{number:$n, title:$t, body:$b,
      labels:{nodes:($l|map({name:.}))},
      blockedBy:{nodes:($bb|map({number:.[0], repository:{nameWithOwner:(.[1] // "owner/repo")}}))},
      comments:{pageInfo:{hasNextPage:$more, endCursor:(if $more then "c1" else null end)}, nodes:$c}}' \
    > "$FIX/issues/$1.json"
  mk_batch
}

mk_batch() {
  jq -s '{data:{repository:(map({key:"i\(.number)", value:.}) | from_entries)}}' "$FIX"/issues/*.json \
    > "$FIX/batch.json"
}

# comment <id> <created> <assoc> <typename> <login> <body>
comment() {
  jq -n --argjson id "$1" --arg c "$2" --arg a "$3" --arg ty "$4" --arg lo "$5" --arg b "$6" \
    '{databaseId:$id, createdAt:$c, authorAssociation:$a, author:{__typename:$ty, login:$lo}, body:$b}'
}

# stamp_body <key> <gate> <verdict-json>
stamp_body() {
  printf '<!-- readiness-stamp/v1 key=%s gate=%s at=2026-10-31T00:00:00Z -->\n<details>\n<summary>readiness verdict</summary>\n\n```json\n%s\n```\n\n</details>' "$1" "$2" "$3"
}

PASS_VERDICT='{"issue":7,"verdict":"READY","risk":"elevated","size":{"verdict":"pass","triggers":[],"files":1,"plugins":1,"inventory":["development/skills/does-not-exist/new.zsh"]}}'

key_of() { run_s key --repo owner/repo --issue "$1"; [ "$status" -eq 0 ]; KEY="$output"; }

# Gives issue 7 one stamp comment: <assoc> <typename> <login> <verdict> [key] [gate]
stamped() {
  mk_issue 7 "Add the stamp" "Body line" '["enhancement"]' '[[3]]'
  key_of 7
  local body
  body="$(stamp_body "${5:-$KEY}" "${6:-$(gate_now)}" "$4")"
  mk_issue 7 "Add the stamp" "Body line" '["enhancement"]' '[[3]]' \
    "[$(comment 501 2026-10-30T00:00:00Z "$1" "$2" "$3" "$body")]"
}

check7() { run_s check --repo owner/repo --issue 7; [ "$status" -eq 0 ]; }
miss_reason() { echo "$output" | jq -r '.misses[0].reason // "HIT"'; }

# ---- the key ----------------------------------------------------------------

@test "key: stable under CRLF, trailing whitespace and trailing blank lines" {
  mk_issue 7 "Title" $'line one\nline two' '["enhancement"]' '[]'
  key_of 7; base="$KEY"
  mk_issue 7 "Title  " $'line one  \r\nline two\t\n\n\n' '["enhancement"]' '[]'
  key_of 7
  [ "$KEY" = "$base" ]
  [ "${#KEY}" -eq 64 ]
}

@test "key: changes on a title, body, blockedBy edge or relevant label change" {
  mk_issue 7 "Title" "Body" '["enhancement"]' '[[3]]'; key_of 7; base="$KEY"
  mk_issue 7 "Title 2" "Body" '["enhancement"]' '[[3]]'; key_of 7; [ "$KEY" != "$base" ]
  mk_issue 7 "Title" "Body 2" '["enhancement"]' '[[3]]'; key_of 7; [ "$KEY" != "$base" ]
  mk_issue 7 "Title" "Body" '["enhancement"]' '[[3],[4]]'; key_of 7; [ "$KEY" != "$base" ]
  mk_issue 7 "Title" "Body" '["enhancement","epic"]' '[[3]]'; key_of 7; [ "$KEY" != "$base" ]
}

@test "key: blockedBy and label order do not matter, a foreign blocker is repo-qualified" {
  mk_issue 7 "T" "B" '["a","b"]' '[[3],[4]]'; key_of 7; base="$KEY"
  mk_issue 7 "T" "B" '["b","a"]' '[[4],[3]]'; key_of 7; [ "$KEY" = "$base" ]
  mk_issue 7 "T" "B" '["a","b"]' '[[3],[4,"other/repo"]]'; key_of 7; [ "$KEY" != "$base" ]
}

@test "key: needs-refinement and blocked labels are not inputs" {
  mk_issue 7 "T" "B" '["enhancement"]' '[]'; key_of 7; base="$KEY"
  mk_issue 7 "T" "B" '["enhancement","needs-refinement","blocked"]' '[]'; key_of 7
  [ "$KEY" = "$base" ]
}

@test "key: equals sha256 of the documented key-sorted document" {
  mk_issue 7 "T" "B" '["enhancement","blocked"]' '[[3],[4,"other/repo"]]'
  key_of 7
  [ "$KEY" = "$(jq -cnS --arg g "$(gate_now)" '{gate_version:$g,title:"T",body:"B",blocked_by:[3,"other/repo#4"],labels:["enhancement"],target_architecture:null}' | shasum -a 256 | awk '{print $1}')" ]
}

@test "key: a gate_version change (the agent file) changes the key" {
  mk_issue 7 "T" "B" '[]' '[]'; key_of 7; base="$KEY"
  echo "one more rule" >> "$PLUG/agents/story-readiness.md"
  key_of 7
  [ "$KEY" != "$base" ]
}

@test "key: a size-check.zsh change changes the gate_version check reports" {
  mk_issue 7 "T" "B" '[]' '[]'
  run_s check --repo owner/repo --issue 7; g1="$(echo "$output" | jq -r .gate_version)"
  [ "$g1" = "$(gate_now)" ]
  echo "# comment" >> "$PLUG/skills/refine-issue/scripts/size-check.zsh"
  run_s check --repo owner/repo --issue 7; g2="$(echo "$output" | jq -r .gate_version)"
  [ "$g2" != "$g1" ]
}

# ---- the target architecture (#3415) ---------------------------------------

# ta_write <root> [clauses-json] — a target architecture under <root> holding
# TA-1 (a statement), TA-3 (active, ref docs/api-styleguide.md) and TA-2
# (retired, ref docs/old.md), plus the two cited pages.
TA_CLAUSES='[{"id":"TA-1","status":"active","statement":"Services talk gRPC inside."},
  {"id":"TA-2","status":"retired","ref":{"path":"docs/old.md"}},
  {"id":"TA-3","status":"active","ref":{"path":"docs/api-styleguide.md"}}]'
ta_write() {
  mkdir -p "$1/docs/architecture"
  printf '%s\n' '# Target architecture' '<!-- target-architecture:prose:start -->' 'Prose.' \
    '<!-- target-architecture:prose:end -->' '' '<details>' '<summary>target-architecture/v1</summary>' '' \
    '```json' "$(jq -c --argjson c "${2:-$TA_CLAUSES}" '{schema:"target-architecture/v1",clauses:$c,changes:[]}' <<<'null')" \
    '```' '' '</details>' > "$1/docs/architecture/target-architecture.md"
  printf 'Use REST outside.\n' > "$1/docs/api-styleguide.md"
  printf 'An old page.\n' > "$1/docs/old.md"
}

# key_doc <target_architecture-json> — the key of issue 7 ("T", "B", no labels or edges)
key_doc() {
  jq -cnS --arg g "$(gate_now)" --argjson ta "$1" \
    '{gate_version:$g,title:"T",body:"B",blocked_by:[],labels:[],target_architecture:$ta}' \
    | shasum -a 256 | awk '{print $1}'
}
fsha() { shasum -a 256 < "$1" | awk '{print $1}'; }

# stamp7 <key> — issue 7 ("T", "B") with one trusted stamp under <key>
stamp7() {
  mk_issue 7 "T" "B" '[]' '[]' \
    "[$(comment 501 2026-10-30T00:00:00Z OWNER User timo "$(stamp_body "$1" "$(gate_now)" "$PASS_VERDICT")")]"
}

@test "target architecture: key equals the documented manifest digest, entry first then sorted active refs" {
  ta_write "$WORK"
  mk_issue 7 "T" "B" '[]' '[]'
  key_of 7
  manifest="$(fsha "$WORK/docs/architecture/target-architecture.md")  docs/architecture/target-architecture.md
$(fsha "$WORK/docs/api-styleguide.md")  docs/api-styleguide.md"
  fp="$(printf '%s\n' "$manifest" | shasum -a 256 | awk '{print $1}')"
  [ "$KEY" = "$(key_doc "\"$fp\"")" ]
}

@test "target architecture: unchanged is a hit, one changed byte is key_changed" {
  ta_write "$WORK"
  mk_issue 7 "T" "B" '[]' '[]'; key_of 7; stamp7 "$KEY"
  check7; [ "$(miss_reason)" = HIT ]
  printf 'x' >> "$WORK/docs/architecture/target-architecture.md"
  check7; [ "$(miss_reason)" = key_changed ]
}

@test "target architecture: an active clause's ref page moves the key, a retired clause's does not" {
  ta_write "$WORK"
  mk_issue 7 "T" "B" '[]' '[]'; key_of 7; stamp7 "$KEY"
  printf 'changed\n' >> "$WORK/docs/old.md"
  check7; [ "$(miss_reason)" = HIT ]
  printf 'changed\n' >> "$WORK/docs/api-styleguide.md"
  check7; [ "$(miss_reason)" = key_changed ]
}

@test "target architecture: none (lookup exit 3) keys as null; adding one misses every stamp" {
  mk_issue 7 "T" "B" '[]' '[]'; key_of 7
  [ "$KEY" = "$(key_doc null)" ]
  stamp7 "$KEY"
  check7; [ "$(miss_reason)" = HIT ]
  ta_write "$WORK"
  check7; [ "$(miss_reason)" = key_changed ]
}

@test "target architecture: a stamp under the old five-input key misses once as key_changed" {
  old="$(jq -cnS --arg g "$(gate_now)" '{gate_version:$g,title:"T",body:"B",blocked_by:[],labels:[]}' | shasum -a 256 | awk '{print $1}')"
  stamp7 "$old"
  check7; [ "$(miss_reason)" = key_changed ]
}

@test "target architecture: own and linked copies of the same bytes key alike; a pin bump that leaves them alone moves nothing" {
  ta_write "$WORK"
  mk_issue 7 "T" "B" '[]' '[]'; key_of 7; own="$KEY"
  g() { git -c user.name=t -c user.email=t@example.com -c protocol.file.allow=always -c commit.gpgsign=false "$@"; }
  DOCS="$BATS_TEST_TMPDIR/docs-repo"
  mkdir -p "$DOCS"; ta_write "$DOCS"
  g -C "$DOCS" init -q; g -C "$DOCS" add -A; g -C "$DOCS" commit -qm docs
  rm -rf "$WORK/docs"
  g -C "$WORK" init -q
  g -C "$WORK" submodule add -q "$DOCS" linked-docs
  g -C "$WORK" commit -qm link
  key_of 7
  [ "$KEY" = "$own" ]
  printf 'unrelated\n' > "$DOCS/README.md"; g -C "$DOCS" add -A; g -C "$DOCS" commit -qm more
  g -C "$WORK/linked-docs" pull -q origin HEAD
  g -C "$WORK" add linked-docs; g -C "$WORK" commit -qm bump
  key_of 7
  [ "$KEY" = "$own" ]
}

@test "target architecture: a failed lookup (uninitialised submodule) makes key, check and write exit 3, stdout empty, no gh call" {
  mk_issue 7 "T" "B" '[]' '[]'
  printf '[submodule "linked-docs"]\n\tpath = linked-docs\n\turl = ../docs\n' > "$WORK/.gitmodules"
  mkdir -p "$WORK/linked-docs"
  echo "$PASS_VERDICT" > "$FIX/v.json"
  for args in "key --repo owner/repo --issue 7" "check --repo owner/repo --issue 7" \
              "write --repo owner/repo --issue 7 --verdict-file $FIX/v.json"; do
    run env GH_BIN="$STUB" FIX="$FIX" bash -c 'cd "$1" && zsh "$2" $3 2>"$4"' _ "$WORK" "$S" "$args" "$FIX/err"
    [ "$status" -eq 3 ]
    [ -z "$output" ]
    contains "$(cat "$FIX/err")" "product-doc: submodule not initialised: linked-docs"
    contains "$(cat "$FIX/err")" "the target-architecture lookup of docs/architecture/target-architecture.md failed (exit 4)"
  done
  [ ! -e "$FIX/calls.log" ]
}

@test "target architecture: a submodule checked out off its pin (lookup exit 6) makes key, check and write exit 3, never null" {
  mk_issue 7 "T" "B" '[]' '[]'
  g() { git -c user.name=t -c user.email=t@example.com -c protocol.file.allow=always -c commit.gpgsign=false "$@"; }
  DOCS="$BATS_TEST_TMPDIR/docs-repo"
  mkdir -p "$DOCS"; ta_write "$DOCS"
  g -C "$DOCS" init -q; g -C "$DOCS" add -A; g -C "$DOCS" commit -qm docs
  printf 'more\n' > "$DOCS/README.md"; g -C "$DOCS" add -A; g -C "$DOCS" commit -qm more
  g -C "$WORK" init -q
  g -C "$WORK" submodule add -q "$DOCS" linked-docs
  g -C "$WORK" commit -qm link
  g -C "$WORK/linked-docs" checkout -q HEAD~1
  echo "$PASS_VERDICT" > "$FIX/v.json"
  for args in "key --repo owner/repo --issue 7" "check --repo owner/repo --issue 7" \
              "write --repo owner/repo --issue 7 --verdict-file $FIX/v.json"; do
    run env GH_BIN="$STUB" FIX="$FIX" bash -c 'cd "$1" && zsh "$2" $3 2>"$4"' _ "$WORK" "$S" "$args" "$FIX/err"
    [ "$status" -eq 3 ]
    [ -z "$output" ]
    contains "$(cat "$FIX/err")" "reference-doc: submodule linked-docs is checked out at"
    contains "$(cat "$FIX/err")" "the target-architecture lookup of docs/architecture/target-architecture.md failed (exit 6)"
  done
  [ ! -e "$FIX/calls.log" ]
}

@test "target architecture: a padded end sentinel and an indented fence still read the block, so an active ref page moves the key" {
  ta_write "$WORK"
  ta="$WORK/docs/architecture/target-architecture.md"
  sed -i.bak -e 's/^<!-- target-architecture:prose:end -->$/&  /' -e 's/^```json$/  &/' -e 's/^```$/  &/' "$ta"; rm -f "$ta.bak"
  grep -q '^<!-- target-architecture:prose:end -->  $' "$ta"
  grep -q '^  ```json$' "$ta"
  mk_issue 7 "T" "B" '[]' '[]'; key_of 7; stamp7 "$KEY"
  check7; [ "$(miss_reason)" = HIT ]
  printf 'changed\n' >> "$WORK/docs/api-styleguide.md"
  check7; [ "$(miss_reason)" = key_changed ]
}

@test "target architecture: write --expect-key is skipped_stale when it changed during the gate run" {
  ta_write "$WORK"
  mk_issue 7 "T" "B" '[]' '[]'; key_of 7; before="$KEY"
  printf 'changed\n' >> "$WORK/docs/api-styleguide.md"
  key_of 7; after="$KEY"
  [ "$after" != "$before" ]
  rm -f "$FIX/calls.log"
  echo "$PASS_VERDICT" > "$FIX/v.json"
  run_s write --repo owner/repo --issue 7 --verdict-file "$FIX/v.json" --expect-key "$before"
  [ "$status" -eq 0 ]
  [ "$(echo "$output" | jq -c '[.action, .key, .expected_key]')" = "[\"skipped_stale\",\"$after\",\"$before\"]" ]
  [ "$(grep -cv '^batch$' "$FIX/calls.log")" -eq 0 ]
}

@test "target architecture: an unparseable block keys the entry file alone" {
  ta_write "$WORK"
  sed -i.bak 's/"clauses"/clauses/' "$WORK/docs/architecture/target-architecture.md"; rm -f "$WORK/docs/architecture/target-architecture.md.bak"
  mk_issue 7 "T" "B" '[]' '[]'
  key_of 7
  fp="$(printf '%s  docs/architecture/target-architecture.md\n' "$(fsha "$WORK/docs/architecture/target-architecture.md")" | shasum -a 256 | awk '{print $1}')"
  [ "$KEY" = "$(key_doc "\"$fp\"")" ]
}

@test "target architecture: a missing, absolute or .. ref path is never opened and gives an absent line, exit 0" {
  ta_write "$WORK" '[{"id":"TA-1","status":"active","ref":{"path":"docs/missing.md"}},
    {"id":"TA-2","status":"active","ref":{"path":"/etc/hosts"}},
    {"id":"TA-3","status":"active","ref":{"path":"docs/../docs/api-styleguide.md"}}]'
  mk_issue 7 "T" "B" '[]' '[]'
  key_of 7
  manifest="$(printf '%s  %s\n' "$(fsha "$WORK/docs/architecture/target-architecture.md")" docs/architecture/target-architecture.md \
    absent /etc/hosts absent docs/../docs/api-styleguide.md absent docs/missing.md)"
  fp="$(printf '%s\n' "$manifest" | shasum -a 256 | awk '{print $1}')"
  [ "$KEY" = "$(key_doc "\"$fp\"")" ]
}

# ---- the Feature definition (#3601) -----------------------------------------

# The Defined check and git are stubbed through FEATURE_DEFINED_BIN and GIT_BIN.
# The check prints DEF_SHA as Feature <F>'s sha256 (or exits DEF_RC) and logs
# its --issue to defined.log; git logs each call to git.log and fails the first
# GIT_FAILS of them.
def_stubs() {
  printf '%s\n' '#!/usr/bin/env zsh' \
    'print -r -- "$*" >> "$FIX/defined.log"' \
    'rc="${DEF_RC:-0}"' \
    '(( rc == 0 )) || { print -u2 -r -- "defined stub failed"; exit $rc; }' \
    'print -r -- "{\"defined\":true,\"path\":\"docs/product/features/5/definition.md\",\"sha256\":\"$DEF_SHA\"}"' \
    > "$BATS_TEST_TMPDIR/defined.zsh"
  printf '%s\n' '#!/usr/bin/env bash' \
    'echo "$*" >> "$FIX/git.log"' \
    'n=$(wc -l < "$FIX/git.log")' \
    '[ "$n" -gt "${GIT_FAILS:-0}" ]' > "$BATS_TEST_TMPDIR/git-stub.sh"
  chmod +x "$BATS_TEST_TMPDIR/git-stub.sh"
}
SHA_A="$(printf 'a%.0s' {1..64})"
SHA_B="$(printf 'b%.0s' {1..64})"

# run_d <args…> — run_s with the two stubs and DEF_SHA, DEF_RC, GIT_FAILS passed on
run_d() {
  run env GH_BIN="$STUB" FIX="$FIX" GIT_BIN="$BATS_TEST_TMPDIR/git-stub.sh" \
    FEATURE_DEFINED_BIN="$BATS_TEST_TMPDIR/defined.zsh" DEF_SHA="${DEF_SHA:-$SHA_A}" \
    DEF_RC="${DEF_RC:-0}" GIT_FAILS="${GIT_FAILS:-0}" \
    bash -c 'cd "$1" && shift && zsh "$@"' _ "$WORK" "$S" "$@"
}

# with_parent <num> <parent> <parent-labels-json> [parent-repo] — give an issue
# fixture a native parent, then rebuild the batch
with_parent() {
  jq --argjson p "$2" --argjson l "$3" --arg r "${4:-owner/repo}" \
    '.parent = {number:$p, repository:{nameWithOwner:$r}, labels:{nodes:($l|map({name:.}))}}' \
    "$FIX/issues/$1.json" > "$FIX/p.json" && mv "$FIX/p.json" "$FIX/issues/$1.json"
  mk_batch
}

# def_doc <labels-json> [definition-json] — the key of issue 7 ("T", "B", no
# edges); with no second argument the document has no definition member
def_doc() {
  local base='{gate_version:$g,title:"T",body:"B",blocked_by:[],labels:$l,target_architecture:null}'
  local def='(if $n == 1 then {} else {definition:$d} end)'
  jq -cnS --arg g "$(gate_now)" --argjson l "$1" --argjson n "$#" --argjson d "${2:-null}" "$base + $def" \
    | shasum -a 256 | awk '{print $1}'
}

@test "definition: a feature-story keys its Feature's Defined sha256; a re-defined Feature is key_changed" {
  def_stubs
  mk_issue 7 "T" "B" '[]' '[]'; with_parent 7 5 '["type:feature"]'
  DEF_SHA="$SHA_A" run_d key --repo owner/repo --issue 7
  [ "$status" -eq 0 ]
  [ "$output" = "$(def_doc '[]' "\"$SHA_A\"")" ]
  [ "$(cat "$FIX/defined.log")" = "--repo-dir $WORK --issue 5" ]
  stamp7 "$output"; with_parent 7 5 '["type:feature"]'
  DEF_SHA="$SHA_A" run_d check --repo owner/repo --issue 7
  [ "$status" -eq 0 ]
  [ "$(miss_reason)" = HIT ]
  DEF_SHA="$SHA_B" run_d check --repo owner/repo --issue 7
  [ "$status" -eq 0 ]
  [ "$(miss_reason)" = key_changed ]
  echo "$PASS_VERDICT" > "$FIX/v.json"
  DEF_SHA="$SHA_A" run_d write --repo owner/repo --issue 7 --verdict-file "$FIX/v.json"
  [ "$status" -eq 0 ]
  [ "$(echo "$output" | jq -r .key)" = "$(def_doc '[]' "\"$SHA_A\"")" ]
}

@test "definition: a Feature keys its own definition, and null when it is not Defined" {
  def_stubs
  mk_issue 7 "T" "B" '["type:feature"]' '[]'
  run_d key --repo owner/repo --issue 7
  [ "$status" -eq 0 ]
  [ "$output" = "$(def_doc '["type:feature"]' "\"$SHA_A\"")" ]
  [ "$(cat "$FIX/defined.log")" = "--repo-dir $WORK --issue 7" ]
  DEF_RC=1 run_d key --repo owner/repo --issue 7
  [ "$status" -eq 0 ]
  [ "$output" = "$(def_doc '["type:feature"]' null)" ]
}

@test "definition: an untyped issue, a typed child of a Feature and a foreign parent key six members and fetch nothing" {
  def_stubs
  mk_issue 7 "T" "B" '[]' '[]'
  run_d key --repo owner/repo --issue 7
  [ "$output" = "$(def_doc '[]')" ]
  mk_issue 7 "T" "B" '[]' '[]'; with_parent 7 5 '["enhancement"]'
  run_d key --repo owner/repo --issue 7
  [ "$output" = "$(def_doc '[]')" ]
  for t in type:enabler type:bug type:idea; do
    mk_issue 7 "T" "B" "[\"$t\"]" '[]'; with_parent 7 5 '["type:feature"]'
    run_d key --repo owner/repo --issue 7
    [ "$status" -eq 0 ]
    [ "$output" = "$(def_doc "[\"$t\"]")" ]
  done
  mk_issue 7 "T" "B" '[]' '[]'; with_parent 7 5 '["type:feature"]' other/repo
  run_d key --repo owner/repo --issue 7
  [ "$output" = "$(def_doc '[]')" ]
  [ ! -e "$FIX/git.log" ]
  [ ! -e "$FIX/defined.log" ]
}

@test "definition: one fetch per invocation, a failed fetch is retried once, a second failure is exit 3" {
  def_stubs
  mk_issue 7 "T" "B" '[]' '[]'; with_parent 7 5 '["type:feature"]'
  mk_issue 8 "T" "B" '[]' '[]'; with_parent 8 5 '["type:feature"]'
  local n leaf kid
  leaf='{number:$n,state:"OPEN",body:"",labels:{nodes:[]},subIssuesSummary:{total:0,completed:0},subIssues:{nodes:[]}}'
  for n in 7 8; do
    jq -n --argjson n "$n" "{data:{repository:{issue:$leaf}}}" > "$FIX/tree-$n.json"
  done
  kid='{number:.,state:"OPEN",repository:{nameWithOwner:"owner/repo"}}'
  jq -n --argjson kids "$(jq -cn "[7,8 | $kid]")" \
    '{data:{repository:{issue:{number:5,state:"OPEN",body:"",labels:{nodes:[{name:"type:feature"}]},subIssuesSummary:{total:2,completed:0},subIssues:{nodes:$kids}}}}}' \
    > "$FIX/tree-5.json"
  run_d check --repo owner/repo --epic 5
  [ "$status" -eq 0 ]
  [ "$(echo "$output" | jq -c '[.misses[] | [.issue, .reason]] | sort')" = '[[7,"no_stamp"],[8,"no_stamp"]]' ]
  [ "$(wc -l < "$FIX/defined.log" | tr -d ' ')" = 1 ]
  [ "$(wc -l < "$FIX/git.log" | tr -d ' ')" = 1 ]
  [ "$(cat "$FIX/git.log")" = "-C $WORK fetch --quiet origin" ]
  rm -f "$FIX/git.log"
  GIT_FAILS=1 run_d key --repo owner/repo --issue 7
  [ "$status" -eq 0 ]
  [ "$output" = "$(def_doc '[]' "\"$SHA_A\"")" ]
  [ "$(wc -l < "$FIX/git.log" | tr -d ' ')" = 2 ]
  rm -f "$FIX/git.log"
  GIT_FAILS=2 run_d key --repo owner/repo --issue 7
  [ "$status" -eq 3 ]
  contains "$output" "git fetch origin failed twice"
  run env GH_BIN="$STUB" FIX="$FIX" GIT_BIN="$BATS_TEST_TMPDIR/git-stub.sh" GIT_FAILS=99 \
    FEATURE_DEFINED_BIN="$BATS_TEST_TMPDIR/defined.zsh" \
    bash -c 'cd "$1" && shift && zsh "$@" 2>/dev/null' _ "$WORK" "$S" key --repo owner/repo --issue 7
  [ "$status" -eq 3 ]
  [ -z "$output" ]
}

@test "definition: a Defined check exiting other than 0 or 1 makes key, check and write exit 3 with stdout empty" {
  def_stubs
  mk_issue 7 "T" "B" '[]' '[]'; with_parent 7 5 '["type:feature"]'
  echo "$PASS_VERDICT" > "$FIX/v.json"
  for args in "key --repo owner/repo --issue 7" "check --repo owner/repo --issue 7" \
              "write --repo owner/repo --issue 7 --verdict-file $FIX/v.json"; do
    run env GH_BIN="$STUB" FIX="$FIX" GIT_BIN="$BATS_TEST_TMPDIR/git-stub.sh" DEF_RC=3 \
      FEATURE_DEFINED_BIN="$BATS_TEST_TMPDIR/defined.zsh" \
      bash -c 'cd "$1" && shift && zsh "$@" 2>/dev/null' _ "$WORK" "$S" $args
    [ "$status" -eq 3 ]
    [ -z "$output" ]
  done
  [ ! -e "$FIX/calls.log" ] || ! grep -q -e '-X POST' -e '-X PATCH' "$FIX/calls.log"
}

@test "prose: ARCHITECTURE.md and the script header record the definition member (#3601)" {
  local a
  a="$(tr '\n' ' ' < "$REPO_ROOT/ARCHITECTURE.md" | tr -s ' ')"
  contains "$a" 'A re-defined Feature is therefore a `key_changed` miss, for `resolve-issue` and `refine-issue` alike.'
  grep -qF '# definition is a seventh member, present only for an issue whose story is' "$S"
  grep -qF '#       document has no `definition` member, so its key is the six-member one.' "$S"
}

# ---- the protection assessment (#3275) ---------------------------------------

# protection-requirements.zsh is stubbed through PROTECTION_REQUIREMENTS_BIN: it
# logs each call to prot.log and prints an assessment carrying PROT_SHA, or
# exits PROT_RC.
prot_stub() {
  printf '%s\n' '#!/usr/bin/env zsh' \
    'print -r -- "$*" >> "$FIX/prot.log"' \
    'rc="${PROT_RC:-0}"' \
    '[[ -n "${PROT_OUT:-}" ]] && { print -r -- "$PROT_OUT"; exit 0; }' \
    '(( rc == 0 )) || { print -u2 -r -- "prot stub failed"; exit $rc; }' \
    'print -r -- "{\"assessment\":{\"path\":\"docs/product/protection-needs.md\",\"prose_sha256\":\"$PROT_SHA\",\"scheme_version\":null},\"classes\":[]}"' \
    > "$BATS_TEST_TMPDIR/prot.zsh"
}

# run_p <args…> — run_d with the protection stub, PROT_SHA and PROT_RC passed on
run_p() {
  run env GH_BIN="$STUB" FIX="$FIX" GIT_BIN="$BATS_TEST_TMPDIR/git-stub.sh" \
    FEATURE_DEFINED_BIN="$BATS_TEST_TMPDIR/defined.zsh" DEF_SHA="${DEF_SHA:-$SHA_A}" DEF_RC=0 GIT_FAILS=0 \
    PROTECTION_REQUIREMENTS_BIN="$BATS_TEST_TMPDIR/prot.zsh" PROT_SHA="${PROT_SHA:-$SHA_A}" PROT_RC="${PROT_RC:-0}" \
    bash -c 'cd "$1" && shift && zsh "$@"' _ "$WORK" "$S" "$@"
}

# prot_doc <protection-json> — the key of issue 7 ("T", "B", no edges, no labels)
# under Feature 5 with definition SHA_A and the given protection member
prot_doc() {
  jq -cnS --arg g "$(gate_now)" --arg d "$SHA_A" --argjson p "$1" \
    '{gate_version:$g,title:"T",body:"B",blocked_by:[],labels:[],target_architecture:null,definition:$d,protection:$p}' \
    | shasum -a 256 | awk '{print $1}'
}

@test "protection: a story of a Feature keys the current assessment, and a re-assessment is key_changed" {
  def_stubs; prot_stub
  mk_issue 7 "T" "B" '[]' '[]'; with_parent 7 5 '["type:feature"]'
  PROT_SHA="$SHA_A" run_p key --repo owner/repo --issue 7
  [ "$status" -eq 0 ]
  local a
  a="$(jq -cn --arg s "$SHA_A" '{path:"docs/product/protection-needs.md",prose_sha256:$s,scheme_version:null}')"
  [ "$output" = "$(prot_doc "$a")" ]
  [ "$(cat "$FIX/prot.log")" = "--repo $WORK" ]
  stamp7 "$output"; with_parent 7 5 '["type:feature"]'
  PROT_SHA="$SHA_A" run_p check --repo owner/repo --issue 7
  [ "$status" -eq 0 ]
  [ "$(miss_reason)" = HIT ]
  PROT_SHA="$SHA_B" run_p check --repo owner/repo --issue 7
  [ "$status" -eq 0 ]
  [ "$(miss_reason)" = key_changed ]
}

@test "protection: no scheme leaves the member out; a missing, stale or invalid assessment is named" {
  def_stubs; prot_stub
  mk_issue 7 "T" "B" '[]' '[]'; with_parent 7 5 '["type:feature"]'
  PROT_RC=3 run_p key --repo owner/repo --issue 7
  [ "$status" -eq 0 ]
  [ "$output" = "$(def_doc '[]' "\"$SHA_A\"")" ]
  PROT_RC=5 run_p key --repo owner/repo --issue 7
  [ "$output" = "$(prot_doc '"missing"')" ]
  PROT_RC=6 run_p key --repo owner/repo --issue 7
  [ "$output" = "$(prot_doc '"stale"')" ]
  PROT_RC=7 run_p key --repo owner/repo --issue 7
  [ "$output" = "$(prot_doc '"invalid"')" ]
}

@test "protection: an issue with no Feature never runs the assessment, and an epic runs it once" {
  def_stubs; prot_stub
  mk_issue 7 "T" "B" '[]' '[]'
  run_p key --repo owner/repo --issue 7
  [ "$status" -eq 0 ]
  [ "$output" = "$(def_doc '[]')" ]
  [ ! -e "$FIX/prot.log" ]
  mk_issue 7 "T" "B" '[]' '[]'; with_parent 7 5 '["type:feature"]'
  mk_issue 8 "T" "B" '[]' '[]'; with_parent 8 5 '["type:feature"]'
  local n leaf kid
  leaf='{number:$n,state:"OPEN",body:"",labels:{nodes:[]},subIssuesSummary:{total:0,completed:0},subIssues:{nodes:[]}}'
  for n in 7 8; do
    jq -n --argjson n "$n" "{data:{repository:{issue:$leaf}}}" > "$FIX/tree-$n.json"
  done
  kid='{number:.,state:"OPEN",repository:{nameWithOwner:"owner/repo"}}'
  jq -n --argjson kids "$(jq -cn "[7,8 | $kid]")" \
    '{data:{repository:{issue:{number:5,state:"OPEN",body:"",labels:{nodes:[{name:"type:feature"}]},subIssuesSummary:{total:2,completed:0},subIssues:{nodes:$kids}}}}}' \
    > "$FIX/tree-5.json"
  run_p check --repo owner/repo --epic 5
  [ "$status" -eq 0 ]
  [ "$(wc -l < "$FIX/prot.log" | tr -d ' ')" = 1 ]
}

@test "protection: an exit other than 0, 3, 5, 6 or 7 makes key, check and write exit 3 with stdout empty" {
  def_stubs; prot_stub
  mk_issue 7 "T" "B" '[]' '[]'; with_parent 7 5 '["type:feature"]'
  echo "$PASS_VERDICT" > "$FIX/v.json"
  local rc args
  for rc in 1 2 4; do
    for args in "key --repo owner/repo --issue 7" "check --repo owner/repo --issue 7" \
                "write --repo owner/repo --issue 7 --verdict-file $FIX/v.json"; do
      run env GH_BIN="$STUB" FIX="$FIX" GIT_BIN="$BATS_TEST_TMPDIR/git-stub.sh" DEF_SHA="$SHA_A" PROT_RC="$rc" \
        FEATURE_DEFINED_BIN="$BATS_TEST_TMPDIR/defined.zsh" PROTECTION_REQUIREMENTS_BIN="$BATS_TEST_TMPDIR/prot.zsh" \
        bash -c 'cd "$1" && shift && zsh "$@" 2>/dev/null' _ "$WORK" "$S" $args
      [ "$status" -eq 3 ]
      [ -z "$output" ]
    done
  done
  [ ! -e "$FIX/calls.log" ] || ! grep -q -e '-X POST' -e '-X PATCH' "$FIX/calls.log"
}

@test "protection: a missing script, or an exit 0 with no assessment, makes key, check and write exit 3" {
  def_stubs; prot_stub
  mk_issue 7 "T" "B" '[]' '[]'; with_parent 7 5 '["type:feature"]'
  echo "$PASS_VERDICT" > "$FIX/v.json"
  local bin out args
  for bin in "$BATS_TEST_TMPDIR/nope.zsh" "$BATS_TEST_TMPDIR/prot.zsh"; do
    out=""
    [ "$bin" = "$BATS_TEST_TMPDIR/prot.zsh" ] && out='{"classes":[]}'
    for args in "key --repo owner/repo --issue 7" "check --repo owner/repo --issue 7" \
                "write --repo owner/repo --issue 7 --verdict-file $FIX/v.json"; do
      run env GH_BIN="$STUB" FIX="$FIX" GIT_BIN="$BATS_TEST_TMPDIR/git-stub.sh" DEF_SHA="$SHA_A" \
        PROT_OUT="$out" FEATURE_DEFINED_BIN="$BATS_TEST_TMPDIR/defined.zsh" PROTECTION_REQUIREMENTS_BIN="$bin" \
        bash -c 'cd "$1" && shift && zsh "$@" 2>"$FIX/err"' _ "$WORK" "$S" $args
      [ "$status" -eq 3 ]
      [ -z "$output" ]
      if [ -z "$out" ]; then
        grep -qF "the protection requirements script is missing" "$FIX/err"
      else
        grep -qF "protection-requirements.zsh printed no assessment" "$FIX/err"
      fi
    done
  done
  [ ! -e "$FIX/calls.log" ] || ! grep -q -e '-X POST' -e '-X PATCH' "$FIX/calls.log"
}

@test "protection: the real script in a repo with no scheme leaves the key as it was" {
  def_stubs
  mk_issue 7 "T" "B" '[]' '[]'; with_parent 7 5 '["type:feature"]'
  run_d key --repo owner/repo --issue 7
  [ "$status" -eq 0 ]
  [ "$output" = "$(def_doc '[]' "\"$SHA_A\"")" ]
}

@test "prose: ARCHITECTURE.md and the script header record the protection member (#3275)" {
  local a
  a="$(tr '\n' ' ' < "$REPO_ROOT/ARCHITECTURE.md" | tr -s ' ')"
  contains "$a" 'A re-assessment is therefore a `key_changed` miss for every story of a Feature.'
  contains "$a" 'run with `--repo` set to the current directory once per invocation, prints; the string `missing`, `stale` or `invalid` when that script exits 5, 6 or 7.'
  grep -qF '# protection is an eighth member, present only beside `definition` and only' "$S"
  grep -qF '#       --repo set to the current directory once per invocation, prints it. Its' "$S"
  grep -qF '#       the key is the seven-member one. Its exit 5, 6 and 7 make the member' "$S"
  grep -qF '#       the string `missing`, `stale` or `invalid`. Any other exit makes key,' "$S"
}

# ---- check: hits ------------------------------------------------------------

@test "check: a matching trusted stamp is a hit carrying the cached verdict" {
  stamped OWNER User timo "$PASS_VERDICT"
  check7
  [ "$(echo "$output" | jq -c '[.hits[].issue, (.misses|length)]')" = '[7,0]' ]
  [ "$(echo "$output" | jq -r '.hits[0].verdict.risk')" = elevated ]
}

@test "check: a hit never tests whether the inventory's paths exist" {
  stamped MEMBER User timo "$PASS_VERDICT"
  [ ! -e "$WORK/development/skills/does-not-exist/new.zsh" ]
  check7
  [ "$(miss_reason)" = HIT ]
}

@test "check: a cached stop that still stops is a hit" {
  inv="$(jq -nc '[range(21) | "development/f\(.).md"]')"
  v="$(jq -nc --argjson i "$inv" '{verdict:"NEEDS_REFINEMENT",risk:"normal",size:{verdict:"stop",triggers:["files"],files:21,plugins:1,inventory:$i}}')"
  stamped COLLABORATOR User timo "$v"
  check7
  [ "$(miss_reason)" = HIT ]
  [ "$(echo "$output" | jq -r '.hits[0].verdict.verdict')" = NEEDS_REFINEMENT ]
}

@test "check: the owner's Maintenance App is trusted with no association" {
  stamped NONE Bot claude-maintenance-owner "$PASS_VERDICT"
  check7
  [ "$(miss_reason)" = HIT ]
}

@test "check: a stamp on the second comment page is found" {
  mk_issue 7 "Add the stamp" "Body line" '["enhancement"]' '[[3]]'
  key_of 7
  body="$(stamp_body "$KEY" "$(gate_now)" "$PASS_VERDICT")"
  MORE=true mk_issue 7 "Add the stamp" "Body line" '["enhancement"]' '[[3]]' \
    "[$(comment 1 2026-10-01T00:00:00Z NONE User someone "hello")]"
  jq -n --argjson c "$(comment 2 2026-10-02T00:00:00Z OWNER User timo "$body")" \
    '{data:{repository:{issue:{comments:{pageInfo:{hasNextPage:false,endCursor:null},nodes:[$c]}}}}}' \
    > "$FIX/page-7.json"
  check7
  [ "$(miss_reason)" = HIT ]
}

# ---- check: one miss per reason ---------------------------------------------

@test "check: no stamp comment is no_stamp" {
  mk_issue 7 "T" "B" '[]' '[]' "[$(comment 1 2026-10-01T00:00:00Z OWNER User timo "just a comment")]"
  check7
  [ "$(miss_reason)" = no_stamp ]
}

@test "check: a stamp by an untrusted author is untrusted_author" {
  stamped NONE User drive-by "$PASS_VERDICT"
  check7
  [ "$(miss_reason)" = untrusted_author ]
}

@test "check: another owner's Maintenance App and a look-alike user are untrusted" {
  stamped NONE Bot claude-maintenance-someone-else "$PASS_VERDICT"
  check7
  [ "$(miss_reason)" = untrusted_author ]
  stamped NONE User claude-maintenance-owner "$PASS_VERDICT"
  check7
  [ "$(miss_reason)" = untrusted_author ]
}

@test "check: a verdict without size.inventory is malformed" {
  v="$(echo "$PASS_VERDICT" | jq -c 'del(.size.inventory)')"
  stamped OWNER User timo "$v"
  check7
  [ "$(miss_reason)" = malformed ]
}

@test "check: an unparseable verdict is malformed, a broken marker is no stamp" {
  stamped OWNER User timo '{"verdict": READY'
  check7
  [ "$(miss_reason)" = malformed ]
  stamped OWNER User timo "$PASS_VERDICT" "not-a-key"
  check7
  [ "$(miss_reason)" = no_stamp ]
}

@test "check: a stamp from another gate version is gate_changed" {
  stamped OWNER User timo "$PASS_VERDICT" "" "$(printf '0%.0s' $(seq 64))"
  check7
  [ "$(miss_reason)" = gate_changed ]
}

@test "check: a stamp whose key no longer matches is key_changed" {
  stamped OWNER User timo "$PASS_VERDICT" "$(printf 'a%.0s' $(seq 64))"
  check7
  [ "$(miss_reason)" = key_changed ]
}

@test "check: an edited body after stamping is key_changed" {
  stamped OWNER User timo "$PASS_VERDICT"
  jq '.body = "Body line, edited"' "$FIX/issues/7.json" > "$FIX/x" && mv "$FIX/x" "$FIX/issues/7.json"
  mk_batch
  check7
  [ "$(miss_reason)" = key_changed ]
}

@test "check: a size re-check that differs from the cached one is inventory_drift" {
  inv="$(jq -nc '[range(21) | "development/f\(.).md"]')"
  v="$(echo "$PASS_VERDICT" | jq -c --argjson i "$inv" '.size.inventory = $i')"
  stamped OWNER User timo "$v"
  check7
  [ "$(miss_reason)" = inventory_drift ]
}

@test "check: the same size verdict with different triggers is inventory_drift" {
  # a second plugin makes the fresh stop carry `plugin` beside `files`
  printf '%s\n' '{"plugins":[{"name":"development","source":"./development"},{"name":"other","source":"./other"}]}' \
    > "$WORK/.claude-plugin/marketplace.json"
  inv="$(jq -nc '[range(20) | "development/f\(.).md"] + ["other/g.md"]')"
  v="$(jq -nc --argjson i "$inv" '{verdict:"NEEDS_REFINEMENT",risk:"normal",size:{verdict:"stop",triggers:["files"],files:21,plugins:2,inventory:$i}}')"
  stamped OWNER User timo "$v"
  check7
  [ "$(miss_reason)" = inventory_drift ]
}

@test "check: a size re-check that exits 3 is inventory_drift, not an error" {
  v="$(echo "$PASS_VERDICT" | jq -c '.size.inventory = [{"not":"a path"}]')"
  stamped OWNER User timo "$v"
  check7
  [ "$(miss_reason)" = inventory_drift ]
}

@test "check: the newest trusted stamp wins over an older one" {
  mk_issue 7 "Add the stamp" "Body line" '["enhancement"]' '[[3]]'
  key_of 7
  good="$(stamp_body "$KEY" "$(gate_now)" "$PASS_VERDICT")"
  bad="$(stamp_body "$KEY" "$(gate_now)" '{"verdict":"READY"}')"
  mk_issue 7 "Add the stamp" "Body line" '["enhancement"]' '[[3]]' \
    "[$(comment 1 2026-10-01T00:00:00Z OWNER User timo "$bad"),$(comment 2 2026-10-02T00:00:00Z OWNER User timo "$good"),$(comment 3 2026-10-03T00:00:00Z NONE User x "$bad")]"
  check7
  [ "$(miss_reason)" = HIT ]
  mk_issue 7 "Add the stamp" "Body line" '["enhancement"]' '[[3]]' \
    "[$(comment 1 2026-10-01T00:00:00Z OWNER User timo "$good"),$(comment 2 2026-10-02T00:00:00Z OWNER User timo "$bad")]"
  check7
  [ "$(miss_reason)" = malformed ]
}

@test "check --epic: targets the open same-repo leaves, in one batched read" {
  tree() {  # tree <num> <state> <total> <children-json>
    jq -n --argjson n "$1" --arg s "$2" --argjson t "$3" --argjson k "$4" \
      '{data:{repository:{issue:{number:$n,state:$s,body:"",labels:{nodes:[]},
        subIssuesSummary:{total:$t,completed:0},
        subIssues:{nodes:($k|map({number:.[0],state:.[1],repository:{nameWithOwner:(.[2] // "owner/repo")}}))}}}}}' \
      > "$FIX/tree-$1.json"
  }
  tree 10 OPEN 4 '[[11,"OPEN"],[12,"CLOSED"],[13,"OPEN","other/repo"],[14,"OPEN"]]'
  tree 11 OPEN 0 '[]'
  tree 12 CLOSED 0 '[]'
  tree 14 OPEN 1 '[[15,"OPEN"]]'
  tree 15 OPEN 0 '[]'
  mk_issue 11 "T" "B" '[]' '[]'
  mk_issue 15 "T" "B" '[]' '[]'
  run_s check --repo owner/repo --epic 10
  [ "$status" -eq 0 ]
  [ "$(echo "$output" | jq -c '[.misses[] | [.issue, .reason]] | sort')" = '[[11,"no_stamp"],[15,"no_stamp"]]' ]
  [ "$(grep -c '^batch$' "$FIX/calls.log")" -eq 1 ]
}

@test "check --epic: an issue with no sub-issues has no targets and reads nothing" {
  jq -n '{data:{repository:{issue:{number:10,state:"OPEN",body:"",labels:{nodes:[]},
    subIssuesSummary:{total:0,completed:0},subIssues:{nodes:[]}}}}}' > "$FIX/tree-10.json"
  run_s check --repo owner/repo --epic 10
  [ "$status" -eq 0 ]
  [ "$(echo "$output" | jq -c '[.hits, .misses]')" = '[[],[]]' ]
  [ ! -e "$FIX/calls.log" ]
}

# ---- write ------------------------------------------------------------------

@test "write: creates a stamp when none exists, keyed at write time" {
  mk_issue 7 "T" "B" '[]' '[]'
  key_of 7
  echo "$PASS_VERDICT" > "$FIX/v.json"
  run_s write --repo owner/repo --issue 7 --verdict-file "$FIX/v.json"
  [ "$status" -eq 0 ]
  [ "$(echo "$output" | jq -c '[.action, .comment_id, .key]')" = "[\"created\",999,\"$KEY\"]" ]
  contains "$(cat "$FIX/calls.log")" "-X POST repos/owner/repo/issues/7/comments"
  body="$(jq -r .body "$FIX/last-body.json")"
  contains "$body" "<!-- readiness-stamp/v1 key=$KEY gate=$(gate_now) at="
  contains "$body" '"inventory":["development/skills/does-not-exist/new.zsh"]'
}

@test "write: a written stamp is a hit on the next check" {
  mk_issue 7 "T" "B" '[]' '[]'
  echo "$PASS_VERDICT" > "$FIX/v.json"
  run_s write --repo owner/repo --issue 7 --verdict-file "$FIX/v.json"
  [ "$status" -eq 0 ]
  mk_issue 7 "T" "B" '[]' '[]' "[$(comment 999 2026-10-31T00:00:00Z OWNER User timo "$(jq -r .body "$FIX/last-body.json")")]"
  check7
  [ "$(miss_reason)" = HIT ]
}

@test "write: edits the existing trusted stamp in place and creates nothing" {
  stamped OWNER User timo "$PASS_VERDICT" "$(printf 'a%.0s' $(seq 64))"
  echo "$PASS_VERDICT" > "$FIX/v.json"
  run_s write --repo owner/repo --issue 7 --verdict-file "$FIX/v.json"
  [ "$status" -eq 0 ]
  [ "$(echo "$output" | jq -c '[.action, .comment_id]')" = '["edited",501]' ]
  contains "$(cat "$FIX/calls.log")" "-X PATCH repos/owner/repo/issues/comments/501"
  lacks "$(cat "$FIX/calls.log")" "POST"
}

@test "write: leaves one stamp — older trusted stamps are deleted, untrusted ones ignored" {
  mk_issue 7 "T" "B" '[]' '[]'
  b="$(stamp_body "$(printf 'a%.0s' $(seq 64))" "$(gate_now)" "$PASS_VERDICT")"
  mk_issue 7 "T" "B" '[]' '[]' \
    "[$(comment 1 2026-10-01T00:00:00Z OWNER User timo "$b"),$(comment 2 2026-10-02T00:00:00Z MEMBER User m "$b"),$(comment 3 2026-10-03T00:00:00Z NONE User x "$b"),$(comment 4 2026-10-04T00:00:00Z OWNER User timo "quoting:
$b")]"
  echo "$PASS_VERDICT" > "$FIX/v.json"
  run_s write --repo owner/repo --issue 7 --verdict-file "$FIX/v.json"
  [ "$status" -eq 0 ]
  log="$(cat "$FIX/calls.log")"
  contains "$log" "-X PATCH repos/owner/repo/issues/comments/2"
  contains "$log" "-X DELETE repos/owner/repo/issues/comments/1"
  lacks "$log" "comments/3"
  lacks "$log" "comments/4"
  lacks "$log" "POST"
}

@test "write: an untrusted stamp is never edited — a trusted one is created" {
  stamped NONE User drive-by "$PASS_VERDICT"
  echo "$PASS_VERDICT" > "$FIX/v.json"
  run_s write --repo owner/repo --issue 7 --verdict-file "$FIX/v.json"
  [ "$status" -eq 0 ]
  [ "$(echo "$output" | jq -r .action)" = created ]
  lacks "$(cat "$FIX/calls.log")" "501"
}

@test "write --expect-key: a matching key stamps as usual" {
  mk_issue 7 "T" "B" '[]' '[]'
  key_of 7
  echo "$PASS_VERDICT" > "$FIX/v.json"
  run_s write --repo owner/repo --issue 7 --verdict-file "$FIX/v.json" --expect-key "$KEY"
  [ "$status" -eq 0 ]
  [ "$(echo "$output" | jq -c '[.action, .comment_id, .key]')" = "[\"created\",999,\"$KEY\"]" ]
  contains "$(cat "$FIX/calls.log")" "-X POST repos/owner/repo/issues/7/comments"
}

@test "write --expect-key: a changed key writes, edits and deletes nothing" {
  stamped OWNER User timo "$PASS_VERDICT" "$(printf 'a%.0s' $(seq 64))"
  key_of 7; fresh="$KEY"
  stale="$(printf 'b%.0s' $(seq 64))"
  rm -f "$FIX/calls.log"
  echo "$PASS_VERDICT" > "$FIX/v.json"
  run_s write --repo owner/repo --issue 7 --verdict-file "$FIX/v.json" --expect-key "$stale"
  [ "$status" -eq 0 ]
  [ "$(echo "$output" | jq -c '[.action, .key, .expected_key]')" = "[\"skipped_stale\",\"$fresh\",\"$stale\"]" ]
  # the issue read is the only gh call: no POST, PATCH or DELETE
  [ "$(grep -cv '^batch$' "$FIX/calls.log")" -eq 0 ]
}

# ---- exit codes -------------------------------------------------------------

@test "exit 2: usage errors" {
  run_s; [ "$status" -eq 2 ]; contains "$output" "a mode is required"
  run_s frob --repo owner/repo; [ "$status" -eq 2 ]; contains "$output" "unknown mode"
  run_s key --issue 7; [ "$status" -eq 2 ]; contains "$output" "--repo OWNER/NAME is required"
  run_s key --repo owner --issue 7; [ "$status" -eq 2 ]; contains "$output" "must be OWNER/NAME"
  run_s key --repo owner/repo --issue x; [ "$status" -eq 2 ]; contains "$output" "must be numeric"
  run_s key --repo owner/repo --epic 7; [ "$status" -eq 2 ]; contains "$output" "only valid with check"
  run_s check --repo owner/repo; [ "$status" -eq 2 ]; contains "$output" "one of --epic N or --issue N"
  run_s check --repo owner/repo --epic 1 --issue 2; [ "$status" -eq 2 ]; contains "$output" "mutually exclusive"
  run_s check --repo owner/repo --issue; [ "$status" -eq 2 ]; contains "$output" "--issue needs a value"
  run_s write --repo owner/repo --issue 7; [ "$status" -eq 2 ]; contains "$output" "--verdict-file F is required"
  run_s key --repo owner/repo --issue 7 --verdict-file x; [ "$status" -eq 2 ]; contains "$output" "only valid with write"
  run_s check --repo owner/repo --issue 7 --expect-key "$(printf 'a%.0s' $(seq 64))"; [ "$status" -eq 2 ]
  contains "$output" "--expect-key is only valid with write"
  run_s write --repo owner/repo --issue 7 --verdict-file x --expect-key abc; [ "$status" -eq 2 ]
  contains "$output" "--expect-key must be a 64-character lowercase hex key"
}

@test "exit 0: --help prints the usage and reads nothing" {
  run_s --help
  [ "$status" -eq 0 ]
  contains "$output" "usage: readiness-stamp.zsh key --repo R --issue N"
  [ ! -e "$FIX/calls.log" ]
}

@test "exit 2: a verdict file that is not a sized verdict" {
  mk_issue 7 "T" "B" '[]' '[]'
  echo "$PASS_VERDICT" | jq -c 'del(.size.inventory)' > "$FIX/v.json"
  run_s write --repo owner/repo --issue 7 --verdict-file "$FIX/v.json"
  [ "$status" -eq 2 ]
  contains "$output" "size.inventory"
  run_s write --repo owner/repo --issue 7 --verdict-file "$FIX/missing.json"
  [ "$status" -eq 2 ]
  [ ! -e "$FIX/calls.log" ]
}

@test "exit 3: a gh failure, with nothing on stdout" {
  mk_issue 7 "T" "B" '[]' '[]'
  run env GH_BIN="$STUB" FIX="$FIX" GH_FAIL=1 bash -c 'cd "$1" && zsh "$2" check --repo owner/repo --issue 7 2>/dev/null' _ "$WORK" "$S"
  [ "$status" -eq 3 ]
  [ -z "$output" ]
}

@test "exit 3: missing gate files" {
  mk_issue 7 "T" "B" '[]' '[]'
  rm "$PLUG/agents/story-readiness.md"
  run_s key --repo owner/repo --issue 7
  [ "$status" -eq 3 ]
  contains "$output" "gate files not found"
}

@test "exit 3: an issue the batch does not return" {
  mk_issue 7 "T" "B" '[]' '[]'
  run_s check --repo owner/repo --issue 8
  [ "$status" -eq 3 ]
  contains "$output" "issue #8 could not be read"
}

# ---- the contract prose ----------------------------------------------------

@test "prose: story-readiness reports size.inventory, copied from the sized file" {
  local gate="$REPO_ROOT/development/agents/story-readiness.md"
  grep -qF '`size` also holds `inventory`: the exact `files` array you passed to' "$gate"
  grep -qF 'a single concrete path. Copy it from the inventory file you sized; never' "$gate"
  grep -qF 're-derive it. `readiness-stamp.zsh` re-runs the size check on this list to' "$gate"
}

@test "prose: ARCHITECTURE.md states the stamp contract's size and existence rules" {
  local arch="$REPO_ROOT/ARCHITECTURE.md"
  grep -qF '## Readiness stamp contract (`readiness-stamp/v1`)' "$arch"
  grep -qF '<!-- readiness-stamp/v1 key=<sha256> gate=<gate_version> at=<ISO date> -->' "$arch"
  grep -qF 're-check compares results rather than requiring a pass. `check` re-runs' "$arch"
  grep -qF '`inventory_drift` miss. So an unchanged size-stopped story keeps its cached' "$arch"
  grep -qF -- '- **No existence test.** A stamp hit never depends on whether the inventory'"'"'s' "$arch"
  grep -qF 'So the only repo-drift re-check is the size comparison, which makes no' "$arch"
  grep -qF 'or when its author is the repository owner'"'"'s Maintenance App: a GraphQL `Bot`' "$arch"
}

@test "prose: ARCHITECTURE.md names the key's input set and the inputs a hit never re-checks" {
  local arch="$REPO_ROOT/ARCHITECTURE.md"
  grep -qF -- '- **A hit is only as fresh as its key.** A hit returns exactly the verdict a' "$arch"
  grep -qF 'gate produced for the same key and the same `gate_version`. Anything else is a' "$arch"
  grep -qF 'miss. The key covers only its declared input set: the title, the body, the' "$arch"
  grep -qF '`gate_version`. The gate also reads inputs that are deliberately **not** key' "$arch"
  grep -qF 'inputs: the repo code a story references, the state of its linked issues,' "$arch"
  grep -qF '`test-case`, and, for a story under a Feature, the `story-spec/v1` blocks of' "$arch"
  grep -qF 'to any of them moves no key, and a hit never re-checks them.' "$arch"
  grep -qF 'an `AC-<n>` unmapped, delete the stamp comment, or the old stop keeps' "$arch"
  lacks "$(cat "$arch")" 'Never a weaker gate'
  lacks "$(cat "$arch")" 'function of the inventory alone'
}

@test "prose: --expect-key is documented in ARCHITECTURE.md and the script header" {
  local arch="$REPO_ROOT/ARCHITECTURE.md"
  local hdr="$REPO_ROOT/development/skills/resolve-issue/scripts/readiness-stamp.zsh"
  grep -qF '**`--expect-key K` guards against an edit during the gate run.** It is opt-in. The' "$arch"
  grep -qF '`write` still computes the key at write time. When that key differs from `K`,' "$arch"
  grep -qF '`{"issue", "key", "expected_key", "gate_version", "action": "skipped_stale"}`.' "$arch"
  grep -qF '#       --expect-key K is the opt-in race guard: K is the key the caller read' "$hdr"
  grep -qF '#       differs from K, the issue changed while the gate ran, so write creates,' "$hdr"
  grep -qF '#       edits and deletes nothing, exits 0 and prints' "$hdr"
}

@test "exit 0: every stamp problem is a miss, never a nonzero exit" {
  stamped OWNER User timo '{"verdict": READY'
  check7
  [ "$(miss_reason)" = malformed ]
}

@test "prose: ARCHITECTURE.md records the target_architecture input, its fingerprint, null and exit 3 (#3415)" {
  local a
  a="$(awk '/^## Readiness stamp contract/ { on = 1; next } on && /^## / { on = 0 } on' "$REPO_ROOT/ARCHITECTURE.md" | sed -e 's/^ *//' | tr '\n' ' ')"
  contains "$a" '`{gate_version, title, body, blocked_by, labels, target_architecture}`:'
  contains "$a" 'The key document has a sixth input, `target_architecture`: `{gate_version, title, body, blocked_by, labels, target_architecture}`. A changed target architecture is a `key_changed` miss. The marker line, the reason table and its order are unchanged, and `write --expect-key` also catches a target architecture that changes while the gate runs.'
  contains "$a" '`target_architecture` is a content fingerprint: one sha256 over the bytes of the file the lookup resolves for `docs/architecture/target-architecture.md` and the bytes of every file an active clause names in `ref.path`, in sorted path order. Neither the origin (own or linked) nor the pinned commit is part of it, so the same bytes give the same fingerprint wherever the file lives, and a pin bump that touches none of those files invalidates nothing.'
  contains "$a" '`target_architecture` is always present and is `null` when the lookup exits 3, which means the repo has no target architecture. Every stamp written before the input existed misses once as `key_changed` and is gated fresh, in every repo. Adding a target architecture later turns `null` into a digest, so every stamp misses then too.'
  contains "$a" 'When the target-architecture lookup fails in any way other than exit 3 (its exits 1, 2, 4, 5 or 6), `key`, `check` and `write` exit 3 with the lookup'"'"'s stderr repeated and nothing on stdout, and never read the failure as "no target architecture". A caller gates every target fresh on that exit and writes no stamp. The stamp script does not run `validate-target-architecture.zsh`: an invalid file has different bytes from any stamped one, so it misses, and the gate'"'"'s tooling stop is never stamped. The one exception is a retired clause whose `ref` page is deleted: the file is invalid, the key has not moved, and the stamp still hits. The resolve-issue conductor'"'"'s own validator run (*Which document decides*) stops that run.'
  contains "$a" 'its labels minus `needs-refinement` and `blocked`, the repo'"'"'s target architecture (`target_architecture`), and `gate_version`.'
  contains "$a" 'taken over a manifest with one line per file, `<sha256 of its bytes>  <path>`:'
  contains "$a" 'A path that is absolute or has a `..` segment is never opened; it, and a missing or unreadable file, give the line `absent  <path>`. When the entry file'"'"'s JSON block does not parse, the manifest holds the entry file alone. A retired clause'"'"'s `ref` is not read.'
}

@test "prose: the script header names target_architecture, its null case and its exit 3 (#3415)" {
  local hdr="$REPO_ROOT/development/skills/resolve-issue/scripts/readiness-stamp.zsh"
  grep -qF '#         {gate_version, title, body, blocked_by, labels, target_architecture}' "$hdr"
  grep -qF '#       directory. Its exit 3 (no such file) makes target_architecture null.' "$hdr"
  grep -qF '#       key, check and write exit 3 with the lookup'"'"'s stderr repeated and' "$hdr"
  grep -qF '#       nothing on stdout, never read as "no target architecture".' "$hdr"
  grep -qF '#         <sha256 of the file'"'"'s bytes>  <path>' "$hdr"
  grep -qF '#      exited other than 0 or 3. Nothing on stdout.' "$hdr"
}

@test "prose: readiness-cache.md readies submodules before readiness-stamp.zsh check at step 0b and E1b (#3415)" {
  local cache="$REPO_ROOT/development/skills/resolve-issue/reference/readiness-cache.md" sec i c
  for sec in '## Step 0b' '## E1b'; do
    i="$(awk -v h="$sec" 'index($0, h) == 1 { on = 1; next } on && /^## / { on = 0 } on && index($0, "init-submodules.zsh\" --repo-dir .") { print NR; exit }' "$cache")"
    c="$(awk -v h="$sec" 'index($0, h) == 1 { on = 1; next } on && /^## / { on = 0 } on && index($0, "readiness-stamp.zsh\" check") { print NR; exit }' "$cache")"
    [ -n "$i" ] && [ -n "$c" ] && [ "$i" -lt "$c" ] || { echo "$sec: init=$i check=$c" >&2; return 1; }
  done
  grep -qF 'Run `key`, `check` and `write` from the repository root: `check` re-runs the' "$cache"
  grep -qF 'A target architecture that' "$cache"
}
