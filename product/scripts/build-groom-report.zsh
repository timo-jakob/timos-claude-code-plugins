#!/usr/bin/env zsh
# The backlog groomer's report: one reviewable document from what the scripts
# proved and what the judge ruled (#3784, epic #3197).
#
#   build-groom-report.zsh --evidence <evidence.json> [--open <evidence-all.json>]
#     --verdicts <dir> --rules <grooming-rules.md | none> --out <report.md>
#
# --evidence  the groom-evidence/v1 document groom-evidence.zsh wrote: the
#             issues this report sweeps.
# --open      optional: a groom-evidence/v1 document of every open issue of the
#             same repo, read only by the duplicate guard, so a duplicate of an
#             open issue the sweep left out still closes (#3821). Without it the
#             open issues are those of --evidence.
# --verdicts  a directory of backlog-judge answers: every *.json file in it is
#             one answer, {verdicts: [...]}. `proposed_rules` is not read here.
# --rules     the repo's grooming-rules/v1 file, or the word `none`.
# --out       the report, Markdown ending in a groom-report/v1 block.
#
# The report's shape, tiers and guards are ARCHITECTURE.md, *Grooming report
# contract (`groom-report/v1`)*. The charter is the one resolve-product-doc.zsh
# finds from the current directory at docs/product/charter.md. The script reads
# files only: it makes no gh call and closes nothing.
#
# Exit codes:
#   0 written; a dropped verdict is one stderr line
#   2 usage
#   3 an input it cannot read: the evidence, the open issues, a judge answer, two verdicts for
#     one number, a verdict whose facts groom-facts.zsh refuses, the rules, the
#     charter, or a missing tool
#   4 an issue left with no verdict, each named on stderr
# On 2, 3 and 4 nothing is written to --out. 0 for -h or --help.

emulate -L zsh
set -uo pipefail

local me="${0:t}" here="${0:A:h}"

help() {
  print -r -- "usage: $me --evidence <evidence.json> [--open <evidence-all.json>] --verdicts <dir> --rules <file|none> --out <report.md>"
}
usage() { help >&2; exit 2; }

local evidence="" open="" verdicts="" rules="" out=""
while (( $# > 0 )); do
  case "$1" in
    -h|--help) help; exit 0 ;;
    --evidence|--open|--verdicts|--rules|--out)
      (( $# >= 2 )) && [[ -n "$2" && "$2" != --* ]] || { print -r -- "$me: $1 needs a value" >&2; usage; }
      case "$1" in
        --evidence) evidence="$2" ;;
        --open) open="$2" ;;
        --verdicts) verdicts="$2" ;;
        --rules) rules="$2" ;;
        --out) out="$2" ;;
      esac
      shift 2 ;;
    *) print -r -- "$me: unknown argument: $1" >&2; usage ;;
  esac
done
[[ -n "$evidence" ]] || { print -r -- "$me: --evidence is required" >&2; usage; }
[[ -n "$verdicts" ]] || { print -r -- "$me: --verdicts is required" >&2; usage; }
[[ -n "$rules" ]] || { print -r -- "$me: --rules is required (a file, or none)" >&2; usage; }
[[ -n "$out" ]] || { print -r -- "$me: --out is required" >&2; usage; }
[[ -d "${out:h}" ]] || { print -r -- "$me: no such directory for --out: ${out:h}" >&2; usage; }

local work="" partial=""
trap '[[ -z "$work" ]] || rm -rf -- "$work"; [[ -z "$partial" ]] || rm -f -- "$partial"' EXIT
fail() { print -r -- "$me: $*" >&2; exit 3; }

command -v jq >/dev/null 2>&1 || fail "jq is not on PATH"
work="$(mktemp -d "${TMPDIR:-/tmp}/groom-report.XXXXXX")" || fail "cannot make a work dir"

