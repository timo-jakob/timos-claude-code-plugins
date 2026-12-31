#!/usr/bin/env bats
#
# /product:assess-protection-needs (#3273, task 4 of #3269): the attended
# conductor that finds the scheme and the assessment, loops the
# protection-assessor agent, writes the approved assessment, then validates and
# renders it. It is prose, so this suite pins the sentences that carry its
# behaviour — the step order, each lookup outcome and clean stop, each script it
# calls, the unconfirmed rule, the public-repository confirmation and its
# "cannot read" branch, the stale assessment's re-confirmation and change entry,
# the write and its provenance, validate-then-render, and that it never commits.
# The input example is parsed and its keys checked against the agent's own
# input example, so the skill and the agent cannot drift apart.
#
# Anchored by content, never by line number (#1189).

bats_require_minimum_version 1.5.0

load assertions

setup() {
  unset GIT_DIR GIT_WORK_TREE GIT_COMMON_DIR GIT_INDEX_FILE GITHUB_ACTIONS
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  SKILL="$REPO_ROOT/product/skills/assess-protection-needs/SKILL.md"
  AGENT="$REPO_ROOT/product/agents/protection-assessor.md"
  # the whole file with every whitespace run collapsed to one space, so a pin
  # survives re-wrapping
  FLAT="$(tr -s '[:space:]' ' ' < "$SKILL")"
  ARCH_FLAT="$(tr -s '[:space:]' ' ' < "$REPO_ROOT/ARCHITECTURE.md")"
  # the frontmatter alone: the lines between the first two `---`
  FRONT="$(awk 'NR == 1 && $0 == "---" { inside = 1; next } inside && $0 == "---" { exit } inside { print }' "$SKILL")"
  # the first fenced json block under `## Step 1`, the agent input the skill builds
  IN_JSON="$BATS_TEST_TMPDIR/skill-input.json"
  awk '/^## Step 1/ { sec = 1; next } sec && /^## / { exit } sec && /^```json$/ { inb = 1; next } inb && /^```$/ { exit } inb { print }' "$SKILL" > "$IN_JSON"
  # the agent's own input example, the contract the skill must feed
  AGENT_IN_JSON="$BATS_TEST_TMPDIR/agent-input.json"
  awk '/^## Input/ { sec = 1; next } sec && /^## / { exit } sec && /^```json$/ { inb = 1; next } inb && /^```$/ { exit } inb { print }' "$AGENT" > "$AGENT_IN_JSON"
}

# --- frontmatter ------------------------------------------------------------

@test "frontmatter names the skill assess-protection-needs and describes the protection-needs/v1 write" {
  run grep -c '^name: assess-protection-needs$' <<<"$FRONT"
  [ "$output" = "1" ]
  FRONT_FLAT="$(tr -s '[:space:]' ' ' <<<"$FRONT")"
  contains "$FRONT_FLAT" "docs/product/protection-needs.md"
  contains "$FRONT_FLAT" "protection-assessor"
  contains "$FRONT_FLAT" "It does not commit or push."
}

@test "the command is listed in the generated commands reference" {
  run grep -c '^| `/product:assess-protection-needs` |' "$REPO_ROOT/docs/reference/commands.md"
  [ "$output" = "1" ]
}

# --- the step order ---------------------------------------------------------

@test "the steps come in order: assessment lookup, scheme, update checks, evidence, loop, write, validate and render, report" {
  run grep -E '^## ' "$SKILL"
  [ "$status" -eq 0 ]
  expected="$(printf '%s\n' \
    '## Step 0 — find the assessment and set the mode' \
    '## Step 0a — find and check the scheme' \
    '## Step 0b — open an existing assessment (update mode)' \
    '## Step 0c — gather the evidence' \
    '## Step 1 — the assessment loop (human present)' \
    '## Step 2 — write the approved assessment (working tree)' \
    '## Step 3 — validate, then render' \
    '## Step 4 — the closing report' \
    '## Guardrails')"
  [ "$output" = "$expected" ]
}

# --- where it runs, and the evidence ----------------------------------------

@test "it runs in the repository that holds the product's documents and accepts further evidence directories" {
  contains "$FLAT" 'optional `--evidence <dir>` flags, repeatable — further directories the agent reads as evidence'
  contains "$FLAT" 'Run the skill in the repository that holds the product'"'"'s documents: the repo itself for a single-repo product, the shared docs repository for a multi-repo one.'
  contains "$FLAT" 'The evidence directories are the target repo root first, then each `--evidence` directory in the order given, each as an absolute path.'
  contains "$FLAT" 'A `--evidence` path that is not a readable directory **stops the skill before the interview**, naming it'
  contains "$FLAT" 'the assessment does not depend on them, so a missing one stops nothing.'
}

