#!/usr/bin/env bats
#
# /product:define-feature (#3600, task 3 of #3199): the product stage's
# conductor. It reads the issue, the charter and the persona registry, loops the
# feature-definer agent, writes the approved definition, then validates it, runs
# the definition-gate agent, stamps its verdict, renders it and links it from
# the issue. It is prose, so this suite pins the sentences that carry its
# behaviour: each lookup branch, the loop's relay rules, the write and its
# provenance, the order of the scripts it runs, every exit it branches on, the
# issue edits and the no-commit rule. The skill's agent input is parsed and its
# keys checked against the agent's own input example, so the two cannot drift.
# The reference Feature under tests/fixtures/product-feature-definition/reference/
# is run through the validator and the stamp, so the shape the skill writes is
# one the scripts accept.
#
# Anchored by content, never by line number (#1189).

bats_require_minimum_version 1.5.0

load assertions

setup() {
  unset GIT_DIR GIT_WORK_TREE GIT_COMMON_DIR GIT_INDEX_FILE GITHUB_ACTIONS
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  SKILL="$REPO_ROOT/product/skills/define-feature/SKILL.md"
  AGENT="$REPO_ROOT/product/agents/feature-definer.md"
  P="$REPO_ROOT/product/scripts"
  FIX="$REPO_ROOT/tests/fixtures/product-feature-definition"
  # the whole file with every whitespace run collapsed to one space, so a pin
  # survives re-wrapping
  FLAT="$(tr -s '[:space:]' ' ' < "$SKILL")"
  # the frontmatter alone: the lines between the first two `---`
  FRONT="$(awk 'NR == 1 && $0 == "---" { inside = 1; next } inside && $0 == "---" { exit } inside { print }' "$SKILL")"
  # the first fenced json block under `## Step 1`, the agent input the skill builds
  IN_JSON="$BATS_TEST_TMPDIR/skill-input.json"
  awk '/^## Step 1/ { sec = 1; next } sec && /^## / { exit } sec && /^```json$/ { inb = 1; next } inb && /^```$/ { exit } inb { print }' "$SKILL" > "$IN_JSON"
  AGENT_IN_JSON="$BATS_TEST_TMPDIR/agent-input.json"
  awk '/^## Input/ { sec = 1; next } sec && /^## / { exit } sec && /^```json$/ { inb = 1; next } inb && /^```$/ { exit } inb { print }' "$AGENT" > "$AGENT_IN_JSON"
}

# step3 — the `## Step 3` section alone
step3() { awk '/^## Step 3/ { s = 1; next } s && /^## / { exit } s' "$SKILL"; }

# reference_repo — a throwaway git repo holding the Courtside charter and
# registry and the reference Feature at docs/product/features/14/; prints its
# definition path
reference_repo() {
  local r="$BATS_TEST_TMPDIR/repo"
  mkdir -p "$r/docs/product/features/14"
  cp "$FIX/charter.md" "$r/docs/product/charter.md"
  cp "$FIX/personas.md" "$r/docs/personas.md"
  cp "$FIX/reference/definition.md" "$r/docs/product/features/14/definition.md"
  git -C "$r" init -q
  printf '%s\n' "$r/docs/product/features/14/definition.md"
}

# --- frontmatter ------------------------------------------------------------

@test "frontmatter names the skill define-feature and describes the definition write" {
  run grep -c '^name: define-feature$' <<<"$FRONT"
  [ "$output" = "1" ]
  FRONT_FLAT="$(tr -s '[:space:]' ' ' <<<"$FRONT")"
  contains "$FRONT_FLAT" 'docs/product/features/<issue>/definition.md'
  contains "$FRONT_FLAT" 'feature-definer'
  contains "$FRONT_FLAT" 'definition-gate'
  contains "$FRONT_FLAT" 'It does not commit or push.'
}

# --- the step order ---------------------------------------------------------

@test "the steps come in order: read, loop, write, validate-gate-stamp-render, link, report" {
  run grep -E '^## ' "$SKILL"
  [ "$status" -eq 0 ]
  expected="$(printf '%s\n' \
    '## Step 0 — read the issue, the charter and the persona registry' \
    '## Step 1 — the definition loop (human present)' \
    '## Step 2 — write the approved definition (working tree)' \
    '## Step 3 — validate, gate, stamp, render' \
    '## Step 4 — link the issue' \
    '## Step 5 — the closing report' \
    '## Guardrails')"
  [ "$output" = "$expected" ]
}

