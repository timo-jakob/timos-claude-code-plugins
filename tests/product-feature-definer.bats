#!/usr/bin/env bats
#
# The feature-definer agent (#3600, task 3 of #3199): the per-turn engine of
# /product:define-feature. It is prose, so this suite pins the sentences that
# carry its behaviour: it is read-only, it asks about the six product topics and
# never how, it rewrites a criterion that names an implementation as behaviour
# (the Postgres example among them), it reasons from the registry's persona
# entries, and it says what it does with an input it cannot use. Its input and
# output examples are parsed, so their keys are checked, not just read.
#
# Anchored by content, never by line number (#1189).

bats_require_minimum_version 1.5.0

load assertions

setup() {
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  AGENT="$REPO_ROOT/product/agents/feature-definer.md"
  FLAT="$(tr -s '[:space:]' ' ' < "$AGENT")"
  FRONT="$(awk 'NR == 1 && $0 == "---" { inside = 1; next } inside && $0 == "---" { exit } inside { print }' "$AGENT")"
  IN_JSON="$BATS_TEST_TMPDIR/input.json"
  awk '/^## Input/ { sec = 1; next } sec && /^## / { exit } sec && /^```json$/ { inb = 1; next } inb && /^```$/ { exit } inb { print }' "$AGENT" > "$IN_JSON"
  OUT_JSON="$BATS_TEST_TMPDIR/output.json"
  awk '/^## Output/ { sec = 1; next } sec && /^## / { exit } sec && /^```json$/ { inb = 1; next } inb && /^```$/ { exit } inb { print }' "$AGENT" > "$OUT_JSON"
}

# --- frontmatter ------------------------------------------------------------

@test "frontmatter names the agent, pins fable and declares read-only tools" {
  run grep -c '^name: feature-definer$' <<<"$FRONT"
  [ "$output" = "1" ]
  run grep -c '^model: fable$' <<<"$FRONT"
  [ "$output" = "1" ]
  run grep -c '^tools: Read, Grep, Glob$' <<<"$FRONT"
  [ "$output" = "1" ]
}

@test "the agent writes nothing and returns one JSON object" {
  contains "$FLAT" 'You are **read-only to the world**. You never write a file, edit an issue or run a command; your tools are read-only.'
  contains "$FLAT" 'Emit **only** the JSON object — the skill parses it; trailing prose breaks it.'
}

# --- the six topics ---------------------------------------------------------

@test "the agent lists the six product topics and asks about nothing else" {
  contains "$FLAT" '## The six topics — and nothing else'
  contains "$FLAT" 'You ask about these six product topics only:'
  for t in '1. **who**' '2. **why**' '3. **the use case**' '4. **acceptance criteria**' \
    '5. **non-functional targets**' '6. **out of scope**'; do
    contains "$FLAT" "$t"
  done
}

@test "the agent forbids technical questions and cites pillar 2 by its published page" {
  contains "$FLAT" 'You never ask a technical question: no architecture, storage, framework, library, API, data model, file, module or rollout question, and no question about how a part is built or wired.'
  run grep -cE '^\[Never asks "how"\]\(https://timo-jakob\.github\.io/timos-claude-code-plugins/explanation/philosophy/#pillar-2\)$' "$AGENT"
  [ "$output" = "1" ]
}

@test "each question names one of the six topics" {
  contains "$FLAT" 'its `topic` (`who`, `why`, `use-case`, `acceptance-criteria`, `non-functional` or `out-of-scope`, and `information` only where a protection scheme is found)'
  run jq -r '.questions[].topic' "$OUT_JSON"
  [ "$status" -eq 0 ]
  [ "$output" = "non-functional" ]
}

# --- criteria are behaviour -------------------------------------------------

@test "a criterion that names an implementation is rewritten as behaviour" {
  contains "$FLAT" '**Criteria are behaviour.** An acceptance criterion states what a user can observe, never how it is built.'
  contains "$FLAT" 'you rewrite as the behaviour it is meant to secure, and say in `explanation` that you did.'
  contains "$FLAT" 'When you cannot tell which behaviour was meant, ask, offering your rewrite as the default.'
}

@test "the examples rewrite store bookings in Postgres as behaviour" {
  run grep -c '^  | Store bookings in Postgres. | A booking a member made is still there after the app restarts. |$' "$AGENT"
  [ "$output" = "1" ]
  run grep -c '^  | Add a `cancelled_at` column to the bookings table. |' "$AGENT"
  [ "$output" = "1" ]
}

