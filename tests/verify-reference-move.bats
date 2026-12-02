#!/usr/bin/env bats
#
# `development/skills/resolve-issue/scripts/verify-reference-move.zsh` is the gate
# the whole #1503 carve-out rests on: it is what lets a reviewer accept ~2 500
# moved lines as MOVED rather than re-read them as new prose, and it is what
# stops a moved chunk drifting between reference files later. Its exit-code table
# (0 / 1 / 2) is therefore a contract, and every fail-closed branch in it is
# load-bearing.
#
# WHY THIS FILE EXISTS. Before it, the script's only coverage was two tests in
# `tests/resolve-issue-conductor-budget.bats` — exit 0 on the real tree, exit 1
# on one mutated chunk. Exit 2 was never asserted, and every guard the review
# loop added to the script over four rounds could be deleted with the suite
# still green. Each of those exists because a review round named a way the gate
# could report success having verified less than it claimed. (Filed as #1547 and
# deliberately parked during the review loop under *A fix pass subtracts* rule 4
# — a new fixture family is not something a fix pass may add — then un-parked by
# an explicit human decision.)
#
# WHAT THIS FILE DOES AND DOES NOT REACH. **The lists below are POSITIVE: what
# they name really is driven here. They are not exhaustive in either direction,
# so a branch's absence from them means "not recorded", never "not pinned" —
# grep the suite before concluding anything from a silence.**
#
# This block used to claim the converse — "every fail-closed branch is driven
# except the ones named below" — and that universal was falsified by its own
# suite four times over as the script grew guards: each new arm made the claim
# false until someone remembered to extend the exception list, and each extension
# was itself a restatement that could go stale. A positive, non-exhaustive
# inventory cannot rot that way: adding a guard leaves it merely incomplete
# rather than actively wrong. Do not re-tighten it into a closure claim either —
# "a branch it does not name is not driven" is false today (`--help` and the
# byte-identical/summary branch are both driven and both unlisted), and it fails
# in the same shape, just in the safe direction.
#
# The NOT-driven paragraphs below are kept, but as **annotations** — they explain
# why particular unpinned branches are worth knowing about (and, for #1551, what
# is parked). They are not a complete enumeration of everything unpinned, and
# nothing should be inferred from a branch's absence from them.
#
# Branches are cited by their CODE, never
# by line number: an earlier cut of this block pinned `script :279` / `:196` and
# both rotted inside the very round that wrote them, which is what the repo's
# anchor-by-content rule (#1189) is about. Counts are likewise not restated as
# numerals — a numeral goes stale in the same edit that adds the arm.
#
# Driven here: an unknown argument; both empty-flag guards; a `--repo` that is
# not a directory; a `--base` that is not a commit; a `--base` whose commit has
# no SKILL.md (`could not read`); the script-relative `--repo` DEFAULT;
# `--quiet`'s suppression; a chunk whose bytes DIFFER, with its first-difference
# report; the empty-chunk refusal; a missing reference file; a chunk whose
# sentinel PAIR is gone (`no <!-- moved: NAME --> block`); the stray-sentinel
# sweep including a digit-bearing name; the duplicate-sentinel check; the
# separate reporting of chunk failures vs sentinel problems; and (#1582, #3168)
# the head-closer arms it drives — the closer in the WRONG SHARD, MISSING, and
# DUPLICATED (the last of which the stray sweep cannot see, since it greps only
# the opening form) — and (#2055) both arms of the re-cut's SEAM check, an anchor
# that leaves original lines uncovered and seam anchors out of order — plus the inherited
# GIT_DIR/GIT_WORK_TREE scrub, driven under both names together and under
# GIT_DIR alone; and (#1588) BOTH halves of the malformed-manifest-row guard —
# a row whose REF_FILE field is removed (too few fields, refused), and a row
# carrying a FOURTH tab (the tolerance half, which must NOT be refused, and is
# what pins `< 3` rather than `!= 3`).
#
# The FOURTH-tab case ALSO drives `could not locate the source range`, which it
# asserts by name: its mutated row's LAST_LINE anchor no longer resolves in the
# pinned commit, so deleting the `extract_range` guard reds it. That branch was
# listed here as deliberately undriven until #1588; it is now pinned incidentally
# rather than by a case written for it, so #1551 keeps only whatever it wants a
# dedicated driver for. (The old rationale for not driving it — that `--base
# HEAD` would resolve every anchor because HEAD was still the pre-move commit —
# no longer holds either: #1503 has merged, and HEAD's SKILL.md carries none of
# the manifest's anchor lines.)
#
# GIT_DIR is the only name driven alone, and deliberately: this script's git
# calls are `rev-parse --verify` and `git show`, both pure object-DB reads that a
# work-tree override cannot redirect, so a GIT_WORK_TREE-alone arm PASSES with
# `GIT_WORK_TREE` deleted from the `unset` — it read as coverage and pinned
# nothing (#1588 measured that and replaced it). `GIT_WORK_TREE`/`GIT_INDEX_FILE`
# remain in the scrub as defence in depth and are pinned by NO case here; do not
# read their presence in the `unset` as tested. The `review-dispatch.zsh` twin
# runs work-tree-sensitive commands, so its GIT_WORK_TREE arm does discriminate.
#
# The #1582 ADJACENCY arm is driven too, in all three of its failure outcomes —
# the head's last anchor MOVED INWARD (which migrates original conductor prose
# out of the verified head), the head row REMOVED from the manifest, and (#3168)
# a STEP1_FIRST that no longer matches the pinned commit, which reaches the
# `awk_rc` capture's `not both present, in order` arm. Since #3168 retired the
# tail, the head's last anchor is paired with round step 1's first line rather
# than with a tail anchor. All three use a `sed`-mutated copy of the script,
# because the anchors are read out of the MANIFEST: an earlier cut hardcoded them
# as literals and compared them against the pinned, immutable `$pre`, which made
# the whole assertion a constant that could never fire on the one edit it exists
# to catch. Driving it is what proved that; the map said "driven by nothing here"
# for exactly as long as the check was vacuous.
#
# NOT driven — the empty-MANIFEST guard, and deleting it ships green today: the
# `(( ${#MANIFEST} == 0 ))` guard. Its driver needs a `sed`-mutated copy of the
# script — a fixture family *A fix pass subtracts* rule 4 forbids a fix pass from
# adding. Be precise about what its absence costs, because the earlier wording
# here was wrong and #1551 carries the correction: an emptied MANIFEST against
# the REAL reference tree is still caught, by the stray-sentinel sweep, which
# finds fifteen sentinels no manifest row declares and exits 1 — measured, not
# reasoned. The guard is the second net for the case where BOTH were lost
# together (an emptied manifest AND a reference tree carrying no sentinels),
# which is the only state that would otherwise reach `all 0 declared chunks are
# byte-identical` at exit 0.
#
# NOT driven — the status-read arms #1588 added, and deleting any of them
# ships green today. Called out individually because each one's ABSENCE is
# expensive to rediscover, not because this list is exhaustive (it is not — see
# the framing above):
#   * `FAIL <name>: could not normalise the source chunk` and its `moved chunk`
#     twin — the `|| { … }` on each `strip_blanks` substitution. Their driver
#     needs a mutated copy of the script whose `strip_blanks` fails (an `awk`
#     that is not on PATH, say). Without them a dead `awk` returns an empty
#     string and the empty-chunk refusal below reports `empty chunk after
#     normalisation` — a verdict about a chunk's CONTENT from a normalisation
#     that never ran.
#   * `FAIL: could not sweep <REF_DIR> for sentinels (grep exit N)` and
#     `FAIL: could not normalise the sentinel sweep output`. Their driver needs
#     an unreadable subtree under `reference/` (and a root-skip guard, since root
#     reads it anyway), or a mutated copy. Without them a failed or partial walk
#     leaves the undeclared/duplicated-sentinel invariant vacuous rather than
#     satisfied — it passes by having stopped looking.
#   * the ADJACENCY block's `(( ${#mrow_tabs} >= 3 )) || continue`
#     malformed-row skip #1588 added there (both malformed-row mutants corrupt
#     a row other than the head's).
# Every one of them is worth driving; none is driven here, and this block is the
# only place that says so. Named rather than counted, for the reason the header
# above gives about numerals.
#
# The `verified + chunk_failures != ${#MANIFEST}` reconciliation is in neither
# list: every loop path increments exactly one counter before `continue`, so it
# is unreachable by construction — defence-in-depth against a future edit, not a
# branch a test can drive.
#
# SHAPE. Two kinds of case, and the split is what keeps the file fast:
#
#   * USAGE errors (exit 2) need no repository at all — the script rejects them
#     during flag parsing, before any git work. They are pure and instant.
#   * SENTINEL / CHUNK behaviour needs a tree whose declared chunks all
#     resolve, because the MANIFEST is embedded in the script and pinned to the
#     real pre-move anchors. So those cases stage a FAKE tree: a `.git` GITFILE
#     pointing at the real admin dir (O(1) — never `cp -R` of the object store,
#     which on a `fetch-depth: 0` CI checkout copies the whole history), plus a
#     copy of the real `reference/` tree, which is then mutated per case.
#
# Every case asserts the DIAGNOSTIC as well as the status, because exit 1 is the
# script's code for both "a chunk differs" and "an input could not be read" — a
# bare `[ "$status" -eq 1 ]` is satisfied by a staging failure and would report
# green while proving nothing.

bats_require_minimum_version 1.5.0

load assertions

setup() {
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  SKILL_DIR="$REPO_ROOT/development/skills/resolve-issue"
  VERIFY="$SKILL_DIR/scripts/verify-reference-move.zsh"
  REF_DIR="$SKILL_DIR/reference"

  # Single-sourced from the script, exactly as tests/resolve-issue-conductor-budget.bats
  # does — a re-pin must not be able to leave the two disagreeing.
  PRE_MOVE_SHA="$(sed -n 's/^typeset -r PRE_MOVE_DEFAULT=\([0-9a-f]\{40\}\)$/\1/p' "$VERIFY")"
  [ -n "$PRE_MOVE_SHA" ] || {
    echo "could not read PRE_MOVE_DEFAULT out of $VERIFY" >&2; return 1; }
}

# A fake tree whose reference/ is a mutable copy of the real one and whose git
# objects are the real ones, reached through a gitfile. Echoes the tree path.
_fake_tree() {
  local fake="$BATS_TEST_TMPDIR/fake-$1"
  mkdir -p "$fake/development/skills/resolve-issue"
  cp -R "$REF_DIR" "$fake/development/skills/resolve-issue/reference"
  printf 'gitdir: %s\n' "$(git -C "$REPO_ROOT" rev-parse --absolute-git-dir)" > "$fake/.git"
  # The staging must be sound before any case builds on it, or a broken fixture
  # would be indistinguishable from the defect each case is trying to show.
  git -C "$fake" rev-parse --absolute-git-dir >/dev/null
  printf '%s\n' "$fake"
}

# Skip only for a genuinely shallow clone — never for a stale pin, which must
# fail loudly. Same rule as the sibling suite.
_require_pre_move_commit() {
  git -C "$REPO_ROOT" cat-file -e "$PRE_MOVE_SHA^{commit}" 2>/dev/null && return 0
  if [ "$(git -C "$REPO_ROOT" rev-parse --is-shallow-repository 2>/dev/null)" = "true" ]; then
    skip "pre-move commit $PRE_MOVE_SHA is absent from this SHALLOW clone"
  fi
  echo "PRE_MOVE_SHA ($PRE_MOVE_SHA) no longer resolves in a full clone —" >&2
  echo "re-pin PRE_MOVE_DEFAULT in $VERIFY." >&2
  return 1
}

