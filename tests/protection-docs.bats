#!/usr/bin/env bats
#
# The protection-needs pages (#3276, epic #3269): two how-tos, the contracts
# reference and the explanation.
#
# The reference page's tables are held to the two validators themselves: the
# rules come from the calls that report a violation, the exit codes from the
# `exit` statements, and the script's header must agree with both. Every example
# on the pages runs through the validator it belongs to.

bats_require_minimum_version 1.5.0

load assertions

setup() {
  unset GIT_DIR GIT_WORK_TREE GIT_COMMON_DIR GIT_INDEX_FILE GITHUB_ACTIONS
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  DECLARE="$REPO_ROOT/docs/how-to/declare-a-protection-scheme.md"
  ASSESS="$REPO_ROOT/docs/how-to/assess-a-products-protection-needs.md"
  REFERENCE="$REPO_ROOT/docs/reference/protection-contracts.md"
  EXPLAIN="$REPO_ROOT/docs/explanation/protection-needs.md"
  SCHEME_CHECK="$REPO_ROOT/product/scripts/validate-protection-scheme.zsh"
  NEEDS_CHECK="$REPO_ROOT/product/scripts/validate-protection-needs.zsh"
}

# flat <file> — the file on one line, so a needle may cross a line break
flat() { tr -s '[:space:]' ' ' < "$1"; }

