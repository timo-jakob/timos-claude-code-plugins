#!/usr/bin/env zsh
# readiness-stamp.zsh — the readiness-verdict cache (#2954, epic #2953): compute
# a story's readiness key, find which stories carry a still-valid stamp, and
# write a stamp.
#
# Why: the `story-readiness` gate is one subagent per story and nothing
# remembered its verdict, so an epic re-run gated every leaf again even when
# nothing changed. The key covers a small, declared input set; when none of
# those inputs changed, a recorded verdict answers instead. This script
# is the deterministic half: it decides hit or miss, and the skills spawn the
# gate for misses only. The contract is ARCHITECTURE.md's "Readiness stamp
# contract (`readiness-stamp/v1`)"; this header states only the mechanics.
#
# Usage (run every mode from the repository root: `check` re-runs
# size-check.zsh, which reads the plugin roster from
# `.claude-plugin/marketplace.json` there, and `key`, `check` and `write` all
# hand the current directory to the target-architecture lookup as the repo):
#   readiness-stamp.zsh key   --repo OWNER/NAME --issue N
#   readiness-stamp.zsh check --repo OWNER/NAME (--epic N | --issue N)
#   readiness-stamp.zsh write --repo OWNER/NAME --issue N --verdict-file F
#                             [--expect-key K]
#
# key   prints the key: sha256 over the compact, key-sorted JSON document
#         {gate_version, title, body, blocked_by, labels, target_architecture}
#       where title and body are normalized (CRLF -> LF, trailing whitespace
#       stripped per line, trailing blank lines dropped), blocked_by is the
#       sorted list of the issue's own native blockedBy edges (a bare number for
#       a same-repo blocker, "owner/name#N" for a foreign one), and labels is the
#       sorted label names minus `needs-refinement` and `blocked`.
#
# target_architecture is a content fingerprint of the repo's target
#       architecture (#3415), computed once per invocation before any issue is
#       read. The scripts/reference-docs/resolve-reference-doc.zsh lookup of
#       docs/architecture/target-architecture.md is run in the current
#       directory. Its exit 3 (no such file) makes target_architecture null.
#       Otherwise it is the sha256 of a manifest with one line per file,
#         <sha256 of the file's bytes>  <path>
#       the entry file first under its fixed name
#       docs/architecture/target-architecture.md, then each distinct `ref.path`
#       of an active clause in the entry file's JSON block, byte-sorted. A
#       retired clause's ref is not read. A ref path is resolved against the
#       work tree that holds the entry file; one that is absolute or has a `..`
#       segment is never opened, and it and a missing or unreadable file give
#       the line `absent  <path>`. When the JSON block cannot be parsed, the
#       manifest holds the entry file alone. The origin (own or linked) and the
#       pinned commit are not part of it, so the same bytes give the same
#       fingerprint wherever the file lives. None of these is a nonzero exit:
#       the file is not validated here, since an invalid file's bytes differ
#       from any stamped one. The one exception is a retired clause whose ref
#       page is deleted: the file is invalid and the key has not moved.
#       Any other lookup exit (1, 2, 4, 5 or 6) makes
#       key, check and write exit 3 with the lookup's stderr repeated and
#       nothing on stdout, never read as "no target architecture".
#
# definition is a seventh member, present only for an issue whose story is
#       refined from a Feature definition (#3601): one carrying `type:feature`
#       (the Feature is the issue), or one with no `type:feature`,
#       `type:enabler`, `type:bug` or `type:idea` label whose native parent in
#       the same repository carries `type:feature` (the Feature is the parent).
#       It is the `sha256` that scripts/product/feature-defined.zsh prints for
#       that Feature, read from origin/HEAD after one `git fetch --quiet origin`
#       per invocation (a failed fetch is retried once), or null when that
#       script exits 1 (the Feature is not Defined). Any other issue's key
#       document has no `definition` member, so its key is the six-member one.
#       A second failed fetch, or a check exit other than 0 or 1, makes key,
#       check and write exit 3 with nothing on stdout.
#
# protection is an eighth member, present only beside `definition` and only
#       where a protection scheme is found (#3275): the current protection-needs
#       assessment as scripts/protection/protection-requirements.zsh, run with
#       --repo set to the current directory once per invocation, prints it. Its
#       exit 0 makes the member that output's `assessment` object (`path`,
#       `prose_sha256`, `scheme_version`), so a re-assessment moves the key and
#       re-gates the story. Its exit 3 (no scheme) leaves the member out, so
#       the key is the seven-member one. Its exit 5, 6 and 7 make the member
#       the string `missing`, `stale` or `invalid`. Any other exit makes key,
#       check and write exit 3 with nothing on stdout, never read as "no
#       scheme".
#
# check reads every target with one batched GraphQL query (100 targets per
#       query; an issue's comments are paged past 100) and prints
#         {"gate_version": G,
#          "hits":   [{"issue": N, "verdict": {…}}],
#          "misses": [{"issue": N, "reason": R}]}
#       --issue N targets N; --epic N targets the open same-repo leaves below N
#       in read-sub-issues.zsh --tree. A target is a hit only when all hold, and
#       each failure is one reason, judged in this order:
#         no_stamp          no comment's first line is a readiness-stamp/v1 marker
#         untrusted_author  stamps exist, but none by a trusted author
#         malformed         the newest trusted stamp's verdict does not parse, or
#                           carries no size.inventory
#         gate_changed      the stamp's gate differs from the current gate_version
#         key_changed       the stamp's key differs from the recomputed key
#         inventory_drift   size-check.zsh re-run on verdict.size.inventory gives
#                           a different verdict or triggers than the cached
#                           size.verdict and size.triggers, or exits 2 or 3
#       Path existence is never tested. A trusted author has authorAssociation
#       OWNER, MEMBER or COLLABORATOR, or is the repository owner's Maintenance
#       App (a Bot whose login is claude-maintenance-<owner>). The newest trusted
#       stamp by creation time is the stamp; every other comment is ignored.
#
# write validates the verdict file (one JSON object with `verdict` READY or
#       NEEDS_REFINEMENT and a `size` object carrying `verdict`, `triggers` and
#       `inventory`), computes the key at write time, then edits the newest
#       trusted stamp comment in place, or creates one when none exists, and
#       deletes any older trusted stamp so one write never leaves two. Prints
#         {"issue": N, "key": K, "gate_version": G,
#          "action": "edited"|"created", "comment_id": ID}
#       --expect-key K is the opt-in race guard: K is the key the caller read
#       (from `key`) before it ran the gate. When the key computed at write time
#       differs from K, the issue changed while the gate ran, so write creates,
#       edits and deletes nothing, exits 0 and prints (a target architecture
#       that changed while the gate ran moves the key the same way)
#         {"issue": N, "key": K', "expected_key": K, "gate_version": G,
#          "action": "skipped_stale"}
#       and the next check misses and gates fresh. Without --expect-key, write
#       stamps whatever key it computes.
#
# gate_version is sha256 of the contents of this plugin's
# agents/story-readiness.md followed by skills/refine-issue/scripts/size-check.zsh,
# both resolved from this script's own path — never another installed copy. It
# is not the plugin version, which bumps on almost every PR.
#
# Seams (for tests / non-PATH installs):
#   GH_BIN               overrides the `gh` binary.
#   GIT_BIN              overrides the `git` binary (the definition's fetch).
#   FEATURE_DEFINED_BIN  overrides feature-defined.zsh (run with zsh).
#   PROTECTION_REQUIREMENTS_BIN  overrides protection-requirements.zsh (run
#                        with zsh).
#
# Exit codes:
#   0  ok — a stamp problem, a failed size re-check included, is a miss, never
#      an exit: the caller fails toward gating
#   2  usage error, or an unreadable / invalid --verdict-file
#   3  runtime error: gh, GraphQL or jq failed, an issue does not exist, the
#      sub-issue tree could not be read, a Feature's definition could not be
#      read (#3601: a second failed fetch, or feature-defined.zsh exiting other
#      than 0 or 1), the protection assessment could not be read (#3275:
#      protection-requirements.zsh exiting other than 0, 3, 5, 6 or 7), or the
#      target-architecture lookup
#      exited other than 0 or 3. Nothing on stdout.

