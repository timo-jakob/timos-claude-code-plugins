#!/usr/bin/env bats
#
# approver-can-judge.zsh (#3660): can the Claude Approver judge this repo's PRs?
# Yes when the repo type ships an approve skill, the repo has its Approver policy
# and the Approver App is registered and installed. Otherwise a human is needed,
# for one named reason: a decision is exit 0 with an EMPTY stderr, a broken setup
# is exit 1 with its diagnostic relayed.

bats_require_minimum_version 1.5.0
load assertions
load claude-apps-stubs

setup() {
  claude_apps_stubs
  write_registry
  in_personal_repo "timo-jakob"
  unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE CLAUDE_PLUGIN_APPROVER
  export JUDGE="$REPO_ROOT/development/scripts/approval/approver-can-judge.zsh"
  REPO="$BATS_TEST_TMPDIR/repo"
  git init -q "$REPO" && cd "$REPO"
}

python_repo() { printf '[project]\nname = "widget"\n' > pyproject.toml; }
java_repo() { printf 'plugins { java }\n' > build.gradle.kts; }
go_repo() { printf 'module example.com/widget\n\ngo 1.24\n' > go.mod; }
swift_repo() { printf '// swift-tools-version:6.0\n' > Package.swift; }
javascript_repo() { printf '{"name": "widget"}\n' > package.json; }
plugin_repo() { mkdir -p .claude-plugin && printf '{}' > .claude-plugin/marketplace.json; }
policy() { mkdir -p .claude && printf '# Approver policy\n' > .claude/approver-policy.md; }

judge() { run --separate-stderr zsh "$JUDGE"; }

# assert_decision <stdout>: a decision — exit 0, exactly that answer, no stderr.
assert_decision() {
  [ "$status" -eq 0 ] || return 1
  [ "$output" = "$1" ] || return 1
  [ -z "$stderr" ]
}

# assert_broken <reason>: exit 1, a human, that reason, and a diagnostic.
assert_broken() {
  [ "$status" -eq 1 ] || return 1
  [ "$output" = $'judge=human\nreason='"$1" ] || return 1
  [ -n "$stderr" ]
}

# No stub was called: no gh, Keychain or GitHub API request was made.
assert_nothing_probed() {
  [ ! -e "$STUB_DIR/gh.log" ] || return 1
  [ ! -e "$STUB_DIR/security.log" ] || return 1
  [ ! -e "$STUB_DIR/curl.log" ]
}

# A copy of the helper beside stub probes at the same relative paths. $1 is the
# detector's body, $2 the owner probe's, $3 the mint probe's.
judge_with_stub_probes() {
  local root="$BATS_TEST_TMPDIR/plugin"
  mkdir -p "$root/scripts/approval" "$root/skills/resolve-issue/scripts" \
    "$root/skills/bootstrap/scripts" "$root/skills/maintenance/scripts"
  cp "$REPO_ROOT/development/scripts/approval/approver-can-judge.zsh" "$root/scripts/approval/"
  printf '%s\n' "$1" > "$root/skills/resolve-issue/scripts/review-dispatch.zsh"
  printf '%s\n' "$2" > "$root/skills/bootstrap/scripts/claude-apps-owner.zsh"
  printf '%s\n' "$3" > "$root/skills/maintenance/scripts/mint-approver-token.zsh"
  JUDGE="$root/scripts/approval/approver-can-judge.zsh"
}

# --- the Approver can judge ---------------------------------------------------

@test "python, java, swift and go with their policy and the App: the Approver can judge" {
  local lang
  for lang in python java swift go; do
    rm -rf "$REPO" && git init -q "$REPO" && cd "$REPO"
    "${lang}_repo"
    policy
    judge
    assert_decision "judge=approver"
  done
}

@test "a claude-plugin repo with no policy file: the Approver can judge" {
  plugin_repo
  [ ! -e .claude/approver-policy.md ]
  judge
  assert_decision "judge=approver"
}

@test "run from a subdirectory: the policy and the approval: line are found at the repo root" {
  python_repo
  policy
  printf 'approval: human\n' > .maintenance.yml
  mkdir sub && cd sub
  judge
  assert_decision $'judge=approver\nnotice=this answer ignores the approval: line in .maintenance.yml'
}