@test "the input is an issue number and an optional reason, and no issue prints the usage" {
  contains "$FLAT" '**User input:** `<issue> [--reason <text>]`.'
  contains "$FLAT" 'With no issue number, print `usage: /product:define-feature <issue> [--reason <text>]` and stop.'
}

# --- Step 0: the issue, the charter, the registry, the definition -----------

@test "an unreadable or closed issue stops the skill without writing" {
  contains "$FLAT" '`gh issue view <issue> --json number,title,body,labels,state`.'
  contains "$FLAT" 'A failed call, or an issue that is not open, **stops the skill without writing anything**: report it.'
}

@test "the charter comes from the product-document lookup, own or linked" {
  contains "$FLAT" '"<skill-base-dir>/../../scripts/resolve-product-doc.zsh" --repo <repo root> docs/product/charter.md'
  contains "$FLAT" '**exit 0**, origin `own` or `linked:<submodule path>` → read the charter'"'"'s `charter/v1` block.'
}

@test "no charter stops the skill without writing and offers define-charter" {
  contains "$FLAT" '**exit 3** (no charter anywhere) → **stop without writing anything**, the way `/product:define-charter` stops: no file, no issue edit.'
  contains "$FLAT" 'offer to run `/product:define-charter` now; when `.gitmodules` declares a submodule, name it as the linked repository where the charter may belong. Never proceed on an assumed direction.'
}

@test "charter lookup exits 4, 5, 1 and 2 stop without writing" {
  contains "$FLAT" '**exit 4** (a declared submodule is not initialised, and it could hold the charter) → **stop without writing anything**. Relay the lookup'"'"'s stderr, which names the submodule and its `git submodule update --init` line'
  contains "$FLAT" '**exit 5** (`docs/product/charter.md` lies inside a declared submodule'"'"'s mount, and no submodule holds it at that path) → **stop without writing anything**. Relay the lookup'"'"'s stderr.'
  contains "$FLAT" '**exit 1 or 2** → **stop without writing anything** and report the stderr.'
}

@test "the persona registry takes the same lookup, and no registry offers define-personas" {
  contains "$FLAT" '**The persona registry:** the same lookup with `docs/personas.md`. Branch on its exit exactly as for the charter, with one difference: on **exit 3**, stop and offer `/product:define-personas`, since a definition names its users by registry id and cannot validate without one.'
}

@test "an absent definition is create mode, a present one update mode" {
  contains "$FLAT" '**Absent** → **create** mode; the definition so far is `null`.'
  contains "$FLAT" '**Present** → **update** mode. Parse its `feature-definition/v1` block into the definition so far.'
}

@test "an unparseable definition stops, and a stale block sends the prose to the agent" {
  contains "$FLAT" 'A missing sentinel pair or an unparseable block **stops the skill without writing anything**'
  contains "$FLAT" 'open the first turn'"'"'s `latest_reply` with "The block is stale: the current prose below wins wherever the two differ", followed by the current prose, so the agent reconciles from it.'
}

@test "--reason reopens the definition the technical stage sent back" {
  contains "$FLAT" '**Re-entry from the technical stage.** `--reason` reopens the definition the technical stage sent back: its text goes to the agent as `reason`, and the agent'"'"'s first turn starts from it.'
  contains "$FLAT" '`--reason` with no definition yet runs in create mode with the same `reason`.'
}

# --- Step 1: the loop -------------------------------------------------------

@test "each round calls the feature-definer agent" {
  contains "$FLAT" '`subagent_type: product:feature-definer`'
}

@test "the input the skill builds carries exactly the agent's input keys" {
  run jq -c 'keys' "$IN_JSON"
  [ "$status" -eq 0 ]
  skill_keys="$output"
  run jq -c 'keys' "$AGENT_IN_JSON"
  [ "$status" -eq 0 ]
  [ "$skill_keys" = "$output" ]
  [ "$skill_keys" = '["charter","conversation","definition_so_far","issue","latest_reply","mode","personas","previous_turn","reason"]' ]
}

