#!/usr/bin/env bats
#
# chain-handoff.zsh (#3545): the root's side of each transition in a
# human-started resolve-issue chain is one script call — record a round's
# result, print the round's launch args, prepare the re-dispatched step's
# handoff, resume a granted clean stop, dispatch the next leaf after a merge.
# On any contract mismatch it exits 3, names the reason and writes nothing.
#
# Every refusal the story lists is a case function run twice: against the
# shipped script, where it must refuse with its reason, and against a copy with
# that refusal's one `# guard:<name>` line removed, where the reason must be
# gone (the mutation check, AC 2).

bats_require_minimum_version 1.5.0

load assertions

setup() {
  export HOME="$BATS_TEST_TMPDIR/home"  # the user-level telemetry default stays out of the real ~/.claude (#1972)
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  SCRIPT="$REPO_ROOT/development/skills/resolve-issue/scripts/chain-handoff.zsh"
  CHAIN_RESULT="$REPO_ROOT/development/skills/refine-issue/scripts/chain-result.zsh"
  D="$BATS_TEST_TMPDIR"
  SCR="$D/scratch"; WD="$D/work"
  mkdir -p "$SCR" "$WD" "$D/bin"
  # gh: `pr view` answers from $D/pr.json; every call is logged.
  printf '%s\n' '#!/bin/sh' \
    'printf "%s\n" "$*" >> "$GH_LOG"' \
    'if [ "$1 $2" = "pr view" ]; then cat "$PR_JSON"; exit $?; fi' \
    'exit 0' > "$D/bin/gh"
  chmod +x "$D/bin/gh"
  export PATH="$D/bin:$PATH" GH_LOG="$D/gh.log" PR_JSON="$D/pr.json"
  : > "$GH_LOG"
}

# --- fixtures --------------------------------------------------------------------
NONE='{}'

handoff() {  # [jq object to merge] -> $SCR/step-3545-handoff.json
  jq -n --arg s "$SCR" --argjson over "${1:-$NONE}" \
    '{schema: "step-handoff/v1", issue: 3545, chained_from: 3545, origin: "human",
      scratch_dir: $s, answers: [], kind: "issue", parent_run_id: "resolve-issue-1797006204-6ce3",
      start_at: "0a", risk: null, after: null, resume: null} + $over' > "$SCR/step-3545-handoff.json"
}
launch() {  # <R> [jq object to merge] -> $WD/round-<R>-launch.json
  jq -n --argjson r "$1" --arg w "$WD" --argjson over "${2:-$NONE}" \
    '{round: $r, skill_base_dir: "/opt/skills/resolve-issue", work_dir: $w,
      status_file: "/home/dev/.claude/resolve-issue/3545/status.json", worktree_root: "/home/dev/src/plugins",
      tree_id: "4b825dc642cb6eb9a060e54bf8d69288fbee4904", panel_handoff: ($w + "/handoff-\($r)-panel.json"),
      gate: {dir: ($w + "/gate-\($r)"), kind: "run-gate"}, held_gate_attest: null,
      loop_argv: (["resolve-story-loop.zsh", "--work-dir", $w]
        + if $r == 1 then ["--t0", "1797006200"] else ["--resume"] end), resume_from: null} + $over' > "$WD/round-$1-launch.json"
}
result_doc() {  # <R> [jq object to merge] -> a round result on stdout
  jq -cn --argjson r "$1" --argjson over "${2:-$NONE}" \
    '{round: $r, clean: true, stopped_at: null, failed_steps: [], gate: null,
      loop: {status: "AWAITING_FIX"}, outcomes: {}, verdicts: {},
      open_decisions: [{id: "d1", question: "Should a parked blocker carry into the next round?",
        options: ["carry it", "drop it"], recommendation: "carry it", blocks: []}],
      notices: [], steps: []} + $over'
}
result_file() {  # <R> [over] -> $WD/round-<R>-result.json
  result_doc "$@" > "$WD/round-$1-result.json"
}
rr_verdict() {  # <R> [over] -> $SCR/step-3545-verdict.json, the step's round-requested
  jq -n --argjson r "$1" --arg l "$WD/round-$1-launch.json" --argjson over "${2:-$NONE}" \
    '{schema: "step-verdict/v1", issue: 3545, verdict: "round-requested", follow_ups: [],
      run_id: "resolve-issue-1797006222-3419", round: $r, launch_input: $l} + $over' > "$SCR/step-3545-verdict.json"
}
answers() {  # <jq array> -> $D/answers.json
  printf '%s' "$1" > "$D/answers.json"
}
GOOD_ANSWER='[{"question":"Should a parked blocker carry into the next round?","kind":"intent","answer":"drop it"}]'

