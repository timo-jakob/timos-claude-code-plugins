#!/usr/bin/env bats
#
# development-docs/scripts/move-docs-pin.zsh (#3357, epic #3198): move a linked
# docs repository's pin — a submodule marked `reference-docs = true` — to a
# version tag, stage the gitlink, commit nothing, and name the target-architecture
# change ids the move crosses. The docs repository is a local bare repository
# reached by an absolute path, tagged twice, whose invented target architecture
# gains one change in its second version: no network is touched and nothing comes
# from a real docs repository. Every document string of the fixture carries the
# word ZEPHYR, so a leak of document text into the script's output is one grep.

bats_require_minimum_version 1.5.0
load assertions

setup() {
  # a git hook or `rebase --exec` exports these, and `git -C` does not override
  # them: the fixture repos would land in the REAL index
  unset GIT_DIR GIT_WORK_TREE GIT_COMMON_DIR GIT_INDEX_FILE GITHUB_ACTIONS GIT_SSH_COMMAND GIT_SSH
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  MOVE="$REPO_ROOT/development-docs/scripts/move-docs-pin.zsh"
  W="$BATS_TEST_TMPDIR"
  # an isolated git: no signing, a fixed identity, and the file protocol a
  # local submodule remote needs (git refuses it by default since 2.38.1)
  printf '[user]\n\tname = Fixture\n\temail = fixture@example.invalid\n[commit]\n\tgpgsign = false\n[tag]\n\tgpgsign = false\n[init]\n\tdefaultBranch = main\n[protocol "file"]\n\tallow = always\n' > "$W/gitconfig"
  export GIT_CONFIG_GLOBAL="$W/gitconfig" GIT_CONFIG_NOSYSTEM=1
}

TA=docs/architecture/target-architecture.md

# A target architecture whose block lists the change ids given, in order. Every
# document string carries ZEPHYR; `-` as the only id writes `changes: []`.
ta_text() {
  local id first=1
  printf '# ZEPHYR target architecture\n\n<!-- target-architecture:prose:start -->\nZEPHYR prose.\n<!-- target-architecture:prose:end -->\n\n<details>\n<summary>block</summary>\n\n```json\n'
  printf '{"schema": "target-architecture/v1", "provenance": {"generated_by": "ZEPHYR", "generated_at": "2026-11-20T09:00:00Z", "prose_sha256": "0"},\n'
  printf ' "clauses": [{"id": "TA-1", "area": "ZEPHYR-area", "status": "active", "statement": "ZEPHYR-statement"}],\n "changes": ['
  for id in "$@"; do
    [ "$id" = - ] && continue
    [ "$first" = 1 ] || printf ','
    first=0
    printf '\n  {"id": "%s", "date": "2026-11-20", "from": "ZEPHYR-from", "to": "ZEPHYR-to", "rationale": "ZEPHYR-rationale", "affects": ["TA-1"], "evidence": []}' "$id"
  done
  printf ']}\n```\n\n</details>\n'
}

# A bare docs repository at $1 tagged v1.2.0 then v1.10.0. $2 and $3 say what
# each version's target architecture is: a space-separated id list, `none` for
# no file, `broken` for a file whose block is not JSON, `badid` for a block
# whose one change id is free text, or `badschema` for a block of another
# schema. A commit after v1.10.0 stays untagged.
make_docs() {
  local bare="$1" work="$1.work" spec tag i=0
  git init -q "$work"
  mkdir -p "$work/docs/architecture"
  for spec in "$2" "$3"; do
    i=$((i + 1))
    if [ "$i" = 1 ]; then tag=v1.2.0; else tag=v1.10.0; fi
    case "$spec" in
      none) rm -f "$work/$TA"; printf 'release %s\n' "$tag" > "$work/README.md" ;;
      broken) printf '<!-- target-architecture:prose:end -->\n\n```json\n{ ZEPHYR-broken\n```\n' > "$work/$TA" ;;
      badid) ta_text "ZEPHYR free text" > "$work/$TA" ;;
      badschema) ta_text TC-2026-11-2 | sed 's|"target-architecture/v1"|"target-architecture/v2"|' > "$work/$TA" ;;
      *) ta_text $spec > "$work/$TA" ;;
    esac
    git -C "$work" add -A
    git -C "$work" commit -qm "release $tag"
    git -C "$work" tag "$tag"
  done
  printf 'unreleased\n' > "$work/README.md"
  git -C "$work" add -A
  git -C "$work" commit -qm "unreleased work"
  git clone -q --bare "$work" "$bare"
}