emulate -L zsh
setopt nounset pipefail

local -r gh_bin="${GH_BIN:-gh}"
local -r git_bin="${GIT_BIN:-git}"
local -r self_dir="${0:A:h}"
local -r plugin_root="${self_dir:h:h:h}"
local -r agent_file="$plugin_root/agents/story-readiness.md"
local -r size_check="$plugin_root/skills/refine-issue/scripts/size-check.zsh"
local -r tree_reader="$self_dir/read-sub-issues.zsh"
local -r ta_lookup="$plugin_root/scripts/reference-docs/resolve-reference-doc.zsh"
local -r ta_rel="docs/architecture/target-architecture.md"
local -r feature_defined="${FEATURE_DEFINED_BIN:-$plugin_root/scripts/product/feature-defined.zsh}"
local -r protection_requirements="${PROTECTION_REQUIREMENTS_BIN:-$plugin_root/scripts/protection/protection-requirements.zsh}"
local -r marker_re='^<!-- readiness-stamp/v1 key=([0-9a-f]{64}) gate=([0-9a-f]{64}) at=([^ ]+) -->$'

_usage() { print -u2 -r -- "readiness-stamp.zsh: $*"; exit 2; }
_fail()  { print -u2 -r -- "readiness-stamp.zsh: $*"; exit 3; }