clean_stop_verdict() {  # [over] -> the step's clean-stop verdict, with its work-dir and status file
  mkdir -p "$D/cs"
  printf '%s' '{"status":"BUDGET_EXHAUSTED","max_rounds":5,"effective_max_rounds":5}' > "$D/cs/status.json"
  jq -n --arg w "$D/cs" --argjson over "${1:-$NONE}" \
    '{schema: "step-verdict/v1", issue: 3545, verdict: "stopped", cause: "clean-stop", follow_ups: [],
      reason: "clean stop at round 5", escalation: {status: "BUDGET_EXHAUSTED", trigger: ["flat"], trend: "flat",
      carried_blockers: [], proposal: {recommend: "grant", add: 3, guidance: null},
      work_dir: $w, status_file: ($w + "/status.json")}} + $over' > "$SCR/step-3545-verdict.json"
}
done_verdict() {  # [over] -> child 3545's done verdict for PR 3600
  jq -n --argjson over "${1:-$NONE}" \
    '{schema: "step-verdict/v1", issue: 3545, verdict: "done", pr: 3600, follow_ups: []} + $over' \
    > "$SCR/step-3545-verdict.json"
}
merged_pr() {
  printf '%s' '{"state":"MERGED","mergeCommit":{"oid":"9f1c2d3e4b5a69788796a5b4c3d2e1f00a1b2c3d"}}' > "$PR_JSON"
}

# A snapshot of every file under the scratch and work dirs, contents included,
# to show a refusal wrote nothing.
snapshot() { (cd "$D" && find scratch work cs -type f 2>/dev/null | LC_ALL=C sort | while read -r f; do printf '%s ' "$f"; cksum < "$f"; done); }

# --- the refusal cases, each run against a given script ---------------------------
#
# Each sets up its fixture, runs the script under `run --separate-stderr`, and
# leaves the snapshot taken before the run in $BEFORE.

case_round_mismatch_result() {  # <script>
  launch 2; result_doc 1 > "$D/task-output.json"
  BEFORE="$(snapshot)"
  run --separate-stderr zsh "$1" record-result --launch "$WD/round-2-launch.json" --from "$D/task-output.json"
}
case_result_exists() {
  launch 2; result_file 2
  BEFORE="$(snapshot)"
  run --separate-stderr zsh "$1" launch-args --launch "$WD/round-2-launch.json"
}
case_t0_after_round_1() {
  launch 2; jq '.loop_argv += ["--t0", "1797006200"]' "$WD/round-2-launch.json" > "$D/l.json" && mv "$D/l.json" "$WD/round-2-launch.json"
  BEFORE="$(snapshot)"
  run --separate-stderr zsh "$1" launch-args --launch "$WD/round-2-launch.json"
}
case_resume_after_round_1() {
  launch 2; jq '.loop_argv -= ["--resume"]' "$WD/round-2-launch.json" > "$D/l.json" && mv "$D/l.json" "$WD/round-2-launch.json"
  BEFORE="$(snapshot)"
  run --separate-stderr zsh "$1" launch-args --launch "$WD/round-2-launch.json"
}
case_round_mismatch_step() {
  handoff; launch 2; rr_verdict 2; result_doc 1 > "$WD/round-2-result.json"
  BEFORE="$(snapshot)"
  run --separate-stderr zsh "$1" prepare-step --handoff "$SCR/step-3545-handoff.json" --result "$WD/round-2-result.json"
}
case_stale_verdict() {
  handoff; launch 2; result_file 2; rr_verdict 1
  BEFORE="$(snapshot)"
  run --separate-stderr zsh "$1" prepare-step --handoff "$SCR/step-3545-handoff.json" --result "$WD/round-2-result.json"
}
case_no_kind() {
  handoff; launch 2; result_file 2; rr_verdict 2
  answers '[{"question":"Should a parked blocker carry into the next round?","answer":"drop it"}]'
  BEFORE="$(snapshot)"
  run --separate-stderr zsh "$1" prepare-step --handoff "$SCR/step-3545-handoff.json" \
    --result "$WD/round-2-result.json" --answers "$D/answers.json"
}
case_unknown_question() {
  handoff; launch 2; result_file 2; rr_verdict 2
  answers '[{"question":"Should a parked blocker carry into the next round","kind":"intent","answer":"drop it"}]'
  BEFORE="$(snapshot)"
  run --separate-stderr zsh "$1" prepare-step --handoff "$SCR/step-3545-handoff.json" \
    --result "$WD/round-2-result.json" --answers "$D/answers.json"
}
case_carried_answer() {
  handoff; launch 2; result_file 2; rr_verdict 2
  printf '%s' '[{"question":"Should a parked blocker carry into the next round?","kind":"intent","choice":"drop it"}]' \
    > "$WD/decisions-asked.json"
  answers "$GOOD_ANSWER"
  BEFORE="$(snapshot)"
  run --separate-stderr zsh "$1" prepare-step --handoff "$SCR/step-3545-handoff.json" \
    --result "$WD/round-2-result.json" --answers "$D/answers.json"
}
case_stale_verdict_clean_stop() {
  handoff; launch 2; rr_verdict 2; clean_stop_verdict; rr_verdict 2
  BEFORE="$(snapshot)"
  run --separate-stderr zsh "$1" resume-clean-stop --handoff "$SCR/step-3545-handoff.json"
}
case_stale_verdict_next_leaf() {
  handoff; merged_pr; clean_stop_verdict
  BEFORE="$(snapshot)"
  run --separate-stderr zsh "$1" next-leaf --handoff "$SCR/step-3545-handoff.json" --issue 3546
}
case_not_merged() {
  handoff; done_verdict
  printf '%s' '{"state":"OPEN","mergeCommit":null}' > "$PR_JSON"
  BEFORE="$(snapshot)"
  run --separate-stderr zsh "$1" next-leaf --handoff "$SCR/step-3545-handoff.json" --issue 3546
}

