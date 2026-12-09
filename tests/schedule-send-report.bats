#!/usr/bin/env bats
#
# #3220: send-nightly-report.zsh mails the night's report when a recipient is
# configured. HOME is a temp directory, `curl` and `security` are stubs (no test
# sends a mail or reads a Keychain), and the report is built by
# build-nightly-report.zsh from the invented records under
# tests/fixtures/nightly-report/. Every address and password is invented.

bats_require_minimum_version 1.5.0

load assertions

setup() {
  unset GIT_DIR GIT_WORK_TREE GIT_COMMON_DIR GIT_INDEX_FILE GITHUB_ACTIONS CLAUDE_MAINTENANCE_REPORT_DIR \
    CLAUDE_MAINTENANCE_REPORT_MAIL_TO CLAUDE_MAINTENANCE_REPORT_SMTP_URL CLAUDE_MAINTENANCE_REPORT_SMTP_USER \
    CLAUDE_MAINTENANCE_REPORT_MAIL_FROM
  ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  SCRIPTS="$ROOT/development/skills/schedule-maintenance/scripts"
  SEND="$SCRIPTS/send-nightly-report.zsh"
  export HOME="$BATS_TEST_TMPDIR/home" TZ=UTC
  mkdir -p "$HOME/.claude/maintenance-schedule" "$BATS_TEST_TMPDIR/runs" "$BATS_TEST_TMPDIR/bin"
  cp "$ROOT/tests/fixtures/nightly-report/"*.json "$BATS_TEST_TMPDIR/runs/"
  HTML="$(CLAUDE_MAINTENANCE_REPORT_DIR="$BATS_TEST_TMPDIR/reports" zsh "$SCRIPTS/build-nightly-report.zsh" \
    "$BATS_TEST_TMPDIR/runs" --date 2026-11-28)"
  cp "$HTML" "$BATS_TEST_TMPDIR/report-before.html"
  CURL="$BATS_TEST_TMPDIR/curl"
  PASSWORD='s3cret "pass\word"'
  # security prints $PASSWORD for the one service and account it is asked for, and logs its argv
  cat > "$BATS_TEST_TMPDIR/bin/security" <<EOF
#!/bin/sh
printf '%s\n' "\$*" >> "$BATS_TEST_TMPDIR/security.argv"
[ "\$1 \$2 \$3 \$4 \$5 \$6" = "find-generic-password -s claude-maintenance-report-smtp -a \${KEYCHAIN_ACCOUNT:-me@example.test} -w" ] || exit 44
printf '%s\n' '$PASSWORD'
EOF
  # curl logs its argv one per line, its stdin, and the message it uploads; CURL_FAILS makes it fail with
  # an error line that quotes the password
  cat > "$BATS_TEST_TMPDIR/bin/curl" <<EOF
#!/bin/sh
printf '%s\n' "\$@" > "$CURL.argv"
cat > "$CURL.stdin"
while [ \$# -gt 0 ]; do [ "\$1" != --upload-file ] || cp "\$2" "$CURL.msg"; shift; done
[ -z "\${CURL_FAILS:-}" ] || { printf 'curl: (67) Login denied for %s\n' '$PASSWORD' >&2; exit 67; }
EOF
  chmod +x "$BATS_TEST_TMPDIR/bin/security" "$BATS_TEST_TMPDIR/bin/curl"
  export PATH="$BATS_TEST_TMPDIR/bin:$PATH"
}

# send [<env>…]: the script on the built report, mail configured for me@example.test unless overridden
send() {
  run --separate-stderr env CLAUDE_MAINTENANCE_REPORT_MAIL_TO=me@example.test \
    CLAUDE_MAINTENANCE_REPORT_SMTP_URL=smtps://smtp.example.test:465 "$@" zsh "$SEND" "$HTML"
}

# header <name>: that header's value in the uploaded message, its CR dropped
header() { sed -n "s/^$1: //p" "$CURL.msg" | sed -n 1p | tr -d '\r'; }

@test "mail not configured: exit 0, silent, and curl and security are never called" {
  run --separate-stderr zsh "$SEND" "$HTML"
  [ "$status:$output:$stderr" = "0::" ]
  run --separate-stderr env CLAUDE_MAINTENANCE_REPORT_MAIL_TO= zsh "$SEND" "$HTML"
  [ "$status:$output:$stderr" = "0::" ]
  [ ! -e "$CURL.argv" ]
  [ ! -e "$BATS_TEST_TMPDIR/security.argv" ]
}

@test "configured: one well-formed MIME message whose HTML part is the report, subject with date and waiting count" {
  send
  [ "$status:$output:$stderr" = "0:mailed the report for 2026-11-28:" ]
  [ "$(header From)" = "me@example.test" ]
  [ "$(header To)" = "me@example.test" ]
  [ "$(header MIME-Version)" = "1.0" ]
  [ "$(header Content-Type)" = "text/html; charset=utf-8" ]
  [ "$(header Content-Transfer-Encoding)" = "base64" ]
  matches "$(header Date)" '^[A-Z][a-z]{2}, [0-9]{2} [A-Z][a-z]{2} [0-9]{4} [0-9:]{8} [+-][0-9]{4}$'
  matches "$(header Message-ID)" '^<maintenance-report\.2026-11-28\.[0-9]+\.[0-9]+@example\.test>$'
  # the subject: ASCII, then one RFC 2047 encoded word for the UTF-8 half
  local subject word waiting
  subject="$(header Subject)"
  matches "$subject" '^Maintenance report 2026-11-28 =\?UTF-8\?B\?[A-Za-z0-9+/=]+\?=$'
  word="${subject#Maintenance report 2026-11-28 =?UTF-8?B?}"
  waiting="$(grep -o '<tr><th>Waiting for a human</th><td>[0-9]*</td>' "$HTML" | sed 's/.*<td>\([0-9]*\)<.*/\1/')"
  [ "$(printf '%s' "${word%\?=}" | base64 -d)" = "— $waiting waiting for you" ]
  # every line ends CRLF, none is longer than SMTP's 998, a body line is 76 base64 characters at most, and the body decodes to the report itself
  [ "$(grep -c $'\r$' "$CURL.msg")" -eq "$(wc -l < "$CURL.msg" | tr -d ' ')" ]
  [ "$(awk 'length($0) > 998' "$CURL.msg" | wc -l | tr -d ' ')" -eq 0 ]
  [ "$(sed '1,/^\r$/d' "$CURL.msg" | awk 'length($0) > 77' | wc -l | tr -d ' ')" -eq 0 ]
  sed '1,/^\r$/d' "$CURL.msg" | tr -d '\r\n' | base64 -d > "$BATS_TEST_TMPDIR/body.html"
  cmp "$BATS_TEST_TMPDIR/body.html" "$HTML"
  # TLS is required, and the envelope is the sender and the one recipient
  [ "$(grep -c -x -- '--ssl-reqd' "$CURL.argv")" -eq 1 ]
  [ "$(grep -A1 -x -- '--url' "$CURL.argv" | sed -n 2p)" = "smtps://smtp.example.test:465" ]
  [ "$(grep -A1 -x -- '--mail-from' "$CURL.argv" | sed -n 2p)" = "me@example.test" ]
  [ "$(grep -A1 -x -- '--mail-rcpt' "$CURL.argv" | sed -n 2p)" = "me@example.test" ]
  # smtp:// is sent with TLS required too (STARTTLS)
  send CLAUDE_MAINTENANCE_REPORT_SMTP_URL=smtp://smtp.example.test:587
  [ "$status" -eq 0 ]
  [ "$(grep -c -x -- '--ssl-reqd' "$CURL.argv")" -eq 1 ]
  [ "$(grep -A1 -x -- '--url' "$CURL.argv" | sed -n 2p)" = "smtp://smtp.example.test:587" ]
}

@test "the password reaches curl only on stdin: never in an argv, the output or the message" {
  send
  [ "$status" -eq 0 ]
  # curl reads its config from stdin, and the config carries the account and the escaped password
  [ "$(grep -A1 -x -- '-K' "$CURL.argv" | sed -n 2p)" = "-" ]
  [ "$(cat "$CURL.stdin")" = 'user = "me@example.test:s3cret \"pass\\word\""' ]
  lacks "$(cat "$CURL.argv")" "s3cret"
  lacks "$(cat "$BATS_TEST_TMPDIR/security.argv")" "s3cret"
  lacks "$output$stderr" "s3cret"
  lacks "$(cat "$CURL.msg")" "s3cret"
}

@test "a failed send: exit 1, the reason on stderr with the password masked, and the report untouched" {
  send CURL_FAILS=1
  [ "$status" -eq 1 ]
  [ -z "$output" ]
  [ "$stderr" = "send-nightly-report.zsh: the mail could not be sent (curl exit 67): curl: (67) Login denied for ***" ]
  cmp "$HTML" "$BATS_TEST_TMPDIR/report-before.html"
}

@test "the account and the sender default to the recipient, and each can be set on its own" {
  send CLAUDE_MAINTENANCE_REPORT_SMTP_USER=relay@example.test KEYCHAIN_ACCOUNT=relay@example.test
  [ "$status" -eq 0 ]
  [ "$(cat "$BATS_TEST_TMPDIR/security.argv")" = \
    "find-generic-password -s claude-maintenance-report-smtp -a relay@example.test -w" ]
  [ "$(cat "$CURL.stdin")" = 'user = "relay@example.test:s3cret \"pass\\word\""' ]
  [ "$(header From)" = "relay@example.test" ]
  [ "$(header To)" = "me@example.test" ]
}

@test "an account that is not an address needs MAIL_FROM; with it the sender is that address" {
  send CLAUDE_MAINTENANCE_REPORT_SMTP_USER=relay-account KEYCHAIN_ACCOUNT=relay-account
  [ "$status:$stderr" = "1:send-nightly-report.zsh: the sender (CLAUDE_MAINTENANCE_REPORT_MAIL_FROM, else the account) is not one plain address" ]
  [ ! -e "$CURL.argv" ]
  send CLAUDE_MAINTENANCE_REPORT_SMTP_USER=relay-account KEYCHAIN_ACCOUNT=relay-account \
    CLAUDE_MAINTENANCE_REPORT_MAIL_FROM=night@example.test
  [ "$status" -eq 0 ]
  [ "$(header From)" = "night@example.test" ]
  [ "$(grep -A1 -x -- '--mail-from' "$CURL.argv" | sed -n 2p)" = "night@example.test" ]
}

@test "exit 1 before any send: a bad setting, no Keychain item, a report that is not a nightly report" {
  local case
  while IFS='|' read -r case want; do
    rm -f "$CURL.argv"
    case "$case" in
      no-url) send CLAUDE_MAINTENANCE_REPORT_SMTP_URL= ;;
      http-url) send CLAUDE_MAINTENANCE_REPORT_SMTP_URL=https://smtp.example.test ;;
      url-path) send CLAUDE_MAINTENANCE_REPORT_SMTP_URL='smtps://smtp.example.test/x?y' ;;
      injected-to) send CLAUDE_MAINTENANCE_REPORT_MAIL_TO=$'me@example.test\r\nBcc: you@example.test' ;;
      named-to) send CLAUDE_MAINTENANCE_REPORT_MAIL_TO='Me <me@example.test>' ;;
      two-to) send CLAUDE_MAINTENANCE_REPORT_MAIL_TO='me@example.test,you@example.test' ;;
      two-at) send CLAUDE_MAINTENANCE_REPORT_MAIL_TO='me@you@example.test' ;;
      empty-local) send CLAUDE_MAINTENANCE_REPORT_MAIL_TO='@example.test' ;;
      cntrl-to) send CLAUDE_MAINTENANCE_REPORT_MAIL_TO=$'me\x01@example.test' ;;
      cntrl-user) send CLAUDE_MAINTENANCE_REPORT_SMTP_USER=$'relay\naccount' ;;
      no-keychain) send KEYCHAIN_ACCOUNT=someone-else ;;
      not-report) printf '<html></html>\n' > "$BATS_TEST_TMPDIR/other.html"; HTML_SAVED="$HTML"
        HTML="$BATS_TEST_TMPDIR/other.html"; send; HTML="$HTML_SAVED" ;;
      no-file) HTML_SAVED="$HTML"; HTML="$BATS_TEST_TMPDIR/missing.html"; send; HTML="$HTML_SAVED" ;;
    esac
    [ "$case $status" = "$case 1" ]
    [ "$case $stderr" = "$case send-nightly-report.zsh: $want" ]
    [ ! -e "$CURL.argv" ]
  done <<EOF
