#!/usr/bin/env bats
#
# file-cross-repo-stories.zsh (#3604): the split of a cross-repo Feature, one
# story per member repo, each a native sub-issue of the Feature, the API-contract
# story filed first, blockedBy edges between the stories, and a partial failure
# reported as exit 5. While the verification record does not say `verified`, a
# Feature whose stories span repos is refused with a pointer to the record.
#
# gh is stubbed through the script's GH_BIN seam. Issue numbers are minted
# #901, #902, … across every repo in call order, and the stub remembers each
# one's repo, so every write is logged with the repo it went to.

bats_require_minimum_version 1.5.0

load assertions

setup() {
  unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GITHUB_ACTIONS
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  S="$REPO_ROOT/development/skills/refine-issue/scripts/file-cross-repo-stories.zsh"
  RECORD="$REPO_ROOT/development/skills/refine-issue/cross-repo-verification.json"
  PLAN="$BATS_TEST_TMPDIR/plan.json"
  export GH_LOG="$BATS_TEST_TMPDIR/gh.log" STUB_DIR="$BATS_TEST_TMPDIR/stub"
  : > "$GH_LOG"
  mkdir -p "$STUB_DIR"
  echo 0 > "$STUB_DIR/created"
  echo '[]' > "$STUB_DIR/subs.json"
  # the Feature o/comp#700 is blocked by the open o/comp#650 and the closed o/comp#640
  printf '%s' '[{"number":650,"state":"open","repository_url":"https://api.github.com/repos/o/comp"},
    {"number":640,"state":"closed","repository_url":"https://api.github.com/repos/o/comp"}]' \
    > "$STUB_DIR/blocked-700.json"
  echo o/comp > "$STUB_DIR/repo-650"
  export VERIFICATION_FILE="$BATS_TEST_TMPDIR/verification.json"
  printf '%s' '{"verified":true,"record":"https://example.invalid/record"}' > "$VERIFICATION_FILE"

  # Fake gh. FAIL_CREATE_AT=k fails the k-th create, FAIL_LINK=k the k-th
  # sub-issue POST, FAIL_EDGE=M every blockedBy POST onto #M, FAIL_EDIT and
  # FAIL_COMMENT the relabel and the trail. STRICT_LABELS=1 makes an edit fail,
  # as gh does, when it removes a label no `label create` made in that repo.
  # CREATE_NO_URL=1 makes a create print no issue URL, FAIL_ID=1 fails the id
  # lookup, FAIL_SUBS_READ=1 the read of the Feature's sub-issues, and
  # FAIL_BLOCKED_READ=M the read of #M's blockers.
  # Reads are served from the state the writes keep, with the caller's own --jq
  # applied.
  export GH_BIN="$BATS_TEST_TMPDIR/gh-stub.sh"
  cat > "$GH_BIN" <<'EOF'
#!/usr/bin/env bash
log() { printf '%s\n' "$*" >> "$GH_LOG"; }
argv() { local want="$1"; shift; local prev=""; for a in "$@"; do [ "$prev" = "$want" ] && { printf '%s' "$a"; return; }; prev="$a"; done; }
case "$1 $2" in
  "label create")
    r="$(argv --repo "$@")"; touch "$STUB_DIR/label-${r//\//_}-$3"
    log "label $3 $r"; exit 0 ;;
  "issue create")
    n=$(( $(cat "$STUB_DIR/created") + 1 )); echo "$n" > "$STUB_DIR/created"
    if [ "${FAIL_CREATE_AT:-0}" = "$n" ]; then echo "gh: HTTP 502" >&2; exit 1; fi
    if [ -n "${CREATE_NO_URL:-}" ]; then echo "created, no link"; exit 0; fi
    num=$((900 + n)); repo="$(argv --repo "$@")"
    printf '%s' "$(argv --title "$@")" > "$STUB_DIR/title-$num"
    printf '%s' "$repo" > "$STUB_DIR/repo-$num"
    cp "$(argv --body-file "$@")" "$STUB_DIR/body-$num.md"
    log "create $repo#$num label=$(argv --label "$@") title=$(argv --title "$@")"
    echo "https://github.com/$repo/issues/$num"; exit 0 ;;
  "issue edit")
    log "edit $*"; [ -z "${FAIL_EDIT:-}" ] || exit 1
    r="$(argv --repo "$@")"; rm_label="$(argv --remove-label "$@")"
    if [ -n "${STRICT_LABELS:-}" ] && [ -n "$rm_label" ] && [ ! -e "$STUB_DIR/label-${r//\//_}-$rm_label" ]; then
      echo "could not remove label: '$rm_label' not found" >&2; exit 1
    fi
    exit 0 ;;
  "issue comment")
    cp "$(argv --body-file "$@")" "$STUB_DIR/trail.md"
    log "comment $3 $(argv --repo "$@")"; [ -z "${FAIL_COMMENT:-}" ] || exit 1; exit 0 ;;