# guard name | case function | the reason the guard prints
GUARDS=(
  "round-mismatch-result|case_round_mismatch_result|round mismatch"
  "result-exists|case_result_exists|already ran"
  "t0-after-round-1|case_t0_after_round_1|carries --t0"
  "resume-after-round-1|case_resume_after_round_1|lacks --resume"
  "round-mismatch-step|case_round_mismatch_step|round mismatch"
  "stale-verdict|case_stale_verdict|stale verdict"
  "no-kind|case_no_kind|has no kind"
  "unknown-question|case_unknown_question|matches no open decision"
  "carried-answer|case_carried_answer|carried over"
  "stale-verdict-clean-stop|case_stale_verdict_clean_stop|stale verdict"
  "stale-verdict-next-leaf|case_stale_verdict_next_leaf|stale verdict"
  "not-merged|case_not_merged|is not merged"
)

refused() {  # <reason>: the last run refused with exit 3, that reason, nothing written
  [ "$status" -eq 3 ] || { echo "exit $status, not 3: $stderr"; return 1; }
  [ -z "$output" ] || { echo "printed on a refusal: $output"; return 1; }
  contains "$stderr" "chain-handoff: " || return 1
  contains "$stderr" "$1" || return 1
  [ "$(snapshot)" = "$BEFORE" ] || { echo "a refusal wrote: $(snapshot)"; return 1; }
}

# --- record-result -----------------------------------------------------------------

@test "record-result unwraps the Workflow task's output file and writes round-<R>-result.json" {
  launch 2
  jq -n --argjson r "$(result_doc 2)" '{status: "completed", result: $r}' > "$D/task-output.json"
  run -0 --separate-stderr zsh "$SCRIPT" record-result --launch "$WD/round-2-launch.json" --from "$D/task-output.json"
  [ "$output" = "$WD/round-2-result.json" ]
  [ "$(jq -cS . "$WD/round-2-result.json")" = "$(result_doc 2 | jq -cS .)" ]
}

@test "record-result reads a result held as a JSON string, and the bare result itself" {
  launch 3
  jq -n --arg r "$(result_doc 3)" '{result: $r}' > "$D/task-output.json"
  run -0 zsh "$SCRIPT" record-result --launch "$WD/round-3-launch.json" --from "$D/task-output.json"
  [ "$(jq -r '.round, .clean' "$WD/round-3-result.json" | tr '\n' ' ')" = "3 true " ]
  launch 4; result_doc 4 > "$D/bare.json"
  run -0 zsh "$SCRIPT" record-result --launch "$WD/round-4-launch.json" --from "$D/bare.json"
  [ "$(jq -r '.round' "$WD/round-4-result.json")" = 4 ]
}

@test "record-result refuses a round mismatch and writes nothing" {
  case_round_mismatch_result "$SCRIPT"
  refused "round mismatch: the result is round 1, the launch input round 2"
  [ ! -e "$WD/round-2-result.json" ]
}

