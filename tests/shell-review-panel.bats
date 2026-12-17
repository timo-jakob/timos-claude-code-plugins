#!/usr/bin/env bats
#
# development-shell: the plugin and its review panel (issue #3628, child 2 of
# epic #3626).
#
# The plugin ships no executable behaviour: its review skill and its three
# agents are prose, so their PROSE is the contract. The clauses pinned here are
# the ones the story's acceptance criteria name — the three dimensions, the
# hardcoded-secret severity, the shell policy, the NOT APPLICABLE rule, the
# container files the security agent reads, the plugin's independence from
# development-claude-plugin and its registration in every registry — and
# the other normative rules of the skill and its agents. Each is one a later
# edit could drop with the rest of the suite green.
#
# Every haystack is SCOPED to the section that must carry the clause and
# asserted non-empty first, and needles are chosen so a negated clause cannot
# satisfy them.

bats_require_minimum_version 1.5.0

load assertions

setup() {
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  PLUGIN_DIR="$REPO_ROOT/development-shell"
  AGENTS="$PLUGIN_DIR/agents"
  SKILL="$PLUGIN_DIR/skills/review/SKILL.md"
  MANIFEST="$PLUGIN_DIR/.claude-plugin/plugin.json"
  MARKETPLACE="$REPO_ROOT/.claude-plugin/marketplace.json"
  ENTRY='.plugins[] | select(.name == "development-shell")'
  [ -d "$AGENTS" ]
  [ -f "$SKILL" ]
  [ -f "$MANIFEST" ]
}

# frontmatter value of key $2 in file $1 (first frontmatter block only)
fm() {
  awk -v k="$2" '
    NR == 1 && $0 == "---" { inside = 1; next }
    inside && $0 == "---" { exit }
    inside && index($0, k ": ") == 1 { print substr($0, length(k) + 3); exit }
  ' "$1"
}

# the section of file $1 under the H2 whose title starts with $2, flattened
section_of() {
  sed -n "/^## $2/,/^## /p" "$1" | tr -s '[:space:]' ' '
}

# the review skill's in-scope table rows, as "agent dimension" lines
panel_rows() {
  sed -n 's/^| \([a-z-]*\) | [a-z]* | \([a-z_]*\) | .*|$/\1 \2/p' "$SKILL"
}

# --- the plugin and its registration -----------------------------------------

@test "the plugin manifest names the plugin and a semver version (#3628)" {
  [ "$(jq -er '.name' "$MANIFEST")" = "development-shell" ]
  matches "$(jq -er '.version' "$MANIFEST")" '^[0-9]+\.[0-9]+\.[0-9]+$'
  jq -e '.description | type == "string" and length > 0' "$MANIFEST" >/dev/null
}

@test "the marketplace lists the plugin exactly once, in lockstep with plugin.json (#3628)" {
  [ "$(jq "[$ENTRY] | length" "$MARKETPLACE")" -eq 1 ]
  [ "$(jq -er "$ENTRY | .source" "$MARKETPLACE")" = "./development-shell" ]
  [ "$(jq -er "$ENTRY | .category" "$MARKETPLACE")" = "development" ]
  [ "$(jq -er "$ENTRY | .version" "$MARKETPLACE")" = "$(jq -er '.version' "$MANIFEST")" ]
  [ "$(jq -er "$ENTRY | .description" "$MARKETPLACE")" = "$(jq -er '.description' "$MANIFEST")" ]
}

@test "the plugin is registered in every registry a reader consults (#3628)" {
  local readme_table topic_row gen_block tree_line
  readme_table="$(grep -E '^\| \*\*development' "$REPO_ROOT/README.md")"
  [ -n "$readme_table" ]
  contains "$readme_table" '**development-shell**'

  tree_line="$(grep -E '^development-shell ' "$REPO_ROOT/ARCHITECTURE.md" | head -n1)"
  [ -n "$tree_line" ]
  matches "$tree_line" '^development-shell[[:space:]]+← topic: shell repo type'

  topic_row="$(grep -E '^\| \*\*Topic\*\* \|' "$REPO_ROOT/ARCHITECTURE.md")"
  [ -n "$topic_row" ]
  contains "${topic_row%%future:*}" '`development-shell`'

  grep -qx "## development-shell" "$REPO_ROOT/docs/reference/plugins.md"
  grep -qx "## development-shell" "$REPO_ROOT/docs/reference/commands.md"
  grep -qx "## development-shell" "$REPO_ROOT/docs/reference/agents.md"

  # the generator hardcodes its plugin list, so an unregistered plugin is
  # SILENTLY skipped and its --check compares two equally incomplete pages
  gen_block="$(sed -n '/^PLUGINS = \[/,/^\]/p' "$REPO_ROOT/scripts/generate-docs-reference.py")"
  [ -n "$gen_block" ]
  contains "$gen_block" '"development-shell"'
}

@test "the C4 Container diagram declares the plugin (#3628)" {
  local c4="$REPO_ROOT/docs/architecture/c4-container.md"
  [ -f "$c4" ]
  grep -qF 'Container(development-shell, "development-shell", "Claude Code plugin"' "$c4"
}

@test "no file of the plugin depends on development-claude-plugin (#3628)" {
  # the plugin owns its agents: nothing under it may name an agent or skill of
  # development-claude-plugin, by its qualified name or by an agent's own name
  run -1 grep -rn -e 'development-claude-plugin' -e 'claude-plugin-' -- "$PLUGIN_DIR"
  # ...and the needle is live: it finds a reference the moment one is added
  local tmp="$BATS_TEST_TMPDIR/plugin"
  cp -R "$PLUGIN_DIR" "$tmp"
  printf 'subagent_type: development-claude-plugin:claude-plugin-script-reviewer\n' >> "$tmp/skills/review/SKILL.md"
  run -0 grep -rn -e 'development-claude-plugin' -e 'claude-plugin-' -- "$tmp"
}

@test "the plugin's skills are the review panel and the resolve profile (#3628, #3630)" {
  # #3628 shipped the panel alone; #3630 added the resolve profile, whose
  # contract tests/resolve-profile-contract.bats sweeps. A third skill would be
  # a scope no story of epic #3626 decided.
  local names
  names="$(cd "$PLUGIN_DIR/skills" && LC_ALL=C ls -A | LC_ALL=C sort | tr '\n' ' ')"
  [ "$names" = "resolve-profile review " ]
}

# --- the agents --------------------------------------------------------------

@test "the agent set is exactly the three panel reviewers (#3628)" {
  local names
  names="$(cd "$AGENTS" && LC_ALL=C ls -A | LC_ALL=C sort | tr '\n' ' ')"
  [ "$names" = "shell-script-reviewer.md shell-security-reviewer.md shell-tests-reviewer.md " ]
}

