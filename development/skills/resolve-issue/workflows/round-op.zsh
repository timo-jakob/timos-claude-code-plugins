#!/usr/bin/env zsh
# round-op.zsh — the file and command mechanics of one review round run as a
# workflow (#3444, epic #3441).
#
# A workflow script cannot read a file or run a command; only its agents can
# (#3442). review-round.js, beside this file, sequences one round and hands
# every mechanical step to an agent that runs exactly one command of this
# script and returns its stdout unchanged. So each operation prints ONE JSON
# object and nothing else, and every decision stays in the workflow script or
# in resolve-story-loop.zsh: this script reads, writes and runs, and judges
# nothing.
#
# Operations:
#   gate-wait      --gate-dir G [--max-s N]
#       Wait at most N seconds (default 540) for the round's detached gate.
#       G is the out-of-repo directory the root's gate launch writes gate.done
#       and gate.pgid into, the names core.md's gate loop already requires.
#       Prints {"state": "gate-done" | "gate-gone" | "gate-pending"}: the
#       signal exists; the gate's process group ended without it; the bound
#       passed with the gate still running. An unreadable gate.pgid reads as
#       gate-gone, as in core.md's loop. While the group lives, each check also
#       reads the gate's heartbeat in G with ../scripts/round-heartbeat.zsh
#       report --started gate (#3446); when it exits 3 the wait ends at once
#       with {"state": "gate-stalled", "leaf": "gate", "silent_s": N}, N the
#       report's seconds of silence, or the age of gate.pgid when the gate
#       wrote no heartbeat at all. Any other report exit judges nothing and
#       the wait goes on.
#   gate-read      --gate-dir G
#       Print {"exit", "summary_file", "summary"} from G/gate.exit and
#       G/gate.json (the run-gate.zsh summary, absent on every other stack),
#       each null when missing or unreadable.
#   step-result    --work-dir W --round R --kind K
#       Validate the subagent's outcome file <W>/outcome-<R>-<K>.json with
#       round-outcome.zsh validate and, when it validates with status
#       verdict_written, read the verdict it points at with round-handoff.zsh
#       read-verdict. Prints {"outcome", "outcome_error", "verdict",
#       "verdict_error"}: each document or null, each error the script's one
#       stderr reason or null.
#   resume-point   --work-dir W --round R --status-file S --tree T
#       Name round R's last finished step (#3452), the step a relaunch of the
#       round resumes after. Prints {"resume_from": "panel" | "decide" |
#       "risk" | "loop" | null}. A panel, decide or risk step is finished when
#       step-result reads its outcome with status verdict_written, its
#       verdict's outcome is ok, and the tree_id of its handoff-<R>-<K>.json
#       equals T. A decide or risk step with no handoff did not run this round
#       and is passed over. The loop is finished when <W>/loop-<R> holds
#       loop.done and S records AWAITING_FIX with blocking > 0 for round R
#       (its `rounds`); it has no tree check. No step after the first
#       unfinished one counts. Judges nothing else and changes no file.
#   write-handoffs --work-dir W --json ARRAY
#       For each round-handoff/v1 object in ARRAY, in order: delete what an
#       earlier dispatch of the same round and kind left behind
#       (verdict-<R>-<K>.json and outcome-<R>-<K>.json; for a decide handoff,
#       truncate decided-<R>.log and decides-ran-<R>.txt), then write it with
#       round-handoff.zsh write-handoff. Prints {"written": [paths],
#       "error": reason or null}, stopping at the first failure.
#   panel-dispatch --work-dir W --round R --pass P
#       Read and check <W>/panel-dispatch-<R>-<P>.json, the reviewer list the
#       panel's plan (pass 1) or aggregate (pass 2) phase wrote for the
#       workflow to dispatch (#3536). Prints {"dispatch": the document or
#       null, "error": reason or null}. The document is
#       {"schema": "panel-dispatch/v1", "round": R, "pass": P, "reviewers":
#       [{"id", "agent_type", "prompt_file"[, "dimension"]}]}: at least one
#       reviewer; each id unique and of [a-z0-9][a-z0-9_.:-]*; agent_type a
#       non-empty string with no whitespace; prompt_file an absolute path
#       inside W naming a non-empty readable file; dimension, when present,
#       a non-empty string; no other key.
#   loop           --status-file S --run-dir D [--max-s N] [--start -- ARGV...]
#       The resolve-story-loop.zsh invocation, run detached like the gate,
#       since a loop that runs the whole suite outlives any one Bash call.
#       With --start: print {"state": "loop-running"} and launch nothing
#       when D's loop.pgid names a live group and D has no loop.done; else
#       delete S and D's loop.* files, so a run that writes no
#       status can never report an earlier one's, then launch ARGV (script
#       path first) in a process group of its own, which writes loop.pgid,
#       then loop.exit and loop.err (its exit code and stderr) and, last,
#       loop.done into D ({"state": "loop-unobserved"} when loop.pgid is not
#       written within 5 s). Then, with or without --start, wait at most N
#       seconds (default 540) as gate-wait does. Prints
#       {"state": "loop-pending" | "loop-gone"} while it runs or when its group
#       ended without loop.done, else {"state": "loop-done", "exit_code",
#       "stderr_reason", "status", "next_ref", "blocking", "rule2_mandatory",
#       "status_file", "suite_red"}: stderr_reason is the loop's last stderr
#       line; suite_red is true when its stderr holds the loop's #2926 line
#       for a red whole-suite run ("resolve-story-loop: --test-cmd red on
#       round"), the one mark of a zero-blocker AWAITING_FIX that is a red
#       suite, not the closing-sweep promotion; the rest is projected from S,
#       which stays the loop's JSON exactly as emitted.
#       rule2_mandatory is the fix-pass histogram trigger of
#       exit-20-awaiting-fix.md: over the last two round_changelists, summed,
#       incomplete_propagation + under_assertion >= new_defect, false when
#       either round is absent (it had blockers and one lacks a class stamp)
#       or there are fewer than two. Status fields are null when S is
#       missing or unreadable, as it is when this run wrote none.
#
# Exit codes: 0 — the JSON object was printed (whatever it reports);
# 2 — usage error; 1 — internal failure (jq missing).

