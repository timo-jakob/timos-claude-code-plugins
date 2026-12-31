#!/usr/bin/env bats
#
# The protection-needs assessment (#3271, task 2 of #3269):
# product/scripts/validate-protection-needs.zsh checks one assessment against
# `protection-needs/v1` (ARCHITECTURE.md, *Protection needs*) and the scheme it
# is rated on, and reports every violation as `protection-needs: <rule>: <detail>`.
#
# One invented assessment is committed, tests/fixtures/product-protection/
# assessments/valid.md, rated on the invented scheme beside it (valid.yaml).
# Each test copies both into a plain directory, the scheme at
# docs/product/protection-scheme.yaml where the lookup finds it, and derives the
# variant it needs by editing the copy's JSON block with jq. The block is not
# covered by the prose hash, so an edit there breaks only the rule it aims at.

bats_require_minimum_version 1.5.0

load assertions

setup() {
  unset GIT_DIR GIT_WORK_TREE GIT_COMMON_DIR GIT_INDEX_FILE GITHUB_ACTIONS
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  S="$REPO_ROOT/product/scripts/validate-protection-needs.zsh"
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
  awk '/^```json$/ { f = 1; next } f && /^```$/ { exit } f' "$A" | jq "$1" > "$b"
  awk -v b="$b" '/^```json$/ { print; while ((getline l < b) > 0) print l; skip = 1; next }
                 skip && /^```$/ { skip = 0 } !skip' "$A" > "$A.new"
  mv "$A.new" "$A"
}

# set_block <text> — replace the JSON block of the copied assessment with <text>, verbatim
set_block() {
  local b="$BATS_TEST_TMPDIR/block.json"
  printf '%s\n' "$1" > "$b"
  awk -v b="$b" '/^```json$/ { print; while ((getline l < b) > 0) print l; skip = 1; next }
                 skip && /^```$/ { skip = 0 } !skip' "$A" > "$A.new"
  mv "$A.new" "$A"
}

# the_block — the JSON block of the copied assessment, as it stands
the_block() {
  awk '/^```json$/ { f = 1; next } f && /^```$/ { exit } f' "$A"
}

# validate — run the validator on the copied assessment, the scheme found by the lookup
validate() {
  run --separate-stderr zsh "$S" "$A"
}

# only_rule <rule> — the last run exited 1 with exactly one stderr line, for <rule>
only_rule() {
  [ "$status" -eq 1 ]
  [ -z "$output" ]
  [ "${#stderr_lines[@]}" -eq 1 ]
  starts_with "$stderr" "protection-needs: $1: "
}

# is_valid — the last run passed
is_valid() {
  [ "$status" -eq 0 ]
  [ "$output" = "protection-needs: valid" ]
  [ -z "$stderr" ]
}

# git_t <args…> — git in the copied directory, with a throwaway identity
git_t() {
  git -C "$T" -c user.name=t -c user.email=t@example.invalid -c commit.gpgsign=false "$@"
}

# --- the valid assessment and its layout ----------------------------------------

@test "the valid assessment passes" {
  validate
  is_valid
}

@test "schema: an assessment whose schema is not protection-needs/v1" {
  derive '.schema = "protection-needs/v2"'
  validate
  only_rule schema
  contains "$stderr" 'schema is protection-needs/v2, expected "protection-needs/v1"'
}

@test "schema: prose sections out of the contract's order" {
  awk '{ if ($0 == "## Scope") print "## Components-x"; else print }' "$A" > "$A.new" && mv "$A.new" "$A"
  validate
  [ "$status" -eq 1 ]
  contains "$stderr" 'protection-needs: schema: prose sections are [Summary, Components-x,'
}

@test "schema: a target in a class whose guide is none" {
  derive '.targets += [{"class": "secrecy", "value": "PT1H", "decided_in": "#13"}]'
  validate
  only_rule schema
  contains "$stderr" 'a target in class secrecy, whose guide is none'
}

@test "schema: an assessment with no prose_sha256" {
  derive 'del(.provenance.prose_sha256)'
  validate
  only_rule schema
  contains "$stderr" 'provenance.prose_sha256 is not 64 lowercase hex digits'
}

@test "schema: a top-level list that is not an array of objects" {
  derive '.targets = {}'
  validate
  only_rule schema
  contains "$stderr" 'targets is not an array of objects'
}

@test "schema: a json block that is empty, or whose only value is a number, a string or an array, is not one object (#3574)" {
  local value
  for value in '' '5' '"s"' '[]'; do
    cp "$FIX/assessments/valid.md" "$A"
    set_block "$value"
    validate
    only_rule schema
    [ "$stderr" = "protection-needs: schema: the json block is not one valid JSON object" ]
  done
}

@test "schema: a json block whose non-object first value precedes a valid object is not one object (#3574)" {
  local value block
  block="$(the_block)"
  for value in '5' '"s"' '[]'; do
    cp "$FIX/assessments/valid.md" "$A"
    set_block "$value
$block"
    validate
    only_rule schema
    [ "$stderr" = "protection-needs: schema: the json block is not one valid JSON object" ]
  done
}

@test "schema: a json block holding two valid objects is not one object (#3574)" {
  local block
  block="$(the_block)"
  set_block "$block
$block"
  validate
  only_rule schema
  [ "$stderr" = "protection-needs: schema: the json block is not one valid JSON object" ]
}

@test "schema: a json block that does not parse is not one object (#3574)" {
  local value block
  block="$(the_block)"
  for value in '{"schema":' "$block garbage"; do
    cp "$FIX/assessments/valid.md" "$A"
    set_block "$value"
    validate
    only_rule schema
    [ "$stderr" = "protection-needs: schema: the json block is not one valid JSON object" ]
  done
}

@test "schema: a component whose status is neither active nor retired" {
  derive '.components += [{"id": "old-kiosk", "name": "Old kiosk", "status": "gone"}]
          | .changes[0].affects += ["old-kiosk"]'
  validate
  only_rule schema
  contains "$stderr" ': status is gone, expected active or retired'
}

@test "schema: a kind whose status is neither active nor retired" {
  derive '.kinds[3].status = "gone"'
  validate
  only_rule schema
  contains "$stderr" 'kind K-4: status is gone, expected active or retired'
}

@test "schema: a rating whose derivation is not highest, raised or lowered" {
  derive '.rating.secrecy.derivation = "averaged"'
  validate
  only_rule schema
  contains "$stderr" 'rating.secrecy: derivation is averaged, expected highest, raised or lowered'
}

@test "stale-prose: a level changed in the prose and the block not regenerated" {
  sed 's/^- Uptime: Serious (L2), the highest level of any kind\.$/- Uptime: Severe (L3)./' "$A" > "$A.new"
  mv "$A.new" "$A"
  validate
  only_rule stale-prose
  contains "$stderr" 'regenerate the block'
}

@test "the prose of a file with CRLF line endings hashes as LF" {
  sed 's/$/\r/' "$A" > "$A.new" && mv "$A.new" "$A"
  run grep -c $'\r$' "$A"
  [ "$output" -gt 0 ]
  validate
  is_valid
}

# --- ids and dates --------------------------------------------------------------

@test "bad-id-shape: a change id whose number has a leading zero" {
  derive '.changes[0].id = "PC-2026-11-02"'
  validate
  only_rule bad-id-shape
  contains "$stderr" 'PC-2026-11-02 does not match PC-<yyyy>-<mm>-<n>'
}

@test "bad-id-shape: a kind id that is not K-<n>" {
  derive '.kinds[3].id = "K4" | .changes[].affects |= map(if . == "K-4" then "K4" else . end)'
  validate
  only_rule bad-id-shape
  contains "$stderr" 'kind K4 does not match K-<n>'
}

@test "bad-id-shape: a component id that is not a lower-case slug" {
  derive '.components += [{"id": "Old_Kiosk", "name": "Old kiosk", "status": "retired"}]
          | .changes[0].affects += ["Old_Kiosk"]'
  validate
  only_rule bad-id-shape
  contains "$stderr" 'component Old_Kiosk is not a lower-case slug'
}

@test "duplicate-id: two components with one id" {
  derive '.components += [{"id": "web-app", "name": "Second web app", "status": "active"}]'
  validate
  only_rule duplicate-id
  contains "$stderr" 'web-app is used 2 times'
}

@test "duplicate-id: one component with two contributions" {
  derive '.contributions += [.contributions[1]]'
  validate
  only_rule duplicate-id
  contains "$stderr" 'component web-app has 2 contributions'
}

@test "a newline, carriage return or tab in a quoted document string keeps each violation on one line (#3941)" {
  local c
  for c in '\n' '\r' '\t' '\r\n'; do
    cp "$FIX/assessments/valid.md" "$A"
    derive ".schema += \"${c}X\""
    validate
    only_rule schema
    [ "$stderr" = 'protection-needs: schema: schema is protection-needs/v1 X, expected "protection-needs/v1"' ]
  done
  cp "$FIX/assessments/valid.md" "$A"
  derive '.changes[0].id = "PC-2026-11-2\n"'
  validate
  only_rule bad-id-shape
  [ "$stderr" = 'protection-needs: bad-id-shape: PC-2026-11-2  does not match PC-<yyyy>-<mm>-<n>' ]
  cp "$FIX/assessments/valid.md" "$A"
  derive '.components += [{"id": "kiosk\n", "name": "Kiosk", "status": "retired"}] | .changes[0].affects += ["kiosk\n"]'
  validate
  only_rule bad-id-shape
  [ "$stderr" = 'protection-needs: bad-id-shape: component kiosk  is not a lower-case slug' ]
  cp "$FIX/assessments/valid.md" "$A"
  derive '.kinds[3].id = "K-4\n" | .changes[].affects |= map(if . == "K-4" then "K-4\n" else . end)'
  validate
  only_rule bad-id-shape
  [ "$stderr" = 'protection-needs: bad-id-shape: kind K-4  does not match K-<n>' ]
  cp "$FIX/assessments/valid.md" "$A"
  derive '.provenance.prose_sha256 += "\n"'
  validate
  only_rule schema
  [ "$stderr" = 'protection-needs: schema: provenance.prose_sha256 is not 64 lowercase hex digits' ]
}

@test "bad-date: a date ending in a newline is not a calendar date, and the validator still exits 1 (#3941)" {
  derive '.changes[0].date += "\n"'
  validate
  only_rule bad-date
  contains "$stderr" 'is not a calendar date YYYY-MM-DD'
}

@test "bad-date: a change dated on a day the month does not have" {
  derive '.changes[0].date = "2026-11-31"'
  validate
  only_rule bad-date
  contains "$stderr" 'date 2026-11-31 is not a calendar date'
}

@test "bad-date: a change dated outside the month its id names" {
  derive '.changes[0].date = "2026-12-01"'
  validate
  only_rule bad-date
  contains "$stderr" 'PC-2026-11-2: date 2026-12-01 is not in the month its id names'
}

# --- the scheme's classes and levels ---------------------------------------------

@test "unknown-class: a kind rated in a class the scheme does not have" {
  derive '.kinds[0].classes.speed = {"level": "L1", "scenario": "Pages load slowly."}'
  validate
  only_rule unknown-class
  contains "$stderr" 'kind K-1 rates class speed, which the scheme does not have'
}

@test "unknown-level: a kind at a level the scheme does not have" {
  derive '.kinds[2].classes.secrecy.level = "L9"'
  validate
  only_rule unknown-level
  contains "$stderr" 'kind K-3, class secrecy: level L9 is not a level of the scheme'
}

@test "unknown-level: a kind whose level is an array of the scheme's level ids" {
  derive '.kinds[1].classes.uptime.level = ["L2"]'
  validate
  [ "$status" -eq 1 ]
  contains "$stderr" 'protection-needs: unknown-level: kind K-2, class uptime: level '
}

@test "unknown-level: a rating whose level is a number, in a class that has a target" {
  derive '.rating.uptime.level = 2'
  validate
  only_rule unknown-level
  contains "$stderr" 'protection-needs: unknown-level: rating.uptime: level 2 is not a level of the scheme'
}

@test "unknown-level: a rating whose level is an array, in a class that has a target" {
  derive '.rating.uptime.level = ["L2"]'
  validate
  only_rule unknown-level
  contains "$stderr" 'protection-needs: unknown-level: rating.uptime: level ["L2"] is not a level of the scheme'
}

@test "missing-class: an active kind with no level in one class" {
  derive 'del(.kinds[0].classes.uptime)'
  validate
  only_rule missing-class
  contains "$stderr" 'kind K-1 has no level in class uptime'
}

@test "missing-class: the rating with no level for one class" {
  derive 'del(.rating.uptime)'
  validate
  only_rule missing-class
  contains "$stderr" 'the rating has no level for class uptime'
}

@test "missing-scenario: an active kind's level with no scenario" {
  derive '.kinds[0].classes.secrecy.scenario = ""'
  validate
  only_rule missing-scenario
  contains "$stderr" 'kind K-1, class secrecy at L2 says nothing about what would happen'
}

# --- the rating ------------------------------------------------------------------

@test "rating-not-highest: a highest rating below the highest kind" {
  derive '.rating.uptime.level = "L1"'
  validate
  only_rule rating-not-highest
  contains "$stderr" 'class uptime: rated L1 (Routine), but the highest level of any active kind is L2 (Serious)'
}

@test "rating-not-highest: a lowered rating that is not below the highest kind" {
  derive '.rating.uptime = {"level": "L2", "derivation": "lowered", "justification": "Spread over two sites."}'
  validate
  only_rule rating-not-highest
  contains "$stderr" 'class uptime: derivation lowered, but L2 (Serious) is not below'
}

@test "unjustified-derivation: a raised rating with no justification" {
  derive '.rating.secrecy.justification = null'
  validate
  only_rule unjustified-derivation
  contains "$stderr" 'class secrecy: a raised rating needs a written justification'
}

@test "unjustified-derivation: a lowered rating with no justification" {
  derive '.kinds[1].classes.uptime.level = "L3"
          | .rating.uptime = {"level": "L2", "derivation": "lowered", "justification": null}'
  validate
  only_rule unjustified-derivation
  contains "$stderr" 'class uptime: a lowered rating needs a written justification'
}

@test "raised-not-above: a raised rating at the highest kind's level" {
  derive '.rating.secrecy.level = "L2"'
  validate
  only_rule raised-not-above
  contains "$stderr" 'class secrecy: raised to L2 (Serious), which is not above the highest level of any active kind, L2 (Serious)'
}

@test "lowered-too-far: a rating lowered by two levels" {
  derive '.kinds[1].classes.uptime.level = "L3"
          | .rating.uptime = {"level": "L1", "derivation": "lowered", "justification": "Bookings are spread out."}'
  validate
  only_rule lowered-too-far
  contains "$stderr" 'class uptime: lowered to L1 (Routine), more than one level below'
}

@test "a rating lowered by one level, with its justification, passes" {
  derive '.kinds[1].classes.uptime.level = "L3"
          | .rating.uptime = {"level": "L2", "derivation": "lowered", "justification": "Bookings are spread out."}'
  validate
  is_valid
}

# --- coverage and contributions --------------------------------------------------

@test "kind-unhandled: a kind no component handles" {
  derive '.contributions[0].handles -= ["K-1"]'
  validate
  only_rule kind-unhandled
  contains "$stderr" 'kind K-1 is handled by no active component'
}

@test "component-without-contribution: an active component with no contribution" {
  derive 'del(.contributions[1])'
  validate
  only_rule component-without-contribution
  contains "$stderr" 'component web-app has no contribution'
}

@test "unresolved-id: a contribution that handles a kind the assessment does not have" {
  derive '.contributions[1].handles += ["K-9"]'
  validate
  only_rule unresolved-id
  contains "$stderr" 'contribution of web-app handles K-9, which no kind has'
}

@test "unresolved-id: a change that affects an id the assessment does not have" {
  derive '.changes[1].affects += ["K-9"]'
  validate
  only_rule unresolved-id
  contains "$stderr" 'PC-2026-11-1 affects K-9, which no kind or component has'
}

@test "nobody-breaks: a class above the lowest level that no component breaks" {
  derive '.contributions[0].classes.uptime.contribution = "degrades"'
  validate
  only_rule nobody-breaks
  contains "$stderr" 'class uptime is rated L2 (Serious), above the lowest level, but no active component breaks it'
}

@test "a class at the lowest level needs no component that breaks it" {
  derive '.kinds[1].classes.uptime.level = "L1" | .rating.uptime.level = "L1"
          | .contributions[0].classes.uptime.contribution = "degrades"'
  validate
  is_valid
}

# --- targets ---------------------------------------------------------------------

@test "target-too-weak: PT8H against a level that tolerates PT4H" {
  derive '.kinds[1].classes.uptime.level = "L3" | .rating.uptime.level = "L3" | .targets[0].value = "PT8H"'
  validate
  only_rule target-too-weak
  contains "$stderr" 'the target of class uptime is PT8H (28800s), longer than the L3 (Severe) rating tolerates (14400s)'
}

@test "a target of PT4H against a level that tolerates PT4H passes" {
  derive '.kinds[1].classes.uptime.level = "L3" | .rating.uptime.level = "L3" | .targets[0].value = "PT4H"'
  validate
  is_valid
}

@test "a target written another way for the level's own duration passes: PT24H at P1D" {
  derive '.targets[0].value = "PT24H"'
  validate
  is_valid
}

@test "bad-duration: a target in months" {
  derive '.targets[0].value = "P1M"'
  validate
  only_rule bad-duration
  contains "$stderr" 'the target of class uptime: P1M: months and years have no fixed length'
}

@test "bad-duration: a target whose value is the empty string" {
  derive '.targets[0].value = ""'
  validate
  only_rule bad-duration
  contains "$stderr" 'the target of class uptime: : not a duration'
}

# --- retired entries --------------------------------------------------------------

@test "retired-unnamed: a retired kind no change names" {
  derive '.changes[0].affects = [] | .changes[1].affects -= ["K-4"]'
  validate
  only_rule retired-unnamed
  contains "$stderr" 'K-4 is retired but no change names it in affects'
}

@test "a retired kind with the highest level does not raise the rating" {
  derive '.kinds[3].classes.uptime.level = "L3"'
  validate
  is_valid
}

@test "a retired kind no component handles is not kind-unhandled" {
  # K-4 is retired in the fixture, and no contribution handles it
  run jq -r '[.contributions[].handles[] | select(. == "K-4")] | length' \
    <(awk '/^```json$/ { f = 1; next } f && /^```$/ { exit } f' "$A")
  [ "$output" = "0" ]
  validate
  is_valid
}

@test "a retired component takes no part in coverage or breaks" {
  derive '.components += [{"id": "kiosk", "name": "Kiosk", "status": "retired"}]
          | .contributions += [{"component": "kiosk", "handles": ["K-1"],
              "classes": {"secrecy": {"contribution": "breaks", "reason": "Shows guest names."},
                          "uptime": {"contribution": "breaks", "reason": "Walk-ins stop."}}}]
          | .changes[0].affects += ["kiosk"]
          | .contributions[0].classes.uptime.contribution = "degrades"
          | .contributions[0].handles -= ["K-1"]'
  validate
  [ "$status" -eq 1 ]
  [ "${#stderr_lines[@]}" -eq 2 ]
  contains "$stderr" 'protection-needs: kind-unhandled: kind K-1 is handled by no active component'
  contains "$stderr" 'protection-needs: nobody-breaks: class uptime is rated L2 (Serious)'
}

@test "a retired component with no contribution is not component-without-contribution" {
  derive '.components += [{"id": "kiosk", "name": "Kiosk", "status": "retired"}] | .changes[0].affects += ["kiosk"]'
  validate
  is_valid
}

@test "two violations are both reported" {
  derive '.rating.secrecy.justification = null | .targets[0].value = "P1M"'
  validate
  [ "$status" -eq 1 ]
  [ "${#stderr_lines[@]}" -eq 2 ]
  contains "$stderr" 'protection-needs: unjustified-derivation: '
  contains "$stderr" 'protection-needs: bad-duration: '
}

# --- the scheme: found, versioned -------------------------------------------------

@test "exit 6: an otherwise valid assessment that records another scheme version is stale" {
  git_t init -q
  git_t add docs/product/protection-scheme.yaml
  git_t commit -q -m scheme
  validate
  [ "$status" -eq 6 ]
  [ -z "$output" ]
  [ "${#stderr_lines[@]}" -eq 1 ]
  starts_with "$stderr" 'protection-needs: stale: the assessment records scheme version null'
  contains "$stderr" "is now at $(git_t rev-parse HEAD)"
}

@test "an assessment that records the scheme's current version passes" {
  git_t init -q
  git_t add docs/product/protection-scheme.yaml
  git_t commit -q -m scheme
  local v
  v="$(git_t rev-parse HEAD)"
  # a later commit that leaves the scheme alone does not move its version
  git_t commit -q --allow-empty -m later
  derive ".scheme.version = \"$v\""
  validate
  is_valid
}

@test "a scheme changed in two commits has the later one as its version" {
  git_t init -q
  git_t add docs/product/protection-scheme.yaml
  git_t commit -q -m scheme
  printf '# a comment\n' >> docs/product/protection-scheme.yaml
  git_t commit -q -a -m 'scheme again'
  derive ".scheme.version = \"$(git_t rev-parse HEAD)\""
  validate
  is_valid
}

@test "a scheme no commit holds has version null in a repository with history" {
  git_t init -q
  git_t commit -q --allow-empty -m first
  validate
  is_valid
}

@test "under log.showSignature, a signed scheme commit is still the current version, not stale (#3575)" {
  local k="$BATS_TEST_TMPDIR/key"
  ssh-keygen -q -t ed25519 -N '' -C t -f "$k"
  printf 't@example.invalid %s\n' "$(cat "$k.pub")" > "$BATS_TEST_TMPDIR/allowed"
  git_t init -q
  git_t config gpg.format ssh
  git_t config user.signingkey "$k"
  git_t config gpg.ssh.allowedSignersFile "$BATS_TEST_TMPDIR/allowed"
  git_t config log.showSignature true
  git_t add docs/product/protection-scheme.yaml
  git_t -c commit.gpgsign=true commit -q -m scheme
  local v
  v="$(git_t rev-parse HEAD)"
  # the precondition the fix answers: git log now prints the signature before the hash
  run git_t log -1 --format=%H -- docs/product/protection-scheme.yaml
  [ "$status" -eq 0 ]
  [ "${lines[0]}" != "$v" ]
  [ "${lines[${#lines[@]}-1]}" = "$v" ]
  derive ".scheme.version = \"$v\""
  validate
  is_valid
}

@test "the scheme is looked up from the git work tree holding the assessment, not the current directory" {
  git_t init -q
  cd "$BATS_TEST_TMPDIR"
  validate
  is_valid
}

@test "a stale assessment with a violation exits 1, not 6" {
  git_t init -q
  git_t add docs/product/protection-scheme.yaml
  git_t commit -q -m scheme
  derive '.targets[0].value = "P1M"'
  validate
  only_rule bad-duration
}

@test "exit 3: no scheme found" {
  rm "$T/docs/product/protection-scheme.yaml"
  validate
  [ "$status" -eq 3 ]
  starts_with "$stderr" 'protection-needs: no scheme: '
}

@test "exit 4: a declared submodule that is not initialised names the fix" {
  rm "$T/docs/product/protection-scheme.yaml"
  printf '[submodule "policy"]\n\tpath = policy\n\turl = https://example.invalid/policy.git\n' > "$T/.gitmodules"
  mkdir "$T/policy"
  validate
  [ "$status" -eq 4 ]
  contains "$stderr" 'git submodule update --init'
}

@test "the scheme found in a linked submodule is used" {
  rm "$T/docs/product/protection-scheme.yaml"
  printf '[submodule "policy"]\n\tpath = policy\n\turl = https://example.invalid/policy.git\n' > "$T/.gitmodules"
  mkdir -p "$T/policy/docs/product"
  cp "$FIX/valid.yaml" "$T/policy/docs/product/protection-scheme.yaml"
  validate
  is_valid
  # its version is read in the submodule's own repository
  git -C "$T/policy" init -q
  git -C "$T/policy" add docs/product/protection-scheme.yaml
  git -C "$T/policy" -c user.name=t -c user.email=t@example.invalid -c commit.gpgsign=false commit -q -m scheme
  validate
  [ "$status" -eq 6 ]
  derive ".scheme.version = \"$(git -C "$T/policy" rev-parse HEAD)\""
  validate
  is_valid
}

@test "exit 2: the scheme's path under a declared submodule's mount is not no scheme" {
  printf '[submodule "docs"]\n\tpath = docs\n\turl = https://example.invalid/docs.git\n' > "$T/.gitmodules"
  validate
  [ "$status" -eq 2 ]
  contains "$stderr" 'docs/product/protection-scheme.yaml lies inside submodule docs'
}

@test "--scheme names the scheme in place of the lookup" {
  mv "$T/docs/product/protection-scheme.yaml" "$BATS_TEST_TMPDIR/my scheme.yaml"
  run --separate-stderr zsh "$S" --scheme "$BATS_TEST_TMPDIR/my scheme.yaml" "$A"
  is_valid
}

@test "exit 2: an invalid scheme is no verdict on the assessment" {
  yq -i '.levels[2].id = "L2"' "$T/docs/product/protection-scheme.yaml"
  validate
  [ "$status" -eq 2 ]
  contains "$stderr" 'is invalid; fix it before assessing against it'
  contains "$stderr" 'protection-scheme: duplicate-id: '
}

@test "exit 2: usage errors and an unreadable file" {
  run --separate-stderr zsh "$S"
  [ "$status" -eq 2 ]
  run --separate-stderr zsh "$S" "$T/missing.md"
  [ "$status" -eq 2 ]
  contains "$stderr" 'cannot read'
  run --separate-stderr zsh "$S" --scheme
  [ "$status" -eq 2 ]
  run --separate-stderr zsh "$S" --bogus "$A"
  [ "$status" -eq 2 ]
  contains "$stderr" 'unknown flag: --bogus'
  run --separate-stderr zsh "$S" --scheme "$FIX/valid.yaml" --scheme "$FIX/valid.yaml" "$A"
  [ "$status" -eq 2 ]
  contains "$stderr" '--scheme given more than once'
}

@test "--help prints the usage and exits 0" {
  run --separate-stderr zsh "$S" --help
  [ "$status" -eq 0 ]
  [ "$output" = "usage: validate-protection-needs.zsh [--scheme <scheme.yaml>] <assessment.md>" ]
}
