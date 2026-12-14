---
name: chain-status
description: >
  Report where a /development:resolve-issue chain run stands and what waits on
  you, read from the durable files the run already writes: the chain's queue,
  an epic's children (merged, in progress, queued or skipped), the leaf in
  progress (its round, its phase, the gate's done/total and heartbeat, its
  blocker count), the run's open PRs with their check state, and one closing
  line naming the open decisions, clean stops and approvals waiting on you.
  Read-only — it writes no file and makes only gh reads. Works in any repo the
  family works on. Pass an issue number to pick a run; with none it reports the
  chain in progress.
disable-model-invocation: false
---

You are a thin conductor over one script. `scripts/chain-status.zsh` inside
this skill's base directory does all the work; you run it and relay its report.
Never read the run files yourself alongside it, and never change any of them.

**User input:** $ARGUMENTS — empty, or one issue number.

## Step 1 — run the script

Run it from the **root of the repository** whose run you want to see. It reads
that repository's durable directory, `$HOME/.claude/resolve-issue/<repo-slug>/`,
and that repository's PRs, so it works the same in a private product repo as in
the plugin repo:

```bash
"<skill-base-dir>/scripts/chain-status.zsh"        # the chain run in progress
"<skill-base-dir>/scripts/chain-status.zsh" 3549   # the chain that names #3549, else #3549's own run
```

With no argument it reports the most recently changed chain queue that still
has an entry not done. With an issue number it reports the chain whose queue
names that issue, or else that issue's own run.

The script takes bare digits. Strip one leading `#` from the user's input
(`#3549` becomes `3549`), and pass anything else unchanged as one quoted
argument, so the script's exit 2 reaches the user. Never pass the input
unquoted: the shell reads an unquoted `#3549` as a comment, and the script then
reports a different run.

## Step 2 — relay the report

Show the script's stdout to the user as it is, in a code block. It is already
written in plain words:

- **Queue** — each queue entry; for an epic, each child as merged, in progress,
  queued or skipped. A child carrying `needs-refinement` reads in progress,
  because the chain refines it by itself. A child that is itself an epic reads
  `(an epic)`, with its own children indented below it, at any depth.
- **In progress** — each leaf being built: its round and phase (building,
  panel, gate, decide, risk, consolidate, fix, between rounds, converged or
  stopped), the gate's tests done out of the total with the age of its
  heartbeat, and the blocker count of the last consolidated round.
- **Pull requests** — the run's open PRs. Checks read green, pending or failing
  by the repository's green rule: pending while any check is pending, otherwise
  green when no check failed. A cancelled check is neutral, never a failure.
  When GitHub cannot be read, the section says `PR state unavailable:` with the
  reason, and the rest of the report still prints.
- **The last line** — `Waiting on you:` followed by the open decisions, clean
  stops and approvals that need the user, or `nothing.` It counts only what
  could be read. When a GitHub read failed, the script says so itself: the
  line ends `(could not check: …)`, naming what it could not read, and reads
  `nothing that could be checked` in place of `nothing.` Relay it as it is,
  and tell the user below the code block that what it names was not checked,
  so the list may be incomplete.

Add nothing to the waiting line: it is a closed set, and anything else the user
asks about is a question for the run itself.

## Exit codes

- **0** — a report was printed, including `No chain run in progress for
  <owner/name>.` and `No run recorded for #N.`
- **2** — the argument was not one issue number. Relay the usage line.
- **3** — a run file exists but is not readable JSON. Relay the stderr line,
  which names the file; the run that wrote it may still be writing, so say a
  re-run in a moment may succeed.
- **1** — jq or gh is missing, or the repository's slug cannot be derived (run
  it from inside a clone with an `origin` remote). Relay stderr.
