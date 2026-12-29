#!/usr/bin/env zsh
# gather-semgrep.zsh — run one semgrep scan for a gather script and tell a
# failed scan from a clean one (#3962). Called by the Go, Java and Python
# gathers, which check first that a `semgrep` binary is on PATH.
#
# Usage:
#   gather-semgrep.zsh <repo_path> <language_pack>     # e.g. . p/golang
#
# No usage metrics leave the scanned repository, so `--metrics=off` stays.
# semgrep refuses `--config=auto` with metrics off, hence the explicit
# rulesets: `p/default` plus the language's own pack. semgrep still contacts
# its registry to download the rules.
#
# Output (stdout, JSON): semgrep's results array; `[]` when the scan failed.
#
# Stderr: nothing on a completed scan. On a failed one, a single line that
# quotes semgrep's own error, which the caller puts into the payload's notes[].
#
# Exit codes:
#   0 → the scan completed, with or without findings (semgrep exit 0 or 1; with
#       `--error`, 1 means findings). A file semgrep could not parse is listed
#       in its report's `errors` and does not make the scan a failure.
#   1 → the scan failed: any other semgrep exit, or no readable report.
#   2 → usage error.

set -euo pipefail

repo="${1:-}"
pack="${2:-}"
[[ $# -eq 2 && -d "$repo" && "$pack" == p/?* ]] \
  || { print -u2 -- "usage: $0 <repo_path> <language_pack>  (e.g. . p/golang)"; exit 2; }
cd "$repo"

scratch=$(mktemp -d); trap 'rm -rf "$scratch"' EXIT
report="$scratch/report.json"

# No `--quiet`: with it semgrep prints nothing at all for some failures, an
# unreachable registry among them, and there would be no error to quote.
rc=0
command semgrep --config=p/default --config="$pack" --json --error --metrics=off . \
  > "$report" 2> "$scratch/stderr" || rc=$?

if (( rc <= 1 )) && jq -ces 'if length == 1 then .[0].results | arrays else empty end' \
     "$report" > "$scratch/results.json" 2>/dev/null; then
  cat "$scratch/results.json"
  exit 0
fi

# errors_of <jq filter on one entry> — the matching messages, on one line.
errors_of() {
  jq -rs "[.[0].errors[]? | select($1) | .message // empty] | join(\"; \")" \
    "$report" 2>/dev/null | tr -s '[:space:]' ' ' || true
}

# semgrep reports its error in the JSON report or on stderr, depending on the
# failure. Its real errors come first, then stderr, and a warning only when
# there is nothing else. A stderr traceback ends with its cause, so keep the end.
message=$(errors_of '.level != "warn"')
message="${${message% }[1,600]}"
if [[ -z "$message" ]]; then
  message=$(tr -s '[:space:]' ' ' < "$scratch/stderr" || true)
  message="${${message# }% }"
  (( ${#message} > 600 )) && message="…${message[-600,-1]}"
fi
[[ -n "$message" ]] || { message=$(errors_of 'true'); message="${${message% }[1,600]}"; }

print -- '[]'
print -u2 -- "semgrep scan failed (exit $rc), so its findings can't be collected: ${message:-semgrep printed no error.}"
exit 1
