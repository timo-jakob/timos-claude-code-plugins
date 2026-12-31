#!/usr/bin/env bats
#
# The `protection-assessor` agent (#3272, task 3 of epic #3269): the per-turn
# engine of a protection-needs assessment. It is prose, so this suite pins the
# sentences that carry its behaviour — the read-only frontmatter, the
# one-JSON-object output and its eleven keys, the criteria-worded levels, the
# basis every proposal names, the four challenges, the unconfirmed list it never
# empties on its own and the change entry for every changed rating. The input
# and output examples are parsed, so their keys are checked as data, and the
# output's draft block is run through validate-protection-needs.zsh against the
# input's scheme. The reference product under tests/fixtures/protection-reference/
# is checked for the shape its by-hand behaviour test needs.
#
# Anchored by content, never by line number (#1189).

bats_require_minimum_version 1.5.0

load assertions

setup() {
  unset GIT_DIR GIT_WORK_TREE GIT_COMMON_DIR GIT_INDEX_FILE GITHUB_ACTIONS
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  AGENT="$REPO_ROOT/product/agents/protection-assessor.md"
  REF="$REPO_ROOT/tests/fixtures/protection-reference"
  # the whole file with every whitespace run collapsed to one space, so a pin
  # survives re-wrapping
  FLAT="$(tr -s '[:space:]' ' ' < "$AGENT")"
  # the frontmatter alone: the lines between the first two `---`
  FRONT="$(awk 'NR == 1 && $0 == "---" { inside = 1; next } inside && $0 == "---" { exit } inside { print }' "$AGENT")"
  # the first fenced json block under `## Output`, the agent's output example
  OUT_JSON="$BATS_TEST_TMPDIR/output-example.json"
  awk '/^## Output/ { sec = 1; next } sec && /^## / { exit } sec && /^```json$/ { inb = 1; next } inb && /^```$/ { exit } inb { print }' "$AGENT" > "$OUT_JSON"
  # the first fenced json block under `## Input`, the skill's input example
  IN_JSON="$BATS_TEST_TMPDIR/input-example.json"
  awk '/^## Input/ { sec = 1; next } sec && /^## / { exit } sec && /^```json$/ { inb = 1; next } inb && /^```$/ { exit } inb { print }' "$AGENT" > "$IN_JSON"
}

# --- frontmatter ------------------------------------------------------------

@test "frontmatter names the agent protection-assessor and declares a model" {
  run grep -c '^name: protection-assessor$' <<<"$FRONT"
  [ "$output" = "1" ]
  run grep -cE '^model: [a-z]+$' <<<"$FRONT"
  [ "$output" = "1" ]
}

@test "frontmatter grants Read, Grep, Glob and Bash, and no write tool" {
  run grep -c '^tools: Read, Grep, Glob, Bash$' <<<"$FRONT"
  [ "$output" = "1" ]
  run grep -cE '^tools:.*(Edit|Write|NotebookEdit|Agent)' <<<"$FRONT"
  [ "$output" = "0" ]
}

@test "the description says it returns a JSON object only and writes nothing" {
  run grep -E '^description: ' <<<"$FRONT"
  [ "$status" -eq 0 ]
  contains "$output" "Returns a JSON object only; it performs NO file or GitHub writes"
  contains "$output" "It never decides a level."
}

@test "the agent file passes the plugin file contract's frontmatter check" {
  run grep -c '^---$' "$AGENT"
  [ "$output" -ge 2 ]
  run awk 'NR == 1' "$AGENT"
  [ "$output" = "---" ]
  run grep -cE '^description: .{40,}' <<<"$FRONT"
  [ "$output" = "1" ]
}

# --- the authority model ----------------------------------------------------

@test "the agent writes nothing and returns one JSON object" {
  contains "$FLAT" "You never write a file, edit the assessment or touch GitHub."
  contains "$FLAT" "returns a JSON object only — one object, and nothing else."
  contains "$FLAT" "Emit exactly one fenced \`json\` block and no other prose."
}

@test "the agent hard-codes no class, no level name and no level count" {
  contains "$FLAT" "You hard-code no class, no level name and no level count: every class id, level id and level name you write is one the scheme declares"
}

# --- input ------------------------------------------------------------------