# A service repo at $1 linking the bare repository $2 at linked-docs, pinned at
# v1.2.0. $3 sets the reference-docs key (`none` leaves it out).
make_app() {
  local app="$1" bare="$2" key="${3:-true}"
  git init -q "$app"
  printf 'service\n' > "$app/README.md"
  git -C "$app" add -A
  git -C "$app" commit -qm init
  git -C "$app" submodule --quiet add -- "$bare" linked-docs
  git -C "$app/linked-docs" -c advice.detachedHead=false checkout -q --detach "refs/tags/v1.2.0^{commit}"
  [ "$key" = none ] || git -C "$app" config -f .gitmodules submodule.linked-docs.reference-docs "$key"
  git -C "$app" add -A
  git -C "$app" commit -qm "link linked-docs at v1.2.0"
}

tagged() { git -C "$1" rev-parse "refs/tags/$2^{commit}"; }
staged_pin() { git -C "$1" ls-files -s -- linked-docs | awk '{print $2}'; }
head_pin() { git -C "$1" ls-tree HEAD -- linked-docs | awk '{print $3}'; }

move() { zsh "$MOVE" --repo-dir "$1" --submodule linked-docs --to "${2:-v1.10.0}" </dev/null; }

# The state a non-zero exit must leave as it was.
snapshot() {
  {
    git -C "$1" status --porcelain --untracked-files=all
    git -C "$1" ls-files -s
    git -C "$1/linked-docs" rev-parse HEAD 2>/dev/null || echo uninitialised
  } > "$2"
}

# A non-zero exit $1: nothing on stdout, one reason line on stderr, and the
# snapshot $2 of the app $3 unchanged.
stopped_cleanly() {
  [ "$status" -eq "$1" ] || { printf 'exit %s, wanted %s; stderr: %s\n' "$status" "$1" "$stderr" >&2; return 1; }
  [ -z "$output" ]
  [ "$(printf '%s\n' "$stderr" | wc -l | tr -d ' ')" = 1 ]
  starts_with "$stderr" 'move-docs-pin: '
  snapshot "$3" "$W/after"
  diff "$2" "$W/after"
}

# --- the move ------------------------------------------------------------------------

@test "the move: exit 0, the staged gitlink is the new tag's commit, HEAD is unchanged, one change crossed" {
  make_docs "$W/docs.git" "TC-2026-10-1" "TC-2026-10-1 TC-2026-11-2"
  make_app "$W/app" "$W/docs.git"
  local before_head
  before_head="$(git -C "$W/app" rev-parse HEAD)"
  run --separate-stderr move "$W/app"
  [ "$status" -eq 0 ]
  [ -z "$stderr" ]
  [ "$(jq -c 'keys' <<<"$output")" = '["changes_crossed","from_block","from_commit","submodule","to_commit","to_tag"]' ]
  [ "$(jq -c '.changes_crossed' <<<"$output")" = '["TC-2026-11-2"]' ]
  [ "$(jq -r '[.submodule, .to_tag, .from_block] | join(" ")' <<<"$output")" = 'linked-docs v1.10.0 read' ]
  [ "$(jq -r '.from_commit' <<<"$output")" = "$(tagged "$W/docs.git" v1.2.0)" ]
  [ "$(jq -r '.to_commit' <<<"$output")" = "$(tagged "$W/docs.git" v1.10.0)" ]
  [ "$(staged_pin "$W/app")" = "$(tagged "$W/docs.git" v1.10.0)" ]
  [ "$(git -C "$W/app/linked-docs" rev-parse HEAD)" = "$(tagged "$W/docs.git" v1.10.0)" ]
  [ "$(git -C "$W/app" rev-parse HEAD)" = "$before_head" ]
  [ "$(head_pin "$W/app")" = "$(tagged "$W/docs.git" v1.2.0)" ]
  [ "$(git -C "$W/app" status --porcelain)" = 'M  linked-docs' ]
}