@test "the skill relays the agent's questions, adds none, and asks no how" {
  contains "$FLAT" '**Relay the agent'"'"'s questions; never add questions of your own.**'
  contains "$FLAT" 'Neither of you asks how the Feature is built:'
  run grep -cE '^\[Never asks "how"\]\(https://timo-jakob\.github\.io/timos-claude-code-plugins/explanation/philosophy/#pillar-2\)$' "$SKILL"
  [ "$output" = "1" ]
  run grep -c 'philosophy\.md' "$SKILL"
  [ "$output" = "0" ]
}

@test "a missing persona or charter entry stops the session without writing" {
  contains "$FLAT" '**Missing persona.** When `explanation` says the Feature'"'"'s users are not in the registry, **stop without writing anything**: the definition cannot be approved while the gap stands. Tell the human to add the persona with `/product:define-personas` and run this skill again, which reads the registry afresh.'
  contains "$FLAT" 'Stop the same way, naming `/product:define-charter`, when it says the charter has no `active` value or scope item the Feature serves.'
}

@test "the loop stops on approval and nothing is written before it" {
  contains "$FLAT" '**Stop looping on approval:** when `questions` is `[]` and both drafts are present'
  contains "$FLAT" 'get the human'"'"'s **explicit approval of the exact definition**'
  contains "$FLAT" 'Nothing is written before they approve.'
}

@test "a malformed agent reply is retried once, then the skill stops without writing" {
  contains "$FLAT" 'An agent reply that is not one JSON object with the keys `explanation`, `questions`, `draft_prose` and `draft_block` is not relayed: call the agent once more with the same input, and stop without writing anything when the second reply is no better.'
}

# --- Step 2: the write ------------------------------------------------------

@test "the write puts the prose between the definition sentinels and the block in a details element" {
  run grep -c '^   <!-- feature-definition:prose:start -->$' "$SKILL"
  [ "$output" = "1" ]
  run grep -c '^   <!-- feature-definition:prose:end -->$' "$SKILL"
  [ "$output" = "1" ]
  run grep -c '^   <details>$' "$SKILL"
  [ "$output" = "1" ]
  run grep -c '^   </details>$' "$SKILL"
  [ "$output" = "1" ]
  run grep -cxF '   <summary>machine-readable definition (<code>feature-definition/v1</code>) — generated, do not hand-edit</summary>' "$SKILL"
  [ "$output" = "1" ]
  contains "$FLAT" 'Write `docs/product/features/<issue>/definition.md` in the **working tree**'
  contains "$FLAT" 'In update mode replace the old region and block in place; never append a second.'
}

@test "provenance carries a fresh prose hash, and the gate is reset to null" {
  contains "$FLAT" 'PROSE_HASH=$("<skill-base-dir>/../../scripts/prose-hash.zsh" --file <prose.txt>)'
  contains "$FLAT" '"generated_by": "feature-definer via /product:define-feature"'
  contains "$FLAT" 'and `"gate": null`. The hash is always fresh, over the approved prose, and the gate is always reset: a changed definition is judged again.'
}

@test "the generated_by string the skill writes is the one the reference Feature carries" {
  run jq -r '.provenance.generated_by' < <(awk '/^```json$/ { f = 1; next } f && /^```$/ { exit } f' "$FIX/reference/definition.md")
  [ "$status" -eq 0 ]
  [ "$output" = "feature-definer via /product:define-feature" ]
}

# --- Step 3: validate, gate, stamp, render ----------------------------------

@test "Step 3 runs the validator, the gate, the stamp and the renderer in that order" {
  run awk '
    /validate-feature-definition\.zsh/ && !v { v = NR }
    /subagent_type: product:definition-gate/ && !g { g = NR }
    /stamp-definition-gate\.zsh/ && !s { s = NR }
    /render-document\.zsh/ && !r { r = NR }
    END { print (v > 0 && g > v && s > g && r > s) ? "ordered" : "unordered" }' < <(step3)
  [ "$output" = "ordered" ]
  contains "$FLAT" 'Run these from the repo root, in this order, each only when the one before it succeeded.'
}

