#!/usr/bin/env bats
#
# #3835 — a finding on a sealed acceptance test becomes a dispute to quality
# (child 5 of epic #3830). consolidate-findings.zsh's --sealed-manifest takes a
# finding on a sealed path out of the blockers and suggestions into
# sealed_findings[]; resolve-story-loop.zsh passes the checkout's manifest; the
# dispute procedure lives in development/skills/resolve-issue/reference/
# blind-tests.md § Disputes, and the fix pass is bound by the paragraph in
# reference/review-loop/exit-20-awaiting-fix.md its brief points at.
#
# The prose pins read each file flattened (every run of whitespace one space),
# so a re-wrap never reds them and a reworded rule does.

bats_require_minimum_version 1.5.0
load assertions
load resolve-story-loop-fixture

setup_file() { loop_fixture_setup_file "$BATS_TEST_DIRNAME/../development/skills/resolve-issue/scripts/resolve-story-loop.zsh"; }
setup() {
  export HOME="$BATS_TEST_TMPDIR/home"
  loop_fixture_setup
  export LC_ALL=C
  RI="$REPO_ROOT/development/skills/resolve-issue"
  CON="$RI/scripts/consolidate-findings.zsh"
  BT="$RI/reference/blind-tests.md"
  FX="$BATS_TEST_TMPDIR/findings.json"
  MAN="$BATS_TEST_TMPDIR/SEALED.json"
  printf '%s' '{"schema":"acceptance-seal/v1","files":{"cli/export-orders.bats":{"sha256":"0000000000000000000000000000000000000000000000000000000000000000","story":412}}}' > "$MAN"
  # a WARNING on the sealed test, a kept Low (follow-up lane) on it, a WARNING
  # on an unsealed helper under tests/acceptance/, and a WARNING elsewhere
  printf '%s' '[{"severity":"WARNING","dimension":"tests","file":"tests/acceptance/cli/export-orders.bats","line":12,"title":"expects a header row","description":"d","reviewer":"r"},{"severity":"SUGGESTION","dimension":"tests","file":"./tests/acceptance/cli/export-orders.bats","line":30,"title":"loose match","description":"follow-up: tighten the row match","reviewer":"r"},{"severity":"WARNING","dimension":"tests","file":"tests/acceptance/lib/orders-helper.bash","line":4,"title":"helper leaks a tmp dir","description":"d","reviewer":"r"},{"severity":"WARNING","dimension":"bugs","file":"src/export.py","line":7,"title":"off by one","description":"d","reviewer":"r"}]' > "$FX"
}

flat() { tr -s '[:space:]' ' ' < "$1"; }

# the flattened text of the H2 of file $1 whose heading line is $2, up to the next H2
section() {
  awk -v h="$2" '$0 == h { on = 1; print; next } on && /^## / { exit } on { print }' "$1" | tr -s '[:space:]' ' '
}

@test "AC1 a finding on a sealed path lands in sealed_findings and in neither blocking nor suggestions" {
  run zsh "$CON" --findings "$FX" --sealed-manifest "$MAN"
  [ "$status" -eq 0 ]
  [ "$(jq -c '[.sealed_findings[] | [.file, .line]]' <<<"$output")" = '[["tests/acceptance/cli/export-orders.bats",12],["tests/acceptance/cli/export-orders.bats",30]]' ]
  [ "$(jq '[.blocking[], .suggestions[] | select(.file == "tests/acceptance/cli/export-orders.bats")] | length' <<<"$output")" -eq 0 ]
  [ "$(jq -c '[.summary.blocking, .summary.high, .summary.low]' <<<"$output")" = '[2,2,0]' ]
}

@test "AC1 without --sealed-manifest the changelist carries no sealed_findings key and is otherwise the flagged one" {
  run zsh "$CON" --findings "$FX"
  [ "$status" -eq 0 ]
  local plain="$output"
  jq -e 'has("sealed_findings") | not' <<<"$plain" >/dev/null
  [ "$(jq '.summary.blocking' <<<"$plain")" -eq 3 ]
  # an empty manifest seals nothing: the flagged output is the plain one plus an empty list
  printf '%s' '{"schema":"acceptance-seal/v1","files":{}}' > "$BATS_TEST_TMPDIR/empty.json"
  run zsh "$CON" --findings "$FX" --sealed-manifest "$BATS_TEST_TMPDIR/empty.json"
  [ "$status" -eq 0 ]
  [ "$(jq -c '.sealed_findings' <<<"$output")" = '[]' ]
  [ "$(jq -cS 'del(.sealed_findings)' <<<"$output")" = "$(jq -cS . <<<"$plain")" ]
}

