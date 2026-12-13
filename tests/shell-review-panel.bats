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
# each is one a later edit could drop with the rest of the suite green.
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
  [ -n "$(jq -er '.description' "$MANIFEST")" ]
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

@test "the plugin ships no resolve profile, so the repo-type set is untouched (#3628)" {
  [ ! -e "$PLUGIN_DIR/skills/resolve-profile" ]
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
  contains "$s" '**CRITICAL** — a secret written into a script'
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
  contains "$s" '`*.containerfile`, `Dockerfile.*` and `Containerfile.*` variants'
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
  contains "$s" 'relies on a feature newer than bash 3.2 is a finding too'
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

# --- the review skill's routing and its delta-round prompt line --------------

@test "the review skill's routing table states each reviewer's in-scope files (#3628)" {
  grep -qFx -- '| shell-script-reviewer | fable | script_quality | shell scripts: `*.sh`, `*.zsh`, `*.bash`, and extensionless files whose shebang names sh, dash, ash, bash or zsh |' "$SKILL"
  grep -qFx -- '| shell-security-reviewer | opus | security | every shell script and `*.bats` file in scope, and every container file: `Dockerfile`, `Containerfile`, `*.dockerfile`, `*.containerfile`, `Dockerfile.*` and `Containerfile.*` |' "$SKILL"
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

@test "lint belongs to the planned gate, and no reviewer skips a readable defect for it (#3628)" {
  local s
  s="$(tr -s '[:space:]' ' ' < "$SKILL")"
  contains "$s" 'That profile is planned (epic #3626) and not yet shipped, so today no gate runs them.'
  s="$(tr -s '[:space:]' ' ' < "$AGENTS/shell-script-reviewer.md")"
  contains "$s" 'That profile is planned (epic #3626) and not yet shipped, so today no gate runs it.'
  contains "$s" 'never leave out a defect you can read in the script because a linter would also flag it'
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
