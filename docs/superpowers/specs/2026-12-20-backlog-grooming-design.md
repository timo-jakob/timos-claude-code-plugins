# Backlog grooming — judge, estimate and order the backlog, continuously

Date: 2026-12-20. Status: approved by the maintainer on 2026-12-20. Epic: #3197 (umbrella
project 3), with requirements recorded for #3200 (umbrella project 6). Umbrella:
[`2026-11-18-product-layer-umbrella-design.md`](2026-11-18-product-layer-umbrella-design.md).

Lines marked **(call)** were decided by the author of this document, not by the
maintainer. Everything else the maintainer decided in the design conversation.

## Why

This repo had 1,029 open issues on 2026-12-20, up from 918 a month earlier.
Deciding by hand which of them are still wanted is too slow, and until
2026-12-19 there was nothing written down to judge them against. The product
charter (`docs/product/charter.md`) now is that yardstick.

The maintainer does not want grooming as a meeting before a sprint. Product
definition, prioritisation and implementation run as one overlapping flow, and
the aim is to keep that flow as wide as possible. Grooming therefore happens
whenever something enters or changes the backlog, and whenever an event changes
what matters, for example a customer signing for a feature that is not built
yet. Its result is more than a tidy list: it is the order of work, a statement
of what can run side by side, and a date for each feature that can be trusted.

The maintainer's time goes into planning and specifications, at a different
time from the build, and into the build only when a specification was not
enough.

## Goals

1. **Clean up.** Sort every open issue into keep, refine or close, each close
   with a cited reason, and close nothing before a human approves.
2. **Estimate.** Give every kept issue a size, what it touches, and how many
   decisions it still needs from a person.
3. **Order and lanes.** Produce one order of work and say which items can run
   in parallel.
4. **Forecast and dates.** Answer "when is feature X done?" with a date and a
   confidence level, and "does date D hold?" with a probability. Keep dates
   that were committed to a customer.
5. **Status report.** Report on the whole roadmap or one feature, weekly and on
   demand, for managers and investors.

This document designs goals 1 to 3 for building under #3197. Goals 4 and 5
belong to #3200. What the maintainer already decided about them is recorded in
*Decided for the later pieces*, so that #3200's own design starts from it.

## Non-goals

- Setting a priority or a date. #3200 owns how those are set; grooming reads
  them.
- Refining an issue. Grooming marks an issue as needing refinement and stops.
- Changing how implementation, review or approval work.

## Anti-goals

- An issue closed without the maintainer's approval, or on a report that no
  longer matches the issue.
- A close with no cited evidence.
- Hundreds of single questions to the maintainer.
- A date or number reported with more confidence than the data supports. A
  figure that cannot be backed is withheld, with the reason.
- AI time spent on a case a script can prove (charter V-9).

## How the work is cut

| Piece | What | Epic |
|---|---|---|
| 1 | The clean-up: the sweep, the report, the approved closes | #3197 |
| 2 | Intake of single issues, the estimate, the order and the lanes | #3197 |
| 3 | Dates, commitments, the forecast, the deadline report | #3200 |
| 4 | The status report | #3200 |

Piece 1 comes first: an order over 650 unjudged issues would be noise.

## The three jobs

Grooming is three jobs over the same facts about each issue.

- **Intake** judges and estimates one issue when it is filed or changed. It
  never needs the whole backlog.
- **The plan** is the order and the lanes. It is recomputed after every intake
  and every event.
- **The sweep** judges the whole backlog. It runs once now. Afterwards it runs
  only over the issues that rest on a charter or target-architecture entry a
  direction change has just retired or rewritten. **(call)** That scoped run
  is part of this build, as its last child: it takes the changed entry ids and
  re-judges the open issues whose grooming facts name one of them, and
  `/product:define-charter`'s closing report names the command after a
  direction change.

**(call)** One skill, `/product:groom-backlog`, carries all three: with no
argument it sweeps every open issue that has no grooming facts yet, which is
the whole backlog on the first run; with an issue number it does intake for
that issue; and `--plan` recomputes and prints the plan. Intake after filing is started by the
skills that file or change issues (`capture-idea`, `define-feature`,
`refine-issue`), not by a watcher on GitHub.

## Piece 1 — the clean-up

### Verdicts and their evidence

Every open issue gets one verdict.

| Verdict | Meaning | Evidence it must cite |
|---|---|---|
| close: done | already delivered | the merged pull request |
| close: superseded | a later decision or change made it moot | that decision or pull request |
| close: duplicate | another issue carries the same work | the issue that carries on |
| close: not worth building | true, but not worth the cost | an approved grooming rule |
| close: no longer wanted | contradicts the product's direction | a charter entry; for an Enabler, the target architecture |
| refine | wanted, but not specified well enough to build | what is missing |
| keep | wanted and specified | nothing |

