#!/usr/bin/env zsh
# file-cross-repo-stories.zsh — file the split of a cross-repo Feature as one
# story per member repo, each a native sub-issue of the Feature (#3604, epic
# #3199).
#
# A Feature filed in one repo (a composition repo, say) can need work in
# several member repos. The technical stage of `/development:refine-issue`
# splits it as file-split-children.zsh splits any oversized story, but each
# child names the member repo it is built in, and this script files it there.
# The API-contract change is its own story and is filed first; every other
# story waits on it through a native `blockedBy` edge.
#
# A Feature whose work lies entirely in one member repo other than its own is
# filed the same way, as a plan of one child (#4066): one story in that repo, a
# native sub-issue of the Feature, which becomes an `epic`. A plan of one child
# built in the Feature's own repo is no split and is refused: that Feature is
# refined in place, its own story.
#
# Native sub-issue and `blockedBy` links across two repos of one owner were
# verified with the bot identity before this script was written; the result is
# recorded on #3604 and in cross-repo-verification.json beside this skill. A
# plan whose stories span repos is refused while that record does not say
# `verified: true`, with a pointer to the record.
#
# Order of work, and why:
#   0. Validate the plan. Refuse, before any write (exit 1), a plan whose
#      stories span repos while the verification record is not `verified`, a
#      `blocked_by` that forms a sibling cycle, step 2's contract edge
#      included, or names an index outside the plan, and a child whose
#      inventory stops the size check.
#   1. File each story in its own repo (`needs-refinement` label, a closing
#      "Split from <feature>." line), the contract story first and then the rest
#      in plan order, and attach each as a native sub-issue of the Feature. A
#      failure stops at once (exit 5) and reports the stories already filed.
#   2. Declare each story's prerequisites as native `blockedBy` edges through
#      add-blocked-by-edges.zsh: each `blocked_by` the plan lists; the contract
#      story for every other story whose `blocked_by` names no sibling; and each
#      OPEN native blocker of the Feature for every story whose list, after
#      that, still names no sibling. Every edge is tried; any that cannot be
#      added is a partial result (exit 5).
#   3. Only then: replace the Feature's `needs-refinement` with `epic` (and drop
#      any `needs-split`, best-effort) and post the trail comment. Either failing
#      is also exit 5. Both labels are ensured in the Feature's repo first, since
#      gh refuses to remove a label the repo does not have (#4065).
# Nothing here is undone — a partial result is reported, never guessed at.
#
# A re-run is safe once every filed story is attached: a plan child whose repo
# and title equal one of the Feature's native sub-issues is that story, reused,
# and add-blocked-by-edges.zsh skips every edge that already exists. A story
# filed but never attached (`linked: false`) would be filed a second time.
#
# Size: a child in the Feature's own repo is judged as file-split-children.zsh
# judges it, against the marketplace manifest under the current directory. A
# child in another repo is judged with no manifest, so only the file count
# applies: this checkout cannot see that repo's plugin roster.
#
# Plan shape — exactly one JSON object, at least two children, or exactly one
# whose `repo` is not the Feature's:
#   { "children": [
#       { "title": "feat(api): …", "body": "…", "files": ["api/…"],
#         "repo": "owner/name", "contract": true, "blocked_by": [] },
#       { "title": "feat(web): …", "body": "…", "files": ["src/…"],
#         "repo": "owner/other", "blocked_by": ["#52"] }, … ] }
# `repo` is required, `owner/name`, the member repo the story is filed in.
# `contract` is optional (absent reads as false), and at most one child carries
# it. `blocked_by` is optional (absent reads as `[]`): each item is the 0-based
# index of a sibling child in this plan, or an issue reference `#N` (in the
# Feature's repo, as file-split-children.zsh reads it) or `owner/repo#N`. `files` is the child's declared
# inventory, paths relative to its own repo.
#
# Output — one JSON object on stdout for exits 0, 1 and 5:
#   { "feature": "owner/repo#N",
#     "filed":   [ { "index": 1, "repo": "owner/name", "issue": M,
#                    "contract": bool, "linked": bool, "reused": bool }, … ],
#     "stopped": [ { "index": 2, "verdict": { …size-check verdict… } }, … ],
#     "edges":   [ { "repo": "owner/name", "issue": M, "ref": "owner/repo#K",
#                    "status": "added" | "present" | "refused" | "failed",
#                    "detail": null | "why" }, … ],
#     "relabelled": bool, "commented": bool,
#     "error": null | "what failed" }
# `filed` is in filing order; `index` is the child's 1-based position in the
# plan (a `blocked_by` sibling index is 0-based).
#
# gh is reached through $GH_BIN (default `gh`), the edge writer through
# $EDGES_BIN (default add-blocked-by-edges.zsh beside this script) and the
# verification record through $VERIFICATION_FILE (default
# ../cross-repo-verification.json), the test seams.
#
# Exit codes (file-split-children.zsh's table):
#   0 — every story filed and attached, its edges added, the Feature relabelled,
#       the trail posted.
#   1 — refused before any write: the stories span repos and the verification
#       record is not `verified` (the report's `error` points to the record), a
#       sibling cycle or an index outside the plan, or a child's inventory stops
#       the size check. Nothing was written.
#   2 — usage error (unknown/dangling flag, a --feature that is not
#       owner/repo#N, a missing or unreadable plan). Nothing on stdout.
#   3 — runtime error before any write: a malformed plan (a plan with no
#       children, or one child built in the Feature's own repo, included), an
#       unreadable or malformed verification record, a size check that errored, the Feature's
#       sub-issues unreadable, jq missing. Nothing on stdout.
#   5 — partial: writes started and one failed; the report names what landed.
#
# Usage:
#   file-cross-repo-stories.zsh --feature OWNER/NAME#N --plan <plan.json>
# Run it from the root of the Feature's repo, as size-check.zsh expects.