# The 1-based line number of the FIRST line of $2 (a fixed string) in file $1.
# Prints nothing and returns 1 when the needle is absent, so a caller's
# assignment fails loudly under bats' errexit rather than comparing an empty
# string as if it were a line number.
#
# Factored for the #1582 gap-prose family (#1588): those tests' needles were
# whole-file greps, so the entire reviewer-path rule could be relocated BELOW
# the protocol it governs — out of the unverified gap and past step 1 — with
# every one of them still matching. Bracketing a representative needle between
# the head-close sentinel and round step 1's first line is what pins it in place
# (the tail-open sentinel until #3168 retired the tail).
# `-x` matches the needle as a WHOLE LINE. The two sentinels need it — not
# because of anything in THIS file, but because of the files being grepped:
# review-loop prose has quoted the sentinels inline inside backticks, in the
# sentence explaining the gap. A substring search then returns that prose line
# for a bound, and every comparison built on it is made against the wrong line.
# (`extract_chunk` and the stray-sentinel sweep match a WHOLE line for the same
# reason — leading blanks allowed since #3169, nothing else.)
_gap_line() {  # [-x] $1 = file, $2 = fixed-string needle
  local mode=-F
  if [ "$1" = "-x" ]; then mode=-xF; shift; fi
  [ "$#" -eq 2 ] || { printf '_gap_line: needs [-x] file, needle\n' >&2; return 2; }
  local n
  n=$(grep -n "$mode" -- "$2" "$1" | sed -n 1p | cut -d: -f1)
  [ -n "$n" ] || { printf '_gap_line: needle not found: %s\n' "$2" >&2; return 1; }
  printf '%s\n' "$n"
}

# The whitespace-normalised text of the #1582 unverified gap ALONE — strictly
# between the head-close and tail-open sentinels.
#
# This is what the gap-prose needles run against, and it collapses presence and
# position into ONE assertion (#1588). The earlier cut ran each needle over the
# whole file and then bracketed a single *representative* anchor, which is weaker
# than it looks two ways: the anchor generally sat in a different sub-block from
# the needles, so moving the asserted paragraph out of the gap left every needle
# matching and the anchor unmoved — suite green, which is precisely the
# relocation these checks exist to catch; and several anchors occur twice inside
# the gap, so deleting the earlier sub-block silently re-anchored on the later
# one. Grepping the gap's own text has neither failure mode, and needs no anchor.
#
# Since #2055 split review-loop.md into shards, the gap spans THREE files in
# read order: whatever follows the head-close in `core.md`, the whole of
# `scope-block.md` (which must carry no sentinel at all — it is gap, not chunk),
# and whatever precedes round step 1's first line in `step-1-panel.md` (the
# tail-open sentinel until #3168). Step 1 itself is unverified too since then,
# but it is the protocol, not the gap prose these needles pin, so it stays out.
_gap_text() {  # $1 = the reference/review-loop/ directory
  [ "$#" -eq 1 ] || { printf '_gap_text: needs the review-loop shard directory\n' >&2; return 2; }
  local core="$1/core.md" scope="$1/scope-block.md" step1="$1/step-1-panel.md"
  local hc to
  hc="$(_gap_line -x "$core" '<!-- /moved: round-protocol-head -->')" || return 1
  to="$(_gap_line -x "$step1" '1. **Review panel, in-session.** Get the dispatch plan (`review-dispatch.zsh')" || return 1
  # The middle shard is gap ONLY if no chunk lives in it: a sentinel there would
  # make part of the "gap" byte-verified text, and the needles below would then
  # prove nothing about the unverified prose.
  if grep -qE '^<!-- /?moved: ' "$scope"; then
    printf '_gap_text: %s carries a moved sentinel, so it is not gap prose\n' "$scope" >&2
    return 1
  fi
  # Greater than ONE, not merely positive: with step 1 on line 1 the `sed`
  # range `1,0p` selects exactly ONE line — step 1's own first line — and every
  # caller's `[ -n "$flat" ]` would pass over text that is not gap.
  [ "$to" -gt 1 ] || {
    printf '_gap_text: round step 1 is the first line of %s\n' "$step1" >&2
    return 1
  }
  # The blockquote marker is stripped while the text is still LINE-ORIENTED, and
  # only at the start of a line. Doing it after the flatten (`sed 's/> //g'` over
  # the whole string) also rewrites the `-> ` arrows in the both-spellings
  # examples to `-`, so a needle written for that arrow — the load-bearing
  # rendering of "Both, not either" — could only ever be written wrong.
  { sed -n "$((hc + 1)),\$p" "$core"; cat "$scope"; sed -n "1,$((to - 1))p" "$step1"; } \
    | sed 's/^> \{0,1\}//' | tr '\n' ' ' | tr -s ' '
}

# --- usage errors: exit 2, no repository needed ------------------------------

@test "#1547 an unknown argument exits 2 and names it" {
  run -2 zsh "$VERIFY" --bogus
  contains "$output" "unknown argument: --bogus"
}

@test "#1547 --base with an EMPTY value exits 2 rather than reading the git index" {
  # An empty --base made `git show ":<path>"` read the INDEX — git's staged-blob
  # syntax — and report success against whatever happened to be staged.
  run -2 zsh "$VERIFY" --base ''
  contains "$output" "--base needs a non-empty value"
}

@test "#1547 --repo with an EMPTY value exits 2 rather than falling back to the real tree" {
  # An empty --repo used to fall through to the script-relative default and
  # verify the REAL tree while the caller believed it verified the one it named.
  run -2 zsh "$VERIFY" --repo ''
  contains "$output" "--repo needs a non-empty value"
}

@test "#1547 a --repo that is not a directory exits 2" {
  run -2 zsh "$VERIFY" --repo "$BATS_TEST_TMPDIR/no-such-tree"
  contains "$output" "not a directory"
}

@test "#1547 --help exits 0 and prints the usage line" {
  run -0 zsh "$VERIFY" --help
  contains "$output" "usage: verify-reference-move.zsh"
}

# --- base resolution ---------------------------------------------------------

@test "#1547 a --base that is not a commit exits 1 and says so" {
  # Distinct from a usage error: the flag was well-formed, the ref is not.
  run -1 zsh "$VERIFY" --base 'refs/heads/definitely-not-a-branch' --repo "$REPO_ROOT" --quiet
  contains "$output" "does not resolve to a commit"
}

@test "#1547 a base whose commit has no SKILL.md exits 1 and says it could not READ it" {
  # Distinct from the rev-parse guard above: the ref IS a commit, so `rev-parse
  # --verify` succeeds and `git show` still fails because the PATH is absent from
  # that commit's tree — a base predating the skill, or one taken across a
  # rename. Without the guard `$pre` is empty and every chunk instead reports
  # `could not locate the source range`, sending the reader after anchors that
  # are not the problem. The repo's root commit is the stable driver: it predates
  # the skill entirely, and unlike a pinned SHA it cannot rot.
  local root
  root="$(git -C "$REPO_ROOT" rev-list --max-parents=0 HEAD | tail -1)"
  # Every other guard in this file says why it refused; an unborn or unreadable
  # HEAD is the one input that reaches here, and a bare `[ -n … ]` would red
  # without naming it.
  [ -n "$root" ] || {
    echo "could not derive a root commit from HEAD in $REPO_ROOT" >&2; return 1; }
  if git -C "$REPO_ROOT" cat-file -e "$root:development/skills/resolve-issue/SKILL.md" 2>/dev/null; then
    skip "the root commit reachable here already carries SKILL.md (grafted/shallow clone)"
  fi
  run -1 zsh "$VERIFY" --base "$root" --repo "$REPO_ROOT"
  contains "$output" "could not read"
}

# --- the happy path, and that it is not vacuous ------------------------------

@test "#1547 the real tree verifies, reporting all thirteen declared chunks" {
  _require_pre_move_commit
  run -0 zsh "$VERIFY" --base "$PRE_MOVE_SHA" --repo "$REPO_ROOT"
  contains "$output" "all 13 declared chunks are byte-identical"
}

@test "#1547 --quiet suppresses the ok lines and the summary, leaving stdout empty" {
  # `--quiet` is what CI and the conductor invoke, and every other invocation in
  # the tree — here and in resolve-issue-conductor-budget.bats — reads only the
  # status. So `--quiet) quiet=0 ;;` would make the flag a no-op, print ten
  # `ok` lines and the summary on every quiet run, and no test would notice.
  # Paired with the case above, which pins that they ARE printed without it.
  _require_pre_move_commit
  run -0 zsh "$VERIFY" --base "$PRE_MOVE_SHA" --repo "$REPO_ROOT" --quiet
  [ -z "$output" ]
}

@test "#1547 with no --repo the script resolves the tree relative to ITSELF" {
  # `--repo` is documented as optional and defaults to `${0:A:h}/../../../..`,
  # and the empty-`--repo` case above exists precisely because that default used
  # to be reached by accident — yet every other invocation in the tree, here and
  # in resolve-issue-conductor-budget.bats, passes it explicitly. So a default
  # one level short (`../../..` resolves to development/, an existing
  # directory that the `-d` guard accepts) would break the bare documented
  # invocation forever with the whole suite green.
  #
  # Run from ELSEWHERE, which is what makes the title's "relative to ITSELF"
  # claim testable: bats is driven from the repo root in both CI and the Docker
  # lane, so a default rewritten to `$PWD` would pass from there while breaking
  # every other caller. And assert the summary, not just the status — the
  # default must reach the RIGHT tree, not merely a tolerable one.
  _require_pre_move_commit
  cd "$BATS_TEST_TMPDIR"
  run -0 zsh "$VERIFY" --base "$PRE_MOVE_SHA"
  contains "$output" "all 13 declared chunks are byte-identical"
}

# --- per-chunk failures ------------------------------------------------------

@test "#1547 a mutated chunk exits 1 and names THAT chunk" {
  _require_pre_move_commit
  local fake; fake="$(_fake_tree mutated)"
  # Mutate INSIDE the sentinels — an append after the closing sentinel is
  # invisible to the verifier by design, and would make this control vacuous.
  python3 - "$fake/development/skills/resolve-issue/reference/interactive/remediation.md" <<'PY'
import io, sys
p = sys.argv[1]
s = io.open(p, encoding="utf-8").read()
assert s.count("Applies **only** with") == 1
io.open(p, "w", encoding="utf-8").write(s.replace("Applies **only** with", "Applies only with", 1))
PY
  run -1 zsh "$VERIFY" --base "$PRE_MOVE_SHA" --repo "$fake"
  contains "$output" "FAIL interactive-remediation"
  # ...and it failed for the right reason, not because the fixture was broken
  lacks "$output" "reference file not found"
  contains "$output" "did not move verbatim"
  # The OTHER direction of the two-summary separation (#1588). The sweep summary
  # must be absent on a chunk-only failure, exactly as the sweep-only case pins
  # the chunk summary's absence. Without this, widening the sweep summary's guard
  # to `(( chunk_failures || sweep_failures ))` prints
  # `0 sentinel/split-span problem(s)` beside every chunk failure — the
  # mis-direction the #1588 reword removed — with the whole file green.
  lacks "$output" "sentinel/split-span problem"
  # The report itself, not just the verdict. The script's header promises "it
  # prints the first differing line, with both sides"; without this the whole
  # report loop could be deleted and the suite would stay green, leaving the gate
  # able to say a chunk mismatched but not WHERE.
  contains "$output" "first difference at chunk line"
}

@test "#1547 a missing reference file exits 1 and names it" {
  _require_pre_move_commit
  local fake; fake="$(_fake_tree missing)"
  rm "$fake/development/skills/resolve-issue/reference/escalation.md"
  run -1 zsh "$VERIFY" --base "$PRE_MOVE_SHA" --repo "$fake"
  contains "$output" "reference file not found"
}

@test "#1547 a chunk whose sentinels lost their body exits 1 rather than counting as verified" {
  # The empty-chunk refusal. Without it an empty-vs-empty comparison passes and
  # is counted as `verified` — the gate signing off on a chunk containing
  # nothing, which is the one thing it exists to notice.
  _require_pre_move_commit
  local fake; fake="$(_fake_tree emptied)"
  python3 - "$fake/development/skills/resolve-issue/reference/escalation.md" <<'PY'
import io, sys
p = sys.argv[1]
lines = io.open(p, encoding="utf-8").read().split("\n")
o = lines.index("<!-- moved: escalation-head -->")
c = lines.index("<!-- /moved: escalation-head -->")
io.open(p, "w", encoding="utf-8").write("\n".join(lines[:o + 1] + lines[c:]))
PY
  run -1 zsh "$VERIFY" --base "$PRE_MOVE_SHA" --repo "$fake"
  contains "$output" "empty chunk after normalisation"
}

