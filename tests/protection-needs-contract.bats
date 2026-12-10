#!/usr/bin/env bats
#
# The protection-needs contract (#3271, task 2 of #3269): pins the load-bearing
# sentences of ARCHITECTURE.md's *Protection needs (`protection-needs/v1`)*,
# scoped to that section so a clause stated elsewhere in the document cannot
# satisfy a needle, and checks that the section and the validator name the same
# rules and the same prose sections, and that the section's example is valid.

bats_require_minimum_version 1.5.0

load assertions

setup() {
  unset GIT_DIR GIT_WORK_TREE GIT_COMMON_DIR GIT_INDEX_FILE GITHUB_ACTIONS
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  ARCH="$REPO_ROOT/ARCHITECTURE.md"
  S="$REPO_ROOT/product/scripts/validate-protection-needs.zsh"
  FIX="$REPO_ROOT/tests/fixtures/product-protection"
  # from the section's own heading to the next `## ` heading, skipping fences
  RAW="$(awk '/^```/ { fence = !fence } !fence && f && /^## / { exit }
              /^## Protection needs \(`protection-needs\/v1`\)$/ { f = 1 } f' "$ARCH")"
  SECTION="$(printf '%s' "$RAW" | tr -s '[:space:]' ' ')"
}

@test "the section exists and comes right after the protection scheme contract" {
  [ -n "$SECTION" ]
  local next
  next="$(awk '/^```/ { fence = !fence; next } fence { next }
               /^## Protection scheme \(`protection-scheme\/v1`\)$/ { f = 1; next } f && /^## / { print; exit }' "$ARCH")"
  [ "$next" = '## Protection needs (`protection-needs/v1`)' ]
}

@test "the product plugin's section names the assessment and links the contract" {
  contains "$(tr -s '[:space:]' ' ' < "$ARCH")" 'the **protection-needs assessment** ([`protection-needs/v1`](#protection-needs-protection-needsv1), #3271) that rates a product on it.'
}

@test "the contract fixes the prose section order and the layout" {
  contains "$SECTION" "The prose sections come in this order: Summary, Scope, Kinds of information, The product's rating, Components, Decided targets, Changes."
  contains "$SECTION" 'sits between `<!-- protection-needs:prose:start -->` and `<!-- protection-needs:prose:end -->`. It is followed by a collapsed `<details>` block holding one fenced `json` object'
}

@test "the validator checks the same sections in the same order" {
  local order
  order="$(printf '%s' "$SECTION" | sed -n 's/.*The prose sections come in this order: \([^.]*\)\..*/\1/p')"
  [ -n "$order" ]
  run zsh -c "source <(sed -n '/^local -a expected_sections=(/,/^)/p' '$S'); print -r -- \"\${(j:, :)expected_sections}\""
  [ "$status" -eq 0 ]
  [ "$output" = "$order" ]
}

@test "the analysis is for the whole product, and a component states only its contribution" {
  contains "$SECTION" 'A component, a repo or a single Feature is never rated on its own; a component states only its contribution to the whole.'
}

@test "highest wins" {
  contains "$SECTION" "**Highest wins.** A class's rating is the highest level any active kind has in that class, unless its derivation says otherwise."
}

@test "raising and lowering need a written reason, and lowering goes one level at most" {
  contains "$SECTION" '**Raising and lowering need a written reason.** `raised` is for aggregation: many records of a harmless kind in one place are not harmless. `lowered` is for distribution: no single place holds enough to matter. Either needs a `justification`.'
  contains "$SECTION" 'A `raised` rating sits above the highest kind level; a `lowered` one sits below it, by at most one level.'
}

@test "the one question asked per class for a contribution" {
  contains "$SECTION" "**A contribution answers one question, the same in every class:** *if this component alone failed or was compromised, what happens to the product's need in this class?*"
  contains "$SECTION" '`breaks`: the need is no longer met.'
  contains "$SECTION" '`degrades`: the product is worse, but the need holds. `none`: it does not matter.'
}

@test "someone carries each need above the lowest level" {
  contains "$SECTION" "**Someone carries each need.** For a class rated above the scheme's lowest level, at least one active component \`breaks\` it."
}

@test "targets are at least as strict as the level" {
  contains "$SECTION" "**Targets are at least as strict as the level.** A target is a duration in a class whose scheme guide is a duration, no longer than the duration the product's level in that class tolerates."
}

@test "nothing is deleted, and retired entries take no part in the rules" {
  contains "$SECTION" '**Nothing is deleted.** A kind or component that leaves becomes `retired`, and a change records its retirement by naming it in `affects`. A kind is retired only when the product no longer holds it anywhere, archives and backups included.'
  contains "$SECTION" 'Retired kinds and components take no part in the rating, coverage and breaks rules'
  contains "$SECTION" '**An id is unique in the assessment, and never reused or renumbered.**'
}

@test "a moved scheme makes the assessment stale, and an uninitialised submodule is never no scheme" {
  contains "$SECTION" 'An otherwise valid assessment whose recorded version differs from the current one is **stale**'
  contains "$SECTION" '**The scheme'"'"'s version** is the commit that last changed the scheme file, in the repository that holds it'
  contains "$SECTION" 'An uninitialised submodule is never read as "no scheme": that would switch every check off.'
}

