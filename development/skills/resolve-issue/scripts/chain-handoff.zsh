#!/usr/bin/env zsh
# chain-handoff.zsh — the root's side of each transition in a human-started
# /development:resolve-issue chain (#3545, follow-up of epic #3441).
#
# In a human-started run the root carries a step's run from one dispatch to the
# next: it launches the review round a step hands over, records the round's
# result, rewrites the step's handoff and dispatches a fresh step. Done by hand
# with ad-hoc jq, each transition is six to eight shell actions, and every one
# of them was got wrong at least once: the wrong round's result in `resume`, a
# stale verdict read as fresh, answers carried into the next round, an answer
# with no `kind` or a `question` that is not the open decision's text. Each
# transition is one call here instead, and every input and output is checked
# against its contract before anything is written.
#
# The contracts are the ones reference/chain-steps.md and its round hand-off
# shard name: step-handoff/v1 (read back through
# refine-issue/scripts/chain-result.zsh read-handoff, the one validator), the
# step-verdict/v1 values a transition consumes, and the round result
# workflows/review-round.js returns. This script changes none of them.
#
# Subcommands (every path absolute):
#
#   record-result --launch <work_dir>/round-<R>-launch.json
#                 (--from <file> | --launch-error <message>)
#     Write <work_dir>/round-<R>-result.json and print its path. --from is the
#     Workflow task's output file or the result itself: a document whose
#     `result` is the round's result (an object, or a JSON string holding one)
#     is unwrapped. The result needs round, clean, stopped_at, failed_steps
#     and open_decisions, each open decision a `question`, and its round must
#     equal the launch input's. --launch-error writes the launch failure
#     document instead, {round, clean: false, stopped_at: "launch",
#     failed_steps: ["launch"], open_decisions: [], error}, and needs no
#     readable launch input: R and the work-dir come from the path. A result
#     file already there is refused unless it holds the same document.
#
#   launch-args --launch <work_dir>/round-<R>-launch.json [--resume-from STEP]
#     Print the launch input as the Workflow tool's `args`, after checking
#     its fields and that it sits in its work_dir. --resume-from (panel, decide, risk or loop)
#     sets its resume_from; loop needs gate null. On a round after round 1,
#     loop_argv must carry --resume and no --t0 (#3843): --t0 is round 1's
#     fresh start only, and a later round resumes the loop. Refused when the
#     round's result already exists: that round ran. Writes nothing.
#
#   prepare-step --handoff <scratch_dir>/step-<N>-handoff.json
#                --result <work_dir>/round-<R>-result.json [--answers <file>]
#     Rewrite the step's handoff for its re-dispatch and print its path:
#     resume is the result's path and answers is REPLACED by --answers (a JSON
#     array; [] without the flag). Each answer is {question, kind, answer} and
#     may carry issue, which must be N: question is an open decision's
#     question in the result, verbatim, and names no entry of the work-dir's
#     decisions-asked.json or decisions-taken.json (that would be an answer
#     carried over from an earlier round); kind is intent, gap or
#     implementation. The step's verdict must be the round-requested verdict
#     that asked for this round; it is moved aside, never deleted, to
#     step-<N>-verdict.round-<R>.json.
#
#   resume-clean-stop --handoff <scratch_dir>/step-<N>-handoff.json
#     After a human's grant on a step's clean stop: the step's verdict must be
#     stopped with cause clean-stop. Record the grant of 3 rounds with
#     record-grant.zsh on the verdict's escalation work_dir and status_file,
#     remove the needs-human-decision label, move the verdict aside to
#     step-<N>-verdict.clean-stop.json and rewrite the handoff with resume
#     "clean_stop", start_at "0a", after null and answers []. Prints its path.
#
#   next-leaf --handoff <scratch_dir>/step-<K>-handoff.json --issue <M>
#     The next child of E3's sequential chain, after child K merged: K's
#     verdict must be done with its pr, and that PR MERGED. Write
#     step-<M>-handoff.json, K's handoff with issue M, after the PR's merge
#     commit, start_at "0a", risk null, resume null and answers [], moving any
#     old step-<M>-verdict.json aside first. Prints its path.
#
# Exit codes:
#   0 — done: the path written, or the launch args, on stdout.
#   2 — usage error: an unknown subcommand or flag, a missing or repeated flag.
#   3 — contract refusal: exactly one `chain-handoff:` reason on stderr, and
#       nothing written. resume-clean-stop's grant is the one write that comes
#       before a later failure can be seen: only a failed move after it, never
#       a refusal, leaves it behind.
#   1 — internal failure: jq or a sibling script missing, a write that failed.

