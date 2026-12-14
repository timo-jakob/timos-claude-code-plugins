#!/usr/bin/env zsh
# chain-status.zsh — where a resolve-issue chain run stands, and what waits on
# the human (#3549, epic #3550).
#
# Why: "where are we?" is the most common question in a long chain run, and each
# answer used to be put together by hand from the chain queue, round results,
# gate logs and PR checks. This script reads the durable files the run already
# writes and prints one plain-words report. It reads only: it writes no file and
# every gh call it makes is a read.
#
# Run it from inside the repository whose run you want to see. It reads that
# repository's durable directory,
#
#   $HOME/.claude/resolve-issue/<repo-slug>/<issue>/
#
# <repo-slug> being the slug clean-stop.zsh derives (telemetry-sink-lib.zsh
# tlm_repo_slug of tlm_derive_repo), and that repository's PRs. It never assumes
# the plugin repository.
#
# Usage:
#   chain-status.zsh [N]
#     no argument  report the chain run in progress: of every chain-queue.json
#                  in the repo's bases that still has an entry not done, the
#                  most recently modified one. With none:
#                  `No chain run in progress for <owner/name>.`
#     N            report the chain whose queue names issue N (the most recently
#                  modified, when several do), else N's own base. With neither:
#                  `No run recorded for #N.`
#
# What it reads (the story's own list, #3549):
#   the base of the named issue   chain-queue.json
#   each leaf's base              status.json, clean-stop.json, checkpoint.json
#   each leaf's work-dir          round-<R>-launch.json (its gate.dir),
#                                 round-<R>-result.json,
#                                 handoff-<R>-<kind>.json, outcome-<R>-<kind>.json
#                                 (kind panel|decide|risk|fix), loop-<R>/loop.done,
#                                 decisions-asked.json, decisions-taken.json
#   the gate directory            gate.log (through gate-eta.zsh --json),
#                                 heartbeat-gate.json (through round-heartbeat.zsh
#                                 report), gate.done
# Step verdict files are not read: they live in the root's session scratch
# directory, which nothing durable records.
#
# The leaf's phase, checked in this order:
#   stopped         clean-stop.json is present
#   converged       status.json reports CONVERGED
#   building        no round-1-launch.json
#   between rounds  R, the highest launched round, has its result
#   inside round R: fix (fix handoff, no fix outcome), consolidate (loop-R/
#   with no loop.done), decide, risk (that kind's handoff, no outcome; the round
#   writes both handoffs at once and runs decide first), gate (the panel outcome
#   reports verdict_written and the gate directory has no gate.done), otherwise
#   panel.
#
# An epic entry's tree (read-sub-issues.zsh --tree, plus gh issue view): every
# same-repo node below the entry, at any depth (#3641). A child that is itself
# an epic prints as `#M (an epic)`, indented one level deeper per depth, with
# its own children below it; a closed one reads `closed` and is not descended.
# A node whose read failed reads `state unavailable (it could not be read)`.
# Every other node is a child, one of:
#   merged       the child's queue entry is done, or it is closed as completed
#   skipped      closed as not planned or duplicate
#   in progress  open, with a durable base holding a work-dir, or labelled
#                needs-refinement (a chain run refines it, #2940)
#   queued       open, with neither
#
# The run's PRs: the queue entries' pr and child_prs, plus every open PR whose
# closingIssuesReferences name an issue of the run. Check state follows
# CLAUDE.md's green rule (merge-pr-cycle.zsh _await_settle): pending while any
# check is pending, otherwise green when no check is in the fail bucket; a check
# in the cancel bucket is neutral. A failing gh read never stops the report: the
# PR section says `PR state unavailable: <reason>`, and the last line names it.
#
# The last line is always `Waiting on you: <item>; <item>.` or exactly
# `Waiting on you: nothing.`, unless a GitHub read failed (#3642): an epic's
# tree, a child's state, the PR list or a PR's checks. Then nothing it prints
# is affirmative: the last line reads
# `Waiting on you: <item>; <item> (could not check: <what>).`, or
# `Waiting on you: nothing that could be checked (could not check: <what>).`,
# and an empty In progress section, when an epic's children could not all be
# read, reads `nothing that could be checked is being built (could not check:
# <what>)`. The items are drawn from a closed set: open decisions (an
# open_decisions entry of the leaf's latest round result whose question no
# decisions-asked.json or decisions-taken.json entry names), clean stops (a
# clean-stop.json in any of the run's bases) and approvals (an open run PR whose
# checks have all settled with none failing and whose reviewDecision is
# REVIEW_REQUIRED).
#
# Normal output names no file: a path appears only in an error message.
#
# Exit codes:
#   0  a report was printed, the no-run and no-run-recorded lines included
#   1  internal: jq or gh missing, a helper missing, or a repo slug it cannot
#      derive (no origin remote that names an owner/name)
#   2  usage: a non-numeric or extra argument; usage on stderr, nothing on stdout
#   3  a run file that exists but cannot be read as JSON:
#      `chain-status: cannot read <absolute path>: <reason>` on stderr
#
# Seam (for tests): GH_BIN names the gh binary, as read-sub-issues.zsh reads it.
emulate -L zsh
setopt pipe_fail no_unset extended_glob
zmodload -F zsh/stat b:zstat