# 1. The evidence, and the open issues the duplicate guard reads.
readonly EVIDENCE_SHAPE='length == 1 and (.[0]
  | .schema == "groom-evidence/v1"
    and (.repo | type == "string" and test("^[A-Za-z0-9._-]+/[A-Za-z0-9._-]+$"))
    and (.taken_at | type == "string" and test("^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$"))
    and (.issues | type == "array" and all(.[];
      (.number | type == "number") and (.title | type == "string") and (.fingerprint | type == "string")
      and (.labels | type == "array" and all(.[]; type == "string"))
      and (.sub_issues | type == "number")
      and (.parent == null or (.parent | (.number | type == "number") and (.state | type == "string")))
      and (.proven == null or (.proven
        | (.verdict | IN("follows-parent", "close-done", "close-duplicate", "idea-idle"))
          and (.evidence | type == "array" and all(.[]; type == "string"))))))
    and ([.issues[].number] | length == (unique | length)))'
[[ -f "$evidence" && -r "$evidence" ]] || fail "cannot read the evidence: $evidence"
jq -e -s "$EVIDENCE_SHAPE" "$evidence" >/dev/null 2>&1 || fail "not a groom-evidence/v1 document: $evidence"
if [[ -n "$open" ]]; then
  [[ -f "$open" && -r "$open" ]] || fail "cannot read the open issues: $open"
  jq -e -s "$EVIDENCE_SHAPE" "$open" >/dev/null 2>&1 || fail "not a groom-evidence/v1 document: $open"
  jq -e -n --slurpfile e "$evidence" --slurpfile o "$open" '$e[0].repo == $o[0].repo' >/dev/null 2>&1 \
    || fail "the open issues are not those of the evidence's repo: $open"
else
  open="$evidence"
fi

