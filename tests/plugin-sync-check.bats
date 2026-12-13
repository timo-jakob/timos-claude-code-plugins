#!/usr/bin/env bats
#
# plugin-sync-check.zsh (#3548): the planned stop for a plugin update between an
# epic's leaves. A leaf or epic labelled `needs-plugin-sync` declares a point
# where the installed plugins of this repo's marketplace are compared with the
# merged plugin.json versions on origin/main; a plugin behind stops the walk
# with the update steps, and the chain queue's `report --pause` carries them.
#
# Each case builds a throwaway origin (marketplace.json + plugin.json per
# plugin), a clone of it, a CLAUDE_CONFIG_DIR holding installed_plugins.json,
# and a stub `gh` that answers the issue's label query.

bats_require_minimum_version 1.5.0
load assertions

setup() {
  export HOME="$BATS_TEST_TMPDIR/home"
  mkdir -p "$HOME"
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  SCRIPTS="$REPO_ROOT/development/skills/resolve-issue/scripts"
  PSC="$SCRIPTS/plugin-sync-check.zsh"
  Q="$SCRIPTS/chain-queue.zsh"

  export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
  SRC="$BATS_TEST_TMPDIR/src"
  mkdir -p "$SRC/.claude-plugin"
  git -C "$SRC" init -q -b main
  cat > "$SRC/.claude-plugin/marketplace.json" <<'EOF'
{"name":"acme-plugins","plugins":[
 {"name":"alpha","source":"./alpha"},
 {"name":"beta","source":"./beta"},
 {"name":"gamma","source":"./gamma"},
 {"name":"ext","source":{"source":"github","repo":"acme/ext"}}]}
EOF
  set_merged alpha 1.3.0
  set_merged beta 1.10.0
  set_merged gamma 2.0.0
  git -C "$SRC" add -A && git -C "$SRC" commit -qm init

  R="$BATS_TEST_TMPDIR/repo"
  git clone -q "$SRC" "$R"
  git -C "$R" remote set-url origin "$SRC"

  export CLAUDE_CONFIG_DIR="$BATS_TEST_TMPDIR/cfg"
  mkdir -p "$CLAUDE_CONFIG_DIR/plugins"
  INST="$CLAUDE_CONFIG_DIR/plugins/installed_plugins.json"

  STUB="$BATS_TEST_TMPDIR/bin"
  mkdir -p "$STUB"
  export LABELS_FILE="$BATS_TEST_TMPDIR/labels.json"
  printf '{"labels":[]}\n' > "$LABELS_FILE"
  export GH_ARGV="$BATS_TEST_TMPDIR/gh-argv"
  # Records its argv and answers with the raw `--json labels` shape, filtered
  # by the caller's own -q expression as gh would.
  cat > "$STUB/gh" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" > "$GH_ARGV"
[ "$1 $2" = "issue view" ] || exit 9
q=.
while [ $# -gt 0 ]; do [ "$1" = "-q" ] && q="$2"; shift; done
jq -c "$q" "$LABELS_FILE"
EOF
  chmod +x "$STUB/gh"
  export PATH="$STUB:$PATH"
}

set_merged() {
  mkdir -p "$SRC/$1/.claude-plugin"
  printf '{"name":"%s","version":"%s"}\n' "$1" "$2" > "$SRC/$1/.claude-plugin/plugin.json"
}

# installed NAME VERSION [SCOPE] [PROJECT_PATH] ... as triples/quads via JSON.
installed() { printf '{"version":2,"plugins":%s}\n' "$1" > "$INST"; }
entry() { printf '[{"scope":"%s","version":"%s","installPath":"/x","projectPath":%s}]' "$2" "$1" "${3:-null}"; }

psc() { zsh "$PSC" "$@"; }

@test "check: installed 1.2.3 against merged 1.3.0 is behind; equal and newer installs are not" {
  installed "{\"alpha@acme-plugins\":$(entry 1.2.3 user),\"beta@acme-plugins\":$(entry 1.10.0 user),\"gamma@acme-plugins\":$(entry 2.1.0 user)}"
  run -10 psc check --repo-dir "$R"
  [ "$(jq -c '.behind' <<<"$output")" = '[{"plugin":"alpha","scope":"user","installed":"1.2.3","merged":"1.3.0"}]' ]
  [ "$(jq -r '.marketplace' <<<"$output")" = "acme-plugins" ]
  [ "$(jq -r '.compared | length' <<<"$output")" = "3" ]
}

@test "check: X.Y.Z is compared numerically, so 1.9.0 is behind 1.10.0" {
  installed "{\"beta@acme-plugins\":$(entry 1.9.0 user)}"
  run -10 psc check --repo-dir "$R"
  [ "$(jq -r '.behind[0].plugin' <<<"$output")" = "beta" ]
  set_merged beta 1.9.0
  git -C "$SRC" commit -qam down
  installed "{\"beta@acme-plugins\":$(entry 1.10.0 user)}"
  run -0 psc check --repo-dir "$R"
  [ "$(jq -c '.behind' <<<"$output")" = "[]" ]
  # A newer minor outranks an older patch, and the major part is compared.
  set_merged beta 1.9.5
  git -C "$SRC" commit -qam patch
  run -0 psc check --repo-dir "$R"
  [ "$(jq -c '.behind' <<<"$output")" = "[]" ]
  set_merged beta 2.0.0
  git -C "$SRC" commit -qam major
  installed "{\"beta@acme-plugins\":$(entry 1.5.0 user)}"
  run -10 psc check --repo-dir "$R"
  [ "$(jq -r '.behind[0].plugin' <<<"$output")" = "beta" ]
}

@test "check: a marketplace plugin with no installed entry is ignored, and so is another marketplace's" {
  # ext is listed with a source that is no repo path; zeta is not listed at all.
  installed "{\"alpha@other-market\":$(entry 0.0.1 user),\"ext@acme-plugins\":$(entry 0.0.1 user),\"zeta@acme-plugins\":$(entry 0.0.1 user),\"gamma@acme-plugins\":$(entry 2.0.0 user)}"
  run -0 psc check --repo-dir "$R"
  [ "$(jq -c '[.compared[].plugin]' <<<"$output")" = '["gamma"]' ]
  [ "$(jq -c '.behind' <<<"$output")" = "[]" ]
}

@test "check: reads the merged version from origin/main after a fetch, not from the checkout" {
  installed "{\"gamma@acme-plugins\":$(entry 2.0.0 user)}"
  run -0 psc check --repo-dir "$R"
  set_merged gamma 2.0.1
  git -C "$SRC" commit -qam bump
  run -10 psc check --repo-dir "$R"
  [ "$(jq -r '.behind[0].merged' <<<"$output")" = "2.0.1" ]
}

@test "check: a project-scope entry counts only for this repo's main checkout" {
  installed "{\"alpha@acme-plugins\":$(entry 1.0.0 project '"/elsewhere"')}"
  run -0 psc check --repo-dir "$R"
  [ "$(jq -c '.compared' <<<"$output")" = "[]" ]
  installed "{\"alpha@acme-plugins\":$(entry 1.0.0 project "\"$R\"")}"
  run -10 psc check --repo-dir "$R"
  [ "$(jq -r '.behind[0].scope' <<<"$output")" = "project" ]
  # From a worktree the project dir is still the main checkout.
  WT="$BATS_TEST_TMPDIR/wt"
  git -C "$R" worktree add -q "$WT" -b wt
  run -10 psc check --repo-dir "$WT"
  [ "$(jq -r '.behind[0].scope' <<<"$output")" = "project" ]
  installed "{\"alpha@acme-plugins\":$(entry 1.0.0 project "\"$WT\"")}"
  run -0 psc check --repo-dir "$WT"
  [ "$(jq -c '.compared' <<<"$output")" = "[]" ]
  # --project-dir replaces the main checkout as the project dir.
  mkdir -p "$BATS_TEST_TMPDIR/proj"
  installed "{\"alpha@acme-plugins\":$(entry 1.0.0 project "\"$BATS_TEST_TMPDIR/proj\"")}"
  run -0 psc check --repo-dir "$R"
  [ "$(jq -c '.compared' <<<"$output")" = "[]" ]
  run -10 psc check --repo-dir "$R" --project-dir "$BATS_TEST_TMPDIR/proj"
  [ "$(jq -r '.behind[0].scope' <<<"$output")" = "project" ]
}

