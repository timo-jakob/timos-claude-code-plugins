#!/usr/bin/env bats
#
# Behavioural tests for post-rung-guidance.zsh (#3614, part 2 of the guidance
# ladder, epic #3539): at a round boundary the run reads its guidance rung,
# passes the rung-1 rule to the next fix pass from the round after the first
# reopen on, and posts the guidance on the issue once per rung, recorded in its
# work-dir. The #3076 self-guided retry keeps its own, separate comment.
#
# ANCHOR FORM: file names and quoted tokens only, never `path:line` (#1189).

bats_require_minimum_version 1.5.0
load assertions

setup() {
  export HOME="$BATS_TEST_TMPDIR/home"
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  SCRIPTS="$REPO_ROOT/development/skills/resolve-issue/scripts"
  S="$SCRIPTS/post-rung-guidance.zsh"
  ST="$BATS_TEST_TMPDIR/status.json"
  WD="$BATS_TEST_TMPDIR/wd"
  mkdir -p "$WD" "$BATS_TEST_TMPDIR/bin"
  GH_LOG="$BATS_TEST_TMPDIR/gh.log"
  export GH_LOG
  # A gh stub. `issue view` logs to $GH_LOG.view and prints $GH_BODY's file
  # (GH_VIEW_FAIL=1 fails it); every other call logs its argv and the body file
  # it was given, and GH_FAIL=1 fails it.
  GH_BODY="$BATS_TEST_TMPDIR/issue-body.md"
  printf '## Summary\n\nNo pinned decision here.\n' > "$GH_BODY"
  export GH_BODY
  printf '%s\n' '#!/usr/bin/env bash' \
    'if [ "$1 $2" = "issue view" ]; then printf "%s\n" "$*" >> "$GH_LOG.view"; [ "${GH_VIEW_FAIL:-0}" = 1 ] && { echo "gh: no view" >&2; exit 1; }; cat "$GH_BODY"; exit 0; fi' \
    'printf "%s\n" "$*" >> "$GH_LOG"' \
    'case "$*" in *"${GH_FAIL_ON:-<no such argument>}"*) echo "gh: boom" >&2; exit 1 ;; esac' \
    'while [ $# -gt 0 ]; do if [ "$1" = --body-file ]; then cp "$2" "$GH_LOG.body.$(wc -l < "$GH_LOG" | tr -d " ")"; fi; shift; done' \
    '[ "${GH_FAIL:-0}" = 1 ] && { echo "gh: boom" >&2; exit 1; }' \
    'echo https://github.com/own/name/issues/42#issuecomment-1' \
    'exit 0' > "$BATS_TEST_TMPDIR/bin/gh"
  chmod +x "$BATS_TEST_TMPDIR/bin/gh"
  export PATH="$BATS_TEST_TMPDIR/bin:$PATH"
  RULE='Guidance rung 1: fix by deleting or narrowing. Add no new arm, flag, option or normative paragraph. Where a rule is restated in several places, keep one and point to it from the others.'
  BAR='Guidance rung 2, severity bar: a finding that says a rule, a remedy or a test is not pinned firmly enough is a Suggestion, unless it names a concrete change in shipped behaviour: something a session or a script would do differently. A Critical is never lowered by rung 2'"'"'s guidance, and that guidance never changes a finding'"'"'s decides: or proposed-severity: line, so a tool-confirmed red still blocks.'
  LIMIT='Guidance rung 2, scope limit: a finding that reopens a decision the issue body pins under a heading named Decision (pinned) is a Suggestion.'
}

# A status JSON whose rounds carry the blocking counts given as a JSON array.
series() {
  jq -n --argjson s "$1" '{status: "AWAITING_FIX",
    round_changelists: [ $s | to_entries[]
      | {round: (.key + 1),
         blocking: [ range(.value) as $j | {priority: "High", dimension: "bugs", file: "a.zsh", line: $j, title: "B"} ],
         suggestions: []} ]}' > "$ST"
}

post() {
  run --separate-stderr zsh "$S" --status "$ST" --work-dir "$WD" --issue 42 "$@"
}

gh_calls() { [ -f "$GH_LOG" ] && wc -l < "$GH_LOG" | tr -d ' ' || echo 0; }
flat() { tr '\n' ' ' < "$1" | tr -s ' '; }

