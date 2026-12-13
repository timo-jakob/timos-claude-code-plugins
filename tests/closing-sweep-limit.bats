#!/usr/bin/env bats
#
# Behavioural tests for the closing-sweep limit (#3616, part 4 of the guidance
# ladder, epic #3539): at rung 2, a closing-sweep finding on a line no round
# changed since the last full review is a follow-up, not a blocker.
# post-rung-guidance.zsh computes the changed lines from the diff between the
# two trees, consolidate-findings.zsh moves a finding outside them out of
# blocking[], and resolve-story-loop.zsh hands the list to the consolidator in
# the closing sweep only.
#
# ANCHOR FORM: file names and quoted tokens only, never `path:line` (#1189).

bats_require_minimum_version 1.5.0
load assertions
load resolve-story-loop-fixture

setup_file() { loop_fixture_setup_file "$BATS_TEST_DIRNAME/../development/skills/resolve-issue/scripts/resolve-story-loop.zsh"; }

setup() {
  export HOME="$BATS_TEST_TMPDIR/home"
  unset GIT_DIR GIT_WORK_TREE GIT_COMMON_DIR GIT_INDEX_FILE
  loop_fixture_setup
  SCRIPTS="$REPO_ROOT/development/skills/resolve-issue/scripts"
  C="$SCRIPTS/consolidate-findings.zsh"
  P="$SCRIPTS/post-rung-guidance.zsh"
  TID="$SCRIPTS/git-tree-id.zsh"
  export TID
  FIX="$REPO_ROOT/tests/fixtures/closing-sweep-limit/findings.json"
  ST="$BATS_TEST_TMPDIR/status.json"
  GWD="$BATS_TEST_TMPDIR/gwd"
  mkdir -p "$GWD" "$BATS_TEST_TMPDIR/bin"
  # a gh stub: `issue view` prints a body with no pinned decision, every other
  # call succeeds
  printf '%s\n' '#!/usr/bin/env bash' \
    'if [ "$1 $2" = "issue view" ]; then printf "## Summary\n\nText.\n"; exit 0; fi' \
    'exit 0' > "$BATS_TEST_TMPDIR/bin/gh"
  chmod +x "$BATS_TEST_TMPDIR/bin/gh"
  export PATH="$BATS_TEST_TMPDIR/bin:$PATH"
  LINES="$BATS_TEST_TMPDIR/lines.json"
}
teardown() { loop_fixture_teardown; }

# one finding as a JSON array: $1 severity, $2 file, $3 line, $4 title, [$5 decided]
finding() {
  jq -cn --arg s "$1" --arg f "$2" --argjson l "$3" --arg t "$4" --arg d "${5:-}" \
    '[{severity: $s, dimension: "bugs", file: $f, line: $l, title: $t, description: "d", reviewer: "r"} + (if $d == "" then {} else {decided: $d} end)]' \
    > "$BATS_TEST_TMPDIR/f.json"
}

con() { run --separate-stderr zsh "$C" --findings "$BATS_TEST_TMPDIR/f.json" --round 5 "$@"; }

# The two trees: tree A is what the full review of round 3 read, the working
# tree is the closing sweep's. a.zsh rewrites lines 4-5, drops line 8 and adds a
# line at the end; b.zsh is untouched; c.zsh is new.
two_trees() {
  G="$BATS_TEST_TMPDIR/two"
  mkdir -p "$G"
  git -C "$G" init -q
  git -C "$G" config user.email t@example.com
  git -C "$G" config user.name tester
  printf 'l%s\n' 1 2 3 4 5 6 7 8 9 10 > "$G/a.zsh"
  printf 'm%s\n' 1 2 3 4 5 > "$G/b.zsh"
  git -C "$G" add -A
  git -C "$G" commit -qm base
  zsh "$TID" "$G" > "$GWD/tree-3.txt"
  printf '%s\n' l1 l2 l3 X4 X5 l6 l7 l9 l10 NEW > "$G/a.zsh"
  printf '%s\n' n1 n2 > "$G/c.zsh"
  # round 1 was the first full review, round 3 the latest one before the sweep
  echo 0000000000000000000000000000000000000000 > "$GWD/tree-1.txt"
  echo full > "$GWD/scope-mode-1.txt"
  echo delta > "$GWD/scope-mode-2.txt"
  echo full > "$GWD/scope-mode-3.txt"
  echo delta > "$GWD/scope-mode-4.txt"
  echo 5 > "$GWD/.closing-sweep"
}