# --- Step 0: the three lookup outcomes --------------------------------------

@test "the mode comes from the product-document lookup on docs/product/protection-needs.md" {
  contains "$FLAT" '"<skill-base-dir>/../../scripts/resolve-product-doc.zsh" --repo <target repo root> docs/product/protection-needs.md'
  contains "$FLAT" 'The **mode is inferred** through the product-document lookup (Step 0); you never ask for it.'
}

@test "lookup origin own opens update mode" {
  contains "$FLAT" '**exit 0, origin `own`** → **update**.'
}

@test "lookup exit 3 opens create mode" {
  contains "$FLAT" '**exit 3** (not found anywhere) → **create**. The assessment so far is `null`.'
}

@test "a linked assessment says where it lives and to run the skill there, and stops without writing" {
  contains "$FLAT" '**exit 0, origin `linked:<submodule path>`** → the product'"'"'s assessment lives in a linked repository. **Stop without writing anything.**'
  contains "$FLAT" 'and that `/product:assess-protection-needs` is run in that repository to change it.'
  contains "$FLAT" 'A product has one assessment; never create a second one here.'
}

@test "an assessment lookup exit 4 stops: a linked repository is not initialised" {
  contains "$FLAT" '**exit 4** (a declared submodule is not initialised, and it could hold the assessment) → **stop without writing anything**: a linked repository is not initialised. Relay the lookup'"'"'s stderr, which names the submodule and its `git submodule update --init` line'
}

@test "assessment lookup exits 5, 1 and 2 stop without writing" {
  contains "$FLAT" 'submodule'"'"'s mount, and no submodule holds it at that path) → **stop without writing anything**.'
  contains "$FLAT" '**exit 1 or 2** → **stop without writing anything** and report the stderr.'
}

# --- Step 0a: the scheme's clean stops --------------------------------------

@test "the scheme is found with the same lookup" {
  contains "$FLAT" '"<skill-base-dir>/../../scripts/resolve-product-doc.zsh" --repo <target repo root> docs/product/protection-scheme.yaml'
  contains "$FLAT" 'A scheme in a linked repository is an ordinary answer'
  contains "$FLAT" '**exit 0** (origin `own` or `linked:<submodule path>`) → check it, below.'
}

@test "no scheme found is a clean stop naming the reason" {
  contains "$FLAT" '**exit 3** → **stop without writing anything**: no scheme found.'
}

@test "a scheme behind an uninitialised linked repository is a clean stop, never no scheme" {
  contains "$FLAT" '**exit 4** → **stop without writing anything**: a linked repository is not initialised, so the scheme cannot be looked up.'
  contains "$FLAT" 'An uninitialised submodule is never read as "no scheme".'
}

@test "an invalid scheme is a clean stop relaying the validator's lines" {
  contains "$FLAT" '"<skill-base-dir>/../../scripts/validate-protection-scheme.zsh" <scheme path>'
  contains "$FLAT" '**exit 1** → **stop without writing anything**: the scheme is invalid. Relay every `protection-scheme: <rule>: <detail>` line verbatim.'
  contains "$FLAT" '**exit 2** → **stop without writing anything** and relay the stderr; the check could not complete, which is not a verdict.'
}

@test "the scheme lookup's other exits stop without writing" {
  contains "$FLAT" '**exit 5, 1 or 2** → **stop without writing anything** and relay the stderr.'
}

@test "the scheme version is the commit that last changed the scheme file" {
  contains "$FLAT" '`git -C <the scheme file'"'"'s directory> rev-list -1 HEAD -- <the scheme file'"'"'s name>` — or `null` when no commit has it.'
  contains "$FLAT" '(`yq -o=json '"'"'.'"'"' <scheme path>`)'
}

# --- Step 0b: a stale assessment --------------------------------------------

@test "a stale assessment opens in update mode for re-confirmation and records a change entry" {
  contains "$FLAT" '"<skill-base-dir>/../../scripts/validate-protection-needs.zsh" --scheme <scheme path> <assessment path>'
  contains "$FLAT" '**exit 6** → **a stale assessment opens in update mode for re-confirmation.**'
  contains "$FLAT" 'The agent starts every class of the rating unconfirmed and proposes the change entry that records the re-confirmation and the scheme'"'"'s current version'
  contains "$FLAT" 'the session cannot end before the human has re-confirmed the rating and that entry is in the draft.'
}

