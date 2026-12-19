#!/usr/bin/env bats
#
# The technical stage for typed issues (#3601, task 4 of epic #3199).
#
# issue-path.zsh classifies an issue as legacy, feature, feature-story,
# enabler or bug from its own type label and its native parent's
# (ARCHITECTURE.md, *Issue types (#3619)*). `gh` is stubbed through the GH_BIN
# seam: the stub answers the one GraphQL query from canned JSON per issue
# number and logs its arguments. The rest of the file pins the prose the
# conductor, the refiner and the gate follow on the new path, since an agent
# cannot run under bats.

bats_require_minimum_version 1.5.0

load assertions

setup() {
  unset GIT_DIR GIT_WORK_TREE GIT_COMMON_DIR GIT_INDEX_FILE GITHUB_ACTIONS
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  S="$REPO_ROOT/development/skills/refine-issue/scripts/issue-path.zsh"
  SKILL="$REPO_ROOT/development/skills/refine-issue/SKILL.md"
  STAGE="$REPO_ROOT/development/skills/refine-issue/reference/technical-stage.md"
  GATE="$REPO_ROOT/development/agents/story-readiness.md"
  REFINER="$REPO_ROOT/development/agents/issue-refiner.md"
  ARCH="$REPO_ROOT/ARCHITECTURE.md"
  STUB="$BATS_TEST_TMPDIR/stub"
  mkdir -p "$STUB/answers"
  # The stub gh: prints answers/<number>.json for `-F number=<n>`, or fails
  # when answers/fail exists; every call's arguments go to $STUB/log.
  printf '%s\n' '#!/usr/bin/env bash' \
    'printf "%s\n" "$@" >> "$(dirname "$0")/log"' \
    '[ -e "$(dirname "$0")/answers/fail" ] && { echo "gh: HTTP 502" >&2; exit 1; }' \
    'n=""; for a in "$@"; do case "$a" in number=*) n="${a#number=}" ;; esac; done' \
    'cat "$(dirname "$0")/answers/$n.json"' > "$STUB/gh"
  chmod +x "$STUB/gh"
}

# answer <number> <own labels json array> [<parent json or null>]
answer() {
  local labels="$2" parent="${3:-null}"
  jq -cn --argjson n "$1" --argjson l "$labels" --argjson p "$parent" \
    '{data:{repository:{issue:{number:$n, labels:{nodes:($l|map({name:.}))}, parent:$p}}}}' \
    > "$STUB/answers/$1.json"
}

# parent <number> <labels json array> [<owner/name>]
parent() {
  jq -cn --argjson n "$1" --argjson l "$2" --arg r "${3:-acme/widgets}" \
    '{number:$n, repository:{nameWithOwner:$r}, labels:{nodes:($l|map({name:.}))}}'
}

classify() { run --separate-stderr env GH_BIN="$STUB/gh" zsh "$S" "$@"; }

# --- issue-path.zsh: the five paths ---------------------------------------------------

@test "an issue labelled type:feature is a feature" {
  answer 12 '["type:feature","enhancement"]'
  classify --repo acme/widgets --issue 12
  [ "$status" -eq 0 ]
  [ "$output" = "feature" ]
  [ "$stderr" = "" ]
}

@test "an issue labelled type:enabler is an enabler" {
  answer 13 '["type:enabler"]'
  classify --repo acme/widgets --issue 13
  [ "$status" -eq 0 ]
  [ "$output" = "enabler" ]
}

@test "an issue labelled type:bug is a bug" {
  answer 14 '["type:bug","bug"]'
  classify --repo acme/widgets --issue 14
  [ "$status" -eq 0 ]
  [ "$output" = "bug" ]
}

@test "an untyped story whose native parent is a type:feature is a feature-story" {
  answer 15 '["enhancement"]' "$(parent 12 '["type:feature","epic"]')"
  classify --repo acme/widgets --issue 15
  [ "$status" -eq 0 ]
  [ "$output" = "feature-story" ]
}

@test "an untyped issue with no parent is legacy" {
  answer 16 '["enhancement","needs-refinement"]'
  classify --repo acme/widgets --issue 16
  [ "$status" -eq 0 ]
  [ "$output" = "legacy" ]
}