@test "changes_crossed keeps the new version's file order and leaves out every id the old version has" {
  make_docs "$W/docs.git" "TC-2026-10-2 TC-2026-10-1" "TC-2026-11-3 TC-2026-10-1 TC-2026-11-1 TC-2026-10-2"
  make_app "$W/app" "$W/docs.git"
  run --separate-stderr move "$W/app"
  [ "$status" -eq 0 ]
  [ "$(jq -c '.changes_crossed' <<<"$output")" = '["TC-2026-11-3","TC-2026-11-1"]' ]
}

@test "a fresh git worktree add: the empty mount is initialised at the recorded pin and the pin is moved" {
  make_docs "$W/docs.git" "TC-2026-10-1" "TC-2026-10-1 TC-2026-11-2"
  make_app "$W/app" "$W/docs.git"
  git -C "$W/app" worktree add -q --detach "$W/wt"
  [ -z "$(ls -A "$W/wt/linked-docs")" ]
  run --separate-stderr move "$W/wt"
  [ "$status" -eq 0 ]
  [ "$(jq -c '.changes_crossed' <<<"$output")" = '["TC-2026-11-2"]' ]
  [ "$(jq -r '.from_commit' <<<"$output")" = "$(tagged "$W/docs.git" v1.2.0)" ]
  [ "$(staged_pin "$W/wt")" = "$(tagged "$W/docs.git" v1.10.0)" ]
  [ "$(git -C "$W/wt/linked-docs" rev-parse HEAD)" = "$(tagged "$W/docs.git" v1.10.0)" ]
}

@test "already at the tag: exit 0, nothing staged, from_commit equals to_commit, changes_crossed []" {
  make_docs "$W/docs.git" "TC-2026-10-1" "TC-2026-10-1 TC-2026-11-2"
  make_app "$W/app" "$W/docs.git"
  run --separate-stderr move "$W/app" v1.2.0
  [ "$status" -eq 0 ]
  [ "$(jq -r '.from_commit == .to_commit' <<<"$output")" = true ]
  [ "$(jq -c '.changes_crossed' <<<"$output")" = '[]' ]
  [ -z "$(git -C "$W/app" status --porcelain)" ]
}

# --- the old and the new block -------------------------------------------------------

@test "an absent old block: from_block absent, every change id of the new version listed" {
  make_docs "$W/docs.git" none "TC-2026-10-1 TC-2026-11-2"
  make_app "$W/app" "$W/docs.git"
  run --separate-stderr move "$W/app"
  [ "$status" -eq 0 ]
  [ "$(jq -r '.from_block' <<<"$output")" = absent ]
  [ "$(jq -c '.changes_crossed' <<<"$output")" = '["TC-2026-10-1","TC-2026-11-2"]' ]
}

@test "an unreadable old block: from_block unreadable, every change id of the new version listed" {
  make_docs "$W/docs.git" broken "TC-2026-10-1 TC-2026-11-2"
  make_app "$W/app" "$W/docs.git"
  run --separate-stderr move "$W/app"
  [ "$status" -eq 0 ]
  [ "$(jq -r '.from_block' <<<"$output")" = unreadable ]
  [ "$(jq -c '.changes_crossed' <<<"$output")" = '["TC-2026-10-1","TC-2026-11-2"]' ]
}

@test "no file at the new tag: the pin is moved and changes_crossed is [], whatever the old version held" {
  make_docs "$W/docs.git" "TC-2026-10-1" none
  make_app "$W/app" "$W/docs.git"
  run --separate-stderr move "$W/app"
  [ "$status" -eq 0 ]
  [ "$(jq -r '.from_block' <<<"$output")" = read ]
  [ "$(jq -c '.changes_crossed' <<<"$output")" = '[]' ]
  [ "$(staged_pin "$W/app")" = "$(tagged "$W/docs.git" v1.10.0)" ]
}

@test "a new block with no change is readable: [] crossed" {
  make_docs "$W/docs.git" "TC-2026-10-1" "-"
  make_app "$W/app" "$W/docs.git"
  run --separate-stderr move "$W/app"
  [ "$status" -eq 0 ]
  [ "$(jq -c '.changes_crossed' <<<"$output")" = '[]' ]
}

# --- the stops -----------------------------------------------------------------------

