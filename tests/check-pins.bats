#!/usr/bin/env bats
#
# Behavioral tests for check-pins.zsh (#3546): the claude-plugin writer's
# pre-gate pin check. It runs `bats --filter-tags pin` over the pin-holding bats
# files select-tests.zsh selects for the story diff (every pin-holding file on a
# `full` selection), prints {ok, not_ok, failed, wall_s, …} and exits with
# bats' real exit status. HOME isolation (#1972) is reported, never fixed.
#
# The last case reproduces #3447's round 1 on a copy of this repository: one
# added bats file and one added reference mention move two pins, the check goes
# red naming them, and goes green once recount-pins.zsh --write moves both.

bats_require_minimum_version 1.5.0
load assertions

setup() {
  export HOME="$BATS_TEST_TMPDIR/home"  # fixtures name telemetry-writing scripts (#1972)
  unset GIT_DIR GIT_WORK_TREE GIT_COMMON_DIR GIT_INDEX_FILE
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  S="$REPO_ROOT/development-claude-plugin/skills/resolve-profile/scripts/check-pins.zsh"
  R="$BATS_TEST_TMPDIR/repo"
  mkdir -p "$R/tests"
  git -C "$R" init -q
  git -C "$R" config user.email t@example.com
  git -C "$R" config user.name tester
}

# suite <file> <tag-or-empty> <name> <body> — append one test to a fixture suite.
suite() {
  [ -f "$R/$1" ] || printf '#!/usr/bin/env bats\n' > "$R/$1"
  [ -z "$2" ] || printf '# bats test_tags=%s\n' "$2" >> "$R/$1"
  printf '@test "%s" {\n  %s\n}\n' "$3" "$4" >> "$R/$1"
}

commit() { git -C "$R" add -A && git -C "$R" commit -q -m "$1"; }

@test "#3546 runs only the pin-tagged tests, and a green run exits 0 with the summary" {
  suite tests/a.bats pin 'a pin holds' 'true'
  suite tests/a.bats '' 'an untagged red test' 'false'
  suite tests/b.bats 'slow, pin' 'a second pin holds' 'true'
  suite tests/c.bats '' 'no pin here' 'false'
  # the tag is the whole word `pin`, wherever it sits in the list
  suite tests/d.bats 'pin, slow' 'a third pin holds' 'true'
  suite tests/e.bats 'pinned' 'not a pin' 'false'
  # a file-level tag declares a pin too
  printf '#!/usr/bin/env bats\n# bats file_tags=pin\n@test "a file-tagged pin holds" {\n  true\n}\n' > "$R/tests/f.bats"
  commit base
  run --separate-stderr "$S" --repo "$R"
  [ "$status" -eq 0 ] || { printf '%s\n%s\n' "$output" "$stderr" >&2; return 1; }
  [ "$(jq -r '.ok' <<< "$output")" -eq 4 ]
  [ "$(jq -r '.not_ok' <<< "$output")" -eq 0 ]
  [ "$(jq -c '.failed' <<< "$output")" = '[]' ]
  [ "$(jq -r '.wall_s | type' <<< "$output")" = number ]
  [ "$(jq -r '.selection' <<< "$output")" = full ]
  [ "$(jq -c '.files' <<< "$output")" = '["tests/a.bats","tests/b.bats","tests/d.bats","tests/f.bats"]' ]
  [ "$(jq -c '.home_isolation' <<< "$output")" = '[]' ]
}

@test "#3546 a red pin exits with bats' non-zero status and names the test" {
  suite tests/a.bats pin 'a pin holds' 'true'
  suite tests/a.bats pin 'SWEPT_FILES is pinned' 'false'
  commit base
  run --separate-stderr "$S" --repo "$R"
  [ "$status" -eq 1 ]
  [ "$(jq -r '.ok' <<< "$output")" -eq 1 ]
  [ "$(jq -r '.not_ok' <<< "$output")" -eq 1 ]
  [ "$(jq -c '.failed' <<< "$output")" = '["SWEPT_FILES is pinned"]' ]
  contains "$stderr" "not ok 2 SWEPT_FILES is pinned"
}

