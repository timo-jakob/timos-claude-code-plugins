#!/usr/bin/env bats
#
# The product's rating as a piece of work's requirements (#3274, task 5 of
# #3269): product/scripts/protection-requirements.zsh prints, per class of the
# protection scheme, the product's level, its name, the scheme's guide values
# and the decided target, and what the work must do about it
# (ARCHITECTURE.md, *A Feature's kinds and the product's rating*).
#
# Each test copies the invented scheme and assessment of
# tests/fixtures/product-protection/ into a plain directory, where the lookup
# finds them, and derives the variant it needs by editing the copy's block.

bats_require_minimum_version 1.5.0

load assertions

setup() {
  unset GIT_DIR GIT_WORK_TREE GIT_COMMON_DIR GIT_INDEX_FILE GITHUB_ACTIONS
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  S="$REPO_ROOT/product/scripts/protection-requirements.zsh"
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

# with_kiosk — add an active component, `kiosk`, that contributes none to every class
with_kiosk() {
  derive '.components += [{"id": "kiosk", "name": "Kiosk", "status": "active"}]
    | .contributions += [{"component": "kiosk", "handles": ["K-3"], "classes": {
        "secrecy": {"contribution": "none", "reason": "It shows the menu."},
        "uptime": {"contribution": "none", "reason": "Guests read the menu on the door."}}}]
    | .changes[1].affects += ["kiosk"]'
}

# requirement <class> — the requirement the last run printed for <class>
requirement() {
  jq -r --arg c "$1" '.classes[] | select(.class == $c) | .requirement' <<<"$output"
}

@test "the whole product: every class is meet, with its level, name, guide values and target" {
  run --separate-stderr zsh "$S"
  [ "$status" -eq 0 ]
  [ -z "$stderr" ]
  [ "$(jq -c '.assessment' <<<"$output")" = '{"path":"docs/product/protection-needs.md","prose_sha256":"73028f32a426bb5e4bf44c107f37eb6bf49c24184618100eb2510bf85c75f496","scheme_version":null}' ]
  [ "$(jq -c '[.classes[].class]' <<<"$output")" = '["secrecy","uptime"]' ]
  [ "$(jq -c '.classes[0]' <<<"$output")" = '{"class":"secrecy","name":"Secrecy","level":"L3","level_name":"Severe","requirement":"meet","damage_up_to":null,"tolerates":null,"target":null}' ]
  [ "$(jq -c '.classes[1]' <<<"$output")" = '{"class":"uptime","name":"Uptime","level":"L2","level_name":"Serious","requirement":"meet","damage_up_to":250000,"tolerates":"P1D","target":"PT12H"}' ]
}

@test "a class with no decided target has target null, and a decided one appears" {
  derive '.targets = []'
  run --separate-stderr zsh "$S"
  [ "$status" -eq 0 ]
  [ "$(jq -c '[.classes[].target]' <<<"$output")" = '[null,null]' ]
  derive '.targets = [{"class": "uptime", "value": "PT6H", "decided_in": "#20"}]'
  run --separate-stderr zsh "$S"
  [ "$(jq -r '.classes[1].target' <<<"$output")" = "PT6H" ]
}

@test "a recorded scheme version is carried" {
  git -C "$T" init -q
  git -C "$T" add docs/product/protection-scheme.yaml
  git -C "$T" -c user.name=t -c user.email=t@example.invalid -c commit.gpgsign=false commit -q -m scheme
  local v
  v="$(git -C "$T" rev-parse HEAD)"
  derive ".scheme.version = \"$v\""
  run --separate-stderr zsh "$S"
  [ "$status" -eq 0 ]
  [ "$(jq -r '.assessment.scheme_version' <<<"$output")" = "$v" ]
}

@test "--components: one degrades and one breaks is meet" {
  run --separate-stderr zsh "$S" --components web-app,booking-api
  [ "$status" -eq 0 ]
  [ "$(requirement secrecy)" = "meet" ]
  [ "$(requirement uptime)" = "meet" ]
}

@test "--components: only degrades is must-not-worsen" {
  run --separate-stderr zsh "$S" --components web-app
  [ "$status" -eq 0 ]
  [ "$(requirement secrecy)" = "must-not-worsen" ]
  [ "$(requirement uptime)" = "must-not-worsen" ]
  # the guide values stay the product's
  [ "$(jq -r '.classes[1].tolerates' <<<"$output")" = "P1D" ]
}

@test "--components: only none is none, and degrades beside it is must-not-worsen" {
  with_kiosk
  run --separate-stderr zsh "$S" --components kiosk
  [ "$status" -eq 0 ]
  [ "$(requirement secrecy)" = "none" ]
  [ "$(requirement uptime)" = "none" ]
  run --separate-stderr zsh "$S" --components kiosk,web-app
  [ "$(requirement secrecy)" = "must-not-worsen" ]
  [ "$(requirement uptime)" = "must-not-worsen" ]
}

@test "--components: each class takes its own contribution" {
  derive '.components += [{"id": "ledger", "name": "Ledger", "status": "active"}]
    | .contributions += [{"component": "ledger", "handles": ["K-1"], "classes": {
        "secrecy": {"contribution": "breaks", "reason": "It holds the bookings."},
        "uptime": {"contribution": "degrades", "reason": "Bookings wait while it is down."}}}]
    | .changes[1].affects += ["ledger"]'
  run --separate-stderr zsh "$S" --components ledger
  [ "$status" -eq 0 ]
  [ "$(requirement secrecy)" = "meet" ]
  [ "$(requirement uptime)" = "must-not-worsen" ]
}

@test "exit 1: an unknown component and a retired component are each named" {
  derive '.components += [{"id": "old-till", "name": "Old till", "status": "retired"}]
    | .changes[0].affects += ["old-till"]'
  run --separate-stderr zsh "$S" --components web-app,nope,old-till
  [ "$status" -eq 1 ]
  [ -z "$output" ]
  [ "${#stderr_lines[@]}" -eq 2 ]
  [ "${stderr_lines[0]}" = "protection-requirements: unknown component: nope is not a component of the assessment" ]
  [ "${stderr_lines[1]}" = "protection-requirements: retired component: old-till is retired" ]
}

@test "exit 2: usage errors" {
  run --separate-stderr zsh "$S" --components
  [ "$status" -eq 2 ]
  contains "$stderr" '--components needs a value'
  run --separate-stderr zsh "$S" --components a,,b
  [ "$status" -eq 2 ]
  contains "$stderr" '--components holds an empty entry'
  run --separate-stderr zsh "$S" --components a --components b
  [ "$status" -eq 2 ]
  contains "$stderr" '--components given more than once'
  run --separate-stderr zsh "$S" --bogus
  [ "$status" -eq 2 ]
  contains "$stderr" 'unknown argument: --bogus'
  run --separate-stderr zsh "$S" --repo "$T/missing"
  [ "$status" -eq 2 ]
  contains "$stderr" '--repo is not a directory'
  run --separate-stderr zsh "$S" --help
  [ "$status" -eq 0 ]
  [ "$output" = "usage: protection-requirements.zsh [--components <a,b,…>] [--repo <dir>]" ]
}

@test "exit 2: a lookup that fails internally is no verdict, never no scheme" {
  local d="$BATS_TEST_TMPDIR/broken-lookup"
  mkdir -p "$d"
  cp "$S" "$REPO_ROOT/product/scripts/validate-protection-needs.zsh" "$d/"
  printf 'print -r -- "lookup broke" >&2\nexit 2\n' > "$d/resolve-product-doc.zsh"
  run --separate-stderr zsh "$d/protection-requirements.zsh"
  [ "$status" -eq 2 ]
  [ -z "$output" ]
  contains "$stderr" 'the scheme lookup failed (exit 2)'
}

@test "exit 2: yq missing, once a scheme is found; with no scheme it is still exit 3" {
  # a PATH of links without yq, and without /usr/bin, where a runner may ship one
  local bin="$BATS_TEST_TMPDIR/bin" t
  mkdir -p "$bin"
  for t in zsh jq git; do ln -s "$(command -v "$t")" "$bin/$t"; done
  run --separate-stderr env PATH="$bin" zsh "$S"
  [ "$status" -eq 2 ]
  [ -z "$output" ]
  contains "$stderr" 'yq is not on PATH'
  rm "$T/docs/product/protection-scheme.yaml"
  run --separate-stderr env PATH="$bin" zsh "$S"
  [ "$status" -eq 3 ]
  starts_with "$stderr" 'protection-requirements: no scheme: '
}

@test "exit 3: no scheme found" {
  rm "$T/docs/product/protection-scheme.yaml"
  run --separate-stderr zsh "$S"
  [ "$status" -eq 3 ]
  [ -z "$output" ]
  starts_with "$stderr" 'protection-requirements: no scheme: '
}

@test "exit 3: neither a scheme nor an assessment is no scheme, never no assessment" {
  rm "$T/docs/product/protection-scheme.yaml" "$A"
  run --separate-stderr zsh "$S"
  [ "$status" -eq 3 ]
  starts_with "$stderr" 'protection-requirements: no scheme: '
}

@test "exit 4: a declared submodule that is not initialised names the fix" {
  rm "$T/docs/product/protection-scheme.yaml"
  printf '[submodule "policy"]\n\tpath = policy\n\turl = https://example.invalid/policy.git\n' > "$T/.gitmodules"
  mkdir "$T/policy"
  run --separate-stderr zsh "$S"
  [ "$status" -eq 4 ]
  contains "$stderr" 'git submodule update --init'
}

@test "exit 5: no assessment found" {
  rm "$A"
  run --separate-stderr zsh "$S"
  [ "$status" -eq 5 ]
  starts_with "$stderr" 'protection-requirements: no assessment: '
  contains "$stderr" '/product:assess-protection-needs'
}

@test "exit 6: a stale assessment" {
  git -C "$T" init -q
  git -C "$T" add docs/product/protection-scheme.yaml
  git -C "$T" -c user.name=t -c user.email=t@example.invalid -c commit.gpgsign=false commit -q -m scheme
  run --separate-stderr zsh "$S"
  [ "$status" -eq 6 ]
  starts_with "$stderr" 'protection-requirements: stale assessment: '
}

@test "exit 7: an invalid assessment relays the validator's lines" {
  derive '.rating.uptime.level = "L1"'
  run --separate-stderr zsh "$S"
  [ "$status" -eq 7 ]
  [ -z "$output" ]
  starts_with "$stderr" 'protection-requirements: invalid assessment: '
  contains "$stderr" 'protection-needs: rating-not-highest: '
}

@test "a linked assessment's path is given relative to --repo" {
  rm "$A"
  printf '[submodule "product-docs"]\n\tpath = product-docs\n\turl = https://example.invalid/p.git\n' > "$T/.gitmodules"
  mkdir -p "$T/product-docs/docs/product"
  cp "$FIX/assessments/valid.md" "$T/product-docs/docs/product/protection-needs.md"
  cd "$BATS_TEST_TMPDIR"
  run --separate-stderr zsh "$S" --repo "$T"
  [ "$status" -eq 0 ]
  [ "$(jq -r '.assessment.path' <<<"$output")" = "product-docs/docs/product/protection-needs.md" ]
}
