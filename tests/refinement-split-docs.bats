#!/usr/bin/env bats
#
# The refinement-split pages (#3605, task 8 of epic #3199): two how-to pages,
# one per stage, the Feature definition reference and the explanation of the
# two stages.
#
# The strict docs build catches an omitted nav entry and a broken link, but not
# a page dropped from its bucket index or the MOC, a reference rule list that
# drifts from the validator's, an example that stops validating, an explanation
# that loses one of its four topics, or a pillar restated rather than linked.
# These cases pin those claims.

bats_require_minimum_version 1.5.0

load assertions

setup() {
  # a git hook or `rebase --exec` exports these, and `git -C` does not override
  # them: the throwaway repo's init would land in the real repository
  unset GIT_DIR GIT_WORK_TREE GIT_COMMON_DIR GIT_INDEX_FILE GITHUB_ACTIONS
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  DEFINE="$REPO_ROOT/docs/how-to/define-a-feature.md"
  READY="$REPO_ROOT/docs/how-to/make-a-feature-ready.md"
  REFERENCE="$REPO_ROOT/docs/reference/feature-definition.md"
  EXPLAIN="$REPO_ROOT/docs/explanation/product-and-technical-stage.md"
  VALIDATOR="$REPO_ROOT/product/scripts/validate-feature-definition.zsh"
  DEFINED="$REPO_ROOT/product/scripts/feature-defined.zsh"
  PHILOSOPHY="$REPO_ROOT/docs/explanation/philosophy.md"
  FIX="$REPO_ROOT/tests/fixtures/product-feature-definition"
}

# flat <file> — the file with every run of whitespace folded to one space
flat() { tr -s '[:space:]' ' ' < "$1"; }

# registered <nav line> <bucket index line> <MOC line> — each line is present,
# exactly once, in mkdocs.yml, the bucket's index.md and docs/index.md
registered() {
  run grep -cxF -- "$1" "$REPO_ROOT/mkdocs.yml"
  [ "$output" = "1" ] || { echo "nav entry missing: $1"; return 1; }
  run grep -cF -- "$2" "$REPO_ROOT/docs/$4/index.md"
  [ "$output" = "1" ] || { echo "bucket index entry missing: $2"; return 1; }
  run grep -cF -- "$3" "$REPO_ROOT/docs/index.md"
  [ "$output" = "1" ] || { echo "MOC entry missing: $3"; return 1; }
}

# validator_rules — the rule names the validator's header comment lists, one
# per line: the comma-separated list after `where <rule> is one of`, up to its
# full stop
validator_rules() {
  sed -n '/^# where <rule> is one of/,/\.$/p' "$VALIDATOR" \
    | sed -e 's/^# //' -e 's/where <rule> is one of//' -e 's/\.$//' \
    | tr ',' '\n' | tr -d ' ' | grep -v '^$'
}

# page_rules — the rule names in the first column of the reference page's rule
# table, under "## The validator's rules", one per line
page_rules() {
  awk '/^## The validator.s rules$/ { f = 1; next } f && /^## / { exit } f' "$REFERENCE" \
    | sed -n 's/^| `\([a-z-]*\)` |.*/\1/p'
}

# example_repo <dir> — a throwaway git repo holding the Courtside charter and
# persona registry fixtures, and the reference page's example as
# docs/product/features/14/definition.md, committed
example_repo() {
  mkdir -p "$1/docs/product/features/14"
  cp "$FIX/charter.md" "$1/docs/product/charter.md"
  cp "$FIX/personas.md" "$1/docs/personas.md"
  awk '/^````markdown$/ { f = 1; next } f && /^````$/ { exit } f' "$REFERENCE" \
    > "$1/docs/product/features/14/definition.md"
  git -C "$1" init -q
  git -C "$1" add -A
  git -C "$1" -c user.name=t -c user.email=t@example.com -c commit.gpgsign=false commit -qm example
}

@test "each page exists and is registered in the nav, its bucket index and the MOC" {
  [ -s "$DEFINE" ]
  [ -s "$READY" ]
  [ -s "$REFERENCE" ]
  [ -s "$EXPLAIN" ]
  registered '      - Define a Feature: how-to/define-a-feature.md' \
    '- [Define a Feature (`/product:define-feature`)](define-a-feature.md)' \
    '(how-to/define-a-feature.md)' how-to
  registered '      - Make a Feature ready: how-to/make-a-feature-ready.md' \
    '](make-a-feature-ready.md)' \
    '(how-to/make-a-feature-ready.md)' how-to
  registered '      - Feature definition format: reference/feature-definition.md' \
    '- [Feature definition format](feature-definition.md)' \
    '(reference/feature-definition.md)' reference
  registered '      - The product stage and the technical stage: explanation/product-and-technical-stage.md' \
    '- [The product stage and the technical stage](product-and-technical-stage.md)' \
    '(explanation/product-and-technical-stage.md)' explanation
}

@test "the reference page's rule list is the validator's rule list" {
  local want got
  want="$(validator_rules | LC_ALL=C sort)"
  got="$(page_rules | LC_ALL=C sort)"
  # the validator's list is not empty, so an equal empty page list cannot pass
  [ "$(validator_rules | wc -l | tr -d ' ')" -ge 8 ]
  [ "$got" = "$want" ] || { printf 'page rules:\n%s\nvalidator rules:\n%s\n' "$got" "$want"; return 1; }
  # each rule is named once on the page's table, not twice
  [ "$(page_rules | wc -l | tr -d ' ')" = "$(validator_rules | wc -l | tr -d ' ')" ]
}

