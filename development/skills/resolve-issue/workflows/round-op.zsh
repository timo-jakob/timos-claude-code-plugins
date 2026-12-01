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
#       gate-gone, as in core.md's loop.
#   step-result    --work-dir W --round R --kind K [--gate-dir G]
#       Validate the subagent's outcome file <W>/outcome-<R>-<K>.json with
#       round-outcome.zsh validate and, when it validates with status
#       verdict_written, read the verdict it points at with round-handoff.zsh
#       read-verdict. Prints {"outcome", "outcome_error", "verdict",
#       "verdict_error"}: each document or null, each error the script's one
#       stderr reason or null. With --gate-dir it adds "gate": {"exit",
#       "summary_file", "summary"} from G/gate.exit and G/gate.json (the
#       run-gate.zsh summary, absent on every other stack), each null when
#       missing or unreadable.
#   write-handoffs --work-dir W --json ARRAY
#       For each round-handoff/v1 object in ARRAY, in order: delete what an
#       earlier dispatch of the same round and kind left behind
#       (verdict-<R>-<K>.json and outcome-<R>-<K>.json; for a decide handoff,
#       truncate decided-<R>.log and decides-ran-<R>.txt), then write it with
#       round-handoff.zsh write-handoff. Prints {"written": [paths],
#       "error": reason or null}, stopping at the first failure.
#   loop           --status-file S -- ARGV...
#       Run ARGV (the resolve-story-loop.zsh invocation, script path first)
#       once, capture its exit code in the same shell, and print
#       {"exit_code", "status", "next_ref", "blocking", "rule2_mandatory",
#       "status_file"} projected from the status file S the loop wrote. The
#       status file stays the loop's JSON exactly as emitted; this projection
#       never replaces it. rule2_mandatory is the fix-pass histogram trigger of
#       exit-20-awaiting-fix.md: over the last two round_changelists, summed,
#       incomplete_propagation + under_assertion >= new_defect, false when
#       either round is absent (it had blockers and one lacks a class stamp)
#       or there are fewer than two. Status fields are null when S is
#       missing or unreadable.
#
# Exit codes: 0 — the JSON object was printed (whatever it reports);
# 2 — usage error; 1 — internal failure (jq missing).

emulate -L zsh
setopt pipe_fail

usage() {
  print -u2 -r -- "usage: round-op.zsh gate-wait --gate-dir G [--max-s N]"
  print -u2 -r -- "       round-op.zsh step-result --work-dir W --round R --kind K [--gate-dir G]"
  print -u2 -r -- "       round-op.zsh write-handoffs --work-dir W --json ARRAY"
  print -u2 -r -- "       round-op.zsh loop --status-file S -- ARGV..."
  print -u2 -r -- "exit 0 printed, 2 usage, 1 internal."
}

command -v jq >/dev/null 2>&1 || { print -u2 -r -- "round-op: jq not found"; exit 1; }

local here="${0:A:h}"
local scripts="${here:h}/scripts"

(( $# >= 1 )) || { usage; exit 2; }
local op="$1"; shift

local gate_dir="" work_dir="" round="" kind="" json="" status_file="" max_s=540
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
    --) shift; argv_loop=("$@"); break ;;
    -h|--help) usage; exit 0 ;;
    *) print -u2 -r -- "round-op: unknown argument: $1"; usage; exit 2 ;;
  esac
done

# Last non-blank stderr line, the scripts' one reason.
_reason() { print -r -- "$1" | sed '/^[[:space:]]*$/d' | tail -n 1; }

case "$op" in
  gate-wait)
    [[ -n "$gate_dir" ]] || { print -u2 -r -- "round-op: gate-wait needs --gate-dir"; exit 2; }
    [[ "$max_s" == <-> ]] || { print -u2 -r -- "round-op: --max-s must be a non-negative integer"; exit 2; }
    local end=$(( $(date +%s) + max_s )) pgid
    until [[ -e "$gate_dir/gate.done" ]]; do
      pgid="$(cat -- "$gate_dir/gate.pgid" 2>/dev/null)"
      if [[ "$pgid" != <-> ]] || ! kill -0 -- "-$pgid" 2>/dev/null; then
        sleep 2
        [[ -e "$gate_dir/gate.done" ]] && break
        print -r -- '{"state":"gate-gone"}'; exit 0
      fi
      (( $(date +%s) < end )) || { print -r -- '{"state":"gate-pending"}'; exit 0; }
      sleep 5
    done
    print -r -- '{"state":"gate-done"}'
    ;;

  step-result)
    [[ -n "$work_dir" && "$round" == <1-> && "$kind" == (panel|fix|decide|risk) ]] \
      || { print -u2 -r -- "round-op: step-result needs --work-dir, --round >= 1 and --kind panel|fix|decide|risk"; exit 2; }
    local ofile="$work_dir/outcome-$round-$kind.json" out err errf
    local outcome=null outcome_error=null verdict=null verdict_error=null
    errf="$(mktemp)" || { print -u2 -r -- "round-op: mktemp failed"; exit 1; }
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
    local gate=null
    if [[ -n "$gate_dir" ]]; then
      local gexit=null gsfile=null gsum=null raw
      raw="$(cat -- "$gate_dir/gate.exit" 2>/dev/null | tr -d '[:space:]')"
      [[ "$raw" == <-> ]] && gexit="$raw"
      if [[ -r "$gate_dir/gate.json" ]] && gsum="$(jq -c '.' -- "$gate_dir/gate.json" 2>/dev/null)" \
         && [[ -n "$gsum" ]]; then
        gsfile="$(jq -Rn --arg p "${gate_dir:A}/gate.json" '$p')"
      else
        gsum=null
      fi
      gate="$(jq -cn --argjson e "$gexit" --argjson f "$gsfile" --argjson s "$gsum" \
        '{exit:$e, summary_file:$f, summary:$s}')"
    fi
    jq -cn --argjson o "$outcome" --argjson oe "$outcome_error" \
      --argjson v "$verdict" --argjson ve "$verdict_error" --argjson g "$gate" --arg hasg "${gate_dir:+1}" \
      '{outcome:$o, outcome_error:$oe, verdict:$v, verdict_error:$ve}
       + (if $hasg == "1" then {gate:$g} else {} end)'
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

  loop)
    [[ -n "$status_file" ]] && (( ${#argv_loop} >= 1 )) \
      || { print -u2 -r -- "round-op: loop needs --status-file and -- ARGV"; exit 2; }
    "${argv_loop[@]}" >/dev/null
    local rc=$?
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
    jq -cn --argjson rc "$rc" --argjson p "$proj" --arg sf "$status_file" \
      '{exit_code: $rc} + $p + {status_file: $sf}'
    ;;

  -h|--help) usage; exit 0 ;;
  *) print -u2 -r -- "round-op: unknown operation: $op"; usage; exit 2 ;;
esac
