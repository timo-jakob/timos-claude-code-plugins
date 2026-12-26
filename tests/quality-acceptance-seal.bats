#!/usr/bin/env bats
#
# quality/scripts/acceptance-seal.zsh — the seal on a repo's acceptance tests
# (#3831, child 1 of epic #3830). ARCHITECTURE.md's *Acceptance seal contract
# (`acceptance-seal/v1`)* states the contract; tests/acceptance-seal-contract.bats
# pins its sentences, and this suite runs the script.
#
# Every case works on a fixture repo built in setup(): an invented order-export
# product whose default branch has adopted quality, which means it carries
# tests/acceptance/SEALED.json with nothing sealed yet. `$OUT` stands for the
# directory the quality agent writes its tests into, and `$LEDGER` for the seal
# ledger in a run's durable folder.
#
# Each rule the check reports is asserted by its exact stderr line, since the
# rule name and the path are what a caller reads, and the cases that must be
# refused are each paired with the accepted twin that differs in one fact.

bats_require_minimum_version 1.5.0

load assertions

setup() {
  # a git hook or `rebase --exec` exports these, and `git -C` does not override
  # them: the fixture repo's init/add would land in the REAL index
  unset GIT_DIR GIT_WORK_TREE GIT_COMMON_DIR GIT_INDEX_FILE GITHUB_ACTIONS
  export HOME="$BATS_TEST_TMPDIR/home"
  mkdir -p "$HOME"
  printf '[user]\n\tname = Fixture\n\temail = fixture@example.invalid\n[commit]\n\tgpgsign = false\n' > "$HOME/.gitconfig"
  printf '[init]\n\tdefaultBranch = main\n' >> "$HOME/.gitconfig"
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  S="$REPO_ROOT/quality/scripts/acceptance-seal.zsh"
  ZSH="$(command -v zsh)"
  R="$BATS_TEST_TMPDIR/repo"
  T="$R/tests/acceptance"
  M="$T/SEALED.json"
  OUT="$BATS_TEST_TMPDIR/bundle/out"
  LEDGER="$BATS_TEST_TMPDIR/durable/seal-ledger.jsonl"
  BODY="$BATS_TEST_TMPDIR/pr-body.md"
  mkdir -p "$T" "$OUT" "$BATS_TEST_TMPDIR/durable"
  git -C "$R" init -q
  printf '{"schema":"acceptance-seal/v1","files":{}}\n' > "$M"
  printf '# order export\n' > "$R/README.md"
  commit "adopt quality"
  BASE="$(git -C "$R" rev-parse HEAD)"
  EXPORT="cli/export-orders.bats"
}

commit() {
  git -C "$R" add -A
  git -C "$R" commit -q -m "$1"
}

# author <path> <text> — the quality agent writes one test into its out directory
author() {
  mkdir -p "$OUT/$(dirname "$1")"
  printf '%s\n' "$2" > "$OUT/$1"
}

seal() {
  run --separate-stderr zsh "$S" seal --repo "$R" --story "${STORY-412}" --from "$OUT" --ledger "$LEDGER" \
    --verdict "${VERDICT:-written}" "$@"
}

check() {
  run --separate-stderr zsh "$S" check --repo "$R" "$@"
}

run_check() {
  check --base "$BASE" --ledger "$LEDGER"
}

approval() {
  run --separate-stderr zsh "$S" approval --repo "$R" --base "$BASE" --body-file "$BODY" "$@"
}

sha() {
  if command -v shasum >/dev/null 2>&1; then
    shasum -a 256 < "$1" | awk '{ print $1 }'
  else
    sha256sum < "$1" | awk '{ print $1 }'
  fi
}

# One sealed test on the base: the state every "an entry that exists on the
# base" case starts from. Leaves an empty ledger and an empty out directory, as
# a new run finds them.
sealed_on_base() {
  author "$EXPORT" '# exports one row per order'
  seal
  [ "$status" -eq 0 ]
  commit "story 412: export orders"
  BASE="$(git -C "$R" rev-parse HEAD)"
  rm -rf "$OUT" "$LEDGER"
  mkdir -p "$OUT"
}

# Edit a sealed test and its manifest hash by hand, so the two agree.
hand_edit() {
  printf '# exports nothing at all\n' > "$T/$EXPORT"
  jq --arg p "$EXPORT" --arg h "$(sha "$T/$EXPORT")" '.files[$p].sha256 = $h' "$M" > "$M.new"
  mv "$M.new" "$M"
}

# A PATH holding only the tools named in $@.
path_with() {
  local bin="$BATS_TEST_TMPDIR/bin-$RANDOM" tool
  mkdir -p "$bin"
  for tool in "$@"; do
    ln -s "$(command -v "$tool")" "$bin/$tool"
  done
  printf '%s' "$bin"
}

# ---- seal -------------------------------------------------------------------

@test "seal copies the test, lists it with its hash and story, and the check is intact" {
  author "$EXPORT" '# exports one row per order'
  seal
  [ "$status" -eq 0 ]
  [ "$output" = "acceptance-seal: sealed: 1 added, 0 changed, 0 removed" ]
  [ -z "$stderr" ]
  cmp "$OUT/$EXPORT" "$T/$EXPORT"
  [ "$(jq -r '.schema' "$M")" = "acceptance-seal/v1" ]
  [ "$(jq -c --arg p "$EXPORT" '.files[$p]' "$M")" = "{\"sha256\":\"$(sha "$T/$EXPORT")\",\"story\":412}" ]
  check
  [ "$status" -eq 0 ]
  [ "$output" = "acceptance-seal: intact" ]
  [ -z "$stderr" ]
}

@test "seal appends one ledger line per added entry, with every field of the contract" {
  author "$EXPORT" '# exports one row per order'
  seal
  [ "$status" -eq 0 ]
  [ "$(wc -l < "$LEDGER" | tr -d ' ')" = "1" ]
  [ "$(jq -c 'del(.ts)' "$LEDGER")" = "{\"story\":412,\"path\":\"$EXPORT\",\"change\":\"added\",\"sha256\":\"$(sha "$T/$EXPORT")\",\"verdict\":\"written\"}" ]
  matches "$(jq -r '.ts' "$LEDGER")" '^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$'
}

