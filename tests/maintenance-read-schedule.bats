#!/usr/bin/env bats
#
# #3216: a repo declares scheduled maintenance with the optional `schedule:` key
# of .maintenance.yml, and read-schedule.zsh prints the declaration with every
# default filled in. The key carries no times: a time-like key is refused.
# Every fixture is invented.

bats_require_minimum_version 1.5.0

load assertions

setup() {
  unset GIT_DIR GIT_WORK_TREE GIT_COMMON_DIR GIT_INDEX_FILE GITHUB_ACTIONS
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  READ="$REPO_ROOT/development/skills/maintenance/scripts/read-schedule.zsh"
  REPO="$BATS_TEST_TMPDIR/repo"
  mkdir -p "$REPO"
  [ -x "$READ" ]
}

DEFAULT_DAYS='["mon","tue","wed","thu","fri","sat","sun"]'
DEFAULT_CONCERNS='["security","dependencies","bugs","codequality","topic"]'
DEFAULT_CAPS='{"security":5,"dependencies":5,"bugs":5,"codequality":10,"topic":10}'

declare_yml() {
  printf '%s\n' "$1" > "$REPO/.maintenance.yml"
}

read_schedule() {
  run --separate-stderr zsh "$READ" --repo-dir "$REPO"
}

# the whole default declaration, with `enabled` as given
defaults_with() {
  printf '{"enabled":%s,"days":%s,"concerns":%s,"caps":%s,"open_queue_cap":5}' \
    "$1" "$DEFAULT_DAYS" "$DEFAULT_CONCERNS" "$DEFAULT_CAPS"
}

@test "no .maintenance.yml: enabled false with every default, exit 0" {
  read_schedule
  [ "$status" -eq 0 ]
  [ "$output" = "$(defaults_with false)" ]
  [ -z "$stderr" ]
}

@test "the current directory is the default --repo-dir" {
  declare_yml 'schedule: true'
  cd "$REPO"
  run --separate-stderr zsh "$READ"
  [ "$status" -eq 0 ]
  [ "$output" = "$(defaults_with true)" ]
}

@test "no schedule: key, an empty one, schedule: false or an empty file: enabled false, exit 0" {
  local body
  for body in 'primary: python' 'schedule:' 'schedule: false' '# only a comment' ''; do
    declare_yml "$body"
    read_schedule
    [ "$status" -eq 0 ]
    [ "$output" = "$(defaults_with false)" ]
  done
}

@test "the short form schedule: true turns it on with every default" {
  declare_yml $'primary: claude-plugin\nschedule: true'
  read_schedule
  [ "$status" -eq 0 ]
  [ "$output" = "$(defaults_with true)" ]
}

@test "the long form with no keys is on with every default" {
  declare_yml 'schedule: {}'
  read_schedule
  [ "$status" -eq 0 ]
  [ "$output" = "$(defaults_with true)" ]
}

@test "long form: days alone overrides the days, in week order without repeats" {
  declare_yml $'schedule:\n  days: [sun, mon, wed, mon]'
  read_schedule
  [ "$status" -eq 0 ]
  [ "$(jq -c .days <<<"$output")" = '["mon","wed","sun"]' ]
  [ "$(jq -c 'del(.days)' <<<"$output")" = "$(defaults_with true | jq -c 'del(.days)')" ]
}

@test "long form: concerns alone overrides the concerns, in the run's concern order" {
  declare_yml $'schedule:\n  concerns: [topic, bugs, security]'
  read_schedule
  [ "$status" -eq 0 ]
  [ "$(jq -c .concerns <<<"$output")" = '["security","bugs","topic"]' ]
  [ "$(jq -c 'del(.concerns)' <<<"$output")" = "$(defaults_with true | jq -c 'del(.concerns)')" ]
}

@test "long form: caps overrides only the caps it names, and a cap of 0 is allowed" {
  declare_yml $'schedule:\n  caps:\n    bugs: 2\n    topic: 0'
  read_schedule
  [ "$status" -eq 0 ]
  [ "$(jq -c .caps <<<"$output")" = '{"security":5,"dependencies":5,"bugs":2,"codequality":10,"topic":0}' ]
  [ "$(jq -c 'del(.caps)' <<<"$output")" = "$(defaults_with true | jq -c 'del(.caps)')" ]
}

@test "long form: open_queue_cap alone overrides the open-queue cap, 0 allowed" {
  declare_yml $'schedule:\n  open_queue_cap: 0'
  read_schedule
  [ "$status" -eq 0 ]
  [ "$(jq -c .open_queue_cap <<<"$output")" = '0' ]
  [ "$(jq -c 'del(.open_queue_cap)' <<<"$output")" = "$(defaults_with true | jq -c 'del(.open_queue_cap)')" ]
}

@test "long form: every key at once" {
  declare_yml 'schedule: {days: [fri], concerns: [dependencies], caps: {security: 1, codequality: 3}, open_queue_cap: 2}'
  read_schedule
  [ "$status" -eq 0 ]
  [ "$output" = '{"enabled":true,"days":["fri"],"concerns":["dependencies"],"caps":{"security":1,"dependencies":5,"bugs":5,"codequality":3,"topic":10},"open_queue_cap":2}' ]
}

