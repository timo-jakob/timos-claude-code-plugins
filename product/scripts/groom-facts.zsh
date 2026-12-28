#!/usr/bin/env zsh
# Read, write and validate an issue's grooming facts (#3780, epic #3197).
#
#   groom-facts.zsh read     --repo <owner/name> --issue <N>
#   groom-facts.zsh read-all --repo <owner/name>
#   groom-facts.zsh write    --repo <owner/name> --issue <N> --file <block.json>
#   groom-facts.zsh validate --file <block.json>
#
# The contract is ARCHITECTURE.md, *Grooming facts contract (`groom/v1`)*. The
# facts live in one comment on the issue, the facts comment: its first line is
# `<!-- groom/v1 -->`, then one sentence saying the grooming skill owns it, then
# a collapsed <details> holding one fenced json object, the block. This script
# is the one reader and writer of that comment. It never edits the issue body
# and never adds or removes a label: both are in the readiness stamp's key.
#
# read prints the block, compact, on stdout. read-all (#3825) prints one
# compact line per open issue of the repository, in issue-number order:
# {"number": N, "facts": <block>} where read would print the block, and
# {"number": N, "reason": "no grooming facts"} or
# {"number": N, "reason": "facts unreadable: <why>"} where read would exit 1 or
# refuse the facts comment, <why> being read's stderr line without its
# `groom-facts.zsh: ` prefix. It applies read's trust rule, validation and
# two-comments refusal, and reads through paginated graphql queries: one page
# per 100 open issues, each with its first 100 comments, plus one follow-up
# query for each issue with more, never one call per issue. It prints nothing
# until every page is read. write validates the block, then
# creates the facts comment, or edits the one there is in place; it prints
# `groom-facts: created <id>`, `groom-facts: edited <id>` or, when the comment
# already holds exactly this body, `groom-facts: unchanged <id>`. validate
# checks a block file and writes nothing.
#
# A violation is one stderr line `groom: <rule>: <detail>`, with <rule> one of
# schema, missing-field, bad-value, bad-id-shape. Every violation is reported,
# not only the first.
#
# Exit codes:
#   read      0 the block · 1 no facts comment · 2 usage · 3 a gh failure, an
#             unreadable block (no single json object, or one that fails
#             validation) or two facts comments on the issue (both named)
#   read-all  0 the lines · 2 usage · 3 a gh failure or an issue list gh
#             cannot give as JSON (nothing printed)
#   write     0 written · 2 usage · 3 a gh failure, two facts comments or a
#             writer the trust rule does not cover · 4 an invalid block
#             (nothing written, no gh call made). A writer the trust rule does
#             not cover leaves no comment: the one it created is deleted,
#             unless that delete fails, when the script names the comment to
#             delete by hand.
#   validate  0 valid · 2 usage or an unreadable file · 4 invalid
#   any       0 for -h or --help (the usage on stdout) · 3 when jq is not on PATH

emulate -L zsh
set -uo pipefail

local me="${0:t}"
readonly MARKER='<!-- groom/v1 -->'
readonly OWNER_LINE='The backlog groomer (`/product:groom-backlog`) owns this comment and edits it in place.'

help() {
  print -r -- "usage: $me read --repo <owner/name> --issue <N>"
  print -r -- "       $me read-all --repo <owner/name>"
  print -r -- "       $me write --repo <owner/name> --issue <N> --file <block.json>"
  print -r -- "       $me validate --file <block.json>"
}
usage() { help >&2; exit 2; }

(( $# > 0 )) || usage
local cmd="$1"; shift
case "$cmd" in
  read|read-all|write|validate) ;;
  -h|--help) help; exit 0 ;;
  *) print -r -- "$me: unknown subcommand: $cmd" >&2; usage ;;
esac

local repo="" issue="" file=""
while (( $# > 0 )); do
  case "$1" in
    --repo|--issue|--file)
      (( $# >= 2 )) && [[ -n "$2" && "$2" != --* ]] || { print -r -- "$me: $1 needs a value" >&2; usage; }
      case "$1" in
        --repo) repo="$2" ;;
        --issue) issue="$2" ;;
        --file) file="$2" ;;
      esac
      shift 2 ;;
    *) print -r -- "$me: unknown argument: $1" >&2; usage ;;
  esac
done

