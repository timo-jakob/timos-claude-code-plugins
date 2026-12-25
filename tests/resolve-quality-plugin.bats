#!/usr/bin/env bats
#
# quality-plugin.zsh (#3834): a resolve-issue run in an adopted repo finds the
# installed `quality` plugin from Claude Code's install record, as §E4 reads it,
# and never from the plugin cache, where stale version directories stay.
#
# Each case builds a throwaway main checkout with a worktree, a CLAUDE_CONFIG_DIR
# holding installed_plugins.json, and plugin directories under a fake cache.

bats_require_minimum_version 1.5.0
load assertions

setup() {
  unset GIT_DIR GIT_WORK_TREE GIT_COMMON_DIR GIT_INDEX_FILE GITHUB_ACTIONS
  export HOME="$BATS_TEST_TMPDIR/home"
  mkdir -p "$HOME"
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  QP="$REPO_ROOT/development/skills/resolve-issue/scripts/quality-plugin.zsh"

  export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
  MAIN="$BATS_TEST_TMPDIR/shop"
  git init -q -b main "$MAIN"
  git -C "$MAIN" commit -q --allow-empty -m init
  WT="$BATS_TEST_TMPDIR/shop-wt"
  git -C "$MAIN" worktree add -q -b feat/1 "$WT"

  export CLAUDE_CONFIG_DIR="$BATS_TEST_TMPDIR/cfg"
  mkdir -p "$CLAUDE_CONFIG_DIR/plugins"
  INST="$CLAUDE_CONFIG_DIR/plugins/installed_plugins.json"
  CACHE="$CLAUDE_CONFIG_DIR/plugins/cache/timos-claude-code-plugins/quality"
}

plugin_dir() {
  mkdir -p "$CACHE/$1/.claude-plugin"
  printf '{"name":"quality","version":"%s"}\n' "$1" > "$CACHE/$1/.claude-plugin/plugin.json"
  printf '%s' "$CACHE/$1"
}

# installed '<the quality entries as a JSON array>'
installed() { printf '{"version":2,"plugins":{"quality@timos-claude-code-plugins":%s}}\n' "$1" > "$INST"; }

@test "a user-scope entry is found, and printed as its directory" {
  d="$(plugin_dir 0.3.0)"
  installed "[{\"scope\":\"user\",\"version\":\"0.3.0\",\"installPath\":\"$d\"}]"
  run zsh "$QP" path --repo-dir "$WT"
  [ "$status" -eq 0 ]
  [ "$output" = "$(cd "$d" && pwd -P)" ]
}

@test "a project-scope entry for the main checkout is found from its worktree, and wins over a user-scope one" {
  u="$(plugin_dir 0.2.0)"
  p="$(plugin_dir 0.3.0)"
  installed "[{\"scope\":\"user\",\"installPath\":\"$u\"},{\"scope\":\"project\",\"installPath\":\"$p\",\"projectPath\":\"$MAIN\"}]"
  run zsh "$QP" path --repo-dir "$WT"
  [ "$status" -eq 0 ]
  [ "$output" = "$(cd "$p" && pwd -P)" ]
  # and in the other order, so the last entry listed is not what wins
  installed "[{\"scope\":\"project\",\"installPath\":\"$p\",\"projectPath\":\"$MAIN\"},{\"scope\":\"user\",\"installPath\":\"$u\"}]"
  run zsh "$QP" path --repo-dir "$WT"
  [ "$status" -eq 0 ]
  [ "$output" = "$(cd "$p" && pwd -P)" ]
}

@test "a project-scope entry for another project does not apply" {
  p="$(plugin_dir 0.3.0)"
  installed "[{\"scope\":\"project\",\"installPath\":\"$p\",\"projectPath\":\"$BATS_TEST_TMPDIR/elsewhere\"}]"
  run -3 zsh "$QP" path --repo-dir "$WT"
  contains "$output" "no quality@timos-claude-code-plugins entry applies"
}

@test "no entry is exit 3, and so is no install record at all" {
  printf '{"version":2,"plugins":{"development@timos-claude-code-plugins":[]}}\n' > "$INST"
  run -3 --separate-stderr zsh "$QP" path --repo-dir "$WT"
  [ -z "$output" ]
  contains "$stderr" "not installed: no quality@timos-claude-code-plugins entry"
  rm -f "$INST"
  run -3 --separate-stderr zsh "$QP" path --repo-dir "$WT"
  [ -z "$output" ]
  contains "$stderr" "not installed: no install record"
}

@test "a stale cache directory with no entry is exit 3: the cache is never read" {
  plugin_dir 0.1.0 >/dev/null
  printf '{"version":2,"plugins":{}}\n' > "$INST"
  run -3 --separate-stderr zsh "$QP" path --repo-dir "$WT"
  [ -z "$output" ]
  contains "$stderr" "not installed"
}

@test "an entry whose directory is gone is exit 3" {
  installed "[{\"scope\":\"user\",\"installPath\":\"$CACHE/0.0.9\"}]"
  run -3 --separate-stderr zsh "$QP" path --repo-dir "$WT"
  [ -z "$output" ]
  contains "$stderr" "directory is gone"
}

@test "a malformed install record is exit 1, and usage errors are exit 2" {
  printf 'not json\n' > "$INST"
  run -1 zsh "$QP" path --repo-dir "$WT"
  run -2 zsh "$QP"
  run -2 zsh "$QP" where
  run -2 zsh "$QP" path --repo-dir
  run -2 zsh "$QP" path --repo-dir "$WT" --repo-dir "$WT"
  run -2 zsh "$QP" path --bogus
  run -2 zsh "$QP" path --repo-dir "$BATS_TEST_TMPDIR/none"
}

@test "--help prints the usage and exits 0" {
  run zsh "$QP" --help
  [ "$status" -eq 0 ]
  contains "$output" "usage: quality-plugin.zsh path [--repo-dir DIR]"
}