@test "seal writes the manifest's file keys sorted, whatever order they were sealed in" {
  author "web/checkout.spec.ts" '// pays by invoice'
  seal
  [ "$status" -eq 0 ]
  rm -rf "$OUT"
  author "$EXPORT" '# exports one row per order'
  author "api/orders.hurl" 'GET /orders'
  seal
  [ "$status" -eq 0 ]
  [ "$output" = "acceptance-seal: sealed: 2 added, 0 changed, 0 removed" ]
  [ "$(jq -r '.files | keys_unsorted | join(" ")' "$M")" = "api/orders.hurl $EXPORT web/checkout.spec.ts" ]
  [ "$(jq -r 'keys_unsorted | join(" ")' "$M")" = "schema files" ]
}

@test "sealing a file again unchanged writes no ledger line and keeps its entry" {
  author "$EXPORT" '# exports one row per order'
  seal
  [ "$status" -eq 0 ]
  cp "$M" "$BATS_TEST_TMPDIR/before.json"
  STORY=520 seal
  [ "$status" -eq 0 ]
  [ "$output" = "acceptance-seal: sealed: 0 added, 0 changed, 0 removed" ]
  [ "$(wc -l < "$LEDGER" | tr -d ' ')" = "1" ]
  cmp "$M" "$BATS_TEST_TMPDIR/before.json"
}

@test "sealing a rewritten test records changed, the new hash, the new story and the verdict" {
  author "$EXPORT" '# exports one row per order'
  seal
  [ "$status" -eq 0 ]
  author "$EXPORT" '# exports one row per order line'
  STORY=520 VERDICT=corrected seal
  [ "$status" -eq 0 ]
  [ "$output" = "acceptance-seal: sealed: 0 added, 1 changed, 0 removed" ]
  [ "$(jq -c --arg p "$EXPORT" '.files[$p]' "$M")" = "{\"sha256\":\"$(sha "$OUT/$EXPORT")\",\"story\":520}" ]
  [ "$(tail -n 1 "$LEDGER" | jq -r '[.change, .verdict, (.story | tostring), .sha256] | join(" ")')" = "changed corrected 520 $(sha "$OUT/$EXPORT")" ]
  check
  [ "$status" -eq 0 ]
}

@test "seal --remove deletes a sealed test, drops its entry and records removed with a null hash" {
  author "$EXPORT" '# exports one row per order'
  author "web/checkout.spec.ts" '// pays by invoice'
  seal
  [ "$status" -eq 0 ]
  rm -rf "$OUT"
  mkdir -p "$OUT"
  STORY=520 seal --remove "$EXPORT"
  [ "$status" -eq 0 ]
  [ "$output" = "acceptance-seal: sealed: 0 added, 0 changed, 1 removed" ]
  [ ! -e "$T/$EXPORT" ]
  [ "$(jq -r '.files | keys | join(" ")' "$M")" = "web/checkout.spec.ts" ]
  [ "$(tail -n 1 "$LEDGER" | jq -c 'del(.ts)')" = "{\"story\":520,\"path\":\"$EXPORT\",\"change\":\"removed\",\"sha256\":null,\"verdict\":\"written\"}" ]
  check
  [ "$status" -eq 0 ]
}

@test "seal --remove on a test the manifest never listed deletes it and writes no ledger line" {
  mkdir -p "$T/cli"
  printf '# written before adoption\n' > "$T/cli/legacy.bats"
  seal --remove "cli/legacy.bats"
  [ "$status" -eq 0 ]
  [ "$output" = "acceptance-seal: sealed: 0 added, 0 changed, 0 removed" ]
  [ ! -e "$T/cli/legacy.bats" ]
  [ ! -s "$LEDGER" ]
}

@test "seal --remove on a path that is neither sealed nor present is a runtime error" {
  author "$EXPORT" '# exports one row per order'
  seal --remove "cli/never-existed.bats"
  [ "$status" -eq 3 ]
  [ -z "$output" ]
  contains "$stderr" "acceptance-seal: cannot remove, neither sealed nor present: cli/never-existed.bats"
  [ ! -e "$T/$EXPORT" ]
}

@test "seal refuses a path it is asked both to seal and to remove" {
  author "$EXPORT" '# exports one row per order'
  seal --remove "$EXPORT"
  [ "$status" -eq 3 ]
  contains "$stderr" "acceptance-seal: cannot both seal and remove: $EXPORT"
  [ ! -e "$T/$EXPORT" ]
}

@test "seal in a checkout with no manifest exits 4 and copies nothing" {
  rm "$M"
  author "$EXPORT" '# exports one row per order'
  seal
  [ "$status" -eq 4 ]
  [ -z "$output" ]
  contains "$stderr" "acceptance-seal: no manifest: "
  [ ! -e "$T/$EXPORT" ]
  [ ! -e "$M" ]
}

@test "seal with nothing to seal and nothing to remove is a runtime error" {
  seal
  [ "$status" -eq 3 ]
  contains "$stderr" "acceptance-seal: nothing to seal: "
  [ ! -s "$LEDGER" ]
}

@test "seal refuses a --from that is no directory" {
  rm -rf "$OUT"
  seal
  [ "$status" -eq 3 ]
  contains "$stderr" "acceptance-seal: not a directory: $OUT"
}

@test "seal never takes a manifest from --from: only seal writes SEALED.json" {
  author "$EXPORT" '# exports one row per order'
  printf '{"schema":"acceptance-seal/v1","files":{"forged.bats":{"sha256":"0","story":1}}}\n' > "$OUT/SEALED.json"
  cp "$M" "$BATS_TEST_TMPDIR/before.json"
  seal
  [ "$status" -eq 3 ]
  contains "$stderr" "acceptance-seal: cannot seal this path: SEALED.json"
  cmp "$M" "$BATS_TEST_TMPDIR/before.json"
  [ ! -e "$T/$EXPORT" ]
}

@test "seal refuses a symlink under --from and seals nothing" {
  author "$EXPORT" '# exports one row per order'
  ln -s "$R/README.md" "$OUT/cli/readme-link.bats"
  seal
  [ "$status" -eq 3 ]
  contains "$stderr" "acceptance-seal: cannot seal, not a regular file: cli/readme-link.bats"
  [ ! -e "$T/$EXPORT" ]
}