emulate -L zsh
set -uo pipefail

local -r size_check="${0:A:h}/size-check.zsh"
local edges_bin="${EDGES_BIN:-${0:A:h}/add-blocked-by-edges.zsh}"
local gh_bin="${GH_BIN:-gh}"
local verification="${VERIFICATION_FILE:-${0:A:h}/../cross-repo-verification.json}"
local -r me="file-cross-repo-stories.zsh"

local feature="" plan=""
while (( $# > 0 )); do
  case "$1" in
    --feature|--plan)
      (( $# >= 2 )) && [[ -n "$2" && "$2" != --* ]] \
        || { print -u2 "$me: $1 needs a value"; exit 2; }
      if [[ "$1" == --feature ]]; then feature="$2"; else plan="$2"; fi
      shift 2 ;;
    -h|--help)
      print -u2 -r -- "usage: $me --feature OWNER/NAME#N --plan <plan.json>"
      print -u2 -r -- "exit 0 filed, 1 refused (nothing written), 2 usage, 3 runtime, 5 partial."
      exit 0 ;;
    *) print -u2 "$me: unknown arg: $1"; exit 2 ;;
  esac
done

[[ "$feature" =~ '^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+#[1-9][0-9]*$' ]] \
  || { print -u2 "$me: --feature must be OWNER/NAME#N: ${feature:-<none>}"; exit 2; }
local -r frepo="${feature%%#*}" fnum="${feature##*#}"
[[ -n "$plan" && -f "$plan" && -r "$plan" ]] \
  || { print -u2 "$me: --plan not found or unreadable: ${plan:-<none>}"; exit 2; }
command -v jq >/dev/null 2>&1 || { print -u2 "$me: jq not found on PATH"; exit 3; }

local problem
problem="$(jq -rs --arg f "$frepo" '
  if length != 1 then "the plan is not exactly one JSON document"
  else .[0] |
    if type != "object" then "the plan is not a JSON object"
    elif (.children | type) != "array" then "children must be an array"
    elif (.children | length) == 0 then "a plan needs at least one child"
    elif any(.children[]; type != "object") then "every child must be an object"
    elif any(.children[]; (.title | type) != "string" or (.title | length) == 0)
      then "every child needs a non-empty title"
    elif any(.children[]; (.body | type) != "string") then "every child needs a body string"
    elif any(.children[]; (.files | type) != "array") then "every child needs a files array"
    elif any(.children[]; (.repo | type) != "string"
             or (.repo | test("^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$") | not))
      then "every child needs a repo OWNER/NAME"
    elif (.children | length) == 1 and (.children[0].repo | ascii_downcase) == ($f | ascii_downcase)
      then "a plan of one child needs that child built in a repo other than the Feature repo: one story in the Feature repo is no split"
    elif any(.children[]; has("contract") and (.contract | type) != "boolean")
      then "contract must be a boolean"
    elif ([.children[] | select(.contract == true)] | length) > 1
      then "at most one child is the contract story"
    elif any(.children[]; has("blocked_by") and (.blocked_by | type) != "array")
      then "blocked_by must be an array"
    elif any(.children[].blocked_by[]?;
             if type == "number" then . != floor
             elif type == "string" then test("^([A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+)?#[1-9][0-9]*$") | not
             else true end)
      then "every blocked_by item must be a sibling index or #N / owner/repo#N"
    else "" end
  end' "$plan" 2>/dev/null)" \
  || { print -u2 "$me: the plan is not valid JSON"; exit 3; }
[[ -z "$problem" ]] || { print -u2 "$me: malformed plan: $problem"; exit 3; }

local work
work="$(mktemp -d)" || { print -u2 "$me: no temp dir"; exit 3; }
trap 'rm -rf "$work"' EXIT

local -i count i k
count="$(jq '.children | length' "$plan")"

local -a filed=() stopped=() edges=()
_report() {  # $1 relabelled, $2 commented, $3 error ("" for none)
  jq -nc --arg feature "$feature" \
    --argjson filed "[${(j:,:)filed}]" --argjson stopped "[${(j:,:)stopped}]" \
    --argjson edges "[${(j:,:)edges}]" \
    --argjson relabelled "$1" --argjson commented "$2" --arg error "$3" \
    '{feature: $feature, filed: $filed, stopped: $stopped, edges: $edges,
      relabelled: $relabelled, commented: $commented,
      error: (if $error == "" then null else $error end)}'
}

