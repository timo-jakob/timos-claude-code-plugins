#!/usr/bin/env bats
#
# always-human/check.zsh (#3668): does this PR touch a change that always needs a
# human? clear is exit 0, cannot-judge exit 1, a usage error exit 2, a hit exit 3.
# Each test builds a repo with a base and a head commit and judges the PR between
# them; a repo type's additions live outside that repo, as an installed plugin's do.

bats_require_minimum_version 1.5.0
load assertions

REPO_ROOT="$BATS_TEST_DIRNAME/.."

setup() {
  unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE
  export HOME="$BATS_TEST_TMPDIR/home" GIT_CONFIG_NOSYSTEM=1
  mkdir -p "$HOME"
  git config --global user.name t
  git config --global user.email t@example.com
  CHECK="$REPO_ROOT/development/scripts/approval/always-human/check.zsh"
  REPO="$BATS_TEST_TMPDIR/repo"
  ADD="$BATS_TEST_TMPDIR/installed/development-x/always-human"
  ADDITIONS=() RISK=none AUTHOR=app/claude-maintenance BODY=""
  mkdir -p "$ADD"
  git init -q -b main "$REPO"
  cd "$REPO"
  put README.md "hello"
}

# put <path> <content…>: write a file of the repo, one line per argument.
put() {
  local file="$1"
  shift
  mkdir -p "$(dirname "$file")"
  printf '%s\n' "$@" > "$file"
}
base() { git add -A && git commit -q --allow-empty -m base && BASE=$(git rev-parse HEAD); }
head_commit() { git add -A && git commit -q --allow-empty -m head && HEAD_OID=$(git rev-parse HEAD); }

pr_json() {
  jq -n --arg a "$AUTHOR" --arg b "$BODY" --arg base "$BASE" --arg head "$HEAD_OID" \
    '{author: {login: $a}, body: $b, baseRefOid: $base, headRefOid: $head}' > "$BATS_TEST_TMPDIR/pr.json"
}
check() { run --separate-stderr zsh "$CHECK" --pr "$BATS_TEST_TMPDIR/pr.json" --story-risk "$RISK" "${ADDITIONS[@]}"; }
# judge: commit the working tree as the PR's head and check it.
judge() { head_commit && pr_json && check; }

result() { jq -r .result <<<"$output"; }
# hits: one "source entry path" line per hit, in the document's order.
hits() { jq -r '.hits[] | "\(.source) \(.entry) \(.path)"' <<<"$output"; }

assert_clear() {
  [ "$status" -eq 0 ] || return 1
  [ "$(jq -c 'del(.head)' <<<"$output")" = '{"schema":"always-human-check/v1","result":"clear","hits":[],"reasons":[]}' ]
}
# assert_hits <line…>: a hit, with exactly these hits.
assert_hits() {
  [ "$status" -eq 3 ] || return 1
  [ "$(result)" = hit ] || return 1
  [ "$(hits)" = "$(printf '%s\n' "$@")" ] || return 1
  [ "$(jq -c .reasons <<<"$output")" = "[]" ]
}
# assert_cannot_judge <reason fragment>
assert_cannot_judge() {
  [ "$status" -eq 1 ] || return 1
  [ "$(result)" = cannot-judge ] || return 1
  contains "$(jq -r '.reasons[]' <<<"$output")" "$1"
}

# additions <json>: the installed plugin's additions, used by every later check.
additions() {
  printf '%s\n' "$1" > "$ADD/additions.json"
  ADDITIONS=(--additions "$ADD/additions.json")
}
# matcher <zsh line…>: additions that ship this matcher and declare no entry.
matcher() {
  printf '%s\n' "$@" > "$ADD/matcher.zsh"
  additions '{"schema":"always-human-additions/v1","matcher":true,"entries":[]}'
}
# answering <json> [<zsh line…>]: a matcher that prints this and then runs the lines.
answering() {
  printf '%s\n' "$1" > "$BATS_TEST_TMPDIR/answer"
  matcher "cat '$BATS_TEST_TMPDIR/answer'" "${@:2}"
}

# --- a clear PR, and the shared path entries -------------------------------------

@test "an ordinary change is clear, and the document names the judged head" {
  base
  put src/app.py "print(1)"
  judge
  assert_clear
  [ "$(jq -r .head <<<"$output")" = "$HEAD_OID" ]
}

@test "a workflow change hits the workflow entry" {
  base
  put .github/workflows/ci.yml "on: push"
  judge
  assert_hits "shared workflow .github/workflows/ci.yml"
}

@test "a symlink standing in for a protected directory hits by the directory's own path" {
  base
  mkdir -p .github development-x
  ln -s ../elsewhere .github/workflows
  ln -s ../elsewhere development-x/always-human
  judge
  assert_hits "shared workflow .github/workflows" "shared approval-machinery development-x/always-human"
}

