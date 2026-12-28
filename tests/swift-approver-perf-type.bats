#!/usr/bin/env bats
#
# Needles for #3925: the Swift approver knows the `perf` type. The agent's
# `type_detected` enum names `perf`, and the agent's linked-issue step fetches
# the issue on a `perf:` PR whose body does not state the measured gain (the
# #3920 scope note), with no `feat_no_linked_issue` finding for a `perf:` PR.
# The `perf:` criteria themselves live only in the core policy. The Swift docs
# companion carries no type list and no linked-issue item of its own: it
# defers the shared procedure to the Python Approver's docs, whose no-break
# rule binds every type the policy judges as a `refactor:` PR (the human's
# decision on #3922). Prose is matched as flattened paragraphs (lines joined by
# single spaces), so re-wrapping a paragraph never reds a needle.

bats_require_minimum_version 1.5.0

setup() {
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  AGENT="$REPO_ROOT/development-swift/agents/swift-approver.md"
  DOCS="$REPO_ROOT/development-swift/docs/swift-approver.md"
  PY_DOCS="$REPO_ROOT/development-python/docs/python-approver.md"
  export LC_ALL=C
  [ -s "$AGENT" ]
  [ -s "$DOCS" ]
  [ -s "$PY_DOCS" ]
}

# The `type_detected` enum line of <file>: exactly one, else fail.
_enum() {
  run grep -E '^ *"type_detected": "feat \|' "$1"
  [ "$status" -eq 0 ] || { echo "no type_detected enum in $1" >&2; return 1; }
  [ "${#lines[@]}" -eq 1 ] || { printf 'type_detected enums in %s:\n%s\n' "$1" "$output" >&2; return 1; }
  # the enum's values, trimmed of indentation and a trailing comma
  printf '%s\n' "${lines[0]}" | sed -E 's/^ *"type_detected": "//; s/",? *$//'
}

# The numbered procedure item <n>. of the agent, up to item <n+1>., flattened.
_item() {
  awk -v n="$1" '
    $0 ~ "^" n "\\. " { on = 1 }
    on && $0 ~ "^" (n + 1) "\\. " { exit }
    on { print }
  ' "$AGENT" | tr '\n' ' ' | tr -s ' '
}

@test "#3925 the Swift approver agent's type_detected list names perf" {
  enum="$(_enum "$AGENT")"
  case " $enum " in
    *' refactor | perf |'*) : ;;
    *) printf 'perf missing from the agent type_detected: %s\n' "$enum" >&2; return 1 ;;
  esac
}

@test "#3925 the agent's linked-issue step fetches the issue on a perf: PR whose body does not state the measured gain" {
  step="$(_item 6)"
  [ -n "$step" ] || { echo 'no procedure item 6 in the agent' >&2; return 1; }
  case "$step" in
    *'6. **Linked issue (for `feat:` and `perf:`)**:'*) : ;;
    *) printf 'item 6 is not for feat: and perf:\n%s\n' "$step" >&2; return 1 ;;
  esac
  case "$step" in
    *'On a `feat:` PR, judge whether the diff visibly addresses the story; a `feat:` PR with no linked issue gets the `feat_no_linked_issue` finding.'*) : ;;
    *) printf 'the user-story judgement is not scoped to feat:\n%s\n' "$step" >&2; return 1 ;;
  esac
  case "$step" in
    *'On a `perf:` PR, fetch the linked issue when the PR body does not state the measured gain: the policy'"'"'s `perf:` section lets the linked issue state it, and that section'"'"'s must-haves decide what an unmet one costs.'*) : ;;
    *) printf 'the step does not fetch the issue on a perf: PR:\n%s\n' "$step" >&2; return 1 ;;
  esac
  case "$step" in
    *'A `perf:` PR gets no `feat_no_linked_issue` finding, and its measured-gain must-have is judged from the PR body and the linked issue'"'"'s body together, so an unmet one is found only after this fetch.'*) : ;;
    *) printf 'a perf: PR could get feat_no_linked_issue, or the issue body is not read:\n%s\n' "$step" >&2; return 1 ;;
  esac
  # no file still says the fetch is for feat: only
  run grep -nF 'Linked issue (for `feat:` only)' "$AGENT" "$DOCS"
  [ "$status" -eq 1 ]
}

@test "#3925 the agent states no perf: criteria of its own: perf appears only in the enum and the linked-issue step" {
  start="$(grep -nE '^6\. \*\*Linked issue' "$AGENT" | cut -d: -f1)"
  [ -n "$start" ] || { echo 'no linked-issue item in the agent' >&2; return 1; }
  end="$(awk -v s="$start" 'NR > s && /^7\. / { print NR; exit }' "$AGENT")"
  [ -n "$end" ] || { echo 'no item 7 closes the linked-issue item' >&2; return 1; }
  # every line naming the perf type (the word, not `performance`) sits in
  # item 6 or is the enum line
  while IFS=: read -r n line; do
    if [ "$n" -ge "$start" ] && [ "$n" -lt "$end" ]; then continue; fi
    case "$line" in
      *'"type_detected": "feat |'*) continue ;;
    esac
    printf 'perf named outside the enum and the linked-issue step: %s:%s\n' "$n" "$line" >&2
    return 1
  done < <(grep -nE '(^|[^[:alnum:]_])perf([^[:alnum:]_]|$)' "$AGENT")
}

@test "#3925 the API-stability step binds no single type, and the docs companion defers to the Python docs' no-break rule" {
  step="$(_item 4)"
  [ -n "$step" ] || { echo 'no procedure item 4 in the agent' >&2; return 1; }
  case "$step" in
    *'verify no-public-break directly via LSP find-references on touched `public`/`open` symbols.'*) : ;;
    *) printf 'item 4 no longer verifies no-public-break directly:\n%s\n' "$step" >&2; return 1 ;;
  esac
  # item 4 names no PR type, so its no-break check is no refactor:-only rule
  case "$step" in
    *'`refactor:`'*|*'`feat'*|*'`perf'*) printf 'item 4 names a PR type:\n%s\n' "$step" >&2; return 1 ;;
  esac
  docs="$(tr '\n' ' ' < "$DOCS" | tr -s ' ')"
  case "$docs" in
    *'read [`development-python/docs/python-approver.md`](../../development-python/docs/python-approver.md) for all of that'*) : ;;
    *) echo 'the Swift docs companion no longer defers the shared procedure to the Python docs' >&2; return 1 ;;
  esac
  py="$(tr '\n' ' ' < "$PY_DOCS" | tr -s ' ')"
  case "$py" in
    *'**a `refactor:` PR, or a PR of any type the policy judges as a `refactor:` PR, that the gate let through with `!` still gets a finding here**'*) : ;;
    *) echo 'the shared no-break rule binds refactor: only' >&2; return 1 ;;
  esac
}

@test "#3925 the Swift docs companion carries no type list and no linked-issue item of its own" {
  run grep -nE '"type_detected"|Linked issue' "$DOCS"
  [ "$status" -eq 1 ] || { printf 'the docs companion grew its own copy:\n%s\n' "$output" >&2; return 1; }
}
