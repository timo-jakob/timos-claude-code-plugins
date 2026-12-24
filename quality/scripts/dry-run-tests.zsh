#!/usr/bin/env zsh
# dry-run-tests.zsh — format the acceptance tests quality:acceptance-author
# wrote and run the surface's runner over them in its collect-only mode, before
# anything is sealed (#3833, child 3 of epic #3830).
#
# The agent has no shell, so this is where its tests first meet a runner. No
# implementation exists yet, so the runner only collects: a test that does not
# parse, imports nothing it names or declares no test is an error here, and a
# test that would fail against the product is not. ARCHITECTURE.md (*Acceptance
# author verdict (`acceptance-author/v1`)*, *The dry run*) states the rules.
#
# Usage:
#   dry-run-tests.zsh --repo <dir> --from <bundle>/out --tooling <cli|curl|grpcurl|playwright>
#
#   Every regular file under --from's surface directory (cli/, rest/, grpc/ or
#   web/, the plan's `dir` for the tooling) is a test. Each is formatted in
#   place with the repo's formatter for its kind, when the repo has one, and
#   then collected by the runner for its kind, from --repo:
#     *.bats                      bats: `bats --count`, and the file parsed as bash
#     *.py                        pytest: `python3 -m pytest --collect-only`; ruff format
#     *.spec.ts|js, *.test.ts|js  Playwright (web/ only): `playwright test --list`
#                                 from <repo>/node_modules/.bin; prettier from there
#
# Exit codes:
#   0  every test collects; nothing on stdout (also when the surface directory
#      holds no file)
#   1  errors; one JSON line per error on stdout, {path, line, message}, path
#      as the test will be sealed (tests/acceptance/<surface>/...), line a
#      number or null
#   2  usage: a flag missing, unknown or given twice, an unknown tooling, a
#      --repo or --from that is no directory
#   3  no runner for a test of this tooling in this repo (a kind the tooling
#      has no runner for, or a runner the repo lacks); stderr names the file.
#      Checked before any file is formatted, so an exit 3 changes nothing.

emulate -L zsh
set -uo pipefail
setopt extendedglob

me="dry-run-tests"

usage() {
  print -u2 "usage: dry-run-tests.zsh --repo <dir> --from <bundle>/out --tooling <cli|curl|grpcurl|playwright>"
  exit 2
}

die() { print -u2 -r -- "$me: $2"; exit "$1" }

