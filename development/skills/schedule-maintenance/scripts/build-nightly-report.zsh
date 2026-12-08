#!/usr/bin/env zsh
# The nightly maintenance report (#3218): one self-contained HTML file across
# every repo a wave maintained, rendered from the night's maintenance-run/v1
# records (ARCHITECTURE.md, *Maintenance run record*), never from prose.
#
# Usage: build-nightly-report.zsh <run-dir> [--date <YYYY-MM-DD>]
#
# Reads every *.json in <run-dir> that is a maintenance-run/v1 record (anything
# else is skipped with a line on stderr) and writes <report-dir>/<date>.html and
# a byte-identical <report-dir>/latest.html, each through a temporary file
# renamed into place. <report-dir> is CLAUDE_MAINTENANCE_REPORT_DIR (a leading
# ~/ is expanded, and a relative path is taken from $HOME, never the cwd),
# default "$HOME/Documents/Maintenance Reports"; it is created when missing. <date> defaults to today's local date.
#
# The report: a summary across all repos first (merged, waiting for a human,
# bugs awaiting confirmation, parked, deferred, could not start), then one
# section per repo in registry order (~/.claude/maintenance-schedule/
# registry.json; a repo not in it follows, by name), with its outcome, reason
# and links. Every title, note, reason and URL is HTML-escaped (jq @html); a URL
# becomes a link only when it is http(s). The stylesheet templates/report.css is
# inlined: no <script>, no <link>, no src attribute, and a Content-Security-Policy
# that loads nothing.
#
# stdout: the dated file's absolute path.
#
# Exit codes: 0 written · 1 no record in <run-dir> (or no <run-dir>; nothing is
# written), jq missing, the stylesheet unreadable or the report directory not
# writable · 2 usage: no or two run directories, a <run-dir> that is not a
# directory, an unknown argument, or a --date that is not a real YYYY-MM-DD

set -uo pipefail
zmodload zsh/datetime

usage() { print -u2 "usage: build-nightly-report.zsh <run-dir> [--date <YYYY-MM-DD>]"; exit 2; }
bad() { print -u2 -r -- "build-nightly-report.zsh: $1"; usage; }
die() { print -u2 -r -- "build-nightly-report.zsh: $1"; exit 1; }

