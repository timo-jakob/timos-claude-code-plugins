#!/usr/bin/env bats
#
# Round subagents (#1935, #1936, epic #1933) — the review loop's panel, decide
# and fix work runs in fresh subagents, and the conductor reads only their
# verdicts.
#
# The rule is prose in `development/skills/resolve-issue/reference/review-loop.md`
# (*Round subagents — the conductor reads only verdicts (#1935)*, with its
# *Panel subagent brief*, *Fix subagent brief* and *Decide subagent brief*) plus
# three thin plugin agents. Nothing a script runs can see a driving session
# dispatch a subagent, so a needle sweep is what holds it. One test per
# acceptance criterion of #1935 and of #1936, each anchored by heading or quoted
# phrase, never by line number (#1189).
#
# Every needle is matched against whitespace-squeezed text, so a reflow cannot
# retire a pin. A needle pins WORDING: a correct rephrase reds it, and the red
# means "update the needle in the same change", not "relax it".

bats_require_minimum_version 1.5.0

load assertions

setup() {
  export HOME="$BATS_TEST_TMPDIR/home"  # the user-level telemetry default stays out of the real ~/.claude (#1972)
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  REF="$REPO_ROOT/development/skills/resolve-issue/reference"
  PROTO="$REF/review-loop.md"
  # #2055 split review-loop.md into shards under review-loop/: the Round
  # subagents section is subagents.md plus the four briefs/*.md, in that order.
  RL="$REF/review-loop"
  SUBS="$RL/subagents.md"
  # #3293 moved the verdict recovery arms out of subagents.md into their own shard.
  ARMS="$RL/recovery-arms.md"
  BRIEFS="$RL/briefs"
  AGENTS="$REPO_ROOT/development/agents"
  HEADING='### Round subagents — the conductor reads only verdicts (#1935)'
}

# Print the lines of $1 from the line equal to $2 up to (not including) the next
# line starting with one of the prefixes in $3 (a `|`-separated list), or EOF.
# Fails when the start line is absent, so a renamed heading reds every test.
section_of() {
  awk -v start="$2" -v stops="$3" '
    BEGIN { n = split(stops, s, "|") }
    $0 == start { on = 1; print; next }
    on { for (i = 1; i <= n; i++) if (index($0, s[i]) == 1) exit; print }
  ' "$1" | {
    local out
    out="$(cat)"
    [ -n "$out" ] || { printf 'section not found: %s in %s\n' "$2" "$1" >&2; return 1; }
    printf '%s' "$out"
  }
}

squeeze() { LC_ALL=C tr -s '[:space:]' ' '; }

