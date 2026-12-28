#!/usr/bin/env bats
#
# #3945: the Java approver's Step 5 cheap local checks run against the PR head,
# never against the invoking cwd. In a CI invocation the cwd is the PR head; in a
# local one the agent's own two code blocks derive the head SHA in the same call,
# fetch `refs/pull/<N>/head` without touching the cwd checkout, run the Gradle
# checks in a self-removing scratch worktree at that SHA, and note and skip any
# tooling failure, which the refusal patterns then except. The behavioural cases
# extract both blocks from the agent file and run them against a fixture origin
# whose PR head the cwd clone has never fetched (a bot's PR), so a change to the
# shipped commands is what these tests exercise. Prose is matched as flattened
# paragraphs, so re-wrapping a paragraph never reds a needle.

bats_require_minimum_version 1.5.0

load assertions

setup() {
  unset GIT_DIR GIT_WORK_TREE GIT_COMMON_DIR GIT_INDEX_FILE
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  AGENT="$REPO_ROOT/development-java/agents/java-approver.md"
  DOCS="$REPO_ROOT/development-java/docs/java-approver.md"
  export LC_ALL=C
  [ -s "$AGENT" ]
  [ -s "$DOCS" ]
  T="$(cd "$BATS_TEST_TMPDIR" && pwd -P)"
  export GIT_CONFIG_NOSYSTEM=1
  export GIT_CONFIG_GLOBAL="$T/gitconfig"
  printf '[user]\n\tname = Fixture\n\temail = fixture@example.com\n[commit]\n\tgpgsign = false\n[init]\n\tdefaultBranch = main\n' > "$GIT_CONFIG_GLOBAL"
}

# The body of Step 5 in the agent file, up to the next `##`/`###` heading.
_step5_raw() {
  awk '
    $0 == "### Step 5 — Cheap local checks" { on = 1; next }
    on && /^##/ { exit }
    on { print }
  ' "$AGENT"
}

_step5() { _step5_raw | tr '\n' ' ' | tr -s ' '; }

# The <n>th ```bash block of Step 5. The reader drains its input (a done flag,
# never an early exit), so the pipe from _step5_raw cannot race (#1797).
_block() {
  _step5_raw | awk -v n="$1" '
    done { next }
    /^```bash$/ { c++; if (c == n) { on = 1; next } }
    on && /^```$/ { on = 0; done = 1; next }
    on { print }
  '
}

# The agent's refusal-pattern bullet about a failed tool, flattened.
_refusal() {
  awk '
    /^## Refusal patterns/ { on = 1; next }
    on && /^## / { exit }
    on && /^- Do not approve a PR you have not actually evaluated/ { b = 1 }
    on && b && /^- / && !/^- Do not approve a PR you have not/ { exit }
    on && b { print }
  ' "$AGENT" | tr '\n' ' ' | tr -s ' '
}

# The docs companion's step-list item 5, flattened.
_docs_item5() {
  awk '
    /^5\. \*\*Cheap local checks/ { on = 1 }
    on && /^6\. / { exit }
    on { print }
  ' "$DOCS" | tr '\n' ' ' | tr -s ' '
}