# 2. The judge's answers, as one verdict per line.
[[ -d "$verdicts" && -r "$verdicts" ]] || fail "cannot read the verdicts directory: $verdicts"
local judged="$work/judged.jsonl" f
: > "$judged"
for f in "$verdicts"/*.json(N); do
  jq -e -s 'length == 1 and (.[0].verdicts | type == "array" and all(.[];
    (.number | type == "number")
    and (.verdict | IN("close-done", "close-superseded", "close-duplicate", "close-not-worth-building",
      "close-no-longer-wanted", "refine", "keep"))
    and (.evidence | type == "array" and all(.[]; type == "string"))
    and (.rule | type | IN("string", "null")) and (.charter_entry | type | IN("string", "null"))
    and (.duplicate_of | type | IN("number", "null"))))' "$f" >/dev/null 2>&1 \
    || fail "not a backlog-judge answer: $f"
  jq -c '.verdicts[]' "$f" >> "$judged" || fail "cannot read $f"
done

# 3. The rules and the charter, each checked by its own validator.
# block_of <file> — the machine block: the json fence after the prose:end sentinel
block_of() {
  tr -d '\r' < "$1" | awk '
    /^<!-- [a-z-]+:prose:end -->[ \t]*$/ { after = 1; next }
    after && !done && /^[ \t]*```json[ \t]*$/ { fence = 1; next }
    fence && /^[ \t]*```[ \t]*$/ { fence = 0; done = 1 }
    fence { print }'
}
if [[ "$rules" == none ]]; then
  print -r -- '{"rules": []}' > "$work/rules.json"
else
  [[ -f "$rules" && -r "$rules" ]] || fail "cannot read the rules: $rules"
  "$here/validate-grooming-rules.zsh" "$rules" >/dev/null || fail "not a grooming-rules/v1 file: $rules"
  block_of "$rules" > "$work/rules.json"
fi
local found charter
found="$("$here/resolve-product-doc.zsh" docs/product/charter.md)" || fail "no product charter to report against"
charter="${found%$'\t'*}"
"$here/validate-charter.zsh" "$charter" >/dev/null || fail "not a charter/v1 file: $charter"
block_of "$charter" > "$work/charter.json"

# 4. The rulings: which verdict each issue ends with, and why.
readonly RULINGS='
def lc: ascii_downcase;
def is_close: startswith("close-");
def tier:
  if IN("close-done", "close-superseded", "close-duplicate") then "batch"
  elif . == "close-not-worth-building" then "rule"
  elif . == "close-no-longer-wanted" then "single"
  else "none" end;
($evidence[0]) as $e
| ($charter[0]) as $c
| ([$rules[0].rules[] | select(.status == "active") | .id]) as $active
| ([$c.values, $c.scope, $c.non_goals | .[]? | select(.status == "active") | .id]) as $entries
| ($e.issues | map({key: "\(.number)", value: .}) | from_entries) as $issues
| ([$e.issues[], $open[0].issues[]] | map({key: "\(.number)", value: true}) | from_entries) as $is_open
| ([$judged[] | select($issues["\(.number)"] == null) | .number] | unique) as $unknown
| ([$judged[] | select($issues["\(.number)"] != null)]) as $known
| ([$known | group_by(.number)[] | select(length > 1) | .[0].number]) as $twice
| ($known | map({key: "\(.number)", value: .}) | from_entries) as $ruling

# The issue a number is reported under: itself, or for a test case whose parent
# is in the evidence, that of the parent. Null in a ring of parents.
| def lead($seen):
    . as $n | $issues["\($n)"] as $i
    | if $seen | index($n) then null
      elif $i.proven.verdict == "follows-parent" and $issues["\($i.parent.number)"] != null
      then $i.parent.number | lead($seen + [$n])
      else $n end;
  ($e.issues | map({key: "\(.number)", value: (.number | lead([]))}) | from_entries) as $lead

# What was proposed for an issue: by a script when it is proven, else by the judge.
| def proposal:
    . as $i | $ruling["\($i.number)"] as $j
    | if $i.proven.verdict == "follows-parent" then
        if $i.parent.state == "closed" then {by: "script", verdict: "close-superseded", evidence: $i.proven.evidence}
        elif $j != null then $j + {by: "judge"} else null end
      elif $i.proven != null then
        {by: "script", verdict: $i.proven.verdict, evidence: $i.proven.evidence,
         duplicate_of: ([$i.proven.evidence[] | capture("duplicate of #(?<n>[0-9]+)$") | .n | tonumber] | first)}
      elif $j != null then $j + {by: "judge"}
      else null end;

# Why a proposed close may not stand, as a list of reasons.
  def refusals($i):
    (.verdict) as $v
    | if ($v | is_close) | not then [] else
      [ (if $v == "close-not-worth-building" then
           ($i.labels[] | select(lc == "epic") | "a rule never closes an epic, and it carries the label \(.)"),
           (if $i.sub_issues > 0 then "a rule never closes an epic, and it has \($i.sub_issues) sub-issues"
            else empty end),
           ($i.labels[] | select(lc | IN("bug", "type:bug"))
             | "a rule never closes a defect, and it carries the label \(.)"),
           ($i.labels[] | select(lc | test("(^|[^a-z])security([^a-z]|$)"))
             | "a rule never closes an issue that touches security, and it carries the label \(.)"),
           (if .rule == null then "it names no grooming rule" else empty end)
         else empty end),
        (if .rule != null and ((.rule | IN($active[])) | not) then "\(.rule) is not an active grooming rule"
         else empty end),
        (if $v == "close-no-longer-wanted" and .type != "enabler" then
           if .charter_entry == null then "it names no charter entry"
           elif (.charter_entry | IN($entries[])) | not then "\(.charter_entry) is not an active charter entry"
           else empty end
         else empty end),
        (if $v == "close-duplicate" then
           if .duplicate_of == null then "it names no issue that carries on"
           elif .duplicate_of == $i.number then "it names the issue itself as the one that carries on"
           elif $is_open["\(.duplicate_of)"] == null then "#\(.duplicate_of) is not an open issue in the evidence"
           else empty end
         else empty end),
        (if any(.evidence[]; test("\\S")) then empty else "it cites no evidence" end) ]
      end;
  def refuse($why):
    if $why == [] then . else
      {by, refused: true, verdict: "keep",
       evidence: (["\(.verdict) was proposed and refused: \($why | join("; "))."] + .evidence)} end;

  ([$e.issues[] | select($lead["\(.number)"] == .number) | . as $i | proposal
    | select(. != null) | refuse(refusals($i)) | {key: "\($i.number)", value: .}] | from_entries) as $first
| ([$e.issues[] | .number as $n | select($lead["\($n)"] == null or ($lead["\($n)"] == $n and $first["\($n)"] == null))
    | .number]) as $missing
# A duplicate closes only while the issue that carries on stays open.
| ($first | map_values(
    if .verdict == "close-duplicate" and (($first["\($lead["\(.duplicate_of)"])"].verdict // "") | is_close)
    then refuse(["#\(.duplicate_of), the one that carries on, is proposed for closing too"]) else . end)) as $final
| ([$e.issues[] | $lead["\(.number)"] as $l | select($l != null and $l != .number) | $l]
   | group_by(.) | map({key: "\(.[0])", value: length}) | from_entries) as $follows
| {
    unknown: $unknown, twice: $twice, missing: $missing,
    unheard: [$known[] | select($issues["\(.number)"].proven != null
      and $final["\(.number)"].by != "judge") | .number],
    follows: $follows,
    rows: [$e.issues | sort_by(.number)[] | . as $i | $final["\($i.number)"] | select(. != null)
      | { by, title: $i.title,
          item: {
            number: $i.number, fingerprint: $i.fingerprint, verdict, tier: (.verdict | tier), evidence,
            rule: (if .verdict == "close-not-worth-building" then .rule else null end),
            charter_entry: (if .verdict == "close-no-longer-wanted" and .type != "enabler"
              then .charter_entry else null end),
            duplicate_of: (if .verdict == "close-duplicate" then .duplicate_of else null end),
            facts: (if .by == "judge" and .refused != true and (.verdict | IN("keep", "refine")) then
                {schema: "groom/v1", verdict, type, evidence, rests_on, missing, estimate,
                 judged: {at: $e.taken_at, charter_version: $c.provenance.prose_sha256, by: "backlog-judge"}}
              else null end) } }]
  }'
local ruled="$work/ruled.json"
jq -n --slurpfile evidence "$evidence" --slurpfile open "$open" --slurpfile judged "$judged" \
  --slurpfile rules "$work/rules.json" --slurpfile charter "$work/charter.json" "$RULINGS" > "$ruled" || fail "could not weigh the verdicts"

local n
for n in $(jq -r '.unknown[]' "$ruled"); do
  print -r -- "$me: dropped a verdict for #$n, which is not in the evidence" >&2
done
local -a twice missing
twice=( $(jq -r '.twice[] | "#\(.)"' "$ruled") )
(( ${#twice} == 0 )) || fail "more than one verdict for ${(j:, :)twice}"
for n in $(jq -r '.unheard[]' "$ruled"); do
  print -r -- "$me: dropped the judge's verdict for #$n, which a script already proved" >&2
done
missing=( $(jq -r '.missing[]' "$ruled") )
if (( ${#missing} > 0 )); then
  for n in "${missing[@]}"; do print -r -- "$me: no verdict for #$n" >&2; done
  exit 4
fi

# 5. The facts apply will write, checked now: a block groom-facts.zsh refuses
# would stop the apply run halfway.
local facts why
local -i bad=0
while IFS=$'\t' read -r n facts; do
  print -r -- "$facts" > "$work/facts.json"
  why="$("$here/groom-facts.zsh" validate --file "$work/facts.json" 2>&1)" && continue
  print -r -- "$me: the judge's verdict for #$n does not hold: ${why//$'\n'/; }" >&2
  bad=1
done < <(jq -r '.rows[].item | select(.facts != null) | "\(.number)\t\(.facts | tojson)"' "$ruled")
(( bad == 0 )) || exit 3

# 6. The report. Titles, evidence and rule texts are anyone's words: esc turns
# their Markdown into plain text, and wrap keeps the lines within 120 columns.
readonly REPORT='
def esc:
  gsub("[\\x00-\\x20\\x7f]+"; " ")
  | gsub("(?<c>[\\\\`*_\\[\\]<>~|$@&])"; "\\\(.c)")
  | gsub("://"; "\\://") | gsub("(?<w>[Ww][Ww][Ww])\\."; "\(.w)\\.");
def width: [explode[] | if . > 65535 then 2 else 1 end] | add // 0;
# a word that opens a line may not read as a heading, a list marker or a rule
def opener:
  if test("^[-+=#:]") then "\\" + .
  elif test("^[0-9]+[.)]$") then .[:-1] + "\\" + .[-1:]
  else . end;
def wrap($head; $indent; $text):
  reduce ($text | split(" ")[] | select(. != "")) as $w ({done: [], line: $head};
    if (.line | width) + ($w | width) + 1 > 118
    then {done: (.done + [.line]), line: ($indent + ($w | opener))}
    else .line += " " + $w end)
  | .done + [.line] | join("\n");
def plural($n; $one; $many): if $n == 1 then "1 \($one)" else "\($n) \($many)" end;

($ruled[0]) as $r | ($evidence[0]) as $e | ($charter[0].provenance.prose_sha256) as $version
| def row:
    .item as $i | ($r.follows["\($i.number)"] // 0) as $f
    | ($i.evidence + (if $i.verdict == "refine" then $i.facts.missing | map("Missing: \(.)") else [] end)
        | map(select(test("\\S"))) | join("; ")) as $why
    | wrap("- [#\($i.number)](https://github.com/\($e.repo)/issues/\($i.number))"; "  ";
        (if $i.tier == "batch" then "**\($i.verdict | ltrimstr("close-"))** " else "" end)
        + (if $i.charter_entry != null then "**contradicts \($i.charter_entry | esc)** " else "" end)
        + (.title | esc)
        + (if $why == "" then "" else " — " + ($why | esc) end)
        + (if $f == 0 then "" else " (with \(plural($f; "test case"; "test cases")))" end));
  def list: if length == 0 then "None." else map(row) | join("\n") end;
  def of($v): map(select(.item.verdict == $v));

  $r.rows as $rows
| ($rows | map(select(.item.tier == "batch"))) as $proven
| ($proven | map(select(.by == "script"))) as $by_script
| ($proven | map(select(.by == "judge"))) as $by_judge
| ($rows | of("close-not-worth-building")) as $by_rule
| ($rows | of("close-no-longer-wanted")) as $unwanted
| ($rows | of("refine")) as $refine
| ($rows | of("keep")) as $keep
| ($rows | of("idea-idle")) as $ideas
| { schema: "groom-report/v1", repo: $e.repo, taken_at: $e.taken_at, charter_version: $version,
    counts: { open: ($e.issues | length), listed: ($rows | length), follows_parent: $r.follows,
      proven_closes: ($proven | length), proven_by_script: ($by_script | length),
      closes_by_rule: ($by_rule | length), no_longer_wanted: ($unwanted | length),
      refine: ($refine | length), keep: ($keep | length), ideas: ($ideas | length) } } as $block
| [ "# Backlog grooming, \($e.taken_at[:10])",
    wrap(plural($e.issues | length; "open issue"; "open issues"); "";
      "in `\($e.repo)`, judged against the charter at version `\($version[:12])`. Nothing is closed until a person"
      + " approves it. A test case whose story is open is counted with its story and not listed."),
    "## 1. Proven closes",
    "\($proven | length) to approve as one batch.",
    "### Proven by a script", ($by_script | list),
    "### Established by the judge", ($by_judge | list),
    "## 2. Closes by rule",
    "\($by_rule | length) to approve rule by rule.",
    ($by_rule | group_by(.item.rule | ltrimstr("GR-") | tonumber)[] | .[0].item.rule as $id
      | "### \($id)",
        wrap("\(length) caught by the rule:"; ""; $rules[0].rules[] | select(.id == $id) | .text | esc),
        list),
    "## 3. No longer wanted",
    "\($unwanted | length) to decide one at a time.", ($unwanted | list),
    "## 4. Refine", ($refine | list),
    "## 5. Keep", ($keep | list),
    "## Ideas to analyse or drop", ($ideas | list),
    "<!-- markdownlint-disable-next-line MD033 -->\n<details>\n<!-- markdownlint-disable-next-line MD033 -->\n"
      + "<summary>machine-readable grooming report (groom-report/v1) — generated, do not hand-edit</summary>",
    # one item a line, so the block can be read and compared
    "```json\n\($block | tojson | .[:-1]),\"items\":[\n\([$rows[].item | tojson] | join(",\n"))\n]}\n```",
    "</details>" ]
| join("\n\n")'
partial="$(mktemp "${out:h}/.groom-report.XXXXXX")" || fail "cannot write beside $out"
jq -nr --slurpfile ruled "$ruled" --slurpfile evidence "$evidence" --slurpfile rules "$work/rules.json" \
  --slurpfile charter "$work/charter.json" "$REPORT" > "$partial" || fail "could not build the report"
mv -f -- "$partial" "$out" || fail "cannot write $out"
partial=""
exit 0