@test "check: every entry under one installed key is judged, not only the first, in either order" {
  other='{"scope":"project","version":"1.0.0","installPath":"/x","projectPath":"/elsewhere"}'
  user='{"scope":"user","version":"1.2.3","installPath":"/x","projectPath":null}'
  installed "{\"alpha@acme-plugins\":[$other,$user]}"
  run -10 psc check --repo-dir "$R"
  [ "$(jq -c '[.compared[].scope]' <<<"$output")" = '["user"]' ]
  [ "$(jq -r '.behind[0].installed' <<<"$output")" = "1.2.3" ]
  installed "{\"alpha@acme-plugins\":[$user,$other]}"
  run -10 psc check --repo-dir "$R"
  [ "$(jq -c '[.compared[].scope]' <<<"$output")" = '["user"]' ]
  # Two applicable entries are both compared: a current user install does not
  # hide a project install of this checkout that is behind.
  current='{"scope":"user","version":"1.3.0","installPath":"/x","projectPath":null}'
  here="{\"scope\":\"project\",\"version\":\"1.0.0\",\"installPath\":\"/x\",\"projectPath\":\"$R\"}"
  installed "{\"alpha@acme-plugins\":[$current,$here]}"
  run -10 psc check --repo-dir "$R"
  [ "$(jq -c '[.compared[].scope]' <<<"$output")" = '["user","project"]' ]
  [ "$(jq -c '[.behind[].scope]' <<<"$output")" = '["project"]' ]
}