@test "#3546 a repo with no pin-tagged test runs nothing and exits 0" {
  suite tests/a.bats '' 'untagged' 'false'
  commit base
  run --separate-stderr "$S" --repo "$R"
  [ "$status" -eq 0 ]
  [ "$(jq -c '[.ok, .not_ok, .files]' <<< "$output")" = '[0,0,[]]' ]
}

@test "#3546 a 'selected' selection runs only the selected pin files" {
  suite tests/a.bats pin 'a selected pin' 'true'
  suite tests/b.bats pin 'an unselected red pin' 'false'
  mkdir -p "$R/development/skills/resolve-issue/scripts"
  cat > "$R/development/skills/resolve-issue/scripts/select-tests.zsh" <<EOF
print -r -- "\$*" > "$BATS_TEST_TMPDIR/selector-args"
print -r -- '{"selection":"selected","reason":null,"changed":["x"],"files":["tests/a.bats","tests/z.bats"]}'
EOF
  commit base
  run --separate-stderr "$S" --repo "$R" --base HEAD
  [ "$status" -eq 0 ] || { printf '%s\n%s\n' "$output" "$stderr" >&2; return 1; }
  [ "$(cat "$BATS_TEST_TMPDIR/selector-args")" = "--repo $(git -C "$R" rev-parse --show-toplevel) --base HEAD" ]
  [ "$(jq -r '.selection' <<< "$output")" = selected ]
  [ "$(jq -c '.files' <<< "$output")" = '["tests/a.bats"]' ]
  [ "$(jq -r '.ok' <<< "$output")" -eq 1 ]
}

@test "#3546 a 'full' selection runs every pin file" {
  suite tests/a.bats pin 'a pin' 'true'
  suite tests/b.bats pin 'another pin' 'true'
  mkdir -p "$R/development/skills/resolve-issue/scripts"
  cat > "$R/development/skills/resolve-issue/scripts/select-tests.zsh" <<'EOF'
print -r -- '{"selection":"full","reason":"unmapped","changed":["x"],"files":["tests/a.bats"]}'
EOF
  commit base
  run --separate-stderr "$S" --repo "$R" --base HEAD
  [ "$status" -eq 0 ]
  [ "$(jq -r '.selection' <<< "$output")" = full ]
  [ "$(jq -c '.files' <<< "$output")" = '["tests/a.bats","tests/b.bats"]' ]
}

@test "#3546 a failing selector falls back to every pin file" {
  suite tests/a.bats pin 'a pin' 'true'
  mkdir -p "$R/development/skills/resolve-issue/scripts"
  printf 'print -r -- "$*" > "%s"\nexit 1\n' "$BATS_TEST_TMPDIR/selector-args" \
    > "$R/development/skills/resolve-issue/scripts/select-tests.zsh"
  commit base
  run --separate-stderr "$S" --repo "$R"
  [ "$status" -eq 0 ]
  # with no --base, the selector is asked for the default base
  [ "$(cat "$BATS_TEST_TMPDIR/selector-args")" = "--repo $(git -C "$R" rev-parse --show-toplevel) --base origin/main" ]
  [ "$(jq -r '.selection' <<< "$output")" = full ]
  [ "$(jq -c '.files' <<< "$output")" = '["tests/a.bats"]' ]
}

@test "#3546 a suite naming a telemetry-writing script without the HOME export is named, never edited" {
  mkdir -p "$R/scripts"
  cp "$REPO_ROOT/scripts/recount-pins.zsh" "$R/scripts/"
  suite tests/a.bats pin 'a pin' 'true'
  printf '#!/usr/bin/env bats\nsetup() { S=emit-telemetry.zsh; }\n' > "$R/tests/leaky.bats"
  commit base
  local before
  before="$(cat "$R/tests/leaky.bats")"
  run --separate-stderr "$S" --repo "$R"
  [ "$status" -eq 0 ]
  [ "$(jq -c '.home_isolation' <<< "$output")" = '["tests/leaky.bats"]' ]
  [ "$(cat "$R/tests/leaky.bats")" = "$before" ]
}

