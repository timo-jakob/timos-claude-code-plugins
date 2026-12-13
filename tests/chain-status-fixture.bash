# shellcheck shell=bash
# chain-status-fixture.bash — the run-file fixtures and the gh stub shared by
# tests/chain-status.bats and tests/acceptance/cli/chain-status.bats (#3549).
#
# cs_setup builds, under $BATS_TEST_TMPDIR:
#   home/     a HOME whose durable directory is
#             home/.claude/resolve-issue/<slug>/, <slug> acme-widget
#   repo/     a git repository whose origin is github.com/acme/widget, the
#             directory chain-status.zsh runs in
#   stub/     the gh stub's canned answers and its call log, calls.log
# and sets CS (the script), CS_HOME, CS_REPO, CS_SLUG_DIR and CS_STUB.
#
# The gh stub answers only reads, from files in $CS_STUB:
#   api graphql … -F number=N   epic-N.json, else an issue with no sub-issues
#   issue view N                issue-N.json, else exit 1
#   pr list                     pr-list.json (default []); pr-list.fail makes it
#                               print that file's text on stderr and exit 1
#   pr checks N                 checks-N.json (default []), exit checks-N.rc
# Every call is appended to calls.log, its arguments on one line.

cs_setup() {
  local root
  root="$(cd "$BATS_TEST_DIRNAME" && git rev-parse --show-toplevel)"
  CS="$root/development/skills/chain-status/scripts/chain-status.zsh"
  CS_HOME="$BATS_TEST_TMPDIR/home"
  CS_REPO="$BATS_TEST_TMPDIR/repo"
  CS_STUB="$BATS_TEST_TMPDIR/stub"
  CS_SLUG_DIR="$CS_HOME/.claude/resolve-issue/acme-widget"
  export CS CS_HOME CS_REPO CS_STUB
  mkdir -p "$CS_HOME" "$CS_REPO" "$CS_STUB" "$CS_SLUG_DIR"
  git -C "$CS_REPO" init -q
  git -C "$CS_REPO" remote add origin https://github.com/acme/widget.git
  echo '[]' > "$CS_STUB/pr-list.json"
  cat > "$CS_STUB/gh" <<'EOF'
#!/usr/bin/env bash
d="$(cd "$(dirname "$0")" && pwd)"
{ printf '%s' "$*" | tr '\n' ' '; echo; } >> "$d/calls.log"
case "$1 $2" in
  "api graphql")
    num="" prev=""
    for a in "$@"; do
      if [ "$prev" = "-F" ]; then case "$a" in number=*) num="${a#number=}" ;; esac; fi
      prev="$a"
    done
    if [ -f "$d/epic-$num.json" ]; then cat "$d/epic-$num.json"
    else printf '{"data":{"repository":{"issue":{"number":%s,"state":"OPEN","body":"","labels":{"nodes":[]},"subIssuesSummary":{"total":0,"completed":0},"subIssues":{"nodes":[]}}}}}\n' "$num"; fi ;;
  "issue view")
    [ -f "$d/issue-$3.json" ] || { echo "issue $3 not found" >&2; exit 1; }
    cat "$d/issue-$3.json" ;;
  "pr list")
    if [ -f "$d/pr-list.fail" ]; then cat "$d/pr-list.fail" >&2; exit 1; fi
    cat "$d/pr-list.json" ;;
  "pr checks")
    if [ -f "$d/checks-$3.json" ]; then cat "$d/checks-$3.json"; else echo '[]'; fi
    rc=0; [ -f "$d/checks-$3.rc" ] && rc="$(cat "$d/checks-$3.rc")"
    exit "$rc" ;;
  *) echo "gh stub: unexpected call: $*" >&2; exit 64 ;;
esac
EOF
  chmod +x "$CS_STUB/gh"
}

# cs_run [ARGS…] — run the script in the fixture repo with the fixture HOME and
# the gh stub; stdout and stderr kept apart.
cs_run() {
  run --separate-stderr bash -c \
    'cd "$CS_REPO" && HOME="$CS_HOME" GH_BIN="$CS_STUB/gh" exec zsh "$CS" "$@"' _ "$@"
}

# cs_base N — issue N's durable base, created with its work-dir.
cs_base() { mkdir -p "$CS_SLUG_DIR/$1/work-dir"; printf '%s\n' "$CS_SLUG_DIR/$1"; }

