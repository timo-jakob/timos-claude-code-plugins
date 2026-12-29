#!/usr/bin/env zsh
# The grooming plan: one order of work and its lanes (#3788, epic #3197).
#
#   groom-plan.zsh --repo <owner/name> [--inputs <inputs.json>] --out <plan.json>
#
# The contract is ARCHITECTURE.md, *Grooming plan (`groom-plan/v1`)*. It reads
# every open issue of the repository: its groom/v1 facts, through the sibling
# groom-facts.zsh `read-all`, its native blockedBy edges and its `priority:`
# labels. It writes one groom-plan/v1 document to --out and prints one summary
# line on stdout. It writes nothing to GitHub.
#
# The order: declared dependencies first, then priority (`priority: high`,
# then no priority, then `priority: low`), then filing order, the issue number.
# A blocked issue never precedes its blocker. --inputs carries further ordering
# inputs as data, `{ "marks": [], "dates": [] }`; #3200 defines their entries,
# so until then only empty arrays are accepted, and they change nothing.
#
# The lanes: an issue's lane is its facts' `estimate.touches.repo`. When that
# is the plan's repository and the repository is a plugin repository (it has
# `.claude-plugin/marketplace.json`), each plugin `touches.plugins` names is a
# lane instead, so an issue that names two plugins occupies both. Walking the
# order, an issue runs now when no open issue of the same repository blocks it
# and none of its lanes is taken yet; otherwise it queues in each of its lanes.
#
# Exit codes:
#   0 the plan is written · 2 usage, an --inputs file that cannot be read or
#   breaks its shape, or an --out it cannot write or whose directory does not
#   exist · 3 a gh failure, jq or groom-facts.zsh missing, a groom-facts.zsh
#   read-all that fails for a reason other than gh, a groom-facts.zsh read
#   that exits with a code other than 0, 1 or 3, a groom-facts.zsh read that
#   exits 0 with output that is not JSON, read-all output it cannot read, or
#   a failed plan build · 4 a dependency cycle among the open
#   issues, named on stderr ·
#   no plan is written on 2, 3 or 4
#   0 for -h or --help (the usage on stdout)

emulate -L zsh
set -uo pipefail

local me="${0:t}"
local here="${0:A:h}"

help() { print -r -- "usage: $me --repo <owner/name> [--inputs <inputs.json>] --out <plan.json>"; }
usage() { help >&2; exit 2; }

local repo="" inputs="" out=""
while (( $# > 0 )); do
  case "$1" in
    -h|--help) help; exit 0 ;;
    --repo|--inputs|--out)
      (( $# >= 2 )) && [[ -n "$2" && "$2" != --* ]] || { print -r -- "$me: $1 needs a value" >&2; usage; }
      case "$1" in
        --repo) repo="$2" ;;
        --inputs) inputs="$2" ;;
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
[[ -d "${out:h}" ]] || { print -r -- "$me: --out names a file in a directory that does not exist: $out" >&2; exit 2; }

command -v jq >/dev/null 2>&1 || { print -r -- "$me: jq is not on PATH" >&2; exit 3; }
[[ -x "$here/groom-facts.zsh" ]] || { print -r -- "$me: groom-facts.zsh is missing beside $me" >&2; exit 3; }

local inputs_json='{"marks":[],"dates":[]}'
if [[ -n "$inputs" ]]; then
  [[ -f "$inputs" && -r "$inputs" ]] || { print -r -- "$me: cannot read --inputs: $inputs" >&2; exit 2; }
  jq -se 'length == 1 and (.[0] | type == "object" and (keys == ["dates", "marks"])
    and (.marks | type == "array") and (.dates | type == "array"))' "$inputs" >/dev/null 2>&1 \
    || { print -r -- "$me: --inputs must be one object { \"marks\": [], \"dates\": [] }: $inputs" >&2; exit 2; }
  jq -e '(.marks | length) == 0 and (.dates | length) == 0' "$inputs" >/dev/null \
    || { print -r -- "$me: --inputs marks and dates are defined by #3200; only empty arrays are accepted: $inputs" >&2
         exit 2; }
  inputs_json="$(jq -c . "$inputs")"
