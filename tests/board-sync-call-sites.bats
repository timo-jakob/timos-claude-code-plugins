#!/usr/bin/env bats
#
# The development skills keep the product board current (#3623, #3723, epic #3196).
# refine-issue and resolve-issue sync an issue's card with the development
# plugin's copy of sync-board.zsh at the call sites pinned below, and a failed
# sync warns and never stops the run. These tests pin each
# call site inside the section that makes it, the one warn-and-continue rule in
# both SKILL.md files, and the how-to page that lists them.

bats_require_minimum_version 1.5.0

load assertions

setup() {
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  REFINE="$REPO_ROOT/development/skills/refine-issue/SKILL.md"
  RESOLVE="$REPO_ROOT/development/skills/resolve-issue/SKILL.md"
  HOWTO="$REPO_ROOT/docs/how-to/set-up-the-product-board.md"
}

# section <file> <start-prefix> <end-prefix> — the lines from the first line
# starting with <start-prefix> up to, not including, the next line starting
# with <end-prefix>, whitespace squeezed to single spaces. Literal prefixes,
# never patterns.
section() {
  awk -v s="$2" -v e="$3" '
    on && index($0, e) == 1 { exit }
    index($0, s) == 1 { on = 1 }
    on { print }
  ' "$1" | tr -s '[:space:]' ' '
}

# The guardrail is worded the same in both files.
GUARD_1='- **Board sync (#3623)** — to *sync the board for* an issue, run `"<skill-base-dir>/../../scripts/board/sync-board.zsh" --repo "$REPO" --issue <N>`, the development plugin'"'"'s copy, so no product plugin is needed, and relay its line.'
GUARD_2='On exit 4 print one warning line naming `gh auth refresh -h github.com -s project`; on exit 5 one naming the fix, bootstrap the board with `create-board.zsh`; on any other non-zero exit one warning line with the script'"'"'s stderr.'
GUARD_3='In every case continue unchanged: a sync failure never stops a refinement or a build, and is never retried.'

@test "the path both skills name resolves to the development copy of sync-board.zsh (#3623)" {
  [ -x "$REPO_ROOT/development/skills/refine-issue/../../scripts/board/sync-board.zsh" ]
  [ -x "$REPO_ROOT/development/skills/resolve-issue/../../scripts/board/sync-board.zsh" ]
}

@test "both SKILL.md files state the warn-and-continue rule in their Guardrails (#3623)" {
  local f g
  for f in "$REFINE" "$RESOLVE"; do
    g="$(section "$f" '## Guardrails' '## ')"
    contains "$g" "$GUARD_1"
    contains "$g" "$GUARD_2"
    contains "$g" "$GUARD_3"
  done
}

@test "refine-issue syncs the issue after the Step 3 write-back (#3623)" {
  local s
  s="$(section "$REFINE" '## Step 3 ' '## Step 4 ')"
  contains "$s" '**Then sync the board (#3623).** Once the write-back and its edges are done, sync the board for `<N>` (*Board sync*, Guardrails).'
}

@test "refine-issue syncs the issue after it applies or removes needs-refinement (#3623)" {
  local s
  s="$(section "$REFINE" '## Step 5 ' '## Step 6 ')"
  contains "$s" '**Sync the board after each label change (#3623).** Whenever this skill applies or removes `needs-refinement` on an issue, sync the board for that issue right after (*Board sync*, Guardrails): the `READY` branch below syncs `<N>` once its removal ends, whichever way it ends.'
}

@test "refine-issue syncs each filed child, then the parent, after a split — from SKILL.md, not the script (#3623)" {
  local s
  s="$(section "$REFINE" '**Filing the split.**' '### Step 2 — the all-auto check')"
  contains "$s" '**Then sync the board (#3623).** After `file-split-children.zsh` returns a report (exit 0 or 5), sync the board for each issue in the report'"'"'s `filed[]`, then for its `parent` (*Board sync*, Guardrails).'
  contains "$s" 'The call is made here, in this file, and not in the script, so the script does not depend on the board.'
  run -1 grep -n 'sync-board' "$REPO_ROOT/development/skills/refine-issue/scripts/file-split-children.zsh"
}

