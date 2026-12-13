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
  contains "$s" 'write **nothing** to the findings path'
  contains "$s" 'a change that touches only prose must not converge as reviewed'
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
  contains "$s" 'and against POSIX sh when it has none'
  s="$(section_of "$f" 'The shell policy')"
  [ -n "$s" ]
  contains "$s" 'never report either for being bash, or for a bash feature it uses'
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
