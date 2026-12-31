#!/usr/bin/env bats
#
# The quality part's three pages (#3839, epic #3830): the explanation, the seal
# reference and the adoption how-to.
#
# The reference page's rule and exit-code tables are held to
# quality/scripts/acceptance-seal.zsh itself, and the how-to's commands are run:
# the adoption step's sealing commands and the edit-and-reseal steps each run in
# a scratch repo, so a page that drifts from the script reds here.

bats_require_minimum_version 1.5.0

load assertions

setup() {
  unset GIT_DIR GIT_WORK_TREE GIT_COMMON_DIR GIT_INDEX_FILE GITHUB_ACTIONS
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  EXPLAIN="$REPO_ROOT/docs/explanation/quality-part.md"
  REFERENCE="$REPO_ROOT/docs/reference/acceptance-seal.md"
  HOWTO="$REPO_ROOT/docs/how-to/adopt-quality.md"
  SEAL="$REPO_ROOT/quality/scripts/acceptance-seal.zsh"
  ADOPTION="$REPO_ROOT/development/skills/maintenance/scripts/quality-adoption.zsh"
  PHILOSOPHY="$REPO_ROOT/docs/explanation/philosophy.md"
}

# flat <file> — the file on one line, so a needle may cross a line break
flat() { tr -s '[:space:]' ' ' < "$1"; }

# section <heading> <file> — the lines under the line `<heading>`, up to the
# next heading of the same or a higher level
section() {
  awk -v h="$1" '
    BEGIN { split(h, parts, " "); level = length(parts[1]) }
    $0 == h { on = 1; next }
    on && /^#+ / { split($0, q, " "); if (length(q[1]) <= level) exit }
    on { print }
  ' "$2"
}

# sh_blocks <dir> — read a page section on stdin and write each ```sh block,
# its indent removed, to <dir>/<n>.sh; print how many there are
sh_blocks() {
  mkdir -p "$1"
  awk -v dir="$1" '
    !on && /^ *```sh$/ { on = 1; n++; match($0, /^ */); ind = RLENGTH; next }
    on && /^ *```$/ { on = 0; next }
    on { print substr($0, ind + 1) > (dir "/" n ".sh") }
    END { print n + 0 }
  '
}

