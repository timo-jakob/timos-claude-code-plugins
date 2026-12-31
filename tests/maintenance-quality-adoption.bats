#!/usr/bin/env bats
#
# #3837 — the `quality_adoption` maintenance finding: quality-adoption.zsh
# detects a repo with acceptance tests and no seal manifest, and files one
# adoption issue whose body is the adoption steps. `gh` is a PATH stub that
# keeps a fixture issue list, so the open-issue guard is exercised with no
# network. The last tests pin the SKILL.md wiring and the ARCHITECTURE.md
# statement of the source.

bats_require_minimum_version 1.5.0
load assertions

TITLE='[maintenance] adopt quality: seal the acceptance tests'

setup() {
  unset GIT_DIR GIT_WORK_TREE GIT_COMMON_DIR GIT_INDEX_FILE GITHUB_ACTIONS
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  QA="$REPO_ROOT/development/skills/maintenance/scripts/quality-adoption.zsh"
  SKILL="$REPO_ROOT/development/skills/maintenance/SKILL.md"
  ARCH="$REPO_ROOT/ARCHITECTURE.md"

  FIX="$BATS_TEST_TMPDIR/repo"
  mkdir -p "$FIX"
  git -C "$FIX" init -q

  STUB="$BATS_TEST_TMPDIR/bin"
  mkdir -p "$STUB"
  GH_LOG="$BATS_TEST_TMPDIR/gh-calls"
  BODY_LOG="$BATS_TEST_TMPDIR/body"
  : > "$GH_LOG"
  # GH_ISSUES: the fixture's issues, a JSON array of {number,title,state};
  # `issue list` prints those whose state matches --state. GH_LIST_FAIL=1 makes
  # `issue list` fail; GH_LABEL_EXISTS=1 makes `label create` report the label.
  cat > "$STUB/gh" <<EOF
#!/usr/bin/env bash
echo "\$*" >> "$GH_LOG"
case "\$1 \$2" in
  "label create")
    if [ "\${GH_LABEL_EXISTS:-}" = "1" ]; then echo "label \"maintenance\" already exists" >&2; exit 1; fi
    exit 0 ;;
  "issue list")
    [ "\${GH_LIST_FAIL:-}" = "1" ] && { echo "HTTP 502" >&2; exit 1; }
    state=all
    while [ \$# -gt 0 ]; do [ "\$1" = "--state" ] && state="\$2"; shift; done
    printf '%s' "\${GH_ISSUES:-[]}" | jq -c --arg s "\$state" '[.[] | select(\$s == "all" or .state == (\$s | ascii_upcase)) | {number, title}]'
    exit 0 ;;
  "issue create")
    while [ \$# -gt 0 ]; do [ "\$1" = "--body-file" ] && cat "\$2" > "$BODY_LOG"; shift; done
    echo "https://github.com/example-org/example-repo/issues/41"; exit 0 ;;
  *) exit 0 ;;
esac
EOF
  chmod +x "$STUB/gh"
}

qa() { run env PATH="$STUB:$PATH" zsh "$QA" "$@"; }
gh_calls() { cat "$GH_LOG"; }

# --- detection --------------------------------------------------------------

@test "detect: a file under tests/acceptance/ and no SEALED.json is exactly one quality_adoption finding" {
  mkdir -p "$FIX/tests/acceptance/cli"
  printf 'echo ok\n' > "$FIX/tests/acceptance/cli/export-orders.bats"
  printf 'helper\n' > "$FIX/tests/acceptance/cli/helper.bash"
  git -C "$FIX" add tests
  qa detect --repo "$FIX" --default-branch main
  [ "$status" -eq 0 ]
  [ "$(printf '%s' "$output" | jq 'length')" -eq 1 ]
  [ "$(printf '%s' "$output" | jq -r '.[0].tool')" = "quality_adoption" ]
  [ "$(printf '%s' "$output" | jq -r '.[0].unsealed_files')" -eq 2 ]
  [ "$(printf '%s' "$output" | jq -r '.[0].issue_title')" = "$TITLE" ]
}