# --- 0a. stories across repos need the verification -------------------------
local spans
spans="$(jq -r --arg f "$frepo" '[.children[].repo | ascii_downcase] | any(. != ($f | ascii_downcase))' "$plan")"
if [[ "$spans" == true ]]; then
  local vstate
  vstate="$(jq -rs 'if length == 1 and (.[0] | type) == "object"
                       and (.[0].verified | type) == "boolean"
                       and (.[0].record | type) == "string" and (.[0].record | length) > 0
                    then "\(.[0].verified)\t\(.[0].record)" else "" end' "$verification" 2>/dev/null)"
  [[ -n "$vstate" ]] \
    || { print -u2 "$me: the verification record is unreadable or malformed: $verification"; exit 3; }
  if [[ "${vstate%%$'\t'*}" != true ]]; then
    _report false false "the stories span repos, and native sub-issue and blockedBy links across repos are not verified; see ${vstate#*$'\t'}"
    exit 1
  fi
fi

# --- 0b. the sibling order must be satisfiable -------------------------------
local refusal
refusal="$(jq -r '
  . as $p | ($p.children | length) as $n
  | ([$p.children | to_entries[] | select(.value.contract == true) | .key] | first // -1) as $c
  # a story that names no sibling waits on the contract story (step 2)
  | def succ($i): [$p.children[$i].blocked_by[]? | numbers] as $s
      | if $c >= 0 and $i != $c and ($s | length) == 0 then [$c] else $s end;
    def reach($s): $s | until(([.[], (.[] | succ(.)[])] | unique) == .;
                               [.[], (.[] | succ(.)[])] | unique);
    ([range(0; $n) as $i | succ($i)[] | select(. < 0 or . >= $n)] | unique) as $bad
  | if ($bad | length) > 0 then
      "blocked_by names an index outside the plan: \($bad | map(tostring) | join(", "))"
    else
      [range(0; $n) as $i | select(reach(succ($i) | unique) | index([$i])) | $i] as $cyc
      | if ($cyc | length) > 0 then
          "blocked_by forms a cycle among the children at indexes \($cyc | map(tostring) | join(", "))"
        else "" end
    end' "$plan")" \
  || { print -u2 "$me: the blocked_by order could not be checked"; exit 3; }
if [[ -n "$refusal" ]]; then
  _report false false "$refusal"
  exit 1
fi

# --- 0c. size-check every child before any write ----------------------------
mkdir -p "$work/norepo"
local verdict crepo
local -i rc
for (( i = 1; i <= count; i++ )); do
  jq -c --argjson i "$i" '{files: .children[$i - 1].files}' "$plan" > "$work/inv-$i.json"
  crepo="$(jq -r --argjson i "$i" '.children[$i - 1].repo' "$plan")"
  if [[ "${crepo:l}" == "${frepo:l}" ]]; then
    verdict="$(zsh "$size_check" --file "$work/inv-$i.json")"
  else
    verdict="$(cd "$work/norepo" && zsh "$size_check" --file "$work/inv-$i.json")"
  fi
  rc=$?
  case $rc in
    0) ;;
    1) stopped+=("$(jq -nc --argjson i "$i" --argjson v "$verdict" '{index: $i, verdict: $v}')") ;;
    *) print -u2 "$me: the size check errored on child $i (exit $rc)"; exit 3 ;;
  esac