# cs_queue NAMED ENTRIES_JSON — the named issue's chain-queue.json.
cs_queue() {
  mkdir -p "$CS_SLUG_DIR/$1"
  jq -n --argjson n "$1" --argjson e "$2" '{schema: "chain-queue/v1", named: $n, entries: $e}' \
    > "$CS_SLUG_DIR/$1/chain-queue.json"
}

# cs_entry ISSUE KIND STATE [PR] [CHILD_PRS_JSON] — one queue entry.
cs_entry() {
  jq -nc --argjson i "$1" --arg k "$2" --arg s "$3" --arg p "${4-}" --argjson c "${5:-[]}" \
    '{issue: $i, kind: $k, state: $s, pr: ($p | tonumber? // null), depth: null,
      filed_by: null, before: null, finding: null, child_prs: $c}'
}

# cs_epic N CHILDREN_JSON — native sub-issues of N, as [[num, "OPEN"|"CLOSED"], …].
# A third element names the child's repository, acme/widget when left out.
# A child that has its own cs_epic is an inner node of the tree, read in turn.
cs_epic() {
  jq -n --argjson num "$1" --argjson kids "$2" \
    '{data:{repository:{issue:{number:$num, state:"OPEN", body:"", labels:{nodes:[]},
       subIssuesSummary:{total:($kids|length), completed:([$kids[]|select(.[1]=="CLOSED")]|length)},
       subIssues:{nodes:($kids|map({number:.[0], state:.[1], repository:{nameWithOwner:(.[2] // "acme/widget")}}))}}}}}' \
    > "$CS_STUB/epic-$1.json"
}

# cs_issue N STATE REASON LABELS_JSON — the gh issue view answer for N.
cs_issue() {
  jq -n --arg s "$2" --arg r "$3" --argjson l "${4:-[]}" \
    '{state: $s, stateReason: (if $r == "" then null else $r end), labels: ($l | map({name: .}))}' \
    > "$CS_STUB/issue-$1.json"
}

# cs_gate_round BASE R DONE TOTAL HEARTBEAT_AGE — round R in progress at the
# gate: rounds 1..R launched, round R-1 with its result, the panel's outcome
# written for round R, the gate running with DONE of TOTAL results and a
# heartbeat HEARTBEAT_AGE seconds old.
cs_gate_round() {
  local r="$2" wd="$1/work-dir" g i
  g="$BATS_TEST_TMPDIR/gate-${1##*/}-$2"
  mkdir -p "$g"
  for ((i = 1; i < r; i++)); do
    jq -n --argjson r "$i" '{round: $r, gate: null}' > "$wd/round-$i-launch.json"
    jq -n --argjson r "$i" '{round: $r, clean: true, stopped_at: null, open_decisions: []}' > "$wd/round-$i-result.json"
  done
  jq -n --argjson r "$r" --arg g "$g" '{round: $r, gate: {dir: $g, kind: "run-gate"}}' > "$wd/round-$r-launch.json"
  echo '{"schema":"round-handoff/v1"}' > "$wd/handoff-$r-panel.json"
  jq -n --argjson r "$r" '{schema: "round-outcome/v1", round: $r, kind: "panel", status: "verdict_written"}' \
    > "$wd/outcome-$r-panel.json"
  {
    echo "run-gate: start epoch=$(( $(date +%s) - 300 )) mode=parallel scope=full jobs=4"
    echo "1..$4"
    for ((i = 1; i <= $3; i++)); do echo "ok $i case $i"; done
  } > "$g/gate.log"
  echo 4242 > "$g/gate.pgid"
  jq -n --argjson ts "$(( $(date +%s) - $5 ))" '{leaf: "gate", ts: $ts, finished: false}' > "$g/heartbeat-gate.json"
  printf '%s\n' "$g"
}

# cs_status BASE STATUS BLOCKING — the leaf's status.json.
cs_status() {
  jq -n --arg s "$2" --argjson b "$3" '{status: $s, rounds: 1, history: [{round: 1, blocking: $b}]}' \
    > "$1/status.json"
}

# cs_tree_sum DIR — one checksum line per file under DIR, sorted, for a
# byte-for-byte before/after comparison.
cs_tree_sum() { (cd "$1" && find . -type f -print0 | LC_ALL=C sort -z | xargs -0 shasum -a 256); }