@test "seal replaces a symlink at the destination and never writes through it" {
  mkdir -p "$T/cli"
  ln -s "$R/README.md" "$T/$EXPORT"
  author "$EXPORT" '# exports one row per order'
  seal
  [ "$status" -eq 0 ]
  [ ! -L "$T/$EXPORT" ]
  [ "$(cat "$R/README.md")" = "# order export" ]
  check
  [ "$status" -eq 0 ]
}

@test "seal refuses to write a file where a directory is in the way, and copies nothing" {
  mkdir -p "$T/cli/export-orders.bats"
  author "api/orders.hurl" 'GET /orders'
  author "$EXPORT" '# exports one row per order'
  cp "$M" "$BATS_TEST_TMPDIR/before.json"
  seal
  [ "$status" -eq 3 ]
  contains "$stderr" "acceptance-seal: cannot write, a directory is in the way: tests/acceptance/$EXPORT"
  [ ! -e "$T/api/orders.hurl" ]
  [ ! -e "$T/$EXPORT/export-orders.bats" ]
  cmp "$M" "$BATS_TEST_TMPDIR/before.json"
  [ ! -s "$LEDGER" ]
}

@test "seal refuses a test it cannot hash, and copies nothing" {
  author "api/orders.hurl" 'GET /orders'
  author "$EXPORT" '# exports one row per order'
  author "web/checkout.spec.ts" '// pays by invoice'
  chmod 000 "$OUT/web/checkout.spec.ts"
  if [ -r "$OUT/web/checkout.spec.ts" ]; then skip "root reads an unreadable file"; fi
  cp "$M" "$BATS_TEST_TMPDIR/before.json"
  seal
  chmod 644 "$OUT/web/checkout.spec.ts"
  [ "$status" -eq 3 ]
  contains "$stderr" "acceptance-seal: cannot hash: web/checkout.spec.ts"
  [ ! -e "$T/api/orders.hurl" ]
  [ ! -e "$T/$EXPORT" ]
  cmp "$M" "$BATS_TEST_TMPDIR/before.json"
  [ ! -s "$LEDGER" ]
}

@test "seal checks the ledger is writable before it copies anything" {
  author "$EXPORT" '# exports one row per order'
  mkdir -p "$LEDGER"
  cp "$M" "$BATS_TEST_TMPDIR/before.json"
  seal
  [ "$status" -eq 3 ]
  contains "$stderr" "acceptance-seal: cannot write: $LEDGER"
  [ ! -e "$T/$EXPORT" ]
  cmp "$M" "$BATS_TEST_TMPDIR/before.json"
}

@test "seal, check and approval each stop on a manifest that is not acceptance-seal/v1" {
  local bad
  for bad in '{"schema":"acceptance-seal/v2","files":{}}' '{"schema":"acceptance-seal/v1","files":[]}' \
    '{"schema":"acceptance-seal/v1","files":{"../escape.bats":{"sha256":"'"$(printf 'a%.0s' {1..64})"'","story":1}}}' \
    '{"schema":"acceptance-seal/v1","files":{"cli/a.bats":{"sha256":"abc","story":1}}}' \
    '{"schema":"acceptance-seal/v1","files":{"cli/a.bats":{"sha256":"'"$(printf 'a%.0s' {1..64})"'","story":-1}}}' \
    '{"schema":"acceptance-seal/v1","files":{"cli/a.bats":{"sha256":"'"$(printf 'a%.0s' {1..64})"'","story":1.5}}}' \
    '{"schema":"acceptance-seal/v1","files":{"cli/a.bats":{"sha256":"'"$(printf 'a%.0s' {1..64})"'","story":"412"}}}' \
    '{"schema":"acceptance-seal/v1","files":{"cli/a.bats":{"sha256":"'"$(printf 'a%.0s' {1..64})"'"}}}' \
    'not json'; do
    printf '%s\n' "$bad" > "$M"
    check
    [ "$status" -eq 3 ]
    [ -z "$output" ]
    contains "$stderr" "acceptance-seal: not an acceptance-seal/v1 manifest: $M"
    : > "$BODY"
    approval
    [ "$status" -eq 3 ]
    [ -z "$output" ]
    [ "$stderr" = "acceptance-seal: not an acceptance-seal/v1 manifest: $M" ]
    author "$EXPORT" '# exports one row per order'
    seal
    [ "$status" -eq 3 ]
    [ ! -e "$T/$EXPORT" ]
  done
}

# Bootstrap renders a first set of tests and lists each with story 0 (#3929).
bootstrap_sealed() {
  mkdir -p "$T/cli"
  printf '# the order export prints its help\n' > "$T/cli/help.bats"
  jq --arg h "$(sha "$T/cli/help.bats")" '.files["cli/help.bats"] = {sha256: $h, story: 0}' "$M" > "$M.new"
  mv "$M.new" "$M"
}

@test "check is intact on a manifest entry with story 0, sealed by bootstrap, whose hash matches" {
  bootstrap_sealed
  check
  [ "$status" -eq 0 ]
  [ "$output" = "acceptance-seal: intact" ]
  [ -z "$stderr" ]
  printf '# the order export prints nothing\n' > "$T/cli/help.bats"
  check
  [ "$status" -eq 1 ]
  [ "$stderr" = "acceptance-seal: changed: cli/help.bats" ]
}

@test "a story 0 entry on the base needs no ledger line, and a later seal keeps it" {
  bootstrap_sealed
  commit "bootstrap: seed the acceptance tests"
  BASE="$(git -C "$R" rev-parse HEAD)"
  run_check
  [ "$status" -eq 0 ]
  [ "$output" = "acceptance-seal: intact" ]
  author "$EXPORT" '# exports one row per order'
  seal
  [ "$status" -eq 0 ]
  [ "$(jq -c '.files["cli/help.bats"].story' "$M")" = "0" ]
  run_check
  [ "$status" -eq 0 ]
  : > "$BODY"
  approval
  [ "$status" -eq 0 ]
}

