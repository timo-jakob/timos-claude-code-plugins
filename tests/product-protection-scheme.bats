#!/usr/bin/env bats
#
# The protection scheme (#3270, task 1 of #3269):
# product/scripts/validate-protection-scheme.zsh checks one scheme against
# `protection-scheme/v1` (ARCHITECTURE.md, *Protection scheme*) and reports
# every violation as `protection-scheme: <rule>: <detail>`;
# product/scripts/duration-seconds.zsh turns a scheme's durations into seconds.
#
# Invented fixtures are committed under tests/fixtures/product-protection/: one
# valid scheme and one file per rule, each derived from the valid one and
# breaking exactly that rule. Cases that need a further variant derive it from
# the valid scheme with yq, in the test's own temporary directory.

bats_require_minimum_version 1.5.0

load assertions

setup() {
  unset GIT_DIR GIT_WORK_TREE GIT_COMMON_DIR GIT_INDEX_FILE GITHUB_ACTIONS
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  S="$REPO_ROOT/product/scripts/validate-protection-scheme.zsh"
  D="$REPO_ROOT/product/scripts/duration-seconds.zsh"
  FIX="$REPO_ROOT/tests/fixtures/product-protection"
  ARCH="$REPO_ROOT/ARCHITECTURE.md"
  V="$BATS_TEST_TMPDIR/scheme.yaml"
  cp "$FIX/valid.yaml" "$V"
}

# derive <yq-expression> — edit the temporary copy of the valid scheme
derive() {
  yq -i "$1" "$V"
}

# only_rule <rule> — the last run exited 1 with exactly one stderr line, for <rule>
only_rule() {
  [ "$status" -eq 1 ]
  [ -z "$output" ]
  [ "${#stderr_lines[@]}" -eq 1 ]
  starts_with "$stderr" "protection-scheme: $1: "
}

# fixture <rule> — validate the committed fixture named after <rule>, which
# breaks exactly that rule
fixture() {
  run --separate-stderr zsh "$S" "$FIX/$1.yaml"
  only_rule "$1"
}

# seconds <duration> — the seconds duration-seconds.zsh prints, failing the
# test on any other exit
seconds() {
  run --separate-stderr zsh "$D" "$1"
  [ "$status" -eq 0 ]
  [ -z "$stderr" ]
}

# --- the validator ----------------------------------------------------------

@test "the valid scheme passes" {
  run --separate-stderr zsh "$S" "$FIX/valid.yaml"
  [ "$status" -eq 0 ]
  [ "$output" = "protection-scheme: valid" ]
  [ -z "$stderr" ]
}

@test "schema: a scheme whose schema is not protection-scheme/v1" {
  fixture schema
  contains "$stderr" 'schema is protection-scheme/v2, expected "protection-scheme/v1"'
}

@test "duplicate-id: two classes with one id" {
  fixture duplicate-id
  contains "$stderr" 'class id uptime is used more than once'
}

@test "duplicate-id: two levels with one id" {
  derive '.levels[2].id = "L2"'
  run --separate-stderr zsh "$S" "$V"
  only_rule duplicate-id
  contains "$stderr" 'protection-scheme: duplicate-id: level id L2 is used more than once'
}

@test "missing-level-entry: a class without an entry for a declared level" {
  fixture missing-level-entry
  contains "$stderr" 'class secrecy has no entry for level L2 (Serious)'
}

@test "damage-not-increasing: an overlap names the class and both levels" {
  fixture damage-not-increasing
  contains "$stderr" 'class secrecy: level L2 (Serious) bound 5000 is not above level L1 (Routine) bound 10000'
}

@test "damage-not-increasing: an equal bound on two levels overlaps too" {
  derive '.classes[0].levels.L2.damage_up_to = 10000'
  run --separate-stderr zsh "$S" "$V"
  only_rule damage-not-increasing
  contains "$stderr" 'level L2 (Serious) bound 10000 is not above level L1 (Routine) bound 10000'
}

@test "damage-not-increasing: an unbounded level under a bounded one overlaps it" {
  derive '.classes[1].levels.L1.damage_up_to = null'
  run --separate-stderr zsh "$S" "$V"
  only_rule damage-not-increasing
  contains "$stderr" 'class uptime: level L1 (Routine) is unbounded, so it overlaps level L2 (Serious) above it'
}

