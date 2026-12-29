#!/usr/bin/env zsh
# The backlog groomer's evidence: what can be proven about each open issue
# without AI (#3782, epic #3197).
#
#   groom-evidence.zsh --repo <owner/name> [--issue <N>... | --rests-on <id>[,<id>...]] [--idle-days 90]
#                      --out <evidence.json>
#
# It only reads GitHub, and writes one groom-evidence/v1 document to --out:
#
#   { "schema": "groom-evidence/v1", "repo": "<owner/name>", "taken_at": "<UTC>",
#     "issues": [ { "number", "title", "labels": [], "created_at", "updated_at",
#                   "fingerprint", "parent", "sub_issues", "blocked_by": [], "proven",
#                   "hints": [] } ] }
#
# one entry per open issue, by number. Without --issue it reads every open
# issue, page by page, with no cap at 1,000; with --issue it reads only those,
# and a named issue that is not open is skipped with one stderr line.
# --rests-on reads every open issue and keeps only those with a readable facts
# block whose rests_on names one of the ids, given comma-separated, each a charter
# entry id such as S-3, and repeatable (#3790): the issues a direction change that
# retired or rewrote those entries leaves to be judged again. An id no issue rests
# on keeps none, and the issue list is empty. --rests-on and --issue are not combined.
#
# fingerprint  the sha256 of the compact JSON {body, labels, state, title}, the
#              labels sorted: it moves when the title, the body, a label or the
#              state changes, and not when a comment is added.
# parent       {number, state} of the native parent, the state lower-case. A
#              `test-case` issue without one takes the story its body names in the
#              spin-out marker of test-case-spinout.zsh, a whole line of the body's
#              leading comments: `<!-- test-case: story=<N> id=<id> -->`. Null when
#              there is neither, the marker is malformed, or no issue of this
#              repository but the test case itself has that number.
# sub_issues   how many native sub-issues the issue has, open and closed: 0 for
#              none. Above 0 the issue is an epic, with or without the `epic` label.
# blocked_by   the numbers of the issue's native blockers that are issues of this
#              repository, open or closed, sorted ascending with no repeats: [] for
#              none. Always present. A blocker in another repository is left out,
#              since a bare number cannot name it. It is read with the issue, in the
#              same calls, and is not part of the fingerprint (#3878).
# proven       null, or {verdict, evidence: [<string>]}, the first that holds of:
#   follows-parent   a `test-case` issue with a parent, native or by its marker; the
#                    evidence names the parent and its state. A parent proves
#                    nothing for any other issue.
#   close-done       a merged pull request whose title or body declares this
#                    still-open issue closed with a closing keyword (close,
#                    closes, closed, fix, fixes, fixed, resolve, resolves,
#                    resolved, a colon allowed) before `#N` when the pull request
#                    is in this repository, or before `<owner/name>#N` or the
#                    issue's URL from any repository. A pull request that only
#                    names the issue, as `(#12 part 3)` does, proves nothing. A
#                    reopen of the issue later than the pull request's merge
#                    means the issue was reopened on purpose: that pull request
#                    then proves nothing and stays a hint (#3814).
#   close-duplicate  GitHub's duplicate marker: the latest duplicate event that names this
#                    issue as the duplicate marks it, and names another issue or pull
#                    request that still resolves as the one that carries on. The issue
#                    others were marked duplicates of is not one.
#   idea-idle        a `type:idea` issue not updated for --idle-days days or more.
#   An issue with the `epic` label or with `sub_issues` above 0 is never proven.
# hints        unproven evidence for the judge, in this order:
#   {kind: "pull-request", number, repo, title, closing_keyword}  each merged
#     pull request that names the issue and did not prove it closed, one a
#     later reopen outdates included;
#   {kind: "readiness-stamp", verdict, risk, at}  the newest trusted readiness
#     stamp, when it is current: no edit of the body, rename of the title or
#     label change postdates it. A change of `needs-refinement` or `blocked` is
#     no label change here: the stamp's key leaves both labels out;
#   {kind: "groom-facts", block}  each trusted groom/v1 facts comment, its block
#     null when groom-facts.zsh would not read it: it holds no single JSON
#     object, `groom-facts.zsh validate` refuses the object, or the issue has
#     more than one facts comment.
# A comment is trusted by readiness-stamp.zsh's rule, as groom-facts.zsh reads
# it: author association OWNER, MEMBER or COLLABORATOR, or the maintenance App bot.
#
# Exit codes: 0 written · 2 usage · 3 a gh failure, an unreadable answer, or jq
# or a sha256 tool missing, or groom-facts.zsh failing to run. On 3 nothing is written to --out. 0 for -h or --help.

