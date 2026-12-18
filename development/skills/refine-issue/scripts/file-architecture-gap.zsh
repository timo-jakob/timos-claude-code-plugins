#!/usr/bin/env zsh
# file-architecture-gap.zsh — route an architecture gap to the architect as its
# own issue, and make the story wait on it (#3602, task 5 of epic #3199).
#
#   file-architecture-gap.zsh --repo <owner/name> --story <N> --gap <gap.json>
#
# A gap is a "how" that neither the linked documents nor a family default
# answers (ARCHITECTURE.md, *Decision rights*). On the technical stage nobody is
# asked it: this script files it as one issue labelled `architecture-gap`,
# carrying the question and the document change that would close it, and adds
# the native blockedBy edge story -> gap issue, so the story resumes by the
# ordinary dependency rule once the gap issue is closed.
#
# --gap names a file holding one refiner question of kind `gap` (#2900), with
# its `proposed_doc_change` (#2901):
#   { "question": "<text>", "kind": "gap",
#     "proposed_doc_change": { "target": "<repo-relative path>",
#                              "section": "<heading>", "wording": "<text>" },
#     "recommended_answer": "<text>" (optional), "rationale": "<text>" (optional) }
#
# The same question is one gap. Its key is the SHA-256 of the question with
# runs of whitespace squeezed to one space and the ends trimmed, and the issue
# body carries it in a hidden `<!-- architecture-gap/v1 key=<hex> -->` marker.
# When an OPEN `architecture-gap` issue already carries the key, it is reused:
# nothing is filed, and only the edge is added (a present edge is no write).
#
# gh is reached through $GH_BIN (default `gh`) and the edge writer through
# $ADD_EDGES_BIN (default add-blocked-by-edges.zsh beside this script), the
# test seams.
#
# stdout, exits 0 and 5, one JSON object:
#   { "gap_issue": G, "reused": true|false }                  exit 0
#   { "gap_issue": G, "reused": true|false, "edge_error": "<why>" }   exit 5
#
# Exit codes:
#   0 — the gap issue is filed or reused, and the story is blocked by it.
#   2 — usage error: a missing or dangling flag, a --story that is not a
#       positive integer, an unreadable --gap, or a --gap that is not one gap
#       question with a well-formed proposed_doc_change. Nothing on stdout.
#   3 — runtime error, nothing written: jq or a SHA-256 tool missing, the open
#       gap issues unreadable, or the issue could not be filed. Nothing on
#       stdout.
#   5 — partial failure: the gap issue was filed or reused, but the blockedBy
#       edge was not added. stdout names the issue; stderr says what failed.

emulate -L zsh
setopt extended_glob
set -uo pipefail

local me="${0:t}"
local gh_bin="${GH_BIN:-gh}"
local edges_bin="${ADD_EDGES_BIN:-${0:A:h}/add-blocked-by-edges.zsh}"

usage() {
  print -u2 -r -- "usage: $me --repo <owner/name> --story <N> --gap <gap.json>"
  exit 2
}

local repo="" story="" gap=""
while (( $# > 0 )); do
  case "$1" in
    --repo|--story|--gap)
      (( $# >= 2 )) && [[ -n "$2" && "$2" != --* ]] \
        || { print -u2 -r -- "$me: $1 needs a value"; usage; }
      case "$1" in
        --repo) repo="$2" ;; --story) story="$2" ;; --gap) gap="$2" ;;
      esac
      shift 2 ;;
    -h|--help)
      print -r -- "usage: $me --repo <owner/name> --story <N> --gap <gap.json>"
      print -r -- "exit 0 filed or reused, 2 usage, 3 nothing written, 5 issue filed but edge not added."
      exit 0 ;;
    *) print -u2 -r -- "$me: unknown argument: $1"; usage ;;
  esac
done