@test "a hole between two levels cannot be written: a level has no lower bound field" {
  derive '.classes[0].levels.L2.damage_from = 20000'
  run --separate-stderr zsh "$S" "$V"
  only_rule schema
  contains "$stderr" 'class secrecy, level L2 (Serious): an entry is exactly criteria (non-empty text), damage_up_to and tolerates'
}

@test "schema: a level entry whose criteria is empty" {
  derive '.classes[0].levels.L1.criteria = ""'
  run --separate-stderr zsh "$S" "$V"
  only_rule schema
  contains "$stderr" 'class secrecy, level L1 (Routine): an entry is exactly criteria (non-empty text), damage_up_to and tolerates'
}

@test "schema: a level entry that leaves out tolerates or damage_up_to" {
  derive 'del(.classes[0].levels.L1.tolerates)'
  run --separate-stderr zsh "$S" "$V"
  only_rule schema
  contains "$stderr" 'class secrecy, level L1 (Routine): an entry is exactly criteria'

  cp "$FIX/valid.yaml" "$V"
  derive 'del(.classes[0].levels.L1.damage_up_to)'
  run --separate-stderr zsh "$S" "$V"
  only_rule schema
  contains "$stderr" 'class secrecy, level L1 (Routine): an entry is exactly criteria'
}

@test "a class judged by its criteria alone carries no bound on any level and passes" {
  derive '.classes[0].levels[].damage_up_to = null'
  run --separate-stderr zsh "$S" "$V"
  [ "$status" -eq 0 ]
  [ "$output" = "protection-scheme: valid" ]
}

@test "top-level-bounded: the highest level has a damage bound" {
  fixture top-level-bounded
  contains "$stderr" 'class secrecy: the highest level L3 (Severe) has damage_up_to 1000000'
}

@test "duration-not-stricter: a longer duration above a shorter one" {
  fixture duration-not-stricter
  contains "$stderr" 'class uptime: level L3 (Severe) tolerates P2D (172800s), not less than level L2 (Serious) with P1D (86400s)'
}

@test "duration-not-stricter: the same length written two ways is not stricter" {
  derive '.classes[1].levels.L2.tolerates = "P1W" | .classes[1].levels.L1.tolerates = "P7D"'
  run --separate-stderr zsh "$S" "$V"
  only_rule duration-not-stricter
  contains "$stderr" 'level L2 (Serious) tolerates P1W (604800s), not less than level L1 (Routine) with P7D (604800s)'
}

@test "duration-not-stricter: anything tolerated above a level that has a duration" {
  derive '.classes[1].levels.L3.tolerates = null'
  run --separate-stderr zsh "$S" "$V"
  only_rule duration-not-stricter
  contains "$stderr" 'class uptime: level L3 (Severe) tolerates anything, above level L2 (Serious) which has a duration'
}

@test "a null duration below every level that has one passes" {
  derive '.classes[1].levels.L1.tolerates = null'
  run --separate-stderr zsh "$S" "$V"
  [ "$status" -eq 0 ]
  [ "$output" = "protection-scheme: valid" ]
}

@test "guide-without-duration: a duration class that tolerates nothing anywhere" {
  fixture guide-without-duration
  contains "$stderr" 'class uptime: guide is duration, but no level has a tolerates'
}

@test "bad-duration: a month, with the reason" {
  fixture bad-duration
  contains "$stderr" 'class uptime, level L2 (Serious): tolerates P1M: months and years have no fixed length'
}

@test "bad-duration: a tolerates that is not a string" {
  derive '.classes[1].levels.L2.tolerates = 24'
  run --separate-stderr zsh "$S" "$V"
  only_rule bad-duration
  contains "$stderr" 'tolerates 24 is not a duration string'
}

@test "bad-amount: a fraction" {
  fixture bad-amount
  contains "$stderr" 'class secrecy, level L2 (Serious): damage_up_to 2500.5 is not a whole number of EUR'
}

@test "bad-amount: a negative number and a string" {
  derive '.classes[0].levels.L1.damage_up_to = -1 | .classes[1].levels.L1.damage_up_to = "10000"'
  run --separate-stderr zsh "$S" "$V"
  [ "$status" -eq 1 ]
  [ "${#stderr_lines[@]}" -eq 2 ]
  contains "$stderr" 'protection-scheme: bad-amount: class secrecy, level L1 (Routine): damage_up_to -1'
  contains "$stderr" 'protection-scheme: bad-amount: class uptime, level L1 (Routine): damage_up_to "10000"'
}

