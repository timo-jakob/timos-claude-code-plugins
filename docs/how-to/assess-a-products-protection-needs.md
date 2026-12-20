# Assess a product's protection needs

An assessment says how much protection one whole product needs, on the scale its owner declared.
`/product:assess-protection-needs`, from the `product` plugin, holds that conversation with you and writes the result
to `docs/product/protection-needs.md`. The agent proposes and challenges; you decide every level that is written. Why
the product is rated as a whole is [Protection needs](../explanation/protection-needs.md).

You need:

- a valid protection scheme that is merged, in this repository's default branch or in the commit a linked
  repository's submodule is at ([Declare a protection scheme](declare-a-protection-scheme.md)). A squash or rebase
  merge gives the scheme a new version, so an assessment made before the merge is stale after it;
- the `product` plugin ([Install and use the plugins](install-and-use-plugins.md)), `yq` and `jq`, and `pandoc` and
  `typst` for the PDF and ePub (`brew install yq jq pandoc typst`);
- someone who can say what would happen to the business if the product's information leaked, was wrong or was gone.

Tablebook, its scale and every level below are invented.

## Run the session

Run it in the repository that holds the product's documents: the product's own repository, or the shared docs
repository of a product that spans several. From a docs repository, name the checkouts the agent should read as
evidence:

```text
/product:assess-protection-needs --evidence ../booking-api --evidence ../web-app
```

1. **The agent proposes.** It reads the charter, the personas, the data models, the API specifications and the
   architecture diagrams, and proposes the kinds of information Tablebook holds, say *K-1 Guest contact details* and
   *K-2 Booking calendar*. Each comes with a level per class, one sentence on what would happen, and the file the
   proposal rests on.
2. **You confirm or correct each level.** "Guest contact details are Serious for Secrecy" is an answer. The list of
   what you have not confirmed yet is shown every round.
3. **You answer its challenges.** It challenges a kind the evidence shows and nobody named, personal data at the
   lowest level, many users' records in one store, and a class no component is said to break. For Tablebook it asks
   whether one leak of the whole guest table is worse than one guest's details. You say yes, so Secrecy is *raised*
   from Serious to Severe, and your reason is written down with it.
4. **You say what each component contributes.** For each class: if this component alone failed or was compromised,
   would the product's need be broken, only degraded, or untouched?
5. **You name the targets already decided.** Tablebook's owner committed to being back within twelve hours in
   issue #12. Uptime is Serious, which tolerates a day, so `PT12H` is strict enough. The agent never proposes a target
   of its own.
6. **You approve the exact text.** Nothing is written while a level, a challenge or a question is open.

The skill then writes the file, validates it and renders it to `dist/product/protection-needs.pdf` and
`dist/product/protection-needs.epub`. It does not commit or push: open a pull request as for any change. A complete
assessment is shown on [Protection contracts](../reference/protection-contracts.md#example).

**A public repository.** An assessment says how to hurt the product. In a public repository the skill says so and
writes only after you explicitly confirm. When the product has a private docs repository, run the session there.

## After the scheme changes

An assessment records the version of the scheme it was made against. When the scheme file changes in a later commit,
the assessment becomes **stale**: every rule may still hold, but the meaning of a level may have moved, and only you
can say whether the rating still fits. Features stop until you do.

1. **Merge the scheme change first.** Its version is the commit that last changed the file, so an uncommitted edit
   changes nothing, and a squash merge gives it a new version. When the scheme lives in a linked repository, the
   change arrives here when the submodule moves to it.
2. **Run `/product:assess-protection-needs` again** in the repository that holds the assessment. It finds the
   assessment, says it is stale and opens it for an update.
3. **Re-confirm the rating, class by class**, against the scheme as it is now. Change what no longer fits. The kinds
   and contributions that stand unchanged are not asked again.
4. **Approve the change entry.** It records the re-confirmation, even when no level changed, and the assessment takes
   the scheme's new version.
5. **Merge the pull request.** A Feature stopped for a stale assessment can go on.

## When the product changes

Run the same command and open with the change: "we now store card numbers", "the scanned booking books are destroyed,
backups included". The agent proposes what to add or re-rate and the entry for the change log. A kind or component
that leaves is marked *retired*, never deleted, and a kind is retired only when the product holds it nowhere any
more, archives and backups included.

## What each Feature stop means

Where a scheme is found, a Feature is checked against the assessment twice. `/product:define-feature` checks the kinds
of information it touches ([Define a Feature](define-a-feature.md)), and `/development:refine-issue` checks the
components its stories change ([Make a Feature ready](make-a-feature-ready.md)), but only for a Feature whose merged
definition names kinds of information. A Feature defined before the scheme existed names none, so its components are
not checked and nothing stops: run `/product:define-feature <N>` on it again and merge the new definition first. A
stop writes no definition and no story. It means the assessment does not cover the work yet, not that the Feature is
wrong.

| The stop | Where | What it means | What to do |
| --- | --- | --- | --- |
| No assessment | both | there is a scheme, but nobody has rated this product | run `/product:assess-protection-needs` |
| A stale assessment | both | the scheme changed after the assessment was made | [re-confirm the rating](#after-the-scheme-changes) |
| An invalid assessment | both | the file breaks a [rule](../reference/protection-contracts.md#the-assessments-rules); the stop repeats the validator's lines | run `/product:assess-protection-needs`, which takes the lines into the session |
| A kind the assessment does not have | both | the Feature brings information nobody has rated, or names a retired kind | assess the new kind; when the kind was rightly retired, correct the Feature's definition instead |
| A component that does not handle a kind | `/development:refine-issue` | a story would put a kind of information into a component the assessment does not list it for, or names a component the assessment does not have as active | decide whether the component should hold it; then assess the component with that kind, or change the Feature |
| A changed contribution | `/development:refine-issue` | a story changes what a component's failure does to the product, say one that only degraded Uptime is now required for it | assess that component's contribution again |
| A submodule that is not initialised | both | a linked repository may hold the scheme or the assessment and cannot be read | run `git submodule update --init`, the line the stop names; the assessment is not at fault |

`/product:define-feature` stops in your session. `/development:refine-issue` runs unattended, so for an assessment
that does not cover the story it comments on the issue:
`technical stage: the protection assessment does not cover this story`, with one bullet per reason.

Merge the updated assessment, then run the command that stopped again. A linked docs repository's assessment reaches
this repository when the submodule moves to the new version. A story that was already refined is stale too once the
assessment changes, and the readiness gate sends it back: run `/development:refine-issue <N>` on it again.

A Feature that touches no kind of information must say so. That passes; saying nothing does not, and
`/product:define-feature` asks until one of the two is settled.

## When the session itself stops

- **No scheme found, or an invalid one**: [declare or correct it](declare-a-protection-scheme.md) first. The skill
  never edits the scheme.
- **The assessment lives in a linked repository**: the skill names it. Run the session there, because a product has
  one assessment.
- **A linked repository is not initialised**: run the `git submodule update --init` line it relays.
- **An `--evidence` directory that cannot be read**: correct the path.
