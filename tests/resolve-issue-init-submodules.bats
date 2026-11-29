#!/usr/bin/env bats
#
# development/skills/resolve-issue/scripts/init-submodules.zsh — a resolve-issue
# work tree's git submodules are ready before its first gate (#3080). What these
# pin down, against real local repos in a temp dir (no network):
#
#   * WITH .gitmodules — a fresh clone's submodule is initialised: a file inside
#     it is present after the script, absent before.
#   * WITHOUT .gitmodules — no `git submodule` command runs at all, and the
#     script reports `none`.
#   * FAILURE — an update that cannot fetch exits 3 and says environment error,
#     not a red gate, quoting git's stderr.
#   * WIRING — §1 runs it after the branch, the §0a --resume checkout and the
#     checkpoint resume run it before §1b, and a chain step's worktree gets it.
#   * REFINE-ISSUE (#3400) — refine-issue's Step 1 runs it before the
#     readiness-stamp check, with one exit-3 ending per mode; on a fresh clone
#     that links a docs submodule, the target-architecture lookup exits 4
#     before the script and finds the linked file after it.

bats_require_minimum_version 1.5.0

load assertions

setup() {
  # a git hook or `rebase --exec` exports these, and `git -C` does not override
  # them: the fixture repos' init/add would land in the REAL index
  unset GIT_DIR GIT_WORK_TREE GIT_COMMON_DIR GIT_INDEX_FILE
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  SKILL_DIR="$REPO_ROOT/development/skills/resolve-issue"
  S="$SKILL_DIR/scripts/init-submodules.zsh"
  T="$BATS_TEST_TMPDIR"
  export GIT_CONFIG_NOSYSTEM=1 HOME="$T/home"
  mkdir -p "$HOME"
  git config --global user.name t
  git config --global user.email t@example.invalid
  git config --global init.defaultBranch main
  git config --global commit.gpgsign false
  # a local path submodule is a `file` transport, which git refuses by default
  git config --global protocol.file.allow always
}

# new_repo <dir> <file> — a repo with one commit adding <file>
new_repo() {
  git init -q "$1"
  printf '%s\n' "$2" > "$1/$2"
  git -C "$1" add "$2"
  git -C "$1" commit -q -m "add $2"
}

# super_with_sub — $T/super records $T/sub at vendor/sub; $T/clone is a fresh
# clone of it whose submodule is NOT initialised (a new work tree's state)
super_with_sub() {
  new_repo "$T/sub" inside.txt
  new_repo "$T/super" top.txt
  git -C "$T/super" submodule -q add "$T/sub" vendor/sub 2>/dev/null
  git -C "$T/super" commit -q -m "add submodule"
  git clone -q "$T/super" "$T/clone" 2>/dev/null
}

@test "#3080 with .gitmodules: the submodule is initialised, a file inside it present" {
  super_with_sub
  [ ! -e "$T/clone/vendor/sub/inside.txt" ]
  run zsh "$S" --repo-dir "$T/clone"
  [ "$status" -eq 0 ]
  [ "$output" = '{"submodules":"initialised"}' ]
  [ -f "$T/clone/vendor/sub/inside.txt" ]
}

@test "#3080 with .gitmodules: a subdirectory as --repo-dir initialises from the top" {
  super_with_sub
  mkdir -p "$T/clone/deep"
  run zsh "$S" --repo-dir "$T/clone/deep"
  [ "$status" -eq 0 ]
  [ -f "$T/clone/vendor/sub/inside.txt" ]
}

@test "#3080 without .gitmodules: no git submodule command runs, and the report is none" {
  new_repo "$T/plain" a.txt
  # a git on PATH that logs every invocation, then runs the real one
  local real; real="$(command -v git)"
  mkdir -p "$T/bin"
  printf '#!/bin/sh\nprintf "%%s\\n" "$*" >> "%s/git.log"\nexec "%s" "$@"\n' "$T" "$real" > "$T/bin/git"
  chmod +x "$T/bin/git"
  : > "$T/git.log"
  PATH="$T/bin:$PATH" run zsh "$S" --repo-dir "$T/plain"
  [ "$status" -eq 0 ]
  [ "$output" = '{"submodules":"none"}' ]
  # the stub did see the script (the log is not vacuously empty)...
  [ -s "$T/git.log" ]
  # ...and none of its calls was a submodule command
  run grep -c submodule "$T/git.log"
  [ "$output" = 0 ]
}

