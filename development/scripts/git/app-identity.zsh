#!/usr/bin/env zsh
# app-identity.zsh — where the Claude Maintenance App's identity comes from in
# this session, and who a pull request's author is (#4029).
#
# Why: open-pr mints an App token from a key in the Mac's Keychain. In a
# sandboxed development machine that key must not be present: a proxy outside
# the sandbox can hold it and add the App's token to the GitHub API calls. The
# `claude_app_identity` setting says so explicitly. Every caller asks this
# script instead of reading the variable, so the rule has one statement.
#
# Usage:
#   app-identity.zsh mode
#       Print one line:
#         environment  claude_app_identity is `environment` (any case,
#                      surrounding whitespace trimmed): mint nothing, push to
#                      `origin` as the person, call plain `gh`
#         mint         unset, empty or any other value: mint the App token, as
#                      without the setting. Any other value also gets ONE stderr
#                      line naming it, so a typo is visible.
#       It reads no Keychain, no apps.json and calls no `gh`.
#   app-identity.zsh author <pr-number>
#       Who authored the PR, read with plain `gh` from the current repository:
#         `app <login>`     exit 0 — a GitHub App; auto-merge may be armed
#         `person <login>`  exit 3 — not an App; never arm auto-merge
#
# Exit codes:
#   0  a mode was printed, or the author is an App
#   1  author: the author could not be read (nothing on stdout) — never arm
#      auto-merge on it
#   2  usage
#   3  author: the author is not an App

emulate -L zsh
setopt nounset pipefail extended_glob   # extended_glob: the `##` trims below

local usage="usage: app-identity.zsh mode
       app-identity.zsh author <pr-number>"

case "${1:-}" in
  mode)
    (( $# == 1 )) || { print -u2 -- "app-identity: mode takes no arguments"; print -u2 -- "$usage"; exit 2 }
    local raw="${claude_app_identity:-}"
    local value="${(L)raw}"
    value="${value##[[:space:]]##}"
    value="${value%%[[:space:]]##}"
    case "$value" in
      environment) print -r -- environment ;;
      "") print -r -- mint ;;
      *)
        print -u2 -r -- "app-identity: ignoring unrecognised claude_app_identity value '$raw'; minting the App token as usual"
        print -r -- mint ;;
    esac
    ;;
  author)
    (( $# == 2 )) && [[ "$2" == [1-9][0-9]# ]] || {
      print -u2 -- "app-identity: author takes one PR number"; print -u2 -- "$usage"; exit 2 }
    local doc="" who=""
    doc=$(gh pr view "$2" --json author) || {
      print -u2 -- "app-identity: could not read the author of PR #$2"; exit 1 }
    # is_bot must be a boolean: an answer without it proves nothing
    who=$(jq -er '.author | select((.is_bot | type) == "boolean" and (.login | type) == "string" and .login != "")
                  | (if .is_bot then "app " else "person " end) + .login' <<<"$doc" 2>/dev/null) || {
      print -u2 -- "app-identity: gh named no usable author for PR #$2"; exit 1 }
    print -r -- "$who"
    [[ "$who" == "app "* ]] || exit 3
    ;;
  -h|--help) print -r -- "$usage" ;;
  *) print -u2 -- "$usage"; exit 2 ;;
esac
exit 0
