#!/usr/bin/env zsh
# This Mac's working window for each day of the week (#3217). A window is the
# time a night's maintenance wave starts and the cutoff after which it takes no
# new work. Windows are per Mac, never in a repo: the default is 02:00 to 07:00
# on every day, and CLAUDE_MAINTENANCE_WINDOWS (from the `env` block of the
# user's Claude Code settings.json) overrides any day:
#
#   CLAUDE_MAINTENANCE_WINDOWS='mon-fri=02:00-07:00,sat-sun=03:00-12:00,wed=off'
#
# Comma-separated `<days>=<HH:MM>-<HH:MM>` or `<days>=off` entries, where
# `<days>` is a day (mon … sun) or a range in week order (mon-fri). A day no
# entry names keeps the default. A cutoff earlier than its start crosses
# midnight: the window belongs to the day it starts on.
#
# Usage: parse-windows.zsh   (no arguments). stdout: a JSON array of seven
# {"day", "start", "cutoff", "off", "source": "default" | "override"}, mon … sun;
# an `off` day has `start` and `cutoff` null.
#
# Exit codes: 0 printed · 1 refused, one stderr line `windows: <day>: <problem>`
# (an unreadable entry, a day named twice, a cutoff equal to its start, a window
# running past the next day's start), or jq missing · 2 usage: any argument

set -uo pipefail

(( $# == 0 )) || { print -u2 "usage: parse-windows.zsh   (reads CLAUDE_MAINTENANCE_WINDOWS)"; exit 2; }
command -v jq >/dev/null 2>&1 || { print -u2 "parse-windows.zsh: jq not found"; exit 1; }

result="$(jq -nc --arg spec "${CLAUDE_MAINTENANCE_WINDOWS:-}" '
  def days: ["mon", "tue", "wed", "thu", "fri", "sat", "sun"];
  def at($d): days | index([$d]);
  def mins: split(":") | (.[0] | tonumber) * 60 + (.[1] | tonumber);
  def fail($d; $t): error("windows: \($d): \($t)");
  def expand:
    split("-") as $p
    | if ($p | length) == 1 and at($p[0]) != null then $p
      elif ($p | length) == 2 and at($p[0]) != null and at($p[1]) != null and at($p[0]) < at($p[1])
        then days[at($p[0]):at($p[1]) + 1]
      else fail(.; "not a day or a range in week order — use mon … sun or a range such as mon-fri") end;
  def time($d): if test("^([01][0-9]|2[0-3]):[0-5][0-9]$") then . else fail($d; "\(.) is not a time HH:MM") end;
  try (
    reduce ($spec | split(",")[] | gsub("^\\s+|\\s+$"; "") | select(length > 0)) as $e
      ({};
       ($e | capture("^(?<d>[a-z-]+)=(?<w>.*)$")
         // fail($e; "cannot read the entry — use <days>=HH:MM-HH:MM or <days>=off")) as $m
       | ($m.w | if . == "off" then {off: true, start: null, cutoff: null}
                 else (capture("^(?<s>[^-]+)-(?<c>[^-]+)$") // fail($m.d; "\(.) is not HH:MM-HH:MM or off"))
                   | {off: false, start: (.s | time($m.d)), cutoff: (.c | time($m.d))} end) as $w
       | reduce ($m.d | expand[]) as $d (.;
           if has($d) then fail($d; "named more than once")
           elif ($w.off | not) and $w.start == $w.cutoff then fail($d; "the cutoff equals the start")
           else .[$d] = ($w + {source: "override"}) end))
    | . as $o
    | [days[] | {day: .} + ($o[.] // {off: false, start: "02:00", cutoff: "07:00", source: "default"})
       | {day, start, cutoff, off, source}]
    | . as $all
    | (range(0; 7) as $i | $all[$i] as $w | $all[($i + 1) % 7] as $n
       | select(($w.off | not) and ($n.off | not) and ($w.cutoff | mins) < ($w.start | mins)
           and ($w.cutoff | mins) > ($n.start | mins))
       | fail($w.day; "the window to \($w.cutoff) runs past \($n.day)'"'"'s start at \($n.start)")),
      {value: $all}
  ) catch {error: .}
  | select(has("error") or has("value"))' | head -n 1)" || {
  print -u2 "parse-windows.zsh: jq failed"; exit 1; }

if [[ "$(print -r -- "$result" | jq -r 'has("error")')" == true ]]; then
  print -u2 -r -- "$(print -r -- "$result" | jq -r .error)"
  exit 1
fi
print -r -- "$result" | jq -c .value