@test "scheme.path is the relative path looked up, as the example records it" {
  contains "$SECTION" '| `scheme` | object | `path`, the relative path looked up (`docs/product/protection-scheme.yaml`), `origin` as the product-document lookup gave it, and `version`, below |'
  contains "$RAW" '"path": "docs/product/protection-scheme.yaml",'
}

@test "the scheme version is a commit id, with its squash, rebase, uncommitted-edit and shallow-clone caveats" {
  contains "$SECTION" 'The version is a commit id, so it moves only with a commit: a scheme edit that is not committed keeps the old version'
  contains "$SECTION" 'a scheme changed on a branch gets another version when that branch is squashed or rebased onto its target, so its assessment is re-confirmed after the merge.'
  contains "$SECTION" 'A shallow clone that lacks the commit reads another version, and so reads stale.'
}

@test "the contract states the validator's single-file limit" {
  contains "$SECTION" '**The validator checks a single file, so it cannot see a rating edited in place with no change entry, an entry deleted, an id renumbered or reused, or a retired entry named only by the change that introduced it.**'
}

@test "provenance is the persona contract's mechanism, given as a link and not restated" {
  contains "$SECTION" "Provenance is the persona contract's mechanism, unchanged"
  contains "$SECTION" '[Provenance and staleness detection](#provenance-and-staleness-detection)'
  run grep -c '^### Provenance and staleness detection$' "$ARCH"
  [ "$output" = "1" ]
  lacks "$SECTION" 'strip trailing whitespace'
  lacks "$SECTION" 'line endings to'
}

@test "the contract's exit table names the validator's exit codes" {
  local doc script
  doc="$(printf '%s\n' "$RAW" | sed -n '/^| Exit | Meaning |$/,/^$/p' | sed -n 's/^| \([0-9]\) | .*/\1/p' | tr '\n' ' ')"
  [ "$doc" = "0 1 2 3 4 6 " ]
  script="$(sed -n '/^# Exit codes:$/,/^$/p' "$S" | sed -n 's/^#   \([0-9]\) .*/\1/p' | tr '\n' ' ')"
  [ "$doc" = "$script" ]
}

@test "the contract's rule table names exactly the validator's rules" {
  local doc script
  doc="$(printf '%s\n' "$RAW" | sed -n '/^| Rule | A violation |$/,/^$/p' | sed -n 's/^| `\([a-z-]*\)` | .*/\1/p' | sort)"
  script="$(sed -n '/^# where <rule> is one of/,/^#$/p' "$S" | tr -d '#,.' | tr -s '[:space:]' '\n' \
    | grep -E '^[a-z]+(-[a-z]+)*$' | grep -vx -e where -e rule -e is -e one -e of | sort)"
  [ "$(printf '%s\n' "$doc" | wc -l | tr -d ' ')" -eq 20 ]
  [ "$doc" = "$script" ]
}

@test "the example is a booking product: three kinds, two components, a raised rating and one target" {
  local block="$BATS_TEST_TMPDIR/example.json"
  printf '%s\n' "$RAW" | awk '/^```json$/ { f = 1; next } f && /^```$/ { exit } f' > "$block"
  run jq -r '[.schema, (.kinds | length), (.components | length), (.targets | length)] | @tsv' "$block"
  [ "$output" = $'protection-needs/v1\t3\t2\t1' ]
  run jq -r '[.rating[] | select(.derivation == "raised")] | length' "$block"
  [ "$output" = "1" ]
}

@test "the example passes the validator against the scheme contract's own example" {
  local t="$BATS_TEST_TMPDIR/repo" block="$BATS_TEST_TMPDIR/example.json"
  mkdir -p "$t/docs/product"
  awk '/^```/ { fence = !fence } !fence && f && /^## / { exit }
       /^## Protection scheme \(`protection-scheme\/v1`\)$/ { f = 1 } f' "$ARCH" \
    | awk '/^```yaml$/ { f = 1; next } f && /^```$/ { exit } f' > "$t/docs/product/protection-scheme.yaml"
  # the example's prose is the fixture's; its version and origin are the plain
  # directory's: no commit, the repo's own file
  printf '%s\n' "$RAW" | awk '/^```json$/ { f = 1; next } f && /^```$/ { exit } f' \
    | jq --arg h "$(awk '/^```json$/ { f = 1; next } f && /^```$/ { exit } f' "$FIX/assessments/valid.md" | jq -r .provenance.prose_sha256)" \
         '.scheme.version = null | .scheme.origin = "own" | .provenance.prose_sha256 = $h' > "$block"
  awk -v b="$block" '/^```json$/ { print; while ((getline l < b) > 0) print l; skip = 1; next }
                     skip && /^```$/ { skip = 0 } !skip' "$FIX/assessments/valid.md" > "$t/docs/product/protection-needs.md"
  cd "$t"
  run --separate-stderr zsh "$S" "$t/docs/product/protection-needs.md"
  [ "$status" -eq 0 ]
  [ "$output" = "protection-needs: valid" ]
}