emulate -L zsh
setopt no_unset pipe_fail

readonly HERE="${0:A:h}"
readonly CHAIN_RESULT="$HERE/../../refine-issue/scripts/chain-result.zsh"
readonly RECORD_GRANT="$HERE/record-grant.zsh"
# The grant a human gives on a step's clean stop, as reference/escalation.md
# states it: the root never picks another number.
readonly GRANT_ADD=3

usage() {
  print -r -u2 -- "usage: chain-handoff.zsh record-result --launch <file> (--from <file> | --launch-error <message>)"
  print -r -u2 -- "       chain-handoff.zsh launch-args --launch <file> [--resume-from panel|decide|risk|loop]"
  print -r -u2 -- "       chain-handoff.zsh prepare-step --handoff <file> --result <file> [--answers <file>]"
  print -r -u2 -- "       chain-handoff.zsh resume-clean-stop --handoff <file>"
  print -r -u2 -- "       chain-handoff.zsh next-leaf --handoff <file> --issue <M>"
  print -r -u2 -- "exit 0 done, 2 usage, 3 contract refusal (nothing written), 1 internal."
}
refuse() { print -r -u2 -- "chain-handoff: $1"; exit 3 }
fail() { print -r -u2 -- "chain-handoff: $1"; exit 1 }
bad_usage() { print -r -u2 -- "chain-handoff: $1"; usage; exit 2 }

(( $+commands[jq] )) || fail "jq is not on PATH"
(( $# >= 1 )) || { usage; exit 2 }

local sub="$1"; shift
local -a allowed
case "$sub" in
  record-result)     allowed=(--launch --from --launch-error) ;;
  launch-args)       allowed=(--launch --resume-from) ;;
  prepare-step)      allowed=(--handoff --result --answers) ;;
  resume-clean-stop) allowed=(--handoff) ;;
  next-leaf)         allowed=(--handoff --issue) ;;
  -h|--help)         usage; exit 0 ;;
  *)                 bad_usage "unknown subcommand: $sub" ;;