@test "a criterion naming a surface by what the user sees is already behaviour" {
  contains "$FLAT" 'A criterion that names a surface by what the user sees ("the booking page shows …") is already behaviour.'
}

# --- personas, charter, targets, ids ----------------------------------------

@test "the agent reasons from the registry's persona entries and defines none" {
  contains "$FLAT" '**Reason from the registry'"'"'s personas.** Read each persona entry the Feature touches — its goals, failure costs, proficiency and context — and test the draft against it'
  contains "$FLAT" '`personas` and `use_case.actor` hold ids from the registry only; you never define a persona.'
  contains "$FLAT" 'the skill points the human at `/product:define-personas`.'
}

@test "the agent serves active charter entries and raises a non-goal conflict" {
  contains "$FLAT" '`problem.serves` holds ids of `active` values (`V-<n>`) or scope items (`S-<n>`) of the charter.'
  contains "$FLAT" 'When the Feature does what an `active` non-goal rules out, say so and ask the human which holds; never quietly keep both.'
}

@test "targets carry a measure, ids are stable and nothing is invented" {
  contains "$FLAT" '**Targets carry a measure.**'
  contains "$FLAT" 'One without them is a question, never a guess.'
  contains "$FLAT" 'An id already in `definition_so_far` is never renumbered or reused.'
  contains "$FLAT" '**Never invent.** A user, a number, a threshold or a reason the input does not give is a question, never a guess.'
}

@test "a reopened definition starts from the reason" {
  contains "$FLAT" '**On a reopened definition, start from the reason.** When `reason` is not `null`, your first turn names what it says is missing or contradictory and asks only what resolving it needs.'
}

@test "an input it cannot use keeps the turn not ready" {
  contains "$FLAT" '## When an input cannot be used'
  contains "$FLAT" 'When `charter` or `personas` is `null`, or holds no entries of the kind a field needs, you cannot fill that field.'
  contains "$FLAT" 'keep the turn not ready: put one question for it in `questions`, so the skill does not ask the human to approve a draft that cannot validate.'
}

# --- input and output -------------------------------------------------------

@test "the input example parses with the documented keys" {
  run jq -c 'keys' "$IN_JSON"
  [ "$status" -eq 0 ]
  [ "$output" = '["charter","conversation","definition_so_far","issue","latest_reply","mode","personas","previous_turn","protection","reason"]' ]
}

# --- kinds of information (#3274) ---------------------------------------------

@test "with no protection scheme the agent says nothing about kinds, as before" {
  run jq -c '.protection' "$IN_JSON"
  [ "$output" = "null" ]
  contains "$FLAT" '`protection` is `null` when the repo has no protection scheme.'
  contains "$FLAT" 'When `protection` is `null`, nothing in this section applies: say nothing about kinds of information and add no `protection` key under `extensions`, exactly as before. Omit the `protection` key and the `## Kinds of information` section even when `definition_so_far` carries them.'
}

@test "where a scheme is found the agent proposes the Feature's kinds, or an explicit none" {
  contains "$FLAT" '## Kinds of information — where a protection scheme is found'
  contains "$FLAT" 'Where one is found it is `{ "kinds": [{ "id", "name" }], "requirements": {…} }`'
  contains "$FLAT" '**Propose the Feature'"'"'s kinds.** From the issue, the use case and the criteria, propose which of `protection.kinds` the Feature touches, and put their ids in `draft_block.extensions.protection.kinds`, or the string `"none"` when it touches no kind of information.'
  contains "$FLAT" 'Use only ids that `protection.kinds` lists; never invent one.'
  contains "$FLAT" '**Saying nothing is not allowed.** Until the human has confirmed the kinds, or an explicit `"none"`, keep one question with topic `information` open'
  contains "$FLAT" '`draft_prose` gets a `## Kinds of information` section naming each kind by id and name, or saying the Feature touches none.'
}

@test "an unknown kind is named for the skill to stop on, and the rating stays the product's" {
  contains "$FLAT" '**A kind the assessment does not know.** When the Feature touches information none of `protection.kinds` covers, say so in `explanation`, naming that information: the skill stops'
  contains "$FLAT" 'Never fold it into a listed kind.'
  contains "$FLAT" 'You never ask about a level, a rating or a target, never rate the Feature on its own, and never copy `requirements` into the block: the skill writes it.'
}

