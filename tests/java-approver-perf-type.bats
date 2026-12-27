#!/usr/bin/env bats
#
# Needles for #3923: the Java approver knows the `perf` type. The agent's
# `type_detected` enum and its docs companion's both name `perf` and stay one
# list, and the agent's linked-issue step fetches the issue on a `perf:` PR
# whose body does not state the measured gain (the #3920 scope note), with no
# `feat_no_linked_issue` finding for a `perf:` PR. The `perf:` criteria
# themselves live only in the core policy. Prose is matched as flattened
# paragraphs (lines joined by single spaces), so re-wrapping a paragraph never
# reds a needle.

bats_require_minimum_version 1.5.0

setup() {
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  AGENT="$REPO_ROOT/development-java/agents/java-approver.md"
  DOCS="$REPO_ROOT/development-java/docs/java-approver.md"
  STEP='Step 6 — Linked issue (for `feat:` and `perf:`)'
  # the linked-issue step's two sentences that name the perf type
  PERF_FETCH='For `perf:` and `perf!:` types, fetch the linked issue when the PR body does not state the measured gain: the policy'"'"'s `perf:` section lets the linked issue state it, and that section'"'"'s must-haves decide what an unmet one costs.'
  PERF_NO_FINDING='On a `perf:` PR this step emits no `feat_no_linked_issue` finding.'
  export LC_ALL=C
  [ -s "$AGENT" ]
  [ -s "$DOCS" ]
}

# The `type_detected` enum line of <file>: exactly one, else fail.
_enum() {
  run grep -E '^ *"type_detected": "feat \|' "$1"
  [ "$status" -eq 0 ] || { echo "no type_detected enum in $1" >&2; return 1; }
  [ "${#lines[@]}" -eq 1 ] || { printf 'type_detected enums in %s:\n%s\n' "$1" "$output" >&2; return 1; }
  # the enum's values, trimmed of indentation and a trailing comma
  printf '%s\n' "${lines[0]}" | sed -E 's/^ *"type_detected": "//; s/",? *$//'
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

# The numbered item `6.` of the docs companion's step list, flattened.
_docs_item6() {
  awk '
    /^6\. \*\*Linked issue/ { on = 1 }
    on && /^7\. / { exit }
    on { print }
  ' "$DOCS" | tr '\n' ' ' | tr -s ' '
}

@test "#3923 the Java approver agent's type_detected list names perf" {
  enum="$(_enum "$AGENT")"
  case " $enum " in
    *' perf |'*) : ;;
    *) printf 'perf missing from the agent type_detected: %s\n' "$enum" >&2; return 1 ;;
  esac
}

@test "#3923 the docs companion's type_detected list names perf and equals the agent's" {
  agent="$(_enum "$AGENT")"
  docs="$(_enum "$DOCS")"
  case " $docs " in
    *' perf |'*) : ;;
    *) printf 'perf missing from the docs type_detected: %s\n' "$docs" >&2; return 1 ;;
  esac
  [ "$agent" = "$docs" ] || { printf 'agent: %s\ndocs:  %s\n' "$agent" "$docs" >&2; return 1; }
}

@test "#3923 the agent's linked-issue step fetches the issue on a perf: PR whose body does not state the measured gain" {
  grep -qxF "### $STEP" "$AGENT"
  step="$(_section "$AGENT" "$STEP")"
  [ -n "$step" ] || { echo 'no linked-issue step covering perf:' >&2; return 1; }
  case "$step" in
    *'For `feat:` and `feat!:` types, the policy requires a linked GitHub issue.'*) : ;;
    *) printf 'the feat: linked-issue requirement is gone:\n%s\n' "$step" >&2; return 1 ;;
  esac
  case "$step" in
    *"$PERF_FETCH"*) : ;;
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
    *"$PERF_NO_FINDING"*) : ;;
    *) printf 'a perf: PR could get feat_no_linked_issue:\n%s\n' "$step" >&2; return 1 ;;
  esac
  case "$step" in
    *'Judge the policy'"'"'s measured-gain must-have from the PR body and, when it is present, the linked issue'"'"'s body together: a gain stated in the issue meets it, so an unmet one is found only after this fetch.'*) : ;;
    *) printf 'the issue body is not read for the measured gain:\n%s\n' "$step" >&2; return 1 ;;
  esac
  # no file still says the fetch is for feat: only
  run grep -nF 'Linked issue (for `feat:` only)' "$AGENT" "$DOCS"
  [ "$status" -eq 1 ]
}