run_dir="" date="" have_date=0
while (( $# > 0 )); do
  case "$1" in
    --date)
      (( $# >= 2 )) || bad "--date needs a value"
      (( ! have_date )) || bad "--date given twice"
      date="$2" have_date=1; shift 2 ;;
    -*) bad "unknown argument '$1'" ;;
    *) [[ -z "$run_dir" ]] || bad "more than one run directory"; run_dir="$1"; shift ;;
  esac
done
[[ -n "$run_dir" ]] || bad "no run directory"
[[ ! -e "$run_dir" || -d "$run_dir" ]] || bad "$run_dir is not a directory"
if (( have_date )); then
  [[ "$date" =~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' ]] && t="$(strftime -r %Y-%m-%d "$date" 2>/dev/null)" &&
    [[ "$(strftime %Y-%m-%d "$t")" == "$date" ]] || bad "--date must be a real YYYY-MM-DD date, not '$date'"
else
  date="$(strftime %Y-%m-%d "$EPOCHSECONDS")"
fi

command -v jq >/dev/null 2>&1 || die "jq not found"
css="$(<"${0:A:h}/../templates/report.css")" 2>/dev/null || die "cannot read templates/report.css"

records=()
for f in "$run_dir"/*.json(N); do
  if jq -e '.schema == "maintenance-run/v1" and (.repo | type == "string")' "$f" >/dev/null 2>&1; then
    records+=("$f")
  else
    print -u2 -r -- "build-nightly-report.zsh: skipping $f: not a maintenance-run/v1 record"
  fi
done
(( ${#records} > 0 )) || die "no maintenance-run/v1 record in $run_dir; no report written"

order="$(jq -c '[.[]? | .repo? | strings]' "$HOME/.claude/maintenance-schedule/registry.json" 2>/dev/null)"
[[ -n "$order" ]] || order='[]'

html="$(jq -r -s --arg date "$date" --arg css "$css" --argjson order "$order" '
  def h: tostring | @html;
  def link_ok: type == "string" and test("^https?://[^\\s\"<>]+$");
  def lists: [["merged", "Merged"], ["opened", "Opened"], ["waiting", "Waiting for a human"],
    ["parked", "Parked"], ["deferred", "Deferred"]];
  def buglists: [["fixed", "Fixed"], ["analysed", "Analysed"],
    ["awaiting_confirmation", "Awaiting a code owner'"'"'s confirmation"], ["not_a_bug", "Not a bug"],
    ["not_eligible", "Not eligible"], ["not_reproducing", "Spec does not reproduce"]];
  def concerns: [["security", "Security"], ["dependencies", "Dependencies"], ["bugs", "Bugs"],
    ["codequality", "Code quality"], ["topic", "Topic checks"]];
  def outcomes: {"completed": "completed", "cut-off": "cut off", "could-not-start": "could not start",
    "outside-window": "outside the window", "skipped-running": "skipped: an earlier wave was running"};
  def item:
    (.url | link_ok) as $a
    | "<li>" + (if $a then "<a href=\"" + (.url | h) + "\">" else "" end)
      + (if .number != null then "#" + (.number | h) + " " else "" end) + ((.title // "") | h)
      + (if $a then "</a>" else "" end)
      + (if .note != null then " — " + (.note | h) else "" end) + "</li>";
  def block($obj; $names; $tag):
    [$names[] as [$k, $label] | ([($obj | objects | .[$k]) // [] | arrays | .[] | objects]) as $l
      | select($l | length > 0)
      | "<\($tag)>" + $label + " (\($l | length))</\($tag)><ul>" + ($l | map(item) | join("")) + "</ul>"]
    | join("");
  def total($k): [.[] | (.concerns | objects | .[] | objects | .[$k] | arrays | length)] | add // 0;
  def section:
    (.outcome as $o | if outcomes | has($o) then $o else "unknown" end) as $o
    | ([concerns[] as [$c, $label] | block(.concerns | objects | .[$c]; lists; "h4") as $b
        | select($b != "") | "<h3>" + $label + "</h3>" + $b] | join("")) as $work
    | block(.bugs; buglists; "h4") as $bugs
    | "<section class=\"repo\"><h2>" + (.repo | h) + "</h2>"
      + "<p><span class=\"outcome outcome-\($o)\">" + (outcomes[$o] // (.outcome | h)) + "</span></p>"
      + (if .reason != null then "<p class=\"reason\">" + (.reason | h) + "</p>" else "" end)
      + "<p class=\"times\">Started " + (.started_at | h) + ", ended " + (.ended_at | h)
      + (if .log_comment_url | link_ok
         then " · <a href=\"" + (.log_comment_url | h) + "\">Maintenance log comment</a>" else "" end) + "</p>"
      + $work + (if $bugs == "" then "" else "<h3>Bug analysis</h3>" + $bugs end)
      + (if $work == "" and $bugs == "" then "<p class=\"nothing\">Nothing to report.</p>" else "" end)
      + "</section>";
  ($order | to_entries | map({(.value): .key}) | add // {}) as $pos
  | sort_by([($pos[.repo] // 1000000000), .repo])
  | [["Merged", total("merged")], ["Waiting for a human", total("waiting")],
     ["Bugs awaiting confirmation", ([.[] | .bugs | objects | .awaiting_confirmation | arrays | length] | add // 0)],
     ["Parked", total("parked")], ["Deferred", total("deferred")],
     ["Could not start", ([.[] | select(.outcome == "could-not-start")] | length)]] as $sum
  | "<!DOCTYPE html>\n<html lang=\"en\">\n<head>\n<meta charset=\"utf-8\">\n"
    + "<meta http-equiv=\"Content-Security-Policy\" content=\"default-src '"'"'none'"'"'; "
    + "style-src '"'"'unsafe-inline'"'"'\">\n"
    + "<meta name=\"viewport\" content=\"width=device-width, initial-scale=1\">\n"
    + "<title>Maintenance report " + ($date | h) + "</title>\n<style>\n" + $css + "\n</style>\n</head>\n<body>\n"
    + "<h1>Maintenance report " + ($date | h) + "</h1>\n"
    + "<p class=\"meta\">\(length) repo(s) maintained by this Mac.</p>\n"
    + "<h2>Summary</h2>\n<table class=\"summary\">"
    + ($sum | map("<tr><th>" + .[0] + "</th><td>\(.[1])</td></tr>") | join("")) + "</table>\n"
    + (map(section) | join("\n")) + "\n</body>\n</html>"
' "${records[@]}")" || die "the records could not be rendered"

report_dir="${CLAUDE_MAINTENANCE_REPORT_DIR:-$HOME/Documents/Maintenance Reports}"
[[ "$report_dir" != "~" && "$report_dir" != "~/"* ]] || report_dir="$HOME${report_dir#\~}"
[[ "$report_dir" == /* ]] || report_dir="$HOME/$report_dir"
report_dir="${report_dir:a}"
mkdir -p -- "$report_dir" 2>/dev/null || die "cannot create $report_dir"

# put <name>: the report, through a temporary file renamed into place
put() {
  local tmp
  tmp="$(mktemp "$report_dir/.report.XXXXXX" 2>/dev/null)" || die "cannot write in $report_dir"
  print -r -- "$html" > "$tmp" && mv -f -- "$tmp" "$report_dir/$1" || { rm -f -- "$tmp"; die "cannot write $1"; }
}
put "$date.html"
put latest.html
print -r -- "$report_dir/$date.html"