@test "detect: an untracked file git does not ignore counts" {
  mkdir -p "$FIX/tests/acceptance"
  printf 'x\n' > "$FIX/tests/acceptance/new.bats"
  qa detect --repo "$FIX"
  [ "$status" -eq 0 ]
  [ "$(printf '%s' "$output" | jq 'length')" -eq 1 ]
}

@test "detect: a repo with tests/acceptance/SEALED.json gets no finding" {
  mkdir -p "$FIX/tests/acceptance"
  printf 'x\n' > "$FIX/tests/acceptance/a.bats"
  printf '{"schema":"acceptance-seal/v1","files":{}}\n' > "$FIX/tests/acceptance/SEALED.json"
  qa detect --repo "$FIX"
  [ "$status" -eq 0 ]
  [ "$output" = "[]" ]
}

@test "detect: a checkout with no manifest whose origin/HEAD has it gets no finding" {
  mkdir -p "$FIX/tests/acceptance"
  printf 'x\n' > "$FIX/tests/acceptance/a.bats"
  printf '{"schema":"acceptance-seal/v1","files":{}}\n' > "$FIX/tests/acceptance/SEALED.json"
  git -C "$FIX" add tests
  git -C "$FIX" -c user.name=t -c user.email=t@example.invalid -c commit.gpgsign=false \
    commit -q --no-verify -m adopted
  git -C "$FIX" update-ref refs/remotes/origin/HEAD HEAD
  git -C "$FIX" rm -q -f tests/acceptance/SEALED.json
  [ ! -e "$FIX/tests/acceptance/SEALED.json" ]
  qa detect --repo "$FIX" --default-branch main
  [ "$status" -eq 0 ]
  [ "$output" = "[]" ]
}

@test "detect: with no origin/HEAD, a manifest on origin/<--default-branch> means no finding" {
  mkdir -p "$FIX/tests/acceptance"
  printf 'x\n' > "$FIX/tests/acceptance/a.bats"
  printf '{"schema":"acceptance-seal/v1","files":{}}\n' > "$FIX/tests/acceptance/SEALED.json"
  git -C "$FIX" add tests
  git -C "$FIX" -c user.name=t -c user.email=t@example.invalid -c commit.gpgsign=false \
    commit -q --no-verify -m adopted
  git -C "$FIX" update-ref refs/remotes/origin/main HEAD
  git -C "$FIX" rm -q -f tests/acceptance/SEALED.json
  run git -C "$FIX" rev-parse -q --verify refs/remotes/origin/HEAD
  [ "$status" -ne 0 ]
  qa detect --repo "$FIX" --default-branch main
  [ "$status" -eq 0 ]
  [ "$output" = "[]" ]
}

@test "detect: a repo with no tests/acceptance/ directory gets no finding" {
  mkdir -p "$FIX/tests"
  printf 'x\n' > "$FIX/tests/unit.bats"
  qa detect --repo "$FIX"
  [ "$status" -eq 0 ]
  [ "$output" = "[]" ]
}

@test "detect: an empty tests/acceptance/ directory is no tree" {
  mkdir -p "$FIX/tests/acceptance/cli"
  qa detect --repo "$FIX"
  [ "$status" -eq 0 ]
  [ "$output" = "[]" ]
}

@test "detect: a file git ignores is not counted" {
  mkdir -p "$FIX/tests/acceptance/.cache"
  printf 'tests/acceptance/.cache/\n' > "$FIX/.gitignore"
  printf 'x\n' > "$FIX/tests/acceptance/.cache/run.db"
  qa detect --repo "$FIX"
  [ "$status" -eq 0 ]
  [ "$output" = "[]" ]
}

@test "detect: a --repo that is no git work tree is a runtime error with empty stdout" {
  mkdir -p "$BATS_TEST_TMPDIR/plain"
  qa detect --repo "$BATS_TEST_TMPDIR/plain"
  [ "$status" -eq 3 ]
  contains "$output" "not a git work tree"
  run --separate-stderr env PATH="$STUB:$PATH" zsh "$QA" detect --repo "$BATS_TEST_TMPDIR/plain"
  [ "$status" -eq 3 ]
  [ -z "$output" ]
}