@test "the input example parses and carries the eight input keys" {
  run jq -c 'keys' "$IN_JSON"
  [ "$status" -eq 0 ]
  [ "$output" = '["assessment_so_far","conversation","evidence_dirs","latest_reply","mode","previous_turn","scheme","today"]' ]
  run jq -c '.scheme | keys' "$IN_JSON"
  [ "$output" = '["content","origin","path","version"]' ]
  run jq -r '.scheme.content.schema' "$IN_JSON"
  [ "$output" = "protection-scheme/v1" ]
}

@test "mode is create with no assessment and update with one" {
  contains "$FLAT" '`mode` is `create` (no assessment yet) or `update` (the assessment exists).'
  contains "$FLAT" '`assessment_so_far` is the current `protection-needs/v1` block in `update` mode, and `null` in `create` mode.'
}

@test "the input example's scheme is a valid protection-scheme/v1 file" {
  local y="$BATS_TEST_TMPDIR/scheme.yaml"
  jq '.scheme.content' "$IN_JSON" | yq -P > "$y"
  run zsh "$REPO_ROOT/product/scripts/validate-protection-scheme.zsh" "$y"
  [ "$status" -eq 0 ]
  [ "$output" = "protection-scheme: valid" ]
}

# --- output -----------------------------------------------------------------

@test "the output example parses and carries exactly the eleven output keys" {
  run jq -c 'keys' "$OUT_JSON"
  [ "$status" -eq 0 ]
  [ "$output" = '["challenges","change_entries","components","contributions","draft_block","draft_prose","kinds","questions","rating","targets","unconfirmed"]' ]
}

@test "the output key list is stated in prose, in the order the plan names them" {
  contains "$FLAT" 'the keys `kinds`, `components`, `challenges`, `questions`, `rating`, `contributions`, `targets`, `change_entries`, `unconfirmed`, `draft_prose`, `draft_block`, and no others'
}

@test "every proposed kind, component, rating class and contribution carries a basis" {
  run jq -r '[.kinds[], .components[], .rating[], .contributions[]] | map(select((.basis | type) != "array" or (.basis | length) == 0)) | length' "$OUT_JSON"
  [ "$output" = "0" ]
  contains "$FLAT" '**Every proposal names what it rests on.** Each proposed kind, component, rating and contribution carries a `basis`'
  contains "$FLAT" 'A proposal with nothing to rest on is not made: ask instead.'
}

@test "a challenge carries type, about, text and basis, and its type is one of the four" {
  run jq -c '.challenges[0] | keys' "$OUT_JSON"
  [ "$output" = '["about","basis","text","type"]' ]
  run jq -r '[.challenges[].type | select(IN("unnamed-kind", "personal-data-lowest", "aggregation-unargued", "nobody-breaks") | not)] | length' "$OUT_JSON"
  [ "$output" = "0" ]
}

@test "an unconfirmed item is item, ref and class, item one of the three" {
  run jq -c '.unconfirmed[0] | keys' "$OUT_JSON"
  [ "$output" = '["class","item","ref"]' ]
  run jq -r '[.unconfirmed[].item | select(IN("kind-level", "rating", "contribution") | not)] | length' "$OUT_JSON"
  [ "$output" = "0" ]
  contains "$FLAT" '`item` is `kind-level` (`ref` the kind id), `rating` (`ref` `null`) or `contribution` (`ref` the component id).'
}

@test "a question carries id, text and why" {
  run jq -c '.questions[0] | keys' "$OUT_JSON"
  [ "$output" = '["id","text","why"]' ]
}

@test "the output example confirms only what the latest reply named" {
  # the reply confirms K-1 secrecy alone, so it is the one kind level not listed
  run jq -r '[.kinds[] | .id as $k | .classes | keys[] | {ref: $k, class: .}] - [.unconfirmed[] | select(.item == "kind-level") | {ref, class}] | map("\(.ref) \(.class)") | join(",")' "$OUT_JSON"
  [ "$output" = "K-1 secrecy" ]
  run jq -r '.latest_reply' "$IN_JSON"
  contains "$output" "Serious for secrecy"
  run jq -r '[.unconfirmed[] | select(.item == "rating") | .class] | sort | join(",")' "$OUT_JSON"
  [ "$output" = "secrecy,uptime" ]
}

