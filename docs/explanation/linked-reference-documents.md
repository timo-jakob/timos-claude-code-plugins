# Linked reference documents

A code repo can be built against reference documents its owner keeps elsewhere:
a target architecture, say, in a docs repository shared by every repo of a
platform. Linking that repository
([Link your reference documents](../how-to/link-your-reference-documents.md))
changes which document decides a technical question, pins the version the
decision is read from, and adds a few ways a run can stop that the repo owner
fixes. This page explains each.

## Which document decides

The plugin family carries its own positions, such as gRPC between services or
Gradle with the Kotlin DSL. They are the **default**. A repo's reference
documents are not overruled by them: **where the two differ, the linked documents
win**.

For an `implementation` question, the kind Claude decides rather than asks about
([Never asks "how"](philosophy.md#pillar-2)), the target architecture's
**active clauses come first**, ahead of the family's positions and of established
practice. A retired clause decides nothing. A difference between a clause and a
position is not a gap to ask the human about: the clause decides.

The exact order, what still counts as a gap, and how each consumer finds the
file are stated once, in
[*Which document decides* in ARCHITECTURE.md](https://github.com/timo-jakob/timos-claude-code-plugins/blob/main/ARCHITECTURE.md#which-document-decides).
This page does not restate them.

A target architecture decides wherever the lookup finds it. The repo's own
`docs/architecture/target-architecture.md` comes first; without one, the first
submodule declared in `.gitmodules` that holds the file at the same relative
path is used, marked `reference-docs` or not. A repo with no target
architecture anywhere decides exactly as it did before.

## The pinned version

A linked document is read at its **pinned version**: the commit the code repo
records for the submodule (the gitlink in `HEAD`), not whatever happens to be
checked out in the mount. Two clones of the same commit of the code repo
therefore read the same clauses, and the documents a decision rests on change
only when a reviewed pull request moves the pin to a newer version tag.

That is also why the pin never moves by hand, and why a Dependabot pull request
that moves it is closed rather than merged: a pin is a recorded choice of
version, and maintenance moves it to version tags only, naming the
target-architecture changes the move crosses.

## What a decision records

When Claude decides a question instead of asking it, it adds an entry to the
**Decisions taken** list in the issue or pull request body. An entry that rests
on a target-architecture clause names **the clause id and where it was read**,
and never quotes the clause's text:

- `TA-2 (linked-docs @ 3f9c2a1)` for a clause read from a linked docs
  repository, at the short commit of its pin;
- `TA-2 (docs/architecture/target-architecture.md)` for the repo's own file,
  which has no pin.

The reader follows the id to the clause, at the version the decision was taken
against.

## When a run stops, and how you fix it

Only "there is no target architecture" lets a run carry on as before. Any other
outcome that is not a found, valid file stops the run cleanly and repeats the
script's message: the run never guesses that a document it could not read is
absent. Three of these stops are ones a repo owner causes and fixes:

| The stop | Its fix |
| --- | --- |
| a submodule declared in `.gitmodules` is not initialised: its mount is missing or empty, as in a fresh clone | `git submodule update --init`, the line the stop names |
| a linked repository is checked out at a commit other than its pin | `git submodule update --init` puts it back at the pin; if a different pin is staged, unstage it first with `git restore --staged -- linked-docs`. A pin moves only through the pull request maintenance opens |
| the target architecture is rejected by the validator | fix each violation the validator prints, by its rule name ([Target architecture format](../reference/target-architecture.md)). For the repo's own file, commit the fix in the repo. For a file in a linked docs repository, commit the fix there and tag a new version: the stop clears when the pull request maintenance then opens to move the pin is merged ([How the pin moves](../how-to/link-your-reference-documents.md#how-the-pin-moves)), never by updating the mount by hand |

The other stops are usage errors and internal failures, which a repo owner does
not fix in their repo. The full list of exits is in
[*Which document decides* in ARCHITECTURE.md](https://github.com/timo-jakob/timos-claude-code-plugins/blob/main/ARCHITECTURE.md#which-document-decides).

## Nothing is copied out

A linked document stays in its own repository. Nothing from it is copied into a
maintenance finding, a pull request or an issue: they carry clause and change
ids, tags, commits and paths only. A reader who needs the words follows the id
into the docs repository, at the pinned version, with whatever access that
repository grants them.