# a status JSON whose rounds carry the blocking counts given as a JSON array
series() {
  jq -n --argjson s "$1" '{status: "AWAITING_FIX", round_changelists: [ $s | to_entries[] | {round: (.key + 1), blocking: [ range(.value) as $j | {priority: "High", dimension: "bugs", file: "a.zsh", line: $j, title: "B"} ], suggestions: []} ]}' > "$ST"
}

post() { run --separate-stderr zsh "$P" --status "$ST" --work-dir "$GWD" --issue 42 "$@"; }

# --- the consolidator: which finding is a follow-up -------------------------

@test "a WARNING on an unchanged line is a follow-up: a suggestion with a follow-up: line, never a blocker" {
  finding WARNING a.zsh 2 'an unchanged line'
  printf '%s' '{"full_review_round":3,"changed":{"a.zsh":[[4,5]]}}' > "$LINES"
  con --closing-sweep-lines "$LINES"
  [ "$status" -eq 0 ]
  [ "$(jq '.summary.blocking' <<<"$output")" -eq 0 ]
  [ "$(jq '.summary.sweep_follow_ups' <<<"$output")" -eq 1 ]
  [ "$(jq -c '.suggestions[0] | [.severity, .priority, .blocking, .closing_sweep_follow_up.full_review_round]' <<<"$output")" = '["SUGGESTION","Low",false,3]' ]
  contains "$(jq -r '.suggestions[0].description' <<<"$output")" 'follow-up: an unchanged line (closing sweep at guidance rung 2: this line is unchanged since the full review of round 3)'
}

@test "a WARNING on a changed line blocks" {
  finding WARNING a.zsh 5 'a changed line'
  printf '%s' '{"full_review_round":3,"changed":{"a.zsh":[[4,5]]}}' > "$LINES"
  con --closing-sweep-lines "$LINES"
  [ "$status" -eq 0 ]
  [ "$(jq '.summary.blocking' <<<"$output")" -eq 1 ]
  [ "$(jq '.summary.sweep_follow_ups' <<<"$output")" -eq 0 ]
  [ "$(jq -c '.blocking[0] | has("closing_sweep_follow_up")' <<<"$output")" = false ]
}

@test "a Critical on an unchanged line blocks" {
  finding CRITICAL a.zsh 2 'a critical'
  printf '%s' '{"full_review_round":3,"changed":{}}' > "$LINES"
  con --closing-sweep-lines "$LINES"
  [ "$status" -eq 0 ]
  [ "$(jq -c '[.summary.blocking, .summary.critical, .summary.sweep_follow_ups]' <<<"$output")" = '[1,1,0]' ]
}

@test "a decided: red finding on an unchanged line blocks" {
  finding WARNING a.zsh 2 'a tool red' red
  printf '%s' '{"full_review_round":3,"changed":{}}' > "$LINES"
  con --closing-sweep-lines "$LINES"
  [ "$status" -eq 0 ]
  [ "$(jq -c '[.summary.blocking, .blocking[0].decided, .summary.sweep_follow_ups]' <<<"$output")" = '[1,"red",0]' ]
}

@test "a red anywhere in a finding's group keeps it blocking, also when the representative carries none" {
  jq -cn '[{severity: "WARNING", dimension: "bugs", file: "a.zsh", line: 2, title: "the loop drops the last row", description: "the longer description, so this one represents the group", reviewer: "r"},
           {severity: "WARNING", dimension: "bugs", file: "a.zsh", line: 2, title: "missing pipefail on the download", description: "d", reviewer: "s", decided: "red"}]' > "$BATS_TEST_TMPDIR/f.json"
  printf '%s' '{"full_review_round":3,"changed":{}}' > "$LINES"
  con --closing-sweep-lines "$LINES"
  [ "$status" -eq 0 ]
  [ "$(jq -c '[.summary.blocking, .blocking[0].decided, .summary.sweep_follow_ups]' <<<"$output")" = '[1,null,0]' ]
}

