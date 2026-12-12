#!/usr/bin/env bats
#
# The four filed issue types as labels and issue forms (#3619, epic #3196).
# ensure-type-labels.zsh creates each missing `type:` label and never touches
# an existing one; the bootstrap templates ship one issue form per type, each
# applying exactly its own label. ARCHITECTURE.md, *Issue types*, is the
# contract.

bats_require_minimum_version 1.5.0

load assertions

setup() {
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  SCRIPT="$REPO_ROOT/development/skills/bootstrap/scripts/ensure-type-labels.zsh"
  FORMS="$REPO_ROOT/development/skills/bootstrap/templates/common/.github/ISSUE_TEMPLATE"
  SKILL="$REPO_ROOT/development/skills/bootstrap/SKILL.md"
  ARCH="$REPO_ROOT/ARCHITECTURE.md"
  GH_LOG="$BATS_TEST_TMPDIR/gh.log"
  LABELS="$BATS_TEST_TMPDIR/labels.txt"
  : > "$GH_LOG"
  : > "$LABELS"
  export GH_LOG LABELS
  stub_gh
}

# gh: logs each call's argv as one line; `label list` prints $LABELS, one name a
# line. GH_FAIL=list fails the list, GH_FAIL=create fails every create, and
# GH_FAIL=exists makes every create report that the label already exists.
stub_gh() {
  local bin="$BATS_TEST_TMPDIR/bin"
  mkdir -p "$bin"
  cat > "$bin/gh" <<'EOF'
#!/bin/sh
printf '%s\n' "$*" >> "$GH_LOG"
case "$1 $2" in
  "label list")
    [ "${GH_FAIL:-}" != list ] || { echo "HTTP 404: Not Found" >&2; exit 1; }
    cat "$LABELS" ;;
  "label create")
    [ "${GH_FAIL:-}" != create ] || { echo "HTTP 403: Resource not accessible" >&2; exit 1; }
    [ "${GH_FAIL:-}" != exists ] || { echo "label with name \"$3\" already exists; use \`--force\` to update its color and description" >&2; exit 1; }
    ;;
  *) exit 1 ;;
esac
EOF
  chmod +x "$bin/gh"
  export PATH="$bin:$PATH"
}

# The form as JSON, via mikefarah yq (the suite's YAML reader).
form_json() {
  yq -o=json -I=0 '.' "$FORMS/$1"
}

# The ids of a form's fields whose `validations.required` is $2 (true|false).
field_ids() {
  form_json "$1" | jq -c --argjson req "$2" \
    '[.body[] | select((.validations.required // false) == $req) | .id]'
}

# --- AC1: label creation ------------------------------------------------------

@test "no type labels: creates all four with their exact colours and descriptions, exit 0 (#3619)" {
  printf 'bug\nenhancement\n' > "$LABELS"
  run "$SCRIPT" --repo acme/widgets
  [ "$status" -eq 0 ]
  grep -qxF 'label create type:feature --repo acme/widgets --color a2eeef --description Something a user can see or do' "$GH_LOG"
  grep -qxF 'label create type:enabler --repo acme/widgets --color 5319e7 --description Work no user sees that keeps the product on its target architecture' "$GH_LOG"
  grep -qxF 'label create type:bug --repo acme/widgets --color d73a4a --description It does not do what was specified' "$GH_LOG"
  grep -qxF 'label create type:idea --repo acme/widgets --color fbca04 --description A thought, not yet analysed; invisible to the roadmap until promoted' "$GH_LOG"
  [ "$(grep -c '^label create ' "$GH_LOG")" -eq 4 ]
  contains "$output" 'created type:feature'
  contains "$output" 'created type:idea'
}

@test "all type labels present, bug and enhancement too: no create, edit or delete, exit 0 (#3619)" {
  printf 'bug\nenhancement\ntype:feature\ntype:enabler\ntype:bug\ntype:idea\n' > "$LABELS"
  run "$SCRIPT" --repo acme/widgets
  [ "$status" -eq 0 ]
  [ "$(cat "$GH_LOG")" = 'label list --repo acme/widgets --limit 1000 --json name --jq .[].name' ]
  contains "$output" 'present type:bug'
  lacks "$output" 'created'
}

@test "only the missing labels are created; an existing one in another case is left alone (#3619)" {
  printf 'Type:Bug\ntype:idea\n' > "$LABELS"
  run "$SCRIPT" --repo acme/widgets
  [ "$status" -eq 0 ]
  [ "$(grep -c '^label create ' "$GH_LOG")" -eq 2 ]
  grep -q '^label create type:feature ' "$GH_LOG"
  grep -q '^label create type:enabler ' "$GH_LOG"
  run grep -E '^label (edit|delete)|create type:(bug|idea) ' "$GH_LOG"
  [ "$status" -eq 1 ]
}

@test "the script never calls a label edit, delete or --force (#3619)" {
  run grep -nE 'label (edit|delete)|--force' "$SCRIPT"
  [ "$status" -eq 1 ]
}

