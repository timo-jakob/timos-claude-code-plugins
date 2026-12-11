# Refinement split — a product stage, then an unattended technical stage

Date: 2026-12-11. Status: draft for maintainer approval. Epic: #3199 (umbrella
project 5). Umbrella:
[`2026-11-18-product-layer-umbrella-design.md`](2026-11-18-product-layer-umbrella-design.md).

## Why

The maintainer is today the only person on the platform: founder, product owner
and architect at once. He wants the product view and the technical view kept
apart anyway, so that he deliberately takes each angle in turn and gets every
angle right. Later these roles may go to different people; the separation must
already sit where a person could take one over, rather than in one blended
conversation that only works because one head holds everything.

Today one tool, `/development:refine-issue`, does both in a single conversation.
Since #2898 it sorts questions into intent, gap and implementation and decides
implementation itself, but it still mixes the product question ("what, for whom,
why") and the technical question ("is this buildable, how big, against what
architecture") in one sitting, with one gate.

## Goals

- A **product stage** in the `product` plugin: a conversation about *what* and
  *why* only, ending in a Feature that is **Defined**.
- A **technical stage** in `development`: takes only a Defined Feature, runs
  unattended by default, and ends in stories that are **Ready**.
- A **two-step readiness gate**: a product gate decides *Defined*, the existing
  readiness gate — narrowed to technical checks — decides *Ready*.
- A "how" that no linked document and no family default answers is a **gap for
  the architect**, never a question to the product owner.
- **Promoting an Idea** starts the product stage.
- The interfaces two already-designed epics need from this one: protection needs
  (#3269) and feature mockups (#3261).

## Non-goals

- Re-defining the open backlog. Old stories are the grooming epic's (#3197) job
  (decided by the maintainer, see *Transition*).
- Changing how implementation, review or approval work (`resolve-issue` after
  Ready, the review loop, the Approver).
- Issue types, issue forms and the board themselves: #3196. This epic only uses
  the type labels and states which status each verdict means.
- Persona reasoning beyond reading the registry: #1266 keeps its own children
  (see *Personas*).

## Anti-goals — failure even if it technically works

- A product conversation that drifts into technical questions, or a technical
  stage that settles a product question by guessing. Either one erases the
  separation this epic exists for.
- A technical stage that asks the product owner a "how".
- A Feature's definition held in two places that can disagree.
- `product` needing `development` installed, or the reverse.
- Ongoing work blocked because enforcement started before the backlog was typed.

## Constraints

- `product` installs without `development` (umbrella, *Where it lives*). Scripts
  both stages need are byte-identical copies under a comparison test, as
  protection needs does.
- Product skills write files and render them; they **do not commit or push**
  (the `define-charter` pattern). A change lands through the normal PR flow.
- Every product document is Markdown in the repo, rendered to PDF and ePub by
  the house renderer (`product/scripts/render-document.zsh`).
- No charter, no guessing: a product skill that needs the charter and finds none
  offers to define it, or, in a repo linking a shared docs repository, says to
  run `/product:define-charter` there.
- Pillars are linked, never restated (`CLAUDE.md`).

## Approaches considered

**Where the product stage lives.** (a) Its own skill, agent and gate in
`product`; (b) a "product mode" of `refine-issue`. **(a), one sensible way**:
(b) makes `product` depend on `development`, against the umbrella, and puts both
hats in one tool again.

**Where a Feature's definition lives.** (1) A machine-readable block in the
issue body, beside today's story spec — no PR, the technical stage can start at
once, but it is not a product document and splits a Feature from its mockups,
which are already files under the product documents. (2) A file in the repo,
one directory per Feature under the product documents, rendered to PDF and ePub,
the issue only linking to it — follows the house rule, keeps a Feature's
documents together with git history, and is what a later product owner reads;
the cost is that every definition and every change to it merges through a PR
before the Feature is Defined. (3) Both, file as source and a copy on the issue
— two sources of truth. **Chosen: (2), by the maintainer.** The PR is where the
product hat signs off.

**How a technical gap reaches the architect.** (A) The story stops, the gap is
filed as its own item for the architect with a proposed change to the target
architecture, and the story resumes once the document is updated; (B) the same
session asks at once, labelled as an architect question. **Chosen: (A), by the
maintainer** — it keeps the angles apart and works unchanged once an architect
exists.

**What happens to already-open stories.** (A) An existing story spec counts as
Defined; (B) each old story gets a short product-stage pass before it is built;
(C) grooming decides per story. **Chosen: (C), by the maintainer**, with the
transition rule below.

## The design

### The two stages at a glance

```text
Idea ──promote──▶ product stage ──▶ Defined ──▶ technical stage ──▶ Ready ──▶ resolve-issue
                  (/product:define-feature,      (refine-issue,
                   human present, what/why)       unattended, how)
                        ▲                               │
                        └──── back to product ◀─────────┤  definition contradicts itself
                                                        │  or the code, or misses a piece
                              architect gap item ◀──────┘  a "how" nothing answers
```

### Which issues take the new path — the transition (maintainer's decision)

Enforcement is tied to the `type:` labels from #3196:

- an issue **with a type** uses the new path below;
- an issue **with no type** is legacy and keeps today's flow (`refine-issue`
  as it is, then `resolve-issue`) until grooming (#3197) types it. Grooming
  then either marks it Defined — writing its definition from the existing
  story spec — or sends it to the product stage.

Nothing is blocked in the meantime, and once grooming has run nothing untyped
remains, so the legacy path ends by itself rather than at a cut-over date.

Per type:

| Type | Product stage | Technical stage | Judged against |
|---|---|---|---|
| Feature | yes | yes | charter and personas; then target architecture |
| Enabler | no — defined with the architect hat | yes | target architecture |
| Bug | no — its `bug-spec/v1` is its definition | yes, as today | the story it breaks |
| Idea | not until promoted | no | nothing |

**(my call)** An Enabler's definition stays on the issue as today: no user sees
it, so it is not a product document, and the technical stage checks it names
the target-architecture clause that calls for it.

### The Feature definition — `feature-definition/v1` (my call on the name)

A file per Feature: `docs/product/features/<issue>/definition.md`, in the repo
where the Feature is filed (a composition repo for a cross-repo Feature — the
same directory the mockups use). Prose for people, plus one fenced
machine-readable block the tools read. Rendered to PDF and ePub.

Fields of the block:

- `issue`, `title`;
- `personas` — registry ids the Feature serves (who);
- `problem` — why, in the user's terms, and the charter clause(s) it serves;
- `use_case` — the scenario, outside-in;
- `acceptance_criteria` — observable behaviour only; no file, module, library or
  wiring named;
- `non_functional` — targets with a measure (latency, availability, accessibility
  level, …), each with its reason;
- `out_of_scope`;
- `extensions` — an object other epics add keys to, each validated by its owner:
  protection needs adds the kinds of information and the product's rating
  (#3269); mockups adds `has_ui` (#3261);
- `gate` — the product gate's verdict, bound to a hash of the prose and block
  (the shared `prose-hash.zsh`), with the charter version it was judged against.

A validator in `product` checks the shape and the hash. **(my call)** The
`extensions` object is the one place other epics extend; adding a top-level
field is a contract change. The validator accepts any key under `extensions`
and checks none of them: each owner validates its own key in its own skill or
gate, so `product` needs no registry and depends on nothing. The protection
and mockup keys are filled in by #3269 and #3261, not here.

The issue body links to the file and carries no copy of its content.
`/product:define-feature` writes that link and its own labels to the issue with
the human's `gh` auth (my call): it is attended, as `refine-issue` is, which
already edits issues this way. It still writes no repo commit.

### The product stage — `/product:define-feature` (my call on the name)

An attended conversation, run by a new `feature-definer` agent in the same
per-turn pattern as `charter-definer` and `persona-definer`: the skill relays,
the agent drafts, the skill owns every write.

- **Input:** a typed Feature issue, or an Idea being promoted. It reads the
  charter and the persona registry; with no charter it stops as the umbrella
  says.
- **Only product questions.** Who, why, the use case, acceptance criteria,
  non-functional targets and what is out. A draft criterion that names an
  implementation is rewritten as behaviour, or moved to a note for the
  technical stage. It never asks "how".
- **Personas.** The agent reasons from the registry's entries for the Feature's
  users and challenges a definition that ignores them. Richer persona reasoning
  (#1266's open children) lands in this agent when those children are built;
  this epic only wires the registry in. **(my call)**
- **Ends** by writing `definition.md`, rendering it, and running the product
  gate. It does not commit or push.
- **Re-entry.** The same skill reopens an existing definition when the technical
  stage sends a Feature back; it starts from the reason given.

### The product gate — Defined

A new agent in `product` (`definition-gate`, my call), a pure judgment that
writes nothing. It checks:

- every field above is present and specific; criteria are testable and
  behavioural;
- the Feature serves a charter clause and does not hit a non-goal;
- the personas named exist in the registry;
- non-functional targets carry a measure;
- the `extensions` checks of the epics that own them (protection needs' stops,
  for example).

Its verdict is stamped into the file's `gate` section. **A Feature is Defined
when a valid `definition.md` with a passing, hash-matching gate section is on
the default branch** — that is, after its PR merged. The board status *Defined*
is derived from exactly that (#3196 wires the board).

### The technical stage — `refine-issue` for typed issues

For a typed issue, `/development:refine-issue` becomes the technical stage:

- **Precondition:** a Feature must be Defined. If not, it stops and points to
  `/product:define-feature`.
- **Reads** the definition at the default branch, the linked target architecture
  and styleguides, and the family's positions.
- **Unattended by default.** Every question it raises is either implementation
  (decided and recorded in "Decisions taken", as #2898 built) or one of the two
  stops below. It asks the product owner nothing.
- **Produces** the stories: surface, dependencies as native `blockedBy`, size and
  splitting, test-case layout, and contradictions with the code. It records, per
  story, the components it changes (needed by #3269) and the mockup location for
  a Feature with a UI (#3261).
- **What a Feature becomes (my call).** A Feature that fits one story keeps its
  own issue as that story. A larger one becomes an epic: the technical stage
  files its stories as native sub-issues. The sub-issues carry no `type:` label
  of their own; a story is on the new path when it is a typed Feature or its
  native parent is one. That is the test `story-readiness` and `refine-issue`
  apply, so a child never needs a definition of its own and never falls onto
  the legacy path.
- **What the story spec holds (my call).** Each story keeps a `story-spec/v1`
  block, so `resolve-issue` and its scripts (`read-story-spec.zsh`,
  `plan-acceptance-tests.zsh`, the test-case spin-out) read what they read
  today and are not changed. Its `acceptance_criteria` are the story's share of
  the Feature's criteria, each carrying the id of the definition criterion it
  implements; its `use_case` and `personas` are copied by reference (the
  definition's path and hash), never re-worded. The definition stays the one
  source: a story criterion that implements no definition criterion, or a
  definition criterion no story implements, is a stop-1 contradiction. The
  block gains one field, `definition` (path and hash) — an additive v1 change
  argued in the contract child.
- **Its modes (my call).** For a typed issue the stage keeps `refine-issue`'s
  `--chained-from` mode (so `resolve-issue` can chain it, as today) and its
  auto-accepted implementation decisions. The human-present question loop, the
  typed park exits and the epic batch approval are not used for typed issues:
  an `intent` question the refiner would have asked becomes stop 1, a `gap`
  question becomes stop 2, and an `implementation` question is decided. They
  all stay in place for untyped (legacy) issues.
- **Stop 1 — back to the product stage.** The definition contradicts itself or
  the code's established behaviour, or misses a piece the stories need. The
  Feature gets a `needs-definition` label (my call) and a comment naming what is
  missing; nothing is guessed.
- **Stop 2 — a gap for the architect.** A "how" that neither the linked documents
  nor a family default answers. Filed as its own issue labelled
  `architecture-gap` (my call), in the repo where the story lives, carrying the
  question and the proposed change to the target architecture (the
  `proposed_doc_change` shape #2901 built). The story gets a native `blockedBy`
  edge to it, so it resumes by the ordinary dependency rule once the gap is
  closed — and a gap closes when the document change has merged. The product
  owner is never asked.

### When a definition changes (my call)

A definition changes only through a PR, like its first version. A validator
check on that PR fails when the `gate` section's hash no longer matches the
content, so an edit made in review must be re-gated with
`/product:define-feature` before it can merge. Once a changed definition is on
the default branch, every story of that Feature not yet merged reads a
mismatched hash, so `story-readiness` rejects it and the technical stage runs
again for it. A story already merged is untouched: changing a shipped Feature
is new work.

### Enablers in the technical stage (my call)

An Enabler is taken as defined when its body names the target-architecture
clause (or change-log entry) that calls for it. One that names none is not a
product problem, so it never goes to the product stage: it is filed as an
`architecture-gap` item like stop 2, asking the architect to ground it or drop
it.

### Across repos (my call)

The umbrella gives the per-repo split of a cross-repo Feature to this project
and the delivery to project 7. This epic files a cross-repo Feature's stories
in its member repos, each linked to the Feature as a native sub-issue with
`blockedBy` edges between them, the API contract change first as its own story.
A member repo's technical stage reads the definition from the composition repo's
default branch through the link the issue carries. The open point the umbrella
names — that native sub-issue and dependency links hold across one owner's
repos, filed by the family's bot — is verified first, as the first step of that
child; until it is, a cross-repo Feature is refused with a pointer to it. A
story's `architecture-gap` item is filed in that story's repo.

### What starts the technical stage (maintainer's decision)

A person does: `/development:resolve-issue` on a Defined Feature chains the
technical stage and then builds, or `/development:refine-issue` runs the stage
alone. "Unattended" means it asks no one, not that it starts itself. Nothing in
this epic fires it automatically, and it is never part of the maintenance
pipeline: new Features are not maintenance.

**Not in this epic — a feature factory (maintainer's direction).** A later piece
of work picks Defined Features up by itself, at any time of day, and drives them
through the technical stage and the build. Which Feature goes next is the
product's decision (the roadmap, umbrella project 6), so the factory never asks
it. What runs in parallel and what in sequence follows from the native
`blockedBy` graph and from source overlap — work that touches largely the same
files is not run in parallel — as `resolve-issue`'s epic flow already orders
children (E2). It overlaps with project 7's product-level conductor, which reads
Ready items from the board; its design settles whether the two are one. Its name
is open.

### The readiness gate — Ready

`story-readiness` keeps its role as the gate before building. For a typed issue
it judges technical readiness only and leaves product questions to the product
gate: it checks the story links a Defined definition whose hash still matches
(a changed definition makes its stories stale), and drops the checks that
duplicate the product gate. For an untyped issue it behaves as today.

### Promoting an Idea

Promoting an Idea (#3196 defines the Idea type and its capture) is
`/product:define-feature` run on the Idea's number (my call). It ends in one of
three: a Feature (the label changes from `type:idea` to `type:feature` and the
definition is written), an Enabler (relabelled, with a note that the architect
defines it — no product definition), or a drop (closed with the reason). This
child is blocked by #3196, and takes its label names from #3196's design; the
`type:feature` / `type:enabler` / `type:bug` / `type:idea` names used here are
the umbrella's and are confirmed there.

## Dependencies

- #3196 (issue types) — the transition rule and Idea promotion need the type
  labels. Children that only add the product side can start before it.
- #3198 (linked documents) — closed; the technical stage reads what it built.
- #3197 (grooming) — not a blocker; it consumes this epic's definition format
  to mark old stories Defined.
- #3269 and #3261 depend on this epic for the definition's `extensions` and the
  technical stage's per-story records.

## Children (draft, to be filed as native sub-issues)

1. Contract: `feature-definition/v1`, its validator, and the Feature directory —
   `ARCHITECTURE.md` and the comparison-tested copies.
2. The product gate agent and the Defined rule.
3. `/product:define-feature` and the `feature-definer` agent. Blocked by 1, 2.
4. The technical stage: `refine-issue` and `story-readiness` for typed issues,
   with the back-to-product stop. Blocked by 1, 2 and #3196.
5. Architect gap routing, and the Enabler grounding check. Blocked by 4.
6. Idea promotion. Blocked by 3 and #3196.
7. The per-repo split of a cross-repo Feature, starting with the cross-repo
   link verification. Blocked by 4.
8. Docs: an explanation page on the two stages and a how-to per stage, linking
   the pillars rather than restating them.

## Left to the builder

- Exact agent prompts, file names inside the Feature directory beyond
  `definition.md`, and the wording of comments and labels' descriptions.
- How the validator and gate share code within `product`.
- The bats coverage, per the repo's usual bar.