@test "a finding with no line number blocks, since its place cannot be decided" {
  jq -cn '[{severity: "WARNING", dimension: "bugs", file: "a.zsh", line: null, title: "no line", description: "d", reviewer: "r"}]' > "$BATS_TEST_TMPDIR/f.json"
  printf '%s' '{"full_review_round":3,"changed":{}}' > "$LINES"
  con --closing-sweep-lines "$LINES"
  [ "$status" -eq 0 ]
  [ "$(jq '.summary.blocking' <<<"$output")" -eq 1 ]
}

@test "without --closing-sweep-lines the same finding blocks and no key appears" {
  finding WARNING a.zsh 2 'an unchanged line'
  con
  [ "$status" -eq 0 ]
  [ "$(jq '.summary.blocking' <<<"$output")" -eq 1 ]
  [ "$(jq -c '[(.summary | has("sweep_follow_ups")), (.blocking[0] | has("closing_sweep_follow_up"))]' <<<"$output")" = '[false,false]' ]
}

@test "a --closing-sweep-lines file of another shape is a usage error" {
  finding WARNING a.zsh 2 'x'
  printf '%s' '{"full_review_round":0,"changed":{}}' > "$LINES"
  con --closing-sweep-lines "$LINES"
  [ "$status" -eq 2 ]
  contains "$stderr" 'is not an object of {full_review_round, changed'
  printf '%s' '{"full_review_round":3,"changed":{"a.zsh":[[4]]}}' > "$LINES"
  con --closing-sweep-lines "$LINES"
  [ "$status" -eq 2 ]
  con --closing-sweep-lines "$BATS_TEST_TMPDIR/absent.json"
  [ "$status" -eq 2 ]
  contains "$stderr" 'is not a readable file'
}

# --- the guidance script: the changed lines are computed --------------------

@test "at rung 2 the guidance script lists the lines changed since the last full review, from the two trees" {
  two_trees
  series '[2,0,1,1]'
  post --repo-dir "$G"
  [ "$status" -eq 0 ]
  [ "$(jq -r '.closing_sweep_lines' <<<"$output")" = "$GWD/closing-sweep-lines-5.json" ]
  [ "$(jq -c '[.full_review_round, .changed]' "$GWD/closing-sweep-lines-5.json")" = '[3,{"a.zsh":[[4,5],[7,8],[10,10]],"c.zsh":[[1,2]]}]' ]
  [ "$(jq -r '.from' "$GWD/closing-sweep-lines-5.json")" = "$(cat "$GWD/tree-3.txt")" ]
  [ "$(jq -r '.to' "$GWD/closing-sweep-lines-5.json")" = "$(zsh "$TID" "$G")" ]
  # the reviewers and the fix pass are given the limit and the list
  contains "$(cat "$GWD/guidance-rung-2-reviewers.md")" 'Guidance rung 2, closing-sweep limit: round 5 is the closing full sweep. Report every finding at the severity you would give it anyway: the loop, not the reviewer, files a Warning on a line outside the list below as a follow-up. The lines changed since the full review of round 3:'
  contains "$(cat "$GWD/guidance-rung-2-reviewers.md")" 'Changed since round 3: a.zsh lines 4-5, 7-8, 10'
  contains "$(cat "$GWD/guidance-rung-2-reviewers.md")" 'Changed since round 3: c.zsh lines 1-2'
  contains "$(jq -r '.guidance' <<<"$output")" 'Changed since round 3: a.zsh lines 4-5, 7-8, 10'
}

@test "the two-tree fixture leaves only the findings on changed lines as blockers" {
  two_trees
  series '[2,0,1,1]'
  post --repo-dir "$G"
  [ "$status" -eq 0 ]
  run --separate-stderr zsh "$C" --findings "$FIX" --round 5 --closing-sweep-lines "$GWD/closing-sweep-lines-5.json"
  [ "$status" -eq 0 ]
  [ "$(jq -c '[.blocking[].title] | sort' <<<"$output")" = '["a critical on an unchanged line","a file added since the review","a line beside a deletion","a rewritten line of a.zsh","a tool-confirmed red on an unchanged line","an added line of a.zsh"]' ]
  [ "$(jq -c '[.suggestions[] | select(.closing_sweep_follow_up) | .title] | sort' <<<"$output")" = '["a file no round touched","an unchanged line of a.zsh"]' ]
  [ "$(jq '.summary.sweep_follow_ups' <<<"$output")" -eq 2 ]
  # with the limit reverted every one of them blocks
  run --separate-stderr zsh "$C" --findings "$FIX" --round 5
  [ "$(jq '.summary.blocking' <<<"$output")" -eq 8 ]
}

