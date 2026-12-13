# See where a chain run stands

A `/development:resolve-issue` run that a human starts is a chain: the named
issue, its blockers, an epic's children and the follow-ups filed along the way,
each built one after the other. In a long chain the most common question is
"where are we?", and the answer is spread over the chain queue, each review
round's files, the gate's log and the PR checks. `/development:chain-status`
reads them all and prints one report.

It only reads. It writes no file, and every call it makes to GitHub is a read,
so you can run it as often as you like, from a second terminal, while the run
goes on.

## Ask for the report

From the root of the repository the run works on:

```text
/development:chain-status
```

With no argument it reports the chain in progress: of the chain queues that
still have work left, the one changed most recently. To pick a chain, give the
number of an issue in its queue: the issue the run was started on, such as the
epic, one of its blockers or a follow-up:

```text
/development:chain-status 3550
```

That reports the chain whose queue names #3550. An epic's children are not in
the queue, so a child's number reports that child's own run only: its round and
phase, the PRs that close it and what waits on you for it, without its
siblings. An issue in no queue is reported the same way.

It reads the run files of the repository you run it in, under
`$HOME/.claude/resolve-issue/<repo-slug>/`, and that repository's PRs. In a
private product repo it reports that repo's run, never the plugin repo's.

## Read the report

For a chain on epic #3550 whose child #3549 is in its second review round,
waiting on the test gate:

```text
Chain run #3550 in acme/widget

Queue:
  #3550, the named issue (an epic): in progress
    #3546: merged
    #3549: in progress
    #3545: queued
    #3548: queued

In progress:
  #3549 round 2: gate 412/1630, heartbeat 20 s ago, 3 blockers

Pull requests:
  PR #3581 for #3549: checks green — 1 pass, 1 neutral (approver-gate cancelled); review required

Waiting on you: approval of PR #3581.
```

**Queue** lists the chain's entries. An epic's children are each one of:

| State | What it means |
| ----- | ------------- |
| merged | Its queue entry is done, or the issue was closed as completed. |
| skipped | The issue was closed as not planned, or as a duplicate. |
| in progress | It is open, and its run has started. A child sent back for refinement also reads in progress (being refined): the chain refines it by itself. |
| queued | It is open, and nothing has started on it yet. |

A child that is itself an epic reads `(an epic)`, and its own children are
listed below it, one level further in, however deep the epic goes. A closed
one reads `closed`, and its children are not listed.

**In progress** names the round and the phase of each child being built:

| Phase | What it means |
| ----- | ------------- |
| building | The change is being written; no review round has started. |
| panel | The reviewers are reading the change. |
| gate | The reviewers are done and the whole test suite is still running. |
| decide, risk | The round is settling questions the reviewers raised, then weighing their risk. |
| consolidate | The round's findings are being merged into one list. |
| fix | The findings are being fixed. |
| between rounds | The round has finished and the next has not started. |
| converged | The review is done; a PR follows. |
| stopped | The run stopped cleanly and kept its state for a resume. |

Beside the phase it shows how many of the gate's tests are done out of the
total and how long ago the gate last showed progress. A gate silent for longer
than its threshold reads `the gate looks stalled`. The blocker count is the
last finished round's.

**Pull requests** lists the run's open PRs. Their checks read `green`,
`pending` or `failing`, by the same rule this repo's CI uses: pending while any
check is still running, otherwise green when no check failed. A cancelled check
is shown as neutral, never as a failure. If GitHub cannot be read, the section
says `PR state unavailable:` and why, and the rest of the report still prints.
When any GitHub read fails (an epic's children, a child's state, the PR list
or a PR's checks), the report never says plainly that nothing is happening.
The last line ends `(could not check: …)`, naming what it could not read, and
reads `Waiting on you: nothing that could be checked (could not check: …).` in
place of `Waiting on you: nothing.` An empty **In progress** section likewise
reads `nothing that could be checked is being built` when an epic's children
could not all be read.

**The last line** always starts `Waiting on you:`. It names only three kinds of
thing: an open decision a review round raised that nobody has answered yet, a
clean stop that waits for your `--resume`, and a PR whose checks are green and
which waits for your approval. With none of them, and every read
successful, it reads `Waiting on you: nothing.`

## When there is nothing to report

- `No chain run in progress for <owner/name>.` — no chain queue in this
  repository has work left.
- `No run recorded for #N.` — no run has written anything for issue N.

## When it fails

| Exit | Meaning |
| ---- | ------- |
| 2 | The argument was not a single issue number. |
| 3 | A run file exists but is not readable JSON. The message names the file; a run writing it at that moment can cause this, so try again. |
| 1 | `jq` or `gh` is missing, or it was not run inside a clone with an `origin` remote. |
