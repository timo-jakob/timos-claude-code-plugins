#!/usr/bin/env zsh
# Read a repo's scheduled-maintenance declaration, the optional `schedule:` key
# of .maintenance.yml (#3216). ARCHITECTURE.md, *Scheduled maintenance
# declaration (`schedule:`)*, is the contract. The key says the repo WANTS
# scheduled maintenance, on which days, for which concerns and with which caps.
# It carries no times: working windows are set per Mac, never in the repo.
# A run does not apply its caps or open_queue_cap: a run reads `budget:` (#3214).
#
#   schedule: true                    # on, every default
#   schedule:                         # on, each key overriding its default
#     days: [mon, wed, fri]           # default: all seven days
#     concerns: [security, bugs]      # default: security, dependencies, bugs,
#                                     #          codequality, topic
#     caps: { security: 2, topic: 0 } # default: 5/5/5/10/10, in that order
#     open_queue_cap: 3               # default: 5
#
# Usage:
#   read-schedule.zsh [--repo-dir <dir>]    (default: the current directory)
#
# stdout (exit 0): one JSON object with every default filled in,
#   {"enabled": bool, "days": [...], "concerns": [...], "caps": {...},
#    "open_queue_cap": n}
# `days` lists days in week order (mon … sun) and `concerns` in the run's
# concern order, each without repeats; `caps` always carries all five concerns.
# No .maintenance.yml, no `schedule:` key, an empty `schedule:` and
# `schedule: false` each print `enabled: false` with the defaults, exit 0.
#
# stderr (exit 1): the first problem found, as `schedule: <key>: <problem>`.
# Refused: a time-like key (time, start, cutoff, window), with a line saying
# working windows are set per Mac; any other unknown key; an unknown day or
# concern; an empty `days` or `concerns` list; a cap or open_queue_cap that is
# not a non-negative integer (0 is allowed); a `schedule:` value that is neither
# true, false nor a mapping.
#
# Exit codes:
#   0  read: the declaration, or its absence, printed on stdout
#   1  an invalid declaration (see above); the file could not be parsed as a
#      YAML mapping (a top-level scalar or list included); yq (mikefarah, v4)
#      or jq missing
#   2  usage: an unknown or repeated argument, a missing value, or a
#      --repo-dir that is not a directory

set -uo pipefail

usage() {
  print -u2 "usage: read-schedule.zsh [--repo-dir <dir>]"
  exit 2
}

repo_dir=. seen=false
while (( $# )); do
  case "$1" in
    --repo-dir)
      (( $# >= 2 )) || { print -u2 "read-schedule.zsh: --repo-dir needs a value"; usage; }
      [[ "$seen" == false ]] || { print -u2 "read-schedule.zsh: --repo-dir given twice"; usage; }
      repo_dir="$2" seen=true
      shift 2
      ;;
    *) print -u2 "read-schedule.zsh: unknown argument '$1'"; usage ;;
  esac
done
[[ -d "$repo_dir" ]] || { print -u2 "read-schedule.zsh: --repo-dir '$repo_dir' is not a directory"; usage; }

command -v jq >/dev/null 2>&1 || { print -u2 "read-schedule.zsh: jq not found"; exit 1; }

file="$repo_dir/.maintenance.yml"
declaration='{"schedule": null}'
if [[ -f "$file" ]]; then
  # Only mikefarah's yq: python-yq is a different query language.
  [[ "$(yq --version 2>&1)" == *mikefarah* ]] || {
    print -u2 "read-schedule.zsh: yq (mikefarah, v4) is required to read $file — install it with: brew install yq"
    exit 1
  }
  # The whole document, so a top-level scalar or list is caught below; an empty
  # file reads as null, which declares nothing.
  document="$(yq -o=json -I=0 '.' "$file" 2>/dev/null)" &&
    declaration="$(print -r -- "$document" | jq -c 'if . == null then {schedule: null}
      elif type == "object" then {schedule: .schedule} else error("not a mapping") end' 2>/dev/null)" &&
    [[ -n "$declaration" ]] || {
    print -u2 "read-schedule.zsh: cannot parse $file as a YAML mapping"
    exit 1
  }
fi

result="$(print -r -- "$declaration" | jq -c '
  def days: ["mon", "tue", "wed", "thu", "fri", "sat", "sun"];
  def concerns: ["security", "dependencies", "bugs", "codequality", "topic"];
  def defaults: {enabled: true, days: days, concerns: concerns,
    caps: {security: 5, dependencies: 5, bugs: 5, codequality: 10, topic: 10}, open_queue_cap: 5};
  def count: type == "number" and . >= 0 and . == floor;
  def problem($key; $text): {error: "schedule: \($key): \($text)"};
  # a list of names from $allowed, returned in $allowed order without repeats
  def names($key; $allowed):
    if type != "array" then problem($key; "must be a list of \($allowed | join(", "))")
    elif length == 0 then problem($key; "must not be empty")
    elif any(.[]; (type != "string") or (. as $n | $allowed | index([$n]) | not)) then
      (first(.[] | select((type != "string") or (. as $n | $allowed | index([$n]) | not))) | tojson) as $bad
      | problem($key; "unknown value \($bad) — allowed: \($allowed | join(", "))")
    else . as $given | {value: [$allowed[] | select(. as $n | $given | index([$n]))]} end;

  .schedule as $s
  | if $s == null or $s == false then {value: (defaults | .enabled = false)}
    elif $s == true then {value: defaults}
    elif ($s | type) != "object" then
      {error: "schedule: must be true, false or a mapping of days, concerns, caps, open_queue_cap"}
    else
      ($s | keys_unsorted) as $keys
      | first(
          ($keys[] | select(IN("time", "start", "cutoff", "window"))
            | problem(.; "times are not set in .maintenance.yml — working windows are set per Mac")),
          ($keys[] | select(IN("days", "concerns", "caps", "open_queue_cap") | not)
            | problem(.; "unknown key — allowed: days, concerns, caps, open_queue_cap")),
          (if $s | has("days") then $s.days | names("days"; days) | select(has("error")) else empty end),
          (if $s | has("concerns") then $s.concerns | names("concerns"; concerns) | select(has("error"))
           else empty end),
          (if $s | has("caps") then
             if ($s.caps | type) != "object" then problem("caps"; "must be a mapping of a concern to a cap")
             else $s.caps | to_entries[]
               | if (.key as $k | concerns | index([$k]) | not) then
                   problem("caps.\(.key)"; "unknown concern — allowed: \(concerns | join(", "))")
                 elif (.value | count | not) then
                   problem("caps.\(.key)"; "must be a non-negative integer, got \(.value | tojson)")
                 else empty end
             end
           else empty end),
          (if ($s | has("open_queue_cap")) and ($s.open_queue_cap | count | not) then
             problem("open_queue_cap"; "must be a non-negative integer, got \($s.open_queue_cap | tojson)")
           else empty end),
          {value: (defaults
            | if $s | has("days") then .days = ($s.days | names("days"; days) | .value) else . end
            | if $s | has("concerns") then .concerns = ($s.concerns | names("concerns"; concerns) | .value)
              else . end
            | if $s | has("caps") then .caps += $s.caps else . end
            | if $s | has("open_queue_cap") then .open_queue_cap = $s.open_queue_cap else . end)}
        )
    end
')" || { print -u2 "read-schedule.zsh: jq failed reading the declaration"; exit 1; }

if [[ "$(print -r -- "$result" | jq -r 'has("error")')" == true ]]; then
  print -u2 -r -- "$(print -r -- "$result" | jq -r .error)"
  exit 1
fi
print -r -- "$result" | jq -c .value