@test "resolve-issue syncs the issue right after the readiness gate applies needs-refinement (#3623)" {
  local s
  s="$(section "$RESOLVE" '### 0b.' '### 1.')"
  # The sync is the line straight after the label edit, inside the same block.
  contains "$s" 'gh issue edit <N> --add-label needs-refinement "<skill-base-dir>/../../scripts/board/sync-board.zsh" --repo "$REPO" --issue <N> # sync the board (Board sync, #3623) ```'
}

@test "resolve-issue syncs the issue after opening the PR and after the merge (#3623)" {
  local s
  s="$(section "$RESOLVE" '### 6.' '### 7.')"
  contains "$s" '**Sync the board (#3623).** Once open-pr returns the PR number, sync the board for the issue, and again once this run reads the PR `MERGED` (*Board sync*, Guardrails).'
}

@test "resolve-issue syncs each unready child after the epic pre-flight labels it (#3623)" {
  local s
  s="$(section "$RESOLVE" '### E1b.' '### E2.')"
  contains "$s" 'ensure the `needs-refinement` label and post its refinement questions as a comment (exactly as Single-issue step 0b does), then sync the board for that child (*Board sync*, Guardrails).'
}

@test "resolve-issue's epic walk syncs the child then its parent epic, on a PR and on a close (#3623)" {
  local s
  s="$(section "$RESOLVE" '### E3.' '### E4.')"
  contains "$s" '**Sync the board in the walk (#3623).** Once a child'"'"'s PR is open, and again once the child closes, sync the board for the child, then for the epic — in a tree the leaf'"'"'s direct parent node, not the target (*Board sync*, Guardrails).'
  contains "$s" 'A re-run does so first, for every leaf or inner node E1'"'"'s `--tree` read shows closed: the node, then its direct parent.'
}

@test "resolve-issue syncs the epic right after E5 closes it, each inner node of a tree included (#3723)" {
  local s t
  s="$(section "$RESOLVE" '### E5.' '## Guardrails')"
  contains "$s" 'gh issue close <epic#> --comment "<closing summary>"'
  contains "$s" '**Then sync the board (#3723).** Right after the close, sync the board for the epic, so its card reaches Done (*Board sync*, Guardrails); in a tree, each inner node'"'"'s E5 syncs that node, then its direct parent, after its close.'
  # The sync comes after the close, never before it.
  local before="${s%%'**Then sync the board (#3723).**'*}"
  contains "$before" 'gh issue close <epic#>'
  t="$(section "$REPO_ROOT/development/skills/resolve-issue/reference/epic-tree.md" '## E4 and E5 — bottom-up' '## The #2695 assumption')"
  contains "$t" '- **An inner node'"'"'s E5 syncs the board for that node, then for its direct parent**, right after its close (#3723).'
}

@test "the how-to page says what keeps the board current, naming each call site (#3623)" {
  local s refine resolve
  s="$(section "$HOWTO" '## What keeps it current' '## When it fails')"
  [ -n "$s" ]
  contains "$s" 'Each sync runs the development plugin'"'"'s `scripts/board/sync-board.zsh --repo <owner/name> --issue <N>`, so the product plugin need not be installed.'
  # Each call site is pinned under its own skill's list header.
  refine="$(section "$HOWTO" '## What keeps it current' '`/development:resolve-issue` syncs:')"
  contains "$refine" '`/development:refine-issue` syncs: - the issue, after its Step 3 write-back;'
  contains "$refine" '- the issue, after it applies or removes `needs-refinement`;'
  contains "$refine" '- after a split, each child it filed, then the parent.'
  resolve="$(section "$HOWTO" '`/development:resolve-issue` syncs:' 'A sync that fails')"
  contains "$resolve" '`/development:resolve-issue` syncs: - the issue, after the readiness gate applies `needs-refinement` to it;'
  contains "$resolve" '- each unready child, after the epic pre-flight applies `needs-refinement` to it;'
  contains "$resolve" '- the issue, after its PR opens, and again after the run sees the PR merged;'
  contains "$resolve" '- in an epic walk, the child and then its parent epic, after the child'"'"'s PR opens and again after the child closes;'
  contains "$resolve" '- the epic, after E5 closes it, and in a tree walk each inner node and then its direct parent, after the node closes.'
  contains "$s" 'A sync that fails never stops the run.'
}
