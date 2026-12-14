#!/usr/bin/env bats
#
# The Defined check (#3599, task 2 of #3199): product/scripts/feature-defined.zsh
# answers whether a Feature is Defined — a valid, gated, hash-matching
# definition with verdict `defined` on the default branch — reading the ref
# with git, never the working tree (ARCHITECTURE.md, *The gate and Defined*).
#
# setup() builds a throwaway git repo from the invented Courtside fixtures of
# the validator's tests, stamps the definition `defined` with the real stamp
# script, commits it and points refs/remotes/origin/HEAD at that commit, so the
# check's default ref sees a merged definition. Each test then derives the case
# it needs and lands it on the default branch with `land`.

bats_require_minimum_version 1.5.0

load assertions

setup() {
  unset GIT_DIR GIT_WORK_TREE GIT_COMMON_DIR GIT_INDEX_FILE GITHUB_ACTIONS
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  P="$REPO_ROOT/product/scripts"
  S="$P/feature-defined.zsh"
  STAMP="$P/stamp-definition-gate.zsh"
  FIX="$REPO_ROOT/tests/fixtures/product-feature-definition"
  R="$BATS_TEST_TMPDIR/repo"
  REL="docs/product/features/12/definition.md"
  D="$R/$REL"
  mkdir -p "${D%/*}"
  cp "$FIX/charter.md" "$R/docs/product/charter.md"
  cp "$FIX/personas.md" "$R/docs/personas.md"
  cp "$FIX/definition.md" "$D"
  git -C "$R" init -q -b main
  git -C "$R" config user.name t
  git -C "$R" config user.email t@example.invalid
  printf '{"verdict":"defined","findings":[],"summary":"Ready."}\n' > "$BATS_TEST_TMPDIR/defined.json"
  printf '{"verdict":"needs-work","findings":[{"check":"measure","detail":"NF-1"}],"summary":"No."}\n' \
    > "$BATS_TEST_TMPDIR/needs-work.json"
}

# stamp <defined|needs-work> — the real stamp, on the working-tree definition
stamp() { zsh "$STAMP" --file "$D" --verdict-file "$BATS_TEST_TMPDIR/$1.json" >/dev/null; }

# land — commit the working tree and make that commit the remote's default branch
land() {
  git -C "$R" add -A
  git -C "$R" commit -q --allow-empty -m land
  git -C "$R" update-ref refs/remotes/origin/main HEAD
  git -C "$R" symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/main
}

block() { awk '/^```json$/ { f = 1; next } f && /^```$/ { exit } f' "$1"; }

# edit_block <jq-filter> — rewrite the definition's json block through jq
edit_block() {
  local b="$BATS_TEST_TMPDIR/block.json" out="$BATS_TEST_TMPDIR/definition.out"
  block "$D" | jq "$1" > "$b"
  awk -v bf="$b" '
    /^```json$/ && !done { print; while ((getline l < bf) > 0) print l; skip = 1; done = 1; next }
    skip && /^```$/ { skip = 0 }
    !skip' "$D" > "$out"
  mv "$out" "$D"
}

# edit_prose — change AC-3's prose line; the definition is then stale-prose
edit_prose() {
  sed 's/^- \*\*AC-3\*\* A member cannot free a court another member holds\.$/- **AC-3** A member cannot free any court another member holds./' \
    "$D" > "$D.new"
  run cmp -s "$D" "$D.new"
  [ "$status" -ne 0 ]
  mv "$D.new" "$D"
}

# regenerate — re-hash the prose into provenance.prose_sha256, as the definer
# does when it rewrites the block; the gate section is left as it was
regenerate() {
  local h
  h="$(awk '/^<!-- feature-definition:prose:end -->$/ { exit } f { print } /^<!-- feature-definition:prose:start -->$/ { f = 1 }' "$D" \
    | zsh "$P/prose-hash.zsh")"
  edit_block ".provenance.prose_sha256 = \"$h\""
}

# not_defined <reason> — the last run exited 1 with that reason
not_defined() {
  [ "$status" -eq 1 ]
  [ "$output" = "{\"defined\":false,\"reason\":\"$1\"}" ]
}

@test "a merged, gated, hash-matching definition with verdict defined is Defined" {
  stamp defined
  land
  local sha
  sha="$(block "$D" | jq -r '.gate.sha256')"
  run --separate-stderr zsh "$S" --repo-dir "$R" --issue 12
  [ "$status" -eq 0 ]
  [ -z "$stderr" ]
  [ "$output" = "{\"defined\":true,\"path\":\"$REL\",\"sha256\":\"$sha\"}" ]
}

@test "a definition present only in the working tree is missing" {
  rm -f "$D"
  land
  cp "$FIX/definition.md" "$D"
  stamp defined
  run --separate-stderr zsh "$S" --repo-dir "$R" --issue 12
  not_defined missing
}

