#!/usr/bin/env bats
#
# The `linked_docs_pin` tool of gather-docs-findings.zsh (#3356, epic #3198): a
# linked docs repository — a submodule marked `reference-docs = true` (#3355) —
# whose pin is not at the newest version tag of its remote. The "remote" is a
# local bare repository reached by an absolute path, so no network is touched and
# nothing comes from a real docs repository. tests/gather-docs.bats keeps the
# c4_drift cases; ARCHITECTURE.md's *The `linked_docs_pin` maintenance source* is
# the rule pinned at the bottom.

bats_require_minimum_version 1.5.0
load assertions

setup() {
  # a git hook or `rebase --exec` exports these, and `git -C` does not override
  # them: the fixture repos would land in the REAL index
  unset GIT_DIR GIT_WORK_TREE GIT_COMMON_DIR GIT_INDEX_FILE GITHUB_ACTIONS GIT_SSH_COMMAND GIT_SSH
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  GATHER="$REPO_ROOT/development/skills/maintenance/scripts/gather-docs-findings.zsh"
  LINK="$REPO_ROOT/development/skills/bootstrap/scripts/link-reference-docs.zsh"
  W="$BATS_TEST_TMPDIR"
  # an isolated git: no signing, a fixed identity, and the file protocol a
  # local submodule remote needs (git refuses it by default since 2.38.1)
  printf '[user]\n\tname = Fixture\n\temail = fixture@example.invalid\n[commit]\n\tgpgsign = false\n[tag]\n\tgpgsign = false\n[init]\n\tdefaultBranch = main\n[protocol "file"]\n\tallow = always\n' > "$W/gitconfig"
  export GIT_CONFIG_GLOBAL="$W/gitconfig" GIT_CONFIG_NOSYSTEM=1
}