@test "usage: no subcommand, an unknown subcommand, a missing --repo and an unknown flag exit 2" {
  qa
  [ "$status" -eq 2 ]
  qa sweep --repo "$FIX"
  [ "$status" -eq 2 ]
  qa detect
  [ "$status" -eq 2 ]
  qa file --repo
  [ "$status" -eq 2 ]
  qa detect --repo "$FIX" --bogus
  [ "$status" -eq 2 ]
  qa body --repo "$FIX"
  [ "$status" -eq 2 ]
}

# --- filing -----------------------------------------------------------------

unsealed_fixture() {
  mkdir -p "$FIX/tests/acceptance/rest"
  printf 'curl -s localhost\n' > "$FIX/tests/acceptance/rest/orders.bats"
  git -C "$FIX" add tests
}

@test "file: with no open issue of that title, one issue is created with the exact title and the maintenance label" {
  unsealed_fixture
  qa file --repo "$FIX" --default-branch main
  [ "$status" -eq 0 ]
  [ "$output" = "created: https://github.com/example-org/example-repo/issues/41" ]
  calls="$(gh_calls)"
  contains "$calls" "issue list --state open"
  contains "$calls" "issue create --title $TITLE --label maintenance --body-file"
  [ "$(grep -c '^issue create' "$GH_LOG")" -eq 1 ]
  [ -s "$BODY_LOG" ]
}

@test "file: with an open issue of that title, gh issue create is never called" {
  unsealed_fixture
  GH_ISSUES="[{\"number\":12,\"title\":\"$TITLE\",\"state\":\"OPEN\"}]" qa file --repo "$FIX"
  [ "$status" -eq 0 ]
  [ "$output" = "skipped: #12 is open" ]
  lacks "$(gh_calls)" "issue create"
}

@test "file: a closed issue of that title does not stop a new one" {
  unsealed_fixture
  GH_ISSUES="[{\"number\":9,\"title\":\"$TITLE\",\"state\":\"CLOSED\"}]" qa file --repo "$FIX"
  [ "$status" -eq 0 ]
  [ "$output" = "created: https://github.com/example-org/example-repo/issues/41" ]
  [ "$(grep -c '^issue create' "$GH_LOG")" -eq 1 ]
}

@test "file: an open issue whose title only resembles it does not stop a new one" {
  unsealed_fixture
  GH_ISSUES="[{\"number\":5,\"title\":\"$TITLE (old)\",\"state\":\"OPEN\"}]" qa file --repo "$FIX"
  [ "$status" -eq 0 ]
  contains "$output" "created: "
}

@test "file: an open-issue list that cannot be read files nothing and exits 3" {
  unsealed_fixture
  GH_LIST_FAIL=1 qa file --repo "$FIX"
  [ "$status" -eq 3 ]
  contains "$output" "cannot read the open issues: nothing filed"
  lacks "$(gh_calls)" "issue create"
}

@test "file: a maintenance label that already exists still files the issue" {
  unsealed_fixture
  GH_LABEL_EXISTS=1 qa file --repo "$FIX"
  [ "$status" -eq 0 ]
  contains "$output" "created: "
}

@test "file: a repo with no finding calls no gh and says none" {
  mkdir -p "$FIX/tests"
  qa file --repo "$FIX"
  [ "$status" -eq 0 ]
  [ "$output" = "none: no quality_adoption finding" ]
  [ ! -s "$GH_LOG" ]
}

@test "file: the script writes nothing under tests/acceptance/ of the fixture repo" {
  unsealed_fixture
  printf 'untracked\n' > "$FIX/tests/acceptance/rest/extra.bats"
  before="$(cd "$FIX/tests/acceptance" && find . -print | LC_ALL=C sort && cat rest/orders.bats rest/extra.bats)"
  qa file --repo "$FIX"
  [ "$status" -eq 0 ]
  qa detect --repo "$FIX"
  [ "$status" -eq 0 ]
  after="$(cd "$FIX/tests/acceptance" && find . -print | LC_ALL=C sort && cat rest/orders.bats rest/extra.bats)"
  [ "$before" = "$after" ]
  [ ! -e "$FIX/tests/acceptance/SEALED.json" ]
}