@test "a create that races an existing label reads as present, exit 0 (#3619)" {
  GH_FAIL=exists run "$SCRIPT" --repo acme/widgets
  [ "$status" -eq 0 ]
  contains "$output" 'present type:feature'
  lacks "$output" 'created'
}

# --- AC1: exits ---------------------------------------------------------------

@test "usage: no arguments exits 2 (#3619)" {
  run "$SCRIPT"
  [ "$status" -eq 2 ]
  contains "$output" 'usage: ensure-type-labels.zsh --repo <owner/name>'
  [ ! -s "$GH_LOG" ]
}

@test "usage: --repo without a value exits 2 (#3619)" {
  run "$SCRIPT" --repo
  [ "$status" -eq 2 ]
  [ ! -s "$GH_LOG" ]
}

@test "usage: an unknown flag exits 2 (#3619)" {
  run "$SCRIPT" --repo acme/widgets --force
  [ "$status" -eq 2 ]
  [ ! -s "$GH_LOG" ]
}

@test "usage: a --repo that is not owner/name exits 2 (#3619)" {
  local bad
  for bad in widgets acme/ /widgets acme/widgets/x 'acme/wid gets'; do
    run "$SCRIPT" --repo "$bad"
    [ "$status" -eq 2 ]
  done
  [ ! -s "$GH_LOG" ]
}

@test "gh failure: a failing label list exits 3 and names the call (#3619)" {
  GH_FAIL=list run "$SCRIPT" --repo acme/widgets
  [ "$status" -eq 3 ]
  contains "$output" 'gh label list failed for acme/widgets'
  contains "$output" 'HTTP 404'
  run grep -c '^label create ' "$GH_LOG"
  [ "$output" = 0 ]
}

@test "gh failure: a failing label create exits 3 and names the label (#3619)" {
  GH_FAIL=create run "$SCRIPT" --repo acme/widgets
  [ "$status" -eq 3 ]
  contains "$output" 'gh label create type:feature failed for acme/widgets'
  contains "$output" 'HTTP 403'
}

# --- AC2: the four forms --------------------------------------------------------

@test "each form applies exactly its one type label and nothing else (#3619)" {
  local t
  for t in feature enabler bug idea; do
    [ "$(form_json "$t.yml" | jq -c '.labels')" = "[\"type:$t\"]" ]
  done
}

@test "the template set holds exactly the four type forms (#3619)" {
  [ "$(cd "$FORMS" && ls | sort | tr '\n' ' ')" = 'bug.yml enabler.yml feature.yml idea.yml ' ]
}

@test "feature.yml: who, problem and outcome required, out of scope optional, no proposed solution (#3619)" {
  [ "$(field_ids feature.yml true)" = '["who","problem","outcome"]' ]
  [ "$(field_ids feature.yml false)" = '["out-of-scope"]' ]
  [ "$(form_json feature.yml | jq -r '.body[] | select(.id == "who") | .attributes.label')" = 'Who is it for?' ]
  [ "$(form_json feature.yml | jq -r '.body[] | select(.id == "problem") | .attributes.label')" = 'What problem does it solve for them?' ]
  [ "$(form_json feature.yml | jq -r '.body[] | select(.id == "outcome") | .attributes.label')" = 'What can they see or do when it is done?' ]
  [ "$(form_json feature.yml | jq -r '.body[] | select(.id == "out-of-scope") | .attributes.label')" = 'Out of scope' ]
  run grep -niE 'proposal|proposed solution' "$FORMS/feature.yml" "$FORMS/enabler.yml" "$FORMS/idea.yml"
  [ "$status" -eq 1 ]
}

@test "enabler.yml: the calling clause and what changes required, what must not change optional (#3619)" {
  [ "$(field_ids enabler.yml true)" = '["called-for-by","what-changes"]' ]
  [ "$(field_ids enabler.yml false)" = '["must-not-change"]' ]
  [ "$(form_json enabler.yml | jq -r '.body[0].attributes.label')" = 'Which target-architecture clause or change-log entry calls for it?' ]
  [ "$(form_json enabler.yml | jq -r '.body[] | select(.id == "what-changes") | .attributes.label')" = 'What changes?' ]
  [ "$(form_json enabler.yml | jq -r '.body[] | select(.id == "must-not-change") | .attributes.label')" = 'What must not change?' ]
}

@test "bug.yml keeps today's fields and adds an optional breaks-which-story field (#3619)" {
  [ "$(field_ids bug.yml true)" = '["what-happened","expected"]' ]
  [ "$(field_ids bug.yml false)" = '["environment","logs","breaks"]' ]
  [ "$(form_json bug.yml | jq -r '.body[] | select(.id == "breaks") | .attributes.label')" = 'Which story or issue does it break?' ]
}

@test "idea.yml has exactly one field, and it is required (#3619)" {
  [ "$(form_json idea.yml | jq '.body | length')" -eq 1 ]
  [ "$(field_ids idea.yml true)" = '["idea"]' ]
  [ "$(form_json idea.yml | jq -r '.body[] | select(.id == "idea") | .attributes.label')" = 'What is the idea?' ]
}