# Build the fixture: an origin holding main and two PR heads that exist only as
# refs/pull/<N>/head (7 with a logging ./gradlew, 9 with none), and a cwd clone
# of main that has fetched neither. Writes the run script from the agent blocks.
_fixture() {
  mkdir -p "$T/out" "$T/seed"
  git init -q --bare "$T/origin.git"
  git -C "$T/seed" init -q
  git -C "$T/seed" remote add origin "$T/origin.git"
  printf 'base\n' > "$T/seed/README"
  git -C "$T/seed" add README
  git -C "$T/seed" commit -q -m base
  git -C "$T/seed" push -q origin HEAD:refs/heads/main
  mkdir -p "$T/seed/src"
  printf 'class A {}\n' > "$T/seed/src/A.java"
  git -C "$T/seed" add src/A.java
  git -C "$T/seed" commit -q -m 'pr 9: no gradle wrapper'
  git -C "$T/seed" push -q origin HEAD:refs/pull/9/head
  PR9_SHA="$(git -C "$T/seed" rev-parse HEAD)"
  printf '#!/bin/sh\nprintf "%%s %%s %%s\\n" "$(pwd -P)" "$(git rev-parse HEAD)" "$*" >> "$APPROVER_TEST_LOG"\necho "ran $*"\n' > "$T/seed/gradlew"
  chmod 755 "$T/seed/gradlew"
  git -C "$T/seed" add gradlew
  git -C "$T/seed" commit -q -m 'pr 7: with a gradle wrapper'
  git -C "$T/seed" push -q origin HEAD:refs/pull/7/head
  PR7_SHA="$(git -C "$T/seed" rev-parse HEAD)"
  # --no-local: a plain local clone copies every object, the PR heads' included
  git clone -q --no-local "$T/origin.git" "$T/cwd"
  CWD_SHA="$(git -C "$T/cwd" rev-parse HEAD)"
  printf 'src/A.java\n' > "$T/out/pr.files"
  export APPROVER_TEST_LOG="$T/gradle.log"
  # a mktemp that records each directory it makes, so a test can prove it is gone
  mkdir -p "$T/wrap"
  printf '#!/bin/sh\nd=$(%s "$@") || exit $?\nprintf "%%s\\n" "$d" >> %s\nprintf "%%s\\n" "$d"\n' "$(command -v mktemp)" "$T/mktemp.log" > "$T/wrap/mktemp"
  chmod 755 "$T/wrap/mktemp"
  { _block 1; printf '\n'; _block 2; } | sed "s#/tmp/#$T/out/#g" > "$T/run.sh"
  [ -s "$T/run.sh" ]
}

_pr_json() { printf '{"headRefOid":"%s"}\n' "$1" > "$T/out/pr.json"; }

# Run the local path in the cwd clone, as the agent would: one bash call.
_run_local() {
  local sh
  sh="$(command -v bash)"
  run env PR_NUMBER="$1" PATH="$T/wrap:${2:-$PATH}" "$sh" -c 'cd "$1" && "$3" "$2"' _ "$T/cwd" "$T/run.sh" "$sh"
}

# The cwd clone is exactly as it was: same HEAD, clean tree, one branch, one
# worktree, and no scratch directory the run made is left behind.
_cwd_untouched() {
  [ "$(git -C "$T/cwd" rev-parse HEAD)" = "$CWD_SHA" ]
  [ -z "$(git -C "$T/cwd" status --porcelain)" ]
  [ "$(git -C "$T/cwd" for-each-ref --format='%(refname)' refs/heads)" = "refs/heads/main" ]
  [ "$(git -C "$T/cwd" worktree list --porcelain | grep -c '^worktree ')" -eq 1 ]
  # --no-write-fetch-head: the fetch leaves no FETCH_HEAD in the cwd clone
  [ ! -e "$T/cwd/.git/FETCH_HEAD" ]
  if [ -e "$T/mktemp.log" ]; then
    while IFS= read -r d; do
      [ ! -e "$d" ] || { echo "scratch dir left behind: $d" >&2; return 1; }
    done < "$T/mktemp.log"
  fi
}

# The number of scratch directories the run made.
_scratch_made() {
  if [ -e "$T/mktemp.log" ]; then wc -l < "$T/mktemp.log" | tr -d ' '; else echo 0; fi
}

@test "#3945 Step 5 no longer assumes the PR HEAD is already checked out" {
  s="$(_step5)"
  lacks "$s" "The PR HEAD is already checked out"
  contains "$s" "**They run against the PR head, never against your invoking cwd.**"
}

@test "#3945 Step 5 names the CI path and the local path apart" {
  s="$(_step5)"
  contains "$s" '**CI invocation** — the cwd is the PR head. Run block A in the cwd, then call `cheap_checks`.'
  contains "$s" "**Local invocation** — the cwd is the orchestrator's shared session worktree, a different branch"
  contains "$s" "Never run the checks in the cwd."
}

@test "#3945 Step 5 derives the head SHA in the same call, never from Step 4" {
  contains "$(_step5)" "shell variables do not survive across calls, so block B derives the head SHA itself and never relies on a \`head_sha\` set in Step 4."
  contains "$(_block 2)" "head_sha=\$(jq -r '.headRefOid // empty' /tmp/pr.json"
  contains "$(_step5)" "Give the call the longest timeout the Bash tool allows, because Gradle starts cold in a new worktree."
}