@test "record-result refuses a result missing a field the round workflow returns" {
  launch 2; result_doc 2 | jq -c 'del(.clean)' > "$D/task-output.json"
  BEFORE="$(snapshot)"
  run --separate-stderr zsh "$SCRIPT" record-result --launch "$WD/round-2-launch.json" --from "$D/task-output.json"
  refused "the result has no boolean clean"
}

@test "record-result --launch-error writes the launch failure document, even from an unreadable launch input" {
  printf 'not json' > "$WD/round-2-launch.json"
  run -0 zsh "$SCRIPT" record-result --launch "$WD/round-2-launch.json" --launch-error "the workflow threw: no args"
  [ "$(jq -cS . "$WD/round-2-result.json")" = \
    '{"clean":false,"error":"the workflow threw: no args","failed_steps":["launch"],"open_decisions":[],"round":2,"stopped_at":"launch"}' ]
}

@test "record-result accepts the same result twice and refuses a different one" {
  launch 2; result_doc 2 > "$D/r.json"
  run -0 zsh "$SCRIPT" record-result --launch "$WD/round-2-launch.json" --from "$D/r.json"
  run -0 zsh "$SCRIPT" record-result --launch "$WD/round-2-launch.json" --from "$D/r.json"
  result_doc 2 '{"clean":false}' > "$D/r2.json"
  BEFORE="$(snapshot)"
  run --separate-stderr zsh "$SCRIPT" record-result --launch "$WD/round-2-launch.json" --from "$D/r2.json"
  refused "round 2 already has a different result"
}

@test "record-result needs exactly one of --from and --launch-error" {
  launch 2; result_doc 2 > "$D/r.json"
  run -2 --separate-stderr zsh "$SCRIPT" record-result --launch "$WD/round-2-launch.json" --from "$D/r.json" --launch-error x
  contains "$stderr" "exactly one of --from and --launch-error"
  run -2 --separate-stderr zsh "$SCRIPT" record-result --launch "$WD/round-2-launch.json"
  contains "$stderr" "exactly one of --from and --launch-error"
}

# --- launch-args -------------------------------------------------------------------

@test "launch-args prints the launch input unchanged and writes nothing" {
  launch 2
  BEFORE="$(snapshot)"
  run -0 --separate-stderr zsh "$SCRIPT" launch-args --launch "$WD/round-2-launch.json"
  [ "$(jq -cS . <<< "$output")" = "$(jq -cS . "$WD/round-2-launch.json")" ]
  [ "$(snapshot)" = "$BEFORE" ]
}

@test "launch-args --resume-from sets resume_from, and loop needs gate null" {
  launch 2
  run -0 zsh "$SCRIPT" launch-args --launch "$WD/round-2-launch.json" --resume-from panel
  [ "$(jq -r '.resume_from' <<< "$output")" = panel ]
  BEFORE="$(snapshot)"
  run --separate-stderr zsh "$SCRIPT" launch-args --launch "$WD/round-2-launch.json" --resume-from loop
  refused "--resume-from loop needs the launch input's gate null"
  launch 2 '{"gate":null}'
  run -0 zsh "$SCRIPT" launch-args --launch "$WD/round-2-launch.json" --resume-from loop
  [ "$(jq -c '[.resume_from, .gate]' <<< "$output")" = '["loop",null]' ]
}

@test "launch-args refuses a round whose result exists" {
  case_result_exists "$SCRIPT"
  refused "round 2 already ran"
}

@test "launch-args refuses a launch input that fails the workflow's args check" {
  launch 2 '{"round":3}'
  BEFORE="$(snapshot)"
  run --separate-stderr zsh "$SCRIPT" launch-args --launch "$WD/round-2-launch.json"
  refused "round is not 2, its file name's"
  launch 2 '{"loop_argv":[]}'
  BEFORE="$(snapshot)"
  run --separate-stderr zsh "$SCRIPT" launch-args --launch "$WD/round-2-launch.json"
  refused "loop_argv is not a non-empty array of strings"
}

@test "launch-args refuses a round after round 1 whose loop_argv carries --t0, naming the flag (#3843)" {
  case_t0_after_round_1 "$SCRIPT"
  refused "round 2's loop_argv carries --t0, which is round 1's fresh start only: drop it"
}