@test "a definition committed on a branch but not on the default branch is missing; --ref reads the branch" {
  rm -f "$D"
  land
  git -C "$R" checkout -q -b feature
  cp "$FIX/definition.md" "$D"
  stamp defined
  git -C "$R" add -A
  git -C "$R" commit -q -m branch
  run --separate-stderr zsh "$S" --repo-dir "$R" --issue 12
  not_defined missing
  run --separate-stderr zsh "$S" --repo-dir "$R" --issue 12 --ref feature
  [ "$status" -eq 0 ]
}

@test "the working tree is never read: an edit on disk does not change the answer" {
  stamp defined
  land
  edit_block '.gate = null'
  run --separate-stderr zsh "$S" --repo-dir "$R" --issue 12
  [ "$status" -eq 0 ]
  local sha
  sha="$(git -C "$R" show "HEAD:$REL" | block /dev/stdin | jq -r '.gate.sha256')"
  rm -f "$D" "$R/docs/product/charter.md" "$R/docs/personas.md"
  run --separate-stderr zsh "$S" --repo-dir "$R" --issue 12
  [ "$status" -eq 0 ]
  [ "$output" = "{\"defined\":true,\"path\":\"$REL\",\"sha256\":\"$sha\"}" ]
}

@test "an invalid definition is invalid, with the validator's violations on stderr" {
  stamp defined
  edit_prose
  land
  run --separate-stderr zsh "$S" --repo-dir "$R" --issue 12
  not_defined invalid
  contains "$stderr" 'feature-definition: stale-prose:'
}

@test "a definition whose gate is null is not-gated" {
  edit_block '.gate = null'
  land
  run --separate-stderr zsh "$S" --repo-dir "$R" --issue 12
  not_defined not-gated
}

@test "a definition stamped needs-work is needs-work" {
  stamp needs-work
  land
  run --separate-stderr zsh "$S" --repo-dir "$R" --issue 12
  not_defined needs-work
}

@test "prose edited after stamping, with the block regenerated, is stale-gate" {
  stamp defined
  edit_prose
  regenerate
  land
  run --separate-stderr zsh "$P/validate-feature-definition.zsh" "$D"
  [ "$status" -eq 0 ]
  run --separate-stderr zsh "$S" --repo-dir "$R" --issue 12
  not_defined stale-gate
}

@test "a block field edited after stamping is stale-gate" {
  stamp defined
  edit_block '.acceptance_criteria[0].text = "A member can free any court."'
  land
  run --separate-stderr zsh "$S" --repo-dir "$R" --issue 12
  not_defined stale-gate
}

@test "a stale needs-work gate is stale-gate: the hash is checked before the verdict" {
  stamp needs-work
  edit_block '.title = "Free a held court today"'
  land
  run --separate-stderr zsh "$S" --repo-dir "$R" --issue 12
  not_defined stale-gate
}

@test "the fixture's own illustrative gate digest is stale-gate" {
  land
  run --separate-stderr zsh "$S" --repo-dir "$R" --issue 12
  not_defined stale-gate
}

@test "a charter and persona registry in a linked submodule are read at the pinned commit" {
  local sub="$BATS_TEST_TMPDIR/docs-src"
  mkdir -p "$sub/docs/product"
  git -C "$sub" init -q -b main
  mv "$R/docs/product/charter.md" "$sub/docs/product/charter.md"
  mv "$R/docs/personas.md" "$sub/docs/personas.md"
  git -C "$sub" add -A
  git -C "$sub" -c user.name=t -c user.email=t@example.invalid commit -q -m docs
  git -C "$R" -c protocol.file.allow=always submodule add -q "$sub" product-docs
  stamp defined
  land
  run --separate-stderr zsh "$S" --repo-dir "$R" --issue 12
  [ "$status" -eq 0 ]
  # a charter commit in the submodule that the superproject does not pin is not read
  git -C "$R/product-docs" rm -q docs/product/charter.md
  git -C "$R/product-docs" -c user.name=t -c user.email=t@example.invalid commit -q -m drop
  run --separate-stderr zsh "$S" --repo-dir "$R" --issue 12
  [ "$status" -eq 0 ]
}

@test "a submodule declared first that holds neither document is walked past to the one that holds both" {
  local code="$BATS_TEST_TMPDIR/code-src" docs="$BATS_TEST_TMPDIR/docs-src"
  mkdir -p "$code" "$docs/docs/product"
  git -C "$code" init -q -b main
  printf 'code\n' > "$code/README"
  git -C "$code" add -A
  git -C "$code" -c user.name=t -c user.email=t@example.invalid commit -q -m code
  git -C "$docs" init -q -b main
  mv "$R/docs/product/charter.md" "$docs/docs/product/charter.md"
  mv "$R/docs/personas.md" "$docs/docs/personas.md"
  git -C "$docs" add -A
  git -C "$docs" -c user.name=t -c user.email=t@example.invalid commit -q -m docs
  git -C "$R" -c protocol.file.allow=always submodule add -q "$code" vendor-code
  git -C "$R" -c protocol.file.allow=always submodule add -q "$docs" product-docs
  [ "$(git config -f "$R/.gitmodules" --get-regexp '^submodule\..*\.path$' | sed 's/^[^ ]* //' | head -1)" = vendor-code ]
  stamp defined
  land
  local sha
  sha="$(block "$D" | jq -r '.gate.sha256')"
  run --separate-stderr zsh "$S" --repo-dir "$R" --issue 12
  [ "$status" -eq 0 ]
  [ -z "$stderr" ]
  [ "$output" = "{\"defined\":true,\"path\":\"$REL\",\"sha256\":\"$sha\"}" ]
}