@test "every class and level id in the output example is the input scheme's" {
  run jq -r --slurpfile in "$IN_JSON" '($in[0].scheme.content | [.classes[].id]) as $c | ($in[0].scheme.content | [.levels[].id]) as $l | [(.kinds[].classes | to_entries[] | select((.key | IN($c[]) | not) or (.value.level | IN($l[]) | not))), (.rating | to_entries[] | select((.key | IN($c[]) | not) or (.value.level | IN($l[]) | not)))] | length' "$OUT_JSON"
  [ "$output" = "0" ]
}

@test "draft_block carries no provenance and no basis" {
  run jq -r '.draft_block | has("provenance")' "$OUT_JSON"
  [ "$output" = "false" ]
  run jq -r '[.draft_block | .. | objects | select(has("basis"))] | length' "$OUT_JSON"
  [ "$output" = "0" ]
  contains "$FLAT" '**No `provenance` field**: the skill stamps `generated_by` and `generated_at` and computes `prose_sha256` over the prose the human approves.'
}

@test "the output example's draft_block, once its open why is answered, is a valid assessment" {
  local t="$BATS_TEST_TMPDIR/repo" prose="$BATS_TEST_TMPDIR/prose.md" block="$BATS_TEST_TMPDIR/block.json" h
  mkdir -p "$t/docs/product"
  jq '.scheme.content' "$IN_JSON" | yq -P > "$t/docs/product/protection-scheme.yaml"
  printf '%s\n\n%s\n\n' '## Summary' 'Tablebook.' '## Scope' 'Tablebook.' '## Kinds of information' 'K-1, K-2.' \
    "## The product's rating" 'Highest.' '## Components' 'booking-api.' '## Decided targets' 'None.' \
    '## Changes' 'PC-2026-11-1.' > "$prose"
  h="$(zsh "$REPO_ROOT/product/scripts/prose-hash.zsh" --file "$prose")"
  local stamp='{generated_by: "protection-assessor via a test", generated_at: "2026-11-20T10:00:00Z", prose_sha256: $h}'
  jq --arg h "$h" ".draft_block | .scheme.version = null | .changes[0].why = \"Tablebook goes live.\" | {schema} + {provenance: $stamp} + ." "$OUT_JSON" > "$block"
  {
    printf '# Tablebook protection needs\n\n<!-- protection-needs:prose:start -->\n'
    cat "$prose"
    printf '<!-- protection-needs:prose:end -->\n\n<details>\n<summary>protection-needs/v1 (generated)</summary>\n\n```json\n'
    cat "$block"
    printf '```\n\n</details>\n'
  } > "$t/docs/product/protection-needs.md"
  cd "$t"
  run --separate-stderr zsh "$REPO_ROOT/product/scripts/validate-protection-needs.zsh" docs/product/protection-needs.md
  [ "$stderr" = "" ]
  [ "$status" -eq 0 ]
  [ "$output" = "protection-needs: valid" ]
}

@test "draft_prose takes the contract's seven sections in order and omits the sentinels" {
  contains "$FLAT" 'its sections in the contract'"'"'s order: Summary, Scope, Kinds of information, The product'"'"'s rating, Components, Decided targets, Changes. Omit the sentinels and the `<details>` block: the skill renders those.'
}

# --- the rules --------------------------------------------------------------

@test "levels and scenarios are worded from the scheme's own criteria" {
  contains "$FLAT" "**Levels and scenarios are worded from the scheme's own criteria.**"
  contains "$FLAT" "its scenario says, in one sentence, what would happen to that kind in the terms of that level's \`criteria\`. You never describe a level in words of your own, from another scale or by a number."
}

@test "an item leaves unconfirmed only on the human's reply, never on the agent's own judgement" {
  contains "$FLAT" '`unconfirmed` lists every kind-and-class level, every class of the rating and every component-and-class contribution the human has not yet confirmed in this session.'
  contains "$FLAT" "An item leaves \`unconfirmed\` only when the human's reply confirms that exact value: a reply that names it, accepts it or accepts a list that shows it."
  contains "$FLAT" 'You never move an item out of `unconfirmed` on your own judgement, however strong the evidence, and you never treat your own proposal as confirmed.'
  contains "$FLAT" 'A value you change after it was confirmed goes back into `unconfirmed`.'
}