@test "Step 3 names each script by its plugin-relative path" {
  contains "$FLAT" '"<skill-base-dir>/../../scripts/validate-feature-definition.zsh" docs/product/features/<issue>/definition.md'
  contains "$FLAT" '"<skill-base-dir>/../../scripts/stamp-definition-gate.zsh" --file docs/product/features/<issue>/definition.md --verdict-file <verdict.json>'
  contains "$FLAT" '"<skill-base-dir>/../../scripts/render-document.zsh" docs/product/features/<issue>/definition.md'
  for s in validate-feature-definition.zsh stamp-definition-gate.zsh render-document.zsh prose-hash.zsh \
    resolve-product-doc.zsh feature-defined.zsh; do
    [ -x "$P/$s" ]
  done
}

@test "the validator's exits: 0 gates, 1 reports and offers a round, 2 goes no further" {
  contains "$FLAT" '**exit 0** (`feature-definition: valid`) → the gate.'
  contains "$FLAT" '**exit 1** → report every `feature-definition: <rule>: <detail>` line verbatim, and run no gate.'
  contains "$FLAT" 'Offer the human another round of the loop with the violations as `latest_reply`'
  contains "$FLAT" 'redo Step 2 once, with no agent round, and validate again; a second failure is only reported.'
  contains "$FLAT" '**exit 2** → report the stderr; the check could not complete, which is not a verdict, and you go no further.'
}

@test "the gate gets repo, issue and the absolute definition path" {
  contains "$FLAT" '`subagent_type: product:definition-gate`) with `{ "repo": "<owner/name>", "issue": <issue>, "definition_path": "<absolute path of the definition>" }`'
}

@test "the gate's verdicts: defined stamps, needs-work stamps and offers a round, cannot-judge stops" {
  contains "$FLAT" '**`defined`** → stamp it.'
  contains "$FLAT" '**`needs-work`** → stamp it too, then relay every finding to the human and offer another round of the loop with the findings as `latest_reply`'
  contains "$FLAT" 'When the human declines, go on to render: the definition stays not Defined.'
  contains "$FLAT" '**`cannot-judge`**, or a reply that is not one JSON object with a `verdict` → stamp nothing and go no further'
}

@test "the stamp's exits: 0 renders, 3 relays the violations, 2 reports" {
  contains "$FLAT" '**exit 0** → render.'
  contains "$FLAT" '**exit 3** → the definition fails the validator, so nothing was stamped: relay its violations and go no further.'
  contains "$FLAT" '**exit 2** → report the stderr and go no further.'
}

@test "dist/product/ is ignored and a failed render is never reported as success" {
  contains "$FLAT" 'When `git check-ignore -q dist/product/` says it is not already ignored, add `dist/product/` to the repo'"'"'s `.gitignore`'
  contains "$FLAT" 'Every Feature'"'"'s definition renders to those two names, so they hold this Feature'"'"'s render only until the next `/product:define-feature` run replaces them; the same command with an earlier Feature'"'"'s issue number renders that one again.'
  contains "$FLAT" '**exit 0** → link the issue.'
  contains "$FLAT" 'report the exit code and the renderer'"'"'s stderr verbatim'
  contains "$FLAT" '**A failure of any of them is reported with its output and never as success.**'
}

# --- Step 4: the issue ------------------------------------------------------

@test "the issue carries one link line to the definition on the default branch" {
  contains "$FLAT" 'The issue only links to the definition: its body carries one link line and no copy of the content.'
  contains "$FLAT" 'Read the issue again first, with `gh issue view <issue> --json body,labels`, since either may have changed since Step 0: build `<body.md>` from that body and test `needs-definition` against those labels. When that read fails, report it and edit nothing.'
  contains "$FLAT" '`Feature definition: [docs/product/features/<issue>/definition.md](https://github.com/<owner/name>/blob/<default branch>/docs/product/features/<issue>/definition.md)`'
  contains "$FLAT" 'When the body already has a line starting `Feature definition:`, replace that line; otherwise append the line after a blank line.'
  contains "$FLAT" '`gh issue edit <issue> --body-file <body.md>`, and leave it alone when it already holds that exact line.'
}

@test "needs-definition is removed only once the gate stamped defined" {
  contains "$FLAT" 'When the issue carries the `needs-definition` label and the gate'"'"'s stamped verdict is `defined`, remove it with `gh issue edit <issue> --remove-label needs-definition`.'
  contains "$FLAT" 'A `needs-work` definition keeps the label'
}

@test "a failed issue edit is reported and the file stays written" {
  contains "$FLAT" 'A failed `gh` call is reported with its stderr; the definition file stays written.'
}