@test "AC2 a finding on an unsealed file under tests/acceptance/ is handled as today" {
  run zsh "$CON" --findings "$FX" --sealed-manifest "$MAN"
  [ "$status" -eq 0 ]
  local flagged="$output"
  run zsh "$CON" --findings "$FX"
  local want; want="$(jq -c '[.blocking[] | select(.file == "tests/acceptance/lib/orders-helper.bash")]' <<<"$output")"
  [ "$(jq 'length' <<<"$want")" -eq 1 ]
  [ "$(jq -c '[.blocking[] | select(.file == "tests/acceptance/lib/orders-helper.bash")]' <<<"$flagged")" = "$want" ]
}

@test "a sealed blocker carried from the previous round is never non-converging" {
  run zsh "$CON" --findings "$FX"
  printf '%s' "$output" > "$BATS_TEST_TMPDIR/prev.json"
  run zsh "$CON" --findings "$FX" --round 2 --prev "$BATS_TEST_TMPDIR/prev.json" --sealed-manifest "$MAN"
  [ "$status" -eq 0 ]
  jq -e '[.blocking[] | .file] | index("tests/acceptance/cli/export-orders.bats") == null' <<<"$output" >/dev/null
  jq -e '[.sealed_findings[] | has("non_converging")] | any | not' <<<"$output" >/dev/null
}

@test "a manifest that is missing or not acceptance-seal/v1 is a usage error with no changelist" {
  run zsh "$CON" --findings "$FX" --sealed-manifest "$BATS_TEST_TMPDIR/absent.json"
  [ "$status" -eq 2 ]
  [ -z "$output" ] || contains "$output" 'is not a readable file'
  printf '%s' '{"schema":"acceptance-seal/v0","files":{}}' > "$BATS_TEST_TMPDIR/bad.json"
  run --separate-stderr zsh "$CON" --findings "$FX" --sealed-manifest "$BATS_TEST_TMPDIR/bad.json"
  [ "$status" -eq 2 ]
  [ -z "$output" ]
  contains "$stderr" 'is not an acceptance-seal/v1 manifest'
}

@test "the loop passes the checkout's manifest, so a round's sealed finding never blocks" {
  mkdir -p "$R/tests/acceptance/cli"
  echo '@test "x" { true; }' > "$R/tests/acceptance/cli/export-orders.bats"
  cp "$MAN" "$R/tests/acceptance/SEALED.json"
  loop --max-rounds 2 --review-cmd 'printf "%s" "[{\"severity\":\"WARNING\",\"dimension\":\"tests\",\"file\":\"tests/acceptance/cli/export-orders.bats\",\"line\":1,\"title\":\"expects a header row\",\"description\":\"d\",\"reviewer\":\"r\"}]" > "$REVIEW_FINDINGS"' --fix-cmd 'true'
  [ "$status" -eq 0 ]
  [ "$(jq -r '.status' <<<"$output")" = "CONVERGED" ]
  [ "$(jq -c '[.round_changelists[0].sealed_findings[].file]' <<<"$output")" = '["tests/acceptance/cli/export-orders.bats"]' ]
  [ "$(jq '.round_changelists[0].summary.blocking' <<<"$output")" -eq 0 ]
}

@test "the loop passes no manifest in a checkout without one" {
  mkdir -p "$R/tests/acceptance/cli"
  echo '@test "x" { true; }' > "$R/tests/acceptance/cli/export-orders.bats"
  loop --max-rounds 1 --review-cmd 'printf "%s" "[{\"severity\":\"WARNING\",\"dimension\":\"tests\",\"file\":\"tests/acceptance/cli/export-orders.bats\",\"line\":1,\"title\":\"expects a header row\",\"description\":\"d\",\"reviewer\":\"r\"}]" > "$REVIEW_FINDINGS"' --fix-cmd 'true'
  jq -e '.round_changelists[0] | has("sealed_findings") | not' <<<"$output" >/dev/null
  [ "$(jq '.round_changelists[0].summary.blocking' <<<"$output")" -eq 1 ]
}