@test "rung 0 passes no guidance on and posts nothing" {
  series '[3,1,0]'
  post
  [ "$status" -eq 0 ]
  [ "$output" = '{"rung":0,"guidance":null,"reviewer_guidance":null,"closing_sweep_lines":null,"comment":null}' ]
  [ "$(gh_calls)" = 0 ]
  [ ! -e "$WD/guidance-rung-1.json" ]
}

@test "the boundary after a first reopen passes the rung-1 rule on; the boundary before it does not" {
  # the round before the reopen: rounds 1-2 left 2 then 0 blockers
  series '[2,0]'
  post
  [ "$status" -eq 0 ]
  [ "$(jq -c '.guidance' <<<"$output")" = null ]
  # the round after the reopen: round 3 reopened with 1 blocker
  series '[2,0,1]'
  post
  [ "$status" -eq 0 ]
  [ "$(jq -r '.guidance' <<<"$output")" = "$RULE" ]
  [ "$(jq -c '[.rung, .comment]' <<<"$output")" = '[1,"posted"]' ]
}

@test "the post is one gh issue comment with --body-file, tagged automatic, naming the rung and the series" {
  series '[2,0,1]'
  post --repo own/name
  [ "$status" -eq 0 ]
  [ "$(gh_calls)" = 1 ]
  [ "$(jq -s length <<<"$output")" -eq 1 ]
  [ "$(cat "$GH_LOG")" = "issue comment 42 --body-file $WD/guidance-rung-1.md --repo own/name" ]
  local body
  body="$(cat "$GH_LOG.body.1")"
  [ "$(sed -n 1p <<<"$body")" = '<!-- review-loop-guidance -->' ]
  [ "$(sed -n 2p <<<"$body")" = '<!-- review-loop-guidance-source: automatic -->' ]
  [ "$(sed -n 3p <<<"$body")" = '<!-- review-loop-guidance-rung: 1 -->' ]
  echo "$body" | grep -qxF '## Automatic guidance — rung 1'
  contains "$body" 'reached guidance rung 1 at round 3: blockers by round 2 → 0 → 1.'
  echo "$body" | grep -qxF '> fix by deleting or narrowing. Add no new arm, flag, option or normative paragraph. Where a rule is restated in several places, keep one and point to it from the others.'
  [ "$(jq -c . "$WD/guidance-rung-1.json")" = '{"rung":1,"round":3,"series":"2 → 0 → 1"}' ]
}

@test "the series stops at the round the rung was reached in" {
  series '[2,0,3,1,1]'
  post
  [ "$status" -eq 0 ]
  [ "$(jq -r '.series' "$WD/guidance-rung-1.json")" = '2 → 0 → 3' ]
}

@test "a resumed run that finds the post recorded passes the rule on and does not post again" {
  series '[2,0,1]'
  post
  [ "$(gh_calls)" = 1 ]
  series '[2,0,1,0]'
  post
  [ "$status" -eq 0 ]
  [ "$(jq -c '[.rung, .comment]' <<<"$output")" = '[1,"recorded"]' ]
  [ "$(jq -r '.guidance' <<<"$output")" = "$RULE" ]
  [ "$(gh_calls)" = 1 ]
}

@test "a run at rung 2 still carries the rung-1 rule first, and rung 1 reached with it is posted" {
  series '[3,2,2]'
  post
  [ "$status" -eq 0 ]
  [ "$(jq -c '[.rung, .comment]' <<<"$output")" = '[2,"posted"]' ]
  [ "$(jq -r '.guidance' <<<"$output" | sed -n 1p)" = "$RULE" ]
  [ "$(jq -r '.series' "$WD/guidance-rung-1.json")" = '3 → 2 → 2' ]
  contains "$(cat "$GH_LOG.body.1")" 'The review loop reached guidance rung 1 at round 3: blockers by round 3 → 2 → 2.'
}