@test "#3923 the docs companion's linked-issue item covers perf: as the agent's step does" {
  item="$(_docs_item6)"
  [ -n "$item" ] || { echo 'no linked-issue item in the docs companion' >&2; return 1; }
  case "$item" in
    *'6. **Linked issue (for `feat:` and `perf:`).**'*) : ;;
    *) printf 'the docs item is not for feat: and perf:\n%s\n' "$item" >&2; return 1 ;;
  esac
  case "$item" in
    *'On a `feat:` PR it judges whether the implementation in the diff visibly addresses the user story.'*) : ;;
    *) printf 'the docs user-story judgement is not scoped to feat:\n%s\n' "$item" >&2; return 1 ;;
  esac
  case "$item" in
    *'On a `perf:` PR whose body does not state the measured gain it reads the issue for it, and raises no missing-linked-issue finding.'*) : ;;
    *) printf 'the docs item does not describe the perf: fetch:\n%s\n' "$item" >&2; return 1 ;;
  esac
}

@test "#3923 the agent states no perf: criteria of its own: perf appears only in the enum and the linked-issue step" {
  # every line naming the perf type (the word, not `performance`) sits in the
  # linked-issue step or is the enum line, and inside that step only the two
  # pinned sentences name it
  step_start="$(grep -nxF "### $STEP" "$AGENT" | cut -d: -f1)"
  [ -n "$step_start" ] || { echo "no '### $STEP' heading in the agent" >&2; return 1; }
  step_end="$(awk -v s="$step_start" 'NR > s && /^##/ { print NR; exit }' "$AGENT")"
  [ -n "$step_end" ] || { echo 'no heading closes the linked-issue step' >&2; return 1; }
  while IFS=: read -r n line; do
    if [ "$n" -ge "$step_start" ] && [ "$n" -lt "$step_end" ]; then continue; fi
    case "$line" in
      *'"type_detected": "feat |'*) continue ;;
    esac
    printf 'perf named outside the enum and the linked-issue step: %s:%s\n' "$n" "$line" >&2
    return 1
  done < <(grep -nE '(^|[^[:alnum:]_])perf([^[:alnum:]_]|$)' "$AGENT")
  rest="$(_section "$AGENT" "$STEP")"
  rest="${rest/"$PERF_FETCH"/}"
  rest="${rest/"$PERF_NO_FINDING"/}"
  run grep -oE '.{0,60}(^|[^[:alnum:]_])perf([^[:alnum:]_]|$).{0,60}' <<<"$rest"
  [ "$status" -eq 1 ] || { printf 'the linked-issue step names perf outside its two pinned sentences: %s\n' "$output" >&2; return 1; }
}

@test "#3923 the no-break rule of the API-stability and per-type steps binds every type the policy judges as a refactor: PR" {
  step="$(_section "$AGENT" 'Step 4 — Read the API-stability artifact')"
  [ -n "$step" ] || { echo 'no API-stability step in the agent' >&2; return 1; }
  case "$step" in
    *'A `refactor:` PR, or a PR of any type the policy judges as a `refactor:` PR, that the gate let through with `!` still gets a finding here, because `refactor:` is non-negotiably no-break.'*) : ;;
    *) printf 'the gate-bypass rule binds refactor: only:\n%s\n' "$step" >&2; return 1 ;;
  esac
  case "$step" in
    *'the principle (a `refactor:` PR, or a PR of any type the policy judges as a `refactor:` PR, must be no-break) still holds and you evaluate it from the diff at Step 8.'*) : ;;
    *) printf 'the gate-absent principle binds refactor: only:\n%s\n' "$step" >&2; return 1 ;;
  esac
  step8="$(_section "$AGENT" 'Step 8 — Per-type evaluation')"
  [ -n "$step8" ] || { echo 'no per-type step in the agent' >&2; return 1; }
  case "$step8" in
    *'For `refactor:` specifically, and for any type the policy judges as a `refactor:` PR, confirm from the diff'*) : ;;
    *) printf 'the diff no-break check binds refactor: only:\n%s\n' "$step8" >&2; return 1 ;;
  esac
  docs="$(tr '\n' ' ' < "$DOCS" | tr -s ' ')"
  case "$docs" in
    *'| Approver (this agent) | Depends on PR type — `feat!:` allows it; `refactor:`, and any type the policy judges as a `refactor:` PR, does not |'*) : ;;
    *) echo 'the docs layer table binds refactor: only' >&2; return 1 ;;
  esac
}