@test "a submodule is judged by its path, and the matcher is handed no content for it" {
  answering '{"answer":"clear"}' "cat > '$BATS_TEST_TMPDIR/input.json'"
  git init -q vendor/lib
  git -C vendor/lib commit -q --allow-empty -m one
  put .gitmodules '[submodule "lib"]' "path = vendor/lib" "url = ./vendor/lib" "ignore = all"
  base
  git -C vendor/lib commit -q --allow-empty -m two
  # `ignore = all` keeps `git add` from staging the new commit.
  git update-index --cacheinfo "160000,$(git -C vendor/lib rev-parse HEAD),vendor/lib"
  judge
  assert_clear
  [ "$(jq -c '.changes[] | .base, .head' "$BATS_TEST_TMPDIR/input.json" | sort -u)" = '{"mode":"160000","file":null}' ]
  git init -q x/skills/approve/lib
  git -C x/skills/approve/lib commit -q --allow-empty -m one
  BASE="$HEAD_OID"
  judge
  assert_hits "shared approval-machinery x/skills/approve/lib"
}

@test "every file of the approval and identity machinery hits, in any letter case" {
  local p
  base
  for p in .claude/Approver-policy.md x/skills/approve/SKILL.md skills/approve/a.txt \
    a/resolve-approval.zsh claude-apps-owner.zsh b/install-claude-apps.zsh \
    b/register-claude-apps.zsh b/mint-maintenance-token.zsh; do
    put "$p" "x"
    judge
    assert_hits "shared approval-machinery $p"
    git reset -q --hard "$BASE"
  done
}

@test "paths that only look like the machinery are clear" {
  base
  put docs/approval.md "x"
  put skills/approves/a.txt "x"
  put a/my-resolve-approval.zsh "x"
  put a/resolve-approval.zsh.md "x"
  put src/CODEOWNERS "x"
  put .github/workflows.md "x"
  judge
  assert_clear
}

@test "a workflow named after the approver hits both entries" {
  base
  put .github/workflows/approver.yml "on: push"
  judge
  assert_hits "shared workflow .github/workflows/approver.yml" \
    "shared approval-machinery .github/workflows/approver.yml"
}

@test "a file renamed out of the machinery hits by its old path" {
  put lib/approver.zsh one two three four
  base
  git mv lib/approver.zsh lib/other.zsh
  judge
  assert_hits "shared approval-machinery lib/approver.zsh"
}

@test "a CODEOWNERS file added, changed, renamed or removed hits, at each place GitHub reads it" {
  local p
  for p in CODEOWNERS .github/CODEOWNERS docs/CODEOWNERS; do
    git rm -q -r --cached . 2>/dev/null || true
    rm -rf README.md .github docs CODEOWNERS
    put README.md "hello"
    base
    put "$p" "* @one" "a @one" "b @one"
    judge
    assert_hits "shared approval-machinery $p"
    BASE="$HEAD_OID"
    put "$p" "* @two" "a @one" "b @one"
    judge
    assert_hits "shared approval-machinery $p"
    BASE="$HEAD_OID"
    git mv "$p" owners.txt
    judge
    assert_hits "shared approval-machinery $p"
    git reset -q --hard "$BASE"
    git rm -q "$p"
    judge
    assert_hits "shared approval-machinery $p"
  done
}

@test "the script, the shared list, an additions file and a matcher are machinery themselves" {
  local p
  [ -f "$REPO_ROOT/development/scripts/approval/always-human/list.json" ]
  base
  for p in development/scripts/approval/always-human/check.zsh \
    development/scripts/approval/always-human/list.json \
    development-x/always-human/additions.json development-x/always-human/matcher.zsh; do
    put "$p" "x"
    judge
    assert_hits "shared approval-machinery $p"
    git reset -q --hard "$BASE"
  done
}

@test "the result form's script is machinery too" {
  [ -f "$REPO_ROOT/development/scripts/approval/approver-result.zsh" ]
  base
  put development/scripts/approval/approver-result.zsh "x"
  judge
  assert_hits "shared approval-machinery development/scripts/approval/approver-result.zsh"
}

@test "only the PR's own diff counts, not what main changed since" {
  base
  git checkout -q -b pr
  put src/app.py "x"
  head_commit
  git checkout -q main
  put .github/workflows/ci.yml "on: push"
  base
  pr_json
  check
  assert_clear
}

# --- the review dossier ----------------------------------------------------------

