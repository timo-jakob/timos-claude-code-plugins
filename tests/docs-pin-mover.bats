#!/usr/bin/env bats
#
# The routing of `linked_docs_pin` findings (#3357, epic #3198): the
# development-docs dispatcher plans one group for the `docs-pin-mover` agent,
# after the `c4_drift` group, and the agent runs move-docs-pin.zsh once per
# finding. The script's behaviour is tests/move-docs-pin.bats; this file pins the
# dispatcher's plan and the agent's contract, which are prose a model follows.

bats_require_minimum_version 1.5.0
load assertions

setup() {
  unset GIT_DIR GIT_WORK_TREE GIT_COMMON_DIR GIT_INDEX_FILE GITHUB_ACTIONS
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  SKILL="$REPO_ROOT/development-docs/skills/maintenance/SKILL.md"
  AGENT="$REPO_ROOT/development-docs/agents/docs-pin-mover.md"
}

# The fenced json example that follows the line "Group for `<tool>`" in SKILL.md.
group_example() {
  awk -v h="Group for \`$1\`" 'index($0, h) == 1 { on = 1; next }
    on && $0 == "```json" { body = 1; next }
    body && $0 == "```" { exit }
    body { print }' "$SKILL"
}

# The agent's frontmatter value of key $1.
front() { awk -v k="$1" 'NR == 1 { next } /^---$/ { exit } index($0, k ": ") == 1 { print substr($0, length(k) + 3) }' "$AGENT"; }

# --- the dispatcher ------------------------------------------------------------------

@test "the routing table and the jq read list both tools" {
  contains "$(cat "$SKILL")" '| `c4_drift` | `docs-c4-drift-advisor` (opus) | triage / judgment |'
  contains "$(cat "$SKILL")" '| `linked_docs_pin` | `docs-pin-mover` (sonnet) | mechanical: a script moves the pin |'
  contains "$(cat "$SKILL")" "jq '{c4_drift: (.findings_by_tool.c4_drift // []),"
  contains "$(cat "$SKILL")" '     linked_docs_pin: (.findings_by_tool.linked_docs_pin // [])}'\'' "$ARGUMENTS"'
}

@test "the linked_docs_pin group: one group, isolated, docs-pin-mover, the PR title, the mount paths as files" {
  local g
  g="$(group_example linked_docs_pin)"
  [ -n "$g" ]
  [ "$(jq -r '[.tool, .agent, (.isolation | tostring), (.priority_score | tostring)] | join(" ")' <<<"$g")" = 'linked_docs_pin docs-pin-mover true 0.5' ]
  [ "$(jq -r '.suggested_pr_title' <<<"$g")" = 'docs(reference-docs): move the linked docs pin to the newest version tag' ]
  [ "$(jq -r '.group_id' <<<"$g")" = 2 ]
  contains "$(jq -r '.files[0]' <<<"$g")" 'submodule path'
  contains "$(cat "$SKILL")" '`group_id` is 1 when there is no `c4_drift` group. `files` is the mount path of'
  contains "$(cat "$SKILL")" 'each finding, its `submodule`, in the findings'\'' order.'
  contains "$(cat "$SKILL")" 'submodule is one commit on the group'\''s one branch. Pass the finding ids through'
}

@test "the order: c4_drift first, then linked_docs_pin; a c4_drift-only payload plans as before" {
  contains "$(cat "$SKILL")" 'comes first, `group_id` 1, and the `linked_docs_pin` group second, `group_id` 2;'
  contains "$(cat "$SKILL")" '`group_id` 1. A payload with only `c4_drift` findings plans exactly as it did'
  contains "$(cat "$SKILL")" 'is non-empty), after the `c4_drift` group:'
}

@test "the c4_drift group is unchanged" {
  local g
  g="$(group_example c4_drift)"
  [ "$(jq -c '.' <<<"$g")" = '{"group_id":1,"tool":"c4_drift","description":"Triage <N> C4 container-diagram drift finding(s)","findings":["<finding id>","..."],"files":["docs/architecture/c4-container.md"],"rationale":"declared-vs-detected container drift triaged together by docs-c4-drift-advisor","agent":"docs-c4-drift-advisor","isolation":true,"suggested_pr_title":"docs(architecture): reconcile the C4 Container diagram with detected reality","priority_score":0.5}' ]
}

# --- the agent -----------------------------------------------------------------------

@test "the agent's frontmatter: its name, a known model, and the tools Read, Bash and Grep" {
  [ "$(front name)" = docs-pin-mover ]
  [ "$(front model)" = sonnet ]
  [ "$(front tools)" = 'Read, Bash, Grep' ]
  [ -n "$(front description)" ]
}

@test "the agent finds the installed script by the cache glob, the working-tree copy in this repo" {
  contains "$(cat "$AGENT")" "zsh -c 'print -r -- \${CLAUDE_CONFIG_DIR:-\$HOME/.claude}/plugins/cache/*/development-docs/*/scripts/move-docs-pin.zsh(N.nOn[1])'"
  contains "$(cat "$AGENT")" '`development-docs/scripts/move-docs-pin.zsh` serves instead. When no copy is'
  contains "$(cat "$AGENT")" 'found, every finding goes to `unable_to_fix` with the reason that the script'
}

@test "the agent runs the script once per finding with --repo-dir its worktree, never repo_path" {
  contains "$(cat "$AGENT")" 'zsh <resolved path> --repo-dir <worktree> --submodule <finding.submodule> --to <finding.newest_tag>'
  contains "$(cat "$AGENT")" 'Run the script once, with `--repo-dir` set to your worktree'
  contains "$(cat "$AGENT")" 'only. **Do NOT cd here and never pass it to the script**'
}

