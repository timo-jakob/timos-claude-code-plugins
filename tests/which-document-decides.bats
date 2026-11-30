#!/usr/bin/env bats
#
# Which document decides an `implementation` question (#3354, a child of
# #3198). ARCHITECTURE.md's *Decision rights* section gains the subsection
# *Which document decides*: a repo's target architecture decides ahead of the
# family's positions, wherever the lookup finds it, and only the lookup's
# exit 3 means there is none. The Decisions-taken record cites a clause by id
# and by where it was read.
#
# Three consumers apply it — the issue refiner, the readiness gate and the
# resolve-issue conductor's ask-branch inventory. They are model-read prose,
# so most pins here are prose pins: each holds one rule, one command or one
# stop behaviour in place. The fixture tests run the two commands the
# consumers name against invented throwaway repos built in setup().
#
# ANCHOR FORM: headings and quoted text only, never `path:line`.

bats_require_minimum_version 1.5.0

load assertions

setup() {
  # a git hook or `rebase --exec` exports these, and `git -C` does not override
  # them: the fixture repo's init/add would land in the REAL index
  unset GIT_DIR GIT_WORK_TREE GIT_COMMON_DIR GIT_INDEX_FILE
  # scripts that annotate under Actions would change stderr on CI only
  unset GITHUB_ACTIONS
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  ARCH="$REPO_ROOT/ARCHITECTURE.md"
  REFINER="$REPO_ROOT/development/agents/issue-refiner.md"
  GATE="$REPO_ROOT/development/agents/story-readiness.md"
  ASK="$REPO_ROOT/development/skills/resolve-issue/reference/ask-branches.md"
  SKILL="$REPO_ROOT/development/skills/resolve-issue/SKILL.md"
  CACHE="$REPO_ROOT/development/skills/resolve-issue/reference/readiness-cache.md"
  CKPT="$REPO_ROOT/development/skills/resolve-issue/reference/checkpoint.md"
  LOOKUP="$REPO_ROOT/development/scripts/reference-docs/resolve-reference-doc.zsh"
  VALIDATOR="$REPO_ROOT/development/scripts/reference-docs/validate-target-architecture.zsh"
  LINK='[*Which document decides*](https://github.com/timo-jakob/timos-claude-code-plugins/blob/main/ARCHITECTURE.md#which-document-decides)'
  RULE2='the target-architecture clause decides'
}

collapse() {
  tr -s '[:space:]' ' ' | sed 's/[[:space:]]*$//'
}

# subsection <title> — the lines of one ### subsection of *Decision rights*,
# from its heading to the next ### or ## heading. awk reads the file itself, so
# an early stop never races a producer (tests/early-exit-reader-guard.bats).
subsection() {
  awk -v h="### $1" '
    /^## / { in_sec = ($0 ~ /^## Decision rights/) }
    /^##/ { on = (in_sec && $0 == h); next }
    on { print }' "$ARCH"
}

# decides — the new subsection, joined onto one line
decides() {
  subsection 'Which document decides' | collapse
}

# below_table — the paragraph that directly follows the Decisions-taken
# record's field table: the first non-blank lines after its last row, up to
# the next blank line
below_table() {
  awk '
    /^## / { in_sec = ($0 ~ /^## Decision rights/) }
    /^##/ { on = (in_sec && $0 == "### The Decisions-taken record"); next }
    !on { next }
    /^\|/ { rows = 1; next }
    rows && /^$/ && !started { next }
    rows && /^$/ { exit }
    rows { started = 1; print }' "$ARCH"
}

flat() {
  tr -s '[:space:]' ' ' < "$1"
}