@test "launch-args refuses a round after round 1 whose loop_argv lacks --resume, naming the flag (#3843)" {
  case_resume_after_round_1 "$SCRIPT"
  refused "round 2's loop_argv lacks --resume: every round after round 1 resumes the loop"
  launch 3 '{"loop_argv":["resolve-story-loop.zsh","--t0","1797006200"]}'
  BEFORE="$(snapshot)"
  run --separate-stderr zsh "$SCRIPT" launch-args --launch "$WD/round-3-launch.json"
  refused "round 3's loop_argv carries --t0"
}

@test "launch-args accepts round 1 with --t0 and no --resume, and a later round with --resume and no --t0 (#3843)" {
  launch 1
  [ "$(jq -c '.loop_argv[3:]' "$WD/round-1-launch.json")" = '["--t0","1797006200"]' ]
  run -0 --separate-stderr zsh "$SCRIPT" launch-args --launch "$WD/round-1-launch.json"
  [ "$(jq -cS . <<< "$output")" = "$(jq -cS . "$WD/round-1-launch.json")" ]
  launch 3
  [ "$(jq -c '.loop_argv[3:]' "$WD/round-3-launch.json")" = '["--resume"]' ]
  run -0 --separate-stderr zsh "$SCRIPT" launch-args --launch "$WD/round-3-launch.json"
  [ "$(jq -cS . <<< "$output")" = "$(jq -cS . "$WD/round-3-launch.json")" ]
}

# --- prepare-step ------------------------------------------------------------------

@test "prepare-step points resume at the result, replaces answers and moves the verdict aside" {
  handoff '{"answers":[{"issue":3545,"question":"An earlier round'"'"'s question?","kind":"gap","answer":"yes"}]}'
  launch 2; result_file 2; rr_verdict 2; answers "$GOOD_ANSWER"
  run -0 --separate-stderr zsh "$SCRIPT" prepare-step --handoff "$SCR/step-3545-handoff.json" \
    --result "$WD/round-2-result.json" --answers "$D/answers.json"
  [ "$output" = "$SCR/step-3545-handoff.json" ]
  [ "$(jq -r '.resume' "$SCR/step-3545-handoff.json")" = "$WD/round-2-result.json" ]
  [ "$(jq -c '.answers' "$SCR/step-3545-handoff.json")" = \
    '[{"issue":3545,"question":"Should a parked blocker carry into the next round?","kind":"intent","answer":"drop it"}]' ]
  [ "$(jq -c '[.start_at, .after, .parent_run_id]' "$SCR/step-3545-handoff.json")" = '["0a",null,"resolve-issue-1797006204-6ce3"]' ]
  run -0 zsh "$CHAIN_RESULT" read-handoff --file "$SCR/step-3545-handoff.json"
  [ ! -e "$SCR/step-3545-verdict.json" ]
  [ "$(jq -r '.verdict, .round' "$SCR/step-3545-verdict.round-2.json" | tr '\n' ' ')" = "round-requested 2 " ]
}

@test "prepare-step with no --answers leaves answers empty" {
  handoff '{"answers":[{"issue":3545,"question":"Old?","kind":"gap","answer":"yes"}]}'
  launch 2; result_file 2; rr_verdict 2
  run -0 zsh "$SCRIPT" prepare-step --handoff "$SCR/step-3545-handoff.json" --result "$WD/round-2-result.json"
  [ "$(jq -c '.answers' "$SCR/step-3545-handoff.json")" = '[]' ]
}

@test "prepare-step refuses a result whose round disagrees with its file name" {
  case_round_mismatch_step "$SCRIPT"
  refused "round mismatch"
}

@test "prepare-step refuses a stale verdict: an earlier round's, or not round-requested" {
  case_stale_verdict "$SCRIPT"
  refused "stale verdict $SCR/step-3545-verdict.json: it asked for round 1, not round 2"
  done_verdict
  BEFORE="$(snapshot)"
  run --separate-stderr zsh "$SCRIPT" prepare-step --handoff "$SCR/step-3545-handoff.json" --result "$WD/round-2-result.json"
  refused "it is done, not round-requested"
}

@test "prepare-step refuses an answer with no kind" {
  case_no_kind "$SCRIPT"
  refused "answers[0] has no kind"
}

@test "prepare-step refuses an answer whose question is not an open decision's, verbatim" {
  case_unknown_question "$SCRIPT"
  refused "answers[0]'s question matches no open decision of round 2"
}

@test "prepare-step refuses an answer carried over from an earlier round" {
  case_carried_answer "$SCRIPT"
  refused "answers[0] is carried over"
}

