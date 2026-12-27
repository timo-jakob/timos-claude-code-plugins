#!/usr/bin/env bats
#
# Needles for #3921: a `perf:` PR on a plugin repo is judged with the
# claude-plugin overlay's per-type additions, and the claude-plugin approver
# agent knows the `perf` type. The overlay's `feat:` / `fix:` / `refactor:`
# heading names `perf:` too, with no second copy of the additions and no type
# list of its own; the agent's `type_detected` enum names `perf`; and its
# linked-issue step fetches the issue on a `perf:` PR whose body does not
# state the measured gain. Prose is matched as flattened paragraphs (lines
# joined by single spaces), so re-wrapping a paragraph never reds a needle.

bats_require_minimum_version 1.5.0

setup() {
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  OVERLAY="$REPO_ROOT/development-claude-plugin/skills/approve/approver-policy-overlay.md.tmpl"
  AGENT="$REPO_ROOT/development-claude-plugin/agents/claude-plugin-approver.md"
  HEADING='### `feat:` / `fix:` / `refactor:` / `perf:`'
  export LC_ALL=C
  [ -s "$OVERLAY" ]
  [ -s "$AGENT" ]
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

# The body of the `### <heading>` section of <file>, up to the next `##` or
# `###` heading, flattened into one line.
_section() {
  awk -v h="### $2" '
    $0 == h { on = 1; next }
    on && /^##/ { exit }
    on { print }
  ' "$1" | tr '\n' ' ' | tr -s ' '
}

@test "#3921 the overlay's feat: / fix: / refactor: additions apply to perf: under the same heading" {
  section="$(_h2_section "$OVERLAY" 'Per-type additions')"
  [ -n "$section" ] || { echo 'no Per-type additions section' >&2; return 1; }
  # exactly one per-type heading, and it is the shared one naming perf:
  headings="$(printf '%s\n' "$section" | grep '^### ')"
  [ "$headings" = "$HEADING" ] || { printf 'per-type headings:\n%s\n' "$headings" >&2; return 1; }
  # the additions themselves stay under it: syntax checks, version bump, prose as behaviour
  body="$(_section "$OVERLAY" "${HEADING#\#\#\# }")"
  case "$body" in
    *'Every changed `*.zsh` must pass `zsh -n`.'*) : ;;
    *) printf 'the syntax-check addition left the heading:\n%s\n' "$body" >&2; return 1 ;;
  esac
  case "$body" in
    *'A content change to a plugin needs a version bump in its `plugin.json` **and** the matching `.claude-plugin/marketplace.json` entry.'*) : ;;
    *) printf 'the version-bump addition left the heading:\n%s\n' "$body" >&2; return 1 ;;
  esac
  case "$body" in
    *'Prose changes to a skill or agent are behaviour'*) : ;;
    *) printf 'the prose-as-behaviour addition left the heading:\n%s\n' "$body" >&2; return 1 ;;
  esac
}

@test "#3921 the overlay has no perf: heading of its own and no list of the detectable types" {
  # the only line naming perf: is the shared heading
  run grep -n 'perf' "$OVERLAY"
  [ "$status" -eq 0 ]
  [ "${#lines[@]}" -eq 1 ]
  case "${lines[0]}" in
    *":$HEADING") : ;;
    *) printf 'perf named outside the shared heading: %s\n' "${lines[0]}" >&2; return 1 ;;
  esac
  # no type detection section or table: that list lives in the core policy
  run grep -nE '^#+ .*[Tt]ype detection|^\| `feat:`' "$OVERLAY"
  [ "$status" -eq 1 ]
}

@test "#3921 the claude-plugin approver agent's type_detected list names perf" {
  run grep -E '^ *"type_detected": "feat \|' "$AGENT"
  [ "$status" -eq 0 ]
  [ "${#lines[@]}" -eq 1 ]
  case " ${lines[0]//\"/ } " in
    *' perf |'*) : ;;
    *) printf 'perf missing from type_detected: %s\n' "${lines[0]}" >&2; return 1 ;;
  esac
}

@test "#3921 the agent's linked-issue step fetches the issue on a perf: PR whose body does not state the measured gain" {
  step="$(_section "$AGENT" 'Step 5 — Linked issue (for `feat:` and `perf:`)')"
  [ -n "$step" ] || { echo 'no linked-issue step covering perf:' >&2; return 1; }
  grep -qxF '### Step 5 — Linked issue (for `feat:` and `perf:`)' "$AGENT"
  case "$step" in
    *'For `feat:` and `feat!:` types, the policy requires a linked GitHub issue.'*) : ;;
    *) printf 'the feat: linked-issue requirement is gone:\n%s\n' "$step" >&2; return 1 ;;
  esac
  case "$step" in
    *'For `perf:` and `perf!:` types, fetch the linked issue when the PR body does not state the measured gain: the policy'"'"'s `perf:` section lets the linked issue state it, and that section'"'"'s must-haves decide what an unmet one costs.'*) : ;;
    *) printf 'the step does not fetch the issue on a perf: PR:\n%s\n' "$step" >&2; return 1 ;;
  esac
  case "$step" in
    *'If a `feat:` PR has no linked issue, emit finding'*) : ;;
    *) printf 'the feat_no_linked_issue finding is not scoped to feat:\n%s\n' "$step" >&2; return 1 ;;
  esac
  case "$step" in
    *'On a `feat:` PR, when the issue is present: read its body and judge whether the implementation in the diff visibly addresses the user story.'*) : ;;
    *) printf 'the user-story judgement is not scoped to feat:\n%s\n' "$step" >&2; return 1 ;;
  esac
  case "$step" in
    *'On a `perf:` PR this step emits no `feat_no_linked_issue` finding.'*) : ;;
    *) printf 'a perf: PR could get feat_no_linked_issue:\n%s\n' "$step" >&2; return 1 ;;
  esac
  case "$step" in
    *'Judge the policy'"'"'s measured-gain must-have from the PR body and, when it is present, the linked issue'"'"'s body together: a gain stated in the issue meets it, so an unmet one is found only after this fetch.'*) : ;;
    *) printf 'the issue body is not read for the measured gain:\n%s\n' "$step" >&2; return 1 ;;
  esac
  # no other step heading still says the fetch is for feat: only
  run grep -nF 'Linked issue (for `feat:` only)' "$AGENT"
  [ "$status" -eq 1 ]
}