@test "an issue with no labels at all is legacy" {
  answer 17 '[]'
  classify --repo acme/widgets --issue 17
  [ "$status" -eq 0 ]
  [ "$output" = "legacy" ]
}

@test "a type:idea is legacy: an Idea never takes the technical stage" {
  answer 18 '["type:idea"]'
  classify --repo acme/widgets --issue 18
  [ "$status" -eq 0 ]
  [ "$output" = "legacy" ]
}

@test "a type:idea under a Feature parent is legacy too" {
  answer 27 '["type:idea"]' "$(parent 12 '["type:feature"]')"
  classify --repo acme/widgets --issue 27 --json
  [ "$status" -eq 0 ]
  [ "$output" = '{"path":"legacy","feature":null}' ]
}

@test "an untyped story whose parent is no Feature is legacy" {
  answer 19 '[]' "$(parent 30 '["epic","type:enabler"]')"
  classify --repo acme/widgets --issue 19
  [ "$status" -eq 0 ]
  [ "$output" = "legacy" ]
}

@test "a Feature parent in another repository is not followed" {
  answer 20 '[]' "$(parent 12 '["type:feature"]' acme/other)"
  classify --repo acme/widgets --issue 20
  [ "$status" -eq 0 ]
  [ "$output" = "legacy" ]
}

@test "the repository comparison ignores case" {
  answer 21 '[]' "$(parent 12 '["type:feature"]' Acme/Widgets)"
  classify --repo acme/widgets --issue 21
  [ "$status" -eq 0 ]
  [ "$output" = "feature-story" ]
}

@test "its own type label decides before its parent's: a bug under a Feature is a bug" {
  answer 22 '["type:bug"]' "$(parent 12 '["type:feature"]')"
  classify --repo acme/widgets --issue 22
  [ "$status" -eq 0 ]
  [ "$output" = "bug" ]
}

@test "an enabler under a Feature is an enabler" {
  answer 23 '["type:enabler"]' "$(parent 12 '["type:feature"]')"
  classify --repo acme/widgets --issue 23
  [ "$status" -eq 0 ]
  [ "$output" = "enabler" ]
}

@test "with more than one type label, feature wins over enabler, and enabler over bug" {
  answer 24 '["type:bug","type:enabler","type:feature"]'
  classify --repo acme/widgets --issue 24
  [ "$output" = "feature" ]
  answer 25 '["type:bug","type:enabler"]'
  classify --repo acme/widgets --issue 25
  [ "$output" = "enabler" ]
}

@test "a label that only resembles a type label is not one" {
  answer 26 '["type:features","Type:Feature","feature"]'
  classify --repo acme/widgets --issue 26
  [ "$status" -eq 0 ]
  [ "$output" = "legacy" ]
}

# --- --json: the Feature the path reads ---------------------------------------------

@test "--json names the issue itself as the Feature of a feature" {
  answer 12 '["type:feature"]'
  classify --repo acme/widgets --issue 12 --json
  [ "$status" -eq 0 ]
  [ "$output" = '{"path":"feature","feature":12}' ]
}

@test "--json names the parent as the Feature of a feature-story" {
  answer 15 '[]' "$(parent 12 '["type:feature"]')"
  classify --repo acme/widgets --issue 15 --json
  [ "$status" -eq 0 ]
  [ "$output" = '{"path":"feature-story","feature":12}' ]
}

@test "--json gives no Feature for legacy, enabler and bug" {
  answer 16 '[]'
  classify --repo acme/widgets --issue 16 --json
  [ "$output" = '{"path":"legacy","feature":null}' ]
  answer 13 '["type:enabler"]'
  classify --repo acme/widgets --issue 13 --json
  [ "$output" = '{"path":"enabler","feature":null}' ]
  answer 14 '["type:bug"]'
  classify --repo acme/widgets --issue 14 --json
  [ "$output" = '{"path":"bug","feature":null}' ]
}