@test "a dossier that reports open blockers hits, in whichever block it stands" {
  base
  put src/app.py "x"
  BODY=$'text\n<!-- review-dossier: {"dimensions":{"bugs":{"open":0}}} -->\n<!-- review-dossier: {"dimensions":{"bugs":{"open":0},"tests":{"open":2}}} -->'
  judge
  assert_hits "shared open-blockers null"
  BODY=$'<!-- review-dossier: {"dimensions":{"tests":{"open":2}}} -->\n<!-- review-dossier: {"dimensions":{"bugs":{"open":0}}} -->'
  judge
  assert_hits "shared open-blockers null"
}

@test "a dossier with no open blocker, and one with no open count, are clear" {
  base
  put src/app.py "x"
  BODY='<!-- review-dossier: {"dimensions":{"bugs":{"open":0},"tests":{"blocking":3}}} -->'
  judge
  assert_clear
}

@test "an unreadable dossier is cannot-judge, and the hits found are still named" {
  local payload
  base
  put .github/workflows/ci.yml "on: push"
  for payload in '{"dimensions":' '' '[]' '{"dimensions":{"bugs":{"open":"2"}}}' '{"dimensions":{"bugs":{"open":-1}}}'; do
    BODY="<!-- review-dossier: $payload -->"
    judge
    assert_cannot_judge "the review dossier in the PR body is not readable"
    [ "$(hits)" = "shared workflow .github/workflows/ci.yml" ]
  done
  BODY='<!-- review-dossier: {"dimensions":{}}'
  judge
  assert_cannot_judge "the review dossier in the PR body is not readable"
}

# --- the action-update exception -------------------------------------------------

SHA_A=1111111111111111111111111111111111111111
SHA_B=2222222222222222222222222222222222222222

# raise <from> <to>: judge a PR that changes only this `uses:` line of a workflow.
raise() {
  RAISES=$((${RAISES:-0} + 1))
  git checkout -q --orphan "raise-$RAISES"
  put .github/workflows/ci.yml "jobs:" "  a:" "    steps:" "      - uses: $1" "      - run: make"
  base
  put .github/workflows/ci.yml "jobs:" "  a:" "    steps:" "      - uses: $2" "      - run: make"
  judge
}

@test "an update bot's patch or minor raise of an action is clear" {
  for AUTHOR in "dependabot[bot]" "app/dependabot" "renovate[bot]" "app/renovate"; do
    raise actions/checkout@v4.1.0 actions/checkout@v4.2.0
    assert_clear
    raise actions/checkout@v4.1.0 actions/checkout@v4.1.10
    assert_clear
  done
  raise actions/checkout@4.1 actions/checkout@4.2
  assert_clear
  raise "'github/codeql-action/init@v3.1.0' # keep" "'github/codeql-action/init@v3.2.0' # keep"
  assert_clear
  raise "actions/checkout@$SHA_A # v4.9.0" "actions/checkout@$SHA_B # v4.10.0"
  assert_clear
}

@test "an update bot's major raise hits the workflow entry" {
  AUTHOR="dependabot[bot]"
  raise actions/checkout@v4.1.0 actions/checkout@v5.0.0
  assert_hits "shared workflow .github/workflows/ci.yml"
  raise actions/checkout@v4 actions/checkout@v5
  assert_hits "shared workflow .github/workflows/ci.yml"
  raise "actions/checkout@$SHA_A # v4.1.0" "actions/checkout@$SHA_B # v5.0.0"
  assert_hits "shared workflow .github/workflows/ci.yml"
}

@test "a raise whose size cannot be told hits the workflow entry" {
  AUTHOR="renovate[bot]"
  while IFS='|' read -r from to; do
    raise "$from" "$to"
    assert_hits "shared workflow .github/workflows/ci.yml" || { echo "not a hit: $from -> $to" && return 1; }
  done <<CASES
a/b@$SHA_A|a/b@$SHA_B
a/b@$SHA_A # v4|a/b@$SHA_B # v4
a/b@$SHA_A # v4.1.0|a/b@$SHA_A # v4.2.0
a/b@v4.1.0|a/b@$SHA_B # v4.2.0
a/b@v4|a/b@v4.2.0
a/b@v4.1|a/b@v4.1.1
a/b@v4.2.0|a/b@v4.1.0
a/b@v4.1.0|a/b@v4.2.0-beta.1
a/b@v4.1.0|a/b@4.2.0
a/b@main|a/b@v4.2.0
a/b@v4.1.0|a/c@v4.2.0
a/b@v4.1.0 # x|a/b@v4.2.0 # y
a/b/.github/workflows/w.yml@v4.1.0|a/b/.github/workflows/w.yml@v4.2.0
docker://a/b:4.1.0|docker://a/b:4.2.0
CASES
  [ "$RAISES" -eq 14 ]
  raise a/b/.github/workflows/w.yaml@v4.1.0 a/b/.github/workflows/w.yaml@v4.2.0
  assert_hits "shared workflow .github/workflows/ci.yml"
}

