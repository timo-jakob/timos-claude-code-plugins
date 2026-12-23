#!/usr/bin/env bats
#
# A firm grooming estimate once a story is Ready (#3791, task 12 of epic #3197).
#
# Once refine-issue's Step 5 READY branch has removed `needs-refinement` — the
# branch Step 1's READY shortcut runs too — it runs
# `/product:groom-backlog <N> --firm --files <inventory.json>` with the story's
# declared file inventory. With the `product` plugin not installed it says so in
# one line and goes on: refinement never fails over grooming. A skill cannot
# run under bats, so these pin the prose the refiner follows.

bats_require_minimum_version 1.5.0

load assertions

setup() {
  unset GIT_DIR GIT_WORK_TREE GIT_COMMON_DIR GIT_INDEX_FILE GITHUB_ACTIONS
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  SKILL="$REPO_ROOT/development/skills/refine-issue/SKILL.md"
  GROOM="$REPO_ROOT/product/skills/groom-backlog/SKILL.md"
  BODY="$(tr -s '[:space:]' ' ' < "$SKILL")"
}

# The READY branch's own text, from its bullet to the NEEDS_REFINEMENT bullet.
ready_branch() {
  awk '/^## Step 5 — resolve the label, honestly/ { s = 1 } s && /^- \*\*`NEEDS_REFINEMENT`\*\*/ { exit } s' "$SKILL" \
    | tr -s '[:space:]' ' '
}

@test "the READY branch names the firm grooming command with the declared inventory (#3791)" {
  local branch
  branch="$(ready_branch)"
  contains "$branch" '**Then take a firm estimate (#3791).** Once `STATE_OUTCOME` is `refined-ready`, write the Ready verdict'"'"'s declared file inventory, its `size.inventory`, as `{"files": [ … ]}` to `<firm-inventory.json>` outside the repository, and run `/product:groom-backlog <N> --firm --files <firm-inventory.json>` with the Skill tool, relaying the line it prints.'
  contains "$branch" 'Step 1'"'"'s `READY` shortcut takes this step too, since it runs this branch.'
}

@test "a verdict with an absent or empty inventory falls back to Step 2's, then skips in one line (#3791)" {
  local branch
  branch="$(ready_branch)"
  contains "$branch" 'A verdict whose `size.inventory` is absent or `[]` takes the declared inventory Step 2'"'"'s size check last sized in this run; when that is absent or names no file either, print `no declared file inventory: no firm estimate for #<N>.` and go on.'
}

@test "a missing product plugin is one line, and refinement never fails over grooming (#3791)" {
  local branch
  branch="$(ready_branch)"
  contains "$branch" 'When the `product` plugin is not installed — the Skill tool lists no `product:groom-backlog` — print `product plugin not installed: no firm estimate for #<N>.` and go on.'
  contains "$branch" '**Refinement never fails over grooming:** whatever `--firm` prints or stops on, the run'"'"'s outcome, the label and Step 7'"'"'s record stay as they are, and the flow goes on from here exactly as if `--firm` had not run: a stop inside groom-backlog ends only the firm estimate, never this run.'
}

@test "the firm estimate runs only after a removal that set refined-ready, never on a still-set label (#3791)" {
  local branch
  branch="$(ready_branch)"
  contains "$branch" 'A run whose removal failed, with `STATE_OUTCOME` left empty, takes no firm estimate.'
}

@test "the command refine-issue names is the one groom-backlog accepts (#3791)" {
  contains "$(tr -s '[:space:]' ' ' < "$GROOM")" '`/product:groom-backlog <N> --firm --files <inventory.json>` turns a Ready story'"'"'s declared file inventory into a firm estimate.'
  contains "$BODY" '`/product:groom-backlog <N> --firm --files <firm-inventory.json>`'
}