@test "the re-confirmation the skill promises is the agent's own rule" {
  AGENT_FLAT="$(tr -s '[:space:]' ' ' < "$AGENT")"
  contains "$AGENT_FLAT" 'then every class of the rating starts unconfirmed, since the meaning of a level may have changed.'
  contains "$AGENT_FLAT" 'So does a re-confirmation under a `scheme.version` that differs from the version the assessment recorded, even when no rating changes.'
}

@test "an existing assessment that is invalid continues with the violations sent to the agent" {
  contains "$FLAT" '**exit 1** → relay every `protection-needs: <rule>: <detail>` line and add them to the first turn'"'"'s `latest_reply`, so the agent repairs them in the draft. The session continues.'
  contains "$FLAT" '**exit 2, 3 or 4** → **stop without writing anything** and relay the stderr.'
}

@test "a prose edited by hand is reported and the prose goes to the agent" {
  contains "$FLAT" 'tell the human the machine block is stale (the prose was edited after it was generated)'
  contains "$FLAT" '"The block is stale: the current prose in the evidence wins wherever the two differ"'
  contains "$FLAT" 'A missing sentinel pair or an unparseable block **stops the skill without writing anything**'
}

# --- Step 1: the loop and the unconfirmed rule ------------------------------

@test "each round calls the protection-assessor agent" {
  contains "$FLAT" '`subagent_type: product:protection-assessor`'
}

@test "the input the skill builds carries exactly the agent's input keys" {
  run jq -c 'keys' "$IN_JSON"
  [ "$status" -eq 0 ]
  skill_keys="$output"
  run jq -c 'keys' "$AGENT_IN_JSON"
  [ "$status" -eq 0 ]
  [ "$skill_keys" = "$output" ]
  [ "$skill_keys" = '["assessment_so_far","conversation","evidence_dirs","latest_reply","mode","previous_turn","scheme","today"]' ]
}

@test "the scheme object the skill builds carries exactly the agent's scheme keys" {
  run jq -c '.scheme | keys' "$IN_JSON"
  [ "$status" -eq 0 ]
  skill_keys="$output"
  run jq -c '.scheme | keys' "$AGENT_IN_JSON"
  [ "$status" -eq 0 ]
  [ "$skill_keys" = "$output" ]
}

@test "the skill refuses to write while the agent's unconfirmed is non-empty" {
  contains "$FLAT" '**Nothing is written while anything is unconfirmed.** The skill refuses to write while the agent'"'"'s `unconfirmed` is non-empty'
  contains "$FLAT" 'When the human asks for the file before then, refuse, list what is still open, and go on with the loop.'
  contains "$FLAT" 'you never move an item out of `unconfirmed` yourself.'
}

@test "the loop stops on approval only once everything is confirmed, and nothing is written before it" {
  contains "$FLAT" '**Stop looping on approval.** When `unconfirmed`, `challenges` and `questions` are all `[]`'
  contains "$FLAT" 'get the human'"'"'s **explicit approval of the exact assessment**'
  contains "$FLAT" 'Nothing is written before they approve.'
}

@test "the skill relays the agent's questions and never adds its own" {
  contains "$FLAT" '**Relay the agent'"'"'s questions; never add questions of your own.**'
}

@test "the skill cites pillar 2 by its published page and never by a relative path" {
  run grep -cE '^\[Never asks "how"\]\(https://timo-jakob\.github\.io/timos-claude-code-plugins/explanation/philosophy/#pillar-2\)$' "$SKILL"
  [ "$output" = "1" ]
  run grep -c 'philosophy\.md' "$SKILL"
  [ "$output" = "0" ]
}

# --- Step 2: the public-repository confirmation -----------------------------

@test "before writing into a public repository it says an assessment holds damage scenarios and asks for explicit confirmation" {
  contains "$FLAT" '`gh repo view --json visibility -q .visibility`'
  contains "$FLAT" '**`PUBLIC`** → tell the human that this repository is public, that an assessment contains damage scenarios anyone could then read'
  contains "$FLAT" 'Ask for **explicit confirmation** to write here. Anything but an explicit yes stops the skill without writing anything'
}