[[ "$repo" == [^/]##/[^/]## ]] || { print -u2 -r -- "$me: --repo must be owner/name"; usage; }
[[ "$story" == <1-> ]] || { print -u2 -r -- "$me: --story must be a positive issue number"; usage; }
[[ -n "$gap" && -f "$gap" && -r "$gap" ]] \
  || { print -u2 -r -- "$me: --gap not found or unreadable: ${gap:-<none>}"; usage; }
command -v jq >/dev/null 2>&1 || { print -u2 -r -- "$me: jq not found on PATH"; exit 3; }

local -a hasher
if command -v shasum >/dev/null 2>&1; then hasher=(shasum -a 256)
elif command -v sha256sum >/dev/null 2>&1; then hasher=(sha256sum)
else print -u2 -r -- "$me: no shasum or sha256sum on PATH"; exit 3; fi

# One gap question with a well-formed proposed_doc_change (#2901's rules), or a
# usage error naming what is wrong.
local problem
problem="$(jq -rs '
  def nonblank: type == "string" and test("\\S");
  if length != 1 or (.[0] | type) != "object" then "not one JSON object"
  else .[0] as $g
    | if ($g.question // null | nonblank | not) then "question is blank"
      elif (($g.kind // "gap") != "gap") then "kind is not gap"
      elif ($g.proposed_doc_change | type) != "object" then "proposed_doc_change is missing"
      else $g.proposed_doc_change as $d
        | ([("target", "section", "wording") as $f | select($d[$f] // null | nonblank | not) | "\($f) is blank"]
           + (if ($d.target // null | nonblank | not) then []
              elif ($d.target | startswith("/")) then ["target is absolute"]
              elif ($d.target | split("/") | any(. == "..")) then ["target has a .. segment"]
              else [] end)) as $p
        | if ($p | length) > 0 then "proposed_doc_change: " + ($p | join(", ")) else "" end
      end
  end' "$gap" 2>/dev/null)" || problem="not valid JSON"
[[ -z "$problem" ]] || { print -u2 -r -- "$me: --gap is not one gap question: $problem"; usage; }

local question key
question="$(jq -r '.question | gsub("\\s+"; " ") | sub("^ "; "") | sub(" $"; "")' "$gap")"
key="$(print -rn -- "$question" | "${hasher[@]}" | awk '{print $1}')"
[[ "$key" == [0-9a-f](#c64) ]] || { print -u2 -r -- "$me: could not hash the question"; exit 3; }

local tmp
tmp="$(mktemp -d)" || { print -u2 -r -- "$me: mktemp failed"; exit 3; }
trap 'rm -rf -- "$tmp"' EXIT

# An open gap issue that already carries this question's key is reused.
local open found
open="$("$gh_bin" issue list --repo "$repo" --label architecture-gap --state open --limit 1000 \
          --json number,body 2>/dev/null)" \
  || { print -u2 -r -- "$me: reading the open architecture-gap issues of $repo failed"; exit 3; }
found="$(jq -r --arg m "<!-- architecture-gap/v1 key=$key -->" \
  '[.[] | select((.body // "") | contains($m)) | .number] | sort | first // empty' <<< "$open" 2>/dev/null)" \
  || { print -u2 -r -- "$me: the open architecture-gap issues of $repo could not be read"; exit 3; }

local gap_issue reused
if [[ "$found" == <1-> ]]; then
  gap_issue="$found"; reused=true
else
  reused=false
  jq -r --argjson story "$story" --arg key "$key" --arg q "$question" '
    .proposed_doc_change as $d
    | "## Question\n\n" + $q + "\n\n"
      + "## Proposed document change\n\n"
      + "- **Document:** `" + $d.target + "`\n"
      + "- **Section:** " + $d.section + "\n"
      + "- **Wording:** " + $d.wording + "\n\n"
      + (if (.recommended_answer // null | type) == "string" and (.recommended_answer | test("\\S"))
         then "## Recommended answer\n\n" + .recommended_answer + "\n\n" else "" end)
      + (if (.rationale // null | type) == "string" and (.rationale | test("\\S"))
         then "## Why it is a gap\n\n" + .rationale + "\n\n" else "" end)
      + "## How this closes\n\n"
      + "Story #\($story) waits on this issue through a native blocked-by edge. "
      + "Close it once the document change, or the decision that replaces it, has merged; "
      + "the story then resumes by the ordinary dependency rule.\n\n"
      + "<!-- architecture-gap/v1 key=" + $key + " -->\n"' "$gap" > "$tmp/body.md" \
    || { print -u2 -r -- "$me: building the gap issue body failed"; exit 3; }
  local title="architecture gap: $question"
  (( ${#title} <= 120 )) || title="${title[1,117]}..."

  "$gh_bin" label create architecture-gap --repo "$repo" --color 0e8a16 \
    --description "A how no document answers — waits on the architect" >/dev/null 2>&1 || true
  local out
  out="$("$gh_bin" issue create --repo "$repo" --title "$title" --label architecture-gap \
           --body-file "$tmp/body.md" 2>&1)" \
    || { print -u2 -r -- "$me: filing the gap issue failed: ${out//[^[:print:]]/?}"; exit 3; }
  gap_issue="$(print -r -- "$out" | sed -n 's#^.*/issues/\([1-9][0-9]*\)[[:space:]]*$#\1#p' | tail -n 1)"
  [[ "$gap_issue" == <1-> ]] \
    || { print -u2 -r -- "$me: gh issue create printed no issue URL: ${out//[^[:print:]]/?}"; exit 3; }
fi

# The edge story -> gap issue. Anything but its exit 0 leaves the edge unadded.
print -r -- "[\"#$gap_issue\"]" > "$tmp/refs.json"
local edge_out edge_err edge_rc
edge_out="$(zsh "$edges_bin" --repo "$repo" --issue "$story" --refs "$tmp/refs.json" 2>"$tmp/edge.err")"
edge_rc=$?
if (( edge_rc == 0 )); then
  jq -nc --argjson g "$gap_issue" --argjson r "$reused" '{gap_issue: $g, reused: $r}'
  exit 0
fi
edge_err="$(jq -r '[.edges[]? | select(.status != "added" and .status != "present")
                    | "\(.status): \(.detail // "no detail")"] | join("; ")' <<< "$edge_out" 2>/dev/null)"
[[ -n "$edge_err" ]] || edge_err="$(tr '\n' ' ' < "$tmp/edge.err")"
[[ -n "${edge_err// /}" ]] || edge_err="add-blocked-by-edges.zsh exited $edge_rc"
edge_err="${edge_err//[^[:print:]]/?}"
print -u2 -r -- "$me: partial failure: gap issue #$gap_issue is filed, but the edge #$story blockedBy #$gap_issue was not added: $edge_err"
jq -nc --argjson g "$gap_issue" --argjson r "$reused" --arg e "$edge_err" \
  '{gap_issue: $g, reused: $r, edge_error: $e}'
exit 5
