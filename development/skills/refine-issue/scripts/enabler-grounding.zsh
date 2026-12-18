#!/usr/bin/env zsh
# enabler-grounding.zsh — is an Enabler grounded in the target architecture?
# (#3602, task 5 of epic #3199)
#
#   enabler-grounding.zsh --repo-dir <dir> --issue <N> --body <body.md>
#
# An Enabler is work no user sees that keeps the product on its target
# architecture (ARCHITECTURE.md, *Issue types (#3619)*), so its definition is
# the target-architecture clause or change-log entry that calls for it. It is
# GROUNDED when its body names one: a clause id `TA-<n>` of an `active` clause,
# or a change id `TC-<yyyy>-<mm>-<n>`, that the repo's target architecture
# (*Target architecture contract*) holds. An id is named when it stands as a
# word of its own in the body. The target architecture is found with
# resolve-reference-doc.zsh, so it may be the repo's own file or one in a linked
# docs repository.
#
# An Enabler that names none is not a product question: it goes to the
# architect, never to the product owner. Exit 1 therefore prints the gap
# question file-architecture-gap.zsh files, asking the architect to ground the
# Enabler or drop it. Nothing here asks anyone anything.
#
# stdout, exits 0 and 1, one JSON object:
#   { "grounded": true,  "cites": ["TA-3", …] }                          exit 0
#   { "grounded": false, "reason": "<reason>", "cited": [ids named], "gap": {…} }   exit 1
# where reason is one of
#   no-citation             the body names no TA-<n> or TC-<yyyy>-<mm>-<n> id;
#   unknown-citation        every id it names is missing from the target
#                           architecture, or is a retired clause;
#   no-target-architecture  the repo has no target architecture (the lookup's
#                           exit 3), so nothing can ground it.
# and gap is { question, kind: "gap", proposed_doc_change: { target, section,
# wording }, rationale }.
#
# The lookup is reached through $REF_LOOKUP_BIN (default the development
# plugin's resolve-reference-doc.zsh), the test seam.
#
# Exit codes:
#   0 — grounded.
#   1 — not grounded; the gap to file is on stdout.
#   2 — usage error: a missing or dangling flag, an --issue that is not a
#       positive integer, an unreadable --body or --repo-dir. Nothing on stdout.
#   3 — the check could not complete: jq missing, a lookup exit other than 0
#       and 3 (stderr relays the lookup's), or a target architecture whose json
#       block cannot be read. Nothing on stdout.

emulate -L zsh
setopt extended_glob
set -uo pipefail

local me="${0:t}"
local lookup="${REF_LOOKUP_BIN:-${0:A:h}/../../../scripts/reference-docs/resolve-reference-doc.zsh}"
local ta_rel="docs/architecture/target-architecture.md"

usage() {
  print -u2 -r -- "usage: $me --repo-dir <dir> --issue <N> --body <body.md>"
  exit 2
}

local repo_dir="" issue="" body=""
while (( $# > 0 )); do
  case "$1" in
    --repo-dir|--issue|--body)
      (( $# >= 2 )) && [[ -n "$2" && "$2" != --* ]] \
        || { print -u2 -r -- "$me: $1 needs a value"; usage; }
      case "$1" in
        --repo-dir) repo_dir="$2" ;; --issue) issue="$2" ;; --body) body="$2" ;;
      esac
      shift 2 ;;
    -h|--help)
      print -r -- "usage: $me --repo-dir <dir> --issue <N> --body <body.md>"
      print -r -- "exit 0 grounded, 1 not grounded (gap on stdout), 2 usage, 3 the check could not complete."
      exit 0 ;;
    *) print -u2 -r -- "$me: unknown argument: $1"; usage ;;
  esac
done

[[ -n "$repo_dir" && -d "$repo_dir" ]] || { print -u2 -r -- "$me: --repo-dir is not a directory: ${repo_dir:-<none>}"; usage; }
[[ "$issue" == <1-> ]] || { print -u2 -r -- "$me: --issue must be a positive issue number"; usage; }
[[ -n "$body" && -f "$body" && -r "$body" ]] || { print -u2 -r -- "$me: --body not found or unreadable: ${body:-<none>}"; usage; }
command -v jq >/dev/null 2>&1 || { print -u2 -r -- "$me: jq not found on PATH"; exit 3; }