emulate -L zsh
setopt pipe_fail

usage() {
  print -u2 -r -- "usage: round-op.zsh gate-wait --gate-dir G [--max-s N]"
  print -u2 -r -- "       round-op.zsh gate-read --gate-dir G"
  print -u2 -r -- "       round-op.zsh step-result --work-dir W --round R --kind K"
  print -u2 -r -- "       round-op.zsh resume-point --work-dir W --round R --status-file S --tree T"
  print -u2 -r -- "       round-op.zsh write-handoffs --work-dir W --json ARRAY"
  print -u2 -r -- "       round-op.zsh panel-dispatch --work-dir W --round R --pass P"
  print -u2 -r -- "       round-op.zsh loop --status-file S --run-dir D [--max-s N] [--start -- ARGV...]"
  print -u2 -r -- "exit 0 printed, 2 usage, 1 internal."
}

command -v jq >/dev/null 2>&1 || { print -u2 -r -- "round-op: jq not found"; exit 1; }

local here="${0:A:h}"
local scripts="${here:h}/scripts"

(( $# >= 1 )) || { usage; exit 2; }
local op="$1"; shift

local gate_dir="" work_dir="" round="" kind="" json="" status_file="" run_dir="" tree="" pass="" max_s=540 start=0
local -a argv_loop
while (( $# > 0 )); do
  case "$1" in
    --gate-dir)    (( $# >= 2 )) || { usage; exit 2; }; gate_dir="$2"; shift 2 ;;
    --work-dir)    (( $# >= 2 )) || { usage; exit 2; }; work_dir="$2"; shift 2 ;;
    --round)       (( $# >= 2 )) || { usage; exit 2; }; round="$2"; shift 2 ;;
    --kind)        (( $# >= 2 )) || { usage; exit 2; }; kind="$2"; shift 2 ;;
    --json)        (( $# >= 2 )) || { usage; exit 2; }; json="$2"; shift 2 ;;
    --status-file) (( $# >= 2 )) || { usage; exit 2; }; status_file="$2"; shift 2 ;;
    --max-s)       (( $# >= 2 )) || { usage; exit 2; }; max_s="$2"; shift 2 ;;
    --run-dir)     (( $# >= 2 )) || { usage; exit 2; }; run_dir="$2"; shift 2 ;;
    --tree)        (( $# >= 2 )) || { usage; exit 2; }; tree="$2"; shift 2 ;;
    --pass)        (( $# >= 2 )) || { usage; exit 2; }; pass="$2"; shift 2 ;;
    --start)       start=1; shift ;;
    --) shift; argv_loop=("$@"); break ;;
    -h|--help) usage; exit 0 ;;
    *) print -u2 -r -- "round-op: unknown argument: $1"; usage; exit 2 ;;
  esac
done

# Last non-blank stderr line, the scripts' one reason.
_reason() { print -r -- "$1" | sed '/^[[:space:]]*$/d' | tail -n 1; }

# _wait DIR NAME — core.md's gate loop, bounded by --max-s: print done, gone
# or pending for the process group NAME.pgid names and its NAME.done signal.
# For the gate it also prints `stalled <silent_s>` once the gate's heartbeat
# report exits 3 (#3446).
_wait() {
  local d="$1" n="$2" end=$(( $(date +%s) + max_s )) pgid hb rc s
  until [[ -e "$d/$n.done" ]]; do
    pgid="$(cat -- "$d/$n.pgid" 2>/dev/null)"
    if [[ "$pgid" != <-> ]] || ! kill -0 -- "-$pgid" 2>/dev/null; then
      sleep 2
      [[ -e "$d/$n.done" ]] && break
      print -r -- gone; return
    fi
    if [[ "$n" == gate ]]; then
      hb="$("$scripts/round-heartbeat.zsh" report --dir "$d" --started gate 2>/dev/null)"; rc=$?
      if (( rc == 3 )) && [[ ! -e "$d/$n.done" ]]; then
        s="$(jq -r '[.leaves[] | select(.leaf == "gate") | .silent_s][0] // empty' <<<"$hb" 2>/dev/null)"
        [[ "$s" == <-> ]] || s=$(( $(date +%s) - $(stat -f %m -- "$d/$n.pgid" 2>/dev/null \
          || stat -c %Y -- "$d/$n.pgid" 2>/dev/null || date +%s) ))
        print -r -- "stalled $s"; return
      fi
    fi
    (( $(date +%s) < end )) || { print -r -- pending; return; }
    sleep 2
  done
  print -r -- done
}

# _step_result W R K — step-result's one JSON object for round R's step K.
_step_result() {
  local ofile="$1/outcome-$2-$3.json" out errf
  local outcome=null outcome_error=null verdict=null verdict_error=null
  errf="$(mktemp)" || { print -u2 -r -- "round-op: mktemp failed"; return 1; }
  if out="$("$scripts/round-outcome.zsh" validate --file "$ofile" 2>"$errf")"; then
    outcome="$out"
    if [[ "$(jq -r '.status' <<<"$outcome")" == verdict_written ]]; then
      local vfile; vfile="$(jq -r '.verdict_file' <<<"$outcome")"
      if out="$("$scripts/round-handoff.zsh" read-verdict --file "$vfile" 2>"$errf")"; then
        verdict="$out"
      else
        verdict_error="$(jq -Rn --arg e "$(_reason "$(<"$errf")")" '$e')"
      fi
    fi
  else
    outcome_error="$(jq -Rn --arg e "$(_reason "$(<"$errf")")" '$e')"
  fi
  rm -f -- "$errf"
  jq -cn --argjson o "$outcome" --argjson oe "$outcome_error" \
    --argjson v "$verdict" --argjson ve "$verdict_error" \
    '{outcome:$o, outcome_error:$oe, verdict:$v, verdict_error:$ve}'
}

case "$op" in
  gate-wait)
    [[ -n "$gate_dir" ]] || { print -u2 -r -- "round-op: gate-wait needs --gate-dir"; exit 2; }
    [[ "$max_s" == <-> ]] || { print -u2 -r -- "round-op: --max-s must be a non-negative integer"; exit 2; }
    local w; w="$(_wait "$gate_dir" gate)"
    if [[ "$w" == stalled\ * ]]; then
      jq -cn --argjson s "${w#stalled }" '{state: "gate-stalled", leaf: "gate", silent_s: $s}'
    else
      jq -cn --arg s "gate-$w" '{state: $s}'
    fi
    ;;

  gate-read)
    [[ -n "$gate_dir" ]] || { print -u2 -r -- "round-op: gate-read needs --gate-dir"; exit 2; }
    local gexit=null gsfile=null gsum=null raw
    raw="$(cat -- "$gate_dir/gate.exit" 2>/dev/null | tr -d '[:space:]')"
    [[ "$raw" == <-> ]] && gexit="$raw"
    if [[ -r "$gate_dir/gate.json" ]] && gsum="$(jq -c '.' -- "$gate_dir/gate.json" 2>/dev/null)" \
       && [[ -n "$gsum" ]]; then
      gsfile="$(jq -Rn --arg p "${gate_dir:A}/gate.json" '$p')"
    else
      gsum=null
    fi
    jq -cn --argjson e "$gexit" --argjson f "$gsfile" --argjson s "$gsum" \
      '{exit:$e, summary_file:$f, summary:$s}'
    ;;

  step-result)
    [[ -n "$work_dir" && "$round" == <1-> && "$kind" == (panel|fix|decide|risk) ]] \
      || { print -u2 -r -- "round-op: step-result needs --work-dir, --round >= 1 and --kind panel|fix|decide|risk"; exit 2; }
    _step_result "$work_dir" "$round" "$kind" || exit 1
    ;;

  resume-point)
    [[ -n "$work_dir" && "$round" == <1-> && -n "$status_file" && -n "$tree" ]] \
      || { print -u2 -r -- "round-op: resume-point needs --work-dir, --round >= 1, --status-file and --tree"; exit 2; }
    local last="" k sr htree all=1
    for k in panel decide risk; do
      # decide and risk with no handoff did not run this round: passed over
      [[ "$k" != panel && ! -e "$work_dir/handoff-$round-$k.json" ]] && continue
      sr="$(_step_result "$work_dir" "$round" "$k")" || exit 1
      [[ "$(jq -r '(.outcome.status // "") + "/" + (.verdict.outcome // "")' <<<"$sr")" == verdict_written/ok ]] \
        || { all=0; break; }
      htree="$("$scripts/round-handoff.zsh" read-handoff --file "$work_dir/handoff-$round-$k.json" 2>/dev/null \
        | jq -r '.tree_id // empty' 2>/dev/null)"
      [[ -n "$htree" && "$htree" == "$tree" ]] || { all=0; break; }
      last="$k"
    done
    # the loop counts only once every step before it is finished
    if (( all )) && [[ -e "$work_dir/loop-$round/loop.done" ]] \
       && jq -e --argjson r "$round" '.status == "AWAITING_FIX" and .rounds == $r
            and ((.final_changelist.summary.blocking // 0) > 0)' -- "$status_file" >/dev/null 2>&1; then
      last=loop
    fi
    jq -cn --arg s "$last" '{resume_from: (if $s == "" then null else $s end)}'
    ;;

  write-handoffs)
    [[ -n "$work_dir" && -n "$json" ]] || { print -u2 -r -- "round-op: write-handoffs needs --work-dir and --json"; exit 2; }
    jq -e 'type == "array"' <<<"$json" >/dev/null 2>&1 \
      || { print -u2 -r -- "round-op: --json must be a JSON array"; exit 2; }
    local -a written; local n i obj k r hpath err errf
    errf="$(mktemp)" || { print -u2 -r -- "round-op: mktemp failed"; exit 1; }
    n="$(jq 'length' <<<"$json")"
    err=""
    for (( i = 0; i < n; i++ )); do
      obj="$(jq -c ".[$i]" <<<"$json")"
      k="$(jq -r '.kind // empty' <<<"$obj")" r="$(jq -r '.round // empty' <<<"$obj")"
      if [[ "$k" != (panel|fix|decide|risk) || "$r" != <1-> ]]; then
        err="handoff $i: kind or round missing"; break
      fi
      if ! rm -f -- "$work_dir/verdict-$r-$k.json" "$work_dir/outcome-$r-$k.json"; then
        err="handoff $i: could not clear the earlier $k dispatch's files"; break
      fi
      if [[ "$k" == decide ]] && ! { : > "$work_dir/decided-$r.log" && : > "$work_dir/decides-ran-$r.txt"; } 2>/dev/null; then
        err="handoff $i: could not truncate the decide logs"; break
      fi
      if hpath="$("$scripts/round-handoff.zsh" write-handoff --work-dir "$work_dir" <<<"$obj" 2>"$errf")"; then
        written+=("$hpath")
      else
        err="$(_reason "$(<"$errf")")"; [[ -n "$err" ]] || err="handoff $i: write-handoff failed"
        break
      fi
    done
    rm -f -- "$errf"
    jq -cn --arg e "$err" '{written: $ARGS.positional, error: (if $e == "" then null else $e end)}' \
      --args -- "${written[@]}"
    ;;

  panel-dispatch)
    [[ -n "$work_dir" && "$round" == <1-> && "$pass" == <1-> ]] \
      || { print -u2 -r -- "round-op: panel-dispatch needs --work-dir, --round >= 1 and --pass >= 1"; exit 2; }
    local dfile="$work_dir/panel-dispatch-$round-$pass.json" doc="" derr="" wd="${work_dir:A}" pf
    if [[ ! -r "$dfile" ]]; then
      derr="no reviewer list at $dfile"
    elif ! doc="$(jq -c '.' -- "$dfile" 2>/dev/null)" || [[ -z "$doc" ]]; then
      derr="$dfile is not JSON"
    elif ! jq -e --argjson r "$round" --argjson p "$pass" '
          type == "object" and .schema == "panel-dispatch/v1" and .round == $r and .pass == $p
          and (keys - ["schema", "round", "pass", "reviewers"] | length == 0)
          and (.reviewers | type == "array" and length >= 1 and all(
                type == "object"
                and (keys - ["id", "agent_type", "prompt_file", "dimension"] | length == 0)
                and (.id | type == "string" and test("^[a-z0-9][a-z0-9_.:-]*$"))
                and (.agent_type | type == "string" and test("^\\S+$"))
                and (.prompt_file | type == "string" and startswith("/"))
                and ((has("dimension") | not) or (.dimension | type == "string" and length > 0))))
          and ([.reviewers[].id] | length == (unique | length))' <<<"$doc" >/dev/null 2>&1; then
      derr="$dfile is not a panel-dispatch/v1 list for round $round, pass $pass"
    else
      for pf in "${(@f)$(jq -r '.reviewers[].prompt_file' <<<"$doc")}"; do
        if [[ "${pf:A}" != "$wd"/* ]]; then
          derr="prompt_file $pf is not inside the work-dir"; break
        elif [[ ! -r "$pf" || ! -s "$pf" ]]; then
          derr="prompt_file $pf is missing or empty"; break
        fi
      done
    fi
    if [[ -n "$derr" ]]; then
      jq -cn --arg e "$derr" '{dispatch: null, error: $e}'
    else
      jq -cn --argjson d "$doc" '{dispatch: $d, error: null}'
    fi
    ;;

  loop)
    [[ -n "$status_file" && -n "$run_dir" ]] && (( start == 0 || ${#argv_loop} >= 1 )) \
      || { print -u2 -r -- "round-op: loop needs --status-file, --run-dir and, with --start, -- ARGV"; exit 2; }
    [[ "$max_s" == <-> ]] || { print -u2 -r -- "round-op: --max-s must be a non-negative integer"; exit 2; }
    if (( start )); then
      # Never a second run beside a live one: an earlier start whose group
      # still lives without loop.done is refused, and the caller waits on it.
      local live; live="$(cat -- "$run_dir/loop.pgid" 2>/dev/null)"
      if [[ ! -e "$run_dir/loop.done" && "$live" == <-> ]] && kill -0 -- "-$live" 2>/dev/null; then
        jq -cn '{state: "loop-running"}'; exit 0
      fi
      mkdir -p -- "$run_dir" && rm -f -- "$status_file" "$run_dir"/loop.{pgid,exit,err,done} \
        || { print -u2 -r -- "round-op: could not clear $run_dir or $status_file"; exit 1; }
      setopt no_bg_nice
      # perl's setpgrp gives the run a group of its own, as core.md requires of
      # the gate's launch; it writes its own pgid, so the wait never races it.
      perl -e 'setpgrp(0, 0) or die; open(my $f, ">", shift) or die; print $f "$$\n"; close $f; exec @ARGV' \
        "$run_dir/loop.pgid" zsh -c \
        '"${@:2}" >/dev/null 2>"$1/loop.err"; print -r -- $? >"$1/loop.exit"; : >"$1/loop.done"' \
        _ "$run_dir" "${argv_loop[@]}" </dev/null >/dev/null 2>&1 &!
      local i
      for (( i = 0; i < 50; i++ )); do [[ -s "$run_dir/loop.pgid" ]] && break; sleep 0.1; done
      # No pgid yet is a launch not seen, never a gone one safe to re-issue.
      [[ -s "$run_dir/loop.pgid" ]] || { jq -cn '{state: "loop-unobserved"}'; exit 0; }
    fi
    local state; state="$(_wait "$run_dir" loop)"
    [[ "$state" == done ]] || { jq -cn --arg s "loop-$state" '{state: $s}'; exit 0; }
    local rc=null reason
    rc="$(tr -d '[:space:]' < "$run_dir/loop.exit" 2>/dev/null)"; [[ "$rc" == <-> ]] || rc=null
    reason="$(_reason "$(cat -- "$run_dir/loop.err" 2>/dev/null)")"
    local proj='{"status":null,"next_ref":null,"blocking":null,"rule2_mandatory":false}' p
    if [[ -r "$status_file" ]] && p="$(jq -c '
        def cls($cl): ($cl.blocking // []) as $b
          | if ($b | length) == 0 then {nd:0, ip:0, ua:0}
            elif ([$b[] | has("class")] | all) then
              {nd: ([$b[] | select(.class == "new_defect")] | length),
               ip: ([$b[] | select(.class == "incomplete_propagation")] | length),
               ua: ([$b[] | select(.class == "under_assertion")] | length)}
            else null end;
        (.round_changelists // []) as $c
        | (if ($c | length) < 2 then null
           else [cls($c[-2]), cls($c[-1])] | if any(. == null) then null
                else {nd: (map(.nd) | add), ip: (map(.ip) | add), ua: (map(.ua) | add)} end
           end) as $h
        | {status: (.status // null), next_ref: (.next_ref // null),
           blocking: (.final_changelist.summary.blocking // null),
           rule2_mandatory: (if $h == null then false else ($h.ip + $h.ua >= $h.nd) end)}' \
        -- "$status_file" 2>/dev/null)" && [[ -n "$p" ]]; then
      proj="$p"
    fi
    local suite_red=false
    grep -q -- '^resolve-story-loop: --test-cmd red on round ' "$run_dir/loop.err" 2>/dev/null && suite_red=true
    jq -cn --argjson rc "$rc" --arg r "$reason" --argjson p "$proj" --arg sf "$status_file" \
      --argjson red "$suite_red" \
      '{state: "loop-done", exit_code: $rc, stderr_reason: (if $r == "" then null else $r end)}
       + $p + {status_file: $sf, suite_red: $red}'
    ;;

  -h|--help) usage; exit 0 ;;
  *) print -u2 -r -- "round-op: unknown operation: $op"; usage; exit 2 ;;
esac