@test "bad-amount: a whole-valued amount with a decimal point is not a YAML integer (#3570)" {
  derive '.classes[0].levels.L2.damage_up_to = 250.000'
  grep -q 'damage_up_to: 250.000$' "$V"
  run --separate-stderr zsh "$S" "$V"
  only_rule bad-amount
  [ "$stderr" = 'protection-scheme: bad-amount: class secrecy, level L2 (Serious): damage_up_to 250.000 is not a whole number of EUR written as a YAML integer: write it with no decimal point and no exponent' ]
}

@test "bad-amount: a whole-valued amount with an exponent is not a YAML integer (#3570)" {
  derive '.classes[1].levels.L1.damage_up_to = 1e4'
  grep -q 'damage_up_to: 1e4$' "$V"
  run --separate-stderr zsh "$S" "$V"
  only_rule bad-amount
  [ "$stderr" = 'protection-scheme: bad-amount: class uptime, level L1 (Routine): damage_up_to 1e4 is not a whole number of EUR written as a YAML integer: write it with no decimal point and no exponent' ]
}

@test "an integer amount written as a YAML alias is still a bound (#3570)" {
  derive '.classes[0].levels.L1.damage_up_to anchor = "cap" | .classes[1].levels.L1.damage_up_to alias = "cap"'
  grep -q 'damage_up_to: \*cap$' "$V"
  run --separate-stderr zsh "$S" "$V"
  [ "$status" -eq 0 ]
  [ "$output" = 'protection-scheme: valid' ]
  [ -z "$stderr" ]
}

@test "bad-duration: a tolerates of --help or -h is no duration, and no arithmetic error is printed (#3570)" {
  local v
  for v in --help -h; do
    cp "$FIX/valid.yaml" "$V"
    derive ".classes[1].levels.L2.tolerates = \"$v\""
    run --separate-stderr zsh "$S" "$V"
    only_rule bad-duration
    [ "$stderr" = "protection-scheme: bad-duration: class uptime, level L2 (Serious): tolerates $v: not an ISO-8601 duration: it must begin with P" ]
  done
}

@test "a scheme with two violations reports both" {
  run --separate-stderr zsh "$S" "$FIX/two-violations.yaml"
  [ "$status" -eq 1 ]
  [ -z "$output" ]
  [ "${#stderr_lines[@]}" -eq 2 ]
  [ "${stderr_lines[0]}" = 'protection-scheme: duplicate-id: class id secrecy is used more than once' ]
  starts_with "${stderr_lines[1]}" 'protection-scheme: top-level-bounded: class secrecy: the highest level L3 (Severe)'
}

@test "schema: a tolerates in a class whose guide is none" {
  derive '.classes[0].levels.L1.tolerates = "P1D"'
  run --separate-stderr zsh "$S" "$V"
  only_rule schema
  contains "$stderr" "class secrecy, level L1 (Routine): tolerates is set, but the class's guide is none"
}

@test "schema: an entry for a level the scheme does not declare" {
  derive '.classes[0].levels.L9 = .classes[0].levels.L1'
  run --separate-stderr zsh "$S" "$V"
  only_rule schema
  contains "$stderr" 'class secrecy has an entry for L9, which is not a declared level'
}

@test "schema: an unknown guide, and a duration guide without its label" {
  derive '.classes[0].guide = "money" | .classes[1].guide_label = null'
  run --separate-stderr zsh "$S" "$V"
  [ "$status" -eq 1 ]
  [ "${#stderr_lines[@]}" -eq 2 ]
  contains "$stderr" 'protection-scheme: schema: class secrecy: guide is money, expected none or duration'
  contains "$stderr" 'protection-scheme: schema: class uptime: guide duration needs a guide_label naming the duration'
}

@test "schema: no currency, no levels and no classes" {
  printf 'schema: protection-scheme/v1\n' > "$V"
  run --separate-stderr zsh "$S" "$V"
  [ "$status" -eq 1 ]
  [ "${#stderr_lines[@]}" -eq 3 ]
  contains "$stderr" 'protection-scheme: schema: currency must be a non-empty string'
  contains "$stderr" 'protection-scheme: schema: levels must be a non-empty list, lowest level first'
  contains "$stderr" 'protection-scheme: schema: classes must be a non-empty list'
}

@test "schema: classes but no levels reports the missing scale alone" {
  derive 'del(.levels)'
  run --separate-stderr zsh "$S" "$V"
  only_rule schema
  contains "$stderr" 'protection-scheme: schema: levels must be a non-empty list, lowest level first'
}