@test "#3546 usage errors exit 2, and a repo that is not a git work tree exits 3" {
  run "$S"
  [ "$status" -eq 2 ]
  contains "$output" "--repo is required"
  run "$S" --repo "$R" --bogus
  [ "$status" -eq 2 ]
  contains "$output" "unknown argument: --bogus"
  run "$S" --repo "$BATS_TEST_TMPDIR/absent"
  [ "$status" -eq 2 ]
  contains "$output" "--repo is not a directory"
  run "$S" --repo "$R" --base
  [ "$status" -eq 2 ]
  contains "$output" "--base requires a value"
  run "$S" --repo "$R" --base --repo
  [ "$status" -eq 2 ]
  contains "$output" "got the flag --repo"
  run "$S" --repo "$R" --base ''
  [ "$status" -eq 2 ]
  contains "$output" "--base requires a non-empty value"
  mkdir -p "$BATS_TEST_TMPDIR/plain"
  run "$S" --repo "$BATS_TEST_TMPDIR/plain"
  [ "$status" -eq 3 ]
  contains "$output" "not a git work tree"
  # a missing jq, then a missing bats, is a runtime failure too
  local bin="$BATS_TEST_TMPDIR/bin"
  mkdir -p "$bin"
  ln -s "$(command -v zsh)" "$bin/zsh"
  run /usr/bin/env PATH="$bin" "$S" --repo "$R"
  [ "$status" -eq 3 ]
  contains "$output" "jq is required"
  ln -s "$(command -v jq)" "$bin/jq"
  run /usr/bin/env PATH="$bin" "$S" --repo "$R"
  [ "$status" -eq 3 ]
  contains "$output" "bats is required"
  # an untracked file is counted by no pin yet: refused until it is staged
  suite tests/new.bats pin 'a pin' 'true'
  run "$S" --repo "$R"
  [ "$status" -eq 2 ]
  contains "$output" "add -A, then re-run: tests/new.bats"
  # a tracked suite deleted but not staged is still counted by every pin:
  # refused until the deletion is staged, with no stray grep error
  git -C "$R" add -A
  suite tests/gone.bats pin 'a pin' 'true'
  commit gone
  rm "$R/tests/gone.bats"
  run --separate-stderr "$S" --repo "$R"
  [ "$status" -eq 2 ]
  contains "$stderr" "unstaged deletions, which every pin still counts; run git -C"
  contains "$stderr" "add -A, then re-run: tests/gone.bats"
  lacks "$stderr" "No such file"
  git -C "$R" add -A
  run --separate-stderr "$S" --repo "$R"
  [ "$status" -eq 0 ] || { printf '%s\n%s\n' "$output" "$stderr" >&2; return 1; }
}

@test "#3546 #3447 round 1 reproduced: an added suite and reference mention red the moved pins until both move" {
  # A copy of this repository's tree, tracked and untracked files alike, with
  # every pin brought into agreement first so the base is green.
  local C="$BATS_TEST_TMPDIR/copy" base
  mkdir -p "$C"
  (cd "$REPO_ROOT" && git ls-files -z --cached --others --exclude-standard \
    | while IFS= read -r -d '' f; do [ -e "$f" ] && printf '%s\0' "$f"; done \
    | tar --null -T - -cf -) | tar -xf - -C "$C"
  git -C "$C" init -q
  git -C "$C" add -A
  "$REPO_ROOT/scripts/recount-pins.zsh" --repo "$C" --write >/dev/null
  git -C "$C" add -A
  git -C "$C" -c user.email=t@example.com -c user.name=tester commit -q --no-verify -m base
  base="$(git -C "$C" rev-parse HEAD)"

  # the #3447 shape: one added bats file, one added reference mention
  printf '#!/usr/bin/env bats\n' > "$C/tests/new-suite.bats"
  printf '\nSee `reference/review-loop/core.md`.\n' >> "$C/development/skills/resolve-issue/reference/telemetry.md"
  git -C "$C" add -A

  run --separate-stderr "$S" --repo "$C" --base "$base"
  [ "$status" -ne 0 ]
  [ "$(jq -r '.not_ok' <<< "$output")" -eq 2 ]
  jq -e '.failed | any(startswith("#1797 the sweep reads every tracked"))' <<< "$output"
  jq -e '.failed | any(startswith("#2055 TRIPWIRE: the mention and titled-pointer counts"))' <<< "$output"

  run "$REPO_ROOT/scripts/recount-pins.zsh" --repo "$C" --write
  [ "$status" -eq 0 ]
  [ "$(jq -r '.written | join(",")' <<< "$output")" = 'swept-files,reference-mentions' ]

  run --separate-stderr "$S" --repo "$C" --base "$base"
  [ "$status" -eq 0 ] || { printf '%s\n%s\n' "$output" "$stderr" >&2; return 1; }
  [ "$(jq -r '.not_ok' <<< "$output")" -eq 0 ]
}