@test "a story 0 entry on the base is sealed like any other: a hand edit or a removal with no ledger line is refused" {
  bootstrap_sealed
  commit "bootstrap: seed the acceptance tests"
  BASE="$(git -C "$R" rev-parse HEAD)"
  printf '# the order export prints nothing\n' > "$T/cli/help.bats"
  jq --arg h "$(sha "$T/cli/help.bats")" '.files["cli/help.bats"].sha256 = $h' "$M" > "$M.new"
  mv "$M.new" "$M"
  [ "$(jq -c '.files["cli/help.bats"].story' "$M")" = "0" ]
  check
  [ "$status" -eq 0 ]
  run_check
  [ "$status" -eq 1 ]
  [ "$stderr" = "acceptance-seal: unaccounted: cli/help.bats" ]
  : > "$BODY"
  approval
  [ "$status" -eq 1 ]
  [ "$stderr" = "acceptance-seal: human-approval: cli/help.bats" ]
  STORY=520 seal --remove cli/help.bats
  [ "$status" -eq 0 ]
  mv "$LEDGER" "$LEDGER.kept"
  run_check
  [ "$status" -eq 1 ]
  [ "$stderr" = "acceptance-seal: unaccounted: cli/help.bats" ]
  approval
  [ "$status" -eq 1 ]
  [ "$stderr" = "acceptance-seal: human-approval: cli/help.bats" ]
  mv "$LEDGER.kept" "$LEDGER"
  run_check
  [ "$status" -eq 0 ]
  zsh "$S" evidence --ledger "$LEDGER" > "$BODY"
  approval
  [ "$status" -eq 0 ]
}

@test "no run writes story 0: seal --story 0 is a usage error and a ledger line with story 0 is refused" {
  author "$EXPORT" '# exports one row per order'
  STORY=0 seal
  [ "$status" -eq 2 ]
  [ -z "$output" ]
  contains "$stderr" "usage: acceptance-seal.zsh seal"
  [ ! -e "$T/$EXPORT" ]
  [ ! -e "$LEDGER" ]
  bootstrap_sealed
  printf '%s\n' '{"ts":"2026-12-23T10:00:00Z","story":0,"path":"cli/help.bats","change":"added","sha256":"'"$(sha "$T/cli/help.bats")"'","verdict":"written"}' > "$LEDGER"
  run_check
  [ "$status" -eq 3 ]
  [ -z "$output" ]
  [ "$stderr" = "acceptance-seal: not a seal ledger: $LEDGER" ]
  printf '%s\n' '{"ts":"2026-12-23T10:00:00Z","story":1,"path":"cli/help.bats","change":"added","sha256":"'"$(sha "$T/cli/help.bats")"'","verdict":"written"}' > "$LEDGER"
  run_check
  [ "$status" -eq 1 ]
  [ "$stderr" = "acceptance-seal: unaccounted: cli/help.bats" ]
}

@test "seal handles a path with spaces in a nested directory under tests/acceptance/web/" {
  local p="web/checkout flow/pay by invoice.spec.ts"
  author "$p" '// pays by invoice'
  seal
  [ "$status" -eq 0 ]
  [ -f "$T/$p" ]
  [ "$(jq -r '.files | keys | join("|")' "$M")" = "$p" ]
  [ "$(jq -r '.path' "$LEDGER")" = "$p" ]
  run_check
  [ "$status" -eq 0 ]
  printf '// pays nothing\n' > "$T/$p"
  check
  [ "$status" -eq 1 ]
  [ "$stderr" = "acceptance-seal: changed: $p" ]
  rm -rf "$OUT"
  mkdir -p "$OUT"
  seal --remove "$p"
  [ "$status" -eq 0 ]
  [ ! -e "$T/$p" ]
  [ "$(jq -c '.files' "$M")" = "{}" ]
}

@test "seal usage errors exit 2 with nothing on stdout and nothing sealed" {
  author "$EXPORT" '# exports one row per order'
  run --separate-stderr zsh "$S" seal --repo "$R" --story 412 --from "$OUT" --ledger "$LEDGER"
  [ "$status" -eq 2 ]
  [ -z "$output" ]
  contains "$stderr" "usage: acceptance-seal.zsh seal"
  run --separate-stderr zsh "$S" seal --repo "$R" --story 412 --from "$OUT" --verdict written
  [ "$status" -eq 2 ]
  run --separate-stderr zsh "$S" seal --repo "$R" --story 412 --ledger "$LEDGER" --verdict written
  [ "$status" -eq 2 ]
  run --separate-stderr zsh "$S" seal --story 412 --from "$OUT" --ledger "$LEDGER" --verdict written
  [ "$status" -eq 2 ]
  local story
  for story in 0 -3 4.5 abc ''; do
    STORY="$story" seal
    [ "$status" -eq 2 ]
  done
  VERDICT=stands seal
  [ "$status" -eq 2 ]
  seal --force
  [ "$status" -eq 2 ]
  seal --remove
  [ "$status" -eq 2 ]
  local p
  for p in ../README.md /etc/hosts cli/../../README.md SEALED.json cli//x.bats ''; do
    seal --remove "$p"
    [ "$status" -eq 2 ]
  done
  [ ! -e "$T/$EXPORT" ]
  [ -f "$R/README.md" ]
  [ ! -e "$LEDGER" ]
}

# ---- check: integrity -------------------------------------------------------

@test "check reports a sealed file whose bytes changed, by rule and path" {
  sealed_on_base
  printf '# exports nothing at all\n' > "$T/$EXPORT"
  check
  [ "$status" -eq 1 ]
  [ -z "$output" ]
  [ "$stderr" = "acceptance-seal: changed: $EXPORT" ]
}

@test "check reports a file under tests/acceptance/ the manifest does not list, by rule and path" {
  sealed_on_base
  printf '# slipped in beside the sealed test\n' > "$T/cli/extra.bats"
  check
  [ "$status" -eq 1 ]
  [ -z "$output" ]
  [ "$stderr" = "acceptance-seal: unlisted: cli/extra.bats" ]
}

@test "check reports a listed file that is gone, by rule and path" {
  sealed_on_base
  rm "$T/$EXPORT"
  check
  [ "$status" -eq 1 ]
  [ -z "$output" ]
  [ "$stderr" = "acceptance-seal: missing: $EXPORT" ]
}

