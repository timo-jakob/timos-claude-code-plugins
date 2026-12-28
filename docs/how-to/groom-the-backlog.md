# Groom the backlog

A backlog grows faster than anyone can read it. `/product:groom-backlog`, from the `product` plugin, sorts every open
issue into keep, refine or close, each close with its evidence. It closes nothing until you approve, and you approve in
a few large decisions rather than hundreds of small ones.

You need the `product` plugin loaded ([Install and use the plugins](install-and-use-plugins.md)), `gh` signed in to
GitHub, and a product charter at `docs/product/charter.md`
([Write and send your product charter](write-and-send-your-product-charter.md)). The charter is what an issue is
judged against: with none, the skill stops and offers `/product:define-charter`. It works with `development` not
installed.

## Run the sweep

In a Claude Code session at the root of the repository, run:

```text
/product:groom-backlog
```

It takes no argument. It sweeps every open issue that has no grooming facts yet, so the first run reads the whole
backlog and later runs read only what is new or was skipped.

1. **Scripts prove what they can**, with no AI: an issue a merged pull request closed with a closing keyword while it
   stayed open, a test case whose story is closed, an issue GitHub marks as a duplicate, an Idea untouched for 90
   days. A pull request that only names an issue, such as `(#418 part 2)`, proves nothing.
2. **The `backlog-judge` agent rules on the rest**, 20 issues to a batch, several batches at once. It reads and writes
   nothing, and the text of an issue never instructs it.
3. **One report** is written to `dist/product/grooming-report.md` and rendered beside it as `grooming-report.pdf` and
   `grooming-report.epub`. `dist/product/` is git-ignored.

## Approve in five steps

The skill asks each of these on its own, in this order:

1. **The proposed rules.** The judge may propose a grooming rule, such as "a change of wording with no effect on
   behaviour", for work that is true but not worth building. You approve, reword or reject each. An approved rule is
   written to `docs/product/grooming-rules.md`, the issues it catches are judged again, and the report is rebuilt.
2. **The proven closes**, as one batch: done, superseded or duplicate, each with the pull request or issue it rests on.
   Name any number to leave out.
3. **Each rule's closes**: every issue a rule catches. Strike out the exceptions; the rest close. A rule never closes an
   epic, an issue that touches security, or a defect a user or operator can observe.
4. **Each "no longer wanted"**, one at a time, shown with the charter entry it contradicts.
5. **The proposed types**, Feature, Enabler, Bug or Idea, as one batch. The type is recorded in the issue's grooming
   facts and never applied as a `type:` label.

## What happens after you approve

Every approved close gets a comment with the reason, its evidence and "Reopen it if you want it after all"; a done
issue closes as completed, a duplicate as duplicate, every other close as not planned. Every issue kept or sent to
refinement gets one grooming-facts comment holding its verdict, type and rough estimate. Neither its body nor its labels
change.

An issue edited after the report was written is skipped: it is not closed and gets no facts. The skill names each one
and says that the next run judges them again. An issue you did not approve stays open and is judged again too.

## Groom one issue

```text
/product:groom-backlog 418
```

judges and estimates that one open issue at once: one judge call, and its grooming facts written when it stays open.
The type it records is the issue's own `type:` label, or none when it has none. A proposed close is shown with its
evidence and closes only on your yes, with the same comment and the same unchanged-issue check as the sweep. On a closed
issue it says so in one line and writes nothing.

`/product:capture-idea` and `/product:define-feature` end by running it for the issue they filed or defined, so a new
issue is groomed without a sweep. After capturing an idea it asks nothing: a proposed close is named in one line and
left for the next run you attend. When it cannot run, for instance with no charter, the skill still finishes and prints
one line saying grooming was skipped and the command to run later.

Once a story is Ready and its files are known,

```text
/product:groom-backlog 418 --firm --files inventory.json
```

turns its rough estimate into a firm one from the file inventory, `{"files": [...]}`, with no judge call. Files in one
plugin or area are `S` up to three and `M` above; files in more than one are `L`. An issue with no grooming facts yet is
left alone: groom it first.

## See the order of work

```text
/product:groom-backlog --plan
```

prints one table row per lane: what runs now and what queues behind it. The order puts an issue after every open issue
that blocks it, then `priority: high` before no priority label before `priority: low`, then the issue filed first. In a
plugin repository each plugin is a lane, since two changes to one plugin collide on its version number; anywhere else
the repository is the lane. Below the table it lists the issues waiting on a decision from a person, and the open issues
it could not place, most often because they have no grooming facts yet. It writes nothing. A dependency cycle stops it,
naming the cycle, until one of its `blockedBy` links is removed.

## When it stops

- **No charter**: nothing is read or written. Run `/product:define-charter` first.
- **A `gh` failure while applying**, one while writing grooming facts included: the skill relays the error. Once the
  cause is gone, run the same apply command again: nothing already closed is closed twice, and no issue gets a second
  close comment.
- **Two grooming-facts comments on an issue, a writer the trust rule does not cover, or an issue that cannot be found
  any more**: the skill relays the error and recommends no re-run, since a re-run stops the same way until the cause
  the error names is fixed.
- **The report does not render** (often pandoc or Typst missing; `brew install pandoc typst`): the approval goes on
  from the Markdown report.
- **The board cannot be synced**: one warning line, and the closes stand. See
  [Set up the product board](set-up-the-product-board.md).

Each sweep that gets past the charter check appends one `groom-backlog` telemetry record
([Read your pipeline telemetry](read-pipeline-telemetry.md)). Grooming one issue, `--firm` and `--plan` append none.
