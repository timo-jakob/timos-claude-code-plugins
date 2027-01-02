# Make a Feature ready

Once a Feature is Defined ([Define a Feature](define-a-feature.md)), the technical stage turns its definition into
stories that are ready to build: their surface, dependencies, size and test layout. It is
`/development:refine-issue`, from the `development` plugin, run on a typed issue. It runs unattended: it asks no one,
and the product owner least of all. Why is [The product stage and the technical stage](../explanation/product-and-technical-stage.md).

You need the `development` plugin loaded and `gh` signed in. The Feature's definition must be merged on the default
branch: the stage reads it there, never from your working tree.

## Run the technical stage

At the repository root, name the Feature's issue:

```text
/development:refine-issue 14
```

Or let the build chain it: `/development:resolve-issue 14` runs the technical stage first and then builds what it
made ready. Nothing starts the stage by itself.

The stage takes this path for an issue labelled `type:feature`, for a story whose native parent is one in the same
repository, and for an issue labelled `type:enabler`. Every other issue, an untyped one included, takes refine-issue's
usual flow, unchanged.

## What it does

1. **Checks the Feature is Defined.** It fetches `origin` and runs the Defined check on the default branch. A Feature
   that is not Defined stops the stage with one comment naming the reason and the `/product:define-feature` command
   to run.
2. **Refines from the definition.** Every question it raises is settled by its kind, and none is put to a person:
   - an *implementation* question, a "how" the target architecture, the linked styleguides or a family default
     answers, is decided and recorded under **Decisions taken**;
   - an *intent* question, something the definition contradicts or leaves out, sends the Feature back to the product
     stage (below);
   - a *gap* question, a "how" nothing answers, goes to the architect (below).
3. **Writes the stories.**
   - A Feature that fits one story keeps its own issue, refined in place, unless all of its work lies in one other
     member repository: then its one story is filed there, a native sub-issue of the Feature.
   - A larger one becomes an epic: its stories are filed as native sub-issues of the Feature, with native
     `blockedBy` edges, and each names the definition criteria (`AC-<n>`) it implements. They need no type label and
     no definition of their own.
   - A Feature whose stories span repositories gets one story per member repository, the API-contract change first,
     each a native sub-issue of the Feature. This run refines only the stories in this repository. A story filed in
     another repository is named in the summary and is refined there with refine-issue's usual flow, with no trace to
     the definition: the stage follows a native parent only within one repository.
4. **Re-gates each story in this repository.** The readiness gate checks that the story's `story-spec/v1` block
   links the definition whose hash still matches, that every story criterion traces to an `AC-<n>`, and that every
   `AC-<n>` is implemented by some story of the Feature. For a Feature with a story in another repository, this last
   check is not judged: check by hand that every `AC-<n>` has a story.

Then build each ready story with `/development:resolve-issue`, as any other.

## When it sends the Feature back

The definition contradicts itself or the code's established behaviour, or misses a piece the stories need. The stage
guesses nothing: it labels the Feature `needs-definition` and comments
`technical stage: the definition of #14 is missing`, one bullet per missing piece. Reopen the definition with that
comment as the reason:

```text
/product:define-feature 14 --reason "<the comment>"
```

Merge the new version, then run the technical stage again.

## When it stops on an architecture gap

A "how" that neither the linked documents nor a family default answers is the architect's, so the stage files it as
its own issue labelled `architecture-gap`, carrying the question and a proposed change to the target architecture.
The story gets a native `blockedBy` edge to it and a comment `technical stage: a gap stops this story`. Answer the gap
by merging the document change and closing the gap issue: the story then resumes by the ordinary dependency rule.
Until then, a re-run of the stage on that story reports `waits on architecture gap #<G>` and does nothing more. The
same question asked again reuses the open gap issue.

## An Enabler

An Enabler has no product definition. Its body names the target-architecture clause (`TA-<n>`) or change-log entry
(`TC-<yyyy>-<mm>-<n>`) that calls for it, and the stage checks that it does. One that names none is filed as an
`architecture-gap` asking the architect to ground it or drop it; it never goes to the product stage.

## When the definition changes later

A changed definition lands through a pull request, re-gated, like its first version. Once it is on the default
branch, every story of the Feature in this repository not yet merged carries the old hash, so the readiness gate
rejects it as stale: run the technical stage again on each such story (`/development:refine-issue <story>`); on the
Feature's own number a split Feature is walked as an epic, which only visits stories labelled `needs-refinement`. A
story in another repository carries no hash and is not rejected: refine it again there by hand. A story already
merged is untouched; changing a shipped Feature is new work.
