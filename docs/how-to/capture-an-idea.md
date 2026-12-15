# Capture an idea

An idea comes up in a meeting, in a review, on the way home. `/product:capture-idea`, from the `product` plugin, parks
it as an issue in one line, before it is lost. It asks you nothing and judges nothing: an Idea is a thought not yet
analysed, and deciding what it is worth is a later step.

You need the `product` plugin loaded ([Install and use the plugins](install-and-use-plugins.md)) and `gh` signed in to
GitHub. It works with `development` not installed.

## File the idea

In a Claude Code session inside the repository the idea belongs to, run:

```text
/product:capture-idea Let teams export the board as CSV. Finance asked for it twice this quarter.
```

The skill prints the new issue's URL and puts the issue on the repository's board
([Product board](../reference/product-board.md)). To file the idea in another repository, name it:

```text
/product:capture-idea Show a quiet-hours banner during on-call handover. --repo acme/ops-portal
```

You need no checkout of that repository: a new idea is never a `type:feature`, so its board sync reads no checkout.

## What the issue looks like

- **Title**: the text's first sentence, here `Let teams export the board as CSV.` A sentence ends at a `.`, `!` or `?`
  followed by a space or the end of the text, and never runs past the first line. A first sentence longer than 72
  characters is cut to 71 and ends with `…`.
- **Body**: your text, word for word, under a `## Idea` heading.
- **Label**: `type:idea` and nothing else. When the repository has no `type:idea` label yet, the skill creates it with
  the same colour and description bootstrap gives it. A `type:idea` label that already exists is left as it is.

The text is stored exactly as you wrote it. A persona id such as `ops-oncall`, a half-formed thought with no acceptance
criteria, a `$`, a backtick or a quote: all of it is filed literally, and none of it is checked.

## What it does not do

There is no interview, no clarifying question, no readiness gate and no `story-spec/v1` block. That is deliberate:
capturing an idea should cost less than forgetting it. An Idea stays out of the roadmap and out of
`/development:resolve-issue` until someone promotes it into a feature or an enabler, or drops it.

## When it fails

- **Empty text**: nothing is filed, and the skill prints its usage line.
- **A `gh` failure** (not signed in, no access to the repository, the repository not found): nothing more is tried, and
  the skill relays `gh`'s error. Fix the cause and run the same command again.
- **The board cannot be synced** (most often, your `gh` token lacks the `project` scope, or the repository has no board
  yet): the idea is still filed, and the skill prints one warning line saying why. Run
  `gh auth refresh -h github.com -s project` for the first. For the second, bootstrap will create the board (#3622);
  until then, create it by hand as [Product board](../reference/product-board.md) describes.