@test "the query asks the named repository for the named issue" {
  answer 12 '["type:feature"]'
  classify --repo acme/widgets --issue 12
  [ "$status" -eq 0 ]
  grep -qx 'owner=acme' "$STUB/log"
  grep -qx 'name=widgets' "$STUB/log"
  grep -qx 'number=12' "$STUB/log"
  grep -qF 'parent{number repository{nameWithOwner} labels(first:100){nodes{name}}}' "$STUB/log"
  grep -qF 'labels(first:100){nodes{name}}' "$STUB/log"
  contains "$(cat "$STUB/log")" $'-F\nnumber=12'
  contains "$(cat "$STUB/log")" $'api\ngraphql'
}

# --- exits 2 and 3 --------------------------------------------------------------------

@test "a missing --repo is a usage error, and gh is never called" {
  classify --issue 12
  [ "$status" -eq 2 ]
  [ "$output" = "" ]
  starts_with "$stderr" 'issue-path.zsh: --repo must be owner/name'
  [ ! -e "$STUB/log" ]
}

@test "a --repo that is not owner/name is a usage error" {
  classify --repo widgets --issue 12
  [ "$status" -eq 2 ]
  classify --repo acme/widgets/x --issue 12
  [ "$status" -eq 2 ]
}

@test "an --issue that is not a positive number is a usage error" {
  classify --repo acme/widgets --issue 0
  [ "$status" -eq 2 ]
  starts_with "$stderr" 'issue-path.zsh: --issue must be a positive issue number'
  classify --repo acme/widgets --issue '#12'
  [ "$status" -eq 2 ]
  classify --repo acme/widgets
  [ "$status" -eq 2 ]
}

@test "a flag with no value, or an unknown argument, is a usage error" {
  classify --repo acme/widgets --issue
  [ "$status" -eq 2 ]
  classify --repo acme/widgets --issue 12 --verbose
  [ "$status" -eq 2 ]
  starts_with "$stderr" 'issue-path.zsh: unknown argument: --verbose'
}

@test "a failing gh call is exit 3, and nothing is classified" {
  touch "$STUB/answers/fail"
  classify --repo acme/widgets --issue 12
  [ "$status" -eq 3 ]
  [ "$output" = "" ]
  [ "$stderr" = "issue-path.zsh: gh api graphql failed for acme/widgets#12" ]
}

@test "an answer naming no such issue is exit 3" {
  printf '{"data":{"repository":{"issue":null}}}\n' > "$STUB/answers/12.json"
  classify --repo acme/widgets --issue 12
  [ "$status" -eq 3 ]
  [ "$output" = "" ]
  [ "$stderr" = "issue-path.zsh: acme/widgets#12 not found, or the gh answer could not be read" ]
}

@test "an unreadable answer is exit 3, never a guessed legacy" {
  printf 'not json\n' > "$STUB/answers/12.json"
  classify --repo acme/widgets --issue 12
  [ "$status" -eq 3 ]
  [ "$output" = "" ]
}

@test "a gh that is not on PATH is exit 3" {
  run --separate-stderr env GH_BIN="$BATS_TEST_TMPDIR/no-such-gh" zsh "$S" --repo acme/widgets --issue 12
  [ "$status" -eq 3 ]
  starts_with "$stderr" 'issue-path.zsh: gh is not on PATH'
}

# --- refine-issue: who takes the technical stage ------------------------------------

@test "refine-issue classifies every single issue before Step 0" {
  local s; s="$(cat "$SKILL")"
  contains "$s" '**Which path an issue takes (#3601).** Before Step 0 of every single issue —'
  contains "$s" '"<skill-base-dir>/scripts/issue-path.zsh" --repo "$REPO" --issue <N> --json'
}

@test "legacy and bug keep Steps 0-7 exactly as written; an enabler takes the technical stage" {
  contains "$(cat "$SKILL")" '`legacy` and `bug` take Steps 0–7
exactly as written. `feature`, `feature-story` and `enabler` take the technical
stage'
  contains "$(cat "$STAGE")" '`legacy` and `bug` never read this file: Steps 0–7 run on them
exactly as written, in every mode.'
}

@test "the classification precedes the skill's Step 0 heading and points at the technical stage" {
  local cls step0
  cls="$(grep -n 'Which path an issue takes (#3601)' "$SKILL" | cut -d: -f1)"
  step0="$(grep -n '^## Step 0 — fetch, and check the precondition$' "$SKILL" | cut -d: -f1)"
  [ "$cls" -lt "$step0" ]
  grep -qxF 'see `reference/technical-stage.md` § Which issues' "$SKILL"
  grep -qxF "## Which issues" "$STAGE"
}