# column <heading> <file> — the first cell of every body row of the first table
# under the line `<heading>`, backticks removed, in page order
column() {
  awk -v h="$1" '
    $0 == h { on = 1; next }
    on && /^#+ / { exit }
    on && /^\|/ { seen++; if (seen > 2) { split($0, c, "|"); v = c[2]; gsub(/[ `]/, "", v); print v } }
  ' "$2"
}

# reported_rules <script> — every rule the script's code reports: the first word
# of a `flag <rule>` call and the first argument of a jq `v("<rule>"; …)`
reported_rules() {
  grep -v '^[[:space:]]*#' "$1" | grep -oE 'flag [a-z][a-z-]*|v\("[a-z-]+"' \
    | sed -E -e 's/^flag //' -e 's/^v\("//' -e 's/"$//' | LC_ALL=C sort -u
}

# header_rules <script> — the rules the header lists after `where <rule> is one of`
header_rules() {
  sed -n '/^# where <rule> is one of/,/\.$/p' "$1" \
    | sed -e 's/^# //' -e 's/where <rule> is one of//' -e 's/\.$//' \
    | tr ',' '\n' | tr -d ' ' | grep -v '^$' | LC_ALL=C sort -u
}

# exits <script> — every code the script's code exits with
exits() {
  grep -v '^[[:space:]]*#' "$1" | grep -oE 'exit [0-9]+' | sed 's/^exit //' | LC_ALL=C sort -u
}

# header_exits <script> — the codes the header's `Exit codes:` list names
header_exits() {
  sed -n '/^# Exit codes:/,/^[^#]*$/p' "$1" | sed -nE 's/^#   ([0-9]+) .*/\1/p' | LC_ALL=C sort -u
}

# fences <language> <file> <dir> — write each ```<language> block of <file> to
# <dir>/<n>.txt and print how many there are
fences() {
  mkdir -p "$3"
  awk -v open="\`\`\`$1" -v dir="$3" '
    !on && $0 == open { on = 1; n++; next }
    on && $0 == "```" { on = 0; next }
    on { print > (dir "/" n ".txt") }
    END { print n + 0 }
  ' "$2"
}

# --- registration -----------------------------------------------------------

@test "the four pages exist and each is in its bucket's index, the MOC and the mkdocs nav" {
  local page bucket name
  for page in how-to/declare-a-protection-scheme.md how-to/assess-a-products-protection-needs.md \
              reference/protection-contracts.md explanation/protection-needs.md; do
    bucket="${page%%/*}"
    name="${page#*/}"
    [ -f "$REPO_ROOT/docs/$page" ]
    run grep -cF "($name)" "$REPO_ROOT/docs/$bucket/index.md"
    [ "$output" -eq 1 ] || { echo "not in docs/$bucket/index.md: $name"; return 1; }
    run grep -cF "($page)" "$REPO_ROOT/docs/index.md"
    [ "$output" -eq 1 ] || { echo "not in docs/index.md: $page"; return 1; }
    run grep -cE "^ +- .+: $page\$" "$REPO_ROOT/mkdocs.yml"
    [ "$output" -eq 1 ] || { echo "not in the nav: $page"; return 1; }
  done
}

@test "the plugin overview names the skill, the agent and both how-tos" {
  local page="$REPO_ROOT/docs/reference/plugins.md"
  run grep -cF '| Assess Protection Needs | `/product:assess-protection-needs` |' "$page"
  [ "$output" -eq 1 ]
  run grep -cF '| Protection Assessor | fable |' "$page"
  [ "$output" -eq 1 ]
  contains "$(flat "$page")" '(../how-to/declare-a-protection-scheme.md)'
  contains "$(flat "$page")" '(../how-to/assess-a-products-protection-needs.md)'
  contains "$(flat "$page")" '(protection-contracts.md)'
}

# --- the reference tables against the validators ------------------------------

@test "the scheme's rule table lists exactly the rules the scheme validator reports" {
  local page code
  page="$(column "### The scheme's rules" "$REFERENCE" | LC_ALL=C sort)"
  code="$(reported_rules "$SCHEME_CHECK")"
  contains "$code" 'damage-not-increasing'
  [ "$page" = "$code" ]
  [ "$(header_rules "$SCHEME_CHECK")" = "$code" ]
  # the rules a reader could take for each other, each with its own meaning
  local row
  for row in '| `damage-not-increasing` | a `damage_up_to` not above' '| `duration-not-stricter` | a `tolerates` not shorter' \
             '| `top-level-bounded` | the highest level of a class has a `damage_up_to`' \
             '| `bad-duration` | a `tolerates` that is not a duration' '| `bad-amount` | a `damage_up_to` that is not a whole'; do
    run grep -cF -- "$row" "$REFERENCE"
    [ "$output" -eq 1 ] || { echo "not once on the page: $row"; return 1; }
  done
}

@test "the assessment's rule table lists exactly the rules the assessment validator reports" {
  local page code
  page="$(column "### The assessment's rules" "$REFERENCE" | LC_ALL=C sort)"
  code="$(reported_rules "$NEEDS_CHECK")"
  # one rule reported from zsh and one from jq, so both readings are live
  contains "$code" 'stale-prose'
  contains "$code" 'target-too-weak'
  [ "$page" = "$code" ]
  [ "$(header_rules "$NEEDS_CHECK")" = "$code" ]
  # the rules a reader could take for each other, each with its own meaning
  local row
  for row in '| `raised-not-above` | a `raised` rating not above' '| `lowered-too-far` | a `lowered` rating more than one level below' \
             '| `rating-not-highest` | a `highest` rating that is not the highest level' \
             '| `unknown-class` | a class id the scheme' '| `unknown-level` | a level id the scheme' \
             '| `missing-class` | an active kind, the rating' '| `missing-scenario` | an active kind'"'"'s level with no scenario' \
             '| `bad-duration` | a target value that is not a duration'; do
    run grep -cF -- "$row" "$REFERENCE"
    [ "$output" -eq 1 ] || { echo "not once on the page: $row"; return 1; }
  done
}

@test "the exit-code tables list exactly the codes each validator exits with" {
  local code
  code="$(exits "$SCHEME_CHECK")"
  [ "$code" = "$(printf '0\n1\n2')" ]
  [ "$(column "### The scheme validator's exit codes" "$REFERENCE")" = "$code" ]
  [ "$(header_exits "$SCHEME_CHECK")" = "$code" ]
  code="$(exits "$NEEDS_CHECK")"
  [ "$code" = "$(printf '0\n1\n2\n3\n4\n6')" ]
  [ "$(column "### The assessment validator's exit codes" "$REFERENCE")" = "$code" ]
  [ "$(header_exits "$NEEDS_CHECK")" = "$code" ]
  # each code's meaning, so two swapped rows fail
  local row
  for row in '| 0 | valid, printing `protection-scheme: valid`' '| 0 | valid, printing `protection-needs: valid`' \
             '| 3 | no scheme found' '| 4 | a declared submodule is not initialised' '| 6 | valid, but stale'; do
    run grep -cF -- "$row" "$REFERENCE"
    [ "$output" -eq 1 ] || { echo "not once on the page: $row"; return 1; }
  done
  # the two validators share these two meanings, one row in each table
  for row in '| 1 | invalid, with one line per violation' '| 2 | a usage error, an unreadable file,'; do
    run grep -cF -- "$row" "$REFERENCE"
    [ "$output" -eq 2 ] || { echo "not twice on the page: $row"; return 1; }
  done
}

@test "the field tables and the section order are those of the page's own validated example" {
  local dir="$BATS_TEST_TMPDIR/ref" sections
  [ "$(fences yaml "$REFERENCE" "$dir/yaml")" -eq 1 ]
  [ "$(fences json "$REFERENCE" "$dir/json")" -eq 1 ]
  [ "$(column '## The scheme file' "$REFERENCE")" = "$(yq 'keys | .[]' "$dir/yaml/1.txt")" ]
  # the class table leaves `id` and `name` to the row above it, and goes on into a level's entry
  [ "$(column '### A class' "$REFERENCE")" = "$(yq '(.classes[0] | del(.id, .name) | keys | .[]), (.classes[0].levels.L1 | keys | .[])' "$dir/yaml/1.txt")" ]
  [ "$(column '## The assessment file' "$REFERENCE")" = "$(jq -r 'keys_unsorted[]' "$dir/json/1.txt")" ]
  sections="$(sed -n '/^<!-- protection-needs:prose:start -->$/,/^<!-- protection-needs:prose:end -->$/p' "$REFERENCE" \
    | sed -n 's/^## //p' | paste -sd, - | sed 's/,/, /g')"
  contains "$(flat "$REFERENCE")" "in this order: $sections."
}

@test "NON-VACUITY: the table reader sees a row added, a row dropped and the next section's table as none of its own" {
  local doc="$BATS_TEST_TMPDIR/page.md"
  printf '%s\n' '### A' '' '| Rule | X |' '| --- | --- |' '| `one` | a |' '| `two` | b |' '' \
    '### B' '' '| Rule | X |' '| --- | --- |' '| `three` | c |' > "$doc"
  [ "$(column '### A' "$doc")" = "$(printf 'one\ntwo')" ]
  [ "$(column '### B' "$doc")" = 'three' ]
  [ -z "$(column '### C' "$doc")" ]
}

# --- the examples -------------------------------------------------------------

@test "every yaml block on the pages is a scheme the scheme validator passes" {
  local page dir n i
  local -i total=0
  for page in "$DECLARE" "$ASSESS" "$REFERENCE" "$EXPLAIN"; do
    dir="$BATS_TEST_TMPDIR/$(basename "$page")"
    n="$(fences yaml "$page" "$dir")"
    for (( i = 1; i <= n; i++ )); do
      run --separate-stderr zsh "$SCHEME_CHECK" "$dir/$i.txt"
      [ "$status" -eq 0 ] || { echo "$page, yaml block $i: $stderr"; return 1; }
      [ "$output" = 'protection-scheme: valid' ]
      total+=1
    done
    # no scheme in a block the check above does not read
    run grep -c 'schema: protection-scheme/v1' "$page"
    [ "$output" -eq "$n" ]
  done
  # the how-to and the reference page each show one
  [ "$total" -eq 2 ]
}

@test "the reference page's example assessment passes the assessment validator against the example scheme" {
  local dir="$BATS_TEST_TMPDIR/ref"
  [ "$(fences yaml "$REFERENCE" "$dir")" -eq 1 ]
  sed -n '/^````markdown$/,/^````$/p' "$REFERENCE" | sed -e '1d' -e '$d' > "$dir/assessment.md"
  run --separate-stderr zsh "$NEEDS_CHECK" --scheme "$dir/1.txt" "$dir/assessment.md"
  [ "$status" -eq 0 ] || { echo "$stderr"; return 1; }
  [ "$output" = 'protection-needs: valid' ]
}

@test "the violation the scheme how-to quotes is the line the validator prints" {
  local dir="$BATS_TEST_TMPDIR/declare" quoted
  [ "$(fences yaml "$DECLARE" "$dir")" -eq 1 ]
  yq -i '.classes[0].levels.L2.damage_up_to = 10000' "$dir/1.txt"
  run --separate-stderr zsh "$SCHEME_CHECK" "$dir/1.txt"
  [ "$status" -eq 1 ]
  quoted="$(grep '^protection-scheme: damage-not-increasing: ' "$DECLARE")"
  [ "$stderr" = "$quoted" ]
}

@test "a month is rejected and thirty days pass, as the scheme how-to says" {
  local durations="$REPO_ROOT/product/scripts/duration-seconds.zsh"
  contains "$(flat "$DECLARE")" '`P1M` is rejected; write `P30D`'
  run zsh "$durations" P1M
  [ "$status" -eq 2 ]
  run zsh "$durations" P30D
  [ "$status" -eq 0 ]
}

# --- no real organisation's scale ---------------------------------------------

# scale_values <file…> — every amount, duration and level or class name a page
# states as part of a scale, one per line
scale_values() {
  grep -ohE '[0-9][0-9.,]* EUR|EUR ?[0-9][0-9.,]*|(\$|€|£) ?[0-9][0-9.,]*|damage_up_to: [0-9]+' "$@" | grep -oE '[0-9][0-9.,]*' | tr -d '.,'
  grep -ohE '\bP([0-9]+[WDMY])*(T([0-9]+[HMS])+)?\b' "$@" | grep -E '^P[0-9T]'
  grep -ohE 'name: [A-Za-z ]+ \}|^    name: .+' "$@" | sed -E -e 's/^ *name: //' -e 's/ \}$//'
}

# The invented scale, and the durations that only show the notation. A value
# outside this list is a new figure on a public page: it is added here only when
# it is invented too.
INVENTED="10000 30000 50000 250000
P1W P1D PT4H PT12H
P2W P14D P30D P1DT12H PT15M P1M
Routine Serious Severe Secrecy Uptime"

@test "the pages state no amount, duration, level or class beyond the invented scale" {
  local value
  run scale_values "$DECLARE" "$ASSESS" "$REFERENCE" "$EXPLAIN"
  # an amount, a duration and a name each prove their reading is live
  contains "$output" '250000'
  contains "$output" 'PT4H'
  contains "$output" 'Severe'
  while IFS= read -r value; do
    run grep -qwF -- "$value" <<< "$INVENTED"
    [ "$status" -eq 0 ] || { echo "not part of the invented scale: $value"; return 1; }
  done <<< "$(scale_values "$DECLARE" "$ASSESS" "$REFERENCE" "$EXPLAIN" | LC_ALL=C sort -u)"
  # the names the reader cannot see, in prose and in tables
  contains "$(flat "$EXPLAIN")" 'an invented scale of Routine, Serious and Severe'
  contains "$(flat "$EXPLAIN")" '| Kind | Secrecy | Uptime |'
  [ "$(column '## Close the gaps your policy leaves' "$DECLARE")" = "$(printf 'Routine\nSerious\nSevere')" ]
  contains "$(flat "$ASSESS")" 'Guest contact details are Serious for Secrecy'
}

@test "NON-VACUITY: the scale reader reports a foreign amount, duration and level name" {
  local doc="$BATS_TEST_TMPDIR/page.md"
  printf '%s\n' 'Damage of 75,000 EUR or €8.500 or EUR 9,500, an outage of PT7H.' \
    '  - { id: X, name: Grave }' '    name: Privacy' '      L1: { damage_up_to: 123, tolerates: P3D }' > "$doc"
  run scale_values "$doc"
  [ "$output" = "$(printf '75000\n8500\n9500\n123\nPT7H\nP3D\nGrave\nPrivacy')" ]
}

@test "every page says its example is invented" {
  local page
  for page in "$DECLARE" "$ASSESS" "$REFERENCE" "$EXPLAIN"; do
    run grep -ciE '\binvented\b' "$page"
    [ "$output" -ge 1 ] || { echo "does not say its example is invented: $page"; return 1; }
  done
}

# --- what the pages must cover --------------------------------------------------

@test "the scheme how-to closes a gap of a written policy, both ways, and settles the boundary" {
  local page
  page="$(flat "$DECLARE")"
  contains "$page" '## Close the gaps your policy leaves'
  contains "$page" '**The level above takes it.** Keep Routine at `damage_up_to: 10000`.'
  contains "$page" '**The level below takes it.** Set Routine to `damage_up_to: 50000`.'
  contains "$page" 'A value exactly on a boundary belongs to the lower level'
  contains "$page" 'Then change the written policy to say the same.'
}

@test "the gap how-to's two choices put the gap's amount into the level it names" {
  local dir="$BATS_TEST_TMPDIR/declare"
  [ "$(fences yaml "$DECLARE" "$dir")" -eq 1 ]
  # the example file is the stricter choice the page says it is
  [ "$(yq '.classes[].levels.L1.damage_up_to' "$dir/1.txt" | sort -u)" = '10000' ]
  # the other choice is a valid scheme too
  yq -i '.classes[].levels.L1.damage_up_to = 50000' "$dir/1.txt"
  run zsh "$SCHEME_CHECK" "$dir/1.txt"
  [ "$status" -eq 0 ]
}

@test "the assessment how-to covers an update after a scheme change" {
  local page
  page="$(flat "$ASSESS")"
  contains "$page" '## After the scheme changes'
  contains "$page" '**stale**'
  contains "$page" '**Merge the scheme change first.**'
  contains "$page" '**Re-confirm the rating, class by class**'
  contains "$page" 'It records the re-confirmation, even when no level changed'
}

@test "the assessment how-to's stop table has one row per Feature stop, each naming what to do" {
  local rows
  rows="$(column '## What each Feature stop means' "$ASSESS")"
  [ "$rows" = "$(printf '%s\n' Noassessment Astaleassessment Aninvalidassessment \
    Akindtheassessmentdoesnothave Acomponentthatdoesnothandleakind Achangedcontribution \
    Asubmodulethatisnotinitialised)" ]
  # four filled cells in every row
  run awk -F'|' '/^## What each Feature stop means$/ { on = 1; next } on && /^## / { exit }
    on && /^\|/ { for (i = 2; i <= 5; i++) if ($i !~ /[^ ]/) bad = 1; if (NF < 6) bad = 1 } END { exit bad }' "$ASSESS"
  [ "$status" -eq 0 ]
}

@test "the stop comment the how-to quotes is the one the technical stage posts" {
  local quoted='technical stage: the protection assessment does not cover this story'
  contains "$(flat "$ASSESS")" "$quoted"
  contains "$(flat "$REPO_ROOT/development/skills/refine-issue/reference/technical-stage.md")" "$quoted"
}

@test "the explanation covers the whole product, the kinds, the contribution and the target" {
  local page
  page="$(flat "$EXPLAIN")"
  contains "$page" '## Why the whole product is rated'
  contains "$page" '## How kinds of information lead to the rating'
  contains "$page" '**The highest level wins.**'
  contains "$page" '## What a contribution is'
  contains "$page" '## Why a decided target is checked against its level'
  contains "$page" 'the target must be at least as strict'
}
