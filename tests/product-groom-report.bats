#!/usr/bin/env bats
#
# build-groom-report.zsh (#3784, epic #3197): the backlog groomer's report, from
# the evidence the scripts gathered and the judge's verdicts. Every case runs in a
# throwaway product repo holding the invented Quillnote charter and grooming rules;
# the script makes no gh call, so nothing is stubbed.

bats_require_minimum_version 1.5.0

load assertions

setup() {
  unset GITHUB_ACTIONS GIT_DIR GIT_WORK_TREE GIT_COMMON_DIR GIT_INDEX_FILE
  export HOME="$BATS_TEST_TMPDIR/home"
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  SCRIPT="$REPO_ROOT/product/scripts/build-groom-report.zsh"
  R="$BATS_TEST_TMPDIR/quillnote"
  EV="$BATS_TEST_TMPDIR/evidence.json"
  V="$BATS_TEST_TMPDIR/verdicts"
  RULES="$R/docs/product/grooming-rules.md"
  OUT="$BATS_TEST_TMPDIR/grooming-report.md"
  mkdir -p "$HOME" "$R/docs/product" "$V"
  cp "$REPO_ROOT/tests/fixtures/product-charter/charter.md" "$R/docs/product/charter.md"
  cp "$REPO_ROOT/tests/fixtures/product-charter/principles.md" "$R/docs/principles.md"
  cp "$REPO_ROOT/tests/fixtures/product-charter/personas.md" "$R/docs/personas.md"
  cp "$REPO_ROOT/tests/fixtures/product-grooming-rules/grooming-rules.md" "$RULES"
  jq -n '{schema: "groom-evidence/v1", repo: "acme/quillnote", taken_at: "2026-12-20T09:30:00Z", issues: []}' > "$EV"
  cd "$R" || return 1
}

# issue <number> [<jq update>] — add one open issue to the evidence
issue() {
  jq --argjson n "$1" ".issues += [{number: \$n, title: \"Note export \(\$n)\", labels: [],
    created_at: \"2026-10-02T08:00:00Z\", updated_at: \"2026-10-02T08:00:00Z\", fingerprint: \"f\(\$n)\",
    parent: null, sub_issues: 0, proven: null, hints: []} | (${2:-.})]" "$EV" > "$EV.new"
  mv "$EV.new" "$EV"
}

