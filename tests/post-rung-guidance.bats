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
  # A gh stub: logs its argv and the body file it was given; GH_FAIL=1 fails it.
  printf '%s\n' '#!/usr/bin/env bash' \
    'printf "%s\n" "$*" >> "$GH_LOG"' \
    'while [ $# -gt 0 ]; do if [ "$1" = --body-file ]; then cp "$2" "$GH_LOG.body.$(wc -l < "$GH_LOG" | tr -d " ")"; fi; shift; done' \
    '[ "${GH_FAIL:-0}" = 1 ] && { echo "gh: boom" >&2; exit 1; }' \
    'echo https://github.com/own/name/issues/42#issuecomment-1' \
    'exit 0' > "$BATS_TEST_TMPDIR/bin/gh"
  chmod +x "$BATS_TEST_TMPDIR/bin/gh"
  export PATH="$BATS_TEST_TMPDIR/bin:$PATH"
  RULE='Guidance rung 1: fix by deleting or narrowing. Add no new arm, flag, option or normative paragraph. Where a rule is restated in several places, keep one and point to it from the others.'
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
  [ "$output" = '{"rung":0,"guidance":null,"comment":null}' ]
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
  series '[2,0,1,1]'
  post
  [ "$status" -eq 0 ]
  [ "$(jq -c '[.rung, .comment]' <<<"$output")" = '[2,"recorded"]' ]
  [ "$(jq -r '.guidance' <<<"$output")" = "$RULE" ]
  [ "$(gh_calls)" = 1 ]
}

@test "a run at rung 2 still carries the rung-1 rule, and rung 1 reached with it is posted" {
  series '[3,2,2]'
  post
  [ "$status" -eq 0 ]
  [ "$(jq -c '[.rung, .comment]' <<<"$output")" = '[2,"posted"]' ]
  [ "$(jq -r '.guidance' <<<"$output")" = "$RULE" ]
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

# --- the prose that states it (#3614) ----------------------------------------

@test "the round-boundary shard states where the rung is read and what is passed on" {
  local f="$REPO_ROOT/development/skills/resolve-issue/reference/review-loop/workflow-round.md"
  contains "$(cat "$f")" '**The guidance rung is read at every round boundary after round 1 (#3614).**'
  contains "$(flat "$f")" 'On both launch paths, in every session mode, the party that writes round R'"'"'s launch input first runs `<skill-base-dir>/scripts/post-rung-guidance.zsh --status <status_file> --work-dir <work_dir> --issue <N>` on the loop status round R-1 left.'
  contains "$(flat "$f")" 'Its `guidance`, when not null, is the first line of the launch input'"'"'s `fix.guidance`, so from the round after rung 1 is reached every fix pass carries the rung-1 rule.'
  contains "$(flat "$f")" 'It never stops the run: a run with budget left goes on to round R.'
  contains "$(flat "$f")" 'The script posts that guidance on the issue once, recorded in the work-dir; on a `comment` of `failed`, relay its stderr line once.'
  contains "$(flat "$f")" 'Its exit 2 is your own call: fix it. On its exit 1, relay its stderr line and pass no rung line on.'
  local h="$REPO_ROOT/development/skills/resolve-issue/reference/chain-steps/round-handoff.md"
  contains "$(flat "$h")" 'is one string: the guidance rung'"'"'s line (`workflow-round.md`, #3614), any granted-round guidance'
  local b="$REPO_ROOT/development/skills/resolve-issue/reference/review-loop/briefs/fix.md"
  contains "$(flat "$b")" 'A `guidance` line that begins `Guidance rung 1:` is the review loop'"'"'s own guidance rung (#3614): it makes step 3'"'"'s *A fix pass subtracts* binding this round as that rule is written, rule 1'"'"'s overrides and rule 2'"'"'s two-site case included, so a surface an acceptance criterion names and a `Decision:` line still win.'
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