@test "a classification failure stops the run before Step 0 and writes nothing" {
  contains "$(cat "$SKILL")" 'Exit 3, or a second
2, stops the run before Step 0 with the script'"'"'s stderr: nothing is written to
GitHub and no Step 7 record is emitted.'
}

# --- the technical stage --------------------------------------------------------------

@test "a Feature that is not Defined stops with a pointer to /product:define-feature" {
  local t; t="$(cat "$STAGE")"
  contains "$t" '- **Exit 1** — not Defined. Stop, refine nothing, and post one comment on `<N>`:'
  contains "$t" 'Define it with
  /product:define-feature <F>, then run /development:refine-issue <N> again.`'
}

@test "the stage reads the definition through development's own copy, at the default branch" {
  local t; t="$(cat "$STAGE")"
  contains "$t" '"<skill-base-dir>/../../scripts/product/feature-defined.zsh" --repo-dir "$REPO_ROOT" --issue <F>'
  contains "$t" 'git -C "$REPO_ROOT" show "origin/HEAD:<path>"'
  lacks "$t" 'product/scripts/feature-defined.zsh'
  # the path it names resolves, from the skill's base directory, to the copy
  [ -x "$REPO_ROOT/development/skills/refine-issue/../../scripts/product/feature-defined.zsh" ]
}

@test "an intent question sets needs-definition with a comment naming what is missing" {
  local t; t="$(cat "$STAGE")"
  contains "$t" '- an entry of kind `intent`, or one with the reason `unrequested-scope`,
    takes **stop 1** below'
  contains "$t" 'gh issue edit <F> --add-label needs-definition'
  contains "$t" 'The comment begins `technical stage: the definition of #<F> is missing`, then
lists each `intent` or `unrequested-scope` entry as one bullet'
}

@test "an implementation question is decided and recorded, and nothing is relayed" {
  local t; t="$(cat "$STAGE")"
  contains "$t" '- an `implementation` entry in `auto` is taken, and recorded under
    **Decisions taken**;'
  contains "$t" 'No `intent` or `gap` answer is auto-accepted on this stage, at any confidence.'
  contains "$t" 'A chained run never returns `questions-pending`'
}

