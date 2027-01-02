#!/usr/bin/env bats
#
# The Feature-story rule is written twice (#4064): once in
# development/skills/refine-issue/scripts/issue-path.zsh, as the `feature` and
# `feature-story` paths, and once in
# development/skills/resolve-issue/scripts/readiness-stamp.zsh, as `feature_jq`,
# which picks the Feature whose definition keys the readiness stamp. This suite
# feeds one set of issue nodes through both scripts and asserts they name the
# same Feature for every node: issue-path.zsh's `--json` `.feature`, and the
# issue readiness-stamp.zsh `key` hands to the Defined check (null when it runs
# no check). A label dropped from either copy makes the two disagree, and the
# mutation cases below prove that the agreement check sees each such drop.
#
# gh is stubbed through both scripts' GH_BIN seam: the stub serves node N from
# nodes/N.json, wrapped as issue-path.zsh's single-issue read (`-F number=N`) or
# as readiness-stamp.zsh's batched read (alias iN). readiness-stamp.zsh's git
# fetch, Defined check and protection assessment are stubbed through GIT_BIN,
# FEATURE_DEFINED_BIN and PROTECTION_REQUIREMENTS_BIN; the Defined check logs
# the Feature it was asked about to defined.log.

load assertions

# The node set: <issue> <own labels> <parent> <parent repo> <parent labels> <Feature>
# Labels are comma-separated, - for none. A parent of 0 is no parent. <Feature>
# is what both scripts must name.
NODES=(
  "11 type:feature           0   -               -             11"
  "12 type:enabler           100 owner/repo      type:feature  null"
  "13 type:bug               100 owner/repo      type:feature  null"
  "14 type:idea              100 owner/repo      type:feature  null"
  "15 -                      0   -               -             null"
  "16 -                      100 owner/repo      type:feature  100"
  "17 -                      101 other/repo      type:feature  null"
  "18 -                      102 owner/repo      enhancement   null"
  "19 type:feature           100 owner/repo      type:feature  19"
  "20 enhancement            103 Owner/Repo      type:feature  103"
  "21 type:bug,type:feature  100 owner/repo      type:feature  21"
  "22 type:bug,type:enabler  0   -               -             null"
  "23 -                      104 owner/repo      enhancement,type:feature 104"
  "24 Type:Feature           0   -               -             null"
  "25 type:enabler,type:feature 0 -             -             25"
  "26 type:feature,type:idea 0   -               -             26"
)

# Every check runs under both spellings of --repo: the comparison with the
# parent's repository is case-insensitive on both sides.
REPOS=(owner/repo OWNER/Repo)

setup() {
  unset GIT_DIR GIT_WORK_TREE GIT_COMMON_DIR GIT_INDEX_FILE
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  IP="$REPO_ROOT/development/skills/refine-issue/scripts/issue-path.zsh"
  RS="$REPO_ROOT/development/skills/resolve-issue/scripts/readiness-stamp.zsh"
  FIX="$BATS_TEST_TMPDIR/fix"
  WORK="$BATS_TEST_TMPDIR/work"
  mkdir -p "$FIX/nodes" "$WORK"

  printf '%s\n' '#!/usr/bin/env bash' \
    'num=""; prev=""; for a in "$@"; do' \
    '  [ "$prev" = "-F" ] && case "$a" in number=*) num="${a#number=}" ;; esac; prev="$a"; done' \
    'if [ -n "$num" ]; then jq -c "{data:{repository:{issue:.}}}" "$FIX/nodes/$num.json"' \
    'else jq -c --arg a "i$NODE" "{data:{repository:{(\$a):.}}}" "$FIX/nodes/$NODE.json"; fi' \
    > "$BATS_TEST_TMPDIR/gh-stub.sh"
  printf '%s\n' '#!/usr/bin/env bash' 'exit 0' > "$BATS_TEST_TMPDIR/git-stub.sh"
  printf '%s\n' '#!/usr/bin/env zsh' \
    'print -r -- "${@[-1]}" >> "$FIX/defined.log"' \
    'print -r -- "{\"defined\":true,\"path\":\"d.md\",\"sha256\":\"$(printf "a%.0s" {1..64})\"}"' \
    > "$BATS_TEST_TMPDIR/defined.zsh"
  printf '%s\n' '#!/usr/bin/env zsh' 'exit 3' > "$BATS_TEST_TMPDIR/prot.zsh"
  chmod +x "$BATS_TEST_TMPDIR/gh-stub.sh" "$BATS_TEST_TMPDIR/git-stub.sh"

  printf '%s\n' 'def labels($s): {nodes: (if $s == "-" then [] else ($s | split(",") | map({name: .})) end)};' \
    '{number: $n, title: "T", body: "B", labels: labels($own), blockedBy: {nodes: []},' \
    ' parent: (if $p == 0 then null else {number: $p, repository: {nameWithOwner: $prepo}, labels: labels($pl)} end),' \
    ' comments: {pageInfo: {hasNextPage: false, endCursor: null}, nodes: []}}' > "$FIX/node.jq"

  local line n own p prepo plabels feature
  for line in "${NODES[@]}"; do
    read -r n own p prepo plabels feature <<<"$line"
    jq -n -f "$FIX/node.jq" --argjson n "$n" --arg own "$own" --argjson p "$p" --arg prepo "$prepo" \
      --arg pl "$plabels" > "$FIX/nodes/$n.json"
  done
}