# Every file of the split review loop (#2055): the index and every shard.
loop_files() { printf '%s\n' "$PROTO" "$RL"/*.md "$BRIEFS"/*.md; }
# How many lines across the whole split review loop equal $1 exactly.
loop_count() { loop_files | xargs cat | grep -cxF -- "$1"; }
# A shard carries no frozen-span sentinel, open or close (#2055: the section's
# shards replace "after the last frozen span closes and opens none").
no_sentinels() { [ -z "$(grep -E '^<!-- /?moved: ' "$1")" ]; }

# The whole Round subagents section (its #### briefs included), squeezed. After
# #2055 it is subagents.md's section followed by the four brief shards, each
# from its #### heading to the next ### or ## heading, as before the split.
load_section() {
  local b part
  section="$(section_of "$SUBS" "$HEADING" '### |## ')" || return 1
  for b in Panel Fix Decide Risk; do
    part="$(section_of "$BRIEFS/$(printf '%s' "$b" | tr '[:upper:]' '[:lower:]').md" \
      "#### $b subagent brief" '### |## ')" || return 1
    section="$section"$'\n'"$part"
  done
  section="$(printf '%s' "$section" | squeeze)"
  [ -n "$section" ]
}
load_panel_brief() {
  panel="$(section_of "$BRIEFS/panel.md" '#### Panel subagent brief' '#### |### |## ' | squeeze)"
  [ -n "$panel" ]
}
load_fix_brief() {
  fix="$(section_of "$BRIEFS/fix.md" '#### Fix subagent brief' '#### |### |## ' | squeeze)"
  [ -n "$fix" ]
}

# #2034: a round dispatch that launched in the background anyway is waited on
# in-turn by its verdict-file loop — never by a turn that ends with none armed,
# which on an E3 child returns the child conductor to its parent mid-round —
# and a verdict still missing at the bound is a stall. Asserted over $1 rather
# than $section so the mutation controls below drive the SAME pins over a
# mutated copy. Every line carries `|| return 1`: under `run` a failed helper
# must end the function, not fall through to a later passing pin.
_background_wait_pins() {
  local s="$1"
  # the scope pointer hands the background case here, not to How to wait
  contains "$s" '**How to wait** governs only the gate — it is not restated here. A round dispatch that launched in the background anyway is waited on in-turn, as *A background round dispatch* below says.' || return 1
  lacks "$s" 'governs only the gate and a dispatch that did launch in the background' || return 1
  contains "$s" '**A background round dispatch is waited on in-turn (#2034).**' || return 1
  contains "$s" 'the conductor waits for that dispatch'"'"'s `<work-dir>/verdict-<R>-<kind>.json` with the verdict-file loop of `core.md`'"'"'s end-the-turn wait rule — one background `until` loop on that file, never `Monitor` and never a foreground Bash poll (#3044) — then reads it with `round-handoff.zsh read-verdict`.' || return 1
  contains "$s" 'This holds on the single-issue flow and the epic E3 child flow alike: an E3 child conductor is itself a subagent, and one that ended its turn would return to its parent mid-round' || return 1
  contains "$s" 'When a `round-panel`, `round-fix`, `round-decide` or `round-risk` dispatch launched in the background anyway — the flag left out, or ignored — the conductor waits' || return 1
  contains "$s" 'The bound is an elapsed-time ceiling inside the loop: set it generous enough for that kind'"'"'s whole job — a panel, which fans out to reviewers, is routinely the longest — since a bound that expires on a healthy subagent spends the stall retry.' || return 1
  contains "$s" 'A verdict still missing when the loop prints `verdict-stalled` is a stall, but the stall retry above applies to it only once that background dispatch is stopped and confirmed ended, so no two subagents of one round and kind ever run at once; the re-dispatch is made in the foreground.' || return 1
  contains "$s" 'A background dispatch that cannot be stopped is report-and-stop, never re-dispatched.' || return 1
}

# --- AC 1: the section, its two briefs, outside every frozen span -------------

@test "AC1: review-loop.md has the Round subagents heading and both brief sub-headings, once each" {
  # #2055: once across the split review loop, each in its own shard.
  [ "$(loop_count "$HEADING")" -eq 1 ]
  [ "$(loop_count '#### Panel subagent brief')" -eq 1 ]
  [ "$(loop_count '#### Fix subagent brief')" -eq 1 ]
  [ "$(grep -cxF "$HEADING" "$SUBS")" -eq 1 ]
  [ "$(grep -cxF '#### Panel subagent brief' "$BRIEFS/panel.md")" -eq 1 ]
  [ "$(grep -cxF '#### Fix subagent brief' "$BRIEFS/fix.md")" -eq 1 ]
}

@test "AC1: the section sits after the last frozen span closes and opens none" {
  # #2055: the frozen spans live in the step shards; the section's own shards
  # (subagents.md and every brief) carry no sentinel, open or close.
  local f
  [ -n "$(loop_files | xargs grep -l '^<!-- /moved: ')" ]
  for f in "$SUBS" "$BRIEFS"/*.md; do
    no_sentinels "$f"
  done
}

@test "AC1: both briefs sit inside the Round subagents section" {
  load_section
  contains "$section" '#### Panel subagent brief'
  contains "$section" '#### Fix subagent brief'
}

# --- AC 2: depth budget -------------------------------------------------------

@test "AC2: the section states the depth budget for both flows and the fix subagent's" {
  load_section
  # #3536: the round workflow dispatches every round subagent and every reviewer
  contains "$section" 'every round: the round workflow → each round subagent and each reviewer, side by side at one level; no round subagent dispatches another (#3536);'
  contains "$section" 'the panel subagent dispatches nothing'
  lacks "$section" 'panel subagent (1) → reviewers (2)'
  contains "$section" 'the fix subagent dispatches nothing'
}

@test "AC2: no round subagent declares the Agent tool, and no panel raises no-agent-tool (#3536)" {
  load_section
  contains "$section" 'A subagent the round workflow starts is given no `Agent` tool, so no round subagent declares one, and the panel lists its reviewers for the workflow to dispatch rather than dispatching them (#3536).'
  contains "$section" 'The `no-agent-tool` cause stays in the panel'"'"'s closed set, but no panel raises it any more.'
  lacks "$section" 'returns `failed` / `no-agent-tool`, and the conductor reports and stops'
}

# --- AC 3: dispatch mechanism, exactly one branch -----------------------------

@test "AC3: exactly one dispatch branch holds, per ARCHITECTURE.md's probe record" {
  load_section
  local arch probe_passed=0
  arch="$(squeeze < "$REPO_ROOT/ARCHITECTURE.md")"
  contains "$arch" '**Subagent dispatch mechanism.**'
  case "$arch" in
    *'The four subagent kinds ship as **plugin agents**'*) probe_passed=1 ;;
  esac
  if [ "$probe_passed" -eq 1 ]; then
    [ -f "$AGENTS/round-panel.md" ]
    [ -f "$AGENTS/round-fix.md" ]
    # #3536: the panel dispatches nothing, so it declares no Agent tool
    [ "$(grep -cx 'tools: Read, Grep, Glob, Bash' "$AGENTS/round-panel.md")" -eq 1 ]
    [ "$(grep -cx 'tools: Read, Edit, Write, Grep, Glob, Bash' "$AGENTS/round-fix.md")" -eq 1 ]
    [ "$(grep -cx 'name: round-panel' "$AGENTS/round-panel.md")" -eq 1 ]
    # #2943: the panel is procedural, so it runs at effort low on an unchanged model.
    [ "$(grep -cx 'effort: low' "$AGENTS/round-panel.md")" -eq 1 ]
    [ "$(grep -cx 'model: opus' "$AGENTS/round-panel.md")" -eq 1 ]
    [ "$(grep -cx 'name: round-fix' "$AGENTS/round-fix.md")" -eq 1 ]
    # #3467: the round workflow dispatches the steps it owns; the conductor keeps
    # only the red gate's fix dispatch.
    contains "$section" 'The round workflow makes every dispatch of a step it owns (`workflow-round.md`); the conductor'"'"'s own is the `round-fix` dispatch on a red gate.'
    lacks "$section" 'The conductor dispatches `subagent_type: round-panel` and `subagent_type: round-fix`'
    contains "$section" 'one fresh subagent per job — a recovery or a retry is a **new** dispatch, never a resumed one'
    # #2022: the conductor's own round dispatches run in the foreground, since
    # on an E3 child they are nested and would default to a background launch.
    contains "$section" 'Make every `round-panel`, `round-fix`, `round-decide` and `round-risk` dispatch in the foreground (`run_in_background: false`), as ARCHITECTURE.md'"'"'s *Subagent dispatch mechanism* records: in the epic E3 child flow the conductor is itself a subagent, so its own dispatch is nested and defaults to a background launch, which returns before the verdict is written.'
    # …and it carves the foreground dispatch out of #1513's wait rule by
    # POINTING at it; tests/round-boundary-wait.bats counts it as a pointer site.
    # #2034 narrowed it to the gate alone.
    contains "$section" 'A foreground dispatch returns its verdict in the same turn, so the conductor carries straight on: **How to wait** governs only the gate — it is not restated here.'
    _background_wait_pins "$section"
    lacks "$section" 'subagent_type: general-purpose'
  else
    [ -z "$(ls "$AGENTS"/round-*.md 2>/dev/null)" ]
    contains "$section" 'subagent_type: general-purpose'
  fi
}

@test "#2034 AC3 non-vacuity: restoring the scope pointer's background half reds the pins" {
  # The pre-#2034 wording, which sent a background round dispatch to How to
  # wait's end-the-turn rule.
  load_section
  local old new mutated
  old='**How to wait** governs only the gate — it is not restated here.'
  new='**How to wait** governs only the gate and a dispatch that did launch in the background — it is not restated here.'
  mutated="${section/"$old"/"$new"}"
  [ "$mutated" != "$section" ]
  run _background_wait_pins "$mutated"
  [ "$status" -ne 0 ]
}

@test "#2034 AC3 non-vacuity: a background round dispatch that ends the turn reds the pins" {
  load_section
  local old new mutated
  old='is waited on in-turn (#2034).'
  new='is waited on by ending the turn (#2034).'
  mutated="${section/"$old"/"$new"}"
  [ "$mutated" != "$section" ]
  run _background_wait_pins "$mutated"
  [ "$status" -ne 0 ]
}

@test "#2034 AC3 non-vacuity: dropping the stall clause reds the pins" {
  load_section
  local old mutated
  old='A verdict still missing when the loop prints `verdict-stalled` is a stall, but the stall retry above applies to it only once that background dispatch is stopped and confirmed ended, so no two subagents of one round and kind ever run at once; the re-dispatch is made in the foreground.'
  mutated="${section/"$old"/}"
  [ "$mutated" != "$section" ]
  run _background_wait_pins "$mutated"
  [ "$status" -ne 0 ]
}

@test "#2034 AC3 non-vacuity: a stall retry that skips stopping the background dispatch reds the pins" {
  load_section
  local old new mutated
  old='applies to it only once that background dispatch is stopped and confirmed ended, so no two subagents of one round and kind ever run at once;'
  new='applies to it unchanged;'
  mutated="${section/"$old"/"$new"}"
  [ "$mutated" != "$section" ]
  run _background_wait_pins "$mutated"
  [ "$status" -ne 0 ]
}

@test "#2034 AC3 non-vacuity: dropping the decide and risk kinds from the rule reds the pins" {
  load_section
  local old new mutated
  old='When a `round-panel`, `round-fix`, `round-decide` or `round-risk` dispatch'
  new='When a `round-panel` or `round-fix` dispatch'
  mutated="${section/"$old"/"$new"}"
  [ "$mutated" != "$section" ]
  run _background_wait_pins "$mutated"
  [ "$status" -ne 0 ]
}

@test "AC3: round-fix's tools line carries no Agent" {
  [ -f "$AGENTS/round-fix.md" ] || skip "general-purpose branch: no round-fix agent ships"
  local tools
  tools="$(grep '^tools:' "$AGENTS/round-fix.md")"
  [ -n "$tools" ]
  lacks "$tools" 'Agent'
}

@test "AC3: each agent body points at its brief" {
  [ -f "$AGENTS/round-panel.md" ] || skip "general-purpose branch: no round agents ship"
  contains "$(squeeze < "$AGENTS/round-panel.md")" '*Panel subagent brief*'
  contains "$(squeeze < "$AGENTS/round-fix.md")" '*Fix subagent brief*'
}

# --- AC 4: contract usage -----------------------------------------------------

@test "AC4: the conductor writes handoffs and reads verdicts through round-handoff.zsh" {
  load_section
  contains "$section" 'The conductor writes every handoff with `round-handoff.zsh write-handoff'
  contains "$section" 'reads every verdict with `round-handoff.zsh read-verdict'
}

@test "AC4: a subagent writes its verdict only through round-handoff.zsh write-verdict" {
  load_section
  contains "$section" 'writes its verdict only with `round-handoff.zsh write-verdict'
}

# --- AC 5: the gate stays with the conductor ----------------------------------

@test "AC5: no subagent touches the gate; the conductor mints T and launches the gate" {
  load_section
  contains "$section" 'No subagent launches or waits on the gate.'
  # #3467: waiting on the gate and dispatching the panel are the round workflow's.
  contains "$section" 'It mints `T` and launches the detached gate — *The round boundary is concurrent* above'
  lacks "$section" 'waits on it, and dispatches the panel subagent while the gate runs'
  contains "$section" "The panel handoff's \`tree_id\` is \`T\`."
}

# --- AC 6: carry precondition -------------------------------------------------

@test "AC6: the carry precondition is report-and-stop" {
  load_section
  contains "$section" 'An absent, zero-byte or unreadable carry is report-and-stop.'
  contains "$section" 'Before writing a panel handoff for any round ≥ 2, run step 1'"'"'s read-before-plan check — `jq length` on `<work-dir>/verify-<R>.json`'
}

# --- AC 7: the panel brief's outputs ------------------------------------------

@test "AC7: the panel writes the round's aggregate, never the dispatch sink" {
  load_panel_brief
  contains "$panel" '`<work-dir>/findings-round-<R>.json`, never to the dispatch sink `findings_path`'
}

@test "AC7: on a carried round the panel persists the carry lines and the accounting and checks every reviewer" {
  load_panel_brief
  contains "$panel" '`<work-dir>/carry-lines-<R>.txt`'
  contains "$panel" '`<work-dir>/carry-round-<R>.json`'
  contains "$panel" 'Check that every carried entry was accounted for by its owning dimension'"'"'s reviewer'
  # #2010: one owner per entry — the TOTALs are the checksum across owners
  contains "$panel" 'judged by the per-entry lines, whose checksum is that the reviewers'"'"' TOTALs sum to the length of the file step 1 split;'
  lacks "$panel" 'Check that every reviewer accounted for the carry'
}

@test "#2010: the panel splits the carry by owner and hands each reviewer only its own dimension's path" {
  load_panel_brief
  contains "$panel" '**On a carried round, split the carry by owner (#2010):** run `review-dispatch.zsh split-carry --fix-verification <work_dir>/verify-<round>.json`'
  contains "$panel" 'never write `verify-<round>.json`, which stays the loop'"'"'s carry'
  # a split failure takes an EXISTING cause — the verdict vocabulary is unchanged
  contains "$panel" 'an exit 1, or a second exit 2, is `failed` / `fix-verification-unreadable`'
  contains "$panel" 'each reviewer'"'"'s Fix verification line names only the path the map gives its own dimension, and a reviewer whose dimension the map does not hold gets no such line'
  # carry-redispatch: grouped by dimension, owners only, flat v1 handoff kept
  contains "$panel" 'Step 1'"'"'s split runs on `verify-<R>-carry.json` instead, so `carry_entries` are grouped by `dimension` and step 2 lists **only** each group'"'"'s owning reviewer (#2010) — never the whole panel'
  contains "$panel" 'a dimension with no group is not listed, which is not `dimension-not-run`'
  contains "$panel" 'the handoff'"'"'s `carry_entries` stay the flat `round-handoff/v1` array'
  # carry-repair still rebuilds from the lines, now one owner's line per entry
  contains "$panel" 'Read `<work-dir>/carry-lines-<R>.txt` — one owning reviewer'"'"'s line per entry since #2010 — rebuild `<work-dir>/carry-round-<R>.json` from those lines'
}

@test "AC7: the panel writes a panel verdict" {
  load_panel_brief
  contains "$panel" 'Write a `panel` verdict'
  contains "$panel" 'Then return the outcome document below as the whole of your result.'
}

@test "AC7: the panel works in worktree_root and plans against it" {
  load_panel_brief
  contains "$panel" "Work in the handoff's \`worktree_root\`, never your cwd"
  contains "$panel" 'Run `review-dispatch.zsh plan --repo <worktree_root> --base <base> --round <round>`'
}

@test "#2014: the panel passes the self-check file on round 1, only when it exists" {
  load_panel_brief
  contains "$panel" 'On round 1, add `--self-check <worktree_root>/.review/self-check.json` when that file exists.'
  contains "$panel" 'Step 1'"'"'s round-1 "no flags beyond the round" predates #2014 and does not override that.'
}

@test "AC7: the panel dispatches the reviewers of the review_skill and of every topic panel" {
  # #2023: dropping the topic-panel half of this sentence would silently drop
  # every topic panel from a round, and nothing else pins it.
  load_panel_brief
  contains "$panel" "**List the reviewers** of the plan's \`review_skill\` and of every \`topic_review_skills\` entry (*Topic panels*)"
}

@test "AC7: the panel lists every reviewer, and the round workflow dispatches them (#3536)" {
  load_panel_brief
  contains "$panel" 'You dispatch no subagent: the round workflow dispatches every reviewer you list (#3536).'
  contains "$panel" 'Write each agent reviewer'"'"'s prompt, and list it, as *The dispatch request* says; the workflow dispatches them all at once.'
  contains "$panel" 'The aggregate phase after pass 2 never asks for a pass 3: the workflow refuses it as a failed panel step. So the fallback panel and the carry re-dispatch each run at most once per round.'
  lacks "$panel" '**Dispatch every reviewer in the foreground**'
  local step1; step1="$(squeeze < "$RL/step-1-panel.md")"
  contains "$step1" 'The round workflow dispatches every listed reviewer, since a subagent it starts has no **Agent tool** (#3536); the panel brief'"'"'s *The dispatch request* says how they are listed.'
  lacks "$step1" 'spawn the reviewers of the skill it names in `review_skill` via the **Agent tool**'
  # topic-panels.md governs where it and step 2 disagree, so it is pinned too
  local topics; topics="$(squeeze < "$RL/topic-panels.md")"
  contains "$topics" 'List the reviewers of `review_skill` **and** of every `topic_review_skills` entry in one dispatch request, which the round workflow dispatches at once (the panel brief'"'"'s *The dispatch request*, #3536)'
  lacks "$topics" 'Spawn the reviewers of `review_skill` **and** of every `topic_review_skills` entry, in one message'
}

@test "#3536 the panel brief: the dispatch request, the kept plan and the replies the aggregate phase reads" {
  load_panel_brief
  contains "$panel" 'write `<work_dir>/panel-dispatch-<R>-<P>.json` with `jq -n`: `{"schema": "panel-dispatch/v1", "round": <R>, "pass": <P>, "reviewers": [{"id", "agent_type", "prompt_file", "dimension"}]}`'
  contains "$panel" 'return `{"schema": "panel-dispatch/v1", "round": <R>, "pass": <P>}` as the whole of your result, and write no verdict and no outcome document.'
  contains "$panel" 'where `<id>` is the reviewer'"'"'s dimension, prefixed `fallback:` for a fallback panel reviewer'
  contains "$panel" 'A request with no agent reviewer is never written: with nothing to dispatch, and no stop of step 1, step 2 or the table below applying, go on to steps 3 to 5 in the same phase; a stop returns its verdict and outcome document instead.'
  contains "$panel" 'In the plan phase, a topic panel whose Step 1 found the scope NOT APPLICABLE counts as having returned no findings array.'
  contains "$panel" '`agent_type` the reviewer'"'"'s `subagent_type` as its skill'"'"'s Step 1 names it, plugin-qualified (`development-claude-plugin:claude-plugin-prose-logic`);'
  contains "$panel" 'Before it returns a request, the plan phase keeps what steps 3 to 5 need in the work-dir: each `plan` descriptor it acted on, as `<work_dir>/panel-<R>-plan.json` and, when the fallback is listed, `<work_dir>/panel-<R>-plan-fallback.json`, and the split-carry map as `<work_dir>/panel-<R>-carry-map.json`, each written with `jq` from the script'"'"'s own output.'
  contains "$panel" '**The aggregate phase never plans again.**'
  contains "$panel" 'runs neither `plan` nor `split-carry`; to list a reviewer in pass 2 it names that reviewer'"'"'s pass-1 prompt file again.'
  contains "$panel" 'A reply that reads `(returned nothing)` is a reviewer that did not run: its dimension raises `dimension-not-run` unless step 3'"'"'s one re-dispatch is still open to it.'
  contains "$panel" 'A reply with no fenced `json` block holding a JSON array is a reviewer that did not run, exactly as `(returned nothing)` is: its dimension raises `dimension-not-run` unless step 3'"'"'s one re-dispatch is still open to it. Never read it as `[]`.'
  contains "$panel" 'A script reviewer'"'"'s output is in its `.script.json` file, not in the prompt.'
  contains "$panel" 'Run a script reviewer, such as the claude-plugin panel'"'"'s `check-manifests.zsh`, yourself with Bash'
  contains "$panel" 'keep its stdout in `<work_dir>/panel-<R>-<P>-<id>.script.json` for the aggregate phase; its `--carry-out` file is `<work_dir>/panel-<R>-<P>-<id>.carry.txt`.'
  contains "$panel" 'triple to its `--carry-out` file, `<work_dir>/panel-<R>-<P>-<id>.carry.txt`, which you append to `carry-lines-<R>.txt` unchanged'
  contains "$panel" 'Your prompt names your **phase**. The **plan** phase runs steps 1 and 2 and ends by returning a dispatch request, or your outcome document when the step ends with no reviewer to dispatch. The **aggregate** phase gets every reviewer'"'"'s reply in its prompt and runs steps 3 to 5, or asks for the one further dispatch pass *The dispatch request* allows.'
  contains "$panel" 'and prefixed with its skill'"'"'s plugin and a colon when two other listed panels share one;'
  contains "$panel" 'Before anything else in the plan phase, delete what an earlier launch of this round left, with the command below. A name that matches no file is no error; a clear that exits non-zero is `failed` / `plan-failed`.'
  contains "$panel" "find <work_dir> -maxdepth 1 \\( -name 'panel-dispatch-<R>-*.json' -o -name 'panel-<R>-*.prompt.md' -o -name 'panel-<R>-*.script.json' -o -name 'panel-<R>-*.carry.txt' -o -name 'panel-<R>-plan*.json' -o -name 'panel-<R>-carry-map.json' \\) -delete"
  # zsh's nomatch aborts an rm whose glob matches nothing, before rm runs
  lacks "$panel" 'rm -f <work_dir>/panel-'
  local arch; arch="$(squeeze < "$REPO_ROOT/ARCHITECTURE.md")"
  contains "$arch" '**The round workflow dispatches the reviewers (#3536).**'
  contains "$arch" 'a `panel-dispatch/v1` list naming each reviewer'"'"'s `id`, `agent_type`, `prompt_file` (in the work-dir) and, optionally, `dimension`;'
  contains "$arch" 'A third pass is a failed panel step.'
}

@test "AC7: the panel never authors findings, and re-dispatches a silent carry reviewer once" {
  load_panel_brief
  contains "$panel" "Never author a finding, edit one, or write \`[]\` on a reviewer's behalf."
  contains "$panel" 're-dispatch, once, only a reviewer that left any entry of its own dimension'"'"'s file without a per-entry line'
  contains "$panel" "write every file in steps 2 to 4 with a quoted heredoc"
  contains "$panel" "\`cat > <file> <<'EOF'\` to create one, \`cat >> <file> <<'EOF'\` only to append each reviewer's lines to \`carry-lines-<R>.txt\`"
  contains "$panel" 'never an unquoted one or an interpolated string'
  contains "$panel" '**On a carried round, settle the carry before writing anything.**'
  contains "$panel" 'when the aggregate phase after pass 2 runs, keep only its second reply'
  contains "$panel" 're-dispatch, once, only a reviewer that left any entry of its own dimension'"'"'s file without a per-entry line: in the aggregate phase after pass 1, list it in a pass-2 dispatch request with the prompt step 2 built for it'
  contains "$panel" '**Write the aggregate once** — every panel'"'"'s findings joined unchanged, a re-dispatched reviewer'"'"'s from its second reply'
}

@test "AC7: a stopped round returns a non-ok verdict and writes no findings file" {
  load_panel_brief
  contains "$panel" 'return a non-`ok` verdict instead, and write no findings file'
}

@test "AC7: the panel brief maps every stop situation to its outcome and cause" {
  load_panel_brief
  contains "$panel" '| a planned dimension did not run | `failed` / `dimension-not-run` |'
  lacks "$panel" 'a reviewer dimension did not run'
  contains "$panel" '| a reviewer prompt or a review skill could not be rendered or found | `failed` / `render-failed` |'
  contains "$panel" "| round ≥ 2 and the plan's \`fix_verification_path\` is \`null\` | \`failed\` / \`fix-verification-null\` |"
  contains "$panel" '| that path is set but a reviewer could not read it | `failed` / `fix-verification-unreadable` |'
  contains "$panel" '| a carried entry is still unaccounted after the one re-dispatch | `failed` / `carry-unconfirmed` |'
  contains "$panel" '| `plan` exited non-zero, and step 1 does not say to fix and re-run | `failed` / `plan-failed` |'
  contains "$panel" '| `worktree_root` is not the implementation worktree | `failed` / `wrong-worktree-root` |'
  contains "$panel" '| a `[DELETED by this story]` excerpt came back empty | `failed` / `empty-excerpt` |'
  contains "$panel" '| a full round whose story diff is empty | `not_applicable` / `story-diff-empty` |'
  contains "$panel" '| the repo-type panel reported NOT APPLICABLE, the fallback panel is NOT APPLICABLE or unavailable or the round never engages it, and no topic panel returned a findings array | `not_applicable` / `not-applicable` |'
  # #3536: the panel dispatches nothing, so no row asks whether it has an Agent tool
  lacks "$panel" '| you have no `Agent` tool |'
}

# --- AC 8: consolidation is the round workflow's (#3467) ---------------------

@test "AC8: the round workflow consolidates; the conductor only narrates the round" {
  load_section
  contains "$section" '**The conductor narrates the round** from the panel verdict'"'"'s `findings_count`, the status JSON and the loop'"'"'s progress block; the round workflow consolidates (`workflow-round.md`).'
  lacks "$section" 'Consolidation stays with the conductor'
  lacks "$section" 'the conductor runs step-mode `resolve-story-loop.zsh` itself'
}

# --- AC 9: fix triggers -------------------------------------------------------

@test "AC9: awaiting-fix runs only on a non-zero blocking count; a zero is the closing-sweep promotion" {
  load_section
  contains "$section" 'read `final_changelist.summary.blocking`'
  contains "$section" '**non-zero** → the round workflow runs the fix pass (`workflow-round.md`).'
  contains "$section" "After its \`ok\` verdict, take the next round's boundary."
  lacks "$section" '**non-zero** → dispatch the fix subagent with `trigger: awaiting-fix`'
  contains "$section" '**zero** → the closing-sweep promotion (step 3). No fix runs'
}

@test "AC9: gate-red carries the gate log and the conductor restarts the boundary" {
  load_section
  contains "$section" 'dispatch the fix subagent with `trigger: gate-red` and `gate_log`'
  contains "$section" 'the conductor restarts the boundary from its step 1'
}

@test "AC9: the fix brief applies the severity bar, guidance, rule-2 flag and Fix-pass rules" {
  load_fix_brief
  contains "$fix" "apply \`grant.severity_bar\` when a grant is set, the human's \`guidance\`"
  contains "$fix" 'when `rule2_mandatory` is `true`'
  contains "$fix" "the profile's *Fix-pass rules*"
}

@test "AC9: the fix brief's two trigger branches" {
  load_fix_brief
  contains "$fix" 'implement every item of the `blocking` array in the `changelist` file'
  contains "$fix" 'read `gate_log`, find what is red, and fix it'
}

@test "AC9: the fix subagent checks its tree, and never commits, pushes or runs the gate" {
  load_fix_brief
  contains "$fix" 'prints that path, and if it does not, edit nothing and return `failed` / `cannot-fix`'
  contains "$fix" 'never commits, pushes, or runs the gate'
  contains "$fix" 'Then return the outcome document below as the whole of your result.'
  contains "$fix" 'sibling-sweep each pattern, and subtract rather than add (*A fix pass subtracts*), parking — and filing — what rule 1 refuses'
  contains "$fix" '`failed` / `cannot-fix` with `fix_applied: false` and `files_changed: 0`'
}

@test "AC9: the handoff key set, its conductor-supplied values, and the Fix-pass rules prompt" {
  load_section
  lacks "$section" 'this section governs'
  lacks "$section" 'superseded here rather than edited'
  contains "$section" "Every key ARCHITECTURE.md's \`round-handoff/v1\` table lists for the kind"
  contains "$section" '`tree_id` is the round'"'"'s `T`'
  contains "$section" '`mode` is `round`, so `carry_entries` is `[]`'
  contains "$section" "\`base\` is the loop's \`--base\`, resolved to a commit"
  contains "$section" '`carried_finding_ids` names the entries of `verify-<R>.json`, and is `[]` when it holds none'
  contains "$section" 'resolved with `:A`'
  contains "$section" '`delta_base` is the tree identity **read from** `<work-dir>/tree-<R-1>.txt` on every round ≥ 2 — its content, never the path — and `null` on round 1'
  load_panel_brief
  contains "$panel" 'From round 2 on, add `--prior-tree <delta_base>`'
  contains "$panel" 'Round step 1 governs when to add `--final`'
  contains "$section" 'A non-zero `round-handoff.zsh write-handoff` exit, or a `read-verdict` exit 1 or 2, is report-and-stop.'
  contains "$section" "the dispatch prompt carries that heading's body, since the subagent cannot load a skill"
}

@test "#3074: the fix brief applies an AC-named surface, never parks it, and records the AC check" {
  load_fix_brief
  contains "$fix" 'When the handoff'"'"'s `acceptance_criteria_file` is not `null`, read it before parking any finding'
  contains "$fix" 'A blocker whose surface an acceptance criterion names is applied, never parked'
  contains "$fix" "List every finding you park in the verdict's \`parked\` array as \`{issue, ac_check, file, dimension, title, settled_by}\`: \`issue\` is its follow-up's number; \`file\`, \`dimension\` and \`title\` are the blocking item's own, as the changelist gives them"
  contains "$fix" '`ac_check` is `checked` when you read the file, or `no-ac-file` when the field is `null`'
  contains "$fix" 'When the field is not `null` but the file cannot be read, edit nothing and return `failed` / `cannot-fix`'
  load_section
  contains "$section" "\`acceptance_criteria_file\` (#3074): \`acceptance-criteria.md\` in the handoff's work-dir, which the conductor composes once per run from the issue body it already fetched"
  contains "$section" "the body's acceptance criteria verbatim, followed by its \`story-spec/v1\` block when one exists"
  contains "$section" "writes into the blocking loop's work-dir before the first round launch or fix handoff of the run, whichever comes first, replacing any copy an earlier run left"
  lacks "$section" 'before its first fix handoff of the run'
  contains "$section" "The gate-red handoff the conductor writes, and the launch input's \`fix\` object the round workflow builds the awaiting-fix handoff from, both carry the round's \`grant\` (or \`null\`) and its \`guidance\` (composed as \`round-handoff.md\` says of \`fix.guidance\`), and \`profile_fix_rules\`"
  lacks "$section" 'In both cases the handoff also carries'
  contains "$section" "The gate-red handoff also carries \`rule2_mandatory\` (step 3's histogram trigger); the round workflow reads it from the loop."
  contains "$section" "on the workflow route the root passes that body as \`fix.profile_fix_rules_body\`, and the workflow's fix prompt carries it"
  contains "$section" 'Both also carry `acceptance_criteria_file` (#3074)'
  lacks "$section" "each promotion sub-loop's"
  contains "$section" 'With neither, as on a run on a bare branch, the field is `null` and any copy an earlier run left is deleted'
}

# --- AC 10: non-ok and no-op fix verdicts -------------------------------------

@test "AC10: a non-ok fix verdict and a fix that changed nothing are both report-and-stop" {
  load_section
  contains "$section" 'A fix verdict that is not `ok` is report-and-stop'
  contains "$section" "report-and-stop**, on either trigger; on \`gate-red\` it is §3's *abandon and report*"
  contains "$section" 'A fix that changed nothing is report-and-stop'
  contains "$section" '`fix_applied: false` or `files_changed: 0`'
  contains "$section" 'an `awaiting-fix` pass that parked every blocker under step 3'"'"'s rule 1'
  contains "$section" 'Take the next boundary there, so the parked items are re-raised as step 3 says.'
  contains "$section" 'the `- parked:` notes in `<work-dir>/progress.md` name each of the round'"'"'s blocking items'
}

# --- AC 11: interim panel recovery, retired by #1937 --------------------------

@test "AC11: the interim report-and-stop rule is gone; a non-ok panel verdict takes the recovery arms" {
  load_section
  lacks "$section" 'any non-`ok` panel verdict is report-and-stop until #1937'
  contains "$section" 'A non-`ok` panel verdict takes *Verdict recovery arms (#1937)* below.'
}

# --- AC 12: stall retry -------------------------------------------------------

@test "AC12: a stall is exactly a read-verdict exit 3, with one re-dispatch and no recovery charge" {
  load_section
  contains "$section" 'read-verdict` exit 3, a missing file included'
  contains "$section" 'exactly one re-dispatch, then report-and-stop'
  contains "$section" 'a fresh subagent with a freshly written handoff'
  contains "$section" 'A verdict that validates but is not `ok` is not a stall'
  contains "$section" "recovery dispatches (#1937's) don't count against the retry"
  contains "$section" '**Stall retry.** It covers only the conductor'"'"'s own dispatches, the `round-fix` dispatch on a red gate: a step the round workflow owns is never re-dispatched alone, and its round is relaunched as `workflow-round.md` says.'
}

@test "AC12: every dispatch first clears the same round and kind's earlier verdict and panel files" {
  load_section
  contains "$section" '**Before every dispatch, clear what an earlier dispatch of the same round and kind left behind**: delete `<work-dir>/verdict-<R>-<kind>.json` and, for a panel, what its mode replaces:'
  contains "$section" '- a **`round`**-mode panel also deletes `findings-round-<R>.json`, `carry-lines-<R>.txt` and `carry-round-<R>.json`;'
  contains "$section" 'The conductor still owns this clear for a round-mode panel the round workflow dispatches: it clears before it writes a new panel handoff at a round boundary, a relaunched round'"'"'s included.'
  contains "$section" 'A boundary that keeps the round'"'"'s kept panel handoff, a `resume_from` of panel, decide, risk or loop, deletes none of these files.'
  contains "$section" 'A delete that fails is report-and-stop.'
}

# --- AC 13: everything else unchanged -----------------------------------------

@test "AC13: the other exit codes keep their paths; residue and escalation stay in the conductor" {
  load_section
  contains "$section" 'Exit codes 0, 14, 10, 11, 12, 13, 2 and 1 take their existing paths, from the status JSON alone'
  contains "$section" 'a mid-run exit 2 on the CARRY-UNACCOUNTED, CADENCE or never-ran arm, which takes `#### Verdict recovery arms (#1937)`.'
  lacks "$section" 'reads per-entry lines the conductor no longer holds'
  contains "$section" 'Residue and escalation stay in the conductor, because each needs a human.'
  lacks "$section" 'Promotion, residue and escalation'
  lacks "$section" 'A promotion sub-loop'"'"'s rounds dispatch'
}

# --- AC 15: the structural criterion ------------------------------------------

@test "AC15: the conductor reads only verdicts, status JSON and work-dir state, with one named exception" {
  load_section
  contains "$section" 'The conductor reads only verdicts, status JSON and its work-dir state'
  contains "$section" "never reviewer output, a findings file's contents or a diff"
  contains "$section" 'There is one named exception, human-driven: NOT APPLICABLE option (2) on a full round (step 2)'
  lacks "$section" 'the promotion seed procedure'
}

@test "AC15: neither the decided pass nor the risk pass is an exception (#1936, #2025)" {
  load_section
  contains "$section" 'There is one named exception, human-driven'
  contains "$section" 'The risk pass (#1921) is not an exception: while `corner_case_risk_threshold` is on, the risk subagent assesses the aggregate and the round workflow passes its verdict'"'"'s `risk_file` as `--risk` unopened; when the threshold is off or ignored, no risk subagent is dispatched.'
  lacks "$section" 'The risk pass (#1921) is the one exception that is not human-driven'
  lacks "$section" '#2025 moves it into a subagent.'
  lacks "$section" 'The decided pass is a temporary third exception'
  lacks "$section" 'so it sits inside that exception too'
}

# --- #1936: the decide subagent -----------------------------------------------
#
# One test per acceptance criterion of #1936, anchored like the rest.

load_decide_brief() {
  decide="$(section_of "$BRIEFS/decide.md" '#### Decide subagent brief' '#### |### |## ' | squeeze)"
  [ -n "$decide" ]
}
load_decided_pass() {
  decided="$(section_of "$RL/decided-pass.md" \
    '### The decided pass — run every `decides:` command before consolidating (#1584)' '### |## ' | squeeze)"
  [ -n "$decided" ]
}

@test "#1936 AC1: the Decide subagent brief sits once inside the Round subagents section and points at the decided pass" {
  [ "$(loop_count '#### Decide subagent brief')" -eq 1 ]
  [ "$(grep -cxF '#### Decide subagent brief' "$BRIEFS/decide.md")" -eq 1 ]
  load_section
  contains "$section" '#### Decide subagent brief'
  load_decide_brief
  contains "$decide" 'the per-finding procedure — which commands run, how each verdict is settled, the malformed shapes and the retirement rule — is *The decided pass* (`<skill-base-dir>/reference/review-loop/decided-pass.md`), and is not restated here'
  # The brief restates none of the per-finding arms.
  lacks "$decide" 'Red means the command RAN'
  lacks "$decide" 'Three malformed shapes promote nothing'
}

@test "#1936 AC2: exactly one dispatch branch holds for the decide subagent" {
  load_decide_brief
  local arch
  arch="$(squeeze < "$REPO_ROOT/ARCHITECTURE.md")"
  case "$arch" in
    *'The four subagent kinds ship as **plugin agents**'*)
      [ -f "$AGENTS/round-decide.md" ]
      [ "$(grep -cx 'name: round-decide' "$AGENTS/round-decide.md")" -eq 1 ]
      [ "$(grep -cx 'tools: Read, Edit, Write, Grep, Glob, Bash' "$AGENTS/round-decide.md")" -eq 1 ]
      lacks "$(grep '^tools:' "$AGENTS/round-decide.md")" 'Agent'
      contains "$(squeeze < "$AGENTS/round-decide.md")" '*Decide subagent brief*'
      # #3518: the round workflow, not the conductor, dispatches the decide subagent.
      contains "$decide" 'The round workflow dispatches `subagent_type: round-decide`; the decide subagent dispatches nothing.'
      lacks "$decide" 'The conductor dispatches `subagent_type: round-decide`'
      lacks "$decide" 'subagent_type: general-purpose'
      load_section
      # #3467: the round workflow dispatches the decide subagent, not the conductor.
      contains "$section" 'The round workflow makes every dispatch of a step it owns (`workflow-round.md`)'
      lacks "$section" '`subagent_type: round-decide` for the decided pass, one fresh subagent per job'
      ;;
    *)
      [ ! -e "$AGENTS/round-decide.md" ]
      contains "$decide" 'subagent_type: general-purpose'
      ;;
  esac
  contains "$decide" 'the decide subagent dispatches nothing'
  # The depth budget's own bullet, pinned with its list neighbour: the brief
  # repeats the sentence, so a bare needle could not see the bullet go.
  load_section
  contains "$section" '- the fix subagent dispatches nothing; - the decide subagent dispatches nothing;'
}

@test "#1936 AC3 (#3525): the round workflow's dispatch point and the decide handoff" {
  load_decide_brief
  # #3525: the round workflow writes, clears and dispatches; the conductor does none of it.
  contains "$decide" '**The conductor, around the launch.**'
  lacks "$decide" '**The conductor, before the dispatch.**'
  contains "$decide" '**The round workflow runs the pass.** It writes `handoff-<R>-decide.json`, clears what an earlier decide dispatch of the round left, dispatches the decide subagent and passes it nothing beyond that handoff. The conductor does none of it: it launches the round as `<skill-base-dir>/reference/chain-steps/round-handoff.md` says.'
  contains "$decide" 'The round workflow dispatches it once the round'"'"'s gate is judged green, or straight after the panel on a round that runs with no gate'
  lacks "$decide" 'Dispatch it after the boundary'"'"'s step 5 has judged the gate green'
  # #3466: the no-gate set is the promotion alone; both recoveries relaunch.
  contains "$decide" 'or straight after the panel on a round that runs with no gate — the closing-sweep promotion. A findings-file recovery or a CADENCE refusal is a relaunch: its relaunched round dispatches it as that round'"'"'s resume point says, over the new aggregate when the panel re-runs.'
  lacks "$decide" 'findings-file recovery re-invokes'
  contains "$decide" 'Never on a red gate, and never on a green gate that reported a tree other than `T`.'
  lacks "$decide" 'Write `handoff-<R>-decide.json` with `round-handoff.zsh write-handoff`'
  lacks "$decide" 'what the conductor does around it'
  contains "$decide" '**The handoff** carries `aggregate_findings_file` from the panel verdict, `worktree_root` the panel handoff'"'"'s, and `retired_file` = `<work-dir>/decides-retired.txt`.'
  lacks "$decide" 'from the dispatch descriptor'
  grep -qF "aggregate_findings_file: aggregate, retired_file: A.work_dir + '/decides-retired.txt'," "$REPO_ROOT/development/skills/resolve-issue/workflows/review-round.js"
}

# #3466: core.md narrowed the no-fix-pass set to the closing-sweep promotion; a
# findings-file recovery relaunches. No review-loop shard or brief may still put
# the recovery re-invokes in the no-gate set.
@test "#3466: no review-loop shard or brief keeps the findings-file recovery in the no-gate set" {
  local f
  for f in "$RL"/*.md "$BRIEFS"/*.md; do
    lacks "$(squeeze < "$f")" 'findings-file recovery re-invokes'
  done
  contains "$(squeeze < "$RL/decided-pass.md")" 'closing-sweep promotion — mints nothing and **skips step 2**'
}

@test "#1936 AC4: the decide subagent's duties" {
  load_decide_brief
  contains "$decide" 'If it does not, run nothing, edit nothing, and return `failed` / `wrong-worktree-root`.'
  contains "$decide" '**Run the decided pass** over `aggregate_findings_file`, as *The decided pass* specifies, in `worktree_root`.'
  contains "$decide" '**Settle every retired command as retired, without running it**, before anything runs'
  # Retired commands are settled before the decided pass runs, so a retired
  # writing command never runs again.
  local after_settle="${decide#*'**Settle every retired command as retired, without running it**'}"
  [ "$after_settle" != "$decide" ]
  contains "$after_settle" '**Run the decided pass** over `aggregate_findings_file`'
  contains "$decide" 'Step 2'"'"'s findings are already settled: never run a command `retired_file` lists.'
  contains "$decide" 'step 5, `"decided": "green"`, logged as a writing command — including a finding a decide pass already decided'
  contains "$decide" 'to `<work-dir>/decided-<R>.log`, and each distinct command you ran to `<work-dir>/decides-ran-<R>.txt`, one per line'
  contains "$decide" '**Write the aggregate once, atomically**, after every verdict is in'
  contains "$decide" '`mv` it over `aggregate_findings_file`'
  contains "$decide" '**Write a `decide` verdict** with `round-handoff.zsh write-verdict'
  contains "$decide" '`ok` with `cause: null` and only `decided_red`, `decided_green` and `malformed` (the counts of findings this pass stamped `red`, stamped `green`, and named malformed)'
  contains "$decide" 'or, from step 1, `failed` / `wrong-worktree-root` with `decided_red`, `decided_green`, `malformed` and `ran_commands_file` all `null`.'
  contains "$decide" '**Any other failure writes no verdict.** If reading the handoff, reading `retired_file` or the aggregate, an append, or the aggregate write or `mv` of this brief'"'"'s step 5 fails, write no verdict and return that you failed: the round is relaunched as *Non-ok and stall* below says.'
  lacks "$decide" 'the conductor'"'"'s stall retry'
  contains "$decide" 'Never write `ok` unless that `mv` succeeded.'
  contains "$decide" '`ran_commands_file` = `<work-dir>/decides-ran-<R>.txt`'
  contains "$decide" 'Then return the outcome document below as the whole of your result.'
}

@test "#1936 AC5: the file lifecycle" {
  load_decide_brief
  contains "$decide" 'Create `decides-retired.txt` empty before round 1'"'"'s panel dispatch, which clears any earlier run'"'"'s file.'
  # #3518: round-op.zsh truncates both logs on every decide handoff, so the
  # brief no longer claims a re-entry only appends.
  contains "$decide" 'The round workflow truncates `decided-<R>.log` and `<work-dir>/decides-ran-<R>.txt` each time it writes a decide handoff, a relaunch'"'"'s included, so each decide subagent starts them empty and appends to them.'
  lacks "$decide" 'only appends to them, re-entries included'
  lacks "$decide" 'before the round'"'"'s first decide dispatch'
  grep -qF ': > "$work_dir/decided-$r.log" && : > "$work_dir/decides-ran-$r.txt"' "$REPO_ROOT/development/skills/resolve-issue/workflows/round-op.zsh"
  contains "$decide" 'An absent retired file reads as empty.'
  contains "$decide" 'None of these writes is a read.'
}

@test "#1936 AC6: the risk pass runs only after an ok decide verdict, and the conductor opens nothing else" {
  load_decide_brief
  # #3525: the round workflow sequences the risk pass and passes --findings-file.
  contains "$decide" '**Risk pass, then consolidation.** The round workflow runs the risk pass only after an `ok` decide verdict, then passes the panel verdict'"'"'s `aggregate_findings_file` to the loop as `--findings-file`.'
  lacks "$decide" 'Run the risk pass only after reading an `ok` decide verdict.'
  lacks "$decide" 'Once the decide verdict is `ok`, pass the panel verdict'
  lacks "$decide" 'On a promotion sub-loop'"'"'s round 1'
  contains "$decide" 'The conductor opens neither the aggregate, `decides-ran-<R>.txt` nor `decides-retired.txt`.'
  lacks "$decide" 'except through the risk pass, as the structural criterion says'
  # #3467: the loop invocation after an ok decide verdict is the round workflow's,
  # so the conductor-side sequencing sentence is gone and workflow-round.md says
  # the workflow sequences the round's steps (#3520 dropped its supersession rule).
  load_section
  lacks "$section" 'and then an `ok` decide verdict where the round'"'"'s decided pass runs'
  contains "$(squeeze < "$RL/workflow-round.md")" 'The workflow dispatches and sequences every round step #3442'"'"'s split assigns to it.'
}

@test "#1936 AC7: the CADENCE sequence, in order, is a relaunch (#3466)" {
  load_decide_brief
  local seq
  seq="${decide#*'**A CADENCE refusal right after a decide pass** is a relaunch, in this order:'}"
  [ "$seq" != "$decide" ]
  contains "$seq" '1. append `decides-ran-<R>.txt` to `decides-retired.txt` without reading it; 2. delete `outcome-<R>-decide.json`, so the relaunch resumes at decide and re-settles the retired commands over the same aggregate.'
  contains "$seq" 'On the panel re-run arm, delete `outcome-<R>-panel.json` too; the new aggregate then gets its own decide pass; 3. relaunch as `<skill-base-dir>/reference/chain-steps/round-handoff.md` says.'
  lacks "$decide" 'dispatch a fresh decide subagent'
  lacks "$decide" 'a recovery dispatch, not a stall re-dispatch'
}

@test "#1936 AC8: a non-ok decide verdict is report-and-stop, and a stall relaunches the round (#3466)" {
  load_decide_brief
  contains "$decide" 'A decide verdict that is not `ok` is report-and-stop, with no consolidation.'
  contains "$decide" 'A stalled decide pass is never re-dispatched: its round is relaunched once from its resume point, as `<skill-base-dir>/reference/chain-steps/round-handoff.md` says, then report-and-stop.'
  lacks "$decide" 'The stall retry above applies unchanged'
}

@test "#1936 AC9: narration reports only the counts and the log path" {
  load_decide_brief
  contains "$decide" 'Report the verdict'"'"'s `decided_red`, `decided_green` and `malformed` counts and the `decided-<R>.log` path.'
  contains "$decide" 'Findings are named in `decided-<R>.log` only.'
}

@test "#1936 AC10: the decided-pass section is edited in place at the five phrases" {
  load_decided_pass
  contains "$decided" '**The decide subagent is the one who settles them** (*Decide subagent brief* below)'
  lacks "$decided" 'You are the one who settles them'
  # #3518: the round workflow truncates the log on every decide handoff.
  contains "$decided" '**Every decide dispatch starts it empty**: the round workflow truncates it each time it writes a decide handoff (*Decide subagent brief* below), and the decide pass only appends.'
  lacks "$decided" 'The conductor truncates it before the round'"'"'s first decide dispatch'
  lacks "$decided" 'a re-entry within the same round included'
  contains "$decided" 'A round relaunched at decide therefore starts it empty too: its log holds that dispatch'"'"'s entries only, and a finding an earlier dispatch of the round already decided keeps its stamp in the aggregate but no entry here.'
  # ARCHITECTURE.md states the same lifecycle; it must not claim a re-entry only appends.
  local arch
  arch="$(squeeze < "$REPO_ROOT/ARCHITECTURE.md")"
  contains "$arch" '**Per ROUND, and written fresh**: the round workflow'"'"'s `round-op.zsh` truncates `decided-<R>.log` each time it writes a round-R decide handoff (#1936, #3449)'
  lacks "$arch" 'the conductor truncates `decided-<R>.log` before round R'"'"'s first decide dispatch'
  # #3518: the shape-3 rationale no longer has the conductor re-enter the pass.
  contains "$decided" '`SUGGESTION`: a round relaunched at decide runs this pass again over an aggregate an earlier decide pass already decided'
  lacks "$decided" 'on a findings-file recovery re-invoke you re-enter this pass'
  lacks "$decided" 'Truncate it on this round'"'"'s first entry'
  lacks "$decided" 'unless the refusal isolates one, and then that one'
  contains "$decided" 'and say so in the log only: a tool you could not run decides nothing'
  lacks "$decided" 'in your round narration'
  contains "$decided" 'name the malformed finding in the log only.'
  lacks "$decided" 'in the log and the round narration'
}

@test "#1936 AC11: the KNOWN LIMITATION lookup is a narrow work-dir-state read" {
  load_decide_brief
  contains "$decide" 'the conductor may look up only the `decided-<R'"'"'>.log` entries matching a `carry_unconfirmed[]` identity'"'"'s `file` and `dimension`, reading only their `decides:` command and exit status.'
  contains "$decide" 'That lookup happens only on that report-and-stop path, and it counts as work-dir state.'
}

@test "#1936 AC12: the risk-pass section keeps its own heading and its slot after the decided pass" {
  # The section is out of scope for #1936; its heading and its opening rule are
  # the two things a misplaced edit would most likely move.
  # #2055: once across the split review loop, in risk-pass.md.
  [ "$(loop_count '### The risk pass — assess every blocking finding before consolidating (#1921)')" -eq 1 ]
  [ "$(grep -cxF '### The risk pass — assess every blocking finding before consolidating (#1921)' "$RL/risk-pass.md")" -eq 1 ]
  local risk
  risk="$(section_of "$RL/risk-pass.md" '### The risk pass — assess every blocking finding before consolidating (#1921)' '### |## ' | squeeze)"
  contains "$risk" '**Assess the round'"'"'s blockers against `corner_case_risk_threshold` after the decided pass and before the step-2 invocation.**'
}

# --- #1937: verdict recovery arms ---------------------------------------------
#
# One test per acceptance criterion of #1937, anchored like the rest.

load_arms() {
  arms="$(section_of "$ARMS" '#### Verdict recovery arms (#1937)' '#### |### |## ' | squeeze)"
  [ -n "$arms" ]
}
load_carry_section() {
  carry="$(section_of "$RL/carry.md" '### Carry accounting — confirmed, re-raised, unconfirmed (#1583)' '### |## ' | squeeze)"
  [ -n "$carry" ]
}

@test "#1937 AC1: the Verdict recovery arms sub-heading sits once, in its own shard, outside every frozen span" {
  [ "$(loop_count '#### Verdict recovery arms (#1937)')" -eq 1 ]
  # #3293: the arms moved to recovery-arms.md; subagents.md no longer holds them
  [ "$(grep -cxF '#### Verdict recovery arms (#1937)' "$ARMS")" -eq 1 ]
  [ "$(grep -cxF '#### Verdict recovery arms (#1937)' "$SUBS")" -eq 0 ]
  # ...and subagents.md ends by pointing at the new shard, on a line of its own
  [ "$(tail -n 1 "$SUBS")" = 'see `reference/review-loop/recovery-arms.md` § Verdict recovery arms (#1937)' ]
  # the index lists the new shard directly after subagents.md
  local s a
  s="$(grep -nF '`reference/review-loop/subagents.md`' "$PROTO" | cut -d: -f1)"
  a="$(grep -nF '`reference/review-loop/recovery-arms.md`' "$PROTO" | cut -d: -f1)"
  [ -n "$s" ]
  [ -n "$a" ]
  [ "$a" -eq $(( s + 1 )) ]
  # #2055: the shard that holds the arms carries no frozen-span sentinel.
  no_sentinels "$ARMS"
  load_arms
  contains "$arms" 'This is the one statement of what the conductor does with a non-`ok` panel verdict, and with the loop'"'"'s CARRY-UNACCOUNTED, CADENCE and never-ran refusals.'
  contains "$arms" 'for its reasoning read that arm, which is not restated here'
}

@test "#3293: the index lists subagents.md, recovery-arms.md, estimates.md and the briefs, in that order" {
  local idx
  idx="$(squeeze < "$PROTO")"
  # #3449 listed workflow-round.md first, moving every later item down by one.
  contains "$idx" '13. `reference/review-loop/subagents.md` — round subagents. 14. `reference/review-loop/recovery-arms.md` — the verdict recovery arms. 15. `reference/review-loop/estimates.md`'
  contains "$idx" '16. `reference/review-loop/briefs/` — `panel.md`, `fix.md`, `decide.md` and `risk.md`, one brief per round subagent.'
  # both shards stay well under the 20,000-byte shard limit, the index keeps 200 bytes spare
  [ "$(wc -c < "$SUBS")" -lt 16000 ]
  [ "$(wc -c < "$ARMS")" -lt 16000 ]
  [ "$(wc -c < "$PROTO")" -le 2800 ]
}

@test "#1937 AC2: review-loop.md says 'until #1937' nowhere" {
  # #2055: nowhere across the index and every shard.
  [ -z "$(loop_files | xargs grep -F 'until #1937')" ]
}

@test "#1937 AC3: a non-ok verdict stops the gate first, and the outcome/cause pairing is closed" {
  load_arms
  contains "$arms" '**A non-`ok` panel verdict is boundary step 3 refusing or aborting the round.** Stop the gate with the handle step 2 recorded, then take the arm below.'
  contains "$arms" 'An arm that resumes the round resumes at step 1, except on a no-fix round, exactly as step 3 says.'
  contains "$arms" '**A non-`ok` verdict from a `carry-repair` or `carry-redispatch` panel takes no row:** its gate has already finished, so nothing is stopped or resumed, and it is that ground'"'"'s cap — report-and-stop.'
  contains "$arms" '`not-applicable` and `story-diff-empty` pair with `not_applicable`; the other nine causes pair with `failed`. A verdict whose outcome/cause pair is off this table is report-and-stop.'
}

@test "#1937 AC4: every one of the eleven panel causes maps onto its arm" {
  load_arms
  # #3519: a recovery that needs the panel again relaunches the round, whose
  # workflow dispatches the panel; no arm has the conductor dispatch one
  contains "$arms" '| `dimension-not-run`, `render-failed` | `failed` | step 2'"'"'s **FAILED** arm: relaunch the round; the same cause again is report-and-stop |'
  contains "$arms" '| `fix-verification-null` | `failed` | the FAILED arm'"'"'s null carry: re-run the carry precondition on `verify-<R>.json`, then relaunch the round, whose panel plans with `--fix-verification`; the same cause again is report-and-stop |'
  contains "$arms" '| `fix-verification-unreadable` | `failed` | the FAILED arm'"'"'s unreadable carry: re-run the carry precondition — an unreadable `verify-<R>.json` is report-and-stop — then relaunch the round; the same cause again is report-and-stop |'
  contains "$arms" '| `carry-unconfirmed` | `failed` | the **missing-confirmation** arm: relaunch the round, and "if the re-run again reports no confirmation count, report it in the conversation and stop" |'
  lacks "$arms" 'one fresh round-mode panel'
  contains "$arms" '| `plan-failed` | `failed` | report-and-stop'
  contains "$arms" '| `wrong-worktree-root` | `failed` | report-and-stop'
  contains "$arms" '| `empty-excerpt` | `failed` | report-and-stop'
  contains "$arms" 'and a fresh panel "fails the same way" |'
  contains "$arms" '| `no-agent-tool` | `failed` | report-and-stop; no panel raises it since #3536, which moved reviewer dispatch to the round workflow |'
  contains "$arms" '| `not-applicable` | `not_applicable` | fires only when the fallback panel is NOT APPLICABLE or unavailable, or on a round that never engages it (#2909), and in either case only when no topic panel returned a findings array (#3427): the panel brief has already routed the repo-type panel'"'"'s NOT APPLICABLE to the fallback wherever the round engages it. Then the **NOT APPLICABLE on a full round** arm: autonomous, stop with no commit and no PR; interactive, its three options, none taken without an explicit choice. Never coerced to `[]`, and the panel is not re-run |'
  contains "$arms" '| `story-diff-empty` | `not_applicable` | the **empty story diff** shape: go back to **§2 (Implement)**'
  contains "$arms" 'The three NOT APPLICABLE options are never offered, and, per the #1485 note, neither the re-invoke arm nor the panel re-run arm is taken |'
  # the quoted arms really exist where the table says they do (#2055: the
  # missing-confirmation arm is in exit-2-stale-findings.md, the #1582
  # empty-excerpt rule in scope-block.md)
  contains "$(squeeze < "$RL/exit-2-stale-findings.md")" 'if the re-run again reports no confirmation count, report it in the conversation and stop'
  contains "$(squeeze < "$RL/scope-block.md")" 'fails the same way.'
}

@test "#1937 AC5: the never-ran arm is a shown absence of dispatch, and a dispatched-but-silent panel is a stall" {
  load_arms
  contains "$arms" '**The never-ran arm is not a verdict.** It applies only when the conductor can show that no panel subagent was dispatched this round'
  contains "$arms" 'on a missing/empty STALE_FINDINGS refusal, say. Relaunch the round. A panel that was dispatched'
  lacks "$arms" 'Dispatch one round-mode panel'
  contains "$arms" 'A panel that was dispatched and returned no valid verdict is a stall, not never-ran.'
}

@test "#1937 AC6: CARRY-UNACCOUNTED reads its ground from loop output and scopes the tool-verdict exception (#2032)" {
  load_arms
  contains "$arms" 'Read the ground from the loop'"'"'s refusal stderr and the status JSON'"'"'s `carry_unconfirmed[]` — loop output, never reviewer output.'
  contains "$arms" 'an entry stamped `"decided": "red"` in `verify-<R>.json`, or one the *Decide subagent brief*'"'"'s narrow `decided-<R'"'"'>.log` lookup finds a red for, is a tool-verdict carry — report it and its `decides:` command and stop, dispatching nothing.'
  # #2032: the exception is scoped to the refused entries on the
  # neither-confirmed ground, exactly as *Recover by ground* states it.
  contains "$arms" 'The #1647 tool-verdict exception applies only on the *neither confirmed nor re-raised* ground, and only to an entry the refusal names in `carry_unconfirmed[]`: such an entry stamped'
  contains "$arms" 'It reaches no other entry and no other ground: the three `carry-repair` grounds and an unevidenced re-raise never take it, whatever else `verify-<R>.json` holds.'
  lacks "$arms" 'First apply the #1647 tool-verdict exception'
  # #2032: the decided pass's KNOWN LIMITATION and the decide brief's lookup
  # licence state the same scope, so no second copy keeps the unscoped stop.
  load_decided_pass
  contains "$decided" 'on a CARRY-UNACCOUNTED refusal on the *neither confirmed nor re-raised* ground that names such an entry in `carry_unconfirmed[]`, do **not** take the carry recovery'"'"'s re-dispatch'
  contains "$decided" 'it cannot succeed until #1647 lands'
  contains "$decided" 'taking it from the log of the round that **decided** it, `<work-dir>/decided-<R>.log`, **not** this round'"'"'s, since the command was not run this round — and stop.'
  contains "$decided" 'Every other ground, an unevidenced re-raise of such an entry included, takes its own recovery (*Verdict recovery arms*).'
  lacks "$decided" 'on a CARRY-UNACCOUNTED refusal naming such an entry'
  load_decide_brief
  contains "$decide" '**A CARRY-UNACCOUNTED refusal on the *neither confirmed nor re-raised* ground naming a tool-verdict carry** (*The decided pass*'"'"'s KNOWN LIMITATION; *Verdict recovery arms*).'
  lacks "$decide" '**A CARRY-UNACCOUNTED refusal naming a tool-verdict carry**'
}

@test "#1937 AC7 (#3519): each ground relaunches the round, with its own cap" {
  load_arms
  # #3519: each ground relaunches the round; its round-mode panel stands in
  # for the carry-mode panel the conductor used to dispatch
  contains "$arms" 'carried identity** → relaunch the round, whose round-mode panel stands in for a **`carry-repair`** panel;'
  contains "$arms" 'an entry neither confirmed nor re-raised** → relaunch the round, whose round-mode panel stands in for a **`carry-redispatch`** panel.'
  lacks "$arms" 'one panel in **`carry-repair`** mode'
  lacks "$arms" 'dispatch a decide subagent over the merged aggregate'
  contains "$arms" 'The cap is that arm'"'"'s own, per ground: "If the re-run again leaves an entry unaccounted, report it in the conversation and stop". A different ground takes its own arm once.'
}

@test "#3519: the arms dispatch no carry-redispatch, so no pre-carry snapshot is taken or restored" {
  load_arms
  # the round workflow owns every panel dispatch (#3449): the snapshot that
  # guarded a conductor's stall re-dispatch went with it
  lacks "$arms" 'A stalled `carry-redispatch` is restored'
  lacks "$arms" 'pre-carry'
}

@test "#1937 AC9 (#3519): every relaunch is round-handoff.md's, and the panel's own clear stays mode-aware" {
  load_arms
  contains "$arms" '**Every relaunch is `round-handoff.md`'"'"'s.** Each arm above that relaunches the round does so as `reference/chain-steps/round-handoff.md` says for a recovery that dispatches a panel in any mode: it deletes `outcome-<R>-panel.json` and relaunches the round from its resume point, under the one-retry cap that file keeps.'
  lacks "$arms" 'Before every recovery dispatch'
  lacks "$arms" 'the CADENCE re-run dispatch in `round` mode'
  # ...and round-handoff.md states that rule, so the pointer resolves
  contains "$(squeeze < "$REPO_ROOT/development/skills/resolve-issue/reference/chain-steps/round-handoff.md")" 'A recovery that dispatches a panel in any mode, a CARRY-UNACCOUNTED `carry-repair` or `carry-redispatch` included, deletes `outcome-<R>-panel.json`, and the relaunch'"'"'s round-mode panel stands in for that panel.'
  load_section
  contains "$section" '`mode` is `round`, so `carry_entries` is `[]`, on every panel handoff the conductor writes, a relaunched round'"'"'s included;'
  lacks "$section" 'except on the two carry recoveries'
}

@test "#1937 AC10: the dispatch clear depends on the panel's mode" {
  load_section
  contains "$section" '- a **`carry-repair`** panel deletes nothing more;'
  contains "$section" '- a **`carry-redispatch`** panel also deletes `<work-dir>/findings-round-<R>-carry.json` and `<work-dir>/verify-<R>-carry.json`, and keeps `findings-round-<R>.json`, `carry-lines-<R>.txt` and `carry-round-<R>.json`.'
}

@test "#1937 AC11 (#3519): the CADENCE refusal in full — both recoveries relaunch the round by the decide brief's sequence" {
  load_arms
  # #3519: both CADENCE recoveries relaunch the round, as the decide brief's
  # sequence says; the conductor dispatches neither the panel nor decide
  contains "$arms" '**The CADENCE refusal, in full.** The *Decide subagent brief*'"'"'s sequence, unchanged: both recoveries, the panel re-run and discarding the fix, relaunch the round as that sequence says.'
  lacks "$arms" 'dispatch a new round-mode panel'
  load_decide_brief
  contains "$decide" '**A CADENCE refusal right after a decide pass** is a relaunch, in this order:'
}

@test "#1937 AC12 (#3519): each arm's cap is its own, and a non-ok verdict is never a stall" {
  load_arms
  # #3519: no recovery is a conductor dispatch, so the stall retry has nothing
  # here to apply to (workflow-round.md supersedes it for the workflow's steps)
  contains "$arms" '**Each arm'"'"'s cap is its own**, and a verdict that validates but is not `ok` is never a stall.'
  lacks "$arms" 'stall retry'
}

@test "#1937 AC13: the panel brief recovers plan exit 2, a wrong worktree and an empty excerpt inside its own dispatch" {
  load_panel_brief
  contains "$panel" '**Recover inside the dispatch before returning a non-`ok` verdict.**'
  contains "$panel" 'a `plan` **exit 2** is your own malformed invocation: fix it and re-run once, as *A non-zero `plan` exit is never a scope* says. Return `plan-failed` only on exit 1, exit 3 or a second exit 2;'
  contains "$panel" 'Return `wrong-worktree-root` only when the re-planned descriptor still names the wrong root;'
  contains "$panel" 'apply *An empty excerpt is not always a stop*, and re-confirm `worktree_root`, before returning `empty-excerpt`.'
  contains "$panel" 'Steps 1–5 are `round` mode. A `carry-repair` handoff takes *Carry modes* below instead; a `carry-redispatch` handoff runs steps 1–5 with the changes *Carry modes* names.'
}

@test "#1937 AC14: carry-repair rebuilds the accounting from the lines and leaves the aggregate untouched" {
  load_panel_brief
  contains "$panel" '**`carry-repair`** lists no reviewers: its plan phase runs it to the end and returns the outcome document.'
  contains "$panel" 'rebuild `<work-dir>/carry-round-<R>.json` from those lines, and leave `findings-round-<R>.json` byte-unchanged.'
  contains "$panel" 'When the lines cannot produce a valid accounting, return `failed` / `carry-unconfirmed`.'
}

@test "#1937 AC15: carry-redispatch writes its own file, merges once, and re-assembles the accounting from every line" {
  load_panel_brief
  contains "$panel" '**`carry-redispatch`** runs steps 1–5 with an **empty** scope and a verify file naming only `carry_entries`'
  contains "$panel" 'First project the `verify-<R>.json` entries that `carry_entries` names into `<work-dir>/verify-<R>-carry.json` with `jq`; never write `verify-<R>.json`, which stays the loop'"'"'s carry.'
  contains "$panel" 'Step 1 then plans with `--prior-tree <tree_id>` in place of `<delta_base>`, so the delta is empty, and `--fix-verification <work-dir>/verify-<R>-carry.json`, and never adds `--final`.'
  contains "$panel" 'Steps 3 and 4 keep their re-dispatch and quoted-heredoc rules on these paths:'
  contains "$panel" 'write their output to `<work-dir>/findings-round-<R>-carry.json`, merge it into `findings-round-<R>.json` (`jq -s '"'"'add'"'"'`) once, atomically'
  contains "$panel" 're-assemble `carry-round-<R>.json` from every line in that file'
  contains "$panel" 'Never retype or reword a finding.'
}

@test "#1937 AC16 (#3519): Recover by ground relaunches the round and no longer assumes the lines are in context" {
  load_carry_section
  lacks "$carry" 'its per-entry lines are in your context'
  lacks "$carry" 'you then merge the two arrays into'
  # #3519: every ground relaunches the round; the round-mode panel stands in
  # for the carry-mode panel, and the tool-verdict carry still reports and stops
  contains "$carry" 'is recovered by relaunching the round, as `reference/chain-steps/round-handoff.md` says for a recovery that dispatches a panel in a carry mode: the relaunch'"'"'s round-mode panel stands in for the `carry-repair` or `carry-redispatch` panel.'
  contains "$carry" 'Report that entry and its `decides:` command, and stop.'
  lacks "$carry" 're-dispatch **the panel** for that entry'
  lacks "$carry" 'Re-assemble the accounting from all the per-entry lines and re-invoke.'
  contains "$carry" 'the panel brief'"'"'s `carry-redispatch` mode merges the two arrays into `findings-round-R.json`'
}

# --- #2025: the risk subagent -------------------------------------------------
#
# One test per acceptance criterion of #2025 that lives in prose, anchored like
# the rest. The contract and validator half is tests/round-handoff.bats.

load_risk_brief() {
  riskb="$(section_of "$BRIEFS/risk.md" '#### Risk subagent brief' '#### |### |## ' | squeeze)"
  [ -n "$riskb" ]
}
load_risk_pass() {
  riskp="$(section_of "$RL/risk-pass.md" '### The risk pass — assess every blocking finding before consolidating (#1921)' '### |## ' | squeeze)"
  [ -n "$riskp" ]
}

@test "#2025 AC1: the Risk subagent brief sits once inside the Round subagents section, outside every frozen span" {
  [ "$(loop_count '#### Risk subagent brief')" -eq 1 ]
  [ "$(grep -cxF '#### Risk subagent brief' "$BRIEFS/risk.md")" -eq 1 ]
  load_section
  contains "$section" '#### Risk subagent brief'
  # #2055: briefs/risk.md carries no frozen-span sentinel.
  no_sentinels "$BRIEFS/risk.md"
  load_risk_brief
  contains "$riskb" 'is *The risk pass* (`<skill-base-dir>/reference/review-loop/risk-pass.md`) and `reference/residue/risk-threshold.md` § *1. Assess every residual blocker*, and is restated by neither'
  lacks "$riskb" 'is exactly one of the four anchors'
}

@test "#2025 AC2: round-risk ships as a plugin agent with no Agent tool, dispatched in the foreground" {
  [ -f "$AGENTS/round-risk.md" ]
  [ "$(grep -cx 'name: round-risk' "$AGENTS/round-risk.md")" -eq 1 ]
  [ "$(grep -cx 'tools: Read, Write, Grep, Glob, Bash' "$AGENTS/round-risk.md")" -eq 1 ]
  lacks "$(grep '^tools:' "$AGENTS/round-risk.md")" 'Agent'
  contains "$(squeeze < "$AGENTS/round-risk.md")" '*Risk subagent brief*'
  load_risk_brief
  # #3518: the round workflow, not the conductor, dispatches the risk subagent.
  contains "$riskb" 'The round workflow dispatches `subagent_type: round-risk`, one fresh subagent per job; the risk subagent dispatches nothing.'
  lacks "$riskb" 'The conductor dispatches `subagent_type: round-risk`'
  load_section
  contains "$section" '- the decide subagent dispatches nothing; - the risk subagent dispatches nothing.'
  contains "$section" 'so the four kinds ship as plugin agents:'
  contains "$section" '`development/agents/round-risk.md`'
  contains "$(squeeze < "$REPO_ROOT/ARCHITECTURE.md")" 'The four subagent kinds ship as **plugin agents**'
}

@test "#2025 AC3: the threshold decides whether a risk subagent runs at all" {
  load_risk_brief
  # #3525: the conductor only sets `risk` in the launch input.
  contains "$riskb" '**Off** or **ignored**: set `risk: false` in the round'"'"'s launch input; ignored keeps its narration line and PR Summary note. **Hook mode** runs no risk pass.'
  contains "$riskb" 'an extension round (#2577) is the exception: set `risk: true` there whatever this threshold says'
  contains "$riskb" '**On**, in step mode: set `risk: true` every round, the closing sweep included.'
  lacks "$riskb" 'dispatch no risk subagent and pass no `--risk`'
  lacks "$riskb" 'dispatch it there whatever this threshold says'
  lacks "$riskb" 'dispatch it every round, the closing sweep included'
}

@test "#2025 AC4: the sequencing rule, with the dispatch-order rule gone to the workflow (#3518)" {
  load_risk_brief
  # #3518: the workflow sequences risk after decide, so that rule is gone.
  lacks "$riskb" 'Dispatch the risk subagent only after reading an `ok` decide verdict'
  # #3525: the round workflow passes --risk; the conductor passes nothing.
  lacks "$riskb" 'Pass `--risk` only with the `risk_file` of an `ok` risk verdict'
  contains "$riskb" 'dispatches the risk subagent after the round'"'"'s `ok` decide verdict, and passes the `ok` risk verdict'"'"'s `risk_file` to the loop as `--risk`.'
  contains "$riskb" '**A recovery that changes the aggregate**, a CADENCE discard or a carry recovery, relaunches the round, and the relaunched round'"'"'s risk pass assesses its new aggregate.'
  lacks "$riskb" 'a carry recovery'"'"'s merge'
}

@test "#2025 AC5 (#3525): the round workflow writes the risk handoff and clears; the conductor does neither" {
  load_risk_brief
  contains "$riskb" '**The conductor, in the launch input.**'
  lacks "$riskb" '**The conductor, before the dispatch.**'
  contains "$riskb" 'On `risk: true` it writes `handoff-<R>-risk.json`, clears what an earlier risk dispatch of the round left,'
  contains "$riskb" 'The conductor writes no risk handoff, deletes no risk file, dispatches no risk subagent and passes no `--risk`; it launches the round as `<skill-base-dir>/reference/chain-steps/round-handoff.md` says.'
  lacks "$riskb" 'Write `handoff-<R>-risk.json` with `round-handoff.zsh write-handoff`'
  lacks "$riskb" 'Delete `<work-dir>/verdict-<R>-risk.json` and `<work-dir>/risk-<R>.json`.'
  lacks "$riskb" '**Clear before every risk dispatch.**'
  lacks "$riskb" 'what the conductor does around it'
  # the workflow really does write the risk handoff through write-handoffs
  grep -qF "if (A.risk && !kept('risk')) handoffs.push(" "$REPO_ROOT/development/skills/resolve-issue/workflows/review-round.js"
}

@test "#2025 AC6: the risk subagent checks its tree, assesses afresh and writes the risk file once, atomically" {
  load_risk_brief
  contains "$riskb" '`git -C <worktree_root> rev-parse --show-toplevel` must print that path. If it does not, write no risk file, and write a `failed` / `wrong-worktree-root` verdict with `round-handoff.zsh write-verdict`, carrying `risk_file` and `assessed_count` both `null`.'
  # #2033: writing the verdict is itself a write, so step 1 must never forbid
  # it — a wrong-root subagent that writes nothing reads as a stall.
  lacks "$riskb" 'write nothing and return'
  contains "$riskb" 'afresh, never copied from an earlier round, with `p`, `impact` and both rationales'
  contains "$riskb" '**Write `<work-dir>/risk-<R>.json` once, atomically**, in the #1920 shape — the identity verbatim, a digit-string `line` as the number it spells, `[]` when nothing is eligible — to a temporary file in the work-dir, then `mv` it into place.'
  contains "$riskb" 'When you cannot read or parse the aggregate, or cannot assess an eligible finding, write no risk file and return `failed` / `assessment-failed`.'
  contains "$riskb" 'The risk subagent edits no repository file, and never commits, pushes or runs the gate.'
}

@test "#2025 AC7: the risk verdict holds only the risk file and its count" {
  load_risk_brief
  contains "$riskb" '`ok` with `cause: null`, `risk_file` = `<work-dir>/risk-<R>.json` and `assessed_count` the number of entries in it.'
  contains "$riskb" 'A `failed` verdict carries `risk_file` and `assessed_count` both `null`.'
}

@test "#2025 AC8 (#3525): the conductor opens the risk file nowhere and narrates from the round result" {
  load_risk_brief
  # #3525: the workflow passes the files on; the conductor narrates from the result.
  contains "$riskb" '**Narration.** The conductor opens neither the risk file nor the aggregate. It narrates from the round result'"'"'s risk verdict (`assessed_count` and the `risk-<R>.json` path), the status JSON and the progress block'
  lacks "$riskb" 'pass the verdict'"'"'s `risk_file` as `--risk` unopened'
  lacks "$riskb" '**Passing it on.**'
}

@test "#2025 AC9: a not-ok risk verdict is report-and-stop, the brief keeps no stall retry (#3518), and there is no fallback to off" {
  load_risk_brief
  contains "$riskb" 'A risk verdict that validates but is not `ok` is report-and-stop.'
  # #3518: the workflow does not retry a stalled risk subagent.
  lacks "$riskb" 'The stall retry above applies unchanged'
  lacks "$riskb" 'one fresh re-dispatch on a `read-verdict` exit 3'
  lacks "$riskb" '**Not-ok and stall.**'
  contains "$riskb" 'Never fall back to threshold off: never set `risk: false` in a launch input while the threshold is on.'
  lacks "$riskb" 'never invoke the loop without `--risk`'
}

@test "#2025 AC10: a loop exit 2 naming --risk relaunches the round at its risk pass (#3518)" {
  load_risk_brief
  contains "$riskb" 'the round'"'"'s recovery deletes `outcome-<R>-risk.json` and relaunches the round from its resume point, so the relaunched round runs its risk pass again. A second such exit 2 in the same round is report-and-stop.'
  lacks "$riskb" 'make one fresh risk dispatch'
  lacks "$riskb" 're-invoke the same round with the same flags'
}

@test "#2025 AC11: the risk-pass section is edited at exactly its three named places" {
  load_risk_pass
  # #3518: the round workflow dispatches the risk subagent; a recovery relaunches.
  contains "$riskp" 'While the threshold is on, the risk subagent (*Risk subagent brief* below) makes the assessment this section describes: the conductor asks for the risk pass in the round'"'"'s launch input (`risk: true`), and the round workflow dispatches it and passes `--risk`.'
  lacks "$riskp" 'the conductor dispatches it'
  contains "$riskp" 'A recovery that runs the panel again relaunches the round, and the relaunched round'"'"'s risk pass assesses its new aggregate'
  lacks "$riskp" 're-dispatch the risk subagent over the merged aggregate'
  lacks "$riskp" 'assess the merged findings too and rewrite'
  # #3518: the malformed-risk-file exit 2 relaunches the round at its risk pass.
  contains "$riskp" 'The round'"'"'s recovery deletes `outcome-<R>-risk.json` and relaunches the round from its resume point, as `<skill-base-dir>/reference/chain-steps/round-handoff.md` says, so the relaunched round runs its risk pass again; a second such exit 2 in the same round is report-and-stop.'
  lacks "$riskp" 'make one fresh risk dispatch'
  lacks "$riskp" 'fix it and re-invoke the same round with the same flags'
  # untouched: the section's opening rule
  contains "$riskp" '**Assess the round'"'"'s blockers against `corner_case_risk_threshold` after the decided pass and before the step-2 invocation.**'
}

@test "#2025 AC12: the decide brief no longer reserves a risk-pass read" {
  load_decide_brief
  lacks "$decide" 'except through the risk pass'
}

# --- #3129: the promotion sub-loop is gone from these shards ------------------

@test "#3129 AC1: the review-loop shards and the checkpoint reference no longer mention the promotion sub-loop" {
  local f t n
  for f in "$BRIEFS/decide.md" "$BRIEFS/risk.md" "$RL/risk-pass.md" "$SUBS" "$ARMS" "$REF/checkpoint.md"; do
    t="$(squeeze < "$f")"
    for n in 'promotion sub-loop' 'promoted item' 'promoted: true'; do
      lacks "$t" "$n"
    done
  done
  lacks "$(squeeze < "$RL/risk-pass.md")" 'enable_suggestions'
  # the two other mechanisms that share the word stay
  contains "$(squeeze < "$SUBS")" '**zero** → the closing-sweep promotion (step 3).'
  contains "$(squeeze < "$BRIEFS/decide.md")" 'a round that runs with no gate — the closing-sweep promotion.'
  contains "$(squeeze < "$RL/risk-pass.md")" 'That includes a finding the decided pass promoted: it is exempt from demotion'
}

# --- #3443: every round subagent returns a round-outcome/v1 document ----------

# #3451: the interim clause "until #3445 reads open decisions, what it blocks
# too" left the four briefs; each now points at round-handoff.md for how an open
# decision is asked and answered, and the fix brief follows a `Decision:` line.
OPEN_DECISION_NEEDLE='Record an open decision only where you would otherwise have had to guess a human'"'"'s answer, and still finish every item the decision does not block: an open decision is never an occasion to stop, and it never replaces or changes your verdict.'
ROUND_HANDOFF_POINTER_NEEDLE='How an open decision is asked and answered is `<skill-base-dir>/reference/chain-steps/round-handoff.md`'"'"'s; this brief does not restate it.'
FIX_DECISION_LINE_NEEDLE='A `guidance` line of the form `Decision: <question> — the human chose: <answer>` is the human'"'"'s answer to that decision: follow it, and never record that question again as an open decision.'
RECOMMENDATION_DEFAULT_NEEDLE='Do what an open decision blocks too, by its `recommendation`.'
RETIRED_INTERIM_CLAUSE=', and, until #3445 reads open decisions, what it blocks too, by its `recommendation`'

# The #3451 pins over one squeezed brief text, so the mutation test below can
# drive the same pins over a mutated copy.
_open_decision_pins() {
  contains "$1" "$OPEN_DECISION_NEEDLE" || return 1
  contains "$1" "$ROUND_HANDOFF_POINTER_NEEDLE" || return 1
  contains "$1" "$RECOMMENDATION_DEFAULT_NEEDLE" || return 1
  lacks "$1" 'until #3445 reads open decisions' || return 1
}

@test "#3443 AC9/AC11: each brief writes its verdict, then writes and returns its outcome document, and never asks a human" {
  load_panel_brief; load_fix_brief; load_decide_brief; load_risk_brief
  local b
  for b in "$panel" "$fix" "$decide" "$riskb"; do
    contains "$b" '**The outcome document (#3443).** Once your verdict is written as above, write your `round-outcome/v1` document (ARCHITECTURE.md, *Round outcome contract*) with `round-outcome.zsh write --work-dir <work_dir>`, and return the same JSON object as the whole of your result.'
    contains "$b" 'You never put a question to a human.'
    contains "$b" 'When that write rejects the object (exit 3), correct it from the `round-outcome:` reason and re-run it once; if it fails again, or exits 1, return the object as it stands: never write the outcome file yourself, and never change your verdict for it.'
    contains "$b" "$OPEN_DECISION_NEEDLE"
    contains "$b" "$ROUND_HANDOFF_POINTER_NEEDLE"
    contains "$b" "$RECOMMENDATION_DEFAULT_NEEDLE"
    lacks "$b" 'until #3445 reads open decisions'
    contains "$b" 'Then return the outcome document below as the whole of your result.'
    lacks "$b" 'Return to the conductor only that the verdict was written'
  done
}

@test "#3451 AC3: the fix brief follows a Decision: guidance line right after it applies the human's guidance" {
  load_fix_brief
  contains "$fix" "$FIX_DECISION_LINE_NEEDLE"
  # placed right after the sentence that applies the human's `guidance`
  contains "$fix" "the profile's *Fix-pass rules* when the prompt carries them. $FIX_DECISION_LINE_NEEDLE Then write a \`fix\` verdict"
}

@test "#3451 MUTATION: cutting each new sentence or restoring the clause reds the brief pins" {
  load_panel_brief; load_fix_brief; load_decide_brief; load_risk_brief
  local b n m
  for b in "$panel" "$fix" "$decide" "$riskb"; do
    _open_decision_pins "$b"
    for n in "$OPEN_DECISION_NEEDLE" "$ROUND_HANDOFF_POINTER_NEEDLE" "$RECOMMENDATION_DEFAULT_NEEDLE"; do
      run _open_decision_pins "${b//"$n"/}"
      [ "$status" -ne 0 ] || { echo "still held after cutting: $n"; return 1; }
    done
    # restoring the clause reds the lacks (and the rewritten needle with it)
    m="${b//"every item the decision does not block: an open"/"every item the decision does not block$RETIRED_INTERIM_CLAUSE: an open"}"
    [ "$m" != "$b" ] || { echo "clause restore did not apply"; return 1; }
    run lacks "$m" 'until #3445 reads open decisions'
    [ "$status" -ne 0 ]
  done
  run contains "${fix//"$FIX_DECISION_LINE_NEEDLE"/}" "$FIX_DECISION_LINE_NEEDLE"
  [ "$status" -ne 0 ]
}

@test "#3443 AC9: fix, decide and risk return empty notices; decide's no-verdict arm is status no_verdict" {
  load_fix_brief; load_decide_brief; load_risk_brief
  contains "$fix" 'Its `status` is `verdict_written`, with `verdict_file` the path `write-verdict` printed, once `write-verdict` exits 0. When reading the handoff or `write-verdict` fails, you write no verdict: its `status` is `no_verdict` and its `verdict_file` is null, written to the handoff'"'"'s `work_dir`, or, when the handoff could not be read, to the directory your handoff path names. Its `notices` is an empty array.'
  contains "$riskb" 'Its `status` is `verdict_written`, with `verdict_file` the path `write-verdict` printed, once `write-verdict` exits 0, `failed` verdicts included. When reading the handoff or `write-verdict` fails, you write no verdict: its `status` is `no_verdict` and its `verdict_file` is null, written to the handoff'"'"'s `work_dir`, or, when the handoff could not be read, to the directory your handoff path names. Its `notices` is an empty array.'
  contains "$decide" 'Its `notices` is an empty array.'
  contains "$decide" 'Where *Any other failure writes no verdict* ends the pass, or `write-verdict` fails, you return that you failed by this document: its `status` is `no_verdict` and its `verdict_file` is null, written to the handoff'"'"'s `work_dir`, or, when the handoff could not be read, to the directory your handoff path names.'
  contains "$decide" 'Otherwise its `status` is `verdict_written`, with `verdict_file` the path `write-verdict` printed.'
}

@test "#3443 AC10: the panel's outcome document carries the fallback line in notices" {
  load_panel_brief
  contains "$panel" 'Its `status` is `verdict_written`, with `verdict_file` the path `write-verdict` printed, once `write-verdict` exits 0, non-`ok` verdicts included. When reading the handoff or `write-verdict` fails, you write no verdict: its `status` is `no_verdict` and its `verdict_file` is null, written to the handoff'"'"'s `work_dir`, or, when the handoff could not be read, to the directory your handoff path names.'
  contains "$panel" 'On the round the fallback panel engages, the one line naming both panels (#2909) goes in the document'"'"'s `notices`; on every other round, `notices` is an empty array.'
}

# --- #3503: an answered open decision reaches the step that raised it ----------
#
# The panel, decide and risk briefs read the durable decisions-asked.json
# through their handoff's work_dir, right after the sentence every brief shares.
# fix.md is unchanged: its answers come as `Decision:` lines in fix.guidance.

ANSWERS_ANCHOR='You never put a question to a human.'
ANSWERS_NEEDLE='An entry of the JSON array `<work_dir>/decisions-asked.json`, when that file exists, is the human'"'"'s answer to the question it names: follow its `choice`, and never record that question again as an open decision.'

answers_pin() {  # <squeezed brief text>
  contains "$1" "$ANSWERS_ANCHOR $ANSWERS_NEEDLE"
}

@test "#3503 AC1: panel, decide and risk read decisions-asked.json right after the no-question sentence" {
  load_panel_brief; load_decide_brief; load_risk_brief
  local b
  for b in "$panel" "$decide" "$riskb"; do
    answers_pin "$b"
  done
}

@test "#3503 AC1: fix.md does not read decisions-asked.json" {
  load_fix_brief
  lacks "$fix" "$ANSWERS_NEEDLE"
}

@test "#3503 MUTATION: cutting the answers sentence from any of the three briefs reds its pin" {
  load_panel_brief; load_decide_brief; load_risk_brief
  local b
  for b in "$panel" "$decide" "$riskb"; do
    run answers_pin "${b//"$ANSWERS_NEEDLE"/}"
    [ "$status" -ne 0 ] || { echo "pin held with the sentence cut"; return 1; }
    # moved away from its anchor, it reds too
    run answers_pin "${b//" $ANSWERS_NEEDLE"/} $ANSWERS_NEEDLE"
    [ "$status" -ne 0 ] || { echo "pin held with the sentence moved"; return 1; }
  done
}

@test "#3517 AC1: the exit shards leave the panel to the round workflow, recovering by relaunch" {
  local x2 x20
  x2="$(squeeze < "$RL/exit-2-stale-findings.md")"
  x20="$(squeeze < "$RL/exit-20-awaiting-fix.md")"
  # exit-2: every recovery that needs the panel again relaunches the round
  contains "$x2" 'relaunch round R, as `reference/chain-steps/round-handoff.md` says, so its panel re-reads the **current** tree'
  contains "$x2" 'supply the carry path (step 1'"'"'s precondition) and relaunch the round'
  contains "$x2" 'fix what it named and relaunch the round, or, if it cannot be fixed, report it in the conversation and stop.'
  contains "$x2" 'relaunch round R, so its panel (step 1) writes **its** aggregate'
  contains "$x2" 'relaunching the round first if its panel never ran'
  contains "$x2" 'leaves the other `M − N` neither confirmed nor re-raised (`carry.md`, *Carry accounting*)'
  lacks "$x2" 'run round R'"'"'s panel'
  lacks "$x2" 're-run the panel, or stop'
  lacks "$x2" 'running the panel first if it never ran'
  # the recovery arms' own rules, unpinned since the byte freeze was retired
  contains "$x2" 'Treat an unconfirmed one exactly like a FAILED round: do **not** pass it to `--findings-file`.'
  contains "$x2" 'A `[]` is the starkest case, but two *new* findings with nothing said about the carry retire the carried blockers just as unconfirmed'
  contains "$x2" 'Do **not** write `[]` and do **not** re-invoke:'
  contains "$x2" '**Never clear it by dropping `--findings-tree`**'
  contains "$x2" '(don'"'"'t re-run the panel)'
  contains "$x2" '**You never author a review round'"'"'s findings file yourself.**'
  contains "$x2" '**Never invent a code change just to move the tree.**'
  contains "$x2" '**Re-pass the same `--gate-attest` on the recovery re-invoke**'
  contains "$x2" '**never hand-edit findings to make the bytes differ** — that fakes a round.'
  contains "$x2" '`STALE_FINDINGS` is never an escalation: don'"'"'t run `build-escalation.zsh` on it'
  contains "$x2" '**The panel'"'"'s report to you is the primary signal**'
  # exit-20: the closing sweep and the next round are the boundary's and the panel's
  contains "$x20" 'then take the next round'"'"'s boundary, whose panel plans **with `--final`** (step 1)'
  contains "$x20" 'The blockers are fixed as on any ordinary round, and the next round'"'"'s panel plans with `--final`.'
  contains "$x20" 'Keying on existence plans `--final` on a round the loop is planning as a delta'
  contains "$x20" '**That round holds the same `--gate-attest`** (plugin repos)'
  lacks "$x20" 'on your own `plan`'
  lacks "$x20" 'run the next panel'
  lacks "$x20" 'run the panel, write findings-round-N.json'
  # round step 3's own rules, unpinned since the byte freeze was retired
  contains "$x20" '**non-zero blocking, and `<work-dir>/.closing-sweep` holds THIS round'"'"'s number + 1** → the residue promotion.'
  contains "$x20" 'a ZERO there is not a fix turn.'
  contains "$x20" '**apply no fix at all**'
  contains "$x20" 'Only that closing sweep can declare `CONVERGED`;'
  contains "$x20" '**Read the content, never the mere existence**'
  contains "$x20" 'It is a **refusal, not a repair**'
  # and neither shard keeps a frozen block
  lacks "$x2" '<!-- moved:'
  lacks "$x20" '<!-- moved:'
}

@test "#3560: the fix brief names the human answer that settles a park, and the round ends by what its parks are" {
  load_fix_brief
  contains "$fix" '**Name the human answer that settles a park (#3560).** Read `<work_dir>/decisions-asked.json` for this one purpose.'
  contains "$fix" 'Set a parked item'"'"'s `settled_by` to the `question` of the `decisions-asked.json` entry whose `choice` puts the finding outside this story'"'"'s scope, and to `null` when no entry does, or when the file does not exist.'
  contains "$fix" 'Only an entry of kind `intent` or `gap` can settle a park, and an entry of `decisions-taken.json` never does: `round-handoff.zsh write-verdict` refuses a `settled_by` that names no such entry.'
  contains "$fix" 'A settled park below Critical stops counting as a blocker; a parked Critical stays one either way.'
  local subs; subs="$(squeeze < "$SUBS")"
  contains "$subs" '**A fix pass that changed nothing and parked every blocker ends the round by what the parks are (#3560).**'
  contains "$subs" 'When every blocker of the round is a parked blocker below Critical that a human answer in `<work-dir>/decisions-asked.json` settles, the gate is green and the round was full-scope, the step resumes the loop and the round ends `CONVERGED` with no further panel'
  contains "$subs" 'On a delta round the next round is the closing full sweep, as for any delta round with no blockers.'
  contains "$subs" 'When any parked blocker is unsettled or Critical, the step takes the next boundary as before, so that blocker is re-raised.'
  contains "$subs" 'The resume is `resolve-story-loop.zsh --resume --fix-verdict <work-dir>/verdict-<R>-fix.json` with the run'"'"'s `--repo`, `--base`, `--issue`, `--work-dir`, `--status-file`, `--test-cmd`, `--checkpoint` and `loop_args`, and none of `--findings-file`, `--findings-tree`, `--carry-accounting`, `--risk`, `--step-timings` or `--t0`.'
  contains "$subs" 'The loop refuses it, exit 2 with nothing written, wherever those conditions do not hold, and its stderr then begins `resolve-story-loop: --fix-verdict refused:`. That refusal changes nothing, and the conductor takes the next boundary. An exit 2 with any other stderr is a usage error of the resume: report it and stop, and never take the next boundary on it. Any other exit is read as any loop exit is.'
}

@test "#3563: the boundary after a refused --fix-verdict can queue the closing full sweep, and the empty-delta arm says it does not fire then" {
  local subs; subs="$(squeeze < "$SUBS")"
  contains "$subs" '**The boundary taken after a refused `--fix-verdict` can queue the closing full sweep (#3563).** When every blocker of round R was a park a human settled, that boundary'"'"'s delta and carry are both empty, and the loop exits 20 `AWAITING_FIX` with round R+1 queued as the closing full sweep and its status reporting R rounds.'
  contains "$subs" 'No fix pass follows that exit, since no blocker is left: the conductor takes round R+1'"'"'s boundary again, and that round is the closing full sweep.'
  local x2; x2="$(squeeze < "$RL/exit-2-stale-findings.md")"
  contains "$x2" 'This refusal does not fire when the previous round'"'"'s fix verdict settled every blocker (#3563): in step mode that empty delta and empty carry queue this round as the closing full sweep, exit 20, instead.'
  contains "$subs" 'The conductor tells that exit by its zero blocking and by `<work-dir>/.closing-sweep` holding R+1, the round whose boundary it just took, never by the refusal, which writes nothing. When the marker holds R+2, round R+1 was consolidated as a delta round with no blockers, and the next boundary is round R+2'"'"'s.'
  contains "$subs" 'Taking round R+1'"'"'s boundary again is an ordinary boundary with no fix pass since the last one, never a relaunch of the round: the conductor clears as below and writes a new round-mode panel handoff, the launch input'"'"'s `resume_from` is `null`, and it runs no `resume-point` and records no attempts entry. That panel plans with `--final`.'
  local carry; carry="$(squeeze < "$RL/carry.md")"
  contains "$carry" '**A round whose previous blockers were all settled parks lists no reviewer (#3563).**'
  contains "$carry" 'The panel does neither when the previous round'"'"'s fix verdict, `<work-dir>/verdict-<R-1>-fix.json`, is `ok`, `<work-dir>/changelist-<R-1>.json` has at least one blocker, and every blocker of it is below Critical and is a `parked` item of that verdict whose `settled_by` is not null.'
  local wr; wr="$(squeeze < "$RL/workflow-round.md")"
  contains "$wr" 'A clean result of whose round the loop consolidated nothing gets no block (#3563): when the loop status is `AWAITING_FIX` with zero blocking and `<work-dir>/.closing-sweep` holds the result'"'"'s own round, no `changelist-<R>.json` exists and the root prints nothing.'
  contains "$carry" 'It then keeps the delta plan, lists no reviewer, writes the empty aggregate `[]` and returns `ok`, never `not_applicable`. It never writes the marker: the loop queues this round as the closing full sweep itself and consolidates nothing of that aggregate, and the panel of the boundary taken next reviews the whole story diff. In every other case step 1'"'"'s arm stands.'
}