esac
if [ "$1" = api ] && [ "$2" = --paginate ]; then
  path="$3"; q="."; [ "$4" = --jq ] && q="$5"
  case "$path" in
    */sub_issues) [ -z "${FAIL_SUBS_READ:-}" ] || { echo "gh: HTTP 500" >&2; exit 1; }
      f="$STUB_DIR/subs.json" ;;
    */dependencies/blocked_by) m="${path%/dependencies/blocked_by}"; m="${m##*/}"
      [ "${FAIL_BLOCKED_READ:-0}" != "$m" ] || { echo "gh: HTTP 500" >&2; exit 1; }
      f="$STUB_DIR/blocked-$m.json" ;;
    *) echo "unexpected gh read: $*" >&2; exit 99 ;;
  esac
  [ -f "$f" ] || echo '[]' > "$f"
  jq -r "$q" "$f"; exit 0
fi
if [ "$1" = api ] && [ "$2" = -X ]; then
  path="$4"; id="${6#*=}"; k=$(( id - 100000 ))
  case "$path" in
    */sub_issues)
      c=$(( $(cat "$STUB_DIR/links" 2>/dev/null || echo 0) + 1 )); echo "$c" > "$STUB_DIR/links"
      if [ "${FAIL_LINK:-0}" = "$c" ]; then exit 1; fi
      jq --argjson n "$k" --arg t "$(cat "$STUB_DIR/title-$k")" \
        --arg u "https://api.github.com/repos/$(cat "$STUB_DIR/repo-$k")" \
        '. + [{number: $n, title: $t, repository_url: $u}]' \
        "$STUB_DIR/subs.json" > "$STUB_DIR/subs.tmp" && mv "$STUB_DIR/subs.tmp" "$STUB_DIR/subs.json"
      log "link $path $(cat "$STUB_DIR/repo-$k")#$k"; exit 0 ;;
    */dependencies/blocked_by)
      m="${path%/dependencies/blocked_by}"; r="${m#repos/}"; r="${r%/issues/*}"; m="${m##*/}"
      if [ "${FAIL_EDGE:-0}" = "$m" ]; then echo "gh: HTTP 403" >&2; exit 1; fi
      f="$STUB_DIR/blocked-$m.json"; [ -f "$f" ] || echo '[]' > "$f"
      jq --argjson n "$k" --arg u "https://api.github.com/repos/$(cat "$STUB_DIR/repo-$k")" \
        '. + [{number: $n, state: "open", repository_url: $u}]' "$f" > "$f.tmp" && mv "$f.tmp" "$f"
      log "edge $r#$m blockedBy $(cat "$STUB_DIR/repo-$k")#$k"; exit 0 ;;
  esac
fi
if [ "$1" = api ]; then
  [ -z "${FAIL_ID:-}" ] || { echo "gh: HTTP 404" >&2; exit 1; }
  n="${2##*/}"; echo $(( 100000 + n )); exit 0
fi
echo "unexpected gh call: $*" >&2; exit 99
EOF
  chmod +x "$GH_BIN"
  cd "$REPO_ROOT"
}

# A Feature across two member repos: a web story, the API-contract story, and a
# second web story after the first.
three_story_plan() {
  printf '%s' '{"children":[
    {"title":"feat(web): show the invoice list","body":"Web story.","files":["src/invoices.tsx"],"repo":"o/web"},
    {"title":"feat(api): invoice list endpoint","body":"Contract story.","files":["api/invoices.proto"],
     "repo":"o/api","contract":true},
    {"title":"feat(web): filter the invoice list","body":"Second web story.","files":["src/filter.tsx"],
     "repo":"o/web","blocked_by":[0]}]}' > "$PLAN"
}

file_stories() {
  run --separate-stderr zsh "$S" --feature o/comp#700 --plan "$PLAN"
}

@test "the contract story is filed first, then each story in its own repo, in plan order" {
  three_story_plan
  file_stories
  [ "$status" -eq 0 ]
  printf '%s' "$output" | jq -e '.feature == "o/comp#700" and .error == null and .relabelled and .commented
    and ([.filed[] | [.index, .repo, .issue, .contract, .linked]]
         == [[2,"o/api",901,true,true],[1,"o/web",902,false,true],[3,"o/web",903,false,true]])' >/dev/null
  [ "$(grep '^create ' "$GH_LOG" | head -1)" = "create o/api#901 label=needs-refinement title=feat(api): invoice list endpoint" ]
  grep -qx 'create o/web#902 label=needs-refinement title=feat(web): show the invoice list' "$GH_LOG"
  grep -qx 'create o/web#903 label=needs-refinement title=feat(web): filter the invoice list' "$GH_LOG"
  # the needs-refinement label is ensured in each member repo before its first story
  grep -qx 'label needs-refinement o/api' "$GH_LOG"
  grep -qx 'label needs-refinement o/web' "$GH_LOG"
}