# feature_ip <issue-path.zsh> <N> [<repo>] — the Feature issue-path.zsh names for node N
feature_ip() {
  env GH_BIN="$BATS_TEST_TMPDIR/gh-stub.sh" FIX="$FIX" zsh "$1" --repo "${3:-owner/repo}" --issue "$2" --json \
    | jq -r '.feature'
}

# feature_rs <readiness-stamp.zsh> <N> [<repo>] — the Feature readiness-stamp.zsh keys node N by:
# the issue its Defined check was run on, or null when it ran none
feature_rs() {
  rm -f -- "$FIX/defined.log"
  (cd "$WORK" && env GH_BIN="$BATS_TEST_TMPDIR/gh-stub.sh" FIX="$FIX" NODE="$2" \
    GIT_BIN="$BATS_TEST_TMPDIR/git-stub.sh" FEATURE_DEFINED_BIN="$BATS_TEST_TMPDIR/defined.zsh" \
    PROTECTION_REQUIREMENTS_BIN="$BATS_TEST_TMPDIR/prot.zsh" \
    zsh "$1" key --repo "${3:-owner/repo}" --issue "$2" >/dev/null) || { echo "key-failed"; return 0; }
  if [ -s "$FIX/defined.log" ]; then cat "$FIX/defined.log"; else echo null; fi
}

# disagreements <issue-path.zsh> <readiness-stamp.zsh> [<repo>] — one line per node
# on which the two name different Features: "<N> issue-path=<F> readiness-stamp=<F>"
disagreements() {
  local line n rest a b
  for line in "${NODES[@]}"; do
    read -r n rest <<<"$line"
    a="$(feature_ip "$1" "$n" "${3:-}")"
    b="$(feature_rs "$2" "$n" "${3:-}")"
    [ "$a" = "$b" ] || echo "$n issue-path=$a readiness-stamp=$b"
  done
}

# wrong_features <issue-path.zsh> <readiness-stamp.zsh> <repo> — one line per node
# on which either script names a Feature other than the expected one, so both
# copies drifting the same way is seen too: "<N> expected=<F> issue-path=<F> readiness-stamp=<F>"
wrong_features() {
  local line n own p prepo plabels feature a b
  for line in "${NODES[@]}"; do
    read -r n own p prepo plabels feature <<<"$line"
    a="$(feature_ip "$1" "$n" "$3")"
    b="$(feature_rs "$2" "$n" "$3")"
    [ "$a" = "$feature" ] && [ "$b" = "$feature" ] || echo "$n expected=$feature issue-path=$a readiness-stamp=$b"
  done
}

# A copy of readiness-stamp.zsh in a plugin tree of its own, carrying what it
# reads from its own path (the gate_version files and the reference-docs lookup).
stamp_copy() {
  local plug="$BATS_TEST_TMPDIR/plug/development"
  mkdir -p "$plug/agents" "$plug/skills/resolve-issue/scripts" "$plug/skills/refine-issue/scripts" "$plug/scripts"
  cp "$REPO_ROOT/development/agents/story-readiness.md" "$plug/agents/"
  cp "$REPO_ROOT/development/skills/refine-issue/scripts/size-check.zsh" "$plug/skills/refine-issue/scripts/"
  cp "$RS" "$plug/skills/resolve-issue/scripts/"
  cp -R "$REPO_ROOT/development/scripts/reference-docs" "$plug/scripts/"
  echo "$plug/skills/resolve-issue/scripts/readiness-stamp.zsh"
}

