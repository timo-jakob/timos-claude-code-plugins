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
  commit base
  run --separate-stderr "$S" --repo "$R"
  [ "$status" -eq 0 ] || { printf '%s\n%s\n' "$output" "$stderr" >&2; return 1; }
  [ "$(jq -r '.ok' <<< "$output")" -eq 2 ]
  [ "$(jq -r '.not_ok' <<< "$output")" -eq 0 ]
  [ "$(jq -c '.failed' <<< "$output")" = '[]' ]
  [ "$(jq -r '.wall_s | type' <<< "$output")" = number ]
  [ "$(jq -r '.selection' <<< "$output")" = full ]
  [ "$(jq -c '.files' <<< "$output")" = '["tests/a.bats","tests/b.bats"]' ]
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
  cat > "$R/development/skills/resolve-issue/scripts/select-tests.zsh" <<'EOF'
print -r -- '{"selection":"selected","reason":null,"changed":["x"],"files":["tests/a.bats","tests/z.bats"]}'
EOF
  commit base
  run --separate-stderr "$S" --repo "$R" --base HEAD
  [ "$status" -eq 0 ] || { printf '%s\n%s\n' "$output" "$stderr" >&2; return 1; }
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
  printf 'exit 1\n' > "$R/development/skills/resolve-issue/scripts/select-tests.zsh"
  commit base
  run --separate-stderr "$S" --repo "$R"
  [ "$status" -eq 0 ]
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
  contains "$profile" '**Run the pin check before the gate, and start no gate on a red pin (#3546).** Next to the self-check, after implementation and before the first gate, run `<this skill'"'"'s base dir>/scripts/check-pins.zsh --repo <worktree_root> --base <base>`.'
  contains "$profile" 'A pin still red after that re-run means the gate is not started'
  contains "$profile" 'never from a script.'
  contains "$profile" 'It runs the derived-figure pins the story diff can move, the bats tests tagged `pin`, and prints `{ok, not_ok, failed, wall_s, …}` with bats'"'"' own exit.'
  contains "$profile" '`<base>` being the round'"'"'s panel handoff `base`.'
  contains "$profile" 'Whoever carries this body into a fix prompt writes `<this skill'"'"'s base dir>` as that directory'"'"'s absolute path, since the fix subagent cannot load this skill.'
  contains "$profile" '## Fix-pass rules **Run the pin check as each fix pass'"'"'s last step (#3546).**'
  contains "$profile" 'A pin still red after that re-run makes the fix verdict `failed` / `cannot-fix`'
  contains "$arch" 'The writer of a change, on the initial implementation and on every fix pass, runs `check-pins.zsh` over the pin-tagged tests its diff can move before the round gate starts. It fixes what the check reports in the same pass and runs it again. A pin still red after that stops the round: on a fix pass the fix verdict is not ok, and on the initial implementation the gate is not started. Unlike `untested-surface.zsh`, this check is blocking.'
  # ...and it sits under the self-check's own heading
  awk '/^### Pre-review self-check \(#2014\)/ { on = 1; next } on && /^##/ { exit } on' "$REPO_ROOT/ARCHITECTURE.md" \
    | grep -qF '**The pin check (#3546).**'
}