@test "check: an unreadable installed_plugins.json or a non-X.Y.Z version is exit 1, never a verdict" {
  run -1 psc check --repo-dir "$R"
  contains "$output" "cannot read"
  installed "{\"alpha@acme-plugins\":$(entry 1.2 user)}"
  run -1 psc check --repo-dir "$R"
  contains "$output" "not X.Y.Z"
  printf '{"plugins":[]}\n' > "$INST"
  run -1 psc check --repo-dir "$R"
  contains "$output" "has no plugins object"
}

@test "check: a manifest on origin/main that is unreadable, nameless or not X.Y.Z is exit 1" {
  installed "{\"gamma@acme-plugins\":$(entry 2.0.0 user)}"
  set_merged gamma 2.0
  git -C "$SRC" commit -qam short
  run -1 psc check --repo-dir "$R"
  contains "$output" "merged version on origin/main is not X.Y.Z"
  git -C "$SRC" rm -q gamma/.claude-plugin/plugin.json
  git -C "$SRC" commit -qm gone
  run -1 psc check --repo-dir "$R"
  contains "$output" "cannot read gamma/.claude-plugin/plugin.json"
  printf '{"plugins":[]}\n' > "$SRC/.claude-plugin/marketplace.json"
  git -C "$SRC" commit -qam nameless
  run -1 psc check --repo-dir "$R"
  contains "$output" "has no name"
  git -C "$SRC" rm -q .claude-plugin/marketplace.json
  git -C "$SRC" commit -qm nomarket
  run -1 psc check --repo-dir "$R"
  contains "$output" "cannot read .claude-plugin/marketplace.json"
}

@test "check: a failed fetch is exit 1" {
  installed "{\"alpha@acme-plugins\":$(entry 1.3.0 user)}"
  git -C "$R" remote set-url origin "$BATS_TEST_TMPDIR/nowhere"
  run -1 psc check --repo-dir "$R"
  contains "$output" "fetch"
}

@test "gate: with no needs-plugin-sync label no check runs, even with nothing readable to check" {
  printf '{"labels":[{"name":"enhancement"}]}\n' > "$LABELS_FILE"
  run -0 psc gate --repo acme/widget --issue 12 --repo-dir "$R" --invocation '/development:resolve-issue 10'
  [ "$output" = '{"labelled":false,"checked":false,"behind":[],"reason":null}' ]
}

