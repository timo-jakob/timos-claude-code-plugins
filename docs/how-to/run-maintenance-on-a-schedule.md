# Run maintenance on a schedule

`/development:maintenance` normally runs when you type it. This page shows how
to start one kind of upkeep by hand, and how to have a Mac run the whole of it
every night without you, inside a working window you set. Why the run works in
the order it does, and what an unattended run will and will not do, is on
[How maintenance works](../explanation/workflow-maintenance.md).

This runs on a Mac only, with launchd. Running in the cloud is not supported.

## Start one topic by hand

Each kind of upkeep is one `--concern`:

```text
/development:maintenance --concern=security       # vulnerabilities: Snyk, code scanning, Semgrep, container scans
/development:maintenance --concern=dependencies   # Dependabot and Renovate updates
/development:maintenance --concern=bugs           # the repo's open bug issues
/development:maintenance --concern=codequality    # SonarCloud, linters and formatters
```

With no `--concern`, the run does all of them, in that order, and the
topic-plugin checks last. `--concern` and `--tool` cannot be combined. A run
you type is not capped, except for bugs: at most 5 per run.

## Declare a schedule in the repo

A repository asks for scheduled maintenance in its `.maintenance.yml`. The
short form means every night and every concern:

```yaml title=".maintenance.yml"
schedule: true
```

To run on some days only, list them:

```yaml title=".maintenance.yml"
schedule:
  days: [mon, wed, fri]
```