@test "every story is attached to the Feature across repos, and points back at it" {
  three_story_plan
  file_stories
  [ "$status" -eq 0 ]
  grep -qx 'link repos/o/comp/issues/700/sub_issues o/api#901' "$GH_LOG"
  grep -qx 'link repos/o/comp/issues/700/sub_issues o/web#902' "$GH_LOG"
  grep -qx 'link repos/o/comp/issues/700/sub_issues o/web#903' "$GH_LOG"
  [ "$(cat "$STUB_DIR/body-902.md")" = "$(printf 'Web story.\n\nSplit from o/comp#700.')" ]
}

@test "edges: every story without a sibling prerequisite waits on the contract story" {
  three_story_plan
  file_stories
  [ "$status" -eq 0 ]
  printf '%s' "$output" | jq -e '[.edges[] | select(.status == "added")] | length == 3' >/dev/null
  grep -qx 'edge o/web#902 blockedBy o/api#901' "$GH_LOG"
  # a story with a sibling prerequisite reaches the contract story through it
  grep -qx 'edge o/web#903 blockedBy o/web#902' "$GH_LOG"
  run -1 grep -qx 'edge o/web#903 blockedBy o/api#901' "$GH_LOG"
  # the Feature's open blocker goes to the contract story only; its closed one to none
  grep -qx 'edge o/api#901 blockedBy o/comp#650' "$GH_LOG"
  [ "$(grep -c 'blockedBy o/comp#650$' "$GH_LOG")" = 1 ]
  run -1 grep -q 'o/comp#640' "$GH_LOG"
}

@test "the Feature is relabelled epic only after every story and edge, then the trail lists them" {
  three_story_plan
  file_stories
  [ "$status" -eq 0 ]
  grep -qx 'edit issue edit 700 --repo o/comp --remove-label needs-refinement --add-label epic' "$GH_LOG"
  # and any needs-split is dropped from it, best-effort
  grep -qx 'edit issue edit 700 --repo o/comp --remove-label needs-split' "$GH_LOG"
  [ "$(grep -n '^edge ' "$GH_LOG" | tail -1 | cut -d: -f1)" -lt "$(grep -n '^edit ' "$GH_LOG" | head -1 | cut -d: -f1)" ]
  grep -qx 'comment 700 o/comp' "$GH_LOG"
  grep -qx -- '- o/api#901 — feat(api): invoice list endpoint (the API-contract story, filed first) (blocked by o/comp#650)' \
    "$STUB_DIR/trail.md"
  grep -qx -- '- o/web#903 — feat(web): filter the invoice list (blocked by o/web#902)' "$STUB_DIR/trail.md"
}

@test "a Feature repo with no needs-refinement label is relabelled epic and exits 0 (#4065)" {
  three_story_plan
  STRICT_LABELS=1 file_stories
  [ "$status" -eq 0 ]
  printf '%s' "$output" | jq -e '.relabelled and .commented and .error == null' >/dev/null
  grep -qx 'edit issue edit 700 --repo o/comp --remove-label needs-refinement --add-label epic' "$GH_LOG"
  # the label is ensured in the Feature's repo before the edit that removes it
  [ "$(grep -nx 'label needs-refinement o/comp' "$GH_LOG" | cut -d: -f1)" -lt \
    "$(grep -n '^edit issue edit 700 ' "$GH_LOG" | head -1 | cut -d: -f1)" ]
}

@test "a Feature repo that is also a member repo ensures needs-refinement once" {
  printf '%s' '{"children":[
    {"title":"a","body":"a","files":["x/a.md"],"repo":"o/comp","contract":true},
    {"title":"b","body":"b","files":["y/b.md"],"repo":"o/web"}]}' > "$PLAN"
  STRICT_LABELS=1 file_stories
  [ "$status" -eq 0 ]
  [ "$(grep -cx 'label needs-refinement o/comp' "$GH_LOG")" = 1 ]
}

@test "a failure partway is exit 5: the stories filed are reported and the Feature is untouched" {
  three_story_plan
  FAIL_CREATE_AT=2 file_stories
  [ "$status" -eq 5 ]
  printf '%s' "$output" | jq -e '([.filed[] | [.repo, .issue]] == [["o/api",901]])
    and .relabelled == false and .commented == false and (.error | test("creating story 1 in o/web failed"))' >/dev/null
  run -1 grep -q '^edit ' "$GH_LOG"
  run -1 grep -q '^comment ' "$GH_LOG"
}

@test "a story filed but not attached is exit 5, reported unlinked" {
  three_story_plan
  FAIL_LINK=2 file_stories
  [ "$status" -eq 5 ]
  printf '%s' "$output" | jq -e '([.filed[] | [.issue, .linked]] == [[901,true],[902,false]])
    and (.error | test("attaching o/web#902 as a sub-issue of o/comp#700 failed"))' >/dev/null
  run -1 grep -q '^edit ' "$GH_LOG"
}

@test "a create that prints no issue URL is exit 5, and nothing after it is written" {
  three_story_plan
  CREATE_NO_URL=1 file_stories
  [ "$status" -eq 5 ]
  printf '%s' "$output" | jq -e '.filed == [] and .relabelled == false and .commented == false
    and (.error | test("creating story 2 in o/api returned no issue URL: created, no link"))' >/dev/null
  run -1 grep -q '^link ' "$GH_LOG"
  run -1 grep -q '^edit ' "$GH_LOG"
}