_sha256() {   # stdin -> hex digest
  if command -v shasum >/dev/null 2>&1; then
    shasum -a 256 | awk '{print $1}'
  else
    sha256sum | awk '{print $1}'
  fi
}

# ---- arguments --------------------------------------------------------------

(( $# > 0 )) || _usage "a mode is required: key | check | write"
local mode="$1"; shift
case "$mode" in
  key|check|write) ;;
  -h|--help)
    print -u2 -r -- "usage: readiness-stamp.zsh key --repo R --issue N | check --repo R (--epic N | --issue N) | write --repo R --issue N --verdict-file F [--expect-key K]"
    exit 0 ;;
  *) _usage "unknown mode: $mode (expected key, check or write)" ;;
esac

local repo="" issue="" epic="" verdict_file="" expect_key=""
while (( $# > 0 )); do
  case "$1" in
    --repo|--issue|--epic|--verdict-file|--expect-key)
      (( $# >= 2 )) && [[ -n "$2" && "$2" != --* ]] || _usage "$1 needs a value"
      case "$1" in
        --repo) repo="$2" ;;
        --issue) issue="$2" ;;
        --epic) epic="$2" ;;
        --verdict-file) verdict_file="$2" ;;
        --expect-key) expect_key="$2" ;;
      esac
      shift 2 ;;
    *) _usage "unknown arg: $1" ;;
  esac
done

[[ -n "$repo" ]] || _usage "--repo OWNER/NAME is required"
[[ "$repo" == ?*/?* && "$repo" != */*/* ]] || _usage "--repo must be OWNER/NAME: $repo"
local -r owner="${repo%%/*}" name="${repo#*/}"

case "$mode" in
  key|write)
    [[ -z "$epic" ]] || _usage "--epic is only valid with check"
    [[ -n "$issue" ]] || _usage "--issue N is required" ;;
  check)
    [[ -n "$issue" || -n "$epic" ]] || _usage "one of --epic N or --issue N is required"
    [[ -z "$issue" || -z "$epic" ]] || _usage "--epic and --issue are mutually exclusive" ;;
esac
[[ -z "$issue" || "$issue" == <-> ]] || _usage "--issue must be numeric: $issue"
[[ -z "$epic" || "$epic" == <-> ]] || _usage "--epic must be numeric: $epic"
if [[ "$mode" == write ]]; then
  [[ -n "$verdict_file" ]] || _usage "--verdict-file F is required"
  [[ -z "$expect_key" || "$expect_key" =~ '^[0-9a-f]{64}$' ]] \
    || _usage "--expect-key must be a 64-character lowercase hex key: $expect_key"
elif [[ -n "$verdict_file" ]]; then
  _usage "--verdict-file is only valid with write"
elif [[ -n "$expect_key" ]]; then
  _usage "--expect-key is only valid with write"
fi

command -v jq >/dev/null 2>&1 || _fail "jq not found on PATH"
[[ -r "$agent_file" && -r "$size_check" ]] \
  || _fail "gate files not found under $plugin_root (agents/story-readiness.md, skills/refine-issue/scripts/size-check.zsh)"

local -r gate_version="$(cat -- "$agent_file" "$size_check" | _sha256)"
[[ "$gate_version" =~ '^[0-9a-f]{64}$' ]] || _fail "could not hash the gate files"

# ---- the target-architecture fingerprint (#3415) ----------------------------