@test "the output example has exactly the four keys, and its block no provenance and no gate" {
  run jq -c 'keys' "$OUT_JSON"
  [ "$status" -eq 0 ]
  [ "$output" = '["draft_block","draft_prose","explanation","questions"]' ]
  run jq -c '.draft_block | [has("provenance"), has("gate"), .schema]' "$OUT_JSON"
  [ "$output" = '[false,false,"feature-definition/v1"]' ]
  contains "$FLAT" '**No `provenance` and no `gate`**: the skill stamps provenance over the prose the human approves, and only the product gate'"'"'s stamp writes `gate`.'
}

@test "every remaining rule sentence of the agent is pinned (#2014 self-check)" {
  local n
  for n in \
    'A product owner wants one Feature defined: *who is it for, why does it exist, what scenario does it enable, how will we see that it works, what must it achieve beyond that, and what does it leave out?*' \
    'The `/product:define-feature` skill drives the loop and owns every write; you are a **per-turn pure function** it calls each round: it hands you the state, you hand back a structured turn, it relays your questions to the human and their reply back to you next round.' \
    'You never write a file, edit an issue or run a command; your tools are read-only.' \
    'Read that section; it is the shape your `draft_block` must take.' \
    '`mode` is `create` (no definition yet) or `update` (the definition exists and is reopened).' \
    '`issue` is the Feature'"'"'s issue: its number, title and body.' \
    '`charter` is the charter'"'"'s `charter/v1` block and `personas` the persona registry'"'"'s `personas/v1` block, both as the skill read them.' \
    '`definition_so_far` is the current `feature-definition/v1` block in `update` mode, and `null` in `create` mode.' \
    '`reason` is why the technical stage sent the Feature back, the text of its `needs-definition` comment, or `null`.' \
    '`conversation` is the dialogue so far, oldest first.' \
    'On the first turn it is empty and `latest_reply` is the empty string: that turn drafts from the issue and asks.' \
    '**Fold in `latest_reply`.**' \
    'When `reason` is not `null`, your first turn names what it says is missing or contradictory and asks only what resolving it needs.' \
    'Every id in `definition_so_far` keeps its meaning unless the human changes it.' \
    '**Say when the draft is ready**: `questions` is `[]` and both drafts are complete.' \
    'An acceptance criterion states what a user can observe, never how it is built.' \
    'Add a `cancelled_at` column to the bookings table.' \
    'Every `non_functional` entry has a `target` with a threshold, a `measure` a tester could reproduce (a percentile, a rate, a sample, a tool, a standard or a condition) and a `reason`.' \
    'A new criterion takes the next free `AC-<n>`, a new target the next free `NF-<n>`.' \
    '**Never invent.**' \
    'A user, a number, a threshold or a reason the input does not give is a question, never a guess.' \
    'The object has the keys `explanation`, `questions`, `draft_prose`, `draft_block`, and no others:' \
    '**`explanation`** — what the input says, what you drafted or changed this turn and why, every criterion you rewrote as behaviour, and any persona gap or charter conflict you found.' \
    '`[]` when nothing is left to ask.' \
    'Never re-ask what the reply or the input already answered.' \
    'Omit the sentinels and the `<details>` block: the skill writes those.' \
    '**`draft_block`** — the full `feature-definition/v1` block the prose implies, `issue` equal to the input'"'"'s issue number.' \
    '`null` until there is something to draft.'; do
    contains "$FLAT" "$n"
  done
}

@test "every kinds-of-information sentence of the agent is pinned (#2014 self-check)" {
  local n
  for n in \
    'Where a protection scheme is found you also propose the Feature'"'"'s kinds of information, as *Kinds of information* below says; that is a product question too, about what the Feature touches, never how it is protected.' \
    'When it is not `null`:' \
    'From the issue, the use case and the criteria, propose which of `protection.kinds` the Feature touches, and put their ids in `draft_block.extensions.protection.kinds`, or the string `"none"` when it touches no kind of information.' \
    'Name each proposed kind in `explanation` with what in the input it rests on.' \
    'Until the human has confirmed the kinds, or an explicit `"none"`, keep one question with topic `information` open, so the skill does not ask for approval of a draft without them.' \
    'When the Feature touches information none of `protection.kinds` covers, say so in `explanation`, naming that information: the skill stops, since the assessment must know a kind before a Feature may touch it.' \
    '`protection.requirements` is the product'"'"'s rating per class.'; do
    contains "$FLAT" "$n"
  done
}
