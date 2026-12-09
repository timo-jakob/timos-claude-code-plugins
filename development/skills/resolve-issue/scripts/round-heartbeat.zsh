#!/usr/bin/env zsh
# round-heartbeat.zsh — the heartbeat of a review round's long-running leaf,
# and the stall report read from it (#3446, epic #3441).
#
# Why: a workflow script has no clock, so it cannot time a leaf out, and a
# round that runs in the background must not hang unnoticed. The round's
# detached gate is one such leaf. Its launch starts `watch` inside the gate's
# process group; `watch` writes the gate's heartbeat only while the gate's
# output grows, so a heartbeat shows progress, not only a live process. The
# workflow's gate wait (round-op.zsh gate-wait) reads it through `report` and
# ends the round when the leaf has been silent past its threshold.
#
# A heartbeat is the file heartbeat-<leaf>.json in the leaf's directory, for the
# gate the gate's own directory beside gate.done and gate.pgid:
#   {"leaf": "gate", "ts": <epoch seconds of the write>, "finished": false}
# It is written to a temporary file and renamed into place, so a reader never
# sees half of one.
#
# Usage:
#   round-heartbeat.zsh write  --dir D --leaf L [--finished]
#       Write one heartbeat for leaf L into D, or its finished mark.
#   round-heartbeat.zsh watch  --dir D --leaf L --output F --done F --pid P
#       The writer a launch starts inside the leaf's process group. It writes
#       one heartbeat at once, then checks every INTERVAL_S seconds and writes
#       one more only when F has grown since the last write. When the --done
#       file appears it writes the finished mark and exits 0. When process P
#       (the shell that runs the leaf, alive until the --done file is written)
#       is gone without the --done file, it exits 0 with no mark, so it never
#       keeps a dead leaf's group alive.
#   round-heartbeat.zsh report --dir D [--started L]...
#       Read every heartbeat in D and print ONE JSON line:
#         {"leaves":[{"leaf":"gate","state":"live|silent|finished",
#                     "silent_s":<int or null>}],"silent":["gate"]}
#       silent_s is the seconds since the leaf's last write. A leaf is silent
#       when it is not finished and silent_s passes its threshold. A leaf named
#       with --started that has no heartbeat file is measured from its launch,
#       the time <leaf>.pgid in D was written: live until that age passes the
#       threshold, silent after. With no <leaf>.pgid either it is silent, with
#       silent_s null, since nothing records when it was last heard.
#
# The interval and each leaf's threshold are fixed constants below, with no
# flag, environment variable or setting that changes them (#3446 criterion 9).
# The one leaf is `gate`; any other leaf name is a usage error.
#
# Exit codes:
#   write, watch — 0 written / ended, 2 usage, 1 internal (a write failed).
#   report       — 0 no leaf silent, 3 at least one silent, 2 usage,
#                  1 internal (jq missing, an unreadable heartbeat file).
emulate -L zsh
setopt pipe_fail no_unset
zmodload zsh/datetime
zmodload -F zsh/stat b:zstat

# INTERVAL_S — how often `watch` checks the output and may write a heartbeat.
readonly INTERVAL_S=5
# GATE_THRESHOLD_S — seconds of silence after which the gate is reported
# silent. Set from the longest silent stretch of the gate's output measured on
# healthy whole-suite run-gate.zsh runs on this repo, with margin (the PR that
# set it, #3446, names the runs). run-gate.zsh's parallel bats keeps each
# file's output in order, so one slow file silences gate.log for about its own
# wall time: the longest stretch measured was 385 s, and 1200 s is about three
# times that.
readonly GATE_THRESHOLD_S=1200

local usage="usage: round-heartbeat.zsh write --dir D --leaf L [--finished]
       round-heartbeat.zsh watch --dir D --leaf L --output F --done F --pid P
       round-heartbeat.zsh report --dir D [--started L]...
exit (report): 0 none silent, 3 one or more silent, 2 usage, 1 internal."

_usage() { print -u2 -r -- "round-heartbeat: $1"; print -u2 -r -- "$usage"; exit 2 }

# _threshold L — the leaf's fixed threshold in seconds.
_threshold() {
  case "$1" in
    gate) print -r -- $GATE_THRESHOLD_S ;;
  esac
}

_leaf_ok() { [[ "$1" == gate ]] }

# _write D L FINISHED — one heartbeat, renamed into place.
_write() {
  local f="$1/heartbeat-$2.json" tmp
  tmp="$1/.heartbeat-$2.json.$$" || return 1
  jq -cn --arg l "$2" --argjson ts "${EPOCHSECONDS}" --argjson fin "$3" \
    '{leaf: $l, ts: $ts, finished: $fin}' > "$tmp" 2>/dev/null \
    && mv -f -- "$tmp" "$f" 2>/dev/null \
    || { rm -f -- "$tmp" 2>/dev/null; return 1; }
}

# _size F — F's size in bytes, 0 when it cannot be read. zstat, never the
# external stat: its flags differ between BSD and GNU.
_size() { local -a s; zstat -A s +size -- "$1" 2>/dev/null && print -r -- "$s[1]" || print -r -- 0; }

(( $# > 0 )) || _usage "no subcommand"
local cmd="$1"; shift
case "$cmd" in
  write|watch|report) ;;
  -h|--help) print -r -- "$usage"; exit 0 ;;
  *) _usage "unknown subcommand: $cmd" ;;
esac

command -v jq >/dev/null 2>&1 || { print -u2 -r -- "round-heartbeat: jq not found"; exit 1; }

