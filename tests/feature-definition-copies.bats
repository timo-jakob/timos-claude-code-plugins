#!/usr/bin/env bats
#
# development reads a Feature definition through byte-identical copies of the
# product scripts (#3601, task 4 of epic #3199): `product` and `development`
# each work with the other not installed, so the technical stage
# (refine-issue's reference/technical-stage.md) and the story-readiness gate
# run development/scripts/product/feature-defined.zsh, never product's.
#
# The cmp pin is here for the two scripts the technical stage names; the full
# copy set is pinned by tests/bootstrap-create-board.bats (#3622). The
# behavioural tests run the development copy against a throwaway git repo built
# from the invented Courtside fixtures, as tests/product-feature-defined.bats
# does with product's.

bats_require_minimum_version 1.5.0

load assertions

setup() {
  unset GIT_DIR GIT_WORK_TREE GIT_COMMON_DIR GIT_INDEX_FILE GITHUB_ACTIONS
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  DEV="$REPO_ROOT/development/scripts/product"
  PROD="$REPO_ROOT/product/scripts"
  FIX="$REPO_ROOT/tests/fixtures/product-feature-definition"
  R="$BATS_TEST_TMPDIR/repo"
  D="$R/docs/product/features/12/definition.md"
  mkdir -p "${D%/*}"
  cp "$FIX/charter.md" "$R/docs/product/charter.md"
  cp "$FIX/personas.md" "$R/docs/personas.md"
  git -C "$R" init -q -b main
  git -C "$R" config user.name t
  git -C "$R" config user.email t@example.invalid
  printf '{"verdict":"defined","findings":[],"summary":"Ready."}\n' > "$BATS_TEST_TMPDIR/defined.json"
}

# land — commit the working tree and make it the remote's default branch
land() {
  git -C "$R" add -A
  git -C "$R" commit -q --allow-empty -m land
  git -C "$R" update-ref refs/remotes/origin/main HEAD
  git -C "$R" symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/main
}

@test "the copies the technical stage reads are byte-identical to product's" {
  local f
  for f in feature-defined validate-feature-definition; do
    [ -x "$DEV/$f.zsh" ]
    cmp "$DEV/$f.zsh" "$PROD/$f.zsh"
  done
}

@test "the development copy reports a Defined Feature exactly as product's does" {
  cp "$FIX/definition.md" "$D"
  zsh "$PROD/stamp-definition-gate.zsh" --file "$D" --verdict-file "$BATS_TEST_TMPDIR/defined.json" >/dev/null
  land
  run --separate-stderr zsh "$DEV/feature-defined.zsh" --repo-dir "$R" --issue 12
  [ "$status" -eq 0 ]
  local dev="$output"
  [ "$(jq -r '.defined' <<<"$dev")" = "true" ]
  [ "$(jq -r '.path' <<<"$dev")" = "docs/product/features/12/definition.md" ]
  run --separate-stderr zsh "$PROD/feature-defined.zsh" --repo-dir "$R" --issue 12
  [ "$status" -eq 0 ]
  [ "$output" = "$dev" ]
}

@test "the development copy finds no definition for a Feature that has none: not Defined, missing" {
  land
  run --separate-stderr zsh "$DEV/feature-defined.zsh" --repo-dir "$R" --issue 12
  [ "$status" -eq 1 ]
  [ "$output" = '{"defined":false,"reason":"missing"}' ]
}

@test "a definition only in the working tree is not Defined for the development copy either" {
  land
  cp "$FIX/definition.md" "$D"
  zsh "$PROD/stamp-definition-gate.zsh" --file "$D" --verdict-file "$BATS_TEST_TMPDIR/defined.json" >/dev/null
  run --separate-stderr zsh "$DEV/feature-defined.zsh" --repo-dir "$R" --issue 12
  [ "$status" -eq 1 ]
  [ "$output" = '{"defined":false,"reason":"missing"}' ]
}

@test "the technical stage and the gate name development's copy, never product's" {
  local t g
  t="$(cat "$REPO_ROOT/development/skills/refine-issue/reference/technical-stage.md")"
  g="$(cat "$REPO_ROOT/development/agents/story-readiness.md")"
  contains "$t" '../../scripts/product/feature-defined.zsh'
  contains "$g" 'development/scripts/product/feature-defined.zsh'
  lacks "$t" 'product/scripts/'
  lacks "$g" 'product/scripts/'
}