# The ids the body names, each standing as a word of its own, in first-seen order.
local -a cited=()
local text id
text="$(< "$body")"
for id in ${=text//[^A-Za-z0-9_-]/ }; do
  [[ "$id" == (TA-[1-9][0-9]#|TC-[0-9](#c4)-[0-9](#c2)-[1-9][0-9]#) ]] || continue
  (( ${cited[(Ie)$id]} )) || cited+=("$id")
done
local cited_json
cited_json="$(print -rl -- "${cited[@]}" | jq -Rsc 'split("\n") | map(select(length > 0))')"

# not_grounded <reason> — print the ungrounded document with its gap, exit 1.
not_grounded() {
  jq -nc --arg reason "$1" --argjson cited "$cited_json" --argjson n "$issue" --arg ta "$ta_rel" '
    {grounded: false, reason: $reason, cited: $cited,
     gap: {
       question: ("Enabler #\($n) names no " + (if $reason == "unknown-citation"
                    then "active clause or change-log entry of the target architecture"
                    else "target-architecture clause or change-log entry" end)
                  + ". Which clause or change calls for it, or is it dropped?"),
       kind: "gap",
       proposed_doc_change: {
         target: $ta,
         section: "clauses",
         wording: ("A clause, or a change-log entry, stating the target shape Enabler #\($n) moves the system toward;"
                   + " the Enabler body then names its id. If none holds, Enabler #\($n) is closed as dropped.")
       },
       rationale: (if $reason == "no-target-architecture"
                   then "The repository has no target architecture, so no clause can ground the Enabler."
                   elif $reason == "unknown-citation"
                   then "The body names \($cited | join(", ")), and none of them is an active clause or a change of the target architecture."
                   else "The body names no TA-<n> clause id and no TC-<yyyy>-<mm>-<n> change id." end)
     }}'
  exit 1
}

(( ${#cited} > 0 )) || not_grounded no-citation

local errf found rc lookup_err
errf="$(mktemp)" || { print -u2 -r -- "$me: mktemp failed"; exit 3; }
found="$(zsh "$lookup" --repo-dir "$repo_dir" "$ta_rel" 2>"$errf")"
rc=$?
lookup_err="$(tr '\n' ' ' < "$errf")"; rm -f -- "$errf"
(( rc == 3 )) && not_grounded no-target-architecture
if (( rc != 0 )); then
  print -u2 -r -- "$me: the target-architecture lookup exited $rc: $lookup_err"
  exit 3
fi
local ta_path
ta_path="$(jq -r '.path // empty' <<< "$found" 2>/dev/null)"
[[ -n "$ta_path" && -r "$ta_path" ]] \
  || { print -u2 -r -- "$me: the target-architecture lookup named no readable file"; exit 3; }

# The block: the first fenced json after the prose's end sentinel.
local block
block="$(tr -d '\r' < "$ta_path" | awk '
  /^[[:space:]]*<!-- target-architecture:prose:end -->[[:space:]]*$/ { after = 1; next }
  after && !inside && /^[[:space:]]*```json[[:space:]]*$/ { inside = 1; next }
  inside && /^[[:space:]]*```[[:space:]]*$/ { exit }
  inside { print }')"
local known
known="$(jq -c '[(.clauses[]? | select(.status == "active") | .id), (.changes[]? | .id)]' <<< "$block" 2>/dev/null)"
[[ "$known" == \[* ]] \
  || { print -u2 -r -- "$me: the json block of $ta_path cannot be read"; exit 3; }

local cites
cites="$(jq -c --argjson known "$known" '[.[] | select(. as $i | $known | index([$i]))]' <<< "$cited_json")"
[[ "$cites" == "[]" ]] && not_grounded unknown-citation
jq -nc --argjson c "$cites" '{grounded: true, cites: $c}'
exit 0