@test "the same raise by any other author, or one GitHub does not report, hits" {
  for AUTHOR in dependabot renovate renovate-bot timo "app/claude-maintenance" "Dependabot[bot]"; do
    raise actions/checkout@v4.1.0 actions/checkout@v4.2.0
    assert_hits "shared workflow .github/workflows/ci.yml"
  done
  # The head commit and the PR title name the bot, GitHub's author field does not.
  git commit -q --amend --author 'dependabot[bot] <support@github.com>' -m 'Bump actions/checkout'
  HEAD_OID=$(git rev-parse HEAD)
  pr_json
  jq '.title = "Bump actions/checkout" | .headRefName = "dependabot/x" | del(.author)' \
    "$BATS_TEST_TMPDIR/pr.json" > "$BATS_TEST_TMPDIR/pr2.json"
  mv "$BATS_TEST_TMPDIR/pr2.json" "$BATS_TEST_TMPDIR/pr.json"
  check
  assert_hits "shared workflow .github/workflows/ci.yml"
}

@test "any other workflow change beside the raise hits" {
  AUTHOR="dependabot[bot]"
  put .github/workflows/ci.yml "- uses: a/b@v4.1.0" "- run: make"
  put .github/workflows/other.yml "on: push"
  base
  put .github/workflows/ci.yml "- uses: a/b@v4.2.0" "- run: make all"
  judge
  assert_hits "shared workflow .github/workflows/ci.yml"
  put .github/workflows/ci.yml "- uses: a/b@v4.2.0" "- run: make" "- run: more"
  judge
  assert_hits "shared workflow .github/workflows/ci.yml"
  put .github/workflows/ci.yml "- uses: a/b@v4.2.0" "- run: make"
  put .github/workflows/other.yml "on: pull_request"
  judge
  assert_hits "shared workflow .github/workflows/other.yml"
  git reset -q --hard "$BASE"
  put .github/workflows/ci.yml "  uses: a/b@v4.2.0" "- run: make"
  judge
  assert_hits "shared workflow .github/workflows/ci.yml"
}

@test "a raise that also changes the file's mode, name or an invalid byte hits" {
  AUTHOR="dependabot[bot]"
  put .github/workflows/ci.yml "- uses: a/b@v4.1.0" "- run: make" "- run: more"
  base
  put .github/workflows/ci.yml "- uses: a/b@v4.2.0" "- run: make" "- run: more"
  chmod +x .github/workflows/ci.yml
  judge
  assert_hits "shared workflow .github/workflows/ci.yml"
  chmod -x .github/workflows/ci.yml
  git mv .github/workflows/ci.yml .github/workflows/cd.yml
  judge
  [ "$status" -eq 3 ]
  git reset -q --hard "$BASE"
  printf -- '- uses: a/b@v4.1.0\n- run: \xff\n' > .github/workflows/ci.yml
  base
  printf -- '- uses: a/b@v4.2.0\n- run: \xfe\n' > .github/workflows/ci.yml
  judge
  assert_hits "shared workflow .github/workflows/ci.yml"
}

@test "the exception frees only the workflow entry" {
  AUTHOR="dependabot[bot]"
  put .github/workflows/approver.yml "- uses: a/b@v4.1.0"
  base
  put .github/workflows/approver.yml "- uses: a/b@v4.2.0"
  judge
  assert_hits "shared approval-machinery .github/workflows/approver.yml"
}

# --- .maintenance.yml ------------------------------------------------------------

MAINTENANCE_HIT="shared approval-machinery .maintenance.yml"

@test "a different approval value hits" {
  put .maintenance.yml "primary: go" "approval: human"
  base
  put .maintenance.yml "primary: go" "approval: approver"
  judge
  assert_hits "$MAINTENANCE_HIT"
  put .maintenance.yml "primary: go" "approval: human" "approval: approver"
  judge
  assert_hits "$MAINTENANCE_HIT"
  mkdir sub
  cd sub
  check
  assert_hits "$MAINTENANCE_HIT"
}

@test "a different approval value behind an anchor and a merge key hits" {
  put .maintenance.yml "d: &d {approval: human}" "<<: *d"
  base
  put .maintenance.yml "d: &d {approval: approver}" "<<: *d"
  judge
  assert_hits "$MAINTENANCE_HIT"
}

@test "an approval key or a .maintenance.yml on only one side hits" {
  put .maintenance.yml "primary: go" "approval: human"
  base
  put .maintenance.yml "primary: go"
  judge
  assert_hits "$MAINTENANCE_HIT"
  git rm -q -f .maintenance.yml
  judge
  assert_hits "$MAINTENANCE_HIT"
  BASE="$HEAD_OID"
  put .maintenance.yml "primary: go"
  judge
  assert_hits "$MAINTENANCE_HIT"
}

