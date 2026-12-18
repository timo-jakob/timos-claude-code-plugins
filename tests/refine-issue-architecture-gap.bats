#!/usr/bin/env bats
#
# Architect gap routing and the Enabler grounding check (#3602, task 5 of epic
# #3199).
#
# file-architecture-gap.zsh files a gap as one `architecture-gap` issue and
# makes the story wait on it through a native blockedBy edge; a re-run of the
# same question reuses the open gap issue. Pinned by what reached GitHub: the
# stub gh keeps the filed issues in a store the next `issue list` reads, and
# the stub edge writer logs every edge it is asked for.
#
# enabler-grounding.zsh calls an Enabler grounded when its body names an active
# TA-<n> clause or a TC-<yyyy>-<mm>-<n> change of the target architecture, read
# through the real reference-doc lookup in a scratch repo; an ungrounded one
# prints the ground-or-drop gap the filer takes. The rest pins the prose the
# technical stage and the gate follow, since an agent cannot run under bats.

bats_require_minimum_version 1.5.0

load assertions

setup() {
  unset GIT_DIR GIT_WORK_TREE GIT_COMMON_DIR GIT_INDEX_FILE GITHUB_ACTIONS
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  F="$REPO_ROOT/development/skills/refine-issue/scripts/file-architecture-gap.zsh"
  G="$REPO_ROOT/development/skills/refine-issue/scripts/enabler-grounding.zsh"
  STAGE="$REPO_ROOT/development/skills/refine-issue/reference/technical-stage.md"
  SKILL="$REPO_ROOT/development/skills/refine-issue/SKILL.md"
  GATE="$REPO_ROOT/development/agents/story-readiness.md"
  ARCH="$REPO_ROOT/ARCHITECTURE.md"

  export STUB="$BATS_TEST_TMPDIR/stub"
  mkdir -p "$STUB"
  printf '[]\n' > "$STUB/issues.json"
  : > "$STUB/log"

  # The stub gh: `issue list` prints the open-issue store, `issue create` adds
  # to it and prints the new issue's URL, `label create` only logs.
  export GH_BIN="$STUB/gh"
  cat > "$GH_BIN" <<'EOF'
#!/usr/bin/env bash
store="$STUB/issues.json"
if [ "$1" = issue ] && [ "$2" = list ]; then
  printf 'list %s\n' "$*" >> "$STUB/log"
  [ -n "${FAIL_LIST:-}" ] && { echo "gh: HTTP 502" >&2; exit 1; }
  cat "$store"; exit 0
fi
if [ "$1" = label ] && [ "$2" = create ]; then
  printf 'label %s\n' "$3" >> "$STUB/log"
  while [ $# -gt 0 ]; do [ "$1" = --repo ] && printf 'repo label %s\n' "$2" >> "$STUB/log"; shift; done
  exit 0
fi
if [ "$1" = issue ] && [ "$2" = create ]; then
  [ -n "${FAIL_CREATE:-}" ] && { echo "gh: HTTP 422 Validation Failed" >&2; exit 1; }
  title="" label="" bodyf=""
  shift 2
  while [ $# -gt 0 ]; do
    case "$1" in
      --title) title="$2"; shift 2 ;; --label) label="$2"; shift 2 ;;
      --body-file) bodyf="$2"; shift 2 ;;
      --repo) printf 'repo create %s\n' "$2" >> "$STUB/log"; shift 2 ;; *) shift ;;
    esac
  done
  n=$(( 500 + $(jq 'length' "$store") ))
  jq --argjson n "$n" --arg t "$title" --arg l "$label" --rawfile b "$bodyf" \
    '. + [{number: $n, title: $t, label: $l, body: $b}]' "$store" > "$store.new" && mv "$store.new" "$store"
  printf 'create #%s label=%s\n' "$n" "$label" >> "$STUB/log"
  echo "https://github.com/acme/widgets/issues/$n"; exit 0
fi
echo "unexpected gh call: $*" >&2; exit 99
EOF
  chmod +x "$GH_BIN"

  # The stub edge writer: logs the edge it is asked for, exits $EDGE_RC.
  export ADD_EDGES_BIN="$STUB/edges.zsh"
  cat > "$ADD_EDGES_BIN" <<'EOF'