# --- Step 5: the report -----------------------------------------------------

@test "the report says the Feature is not Defined until it is on the default branch" {
  contains "$FLAT" '**Both output paths**, the PDF and the ePub, as the renderer printed them, and that the next Feature'"'"'s render replaces them (Step 3).'
  contains "$FLAT" '**The Feature is not Defined yet.** It is Defined only once this definition, its gate passing and its hash matching, is on the default branch'
  contains "$FLAT" '"<skill-base-dir>/../../scripts/feature-defined.zsh" --repo-dir <repo root> --issue <issue>'
  contains "$FLAT" 'the new page `docs/product/features/<issue>/definition.md` needs a nav entry'
}

# --- guardrails -------------------------------------------------------------

@test "the skill never commits or pushes" {
  contains "$FLAT" 'The skill never runs `git commit` or `git push` and opens no PR'
  # the only mention of either command is that ban
  run grep -cE 'git (commit|push)' "$SKILL"
  [ "$output" = "1" ]
}

@test "the guardrails keep the agents pure and the stamp the one writer of gate" {
  contains "$FLAT" 'Never author the definition yourself; spawn `product:feature-definer`, and judge it only through `product:definition-gate`. Never let either write files or GitHub.'
  contains "$FLAT" '**The stamp is the one writer of `gate`.** Never write a verdict into the file by hand'
  contains "$FLAT" '**No charter, no guessing.** With no charter found, Step 0 stops and offers `/product:define-charter`.'
}

# --- the reference Feature --------------------------------------------------

@test "the reference Feature passes the validator, ungated" {
  d="$(reference_repo)"
  run "$P/validate-feature-definition.zsh" "$d"
  [ "$status" -eq 0 ]
  [ "$output" = "feature-definition: valid" ]
  run jq -c '.gate' < <(awk '/^```json$/ { f = 1; next } f && /^```$/ { exit } f' "$d")
  [ "$output" = "null" ]
}

@test "the reference Feature takes a defined stamp and still validates" {
  d="$(reference_repo)"
  printf '{"verdict":"defined","findings":[],"summary":"Ready."}\n' > "$BATS_TEST_TMPDIR/v.json"
  run "$P/stamp-definition-gate.zsh" --file "$d" --verdict-file "$BATS_TEST_TMPDIR/v.json"
  [ "$status" -eq 0 ]
  starts_with "$output" "definition-gate: stamped defined "
  run "$P/validate-feature-definition.zsh" "$d"
  [ "$status" -eq 0 ]
}

@test "every remaining rule sentence of the skill is pinned (#2014 self-check)" {
  local n
  for n in \
    'You are the **conductor** of `/product:define-feature`, an attended session that defines one Feature from the product side.' \
    '`<issue>` is the Feature'"'"'s issue number in the session'"'"'s repo.' \
    '`--reason` is why the technical stage sent the Feature back: the text of its `needs-definition` comment.' \
    'Its stdout is `<absolute path>` TAB `<origin>`.' \
    'Never proceed on an assumed direction.' \
    'Parse its `feature-definition/v1` block into the definition so far.' \
    '`charter` and `personas` are the blocks Step 0 read, `definition_so_far` the parsed block in update mode, `reason` the `--reason` text or `null`.' \
    '**`explanation`** — what it drafted or changed, every criterion it rewrote as behaviour, and any persona gap or charter conflict;' \
    '**`questions`** — relay them, each with its topic and `why`, and **collect the human'"'"'s answers**;' \
    '**`draft_prose`** / **`draft_block`** — the draft definition, when it has one.' \
    '**create** — a `# <title>` heading and a one-line note that the file is generated by `/product:define-feature`, then the sentinel-wrapped prose, then the machine block.' \
    'The hash is always fresh, over the approved prose, and the gate is always reset: a changed definition is judged again.' \
    'Edit it with the human'"'"'s `gh` auth:' \
    '**`needs-definition`.**' \
    '**The gate'"'"'s verdict** and every finding, when it was `needs-work`.' \
    'Never let either write files or GitHub.' \
    'Never how.' \
    '**The stamp is the one writer of `gate`.**' \
    'Never write a verdict into the file by hand; a definition the validator rejects is never stamped.'; do
    contains "$FLAT" "$n"
  done
}