@test "a gap is filed for the architect and the story stops naming it" {
  contains "$(cat "$STAGE")" 'Then post one comment on `<N>` that begins `technical stage: a gap stops this
story`'
}

@test "a Feature that fits one story keeps its issue; a larger one becomes an epic" {
  local t; t="$(cat "$STAGE")"
  contains "$t" '- **A Feature that fits one story keeps its issue.**'
  contains "$t" 'so the children become native sub-issues of `<F>`, each a `feature-story`.'
}

@test "the stage records both stops as parked needs-decision" {
  contains "$(cat "$STAGE")" 'Both stops emit Step 7'"'"'s record as `parked` with the park type
`needs-decision`'
}

@test "the technical stage puts no question to anyone (no ask-pattern line)" {
  run grep -i -E 'AskUserQuestion|ask the human|ask once|halt and ask|ask whether|offer to' "$STAGE"
  [ "$status" -eq 1 ]
}

# --- the refiner ----------------------------------------------------------------------

@test "the refiner takes the definition and traces every story criterion to an AC" {
  local r; r="$(cat "$REFINER")"
  contains "$r" '## The technical stage — a Defined Feature (#3601)'
  contains "$r" '- **Every story criterion traces to a definition criterion.**'
  contains "$r" 'copy `personas`, and `use_case`'"'"'s `actor` and `goal`,
  from `definition.block` into `proposed_story_spec` as they stand, and draft
  `use_case.data_sketch` from the definition'"'"'s `scenario`'
  contains "$r" 'without `definition` in the input, emit none of the
  three.'
}

# --- the gate -------------------------------------------------------------------------

@test "story-readiness classifies the path first and leaves bug and legacy as they were" {
  local g; g="$(cat "$GATE")"
  contains "$g" '## Typed issues — the technical stage'"'"'s gate (#3601)'
  contains "$g" '- **`legacy` or `bug`** — nothing in this section applies. Judge the
  story exactly as the rest of this file says: a `type:bug`
  story gets the verdict the same story would get with no type label.'
}

@test "story-readiness rejects a stale definition hash" {
  contains "$(cat "$GATE")" '- **Stale.** The story'"'"'s `story-spec/v1` block is absent, carries no
  `definition`, or its `definition.path` or `definition.sha256` differs from the
  check'"'"'s.'
}

@test "story-readiness rejects an untraced story criterion and an unimplemented definition criterion" {
  local g; g="$(cat "$GATE")"
  contains "$g" '- **A story criterion with no trace.**'
  contains "$g" '- **A definition criterion no story implements.**'
  contains "$g" 'judge four things more under **check 4**,
each a contradiction that names what it found:'
}

@test "story-readiness checks Defined through development's copy and points a not-Defined Feature home" {
  local g; g="$(cat "$GATE")"
  contains "$g" '(`development/*/scripts/product/feature-defined.zsh`, working-tree copy
`development/scripts/product/feature-defined.zsh`)'
  contains "$g" 'points at `/product:define-feature <F>`'
}

@test "the gate's working-tree copy of issue-path.zsh exists" {
  [ -f "$REPO_ROOT/development/skills/refine-issue/scripts/issue-path.zsh" ]
}

@test "the gate's typed section sits before its checks" {
  local typed checks
  typed="$(grep -n '^## Typed issues — the technical stage' "$GATE" | cut -d: -f1)"
  checks="$(grep -n '^## The readiness checks$' "$GATE" | cut -d: -f1)"
  [ "$typed" -lt "$checks" ]
}

# --- the contracts --------------------------------------------------------------------

@test "ARCHITECTURE.md's Issue types section states the bug behaviour" {
  local sec
  sec="$(awk '/^## Issue types \(#3619\)$/ { f = 1; next } f && /^## / { exit } f' "$ARCH")"
  contains "$sec" 'An issue labelled `type:bug` is reported by `issue-path.zsh` as `bug`, takes
today'\''s attended refine-issue flow unchanged, and is judged by story-readiness
exactly as a `legacy` story: its `bug-spec/v1` is its definition.'
  contains "$sec" '**The refinement path an issue takes (#3601).**'
}

@test "the story-spec contract gains the optional definition, components and mockup fields" {
  local sec
  sec="$(awk '/^## Story-spec contract/ { f = 1; next } f && /^## / { exit } f' "$ARCH")"
  contains "$sec" '| `definition` | object | **Optional (#3601)** — written only on the technical stage'
  contains "$sec" '| `components` | string[] | **Optional (#3601)**'
  contains "$sec" '| `mockup` | object \| null | **Optional (#3601)**'
}

@test "resolve-issue runs no technical stage: none of its files names its script or its reference" {
  run grep -rl -e 'issue-path.zsh' -e 'technical-stage.md' "$REPO_ROOT/development/skills/resolve-issue"
  [ "$status" -eq 1 ]
}

# --- every load-bearing rule sentence, pinned -----------------------------------------

# flat <file> — the file's text on one line, runs of whitespace squeezed to one space
flat() { tr '\n' ' ' < "$1" | tr -s ' '; }

@test "the technical stage's rule sentences are pinned" {
  local t n; t="$(flat "$STAGE")"
  for n in \
    'A story a split filed under the Feature in the Feature'"'"'s own repo is one of these: it carries no type label of its own, and it never needs a definition of its own. One filed in another repo is `legacy` there, as `issue-path.zsh` follows no parent in another repository.' \
    'A chained run returns `stopped` with that text as its reason.' \
    'A chained run returns `stopped` with the reason `technical stage tooling stop: <stderr>`.' \
    'Every stop in this section runs before any refinement, so it emits no Step 7 record, as an environment stop does.' \
    'Every `issue-refiner` call carries `definition`: `{feature: <F>, path, sha256, block}`' \
    'otherwise an entry of kind `gap` takes **stop 2** below.' \
    'An epic walk writes a typed child back in phase A, never in the batch.' \
    'once `ROUNDS` is at or past 3, the run stops with the reason "no convergence within the round cap".' \
    'Each child'"'"'s body names the definition criteria (`AC-<n>`) it implements.' \
    '`/product:define-feature <F> --reason "<the comment>"` reopens the definition from it.' \
    'When `<N>` is not `<F>`, also post one line on `<N>`: `technical stage: sent back to the product stage, see #<F>`.' \
    'A chained run returns `stopped` with the reason `needs-definition: <the questions, joined by "; ">`.' \
    'A chained run returns `stopped` with the reason `architecture gap: <the questions, joined by "; ">`.' \
    'This holds over *Chained refinement mode* step 10, which records its other stops `deferred`.' \
    '`use_case` takes the definition'"'"'s `actor` and `goal` as they stand and a `data_sketch` the refiner drafts from its `scenario`' \
    'Step 1'"'"'s stamp reuse and Step 4'"'"'s stamp run as written: the stamp'"'"'s key holds the Feature'"'"'s Defined `sha256` (ARCHITECTURE.md, *Readiness stamp contract*), so a re-defined Feature is a miss and the gate runs.' \
    'On a `feature-story`, a Step 1 stamp hit is a miss and the gate is spawned: its coverage check reads the Feature'"'"'s other stories, which no key covers.' \
    'Where Step 2 would put a question to the human, present the parked exit or relay questions as they are, the stage stops instead: a size stop whose split names no children (a `null` `proposed_split`, or a child with an empty `files`), a `file-split-children.zsh` exit 3, a second `split-refiner-questions.zsh` exit 2, and the round cap.' \
    'What Step 3 already wrote back stays, and Step 6'"'"'s trail is then posted too.' \
    'git -C "$REPO_ROOT" fetch --quiet origin' \
    'A failed fetch is the exit-3 stop below, never a `missing` verdict.' \
    'Every chained `stopped` this file returns passes its reason through a file written with the Write tool, as `--reason "$(< <file>)"`, never typed into the command' \
    'The approval prompt, the all-auto check, the typed parked exit and the epic walk'"'"'s batch approval do not run.' \
    'a draft it does not stop is written back at once: Steps 2.5 and 3, then Steps 4 to 6.' \
    'Stop, write nothing to GitHub, and report the script'"'"'s stderr.' \
    'No label changes. A chained run returns `stopped` with that text as its reason.' \
    'Each posts one comment on `<N>`, `technical stage: stopped, <reason>`, changes no label and records Step 7 as `parked` with `deferred`; a chained run returns `stopped` with that reason.' \
    'A size stop on one takes the stop above, with the reason `a feature-story stops the size check, re-split it at Feature #<F>`.' \
    'its question and, when present, the turn'"'"'s `proposed_doc_change` for that question' \
    'maps each story criterion'"'"'s 0-based index in `acceptance_criteria`, as a string, to the `AC-<n>` it implements.'; do
    contains "$t" "$n"
  done
}

@test "the conductor's classification rule sentences are pinned" {
  local s n; s="$(flat "$SKILL")"
  for n in \
    'It prints `{path, feature}`.' \
    'A chained run then returns `stopped` with the reason `issue-path tooling stop: <stderr>`.' \
    'It passes that reason through a file, as *Chained refinement mode* step 2 does.' \
    'Exit 2 is your own malformed call: fix it and re-run once.'; do
    contains "$s" "$n"
  done
}

@test "the refiner's technical-stage rule sentences are pinned" {
  local r n; r="$(flat "$REFINER")"
  for n in \
    'Never add a behaviour the definition does not state; a story that needs one asks it as an `intent` question.' \
    'A story kept as the Feature'"'"'s one story implements every `AC-<n>`.' \
    'A criterion you cannot trace is not drafted: ask the missing piece as an `intent` question instead.' \
    'A `non_functional` target the story must meet is stated inside the criterion of the `AC-<n>` it bounds and traced to that `AC-<n>`; it is never a criterion of its own and never an `intent` question.' \
    'Without `definition`, none of this applies and nothing above changes.' \
    'What the Feature should do, for whom, and what is out of it is `intent`' \
    'A "how" no linked document or family default answers is `gap`, with its `proposed_doc_change`: the conductor stops on it, whatever its confidence.' \
    'Everything else is `implementation`: decide it, with a `recommended_answer` and a `rationale`.' \
    '`definition` (`{path, sha256, criteria}`: `path` and `sha256` copied from the input, `criteria` mapping each criterion'"'"'s 0-based index, as a string, to its `AC-<n>`)' \
    'no gap is answered on this stage, so no draft carries a `Record in …` criterion, and a consequence you derive that implements no `AC-<n>` is an `intent` question, never a criterion.' \
    'No human turn ever arrives on this stage, so a `UI/UX:` or `Consistency:` objection is settled by `definition.block` alone.' \
    'A condition or settled choice that one of its `acceptance_criteria` speaks to is addressed: report it `resolved: true`, the note naming that `AC-<n>`.' \
    'One that an entry of its `out_of_scope` names is waived: report it `resolved: true`, that entry copied verbatim as the note.' \
    'Only one the definition is silent on is an `intent` question' \
    'Whenever you return `proposed_split` on this stage, each child'"'"'s `body` names the `AC-<n>` it implements, and the children together implement every `AC-<n>`.'; do
    contains "$r" "$n"
  done
}

@test "the gate's technical-stage rule sentences are pinned" {
  local g n; g="$(flat "$GATE")"
  for n in \
    'It is that same verdict, which lists this stop among its outcomes.' \
    'or no copy of either script, and equally a tooling stop of *Typed issues* (above): return no `READY` verdict.' \
    'plugins/cache/*/development/*/skills/refine-issue/scripts/issue-path.zsh(N.nOn[1])' \
    'its working-tree copy at `development/skills/refine-issue/scripts/issue-path.zsh` serves instead.' \
    'Run `zsh <resolved path> --repo <owner/name> --issue <N> --json`; it prints `{path, feature}`.' \
    '**Exit 2** is first your own malformed call: fix it and re-run once.' \
    '3, a second 2, or no copy anywhere** — return the verdict *Decide from the target architecture first* gives for its *Any other outcome*, `tooling_stop` included, with this script'"'"'s stderr as the reason.' \
    '`git -C <target repo root> fetch --quiet origin`. A failed fetch is run once more, since a gate running in parallel on the same checkout may have updated the same ref first; only a second failure is handled as `issue-path.zsh`'"'"'s exit 3 above.' \
    'An **absent** block never fails this check, except on the technical stage (*Typed issues*, **Stale**).' \
    'The one exception is a story on the technical stage (*Typed issues*, **Stale**).' \
    'every `AC-<n>` of the definition must be a `definition.criteria` value of its own block.' \
    'read every native sub-issue of `<F>`, open or closed, that carries no `type:` label of its own and no `epic` label' \
    'An `AC-<n>` none of them maps fails.' \
    'The question: run `/development:refine-issue <N>` again.' \
    'It reads the default branch, never the working tree.' \
    '**Exit 1** means the Feature is not Defined: check 1 fails' \
    'Exit 2 and exit 3 are handled as `issue-path.zsh`'"'"'s above.' \
    'An `acceptance_criteria` entry whose 0-based index has no `definition.criteria` key, or whose `AC-<n>` the definition does not have.' \
    'While an open one of them carries no `definition`, or one whose `definition.sha256` differs from the check'"'"'s, the Feature is still being refined, and this one check is not judged: say so in `summary`, and fail nothing on it. Nor is it judged when one of them, open or closed, is in another repository: that story is refined as `legacy` and carries no `definition`.' \
    'Otherwise take the `definition.criteria` values of each one'"'"'s block, a closed story'"'"'s as it stands.' \
    'a story criterion that traces to an `AC-<n>` counts as testable for check 1, the persona-reference advisories are not raised, and a `use_case` and `personas` copied from the definition are never a contradiction.' \
    'Every other check stands as written, check 5 included.' \
    'Your proposed `story_spec` keeps the block'"'"'s `definition`, `components`, `mockup` and `protection` as they stand.'; do
    contains "$g" "$n"
  done
}

@test "the story-spec contract keeps the new fields additive" {
  contains "$(flat "$ARCH")" 'The three #3601 fields are additive: a consumer that ignores them stays correct, so `resolve-issue` and its scripts read the block as before.'
}
