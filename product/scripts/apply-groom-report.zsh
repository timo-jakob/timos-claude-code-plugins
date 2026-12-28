#!/usr/bin/env zsh
# Apply an approved grooming report: close what the maintainer approved and
# write the facts of the issues that stay open (#3785, epic #3197).
#
#   apply-groom-report.zsh --report <report.md> --approved <approved.json> [--dry-run]
#
# --report    the report build-groom-report.zsh wrote, ending in its
#             groom-report/v1 block (ARCHITECTURE.md, *Grooming report contract
#             (`groom-report/v1`)*). The repository is the block's `repo`.
# --approved  the maintainer's approval of that report, one JSON object:
#               { "schema": "groom-approval/v1", "report_sha256": "<sha256 of the report file>",
#                 "close": [<issue numbers>], "types_approved": true | false }
#             every number at most once.
# --dry-run   read GitHub as a real run does, and make no write call; the
#             result names what a real run would do.
#
# Before any gh call it refuses, exit 2, an approval that is not
# groom-approval/v1, a report_sha256 that does not match the report, a report
# with no readable groom-report/v1 block, a number in `close` the report does
# not list or whose verdict is not a close, and facts groom-facts.zsh would
# refuse. Then, reading each issue again:
#
# For each number in `close`, in its order, the first that holds:
#   1. the issue is already closed, by an earlier run or by hand: already_done.
#      It gets no comment and no fingerprint comparison.
#   2. its fingerprint differs from the report's: skipped_changed, not closed.
#   3. otherwise: the close comment is posted unless the issue already carries
#      this report's, then the issue is closed, `close-done` as completed,
#      `close-duplicate` as duplicate and every other close as not planned:
#      closed.
# The close comment's first line is `<!-- groom-close/v1 -->` and its second
# `<!-- report_sha256: <the report's sha256> -->`. It counts only from a trusted
# author, by readiness-stamp.zsh's rule as groom-facts.zsh reads it, and only
# when its second line names the report being applied: the close comment of an
# earlier grooming, on an issue reopened since, stops nothing. It only stops a
# second comment: it never counts an open issue as done.
# Comments are not part of the fingerprint, so a comment an earlier run left
# does not change it.
#
# For each item whose verdict is keep or refine and which carries facts, by
# number: when the issue is closed or its fingerprint changed, skipped_changed.
# Otherwise, with types_approved, its facts are written with groom-facts.zsh
# write: facts_written. Without types_approved, a decline at Approval 5 never
# erases facts approved earlier (#3828), so apply first runs groom-facts.zsh
# read on the issue, and only then:
#   - read exits 0, the issue holds readable facts: nothing is written, and it
#     keeps the type and rests_on it had: facts_kept;
#   - read exits 1, the issue has no facts comment: its facts are written with
#     `type` null and `rests_on` []: facts_written;
#   - read exits 3, or any other code, the facts could not be read: apply stops
#     with exit 3 and names the issue, writing no facts for it.
# With types_approved, apply never runs groom-facts.zsh read.
#
# The fingerprint is groom-evidence.zsh's: the sha256 of the compact JSON
# {body, labels, state, title}, the labels sorted.
#
# stdout: one JSON object {closed[], facts_written[], skipped_changed[],
# already_done[], facts_kept[]}, each a list of issue numbers. An issue in
# facts_kept is in neither facts_written nor skipped_changed.
#
# Exit codes:
#   0 applied, skipped_changed empty; facts_kept may be non-empty
#   2 usage, or an input refused as above; nothing applied
#   3 a gh failure or a missing tool: it stops, prints no result and names on
#     stderr what failed. Running it again repeats no close and no close
#     comment, and finishes the rest once the failure is gone. These do not go
#     away by themselves and need a human before the next run: an issue of the
#     report that no longer resolves, and a facts write groom-facts.zsh refuses
#     (its exit 3 for two facts comments on the issue, or for a writer the trust
#     rule does not cover), and, without types_approved, a facts read
#     groom-facts.zsh cannot answer (its exit 3 for two facts comments on the
#     issue or an unreadable facts block; a gh failure inside it goes away by
#     itself).
#   5 applied, with skipped_changed non-empty
# 0 for -h or --help.

emulate -L zsh
set -uo pipefail

local me="${0:t}" here="${0:A:h}"
readonly MARKER='<!-- groom-close/v1 -->'