# test_case <number> <parent> <state> — a test-case issue the gatherer proved follows its parent
test_case() {
  issue "$1" ".labels = [\"test-case\"] | .parent = {number: $2, state: \"$3\"}
    | .proven = {verdict: \"follows-parent\", evidence: [\"a test-case of #$2, which is $3\"]}"
}

# verdict <number> <id> [<jq update>] [<file>] — add one verdict, shaped as the judge returns it
verdict() {
  local f="$V/${4:-batch-1}.json"
  [ -e "$f" ] || echo '{"verdicts": []}' > "$f"
  jq --argjson n "$1" --arg v "$2" ".verdicts += [{number: \$n, verdict: \$v, evidence: [], rule: null,
    charter_entry: null, duplicate_of: null, missing: [], type: null, rests_on: [], estimate: null}
    | if \$v == \"keep\" or \$v == \"refine\" then .type = \"feature\" | .rests_on = [\"S-1\"]
        | .estimate = {grade: \"rough\", size: \"M\", touches: {repo: \"acme/quillnote\", plugins: []}, decisions: []}
      else .evidence = [\"the source of #\(\$n)\"] end
    | if \$v == \"refine\" then .missing = [\"Which formats\"] else . end | (${3:-.})]" "$f" > "$f.new"
  mv "$f.new" "$f"
}

build() { run --separate-stderr "$SCRIPT" --evidence "$EV" --verdicts "$V" --rules "$RULES" --out "$OUT" "$@"; }

# block — the report's groom-report/v1 object
block() { sed -n '/^```json$/,/^```$/p' "$OUT" | sed '1d;$d'; }

item() { block | jq -c --argjson n "$1" '.items[] | select(.number == $n)'; }

# part <heading> — the lines under that heading, up to the next one of its level or above
part() {
  awk -v h="$1" '$0 == h { on = 1; split(h, a, " "); d = length(a[1]); next }
    on && /^#+ / { split($0, b, " "); if (length(b[1]) <= d) exit }
    on { print }' "$OUT"
}

# flat — the text on one line, since the report wraps its own
flat() { tr -s '[:space:]' ' '; }

# refused <number> <reason> — the issue is a keep in the report, and its evidence opens with the reason
refused() {
  [ "$status" -eq 0 ]
  [ "$(item "$1" | jq -r '"\(.verdict) \(.tier) \(.rule) \(.charter_entry) \(.duplicate_of) \(.facts)"')" \
    = "keep none null null null null" ]
  contains "$(item "$1" | jq -r '.evidence[0]')" "was proposed and refused: "
  contains "$(item "$1" | jq -r '.evidence[0]')" "$2"
  contains "$(part '## 5. Keep' | flat)" "[#$1]"
}

# whole_backlog — one issue of every kind the report lists
whole_backlog() {
  issue 10 '.proven = {verdict: "close-done", evidence: ["pull request #90, merged, closes the issue"]}'
  issue 11 '.proven = {verdict: "close-duplicate", evidence: ["marked as a duplicate of #17"]}'
  issue 12
  issue 13
  issue 14
  issue 15
  issue 16
  issue 17
  issue 18 '.labels = ["type:idea"] | .proven = {verdict: "idea-idle", evidence: ["a type:idea untouched for 120 days"]}'
  test_case 19 17 open
  test_case 20 5 closed
  issue 21
  verdict 12 close-superseded
  verdict 13 close-not-worth-building '.rule = "GR-1"'
  verdict 14 close-not-worth-building '.rule = "GR-3"'
  verdict 15 close-no-longer-wanted '.charter_entry = "NG-2"'
  verdict 16 refine '' batch-2
  verdict 17 keep '' batch-2
  verdict 21 close-not-worth-building '.rule = "GR-1"' batch-2
}

@test "the five numbered sections, the ideas and the block come in the stated order (#3784)" {
  whole_backlog
  build
  [ "$status" -eq 0 ]
  [ -z "$stderr" ]
  [ "$(sed -n 1p "$OUT")" = "# Backlog grooming, 2026-12-20" ]
  [ "$(grep -E '^(## |<details>)' "$OUT" | paste -sd'|' -)" \
    = "## 1. Proven closes|## 2. Closes by rule|## 3. No longer wanted|## 4. Refine|## 5. Keep|## Ideas to analyse or drop|<details>" ]
  [ "$(tail -n 1 "$OUT")" = "</details>" ]
  [ "$(block | jq -r '.schema')" = "groom-report/v1" ]
}

@test "each issue is listed in the section of its verdict (#3784)" {
  whole_backlog
  build
  [ "$status" -eq 0 ]
  contains "$(part '### Proven by a script' | flat)" \
    "- [#10](https://github.com/acme/quillnote/issues/10) **done** Note export 10 — pull request #90, merged, closes"
  contains "$(part '### Proven by a script' | flat)" "[#11](https://github.com/acme/quillnote/issues/11) **duplicate** "
  lacks "$(part '### Proven by a script' | flat)" "[#12]"
  contains "$(part '### Established by the judge' | flat)" "**superseded** Note export 12 — the source of #12"
  lacks "$(part '### Established by the judge' | flat)" "[#10]"
  contains "$(part '## 3. No longer wanted' | flat)" "**contradicts NG-2** Note export 15"
  contains "$(part '## 4. Refine' | flat)" "Note export 16 — Missing: Which formats"
  contains "$(part '## 5. Keep' | flat)" "[#17]"
  contains "$(part '## Ideas to analyse or drop' | flat)" "[#18]"
}

@test "closes by rule are grouped by rule id, each group with its rule's text (#3784)" {
  whole_backlog
  build
  [ "$(part '## 2. Closes by rule' | grep '^### ' | paste -sd'|' -)" = "### GR-1|### GR-3" ]
  contains "$(part '### GR-1' | flat)" "2 caught by the rule: A change of wording in the settings screen"
  contains "$(part '### GR-1' | flat)" "[#13]"
  contains "$(part '### GR-1' | flat)" "[#21]"
  lacks "$(part '### GR-1' | flat)" "[#14]"
  contains "$(part '### GR-3' | flat)" "[#14]"
}

@test "the counts match the items (#3784)" {
  whole_backlog
  build
  [ "$(block | jq -c '.counts')" = '{"open":12,"listed":11,"follows_parent":{"17":1},"proven_closes":4,"proven_by_script":3,"closes_by_rule":3,"no_longer_wanted":1,"refine":1,"keep":1,"ideas":1}' ]
  block | jq -e '.counts as $c | .items | length == $c.listed and ([.[] | select(.tier == "batch")] | length) == $c.proven_closes'
  block | jq -e '.counts as $c | .items | ([.[] | select(.tier == "rule")] | length) == $c.closes_by_rule and ([.[] | select(.tier == "single")] | length) == $c.no_longer_wanted'
  block | jq -e '.counts as $c | .items | ([.[] | select(.verdict == "refine")] | length) == $c.refine and ([.[] | select(.verdict == "keep")] | length) == $c.keep'
  block | jq -e '.counts as $c | .open == null and $c.open == $c.listed + ([$c.follows_parent[]] | add)'
}

@test "the block names the repo, the time and the charter, and every item carries every key (#3784)" {
  whole_backlog
  build
  [ "$(block | jq -r '"\(.repo) \(.taken_at) \(.charter_version)"')" \
    = "acme/quillnote 2026-12-20T09:30:00Z d1a0041accf84bff49edeba5d8617db59f46c562b423e25b66aa77e2c63237e1" ]
  [ "$(block | jq -c '[.items[] | keys_unsorted] | unique')" \
    = '[["number","fingerprint","verdict","tier","evidence","rule","charter_entry","duplicate_of","facts"]]' ]
  [ "$(block | jq -c '[.items[].number]')" = "[10,11,12,13,14,15,16,17,18,20,21]" ]
  [ "$(item 11 | jq -c '[.fingerprint, .verdict, .tier, .duplicate_of]')" = '["f11","close-duplicate","batch",17]' ]
  [ "$(item 13 | jq -c '[.verdict, .tier, .rule]')" = '["close-not-worth-building","rule","GR-1"]' ]
  [ "$(item 15 | jq -c '[.verdict, .tier, .charter_entry]')" = '["close-no-longer-wanted","single","NG-2"]' ]
  [ "$(item 18 | jq -c '[.verdict, .tier, .facts]')" = '["idea-idle","none",null]' ]
}

@test "a kept and a refined issue carry facts groom-facts.zsh accepts, a close none (#3784)" {
  whole_backlog
  build
  local n
  for n in 16 17; do
    item "$n" | jq '.facts' > "$BATS_TEST_TMPDIR/facts.json"
    run "$REPO_ROOT/product/scripts/groom-facts.zsh" validate --file "$BATS_TEST_TMPDIR/facts.json"
    [ "$status" -eq 0 ]
  done
  [ "$(item 16 | jq -c '.facts | [.verdict, .type, .missing, .judged.at, .judged.by]')" \
    = '["refine","feature",["Which formats"],"2026-12-20T09:30:00Z","backlog-judge"]' ]
  [ "$(item 16 | jq -r '.facts.judged.charter_version')" = "$(block | jq -r '.charter_version')" ]
  [ "$(item 10 | jq -c '.facts')" = "null" ]
  [ "$(item 12 | jq -c '.facts')" = "null" ]
}

@test "an empty backlog still gives every section, each empty (#3784)" {
  build
  [ "$status" -eq 0 ]
  [ "$(grep -c '^None\.$' "$OUT")" -eq 6 ]
  [ "$(block | jq -c '[.items, .counts.open, .counts.follows_parent]')" = '[[],0,{}]' ]
}

# --- test cases ---------------------------------------------------------------

@test "a test case whose parent is in the evidence is counted under it and not listed (#3784)" {
  issue 30
  test_case 31 30 open
  test_case 32 30 open
  test_case 33 32 open
  verdict 30 close-no-longer-wanted '.charter_entry = "NG-2"'
  build
  [ "$status" -eq 0 ]
  [ "$(block | jq -c '[.items[].number]')" = "[30]" ]
  [ "$(block | jq -c '.counts.follows_parent')" = '{"30":3}' ]
  contains "$(flat < "$OUT")" "(with 3 test cases)"
  lacks "$(cat "$OUT")" "[#31]"
  lacks "$(cat "$OUT")" "[#33]"
}

@test "a test case whose parent is closed is a script-proven close-superseded of its own (#3784)" {
  test_case 41 5 closed
  build
  [ "$status" -eq 0 ]
  [ -z "$stderr" ]
  [ "$(item 41 | jq -c '[.verdict, .tier, .evidence]')" \
    = '["close-superseded","batch",["a test-case of #5, which is closed"]]' ]
  contains "$(part '### Proven by a script' | flat)" "**superseded** Note export 41 — a test-case of #5, which is closed"
  [ "$(block | jq -c '[.counts.proven_by_script, .counts.follows_parent]')" = '[1,{}]' ]
}

@test "a test case whose open parent is not in the evidence takes the judge's verdict, or exits 4 without one (#3784)" {
  test_case 42 6 open
  build
  [ "$status" -eq 4 ]
  contains "$stderr" "no verdict for #42"
  [ ! -e "$OUT" ]
  verdict 42 keep '.type = null | .rests_on = []'
  build
  [ "$status" -eq 0 ]
  [ "$(item 42 | jq -r '.verdict')" = "keep" ]
}

@test "test cases that name each other as parent have no verdict (#3784)" {
  test_case 43 44 open
  test_case 44 43 open
  build
  [ "$status" -eq 4 ]
  contains "$stderr" "no verdict for #43"
  contains "$stderr" "no verdict for #44"
}

# --- the guards ---------------------------------------------------------------

@test "guard: a rule never closes an issue with the epic label (#3784)" {
  issue 50 '.labels = ["Epic"]'
  verdict 50 close-not-worth-building '.rule = "GR-1"'
  build
  refused 50 "a rule never closes an epic, and it carries the label Epic"
  [ "$(item 50 | jq -r '.evidence[1]')" = "the source of #50" ]
}

@test "guard: a rule never closes an issue with sub-issues (#3784)" {
  issue 50 '.sub_issues = 2'
  verdict 50 close-not-worth-building '.rule = "GR-1"'
  build
  refused 50 "a rule never closes an epic, and it has 2 sub-issues"
}

@test "guard: a rule never closes an issue labelled bug or type:bug (#3784)" {
  issue 50 '.labels = ["bug"]'
  issue 51 '.labels = ["type:bug"]'
  issue 52 '.labels = ["debugging"]'
  verdict 50 close-not-worth-building '.rule = "GR-1"'
  verdict 51 close-not-worth-building '.rule = "GR-1"'
  verdict 52 close-not-worth-building '.rule = "GR-1"'
  build
  refused 50 "a rule never closes a defect, and it carries the label bug"
  refused 51 "a rule never closes a defect, and it carries the label type:bug"
  [ "$(item 52 | jq -r '.tier')" = "rule" ]
}

@test "guard: a rule never closes an issue with a security label (#3784)" {
  issue 50 '.labels = ["security"]'
  issue 51 '.labels = ["area: Security"]'
  issue 52 '.labels = ["insecurity"]'
  verdict 50 close-not-worth-building '.rule = "GR-1"'
  verdict 51 close-not-worth-building '.rule = "GR-1"'
  verdict 52 close-not-worth-building '.rule = "GR-1"'
  build
  refused 50 "a rule never closes an issue that touches security, and it carries the label security"
  refused 51 "carries the label area: Security"
  [ "$(item 52 | jq -r '.tier')" = "rule" ]
}

@test "guard: those labels stop only a close by rule (#3784)" {
  issue 50 '.labels = ["epic", "bug", "security"] | .sub_issues = 1'
  verdict 50 close-superseded
  build
  [ "$status" -eq 0 ]
  [ "$(item 50 | jq -r '.verdict')" = "close-superseded" ]
}

@test "guard: a close naming a rule that is retired, unknown or absent is refused (#3784)" {
  issue 50
  issue 51
  issue 52
  issue 53
  verdict 50 close-not-worth-building '.rule = "GR-2"'
  verdict 51 close-not-worth-building '.rule = "GR-9"'
  verdict 52 close-not-worth-building
  verdict 53 close-done '.rule = "GR-9"'
  build
  refused 50 "GR-2 is not an active grooming rule"
  refused 51 "GR-9 is not an active grooming rule"
  refused 52 "it names no grooming rule"
  refused 53 "GR-9 is not an active grooming rule"
}

@test "guard: with --rules none no rule closes anything (#3784)" {
  issue 50
  verdict 50 close-not-worth-building '.rule = "GR-1"'
  build --rules none
  refused 50 "GR-1 is not an active grooming rule"
}

@test "guard: a close-no-longer-wanted needs a charter entry the charter holds as active (#3784)" {
  issue 50
  issue 51
  issue 52
  issue 53
  issue 54
  verdict 50 close-no-longer-wanted
  verdict 51 close-no-longer-wanted '.charter_entry = "NG-9"'
  verdict 52 close-no-longer-wanted '.charter_entry = "NG-1"'
  verdict 53 close-no-longer-wanted '.charter_entry = "V-2"'
  verdict 54 close-no-longer-wanted '.charter_entry = "S-1"'
  build
  refused 50 "it names no charter entry"
  refused 51 "NG-9 is not an active charter entry"
  refused 52 "NG-1 is not an active charter entry"
  [ "$(item 53 | jq -r '.tier')" = "single" ]
  [ "$(item 54 | jq -r '.tier')" = "single" ]
}

@test "an Enabler's close-no-longer-wanted with a null charter_entry stays a close (#3784)" {
  issue 50
  verdict 50 close-no-longer-wanted '.type = "enabler" | .evidence = ["ARCHITECTURE.md, Messaging"]'
  build
  [ "$status" -eq 0 ]
  [ "$(item 50 | jq -c '[.verdict, .tier, .charter_entry]')" = '["close-no-longer-wanted","single",null]' ]
  contains "$(part '## 3. No longer wanted' | flat)" "Note export 50 — ARCHITECTURE.md, Messaging"
}

@test "guard: a close-duplicate of itself, of a closed issue or of none is refused (#3784)" {
  issue 50
  issue 51
  issue 52
  issue 53 '.proven = {verdict: "close-duplicate", evidence: ["marked as a duplicate of #6"]}'
  verdict 50 close-duplicate '.duplicate_of = 50'
  verdict 51 close-duplicate '.duplicate_of = 6'
  verdict 52 close-duplicate
  build
  refused 50 "it names the issue itself as the one that carries on"
  refused 51 "#6 is not an open issue in the evidence"
  refused 52 "it names no issue that carries on"
  refused 53 "#6 is not an open issue in the evidence"
}

@test "guard: --open lets a duplicate of an open issue the sweep left out close (#3821)" {
  local open="$BATS_TEST_TMPDIR/evidence-all.json"
  issue 50
  issue 53 '.proven = {verdict: "close-duplicate", evidence: ["marked as a duplicate of #90"]}'
  verdict 50 close-duplicate '.duplicate_of = 90'
  jq '.issues += [{number: 90, title: "Note export 90", labels: [], created_at: "2026-10-02T08:00:00Z",
    updated_at: "2026-10-02T08:00:00Z", fingerprint: "f90", parent: null, sub_issues: 0, proven: null,
    hints: [{kind: "groom-facts", block: null}]}]' "$EV" > "$open"
  build
  refused 50 "#90 is not an open issue in the evidence"
  refused 53 "#90 is not an open issue in the evidence"
  build --open "$open"
  [ "$status" -eq 0 ]
  [ "$(item 50 | jq -c '[.verdict, .tier, .duplicate_of]')" = '["close-duplicate","batch",90]' ]
  [ "$(item 53 | jq -c '[.verdict, .tier, .duplicate_of]')" = '["close-duplicate","batch",90]' ]
  # the open issues decide no sweep: #90 is neither listed nor counted
  [ -z "$(item 90)" ]
  [ "$(block | jq -c '[.counts.open, .counts.listed]')" = '[2,2]' ]
}

