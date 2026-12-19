#!/usr/bin/env bats
#
# A Feature's kinds of information (#3274, task 5 of #3269):
# product/scripts/check-feature-kinds.zsh checks that every kind a Feature
# names is an active kind of the product's protection-needs assessment, or that
# the Feature says explicitly it touches none (ARCHITECTURE.md, *A Feature's
# kinds and the product's rating*).
#
# Each test copies the invented scheme and assessment of
# tests/fixtures/product-protection/ into a plain directory, where the lookup
# finds them, and derives the variant it needs by editing the copy.

bats_require_minimum_version 1.5.0

load assertions

setup() {
  unset GIT_DIR GIT_WORK_TREE GIT_COMMON_DIR GIT_INDEX_FILE GITHUB_ACTIONS
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  S="$REPO_ROOT/product/scripts/check-feature-kinds.zsh"
  FIX="$REPO_ROOT/tests/fixtures/product-protection"
  T="$BATS_TEST_TMPDIR/repo"
  mkdir -p "$T/docs/product"
  cp "$FIX/valid.yaml" "$T/docs/product/protection-scheme.yaml"
  A="$T/docs/product/protection-needs.md"
  cp "$FIX/assessments/valid.md" "$A"
  cd "$T"
}

# derive <jq-filter> — edit the JSON block of the copied assessment
derive() {
  local b="$BATS_TEST_TMPDIR/block.json"
  awk '/^```json$/ { f = 1; next } f && /^```$/ { f = 0 } f' "$A" | jq "$1" > "$b"
  awk -v b="$b" '/^```json$/ { print; while ((getline l < b) > 0) print l; skip = 1; next }
                 skip && /^```$/ { skip = 0 } !skip' "$A" > "$A.new"
  mv "$A.new" "$A"
}

# git_t <args…> — git in the copied directory, with a throwaway identity
git_t() {
  git -C "$T" -c user.name=t -c user.email=t@example.invalid -c commit.gpgsign=false "$@"
}

# --- exit 0 and exit 1 -----------------------------------------------------------

@test "exit 0: active kinds of a valid, current assessment pass" {
  run --separate-stderr zsh "$S" --kinds K-1,K-3
  [ "$status" -eq 0 ]
  [ "$output" = "feature-kinds: known: K-1, K-3" ]
  [ -z "$stderr" ]
}

@test "exit 0: spaces around the ids and a repeated id are accepted" {
  run --separate-stderr zsh "$S" --kinds ' K-2 , K-2'
  [ "$status" -eq 0 ]
  [ "$output" = "feature-kinds: known: K-2" ]
}

@test "exit 0: --none says the Feature touches no kind of information" {
  run --separate-stderr zsh "$S" --none
  [ "$status" -eq 0 ]
  [ "$output" = "feature-kinds: none" ]
  [ -z "$stderr" ]
}

@test "exit 1: an unknown kind and a retired kind are each named" {
  run --separate-stderr zsh "$S" --kinds K-1,K-9,K-4
  [ "$status" -eq 1 ]
  [ -z "$output" ]
  [ "${#stderr_lines[@]}" -eq 3 ]
  starts_with "${stderr_lines[0]}" 'feature-kinds: unknown: K-9 is not a kind of '
  ends_with "${stderr_lines[0]}" '/docs/product/protection-needs.md'
  starts_with "${stderr_lines[1]}" 'feature-kinds: retired: K-4 is a retired kind of '
  lacks "$stderr" 'K-1 is'
  contains "${stderr_lines[2]}" 'run /product:assess-protection-needs'
}

@test "exit 1: a kind that was active and is now retired no longer passes" {
  derive '.kinds[2].status = "retired" | .changes[0].affects += ["K-3"]'
  run --separate-stderr zsh "$S" --kinds K-3
  [ "$status" -eq 1 ]
  contains "$stderr" 'feature-kinds: retired: K-3 is a retired kind of'
}

# --- exit 2: saying nothing, and other usage errors ------------------------------

@test "exit 2: neither --kinds nor --none is a usage error, since saying nothing is not allowed" {
  run --separate-stderr zsh "$S"
  [ "$status" -eq 2 ]
  [ -z "$output" ]
  contains "$stderr" 'saying nothing is not allowed'
  contains "$stderr" 'usage: check-feature-kinds.zsh (--kinds <K-1,K-2,…> | --none) [--repo <dir>]'
}

@test "exit 2: --kinds with --none, an empty value, an empty entry and an unknown flag" {
  run --separate-stderr zsh "$S" --kinds K-1 --none
  [ "$status" -eq 2 ]
  contains "$stderr" '--kinds and --none exclude each other'
  run --separate-stderr zsh "$S" --kinds ''
  [ "$status" -eq 2 ]
  contains "$stderr" '--kinds needs a value'
  run --separate-stderr zsh "$S" --kinds K-1,,K-2
  [ "$status" -eq 2 ]
  contains "$stderr" '--kinds holds an empty entry'
  run --separate-stderr zsh "$S" --kinds K-1 --kinds K-2
  [ "$status" -eq 2 ]
  contains "$stderr" '--kinds given more than once'
  run --separate-stderr zsh "$S" --none --bogus
  [ "$status" -eq 2 ]
  contains "$stderr" 'unknown argument: --bogus'
  run --separate-stderr zsh "$S" --none --repo "$T/missing"
  [ "$status" -eq 2 ]
  contains "$stderr" '--repo is not a directory'
}

@test "exit 2: an invalid scheme is no verdict on the Feature" {
  yq -i '.levels[2].id = "L2"' "$T/docs/product/protection-scheme.yaml"
  run --separate-stderr zsh "$S" --none
  [ "$status" -eq 2 ]
  contains "$stderr" 'could not be checked (exit 2)'
}

@test "exit 2: a lookup that fails internally is no verdict on the Feature, never no scheme" {
  local d="$BATS_TEST_TMPDIR/broken-lookup"
  mkdir -p "$d"
  cp "$S" "$REPO_ROOT/product/scripts/validate-protection-needs.zsh" "$d/"
  printf 'print -r -- "lookup broke" >&2\nexit 2\n' > "$d/resolve-product-doc.zsh"
  run --separate-stderr zsh "$d/check-feature-kinds.zsh" --none
  [ "$status" -eq 2 ]
  [ -z "$output" ]
  contains "$stderr" 'the scheme lookup failed (exit 2)'
}

@test "--help prints the usage and exits 0" {
  run --separate-stderr zsh "$S" --help
  [ "$status" -eq 0 ]
  [ "$output" = "usage: check-feature-kinds.zsh (--kinds <K-1,K-2,…> | --none) [--repo <dir>]" ]
}

# --- exits 3 to 7: what the lookup and the validator found -------------------------

@test "exit 3: no scheme found, so the check is inactive" {
  rm "$T/docs/product/protection-scheme.yaml"
  run --separate-stderr zsh "$S" --kinds K-1
  [ "$status" -eq 3 ]
  [ -z "$output" ]
  starts_with "$stderr" 'feature-kinds: no scheme: '
}

@test "exit 3: neither a scheme nor an assessment is no scheme, never no assessment" {
  rm "$T/docs/product/protection-scheme.yaml" "$A"
  run --separate-stderr zsh "$S" --kinds K-1
  [ "$status" -eq 3 ]
  starts_with "$stderr" 'feature-kinds: no scheme: '
  run --separate-stderr zsh "$S" --none
  [ "$status" -eq 3 ]
  starts_with "$stderr" 'feature-kinds: no scheme: '
}

@test "exit 4: a declared submodule that is not initialised names the fix, and is never no scheme" {
  rm "$T/docs/product/protection-scheme.yaml"
  printf '[submodule "policy"]\n\tpath = policy\n\turl = https://example.invalid/policy.git\n' > "$T/.gitmodules"
  mkdir "$T/policy"
  run --separate-stderr zsh "$S" --kinds K-1
  [ "$status" -eq 4 ]
  contains "$stderr" 'git submodule update --init'
}

@test "exit 4: an uninitialised submodule that could hold the assessment names the fix" {
  rm "$A"
  printf '[submodule "product"]\n\tpath = product\n\turl = https://example.invalid/product.git\n' > "$T/.gitmodules"
  mkdir "$T/product"
  run --separate-stderr zsh "$S" --none
  [ "$status" -eq 4 ]
  contains "$stderr" 'the assessment cannot be looked up'
  contains "$stderr" 'git submodule update --init'
}

@test "exit 5: no assessment found sends the human to /product:assess-protection-needs" {
  rm "$A"
  run --separate-stderr zsh "$S" --kinds K-1
  [ "$status" -eq 5 ]
  starts_with "$stderr" 'feature-kinds: no assessment: '
  contains "$stderr" '/product:assess-protection-needs'
  # --none needs the assessment too
  run --separate-stderr zsh "$S" --none
  [ "$status" -eq 5 ]
}

@test "exit 6: an assessment rated on another scheme version is stale" {
  git_t init -q
  git_t add docs/product/protection-scheme.yaml
  git_t commit -q -m scheme
  run --separate-stderr zsh "$S" --kinds K-1
  [ "$status" -eq 6 ]
  starts_with "$stderr" 'feature-kinds: stale assessment: '
  contains "$stderr" 'protection-needs: stale: the assessment records scheme version null'
}

@test "exit 7: a level edited in the prose with the block not regenerated is an invalid assessment" {
  sed 's/^- Uptime: Serious (L2), the highest level of any kind\.$/- Uptime: Severe (L3)./' "$A" > "$A.new"
  mv "$A.new" "$A"
  run --separate-stderr zsh "$S" --kinds K-1
  [ "$status" -eq 7 ]
  starts_with "$stderr" 'feature-kinds: invalid assessment: '
  contains "$stderr" 'protection-needs: stale-prose: '
}

@test "the scheme and the assessment found in a linked submodule are used, and --repo names the repo" {
  mkdir -p "$BATS_TEST_TMPDIR/elsewhere"
  rm "$T/docs/product/protection-scheme.yaml" "$A"
  printf '[submodule "policy"]\n\tpath = policy\n\turl = https://example.invalid/policy.git\n' > "$T/.gitmodules"
  mkdir -p "$T/policy/docs/product"
  cp "$FIX/valid.yaml" "$T/policy/docs/product/protection-scheme.yaml"
  cp "$FIX/assessments/valid.md" "$T/policy/docs/product/protection-needs.md"
  cd "$BATS_TEST_TMPDIR/elsewhere"
  run --separate-stderr zsh "$S" --kinds K-2 --repo "$T"
  [ "$status" -eq 0 ]
  [ "$output" = "feature-kinds: known: K-2" ]
}

@test "the kinds are read from the block after the prose, not from a json fence inside it" {
  awk '{ print } $0 == "## Scope" { print ""; print "```json"; print "{\"kinds\": [{\"id\": \"K-9\", \"status\": \"active\"}]}"; print "```" }' \
    "$A" > "$A.new" && mv "$A.new" "$A"
  local h
  h="$(awk '/<!-- protection-needs:prose:start -->/ { f = 1; next } /<!-- protection-needs:prose:end -->/ { f = 0 } f' "$A" \
    | zsh "$REPO_ROOT/product/scripts/prose-hash.zsh")"
  sed "s/73028f32a426bb5e4bf44c107f37eb6bf49c24184618100eb2510bf85c75f496/$h/" "$A" > "$A.new" && mv "$A.new" "$A"
  run --separate-stderr zsh "$REPO_ROOT/product/scripts/validate-protection-needs.zsh" "$A"
  [ "$status" -eq 0 ]
  run --separate-stderr zsh "$S" --kinds K-9
  [ "$status" -eq 1 ]
  contains "$stderr" 'feature-kinds: unknown: K-9'
}