@test "schema: an unknown top-level field" {
  derive '.extra = 1'
  run --separate-stderr zsh "$S" "$V"
  only_rule schema
  contains "$stderr" 'protection-scheme: schema: unknown top-level field: extra'
}

@test "schema: a level with an extra field, and a level without a name" {
  derive '.levels[1].rank = 2'
  run --separate-stderr zsh "$S" "$V"
  only_rule schema
  contains "$stderr" 'levels[1] must be exactly an id and a name, both non-empty strings'
  cp "$FIX/valid.yaml" "$V"
  derive 'del(.levels[1].name)'
  run --separate-stderr zsh "$S" "$V"
  only_rule schema
  contains "$stderr" 'levels[1] must be exactly an id and a name, both non-empty strings'
}

@test "schema: a class that is not a mapping" {
  derive '.classes += ["junk"]'
  run --separate-stderr zsh "$S" "$V"
  only_rule schema
  contains "$stderr" 'protection-scheme: schema: classes[2] must be a mapping'
}

@test "schema: a class without an id" {
  derive 'del(.classes[0].id)'
  run --separate-stderr zsh "$S" "$V"
  only_rule schema
  contains "$stderr" 'protection-scheme: schema: classes[0] has no id'
}

@test "schema: a class with an unknown field" {
  derive '.classes[0].owner = "x"'
  run --separate-stderr zsh "$S" "$V"
  only_rule schema
  contains "$stderr" 'protection-scheme: schema: class secrecy has an unknown field: owner'
}

@test "schema: a class without a name" {
  derive 'del(.classes[0].name)'
  run --separate-stderr zsh "$S" "$V"
  only_rule schema
  contains "$stderr" 'protection-scheme: schema: class secrecy has no name'
}

@test "schema: a none class whose guide_label is not a string" {
  derive '.classes[0].guide_label = 5'
  run --separate-stderr zsh "$S" "$V"
  only_rule schema
  contains "$stderr" 'protection-scheme: schema: class secrecy: guide_label must be a string or null'
}

@test "schema: a class whose levels is not a mapping" {
  derive '.classes[0].levels = []'
  run --separate-stderr zsh "$S" "$V"
  only_rule schema
  contains "$stderr" 'protection-scheme: schema: class secrecy: levels must be a mapping of level id to entry'
}

@test "schema: a file that does not parse as YAML is a verdict, not a usage error" {
  printf 'levels: [unclosed\n' > "$V"
  run --separate-stderr zsh "$S" "$V"
  only_rule schema
  contains "$stderr" 'not a YAML document'
  printf -- '- just\n- a list\n' > "$V"
  run --separate-stderr zsh "$S" "$V"
  only_rule schema
  contains "$stderr" 'expected one YAML mapping at the top level'
}

@test "no class, level name or level count is hard-coded: an invented five-level, one-class scheme passes" {
  cat > "$V" <<'EOF'
schema: protection-scheme/v1
currency: CHF
levels:
  - { id: a, name: Faint }
  - { id: b, name: Mild }
  - { id: c, name: Marked }
  - { id: d, name: Grave }
  - { id: e, name: Ruinous }
classes:
  - id: recall
    name: Recall
    guide: duration
    guide_label: Tolerable gap
    levels:
      a: { criteria: Nobody notices., damage_up_to: 10, tolerates: P4W }
      b: { criteria: One team notices., damage_up_to: 100, tolerates: P2W }
      c: { criteria: A customer notices., damage_up_to: 1000, tolerates: P2D }
      d: { criteria: Many customers notice., damage_up_to: 10000, tolerates: PT8H }
      e: { criteria: The press notices., damage_up_to: null, tolerates: PT15M }
EOF
  run --separate-stderr zsh "$S" "$V"
  [ "$status" -eq 0 ]
  [ "$output" = "protection-scheme: valid" ]
  # and neither script names a fixture's class or level
  local f w
  for f in "$S" "$D"; do
    for w in secrecy uptime Routine Serious Severe L1 L2 L3; do
      run grep -c -w -- "$w" "$f"
      [ "$output" = 0 ]
    done
  done
}

@test "a path with spaces works" {
  mkdir -p "$BATS_TEST_TMPDIR/a policy dir"
  cp "$FIX/valid.yaml" "$BATS_TEST_TMPDIR/a policy dir/the scheme.yaml"
  run --separate-stderr zsh "$S" "$BATS_TEST_TMPDIR/a policy dir/the scheme.yaml"
  [ "$status" -eq 0 ]
  [ "$output" = "protection-scheme: valid" ]
}

