#!/usr/bin/env bats
#
# development-opentofu's four agents and its review panel (issue #1161, child 3
# of epic #1158).
#
# The agents and the review skill ship no executable behaviour beyond the gate
# script (tests/opentofu-review-gate.bats), so their PROSE is the contract, and
# the clauses pinned here are the ones a later edit could drop with the rest of
# the suite green: the frontmatter each agent is dispatched by, the two routing
# names #1160's dispatcher already spells, the two-member panel, the three gate
# outcomes, and the whole-tree-read / changed-file-report split.
#
# Conventions inherited from tests/opentofu-dispatcher.bats: every haystack is
# SCOPED to the section that must carry the clause and asserted non-empty
# first, and needles are chosen so a negated clause cannot satisfy them.

bats_require_minimum_version 1.5.0

load assertions

setup() {
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  PLUGIN_DIR="$REPO_ROOT/development-opentofu"
  AGENTS="$PLUGIN_DIR/agents"
  SKILL="$PLUGIN_DIR/skills/review/SKILL.md"
  DISPATCHER="$PLUGIN_DIR/skills/maintenance/SKILL.md"
  [ -d "$AGENTS" ]
  [ -f "$SKILL" ]
  [ -f "$DISPATCHER" ]
}

# frontmatter value of key $2 in file $1 (first frontmatter block only)
fm() {
  awk -v k="$2" '
    NR == 1 && $0 == "---" { inside = 1; next }
    inside && $0 == "---" { exit }
    inside && index($0, k ": ") == 1 { print substr($0, length(k) + 3); exit }
  ' "$1"
}

# the SKILL.md section under the H2 whose title starts with $1, flattened
section() {
  sed -n "/^## $1/,/^## /p" "$SKILL" | tr -s '[:space:]' ' '
}

# an agent's section under the H2 $2, flattened
agent_section() {
  sed -n "/^## $2/,/^## /p" "$AGENTS/$1.md" | tr -s '[:space:]' ' '
}

@test "the agent set is exactly the four named files (#1161)" {
  local names
  names="$(cd "$AGENTS" && LC_ALL=C ls -A | LC_ALL=C sort | tr '\n' ' ')"
  [ "$names" = "opentofu-format-fixer.md opentofu-module-advisor.md opentofu-policy-triage.md opentofu-security-reviewer.md " ]
}

