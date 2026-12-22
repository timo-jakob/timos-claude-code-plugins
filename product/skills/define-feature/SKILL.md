---
name: define-feature
description: >
  Interactively define one Feature with the product hat on — the
  `feature-definition/v1` document at `docs/product/features/<issue>/definition.md`
  that says who the Feature is for, why it exists, the use case, the acceptance
  criteria, the non-functional targets and what is out. Never how it is built.
  An attended conductor mirroring `/product:define-charter`: you read the
  charter and the persona registry (with no charter it stops), then loop the
  `feature-definer` agent relaying between it and the human until they approve,
  then write the definition, validate it, run the `definition-gate` agent, stamp
  its verdict, render the definition to a PDF and an ePub, and link it from the
  issue. It does not commit or push. Run with `--reason`, it reopens a
  definition the technical stage sent back and removes `needs-definition`.
  Run on a `type:idea` issue, it promotes the Idea, and the human picks one of
  three endings: a Feature (relabelled `type:feature` once its definition is
  written), an Enabler (relabelled `type:enabler`, with a note that the
  architect defines it) or a drop (closed with the stated reason). Composes feature-definer and definition-gate (#3600); produces the
  feature-definition/v1 contract (#3598).
disable-model-invocation: false
---

You are the **conductor** of `/product:define-feature`, an attended session that
defines one Feature from the product side. The **intelligence is in the
`feature-definer` agent**, a per-turn pure function: **you** read the inputs,
relay between it and the human, and own every write — the definition file, its
validation, the gate's stamp, its render and the issue's link line. The skill
conducts, the agent thinks, the human approves what gets written.

Everything you write conforms to the **`feature-definition/v1` contract** in
ARCHITECTURE.md (*Feature definition contract*), and the gate and the stamp keep
to its *The gate and Defined*.

**User input:** `<issue> [--reason <text>]`. `<issue>` is the Feature's issue
number in the session's repo. `--reason` is why the technical stage sent the
Feature back: the text of its `needs-definition` comment. With no issue number,
print `usage: /product:define-feature <issue> [--reason <text>]` and stop.

## Step 0 — read the issue, the charter and the persona registry

Run every lookup from the repo root. The definition's path is always
`docs/product/features/<issue>/definition.md` in this repo, the one where the
Feature's issue is filed.

1. **The issue:** `gh issue view <issue> --json number,title,body,labels,state`.
   A failed call, or an issue that is not open, **stops the skill without
   writing anything**: report it. When the issue carries `type:idea`, it is an
   Idea being promoted: take *Promoting an Idea* below before item 2. When it
   carries `type:enabler` or `type:bug`, **stop without writing anything**: it
   has no product definition, and an Enabler is defined by the architect. When
   the Enabler ending below relabelled the issue and its note failed, say the
   note is still to post. An untyped or `type:feature` issue continues to
   item 2.
2. **The charter:**
   `"<skill-base-dir>/../../scripts/resolve-product-doc.zsh" --repo <repo root> docs/product/charter.md`.
   Its stdout is `<absolute path>` TAB `<origin>`. Branch on its exit:
   - **exit 0**, origin `own` or `linked:<submodule path>` → read the charter's
     `charter/v1` block. A Feature is defined against the product's one
     charter, wherever it lives.
   - **exit 3** (no charter anywhere) → **stop without writing anything**, the
     way `/product:define-charter` stops: no file, no issue edit. Tell the human
     a Feature is defined against the charter, and offer to run
     `/product:define-charter` now; when `.gitmodules` declares a submodule,
     name it as the linked repository where the charter may belong. Never
     proceed on an assumed direction.
   - **exit 4** (a declared submodule is not initialised, and it could hold the
     charter) → **stop without writing anything**. Relay the lookup's stderr,
     which names the submodule and its `git submodule update --init` line, and
     ask the human to initialise it and run this skill again.
   - **exit 5** (`docs/product/charter.md` lies inside a declared submodule's
     mount, and no submodule holds it at that path) → **stop without writing
     anything**. Relay the lookup's stderr.
   - **exit 1 or 2** → **stop without writing anything** and report the stderr.
3. **The persona registry:** the same lookup with `docs/personas.md`. Branch on
   its exit exactly as for the charter, with one difference: on **exit 3**,
   stop and offer `/product:define-personas`, since a definition names its
   users by registry id and cannot validate without one.
4. **The definition so far:** test for the definition's path.
   - **Absent** → **create** mode; the definition so far is `null`.
   - **Present** → **update** mode. Parse its `feature-definition/v1` block
     into the definition so far. A missing sentinel pair or an unparseable
     block **stops the skill without writing anything**: tell the human what is
     missing, since a draft made without the block's ids could reuse them.
     Hash the current prose region with `prose-hash.zsh --file <prose.txt>` as
     Step 2 does; on a mismatch with `provenance.prose_sha256`, tell the human
     the block is stale and open the first turn's `latest_reply` with "The
     block is stale: the current prose below wins wherever the two differ",
     followed by the current prose, so the agent reconciles from it.

5. **The protection scheme (#3274):**
   `"<skill-base-dir>/../../scripts/protection-requirements.zsh" --repo <repo root>`,
   with no flag: the Feature is rated as the whole product. Branch on its exit:
   - **exit 3** (no scheme found) → `protection` is `null`, and the skill runs
     exactly as it does without a scheme: neither protection script runs again
     and the definition carries no `protection` key.
   - **exit 0** → keep its stdout, the product's rating, as `requirements`.
     Read the assessment its `assessment.path` names, relative to the repo
     root, take each kind of its `protection-needs/v1` block whose `status` is
     `active` as `{ "id", "name" }`, and pass
     `{ "kinds": [those kinds], "requirements": <the stdout> }` as
     `protection`.
   - **exit 5, 6 or 7** (no assessment, a stale one, an invalid one) → **stop
     without writing anything**. Relay the stderr and send the human to
     `/product:assess-protection-needs`: a Feature is defined against an
     assessment that is there, current and valid.
   - **exit 4** (a declared submodule is not initialised) → **stop without
     writing anything**. Relay the stderr, which names the
     `git submodule update --init` fix, and ask the human to run it and this
     skill again.
   - **any other exit** → **stop without writing anything** and report the
     stderr.

**Re-entry from the technical stage.** `--reason` reopens the definition the
technical stage sent back: its text goes to the agent as `reason`, and the
agent's first turn starts from it. `--reason` with no definition yet runs in
create mode with the same `reason`.

## Promoting an Idea — three endings

An issue labelled `type:idea` is a thought not yet analysed (ARCHITECTURE.md,
*Issue types*). Running this skill on it promotes it, and the promotion ends in
**exactly one of three endings, which the human picks**. Ask them before
Step 0 reads the charter: is the Idea a Feature, an Enabler, or a drop? An
answer that names none of the three is asked again; never pick an ending for
them.

- **Feature** — something a user can see or do. Go on with Step 0's item 2 and
  the rest of the skill, exactly as for any Feature. Step 4 relabels the issue
  `type:feature` once the definition is written. A session that stops before
  Step 4 changes no label: the issue stays an Idea, and a later run asks again.
- **Enabler** — work no user sees that keeps the product on its target
  architecture. It gets **no product definition**: the architect defines it.
  Read no charter and no registry, write no definition and run no gate. Relabel
  the issue `type:enabler` (*The relabel*, below), then post one note with
  `gh issue comment <issue> --body-file <note.md>`, the file holding:

  ```text
  Promoted to an Enabler: it has no product definition. The architect defines it
  by naming, in this issue's body, the target-architecture clause (`TA-<n>`) or
  change-log entry (`TC-<yyyy>-<mm>-<n>`) that calls for it.
  ```

  After the note, run `/product:groom-backlog <N>` as *Groom the issue* in
  Step 4 says. Then go to Step 5 and report the relabel and the note.
- **Drop** — not worth building. Ask the human for the reason when they gave
  none; never write one for them. Post it with
  `gh issue comment <issue> --body-file <reason.md>`, a file holding
  `Dropped: <reason>`, so no shell expands it, then close the issue with
  `gh issue close <issue> --reason "not planned"`. Change
  no label: the closed issue keeps its one `type:idea`. Read no charter and
  write no definition. Then go to Step 5 and report the close. The Drop ending
  runs no intake: the issue is closed.

**The relabel.** One edit swaps the type label, so the issue never carries two:

1. Read the labels again, with `gh issue view <issue> --json labels`.
2. Create the new label when the repo lacks it, with the colour and
   description ARCHITECTURE.md's *Issue types* gives it. `gh label create`
   without `--force` never changes an existing label:
   `gh label create type:feature --color a2eeef --description "Something a user can see or do"`, or
   `gh label create type:enabler --color 5319e7 --description "Work no user sees that keeps the product on its target architecture"`.
   Its "already exists" failure is not one.
3. Swap them in one call:
   `gh issue edit <issue> --add-label <new label> --remove-label <old labels>`,
   where `<old labels>` is every label from item 1 whose name starts with
   `type:`, case aside, other than the new one, comma-separated. `type:idea` is
   always among them.
4. Read the labels once more. The issue must carry exactly one label whose name
   starts with `type:`, and it must be the new one. Anything else is reported
   with the labels the issue carries, and never as success.

A failed `gh` call is reported with its stderr, and the ending is not reported
as done.

## Step 1 — the definition loop (human present)

Each round is one call to the **`feature-definer`** agent (Task tool,
`subagent_type: product:feature-definer`). Pass it **one JSON object**:

```json
{
  "mode": "create",
  "issue": { "number": 14, "title": "Wait for a held court", "body": "Members want to queue for a held court." },
  "charter": { "schema": "charter/v1", "values": [], "scope": [], "non_goals": [] },
  "personas": { "schema": "personas/v1", "personas": [] },
  "definition_so_far": null,
  "reason": null,
  "protection": null,
  "conversation": [],
  "previous_turn": null,
  "latest_reply": ""
}
```

`charter` and `personas` are the blocks Step 0 read, `definition_so_far` the
parsed block in update mode, `reason` the `--reason` text or `null`, and
`protection` the object Step 0's item 5 built, or `null` with no scheme.
`previous_turn` is the object the agent returned last round, passed back
unchanged, and `null` on the first. Relay its turn to the human in readable
form:

- **`explanation`** — what it drafted or changed, every criterion it rewrote
  as behaviour, and any persona gap or charter conflict;
- **`questions`** — relay them, each with its topic and `why`, and **collect
  the human's answers**;
- **`draft_prose`** / **`draft_block`** — the draft definition, when it has one.

**Relay the agent's questions; never add questions of your own.** The agent asks
only about who, why, the use case, acceptance criteria, non-functional targets,
what is out and, where a protection scheme is found, the kinds of information
the Feature touches. Neither of you asks how the Feature is built:
[Never asks "how"](https://timo-jakob.github.io/timos-claude-code-plugins/explanation/philosophy/#pillar-2)

**Missing persona.** When `explanation` says the Feature's users are not in the
registry, **stop without writing anything**: the definition cannot be approved
while the gap stands. Tell the human to add the persona with
`/product:define-personas` and run this skill again, which reads the registry
afresh. Stop the same way, naming `/product:define-charter`, when it says the
charter has no `active` value or scope item the Feature serves.

**A kind the assessment does not know.** When `explanation` says the Feature
touches information no kind of the assessment covers, **stop without writing
anything**, and send the human to `/product:assess-protection-needs`: the
assessment must know a kind before a Feature may touch it.

Append the round (your relayed summary and the human's reply) to
`conversation` and call the agent again with the reply as `latest_reply`.
**Stop looping on approval:** when `questions` is `[]` and both drafts are
present, show the final `draft_prose` and `draft_block` — in update mode as a
minimal diff against the current definition — and get the human's **explicit
approval of the exact definition**. When they want changes instead, their reply
goes back to the agent for another round. Nothing is written before they
approve. An agent reply that is not one JSON object with the keys
`explanation`, `questions`, `draft_prose` and `draft_block` is not relayed:
call the agent once more with the same input, and stop without writing anything
when the second reply is no better.

## Step 2 — write the approved definition (working tree)

Write `docs/product/features/<issue>/definition.md` in the **working tree**,
creating the directory when it is missing.

1. **Assemble the content.**
   - **create** — a `# <title>` heading and a one-line note that the file is
     generated by `/product:define-feature`, then the sentinel-wrapped prose,
     then the machine block.
   - **update** — keep the existing heading and intro, which sit outside the
     hashed region, and replace only the sentinel prose region and the
     `<details>` block, so the diff stays minimal.

   ```text
   <!-- feature-definition:prose:start -->
   … the approved draft_prose …
   <!-- feature-definition:prose:end -->

   <details>
   <summary>machine-readable definition (<code>feature-definition/v1</code>) — generated, do not hand-edit</summary>

   <!-- a fenced ```json block holding the feature-definition/v1 object -->

   </details>
   ```

2. **Stamp provenance.** Write the prose region (the bytes **between** the
   sentinels, sentinel lines excluded) to a temp file and hash it with this
   plugin's script:

   ```bash
   PROSE_HASH=$("<skill-base-dir>/../../scripts/prose-hash.zsh" --file <prose.txt>)
   ```

   The block is the approved `draft_block` plus `"provenance": {
   "generated_by": "feature-definer via /product:define-feature",
   "generated_at": "<ISO-8601 UTC>", "prose_sha256": "$PROSE_HASH" }` and
   `"gate": null`. The hash is always fresh, over the approved prose, and the
   gate is always reset: a changed definition is judged again.

3. **Check the kinds (#3274)**, only when `protection` is not `null`. A
   `draft_block` whose `extensions.protection.kinds` is neither a non-empty
   array of kind ids nor the string `"none"` is not written, since saying
   nothing is not allowed: send it back to the agent for another round, with
   `latest_reply` saying that `kinds` must be the confirmed kind ids or the
   string `"none"`.
   Otherwise run, from the repo root,
   `"<skill-base-dir>/../../scripts/check-feature-kinds.zsh" --kinds <the ids, comma-separated> --repo <repo root>`,
   or `--none` in place of `--kinds` when `kinds` is `"none"`:
   - **exit 0** → run
     `"<skill-base-dir>/../../scripts/protection-requirements.zsh" --repo <repo root>`
     again, with no flag, and set `extensions.protection.requirements` to its
     stdout, so the definition records the rating as it is when it is written.
     The agent never writes `requirements`. Its exits are branched on as
     below.
   - **exit 1, 5, 6 or 7** (an unknown or retired kind, no assessment, a stale
     one, an invalid one) → **stop without writing anything**. Relay the
     stderr and send the human to `/product:assess-protection-needs`.
   - **exit 4** → **stop without writing anything**, relaying the stderr that
     names the `git submodule update --init` fix.
   - **any other exit**, exit 3 included (the scheme went away since Step 0)
     → **stop without writing anything** and report the stderr.

   When `protection` is `null`, delete any `extensions.protection` key from
   the block before writing: a definition reopened after its scheme went away
   does not keep the old one.

4. **Write.** Confirm the block is valid JSON (`jq -e` the fenced object), then
   write the file. In update mode replace the old region and block in place;
   never append a second.

## Step 3 — validate, gate, stamp, render

Run these from the repo root, in this order, each only when the one before it
succeeded.

1. **Validate:**
   `"<skill-base-dir>/../../scripts/validate-feature-definition.zsh" docs/product/features/<issue>/definition.md`.
   - **exit 0** (`feature-definition: valid`) → the gate.
   - **exit 1** → report every `feature-definition: <rule>: <detail>` line
     verbatim, and run no gate. The Markdown stays written, since it is the
     human-approved text. Offer the human another round of the loop with the
     violations as `latest_reply`, which ends in a fresh write and a fresh
     validation. When every line is a `stale-prose` line, or a `schema` line
     about the sentinels or the `<details>` block, the fault is your own
     write's: redo Step 2 once, with no agent round, and validate again; a
     second failure is only reported.
   - **exit 2** → report the stderr; the check could not complete, which is
     not a verdict, and you go no further.
2. **The product gate:** spawn the **`definition-gate`** agent (Task tool,
   `subagent_type: product:definition-gate`) with `{ "repo": "<owner/name>",
   "issue": <issue>, "definition_path": "<absolute path of the definition>" }`,
   and write the one JSON object it returns to a temp file, `<verdict.json>`.
   - **`defined`** → stamp it.
   - **`needs-work`** → stamp it too, then relay every finding to the human and
     offer another round of the loop with the findings as `latest_reply`;
     that round ends in a fresh write, which resets `gate`, and runs this step
     again. When the human declines, go on to render: the definition stays not
     Defined.
   - **`cannot-judge`**, or a reply that is not one JSON object with a
     `verdict` → stamp nothing and go no further: report the gate's `summary`,
     or the reply, which names the input it could not read.
3. **Stamp:**

   ```bash
   "<skill-base-dir>/../../scripts/stamp-definition-gate.zsh" --file docs/product/features/<issue>/definition.md --verdict-file <verdict.json>
   ```

   - **exit 0** → render.
   - **exit 3** → the definition fails the validator, so nothing was stamped:
     relay its violations and go no further.
   - **exit 2** → report the stderr and go no further.
4. **Ignore the build output.** When `git check-ignore -q dist/product/` says
   it is not already ignored, add `dist/product/` to the repo's `.gitignore` —
   only that subtree, since a repo may commit its own `dist/`.
5. **Render:**
   `"<skill-base-dir>/../../scripts/render-document.zsh" docs/product/features/<issue>/definition.md`.
   The title comes from the definition's block, so pass no flag. It writes
   `dist/product/definition.pdf` and `dist/product/definition.epub` and prints
   both absolute paths, the PDF first. Every Feature's definition renders to
   those two names, so they hold this Feature's render only until the next
   `/product:define-feature` run replaces them; the same command with an
   earlier Feature's issue number renders that one again.
   - **exit 0** → link the issue.
   - **any other exit** → report the exit code and the renderer's stderr
     verbatim — exit 3 ends with the `brew install pandoc typst` line the human
     needs — and never as success. The Markdown stays written.

**A failure of any of them is reported with its output and never as success.**

## Step 4 — link the issue

The issue only links to the definition: its body carries one link line and no
copy of the content. Read the issue again first, with
`gh issue view <issue> --json body,labels`, since either may have changed since
Step 0: build `<body.md>` from that body and test `needs-definition` against
those labels. When that read fails, report it and edit nothing. Edit it with
the human's `gh` auth:

1. **The link line** is
   `Feature definition: [docs/product/features/<issue>/definition.md](https://github.com/<owner/name>/blob/<default branch>/docs/product/features/<issue>/definition.md)`,
   `<default branch>` read with `gh repo view --json defaultBranchRef`. It
   points at the default branch, where the definition counts once its PR
   merges. When the body already has a line starting `Feature definition:`,
   replace that line; otherwise append the line after a blank line. Write the
   body with `gh issue edit <issue> --body-file <body.md>`, and leave it alone
   when it already holds that exact line.
2. **`needs-definition`.** When the issue carries the `needs-definition` label
   and the gate's stamped verdict is `defined`, remove it with
   `gh issue edit <issue> --remove-label needs-definition`. A `needs-work`
   definition keeps the label: the technical stage's question is not answered
   yet.
3. **The Idea becomes a Feature.** When the issue took the Feature ending of
   *Promoting an Idea*, relabel it `type:feature` there (*The relabel*),
   whatever the gate's verdict: its definition is written, so it is a Feature
   now, Defined or not.

A failed `gh` call is reported with its stderr; the definition file stays
written.

**Groom the issue.** Once this step's edits are done, whether or not one failed,
run `/product:groom-backlog <N>`, `<N>` being the issue's number: the intake
that judges and estimates the issue and writes its grooming facts. A close
verdict it asks about as the sweep does, so nothing closes without the human's
yes. It runs after every session that reached this step: the Feature ending of
an Idea, and an issue that was never an Idea, in create mode, in update mode and
with `--reason`. The Enabler ending runs it too, after its note; the Drop ending
does not. A session that stopped before writing runs none. When intake cannot
run, print one line, `intake skipped: <why>; run /product:groom-backlog <N> later`,
and this skill's own result stands.

## Step 5 — the closing report

- **Both output paths**, the PDF and the ePub, as the renderer printed them,
  and that the next Feature's render replaces them (Step 3).
- **The gate's verdict** and every finding, when it was `needs-work`.
- **The Feature is not Defined yet.** It is Defined only once this definition,
  its gate passing and its hash matching, is on the default branch; the PDF
  cover says DRAFT until the file is committed. After the PR merges,
  `"<skill-base-dir>/../../scripts/feature-defined.zsh" --repo-dir <repo root> --issue <issue>`
  answers whether it is.
- **When the repo has a `mkdocs.yml`**, the closing line says the new page
  `docs/product/features/<issue>/definition.md` needs a nav entry, since a
  strict build fails without one. The skill never edits the site configuration.
- What changed: in create mode the definition written, in update mode the diff,
  and the issue edits made.
- **The intake's result**, an Enabler's included: the verdict and estimate it
  wrote, the close it asked about and the answer, or the line saying it was
  skipped.
- **On an Idea, its ending:** the Feature or Enabler relabel and the type label
  the issue now carries, the Enabler's note, or the drop's close and its
  reason. An Enabler or a drop reports only this: it wrote no definition and
  rendered nothing.

## Guardrails

- **The intelligence is the agent; you are the conductor.** Never author the
  definition yourself; spawn `product:feature-definer`, and judge it only
  through `product:definition-gate`. Never let either write files or GitHub.
- **Product questions only.** Who, why, the use case, acceptance criteria,
  non-functional targets, what is out and, where a protection scheme is found,
  the kinds of information the Feature touches. Never how.
- **Human-approved, working-tree write.** Only after the human approves the
  exact definition, and only to the definition file, the `.gitignore` line, the
  rendered files under `dist/product/`, and the issue's link line and
  `needs-definition` label. On an Idea it also writes the ending the human
  picked: the type label, the Enabler's note or the drop's close. Through
  `/product:groom-backlog <N>` it also writes the issue's grooming facts, and
  closes the issue only on the human's yes. The skill never runs `git commit` or `git push` and
  opens no PR: the change lands through the normal PR flow, which the human
  drives.
- **No charter, no guessing.** With no charter found, Step 0 stops and offers
  `/product:define-charter`.
- **The stamp is the one writer of `gate`.** Never write a verdict into the
  file by hand; a definition the validator rejects is never stamped.
- **One canonical hash.** `prose_sha256` comes from this plugin's
  `prose-hash.zsh`, never hand-rolled, or the validator's `stale-prose` rule
  rejects the file.
- **Ids are stable.** In update mode a criterion or target keeps its id.
- **Kinds of information, where a scheme is found.** A Feature in a repo with a
  protection scheme says which kinds of the assessment it touches, or
  explicitly none, and its definition records the product's rating beside
  them; a kind the assessment does not know stops the Feature. With no scheme
  found nothing of this runs (ARCHITECTURE.md, *A Feature's kinds and the
  product's rating*).
- **One type label.** A promoted Idea never carries two type labels: the
  relabel adds the new one and removes every other in the same call, then
  checks that exactly one is left.