@test "exit 2: no file, two files, an unknown flag, an unreadable file" {
  run --separate-stderr zsh "$S"
  [ "$status" -eq 2 ]
  contains "$stderr" 'a scheme file is required'
  run --separate-stderr zsh "$S" "$V" "$V"
  [ "$status" -eq 2 ]
  contains "$stderr" 'more than one scheme given'
  run --separate-stderr zsh "$S" --strict "$V"
  [ "$status" -eq 2 ]
  contains "$stderr" 'unknown flag: --strict'
  run --separate-stderr zsh "$S" "$BATS_TEST_TMPDIR/absent.yaml"
  [ "$status" -eq 2 ]
  contains "$stderr" 'cannot read:'
}

@test "--help prints the usage and exits 0 on both scripts; -- ends the validator's flags" {
  run --separate-stderr zsh "$S" --help
  [ "$status" -eq 0 ]
  [ "$output" = 'usage: validate-protection-scheme.zsh <scheme.yaml>' ]
  run --separate-stderr zsh "$D" -h
  [ "$status" -eq 0 ]
  [ "$output" = 'usage: duration-seconds.zsh <duration>' ]
  run --separate-stderr zsh "$S" -- "$V"
  [ "$status" -eq 0 ]
  [ "$output" = "protection-scheme: valid" ]
}

@test "exit 2: a missing yq is no verdict on the scheme" {
  local bin="$BATS_TEST_TMPDIR/bin" t
  mkdir -p "$bin"
  for t in jq zsh head mktemp rm sed; do ln -s "$(command -v "$t")" "$bin/$t"; done
  run --separate-stderr env PATH="$bin" zsh "$S" "$V"
  [ "$status" -eq 2 ]
  contains "$stderr" 'yq is not on PATH'
}

@test "exit 2: a missing jq is no verdict on the scheme" {
  local bin="$BATS_TEST_TMPDIR/bin" t
  mkdir -p "$bin"
  for t in yq zsh head mktemp rm sed; do ln -s "$(command -v "$t")" "$bin/$t"; done
  run --separate-stderr env PATH="$bin" zsh "$S" "$V"
  [ "$status" -eq 2 ]
  contains "$stderr" 'jq is not on PATH'
}

@test "exit 2: a missing sibling script is no verdict on the scheme" {
  mkdir -p "$BATS_TEST_TMPDIR/solo"
  cp "$S" "$BATS_TEST_TMPDIR/solo/"
  run --separate-stderr zsh "$BATS_TEST_TMPDIR/solo/validate-protection-scheme.zsh" "$V"
  [ "$status" -eq 2 ]
  contains "$stderr" 'a sibling script is missing'
}

# --- durations --------------------------------------------------------------

@test "P14D and P2W are the same number of seconds" {
  seconds P14D
  local a="$output"
  seconds P2W
  [ "$output" = "$a" ]
  [ "$a" = 1209600 ]
}

@test "PT24H and P1D are the same number of seconds" {
  seconds PT24H
  local a="$output"
  seconds P1D
  [ "$output" = "$a" ]
  [ "$a" = 86400 ]
}

@test "weeks, days, hours and minutes combine, and M after T is minutes" {
  seconds P1W2D
  [ "$output" = 777600 ]
  seconds P1DT12H
  [ "$output" = 129600 ]
  seconds PT1H30M
  [ "$output" = 5400 ]
  seconds PT1M
  [ "$output" = 60 ]
}

@test "a month and a year exit 2 with the reason" {
  local v
  for v in P1M P1Y P1Y2D; do
    run --separate-stderr zsh "$D" "$v"
    [ "$status" -eq 2 ]
    [ -z "$output" ]
    [ "${stderr_lines[0]}" = "duration: unsupported: $v" ]
    [ "${stderr_lines[1]}" = 'duration: months and years have no fixed length: write weeks, days, hours or minutes' ]
  done
}

@test "seconds exit 2 with the reason" {
  run --separate-stderr zsh "$D" PT30S
  [ "$status" -eq 2 ]
  [ "${stderr_lines[0]}" = 'duration: unsupported: PT30S' ]
  contains "${stderr_lines[1]}" 'seconds are finer than a protection scheme measures'
}

@test "anything else that is not such a duration exits 2" {
  local v
  for v in P PT P1DT 1D P1.5D P2D1W PT5M2H p1d P-1D; do
    run --separate-stderr zsh "$D" "$v"
    [ "$status" -eq 2 ]
    [ "${stderr_lines[0]}" = "duration: unsupported: $v" ]
  done
}