no-url|CLAUDE_MAINTENANCE_REPORT_SMTP_URL is not set
http-url|CLAUDE_MAINTENANCE_REPORT_SMTP_URL must be smtps://host[:port] or smtp://host[:port]
url-path|CLAUDE_MAINTENANCE_REPORT_SMTP_URL must be smtps://host[:port] or smtp://host[:port]
injected-to|CLAUDE_MAINTENANCE_REPORT_MAIL_TO is not one plain address
named-to|CLAUDE_MAINTENANCE_REPORT_MAIL_TO is not one plain address
two-to|CLAUDE_MAINTENANCE_REPORT_MAIL_TO is not one plain address
two-at|CLAUDE_MAINTENANCE_REPORT_MAIL_TO is not one plain address
empty-local|CLAUDE_MAINTENANCE_REPORT_MAIL_TO is not one plain address
cntrl-to|CLAUDE_MAINTENANCE_REPORT_MAIL_TO is not one plain address
cntrl-user|CLAUDE_MAINTENANCE_REPORT_SMTP_USER is malformed
no-keychain|no Keychain item for the SMTP account (service claude-maintenance-report-smtp), or the Keychain is locked
not-report|$BATS_TEST_TMPDIR/other.html is not a nightly report: no dated title
no-file|cannot read the report $BATS_TEST_TMPDIR/missing.html
EOF
}

