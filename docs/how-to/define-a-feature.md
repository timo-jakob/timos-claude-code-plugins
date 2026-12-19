# Define a Feature

A Feature is something a user can see or do. Before anyone builds it, the product owner defines it:
who it is for, why it exists, the use case, the acceptance criteria, the non-functional targets and what is out.
`/product:define-feature`, from the `product` plugin, holds that conversation with you and writes the result as
the Feature's definition, `docs/product/features/<issue>/definition.md`. It asks you only product questions, never
how the Feature is built. Why the two are kept apart is
[The product stage and the technical stage](../explanation/product-and-technical-stage.md).

You need:

- the `product` plugin loaded ([Install and use the plugins](install-and-use-plugins.md)) and `gh` signed in;
- a charter at `docs/product/charter.md` ([Write and send your product charter](write-and-send-your-product-charter.md))
  and a persona registry at `docs/personas.md`, in this repository or in a linked docs repository;
- the Feature's issue, labelled `type:feature`, or an Idea (`type:idea`) you want to promote;
- `pandoc` and `typst` for the PDF and ePub (`brew install pandoc typst`).

## Run the conversation

In a Claude Code session at the repository root, name the Feature's issue:

```text
/product:define-feature 14
```

The `feature-definer` agent drafts the definition from the issue, the charter and the persona registry, and asks
what it cannot read from them. Every question is about one of six topics: who, why, the use case, the acceptance
criteria, the non-functional targets, and what is out. When you write a criterion that names an implementation,
say "store the slots in Postgres", it rewrites it as behaviour a user can observe and tells you so.

When it has no question left, it shows you the whole draft. Nothing is written until you approve that exact text;
ask for changes instead and it goes round again.

## What it writes

Once you approve, the skill:

1. writes `docs/product/features/14/definition.md`: your prose, plus a machine-readable `feature-definition/v1` block
   ([Feature definition format](../reference/feature-definition.md));
2. checks it with `validate-feature-definition.zsh`, and stops on any violation, which it reports line by line;
3. runs the product gate, the `definition-gate` agent, and stamps its verdict into the file's `gate` section;
4. renders the definition to `dist/product/definition.pdf` and `dist/product/definition.epub`, adding
   `dist/product/` to `.gitignore` when it is not ignored yet;
5. adds one line to the issue body, `Feature definition: [docs/product/features/14/definition.md](…)`, linking the
   file on the default branch. The issue carries no copy of the definition.

A `needs-work` verdict comes with its findings. You get another round with the findings as your reply, or you stop,
and the definition stays not Defined.

## Make it Defined

The skill never commits or pushes. Commit the definition, open a pull request and merge it as you would any change:
the review of that pull request is where the product hat signs off. When the repository builds a docs site with
`mkdocs.yml`, add the new page to its `nav:` in that pull request; the skill never edits the site configuration.
**A Feature is Defined only once its definition,
gate passing and hash matching, is on the default branch.** An edit made after the gate ran, in review or later,
breaks the hash, so run `/product:define-feature 14` again before merging. After the merge, check it with the
`product` plugin's Defined check, from the repository root (`<product plugin>` is the plugin's install directory):

```bash
git fetch origin
<product plugin>/scripts/feature-defined.zsh --repo-dir . --issue 14
```

It reads your clone's copy of the default branch (`origin/HEAD`), never your working tree, so fetch first. It prints
`{"defined":true,…}` and exits 0, or names why not: `missing`, `invalid`, `not-gated`, `stale-gate` or `needs-work`.

The Feature is now ready for the technical stage: [Make a Feature ready](make-a-feature-ready.md).

## When the technical stage sends it back

When the technical stage finds the definition misses a piece, it labels the Feature `needs-definition` and comments
what is missing. Reopen the definition from that comment:

```text
/product:define-feature 14 --reason "technical stage: the definition of #14 is missing …"
```

The agent starts from the reason. A `defined` verdict on the new version removes `needs-definition`.

## Promote an Idea

Run the skill on a `type:idea` issue ([Capture an idea](capture-an-idea.md)) and it first asks you what the Idea is:

- **a Feature**: the conversation above runs, and the issue is relabelled `type:feature` once its definition is
  written;
- **an Enabler**: work no user sees. It gets no product definition. The issue is relabelled `type:enabler`, with a
  note that the architect defines it by naming the target-architecture clause that calls for it;
- **a drop**: it asks for your reason, posts it and closes the issue as not planned.

## When it stops

- **No charter**: it writes nothing and offers `/product:define-charter`. A Feature is defined against the charter,
  never against a guess.
- **No persona registry, or a user the registry does not have**: it writes nothing and points to
  `/product:define-personas`.
- **An `enabler` or `bug` issue**: it writes nothing. An Enabler is defined by the architect, and a bug's
  `bug-spec/v1` is its definition.
- **A linked docs repository that is not initialised**: it relays the `git submodule update --init` line to run.