# --- the issue body ---------------------------------------------------------

@test "body: the four adoption steps come in order, the sealing step before the required-check step" {
  qa body
  [ "$status" -eq 0 ]
  [ "$status" -eq 0 ]
  body="$output"
  s1="$(printf '%s\n' "$body" | grep -n '^### 1\. Add the manifest, the check script and the workflow$' | cut -d: -f1)"
  s2="$(printf '%s\n' "$body" | grep -n '^### 2\. Add the Approver policy line$' | cut -d: -f1)"
  s3="$(printf '%s\n' "$body" | grep -n '^### 3\. A human seals every existing file under `tests/acceptance/`$' | cut -d: -f1)"
  s4="$(printf '%s\n' "$body" | grep -n '^### 4\. Make `acceptance-seal` a required check$' | cut -d: -f1)"
  [ -n "$s1" ]
  [ -n "$s2" ]
  [ -n "$s3" ]
  [ -n "$s4" ]
  [ "$s1" -lt "$s2" ]
  [ "$s2" -lt "$s3" ]
  [ "$s3" -lt "$s4" ]
}

@test "body: step 1 adds the empty manifest, names each bootstrap template and excludes tests/acceptance/ from the formatters" {
  qa body
  [ "$status" -eq 0 ]
  contains "$output" '{"schema": "acceptance-seal/v1", "files": {}}'
  contains "$output" '`development/skills/bootstrap/templates/common/scripts/check-acceptance-seal.zsh`'
  contains "$output" '`development/skills/bootstrap/templates/common/.github/workflows/acceptance-seal.yml.tmpl`'
  contains "$output" 'Exclude `tests/acceptance/` from every formatter and linter'
}

@test "body: every bootstrap template the steps name exists in this repo" {
  qa body
  [ "$status" -eq 0 ]
  paths="$(printf '%s\n' "$output" | grep -o '`development/skills/bootstrap/templates/[^`]*`' | tr -d '`' | LC_ALL=C sort -u)"
  [ "$(printf '%s\n' "$paths" | grep -c .)" -ge 5 ]
  missing=0
  while IFS= read -r p; do
    if [ ! -f "$REPO_ROOT/$p" ]; then echo "missing template: $p" >&2; missing=$((missing + 1)); fi
  done <<< "$paths"
  [ "$missing" -eq 0 ]
}

@test "body: step 2 adds the Approver policy's Sealed acceptance tests section where the repo has a policy" {
  qa body
  [ "$status" -eq 0 ]
  contains "$output" 'Where this repository has an Approver policy (`.claude/approver-policy.md`), add the *Sealed acceptance tests* section'
  grep -q '^## Sealed acceptance tests' "$REPO_ROOT/development/skills/bootstrap/templates/common/approver-policy-core.md.tmpl"
}

@test "body: step 3 is a human's, seals with --story this issue, and no automated run seals or reseals" {
  qa body
  [ "$status" -eq 0 ]
  contains "$output" "This step is a human's. No automated run seals or reseals a test"
  contains "$output" "zsh scripts/check-acceptance-seal.zsh seal --repo . --story <this issue's number>"
  contains "$output" "From then on the existing tests are sealed like any other test"
  contains "$output" 'The `git ls-files` pipeline removes from the copy every file git ignores'
  contains "$output" 'The manifest'"'"'s `story` field then shows which entries came from this adoption.'
  contains "$output" "(cd tests/acceptance && git ls-files --others --ignored --exclude-standard -z) \\
  | (cd <scratch>/adopt && xargs -0 rm -f)
zsh scripts/check-acceptance-seal.zsh seal"
  contains "$output" 'Steps 1 to 3 land in one pull request: a human takes step 3 on that pull request'"'"'s branch before it merges.'
}