"Duplicate" and "not worth building" are additions to what epic #3197 lists.
The maintainer's own closes on 2026-11-13 and 2026-12-11 used both.

Rules that hold for every verdict:

- A `test-case` issue follows its parent story's verdict and is never judged
  or shown on its own.
- An Enabler is never weighed against the charter. With no linked target
  architecture, the family's positions in `ARCHITECTURE.md` are its yardstick.
- When the evidence is unclear, the issue stays open.
- An Idea untouched for 90 days **(call)** is listed for an analyse-or-drop
  decision and is not otherwise judged.
- **(call)** "Refine" does not run the readiness gate over the backlog. An
  issue with a current readiness stamp uses that verdict. Without one, the
  judge says "refine" when the issue has no acceptance criteria it could be
  built against. This is what remains of #673, which this epic absorbs.

### Grooming rules

A grooming rule is a short sentence the maintainer approved once, for example
"a change of wording with no effect on behaviour". A rule may only close an
issue as "not worth building".

- A rule never closes an issue that touches security, a defect with an effect a
  user or operator can observe, or an epic.
- **(call)** Rules live in `docs/product/grooming-rules.md`, a document with a
  machine-readable block like the charter's, each rule with a stable id
  (`GR-1`, ...). The first sweep proposes rules from what it finds; the
  maintainer approves, rewords or rejects each. Later runs reuse them.

### Approval follows the strength of the evidence

The maintainer approves in three ways, so that his time goes only where the
tool could be wrong about what he wants.

1. **Proven closes** (done, superseded, duplicate) are approved as one batch.
2. **Closes by rule** are approved rule by rule. The report lists every issue a
   rule catches; the maintainer strikes out exceptions and the rest close.
3. **"No longer wanted"** is decided one issue at a time, each shown with the
   charter entry it contradicts.

**(call)** In the same session the groomer proposes a type (Feature, Enabler or
Bug) for every issue it keeps, since no open issue carries a `type:` label
today, and the maintainer approves the types as one batch. The approved type is
recorded in the issue's grooming facts and mirrored to the board. It is **not**
applied as a `type:` label: that label changes how `refine-issue` and the
readiness gate treat an issue, and labelling today's stories would take them
off the path they are built on.

### The report

```text
Backlog grooming, 2026-12-20            1,034 open

1  Proven closes              140   approve as a batch
     #1234  done         merged in PR #1301
     #1240  duplicate    of #1198
2  Closes by rule              90   approve per rule
     Rule GR-1: wording only, no effect on behaviour   (52)
3  No longer wanted            12   decide one by one
     #1310  contradicts NG-1
4  Refine                     210
5  Keep                       582
```

The numbers above are invented. The report is Markdown in the working tree and
is rendered to PDF and ePub by the product plugin's renderer, as every product
document is.

### How the sweep works

1. **Scripts find what can be proven**, with no AI. **(call)** Proven means:
   a merged pull request that declares the issue closed with a closing keyword
   while the issue is still open; a `test-case` issue whose parent story is
   closed; an issue that carries a duplicate marker. A pull request that only
   names an issue, as `(#1616 part 9)` does, proves nothing. It goes to the
   judge as evidence. A closed parent proves nothing for any other issue, and
   no script ever closes an epic.
2. **An AI judge sees only the rest**, in parallel batches. It is a pure
   function: it gets the issue, the charter, the grooming rules and the
   evidence the scripts found, and returns a verdict with its evidence. It
   writes nothing. **(call)** For an issue it keeps or sends to refinement it
   returns the type, the rough estimate and, for a Feature, the charter scope
   entry the issue rests on, in the same pass, so the backlog is read once.
   A "done" the judge establishes is listed apart from the script-proven ones
   in the batch, with the pull requests it rests on.
3. **The skill writes the report** and conducts the approval.
4. **Closes happen only after approval.** **(call)** Before closing, the skill
   checks that each issue is unchanged since the report was written. A changed
   issue is not closed and is judged again.

**(call)** After approval the skill writes the grooming facts to every issue
that stays open, in the same run.

Every close posts a comment that gives the reason and its evidence and says how
to overrule it ("Reopen it if you want it after all"). A close uses GitHub's
"completed" reason for done and "not planned" for the rest.

No charter means no sweep: the skill offers `/product:define-charter`, as the
umbrella's *No charter, no guessing* requires.

## Piece 2 — intake, estimate, order and lanes

### Where the facts live

The facts about an issue live on the issue itself, and the board mirrors what
people need to see at a glance.