# outcome <file> <bullet head> — the one outcome bullet of a consumer's
# target-architecture section whose line starts with "- **<head>", up to the
# next bullet, blank line or heading, joined onto one line
outcome() {
  awk -v head="- **$2" '
    index($0, head) == 1 { on = 1; print; next }
    on && (/^- / || /^$/ || /^#/) { exit }
    on { print }' "$1" | collapse
}

g() {
  git -c user.name="Fixture Author" -c user.email=fixture@example.invalid \
    -c commit.gpgsign=false -c core.hooksPath=/dev/null -c init.defaultBranch=main "$@"
}

# --- the subsection's place --------------------------------------------------

@test "the subsection sits inside Decision rights, after The tie-break and before The Decisions-taken record" {
  local order
  order="$(awk '
    /^## / { in_sec = ($0 ~ /^## Decision rights/) }
    in_sec && /^### / { print }' "$ARCH")"
  [ "$order" = "$(printf '%s\n' '### The three question kinds' '### The tie-break' '### Which document decides' '### The Decisions-taken record')" ]
  [ "$(grep -cx '### Which document decides' "$ARCH")" -eq 1 ]
}

@test "the subsection links pillar 2 in the repo-root form" {
  contains "$(decides)" '[Never asks "how"](docs/explanation/philosophy.md#pillar-2)'
}

# --- the three rules ---------------------------------------------------------

@test "rule 1: active clauses at the pinned version, then the family's positions, then established practice" {
  contains "$(decides)" "1. **The order.** An \`implementation\` question is decided from the target architecture's active clauses, read at the pinned version when the file is linked, then from the family's positions, then from established practice."
}

@test "rule 2: the target-architecture clause decides, and a difference is never a gap" {
  contains "$(decides)" "2. **A difference is not a gap.** Where a target-architecture clause and a family position differ, $RULE2, and that difference is never a \`gap\`."
}

@test "rule 3: a gap is silence across both, or a contradiction inside the target architecture" {
  contains "$(decides)" '3. **What a gap is then.** A `gap` is silence across the target architecture and the positions, or a contradiction inside the target architecture.'
}

@test "the rules change the question-kinds table only by adding the target architecture and by rule 2" {
  local d
  d="$(decides)"
  contains "$d" 'These rules change *The three question kinds* above in two ways only: the target architecture joins the documents its `gap` row names, and rule 2 takes one difference out of that row'"'"'s contradictions.'
  contains "$d" 'Everything else in the row stands: the requirements, the persona registry, the condition that established practice does not settle the question, and a contradiction between any other two of those documents.'
}

@test "a retired clause decides nothing and is never cited" {
  contains "$(decides)" 'A retired clause decides nothing and is never cited.'
}

@test "the subsection records that a target architecture decides wherever the lookup finds it" {
  contains "$(decides)" "A target architecture decides wherever the lookup finds it: its clauses come ahead of the family's positions whether the file is the repo's own or one in a linked docs repository. Only a repo with no target architecture, the lookup's exit 3, decides exactly as before."
}

@test "the subsection records exit 3 as the only no-target-architecture outcome and every other one as a clean stop" {
  contains "$(decides)" "Only the lookup's exit 3 means the repo has no target architecture. Every other outcome that is not a found, valid file is a clean stop that repeats the script's stderr and is never read as \"no target architecture\": the lookup's exits 1, 2, 4, 5 and 6, and the validator's exits 1 and 2."
}

@test "the subsection names the two commands, its three consumers and this suite" {
  local d
  d="$(decides)"
  contains "$d" '**How a consumer finds the file.** Before it sorts a question by kind or decides an `implementation` question, a consumer runs `resolve-reference-doc.zsh docs/architecture/target-architecture.md`'
  contains "$d" 'and, on its exit 0, `validate-target-architecture.zsh` on the `path` the lookup printed'
  contains "$d" '(`development/agents/issue-refiner.md`)'
  contains "$d" '(`development/agents/story-readiness.md`)'
  contains "$d" '(`development/skills/resolve-issue/reference/ask-branches.md`)'
  contains "$d" '`tests/which-document-decides.bats` pins both.'
  [ -f "$BATS_TEST_FILENAME" ]
}

# --- the evidence form -------------------------------------------------------

@test "the paragraph directly below the record's table gives both evidence forms" {
  local p
  p="$(below_table | collapse)"
  [ -n "$p" ]
  starts_with "$p" 'A decision that rests on a target-architecture clause'
  contains "$p" "A decision that rests on a target-architecture clause names the clause id and where the clause was read, and never quotes the clause's text:"
  contains "$p" '`<clause id> (<submodule path> @ <short sha>)` for a file in a linked docs repository'
  contains "$p" '`<clause id> (docs/architecture/target-architecture.md)` for the repo'"'"'s own file, which has no pinned commit.'
}

@test "the record's evidence row is unchanged" {
  contains "$(subsection 'The Decisions-taken record')" '| evidence | The position, requirement or established practice the choice rests on, cited by its section or file. |'
}

# --- the three consumers -----------------------------------------------------

@test "each consumer links the subsection and names both commands" {
  local f t
  for f in "$REFINER" "$GATE" "$ASK"; do
    t="$(flat "$f")"
    contains "$t" "$LINK"
    contains "$t" '`resolve-reference-doc.zsh docs/architecture/target-architecture.md`'
    contains "$t" '`validate-target-architecture.zsh` on the `path`'
  done
}

@test "each consumer states when it runs the lookup, and runs the validator only on the lookup's exit 0" {
  local t
  t="$(flat "$REFINER")"
  contains "$t" 'Before you sort any open question by kind, run `resolve-reference-doc.zsh docs/architecture/target-architecture.md`'
  contains "$t" 'On its exit 0, run `validate-target-architecture.zsh` on the `path` it printed.'
  t="$(flat "$GATE")"
  contains "$t" 'Before you sort what the story leaves open by kind (above), run `resolve-reference-doc.zsh docs/architecture/target-architecture.md`'
  contains "$t" 'On its exit 0, run `validate-target-architecture.zsh` on the `path` it printed.'
  t="$(flat "$ASK")"
  contains "$t" 'Once per run, after §1 has readied the submodules and before §2 implements, the conductor runs `resolve-reference-doc.zsh docs/architecture/target-architecture.md` from the repo root and, on its exit 0, `validate-target-architecture.zsh` on the `path` the lookup printed.'
  contains "$t" 'It holds for every `implementation` question the run decides from then on, the defaults named below included.'
}

@test "the conductor's step 1 points at the lookup's section, and that section exists" {
  contains "$(cat "$SKILL")" '**Then look up the repo'"'"'s target architecture (#3354)**, once per run, before §2 implements:
see `reference/ask-branches.md` § Which document decides (#3354)'
  [ "$(grep -cx '## Which document decides (#3354)' "$ASK")" -eq 1 ]
  contains "$(flat "$SKILL")" 'Then run §1'"'"'s target-architecture lookup (#3354), which the skip of §1 does not leave out.'
  contains "$(flat "$CKPT")" 'The skip of §1 does not leave out its target-architecture lookup (#3354): run it right after `init-submodules.zsh`.'
  contains "$(flat "$REPO_ROOT/development/skills/resolve-issue/reference/escalation.md")" 'The skip of §1 leaves out neither its `init-submodules.zsh` (#3080) nor its target-architecture lookup (#3354): it runs both on that checkout, in that order, before the fix pass.'
  contains "$(flat "$ASK")" 'A resumed run is a run of its own: it skips §1 but runs this lookup again, right after its `init-submodules.zsh` re-run. Its stop keeps the branch the stopped run pushed, pushes nothing new and records the run `failed`.'
}

@test "the two agents spell the lookup call and resolve the validator from the plugin cache" {
  local f t
  for f in "$REFINER" "$GATE"; do
    t="$(flat "$f")"
    contains "$t" 'zsh <resolved path> --repo-dir <target repo root> docs/architecture/target-architecture.md'
    contains "$t" 'plugins/cache/*/development/*/scripts/reference-docs/validate-target-architecture.zsh(N.nOn[1])'
    contains "$t" 'its working-tree copy at `development/scripts/reference-docs/validate-target-architecture.zsh` serves instead.'
  done
  [ -x "$VALIDATOR" ]
}

@test "the conductor names where both scripts ship" {
  contains "$(flat "$ASK")" 'Both ship in this plugin, at `<skill-base-dir>/../../scripts/reference-docs/`.'
  [ -x "$LOOKUP" ]
  [ -x "$VALIDATOR" ]
}

@test "each consumer names exit 3 as the only no-target-architecture outcome" {
  contains "$(outcome "$REFINER" "The lookup's exit 3**")" 'Only exit 3 means there is no target architecture.'
  contains "$(outcome "$GATE" "The lookup's exit 3**")" 'Only exit 3 means there is no target architecture.'
  contains "$(flat "$ASK")" "On the lookup's exit 3, the only outcome that means the repo has no target architecture, the run decides exactly as before."
}

@test "each consumer's other outcomes cover the lookup's exits 1, 2, 4, 5 and 6 and the validator's 1 and 2" {
  local b
  for f in "$REFINER" "$GATE"; do
    b="$(outcome "$f" 'Any other outcome**')"
    contains "$b" "the lookup's exit 1, 2, 4, 5 or 6, the validator's exit 1 or 2, or no copy of either script"
    contains "$b" 'Never read the outcome as "no target architecture".'
  done
  contains "$(flat "$ASK")" "On any other outcome, the lookup's exit 1, 2, 4, 5 or 6 or the validator's exit 1 or 2, the run ends as a clean stop"
}

@test "the issue refiner's stop: an unresolved objection repeating stderr, and no implementation question that turn" {
  local b
  b="$(outcome "$REFINER" 'Any other outcome**')"
  contains "$b" "report an unresolved objection, a \`resolved_objections\` entry with \`resolved: false\` whose \`note\` repeats the script's stderr (or says the script was not found)"
  contains "$b" 'decide no `implementation` question this turn.'
  contains "$b" 'Word the entry'"'"'s `objection` in one fixed form, so the same failure yields the same string on every turn: `Target architecture: <script> exit <n>: <the first line of its stderr>`, or `Target architecture: <script> not found`.'
  contains "$b" 'Append it per the new-blocker rule in the output section, unless that exact string already arrives in your input `objections`'
  contains "$b" 'A `recommendations` entry carries the fix line the script printed on stderr.'
  contains "$(flat "$REFINER")" 'An input `Target architecture:` objection that this turn does not raise again, because the lookup exited 3 or both scripts exited 0, is reported `resolved: true` with a note saying which.'
}

@test "the issue refiner never names a linked target architecture as a gap's target" {
  local t
  t="$(flat "$REFINER")"
  contains "$t" 'it is a target only when its lookup found it as the repo'"'"'s own file, and the `wording` is then a clause, landed with the file'"'"'s `target-architecture/v1` block regenerated'
  contains "$t" 'A linked target architecture is never a target: route what it should say in a `recommendations` entry to the docs repository its lookup named in `submodule`;'
}

@test "the readiness gate's stop: no READY verdict, its reason repeating stderr" {
  local b
  b="$(outcome "$GATE" 'Any other outcome**')"
  contains "$b" 'return no `READY` verdict.'
  contains "$b" 'The verdict is `NEEDS_REFINEMENT` with `acceptance_testable` `false`'
  contains "$b" "its reason repeats the script's stderr"
  contains "$b" 'An exit 2 is first your own malformed call: fix it and re-run once, and only a second 2 is this outcome.'
  contains "$b" 'Add `"tooling_stop": true` to this verdict'"'"'s JSON, and to no other verdict:'
  contains "$b" 'so the caller neither stamps the verdict nor sends the story to refinement.'
  b="$(flat "$CACHE")"
  contains "$b" '**A tooling stop is never stamped (#3354).** A verdict that carries `tooling_stop: true` is the gate'"'"'s own target-architecture lookup failing'
  contains "$b" 'Write no stamp for it, so the next run gates the story fresh. Post no label and no comment, and start no chained refinement: relay its `summary`, emit the run'"'"'s record as `failed` and stop.'
  contains "$b" 'At E1b one such verdict stops the epic run the same way, and no child is labelled for it.'
  contains "$b" 'A cached verdict that carries `tooling_stop: true` is never a hit: gate that story fresh, as a miss.'
  contains "$b" 'Before `check`, at step 0b and at E1b alike, make the work tree'"'"'s submodules ready: run `"<skill-base-dir>/scripts/init-submodules.zsh" --repo-dir .` (#3080).'
  contains "$b" 'Its exit 3 is the environment error step 1 names: report it, emit the run'"'"'s record as `failed` and stop.'
  b="$(flat "$REPO_ROOT/development/skills/refine-issue/SKILL.md")"
  contains "$b" 'Never stamp it, never take its `refinement_questions` as objections and never loop back on it: relay its `summary` to the human, change no label and end this issue'"'"'s flow.'
  contains "$b" 'A stamp hit that carries it is a miss: spawn the gate.'
  contains "$b" 'A re-gate verdict carrying `tooling_stop: true` ends here, as Step 1'"'"'s *A tooling stop is no diagnosis* says: it is not stamped and Step 5 does not run.'
  contains "$(flat "$SKILL")" 'A verdict carrying `tooling_stop: true` is no refinement case: it ends as that reference'"'"'s *Stamping a fresh verdict* says (#3354).'
}

@test "refine-issue's chained and follow-up runs end a tooling stop in their own sections (#3416)" {
  local ri s
  ri="$REPO_ROOT/development/skills/refine-issue/SKILL.md"
  # the chained endings and the step-10 exception sit in *Chained refinement mode*
  s="$(awk '/^## / { on = (index($0, "## Chained refinement mode") == 1) } on' "$ri" | collapse)"
  contains "$s" '**A tooling stop at Step 1 (#3416):** when a first dispatch'"'"'s Step 1 verdict carries `tooling_stop: true`, the run returns `stopped` through `chain-result.zsh emit --issue <N> --outcome stopped --reason "target-architecture tooling stop: <the verdict'"'"'s summary>"`. It spawns no refiner and writes nothing to GitHub: no stamp, no label change, no comment.'
  # the summary reaches emit from a file, so no shell expands it, at either stop
  contains "$s" 'The summary is never typed into the command, here or at the re-gate stop (step 7): save the whole reason to `<scratch_dir>/refine-<N>-stop-reason.txt` with the Write tool and pass it as `--reason "$(< <scratch_dir>/refine-<N>-stop-reason.txt)"`, so no shell expands a backtick or a `$` in it.'
  contains "$s" '**A tooling stop at the re-gate (#3416):** when Step 4'"'"'s re-gate verdict carries `tooling_stop: true`, the run returns `stopped` through `chain-result.zsh emit`, with the reason `target-architecture tooling stop at the re-gate, after the rewrite was written back: <the verdict'"'"'s summary>`. What Step 3 wrote stays: the rewritten body, the `story-spec` block, the test-case issues and the `blockedBy` edges. The verdict is not stamped, Steps 5 and 6 do not run, and the run never loops back to Step 2.'
  contains "$s" 'A target-architecture tooling stop is a third exception, at Step 1 (step 2 above) or at Step 4'"'"'s re-gate (step 7 above): its `stopped` emits no Step 7 record either, and `STATE_OUTCOME` stays empty (#3416).'
  # the follow-up endings sit in *Unattended follow-up mode*, the Step 1 one in its list of answers
  s="$(awk '/^## / { on = (index($0, "## Unattended follow-up mode") == 1) } on' "$ri" | collapse)"
  contains "$s" 'is not refined: stop, writing nothing; - Step 1'"'"'s tooling stop, a verdict carrying `tooling_stop: true` (#3416) — report its `summary` to the calling run and write nothing: no refine-auto note, no label change, no record. The label stays and the calling run goes on; - Step 1'"'"'s shortcut'
  contains "$s" '**A tooling stop at Step 4'"'"'s re-gate (#3416)** is the one ending after a write-back that posts no note: the run reports the verdict'"'"'s `summary` and that the rewrite is already written back. It posts no refine-auto note, stamps nothing, changes no label, posts no Step 6 trail and emits no record. A later unattended run is therefore not refused `already-attempted`, and its Step 1 judges the rewritten body.'
  # Step 1 and Step 4 point at both sections
  s="$(flat "$ri")"
  contains "$s" 'A stamp hit that carries it is a miss: spawn the gate. A chained run and `--follow-up` mode have no human to relay to: they end a tooling stop, at Step 1 or at Step 4'"'"'s re-gate, as *Chained refinement mode* and *Unattended follow-up mode* say (#3416).'
  contains "$s" 'it is not stamped and Step 5 does not run. A chained run and `--follow-up` mode end it as their own sections say (#3416).'
}

@test "the conductor's stop: a clean stop that relays stderr and opens no PR" {
  local t
  t="$(flat "$ASK")"
  contains "$t" "the run ends as a clean stop that relays the script's stderr: it implements nothing, opens no PR and records the run \`failed\`;"
  contains "$t" 'a step of a human-started chain writes verdict `stopped`, cause `tooling`.'
  contains "$t" 'That stop is a plain one: it writes no #2579 `clean-stop.zsh` marker.'
  contains "$t" 'and the section that follows, this file states no rule of its own.'
}

@test "a found, valid file decides in both agents" {
  contains "$(outcome "$REFINER" "The lookup's exit 0 and the validator's exit 0**")" 'decide with the target architecture as that section says'
  contains "$(outcome "$GATE" "The lookup's exit 0 and the validator's exit 0**")" 'sort and judge with the target architecture as that section says.'
}

@test "no consumer restates the subsection's rules" {
  local f t
  for f in "$REFINER" "$GATE" "$ASK"; do
    t="$(flat "$f")"
    lacks "$t" 'then from the family'"'"'s positions, then from established practice'
    lacks "$t" 'that difference is never a `gap`'
    lacks "$t" 'or a contradiction inside the target architecture'
    lacks "$t" 'A retired clause decides nothing'
    contains "$t" 'not restate'
  done
}

# --- the sweep ---------------------------------------------------------------

@test "no file under development/ states rule 2 in its own words" {
  local rc
  # positive control: the needle occurs exactly once, in the subsection
  [ "$(grep -cF -- "$RULE2" "$ARCH")" -eq 1 ]
  contains "$(decides)" "$RULE2"
  run git -C "$REPO_ROOT" grep -n -i -F -e "$RULE2" -- development
  rc="$status"
  [ "$rc" -eq 1 ] || { printf 'rule 2 restated under development/ (git grep exit %s):\n%s\n' "$rc" "$output" >&2; return 1; }
  # the sweep sees the tree: development/ holds tracked files
  [ "$(git -C "$REPO_ROOT" ls-files -- development | grep -c .)" -gt 0 ]
}

# --- the commands, run as the consumers spell them --------------------------

@test "the lookup answers own with no pinned commit, and the validator checks the path it printed" {
  local repo out path
  repo="$BATS_TEST_TMPDIR/own"
  mkdir -p "$repo/docs/architecture"
  g init -q "$repo"
  printf 'not a target architecture\n' > "$repo/docs/architecture/target-architecture.md"
  g -C "$repo" add -A
  g -C "$repo" commit -q -m fixture
  run -0 zsh "$LOOKUP" --repo-dir "$repo" docs/architecture/target-architecture.md
  out="$output"
  [ "$(jq -r '.origin' <<< "$out")" = "own" ]
  [ "$(jq -r '.pinned_commit' <<< "$out")" = "null" ]
  path="$(jq -r '.path' <<< "$out")"
  [ -f "$path" ]
  run -1 zsh "$VALIDATOR" "$path"
  contains "$output" 'target-architecture:'
}

@test "a repo with no target architecture is the lookup's exit 3, with nothing on stdout" {
  local repo
  repo="$BATS_TEST_TMPDIR/none"
  mkdir -p "$repo"
  g init -q "$repo"
  printf "x\n" > "$repo/README.md"
  g -C "$repo" add -A
  g -C "$repo" commit -q -m fixture
  run --separate-stderr -3 zsh "$LOOKUP" --repo-dir "$repo" docs/architecture/target-architecture.md
  [ -z "$output" ]
}