@test "body: step 4 waits for acceptance-seal: intact on the default branch" {
  qa body
  [ "$status" -eq 0 ]
  contains "$output" 'Only when `zsh scripts/check-acceptance-seal.zsh check --repo .` reports `acceptance-seal: intact` on the default branch, make `acceptance-seal` a required status check'
}

@test "file: the created issue's body is the body subcommand's output" {
  unsealed_fixture
  qa file --repo "$FIX"
  [ "$status" -eq 0 ]
  qa body
  [ "$status" -eq 0 ]
  [ "$(cat "$BODY_LOG")" = "$output" ]
}

# --- SKILL.md wiring --------------------------------------------------------

@test "SKILL.md: Phase 3 runs the detection once per run, detect-only, never writing the manifest" {
  skill="$(cat "$SKILL")"
  contains "$skill" '### Project-level findings — quality adoption (#3837)'
  contains "$skill" 'quality_adoption=$("<skill-base-dir>/scripts/quality-adoption.zsh" detect --repo "$(pwd)" \
  --default-branch "<default_branch from detect-stack>")'
  contains "$skill" 'run the quality-adoption detector
**once** per run'
  contains "$skill" 'it enters no
`findings_by_tool`, no dispatch payload and no PR'
  contains "$skill" 'Maintenance never writes the manifest and never runs `seal`'
  [ "$(grep -c 'quality-adoption.zsh" detect' "$SKILL")" -eq 1 ]
}

@test "SKILL.md: Phase 9's summary shows the finding" {
  skill="$(cat "$SKILL")"
  contains "$skill" '<If $quality_adoption array is non-empty:>'
  contains "$skill" '🔏 Quality adoption (acceptance tests with no seal manifest):'
  contains "$skill" 'On a non-zero exit,
relay its stderr line in the summary'"'"'s notes and store `[]`.'
}

@test "SKILL.md: Phase 10c files only on an unscoped run that files issues" {
  skill="$(cat "$SKILL")"
  contains "$skill" '### 10c — the quality adoption issue (#3837)'
  contains "$skill" 'Run this only on an **unscoped** run: a run scoped with `--tool` or
`--concern` reports the `quality_adoption` finding in Phase 9 and files
nothing'
  contains "$skill" 'a `--dry-run` and a `--no-issues` run never reach it'
  contains "$skill" '"<skill-base-dir>/scripts/quality-adoption.zsh" file --repo "<repo-path>" \
  --default-branch "<default_branch from detect-stack>"'
  [ "$(grep -c 'quality-adoption.zsh" file' "$SKILL")" -eq 1 ]
  contains "$skill" '`closed` / `skipped` / `no-op`), 10c'"'"'s line **and** a one-line-per-PR-follow-up summary'
}

# --- ARCHITECTURE.md --------------------------------------------------------

@test "ARCHITECTURE.md states the quality_adoption source: when it fires, one issue never a PR, the step order, sealing at adoption" {
  arch="$(cat "$ARCH")"
  contains "$arch" '### The `quality_adoption` maintenance source (#3837)'
  contains "$arch" 'The `quality_adoption` finding fires for a repo that has at
  least one file under `tests/acceptance/` and no `tests/acceptance/SEALED.json`.'
  contains "$arch" 'It files one issue, titled
  `[maintenance] adopt quality: seal the acceptance tests` and labelled
  `maintenance`, and never a PR.'
  contains "$arch" '(1) add
  the manifest with `"files": {}`, the check script and the workflow'
  contains "$arch" '(4) only when
  `check` reports `acceptance-seal: intact` on the default branch, make
  `acceptance-seal` a required check.'
  contains "$arch" 'The manifest is looked for in the checkout the run maintains
  and on `origin/HEAD`, the default branch as the clone last fetched it'
  contains "$arch" 'Where the clone has no `origin/HEAD`, `origin/<default>` is read instead'
  contains "$arch" 'Steps 1 to 3 land in one pull request, and a human takes step 3
  on its branch before it merges'
  contains "$arch" '**Existing tests are sealed at adoption, attributed to the adoption issue.**'
  contains "$arch" 'Step 3
  is a human'"'"'s: no automated run seals or reseals.'
}
