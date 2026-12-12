#!/usr/bin/env zsh
# recount-pins.zsh — the one derivation of the repo's derived-figure pins (#3546).
#
# Why: a change that adds a bats file or a reference mention moves a pinned
# figure, and the pin went red only in the round gate's whole suite (#3447's
# round 1: four red tests, all derived counts, one 1,937 s gate). This script
# derives every such figure in one place. The suites that pin them read their
# derived value from here, so a figure has one derivation, and the writer of a
# change can check or rewrite the pins before the gate starts.
#
# The five figures, and where each is pinned:
#   swept-files             `SWEPT_FILES=N` in tests/early-exit-reader-guard.bats:
#                           every tracked tests/*.bats and tests/*.bash
#   instruction-site-files  `N instruction-site files` in MAINTAINING.md's
#                           **Work-dir artifact names** row: the swept *.md files
#                           naming a `<work-dir>/` artifact
#   distinct-stems          `N distinct stems` in the same row: the distinct
#                           normalised stems those files name
#   reference-mentions      `N reference mentions` in MAINTAINING.md's
#                           **resolve-issue reference pointers** row: every
#                           `reference/<path>.md` mention in the swept files
#   titled-pointers         `N titled pointers` in the same row: the mentions a
#                           `§ <title>` follows
#
# Usage:
#   recount-pins.zsh [--repo DIR] --check [--figure ID]…
#   recount-pins.zsh [--repo DIR] --write [--figure ID]…
#   recount-pins.zsh [--repo DIR] --rows artifact-sites|script-stems|reference-mentions
#   recount-pins.zsh [--repo DIR] --home-isolation
#   recount-pins.zsh --normalise
#     --repo DIR       the repository root (default: .)
#     --check          print pinned against derived for each figure
#     --write          rewrite every pin whose figure moved, in place
#     --figure ID      only this figure (repeatable); default: all five
#     --rows KIND      the rows a figure counts, for the sweeps that judge them:
#                      artifact-sites      file TAB normalised stem
#                      script-stems        each stem resolve-story-loop.zsh writes
#                      reference-mentions  file TAB reference/<path>.md TAB title
#     --home-isolation the #1972 check, REPORTED ONLY: a JSON array of the
#                      tracked suites that name a telemetry-writing script but
#                      lack `export HOME="$BATS_TEST_TMPDIR/home"`. Where that
#                      line belongs depends on the suite, so this script never
#                      edits a suite's setup: the writer adds it.
#     --normalise      stdin to stdout, one `<work-dir>/` reference per line,
#                      normalised to its stem
#
# Output of --check and --write (stdout, one JSON object):
#   {"ok": bool, "written": [ID…], "figures": [{"figure": ID, "file": PATH,
#    "pinned": N, "derived": N}…]}
# `written` is always [] under --check; under --write it names the pins it
# rewrote, and `pinned` is then the value the file now holds.
#
# Exit codes: 0 every figure agrees (--check), the pins were written (--write),
#             or the rows / report were printed · 1 --check found a moved figure ·
#             2 usage · 3 runtime: jq or git failed, or a pin site is missing.

emulate -L zsh
setopt nounset pipefail
export LC_ALL=C

readonly SWEPT_PIN_FILE='tests/early-exit-reader-guard.bats'
readonly ARTIFACT_ROW='**Work-dir artifact names**'
readonly REFPTR_ROW='**resolve-issue reference pointers**'
readonly LOOP_SCRIPT='development/skills/resolve-issue/scripts/resolve-story-loop.zsh'
readonly ALL_FIGURES=(swept-files instruction-site-files distinct-stems reference-mentions titled-pointers)
# A stem: filename characters plus the round tokens the normaliser rewrites.
readonly STEM_RE='([A-Za-z0-9._-]|\$\(\([^)]*\)\)|\$\{?[A-Za-z_][A-Za-z0-9_]*\}?|<[^>]*>|\*)+'
# The telemetry-writing scripts a suite must not reach with the real HOME (#1972).
readonly TELEMETRY_RE='resolve-story-loop\.zsh|emit-telemetry\.zsh|story-telemetry\.zsh|maintenance-telemetry\.zsh|bootstrap-telemetry\.zsh|estimate-step\.zsh|rollup-telemetry\.zsh|collect-telemetry\.zsh|narrate-estimate\.zsh'
readonly HOME_LINE='export HOME="$BATS_TEST_TMPDIR/home"'

