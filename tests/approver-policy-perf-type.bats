#!/usr/bin/env bats
#
# Needles for #3920: `perf` is a first-class type in the core Approver policy.
# The policy is rendered with render.zsh, as bootstrap renders it, and the
# rendered core must carry the `perf` row of *Type detection*, a `perf:`
# per-type section that takes the `refactor:` criteria by reference to that
# section's heading and restates none of them, the measured-gain must-have and
# the outside-evidence risk factor, and the `refactor:` rules of *API
# stability*, which name `perf:` too. Prose is matched as flattened paragraphs
# (lines joined by single spaces), so re-wrapping a paragraph never reds a
# needle.

bats_require_minimum_version 1.5.0

setup() {
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  RENDER="$REPO_ROOT/development/skills/bootstrap/scripts/render.zsh"
  TEMPLATES="$REPO_ROOT/development/skills/bootstrap/templates"
  OUT="$BATS_TEST_TMPDIR/out"
  REFACTOR_HEADING='`refactor:` — behaviour-preserving restructure'
  export LC_ALL=C
  mkdir -p "$OUT"
  run zsh "$RENDER" --templates "$TEMPLATES" --out "$OUT" --approver-lang python \
    common/approver-policy-core.md.tmpl
  [ "$status" -eq 0 ] || { printf 'render failed (%s): %s\n' "$status" "$output" >&2; return 1; }
  CORE="$OUT/common/approver-policy-core.md"
  [ -s "$CORE" ]
}

# The body of the `### <heading>` section of <file>, up to the next `##` or
# `###` heading, flattened into one line.
_section() {
  awk -v h="### $2" '
    $0 == h { on = 1; next }
    on && /^##/ { exit }
    on { print }
  ' "$1" | tr '\n' ' ' | tr -s ' '
}

# The body of the `## <heading>` section of <file>, up to the next `## `
# heading, as written (not flattened).
_h2_section() {
  awk -v h="## $2" '
    $0 == h { on = 1; next }
    on && /^## / { exit }
    on { print }
  ' "$1"
}

@test "#3920 Type detection maps perf: / perf(*): to the type perf" {
  section="$(_h2_section "$CORE" 'Type detection')"
  case "$section" in
    *'| `perf:` / `perf(*):` | `perf` |'*) : ;;
    *) printf 'no perf row in Type detection:\n%s\n' "$section" >&2; return 1 ;;
  esac
}

@test "#3920 the perf: section takes the refactor: must-haves and risk factors by the section's heading" {
  perf="$(_section "$CORE" '`perf:` — performance improvement')"
  [ -n "$perf" ] || { echo 'no `perf:` per-type section' >&2; return 1; }
  # the referenced heading exists, so the reference resolves
  grep -qxF "### $REFACTOR_HEADING" "$CORE"
  case "$perf" in
    *'A `perf:` PR is judged as a `refactor:` PR with one more must-have.'*) : ;;
    *) printf 'the perf: section does not say it is judged as refactor:\n%s\n' "$perf" >&2; return 1 ;;
  esac
  case "$perf" in
    *'Where those criteria name `refactor:` or `refactor!:`, read `perf:` or `perf!:`.'*) : ;;
    *) printf 'the refactor: criteria are not read with perf: in place of refactor:\n%s\n' "$perf" >&2; return 1 ;;
  esac
  case "$perf" in
    *"**Must-haves:** - Every must-have of the *$REFACTOR_HEADING* section above."*) : ;;
    *) printf 'the must-haves do not refer to the refactor: section:\n%s\n' "$perf" >&2; return 1 ;;
  esac
  case "$perf" in
    *"**Risk factors:** - Every risk factor of the *$REFACTOR_HEADING* section above."*) : ;;
    *) printf 'the risk factors do not refer to the refactor: section:\n%s\n' "$perf" >&2; return 1 ;;
  esac
}