@test "every agent's frontmatter is valid, read-only, and its name matches its filename (#3628)" {
  local f stem
  for f in "$AGENTS"/*.md; do
    stem="$(basename "$f" .md)"
    [ "$(head -1 "$f")" = "---" ]
    [ "$(fm "$f" name)" = "$stem" ] || { echo "name != filename in $f" >&2; return 1; }
    [ -n "$(fm "$f" description)" ]
    [ -n "$(fm "$f" model)" ]
    [ "$(fm "$f" tools)" = "Read, Grep, Glob" ] || { echo "not read-only: $f" >&2; return 1; }
  done
}

@test "the security agent reports a hardcoded secret at the highest severity, always (#3628)" {
  local f="$AGENTS/shell-security-reviewer.md" s
  s="$(section_of "$f" 'A secret written into a script')"
  [ -n "$s" ]
  contains "$s" '**A secret written into a script is always reported at the highest severity, `CRITICAL`.**'
  contains "$s" 'whether it is a literal, the default value of a variable'
  contains "$s" 'No other rule of this agent lowers it'
  # the scope-bounded rule, the one rule that demotes, carves the secret out
  s="$(section_of "$f" 'Reviewing thoroughness')"
  [ -n "$s" ]
  contains "$s" '**A secret written into a file in scope is never demoted by this rule**'
  # and the severity guide's CRITICAL rung names it
  s="$(section_of "$f" 'Reporting Format')"
  [ -n "$s" ]
  contains "$s" '**CRITICAL** — a secret written into a script, a bats file or a container file (always, as above)'
}

@test "the security agent covers run-time leaks, injection, unverified downloads and boundaries (#3628)" {
  local s
  s="$(section_of "$AGENTS/shell-security-reviewer.md" 'What to look for')"
  [ -n "$s" ]
  contains "$s" '**A secret that leaks at run time**'
  contains "$s" 'into a container image layer'
  contains "$s" '**Command injection**'
  contains "$s" '**Downloaded code executed unverified**'
  contains "$s" '**A weakened isolation or permission boundary**'
}

@test "the security agent reads the container files a change touches (#3628)" {
  local s
  s="$(section_of "$AGENTS/shell-security-reviewer.md" 'Container files')"
  [ -n "$s" ]
  contains "$s" '**Read every container file the change touches**'
  contains "$s" 'a `Dockerfile`, a `Containerfile`'
  contains "$s" '`*.containerfile`, `Dockerfile.*` and `Containerfile.*` variants, less a basename ending `.dockerignore`, `.containerignore` or `.md`, which is not a container file.'
  contains "$s" 'an `ARG` or `ENV` that carries a secret'
}

@test "the script agent states the shell policy (#3628)" {
  local f="$AGENTS/shell-script-reviewer.md" s
  s="$(section_of "$f" 'The shell policy')"
  [ -n "$s" ]
  contains "$s" '**zsh is the preferred shell.**'
  contains "$s" 'An sh script is **strictly POSIX**: it must run under dash and busybox ash.'
  contains "$s" '**Anything in an sh script outside POSIX is a blocking finding**'
  contains "$s" '**A new bash script is a finding**, at `WARNING`, that recommends zsh, or sh'
  contains "$s" 'relies on a feature newer than bash 3.2 is a finding too, at `WARNING`'
  contains "$s" '**bats files and their helpers are exempt from the bash rule.**'
  # and a script is judged against its shebang's shell, not its extension's
  s="$(section_of "$f" 'Judge each script against the shell it names')"
  [ -n "$s" ]
  contains "$s" '**A script is judged against the shell its shebang names**'
}

@test "the tests agent covers skipped tests and bounds severity by a named mutation (#3628)" {
  local f="$AGENTS/shell-tests-reviewer.md" s
  s="$(sed -n '/^### Tests that pass because they were skipped/,/^### /p' "$f" | tr -s '[:space:]' ' ')"
  [ -n "$s" ]
  contains "$s" 'so the test never runs and reports ok'
  s="$(section_of "$f" 'Severity is bounded by a named mutation')"
  [ -n "$s" ]
  contains "$s" 'unless it names a concrete mutation of the source under test that the current suite would pass'
}

# --- the review skill --------------------------------------------------------

@test "the review skill's frontmatter declares the command (#3628)" {
  [ "$(fm "$SKILL" name)" = "review" ]
  [ "$(fm "$SKILL" disable-model-invocation)" = "false" ]
  contains "$(fm "$SKILL" description)" 'three specialized parallel agents'
}

@test "the review skill names exactly the dimensions script_quality, security and tests (#3628)" {
  local rows dims
  rows="$(panel_rows | tr '\n' ';')"
  [ "$rows" = "shell-script-reviewer script_quality;shell-security-reviewer security;shell-tests-reviewer tests;" ]
  dims="$(panel_rows | awk '{ print $2 }' | LC_ALL=C sort | tr '\n' ' ')"
  [ "$dims" = "script_quality security tests " ]
  # every agent the table names ships in this plugin
  local a
  for a in $(panel_rows | awk '{ print $1 }'); do
    [ -f "$AGENTS/$a.md" ]
  done
}

@test "the review skill states the NOT APPLICABLE rule (#3628)" {
  local s
  s="$(tr -s '[:space:]' ' ' < "$SKILL")"
  contains "$s" '**A scope with no shell script, bats file or container file is NOT APPLICABLE, never clean.**'
  contains "$s" "on a **full** round whose carry holds none of this panel's dimensions"
  contains "$s" 'write **nothing** to the findings path'
  contains "$s" 'a change that touches only prose must not converge as reviewed'
  contains "$s" "**On either kind of round, a carry holding an entry of one of this panel's dimensions means you launch that dimension's agent**"
}

@test "the review skill writes no findings file for an empty story diff on a full round (#3628)" {
  local s
  s="$(tr -s '[:space:]' ' ' < "$SKILL")"
  contains "$s" "Do **not** write \`[]\` there — zero blockers on a full round is the loop's CONVERGED condition"
}

@test "the review skill routes changed container files to the security agent (#3628)" {
  local s row
  s="$(tr -s '[:space:]' ' ' < "$SKILL")"
  contains "$s" '**The security agent reads the container files a change touches.**'
  row="$(grep -E '^\| shell-security-reviewer \|' "$SKILL")"
  [ -n "$row" ]
  contains "$row" '`Dockerfile`, `Containerfile`'
}

@test "the review skill launches its own agents by their qualified names (#3628)" {
  local s
  s="$(section_of "$SKILL" 'Step 1')"
  [ -n "$s" ]
  contains "$s" 'or whose dimension the split-carry map holds'
  contains "$s" '`subagent_type: development-shell:shell-script-reviewer`'
  s="$(tr -s '[:space:]' ' ' < "$SKILL")"
  contains "$s" '**This plugin owns all three agents.**'
}

@test "the security agent fails closed on an unclear credential, and names the image-layer cases (#3628)" {
  local f="$AGENTS/shell-security-reviewer.md" s
  s="$(section_of "$f" 'A secret written into a script')"
  [ -n "$s" ]
  contains "$s" 'A placeholder that cannot be a credential'
  contains "$s" 'When you cannot tell whether a value is a real credential, report it: fail closed.'
  s="$(section_of "$f" 'Container files')"
  [ -n "$s" ]
  contains "$s" 'a `COPY` or `ADD` of a file that holds a secret'
  contains "$s" 'even when a later `RUN rm` deletes it'
  contains "$s" 'a `RUN` that writes a secret into the filesystem'
  contains "$s" 'The safe forms are a build secret mounted for one step'
  contains "$s" 'report only the security defects above, never a lint rule'
}

@test "the script agent judges by shebang over extension, and fails closed on a new file (#3628)" {
  local f="$AGENTS/shell-script-reviewer.md" s
  s="$(section_of "$f" 'Judge each script against the shell it names')"
  [ -n "$s" ]
  contains "$s" 'Never against the shell its extension suggests'
  contains "$s" '**A dash or ash shebang (`#!/bin/dash`, `#!/bin/ash`) names an sh script**'
  contains "$s" 'A script whose shebang names any other shell (ksh, for one) is outside the shell policy'
  contains "$s" 'when no script in the repo sources it, judge it against the shell its extension names.'
  s="$(section_of "$f" 'The shell policy')"
  [ -n "$s" ]
  contains "$s" 'never report either for being bash, or for a bash feature it uses'
  contains "$s" '**a file of your scope that the line does not list is an existing script the change touches**'
  contains "$s" 'When your prompt carries no `New files:` line'
  contains "$s" 'treat it as new (fail closed), so the bash rule is never waived on a guess'
}

@test "the tests agent reports a skipped test as a mutation-bar finding (#3628)" {
  local f="$AGENTS/shell-tests-reviewer.md" s
  s="$(sed -n '/^### Tests that pass because they were skipped/,/^### /p' "$f" | tr -s '[:space:]' ' ')"
  [ -n "$s" ]
  contains "$s" 'An early `return 0` in a test body'
  contains "$s" 'A test file the suite'"'"'s runner never reaches'
  s="$(section_of "$f" 'Reporting Format')"
  [ -n "$s" ]
  contains "$s" 'A test that passes because it was skipped clears the mutation bar trivially'
  contains "$s" 'or at `CRITICAL` when the skipped test is the changed script'"'"'s only test'
}

@test "a standalone run with an empty scope reviews every shell, bats and container file (#3628)" {
  local s
  s="$(tr -s '[:space:]' ' ' < "$SKILL")"
  contains "$s" 'If the scope is empty, review all shell content in the current project: every shell script, every `*.bats` file and every container file.'
  contains "$s" '**Mechanical lint is not reviewed here.**'
}

# --- the family severity rules each agent carries ----------------------------

@test "the script agent keeps both scope-bounding carve-outs (#3628)" {
  local s
  s="$(section_of "$AGENTS/shell-script-reviewer.md" 'Reviewing thoroughness')"
  [ -n "$s" ]
  contains "$s" 'Two carve-outs keep this from muzzling real blockers.'
  contains "$s" '**(1) A defect the change under review *introduces* is always in-scope**'
  contains "$s" 'treat it as introduced and keep full severity (fail closed)'
  contains "$s" "**(2) When the issue's stated scope is not provided in your prompt**"
  contains "$s" 'never demote on a scope you inferred from the diff or branch name'
}

@test "the security agent's severity guide names every CRITICAL case and the WARNING floor (#3628)" {
  local s
  s="$(section_of "$AGENTS/shell-security-reviewer.md" 'Reporting Format')"
  [ -n "$s" ]
  contains "$s" 'a secret baked into an image layer'
  contains "$s" 'command injection reachable from input an attacker controls, or downloaded code executed unverified'
  contains "$s" '**WARNING** — a real defect with a bounded blast radius'
  contains "$s" 'Every item in *What to look for* and *Container files* is at least a `WARNING` when it holds; the cases the `CRITICAL` bullet names are `CRITICAL`.'
}

@test "the security agent keeps both scope-bounding carve-outs beside the secret one (#3628)" {
  local s
  s="$(section_of "$AGENTS/shell-security-reviewer.md" 'Reviewing thoroughness')"
  [ -n "$s" ]
  contains "$s" 'Two more carve-outs keep this from muzzling real blockers'
  contains "$s" '**(1) A defect the change under review *introduces* is always in-scope**'
  contains "$s" "**(2) When the issue's stated scope is not provided in your prompt**"
}

@test "the tests agent states the mutation bar and its coverage-gap clearance (#3628)" {
  local s
  s="$(section_of "$AGENTS/shell-tests-reviewer.md" 'Severity is bounded by a named mutation')"
  [ -n "$s" ]
  contains "$s" 'the finding is not reported, no matter how weak the assertion looks'
  contains "$s" 'no mutation of the script under test is caught at all'
  contains "$s" 'a test that passes on **every** mutation'
  contains "$s" 'exit code, failure branch, flag/subcommand, output content, promised side effect, or any other behaviour its contract documents'
  contains "$s" 'A coverage gap clears this bar trivially'
  contains "$s" '`CRITICAL` for a changed script with no tests at all, `WARNING` for an individual untested branch'
  contains "$s" 'the *Scope-bounded severity* rule below still applies'
  contains "$s" 'treat it as touched and keep full severity'
  contains "$s" 'A finding this bar demotes below `WARNING` is not reported unless it falls in one of the two `SUGGESTION` lanes of ARCHITECTURE.md *Terminating severity bars*: a tool-verdict claim capped by the evidence rule below, or a scope-bounded follow-up under *Scope-bounded severity*.'
}

@test "the tests agent keeps its #982 scope-bounding carve-outs (#3628)" {
  local s
  s="$(section_of "$AGENTS/shell-tests-reviewer.md" 'Reviewing thoroughness')"
  [ -n "$s" ]
  contains "$s" '**(1) Tests and coverage for the change under review are always in-scope**'
  contains "$s" '**(2) A defect the change under review *introduces* is'
  contains "$s" "**(3) When the issue's stated scope is not provided in your prompt**"
  contains "$s" 'only coverage gaps confined to code the change never touched are demotable'
}

@test "the tests agent's mutation bar states the delta-round rule (#2011)" {
  local s
  s="$(section_of "$AGENTS/shell-tests-reviewer.md" 'Severity is bounded by a named mutation')"
  [ -n "$s" ]
  contains "$s" '**The delta-round rule (#2011).** On a delta round, an untested branch or an unpinned sentence that lies inside an `added` range of the Fix-pass hunks is not reported'
  contains "$s" 'A delta round is one whose prompt carries a `Fix-pass hunks (delta round):` line.'
  contains "$s" 'A sentence is fix-introduced when any of its lines falls inside an `added` range and none inside a `changed` range, in any file in scope.'
  contains "$s" 'the *Scope-bounded severity* carve-outs (1) and (2) below do not restore the severity this rule removes.'
  contains "$s" '**Hunk shape is its only exception.** A branch or sentence with any line inside a `changed` range keeps full severity'
  contains "$s" 'even when those prior-tree lines came from an earlier round of the same story.'
  contains "$s" '**When your prompt carries no Fix-pass hunks line, the rule does not apply.**'
  contains "$s" '**When you cannot tell whether those source lines fall inside an `added` range, keep full severity.**'
}

@test "check 4 and the panel leave out the same files that are not container files (#3630)" {
  # The gate's hadolint check and the panel's container-file routing must name
  # one list: an ignore file (Dockerfile.dockerignore, Containerfile.containerignore)
  # or a document (Dockerfile.md) matches Dockerfile.* yet is no container file,
  # and hadolint reds on ignore-file content. A drift in any copy reds here.
  local exclusion='less a basename ending `.dockerignore`, `.containerignore` or `.md`, which is not a container file'
  local p="$PLUGIN_DIR/skills/resolve-profile/SKILL.md" gate panel agent
  gate="$(section_of "$p" 'Gate')"
  [ -n "$gate" ]
  contains "$gate" "\`Dockerfile.*\` or \`Containerfile.*\`, $exclusion"
  panel="$(tr -s '[:space:]' ' ' < "$SKILL")"
  contains "$panel" "\`Dockerfile.*\` and \`Containerfile.*\`, $exclusion |"
  agent="$(section_of "$AGENTS/shell-security-reviewer.md" 'Container files')"
  [ -n "$agent" ]
  contains "$agent" "\`Dockerfile.*\` and \`Containerfile.*\` variants, $exclusion."
  contains "$gate" "The review panel's container-file list is this same list, so gate and panel agree;"
}

# --- the review skill's routing and its delta-round prompt line --------------

@test "the review skill's routing table states each reviewer's in-scope files (#3628)" {
  grep -qFx -- '| shell-script-reviewer | fable | script_quality | shell scripts: `*.sh`, `*.zsh`, `*.bash`, and extensionless files whose shebang names sh, dash, ash, bash or zsh |' "$SKILL"
  grep -qFx -- '| shell-security-reviewer | opus | security | every shell script and `*.bats` file in scope, and every container file: `Dockerfile`, `Containerfile`, `*.dockerfile`, `*.containerfile`, `Dockerfile.*` and `Containerfile.*`, less a basename ending `.dockerignore`, `.containerignore` or `.md`, which is not a container file |' "$SKILL"
  grep -qFx -- '| shell-tests-reviewer | opus | tests | `*.bats` |' "$SKILL"
  local s
  s="$(tr -s '[:space:]' ' ' < "$SKILL")"
  contains "$s" 'also lists the round'"'"'s in-scope shell scripts as coverage context'
  contains "$s" 'and it is dispatched whenever the round has an in-scope shell script or `*.bats` file'
  contains "$s" 'so the script reviewer reads its logic, and the script reviewer'"'"'s shell policy exempts it from the bash rule'
  contains "$s" 'A file with none of those extensions and no such shebang is not a shell script for this panel, even when a script sources it.'
  contains "$s" 'goes to `shell-security-reviewer`, and to no other reviewer'
}

@test "the review skill attaches the Fix-pass hunks line on delta rounds only (#2011)" {
  local s
  s="$(section_of "$SKILL" 'Step 1')"
  [ -n "$s" ]
  contains "$s" 'Fix-pass hunks (delta round): {delta_hunks} — the previous fix pass'"'"'s new-side line ranges'
  contains "$s" 'kind "added" is a pure addition, "changed" rewrote or removed lines that existed at the prior tree.'
  contains "$s" 'a definition that states no such rule ignores this line.'
  contains "$s" 'is added only when the plan'"'"'s `scope_mode` is `"delta"`, never because `delta_hunks` is non-null (#2011)'
}

@test "the review skill tells the script reviewer which files the change adds (#3628)" {
  local s
  s="$(section_of "$SKILL" 'Step 1')"
  [ -n "$s" ]
  contains "$s" 'The `New files:` line goes to `shell-script-reviewer` only'
  contains "$s" 'A standalone run reviews no change, so its line is `none`.'
  contains "$s" 'its base is `$REVIEW_BASE` in `$REVIEW_REPO`'
  contains "$s" 'On a round that reviews a change, leave the line out only when neither a plan `base` nor `$REVIEW_BASE` is available.'
  contains "$s" 'New files: {new_files} — the files of your scope that the change adds, or none.'
}

@test "lint belongs to the profile's gate, and no reviewer skips a readable defect for it (#3628, #3631)" {
  local s
  s="$(tr -s '[:space:]' ' ' < "$SKILL")"
  contains "$s" 'That profile is `development-shell:resolve-profile`, and its Gate runs them before every review round.'
  lacks "$s" 'not yet shipped'
  s="$(tr -s '[:space:]' ' ' < "$AGENTS/shell-script-reviewer.md")"
  contains "$s" 'That profile is `development-shell:resolve-profile`, and its Gate runs it before every review round.'
  lacks "$s" 'not yet shipped'
  contains "$s" 'never leave out a defect you can read in the script because a linter would also flag it'
  s="$(tr -s '[:space:]' ' ' < "$AGENTS/shell-security-reviewer.md")"
  contains "$s" 'the job of the Gate of `development-shell:resolve-profile`'
  lacks "$s" 'not yet shipped'
}

@test "a launched agent that fails twice fails the round, with no findings file (#3628)" {
  local s
  s="$(section_of "$SKILL" 'Step 2')"
  [ -n "$s" ]
  contains "$s" '**An agent that fails is not an agent that found nothing.**'
  contains "$s" 're-launch it once'
  contains "$s" '**Do not write the findings file at all.** Report the round as **failed** to the caller'
  # the gate covers a launched agent only: a dimension that was never run is no failure
  contains "$s" 'a dimension with no in-scope file and no carried entry is not run and produces nothing, which is not a failure'
}

# --- every remaining normative rule, pinned by the sentence that states it ---
#
# One needle per rule: deleting or rewording the rule in the skill or in an
# agent fails the test that names its section.

@test "each agent declares the model the routing table names (#3628)" {
  [ "$(fm "$AGENTS/shell-script-reviewer.md" model)" = "fable" ]
  [ "$(fm "$AGENTS/shell-security-reviewer.md" model)" = "opus" ]
  [ "$(fm "$AGENTS/shell-tests-reviewer.md" model)" = "opus" ]
  [ "$(fm "$AGENTS/shell-script-reviewer.md" effort)" = "high" ]
  [ "$(fm "$AGENTS/shell-tests-reviewer.md" effort)" = "high" ]
}

@test "the security agent names every form and every home of a written secret (#3628)" {
  local f="$AGENTS/shell-security-reviewer.md" s
  s="$(section_of "$f" 'A secret written into a script')"
  [ -n "$s" ]
  contains "$s" 'That covers a token, a password, a private key, an API key or a credentialed URL (`https://user:pass@host`)'
  contains "$s" 'the default value of a variable (`${TOKEN:-ghp_…}`), a commented-out line, or an example in a comment that holds a real-looking value'
  contains "$s" 'The same holds in a bats file, a bats helper, a container file and any file the script writes from a heredoc.'
  contains "$s" 'not the scope-bounded rule below, and not the fact that the line predates the change'
  contains "$s" '(`<your-token>`, `changeme`, `${TOKEN:?TOKEN must be set}`) is not a secret'
  s="$(tr -s '[:space:]' ' ' < "$f")"
  contains "$s" 'never claim an output you did not see'
}

@test "the security agent names each run-time leak, injection sink, download and boundary case (#3628)" {
  local s
  s="$(section_of "$AGENTS/shell-security-reviewer.md" 'What to look for')"
  [ -n "$s" ]
  contains "$s" 'passed on a command line (`curl -u user:$PASS`, `mysql -p$PASS`), where every user on the host sees it in the process list'
  contains "$s" 'written to a log, to stdout or stderr, or exposed by `set -x` tracing'
  contains "$s" 'written to a world-readable or persistent file (a `/tmp` file created without a restrictive `umask` or `chmod 600`, a file left behind after the script exits)'
  contains "$s" 'input from an argument, an environment variable, a file or a command'
  contains "$s" 'reaching `eval`, `sh -c`, `bash -c`, `zsh -c`, `ssh host "…"`, `xargs`, `find -exec sh -c`, or an unquoted expansion where it can become a command or an option (a value starting with `-`)'
  contains "$s" '`curl … | sh`, `wget -O- … | bash`, a downloaded binary or archive run or installed with no checksum or signature verified against a value pinned in the repo, or a download over plain `http://`'
  contains "$s" 'firewall rules opened wider than the change needs (`iptables -P INPUT ACCEPT`, a rule from `0.0.0.0/0`)'
  contains "$s" 'file or directory modes loosened (`chmod 777`, `chmod -R a+w`, a `umask 000`)'
  contains "$s" '`sudo` or `NOPASSWD` widened'
  contains "$s" 'a container run `--privileged`, with the host network or with the Docker socket mounted'
  contains "$s" 'an SSH host-key check turned off (`StrictHostKeyChecking=no`)'
  contains "$s" 'or TLS verification turned off (`curl -k`, `--insecure`)'
}

@test "the security agent states what a container file records, and what it leaves to others (#3628)" {
  local f="$AGENTS/shell-security-reviewer.md" s
  s="$(section_of "$f" 'Container files')"
  [ -n "$s" ]
  contains "$s" 'a default value included — both are recorded in the image'
  contains "$s" '(a `.env`, a key, a credentials file)'
  contains "$s" 'since the earlier layer keeps it'
  contains "$s" 'or passes one on its command line'
  contains "$s" '(`RUN --mount=type=secret,…`) and a secret injected at run time'
  s="$(section_of "$f" 'What NOT to report')"
  [ -n "$s" ]
  contains "$s" 'Script logic and the shell policy are the `script_quality` dimension'
  contains "$s" 'and test coverage is the `tests` dimension'
  contains "$s" 'Mechanical lint (shellcheck, hadolint) is that planned gate'
  contains "$s" 'Do not report them here.'
}

@test "the security agent never quotes a secret, and bounds what it reports (#3628)" {
  local f="$AGENTS/shell-security-reviewer.md" s
  s="$(section_of "$f" 'Reporting Format')"
  [ -n "$s" ]
  contains "$s" "Never quote a secret's value: name the file, the line and the kind of credential."
  contains "$s" 'the severity tag from it, so the tag must be present and spelled exactly:'
  contains "$s" '### [CRITICAL|WARNING|SUGGESTION] One-line title'
  contains "$s" 'for a written secret, its removal, where the value should come from instead, and that the credential must be rotated'
  contains "$s" 'a secret leaking at run time on one path, an injection reachable only from input the operator controls, an isolation or permission boundary weakened'
  contains "$s" 'An observation below the blocking bar is not reported.'
  contains "$s" '`SUGGESTION` is reserved for the two lanes of ARCHITECTURE.md *Terminating severity bars*: a tool-verdict claim capped by the evidence rule above, and a scope-bounded follow-up under *Scope-bounded severity* below.'
  s="$(section_of "$f" 'Reviewing thoroughness')"
  [ -n "$s" ]
  contains "$s" '**Enumerate every instance of a pattern — never one exemplar.**'
  contains "$s" 'report **every** occurrence in the diff'
  contains "$s" 'A finding blocks (CRITICAL/WARNING) only when its fix stays within the issue'
  contains "$s" 'is reported at **SUGGESTION** with a Description line `follow-up: <the defect, in one line>`, and it never blocks a round'
  contains "$s" 'it is `CRITICAL` whoever wrote it and whenever'
  contains "$s" 'scope-bounding applies to **pre-existing** defects only'
  contains "$s" 'treat it as introduced and keep full severity (fail closed)'
  contains "$s" 'never demote on a scope you inferred from the diff or branch name'
}

@test "the script agent maps each shebang to its shell, and a sourced file to its sourcer (#3628)" {
  local s
  s="$(section_of "$AGENTS/shell-script-reviewer.md" 'Judge each script against the shell it names')"
  [ -n "$s" ]
  contains "$s" '`#!/bin/sh` and `#!/usr/bin/env sh` against POSIX sh'
  contains "$s" '`#!/bin/zsh` and `#!/usr/bin/env zsh` against zsh'
  contains "$s" '`#!/bin/bash` and `#!/usr/bin/env bash` against bash'
  contains "$s" 'names an sh script**, held to the strict-POSIX rule below'
  contains "$s" 'review its logic against the shell it names, and report nothing for its choice of shell'
  contains "$s" 'a `deploy.zsh` whose shebang is `#!/bin/sh` is an sh script, and every zsh feature in it is a defect'
  contains "$s" 'A file with no shebang (a library that is only sourced) is judged against the shell of the script that sources it'
}

@test "the script agent's shell policy names each construct, feature and exemption (#3628)" {
  local s
  s="$(section_of "$AGENTS/shell-script-reviewer.md" 'The shell policy')"
  [ -n "$s" ]
  contains "$s" 'It is the default for anything that runs on a developer machine or a host.'
  contains "$s" '**sh is for basic scripts that must run everywhere**, small devices and minimal containers included'
  contains "$s" 'is a blocking finding**, at least `WARNING`: `[[ ]]`, arrays, the `function` keyword, `local`, `==` inside `[ ]`, `source`, process substitution, brace expansion, `${var:offset:length}`, `${var//pattern/replacement}`, `<<<`, `&>`, `(( ))`, `let`, `$RANDOM`, `echo -e` or `echo -n`, `read -a`, and any other construct POSIX does not define.'
  contains "$s" 'Name the construct and its POSIX replacement.'
  contains "$s" '**bash is not wanted**, because its versions differ too much between systems: 3.2 on macOS, 4 and later elsewhere.'
  contains "$s" 'that recommends zsh, or sh when the script must run everywhere'
  contains "$s" 'at `WARNING`: associative arrays (`declare -A`), `mapfile` or `readarray`, `${var,,}` and `${var^^}`, namerefs (`declare -n`), `${var@Q}` and the other `@` transformations, `|&`, `&>>`, `coproc`, `wait -n`, negative array subscripts, `;&` and `;;&`, `globstar`, `$EPOCHSECONDS`.'
  contains "$s" 'An existing bash script the change does not touch is not reported.'
  contains "$s" 'A `*.bats` file, and a `*.bash` file a bats suite loads (`load`, `source` from a `.bats` file or from `tests/`), are bash by necessity'
  contains "$s" 'Their logic is still yours to review, and their test quality is the `tests` dimension'
  contains "$s" 'A file is **new** when the change adds it.'
}

@test "the script agent's checklist keeps every bullet, and leaves security and tests to their owners (#3628)" {
  local s
  s="$(section_of "$AGENTS/shell-script-reviewer.md" 'What You Look For')"
  [ -n "$s" ]
  contains "$s" 'Documented exit codes that no code path actually returns, or paths that return an undocumented code'
  contains "$s" '`set -e` interactions that skip intended cleanup or make the "failure" branch unreachable'
  contains "$s" 'A trailing test or `[ ]` whose status leaks as the script'
  contains "$s" '`$?` read after a command that was not the one intended (an intervening `echo`, `local`, or pipe)'
  contains "$s" 'Success (`exit 0`) on a path where the script'
  contains "$s" 'External-command failures (`curl`, `jq`, `git`, `docker`, `podman`) that fall through as success or as empty output treated as a value'
  contains "$s" '`|| true` or `2>/dev/null` silencing an error the caller needed to distinguish'
  contains "$s" 'Pipelines where only the last command'
  contains "$s" 'Cleanup (temp files, mounts, containers, locks) skipped on an early exit path, or a `trap` that does not cover the signals the script can receive'
  contains "$s" 'Unquoted expansions that break on spaces, globs, or empty values — where a real input can contain them'
  contains "$s" 'Word-splitting assumptions on command output (`for f in $(...)`) over inputs that can contain whitespace'
  contains "$s" 'A zsh script that relies on word splitting zsh does not do by default, or a sh or bash script that relies on zsh'
  contains "$s" 'Heredocs and herestrings interpolating variables that can contain quotes or `$`'
  contains "$s" 'A missing or empty argument producing a confusing downstream error instead of a usage message'
  contains "$s" 'Races between check and use (a file, a container, a port that can change between the test and the action)'
  contains "$s" 'Idempotency claims the script does not honour on a re-run'
  contains "$s" '(`PATH`, `HOME`, the locale) that break when the script runs from elsewhere, under cron, or in a container'
  contains "$s" 'Security defects — a secret in a script, command injection, unverified downloads — are the `security` dimension'
  contains "$s" ': do not report them here.'
  s="$(tr -s '[:space:]' ' ' < "$AGENTS/shell-script-reviewer.md")"
  contains "$s" 'Do not restate a lint rule'
}

@test "the script agent's severity guide and thoroughness rules are stated (#3628)" {
  local f="$AGENTS/shell-script-reviewer.md" s
  s="$(section_of "$f" 'Reporting Format')"
  [ -n "$s" ]
  contains "$s" '### [CRITICAL|WARNING|SUGGESTION] Title'
  contains "$s" '**CRITICAL:** Wrong exit status, data loss, or a corrupting or destructive action on a reachable path'
  contains "$s" '**WARNING:** Incorrect behaviour under realistic inputs, failure of a documented contract, or a breach of the shell policy above'
  contains "$s" 'Defensive hardening with no current misbehaviour is not reported.'
  contains "$s" '`SUGGESTION` is reserved for the two lanes of ARCHITECTURE.md *Terminating severity bars*: a tool-verdict claim capped by the evidence rule, and a scope-bounded follow-up under *Scope-bounded severity* below.'
  s="$(section_of "$f" 'Reviewing thoroughness')"
  [ -n "$s" ]
  contains "$s" '**Enumerate every instance of a pattern — never one exemplar.**'
  contains "$s" 'report **every** occurrence in the diff'
  contains "$s" 'A finding blocks (CRITICAL/WARNING) only when its fix stays within the issue'
  contains "$s" 'is reported at **SUGGESTION** with a Description line `follow-up: <the defect, in one line>`, and it never blocks a round'
  contains "$s" 'A plain out-of-diff observation below the bar is not reported.'
  contains "$s" 'scope-bounding applies to **pre-existing** defects only'
}

@test "the tests agent's checklist keeps every bullet (#3628)" {
  local f="$AGENTS/shell-tests-reviewer.md" s
  s="$(section_of "$f" 'What You Look For')"
  [ -n "$s" ]
  contains "$s" 'A changed or new script with no bats file that exercises it at all'
  contains "$s" 'Documented exit codes and error messages without a test asserting each one'
  contains "$s" 'Failure branches untested: the external command fails, the input is empty or malformed, the file is absent'
  contains "$s" 'A flag or subcommand matrix only partially exercised (the default path tested, the flags not)'
  contains "$s" 'Edge inputs untested: spaces in paths, empty values, a missing environment variable'
  contains "$s" 'A `skip` with no condition, or a `skip` whose condition holds on every machine the suite runs on (CI included)'
  contains "$s" 'A test guarded by a missing tool or file (`command -v docker || skip`)'
  contains "$s" 'so a host without the tool passes the change untested'
  contains "$s" 'or a `setup` that skips the whole file'
  contains "$s" 'excluded by a glob, outside the directory the runner is given, or not named `*.bats`'
  contains "$s" '`[ "$status" -eq 0 ]` alone where the output'
  contains "$s" 'A substring needle generic enough to match the failure output too (`ok` also matches `not ok`)'
  contains "$s" 'Inert assertions: a bare `[[ ]]` or a bare `!` negation in a test body'
  contains "$s" 'the fix is plain `[ ]`, `run !` or a helper that returns a status'
  contains "$s" 'in `a && b` the left operand'
  contains "$s" 'in `assertion || true` nothing can fail, and a pipeline reports only its last command'
  contains "$s" 'Tautological assertions that pass regardless of the script'
  contains "$s" 'Missing assertions on side effects the script'
  contains "$s" 'the test calls the real network, a real container runtime or a real host service instead of a stub'
  contains "$s" 'Setup duplicated across tests instead of `setup()` or helper functions'
  contains "$s" 'Tests asserting implementation details (internal ordering, temp-file names) rather than the contract'
  contains "$s" 'One `@test` verifying several behaviours, so its failure cannot localise the regression'
  contains "$s" 'Dependence on the host: the real home directory, global git config, the network, installed tool versions, the shell `/bin/sh` happens to be on the test machine'
  contains "$s" 'Time- or ordering-dependent assertions'
  contains "$s" 'Tests that pass only when run from the repo root, or only from elsewhere'
  contains "$s" 'Shared temp paths between tests without isolation (`mktemp` per test, or `$BATS_TEST_TMPDIR`)'
  s="$(tr -s '[:space:]' ' ' < "$f")"
  contains "$s" 'every script change is expected to carry matching bats coverage'
}

@test "the tests agent's mutation bar, report shape and thoroughness rules are stated (#3628)" {
  local f="$AGENTS/shell-tests-reviewer.md" s
  s="$(section_of "$f" 'Severity is bounded by a named mutation')"
  [ -n "$s" ]
  contains "$s" '| `CRITICAL` | no mutation of the script under test is caught at all — a changed script with no tests, or a test that passes on **every** mutation |'
  contains "$s" '| `WARNING` | a named mutation of the script'
  contains "$s" '**The rule: a finding may not carry a severity `>= WARNING` unless it names a concrete mutation'
  contains "$s" 'State it as an edit'
  contains "$s" 'The bar bites only on strength claims that cannot be falsified'
  contains "$s" 'so a coverage gap confined to code the change never touched is still demoted there'
  contains "$s" 'Clearing the mutation bar earns a severity; it does not exempt a finding from scope-bounding.'
  contains "$s" 'Where a branch or sentence lies is read off its own source lines, never off the file:line you report the finding at.'
  contains "$s" 'There is deliberately no exception for behaviour the acceptance criteria name'
  s="$(section_of "$f" 'Reporting Format')"
  [ -n "$s" ]
  contains "$s" 'for CRITICAL/WARNING, the concrete mutation of the source under test that the current suite would pass'
  contains "$s" '### [CRITICAL|WARNING|SUGGESTION] Title'
  contains "$s" 'Name that mutation and report it at `WARNING`'
  s="$(section_of "$f" 'Reviewing thoroughness')"
  [ -n "$s" ]
  contains "$s" '**Enumerate every instance of a pattern — never one exemplar.**'
  contains "$s" 'report **every** occurrence in the diff'
  contains "$s" 'A finding blocks (CRITICAL/WARNING) only when its fix stays within the issue'
  contains "$s" 'is reported at **SUGGESTION** with a Description line `follow-up: <the defect, in one line>`, and it never blocks a round'
  contains "$s" 'A plain out-of-diff observation below the bar is not reported.'
  contains "$s" 'this holds **even when the gap pre-dates the change**'
  contains "$s" '(1) takes precedence over (2)'
  contains "$s" 'scope-bounding applies to **pre-existing** defects only'
  contains "$s" 'treat it as introduced and keep full severity (fail closed)'
  contains "$s" 'never demote on a scope you inferred from the diff or branch name'
}

@test "the review skill states the shell policy it routes for, and its scope rules (#3628)" {
  local s
  s="$(tr -s '[:space:]' ' ' < "$SKILL")"
  contains "$s" '**The panel is opinionated, and its agents enforce one shell policy.** zsh is the preferred shell.'
  contains "$s" 'sh is for basic scripts that must run everywhere and is held strictly to POSIX, so it runs under dash and busybox ash.'
  contains "$s" 'bash is not wanted, because its versions differ too much between systems; bats files and their helpers are bash by necessity and are exempt.'
  contains "$s" 'No secret is ever written into a script.'
  contains "$s" '`shell-script-reviewer` states the policy for scripts and `shell-security-reviewer` the rule for secrets; this skill only routes files to them.'
  contains "$s" 'A reviewer does not restate a lint rule, and it still reports a defect it can read in a file when a linter would also flag it.'
  contains "$s" 'Otherwise, restrict the review to the specified files, directories, or areas.'
  contains "$s" '**What is in scope, per reviewer.** Each reviewer is handed only its own in-scope files from the round'
  contains "$s" 'so it can judge whether a changed script has bats coverage'
  contains "$s" 'through an `ARG`, an `ENV` or a copied file'
  contains "$s" 'It depends on no agent or skill of another plugin, so it reviews a shell repo with only `development` and this plugin installed.'
  contains "$s" 'Launch each by its qualified name, `development-shell:<agent>`.'
  contains "$s" 'report the round **not applicable** to the caller, naming the out-of-scope files'
  contains "$s" 'On a **delta** round, apply the delta-round rules above unchanged.'
  contains "$s" 'so the entry is accounted for even though no file in scope is its kind'
}

@test "the review skill's empty-scope rules: a delta round writes [], a full round writes nothing (#3628)" {
  local s
  s="$(tr -s '[:space:]' ' ' < "$SKILL")"
  contains "$s" '**The whole-project fallback is for a standalone invocation only.**'
  contains "$s" 'An empty scope from the loop is never a licence to re-review the whole repo'
  contains "$s" 'say so and review nothing — but still write `[]` to this round'
  contains "$s" 'A panel that produces no file at all is refused as `STALE_FINDINGS`'
  contains "$s" '**That `[]` is the DELTA-round rule.** Read `scope_mode` from the round'
  contains "$s" '(in hook mode, `$REVIEW_SCOPE_MODE`)'
  contains "$s" 'An empty scope on a **full** round is a different fact'
  contains "$s" 'Report the empty story diff to the caller and write no findings file.'
}

@test "the review skill's carry rules: account for every entry, report the triple, refuse a missing carry (#3628)" {
  local s
  s="$(tr -s '[:space:]' ' ' < "$SKILL")"
  contains "$s" '**On a DELTA round that `[]` also needs an accounted-for CARRY.**'
  contains "$s" 'when the plan names a `fix_verification_path` holding at least one entry, do not write a bare `[]`: account for every carried entry of your own dimension.'
  contains "$s" 'For each carried entry report ONE of: confirmed (name the file:line where the fix is), re-raised (name the file:line and the unchanged text or the passing mutation you observed still present), unconfirmed (you could not establish either).'
  contains "$s" 'Never re-raise on the absence of a fix.'
  contains "$s" 'A re-raise goes into the findings file at its original severity, citing the carried entry; an unconfirmed entry goes into your report only, never into the findings file'
  contains "$s" 'If you re-raised nothing and found nothing new, `[]` **is** correct — including when some carried entries are unconfirmed'
  contains "$s" 'The rule forbids a `[]` that skipped the verification, not one that reported it.'
  contains "$s" '**Report the triple whenever your own carry is non-empty**'
  contains "$s" '**whatever you write to the findings file**, `[]` or otherwise'
  contains "$s" 'Omitting it is treated as a failed round.'
  contains "$s" 'carry (#2010).** Split the carry with `review-dispatch.zsh split-carry --fix-verification <path>`'
  contains "$s" 'A reviewer whose dimension is not in the map gets no Fix verification line and reports no triple'
  contains "$s" 'The caller-slip rule below is judged against the whole-round carry, never against one dimension'
  contains "$s" '**A `null` or unreadable carry on a round ≥ 2 is a caller slip, not an empty carry.**'
  contains "$s" 'or, in hook mode, from `$REVIEW_FIX_VERIFICATION`**'
  contains "$s" 'The terminal fires only when **neither** names a readable carry'
  contains "$s" 'so do not write `[]` and do not write a findings file at all'
  contains "$s" 'naming `--fix-verification` as what to fix'
  contains "$s" 'Absence of the carry is never evidence of an empty one.'
  contains "$s" '**In hook mode, write the accounting too (#1583).**'
  contains "$s" 'from `$REVIEW_FINDINGS.carry.json` — an array of `{file, dimension, title, confirmed[], re_raised[], unconfirmed[]}` records'
  contains "$s" 'refuses the round (CARRY-UNACCOUNTED) without it whenever the carry is non-empty'
  contains "$s" 'passes them as `--carry-accounting`'
}

@test "the review skill's launch rules and injected prompt are stated (#3628)" {
  local s
  s="$(section_of "$SKILL" 'Step 1')"
  [ -n "$s" ]
  contains "$s" 'spawn **every agent whose in-scope list is non-empty this round'
  contains "$s" 'simultaneously in a single message** with `run_in_background: true`'
  contains "$s" 'so it runs on the model declared in its definition'
  contains "$s" '(`1` for a standalone run)'
  contains "$s" 'Add the line below only when the plan names a **non-null** path for it'
  contains "$s" 'never `fix_verification_path` itself, and is added only when the map holds that dimension (#2010)'
  contains "$s" 'A hook-mode round carries no such line, even when `$REVIEW_SCOPE_MODE` is `delta`'
  contains "$s" 'and you never compute ranges yourself'
  contains "$s" '(`git cat-file -e <base>:<path>` fails), or `none`'
  contains "$s" 'Confirm each one actually landed BEFORE looking for anything new.'
  contains "$s" 're-raising ONLY what you observed still present, at its ORIGINAL severity'
  contains "$s" 'even when its file is outside this round'
  contains "$s" 'never re-raise on the absence of a fix.'
  contains "$s" 'under a different title it is not matched to the carry and the round is refused.'
  contains "$s" 'End your report with the triple: carried: confirmed N / re-raised M / unconfirmed K of TOTAL'
  contains "$s" 'A file of your scope that this line does not list existed before the change.'
  contains "$s" 'Report every finding using the prose reporting format defined in your agent definition.'
  contains "$s" 'Review scope: {the review scope}'
  contains "$s" 'its own in-scope files for `{the review scope}`'
  contains "$s" 'Each object has exactly: severity (the CRITICAL|WARNING|SUGGESTION tag from the prose), dimension ("{DIMENSION}"), file, line (integer, or null when file-level), title, description, suggested_fix (may be ""), reviewer ("{AGENT NAME}"), round ({ROUND}). Emit [] if you found nothing.'
}

@test "the review skill's collect, synthesize and emit steps are stated (#3628)" {
  local s
  s="$(section_of "$SKILL" 'Step 2')"
  [ -n "$s" ]
  contains "$s" 'Wait for every agent you launched to complete'
  contains "$s" 'If one errors, times out, cannot be launched, or returns prose with no fenced `json` block'
  contains "$s" 'Name the missing dimension in the Overview and in Metrics'
  contains "$s" 'naming the dimension that did not run'
  s="$(tr -s '[:space:]' ' ' < "$SKILL")"
  contains "$s" '{Only the SUGGESTION findings that carry a `follow-up:` or `decides:` line, from all agents, grouped logically}'
  contains "$s" '## Overview Brief summary of what was reviewed and the health of the change.'
  contains "$s" '## Critical Issues {All CRITICAL findings from all agents, grouped logically}'
  contains "$s" '## Warnings {All WARNING findings from all agents, grouped logically}'
  contains "$s" '**Total findings:** X (Y critical, Z warnings, W capped or follow-up suggestions)'
  contains "$s" '## Verdict One-paragraph overall assessment with the most important action items.'
  contains "$s" '**Carried entries:** confirmed N / re-raised M / unconfirmed K of TOTAL — required on any round whose `fix_verification_path` holds entries'
  contains "$s" 'on a failed round, **Areas not reviewed:** the dimension that did not run'
  contains "$s" 'If two agents found the same issue, keep the more detailed version and note that it was flagged by both.'
  contains "$s" '**only when every launched agent completed**'
  contains "$s" 'Preserve every finding: do not drop the duplicates you merged in the prose'
  contains "$s" '`review-findings-round-<round>.json` when none is given (default `round` 1 when the panel runs standalone)'
  contains "$s" 'as one fenced `json` block under a `## Findings (JSON)` heading'
}

# --- the resolve profile (#3630) ---------------------------------------------
#
# tests/resolve-profile-contract.bats sweeps the profile's CONTRACT (headings,
# frontmatter, Panel ban, the Gate's pinned clauses). These pin the rest of the
# Gate's rules, each by the sentence that carries its instruction, so a reword
# that drops the instruction reds here.

@test "the resolve profile's Gate states its file set and its five checks in order (#3630)" {
  local p="$PLUGIN_DIR/skills/resolve-profile/SKILL.md" s
  s="$(section_of "$p" 'Gate')"
  [ -n "$s" ]
  contains "$s" 'Its file set is what `git -C <worktree_root> ls-files -z --cached --others --exclude-standard` prints, less every path `git -C <worktree_root> ls-files -z --deleted` prints, keeping only the paths that are regular files in the work tree'
  contains "$s" '**Five checks, run in this order over that set, and every one must pass:**'
  contains "$s" 'A finding turns the gate red, and so does any other non-zero exit: a scan that could not finish proved nothing;'
  contains "$s" 'each script is parsed with the shell its shebang names — `zsh -n`, `sh -n` or `bash -n`.'
  contains "$s" 'A script is a file of the set whose first line is a shebang naming `zsh`, `sh` or `bash`, directly (`#!/bin/sh`) or through `env` (`#!/usr/bin/env zsh`).'
  contains "$s" 'on the sh and bash scripts only, because ShellCheck does not parse zsh'
  contains "$s" 'on every container file of the set — a file whose basename matches `Dockerfile`, `Containerfile`, `*.dockerfile`, `*.containerfile`, `Dockerfile.*` or `Containerfile.*`, less a basename ending `.dockerignore`, `.containerignore` or `.md`, which is not a container file — whatever the builder'
  contains "$s" 'with `--config <worktree_root>/.gitleaks.toml` when that file exists'
  contains "$s" 'A file of the set with no shebang whose name ends `.zsh`, `.sh` or `.bash` is a script too: a library that is only sourced.'
  contains "$s" 'A script with no shebang also takes `--shell=sh` or `--shell=bash`'
  contains "$s" 'A shebang naming `dash` or `ash` names an sh script, as the review panel reads it, and is parsed with `sh -n`.'
  contains "$s" 'A `dash` or `ash` script takes `--shell=sh`, so it is held to POSIX sh whatever its shebang;'
  contains "$s" 'When every one of them sits directly in `tests/`, the call is `run-gate.zsh --tests-dir tests`.'
  contains "$s" 'Its summary then reads `"scope":"selected"` although the list is the whole suite; say so where the gate is reported.'
  # ...and the order is the stated one: secret scan first, the suite last
  local flat="${s#*Five checks}"
  [ "$flat" != "$s" ]
  matches "$flat" 'secret scan.*syntax check.*ShellCheck.*hadolint.*the whole bats suite, run once'
}

@test "the resolve profile's Gate gives a shebang-less library its sourcer's shell, as the panel does (#3630)" {
  local s a
  s="$(section_of "$PLUGIN_DIR/skills/resolve-profile/SKILL.md" 'Gate')"
  [ -n "$s" ]
  # the gate's rule: the sourcer's shell first, the extension only as fallback
  contains "$s" '**A library takes the shell of the script that sources it, and the shell its extension names only when no sourcer lends it one** — the rule the review panel judges it by.'
  contains "$s" 'Only a script, a `*.bats` file or a library lends a shell: a sourcing line in any other file of the set — a workflow, a Makefile, a container file — lends none.'
  contains "$s" 'One of those three sources a library when one of its lines runs `.` or `source` on the library'"'"'s path, or, in a `*.bats` file, `load` on that path with or without its `.bash` suffix;'
  contains "$s" 'a path whose last segment is literal names, by that basename, every library of the set that carries it, even when an earlier segment is a variable'
  contains "$s" 'A script lends the shell its shebang names, a `*.bats` file lends bash, and a library that sources another lends it the shell this rule gives the sourcing library;'
  contains "$s" 'but when the `.` or `source` of such a line sits inside a command string handed to a named shell (`zsh -c "source lib/common.zsh"`), the line lends that shell, never the shell of the file it sits in.'
  contains "$s" 'Libraries that only source each other, in a loop, take the shells their extensions name.'
  contains "$s" 'When a library is lent more than one shell, it is parsed once with each of those shells and every parse must pass.'
  contains "$s" 'A shebang naming any other shell is a script this gate cannot parse, and so is a library lent only such shells: checks 2 and 3 skip it, which turns the gate neither red nor degraded, and the report names it by path as unchecked — never count it as passed;'
  # ShellCheck follows the shell check 2 chose, never the extension alone
  contains "$s" 'the shell check 2 parsed it with, once for each such shell, and a library check 2 parsed only as zsh takes no ShellCheck run.'
  # the extension-only wording the panel disagrees with is gone
  run grep -F 'is a script too, of the shell its extension names' "$PLUGIN_DIR/skills/resolve-profile/SKILL.md"
  [ "$status" -eq 1 ]
  # and the panel's script agent still states the same rule the gate mirrors
  a="$(tr -s '[:space:]' ' ' < "$PLUGIN_DIR/agents/shell-script-reviewer.md")"
  contains "$a" 'A file with no shebang (a library that is only sourced) is judged against the shell of the script that sources it; when no script in the repo sources it, judge it against the shell its extension names.'
}

@test "the resolve profile's Gate is one script that stops at the first red or degraded check (#3630)" {
  local s
  s="$(section_of "$PLUGIN_DIR/skills/resolve-profile/SKILL.md" 'Gate')"
  [ -n "$s" ]
  contains "$s" 'write the five checks, in that order, into one zsh script in the run'"'"'s scratch directory, outside the work tree.'
  contains "$s" 'It stops at the first check that is red or degraded and exits non-zero, so a secret never spends a suite run.'
}

@test "the resolve profile's Gate states the missing-tool, skipped-test and no-suite rules (#3630)" {
  local s
  s="$(section_of "$PLUGIN_DIR/skills/resolve-profile/SKILL.md" 'Gate')"
  [ -n "$s" ]
  contains "$s" 'Name the check that did not run and its tool, in the round'"'"'s narration and in the PR'"'"'s Test plan'
  contains "$s" 'A degraded gate blocks consolidation and the commit exactly as a red one does: install the tool, or report the missing tool and stop.'
  contains "$s" 'A tool is needed only when its check has files to read: a repo with no container file needs no `hadolint`'
  contains "$s" 'Count the `ok … # skip` lines in the TAP file the summary'"'"'s `tap` field names'
  contains "$s" 'say *no bats suite — nothing to gate* in those words'
  contains "$s" 'The `<full gate>` of that round is then checks 1 to 4, and the report says the change is proven by them and nothing else.'
  contains "$s" 'once a fix pass adds the first `*.bats` file, check 5 runs for every later round, the closing sweep and E4.'
  contains "$s" '**Epic verification (§E4) runs the same five checks** over the merged epic'"'"'s tree, with the same missing-tool, skipped-test and no-bats-suite rules.'
}

@test "the resolve profile's Version bump is none, for a repo with no plugin content (#3630)" {
  local s
  s="$(section_of "$PLUGIN_DIR/skills/resolve-profile/SKILL.md" 'Version bump')"
  [ -n "$s" ]
  contains "$s" '**none** — a shell repo ships no installable plugin content, so §4'"'"'s subject does not exist here and the step is a no-op.'
  contains "$s" 'has the fallback ordering reach `shell` only when `is_claude_plugin` is false, so a repo that does carry plugin content loads the claude-plugin profile instead.'
  contains "$s" 'is a property of the change being made, decided in the change itself, never a bump this step performs on the side.'
}
