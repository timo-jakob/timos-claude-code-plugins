#!/usr/bin/env bats
#
# The technical stage checks a story's components against the protection
# assessment and writes its narrowed protection requirements (#3275, task 6 of
# epic #3269; ARCHITECTURE.md, *A story's components and its protection
# requirements*).
#
# development reads the assessment through byte-identical copies of product's
# protection scripts in development/scripts/protection/, so neither plugin
# needs the other installed. The behavioural tests run the development copies
# against the invented scheme and assessment of tests/fixtures/product-protection/,
# copied into a plain directory where the lookup finds them.

bats_require_minimum_version 1.5.0

load assertions

setup() {
  unset GIT_DIR GIT_WORK_TREE GIT_COMMON_DIR GIT_INDEX_FILE GITHUB_ACTIONS
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  DEV="$REPO_ROOT/development/scripts/protection"
  PROD="$REPO_ROOT/product/scripts"
  S="$DEV/check-story-components.zsh"
  FIX="$REPO_ROOT/tests/fixtures/product-protection"
  T="$BATS_TEST_TMPDIR/repo"
  mkdir -p "$T/docs/product"
  T="$(cd "$T" && pwd -P)"
  cp "$FIX/valid.yaml" "$T/docs/product/protection-scheme.yaml"
  A="$T/docs/product/protection-needs.md"
  cp "$FIX/assessments/valid.md" "$A"
  STAGE="$REPO_ROOT/development/skills/refine-issue/reference/technical-stage.md"
  GATE="$REPO_ROOT/development/agents/story-readiness.md"
  REFINER="$REPO_ROOT/development/agents/issue-refiner.md"
}

# flat <file> — the file with its line breaks folded into single spaces
flat() { tr '\n' ' ' < "$1" | tr -s ' '; }

# --- the copies -----------------------------------------------------------------------

@test "every copy is byte-identical to its product original, and executable" {
  local f
  for f in validate-protection-scheme duration-seconds validate-protection-needs protection-requirements \
    check-feature-kinds prose-hash resolve-product-doc; do
    [ -x "$DEV/$f.zsh" ]
    cmp "$DEV/$f.zsh" "$PROD/$f.zsh"
  done
  [ -x "$S" ]
}

@test "the copies are every product script the copies invoke, and nothing else" {
  local f got
  got="$(cd "$DEV" && for f in *.zsh; do grep -o '\$here/[a-z-]*\.zsh' "$f"; done \
    | sed 's|\$here/||' | LC_ALL=C sort -u | tr '\n' ' ')"
  [ "$got" = "check-feature-kinds.zsh duration-seconds.zsh prose-hash.zsh resolve-product-doc.zsh validate-protection-needs.zsh validate-protection-scheme.zsh " ]
  [ "$(ls "$DEV" | LC_ALL=C sort | tr '\n' ' ')" = "check-feature-kinds.zsh check-story-components.zsh duration-seconds.zsh prose-hash.zsh protection-requirements.zsh resolve-product-doc.zsh validate-protection-needs.zsh validate-protection-scheme.zsh " ]
}

@test "the development copy of protection-requirements prints exactly what product's prints" {
  run --separate-stderr zsh "$DEV/protection-requirements.zsh" --repo "$T" --components web-app
  [ "$status" -eq 0 ]
  local dev="$output"
  [ "$(jq -r '.classes[0].requirement' <<<"$dev")" = "must-not-worsen" ]
  run --separate-stderr zsh "$PROD/protection-requirements.zsh" --repo "$T" --components web-app
  [ "$status" -eq 0 ]
  [ "$output" = "$dev" ]
}

# --- check-story-components.zsh -------------------------------------------------------

@test "exit 0: every named component handles every named kind" {
  run --separate-stderr zsh "$S" --repo "$T" --components booking-api,web-app --kinds K-2,K-3
  [ "$status" -eq 0 ]
  [ "$output" = "story-components: handled: booking-api, web-app" ]
  [ -z "$stderr" ]
}

@test "exit 0: spaces around the entries and a repeated entry are accepted" {
  run --separate-stderr zsh "$S" --repo "$T" --components ' booking-api , booking-api' --kinds 'K-1, K-1'
  [ "$status" -eq 0 ]
  [ "$output" = "story-components: handled: booking-api" ]
}

