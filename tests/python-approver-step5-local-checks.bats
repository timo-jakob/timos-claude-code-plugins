#!/usr/bin/env bats
#
# #3947: the Python approver's Step 5 cheap local checks run against the PR
# head, never against the invoking cwd. It mirrors the Java approver's Step 5
# (#3945, tests/java-approver-step5-local-checks.bats). In a CI invocation the
# cwd is the PR head; in a local one the agent's own two code blocks derive the
# head SHA in the same call, fetch `refs/pull/<N>/head` without touching the cwd
# checkout, run ruff and pytest in a self-removing scratch worktree at that SHA,
# and note and skip any tooling failure, which the refusal patterns then except.
# A missing tool skips only its own check. Step 5 installs nothing. The
# behavioural cases extract both blocks from the agent file and run them against
# a fixture origin whose PR head the cwd clone has never fetched (a bot's PR), so
# a change to the shipped commands is what these tests exercise. ruff and pytest
# are stubs on a PATH that hides the host's own copies. Prose is matched as
# flattened paragraphs, so re-wrapping a paragraph never reds a needle.

bats_require_minimum_version 1.5.0

load assertions

setup() {
  unset GIT_DIR GIT_WORK_TREE GIT_COMMON_DIR GIT_INDEX_FILE
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  AGENT="$REPO_ROOT/development-python/agents/python-approver.md"
  DOCS="$REPO_ROOT/development-python/docs/python-approver.md"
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

# The docs companion's refusal bullet about a failed tool, flattened.
_docs_refusal() {
  awk '
    /^## Refusal patterns/ { on = 1; next }
    on && /^## / { exit }
    on && /^- \*\*Never approve a PR not actually evaluated/ { b = 1 }
    on && b && /^- / && !/^- \*\*Never approve a PR not/ { exit }
    on && b { print }
  ' "$DOCS" | tr '\n' ' ' | tr -s ' '
}

# Build the fixture: an origin holding main and a PR head that exists only as
# refs/pull/7/head, and a cwd clone of main that has never fetched it. A bin
# directory of the tools the blocks need, without the host's ruff or pytest, and
# logging ruff and pytest stubs beside it. Writes the run script from the blocks.
_fixture() {
  mkdir -p "$T/out" "$T/seed" "$T/bin" "$T/stubs"
  git init -q --bare "$T/origin.git"
  git -C "$T/seed" init -q
  git -C "$T/seed" remote add origin "$T/origin.git"
  printf 'base\n' > "$T/seed/README"
  git -C "$T/seed" add README
  git -C "$T/seed" commit -q -m base
  git -C "$T/seed" push -q origin HEAD:refs/heads/main
  mkdir -p "$T/seed/src"
  printf 'def order_total(lines):\n    return sum(lines)\n' > "$T/seed/src/orders.py"
  git -C "$T/seed" add src/orders.py
  git -C "$T/seed" commit -q -m 'pr 7: order totals'
  git -C "$T/seed" push -q origin HEAD:refs/pull/7/head
  PR7_SHA="$(git -C "$T/seed" rev-parse HEAD)"
  # --no-local: a plain local clone copies every object, the PR head's included
  git clone -q --no-local "$T/origin.git" "$T/cwd"
  CWD_SHA="$(git -C "$T/cwd" rev-parse HEAD)"
  printf 'src/orders.py\n' > "$T/out/pr.files"
  export APPROVER_TEST_LOG="$T/tools.log"
  for tool in git jq grep rm tee tail sh cat dirname; do
    ln -s "$(command -v "$tool")" "$T/bin/$tool"
  done
  for tool in ruff pytest; do
    printf '#!/bin/sh\nprintf "%%s %%s %%s %%s\\n" "%s" "$(pwd -P)" "$(git rev-parse HEAD)" "$*" >> "$APPROVER_TEST_LOG"\necho "ran %s $*"\n' "$tool" "$tool" > "$T/stubs/$tool"
    chmod 755 "$T/stubs/$tool"
  done
  # a mktemp that records each directory it makes, so a test can prove it is gone
  mkdir -p "$T/wrap"
  printf '#!/bin/sh\nd=$(%s "$@") || exit $?\nprintf "%%s\\n" "$d" >> %s\nprintf "%%s\\n" "$d"\n' "$(command -v mktemp)" "$T/mktemp.log" > "$T/wrap/mktemp"
  chmod 755 "$T/wrap/mktemp"
  { _block 1; printf '\n'; _block 2; } | sed "s#/tmp/#$T/out/#g" > "$T/run.sh"
  [ -s "$T/run.sh" ]
}

# Put the named stubs (ruff, pytest, or both) on the PATH the run gets.
_tools() {
  mkdir -p "$T/on"
  local tool
  for tool in "$@"; do ln -s "$T/stubs/$tool" "$T/on/$tool"; done
}

_pr_json() { printf '{"headRefOid":"%s"}\n' "$1" > "$T/out/pr.json"; }

# Run the local path in the cwd clone, as the agent would: one bash call.
_run_local() {
  local sh
  sh="$(command -v bash)"
  mkdir -p "$T/on"
  run env PR_NUMBER="$1" PATH="$T/wrap:$T/on:${2:-$T/bin}" "$sh" -c 'cd "$1" && "$3" "$2"' _ "$T/cwd" "$T/run.sh" "$sh"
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

@test "#3947 Step 5 no longer assumes the PR HEAD is already checked out" {
  s="$(_step5)"
  lacks "$s" "The PR HEAD is already checked out"
  contains "$s" "**They run against the PR head, never against your invoking cwd.**"
}

@test "#3947 Step 5 names the CI path and the local path apart" {
  s="$(_step5)"
  contains "$s" '**CI invocation** — the cwd is the PR head. Run block A in the cwd, then call `cheap_checks`.'
  contains "$s" "**Local invocation** — the cwd is the orchestrator's shared session worktree, a different branch: a failure there is noise about unrelated work, and a pass proves nothing about the PR."
  contains "$s" "Never run the checks in the cwd."
  contains "$s" "Run block A and block B together, as **one** Bash call"
}

@test "#3947 Step 5 derives the head SHA in the same call, never from Step 4" {
  contains "$(_step5)" "shell variables do not survive across calls, so block B derives the head SHA itself and never relies on a \`head_sha\` set in Step 4."
  contains "$(_block 2)" "head_sha=\$(jq -r '.headRefOid // empty' /tmp/pr.json"
  contains "$(_step5)" "Give the call the longest timeout the Bash tool allows, because pytest collection imports every test module in a new worktree."
}

@test "#3947 Step 5 states what the checks are for and what each block is" {
  s="$(_step5)"
  contains "$s" "Defence-in-depth, not the primary verification: the project's quality CI has already gone green, so you don't re-run the full test suite."
  contains "$s" 'You do run **targeted, fast** checks: `ruff check` on the changed `.py` files and `pytest --collect-only`.'
  contains "$s" "Block A — the checks, as a function. Each tool is checked for on PATH on its own:"
  contains "$s" "Block B — the local wrapper: fetch the PR head without touching the cwd checkout, and run the checks in a self-removing scratch worktree at that SHA:"
}

@test "#3947 the local path checks a PR head the cwd clone never fetched, in a scratch worktree at that SHA" {
  _fixture
  _tools ruff pytest
  _pr_json "$PR7_SHA"
  run ! git -C "$T/cwd" cat-file -e "$PR7_SHA^{commit}"
  # a stale head_sha left over from Step 4 is ignored
  export head_sha="$CWD_SHA"
  # a skip marker left over from an earlier run is cleared
  printf 'stale\n' > "$T/out/approver-cheap-skipped.txt"
  _run_local 7
  [ "$status" -eq 0 ]
  [ ! -e "$T/out/approver-cheap-skipped.txt" ]
  [ "$(wc -l < "$APPROVER_TEST_LOG" | tr -d ' ')" -eq 2 ]
  run ! grep -v " $PR7_SHA " "$APPROVER_TEST_LOG"
  contains "$(cat "$APPROVER_TEST_LOG")" "ruff "
  contains "$(cat "$APPROVER_TEST_LOG")" " check -- src/orders.py"
  contains "$(cat "$APPROVER_TEST_LOG")" "pytest "
  contains "$(cat "$APPROVER_TEST_LOG")" " --collect-only -q"
  # each check's output lands outside the scratch worktree, where it survives
  contains "$(cat "$T/out/approver-ruff.txt")" "ran ruff check -- src/orders.py"
  contains "$(cat "$T/out/approver-pytest.txt")" "ran pytest --collect-only -q"
  # every check ran in one scratch worktree, never the cwd nor .claude/worktrees/,
  # and that worktree is gone once the call ends
  run ! grep -F "$T/cwd" "$APPROVER_TEST_LOG"
  run ! grep -F "/.claude/worktrees/" "$APPROVER_TEST_LOG"
  [ "$(cut -d' ' -f2 "$APPROVER_TEST_LOG" | sort -u | wc -l | tr -d ' ')" -eq 1 ]
  scratch_wt="$(head -1 "$APPROVER_TEST_LOG" | cut -d' ' -f2)"
  ends_with "$scratch_wt" "/pr"
  [ ! -e "$scratch_wt" ]
  [ ! -e "$(dirname "$scratch_wt")" ]
  [ "$(_scratch_made)" -eq 1 ]
  _cwd_untouched
}

@test "#3947 the CI path runs block A in the cwd, which is the PR head" {
  _fixture
  _tools ruff pytest
  git -C "$T/cwd" fetch -q origin refs/pull/7/head
  git -C "$T/cwd" checkout -q --detach "$PR7_SHA"
  _block 1 | sed "s#/tmp/#$T/out/#g" > "$T/block-a.sh"
  printf 'cheap_checks\n' >> "$T/block-a.sh"
  # a skip marker left over from an earlier run is cleared by block A itself
  printf 'stale\n' > "$T/out/approver-cheap-skipped.txt"
  run env PATH="$T/on:$T/bin" "$(command -v bash)" -c 'cd "$1" && . "$2"' _ "$T/cwd" "$T/block-a.sh"
  [ "$status" -eq 0 ]
  [ ! -e "$T/out/approver-cheap-skipped.txt" ]
  [ "$(wc -l < "$APPROVER_TEST_LOG" | tr -d ' ')" -eq 2 ]
  [ "$(cut -d' ' -f2 "$APPROVER_TEST_LOG" | sort -u)" = "$T/cwd" ]
  run ! grep -v " $PR7_SHA " "$APPROVER_TEST_LOG"
}

@test "#3947 the local path stops with an error when PR_NUMBER is not set in the call" {
  contains "$(_step5)" "When \`PR_NUMBER\` is a prompt value, start the call with \`PR_NUMBER=<n>\`: block B stops with an error without it."
  _fixture
  _tools ruff pytest
  _pr_json "$PR7_SHA"
  # a skip marker left over from an earlier run is cleared before block B stops
  printf 'stale\n' > "$T/out/approver-cheap-skipped.txt"
  _run_local ""
  [ "$status" -ne 0 ]
  contains "$output" "start this call with PR_NUMBER=<n>"
  [ ! -e "$T/out/approver-cheap-skipped.txt" ]
  [ ! -e "$APPROVER_TEST_LOG" ]
  [ "$(_scratch_made)" -eq 0 ]
  _cwd_untouched
}

@test "#3947 an underived head SHA never reaches git worktree add and is noted and skipped" {
  _fixture
  _tools ruff pytest
  for sha in "" "null" "${PR7_SHA%?}" "${PR7_SHA}0"; do
    rm -f "$T/out/approver-cheap-skipped.txt"
    _pr_json "$sha"
    _run_local 7
    [ "$status" -eq 0 ]
    [ "$(cat "$T/out/approver-cheap-skipped.txt")" = "the PR head SHA could not be derived" ]
  done
  [ ! -e "$APPROVER_TEST_LOG" ]
  [ "$(_scratch_made)" -eq 0 ]
  _cwd_untouched
}

@test "#3947 a PR head that cannot be fetched is noted and skipped" {
  _fixture
  _tools ruff pytest
  _pr_json "$PR7_SHA"
  _run_local 8
  [ "$status" -eq 0 ]
  [ "$(cat "$T/out/approver-cheap-skipped.txt")" = "the PR head could not be fetched" ]
  [ ! -e "$APPROVER_TEST_LOG" ]
  [ "$(_scratch_made)" -eq 0 ]
  _cwd_untouched
}

@test "#3947 a head SHA the fetched PR ref does not hold is noted and skipped" {
  _fixture
  _tools ruff pytest
  # the fetch of refs/pull/7/head succeeds, but headRefOid names no fetched commit
  _pr_json "0123456789abcdef0123456789abcdef01234567"
  _run_local 7
  [ "$status" -eq 0 ]
  [ "$(cat "$T/out/approver-cheap-skipped.txt")" = "the PR head could not be fetched" ]
  [ ! -e "$APPROVER_TEST_LOG" ]
  [ "$(_scratch_made)" -eq 0 ]
  _cwd_untouched
}

@test "#3947 a scratch directory that cannot be made is noted and skipped" {
  _fixture
  _tools ruff pytest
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

@test "#3947 a scratch worktree that cannot be created is noted and skipped, leaving nothing behind" {
  _fixture
  _tools ruff pytest
  _pr_json "$PR7_SHA"
  mkdir -p "$T/gitbin"
  printf '#!/bin/sh\nif [ "$1" = worktree ] && [ "$2" = add ]; then exit 1; fi\nexec %s "$@"\n' "$(command -v git)" > "$T/gitbin/git"
  chmod 755 "$T/gitbin/git"
  _run_local 7 "$T/gitbin:$T/bin"
  [ "$status" -eq 0 ]
  [ "$(cat "$T/out/approver-cheap-skipped.txt")" = "the scratch worktree could not be created" ]
  [ ! -e "$APPROVER_TEST_LOG" ]
  [ "$(_scratch_made)" -eq 1 ]
  _cwd_untouched
}

@test "#3947 with only ruff on PATH, pytest is skipped and named, and ruff still runs at the PR head" {
  _fixture
  _tools ruff
  _pr_json "$PR7_SHA"
  _run_local 7
  [ "$status" -eq 0 ]
  [ "$(cat "$T/out/approver-cheap-skipped.txt")" = "not on PATH, check skipped: pytest" ]
  [ "$(wc -l < "$APPROVER_TEST_LOG" | tr -d ' ')" -eq 1 ]
  contains "$(cat "$APPROVER_TEST_LOG")" " $PR7_SHA check -- src/orders.py"
  starts_with "$(cat "$APPROVER_TEST_LOG")" "ruff "
  [ ! -e "$T/out/approver-pytest.txt" ]
  [ "$(_scratch_made)" -eq 1 ]
  _cwd_untouched
}

@test "#3947 with only pytest on PATH, ruff is skipped and named, and pytest still runs at the PR head" {
  _fixture
  _tools pytest
  _pr_json "$PR7_SHA"
  _run_local 7
  [ "$status" -eq 0 ]
  [ "$(cat "$T/out/approver-cheap-skipped.txt")" = "not on PATH, check skipped: ruff" ]
  [ "$(wc -l < "$APPROVER_TEST_LOG" | tr -d ' ')" -eq 1 ]
  contains "$(cat "$APPROVER_TEST_LOG")" " $PR7_SHA --collect-only -q"
  starts_with "$(cat "$APPROVER_TEST_LOG")" "pytest "
  [ ! -e "$T/out/approver-ruff.txt" ]
  [ "$(_scratch_made)" -eq 1 ]
  _cwd_untouched
}

@test "#3947 with neither ruff nor pytest on PATH, both checks are skipped and named" {
  _fixture
  _pr_json "$PR7_SHA"
  _run_local 7
  [ "$status" -eq 0 ]
  [ "$(cat "$T/out/approver-cheap-skipped.txt")" = "not on PATH, check skipped: ruff pytest" ]
  [ ! -e "$APPROVER_TEST_LOG" ]
  [ "$(_scratch_made)" -eq 1 ]
  _cwd_untouched
}

@test "#3947 ruff gets each changed Python file at the PR head as its own argument, under zsh and bash" {
  _fixture
  _tools ruff pytest
  printf 'LINES = []\n' > "$T/seed/src/lines.py"
  git -C "$T/seed" add src/lines.py
  git -C "$T/seed" commit -q -m 'pr 7: lines'
  git -C "$T/seed" push -q origin HEAD:refs/pull/7/head
  PR7_SHA="$(git -C "$T/seed" rev-parse HEAD)"
  _pr_json "$PR7_SHA"
  # two changed files, and one the PR deletes, which is not at the PR head
  printf 'src/orders.py\nsrc/gone.py\nsrc/lines.py\n' > "$T/out/pr.files"
  mkdir -p "$T/home"
  for sh in "$(command -v zsh)" "$(command -v bash)"; do
    rm -f "$APPROVER_TEST_LOG"
    run env HOME="$T/home" PR_NUMBER=7 PATH="$T/wrap:$T/on:$T/bin" "$sh" -c 'cd "$1" && "$3" "$2"' _ "$T/cwd" "$T/run.sh" "$sh"
    [ "$status" -eq 0 ]
    [ ! -e "$T/out/approver-cheap-skipped.txt" ]
    # zsh does not split an unquoted list: one newline-joined argument fails this
    contains "$(cat "$APPROVER_TEST_LOG")" " $PR7_SHA check -- src/orders.py src/lines.py"
  done
  _cwd_untouched
}

@test "#3947 ruff runs only when the PR changes Python files" {
  _fixture
  _tools ruff pytest
  _pr_json "$PR7_SHA"
  printf 'README\n' > "$T/out/pr.files"
  _run_local 7
  [ "$status" -eq 0 ]
  [ ! -e "$T/out/approver-cheap-skipped.txt" ]
  [ "$(wc -l < "$APPROVER_TEST_LOG" | tr -d ' ')" -eq 1 ]
  starts_with "$(cat "$APPROVER_TEST_LOG")" "pytest "
  [ ! -e "$T/out/approver-ruff.txt" ]
  _cwd_untouched
}

@test "#3947 Step 5 installs nothing" {
  s="$(_step5)"
  contains "$s" "**Step 5 installs nothing.** It runs \`ruff\` and \`pytest\` as found on PATH, in the CI cwd or in the scratch worktree: no \`pip install\`, no virtualenv, no dependency sync."
  b="$(_block 1; _block 2)"
  lacks "$b" "pip"
  lacks "$b" "install"
  lacks "$b" "venv"
  lacks "$b" "uv "
}

@test "#3947 Step 5 states why the scratch worktree never lands on a branch or under .claude/worktrees" {
  s="$(_step5)"
  contains "$s" "The SHA test runs before anything else, so an empty or underived SHA never reaches \`git worktree add\`: called with no commit, that command would create a branch at the cwd's HEAD."
  contains "$s" '`--detach` creates no branch in any case.'
  contains "$s" '`mktemp -d` puts the scratch worktree under the temp directory, never under `.claude/worktrees/`, and the call removes it before it ends, whichever branch it took.'
  contains "$(_block 2)" "trap 'cleanup; exit 1' INT TERM HUP"
  contains "$(_block 2)" "trap cleanup EXIT"
  contains "$(_block 2)" 'git worktree add --quiet --detach "$scratch/pr" "$head_sha"'
  contains "$s" 'The traps remove it as well when the call is interrupted or times out.'
  contains "$s" 'After a call that ended that way, check `git worktree list`, and remove a scratch worktree it still shows with `git worktree remove --force <dir>` before you return.'
}

@test "#3947 a tooling failure is never a finding and never a REQUEST_CHANGES" {
  s="$(_step5)"
  contains "$s" "**A tooling failure is noted and skipped, never a finding.**"
  contains "$s" 'A tooling failure is any of these: `/tmp/approver-cheap-skipped.txt` exists; the call timed out or was killed;'
  contains "$s" "or a check's output shows a failure you cannot attribute to a file in the PR's diff, such as a pytest collection error in a module the PR's diff does not add or change, or a dependency that is not installed or does not import."
  contains "$s" "**Every import that fails at collection is a tooling failure, a \`ModuleNotFoundError\` or an \`ImportError\`, whether it names a dependency, one the PR's diff adds or bumps included, or the project's own package**: Step 5 installs nothing, so the environment \`pytest\` runs in was not built from the PR head, and CI installed and imported the PR's own tree."
  contains "$s" "Then skip that check: say in one line of the review body's *Summary* which cheap local checks were skipped and what failed, and go on."
  contains "$s" "It is never a finding, never a confidence adjustment and never a \`REQUEST_CHANGES\`, because CI already verified the tree."
  contains "$s" "Record a finding for each genuine check failure."
}

@test "#3947 a missing tool skips only its own check" {
  s="$(_step5)"
  contains "$s" "**A missing tool skips only its own check.** When only one of ruff and pytest is on PATH, \`/tmp/approver-cheap-skipped.txt\` names the missing one, the Summary line names it as skipped, and the other check still runs at the PR head: read its output as usual."
}

@test "#3947 Step 5 states its exception: an error a changed file's own code raises is a finding" {
  s="$(_step5)"
  contains "$s" "**Exception:** an error that a changed file's own code raises is a real finding, not a tooling failure, such as a \`SyntaxError\` or an \`IndentationError\` in a changed module, or a \`NameError\` in the changed module's own body, unless the interpreter \`pytest\` runs under is older than the Python the project declares, which is the environment and a tooling failure."
  contains "$s" "A collection error whose cause is an import that fails is never this exception."
  contains "$s" "Only a genuine check failure, one a file in the PR's diff causes — a ruff violation in a changed file, a collection error a changed file's own code raises — is a finding."
  lacks "$s" "resolve, install or import"
}

@test "#3947 the refusal pattern for a failed tool excepts a Step 5 tooling failure" {
  r="$(_refusal)"
  contains "$r" "If a tool you needed (\`gh\`, \`jq\`, \`git\`) failed mid-run, \`REQUEST_CHANGES\`"
  contains "$r" "(A failed *cheap check* is not this: a Step 5 tooling failure is noted and skipped, per Step 5, because CI already verified the tree. It is not the \`REQUEST_CHANGES\` case. An import that fails at collection is such a tooling failure, of a dependency the PR adds or bumps or of the project's own package alike.)"
}

@test "#3947 the docs companion's refusal pattern excepts a step-5 tooling failure" {
  r="$(_docs_refusal)"
  contains "$r" "If a tool the evaluation depends on failed mid-run (gh, jq, git), the verdict is \`REQUEST_CHANGES\`"
  contains "$r" "(A failed *cheap check* is not this: a step-5 tooling failure is noted and skipped, per step 5, because CI already verified the tree. It is not the \`REQUEST_CHANGES\` case. An import that fails at collection is such a tooling failure, of a dependency the PR adds or bumps or of the project's own package alike.)"
}

@test "#3947 the docs companion describes the same Step 5" {
  d="$(_docs_item5)"
  contains "$d" "They run against the PR head, never against the invoking cwd. In a CI invocation the cwd is the PR head, so they run there."
  contains "$d" "In a local invocation the agent derives the head SHA from the PR in the same command, fetches the PR head (\`refs/pull/<N>/head\`) without touching the cwd checkout, so a bot's PR not pushed from this clone is checked too,"
  contains "$d" "runs the checks in a self-removing scratch worktree at that SHA, outside \`.claude/worktrees/\`."
  contains "$d" "An empty or underived SHA never reaches \`git worktree add\`."
  contains "$d" "The step installs nothing: it runs \`ruff\` and \`pytest\` as found on PATH."
  contains "$d" "A tooling failure, any failure a file in the PR's diff does not cause, is noted in the review's summary and that check is skipped: never a finding, never a \`REQUEST_CHANGES\`."
  contains "$d" "When only one of ruff and pytest is on PATH, only the missing one's check is skipped and named, and the other still runs at the PR head."
  contains "$d" "An error a changed file's own code raises, such as a collection error from a \`SyntaxError\` in a changed module, is a finding, unless the interpreter is older than the Python the project declares, which is a tooling failure."
  contains "$d" "Every import that fails at collection, of a dependency the diff adds or bumps or of the project's own package alike, is a tooling failure, because the step installs nothing."
  lacks "$d" "resolve, install or import"
}
