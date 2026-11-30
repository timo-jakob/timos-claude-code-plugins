#!/usr/bin/env bats
#
# #3217: the /development:schedule-maintenance skill's rules, pinned. The
# scripts carry the behaviour; these pins keep the conductor saying what they do.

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

@test "enable on a repo with no declaration offers the short form and installs nothing" {
  contains "$FLAT" 'Exit 3 on a repo with no schedule declared'
  contains "$FLAT" 'offer the short form — `schedule: true` in `.maintenance.yml`'
  contains "$FLAT" 'Install nothing and stop.'
  contains "$FLAT" "A non-zero exit a step does not handle is a failure: relay the script's line and stop."
}

@test "the skill never writes the declaration or the scripts' files itself" {
  contains "$FLAT" 'Never add the key yourself unless the user asks you to'
  contains "$FLAT" 'never edit the registry, the plist or a record by hand'
}

@test "enable re-installs the agent every time, so a changed variable takes effect" {
  contains "$FLAT" '`scripts/launchd-agent.zsh install` — run it on every `enable`'
  contains "$FLAT" "Show each day's window from its output, with whether it is the default or an override."
}

@test "disable removes the agent only with the last repo" {
  contains "$FLAT" 'When `scripts/registry.zsh list` prints `[]`, run `scripts/launchd-agent.zsh remove`'
  contains "$FLAT" 'and say the agent is gone. Otherwise say which repos still keep it.'
}

@test "status shows each day's window and its source, each repo's last outcome, and a disagreement" {
  contains "$FLAT" "show each day's window and its source, \`default\` or \`override\`"
  contains "$FLAT" 'for each repo, its last outcome'
  contains "$FLAT" 'Exit 4: **the installed agent and the variable disagree**'
  contains "$FLAT" 'show both and say that `enable` must run again for the variable to take effect'
  contains "$FLAT" 'schedule/runs/<date>/<owner>__<name>.json`, with its `outcome` and `reason`, or `no run yet`'
}

@test "every script the skill names exists and is executable" {
  local s n=0
  for s in $(printf '%s\n' "$SKILL" | grep -o 'scripts/[a-z-]*\.zsh' | sort -u); do
    [ -x "$SKILL_DIR/$s" ] || { printf 'missing: %s\n' "$s" >&2; return 1; }
    n=$((n + 1))
  done
  [ "$n" -eq 4 ]
}