@test "the agent's commit subject names the old pin, or the short from_commit when pinned_tag is null" {
  contains "$(cat "$AGENT")" '`docs(reference-docs): move <submodule> from <old> to <to_tag>`, where'
  contains "$(cat "$AGENT")" '`<old>` is the finding'\''s `pinned_tag`, or the short form of `from_commit`'
  contains "$(cat "$AGENT")" '(`git rev-parse --short <from_commit>`) when `pinned_tag` is null:'
}

@test "the agent maps exits to buckets, retries nothing, and makes no entry for a pin already at its tag" {
  contains "$(cat "$AGENT")" '**You retry no exit.** Whatever the exit, record it and go on to the next'
  contains "$(cat "$AGENT")" '- **Exits 4 to 7** need a person'
  contains "$(cat "$AGENT")" '`actions_requiring_review` entry naming the finding id, the submodule, the'
  contains "$(cat "$AGENT")" 'exit code and the script'\''s stderr line.'
  contains "$(cat "$AGENT")" '- **Exits 1 to 3** are tooling or contract failures'
  contains "$(cat "$AGENT")" '`unable_to_fix` with the finding id, the exit code and the script'\''s stderr'
  contains "$(cat "$AGENT")" '- When `from_commit` equals `to_commit`, the pin is already at the tag:'
  contains "$(cat "$AGENT")" 'nothing is staged, so make **no commit** and **no `actions_taken`'
}

@test "the agent lists changes_crossed as ids under review, with the unreadable-block sentence" {
  contains "$(cat "$AGENT")" 'entry for the submodule listing the ids, with the one sentence that each'
  contains "$(cat "$AGENT")" 'id is a target-architecture change this repo may have to follow. When'
  contains "$(cat "$AGENT")" '`from_block` is `unreadable`, add the sentence that the old version'\''s'
  contains "$(cat "$AGENT")" 'block could not be read, so the list is the new version'\''s whole change'
}

@test "the agent never copies document text and never edits a file under the mount" {
  contains "$(cat "$AGENT")" '- **Never copy document text.** Name change ids, tags, commits and paths'
  contains "$(cat "$AGENT")" '- **Never edit a file under the mount.** The script checks the submodule out;'
}

@test "the agent's result has the shape of docs-c4-drift-advisor's, with tool linked_docs_pin" {
  local example
  example="$(awk '$0 == "```json" { body = 1; buf = ""; next } body && $0 == "```" { body = 0; last = buf; next } body { buf = buf $0 "\n" } END { printf "%s", last }' "$AGENT")"
  [ "$(jq -r '.tool' <<<"$example")" = linked_docs_pin ]
  [ "$(jq -c 'keys' <<<"$example")" = '["actions_requiring_review","actions_taken","configured","tool","unable_to_fix"]' ]
  [ "$(jq -c '.actions_taken[0] | keys' <<<"$example")" = '["finding_id","location","summary","type","worktree_branch"]' ]
}

@test "the reference pages list the agent and the plugin's second tool" {
  contains "$(cat "$REPO_ROOT/docs/reference/agents.md")" '| `docs-pin-mover` | `sonnet` | Read, Bash, Grep |'
  contains "$(cat "$REPO_ROOT/docs/reference/plugins.md")" 'and `linked_docs_pin` to `docs-pin-mover`'
}

# The file $1 with its lines joined by one space, so a sentence wrapped across
# lines is one needle.
flat() { tr '\n' ' ' < "$1" | tr -s ' '; }

@test "the agent's failure paths and its never-drop rule, as whole sentences" {
  local a
  a="$(flat "$AGENT")"
  contains "$a" 'Otherwise the script staged the gitlink. Commit only what it staged, with the subject `docs(reference-docs): move <submodule> from <old> to <to_tag>`, where `<old>` is the finding'\''s `pinned_tag`, or the short form of `from_commit` (`git rev-parse --short <from_commit>`) when `pinned_tag` is null: `git commit -m "<subject>"`, never `git add -A`. Add one `actions_taken` entry.'
  contains "$a" 'The script checks the submodule out; you only commit the gitlink it staged.'
  contains "$a" 'If the commit itself fails (a hook rejects it), unstage the gitlink with `git reset -q -- <submodule>`, check the submodule back out at `from_commit`, and put the finding in `unable_to_fix` with the hook'\''s first error line.'
  contains "$a" 'Whatever the exit, record it and go on to the next finding: one finding'\''s stop never ends the run.'
  contains "$a" 'Never move a pin the script did not move, never pass a tag other than the finding'\''s `newest_tag`, and never drop a finding: each one ends in `actions_taken`, `actions_requiring_review` or `unable_to_fix`, except a pin already at its tag.'
  contains "$a" 'Return the branch (`git branch --show-current`) in each `actions_taken` entry, and make no commit at all when nothing moved (the runtime cleans up the empty worktree):'
  contains "$a" 'Name change ids, tags, commits and paths only — never a clause, a change'\''s `from`, `to` or `rationale`, or any other words of a linked document.'
}

@test "the dispatcher's group-order and payload sentences, as whole sentences" {
  local s
  s="$(flat "$SKILL")"
  contains "$s" 'For each handled tool with a **non-empty** finding list (and allowed by any `dispatch_filter`), emit **one group** — at most one per tool, so the plan holds zero, one or two groups.'
  contains "$s" 'A payload with only `c4_drift` findings plans exactly as it did before `linked_docs_pin` was routed.'
  contains "$s" '`group_id` is 1 when there is no `c4_drift` group.'
  contains "$s" '**#3357 routes its second tool, `linked_docs_pin`**, which the same gather emits since #3356.'
  contains "$s" 'The second tool (#3356, #3357) is a linked docs repository — a submodule marked `reference-docs = true` — whose pin is behind its remote'\''s newest version tag.'
}
