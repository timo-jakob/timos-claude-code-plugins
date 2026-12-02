#!/usr/bin/env bats
#
# Every review round is the checked-in workflow, on both launch paths (#3449,
# epic #3441).
#
# SKILL.md §3.5 names both launch paths: a chain step hands each round to its
# root as reference/chain-steps/round-handoff.md says (#3493), and a run whose
# root is in session launches review-round.js itself. The new shard
# reference/review-loop/workflow-round.md states the one superseding rule, and
# points at round-handoff.md for reading a round's result and its recoveries
# rather than restating them. ARCHITECTURE.md records the workflow as the
# dispatcher, the root as its launcher, and the failed-step rule.
#
# Nothing a script runs can see a session launch a workflow, so a needle sweep
# is what holds it. Needles are matched against whitespace-squeezed text, so a
# reflow cannot retire one, and each is anchored by content, never by line
# number (#1189). Every needle has a mutation control: cutting its sentence
# reds its check.

bats_require_minimum_version 1.5.0

load assertions

setup() {
  export HOME="$BATS_TEST_TMPDIR/home"
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  SKILL_DIR="$REPO_ROOT/development/skills/resolve-issue"
  SKILL="$SKILL_DIR/SKILL.md"
  INDEX="$SKILL_DIR/reference/review-loop.md"
  WR="$SKILL_DIR/reference/review-loop/workflow-round.md"
  SUBS="$SKILL_DIR/reference/review-loop/subagents.md"
  HANDOFF="$SKILL_DIR/reference/chain-steps/round-handoff.md"
  ARCH="$REPO_ROOT/ARCHITECTURE.md"
}

# A file's text (or stdin) on one line, whitespace squeezed.
flat() { tr '\n' ' ' < "${1:-/dev/stdin}" | tr -s ' '; }

# SKILL.md's §3.5, from its heading to §4's, on one line.
skill_35() {
  awk '/^### 3\.5 /{f=1} /^### 4\. /{f=0} f' "${1:-$SKILL}" | flat
}

# ARCHITECTURE.md's *Round handoff and verdict contracts (#1934)* section, up
# to the next `## ` heading, on one line.
arch_round_contracts() {
  awk '/^## Round handoff and verdict contracts \(#1934\)$/{f=1; print; next} f && /^## /{exit} f' "${1:-$ARCH}" | flat
}

# The *Subagent dispatch mechanism* paragraph alone, on one line.
arch_dispatch_paragraph() {
  awk '/^\*\*Subagent dispatch mechanism\.\*\*/{f=1} f && /^$/{exit} f' "${1:-$ARCH}" | flat
}

# --- the needles, one array per site -------------------------------------------

SKILL_NEEDLES=(
  'Every round is the checked-in workflow, `review-round.js` (#3449), on both launch paths, for round 1 and every later round.'
  'A chain step hands each round to its root as `reference/chain-steps/round-handoff.md` says.'
  'A run whose root is in session, pipeline-started or an attended `--resume`, launches `review-round.js` itself.'
  'see `reference/review-loop/workflow-round.md` § Workflow rounds — every round is the checked-in workflow (#3449)'
  "The one exception is a run whose root is in session when the round's result carries an open decision: that run stops with no PR, as \`reference/review-loop/workflow-round.md\` says (#3449)."
  'Every round being the workflow (#3449), that re-dispatch is a whole new round, as `reference/review-loop/workflow-round.md` says: no root and no step re-dispatches the panel alone.'
)

