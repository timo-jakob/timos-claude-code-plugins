#!/usr/bin/env bats
#
# The Feature definition contract (#3598, task 1 of #3199): pins the
# load-bearing sentences of ARCHITECTURE.md's *Feature definition contract
# (`feature-definition/v1`)*, scoped to that section so a clause stated
# elsewhere in the document cannot satisfy a needle, and checks that the
# section and the validator name the same rules and that its example is valid.

bats_require_minimum_version 1.5.0

load assertions

setup() {
  # a git hook or `rebase --exec` exports these, and `git -C` does not override
  # them: the throwaway repo's init would land in the real repository
  unset GIT_DIR GIT_WORK_TREE GIT_COMMON_DIR GIT_INDEX_FILE GITHUB_ACTIONS
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  ARCH="$REPO_ROOT/ARCHITECTURE.md"
  S="$REPO_ROOT/product/scripts/validate-feature-definition.zsh"
  # from the section's own heading to the next `## ` heading; `### ` stays inside
  RAW="$(awk '/^## Feature definition contract \(`feature-definition\/v1`\)$/ { f = 1; print; next }
              f && /^## / { exit } f' "$ARCH")"
  SECTION="$(printf '%s' "$RAW" | tr -s '[:space:]' ' ')"
}

@test "the section exists and comes right after the protection-needs contract" {
  [ -n "$SECTION" ]
  local next
  next="$(awk '/^```/ { fence = !fence; next } fence { next }
               /^## Protection needs \(`protection-needs\/v1`\)$/ { f = 1; next } f && /^## / { print; exit }' "$ARCH")"
  [ "$next" = '## Feature definition contract (`feature-definition/v1`)' ]
}

@test "one file per Feature, and the issue only links to it" {
  contains "$SECTION" '**There is one file per Feature, at `docs/product/features/<issue>/definition.md`**'
  contains "$SECTION" '**The issue only links to the file.** The Feature'"'"'s issue body carries a link to `definition.md` and no copy of its content'
}

@test "criteria describe behaviour" {
  contains "$SECTION" '**Criteria describe behaviour.** An acceptance criterion states what a user can observe, never how it is built: it names no file, module, library or wiring.'
}

@test "extensions is the one extension point, and its keys are never checked" {
  contains "$SECTION" '**`extensions` is the one extension point.**'
  contains "$SECTION" '**Keys under `extensions` are accepted and never checked by this validator**'
  contains "$SECTION" 'Adding a top-level field is a change to this contract.'
}

@test "Defined means the default branch" {
  contains "$SECTION" '**A Feature is Defined only when a valid `definition.md` whose `gate` section passes and whose gate hash matches the content is on the default branch.**'
  contains "$SECTION" 'A definition on a branch, or one edited after its gate ran, is not Defined.'
}

@test "the gate section names its one writer and one reader, and links where the digest is fixed" {
  contains "$SECTION" 'The gate stamp is the one writer of `sha256` and `charter_version` and the Defined check their one reader (#3599): how the digest is computed and what names a charter version are fixed in [The gate and Defined](#the-gate-and-defined), and whether `sha256` matches the content is the Defined check'"'"'s question.'
  contains "$SECTION" 'example only (`prose_sha256`, `gate.sha256` and `gate.charter_version` are illustrative digests)'
  grep -qx '### The gate and Defined' "$ARCH"
}

@test "the layout and provenance are the persona contract's, given as a link and not restated" {
  contains "$SECTION" 'sits between `<!-- feature-definition:prose:start -->` and `<!-- feature-definition:prose:end -->`. It is followed by a collapsed `<details>` block holding one fenced `json` object'
  contains "$SECTION" "Provenance is the persona contract's mechanism, unchanged"
  contains "$SECTION" '[Provenance and staleness detection](#provenance-and-staleness-detection)'
  lacks "$SECTION" 'strip trailing whitespace'
}

@test "the contract's rule table names exactly the validator's rules" {
  local doc script
  doc="$(printf '%s\n' "$RAW" | sed -n '/^| Rule | A violation |$/,/^$/p' \
    | sed -n 's/^| `\([a-z-]*\)` | .*/\1/p' | sort)"
  script="$(sed -n '/^# where <rule> is one of/,/^#$/p' "$S" | tr -d '#,.' | tr -s '[:space:]' '\n' \
    | grep -E '^[a-z]+(-[a-z]+)*$' | grep -vx -e where -e rule -e is -e one -e of | sort)"
  [ "$(printf '%s\n' "$doc" | wc -l | tr -d ' ')" -eq 8 ]
  [ "$doc" = "$script" ]
}

@test "the example is a booking product with one persona, three criteria, one target and one extensions key" {
  local block="$BATS_TEST_TMPDIR/example.json"
  printf '%s\n' "$RAW" | awk '/^```json$/ { f = 1; next } f && /^```$/ { exit } f' > "$block"
  run jq -r '[.schema, (.personas | length), (.acceptance_criteria | length), (.non_functional | length),
              (.extensions | keys | length)] | @tsv' "$block"
  [ "$output" = $'feature-definition/v1\t1\t3\t1\t1' ]
}

@test "the example passes the validator in a repo that has its charter ids and persona" {
  local r="$BATS_TEST_TMPDIR/repo" block="$BATS_TEST_TMPDIR/example.json" d h
  printf '%s\n' "$RAW" | awk '/^```json$/ { f = 1; next } f && /^```$/ { exit } f' > "$block"
  mkdir -p "$r/docs/product/features/42"
  git -C "$r" init -q
  printf '<!-- charter:prose:end -->\n```json\n{"values": [{"id": "V-1"}], "scope": [{"id": "S-2"}]}\n```\n' \
    > "$r/docs/product/charter.md"
  printf '<!-- personas:prose:end -->\n```json\n{"personas": [{"id": "mara-diner"}]}\n```\n' > "$r/docs/personas.md"
  d="$r/docs/product/features/42/definition.md"
  h="$(printf 'Cancel a table booking.\n' | zsh "$REPO_ROOT/product/scripts/prose-hash.zsh")"
  {
    printf '<!-- feature-definition:prose:start -->\nCancel a table booking.\n<!-- feature-definition:prose:end -->\n\n'
    printf '<details>\n<summary>block</summary>\n\n```json\n'
    jq --arg h "$h" '.provenance.prose_sha256 = $h' "$block"
    printf '```\n\n</details>\n'
  } > "$d"
  run --separate-stderr zsh "$S" "$d"
  [ "$status" -eq 0 ]
  [ "$output" = "feature-definition: valid" ]
}
