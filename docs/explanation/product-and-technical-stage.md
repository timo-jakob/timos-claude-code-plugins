# The product stage and the technical stage

A Feature reaches the build in two stages. The **product stage** decides *what* the Feature is and *why* it exists,
and ends with the Feature **Defined**. The **technical stage** decides *how* it is built, and ends with its stories
**Ready**. Each stage has its own tool, its own gate and its own person to ask, and they meet at one file: the
Feature's definition. This page explains why the line is drawn there. The steps are in
[Define a Feature](../how-to/define-a-feature.md) and [Make a Feature ready](../how-to/make-a-feature-ready.md), and
the file in [Feature definition format](../reference/feature-definition.md).

```text
Idea ──promote──▶ product stage ──▶ Defined ──▶ technical stage ──▶ Ready ──▶ resolve-issue
                  /product:define-feature        /development:refine-issue
                  a person present: what, why    nobody asked: how
                        ▲                               │
                        └──── needs-definition ◀────────┤  the definition contradicts itself or misses a piece
                                                        │
                              architecture-gap ◀────────┘  a "how" nothing answers
```

## Two hats {#two-hats}

The same person may well wear both hats today, as founder, product owner and architect at once. The split keeps the
angles apart anyway, so each is taken deliberately and in turn rather than blended into one conversation that only
works because one head holds everything. It also puts the seam where a second person can later take one hat over.

- **The product hat** is worn in `/product:define-feature`, in the `product` plugin. It asks who the Feature is
  for, why, the use case, the acceptance criteria, the non-functional targets and what is out, and nothing else. A
  criterion that names an implementation is rewritten as behaviour a user can observe. The product gate, the
  `definition-gate` agent, judges the result against the charter and the persona registry.
- **The technical hat** is worn in `/development:refine-issue`, in the `development` plugin. It reads the Defined
  definition, the target architecture and the family's positions, and writes the stories. The readiness gate,
  narrowed to technical checks, judges each story, and checks that every story criterion traces to a definition
  criterion and, for a Feature whose stories are all in one repository, that every definition criterion is
  implemented by some story.

The two plugins install independently: `product` works without `development`, and the reverse. The scripts both
stages need ship in each as byte-identical copies.

**The definition is a file, not an issue body.** It lives at `docs/product/features/<issue>/definition.md`, beside
the Feature's other product documents, and the issue only links to it. So it has one source, and it changes only
through a pull request: the review of that pull request is where the product hat signs off, and a Feature is Defined
only once its definition, gate passing and hash matching, is on the default branch. A definition edited after its
gate ran is not Defined, and the stories built from an older version go stale.

## Why the technical stage never asks the product owner {#never-asks}

By the time the technical stage runs, every question it may raise has an owner, and the product owner is the owner
of none of them:

- **An implementation question** has an answer in the target architecture, a linked styleguide or a family
  position, so the stage decides it and records it under Decisions taken. That is what the family's
  [Never asks "how"](philosophy.md#pillar-2) pillar asks of it.
- **A product question** means the definition is incomplete or contradicts itself. Answering it in the technical
  stage would settle a product decision by guessing, outside the product stage's gate, and leave the definition
  wrong for every other story. So the stage sends the Feature back, labelled `needs-definition`, with the missing
  piece named. The product stage reopens the definition from that comment, as
  [Unclear requirements are refined with AI guidance](philosophy.md#pillar-4) says it should be.
- **A "how" nothing answers** is a gap in the target architecture. That is the architect's to close, not the product
  owner's, so it is filed as its own `architecture-gap` issue with a proposed change to the document, and the story
  waits on it through a native `blockedBy` edge. The story resumes by the ordinary dependency rule once the gap
  closes, whoever the architect is by then.

Because no branch of the stage needs a person present, it runs unattended in every mode, as
[An automated state machine](philosophy.md#pillar-3) describes. "Unattended" means it asks no one, not that it starts
itself: a person still starts it, with `/development:refine-issue` or by building with `/development:resolve-issue`.

## Which issues take the new path: the transition rule {#transition}

The new path is tied to the issue types. A Feature, a story under one and an Enabler take it. Every other issue keeps
today's flow, refine-issue as it always ran and then resolve-issue, unchanged: a Bug, an Idea, and an issue with
**no type**, which is legacy.

| Type | Product stage | Technical stage | Judged against |
| --- | --- | --- | --- |
| Feature (`type:feature`) | yes | yes | the charter and personas, then the target architecture |
| a story whose native parent is a Feature in the same repository | no, the Feature's definition covers it | yes | the Feature's definition |
| Enabler (`type:enabler`) | no, the architect defines it | yes | the target-architecture clause it names |
| Bug (`type:bug`) | no, its `bug-spec/v1` is its definition | today's flow | the story it breaks |
| Idea (`type:idea`) | not until promoted | today's flow | as an untyped issue |

The technical stage follows a native parent only within one repository. A story of a cross-repo Feature that is filed
in another repository carries no type there, so it keeps today's flow in that repository, with no trace to the
definition.

The rule exists so that ongoing work is never blocked because the new path started before the backlog was typed.
Old stories are not re-defined wholesale: backlog grooming
([#3197](https://github.com/timo-jakob/timos-claude-code-plugins/issues/3197)) types each one and either marks it
Defined, writing its definition from the story it already has, or sends it to the product stage. Once grooming has
run, nothing untyped remains, so the legacy path ends by itself rather than at a cut-over date.

## Where the feature factory sits {#feature-factory}

Today a person starts each Feature's technical stage and build. The **feature factory** is later work, not built
yet: it would pick Defined Features up by itself, at any time of day, and drive each through the technical stage and
the build ([#3607](https://github.com/timo-jakob/timos-claude-code-plugins/issues/3607)). It sits after the product
stage and around the technical stage, never before them:

- **Which Feature goes next** is the product's decision, taken in the roadmap
  ([#3200](https://github.com/timo-jakob/timos-claude-code-plugins/issues/3200)), so the factory never asks it.
- **What runs in parallel and what in sequence** follows from the native `blockedBy` graph and from source overlap,
  as resolve-issue's epic flow already orders an epic's children.
- **It starts from Defined only.** It never defines a Feature and never wears the product hat: a Feature the
  technical stage sends back waits for the product stage like any other.

Until a check runs on every pull request in a target repository
([#3606](https://github.com/timo-jakob/timos-claude-code-plugins/issues/3606)), a definition edited in review still
never counts as Defined: the Defined check compares the hash itself.

Where both stages sit in the family's longer path from intent to operation is [The delivery loop](delivery-loop.md).