WR_NEEDLES=(
  '### Workflow rounds — every round is the checked-in workflow (#3449)'
  'on both launch paths, round 1 and every later round alike.'
  "For every round step #3442's split assigns to the workflow, the workflow governs wherever \`SKILL.md\` or another shard has the conductor dispatch or sequence that step."
  "\`review-round.js\`'s header records that split."
  'The superseded prose is not an alternative a run may take, and no sentence of it is a choice, a fallback or a flag.'
  'A step of a human-started run cannot launch a workflow, so it hands each round to its root as `reference/chain-steps/round-handoff.md` says.'
  'A run whose root is in session, pipeline-started or an attended `--resume`, has no re-dispatched step, so its root does all of it.'
  'It runs the round boundary and writes the launch input as `round-handoff.md` step 1 says, and launches `review-round.js` as its step 2 says.'
  "It then reads the result and takes its recoveries as that file's re-dispatched step does, with the open-decision stop below in place of step 3 and no other change."
  "Where that step would end by asking for the next round, a root in session runs that round's boundary as step 1 says and launches it as step 2 says, since no root above it will."
  "**A round's result is read as \`round-handoff.md\` says, on both launch paths, and so are its recoveries.** This shard restates none of those rules."
  "No root and no step re-derives a verdict from a subagent's prose."
  'see `reference/chain-steps/round-handoff.md` § The round hand-off (#3493)'
  "When a round's result reports a round subagent's step as failed (it returned nothing, or a document \`round-outcome/v1\` rejects), the round is relaunched once,"
  'the round is relaunched once, as a whole new round starting at the panel, under the one-retry cap `round-handoff.md` keeps.'
  'Every other failed step, a launch included, takes the recovery `round-handoff.md` names for its `stopped_at`.'
  'If the same cause fails again, the run names the failed step and its round, opens no PR and stops, and its checkpoint (#2920) keeps it resumable. This is the same on both launch paths.'
  '**The one re-dispatch of `**Stall retry.**` in `reference/review-loop/subagents.md` is superseded for every step the workflow owns:** no root and no step re-dispatches a single round subagent.'
  'When the workflow cannot be launched, the run reports the launch error and stops, as `round-handoff.md` says for a result whose `stopped_at` is `launch`.'
  '**A launch that cannot start is reported, never worked around.**'
  'It never falls back to dispatching the round subagents itself.'
  "Until #3450 lands, when a clean round result carries an open decision, such a run ends as a plain stop and prints each decision's question, options and recommendation."
  "That holds when the loop status is \`CONVERGED\` too: no PR opens from that round. The round's checkpoint (#2920) keeps the run resumable."
  "The stop writes no clean-stop marker, since writing one deletes the checkpoint, and emits the run's record (§7)."
  'When the result is not clean, the root takes the recovery `round-handoff.md` names for its `stopped_at` and neither asks nor records any of its open decisions.'
  "A relaunched round that raises one again stops as above, and a run that ends in report-and-stop prints each one's question, options and recommendation with its report."
  'A root in session asks the human nothing here.'
  'A chain root keeps asking each open decision as `round-handoff.md` step 3 says.'
)

ARCH_DISPATCH_NEEDLE="**The checked-in round workflow, \`development/skills/resolve-issue/workflows/review-round.js\`, is the dispatcher of the round subagents, and the root is its launcher (#3449):** a root in session launches it directly, and a chain step's root launches it on the step's hand-off. Each reads the round's result as \`development/skills/resolve-issue/reference/chain-steps/round-handoff.md\` says."

ARCH_FAILED_NEEDLE='**A failed round step (#3449).** A round step that the workflow reports as failed (a subagent that returned nothing, or a document `round-outcome/v1` rejects) relaunches the round once, as a whole new round starting at the panel, under the one-retry cap `reference/chain-steps/round-handoff.md` keeps in `round-<R>-attempts.json`. If the same cause fails again, the run reports and stops with its checkpoint (#2920) intact and names the failed step and its round. No root and no step re-dispatches a single round subagent, on either launch path.'

# A copy of file $1 with literal $2 cut out of its squeezed text, printed as a
# path. The cut copy is one line, which every reader below accepts.
cut_copy() {
  local out="$BATS_TEST_TMPDIR/cut-$RANDOM-$(basename "$1")"
  flat "$1" | NEEDLE="$2" perl -pe 's/\Q$ENV{NEEDLE}\E//g' > "$out"
  printf '%s\n' "$out"
}

# --- AC1 + AC4: SKILL.md §3.5 ----------------------------------------------------

skill_pins() {  # <§3.5 text, squeezed>
  local s="$1" n
  [ -n "$s" ] || { echo "SKILL.md §3.5 not found"; return 1; }
  for n in "${SKILL_NEEDLES[@]}"; do contains "$s" "$n" || return 1; done
}

@test "AC1/AC4: SKILL.md §3.5 names both launch paths and points at workflow-round.md" {
  skill_pins "$(skill_35)"
}