@test "#3945 the local path checks a PR head the cwd clone never fetched, in a scratch worktree at that SHA" {
  _fixture
  _pr_json "$PR7_SHA"
  run ! git -C "$T/cwd" cat-file -e "$PR7_SHA^{commit}"
  # a stale head_sha left over from Step 4 is ignored
  export head_sha="$CWD_SHA"
  # a skip marker left over from an earlier run is cleared
  printf 'stale\n' > "$T/out/approver-cheap-skipped.txt"
  _run_local 7
  [ "$status" -eq 0 ]
  [ ! -e "$T/out/approver-cheap-skipped.txt" ]
  [ "$(wc -l < "$APPROVER_TEST_LOG" | tr -d ' ')" -eq 3 ]
  run ! grep -v " $PR7_SHA " "$APPROVER_TEST_LOG"
  contains "$(cat "$APPROVER_TEST_LOG")" " spotlessCheck --quiet"
  contains "$(cat "$APPROVER_TEST_LOG")" " compileTestJava -q"
  contains "$(cat "$APPROVER_TEST_LOG")" " test --dry-run"
  # each check's output lands outside the scratch worktree, where it survives
  contains "$(cat "$T/out/approver-spotless.txt")" "ran spotlessCheck"
  contains "$(cat "$T/out/approver-compile.txt")" "ran compileTestJava"
  contains "$(cat "$T/out/approver-compile.txt")" "ran test --dry-run"
  # every check ran in one scratch worktree, never the cwd nor .claude/worktrees/,
  # and that worktree is gone once the call ends
  run ! grep -F "$T/cwd" "$APPROVER_TEST_LOG"
  run ! grep -F "/.claude/worktrees/" "$APPROVER_TEST_LOG"
  [ "$(cut -d' ' -f1 "$APPROVER_TEST_LOG" | sort -u | wc -l | tr -d ' ')" -eq 1 ]
  scratch_wt="$(head -1 "$APPROVER_TEST_LOG" | cut -d' ' -f1)"
  ends_with "$scratch_wt" "/pr"
  [ ! -e "$scratch_wt" ]
  [ ! -e "$(dirname "$scratch_wt")" ]
  [ "$(_scratch_made)" -eq 1 ]
  _cwd_untouched
}

@test "#3945 the local path stops with an error when PR_NUMBER is not set in the call" {
  contains "$(_step5)" "When \`PR_NUMBER\` is a prompt value, start the call with \`PR_NUMBER=<n>\`: block B stops with an error without it."
  _fixture
  _pr_json "$PR7_SHA"
  _run_local ""
  [ "$status" -ne 0 ]
  contains "$output" "start this call with PR_NUMBER=<n>"
  [ ! -e "$T/out/approver-cheap-skipped.txt" ]
  [ ! -e "$APPROVER_TEST_LOG" ]
  [ "$(_scratch_made)" -eq 0 ]
  _cwd_untouched
}

@test "#3945 an underived head SHA never reaches git worktree add and is noted and skipped" {
  _fixture
  _pr_json ""
  _run_local 7
  [ "$status" -eq 0 ]
  [ "$(cat "$T/out/approver-cheap-skipped.txt")" = "the PR head SHA could not be derived" ]
  [ ! -e "$APPROVER_TEST_LOG" ]
  [ "$(_scratch_made)" -eq 0 ]
  _cwd_untouched
}

@test "#3945 a PR head that cannot be fetched is noted and skipped" {
  _fixture
  _pr_json "$PR7_SHA"
  _run_local 8
  [ "$status" -eq 0 ]
  [ "$(cat "$T/out/approver-cheap-skipped.txt")" = "the PR head could not be fetched" ]
  [ ! -e "$APPROVER_TEST_LOG" ]
  [ "$(_scratch_made)" -eq 0 ]
  _cwd_untouched
}

@test "#3945 a scratch worktree that cannot be created is noted and skipped, leaving nothing behind" {
  _fixture
  _pr_json "$PR7_SHA"
  mkdir -p "$T/bin"
  printf '#!/bin/sh\nif [ "$1" = worktree ] && [ "$2" = add ]; then exit 1; fi\nexec %s "$@"\n' "$(command -v git)" > "$T/bin/git"
  chmod 755 "$T/bin/git"
  _run_local 7 "$T/bin:$PATH"
  [ "$status" -eq 0 ]
  [ "$(cat "$T/out/approver-cheap-skipped.txt")" = "the scratch worktree could not be created" ]
  [ ! -e "$APPROVER_TEST_LOG" ]
  [ "$(_scratch_made)" -eq 1 ]
  _cwd_untouched
}