@test "when visibility cannot be read it asks instead of assuming" {
  contains "$FLAT" '**Visibility cannot be read** — `gh` is missing or fails, the repository has no GitHub remote, or the answer is none of the three — → **ask instead of assuming**.'
  contains "$FLAT" 'ask whether the repository is public; when it is, or they do not know, take the explicit confirmation above before writing.'
}

@test "the visibility check comes before the first write" {
  run awk '/gh repo view --json visibility/ && !v { v = NR } /^2\. \*\*Assemble the content\.\*\*/ && !w { w = NR } END { print (v > 0 && w > v) ? "ordered" : "unordered" }' "$SKILL"
  [ "$output" = "ordered" ]
}

# --- Step 2: the write ------------------------------------------------------

@test "the write puts the prose between the protection-needs sentinels and the block in a details element" {
  run grep -c '^   <!-- protection-needs:prose:start -->$' "$SKILL"
  [ "$output" = "1" ]
  run grep -c '^   <!-- protection-needs:prose:end -->$' "$SKILL"
  [ "$output" = "1" ]
  contains "$FLAT" 'Write `docs/product/protection-needs.md` in the **working tree**'
}

@test "provenance carries a fresh prose hash from prose-hash.zsh and the contract's generated_by string" {
  contains "$FLAT" 'PROSE_HASH=$("<skill-base-dir>/../../scripts/prose-hash.zsh" --file <prose.txt>)'
  contains "$FLAT" '"generated_by": "protection-assessor via /product:assess-protection-needs"'
  contains "$ARCH_FLAT" '"generated_by": "protection-assessor via /product:assess-protection-needs"'
  contains "$FLAT" 'The hash is always fresh, over the approved prose: never carry the old one over.'
}

@test "an update replaces only the prose region and the block, never appending a second" {
  contains "$FLAT" 'In update mode replace the old region and block in place; never append a second.'
  contains "$FLAT" 'Confirm the block is valid JSON (`jq -e` the fenced object), then write the file.'
}

# --- Step 3: validate, then render ------------------------------------------

@test "the validator runs before the renderer" {
  run awk '/validate-protection-needs\.zsh" --scheme <scheme path> docs\/product\/protection-needs\.md/ && !v { v = NR } /render-document\.zsh" docs\/product\/protection-needs\.md/ && !r { r = NR } END { print (v > 0 && r > v) ? "ordered" : "unordered" }' "$SKILL"
  [ "$output" = "ordered" ]
}

@test "a validator failure is shown and the session continues" {
  contains "$FLAT" 'report every `protection-needs: <rule>: <detail>` line verbatim and do not render. The Markdown stays written, since it is the human-approved text, and the session continues'
  contains "$FLAT" '**exit 2, 3 or 4** → report the stderr; the check could not complete, which is not a verdict, and you do not render.'
}

@test "the render writes the PDF and the ePub and both paths are printed" {
  contains "$FLAT" 'It writes `dist/product/protection-needs.pdf` and `dist/product/protection-needs.epub` and prints both absolute paths, the PDF first.'
  contains "$FLAT" '**Both output paths**, the PDF and the ePub, as the renderer printed them.'
  contains "$FLAT" 'report the exit code and the renderer'"'"'s stderr verbatim'
  contains "$FLAT" '**A failure of either is reported with its output and never as success.**'
}

@test "dist/product/ is added to .gitignore when not already ignored" {
  contains "$FLAT" 'When `git check-ignore -q dist/product/` says it is not already ignored, add `dist/product/` to the target repo'"'"'s `.gitignore`'
}

@test "the skill never commits or pushes" {
  contains "$FLAT" 'The skill does not commit or push: the change lands through the normal PR flow'
  contains "$FLAT" 'No commit, no push, no PR.'
  run grep -cE 'git (commit|push)' "$SKILL"
  [ "$output" = "0" ]
}

@test "a repo with a mkdocs.yml is told the page needs a nav entry" {
  contains "$FLAT" '**When the repo has a `mkdocs.yml`**, the closing line says the new page `docs/product/protection-needs.md` needs a nav entry'
}

# --- the plugin boundary ----------------------------------------------------

@test "every script the skill names exists in the product plugin" {
  run grep -oE '\.\./\.\./scripts/[a-z-]+\.zsh' "$SKILL"
  [ "$status" -eq 0 ]
  while IFS= read -r ref; do
    [ -f "$REPO_ROOT/product/scripts/${ref#../../scripts/}" ]
  done <<<"$output"
}