fi

# The open issues, their labels and blockedBy edges, and whether the repository
# carries a marketplace manifest, one page of 100 issues per graphql response.
readonly QUERY='query($owner: String!, $name: String!, $endCursor: String) {
  repository(owner: $owner, name: $name) {
    marketplace: object(expression: "HEAD:.claude-plugin/marketplace.json") { __typename }
    issues(states: OPEN, first: 100, after: $endCursor) {
      pageInfo { hasNextPage endCursor }
      nodes {
        number
        labels(first: 100) { nodes { name } }
        blockedBy(first: 100) { nodes { number state repository { nameWithOwner } } }
      }
    }
  }
}'
local raw issues
raw="$(gh api graphql --paginate -f query="$QUERY" -F owner="${repo%%/*}" -F name="${repo#*/}" 2>/dev/null)" \
  || { print -r -- "$me: gh failed listing the open issues of $repo" >&2; exit 3; }
issues="$(print -r -- "$raw" | jq -cs --arg repo "$repo" '
  if length == 0 or any(.[]; (.data.repository | type) != "object") then error("no repository") else . end
  | {plugin_repo: (.[0].data.repository.marketplace != null),
     issues: [.[].data.repository.issues.nodes[]
       | {number,
          priority: ([.labels.nodes[].name] as $l
            | if any($l[]; . == "priority: high") then 0 elif any($l[]; . == "priority: low") then 2 else 1 end),
          blocked_by: [.blockedBy.nodes[]
            | select(.state == "OPEN" and .repository.nameWithOwner == $repo) | .number]}]}' 2>/dev/null)" \
  || { print -r -- "$me: gh gave an unreadable issue list for $repo" >&2; exit 3; }

# Each issue's facts, or the reason it has none the plan can place, read in
# one pass through the sibling groom-facts.zsh `read-all` (#3825), whose gh calls
# are bounded by the pages of open issues and their comments.
local facts="" n block err rc line
local errfile="$(mktemp)"
trap 'rm -f "$errfile"' EXIT
rc=0
facts="$("$here/groom-facts.zsh" read-all --repo "$repo" 2>"$errfile")" || rc=$?
if (( rc != 0 )); then
  err="$(sed -n 1p "$errfile")"
  if (( rc == 3 )) && [[ "$err" == *": gh "* ]]; then
    print -r -- "$me: gh failed reading the facts of $repo" >&2; exit 3
  fi
  print -r -- "$me: groom-facts.zsh read-all failed for $repo (exit $rc): $err" >&2; exit 3
fi
[[ -z "$facts" ]] || facts+=$'\n'

# An issue opened between the two listings has no read-all line: it is read on
# its own, so every open issue the plan lists has its facts or its reason.
local missing
missing="$(jq -rn --argjson g "$issues" --slurpfile f <(print -rn -- "$facts") \
  '($f | map(.number)) as $seen | $g.issues[].number | select(IN($seen[]) | not)')" \
  || { print -r -- "$me: groom-facts.zsh read-all gave unreadable lines for $repo" >&2; exit 3; }
for n in ${(f)missing}; do
  rc=0
  block="$("$here/groom-facts.zsh" read --repo "$repo" --issue "$n" 2>"$errfile")" || rc=$?
  err="$(sed -n 1p "$errfile")"
  case $rc in
    0) line="$(jq -nc --argjson n "$n" --argjson f "$block" '{number: $n, facts: $f}' 2>/dev/null)" \
         || { print -r -- "$me: groom-facts.zsh read gave unreadable facts for $repo#$n" >&2; exit 3; }
       facts+="$line"$'\n' ;;
    1) facts+="$(jq -nc --argjson n "$n" '{number: $n, reason: "no grooming facts"}')"$'\n' ;;
    3) if [[ "$err" == *": gh "* ]]; then
         print -r -- "$me: gh failed reading the facts of $repo#$n" >&2; exit 3
       fi
       facts+="$(jq -nc --argjson n "$n" --arg e "${err#*: }" '{number: $n, reason: "facts unreadable: \($e)"}')"$'\n' ;;
    *) print -r -- "$me: groom-facts.zsh read failed for $repo#$n (exit $rc): $err" >&2; exit 3 ;;
  esac