@test "the installation is looked up without minting a token" {
  plugin_repo
  judge
  assert_decision "judge=approver"
  grep -q '/repos/timo-jakob/widget/installation' "$STUB_DIR/curl.log"
  run grep -c 'access_tokens' "$STUB_DIR/curl.log"
  [ "$output" = "0" ]
}

@test "a git hook's GIT_DIR does not point the answer at another repo" {
  git init -q "$BATS_TEST_TMPDIR/other"
  python_repo
  policy
  GIT_DIR="$BATS_TEST_TMPDIR/other/.git" GIT_WORK_TREE="$BATS_TEST_TMPDIR/other" judge
  assert_decision "judge=approver"
}

# --- decisions: a human is needed, silently -----------------------------------

@test "no-approve-skill: a repo type without one, even with a policy, and nothing is probed" {
  javascript_repo
  policy
  judge
  assert_decision $'judge=human\nreason=no-approve-skill'
  assert_nothing_probed
}

@test "no-approve-skill: a repo of no supported type" {
  judge
  assert_decision $'judge=human\nreason=no-approve-skill'
}

@test "no-policy: python, java, swift and go without their policy file, and nothing is probed" {
  local lang
  for lang in python java swift go; do
    rm -rf "$REPO" && git init -q "$REPO" && cd "$REPO"
    "${lang}_repo"
    judge
    assert_decision $'judge=human\nreason=no-policy'
  done
  assert_nothing_probed
}

@test "repo-type-ambiguous: two languages and no primary; a declared primary settles it" {
  python_repo
  go_repo
  policy
  judge
  assert_decision $'judge=human\nreason=repo-type-ambiguous'
  printf 'primary: python\n' > .maintenance.yml
  judge
  assert_decision "judge=approver"
}

@test "app-not-registered: the owner has no Approver App, and GitHub is not asked" {
  in_org_repo "acme-corp"   # writer-only organisation
  java_repo
  policy
  judge
  assert_decision $'judge=human\nreason=app-not-registered'
  [ ! -e "$STUB_DIR/curl.log" ]
}

@test "app-not-installed: registered, but not installed on the repo" {
  export CURL_NO_INSTALL=1
  plugin_repo
  judge
  assert_decision $'judge=human\nreason=app-not-installed'
}

# --- broken setups: a human is needed, with the diagnostic --------------------

@test "repo-unreadable: run outside a git repository, git's diagnostic relayed" {
  mkdir "$BATS_TEST_TMPDIR/plain" && cd "$BATS_TEST_TMPDIR/plain"
  GIT_CEILING_DIRECTORIES="$BATS_TEST_TMPDIR" judge
  assert_broken repo-unreadable
  contains "$stderr" "not a git repository"
}

@test "repo-unreadable: the type detection fails, or answers no readable type" {
  judge_with_stub_probes 'print -u2 "detect-stack failed"; exit 1' 'exit 0' 'exit 0'
  judge
  assert_broken repo-unreadable
  [ "$stderr" = "detect-stack failed" ]
  local document
  for document in 'not json' '{}'; do
    judge_with_stub_probes "print '$document'" 'exit 0' 'exit 0'
    judge
    assert_broken repo-unreadable
  done
}

@test "app-key-missing: the registered App lost its key, the fix line relayed" {
  rm "$KC_DIR/claude-plugins.timo-jakob.claude-approver"
  plugin_repo
  judge
  assert_broken app-key-missing
  contains "$stderr" "Keychain key is missing"
  contains "$stderr" "fix: "
  contains "$stderr" "install-claude-apps.zsh --verify --fix"
}

@test "app-registry-unusable: an unreadable registry, and an owner that cannot be resolved" {
  plugin_repo
  write_schema1_registry
  judge
  assert_broken app-registry-unusable
  contains "$stderr" "register-claude-apps.zsh --list"
  write_registry
  export GH_REPO_FAIL=1
  judge
  assert_broken app-registry-unusable
  contains "$stderr" "Cannot resolve the repository owner"
}

