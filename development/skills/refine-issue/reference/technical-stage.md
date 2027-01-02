# refine-issue — the technical stage for typed issues (#3601)

On-demand reference for `development/skills/refine-issue/SKILL.md`, read when
its *Which path an issue takes (#3601)* section finds the path `feature`,
`feature-story` or `enabler`. It is the second half of the refinement split (epic #3199): the
product owner defined the Feature with `/product:define-feature`, and this stage
turns that definition into ready stories with nobody asked. An Enabler takes
the same stage from its grounding in the target architecture. The issue types
are ARCHITECTURE.md's *Issue types (#3619)*; the definition and Defined are its
*Feature definition contract (`feature-definition/v1`)* and *The gate and
Defined*. This file restates neither.

## Which issues

`issue-path.zsh --json` prints `{path, feature}`. Three paths reach this file:

- **`feature`** — the issue carries `type:feature`. The Feature is the issue
  itself, `feature` is its number.
- **`feature-story`** — the issue's native parent carries `type:feature`. The
  Feature is that parent, `feature` is its number. A story a split filed under
  the Feature in the Feature's own repo is one of these: it carries no type
  label of its own, and it never needs a definition of its own. One filed in
  another repo is `legacy` there, as `issue-path.zsh` follows no parent in
  another repository.
- **`enabler`** — the issue carries `type:enabler` (#3602). It has no product
  stage and no definition: the target architecture is what it is judged
  against, so section 1b's grounding check takes the place of section 1, and
  `feature` is `null`.

`legacy` and `bug` never read this file: Steps 0–7 run on them
exactly as written, in every mode.

Below, `<N>` is the issue being refined and `<F>` the Feature.

Every chained `stopped` this file returns passes its reason through a file
written with the Write tool, as `--reason "$(< <file>)"`, never typed into the
command, as *Chained refinement mode* step 2 does: a question's text can carry
a backtick or a `$`.

## 1. The Defined check — before Step 0's precondition

The check reads the local `origin/HEAD`, and a definition lands only through a
merged PR, so fetch first, from the repo root:

```bash
git -C "$REPO_ROOT" fetch --quiet origin
```

A failed fetch is the exit-3 stop below, never a `missing` verdict. Then run
the check through the development plugin's own copy of the product script,
never the `product` plugin's:

```bash
"<skill-base-dir>/../../scripts/product/feature-defined.zsh" --repo-dir "$REPO_ROOT" --issue <F> \
  > <scratch>/feature-defined.json
```

- **Exit 0** — the Feature is Defined. Keep the printed `path` and `sha256`,
  then read the definition as the default branch holds it, never the working
  tree: `git -C "$REPO_ROOT" show "origin/HEAD:<path>" > <scratch>/definition.md`.
  The `json` block inside its `<details>` is the definition's block.
- **Exit 1** — not Defined. Stop, refine nothing, and post one comment on `<N>`:
  `technical stage: Feature #<F> is not Defined (<reason>). Define it with
  /product:define-feature <F>, then run /development:refine-issue <N> again.`,
  with `<reason>` the printed `reason`. No label changes. A chained run returns
  `stopped` with that text as its reason.
- **Exit 2** — your own malformed call: fix it and re-run once.
- **Exit 3, or a second 2** — the check could not complete. Stop, write nothing
  to GitHub, and report the script's stderr. A chained run returns `stopped`
  with the reason `technical stage tooling stop: <stderr>`.

Every stop in this section runs before any refinement, so it emits no Step 7
record, as an environment stop does.

## 1b. The grounding check — an Enabler (#3602)

An `enabler` runs this in place of section 1. Its definition is the
target-architecture clause or change-log entry that calls for it, which its
body names. The check reads the target architecture, so when Step 0 found a
git work tree, first run Step 1's `init-submodules.zsh` call, with its exit
handling; Step 1 then runs it again and changes nothing. Then read the body and
run the check from the repo root:

```bash
gh issue view <N> --repo "$REPO" --json body -q .body > <scratch>/enabler-body.md
"<skill-base-dir>/scripts/enabler-grounding.zsh" --repo-dir "$REPO_ROOT" --issue <N> \
  --body <scratch>/enabler-body.md > <scratch>/grounding.json
```

- **Exit 0** — grounded: the printed `cites` name the clauses and changes it
  rests on. Go on to section 2.
- **Exit 1** — not grounded. An Enabler that names no clause is not a product
  question, so it never goes to the product stage: write the printed `gap`
  with `jq '.gap' <scratch>/grounding.json > <scratch>/gap-1.json` and take
  **stop 2** with that one gap, which asks the architect to ground the Enabler
  or drop it. Nothing is refined.
- **Exit 2** — your own malformed call: fix it and re-run once.
- **Exit 3, or a second 2** — the check could not complete: handled as
  section 1's exit 3.

A failed `gh issue view` is the exit-3 stop too. The check runs where section 1
does, after Step 0's state check and its `T0` and `REPO_ROOT` stamp and before
its precondition. These stops, exit 1's included, run before any refinement,
but exit 1's stop 2 records Step 7 as stop 2 says, with `ROUNDS=0`,
`RESOLVED=0` and `RAISED=1`: the missing grounding is the one objection raised,
and no refiner call was made.

## 2. No human in the loop

The technical stage asks the product owner nothing, in every mode: a direct
run, an epic walk's child and a chained refinement alike. Step 0 runs as
written. Step 1's stamp reuse and Step 4's stamp run as written: the stamp's
key holds the Feature's Defined `sha256` (ARCHITECTURE.md, *Readiness stamp
contract*), so a re-defined Feature is a miss and the gate runs. On a
`feature-story`, a Step 1 stamp hit is a miss and the gate is spawned: its
coverage check reads the Feature's other stories, which no key covers. Step 2 runs
with these differences, and every one of them overrides the rule it names for
this issue only:

- **A story waiting on a gap is not refined again.** A reworded question has a
  new key, so before the first refiner call, and on an Enabler before section
  1b's check, read `<N>`'s open blockers:

  ```bash
  gh api --paginate "repos/$REPO/issues/<N>/dependencies/blocked_by" \
    --jq '.[] | select(.state == "open" and any(.labels[]; .name == "architecture-gap")) | .number'
  ```

  When it prints a number `<G>`, stop with no refiner call: post nothing, change
  no label, emit no Step 7 record, and report `waits on architecture gap #<G>`,
  which is a chained run's `stopped` reason too. A failed call is handled as
  section 1's exit 3.
- **The refiner gets the definition.** Every `issue-refiner` call carries
  `definition`: `{feature: <F>, path, sha256, block}`, the block being the
  definition's parsed JSON object. *The technical stage* in the refiner's
  prompt says what it does with it. Where section 5b's protection check is
  active, every call also carries `protection`: `{kinds, assessment}`, the
  definition's kinds and the assessment's path that section printed. An Enabler has no definition, so its calls
  carry section 1b's printed `cites` in its place, and the refiner refines it as
  any story whose draft keeps each cited id verbatim.
- **Every question is settled by its kind, never relayed.** Run
  `split-refiner-questions.zsh` as Step 2 says, then route each entry by its
  kind, whichever of `auto` and `ask` holds it:
  - an `implementation` entry in `auto` is taken, and recorded under
    **Decisions taken**;
  - an entry of kind `intent`, or one with the reason `unrequested-scope`,
    takes **stop 1** below: the definition misses a piece the stories need;
  - otherwise an entry of kind `gap` takes **stop 2** below.
  A round holding both takes stop 1 alone: its gaps are raised again once the
  Feature is defined again.
  No `intent` or `gap` answer is auto-accepted on this stage, at any confidence.
  A chained run never returns `questions-pending`, and nothing is relayed to its
  caller.
- **An Enabler has no product stage.** On an `enabler`, an entry that would
  take stop 1 takes stop 2 instead, its missing piece being the architect's,
  and a round holding both takes stop 2 with every entry: its gap file is the
  refiner turn's question object for it with `kind` set to `gap` and a
  `proposed_doc_change` of
  `{"target": "docs/architecture/target-architecture.md", "section": "clauses",
  "wording": <its recommended_answer, else its question>}`.
- **No approval and no park loop.** The approval prompt, the all-auto check,
  the typed parked exit and the epic walk's batch approval do not run. On
  convergence the size check runs as Step 2 says, and a draft it does not stop
  is written back at once: Steps 2.5 and 3, then Steps 4 to 6. An epic walk
  writes a typed child back in phase A, never in the batch. The round cap of
  *Chained refinement mode* step 6 holds in every mode: once `ROUNDS` is at or
  past 3, the run stops with the reason "no convergence within the round cap".
- **No other Step 2 prompt runs either.** Where Step 2 would put a question to
  the human, present the parked exit or relay questions as they are, the stage
  stops instead: a size stop whose split names no children (a `null`
  `proposed_split`, or a child with an empty `files`), a
  `file-split-children.zsh` exit 3, a second `split-refiner-questions.zsh`
  exit 2, and the round cap. Each posts one comment on `<N>`,
  `technical stage: stopped, <reason>`, changes no label and records Step 7 as
  `parked` with `deferred`; a chained run returns `stopped` with that reason.
  What Step 3 already wrote back stays, and Step 6's trail is then posted too.
- **A Feature that fits one story keeps its issue.** It is refined in place,
  its own story, unless all of its work lies in another repo (below).
- **A Feature whose work lies entirely in one other member repo is filed there
  (#4066).** Its `proposed_split` is one child whose `repo` is not `$REPO`,
  and it is filed in that member repo rather than refined in place, with
  `file-cross-repo-stories.zsh` as the cross-repo split below is: one story
  there, a native sub-issue of `<F>`, and `<F>` becomes an `epic`. The stage
  then ends as a cross-repo split with no story in `$REPO` ends. A plan of one
  child in `$REPO` is no split, and the script refuses it before any write.
- **A larger one becomes an epic.** A size-check stop on `<F>` itself whose
  `proposed_split` names its children is filed without asking, as Step 2 says,
  so the children become native sub-issues of `<F>`, each a `feature-story`.
  Each child's body names the definition criteria (`AC-<n>`) it implements.
  Every child is then refined through this file in turn; none needs a
  definition of its own.
- **A cross-repo Feature becomes one story per member repo (#3604).** On
  this stage every `proposed_split` child names its member repo as `repo`,
  and the API-contract change is its own child, marked `contract: true`. A
  converged refiner turn on `<F>` that takes neither stop 1 nor stop 2 and
  whose `proposed_split` names a child outside `$REPO` is filed as a
  size-stop split is, whether or not the size check stops the draft.
  When any child's `repo` is not `$REPO`, or any child carries
  `contract: true`, file the split with `file-cross-repo-stories.zsh` in
  place of `file-split-children.zsh`, from the repo root, with the same plan
  file:

  ```bash
  "<skill-base-dir>/scripts/file-cross-repo-stories.zsh" --feature "$REPO#<F>" --plan <plan.json>
  ```

  It files each story in its own repo as a native sub-issue of `<F>`, the
  contract story first, and makes every story whose `blocked_by` names no
  sibling wait on the contract story through a native `blockedBy` edge. Its
  exits are `file-split-children.zsh`'s, read as Step 2 reads them, with one
  more exit-1 cause: a plan whose stories span repos while the bot's
  cross-repo links are not verified. Its report's `error` then points to the
  recorded verification (`cross-repo-verification.json` beside this file's
  skill, and the result on #3604); relay it, and the stage stops as the
  stops above do, with that `error` as its reason. On exit 0 the walk covers
  only the stories filed in `$REPO`: name every other story in the summary
  as `owner/name#M`, awaiting refinement in its own repo, and never report
  that the epic has no children to refine. A chained run returns `split`
  with the `$REPO` stories only, or, when none was filed in `$REPO`,
  `stopped` with a reason naming every story as `owner/name#M`, while
  Step 7 still records the filed split. Its board sync is Step 2's, for each
  `filed[]` story whose `repo` is `$REPO`, then for `<F>`: a member-repo
  story is not synced from here.
- **A `feature-story` is never split again.** Its children would be sub-issues
  of `<N>`, which is no Feature, and would leave this stage. A size stop on one
  takes the stop above, with the reason `a feature-story stops the size check,
  re-split it at Feature #<F>`.
- **An Enabler is never split on this stage either.** Its children would carry
  no type label and leave the stage ungrounded. A size stop on one takes the
  stop above, with the reason `an Enabler stops the size check, split it into
  Enablers that each name their clause`.

## 3. Stop 1 — back to the product stage

The definition contradicts itself or the code's established behaviour, or
misses a piece the stories need. Nothing is guessed and nothing is written back:

```bash
gh label create needs-definition --color c5def5 \
  --description "Sent back by the technical stage — the Feature definition misses a piece" \
  2>/dev/null || true   # idempotent: ignore "already exists"
gh issue edit <F> --add-label needs-definition
gh issue comment <F> --body-file <scratch>/needs-definition.md
```

The comment begins `technical stage: the definition of #<F> is missing`, then
lists each `intent` or `unrequested-scope` entry as one bullet: its question,
then its rationale. `/product:define-feature <F> --reason "<the comment>"`
reopens the definition from it. When `<N>` is not `<F>`, also post one line on
`<N>`: `technical stage: sent back to the product stage, see #<F>`. A chained
run returns `stopped` with the reason `needs-definition: <the questions,
joined by "; ">`.

## 4. Stop 2 — a gap for the architect

A "how" that neither the linked documents nor a family default answers, or an
Enabler section 1b finds ungrounded. The architect answers it, not the product
owner, and nobody is asked here: each gap becomes its own issue, and the story
waits on it. For each `gap` entry, write the refiner turn's question object for
it as it stands, its `proposed_doc_change` included, to
`<scratch>/gap-<i>.json` with the Write tool (section 1b and the Enabler rule
above write theirs as they say). An entry the split routed as `gap` by its
tie-break, a plain-string question or an object whose `kind` is missing or
unknown, is written as an object holding its `question` with `kind` set to
`gap`, keeping a `proposed_doc_change` it carries and otherwise taking the
Enabler rule's above. Then file it:

```bash
"<skill-base-dir>/scripts/file-architecture-gap.zsh" --repo "$REPO" --story <N> \
  --gap <scratch>/gap-<i>.json
```

It files one issue labelled `architecture-gap` carrying the question and the
proposed document change, and adds the native `blockedBy` edge from `<N>` to
it, so `<N>` resumes by the ordinary dependency rule once the gap issue is
closed. The same question text asked again reuses the open gap issue, so a
re-run with it files nothing new.

- **Exit 0** — `gap_issue` is the gap issue, `reused` whether it was already
  open, and `<N>` is blocked by it.
- **Exit 5** — a partial failure: the issue `gap_issue` was filed or reused,
  but the edge was not added, for the `edge_error` printed. Report it as a
  partial failure, naming `#<gap_issue>`; never file the gap again for it.
- **Exit 2** — your own malformed call: fix it and re-run once.
- **Exit 3, or a second 2** — nothing was filed for that gap: report the
  script's stderr for it.

Then post one comment on `<N>` that begins `technical stage: a gap stops this
story`, with one bullet per `gap` entry: its question and, when present, the
turn's `proposed_doc_change` for that question as
`<target>, under "<section>": <wording>`, then what became of it:
`filed as #<G>`, `reused #<G>`,
`filed as #<G>, but the blocked-by edge was not added: <edge_error>`, or
`not filed: <stderr>`. No label
changes and nothing is written back. A chained run returns `stopped` with the
reason `architecture gap: <the questions, joined by "; ">`.

Both stops emit Step 7's record as `parked` with the park type
`needs-decision`: the decision belongs to someone the stage does not ask, the
product owner for stop 1 and the architect for stop 2. This holds over
*Chained refinement mode* step 10, which records its other stops `deferred`.

## 5. What the story spec carries

The written `story-spec/v1` block is the contract's, plus four optional fields
only this path writes (ARCHITECTURE.md, *Story-spec contract*):

- **`definition`** — `{path, sha256, criteria}`: the definition's path and the
  `sha256` section 1 printed, and `criteria`, which maps each story criterion's
  0-based index in `acceptance_criteria`, as a string, to the `AC-<n>` it
  implements.
- **`components`** — the component slugs the story changes, `[]` when none.
- **`mockup`** — `{path}` of the Feature's mockup directory, for a Feature with
  a UI, else `null`.
- **`protection`** — the story's narrowed protection requirements, written only
  by section 5b (#3275), never by the refiner and never as an acceptance
  criterion.

An Enabler's block carries none of the four: it has no definition.

The refiner proposes the first three, and Step 3 writes them as proposed. `personas`
is copied from the definition as it stands. `use_case` takes the definition's
`actor` and `goal` as they stand and a `data_sketch` the refiner drafts from
its `scenario`, so the block keeps the contract's `{actor, goal, data_sketch}`
shape. The re-gate at Step 4 then judges the trace both ways, as
`story-readiness` says under *Typed issues — the technical stage's gate*.

## 5b. The protection check — a story's components (#3275)

The contract is ARCHITECTURE.md's *A story's components and its protection
requirements*. Every script here is the development plugin's own copy in
`<skill-base-dir>/../../scripts/protection/`, never the `product` plugin's.

**When it is active.** After section 1 has read the definition, take its
block's `extensions.protection.kinds`. The check is active only when that is a
non-empty array of kind ids. A definition with no `protection` key, because no
scheme is found, or with `kinds` `"none"`, is left alone: skip the rest of this
section, run no component check and write no `protection` field. When it is
active, run once, from the repo root, after Step 1 and after section 2's
gap-wait check, before the first refiner call:

```bash
"<skill-base-dir>/../../scripts/protection/protection-requirements.zsh" --repo "$REPO_ROOT" \
  > <scratch>/protection-whole.json
```

- **Exit 0** — keep the printed `assessment.path`: every refiner call carries
  `protection: {kinds, assessment: <that path>}` (section 2).
- **Exit 3** — no scheme is found now, although the definition carries kinds:
  the check is inactive, as above.
- **Exit 4** — a declared submodule is not initialised: handled as section 1's
  exit 3, the stderr naming `git submodule update --init`.
- **Exit 5, 6 or 7** — no assessment, a stale one or an invalid one: take
  **stop 3** with the script's stderr as the reason.
- **Exit 2** — first your own malformed call: fix it and re-run once. A second
  2 is handled as section 1's exit 3.

**After the refiner converges and the size check passes, before Step 2.5.**
Stop 3 so precedes every GitHub write. A draft that is not written back, a
size stop or a filed split, is not checked: each child a split files is checked
when it is refined in turn. Take the
converged `proposed_story_spec.components`. When it is `[]`, the story changes
no component a class depends on: write no `protection` field and go on. The
refiner's `contribution_changes` comes first: when it is non-empty, the story
alters a component's contribution, and the stage takes **stop 3** with one
bullet per entry, naming its `component`, its `class` and its `reason`.
Otherwise check the components, with `<kinds>` and `<components>` joined by
commas:

```bash
"<skill-base-dir>/../../scripts/protection/check-story-components.zsh" --repo "$REPO_ROOT" \
  --components <components> --kinds <kinds>
```

- **Exit 0** — every component handles every kind. Run
  `protection-requirements.zsh --repo "$REPO_ROOT" --components <components>`
  and write its stdout, as printed, into the block's `protection` field. An exit
  other than 0 there is handled as the same exit of the check above.
- **Exit 1** — a component would handle a kind the assessment does not list
  for it, a component is not active in the assessment, or a kind is unknown or
  retired: take **stop 3** with one bullet per stderr line naming a pair, a
  component that is not active, or an unknown or retired kind.
- **Exit 3** — the check is inactive, as above: write no `protection` field.
- **Exit 4, 5, 6 or 7** — handled as the same exit of the first run above.
- **Exit 2** — handled as the same exit of the first run above.

**Stop 3 — back to the protection assessment.** The story touches information,
or changes a component's part in protecting it, that the assessment does not
record. Nothing is guessed and nothing is written back. Post one comment on
`<N>` that begins `technical stage: the protection assessment does not cover
this story`, lists the reason, each component, class and reason, or each pair,
inactive component or unknown or retired kind, as one bullet, and ends
`Re-assess with /product:assess-protection-needs, then run
/development:refine-issue <N> again.` No label changes. A chained run
returns `stopped` with the reason `protection assessment: <the bullets, joined
by "; ">`. Stop 3 emits Step 7's record as `parked` with the park type
`needs-decision`, as stops 1 and 2 do: the decision belongs to whoever owns the
assessment. Taken at the first run, with no refiner call made, it records
`ROUNDS=0`, `RESOLVED=0` and `RAISED` as Step 1 counted it. Section 2's round
cap and Step 7's other records are unchanged.