# column <heading> <file> — the first cell of every body row of the first table
# under the line `<heading>`, backticks removed, in page order
column() {
  section "$1" "$2" | awk '
    !done && /^\|/ { seen++; if (seen > 2) { split($0, c, "|"); v = c[2]; gsub(/[ `]/, "", v); print v } }
    seen && !/^\|/ { done = 1 }
  '
}

# script_rules — every rule the seal script's code reports
script_rules() {
  grep -v '^[[:space:]]*#' "$SEAL" | grep -oE 'rule: "[a-z-]+"|\$me\): human-approval' \
    | sed -E -e 's/^rule: "//' -e 's/"$//' -e 's/^\$me\): //' | LC_ALL=C sort -u
}

# script_exits — every code the seal script exits with, 0 included
script_exits() {
  { echo 0; grep -v '^[[:space:]]*#' "$SEAL" | grep -oE '(exit|die) [0-9]+' | sed -E 's/^(exit|die) //'; } \
    | LC_ALL=C sort -u
}

# box_lines <file> — the lines of <file> holding a box-drawing character
# (U+2500 to U+257F, UTF-8 E2 94 xx and E2 95 xx)
box_lines() { LC_ALL=C grep -n -e $'\xe2\x94' -e $'\xe2\x95' "$1"; }

# scratch_repo <dir> — a git repo at <dir> with the seal's check script, a
# manifest and two acceptance tests sealed by story 12, committed
scratch_repo() {
  mkdir -p "$1/tests/acceptance/cli" "$1/scripts" "$BATS_TEST_TMPDIR/first/cli"
  cp "$SEAL" "$1/scripts/check-acceptance-seal.zsh"
  printf '@test "exports the orders" { true; }\n' > "$BATS_TEST_TMPDIR/first/cli/export-orders.bats"
  printf '@test "lists the orders" { true; }\n' > "$BATS_TEST_TMPDIR/first/cli/list-orders.bats"
  printf '{"schema": "acceptance-seal/v1", "files": {}}\n' > "$1/tests/acceptance/SEALED.json"
  git -C "$1" init -q -b main
  git -C "$1" config user.email docs@example.invalid
  git -C "$1" config user.name docs
  zsh "$SEAL" seal --repo "$1" --story 12 --from "$BATS_TEST_TMPDIR/first" \
    --ledger "$BATS_TEST_TMPDIR/first-ledger.jsonl" --verdict written > /dev/null
  git -C "$1" add -A
  git -C "$1" commit -qm base
}

# --- registration -----------------------------------------------------------

@test "the three pages exist and each is in its bucket's index, the MOC and the mkdocs nav" {
  local page bucket name
  for page in explanation/quality-part.md reference/acceptance-seal.md how-to/adopt-quality.md; do
    bucket="${page%%/*}"
    name="${page#*/}"
    [ -f "$REPO_ROOT/docs/$page" ] || { echo "missing: docs/$page"; return 1; }
    run grep -cF "($name)" "$REPO_ROOT/docs/$bucket/index.md"
    [ "$output" -eq 1 ] || { echo "not in docs/$bucket/index.md: $name"; return 1; }
    run grep -cF "($page)" "$REPO_ROOT/docs/index.md"
    [ "$output" -eq 1 ] || { echo "not in docs/index.md: $page"; return 1; }
    run grep -cE "^ +- .+: $page\$" "$REPO_ROOT/mkdocs.yml"
    [ "$output" -eq 1 ] || { echo "not in the nav: $page"; return 1; }
  done
}

@test "the resolve-issue page, the plugin overview and the README point at the pages" {
  contains "$(cat "$REPO_ROOT/docs/explanation/workflow-resolve-issue.md")" "](quality-part.md)"
  contains "$(cat "$REPO_ROOT/docs/explanation/workflow-resolve-issue.md")" '| `quality:acceptance-author` |'
  contains "$(cat "$REPO_ROOT/docs/reference/plugins.md")" "](../explanation/quality-part.md)"
  contains "$(cat "$REPO_ROOT/docs/reference/plugins.md")" "](acceptance-seal.md)"
  contains "$(cat "$REPO_ROOT/docs/reference/plugins.md")" "](../how-to/adopt-quality.md)"
  run grep -E '^\| \*\*quality\*\* \|.*\]\(docs/explanation/quality-part\.md\).*\]\(docs/how-to/adopt-quality\.md\)' \
    "$REPO_ROOT/README.md"
  [ "$status" -eq 0 ]
}

@test "the plugin overview's quality section names scripts, tools and exit codes the plugin has" {
  local body name tools
  body="$(section "## quality" "$REPO_ROOT/docs/reference/plugins.md")"
  run grep -oE '`[a-z-]+\.zsh' <<< "$body"
  [ "$status" -eq 0 ]
  for name in "${lines[@]}"; do
    [ -f "$REPO_ROOT/quality/scripts/${name#\`}" ] || { echo "no such script: ${name#\`}"; return 1; }
  done
  body="$(tr -s '[:space:]' ' ' <<< "$body")"
  tools="$(sed -nE 's/^tools: (.+)$/\1/p' "$REPO_ROOT/quality/agents/acceptance-author.md")"
  contains "$body" "Its tools are ${tools%, *} and ${tools##*, }, so it has no shell."
  contains "$body" "an input that resolves anywhere else exits 5"
  grep -q '^refuse() { die 5 "outside the allow-list' "$REPO_ROOT/quality/scripts/build-bundle.zsh"
  contains "$body" "exits 3 when the repo has no runner for a test"
  grep -q 'die 3 "no runner for ' "$REPO_ROOT/quality/scripts/dry-run-tests.zsh"
  contains "$body" "The plugin ships no skill yet."
  [ ! -e "$REPO_ROOT/quality/skills" ]
}

# --- the explanation --------------------------------------------------------

@test "the explanation states what quality may read and what the bundle never holds" {
  local f
  f="$(flat "$EXPLAIN")"
  contains "$f" "**Quality reads documents that describe behaviour from outside, and never implementation code.**"
  contains "$f" "It never holds a source file, a diff, a commit log, or anything the implementing session wrote about its plan."
  contains "$f" "There is no fallback."
}

@test "the explanation states the seal's limits: a convention plus three checks, the start hook and the CI job outside" {
  local f
  f="$(flat "$EXPLAIN")"
  contains "$f" "**The seal is a convention plus three checks, not a sandbox.**"
  contains "$f" "**The start hook and the acceptance CI job are outside the seal.**"
  run grep -c '^[0-9]\. \*\*\(In the run\|In CI\|At approval\)\*\*' "$EXPLAIN"
  [ "$output" -eq 3 ]
}

@test "the explanation names the three further roadmap steps as planned, not built" {
  local body
  body="$(section "## What comes next" "$EXPLAIN")"
  contains "$(tr -s '[:space:]' ' ' <<< "$body")" "The other three are **planned, not built**"
  run grep -cE '^[0-9]\. \*\*' <<< "$body"
  [ "$output" -eq 3 ]
  contains "$body" "**A complete staging system**"
  contains "$body" "**Black-box verification on staging**"
  contains "$body" '**A `security` part**'
}

# --- the reference ----------------------------------------------------------

@test "the reference's rule table lists exactly the rules the seal script reports" {
  local documented
  # the rule table's rows: a first cell that is one backticked word
  documented="$(section "## The three checks" "$REFERENCE" | sed -nE 's/^\| `([a-z-]+)` \|.*/\1/p')"
  [ -n "$documented" ]
  run script_rules
  [ "$status" -eq 0 ]
  # human-approval is approval's line, documented in prose under the same heading
  [ "$(grep -v '^human-approval$' <<< "$output")" = "$(LC_ALL=C sort -u <<< "$documented")" ] || {
    echo "script: $output"; echo "page: $documented"; return 1; }
  contains "$(section "## The three checks" "$REFERENCE")" '`acceptance-seal: human-approval: <path>`'
}

@test "the reference's exit-code table lists exactly the codes the seal script exits with, one column per mode" {
  run column "## Exit codes" "$REFERENCE"
  [ "$output" = "$(script_exits)" ] || { echo "page: $output"; echo "script: $(script_exits)"; return 1; }
  local header mode modes
  header="$(section "## Exit codes" "$REFERENCE" | grep '^| Exit |')"
  modes="$(sed -nE 's/^\[\[ "\$mode" == \(([a-z|]+)\) \]\] \|\| usage$/\1/p' "$SEAL" | tr '|' ' ')"
  # the reader saw the script's modes: an empty list would pass the loop below unrun
  [ "$modes" = "seal check evidence approval" ] || { echo "modes read from the script: $modes"; return 1; }
  for mode in $modes; do
    contains "$header" "| \`$mode\` |"
  done
}

@test "NON-VACUITY: the script readers see every rule and every exit code" {
  run script_rules
  [ "$output" = "$(printf 'changed\nhuman-approval\nmissing\nunaccounted\nunlisted')" ]
  run script_exits
  [ "$output" = "$(printf '0\n1\n2\n3\n4')" ]
}

@test "the reference's manifest example is a manifest the seal script accepts" {
  local repo="$BATS_TEST_TMPDIR/ref"
  mkdir -p "$repo/tests/acceptance/cli"
  section "## The manifest" "$REFERENCE" | awk '/^```json$/ { on = 1; next } on && /^```$/ { on = 0; done = 1 } on && !done' \
    > "$repo/tests/acceptance/SEALED.json"
  run jq -e '.schema == "acceptance-seal/v1" and (.files | length == 1)' "$repo/tests/acceptance/SEALED.json"
  [ "$status" -eq 0 ]
  # the listed file is absent, so the script reads the manifest and reports it missing (exit 1), never exit 3
  run zsh "$SEAL" check --repo "$repo"
  [ "$status" -eq 1 ]
  contains "$output" "acceptance-seal: missing: cli/export-orders.bats"
  # an entry with story 0 is a manifest too, as the field table says
  contains "$(cat "$REFERENCE")" 'the story whose run last sealed the file, 1 or more; `0` means sealed by bootstrap |'
  sed -i.bak 's/"story": 412/"story": 0/' "$repo/tests/acceptance/SEALED.json"
  run zsh "$SEAL" check --repo "$repo"
  [ "$status" -eq 1 ]
}

@test "the reference's ledger example and field table are a ledger line the seal script writes and reads" {
  local repo="$BATS_TEST_TMPDIR/led" ledger="$BATS_TEST_TMPDIR/example-ledger.jsonl"
  section "## The ledger" "$REFERENCE" | awk '/^```json$/ { on = 1; next } on && /^```$/ { on = 0 } on' > "$ledger"
  run zsh "$SEAL" evidence --ledger "$ledger"
  [ "$status" -eq 0 ] || { echo "$output"; return 1; }
  contains "$output" '| `cli/export-orders.bats` | added | #412 | written |'
  # the table's fields are the fields of a line a real seal wrote, in its order
  scratch_repo "$repo"
  run column "## The ledger" "$REFERENCE"
  [ "$output" = "$(head -n 1 "$BATS_TEST_TMPDIR/first-ledger.jsonl" | jq -r 'keys_unsorted[]')" ] || { echo "page: $output"; return 1; }
  # the change values are the script's, and a line with story 0 is no ledger line
  contains "$(cat "$REFERENCE")" '| `change` | `added`, `changed` or `removed` |'
  grep -qF '(.change | IN("added", "changed", "removed"))' "$SEAL"
  sed -i.bak 's/"story":412/"story":0/' "$ledger"
  run zsh "$SEAL" evidence --ledger "$ledger"
  [ "$status" -eq 3 ]
}

@test "the reference's exit-code cells are the codes each mode of the seal script exits with" {
  local rows page script d="$BATS_TEST_TMPDIR/bare"
  rows="$(section "## Exit codes" "$REFERENCE" | grep -E '^\| [0-9] \|')"
  # the page: one "<mode> <code>" per cell that is not a dash
  page="$(awk -F ' *[|] *' '{ split("seal check evidence approval", m, " ")
    for (i = 1; i <= 4; i++) if ($(i + 2) != "—") print m[i], $2 }' <<< "$rows" | LC_ALL=C sort -u)"
  [ -n "$page" ]
  # the script: every mode falls off its end with 0 and calls usage, which exits 2; the rest is in its case arm
  script="$(awk '/^(seal|check|evidence|approval)\)$/ { mode = substr($0, 1, length($0) - 1); print mode, 0; print mode, 2 }
    mode && !/^[[:space:]]*#/ { s = $0
      while (match(s, /(exit|die) [0-9]+/)) { c = substr(s, RSTART, RLENGTH); sub(/^[a-z]+ /, "", c); print mode, c; s = substr(s, RSTART + RLENGTH) } }
    ' "$SEAL" | LC_ALL=C sort -u)"
  [ "$page" = "$script" ] || { echo "page: $page"; echo "script: $script"; return 1; }
  contains "$rows" '| 0 | sealed; stdout `acceptance-seal: sealed: <n> added, <n> changed, <n> removed` | intact; stdout `acceptance-seal: intact` |'
  # 2, 3 and 4 print nothing on stdout
  contains "$(flat "$REFERENCE")" "On 2, 3 and 4 nothing is printed on stdout."
  mkdir -p "$d"
  run --separate-stderr zsh "$SEAL" check --repo "$d"
  [ "$status" -eq 4 ]
  [ -z "$output" ]
  run --separate-stderr zsh "$SEAL" seal --repo "$d" --story 1 --from "$d" --ledger "$BATS_TEST_TMPDIR/l.jsonl" --verdict written
  [ "$status" -eq 4 ]
  [ -z "$output" ]
  run --separate-stderr zsh "$SEAL" evidence --nope
  [ "$status" -eq 2 ]
  [ -z "$output" ]
  run --separate-stderr zsh "$SEAL" evidence --ledger "$d"
  [ "$status" -eq 3 ]
  [ -z "$output" ]
}

# --- the how-to -------------------------------------------------------------

@test "the how-to's adoption steps are the adoption issue's four steps, in order" {
  local page body title path
  page="$(section "## Adopt quality in an existing repo" "$HOWTO" | grep -E '^### [0-9]\. ' | sed -E 's/^### ([0-9])\..*/\1/')"
  [ "$page" = "$(printf '1\n2\n3\n4')" ]
  # the issue title the page quotes is the one the adoption script files
  title="$(sed -nE 's/^title="(.+)"$/\1/p' "$ADOPTION")"
  [ -n "$title" ]
  contains "$(flat "$HOWTO")" "\`$title\`"
  # every bootstrap template the page cites exists
  run grep -oE '`development/skills/bootstrap/templates/[^`]+`' "$HOWTO"
  [ "$status" -eq 0 ]
  for path in "${lines[@]}"; do
    path="${path//\`/}"
    [ -f "$REPO_ROOT/$path" ] || { echo "the how-to cites a template that does not exist: $path"; return 1; }
  done
  # step 2 cites a section and a list step of the Approver policy template: both are there, under those names
  path="$REPO_ROOT/development/skills/bootstrap/templates/common/approver-policy-core.md.tmpl"
  contains "$(flat "$HOWTO")" 'add the *Sealed acceptance tests* section of the bootstrap template'
  contains "$(flat "$HOWTO")" 'step 6 of its *How the Approver reads this file* list'
  grep -q '^## Sealed acceptance tests' "$path"
  section "## How the Approver reads this file" "$path" | grep -q '^6\. Apply \*\*Sealed acceptance tests\*\*'
  body="$(zsh "$ADOPTION" body)"
  contains "$(flat "$HOWTO")" '`tests/acceptance/SEALED.json` holding `{"schema": "acceptance-seal/v1", "files": {}}`'
  contains "$body" '`tests/acceptance/SEALED.json` holding `{"schema": "acceptance-seal/v1", "files": {}}`'
  contains "$(flat "$HOWTO")" "Steps 1 to 3 land in **one pull request**"
  contains "$(flat "$HOWTO")" 'make sure `git status --short tests/acceptance` lists no untracked file'
  contains "$(flat "$HOWTO")" 'Commit the manifest and every file under `tests/acceptance/` it lists'
  contains "$(flat "$HOWTO")" 'the absolute path of a new, empty directory outside the repository'
  contains "$(flat "$HOWTO")" 'make `acceptance-seal` a required status check'
}

@test "the how-to's sealing commands are the adoption issue's, and they seal an existing tree intact" {
  local dir="$BATS_TEST_TMPDIR/adopt" n repo="$BATS_TEST_TMPDIR/legacy"
  n="$(section "### 3. Seal the existing tests, by hand" "$HOWTO" | sh_blocks "$dir")"
  [ "$n" -eq 1 ]
  # the issue body's block, with its own placeholder, is the same command
  zsh "$ADOPTION" body | awk '/^```sh$/ { on = 1; next } on && /^```$/ { on = 0; done = 1 } on && !done' > "$BATS_TEST_TMPDIR/issue.sh"
  [ "$(sed "s/<this issue's number>/<the adoption issue's number>/" "$BATS_TEST_TMPDIR/issue.sh")" = "$(cat "$dir/1.sh")" ]
  # run it on a repo with legacy tests, an ignored cache file and the step-1 manifest
  mkdir -p "$repo/tests/acceptance/rest" "$repo/scripts" "$repo/tests/acceptance/.cache"
  cp "$SEAL" "$repo/scripts/check-acceptance-seal.zsh"
  printf 'GET /orders returns 200\n' > "$repo/tests/acceptance/rest/orders.hurl"
  printf 'stale\n' > "$repo/tests/acceptance/.cache/run.db"
  printf '.cache/\n' > "$repo/tests/acceptance/.gitignore"
  printf '{"schema": "acceptance-seal/v1", "files": {}}\n' > "$repo/tests/acceptance/SEALED.json"
  git -C "$repo" init -q -b main
  sed -e "s#<scratch>#$BATS_TEST_TMPDIR/s#g" -e "s/<the adoption issue's number>/77/" "$dir/1.sh" > "$dir/run.sh"
  run bash -c "cd '$repo' && bash '$dir/run.sh'"
  [ "$status" -eq 0 ] || { echo "$output"; return 1; }
  run zsh "$repo/scripts/check-acceptance-seal.zsh" check --repo "$repo"
  [ "$status" -eq 0 ]
  [ "$output" = "acceptance-seal: intact" ]
  run jq -r '.files | to_entries | map("\(.key)=\(.value.story)") | join(",")' "$repo/tests/acceptance/SEALED.json"
  [ "$output" = ".gitignore=77,rest/orders.hurl=77" ]
}

@test "the how-to's edit-and-reseal steps reseal a test intact, and approval leaves the PR to a human" {
  local dir="$BATS_TEST_TMPDIR/reseal-steps" n repo="$BATS_TEST_TMPDIR/app" base
  n="$(section "## Edit and reseal a sealed test" "$HOWTO" | sh_blocks "$dir")"
  [ "$n" -eq 2 ]
  scratch_repo "$repo"
  base="$(git -C "$repo" rev-parse HEAD)"
  # an edit in place is a broken seal until it is resealed
  printf '# edited in place\n' >> "$repo/tests/acceptance/cli/export-orders.bats"
  run zsh "$SEAL" check --repo "$repo"
  [ "$status" -eq 1 ]
  contains "$output" "acceptance-seal: changed: cli/export-orders.bats"
  git -C "$repo" checkout -q -- tests/acceptance/cli/export-orders.bats
  # step 1: copy; step 2: edit the copy; step 3: reseal
  sed -e "s#<scratch>#$BATS_TEST_TMPDIR/s#g" -e 's/<issue>/91/' "$dir/1.sh" > "$dir/copy.sh"
  sed -e "s#<scratch>#$BATS_TEST_TMPDIR/s#g" -e 's/<issue>/91/' "$dir/2.sh" > "$dir/seal.sh"
  run bash -c "cd '$repo' && bash '$dir/copy.sh'"
  [ "$status" -eq 0 ] || { echo "$output"; return 1; }
  printf '@test "exports the orders as CSV" { true; }\n' > "$BATS_TEST_TMPDIR/s/reseal/cli/export-orders.bats"
  run bash -c "cd '$repo' && bash '$dir/seal.sh'"
  [ "$status" -eq 0 ] || { echo "$output"; return 1; }
  [ "$output" = "acceptance-seal: sealed: 0 added, 1 changed, 0 removed" ]
  contains "$(flat "$HOWTO")" "It prints \`acceptance-seal: sealed: 0 added, 1 changed, 0 removed\`."
  contains "$(flat "$HOWTO")" "Any other count means \`--from\` held something other than the one edited test: stop"
  contains "$(flat "$HOWTO")" "a new, empty directory, never one an earlier reseal used"
  # step 4: the check is intact
  run zsh "$repo/scripts/check-acceptance-seal.zsh" check --repo "$repo"
  [ "$status" -eq 0 ]
  [ "$output" = "acceptance-seal: intact" ]
  # step 6: a body with no quality evidence leaves the PR to a human
  printf 'Type: test change\n' > "$BATS_TEST_TMPDIR/pr-body.md"
  git -C "$repo" add -A
  git -C "$repo" commit -qm reseal
  run zsh "$SEAL" approval --repo "$repo" --base "$base" --body-file "$BATS_TEST_TMPDIR/pr-body.md"
  [ "$status" -eq 1 ]
  [ "$output" = "acceptance-seal: human-approval: cli/export-orders.bats" ]
  contains "$(flat "$HOWTO")" "\`acceptance-seal: human-approval: cli/export-orders.bats\`"
}

@test "the how-to's removal route deletes a sealed test with an empty --from and keeps the seal intact" {
  local repo="$BATS_TEST_TMPDIR/app2"
  contains "$(flat "$HOWTO")" 'pass an empty `--from` directory and `--remove cli/export-orders.bats`'
  scratch_repo "$repo"
  mkdir -p "$BATS_TEST_TMPDIR/empty"
  run zsh "$repo/scripts/check-acceptance-seal.zsh" seal --repo "$repo" --story 91 --from "$BATS_TEST_TMPDIR/empty" \
    --ledger "$BATS_TEST_TMPDIR/rm-ledger.jsonl" --verdict corrected --remove cli/export-orders.bats
  [ "$status" -eq 0 ]
  [ "$output" = "acceptance-seal: sealed: 0 added, 0 changed, 1 removed" ]
  run zsh "$repo/scripts/check-acceptance-seal.zsh" check --repo "$repo"
  [ "$status" -eq 0 ]
}

@test "the how-to pins the human's approval and that automated PRs never reseal" {
  local f
  f="$(flat "$HOWTO")"
  contains "$f" "6. **A human approves it.** A hand reseal's ledger is never rendered into a pull request body"
  contains "$f" "Automated pull requests, from maintenance, Renovate or a CI fixer, never take these steps."
}

# --- every page -------------------------------------------------------------

@test "the three pages hold no box-drawing character" {
  local page
  for page in "$EXPLAIN" "$REFERENCE" "$HOWTO"; do
    run box_lines "$page"
    [ "$status" -eq 1 ] || { echo "box-drawing in $page: $output"; return 1; }
  done
  # the explanation's diagram is there, in plain ASCII
  run grep -c '^```text$' "$EXPLAIN"
  [ "$output" -ge 1 ]
}

@test "NON-VACUITY: the box-drawing reader finds a light and a double line" {
  printf 'a \xe2\x94\x80 b\n' > "$BATS_TEST_TMPDIR/light.md"
  printf 'a \xe2\x95\x90 b\n' > "$BATS_TEST_TMPDIR/double.md"
  run box_lines "$BATS_TEST_TMPDIR/light.md"
  [ "$status" -eq 0 ]
  run box_lines "$BATS_TEST_TMPDIR/double.md"
  [ "$status" -eq 0 ]
}

@test "the pages link the pillars in the form that resolves, and each anchor exists" {
  local link n
  run grep -oE '\]\([^)]*pillar-[^)]*\)' "$EXPLAIN"
  [ "$status" -eq 0 ]
  while IFS= read -r link; do
    run grep -qxE '\]\(philosophy\.md#pillar-[1-6]\)' <<< "$link"
    [ "$status" -eq 0 ] || { echo "pillar link in the wrong form: $link"; return 1; }
    n="${link##*pillar-}"; n="${n%)}"
    contains "$(cat "$PHILOSOPHY")" "{#pillar-$n}"
  done < <(grep -oE '\]\([^)]*pillar-[^)]*\)' "$EXPLAIN")
  run grep -lE 'pillar-[0-9]' "$REFERENCE" "$HOWTO"
  [ "$status" -eq 1 ]
}

@test "no page restates a pillar's one-liner" {
  local line page
  run awk '/^## .*\{#pillar-[1-6]\}$/ { want = 1; next } want && /^\*.+/ { print; want = 0 }' "$PHILOSOPHY"
  [ "${#lines[@]}" -eq 6 ]
  for line in "${lines[@]}"; do
    # the one-liner without its italics and trailing full stop, which a paraphrase would also drop
    line="${line#\*}"; line="${line%\*}"; line="${line%.}"
    for page in "$EXPLAIN" "$REFERENCE" "$HOWTO"; do
      run grep -cF "$line" "$page"
      [ "$output" -eq 0 ] || { echo "$page restates: $line"; return 1; }
    done
  done
}
