#!/usr/bin/env zsh
# validate-author-verdict.zsh — check the verdict quality:acceptance-author
# wrote into a requirements bundle (#3833, child 3 of epic #3830).
#
# The agent has no shell, so nothing it writes is trusted until this script
# has read it: the verdict's shape, every test against the bundle's
# acceptance-test plan, and every file the verdict names against what is in
# the bundle. ARCHITECTURE.md (*Acceptance author verdict
# (`acceptance-author/v1`)*) states the contract; this script is its checker.
#
# Usage:
#   validate-author-verdict.zsh <bundle>
#
#   <bundle> is a directory build-bundle.zsh built. The script reads
#   <bundle>/bundle.json (the plan), <bundle>/out/verdict.json (the verdict),
#   the files under <bundle>/out/ and <bundle>/acceptance/, and whether
#   <bundle>/dispute.json exists. It writes nothing.
#
# Exit codes:
#   0  valid; stdout `acceptance-author: valid: <verdict>`
#   1  invalid; one stderr line per finding, `acceptance-author: <rule>: <detail>`,
#      with the rules schema, missing-field, unplanned-test, uncovered-case,
#      wrong-dir, no-dispute and file-missing
#   2  usage: no bundle, more than one argument, a bundle that is no directory
#   3  runtime: jq missing, a bundle.json that is missing or not
#      requirements-bundle/v1, a dispute.json that is not acceptance-dispute/v1
#   On every exit but 0 nothing is printed on stdout.

emulate -L zsh
set -uo pipefail
setopt extendedglob

me="acceptance-author"

usage() {
  print -u2 "usage: validate-author-verdict.zsh <bundle>"
  exit 2
}

die() { print -u2 -r -- "$me: $2"; exit "$1" }