# A bare docs repository at $1, one commit per argument after it; an argument
# `a+b` puts both tags on one commit. ANNOTATED=1 makes every tag annotated.
make_docs() {
  local bare="$1" work="$1.work" spec t
  shift
  git init -q "$work"
  for spec in "$@"; do
    printf '# Target architecture %s\n' "$spec" > "$work/target-architecture.md"
    git -C "$work" add -A
    git -C "$work" commit -qm "release $spec"
    for t in ${spec//+/ }; do
      if [ "${ANNOTATED-}" = 1 ]; then git -C "$work" tag -a -m "$t" "$t"; else git -C "$work" tag "$t"; fi
    done
  done
  printf 'unreleased\n' > "$work/target-architecture.md"
  git -C "$work" commit -qam "unreleased work"
  git clone -q --bare "$work" "$bare"
}

# Add a commit to the bare docs repository $1, tagged $2.
tag_more() {
  local work="$1.work"
  printf '# Target architecture %s\n' "$2" > "$work/target-architecture.md"
  git -C "$work" commit -qam "release $2"
  git -C "$work" tag "$2"
  git -C "$work" push -q "$1" main "refs/tags/$2"
}

# A service repo at $1 with one commit.
make_app() {
  git init -q "$1"
  printf 'service\n' > "$1/README.md"
  git -C "$1" add -A
  git -C "$1" commit -qm init
}

# Mount the bare repository $3 at $2 in the app $1, check out the commit of tag
# $4, set the reference-docs key to $5 (`none` leaves it out) and commit.
link_at() {
  local app="$1" mount="$2" bare="$3" tag="$4" key="${5:-true}"
  git -C "$app" submodule --quiet add -- "$bare" "$mount"
  git -C "$app/$mount" -c advice.detachedHead=false checkout -q --detach "refs/tags/$tag^{commit}"
  [ "$key" = none ] || git -C "$app" config -f .gitmodules "submodule.$mount.reference-docs" "$key"
  git -C "$app" add -A
  git -C "$app" commit -qm "link $mount at $tag"
}

tagged_commit() { git -C "$1" rev-parse "refs/tags/$2^{commit}"; }

gather() { zsh "$GATHER" "$1" </dev/null; }

# --- the finding --------------------------------------------------------------------

@test "a marked submodule pinned at v1.2.0 behind v1.10.0 yields exactly one finding with every key" {
  make_docs "$W/docs.git" v1.2.0 v1.10.0
  make_app "$W/app"
  link_at "$W/app" linked-docs "$W/docs.git" v1.2.0
  run --separate-stderr gather "$W/app"
  [ "$status" -eq 0 ]
  [ -z "$stderr" ]
  [ "$(jq -r '.tooling_configured.linked_docs_pin' <<<"$output")" = true ]
  [ "$(jq -r '.findings_by_tool.linked_docs_pin | length' <<<"$output")" = 1 ]
  [ "$(jq -c '.findings_by_tool.linked_docs_pin[0] | keys' <<<"$output")" = '["files","fix","id","message","newest_commit","newest_tag","pinned_commit","pinned_tag","severity","submodule","tool","type"]' ]
  [ "$(jq -r '.findings_by_tool.linked_docs_pin[0] | [.id, .tool, .type, .severity, .submodule, .pinned_tag, .newest_tag] | join(" ")' <<<"$output")" = 'linked_docs_pin:not_at_newest_tag:linked-docs linked_docs_pin not_at_newest_tag MINOR linked-docs v1.2.0 v1.10.0' ]
  [ "$(jq -r '.findings_by_tool.linked_docs_pin[0].pinned_commit' <<<"$output")" = "$(tagged_commit "$W/docs.git" v1.2.0)" ]
  [ "$(jq -r '.findings_by_tool.linked_docs_pin[0].newest_commit' <<<"$output")" = "$(tagged_commit "$W/docs.git" v1.10.0)" ]
  [ "$(jq -c '.findings_by_tool.linked_docs_pin[0].files' <<<"$output")" = '["linked-docs"]' ]
  contains "$(jq -r '.findings_by_tool.linked_docs_pin[0].message' <<<"$output")" 'v1.10.0'
  contains "$(jq -r '.findings_by_tool.linked_docs_pin[0].fix' <<<"$output")" 'linked-docs'
  [ "$(jq '[.notes[] | select(startswith("linked_docs_pin"))] | length' <<<"$output")" = 0 ]
}

@test "the tag-order remote: a pin at v1.10.0 yields [], a pin at v1.9.0 names v1.10.0 the newest" {
  make_docs "$W/docs.git" 1.2.0 v1.9.0 v1.10.0 v2.0.0-rc.1 nightly
  make_app "$W/app"
  link_at "$W/app" linked-docs "$W/docs.git" v1.10.0
  run gather "$W/app"
  [ "$status" -eq 0 ]
  [ "$(jq -c '.findings_by_tool.linked_docs_pin' <<<"$output")" = '[]' ]
  make_app "$W/app2"
  link_at "$W/app2" linked-docs "$W/docs.git" v1.9.0
  run gather "$W/app2"
  [ "$status" -eq 0 ]
  [ "$(jq -r '.findings_by_tool.linked_docs_pin[0] | .pinned_tag + " " + .newest_tag' <<<"$output")" = 'v1.9.0 v1.10.0' ]
}

@test "the v form wins where vX.Y.Z and X.Y.Z name one version, for the newest and the pinned tag" {
  make_docs "$W/docs.git" 1.2.0+v1.2.0 1.10.0+v1.10.0
  make_app "$W/app"
  link_at "$W/app" linked-docs "$W/docs.git" 1.10.0
  run gather "$W/app"
  [ "$(jq -c '.findings_by_tool.linked_docs_pin' <<<"$output")" = '[]' ]
  make_app "$W/app2"
  link_at "$W/app2" linked-docs "$W/docs.git" 1.2.0
  run gather "$W/app2"
  [ "$(jq -r '.findings_by_tool.linked_docs_pin[0] | .pinned_tag + " " + .newest_tag' <<<"$output")" = 'v1.2.0 v1.10.0' ]
}

@test "a leading zero is not a version tag: v1.010.0 never outranks v1.9.0" {
  make_docs "$W/docs.git" v1.9.0 v1.010.0 01.2.0
  make_app "$W/app"
  link_at "$W/app" linked-docs "$W/docs.git" v1.9.0
  run gather "$W/app"
  [ "$(jq -c '.findings_by_tool.linked_docs_pin' <<<"$output")" = '[]' ]
}

@test "an annotated newest tag compares by the commit it points at; an untagged pin has pinned_tag null" {
  ANNOTATED=1 make_docs "$W/docs.git" v1.2.0 v1.10.0
  make_app "$W/app"
  link_at "$W/app" linked-docs "$W/docs.git" v1.10.0
  run gather "$W/app"
  [ "$(jq -c '.findings_by_tool.linked_docs_pin' <<<"$output")" = '[]' ]
  make_app "$W/app2"
  git -C "$W/app2" submodule --quiet add -- "$W/docs.git" linked-docs
  git -C "$W/app2" config -f .gitmodules submodule.linked-docs.reference-docs true
  git -C "$W/app2" add -A
  git -C "$W/app2" commit -qm "link at the unreleased head"
  run gather "$W/app2"
  [ "$(jq -r '.findings_by_tool.linked_docs_pin[0].pinned_tag' <<<"$output")" = null ]
  [ "$(jq -r '.findings_by_tool.linked_docs_pin[0].pinned_commit' <<<"$output")" = "$(git -C "$W/docs.git" rev-parse main)" ]
  [ "$(jq -r '.findings_by_tool.linked_docs_pin[0].newest_commit' <<<"$output")" = "$(tagged_commit "$W/docs.git" v1.10.0)" ]
  [ "$(jq -r '.findings_by_tool.linked_docs_pin[0].newest_commit' <<<"$output")" != "$(git -C "$W/docs.git" rev-parse refs/tags/v1.10.0)" ]
}

@test "the pin is the gitlink HEAD holds, never the commit checked out in the mount" {
  make_docs "$W/docs.git" v1.2.0 v1.10.0
  make_app "$W/app"
  link_at "$W/app" linked-docs "$W/docs.git" v1.2.0
  git -C "$W/app/linked-docs" -c advice.detachedHead=false checkout -q --detach v1.10.0
  run gather "$W/app"
  [ "$(jq -r '.findings_by_tool.linked_docs_pin[0].pinned_commit' <<<"$output")" = "$(tagged_commit "$W/docs.git" v1.2.0)" ]
  git -C "$W/app/linked-docs" -c advice.detachedHead=false checkout -q --detach v1.2.0
  git -C "$W/app" -c core.hooksPath=/dev/null update-index --cacheinfo "160000,$(tagged_commit "$W/docs.git" v1.10.0),linked-docs"
  run gather "$W/app"
  [ "$(jq -r '.findings_by_tool.linked_docs_pin[0].pinned_commit' <<<"$output")" = "$(tagged_commit "$W/docs.git" v1.2.0)" ]
}

@test "unmarked and false-keyed submodules are never reported; only them leaves the tool unconfigured" {
  make_docs "$W/docs.git" v1.2.0 v1.10.0
  make_app "$W/app"
  link_at "$W/app" vendor/lib "$W/docs.git" v1.2.0 none
  link_at "$W/app" other-docs "$W/docs.git" v1.2.0 false
  run gather "$W/app"
  [ "$status" -eq 0 ]
  [ "$(jq -r '.tooling_configured.linked_docs_pin' <<<"$output")" = false ]
  [ "$(jq -r '.findings_by_tool | has("linked_docs_pin")' <<<"$output")" = false ]
  [ "$(jq '[.notes[] | select(startswith("linked_docs_pin"))] | length' <<<"$output")" = 0 ]
  link_at "$W/app" linked-docs "$W/docs.git" v1.2.0
  run gather "$W/app"
  [ "$(jq -c '[.findings_by_tool.linked_docs_pin[].submodule]' <<<"$output")" = '["linked-docs"]' ]
}

@test "any value git reads as true marks a submodule (yes counts, maybe does not)" {
  make_docs "$W/docs.git" v1.2.0 v1.10.0
  make_app "$W/app"
  link_at "$W/app" a-docs "$W/docs.git" v1.2.0 yes
  link_at "$W/app" b-docs "$W/docs.git" v1.2.0 maybe
  run gather "$W/app"
  [ "$status" -eq 0 ]
  [ "$(jq -c '[.findings_by_tool.linked_docs_pin[].submodule]' <<<"$output")" = '["a-docs"]' ]
}

@test "findings are ordered by submodule path" {
  make_docs "$W/docs.git" v1.2.0 v1.10.0
  make_app "$W/app"
  link_at "$W/app" style-docs "$W/docs.git" v1.2.0
  link_at "$W/app" arch-docs "$W/docs.git" v1.2.0
  run gather "$W/app"
  [ "$(jq -c '[.findings_by_tool.linked_docs_pin[].submodule]' <<<"$output")" = '["arch-docs","style-docs"]' ]
}

# --- degradations -------------------------------------------------------------------

@test "an unreachable remote, stdin closed: no finding for it, one note, the other submodule still reported, exit 0" {
  make_docs "$W/docs.git" v1.2.0 v1.10.0
  make_docs "$W/style.git" v1.0.0 v1.1.0
  make_app "$W/app"
  link_at "$W/app" linked-docs "$W/docs.git" v1.2.0
  link_at "$W/app" style-docs "$W/style.git" v1.0.0
  mv "$W/docs.git" "$W/moved.git"
  run --separate-stderr gather "$W/app"
  [ "$status" -eq 0 ]
  [ -z "$stderr" ]
  [ "$(jq -c '[.findings_by_tool.linked_docs_pin[].submodule]' <<<"$output")" = '["style-docs"]' ]
  [ "$(jq -c '[.notes[] | select(startswith("linked_docs_pin"))]' <<<"$output")" = '["linked_docs_pin: linked-docs: the remote cannot be reached — skipped."]' ]
}

@test "the remote call never prompts: no terminal prompt, no askpass, ssh in batch mode, stdin closed" {
  make_docs "$W/docs.git" v1.2.0 v1.10.0
  make_app "$W/app"
  link_at "$W/app" linked-docs "$W/docs.git" v1.2.0
  local real
  real="$(command -v git)"
  mkdir -p "$W/bin"
  # a git that records the prompt environment of its ls-remote call and whether
  # that call can still read the gather's stdin, then runs the real one
  printf '#!/bin/sh\ncase "$*" in *ls-remote*) if read -r x; then s=open; else s=closed; fi; printf "%%s|%%s|%%s|%%s|%%s\\n" "$GIT_TERMINAL_PROMPT" "$GIT_ASKPASS" "$SSH_ASKPASS" "$GIT_SSH_COMMAND" "$s" > "%s/env" ;; esac\nexec "%s" "$@"\n' "$W" "$real" > "$W/bin/git"
  chmod +x "$W/bin/git"
  PATH="$W/bin:$PATH" run zsh "$GATHER" "$W/app" <<<"typed"
  [ "$status" -eq 0 ]
  [ "$(cat "$W/env")" = "0|false|false|ssh -o BatchMode=yes|closed" ]
  git -C "$W/app/linked-docs" config core.sshCommand "ssh -i k"
  PATH="$W/bin:$PATH" run zsh "$GATHER" "$W/app" <<<"typed"
  [ "$status" -eq 0 ]
  [ "$(cat "$W/env")" = "0|false|false|ssh -i k -o BatchMode=yes|closed" ]
  GIT_SSH_COMMAND=mine PATH="$W/bin:$PATH" run zsh "$GATHER" "$W/app" <<<"typed"
  [ "$status" -eq 0 ]
  [ "$(cat "$W/env")" = "0|false|false|mine|closed" ]
}

@test "a remote with no version tag: [], one note naming it, all four payload keys, exit 0" {
  make_docs "$W/docs.git" nightly v2.0.0-rc.1
  make_app "$W/app"
  link_at "$W/app" linked-docs "$W/docs.git" nightly
  run gather "$W/app"
  [ "$status" -eq 0 ]
  [ "$(jq -c '.findings_by_tool.linked_docs_pin' <<<"$output")" = '[]' ]
  [ "$(jq -c '[.notes[] | select(startswith("linked_docs_pin"))]' <<<"$output")" = '["linked_docs_pin: linked-docs: the remote has no version tag (vX.Y.Z or X.Y.Z) — skipped."]' ]
  jq -e 'has("tooling_configured") and has("findings_by_tool") and has("coverage") and has("notes")' <<<"$output" >/dev/null
}

@test "a submodule that is not initialised: [], one note, exit 0" {
  make_docs "$W/docs.git" v1.2.0 v1.10.0
  make_app "$W/app"
  link_at "$W/app" linked-docs "$W/docs.git" v1.2.0
  git clone -q "$W/app" "$W/clone"
  run gather "$W/clone"
  [ "$status" -eq 0 ]
  [ "$(jq -c '.findings_by_tool.linked_docs_pin' <<<"$output")" = '[]' ]
  [ "$(jq -c '[.notes[] | select(startswith("linked_docs_pin"))]' <<<"$output")" = '["linked_docs_pin: linked-docs: the submodule is not initialised (git submodule update --init) — skipped."]' ]
}

@test "a pin that is staged but not committed: [], one note, exit 0" {
  make_docs "$W/docs.git" v1.2.0 v1.10.0
  make_app "$W/app"
  git -C "$W/app" submodule --quiet add -- "$W/docs.git" linked-docs
  git -C "$W/app" config -f .gitmodules submodule.linked-docs.reference-docs true
  git -C "$W/app" add -A
  run gather "$W/app"
  [ "$status" -eq 0 ]
  [ "$(jq -c '.findings_by_tool.linked_docs_pin' <<<"$output")" = '[]' ]
  [ "$(jq -c '[.notes[] | select(startswith("linked_docs_pin"))]' <<<"$output")" = '["linked_docs_pin: linked-docs: its pin is not committed yet — skipped."]' ]
}

# --- read-only, no URL --------------------------------------------------------------

@test "paths with spaces; the work tree and the submodule's HEAD are unchanged; no value holds the remote's path" {
  make_docs "$W/docs repo.git" v1.2.0 v1.10.0
  make_app "$W/my service"
  link_at "$W/my service" "linked docs" "$W/docs repo.git" v1.2.0
  local before_status before_head
  before_status="$(git -C "$W/my service" status --porcelain)"
  before_head="$(git -C "$W/my service/linked docs" rev-parse HEAD)"
  run gather "$W/my service"
  [ "$status" -eq 0 ]
  [ "$(jq -r '.findings_by_tool.linked_docs_pin[0].submodule' <<<"$output")" = 'linked docs' ]
  [ "$(git -C "$W/my service" status --porcelain)" = "$before_status" ]
  [ "$(git -C "$W/my service/linked docs" rev-parse HEAD)" = "$before_head" ]
  [ "$(jq --arg u "$W/docs repo.git" '[.. | strings | select(contains($u))] | length' <<<"$output")" = 0 ]
  [ "$(jq --arg u "docs repo.git" '[.. | strings | select(contains($u))] | length' <<<"$output")" = 0 ]
}

# --- agreement with link-reference-docs.zsh (#3355) ---------------------------------

@test "link-reference-docs.zsh apply, a commit, then the gather: no finding; a newer tag then yields one" {
  make_docs "$W/docs.git" 1.2.0 v1.9.0 v1.10.0 v2.0.0-rc.1 nightly
  make_app "$W/app"
  run zsh "$LINK" apply --repo-dir "$W/app" --url "$W/docs.git"
  [ "$status" -eq 0 ]
  git -C "$W/app" commit -qm "link the docs repository"
  run gather "$W/app"
  [ "$status" -eq 0 ]
  [ "$(jq -c '.findings_by_tool.linked_docs_pin' <<<"$output")" = '[]' ]
  tag_more "$W/docs.git" v1.11.0
  run gather "$W/app"
  [ "$(jq -r '.findings_by_tool.linked_docs_pin[0] | .pinned_tag + " " + .newest_tag' <<<"$output")" = 'v1.10.0 v1.11.0' ]
}

# --- the payload when nothing is marked ---------------------------------------------

@test "no .gitmodules: tooling_configured.linked_docs_pin false, no key, no note" {
  make_app "$W/app"
  run gather "$W/app"
  [ "$status" -eq 0 ]
  [ "$(jq -c '.tooling_configured' <<<"$output")" = '{"c4_drift":false,"linked_docs_pin":false}' ]
  [ "$(jq -c '.findings_by_tool' <<<"$output")" = '{}' ]
  [ "$(jq -c '.notes' <<<"$output")" = '["c4_drift: no docs/architecture/ directory — the docs topic is not configured for this repo, skipped."]' ]
}

@test "a marked .gitmodules outside a git work tree leaves the tool unconfigured" {
  mkdir -p "$W/plain"
  printf '[submodule "linked-docs"]\n\tpath = linked-docs\n\turl = /nowhere/docs.git\n\treference-docs = true\n' > "$W/plain/.gitmodules"
  run gather "$W/plain"
  [ "$status" -eq 0 ]
  [ "$(jq -r '.tooling_configured.linked_docs_pin' <<<"$output")" = false ]
  [ "$(jq -r '.findings_by_tool | has("linked_docs_pin")' <<<"$output")" = false ]
}

@test "on a c4_drift fixture the payload is the c4_drift payload plus linked_docs_pin false" {
  make_app "$W/app"
  mkdir -p "$W/app/docs/architecture" "$W/app/api"
  printf '```mermaid\nC4Container\n    Container_Boundary(b, "S") {\n        Container(api, "api", "Python 3.12")\n    }\n```\n' > "$W/app/docs/architecture/c4-container.md"
  printf 'FROM x\n' > "$W/app/api/Dockerfile"
  run gather "$W/app"
  [ "$status" -eq 0 ]
  [ "$(jq -c '.' <<<"$output")" = '{"tooling_configured":{"c4_drift":true,"linked_docs_pin":false},"findings_by_tool":{"c4_drift":[]},"coverage":null,"notes":[]}' ]
}

@test "the usage and exit codes are unchanged: a non-directory argument exits 2" {
  run --separate-stderr zsh "$GATHER" "$W/no-such-dir"
  [ "$status" -eq 2 ]
  [ -z "$output" ]
  contains "$stderr" 'not a directory'
}

# --- the contract's statement -------------------------------------------------------

@test "ARCHITECTURE.md states the linked_docs_pin source: predicate, tag rule, pin, fields, degradations, marker" {
  local section
  section="$(sed -n '/^### The `linked_docs_pin` maintenance source (#3356)$/,/^## /p' "$REPO_ROOT/ARCHITECTURE.md")"
  [ -n "$section" ]
  contains "$section" '`tooling_configured.linked_docs_pin` is true exactly when'
  contains "$section" '`.gitmodules` declares at least one submodule whose `reference-docs` key git'
  contains "$section" 'A version tag is a tag of the exact form `vX.Y.Z` or'
  contains "$section" '`X.Y.Z` with numeric parts and no leading zeros; pre-release and every other tag'
  contains "$section" 'The newest is the highest by numeric comparison of the three parts'
  contains "$section" 'and where `vX.Y.Z` and `X.Y.Z` name one version the `v` form is used.'
  contains "$section" 'The pinned commit is the gitlink `HEAD` holds for the submodule,'
  contains "$section" 'never the commit checked out in the mount. A tag'
  contains "$section" '(`linked_docs_pin:not_at_newest_tag:<submodule>`), `tool`, `type`'
  contains "$section" '(`not_at_newest_tag`), `severity` (`MINOR`), `message`, `fix` and `files` (the'
  contains "$section" 'submodule'"'"'s path), plus `submodule` (its path), `pinned_commit`, `pinned_tag`'
  contains "$section" 'chosen by the same rule where several sit'
  contains "$section" 'there, or null), `newest_tag` and `newest_commit`'
  contains "$section" 'commits only: no key holds the remote'
  contains "$section" '`linked_docs_pin: <submodule>: <reason>`, never a crashed payload and never a'
  contains "$section" 'reached (credentials the session lacks included), the remote has no version tag,'
  contains "$section" 'the submodule is not initialised, or its pin is not committed yet.'
  contains "$section" 'The gather runs only where the docs topic'
  contains "$section" '`docs/architecture/` is present'
}

@test "the maintenance skill lists linked_docs_pin under the docs topic, whose marker stays docs/architecture/" {
  local skill
  skill="$(cat "$REPO_ROOT/development/skills/maintenance/SKILL.md")"
  contains "$skill" 'The docs topic'"'"'s second tool is **`linked_docs_pin`**'
  contains "$skill" 'stays `docs/architecture/`, so a repo without it is never gathered.'
  contains "$skill" '| `docs` | a `docs/architecture/` **directory**'
}

@test "until #3357 the maintenance skill lists a gathered linked_docs_pin finding and never renders the docs topic Clean" {
  local skill phase6 phase9
  skill="$(cat "$REPO_ROOT/development/skills/maintenance/SKILL.md")"
  contains "$skill" 'routes the finding yet (#3357). **Until #3357**, a non-empty'
  contains "$skill" '`findings_by_tool.linked_docs_pin` in the docs payload is listed in the Phase 9 docs'
  contains "$skill" 'block, one line per finding: its `submodule`, its `pinned_tag` (its `pinned_commit`'
  contains "$skill" 'where that is null), its `newest_tag`, and the words "gathered, not routed until #3357".'
  contains "$skill" 'The docs topic is never rendered "Clean" while that list is non-empty.'
  phase6="$(sed -n '/^## Phase 6 /,/^## Phase 7 /p' "$REPO_ROOT/development/skills/maintenance/SKILL.md")"
  [ -n "$phase6" ]
  contains "$phase6" '- else the docs payload'"'"'s `findings_by_tool.linked_docs_pin` is **non-empty** →'
  contains "$phase6" 'the docs topic is not clean, although its plan is empty: until #3357 no dispatcher'
  contains "$phase6" 'routes that finding. Phase 9 lists each one in the docs block and never renders'
  contains "$phase6" '"Clean" for the topic while that list is non-empty;'
  phase9="$(sed -n '/^## Phase 9 /,$p' "$REPO_ROOT/development/skills/maintenance/SKILL.md")"
  [ -n "$phase9" ]
  contains "$phase9" '<Else if the topic is docs AND the plan was empty AND its payload'"'"'s'
  contains "$phase9" 'findings_by_tool.linked_docs_pin is non-empty — interim, until #3357 routes'
  contains "$phase9" 'Not clean — <N> linked docs pin finding(s) gathered, not routed until #3357.'
  contains "$phase9" '<submodule>: pinned <pinned_tag, or pinned_commit when pinned_tag is null>,'
  contains "$phase9" 'newest <newest_tag> — gathered, not routed until #3357'
  contains "$phase9" '<Print those finding lines under EVERY other docs verdict too — never'
  # the interim case is ahead of "Clean" in the verdict list, and the Phase 6 exception ahead of its clean branch
  [ "$(grep -n -F -e 'Not clean — <N> linked docs pin finding(s)' -e 'Clean — the topic'"'"'s tools ran and found nothing.' <<<"$phase9" | head -n 1 | grep -c -F 'Not clean')" = 1 ]
  [ "$(grep -n -F -e 'findings_by_tool.linked_docs_pin` is **non-empty**' -e '- else `tooling_configured` **non-empty**' <<<"$phase6" | head -n 1 | grep -c -F 'linked_docs_pin')" = 1 ]
}