local dir="" leaf="" output="" donef="" pid="" finished=false
local -a started
while (( $# > 0 )); do
  case "$1" in
    --dir)      (( $# >= 2 )) && [[ -n "$2" ]] || _usage "--dir needs a value"; dir="$2"; shift 2 ;;
    --leaf)     [[ "$cmd" != report ]] || _usage "--leaf is not a flag of report"
                (( $# >= 2 )) && [[ -n "$2" ]] || _usage "--leaf needs a value"; leaf="$2"; shift 2 ;;
    --finished) [[ "$cmd" == write ]] || _usage "--finished is a flag of write only"; finished=true; shift ;;
    --output)   [[ "$cmd" == watch ]] || _usage "--output is a flag of watch only"
                (( $# >= 2 )) && [[ -n "$2" ]] || _usage "--output needs a value"; output="$2"; shift 2 ;;
    --done)     [[ "$cmd" == watch ]] || _usage "--done is a flag of watch only"
                (( $# >= 2 )) && [[ -n "$2" ]] || _usage "--done needs a value"; donef="$2"; shift 2 ;;
    --pid)      [[ "$cmd" == watch ]] || _usage "--pid is a flag of watch only"
                (( $# >= 2 )) && [[ "$2" == <1-> ]] || _usage "--pid needs a process id"; pid="$2"; shift 2 ;;
    --started)  [[ "$cmd" == report ]] || _usage "--started is a flag of report only"
                (( $# >= 2 )) && [[ -n "$2" ]] || _usage "--started needs a leaf"
                _leaf_ok "$2" || _usage "unknown leaf: $2"; started+=("$2"); shift 2 ;;
    *) _usage "unknown argument: $1" ;;
  esac
done

[[ -n "$dir" ]] || _usage "$cmd needs --dir"
if [[ "$cmd" != report ]]; then
  [[ -n "$leaf" ]] || _usage "$cmd needs --leaf"
  _leaf_ok "$leaf" || _usage "unknown leaf: $leaf"
fi

case "$cmd" in
  write)
    [[ -d "$dir" ]] || { print -u2 -r -- "round-heartbeat: no such directory: $dir"; exit 1; }
    _write "$dir" "$leaf" "$finished" || { print -u2 -r -- "round-heartbeat: could not write the heartbeat in $dir"; exit 1; }
    ;;

  watch)
    [[ -n "$output" && -n "$donef" && -n "$pid" ]] || _usage "watch needs --output, --done and --pid"
    [[ -d "$dir" ]] || { print -u2 -r -- "round-heartbeat: no such directory: $dir"; exit 1; }
    _write "$dir" "$leaf" false || { print -u2 -r -- "round-heartbeat: could not write the heartbeat in $dir"; exit 1; }
    local last; last="$(_size "$output")"
    local next=$(( EPOCHSECONDS + INTERVAL_S )) now size
    while true; do
      if [[ -e "$donef" ]]; then
        _write "$dir" "$leaf" true; exit 0
      fi
      kill -0 "$pid" 2>/dev/null || exit 0
      now=$EPOCHSECONDS
      if (( now >= next )); then
        size="$(_size "$output")"
        if (( size > last )); then
          _write "$dir" "$leaf" false
          last=$size
        fi
        next=$(( now + INTERVAL_S ))
      fi
      sleep 1
    done
    ;;

  report)
    [[ -d "$dir" ]] || { print -u2 -r -- "round-heartbeat: no such directory: $dir"; exit 1; }
    local now=$EPOCHSECONDS entries="[]" f l doc ts fin st silent_s th
    local -A seen
    local -a mt
    for f in "$dir"/heartbeat-*.json(N); do
      l="${${f:t}#heartbeat-}"; l="${l%.json}"
      _leaf_ok "$l" || continue
      doc="$(jq -ce 'select(type == "object" and (.ts | type == "number") and (.finished | type == "boolean"))' -- "$f" 2>/dev/null)" \
        || { print -u2 -r -- "round-heartbeat: unreadable heartbeat: $f"; exit 1; }
      ts="$(jq -r '.ts | floor' <<<"$doc")"; fin="$(jq -r '.finished' <<<"$doc")"
      silent_s=$(( now - ts )); (( silent_s < 0 )) && silent_s=0
      th="$(_threshold "$l")"
      if [[ "$fin" == true ]]; then st=finished
      elif (( silent_s > th )); then st=silent
      else st=live; fi
      entries="$(jq -c --arg l "$l" --arg st "$st" --argjson s "$silent_s" \
        '. + [{leaf: $l, state: $st, silent_s: $s}]' <<<"$entries")"
      seen[$l]=1
    done
    for l in "${started[@]}"; do
      (( ${+seen[$l]} )) && continue
      if zstat -A mt +mtime -- "$dir/$l.pgid" 2>/dev/null; then
        silent_s=$(( now - mt[1] )); (( silent_s < 0 )) && silent_s=0
        if (( silent_s > $(_threshold "$l") )); then st=silent; else st=live; fi
      else
        silent_s=null; st=silent
      fi
      entries="$(jq -c --arg l "$l" --arg st "$st" --argjson s "$silent_s" \
        '. + [{leaf: $l, state: $st, silent_s: $s}]' <<<"$entries")"
      seen[$l]=1
    done
    local out; out="$(jq -c '{leaves: ., silent: [.[] | select(.state == "silent") | .leaf]}' <<<"$entries")" \
      || { print -u2 -r -- "round-heartbeat: could not build the report"; exit 1; }
    print -r -- "$out"
    [[ "$(jq -r '.silent | length' <<<"$out")" == 0 ]] || exit 3
    ;;
esac
exit 0