# --- AC3 and AC4: bootstrap wiring and the contract --------------------------

@test "bootstrap Step 4b.5 runs ensure-type-labels.zsh (#3619)" {
  local block
  block="$(sed -n '/^### 4b\.5\./,/^### 4c/p' "$SKILL" | tr -s '[:space:]' ' ')"
  contains "$block" '"<skill-base-dir>/scripts/ensure-type-labels.zsh" --repo "<owner>/<repo>"'
  contains "$block" 'a missing form is written, and an existing `bug.yml` or `feature.yml` that differs'
  contains "$block" 'with **skip** as the default'
  contains "$block" "A State D run never reaches Step 3 for a form already on disk, and makes the same offer from its step 4's issue-forms paragraph."
}

@test "Step 4b.5 states what the script guarantees and how its exits are handled (#3619)" {
  local block
  block="$(sed -n '/^### 4b\.5\./,/^### 4c/p' "$SKILL" | tr -s '[:space:]' ' ')"
  starts_with "$block" '### 4b.5. Workflow and type labels (`blocked`, `type:`)'
  contains "$block" "It creates each of \`type:feature\`, \`type:enabler\`, \`type:bug\` and \`type:idea\` the repo is missing, with its fixed colour and description, prints \`created\` or \`present\` per label, and never recolours, renames or deletes an existing label — GitHub's default \`bug\` and \`enhancement\` included."
  contains "$block" 'Exit 3 is a `gh` failure (stderr names the call): do not retry; report it in Step 5 as a TODO to re-run the command once the account can create labels.'
  contains "$block" 'Exit 2 is your own malformed call: fix it and re-run once.'
  contains "$block" 'When no GitHub repo exists at this point — `has_github_remote` was `false` at detection and Q1 was answered no, or its `gh repo create` failed — there is no repo to label: do not run the script, and never pass a guessed slug.'
  contains "$block" 'Report it in Step 5 as a TODO to run the command once the GitHub repo exists; that TODO is left only when no repo exists.'
  contains "$block" "A repo Q1 just created is labelled as usual, although detection's \`has_github_remote\` still reads \`false\`: pass the \`<owner>/<repo>\` that \`gh repo create\` created."
}

@test "SKILL.md's State C routes the 4b.5 type labels to that step's gh-failure Step 5 TODO (#3619)" {
  contains "$(tr -s '[:space:]' ' ' < "$SKILL")" 'degrade each to its `SETUP.md` manual instruction (the 4b.5 type labels, which `SETUP.md` does not cover, to the Step 5 TODO that step gives a `gh` failure) rather than re-prompting mid-run'
}

@test "SKILL.md's State D issue-forms paragraph offers the diff and runs the label call (#3619)" {
  local para
  para="$(sed -n '/The issue forms need two things/,/never name a label the repo lacks/p' "$SKILL" | tr -s '[:space:]' ' ')"
  contains "$para" '`.github/ISSUE_TEMPLATE/*` is an unstamped scaffold, so the drift detector never sees a `bug.yml` or `feature.yml` written before the type labels.'
  contains "$para" "and an accepted overwrite is a committable delta, which step 5a's no-drift stop does not swallow."
  contains "$para" 'compare those two on-disk files with their templates: one that differs is shown in the Step 2 plan as a diff with **skip** as the default'
  contains "$para" "And whenever this run writes any issue form — a gap-fill render or an accepted overwrite — run Step 4b.5's \`ensure-type-labels.zsh\` call once the plan is confirmed, with that step's exit handling, so the forms never name a label the repo lacks."
}

@test "SKILL.md's State D no-drift stop lets a differing bug.yml or feature.yml through (#3619)" {
  contains "$(tr -s '[:space:]' ' ' < "$SKILL")" "So does a \`bug.yml\` or \`feature.yml\` that differs from its template (step 4's issue-forms paragraph, #3619 — its comparison runs before this stop is decided): do not stop — continue to the Step 2 plan."
}

@test "bootstrap's Step 3 file list names all four forms (#3619)" {
  grep -qF -- '- `.github/ISSUE_TEMPLATE/feature.yml`, `enabler.yml`, `bug.yml`, `idea.yml`' "$SKILL"
}

@test "ARCHITECTURE.md states the four labels, at most one per issue, and why native types are not used (#3619)" {
  local section
  section="$(awk '$0 == "## Issue types (#3619)" { on = 1; print; next } on && /^## / { exit } on { print }' "$ARCH" | tr -s '[:space:]' ' ')"
  [ -n "$section" ]
  contains "$section" 'carries **at most one** type label'
  contains "$section" '- `type:feature`, colour `a2eeef`:'
  contains "$section" '- `type:enabler`, colour `5319e7`:'
  contains "$section" '- `type:bug`, colour `d73a4a`:'
  contains "$section" '- `type:idea`, colour `fbca04`:'
  contains "$section" "GitHub's native issue types are not used"
}