@test "prepare-step refuses an answer for another issue and two answers to one question" {
  handoff; launch 2; result_file 2; rr_verdict 2
  answers '[{"issue":3546,"question":"Should a parked blocker carry into the next round?","kind":"intent","answer":"drop it"}]'
  BEFORE="$(snapshot)"
  run --separate-stderr zsh "$SCRIPT" prepare-step --handoff "$SCR/step-3545-handoff.json" \
    --result "$WD/round-2-result.json" --answers "$D/answers.json"
  refused "answers[0] is for issue 3546, not 3545"
  answers "$(jq -c '. + .' <<< "$GOOD_ANSWER")"
  run --separate-stderr zsh "$SCRIPT" prepare-step --handoff "$SCR/step-3545-handoff.json" \
    --result "$WD/round-2-result.json" --answers "$D/answers.json"
  refused "two answers name the same question"
}

@test "prepare-step refuses a handoff that is not an issue step's" {
  handoff '{"kind":"refinement"}'; launch 2; result_file 2; rr_verdict 2
  BEFORE="$(snapshot)"
  run --separate-stderr zsh "$SCRIPT" prepare-step --handoff "$SCR/step-3545-handoff.json" --result "$WD/round-2-result.json"
  refused "the handoff is not an issue step's"
}

# --- resume-clean-stop -------------------------------------------------------------

@test "resume-clean-stop records the grant, removes the label and rewrites the handoff" {
  handoff '{"start_at":"1","after":"0123456789abcdef0123456789abcdef01234567","answers":[{"issue":3545,"question":"Old?","kind":"gap","answer":"yes"}]}'
  clean_stop_verdict
  run -0 --separate-stderr zsh "$SCRIPT" resume-clean-stop --handoff "$SCR/step-3545-handoff.json"
  [ "$output" = "$SCR/step-3545-handoff.json" ]
  [ "$(jq -c '[.resume, .start_at, .after, .answers]' "$SCR/step-3545-handoff.json")" = '["clean_stop","0a",null,[]]' ]
  [ "$(cat "$D/cs/.max-rounds")" = 8 ]
  contains "$(cat "$GH_LOG")" "issue edit 3545 --remove-label needs-human-decision"
  [ ! -e "$SCR/step-3545-verdict.json" ]
  [ "$(jq -r '.cause' "$SCR/step-3545-verdict.clean-stop.json")" = clean-stop ]
}

@test "resume-clean-stop refuses a verdict that is not a clean stop: no grant, no label" {
  case_stale_verdict_clean_stop "$SCRIPT"
  refused "stale verdict"
  clean_stop_verdict '{"cause":"tooling"}'
  BEFORE="$(snapshot)"
  run --separate-stderr zsh "$SCRIPT" resume-clean-stop --handoff "$SCR/step-3545-handoff.json"
  refused "it is stopped with cause tooling, not a clean stop"
  [ ! -e "$D/cs/.max-rounds" ]
  [ ! -s "$GH_LOG" ]
}

@test "resume-clean-stop refuses when record-grant.zsh does not record the grant: no label, verdict in place" {
  handoff
  clean_stop_verdict
  printf '%s' '{}' > "$D/cs/status.json"  # no usable max_rounds: record-grant.zsh exits 1
  BEFORE="$(snapshot)"
  run --separate-stderr zsh "$SCRIPT" resume-clean-stop --handoff "$SCR/step-3545-handoff.json"
  refused "record-grant.zsh refused the grant"
  [ ! -e "$D/cs/.max-rounds" ]
  [ ! -s "$GH_LOG" ]
  [ -f "$SCR/step-3545-verdict.json" ]
}

# --- next-leaf ---------------------------------------------------------------------

@test "next-leaf writes the next child's handoff with after set to the merge commit" {
  handoff '{"chained_from":3441,"risk":"elevated","resume":"/x/round-2-result.json"}'
  done_verdict; merged_pr
  printf '%s' '{"schema":"step-verdict/v1","issue":3546,"verdict":"stopped"}' > "$SCR/step-3546-verdict.json"
  run -0 --separate-stderr zsh "$SCRIPT" next-leaf --handoff "$SCR/step-3545-handoff.json" --issue 3546
  [ "$output" = "$SCR/step-3546-handoff.json" ]
  [ "$(jq -c '[.issue, .chained_from, .after, .start_at, .risk, .resume, .answers]' "$SCR/step-3546-handoff.json")" = \
    '[3546,3441,"9f1c2d3e4b5a69788796a5b4c3d2e1f00a1b2c3d","0a",null,null,[]]' ]
  run -0 zsh "$CHAIN_RESULT" read-handoff --file "$SCR/step-3546-handoff.json"
  [ ! -e "$SCR/step-3546-verdict.json" ]
  [ -e "$SCR/step-3546-verdict.before-3545.json" ]
  contains "$(cat "$GH_LOG")" "pr view 3600 --json state,mergeCommit"
}