local issue="" refs="" prev=""
for a in "$@"; do
  [[ "$prev" == --issue ]] && issue="$a"
  [[ "$prev" == --refs ]] && refs="$a"
  [[ "$prev" == --repo ]] && print -r -- "repo edge $a" >> "$STUB/log"
  prev="$a"
done
print -r -- "edge $issue <- $(< $refs)" >> "$STUB/log"
local rc="${EDGE_RC:-0}"
if (( rc == 5 )); then
  print -r -- '{"issue":'"$issue"',"edges":[{"ref":"#1","status":"failed","detail":"adding failed: HTTP 403"}]}'
elif (( rc == 4 )); then
  print -r -- '{"issue":'"$issue"',"edges":[{"ref":"#1","status":"refused","detail":"would close a cycle"}]}'
elif (( rc == 3 )); then
  print -u2 -r -- "add-blocked-by-edges.zsh: reading the existing blockers failed"
else
  print -r -- '{"issue":'"$issue"',"edges":[{"ref":"#1","status":"added","detail":null}]}'
fi
exit $rc
EOF

  GAP="$BATS_TEST_TMPDIR/gap.json"
  gap_file "$GAP" 'Does a POST /bookings retried with the same booking_ref create a second booking?'
}

# gap_file <path> <question> — one refiner gap question with its proposed_doc_change.
gap_file() {
  jq -n --arg q "$2" '{question: $q, kind: "gap",
    recommended_answer: "No: the retry returns the first booking.",
    rationale: "No document says what a retried booking does.",
    proposed_doc_change: {target: "docs/architecture/target-architecture.md", section: "Booking intake",
      wording: "A retried POST /bookings with the same booking_ref creates no second booking."}}' > "$1"
}

file_gap() { run --separate-stderr zsh "$F" --repo acme/widgets --story 42 --gap "$GAP" "$@"; }

# --- file-architecture-gap.zsh --------------------------------------------------------

@test "one gap files exactly one architecture-gap issue and adds one blocked-by edge from the story" {
  file_gap
  [ "$status" -eq 0 ]
  [ "$output" = '{"gap_issue":500,"reused":false}' ]
  [ "$(grep -c '^create ' "$STUB/log")" -eq 1 ]
  grep -qx 'create #500 label=architecture-gap' "$STUB/log"
  grep -qx 'label architecture-gap' "$STUB/log"
  [ "$(grep -c '^edge ' "$STUB/log")" -eq 1 ]
  grep -qx 'edge 42 <- \["#500"\]' "$STUB/log"
  grep -qx 'repo label acme/widgets' "$STUB/log"
  grep -qx 'repo create acme/widgets' "$STUB/log"
  grep -qx 'repo edge acme/widgets' "$STUB/log"
}

@test "with no ADD_EDGES_BIN the edge goes to add-blocked-by-edges.zsh beside the script" {
  unset ADD_EDGES_BIN
  file_gap
  [ "$status" -eq 5 ]
  contains "$(jq -r '.edge_error' <<< "$output")" 'add-blocked-by-edges.zsh: reading the existing blockers of #42 failed'
  lacks "$stderr" "can't open input file"
}

@test "the gap issue carries the question, the proposed document change and the reuse marker" {
  file_gap
  [ "$status" -eq 0 ]
  local body; body="$(jq -r '.[0].body' "$STUB/issues.json")"
  contains "$body" 'Does a POST /bookings retried with the same booking_ref create a second booking?'
  contains "$body" '- **Document:** `docs/architecture/target-architecture.md`'
  contains "$body" '- **Section:** Booking intake'
  contains "$body" '- **Wording:** A retried POST /bookings with the same booking_ref creates no second booking.'
  contains "$body" 'Story #42 waits on this issue through a native blocked-by edge.'
  contains "$body" '<!-- architecture-gap/v1 key='
  starts_with "$(jq -r '.[0].title' "$STUB/issues.json")" 'architecture gap: Does a POST /bookings'
}

