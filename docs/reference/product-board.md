# Product board

Each product has one GitHub Project, its board, and every card's Status on it is derived from issue state. Nobody moves
a card by hand. The `product` plugin ships the rule and the script that applies it. The contract is
[`ARCHITECTURE.md`, *Product board*](https://github.com/timo-jakob/timos-claude-code-plugins/blob/main/ARCHITECTURE.md#product-board-3621).

## The board

The board is the open project linked to the repository whose title is `<name> board`, where `<name>` is the
repository's name. When the run itself creates the GitHub repository, bootstrap creates it with
`development/scripts/board/create-board.zsh` (#3622); otherwise, run that script as
[Set up the product board](../how-to/set-up-the-product-board.md) says. Its Status field has six options,
in this order: To analyse, Defined, Ready, In progress, In test and Done. To create the board by hand instead, give
it that title, link it to the repository, and set those six options in that order.

## The rule

`product/scripts/board-status.zsh` reads one JSON object of facts on stdin and prints exactly one status. The first
matching row wins:

| # | When | Status |
| --- | --- | --- |
| 1 | closed as completed; any other close | Done; `archive` |
| 2 | open, with at least one sub-issue and all of them closed, or a merged closing PR | In test |
| 3 | open, with an open closing PR, some sub-issues closed, or a child PR open | In progress |
| 4 | open, with a story-spec/v1 block and no `needs-refinement` label | Ready |
| 5 | an open `type:feature` that is Defined | Defined |
| 6 | anything else | To analyse |

An epic with no sub-issues is never In test by its sub-issues: none closed of none is not all closed, so only a merged
closing PR puts it there. Labels are compared without regard to case.

The facts, every one required:

| Fact | Type | Meaning |
| --- | --- | --- |
| `state` | `"OPEN"` or `"CLOSED"` | the issue's state |
| `state_reason` | string or `null` | the close reason, such as `"COMPLETED"` or `"NOT_PLANNED"` |
| `labels` | array of strings | the label names |
| `closing_pr_open` | boolean | a PR that closes the issue is open |
| `closing_pr_merged` | boolean | a PR that closes the issue has merged |
| `sub_issues_total` | non-negative integer | the number of sub-issues |
| `sub_issues_closed` | non-negative integer | how many of them are closed |
| `child_pr_open` | boolean | a sub-issue has an open closing PR |
| `story_spec` | boolean | the body holds a story-spec/v1 block |
| `defined` | boolean | `feature-defined.zsh` says the Feature is Defined |

It exits 0 when it printed a status, 2 when it is given an argument or stdin is not exactly one object holding every
fact with its type, and 3 when `jq` is missing.

## The sync

```text
product/scripts/sync-board.zsh --repo <owner/name> (--issue <N> | --all) [--repo-dir <dir>]
```

It finds the board, adds a missing open issue, reads the facts with `gh`, asks `feature-defined.zsh` whether an open
`type:feature` is Defined, and sets Status, or archives the item when the rule says `archive`. The Defined check reads
the checkout at `--repo-dir`, which must be a fetched checkout of the repository `--repo` names: the default `.` is
right only when the current directory is that checkout. `/product:capture-idea` passes no `--repo-dir`: it syncs only
the idea it has just filed, which carries `type:idea` alone and so is never checked. It keeps no state, so a card moved
by hand is moved back on the next call. `--all` syncs every open issue and every unarchived item of this repository the
board holds. It prints one line per issue: `#<N> <status>`, `#<N> archive`, or `#<N> not on the board` for a closed
issue the board does not hold. `--repo` is matched without regard to case: the sync takes the repository's own spelling
from GitHub, so the board it looks for is `<name> board` in that spelling.

| Exit | Meaning |
| --- | --- |
| 0 | synced |
| 2 | usage error |
| 3 | the sync cannot complete: a `gh` call failed or gave an answer it cannot read, the issue does not exist, the board has no Status field or no option the rule named, the rule refused the facts, the Defined check could not complete, or `gh`, `jq` or a sibling script is missing |
| 4 | the `gh` token lacks the `project` scope: run `gh auth refresh -h github.com -s project` |
| 5 | no board is linked to the repository: stderr names `create-board.zsh` of the `development` plugin, which creates it, or create it by hand as [The board](#the-board) says |

It uses your own `gh auth` with the `project` scope. Nothing is stored, and no App or workflow token is involved.
`/product:capture-idea` runs it for each Idea it files; a failed sync there is one warning line, and the Idea is still
filed. `/development:refine-issue` and `/development:resolve-issue` run the `development` plugin's copy,
`development/scripts/board/sync-board.zsh`, at each step where they change an issue's state; a failed sync there is one
warning line too, and the refinement or the build goes on.
[Set up the product board](../how-to/set-up-the-product-board.md#what-keeps-it-current) lists each of those steps.