Commit this on the default branch through a normal PR, and once it merges,
pull it into the checkout the Mac will maintain. A Mac reads the declaration
from that checkout as it stands, before the night updates it; an uncommitted
edit there makes every night end as `could-not-start`. The keys and
their defaults are in the [`.maintenance.yml` reference](../reference/maintenance-yml.md#schedule).
The declaration holds no times: when the night starts and stops is set on the
Mac (next section).

To change how many groups a run may start per concern, or how many of its PRs
may wait at once, set the `budget:` block:

```yaml title=".maintenance.yml"
budget:
  caps:
    codequality: 4
  queue_cap: 3
```

## Enable it on a Mac

On the Mac that should do the work, open Claude Code in the repository's main
checkout, on its default branch, pulled, with no uncommitted changes and no
local commits that are not on the remote, and run:

```text
/development:schedule-maintenance enable
```

It registers that checkout and installs one launchd agent for the whole Mac. A
second repository enabled later shares the same agent, and the repositories run
one after another each night, never at once. Then it shows each day's working
window, and whether it is the default or your override.

Leave that checkout to the scheduler. Each night it is fast-forwarded to the
default branch before its run; if you left uncommitted work in it or another
branch checked out, that repository's night
ends as `could-not-start` and nothing in the checkout is touched. A checkout
whose remote has no default branch set (`origin/HEAD`) ends the same way; run
`git remote set-head origin --auto` in it once.

A repository with no `schedule:` declared is refused, and `enable` installs
nothing. A repository already maintained from another checkout on this Mac is
refused too; `disable` it there first.

## Set the working window

A window is a start time and a cutoff: the night's run starts at the start time
and starts no new work after the cutoff. Work already under way, a PR in CI for
example, finishes. The default is 02:00 to 07:00 local time, every day.

To change it, set `CLAUDE_MAINTENANCE_WINDOWS` in your Claude Code settings.
This example keeps weeknights short, gives the weekend a long morning, and
switches Wednesday off:

```json title="~/.claude/settings.json"
{
  "env": {
    "CLAUDE_MAINTENANCE_WINDOWS": "mon-tue=02:00-07:00,wed=off,thu-fri=02:00-07:00,sat-sun=03:00-12:00"
  }
}
```

Each day may be named once only, so Wednesday is split out of the weekday
range rather than added after it.

- Each entry is `<days>=<start>-<cutoff>` or `<days>=off`. `<days>` is one day
  (`mon` … `sun`) or a range in week order (`mon-fri`).
- A day no entry names keeps the default.
- A cutoff earlier than its start crosses midnight: `22:00-06:00` belongs to
  the day it starts on.
- A day named twice, a cutoff equal to its start, or a window that runs past
  the next day's start is refused with a line naming the day.

A repository runs on a night only when both agree: its `schedule:` lists that
day, and the Mac has a window on it.

**Run `enable` again after changing the variable**, in a checkout this Mac
already maintains, since `enable` first registers the checkout it runs in.
launchd does not read Claude Code's settings, so the windows are copied into
the agent when `enable` runs. `/development:schedule-maintenance status` says so when the installed
agent and the variable disagree. The same holds for `CLAUDE_MAINTENANCE_REPORT_DIR`,
and for a plugin update: `status` says when the agent still runs an older
version.

## Keep the Mac ready

A Mac that maintains repositories at night needs:

- **a logged-in user session**, since launchd runs the agent inside it;
- **the Keychain unlocked**, since the bot keys the run signs in with live
  there; with it locked, every night ends as `could-not-start`;
- **sleep disabled**, or at least no sleep through the window. If the Mac
  wakes after a missed start, launchd runs the missed night at once, but a
  night that wakes at or after its cutoff starts nothing and records
  `outside-window` for every repository due;
- **the tools the run uses already allowed** in your Claude Code settings
  (Bash for `git`, `gh` and `zsh`, Edit and Write). The night's session cannot
  answer a permission prompt; one it is denied ends the run without its record;
- **access for `/bin/zsh` to the report folder** while that folder is inside
  `~/Documents`, as the default is: System Settings > Privacy & Security >
  Files and Folders, or Full Disk Access. Without it, no report is written.

A scheduled run never installs anything. A tool that is missing skips the work
that needed it, and the report says so.

## Confirm a bug spec

A bug is fixed in two runs, with you in between.

1. **The first run analyses it.** For an open issue labelled `type:bug` or `bug` that a code
   owner filed, the run appends a bug spec to the issue body: what is observed,
   with a test that fails today; what is expected, and which story, spec or
   charter clause says so; the verdict; and when it counts as fixed. It
   comments once, and changes no code.
2. **You confirm it.** Read the spec. If it is right, apply the `confirmed`
   label as a code owner. If the label is already on, remove it and apply it
   again. If it is wrong, do not apply the label: an unconfirmed bug is never
   fixed. Do not correct the spec's own text. A spec whose text was edited
   cannot be confirmed, with or without the label: the next run that reaches
   the bug analyses it again and replaces the spec, your edit included. An
   edit anywhere else in the issue body after the label voids the confirmation
   until you remove the label and apply it again.
3. **A later run fixes it.** It re-checks the confirmation, then writes the
   falsifying test, shows it failing on the current code and passing with the
   fix, and opens a PR with both results in its body.

A bug whose analysis finds no specification that the current behaviour breaks
gets the verdict *not a bug*: the comment proposes how to reclassify it, and the
run never fixes it. A bug filed by someone who is not a code owner is listed as
needing a code owner to re-file it, and is never analysed. With no `CODEOWNERS`
file, no bug is eligible.

## Mail the report

The nightly report can also arrive as an HTML mail. It is off until you set a
recipient; with none set nothing is sent and nothing warns.

1. **Store the SMTP password in the Keychain**, under the service name the
   script reads and your SMTP account as the account name. Leaving `-w` last
   makes `security` prompt for the password, so it never lands in your shell
   history:

    ```sh
    security add-generic-password -s claude-maintenance-report-smtp \
      -a night-owl@example.com -T /usr/bin/security -w
    ```

2. **Set the mail settings** in your Claude Code settings:

    ```json title="~/.claude/settings.json"
    {
      "env": {
        "CLAUDE_MAINTENANCE_REPORT_MAIL_TO": "night-owl@example.com",
        "CLAUDE_MAINTENANCE_REPORT_SMTP_URL": "smtps://smtp.example.com:465"
      }
    }
    ```

    | Variable | Meaning | Default |
    | --- | --- | --- |
    | `CLAUDE_MAINTENANCE_REPORT_MAIL_TO` | the one address the report goes to | unset: no mail |
    | `CLAUDE_MAINTENANCE_REPORT_SMTP_URL` | `smtps://host:port`, or `smtp://host:port` with STARTTLS | none: required |
    | `CLAUDE_MAINTENANCE_REPORT_SMTP_USER` | the SMTP account, the Keychain item's account name | the recipient |
    | `CLAUDE_MAINTENANCE_REPORT_MAIL_FROM` | the sender address | the account |

3. **Run `/development:schedule-maintenance enable` again** from a checkout
    this Mac already has registered for the repo, since launchd does not read
    Claude Code's settings. Any one registered checkout will do: there is one
    launchd agent per Mac, and every `enable` reinstalls it with the current
    settings.

The subject names the night and the report's *Waiting for a human* count, the
open PRs and advisory stages that wait for your approval or decision:
`Maintenance report 2026-11-30 — 3 waiting for you`. Bug specs to confirm and
parked items are not in that number; they appear only in the report. A send that fails leaves
the report in its folder and the night's outcomes as they are; the wave's log
says `no mail:` and why. These settings stay on the Mac: none of them belongs in
a repository's `.maintenance.yml`.

## Read the report and the log issue

Each night leaves a record in up to three places:

- **the nightly report**, one HTML file across every repository the Mac
  reached: `<date>.html` and an identical `latest.html` in
  `~/Documents/Maintenance Reports`, or in `CLAUDE_MAINTENANCE_REPORT_DIR`.
  It opens with a summary (merged, waiting for a human, bugs awaiting
  confirmation, parked, deferred, could not start), then one section per
  repository, with links to its PRs, issues and log comment;
- **the *Maintenance log* issue** in each repository, labelled
  `maintenance-log`: one comment per run that wrote its own record, naming the
  outcome, when it ran and for how long, and per concern what merged, what waits
  for you, what was parked and why, and what was deferred to a later night. The
  issue is opened on first use and never closed. A night the wave records itself
  appears only in the report and the wave's log;
- **the wave's log on the Mac**, `~/.claude/maintenance-schedule/logs/<date>.log`.

Each repository's night ends with one outcome:

| Outcome | Meaning |
| --- | --- |
| `completed` | the run worked its queue to the end |
| `cut-off` | the cutoff came first; what was not started waits for the next night |
| `could-not-start` | the checkout was gone, dirty, off its default branch or unable to fast-forward, its default branch was unknown, its schedule could not be read, a fetch or the token failed, or the session ended without a record; the reason names which |
| `outside-window` | the wave reached this repository at or after the cutoff |
| `skipped-running` | an earlier run may still be going |

Start with what *waits for you*: PRs to approve when no Approver is wired, bug
specs to confirm, and anything parked. A scheduled run opens no new PR while 5
Maintenance App PRs with no approving review are already open, so PRs left
waiting slow the next nights down.

`/development:schedule-maintenance status` shows, for each registered
repository, its last outcome and reason, and names the newest report.

## Turn it off

In the checkout on that Mac, run:

```text
/development:schedule-maintenance disable
```

It unregisters the checkout. With no repository left, it removes the launchd
agent too, and it takes effect at once.

To stop a repository's schedule on every Mac, set `schedule: false` in its
`.maintenance.yml`, or remove the key. A Mac reads the declaration from its
checkout before the night updates it, so the change stops that Mac only once
its checkout holds it: pull it there, or expect one more night. To skip one day
on one Mac, switch it `off` in `CLAUDE_MAINTENANCE_WINDOWS`, splitting it out of
any range that names it, and run `enable` again in a checkout this Mac
already maintains.