done

local plan
plan="$(jq -n --argjson g "$issues" --argjson inputs "$inputs_json" --arg repo "$repo" \
  --arg taken_at "$(date -u +%Y-%m-%dT%H:%M:%SZ)" --slurpfile facts <(print -rn -- "$facts") '
  ($g.issues | map(.number)) as $open
  | ($facts | map(select(.number | IN($open[])))) as $facts
  | ($facts | map({key: (.number | tostring), value: .}) | from_entries) as $f
  | [$g.issues[] | .blocked_by |= (map(select(IN($open[]))) | unique)] as $nodes
  # Declared dependencies first, then priority, then filing order. #3200 adds
  # its marks and dates to this key; with $inputs empty they weigh nothing.
  | def key: [.priority, .number];
  {order: [], rest: $nodes, cycle: null}
  | until((.rest | length) == 0 or .cycle != null;
      (.order | map(.number)) as $done
      | ([.rest[] | select((.blocked_by - $done) | length == 0)]) as $ready
      | if ($ready | length) == 0 then .cycle = .rest
        else ($ready | min_by(key)) as $next
          | .order += [$next] | .rest |= map(select(.number != $next.number))
        end)
  | if .cycle != null then
      (.cycle | map({key: (.number | tostring), value: .blocked_by}) | from_entries) as $edges
      | {path: [.cycle | min_by(.number) | .number]}
      | until((.path[-1] as $l | .path[:-1] | index($l)) != null;
          .path += [$edges[.path[-1] | tostring] | map(select(($edges[tostring]) != null)) | min])
      | .path[-1] as $l | {cycle: .path[(.path | index($l)):]}
    else
      .order as $order
      | [$order[] | . as $i | $f[.number | tostring] | select(.facts != null)
         | .facts.estimate as $e
         | {number: $i.number, blocked: ($i.blocked_by | length > 0), decisions: $e.decisions,
            lanes: (if $g.plugin_repo and $e.touches.repo == $repo and ($e.touches.plugins | length) > 0
                    then $e.touches.plugins | unique else [$e.touches.repo] end)}] as $placed
      | reduce $placed[] as $p ({};
          . as $s
          | if ($p.blocked | not) and ($p.lanes | all(. as $l | $s[$l].now == null))
            then reduce $p.lanes[] as $l (.; .[$l] = {now: $p.number, queue: (.[$l].queue // [])})
            else reduce $p.lanes[] as $l (.; .[$l] = {now: (.[$l].now // null), queue: ((.[$l].queue // []) + [$p.number])})
            end)
      | {schema: "groom-plan/v1", repo: $repo, taken_at: $taken_at,
         lanes: (to_entries | sort_by(.key) | map({lane: .key, now: .value.now, queue: .value.queue})),
         waiting_on_person: [$placed[] | select(.decisions | length > 0) | {number, decisions}],
         unplaced: [$facts[] | select(.facts == null) | {number, reason}] | sort_by(.number)}
    end' 2>&1)" || { print -r -- "$me: building the plan failed: $plan" >&2; exit 3; }

if print -r -- "$plan" | jq -e 'has("cycle")' >/dev/null; then
  print -r -- "$me: dependency cycle: $(print -r -- "$plan" | jq -r '.cycle | map("#\(.)") | join(" is blocked by ")')" >&2
  exit 4
fi

local tmp="$out.tmp.$$"
print -r -- "$plan" | jq . > "$tmp" && mv -f "$tmp" "$out" \
  || { rm -f "$tmp"; print -r -- "$me: cannot write --out: $out" >&2; exit 2; }
print -r -- "$plan" | jq -r '"groom-plan: \(.lanes | length) lanes, \([.lanes[] | .now, .queue[]] | map(select(. != null)) | unique | length) placed, \(.unplaced | length) unplaced"'