@test "the reference page's example passes the validator and the Defined check" {
  local R="$BATS_TEST_TMPDIR/repo"
  example_repo "$R"
  [ -s "$R/docs/product/features/14/definition.md" ]
  run --separate-stderr "$VALIDATOR" "$R/docs/product/features/14/definition.md"
  [ "$status" -eq 0 ] || { echo "$stderr"; return 1; }
  [ "$output" = "feature-definition: valid" ]
  run --separate-stderr "$DEFINED" --repo-dir "$R" --issue 14 --ref HEAD
  [ "$status" -eq 0 ] || { echo "$output $stderr"; return 1; }
  run jq -e '.defined == true and .path == "docs/product/features/14/definition.md"' <<< "$output"
  [ "$status" -eq 0 ]
}

@test "the reference page names every not-Defined reason and the three scripts" {
  local page
  page="$(flat "$REFERENCE")"
  local reason
  for reason in missing invalid not-gated stale-gate needs-work; do
    contains "$page" "| \`$reason\` |"
  done
  contains "$page" '`product/scripts/validate-feature-definition.zsh <definition.md>`'
  contains "$page" '`product/scripts/stamp-definition-gate.zsh --file <definition.md> --verdict-file <verdict.json>`'
  contains "$page" '`product/scripts/feature-defined.zsh --repo-dir <dir> --issue <N> [--ref <ref>]`'
  contains "$page" 'ARCHITECTURE.md#feature-definition-contract-feature-definitionv1'
}

@test "the explanation covers the two hats, the never-asks rule, the transition rule and the feature factory" {
  local page
  page="$(flat "$EXPLAIN")"
  contains "$page" '## Two hats {#two-hats}'
  contains "$page" '## Why the technical stage never asks the product owner {#never-asks}'
  contains "$page" '## Which issues take the new path: the transition rule {#transition}'
  contains "$page" '## Where the feature factory sits {#feature-factory}'
  contains "$page" 'an issue with **no type** is legacy and keeps today'"'"'s flow'
  contains "$page" 'the legacy path ends by itself rather than at a cut-over date'
  contains "$page" 'labelled `needs-definition`'
  contains "$page" 'its own `architecture-gap` issue'
  contains "$page" 'Today a person starts each Feature'"'"'s technical stage and build. The **feature factory** is later work, not built yet'
  contains "$page" '[#3607](https://github.com/timo-jakob/timos-claude-code-plugins/issues/3607)'
}

@test "the how-to pages name their commands, their outputs and their stops" {
  local define ready
  define="$(flat "$DEFINE")"
  ready="$(flat "$READY")"
  contains "$define" '/product:define-feature 14'
  contains "$define" '/product:define-feature 14 --reason'
  contains "$define" '`docs/product/features/14/definition.md`'
  contains "$define" '**A Feature is Defined only once its definition, gate passing and hash matching, is on the default branch.**'
  contains "$define" 'The skill never commits or pushes.'
  contains "$define" 'offers `/product:define-charter`'
  contains "$ready" '/development:refine-issue 14'
  contains "$ready" 'labels the Feature `needs-definition`'
  contains "$ready" 'labelled `architecture-gap`'
  contains "$ready" 'waits on architecture gap #<G>'
  contains "$ready" 'takes refine-issue'"'"'s usual flow, unchanged'
}

@test "every pillar link resolves from its page, and the explanation links at least one" {
  run grep -oE '\]\([^)]*pillar-[^)]*\)' "$EXPLAIN"
  [ "$status" -eq 0 ]
  [ -n "$output" ]
  local page link want
  for page in "$DEFINE" "$READY" "$REFERENCE" "$EXPLAIN"; do
    want='\]\(\.\./explanation/philosophy\.md#pillar-[1-6]\)'
    if [ "$page" = "$EXPLAIN" ]; then want='\]\(philosophy\.md#pillar-[1-6]\)'; fi
    while IFS= read -r link; do
      run grep -qxE "$want" <<< "$link"
      [ "$status" -eq 0 ] || { echo "pillar link in the wrong form in ${page##*/}: $link"; return 1; }
    done < <(grep -oE '\]\([^)]*pillar-[^)]*\)' "$page")
  done
}

@test "no page restates a pillar's italic one-liner" {
  local -a lines=()
  local line
  # the italic line right under each pillar's H2, asterisks stripped, folded
  while IFS= read -r line; do
    lines+=("$line")
  done < <(awk '/^## .*\{#pillar-[1-6]\}$/ { f = 1; buf = ""; next }
    f && /^\*/ { buf = $0; next }
    f && buf != "" && /^$/ { print buf; f = 0; buf = ""; next }
    f && buf != "" { buf = buf " " $0 }' "$PHILOSOPHY" | tr -d '*' | sed -e 's/  */ /g' -e 's/ $//')
  [ "${#lines[@]}" -eq 6 ]
  local page
  for page in "$DEFINE" "$READY" "$REFERENCE" "$EXPLAIN"; do
    for line in "${lines[@]}"; do
      lacks "$(flat "$page")" "$line"
    done
  done
}