@test "any other change to .maintenance.yml is clear" {
  put .maintenance.yml "primary: go" "approval: human"
  base
  put .maintenance.yml "# approval: approver" "primary: python" '"approval": "human" # who approves' "gate: {approval: x}"
  judge
  assert_clear
}

@test "a .maintenance.yml without the key on both sides is clear" {
  put .maintenance.yml "primary: go"
  base
  put .maintenance.yml "primary: python"
  judge
  assert_clear
}

@test "a .maintenance.yml that cannot be read on a side hits, changed or not" {
  put .maintenance.yml "approval: human"
  base
  put .maintenance.yml "approval: [human"
  judge
  assert_hits "$MAINTENANCE_HIT"
  BASE="$HEAD_OID"
  put src/app.py "x"
  judge
  assert_hits "$MAINTENANCE_HIT"
  BASE="$HEAD_OID"
  put .maintenance.yml "approval: human"
  judge
  assert_hits "$MAINTENANCE_HIT"
  BASE="$HEAD_OID"
  put .maintenance.yml "- approval"
  judge
  assert_hits "$MAINTENANCE_HIT"
  rm .maintenance.yml
  put real.yml "approval: human"
  ln -s real.yml .maintenance.yml
  judge
  assert_hits "$MAINTENANCE_HIT"
}

@test "without yq a .maintenance.yml cannot be judged, and a repo without one can" {
  local bin="$BATS_TEST_TMPDIR/bin" tool
  mkdir -p "$bin"
  for tool in zsh git jq mktemp mkdir rm cat; do ln -s "$(command -v "$tool")" "$bin/$tool"; done
  base
  put src/app.py "x"
  head_commit
  pr_json
  PATH="$bin" check
  assert_clear
  put .maintenance.yml "primary: go"
  head_commit
  pr_json
  PATH="$bin" check
  assert_cannot_judge "yq is missing"
}

# --- input the script cannot judge -------------------------------------------------

@test "a PR that changes no file is cannot-judge" {
  base
  judge
  assert_cannot_judge "the PR changes no file"
}

@test "an unreadable PR document is cannot-judge" {
  local doc
  base
  put src/app.py "x"
  head_commit
  for doc in '' 'no json' '{}' '{"body":null,"baseRefOid":"'"$BASE"'","headRefOid":"'"$HEAD_OID"'"}' \
    '{"body":"","baseRefOid":"main","headRefOid":"'"$HEAD_OID"'"}'; do
    printf '%s' "$doc" > "$BATS_TEST_TMPDIR/pr.json"
    check
    assert_cannot_judge "the PR document is not readable JSON"
  done
  rm "$BATS_TEST_TMPDIR/pr.json"
  check
  assert_cannot_judge "the PR document is not readable JSON"
}

@test "a head that was not fetched is cannot-judge" {
  base
  HEAD_OID="$SHA_A"
  pr_json
  check
  assert_cannot_judge "the PR's base and head are not both in this repo"
}

@test "a changed file whose content is not in the repo is cannot-judge" {
  local blob
  put src/app.py "one"
  base
  put src/app.py "two"
  head_commit
  pr_json
  blob=$(git rev-parse "$HEAD_OID:src/app.py")
  rm -f ".git/objects/${blob:0:2}/${blob:2}"
  check
  assert_cannot_judge "a changed file's content cannot be read"
}

@test "git variables a hook exports, and a replaced head commit, change nothing" {
  base
  put .github/workflows/ci.yml "on: push"
  head_commit
  pr_json
  git init -q "$BATS_TEST_TMPDIR/elsewhere"
  GIT_DIR="$BATS_TEST_TMPDIR/elsewhere/.git" GIT_WORK_TREE="$BATS_TEST_TMPDIR/elsewhere" check
  assert_hits "shared workflow .github/workflows/ci.yml"
  git checkout -q -b harmless "$BASE"
  put src/app.py "x"
  git add -A
  git commit -q -m harmless
  git replace "$HEAD_OID" "$(git rev-parse HEAD)"
  check
  assert_hits "shared workflow .github/workflows/ci.yml"
}

@test "an unreadable shared list is cannot-judge" {
  mkdir -p "$BATS_TEST_TMPDIR/copy/always-human"
  cp "$CHECK" "$BATS_TEST_TMPDIR/copy/always-human/"
  CHECK="$BATS_TEST_TMPDIR/copy/always-human/check.zsh"
  base
  put src/app.py "x"
  judge
  assert_cannot_judge "the shared list is not readable"
  printf '{"schema":"always-human-list/v1","entries":[{"id":"x","paths":["("]}]}' > "${CHECK%/*}/list.json"
  check
  assert_cannot_judge "the shared list is not readable"
}

