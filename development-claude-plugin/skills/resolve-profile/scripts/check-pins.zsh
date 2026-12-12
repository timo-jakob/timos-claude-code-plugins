#!/usr/bin/env zsh
# check-pins.zsh — run the derived-figure pins a story diff can move, before the
# round gate starts (#3546).
#
# Why: a change that adds a bats file or a reference mention moves a pinned
# figure, and the pin used to go red only in the round gate's whole suite (#3447's
# round 1: four red tests, all derived counts, a 1,937 s gate and a relaunched
# round). The pins are a handful of fast tests, so the writer of a change runs
# them first and fixes what they report in the same pass. Blocking, unlike
# untested-surface.zsh: the profile's Gate and Fix-pass rules say what a red
# result stops.
#
# Usage:
#   check-pins.zsh --repo PATH [--base REF]
#     --repo PATH  the worktree root
#     --base REF   the story's base (default origin/main), passed to
#                  select-tests.zsh --base
#
# A PIN is a bats test tagged `pin` — `# bats test_tags=pin` above its @test, or
# a `# bats file_tags=` line naming `pin`. The script runs
# `bats --filter-tags pin` over the tracked tests/*.bats files that hold a pin
# AND that `development/skills/resolve-issue/scripts/select-tests.zsh --base REF`
# selects for the story diff. When that selection is `full`, when the repo holds
# no select-tests.zsh, or when it fails, every file holding a pin runs. The pin
# suites run `git ls-files`, so select-tests puts them in its always-run set.
#
# The pins count what `git ls-files` lists, so an untracked file, or a tracked
# file deleted from the work tree but not from the index, would move a figure
# only once it is staged: the script refuses a work tree that holds either
# (exit 2). Stage the story's files first, `git -C PATH add -A`.
#
# HOME isolation (#1972) is reported, never fixed: when the repo carries
# scripts/recount-pins.zsh, its --home-isolation report is `home_isolation`, the
# suites that name a telemetry-writing script but lack
# `export HOME="$BATS_TEST_TMPDIR/home"`. The writer adds the line.
#
# Output (stdout, one JSON object):
#   {"ok": N, "not_ok": N, "failed": [test name…], "wall_s": S,
#    "selection": "selected"|"full", "files": [path…], "home_isolation": [path…]}
# `failed` holds each red pin's test name as bats reports it; `files` the bats
# files it ran, repo-relative; `wall_s` the whole check's wall-clock seconds.
#
# Exit: bats' real exit status: 0 when every pin passed, or when no selected
# file holds a pin (nothing is run); non-zero when a pin is red. 2 a usage error, or
# an untracked or unstaged-deleted file in the work tree;
# 3 a runtime failure (bats or jq missing, a repo that is not a git work tree).