@test "gate: labelled and every plugin current or newer goes on" {
  printf '{"labels":[{"name":"needs-plugin-sync"}]}\n' > "$LABELS_FILE"
  installed "{\"alpha@acme-plugins\":$(entry 1.3.0 user),\"gamma@acme-plugins\":$(entry 2.5.0 user)}"
  run -0 psc gate --repo acme/widget --issue 12 --repo-dir "$R" --invocation '/development:resolve-issue 10'
  [ "$output" = '{"labelled":true,"checked":true,"behind":[],"reason":null}' ]
  starts_with "$(cat "$GH_ARGV")" 'issue view 12 --repo acme/widget --json labels '
}

@test "gate/render: the stop text lists installed → merged, then the four update steps in order, scope and invocation verbatim" {
  printf '{"labels":[{"name":"needs-plugin-sync"}]}\n' > "$LABELS_FILE"
  installed "{\"alpha@acme-plugins\":$(entry 1.2.3 user),\"beta@acme-plugins\":$(entry 1.9.0 local "\"$R\"")}"
  run -10 psc gate --repo acme/widget --issue 12 --repo-dir "$R" --project-dir "$R" \
    --invocation '/development:resolve-issue 10 --no-review'
  reason="$(jq -r .reason <<<"$output")"
  expected='plugin sync needed: alpha 1.2.3 → 1.3.0, beta 1.9.0 → 1.10.0

Update the installed plugins, then re-run:

1. `claude plugin marketplace update acme-plugins`
2. Once for each plugin that is behind:
   - `claude plugin update alpha@acme-plugins --scope user`
   - `claude plugin update beta@acme-plugins --scope local`
3. Restart the Claude Code session: the running session still points at the old plugin cache path.
4. `/development:resolve-issue 10 --no-review`'
  [ "$reason" = "$expected" ]

  jq '{marketplace: "acme-plugins", behind: .behind}' <<<"$output" > "$BATS_TEST_TMPDIR/doc.json"
  run -0 psc render --check "$BATS_TEST_TMPDIR/doc.json" --invocation '/development:resolve-issue 10 --no-review'
  [ "$output" = "$expected" ]
}

@test "render: a document with nothing behind is exit 3" {
  printf '{"marketplace":"acme-plugins","compared":[],"behind":[]}\n' > "$BATS_TEST_TMPDIR/doc.json"
  run -3 psc render --check "$BATS_TEST_TMPDIR/doc.json" --invocation x
}

@test "render: an unreadable --check file or a document that is no check document is exit 1, never 'nothing behind'" {
  run -1 psc render --check "$BATS_TEST_TMPDIR/absent.json" --invocation x
  contains "$output" "cannot read $BATS_TEST_TMPDIR/absent.json"
  for doc in '{"behind":null}' '{"behind":[]}' '[]' 'not json'; do
    printf '%s\n' "$doc" > "$BATS_TEST_TMPDIR/bad.json"
    run -1 psc render --check "$BATS_TEST_TMPDIR/bad.json" --invocation x
    contains "$output" "is not a check document"
    lacks "$output" "nothing is behind"
  done
}

@test "in a chain the stop renders 'chain stopped: #N (paused, not failed) — plugin sync needed', keeps the queue, and next returns the stopped entry" {
  printf '{"labels":[{"name":"needs-plugin-sync"}]}\n' > "$LABELS_FILE"
  installed "{\"alpha@acme-plugins\":$(entry 1.2.3 user)}"
  zsh "$Q" add --repo-dir "$R" --issue 10 --entry 10 --kind named >/dev/null
  run -10 psc gate --repo acme/widget --issue 10 --repo-dir "$R" --invocation '/development:resolve-issue 10'
  reason="$(jq -r .reason <<<"$output")"
  run -0 zsh "$Q" report --repo-dir "$R" --issue 10 --stopped 10 --reason "$reason" --pause
  starts_with "$output" "chain stopped: #10 (paused, not failed) — plugin sync needed: alpha 1.2.3 → 1.3.0"
  contains "$output" '4. `/development:resolve-issue 10`'
  base="$(zsh "$SCRIPTS/clean-stop.zsh" dir --repo-dir "$R" --issue 10 | jq -r .base)"
  [ -f "$base/chain-queue.json" ]
  run -0 zsh "$Q" next --repo-dir "$R" --issue 10
  [ "$(jq -r .issue <<<"$output")" = "10" ]
}