@test "a malformed call is a usage error with no document" {
  base
  put src/app.py "x"
  head_commit
  pr_json
  local pr="$BATS_TEST_TMPDIR/pr.json" args
  for args in "" "--pr $pr" "--story-risk none" "--pr $pr --story-risk unknown" "--pr $pr --story-risk" \
    "--pr $pr --story-risk none --other x"; do
    # shellcheck disable=SC2086 # each word is one argument
    run --separate-stderr zsh "$CHECK" $args
    [ "$status" -eq 2 ]
    [ -z "$output" ]
    contains "$stderr" "usage: check.zsh"
  done
  run --separate-stderr zsh "$CHECK" --pr "$pr" --story-risk none --additions ""
  [ "$status" -eq 2 ]
}

# --- a repo type's declared entries ----------------------------------------------

DECLARED='{"schema":"always-human-additions/v1","matcher":false,"entries":[
  {"id":"gate","paths":["^scripts/gate/"]},
  {"id":"rbac","content":[{"path":"\\.ya?ml$","pattern":"^kind: (Cluster)?Role$"}]},
  {"id":"elevated-story","story_risk":["elevated"]}]}'

@test "a declared path hits, a rename's old path included" {
  additions "$DECLARED"
  put scripts/gate/one.sh a b c d
  base
  put scripts/gate/two.sh "x"
  judge
  assert_hits "additions gate scripts/gate/two.sh"
  git reset -q --hard "$BASE"
  git mv scripts/gate/one.sh scripts/one.sh
  judge
  assert_hits "additions gate scripts/gate/one.sh"
  git reset -q --hard "$BASE"
  git rm -q -r scripts
  put Scripts/Gate/x.sh "x"
  judge
  assert_hits "additions gate Scripts/Gate/x.sh" "additions gate scripts/gate/one.sh"
}

@test "declared content hits in the base or the head, once per file" {
  additions "$DECLARED"
  put a.yml "kind: Role" "name: x"
  put b.yml "kind: Service"
  base
  put a.yml "kind: Role" "name: y"
  judge
  assert_hits "additions rbac a.yml"
  git rm -q -f a.yml
  put b.yml "kind: Service" "x: 1"
  judge
  assert_hits "additions rbac a.yml"
  git reset -q --hard "$BASE"
  put b.yml "kind: ClusterRole"
  put notes.txt "kind: Role"
  judge
  assert_hits "additions rbac b.yml"
  git reset -q --hard "$BASE"
  put 'a "b" \c é.yml' "kind: Role"
  judge
  assert_hits 'additions rbac a "b" \c é.yml'
  git reset -q --hard "$BASE"
  git mv a.yml a.txt
  judge
  assert_hits "additions rbac a.yml"
  git reset -q --hard "$BASE"
  printf 'kind: Role\r\n' > c.yml
  judge
  assert_hits "additions rbac c.yml"
  git reset -q --hard "$BASE"
  put role.YML "kind: Role"
  judge
  assert_hits "additions rbac role.YML"
}

@test "a declared story risk hits for that risk only" {
  additions "$DECLARED"
  base
  put src/app.py "x"
  RISK=elevated
  judge
  assert_hits "additions elevated-story null"
  for RISK in low normal none; do
    check
    assert_clear
  done
}

@test "additions leave the shared hits as they are" {
  additions "$DECLARED"
  base
  put .github/workflows/ci.yml "kind: Role"
  put CODEOWNERS "* @x"
  judge
  assert_hits "shared workflow .github/workflows/ci.yml" "shared approval-machinery CODEOWNERS" \
    "additions rbac .github/workflows/ci.yml"
}

@test "additions that are missing or malformed are cannot-judge, with the shared hits named" {
  local entries
  base
  put .github/workflows/ci.yml "on: push"
  ADDITIONS=(--additions "$ADD/additions.json")
  judge
  assert_cannot_judge "the additions are not readable"
  [ "$(hits)" = "shared workflow .github/workflows/ci.yml" ]
  for entries in '[]' '{}' '[{"id":"x"}]' '[{"id":"X y","paths":["a"]}]' '[{"id":"x","path":["a"]}]' \
    '[{"id":"x","paths":[]}]' '[{"id":"x","paths":["("]}]' '[{"id":"x","paths":"a"}]' \
    '[{"id":"x","story_risk":["none"]}]' '[{"id":"x","content":[{"pattern":"a"}]}]' \
    '[{"id":"x","content":[{"path":"a","pattern":"("}]}]' '[{"paths":["a"]}]'; do
    additions '{"schema":"always-human-additions/v1","matcher":false,"entries":'"$entries"'}'
    check
    assert_cannot_judge "the additions are not readable" || { echo "accepted: $entries" && return 1; }
  done
  additions '{"schema":"always-human-additions/v1","entries":[{"id":"x","paths":["a"]}]}'
  check
  assert_cannot_judge "the additions are not readable"
  additions '{"schema":"v2","matcher":false,"entries":[{"id":"x","paths":["a"]}]}'
  check
  assert_cannot_judge "the additions are not readable"
}

