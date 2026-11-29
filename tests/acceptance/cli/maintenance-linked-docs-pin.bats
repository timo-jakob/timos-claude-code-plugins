#!/usr/bin/env bats
#
# Acceptance cases for "the linked_docs_pin source — a linked docs repository
# whose pin is behind its newest version tag" (#3356) — the `cli`-tooled
# test_cases[] of its story-spec, one test per `tc-*` id:
#
#   tc-happy-pin-behind-newest-tag              #3403
#   tc-happy-pin-at-newest-tag                  #3404
#   tc-happy-no-marked-submodule                #3405
#   tc-corner-tag-order-and-bare-form           #3406
#   tc-corner-unmarked-submodule-ignored        #3407
#   tc-corner-annotated-tag-and-untagged-pin    #3408
#   tc-corner-bootstrap-link-then-gather        #3409
#   tc-corner-read-only-and-no-url              #3410
#   tc-error-remote-unreachable                 #3411
#   tc-error-no-version-tag                     #3412
#   tc-error-not-initialised-or-uncommitted     #3413
#
# The use case: timo-platform-builder has a service repo with `linked-docs/`, a
# marked submodule pinned at v1.2.0, and the docs repository holding his target
# architecture has since been tagged v1.10.0. The next maintenance run's docs
# gather reports one linked_docs_pin finding for `linked-docs`, without his
# checking the docs repository by hand. The docs repository is a local bare repo
# reached by an absolute path, so no network is touched. What runs for real:
# gather-docs-findings.zsh, and link-reference-docs.zsh in one case. The default
# gate's tests/gather-docs-linked-pin.bats covers the same criteria clause by
# clause.

bats_require_minimum_version 1.5.0
load ../../assertions

setup() {
  unset GIT_DIR GIT_WORK_TREE GIT_COMMON_DIR GIT_INDEX_FILE GITHUB_ACTIONS GIT_SSH_COMMAND GIT_SSH
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/../../.." && pwd)"
  GATHER="$REPO_ROOT/development/skills/maintenance/scripts/gather-docs-findings.zsh"
  LINK="$REPO_ROOT/development/skills/bootstrap/scripts/link-reference-docs.zsh"
  W="$BATS_TEST_TMPDIR"
  printf '[user]\n\tname = Platform Builder\n\temail = builder@example.invalid\n[commit]\n\tgpgsign = false\n[tag]\n\tgpgsign = false\n[init]\n\tdefaultBranch = main\n[protocol "file"]\n\tallow = always\n' > "$W/gitconfig"
  export GIT_CONFIG_GLOBAL="$W/gitconfig" GIT_CONFIG_NOSYSTEM=1
  DOCS="$W/timos-platform-docs.git"
}

