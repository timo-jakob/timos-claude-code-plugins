# resolve-issue — the planned stop for a plugin update (#3548)

On-demand reference for `development/skills/resolve-issue/SKILL.md` — read it
when the Epic flow reaches a leaf or an E4 labelled `needs-plugin-sync`, never
up front. An epic whose acceptance depends on the plugin's own behaviour cannot
be accepted while the installed plugin is older than the merged code, and a
session cannot update its own plugins mid-run, so the walk stops at a declared
point, between leaves, and a plain re-run resumes it after the update.

## The declared points

The label `needs-plugin-sync` declares a point, and nothing else does: the
check is never derived from a leaf's diff, and without the label no check runs
and the run never stops for a plugin update.

- **A labelled leaf:** just before that leaf starts, before its §0a precheck —
  in a human-started run, before the root dispatches its step (#2940); in a
  tree, before the ancestor prechecks E3 runs on its path.
- **A labelled epic:** just before E4, the target's own E4 only.

An unlabelled leaf is built whatever the installed versions are, so a run that
starts behind builds every unmarked leaf it can and stops at the first marked
leaf or at E4. A run whose first leaf is marked stops before that leaf.

## The check

At each point run, from the repo root:

```bash
"<skill-base-dir>/scripts/plugin-sync-check.zsh" gate --repo "$REPO" \
  --issue <the leaf, or the epic before E4> --repo-dir . \
  --invocation '<the run's own invocation, verbatim>' \
  > <scratch>/plugin-sync-gate.json 2> <scratch>/plugin-sync-gate.err
```

`--invocation` is the command the human, or the pipeline, ran: for example
`/development:resolve-issue 3441 --no-review`, flags included. The script reads
the issue's labels, and only on `needs-plugin-sync` fetches origin main and
compares every installed entry of this repo's marketplace against the merged
`plugin.json` versions. Its header states the comparison rules; they are not
restated here.

- **Exit 0** → go on: the issue is unlabelled, or nothing installed is behind.
- **Exit 10** → a plugin is behind: stop as below. The JSON's `reason` is the
  stop text, starting `plugin sync needed:`.
- **Exit 1** → the check could not run (a failed fetch, an unreadable
  `installed_plugins.json` or manifest, a version that is not X.Y.Z). It is no
  verdict: stop as below, but with the reason `plugin sync check failed: <the
  stderr line>` and never as a pause.
- **Exit 2** → your own malformed call: fix it and re-run once.

## The stop

The stop happens only between leaves. Check every labelled leaf of a parallel
batch before dispatching any leaf of that batch: a stop dispatches none of it,
so no step, round, gate or review loop of a leaf is in flight. The walk never
goes past the stopped leaf: the leaves ordered before it are built, and every
leaf from it on is left queued, an independent one included. The run never
updates a plugin itself. It applies no label and adds no telemetry outcome, and
it behaves the same in every session mode, attended, unattended or
pipeline-started. The epic stays open. E3's summary comment is posted as at any
ending, listing the stopped leaf and every later leaf as queued, and the stop
adds exactly one comment of its own.

The `reason` holds backtick-wrapped commands, and a shell would run them, so
never paste it, or a report body that holds it, into a command line. Read it
into a variable, in the same Bash call as the command that takes it, and pass
the variable: `REASON="$(jq -r .reason <scratch>/plugin-sync-gate.json)"`, or on
an exit 1 `REASON="plugin sync check failed: $(< <scratch>/plugin-sync-gate.err)"`.

- **In a chain** (a human-started run's root, #2942): write the body of
  `chain-queue.zsh report` to a file and post that file on the named issue:

  ```bash
  "<skill-base-dir>/scripts/chain-queue.zsh" report --repo-dir . \
    --issue <named> --stopped <the leaf, or the epic> --reason "$REASON" --pause \
    > <scratch>/plugin-sync-stop.md
  gh issue comment <named> --body-file <scratch>/plugin-sync-stop.md
  ```

  The body begins `chain stopped: #<I> (paused, not failed) — plugin sync needed:`.
  Print the same text in the run's report. On an exit 1 leave out
  `--pause`. The queue file is kept, as every chain stop keeps it.
- **Outside a chain** (a pipeline-started run): post the `reason` itself on the
  epic, with `gh issue comment <epic> --body "$REASON"`, and print it in the
  run's report.

The leaf that stopped the walk and every leaf after it are counted `queued`. On
an exit 10 `failure_cause` stays `null`, so the epic record ends `parked`
(`reference/epic-telemetry.md`). On an exit 1 one of the Epic flow's own steps
failed: `failure_cause` is `error`, so the record ends `failed`. A stop before
E4 leaves `e4.ran` false. Emit the epic record at this ending as at any other.

## Resume

The resume is a plain re-run of the same invocation, never `--resume`:
`clean-stop.zsh` and `checkpoint.zsh` keep nothing for this stop. In a chain the
re-run finds the kept `chain-queue.json`, outside the plugin cache, and resumes
with `next` (`reference/checkpoint.md`, *The chain queue*, step 7); outside a
chain the Epic flow is resumable by re-run. Either way the walk reads the tree
again, skips the leaves that merged, and reaches the same declared point, whose
check now passes.