(( $# == 1 )) || usage
[[ "$1" != -* ]] || usage
[[ -d "$1" ]] || { print -u2 -r -- "$me: not a directory: $1"; usage; }
local bundle="${1:A}"

command -v jq >/dev/null 2>&1 || die 3 "jq not found on PATH"

local bj="$bundle/bundle.json"
[[ -f "$bj" && -r "$bj" ]] || die 3 "cannot read: $bj"
jq -es 'length == 1 and (.[0] | type == "object" and .schema == "requirements-bundle/v1" and (.plan | type == "array"))' \
  -- "$bj" >/dev/null 2>&1 || die 3 "not a requirements-bundle/v1 document: $bj"

# The disputed test, when the bundle carries a dispute: a corrected verdict may
# rewrite it whatever case it was written for, and may remove it only on a
# wrong dispute.
local disputed="" kind="" has_dispute=false
if [[ -e "$bundle/dispute.json" ]]; then
  jq -es 'length == 1 and (.[0] | type == "object" and .schema == "acceptance-dispute/v1")' \
    -- "$bundle/dispute.json" >/dev/null 2>&1 || die 3 "not an acceptance-dispute/v1 document: $bundle/dispute.json"
  has_dispute=true
  disputed="$(jq -r '.test // "" | if type == "string" then . else "" end' -- "$bundle/dispute.json")"
  kind="$(jq -r '.kind // "" | if type == "string" then . else "" end' -- "$bundle/dispute.json")"
fi

# listing <dir>: every regular file under it, relative to it, as a JSON array.
listing() {
  local d="$1" f
  local -a rel
  if [[ -d "$d" ]]; then
    for f in "$d"/**/*(DN.); do
      rel+=("${f#$d/}")
    done
  fi
  if (( ${#rel} )); then
    print -rN -- "${rel[@]}" | jq -Rs 'split("\u0000") | .[:-1]'
  else
    print -r -- '[]'
  fi
}
local out_files acc_files
out_files="$(listing "$bundle/out")"
acc_files="$(listing "$bundle/acceptance")"

local vf="$bundle/out/verdict.json"
if [[ ! -f "$vf" || ! -r "$vf" ]]; then
  print -u2 -r -- "$me: schema: no verdict at out/verdict.json"
  exit 1
fi

local findings
findings="$(jq -rs --slurpfile b "$bj" --argjson outs "$out_files" --argjson accs "$acc_files" \
  --arg disputed "$disputed" --arg kind "$kind" --argjson has_dispute "$has_dispute" '
  def strs: type == "array" and all(.[]; type == "string");
  def nonempty: type == "string" and (gsub("\\s"; "") | length > 0);
  def safe: type == "string" and startswith("tests/acceptance/")
    and (test("[\\x00-\\x1f\\x7f]") | not)
    and (split("/") | all(.[]; . != "" and . != "." and . != ".."))
    and . != "tests/acceptance/SEALED.json";
  def under($dir): startswith($dir + "/");
  def rel: ltrimstr("tests/acceptance/");
  ($b[0].plan) as $plan
  | ($plan | map(.id)) as $ids
  | if length != 1 or (.[0] | type != "object") then "schema: out/verdict.json is not one JSON object"
    else .[0] as $v
    | ($v.tests // []) as $tests | ($v.removed // []) as $removed | ($v.helpers // [])
      as $helpers | ($v.questions // []) as $questions | ($v.reason // "") as $reason
    | if $v.schema != "acceptance-author/v1" then "schema: schema is not acceptance-author/v1"
      elif ($v.verdict | IN("written", "unclear", "corrected", "stands") | not) then
        "schema: verdict is not written, unclear, corrected or stands"
      elif ($tests | type != "array" or (all(.[]; type == "object") | not)) then
        "schema: tests is not an array of objects"
      elif ($removed | strs | not) then "schema: removed is not an array of strings"
      elif ($helpers | strs | not) then "schema: helpers is not an array of strings"
      elif ($questions | strs | not) then "schema: questions is not an array of strings"
      elif ($reason | type != "string") then "schema: reason is not a string"
      elif ($v.verdict | IN("unclear", "stands")) and (($tests + $removed + $helpers) | length > 0) then
        "schema: \(if $v.verdict == "unclear" then "an" else "a" end) \($v.verdict) verdict writes and removes no test"
      else
        [ # what each verdict needs
          (if ($v.verdict | IN("written", "corrected")) and (($tests + $removed) | length == 0) then
             "missing-field: a \($v.verdict) verdict needs tests or removed" else empty end),
          (if $v.verdict == "unclear" and (any($questions[]; nonempty) | not) then
             "missing-field: an unclear verdict needs questions" else empty end),
          (if $v.verdict == "stands" and ($reason | nonempty | not) then
             "missing-field: a stands verdict needs a reason" else empty end),
          (if $v.verdict == "corrected" and $disputed != ""
              and ((($tests | map(.path)) + (if $kind == "defect" then [] else $removed end))
                   | index($disputed)) == null then
             "missing-field: a corrected verdict \(if $kind == "defect" then "on a defect dispute rewrites"
               else "rewrites or removes" end) the disputed test \($disputed)" else empty end),
          (if ($v.verdict | IN("corrected", "stands")) and ($has_dispute | not) then
             "no-dispute: a \($v.verdict) verdict needs a dispute in the bundle" else empty end),
          # each test entry
          ($tests | to_entries[] | .key as $i | .value as $t
           | (["path", "test_case", "criterion"][] as $k
              | if ($t[$k] | nonempty) then empty else "missing-field: tests[\($i)].\($k)" end),
             (if ($t.path | nonempty) and ($t.test_case | nonempty) then
                ($t.path) as $p
                | ($v.verdict == "corrected" and $disputed != "" and $p == $disputed) as $own
                | if ($p | safe | not) then "wrong-dir: \($p) is no path under tests/acceptance/"
                  elif $own then empty
                  elif ($ids | index($t.test_case)) == null then
                    "unplanned-test: \($p) is for \($t.test_case), which is no planned test case"
                  elif ([$plan[] | select(.id == $t.test_case) | .dir] | any(. as $d | $p | under($d)) | not) then
                    "wrong-dir: \($p) is not in \([$plan[] | select(.id == $t.test_case) | .dir] | join(" or "))"
                  else empty end
              else empty end)),
          # a test at an existing path, or at a path the verdict also removes
          ($tests[] | .path | select(nonempty and safe)
           | select(($v.verdict == "corrected" and $disputed != "" and . == $disputed) | not)
           | select(rel as $r | $accs | index($r) != null)
           | "unplanned-test: \(.) is an existing acceptance test, which only a corrected verdict rewrites, the disputed one"),
          ($tests[] | .path | select(nonempty) | select(. as $p | $removed | index($p) != null)
           | "unplanned-test: \(.) is in both tests and removed"),
          # helpers and removed paths
          ($helpers[] | select(safe | not) | "wrong-dir: helper \(.) is no path under tests/acceptance/"),
          ($helpers[] | select(safe) | select(. as $h | any($plan[]; .dir as $d | $h | under($d)))
           | "wrong-dir: helper \(.) is inside a surface directory"),
          ($helpers[] | select(safe) | select(rel as $r | $accs | index($r) != null)
           | "unplanned-test: helper \(.) is an existing acceptance file, which no verdict rewrites"),
          ($removed[] | select(safe | not) | "wrong-dir: removed \(.) is no path under tests/acceptance/"),
          # the files the verdict names, against the bundle
          (($tests | map(.path | select(nonempty and safe))) + ($helpers | map(select(safe)))
           | .[] | select(rel as $r | $outs | index($r) == null)
           | "file-missing: \(.) is not in out/"),
          ($removed[] | select(safe) | select(rel as $r | $accs | index($r) == null)
           | "file-missing: removed \(.) is not in the existing acceptance tests"),
          # every file in out/ is a test or a helper the verdict names
          (( ($tests | map(.path | select(type == "string") | rel)) + ($helpers | map(rel)) + ["verdict.json"] )
           as $named | $outs[] | select(. as $o | $named | index($o) == null)
           | "unplanned-test: out/\(.) is named by no test or helper"),
          # a written verdict covers every planned test case
          (if $v.verdict == "written" then
             $ids[] | select(. as $id | [$tests[] | select(.test_case == $id)] | length == 0)
             | "uncovered-case: planned test case \(.) has no test"
           else empty end)
        ] | unique | .[]
      end
    end
  ' -- "$vf" 2>/dev/null)" || {
  print -u2 -r -- "$me: schema: out/verdict.json is not JSON"
  exit 1
}

if [[ -n "$findings" ]]; then
  local line
  for line in "${(@f)findings}"; do
    print -u2 -r -- "$me: $line"
  done
  exit 1
fi
print -r -- "$me: valid: $(jq -r '.verdict' -- "$vf")"