@test "below rung 2 the guidance script lists no lines, so the same finding blocks" {
  two_trees
  series '[2,0,1]'
  post --repo-dir "$G"
  [ "$status" -eq 0 ]
  [ "$(jq -c '[.rung, .closing_sweep_lines]' <<<"$output")" = '[1,null]' ]
  [ ! -e "$GWD/closing-sweep-lines-5.json" ]
  finding WARNING b.zsh 3 'a file no round touched'
  con
  [ "$(jq '.summary.blocking' <<<"$output")" -eq 1 ]
}

@test "no list is written outside a closing sweep, for a sweep already consolidated, or without --repo-dir" {
  two_trees
  series '[2,0,1,1]'
  post
  [ "$(jq -c '.closing_sweep_lines' <<<"$output")" = null ]
  echo full > "$GWD/scope-mode-5.txt"
  post --repo-dir "$G"
  [ "$(jq -c '.closing_sweep_lines' <<<"$output")" = null ]
  rm -f "$GWD/scope-mode-5.txt" "$GWD/.closing-sweep"
  post --repo-dir "$G"
  [ "$(jq -c '.closing_sweep_lines' <<<"$output")" = null ]
  [ ! -e "$GWD/closing-sweep-lines-5.json" ]
}

@test "a later boundary drops an earlier sweep's list from the reviewers' file; the posted rung-2 guidance never quotes it" {
  two_trees
  series '[2,0,1,1]'
  post --repo-dir "$G"
  contains "$(cat "$GWD/guidance-rung-2-reviewers.md")" 'Changed since round 3'
  lacks "$(cat "$GWD/guidance-rung-2.md")" 'closing-sweep limit'
  echo full > "$GWD/scope-mode-5.txt"
  series '[2,0,1,1,1]'
  post --repo-dir "$G"
  [ "$status" -eq 0 ]
  lacks "$(cat "$GWD/guidance-rung-2-reviewers.md")" 'Changed since round'
  lacks "$(cat "$GWD/guidance-rung-2-reviewers.md")" 'closing-sweep limit'
}

@test "a list that cannot be computed is not written, and says so" {
  two_trees
  rm -f "$GWD/tree-3.txt" "$GWD/tree-1.txt"
  series '[2,0,1,1]'
  post --repo-dir "$G"
  [ "$status" -eq 0 ]
  [ "$(jq -c '.closing_sweep_lines' <<<"$output")" = null ]
  contains "$stderr" 'no tree of a full review before round 5'
  # a tree the repo does not hold cannot be diffed
  echo ffffffffffffffffffffffffffffffffffffffff > "$GWD/tree-3.txt"
  post --repo-dir "$G"
  [ "$status" -eq 0 ]
  [ "$(jq -c '.closing_sweep_lines' <<<"$output")" = null ]
  [ ! -e "$GWD/closing-sweep-lines-5.json" ]
  contains "$stderr" 'could not diff the round 3 tree'
  # a directory that is no repository has no working-tree identity
  mkdir -p "$BATS_TEST_TMPDIR/plain"
  post --repo-dir "$BATS_TEST_TMPDIR/plain"
  [ "$status" -eq 0 ]
  [ "$(jq -c '.closing_sweep_lines' <<<"$output")" = null ]
  [ ! -e "$GWD/closing-sweep-lines-5.json" ]
  contains "$stderr" 'could not compute the working-tree identity'
  post --repo-dir "$BATS_TEST_TMPDIR/absent"
  [ "$status" -eq 2 ]
}

# --- the loop: the closing sweep only ----------------------------------------

