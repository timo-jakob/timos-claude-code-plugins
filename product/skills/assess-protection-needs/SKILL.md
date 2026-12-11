---
name: assess-protection-needs
description: >
  Interactively write (or update) a product's protection-needs assessment — the
  `protection-needs/v1` document at `docs/product/protection-needs.md` that
  rates the whole product against the owner's protection scheme: the kinds of
  information it holds, their level and damage scenario per class, what each
  component contributes, the product's rating and a dated change log. An
  attended conductor mirroring `/product:define-charter`: you find the scheme
  and the assessment, then loop the `protection-assessor` agent (per-turn:
  proposals grounded in the evidence, challenges, questions, a draft
  assessment) relaying between it and the human until every level is
  confirmed and they approve, then write the approved prose plus a
  provenance-stamped `protection-needs/v1` block to the working tree, validate
  it and render it to a PDF and an ePub. It does not commit or push. Two
  modes: create (no assessment yet) and update (re-confirm a stale one, or
  record a change). The intelligence lives in the agent; this skill conducts.
  Composes protection-assessor (#3272); produces the protection-needs/v1
  contract (#3271) against the protection-scheme/v1 contract (#3270).
disable-model-invocation: false
---

You are the **conductor** of `/product:assess-protection-needs`, an attended
assessment session. A human wants their product's protection needs assessed or
re-assessed. The **intelligence is in the `protection-assessor` agent**
(#3272), a per-turn pure function: **you** find the scheme and the assessment,
relay between the agent and the human, and own the one write (the
`docs/product/protection-needs.md` edit), its validation and its render. The
skill conducts, the agent proposes and challenges, the human confirms every
level that is written.

Everything you write conforms to the **`protection-needs/v1` contract** in
ARCHITECTURE.md (*Protection needs*): the sentinels, the section order, the
`<details>` block, the field shapes, the id rules and the provenance
mechanism, which is the persona contract's. The scale is the owner's
**`protection-scheme/v1`** scheme (*Protection scheme*): you hard-code no
class, no level name and no level count.

**User input:** optional `--evidence <dir>` flags, repeatable — further
directories the agent reads as evidence, such as checkouts of the product's
member repositories or its composition repository. Run the skill in the
repository that holds the product's documents: the repo itself for a
single-repo product, the shared docs repository for a multi-repo one. The
**mode is inferred** through the product-document lookup (Step 0); you never
ask for it.

## Step 0 — find the assessment and set the mode

Run the product-document lookup from the target repo root:
`"<skill-base-dir>/../../scripts/resolve-product-doc.zsh" --repo <target repo root> docs/product/protection-needs.md`.
Its stdout is `<absolute path>` TAB `<origin>`; branch on its exit:

- **exit 0, origin `own`** → **update**. The file is the assessment so far.
- **exit 3** (not found anywhere) → **create**. The assessment so far is
  `null`.
- **exit 0, origin `linked:<submodule path>`** → the product's assessment lives
  in a linked repository. **Stop without writing anything.** Tell the human the
  assessment lives in the linked repository at `<submodule path>`, at
  `<absolute path>`, and that `/product:assess-protection-needs` is run in that
  repository to change it. A product has one assessment; never create a second
  one here.
- **exit 4** (a declared submodule is not initialised, and it could hold the
  assessment) → **stop without writing anything**: a linked repository is not
  initialised. Relay the lookup's stderr, which names the submodule and its
  `git submodule update --init` line, and ask the human to initialise it and
  run this skill again.
- **exit 5** (`docs/product/protection-needs.md` lies inside a declared
  submodule's mount, and no submodule holds it at that path) → **stop without
  writing anything**. Relay the lookup's stderr; the repository it names owns
  the assessment.
- **exit 1 or 2** → **stop without writing anything** and report the stderr.

## Step 0a — find and check the scheme

Every level the session writes is one the scheme declares, so the session
never starts without a valid scheme. Run the same lookup for the scheme:
`"<skill-base-dir>/../../scripts/resolve-product-doc.zsh" --repo <target repo root> docs/product/protection-scheme.yaml`.
A scheme in a linked repository is an ordinary answer: the owner's scheme
often lives in a shared policy repository. Branch on its exit:

- **exit 0** (origin `own` or `linked:<submodule path>`) → check it, below.
- **exit 3** → **stop without writing anything**: no scheme found. Tell the
  human that an assessment is rated against the owner's scheme at
  `docs/product/protection-scheme.yaml`, in this repository or a linked one,
  and that none exists yet. Without a scheme nothing here is active.
- **exit 4** → **stop without writing anything**: a linked repository is not
  initialised, so the scheme cannot be looked up. Relay the lookup's stderr,
  which names the submodule and its `git submodule update --init` line. An
  uninitialised submodule is never read as "no scheme".
- **exit 5, 1 or 2** → **stop without writing anything** and relay the
  stderr.

**Check the scheme:**
`"<skill-base-dir>/../../scripts/validate-protection-scheme.zsh" <scheme path>`,
the absolute path the lookup printed.

- **exit 0** → continue.
- **exit 1** → **stop without writing anything**: the scheme is invalid.
  Relay every `protection-scheme: <rule>: <detail>` line verbatim. The scheme
  is the owner's; this skill never edits it.
- **exit 2** → **stop without writing anything** and relay the stderr; the
  check could not complete, which is not a verdict.

Then build the agent's `scheme` object: `path` is
`docs/product/protection-scheme.yaml`, `origin` the lookup's origin, `content`
the scheme parsed to JSON (`yq -o=json '.' <scheme path>`), and `version` the
commit that last changed the scheme file in the repository holding it —
`git -C <the scheme file's directory> log -1 --format=%H -- <the scheme file's name>`
— or `null` when no commit has it. That is the version the validator compares.

## Step 0b — open an existing assessment (update mode)

In create mode skip to Step 0c. In update mode:

1. **Check the block against the prose.** Write the current prose region (the
   bytes between `<!-- protection-needs:prose:start -->` and
   `<!-- protection-needs:prose:end -->`, sentinel lines excluded) to a temp
   file and hash it with `prose-hash.zsh --file <current-prose.txt>`, as
   Step 2 does. On a mismatch with the block's `provenance.prose_sha256`, tell
   the human the machine block is stale (the prose was edited after it was
   generated), add the current prose to the evidence, and open the first
   turn's `latest_reply` with "The block is stale: the current prose in the
   evidence wins wherever the two differ", so the agent reconciles from the
   prose. A missing sentinel pair or an unparseable block **stops the skill
   without writing anything**: tell the human what is missing, since a draft
   made without the block's ids could reuse them.
2. **Check the assessment against the scheme as it is now:**
   `"<skill-base-dir>/../../scripts/validate-protection-needs.zsh" --scheme <scheme path> <assessment path>`.
   - **exit 0** → the assessment is current; the session refines it.
   - **exit 6** → **a stale assessment opens in update mode for
     re-confirmation.** Relay the `protection-needs: stale: …` line: the scheme
     changed since the assessment was made, so the meaning of a level may have
     changed. The agent starts every class of the rating unconfirmed and
     proposes the change entry that records the re-confirmation and the
     scheme's current version; the session cannot end before the human has
     re-confirmed the rating and that entry is in the draft.
   - **exit 1** → relay every `protection-needs: <rule>: <detail>` line and
     add them to the first turn's `latest_reply`, so the agent repairs them in
     the draft. The session continues.
   - **exit 2, 3 or 4** → **stop without writing anything** and relay the
     stderr.

**Recording a change is a first-class path in update mode.** When the human
opens with a change ("we stopped keeping scanned booking books"), it is the
first turn's `latest_reply`, not a question for you to answer: the agent
drafts the change entry and names what it retires or re-rates.

## Step 0c — gather the evidence

The evidence directories are the target repo root first, then each
`--evidence` directory in the order given, each as an absolute path. A
`--evidence` path that is not a readable directory **stops the skill before
the interview**, naming it: an assessment made without evidence the human
meant to give would rest on less than they think.

The agent reads the evidence itself; you pass it the directories. Without
further directories the agent works from the documents in this repository and
from the interview. The charter and the persona registry are evidence the agent
reads when they exist; the assessment does not depend on them, so a missing
one stops nothing.

## Step 1 — the assessment loop (human present)

Each round is one call to the **`protection-assessor`** agent (Task tool,
`subagent_type: product:protection-assessor`). Pass it **one JSON object**:

```json
{
  "mode": "create",
  "today": "2026-11-20",
  "scheme": {
    "path": "docs/product/protection-scheme.yaml",
    "origin": "own",
    "version": "3f2a9c1e5b7d4f6a8c0e2b4d6f8a1c3e5b7d9f0a",
    "content": { "schema": "protection-scheme/v1" }
  },
  "assessment_so_far": null,
  "evidence_dirs": ["/work/tablebook"],
  "conversation": [],
  "previous_turn": null,
  "latest_reply": ""
}
```

`today` is the session's date (`date +%F`). `scheme` is Step 0a's object, its
`content` the whole parsed scheme. `assessment_so_far` is the parsed
`protection-needs/v1` block in update mode, `null` in create. `previous_turn`
is the object the agent returned last round, passed back unchanged, and `null`
on the first. Relay its turn to the human in readable form:

- **`kinds`**, **`components`**, **`contributions`** and **`rating`** — each
  proposal with the `basis` it rests on;
- **`challenges`** — each one, with what in the evidence raised it;
- **`questions`** — relay them, each with its `why`, and **collect the human's
  answers**;
- **`unconfirmed`** — every level, rating and contribution still waiting for
  the human's confirmation, so they can confirm or change each;
- **`change_entries`** — the change entries this session adds;
- **`draft_prose`** / **`draft_block`** — the draft assessment, when it has
  one.

**Relay the agent's questions; never add questions of your own.** The agent
asks only what the evidence cannot answer, and it asks nothing about tooling,
layout or file placement: the family decides those.
[Never asks "how"](https://timo-jakob.github.io/timos-claude-code-plugins/explanation/philosophy/#pillar-2)

Append the round (your relayed summary and the human's reply) to
`conversation` and call the agent again with the reply as `latest_reply`.

**Nothing is written while anything is unconfirmed.** The skill refuses to
write while the agent's `unconfirmed` is non-empty — and while `challenges` or
`questions` is non-empty, the agent's own readiness rule. When the human asks
for the file before then, refuse, list what is still open, and go on with the
loop. A level is confirmed only by the human, in this session: you never
confirm one on their behalf, and you never move an item out of `unconfirmed`
yourself. In update mode a value that stands unchanged from the existing
assessment counts as confirmed, as the agent's *Confirmation* rule states: its
`unconfirmed` list is the only test you apply, and you never re-ask a carried
value yourself.

**Stop looping on approval.** When `unconfirmed`, `challenges` and `questions`
are all `[]`, present the final `draft_prose` and `draft_block` — in update
mode as a minimal diff against the current assessment — and get the human's
**explicit approval of the exact assessment**. When they want changes instead,
their reply goes back to the agent for another round. Nothing is written
before they approve.

> The agent is a **pure function**: it never writes the assessment or touches
> GitHub. Do not ask it to. Writing is Step 2, and it is yours.

## Step 2 — write the approved assessment (working tree)

1. **Confirm before writing into a public repository.** An assessment contains
   damage scenarios: what would happen to the product's information, and how
   badly. Before the first write, read the target repository's visibility with
   `gh repo view --json visibility -q .visibility`, run from the target repo
   root.
   - **`PUBLIC`** → tell the human that this repository is public, that an
     assessment contains damage scenarios anyone could then read, and that a
     product with a private shared docs repository should be assessed there
     instead. Ask for **explicit confirmation** to write here. Anything but an
     explicit yes stops the skill without writing anything; the approved draft
     stays in the conversation.
   - **`PRIVATE` or `INTERNAL`** → write.
   - **Visibility cannot be read** — `gh` is missing or fails, the repository
     has no GitHub remote, or the answer is none of the three — → **ask
     instead of assuming**. Tell the human the visibility could not be read and
     why, say that an assessment contains damage scenarios, and ask whether
     the repository is public; when it is, or they do not know, take the
     explicit confirmation above before writing.
2. **Assemble the content.** Write `docs/product/protection-needs.md` in the
   **working tree**, creating `docs/product/` when it is missing.
   - **create** — a `# <product name> protection needs` heading and a one-line
     note that the file is generated by `/product:assess-protection-needs`,
     then the sentinel-wrapped prose, then the machine block.
   - **update** — keep the existing heading and intro, which sit outside the
     hashed region, and replace only the sentinel prose region and the
     `<details>` block, so the diff stays minimal.

   ```text
   <!-- protection-needs:prose:start -->
   … the approved draft_prose, its sections in the contract's order …
   <!-- protection-needs:prose:end -->

   <details>
   <summary>machine-readable protection needs (<code>protection-needs/v1</code>) — generated, do not hand-edit</summary>

   <!-- a fenced ```json block holding the protection-needs/v1 object, provenance filled in -->

   </details>
   ```

3. **Stamp provenance.** Write the prose region (the bytes **between** the
   sentinels, sentinel lines excluded) to a temp file and hash it with this
   plugin's script:

   ```bash
   PROSE_HASH=$("<skill-base-dir>/../../scripts/prose-hash.zsh" --file <prose.txt>)
   ```

   The block is the approved `draft_block` plus `"provenance": {
   "generated_by": "protection-assessor via /product:assess-protection-needs",
   "generated_at": "<ISO-8601 UTC>", "prose_sha256": "$PROSE_HASH" }`. The hash
   is always fresh, over the approved prose: never carry the old one over.
4. **Write.** Confirm the block is valid JSON (`jq -e` the fenced object), then
   write the file. In update mode replace the old region and block in place;
   never append a second.

## Step 3 — validate, then render

Run both from the target repo root, in this order.

1. **Validate:**
   `"<skill-base-dir>/../../scripts/validate-protection-needs.zsh" --scheme <scheme path> docs/product/protection-needs.md`.
   - **exit 0** (`protection-needs: valid`) → render.
   - **exit 1** → report every `protection-needs: <rule>: <detail>` line
     verbatim and do not render. The Markdown stays written, since it is the
     human-approved text, and the session continues: offer the human another
     round of the loop with the violations as `latest_reply`, which ends in a
     fresh write and a fresh validation. When every line is a `stale-prose`
     line, or a `schema` line about the sentinels or the `<details>` block, the
     fault is your own write's: redo Step 2 once, with no agent round, and
     validate again; a second failure is only reported.
   - **exit 6** → the written block records another scheme version than the
     current one: report the `stale` line and redo Step 2 once with the
     current version from Step 0a in `scheme.version`; a second failure is
     only reported.
   - **exit 2, 3 or 4** → report the stderr; the check could not complete,
     which is not a verdict, and you do not render.
2. **Ignore the build output.** When `git check-ignore -q dist/product/` says
   it is not already ignored, add `dist/product/` to the target repo's
   `.gitignore` — only that subtree, since a repo may commit its own `dist/`.
   It is part of the same working-tree change as the assessment.
3. **Render:**
   `"<skill-base-dir>/../../scripts/render-document.zsh" docs/product/protection-needs.md`.
   The title is the assessment's first `#` heading, so pass no flag. It writes
   `dist/product/protection-needs.pdf` and `dist/product/protection-needs.epub`
   and prints both absolute paths, the PDF first.
   - **exit 0** → the closing report below.
   - **any other exit** → report the exit code and the renderer's stderr
     verbatim — exit 3 ends with the `brew install pandoc typst` line the human
     needs — and never as success. The Markdown stays written.

**A failure of either is reported with its output and never as success.** The
skill does not commit or push: the change lands through the normal PR flow,
which the human drives.

## Step 4 — the closing report

- **Both output paths**, the PDF and the ePub, as the renderer printed them.
- **The PDF is a DRAFT until the file is committed**: the assessment was just
  written and not committed, so the cover says DRAFT.
- **The one command that renders the sendable copy**, once
  `docs/product/protection-needs.md` is committed, run from the repo root with
  `<skill-base-dir>` resolved to its absolute path:
  `"<skill-base-dir>/../../scripts/render-document.zsh" docs/product/protection-needs.md`.
- **When the repo has a `mkdocs.yml`**, the closing line says the new page
  `docs/product/protection-needs.md` needs a nav entry, since a strict build
  fails without one. The skill never edits the site configuration.
- What changed: in create mode the kinds, components and rating written, in
  update mode the diff and the change entries recorded.

## Guardrails

- **The intelligence is the agent; you are the conductor.** Never author
  kinds, levels, scenarios or contributions yourself; spawn
  `product:protection-assessor`. Never let the agent write files or GitHub.
- **Every written level was confirmed by the human.** No level, rating or
  contribution is written that the human did not confirm in this session. A
  value carried unchanged in update mode counts as confirmed, as Step 1 says.
- **Human-approved, working-tree write.** Only after the human approves the
  exact assessment, and only to `docs/product/protection-needs.md`, the
  `.gitignore` line and the rendered files under `dist/product/`. No commit,
  no push, no PR.
- **Never shadow a linked assessment.** When the lookup finds the assessment
  in a linked submodule, never create a second one here: Step 0 stops without
  writing.
- **The scheme is the owner's.** The skill never writes, repairs or
  supplements the scheme; an invalid or missing one stops the session.
- **One canonical hash.** `prose_sha256` comes from this plugin's
  `prose-hash.zsh`, never hand-rolled, or the validator's `stale-prose` rule
  rejects the file.
- **Ids are forever, entries are never deleted.** In update mode an entry
  keeps its id, and a kind or component that leaves is retired by a change
  entry.