@test "a failed post records nothing, still passes the rule on, and the next boundary posts it" {
  series '[2,0,1]'
  GH_FAIL=1 post
  [ "$status" -eq 0 ]
  [ "$(jq -c '[.rung, .comment]' <<<"$output")" = '[1,"failed"]' ]
  [ "$(jq -r '.guidance' <<<"$output")" = "$RULE" ]
  contains "$stderr" 'gh issue comment failed'
  contains "$stderr" 'gh: boom'
  [ ! -e "$WD/guidance-rung-1.json" ]
  post
  [ "$(jq -r '.comment' <<<"$output")" = posted ]
  [ "$(gh_calls)" = 2 ]
}

@test "usage errors exit 2 and post nothing" {
  series '[2,0,1]'
  run --separate-stderr zsh "$S" --status "$ST" --work-dir "$WD"
  [ "$status" -eq 2 ]
  run --separate-stderr zsh "$S" --status "$ST" --work-dir "$WD" --issue x1
  [ "$status" -eq 2 ]
  run --separate-stderr zsh "$S" --status "$ST" --work-dir "$WD/nope" --issue 42
  [ "$status" -eq 2 ]
  run --separate-stderr zsh "$S" --status "$ST" --work-dir "$WD" --issue 42 --bogus
  [ "$status" -eq 2 ]
  run --separate-stderr zsh "$S" --status --work-dir "$WD" --issue 42
  [ "$status" -eq 2 ]
  run --separate-stderr zsh "$S" --status "$BATS_TEST_TMPDIR/missing.json" --work-dir "$WD" --issue 42
  [ "$status" -eq 2 ]
  [ "$(gh_calls)" = 0 ]
}

@test "a status file guidance-rung cannot read is exit 1, with nothing posted" {
  printf 'not json\n' > "$ST"
  post
  [ "$status" -eq 1 ]
  contains "$stderr" 'invalid status JSON'
  [ "$(gh_calls)" = 0 ]
}

@test "#3633 a comment body that cannot be written is exit 1, with nothing posted and nothing recorded" {
  series '[2,0,1]'
  # a directory where the rung-1 comment body goes makes its write fail
  mkdir "$WD/guidance-rung-1.md"
  post
  [ "$status" -eq 1 ]
  contains "$stderr" "post-rung-guidance: could not write $WD/guidance-rung-1.md"
  [ "$(gh_calls)" = 0 ]
  [ ! -e "$WD/guidance-rung-1.json" ]
}

@test "#3634 a post record that cannot be written after a successful post is exit 1, with no record left" {
  series '[2,0,1]'
  # a directory where the rung-1 record goes lets the post through but fails the record's write
  mkdir "$WD/guidance-rung-1.json"
  post
  [ "$status" -eq 1 ]
  contains "$stderr" "post-rung-guidance: could not write $WD/guidance-rung-1.json"
  [ -z "$output" ]
  [ "$(gh_calls)" = 1 ]
  [ "$(cat "$GH_LOG")" = "issue comment 42 --body-file $WD/guidance-rung-1.md" ]
  [ ! -f "$WD/guidance-rung-1.json" ]
}

@test "#3635 a missing jq is exit 1 naming it, with no JSON printed and nothing posted" {
  series '[2,0,1]'
  # a PATH of one gh stub alone hides every jq, the runner's /usr/bin copy included;
  # that stub has an absolute interpreter and logs with a builtin, so it runs under this PATH
  local zsh_bin
  zsh_bin="$(command -v zsh)"
  mkdir "$BATS_TEST_TMPDIR/nojq"
  printf '%s\n' '#!/bin/sh' 'printf "%s\n" "$*" >> "$GH_LOG"' > "$BATS_TEST_TMPDIR/nojq/gh"
  chmod +x "$BATS_TEST_TMPDIR/nojq/gh"
  run --separate-stderr env PATH="$BATS_TEST_TMPDIR/nojq" "$zsh_bin" "$S" \
    --status "$ST" --work-dir "$WD" --issue 42
  [ "$status" -eq 1 ]
  contains "$stderr" 'post-rung-guidance: jq not found on PATH'
  [ -z "$output" ]
  [ "$(gh_calls)" = 0 ]
  [ ! -e "$WD/guidance-rung-1.json" ]
}