**(call)** They are a machine-readable `groom/v1` block in **one comment** the
skill owns and edits in place, not in the issue body, and the groomer adds no
labels to an issue that stays open. The maintainer agreed to "a block in the
issue body, plus labels"; this changes the place and keeps the intent. The
reason: the readiness stamp's key hashes the issue's body and its labels, so
every grooming write to either would make each Ready issue look changed and
send it through the readiness gate again, at an agent's cost each time
(charter V-9). The readiness stamp itself already lives in a comment for the
same reason.

Considered and rejected:

- **One file in the repo.** Every change would be reviewed and versioned, but
  every intake would need a pull request, which is too slow for grooming on
  every backlog change, and the file would drift from the issues.
- **Only the board's fields.** Dates and sizes would be sortable natively, but
  the board has only a Status field today, a close reason or a cited charter
  entry does not fit a field, and a product would depend on one board.

The `groom/v1` block holds: the verdict and its evidence, the type, the
estimate, for a Feature the charter scope entry it rests on, and when and
against which charter version it was judged. Its exact
schema is the builder's, written into `ARCHITECTURE.md` with the other
contracts.

### The estimate

An estimate has three parts:

- **Size.** How much work it is.
- **What it touches.** Which repo, and in a plugin repo which plugin.
- **Decisions needed from a person.** How many, and which. The scarce resource
  is the maintainer's attention, not AI time.

It has two grades. At intake only a rough size and the repo or plugin are
knowable. The firm estimate comes after technical refinement, when the files
are known. The block says which grade it holds.

**(call)** Pieces 1 and 2 store size, lane and decisions only. Turning a size
into a duration belongs to the forecast (#3200).

### Order and lanes

- The order follows, in this sequence: declared dependencies, the architect's
  must-precede and must-by-date marks, then priority and dates as #3200 sets
  them. **(call)** The marks and the dates do not exist until #3200. Until
  then the order is: declared dependencies, then the existing `priority:`
  labels, then the order in which items were filed. The ordering step takes
  its inputs as data, so #3200 adds the marks and dates without rewriting it.
- A **lane** is a set of items that cannot collide. Across repos the lane is
  the repo, which is why the platform is cut into many repos. Inside a plugin
  repo the lane is the plugin, because two changes to one plugin collide on its
  version number.
- The plan lists, per lane, what runs now and what queues, and for every item
  that waits on a person, what it waits for.

## Decided for the later pieces

These belong to #3200 and are recorded so they are not lost.

- **Two dates per committed feature.** The forecast proposes both. The
  internal committed date is the date the feature is done by with 95%
  probability. The customer committed date is later by a margin of 20% of the
  remaining time. The maintainer can override either date and the margin.
- **A date is only given out after it was checked against the forecast.**
- **Both dates are visible on the epic and on the board.**
- **Holding a date.** Grooming rechecks every committed date on every change.
  When the internal date is at risk, the feature moves ahead of everything not
  committed, and the report shows what was pushed back and by how much. When
  the customer date is at risk, the maintainer is alerted, because only he can
  cut scope or talk to the customer. Running work is not interrupted.
- **The deadline report.** Before a feature is placed ahead of planned ones,
  the maintainer sees every date that would move, customer-committed dates
  first. Nothing is applied without his confirmation, and a change that breaks
  a customer-committed date needs a separate confirmation.
- **Decisions with a date.** A committed feature lists the decisions it still
  needs from the maintainer, each with the date by which it is needed.
- **The forecast is honest about its range.** It is wide before a feature is
  refined into stories and narrows after.
- **The forecast is built from measured runs,** never from a guess. On
  2026-12-20 this repo had 410 recorded story runs: 249 finished on their own,
  with a median of 2.1 hours and 90% within 6.1 hours; 136 stopped for a person
  and 25 failed. **(call)** Run records carry no size, but they carry the issue
  number, so the forecast joins each run to the size in that issue's grooming
  facts. With too few finished runs of a size and repo type, no date is given
  and the forecast says why.
- **The status report.** Weekly and on demand, for the whole roadmap or one
  feature, written for managers and investors, as HTML, PDF and PowerPoint. It
  shows dates, confidence, and what moved since the last report and why, and no
  internals.

What pieces 3 and 4 need from pieces 1 and 2: the type, the two-grade estimate
and the lane on every kept issue, and the plan as data a script can read.

## Constraints

- Lives in the `product` plugin and never reaches into `development`.
- The skill conducts and owns every write; the judge is a pure function.
- Runs on macOS and Linux (charter S-8).
- One product can span several repos. The sweep runs per repo; the charter and
  personas are found through the product-document lookup.
- Nothing from a linked private docs repository is copied into this repo.
- A grooming run emits a telemetry record, as every pipeline does.

## Left to the builder

- The `groom/v1` and grooming-rules schemas and their validators.
- Label names, and which facts the board mirrors.
- Batch size and parallelism of the judge.
- How size is expressed.
- The split of #3197 into child stories.
