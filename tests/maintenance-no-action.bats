#!/usr/bin/env bats
#
# #3978: what the maintenance orchestrator does with a worktree agent that
# returned no commit. A planner group's agent that found nothing to change ends
# its stage as `no_action`; every other return without a commit is `escalated`
# with no PR; the coverage improver (Stage 0) is always `escalated` and halts
# its language. This suite pins those rules in SKILL.md (Phase 8, the resume
# rules, Phase 9), in reference/report.md and in ARCHITECTURE.md, and runs the
# commit check on a real branch. The telemetry builder's side is
# tests/build-maintenance-telemetry-record.bats.

bats_require_minimum_version 1.5.0
load assertions

setup() {
  unset GIT_DIR GIT_WORK_TREE GIT_COMMON_DIR GIT_INDEX_FILE
  export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null GIT_CONFIG_NOSYSTEM=1
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  SKILL="$REPO_ROOT/development/skills/maintenance/SKILL.md"
  REPORT="$REPO_ROOT/development/skills/maintenance/reference/report.md"
  ARCH="$REPO_ROOT/ARCHITECTURE.md"
}

# File $1 between the line that starts with $2 and the next line that starts
# with $3, whitespace-collapsed, so a needle may span a line break.
between() {
  awk -v a="$2" -v b="$3" '
    !on && index($0, a) == 1 { on = 1; print; next }
    on && index($0, b) == 1 { exit }
    on { print }
  ' "$1" | tr -s '[:space:]' ' '
}
section() { between "$SKILL" "### An agent that returned no commit (#3978)" "### "; }

# ------------------------------------------------- what counts as no action

@test "no action: the orchestrator checks the branch and the worktree itself, before anything is pushed" {
  local s; s="$(section)"
  contains "$s" "Two agents are checked here before anything is pushed: a planner group's worktree agent (step 3 above) and the coverage improver (Stage 0)."
  contains "$s" "A vendor-PR group and an advisory group have no worktree and never take this section."
  contains "$s" "Look at the branch and the worktree yourself; never rely on the agent's report alone:"
  contains "$s" 'git -C "<repo.path>" rev-list --count "<branch>" --not "<base_branch>" "origin/<base_branch>"'
  contains "$s" 'git -C "<worktree_path>" status --porcelain'
  contains "$s" "**At least one commit beyond the base → this section does not apply**: go on exactly as the stage's own steps say."
  contains "$s" "A command that fails on a branch or worktree that still exists proves nothing: push nothing, and take the \`escalated\` ending below with its stderr as the \`reason\`."
}

@test "no action: every condition is stated, the absent and the malformed array included" {
  local s; s="$(section)"
  contains "$s" "**It is no action only when all of these hold:**"
  contains "$s" "the agent is a planner group's, never the coverage improver;"
  contains "$s" "its result is readable: \`actions_taken\` and \`unable_to_fix\` are both there and both arrays. A missing or malformed one makes the result unreadable. A report in prose, a return whose final message carries no JSON object with these arrays, is always an unreadable result, whatever headings it has or lacks. Prose before that object is not read and never makes the result unreadable;"
  lacks "$s" "#4010"
  contains "$s" "\`actions_taken\`, \`actions_requiring_review\` and \`unable_to_fix\` are all empty. An absent \`actions_requiring_review\` counts as empty; one that is there but is no array makes the result unreadable;"
  contains "$s" "its branch has no commit beyond the base, and its worktree has no uncommitted change;"
}

@test "no action: a removed worktree counts as unchanged, a dirty main workspace stays a contract violation" {
  local s; s="$(section)"
  contains "$s" "When the runtime has already removed the worktree and its branch because the agent changed nothing, skip both commands: that counts as no commit and no uncommitted change."
  contains "$s" "a missing worktree branch beside a dirty main workspace is still surfaced as a quality bug, and is never no action."
  # step 3's own rule stands
  contains "$(tr -s '[:space:]' ' ' < "$SKILL")" "**If the agent returns no worktree branch but the main workspace is dirty, that's a contract violation**"
}

@test "no action: nothing is pushed, no PR, no superseded close, no CI, and the next group follows" {
  local s; s="$(section)"
  contains "$s" "In all three, push nothing, open no PR, close no superseded PR, and run no CI cycle and no approval gate:"
  contains "$s" "**No action** → record the stage as \`no_action\` with \`pr: null\`, remove its worktree if it is still there (\`git worktree remove\`, as in the CI cycle), and continue with the next group."
}

@test "no action: step 3 sends a commitless group past the push, the PR and the CI cycle" {
  local s; s="$(between "$SKILL" "3. **Wait for the agent**" "4. **Push**")"
  contains "$s" "**Then check whether the agent committed**, as § *An agent that returned no commit* below says. Without a commit, that section ends the stage: steps 4–7 do not run for this group, and you go on to step 8."
}