@test "exit 6: a new block whose change id is free text is unreadable and the pin is not moved" {
  make_docs "$W/docs.git" "TC-2026-10-1" badid
  make_app "$W/app" "$W/docs.git"
  snapshot "$W/app" "$W/before"
  run --separate-stderr move "$W/app"
  stopped_cleanly 6 "$W/before" "$W/app"
  [ "$(git -C "$W/app/linked-docs" rev-parse HEAD)" = "$(tagged "$W/docs.git" v1.2.0)" ]
}

@test "exit 6: a new block that is not JSON is unreadable and the pin is not moved" {
  make_docs "$W/docs.git" "TC-2026-10-1" broken
  make_app "$W/app" "$W/docs.git"
  snapshot "$W/app" "$W/before"
  run --separate-stderr move "$W/app"
  stopped_cleanly 6 "$W/before" "$W/app"
}

@test "exit 6: a new block whose month is 13 is unreadable" {
  make_docs "$W/docs.git" "TC-2026-10-1" "TC-2026-13-1"
  make_app "$W/app" "$W/docs.git"
  snapshot "$W/app" "$W/before"
  run --separate-stderr move "$W/app"
  stopped_cleanly 6 "$W/before" "$W/app"
}

@test "exit 6: a new block whose schema is not target-architecture/v1 is unreadable and the pin is not moved" {
  make_docs "$W/docs.git" "TC-2026-10-1" badschema
  make_app "$W/app" "$W/docs.git"
  snapshot "$W/app" "$W/before"
  run --separate-stderr move "$W/app"
  stopped_cleanly 6 "$W/before" "$W/app"
  [ "$(git -C "$W/app/linked-docs" rev-parse HEAD)" = "$(tagged "$W/docs.git" v1.2.0)" ]
}

@test "no document text on stdout or stderr: not on a success, not on an exit 6" {
  make_docs "$W/docs.git" "TC-2026-10-1" "TC-2026-10-1 TC-2026-11-2"
  make_app "$W/app" "$W/docs.git"
  run --separate-stderr move "$W/app"
  [ "$status" -eq 0 ]
  lacks "$output$stderr" 'ZEPHYR'
  make_docs "$W/bad.git" "TC-2026-10-1" badid
  make_app "$W/app2" "$W/bad.git"
  run --separate-stderr move "$W/app2"
  [ "$status" -eq 6 ]
  lacks "$output$stderr" 'ZEPHYR'
}

@test "exit 2: usage errors print one line, nothing on stdout, and change nothing" {
  make_docs "$W/docs.git" "TC-2026-10-1" "TC-2026-10-1 TC-2026-11-2"
  make_app "$W/app" "$W/docs.git"
  snapshot "$W/app" "$W/before"
  run --separate-stderr zsh "$MOVE"
  stopped_cleanly 2 "$W/before" "$W/app"
  run --separate-stderr zsh "$MOVE" --repo-dir "$W/app" --submodule linked-docs
  stopped_cleanly 2 "$W/before" "$W/app"
  run --separate-stderr zsh "$MOVE" --repo-dir "$W/app" --submodule linked-docs --to v1.10.0 --extra
  stopped_cleanly 2 "$W/before" "$W/app"
  run --separate-stderr zsh "$MOVE" --repo-dir "$W/app" --submodule linked-docs --to 'v1..0'
  stopped_cleanly 2 "$W/before" "$W/app"
  run --separate-stderr zsh "$MOVE" --repo-dir "$W/app/linked-docs/.." --submodule linked-docs --to -v1
  stopped_cleanly 2 "$W/before" "$W/app"
  mkdir "$W/app/sub"
  run --separate-stderr zsh "$MOVE" --repo-dir "$W/app/sub" --submodule linked-docs --to v1.10.0
  [ "$status" -eq 2 ]
  contains "$stderr" 'not the top of a git work tree'
}

@test "exit 3: an unmarked submodule, a key set to false and a path that is no submodule are not moved" {
  make_docs "$W/docs.git" "TC-2026-10-1" "TC-2026-10-1 TC-2026-11-2"
  make_app "$W/app" "$W/docs.git" none
  snapshot "$W/app" "$W/before"
  run --separate-stderr move "$W/app"
  stopped_cleanly 3 "$W/before" "$W/app"
  make_app "$W/app2" "$W/docs.git" false
  snapshot "$W/app2" "$W/before2"
  run --separate-stderr move "$W/app2"
  stopped_cleanly 3 "$W/before2" "$W/app2"
  run --separate-stderr zsh "$MOVE" --repo-dir "$W/app2" --submodule README.md --to v1.10.0
  [ "$status" -eq 3 ]
}

