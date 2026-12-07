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
  "The one exception is an unattended root in session, which is a pipeline-started run, when the round's result carries an open decision: that run stops with no PR, while an attended one handles those decisions before §4, both as \`reference/review-loop/workflow-round.md\` says (#3450)."
  "On an unattended root in session whose round's result carries an open decision, the plain stop in \`reference/review-loop/workflow-round.md\` wins over the automatic grant, and posting the typed comment is its one escalation step, as that file says (#3450)."
  "On an unattended root in session whose round's result carries an open decision, the plain stop in \`reference/review-loop/workflow-round.md\` takes the place of the next round (#3450)."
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
  "It then reads the result and takes its recoveries as that file's re-dispatched step does, with no other change."
  'On a clean result that carries an open decision, an attended root in session takes step 3 itself and an unattended one takes the plain stop below.'
  "Where that step would end by asking for the next round, a root in session runs that round's boundary as step 1 says and launches it as step 2 says, since no root above it will."
  "**A round's result is read as \`round-handoff.md\` says, on both launch paths, and so are its recoveries.** This shard restates none of those rules."
  "No root and no step re-derives a verdict from a subagent's prose."
  'see `reference/chain-steps/round-handoff.md` § The round hand-off (#3493)'
  '**A failed step relaunches its round once, from its resume point, then the run stops.**'
  "When a round's result reports a round subagent's step as failed (it returned nothing, or a document \`round-outcome/v1\` rejects), the round is relaunched once,"
  'the round is relaunched once, from its resume point as `round-handoff.md` says, under the one-retry cap `round-handoff.md` keeps.'
  'Every other failed step, a launch included, takes the recovery `round-handoff.md` names for its `stopped_at`.'
  'If the same cause fails again, the run names the failed step and its round, opens no PR and stops, and its checkpoint (#2920) keeps it resumable. This is the same on both launch paths.'
  '**The one re-dispatch of `**Stall retry.**` in `reference/review-loop/subagents.md` is superseded for every step the workflow owns:** no root and no step re-dispatches a single round subagent.'
  'When the workflow cannot be launched, the run reports the launch error and stops, as `round-handoff.md` says for a result whose `stopped_at` is `launch`.'
  '**A launch that cannot start is reported, never worked around.**'
  'It never falls back to dispatching the round subagents itself.'
  "**On a run whose root is in session, a clean round's open decisions follow its root mode (#3450).**"
  "An attended root in session, by the root mode it resolved with \`scripts/resolve-session.zsh\`, asks and records them in its own session as \`round-handoff.md\` has the chain root do in its step 3 and the re-dispatched step do under *An answer that differs from its recommendation is kept until a fix pass takes it*, *A gap answer becomes a document change in this story's PR* and *The decisions taken are durable*."
  "With no handoff to carry them, it records each answer it was given in \`decisions-asked.json\` itself, in the form the re-dispatched step records a handoff's \`answers\`."
  "Once every open decision of the round is answered or taken, the root takes the loop status's own path, as that step does: a \`CONVERGED\` round goes on to §4 and the PR, an \`AWAITING_FIX\` round to the next round, whose launch carries the pending answers in \`fix.guidance\`, and every other status to its own terminal path."
  'An answer still pending when the run ends is filed as a follow-up issue, as `round-handoff.md` says.'
  '**An unattended root in session, which is a pipeline-started run, takes the plain stop.**'
  "When a clean round result carries an open decision, such a run ends as a plain stop and prints each decision's question, options and recommendation."
  'It also posts them as one comment on the issue, which says that a human answers them with an attended `--resume`.'
  "That holds whatever the loop status, \`CONVERGED\` included: no PR opens from that round. The round's checkpoint (#2920) keeps the run resumable until an unattended run without \`--resume\` clears it, as §0a says."
  "The stop writes no clean-stop marker, since writing one deletes the checkpoint, and emits the run's record (§7). It records no answer."
  "**The plain stop's one escalation step is posting the typed comment.**"
  "When the loop status goes to *Escalation* (\`ESCALATE_*\` or \`BUDGET_EXHAUSTED\`), the plain stop also posts the typed comment \`reference/escalation.md\` describes and takes no other step of that file: it writes no clean-stop marker, clears no checkpoint, and keeps the round's checkpoint (#2920)."
  "Before posting it, the root replaces that comment's *How to proceed* line and its re-run options with one line telling the human to answer with \`/development:resolve-issue <N> --resume\`, which resumes from that checkpoint."
  "**A round whose result is not clean has none of its open decisions asked.**"
  'The root takes the recovery `round-handoff.md` names for its `stopped_at` and neither asks nor records any of its open decisions, in either root mode.'
  "A relaunched round that raises one again is handled as above, and a run that ends in report-and-stop prints each one's question, options and recommendation with its report."
  'A chain root keeps asking each open decision as `round-handoff.md` step 3 says.'
)

