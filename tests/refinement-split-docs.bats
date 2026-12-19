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

@test "the reference page's field table names the example block's keys" {
  local want got
  want="$(awk '/^```json$/ { f = 1; next } f && /^```$/ { exit } f' "$REFERENCE" | jq -r 'keys_unsorted[]')"
  got="$(awk '/^## The block.s fields$/ { f = 1; next } f && /^## / { exit } f' "$REFERENCE" \
    | sed -n 's/^| `\([a-z_]*\)` |.*/\1/p')"
  [ -n "$want" ]
  [ "$got" = "$want" ] || { printf 'page fields:\n%s\nexample keys:\n%s\n' "$got" "$want"; return 1; }
}

@test "the reference page states each script's exit codes, default ref and the extensions rule" {
  local page
  page="$(flat "$REFERENCE")"
  contains "$page" 'It exits 0 and prints `feature-definition: valid`, or exits 1 with one stderr line `feature-definition: <rule>: <detail>` per violation'
  contains "$page" 'It exits 2 on a usage error, an unreadable file, or a check that cannot complete'
  contains "$page" 'Keys under `extensions` are never checked by the validator.'
  contains "$page" 'Exit 0 stamped, 2 usage or a check that cannot complete, 3 the file fails the validator and is left unchanged'
  contains "$page" '`origin/HEAD` by default, never the working tree. Exit 0 Defined, 1 not Defined with a reason, 2 usage, 3 a git failure'
}

@test "the explanation covers the two hats, the never-asks rule, the transition rule and the feature factory" {
  local page
  page="$(flat "$EXPLAIN")"
  contains "$page" '## Two hats {#two-hats}'
  contains "$page" '## Why the technical stage never asks the product owner {#never-asks}'
  contains "$page" '## Which issues take the new path: the transition rule {#transition}'
  contains "$page" '## Where the feature factory sits {#feature-factory}'
  contains "$page" 'Every other issue keeps today'"'"'s flow, refine-issue as it always ran and then resolve-issue, unchanged: a Bug, an Idea, and an issue with **no type**, which is legacy.'
  contains "$page" 'the legacy path ends by itself rather than at a cut-over date'
  contains "$page" 'labelled `needs-definition`'
  contains "$page" 'its own `architecture-gap` issue'
  contains "$page" 'Today a person starts each Feature'"'"'s technical stage and build. The **feature factory** is later work, not built yet'
  contains "$page" '[#3607](https://github.com/timo-jakob/timos-claude-code-plugins/issues/3607)'
  contains "$page" '| Feature (`type:feature`) | yes | yes | the charter and personas, then the target architecture |'
  contains "$page" '| a story whose native parent is a Feature in the same repository | no, the Feature'"'"'s definition covers it | yes | the Feature'"'"'s definition |'
  contains "$page" '| Enabler (`type:enabler`) | no, the architect defines it | yes | the target-architecture clause it names |'
  contains "$page" '| Bug (`type:bug`) | no, its `bug-spec/v1` is its definition | today'"'"'s flow | the story it breaks |'
  contains "$page" '| Idea (`type:idea`) | not until promoted | today'"'"'s flow | as an untyped issue |'
  contains "$page" 'and, for a Feature whose stories are all in one repository, that every definition criterion is implemented by some story.'
  contains "$page" 'A story of a cross-repo Feature that is filed in another repository carries no type there, so it keeps today'"'"'s flow in that repository'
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
  contains "$define" '`dist/product/definition.pdf` and `dist/product/definition.epub`'
  contains "$define" '`dist/product/` to `.gitignore`'
  contains "$define" '`Feature definition: [docs/product/features/14/definition.md](…)`'
  run grep -cxF -- 'git fetch origin' "$DEFINE"
  [ "$output" = "1" ]
  run grep -cxF -- '<product plugin>/scripts/feature-defined.zsh --repo-dir . --issue 14' "$DEFINE"
  [ "$output" = "1" ]
  contains "$define" 'It reads your clone'"'"'s copy of the default branch (`origin/HEAD`), never your working tree, so fetch first.'
  contains "$define" 'It prints `{"defined":true,…}` and exits 0, or names why not: `missing`, `invalid`, `not-gated`, `stale-gate` or `needs-work`.'
  contains "$ready" 'The stage takes this path for an issue labelled `type:feature`, for a story whose native parent is one in the same repository, and for an issue labelled `type:enabler`.'
  contains "$ready" 'This run refines only the stories in this repository. A story filed in another repository is named in the summary and is refined there with refine-issue'"'"'s usual flow'
  contains "$ready" 'A Feature whose stories span repositories gets one story per member repository, the API-contract change first, each a native sub-issue of the Feature.'
  contains "$ready" 'with no trace to the definition: the stage follows a native parent only within one repository.'
  contains "$ready" '**Re-gates each story in this repository.** The readiness gate checks that the story'"'"'s `story-spec/v1` block links the definition whose hash still matches, that every story criterion traces to an `AC-<n>`, and that every `AC-<n>` is implemented by some story of the Feature.'
  contains "$ready" 'For a Feature with a story in another repository, this last check is not judged: check by hand that every `AC-<n>` has a story.'
  contains "$ready" 'Once it is on the default branch, every story of the Feature in this repository not yet merged carries the old hash, so the readiness gate rejects it as stale: run the technical stage again on each such story (`/development:refine-issue <story>`); on the Feature'"'"'s own number a split Feature is walked as an epic, which only visits stories labelled `needs-refinement`.'
  contains "$ready" 'A story in another repository carries no hash and is not rejected: refine it again there by hand.'
  contains "$ready" 'comments `technical stage: the definition of #14 is missing`, one bullet per missing piece'
  contains "$ready" 'The story gets a native `blockedBy` edge to it and a comment `technical stage: a gap stops this story`'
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