@test "#3076 the self-guided retry keeps its own comment and its already-retried refusal beside a posted rung" {
  local E="$SCRIPTS/build-escalation.zsh"
  # rung 1 at round 3, falling after it, one carried blocker with a suggested fix
  jq -n '{status: "ESCALATE_NO_CONVERGENCE", rounds: 4, max_rounds: 5,
    history: [range(4) as $i | {round: ($i + 1), blocking: ([3,0,2,1][$i]), conflicts: 0}],
    round_changelists: [
      {round: 1, blocking: [range(3) | {priority: "Warning", dimension: "bugs", file: "a.py", line: ., title: "t\(.)", non_converging: false}]},
      {round: 2, blocking: []},
      {round: 3, blocking: [range(2) | {priority: "Warning", dimension: "bugs", file: "a.py", line: ., title: "u\(.)", non_converging: false}]},
      {round: 4, blocking: [{priority: "High", dimension: "tests", file: "b.zsh", line: 3, title: "weak assert",
        description: "the case checks nothing", suggested_fix: "Pin it.", non_converging: true}]}],
    final_changelist: {blocking: []}}' > "$ST"
  post
  [ "$(jq -r '.comment' <<<"$output")" = posted ]
  # the rung's record leaves the retry eligible, and its guidance is its own comment
  run --separate-stderr zsh "$E" --status "$ST" --format verdict --work-dir "$WD"
  [ "$status" -eq 0 ]
  [ "$(jq -c '.self_guided.eligible' <<<"$output")" = true ]
  run --separate-stderr zsh "$E" --status "$ST" --format guidance --work-dir "$WD"
  [ "$status" -eq 0 ]
  echo "$output" | grep -qxF '## 🤖 Automatic guidance — self-guided retry'
  [ "$(grep -c 'review-loop-guidance-rung' <<<"$output")" -eq 0 ]
  [ "$(grep -c 'self-guided retry' "$GH_LOG.body.1")" -eq 0 ]
  [ "$(gh_calls)" = 1 ]
  # once the guided grant is recorded, the retry is refused as already-retried, as before
  run --separate-stderr zsh "$SCRIPTS/record-grant.zsh" --work-dir "$WD" --status "$ST" --add 3 --source automatic --guided
  [ "$status" -eq 0 ]
  run --separate-stderr zsh "$E" --status "$ST" --format verdict --work-dir "$WD"
  [ "$(jq -c '.self_guided.refusals' <<<"$output")" = '["already-retried"]' ]
}

# --- rung 2: the severity bar and the pinned-decision limit (#3615) ------------

# An issue body pinning two decisions, one titled in its heading, one by its
# first sentence, plus a heading inside a code fence that pins nothing.
pinned_body() {
  printf '%s\r\n' '## Summary' '' 'Text.' '' '## Decision (pinned): keep one record per run' '' 'Why.' \
    '' '## Decision (pinned)' '' '**The root watches the marker. It messages the step.**' '' \
    '```markdown' '## Decision (pinned): not a decision' '```' > "$GH_BODY"
}

@test "#3615 the boundary after rung 2 is reached passes the bar and the limit to the fix pass and the reviewers; the boundary before does not" {
  pinned_body
  # the round before: rung 1 only (2 → 0 → 1)
  series '[2,0,1]'
  post
  [ "$status" -eq 0 ]
  [ "$(jq -r '.guidance' <<<"$output")" = "$RULE" ]
  [ "$(jq -c '.reviewer_guidance' <<<"$output")" = null ]
  [ ! -e "$WD/guidance-rung-2-reviewers.md" ]
  # the round after: rung 2 reached by the non-falling step 1 → 1
  series '[2,0,1,1]'
  post
  [ "$status" -eq 0 ]
  [ "$(jq -c '[.rung, .comment]' <<<"$output")" = '[2,"posted"]' ]
  [ "$(jq -r '.reviewer_guidance' <<<"$output")" = "$WD/guidance-rung-2-reviewers.md" ]
  local want
  want="$(printf '%s\n' "$BAR" "$LIMIT" 'Pinned decision: keep one record per run' 'Pinned decision: The root watches the marker.')"
  [ "$(cat "$WD/guidance-rung-2-reviewers.md")" = "$want" ]
  [ "$(jq -r '.guidance' <<<"$output")" = "$(printf '%s\n%s' "$RULE" "$want")" ]
  [ "$(grep -c 'not a decision' "$WD/guidance-rung-2-reviewers.md")" -eq 0 ]
}