ARCH_DISPATCH_NEEDLE="**The checked-in round workflow, \`development/skills/resolve-issue/workflows/review-round.js\`, is the dispatcher of the round subagents, and the root is its launcher (#3449):** a root in session launches it directly, and a chain step's root launches it on the step's hand-off. Each reads the round's result as \`development/skills/resolve-issue/reference/chain-steps/round-handoff.md\` says."

ARCH_FAILED_NEEDLE='**A failed round step (#3449).** A round step that the workflow reports as failed (a subagent that returned nothing, or a document `round-outcome/v1` rejects) relaunches the round once, from its resume point as `reference/chain-steps/round-handoff.md` says, under the one-retry cap `reference/chain-steps/round-handoff.md` keeps in `round-<R>-attempts.json`. If the same cause fails again, the run reports and stops with its checkpoint (#2920) intact and names the failed step and its round. No root and no step re-dispatches a single round subagent, on either launch path.'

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

# --- #3450: open decisions on a run whose root is in session ---------------------
#
# An attended root in session asks and records a clean round's open decisions as
# the chain does; only an unattended root in session keeps the plain stop. The
# rules stay in round-handoff.md; the sites below point at them.

CHECKPOINT="$BATS_TEST_DIRNAME/../development/skills/resolve-issue/reference/checkpoint.md"

CP_NEEDLES=(
  "5. **Before step 4's path, the restored round's open decisions (#3450).** From \`last_round: k\`, with k >= 1, before the root takes the restored status's path, it reads round k's open decisions from the \`outcome-<k>-<kind>.json\` files in the restored work-dir, each checked with \`round-outcome.zsh validate\`."
  'Each one that no `decisions-asked.json` or `decisions-taken.json` entry names by `question` it asks and records as `reference/review-loop/workflow-round.md` has an attended root in session do.'
  "When the validator rejects a file, the root relays its stderr line, emits the run's record as \`failed\` and stops."
  'A restored `CONVERGED` status whose decisions are all answered goes on to the PR.'
  "An \`AWAITING_FIX\` round's fix pass ran after its checkpoint, so step 4 goes on to round k+1 from step 2's resume point, and that round's open decisions come with its result; the root never dispatches a fix pass on its own."
  "From \`last_round: k\`, with k >= 1, step 5 runs before step 4's path: the root takes the path step 4 names only once step 5 has handled round k's open decisions (#3450)."
)

ARCH_OPEN_DECISIONS_NEEDLE="**Open decisions on both launch paths (#3450).** A clean round's open decisions are classified, asked and recorded by one rule set on both launch paths, the one \`development/skills/resolve-issue/reference/chain-steps/round-handoff.md\` states: only \`intent\` and \`gap\` are put to a human, an \`implementation\` entry takes its recommendation, and a clean \`CONVERGED\` round whose decisions are answered goes on to the PR. An unattended root in session asks nothing: it stops with no PR and its checkpoint (#2920) intact. The open decisions of a round whose result is not clean are never asked."

# The old #3449 wording this story retires.
RETIRED_PHRASES=(
  'Until #3450 lands'
  'an open decision stops the run, for now'
  'with the open-decision stop below in place of step 3'
)

# ARCHITECTURE.md's *Round outcome contract* section, up to the next `## `, on one line.
arch_round_outcome() {
  awk '/^## Round outcome contract \(`round-outcome\/v1`\)$/{f=1; print; next} f && /^## /{exit} f' "${1:-$ARCH}" | flat
}

# checkpoint.md's *Resuming from a checkpoint* section, on one line.
cp_resume() {
  awk '/^## Resuming from a checkpoint \(#2920\)$/{f=1; print; next} f && /^## /{exit} f' "${1:-$CHECKPOINT}" | flat
}

