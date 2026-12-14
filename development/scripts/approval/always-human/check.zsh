#!/usr/bin/env zsh
# check.zsh — does this PR touch a change that always needs a human (#3668)?
# The rule is ARCHITECTURE.md's, *Changes that always need a human*. The shared
# entries are list.json, beside this script; a repo type adds its own through
# --additions. The answer is this script's, never an Approver's judgement.
#
# Usage: check.zsh --pr <file> --story-risk <low|normal|elevated|none>
#                  [--additions <plugin>/always-human/additions.json]
#        (run anywhere inside the repo, with the PR's base and head fetched)
#   --pr          what GitHub reports about the PR, unchanged:
#                 gh pr view <n> --json author,body,baseRefOid,headRefOid
#   --story-risk  the readiness risk of the PR's story; `none` is a PR with no story
#   --additions   the repo type's entries, from its installed plugin
#
# The changed files are git's own, from the merge base to the head, so what the
# check judges is the PR's diff and never a caller's list of paths.
#
# Stdout: one JSON document
#   { "schema": "always-human-check/v1",
#     "result": "clear" | "hit" | "cannot-judge",
#     "head": "<the judged headRefOid, or null>",
#     "hits": [ { "entry": "<id>", "source": "shared" | "additions" | "matcher",
#                 "path": "<changed path, or null>" } ],
#     "reasons": [ "<why it cannot judge>" ] }
# cannot-judge wins over hit, and still lists the hits found.
#
# additions.json:
#   { "schema": "always-human-additions/v1", "matcher": true | false,
#     "entries": [ { "id": "<a-z, 0-9, ->", and at least one of
#       "paths":      ["<regex>", …]            a changed path, or a rename's old path
#       "content":    [{"path": "<regex>", "pattern": "<regex>"}, …]
#                                               a changed file's base or head content
#       "story_risk": ["low|normal|elevated", …] } ] }
# Path regexes ignore case. A content pattern is tested against each line.
#
# With "matcher": true the script runs matcher.zsh, beside additions.json. Stdin:
#   { "schema": "always-human-matcher-input/v1", "story_risk": "low|normal|elevated|none",
#     "update_bot": true | false,        the PR's author is Dependabot or Renovate
#     "changes": [ { "status": "A|M|D|R|T", "path": "…", "old_path": "…" | null,
#                    "base": <side>, "head": <side> } ] }
#   <side> is null when the file is not there, else { "mode": "<git mode>",
#   "file": "<absolute path of a copy of the content, null for a submodule>" }.
# It answers on stdout with exit 0 and one of
#   {"answer": "hits", "hits": [{"entry": "<id>", "path": "…" | null}, …]}
#   {"answer": "clear"}
#   {"answer": "cannot-judge", "reason": "…"}
# Any other answer or exit is cannot-judge.
#
# Exit codes:
#   0 — clear
#   1 — cannot-judge (with no document on stdout when jq itself is missing or fails)
#   2 — usage error; no answer on stdout
#   3 — hit
# Only exit 0 is clear: any other exit is this script failing, and means a human.

setopt err_exit nounset pipefail

usage() {
  print -u2 -- "usage: check.zsh --pr <file> --story-risk low|normal|elevated|none [--additions <file>]"
  exit 2
}

pr="" story_risk="" additions=""
while (( $# )); do
  (( $# >= 2 )) || usage
  [[ -n "$2" ]] || usage
  case "$1" in
    --pr) pr="$2" ;;
    --story-risk) story_risk="$2" ;;
    --additions) additions="$2" ;;
    *) usage ;;
  esac
  shift 2
done
[[ -n "$pr" && "$story_risk" == (low|normal|elevated|none) ]] || usage

# A git hook exports these, and they would point git at another repository.
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE
export GIT_NO_REPLACE_OBJECTS=1