emulate -L zsh
setopt nounset pipefail
zmodload zsh/datetime
export LC_ALL=C
# A run from inside a bats test (this script's own suite) inherits that run's
# BATS_* state and its libexec directory at the head of PATH, which point a
# nested bats at the outer run's internals: drop both.
unset -m 'BATS_*'
path=(${path:#*/libexec/bats-core})

readonly START=$EPOCHREALTIME
readonly SELECTOR_REL='development/skills/resolve-issue/scripts/select-tests.zsh'
readonly RECOUNT_REL='scripts/recount-pins.zsh'
readonly TAG_RE='^[[:blank:]]*#[[:blank:]]*bats[[:blank:]]+(test|file)_tags=(.*[ ,])?pin([ ,]|$)'

usage() {
  print -u2 -- "check-pins: $1"
  print -u2 -- "usage: check-pins.zsh --repo PATH [--base REF]"
  exit 2
}
die() { print -u2 -- "check-pins: $1"; exit 3 }

need_value() {
  (( $# >= 2 )) || usage "$1 requires a value"
  [[ "$2" != --* ]] || usage "$1 requires a value (got the flag $2)"
  [[ -n "$2" ]] || usage "$1 requires a non-empty value"
}

repo="" base="origin/main"
while (( $# > 0 )); do
  case "$1" in
  --repo) need_value "$@"; repo="$2"; shift 2 ;;
  --base) need_value "$@"; base="$2"; shift 2 ;;
  *) usage "unknown argument: $1" ;;
  esac
done
[[ -n "$repo" ]] || usage "--repo is required"
[[ -d "$repo" ]] || usage "--repo is not a directory: $repo"

command -v jq >/dev/null 2>&1 || die "jq is required"
command -v bats >/dev/null 2>&1 || die "bats is required"
top="$(git -C "$repo" rev-parse --show-toplevel 2>/dev/null)" || die "not a git work tree: $repo"
untracked="$(git -C "$top" ls-files --others --exclude-standard)" || die "git ls-files failed in $top"
[[ -z "$untracked" ]] || usage "untracked files, which no pin counts yet; run git -C $top add -A, then re-run: ${untracked//$'\n'/ }"
deleted="$(git -C "$top" ls-files --deleted)" || die "git ls-files failed in $top"
[[ -z "$deleted" ]] || usage "unstaged deletions, which every pin still counts; run git -C $top add -A, then re-run: ${deleted//$'\n'/ }"

# --- the files holding a pin ---------------------------------------------------
typeset -a pinned=()
for f in ${(f)"$(git -C "$top" ls-files -- 'tests/*.bats' 'tests/**/*.bats')"}; do
  grep -qE -- "$TAG_RE" "$top/$f" && pinned+=("$f")
done

# --- the story selection --------------------------------------------------------
selection=full
typeset -a run_files=("${pinned[@]}")
if [[ -f "$top/$SELECTOR_REL" ]] \
   && sel="$(zsh "$top/$SELECTOR_REL" --repo "$top" --base "$base" 2>/dev/null)" \
   && [[ "$(jq -r '.selection' <<< "$sel" 2>/dev/null)" == selected ]]; then
  selection=selected
  typeset -a selected=(${(f)"$(jq -r '.files[]' <<< "$sel")"})
  run_files=(${pinned:*selected})
fi

# --- the pins ---------------------------------------------------------------------
rc=0 ok=0 not_ok=0
failed='[]'
if (( ${#run_files} )); then
  tap="$(cd -- "$top" && bats --formatter tap --filter-tags pin "${run_files[@]}" 2>&1)"
  rc=$?
  ok="$(grep -cE '^ok [0-9]+' <<< "$tap" || true)"
  not_ok="$(grep -cE '^not ok [0-9]+' <<< "$tap" || true)"
  failed="$(sed -n -E 's/^not ok [0-9]+ //p' <<< "$tap" | jq -R . | jq -cs .)" || die "jq failed"
  (( rc == 0 )) || print -u2 -r -- "$tap"
fi

# --- HOME isolation, reported only -------------------------------------------------
home='[]'
if [[ -f "$top/$RECOUNT_REL" ]]; then
  home="$(zsh "$top/$RECOUNT_REL" --repo "$top" --home-isolation 2>/dev/null)" \
    && jq -e 'type == "array"' <<< "$home" >/dev/null 2>&1 || home='[]'
fi

files="$(print -rl -- "${run_files[@]}" | jq -R . | jq -cs 'map(select(. != ""))')" || die "jq failed"
wall="$(printf '%.1f' $(( EPOCHREALTIME - START )))"
jq -cn --argjson ok "$ok" --argjson not_ok "$not_ok" --argjson failed "$failed" \
  --argjson wall "$wall" --arg selection "$selection" --argjson files "$files" \
  --argjson home "$home" \
  '{ok: $ok, not_ok: $not_ok, failed: $failed, wall_s: $wall,
    selection: $selection, files: $files, home_isolation: $home}' || die "jq failed"
exit $rc
