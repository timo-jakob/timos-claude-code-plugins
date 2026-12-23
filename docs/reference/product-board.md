# Product board

Each product has one GitHub Project, its board, and every card's Status on it is derived from issue state. Nobody moves
a card by hand. The `product` plugin ships the rule and the script that applies it. The contract is
[`ARCHITECTURE.md`, *Product board*](https://github.com/timo-jakob/timos-claude-code-plugins/blob/main/ARCHITECTURE.md#product-board-3621).

## The board

The board is the open project linked to the repository whose title is `<name> board`, where `<name>` is the
repository's name. When the run itself creates the GitHub repository, bootstrap creates it with
`development/scripts/board/create-board.zsh` (#3622); otherwise, run that script as
[Set up the product board](../how-to/set-up-the-product-board.md) says. The script also creates the Work type, Size
and Lane fields of [Work type, Size and Lane](#work-type-size-and-lane) (#3794). Until #3847, the script still names
the Work type field `Type`. Its Status field has six options, in this order: To analyse, Defined, Ready, In progress,
In test and Done. To create the board by hand instead, give it that title, link it to the repository, and set those
six options in that order.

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
| 3 | the sync cannot complete: a `gh` call failed or gave an answer it cannot read, the issue does not exist, the board has no Status field or no option the rule named, the rule refused the facts, the Defined check could not complete, the grooming facts could not be read, a Work type, Size or Lane field is of another kind or has no option the facts named, or `gh`, `jq` or a sibling script is missing |
| 4 | the `gh` token lacks the `project` scope: run `gh auth refresh -h github.com -s project` |
| 5 | no board is linked to the repository: stderr names `create-board.zsh` of the `development` plugin, which creates it, or create it by hand as [The board](#the-board) says |

It uses your own `gh auth` with the `project` scope. Nothing is stored, and no App or workflow token is involved.
`/product:capture-idea` runs it for each Idea it files; a failed sync there is one warning line, and the Idea is still
filed.

## Work type, Size and Lane

Beside Status the board has three fields, which the sync sets on every call from the issue's `groom/v1` facts, the
facts comment the backlog groomer writes, and from nothing else:

| Field | Kind | Value |
| --- | --- | --- |
| Work type | single-select: Feature, Enabler, Bug, Idea | the facts' `type`: feature, enabler, bug and idea are Feature, Enabler, Bug and Idea |
| Size | single-select: S, M, L, XL | the facts' `estimate.size` |
| Lane | text | the lanes the issue occupies, from the facts' `estimate.touches` |

The board's Lane text field shows the lanes an issue occupies by the rule of *Grooming plan (`groom-plan/v1`)*, derived
from its `groom/v1` facts' `estimate.touches` on every sync: one lane alone, several in `touches.plugins` order joined
by ", ", and empty when the issue has no facts. In a plugin repository (one with `.claude-plugin/marketplace.json`),
an issue that touches this repository has one lane per plugin it names, so one touching `product` and `development`
shows `product, development`; any other issue's lane is its `touches.repo`.

**The clearing rule.** An issue with no facts has all three fields cleared, and a fact that is absent, such as
`type: null`, clears its own field while the others are set, so no field keeps a value its facts no longer support.
A board that lacks any of the three gets it created on the next sync. An archived item's fields are not touched.
Bootstrap's `create-board.zsh` creates the three fields when it creates a board, and reuses any the board already
has, so a re-run never duplicates one. The `development` plugin's copy of the sync is byte-identical to this one, so
the development skills set and clear the three fields with no `product` plugin installed.