@test "the skill calls each script the story consumes" {
  for s in resolve-product-doc validate-protection-scheme validate-protection-needs prose-hash render-document; do
    contains "$FLAT" "\"<skill-base-dir>/../../scripts/$s.zsh\""
  done
}

@test "the skill names no path into another plugin" {
  run grep -cE '(^|[^a-z/])development[a-z-]*/' "$SKILL"
  [ "$output" = "0" ]
}

@test "the skill hard-codes no class or level id of the examples" {
  run grep -cE '"(secrecy|uptime|L1|L2|L3)"' "$SKILL"
  [ "$output" = "0" ]
}

# --- ARCHITECTURE.md --------------------------------------------------------

@test "ARCHITECTURE.md states how the assessment is written" {
  contains "$ARCH_FLAT" '**How an assessment is written (#3273).** `/product:assess-protection-needs` finds `docs/product/protection-needs.md` with the lookup'
  contains "$ARCH_FLAT" 'It writes nothing while the `protection-assessor` agent lists anything as unconfirmed'
  contains "$ARCH_FLAT" 'before the first write into a public repository it asks the human for explicit confirmation, since an assessment holds damage scenarios.'
  contains "$ARCH_FLAT" 'When it cannot read the repository'"'"'s visibility, it asks the human whether the repository is public: on an answer of public, or of not knowing, it takes that explicit confirmation, and on an answer of private it writes with no further confirmation.'
  lacks "$ARCH_FLAT" 'or one whose visibility it cannot read, it asks the human for explicit confirmation'
  contains "$ARCH_FLAT" 'On the human'"'"'s approval it writes the assessment, then runs `validate-protection-needs.zsh`, then `render-document.zsh`. It does not commit or push.'
}

# --- the rest of the conductor's rules --------------------------------------

@test "the agent is a pure function and the conductor never authors levels" {
  contains "$FLAT" 'The agent is a **pure function**: it never writes the assessment or touches > GitHub.'
  contains "$FLAT" 'Never author kinds, levels, scenarios or contributions yourself; spawn `product:protection-assessor`.'
  contains "$FLAT" 'No level, rating or contribution is written that the human did not confirm in this session.'
}

@test "the scheme is the owner's and never edited" {
  contains "$FLAT" '**The scheme is the owner'"'"'s.** The skill never writes, repairs or supplements the scheme'
  contains "$FLAT" 'The scheme is the owner'"'"'s; this skill never edits it.'
}

@test "no scheme tells the human where the scheme is looked for" {
  contains "$FLAT" 'Tell the human that an assessment is rated against the owner'"'"'s scheme at `docs/product/protection-scheme.yaml`, in this repository or a linked one, and that none exists yet.'
  contains "$FLAT" 'Every level the session writes is one the scheme declares, so the session never starts without a valid scheme.'
}

@test "a stale assessment's stale line is relayed" {
  contains "$FLAT" 'Relay the `protection-needs: stale: …` line: the scheme changed since the assessment was made, so the meaning of a level may have changed.'
}

@test "a private or internal repository is written without asking" {
  contains "$FLAT" '**`PRIVATE` or `INTERNAL`** → write.'
}

@test "a stale verdict after the write is redone once with the current scheme version" {
  contains "$FLAT" '**exit 6** → the written block records another scheme version than the current one: report the `stale` line and redo Step 2 once with the current version from Step 0a in `scheme.version`; a second failure is only reported.'
}

@test "the input's mode-dependent fields follow the mode" {
  contains "$FLAT" '`assessment_so_far` is the parsed `protection-needs/v1` block in update mode, `null` in create.'
  contains "$FLAT" '`previous_turn` is the object the agent returned last round, passed back unchanged, and `null` on the first.'
  contains "$FLAT" 'Append the round (your relayed summary and the human'"'"'s reply) to `conversation` and call the agent again with the reply as `latest_reply`.'
}

@test "a created assessment takes its title from its heading, and the render takes no flag" {
  contains "$FLAT" '**create** — a `# <product name> protection needs` heading and a one-line note that the file is generated by `/product:assess-protection-needs`'
  contains "$FLAT" 'The title is the assessment'"'"'s first `#` heading, so pass no flag.'
}

@test "a linked assessment is never shadowed, and ids are forever" {
  contains "$FLAT" '**Never shadow a linked assessment.** When the lookup finds the assessment in a linked submodule, never create a second one here: Step 0 stops without writing.'
  contains "$FLAT" '**Ids are forever, entries are never deleted.** In update mode an entry keeps its id, and a kind or component that leaves is retired by a change entry.'
}