@test "next-leaf refuses a predecessor whose verdict is not done" {
  case_stale_verdict_next_leaf "$SCRIPT"
  refused "stale verdict"
  [ ! -e "$SCR/step-3546-handoff.json" ]
}

@test "next-leaf refuses a predecessor whose PR is not merged" {
  case_not_merged "$SCRIPT"
  refused "PR #3600 of child 3545 is not merged: OPEN"
  [ ! -e "$SCR/step-3546-handoff.json" ]
}

# --- usage -------------------------------------------------------------------------

@test "an unknown subcommand or flag, or a repeated flag, is exit 2" {
  run -2 --separate-stderr zsh "$SCRIPT"
  contains "$stderr" "usage: chain-handoff.zsh record-result"
  run -0 --separate-stderr zsh "$SCRIPT" --help
  contains "$stderr" "exit 0 done, 2 usage, 3 contract refusal (nothing written), 1 internal."
  run -2 --separate-stderr zsh "$SCRIPT" relaunch
  contains "$stderr" "unknown subcommand: relaunch"
  run -2 --separate-stderr zsh "$SCRIPT" next-leaf --handoff /a --pr 1
  contains "$stderr" "unknown argument for next-leaf: --pr"
  run -2 --separate-stderr zsh "$SCRIPT" next-leaf --handoff /a --handoff /b --issue 2
  contains "$stderr" "--handoff given twice"
}

# --- the mutation check (AC 2) ------------------------------------------------------

@test "MUTATION: each refusal's case refuses with the shipped script, and stops once its guard line is cut" {
  local m="$D/m/development/skills"
  mkdir -p "$m/resolve-issue/scripts"
  ln -s "$REPO_ROOT/development/skills/refine-issue" "$m/refine-issue"
  ln -s "$REPO_ROOT/development/skills/resolve-issue/scripts/record-grant.zsh" "$m/resolve-issue/scripts/record-grant.zsh"
  local entry name fn why n
  for entry in "${GUARDS[@]}"; do
    IFS='|' read -r name fn why <<< "$entry"
    n="$(grep -c "# guard:$name\$" "$SCRIPT")"
    [ "$n" -eq 1 ] || { echo "guard:$name tags $n lines, not 1"; return 1; }
    rm -rf "$SCR" "$WD" "$D/cs"; mkdir -p "$SCR" "$WD"; : > "$GH_LOG"
    "$fn" "$SCRIPT"
    refused "$why" || { echo "the shipped script did not refuse $name"; return 1; }
    grep -v "# guard:$name\$" "$SCRIPT" > "$m/resolve-issue/scripts/chain-handoff.zsh"
    rm -rf "$SCR" "$WD" "$D/cs"; mkdir -p "$SCR" "$WD"; : > "$GH_LOG"
    "$fn" "$m/resolve-issue/scripts/chain-handoff.zsh"
    if [ "$status" -eq 3 ] && [ -n "$stderr" ] && [ -z "${stderr##*"$why"*}" ]; then
      echo "guard:$name cut, and its case still refused with '$why': $stderr"; return 1
    fi
  done
}

# --- the root's docs call the script (AC 3) -------------------------------------------

REF="development/skills/resolve-issue/reference"
ROOT_DOCS=("$REF/chain-steps/round-handoff.md" "$REF/chain-steps.md" "$REF/escalation.md")

flat() { tr '\n' ' ' < "$1" | tr -s ' '; }