@test "usage: no subcommand or an unknown one is exit 2, --help is exit 0" {
  run -2 psc
  run -2 psc frobnicate
  run -0 psc --help
  contains "$output" "usage: plugin-sync-check.zsh"
}

@test "usage: a missing flag or a flag of another subcommand is exit 2" {
  run -2 psc check
  run -2 psc gate --repo acme/widget --issue 12 --repo-dir "$R"
  run -2 psc render --check x --invocation y --repo-dir "$R"
  run -2 psc gate --repo acme/widget --issue 0 --repo-dir "$R" --invocation x
  run -2 psc check --bogus
  contains "$output" "unknown flag: --bogus"
  run -2 psc check extra
  contains "$output" "unexpected argument: extra"
  run -2 psc render --check f
  contains "$output" "render needs --check and --invocation"
  run -2 psc gate --repo acme/widget --issue abc --repo-dir "$R" --invocation x
  contains "$output" "--issue must be an issue number (got: abc)"
  run -2 psc check --repo-dir "$BATS_TEST_TMPDIR/absent"
  contains "$output" "--repo-dir is not a directory"
  run -2 psc check --repo-dir
  contains "$output" "--repo-dir needs a value"
}

@test "the Epic flow names both declared points and points at the procedure" {
  # Flattened to one line, so a needle may span the prose's line breaks.
  skill="$(tr -s '\n ' '  ' < "$REPO_ROOT/development/skills/resolve-issue/SKILL.md")"
  contains "$skill" '**A leaf labelled `needs-plugin-sync` is a declared stop point (#3548).**'
  contains "$skill" '**An epic labelled `needs-plugin-sync` checks the installed plugins first'
  ref="$(tr -s '\n ' '  ' < "$REPO_ROOT/development/skills/resolve-issue/reference/plugin-sync.md")"
  contains "$ref" 'before its §0a precheck'
  contains "$ref" 'just before E4'
  contains "$ref" '--reason "$REASON" --pause'
  contains "$ref" 'never paste it, or a report body that holds it, into a command line'
  contains "$ref" 'gh issue comment <named> --body-file <scratch>/plugin-sync-stop.md'
  contains "$ref" 'REASON="$(jq -r .reason <scratch>/plugin-sync-gate.json)"'
  contains "$ref" 'gh issue comment <epic> --body "$REASON"'
  contains "$ref" 'never `--resume`'
  contains "$skill" 'An unlabelled leaf is never checked'
  contains "$ref" "The JSON's \`reason\` is the stop text, starting \`plugin sync needed:\`."
  contains "$ref" 'the reason `plugin sync check failed: <the'
  contains "$ref" 'The run never updates a plugin itself.'
  contains "$ref" 'On an exit 1 leave out `--pause`.'
  contains "$ref" "post the \`reason\` itself on the"
  contains "$ref" 'the epic record ends `parked`'
  contains "$ref" '`failure_cause` is `error`, so the record ends `failed`'
  contains "$ref" 'just before E4, the target'"'"'s own E4 only.'
  contains "$ref" 'builds every unmarked leaf it can and stops at the first marked leaf or at E4.'
  contains "$ref" 'A run whose first leaf is marked stops before that leaf.'
  contains "$ref" 'fix it and re-run once.'
  contains "$ref" 'Check every labelled leaf of a parallel batch before dispatching any leaf of that batch'
  contains "$ref" 'every leaf from it on is left queued, an independent one included.'
  contains "$ref" 'It applies no label and adds no telemetry outcome'
  contains "$ref" 'it behaves the same in every session mode'
  contains "$ref" 'the stop adds exactly one comment of its own.'
  contains "$ref" "E3's summary comment is posted as at any ending"
  contains "$ref" 'A stop before E4 leaves `e4.ran` false.'
  contains "$ref" '`clean-stop.zsh` and `checkpoint.zsh` keep nothing for this stop'
  contains "$ref" '2> <scratch>/plugin-sync-gate.err'
  contains "$ref" 'a stop dispatches none of it, so no step, round, gate or review loop of a leaf is in flight'
  contains "$ref" 'the leaves ordered before it are built'
  contains "$ref" 'The epic stays open.'
  contains "$ref" 'listing the stopped leaf and every later leaf as queued'
  contains "$ref" 'REASON="plugin sync check failed: $(< <scratch>/plugin-sync-gate.err)"'
  contains "$ref" "and print it in the run's report"
  contains "$ref" 'The leaf that stopped the walk and every leaf after it are counted `queued`.'
  contains "$ref" 'Emit the epic record at this ending as at any other.'
  contains "$ref" "the check is never derived from a leaf's diff"
  contains "$ref" 'in a human-started run, before the root dispatches its step (#2940); in a tree, before the ancestor prechecks E3 runs on its path'
  contains "$ref" 'The queue file is kept, as every chain stop keeps it.'
  contains "$ref" 'resumes with `next`'
  contains "$ref" 'skips the leaves that merged, and reaches the same declared point'
  contains "$ref" 'read it when the Epic flow reaches a leaf or an E4 labelled `needs-plugin-sync`, never up front'
  contains "$ref" 'without the label no check runs and the run never stops for a plugin update'
  contains "$ref" 'An unlabelled leaf is built whatever the installed versions are'
  contains "$ref" 'At each point run, from the repo root:'
  contains "$ref" 'gate --repo "$REPO"'
  contains "$ref" '--issue <the leaf, or the epic before E4> --repo-dir .'
  contains "$ref" "--invocation '<the run's own invocation, verbatim>'"
  contains "$ref" '> <scratch>/plugin-sync-gate.json'
  contains "$ref" '`--invocation` is the command the human, or the pipeline, ran'
  contains "$ref" '**Exit 0** → go on: the issue is unlabelled, or nothing installed is behind.'
  contains "$ref" '**Exit 10** → a plugin is behind: stop as below.'
  contains "$ref" 'The stop happens only between leaves.'
  contains "$ref" 'The walk never goes past the stopped leaf'
  contains "$ref" 'Read it into a variable, in the same Bash call as the command that takes it, and pass the variable'
  contains "$ref" "(a human-started run's root, #2942)"
  contains "$ref" 'write the body of `chain-queue.zsh report` to a file and post that file on the named issue'
  contains "$ref" '--stopped <the leaf, or the epic>'
  contains "$ref" '> <scratch>/plugin-sync-stop.md'
  contains "$ref" 'The body begins `chain stopped: #<I> (paused, not failed) — plugin sync needed:`.'
  contains "$ref" "Print the same text in the run's report."
  contains "$ref" '**Outside a chain** (a pipeline-started run)'
  contains "$ref" 'On an exit 10 `failure_cause` stays `null`'
  contains "$ref" 'In a chain the re-run finds the kept `chain-queue.json`, outside the plugin cache'
  contains "$ref" 'outside a chain the Epic flow is resumable by re-run'
}

@test "gate: unreadable labels, or a labelled issue whose check cannot run, is exit 1, never a go-on" {
  rm -f "$LABELS_FILE"
  printf '#!/usr/bin/env bash\nexit 1\n' > "$STUB/gh"
  run -1 psc gate --repo acme/widget --issue 12 --repo-dir "$R" --invocation x
  contains "$output" "cannot read the labels"
  printf '#!/usr/bin/env bash\necho %s\n' "'[\"needs-plugin-sync\"]'" > "$STUB/gh"
  run -1 psc gate --repo acme/widget --issue 12 --repo-dir "$R" --invocation x
  contains "$output" "cannot read"
  [ "$(printf '%s\n' "$output" | grep -c '"labelled"')" = "0" ]
}

@test "the reference names exit 1 as no verdict, stopped and never paused" {
  ref="$(tr -s '\n ' '  ' < "$REPO_ROOT/development/skills/resolve-issue/reference/plugin-sync.md")"
  contains "$ref" '**Exit 1** → the check could not run (a failed fetch, an unreadable `installed_plugins.json` or manifest, a version that is not X.Y.Z).'
  contains "$ref" 'It is no verdict: stop as below'
}