cp_pins() {  # <section text, squeezed>
  local s="$1" n
  [ -n "$s" ] || { echo "Resuming from a checkpoint not found"; return 1; }
  for n in "${CP_NEEDLES[@]}"; do contains "$s" "$n" || return 1; done
  # the new step follows step 4, which stays where it was
  local four="${s%%"**From \`last_round: k\`, with k >= 1**"*}"
  [ "$four" != "$s" ] || return 1
  local rest="${s#"$four"}"
  contains "$rest" "${CP_NEEDLES[1]}" || return 1
}

@test "#3450 AC7: checkpoint.md's resume gains the open-decisions step after step 4" {
  cp_pins "$(cp_resume)"
}

@test "#3450 MUTATION: cutting each checkpoint.md needle reds the resume pins" {
  local n s
  for n in "${CP_NEEDLES[@]}"; do
    s="$(cp_resume)"
    s="${s//"$n"/}"
    run cp_pins "$s"
    [ "$status" -ne 0 ] || { echo "still held after cutting: $n"; return 1; }
  done
}

@test "#3450 AC10: ARCHITECTURE.md states the open-decisions rule in its Round outcome contract" {
  contains "$(arch_round_outcome)" "$ARCH_OPEN_DECISIONS_NEEDLE"
}

@test "#3450 MUTATION: cutting the ARCHITECTURE.md paragraph reds its pin" {
  local sec
  sec="$(arch_round_outcome)"
  run contains "${sec//"$ARCH_OPEN_DECISIONS_NEEDLE"/}" "$ARCH_OPEN_DECISIONS_NEEDLE"
  [ "$status" -ne 0 ]
}

@test "#3450 AC10 non-vacuity: the paragraph outside its section does not count" {
  local f="$BATS_TEST_TMPDIR/arch-moved-3450.md"
  perl -0pe 's/\*\*Open decisions on both launch paths \(#3450\)\.\*\*/## Elsewhere\n\n**Open decisions on both launch paths (#3450).**/' "$ARCH" > "$f"
  run contains "$(arch_round_outcome "$f")" "$ARCH_OPEN_DECISIONS_NEEDLE"
  [ "$status" -ne 0 ]
}

# #3451: the Round outcome contract drops #3443's two interim clauses and
# records who decides what an open decision blocks, pointing at round-handoff.md.
ARCH_3451_NEEDLES=(
  "A subagent records an open decision only where it would otherwise have had to guess a human's answer, and it still finishes every item the decision does not block; an open decision never replaces or changes its verdict."
  "It does what an open decision blocks too, by the decision's \`recommendation\`, and an answer that differs reaches the next fix pass through \`fix.guidance\`."
  "How an open decision is asked and answered is \`development/skills/resolve-issue/reference/chain-steps/round-handoff.md\`'s, and this contract does not restate it."
)
ARCH_3451_RETIRED=(
  'until #3445 nothing reads its open decisions'
  'until #3445 reads open decisions'
)

arch_3451_pins() {  # <section text, squeezed>
  local s="$1" n
  for n in "${ARCH_3451_NEEDLES[@]}"; do contains "$s" "$n" || return 1; done
  for n in "${ARCH_3451_RETIRED[@]}"; do lacks "$s" "$n" || return 1; done
}

@test "#3451 AC7/AC8: the Round outcome contract records the open-decision rule and drops both interim clauses" {
  arch_3451_pins "$(arch_round_outcome)"
  # the opening paragraph now ends at the pointer to the verdict file
  contains "$(arch_round_outcome)" "it points at the step's \`round-verdict/v1\` file and never restates its result. At"
}

@test "#3451 MUTATION: cutting each recorded sentence or restoring each clause reds the ARCHITECTURE.md pins" {
  local sec n m
  sec="$(arch_round_outcome)"
  for n in "${ARCH_3451_NEEDLES[@]}"; do
    run arch_3451_pins "${sec//"$n"/}"
    [ "$status" -ne 0 ] || { echo "still held after cutting: $n"; return 1; }
  done
  m="${sec//"never restates its result. At"/"never restates its result, and until #3445 nothing reads its open decisions. At"}"
  [ "$m" != "$sec" ] || { echo "opening clause restore did not apply"; return 1; }
  run arch_3451_pins "$m"
  [ "$status" -ne 0 ]
  m="${sec//"every item the decision does not block; an open"/"every item the decision does not block, and, until #3445 reads open decisions, what it blocks too, by its \`recommendation\`; an open"}"
  [ "$m" != "$sec" ] || { echo "open-decision clause restore did not apply"; return 1; }
  run arch_3451_pins "$m"
  [ "$status" -ne 0 ]
}

retired_absent() {  # <workflow-round.md file> <SKILL.md file>
  local wr sk p
  wr="$(flat "$1")"; sk="$(flat "$2")"
  for p in "${RETIRED_PHRASES[@]}"; do
    lacks "$wr" "$p" || return 1
    lacks "$sk" "$p" || return 1
  done
}

@test "#3450 AC5/AC6: the retired 'for now' wording occurs in neither workflow-round.md nor SKILL.md" {
  retired_absent "$WR" "$SKILL"
}

@test "#3450 non-vacuity: restoring any retired phrase in either file reds the absence check" {
  local p f
  for p in "${RETIRED_PHRASES[@]}"; do
    f="$BATS_TEST_TMPDIR/wr-$RANDOM.md"; { cat "$WR"; printf '%s\n' "$p"; } > "$f"
    run retired_absent "$f" "$SKILL"
    [ "$status" -ne 0 ] || { echo "workflow-round.md held with: $p"; return 1; }
    f="$BATS_TEST_TMPDIR/sk-$RANDOM.md"; { cat "$SKILL"; printf '%s\n' "$p"; } > "$f"
    run retired_absent "$WR" "$f"
    [ "$status" -ne 0 ] || { echo "SKILL.md held with: $p"; return 1; }
  done
}


@test "#3450 non-vacuity: the open-decisions step placed before step 4 reds the order check" {
  local s step4='**From `last_round: k`, with k >= 1**'
  s="$(cp_resume)"
  s="${s//"${CP_NEEDLES[1]}"/}"
  s="${s//"$step4"/"${CP_NEEDLES[1]} $step4"}"
  run cp_pins "$s"
  [ "$status" -ne 0 ]
}

# --- #3503: the attended root in session skips an answered open decision ----------
#
# The already-answered check is stated once, in round-handoff.md step 3; the
# attended-root paragraph points at it right after the sentence it extends.

WR_3503_NEEDLE='It skips each open decision `round-handoff.md` step 3 finds already answered, as that step says.'
WR_3503_ANCHOR='and *The decisions taken are durable*.'

wr_3503_pins() {  # [shard file]
  local s; s="$(flat "${1:-$WR}")"
  contains "$s" "$WR_3503_ANCHOR $WR_3503_NEEDLE" || return 1
}

@test "#3503 AC6: workflow-round.md points the attended root at step 3's already-answered check" {
  wr_3503_pins
}

@test "#3503 MUTATION: cutting the pointer sentence reds its pin" {
  run wr_3503_pins "$(cut_copy "$WR" "$WR_3503_NEEDLE")"
  [ "$status" -ne 0 ]
}

@test "#3503 non-vacuity: the pointer away from its anchor reds its pin" {
  local f="$BATS_TEST_TMPDIR/wr-moved-3503.md"
  { flat "$(cut_copy "$WR" "$WR_3503_NEEDLE")"; printf ' %s\n' "$WR_3503_NEEDLE"; } > "$f"
  run wr_3503_pins "$f"
  [ "$status" -ne 0 ]
}

# --- #3452: a failed step relaunches from its resume point ------------------------
#
# The shard's failed-step heading follows the resume-point rule; the old
# whole-round wording is retired.

WR_3452_RETIRED='one whole-round relaunch'

@test "#3452: workflow-round.md lacks the retired whole-round relaunch wording" {
  lacks "$(flat "$WR")" "$WR_3452_RETIRED"
}

@test "#3452 MUTATION: restoring the whole-round heading reds the absence check, cutting it restores green" {
  local f s
  f="$BATS_TEST_TMPDIR/wr-3452.md"
  perl -0pe 's/\*\*A failed step relaunches its round once, from its resume point, then the run\s+stops\.\*\*/**A failed step gets one whole-round relaunch, then the run stops.**/' "$WR" > "$f"
  s="$(flat "$f")"
  run lacks "$s" "$WR_3452_RETIRED"
  [ "$status" -ne 0 ]
  run lacks "${s//"$WR_3452_RETIRED"/}" "$WR_3452_RETIRED"
  [ "$status" -eq 0 ]
}