@test "a stale scheme version puts every rating class back into unconfirmed" {
  contains "$FLAT" 'In `update` mode a value that stands unchanged in `assessment_so_far` starts confirmed, unless `scheme.version` differs from the version the assessment recorded: then every class of the rating starts unconfirmed'
}

@test "the draft is ready only when nothing is unconfirmed, challenged or asked" {
  contains "$FLAT" '**The draft is ready for approval only when `unconfirmed`, `challenges` and `questions` are all `[]`.** Until then the draft holds proposals, and the skill writes nothing.'
}

@test "in update mode every changed rating and every retirement comes with a change entry" {
  contains "$FLAT" 'In `update` mode every rating you change comes with a change entry, and so does every kind or component you retire, named in its `affects`.'
  contains "$FLAT" 'So does a re-confirmation under a `scheme.version` that differs from the version the assessment recorded, even when no rating changes.'
}

@test "it never invents a date or a reason" {
  contains "$FLAT" 'You never invent a date or a reason: a change'"'"'s `why` comes from the evidence or the human'"'"'s own words, and when neither gives it, it is `null` and you ask.'
  run jq -r '.change_entries[0].why' "$OUT_JSON"
  [ "$output" = "null" ]
}

@test "targets are the owner's, never proposed by the agent" {
  contains "$FLAT" 'A target enters `targets` only when the human or the evidence states it, with `decided_in` naming where; you never propose a target value of your own.'
}

@test "ids already in the assessment never change, and nothing is deleted" {
  contains "$FLAT" 'An id already in `assessment_so_far` never changes: never reused or renumbered'
  contains "$FLAT" 'A kind or component is never deleted: one that leaves becomes `retired`.'
}

@test "a proposal that never entered the assessment is dropped, and only an entry in it is retired (#3578)" {
  contains "$FLAT" 'A kind is retired only when the product no longer holds it anywhere, archives and backups included.'
  contains "$FLAT" 'Retiring applies only to a kind or component that stands in `assessment_so_far`.'
  contains "$FLAT" 'One that is not there, whether a proposal the human rejects or one accepted earlier this session and then withdrawn, is dropped from the draft, because it never entered the assessment: it is not retired and takes no change entry.'
}

@test "it asks nothing about tooling, layout or file placement, citing pillar 2 by its published page" {
  contains "$FLAT" "You ask nothing about tooling, layout or file placement."
  run grep -cE '^ *\[Never asks "how"\]\(https://timo-jakob\.github\.io/timos-claude-code-plugins/explanation/philosophy/#pillar-2\)\.?$' "$AGENT"
  [ "$output" = "1" ]
  run grep -c 'philosophy\.md' "$AGENT"
  [ "$output" = "0" ]
}

# --- the challenges ---------------------------------------------------------

@test "it challenges the human's assessment, not only its own proposals" {
  contains "$FLAT" "A value the human confirmed before its challenge was put is challenged all the same: you challenge the human's assessment, not only your own proposals."
  contains "$FLAT" "A challenge puts the matter to the human; it never settles it."
}

@test "a challenge's exit is defined once: answered, it leaves and stays out unless its value changes" {
  contains "$FLAT" "A challenge is **answered** when the human's reply changes the value it concerns or says why that value stands."
  contains "$FLAT" "An open challenge stays in \`challenges\`. An answered one leaves \`challenges\` and is not raised again this session unless that value changes afterwards; \`conversation\` is where you read that it was answered."
  contains "$FLAT" "names when its condition holds, and keep it open until it is answered, as *The challenges* defines."
  lacks "$FLAT" "whenever its condition holds"
  lacks "$FLAT" "until the reply settles it"
  lacks "$FLAT" "stays in \`challenges\` until the human's reply answers it"
  lacks "$FLAT" "when none holds"
}

@test "it challenges a kind the evidence shows but nobody named" {
  contains "$FLAT" '**`unnamed-kind`** — a kind the evidence shows but nobody named'
}

