#!/usr/bin/env bats
#
# Behavioral tests for scripts/recount-pins.zsh (#3546): the one derivation of
# the five derived-figure pins (SWEPT_FILES in early-exit-reader-guard.bats and
# the four MAINTAINING.md row figures). --check prints pinned against derived,
# --write rewrites the pins in place, --rows feeds the sweeps that judge the rows,
# and --home-isolation reports the #1972 check without ever editing a suite.
#
# Most cases run over a small fixture git repo laid out like this one, so a
# moved figure is a planted edit and the real repo is never written.

bats_require_minimum_version 1.5.0
load assertions

setup() {
  export HOME="$BATS_TEST_TMPDIR/home"  # fixtures name telemetry-writing scripts (#1972)
  unset GIT_DIR GIT_WORK_TREE GIT_COMMON_DIR GIT_INDEX_FILE
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  S="$REPO_ROOT/scripts/recount-pins.zsh"
  R="$BATS_TEST_TMPDIR/repo"
}

# A fixture repo whose pins all agree: 2 swept suites, 1 instruction-site file
# naming 2 distinct stems, 3 reference mentions of which 1 is titled.
make_fixture() {
  mkdir -p "$R/tests" "$R/docs" "$R/development/skills/resolve-issue/reference" \
    "$R/development/skills/resolve-issue/scripts"
  git -C "$R" init -q
  printf '#!/usr/bin/env bats\n# The pinned size.\nSWEPT_FILES=2\n' > "$R/tests/early-exit-reader-guard.bats"
  printf '#!/usr/bin/env bats\nsetup() { :; }\n' > "$R/tests/other.bats"
  printf 'Write `<work-dir>/tree-<R>.txt` and <work-dir>/gate-$round.json, then <work-dir>/tree-<N>.txt.\n' \
    > "$R/docs/guide.md"
  printf '# Round\n\n## The round protocol\n' > "$R/development/skills/resolve-issue/reference/core.md"
  printf 'see `reference/core.md` § The round protocol\nand reference/core.md, and docs/reference/x.md\nread reference/core.md\n' \
    > "$R/development/skills/resolve-issue/SKILL.md"
  printf 'print "$work_dir/tree-$round.txt"\n' > "$R/development/skills/resolve-issue/scripts/resolve-story-loop.zsh"
  {
    printf '| **Work-dir artifact names** — the rule | src | suite | 1 instruction-site files naming 2 distinct stems |\n'
    printf '| **resolve-issue reference pointers** — the rule | src | suite | 3 reference mentions, of which 1 titled pointers carry a title |\n'
  } > "$R/MAINTAINING.md"
  git -C "$R" add -A
}

figure() { jq -r --arg f "$2" '.figures[] | select(.figure == $f) | .'"$3" <<< "$1"; }

@test "#3546 the real repo's five pins agree with their derivation" {
  run "$S" --repo "$REPO_ROOT" --check
  [ "$status" -eq 0 ] || { printf '%s\n' "$output" >&2; return 1; }
  [ "$(jq -r '.figures | map(.figure) | join(",")' <<< "$output")" = \
    'swept-files,instruction-site-files,distinct-stems,reference-mentions,titled-pointers' ]
  [ "$(jq -r '.ok' <<< "$output")" = true ]
  [ "$(jq -r '.written | length' <<< "$output")" -eq 0 ]
}

@test "#3546 --check on an agreeing fixture derives every figure and exits 0" {
  make_fixture
  run "$S" --repo "$R" --check
  [ "$status" -eq 0 ] || { printf '%s\n' "$output" >&2; return 1; }
  [ "$(figure "$output" swept-files derived)" -eq 2 ]
  [ "$(figure "$output" instruction-site-files derived)" -eq 1 ]
  [ "$(figure "$output" distinct-stems derived)" -eq 2 ]
  [ "$(figure "$output" reference-mentions derived)" -eq 3 ]
  [ "$(figure "$output" titled-pointers derived)" -eq 1 ]
  [ "$(figure "$output" swept-files file)" = tests/early-exit-reader-guard.bats ]
  [ "$(figure "$output" titled-pointers file)" = MAINTAINING.md ]
  # --repo defaults to the current directory
  cd "$R"
  run "$S" --check
  [ "$status" -eq 0 ]
  [ "$(jq -r '.ok' <<< "$output")" = true ]
}

