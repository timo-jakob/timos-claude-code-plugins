#!/usr/bin/env zsh
# round-outcome.zsh — write and validate a round subagent's outcome document,
# against round-outcome/v1 (#3443, epic #3441).
#
# Every round subagent (panel, fix, decide, risk) ends by writing one outcome
# document and returning the same JSON object as the whole of its result. The
# document says whether the step wrote its round-verdict/v1 file, points at
# that file, and carries the decisions only a human can make (open_decisions)
# and the one-line notices the conductor prints. It never restates the
# verdict's outcome or cause: the verdict file stays the single source of the
# step's result. ARCHITECTURE.md (*Round outcome contract*) states the
# contract; this header restates only what the code needs to be read.
#
# File, inside the loop's --work-dir, never in the repository:
#   <work-dir>/outcome-<N>-<kind>.json   kind ∈ panel | fix | decide | risk
#
# round-handoff.zsh stays the only door for the handoff and verdict files; this
# script is the only door for the outcome file. ONE validator serves both
# subcommands. It checks, stopping at the first failure:
#   - the keys: exactly schema, round, kind, status, verdict_file,
#     open_decisions and notices — a missing key or an unlisted one is refused;
#   - schema "round-outcome/v1", round an integer >= 1, kind in the closed set,
#     status verdict_written | no_verdict;
#   - verdict_file: under verdict_written, an absolute path named
#     verdict-<round>-<kind>.json in the work-dir; under no_verdict, null.
#     The verdict file is never opened;
#   - open_decisions: an array whose every entry carries exactly id, question,
#     options, recommendation and blocks — non-blank strings, options an array
#     of two or more non-blank strings, recommendation one of the options, and
#     no id used twice;
#   - notices: an array of non-blank strings, none holding a line break.
#
# Pure function of its input and the filesystem: no GitHub, no git.
#
# Exit codes:
#   0 — ok: write printed the absolute path it wrote; validate the object.
#   2 — usage error (unknown subcommand or flag, a dangling flag, a --work-dir
#       that is not a directory).
#   3 — contract rejection, a missing or unreadable --file and invalid write
#       input included: exactly one `round-outcome:` reason on stderr, nothing
#       written and nothing printed.
#   1 — internal failure (jq missing, the atomic write failed).
#
# Usage:
#   round-outcome.zsh write    --work-dir DIR  < object.json
#   round-outcome.zsh validate --file FILE

emulate -L zsh
set -euo pipefail

usage() {
  print -u2 -r -- "usage: round-outcome.zsh write --work-dir DIR  < object.json"
  print -u2 -r -- "       round-outcome.zsh validate --file FILE"
  print -u2 -r -- "exit 0 ok, 2 usage, 3 contract rejection, 1 internal."
}
reject() { print -u2 -r -- "round-outcome: $1"; exit 3; }

(( $# >= 1 )) || { usage; exit 2; }
local cmd="$1"; shift
case "$cmd" in
  write|validate) ;;
  -h|--help) usage; exit 0 ;;
  *) print -u2 -r -- "round-outcome.zsh: unknown subcommand: $cmd"; usage; exit 2 ;;
esac

