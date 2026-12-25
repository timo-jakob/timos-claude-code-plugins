#!/usr/bin/env bats
#
# #3834 — resolve-issue dispatches the blind test author and checks the seal
# before the PR (child 4 of epic #3830). The procedure lives in
# development/skills/resolve-issue/reference/blind-tests.md; SKILL.md, the
# reference files that point at it, open-pr's evidence paragraph and
# ARCHITECTURE.md's story record carry one sentence each.
#
# The pins below read each file flattened (every run of whitespace one space),
# so a re-wrap never reds them and a reworded rule does. Two cases run
# quality's own seal script through the commands blind-tests.md gives, in a
# throwaway repo: a story that removes behaviour is accepted by the run check,
# and a hand-edited test and manifest are refused.

bats_require_minimum_version 1.5.0
load assertions

setup() {
  unset GIT_DIR GIT_WORK_TREE GIT_COMMON_DIR GIT_INDEX_FILE GITHUB_ACTIONS
  export LC_ALL=C
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  RI="$REPO_ROOT/development/skills/resolve-issue"
  BT="$RI/reference/blind-tests.md"
  SEAL="$REPO_ROOT/quality/scripts/acceptance-seal.zsh"
}

flat() { tr -s '[:space:]' ' ' < "$1"; }

# the flattened text of the H2 of file $1 whose heading line is $2, up to the next H2
section() {
  awk -v h="$2" '$0 == h { on = 1; print; next } on && /^## / { exit } on { print }' "$1" | tr -s '[:space:]' ' '
}

@test "a repo without the manifest runs exactly today's flow" {
  local s; s="$(section "$BT" '## Adopted or not (#3834)')"
  contains "$s" 'A repo has adopted quality when `tests/acceptance/SEALED.json` exists on its default branch'
  contains "$s" 'Nothing else means adopted, and the checkout'"'"'s own manifest never decides it'
  contains "$s" '**In a repo that has not adopted quality, the run is exactly today'"'"'s flow.** Nothing in this file applies: no plugin lookup, no bundle, no seal check, no counts file, and the story record carries no `quality` object.'
  contains "$s" '**A run that is not a resume starts these files fresh.** A step of a human-started chain is a resume whenever its handoff `resume` is not `null`, whatever flags it was invoked with; any other run is a resume only with `--resume`. At its first adoption check, and at no later one, a run that is not a resume removes `<durable>/seal-ledger.jsonl`, `quality-counts.json`, `bundle-input/`, `bundle/`, `author-verdict.json` and `disputes/`'
  contains "$s" '**Only a resumed run keeps the files it finds**'
  contains "$(flat "$RI/SKILL.md")" '**In a repo that has adopted quality (#3834), `quality:acceptance-author` writes them, and there is no fallback in which the session writes them:** see `reference/blind-tests.md` § Before the first implementation edit (#3834)'
}

@test "the plugin lookup stops on quality-plugin-missing, and there is no fallback" {
  local s; s="$(section "$BT" '## The quality plugin (#3834)')"
  contains "$s" '"<skill-base-dir>/scripts/quality-plugin.zsh" path --repo-dir <worktree>'
  contains "$s" '**Exit 3 stops the run with reason `quality-plugin-missing`**'
  contains "$s" 'a step of a human-started chain writes verdict `stopped`, cause `tooling`, reason `quality-plugin-missing`'
  contains "$s" '**There is no fallback: in an adopted repo the session never writes an acceptance test.**'
  contains "$s" 'it never hands the tests to the session, to another agent type or to a general-purpose agent given the agent'"'"'s file as its brief'
  contains "$(flat "$RI/SKILL.md")" 'there is no fallback in which the session writes them'
}

