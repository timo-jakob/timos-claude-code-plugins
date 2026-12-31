#!/usr/bin/env bats
#
# The `claude_app_identity` setting (#4029): a maintainer can say that the
# environment supplies the Claude Maintenance App's identity, so open-pr mints
# no token. What these pin down:
#
#   * mode   — `environment` in any case, trimmed, is on; unset and empty mint
#              as before; anything else mints and is named once on stderr. It
#              calls neither `gh` nor `security`.
#   * author — exit 0 only for an App; a person is exit 3 and an answer that
#              proves nothing is exit 1, so neither arms auto-merge.
#   * open-pr — asks before any mint or probe, and its environment section
#              pushes to origin under the lease, sets no GH_TOKEN and arms only
#              on an App author.
#   * the setting is documented, the last-pusher consequence included.
#
# checkpoint.zsh's side is in resolve-issue-checkpoint.bats.

bats_require_minimum_version 1.5.0

load assertions

setup() {
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  S="$REPO_ROOT/development/scripts/git/app-identity.zsh"
  OPEN_PR="$REPO_ROOT/development/skills/open-pr/SKILL.md"
  BIN="$BATS_TEST_TMPDIR/bin"
  mkdir -p "$BIN"
  # gh prints $GH_DOC and records its call; security must never run
  printf '#!/usr/bin/env bash\nprintf "%%s\\n" "$*" >> "%s/gh-calls"\nprintf "%%s" "$GH_DOC"\nexit "${GH_RC:-0}"\n' \
    "$BATS_TEST_TMPDIR" > "$BIN/gh"
  printf '#!/usr/bin/env bash\ntouch "%s/security-called"\n' "$BATS_TEST_TMPDIR" > "$BIN/security"
  chmod +x "$BIN/gh" "$BIN/security"
}

mode() { run --separate-stderr env PATH="$BIN:$PATH" claude_app_identity="$1" zsh "$S" mode; }
author() { run --separate-stderr env PATH="$BIN:$PATH" GH_DOC="$1" GH_RC="${2:-0}" zsh "$S" author 7; }

flat() { tr -s '[:space:]' ' ' < "$1"; }
# the body of open-pr's section whose heading starts with $1
section() { awk -v h="## $1" 'index($0, h) == 1 {on=1; next} /^## /{on=0} on' "$OPEN_PR"; }

@test "mode: environment, in any case and trimmed, is on, silently" {
  local v
  for v in environment Environment ENVIRONMENT "  environment " $'\tenvironment\n'; do
    mode "$v"
    [ "$status" -eq 0 ]
    [ "$output" = environment ] || { echo "'$v' printed '$output'"; return 1; }
    [ -z "$stderr" ]
  done
}

@test "mode: unset, empty and blank mint as before, silently" {
  run --separate-stderr env -u claude_app_identity zsh "$S" mode
  [ "$status" -eq 0 ]
  [ "$output" = mint ]
  [ -z "$stderr" ]
  local v
  for v in "" "   "; do
    mode "$v"
    [ "$status" -eq 0 ]
    [ "$output" = mint ]
    [ -z "$stderr" ]
  done
}

@test "mode: any other value mints and is named in one stderr line" {
  local v
  for v in 1 true enviroment "environment x"; do
    mode "$v"
    [ "$status" -eq 0 ]
    [ "$output" = mint ]
    [ "$(grep -c '' <<<"$stderr")" -eq 1 ]
    contains "$stderr" "ignoring unrecognised claude_app_identity value '$v'"
  done
}

@test "mode: calls neither gh nor the Keychain" {
  mode environment
  mode ""
  [ ! -e "$BATS_TEST_TMPDIR/gh-calls" ]
  [ ! -e "$BATS_TEST_TMPDIR/security-called" ]
}

@test "author: an App is exit 0 with its login, read for the PR it was given" {
  author '{"author":{"is_bot":true,"login":"app/claude-maintenance-acme"}}'
  [ "$status" -eq 0 ]
  [ "$output" = "app app/claude-maintenance-acme" ]
  [ "$(cat "$BATS_TEST_TMPDIR/gh-calls")" = "pr view 7 --json author" ]
}

@test "author: a person is exit 3 with their login" {
  author '{"author":{"is_bot":false,"login":"jo","name":"Jo"}}'
  [ "$status" -eq 3 ]
  [ "$output" = "person jo" ]
}