@test "every agent's frontmatter is valid and its name matches its filename (#1161)" {
  local f stem
  for f in "$AGENTS"/*.md; do
    stem="$(basename "$f" .md)"
    [ "$(head -1 "$f")" = "---" ]
    # a closing delimiter exists, so the frontmatter actually ends
    [ "$(sed -n '2,$p' "$f" | grep -c '^---$')" -ge 1 ]
    [ "$(fm "$f" name)" = "$stem" ] || { echo "name != filename in $f" >&2; return 1; }
    [ -n "$(fm "$f" description)" ]
    [ "$(fm "$f" model)" = "opus" ]
    [ -n "$(fm "$f" tools)" ]
    # and a body beyond the frontmatter
    [ "$(awk 'n >= 2 && NF { c++ } /^---$/ { n++ } END { print c + 0 }' "$f")" -gt 10 ]
  done
}

@test "the two reviewers are read-only — Read, Grep, Glob, no Bash (#1161)" {
  local a
  for a in opentofu-security-reviewer opentofu-module-advisor; do
    [ "$(fm "$AGENTS/$a.md" tools)" = "Read, Grep, Glob" ]
  done
}

@test "the fixer and the triage agent hold the tools their verify step needs (#1161)" {
  local a
  for a in opentofu-format-fixer opentofu-policy-triage; do
    [ "$(fm "$AGENTS/$a.md" tools)" = "Read, Edit, Bash, Grep" ]
  done
}

@test "the routed filenames equal #1160's dispatcher routing targets verbatim (#1161)" {
  # derived from the dispatcher's table, so the two stories' names can only
  # agree — which is what the filename criterion replaced a blockedBy edge with
  local routed a
  routed="$(sed -n 's/^| `[a-z_]*` | .* | `\([a-z-]*\)` |$/\1/p' "$DISPATCHER" | LC_ALL=C sort -u | tr '\n' ' ')"
  [ "$routed" = "opentofu-format-fixer opentofu-policy-triage opentofu-security-reviewer " ]
  for a in $routed; do
    [ -f "$AGENTS/$a.md" ]
  done
}

@test "no approver agent exists, by any name (#1161)" {
  [ -z "$(find "$AGENTS" -iname '*approver*')" ]
  run -1 grep -rli 'name: .*approver' "$AGENTS"
}

# --- the review skill ---------------------------------------------------------

@test "the review skill's frontmatter declares the command (#1161)" {
  [ "$(fm "$SKILL" name)" = "review" ]
  [ "$(fm "$SKILL" disable-model-invocation)" = "false" ]
  contains "$(fm "$SKILL" description)" 'two specialized parallel agents'
}

@test "the panel is exactly two agents, dispatched in parallel (#1161)" {
  local s rows
  s="$(section 'Step 2')"
  [ -n "$s" ]
  contains "$s" 'Dispatch two agents **in parallel**'
  rows="$(sed -n '/^## Step 2/,/^## /p' "$SKILL" | sed -n 's/^| [a-z]* | `\([a-z-]*\)` |$/\1/p' | tr '\n' ' ')"
  [ "$rows" = "opentofu-security-reviewer opentofu-module-advisor " ]
}

@test "the fixer and the triage agent are named as maintenance-routed non-members (#1161)" {
  local s
  s="$(section 'Step 2')"
  [ -n "$s" ]
  contains "$s" '`opentofu-format-fixer` and `opentofu-policy-triage` are **not** panel members'
  contains "$s" 'they are maintenance-routed'
  contains "$s" 'There is no approver dimension'
}

@test "the gate's three outcomes are stated distinctly (#1161)" {
  local s
  s="$(section 'Step 1')"
  [ -n "$s" ]
  # the gate is the script, invoked before anyone is dispatched
  contains "$s" 'scripts/tofu-review-gate.zsh" --repo <repo root>'
  [ -x "$PLUGIN_DIR/skills/review/scripts/tofu-review-gate.zsh" ]
  # 1. validate fails -> the round FAILS, detail to the sibling, findings untouched
  contains "$s" '**`tofu validate` FAILS → the round FAILS**'
  contains "$s" 'write the gate'"'"'s document to the sibling `<findings-path>.failed.json`, and write **nothing** to the findings path'
  # 2. registry unreachable -> DEGRADE, the round proceeds and can succeed
  contains "$s" '**`tofu init` cannot reach the provider registry → DEGRADE**'
  contains "$s" 'the round proceeds as a **source-only review** and can succeed'
  contains "$s" 'Report the gate'"'"'s `notes` to the caller'
  # 3. both pass -> full review
  contains "$s" '**Both pass → the FULL review**'
  # tflint absent degrades with a note, never fails
  contains "$s" '**`tflint` absent degrades with a note, never fails a round**'
  # its output is handed on as observed evidence
  contains "$s" 'its output is at `tflint.output_file`: pass that path to the agents'
  # an internal failure is a failed round, never a clean gate
  contains "$s" '**Exit `1` is an internal failure**'
  contains "$s" 'report its stderr and report the round as **failed**'
  contains "$s" '**Exit `2` is your own malformed invocation** — fix the command and re-run'
  contains "$s" 'Name the failing root module and the file its diagnostics point at'
  contains "$s" '`tofu` not being installed at all degrades the same way, with its own note'
  contains "$s" 'So does a `tflint` that is installed but could not run'
  contains "$s" 'A standalone run, which has no changed-file list, always runs the gate'
  contains "$s" 'and put them in the agents'"'"' prompt'
  contains "$s" 'never read an empty stdout as a clean gate'
  # an empty repository is not applicable, not a clean review of nothing
  contains "$s" 'report the round **not applicable** (below) rather than dispatching two agents over nothing'
}

@test "the skill reads the WHOLE tree regardless of scope, and reports only changed files (#1161)" {
  local s
  s="$(section 'Step 2')"
  [ -n "$s" ]
  contains "$s" '**regardless of what `$ARGUMENTS` scopes**'
  contains "$s" 'Scope narrows what is *reviewed*, never what is *read*'
  contains "$s" 'the same prune set as #1160'"'"'s detection recipe'
  contains "$s" '**Report against the CHANGED SOURCE FILE'
  contains "$s" 'keeps only findings whose `file` **exactly matches an entry in the story'"'"'s diff**'
  # the closest-changed-file fallback and the standalone-run relaxation
  contains "$s" 'the **closest changed file in scope** with `line: null`'
  contains "$s" '**A standalone run relaxes that rule.**'
  contains "$s" '`none — standalone run`'
}

@test "the findings path is array-only; failures go to the .failed.json sibling (#1161)" {
  local s3 s4
  s3="$(section 'Step 3')"
  s4="$(section 'Step 4')"
  [ -n "$s3" ]
  [ -n "$s4" ]
  contains "$s3" 'It is array-only by contract'
  contains "$s3" '**sibling** `<findings-path>.failed.json`'
  # the retry-once rule, all three conditions
  contains "$s3" 'errors, returns no fenced `json` block, **or returns a block that is not a JSON array**'
  contains "$s3" 're-launch it once'
  contains "$s4" 'concatenate their two JSON arrays into one array'
  contains "$s4" '**per-entry union outcomes**'
  contains "$s4" 'never a sum across agents'
  contains "$s4" "reproduce each agent's per-entry lines verbatim"
  contains "$s4" 'On a **degraded** round, also report the gate'"'"'s notes beside it'
}

@test "the injected prompt carries the machine-readable findings block (#1161)" {
  local p
  # the indented prompt block only
  p="$(sed -n '/^    Review scope: {SCOPE}/,/^Without this block/p' "$SKILL" | tr -s '[:space:]' ' ')"
  [ -n "$p" ]
  contains "$p" 'emit those same findings once more as a single fenced `json` block — a JSON array of finding objects'
  contains "$p" 'severity (the CRITICAL|WARNING|SUGGESTION tag from the prose), dimension ("{DIMENSION}"), file, line'
  contains "$p" 'reviewer ("{AGENT NAME}"), round ({ROUND})'
  contains "$p" 'read the WHOLE non-pruned .tf tree'
  contains "$p" 'A re-raise of a CARRIED entry is the one exception to all of the above'
  contains "$(section 'Step 2')" 'and the tflint output path when tflint ran'
  contains "$(section 'Step 2')" '`not run: carry verification only, no root validated` on a delta round dispatched only for its carry'
  # a decides: command must not write the tree the loop minted
  contains "$p" '`tofu init`, `tofu validate` and `tofu plan` do NOT'
}

@test "the loop's delta, carry and full-round contracts are carried over (#1161)" {
  local s
  s="$(section 'Step 2')"
  [ -n "$s" ]
  contains "$s" '**On a loop-driven DELTA round that carries NOTHING, every NOT-APPLICABLE shape writes `[]`**'
  contains "$s" '**"Carries nothing" is a precondition, not a detail'
  contains "$s" '**dispatch the agents anyway**, each with its own dimension'"'"'s carry'
  contains "$s" '**On a loop-driven FULL round the not-applicable terminal stands as written'
  contains "$s" '**In hook mode, write the accounting too (#1583).**'
  contains "$s" '**A FAILED round keeps the terminal on every round, delta or full**'
}

# --- the agents' load-bearing clauses -----------------------------------------

@test "the security reviewer holds the one opinion, dialect-aware and ownership-scoped (#1161)" {
  local s
  s="$(agent_section opentofu-security-reviewer 'State encryption')"
  [ -n "$s" ]
  contains "$s" '**state must be encrypted at rest**'
  contains "$s" 'The check is **dialect-aware**'
  contains "$s" 'so when state is unencrypted in a Terraform-dialect repo'
  contains "$s" 'a `.terraform.lock.hcl` whose providers come from `registry.terraform.io`, a `cloud` block'
  contains "$s" 'on the implicit local backend, which has none, moving state to a backend that encrypts it'
  contains "$s" '**never** suggest that block'
  contains "$s" 'Suggest its backend'"'"'s own at-rest form instead'
  contains "$s" 'and where the dialect cannot be told, name both'
  contains "$s" 'it binds only where the repo **owns** state'
  contains "$s" 'owns a state file that is plaintext unless the OpenTofu `encryption` block covers it — the local backend itself clears nothing'
}

@test "the security reviewer's maintenance role describes, never edits (#1161)" {
  local s
  s="$(agent_section opentofu-security-reviewer 'When the maintenance pipeline dispatches you')"
  [ -n "$s" ]
  contains "$s" '`validate`, `misconfiguration` and `state_encryption`'
  contains "$s" 'described for a human to act on, never rewritten'
  # the field the orchestrator reads — a heading nothing reads is a finding
  # dropped on the way to the human
  contains "$s" 'report one `actions_requiring_review` entry per finding'
  # #3164: the review panel's "below the blocking bar is not reported" never
  # drops a finding the maintenance pipeline handed over
  local r
  r="$(agent_section opentofu-security-reviewer 'Reporting Format')"
  [ -n "$r" ]
  contains "$r" 'That bar is the review panel'"'"'s alone. When the maintenance pipeline dispatches you, every finding you were handed gets its `actions_requiring_review` entry, whatever its severity.'
}

@test "no agent reports into a heading the orchestrator never reads (#1161)" {
  run -1 grep -rnE '## (Escalations|Unverified)' "$AGENTS"
}

@test "the scope check runs before the gate, and deletions survive an EMPTY verdict (#1161)" {
  local s
  s="$(section 'Step 1')"
  [ -n "$s" ]
  contains "$s" 'but only once Step 2'"'"'s scope check has found an OpenTofu source in scope'
  contains "$s" 'a tree already broken on `main` must not fail a README-only story'
  contains "$s" 'When the changed-file list holds a **deleted** OpenTofu source'
  contains "$s" 'Remove the gate'"'"'s `work_dir` whenever the round ends — failed, not applicable, or after Step 4'
}

@test "the module advisor treats version pinning as a finding, not a style note (#1161)" {
  local s
  s="$(agent_section opentofu-module-advisor 'What to look for')"
  [ -n "$s" ]
  contains "$s" '**Version pinning is a finding, not a style note**'
  contains "$s" 'no `lifecycle { prevent_destroy = true }`'
  contains "$s" 'with no `moved` block'
  # and its severity guide makes an unpinned provider blocking
  contains "$(agent_section opentofu-module-advisor 'Reporting Format')" '**WARNING** — a real defect with a bounded blast radius: an unpinned or open-ended provider or module version'
}

@test "both reviewers confirm absence claims against the whole tree (#1161)" {
  local a
  for a in opentofu-security-reviewer opentofu-module-advisor; do
    contains "$(agent_section "$a" 'Absence findings')" 'search the **entire** non-pruned `.tf` tree'
  done
}

@test "the format fixer never crosses into changing what is provisioned (#1161)" {
  local s
  s="$(agent_section opentofu-format-fixer 'Escalate')"
  [ -n "$s" ]
  contains "$s" 'A linter suggesting a different instance size is suggesting an infrastructure change, not a lint fix'
  # tflint --fix deletes unused declarations, which changes a module's interface
  contains "$s" '`terraform_unused_declarations` fix *deletes*'
  contains "$s" 'any removed declaration is **reverted** and escalated'
  contains "$s" 'a CIDR, a provider or module version, a backend, or a module'"'"'s interface'
  contains "$s" 'Report every escalation as one `actions_requiring_review` entry per finding'
  contains "$s" 'Never leave an escalated finding as an aside in running prose: an escalation nothing is contracted to read is a finding you dropped.'
  local v
  v="$(agent_section opentofu-format-fixer 'Verify')"
  contains "$v" '`tofu fmt -check -recursive` for a format finding'
  contains "$v" 'Judge the re-run per finding, not by its exit code'
  contains "$v" '**revert your edit for it**'
  contains "$v" 'and report the finding in `actions_requiring_review`, naming the check that stayed red'
  # a failed edit left in the tree closes the group's PR over a red check (#4015)
  contains "$v" 'Do not iterate on it — a second and third attempt is how a mechanical fixer wanders into a redesign — and above all do not leave the edit in place while reporting the finding as fixed'
  # and a missing checker is neither worked around nor hidden (#4015)
  contains "$v" 'report the fix as unverified in `actions_requiring_review`, naming the missing tool'
  contains "$v" 'Never install a toolchain to get around this, and never claim a fix was verified when it was not.'
}

@test "the policy triage agent escalates rather than edits a wrong policy (#1161)" {
  local s
  s="$(agent_section opentofu-policy-triage '2. The policy is wrong')"
  [ -n "$s" ]
  contains "$s" '**Escalate — do not edit the policy.**'
  contains "$s" 'A policy encodes an architectural decision the consuming repo owns'
  contains "$s" 'Report every escalation as one `actions_requiring_review` entry per policy'
  contains "$s" "Never leave it as an aside in running prose: an escalation nothing is contracted to read is a finding you dropped, and the group's PR must not close over it silently."
  local t3
  t3="$(agent_section opentofu-policy-triage '3. The policy set has no tests')"
  contains "$t3" 'Do this **before** any case-1 fix in the same group'
  contains "$t3" '**Never** adjust the test'"'"'s expectation so the suite goes green'
  contains "$(agent_section opentofu-policy-triage 'Never')" 'Do not add policies'
  # and it verifies with the command that PRODUCED the finding
  local v
  v="$(agent_section opentofu-policy-triage 'Verify')"
  contains "$v" '`conftest test --policy policies/conftest`'
  contains "$v" '`conftest verify --policy policies/conftest`'
  contains "$v" 'Do not substitute one for the other'
  contains "$v" 'or a case-3 test whose `test_` rule fails `conftest verify`'
  contains "$v" 'Judge the re-run per finding, not by its exit code'
  contains "$v" '**revert whatever you edited for it — HCL *or* test**'
  contains "$v" 'and report it in `actions_requiring_review`, naming the policy that stayed red'
  # one policy_tests finding spans the whole policy set, so a dead policy must
  # not take the tests that verified for other policies with it (#4015)
  contains "$v" "the unit is the policy, not the finding: revert only that policy's test, keep the tests that verified for other policies, and go on to the remaining policies."
  contains "$v" 'Do not iterate toward a redesign, and never leave the failing edit in place while reporting the finding fixed'
  contains "$v" 'Report the work as unverified in `actions_requiring_review`, naming the missing tool — never silently skip verification, never install a toolchain to get around it, and never claim verification that did not happen.'
}

@test "the two work agents return the three-array result the orchestrator reads (#4015)" {
  # the orchestrator reads a commitless return as no_action only when the arrays
  # are there; anything else is escalated as an unreadable result
  local a s json review
  for a in opentofu-format-fixer opentofu-policy-triage; do
    s="$(agent_section "$a" 'Result')"
    [ -n "$s" ]
    # exactly the three arrays, in the one JSON example the section carries, and
    # the fields of the entry inside each
    json="$(sed -n '/^## Result$/,/^## /p' "$AGENTS/$a.md" | awk '/^```json$/ {inside=1; next} /^```$/ {inside=0} inside')"
    case "$a" in
    opentofu-format-fixer) review='finding_id:string,reason:string,recommendation:string' ;;
    opentofu-policy-triage) review='finding_ids:array,policy:string,reason:string,recommendation:string' ;;
    esac
    run jq -r 'to_entries[] | "\(.key) \(.value | type) \(.value | length) \(.value[0] | to_entries | map("\(.key):\(.value | type)") | join(","))"' <<<"$json"
    [ "$status" -eq 0 ]
    [ "$output" = "actions_taken array 1 finding_id:string,summary:string,files_changed:array
actions_requiring_review array 1 $review
unable_to_fix array 1 finding_id:string,reason:string" ]
    contains "$s" 'End with one JSON object and nothing after it. It always carries all three arrays, an empty one included'
    # what goes where
    contains "$s" '**`actions_taken`** — one entry per finding you fixed and verified.'
    contains "$s" '**`actions_requiring_review`** — one entry per escalation, per fix you could not verify, and per fix you reverted after a failed re-verify'
    contains "$s" '**`unable_to_fix`** — one entry per finding you could not work on for any other reason.'
    # an empty result is a claim that nothing needed a change
    contains "$s" 'All three arrays are empty only when no finding needed a change. A finding you leave unfixed always has an entry: three empty arrays over an unfixed finding tell the orchestrator there was nothing to do, and nobody looks again.'
  done
  # the triage agent: tests are reverted and reported too, a set-level
  # finding (a missing conftest) has no policy file to name, and one policy_tests finding spans several policies
  contains "$s" 'reverted after a failed re-verify, tests included.'
  contains "$s" '"policy": "<the policy file, or null when the finding names no single policy>"'
  contains "$s" 'One `policy_tests` finding can cover several policies. Give each policy its own entry, in the array that fits that policy.'
}

@test "#3164 both reviewers drop plain SUGGESTION and keep only the evidence-capped lane" {
  local a f flat body n
  for a in opentofu-module-advisor opentofu-security-reviewer; do
    f="$AGENTS/$a.md"
    body="$(cat "$f")"
    flat="$(tr -s '[:space:]' ' ' <"$f")"
    [ -n "$flat" ]
    # the hygiene rung is gone, by its text and by its bullet shape
    lacks "$body" '**SUGGESTION** — hygiene and clarity'
    lacks "$body" '- **SUGGESTION** —'
    contains "$body" '- **CRITICAL** —'
    contains "$body" '- **WARNING** — a real defect with a bounded blast radius'
    contains "$flat" 'Every item in *What to look for* is at least a `WARNING` when it holds; the cases the `CRITICAL` bullet names are `CRITICAL`.'
    contains "$flat" 'An observation below the blocking bar is not reported.'
    contains "$flat" '`SUGGESTION` is reserved for a tool-verdict claim capped by the evidence rule above, the one lane of ARCHITECTURE.md *Terminating severity bars* this agent carries.'
    # the template header and the capped lane's two lines stay; a reworded
    # SUGGESTION route moves the count (evidence rule x3, template x2, reserve)
    contains "$body" '### [CRITICAL|WARNING|SUGGESTION] One-line title'
    contains "$flat" 'decides: <the command that settles it>'
    contains "$flat" 'proposed-severity: CRITICAL|WARNING'
    n="$(grep -ci suggestion "$f")"
    [ "$n" -eq 6 ]
    # the panel stays outside the scope-bounded follow-up: lane
    lacks "$flat" 'follow-up:'
    lacks "$flat" 'Scope-bounded severity'
  done
}

@test "#3164 the module advisor drops the two checks only the removed rung graded" {
  local s
  s="$(agent_section opentofu-module-advisor 'What to look for')"
  [ -n "$s" ]
  lacks "$s" 'an output exposing a whole resource object where callers need one attribute'
  lacks "$s" 'outputs and variables with no `description`'
  # the bullet keeps its two other clauses
  contains "$s" 'an output removed or renamed while callers still read it'
  contains "$s" 'a module reaching into another'"'"'s resources by data lookup instead of taking an input'
  # neither check reappears at WARNING
  lacks "$(cat "$AGENTS/opentofu-module-advisor.md")" 'a missing `description`'
}

@test "#3164 the review skill carries no waived-suggestion list" {
  local flat
  flat="$(tr -s '[:space:]' ' ' <"$SKILL")"
  [ -n "$flat" ]
  lacks "$flat" 'Already waived (round >= 2)'
  lacks "$flat" '{ADJUDICATED}'
  lacks "$flat" 'adjudicated_path'
  lacks "$flat" 'REVIEW_ADJUDICATED'
  contains "$(section 'Step 2')" 'also carries `fix_verification_path`. Bind the one carry line below, the Fix verification line, filling it only when the plan names a **non-null** path for it'
  contains "$(section 'Step 2')" 'plus the Fix verification line when its carry path is **non-null**'
  contains "$flat" 'Fix verification (round >= 2): {FIX VERIFICATION}'
}