@test "each numbered step of the procedure is pinned, in order" {
  local s; s="$(section "$BT" '## Before the first implementation edit (#3834)')"
  contains "$s" 'these steps run in order, after §2'"'"'s size pre-flight has passed and before the first implementation edit. The pre-flight'"'"'s inventory lists `tests/acceptance/SEALED.json` and one file per plan entry in its `dir`, so a size stop ends the run before anything is sealed.'
  contains "$s" '1. **Check the seal.** `"$Q/scripts/acceptance-seal.zsh" check --repo <worktree>` must exit 0 before a bundle is built.'
  contains "$s" '2. **Build the bundle outside the worktree.**'
  contains "$s" '--out <durable>/bundle --development "<skill-base-dir>/../.."'
  contains "$s" '3. **Dispatch the author.** Dispatch `quality:acceptance-author` with the Agent tool, in the foreground, and a brief of one line: the absolute path of `<durable>/bundle`.'
  contains "$s" '**A session whose Agent tool does not know `quality:acceptance-author` stops as a missing plugin does**'
  contains "$s" '4. **Validate the verdict.** `"$Q/scripts/validate-author-verdict.zsh" <durable>/bundle` must exit 0. **An invalid verdict re-dispatches once**'
  contains "$s" 'A second invalid verdict stops the run with cause `tooling`'
  contains "$s" '5. **`unclear` ends the run as a §0b `NEEDS_REFINEMENT` ends.**'
  contains "$s" 'a step writes verdict `needs-refinement` with `reason: "gate"`'
  contains "$s" '**No test exists and no implementation edit was made**'
  contains "$s" '**The run leaves no branch behind, as a §0b park leaves none**: when the branch holds no commit of its own, which is every run but a resumed one, run `git switch --detach origin/<default>` and `git branch -D <type>/<N>-<slug>`'
  contains "$s" '6. **`written` → the dry run, then the seal.**'
  contains "$s" '**Exit 1: the error lines go back to the author directly, with no dispute file.**'
  contains "$s" '**The errors go back at most twice; a third failing dry run stops the run with cause `tooling`**'
  contains "$s" '--verdict written [--remove <path>]…'
  contains "$s" '7. **Implementation starts.** **The session may read and run sealed tests and never edits them**'
  # the order the story names: bundle, dispatch, validation, dry run, seal
  local pos=0 n needle
  for needle in '1. **Check the seal.**' '2. **Build the bundle' '3. **Dispatch the author.**' \
    '4. **Validate the verdict.**' '5. **`unclear`' '6. **`written` → the dry run, then the seal.**' \
    '7. **Implementation starts.**'; do
    n="$(awk -v s="$needle" 'index($0, s) { print NR; exit }' "$BT")"
    [ -n "$n" ] || { echo "missing step: $needle"; return 1; }
    [ "$n" -gt "$pos" ] || { echo "out of order: $needle"; return 1; }
    pos="$n"
  done
}

@test "the dry run's errors never become a dispute (the #3833 pin), and the plan's dispute route is not restated" {
  local f; f="$(flat "$BT")"
  contains "$f" 'A test that fails the dry run was never sealed, so it is no subject of a dispute'
  lacks "$f" 'as a `defect` dispute'
}

@test "Review Focus 4: a resumed or checkpointed run never resumes into implementation with planned tests unsealed" {
  local s; s="$(section "$BT" '## Resuming in an adopted repo (#3834)')"
  contains "$s" 'A resumed run, from a checkpoint, a kept clean stop or a review round'"'"'s result, finds its ledger, its counts and its bundle in `<durable>`. After §1b it runs the adoption check and the plugin lookup above. **When the story'"'"'s acceptance-test plan exits 0 and the ledger holds no line whose `story` is this issue, the run re-enters *Before the first implementation edit* at step 1, never at implementation**, before the round it would resume: a run never resumes into implementation with planned tests unsealed. An `unclear` there ends the resumed run as step 5 says.'
  contains "$(flat "$RI/SKILL.md")" 'In an adopted repo, also see `reference/blind-tests.md` § Resuming in an adopted repo (#3834)'
  contains "$(flat "$RI/reference/checkpoint.md")" 'An adopted repo also takes `reference/blind-tests.md`'"'"'s resume rule (#3834).'
}

