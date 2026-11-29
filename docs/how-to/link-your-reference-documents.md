# Link your reference documents

Your platform may keep its reference documents, such as a target architecture,
in a docs repository you control rather than in each code repo.
`/development:bootstrap` can link that repository into a code repo as a pinned
git submodule and tell every Claude session there to read it before a technical
decision. After that, maintenance moves the pin forward by pull request.

The plugin names no docs repository of its own. You supply the repository. Every
URL and name on this page is invented.

## Before you start

- You control the docs repository and can push tags to it.
- The session running bootstrap can reach it: bootstrap never prompts for
  credentials, so a URL that needs a password it does not have counts as
  unreachable.
- Its documents sit at the paths the family looks them up by. A target
  architecture lives at `docs/architecture/target-architecture.md` of the docs
  repository and follows the [target architecture format](../reference/target-architecture.md).

## Tag a version in the docs repository

A code repo is always pinned to a version tag of the docs repository, never to a
branch head. A version tag has the exact form `vX.Y.Z` or `X.Y.Z`, numeric parts
with no leading zeros. Pre-release tags such as `v1.5.0-rc.1` and every other
tag are ignored. In the docs repository:

```bash
git tag v1.4.0
git push origin v1.4.0
```

The newest version tag is the highest by numeric comparison of its three parts,
so `v1.10.0` beats `v1.9.0`. Where `v1.4.0` and `1.4.0` name one version, the
`v` form is used.

## Link it with bootstrap

Pass the repository's URL. It must be absolute: an `https://` URL or a remote of
the form `git@<host>:<path>`.

```text
/development:bootstrap --docs-repo https://example.com/acme/platform-docs.git
```

or

```text
/development:bootstrap --docs-repo git@git.example.com:acme/platform-docs.git
```

Bootstrap never asks for a docs repository: without the flag nothing is linked.
Its plan shows a `Linked docs:` line naming the link and the `CLAUDE.md`
section before anything is written.

## What appears in the repo

If the docs repository's version tags are `v1.3.2` and `v1.4.0`, the bootstrap
pull request carries:

| What | Where |
| --- | --- |
| a `linked-docs/` submodule checked out at the commit of `v1.4.0`, with no `branch` line | `linked-docs/`, `.gitmodules` |
| the key `reference-docs = true` on that submodule's entry, which marks it as a linked docs repository | `.gitmodules` |
| a section `## Linked reference documents`: read the linked documents before a technical decision, follow them where they differ from the family's defaults and cite the clause, never edit a file under the mount, never move a pin by hand | `CLAUDE.md`, appended to an existing file |

The submodule and `.gitmodules` are staged with the rest of bootstrap's files and
land in its one commit. The `.gitmodules` entry then reads:

```ini
[submodule "linked-docs"]
    path = linked-docs
    url = https://example.com/acme/platform-docs.git
    reference-docs = true
```

A re-run of bootstrap on a repo already linked to that URL contacts no remote and
leaves the pin where it is. A repo whose submodule is marked but whose
`CLAUDE.md` lacks the section gets the section offered as a gap to close.

## Initialise it in a fresh clone

A clone does not check submodules out by itself, so `linked-docs/` starts empty.
Initialise it at its pin:

```bash
git submodule update --init
```

Until you do, a step that needs a linked document stops and names this same
line rather than reading the empty mount as "no document".

## How the pin moves

You never move the pin yourself. Tag a new version in the docs repository, and
the next `/development:maintenance` run in the code repo notices that the pin is
behind the newest version tag and opens a pull request that moves it to that
tag. The pull request lists, by id only, the target-architecture changes the new
version adds, so whoever approves it sees what the code repo may now have to
follow. It never copies a word of a linked document.

Maintenance checks a pin only in a repo that has a `docs/architecture/`
directory, the marker the docs topic is composed by. Bootstrap creates it when
it seeds the repo's C4 pages.

**Why not by hand?** The pin is the version of the documents the repo is held
to. Moving it only through a reviewed pull request, and only to a version tag,
keeps that version a deliberate, recorded choice: a decision cites a clause at
the commit the repo pins, and a pin moved by a stray `git submodule update
--remote` would change what every later decision rests on without anyone
approving it.

**A Dependabot pull request that moves the pin is closed, not merged.** If
`.github/dependabot.yml` carries a `gitsubmodule` entry, for a UI styleguide
say, Dependabot may also propose moving `linked-docs/` to the docs repository's
newest commit. Close that pull request: the pin moves to version tags only, and
maintenance opens the pull request that does. A styleguide's Dependabot pull
request is not a linked docs repository's and is merged as before.

## When linking fails

The link fails as a unit and the rest of bootstrap carries on. Nothing is left
behind: no `.gitmodules` entry, no submodule and no `CLAUDE.md` section. The
summary names the URL and the reason:

| Reason | What to do |
| --- | --- |
| the URL is not absolute | pass the full URL; a relative one such as `../platform-docs.git` is refused |
| the URL cannot be reached | check the URL and the session's access to it, then re-run bootstrap |
| the repository has no version tag | tag a version as above, then re-run |
| `linked-docs/` exists and is not a submodule of that URL | move your own `linked-docs/` out of the way, then re-run |

## Next

- [Linked reference documents](../explanation/linked-reference-documents.md):
  which document decides once the link is in place, and what makes a run stop.
- [Target architecture format](../reference/target-architecture.md): how to write
  a target architecture the family can cite.