# a review hook: round 1 raises a Critical (fixed by the fix hook), round $1
# raises a WARNING on app.py:900 and writes that round's changed lines with the
# tree it is given ($2: "now" for the reviewed tree, else a foreign one). The
# repo ignores .review/, as a real one does, so the findings the hook writes
# there leave the reviewed tree as it was.
sweep_loop() {
  printf '.review/\n' > "$R/.gitignore"
  run --separate-stderr env DETECT_STACK_BIN="$STUB" DETECT_LANGS_JSON='{"languages":["python"]}' \
    SNAP="$WD" AT="$1" TO="$2" \
    zsh "$S" --repo "$R" --base main --work-dir "$WD" --max-rounds "$3" \
    --review-cmd 'if [ "$REVIEW_ROUND" = 1 ]; then printf "%s" "[{\"severity\":\"CRITICAL\",\"dimension\":\"bugs\",\"file\":\"app.py\",\"line\":1,\"title\":\"unquoted variable in matcher\",\"description\":\"d\",\"reviewer\":\"r\"}]" > "$REVIEW_FINDINGS"; elif [ "$REVIEW_ROUND" = "$AT" ]; then t="$TO"; [ "$t" = now ] && t="$(zsh "$TID" "$REVIEW_REPO")"; printf "{\"full_review_round\":1,\"from\":\"x\",\"to\":\"%s\",\"changed\":{}}" "$t" > "$SNAP/closing-sweep-lines-$REVIEW_ROUND.json"; printf "%s" "[{\"severity\":\"WARNING\",\"dimension\":\"bugs\",\"file\":\"app.py\",\"line\":900,\"title\":\"missing pipefail on the download pipeline\",\"description\":\"d\",\"reviewer\":\"r\"}]" > "$REVIEW_FINDINGS"; else printf "[]" > "$REVIEW_FINDINGS"; fi' \
    --fix-cmd 'echo "x = $REVIEW_ROUND" > "$REVIEW_REPO/helper.py"'
}

@test "the loop hands the changed lines to the closing sweep: its unchanged-line finding is a follow-up and the run converges" {
  sweep_loop 3 now 4
  [ "$status" -eq 0 ]
  [ "$(jq -r '.status' <<<"$output")" = CONVERGED ]
  [ "$(jq '.rounds' <<<"$output")" -eq 3 ]
  [ "$(jq -c '.round_changelists[2].summary | [.blocking, .sweep_follow_ups]' <<<"$output")" = '[0,1]' ]
}

@test "the same finding in a delta round blocks, whatever list is on disk" {
  sweep_loop 2 now 2
  [ "$(jq -c '.round_changelists[1].summary | [.blocking, has("sweep_follow_ups")]' <<<"$output")" = '[1,false]' ]
}

@test "a list computed for another tree than the sweep's is not used, and the loop says so" {
  sweep_loop 3 0000000000000000000000000000000000000000 3
  [ "$(jq -c '.round_changelists[2].summary | [.blocking, has("sweep_follow_ups")]' <<<"$output")" = '[1,false]' ]
  contains "$stderr" 'lists the lines changed up to another tree than round 3'
}

# --- the prose that states it ------------------------------------------------

@test "the review-loop explanation describes the closing-sweep limit and how unchanged is decided" {
  local d
  d="$(tr '\n' ' ' < "$REPO_ROOT/docs/explanation/review-loop.md" | tr -s ' ')"
  contains "$d" '### The guidance ladder: the closing-sweep limit'
  contains "$d" 'By the diff between the tree the last full review read and the tree the sweep reads, never by a reviewer'"'"'s judgment.'
  contains "$d" 'Before such a sweep, the run lists the lines changed since that review and passes the list to the reviewers and the fix pass with the rest of the second rung'"'"'s guidance.'
  contains "$d" 'A line the diff adds or rewrites is changed, and so are the lines on either side of a deletion.'
  contains "$d" 'A file the diff does not touch is unchanged in every line.'
  contains "$d" 'A sweep finding on an unchanged line is a follow-up: it is logged as a suggestion with a `follow-up:` line, listed under the PR'"'"'s suggested follow-ups, and does not block convergence.'
  contains "$d" 'A finding on a changed line still blocks.'
  contains "$d" 'A finding with no line number blocks, since its place cannot be decided.'
  contains "$d" 'A Critical, and a finding a tool confirms red, block on any line.'
  contains "$d" 'Below the second rung, and in every delta round, nothing changes'
  local w
  w="$(tr '\n' ' ' < "$REPO_ROOT/development/skills/resolve-issue/reference/review-loop/workflow-round.md" | tr -s ' ')"
  contains "$w" 'Pass it `--repo-dir <worktree_root>` too: at a rung-2 boundary that opens the closing full sweep it also writes the lines changed since the last full review to `<work_dir>/closing-sweep-lines-<R>.json` and lists them at the end of the reviewers'"'"' file, and the loop files a sweep finding on any other line as a follow-up (#3616)'
}