@test "the run check: every adopted run, a refusal opens no PR and is recorded failed with the stderr line" {
  local s; s="$(section "$BT" '## Before the PR — the run check (#3834)')"
  contains "$s" 'Every run in an adopted repo, with or without new tests, runs the run check at §6, beside fail-first'"'"'s check'
  contains "$s" '"$Q/scripts/acceptance-seal.zsh" check --repo <worktree> --base <base> \ --ledger <durable>/seal-ledger.jsonl'
  contains "$s" '**It must exit 0 before a PR is opened.**'
  contains "$s" 'Exit 1, or exit 4 (the checkout deleted the manifest), **opens no PR**: add 1 to `seal_refusals` in the counts file, record the run `failed`, and a step writes `stopped`, cause `failed`, with the check'"'"'s first stderr line as the reason. Exit 3, or exit 2 twice, is the tooling stop.'
  contains "$s" '**The PR body carries it once**'
  contains "$(flat "$RI/SKILL.md")" '**Quality evidence (#3834):** see `reference/blind-tests.md` § Before the PR — the run check (#3834)'
  local o; o="$(flat "$REPO_ROOT/development/skills/open-pr/SKILL.md")"
  contains "$o" '**Quality evidence (#3834).**'
  contains "$o" 'Put that section in the PR body **once**, after the Bug evidence and before the Review dossier'
}

@test "the record: the counts are passed only in an adopted repo" {
  local s; s="$(section "$BT" '## The record (#3834)')"
  contains "$s" 'adds `--quality-counts <durable>/quality-counts.json --seal-ledger <durable>/seal-ledger.jsonl`'
  contains "$s" 'In a repo that has not adopted quality it passes neither, and the record has no `quality` object.'
  contains "$s" '**A run that ended before it wrote its counts file passes neither flag**, and its record has no `quality` object: a §0a or §0b park ends before the adoption check.'
  contains "$(flat "$RI/reference/telemetry.md")" 'see `reference/blind-tests.md` § The record (#3834)'
  local a; a="$(flat "$REPO_ROOT/ARCHITECTURE.md")"
  contains "$a" '| `quality` | present only in a repo that has adopted quality (#3834)'
  contains "$a" 'or `gate_verdict: READY` with a `quality.unclear` of at least 1'
}

@test "an unclear verdict reaches the chain as needs-refinement with reason gate" {
  contains "$(flat "$RI/reference/chain-steps.md")" '`needs-refinement`, with `reason: "gate"` after §0b'"'"'s park or quality'"'"'s `unclear` (#3834)'
}

@test "every pointer to blind-tests.md names a heading the file has" {
  local h ptr
  while IFS= read -r ptr; do
    h="## ${ptr#*§ }"
    grep -qxF -- "$h" "$BT" || { echo "no heading for pointer: $ptr"; return 1; }
  done < <(grep -rhoE 'see `reference/blind-tests\.md` § [^`]*\(#3834\)' "$RI" "$REPO_ROOT/development/skills/open-pr" | sed 's/^see `reference\/blind-tests\.md` //')
  [ "$(grep -rhoE 'see `reference/blind-tests\.md` § ' "$RI" | grep -c '')" -ge 4 ]
}

# --- the seal commands blind-tests.md gives, run against quality's script ---

# a throwaway adopted repo: one sealed test of story 101 on main, a branch off it
adopted_repo() {
  export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
  W="$BATS_TEST_TMPDIR/shop"
  DUR="$BATS_TEST_TMPDIR/durable"
  mkdir -p "$W/tests/acceptance" "$DUR" "$BATS_TEST_TMPDIR/out101/cli"
  git -C "$W" init -q -b main
  printf '{"schema":"acceptance-seal/v1","files":{}}\n' > "$W/tests/acceptance/SEALED.json"
  printf '@test "a day of orders exports one row per order" { true; }\n' > "$BATS_TEST_TMPDIR/out101/cli/export-orders.bats"
  zsh "$SEAL" seal --repo "$W" --story 101 --from "$BATS_TEST_TMPDIR/out101" \
    --ledger "$BATS_TEST_TMPDIR/ledger-101.jsonl" --verdict written >/dev/null
  git -C "$W" add -A
  git -C "$W" commit -qm "story 101"
  BASE="$(git -C "$W" rev-parse HEAD)"
  git -C "$W" switch -q -c feat/102
}