@test "a failed id lookup is exit 5, and the story it filed is reported unlinked" {
  three_story_plan
  FAIL_ID=1 file_stories
  [ "$status" -eq 5 ]
  printf '%s' "$output" | jq -e '([.filed[] | [.index, .repo, .issue, .linked, .reused]] == [[2,"o/api",901,false,false]])
    and .relabelled == false and (.error | test("resolving the id of o/api#901 failed: gh: HTTP 404"))' >/dev/null
  [ "$(grep -c '^create ' "$GH_LOG")" = 1 ]
  run -1 grep -q '^link ' "$GH_LOG"
  run -1 grep -q '^edit ' "$GH_LOG"
}

@test "a failed read of the Feature's blockers is exit 5 after filing: no edge, the Feature untouched" {
  three_story_plan
  FAIL_BLOCKED_READ=700 file_stories
  [ "$status" -eq 5 ]
  printf '%s' "$output" | jq -e '(.filed | length) == 3 and all(.filed[]; .linked) and .edges == []
    and .relabelled == false and (.error | test("reading the open blockers of o/comp#700 failed"))' >/dev/null
  run -1 grep -q '^edge ' "$GH_LOG"
  run -1 grep -q '^edit ' "$GH_LOG"
  run -1 grep -q '^comment ' "$GH_LOG"
}

@test "an unreadable sub-issue list of the Feature is a runtime error before any write" {
  three_story_plan
  FAIL_SUBS_READ=1 file_stories
  [ "$status" -eq 3 ]
  [ -z "$output" ]
  contains "$stderr" "reading the sub-issues of o/comp#700 failed"
  [ ! -s "$GH_LOG" ]
}

@test "a size check that errors is a runtime error before any write" {
  printf '%s' '{"children":[{"title":"a","body":"a","files":["src/a.ts"],"repo":"o/web"},
    {"title":"b","body":"b","files":[1],"repo":"o/api"}]}' > "$PLAN"
  file_stories
  [ "$status" -eq 3 ]
  [ -z "$output" ]
  contains "$stderr" "the size check errored on child 2 (exit 3)"
  [ ! -s "$GH_LOG" ]
}

@test "an edge that cannot be added is exit 5 naming it, and the Feature is untouched" {
  three_story_plan
  FAIL_EDGE=902 file_stories
  [ "$status" -eq 5 ]
  printf '%s' "$output" | jq -e '(.filed | length) == 3 and .relabelled == false
    and (.error | test("o/web#902 blockedBy o/api#901 \\(failed"))' >/dev/null
  run -1 grep -q '^edit ' "$GH_LOG"
}

@test "a failed relabel and a failed trail are each exit 5" {
  three_story_plan
  FAIL_EDIT=1 file_stories
  [ "$status" -eq 5 ]
  printf '%s' "$output" | jq -e '.relabelled == false and (.error | test("relabelling o/comp#700 failed"))' >/dev/null
  echo 0 > "$STUB_DIR/created"; echo '[]' > "$STUB_DIR/subs.json"; : > "$GH_LOG"; rm -f "$STUB_DIR/links"
  FAIL_COMMENT=1 file_stories
  [ "$status" -eq 5 ]
  printf '%s' "$output" | jq -e '.relabelled == true and .commented == false
    and (.error | test("posting the trail comment on o/comp#700 failed"))' >/dev/null
}

@test "a re-run reuses the attached stories by repo and title and adds only missing edges" {
  three_story_plan
  FAIL_EDGE=903 file_stories
  [ "$status" -eq 5 ]
  : > "$GH_LOG"
  file_stories
  [ "$status" -eq 0 ]
  printf '%s' "$output" | jq -e '[.filed[] | .reused] == [true,true,true]' >/dev/null
  run -1 grep -q '^create ' "$GH_LOG"
  [ "$(grep -c '^edge ' "$GH_LOG")" = 1 ]
  grep -qx 'edge o/web#903 blockedBy o/web#902' "$GH_LOG"
}

@test "reuse is keyed on repo and title: another repo's same title is not reused, and the repo matches in any case" {
  printf '%s' '{"children":[{"title":"a","body":"a","files":["x"],"repo":"o/web"},
    {"title":"b","body":"b","files":["y"],"repo":"o/Api"}]}' > "$PLAN"
  printf '%s' '[{"number":800,"title":"a","repository_url":"https://api.github.com/repos/o/other"},
    {"number":801,"title":"b","repository_url":"https://api.github.com/repos/O/API"}]' > "$STUB_DIR/subs.json"
  file_stories
  [ "$status" -eq 0 ]
  printf '%s' "$output" | jq -e '[.filed[] | [.repo, .issue, .reused]] == [["o/web",901,false],["o/Api",801,true]]' >/dev/null
  [ "$(grep -c '^create ' "$GH_LOG")" = 1 ]
}