@test "#3546 --check reports pinned against derived for each moved figure and exits 1" {
  make_fixture
  printf '#!/usr/bin/env bats\n' > "$R/tests/new-suite.bats"
  printf 'also reference/core.md\n' >> "$R/development/skills/resolve-issue/SKILL.md"
  printf 'and <work-dir>/carry-<R>.json\n' > "$R/docs/more.md"
  git -C "$R" add -A
  run "$S" --repo "$R" --check
  [ "$status" -eq 1 ]
  [ "$(jq -r '.ok' <<< "$output")" = false ]
  [ "$(figure "$output" swept-files pinned)" -eq 2 ]
  [ "$(figure "$output" swept-files derived)" -eq 3 ]
  [ "$(figure "$output" instruction-site-files pinned)" -eq 1 ]
  [ "$(figure "$output" instruction-site-files derived)" -eq 2 ]
  [ "$(figure "$output" distinct-stems derived)" -eq 3 ]
  [ "$(figure "$output" reference-mentions pinned)" -eq 3 ]
  [ "$(figure "$output" reference-mentions derived)" -eq 4 ]
  [ "$(figure "$output" titled-pointers derived)" -eq 1 ]
}

@test "#3546 --write rewrites every moved pin in place, and --check then agrees" {
  make_fixture
  printf '#!/usr/bin/env bats\n' > "$R/tests/new-suite.bats"
  printf 'also reference/core.md § The round protocol\n' >> "$R/development/skills/resolve-issue/SKILL.md"
  git -C "$R" add -A
  run "$S" --repo "$R" --write
  [ "$status" -eq 0 ] || { printf '%s\n' "$output" >&2; return 1; }
  [ "$(jq -r '.written | join(",")' <<< "$output")" = 'swept-files,reference-mentions,titled-pointers' ]
  [ "$(jq -r '.ok' <<< "$output")" = true ]
  grep -qx 'SWEPT_FILES=3' "$R/tests/early-exit-reader-guard.bats"
  grep -qF '4 reference mentions, of which 2 titled pointers' "$R/MAINTAINING.md"
  # the unmoved row is left byte-for-byte
  grep -qF '| 1 instruction-site files naming 2 distinct stems |' "$R/MAINTAINING.md"
  run "$S" --repo "$R" --check
  [ "$status" -eq 0 ]
}

@test "#3546 --figure limits the check to the named figures" {
  make_fixture
  printf '#!/usr/bin/env bats\n' > "$R/tests/new-suite.bats"
  git -C "$R" add -A
  run "$S" --repo "$R" --check --figure reference-mentions --figure titled-pointers
  [ "$status" -eq 0 ]
  [ "$(jq -r '.figures | map(.figure) | join(",")' <<< "$output")" = 'reference-mentions,titled-pointers' ]
  run "$S" --repo "$R" --check --figure swept-files
  [ "$status" -eq 1 ]
}

@test "#3546 --home-isolation names a suite without the HOME export, and --write leaves its setup alone" {
  make_fixture
  printf '#!/usr/bin/env bats\nsetup() {\n  S=emit-telemetry.zsh\n}\n' > "$R/tests/leaky.bats"
  printf '#!/usr/bin/env bats\nsetup() {\n  export HOME="$BATS_TEST_TMPDIR/home"\n  S=story-telemetry.zsh\n}\n' > "$R/tests/isolated.bats"
  git -C "$R" add -A
  run "$S" --repo "$R" --home-isolation
  [ "$status" -eq 0 ]
  [ "$output" = '["tests/leaky.bats"]' ]
  local before
  before="$(cat "$R/tests/leaky.bats")"
  run "$S" --repo "$R" --write
  [ "$status" -eq 0 ]
  [ "$(jq -r '.written | join(",")' <<< "$output")" = 'swept-files' ]
  [ "$(cat "$R/tests/leaky.bats")" = "$before" ]
  run "$S" --repo "$R" --home-isolation
  [ "$output" = '["tests/leaky.bats"]' ]
}