if [[ "$cmd" == validate ]]; then
  [[ -z "$repo" && -z "$issue" ]] || { print -r -- "$me: validate takes only --file" >&2; usage; }
else
  [[ -n "$repo" ]] || { print -r -- "$me: --repo is required" >&2; usage; }
  [[ "$repo" =~ '^[A-Za-z0-9._-]+/[A-Za-z0-9._-]+$' ]] \
    || { print -r -- "$me: --repo must be owner/name: $repo" >&2; usage; }
  if [[ "$cmd" == read-all ]]; then
    [[ -z "$issue" ]] || { print -r -- "$me: read-all takes no --issue" >&2; usage; }
  else
    [[ -n "$issue" ]] || { print -r -- "$me: --issue is required" >&2; usage; }
    [[ "$issue" =~ '^[1-9][0-9]*$' ]] || { print -r -- "$me: --issue must be a positive number: $issue" >&2; usage; }
  fi
fi
if [[ "$cmd" == read || "$cmd" == read-all ]]; then
  [[ -z "$file" ]] || { print -r -- "$me: $cmd takes no --file" >&2; usage; }
else
  [[ -n "$file" ]] || { print -r -- "$me: --file is required" >&2; usage; }
  [[ -f "$file" && -r "$file" ]] || { print -r -- "$me: cannot read: $file" >&2; exit 2; }
fi

command -v jq >/dev/null 2>&1 || { print -r -- "$me: jq is not on PATH" >&2; exit 3; }

# The validation program. It reads the block file slurped (-s), so "not one
# JSON object" is a schema violation, and prints one violation per line.
readonly RULES='
def v($rule; $detail): "groom: \($rule): \($detail)";
def show: tojson;
def opt($k; f): if has($k) then .[$k] | f else [] end;
def fields($p; $want):
  [($want - keys)[] | v("missing-field"; "\($p).\(.)")]
  + [(keys - $want)[] | v("bad-value"; "\($p).\(.) is not a groom/v1 field")];
def obj($p; $want; f):
  if type == "object" then fields($p; $want) + f else [v("bad-value"; "\($p) must be an object")] end;
def items($p): to_entries[] | {p: "\($p)[\(.key)]", x: .value};
def text($p): if type == "string" and test("\\S") then [] else [v("bad-value"; "\($p) must be a non-empty string")] end;
def texts($p):
  if type == "array" then [items($p) | .p as $q | .x | text($q)] | add // []
  else [v("bad-value"; "\($p) must be an array of strings")] end;
def enum($p; $vals):
  if IN(.; $vals[]) then []
  else [v("bad-value"; "\($p) is \(show), not one of \($vals | map(tojson) | join(", "))")] end;
def shape($p; $re; $what):
  if type == "string" and test($re) then []
  elif type == "string" then [v("bad-id-shape"; "\($p) is \(show), not \($what)")]
  else [v("bad-value"; "\($p) must be a string")] end;
def shapes($p; $re; $what):
  if type == "array" then [items($p) | .p as $q | .x | shape($q; $re; $what)] | add // []
  else [v("bad-value"; "\($p) must be an array")] end;

if length != 1 or (.[0] | type) != "object" then [v("schema"; "the block is not one JSON object")]
else .[0] as $b | $b
  | (if .schema == "groom/v1" then [] else [v("schema"; "schema is \(.schema | show), not \"groom/v1\"")] end)
  + fields(""; ["schema", "verdict", "type", "evidence", "rests_on", "missing", "estimate", "judged"])
  + opt("verdict"; enum(".verdict"; ["keep", "refine"]))
  + opt("type"; enum(".type"; ["feature", "enabler", "bug", "idea", null]))
  + opt("evidence"; texts(".evidence"))
  + opt("missing"; texts(".missing")
      + if type != "array" then []
        elif $b.verdict == "refine" and length == 0 then [v("bad-value"; ".missing must name what a refine lacks")]
        elif $b.verdict == "keep" and length > 0
        then [v("bad-value"; ".missing must be empty when the verdict is keep")]
        else [] end)
  + opt("rests_on"; shapes(".rests_on"; "^S-[1-9][0-9]*$"; "a charter scope id S-<n>")
      + if type == "array" and length > 0 and $b.type != "feature"
        then [v("bad-value"; ".rests_on must be empty unless the type is feature")] else [] end)
  + opt("estimate"; obj(".estimate"; ["grade", "size", "touches", "decisions"];
      opt("grade"; enum(".estimate.grade"; ["rough", "firm"]))
      + opt("size"; enum(".estimate.size"; ["S", "M", "L", "XL"]))
      + opt("decisions"; texts(".estimate.decisions"))
      + opt("touches"; obj(".estimate.touches"; ["repo", "plugins"];
          opt("repo"; shape(".estimate.touches.repo"; "^[A-Za-z0-9._-]+/[A-Za-z0-9._-]+$"; "owner/name"))
          + opt("plugins"; shapes(".estimate.touches.plugins"; "^[a-z0-9][a-z0-9-]*$"; "a plugin name"))))))
  + opt("judged"; obj(".judged"; ["at", "charter_version", "by"];
      opt("at"; shape(".judged.at"; "^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$";
        "a UTC time YYYY-MM-DDTHH:MM:SSZ"))
      + opt("charter_version"; shape(".judged.charter_version"; "^[0-9a-f]{64}$"; "a charter prose digest (64 hex)"))
      + opt("by"; text(".judged.by"))))