emulate -L zsh
zmodload zsh/datetime
set -uo pipefail

local me="${0:t}"

help() {
  print -r -- "usage: $me --repo <owner/name> [--issue <N>... | --rests-on <id>[,<id>...]] [--idle-days 90] --out <evidence.json>"
}
usage() { help >&2; exit 2; }

local repo="" out="" idle=90
local -a wanted rests
local id
while (( $# > 0 )); do
  case "$1" in
    -h|--help) help; exit 0 ;;
    --repo|--issue|--rests-on|--idle-days|--out)
      (( $# >= 2 )) && [[ -n "$2" && "$2" != --* ]] || { print -r -- "$me: $1 needs a value" >&2; usage; }
      case "$1" in
        --repo) repo="$2" ;;
        --issue)
          [[ "$2" =~ '^[1-9][0-9]*$' ]] || { print -r -- "$me: --issue must be a positive number: $2" >&2; usage; }
          (( ${wanted[(Ie)$2]} )) || wanted+=("$2") ;;
        --rests-on)
          [[ "$2" =~ '^[A-Z]+-[1-9][0-9]*(,[A-Z]+-[1-9][0-9]*)*$' ]] \
            || { print -r -- "$me: --rests-on must be charter entry ids such as S-3, comma-separated: $2" >&2; usage; }
          for id in "${(@s:,:)2}"; do (( ${rests[(Ie)$id]} )) || rests+=("$id"); done ;;
        --idle-days)
          [[ "$2" =~ '^[1-9][0-9]*$' ]] || { print -r -- "$me: --idle-days must be a positive number: $2" >&2; usage; }
          idle="$2" ;;
        --out) out="$2" ;;
      esac
      shift 2 ;;
    *) print -r -- "$me: unknown argument: $1" >&2; usage ;;
  esac
done
[[ -n "$repo" ]] || { print -r -- "$me: --repo is required" >&2; usage; }
[[ "$repo" =~ '^[A-Za-z0-9._-]+/[A-Za-z0-9._-]+$' ]] \
  || { print -r -- "$me: --repo must be owner/name: $repo" >&2; usage; }
[[ -n "$out" ]] || { print -r -- "$me: --out is required" >&2; usage; }
(( ${#wanted} == 0 || ${#rests} == 0 )) \
  || { print -r -- "$me: --rests-on and --issue cannot be combined" >&2; usage; }
[[ -d "${out:h}" ]] || { print -r -- "$me: no such directory for --out: ${out:h}" >&2; usage; }

command -v jq >/dev/null 2>&1 || { print -r -- "$me: jq is not on PATH" >&2; exit 3; }
local -a hasher
if command -v shasum >/dev/null 2>&1; then hasher=(shasum -a 256)
elif command -v sha256sum >/dev/null 2>&1; then hasher=(sha256sum)
else print -r -- "$me: no shasum/sha256sum on PATH" >&2; exit 3
fi

local work partial=""
work="$(mktemp -d "${TMPDIR:-/tmp}/groom-evidence.XXXXXX")" \
  || { print -r -- "$me: cannot make a work dir" >&2; exit 3; }
trap 'rm -rf -- "$work"; [[ -z "$partial" ]] || rm -f -- "$partial"' EXIT
fail() { print -r -- "$me: $*" >&2; exit 3; }

readonly PR_FIELDS='number title body merged mergedAt repository { nameWithOwner }'
readonly COMMENT_FIELDS='body authorAssociation author { login __typename }'
readonly EVENT_TYPES='[CROSS_REFERENCED_EVENT, CONNECTED_EVENT, MARKED_AS_DUPLICATE_EVENT,
  UNMARKED_AS_DUPLICATE_EVENT, LABELED_EVENT, UNLABELED_EVENT, RENAMED_TITLE_EVENT, REOPENED_EVENT]'
readonly EVENT_FIELDS="__typename
  ... on CrossReferencedEvent { source { ... on PullRequest { $PR_FIELDS } } }
  ... on ConnectedEvent { subject { ... on PullRequest { $PR_FIELDS } } }
  ... on MarkedAsDuplicateEvent { createdAt canonical { ... on Issue { number } ... on PullRequest { number } }
    duplicate { ... on Issue { number } ... on PullRequest { number } } }
  ... on UnmarkedAsDuplicateEvent { createdAt duplicate { ... on Issue { number } ... on PullRequest { number } } }
  ... on LabeledEvent { createdAt label { name } }
  ... on UnlabeledEvent { createdAt label { name } }
  ... on RenamedTitleEvent { createdAt }
  ... on ReopenedEvent { createdAt }"
readonly ISSUE_FIELDS="number title body state createdAt updatedAt lastEditedAt
  labels(first: 100) { nodes { name } }
  parent { number state }
  subIssuesSummary { total }
  blockedBy(first: 100) { nodes { number repository { nameWithOwner } } }
  comments(first: 100) { pageInfo { hasNextPage } nodes { $COMMENT_FIELDS } }
  timelineItems(first: 100, itemTypes: $EVENT_TYPES) { pageInfo { hasNextPage } nodes { $EVENT_FIELDS } }
  closedByPullRequestsReferences(first: 25, includeClosedPrs: true) { nodes { $PR_FIELDS } }"
# gh --paginate follows the first pageInfo in the answer, so each paged
# connection's pageInfo comes before its nodes, and the nested ones carry no endCursor.
readonly Q_OPEN="query GroomOpen(\$owner: String!, \$name: String!, \$endCursor: String) {
  repository(owner: \$owner, name: \$name) {
    issues(states: OPEN, first: 25, after: \$endCursor, orderBy: {field: CREATED_AT, direction: ASC}) {
      pageInfo { hasNextPage endCursor } nodes { $ISSUE_FIELDS } } } }"
readonly Q_ISSUE="query GroomIssue(\$owner: String!, \$name: String!, \$number: Int!) {
  repository(owner: \$owner, name: \$name) { issue(number: \$number) { $ISSUE_FIELDS } } }"