@test "check reports every broken file, one line each" {
  author "$EXPORT" '# exports one row per order'
  author "web/checkout.spec.ts" '// pays by invoice'
  seal
  [ "$status" -eq 0 ]
  printf '# exports nothing at all\n' > "$T/$EXPORT"
  rm "$T/web/checkout.spec.ts"
  printf '# a helper nobody sealed\n' > "$T/helpers.bash"
  check
  [ "$status" -eq 1 ]
  [ "$stderr" = "acceptance-seal: changed: $EXPORT
acceptance-seal: unlisted: helpers.bash
acceptance-seal: missing: web/checkout.spec.ts" ]
}

@test "check in a checkout with no manifest exits 4" {
  rm "$M"
  check
  [ "$status" -eq 4 ]
  [ -z "$output" ]
  contains "$stderr" "acceptance-seal: no manifest: $R has no tests/acceptance/SEALED.json"
  rm -rf "$T"
  check
  [ "$status" -eq 4 ]
}

@test "check does not count a file git ignores, unless the manifest lists it" {
  sealed_on_base
  printf '__pycache__/\n*.log\n' > "$R/.gitignore"
  mkdir -p "$T/cli/__pycache__"
  printf 'bytecode\n' > "$T/cli/__pycache__/export.pyc"
  check
  [ "$status" -eq 0 ]
  [ "$output" = "acceptance-seal: intact" ]
  # an ignored file the manifest lists is still sealed
  author "cli/run.log" 'expected output'
  seal
  [ "$status" -eq 0 ]
  check
  [ "$status" -eq 0 ]
  printf 'other output\n' > "$T/cli/run.log"
  check
  [ "$status" -eq 1 ]
  [ "$stderr" = "acceptance-seal: changed: cli/run.log" ]
}

@test "check works on a tree that is no git repository, and counts every file there" {
  sealed_on_base
  local plain="$BATS_TEST_TMPDIR/plain"
  mkdir -p "$plain"
  cp -R "$R/tests" "$plain/tests"
  run --separate-stderr zsh "$S" check --repo "$plain"
  [ "$status" -eq 0 ]
  [ "$output" = "acceptance-seal: intact" ]
  printf 'bytecode\n' > "$plain/tests/acceptance/cli/export.pyc"
  run --separate-stderr zsh "$S" check --repo "$plain"
  [ "$status" -eq 1 ]
  [ "$stderr" = "acceptance-seal: unlisted: cli/export.pyc" ]
}

@test "only the top-level SEALED.json is the manifest: a nested one is a file like any other" {
  sealed_on_base
  mkdir -p "$T/web"
  cp "$M" "$T/web/SEALED.json"
  check
  [ "$status" -eq 1 ]
  [ "$stderr" = "acceptance-seal: unlisted: web/SEALED.json" ]
}

@test "check reports a dot file and a symlink under tests/acceptance/ like any other file" {
  sealed_on_base
  printf 'x\n' > "$T/.hidden"
  ln -s "$R/README.md" "$T/cli/link.bats"
  check
  [ "$status" -eq 1 ]
  [ "$stderr" = "acceptance-seal: unlisted: .hidden
acceptance-seal: unlisted: cli/link.bats" ]
  # a file that cannot be hashed still counts
  rm "$T/.hidden" "$T/cli/link.bats"
  ln -s "$BATS_TEST_TMPDIR/gone" "$T/cli/dangling.bats"
  check
  [ "$status" -eq 1 ]
  [ "$stderr" = "acceptance-seal: unlisted: cli/dangling.bats" ]
}

@test "check usage errors exit 2 with nothing on stdout" {
  run --separate-stderr zsh "$S"
  [ "$status" -eq 2 ]
  [ -z "$output" ]
  contains "$stderr" "usage: acceptance-seal.zsh seal"
  run --separate-stderr zsh "$S" verify --repo "$R"
  [ "$status" -eq 2 ]
  run --separate-stderr zsh "$S" check
  [ "$status" -eq 2 ]
  check --repo
  [ "$status" -eq 2 ]
  check --fix
  [ "$status" -eq 2 ]
  check --base "$BASE"
  [ "$status" -eq 2 ]
  check --ledger "$LEDGER"
  [ "$status" -eq 2 ]
  check --base HEAD --ledger "$LEDGER"
  [ "$status" -eq 2 ]
  [ -z "$output" ]
}

@test "check stops with exit 3 on a --repo that is no directory" {
  run --separate-stderr zsh "$S" check --repo "$BATS_TEST_TMPDIR/nowhere"
  [ "$status" -eq 3 ]
  [ -z "$output" ]
  contains "$stderr" "acceptance-seal: not a directory: $BATS_TEST_TMPDIR/nowhere"
}

@test "every mode stops with exit 3 when jq is not on PATH" {
  local empty="$BATS_TEST_TMPDIR/empty-bin" mode
  mkdir -p "$empty"
  for mode in seal check evidence approval; do
    run --separate-stderr env PATH="$empty" "$ZSH" "$S" "$mode" --repo "$R"
    [ "$status" -eq 3 ]
    [ -z "$output" ]
    [ "$stderr" = "acceptance-seal: jq not found on PATH" ]
  done
}

@test "check stops with exit 3 when no SHA-256 tool is on PATH" {
  sealed_on_base
  local bin
  bin="$(path_with jq awk)"
  run --separate-stderr env PATH="$bin" "$ZSH" "$S" check --repo "$R"
  [ "$status" -eq 3 ]
  [ -z "$output" ]
  [ "$stderr" = "acceptance-seal: no shasum/sha256sum on PATH" ]
}

# ---- check: the run check (--base, --ledger) ----------------------------------

@test "the run check accepts an added entry that has its ledger line" {
  author "$EXPORT" '# exports one row per order'
  seal
  [ "$status" -eq 0 ]
  run_check
  [ "$status" -eq 0 ]
  [ "$output" = "acceptance-seal: intact" ]
}

@test "the run check refuses an added entry with no ledger line: unaccounted" {
  author "$EXPORT" '# exports one row per order'
  seal
  [ "$status" -eq 0 ]
  : > "$LEDGER"
  check
  [ "$status" -eq 0 ]
  run_check
  [ "$status" -eq 1 ]
  [ -z "$output" ]
  [ "$stderr" = "acceptance-seal: unaccounted: $EXPORT" ]
}

@test "the run check accepts a changed entry that has its ledger line" {
  sealed_on_base
  author "$EXPORT" '# exports one row per order line'
  STORY=520 VERDICT=corrected seal
  [ "$status" -eq 0 ]
  run_check
  [ "$status" -eq 0 ]
}

@test "the run check refuses a changed entry with no ledger line: unaccounted" {
  sealed_on_base
  author "$EXPORT" '# exports one row per order line'
  STORY=520 seal
  [ "$status" -eq 0 ]
  rm "$LEDGER"
  run_check
  [ "$status" -eq 1 ]
  [ "$stderr" = "acceptance-seal: unaccounted: $EXPORT" ]
}

@test "the run check accepts a removed entry that has its ledger line" {
  sealed_on_base
  STORY=520 seal --remove "$EXPORT"
  [ "$status" -eq 0 ]
  run_check
  [ "$status" -eq 0 ]
}

@test "the run check refuses a removed entry with no ledger line: unaccounted" {
  sealed_on_base
  STORY=520 seal --remove "$EXPORT"
  [ "$status" -eq 0 ]
  : > "$LEDGER"
  run_check
  [ "$status" -eq 1 ]
  [ "$stderr" = "acceptance-seal: unaccounted: $EXPORT" ]
}

@test "a sealed test and its manifest hash edited by hand to agree pass integrity and are refused by the run check" {
  sealed_on_base
  hand_edit
  check
  [ "$status" -eq 0 ]
  [ "$output" = "acceptance-seal: intact" ]
  run_check
  [ "$status" -eq 1 ]
  [ -z "$output" ]
  [ "$stderr" = "acceptance-seal: unaccounted: $EXPORT" ]
}

@test "a ledger line for an earlier hash does not account for a later hand edit" {
  sealed_on_base
  author "$EXPORT" '# exports one row per order line'
  STORY=520 VERDICT=corrected seal
  [ "$status" -eq 0 ]
  run_check
  [ "$status" -eq 0 ]
  hand_edit
  check
  [ "$status" -eq 0 ]
  run_check
  [ "$status" -eq 1 ]
  [ "$stderr" = "acceptance-seal: unaccounted: $EXPORT" ]
}

@test "an entry's story edited by hand is a manifest difference the run check refuses" {
  sealed_on_base
  jq --arg p "$EXPORT" '.files[$p].story = 999' "$M" > "$M.new"
  mv "$M.new" "$M"
  check
  [ "$status" -eq 0 ]
  run_check
  [ "$status" -eq 1 ]
  [ "$stderr" = "acceptance-seal: unaccounted: $EXPORT" ]
}

@test "a ledger line with the entry's hash and another story does not account for it" {
  sealed_on_base
  author "$EXPORT" '# exports one row per order line'
  STORY=520 VERDICT=corrected seal
  [ "$status" -eq 0 ]
  run_check
  [ "$status" -eq 0 ]
  jq --arg p "$EXPORT" '.files[$p].story = 999' "$M" > "$M.new"
  mv "$M.new" "$M"
  [ "$(jq -r '.sha256' "$LEDGER")" = "$(jq -r --arg p "$EXPORT" '.files[$p].sha256' "$M")" ]
  run_check
  [ "$status" -eq 1 ]
  [ "$stderr" = "acceptance-seal: unaccounted: $EXPORT" ]
}

@test "an entry deleted by hand is not accounted for by the ledger line that last changed it" {
  sealed_on_base
  author "$EXPORT" '# exports one row per order line'
  STORY=520 VERDICT=corrected seal
  [ "$status" -eq 0 ]
  rm "$T/$EXPORT"
  jq --arg p "$EXPORT" 'del(.files[$p])' "$M" > "$M.new"
  mv "$M.new" "$M"
  check
  [ "$status" -eq 0 ]
  run_check
  [ "$status" -eq 1 ]
  [ "$stderr" = "acceptance-seal: unaccounted: $EXPORT" ]
  zsh "$S" evidence --ledger "$LEDGER" > "$BODY"
  approval
  [ "$status" -eq 1 ]
  [ "$stderr" = "acceptance-seal: human-approval: $EXPORT" ]
}

@test "the run check reads the last ledger line for a path: added, then corrected in the same run" {
  author "$EXPORT" '# exports one row per order'
  seal
  [ "$status" -eq 0 ]
  author "$EXPORT" '# exports one row per order line'
  VERDICT=corrected seal
  [ "$status" -eq 0 ]
  [ "$(jq -r '.change' "$LEDGER" | tr '\n' ' ')" = "added changed " ]
  run_check
  [ "$status" -eq 0 ]
}

@test "the run check reports integrity findings and unaccounted ones together" {
  sealed_on_base
  hand_edit
  printf '# slipped in beside the sealed test\n' > "$T/cli/extra.bats"
  run_check
  [ "$status" -eq 1 ]
  [ "$stderr" = "acceptance-seal: unaccounted: $EXPORT
acceptance-seal: unlisted: cli/extra.bats" ]
}

@test "the run check on a repo with nothing changed passes with a ledger that does not exist" {
  sealed_on_base
  [ ! -e "$LEDGER" ]
  run_check
  [ "$status" -eq 0 ]
  [ "$output" = "acceptance-seal: intact" ]
}

@test "a base with no manifest counts every entry as added" {
  local before_adoption
  rm "$M"
  commit "before adoption"
  before_adoption="$(git -C "$R" rev-parse HEAD)"
  printf '{"schema":"acceptance-seal/v1","files":{}}\n' > "$M"
  check --base "$before_adoption" --ledger "$LEDGER"
  [ "$status" -eq 0 ]
  author "$EXPORT" '# exports one row per order'
  seal
  [ "$status" -eq 0 ]
  check --base "$before_adoption" --ledger "$LEDGER"
  [ "$status" -eq 0 ]
  check --base "$before_adoption" --ledger "$BATS_TEST_TMPDIR/absent.jsonl"
  [ "$status" -eq 1 ]
  [ "$stderr" = "acceptance-seal: unaccounted: $EXPORT" ]
}

@test "the run check stops with exit 3 on a ledger that is not a seal ledger" {
  sealed_on_base
  local bad
  for bad in 'not json' '{"path":"cli/a.bats"}' \
    '{"ts":"2026-12-23T10:00:00Z","story":412,"path":"cli/a.bats","change":"renamed","sha256":null,"verdict":"written"}' \
    '{"ts":"2026-12-23T10:00:00Z","story":412,"path":"cli/a.bats","change":"added","sha256":null,"verdict":"written"}'; do
    printf '%s\n' "$bad" > "$LEDGER"
    run_check
    [ "$status" -eq 3 ]
    [ -z "$output" ]
    [ "$stderr" = "acceptance-seal: not a seal ledger: $LEDGER" ]
  done
}

@test "the run check stops with exit 3 on a base that is no commit, and outside a git work tree" {
  sealed_on_base
  check --base 0123456789abcdef0123456789abcdef01234567 --ledger "$LEDGER"
  [ "$status" -eq 3 ]
  [ -z "$output" ]
  contains "$stderr" "acceptance-seal: not a commit of this repo: 0123456789abcdef0123456789abcdef01234567"
  local plain="$BATS_TEST_TMPDIR/plain"
  mkdir -p "$plain"
  cp -R "$R/tests" "$plain/tests"
  run --separate-stderr zsh "$S" check --repo "$plain" --base "$BASE" --ledger "$LEDGER"
  [ "$status" -eq 3 ]
  contains "$stderr" "acceptance-seal: not a git work tree: $plain"
}

@test "the run check and approval stop with exit 3 on a base whose manifest is malformed" {
  sealed_on_base
  cp "$M" "$BATS_TEST_TMPDIR/valid.json"
  printf 'not json\n' > "$M"
  commit "a corrupt manifest"
  BASE="$(git -C "$R" rev-parse HEAD)"
  cp "$BATS_TEST_TMPDIR/valid.json" "$M"
  run_check
  [ "$status" -eq 3 ]
  [ -z "$output" ]
  [ "$stderr" = "acceptance-seal: not an acceptance-seal/v1 manifest: tests/acceptance/SEALED.json at $BASE" ]
  : > "$BODY"
  approval
  [ "$status" -eq 3 ]
  [ -z "$output" ]
  [ "$stderr" = "acceptance-seal: not an acceptance-seal/v1 manifest: tests/acceptance/SEALED.json at $BASE" ]
}

# ---- evidence ---------------------------------------------------------------

@test "evidence renders the Quality evidence section, ending in one hidden quality-evidence/v1 line" {
  sealed_on_base
  author "$EXPORT" '# exports one row per order line'
  author "web/checkout.spec.ts" '// pays by invoice'
  STORY=520 seal
  [ "$status" -eq 0 ]
  run --separate-stderr zsh "$S" evidence --ledger "$LEDGER"
  [ "$status" -eq 0 ]
  [ -z "$stderr" ]
  [ "${lines[0]}" = "## Quality evidence" ]
  contains "$output" "| Path | Change | Story | Verdict | SHA-256 |"
  contains "$output" "| \`$EXPORT\` | changed | #520 | written | \`$(sha "$T/$EXPORT" | cut -c1-12)\` |"
  contains "$output" "| \`web/checkout.spec.ts\` | added | #520 | written | \`$(sha "$T/web/checkout.spec.ts" | cut -c1-12)\` |"
  [ "$(printf '%s\n' "$output" | grep -c 'quality-evidence/v1')" = "1" ]
  local last="${lines[${#lines[@]}-1]}"
  starts_with "$last" "<!-- quality-evidence/v1: ["
  ends_with "$last" "] -->"
  last="${last#<!-- quality-evidence/v1: }"
  [ "$(printf '%s' "${last% -->}" | jq -c '.')" = "$(jq -cs '.' "$LEDGER")" ]
}

@test "evidence shows a removed entry with no hash" {
  sealed_on_base
  STORY=520 seal --remove "$EXPORT"
  [ "$status" -eq 0 ]
  run --separate-stderr zsh "$S" evidence --ledger "$LEDGER"
  [ "$status" -eq 0 ]
  contains "$output" "| \`$EXPORT\` | removed | #520 | written | none |"
}

@test "evidence prints nothing for an empty ledger and for an absent one" {
  : > "$LEDGER"
  run --separate-stderr zsh "$S" evidence --ledger "$LEDGER"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  [ -z "$stderr" ]
  run --separate-stderr zsh "$S" evidence --ledger "$BATS_TEST_TMPDIR/absent.jsonl"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  [ -z "$stderr" ]
}

@test "a path that holds the comment's own closing mark cannot end the hidden line early" {
  local p='cli/a-->b | c.bats'
  author "$p" '# exports one row per order'
  seal
  [ "$status" -eq 0 ]
  run --separate-stderr zsh "$S" evidence --ledger "$LEDGER"
  [ "$status" -eq 0 ]
  local last="${lines[${#lines[@]}-1]}"
  [ "$(printf '%s\n' "$last" | grep -o -e '-->' | wc -l | tr -d ' ')" = "1" ]
  last="${last#<!-- quality-evidence/v1: }"
  [ "$(printf '%s' "${last% -->}" | jq -r '.[0].path')" = "$p" ]
  contains "$output" '| `cli/a-->b \| c.bats` | added |'
}

@test "evidence usage and runtime errors: no --ledger is 2, a malformed ledger is 3" {
  run --separate-stderr zsh "$S" evidence
  [ "$status" -eq 2 ]
  [ -z "$output" ]
  run --separate-stderr zsh "$S" evidence --ledger
  [ "$status" -eq 2 ]
  run --separate-stderr zsh "$S" evidence --repo "$R"
  [ "$status" -eq 2 ]
  printf 'not json\n' > "$LEDGER"
  run --separate-stderr zsh "$S" evidence --ledger "$LEDGER"
  [ "$status" -eq 3 ]
  [ -z "$output" ]
  [ "$stderr" = "acceptance-seal: not a seal ledger: $LEDGER" ]
}

# ---- approval ---------------------------------------------------------------

@test "approval passes a PR that only adds entries, with no evidence in its body" {
  sealed_on_base
  author "web/checkout.spec.ts" '// pays by invoice'
  STORY=520 seal
  [ "$status" -eq 0 ]
  printf '## Summary\n\nPay by invoice.\n' > "$BODY"
  approval
  [ "$status" -eq 0 ]
  [ "$output" = "acceptance-seal: no human approval needed" ]
  [ -z "$stderr" ]
}

@test "approval sends a PR that changes a base entry without evidence to a human" {
  sealed_on_base
  author "$EXPORT" '# exports one row per order line'
  STORY=520 VERDICT=corrected seal
  [ "$status" -eq 0 ]
  printf '## Summary\n\nA person edited the test and resealed it by hand.\n' > "$BODY"
  approval
  [ "$status" -eq 1 ]
  [ -z "$output" ]
  [ "$stderr" = "acceptance-seal: human-approval: $EXPORT" ]
}

@test "approval passes the same PR once its body carries the run's quality evidence" {
  sealed_on_base
  author "$EXPORT" '# exports one row per order line'
  STORY=520 VERDICT=corrected seal
  [ "$status" -eq 0 ]
  printf '## Summary\n\nExport one row per order line.\n\n' > "$BODY"
  zsh "$S" evidence --ledger "$LEDGER" >> "$BODY"
  approval
  [ "$status" -eq 0 ]
  [ "$output" = "acceptance-seal: no human approval needed" ]
}

@test "approval treats a removed base entry the same way: 1 without evidence, 0 with it" {
  sealed_on_base
  STORY=520 seal --remove "$EXPORT"
  [ "$status" -eq 0 ]
  printf '## Summary\n\nThe export is gone.\n\n' > "$BODY"
  approval
  [ "$status" -eq 1 ]
  [ "$stderr" = "acceptance-seal: human-approval: $EXPORT" ]
  zsh "$S" evidence --ledger "$LEDGER" >> "$BODY"
  approval
  [ "$status" -eq 0 ]
}

@test "approval is not satisfied by evidence for another hash of the same path" {
  sealed_on_base
  author "$EXPORT" '# exports one row per order line'
  STORY=520 VERDICT=corrected seal
  [ "$status" -eq 0 ]
  zsh "$S" evidence --ledger "$LEDGER" > "$BODY"
  hand_edit
  approval
  [ "$status" -eq 1 ]
  [ "$stderr" = "acceptance-seal: human-approval: $EXPORT" ]
}

@test "approval reads exactly one evidence line: two of them, or one that is not ledger lines, is no evidence" {
  sealed_on_base
  author "$EXPORT" '# exports one row per order line'
  STORY=520 VERDICT=corrected seal
  [ "$status" -eq 0 ]
  zsh "$S" evidence --ledger "$LEDGER" > "$BODY"
  approval
  [ "$status" -eq 0 ]
  zsh "$S" evidence --ledger "$LEDGER" >> "$BODY"
  approval
  [ "$status" -eq 1 ]
  [ "$stderr" = "acceptance-seal: human-approval: $EXPORT" ]
  printf '<!-- quality-evidence/v1: [{"path":"%s"}] -->\n' "$EXPORT" > "$BODY"
  approval
  [ "$status" -eq 1 ]
  printf '<!-- quality-evidence/v1: not json -->\n' > "$BODY"
  approval
  [ "$status" -eq 1 ]
  [ "$stderr" = "acceptance-seal: human-approval: $EXPORT" ]
}

@test "approval sends a PR that deletes the manifest to a human, one line per base entry" {
  author "$EXPORT" '# exports one row per order'
  author "web/checkout.spec.ts" '// pays by invoice'
  seal
  [ "$status" -eq 0 ]
  commit "story 412"
  BASE="$(git -C "$R" rev-parse HEAD)"
  rm "$M"
  : > "$BODY"
  approval
  [ "$status" -eq 1 ]
  [ "$stderr" = "acceptance-seal: human-approval: $EXPORT
acceptance-seal: human-approval: web/checkout.spec.ts" ]
}

@test "approval passes a PR whose base has no manifest: nothing existed to change" {
  local before_adoption
  rm "$M"
  commit "before adoption"
  before_adoption="$(git -C "$R" rev-parse HEAD)"
  printf '{"schema":"acceptance-seal/v1","files":{}}\n' > "$M"
  author "$EXPORT" '# exports one row per order'
  seal
  [ "$status" -eq 0 ]
  : > "$BODY"
  BASE="$before_adoption" approval
  [ "$status" -eq 0 ]
}

@test "approval handles a changed entry whose path has spaces, with and without evidence" {
  local p="web/checkout flow/pay by invoice.spec.ts"
  author "$p" '// pays by invoice'
  seal
  [ "$status" -eq 0 ]
  commit "story 412"
  BASE="$(git -C "$R" rev-parse HEAD)"
  rm -f "$LEDGER"
  author "$p" '// pays by invoice within 30 days'
  STORY=520 VERDICT=corrected seal
  [ "$status" -eq 0 ]
  : > "$BODY"
  approval
  [ "$status" -eq 1 ]
  [ "$stderr" = "acceptance-seal: human-approval: $p" ]
  zsh "$S" evidence --ledger "$LEDGER" > "$BODY"
  approval
  [ "$status" -eq 0 ]
}

@test "approval usage and runtime errors: a missing flag is 2, an unreadable body or a bad base is 3" {
  local blob
  : > "$BODY"
  run --separate-stderr zsh "$S" approval --repo "$R" --base "$BASE"
  [ "$status" -eq 2 ]
  [ -z "$output" ]
  run --separate-stderr zsh "$S" approval --repo "$R" --body-file "$BODY"
  [ "$status" -eq 2 ]
  run --separate-stderr zsh "$S" approval --base "$BASE" --body-file "$BODY"
  [ "$status" -eq 2 ]
  approval --ledger "$LEDGER"
  [ "$status" -eq 2 ]
  BASE=main approval
  [ "$status" -eq 2 ]
  rm "$BODY"
  approval
  [ "$status" -eq 3 ]
  [ -z "$output" ]
  contains "$stderr" "acceptance-seal: cannot read: $BODY"
  : > "$BODY"
  BASE=0123456789abcdef0123456789abcdef01234567 approval
  [ "$status" -eq 3 ]
  contains "$stderr" "acceptance-seal: not a commit of this repo: "
  run --separate-stderr zsh "$S" approval --repo "$BATS_TEST_TMPDIR/nowhere" --base "$BASE" --body-file "$BODY"
  [ "$status" -eq 3 ]
  contains "$stderr" "acceptance-seal: not a directory: "
  # the base lists a manifest whose blob is gone, as in a partial clone that
  # cannot fetch it: a runtime error, never "the base has no manifest"
  blob="$(git -C "$R" rev-parse "$BASE:tests/acceptance/SEALED.json")"
  rm -f "$R/.git/objects/${blob:0:2}/${blob:2}"
  approval
  [ "$status" -eq 3 ]
  [ -z "$output" ]
  [ "$stderr" = "acceptance-seal: cannot read the manifest at $BASE" ]
}