local -A opt
while (( $# > 0 )); do
  case "$1" in
    --repo|--from|--tooling)
      (( $# >= 2 )) && [[ -n "$2" ]] || { print -u2 -r -- "$me: $1 needs a value"; usage; }
      (( ${+opt[${1#--}]} == 0 )) || { print -u2 -r -- "$me: $1 given twice"; usage; }
      opt[${1#--}]="$2"; shift 2 ;;
    -h|--help) usage ;;
    *) print -u2 -r -- "$me: unknown argument: $1"; usage ;;
  esac
done
local k
for k in repo from tooling; do
  (( ${+opt[$k]} )) || { print -u2 -r -- "$me: --$k is required"; usage; }
done
local -A surface_of=(cli cli curl rest grpcurl grpc playwright web)
(( ${+surface_of[${opt[tooling]}]} )) || { print -u2 -r -- "$me: unknown tooling: ${opt[tooling]}"; usage; }
[[ -d "${opt[repo]}" ]] || { print -u2 -r -- "$me: --repo is not a directory: ${opt[repo]}"; usage; }
[[ -d "${opt[from]}" ]] || { print -u2 -r -- "$me: --from is not a directory: ${opt[from]}"; usage; }
local repo="${opt[repo]:A}" from="${opt[from]:A}" tooling="${opt[tooling]}"
local surface="${surface_of[$tooling]}"

command -v jq >/dev/null 2>&1 || die 3 "jq not found on PATH"

local -a files
files=("$from/$surface"/**/*(DN.))
(( ${#files} )) || exit 0

# kind_of <file>: the runner a test of this tooling takes, or nothing.
kind_of() {
  case "$tooling:${1:t}" in
    playwright:*.(spec|test).(ts|js)) print playwright ;;
    playwright:*) ;;
    *:*.bats) print bats ;;
    *:*.py) print pytest ;;
  esac
}

# --- a runner for every test, before anything is touched ---------------------
local f kind
local -A kinds
for f in "${files[@]}"; do
  kind="$(kind_of "$f")"
  [[ -n "$kind" ]] || die 3 "no runner for ${f#$from/} ($tooling)"
  kinds[$f]="$kind"
done
local -A seen
for kind in "${(@v)kinds}"; do
  (( ${+seen[$kind]} )) && continue
  seen[$kind]=1
  case "$kind" in
    bats) command -v bats >/dev/null 2>&1 || die 3 "no runner for bats tests: bats is not on PATH" ;;
    pytest) python3 -m pytest --version >/dev/null 2>&1 || die 3 "no runner for pytest tests: python3 -m pytest fails" ;;
    playwright) [[ -x "$repo/node_modules/.bin/playwright" ]] \
                  || die 3 "no runner for Playwright tests: $repo/node_modules/.bin/playwright is missing" ;;
  esac
done

local tmp
tmp="$(mktemp -d "${TMPDIR:-/tmp}/dry-run-tests.XXXXXX")" || die 3 "cannot create a scratch directory"
trap 'rm -rf -- "$tmp"' EXIT

local -i errors=0
# report <file> <line or empty> <message>: one JSON error line.
report() {
  jq -nc --arg path "tests/acceptance/${1#$from/}" --arg line "$2" --arg message "$3" \
    '{path: $path, line: (if $line == "" then null else ($line | tonumber) end), message: $message}'
  errors+=1
}
# first_error <log>: the line number and message a runner's output gives, as
# "<line>\t<message>"; the line is empty when the output names none.
first_error() {
  local l n="" msg="" last=""
  for l in "${(@f)$(<"$1")}"; do
    [[ -n "${l//[[:space:]]/}" ]] || continue
    last="$l"
    if [[ -z "$n" && "$l" =~ '(line |:)([0-9]+)(:|,| |$)' ]]; then
      n="${match[2]}"
    fi
    if [[ -z "$msg" && "$l" == E\ * ]]; then
      msg="${${l#E}##[[:space:]]#}"   # pytest's `E   <error>` line
    elif [[ -z "$msg" && "$l" == *rror* ]]; then
      msg="$l"
    fi
  done
  print -r -- "$n"$'\t'"${msg:-$last}"
}

local log res rc
for f in "${files[@]}"; do
  log="$tmp/log"
  case "${kinds[$f]}" in
    bats)
      # bats has no collect-only mode: its test count, and the file parsed as
      # the bash bats turns it into, each `@test` line a function header
      sed -E 's/^([[:space:]]*)@test[[:space:]].*\{[[:space:]]*$/\1__bats_test() {/' "$f" > "$tmp/parsed.bash"
      if ! bash -n "$tmp/parsed.bash" > "$log" 2>&1; then
        res="$(sed "s|$tmp/parsed.bash|tests/acceptance/${f#$from/}|g" "$log" > "$tmp/log2"; first_error "$tmp/log2")"
        report "$f" "${res%%$'\t'*}" "${res#*$'\t'}"
        continue
      fi
      rc=0
      res="$(cd "$repo" && bats --count "$f" 2> "$log")" || rc=$?
      if (( rc != 0 )); then
        res="$(first_error "$log")"
        report "$f" "${res%%$'\t'*}" "${res#*$'\t'}"
      elif [[ "$res" != <1-> ]]; then
        report "$f" "" "no test found"
      fi
      ;;
    pytest)
      command -v ruff >/dev/null 2>&1 && ruff format --quiet -- "$f" >/dev/null 2>&1
      rc=0
      (cd "$repo" && python3 -m pytest --collect-only -q -p no:cacheprovider --rootdir "$from" -- "$f") \
        > "$log" 2>&1 || rc=$?
      if (( rc == 5 )); then
        report "$f" "" "no test found"
      elif (( rc != 0 )); then
        res="$(first_error "$log")"
        report "$f" "${res%%$'\t'*}" "${res#*$'\t'}"
      fi
      ;;
    playwright)
      [[ -x "$repo/node_modules/.bin/prettier" ]] && "$repo/node_modules/.bin/prettier" --write -- "$f" >/dev/null 2>&1
      rc=0
      (cd "$repo" && "$repo/node_modules/.bin/playwright" test --list -- "$f") > "$log" 2>&1 || rc=$?
      if (( rc != 0 )); then
        res="$(first_error "$log")"
        report "$f" "${res%%$'\t'*}" "${res#*$'\t'}"
      fi
      ;;
  esac
done

(( errors == 0 ))