@test "additions under any other name are cannot-judge, since a change to them would not hit" {
  additions "$DECLARED"
  cp "$ADD/additions.json" "$BATS_TEST_TMPDIR/installed/additions.json"
  ADDITIONS=(--additions "$BATS_TEST_TMPDIR/installed/additions.json")
  base
  put src/app.py "x"
  judge
  assert_cannot_judge "not an always-human/additions.json"
}

# --- a repo type's matcher -------------------------------------------------------

@test "a matcher that compares base and head hits and is named" {
  printf '{"answer":"hits","hits":[{"entry":"removal","path":"main.tf"}]}' > "$BATS_TEST_TMPDIR/removal"
  printf '{"answer":"clear"}' > "$BATS_TEST_TMPDIR/clear"
  matcher 'input=$(cat)' 'b=$(jq -r ".changes[0].base.file" <<<"$input")' 'h=$(jq -r ".changes[0].head.file" <<<"$input")' \
    "if grep -q '^resource' \$b && ! grep -q '^resource' \$h; then cat '$BATS_TEST_TMPDIR/removal'" \
    "else cat '$BATS_TEST_TMPDIR/clear'; fi"
  put main.tf "resource x" "y"
  base
  put main.tf "resource x" "z"
  judge
  assert_clear
  put main.tf "y"
  judge
  assert_hits "matcher removal main.tf"
}

@test "a matcher that answers clear leaves every shared hit and declared hit" {
  answering '{"answer":"clear"}'
  additions "${DECLARED/\"matcher\":false/\"matcher\":true}"
  base
  put .github/workflows/ci.yml "on: push"
  put scripts/gate/a.sh "x"
  judge
  assert_hits "shared workflow .github/workflows/ci.yml" "additions gate scripts/gate/a.sh"
}

@test "a matcher that cannot judge says why, and the shared hits are still named" {
  answering '{"answer":"cannot-judge","reason":"main.tf is not HCL"}'
  base
  put CODEOWNERS "* @x"
  judge
  assert_cannot_judge "the matcher cannot judge: main.tf is not HCL"
  [ "$(hits)" = "shared approval-machinery CODEOWNERS" ]
}

@test "a matcher that fails is cannot-judge, whatever it printed" {
  answering '{"answer":"clear"}' 'print -u2 broken' 'exit 3'
  base
  put src/app.py "x"
  judge
  assert_cannot_judge "the matcher failed"
  contains "$stderr" "broken"
}

@test "any other answer of a matcher is cannot-judge" {
  local answer
  base
  put src/app.py "x"
  head_commit
  pr_json
  for answer in '' 'clear' '{}' '{"answer":"ok"}' '{"answer":"hits"}' '{"answer":"hits","hits":[]}' \
    '{"answer":"hits","hits":[{"path":"a"}]}' '{"answer":"hits","hits":[{"entry":" "}]}' \
    '{"answer":"clear","hits":[]}' '{"answer":"cannot-judge"}' '{"answer":"clear"}{"answer":"clear"}' \
    '{"answer":"cannot-judge","reason":""}' '{"answer":"cannot-judge","reason":" "}'; do
    answering "$answer"
    check
    assert_cannot_judge "the matcher's answer is not readable" || { echo "accepted: $answer" && return 1; }
  done
}

@test "a declared matcher that is missing, and a shipped one not declared, are cannot-judge" {
  base
  put src/app.py "x"
  additions '{"schema":"always-human-additions/v1","matcher":true,"entries":[]}'
  judge
  assert_cannot_judge "the matcher the additions declare is missing"
  printf 'exit 0\n' > "$ADD/matcher.zsh"
  additions "$DECLARED"
  check
  assert_cannot_judge "a matcher they do not declare"
}