@test "--open that cannot be read, is not evidence, or is another repo's exits 3 (#3821)" {
  local open="$BATS_TEST_TMPDIR/evidence-all.json"
  issue 50
  verdict 50 keep
  build --open "$BATS_TEST_TMPDIR/none.json"
  [ "$status" -eq 3 ]
  contains "$stderr" "cannot read the open issues"
  echo '{"schema": "groom-evidence/v0"}' > "$open"
  build --open "$open"
  [ "$status" -eq 3 ]
  contains "$stderr" "not a groom-evidence/v1 document: $open"
  jq '.repo = "acme/other"' "$EV" > "$open"
  build --open "$open"
  [ "$status" -eq 3 ]
  contains "$stderr" "the open issues are not those of the evidence's repo"
  [ ! -e "$OUT" ]
}

@test "guard: a close-duplicate is refused when the one that carries on would close too (#3784)" {
  issue 50
  issue 51
  issue 52
  issue 53
  issue 54
  issue 55
  test_case 56 55 open
  verdict 50 close-duplicate '.duplicate_of = 51'
  verdict 51 close-duplicate '.duplicate_of = 50'
  verdict 52 close-duplicate '.duplicate_of = 53'
  verdict 53 keep
  verdict 54 close-duplicate '.duplicate_of = 56'
  verdict 55 close-superseded
  build
  refused 54 "#56, the one that carries on, is proposed for closing too"
  refused 50 "#51, the one that carries on, is proposed for closing too"
  refused 51 "#50, the one that carries on, is proposed for closing too"
  [ "$(item 52 | jq -c '[.verdict, .tier, .duplicate_of]')" = '["close-duplicate","batch",53]' ]
}

