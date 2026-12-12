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
# and a stub `gh` that prints the issue's labels.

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
 {"name":"gamma","source":"./gamma"}]}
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
  printf '[]\n' > "$LABELS_FILE"
  cat > "$STUB/gh" <<'EOF'
#!/usr/bin/env bash
[ "$1 $2" = "issue view" ] || exit 9
cat "$LABELS_FILE"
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
}

@test "check: a marketplace plugin with no installed entry is ignored, and so is another marketplace's" {
  installed "{\"alpha@other-market\":$(entry 0.0.1 user),\"gamma@acme-plugins\":$(entry 2.0.0 user)}"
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
  run -10 psc check --repo-dir "$R" --project-dir "$R"
  [ "$(jq -r '.behind[0].scope' <<<"$output")" = "project" ]
}

@test "check: an unreadable installed_plugins.json or a non-X.Y.Z version is exit 1, never a verdict" {
  run -1 psc check --repo-dir "$R"
  contains "$output" "cannot read"
  installed "{\"alpha@acme-plugins\":$(entry 1.2 user)}"
  run -1 psc check --repo-dir "$R"
  contains "$output" "not X.Y.Z"
}

@test "check: a failed fetch is exit 1" {
  installed "{\"alpha@acme-plugins\":$(entry 1.3.0 user)}"
  git -C "$R" remote set-url origin "$BATS_TEST_TMPDIR/nowhere"
  run -1 psc check --repo-dir "$R"
  contains "$output" "fetch"
}

@test "gate: with no needs-plugin-sync label no check runs, even with nothing readable to check" {
  printf '["enhancement"]\n' > "$LABELS_FILE"
  run -0 psc gate --repo acme/widget --issue 12 --repo-dir "$R" --invocation '/development:resolve-issue 10'
  [ "$output" = '{"labelled":false,"checked":false,"behind":[],"reason":null}' ]
}

@test "gate: labelled and every plugin current or newer goes on" {
  printf '["needs-plugin-sync"]\n' > "$LABELS_FILE"
  installed "{\"alpha@acme-plugins\":$(entry 1.3.0 user),\"gamma@acme-plugins\":$(entry 2.5.0 user)}"
  run -0 psc gate --repo acme/widget --issue 12 --repo-dir "$R" --invocation '/development:resolve-issue 10'
  [ "$output" = '{"labelled":true,"checked":true,"behind":[],"reason":null}' ]
}

@test "gate/render: the stop text lists installed → merged, then the four update steps in order, scope and invocation verbatim" {
  printf '["needs-plugin-sync"]\n' > "$LABELS_FILE"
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

@test "in a chain the stop renders 'chain stopped: #N (paused, not failed) — plugin sync needed', keeps the queue, and next returns the stopped entry" {
  printf '["needs-plugin-sync"]\n' > "$LABELS_FILE"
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
}

@test "the Epic flow names both declared points and points at the procedure" {
  # Flattened to one line, so a needle may span the prose's line breaks.
  skill="$(tr -s '\n ' '  ' < "$REPO_ROOT/development/skills/resolve-issue/SKILL.md")"
  contains "$skill" '**A leaf labelled `needs-plugin-sync` is a declared stop point (#3548).**'
  contains "$skill" '**An epic labelled `needs-plugin-sync` checks the installed plugins first'
  ref="$(tr -s '\n ' '  ' < "$REPO_ROOT/development/skills/resolve-issue/reference/plugin-sync.md")"
  contains "$ref" 'before its §0a precheck'
  contains "$ref" 'just before E4'
  contains "$ref" '--reason "<reason>" --pause'
  contains "$ref" 'never `--resume`'
  contains "$skill" 'An unlabelled leaf is never checked'
  contains "$ref" "The JSON's \`reason\` is the stop text, starting \`plugin sync needed:\`."
  contains "$ref" 'the reason `plugin sync check failed: <the'
  contains "$ref" 'The run never updates a plugin itself.'
  contains "$ref" 'On an exit 1 leave out `--pause`.'
  contains "$ref" "post the \`reason\` itself on the"
  contains "$ref" 'the epic record ends `parked`'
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