# mutate <file> <literal> <replacement> — replace the one occurrence of <literal>,
# failing when it is not there exactly once, so a mutation is never inert
mutate() {
  local count
  count="$(FROM="$2" perl -ne '$c += () = /\Q$ENV{FROM}\E/g; END { print $c + 0 }' "$1")"
  [ "$count" -eq 1 ] || { echo "mutation target found $count times in $1: $2" >&2; return 1; }
  FROM="$2" TO="$3" perl -pi -e 's/\Q$ENV{FROM}\E/$ENV{TO}/' "$1"
}

@test "#4064 both scripts name the expected Feature for every node, under either spelling of --repo" {
  local repo
  for repo in "${REPOS[@]}"; do
    run wrong_features "$IP" "$RS" "$repo"
    [ "$status" -eq 0 ]
    [ -z "$output" ] || { echo "--repo $repo: $output" >&2; false; }
  done
}

@test "#4064 issue-path.zsh classifies the node set as the feature and feature-story paths it names" {
  [ "$(env GH_BIN="$BATS_TEST_TMPDIR/gh-stub.sh" FIX="$FIX" zsh "$IP" --repo owner/repo --issue 11)" = feature ]
  [ "$(env GH_BIN="$BATS_TEST_TMPDIR/gh-stub.sh" FIX="$FIX" zsh "$IP" --repo owner/repo --issue 16)" = feature-story ]
  [ "$(env GH_BIN="$BATS_TEST_TMPDIR/gh-stub.sh" FIX="$FIX" zsh "$IP" --repo owner/repo --issue 17)" = legacy ]
}

# Each mutation drops one label from one copy; the agreement check must then
# name the node the drop moves.
@test "#4064 a label dropped from issue-path.zsh makes the two disagree" {
  local m copy out
  for m in 'type:feature|11' 'type:enabler|12' 'type:bug|13' 'type:idea|14'; do
    copy="$BATS_TEST_TMPDIR/issue-path-${m%%|*}.zsh"
    cp "$IP" "$copy"
    mutate "$copy" "(\$own | index(\"${m%%|*}\"))" "(\$own | index(\"${m%%|*}-dropped\"))"
    out="$(disagreements "$copy" "$RS")"
    contains "$out" "${m##*|} issue-path="
  done
  copy="$BATS_TEST_TMPDIR/issue-path-parent.zsh"
  cp "$IP" "$copy"
  mutate "$copy" 'name] | index("type:feature")' 'name] | index("type:feature-dropped")'
  out="$(disagreements "$copy" "$RS")"
  contains "$out" "16 issue-path=null readiness-stamp=100"
}

@test "#4064 a label dropped from readiness-stamp.zsh's feature_jq makes the two disagree" {
  local m copy out
  copy="$(stamp_copy)"
  cp "$copy" "$copy.orig"
  # the unmutated copy agrees, so each disagreement below is the mutation's own
  [ -z "$(disagreements "$IP" "$copy")" ]
  for m in 'type:feature|11' 'type:enabler|12' 'type:bug|13' 'type:idea|14'; do
    cp "$copy.orig" "$copy"
    mutate "$copy" "(\$own | index(\"${m%%|*}\"))" "(\$own | index(\"${m%%|*}-dropped\"))"
    out="$(disagreements "$IP" "$copy")"
    contains "$out" "${m##*|} issue-path="
  done
  cp "$copy.orig" "$copy"
  mutate "$copy" 'name] | index("type:feature")' 'name] | index("type:feature-dropped")'
  out="$(disagreements "$IP" "$copy")"
  contains "$out" "16 issue-path=100 readiness-stamp=null"
}

# Both copies losing the case-insensitive --repo comparison agree with each
# other, so only the expected Feature, under a mixed-case --repo, sees it.
@test "#4064 dropping the --repo downcase from both copies names the wrong Feature" {
  local ip rs out
  ip="$BATS_TEST_TMPDIR/issue-path-repo-case.zsh"
  cp "$IP" "$ip"
  mutate "$ip" '| ascii_downcase) == ($repo | ascii_downcase))' '| ascii_downcase) == $repo)'
  rs="$(stamp_copy)"
  mutate "$rs" '"") | ascii_downcase) == ($repo | ascii_downcase)' '"") | ascii_downcase) == $repo'
  [ -z "$(disagreements "$ip" "$rs" OWNER/Repo)" ]
  out="$(wrong_features "$ip" "$rs" OWNER/Repo)"
  contains "$out" "16 expected=100 issue-path=null readiness-stamp=null"
}