@test "#3945 a PR head with no gradle wrapper and no gradle on PATH is noted and skipped" {
  _fixture
  _pr_json "$PR9_SHA"
  mkdir -p "$T/bin"
  for tool in git jq grep mktemp rm tee tail sh cat dirname; do
    ln -s "$(command -v "$tool")" "$T/bin/$tool"
  done
  _run_local 9 "$T/bin"
  [ "$status" -eq 0 ]
  [ "$(cat "$T/out/approver-cheap-skipped.txt")" = "no ./gradlew and no gradle on PATH" ]
  [ "$(_scratch_made)" -eq 1 ]
  _cwd_untouched
}

@test "#3945 a PR head with no gradle wrapper runs the checks with gradle on PATH" {
  _fixture
  _pr_json "$PR9_SHA"
  mkdir -p "$T/bin"
  cp "$T/seed/gradlew" "$T/bin/gradle"
  _run_local 9 "$T/bin:$PATH"
  [ "$status" -eq 0 ]
  [ ! -e "$T/out/approver-cheap-skipped.txt" ]
  [ "$(wc -l < "$APPROVER_TEST_LOG" | tr -d ' ')" -eq 3 ]
  run ! grep -v " $PR9_SHA " "$APPROVER_TEST_LOG"
  contains "$(cat "$APPROVER_TEST_LOG")" " spotlessCheck --quiet"
  contains "$(cat "$APPROVER_TEST_LOG")" " compileTestJava -q"
  contains "$(cat "$APPROVER_TEST_LOG")" " test --dry-run"
  [ "$(_scratch_made)" -eq 1 ]
  _cwd_untouched
}

@test "#3945 Spotless runs only when the PR changes Java files" {
  _fixture
  _pr_json "$PR7_SHA"
  printf 'README\n' > "$T/out/pr.files"
  _run_local 7
  [ "$status" -eq 0 ]
  [ ! -e "$T/out/approver-cheap-skipped.txt" ]
  [ "$(wc -l < "$APPROVER_TEST_LOG" | tr -d ' ')" -eq 2 ]
  lacks "$(cat "$APPROVER_TEST_LOG")" "spotlessCheck"
  [ ! -e "$T/out/approver-spotless.txt" ]
  contains "$(cat "$APPROVER_TEST_LOG")" " compileTestJava -q"
  contains "$(cat "$APPROVER_TEST_LOG")" " test --dry-run"
  _cwd_untouched
}

@test "#3945 a head SHA the fetched PR ref does not hold is noted and skipped" {
  _fixture
  # the fetch of refs/pull/7/head succeeds, but headRefOid names no fetched commit
  _pr_json "0123456789abcdef0123456789abcdef01234567"
  _run_local 7
  [ "$status" -eq 0 ]
  [ "$(cat "$T/out/approver-cheap-skipped.txt")" = "the PR head could not be fetched" ]
  [ ! -e "$APPROVER_TEST_LOG" ]
  [ "$(_scratch_made)" -eq 0 ]
  _cwd_untouched
}

@test "#3945 a scratch directory that cannot be made is noted and skipped" {
  _fixture
  _pr_json "$PR7_SHA"
  # mktemp fails
  printf '#!/bin/sh\nexit 1\n' > "$T/wrap/mktemp"
  _run_local 7
  [ "$status" -eq 0 ]
  [ "$(cat "$T/out/approver-cheap-skipped.txt")" = "no scratch directory could be made" ]
  [ ! -e "$APPROVER_TEST_LOG" ]
  _cwd_untouched
  # mktemp succeeds but prints no directory
  rm -f "$T/out/approver-cheap-skipped.txt"
  printf '#!/bin/sh\nexit 0\n' > "$T/wrap/mktemp"
  _run_local 7
  [ "$status" -eq 0 ]
  [ "$(cat "$T/out/approver-cheap-skipped.txt")" = "no scratch directory could be made" ]
  [ ! -e "$APPROVER_TEST_LOG" ]
  _cwd_untouched
}

@test "#3945 Step 5 states what the checks are for and how the local call is made" {
  s="$(_step5)"
  contains "$s" "Defence-in-depth, not the primary verification: the project's quality CI has already gone green, so you don't re-run the full test suite."
  contains "$s" "a failure there is noise about unrelated work, and a pass proves nothing about the PR."
  contains "$s" "Run block A and block B together, as **one** Bash call"
  contains "$s" "Block B — the local wrapper: fetch the PR head without touching the cwd checkout, and run the checks in a self-removing scratch worktree at that SHA:"
}