@test "guard: a close that cites no evidence is refused (#3784)" {
  issue 50
  issue 51
  verdict 50 close-done '.evidence = []'
  verdict 51 close-superseded '.evidence = [" "]'
  build
  refused 50 "it cites no evidence"
  refused 51 "it cites no evidence"
}

# --- the verdicts read ----------------------------------------------------------

@test "a verdict for a number not in the evidence is dropped and named on stderr (#3784)" {
  issue 60
  verdict 60 keep
  verdict 99 close-done
  build
  [ "$status" -eq 0 ]
  contains "$stderr" "dropped a verdict for #99, which is not in the evidence"
  [ "$(block | jq -c '[.items[].number]')" = "[60]" ]
}

@test "the judge's verdict for an issue a script proved is dropped and named on stderr (#3784)" {
  issue 61 '.proven = {verdict: "close-done", evidence: ["pull request #90, merged"]}'
  test_case 62 61 open
  verdict 61 keep
  verdict 62 keep
  build
  [ "$status" -eq 0 ]
  contains "$stderr" "dropped the judge's verdict for #61, which a script already proved"
  contains "$stderr" "dropped the judge's verdict for #62, which a script already proved"
  [ "$(item 61 | jq -r '.verdict')" = "close-done" ]
}

@test "an issue left with no verdict exits 4, names each, and writes no report (#3784)" {
  issue 60
  issue 61
  issue 62
  verdict 60 keep
  build
  [ "$status" -eq 4 ]
  contains "$stderr" "no verdict for #61"
  contains "$stderr" "no verdict for #62"
  lacks "$stderr" "#60"
  [ ! -e "$OUT" ]
}

