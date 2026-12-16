#!/usr/bin/env bats
#
# The development skills keep the product board current (#3623). refine-issue
# and resolve-issue run the development plugin's copy of sync-board.zsh at each
# step where they change an issue's state, and a failed sync is one warning line
# that never stops the run. The script has its own suite (product-sync-board.bats);
# these needles pin the call sites and the warn-and-continue handling in both
# SKILL.md files, and the docs that name them.
#
# Each needle is anchored by content, never by line (#1189).

bats_require_minimum_version 1.5.0

load assertions

setup() {
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  REFINE="$REPO_ROOT/development/skills/refine-issue/SKILL.md"
  RESOLVE="$REPO_ROOT/development/skills/resolve-issue/SKILL.md"
  HOWTO="$REPO_ROOT/docs/how-to/set-up-the-product-board.md"
  REFPAGE="$REPO_ROOT/docs/reference/product-board.md"
  ARCH="$REPO_ROOT/ARCHITECTURE.md"
  SYNC="$REPO_ROOT/development/scripts/board/sync-board.zsh"
}

# The lines of the section headed exactly $1 in $2, up to the next heading of
# the same or a higher level; fenced lines are never read as headings.
section() {
  awk -v h="$1" '
    /^```/ { fence = !fence }
    !fence && $0 == h { f = 1; match(h, /^#+/); lvl = RLENGTH; next }
    f && !fence && /^#+ / { match($0, /^#+/); if (RLENGTH <= lvl) exit }
    f' "$2"
}

# The guardrail bullet, from its first line up to (not including) the next
# top-level bullet or the end of the file.
guardrail() {
  awk '
    /^- \*\*A board sync never stops the run \(#3623\)\.\*\*/ { f = 1; print; next }
    f && /^- / { exit }
    f' "$1"
}

# The line number of the first line of $2 holding the fixed string $1.
line_of() {
  awk -v n="$1" 'index($0, n) { print NR; exit }' "$2"
}

# --- the warn-and-continue guardrail, in both skills -------------------------

@test "both skills carry the same board-sync guardrail" {
  local a b
  a="$(guardrail "$RESOLVE")"
  b="$(guardrail "$REFINE")"
  [ -n "$a" ]
  [ "$a" = "$b" ]
}

@test "the guardrail runs the development plugin's copy from the repository root" {
  local g
  g="$(guardrail "$RESOLVE")"
  contains "$g" 'Each board sync runs, from the repository root, the development'
  contains "$g" 'plugin'"'"'s own copy: `"<skill-base-dir>/../../scripts/board/sync-board.zsh" --repo "$REPO" --issue <N>`, so the'
  contains "$g" 'product plugin need not be installed. Exit 0 needs no report.'
}

@test "the path the guardrail names resolves to the development copy from each skill" {
  local d
  for d in refine-issue resolve-issue; do
    [ -x "$REPO_ROOT/development/skills/$d/../../scripts/board/sync-board.zsh" ]
  done
}

@test "exit 4 prints one warning line naming the project-scope fix" {
  local g
  g="$(guardrail "$RESOLVE")"
  contains "$g" 'A failed sync prints one warning line: the first'
  contains "$g" 'below on exit 4,'
  contains "$g" '  warning: the board was not synced: the gh token lacks the project scope; run gh auth refresh -h github.com -s project'
}

@test "exit 5 prints one warning line naming the board bootstrap" {
  local g
  g="$(guardrail "$RESOLVE")"
  contains "$g" 'the second on exit 5,'
  contains "$g" "  warning: the board was not synced: no board is linked to <owner/name>; bootstrap it with the development plugin's scripts/board/create-board.zsh --repo <owner/name>"
}

@test "any other non-zero exit (2 or 3) prints one warning line with the stderr" {
  local g
  g="$(guardrail "$RESOLVE")"
  contains "$g" 'the third on any other non-zero exit, with `sync-board.zsh exited <code>`'
  contains "$g" 'in place of its stderr'"'"'s first line when its stderr is empty:'
  contains "$g" '  warning: the board was not synced: <the first line of its stderr>'
}

@test "the warning lines sit in one fenced block, one per failure branch" {
  local g block
  g="$(guardrail "$RESOLVE")"
  block="$(printf '%s\n' "$g" | awk '/^  ```text$/ { f = 1; next } f && /^  ```$/ { exit } f')"
  [ "$(printf '%s\n' "$block" | grep -c '^  warning: the board was not synced: ')" -eq 3 ]
  [ "$(printf '%s\n' "$block" | grep -c .)" -eq 3 ]
}

@test "a failed sync never stops a refinement or a build" {
  local g
  g="$(guardrail "$RESOLVE")"
  contains "$g" 'Then go on exactly as after exit 0: a sync failure never stops a refinement or a build, never changes the run'"'"'s'
  contains "$g" 'outcome or record, and is never retried.'
}

@test "the fixes the warnings name are the ones the script documents for exits 4 and 5" {
  local h
  h="$(sed -n '/^# Exit codes:/,/^$/p' "$SYNC")"
  contains "$h" '#   4 — the gh token lacks the `project` scope; stderr names'
  contains "$h" '`gh auth refresh -h github.com -s project`'
  contains "$h" '#   5 — no open project titled `<name> board` is linked to the repository;'
  contains "$h" "stderr names the development plugin's create-board.zsh"
  [ -x "$REPO_ROOT/development/scripts/board/create-board.zsh" ]
}

# --- resolve-issue's call sites -----------------------------------------------

@test "resolve-issue syncs the issue after the readiness gate applies needs-refinement" {
  local s label sync
  s="$(section '### 0b. Readiness gate — is the story ready to build? (do NOT skip)' "$RESOLVE")"
  contains "$s" '  "<skill-base-dir>/../../scripts/board/sync-board.zsh" --repo "$REPO" --issue <N>   # board sync (#3623)'
  label="$(printf '%s\n' "$s" | grep -nF 'gh issue edit <N> --add-label needs-refinement' | cut -d: -f1)"
  sync="$(printf '%s\n' "$s" | grep -nF '# board sync (#3623)' | cut -d: -f1)"
  [ -n "$label" ]
  [ "$sync" -eq $(( label + 1 )) ]
}

@test "resolve-issue syncs the issue after opening the PR and again after the merge" {
  local s
  s="$(section '### 6. Open the bot-authored PR' "$RESOLVE")"
  contains "$s" '**Sync the board (#3623).** Once open-pr returns the PR number, run the board sync for the issue, and run it again'
  contains "$s" 'when this step reads the PR `MERGED`; a run that ends before the merge syncs once.'
}

@test "resolve-issue syncs each unready child after the epic pre-flight labels it" {
  local s
  s="$(section '### E1b. Readiness pre-flight — gate ALL children before building anything' "$RESOLVE")"
  contains "$s" 'refinement questions as a comment (exactly as Single-issue step 0b does),
  then run the board sync for that child (#3623). Then'
}

@test "resolve-issue's epic walk syncs the child then the epic on a PR, and the epic on a merge" {
  local s
  s="$(section '### E3. Resolve — drive ALL children in one invocation' "$RESOLVE")"
  contains "$s" '**Sync the board in the walk (#3623).** When a child'"'"'s PR opens (its run reaches §6, or its step returns `done`), run'
  contains "$s" 'the board sync for the child, then for the epic. When E3 reads a child'"'"'s PR merged, run it for the epic.'
}

@test "resolve-issue marks its four board-sync sites and the guardrail, and nothing else, with #3623" {
  # 0b's code line, §6, E1b, E3 and the guardrail each carry #3623 once.
  [ "$(grep -c '#3623' "$RESOLVE")" -eq 5 ]
}

# --- refine-issue's call sites ------------------------------------------------

@test "refine-issue syncs the issue after the Step 3 write-back" {
  local s edges sync
  s="$(section '## Step 3 — write back the approved rewrite (human-authored)' "$REFINE")"
  contains "$s" '**Then sync the board (#3623).** After that step, run the board sync for `<N>`, in every mode.'
  edges="$(printf '%s\n' "$s" | grep -nF 'add-blocked-by-edges.zsh" --repo' | cut -d: -f1)"
  sync="$(printf '%s\n' "$s" | grep -nF '**Then sync the board (#3623).**' | cut -d: -f1)"
  [ -n "$edges" ]
  [ "$sync" -gt "$edges" ]
}

@test "refine-issue syncs the issue after Step 5 removes needs-refinement" {
  local s
  s="$(section '## Step 5 — resolve the label, honestly' "$REFINE")"
  contains "$s" '**When that sets `STATE_OUTCOME="refined-ready"`, run the board sync for `<N>` (#3623).** This skill applies'
  contains "$s" '`needs-refinement` only through `file-split-children.zsh`, whose sync follows *Filing the split*.'
}

@test "refine-issue syncs each filed child and then the parent after a split" {
  local file sync
  grep -qF '**Sync the board after the split (#3623).** Once `file-split-children.zsh` returns exit 0 or 5, run the board sync for' "$REFINE"
  grep -qF 'each issue in its report'"'"'s `filed[]` (each entry'"'"'s `issue`), in order, then for its `parent`. The call lives here, not' "$REFINE"
  grep -qF 'in the script, so the script does not depend on the board.' "$REFINE"
  file="$(line_of '"<skill-base-dir>/scripts/file-split-children.zsh" --repo "$REPO" --parent <N> --plan <plan.json>' "$REFINE")"
  sync="$(line_of '**Sync the board after the split (#3623).**' "$REFINE")"
  [ -n "$file" ]
  [ "$sync" -gt "$file" ]
}

@test "file-split-children.zsh itself never calls the board" {
  run grep -c 'sync-board' "$REPO_ROOT/development/skills/refine-issue/scripts/file-split-children.zsh"
  [ "$output" = 0 ]
}

@test "refine-issue marks its three board-sync sites and the guardrail, and nothing else, with #3623" {
  [ "$(grep -c '#3623' "$REFINE")" -eq 4 ]
}

# --- the docs ------------------------------------------------------------------

@test "the how-to page has a 'What keeps it current' section naming each call site" {
  local s
  s="$(section '## What keeps it current' "$HOWTO")"
  [ -n "$s" ]
  contains "$s" '`/development:refine-issue` | after Step 3 writes back the rewrite | the issue |'
  contains "$s" '`/development:refine-issue` | after Step 5 removes `needs-refinement` | the issue |'
  contains "$s" '`/development:refine-issue` | after `file-split-children.zsh` files a split | each filed child, then the parent |'
  contains "$s" '`/development:resolve-issue` | after the readiness gate applies `needs-refinement` | the issue |'
  contains "$s" '`/development:resolve-issue` | after opening the PR, and again after the merge when the run sees it | the issue |'
  contains "$s" '`/development:resolve-issue` | after the epic pre-flight applies `needs-refinement` to an unready child | that child |'
  contains "$s" '`/development:resolve-issue` | in an epic walk, after a child'"'"'s PR opens | the child, then the epic |'
  contains "$s" '`/development:resolve-issue` | in an epic walk, after a child'"'"'s PR merges | the epic |'
  contains "$s" '`/product:capture-idea` | after it files an Idea | the Idea |'
}

@test "the how-to page states which copy each skill runs and the warn-and-continue handling" {
  local s
  s="$(section '## What keeps it current' "$HOWTO")"
  contains "$s" 'Once the board exists, the skills that change an issue'"'"'s state sync that issue'"'"'s card themselves. The two'
  contains "$s" '`development` skills run the `development` plugin'"'"'s copy of the sync,'
  contains "$s" '`scripts/board/sync-board.zsh --repo <owner/name> --issue <N>`, so the `product` plugin need not be installed;'
  contains "$s" '`/product:capture-idea` runs the `product` plugin'"'"'s own:'
  contains "$s" '`/development:refine-issue` applies `needs-refinement` only through `file-split-children.zsh`, so the split row covers'
  contains "$s" 'it. A failed sync never stops a refinement or a build. The two development skills print one warning line and go on:'
  contains "$s" 'on exit 4 it names `gh auth refresh -h github.com -s project`, on exit 5 it names the development plugin'"'"'s'
  contains "$s" '`scripts/board/create-board.zsh --repo <owner/name>`, and on any other exit it carries the first line of the sync'"'"'s'
  contains "$s" 'stderr, or `sync-board.zsh exited <code>` when there is none. Running this page'"'"'s command again re-syncs every'
}

@test "the reference page names the development skills' syncs and links the how-to section" {
  grep -qF 'filed. `/development:refine-issue` and `/development:resolve-issue` run the `development` plugin'"'"'s copy,' "$REFPAGE"
  grep -qF '`development/scripts/board/sync-board.zsh`, at each step where they change an issue'"'"'s state; a failed sync there is one' "$REFPAGE"
  grep -qF 'warning line too, and the refinement or the build goes on.' "$REFPAGE"
  grep -qF '[Set up the product board](../how-to/set-up-the-product-board.md#what-keeps-it-current) lists each of those steps.' "$REFPAGE"
}

@test "ARCHITECTURE.md's skip-with-a-warning rule names the development skills' syncs" {
  local s
  s="$(section '## Product board (#3621)' "$ARCH")"
  contains "$s" 'fails the work the board only shows. `/development:refine-issue` and'
  contains "$s" '`/development:resolve-issue` sync each issue whose state they change, with the'
  contains "$s" 'development plugin'"'"'s copy `development/scripts/board/sync-board.zsh` (#3623),'
  contains "$s" 'and a failed sync there is one warning line that never stops a refinement or a'
  contains "$s" 'build; each skill'"'"'s Guardrails state the call sites'"'"' handling.'
}

@test "each board-sync rule sentence is pinned whole" {
  grep -qF '**A board sync never stops the run (#3623).**' "$RESOLVE"
  grep -qF '**A board sync never stops the run (#3623).**' "$REFINE"
  grep -qF 'After that step, run the board sync for `<N>`, in every mode.' "$REFINE"
  grep -qF '**When that sets `STATE_OUTCOME="refined-ready"`, run the board sync for `<N>` (#3623).**' "$REFINE"
}