help() {
  print -r -- "usage: $me --report <report.md> --approved <approved.json> [--dry-run]"
}
usage() { help >&2; exit 2; }
refuse() { print -r -- "$me: $*" >&2; exit 2; }

local report="" approved=""
local -i dry=0
while (( $# > 0 )); do
  case "$1" in
    -h|--help) help; exit 0 ;;
    --dry-run) dry=1; shift ;;
    --report|--approved)
      (( $# >= 2 )) && [[ -n "$2" && "$2" != --* ]] || { print -r -- "$me: $1 needs a value" >&2; usage; }
      case "$1" in
        --report) report="$2" ;;
        --approved) approved="$2" ;;
      esac
      shift 2 ;;
    *) print -r -- "$me: unknown argument: $1" >&2; usage ;;
  esac
done
[[ -n "$report" ]] || { print -r -- "$me: --report is required" >&2; usage; }
[[ -n "$approved" ]] || { print -r -- "$me: --approved is required" >&2; usage; }
[[ -f "$report" && -r "$report" ]] || refuse "cannot read the report: $report"
[[ -f "$approved" && -r "$approved" ]] || refuse "cannot read the approval: $approved"

local work=""
trap '[[ -z "$work" ]] || rm -rf -- "$work"' EXIT
fail() { print -r -- "$me: $*" >&2; exit 3; }

command -v jq >/dev/null 2>&1 || fail "jq is not on PATH"
local -a hasher
if command -v shasum >/dev/null 2>&1; then hasher=(shasum -a 256)
elif command -v sha256sum >/dev/null 2>&1; then hasher=(sha256sum)
else fail "no shasum/sha256sum on PATH"
fi
work="$(mktemp -d "${TMPDIR:-/tmp}/groom-apply.XXXXXX")" || fail "cannot make a work dir"

# sha <file> — its sha256, hex
sha() { local h; h="$("${hasher[@]}" < "$1")" || fail "the sha256 tool failed"; print -r -- "${h%% *}"; }

# 1. The approval, and that it approves this very report.
jq -e -s 'length == 1 and (.[0] | type == "object"
  and (keys == ["close", "report_sha256", "schema", "types_approved"])
  and .schema == "groom-approval/v1"
  and (.report_sha256 | type == "string" and test("^[0-9a-f]{64}$"))
  and (.close | type == "array" and all(.[]; type == "number" and . >= 1 and . == floor)
    and length == (unique | length))
  and (.types_approved | type == "boolean"))' "$approved" >/dev/null 2>&1 \
  || refuse "not a groom-approval/v1 document: $approved"
local report_sha
report_sha="$(sha "$report")"
[[ "$(jq -r .report_sha256 "$approved")" == "$report_sha" ]] \
  || refuse "the approval's report_sha256 does not match the report: it approved another version of it"

# 2. The report's block: the json fence after its groom-report/v1 summary line.
tr -d '\r' < "$report" | awk '
  /^<summary>machine-readable grooming report \(groom-report\/v1\)/ { after = 1; next }
  after && !done && /^[ \t]*```json[ \t]*$/ { fence = 1; next }
  fence && /^[ \t]*```[ \t]*$/ { fence = 0; done = 1 }
  fence { print }' > "$work/block.json"
jq -e -s 'length == 1 and (.[0] | .schema == "groom-report/v1"
  and (.repo | type == "string" and test("^[A-Za-z0-9._-]+/[A-Za-z0-9._-]+$"))
  and (.items | type == "array" and all(.[];
    (.number | type == "number" and . >= 1 and . == floor)
    and (.fingerprint | type == "string" and test("^[0-9a-f]{64}$"))
    and (.verdict | type == "string")
    and (.evidence | type == "array" and all(.[]; type == "string"))
    and (.rule | type | IN("string", "null")) and (.charter_entry | type | IN("string", "null"))
    and (.duplicate_of | type | IN("number", "null"))
    and (.facts | type | IN("object", "null"))))
  and ([.items[].number] | length == (unique | length)))' "$work/block.json" >/dev/null 2>&1 \
  || refuse "no readable groom-report/v1 block in the report: $report"
local repo
repo="$(jq -r .repo "$work/block.json")"

# 3. Every approved number is a close the report proposes.
local why
why="$(jq -r --slurpfile a "$approved" '(.items | map({key: "\(.number)", value: .}) | from_entries) as $items
  | $a[0].close[] | . as $n | $items["\($n)"]
  | if . == null then "#\($n) is not in the report"
    elif (.verdict | startswith("close-")) | not then "#\($n) is not a close in the report: its verdict is \(.verdict)"
    else empty end' "$work/block.json")" || fail "could not read the approval against the report"
