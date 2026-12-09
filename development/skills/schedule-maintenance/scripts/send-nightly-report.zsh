#!/usr/bin/env zsh
# Mail the nightly maintenance report (#3220) — optional. run-wave.zsh calls it
# once the night's report is built (#3218); it never changes the wave's outcome
# and never touches the report file.
#
# Usage: send-nightly-report.zsh <report.html>
#
# With CLAUDE_MAINTENANCE_REPORT_MAIL_TO unset or empty it exits 0, sends
# nothing and prints nothing: mail is off, and nothing warns about it. Set, the
# report is sent as the HTML body of one MIME message (text/html, UTF-8,
# base64), under the subject "Maintenance report <date> — <n> waiting for you",
# <date> and <n> read from the report itself (its title, and its summary's
# "Waiting for a human" row). Settings, per Mac, from Claude Code's
# settings.json `env` (launchd-agent.zsh carries them into the agent):
#
#   CLAUDE_MAINTENANCE_REPORT_MAIL_TO    the one recipient address
#   CLAUDE_MAINTENANCE_REPORT_SMTP_URL   smtps://host[:port] or smtp://host[:port];
#                                        TLS is always required (STARTTLS on smtp://)
#   CLAUDE_MAINTENANCE_REPORT_SMTP_USER  the SMTP account, default the recipient
#   CLAUDE_MAINTENANCE_REPORT_MAIL_FROM  the sender address, default the account
#
# The account's password is the login Keychain's generic password with service
# claude-maintenance-report-smtp and the account as its account name, read with
# `security find-generic-password -w`. `-w` prints a password that is not all
# printable ASCII as its bytes in hex, and that form is decoded: `-g` marks it
# with a leading 0x, which tells it from a password that is itself hex digits.
# It reaches curl only on stdin, as a -K
# config, so it never appears in an argv, on stdout or stderr, or in the wave log;
# a curl error line that quotes it anyway has it masked.
#
# stdout, on a send: one line, "mailed the report for <date>".
#
# Exit codes: 0 sent, or mail not configured · 1 failed: the reason on stderr
# (run-wave.zsh writes it to the wave log) — an unreadable report or one that is
# not a nightly report, a missing or malformed setting, no Keychain item, or a
# failed send · 2 usage

set -uo pipefail
setopt extended_glob
zmodload zsh/datetime
export LC_ALL=C

(( $# == 1 )) || { print -u2 "usage: send-nightly-report.zsh <report.html>"; exit 2; }
report="$1"
to="${CLAUDE_MAINTENANCE_REPORT_MAIL_TO:-}"
[[ -n "$to" ]] || exit 0

fail() { print -u2 -r -- "send-nightly-report.zsh: $1"; exit 1; }
# one plain address: local@domain, no whitespace, control character or header punctuation
address() { [[ "$1" == [^@]##@[^@]## && "$1" != *[[:space:][:cntrl:]\<\>\(\),\;:\"\[\]]* ]]; }

[[ -f "$report" && -r "$report" ]] || fail "cannot read the report $report"
address "$to" || fail "CLAUDE_MAINTENANCE_REPORT_MAIL_TO is not one plain address"
url="${CLAUDE_MAINTENANCE_REPORT_SMTP_URL:-}"
[[ -n "$url" ]] || fail "CLAUDE_MAINTENANCE_REPORT_SMTP_URL is not set"
[[ "$url" =~ '^smtps?://[A-Za-z0-9.-]+(:[0-9]+)?/?$' ]] ||
  fail "CLAUDE_MAINTENANCE_REPORT_SMTP_URL must be smtps://host[:port] or smtp://host[:port]"
user="${CLAUDE_MAINTENANCE_REPORT_SMTP_USER:-$to}"
[[ -n "$user" && "$user" != *[[:cntrl:]]* ]] || fail "CLAUDE_MAINTENANCE_REPORT_SMTP_USER is malformed"
from="${CLAUDE_MAINTENANCE_REPORT_MAIL_FROM:-$user}"
address "$from" || fail "the sender (CLAUDE_MAINTENANCE_REPORT_MAIL_FROM, else the account) is not one plain address"

html="$(<"$report")" || fail "cannot read the report $report"
[[ "$html" =~ '<title>Maintenance report ([0-9]{4}-[0-9]{2}-[0-9]{2})</title>' ]] ||
  fail "$report is not a nightly report: no dated title"
date="${match[1]}"
[[ "$html" =~ '<tr><th>Waiting for a human</th><td>([0-9]+)</td></tr>' ]] ||
  fail "$report is not a nightly report: no \"Waiting for a human\" summary row"
waiting="${match[1]}"

pw="$(security find-generic-password -s claude-maintenance-report-smtp -a "$user" -w 2>/dev/null)" ||
  fail "no Keychain item for the SMTP account (service claude-maintenance-report-smtp), or the Keychain is locked"
if [[ "$pw" == ([0-9A-Fa-f][0-9A-Fa-f])## && $'\n'"$(security find-generic-password \
  -s claude-maintenance-report-smtp -a "$user" -g 2>&1 >/dev/null)" == *$'\n''password: 0x'* ]]; then
  pw="$(print -n -- "${pw//(#b)(??)/\\x$match[1]}")"
fi
[[ -n "$pw" && "$pw" != *$'\n'* ]] || fail "the Keychain item for the SMTP account holds no single-line password"

tmp="$(mktemp -d "${TMPDIR:-/tmp}/send-nightly-report.XXXXXX")" || fail "cannot create a temporary directory"
trap 'rm -rf -- "$tmp"' EXIT
msg="$tmp/message.eml"

# the subject's dash is UTF-8, so its non-ASCII half is one RFC 2047 encoded word
tail_word="=?UTF-8?B?$(print -rn -- "— $waiting waiting for you" | base64 | tr -d '\r\n')?="
{
  print -rn -- "From: $from"$'\r\n'"To: $to"$'\r\n'
  print -rn -- "Subject: Maintenance report $date $tail_word"$'\r\n'
  print -rn -- "Date: $(strftime '%a, %d %b %Y %H:%M:%S %z' "$EPOCHSECONDS")"$'\r\n'
  print -rn -- "Message-ID: <maintenance-report.$date.$EPOCHSECONDS.$$@${from#*@}>"$'\r\n'
  print -rn -- "MIME-Version: 1.0"$'\r\n'"Content-Type: text/html; charset=utf-8"$'\r\n'
  print -rn -- "Content-Transfer-Encoding: base64"$'\r\n\r\n'
  { base64 < "$report" | tr -d '\r\n'; print; } | fold -w 76 | sed 's/$/\r/'
} > "$msg" 2>/dev/null || fail "cannot write the message"

q() { local s="${1//\\/\\\\}"; print -r -- "\"${s//\"/\\\"}\""; }
err="$(print -r -- "user = $(q "$user:$pw")" | curl -sS -K - --connect-timeout 20 --max-time 120 \
  --ssl-reqd --url "$url" --mail-from "$from" --mail-rcpt "$to" --upload-file "$msg" 2>&1 >/dev/null)"
rc=$?
(( rc == 0 )) || fail "the mail could not be sent (curl exit $rc): ${${err//"$pw"/***}//$'\n'/ }"
print -r -- "mailed the report for $date"