@test "a report with a title but no waiting row is refused, and an empty or multi-line Keychain password too" {
  printf '<title>Maintenance report 2026-11-28</title>\n' > "$BATS_TEST_TMPDIR/half.html"
  run --separate-stderr env CLAUDE_MAINTENANCE_REPORT_MAIL_TO=me@example.test \
    CLAUDE_MAINTENANCE_REPORT_SMTP_URL=smtp://smtp.example.test zsh "$SEND" "$BATS_TEST_TMPDIR/half.html"
  [ "$status:$stderr" = "1:send-nightly-report.zsh: $BATS_TEST_TMPDIR/half.html is not a nightly report: no \"Waiting for a human\" summary row" ]
  printf '#!/bin/sh\nexit 0\n' > "$BATS_TEST_TMPDIR/bin/security"
  send
  [ "$status:$stderr" = "1:send-nightly-report.zsh: the Keychain item for the SMTP account holds no single-line password" ]
  [ ! -e "$CURL.argv" ]
  printf '#!/bin/sh\nprintf "line1\\nline2\\n"\n' > "$BATS_TEST_TMPDIR/bin/security"
  send
  [ "$status:$stderr" = "1:send-nightly-report.zsh: the Keychain item for the SMTP account holds no single-line password" ]
  [ ! -e "$CURL.argv" ]
}