[[ -z "$why" ]] || { print -r -- "$why" | sed "s/^/$me: /" >&2; exit 2; }

# 4. The facts to write, as they will be written, each checked now: a block
# groom-facts.zsh refuses would stop the run halfway.
mkdir -p -- "$work/facts"
local -a keep
keep=( $(jq -r --argjson t "$(jq .types_approved "$approved")" '.items[]
  | select((.verdict | IN("keep", "refine")) and .facts != null)
  | .number, (.facts | if $t then . else .type = null | .rests_on = [] end | tojson)' "$work/block.json" \
  | paste - - | while IFS=$'\t' read -r n block; do
      print -r -- "$block" > "$work/facts/$n.json" && print -r -- "$n"
    done) )
local n bad=""
for n in "${keep[@]}"; do
  why="$("$here/groom-facts.zsh" validate --file "$work/facts/$n.json" 2>&1)" && continue
  bad+="$me: the facts for #$n do not hold: ${why//$'\n'/; }"$'\n'
done
[[ -z "$bad" ]] || { print -rn -- "$bad" >&2; exit 2; }

# 5. Apply.
local owner="${repo%%/*}" name="${repo#*/}"
readonly Q_ISSUE='query GroomApply($owner: String!, $name: String!, $number: Int!) {
  repository(owner: $owner, name: $name) { issue(number: $number) {
    number title body state labels(first: 100) { nodes { name } } } } }'
