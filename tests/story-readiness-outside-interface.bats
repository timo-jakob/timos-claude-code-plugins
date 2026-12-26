#!/usr/bin/env bats
#
# story-readiness check 5 also fails a surface-touching story's test case that
# names neither its outside interface nor the contract that states it (#3838,
# epic #3830): a blind test author writes from the requirements alone. These are
# prose pins, since the agent is a model: the suite holds the rule's text in
# place. The last case pins that editing the agent moved the readiness gate
# version, so every stamp written before it is judged again once.

bats_require_minimum_version 1.5.0

load assertions

# The gate version before #3838: sha256 of story-readiness.md and size-check.zsh
# as they stood on main at b202b740.
PRE_3838_GATE=687aef376e90864279881559f339f4e306eb1e49ab89c9870f431c107a379a3f

setup() {
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  AGENT="$REPO_ROOT/development/agents/story-readiness.md"
  SIZE_CHECK="$REPO_ROOT/development/skills/refine-issue/scripts/size-check.zsh"
  # hard wraps joined, so a sentence is pinned whole wherever it wraps
  FLAT="$(tr '\n' ' ' < "$AGENT" | tr -s ' ')"
}

# Check 5's failing list: from its lead-in to the personas paragraph after it.
failing_list() {
  awk '/^   Check 5 fails — set `checks.outside_in_testable: false`/ { on = 1 }
       /^   \*\*Personas stay advisory\*\*/ { exit }
       on { print }' "$AGENT" | tr '\n' ' ' | tr -s ' '
}

@test "check 5 fails a test case that names no outside interface, per surface (#3838)" {
  contains "$(failing_list)" '- **no named outside interface** (#3838) — a test case that names neither its outside interface concretely nor the contract that states it. Naming the interface means, per surface: the command and its flags for `cli`; the method, the path and the expected status for `rest`; the service and the method for `grpc`; the visible label or role of the element the case acts on for `web-ui`.'
}

@test "a test case that points at its contract passes only when the pointer resolves (#3838)" {
  contains "$(failing_list)" 'A case that points at the contract that states its interface instead — the OpenAPI operation, the proto method — passes only when you find that operation or method in the repo'"'"'s published contract, and the case still names what the contract leaves open for it, such as the expected status where the operation lists several responses. A pointer that does not resolve there counts as unnamed, and so does one in a `cli` or `web-ui` case, which have no such contract: the question names the pointer.'
}

@test "issue-refiner drafts each test case with its outside interface named (#3838)" {
  contains "$(tr '\n' ' ' < "$REPO_ROOT/development/agents/issue-refiner.md" | tr -s ' ')" 'Each case'"'"'s `shape` names its outside interface: the command and its flags (`cli`); the method, the path and the expected status (`rest`); the service and the method (`grpc`); the visible label or role of the element the case acts on (`web-ui`). Only a `rest` or `grpc` case may instead point at the operation or method in the repo'"'"'s published contract, and it still names what the contract leaves open, such as the expected status (#3838).'
}

@test "the refinement question names the test case and what is missing (#3838)" {
  contains "$(failing_list)" 'A blind test author (`quality:acceptance-author`, #3833) writes a test from the requirements alone, so a case that leaves its interface unnamed cannot be written without guessing → the refinement question names the test case by its `id` and what is missing from it, e.g. "test case `error-1` names no method or expected status for its `rest` call".'
}

@test "the agent the rule names exists (#3838)" {
  [ -f "$REPO_ROOT/quality/agents/acceptance-author.md" ]
}

@test "the earlier failing cases stay, ending in a semicolon before the new one (#3838)" {
  contains "$(failing_list)" '- **defined but not spun out** — `test_cases` whose `issue` links are null, or point at closed/missing/unlabelled issues → cite the unlinked cases; - **no named outside interface** (#3838)'
}

@test "a none-surface story still skips check 5 (#3838)" {
  contains "$FLAT" '**Proportionality (protects the backlog).** A **`none`**-surface story — docs, chores, refactors, library-internal, plugin-authoring — **skips check 5 entirely**: it is not applicable, so `checks.outside_in_testable` is `true` and the verdict is exactly the four-check outcome as before.'
  contains "$FLAT" '**check 5 applies only to surface-touching stories** (a `none` surface skips it'
}

@test "ARCHITECTURE.md records the new check 5 condition (#3838)" {
  local arch
  arch="$(tr '\n' ' ' < "$REPO_ROOT/ARCHITECTURE.md" | tr -s ' ')"
  contains "$arch" 'Each test case also names its outside interface concretely — the command and its flags (`cli`), the method, path and expected status (`rest`), the service and method (`grpc`), the visible label or role (`web-ui`) — or points at the contract that states it, and the refinement question for a case that does neither names the case and what it is missing (#3838). A pointer passes only when the gate finds the OpenAPI operation or the proto method it names in the repo'"'"'s published contract.'
}

@test "the story-spec example's web-ui cases name their elements by role and label (#3838)" {
  local arch
  arch="$(tr '\n' ' ' < "$REPO_ROOT/ARCHITECTURE.md" | tr -s ' ')"
  contains "$arch" "\"shape\": \"fill the field 'Site name', click the button 'File job' -> heading 'Job filed' visible\", \"tooling\": \"playwright\""
  contains "$arch" "\"shape\": \"type 'Müller & Sons' into the field 'Site name', click the button 'File job' -> heading 'Job filed' shows it unchanged\", \"tooling\": \"playwright\""
  contains "$arch" "\"shape\": \"drop the connection while typing in the field 'Site name' -> alert 'Connection lost', the field keeps its text\", \"tooling\": \"playwright\""
}

@test "the gate version moved, so every stamp written before #3838 is judged again (#3838)" {
  local now
  now="$(cat "$AGENT" "$SIZE_CHECK" | shasum -a 256 | awk '{print $1}')"
  matches "$now" '^[0-9a-f]{64}$'
  [ "$now" != "$PRE_3838_GATE" ]
}

@test "readiness-stamp hashes the same two files the gate-version case reads (#3838)" {
  contains "$(cat "$REPO_ROOT/development/skills/resolve-issue/scripts/readiness-stamp.zsh")" 'gate_version="$(cat -- "$agent_file" "$size_check" | _sha256)"'
}