@test "two verdicts for one number exit 3, across two answers too (#3784)" {
  issue 60
  verdict 60 keep
  verdict 60 keep '' batch-2
  build
  [ "$status" -eq 3 ]
  contains "$stderr" "more than one verdict for #60"
  [ ! -e "$OUT" ]
}

@test "a keep whose facts groom-facts.zsh refuses exits 3 and names the issue (#3784)" {
  issue 60
  verdict 60 keep '.estimate = null'
  build
  [ "$status" -eq 3 ]
  contains "$stderr" "the judge's verdict for #60 does not hold: groom: bad-value: .estimate must be an object"
  [ ! -e "$OUT" ]
}

@test "an input it cannot read exits 3 and leaves an earlier report as it was (#3784)" {
  issue 60
  verdict 60 keep
  echo earlier > "$OUT"
  build --evidence "$BATS_TEST_TMPDIR/none.json"
  [ "$status" -eq 3 ]
  contains "$stderr" "cannot read the evidence"
  build --verdicts "$BATS_TEST_TMPDIR/none"
  [ "$status" -eq 3 ]
  contains "$stderr" "cannot read the verdicts directory"
  build --rules "$BATS_TEST_TMPDIR/none.md"
  [ "$status" -eq 3 ]
  contains "$stderr" "cannot read the rules"
  local bad
  for bad in '.schema = "groom-evidence/v2"' '., .' '.repo = "acme /quillnote"' \
    '.taken_at = "2026-12-20T09:30:00+01:00"' '.issues[0].number = "60"' '.issues[0].title = 60' \
    '.issues[0].fingerprint = null' '.issues[0].labels = [1]' '.issues[0] |= del(.sub_issues)' \
    '.issues[0].parent = {number: "5", state: "open"}' '.issues[0].proven = {verdict: "close-maybe", evidence: []}' \
    '.issues += .issues'; do
    jq "$bad" "$EV" > "$BATS_TEST_TMPDIR/old.json"
    build --evidence "$BATS_TEST_TMPDIR/old.json"
    [ "$status" -eq 3 ]
    contains "$stderr" "not a groom-evidence/v1 document"
  done
  [ "$(cat "$OUT")" = "earlier" ]
}