@test "round-handoff.md, chain-steps.md and escalation.md name the script's call for each transition" {
  local h c e
  h="$(flat "$REPO_ROOT/$REF/chain-steps/round-handoff.md")"
  c="$(flat "$REPO_ROOT/$REF/chain-steps.md")"
  e="$(flat "$REPO_ROOT/$REF/escalation.md")"
  contains "$h" 'the `args` are what `launch-args --launch <launch input>` prints, the result is written by `record-result --launch <launch input> --from <the Workflow task'"'"'s output file>`, and the failure document by `record-result --launch <launch input> --launch-error <message>`.'
  contains "$h" 'Each of these is one `scripts/chain-handoff.zsh` call (#3545), which checks its input and, on its exit 3, writes nothing and names why:'
  contains "$h" 'A `--from` refusal, a round mismatch included, is a launch that returned no usable result: its reason is the `--launch-error` message. So is every `launch-args` refusal but the one for a result that already exists. When the `--launch-error` call itself exits non-zero, the root takes the arms `chain-steps.md` gives a step that still writes no valid verdict.'
  contains "$h" '`scripts/chain-handoff.zsh prepare-step --handoff <scratch_dir>/step-<N>-handoff.json --result <the result'"'"'s path> --answers <a file holding step 3'"'"'s answers as a JSON array>` writes that handoff, replacing `answers`, and moves the step'"'"'s old verdict file aside.'
  contains "$h" 'Its exit 3 writes nothing: it refuses a verdict other than the `round-requested` that asked for this round, an answer with no `kind`, one whose `question` is no open decision'"'"'s verbatim, and one a decisions file already names. On an answer refusal the root corrects the answers file from step 3'"'"'s entries and calls again. On any other it reports the reason, dispatches nothing and takes the arms `chain-steps.md` gives a step that still writes no valid verdict.'
  contains "$c" 'The root writes that handoff with `scripts/chain-handoff.zsh next-leaf --handoff <the earlier child'"'"'s handoff> --issue <N>` (#3545), which takes `after` from the earlier child'"'"'s `done` PR and, on its exit 3, writes nothing: that PR is not merged or its verdict is not `done`. The earlier child is the chain'"'"'s last child that is `done` with its PR merged; with none, `after` is `null` and the root makes no call. On exit 3 the root waits for the merge as E3 does and calls again; a PR that stays unmerged parks the children that depend on it. A `start_at: "1"` handoff is never `next-leaf`'"'"'s.'
  contains "$c" 'A `scripts/chain-handoff.zsh` call needs that file in place and moves it aside itself: the root deletes nothing before one.'
  contains "$e" 'Then run `"<skill-base-dir>/scripts/chain-handoff.zsh" resume-clean-stop --handoff <scratch_dir>/step-<N>-handoff.json` (#3545).'
  contains "$e" 'Its exit 3 writes nothing: the verdict is not this clean stop, the kept state is gone, or `record-grant.zsh` did not record the grant. Report its reason, dispatch nothing, and take the `stopped` arm as **Stop** does.'
  contains "$e" 'Any other non-zero exit is a tooling failure that may leave the handoff unwritten: report it, dispatch nothing, and take the `stopped` arm the same way. Only on its exit 0 dispatch a fresh issue step.'
  lacks "$e" 'Otherwise dispatch a fresh issue step.'
  # every subcommand the docs name is one the script dispatches
  local sub
  for sub in record-result launch-args prepare-step resume-clean-stop next-leaf; do
    contains "$(cat "$SCRIPT")" "  $sub)"
  done
}

# A line that rewrites a handoff by hand: jq beside a handoff, or a redirect
# into one.
hand_rewrites() {  # <file>... -> the offending lines; status 0 when there are none
  local hits
  hits="$(grep -nE 'jq.*handoff|handoff.*jq|(^|[[:space:]])>>?[[:space:]]*[^ ]*step-<N>-handoff\.json' "$@" || true)"
  [ -z "$hits" ] || { echo "$hits"; return 1; }
}

@test "#3843 resolve-step.md and round-handoff.md give a later round's loop_argv --resume and no --t0" {
  contains "$(flat "$REPO_ROOT/development/agents/resolve-step.md")" \
    "Write every round's loop_argv afresh, never copied from round 1's: after round 1 it carries --resume and no --t0, since --t0 is round 1's fresh start only, and chain-handoff.zsh launch-args refuses any other (#3843)."
  contains "$(flat "$REPO_ROOT/$REF/chain-steps/round-handoff.md")" \
    'its `loop_argv` holding `--resume` and no `--t0` after round 1 (#3843)'
}

@test "no hand-written jq rewrite of a handoff is left in the root docs" {
  cd "$REPO_ROOT"
  hand_rewrites "${ROOT_DOCS[@]}"
}

@test "MUTATION: the hand-rewrite sweep catches a jq handoff rewrite put back" {
  cp "$REPO_ROOT/$REF/chain-steps.md" "$D/c.md"
  printf '%s\n' "jq '.resume = \$r' <scratch_dir>/step-<N>-handoff.json > <scratch_dir>/step-<N>-handoff.json" >> "$D/c.md"
  run hand_rewrites "$D/c.md"
  [ "$status" -eq 1 ]
  contains "$output" "step-<N>-handoff.json"
}