readonly Q_COMMENTS="query GroomComments(\$owner: String!, \$name: String!, \$number: Int!, \$endCursor: String) {
  repository(owner: \$owner, name: \$name) { issue(number: \$number) {
    comments(first: 100, after: \$endCursor) { pageInfo { hasNextPage endCursor } nodes { $COMMENT_FIELDS } } } } }"
readonly Q_TIMELINE="query GroomTimeline(\$owner: String!, \$name: String!, \$number: Int!, \$endCursor: String) {
  repository(owner: \$owner, name: \$name) { issue(number: \$number) {
    timelineItems(first: 100, after: \$endCursor, itemTypes: $EVENT_TYPES) {
      pageInfo { hasNextPage endCursor } nodes { $EVENT_FIELDS } } } } }"

local owner="${repo%%/*}" name="${repo#*/}"
# graphql <file> <query> [<number>] — the answer, paged when the query takes $endCursor
graphql() {
  local -a args=(api graphql)
  [[ "$2" == *'$endCursor'* ]] && args+=(--paginate)
  args+=(-f "query=$2" -F "owner=$owner" -F "name=$name")
  [[ -z "${3:-}" ]] || args+=(-F "number=$3")
  gh "${args[@]}" > "$1" 2>"$work/gh.err" || {
    local why; why="$(head -n 1 "$work/gh.err")"
    fail "gh failed reading ${3:+#$3 of }$repo${why:+: $why}"
  }
}