@test "author: a failed gh, or an answer that proves nothing, is exit 1 with nothing on stdout" {
  author '{"author":{"is_bot":true,"login":"app/x"}}' 1
  [ "$status" -eq 1 ]
  [ -z "$output" ]
  contains "$stderr" "could not read the author of PR #7"
  local d
  for d in '' 'not json' '{}' '{"author":null}' '{"author":{"login":"app/x"}}' \
           '{"author":{"is_bot":"true","login":"app/x"}}' '{"author":{"is_bot":true,"login":""}}'; do
    author "$d"
    [ "$status" -eq 1 ] || { echo "'$d' exited $status"; return 1; }
    [ -z "$output" ]
    contains "$stderr" "no usable author for PR #7"
  done
}

@test "usage: a wrong subcommand or argument is exit 2 with nothing on stdout, and calls no gh" {
  local -a call
  local c
  for c in "" "nope" "mode x" "author" "author x" "author 0" "author 1 2"; do
    read -r -a call <<<"$c"
    run --separate-stderr env PATH="$BIN:$PATH" zsh "$S" "${call[@]}"
    [ "$status" -eq 2 ] || { echo "'$c' exited $status"; return 1; }
    [ -z "$output" ]
    contains "$stderr" "usage: app-identity.zsh mode"
  done
  [ ! -e "$BATS_TEST_TMPDIR/gh-calls" ]
  run -0 zsh "$S" --help
  contains "$output" "usage: app-identity.zsh mode"
}

# --- open-pr ----------------------------------------------------------------------

@test "open-pr Step 2 asks for the mode before the mint and the registry probe, and environment skips both" {
  local step before
  step="$(section 'Step 2')"
  before="${step%%TOKEN_FILE=*}"
  contains "$before" 'scripts/git/app-identity.zsh" mode'
  before="$(tr -s '[:space:]' ' ' <<<"$before")"
  contains "$before" 'Skip the rest of this step and take *The environment supplies the App'"'"'s identity* below in place of Steps 3 and 4.'
  contains "$before" 'Run neither the mint script nor `claude-apps-owner.zsh`'
  contains "$before" '**`environment`** — the maintainer set `claude_app_identity=environment`: something outside this session, such as a proxy, adds the App'"'"'s token to the GitHub API calls.'
  contains "$before" '**`mint`** — the default. Carry on with this step. Relay a stderr line, which names a value the script ignored.'
}

@test "open-pr's environment section pushes to origin under the lease and runs plain gh, with no token" {
  local s
  s="$(section 'The environment supplies')"
  contains "$s" 'git push origin "HEAD:${BRANCH}" --force-with-lease="${BRANCH}:${LEASE}"'
  contains "$s" '   gh pr create --base main --head "$BRANCH"'
  contains "$s" '     gh pr merge "<pr-number>" --auto --squash --delete-branch'
  contains "$s" 'Never set `GH_TOKEN` on a call here'
  contains "$(tr -s '[:space:]' ' ' <<<"$s")" '**Push to `origin` as the person**, under the `LEASE` Step 1b recorded, then **open the PR with plain `gh`**.'
  lacks "$s" 'GH_TOKEN='
  lacks "$s" 'TOKEN_FILE'
  lacks "$s" 'mint-maintenance-token'
  lacks "$s" 'ls-remote'
}

@test "open-pr's environment section arms auto-merge only after the author check, and only on an App" {
  local s flat_s
  s="$(section 'The environment supplies')"
  # create, then check, then arm
  contains "${s%%app-identity.zsh*}" 'gh pr create'
  lacks "${s%%app-identity.zsh*}" 'gh pr merge'
  contains "${s#*app-identity.zsh}" 'gh pr merge'
  [ "$(grep -c 'gh pr merge' <<<"$s")" -eq 1 ]
  flat_s="$(tr -s '[:space:]' ' ' <<<"$s")"
  contains "$flat_s" '**Exit 0** (`app <login>`) → arm auto-merge:'
  contains "$flat_s" '**Exit 3** (`person <login>`) → **do not arm auto-merge.** Say that the PR is authored by that person'
  contains "$flat_s" '**Exit 1** → the author is unknown: **do not arm auto-merge**'
  contains "$flat_s" 'When either fails, relay its stderr and stop. There is no fallback'
  contains "$flat_s" '**Exit 2** is your own malformed call: fix it and re-run.'
  contains "$flat_s" 'Everything Step 3 says about the coverage precondition and the PR body — the Bug evidence, Quality evidence and Review dossier sections included — holds here unchanged.'
  contains "$flat_s" 'A later push to the open PR also goes to `origin` as the person, under a lease on the head this branch last pushed. It needs no `retrigger-pr-ci.zsh` nudge'
  contains "$(tr -s '[:space:]' ' ' <<<"$(section 'Step 5')")" 'Under `claude_app_identity=environment` say so, give the author that was found, and say auto-merge is armed only when it is; add that the person is the last pusher, so a rule requiring approval from someone other than the last pusher blocks their own approval.'
}