@test "MUTATION: cutting each SKILL.md needle reds the §3.5 pins" {
  local n s
  for n in "${SKILL_NEEDLES[@]}"; do
    s="$(skill_35)"
    s="${s//"$n"/}"
    run skill_pins "$s"
    [ "$status" -ne 0 ] || { echo "still held after cutting: $n"; return 1; }
  done
}

# --- AC2 + AC3 + AC4 + AC5 + AC6: the shard -------------------------------------

wr_pins() {  # [shard file]
  local s n; s="$(flat "${1:-$WR}")"
  for n in "${WR_NEEDLES[@]}"; do contains "$s" "$n" || return 1; done
}

@test "AC2-AC6: workflow-round.md states the superseding rule and points at round-handoff.md" {
  [ -f "$WR" ]
  wr_pins
}

@test "MUTATION: cutting each workflow-round.md needle reds the shard pins" {
  local n cut
  for n in "${WR_NEEDLES[@]}"; do
    cut="$(cut_copy "$WR" "$n")"
    run wr_pins "$cut"
    [ "$status" -ne 0 ] || { echo "still held after cutting: $n"; return 1; }
  done
}

@test "AC2: the index lists workflow-round.md first in its read order" {
  local first
  first="$(grep -m1 -E '^[0-9]+\. ' "$INDEX")"
  starts_with "$first" '1. `reference/review-loop/workflow-round.md`'
  contains "$(flat "$INDEX")" '1. `reference/review-loop/workflow-round.md` — every round is the checked-in workflow, on both launch paths (#3449); it supersedes the dispatch prose below. 2. `reference/review-loop/core.md`'
}

@test "AC2 non-vacuity: an index that lists core.md first reds the read-order check" {
  local first
  first="$(grep -v 'workflow-round.md' "$INDEX" | grep -m1 -E '^[0-9]+\. ')"
  run starts_with "$first" '1. `reference/review-loop/workflow-round.md`'
  [ "$status" -ne 0 ]
}

@test "AC3: workflow-round.md restates no round-handoff.md rule" {
  local s t
  s="$(flat "$WR")"
  # no one-retry file of its own, no result-reading rule, no launch-input fields
  for t in 'round-<R>-attempts.json' '`clean`' 'failed_steps' 'held_gate_attest' \
           'launch_input' 'round-requested' 'round-<R>-launch.json' 'round-<R>-result.json'; do
    lacks "$s" "$t" || return 1
  done
}

@test "AC3 non-vacuity: a restated attempts-file rule reds the no-restate check" {
  local s
  s="$(flat "$WR") It keeps \`round-<R>-attempts.json\` itself."
  run lacks "$s" 'round-<R>-attempts.json'
  [ "$status" -ne 0 ]
}

# Print every sentence of $1 (one line of text) that names the conductor's own
# dispatch of a round subagent without negating it. Prints nothing when every
# such sentence is a negation or a supersession.
offering_sentences() {
  printf '%s\n' "$1" | perl -ne '
    for my $s (split /(?<=[.:])\s+/) {
      next unless $s =~ /(dispatch\w*\s+(the|a single|each)\s+round subagents?|conductor-dispatched|superseded prose)/i;
      next if $s =~ /\b(never|no|not|nothing|superseded)\b/i;
      print "$s\n";
    }'
}

@test "AC1: no sentence offers the conductor-dispatched round as a choice, a fallback or a flag" {
  local out
  out="$(offering_sentences "$(flat "$WR")")"
  [ -z "$out" ] || { printf 'offering sentence(s) in workflow-round.md:\n%s\n' "$out"; return 1; }
  out="$(offering_sentences "$(skill_35)")"
  [ -z "$out" ] || { printf 'offering sentence(s) in SKILL.md §3.5:\n%s\n' "$out"; return 1; }
}

@test "AC1 non-vacuity: a planted fallback sentence is caught by the sweep" {
  local out
  out="$(offering_sentences "$(flat "$WR"). When the launch fails, the root may dispatch the round subagents itself.")"
  [ -n "$out" ]
  out="$(offering_sentences "$(skill_35). A --conductor-dispatched flag keeps the old path.")"
  [ -n "$out" ]
}