@test "#1547 a chunk whose sentinel PAIR is gone exits 1 and names the missing block" {
  # Third distinct shape, and the diagnostics must not collapse into each other:
  # the case above it is the file absent, the one before this is sentinels
  # present with the body gone, this is the body present with the sentinels
  # gone. Both lines must go — removing only the opening one falls into the
  # empty-chunk branch, and removing only the closing one leaves the stray sweep
  # silent, since it greps opening sentinels alone.
  _require_pre_move_commit
  local fake; fake="$(_fake_tree unsentinelled)"
  python3 - "$fake/development/skills/resolve-issue/reference/escalation.md" <<'PY'
import io, sys
p = sys.argv[1]
lines = io.open(p, encoding="utf-8").read().split("\n")
keep = [x for x in lines if x not in ("<!-- moved: escalation-head -->",
                                      "<!-- /moved: escalation-head -->")]
assert len(keep) == len(lines) - 2, "expected exactly one sentinel pair"
io.open(p, "w", encoding="utf-8").write("\n".join(keep))
PY
  run -1 zsh "$VERIFY" --base "$PRE_MOVE_SHA" --repo "$fake"
  contains "$output" "no <!-- moved: escalation-head --> block"
  # ...and it did NOT degrade into either neighbouring diagnostic
  lacks "$output" "empty chunk after normalisation"
  lacks "$output" "reference file not found"
}

# --- the sentinel sweep ------------------------------------------------------

@test "#1547 a sentinel the MANIFEST does not declare exits 1" {
  # This is the guard between "moved" and "moved, plus new prose smuggled inside
  # sentinels nothing verifies".
  _require_pre_move_commit
  local fake; fake="$(_fake_tree stray)"
  {
    printf '\n<!-- moved: undeclared-chunk -->\n'
    printf 'prose that no manifest row covers.\n'
    printf '<!-- /moved: undeclared-chunk -->\n'
  } >> "$fake/development/skills/resolve-issue/reference/residue.md"
  run -1 zsh "$VERIFY" --base "$PRE_MOVE_SHA" --repo "$fake"
  contains "$output" "undeclared-chunk"
  contains "$output" "does not verify"
}

@test "#1547 a sentinel name carrying a DIGIT is still swept" {
  # The name class is `.+`, not `[a-z-]+`. A narrow class does not reject an
  # undeclared chunk — it makes the sweep skip the line entirely, leaving the
  # chunk unverified with the script still exiting 0. This repo names things
  # after issue numbers, so a digit in a chunk name is realistic.
  _require_pre_move_commit
  local fake; fake="$(_fake_tree digit)"
  {
    printf '\n<!-- moved: epic-1431 -->\n'
    printf 'prose that no manifest row covers.\n'
    printf '<!-- /moved: epic-1431 -->\n'
  } >> "$fake/development/skills/resolve-issue/reference/residue.md"
  run -1 zsh "$VERIFY" --base "$PRE_MOVE_SHA" --repo "$fake"
  contains "$output" "epic-1431"
}

@test "#1547 the SAME chunk declared by two sentinels exits 1" {
  # extract_chunk stops at the first closing sentinel, so a copy-pasted chunk
  # has an unverified twin free to drift.
  _require_pre_move_commit
  local fake; fake="$(_fake_tree dupe)"
  {
    printf '\n<!-- moved: escalation-head -->\n'
    printf 'a divergent second copy.\n'
    printf '<!-- /moved: escalation-head -->\n'
  } >> "$fake/development/skills/resolve-issue/reference/residue.md"
  run -1 zsh "$VERIFY" --base "$PRE_MOVE_SHA" --repo "$fake"
  contains "$output" "more than one"
  contains "$output" "escalation-head"
}

@test "#1547 chunk failures and sentinel problems are reported as different things" {
  # The two counts share no denominator: N undeclared sentinels is not "N of the
  # declared chunks did not move verbatim". Reporting them together is how a reader is
  # sent to look for a prose regression that did not happen.
  _require_pre_move_commit
  local fake; fake="$(_fake_tree both)"
  {
    printf '\n<!-- moved: undeclared-chunk -->\n'
    printf 'x\n'
    printf '<!-- /moved: undeclared-chunk -->\n'
  } >> "$fake/development/skills/resolve-issue/reference/residue.md"
  run -1 zsh "$VERIFY" --base "$PRE_MOVE_SHA" --repo "$fake"
  # `sentinel/split-span problem` since #1588: the counter is incremented by
  # several arms and only two of them are "undeclared or duplicated in reference/",
  # so the old label mis-sent the operator on the arms it does not describe. What
  # this case pins is the SEPARATION of the two summaries, not their wording.
  # The COUNT too, not just the label: the fixture appends exactly one undeclared
  # chunk, so it is deterministic. This is a computed value read back from the
  # subject, not a restated numeral of the kind the header forbids — and it is
  # what catches the summary reporting the wrong counter.
  contains "$output" "1 sentinel/split-span problem"
  # no chunk actually differs, so the chunk line must be absent
  lacks "$output" "did not move verbatim"
}

# ---- #1582: the reviewer path rule, and the span re-cut that made room for it.
#
# The rule sits in the UNVERIFIED gap between the two round-protocol chunks, so
# `verify-reference-move.zsh` cannot notice if it is edited or deleted. These
# needles are the only thing standing between that gap and silent drift, which
# is exactly why they are pinned by content rather than by line number.

@test "#1582 the round protocol states the scope_abs rule, IN the gap above step 1" {
  # #2055 split review-loop.md: the gap now spans core.md → scope-block.md →
  # step-1-panel.md, so `$f` is the shard directory `_gap_text` reads.
  local f="$REPO_ROOT/development/skills/resolve-issue/reference/review-loop"
  # The heading the rule lives under is still the protocol's own — and still
  # ABOVE the span it titles (#1588). A presence-only grep proved it existed
  # somewhere: the heading sits outside every byte-verified chunk (above the
  # head-open sentinel), so moving it to the bottom of the file left this test
  # and the byte gate both green while the gap prose no longer sat under it.
  # Since #2055 both live in core.md, the shard that opens the protocol.
  local h_line hopen
  h_line="$(_gap_line -x "$f/core.md" '## The round protocol')"
  hopen="$(_gap_line -x "$f/core.md" '<!-- moved: round-protocol-head -->')"
  [ "$h_line" -lt "$hopen" ]
  # build the scope block from scope_abs[], not changed_files alone
  # Run against the GAP's flattened text (#1588), which makes presence and
  # position one assertion — these three straddle a wrap point in their
  # paragraph, so a line-oriented grep over them rots on the next re-flow.
  local flat
  flat="$(_gap_text "$f")"
  [ -n "$flat" ]
  printf '%s' "$flat" | grep -qF -- 'Build each reviewer'"'"'s scope block from the plan'"'"'s `scope_abs[]`'
  # the negation, pinned on the clause it actually turns on rather than on a
  # generic `never from` that any future sentence could satisfy
  printf '%s' "$flat" | grep -qF -- '`changed_files` alone (#1582)'
  # It names the frozen instruction it governs. Anchored on the NEW sentence, not
  # on the quoted fragment: `scoped to the plan's `changed_files`` also occurs
  # in step 1 itself (the byte-frozen tail chunk until #3168) — so a whole-file
  # grep for it would match there and prove nothing. Grepping the gap alone
  # removes that hazard outright: step 1 is not in it.
  printf '%s' "$flat" | grep -qF -- 'This governs step 1 below, whose text says only'
}

@test "#1582 BOTH forms of the verbatim reviewer sentence are stated" {
  local f="$REPO_ROOT/development/skills/resolve-issue/reference/review-loop"  # shard dir — #2055 split review-loop.md
  # whitespace-normalised, for the same reason as the relay test below: these are
  # reflowed blockquote sentences, and a line-oriented needle over them passes or
  # fails on where the paragraph happens to wrap
  local flat
  flat="$(_gap_text "$f")"
  # non-vacuity: an empty gap must never satisfy the needles below
  [ -n "$flat" ]
  # two-clause form, for a linked worktree
  printf '%s' "$flat" | grep -qF -- "Read every file you are given under \`<worktree_root>\`; this run's tree is that directory, not \`<original_root>\`."
  # single-clause form, for original_root == null
  printf '%s' "$flat" | grep -qF -- "Read every file you are given under \`<worktree_root>\`. Report every finding's"
  # the prohibition that makes the null case unambiguous — flattened like the
  # two above (#1588); it is ordinary wrapped prose, not a code-block line
  printf '%s' "$flat" | grep -qF -- 'Never render the literal `null` into the sentence.'
  # the sentence must not be readable as a SCOPE instruction — it names which
  # tree, never how much of it
  printf '%s' "$flat" | grep -qF -- 'it never widens the round'"'"'s scope'

}