@test "#3080 failure: an update that cannot fetch exits 3 as an environment error" {
  super_with_sub
  # the recorded URL now points nowhere, so the clone of the submodule fails
  git -C "$T/clone" config -f .gitmodules submodule.vendor/sub.url "$T/missing.git"
  rm -rf "$T/sub"
  run --separate-stderr zsh "$S" --repo-dir "$T/clone"
  [ "$status" -eq 3 ]
  [ -z "$output" ]
  contains "$stderr" 'environment error, not a red gate: git submodule update --init --recursive failed'
  # git's own stderr is quoted, so the cause is visible
  contains "$stderr" 'missing.git'
  [ ! -e "$T/clone/vendor/sub/inside.txt" ]
}

@test "#3080 usage: a missing or unknown flag, or a non-repo, is exit 2" {
  run zsh "$S"
  [ "$status" -eq 2 ]
  run zsh "$S" --bogus
  [ "$status" -eq 2 ]
  run zsh "$S" --repo-dir
  [ "$status" -eq 2 ]
  mkdir -p "$T/notrepo"
  run --separate-stderr zsh "$S" --repo-dir "$T/notrepo"
  [ "$status" -eq 2 ]
  contains "$stderr" 'not a git work tree'
}

@test "#3080 wiring: §1, the --resume checkouts and a chain step's worktree run it before the gate" {
  local skill ckpt steps
  skill="$(tr '\n' ' ' < "$SKILL_DIR/SKILL.md" | tr -s ' ')"
  contains "$skill" '"<skill-base-dir>/scripts/init-submodules.zsh" --repo-dir .'
  contains "$skill" '# then ready the tree'"'"'s submodules before any gate (#3080): exit 3 is an environment error, never a red gate — stop "<skill-base-dir>/scripts/init-submodules.zsh" --repo-dir .'
  contains "$skill" 'Then enter the interactive extension with the marker (`reference/interactive/extension.md`). Run §1'"'"'s `init-submodules.zsh` on that checkout before its first gate (#3080).'
  ckpt="$(tr '\n' ' ' < "$SKILL_DIR/reference/checkpoint.md" | tr -s ' ')"
  contains "$ckpt" 'Then make its submodules ready with `init-submodules.zsh`, as §1 does after a fresh branch (#3080): its exit 3 is an environment error, never a red gate, so report it as one, emit the run'"'"'s record as `failed` and stop. Then run §1b.'
  steps="$(tr '\n' ' ' < "$SKILL_DIR/reference/chain-steps.md" | tr -s ' ')"
  contains "$steps" 'Either way the step'"'"'s §1 runs `init-submodules.zsh` in that work tree before its first gate (#3080)'
  contains "$steps" 'a submodule initialisation that exits 3, an environment error (#3080);'
}