@test "AC4/AC8: the superseded Stall retry paragraph stays in subagents.md" {
  local s
  s="$(flat "$SUBS")"
  contains "$s" '**Stall retry.** A missing or invalid verdict is exactly a `round-handoff.zsh read-verdict` exit 3, a missing file included. It gets exactly one re-dispatch, then report-and-stop'
}

# Until the story is on main, every WIP commit and every uncommitted edit since
# the merge-base counts, so the check diffs the base against the working tree.
# Once main holds the shard, only the commit that added it counts, so the check
# pins #3449's scope and never forbids a later story's edit.
STORY_SHARD="development/skills/resolve-issue/reference/review-loop/workflow-round.md"
KEPT_FILES=(
  development/skills/resolve-issue/reference/review-loop/subagents.md
  development/skills/resolve-issue/reference/chain-steps/round-handoff.md
)

kept_unchanged_in() {  # <commit>: the commit leaves both kept files unchanged
  git -C "$REPO_ROOT" diff --quiet "$1^" "$1" -- "${KEPT_FILES[@]}"
}

kept_unchanged_since() {  # <base>: the working tree matches <base> in both kept files
  git -C "$REPO_ROOT" diff --quiet "$1" -- "${KEPT_FILES[@]}"
}

@test "AC8: this story leaves subagents.md and round-handoff.md byte-unchanged" {
  local add base
  base="$(git -C "$REPO_ROOT" merge-base HEAD origin/main 2>/dev/null)" || base=""
  [ -n "$base" ] || skip "no origin/main to diff against"
  if git -C "$REPO_ROOT" cat-file -e "$base:$STORY_SHARD" 2>/dev/null; then
    add="$(git -C "$REPO_ROOT" log --diff-filter=A --format=%H -1 -- "$STORY_SHARD")"
    kept_unchanged_in "$add"
  else
    kept_unchanged_since "$base"
  fi
}

@test "AC8 non-vacuity: the commit that added round-handoff.md reds the unchanged check" {
  local add
  add="$(git -C "$REPO_ROOT" log --diff-filter=A --format=%H -1 -- "${KEPT_FILES[1]}" 2>/dev/null)" || add=""
  [ -n "$add" ] || skip "round-handoff.md's adding commit is not in this clone"
  run kept_unchanged_in "$add"
  [ "$status" -ne 0 ]
}

@test "AC8 non-vacuity: a base before round-handoff.md existed reds the unmerged check" {
  local add
  add="$(git -C "$REPO_ROOT" log --diff-filter=A --format=%H -1 -- "${KEPT_FILES[1]}" 2>/dev/null)" || add=""
  [ -n "$add" ] || skip "round-handoff.md's adding commit is not in this clone"
  run kept_unchanged_since "$add^"
  [ "$status" -ne 0 ]
}

# --- AC7 + AC9: ARCHITECTURE.md -------------------------------------------------

arch_pins() {  # <dispatch paragraph text> <round contracts section text>
  contains "$1" "$ARCH_DISPATCH_NEEDLE" || return 1
  contains "$2" "$ARCH_FAILED_NEEDLE" || return 1
}

@test "AC7/AC9: ARCHITECTURE.md names the workflow as dispatcher and records the failed-step rule" {
  arch_pins "$(arch_dispatch_paragraph)" "$(arch_round_contracts)"
}

@test "MUTATION: cutting either ARCHITECTURE.md needle reds its pin" {
  local p sec
  p="$(arch_dispatch_paragraph)"; sec="$(arch_round_contracts)"
  run arch_pins "${p//"$ARCH_DISPATCH_NEEDLE"/}" "$sec"
  [ "$status" -ne 0 ]
  run arch_pins "$p" "${sec//"$ARCH_FAILED_NEEDLE"/}"
  [ "$status" -ne 0 ]
}

@test "AC9 non-vacuity: the failed-step rule outside its section does not count" {
  local f="$BATS_TEST_TMPDIR/arch-moved.md"
  # open a new H2 right before the paragraph: the section reader must stop short of it
  perl -0pe 's/\*\*A failed round step \(#3449\)\.\*\*/## Elsewhere\n\n**A failed round step (#3449).**/' "$ARCH" > "$f"
  run arch_pins "$(arch_dispatch_paragraph "$f")" "$(arch_round_contracts "$f")"
  [ "$status" -ne 0 ]
}