@test "the commit check reads 0 on an untouched branch, even with the local base behind origin, and counts a commit" {
  # the command as SKILL.md states it, its placeholders filled in
  local r="$BATS_TEST_TMPDIR/r" cmd
  cmd="$(grep -F 'rev-list --count "<branch>"' "$SKILL")"
  [ "$(grep -c . <<<"$cmd")" -eq 1 ]
  cmd="${cmd//<repo.path>/$r}"
  cmd="${cmd//<branch>/agent}"
  cmd="${cmd//<base_branch>/main}"
  git init -q -b main "$r"
  g() { git -C "$r" -c user.name=t -c user.email=t@example.invalid "$@"; }
  g commit -q --allow-empty -m base
  g switch -q -c agent
  g commit -q --allow-empty -m "merged upstream"
  g update-ref refs/remotes/origin/main agent   # origin is one ahead of local main
  run bash -c "$cmd"
  [ "$status" -eq 0 ]
  [ "$output" = "0" ]
  g commit -q --allow-empty -m "the agent's fix"
  run bash -c "$cmd"
  [ "$status" -eq 0 ]
  [ "$output" = "1" ]
}

# --------------------------------------------- no commit, but not no action

@test "a commitless return that is not no action is escalated with its entries and needs attention" {
  local s; s="$(section)"
  contains "$s" "it returned entries, failed or timed out, returned an unreadable result, left uncommitted changes, or broke step 3's contract → record the stage as \`escalated\` with \`pr: null\`."
  contains "$s" "Keep what it returned verbatim in \`returned_entries\`, and give a \`reason\` when it returned no entry or an unreadable result. The \`reason\` of a report in prose is that report's text, verbatim. Phase 9 reports it as needing attention."
  contains "$s" "Leave a worktree with uncommitted changes in place, name its path in the \`reason\`, and commit nothing for the agent. Continue with the next group."
  # the uncommitted branch of *Agents commit before returning* takes the same ending
  contains "$(between "$SKILL" "### Agents commit before returning" "## Phase 9")" "do not silently bridge it. § *An agent that returned no commit* records its stage as \`escalated\`."
}

@test "Phase 9 lists a commitless escalation as needing attention, for languages and topics alike" {
  local line="- [<tool>] no commit, so no PR was opened: <each returned entry verbatim, and the reason when one is recorded>"
  contains "$(between "$SKILL" "! Needs your attention:" "⚖ Advisory")" "$line"
  contains "$(between "$SKILL" "! Stages requiring your review (N):" "<If any stage observed")" "$line"
}

# ----------------------------------------------------------------- Stage 0

@test "Stage 0: any return without a commit is escalated, never no_action, and halts the language" {
  local s; s="$(section)"
  contains "$s" "**The coverage improver** — any return without a commit, even with every array empty → record \`stage0-<lang>\` as \`escalated\` with \`pr: null\`, its \`returned_entries\` and \`reason\` kept in the same way, and never as \`no_action\`. Phase 9 reports it as needing attention."
  contains "$s" "It halts that language as an escalated Stage 0 does: do not re-invoke its dispatcher, so none of its planner groups run. The other languages and topics go on."
}

@test "Stage 0: the commit check comes before the budget check and the push" {
  local s; s="$(between "$SKILL" "### Stage 0 — coverage improver" "### Stages 1..N")"
  local before="${s%%Under \`--scheduled\`, check the budget first*}"
  contains "$before" "**Before anything else, the budget check included, check whether the improver committed** (§ *An agent that returned no commit*). Without a commit, that section's Stage 0 rule ends the stage and nothing below runs."
  lacks "$before" "**Push the branch**"
  contains "$s" "An improver that returned without a commit halts its language the same way, with no PR"
  contains "$(tr -s '[:space:]' ' ' < "$SKILL")" "A Stage 0 that ended \`escalated\` is never re-invoked (#3978)."
}

@test "Phase 9 reports a halted Stage 0 as needing attention, and its language is never clean" {
  contains "$(between "$SKILL" "! Stages requiring your review (N):" "<If any stage observed")" "- [stage 0: coverage] no commit, so no PR was opened: <each returned entry verbatim, and the reason when one is recorded>. <lang> is halted: its planner did not run, so none of its groups ran."
  contains "$(tr -s '[:space:]' ' ' < "$SKILL")" "Neither is a language halted because its improver returned no commit (#3978): its Stage 0 line under *Stages requiring your review* is what it reports."
}

# ----------------------------------------------------------------- Phase 9

@test "Phase 9 names every no_action group in the topic block and in the language block" {
  local line="- [<tool>] <description> — the agent found nothing to change; no PR was opened"
  local topic lang
  topic="$(between "$SKILL" "--- <topic> ---" "--- end <topic> ---")"
  lang="$(between "$SKILL" "--- <lang> ---" "--- end <lang> ---")"
  contains "$topic" "<If any topic stage ended no_action — one line per group (#3978):> ✓ Nothing needed changing (<N>): $line"
  contains "$topic" "an advisory or no_action stage counts as processed"
  contains "$lang" "<If any stage ended no_action — one line per group (#3978):> ✓ Nothing needed changing (N): $line"
}

# ------------------------------------------------------------------ resume