@test "an edge writer that fails with no report is exit 5 naming the story, and the Feature is untouched" {
  three_story_plan
  export EDGES_BIN="$BATS_TEST_TMPDIR/edges-stub.sh"
  printf '%s\n' '#!/usr/bin/env zsh' 'print -u2 boom' 'exit 3' > "$EDGES_BIN"
  file_stories
  [ "$status" -eq 5 ]
  printf '%s' "$output" | jq -e '.relabelled == false and (.error | test("the edges of o/api#901 \\(exit 3"))' >/dev/null
  run -1 grep -q '^edit ' "$GH_LOG"
}

@test "unverified: a Feature whose stories span repos is refused with a pointer to the record, nothing written" {
  three_story_plan
  printf '%s' '{"verified":false,"record":"https://example.invalid/record"}' > "$VERIFICATION_FILE"
  file_stories
  [ "$status" -eq 1 ]
  printf '%s' "$output" | jq -e '.filed == [] and .relabelled == false
    and (.error | test("span repos")) and (.error | endswith("see https://example.invalid/record"))' >/dev/null
  [ ! -s "$GH_LOG" ]
}

@test "unverified: stories all in the Feature's own repo are not refused" {
  printf '%s' '{"verified":false,"record":"https://example.invalid/record"}' > "$VERIFICATION_FILE"
  printf '%s' '{"children":[
    {"title":"a","body":"a","files":["x/a.md"],"repo":"o/comp","contract":true},
    {"title":"b","body":"b","files":["x/b.md"],"repo":"O/Comp"}]}' > "$PLAN"
  file_stories
  [ "$status" -eq 0 ]
  grep -qxi 'edge o/comp#902 blockedBy o/comp#901' "$GH_LOG"
}

@test "an unreadable or malformed verification record is a runtime error before any write" {
  three_story_plan
  printf '%s' '{"verified":"yes"}' > "$VERIFICATION_FILE"
  file_stories
  [ "$status" -eq 3 ]
  [ -z "$output" ]
  rm -f "$VERIFICATION_FILE"
  file_stories
  [ "$status" -eq 3 ]
  [ ! -s "$GH_LOG" ]
}

@test "the shipped verification record says verified and points at the result on #3604" {
  run jq -e '.schema == "cross-repo-verification/v1" and .verified == true
    and (.record | startswith("https://github.com/timo-jakob/timos-claude-code-plugins/issues/3604#"))' "$RECORD"
  [ "$status" -eq 0 ]
}

@test "with no contract story, stories with no sibling prerequisite inherit the Feature's open blockers" {
  printf '%s' '{"children":[
    {"title":"a","body":"a","files":["x"],"repo":"o/web"},
    {"title":"b","body":"b","files":["y"],"repo":"o/api","blocked_by":[0,"#77"]}]}' > "$PLAN"
  file_stories
  [ "$status" -eq 0 ]
  grep -qx 'create o/web#901 label=needs-refinement title=a' "$GH_LOG"
  grep -qx 'edge o/web#901 blockedBy o/comp#650' "$GH_LOG"
  grep -qx 'edge o/api#902 blockedBy o/web#901' "$GH_LOG"
  run -1 grep -qx 'edge o/api#902 blockedBy o/comp#650' "$GH_LOG"
}

@test "a story whose blocked_by holds only an issue reference names no sibling: it waits on the contract story" {
  printf '%s' '{"children":[{"title":"a","body":"a","files":["x"],"repo":"o/web","blocked_by":["#77"]},
    {"title":"b","body":"b","files":["y"],"repo":"o/api","contract":true}]}' > "$PLAN"
  file_stories
  [ "$status" -eq 0 ]
  grep -qx 'edge o/web#902 blockedBy o/api#901' "$GH_LOG"
  # a bare #N names an issue in the Feature's repo, not in the story's
  printf '%s' "$output" | jq -e '[.edges[] | select(.issue == 902) | [.ref, .status]] == [["o/comp#77","added"],["o/api#901","added"]]' >/dev/null
}

@test "with no contract story, a story whose blocked_by holds only an issue reference inherits the Feature's open blockers" {
  printf '%s' '{"children":[{"title":"a","body":"a","files":["x"],"repo":"o/web","blocked_by":["#77"]},
    {"title":"b","body":"b","files":["y"],"repo":"o/api"}]}' > "$PLAN"
  file_stories
  [ "$status" -eq 0 ]
  grep -qx 'edge o/web#901 blockedBy o/comp#650' "$GH_LOG"
}

@test "a member-repo child is sized on its file count alone; 21 files stop it with no write" {
  local files k
  files="$(for k in $(seq 1 21); do printf '"src/f%s.ts",' "$k"; done)"
  printf '{"children":[{"title":"a","body":"a","files":["development/a.md","development-go/b.md"],"repo":"o/web"},
    {"title":"b","body":"b","files":[%s"src/g.ts"],"repo":"o/api"}]}' "$files" > "$PLAN"
  file_stories
  [ "$status" -eq 1 ]
  printf '%s' "$output" | jq -e '[.stopped[] | .index] == [2] and .stopped[0].verdict.triggers == ["files"]' >/dev/null
  [ ! -s "$GH_LOG" ]
}