@test "Review Focus 5: a story that removes behaviour removes its test, and the run check accepts the ledger line" {
  [ -x "$SEAL" ] || [ -f "$SEAL" ]
  adopted_repo
  mkdir -p "$BATS_TEST_TMPDIR/out102/cli"
  printf '@test "a week of orders exports one row per order" { true; }\n' > "$BATS_TEST_TMPDIR/out102/cli/export-week.bats"
  run zsh "$SEAL" seal --repo "$W" --story 102 --from "$BATS_TEST_TMPDIR/out102" \
    --ledger "$DUR/seal-ledger.jsonl" --verdict written --remove cli/export-orders.bats
  [ "$status" -eq 0 ]
  [ "$(jq -r 'select(.path == "cli/export-orders.bats") | .change' "$DUR/seal-ledger.jsonl")" = "removed" ]
  run zsh "$SEAL" check --repo "$W" --base "$BASE" --ledger "$DUR/seal-ledger.jsonl"
  [ "$status" -eq 0 ]
  # without the ledger the same removal is unaccounted, so the run opens no PR
  run --separate-stderr zsh "$SEAL" check --repo "$W" --base "$BASE" --ledger "$BATS_TEST_TMPDIR/none.jsonl"
  [ "$status" -eq 1 ]
  contains "$stderr" 'acceptance-seal: unaccounted: '
}

@test "a sealed test and its manifest hash hand-edited to agree are refused by the run check" {
  adopted_repo
  printf '@test "a day of orders exports one row per order" { false; }\n' > "$W/tests/acceptance/cli/export-orders.bats"
  local h; h="$(shasum -a 256 "$W/tests/acceptance/cli/export-orders.bats" | cut -d' ' -f1)"
  jq --arg h "$h" '.files["cli/export-orders.bats"].sha256 = $h' "$W/tests/acceptance/SEALED.json" > "$BATS_TEST_TMPDIR/m.json"
  mv "$BATS_TEST_TMPDIR/m.json" "$W/tests/acceptance/SEALED.json"
  run zsh "$SEAL" check --repo "$W"
  [ "$status" -eq 0 ]
  run --separate-stderr zsh "$SEAL" check --repo "$W" --base "$BASE" --ledger "$DUR/seal-ledger.jsonl"
  [ "$status" -eq 1 ]
  contains "$stderr" 'acceptance-seal: unaccounted: cli/export-orders.bats'
}

@test "the procedure's other rules are pinned: base, seal check, fetch, rebuild, validator, dry run, evidence" {
  local f; f="$(flat "$BT")"
  contains "$f" '`<base>` below is the commit the branch started from: the merge base of `HEAD` and `origin/<default>`, computed again after a rebase.'
  contains "$f" 'Any other exit stops the run, recorded `failed`; a step writes `stopped`, cause `failed`, with the stderr line as the reason (cause `tooling` on exit 2 twice or exit 3).'
  contains "$f" 'Fetch the story to `<durable>/bundle-input/issue.json` with `gh issue view <N> --json number,title,body`, and each plan entry'"'"'s `issue` the same way to `<durable>/bundle-input/test-cases/<issue>.json`.'
  contains "$f" 'Remove any earlier `<durable>/bundle`, which is rebuilt on every build'
  contains "$f" 'For each distinct `tooling` of `bundle.json`'"'"'s `plan`, run `"$Q/scripts/dry-run-tests.zsh" --repo <worktree> --from <durable>/bundle/out --tooling <tooling>`.'
  contains "$f" '**Exit 0 for every tooling**: move `out/verdict.json` to `<durable>/author-verdict.json`, then seal:'
  contains "$f" '**A story that removes behaviour removes its old test here**: the manifest entry goes, `seal` appends its `removed` ledger line, and the run check before the PR accepts it.'
  contains "$f" 'On exit 0, `"$Q/scripts/acceptance-seal.zsh" evidence --ledger <durable>/seal-ledger.jsonl` prints the **Quality evidence** section, or nothing when the run sealed nothing.'
}