@test "duration-seconds.zsh takes exactly one argument" {
  run --separate-stderr zsh "$D"
  [ "$status" -eq 2 ]
  contains "$stderr" 'usage:'
  run --separate-stderr zsh "$D" P1D P2D
  [ "$status" -eq 2 ]
}

# --- the contract in ARCHITECTURE.md ----------------------------------------

# section — the contract section, from its heading to the next `## `, flattened
section() {
  awk '/^## Protection scheme \(`protection-scheme\/v1`\)$/ { f = 1; print; next }
       f && /^## / { exit } f' "$ARCH" | tr -s '[:space:]' ' '
}

@test "the contract section comes right after the charter contract" {
  local next
  next="$(awk '/^```/ { fence = !fence; next } fence { next }
               /^## Product charter contract/ { f = 1; next } f && /^## / { print; exit }' "$ARCH")"
  [ "$next" = '## Protection scheme (`protection-scheme/v1`)' ]
}

@test "the contract states the boundary rule, the owner's gap duty and no hard-coded scale" {
  local s
  s="$(section)"
  contains "$s" '**A value on a boundary belongs to the lower level.**'
  contains "$s" '**The owner closes any gap of a written policy when writing the file.**'
  contains "$s" '**The family hard-codes no class, no level name and no level count.**'
  contains "$s" '**A level holds only an upper bound, so no hole can be written.**'
  contains "$s" 'The same length written two ways is equal (`P14D` and `P2W`, `PT24H` and `P1D`). Months and years are rejected'
}

@test "the contract states where the scheme lives, the class fields and the validator's exits" {
  local s
  s="$(section)"
  contains "$s" 'It lives at `docs/product/protection-scheme.yaml` in a target repo, found through the product-document lookup'
  contains "$s" 'so it may sit in a linked policy repository.'
  contains "$s" '| `levels` | object[] | the levels, lowest first, each exactly `id` and `name` |'
  contains "$s" 'a `none` class'"'"'s `guide_label` may be null.'
  contains "$s" 'an entry of exactly three fields: `criteria` (text), `damage_up_to` (a whole, non-negative amount written as a YAML integer, with no decimal point and no exponent, or null) and `tolerates` (a duration, or null; always null in a `none` class).'
  contains "$s" '| `bad-amount` | a `damage_up_to` that is not a whole, non-negative number written as a YAML integer: `250.000` and `1e4` are whole-valued but are not integers |'
  contains "$(tr -s '[:space:]' ' ' < "$REPO_ROOT/docs/reference/protection-contracts.md")" 'a whole, non-negative amount written as a YAML integer, with no decimal point and no exponent; `null` on the top level'
  contains "$s" 'It exits 0 on a valid file, printing `protection-scheme: valid`, and 1 on an invalid one'
  contains "$s" 'It exits 2 on a usage error or an unreadable file; a missing `yq` or `jq` exits 2 too'
  contains "$s" 'A file that does not parse as YAML is a `schema` violation.'
}

@test "the contract's invented example is itself a valid scheme" {
  awk '/^## Protection scheme \(`protection-scheme\/v1`\)$/ { f = 1 }
       f && /^```yaml$/ { y = 1; next } y && /^```$/ { exit } y' "$ARCH" > "$V"
  [ -s "$V" ]
  run --separate-stderr zsh "$S" "$V"
  [ "$status" -eq 0 ]
  [ "$output" = "protection-scheme: valid" ]
}

@test "the contract's rule table and the validator's header name the same rules" {
  local table header
  table="$(awk '/^### The validator \(`validate-protection-scheme\.zsh`\)$/ { f = 1; next } f && /^##/ { exit }
                f && /^\| `[a-z-]+` \|/ { split($0, c, "`"); print c[2] }' "$ARCH" | sort)"
  # the header's list runs from `where <rule> is one of` to the line ending in a period
  header="$(awk '/where <rule> is one of/ { f = 1; sub(/.*one of/, "") } f { print } f && /\.$/ { exit }' "$S" \
    | tr -d '#.' | tr ',' '\n' | tr -s ' ' | sed 's/^ //; s/ $//' | grep -v '^$' | sort)"
  [ -n "$table" ]
  [ "$table" = "$header" ]
  [ "$(printf '%s\n' "$table" | wc -l | tr -d ' ')" = 9 ]
}