readonly TRUSTED='
def trusted($owner):
  (.author_association // "" | IN("OWNER", "MEMBER", "COLLABORATOR"))
  or ((.user.type // "") == "Bot"
      and ((.user.login // "") | ascii_downcase | sub("\\[bot\\]$"; ""))
          == "claude-maintenance-" + ($owner | ascii_downcase));'
local -a closed facts_written skipped already kept
local -i types rc
[[ "$(jq -r .types_approved "$approved")" == true ]] && types=1 || types=0
local state fp

# reread <n> — sets state and fp from the issue as it is now
reread() {
  gh api graphql -f "query=$Q_ISSUE" -F "owner=$owner" -F "name=$name" -F "number=$1" \
    > "$work/issue.json" 2>"$work/gh.err" || {
    why="$(head -n 1 "$work/gh.err")"
    fail "gh failed reading #$1 of $repo${why:+: $why}${closed:+ (closed so far: #${(j:, #:)closed})}"
  }
  state="$(jq -r '.data.repository.issue | if type == "object" and (.state | type) == "string"
    and (.title | type) == "string" then .state else error("no issue") end' "$work/issue.json" 2>/dev/null)" \
    || fail "gh gave an unreadable answer for #$1 of $repo"
  jq -j '.data.repository.issue
    | {body: .body, labels: ([.labels.nodes[].name] | sort), state: .state, title: .title} | tojson' \
    "$work/issue.json" > "$work/fp.doc" || fail "gh gave an unreadable answer for #$1 of $repo"
  fp="$(sha "$work/fp.doc")"
}

# has_marker <n> — whether a trusted close comment of this report is on the issue already
has_marker() {
  gh api --paginate "repos/$repo/issues/$1/comments?per_page=100" > "$work/comments.json" 2>"$work/gh.err" \
    || fail "gh failed reading the comments of #$1 of $repo"
  local found
  found="$(jq -rs --arg m "$MARKER" --arg r "$STAMP" --arg owner "$owner" "$TRUSTED"'
    [.[] | if type == "array" then .[] else error("not a comment list") end
      | select(type == "object" and (.body | type) == "string")
      | select(.body | gsub("\r"; "") | split("\n") | map(sub("\\s+$"; "")) | .[0:2] == [$m, $r])
      | select(trusted($owner))] | length > 0' "$work/comments.json" 2>/dev/null)" \
    || fail "gh gave an unreadable comment list for #$1 of $repo"
  [[ "$found" == true ]]
}

# The close comment: the report it came from, the reason, the evidence as plain
# text, how to overrule it.
readonly STAMP="<!-- report_sha256: $report_sha -->"
readonly COMMENT='
def esc:
  gsub("[\\x00-\\x20\\x7f]+"; " ") | sub("^ "; "") | sub(" $"; "")
  | gsub("(?<c>[\\\\`*_\\[\\]<>~|$@&])"; "\\\(.c)")
  | gsub("://"; "\\://") | gsub("(?<w>[Ww][Ww][Ww])\\."; "\(.w)\\.");
.items[] | select(.number == $n)
| (if .verdict == "close-done" then "done"
   elif .verdict == "close-superseded" then "superseded"
   elif .verdict == "close-duplicate" then
     "a duplicate" + (if .duplicate_of != null then " of #\(.duplicate_of)" else "" end)
   elif .verdict == "close-not-worth-building" then
     "not worth building" + (if .rule != null then ", by the grooming rule \(.rule | esc)" else "" end)
   elif .verdict == "close-no-longer-wanted" then
     "no longer wanted" + (if .charter_entry != null then ": it contradicts the charter entry \(.charter_entry | esc)"
       else "" end)
   else .verdict | esc end) as $reason
| [ $marker,
    $stamp,
    "The backlog groomer (`/product:groom-backlog`) closed this issue as \($reason), with the maintainer'"'"'s approval.",
    "",
    "Evidence:",
    "",
    (.evidence | map(esc | select(. != "")) | if length == 0 then ["- none recorded"] else map("- " + .) end | .[]),
    "",
    "Reopen it if you want it after all." ]
| join("\n")'

local verdict body payload reason
for n in $(jq -r '.close[]' "$approved"); do
  reread "$n"
  if [[ "$state" != OPEN ]]; then
    already+=("$n")
    continue
  fi
  if [[ "$fp" != "$(jq -r --argjson n "$n" '.items[] | select(.number == $n) | .fingerprint' "$work/block.json")" ]]
  then
    skipped+=("$n")
    continue
  fi
  if (( dry == 0 )); then
    if ! has_marker "$n"; then
      body="$(jq -r --argjson n "$n" --arg marker "$MARKER" --arg stamp "$STAMP" "$COMMENT" "$work/block.json")" \
        || fail "could not write the close comment for #$n"
      payload="$(jq -n --arg b "$body" '{body: $b}')"
      print -r -- "$payload" | gh api -X POST "repos/$repo/issues/$n/comments" --input - >/dev/null 2>&1 \
        || fail "gh failed posting the close comment on #$n of $repo${closed:+ (closed so far: #${(j:, #:)closed})}"
    fi
    verdict="$(jq -r --argjson n "$n" '.items[] | select(.number == $n) | .verdict' "$work/block.json")"
    case "$verdict" in
      close-done) reason=completed ;;
      close-duplicate) reason=duplicate ;;
      *) reason=not_planned ;;
    esac
    gh api -X PATCH "repos/$repo/issues/$n" -f state=closed -f "state_reason=$reason" \
      >/dev/null 2>&1 \
      || fail "gh failed closing #$n of $repo${closed:+ (closed so far: #${(j:, #:)closed})}"
  fi
  closed+=("$n")
done

for n in "${keep[@]}"; do
  reread "$n"
  if [[ "$state" != OPEN \
    || "$fp" != "$(jq -r --argjson n "$n" '.items[] | select(.number == $n) | .fingerprint' "$work/block.json")" ]]
  then
    skipped+=("$n")
    continue
  fi
  if (( types == 0 )); then
    # A decline never erases facts approved earlier (#3828).
    rc=0
    "$here/groom-facts.zsh" read --repo "$repo" --issue "$n" >/dev/null 2>"$work/read.err" || rc=$?
    if (( rc == 0 )); then
      kept+=("$n")
      continue
    fi
    if (( rc != 1 )); then
      cat -- "$work/read.err" >&2
      fail "groom-facts.zsh could not read the facts of #$n of $repo, so none were written for it"
    fi
  fi
  if (( dry == 0 )); then
    "$here/groom-facts.zsh" write --repo "$repo" --issue "$n" --file "$work/facts/$n.json" >/dev/null \
      || fail "groom-facts.zsh could not write the facts of #$n of $repo"
  fi
  facts_written+=("$n")
done

# list <numbers...> — a JSON array of them
list() { print -r -- "[${(j:,:)@}]"; }
jq -nc --argjson c "$(list "${closed[@]}")" --argjson f "$(list "${facts_written[@]}")" \
  --argjson s "$(list "${skipped[@]}")" --argjson a "$(list "${already[@]}")" \
  --argjson k "$(list "${kept[@]}")" \
  '{closed: $c, facts_written: $f, skipped_changed: $s, already_done: $a, facts_kept: $k}'
(( ${#skipped} == 0 )) || exit 5
exit 0