@test "a child in the Feature's own repo is sized against its manifest" {
  printf '%s' '{"children":[{"title":"a","body":"a","files":["development/a.md","development-go/b.md"],"repo":"o/comp"},
    {"title":"b","body":"b","files":["src/x.ts"],"repo":"o/api"}]}' > "$PLAN"
  file_stories
  [ "$status" -eq 1 ]
  printf '%s' "$output" | jq -e '.stopped[0].index == 1 and .stopped[0].verdict.triggers == ["plugin"]' >/dev/null
  [ ! -s "$GH_LOG" ]
}

@test "a sibling cycle or an index outside the plan is refused before any write (exit 1)" {
  printf '%s' '{"children":[{"title":"a","body":"a","files":[],"repo":"o/web","blocked_by":[1]},
    {"title":"b","body":"b","files":[],"repo":"o/api","blocked_by":[0]}]}' > "$PLAN"
  file_stories
  [ "$status" -eq 1 ]
  printf '%s' "$output" | jq -e '.error | test("cycle")' >/dev/null
  # the contract story is filed first, so a sibling it waits on closes a cycle with the contract edge
  printf '%s' '{"children":[{"title":"a","body":"a","files":[],"repo":"o/web"},
    {"title":"b","body":"b","files":[],"repo":"o/api","contract":true,"blocked_by":[0]}]}' > "$PLAN"
  file_stories
  [ "$status" -eq 1 ]
  printf '%s' "$output" | jq -e '.error | test("cycle among the children at indexes 0, 1")' >/dev/null
  printf '%s' '{"children":[{"title":"a","body":"a","files":[],"repo":"o/web","blocked_by":[5]},
    {"title":"b","body":"b","files":[],"repo":"o/api"}]}' > "$PLAN"
  file_stories
  [ "$status" -eq 1 ]
  printf '%s' "$output" | jq -e '.error | test("outside the plan: 5")' >/dev/null
  [ ! -s "$GH_LOG" ]
}

@test "a malformed plan is a runtime error before any write" {
  local bad
  for bad in \
    '{"children":[{"title":"a","body":"a","files":[]},{"title":"b","body":"b","files":[],"repo":"o/api"}]}' \
    '{"children":[{"title":"a","body":"a","files":[],"repo":"web"},{"title":"b","body":"b","files":[],"repo":"o/api"}]}' \
    '{"children":[{"title":"a","body":"a","files":[],"repo":"o/web","contract":true},{"title":"b","body":"b","files":[],"repo":"o/api","contract":true}]}' \
    '{"children":[{"title":"a","body":"a","files":[],"repo":"o/web","contract":"yes"},{"title":"b","body":"b","files":[],"repo":"o/api"}]}' \
    'not json'; do
    printf '%s' "$bad" > "$PLAN"
    file_stories
    [ "$status" -eq 3 ]
    [ -z "$output" ]
  done
  [ ! -s "$GH_LOG" ]
}

@test "a plan of one child built in another repo files that story there, and the Feature becomes an epic (#4066)" {
  printf '%s' '{"children":[{"title":"feat(api): export invoices as CSV","body":"Implements AC-1 and AC-2.","files":["api/export.go"],"repo":"o/api"}]}' > "$PLAN"
  file_stories
  [ "$status" -eq 0 ]
  printf '%s' "$output" | jq -e '.error == null and .relabelled and .commented and ([.filed[] | [.index, .repo, .issue, .contract, .linked, .reused]] == [[1,"o/api",901,false,true,false]])' >/dev/null
  grep -qx 'create o/api#901 label=needs-refinement title=feat(api): export invoices as CSV' "$GH_LOG"
  [ "$(grep -c '^create ' "$GH_LOG")" = 1 ]
  grep -qx 'link repos/o/comp/issues/700/sub_issues o/api#901' "$GH_LOG"
  grep -qx 'edge o/api#901 blockedBy o/comp#650' "$GH_LOG"
  grep -qx 'edit issue edit 700 --repo o/comp --remove-label needs-refinement --add-label epic' "$GH_LOG"
  grep -qx 'comment 700 o/comp' "$GH_LOG"
  grep -qx -- '- o/api#901 — feat(api): export invoices as CSV (blocked by o/comp#650)' "$STUB_DIR/trail.md"
}