# The story a test-case issue names in its spin-out marker, or null.
readonly STORY_DEF='
def marker_story:
  if any(.labels.nodes[]?; .name == "test-case") then
    . as $i | (.body // "") | gsub("\r"; "")
    | (capture("^(?:<!--[^\n]*-->\n)*<!-- test-case: story=(?<n>[1-9][0-9]{0,8}) id=[^ \n]+ -->(?:\n|$)")
        | .n | tonumber | select(. != $i.number)) // null
  else null end;
'

# 1. The issue nodes, one compact node per line.
local nodes="$work/nodes.jsonl"
: > "$nodes"
if (( ${#wanted} == 0 )); then
  graphql "$work/open.json" "$Q_OPEN"
  jq -cs '.[] | .data.repository.issues.nodes | if type == "array" then .[] else error("no issue list") end' \
    "$work/open.json" > "$nodes" 2>/dev/null || fail "gh gave an unreadable issue list for $repo"
else
  local n state
  for n in "${wanted[@]}"; do
    graphql "$work/one.json" "$Q_ISSUE" "$n"
    state="$(jq -r '.data.repository.issue | if type == "object" then .state else error("no issue") end' \
      "$work/one.json" 2>/dev/null)" || fail "gh gave an unreadable answer for #$n of $repo"
    if [[ "$state" != OPEN ]]; then
      print -r -- "$me: #$n is not open; skipped" >&2
      continue
    fi
    jq -c '.data.repository.issue' "$work/one.json" >> "$nodes"
  done
fi

jq -e -s 'all(.[]; type == "object" and (.number | type) == "number")' "$nodes" >/dev/null 2>&1 \
  || fail "gh gave an unreadable issue node for $repo"

# 2. The comments and timelines past their first page, as {"<n>": {comments, timeline}}.
local extra="$work/extra.json" overflow="$work/overflow.tsv"
print -r -- '{}' > "$extra"
jq -r '(select(.comments.pageInfo.hasNextPage == true) | "\(.number)\tcomments"),
  (select(.timelineItems.pageInfo.hasNextPage == true) | "\(.number)\ttimeline")' "$nodes" > "$overflow"
local num kind conn
while IFS=$'\t' read -r num kind; do
  if [[ "$kind" == comments ]]; then graphql "$work/more.json" "$Q_COMMENTS" "$num"; conn=comments
  else graphql "$work/more.json" "$Q_TIMELINE" "$num"; conn=timelineItems; fi
  jq -s --arg n "$num" --arg k "$kind" --arg c "$conn" --slurpfile e "$extra" \
    '$e[0] * {($n): {($k): [.[] | .data.repository.issue[$c].nodes
      | if type == "array" then .[] else error("no list") end]}}' "$work/more.json" > "$extra.new" 2>/dev/null \
    || fail "gh gave an unreadable $kind list for #$num of $repo"
  mv -- "$extra.new" "$extra"
done < "$overflow"

# 3. The stories the test cases without a native parent name, as {"<n>": "<state>"}.
# An issue already read gives its own state; the others, closed ones among them,
# are looked up 50 to a call. gh exits 1 when GitHub knows no issue by one of the
# numbers, so an answer whose every error is such a NOT_FOUND still counts.
local stories="$work/stories.json" lookup="$work/lookup.txt"
jq -s 'map({("\(.number)"): (.state | ascii_downcase)}) | add // {}' "$nodes" > "$stories" \
  || fail "gh gave an unreadable issue node for $repo"
jq -r --slurpfile s "$stories" "$STORY_DEF"'select(.parent == null) | marker_story
  | select(. != null and ($s[0]["\(.)"] == null))' "$nodes" | sort -nu > "$lookup" \
  || fail "could not read the test cases of $repo"
local -a story_nums=("${(@f)$(<"$lookup")}") batch
story_nums=(${story_nums:#})
local fields why story
while (( ${#story_nums} > 0 )); do
  batch=("${(@)story_nums[1,50]}")
  shift ${#batch} story_nums
  fields=""
  for story in "${batch[@]}"; do fields+=" s$story: issue(number: $story) { number state }"; done
  : > "$work/gh.err"
  gh api graphql -f "query=query GroomStories(\$owner: String!, \$name: String!) {
  repository(owner: \$owner, name: \$name) {$fields } }" -F "owner=$owner" -F "name=$name" \
    > "$work/batch.json" 2>"$work/gh.err" \
    || jq -e '(.errors | type == "array" and length > 0 and all(.type == "NOT_FOUND"))
        and (.data.repository | type == "object")' "$work/batch.json" >/dev/null 2>&1 \
    || { why="$(head -n 1 "$work/gh.err")"; fail "gh failed reading the test cases' stories of $repo${why:+: $why}"; }
  jq --slurpfile s "$stories" '$s[0] + (.data.repository | with_entries(.key |= ltrimstr("s"))
      | with_entries(select(.value != null) | .value |= (.state | ascii_downcase)))' \
    "$work/batch.json" > "$stories.new" 2>/dev/null \
    || fail "gh gave an unreadable answer for the test cases' stories of $repo"
  mv -- "$stories.new" "$stories"
done

# 4. The fingerprints: one file per issue, hashed in one call, as {"<n>": "<sha256>"}.
local fpdir="$work/fp" fps="$work/fps.json"
mkdir -p -- "$fpdir"
local doc
while IFS=$'\t' read -r num doc; do
  print -rn -- "$doc" > "$fpdir/$num"
done < <(jq -r '"\(.number)\t\({body: .body, labels: ([.labels.nodes[].name] | sort), state: .state,
  title: .title} | tojson)"' "$nodes")
if [[ -s "$nodes" ]]; then
  (cd -- "$fpdir" && "${hasher[@]}" -- *) > "$work/fp.txt" || fail "the sha256 tool failed"
  jq -Rn '[inputs | capture("^(?<h>[0-9a-f]{64}) [ *](?<n>[0-9]+)$") | {(.n): .h}] | add // {}' \
    "$work/fp.txt" > "$fps" || fail "unreadable fingerprints"
else
  print -r -- '{}' > "$fps"
fi

# 5. The document.
readonly PROGRAM='
def lc: ascii_downcase;
def trusted:
  (.authorAssociation // "" | IN("OWNER", "MEMBER", "COLLABORATOR"))
  or ((.author.__typename // "") == "Bot"
      and ((.author.login // "") | lc | sub("\\[bot\\]$"; "")) == "claude-maintenance-" + ($repo | split("/")[0] | lc));
def body: (.body // "") | gsub("\r"; "");
def firstline: body | split("\n")[0] | sub("\\s+$"; "");
def fence: (body | capture("(?s)(?:^|\n)```json[ \t]*\n(?<j>.*?)\n```") | .j | fromjson?) // null;
def esc: gsub("\\."; "\\.");
def closes($n):
  ("(?i)\\b(?:close[sd]?|fix(?:e[sd])?|resolve[sd]?)\\b:?\\s+(?:"
   + (if (.repo | lc) == ($repo | lc) then "#|" else "" end)
   + ($repo | esc) + "#|https://github\\.com/" + ($repo | esc) + "/issues/)" + ($n | tostring) + "(?![0-9])") as $re
  | ((.title // "") + "\n" + (.body // "")) | test($re);
def pr: {number, title: (.title // ""), body: (.body // ""), merged: (.merged == true),
  merged_at: (.mergedAt // null), repo: (.repository.nameWithOwner // $repo)};

($fps[0]) as $fp | ($extra[0]) as $more | ($stories[0]) as $story_states
| [ $nodes[] | . as $i | ($i.number | tostring) as $k
  | ($more[$k].comments // $i.comments.nodes // []) as $comments
  | ($more[$k].timeline // $i.timelineItems.nodes // []) as $events
  | [$i.labels.nodes[]?.name] as $labels
  | ($i.subIssuesSummary.total // 0) as $sub_issues
  | ([$i.blockedBy.nodes[]? | select(type == "object" and (.number | type) == "number"
        and ((.repository.nameWithOwner // "") | lc) == ($repo | lc)) | .number] | unique) as $blocked_by
  | ($i | marker_story) as $story
  | (if $i.parent then {number: $i.parent.number, state: ($i.parent.state | lc)}
     elif $story != null and $story_states["\($story)"] != null then
       {number: $story, state: $story_states["\($story)"]}
     else null end) as $parent
  | ([ ($events[] | select(.__typename == "CrossReferencedEvent") | .source),
       ($events[] | select(.__typename == "ConnectedEvent") | .subject),
       ($i.closedByPullRequestsReferences.nodes[]?) ]
     | map(select(type == "object" and .number != null) | pr | select(.merged))
     | unique_by([(.repo | lc), .number])
     | map(. + {closing_keyword: closes($i.number)})) as $named
  | ([$events[] | select(.__typename == "ReopenedEvent") | .createdAt | select(. != null)] | max) as $reopened
  | ($named | map(. + {proves: (.closing_keyword
      and ($reopened == null or (.merged_at != null and .merged_at >= $reopened)))})) as $prs
  | ([$events[] | select(.__typename | IN("MarkedAsDuplicateEvent", "UnmarkedAsDuplicateEvent"))
      | select(.duplicate.number == $i.number)]
     | sort_by(.createdAt) | last) as $dup
  | ([$comments[] | select(trusted)]) as $mine
  | ([$mine[] | select(firstline == "<!-- groom/v1 -->")]) as $facts
  | ([$mine[] | select(firstline | startswith("<!-- readiness-stamp/v1 "))
      | {at: (firstline | capture("\\bat=(?<a>[0-9TZ:-]+)") | .a), verdict: fence}
      | select(.at != null and (.verdict | type) == "object")] | sort_by(.at) | last) as $stamp
  | ([$i.createdAt, $i.lastEditedAt,
      ($events[] | select(.__typename == "RenamedTitleEvent"
          or ((.__typename | IN("LabeledEvent", "UnlabeledEvent"))
              and (.label.name // "" | IN("needs-refinement", "blocked") | not)))
        | .createdAt)]
     | map(select(. != null)) | max) as $touched
  | (($now - ($i.updatedAt | fromdateiso8601)) / 86400 | floor) as $idle_for
  | (if ($labels | index("epic")) or $sub_issues > 0 then null
     elif ($labels | index("test-case")) and $parent != null then
       {verdict: "follows-parent", evidence: ["a test-case of #\($parent.number), which is \($parent.state)"]}
     elif any($prs[]; .proves) then
       {verdict: "close-done", evidence: [$prs[] | select(.proves)
         | "pull request \(if .repo == $repo then "" else .repo end)#\(.number), merged,"
           + " closes the issue with a closing keyword: \(.title)"]}
     elif $dup.__typename == "MarkedAsDuplicateEvent" and ($dup.canonical.number // $i.number) != $i.number then
       {verdict: "close-duplicate", evidence: ["marked as a duplicate of #\($dup.canonical.number)"]}
     elif ($labels | index("type:idea")) and $idle_for >= $idle then
       {verdict: "idea-idle", evidence: ["a type:idea untouched for \($idle_for) days, since \($i.updatedAt[0:10])"]}
     else null end) as $proven
  | { number: $i.number, title: $i.title, labels: $labels, created_at: $i.createdAt, updated_at: $i.updatedAt,
      fingerprint: $fp[$k], parent: $parent, sub_issues: $sub_issues, blocked_by: $blocked_by, proven: $proven,
      hints: (
        [ $prs[] | select(($proven.verdict // "") != "close-done" or (.proves | not))
          | {kind: "pull-request", number, repo, title, closing_keyword} ]
        + (if $stamp != null and $stamp.at >= $touched
           then [{kind: "readiness-stamp", verdict: $stamp.verdict.verdict, risk: ($stamp.verdict.risk // null),
                  at: $stamp.at}] else [] end)
        + [ $facts[] | {kind: "groom-facts", block: (fence
              | if type == "object" and ($facts | length) == 1 then . else null end)} ]) } ]
| sort_by(.number)
| {schema: "groom-evidence/v1", repo: $repo, taken_at: ($now | todate), issues: .}'

local built="$work/built.json"
jq -n --arg repo "$repo" --argjson idle "$idle" --argjson now "$EPOCHSECONDS" \
  --slurpfile nodes "$nodes" --slurpfile extra "$extra" --slurpfile fps "$fps" \
  --slurpfile stories "$stories" "$STORY_DEF$PROGRAM" > "$built" \
  || fail "could not build the evidence for $repo"

# 6. The facts blocks groom-facts.zsh refuses, as <number>:<hint index> lines: their block becomes null.
local refused="$work/refused.txt" at block rc
: > "$refused"
while IFS=$'\t' read -r num at block; do
  print -r -- "$block" > "$work/block.json"
  "${0:A:h}/groom-facts.zsh" validate --file "$work/block.json" >/dev/null 2>&1
  rc=$?
  if (( rc == 4 )); then print -r -- "$num:$at" >> "$refused"
  elif (( rc != 0 )); then fail "groom-facts.zsh could not validate the facts of #$num"
  fi
done < <(jq -r '.issues[] | .number as $n | .hints | to_entries[]
  | select(.value.kind == "groom-facts" and .value.block != null)
  | "\($n)\t\(.key)\t\(.value.block | tojson)"' "$built")

# 7. With --rests-on, only the issues whose readable facts rest on one of the ids.
partial="$(mktemp "${out:h}/.groom-evidence.XXXXXX")" || fail "cannot write beside $out"
jq --rawfile refused "$refused" --argjson rests "$(jq -nc '$ARGS.positional' --args "${rests[@]}")" \
  'reduce ($refused | split("\n")[] | select(. != "") | split(":") | map(tonumber))
    as [$n, $h] (.; (.issues[] | select(.number == $n) | .hints[$h].block) = null)
  | if $rests == [] then . else .issues |= map(select(any(.hints[]; .kind == "groom-facts"
      and (.block | type) == "object" and any(.block.rests_on[]?; IN($rests[]))))) end' "$built" > "$partial" \
  || fail "could not build the evidence for $repo"
mv -f -- "$partial" "$out" || fail "cannot write $out"
partial=""
exit 0