# The JSON block of the entry file $1: the first ```json fence after the prose
# end sentinel, up to its closing fence. Prints nothing when there is none.
_ta_block() {
  setopt local_options extended_glob   # the `#` in the trim below
  local -a lines
  lines=( "${(@f)$(tr -d '\r' < "$1")}" )
  local -i i n=${#lines} after=0 open=0
  local line
  for (( i = 1; i <= n; i++ )); do
    line="${${lines[i]##[[:space:]]#}%%[[:space:]]#}"
    if (( after == 0 )); then
      [[ "$line" == '<!-- target-architecture:prose:end -->' ]] && after=1
    elif (( open == 0 )); then
      [[ "$line" == '```json' ]] && open=i
    elif [[ "$line" == '```' ]]; then
      print -rl -- "${(@)lines[open+1,i-1]}"
      return 0
    fi
  done
}

# Prints the fingerprint, or `null` when the repo has no target architecture.
_ta_fingerprint() {
  [[ -r "$ta_lookup" ]] || _fail "the target-architecture lookup is missing: $ta_lookup"
  local LC_ALL=C
  local hit err_file
  err_file="$(mktemp "${TMPDIR:-/tmp}/readiness-stamp-ta.XXXXXX")" || _fail "mktemp failed"
  local -i rc=0
  hit="$(zsh "$ta_lookup" "$ta_rel" 2>"$err_file")" || rc=$?
  if (( rc == 3 )); then rm -f -- "$err_file"; print -r -- null; return 0; fi
  if (( rc != 0 )); then
    [[ -s "$err_file" ]] && cat -- "$err_file" >&2
    rm -f -- "$err_file"
    _fail "the target-architecture lookup of $ta_rel failed (exit $rc)"
  fi
  rm -f -- "$err_file"
  local entry
  entry="$(jq -er '.path | select(type == "string" and . != "")' <<<"$hit" 2>/dev/null)" \
    || _fail "the target-architecture lookup gave no path: $hit"
  [[ -f "$entry" && -r "$entry" ]] || _fail "cannot read the target architecture: $entry"
  local root
  root="$(git -C "${entry:h}" rev-parse --show-toplevel 2>/dev/null)" || root=""
  [[ -n "$root" ]] || root="$PWD"
  local -a manifest refs
  manifest=( "$(_sha256 < "$entry")  $ta_rel" )
  local block
  block="$(_ta_block "$entry")"
  if [[ -n "$block" ]] && print -r -- "$block" | jq -e 'type == "object"' >/dev/null 2>&1; then
    refs=( ${(0)"$(print -r -- "$block" | jq -j '
      (.clauses // []) | if type == "array" then .[] else empty end
      | select(type == "object" and .status == "active" and (.ref | type == "object"))
      | .ref.path | select(type == "string" and . != "") | gsub("\u0000"; ""), "\u0000"')"} )
    local p
    for p in ${(ou)refs}; do
      if [[ "$p" == /* || "/$p/" == */../* ]] || [[ ! -f "$root/$p" || ! -r "$root/$p" ]]; then
        manifest+=( "absent  $p" )
      else
        manifest+=( "$(_sha256 < "$root/$p")  $p" )
      fi
    done
  fi
  print -rl -- "${manifest[@]}" | _sha256
}

local ta_fp
ta_fp="$(_ta_fingerprint)" || exit 3
[[ "$ta_fp" == null || "$ta_fp" =~ '^[0-9a-f]{64}$' ]] || _fail "could not fingerprint the target architecture"
local -r target_architecture="$ta_fp"

# ---- reading issues ---------------------------------------------------------

# The fields every mode reads, per issue. Labels and blockedBy take the first
# 100, the reader convention (read-dependencies.zsh); comments are paged.
local -r issue_fields='number title body
  labels(first:100){nodes{name}}
  blockedBy(first:100){nodes{number repository{nameWithOwner}}}
  parent{number repository{nameWithOwner} labels(first:100){nodes{name}}}
  comments(first:100){pageInfo{hasNextPage endCursor}
    nodes{databaseId body createdAt authorAssociation author{__typename login}}}'

# Read issues $@ into one JSON array of issue objects (comments fully paged),
# in argument order. Fails the run (exit 3) on any gh / GraphQL error or a
# missing issue.
_read_issues() {
  local -a nums=("$@") chunk
  local all='[]' raw q n node
  while (( ${#nums} > 0 )); do
    chunk=("${(@)nums[1,100]}")
    nums=("${(@)nums[101,-1]}")
    q='query($owner:String!,$name:String!){repository(owner:$owner,name:$name){'
    for n in "${chunk[@]}"; do
      q+=" i$n: issue(number:$n){ $issue_fields }"
    done
    q+='}}'
    raw=$("$gh_bin" api graphql -f query="$q" -f owner="$owner" -f name="$name" 2>/dev/null) \
      || _fail "gh api graphql failed reading issues ${chunk[*]}"
    for n in "${chunk[@]}"; do
      node=$(print -r -- "$raw" | jq -ce --arg a "i$n" \
        'if (.errors // null) != null then error("graphql") else .data.repository[$a] end
         | if type == "object" then . else error("missing") end' 2>/dev/null) \
        || _fail "issue #$n could not be read (missing, or a GraphQL error)"
      node=$(_page_comments "$n" "$node") || exit 3
      all=$(jq -c --argjson x "$node" '. + [$x]' <<<"$all") || _fail "jq failed"
    done
  done
  print -r -- "$all"
}

# Follow issue $1's comment pages past the first 100; prints the node with every
# comment in .comments.nodes.
_page_comments() {   # $1 = number, $2 = node JSON
  local node="$2" more cursor raw page
  more=$(jq -r '.comments.pageInfo.hasNextPage' <<<"$node") || _fail "jq failed"
  cursor=$(jq -r '.comments.pageInfo.endCursor // ""' <<<"$node") || _fail "jq failed"
  while [[ "$more" == true ]]; do
    raw=$("$gh_bin" api graphql -f query='query($owner:String!,$name:String!,$num:Int!,$after:String!){
        repository(owner:$owner,name:$name){issue(number:$num){
          comments(first:100,after:$after){pageInfo{hasNextPage endCursor}
            nodes{databaseId body createdAt authorAssociation author{__typename login}}}}}}' \
      -f owner="$owner" -f name="$name" -F num="$1" -f after="$cursor" 2>/dev/null) \
      || _fail "gh api graphql failed paging comments of #$1"
    page=$(jq -ce '.data.repository.issue.comments | select(type == "object")' <<<"$raw" 2>/dev/null) \
      || _fail "comment page of #$1 could not be read"
    node=$(jq -c --argjson p "$page" '.comments.nodes += $p.nodes' <<<"$node") || _fail "jq failed"
    more=$(jq -r '.pageInfo.hasNextPage' <<<"$page")
    cursor=$(jq -r '.pageInfo.endCursor // ""' <<<"$page")
  done
  print -r -- "$node"
}

# ---- the Feature definition (#3601) ------------------------------------------

# The Feature whose definition an issue node is refined from, or `null`: the
# issue itself when it carries `type:feature`; else, when it carries none of
# `type:enabler`, `type:bug` and `type:idea`, its same-repo native parent when
# that carries `type:feature`. A jq expression over one node.
local -r feature_jq='[.labels.nodes[]?.name] as $own
  | if ($own | index("type:feature")) != null then .number
    elif ($own | index("type:enabler")) != null or ($own | index("type:bug")) != null
         or ($own | index("type:idea")) != null then null
    elif (.parent | type) == "object"
         and ((.parent.repository.nameWithOwner // "") | ascii_downcase) == ($repo | ascii_downcase)
         and ([.parent.labels.nodes[]?.name] | index("type:feature")) != null then .parent.number
    else null end'

typeset -A def_cache
local -i fetched=0

# Load Feature $1's `definition` member into def_cache: its Defined sha256, or
# `null` when the Feature is not Defined. The first load fetches origin,
# retrying a failed fetch once. Run it in the main shell (_prime_definitions),
# so the fetch and the result are shared by every key the invocation computes.
_load_definition() {
  local f="$1"
  [[ -n "${def_cache[$f]:-}" ]] && return 0
  if (( ! fetched )); then
    "$git_bin" -C "$PWD" fetch --quiet origin >/dev/null 2>&1 \
      || "$git_bin" -C "$PWD" fetch --quiet origin >/dev/null 2>&1 \
      || _fail "git fetch origin failed twice; the definition of Feature #$f cannot be read"
    fetched=1
  fi
  [[ -r "$feature_defined" ]] || _fail "the Defined check is missing: $feature_defined"
  local out err_file v
  err_file="$(mktemp "${TMPDIR:-/tmp}/readiness-stamp-def.XXXXXX")" || _fail "mktemp failed"
  local -i rc=0
  out="$(zsh "$feature_defined" --repo-dir "$PWD" --issue "$f" 2>"$err_file")" || rc=$?
  case $rc in
    0) v="$(jq -er '.sha256 | select(type == "string" and test("^[0-9a-f]{64}$"))' <<<"$out" 2>/dev/null)" \
         || { rm -f -- "$err_file"; _fail "the Defined check of Feature #$f printed no sha256: $out"; } ;;
    1) v=null ;;
    *) [[ -s "$err_file" ]] && cat -- "$err_file" >&2
       rm -f -- "$err_file"
       _fail "the Defined check of Feature #$f failed (exit $rc)" ;;
  esac
  rm -f -- "$err_file"
  def_cache[$f]="$v"
}

# ---- the protection assessment (#3275) ---------------------------------------

# The `protection` member, loaded once per invocation by _load_protection:
# `absent` until loaded and when no scheme is found, else the compact JSON value
# of the member.
local protection_member=""

_load_protection() {
  [[ -n "$protection_member" ]] && return 0
  [[ -r "$protection_requirements" ]] || _fail "the protection requirements script is missing: $protection_requirements"
  local out err_file
  err_file="$(mktemp "${TMPDIR:-/tmp}/readiness-stamp-prot.XXXXXX")" || _fail "mktemp failed"
  local -i rc=0
  out="$(zsh "$protection_requirements" --repo "$PWD" 2>"$err_file")" || rc=$?
  case $rc in
    0) protection_member="$(jq -ce '.assessment | select(type == "object" and (.prose_sha256 | type) == "string")' \
         <<<"$out" 2>/dev/null)" \
         || { rm -f -- "$err_file"; protection_member=""; _fail "protection-requirements.zsh printed no assessment: $out"; } ;;
    3) protection_member=absent ;;
    5) protection_member='"missing"' ;;
    6) protection_member='"stale"' ;;
    7) protection_member='"invalid"' ;;
    *) [[ -s "$err_file" ]] && cat -- "$err_file" >&2
       rm -f -- "$err_file"
       _fail "the protection assessment could not be read (protection-requirements.zsh exit $rc)" ;;
  esac
  rm -f -- "$err_file"
}

# Load the definition of every Feature the issue nodes in JSON array $1 are
# refined from, and the protection member when any node has one.
_prime_definitions() {
  local f
  for f in ${(f)"$(jq -r --arg repo "$repo" ".[] | $feature_jq" <<<"$1")"}; do
    [[ "$f" == null ]] && continue
    _load_definition "$f"
    _load_protection
  done
}

# The key of one issue node (arg $1), its definition member included.
_node_key() {
  local node="$1" f def="" prot=""
  f="$(jq -r --arg repo "$repo" "$feature_jq" <<<"$node")" || _fail "jq failed"
  if [[ "$f" != null ]]; then
    _load_definition "$f"
    def="${def_cache[$f]}"
    _load_protection
    [[ "$protection_member" == absent ]] || prot="$protection_member"
  fi
  _key_of "$def" "$prot" <<<"$node" || _fail "could not compute the key"
}

# The key of one issue node (stdin); $1 is the definition member: empty for
# none, `null`, or a sha256; $2 the protection member: empty for none, else its
# compact JSON value.
_key_of() {
  jq -cS --arg g "$gate_version" --arg repo "$repo" --arg ta "$target_architecture" --arg def "${1:-}" \
    --arg prot "${2:-}" '
    def norm: gsub("\r\n"; "\n") | split("\n") | map(sub("\\s+$"; ""))
              | until(length == 0 or .[-1] != ""; .[:-1]) | join("\n");
    { gate_version: $g,
      title: ((.title // "") | norm),
      body:  ((.body // "")  | norm),
      blocked_by: ([.blockedBy.nodes[]
                    | if (.repository.nameWithOwner | ascii_downcase) == ($repo | ascii_downcase)
                      then .number
                      else "\(.repository.nameWithOwner)#\(.number)" end] | sort),
      labels: ([.labels.nodes[].name | select(. != "needs-refinement" and . != "blocked")] | sort),
      target_architecture: (if $ta == "null" then null else $ta end) }
    + (if $def == "" then {} elif $def == "null" then {definition: null} else {definition: $def} end)
    + (if $prot == "" then {} else {protection: ($prot | fromjson)} end)' \
    | _sha256
}

# The stamp comments of one issue node (stdin) as a JSON array, oldest first:
# {id, created, trusted, body}. A stamp is a comment whose first line is a full
# marker, so a comment that merely quotes one is never edited or deleted.
_stamps_of() {
  jq -c --arg owner "$owner" --arg re "$marker_re" '
    [.comments.nodes[]
     | select((.body // "") | split("\n")[0] | sub("\r$"; "") | test($re))
     | { id: .databaseId, created: .createdAt, body: .body,
         trusted: ((.authorAssociation // "" | IN("OWNER", "MEMBER", "COLLABORATOR"))
                   or ((.author.__typename // "") == "Bot"
                       and ((.author.login // "") | ascii_downcase | sub("\\[bot\\]$"; ""))
                           == "claude-maintenance-" + ($owner | ascii_downcase))) }]
    | sort_by(.created)'
}

# Parse a stamp body (stdin): {key, gate, verdict} or a jq error when malformed.
_parse_stamp() {
  jq -Rsce --arg re "$marker_re" '
    (split("\n") | map(sub("\r$"; ""))) as $lines
    | ($lines[0] | [match($re).captures[].string]) as $c
    | ([$lines | to_entries[] | select(.key > 0 and .value == "```json")] | first
       // error("no json fence")).key as $open
    | ([$lines | to_entries[] | select(.key > $open and .value == "```")] | first
       // error("unclosed fence")).key as $close
    | ($lines[($open + 1):$close] | join("\n") | fromjson) as $v
    | if ($v | type) == "object"
         and ($v.verdict | IN("READY", "NEEDS_REFINEMENT"))
         and ($v.size | type) == "object"
         and ($v.size.verdict | type) == "string"
         and ($v.size.triggers | type) == "array"
         and ($v.size.inventory | type) == "array"
      then {key: $c[0], gate: $c[1], verdict: $v}
      else error("verdict shape") end'
}

# Judge one issue node (arg $1): prints a hit or a miss object.
_judge() {
  local node="$1" n stamps stamp parsed fresh_key cached size_out size_rc inv
  n=$(jq -r '.number' <<<"$node")
  stamps=$(_stamps_of <<<"$node") || _fail "jq failed on #$n"
  _miss() { jq -cn --argjson n "$n" --arg r "$1" '{issue: $n, reason: $r}'; }
  if [[ "$(jq 'length' <<<"$stamps")" == 0 ]]; then _miss no_stamp; return; fi
  stamp=$(jq -c '[.[] | select(.trusted)] | last' <<<"$stamps")
  if [[ "$stamp" == null ]]; then _miss untrusted_author; return; fi
  parsed=$(jq -r '.body' <<<"$stamp" | _parse_stamp 2>/dev/null) || { _miss malformed; return; }
  if [[ "$(jq -r '.gate' <<<"$parsed")" != "$gate_version" ]]; then _miss gate_changed; return; fi
  fresh_key=$(_node_key "$node") || exit 3
  if [[ "$(jq -r '.key' <<<"$parsed")" != "$fresh_key" ]]; then _miss key_changed; return; fi
  inv=$(jq -c '{files: .verdict.size.inventory}' <<<"$parsed")
  size_out=$(print -r -- "$inv" | zsh "$size_check" 2>/dev/null)
  size_rc=$?
  if (( size_rc != 0 && size_rc != 1 )); then _miss inventory_drift; return; fi
  if ! jq -en --argjson c "$parsed" --argjson f "$size_out" '
        ($f.verdict == $c.verdict.size.verdict)
        and (($f.triggers // []) | sort) == ($c.verdict.size.triggers | sort)' >/dev/null 2>&1; then
    _miss inventory_drift; return
  fi
  jq -c --argjson n "$n" '{issue: $n, verdict: .verdict}' <<<"$parsed"
}

# ---- modes ------------------------------------------------------------------

case "$mode" in
  key)
    local one
    one=$(_read_issues "$issue") || exit 3
    _prime_definitions "$one"
    _node_key "$(jq -c '.[0]' <<<"$one")" || exit 3
    exit 0 ;;

  check)
    local -a targets
    if [[ -n "$epic" ]]; then
      local tree
      tree=$(GH_BIN="$gh_bin" zsh "$tree_reader" --repo "$repo" --tree "$epic" 2>/dev/null) \
        || _fail "read-sub-issues.zsh --tree $epic failed"
      jq -e '[.nodes[] | select(.kind == "read_failed")] | length == 0' <<<"$tree" >/dev/null 2>&1 \
        || _fail "the sub-issue tree of #$epic has unreadable nodes"
      targets=(${(f)"$(jq -r --arg repo "$repo" '.nodes[]
        | select(.depth > 0 and .kind == "leaf" and .open
                 and (.repo | ascii_downcase) == ($repo | ascii_downcase)) | .number' <<<"$tree")"})
    else
      targets=("$issue")
    fi
    local hits='[]' misses='[]' nodes res
    if (( ${#targets} > 0 )); then
      nodes=$(_read_issues "${targets[@]}") || exit 3
      _prime_definitions "$nodes"
      local i count
      count=$(jq 'length' <<<"$nodes")
      for (( i = 0; i < count; i++ )); do
        res=$(_judge "$(jq -c ".[$i]" <<<"$nodes")") || exit 3
        if jq -e 'has("reason")' <<<"$res" >/dev/null; then
          misses=$(jq -c --argjson r "$res" '. + [$r]' <<<"$misses")
        else
          hits=$(jq -c --argjson r "$res" '. + [$r]' <<<"$hits")
        fi
      done
    fi
    jq -cn --arg g "$gate_version" --argjson h "$hits" --argjson m "$misses" \
      '{gate_version: $g, hits: $h, misses: $m}'
    exit 0 ;;

  write)
    [[ -f "$verdict_file" && -r "$verdict_file" ]] || _usage "cannot read --verdict-file $verdict_file"
    local verdict
    verdict=$(jq -cse 'if length != 1 then error("not one document") else .[0] end
      | if type == "object"
           and (.verdict | IN("READY", "NEEDS_REFINEMENT"))
           and (.size | type) == "object"
           and (.size.verdict | type) == "string"
           and (.size.triggers | type) == "array"
           and (.size.inventory | type) == "array"
        then . else error("shape") end' -- "$verdict_file" 2>/dev/null) \
      || _usage "--verdict-file is not a story-readiness verdict with size.verdict, size.triggers and size.inventory: $verdict_file"
    local node key stamps body at keep id
    node=$(_read_issues "$issue") || exit 3
    _prime_definitions "$node"
    node=$(jq -c '.[0]' <<<"$node") || _fail "jq failed"
    key=$(_node_key "$node") || exit 3
    if [[ -n "$expect_key" && "$key" != "$expect_key" ]]; then
      jq -cn --argjson n "$issue" --arg k "$key" --arg e "$expect_key" --arg g "$gate_version" \
        '{issue: $n, key: $k, expected_key: $e, gate_version: $g, action: "skipped_stale"}'
      exit 0
    fi
    stamps=$(_stamps_of <<<"$node") || _fail "jq failed on #$issue"
    at=$(date -u +%Y-%m-%dT%H:%M:%SZ)
    body=$(jq -rn --arg k "$key" --arg g "$gate_version" --arg at "$at" --argjson v "$verdict" '
      "<!-- readiness-stamp/v1 key=\($k) gate=\($g) at=\($at) -->\n"
      + "<details>\n<summary>readiness verdict: \($v.verdict) (readiness-stamp/v1)</summary>\n\n"
      + "```json\n\($v | tojson)\n```\n\n</details>"')
    keep=$(jq -r '[.[] | select(.trusted)] | last | .id // empty' <<<"$stamps")
    local action
    if [[ -n "$keep" ]]; then
      jq -n --arg b "$body" '{body: $b}' \
        | "$gh_bin" api -X PATCH "repos/$repo/issues/comments/$keep" --input - >/dev/null 2>&1 \
        || _fail "editing stamp comment $keep on #$issue failed"
      id="$keep" action=edited
    else
      id=$(jq -n --arg b "$body" '{body: $b}' \
        | "$gh_bin" api -X POST "repos/$repo/issues/$issue/comments" --input - 2>/dev/null \
        | jq -er '.id') || _fail "creating a stamp comment on #$issue failed"
      action=created
    fi
    local old
    for old in ${(f)"$(jq -r --arg k "$keep" '.[] | select(.trusted and (.id | tostring) != $k) | .id' <<<"$stamps")"}; do
      "$gh_bin" api -X DELETE "repos/$repo/issues/comments/$old" >/dev/null 2>&1 \
        || _fail "deleting the older stamp comment $old on #$issue failed"
    done
    jq -cn --argjson n "$issue" --arg k "$key" --arg g "$gate_version" --arg a "$action" --arg id "$id" \
      '{issue: $n, key: $k, gate_version: $g, action: $a, comment_id: ($id | tonumber)}'
    exit 0 ;;
esac