@test "a submodule with no local checkout exits 3" {
  local sub="$BATS_TEST_TMPDIR/docs-src"
  mkdir -p "$sub/docs/product"
  git -C "$sub" init -q -b main
  mv "$R/docs/product/charter.md" "$sub/docs/product/charter.md"
  mv "$R/docs/personas.md" "$sub/docs/personas.md"
  git -C "$sub" add -A
  git -C "$sub" -c user.name=t -c user.email=t@example.invalid commit -q -m docs
  git -C "$R" -c protocol.file.allow=always submodule add -q "$sub" product-docs
  stamp defined
  land
  git -C "$R" submodule deinit -q -f product-docs
  run --separate-stderr zsh "$S" --repo-dir "$R" --issue 12
  [ "$status" -eq 3 ]
  [ -z "$output" ]
  contains "$stderr" 'the submodule product-docs has no local checkout'
}

@test "a submodule with no local checkout is not read when the repo carries both documents itself" {
  local sub="$BATS_TEST_TMPDIR/code-src"
  mkdir -p "$sub"
  git -C "$sub" init -q -b main
  git -C "$sub" -c user.name=t -c user.email=t@example.invalid commit -q --allow-empty -m code
  git -C "$R" -c protocol.file.allow=always submodule add -q "$sub" vendor-code
  stamp defined
  land
  git -C "$R" submodule deinit -q -f vendor-code
  run --separate-stderr zsh "$S" --repo-dir "$R" --issue 12
  [ "$status" -eq 0 ]
  [ -z "$stderr" ]
}

@test "a ref that does not resolve, or a repo-dir that is no git repository, exits 3" {
  stamp defined
  git -C "$R" add -A
  git -C "$R" commit -q -m local
  run --separate-stderr zsh "$S" --repo-dir "$R" --issue 12
  [ "$status" -eq 3 ]
  [ -z "$output" ]
  contains "$stderr" 'the ref origin/HEAD does not resolve to a commit'
  run --separate-stderr zsh "$S" --repo-dir "$R" --issue 12 --ref no-such-branch
  [ "$status" -eq 3 ]
  contains "$stderr" 'the ref no-such-branch does not resolve to a commit'
  mkdir -p "$BATS_TEST_TMPDIR/plain"
  run --separate-stderr env GIT_CEILING_DIRECTORIES="$BATS_TEST_TMPDIR" \
    zsh "$S" --repo-dir "$BATS_TEST_TMPDIR/plain" --issue 12
  [ "$status" -eq 3 ]
  contains "$stderr" 'not a git repository'
  run --separate-stderr zsh "$S" --repo-dir "$BATS_TEST_TMPDIR/none" --issue 12
  [ "$status" -eq 3 ]
  contains "$stderr" 'not a directory'
}

@test "usage errors exit 2" {
  run --separate-stderr zsh "$S" --issue 12
  [ "$status" -eq 2 ]
  contains "$stderr" '--repo-dir is required'
  local bad
  for bad in 0 012 -3 12a ''; do
    run --separate-stderr zsh "$S" --repo-dir "$R" --issue "$bad"
    [ "$status" -eq 2 ]
  done
  run --separate-stderr zsh "$S" --repo-dir "$R"
  [ "$status" -eq 2 ]
  contains "$stderr" '--issue must be a positive integer'
  run --separate-stderr zsh "$S" --repo-dir "$R" --issue 12 --ref --all
  [ "$status" -eq 2 ]
  contains "$stderr" '--ref must not start with -'
  run --separate-stderr zsh "$S" --repo-dir "$R" --issue 12 --verbose
  [ "$status" -eq 2 ]
  contains "$stderr" 'unknown argument: --verbose'
  run --separate-stderr zsh "$S" --repo-dir
  [ "$status" -eq 2 ]
  contains "$stderr" '--repo-dir needs a value'
}

@test "the check leaves no scratch tree behind" {
  stamp defined
  land
  mkdir -p "$BATS_TEST_TMPDIR/tmp"
  run --separate-stderr env TMPDIR="$BATS_TEST_TMPDIR/tmp" zsh "$S" --repo-dir "$R" --issue 12
  [ "$status" -eq 0 ]
  run ls -A "$BATS_TEST_TMPDIR/tmp"
  [ -z "$output" ]
}

@test "--help prints the usage line on stdout and exits 0" {
  run --separate-stderr zsh "$S" --help
  [ "$status" -eq 0 ]
  [ "$output" = "usage: feature-defined.zsh --repo-dir <dir> --issue <N> [--ref <ref>]" ]
}