local work_dir_arg="" file_arg=""
while (( $# > 0 )); do
  case "$1" in
    --work-dir|--file)
      (( $# >= 2 )) && [[ -n "$2" ]] \
        || { print -u2 -r -- "round-outcome.zsh: $1 needs a value"; exit 2; }
      if [[ "$1" == --work-dir ]]; then work_dir_arg="$2"; else file_arg="$2"; fi
      shift 2 ;;
    *) print -u2 -r -- "round-outcome.zsh: unknown arg: $1"; exit 2 ;;
  esac
done
if [[ "$cmd" == write ]]; then
  [[ -n "$work_dir_arg" && -z "$file_arg" ]] \
    || { print -u2 -r -- "round-outcome.zsh: write takes --work-dir DIR (and no --file)"; exit 2; }
  [[ -d "$work_dir_arg" ]] \
    || { print -u2 -r -- "round-outcome.zsh: --work-dir is not a directory: $work_dir_arg"; exit 2; }
else
  [[ -n "$file_arg" && -z "$work_dir_arg" ]] \
    || { print -u2 -r -- "round-outcome.zsh: validate takes --file FILE (and no --work-dir)"; exit 2; }
fi

command -v jq >/dev/null 2>&1 || { print -u2 -r -- "round-outcome.zsh: jq not found on PATH"; exit 1; }

# The validator. Prints the first violation's reason, or nothing when the
# document is valid. Each check is a generator that emits a reason or nothing,
# and first() stops at the first one, so a later check may rely on the types an
# earlier one established. The verdict_file's directory is checked by the
# shell below, after :A resolution.
local -r VALIDATOR='
def isint: type == "number" and (tostring | test("^-?[0-9]+$"));
def nonblank: type == "string" and test("\\S");
def keys_exact($ks; $what):
  . as $o
  | ([$ks[] | select(. as $k | $o | has($k) | not)] | first // null) as $missing
  | ([keys[] | select(. as $k | $ks | index($k) | not)] | first // null) as $extra
  | if $missing != null then "\($what)missing key: \($missing)"
    elif $extra != null then "\($what)unlisted key: \($extra)"
    else empty end;

def decision_checks($i):
  ("open_decisions[\($i)]: ") as $at
  | if type != "object" then "\($at)not an object"
    else
      keys_exact(["id", "question", "options", "recommendation", "blocks"]; $at),
      (if (.id | nonblank) | not then "\($at)id is not a non-blank string" else empty end),
      (if (.question | nonblank) | not then "\($at)question is not a non-blank string" else empty end),
      (if (.options | type == "array" and length >= 2 and all(nonblank)) | not
         then "\($at)options is not an array of two or more non-blank strings" else empty end),
      (if (.recommendation | nonblank) | not then "\($at)recommendation is not a non-blank string"
       elif (.recommendation as $r | .options | index([$r])) == null
         then "\($at)recommendation is not one of the options" else empty end),
      (if (.blocks | nonblank) | not then "\($at)blocks is not a non-blank string" else empty end)
    end;

def checks:
  keys_exact(["schema", "round", "kind", "status", "verdict_file", "open_decisions", "notices"]; ""),
  (if .schema != "round-outcome/v1" then "schema is not round-outcome/v1" else empty end),
  (if (.round | isint and . >= 1) | not then "round is not an integer >= 1" else empty end),
  (if (.kind | IN("panel", "fix", "decide", "risk")) | not
     then "kind is not one of panel, fix, decide, risk" else empty end),
  (if (.status | IN("verdict_written", "no_verdict")) | not
     then "status is not one of verdict_written, no_verdict" else empty end),
  (if .status == "no_verdict" then
     (if .verdict_file != null then "verdict_file is not null under status no_verdict" else empty end)
   else
     (if (.verdict_file | type == "string" and startswith("/")) | not
        then "verdict_file is not an absolute path under status verdict_written"
      elif (.verdict_file | split("/") | last) != "verdict-\(.round)-\(.kind).json"
        then "verdict_file is not named verdict-\(.round)-\(.kind).json"
      else empty end)
   end),
  (if (.open_decisions | type == "array") | not then "open_decisions is not an array"
   else
     (.open_decisions | to_entries[] | .key as $i | .value | decision_checks($i)),
     ([.open_decisions[].id] | group_by(.) | map(select(length > 1)) | first // null
      | if . != null then "open_decisions: id used twice: \(.[0])" else empty end)
   end),
  (if (.notices | type == "array") | not then "notices is not an array"
   elif (.notices | all(nonblank and (test("[\\n\\r]") | not))) | not
     then "notices is not an array of one-line non-blank strings"
   else empty end);

if type != "object" then "not a JSON object" else (first(checks) // empty) end
'

# The raw input, from stdin (write) or --file (validate).
local raw="" src_dir=""
if [[ "$cmd" == write ]]; then
  raw="$(cat)"
  src_dir="${work_dir_arg:A}"
else
  [[ -f "$file_arg" && -r "$file_arg" ]] || reject "file missing or unreadable: $file_arg"
  raw="$(<"$file_arg")"
  src_dir="${file_arg:A:h}"
fi

# -s: a stream of several documents is refused, not validated as its last one.
print -r -- "$raw" | jq -se 'length == 1' >/dev/null 2>&1 \
  || reject "input is not exactly one valid JSON document"

local err
err="$(print -r -- "$raw" | jq -r "$VALIDATOR")" \
  || { print -u2 -r -- "round-outcome.zsh: validator failed"; exit 1; }
[[ -z "$err" ]] || reject "$err"

local obj_kind obj_round verdict_file
obj_kind="$(print -r -- "$raw" | jq -r '.kind')"
obj_round="$(print -r -- "$raw" | jq -r '.round')"
verdict_file="$(print -r -- "$raw" | jq -r '.verdict_file // empty')"
local name="outcome-${obj_round}-${obj_kind}.json"

# The verdict file sits beside the outcome file, in the same work-dir.
if [[ -n "$verdict_file" && "${verdict_file:A:h}" != "$src_dir" ]]; then
  reject "verdict_file is not in the work-dir ($src_dir): $verdict_file"
fi

if [[ "$cmd" == validate ]]; then
  # The file name must be the one the object would be written under.
  [[ "${file_arg:t}" == "$name" ]] \
    || reject "file name ${file_arg:t} does not match its round and kind (expected $name)"
  print -r -- "$raw" | jq -c .
  exit 0
fi

# Atomic write: a temp file in the same directory, then a rename over the target.
local target="$src_dir/$name" tmp
tmp="$(mktemp "$src_dir/.${name}.XXXXXX")" \
  || { print -u2 -r -- "round-outcome.zsh: cannot create a temp file in $src_dir"; exit 1; }
if ! print -r -- "$raw" | jq -c . > "$tmp" || ! mv -f "$tmp" "$target"; then
  rm -f "$tmp"
  print -u2 -r -- "round-outcome.zsh: could not write $target"
  exit 1
fi
print -r -- "$target"