local self_dir="${0:A:h}"
local ri="${self_dir}/../../resolve-issue/scripts"
local usage="usage: chain-status.zsh [N]   (N: an issue number)"

# ---- arguments --------------------------------------------------------------
local want=""
if (( $# > 1 )); then
  print -u2 -r -- "chain-status: expected at most one issue number"; print -u2 -r -- "$usage"; exit 2
elif (( $# == 1 )); then
  [[ "$1" == <1-> && "$1" != 0* ]] || {
    print -u2 -r -- "chain-status: not an issue number: $1"; print -u2 -r -- "$usage"; exit 2; }
  want="$1"
fi

# ---- tools ------------------------------------------------------------------
local gh="${GH_BIN:-gh}"
command -v jq >/dev/null 2>&1 || { print -u2 -r -- "chain-status: jq not found on PATH"; exit 1; }
command -v "$gh" >/dev/null 2>&1 || { print -u2 -r -- "chain-status: gh not found ($gh)"; exit 1; }
export GH_BIN="$gh"
local h
for h in clean-stop.zsh gate-eta.zsh round-heartbeat.zsh read-sub-issues.zsh; do
  [[ -x "$ri/$h" ]] || { print -u2 -r -- "chain-status: helper missing: $ri/$h"; exit 1; }
done
source "${self_dir}/../../../scripts/telemetry/telemetry-sink-lib.zsh" 2>/dev/null || {
  print -u2 -r -- "chain-status: cannot load telemetry-sink-lib.zsh"; exit 1; }
[[ -n "${HOME:-}" ]] || { print -u2 -r -- "chain-status: HOME is unset, so there is no durable directory"; exit 1; }

local repo slug slug_dir
repo="$(tlm_derive_repo "$PWD" 2>/dev/null)" || repo=""
slug="$(tlm_repo_slug "$repo" 2>/dev/null)" || slug=""
[[ "$repo" == */* && -n "$slug" ]] || { print -u2 -r -- "chain-status: could not derive the repo slug for $PWD"; exit 1; }
slug_dir="$HOME/.claude/resolve-issue/$slug"

# ---- helpers ----------------------------------------------------------------
# _redact TEXT — one line of a gh error, with anything token-shaped removed.
_redact() {
  local s="${1%%$'\n'*}"
  s="${s//(#b)(gh[pousr]_[A-Za-z0-9_]##)/[redacted]}"
  s="${s//(#b)(github_pat_[A-Za-z0-9_]##)/[redacted]}"
  [[ -n "$s" ]] || s="no reason given"
  print -r -- "${s[1,200]}"
}

# _json FILE — print FILE compacted when it exists; nothing when it does not.
# A file that exists but is not JSON ends the run with exit 3.
_json() {
  local f="$1" out err
  [[ -e "$f" ]] || return 0
  if ! out="$(jq -c . -- "$f" 2>&1)" || [[ -z "$out" ]]; then
    err="$(_redact "${out:-empty file}")"
    print -u2 -r -- "chain-status: cannot read ${f:a}: $err"
    exit 3
  fi
  print -r -- "$out"
}

# _base N — issue N's durable base, from clean-stop.zsh dir.
_base() {
  local d
  d="$("$ri/clean-stop.zsh" dir --repo-dir "$PWD" --issue "$1" 2>/dev/null)" || {
    print -u2 -r -- "chain-status: could not derive the durable directory for #$1"; exit 1; }
  jq -r '.base' <<<"$d"
}

_mtime() { local -a m; zstat -A m +mtime -- "$1" 2>/dev/null && print -r -- "${m[1]}" || print 0; }

_plural() { (( $1 == 1 )) && print -r -- "$1 $2" || print -r -- "$1 $2s"; }

# ---- find the run -----------------------------------------------------------
local queue_file="" queue="" named=""
local -a qdirs
qdirs=( "$slug_dir"/<1->(N/) )
local d q best_m=-1 m
for d in "${qdirs[@]}"; do
  [[ -f "$d/chain-queue.json" ]] || continue
  q="$(_json "$d/chain-queue.json")" || exit $?
  if [[ -n "$want" ]]; then
    jq -e --argjson n "$want" '(.named == $n) or any(.entries[]?; .issue == $n)' <<<"$q" >/dev/null 2>&1 || continue
  else
    jq -e 'any(.entries[]?; .state != "done")' <<<"$q" >/dev/null 2>&1 || continue
  fi
  m="$(_mtime "$d/chain-queue.json")"
  if (( m > best_m )); then best_m=$m; queue_file="$d/chain-queue.json"; queue="$q"; fi
done

local -a lines
# Every scalar the loops below use is declared once here: a zsh `local` of a
# name that is already set prints it, which would land in the report.
local sub sub_rc view vrc kk hs hsil fixes review mine base
if [[ -n "$queue" ]]; then
  named="$(jq -r '.named // empty' <<<"$queue")"
  [[ -n "$named" ]] || named="${${queue_file:h}:t}"
  lines+=( "Chain run #$named in $repo" )
elif [[ -n "$want" ]]; then
  base="$(_base "$want")" || exit $?
  if [[ ! -d "$base" ]]; then
    print -r -- "No run recorded for #$want."; exit 0
  fi
  named="$want"
  lines+=( "Run #$want in $repo" )
else
  print -r -- "No chain run in progress for $repo."; exit 0
fi

# ---- the run's issues -------------------------------------------------------
local -a run_issues leaves rec_prs
local -A child_state child_epic entry_done
local -a waits unread_kids unread_prs

if [[ -n "$queue" ]]; then
  local entries first_open
  entries="$(jq -c '.entries // [] | .[]' <<<"$queue")"
  first_open="$(jq -r '[.entries[]? | select(.state != "done") | .issue][0] // empty' <<<"$queue")"
  rec_prs=( ${(f)"$(jq -r '.entries[]? | (.pr // empty), (.child_prs // [] | .[])' <<<"$queue")"} )
  local e i kind state pr filed word total kids k kv kstate labels st sr nk ind
  lines+=( "" "Queue:" )
  for e in ${(f)entries}; do
    i="$(jq -r '.issue' <<<"$e")"; kind="$(jq -r '.kind // ""' <<<"$e")"
    state="$(jq -r '.state // ""' <<<"$e")"; pr="$(jq -r '.pr // empty' <<<"$e")"
    filed="$(jq -r '.filed_by // empty' <<<"$e")"
    run_issues+=( "$i" )
    [[ "$state" == done ]] && entry_done[$i]=1
    case "$kind" in
      named) word="the named issue" ;;
      blocker) word="a blocker" ;;
      follow-up) word="a follow-up${filed:+ of #$filed}" ;;
      *) word="an entry" ;;
    esac
    if [[ "$state" == done ]]; then st="done${pr:+, PR #$pr}"
    elif [[ "$i" == "$first_open" ]]; then st="in progress"
    else st="queued"; fi
    # Is the entry an epic? Its tree is read only when it is: every same-repo
    # node below it, at any depth (#3641), so a nested epic's leaf counts too.
    sub_rc=0
    sub="$("$ri/read-sub-issues.zsh" --repo "$repo" --tree "$i" 2>/dev/null)" || sub_rc=$?
    if (( sub_rc != 0 && sub_rc != 5 )) || ! jq -e '(.nodes | type) == "array"' <<<"$sub" >/dev/null 2>&1; then
      lines+=( "  #$i, $word: $st (its children could not be read)" )
      unread_kids+=( "the children of #$i" )
      [[ "$state" == done ]] || leaves+=( "$i" )
      continue
    fi
    total="$(jq -r '.nodes[0].total // 0' <<<"$sub")"
    if (( total == 0 )); then
      lines+=( "  #$i, $word: $st" )
      [[ "$state" == done ]] || leaves+=( "$i" )
      continue
    fi
    child_epic[$i]=1
    lines+=( "  #$i, $word (an epic): $st" )
    (( sub_rc == 5 )) && unread_kids+=( "the children below #$(jq -r '.over_limit.path[-2] // .over_limit.path[0]' <<<"$sub")" )
    kids="$(jq -c '.nodes[1:][] | select(.kind != "foreign")' <<<"$sub")"
    for k in ${(f)kids}; do
      kv="$(jq -r '.number' <<<"$k")"; nk="$(jq -r '.kind' <<<"$k")"
      ind=""; repeat $(( 2 + 2 * $(jq -r '.depth' <<<"$k") )) ind+=" "
      run_issues+=( "$kv" )
      if [[ "$nk" == inner ]]; then
        [[ "$(jq -r '.state' <<<"$k")" == CLOSED ]] && lines+=( "$ind#$kv (an epic): closed" ) \
                                                    || lines+=( "$ind#$kv (an epic)" )
        continue
      fi
      if [[ "$nk" == read_failed ]]; then
        child_state[$kv]="state unavailable"
        lines+=( "$ind#$kv: state unavailable (it could not be read)" )
        unread_kids+=( "the state of #$kv" )
        base="$(_base "$kv")" || exit $?
        [[ -d "$base/work-dir" ]] && leaves+=( "$kv" )
        continue
      fi
      if (( ${+entry_done[$kv]} )) || jq -e --argjson n "$kv" 'any(.entries[]?; .issue == $n and .state == "done")' <<<"$queue" >/dev/null 2>&1; then
        kstate="merged"
      else
        base="$(_base "$kv")" || exit $?
        vrc=0
        view="$("$gh" issue view "$kv" --repo "$repo" --json state,stateReason,labels 2>&1)" || vrc=$?
        if (( vrc != 0 )) || ! jq -e 'type == "object"' <<<"$view" >/dev/null 2>&1; then
          kstate="state unavailable: $(_redact "$view")"
          unread_kids+=( "the state of #$kv" )
          [[ -d "$base/work-dir" ]] && leaves+=( "$kv" )
        else
          sr="$(jq -r '.stateReason // "" | ascii_upcase' <<<"$view")"
          if [[ "$(jq -r '.state' <<<"$view")" == CLOSED ]]; then
            case "$sr" in
              NOT_PLANNED|DUPLICATE) kstate="skipped" ;;
              *) kstate="merged" ;;
            esac
          else
            labels="$(jq -r '[.labels[]?.name] | index("needs-refinement") != null' <<<"$view")"
            if [[ -d "$base/work-dir" ]]; then kstate="in progress"; leaves+=( "$kv" )
            elif [[ "$labels" == true ]]; then kstate="in progress (being refined)"
            else kstate="queued"; fi
          fi
        fi
      fi
      child_state[$kv]="$kstate"
      lines+=( "$ind#$kv: $kstate" )
    done
  done
else
  run_issues=( "$named" ); leaves=( "$named" )
fi

# ---- the leaves in progress -------------------------------------------------
local leaf wd status_doc stopped_doc ckpt rmax r launch result gate_dir
local phase blockers part hb eta asked taken n_od
local -a parts launches
lines+=( "" "In progress:" )
local any_leaf=0
for leaf in "${leaves[@]}"; do
  base="$(_base "$leaf")" || exit $?; wd="$base/work-dir"
  [[ -d "$wd" ]] || continue
  any_leaf=1
  status_doc="$(_json "$base/status.json")" || exit $?
  stopped_doc="$(_json "$base/clean-stop.json")" || exit $?
  ckpt="$(_json "$base/checkpoint.json")" || exit $?
  launches=( "$wd"/round-<1->-launch.json(N) )
  rmax=0
  for launch in "${launches[@]}"; do
    r="${${launch:t}#round-}"; r="${r%-launch.json}"
    (( r > rmax )) && rmax=$r
  done
  launch=""; result=""; gate_dir=""
  if (( rmax > 0 )); then
    launch="$(_json "$wd/round-$rmax-launch.json")" || exit $?
    result="$(_json "$wd/round-$rmax-result.json")" || exit $?
    gate_dir="$(jq -r '.gate.dir? // empty' <<<"$launch" 2>/dev/null)"
  fi
  blockers="$(jq -r 'if (.history? | type) == "array" and (.history | length) > 0
      then (.history[-1].blocking // .blocking // empty) else (.blocking // empty) end' <<<"${status_doc:-{\}}" 2>/dev/null)"
  phase=""
  if [[ -n "$stopped_doc" ]]; then phase="stopped (a clean stop, kept for a resume)"
  elif [[ "$(jq -r '.status // ""' <<<"${status_doc:-{\}}")" == CONVERGED ]]; then phase="converged"; blockers=""
  elif (( rmax == 0 )); then phase="building"
  elif [[ -n "$result" ]]; then phase="between rounds"
  else
    for kk in fix risk decide panel; do _json "$wd/handoff-$rmax-$kk.json" >/dev/null; _json "$wd/outcome-$rmax-$kk.json" >/dev/null; done
    if [[ -f "$wd/handoff-$rmax-fix.json" && ! -f "$wd/outcome-$rmax-fix.json" ]]; then phase="fix"
    elif [[ -d "$wd/loop-$rmax" && ! -f "$wd/loop-$rmax/loop.done" ]]; then phase="consolidate"
    elif [[ -f "$wd/handoff-$rmax-decide.json" && ! -f "$wd/outcome-$rmax-decide.json" ]]; then phase="decide"
    elif [[ -f "$wd/handoff-$rmax-risk.json" && ! -f "$wd/outcome-$rmax-risk.json" ]]; then phase="risk"
    elif [[ -n "$gate_dir" && ! -f "$gate_dir/gate.done" ]] \
         && [[ "$(jq -r '.status // ""' -- "$wd/outcome-$rmax-panel.json" 2>/dev/null)" == verdict_written ]]; then phase="gate"
    else phase="panel"; fi
  fi
  parts=( "$phase" )
  # The gate, while the round runs.
  if [[ -n "$gate_dir" && -d "$gate_dir" && -z "$result" && -z "$stopped_doc" && "$phase" != (converged|building) ]]; then
    part=""
    if [[ -f "$gate_dir/gate.log" ]]; then
      eta="$("$ri/gate-eta.zsh" --log "$gate_dir/gate.log" --json 2>/dev/null)" || eta=""
      if [[ -n "$eta" && "$(jq -r '.total // empty' <<<"$eta")" == <-> ]]; then
        part="gate $(jq -r '"\(.done)/\(.total)"' <<<"$eta")"
      else
        part="gate starting"
      fi
    else
      part="gate starting"
    fi
    if [[ -f "$gate_dir/gate.done" ]]; then
      part="$part finished"
    else
      _json "$gate_dir/heartbeat-gate.json" >/dev/null
      hb="$("$ri/round-heartbeat.zsh" report --dir "$gate_dir" --started gate 2>/dev/null)"
      if [[ -n "$hb" ]]; then
        hs="$(jq -r '[.leaves[]? | select(.leaf == "gate")][0].state // ""' <<<"$hb")"
        hsil="$(jq -r '[.leaves[]? | select(.leaf == "gate")][0].silent_s // ""' <<<"$hb")"
        case "$hs" in
          live) part="$part, heartbeat $hsil s ago" ;;
          silent) [[ -n "$hsil" ]] && part="$part, no heartbeat for $hsil s (the gate looks stalled)" \
                                   || part="$part, no heartbeat yet" ;;
        esac
      fi
    fi
    if [[ "$phase" == gate ]]; then parts=( "$part" ); else parts+=( "$part" ); fi
  fi
  [[ "$blockers" == <-> ]] && parts+=( "$(_plural "$blockers" blocker)" )
  if (( rmax > 0 )); then lines+=( "  #$leaf round $rmax: ${(j:, :)parts}" )
  else lines+=( "  #$leaf: ${(j:, :)parts}" ); fi
done
if (( ! any_leaf )); then
  if (( ${#unread_kids} )); then
    lines+=( "  nothing that could be checked is being built (could not check: ${(j:; :)${(@u)unread_kids}})" )
  else
    lines+=( "  nothing is being built right now" )
  fi
fi

# ---- waits: open decisions and clean stops, over every base of the run ------

local issue rlast
for issue in "${(@u)run_issues}"; do
  base="$(_base "$issue")" || exit $?; wd="$base/work-dir"
  [[ -d "$base" ]] || continue
  [[ -n "${child_state[$issue]:-}" && "${child_state[$issue]}" == (merged|skipped) ]] && continue
  if [[ -d "$wd" ]]; then
    rlast=0
    for result in "$wd"/round-<1->-result.json(N); do
      r="${${result:t}#round-}"; r="${r%-result.json}"
      (( r > rlast )) && rlast=$r
    done
    if (( rlast > 0 )); then
      result="$(_json "$wd/round-$rlast-result.json")" || exit $?
      asked="$(_json "$wd/decisions-asked.json")" || exit $?
      taken="$(_json "$wd/decisions-taken.json")" || exit $?
      n_od="$(jq -r --argjson a "${asked:-[]}" --argjson t "${taken:-[]}" '
        ([($a, $t) | if type == "array" then .[] else empty end | .question? // empty]) as $named
        | [.open_decisions? // [] | .[] | select((.question? // "") as $q | ($named | index($q)) == null)] | length' \
        <<<"$result" 2>/dev/null)" || n_od=0
      [[ "$n_od" == <1-> ]] && waits+=( "$(_plural "$n_od" "open decision") on #$issue round $rlast" )
    fi
  fi
  [[ -f "$base/clean-stop.json" ]] && { _json "$base/clean-stop.json" >/dev/null; waits+=( "a clean stop on #$issue" ); }
done

# ---- the run's PRs ----------------------------------------------------------
lines+=( "" "Pull requests:" )
local prl prl_rc=0
prl="$("$gh" pr list --repo "$repo" --state open --limit 200 \
  --json number,closingIssuesReferences,reviewDecision 2>&1)" || prl_rc=$?
if (( prl_rc != 0 )) || ! jq -e 'type == "array"' <<<"$prl" >/dev/null 2>&1; then
  lines+=( "  PR state unavailable: $(_redact "$prl")" )
  unread_prs+=( "the run's PRs" )
else
  local issues_json prs_json p pn rd checks crc verdict summary
  issues_json="$(print -rl -- "${(@u)run_issues}" | jq -sc 'map(tonumber? // empty)')"
  prs_json="$(print -rl -- "${(@u)rec_prs}" | jq -sc 'map(tonumber? // empty)')"
  mine="$(jq -c --argjson is "$issues_json" --argjson ps "$prs_json" '
    [.[] | select((.number as $n | $ps | index($n)) != null
                  or any(.closingIssuesReferences[]?; (.number as $c | $is | index($c)) != null))]
    | sort_by(.number) | .[]' <<<"$prl")"
  if [[ -z "$mine" ]]; then
    lines+=( "  no open PRs" )
  fi
  for p in ${(f)mine}; do
    pn="$(jq -r '.number' <<<"$p")"; rd="$(jq -r '.reviewDecision // ""' <<<"$p")"
    fixes="$(jq -r '[.closingIssuesReferences[]?.number | "#\(.)"] | join(", ")' <<<"$p")"
    crc=0
    checks="$("$gh" pr checks "$pn" --repo "$repo" --json name,state,bucket 2>&1)" || crc=$?
    if ! jq -e 'type == "array"' <<<"$checks" >/dev/null 2>&1; then
      if [[ "$checks" == *"no checks reported"* ]]; then checks="[]"
      else
        lines+=( "  PR #$pn${fixes:+ for $fixes}: PR state unavailable: $(_redact "$checks")" )
        unread_prs+=( "the checks of PR #$pn" ); continue
      fi
    fi
    summary="$(jq -r '
      def n(b): [.[] | select(.bucket == b)] | length;
      (n("pending")) as $pe | (n("fail")) as $f | (n("pass")) as $p | (n("cancel")) as $c | (n("skipping")) as $s
      | (if length == 0 then "no checks"
         elif $pe > 0 then "pending"
         elif $f > 0 then "failing"
         else "green" end) as $v
      | [$v,
         ([ (if $p > 0 then "\($p) pass" else empty end),
            (if $f > 0 then "\($f) fail (" + ([.[] | select(.bucket == "fail") | .name] | join(", ")) + ")" else empty end),
            (if $pe > 0 then "\($pe) pending" else empty end),
            (if $c > 0 then "\($c) neutral (" + ([.[] | select(.bucket == "cancel") | .name + " cancelled"] | join(", ")) + ")" else empty end),
            (if $s > 0 then "\($s) skipped" else empty end) ] | join(", "))]
      | @tsv' <<<"$checks")"
    verdict="${summary%%$'\t'*}"; summary="${summary#*$'\t'}"
    review=""
    case "$rd" in
      APPROVED) review="approved" ;;
      CHANGES_REQUESTED) review="changes requested" ;;
      REVIEW_REQUIRED) review="review required" ;;
    esac
    lines+=( "  PR #$pn${fixes:+ for $fixes}: checks $verdict${summary:+ — $summary}${review:+; $review}" )
    if [[ "$verdict" == (green|"no checks") && "$rd" == REVIEW_REQUIRED ]]; then
      waits+=( "approval of PR #$pn" )
    fi
  done
fi

# ---- the last line ----------------------------------------------------------
lines+=( "" )
local -a unread
unread=( "${(@u)unread_kids}" "${(@u)unread_prs}" )
if (( ${#unread} )); then
  # A failed read never ends in an affirmative `nothing.` (#3642).
  if (( ${#waits} )); then lines+=( "Waiting on you: ${(j:; :)waits} (could not check: ${(j:; :)unread})." )
  else lines+=( "Waiting on you: nothing that could be checked (could not check: ${(j:; :)unread})." ); fi
elif (( ${#waits} )); then lines+=( "Waiting on you: ${(j:; :)waits}." )
else lines+=( "Waiting on you: nothing." ); fi
print -rl -- "${lines[@]}"
exit 0