@test "exit 4: a tag the remote does not have" {
  make_docs "$W/docs.git" "TC-2026-10-1" "TC-2026-10-1 TC-2026-11-2"
  make_app "$W/app" "$W/docs.git"
  snapshot "$W/app" "$W/before"
  run --separate-stderr move "$W/app" v9.9.9
  stopped_cleanly 4 "$W/before" "$W/app"
}

@test "exit 5: an untracked file, an uncommitted edit or a checkout off the pin in the mount" {
  make_docs "$W/docs.git" "TC-2026-10-1" "TC-2026-10-1 TC-2026-11-2"
  make_app "$W/app" "$W/docs.git"
  printf 'scratch\n' > "$W/app/linked-docs/scratch.txt"
  snapshot "$W/app" "$W/before"
  run --separate-stderr move "$W/app"
  stopped_cleanly 5 "$W/before" "$W/app"
  rm "$W/app/linked-docs/scratch.txt"
  printf 'edited\n' >> "$W/app/linked-docs/$TA"
  snapshot "$W/app" "$W/before"
  run --separate-stderr move "$W/app"
  stopped_cleanly 5 "$W/before" "$W/app"
  git -C "$W/app/linked-docs" checkout -q -- .
  git -C "$W/app/linked-docs" -c advice.detachedHead=false checkout -q --detach "refs/tags/v1.10.0^{commit}"
  snapshot "$W/app" "$W/before"
  run --separate-stderr move "$W/app"
  stopped_cleanly 5 "$W/before" "$W/app"
}

@test "exit 5: a gitlink change staged already" {
  make_docs "$W/docs.git" "TC-2026-10-1" "TC-2026-10-1 TC-2026-11-2"
  make_app "$W/app" "$W/docs.git"
  git -C "$W/app" update-index --cacheinfo "160000,$(tagged "$W/docs.git" v1.10.0),linked-docs"
  snapshot "$W/app" "$W/before"
  run --separate-stderr move "$W/app"
  stopped_cleanly 5 "$W/before" "$W/app"
}

@test "exit 7: an initialised mount whose remote cannot be reached" {
  make_docs "$W/docs.git" "TC-2026-10-1" "TC-2026-10-1 TC-2026-11-2"
  make_app "$W/app" "$W/docs.git"
  mv "$W/docs.git" "$W/docs.gone"
  snapshot "$W/app" "$W/before"
  run --separate-stderr move "$W/app"
  stopped_cleanly 7 "$W/before" "$W/app"
}

@test "exit 7: an empty mount whose clone fails stays empty" {
  make_docs "$W/docs.git" "TC-2026-10-1" "TC-2026-10-1 TC-2026-11-2"
  make_app "$W/app" "$W/docs.git"
  git -C "$W/app" worktree add -q --detach "$W/wt"
  mv "$W/docs.git" "$W/docs.gone"
  snapshot "$W/wt" "$W/before"
  run --separate-stderr move "$W/wt"
  stopped_cleanly 7 "$W/before" "$W/wt"
  [ -z "$(ls -A "$W/wt/linked-docs")" ]
}

@test "exit 5: an uninitialised mount that holds files is not initialised, and its files stay" {
  make_docs "$W/docs.git" "TC-2026-10-1" "TC-2026-10-1 TC-2026-11-2"
  make_app "$W/app" "$W/docs.git"
  git -C "$W/app" worktree add -q --detach "$W/wt"
  printf 'kept\n' > "$W/wt/linked-docs/leftover.txt"
  mv "$W/docs.git" "$W/docs.gone"
  snapshot "$W/wt" "$W/before"
  run --separate-stderr move "$W/wt"
  stopped_cleanly 5 "$W/before" "$W/wt"
  [ "$(cat "$W/wt/linked-docs/leftover.txt")" = kept ]
}