@test "a re-run for the same question reuses the open gap issue and files no new one" {
  file_gap
  [ "$status" -eq 0 ]
  file_gap
  [ "$status" -eq 0 ]
  [ "$output" = '{"gap_issue":500,"reused":true}' ]
  [ "$(grep -c '^create ' "$STUB/log")" -eq 1 ]
  [ "$(grep -c '^edge 42 <- \["#500"\]$' "$STUB/log")" -eq 2 ]
}

@test "the same question with other whitespace is the same gap" {
  file_gap
  gap_file "$GAP" '  Does a POST /bookings retried with   the same booking_ref
create a second booking?  '
  file_gap
  [ "$status" -eq 0 ]
  [ "$output" = '{"gap_issue":500,"reused":true}' ]
  [ "$(grep -c '^create ' "$STUB/log")" -eq 1 ]
}

@test "another story asking the same question waits on the same gap issue" {
  file_gap
  run --separate-stderr zsh "$F" --repo acme/widgets --story 43 --gap "$GAP"
  [ "$status" -eq 0 ]
  [ "$output" = '{"gap_issue":500,"reused":true}' ]
  grep -qx 'edge 43 <- \["#500"\]' "$STUB/log"
}

@test "a different question files a new gap issue" {
  file_gap
  gap_file "$GAP" 'Which service owns the seat map?'
  file_gap
  [ "$status" -eq 0 ]
  [ "$output" = '{"gap_issue":501,"reused":false}' ]
}

@test "only open architecture-gap issues are searched for reuse" {
  file_gap
  grep -q '^list issue list --repo acme/widgets --label architecture-gap --state open ' "$STUB/log"
}

@test "an edge that fails to land is a partial failure naming the filed issue (exit 5)" {
  EDGE_RC=5 file_gap
  [ "$status" -eq 5 ]
  [ "$(jq -r '.gap_issue' <<< "$output")" = 500 ]
  [ "$(jq -r '.reused' <<< "$output")" = false ]
  [ "$(jq -r '.edge_error' <<< "$output")" = 'failed: adding failed: HTTP 403' ]
  contains "$stderr" 'partial failure: gap issue #500 is filed, but the edge #42 blockedBy #500 was not added'
  [ "$(grep -c '^create ' "$STUB/log")" -eq 1 ]
}

@test "a refused edge is a partial failure too" {
  EDGE_RC=4 file_gap
  [ "$status" -eq 5 ]
  [ "$(jq -r '.edge_error' <<< "$output")" = 'refused: would close a cycle' ]
}

@test "an edge writer that prints no report is a partial failure carrying its stderr" {
  EDGE_RC=3 file_gap
  [ "$status" -eq 5 ]
  contains "$(jq -r '.edge_error' <<< "$output")" 'reading the existing blockers failed'
}

@test "a reused gap whose edge fails is a partial failure that files nothing" {
  file_gap
  EDGE_RC=5 file_gap
  [ "$status" -eq 5 ]
  [ "$(jq -c '[.gap_issue, .reused]' <<< "$output")" = '[500,true]' ]
  [ "$(grep -c '^create ' "$STUB/log")" -eq 1 ]
}

@test "a failed issue create writes nothing and adds no edge (exit 3)" {
  FAIL_CREATE=1 file_gap
  [ "$status" -eq 3 ]
  [ "$output" = "" ]
  contains "$stderr" 'filing the gap issue failed: gh: HTTP 422 Validation Failed'
  run grep -c '^edge ' "$STUB/log"
  [ "$output" = 0 ]
}

@test "unreadable open gap issues file nothing (exit 3)" {
  FAIL_LIST=1 file_gap
  [ "$status" -eq 3 ]
  [ "$output" = "" ]
  run grep -c -e '^create ' -e '^edge ' "$STUB/log"
  [ "$output" = 0 ]
}

@test "a gap without a well-formed proposed_doc_change is a usage error that writes nothing" {
  local bad
  for bad in 'del(.proposed_doc_change)' '.proposed_doc_change.target = "/etc/x.md"' \
      '.proposed_doc_change.target = "docs/../x.md"' '.proposed_doc_change.wording = " "' \
      '.question = ""' '.kind = "intent"' '[.]'; do
    jq "$bad" "$BATS_TEST_TMPDIR/gap.json" > "$BATS_TEST_TMPDIR/bad.json"
    run --separate-stderr zsh "$F" --repo acme/widgets --story 42 --gap "$BATS_TEST_TMPDIR/bad.json"
    [ "$status" -eq 2 ]
    [ "$output" = "" ]
    contains "$stderr" '--gap is not one gap question'
  done
  [ ! -s "$STUB/log" ]
}

@test "usage errors exit 2 before any gh call" {
  run --separate-stderr zsh "$F" --repo acme --story 42 --gap "$GAP"
  [ "$status" -eq 2 ]
  run --separate-stderr zsh "$F" --repo acme/widgets --story 0 --gap "$GAP"
  [ "$status" -eq 2 ]
  run --separate-stderr zsh "$F" --repo acme/widgets --story 42 --gap "$BATS_TEST_TMPDIR/none.json"
  [ "$status" -eq 2 ]
  run --separate-stderr zsh "$F" --repo acme/widgets --story 42 --gap
  [ "$status" -eq 2 ]
  [ ! -s "$STUB/log" ]
}

# --- enabler-grounding.zsh ------------------------------------------------------------

# A scratch repo whose target architecture holds TA-1 (active), TA-2 (retired)
# and the change TC-2026-11-1.
ta_repo() {
  TA="$BATS_TEST_TMPDIR/repo"
  mkdir -p "$TA/docs/architecture"
  git -C "$TA" init -q
  printf '%s\n' '# Target architecture' '' '<!-- target-architecture:prose:start -->' \
    'Booking and boarding are separate services.' '<!-- target-architecture:prose:end -->' '' \
    '<details>' '<summary>target-architecture/v1</summary>' '' '```json' \
    '{"schema":"target-architecture/v1","clauses":[{"id":"TA-1","area":"services","status":"active","statement":"s"},{"id":"TA-2","area":"data","status":"retired","statement":"t"}],"changes":[{"id":"TC-2026-11-1","date":"2026-11-20","from":"a","to":"b","rationale":"c","affects":["TA-2"],"evidence":[]}]}' \
    '```' '' '</details>' > "$TA/docs/architecture/target-architecture.md"
}

ground() {
  printf '%s\n' "$1" > "$BATS_TEST_TMPDIR/body.md"
  run --separate-stderr zsh "$G" --repo-dir "$TA" --issue 13 --body "$BATS_TEST_TMPDIR/body.md"
}

@test "an Enabler naming an active clause is grounded and files no gap" {
  ta_repo
  ground 'Split the ticketing schema, as TA-1 calls for.'
  [ "$status" -eq 0 ]
  [ "$output" = '{"grounded":true,"cites":["TA-1"]}' ]
  [ ! -s "$STUB/log" ]
}

@test "an Enabler naming a change-log entry is grounded" {
  ta_repo
  ground 'Finish TC-2026-11-1 (TA-9 does not exist).'
  [ "$status" -eq 0 ]
  [ "$output" = '{"grounded":true,"cites":["TC-2026-11-1"]}' ]
}

@test "every id is found, two ids side by side included" {
  ta_repo
  ground 'Clauses TA-9,TA-1.'
  [ "$status" -eq 0 ]
  [ "$output" = '{"grounded":true,"cites":["TA-1"]}' ]
}

@test "an Enabler naming no clause and no change is ungrounded with a ground-or-drop gap" {
  ta_repo
  ground 'Tidy the booking service.'
  [ "$status" -eq 1 ]
  [ "$(jq -c '[.grounded, .reason, .cited]' <<< "$output")" = '[false,"no-citation",[]]' ]
  [ "$(jq -r '.gap.kind' <<< "$output")" = gap ]
  [ "$(jq -r '.gap.question' <<< "$output")" = 'Enabler #13 names no target-architecture clause or change-log entry. Which clause or change calls for it, or is it dropped?' ]
  [ "$(jq -r '.gap.proposed_doc_change.target' <<< "$output")" = docs/architecture/target-architecture.md ]
}

@test "an id glued to a word names nothing" {
  ta_repo
  ground 'See XTA-1 and TA-1x.'
  [ "$status" -eq 1 ]
  [ "$(jq -r '.reason' <<< "$output")" = no-citation ]
}

@test "a retired clause or an id the target architecture lacks does not ground" {
  ta_repo
  ground 'Per TA-2 and TA-7.'
  [ "$status" -eq 1 ]
  [ "$(jq -c '[.reason, .cited]' <<< "$output")" = '["unknown-citation",["TA-2","TA-7"]]' ]
}

@test "with no target architecture nothing grounds an Enabler" {
  TA="$BATS_TEST_TMPDIR/empty"; mkdir -p "$TA"; git -C "$TA" init -q
  ground 'As TA-1 says.'
  [ "$status" -eq 1 ]
  [ "$(jq -r '.reason' <<< "$output")" = no-target-architecture ]
}

@test "a lookup failure is exit 3, never ungrounded" {
  ta_repo
  printf '%s\n' 'print -u2 "submodule docs is not initialised"; exit 4' > "$BATS_TEST_TMPDIR/lookup.zsh"
  printf 'TA-1\n' > "$BATS_TEST_TMPDIR/body.md"
  run --separate-stderr env REF_LOOKUP_BIN="$BATS_TEST_TMPDIR/lookup.zsh" \
    zsh "$G" --repo-dir "$TA" --issue 13 --body "$BATS_TEST_TMPDIR/body.md"
  [ "$status" -eq 3 ]
  [ "$output" = "" ]
  contains "$stderr" 'the target-architecture lookup exited 4: submodule docs is not initialised'
}

@test "an unreadable target-architecture block is exit 3" {
  ta_repo
  printf '%s\n' '<!-- target-architecture:prose:start -->' 'x' '<!-- target-architecture:prose:end -->' \
    '```json' '{ not json' '```' > "$TA/docs/architecture/target-architecture.md"
  ground 'TA-1'
  [ "$status" -eq 3 ]
  [ "$output" = "" ]
}

@test "grounding usage errors exit 2" {
  ta_repo
  run --separate-stderr zsh "$G" --repo-dir "$TA" --issue x --body "$GAP"
  [ "$status" -eq 2 ]
  run --separate-stderr zsh "$G" --repo-dir "$TA" --issue 13 --body "$BATS_TEST_TMPDIR/none.md"
  [ "$status" -eq 2 ]
  run --separate-stderr zsh "$G" --repo-dir "$BATS_TEST_TMPDIR/none" --issue 13 --body "$GAP"
  [ "$status" -eq 2 ]
}

@test "an ungrounded Enabler's gap is filed by the filer as a ground-or-drop issue" {
  ta_repo
  ground 'Tidy the booking service.'
  [ "$status" -eq 1 ]
  jq '.gap' <<< "$output" > "$BATS_TEST_TMPDIR/gap-1.json"
  run --separate-stderr zsh "$F" --repo acme/widgets --story 13 --gap "$BATS_TEST_TMPDIR/gap-1.json"
  [ "$status" -eq 0 ]
  [ "$output" = '{"gap_issue":500,"reused":false}' ]
  contains "$(jq -r '.[0].body' "$STUB/issues.json")" 'Which clause or change calls for it, or is it dropped?'
  grep -qx 'edge 13 <- \["#500"\]' "$STUB/log"
}

# --- nothing on the path asks a question ----------------------------------------------

@test "nothing on the gap-routing or grounding path asks a question" {
  run grep -i -E 'AskUserQuestion|ask the human|ask once|halt and ask|ask whether|offer to|read -r|vared' \
    "$F" "$G" "$STAGE"
  [ "$status" -eq 1 ]
  local sec
  sec="$(awk '/^### The Enabler grounding check/ { f = 1; next } f && /^## / { exit } f' "$GATE")"
  [ -n "$sec" ]
  run grep -i -E 'AskUserQuestion|ask the human|product owner is asked' <<< "$sec"
  [ "$status" -eq 1 ]
}

# --- the prose ------------------------------------------------------------------------

flat() { tr '\n' ' ' < "$1" | tr -s ' '; }

@test "the technical stage's gap-routing and grounding sentences are pinned" {
  local t n; t="$(flat "$STAGE")"
  for n in \
    '- **`enabler`** — the issue carries `type:enabler` (#3602).' \
    'section 1b'"'"'s grounding check takes the place of section 1' \
    '## 1b. The grounding check — an Enabler (#3602)' \
    'gh issue view <N> --repo "$REPO" --json body -q .body > <scratch>/enabler-body.md "<skill-base-dir>/scripts/enabler-grounding.zsh" --repo-dir "$REPO_ROOT" --issue <N> \ --body <scratch>/enabler-body.md > <scratch>/grounding.json' \
    'An Enabler that names no clause is not a product question, so it never goes to the product stage' \
    'take **stop 2** with that one gap, which asks the architect to ground the Enabler or drop it.' \
    'On an `enabler`, an entry that would take stop 1 takes stop 2 instead' \
    'A size stop on one takes the stop above, with the reason `an Enabler stops the size check, split it into Enablers that each name their clause`.' \
    '"<skill-base-dir>/scripts/file-architecture-gap.zsh" --repo "$REPO" --story <N> \ --gap <scratch>/gap-<i>.json' \
    'adds the native `blockedBy` edge from `<N>` to it, so `<N>` resumes by the ordinary dependency rule once the gap issue is closed.' \
    'The same question text asked again reuses the open gap issue, so a re-run with it files nothing new.' \
    '- **Exit 5** — a partial failure: the issue `gap_issue` was filed or reused, but the edge was not added' \
    'Report it as a partial failure, naming `#<gap_issue>`; never file the gap again for it.' \
    '`filed as #<G>`, `reused #<G>`, `filed as #<G>, but the blocked-by edge was not added: <edge_error>`, or `not filed: <stderr>`.' \
    'An Enabler'"'"'s block carries none of the three: it has no definition.'; do
    contains "$t" "$n"
  done
  lacks "$t" 'Until the sibling story that files'
}

@test "the remaining rule sentences of the Enabler's path are pinned" {
  local t s g n
  t="$(flat "$STAGE")"; s="$(flat "$SKILL")"; g="$(flat "$GATE")"
  for n in \
    'and this stage turns that definition into ready stories with nobody asked.' \
    'An `enabler` runs this in place of section 1.' \
    '**Exit 0** — grounded: the printed `cites` name the clauses and changes it rests on.' \
    'A failed `gh issue view` is the exit-3 stop too.' \
    'write the printed `gap` with `jq '"'"'.gap'"'"' <scratch>/grounding.json > <scratch>/gap-1.json`' \
    '- **Exit 3, or a second 2** — the check could not complete: handled as section 1'"'"'s exit 3.' \
    'An Enabler has no definition, so its calls carry section 1b'"'"'s printed `cites` in its place, and the refiner refines it as any story whose draft keeps each cited id verbatim.' \
    'and a round holding both takes stop 2 with every entry: its gap file is the refiner turn'"'"'s question object for it with `kind` set to `gap` and a `proposed_doc_change` of `{"target": "docs/architecture/target-architecture.md", "section": "clauses", "wording": <its recommended_answer, else its question>}`.' \
    'when Step 0 found a git work tree, first run Step 1'"'"'s `init-submodules.zsh` call, with its exit handling; Step 1 then runs it again and changes nothing.' \
    '- **A story waiting on a gap is not refined again.** A reworded question has a new key, so before the first refiner call, and on an Enabler before section 1b'"'"'s check, read `<N>`'"'"'s open blockers:' \
    'gh api --paginate "repos/$REPO/issues/<N>/dependencies/blocked_by" \ --jq '"'"'.[] | select(.state == "open" and any(.labels[]; .name == "architecture-gap")) | .number'"'"'' \
    'When it prints a number `<G>`, stop with no refiner call: post nothing, change no label, emit no Step 7 record, and report `waits on architecture gap #<G>`, which is a chained run'"'"'s `stopped` reason too.' \
    'A round holding both takes stop 1 alone: its gaps are raised again once the Feature is defined again.' \
    'after Step 0'"'"'s state check and its `T0` and `REPO_ROOT` stamp and before its precondition.' \
    'exit 1'"'"'s stop 2 records Step 7 as stop 2 says, with `ROUNDS=0`, `RESOLVED=0` and `RAISED=1`' \
    'a plain-string question or an object whose `kind` is missing or unknown, is written as an object holding its `question` with `kind` set to `gap`, keeping a `proposed_doc_change` it carries and otherwise taking the Enabler rule'"'"'s above.' \
    '**`enabler`** — the issue carries `type:enabler` (#3602).' \
    '`legacy` and `bug` never read this file: Steps 0–7 run on them exactly as written, in every mode.' \
    '**An Enabler is never split on this stage either.**' \
    '**Exit 0** — `gap_issue` is the gap issue, `reused` whether it was already open, and `<N>` is blocked by it.' \
    '**Exit 5** — a partial failure: the issue `gap_issue` was filed or reused, but the edge was not added, for the `edge_error` printed.'; do
    contains "$t" "$n"
  done
  contains "$s" '`legacy` and `bug` take Steps 0–7 exactly as written.'
  contains "$g" 'Judge the story exactly as the rest of this file says: a `type:bug` story gets the verdict the same story would get with no type label.'
  contains "$g" 'Never send an Enabler to the product stage.'
}

@test "both scripts print their usage on --help and exit 0" {
  run --separate-stderr zsh "$F" --help
  [ "$status" -eq 0 ]
  starts_with "$output" 'usage: file-architecture-gap.zsh --repo <owner/name> --story <N> --gap <gap.json>'
  run --separate-stderr zsh "$G" --help
  [ "$status" -eq 0 ]
  starts_with "$output" 'usage: enabler-grounding.zsh --repo-dir <dir> --issue <N> --body <body.md>'
  [ ! -s "$STUB/log" ]
}

@test "refine-issue sends an enabler to the technical stage" {
  contains "$(flat "$SKILL")" '`feature`, `feature-story` and `enabler` take the technical stage, which asks the product owner nothing and starts from the Feature'"'"'s Defined definition, or for an Enabler from its grounding in the target architecture (#3602)'
}

@test "story-readiness fails check 2 on an ungrounded Enabler and never sends it to the product stage" {
  local g n; g="$(flat "$GATE")"
  for n in \
    '- **`enabler`** — only *The Enabler grounding check* below applies, on top of the checks below' \
    '### The Enabler grounding check (#3602)' \
    'working-tree copy `development/skills/refine-issue/scripts/enabler-grounding.zsh`' \
    'zsh <resolved path> --repo-dir <target repo root> --issue <N> --body <body file>' \
    'not grounded, for the printed `reason`: check 2 fails' \
    'routes it to the architect as an `architecture-gap` issue. Never send an Enabler to the product stage.'; do
    contains "$g" "$n"
  done
}

@test "the gate's working-tree copy of enabler-grounding.zsh exists" {
  [ -f "$REPO_ROOT/development/skills/refine-issue/scripts/enabler-grounding.zsh" ]
}

@test "ARCHITECTURE.md's Issue types section states gap routing and the Enabler grounding" {
  local sec n
  sec="$(awk '/^## Issue types \(#3619\)$/ { f = 1; next } f && /^## / { exit } f' "$ARCH" | tr '\n' ' ' | tr -s ' ')"
  for n in \
    '**Architecture gaps and the Enabler (#3602).**' \
    'It has no product stage: its definition is the target-architecture clause or change-log entry that calls for it' \
    'story-readiness fails check 2 on an ungrounded Enabler, and refine-issue never sends it to the product owner' \
    'is filed by `development/skills/refine-issue/scripts/file-architecture-gap.zsh` as one issue labelled `architecture-gap`' \
    'the story gets a native `blockedBy` edge to it, so it resumes by the ordinary dependency rule once the gap issue is closed.' \
    'An issue filed whose edge was not added is reported as a partial failure naming the issue (exit 5).' \
    'Nothing on this path asks anyone a question.'; do
    contains "$sec" "$n"
  done
}
