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

@test "exit 1: a kind other than the first, and every pair of several, are named" {
  run --separate-stderr zsh "$S" --repo "$T" --components web-app --kinds K-3,K-1
  [ "$status" -eq 1 ]
  [ "$(grep 'does not handle' <<<"$stderr")" = "web-app does not handle K-1" ]
  awk '/^```json$/ { f = 1; next } f && /^```$/ { f = 0 } f' "$A" \
    | jq '(.contributions[] | .handles) |= (if . == ["K-2", "K-3"] then ["K-1", "K-2", "K-3"] else ["K-3"] end)' \
      > "$BATS_TEST_TMPDIR/b.json"
  awk -v b="$BATS_TEST_TMPDIR/b.json" '/^```json$/ { print; while ((getline l < b) > 0) print l; skip = 1; next }
    skip && /^```$/ { skip = 0 } !skip' "$A" > "$A.new"
  mv "$A.new" "$A"
  run --separate-stderr zsh "$S" --repo "$T" --components booking-api,web-app --kinds K-1,K-2
  [ "$status" -eq 1 ]
  [ "$(grep 'does not handle' <<<"$stderr")" = $'booking-api does not handle K-1\nbooking-api does not handle K-2' ]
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

@test "exit 6: a stale assessment is check-feature-kinds' verdict, relayed" {
  git -C "$T" init -q
  git -C "$T" add docs/product/protection-scheme.yaml
  git -C "$T" -c user.name=t -c user.email=t@example.invalid -c commit.gpgsign=false commit -q -m scheme
  run --separate-stderr zsh "$S" --repo "$T" --components booking-api --kinds K-1
  [ "$status" -eq 6 ]
  contains "$stderr" "feature-kinds: stale assessment: $A"
}

@test "exit 7: an invalid assessment is check-feature-kinds' verdict, relayed" {
  sed 's/^- Uptime: Serious (L2), the highest level of any kind\.$/- Uptime: Severe (L3)./' "$A" > "$A.new"
  mv "$A.new" "$A"
  run --separate-stderr zsh "$S" --repo "$T" --components booking-api --kinds K-1
  [ "$status" -eq 7 ]
  contains "$stderr" "feature-kinds: invalid assessment: $A"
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
  mkdir -p "$BATS_TEST_TMPDIR/lone"
  cp "$S" "$BATS_TEST_TMPDIR/lone/"
  run --separate-stderr zsh "$BATS_TEST_TMPDIR/lone/check-story-components.zsh" --repo "$T" \
    --components booking-api --kinds K-1
  [ "$status" -eq 2 ]
  contains "$stderr" "a sibling script is missing: "
  contains "$stderr" "/lone/check-feature-kinds.zsh"
  cp "$DEV/check-feature-kinds.zsh" "$BATS_TEST_TMPDIR/lone/"
  run --separate-stderr zsh "$BATS_TEST_TMPDIR/lone/check-story-components.zsh" --repo "$T" \
    --components booking-api --kinds K-1
  [ "$status" -eq 2 ]
  contains "$stderr" "a sibling script is missing: "
  contains "$stderr" "/lone/resolve-product-doc.zsh"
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
  contains "$t" '**Exit 1** — a component would handle a kind the assessment does not list for it, a component is not active in the assessment, or a kind is unknown or retired: take **stop 3** with one bullet per stderr line naming a pair, a component that is not active, or an unknown or retired kind.'
  contains "$t" 'Run `protection-requirements.zsh --repo "$REPO_ROOT" --components <components>` and write its stdout, as printed, into the block'"'"'s `protection` field. An exit other than 0 there is handled as the same exit of the check above.'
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
  contains "$r" 'read the assessment'"'"'s JSON block at `protection.assessment`'
  contains "$r" 'Name each component the story changes in `components` by its `components[].id` in that block where the block has it: only a component the block lacks keeps a slug of your own, and the conductor stops on that one.'
  contains "$r" 'Judge whether the story, as drafted, alters a contribution of a component it changes: makes a component that does not matter in a class matter there, or one that degrades break, for example a component that starts storing or exposing a kind it never held.'
  contains "$r" 'Never write the `protection` field of `proposed_story_spec` yourself: the conductor writes it from a script, and a protection requirement is never an acceptance criterion.'
  contains "$r" 'An input objection that the story'"'"'s `protection` record is missing or stale is the conductor'"'"'s to clear at write-back: report it `resolved: true` with a note saying so, and ask no question for it.'
}

@test "story-readiness rejects a story whose recorded assessment no longer matches the current one" {
  local g
  g="$(flat "$GATE")"
  contains "$g" '- **Stale protection (#3275).**'
  contains "$g" 'development/scripts/protection/protection-requirements.zsh'
  contains "$g" 'the story is stale, the same way a changed `definition.sha256` is, when its block carries no `protection`, or its `protection.assessment.prose_sha256` or `protection.assessment.scheme_version` differs from the printed one.'
  contains "$g" '**Exit 3** means no scheme is found: nothing is judged.'
  contains "$g" '**Exit 5, 6 or 7** means the assessment is missing, stale or invalid: the story is stale, and the question names the script'"'"'s stderr and points at `/product:assess-protection-needs`, then `/development:refine-issue <N>`.'
  contains "$g" 'Exit 2 is first your own malformed call: fix it and re-run once. Exit 4, or a second 2, is handled as `issue-path.zsh`'"'"'s exit 3 above.'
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
  contains "$t" 'When it is active, run once, from the repo root, after Step 1 and after section 2'"'"'s gap-wait check, before the first refiner call:'
  contains "$t" '**Exit 5, 6 or 7** — no assessment, a stale one or an invalid one: take **stop 3** with the script'"'"'s stderr as the reason.'
  contains "$t" 'Taken at the first run, with no refiner call made, it records `ROUNDS=0`, `RESOLVED=0` and `RAISED` as Step 1 counted it.'
  contains "$t" '"<skill-base-dir>/../../scripts/protection/protection-requirements.zsh" --repo "$REPO_ROOT" \ > <scratch>/protection-whole.json'
  contains "$t" '**Exit 2** — first your own malformed call: fix it and re-run once. A second 2 is handled as section 1'"'"'s exit 3.'
  contains "$t" '**Exit 4, 5, 6 or 7** — handled as the same exit of the first run above. - **Exit 2** — handled as the same exit of the first run above.'
  contains "$t" '**Exit 4** — a declared submodule is not initialised: handled as section 1'"'"'s exit 3, the stderr naming `git submodule update --init`.'
  contains "$t" '**After the refiner converges and the size check passes, before Step 2.5.** Stop 3 so precedes every GitHub write. A draft that is not written back, a size stop or a filed split, is not checked: each child a split files is checked when it is refined in turn.'
  contains "$t" 'Nothing is guessed and nothing is written back. Post one comment on `<N>` that begins `technical stage: the protection assessment does not cover this story`, lists the reason, each component, class and reason, or each pair, inactive component or unknown or retired kind, as one bullet, and ends'
  contains "$t" 'run /development:refine-issue <N> again.` No label changes. A chained run'
  contains "$r" '**`protection`** (optional, #3275) is present only beside `definition`, when the Feature'"'"'s definition carries kinds of information and the protection assessment is found'
  contains "$r" '`[]` when the story alters none.'
  contains "$r" 'Emit it only when the input carries `protection`.'
  contains "$g" 'judge four things more under **check 4**'
  contains "$g" 'Judged only when the definition block'"'"'s `extensions.protection.kinds` is a non-empty array and the story'"'"'s `components` is non-empty; otherwise nothing here is judged and a missing `protection` field is never a contradiction.'
}