@test "#1582 the reporting rule is relayed INTO the reviewer prompt, not just stated" {
  # The reviewer writes `.file`, so the reviewer is who must be told. If this
  # only ever appeared as prose addressed to the driving session, a session that
  # followed the rule literally would hand out absolute paths with no reporting
  # instruction, scope-findings would discard EVERY finding, and the round would
  # read as zero-blocker — CONVERGED on a review nobody saw.
  local f="$REPO_ROOT/development/skills/resolve-issue/reference/review-loop"  # shard dir — #2055 split review-loop.md
  # Needle the MANDATED SENTENCE on whitespace-normalised text, not line by
  # line. It is reflowed prose inside a blockquote, so each form wraps at a
  # different word and a line-oriented grep matches neither reliably — which is
  # how a needle over prose rots into a no-op.
  local flat
  flat="$(_gap_text "$f")"
  # non-vacuity: an empty gap must never satisfy the needles below
  [ -n "$flat" ]
  # BOTH forms carry the reporting sentence — the two-clause one and the
  # first-clause-only one for `original_root: null`
  [ "$(printf '%s' "$flat" | grep -o -- "Report every finding's \`file\` using the repo-relative name shown for it in the scope block — never the absolute path you read." | wc -l | tr -d ' ')" -eq 2 ]
  printf '%s' "$flat" | grep -qF -- 'so the reviewer is who'
  # the scope block must carry BOTH spellings, or the reporting rule above names
  # a column the prompt does not contain — the contradiction two reviewers found
  printf '%s' "$flat" | grep -qF -- 'giving **both spellings of every file**'
  printf '%s' "$flat" | grep -qF -- 'Both, not either'

}

@test "#1582 the rule keeps a finding's .file repo-relative" {
  local f="$REPO_ROOT/development/skills/resolve-issue/reference/review-loop"  # shard dir — #2055 split review-loop.md
  # reflowable prose, whitespace-normalised (#1588)
  local flat
  flat="$(_gap_text "$f")"
  # non-vacuity: an empty gap must never satisfy the needles below
  [ -n "$flat" ]
  printf '%s' "$flat" | grep -qF -- "A finding's \`.file\` stays repo-relative"
  # the load-bearing prohibition — scope_abs[] is the absolute spelling a
  # reviewer now HAS to hand, so forbidding it is the operative half
  printf '%s' "$flat" | grep -qF -- 'never an entry from `scope_abs[]`'
  printf '%s' "$flat" | grep -qF -- 'silently DISCARDS'

}

@test "#1582 the rule carries the work-dir subtraction, the confirm step and the deletion arm" {
  local f="$REPO_ROOT/development/skills/resolve-issue/reference/review-loop"  # shard dir — #2055 split review-loop.md
  # Reflowable prose runs against WHITESPACE-NORMALISED text (#1588). These are
  # wrapped paragraph sentences, so a line-oriented `grep -qF` matches or misses
  # on where the paragraph happens to wrap — three needles in this family broke
  # exactly that way inside #1582's own loop, and the verdict needle below broke
  # again the moment it was written line-oriented.
  local flat
  flat="$(_gap_text "$f")"
  # non-vacuity: an empty gap must never satisfy the needles below
  [ -n "$flat" ]

  # scope_abs is the RAW changed_files joined to the root, so the subtraction
  # step 1 mandates has to be restated for the absolute list or the panel gets
  # dispatched over the loop's own state
  printf '%s' "$flat" | grep -qF -- 'same `--work-dir` subtraction'
  # plan reports the roots of whatever --repo it was handed; it cannot know it
  # was the right one
  printf '%s' "$flat" | grep -qF -- 'First confirm the descriptor describes the tree the STORY was implemented in'
  # ...and the arm a naive cwd test gets backwards: an epic child runs in its own
  # worktree while the invoking session's cwd stays at the original checkout, so
  # a cwd mismatch on a CORRECT descriptor must not trigger a re-plan.
  #
  # Needle the VERDICT, not the connective (#1588). The former needle was
  # `even when that`, which survives the mutation it existed to catch: rewriting
  # the arm to `→ re-plan, **even when that differs…**` inverts the rule and the
  # connective still matches. Binding the descriptor clause to its verdict is
  # what makes the needle red on that inversion.
  printf '%s' "$flat" | grep -qF -- 'IS the implementation worktree** → proceed, **even when that differs from your own cwd**'
  printf '%s' "$flat" | grep -qF -- 'Never re-plan against your cwd'
  # and the re-plan arm must keep the round-scoping flags — a bare
  # `plan --repo <wt>` defaults --round to 1 and silently reviews the whole diff
  printf '%s' "$flat" | grep -qF -- 'every other flag unchanged'
  # changed_files lists deletions, so scope_abs provably contains unreadable paths
  printf '%s' "$flat" | grep -qF -- 'a file the story DELETED'
  # the deletion excerpt is ROOTED at the descriptor's tree, not at your cwd —
  # the same hazard the confirm step above exists for
  printf '%s' "$flat" | grep -qF -- 'root the command at the tree the descriptor names'
  # ...and an empty excerpt is a stop, or a `[DELETED]` marking tells the
  # reviewer not to question a file nobody reviewed
  printf '%s' "$flat" | grep -qF -- 'An EMPTY excerpt is a stop'
  # the carried entries are the one thing a reviewer opens beyond the scope
  # block, and they get the same both-spellings treatment
  printf '%s' "$flat" | grep -qF -- 'The carried entries are the one exception'
  # ...these two are CODE-BLOCK lines, not reflowable prose, so they stay
  # line-oriented: a fenced block does not re-wrap.
  # Gap-scoped and DISCRIMINATING (#1588). These were whole-file greps for two
  # strings that are not unique — `Carried entries to verify` renders twice and
  # `[DELETED by this story]` five times — so each was satisfied by an occurrence
  # other than the one it pins, and deleting the fenced block that renders the
  # marked carried entry (the concrete form the rule points at) left the suite
  # green. Count the carried blocks, and bind the marking to the header that
  # immediately precedes it. `tr -s ' '` has already collapsed the block's
  # indentation, so the entry flattens to a single-spaced form.
  # Each block pinned by its OWN body, not by a shared count. A count of 2 reds
  # on deleting either block, but it does not notice a block being GUTTED, and it
  # would red falsely if a third legitimate rendering were ever added. Binding
  # each marking to the header immediately above it does both jobs. The first
  # needle also exercises the `-> ` arrow, which is the load-bearing rendering of
  # "Both, not either" and the reason the blockquote strip runs before the
  # flatten rather than after it.
  printf '%s' "$flat" | grep -qF -- 'report under the repo-relative name beside it: development/skills/resolve-issue/scripts/review-dispatch.zsh -> /abs/path/to/<worktree>/development/skills/resolve-issue/scripts/review-dispatch.zsh'
  printf '%s' "$flat" | grep -qF -- 'report under the repo-relative name beside it: development/skills/resolve-issue/scripts/old-helper.zsh [DELETED by this story]'
  # ...and the SCOPE block's own two renderings, by the same shape
  printf '%s' "$flat" | grep -qF -- "report each finding's \`file\` under the repo-relative name beside it: development/skills/resolve-issue/scripts/review-dispatch.zsh -> /abs/path/to/<worktree>/"
  printf '%s' "$flat" | grep -qF -- 'say what to do with them: ```text development/skills/resolve-issue/scripts/old-helper.zsh [DELETED by this story]'

}

@test "#1588 the carried section carries an arm for a carried-and-DELETED file" {
  # Items 11-12. A carried entry whose file the previous fix pass deleted sat in
  # both lists with OPPOSITE instructions: the scope block said not to raise a
  # finding about the missing path, the carried header said to read the absolute
  # path. The reviewer had to pick one, and neither choice was stated.
  local f="$REPO_ROOT/development/skills/resolve-issue/reference/review-loop"  # shard dir — #2055 split review-loop.md
  local flat
  flat="$(_gap_text "$f")"
  # non-vacuity: an empty gap must never satisfy the needles below
  [ -n "$flat" ]

  # it KEEPS its place — dropping it would retire a blocker nobody confirmed
  printf '%s' "$flat" | grep -qF -- 'A carried entry whose file no longer exists keeps its place here'
  # the marking REPLACES "read the absolute path" for that entry...
  printf '%s' "$flat" | grep -qF -- 'The marking **replaces** "read the absolute path" for that entry'
  # ...and the excerpt is what the reviewer confirms the landing from
  printf '%s' "$flat" | grep -qF -- 'confirms the carried blocker landed from the excerpt'
  # item 12: the single-spelling exception is STATED, not left implicit in an example
  printf '%s' "$flat" | grep -qF -- 'a `[DELETED by this story]` entry is the one exception to "Both, not either"'

  # The rule REACHES THE REVIEWER. Stating it only to the driving session leaves
  # the scope block's blockquote as the sole marker-keyed instruction in the
  # prompt — and that one says not to question the entry, which on a CARRIED
  # entry means nobody accounts for the blocker and it is stalled or retired.
  # Same relay failure as the reporting rule, so the same remedy: a verbatim
  # sentence, plus the accounting duty that makes it non-optional — since #1583
  # a re-raise needs the excerpt to show the defect still present, and an
  # excerpt that settles neither is reported unconfirmed rather than re-raised.
  printf '%s' "$flat" | grep -qF -- 'in the **carried** section has no'
  printf '%s' "$flat" | grep -qF -- 'only if the excerpt shows the defect still present'
  printf '%s' "$flat" | grep -qF -- 'report it **unconfirmed** if the excerpt settles neither'
  # ...and the scope block's blockquote is SCOPED so it cannot be read as
  # governing the carried section too
  printf '%s' "$flat" | grep -qF -- '`[DELETED by this story]` **in the scope block** is expected'

  # The antecedent is TESTED, not inferred from which round deleted the file —
  # the carried section is built by string-prefixing verify-<R>.json and checks
  # nothing, and keying on "the previous fix pass" would miss an entry deleted
  # earlier and still unconfirmed.
  printf '%s' "$flat" | grep -qF -- 'test whether its file exists under `<worktree_root>`'
  printf '%s' "$flat" | grep -qF -- 'whatever round removed it'

  # THE NOTE ARM, pinned in its own right. The blockquote has two arms and keys
  # on which the entry carries; pinning only the excerpt arm left the note arm —
  # the reviewer-facing half of the whole fix — deletable with the suite green,
  # which is the same relay failure this family exists to catch, one level up.
  printf '%s' "$flat" | grep -qF -- 'Where it carries the note **`exists in neither tree`** instead'
  printf '%s' "$flat" | grep -qF -- 'count the entry as confirmed, say so in your count, and do not re-raise it'
  # ...and emitting NEITHER form is forbidden, which is what makes the keying
  # non-optional rather than a stylistic choice
  printf '%s' "$flat" | grep -qF -- 'Emit one or the other, never neither'

  # The empty-excerpt rule is stated ONCE and governs BOTH sections, so the
  # scope block's abbreviated "report it and stop" cannot be read as the whole
  # rule. Its probe must establish it can answer before any per-entry verdict.
  printf '%s' "$flat" | grep -qF -- 'governs **both** sections'
  printf '%s' "$flat" | grep -qF -- 'Establish the probe can answer at all'
  printf '%s' "$flat" | grep -qF -- 'never by how many entries came back one way'

  # The two arms of the per-entry split.
  printf '%s' "$flat" | grep -qF -- 'absent at `<base>` too'
  printf '%s' "$flat" | grep -qF -- 'do not stop'
  printf '%s' "$flat" | grep -qF -- 'present at `<base>`**, excerpt still empty'

  # ...and the DELTA-round reachability that makes the scope block need the rule
  # too. An earlier cut asserted the scope block was immune because its entries
  # come from `git diff --name-only`; on a delta round they come from
  # `diff-tree <prior_tree> <cur>`, which does list a created-then-deleted file,
  # so that assertion would have aborted a healthy delta round.
  printf '%s' "$flat" | grep -qF -- 'Both sections reach case 2'"'"'s first arm'
  printf '%s' "$flat" | grep -qF -- 'which lists a file that existed at `prior_tree` and is gone now'
  printf '%s' "$flat" | grep -qF -- 'it is immune on full rounds only'
}

@test "#1582 the round-protocol span is re-cut, its tail retired by #3168, and the old name is gone" {
  local v="$REPO_ROOT/development/skills/resolve-issue/scripts/verify-reference-move.zsh"
  local ref="$REPO_ROOT/development/skills/resolve-issue/reference"

  # manifest: the head row, naming the SHARD it lives in since #2055 split
  # review-loop.md, no tail row since #3168 retired it, and no surviving
  # `round-protocol` row. The row test is anchored on the TAB that follows the
  # name, so `round-protocol-head` cannot satisfy a search for `round-protocol`.
  grep -qF -- "\"round-protocol-head	review-loop/core.md	" "$v"
  run grep -qF -- "\"round-protocol-tail	" "$v"
  [ "$status" -ne 0 ]
  run grep -qF -- "\"round-protocol	" "$v"
  [ "$status" -ne 0 ]

  # The ANCHORS, in full — not just the row prefixes. The head's LAST_LINE bounds
  # the verified head, so pinning only the prefix would let it be moved
  # (shrinking the chunk) with every assertion here still green.
  # #3044 cut the old head into three: the boundary through step 3, steps 5-7
  # through the attestation paragraph, and the one-line head `Each round:`.
  grep -qF -- '"round-protocol-boundary	review-loop/core.md	**The round boundary is concurrent — one minted tree, two readers (#1497).**	   held \`--gate-attest\`, which is the self-attestation the invariant forbids.' "$v"
  grep -qF -- '"round-protocol-boundary-steps-5-7	review-loop/core.md	5. **Green** → consolidate (the *Each round* loop-invocation step below),	That is the one recovery the *no fix pass ran* case above excludes.' "$v"
  grep -qF -- '"round-protocol-head	review-loop/core.md	Each round:	Each round:' "$v"
  # #2055 re-cut the tail into four chunks (tail, step-2, recover, steps-3-4) and
  # #3168 retired the first, so step-2's FIRST anchor now opens what is left of
  # the old tail span and the steps-3-4 row's LAST anchor is its end — pinned in
  # full. #3169 cut steps-3-4 around step 3's narration paragraph, so
  # step-3-head now opens step 3. The seams between them are the script's own
  # seam and gapped-seam checks' job.
  grep -qF -- "\"round-protocol-step-2	review-loop/step-2-invocation.md	2. **One loop invocation.**	" "$v"
  grep -qF -- "	   is how the two statements of it came to disagree once already." "$v"
  grep -qF -- "\"round-protocol-steps-3-4	review-loop/exit-20-awaiting-fix.md	" "$v"
  grep -qF -- "\"round-protocol-step-3-head	review-loop/exit-20-awaiting-fix.md	3. **On \\\`AWAITING_FIX\\\` (exit 20)**" "$v"

  # sentinels: every round-protocol chunk present exactly once across
  # reference/, as a whole line (leading blanks allowed, #3169), IN the shard
  # its manifest row names — `extract_chunk` and the stray-sentinel sweep both
  # match that way.
  local n shard
  for n in round-protocol-boundary:core.md \
           round-protocol-boundary-steps-5-7:core.md \
           round-protocol-head:core.md \
           round-protocol-step-2:step-2-invocation.md \
           round-protocol-recover:exit-2-stale-findings.md \
           round-protocol-step-3-head:exit-20-awaiting-fix.md \
           round-protocol-steps-3-4:exit-20-awaiting-fix.md; do
    shard="${n#*:}"; n="${n%%:*}"
    [ "$(grep -rxE -- " *<!-- moved: $n -->" "$ref" | wc -l | tr -d ' ')" -eq 1 ]
    [ "$(grep -rxE -- " *<!-- /moved: $n -->" "$ref" | wc -l | tr -d ' ')" -eq 1 ]
    [ "$(grep -cxE -- " *<!-- moved: $n -->" "$ref/review-loop/$shard")" -eq 1 ]
    [ "$(grep -cxE -- " *<!-- /moved: $n -->" "$ref/review-loop/$shard")" -eq 1 ]
  done
  # #3169: the cut inside step 3's list item is the INDENTED pair, and the
  # outer sentinels stay at column 0, where other suites anchor on them
  local x20="$ref/review-loop/exit-20-awaiting-fix.md"
  [ "$(grep -cxF -- '   <!-- /moved: round-protocol-step-3-head -->' "$x20")" -eq 1 ]
  [ "$(grep -cxF -- '   <!-- moved: round-protocol-steps-3-4 -->' "$x20")" -eq 1 ]
  [ "$(grep -cxF -- '<!-- moved: round-protocol-step-3-head -->' "$x20")" -eq 1 ]
  [ "$(grep -cxF -- '<!-- /moved: round-protocol-steps-3-4 -->' "$x20")" -eq 1 ]
  # #3044: the two cuts around round step 4 are the indented pair inside the
  # list; the head's sentinels and the boundary's opener stay at column 0
  local core="$ref/review-loop/core.md"
  [ "$(grep -cxF -- '   <!-- /moved: round-protocol-boundary -->' "$core")" -eq 1 ]
  [ "$(grep -cxF -- '   <!-- moved: round-protocol-boundary-steps-5-7 -->' "$core")" -eq 1 ]
  [ "$(grep -cxF -- '<!-- moved: round-protocol-boundary -->' "$core")" -eq 1 ]
  [ "$(grep -cxF -- '<!-- /moved: round-protocol-boundary-steps-5-7 -->' "$core")" -eq 1 ]
  [ "$(grep -cxF -- '<!-- moved: round-protocol-head -->' "$core")" -eq 1 ]
  # ...and neither old sentinel survives anywhere in reference/, nor the tail's
  # #3168 retired: step 1 carries no moved: sentinel at all
  run grep -rqE -- '^<!-- /?moved: round-protocol-tail -->$' "$ref"
  [ "$status" -ne 0 ]
  run grep -qE -- '^<!-- /?moved: ' "$ref/review-loop/step-1-panel.md"
  [ "$status" -ne 0 ]
  # ...and the script header says step 1 is outside the byte proof now; the
  # index (#3293) no longer narrates the blocks and points at the script instead
  local flat_idx flat_v
  flat_idx="$(tr '\n' ' ' < "$ref/review-loop.md" | tr -s ' ')"
  contains "$flat_idx" 'Every `<!-- moved: … -->` block in those shards is byte-identical to the text it was carved out of: `scripts/verify-reference-move.zsh` proves it, and its `MANIFEST` names the frozen blocks. Text outside those blocks is outside that proof.'
  grep -qxF 'typeset -a MANIFEST' "$v"
  lacks "$flat_idx" 'cut into seven such blocks'
  flat_v="$(tr '\n' ' ' < "$v" | tr -s ' ')"
  contains "$flat_v" 'the #1582 gap inside `round-protocol`, which since # #3168 runs on through the whole of round step 1, and the #3169 gap holding # step 3'"'"'s narration paragraph'
  # ...nor does a CUT_GROUPS entry still name it, and the group ends where the
  # #3169 gap begins
  grep -qF -- '  "round-protocol-step-2 round-protocol-recover round-protocol-step-3-head"' "$v"
  run grep -qE -- '^  "round-protocol-tail ' "$v"
  [ "$status" -ne 0 ]
  run grep -rxF -- '<!-- moved: round-protocol -->' "$ref"
  [ "$status" -ne 0 ]
  run grep -rxF -- '<!-- /moved: round-protocol -->' "$ref"
  [ "$status" -ne 0 ]
}

@test "#1582 the unverified gap starts where the head ends — the head's last anchor stays adjacent to step 1" {
  # What the split actually promises is not a gap SIZE but that no ORIGINAL
  # conductor line entered the gap: in the pre-move file the head's last anchor
  # and the tail's first anchor are adjacent modulo blank lines, so everything
  # between the sentinels today is text that did not exist there. A size cap only
  # approximated that — and worse, any number it named could be raised in the
  # same edit that violated it, which is why the script now asserts adjacency
  # directly and this test checks that it does.
  #
  # Since #2055 split review-loop.md the head-close sits in core.md and the
  # tail-open in step-1-panel.md, with scope-block.md between them, so the two
  # sentinels share no line order. The ORDER they had is now the index's read
  # order — core.md, then scope-block.md, then step-1-panel.md — and that is
  # what is pinned in its place. #3449 put workflow-round.md first, so they are
  # items 2, 3 and 4.
  local idx="$REPO_ROOT/development/skills/resolve-issue/reference/review-loop.md"
  local f="$REPO_ROOT/development/skills/resolve-issue/reference/review-loop"
  # Through the helper (#1588), not a hand-rolled `grep -nxF | cut`: one lookup
  # path, and its loud not-found message instead of a silently empty variable.
  local core_at scope_at step1_at
  core_at="$(_gap_line "$idx" '2. `reference/review-loop/core.md`')"
  scope_at="$(_gap_line "$idx" '3. `reference/review-loop/scope-block.md`')"
  step1_at="$(_gap_line "$idx" '4. `reference/review-loop/step-1-panel.md`')"
  [ "$core_at" -lt "$scope_at" ]
  [ "$scope_at" -lt "$step1_at" ]
  # ...and each bound is in its own shard: the head's closer, and round step 1's
  # first line (the tail-open sentinel until #3168 retired the tail)
  _gap_line -x "$f/core.md" '<!-- /moved: round-protocol-head -->' >/dev/null
  _gap_line -x "$f/step-1-panel.md" '1. **Review panel, in-session.** Get the dispatch plan (`review-dispatch.zsh' >/dev/null
  # non-vacuous: the gap really does hold the rule
  local flat
  flat="$(_gap_text "$f")"
  [ -n "$flat" ]

  # In the PINNED pre-move conductor, nothing but blank lines sits between the
  # two anchors — the invariant the script enforces, checked here independently
  # so a broken enforcement and a broken tree are distinguishable.
  _require_pre_move_commit
  local between
  between="$(git -C "$REPO_ROOT" show "$PRE_MOVE_SHA:development/skills/resolve-issue/SKILL.md" | awk '
    $0 == "Each round:" { seen = 1; next }
    seen && $0 == "1. **Review panel, in-session.** Get the dispatch plan (`review-dispatch.zsh" { exit }
    seen && $0 ~ /[^[:space:]]/ { print }
  ')"
  [ -z "$between" ]

  # No needle here on the script's own diagnostic text (#1588). That the script
  # really ENFORCES the invariant rather than merely documenting it is driven
  # behaviourally, by the two cases `#1582 the adjacency invariant FIRES when a
  # manifest anchor is moved inward` and `#1582 the adjacency invariant FIRES
  # when the manifest stops declaring the head row` — each running a mutated copy
  # and asserting it exits 1. A `grep` for the sentence was redundant beside
  # those, not merely weak: it red on a harmless reword and passed on a gutted
  # check, which is backwards on both counts.
}

@test "#1582 the split still verifies byte-identical, at thirteen chunks" {
  # Thirteen since #3044 cut the round-protocol head into three around round
  # step 4 and the How to wait paragraph; eleven since #3169 cut steps-3-4 around step 3's narration paragraph; ten
  # after #3168 retired the round-protocol tail; eleven after #3146 deleted the five suggestion-promotion chunks with their
  # shards; sixteen after #3121 re-cut the interactive-extension intro and its steps 2-4
  # apart; fifteen after #2601 deleted the residue branch's last chunk with its shard;
  # sixteen after #2600 deleted the residue branch's three step chunks with their
  # shards; nineteen after #2058 re-cut the interactive-extension span into two across
  # reference/interactive/; eighteen after #2057 re-cut the suggestion-promotion
  # span into five; fourteen after #2056 re-cut the residue branch into
  # four across reference/residue/; eleven after #2055 re-cut the round-protocol
  # tail into four.
  _require_pre_move_commit
  run -0 zsh "$VERIFY" --base "$PRE_MOVE_SHA" --repo "$REPO_ROOT"
  contains "$output" "all 13 declared chunks are byte-identical"
  # every round-protocol chunk accounted for, IN its shard, so a row silently
  # dropped from the manifest cannot leave this green
  contains "$output" "ok   round-protocol-boundary — "
  contains "$output" "ok   round-protocol-boundary-steps-5-7 — "
  contains "$output" "ok   round-protocol-head — 1 lines"
  contains "$output" "→ reference/review-loop/core.md"
  lacks "$output" "round-protocol-tail"
  contains "$output" "ok   round-protocol-step-2"
  contains "$output" "ok   round-protocol-recover"
  contains "$output" "ok   round-protocol-step-3-head"
  contains "$output" "ok   round-protocol-steps-3-4"
}

@test "#1582 the unverified gap is DECLARED in the script, not discovered later" {
  # The gap is the cost of the re-cut. If nobody records it, the next reader
  # assumes the whole span is still proven — which is the false-confidence this
  # story exists to remove.
  #
  # THIS NEEDLE IS A DELIBERATE DOCUMENTATION TRIPWIRE, and the only one in the
  # #1582 family (#1588). It pins COMMENT PROSE on purpose: the thing being
  # guarded IS the recording, so there is no behaviour to assert instead, and
  # reddening on deletion of the record is exactly the intent. Narrowed to the
  # one token that carries the admission, so a reword around it stays green.
  #
  # Its former companion `SPLIT into head + tail (#1582)` was deleted rather
  # than kept: unlike this one it named a CONDITION (that the span is split) and
  # would have gone on passing if the gap were re-enlarged, so it did not guard
  # what it named. Every other needle in this family pins behaviour.
  local v="$REPO_ROOT/development/skills/resolve-issue/scripts/verify-reference-move.zsh"
  grep -qF -- 'verified by NOTHING' "$v"
}

# --- #1582: the head-closer sweep arms, DRIVEN (not merely re-derived) -------
# The bats-side arithmetic in the case that recomputes the anchor adjacency from the pinned commit proves the tree
# is currently sound; it does not prove the SCRIPT would notice if it stopped
# being. These three drive the script's own fail-closed arms against a mutated
# copy of the reference tree, so deleting any of them reds here.

@test "#3168 the sweep FAILS when the head block moves out of core.md — a chunk failure AND a sweep failure" {
  # Was "a split sentinel sits in the wrong shard" until #3168 retired the tail:
  # the head block moved out of core.md into step-1-panel.md — still exactly one
  # closer across reference/, so only the wrong-shard arm can catch it.
  _require_pre_move_commit
  local fake; fake="$(_fake_tree headblockswap)"
  local d="$fake/development/skills/resolve-issue/reference/review-loop"
  python3 - "$d/core.md" "$d/step-1-panel.md" <<'PY'
import io, sys
src, dst = sys.argv[1], sys.argv[2]
lines = io.open(src, encoding="utf-8").read().split("\n")
o = lines.index("<!-- moved: round-protocol-head -->")
c = lines.index("<!-- /moved: round-protocol-head -->")
block = lines[o:c + 1]
io.open(src, "w", encoding="utf-8").write("\n".join(lines[:o] + lines[c + 1:]))
with io.open(dst, "a", encoding="utf-8") as out:
    out.write("\n" + "\n".join(block) + "\n")
PY
  # the mutation must have applied, or this case proves nothing
  run -0 grep -qxF -- '<!-- /moved: round-protocol-head -->' "$d/step-1-panel.md"
  run ! grep -qxF -- '<!-- /moved: round-protocol-head -->' "$d/core.md"

  run zsh "$VERIFY" --base "$PRE_MOVE_SHA" --repo "$fake"
  [ "$status" -eq 1 ]
  contains "$stderr$output" "the round-protocol head closer is in the wrong shard"
  contains "$stderr$output" "want review-loop/core.md"

  # BOTH summaries, because this fixture drives BOTH counters (#1588). Moving
  # the block leaves core.md with no head block for `extract_chunk` to find, so
  # chunk_failures is 1 alongside sweep_failures 1. This is the CO-OCCURRENCE
  # arm of the separation the script's exit-code table promises ("counted and
  # reported separately … but both land here"); without it, chaining the sweep
  # summary onto the chunk summary as an `elif` leaves every case green while a
  # both-defect run tells the operator only about chunks.
  contains "$stderr$output" "did not move verbatim"
  contains "$stderr$output" "1 sentinel/split-span problem"
}

@test "#3168 the sweep FAILS when the head closer is missing" {
  _require_pre_move_commit
  local fake; fake="$(_fake_tree headgone)"
  local f="$fake/development/skills/resolve-issue/reference/review-loop/core.md"
  grep -vxF -- '<!-- /moved: round-protocol-head -->' "$f" > "$f.new"
  mv "$f.new" "$f"
  run ! grep -rqxF -- '<!-- /moved: round-protocol-head -->' "$fake/development/skills/resolve-issue/reference"

  run zsh "$VERIFY" --base "$PRE_MOVE_SHA" --repo "$fake"
  [ "$status" -eq 1 ]
  contains "$stderr$output" "must appear exactly once across reference/"
  contains "$stderr$output" "head-close: 0"
}

@test "#1582 the sweep FAILS when the head closer is DUPLICATED" {
  # The one the stray-sentinel sweep cannot see: it greps only the OPENING form,
  # so a duplicated `/moved:` closer is invisible to it. Before the array-capture
  # fix this assigned a multi-line string to a `typeset -i`.
  _require_pre_move_commit
  local fake; fake="$(_fake_tree splitdupe)"
  # the head closer's own shard since #2055 split review-loop.md — a duplicate
  # INSIDE the right shard is the case the per-file `-l` read alone would miss
  local f="$fake/development/skills/resolve-issue/reference/review-loop/core.md"
  printf '\n<!-- /moved: round-protocol-head -->\n' >> "$f"

  run zsh "$VERIFY" --base "$PRE_MOVE_SHA" --repo "$fake"
  [ "$status" -eq 1 ]
  contains "$stderr$output" "must appear exactly once across reference/"
  contains "$stderr$output" "head-close: 2"
}

@test "#2055 the sweep FAILS when the head closer leaves core.md" {
  _require_pre_move_commit
  local fake; fake="$(_fake_tree headswap)"
  local d="$fake/development/skills/resolve-issue/reference/review-loop"
  grep -vxF -- '<!-- /moved: round-protocol-head -->' "$d/core.md" > "$d/core.md.new"
  mv "$d/core.md.new" "$d/core.md"
  printf '\n<!-- /moved: round-protocol-head -->\n' >> "$d/step-1-panel.md"
  run -0 grep -qxF -- '<!-- /moved: round-protocol-head -->' "$d/step-1-panel.md"

  run zsh "$VERIFY" --base "$PRE_MOVE_SHA" --repo "$fake"
  [ "$status" -eq 1 ]
  contains "$stderr$output" "the round-protocol head closer is in the wrong shard"
}

# --- #2055: the seam check over the tail's re-cut, DRIVEN ----------------------
# The tail was cut into four chunks, of which #3168 retired the first; each of
# the three left is byte-checked alone, and the seams between them are what
# `verify-reference-move.zsh`'s seam block asserts. The cases run
# a sed-mutated copy of the SCRIPT, the same technique as the adjacency cases
# below, because the seam anchors are read out of the MANIFEST.

@test "#2055 the seam check FIRES on the step-2 → recover seam" {
  _require_pre_move_commit
  local mutant="$BATS_TEST_TMPDIR/verify-seam-gap-2.zsh"
  sed 's|	     actually read\. The stderr names both identities and the files that moved\.$|	     and it is **not** a re-pass case: what moved is the tree, not the file.|' \
    "$VERIFY" > "$mutant"
  run -0 grep -qF '	     and it is **not** a re-pass case: what moved is the tree, not the file.' "$mutant"
  run zsh "$mutant" --base "$PRE_MOVE_SHA" --repo "$REPO_ROOT"
  [ "$status" -eq 1 ]
  contains "$stderr$output" "the seam round-protocol-step-2 → round-protocol-recover leaves original lines uncovered"
  # ...and it names the stranded original prose
  contains "$stderr$output" "actually read. The stderr names both identities and the files that moved."
}

@test "#2055 the seam check FIRES on the recover → step-3-head seam" {
  _require_pre_move_commit
  local mutant="$BATS_TEST_TMPDIR/verify-seam-gap-3.zsh"
  sed 's|	   dispatch \\`findings_path\\`) needs no digest tool and always applies\.$|	   the escalation is phantom — ignore it (don'"'"'t post or extend on it) and|' \
    "$VERIFY" > "$mutant"
  run -0 grep -qF "	   the escalation is phantom — ignore it (don't post or extend on it) and" "$mutant"
  run zsh "$mutant" --base "$PRE_MOVE_SHA" --repo "$REPO_ROOT"
  [ "$status" -eq 1 ]
  contains "$stderr$output" "the seam round-protocol-recover → round-protocol-step-3-head leaves original lines uncovered"
}

@test "#2055 the seam check FIRES when consecutive tail chunks' anchors are out of order" {
  # Rewriting recover's FIRST anchor to a line that precedes step-2's last
  # anchor in the pinned commit is overlap: the seam awk never reaches it after
  # the earlier chunk's end, and must say so rather than pass on an empty seam.
  # (The tail → step-2 seam until #3168 retired the tail.)
  _require_pre_move_commit
  local mutant="$BATS_TEST_TMPDIR/verify-seam-order.zsh"
  sed 's|^"round-protocol-recover	review-loop/exit-2-stale-findings.md	[^	]*	|"round-protocol-recover	review-loop/exit-2-stale-findings.md	2. **One loop invocation.**	|' \
    "$VERIFY" > "$mutant"
  run -0 grep -qF '"round-protocol-recover	review-loop/exit-2-stale-findings.md	2. **One loop invocation.**	' "$mutant"

  run zsh "$mutant" --base "$PRE_MOVE_SHA" --repo "$REPO_ROOT"
  [ "$status" -eq 1 ]
  contains "$stderr$output" "the seam round-protocol-step-2 → round-protocol-recover is not in order"
  lacks "$stderr$output" "leaves original lines uncovered"
}

@test "#2055 the seam check FAILS when the manifest stops declaring a tail chunk" {
  _require_pre_move_commit
  local mutant="$BATS_TEST_TMPDIR/verify-seam-norow.zsh"
  sed 's|^"round-protocol-recover	|"round-protocol-renamed	|' "$VERIFY" > "$mutant"
  run ! grep -qF '"round-protocol-recover	' "$mutant"

  run zsh "$mutant" --base "$PRE_MOVE_SHA" --repo "$REPO_ROOT"
  [ "$status" -eq 1 ]
  contains "$stderr$output" "the manifest no longer declares both round-protocol-step-2 and round-protocol-recover, so their seam cannot be checked"
}

# --- #3169: the gapped seam around step 3's narration paragraph --------------

@test "#3169 the gapped seam FIRES when step-3-head's last anchor moves up" {
  _require_pre_move_commit
  local mutant="$BATS_TEST_TMPDIR/verify-gap-up.zsh"
  _mutate_anchor "$mutant" '   claim true rather than merely well-formed.' \
    "   declares it against the whole story diff — which is what makes the dossier's"
  run zsh "$mutant" --base "$PRE_MOVE_SHA" --repo "$REPO_ROOT"
  [ "$status" -eq 1 ]
  contains "$stderr$output" "the gapped seam round-protocol-step-3-head → round-protocol-steps-3-4 no longer holds exactly its paragraph"
  # ...and it names the stranded original line
  contains "$stderr$output" "   claim true rather than merely well-formed."
}

@test "#3169 the gapped seam FIRES when steps-3-4's first anchor moves down" {
  _require_pre_move_commit
  local mutant="$BATS_TEST_TMPDIR/verify-gap-down.zsh"
  OLD="   **That row is this round's fix-pass trigger (#1496).** Sum the last two" \
  NEW="   is noise. When the totals give" \
    perl -pe 'BEGIN { $o = $ENV{OLD}; $n = $ENV{NEW} } s/\t\Q$o\E\t/\t$n\t/' "$VERIFY" > "$mutant"
  grep -qF -- "	   is noise. When the totals give	" "$mutant"
  run zsh "$mutant" --base "$PRE_MOVE_SHA" --repo "$REPO_ROOT"
  [ "$status" -eq 1 ]
  contains "$stderr$output" "the gapped seam round-protocol-step-3-head → round-protocol-steps-3-4 no longer holds exactly its paragraph"
  contains "$stderr$output" "**That row is this round's fix-pass trigger (#1496).**"
}

@test "#3169 the gapped seam FIRES when its two chunks' anchors are out of order" {
  # step-3-head's LAST anchor rewritten to a line that follows steps-3-4's FIRST
  # anchor in the pinned commit: the gap awk never finds the second anchor after
  # the first, and must say so rather than pass on an empty gap.
  _require_pre_move_commit
  local mutant="$BATS_TEST_TMPDIR/verify-gap-order.zsh"
  _mutate_anchor "$mutant" '   claim true rather than merely well-formed.' '   is noise. When the totals give'
  run zsh "$mutant" --base "$PRE_MOVE_SHA" --repo "$REPO_ROOT"
  [ "$status" -eq 1 ]
  contains "$stderr$output" "the gapped seam round-protocol-step-3-head → round-protocol-steps-3-4 is not in order"
  lacks "$stderr$output" "no longer holds exactly its paragraph"
}

@test "#3169 the gapped seam FAILS when the manifest stops declaring step-3-head" {
  _require_pre_move_commit
  local mutant="$BATS_TEST_TMPDIR/verify-gap-norow.zsh"
  sed 's|^"round-protocol-step-3-head	|"round-protocol-renamed	|' "$VERIFY" > "$mutant"
  run ! grep -qE '^"round-protocol-step-3-head	' "$mutant"
  run zsh "$mutant" --base "$PRE_MOVE_SHA" --repo "$REPO_ROOT"
  [ "$status" -eq 1 ]
  contains "$stderr$output" "the manifest no longer declares both round-protocol-step-3-head and round-protocol-steps-3-4, so their gapped seam cannot be checked"
}

# --- #3044: the gapped seams around round step 4 and How to wait -------------

@test "#3044 the gapped seam FIRES when round-protocol-boundary's last anchor moves up" {
  _require_pre_move_commit
  local mutant="$BATS_TEST_TMPDIR/verify-gap-step4-up.zsh"
  _mutate_anchor "$mutant" '   held \`--gate-attest\`, which is the self-attestation the invariant forbids.' \
    '   not move the tree**: there the round is still a no-fix round, so re-dispatch'
  run zsh "$mutant" --base "$PRE_MOVE_SHA" --repo "$REPO_ROOT"
  [ "$status" -eq 1 ]
  contains "$stderr$output" "the gapped seam round-protocol-boundary → round-protocol-boundary-steps-5-7 no longer holds exactly its paragraph"
  contains "$stderr$output" '   held `--gate-attest`, which is the self-attestation the invariant forbids.'
}

@test "#3044 the gapped seam FIRES when round-protocol-head's first anchor moves up into How to wait" {
  # The head is one line, so its first anchor moving up is the way the How to
  # wait gap shrinks from below: the paragraph's last line joins the head, and
  # the seam check names the changed gap.
  _require_pre_move_commit
  local mutant="$BATS_TEST_TMPDIR/verify-gap-wait-up.zsh"
  OLD='Each round:' NEW="boundary's own signal-never-arrived arm instead of blocking again." \
    perl -pe 'BEGIN { $o = $ENV{OLD}; $n = $ENV{NEW} } s/^("round-protocol-head\t[^\t]*)\t\Q$o\E\t/$1\t$n\t/' "$VERIFY" > "$mutant"
  grep -qF -- "	boundary's own signal-never-arrived arm instead of blocking again.	Each round:" "$mutant"
  run zsh "$mutant" --base "$PRE_MOVE_SHA" --repo "$REPO_ROOT"
  [ "$status" -eq 1 ]
  contains "$stderr$output" "the gapped seam round-protocol-boundary-steps-5-7 → round-protocol-head no longer holds exactly its paragraph"
}

@test "#3044 the indented pair really bounds the chunks: an edit inside round-protocol-boundary still fails" {
  _require_pre_move_commit
  local fake; fake="$(_fake_tree boundary-edit)"
  local core="$fake/development/skills/resolve-issue/reference/review-loop/core.md"
  perl -0pi -e 's/which is the self-attestation the invariant forbids\.\n/which is the self attestation the invariant forbids.\n/' "$core"
  grep -qF 'which is the self attestation the invariant forbids.' "$core"
  run -1 zsh "$VERIFY" --base "$PRE_MOVE_SHA" --repo "$fake"
  contains "$output" "FAIL round-protocol-boundary:"
}

@test "#3169 an INDENTED undeclared sentinel is swept like a column-0 one" {
  # extract_chunk accepts leading blanks, so a sweep that saw only column-0
  # openers would leave an indented chunk unverified with the script exiting 0.
  _require_pre_move_commit
  local fake; fake="$(_fake_tree indented)"
  {
    printf '\n   <!-- moved: indented-undeclared -->\n'
    printf '   prose that no manifest row covers.\n'
    printf '   <!-- /moved: indented-undeclared -->\n'
  } >> "$fake/development/skills/resolve-issue/reference/residue.md"
  run -1 zsh "$VERIFY" --base "$PRE_MOVE_SHA" --repo "$fake"
  contains "$output" "indented-undeclared"
  contains "$output" "does not verify"
}

@test "#3169 the indented pair really bounds the chunks: an edit inside step-3-head still fails" {
  # Non-vacuity for the indented cut: the gap paragraph is unverified, but the
  # chunk above it is not, so a byte changed just above the indented closer reds.
  _require_pre_move_commit
  local fake; fake="$(_fake_tree indented-edit)"
  local x20="$fake/development/skills/resolve-issue/reference/review-loop/exit-20-awaiting-fix.md"
  perl -0pi -e 's/   claim true rather than merely well-formed\.\n/   claim true rather than merely well formed.\n/' "$x20"
  grep -qxF '   claim true rather than merely well formed.' "$x20"
  run -1 zsh "$VERIFY" --base "$PRE_MOVE_SHA" --repo "$fake"
  contains "$output" "FAIL round-protocol-step-3-head"
}

# --- #2056/#2600/#2601: the residue branch, retired --------------------------

@test "#2056 the residue branch is retired: no MANIFEST row, CUT_GROUPS entry or moved: sentinel names it" {
  # #2056 re-cut the residue branch into four chunks across reference/residue/;
  # #2600 deleted the three step chunks and the cut group, and #2601 the last
  # chunk with its shard and its row.
  local v="$REPO_ROOT/development/skills/resolve-issue/scripts/verify-reference-move.zsh"
  local ref="$REPO_ROOT/development/skills/resolve-issue/reference"
  run grep -cE -- '^"residue-branch' "$v"
  [ "$output" = "0" ]
  run grep -cF -- 'residue-branch' "$v"
  [ "$output" = "0" ]
  # no sentinel in the index or anywhere under reference/residue/
  run grep -rqE -- '^<!-- /?moved: ' "$ref/residue.md" "$ref/residue"
  [ "$status" -eq 1 ]
  # reference/residue/ holds exactly the one shard the risk pass reads
  [ "$(cd "$ref/residue" && ls | tr '\n' ' ')" = "risk-threshold.md " ]
  # and the verifier does not report the chunk any more
  _require_pre_move_commit
  run -0 zsh "$VERIFY" --base "$PRE_MOVE_SHA" --repo "$REPO_ROOT"
  lacks "$output" "residue-branch"
  lacks "$output" "reference/residue/"
}

# Replace the manifest's LAST_LINE anchor $2 with $3 in a copy of the script at
# $1, by literal match: the anchors carry backticks, quotes and `**`, which a
# sed pattern would have to escape one by one.
_mutate_anchor() {
  OLD="$2" NEW="$3" perl -pe 'BEGIN { $o = $ENV{OLD}; $n = $ENV{NEW} } s/\t\Q$o\E$/\t$n/' "$VERIFY" > "$1"
  grep -qF -- "	$3" "$1"
}

# --- #2058: the interactive procedures, split across reference/interactive/ ----

@test "#2058 interactive-remediation stays whole, and the extension span is re-cut into three, each IN its shard" {
  local v="$REPO_ROOT/development/skills/resolve-issue/scripts/verify-reference-move.zsh"
  local ref="$REPO_ROOT/development/skills/resolve-issue/reference"
  # interactive-remediation is still the FIRST manifest row (the short-row and
  # extra-tab cases mutate the first row), now naming its shard
  [ "$(grep -m1 -E '^"[a-z0-9-]+	' "$v" | cut -f1,2)" = "$(printf '"interactive-remediation\tinteractive/remediation.md')" ]
  # the outer bounds of the former single extension chunk, pinned in full: the
  # first chunk keeps the old FIRST anchor, the last chunk the old LAST anchor
  grep -qF -- "\"interactive-extension	interactive/extension.md	**Interactive extension (human present, \\\`BUDGET_EXHAUSTED\\\` /	" "$v"
  grep -qF -- "\"interactive-extension-steps-6-7	interactive/extension-grant.md	6. **Soft cap.**" "$v"
  grep -qF -- "	   later with \\\`/development:resolve-issue <N>\\\`." "$v"
  local n shard
  for n in interactive-remediation:remediation.md interactive-extension:extension.md \
           interactive-extension-steps-2-4:extension.md interactive-extension-steps-6-7:extension-grant.md; do
    shard="${n#*:}"; n="${n%%:*}"
    grep -qF -- "\"$n	interactive/$shard	" "$v"
    [ "$(grep -rxF -- "<!-- moved: $n -->" "$ref" | wc -l | tr -d ' ')" -eq 1 ]
    [ "$(grep -rxF -- "<!-- /moved: $n -->" "$ref" | wc -l | tr -d ' ')" -eq 1 ]
    [ "$(grep -cxF -- "<!-- moved: $n -->" "$ref/interactive/$shard")" -eq 1 ]
    [ "$(grep -cxF -- "<!-- /moved: $n -->" "$ref/interactive/$shard")" -eq 1 ]
  done
  # the index carries no frozen text of its own, and neither does the ceiling shard
  run grep -qE -- '^<!-- moved: .+ -->$' "$ref/interactive.md"
  [ "$status" -ne 0 ]
  run grep -qE -- '^<!-- moved: .+ -->$' "$ref/interactive/extension-ceiling.md"
  [ "$status" -ne 0 ]
  # and each chunk verified, in its shard
  _require_pre_move_commit
  run -0 zsh "$VERIFY" --base "$PRE_MOVE_SHA" --repo "$REPO_ROOT"
  contains "$output" "ok   interactive-remediation — "
  contains "$output" "→ reference/interactive/remediation.md"
  contains "$output" "ok   interactive-extension — "
  contains "$output" "ok   interactive-extension-steps-2-4 — "
  contains "$output" "→ reference/interactive/extension.md"
  contains "$output" "ok   interactive-extension-steps-6-7 — "
  contains "$output" "→ reference/interactive/extension-grant.md"
}

# --- #3121: the promotion phase leaves three frozen spans ----------------------

@test "#3121 the three re-cut spans carry no promotion text, and their old rows are gone" {
  local v="$REPO_ROOT/development/skills/resolve-issue/scripts/verify-reference-move.zsh"
  local ref="$REPO_ROOT/development/skills/resolve-issue/reference" f
  for f in escalation.md interactive/extension.md interactive/extension-grant.md; do
    run grep -niE -- 'promot' "$ref/$f"
    [ "$status" -eq 1 ] || { printf '%s still mentions promotion:\n%s\n' "$f" "$output" >&2; return 1; }
  done
  # the retired sentinel name is gone from reference/, and its manifest row too
  run grep -rnF -- 'interactive-extension-steps-5-7' "$ref"
  [ "$status" -eq 1 ]
  run grep -nF -- '"interactive-extension-steps-5-7	' "$v"
  [ "$status" -eq 1 ]
  # escalation-terminal now opens at its step 1, after the edited paragraph
  grep -qF -- "\"escalation-terminal	escalation.md	1. **Push the branch as the bot**" "$v"
  [ "$(grep -A1 -xF -- '<!-- moved: escalation-terminal -->' "$ref/escalation.md" | tail -1)" = \
    '1. **Push the branch as the bot** (so the diff-so-far is linkable) but **create' ]
  # the manifest records why, naming #3121, and the extension group left CUT_GROUPS
  grep -qF -- '# Three spans were re-cut by #3121' "$v"
  run grep -qF -- '"interactive-extension interactive-extension-steps' "$v"
  [ "$status" -eq 1 ]
}

@test "#3121 a converged interactive extension continues to §4" {
  local ref="$REPO_ROOT/development/skills/resolve-issue/reference" esc grant ext
  esc="$(tr '\n' ' ' < "$ref/escalation.md" | tr -s ' ')"
  contains "$esc" 'If the interactive extension ended in `CONVERGED`, skip the terminal below and continue to §4.'
  grant="$(tr '\n' ' ' < "$ref/interactive/extension-grant.md" | tr -s ' ')"
  contains "$grant" 'On `CONVERGED` (exit 0) → leave this branch and proceed to §4 (Version bump) / PR as normal.'
  # one grants counter per loop, with no second counter for another phase
  ext="$(tr '\n' ' ' < "$ref/interactive/extension.md" | tr -s ' ')"
  contains "$ext" 'can never fire across detours. Pass that count to `--grants`:'
}

# --- #3130: step 5 left the frozen text, so its arms are pinned here -----------

@test "#3130 extension step 5 keeps its fix-pass-first grant and each resume arm" {
  local ref="$REPO_ROOT/development/skills/resolve-issue/reference" grant
  grant="$(tr '\n' ' ' < "$ref/interactive/extension-grant.md" | tr -s ' ')"
  # the grant: one fix pass before the resume, never a bare resume
  contains "$grant" '5. **If they granted rounds** (with or without guidance): **first apply one fix pass, then resume.**'
  contains "$grant" 'Resume only once that gate is green;'
  contains "$grant" 'The grant is not consumed twice: the restarted boundary is the same granted round.'
  # the granted resume counts toward the step-6 soft cap
  contains "$grant" 'ceiling raised by 3 — and increment `grants`.'
  # a further budget or non-convergence stop goes back to step 1
  contains "$grant" 'On another `BUDGET_EXHAUSTED` / `ESCALATE_NO_CONVERGENCE` → go back to step 1 with the new status.'
  # AWAITING_FIX continues the round protocol and counts nothing twice
  contains "$grant" 'On `AWAITING_FIX` (20) → continue the §3.5 round protocol'
  contains "$grant" 'no grant bookkeeping; the grant was already counted.'
  # a conflict or ambiguity leaves the branch for the typed-comment terminal
  contains "$grant" 'On `ESCALATE_CONFLICT` / `ESCALATE_AMBIGUOUS` → leave this branch and take the typed-comment terminal below'
  # STALE_FINDINGS recovers, and the recovery leaves the grants count alone
  contains "$grant" 'On `STALE_FINDINGS` (exit 2, #974) → **not terminal**'
  contains "$grant" 'the recovery re-invocation neither increments nor decrements `grants`'
  # any other operational error reports and stops, with no comment from the file
  contains "$grant" 'never build a comment from the file: report the error in the conversation and stop.'
}

@test "#1582 verify-reference-move.zsh scrubs an inherited GIT_DIR/GIT_WORK_TREE" {
  # Without the scrub these override `git -C "$repo"`, so the pinned commit and
  # SKILL.md are read out of ANOTHER repository. Worst case: that repo also
  # holds the pinned commit (a clone or worktree of this one does), and the gate
  # prints `all N declared chunks are byte-identical` at exit 0 having verified
  # nothing about the tree `--repo` named.
  _require_pre_move_commit
  local other="$BATS_TEST_TMPDIR/other-for-verify"
  mkdir -p "$other"
  git -C "$other" init -q
  git -C "$other" config user.email t@example.com
  git -C "$other" config user.name tester
  echo other > "$other/README.md"
  git -C "$other" add -A
  git -C "$other" commit -qm base

  run -0 env GIT_DIR="$other/.git" GIT_WORK_TREE="$other" \
    zsh "$VERIFY" --base "$PRE_MOVE_SHA" --repo "$REPO_ROOT" --quiet
  [ -z "$output" ]

  # GIT_DIR alone — the name that actually redirects this script's reads, so
  # this arm DISCRIMINATES: removing `GIT_DIR` from the scrub reds it (#1588).
  #
  # It replaces a GIT_WORK_TREE-alone arm that could not fail. This script's
  # only git calls are `rev-parse --verify <base>^{commit}` and
  # `git show <base>:<path>` — pure object-DB reads, which a work-tree override
  # does not touch — so both assertions held with `GIT_WORK_TREE` removed from
  # the `unset` entirely, and the arm read as coverage while proving nothing.
  #
  # `GIT_WORK_TREE`/`GIT_INDEX_FILE` stay in the script's `unset` as
  # DEFENCE-IN-DEPTH for this script, not because this suite pins them: no call
  # here consults either. The `review-dispatch.zsh` twin is different — it runs
  # work-tree-sensitive commands, so its GIT_WORK_TREE arm genuinely
  # discriminates and stays.
  run -0 env GIT_DIR="$other/.git" \
    zsh "$VERIFY" --base "$PRE_MOVE_SHA" --repo "$REPO_ROOT" --quiet
  [ -z "$output" ]
}

@test "#1588 ARCHITECTURE.md's byte-identity claim carries the unverified-gap carve-out" {
  # Item 10. The claim is true of the EIGHT DECLARED CHUNKS and not of the whole
  # of reference/: the #1582 re-cut opened a gap that no byte comparison covers.
  # `reference/review-loop.md`'s preamble and the script header were both
  # corrected; ARCHITECTURE.md was the third restatement site and still said it
  # file-wide, which is the overclaim a reader would rely on.
  #
  # Whitespace-normalised, because this is wrapped prose in a long paragraph and
  # a line-oriented needle over it rots on the next reflow (#1588).
  local a="$REPO_ROOT/ARCHITECTURE.md"
  local flat
  flat="$(tr '\n' ' ' < "$a" | tr -s ' ')"
  # NOT "the eight declared chunks": a numeral here is the counted enumeration
  # the fix-pass rules say to replace with a name, and #1582 already moved this
  # one from seven to eight with nothing comparing it to the manifest (#1588).
  printf '%s' "$flat" | grep -qF -- 'for the chunks the manifest declares, which are not the whole of'
  printf '%s' "$flat" | grep -qF -- 'the text in that gap is verified by nothing'
  printf '%s' "$flat" | grep -qF -- 'asserting the two anchors stay adjacent in the pinned commit'
  # The carve-out's scope is stated as a CONDITION, not a closed site roster —
  # and the condition is on the CLAIM'S SHAPE, not on which file it is about.
  # Keying it on the file contradicted the very next sentence, which correctly
  # excludes tests/resolve-issue-corpus.bash: that file's sweep does cover
  # review-loop.md, so "a claim about a gap-containing file" caught it while the
  # exclusion said it was not owed (#1588).
  printf '%s' "$flat" | grep -qF -- 'owed by the **shape of the claim**, not by which file the claim is'
  printf '%s' "$flat" | grep -qF -- 'covering a gap-containing file **as a whole**'
  # ...and the per-chunk claims are named as NOT owing it, with the reason
  printf '%s' "$flat" | grep -qF -- 'A claim scoped to **each declared chunk** does not need it'
  # ...and the numeral is really gone, not merely reworded around
  lacks "$flat" "eight declared chunks"
}

@test "#1588 a manifest row with fewer than four fields exits 1 and prints the row" {
  # Field-peeling is forgiving in the wrong direction: `${row%%$'\t'*}` /
  # `${row#*$'\t'}` on a THREE-field row leave `first` and `last` holding the
  # same string, so the operator is told "could not locate the source range"
  # beneath two IDENTICAL anchors — a message pointing at the anchors when the
  # fault is the row. Never a silent pass (the empty-chunk guard and the counter
  # reconciliation close those exits), so the cost is diagnosis time; this pins
  # the diagnosis. Mutation: delete the `(( ${#row_tabs} < 3 ))` guard and the
  # run reports the misleading source-range failure instead.
  _require_pre_move_commit
  local mutant="$BATS_TEST_TMPDIR/verify-short-row.zsh"
  # Drop the REF_FILE field from the first manifest row, leaving three fields.
  # The first row, so no other row is processed before the guard fires.
  sed 's|^"interactive-remediation	interactive/remediation.md	|"interactive-remediation	|' \
    "$VERIFY" > "$mutant"
  # the mutation must have applied, or this case proves nothing (`run !`, since
  # a bare `!` is inert in bats, #829)
  run ! grep -qF '"interactive-remediation	interactive/remediation.md	' "$mutant"

  run zsh "$mutant" --base "$PRE_MOVE_SHA" --repo "$REPO_ROOT"
  [ "$status" -eq 1 ]
  contains "$stderr$output" "needs 4 tab-separated fields, found 3"
  # the OFFENDING ROW is printed — that is the whole point of the guard, and a
  # message naming only the count would leave the operator hunting for which row
  contains "$stderr$output" "interactive-remediation"
  # ...and it did NOT reach the misleading diagnosis the guard exists to replace
  lacks "$stderr$output" "could not locate the source range"
}

@test "#1588 a manifest row with a FOURTH tab is not refused — the guard is < 3, not != 3" {
  # The other half of the guard's contract, and the half an earlier cut left
  # undriven: `last` absorbs everything after the third tab, so a tab INSIDE an
  # anchor line is legitimate and must keep working. Changing `< 3` to `!= 3`
  # reds this case while leaving the too-few-fields case green, which is exactly
  # the asymmetry that makes it worth driving.
  #
  # It drives the SCRIPT rather than re-deriving the arithmetic in the test: an
  # earlier attempt re-implemented the tab count in bats and proved nothing about
  # the subject.
  _require_pre_move_commit
  local mutant="$BATS_TEST_TMPDIR/verify-extra-tab.zsh"
  # Append a tab plus a token to the FIRST row's last field. The row now has four
  # tabs; the anchor no longer matches the pinned commit, so the run still fails —
  # but it must fail as an unlocatable RANGE, never as a malformed row.
  sed 's|^\("interactive-remediation	interactive/remediation.md	[^	]*	.*\)$|\1	TRAILING|' \
    "$VERIFY" > "$mutant"
  run ! grep -qF '	TRAILING' "$VERIFY"
  run -0 grep -qF '	TRAILING' "$mutant"

  run zsh "$mutant" --base "$PRE_MOVE_SHA" --repo "$REPO_ROOT"
  [ "$status" -eq 1 ]
  # the field-count guard did NOT fire — four tabs is a legitimate row shape
  lacks "$stderr$output" "needs 4 tab-separated fields"
  # ...it failed for the right reason instead
  contains "$stderr$output" "could not locate the source range"
}

@test "#1582 the adjacency invariant FIRES when a manifest anchor is moved inward" {
  # THE case the whole check exists for, and the one an earlier cut of it could
  # not reach: moving the head row's LAST anchor to an earlier line migrates
  # original conductor prose out of the verified head while every per-chunk byte
  # comparison still passes. It is only catchable because both anchors are read
  # out of the MANIFEST — an assertion built from literals against the pinned
  # (immutable) `$pre` is a constant and can never fire.
  _require_pre_move_commit
  local fake; fake="$(_fake_tree adjacency)"

  # A mutated copy of the SCRIPT with the head row's last anchor moved inward to
  # a line that really does sit earlier inside the head chunk.
  local mutant="$BATS_TEST_TMPDIR/verify-anchor-moved.zsh"
  # Since #3044 the head is the one line `Each round:`, so both of its anchors
  # move together, to the last line of the chunk above it.
  OLD='Each round:' NEW='That is the one recovery the *no fix pass ran* case above excludes.' \
    perl -pe 'BEGIN { $o = $ENV{OLD}; $n = $ENV{NEW} } s/\t\Q$o\E(?=\t|$)/\t$n/g' "$VERIFY" > "$mutant"
  # the mutation must have applied, or this case proves nothing. `run !`, not a
  # bare `!` — the latter is inert in bats (#829).
  run ! grep -qF '	Each round:' "$mutant"

  run zsh "$mutant" --base "$PRE_MOVE_SHA" --repo "$fake"
  [ "$status" -eq 1 ]
  contains "$stderr$output" "the head's last anchor is no longer adjacent to round step 1"
}

@test "#1582 the adjacency invariant FIRES when the manifest stops declaring the head row" {
  # The other way the check can be defeated: drop the head row, and the anchor
  # it supplied vanishes. Reported as its own named failure rather than silently
  # skipping the invariant. (The tail row until #3168 retired it.)
  _require_pre_move_commit
  local fake; fake="$(_fake_tree adjacency-norow)"
  local mutant="$BATS_TEST_TMPDIR/verify-row-dropped.zsh"
  # rename the head row so `round-protocol-head` no longer resolves in the loop,
  # while leaving a syntactically valid manifest
  sed 's|^"round-protocol-head	|"round-protocol-renamed	|' "$VERIFY" > "$mutant"
  run ! grep -qF '"round-protocol-head	' "$mutant"

  run zsh "$mutant" --base "$PRE_MOVE_SHA" --repo "$fake"
  [ "$status" -eq 1 ]
  contains "$stderr$output" "the manifest no longer declares round-protocol-head"
}

@test "#3168 the adjacency invariant FAILS when round step 1's first line is not in the pinned commit" {
  # The third arm: the awk finds the head's last anchor but never reaches
  # STEP1_FIRST, so it exits 3 with nothing printed. Without the `awk_rc`
  # capture that empty `between` would read as "adjacent" and the invariant
  # would pass having located neither end of the gap.
  _require_pre_move_commit
  local mutant="$BATS_TEST_TMPDIR/verify-step1-missing.zsh"
  sed "s|^typeset -r STEP1_FIRST=.*\$|typeset -r STEP1_FIRST='no such line in the pinned commit'|" \
    "$VERIFY" > "$mutant"
  run -0 grep -qxF "typeset -r STEP1_FIRST='no such line in the pinned commit'" "$mutant"

  run zsh "$mutant" --base "$PRE_MOVE_SHA" --repo "$REPO_ROOT"
  [ "$status" -eq 1 ]
  contains "$stderr$output" "are not both present, in order"
  lacks "$stderr$output" "no longer adjacent"
}

@test "#3168 the step-2 adjacency invariant FIRES when step 2's first anchor is moved down" {
  # The gap's other edge: moving round-protocol-step-2's first anchor down
  # strands step 2's opening lines outside every verified chunk.
  _require_pre_move_commit
  local mutant="$BATS_TEST_TMPDIR/verify-step2-moved.zsh"
  sed 's|step-2-invocation.md	2\. \*\*One loop invocation\.\*\*	|step-2-invocation.md	     [--findings-tree <T>]	|' \
    "$VERIFY" > "$mutant"
  run -0 grep -qF 'step-2-invocation.md	     [--findings-tree <T>]	' "$mutant"

  run zsh "$mutant" --base "$PRE_MOVE_SHA" --repo "$REPO_ROOT"
  [ "$status" -eq 1 ]
  contains "$stderr$output" "round-protocol-step-2's first anchor is no longer adjacent to round step 1"
  contains "$stderr$output" "2. **One loop invocation.**"
}

@test "#3168 the step-2 adjacency invariant FAILS when round step 1's last line is not in the pinned commit" {
  _require_pre_move_commit
  local mutant="$BATS_TEST_TMPDIR/verify-step1-last-missing.zsh"
  sed "s|^typeset -r STEP1_LAST=.*\$|typeset -r STEP1_LAST='no such line in the pinned commit'|" \
    "$VERIFY" > "$mutant"
  run -0 grep -qxF "typeset -r STEP1_LAST='no such line in the pinned commit'" "$mutant"

  run zsh "$mutant" --base "$PRE_MOVE_SHA" --repo "$REPO_ROOT"
  [ "$status" -eq 1 ]
  contains "$stderr$output" "round step 1's last line and round-protocol-step-2's first anchor are not both present, in order"
  lacks "$stderr$output" "no longer adjacent"
}