@test "the trail of a one-child plan says the work lies in one member repo, never in more than one (#4066)" {
  printf '%s' '{"children":[{"title":"a","body":"a","files":["x"],"repo":"o/api"}]}' > "$PLAN"
  file_stories
  [ "$status" -eq 0 ]
  local t; t="$(cat "$STUB_DIR/trail.md")"
  contains "$t" '**Filed in its member repo** (`/development:refine-issue`, technical stage): this Feature'"'"'s work'
  contains "$t" 'lies entirely in one member repo, so it was filed there as one story, a native sub-issue of this'
  contains "$t" 'The story carries `needs-refinement`; this issue is now an `epic`.'
  run -1 grep -q 'more than one repo' "$STUB_DIR/trail.md"
  run -1 grep -q 'Split across member repos' "$STUB_DIR/trail.md"
  run -1 grep -q 'Each story carries' "$STUB_DIR/trail.md"
  # a plan of two or more keeps the split wording
  three_story_plan
  echo 0 > "$STUB_DIR/created"; echo '[]' > "$STUB_DIR/subs.json"; : > "$GH_LOG"; rm -f "$STUB_DIR/links"
  file_stories
  [ "$status" -eq 0 ]
  grep -qF 'in more than one repo, so it was split into 3 stories, each filed in its own repo as a native' "$STUB_DIR/trail.md"
  grep -qx 'Each story carries `needs-refinement`; this issue is now an `epic`.' "$STUB_DIR/trail.md"
}

@test "a plan of one child built in the Feature's own repo is refused before any write, in any case of the repo (#4066)" {
  local own
  for own in o/comp O/Comp; do
    printf '{"children":[{"title":"a","body":"a","files":["x"],"repo":"%s"}]}' "$own" > "$PLAN"
    file_stories
    [ "$status" -eq 3 ]
    [ -z "$output" ]
    contains "$stderr" "malformed plan: a plan of one child needs that child built in a repo other than the Feature repo"
  done
  [ ! -s "$GH_LOG" ]
}

@test "a plan with no children is refused before any write (#4066)" {
  printf '%s' '{"children":[]}' > "$PLAN"
  file_stories
  [ "$status" -eq 3 ]
  [ -z "$output" ]
  contains "$stderr" "malformed plan: a plan needs at least one child"
  [ ! -s "$GH_LOG" ]
}

@test "the refiner, the technical stage and the how-to state the one-member-repo case (#4066)" {
  local f="$REPO_ROOT/development/agents/issue-refiner.md"
  grep -qF -- '- **A Feature whose work lies entirely in one other member repo is filed there' "$f"
  grep -qF -- '(#4066).** When the issue is the Feature itself and all of its work lies in' "$f"
  grep -qF -- 'one member repo that is not the Feature'"'"'s own repo, return `proposed_split`' "$f"
  grep -qF -- 'of exactly one child, with or without a size objection, carrying that' "$f"
  grep -qF -- 'member repo'"'"'s `repo`, taken from the sources the rule above names: a repo' "$f"
  grep -qF -- 'you cannot name that way stays a `gap` question. That child implements' "$f"
  grep -qF -- 'every `AC-<n>` of the definition. A Feature whose work lies' "$f"
  grep -qF -- 'entirely in its own repo is no split: it stays one story, refined in place.' "$f"
  grep -qF -- 'without a size objection: with the next rule'"'"'s, the one case where it is not' "$f"
  grep -qF -- 'declared inventory stops the size check, or the technical stage'"'"'s cross-repo' "$f"
  grep -qF -- 'or exactly one child when the Feature'"'"'s work lies entirely in one other' "$f"
  grep -qF -- 'filed there*) and in no other case; each `body` a bounded story'"'"'s prose and' "$f"
  f="$REPO_ROOT/development/skills/refine-issue/reference/technical-stage.md"
  grep -qF -- 'its own story, unless all of its work lies in another repo (below).' "$f"
  grep -qF -- '- **A Feature whose work lies entirely in one other member repo is filed there' "$f"
  grep -qF -- '(#4066).** Its `proposed_split` is one child whose `repo` is not `$REPO`,' "$f"
  grep -qF -- 'and it is filed in that member repo rather than refined in place, with' "$f"
  grep -qF -- '`file-cross-repo-stories.zsh` as the cross-repo split below is: one story' "$f"
  grep -qF -- 'there, a native sub-issue of `<F>`, and `<F>` becomes an `epic`. The stage' "$f"
  grep -qF -- 'then ends as a cross-repo split with no story in `$REPO` ends. A plan of one' "$f"
  grep -qF -- 'child in `$REPO` is no split, and the script refuses it before any write.' "$f"
  grep -qF -- 'member repository: then its one story is filed there, a native sub-issue of the Feature.' \
    "$REPO_ROOT/docs/how-to/make-a-feature-ready.md"
}

@test "usage errors exit 2 with nothing on stdout and no write" {
  three_story_plan
  run --separate-stderr zsh "$S" --feature 700 --plan "$PLAN"
  [ "$status" -eq 2 ]
  [ -z "$output" ]
  run --separate-stderr zsh "$S" --feature o/comp#700 --plan "$BATS_TEST_TMPDIR/none.json"
  [ "$status" -eq 2 ]
  run --separate-stderr zsh "$S" --feature o/comp#700 --plan "$PLAN" --bogus
  [ "$status" -eq 2 ]
  run --separate-stderr zsh "$S" --feature
  [ "$status" -eq 2 ]
  run --separate-stderr zsh "$S" -h
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  [ ! -s "$GH_LOG" ]
}