@test "#3400 refine-issue: Step 1 runs it before the stamp check, with an exit-3 ending per mode" {
  local f="$REPO_ROOT/development/skills/refine-issue/SKILL.md" s1 cmd stamp s2 ri
  s1=$(grep -n '^## Step 1 — diagnose' "$f" | cut -d: -f1)
  cmd=$(grep -nF '"<skill-base-dir>/../resolve-issue/scripts/init-submodules.zsh" --repo-dir .' "$f" | head -1 | cut -d: -f1)
  stamp=$(grep -nF '**First, reuse a still-valid readiness stamp (#2956).**' "$f" | cut -d: -f1)
  s2=$(grep -n '^## Step 2 — the refinement loop' "$f" | cut -d: -f1)
  [ -n "$s1" ] && [ -n "$cmd" ] && [ -n "$stamp" ] && [ -n "$s2" ]
  [ "$s1" -lt "$cmd" ]
  [ "$cmd" -lt "$stamp" ]
  [ "$stamp" -lt "$s2" ]
  ri="$(tr '\n' ' ' < "$f" | tr -s ' ')"
  contains "$ri" '**Before the readiness-stamp check, ready the work tree'"'"'s submodules (#3400).**'
  contains "$ri" 'When Step 0 found no git work tree (`REPO_ROOT` is empty), skip it.'
  contains "$ri" 'In a repo without `.gitmodules` it runs no submodule command and changes nothing.'
  contains "$ri" 'In a repo with one it checks out the recorded commit in every declared submodule, one already initialised on another commit included. That is intended: the lookup stops on a submodule that is off its pin. So when the script prints `{"submodules":"initialised"}`, say that in one line.'
  contains "$ri" 'It runs wherever Step 1 runs as written: a direct run, each child of an epic walk, `--follow-up` mode and a chained first dispatch.'
  contains "$ri" 'Step 4'"'"'s re-gate and a chained re-dispatch do not run it again.'
  contains "$ri" 'stamps nothing. `STATE_OUTCOME` stays empty, so Step 7 skips the record.'
  contains "$ri" '- **Exit 0** → go on to the stamp check below, unchanged.'
  contains "$ri" '- **A direct run** relays the script'"'"'s stderr, runs no stamp check, spawns neither the gate nor the refiner, changes no label and stamps nothing. `STATE_OUTCOME` stays empty, so Step 7 skips the record. In an epic walk this ends that child'"'"'s flow the same way.'
  contains "$ri" '- **A chained run** returns `stopped` through `chain-result.zsh emit`, with the reason `init-submodules.zsh exited 3: <the script'"'"'s stderr>`. It writes nothing to GitHub and emits no Step 7 record'
  contains "$ri" '- **`--follow-up` mode** reports the script'"'"'s stderr and writes nothing: no refine-auto note, no label change, no record. The label stays.'
  contains "$ri" '- **Exit 2** is your own malformed call: fix it and re-run once. A second exit 2 ends as exit 3 does in that mode.'
  contains "$ri" 'Step 1'"'"'s `init-submodules.zsh` exit 3 is the other exception: its `stopped` records nothing, since an environment error is no refinement stall.'
}

@test "#3400 a fresh clone linking a docs submodule: the lookup exits 4 before the script, finds it linked after" {
  local lookup="$REPO_ROOT/development/scripts/reference-docs/resolve-reference-doc.zsh"
  local doc="docs/architecture/target-architecture.md"
  git init -q "$T/docs"
  mkdir -p "$T/docs/docs/architecture"
  printf '# Target architecture\n\nServices talk gRPC inside, REST outside.\n' > "$T/docs/$doc"
  git -C "$T/docs" add -- "$doc"
  git -C "$T/docs" commit -q -m "target architecture v1"
  new_repo "$T/super" top.txt
  git -C "$T/super" submodule -q add "$T/docs" arch-docs 2>/dev/null
  git -C "$T/super" commit -q -m "link the docs repository"
  git clone -q "$T/super" "$T/clone" 2>/dev/null
  # the clone has no target-architecture file of its own
  [ ! -e "$T/clone/$doc" ]
  run --separate-stderr zsh "$lookup" --repo-dir "$T/clone" "$doc"
  [ "$status" -eq 4 ]
  contains "$stderr" 'submodule not initialised: arch-docs'
  run zsh "$S" --repo-dir "$T/clone"
  [ "$status" -eq 0 ]
  [ "$output" = '{"submodules":"initialised"}' ]
  run --separate-stderr zsh "$lookup" --repo-dir "$T/clone" "$doc"
  [ "$status" -eq 0 ]
  jq -e --arg c "$(git -C "$T/docs" rev-parse HEAD)" \
    '.origin == "linked" and .submodule == "arch-docs" and .pinned_commit == $c' <<<"$output"
}