@test "a judge answer that is not one exits 3 and names its file (#3784)" {
  issue 60
  local answer
  for answer in 'not json' '{}' '{"verdicts": [{"number": 60, "verdict": "close-everything", "evidence": []}]}' \
    '{"verdicts": [{"number": 60, "verdict": "keep"}]}' '{"verdicts": []} {"verdicts": []}' \
    '{"verdicts": [{"number": "60", "verdict": "keep", "evidence": []}]}' \
    '{"verdicts": [{"number": 60, "verdict": "keep", "evidence": [1]}]}' \
    '{"verdicts": [{"number": 60, "verdict": "keep", "evidence": [], "rule": 1}]}' \
    '{"verdicts": [{"number": 60, "verdict": "keep", "evidence": [], "charter_entry": 1}]}' \
    '{"verdicts": [{"number": 60, "verdict": "keep", "evidence": [], "duplicate_of": "17"}]}'; do
    printf '%s\n' "$answer" > "$V/batch-7.json"
    build
    [ "$status" -eq 3 ]
    contains "$stderr" "not a backlog-judge answer: $V/batch-7.json"
  done
}

@test "a rules file or a charter that breaks its contract exits 3, and so does no charter (#3784)" {
  issue 60
  verdict 60 keep
  sed 's/settings screen/start screen/' "$RULES" > "$BATS_TEST_TMPDIR/rules.md"
  build --rules "$BATS_TEST_TMPDIR/rules.md"
  [ "$status" -eq 3 ]
  contains "$stderr" "not a grooming-rules/v1 file"
  sed -i.bak 's/"charter\/v1"/"charter\/v2"/' "$R/docs/product/charter.md"
  build
  [ "$status" -eq 3 ]
  contains "$stderr" "not a charter/v1 file"
  rm "$R/docs/product/charter.md"
  build
  [ "$status" -eq 3 ]
  contains "$stderr" "no product charter to report against"
  [ ! -e "$OUT" ]
}