list="${0:A:h}/list.json"
scratch=$(mktemp -d "${TMPDIR:-/tmp}/always-human.XXXXXX")
trap 'rm -rf "$scratch"' EXIT
mkdir "$scratch/content"
hits="$scratch/hits.jsonl" changes="$scratch/changes.jsonl"
: > "$hits" > "$changes"
head_oid=""
reasons=()

finish() {
  local result=clear code=0
  [[ ! -s "$hits" ]] || { result=hit; code=3; }
  (( ! $#reasons )) || { result=cannot-judge; code=1; }
  jq -cs --arg result "$result" --arg head "$head_oid" '
    { schema: "always-human-check/v1", $result, head: (if $head == "" then null else $head end),
      hits: ., reasons: $ARGS.positional }' "$hits" --args -- "${reasons[@]}" || exit 1
  exit $code
}
# stop <reason>: nothing further can be judged.
stop() { reasons+=("$1"); finish; }

# jq definitions shared by the checks below.
defs='
  def oid: type == "string" and test("^[0-9a-f]{40,64}$");
  def texts: type == "array" and length > 0 and all(type == "string" and . != "");
  def compiles: . as $re | "" | test($re) | type == "boolean";
  def touches($res): . as $p | any($res[]; . as $re | $p | test($re; "i"));
'

# --- what GitHub reports about the PR -------------------------------------------

jq -es "$defs"'length == 1 and (.[0] | (.body | type == "string")
  and (.baseRefOid | oid) and (.headRefOid | oid))' "$pr" >/dev/null 2>&1 ||
  stop "the PR document is not readable JSON with a body, a baseRefOid and a headRefOid"
base_oid=$(jq -r .baseRefOid "$pr")
head_oid=$(jq -r .headRefOid "$pr")

# Only these accounts are Dependabot and Renovate; gh renders them as app/<name>.
# Neither form can be a person's login. An author GitHub did not report is neither.
update_bot=$(jq -r '(.author | objects | .login) // "" |
  IN("dependabot[bot]", "app/dependabot", "renovate[bot]", "app/renovate")' "$pr") || update_bot=false
[[ -n "$update_bot" ]] || update_bot=false

# --- the shared list ------------------------------------------------------------

jq -es "$defs"'length == 1 and (.[0] | .schema == "always-human-list/v1" and (.entries | length > 0
  and all(.[]; (.id | type == "string") and (.paths // [] | all(.[]; compiles)))))' "$list" >/dev/null 2>&1 ||
  stop "the shared list is not readable"

# --- the changed files ----------------------------------------------------------

fork=$(git merge-base "$base_oid" "$head_oid" 2>/dev/null) ||
  stop "the PR's base and head are not both in this repo, or share no history"
git diff-tree -r -z -M --raw --no-abbrev --no-commit-id --ignore-submodules=none --no-relative \
  "$fork" "$head_oid" > "$scratch/raw" 2>/dev/null || stop "the PR's changed files cannot be read"

# side <mode> <oid>: one side of a changed file, as the matcher reads it.
n=0
side() {
  if [[ "$1" == 000000 ]]; then REPLY=null; return; fi
  if [[ "$1" == 160000 ]]; then REPLY='{"mode":"160000","file":null}'; return; fi
  (( ++n ))
  git cat-file blob "$2" > "$scratch/content/$n" 2>/dev/null || stop "a changed file's content cannot be read"
  REPLY="{\"mode\":\"$1\",\"file\":\"$scratch/content/$n\"}"
}

while IFS= read -r -d '' meta && IFS= read -r -d '' p; do
  fields=(${(s: :)meta#:})   # <old mode> <new mode> <old oid> <new oid> <status>
  old=""
  if [[ "$fields[5]" == R* ]]; then
    old="$p"
    IFS= read -r -d '' p || stop "the PR's changed files cannot be read"
  fi
  side "$fields[1]" "$fields[3]"; base_side="$REPLY"
  side "$fields[2]" "$fields[4]"; head_side="$REPLY"
  jq -cn --arg status "${${fields[5]}[1]}" --arg path "$p" --arg old "$old" \
    --argjson base "$base_side" --argjson head "$head_side" \
    '{$status, $path, old_path: (if $old == "" then null else $old end), $base, $head}' >> "$changes"
done < "$scratch/raw"
# Every PR changes a file, so none means the input is wrong, not that it is clear.
[[ -s "$changes" ]] || stop "the PR changes no file"

# --- shared: a review dossier that still reports open blockers -------------------

# build-dossier.zsh escapes every `>` of the payload, so the first --> ends it.
open=$(jq -r '[.body | split("<!-- review-dossier:")[1:][]
    | if contains("-->") then split("-->")[0] | fromjson else error("unterminated") end
    | if type == "object" then . else error("not an object") end
    | (.dimensions // {}) | if type == "object" then .[] else error("dimensions") end
    | if has("open") then .open else 0 end
    | if type == "number" and . >= 0 then . else error("open") end] | add // 0 | . > 0' "$pr" 2>/dev/null) ||
  { open=false; reasons+=("the review dossier in the PR body is not readable"); }
[[ "$open" == false ]] || jq -c '.entries[] | select(.dossier_open) |
  {entry: .id, source: "shared", path: null}' "$list" >> "$hits"

# --- shared: an update bot's patch or minor raise of an action --------------------

# True when two contents differ only in `uses:` lines, each raising one action from
# a version to a higher one of the same major. A pinned commit takes its version
# from the comment after it, which is how Dependabot and Renovate state it. What
# this cannot read as such a raise is no exception.
action_raise='
  def uses: capture("^(?<lead>\\s*(-\\s+)?uses:\\s+)(?<quote>[\\x22\\x27]?)"
    + "(?<action>[A-Za-z0-9_.-]+/[A-Za-z0-9_./-]+)@(?<ref>[A-Za-z0-9_./-]+)"
    + "(?<close>[\\x22\\x27]?)(?<tail>\\s*|\\s+#.*)$");
  def version: capture("^(?<v>v?)(?<n>[0-9]{1,9}(\\.[0-9]{1,9}){1,2})$") | .n |= (split(".") | map(tonumber));
  def pinned: .ref | test("^[0-9a-f]{40}$");
  def stated: if pinned then .tail | capture("^\\s+#\\s*(?<n>\\S+)\\s*$").n else .ref end | version;
  def raises($b; $h):
    ($b.action | test("\\.ya?ml$"; "i") | not)
    and ([$b, $h] | map([.lead, .quote, .action, .close, pinned]) | .[0] == .[1])
    and (if $b | pinned then $b.ref != $h.ref else $b.tail == $h.tail end)
    and (($b | stated) as $from | ($h | stated) as $to
      | $from.v == $to.v and ($from.n | length) == ($to.n | length)
        and $from.n[0] == $to.n[0] and $to.n > $from.n);
  ($base | split("\n")) as $b | ($head | split("\n")) as $h
  | ($base + $head | contains([65533] | implode) | not) and $base != $head and ($b | length) == ($h | length)
    and all(range($b | length) | select($b[.] != $h[.]);
      . as $i | [raises($b[$i] | uses; $h[$i] | uses)] == [true])'

exempt=()   # the changed paths that are such a raise
if [[ "$update_bot" == true ]]; then
  while IFS= read -r change; do
    files=("${(@f)$(jq -r '.base.file, .head.file' <<<"$change")}")
    ! jq -en --rawfile base "$files[1]" --rawfile head "$files[2]" "$action_raise" >/dev/null 2>&1 ||
      exempt+=("$(jq -c .path <<<"$change")")
  done < <(jq -c 'select(.status == "M" and .base.mode == .head.mode and .base.file != null)
    | select(.path | test("^\\.github/workflows/"))' "$changes")
fi

# --- shared: the changed paths ---------------------------------------------------

jq -c --slurpfile list "$list" --argjson exempt "[${(j:,:)exempt}]" "$defs"'
  . as $change | [.path, .old_path | strings] | .[] as $p | $list[0].entries[]
  | select(.paths) | .paths as $res | select($p | touches($res))
  | select((.except_action_update and ($change.path | IN($exempt[]))) | not)
  | {entry: .id, source: "shared", path: $p}' "$changes" >> "$hits" || stop "the changed paths cannot be matched"

# --- shared: the approval value in .maintenance.yml --------------------------------

# maintenance_value <commit>: every value the key has on that side, a duplicate one
# included, as JSON; `absent` with no file there, `unreadable` when it cannot be read.
maintenance_value() {
  local entry
  REPLY=unreadable
  entry=$(git ls-tree --full-tree "$1" -- .maintenance.yml 2>/dev/null) || return 0
  if [[ -z "$entry" ]]; then REPLY=absent; return; fi
  [[ "$entry" == 100(644|755)' blob '* ]] || return 0
  git cat-file blob "$1:.maintenance.yml" > "$scratch/maintenance.yml" 2>/dev/null || return 0
  REPLY=$(key="$maintenance_key" yq ea -o=json -I0 'explode(.) |
      [{"tag": tag}, (select(tag == "!!map") | to_entries | .[] | select(.key == strenv(key)) | {"value": .value})]' \
      "$scratch/maintenance.yml" 2>/dev/null |
    jq -ce 'if all(.[] | select(has("tag")); .tag | IN("!!map", "!!null"))
      then map(select(has("value")) | .value) else error("not a mapping") end' 2>/dev/null) || REPLY=unreadable
}

maintenance_key=$(jq -r '[.entries[].maintenance_key | strings][0] // ""' "$list")
if [[ -n "$maintenance_key" ]]; then
  in_base=$(git ls-tree --full-tree "$fork" -- .maintenance.yml)
  in_head=$(git ls-tree --full-tree "$head_oid" -- .maintenance.yml)
  if [[ -n "$in_base$in_head" ]] && (( ! $+commands[yq] )); then
    reasons+=("yq is missing, so .maintenance.yml cannot be compared")
  else
    maintenance_value "$fork"; before="$REPLY"
    maintenance_value "$head_oid"; after="$REPLY"
    if [[ "$before" != "$after" || "$before" == unreadable ]]; then
      jq -c '.entries[] | select(.maintenance_key) |
        {entry: .id, source: "shared", path: ".maintenance.yml"}' "$list" >> "$hits"
    fi
  fi
fi

# --- the repo type's additions ---------------------------------------------------

[[ -n "$additions" ]] || finish
additions="${additions:A}"

# The entries and the matcher are the installed plugin's, never the PR's: a file in
# any checkout of the judged repo is refused.
in_checkout() {
  local line
  while IFS= read -r line; do
    [[ "$line" != 'worktree '* || "$1" != "${${line#worktree }:A}"/* ]] || return 0
  done < "$scratch/worktrees"
  return 1
}
git worktree list --porcelain > "$scratch/worktrees" 2>/dev/null || stop "the repo's checkouts cannot be listed"

[[ "$additions" == */always-human/additions.json ]] ||
  stop "the additions are not an always-human/additions.json"
! in_checkout "$additions" || stop "the additions are in a checkout of the judged repo, not in an installed plugin"
jq -es "$defs"'
  def kind($key; check): (has($key) | not) or (.[$key] | check);
  length == 1 and (.[0]
    | .schema == "always-human-additions/v1" and (keys - ["schema", "entries", "matcher"] == [])
      and (.matcher | type == "boolean") and (.entries | type == "array")
      and (.matcher or (.entries | length > 0))
      and all(.entries[];
        (.id | type == "string" and test("^[a-z0-9][a-z0-9-]*$"))
        and (keys - ["id", "paths", "content", "story_risk"] == []) and (keys != ["id"])
        and kind("paths"; texts and all(.[]; compiles))
        and kind("story_risk"; texts and (. - ["low", "normal", "elevated"] == []))
        and kind("content"; type == "array" and length > 0 and all(.[];
          keys == ["path", "pattern"] and ([.path, .pattern] | texts and all(.[]; compiles))))))' \
  "$additions" >/dev/null 2>&1 || stop "the additions are not readable"

jq -c --slurpfile add "$additions" "$defs"'
  [.path, .old_path | strings] | .[] as $p | $add[0].entries[]
  | select(.paths) | .paths as $res | select($p | touches($res))
  | {entry: .id, source: "additions", path: $p}' "$changes" >> "$hits" || stop "the changed paths cannot be matched"

# One hit per entry and file, whichever side's content matches.
jq -c '((.base | objects) + {path: (.old_path // .path)}), ((.head | objects) + {path}) | select(.file)' \
  "$changes" > "$scratch/sides.jsonl"
: > "$scratch/content.jsonl"
while IFS= read -r changed; do
  jq -c --rawfile text "$(jq -r .file <<<"$changed")" --argjson path "$(jq .path <<<"$changed")" "$defs"'
    ($text | split("\n") | map(rtrimstr("\r"))) as $lines | .entries[] | select(.content)
    | select(any(.content[]; .path as $re | .pattern as $pattern
        | ($path | touches([$re])) and any($lines[]; test($pattern))))
    | {entry: .id, source: "additions", path: $path}' "$additions" >> "$scratch/content.jsonl" ||
    stop "a changed file's content cannot be matched"
done < "$scratch/sides.jsonl"
jq -cs 'unique[]' "$scratch/content.jsonl" >> "$hits"

jq -c --arg risk "$story_risk" '.entries[] | select(.story_risk // [] | index([$risk]))
  | {entry: .id, source: "additions", path: null}' "$additions" >> "$hits"

# --- the repo type's matcher ------------------------------------------------------

matcher="${additions:h}/matcher.zsh"
if [[ "$(jq .matcher "$additions")" == false ]]; then
  [[ ! -e "$matcher" ]] || reasons+=("the additions ship a matcher they do not declare")
  finish
fi
[[ -f "$matcher" && -r "$matcher" ]] || stop "the matcher the additions declare is missing"
! in_checkout "${matcher:A}" || stop "the matcher is in a checkout of the judged repo, not in an installed plugin"

jq -s --arg risk "$story_risk" --argjson bot "$update_bot" \
  '{schema: "always-human-matcher-input/v1", story_risk: $risk, update_bot: $bot, changes: .}' \
  "$changes" > "$scratch/input.json"
mkdir "$scratch/cwd"
(cd "$scratch/cwd" && zsh "$matcher" < "$scratch/input.json") > "$scratch/answer.json" 2> "$scratch/matcher.err" || {
  cat "$scratch/matcher.err" >&2
  stop "the matcher failed"
}
jq -es 'length == 1 and (.[0] |
  if .answer == "hits" then keys == ["answer", "hits"] and (.hits | type == "array" and length > 0 and all(.[];
      (keys - ["entry", "path"] == []) and (.entry | type == "string" and test("\\S"))
      and (.path | type == "string" or . == null)))
  elif .answer == "clear" then keys == ["answer"]
  elif .answer == "cannot-judge" then keys == ["answer", "reason"] and (.reason | type == "string" and test("\\S"))
  else false end)' "$scratch/answer.json" >/dev/null 2>&1 || stop "the matcher's answer is not readable"
jq -c '.hits // [] | .[] | {entry, source: "matcher", path}' "$scratch/answer.json" >> "$hits"
reason=$(jq -r '.reason // ""' "$scratch/answer.json")
[[ -z "$reason" ]] || reasons+=("the matcher cannot judge: $reason")
finish