@test "#3615 an issue with no Decision (pinned) heading gives the rung-2 guidance with no pinned-decision line" {
  series '[3,2,2]'
  post
  [ "$status" -eq 0 ]
  [ "$(cat "$WD/guidance-rung-2-reviewers.md")" = "$(printf '%s\n%s' "$BAR" "$LIMIT")" ]
  [ "$(grep -c 'Pinned decision' <<<"$(jq -r '.guidance' <<<"$output")")" -eq 0 ]
}

@test "#3615 the rung-2 guidance is posted once, naming rung 2 and the series, and the body is read once" {
  pinned_body
  series '[2,0,1,1]'
  post --repo own/name
  [ "$status" -eq 0 ]
  # rung 1 then rung 2, each its own comment
  [ "$(gh_calls)" = 2 ]
  [ "$(sed -n 2p "$GH_LOG")" = "issue comment 42 --body-file $WD/guidance-rung-2.md --repo own/name" ]
  [ "$(cat "$GH_LOG.view")" = "issue view 42 --json body -q .body --repo own/name" ]
  local body
  body="$(cat "$GH_LOG.body.2")"
  [ "$(sed -n 3p <<<"$body")" = '<!-- review-loop-guidance-rung: 2 -->' ]
  echo "$body" | grep -qxF '## Automatic guidance — rung 2'
  contains "$body" 'The review loop reached guidance rung 2 at round 4: blockers by round 2 → 0 → 1 → 1. From the next round on, every fix pass and every reviewer of this run is given these rules:'
  echo "$body" | grep -qxF "> $BAR"
  echo "$body" | grep -qxF '> Pinned decision: keep one record per run'
  [ "$(jq -c . "$WD/guidance-rung-2.json")" = '{"rung":2,"round":4,"series":"2 → 0 → 1 → 1"}' ]
  # a later boundary posts nothing more and reads no body again
  series '[2,0,1,1,1]'
  post --repo own/name
  [ "$status" -eq 0 ]
  [ "$(jq -c '[.rung, .comment]' <<<"$output")" = '[2,"recorded"]' ]
  [ "$(gh_calls)" = 2 ]
  [ "$(wc -l < "$GH_LOG.view" | tr -d ' ')" = 1 ]
}

@test "#3615 a failed rung-2 post records nothing and is tried again; a failed rung-1 post is reported beside a posted rung 2" {
  series '[2,0,1]'
  post
  series '[2,0,1,1]'
  GH_FAIL=1 post
  [ "$status" -eq 0 ]
  [ "$(jq -c '[.rung, .comment]' <<<"$output")" = '[2,"failed"]' ]
  [ "$(jq -r '.reviewer_guidance' <<<"$output")" = "$WD/guidance-rung-2-reviewers.md" ]
  [ ! -e "$WD/guidance-rung-2.json" ]
  post
  [ "$(jq -r '.comment' <<<"$output")" = posted ]
  [ -s "$WD/guidance-rung-2.json" ]
  [ "$(wc -l < "$GH_LOG.view" | tr -d ' ')" = 1 ]
  # rung 1's post fails while rung 2's goes through
  rm "$WD/guidance-rung-1.json" "$WD/guidance-rung-2.json"
  GH_FAIL_ON=guidance-rung-1.md post
  [ "$status" -eq 0 ]
  [ "$(jq -r '.comment' <<<"$output")" = failed ]
  [ ! -e "$WD/guidance-rung-1.json" ]
  [ -s "$WD/guidance-rung-2.json" ]
  # rung 1's post goes through while rung 2's fails at the same boundary
  rm "$WD/guidance-rung-2.json"
  GH_FAIL_ON=guidance-rung-2.md post
  [ "$(jq -c '[.rung, .comment]' <<<"$output")" = '[2,"failed"]' ]
  [ -s "$WD/guidance-rung-1.json" ]
  [ ! -e "$WD/guidance-rung-2.json" ]
}