@test "#3945 Step 5 names what a tooling failure is and what a genuine check failure is" {
  s="$(_step5)"
  contains "$s" "such as Gradle failing to start (the wrapper's distribution download, the daemon or the JVM failing), a dependency that does not resolve, a task the build does not have, or a file or toolchain the scratch worktree lacks."
  contains "$s" "Only a genuine check failure, one a file in the PR's diff causes — formatting drift, a compile error, a task graph the PR's changes break — is a finding."
}

@test "#3945 Step 5 states why the scratch worktree never lands on a branch or under .claude/worktrees" {
  s="$(_step5)"
  contains "$s" "The SHA test runs before anything else, so an empty or underived SHA never reaches \`git worktree add\`: called with no commit, that command would create a branch at the cwd's HEAD."
  contains "$s" '`--detach` creates no branch in any case.'
  contains "$s" '`mktemp -d` puts the scratch worktree under the temp directory, never under `.claude/worktrees/`, and the call removes it before it ends, whichever branch it took.'
  contains "$(_block 2)" "trap 'cleanup; exit 1' INT TERM HUP"
  contains "$s" 'The traps remove it as well when the call is interrupted or times out.'
  contains "$s" 'After a call that ended that way, check `git worktree list`, and remove a scratch worktree it still shows with `git worktree remove --force <dir>` before you return.'
  contains "$s" 'Block A — the checks, as a function. Use `./gradlew` if present, otherwise `gradle`:'
}

@test "#3945 a tooling failure is never a finding and never a REQUEST_CHANGES" {
  s="$(_step5)"
  contains "$s" "**A tooling failure is noted and skipped, never a finding.**"
  contains "$s" "It is never a finding, never a confidence adjustment and never a \`REQUEST_CHANGES\`, because CI already verified the tree."
  contains "$s" 'A tooling failure is any of these: `/tmp/approver-cheap-skipped.txt` exists; the call timed out or was killed;'
  contains "$s" "or a check's output shows a failure you cannot attribute to a file in the PR's diff"
  contains "$s" "Then skip the checks: say in one line of the review body's *Summary* that the cheap local checks were skipped and what failed, and go on."
  contains "$s" "Record a finding for each genuine check failure."
}

@test "#3945 the refusal pattern for a failed tool excepts a failed cheap check" {
  r="$(_refusal)"
  contains "$r" "If a tool you needed (\`gh\`, \`jq\`, \`git\`) failed mid-run, \`REQUEST_CHANGES\`"
  contains "$r" "(A failed *cheap check* is not this: a Step 5 tooling failure is noted and skipped, per Step 5, because CI already verified the tree.)"
}

@test "#3945 the docs companion describes the same Step 5" {
  d="$(_docs_item5)"
  contains "$d" "They run against the PR head, never against the invoking cwd. In a CI invocation the cwd is the PR head, so they run there."
  contains "$d" "fetches the PR head (\`refs/pull/<N>/head\`) without touching the cwd checkout"
  contains "$d" "runs the checks in a self-removing scratch worktree at that SHA, outside \`.claude/worktrees/\`."
  contains "$d" "An empty or underived SHA never reaches \`git worktree add\`."
  contains "$d" "never a finding, never a \`REQUEST_CHANGES\`."
  contains "$d" "In a local invocation the agent derives the head SHA from the PR in the same command"
  contains "$d" "so a bot's PR not pushed from this clone is checked too"
  contains "$d" "A tooling failure, any failure a file in the PR's diff does not cause, is noted in the review's summary and the checks are skipped: never a finding, never a \`REQUEST_CHANGES\`."
  lacks "$(cat "$DOCS")" "mid-run (gh, jq, git, gradle)"
  contains "$(tr '\n' ' ' < "$DOCS" | tr -s ' ')" "If a tool the evaluation depends on failed mid-run (gh, jq, git), the verdict is \`REQUEST_CHANGES\`"
  contains "$(tr '\n' ' ' < "$DOCS" | tr -s ' ')" "(A failed *cheap check* is not this: a step-5 tooling failure is noted and skipped, because CI already verified the tree.)"
}