# ---- refusals: exit 1, stderr `schedule: <key>: <problem>`, nothing on stdout --

refused() {
  declare_yml "$1"
  read_schedule
  [ "$status" -eq 1 ]
  [ -z "$output" ]
  [ "$stderr" = "$2" ]
}

@test "an unknown day is refused" {
  refused 'schedule: {days: [mon, funday]}' \
    'schedule: days: unknown value "funday" — allowed: mon, tue, wed, thu, fri, sat, sun'
}

@test "a day not spelled as a three-letter lower-case name is refused" {
  refused 'schedule: {days: [Monday]}' \
    'schedule: days: unknown value "Monday" — allowed: mon, tue, wed, thu, fri, sat, sun'
}

@test "an unknown concern is refused" {
  refused 'schedule: {concerns: [security, docs]}' \
    'schedule: concerns: unknown value "docs" — allowed: security, dependencies, bugs, codequality, topic'
}

@test "an empty days or concerns list is refused" {
  refused 'schedule: {days: []}' 'schedule: days: must not be empty'
  refused 'schedule: {concerns: []}' 'schedule: concerns: must not be empty'
}

@test "days or concerns that is not a list is refused" {
  refused 'schedule: {days: mon}' 'schedule: days: must be a list of mon, tue, wed, thu, fri, sat, sun'
  refused $'schedule:\n  concerns:' \
    'schedule: concerns: must be a list of security, dependencies, bugs, codequality, topic'
}

@test "a negative cap is refused" {
  refused 'schedule: {caps: {security: -1}}' 'schedule: caps.security: must be a non-negative integer, got -1'
}

@test "a cap that is not an integer is refused" {
  refused 'schedule: {caps: {topic: 1.5}}' 'schedule: caps.topic: must be a non-negative integer, got 1.5'
  refused 'schedule: {caps: {bugs: "3"}}' 'schedule: caps.bugs: must be a non-negative integer, got "3"'
}

@test "a cap for an unknown concern, or caps that is not a mapping, is refused" {
  refused 'schedule: {caps: {docs: 1}}' \
    'schedule: caps.docs: unknown concern — allowed: security, dependencies, bugs, codequality, topic'
  refused 'schedule: {caps: [1]}' 'schedule: caps: must be a mapping of a concern to a cap'
}

@test "a negative or non-integer open_queue_cap is refused" {
  refused 'schedule: {open_queue_cap: -2}' 'schedule: open_queue_cap: must be a non-negative integer, got -2'
  refused 'schedule: {open_queue_cap: "5"}' 'schedule: open_queue_cap: must be a non-negative integer, got "5"'
}

@test "each time-like key is refused with a line saying working windows are set per Mac" {
  local key
  for key in time start cutoff window; do
    refused "schedule: {days: [mon], $key: \"02:00\"}" \
      "schedule: $key: times are not set in .maintenance.yml — working windows are set per Mac"
  done
}

@test "a time-like key is reported before any other problem" {
  refused 'schedule: {days: [funday], cutoff: "07:00"}' \
    'schedule: cutoff: times are not set in .maintenance.yml — working windows are set per Mac'
}

@test "any other unknown key is refused" {
  refused 'schedule: {nightly: true}' 'schedule: nightly: unknown key — allowed: days, concerns, caps, open_queue_cap'
}

@test "a schedule: value that is neither true, false nor a mapping is refused" {
  local body
  for body in 'schedule: nightly' 'schedule: [mon]' 'schedule: 1'; do
    refused "$body" 'schedule: must be true, false or a mapping of days, concerns, caps, open_queue_cap'
  done
}

@test "a file that is not a YAML mapping exits 1" {
  local body
  for body in 'a: [unclosed' 'just a scalar' '- a list'; do
    declare_yml "$body"
    read_schedule
    [ "$status" -eq 1 ]
    [ -z "$output" ]
    contains "$stderr" "cannot parse $REPO/.maintenance.yml as a YAML mapping"
  done
}

@test "a yq that is not mikefarah's exits 1 naming the install line" {
  local bin="$BATS_TEST_TMPDIR/bin"
  mkdir -p "$bin"
  printf '#!/bin/sh\necho "yq 3.4.3"\n' > "$bin/yq"
  chmod +x "$bin/yq"
  declare_yml 'schedule: true'
  PATH="$bin:$PATH" run --separate-stderr zsh "$READ" --repo-dir "$REPO"
  [ "$status" -eq 1 ]
  contains "$stderr" "yq (mikefarah, v4) is required"
  contains "$stderr" "brew install yq"
}

@test "usage errors exit 2" {
  run --separate-stderr zsh "$READ" --bogus
  [ "$status" -eq 2 ]
  contains "$stderr" "unknown argument '--bogus'"
  run --separate-stderr zsh "$READ" --repo-dir
  [ "$status" -eq 2 ]
  contains "$stderr" "--repo-dir needs a value"
  run --separate-stderr zsh "$READ" --repo-dir "$REPO" --repo-dir "$REPO"
  [ "$status" -eq 2 ]
  contains "$stderr" "--repo-dir given twice"
  run --separate-stderr zsh "$READ" --repo-dir "$BATS_TEST_TMPDIR/missing"
  [ "$status" -eq 2 ]
  contains "$stderr" "is not a directory"
}