@test "#3615 a body that cannot be read at rung 2 is exit 1, with nothing posted" {
  series '[3,2,2]'
  GH_VIEW_FAIL=1 post
  [ "$status" -eq 1 ]
  contains "$stderr" 'could not read the body of issue #42'
  [ "$(gh_calls)" = 0 ]
  [ ! -e "$WD/guidance-rung-2-reviewers.md" ]
}

@test "#3615 a human grant's severity_bar rides beside the ladder's bar, which never replaces it" {
  # the ladder's bar travels in fix.guidance; the grant is its own handoff field
  series '[3,2,2]'
  post
  local g
  g="$(jq -c '.guidance' <<<"$output")"
  run --separate-stderr zsh "$SCRIPTS/round-handoff.zsh" write-handoff --work-dir "$WD" < <(jq -n --arg wd "$WD" --argjson g "$g" \
    '{schema: "round-handoff/v1", kind: "fix", trigger: "awaiting-fix", round: 4, tree_id: "t", work_dir: $wd,
      status_file: ($wd + "/s.json"), grant: {rounds: 2, severity_bar: "only Critical blocks"}, guidance: $g,
      rule2_mandatory: false, profile_fix_rules: null, worktree_root: "/r", acceptance_criteria_file: null,
      changelist: ($wd + "/c.json")}')
  [ "$status" -eq 0 ]
  [ "$(jq -r '.grant.severity_bar' "$output")" = 'only Critical blocks' ]
  contains "$(jq -r '.guidance' "$output")" "$BAR"
}

@test "#3615 a Critical and a tool-confirmed red still block under rung 2" {
  series '[3,2,2]'
  post
  contains "$(cat "$WD/guidance-rung-2-reviewers.md")" 'A Critical is never lowered by rung 2'"'"'s guidance'
  contains "$(cat "$WD/guidance-rung-2-reviewers.md")" 'so a tool-confirmed red still blocks.'
  # consolidation reads no rung: the Critical and the decided red both block
  local F="$BATS_TEST_TMPDIR/findings.json"
  jq -n '[{severity: "CRITICAL", dimension: "prose_logic", file: "a.md", line: 3, title: "rule not pinned firmly enough",
           description: "d", reviewer: "r1"},
          {severity: "WARNING", dimension: "contract", file: "b.md", line: 9, title: "MD013 line too long",
           description: "decides: pre-commit run markdownlint --files b.md\nproposed-severity: WARNING", reviewer: "r2", decided: "red"}]' > "$F"
  run --separate-stderr zsh "$SCRIPTS/consolidate-findings.zsh" --findings "$F"
  [ "$status" -eq 0 ]
  [ "$(jq -c '[.blocking[] | .file] | sort' <<<"$output")" = '["a.md","b.md"]' ]
  [ "$(jq -r '.blocking[] | select(.file == "b.md") | .decided' <<<"$output")" = red ]
}

# --- the prose that states it (#3614) ----------------------------------------

@test "the round-boundary shard states where the rung is read and what is passed on" {
  local f="$REPO_ROOT/development/skills/resolve-issue/reference/review-loop/workflow-round.md"
  contains "$(cat "$f")" '**The guidance rung is read at every round boundary after round 1 (#3614).**'
  contains "$(flat "$f")" 'On both launch paths, in every session mode, the party that writes round R'"'"'s launch input first runs `<skill-base-dir>/scripts/post-rung-guidance.zsh --status <status_file> --work-dir <work_dir> --issue <N>` on the loop status round R-1 left.'
  contains "$(flat "$f")" 'Its `guidance`, when not null, leads the launch input'"'"'s `fix.guidance`, so from the round after rung 1 is reached every fix pass carries the rung-1 rule, and from the round after rung 2 is reached its severity bar and scope limit too (#3615).'
  contains "$(flat "$f")" 'At rung 2 it also writes `<work_dir>/guidance-rung-2-reviewers.md`, which the panel brief passes to every reviewer.'
  contains "$(flat "$f")" 'The script posts each rung'"'"'s guidance on the issue once, recorded in the work-dir; on a `comment` of `failed`, relay its stderr line once.'
  contains "$(flat "$f")" 'It never stops the run: a run with budget left goes on to round R.'
  contains "$(flat "$f")" 'Its exit 2 is your own call: fix it. On its exit 1, relay its stderr line and pass no rung line on.'
  local h="$REPO_ROOT/development/skills/resolve-issue/reference/chain-steps/round-handoff.md"
  contains "$(flat "$h")" 'is one string: the guidance rung'"'"'s lines (`workflow-round.md`, #3614), any granted-round guidance'
  local b="$REPO_ROOT/development/skills/resolve-issue/reference/review-loop/briefs/fix.md"
  contains "$(flat "$b")" 'A `guidance` line that begins `Guidance rung 1:` is the review loop'"'"'s own guidance rung (#3614): follow it as guidance within step 3'"'"'s *A fix pass subtracts* as that rule is written. It changes none of that rule'"'"'s bindings, so a surface an acceptance criterion names and a `Decision:` line still win.'
}