@test "--help prints usage on stderr and nothing on stdout" {
  run --separate-stderr zsh "$S" --help
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  contains "$stderr" "--feature OWNER/NAME#N --plan"
}

@test "the technical stage routes a cross-repo split to this script and states its rules" {
  local f="$REPO_ROOT/development/skills/refine-issue/reference/technical-stage.md"
  grep -qF -- '"<skill-base-dir>/scripts/file-cross-repo-stories.zsh" --feature "$REPO#<F>" --plan <plan.json>' "$f"
  grep -qF -- 'It files each story in its own repo as a native sub-issue of `<F>`, the' "$f"
  grep -qF -- 'contract story first, and makes every story whose `blocked_by` names no' "$f"
  grep -qF -- 'sibling wait on the contract story through a native `blockedBy` edge.' "$f"
  grep -qF -- 'cross-repo links are not verified.' "$f"
  grep -qF -- 'this stage every `proposed_split` child names its member repo as `repo`,' "$f"
  grep -qF -- 'and the API-contract change is its own child, marked `contract: true`. A' "$f"
  grep -qF -- 'converged refiner turn on `<F>` that takes neither stop 1 nor stop 2 and' "$f"
  grep -qF -- 'whose `proposed_split` names a child outside `$REPO` is filed as a' "$f"
  grep -qF -- 'size-stop split is, whether or not the size check stops the draft.' "$f"
  grep -qF -- 'When any child'"'"'s `repo` is not `$REPO`, or any child carries' "$f"
  grep -qF -- '`contract: true`, file the split with `file-cross-repo-stories.zsh` in' "$f"
  grep -qF -- 'place of `file-split-children.zsh`, from the repo root, with the same plan' "$f"
  grep -qF -- 'stops above do, with that `error` as its reason. On exit 0 the walk covers' "$f"
  grep -qF -- 'only the stories filed in `$REPO`: name every other story in the summary' "$f"
  grep -qF -- 'as `owner/name#M`, awaiting refinement in its own repo, and never report' "$f"
  grep -qF -- 'that the epic has no children to refine. A chained run returns `split`' "$f"
  grep -qF -- 'with the `$REPO` stories only, or, when none was filed in `$REPO`,' "$f"
  grep -qF -- '`stopped` with a reason naming every story as `owner/name#M`, while' "$f"
  grep -qF -- 'Step 7 still records the filed split. Its board sync is Step 2'"'"'s, for each' "$f"
  grep -qF -- '`filed[]` story whose `repo` is `$REPO`, then for `<F>`: a member-repo' "$f"
  grep -qF -- 'story is not synced from here.' "$f"
  f="$REPO_ROOT/development/skills/refine-issue/SKILL.md"
  grep -qF -- 'trail comment listing the children and their edges. A Feature on the' "$f"
  grep -qF -- 'technical stage whose split names a child in another repo, or a child' "$f"
  grep -qF -- 'marked `contract: true`, is filed with' "$f"
  grep -qF -- 'see `reference/technical-stage.md` § 2.' "$f"
  f="$REPO_ROOT/development/agents/issue-refiner.md"
  grep -qF -- 'Feature across repos splits by member repo (#3604).** When the issue' "$f"
  grep -qF -- 'is the Feature itself (`issue.number` equals `definition.feature`) and its' "$f"
  grep -qF -- 'work lies in more than one repo, return `proposed_split` with or' "$f"
  grep -qF -- '`null` without one.' "$f"
  grep -qF -- 'Every `proposed_split` child on this stage also carries `repo`, the `owner/name`' "$f"
  grep -qF -- 'of the member repo it is built in, and its `files` are relative to that' "$f"
  grep -qF -- 'repo. A child built in the Feature'"'"'s own repo carries the input `repo`;' "$f"
  grep -qF -- 'for any other, take `repo` from a `members[].repo` of the Feature repo'"'"'s' "$f"
  grep -qF -- '`.claude-workspace.yaml`, or from an `owner/name` the Feature or its' "$f"
  grep -qF -- 'definition states: a repo you cannot name that way is a `gap` question,' "$f"
  grep -qF -- 'never a guess. In a repo this checkout cannot read, `files` are the paths' "$f"
  grep -qF -- 'the child declares, unchecked. A `blocked_by` item `#N` names an issue in' "$f"
  grep -qF -- 'the Feature'"'"'s repo: write `owner/repo#N` for an issue anywhere else.' "$f"
  grep -qF -- 'When the Feature changes an API contract, that change is a child of' "$f"
  grep -qF -- 'conductor files it first and makes the others wait on it, so its own' "$f"
  grep -qF -- '`blocked_by` names no sibling.' "$f"
  grep -qF -- '`file-cross-repo-stories.zsh` instead, one story per member repo (#3604):' \
    "$REPO_ROOT/development/skills/refine-issue/SKILL.md"
  grep -qF -- 'its own, marked `contract: true`, and at most one child carries it: the' \
    "$REPO_ROOT/development/agents/issue-refiner.md"
}