esac
local -A opt
while (( $# > 0 )); do
  (( ${allowed[(Ie)$1]} )) || bad_usage "unknown argument for $sub: $1"
  (( $# >= 2 )) && [[ -n "$2" ]] || bad_usage "$1 needs a value"
  [[ -z "${opt[$1]:-}" ]] || bad_usage "$1 given twice"
  opt[$1]="$2"; shift 2
done
need() { [[ -n "${opt[$1]:-}" ]] || bad_usage "$sub needs $1" }

readonly DEFS='def nonblank: type == "string" and (gsub("\\s"; "") | length) > 0;
  def posint: type == "number" and . >= 1 and . == floor;
  def abs: type == "string" and startswith("/");'

# An absolute path operand.
abspath() {  # <flag>
  [[ "${opt[$1]}" == /* ]] || refuse "$1 is not an absolute path: ${opt[$1]}"
}
# Exactly one JSON document from a file, compacted.
readjson() {  # <file> <what>
  [[ -f "$1" && -r "$1" ]] || refuse "$2 is missing or unreadable: $1"
  jq -c -s 'if length == 1 then .[0] else error("not one document") end' "$1" 2>/dev/null \
    || refuse "$2 is not exactly one JSON document: $1"
}
# The first contract failure jq finds in a document, or "" — or a value read
# from it. A jq failure prints a reason of its own, never "", so every check
# that reads "" as a pass fails closed.
reason() {  # <doc> [jq args...] <jq program>
  local doc="$1" prog="${@[-1]}" out
  local -a args=("${@[2,-2]}")
  out="$(jq -r "${args[@]}" "$DEFS $prog" <<< "$doc" 2>/dev/null)" || out="jq could not check a document"
  print -r -- "$out"
}
# Write a document atomically into a directory: a temp file there, then mv.
stage() {  # <dir> <doc> -> prints the temp path
  local tmp
  tmp="$(mktemp "$1/.chain-handoff.XXXXXX")" || fail "cannot write into $1"
  print -r -- "$2" | jq . > "$tmp" 2>/dev/null || { rm -f -- "$tmp"; fail "cannot write $tmp" }
  print -r -- "$tmp"
}
commit() {  # <temp> <target>
  mv -f -- "$1" "$2" || { rm -f -- "$1"; fail "cannot move into place: $2" }
}
# A move aside never overwrites an earlier one.
aside() {  # <file> <target>
  local t="$2" n=1
  while [[ -e "$t" ]]; do t="${2%.json}.$n.json"; (( n++ )); done
  mv -- "$1" "$t" || fail "cannot move $1 aside"
}

# A round's result, as review-round.js returns it (or the launch failure).
readonly RESULT_CHECK='
  if type != "object" then "the result is not a JSON object"
  elif (.round | posint | not) then "the result has no round of 1 or more"
  elif (.clean | type) != "boolean" then "the result has no boolean clean"
  elif (has("stopped_at") | not) or (.stopped_at != null and (.stopped_at | nonblank | not)) then "the result has no stopped_at"
  elif (.failed_steps | type) != "array" then "the result has no failed_steps array"
  elif (.open_decisions | type) != "array" then "the result has no open_decisions array"
  elif any(.open_decisions[]; type != "object" or (.question | nonblank | not)) then "an open decision of the result has no question"
  else "" end'

# A step handoff, through the one step-handoff/v1 validator, plus the issue
# step's kind and the file name it must sit at.
read_step_handoff() {  # <file> -> prints the compacted handoff
  local f="$1" doc err
  [[ -x "$CHAIN_RESULT" || -f "$CHAIN_RESULT" ]] || fail "chain-result.zsh not found: $CHAIN_RESULT"
  doc="$(zsh "$CHAIN_RESULT" read-handoff --file "$f" 2>&1)" || refuse "${doc#chain-result: }"
  local why
  why="$(reason "$doc" --arg dir "${f:h}" --arg base "${f:t}" '
    if .kind != "issue" then "the handoff is not an issue step'"'"'s (kind \(.kind // null))"
    elif $base != "step-\(.issue)-handoff.json" then "the handoff file is not step-\(.issue)-handoff.json: \($base)"
    elif .scratch_dir != $dir then "the handoff does not sit in its scratch_dir \(.scratch_dir)"
    else "" end')"
  [[ -z "$why" ]] || refuse "$why"
  print -r -- "$doc"
}
# Validate a handoff about to be written, through the same validator.
check_new_handoff() {  # <temp file>
  local out
  out="$(zsh "$CHAIN_RESULT" read-handoff --file "$1" 2>&1)" || { rm -f -- "$1"; refuse "the rewritten handoff fails step-handoff/v1: ${out#chain-result: }" }
}

# R and the work-dir of a round file from its path.
round_of() {  # <path> <stem: launch|result>
  [[ "${1:t}" =~ "^round-([1-9][0-9]*)-$2\\.json\$" ]] || refuse "not a round-<R>-$2.json path: $1"
  print -r -- "${match[1]}"
}

# --- record-result ---------------------------------------------------------------
if [[ "$sub" == record-result ]]; then
  need --launch; abspath --launch
  if [[ -n "${opt[--from]:-}" && -n "${opt[--launch-error]:-}" ]] || [[ -z "${opt[--from]:-}" && -z "${opt[--launch-error]:-}" ]]; then
    bad_usage "record-result needs exactly one of --from and --launch-error"
  fi
  local launch="${opt[--launch]}" R wd result
  R="$(round_of "$launch" launch)" || exit $?
  wd="${launch:h}"
  [[ -d "$wd" ]] || refuse "the launch input's work-dir does not exist: $wd"
  if [[ -n "${opt[--launch-error]:-}" ]]; then
    [[ "${opt[--launch-error]}" == *[^[:space:]]* ]] || refuse "--launch-error is blank"
    result="$(jq -cn --argjson r "$R" --arg e "${opt[--launch-error]}" \
      '{round: $r, clean: false, stopped_at: "launch", failed_steps: ["launch"], open_decisions: [], error: $e}')"
  else
    local L from
    L="$(readjson "$launch" "the launch input")" || exit $?
    [[ "$(reason "$L" 'if (.round | posint) then .round else "" end')" == "$R" ]] \
      || refuse "the launch input's round is not $R, its file name's"
    from="$(readjson "${opt[--from]}" "--from")" || exit $?
    result="$(jq -c 'if type == "object" and has("round") and has("clean") then .
      elif type == "object" and has("result") then (.result | if type == "string" then (try fromjson catch null) else . end)
      else . end' <<< "$from" 2>/dev/null)" || fail "jq could not read --from"
    local why; why="$(reason "$result" "$RESULT_CHECK")"
    [[ -z "$why" ]] || refuse "$why"
    local rr; rr="$(reason "$result" '.round')"
    if [[ "$rr" != "$R" ]]; then refuse "round mismatch: the result is round $rr, the launch input round $R"; fi  # guard:round-mismatch-result
  fi
  local target="$wd/round-$R-result.json"
  if [[ -e "$target" ]]; then
    local old; old="$(readjson "$target" "the existing result")" || exit $?
    [[ "$(jq -cS . <<< "$old")" == "$(jq -cS . <<< "$result")" ]] \
      || refuse "round $R already has a different result: $target"
    print -r -- "$target"; exit 0
  fi
  local tmp; tmp="$(stage "$wd" "$result")" || exit $?
  commit "$tmp" "$target"
  print -r -- "$target"
  exit 0
fi

# --- launch-args -----------------------------------------------------------------
if [[ "$sub" == launch-args ]]; then
  need --launch; abspath --launch
  local launch="${opt[--launch]}" R L why
  R="$(round_of "$launch" launch)" || exit $?
  L="$(readjson "$launch" "the launch input")" || exit $?
  why="$(reason "$L" --arg r "$R" --arg wd "${launch:h}" '
    if type != "object" then "the launch input is not a JSON object"
    elif (.round | posint | not) or (.round | tostring) != $r then "the launch input'"'"'s round is not \($r), its file name'"'"'s"
    elif ([.skill_base_dir, .work_dir, .status_file, .worktree_root, .panel_handoff] | all(abs) | not)
      then "skill_base_dir, work_dir, status_file, worktree_root and panel_handoff must be absolute paths"
    elif .work_dir != $wd then "the launch input does not sit in its work_dir \(.work_dir)"
    elif (.tree_id | nonblank | not) then "tree_id is not a non-empty string"
    elif (has("gate") | not) then "gate is missing (null on a round with no gate)"
    elif .gate != null and ((.gate | type) != "object" or (.gate.dir | abs | not)
      or (.gate.kind | IN("run-gate", "compound", "other") | not)) then "gate is neither null nor {dir, kind}"
    elif (.loop_argv | type) != "array" or (.loop_argv | length) == 0 or any(.loop_argv[]; type != "string")
      then "loop_argv is not a non-empty array of strings"
    elif (.resume_from // null) != null and (.resume_from | IN("panel", "decide", "risk", "loop") | not)
      then "resume_from is not null, panel, decide, risk or loop"
    else "" end')"
  [[ -z "$why" ]] || refuse "$why"
  # A step that writes a later round's input from round 1's argv would start
  # the loop afresh (#3843): refuse it here, before the root can launch it.
  if (( R > 1 )); then
    if [[ "$(reason "$L" 'any(.loop_argv[]; . == "--t0")')" != false ]]; then refuse "round $R's loop_argv carries --t0, which is round 1's fresh start only: drop it"; fi  # guard:t0-after-round-1
    if [[ "$(reason "$L" 'any(.loop_argv[]; . == "--resume")')" != true ]]; then refuse "round $R's loop_argv lacks --resume: every round after round 1 resumes the loop"; fi  # guard:resume-after-round-1
  fi
  if [[ -e "${launch:h}/round-$R-result.json" ]]; then refuse "round $R already ran: its result exists, so launch nothing"; fi  # guard:result-exists
  local rf="${opt[--resume-from]:-}"
  if [[ -n "$rf" ]]; then
    [[ "$rf" == (panel|decide|risk|loop) ]] || refuse "--resume-from must be panel, decide, risk or loop, got '$rf'"
    [[ "$rf" != loop || "$(reason "$L" '.gate == null')" == true ]] || refuse "--resume-from loop needs the launch input's gate null"
    L="$(jq -c --arg r "$rf" '.resume_from = $r' <<< "$L")" || fail "jq could not set resume_from"
  fi
  print -r -- "$L"
  exit 0
fi

# --- prepare-step ------------------------------------------------------------------
if [[ "$sub" == prepare-step ]]; then
  need --handoff; need --result; abspath --handoff; abspath --result
  local hf="${opt[--handoff]}" rf="${opt[--result]}" H N S R result why
  H="$(read_step_handoff "$hf")" || exit $?
  N="$(reason "$H" '.issue')"; S="${hf:h}"
  R="$(round_of "$rf" result)" || exit $?
  result="$(readjson "$rf" "the round's result")" || exit $?
  why="$(reason "$result" "$RESULT_CHECK")"
  [[ -z "$why" ]] || refuse "$why"
  if [[ "$(reason "$result" '.round')" != "$R" ]]; then refuse "round mismatch: $rf holds round $(reason "$result" '.round')"; fi  # guard:round-mismatch-step
  local wd="${rf:h}" vf="$S/step-$N-verdict.json" V
  [[ -e "$vf" ]] || refuse "no step verdict to move aside: $vf"
  V="$(readjson "$vf" "the step verdict")" || exit $?
  why="$(reason "$V" --argjson n "$N" --argjson r "$R" --arg li "$wd/round-$R-launch.json" '
    if .schema != "step-verdict/v1" or .issue != $n then "it is not issue \($n)'"'"'s step verdict"
    elif .verdict != "round-requested" then "it is \(.verdict), not round-requested"
    elif .round != $r then "it asked for round \(.round), not round \($r)"
    elif .launch_input != $li then "its launch_input is not \($li)"
    else "" end')"
  if [[ -n "$why" ]]; then refuse "stale verdict $vf: $why"; fi  # guard:stale-verdict
  local answers='[]'
  if [[ -n "${opt[--answers]:-}" ]]; then answers="$(readjson "${opt[--answers]}" "--answers")" || exit $?; fi
  [[ "$(reason "$answers" 'type == "array" and all(.[]; type == "object")')" == true ]] \
    || refuse "--answers is not a JSON array of objects"
  local i n A; n="$(reason "$answers" 'length')"
  local asked='[]' taken='[]'
  [[ -f "$wd/decisions-asked.json" ]] && { asked="$(readjson "$wd/decisions-asked.json" "decisions-asked.json")" || exit $? }
  [[ -f "$wd/decisions-taken.json" ]] && { taken="$(readjson "$wd/decisions-taken.json" "decisions-taken.json")" || exit $? }
  local settled; settled="$(jq -cn --argjson a "$asked" --argjson t "$taken" \
    '[($a, $t) | if type == "array" then .[] else empty end | objects | .question | strings]')" \
    || fail "jq could not read the decisions files"
  for (( i = 0; i < n; i++ )); do
    A="$(reason "$answers" --argjson i "$i" '.[$i] | tojson')"
    why="$(reason "$A" --argjson n "$N" '
      if (keys - ["issue", "question", "kind", "answer"]) != [] then "has a key other than issue, question, kind and answer"
      elif has("issue") and .issue != $n then "is for issue \(.issue), not \($n)"
      elif (.question | nonblank | not) then "has no question"
      elif (.answer | nonblank | not) then "has no answer"
      else "" end')"
    [[ -z "$why" ]] || refuse "answers[$i] $why"
    if [[ "$(reason "$A" '.kind | IN("intent", "gap", "implementation")')" != true ]]; then refuse "answers[$i] has no kind of intent, gap or implementation"; fi  # guard:no-kind
    if [[ "$(reason "$A" --argjson r "$result" '.question as $q | any($r.open_decisions[]; .question == $q)')" != true ]]; then refuse "answers[$i]'s question matches no open decision of round $R"; fi  # guard:unknown-question
    if [[ "$(reason "$A" --argjson s "$settled" '.question as $q | $s | index([$q]) == null')" != true ]]; then refuse "answers[$i] is carried over: decisions-asked.json or decisions-taken.json already names its question"; fi  # guard:carried-answer
  done
  [[ "$(reason "$answers" '(map(.question) | unique | length) == length')" == true ]] \
    || refuse "two answers name the same question"
  local NH tmp
  NH="$(jq -c --arg res "$rf" --argjson n "$N" --argjson a "$answers" \
    '.resume = $res | .answers = [$a[] | {issue: $n, question, kind, answer}]' <<< "$H")" \
    || fail "jq could not build the handoff"
  tmp="$(stage "$S" "$NH")" || exit $?
  check_new_handoff "$tmp"
  aside "$vf" "$S/step-$N-verdict.round-$R.json"
  commit "$tmp" "$hf"
  print -r -- "$hf"
  exit 0
fi

# --- resume-clean-stop -------------------------------------------------------------
if [[ "$sub" == resume-clean-stop ]]; then
  need --handoff; abspath --handoff
  local hf="${opt[--handoff]}" H N S V why
  H="$(read_step_handoff "$hf")" || exit $?
  N="$(reason "$H" '.issue')"; S="${hf:h}"
  local vf="$S/step-$N-verdict.json"
  V="$(readjson "$vf" "the step verdict")" || exit $?
  why="$(reason "$V" --argjson n "$N" '
    if .schema != "step-verdict/v1" or .issue != $n then "it is not issue \($n)'"'"'s step verdict"
    elif .verdict != "stopped" or .cause != "clean-stop" then "it is \(.verdict) with cause \(.cause // null), not a clean stop"
    elif ([.escalation.work_dir, .escalation.status_file] | all(abs) | not) then "its escalation names no absolute work_dir and status_file"
    else "" end')"
  if [[ -n "$why" ]]; then refuse "stale verdict $vf: $why"; fi  # guard:stale-verdict-clean-stop
  local ewd esf
  ewd="$(reason "$V" '.escalation.work_dir')"; esf="$(reason "$V" '.escalation.status_file')"
  [[ -d "$ewd" && -f "$esf" ]] || refuse "the clean stop's work_dir or status_file is gone: $ewd $esf"
  [[ -f "$RECORD_GRANT" ]] || fail "record-grant.zsh not found: $RECORD_GRANT"
  local NH tmp out
  NH="$(jq -c '.resume = "clean_stop" | .start_at = "0a" | .after = null | .answers = []' <<< "$H")" \
    || fail "jq could not build the handoff"
  tmp="$(stage "$S" "$NH")" || exit $?
  check_new_handoff "$tmp"
  out="$(zsh "$RECORD_GRANT" --work-dir "$ewd" --status "$esf" --add "$GRANT_ADD" 2>&1 >/dev/null)" \
    || { rm -f -- "$tmp"; refuse "record-grant.zsh refused the grant: $out" }
  gh issue edit "$N" --remove-label needs-human-decision >/dev/null 2>&1 || true
  aside "$vf" "$S/step-$N-verdict.clean-stop.json"
  commit "$tmp" "$hf"
  print -r -- "$hf"
  exit 0
fi

# --- next-leaf ---------------------------------------------------------------------
need --handoff; need --issue; abspath --handoff
local hf="${opt[--handoff]}" M="${opt[--issue]}" H K S V why
[[ "$M" =~ '^[1-9][0-9]*$' ]] || bad_usage "--issue must be an integer >= 1, got '$M'"
H="$(read_step_handoff "$hf")" || exit $?
K="$(reason "$H" '.issue')"; S="${hf:h}"
[[ "$M" != "$K" ]] || refuse "the next leaf is issue $K itself"
local vf="$S/step-$K-verdict.json"
V="$(readjson "$vf" "child $K's step verdict")" || exit $?
why="$(reason "$V" --argjson n "$K" '
  if .schema != "step-verdict/v1" or .issue != $n then "it is not issue \($n)'"'"'s step verdict"
  elif .verdict != "done" or (.pr | posint | not) then "it is \(.verdict), not done with a pr"
  else "" end')"
if [[ -n "$why" ]]; then refuse "stale verdict $vf: $why"; fi  # guard:stale-verdict-next-leaf
local P pr oid
P="$(reason "$V" '.pr')"
(( $+commands[gh] )) || fail "gh is not on PATH"
pr="$(gh pr view "$P" --json state,mergeCommit 2>/dev/null)" || refuse "cannot read PR #$P"
oid="$(jq -r 'if .state == "MERGED" and (.mergeCommit.oid // "" | test("^[0-9a-f]{40}$")) then .mergeCommit.oid else "" end' <<< "$pr" 2>/dev/null)"
if [[ -z "$oid" ]]; then refuse "PR #$P of child $K is not merged: $(jq -r '.state // "unknown"' <<< "$pr" 2>/dev/null)"; fi  # guard:not-merged
local NH tmp target="$S/step-$M-handoff.json"
NH="$(jq -c --argjson m "$M" --arg after "$oid" \
  '.issue = $m | .after = $after | .start_at = "0a" | .risk = null | .resume = null | .answers = []' <<< "$H")" \
  || fail "jq could not build the handoff"
tmp="$(stage "$S" "$NH")" || exit $?
check_new_handoff "$tmp"
[[ -e "$S/step-$M-verdict.json" ]] && aside "$S/step-$M-verdict.json" "$S/step-$M-verdict.before-$K.json"
commit "$tmp" "$target"
print -r -- "$target"
exit 0