usage() {
  print -u2 -- "recount-pins: $1"
  print -u2 -- "usage: recount-pins.zsh [--repo DIR] --check|--write [--figure ID]… | --rows KIND | --home-isolation | --normalise"
  exit 2
}

die() { print -u2 -- "recount-pins: $1"; exit 3 }

repo=. mode="" rows_kind=""
typeset -a figures=()
set_mode() { [[ -z "$mode" ]] || usage "only one of --check, --write, --rows, --home-isolation, --normalise"; mode="$1" }
while (( $# )); do
  case "$1" in
    --repo) (( $# >= 2 )) && [[ -n "$2" ]] || usage "--repo requires a value"; repo="$2"; shift 2 ;;
    --check) set_mode check; shift ;;
    --write) set_mode write; shift ;;
    --rows) (( $# >= 2 )) && [[ -n "$2" ]] || usage "--rows requires a value"
      set_mode rows; rows_kind="$2"; shift 2 ;;
    --home-isolation) set_mode home; shift ;;
    --normalise) set_mode normalise; shift ;;
    --figure) (( $# >= 2 )) && [[ -n "$2" ]] || usage "--figure requires a value"
      (( ${ALL_FIGURES[(Ie)$2]} )) || usage "unknown figure: $2"
      figures+=("$2"); shift 2 ;;
    *) usage "unknown argument: $1" ;;
  esac
done
[[ -n "$mode" ]] || usage "one of --check, --write, --rows, --home-isolation, --normalise is required"
(( ${#figures} == 0 )) || [[ "$mode" == check || "$mode" == write ]] \
  || usage "--figure applies only to --check and --write"
case "$rows_kind" in
  ''|artifact-sites|script-stems|reference-mentions) ;;
  *) usage "unknown --rows kind: $rows_kind" ;;
esac
(( ${#figures} )) || figures=("${ALL_FIGURES[@]}")

# Normalise stdin, one reference per line: drop the `<work-dir>/` / `$work_dir/`
# prefix (quoted or braced), rewrite every round token — `<…>`, `$((…))`,
# `$name`, a glob `*` — to `<N>`, and drop a trailing sentence period.
normalise_stems() {
  sed -E \
    -e 's#^(<work-dir>|"?\$\{?work_dir\}?"?)/##' \
    -e 's#\$\(\([^)]*\)\)#<N>#g' \
    -e 's#\$\{?[A-Za-z_][A-Za-z0-9_]*\}?#<N>#g' \
    -e 's#<[^>]*>#<N>#g' \
    -e 's#\*#<N>#g' \
    -e 's#\.+$##'
}

if [[ "$mode" == normalise ]]; then
  normalise_stems
  exit $?
fi

command -v jq >/dev/null 2>&1 || die "jq required, not on PATH"
[[ -d "$repo" ]] || die "no such directory: $repo"
git -C "$repo" rev-parse --is-inside-work-tree >/dev/null 2>&1 || die "not a git work tree: $repo"

# Every tracked file of the repo matching the pathspecs, repo-relative, sorted.
tracked() {
  local out
  out="$(git -C "$repo" ls-files -z -- "$@")" || die "git ls-files failed in $repo"
  [[ -n "$out" ]] || return 0
  print -rn -- "$out" | tr '\0' '\n' | sort
}

# The swept markdown of the artifact sweep: no historical docs, no test fixtures.
swept_markdown() { tracked '*.md' ':!:docs/superpowers/**' ':!:tests/**' }

# One row per prose instruction site: file TAB normalised stem.
artifact_sites() {
  local f
  for f in ${(f)"$(swept_markdown)"}; do
    grep -oE -- "<work-dir>/$STEM_RE" "$repo/$f" | normalise_stems \
      | awk -v f="$f" '{ printf "%s\t%s\n", f, $0 }'
  done
  return 0
}

# The distinct stems the loop script writes (the artifact sweep's source of truth).
script_stems() {
  [[ -f "$repo/$LOOP_SCRIPT" ]] || return 0
  grep -oE -- '"?\$\{?work_dir\}?"?/'"$STEM_RE" "$repo/$LOOP_SCRIPT" | normalise_stems | sort -u
  return 0
}

# The files whose `reference/<path>.md` mentions name resolve-issue's own
# reference tree.
reference_files() {
  tracked 'development/skills/resolve-issue/SKILL.md' \
    'development/skills/resolve-issue/reference/**' \
    'development/skills/resolve-issue/scripts/*' \
    'development/agents/round-*.md' \
    '*/skills/resolve-profile/SKILL.md' \
    ARCHITECTURE.md MAINTAINING.md
}

# One row per mention: file TAB reference/<path>.md TAB title (empty when no `§`
# follows). A mention is `reference/<path>.md`, optionally prefixed by
# `development/skills/resolve-issue/`, `resolve-issue/` or `<skill-base-dir>/`,
# and otherwise never preceded by a path character — so `docs/reference/x.md` is
# not one. A title is the `§` that follows (after an optional closing backtick
# and comma, across a line break): an italic `*…*` title, whitespace-flattened,
# or else the rest of that line.
reference_mentions() {
  local -a files=(${(f)"$(reference_files)"})
  (( ${#files} )) || return 0
  (cd -- "$repo" && perl -0777 -ne '
    while (/(?:(?<![\w.\/-])(?:development\/skills\/)?resolve-issue\/|<skill-base-dir>\/|(?<![\w.\/-]))reference\/([\w\/.-]+?\.md)(`?,?[ \t]*\n?[ \t]*(?:[#>][ \t]*)?§[ \t]*(?:\*([^*]+)\*|([^\n]*)))?/g) {
      my ($p, $t) = ($1, defined $3 ? $3 : (defined $4 ? $4 : ""));
      $t =~ s/\s+/ /g; $t =~ s/^ | $//g;
      print "$ARGV\treference/$p\t$t\n";
    }' -- "${files[@]}") || die "the reference-mention scan failed in $repo"
}

case "$mode" in
  rows)
    case "$rows_kind" in
      artifact-sites) artifact_sites ;;
      script-stems) script_stems ;;
      reference-mentions) reference_mentions ;;
    esac
    exit 0 ;;
  home)
    local_missing=()
    for f in ${(f)"$(tracked 'tests/*.bats' 'tests/**/*.bats')"}; do
      grep -qE -- "$TELEMETRY_RE" "$repo/$f" || continue
      grep -qF -- "$HOME_LINE" "$repo/$f" || local_missing+=("$f")
    done
    print -rl -- "${local_missing[@]}" | jq -R . | jq -cs 'map(select(. != ""))' || die "jq failed"
    exit 0 ;;
esac

# --- check / write ----------------------------------------------------------

count_lines() { grep -c . || true }

# The figure each ID derives, computed once per kind of rows.
typeset -A derived
need_artifact=0 need_refptr=0
for id in "${figures[@]}"; do
  case "$id" in
    instruction-site-files|distinct-stems) need_artifact=1 ;;
    reference-mentions|titled-pointers) need_refptr=1 ;;
  esac
done
if (( ${figures[(Ie)swept-files]} )); then
  n="$(git -C "$repo" ls-files -z -- 'tests/*.bats' 'tests/*.bash')" || die "git ls-files failed in $repo"
  derived[swept-files]="$(print -rn -- "$n" | tr -cd '\0' | wc -c | tr -d ' ')"
fi
if (( need_artifact )); then
  rows="$(artifact_sites)"
  derived[instruction-site-files]="$(print -r -- "$rows" | cut -f1 | sort -u | count_lines)"
  derived[distinct-stems]="$(print -r -- "$rows" | cut -f2 | sort -u | count_lines)"
fi
if (( need_refptr )); then
  rows="$(reference_mentions)"
  derived[reference-mentions]="$(print -r -- "$rows" | count_lines)"
  derived[titled-pointers]="$(print -r -- "$rows" | awk -F'\t' 'NF && $3 != ""' | count_lines)"
fi

# The file and the pinned value of figure $1.
pin_file() {
  case "$1" in swept-files) print -r -- "$SWEPT_PIN_FILE" ;; *) print -r -- MAINTAINING.md ;; esac
}
pin_row() {
  case "$1" in
    instruction-site-files|distinct-stems) print -r -- "$ARTIFACT_ROW" ;;
    reference-mentions|titled-pointers) print -r -- "$REFPTR_ROW" ;;
  esac
}
pin_label() {
  case "$1" in
    instruction-site-files) print -r -- 'instruction-site files' ;;
    distinct-stems) print -r -- 'distinct stems' ;;
    reference-mentions) print -r -- 'reference mentions' ;;
    titled-pointers) print -r -- 'titled pointers' ;;
  esac
}
pinned_value() {
  local file="$repo/$(pin_file "$1")"
  [[ -f "$file" ]] || return 0
  if [[ "$1" == swept-files ]]; then
    sed -n -E 's/^SWEPT_FILES=([0-9]+)$/\1/p' "$file" | sed -n 1p
  else
    grep -F -- "$(pin_row "$1")" "$file" | grep -oE "[0-9]+ $(pin_label "$1")" \
      | sed -n 1p | grep -oE '^[0-9]+' || true
  fi
}

# Rewrite figure $1's pin to $2, in place.
write_pin() {
  local file="$repo/$(pin_file "$1")"
  if [[ "$1" == swept-files ]]; then
    NEW="$2" perl -i -pe 's/^SWEPT_FILES=\d+$/SWEPT_FILES=$ENV{NEW}/' -- "$file"
  else
    ROW="$(pin_row "$1")" LABEL="$(pin_label "$1")" NEW="$2" perl -i -pe '
      if (!$done && index($_, $ENV{ROW}) >= 0) {
        $done = 1 if s/\b\d+(?= \Q$ENV{LABEL}\E\b)/$ENV{NEW}/;
      }' -- "$file"
  fi || die "could not rewrite the $1 pin in $file"
}

typeset -a written=()
for id in "${figures[@]}"; do
  p="$(pinned_value "$id")"
  [[ -n "$p" ]] || die "no pin for $id in $(pin_file "$id")"
  if [[ "$mode" == write && "$p" != "${derived[$id]}" ]]; then
    write_pin "$id" "${derived[$id]}"
    [[ "$(pinned_value "$id")" == "${derived[$id]}" ]] || die "the $id pin did not take the new value"
    written+=("$id")
  fi
done

doc="$(for id in "${figures[@]}"; do
  jq -cn --arg figure "$id" --arg file "$(pin_file "$id")" \
    --argjson pinned "$(pinned_value "$id")" --argjson derived "${derived[$id]}" \
    '{figure: $figure, file: $file, pinned: $pinned, derived: $derived}'
done | jq -cs --argjson written "$(print -rl -- "${written[@]}" | jq -R . | jq -cs 'map(select(. != ""))')" \
  '{ok: all(.pinned == .derived), written: $written, figures: .}')" || die "jq failed"
print -r -- "$doc"
[[ "$(jq -r .ok <<< "$doc")" == true ]] || exit 1
exit 0