done
if (( ${#stopped} > 0 )); then
  _report false false ""
  exit 1
fi

# --- 1. file and attach each story in its own repo --------------------------
# The Feature's sub-issues, `<owner/name>\t<number>\t<title>` a line: a plan
# child whose repo and title match one was filed by an earlier run and is reused.
local subs
subs="$("$gh_bin" api --paginate "repos/$frepo/issues/$fnum/sub_issues" \
          --jq '.[] | "\(.repository_url | sub("^.*/repos/"; ""))\t\(.number)\t\(.title)"' 2>/dev/null)" \
  || { print -u2 "$me: reading the sub-issues of $feature failed"; exit 3; }
local -A sub_by_key=()
local line rest
for line in ${(f)subs}; do
  rest="${line#*$'\t'}"
  [[ "$rest" == <1->$'\t'* ]] && sub_by_key[${${line%%$'\t'*}:l}$'\t'${rest#*$'\t'}]="${rest%%$'\t'*}"
done

# filing order: the contract story first, then the rest in plan order
local -a order=()
local -i contract_idx=0
contract_idx="$(jq '[.children | to_entries[] | select(.value.contract == true) | .key + 1] | first // 0' "$plan")"
(( contract_idx > 0 )) && order+=("$contract_idx")
for (( i = 1; i <= count; i++ )); do (( i == contract_idx )) || order+=("$i"); done

local -A labelled=()
local title url num out iscontract
local -a ids
local -a nums=() repos=()
for i in "${order[@]}"; do
  crepo="$(jq -r --argjson i "$i" '.children[$i - 1].repo' "$plan")"
  title="$(jq -r --argjson i "$i" '.children[$i - 1].title' "$plan")"
  iscontract="$( (( i == contract_idx )) && print true || print false)"
  repos[i]="$crepo"
  if [[ -n "${sub_by_key[${crepo:l}$'\t'$title]:-}" ]]; then
    nums[i]="${sub_by_key[${crepo:l}$'\t'$title]}"
    filed+=("$(jq -nc --argjson i "$i" --arg r "$crepo" --argjson n "$nums[i]" --argjson c "$iscontract" \
      '{index: $i, repo: $r, issue: $n, contract: $c, linked: true, reused: true}')")
    continue
  fi
  if [[ -z "${labelled[${crepo:l}]:-}" ]]; then
    "$gh_bin" label create needs-refinement --repo "$crepo" --color d4c5f9 \
      --description "Sent back by the readiness gate — needs clarification before implementation" \
      >/dev/null 2>&1 || true
    labelled[${crepo:l}]=1
  fi
  jq -r --argjson i "$i" --arg f "$feature" \
    '.children[$i - 1].body + "\n\nSplit from \($f)."' "$plan" > "$work/body-$i.md"
  if ! url="$("$gh_bin" issue create --repo "$crepo" --title "$title" \
                --body-file "$work/body-$i.md" --label needs-refinement 2>&1)"; then
    _report false false "creating story $i in $crepo failed: ${url//[^[:print:]]/?}"
    exit 5
  fi
  num="${${(M)${(f)url}:#*/issues/<->}##*/}"
  if [[ "$num" != <1-> ]]; then
    _report false false "creating story $i in $crepo returned no issue URL: ${url//[^[:print:]]/?}"
    exit 5
  fi
  if ! out="$("$gh_bin" api "repos/$crepo/issues/$num" --jq .id 2>&1)"; then
    filed+=("$(jq -nc --argjson i "$i" --arg r "$crepo" --argjson n "$num" --argjson c "$iscontract" \
      '{index: $i, repo: $r, issue: $n, contract: $c, linked: false, reused: false}')")
    _report false false "resolving the id of $crepo#$num failed: ${out//[^[:print:]]/?}"
    exit 5
  fi
  ids=( ${(M)${(f)out}:#<->} )
  if (( ${#ids} != 1 )) || ! "$gh_bin" api -X POST "repos/$frepo/issues/$fnum/sub_issues" \
        -F sub_issue_id="$ids[1]" >/dev/null 2>&1; then
    filed+=("$(jq -nc --argjson i "$i" --arg r "$crepo" --argjson n "$num" --argjson c "$iscontract" \
      '{index: $i, repo: $r, issue: $n, contract: $c, linked: false, reused: false}')")
    _report false false "attaching $crepo#$num as a sub-issue of $feature failed"
    exit 5
  fi
  nums[i]="$num"
  filed+=("$(jq -nc --argjson i "$i" --arg r "$crepo" --argjson n "$num" --argjson c "$iscontract" \
    '{index: $i, repo: $r, issue: $n, contract: $c, linked: true, reused: false}')")
done

# --- 2. declare every story's prerequisites as native blockedBy edges -------
local fblockers
if ! fblockers="$("$gh_bin" api --paginate "repos/$frepo/issues/$fnum/dependencies/blocked_by" \
        --jq '.[] | select(.state == "open")
              | ((.repository_url | sub("^.*/repos/"; "")) + "#" + (.number | tostring))' 2>&1)"; then
  _report false false "reading the open blockers of $feature failed: ${fblockers//[^[:print:]]/?}"
  exit 5
fi
local -a inherited=( ${(f)fblockers} )
local -a fullrefs=()
for (( i = 1; i <= count; i++ )); do fullrefs[i]="$repos[i]#$nums[i]"; done
local report
local -i erc
local -a failed_edges=()
for i in "${order[@]}"; do
  # sibling indexes -> "owner/name#<filed number>"; a bare #N names the Feature's repo
  jq -c --argjson i "$i" --argjson c "$contract_idx" --arg own "$frepo" \
     --argjson refs "$(jq -nc '$ARGS.positional' --args "${fullrefs[@]}")" \
     --argjson inh "$(jq -nc '$ARGS.positional' --args "${inherited[@]}")" '
    ((.children[$i - 1].blocked_by // [])
     + (if $c > 0 and $i != $c and ((.children[$i - 1].blocked_by // []) | any(type == "number") | not)
        then [$c - 1] else [] end)) as $b
    | [$b[] | if type == "number" then $refs[.] elif startswith("#") then $own + . else . end]
      + (if any($b[]; type == "number") then [] else $inh end)' "$plan" > "$work/refs-$i.json"
  report="$(GH_BIN="$gh_bin" zsh "$edges_bin" --repo "$repos[i]" --issue "$nums[i]" \
              --refs "$work/refs-$i.json" --no-cycle-check 2>"$work/edges-err-$i")"
  erc=$?
  if [[ -n "$report" ]] && jq -e '.edges | type == "array"' <<< "$report" >/dev/null 2>&1; then
    edges+=( ${(f)"$(jq -c --arg r "$repos[i]" --argjson n "$nums[i]" \
      '.edges[] | {repo: $r, issue: $n} + . | .ref |= (if startswith("#") then $r + . else . end)' \
      <<< "$report")"} )
  fi
  if (( erc != 0 )); then
    if [[ -n "$report" ]]; then
      failed_edges+=( ${(f)"$(jq -r --arg r "$repos[i]" --argjson n "$nums[i]" \
        '.edges[] | select(.status != "added" and .status != "present")
         | "\($r)#\($n) blockedBy \(if .ref | startswith("#") then $r + .ref else .ref end) (\(.status): \(.detail // "no detail"))"' \
        <<< "$report" 2>/dev/null)"} )
    else
      failed_edges+=("the edges of $repos[i]#$nums[i] (exit $erc: $(tr -cd '[:print:]' < "$work/edges-err-$i"))")
    fi
  fi
done
if (( ${#failed_edges} > 0 )); then
  _report false false "adding blockedBy edges failed: ${(j:; :)failed_edges}"
  exit 5
fi

# --- 3. relabel the Feature, then post the trail -----------------------------
"$gh_bin" label create epic --repo "$frepo" --color 5319E7 \
  --description "Parent issue with a task list of children" >/dev/null 2>&1 || true
# gh refuses to remove a label the repo does not have, and a Feature refined
# straight from its definition lives in a repo that may never have had
# `needs-refinement` (#4065): ensure it, as step 1 does in each member repo.
if [[ -z "${labelled[${frepo:l}]:-}" ]]; then
  "$gh_bin" label create needs-refinement --repo "$frepo" --color d4c5f9 \
    --description "Sent back by the readiness gate — needs clarification before implementation" \
    >/dev/null 2>&1 || true
  labelled[${frepo:l}]=1
fi
if ! "$gh_bin" issue edit "$fnum" --repo "$frepo" \
      --remove-label needs-refinement --add-label epic >/dev/null 2>&1; then
  _report false false "relabelling $feature failed"
  exit 5
fi
"$gh_bin" issue edit "$fnum" --repo "$frepo" --remove-label needs-split >/dev/null 2>&1 || true

{
  if (( count == 1 )); then
    print -r -- "**Filed in its member repo** (\`/development:refine-issue\`, technical stage): this Feature's work"
    print -r -- "lies entirely in one member repo, so it was filed there as one story, a native sub-issue of this"
    print -r -- "Feature:"
  else
    print -r -- "**Split across member repos** (\`/development:refine-issue\`, technical stage): this Feature needs work"
    print -r -- "in more than one repo, so it was split into $count stories, each filed in its own repo as a native"
    print -r -- "sub-issue of this Feature:"
  fi
  print
  for i in "${order[@]}"; do
    print -r -- "- $repos[i]#$nums[i] — $(jq -r --argjson i "$i" '.children[$i - 1].title' "$plan")$( \
      (( i == contract_idx )) && print -n ' (the API-contract story, filed first)')$(jq -r \
      --arg r "$repos[i]" --argjson n "$nums[i]" \
      '[.[] | select(.repo == $r and .issue == $n) | .ref] | if length > 0 then " (blocked by \(join(", ")))" else "" end' \
      <<< "[${(j:,:)edges}]")"
  done
  print
  if (( count == 1 )); then
    print -r -- "The story carries \`needs-refinement\`; this issue is now an \`epic\`."
  else
    print -r -- "Each story carries \`needs-refinement\`; this issue is now an \`epic\`."
  fi
} > "$work/trail.md"
if ! "$gh_bin" issue comment "$fnum" --repo "$frepo" --body-file "$work/trail.md" >/dev/null 2>&1; then
  _report true false "posting the trail comment on $feature failed"
  exit 5
fi

_report true true ""
exit 0
