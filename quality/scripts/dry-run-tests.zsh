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
#   place with the repo's formatter for its kind, when the repo has one, run
#   from --repo under the path the test will be sealed at, so the repo's own
#   formatting configuration applies. Each is then collected by the runner for
#   its kind, from --repo, in a scratch copy of the checkout's tests/acceptance/
#   with --from laid over it: a test is collected where it will be sealed,
#   beside the existing helpers, and the runner writes nothing into --from.
#     *.bats                      bats: `bats --count`, and the file parsed as bash
#     *.py                        pytest: `python3 -m pytest --collect-only`; ruff format
#     *.spec.ts|js, *.test.ts|js  Playwright (web/ only): `playwright test --list`
#                                 from <repo>/node_modules/.bin, with a config whose
#                                 testDir is the scratch copy; prettier from there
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
#      Also jq missing, or a scratch copy that cannot be made.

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
tmp="${tmp:A}"
trap 'rm -rf -- "$tmp"' EXIT

# The scratch copy: the checkout's acceptance tree with --from laid over it,
# under $o/tests/acceptance/, so each test is collected at its sealed path.
local o="$tmp/o"
local acc="$o/tests/acceptance"
mkdir -p "$acc" || die 3 "cannot create a scratch directory"
if [[ -d "$repo/tests/acceptance" ]]; then
  cp -R "$repo/tests/acceptance/." "$acc/" || die 3 "cannot copy $repo/tests/acceptance"
fi
cp -R "$from/." "$acc/" || die 3 "cannot copy $from"
if (( ${+seen[playwright]} )); then
  ln -s "$repo/node_modules" "$o/node_modules" || die 3 "cannot link $repo/node_modules"
  jq -rn --arg d "$acc" '"module.exports = { testDir: \($d | tojson) };"' > "$o/playwright.config.cjs" \
    || die 3 "cannot write a Playwright config"
fi

# --- format: from the repo, under the sealed path ----------------------------
local sealed
for f in "${files[@]}"; do
  sealed="tests/acceptance/${f#$from/}"
  : > "$tmp/fmt"
  case "${kinds[$f]}" in
    pytest)
      command -v ruff >/dev/null 2>&1 \
        && (cd "$repo" && ruff format --quiet --stdin-filename "$sealed" - < "$f") > "$tmp/fmt" 2>/dev/null \
        || : > "$tmp/fmt"
      ;;
    playwright)
      [[ -x "$repo/node_modules/.bin/prettier" ]] \
        && (cd "$repo" && "$repo/node_modules/.bin/prettier" --stdin-filepath "$repo/$sealed" < "$f") \
             > "$tmp/fmt" 2>/dev/null \
        || : > "$tmp/fmt"
      ;;
  esac
  if [[ -s "$tmp/fmt" ]]; then
    cat "$tmp/fmt" > "$f"
    cat "$tmp/fmt" > "$o/$sealed"
  fi
done

local -i errors=0
# report <file> <line or empty> <message>: one JSON error line.
report() {
  jq -nc --arg path "tests/acceptance/${1#$from/}" --arg line "$2" --arg message "$3" \
    '{path: $path, line: (if $line == "" then null else ($line | tonumber) end), message: $message}'
  errors+=1
}
# first_error <log> <sealed path>: the line number and message a runner's
# output gives, as "<line>\t<message>", with every scratch path read as the
# sealed one. The line is the last one the output gives for the test itself
# (`<path>:N`, `<path>", line N` or `<path>: line N`), empty when it gives
# none. The message is pytest's last `E   <error>` line, else the first line
# that says error, else the last line.
first_error() {
  local l rest n="" e="" r="" last="" parsed="$tmp/parsed.bash" scratch="$o/"
  for l in "${(@f)$(<"$1")}"; do
    [[ -n "${l//[[:space:]]/}" ]] || continue
    l="${l//$parsed/$2}"
    l="${l//$scratch/}"
    last="$l"
    if [[ "$l" == *"$2"* ]]; then
      rest="${l#*$2}"
      if [[ "$rest" == (\", line |: line |:)<->* ]]; then
        rest="${${${rest#\", line }#: line }#:}"
        n="${rest%%[^0-9]*}"
      fi
    fi
    if [[ "$l" == E\ * ]]; then
      e="${${l#E}##[[:space:]]#}"
    elif [[ -z "$r" && "$l" == *rror* ]]; then
      r="$l"
    fi
  done
  print -r -- "$n"$'\t'"${e:-${r:-$last}}"
}

# --- collect: from the repo, each test at its sealed path in the scratch copy -
local log="$tmp/log" res rc t
for f in "${files[@]}"; do
  sealed="tests/acceptance/${f#$from/}"
  t="$o/$sealed"
  rc=0
  case "${kinds[$f]}" in
    bats)
      # bats has no collect-only mode: its test count, and the file parsed as
      # the bash bats turns it into, each `@test` line a function header that
      # keeps what follows its `{` (a one-line test's body)
      sed -E 's/^([[:space:]]*)@test[[:space:]]+.*[^[:space:]][[:space:]]+\{(.*)$/\1__bats_test() {\2/' "$t" \
        > "$tmp/parsed.bash"
      if ! bash -n "$tmp/parsed.bash" > "$log" 2>&1; then
        res="$(first_error "$log" "$sealed")"
        report "$f" "${res%%$'\t'*}" "${res#*$'\t'}"
        continue
      fi
      res="$(cd "$repo" && bats --count "$t" 2> "$log")" || rc=$?
      if (( rc != 0 )); then
        res="$(first_error "$log" "$sealed")"
        report "$f" "${res%%$'\t'*}" "${res#*$'\t'}"
      elif [[ "$res" != <1-> ]]; then
        report "$f" "" "no test found"
      fi
      ;;
    pytest)
      (cd "$repo" && python3 -m pytest --collect-only -q -p no:cacheprovider --rootdir "$o" -- "$t") \
        > "$log" 2>&1 || rc=$?
      if (( rc == 5 )); then
        report "$f" "" "no test found"
      elif (( rc != 0 )); then
        res="$(first_error "$log" "$sealed")"
        report "$f" "${res%%$'\t'*}" "${res#*$'\t'}"
      fi
      ;;
    playwright)
      (cd "$repo" && "$repo/node_modules/.bin/playwright" test --list --config "$o/playwright.config.cjs" -- "$t") \
        > "$log" 2>&1 || rc=$?
      if (( rc != 0 )); then
        res="$(first_error "$log" "$sealed")"
        report "$f" "${res%%$'\t'*}" "${res#*$'\t'}"
      fi
      ;;
  esac
done

(( errors == 0 ))
