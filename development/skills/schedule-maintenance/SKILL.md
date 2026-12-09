---
name: schedule-maintenance
description: >
  Make this Mac run /development:maintenance --scheduled every night for the
  repos that ask for it. enable registers the current checkout and installs one
  launchd agent per Mac; disable unregisters it and removes the agent with the
  last repo; status shows each day's working window and its source, each repo's
  last outcome, and whether the installed agent still matches the windows and
  this plugin version. The
  working window is per Mac and per day — 02:00 to 07:00 by default, overridden
  by CLAUDE_MAINTENANCE_WINDOWS. A repo opts in with `schedule:` in its
  .maintenance.yml; with none, enable offers the short form and installs nothing.
disable-model-invocation: false
---

You are a thin conductor over four scripts in this skill's `scripts/`
directory. They do all the work and their headers are the contract: run them,
relay what they print, and never edit the registry, the plist or a record by
hand.

**User input:** $ARGUMENTS — `enable`, `disable` or `status`. Anything else:
print `/development:schedule-maintenance enable|disable|status` and stop.

Run every action from the root of the repo checkout this Mac should maintain, calling each
`scripts/…` by its absolute path under this skill's base directory, so `.` stays that checkout.
A non-zero exit a step does not handle is a failure: relay the script's line and stop.

## enable

1. `scripts/registry.zsh add .`
   - **Exit 3 on a repo with no schedule declared**: relay the line, and offer
     the short form — `schedule: true` in `.maintenance.yml`, which means every
     night, every concern, the default caps. Install nothing and stop. Never
     add the key yourself unless the user asks you to; the declaration is the
     repo's decision, not this Mac's. The key counts only once it is committed
     on the default branch of the checkout `add` registers, through the repo's
     normal PR flow: an uncommitted or feature-branch edit lets `enable` succeed
     but makes every night `could-not-start`, so say so rather than report the
     schedule as working.
   - **Exit 3 on a repo already maintained from another checkout**: relay the
     line, which names that checkout. To maintain it from here instead, the
     user runs `disable`, then `enable` again; install nothing and stop.
2. `scripts/launchd-agent.zsh install` — run it on every `enable`, so a changed `CLAUDE_MAINTENANCE_WINDOWS`
   or `CLAUDE_MAINTENANCE_REPORT_DIR` takes effect. Exit 3: say every day is off, so no agent is installed,
   though the repo stays registered.
3. Show each day's window from its output, with whether it is the default or
   an override. When the checkout has uncommitted changes or is not on its
   default branch, say that each night it is left so records `could-not-start`.

## disable

1. `scripts/registry.zsh remove .`
2. When `scripts/registry.zsh list` prints `[]`, run
   `scripts/launchd-agent.zsh remove` and say the agent is gone. Otherwise say
   which repos still keep it.

## status

1. `scripts/parse-windows.zsh` — show each day's window and its source,
   `default` or `override`.
2. `scripts/launchd-agent.zsh status` — exit 3: no agent is installed. Exit 4:
   relay each stderr line, one per cause. When `agree` or `report_dir_agrees`
   is false, **the installed agent and the variable disagree**; show both and
   say that `enable` must run again for the variable to take effect. When `program_current` is
   false, the agent runs another `run-wave.zsh` — one an earlier plugin version
   left; say that `enable` must run again for the agent to run this version.
   The check does not read the mail settings: never present its exit 0 as
   those agreeing, and say that a mail setting added, changed or removed since
   the last `enable` takes effect only once `enable` runs again.
3. `scripts/registry.zsh list` — for each repo, its last outcome: the newest
   `maintenance-run/v1` record for it under
   `~/.claude/maintenance-schedule/runs/<date>/<owner>__<name>.json`, with its
   `outcome` and `reason`, or `no run yet`. The wave's log is
   `~/.claude/maintenance-schedule/logs/<date>.log`.
4. Name the newest nightly report, `latest.html` in the folder the agent
   writes to, step 2's `installed_report_dir`, when it exists. Never open it or send it anywhere.
   When it does not exist but step 3 found a record, say that no report was
   written and point at the `no report:` line in the wave's log; while that
   folder is inside `~/Documents`, also name the access *How a night runs*
   says `/bin/zsh` needs.

## How a night runs

The agent starts `scripts/run-wave.zsh` at each enabled day's start time; its
header states what a night does: due repos one after another, each as a
headless Claude Code session running `/development:maintenance --scheduled`.
The registered checkout must be left clean on its default branch: the wave
fast-forwards it before each session and never touches a dirty checkout or
another branch. The Mac needs a logged-in user session, the Keychain unlocked and sleep
disabled, since launchd runs the agent inside that session. While the report
folder is inside `~/Documents`, as the default is, `/bin/zsh` also needs access
to it (System Settings > Privacy & Security > Files and Folders, or Full Disk
Access); without it every night's log says no report was written. The headless
session cannot answer a permission prompt, so the user's Claude Code settings
must already allow the tools a scheduled maintenance run uses (Bash for `git`,
`gh` and `zsh`, Edit and Write); a session they deny ends without its record,
and the wave's `could-not-start` reason points at its log.

Each night ends with one report across every repo the wave reached:
`scripts/build-nightly-report.zsh` renders the night's records into a
self-contained HTML file, `<window date>.html` plus an identical `latest.html`,
in `CLAUDE_MAINTENANCE_REPORT_DIR` (from Claude Code's `settings.json` `env`;
default `~/Documents/Maintenance Reports`). Its header is the contract. Like the
windows, the folder reaches the agent only through `enable`: a changed
`CLAUDE_MAINTENANCE_REPORT_DIR` takes effect once `enable` runs again.

Mailing that report is optional (#3220): `scripts/send-nightly-report.zsh`,
whose header is the contract, sends it as an HTML mail only when
`CLAUDE_MAINTENANCE_REPORT_MAIL_TO` is set, with the SMTP password read from the
Keychain. The mail settings reach the agent only through `enable` too. Never
send a mail yourself, and never write an address or account name into a
repository file.