# The line directly above the @test named $2 in suite $1.
tag_above() {
  awk -v t="@test \"$2" 'index($0, t) == 1 { print prev; exit } { prev = $0 }' "$REPO_ROOT/$1"
}

@test "#3546 each derived-figure pin test carries the pin tag" {
  [ "$(tag_above tests/early-exit-reader-guard.bats '#1797 the sweep reads every tracked')" = '# bats test_tags=pin' ]
  [ "$(tag_above tests/reference-pointer-sweeps.bats '#1492 TRIPWIRE: instruction-site files')" = '# bats test_tags=pin' ]
  [ "$(tag_above tests/reference-pointer-sweeps.bats '#2055 TRIPWIRE: the mention and titled-pointer')" = '# bats test_tags=pin' ]
  [ "$(tag_above tests/telemetry-emit.bats 'every suite that names a telemetry-writing script')" = '# bats test_tags=pin' ]
}

@test "#3546 the profile's Gate and Fix-pass rules, and ARCHITECTURE.md, state the pin check" {
  local profile arch
  profile="$(tr -s '[:space:]' ' ' < "$REPO_ROOT/development-claude-plugin/skills/resolve-profile/SKILL.md")"
  arch="$(tr -s '[:space:]' ' ' < "$REPO_ROOT/ARCHITECTURE.md")"
  contains "$profile" '**Run the pin check before the gate, and start no gate on a red pin (#3546).** Next to the self-check, and before the round boundary'"'"'s step-1 mint of `T`, since fixing a pin writes into the tree: it is one of §3'"'"'s checks that write, run after the others (`pre-commit`, any C4 revisit, the docs build). After the self-check'"'"'s final re-run and its waivers, stage the story'"'"'s files with `git -C <worktree_root> add -A`, since the pins count what `git ls-files` lists, and run `<this skill'"'"'s base dir>/scripts/check-pins.zsh --repo <worktree_root> --base <base>`. Stage and run it again after any later edit that precedes a gate, an in-session red-gate fix included; a pin fixed after a mint restarts the boundary at its step 1.'
  contains "$profile" 'It runs the derived-figure pins the story diff can move, the bats tests tagged `pin`, and prints `{ok, not_ok, failed, wall_s, …}` with bats'"'"' own exit.'
  contains "$profile" 'Unlike the self-check it is **blocking**. Fix each pin it names in the same pass, then run it again: where the repo carries `scripts/recount-pins.zsh`, `<worktree_root>/scripts/recount-pins.zsh --repo <worktree_root> --write` moves a derived figure, and each suite the summary'"'"'s `home_isolation` names gets `export HOME="$BATS_TEST_TMPDIR/home"` from you, never from a script.'
  contains "$profile" 'A pin still red after that re-run means the gate is not started: the run ends as a red gate it could not fix.'
  contains "$profile" 'On an exit 2, your own malformed call or a file you left unstaged, fix it and re-run once; an exit 3, or a second 2, is a runtime failure that also starts no gate.'
  contains "$profile" '## Fix-pass rules **Run the pin check as each fix pass'"'"'s last step (#3546).** After its last edit, the fix pass stages its files with `git -C <worktree_root> add -A` and runs `<this skill'"'"'s base dir>/scripts/check-pins.zsh --repo <worktree_root> --base <base>`, `<base>` being the run'"'"'s recorded base, the loop'"'"'s `--base`. It fixes every pin the check names in the same pass and runs it again: where the repo carries `scripts/recount-pins.zsh`, `<worktree_root>/scripts/recount-pins.zsh --repo <worktree_root> --write` moves a derived figure, and each suite the summary'"'"'s `home_isolation` names gets `export HOME="$BATS_TEST_TMPDIR/home"` from the fix pass, never from a script.'
  contains "$profile" 'A pin still red after that re-run makes the fix verdict `failed` / `cannot-fix`, written as that verdict always is, with `fix_applied: false`, `files_changed: 0`, `parked: []` and `base_checks: []`: the fix pass leaves its edits in the tree and reverts nothing. On an exit 2, its own malformed call or a file it left unstaged, the fix pass fixes that and re-runs once; an exit 3, or a second 2, is a runtime failure that makes the same verdict.'
  contains "$profile" 'Whoever carries this body into a fix prompt writes `<this skill'"'"'s base dir>` as that directory'"'"'s absolute path, since the fix subagent cannot load this skill, and `<base>` as the run'"'"'s recorded base, read from the launch input'"'"'s `loop_argv` or the story state: the fix handoff carries no base, and a gate-red pass at a serial boundary runs before the round'"'"'s panel handoff exists.'
  # the fix brief keeps `notices` empty, so the profile names no notice
  lacks "$profile" "in a notice"
  contains "$arch" 'The writer of a change, on the initial implementation and on every fix pass, runs `check-pins.zsh` over the pin-tagged tests its diff can move before the round gate starts. It fixes what the check reports in the same pass and runs it again. A pin still red after that stops the round: on a fix pass the fix verdict is not ok, and on the initial implementation the gate is not started. Unlike `untested-surface.zsh`, this check is blocking.'
  contains "$arch" '`development-claude-plugin/skills/resolve-profile/scripts/check-pins.zsh --repo PATH [--base REF]` runs `bats --filter-tags pin` over the bats files `select-tests.zsh --base` selects for the story diff that hold a test tagged `# bats test_tags=pin`, or over every such file when the selection is `full`. It prints one JSON summary, `{ok, not_ok, failed, wall_s, selection, files, home_isolation}`, and exits with bats'"'"' real exit status. The profile'"'"'s **Gate** runs it next to the self-check, and its **Fix-pass rules** run it as each fix pass'"'"'s last step.'
  contains "$arch" 'A **pin** is a test whose figure a change moves mechanically. In this repository there are four: the `SWEPT_FILES` test in `tests/early-exit-reader-guard.bats`, the two `MAINTAINING.md` row-figure tripwires in `tests/reference-pointer-sweeps.bats` (*Work-dir artifact names* and *resolve-issue reference pointers*) and the #1972 HOME-isolation check in `tests/telemetry-emit.bats`.'
  contains "$arch" '`scripts/recount-pins.zsh` is the one derivation of the five figures those pins hold — `SWEPT_FILES` and the rows'"'"' instruction-site files, distinct stems, reference mentions and titled pointers. `--check` prints pinned against derived, `--write` rewrites the pins in place, and the two suites take their derived figures from it. HOME isolation is reported, never fixed: `--home-isolation`, which `check-pins.zsh` relays as `home_isolation`, names each suite that mentions a telemetry-writing script without `export HOME="$BATS_TEST_TMPDIR/home"`, and the writer adds the line. `recount-pins.zsh` never edits a suite'"'"'s setup.'
  # ...and it sits under the self-check's own heading
  awk '/^### Pre-review self-check \(#2014\)/ { on = 1; next } on && /^##/ { exit } on' "$REPO_ROOT/ARCHITECTURE.md" \
    | grep -qF '**The pin check (#3546).**'
}