@test "a usage error exits 2, -h and --help exit 0 (#3784)" {
  local args
  for args in '' '--evidence e --verdicts v --rules none' '--evidence e --verdicts v --out o' \
    '--evidence e --rules none --out o' '--verdicts v --rules none --out o' '--bogus' '--evidence' \
    '--evidence e --verdicts v --rules none --out /no/such/dir/o' '--evidence e --open --verdicts v'; do
    # shellcheck disable=SC2086
    run --separate-stderr "$SCRIPT" $args
    [ "$status" -eq 2 ]
    contains "$stderr" "usage: build-groom-report.zsh --evidence"
  done
  for args in -h --help; do
    run --separate-stderr "$SCRIPT" "$args"
    [ "$status" -eq 0 ]
    contains "$output" "usage: build-groom-report.zsh --evidence"
  done
}

# --- the document ---------------------------------------------------------------

# hostile_backlog — titles and evidence written to break the Markdown around them
hostile_backlog() {
  whole_backlog
  local n=70 title
  while IFS= read -r title; do
    issue "$n" ".title = $(jq -n --arg t "$title" '$t')"
    verdict "$n" keep ".evidence = [$(jq -n --arg t "$title" '$t')]"
    n=$((n + 1))
  done <<'TITLES'
<details><script>alert(1)</script> & &lt;b&gt; *bold* _under_ `code` [a](b) (c)[d]
See https://example.invalid/a_b and www.example.invalid or mail ops@example.invalid | ~~gone~~ $x$ 5 < 6
  tabs	and   spaces   and a back\slash at the end \
aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa b
word # word - word + word 1. word 2) word === word --- word # word - word + word 1. word 2) word === word --- word # word - word + word 1. word 2) word === word --- word
📓📓📓📓📓📓 📓📓📓📓📓📓 📓📓📓📓📓📓 📓📓📓📓📓📓 📓📓📓📓📓📓 📓📓📓📓📓📓 📓📓📓📓📓📓 📓📓📓📓📓📓 📓📓📓📓📓📓
TITLES
}