@test "app-lookup-failed: an unreachable GitHub or a rejected key is never app-not-installed" {
  plugin_repo
  CURL_OFFLINE=1 judge
  assert_broken app-lookup-failed
  contains "$stderr" "Could not reach GitHub"
  CURL_INSTALL_REJECTED=1 judge
  assert_broken app-lookup-failed
  contains "$stderr" "GitHub rejected the claude-approver installation lookup"
}

@test "app-lookup-failed: a missing prerequisite of the lookup (exit 1) too" {
  judge_with_stub_probes 'print "{\"repo_type\":\"claude-plugin\"}"' 'exit 0' \
    'print -u2 "jq not on PATH."; exit 1'
  judge
  assert_broken app-lookup-failed
  [ "$stderr" = "jq not on PATH." ]
}

# --- what decides nothing -----------------------------------------------------

@test "CLAUDE_PLUGIN_APPROVER=1 changes no answer" {
  plugin_repo
  CLAUDE_PLUGIN_APPROVER=1 judge
  assert_decision "judge=approver"
  rm -rf .claude-plugin
  python_repo
  CLAUDE_PLUGIN_APPROVER=1 judge
  assert_decision $'judge=human\nreason=no-policy'
}

@test "an approval: line of either value leaves every kind of answer unchanged and adds the notice" {
  local value notice='notice=this answer ignores the approval: line in .maintenance.yml'
  plugin_repo
  for value in human approver; do
    printf 'primary: claude-plugin\napproval: %s   # who approves\n' "$value" > .maintenance.yml
    judge
    assert_decision $'judge=approver\n'"$notice"
    CURL_NO_INSTALL=1 judge
    assert_decision $'judge=human\nreason=app-not-installed\n'"$notice"
    CURL_OFFLINE=1 judge
    [ "$status" -eq 1 ]
    [ "$output" = $'judge=human\nreason=app-lookup-failed\n'"$notice" ]
  done
}

@test "a comment or a nested key that names approval is not an approval: line" {
  plugin_repo
  printf '# approval: human\ntools:\n  approval: none\n' > .maintenance.yml
  judge
  assert_decision "judge=approver"
}

@test "an argument is a usage error with no answer" {
  plugin_repo
  run --separate-stderr zsh "$JUDGE" --repo elsewhere
  [ "$status" -eq 2 ]
  [ -z "$output" ]
  contains "$stderr" "usage: approver-can-judge.zsh"
}

# --- the two lists and the documents ------------------------------------------

@test "the approve-skill and policy lists match the plugins' own trees" {
  local shipped with_policy
  shipped=$(cd "$REPO_ROOT" && git ls-files 'development-*/skills/approve/SKILL.md' |
    sed 's|^development-||; s|/.*||' | LC_ALL=C sort | paste -sd' ' -)
  with_policy=$(cd "$REPO_ROOT" && git ls-files 'development-*/skills/approve/approver-policy-overlay.md.tmpl' |
    sed 's|^development-||; s|/.*||' | LC_ALL=C sort | paste -sd' ' -)
  [ -n "$shipped" ]
  [ -n "$with_policy" ]
  grep -qxF "approve_skill_types=($shipped)" "$JUDGE"
  grep -qxF "policy_in_skill_types=($with_policy)" "$JUDGE"
}

@test "ARCHITECTURE.md states the rule under Primary / auxiliary model and names the helper" {
  local section
  section=$(awk '/^### /{ on = ($0 == "### Primary / auxiliary model") } on' "$REPO_ROOT/ARCHITECTURE.md" |
    tr '\n' ' ')
  contains "$section" 'The Approver can judge a repo'"'"'s PRs when its repo type ships an approve skill, the repo has its Approver policy, and the Approver App is registered for the repo'"'"'s owner and installed on the repo.'
  contains "$section" 'Otherwise every PR needs a human'
  contains "$section" '`development/scripts/approval/approver-can-judge.zsh` is the one place a flow asks'
  contains "$section" 'A repo has its Approver policy when its `.claude/approver-policy.md` exists, except where the repo type'"'"'s approve skill ships the policy itself (claude-plugin today), where it counts as present.'
  contains "$section" 'No other flow asks the helper yet'
}
