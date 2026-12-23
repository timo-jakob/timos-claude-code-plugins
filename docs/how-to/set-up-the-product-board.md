# Set up the product board

Every product has one board: a GitHub Project linked to the repository, where each issue's Status is worked out from
the issue itself ([Product board](../reference/product-board.md)). Bootstrap creates the board in its Step 4 when the
run itself creates the GitHub repository. This page covers running the same script yourself, to set up the board on a
repository that was already on GitHub when bootstrap ran, or to repair one.

## Give `gh` the project scope

The script uses your own `gh` login. A GitHub Project needs the `project` scope, which `gh auth login` does not grant
by default:

```bash
gh auth refresh -h github.com -s project
```

Without that scope the script exits 4 and prints the same command. Bootstrap then prints one warning line naming it,
and finishes the rest of its run without the board.

## Run the command

From a checkout of the repository, with the `development` plugin installed:

```bash
"<development-plugin-dir>/scripts/board/create-board.zsh" --repo acme/widgets
```

`<development-plugin-dir>` is the installed `development` plugin's directory. `--repo-dir <dir>` names the checkout that
the sync reads to decide whether a Feature is Defined. It defaults to `.`. The sync reads that checkout's
`origin/HEAD`, so run `git fetch origin` there first. When `origin/HEAD` is not set and the repository has an open
`type:feature` issue, the sync fails, its message names `git remote set-head origin --auto`, and the script exits 3.

The script does five things, in order:

1. It looks for an open project titled `widgets board` that is linked to `acme/widgets`. When there is none, it creates
   one under `acme` and links it to the repository.
2. It sets the Status field's options to To analyse, Defined, Ready, In progress, In test and Done, in that order. An
   existing option with the same name, ignoring case, keeps its identity, so cards already showing it keep it. Any other
   option is removed.
3. It creates each of the Work type, Size and Lane fields the project lacks: Work type with the options Feature,
   Enabler, Bug and Idea, Size with S, M, L and XL, and Lane as a text field. A field you already have is kept as it is.
   Until #3847, the script still names the Work type field `Type`.
4. It creates each view the project lacks, and sets its filter.
5. It runs `sync-board.zsh --all`, which puts every open issue on the board and sets each card's Status.

Each step prints one line: `project created widgets board` or `project present widgets board`; `status options set` or
`status options present`; for each field `field created <name>` or `field present <name>`; and for each view
`view created <name>`, `view filter set <name>` or `view present <name>`. The sync's own lines follow, one per issue.
Running it again creates nothing twice. A view you already have is left alone, unless its filter is empty: then the
script sets the filter.

## What each view shows

| View | Layout | Filter | Shows |
| --- | --- | --- | --- |
| Ideas inbox | table | `is:open label:"type:idea"` | the open Ideas, waiting to be promoted or dropped |
| Backlog | board | `is:open -label:"type:idea"` | every other open issue, in Status columns |
| Epics | board | `is:open label:epic` | the open epics, in Status columns |

The script cannot set a board view's grouping or its column field, because the GitHub API does not offer either. A new
board view takes GitHub's default columns. If Backlog or Epics does not show the six Status columns, open the view's
menu and set **Column by** to **Status**.

## What keeps it current

Once the board exists, the development skills sync an issue's card at the steps listed here.
Each sync runs the development plugin's `scripts/board/sync-board.zsh --repo <owner/name> --issue <N>`, so the product
plugin need not be installed. `/development:refine-issue` syncs:

- the issue, after its Step 3 write-back;
- the issue, after it applies or removes `needs-refinement`;
- after a split, each child it filed, then the parent.

`/development:resolve-issue` syncs:

- the issue, after the readiness gate applies `needs-refinement` to it;
- each unready child, after the epic pre-flight applies `needs-refinement` to it;
- the issue, after its PR opens, and again after the run sees the PR merged;
- in an epic walk, the child and then its parent epic, after the child's PR opens and again after the child closes;
- the epic, after E5 closes it, and in a tree walk each inner node and then its direct parent, after the node closes.

A sync that fails never stops the run. Without the `project` scope the skill prints one warning line naming
`gh auth refresh -h github.com -s project`. With no board linked to the repository it prints one warning line telling
you to create the board, as above. Any other failure prints one warning line with the script's error. The next sync
puts the card right, since each one works the card out again from the issue.

## When it fails

| Exit | Meaning |
| --- | --- |
| 0 | the board exists, has its options, fields and views, and was synced |
| 2 | usage error |
| 3 | a `gh` call failed or gave an answer the script cannot read, the project has no Status field, a Work type, Size or Lane field it already has is of another kind, an option, field or view read back from GitHub does not match, the sync failed, or `gh`, `jq` or `sync-board.zsh` is missing |
| 4 | the `gh` token lacks the `project` scope: run `gh auth refresh -h github.com -s project` |

The script changes only the project it finds or creates. Linking the other repositories of a multi-repository product
to the board is not covered here.