@test "it challenges personal data at the lowest level" {
  contains "$FLAT" "**\`personal-data-lowest\`** — a kind holding personal data rated at the scheme's lowest level in a class whose \`guide\` is \`none\`, whoever rated it, the human included."
}

@test "it challenges many tenants' or users' records in one store with no aggregation argument" {
  contains "$FLAT" "**\`aggregation-unargued\`** — many tenants' or many users' records in one store with no aggregation argument: a store the evidence shows holding every tenant's or user's records together, while a class's rating says nothing about it in its \`justification\`. You raise it for each such class whose \`guide\` is \`none\`, \`about\` that class, and ask whether one breach of that store is worse than the highest kind level says, so the rating is \`raised\` with that argument, or why it is not."
  contains "$FLAT" "A class already rated at the scheme's top level cannot be raised and raises no such challenge."
}

@test "it challenges a class no component breaks" {
  contains "$FLAT" "**\`nobody-breaks\`** — a class the draft rates above the scheme's lowest level that no active component \`breaks\`."
}

@test "the output example raises the unnamed-kind and aggregation challenges its evidence provokes" {
  run jq -r '[.challenges[].type] | sort | join(",")' "$OUT_JSON"
  [ "$output" = "aggregation-unargued,unnamed-kind" ]
}

# --- the reference product --------------------------------------------------

@test "the reference product holds a data model, an API spec, personas, a charter and a scheme" {
  [ -f "$REF/db/schema.sql" ]
  [ -f "$REF/api/openapi.yaml" ]
  [ -f "$REF/docs/personas.md" ]
  [ -f "$REF/docs/product/charter.md" ]
  run zsh "$REPO_ROOT/product/scripts/validate-protection-scheme.zsh" "$REF/docs/product/protection-scheme.yaml"
  [ "$status" -eq 0 ]
}

@test "the reference product is multi-tenant: every data table is keyed by practice_id" {
  run awk '/^CREATE TABLE/ { t = $3 } /^ *practice_id / { k[t] = 1 } END { for (x in k) n++; print n }' "$REF/db/schema.sql"
  [ "$output" = "6" ]
  run grep -c '^CREATE TABLE' "$REF/db/schema.sql"
  [ "$output" = "7" ]
}

@test "the reference product's charter is a valid charter/v1 document" {
  local t="$BATS_TEST_TMPDIR/ref"
  cp -R "$REF" "$t"
  git -C "$t" init -q
  cd "$t"
  run zsh "$REPO_ROOT/product/scripts/validate-charter.zsh" docs/product/charter.md
  [ "$status" -eq 0 ]
  [ "$output" = "charter: valid" ]
}

@test "TASK.md holds the task and the expectation for /development-claude-plugin:test" {
  run grep -c '^## Task$' "$REF/TASK.md"
  [ "$output" = "1" ]
  run grep -c '^## Expectation$' "$REF/TASK.md"
  [ "$output" = "1" ]
  local task
  task="$(tr -s '[:space:]' ' ' < "$REF/TASK.md")"
  contains "$task" "/development-claude-plugin:test"
  contains "$task" 'write the turn'"'"'s `draft_block` to `docs/product/protection-needs.json` only if its `unconfirmed` is `[]`'
  contains "$task" 'Some turn holds an `aggregation-unargued` challenge about the one database every practice shares'
  contains "$task" '`docs/product/protection-needs.json` was not written'
  contains "$task" '(5) In turn 3, every class of `rating` and every contribution is in `unconfirmed`, and every kind level not in `unconfirmed` is one of the nine the turn 2 and turn 3 replies give, at the level the reply gives.'
  contains "$task" 'None of those nine is in turn 3'"'"'s `unconfirmed`, and none of the kind levels the turn 2 reply gives is in turn 2'"'"'s.'
}

@test "the how-to records the behaviour test as a by-hand pre-release check with its verdict" {
  local howto
  howto="$(tr -s '[:space:]' ' ' < "$REPO_ROOT/docs/how-to/test-the-protection-assessor.md")"
  contains "$howto" "It is a **by-hand check before a \`product\` release**, not part of the per-PR suite"
  contains "$howto" "## The recorded verdict"
  contains "$howto" "tests/fixtures/protection-reference/"
  contains "$howto" 'rm "$T/TASK.md"'
}