@test "the written report passes this repo's markdownlint, whatever a title holds (#3784)" {
  command -v markdownlint >/dev/null 2>&1 || skip "markdownlint not installed"
  hostile_backlog
  build
  [ "$status" -eq 0 ]
  run markdownlint --config "$REPO_ROOT/.markdownlint.jsonc" "$OUT"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "a title is shown as text and never as Markdown, and no prose line is over 120 columns (#3784)" {
  hostile_backlog
  build
  contains "$(flat < "$OUT")" '\<details\>\<script\>alert(1)\</script\> \& \&lt;b\&gt; \*bold\* \_under\_ \`code\` \[a\](b)'
  contains "$(flat < "$OUT")" 'https\://example.invalid/a\_b and www\.example.invalid'
  contains "$(flat < "$OUT")" 'ops\@example.invalid'
  [ "$(grep -cE '^ +([#+=-]|[0-9]+[.)] )' "$OUT")" -eq 0 ]
  [ -n "$(grep -E '^  \\' "$OUT")" ]
  [ "$(sed '/^```json$/,/^```$/d' "$OUT" | jq -Rn '[inputs | select(([explode[] | if . > 65535 then 2 else 1 end] | add // 0) > 120 and test("\\S\\s"))] | length')" -eq 0 ]
  [ "$(grep -B1 -x '<details>' "$OUT" | head -1)" = '<!-- markdownlint-disable-next-line MD033 -->' ]
  [ "$(grep -B1 '^<summary>' "$OUT" | head -1)" = '<!-- markdownlint-disable-next-line MD033 -->' ]
  [ "$(item 70 | jq -r '.evidence[0]')" = '<details><script>alert(1)</script> & &lt;b&gt; *bold* _under_ `code` [a](b) (c)[d]' ]
}

@test "the written report renders with render-document.zsh, without its block (#3784)" {
  hostile_backlog
  OUT="$R/grooming-report.md"
  build
  [ "$status" -eq 0 ]
  run --separate-stderr "$REPO_ROOT/product/scripts/render-document.zsh" "$OUT"
  [ "$status" -eq 0 ]
  local text
  text="$(pdftotext -enc UTF-8 "$R/dist/product/grooming-report.pdf" - | tr -s '[:space:]' ' ')"
  contains "$text" "Backlog grooming, 2026-12-20"
  contains "$text" "Proven closes"
  contains "$text" "<details><script>alert(1)</script>"
  lacks "$text" "groom-report/v1"
  [ -s "$R/dist/product/grooming-report.epub" ]
}

# --- the contract ---------------------------------------------------------------

section() {
  sed -n '/^## Grooming report contract (`groom-report\/v1`)$/,/^## Agent model selection/p' "$REPO_ROOT/ARCHITECTURE.md" \
    | flat
}

@test "the contract: a test case follows an open parent, and with a closed one is a proven close of its own (#3784)" {
  [ "$(grep -c '^## Grooming report contract (`groom-report/v1`)$' "$REPO_ROOT/ARCHITECTURE.md")" -eq 1 ]
  local s
  s="$(section)"
  contains "$s" "A \`follows-parent\` issue whose parent is open takes the parent's verdict and tier and is counted under the parent, not listed."
  contains "$s" "One whose parent is closed has no parent in the evidence to follow: it is a proven close of its own, listed under Proven closes with the script-proven items, verdict \`close-superseded\`, tier \`batch\`, and the gatherer's evidence naming the parent and its state."
  contains "$s" "Such a test case is given to the judge although its \`proven\` is not \`null\`: it takes the judge's verdict when there is one, and is otherwise left without a verdict."
}

@test "the contract: the report closes nothing, and its sections, tiers and counts (#3784)" {
  local s
  s="$(section)"
  contains "$s" '**The report proposes and closes nothing**: the script reads files only and makes no `gh` call.'
  contains "$s" '1. **Proven closes**, approved as one batch. What a script proved and what the judge established are listed apart. 2. **Closes by rule**, grouped by rule id, approved rule by rule. 3. **No longer wanted**, decided one at a time. 4. **Refine**, each issue with what it is missing. 5. **Keep**.'
  contains "$s" 'whatever Markdown or HTML they hold is escaped.'
  contains "$s" '`open` is `listed` plus every count in `follows_parent`.'
  contains "$s" '**`tier`** is `batch` for `close-done`, `close-superseded` and `close-duplicate`, `rule` for `close-not-worth-building`, `single` for `close-no-longer-wanted`, and `none` for everything else.'
  contains "$s" 'whose `type` is the judge'"'"'s proposal: unless the maintainer approves the types, `type` is recorded as `null` and `rests_on` as `[]`; `null` on every other item, so also on a refused close, which has no estimate and is judged again on the next run'
}

@test "the contract: every guard, and the Enabler's exemption (#3784)" {
  local s
  s="$(section)"
  contains "$s" '**Each guard turns a proposed close into `keep`, tier `none`, with the reason in `evidence`.** They hold whoever proposed the close, a script or the judge:'
  contains "$s" 'on an issue with the `epic` label, with sub-issues (`sub_issues` above 0), with the `bug` or `type:bug` label, or with a security label, which is any label that has `security` as a word of its own; letter case does not matter;'
  contains "$s" 'that names no rule, and any close that names a rule which is not an active rule of the rules file;'
  contains "$s" 'with no `charter_entry`, or one that is not an active value, scope entry or non-goal of the charter. **An Enabler is exempt**: its `type` is `enabler`, its `charter_entry` is `null`'
  contains "$s" 'whose `duplicate_of` is missing, is the issue itself, is not an open issue in the evidence or in `--open`, or is itself proposed for closing;'
  contains "$s" '**`--evidence` is what the report sweeps; `--open`, when given, is every open issue of the same repository, as a second `groom-evidence/v1` document read by the duplicate guard alone (#3821).** A duplicate of an open issue the sweep left out then still closes; without `--open` the open issues are those of the evidence.'
  contains "$s" 'a close that cites no evidence.'
}

@test "the contract: the drops and the exit codes (#3784)" {
  local s
  s="$(section)"
  contains "$s" "**A verdict for a number that is not in the evidence is dropped**, with one stderr line naming it, and so is the judge's verdict on an issue a script settled: a proven close or \`idea-idle\`, or a test case that follows a parent in the evidence or has a closed parent."
  contains "$s" 'It exits 0 when the report is written, 2 on a usage error, 3 on an input it cannot read, and 4 when an issue is left with no verdict, naming each on stderr.'
  contains "$s" 'Two verdicts for one number are an unreadable input, and so is a `keep` or `refine` whose facts `groom-facts.zsh validate` refuses. On 2, 3 and 4 it writes no report.'
}

@test "the contract's example block is one the script could have written (#3784)" {
  local example
  example="$(sed -n '/^## Grooming report contract/,/^## Agent model selection/p' "$REPO_ROOT/ARCHITECTURE.md" \
    | sed -n '/^```json$/,/^```$/p' | sed '1d;$d')"
  whole_backlog
  build
  [ "$(jq -c '[keys, (.counts | keys), (.items[0] | keys)]' <<< "$example")" \
    = "$(block | jq -c '[keys, (.counts | keys), (.items[0] | keys)]')" ]
  jq -e '.counts as $c | $c.open == $c.listed + ([$c.follows_parent[]] | add) and (.items | length) == $c.listed' <<< "$example"
}