@test "the matcher is handed the paths, both contents, the story's risk and the author fact" {
  answering '{"answer":"clear"}' "cat > '$BATS_TEST_TMPDIR/input.json'" \
    "jq -r '.changes[] | .base, .head | objects | .file' '$BATS_TEST_TMPDIR/input.json' |" \
    "  while IFS= read -r f; do cat \"\$f\"; done > '$BATS_TEST_TMPDIR/contents'"
  put changed.txt "before"
  put gone.txt "gone"
  put old.txt one two three four
  base
  put added.txt "added"
  put changed.txt "after"
  rm gone.txt
  git mv old.txt renamed.txt
  RISK=normal AUTHOR="renovate[bot]"
  judge
  assert_clear
  [ "$(jq -c '[.schema, .story_risk, .update_bot]' "$BATS_TEST_TMPDIR/input.json")" = \
    '["always-human-matcher-input/v1","normal",true]' ]
  [ "$(jq -r '.changes[] | "\(.status) \(.path) \(.old_path) \(.base.mode) \(.head.mode)"' "$BATS_TEST_TMPDIR/input.json")" = \
    "$(printf '%s\n' "A added.txt null null 100644" "M changed.txt null 100644 100644" \
      "D gone.txt null 100644 null" "R renamed.txt old.txt 100644 100644")" ]
  [ "$(cat "$BATS_TEST_TMPDIR/contents")" = \
    "$(printf '%s\n' added before after gone one two three four one two three four)" ]
  AUTHOR=timo
  judge
  [ "$(jq .update_bot "$BATS_TEST_TMPDIR/input.json")" = false ]
}

@test "the installed plugin's matcher runs when the PR's checkout carries a different one" {
  answering '{"answer":"hits","hits":[{"entry":"installed"}]}'
  base
  put development-x/always-human/matcher.zsh "touch '$BATS_TEST_TMPDIR/pr-matcher-ran'"
  put development-x/always-human/additions.json '{"schema":"always-human-additions/v1","matcher":true,"entries":[]}'
  judge
  [ "$status" -eq 3 ]
  contains "$(hits)" "matcher installed null"
  [ ! -e "$BATS_TEST_TMPDIR/pr-matcher-ran" ]
}

@test "additions or a matcher in a checkout of the judged repo are refused and never run" {
  local tree="$BATS_TEST_TMPDIR/other"
  base
  put development-x/always-human/matcher.zsh "touch '$BATS_TEST_TMPDIR/pr-matcher-ran'"
  put development-x/always-human/additions.json '{"schema":"always-human-additions/v1","matcher":true,"entries":[]}'
  ADDITIONS=(--additions development-x/always-human/additions.json)
  judge
  assert_cannot_judge "the additions are in a checkout of the judged repo"
  git worktree add -q "$tree" HEAD
  ADDITIONS=(--additions "$tree/development-x/always-human/additions.json")
  check
  assert_cannot_judge "the additions are in a checkout of the judged repo"
  matcher ""
  ln -sf "$REPO/development-x/always-human/matcher.zsh" "$ADD/matcher.zsh"
  check
  assert_cannot_judge "the matcher is in a checkout of the judged repo"
  [ ! -e "$BATS_TEST_TMPDIR/pr-matcher-ran" ]
}

# --- the rule's text ---------------------------------------------------------------

# section: ARCHITECTURE.md's section, on one line.
section() {
  sed -n '/^### Changes that always need a human$/,/^## /p' "$REPO_ROOT/ARCHITECTURE.md" | tr '\n' ' ' | tr -s ' '
}

@test "ARCHITECTURE.md states the machinery entry's paths" {
  contains "$(section)" 'The approval and identity machinery entry is hit by a changed path, the old path of a renamed file included, that contains `approver` in any letter case, that lies under a `skills/approve/` directory, or that is named `resolve-approval.zsh`, `claude-apps-owner.zsh`, `install-claude-apps.zsh`, `register-claude-apps.zsh` or `mint-maintenance-token.zsh`. It is also hit by a change to the script that checks the list, to the shared list, or to a repo type'"'"'s additions, a matcher it ships included.'
}

@test "ARCHITECTURE.md states the approval value and CODEOWNERS" {
  contains "$(section)" 'In a generated repo the approval and identity machinery entry is also hit when the `approval` value in `.maintenance.yml` differs between the base and the head, or when the file cannot be read on either side. Any other change to `.maintenance.yml` is not a shared hit; a repo type can add it. A change to a `CODEOWNERS` file at the root, under `.github/` or under `docs/` hits the entry in every repo type, because the file names who counts as a code owner.'
}

@test "ARCHITECTURE.md states how a repo type adds entries" {
  contains "$(section)" 'A repo type adds entries from its own plugin. An entry is declared as a changed path, the content of a changed file or the readiness risk of the PR'"'"'s story; whatever these cannot express is decided by one matcher the repo type ships, which the shared script runs from the installed plugin and never from the PR'"'"'s checkout. The script hands the matcher the changed paths with the old paths of renames, the base and head content of each changed file, the story'"'"'s readiness risk, and whether the PR'"'"'s author is Dependabot or Renovate, which the script alone decides. The matcher answers with the entries it hits, with clear, or with cannot judge; a matcher that fails or answers anything else is cannot judge, never clear. A matcher only adds hits and cannot remove or weaken a shared hit. A matcher is approval machinery: a change to it hits the list.'
}