@test "never prompts: ssh runs in batch mode with no terminal prompt and no askpass, core.sshCommand carried" {
  make_docs "$W/docs.git" "TC-2026-10-1" "TC-2026-10-1 TC-2026-11-2"
  make_app "$W/app" "$W/docs.git"
  git -C "$W/app/linked-docs" config remote.origin.url ssh://fixture.invalid/docs.git
  mkdir "$W/bin"
  printf '#!/bin/sh\nprintf "%%s\\n" "args: $*" "GIT_TERMINAL_PROMPT=$GIT_TERMINAL_PROMPT" "GIT_ASKPASS=$GIT_ASKPASS" "SSH_ASKPASS=$SSH_ASKPASS" >> "$SSH_RECORD"\nexit 255\n' > "$W/bin/ssh"
  chmod +x "$W/bin/ssh"
  snapshot "$W/app" "$W/before"
  run --separate-stderr env PATH="$W/bin:$PATH" SSH_RECORD="$W/ssh.log" zsh "$MOVE" --repo-dir "$W/app" --submodule linked-docs --to v1.10.0
  stopped_cleanly 7 "$W/before" "$W/app"
  contains "$(cat "$W/ssh.log")" 'args: -o BatchMode=yes'
  contains "$(cat "$W/ssh.log")" 'GIT_TERMINAL_PROMPT=0'
  contains "$(cat "$W/ssh.log")" 'GIT_ASKPASS=false'
  contains "$(cat "$W/ssh.log")" 'SSH_ASKPASS=false'
  git -C "$W/app" config core.sshCommand 'ssh -o FixtureOpt=1'
  run --separate-stderr env PATH="$W/bin:$PATH" SSH_RECORD="$W/ssh2.log" zsh "$MOVE" --repo-dir "$W/app" --submodule linked-docs --to v1.10.0
  stopped_cleanly 7 "$W/before" "$W/app"
  contains "$(cat "$W/ssh2.log")" 'args: -o FixtureOpt=1 -o BatchMode=yes'
}

@test "exit 1: a stage that fails after the checkout is undone, the mount back at the pin and the index as it was" {
  make_docs "$W/docs.git" "TC-2026-10-1" "TC-2026-10-1 TC-2026-11-2"
  make_app "$W/app" "$W/docs.git"
  mkdir "$W/bin"
  # every call goes to the real git; the gitlink add runs too, then reports failure
  printf '#!/bin/sh\ncase " $* " in *" --literal-pathspecs add -- linked-docs "*) "%s" "$@"; exit 1 ;; esac\nexec "%s" "$@"\n' "$(command -v git)" "$(command -v git)" > "$W/bin/git"
  chmod +x "$W/bin/git"
  snapshot "$W/app" "$W/before"
  run --separate-stderr env PATH="$W/bin:$PATH" zsh "$MOVE" --repo-dir "$W/app" --submodule linked-docs --to v1.10.0
  stopped_cleanly 1 "$W/before" "$W/app"
  [ "$(git -C "$W/app/linked-docs" rev-parse HEAD)" = "$(tagged "$W/docs.git" v1.2.0)" ]
}

@test "exit 1: jq missing is an internal failure that changes nothing" {
  make_docs "$W/docs.git" "TC-2026-10-1" "TC-2026-10-1 TC-2026-11-2"
  make_app "$W/app" "$W/docs.git"
  mkdir "$W/bin"
  ln -s "$(command -v git)" "$W/bin/git"
  snapshot "$W/app" "$W/before"
  run --separate-stderr env PATH="$W/bin" "$(command -v zsh)" "$MOVE" --repo-dir "$W/app" --submodule linked-docs --to v1.10.0
  stopped_cleanly 1 "$W/before" "$W/app"
  contains "$stderr" 'jq'
}

@test "the script's header states every exit code the story names" {
  local head
  head="$(sed -n '1,/^emulate/p' "$MOVE")"
  contains "$head" '#   exit 0 — moved, or already at the tag'
  contains "$head" '#   exit 1 — internal failure: git or jq missing'
  contains "$head" '#   exit 2 — usage error'
  contains "$head" '#   exit 3 — the submodule is not marked `reference-docs`'
  contains "$head" '#   exit 4 — the tag does not exist in the remote'
  contains "$head" '#   exit 5 — the submodule has local changes'
  contains "$head" '#   exit 6 — the target architecture file at the new tag has no readable block;'
  contains "$head" '#   exit 7 — the remote cannot be reached, credentials the session lacks'
  contains "$head" 'it calls no script outside development-docs/.'
}