@test "a Keychain password security prints as hex is decoded; one that is itself hex digits is sent as it is" {
  # pässwört: -w prints its bytes in hex, and -g marks that form with 0x
  cat > "$BATS_TEST_TMPDIR/bin/security" <<'EOF'
#!/bin/sh
case "$6" in
  -w) echo 70c3a4737377c3b67274 ;;
  -g) echo 'password: 0x70C3A4737377C3B67274  "p\303\244ssw\303\266rt"' >&2 ;;
esac
EOF
  send
  [ "$status" -eq 0 ]
  [ "$(cat "$CURL.stdin")" = 'user = "me@example.test:pässwört"' ]
  printf '#!/bin/sh\n[ "$6" = -w ] && echo 70c3a4 || echo '"'"'password: "70c3a4"'"'"' >&2\n' > "$BATS_TEST_TMPDIR/bin/security"
  send
  [ "$status" -eq 0 ]
  [ "$(cat "$CURL.stdin")" = 'user = "me@example.test:70c3a4"' ]
}

@test "usage: no report or two, exit 2, even with mail off" {
  run --separate-stderr zsh "$SEND"
  [ "$status:$stderr" = "2:usage: send-nightly-report.zsh <report.html>" ]
  run --separate-stderr zsh "$SEND" "$HTML" "$HTML"
  [ "$status:$stderr" = "2:usage: send-nightly-report.zsh <report.html>" ]
}