@test "AC3 the Disputes section: a sealed path is never edited, a dispute passes validate-dispute.zsh, the run dispatches the author with the bundle plus the dispute" {
  local s; s="$(section "$BT" '## Disputes (#3835)')"
  contains "$s" '**A sealed path is never edited**, by the session or by the review loop'"'"'s fix pass on either trigger, and neither is the manifest.'
  contains "$s" 'the loop passes the checkout'"'"'s manifest to `consolidate-findings.zsh` as `--sealed-manifest`'
  contains "$s" 'A finding on a file under `tests/acceptance/` that the manifest does not list is fixed as any other.'
  contains "$s" 'For each `sealed_findings[]` item of a round'"'"'s changelist, and whenever it believes a sealed test wrong or broken, the fix pass writes one `acceptance-dispute/v1` document'
  contains "$s" 'A round with no blocker has no fix pass, so the session writes its disputes itself, the same way'
  contains "$s" '**A dispute must pass `validate-dispute.zsh`**'
  contains "$s" '"$Q/scripts/validate-dispute.zsh" --repo <worktree> --bundle <durable>/bundle \ <durable>/disputes/<R>-<n>.json'
  contains "$s" 'a second refusal deletes it, and the test stands. With no `<durable>/bundle`, which only a story with planned tests has, no dispute is written, and the test stands.'
  contains "$s" '**The run dispatches the author with the bundle plus the dispute.**'
  contains "$s" 'adding `--dispute <durable>/disputes/<R>-<n>.json`, dispatches `quality:acceptance-author` as step 3 does, validates its verdict as step 4 does'
}

@test "AC4 the Disputes section states each outcome" {
  local s; s="$(section "$BT" '## Disputes (#3835)')"
  contains "$s" '**`corrected`** → the dry run as step 6 does, with its two re-dispatches; then `seal` as step 6 does with `--verdict corrected`'
  contains "$s" 'when the round'"'"'s loop exit was `CONVERGED`, the run runs §3'"'"'s gate once more on it before §4'
  contains "$s" '**`stands`** → **final for the run**: add 1 to `stands`, and no later dispute on that test is dispatched.'
  contains "$s" 'a test that still fails ends the run as a red gate it could not fix ends today (§3)'
  contains "$s" '**`unclear`** → **the run ends as a readiness failure**, as step 5 says, except that the branch and its commits stay.'
}

@test "AC5 a defect dispute is repaired at most twice per test, then a tooling stop" {
  local s; s="$(section "$BT" '## Disputes (#3835)')"
  contains "$s" '**A `defect` dispute is repaired at most twice per test.** Once two `defect` disputes on a test have been answered `corrected` in this run, a third is not dispatched: the run stops with cause `tooling`, its reason naming the test.'
}

@test "AC6 no step of the dispute path asks the human a question" {
  local s; s="$(section "$BT" '## Disputes (#3835)')"
  contains "$s" '**No step of this section asks the human a question**: each ending below is a stop, a red gate or a readiness failure.'
  lacks "$s" 'AskUserQuestion'
  lacks "$s" 'ask the human'
}

@test "the fix pass is bound on either trigger: exit-20's paragraph, and the fix brief points at it" {
  local e; e="$(flat "$RI/reference/review-loop/exit-20-awaiting-fix.md")"
  contains "$e" '**A fix pass never edits a sealed path (#3835).** In a checkout with `tests/acceptance/SEALED.json`, a fix pass on either trigger edits no file that manifest lists, nor the manifest.'
  contains "$e" 'it writes an `acceptance-dispute/v1` file that must pass `validate-dispute.zsh`, and the run then dispatches `quality:acceptance-author` with the bundle plus the dispute: see `reference/blind-tests.md` § Disputes (#3835)'
  contains "$(flat "$RI/reference/review-loop/briefs/fix.md")" '**On either trigger, never edit a sealed path (#3835)**: step 3'"'"'s paragraph *A fix pass never edits a sealed path* binds you'
  grep -qxF '## Disputes (#3835)' "$BT"
  contains "$(flat "$BT")" 'A sealed test the session believes wrong or broken is disputed, as *Disputes* below says'
}

@test "ARCHITECTURE.md names the consolidator's sealed_findings field" {
  local a; a="$(flat "$REPO_ROOT/ARCHITECTURE.md")"
  contains "$a" 'With `--sealed-manifest` (#3835), an `acceptance-seal/v1` manifest the loop passes whenever the checkout has `tests/acceptance/SEALED.json`, a finding at any severity on a file the manifest lists leaves `blocking[]` and `suggestions[]` for a top-level `sealed_findings[]`'
}