@test "exit 1: each component that does not handle a kind is named, pair by pair" {
  run --separate-stderr zsh "$S" --repo "$T" --components booking-api,web-app --kinds K-1,K-2
  [ "$status" -eq 1 ]
  [ -z "$output" ]
  [ "$(head -n 1 <<<"$stderr")" = "web-app does not handle K-1" ]
  [ "$(grep -c 'does not handle' <<<"$stderr")" -eq 1 ]
  contains "$stderr" "/product:assess-protection-needs"
}

@test "exit 1: a component the assessment does not have, and a retired one, are named" {
  run --separate-stderr zsh "$S" --repo "$T" --components kiosk --kinds K-1
  [ "$status" -eq 1 ]
  contains "$stderr" "story-components: unknown: kiosk is not an active component of $A"
  awk '/^```json$/ { f = 1; next } f && /^```$/ { f = 0 } f' "$A" \
    | jq '(.components[] | select(.id == "web-app") | .status) = "retired"' > "$BATS_TEST_TMPDIR/b.json"
  awk -v b="$BATS_TEST_TMPDIR/b.json" '/^```json$/ { print; while ((getline l < b) > 0) print l; skip = 1; next }
    skip && /^```$/ { skip = 0 } !skip' "$A" > "$A.new"
  mv "$A.new" "$A"
  run --separate-stderr zsh "$S" --repo "$T" --components web-app --kinds K-2
  [ "$status" -eq 1 ]
  [ -z "$output" ]
  contains "$stderr" "story-components: unknown: web-app is not an active component of $A"
}

@test "exit 1: an unknown kind is check-feature-kinds' verdict, relayed" {
  run --separate-stderr zsh "$S" --repo "$T" --components booking-api --kinds K-9
  [ "$status" -eq 1 ]
  contains "$stderr" "feature-kinds: unknown: K-9 is not a kind of $A"
}

@test "exit 3: no scheme found, so the check is inactive" {
  rm "$T/docs/product/protection-scheme.yaml"
  run --separate-stderr zsh "$S" --repo "$T" --components booking-api --kinds K-1
  [ "$status" -eq 3 ]
  [ -z "$output" ]
  contains "$stderr" "feature-kinds: no scheme:"
}

@test "exit 5: no assessment found sends the human to /product:assess-protection-needs" {
  rm "$A"
  run --separate-stderr zsh "$S" --repo "$T" --components booking-api --kinds K-1
  [ "$status" -eq 5 ]
  contains "$stderr" "/product:assess-protection-needs"
}

@test "exit 2: a missing flag, an empty entry, an unknown flag and a missing --repo directory" {
  run --separate-stderr zsh "$S" --repo "$T" --kinds K-1
  [ "$status" -eq 2 ]
  contains "$stderr" "--components is required"
  run --separate-stderr zsh "$S" --repo "$T" --components booking-api
  [ "$status" -eq 2 ]
  contains "$stderr" "--kinds is required"
  run --separate-stderr zsh "$S" --repo "$T" --components 'booking-api,,web-app' --kinds K-1
  [ "$status" -eq 2 ]
  contains "$stderr" "--components holds an empty entry"
  run --separate-stderr zsh "$S" --repo "$T" --components booking-api --kinds K-1 --bogus
  [ "$status" -eq 2 ]
  contains "$stderr" "unknown argument: --bogus"
  run --separate-stderr zsh "$S" --repo "$T/nope" --components booking-api --kinds K-1
  [ "$status" -eq 2 ]
  contains "$stderr" "--repo is not a directory"
}

@test "--help prints the usage and exits 0" {
  run --separate-stderr zsh "$S" --help
  [ "$status" -eq 0 ]
  [ "$output" = "usage: check-story-components.zsh --components <a,b,…> --kinds <K-1,K-2,…> [--repo <dir>]" ]
}

# --- the technical stage, the refiner and the gate ------------------------------------

@test "the technical stage names both stops, the route to the assessment and the write of the protection field" {
  local t
  t="$(flat "$STAGE")"
  contains "$t" '## 5b. The protection check — a story'"'"'s components (#3275)'
  contains "$t" '../../scripts/protection/check-story-components.zsh'
  contains "$t" 'The refiner'"'"'s `contribution_changes` comes first: when it is non-empty, the story alters a component'"'"'s contribution, and the stage takes **stop 3** with one bullet per entry, naming its `component`, its `class` and its `reason`.'
  contains "$t" '**Exit 1** — a component would handle a kind the assessment does not list for it: take **stop 3**'
  contains "$t" 'and write its stdout, as printed, into the block'"'"'s `protection` field.'
  contains "$t" 'Re-assess with /product:assess-protection-needs, then run /development:refine-issue <N> again.'
  contains "$t" 'returns `stopped` with the reason `protection assessment: <the bullets, joined by "; ">`'
  lacks "$t" 'product/scripts/'
}

@test "a Feature whose definition carries no kinds is left alone" {
  local t
  t="$(flat "$STAGE")"
  contains "$t" 'The check is active only when that is a non-empty array of kind ids. A definition with no `protection` key, because no scheme is found, or with `kinds` `"none"`, is left alone: skip the rest of this section, run no component check and write no `protection` field.'
  contains "$t" '**Exit 3** — no scheme is found now, although the definition carries kinds: the check is inactive, as above.'
}

@test "the refiner judges a contribution change and never writes the protection field" {
  local r
  r="$(flat "$REFINER")"
  contains "$r" 'Return each such change in `contribution_changes` as `{component, class, reason}`, the reason one line.'
  contains "$r" 'Never write the `protection` field of `proposed_story_spec` yourself'
}

@test "story-readiness rejects a story whose recorded assessment no longer matches the current one" {
  local g
  g="$(flat "$GATE")"
  contains "$g" '- **Stale protection (#3275).**'
  contains "$g" 'development/scripts/protection/protection-requirements.zsh'
  contains "$g" 'its `protection.assessment.prose_sha256` or `protection.assessment.scheme_version` differs from the printed one.'
  contains "$g" 'The question: run `/development:refine-issue <N>` again.'
  lacks "$g" 'product/scripts/protection'
}

@test "ARCHITECTURE.md records the protection field and the component check" {
  local a
  a="$(cat "$REPO_ROOT/ARCHITECTURE.md")"
  contains "$a" '| `protection` | object | **Optional (#3275)**: written only on the technical stage, with `definition`, where the protection scheme is found and the Feature'"'"'s definition carries kinds.'
  contains "$a" 'It is a record of the narrowed requirements, not an acceptance criterion, so the `AC-<n>` trace does not apply to it. It is absent on every other issue |'
  contains "$a" '### A story'"'"'s components and its protection requirements'
}

@test "the protection rules of the stage, the refiner and the gate are pinned" {
  local t r g
  t="$(flat "$STAGE")"
  r="$(flat "$REFINER")"
  g="$(flat "$GATE")"
  contains "$t" 'Where section 5b'"'"'s protection check is active, every call also carries `protection`: `{kinds, assessment}`, the definition'"'"'s kinds and the assessment'"'"'s path that section printed.'
  contains "$t" '**`protection`** — the story'"'"'s narrowed protection requirements, written only by section 5b (#3275), never by the refiner and never as an acceptance criterion.'
  contains "$t" 'Every script here is the development plugin'"'"'s own copy in `<skill-base-dir>/../../scripts/protection/`, never the `product` plugin'"'"'s.'
  contains "$t" 'After section 1 has read the definition, take its block'"'"'s `extensions.protection.kinds`.'
  contains "$t" '**Exit 0** — keep the printed `assessment.path`: every refiner call carries `protection: {kinds, assessment: <that path>}` (section 2).'
  contains "$t" 'When it is `[]`, the story changes no component a class depends on: write no `protection` field and go on.'
  contains "$t" '**Exit 3** — the check is inactive, as above: write no `protection` field.'
  contains "$r" '**`protection`** (optional, #3275) is present only beside `definition`, when the Feature'"'"'s definition carries kinds of information and the protection assessment is found'
  contains "$r" '`[]` when the story alters none.'
  contains "$r" 'Emit it only when the input carries `protection`.'
  contains "$g" 'judge four things more under **check 4**'
  contains "$g" 'Judged only when the definition block'"'"'s `extensions.protection.kinds` is a non-empty array and the story'"'"'s `components` is non-empty; otherwise nothing here is judged and a missing `protection` field is never a contradiction.'
}
