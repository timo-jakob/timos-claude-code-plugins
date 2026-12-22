---
name: capture-idea
description: >
  Park an idea in one line — `/product:capture-idea <text>` files a sentence or
  two as one `type:idea` issue: its first sentence as the title, the text
  verbatim under `## Idea` as the body, and the `type:idea` label (created when
  the repo lacks it). No interview, no question, no readiness gate, no
  story-spec block: an Idea is a thought not yet analysed, and stays invisible
  to the roadmap and to resolve-issue until it is promoted. Defaults to the
  current repository; prints the new issue's URL, then puts the issue on the
  repository's board (a board that cannot be synced is one warning line), and
  ends by running `/product:groom-backlog <N> --no-ask`, the intake that judges
  and estimates the new issue without asking anything.
disable-model-invocation: false
---

You file an **Idea**: a thought someone wants parked before it is lost, not yet
analysed. Filing one is deliberately cheap. The script
`<skill-base-dir>/scripts/capture-idea.zsh` does all of it; you only hand it
the text and report what it prints.

**User input:** the idea's text (a sentence or two), and optionally
`--repo <owner/name>`. Without `--repo` the idea goes to the current
repository.

## What this skill never does

- **It asks nothing.** Not a clarifying question, not a confirmation. The text
  is filed as given, however rough. Capturing judges nothing, and the intake it
  hands off to asks nothing either (Step 3).
- **It spawns no agent** and runs no `story-readiness` gate. The one judge call
  after filing belongs to the intake capture hands off to (Step 3), not to
  capturing.
- **It writes no `story-spec/v1` block** and adds nothing to the text: no
  criteria, no surface, no persona.
- **It validates nothing in the text.** A persona id, a missing acceptance
  criterion or an unknown surface is filed as it stands. Judging the idea
  belongs to the intake capture hands off to (Step 3) and to promoting it, not
  to capturing it.

## Step 1 — write the text to a file

When the text is empty or only whitespace, print the usage line
`/product:capture-idea <text> [--repo <owner/name>]` and stop: nothing is filed.

Otherwise write the text **exactly as the user gave it**, without the
`--repo <owner/name>` pair, with the Write tool to `<scratch>/idea.txt` in the
session's scratch directory. The text never goes through a shell's quoting, so
`$`, backticks, quotes and `;` in it are stored literally and never evaluated.

## Step 2 — file it

```bash
"<skill-base-dir>/scripts/capture-idea.zsh" --text-file <scratch>/idea.txt [--repo <owner/name>]
```

Pass `--repo` only when the user named one. The script's header states the
title rule (the first sentence, cut to 72 characters with `…` when longer),
the body and the label; read it there rather than restating it.

- **Exit 0** — the issue was filed. Print the URL it printed, and nothing else
  of substance but Step 3's one intake line: the idea is parked. The script then syncs the issue onto the
  repository's board with `sync-board.zsh --issue <N>` (#3621). It passes no
  `--repo-dir`: the sync reads that checkout only for an open `type:feature`,
  and the idea carries `type:idea` alone, so `--repo` needs no checkout of the
  repository it names. When that sync
  fails — exit 4, the gh token lacks the `project` scope; exit 5, the
  repository has no board; or any other — the script prints one line
  beginning `warning: the board was not synced:` on stderr and still exits 0.
  Relay that line once, as a warning, and nothing more: the capture succeeded.
  Then go to Step 3.
- **Exit 2** — a usage error; nothing was filed. Relay its first stderr line,
  not the script's own usage line under it. `--repo must be <owner/name>` is
  about the value the user gave: relay it and stop, and never guess or drop the
  repo. Only `cannot read --text-file`, `unknown argument` or `needs a value`
  is your own call: fix it and run it once more.
- **Exit 3** — a `gh` call failed. Relay its stderr line, which names the call,
  and stop. Do not retry: an issue create that failed after the label was
  created leaves only the label behind, which is harmless.

## Step 3 — groom the idea

After an exit 0, take `<N>` from the end of the URL the script printed and run
`/product:groom-backlog <N> --no-ask` for the issue it filed, the intake of one
issue. That intake never asks: it writes `keep` or `refine` facts at once, and
it reports a close verdict in one line with its evidence, left for the next
attended run.

- When `--repo` named a repository other than the session's checkout's, run no
  intake: the charter lookup needs that repository's checkout. Print
  `intake skipped: <owner/name> is not this checkout's repository; run /product:groom-backlog <N> in a checkout of it`.
  The session's repository is
  `gh repo view --json nameWithOwner -q .nameWithOwner`; when that call fails,
  run no intake either, and print
  `intake skipped: the session's repository could not be read; run /product:groom-backlog <N> later`.
- When intake stops without writing, for no charter, a charter it cannot read
  or any other stop, print
  `intake skipped: <why>; run /product:groom-backlog <N> later`.

Either way the idea is filed, and the capture is reported as done.