@test "the stage record: both commitless endings are reached from agent_spawned with pr null" {
  local s; s="$(between "$SKILL" "### Per-stage checkpoint records" "**Resuming into Phase 8**")"
  contains "$s" "A worktree agent that returned without a commit moves \`agent_spawned\` → \`no_action\` or \`escalated\` directly, with \`pr: null\`"
  contains "$s" '"pr": null, "status": "no_action" }'
  contains "$s" '"unable_to_fix": ["<each entry, verbatim>"]'
}

@test "resume: a no_action stage is skipped, spawns no agent and is passed as inherited" {
  local s; s="$(between "$SKILL" "**Resuming into Phase 8**" "### Identity")"
  contains "$s" "\`status: no_action\` → skip the stage and spawn no agent for it; Phase 9 names its group again, and the restored stage is passed to the telemetry builder with \`inherited: true\`."
  contains "$s" "or already ended \`advisory\`, \`no_action\`, or \`escalated\` without a commit, with \`\"inherited\": true\`"
}

@test "resume: a commitless escalation is skipped too, and a halted language stays halted" {
  local s; s="$(between "$SKILL" "**Resuming into Phase 8**" "### Identity")"
  contains "$s" "so with \`pr: null\` → skip the stage and spawn no agent for it; Phase 9 reports its recorded entries and reason again, and it too is passed with \`inherited: true\`."
  contains "$s" "When it is a \`stage0-<lang>\`, the language its key names stays halted: that language's dispatcher is not re-invoked and none of its groups run. Every other language goes on, its own Stage 0 included."
}

@test "the stage record: a Stage 0 key names its language, one record per language (#4017)" {
  local s; s="$(between "$SKILL" "### Per-stage checkpoint records" "**Resuming into Phase 8**")"
  contains "$s" "one JSON object keyed by stage (\`stage0-<lang>\` for that language's Stage 0, then the planner group ids in batch order)"
  contains "$s" '{ "stage0-<lang>": { "group": "coverage",'
  contains "$s" "\`<lang>\` is the dispatch target whose response held the \`improver_result\`, spelled as \`phase6-plan\` keys it, for example \`stage0-python\`. More than one language can run a Stage 0 in one run, and each keeps a record of its own."
  contains "$(between "$SKILL" "### Stage 0 — coverage improver" "### Stages 1..N")" "\`phase8-stages\` records no \`stage0-<lang>\` for it"
}

@test "resume: a bare stage0 of an older checkpoint halts every language phase6-plan leaves unplanned (#4017)" {
  local s; s="$(between "$SKILL" "**Resuming into Phase 8**" "### Identity")"
  contains "$s" "A bare \`stage0\`, which a checkpoint saved before #4017 can hold, names no language: halt every language whose \`phase6-plan\` response holds an \`improver_result\` and no \`plan\`, and name them in Phase 9."
}

# --------------------------------------------- the run record and the contract

@test "report.md: a no_action stage is in none of the scheduled record's lists" {
  contains "$(tr -s '[:space:]' ' ' < "$REPORT")" "**A \`no_action\` stage goes into none of these lists** (#3978): it needs no human and was not put off, so it is neither parked nor deferred, and only the Phase 9 summary names it;"
}

@test "ARCHITECTURE.md: no_action is in the outcome table and in the refused states" {
  local s refused
  s="$(between "$ARCH" "## Maintenance telemetry (#1228)" "### ")"
  contains "$s" "| \`no_action\` | \`success\` — a planner group's agent found nothing to change, so nothing was pushed and no PR opened (#3978) |"
  contains "$s" "A stage whose worktree agent returned no commit (#3978), \`no_action\` or \`escalated\` with \`pr: null\`, adds a worked group and no \`prs\` entry too."
  contains "$s" "or already ended \`advisory\`, \`no_action\`, or \`escalated\` without a commit (\`inherited: true\`"
  contains "$s" "Each language's Stage 0 has its own \`phase8-stages\` key, \`stage0-<lang>\` (#4017). The builder also reads a bare \`stage0\`, from a checkpoint saved before that, as a Stage 0."
  contains "$s" "the lowest number when several languages opened one (#4017)"
  contains "$(tr -s '[:space:]' ' ' < "$ARCH")" "its \`stage0-<lang>\` record, whose key names the language (#4017), ends \`escalated\`, and that language halts (#3978)."
  refused="${s#*\*\*Refused states.\*\*}"
  contains "$refused" "a \`no_action\` stage with a PR; a \`no_action\` Stage 0, since a coverage improver that returned no commit is always \`escalated\` (#3978);"
}

@test "the docs pages state the commitless endings" {
  contains "$(tr -s '[:space:]' ' ' < "$REPO_ROOT/docs/explanation/workflow-maintenance.md")" "An agent that found nothing to change ends its group here: nothing is pushed, no PR is opened, and the summary says so. One that made no commit for any other reason is escalated without a PR. A coverage improver that made no commit is always escalated, and its language is not planned in this run."
  contains "$(cat "$REPO_ROOT/docs/how-to/read-pipeline-telemetry.md")" "\`worked\` (a group whose agent found nothing to change included)"
  contains "$(cat "$REPO_ROOT/docs/how-to/read-pipeline-telemetry.md")" "\`pr\` is the lowest number when several languages opened one"
}