@test "#3920 the perf: section restates none of the refactor: criteria" {
  perf="$(_section "$CORE" '`perf:` — performance improvement')"
  [ -n "$perf" ]
  # Every bullet of the refactor: section, taken from the rendered policy, so a
  # bullet added there later is checked too. Its first line is the needle.
  bullets="$(awk -v h="### $REFACTOR_HEADING" '
    $0 == h { on = 1; next }
    on && /^##/ { exit }
    on && /^- / { sub(/^- /, ""); print }
  ' "$CORE")"
  [ "$(printf '%s\n' "$bullets" | grep -c .)" -ge 6 ]
  while IFS= read -r bullet; do
    case "$perf" in
      *"$bullet"*) printf 'the perf: section restates a refactor: criterion: %s\n' "$bullet" >&2
                   return 1 ;;
    esac
  done <<< "$bullets"
}

@test "#3920 the perf: section adds the measured-gain must-have and the outside-evidence risk factor" {
  perf="$(_section "$CORE" '`perf:` — performance improvement')"
  must="${perf%%'**Risk factors:**'*}"
  risk="${perf#*'**Risk factors:**'}"
  case "$must" in
    *'- The PR body or the linked issue states the measured gain and how it was measured.'*) : ;;
    *) printf 'no measured-gain must-have:\n%s\n' "$must" >&2; return 1 ;;
  esac
  case "$must" in
    *'When the body does not state it, read the issue the body links with a GitHub closing keyword before judging this unmet.'*) : ;;
    *) printf 'the linked issue is not read for the measured gain:\n%s\n' "$must" >&2; return 1 ;;
  esac
  case "$must" in
    *'A `perf:` PR with no stated measurement has an unmet must-have and gets a finding, with the drop *Confidence calibration* gives each unmet per-type must-have; that is never an automatic `REQUEST_CHANGES` of its own.'*) : ;;
    *) printf 'the missing measurement is not an unmet must-have with a finding only:\n%s\n' "$must" >&2; return 1 ;;
  esac
  case "$risk" in
    *'- The stated gain rests only on evidence outside the repo'*'on its own it does not cap confidence.'*) : ;;
    *) printf 'no outside-evidence risk factor:\n%s\n' "$risk" >&2; return 1 ;;
  esac
}

@test "#3920 each refactor: rule of API stability names perf: too" {
  api="$(_h2_section "$CORE" 'API stability (when `CONTRACTS.md` is present)' | tr '\n' ' ' | tr -s ' ')"
  [ -n "$api" ]
  case "$api" in
    *'- `refactor:` → `contracts/` MUST NOT change. - `perf:` → held to the `refactor:` rule above, by reference.'*) : ;;
    *) printf 'the contracts/ rule does not name perf:\n%s\n' "$api" >&2; return 1 ;;
  esac
  case "$api" in
    *'because refactors are non-negotiably behaviour-preserving. `perf:` PRs are held to the same `refactor:` rule.'*) : ;;
    *) printf 'the gate-bypass rule does not name perf:\n%s\n' "$api" >&2; return 1 ;;
  esac
}

@test "#3920 the type lists of the plugin's docs, the PR template and the explanation page name perf" {
  grep -qF 'feat | fix | refactor | perf | chore(deps) | chore(deps-major) |' \
    "$REPO_ROOT/development/skills/bootstrap/templates/common/.github/PULL_REQUEST_TEMPLATE.md"
  grep -qF '<!-- One of: feat | fix | refactor | perf | chore(deps) | chore(deps-major) |' \
    "$REPO_ROOT/development/skills/bootstrap/docs/APPROVER.md"
  grep -qF '| `perf:` | Performance improvement |' "$REPO_ROOT/development/skills/bootstrap/docs/APPROVER.md"
  grep -qF '<!-- feat | fix | refactor | perf | chore(deps) | chore(deps-major) |' \
    "$REPO_ROOT/docs/explanation/claude-approver.md"
  grep -qF '| `perf:` | Performance improvement |' "$REPO_ROOT/docs/explanation/claude-approver.md"
}

@test "#3920 APPROVER.md's type count matches the rows of Type detection" {
  rows="$(_h2_section "$CORE" 'Type detection' | grep -cE '^\| `[a-z]+[:(]')"
  [ "$rows" -eq 14 ]
  grep -qF "the $rows types." "$REPO_ROOT/development/skills/bootstrap/docs/APPROVER.md" || {
    grep -n 'types\.' "$REPO_ROOT/development/skills/bootstrap/docs/APPROVER.md" >&2; return 1; }
}