# A docs repository at $1 (default $DOCS): one release commit per argument, an
# argument `a+b` tagging one commit twice, then unreleased work on main.
# ANNOTATED=1 makes the tags annotated.
docs_repo() {
  local bare="$1" work="$1.work" spec t
  shift
  git init -q "$work"
  mkdir -p "$work/docs/architecture"
  for spec in "$@"; do
    printf '# Target architecture %s\n\nTA-1: services talk gRPC inside, REST outside.\n' "$spec" \
      > "$work/docs/architecture/target-architecture.md"
    git -C "$work" add -A
    git -C "$work" commit -qm "release $spec"
    for t in ${spec//+/ }; do
      if [ "${ANNOTATED-}" = 1 ]; then git -C "$work" tag -a -m "release $t" "$t"; else git -C "$work" tag "$t"; fi
    done
  done
  printf 'draft\n' > "$work/docs/architecture/target-architecture.md"
  git -C "$work" commit -qam "draft"
  git clone -q --bare "$work" "$bare"
}

# The service repo at $1, with the C4 docs home the docs topic is composed by.
service_repo() {
  git init -q "$1"
  mkdir -p "$1/docs/architecture"
  printf '# payments-service\n' > "$1/README.md"
  printf '# Architecture\n' > "$1/docs/architecture/README.md"
  git -C "$1" add -A
  git -C "$1" commit -qm "payments-service"
}

# Mount $3 at $2 in $1 at the commit of tag $4, key $5 (`none` leaves it out), commit.
mount_docs() {
  local app="$1" mount="$2" bare="$3" tag="$4" key="${5:-true}"
  git -C "$app" submodule --quiet add -- "$bare" "$mount"
  git -C "$app/$mount" -c advice.detachedHead=false checkout -q --detach "refs/tags/$tag^{commit}"
  [ "$key" = none ] || git -C "$app" config -f .gitmodules "submodule.$mount.reference-docs" "$key"
  git -C "$app" add -A
  git -C "$app" commit -qm "link $mount at $tag"
}

commit_of() { git -C "$1" rev-parse "refs/tags/$2^{commit}"; }

pin_notes() { jq -c '[.notes[] | select(startswith("linked_docs_pin"))]' <<<"$1"; }

@test "tc-happy-pin-behind-newest-tag (#3403): pinned at v1.2.0, tagged v1.10.0 -> one finding with both commits" {
  docs_repo "$DOCS" v1.2.0 v1.10.0
  service_repo "$W/payments-service"
  mount_docs "$W/payments-service" linked-docs "$DOCS" v1.2.0
  run --separate-stderr zsh "$GATHER" "$W/payments-service" </dev/null
  [ "$status" -eq 0 ]
  [ "$(jq -r '.tooling_configured.linked_docs_pin' <<<"$output")" = true ]
  [ "$(jq -r '.findings_by_tool.linked_docs_pin | length' <<<"$output")" = 1 ]
  [ "$(jq -r '.findings_by_tool.linked_docs_pin[0] | [.submodule, .pinned_tag, .newest_tag] | join(" ")' <<<"$output")" = 'linked-docs v1.2.0 v1.10.0' ]
  [ "$(jq -r '.findings_by_tool.linked_docs_pin[0].pinned_commit' <<<"$output")" = "$(commit_of "$DOCS" v1.2.0)" ]
  [ "$(jq -r '.findings_by_tool.linked_docs_pin[0].newest_commit' <<<"$output")" = "$(commit_of "$DOCS" v1.10.0)" ]
  jq -e '.findings_by_tool.linked_docs_pin[0] | has("id") and has("tool") and has("type") and has("severity") and has("message") and has("fix") and has("files")' <<<"$output" >/dev/null
}

@test "tc-happy-pin-at-newest-tag (#3404): pinned at v1.10.0 -> [] and no linked_docs_pin note" {
  docs_repo "$DOCS" v1.2.0 v1.10.0
  service_repo "$W/payments-service"
  mount_docs "$W/payments-service" linked-docs "$DOCS" v1.10.0
  run zsh "$GATHER" "$W/payments-service" </dev/null
  [ "$status" -eq 0 ]
  [ "$(jq -r '.tooling_configured.linked_docs_pin' <<<"$output")" = true ]
  [ "$(jq -c '.findings_by_tool.linked_docs_pin' <<<"$output")" = '[]' ]
  [ "$(pin_notes "$output")" = '[]' ]
}

@test "tc-happy-no-marked-submodule (#3405): no .gitmodules -> linked_docs_pin false, no key, c4_drift and notes as before" {
  service_repo "$W/payments-service"
  run zsh "$GATHER" "$W/payments-service" </dev/null
  [ "$status" -eq 0 ]
  [ "$(jq -r '.tooling_configured.linked_docs_pin' <<<"$output")" = false ]
  [ "$(jq -r '.findings_by_tool | has("linked_docs_pin")' <<<"$output")" = false ]
  [ "$(jq -c '.findings_by_tool.c4_drift' <<<"$output")" = '[]' ]
  [ "$(jq -c '.notes' <<<"$output")" = '["c4_drift: no docs/architecture/c4-container.md yet — nothing to compare."]' ]
}

@test "tc-corner-tag-order-and-bare-form (#3406): v1.10.0 wins among v1.9.0, 1.2.0, v2.0.0-rc.1, nightly; v over bare" {
  docs_repo "$DOCS" 1.2.0 v1.9.0 v1.10.0 v2.0.0-rc.1 nightly
  service_repo "$W/at-newest"
  mount_docs "$W/at-newest" linked-docs "$DOCS" v1.10.0
  run zsh "$GATHER" "$W/at-newest" </dev/null
  [ "$(jq -c '.findings_by_tool.linked_docs_pin' <<<"$output")" = '[]' ]
  service_repo "$W/behind"
  mount_docs "$W/behind" linked-docs "$DOCS" v1.9.0
  run zsh "$GATHER" "$W/behind" </dev/null
  [ "$(jq -r '.findings_by_tool.linked_docs_pin[0].newest_tag' <<<"$output")" = v1.10.0 ]
  docs_repo "$W/both.git" 1.2.0 1.10.0+v1.10.0
  service_repo "$W/bare-form"
  mount_docs "$W/bare-form" linked-docs "$W/both.git" 1.10.0
  run zsh "$GATHER" "$W/bare-form" </dev/null
  [ "$(jq -c '.findings_by_tool.linked_docs_pin' <<<"$output")" = '[]' ]
  service_repo "$W/bare-behind"
  mount_docs "$W/bare-behind" linked-docs "$W/both.git" 1.2.0
  run zsh "$GATHER" "$W/bare-behind" </dev/null
  [ "$(jq -r '.findings_by_tool.linked_docs_pin[0].newest_tag' <<<"$output")" = v1.10.0 ]
}

@test "tc-corner-unmarked-submodule-ignored (#3407): vendor/lib unmarked and other-docs false are never reported" {
  docs_repo "$DOCS" v1.2.0 v1.10.0
  service_repo "$W/payments-service"
  mount_docs "$W/payments-service" vendor/lib "$DOCS" v1.2.0 none
  mount_docs "$W/payments-service" other-docs "$DOCS" v1.2.0 false
  run zsh "$GATHER" "$W/payments-service" </dev/null
  [ "$(jq -r '.tooling_configured.linked_docs_pin' <<<"$output")" = false ]
  [ "$(jq -r '.findings_by_tool | has("linked_docs_pin")' <<<"$output")" = false ]
  mount_docs "$W/payments-service" linked-docs "$DOCS" v1.2.0
  run zsh "$GATHER" "$W/payments-service" </dev/null
  [ "$(jq -c '[.findings_by_tool.linked_docs_pin[].submodule]' <<<"$output")" = '["linked-docs"]' ]
}

@test "tc-corner-annotated-tag-and-untagged-pin (#3408): an annotated v1.10.0 pin -> []; an untagged pin -> pinned_tag null" {
  ANNOTATED=1 docs_repo "$DOCS" v1.2.0 v1.10.0
  service_repo "$W/at-newest"
  mount_docs "$W/at-newest" linked-docs "$DOCS" v1.10.0
  run zsh "$GATHER" "$W/at-newest" </dev/null
  [ "$(jq -c '.findings_by_tool.linked_docs_pin' <<<"$output")" = '[]' ]
  service_repo "$W/untagged"
  git -C "$W/untagged" submodule --quiet add -- "$DOCS" linked-docs
  git -C "$W/untagged" config -f .gitmodules submodule.linked-docs.reference-docs true
  git -C "$W/untagged" add -A
  git -C "$W/untagged" commit -qm "link at the draft"
  run zsh "$GATHER" "$W/untagged" </dev/null
  [ "$(jq -r '.findings_by_tool.linked_docs_pin[0].pinned_tag' <<<"$output")" = null ]
  [ "$(jq -r '.findings_by_tool.linked_docs_pin[0].newest_commit' <<<"$output")" = "$(commit_of "$DOCS" v1.10.0)" ]
  [ "$(jq -r '.findings_by_tool.linked_docs_pin[0].newest_commit' <<<"$output")" != "$(git -C "$DOCS" rev-parse refs/tags/v1.10.0)" ]
}

@test "tc-corner-bootstrap-link-then-gather (#3409): link-reference-docs.zsh apply + commit -> []; v1.11.0 -> one finding" {
  docs_repo "$DOCS" 1.2.0 v1.9.0 v1.10.0 v2.0.0-rc.1 nightly
  service_repo "$W/payments-service"
  run zsh "$LINK" apply --repo-dir "$W/payments-service" --url "$DOCS"
  [ "$status" -eq 0 ]
  git -C "$W/payments-service" commit -qm "link the platform docs"
  run zsh "$GATHER" "$W/payments-service" </dev/null
  [ "$(jq -c '.findings_by_tool.linked_docs_pin' <<<"$output")" = '[]' ]
  printf '# Target architecture v1.11.0\n' > "$DOCS.work/docs/architecture/target-architecture.md"
  git -C "$DOCS.work" commit -qam "release v1.11.0"
  git -C "$DOCS.work" tag v1.11.0
  git -C "$DOCS.work" push -q "$DOCS" main refs/tags/v1.11.0
  run zsh "$GATHER" "$W/payments-service" </dev/null
  [ "$(jq -r '.findings_by_tool.linked_docs_pin[0] | .pinned_tag + " " + .newest_tag' <<<"$output")" = 'v1.10.0 v1.11.0' ]
}

@test "tc-corner-read-only-and-no-url (#3410): 'my service' with 'linked docs' -> one finding, nothing changed, no URL" {
  docs_repo "$DOCS" v1.2.0 v1.10.0
  service_repo "$W/my service"
  mount_docs "$W/my service" "linked docs" "$DOCS" v1.2.0
  local before_status before_head
  before_status="$(git -C "$W/my service" status --porcelain)"
  before_head="$(git -C "$W/my service/linked docs" rev-parse HEAD)"
  run zsh "$GATHER" "$W/my service" </dev/null
  [ "$status" -eq 0 ]
  [ "$(jq -c '[.findings_by_tool.linked_docs_pin[].submodule]' <<<"$output")" = '["linked docs"]' ]
  [ "$(git -C "$W/my service" status --porcelain)" = "$before_status" ]
  [ "$(git -C "$W/my service/linked docs" rev-parse HEAD)" = "$before_head" ]
  [ "$(jq --arg u "timos-platform-docs.git" '[.. | strings | select(contains($u))] | length' <<<"$output")" = 0 ]
}

@test "tc-error-remote-unreachable (#3411): linked-docs' remote moved away, stdin closed -> a note, style-docs still reported" {
  docs_repo "$DOCS" v1.2.0 v1.10.0
  docs_repo "$W/style-docs.git" v1.0.0 v1.1.0
  service_repo "$W/payments-service"
  mount_docs "$W/payments-service" linked-docs "$DOCS" v1.2.0
  mount_docs "$W/payments-service" style-docs "$W/style-docs.git" v1.0.0
  mv "$DOCS" "$W/archived.git"
  run zsh "$GATHER" "$W/payments-service" </dev/null
  [ "$status" -eq 0 ]
  [ "$(jq -c '[.findings_by_tool.linked_docs_pin[].submodule]' <<<"$output")" = '["style-docs"]' ]
  [ "$(pin_notes "$output")" = '["linked_docs_pin: linked-docs: the remote cannot be reached — skipped."]' ]
}

@test "tc-error-no-version-tag (#3412): tagged only nightly and v2.0.0-rc.1 -> [], one note, all four keys" {
  docs_repo "$DOCS" nightly v2.0.0-rc.1
  service_repo "$W/payments-service"
  mount_docs "$W/payments-service" linked-docs "$DOCS" nightly
  run zsh "$GATHER" "$W/payments-service" </dev/null
  [ "$status" -eq 0 ]
  [ "$(jq -c '.findings_by_tool.linked_docs_pin' <<<"$output")" = '[]' ]
  [ "$(pin_notes "$output")" = '["linked_docs_pin: linked-docs: the remote has no version tag (vX.Y.Z or X.Y.Z) — skipped."]' ]
  jq -e 'has("tooling_configured") and has("findings_by_tool") and has("coverage") and has("notes")' <<<"$output" >/dev/null
}

@test "tc-error-not-initialised-or-uncommitted (#3413): a fresh clone, then a staged pin -> [] and one note each" {
  docs_repo "$DOCS" v1.2.0 v1.10.0
  service_repo "$W/payments-service"
  mount_docs "$W/payments-service" linked-docs "$DOCS" v1.2.0
  git clone -q "$W/payments-service" "$W/fresh-clone"
  run zsh "$GATHER" "$W/fresh-clone" </dev/null
  [ "$status" -eq 0 ]
  [ "$(jq -c '.findings_by_tool.linked_docs_pin' <<<"$output")" = '[]' ]
  [ "$(pin_notes "$output")" = '["linked_docs_pin: linked-docs: the submodule is not initialised (git submodule update --init) — skipped."]' ]
  service_repo "$W/staged"
  git -C "$W/staged" submodule --quiet add -- "$DOCS" linked-docs
  git -C "$W/staged" config -f .gitmodules submodule.linked-docs.reference-docs true
  git -C "$W/staged" add -A
  run zsh "$GATHER" "$W/staged" </dev/null
  [ "$status" -eq 0 ]
  [ "$(jq -c '.findings_by_tool.linked_docs_pin' <<<"$output")" = '[]' ]
  [ "$(pin_notes "$output")" = '["linked_docs_pin: linked-docs: its pin is not committed yet — skipped."]' ]
}
