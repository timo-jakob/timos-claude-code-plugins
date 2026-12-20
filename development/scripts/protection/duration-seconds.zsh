#!/usr/bin/env zsh
# How many seconds is an ISO-8601 duration of a protection scheme (#3270)?
#
#   duration-seconds.zsh <duration>
#
# The contract is ARCHITECTURE.md, *Protection scheme (`protection-scheme/v1`)*.
# A duration is `P`, then optional weeks and days, then optionally `T` with
# optional hours and minutes, each a whole number, in that order, with at least
# one of the four present: `P2W`, `P14D`, `P1W2D`, `PT24H`, `P1DT12H`, `PT15M`.
# The same length written two ways prints the same number: `P14D` and `P2W`,
# `PT24H` and `P1D`.
#
# Months and years have no fixed length, and seconds are finer than a scheme
# measures, so neither is a duration here.
#
# Exit codes:
#   0 a duration (stdout: the number of seconds)
#   2 a usage error, or anything that is not such a duration — stderr's first
#     line is `duration: unsupported: <value>`, its second line the reason

emulate -L zsh
setopt extended_glob
set -uo pipefail

local me="${0:t}"

usage() {
  print -r -- "usage: $me <duration>" >&2
  exit 2
}

# unsupported <value> <reason> — the one rejection, two stderr lines
unsupported() {
  print -r -- "duration: unsupported: $1" >&2
  print -r -- "duration: $2" >&2
  exit 2
}

(( $# == 1 )) || usage
case "$1" in
  -h|--help) print -r -- "usage: $me <duration>"; exit 0 ;;
esac

local value="$1"
local -i weeks=0 days=0 hours=0 minutes=0

local date_part time_part
if [[ "$value" == P*T* ]]; then
  date_part="${${value#P}%%T*}"
  time_part="${value#*T}"
elif [[ "$value" == P* ]]; then
  date_part="${value#P}"
  time_part=""
else
  unsupported "$value" "not an ISO-8601 duration: it must begin with P"
fi

# Name what is wrong before the shape check, so a month, a year or a second
# reads as such and never as a generic malformed value.
[[ "$date_part" == *(#i)[YM]* ]] && \
  unsupported "$value" "months and years have no fixed length: write weeks, days, hours or minutes"
[[ "$time_part" == *(#i)S* ]] && \
  unsupported "$value" "seconds are finer than a protection scheme measures: write minutes or more"

local -a m
if [[ "$date_part" =~ '^(([0-9]+)W)?(([0-9]+)D)?$' ]]; then
  m=( "${match[@]}" )
  [[ -n "${m[2]}" ]] && weeks=$(( 10#${m[2]} ))
  [[ -n "${m[4]}" ]] && days=$(( 10#${m[4]} ))
else
  unsupported "$value" "not a duration of weeks, days, hours and minutes, each a whole number, in that order"
fi

if [[ "$value" == *T* ]]; then
  if [[ -n "$time_part" && "$time_part" =~ '^(([0-9]+)H)?(([0-9]+)M)?$' ]]; then
    m=( "${match[@]}" )
    [[ -n "${m[2]}" ]] && hours=$(( 10#${m[2]} ))
    [[ -n "${m[4]}" ]] && minutes=$(( 10#${m[4]} ))
  else
    unsupported "$value" "not a duration of weeks, days, hours and minutes, each a whole number, in that order"
  fi
fi

# `P` alone, or `P` with an empty `T`, names no length at all
[[ -n "$date_part" || -n "$time_part" ]] || \
  unsupported "$value" "not a duration of weeks, days, hours and minutes: it names none of them"

print -r -- $(( weeks * 604800 + days * 86400 + hours * 3600 + minutes * 60 ))
