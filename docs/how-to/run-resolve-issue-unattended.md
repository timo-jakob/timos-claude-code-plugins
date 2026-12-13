# Run resolve-issue unattended

`/development:resolve-issue` asks you before it takes some decisions: whether a
resumed run clears a blocker first, and whether to grant the review loop more rounds. It decides whether you are
there to ask by inference. When you invoke the skill yourself, it assumes you are present.

If you start a long run and leave, overnight for example, that inference is
wrong, and the run stops at the first question and waits until morning. Set one
environment variable to tell it that nobody is there.

## Turn it on

Add the variable to your settings:

```json title="~/.claude/settings.json"
{
  "env": {
    "resolve_session": "unattended"
  }
}
```

The skill reads the variable at the start of every run you launch on a single
issue (not an epic) and says which mode it is in and where that came from, for
example "session mode: unattended (from `resolve_session`)". If it does not
appear to take effect, restart the session: the tools a session runs inherit
their environment from the running Claude Code process.

## Turn it off

Remove the key, or set it to `""`, to go back to the inference. Set it to
`"attended"` to say a human is present.

| Value | Mode |
| ----- | ---- |
| unset, `""` | inferred, as before this setting existed |
| `attended` (any case) | **attended** |
| `unattended` (any case) | **unattended** |
| anything else | inferred, and the run warns that the value was ignored |

A mistyped value does not switch the mode silently. The run names the value it
ignored, so check that line if you set the variable and the run still stops to
ask you something.

## What changes when it is unattended

This section covers a run that continues in your own session: one you resume
with `--resume`. A run you start fresh takes the step model in the next section
instead. Every branch of a single-issue run that would ask you follows the setting:
`attended` asks, and `unattended` takes the arm the skill already takes when
nobody is present. For example, when a resumed story is blocked by an open
dependency, `attended` offers to resolve the blocker first, and `unattended`
comments on the story and adds the `blocked` label instead: a resumed run does
not clear blockers by itself, as a run you start fresh does. The same holds for
the extra review rounds after an escalation
and the options for a review that did not apply. A converged run waives every
suggestion in either mode and asks nothing about them. The
run's telemetry
record carries the mode and its source (`session_mode`, `session_mode_source`).

## A run you start behaves the same in both modes

When you invoke `/development:resolve-issue` yourself, the run is
human-started. Your session is the root: it dispatches every unit of work as a
fresh subagent and only drives the chain. Those units are the story's own run,
each refinement and each epic child. They show up as the plugin's own agents:
`development:resolve-step` for a story's run and `development:refine-step` for
a refinement. Such a run does not stop when a story is
unready or too large. It refines the story in the same run, splits it if
needed, and carries on. Only a question the refinement cannot answer for itself
reaches you. The steps never ask you anything, whatever the setting says.
A run you start also clears the story's open blockers first, without asking:
each blocker gets its own PR, merged before the next one starts, and then the
story is built. If a blocker cannot finish, the run stops and the story gets one
comment that begins `blockers first stopped:` and the `blocked` label. You are
asked only about a blocker the run cannot classify as an epic or a single issue.
Every follow-up the build files joins the same run: it is refined, built and
merged in turn, and so are its own follow-ups. The run prints one status line
per step and ends when nothing is left in its queue. The first failure stops
the whole run with one comment on the story that begins `chain stopped:` and
lists the merged PRs and what is still queued. A PR that needs your approval is
watched for an hour first, and the run carries on if it merges in that time;
only then is the stop reported as a pause. An open blocker in another repository
is watched the same way, for half an hour, before the run stops on it. Run
`/development:resolve-issue` on the story again to resume where it stopped. If
the paused PR has merged by then, the run finishes without asking anything.
A maintenance-pipeline run still stops at those points, as it always did. Each
issue the run works on gets its own telemetry record, whose `origin` is `human`
or `pipeline`.

## When an epic tests the plugin on itself

Some epics can only be accepted once the plugin you are running has been
updated to the code their earlier children merged. Mark the point where that
matters with the `needs-plugin-sync` label: on a child, the run checks just
before that child starts; on the epic, it checks just before the epic's final
verification. Without the label the run never checks.

At a marked point the run compares each installed plugin of this marketplace,
as recorded in `~/.claude/plugins/installed_plugins.json`, with its version on
`main`. When one is behind, the run stops between children, never in the
middle of one. It does not update anything itself. It posts one comment, on
the story you invoked, or on the epic for a pipeline-started run, that lists
each plugin as `installed → merged` and the steps to take:

1. `claude plugin marketplace update timos-claude-code-plugins`
2. `claude plugin update <plugin>@timos-claude-code-plugins --scope <scope>`
   for each plugin that is behind
3. restart the Claude Code session
4. run the same command again, for example `/development:resolve-issue 3441`

The re-run picks up where the run stopped: merged children are not built
again. A local install that is newer than `main` never stops the run.

## When an unattended run cannot finish

An unattended run that spends its review rounds without converging first takes
extra rounds automatically, but only when the rounds so far show it is getting
there. When they do not — the blockers are not falling, one is stuck, a
Critical is still open, or the extra rounds are used up — the run **stops
cleanly**:

- it opens no PR, so `main` stays untouched;
- it pushes its branch and comments on the issue, naming why it stopped and the
  blockers that remain, and adds the `needs-human-decision` label;
- it keeps the review's state in `~/.claude/resolve-issue/<repo>/<issue>/`,
  outside every checkout, so the next session can find it.

To continue it, run this in a session where you are present:

```text
/development:resolve-issue <issue> --resume
```

The run checks out the pushed branch and picks up from the last round. It then
asks you what to do next: grant more rounds, give guidance, or stop. `--resume`
is refused in an unattended session, and when no stopped run is kept for that
issue. A plain re-run without `--resume` starts over.