end | .[]'

# violations <json text> — one `groom: <rule>: <detail>` line per violation on
# stdout; nothing when the block is valid.
violations() {
  print -r -- "$1" | jq -rs "$RULES" 2>/dev/null || print -r -- "groom: schema: the block is not readable JSON"
}

if [[ "$cmd" != read && "$cmd" != read-all ]]; then
  local text out
  text="$(< "$file")"
  out="$(violations "$text")"
  if [[ -n "$out" ]]; then
    print -r -- "$out" >&2
    exit 4
  fi
  [[ "$cmd" == validate ]] && exit 0
fi

# facts_comments — the issue's facts comments, one compact {id, body} per line.
# A marker-first comment counts only from a trusted author, by readiness-stamp.zsh's
# rule: association OWNER, MEMBER or COLLABORATOR, or the maintenance App bot.
readonly TRUSTED='
def trusted($owner):
  (.author_association // "" | IN("OWNER", "MEMBER", "COLLABORATOR"))
  or ((.user.type // "") == "Bot"
      and ((.user.login // "") | ascii_downcase | sub("\\[bot\\]$"; ""))
          == "claude-maintenance-" + ($owner | ascii_downcase));'
# block_of <comment json line> — the lines of the comment's first json fence
block_of() {
  print -r -- "$1" | jq -r '.body' | tr -d '\r' | awk '
    { line = $0; sub(/[[:space:]]+$/, "", line) }
    !inside && line == "```json" { inside = 1; n++; next }
    inside && line == "```" { inside = 0; next }
    inside && n == 1 { print }'
}

# The facts comments among a list of comments, the select read and read-all
# share: a marker-first body from a trusted author.
readonly FACTS_SELECT='
  select(type == "object" and (.body | type) == "string")
  | select(.body | gsub("\r"; "") | split("\n")[0] | sub("\\s+$"; "") == $m)
  | select(trusted($owner))'

local listing
facts_comments() {
  local raw
  raw="$(gh api --paginate "repos/$repo/issues/$issue/comments?per_page=100" 2>/dev/null)" \
    || { print -r -- "$me: gh failed reading the comments of $repo#$issue" >&2; exit 3; }
  listing="$(print -r -- "$raw" | jq -cs --arg m "$MARKER" --arg owner "${repo%%/*}" "$TRUSTED"'
    [.[] | if type == "array" then .[] else error("not a comment list") end]
    | .[] | '"$FACTS_SELECT"'
    | {id, body}' 2>/dev/null)" \
    || { print -r -- "$me: gh gave an unreadable comment list for $repo#$issue" >&2; exit 3; }
}

# read-all (#3825): every open issue's facts through paginated graphql reads,
# one page per 100 open issues, each with its first 100 comments, which AS_REST
# gives the shape read's REST list has: {id, body, author_association,
# user: {type, login}}. GraphQL names the App bot's login without `[bot]`, which
# the trust rule strips anyway.
readonly COMMENT_FIELDS='nodes { databaseId body authorAssociation author { __typename login } }'
readonly ALL_QUERY='query($owner: String!, $name: String!, $endCursor: String) {
  repository(owner: $owner, name: $name) {
    issues(states: OPEN, first: 100, after: $endCursor) {
      pageInfo { hasNextPage endCursor }
      nodes { number comments(first: 100) { pageInfo { hasNextPage endCursor } '"$COMMENT_FIELDS"' } }
    }
  }
}'
readonly MORE_QUERY='query($owner: String!, $name: String!, $number: Int!, $endCursor: String) {
  repository(owner: $owner, name: $name) {
    issue(number: $number) {
      comments(first: 100, after: $endCursor) { pageInfo { hasNextPage endCursor } '"$COMMENT_FIELDS"' }
    }
  }
}'
readonly AS_REST='
def rest: {id: .databaseId, body, author_association: .authorAssociation,
  user: (if (.author | type) == "object"
         then {type: (if .author.__typename == "Bot" then "Bot" else "User" end), login: .author.login}
         else null end)};'

if [[ "$cmd" == read-all ]]; then
  local raw issues
  raw="$(gh api graphql --paginate -f query="$ALL_QUERY" -F owner="${repo%%/*}" -F name="${repo#*/}" 2>/dev/null)" \
    || { print -r -- "$me: gh failed listing the open issues of $repo" >&2; exit 3; }
  issues="$(print -r -- "$raw" | jq -cs "$AS_REST"'
    if length == 0 or any(.[]; (.data.repository.issues.nodes | type) != "array") then error("no issues") else . end
    | [.[].data.repository.issues.nodes[]
       | {number, comments: [.comments.nodes[] | rest],
          more: (if .comments.pageInfo.hasNextPage then .comments.pageInfo.endCursor else null end)}]
    | sort_by(.number) | .[]' 2>/dev/null)" \
    || { print -r -- "$me: gh gave an unreadable issue list for $repo" >&2; exit 3; }
  local -a all
  all=("${(@f)issues}")
  [[ -n "$issues" ]] || all=()

  # An issue with more than 100 comments: the rest of them, from its own cursor.
  local i n cursor more
  for (( i = 1; i <= ${#all}; i++ )); do
    [[ "${all[i]}" == *'"more":null}' ]] && continue
    cursor="$(print -r -- "${all[i]}" | jq -r '.more // empty')"
    [[ -n "$cursor" ]] || continue
    n="$(print -r -- "${all[i]}" | jq -r '.number')"
    more="$(gh api graphql --paginate -f query="$MORE_QUERY" -F owner="${repo%%/*}" -F name="${repo#*/}" \
      -F number="$n" -f endCursor="$cursor" 2>/dev/null)" \
      || { print -r -- "$me: gh failed reading the comments of $repo#$n" >&2; exit 3; }
    all[i]="$({ print -r -- "${all[i]}"; print -r -- "$more" } | jq -cs "$AS_REST"'
      .[0] as $issue | .[1:]
      | if length == 0 or any(.[]; (.data.repository.issue.comments.nodes | type) != "array")
        then error("no comments") else . end
      | . as $pages | $issue | .comments += [$pages[].data.repository.issue.comments.nodes[] | rest]' 2>/dev/null)" \
      || { print -r -- "$me: gh gave an unreadable comment list for $repo#$n" >&2; exit 3; }
  done

  # Each issue's line, by read's rules: no facts comment, two of them, or the
  # one whose block is judged below exactly as read judges it.
  local judged
  judged="$(print -rl -- "${all[@]}" | jq -r --arg m "$MARKER" --arg owner "${repo%%/*}" --arg repo "$repo" \
    "$TRUSTED"'
    [.comments[] | '"$FACTS_SELECT"' | {id, body}] as $f
    | if ($f | length) == 0 then "R\t" + ({number, reason: "no grooming facts"} | tojson)
      elif ($f | length) > 1
      then "R\t" + ({number, reason: "facts unreadable: \($repo)#\(.number) has \($f | length) facts comments: \($f | map(.id | tostring) | join(", "))"} | tojson)
      else "J\t\(.number)\t\($f[0].id)\t\($f[0] | tojson)" end' 2>/dev/null)" \
    || { print -r -- "$me: gh gave an unreadable issue list for $repo" >&2; exit 3; }
  (( ${#all} > 0 )) || judged=""

  local -a lines parts
  local line block
  for line in "${(@f)judged}"; do
    [[ -n "$line" ]] || continue
    parts=("${(@ps:\t:)line}")
    if [[ "${parts[1]}" == R ]]; then
      lines+=("${parts[2]}")
      continue
    fi
    block="$(block_of "${parts[4]}")"
    if [[ -n "$(violations "$block")" ]]; then
      lines+=("$(jq -nc --argjson n "${parts[2]}" \
        --arg e "the facts comment ${parts[3]} on $repo#${parts[2]} holds an unreadable block:" \
        '{number: $n, reason: "facts unreadable: \($e)"}')")
    else
      lines+=("$(print -r -- "$block" | jq -c --argjson n "${parts[2]}" '{number: $n, facts: .}')")
    fi
  done
  (( ${#lines} == 0 )) || print -rl -- "${lines[@]}"
  exit 0
fi

facts_comments
local -a found
found=("${(@f)listing}")
[[ -n "$listing" ]] || found=()
if (( ${#found} > 1 )); then
  local ids
  ids="$(print -r -- "$listing" | jq -rs 'map(.id | tostring) | join(", ")')"
  print -r -- "$me: $repo#$issue has ${#found} facts comments: $ids" >&2
  exit 3
fi

if [[ "$cmd" == read ]]; then
  (( ${#found} == 1 )) || { print -r -- "$me: $repo#$issue has no facts comment" >&2; exit 1; }
  local id block
  id="$(print -r -- "${found[1]}" | jq -r '.id')"
  block="$(block_of "${found[1]}")"
  local bad
  bad="$(violations "$block")"
  if [[ -n "$bad" ]]; then
    print -r -- "$me: the facts comment $id on $repo#$issue holds an unreadable block:" >&2
    print -r -- "$bad" >&2
    exit 3
  fi
  print -r -- "$block" | jq -c .
  exit 0
fi

# write: the comment body, the validated block pretty-printed inside its fence.
local pretty body
pretty="$(print -r -- "$text" | jq --indent 2 .)"
body="$MARKER
$OWNER_LINE

<details>
<summary>Grooming facts (groom/v1)</summary>

\`\`\`json
$pretty
\`\`\`

</details>"

local payload rc=0 id
payload="$(jq -n --arg b "$body" '{body: $b}')"
if (( ${#found} == 1 )); then
  id="$(print -r -- "${found[1]}" | jq -r '.id')"
  if [[ "$(print -r -- "${found[1]}" | jq -r '.body')" == "$body" ]]; then
    print -r -- "groom-facts: unchanged $id"
    exit 0
  fi
  print -r -- "$payload" | gh api -X PATCH "repos/$repo/issues/comments/$id" --input - >/dev/null 2>&1 || rc=$?
  (( rc == 0 )) || { print -r -- "$me: gh failed editing the facts comment $id on $repo#$issue" >&2; exit 3; }
  print -r -- "groom-facts: edited $id"
else
  local made
  made="$(print -r -- "$payload" | gh api -X POST "repos/$repo/issues/$issue/comments" --input - 2>/dev/null)" || rc=$?
  (( rc == 0 )) || { print -r -- "$me: gh failed creating the facts comment on $repo#$issue" >&2; exit 3; }
  id="$(print -r -- "$made" | jq -r '.id // empty' 2>/dev/null)"
  # Whether the author is trusted is known only once GitHub has made the comment
  # (its author_association is GitHub's), so a refused write deletes the comment
  # it just created: a retry then adds no stray comment, unless that delete
  # fails, when the stderr line names the comment to delete by hand (#3807).
  print -r -- "$made" | jq -e --arg owner "${repo%%/*}" "$TRUSTED"'trusted($owner)' >/dev/null 2>&1 || {
    local author
    author="$(print -r -- "$made" | jq -r '.user.login // empty' 2>/dev/null)"
    print -r -- "$me: the comment ${id:-?} created on $repo#$issue is not a facts comment:" \
      "its author ${author:-?} is not trusted" >&2
    if [[ -n "$id" ]] && gh api -X DELETE "repos/$repo/issues/comments/$id" >/dev/null 2>&1; then
      print -r -- "$me: deleted the comment $id" >&2
    else
      print -r -- "$me: could not delete the comment ${id:-?}: delete it by hand" >&2
    fi
    exit 3
  }
  print -r -- "groom-facts: created ${id:-?}"
fi
exit 0