@test "#3546 --home-isolation reports a suite naming any one of the telemetry-writing scripts" {
  make_fixture
  local n
  for n in bootstrap-telemetry collect-telemetry emit-telemetry estimate-step maintenance-telemetry \
    narrate-estimate resolve-story-loop rollup-telemetry story-telemetry; do
    printf '#!/usr/bin/env bats\nsetup() { S=%s.zsh; }\n' "$n" > "$R/tests/leaky-$n.bats"
  done
  git -C "$R" add -A
  run "$S" --repo "$R" --home-isolation
  [ "$status" -eq 0 ]
  [ "$output" = '["tests/leaky-bootstrap-telemetry.bats","tests/leaky-collect-telemetry.bats","tests/leaky-emit-telemetry.bats","tests/leaky-estimate-step.bats","tests/leaky-maintenance-telemetry.bats","tests/leaky-narrate-estimate.bats","tests/leaky-resolve-story-loop.bats","tests/leaky-rollup-telemetry.bats","tests/leaky-story-telemetry.bats"]' ]
}

@test "#3546 --home-isolation on a repo whose suites are all isolated prints []" {
  make_fixture
  run "$S" --repo "$R" --home-isolation
  [ "$status" -eq 0 ]
  [ "$output" = '[]' ]
}

@test "#3546 --rows prints the rows the figures count" {
  make_fixture
  run "$S" --repo "$R" --rows artifact-sites
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf 'docs/guide.md\ttree-<N>.txt\ndocs/guide.md\tgate-<N>.json\ndocs/guide.md\ttree-<N>.txt')" ]
  run "$S" --repo "$R" --rows script-stems
  [ "$status" -eq 0 ]
  [ "$output" = 'tree-<N>.txt' ]
  run "$S" --repo "$R" --rows reference-mentions
  [ "$status" -eq 0 ]
  [ "$(printf '%s\n' "$output" | sed -n 1p)" = "$(printf 'development/skills/resolve-issue/SKILL.md\treference/core.md\tThe round protocol')" ]
  [ "$(printf '%s\n' "$output" | wc -l | tr -d ' ')" -eq 3 ]
}

@test "#3546 --normalise maps every round-token spelling of one artifact to one stem" {
  run "$S" --normalise <<'EOF'
$work_dir/tree-$(( round - 1 )).txt
<work-dir>/tree-$((R-1)).txt
"$work_dir"/tree-*.txt
${work_dir}/tree-$round.txt
<work-dir>/tree-<N>.txt.
EOF
  [ "$status" -eq 0 ]
  [ "$(printf '%s\n' "$output" | sort -u)" = 'tree-<N>.txt' ]
}

@test "#3546 a missing pin site is a runtime failure, exit 3" {
  make_fixture
  printf 'no rows here\n' > "$R/MAINTAINING.md"
  run "$S" --repo "$R" --check --figure distinct-stems
  [ "$status" -eq 3 ]
  contains "$output" "no pin for distinct-stems in MAINTAINING.md"
}

@test "#3546 a directory that is not a git work tree is exit 3" {
  mkdir -p "$BATS_TEST_TMPDIR/plain"
  run "$S" --repo "$BATS_TEST_TMPDIR/plain" --check
  [ "$status" -eq 3 ]
  contains "$output" "not a git work tree"
  run "$S" --repo "$BATS_TEST_TMPDIR/absent" --check
  [ "$status" -eq 3 ]
  contains "$output" "no such directory"
}

@test "#3546 usage errors exit 2" {
  run "$S"
  [ "$status" -eq 2 ]
  contains "$output" "one of --check, --write, --rows, --home-isolation, --normalise is required"
  run "$S" --check --write
  [ "$status" -eq 2 ]
  contains "$output" "only one of"
  run "$S" --check --figure nope
  [ "$status" -eq 2 ]
  contains "$output" "unknown figure: nope"
  run "$S" --rows artifact-sites --figure swept-files
  [ "$status" -eq 2 ]
  contains "$output" "--figure applies only to --check and --write"
  run "$S" --rows nope
  [ "$status" -eq 2 ]
  contains "$output" "unknown --rows kind: nope"
  run "$S" --check --bogus
  [ "$status" -eq 2 ]
  contains "$output" "unknown argument: --bogus"
  run "$S" --repo
  [ "$status" -eq 2 ]
  contains "$output" "--repo requires a value"
  run "$S" --rows
  [ "$status" -eq 2 ]
  contains "$output" "--rows requires a value"
  run "$S" --check --figure
  [ "$status" -eq 2 ]
  contains "$output" "--figure requires a value"
}