@test "open-pr's default path is untouched: it still mints, pushes and opens the PR with the token" {
  contains "$(section 'Step 2')" 'TOKEN_FILE=$("<skill-base-dir>/../maintenance/scripts/mint-maintenance-token.zsh" 2>/tmp/mint.err)'
  contains "$(section 'Step 3')" 'git push "https://x-access-token:$(cat "$TOKEN_FILE")@github.com/${REPO}.git" "HEAD:${BRANCH}"'
  contains "$(section 'Step 3')" 'GH_TOKEN="$(cat "$TOKEN_FILE")" gh pr create'
  contains "$(section 'Step 4')" 'GH_TOKEN="$(cat "$TOKEN_FILE")" gh pr merge "<pr-number>" --auto --squash --delete-branch'
}

# --- resolve-issue and the docs -----------------------------------------------------

@test "resolve-issue's PR step, checkpoint and escalation pushes follow the setting" {
  local ri="$REPO_ROOT/development/skills/resolve-issue"
  contains "$(flat "$ri/SKILL.md")" 'Under `claude_app_identity=environment` (#4029) open-pr mints nothing and sets no `GH_TOKEN`: it pushes to `origin` as the person'
  contains "$(flat "$ri/SKILL.md")" '→ a PR open-pr found App-authored and armed is on open-pr'"'"'s bot path, so the bullets above apply to it, a fix pushed as open-pr'"'"'s environment section says, with no CI nudge.'
  contains "$(flat "$ri/SKILL.md")" 'One it found authored by the person, or whose author it could not read, has no armed auto-merge: report it as open-pr'"'"'s report says and stop.'
  contains "$(flat "$ri/reference/escalation.md")" 'Under `claude_app_identity=environment` the terminal'"'"'s step 1 mints nothing and pushes to `origin` as the person.'
  contains "$(flat "$ri/reference/checkpoint.md")" 'Under `claude_app_identity=environment` both push to `origin`, minting nothing.'
  contains "$(flat "$ri/reference/escalation.md")" 'Under `claude_app_identity=environment` (#4029) this push goes to `origin` as the person, minting nothing.'
}

@test "the setting and the last-pusher consequence are documented, and the how-to is reachable" {
  local howto="$REPO_ROOT/docs/how-to/let-the-environment-supply-the-app-identity.md"
  contains "$(flat "$howto")" '"claude_app_identity": "environment"'
  contains "$(flat "$howto")" 'If a branch rule requires approval from someone other than the last pusher, your own approval does not count'
  contains "$(tr -s '[:space:]' ' ' <<<"$(section 'The environment supplies')")" 'A branch rule that requires approval from someone other than the last pusher therefore blocks the person'"'"'s own approval'
  contains "$(flat "$REPO_ROOT/development/skills/bootstrap/docs/CLAUDE-APPS.md")" 'You are then the last pusher, so a rule that requires approval from someone other than the last pusher blocks your own approval.'
  contains "$(flat "$REPO_ROOT/development/skills/bootstrap/docs/CLAUDE-APPS.md")" 'On a machine that must not hold the App'"'"'s key, such as a sandbox behind a proxy that adds the App'"'"'s token to GitHub API calls, set `claude_app_identity=environment`'
  contains "$(flat "$REPO_ROOT/ARCHITECTURE.md")" '## Runtime setting: `claude_app_identity` (#4029)'
  grep -qF '(../how-to/let-the-environment-supply-the-app-identity.md)' "$REPO_ROOT/docs/reference/plugins.md"
  grep -qF '(let-the-environment-supply-the-app-identity.md)' "$REPO_ROOT/docs/how-to/index.md"
  grep -qF 'how-to/let-the-environment-supply-the-app-identity.md' "$REPO_ROOT/mkdocs.yml"
}