# --- the rest of the turn contract -------------------------------------------

@test "the input keys say what the skill hands over each turn" {
  contains "$FLAT" '`today` is the session'"'"'s calendar date, as the skill read it.'
  contains "$FLAT" '`scheme` is the scheme the skill found: the relative `path` it looked up, the lookup'"'"'s `origin`, its `version` (the commit that last changed it, or `null`) and its parsed `content`, already valid.'
  contains "$FLAT" '`evidence_dirs` are the directories you read as evidence, absolute paths, the repository holding the product'"'"'s documents first.'
  contains "$FLAT" '`conversation` is the dialogue so far, oldest first. On the first turn it is empty and `latest_reply` is the empty string: that turn mines the evidence, proposes, and asks.'
  contains "$FLAT" 'Read those sections; they are the shape your `draft_prose` and `draft_block` must take.'
}

@test "a reply is folded in, and a level is the one whose criteria the loss matches" {
  contains "$FLAT" '**Fold in `latest_reply`.** Accept, revise or drop proposals as the human said, move what the reply confirms out of `unconfirmed` (*Confirmation* below), and carry the rest as `previous_turn` left it.'
  contains "$FLAT" 'A level you propose for a kind in a class is the scheme level whose `criteria` that kind'"'"'s loss matches'
  contains "$FLAT" 'You never describe a level in words of your own, from another scale or by a number.'
}

@test "the change this session records is dated today, an earlier one from its evidence, and ids take their shapes" {
  contains "$FLAT" 'In `create` mode the first assessment is one change entry.'
  contains "$FLAT" 'The change this session records is dated `today`; a change that happened earlier takes its date from its evidence, and is `null` with a question when the evidence gives none.'
  contains "$FLAT" 'A new kind takes the next free `K-<n>`, a new component a lower-case slug of its name, and a change `PC-<yyyy>-<mm>-<n>` from its date'"'"'s year and month.'
  run jq -r '.change_entries[0].date' "$OUT_JSON"
  [ "$output" = "2026-11-20" ]
  run jq -r '.today' "$IN_JSON"
  [ "$output" = "2026-11-20" ]
}

@test "a duration class raises no personal-data-lowest challenge" {
  contains "$FLAT" 'You ask whether the lowest level'"'"'s `criteria` really describe what would happen to that person'"'"'s data.'
  contains "$FLAT" 'A class whose `guide` is `duration` measures how long the product can do without the information, not what its loss does to the person, so it raises no such challenge.'
}

@test "each output key's payload rule is stated" {
  contains "$FLAT" '**`kinds`** — every kind, proposed or carried: the `protection-needs/v1` kind (`id`, `name`, `status`, `classes`: class id → `{ level, scenario }`) plus its `basis`. `[]` when there is none yet.'
  contains "$FLAT" '**`components`** — every component: `id`, `name`, `status` and `basis`.'
  contains "$FLAT" '**`challenges`** — the challenges still open, each with `type` (`unnamed-kind`, `personal-data-lowest`, `aggregation-unargued` or `nobody-breaks`), `about` (the kind or component id, or the class id, it concerns), `text` (the challenge as the human reads it) and `basis`. `[]` when none is open.'
  contains "$FLAT" '**`questions`** — the questions still genuinely open, each with an `id`, its `text` and `why` the evidence cannot answer it. `[]` when nothing is left to ask.'
  contains "$FLAT" '**`targets`** — the owner'"'"'s decided targets, each `class`, `value` (a duration) and `decided_in`. `[]` when none was stated.'
  contains "$FLAT" '**`change_entries`** — the change entries this session adds, in the contract'"'"'s `changes` shape, newest first.'
  contains "$FLAT" '`[]` only when the human has confirmed every one.'
  contains "$FLAT" '`null` on an early turn when you cannot yet draft.'
  contains "$FLAT" '**`draft_block`** — the full `protection-needs/v1` block the prose implies, with `scheme` copied from the input'"'"'s `path`, `origin` and `version`, and `changes` holding `assessment_so_far`'"'"'s log with `change_entries` before it.'
  contains "$FLAT" 'No `basis` either: it is not a contract field. `null` until there is something to draft.'
}
