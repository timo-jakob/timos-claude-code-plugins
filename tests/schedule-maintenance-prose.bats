#!/usr/bin/env bats
#
# #3217: the /development:schedule-maintenance skill's rules, pinned. The
# scripts carry the behaviour; these pins keep the conductor saying what they do,
# and every rule on what to do on a script's exit code has a needle here.

bats_require_minimum_version 1.5.0

load assertions

setup() {
  SKILL_DIR="$(cd "$BATS_TEST_DIRNAME/.." && pwd)/development/skills/schedule-maintenance"
  SKILL="$(cat "$SKILL_DIR/SKILL.md")"
  # one line per paragraph, so a pin does not depend on where a line wraps
  FLAT="$(printf '%s\n' "$SKILL" | tr '\n' ' ' | tr -s ' ')"
}

@test "the skill offers enable, disable and status, and nothing else" {
  contains "$FLAT" '`/development:schedule-maintenance enable|disable|status`'
  [ "$(printf '%s\n' "$SKILL" | grep -c '^## \(enable\|disable\|status\)$')" -eq 3 ]
}

@test "every action runs from the checkout's root, calling each script by its absolute path" {
  contains "$FLAT" 'Run every action from the root of the repo checkout this Mac should maintain'
  contains "$FLAT" "by its absolute path under this skill's base directory, so \`.\` stays that checkout."
  contains "$FLAT" "A non-zero exit a step does not handle is a failure: relay the script's line and stop."
}

@test "enable registers the checkout; with no declaration it offers the short form and installs nothing" {
  contains "$FLAT" '## enable 1. `scripts/registry.zsh add .` - **Exit 3 on a repo with no schedule declared**'
  contains "$FLAT" 'offer the short form — `schedule: true` in `.maintenance.yml`'
  contains "$FLAT" 'Install nothing and stop.'
}

@test "enable on a repo maintained from another checkout relays the line and installs nothing" {
  contains "$FLAT" '- **Exit 3 on a repo already maintained from another checkout**: relay the line, which names that checkout.'
  contains "$FLAT" 'the user runs `disable`, then `enable` again; install nothing and stop.'
}

@test "the skill never writes the declaration or the scripts' files itself" {
  contains "$FLAT" 'Never add the key yourself unless the user asks you to'
  contains "$FLAT" 'The key counts only once it is committed on the default branch of the checkout `add` registers'
  contains "$FLAT" 'never edit the registry, the plist or a record by hand'
}

@test "enable re-installs the agent every time; every day off keeps the repo registered" {
  contains "$FLAT" '2. `scripts/launchd-agent.zsh install` — run it on every `enable`'
  contains "$FLAT" 'Exit 3: say every day is off, so no agent is installed, though the repo stays registered.'
  contains "$FLAT" "Show each day's window from its output, with whether it is the default or an override."
  contains "$FLAT" 'When the checkout has uncommitted changes or is not on its default branch, say that each night it is left so records `could-not-start`.'
}

@test "a night needs the registered checkout left clean on its default branch" {
  contains "$FLAT" 'The registered checkout must be left clean on its default branch: the wave fast-forwards it before each session and never touches a dirty checkout or another branch.'
}

@test "disable unregisters the checkout and removes the agent only with the last repo" {
  contains "$FLAT" '## disable 1. `scripts/registry.zsh remove .` 2.'
  contains "$FLAT" 'When `scripts/registry.zsh list` prints `[]`, run `scripts/launchd-agent.zsh remove`'
  contains "$FLAT" 'and say the agent is gone. Otherwise say which repos still keep it.'
}

@test "status shows each day's window and its source, each repo's last outcome, and a stale agent" {
  contains "$FLAT" "show each day's window and its source, \`default\` or \`override\`"
  contains "$FLAT" '`scripts/launchd-agent.zsh status` — exit 3: no agent is installed.'
  contains "$FLAT" 'Exit 4: relay each stderr line, one per cause.'
  contains "$FLAT" 'When `agree` or `report_dir_agrees` is false, **the installed agent and the variable disagree**'
  contains "$FLAT" 'show both and say that `enable` must run again for the variable to take effect'
  contains "$FLAT" 'When `program_current` is false, the agent runs another `run-wave.zsh`'
  contains "$FLAT" 'say that `enable` must run again for the agent to run this version.'
  # exit 4 alone is no cause: the windows rule is keyed on `agree`, never on the code
  lacks "$FLAT" 'Exit 4: **the installed agent and the variable disagree**'
  contains "$FLAT" 'for each repo, its last outcome'
  contains "$FLAT" 'schedule/runs/<date>/<owner>__<name>.json`, with its `outcome` and `reason`, or `no run yet`'
  contains "$FLAT" "The wave's log is \`~/.claude/maintenance-schedule/logs/<date>.log\`."
}

@test "every script the skill names exists and is executable" {
  local s n=0
  for s in $(printf '%s\n' "$SKILL" | grep -o 'scripts/[a-z-]*\.zsh' | sort -u); do
    [ -x "$SKILL_DIR/$s" ] || { printf 'missing: %s\n' "$s" >&2; return 1; }
    n=$((n + 1))
  done
  [ "$n" -eq 6 ]
}

@test "#3218 status names the newest report and never opens or sends it; a night ends with the report" {
  contains "$FLAT" '4. Name the newest nightly report, `latest.html` in the folder the agent writes to, step 2'"'"'s `installed_report_dir`, when it exists. Never open it or send it anywhere. When it does not exist but step 3 found a record, say that no report was written and point at the `no report:` line in the wave'"'"'s log;'
  contains "$FLAT" 'Each night ends with one report across every repo the wave reached: `scripts/build-nightly-report.zsh`'
  contains "$FLAT" "in \`CLAUDE_MAINTENANCE_REPORT_DIR\` (from Claude Code's \`settings.json\` \`env\`; default \`~/Documents/Maintenance Reports\`)."
  contains "$FLAT" 'a changed `CLAUDE_MAINTENANCE_REPORT_DIR` takes effect once `enable` runs again.'
  contains "$FLAT" 'so a changed `CLAUDE_MAINTENANCE_WINDOWS` or `CLAUDE_MAINTENANCE_REPORT_DIR` takes effect.'
}

@test "#3220 mailing the report is optional, the script's, and only through enable; the skill never sends one" {
  contains "$FLAT" 'Mailing that report is optional (#3220): `scripts/send-nightly-report.zsh`, whose header is the contract, sends it as an HTML mail only when `CLAUDE_MAINTENANCE_REPORT_MAIL_TO` is set, with the SMTP password read from the Keychain.'
  contains "$FLAT" 'The mail settings reach the agent only through `enable` too.'
  contains "$FLAT" 'The check does not read the mail settings: never present its exit 0 as those agreeing, and say that a mail setting added, changed or removed since the last `enable` takes effect only once `enable` runs again.'
  contains "$FLAT" 'Never send a mail yourself, and never write an address or account name into a repository file.'
}