@test "the review-loop explanation describes the first rung: its trigger, who is guided and what it says" {
  local d
  d="$(flat "$REPO_ROOT/docs/explanation/review-loop.md")"
  contains "$d" '### The guidance ladder: its first rung'
  contains "$d" 'Rung 1 is reached on the run'"'"'s first reopen: a round with blockers right after a round with none. It is also reached together with rung 2, when a round'"'"'s blocker count fails to fall before any reopen. Once reached, it holds for the rest of the run.'
  contains "$d" 'The fix pass, from the round after the rung is reached on. The reviewers are not told anything new, and the run does not stop: a run with rounds left simply goes on.'
  contains "$d" 'Fix by deleting or narrowing. Add no new arm, flag, option or normative paragraph.'
  contains "$d" 'The run posts that guidance once on the issue, tagged as automatic and naming the round series that reached the rung, so the thread shows why later fixes look the way they do. A resumed run finds the post recorded and does not repeat it. The unattended run'"'"'s self-guided retry (a stuck run'"'"'s one automatic guidance) is unchanged and posts its own, separate comment.'
}

@test "#3615 the panel and fix briefs state what rung 2 passes on" {
  local p="$REPO_ROOT/development/skills/resolve-issue/reference/review-loop/briefs/panel.md"
  contains "$(flat "$p")" 'From round 2 on, when `<work_dir>/guidance-rung-2-reviewers.md` exists, the guidance ladder'"'"'s rung 2 is in force (#3615): end every agent reviewer'"'"'s prompt with the line `Review guidance (guidance rung 2), for findings raised new:`, the line `A carried entry is still accounted for and re-raised at its original severity.` and, below them, that file'"'"'s whole text, verbatim: the severity bar, the scope limit and one `Pinned decision:` line per decision the issue pins.'
  local b="$REPO_ROOT/development/skills/resolve-issue/reference/review-loop/briefs/fix.md"
  contains "$(flat "$b")" 'Lines that begin `Guidance rung 2,` and `Pinned decision:` (#3615) are the bar and the scope limit the reviewers were given. They change none of step 3'"'"'s rules either: every blocker in the changelist is fixed, and only rule 1 parks one. `grant.severity_bar` still applies beside them.'
}

@test "#3615 the review-loop explanation describes the second rung: its triggers, who is guided and what it says" {
  local d
  d="$(flat "$REPO_ROOT/docs/explanation/review-loop.md")"
  contains "$d" '### The guidance ladder: its second rung'
  contains "$d" 'Rung 2 is reached on the run'"'"'s second reopen, or on the first round whose blocker count fails to fall: as many blockers as the round before, or more, when the round before had any.'
  contains "$d" 'The fix pass and every reviewer, from the round after the rung is reached on. The fix pass keeps the first rung'"'"'s rule.'
  contains "$d" 'A severity bar: a finding that says a rule, a remedy or a test is not pinned firmly enough is a Suggestion, unless it names a concrete change in shipped behaviour, something a session or a script would do differently.'
  contains "$d" 'a finding that reopens a decision the issue pins under a `Decision (pinned)` heading is a Suggestion too. The guidance lists those pinned decisions by title; an issue with none gets no list.'
  contains "$d" 'The guidance never lowers a Critical, and it leaves a tool'"'"'s verdict alone, so a finding a tool confirms red still blocks. A human'"'"'s severity bar from a granted round still applies; the ladder'"'"'s bar is added to it.'
}
