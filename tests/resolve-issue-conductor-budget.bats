#!/usr/bin/env bats
#
# The conductor budget (#1503).
#
# `development/skills/resolve-issue/SKILL.md` reached ~3 890 lines, of which
# ~2 250 described branches a given run never takes — loaded into context on
# every run of every repo type. #1503 moved those branches into on-demand
# `reference/*.md`, byte-for-byte, leaving the conductor with each step's
# invocation contract, its exit-code table and a pointer.
#
# Nothing stops that from growing straight back. A review round can only ever
# report "this file is getting long" as a Suggestion, and Suggestions are waived
# by construction — which is how it got to 3 890 in the first place. So the
# budget is a RED GATE here rather than a round-N finding, and it has two
# halves, because either one alone is trivially satisfiable:
#
#   - a LINE CEILING, so the conductor cannot simply accrete; and
#   - a NO-RESTATEMENT rule, so it cannot stay under the ceiling by summarising
#     what the references say. A summary of a procedure is the propagation drift
#     #1432 exists to prevent — two statements of one rule, drifting apart —
#     and it is exactly the shape a "helpful" edit produces.
#
# The pointer sweep is the third leg: a conductor that points at nothing, or at
# a heading that has been renamed, is worse than one that restates, because the
# session reaches the step and finds no procedure at all.
#
# Every assertion is anchored by CONTENT, never by line number (#1189) — the one
# exception being the ceiling itself, which is a line COUNT and not a position.

bats_require_minimum_version 1.5.0

load assertions

setup() {
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  SKILL_DIR="$REPO_ROOT/development/skills/resolve-issue"
  CONDUCTOR="$SKILL_DIR/SKILL.md"
  REF_DIR="$SKILL_DIR/reference"

  # The ceiling. Set by ONE stated rule — the smallest multiple of 5 at or above
  # the measured size x 1.10 — so it is room for a genuinely new step's
  # invocation contract and not much else. Raising it is a deliberate act that
  # belongs in a PR that states the new measurement; that is the point of a
  # stated number rather than a ratio nobody notices. #1503 set it from 1 382
  # lines; #1504 re-measured 1 484 after moving the plugin-only rules into
  # `development-claude-plugin:resolve-profile`, adding the §1b load step, and
  # adding the no-profile floors §3, §4 and E4 need for the fallback path.
  # Later stories grew it to exactly 1 635, the ceiling itself, and #2055
  # re-measured 1 643 after adding the read-once / `next_ref` rule, which is what
  # lets the conductor stop re-reading its reference files. Later stories grew
  # it to exactly 1 810, and #2940 re-measured 1 833 after adding the run's
  # origin and the chained-refinement branches at §0b, §2, E1b and E3, each a
  # pointer into `reference/chain-steps.md`, then 1 838 once E1b and E3 pointed
  # at that file too. #3623 re-measured 1 850, the ceiling itself, after adding
  # the board-sync call sites at §0b, §6, E1b and E3 and their one *Board sync*
  # guardrail, which the story requires to live in this file.
  CEILING=1850

  VERIFY="$SKILL_DIR/scripts/verify-reference-move.zsh"
  # The pre-move commit, READ OUT OF THE SCRIPT rather than transcribed here.
  # It is pinned as a SHA, not as `origin/main`: once this change merges,
  # `origin/main` holds the POST-move file and the verifier could never find a
  # source chunk again. Single-sourcing it means a re-pin cannot leave the script
  # and its gate disagreeing — the shape where the gate skips and the script
  # reds, or worse, the reverse.
  PRE_MOVE_SHA="$(sed -n 's/^typeset -r PRE_MOVE_DEFAULT=\([0-9a-f]\{40\}\)$/\1/p' "$VERIFY")"
  [ -n "$PRE_MOVE_SHA" ] || {
    echo "could not read PRE_MOVE_DEFAULT out of $VERIFY" >&2; return 1; }
}

# --- helpers ----------------------------------------------------------------

# Every reference file, at ANY depth, one per line in a stable order. #2055
# split review-loop.md into shards under reference/review-loop/ (the old path
# is now an index), so a top-level `reference/*.md` glob would silently drop
# every shard — including the one that now carries `## The round protocol`.
_ref_files() {
  find "$REF_DIR" -type f -name '*.md' | LC_ALL=C sort
}

# Every `## ` heading text across the reference files, one per line.
_ref_headings() {
  local f
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    grep -h '^## ' "$f" | sed 's/^## //'
  done < <(_ref_files)
}

# Every heading text in a markdown file, at any level, one per line.
_headings_of() {
  grep -E '^#{1,6} ' "$1" | sed -E 's/^#{1,6} //'
}

# Print any reference heading that is restated as a heading of $1. Prints
# nothing and returns 0 when there is none — the shape both the real assertion
# and its non-vacuity control use, so the control proves the REAL detector, not
# a paraphrase of it.
_restated_headings() {
  local file="$1" h headings
  headings="$(_headings_of "$file")" || true
  while IFS= read -r h; do
    [ -n "$h" ] || continue
    if grep -qxF -- "$h" <<< "$headings"; then
      printf '%s\n' "$h"
    fi
  done < <(_ref_headings)
}

# Require the pre-move commit, and SKIP only for a reason that is really a
# shallow clone. A bare `cat-file -e || skip` cannot tell "this clone lacks the
# object" from "the constant is a typo" or "a squash-merge rewrote it" — and this
# repo squash-merges by policy, so the pin WILL stop resolving on main one day.
# Left as an unconditional skip, both byte-preservation tests would then report
# ok forever and every mutation of a moved chunk would pass.
_require_pre_move_commit() {
  git -C "$REPO_ROOT" cat-file -e "$PRE_MOVE_SHA^{commit}" 2>/dev/null && return 0
  if [ "$(git -C "$REPO_ROOT" rev-parse --is-shallow-repository 2>/dev/null)" = "true" ]; then
    skip "pre-move commit $PRE_MOVE_SHA is absent from this SHALLOW clone"
  fi
  echo "PRE_MOVE_SHA ($PRE_MOVE_SHA) no longer resolves in a full clone —" >&2
  echo "re-pin PRE_MOVE_DEFAULT in $VERIFY to the pre-move commit." >&2
  return 1
}

# Every pointer in $1, as `file<TAB>heading`. The pointer form is fixed: the
# literal "see `reference/X.md` § " followed by the heading, which RUNS TO THE
# END OF THE LINE. That last part is what makes the sweep mechanical — a pointer
# with prose after the heading would swallow it and never resolve.
#
# The split is done in awk, NOT with `sed 's/.../\1\t/'`: GNU sed expands `\t` in
# the replacement, BSD sed (/usr/bin/sed on macOS, which is what run-gate.zsh
# drives on this maintainer's host) emits a literal `t`. Under BSD the heading
# would land glued to the filename, `IFS=$'\t' read -r f h` would leave $h EMPTY,
# and the heading sweep below would `continue` past every row and PASS having
# checked nothing — vacuous on one CI leg and meaningful on the other.
#
# The filename class is `[^`]+`, NOT `[a-z-]+`: the existence check below is what
# judges the name, and a narrow class does not reject a bad pointer — it makes
# the row VANISH before any sweep sees it. A one-character typo
# (`reference/review_loop.md`) would then leave the conductor pointing at a file
# that does not exist with all four pointer sweeps green. Fail closed: extract
# everything that looks like a pointer, and let the checks reject it. (Same
# charset defect the panel blocked on in verify-reference-move.zsh's
# stray-sentinel sweep — #982, every sibling instance in the same round.)
_pointers_of() {
  grep -oE 'see `reference/[^`]+\.md` § .*$' "$1" \
    | awk -F'` § ' '{ sub(/^see `reference\//, "", $1); printf "%s\t%s\n", $1, $2 }'
}

# Every raw pointer occurrence in $1, however malformed — the denominator the
# extractor's output is checked against, so a pointer the extractor cannot parse
# reds instead of disappearing.
#
# It counts OCCURRENCES, not matching lines: two pointers on one line must not
# read as one, or the extractor's greedy `.*$` could swallow the second into the
# first's heading with the denominator none the wiser.
#
# The extraction is SPLIT from the counting so the status tested is the
# extractor's. bats runs bash without pipefail, where `rc=$?` after a pipeline is
# the last element's status — and `pipefail` does not fix it either: it reports
# the RIGHTMOST non-zero, so `grep -c`'s ordinary exit 1 (empty input, count 0)
# masks `grep -o`'s exit 2 just the same. Verified against a mode-000 file and a
# missing path: both make grep exit 2, and only this split form reaches the
# guard. Without it the guard, and both callers' error arms, are dead code
# asserting the opposite of what happens — and an unreadable member would drop
# the same pointers from `rows` and `raw` alike, leaving the completeness check
# vacuous for exactly the file it could not read.
_raw_pointer_count() {
  local out rc
  out="$(grep -o 'see `reference/' "$1")"
  rc=$?
  [ "$rc" -le 1 ] || {
    printf 'could not scan %s for pointers (grep exit %s)\n' "$1" "$rc" >&2
    return 1
  }
  [ -n "$out" ] || { printf '0\n'; return 0; }
  printf '%s\n' "$out" | grep -c ''
}

# THE pointer universe: the conductor plus every reference file. Factored into
# one helper because the three sweeps below and the completeness check all need
# the same set, and three inline rebuilds of it are three chances for the checks
# to drift apart — which is exactly how the completeness check came to cover the
# conductor alone while the sweeps it guards read all six files.
_all_pointer_files() {
  printf '%s\n' "$CONDUCTOR"
  # every reference file at any depth — #2055's review-loop shards included
  _ref_files
}

# Every pointer across that universe, as `file<TAB>heading`.
_all_pointers() {
  local f
  while IFS= read -r f; do
    _pointers_of "$f"
  done < <(_all_pointer_files)
}

# The raw denominator across the same universe.
_all_raw_pointer_count() {
  local f total=0 n
  while IFS= read -r f; do
    n="$(_raw_pointer_count "$f")" || return 1
    total=$(( total + n ))
  done < <(_all_pointer_files)
  printf '%s\n' "$total"
}

# Print every reference file under $1 (a reference/ dir) that nothing reaches,
# given the pointer targets on stdin (paths relative to reference/), one per
# line as a path relative to $1. Prints nothing when all are reached.
#
# The scope, since #2055 split review-loop.md into shards under
# reference/review-loop/ and left an INDEX at the old path (and #2056 did the
# same for residue.md under reference/residue/, and #2058 for interactive.md
# under reference/interactive/):
#   - a top-level reference file is reached only by a pointer naming it;
#   - each split directory in SPLIT_DIRS is ONE unit with its index. The
#     conductor's pointers go straight to its shards, never to the index, and
#     the remaining shards are reached through the index's read order (and the
#     loop's `next_ref`), not through `see` pointers. So the index is reached
#     when some pointer lands in its directory, and a shard is reached when a
#     pointer names it OR the index lists it — by its full
#     `reference/<dir>/<path>` in backticks, or, for a shard in a subdirectory,
#     by its `<basename>` in backticks inside the index entry naming
#     `reference/<dir>/<sub>/`.
# That keeps an orphan shard (in no pointer, not in the index) red — which a
# "the index exists" check alone would not.
SPLIT_DIRS=(review-loop residue interactive)
_unreached_reference_files() {
  local dir="$1" targets rel f index top dir_part base block d
  targets="$(cat)"
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    rel="${f#"$dir/"}"
    top="${rel%%/*}"
    for d in "${SPLIT_DIRS[@]}"; do
      if [ "$rel" = "$d.md" ]; then
        grep -q "^$d/" <<< "$targets" || printf '%s\n' "$rel"
        continue 2
      fi
      [ "$top" = "$d" ] && [ "$rel" != "$top" ] || continue
      index="$dir/$d.md"
      grep -qxF -- "$rel" <<< "$targets" && continue 2
      [ -f "$index" ] || { printf '%s\n' "$rel"; continue 2; }
      grep -qF -- "\`reference/$rel\`" "$index" && continue 2
      dir_part="${rel%/*}"; base="${rel##*/}"
      if [ "$dir_part" != "$d" ]; then
        # the index entry naming the subdirectory: from its line up to the
        # next numbered entry or blank line
        block="$(awk -v s="\`reference/$dir_part/\`" '
          f && (/^[0-9]+\. / || /^$/) { exit }
          index($0, s) { f = 1 }
          f { print }' "$index")"
        grep -qF -- "\`$base\`" <<< "$block" && continue 2
      fi
      printf '%s\n' "$rel"
      continue 2
    done
    grep -qxF -- "$rel" <<< "$targets" || printf '%s\n' "$rel"
  done < <(find "$dir" -type f -name '*.md' | LC_ALL=C sort)
}

# --- the ceiling ------------------------------------------------------------

@test "#1503 the conductor is under its line ceiling" {
  local n
  n="$(grep -c '' "$CONDUCTOR")"
  case "$n" in ''|*[!0-9]*)
    printf 'could not count the conductor: %s\n' "$n" >&2; return 1 ;;
  esac
  if [ "$n" -gt "$CEILING" ]; then
    printf 'SKILL.md is %s lines, over the %s-line ceiling.\n' "$n" "$CEILING" >&2
    printf 'Move the procedure into reference/ rather than raising the ceiling;\n' >&2
    printf 'if the ceiling really must move, say why in the PR.\n' >&2
    return 1
  fi
}

@test "#1503 the ceiling is not vacuous — it is close to the real size" {
  # A ceiling of 100 000 would pass forever and guard nothing. Assert the
  # headroom is real but bounded: the conductor must be within 25% of it, so a
  # future edit that raises the ceiling to buy room has to raise it visibly.
  local n floor
  n="$(grep -c '' "$CONDUCTOR")"
  floor=$(( CEILING * 75 / 100 ))
  if [ "$n" -lt "$floor" ]; then
    printf 'SKILL.md is %s lines but the ceiling is %s — the ceiling has drifted\n' "$n" "$CEILING" >&2
    printf 'far above the real size and no longer constrains anything. Lower it.\n' >&2
    return 1
  fi
}

# --- no restatement ---------------------------------------------------------

@test "#1503 no reference-file heading is restated in the conductor" {
  local restated
  restated="$(_restated_headings "$CONDUCTOR")"
  if [ -n "$restated" ]; then
    printf 'SKILL.md restates reference heading(s) that should live only in reference/:\n%s\n' \
      "$restated" >&2
    return 1
  fi
}

@test "#1503 non-vacuity: a planted copy of a reference heading reds the check" {
  # AC5. Proves the detector is doing work — without this it could be passing
  # because `_ref_headings` returns nothing, or because the comparison never
  # matches anything at all.
  local planted="$BATS_TEST_TMPDIR/skill-with-planted-heading.md" first
  first="$(_ref_headings | head -1)"
  [ -n "$first" ]
  cp "$CONDUCTOR" "$planted"
  printf '\n#### %s\n\nsome restated procedure.\n' "$first" >> "$planted"
  local restated
  restated="$(_restated_headings "$planted")"
  [ -n "$restated" ]
  printf '%s\n' "$restated" | grep -qxF -- "$first"
}

@test "#1503 the reference files really do declare headings to protect" {
  # The control above plants the FIRST heading; this proves the set is the whole
  # roster rather than a single lucky entry, so a reference file that lost its
  # `##` heading (and with it its protection) reds here.
  #
  # SEVEN since #1571: residue.md gained ONE `##` section, stating why condition 2
  # was removed. (The parked-blocker handling that story surfaced is #1581's, not
  # this one's, so it adds no second heading here.) The count is deliberately exact
  # rather than a minimum — a new reference heading is a new protected
  # restatement, and it should be a decision someone made here, not one that
  # arrives unnoticed. (reference/review-loop.md's #1571 note is a PARAGRAPH,
  # not a heading, on purpose: a second `##` there also makes
  # round-boundary-wait.bats' section locator ambiguous.)
  #
  # EIGHT since #1226: the new reference/telemetry.md declares ONE `##` section,
  # *Story telemetry (#1226)*. Its #1226 correction notes in the promotion
  # shards, reference/interactive/remediation.md and
  # reference/interactive/extension-ceiling.md, and review-loop.md are
  # PARAGRAPHS, for the reason above.
  #
  # NINE since #1920: residue.md gained ONE `##` section, *Risk threshold —
  # assess before filing (#1920)*, which amends the frozen residue branch from
  # outside it. Its sub-steps are `###` headings, which this roster does not
  # count, and its pointer at the top of the file is a PARAGRAPH.
  #
  # TEN since epic_strictly_sequential: the new reference/sequential.md declares
  # ONE `##` section, *Strictly sequential mode*; its gate rule is a `###`.
  #
  # Still TEN after #2055, which split review-loop.md into shards: its one `##`
  # heading, *The round protocol*, moved to reference/review-loop/core.md
  # (which `_ref_headings` now reads), and the index left at the old path
  # carries only an `#` title.
  #
  # Still TEN after #2056 split residue.md the same way: its three `##` headings
  # moved to reference/residue/branch.md, condition-2-removed.md and
  # risk-threshold.md, and its index carries only an `#` title.
  #
  # Still TEN after #2057 split promotion.md: its one `##` heading moved to
  # the gate shard, and its index carries only an `#` title.
  #
  # Still TEN after #2058 split interactive.md: its two `##` headings moved to
  # reference/interactive/remediation.md and extension.md, and its index
  # carries only an `#` title.
  #
  # ELEVEN since #1227: the new reference/epic-telemetry.md declares ONE `##`
  # section, *Epic telemetry (#1227)*, the Epic flow's own procedure; its steps
  # are `###`.
  #
  # NINE since #2601: reference/residue/branch.md and condition-2-removed.md were
  # deleted with the residue branch, taking their one `##` heading each; the
  # residue directory keeps only risk-threshold.md's.
  #
  # SIXTEEN since #2857: the new reference/epic-tree.md declares SEVEN `##`
  # sections — *The tree (#2857)*, one per Epic-flow step it extends (E1, E1b,
  # E2, E3, E4 and E5 together) and *The #2695 assumption*.
  #
  # TWENTY since #2920: the new reference/checkpoint.md declares FOUR `##`
  # sections — the checkpoints, resuming from one, the fresh attended run on
  # kept state, and the final commit and the PR.
  #
  # TWENTY-TWO since #2903: the new reference/ask-branches.md declares TWO `##`
  # sections — *The inventory* and RS-09's parked follow-up default.
  #
  # TWENTY-FIVE since #2955: the new reference/readiness-cache.md declares THREE
  # `##` sections — step 0b's stamp check, E1b's, and stamping a fresh verdict.
  #
  # TWENTY-SIX since #2909: reference/ask-branches.md gains RS-06a's fallback
  # review panel default.
  #
  # THIRTY since #2940: the new reference/chain-steps.md declares FOUR `##`
  # sections — the step model, the issue step, the chained refinement step and
  # the questions-pending relay.
  #
  # THIRTY-ONE since #2941: reference/interactive/remediation.md gains *Blockers
  # first in a human-started run (#2941)* after its frozen moved span.
  #
  # THIRTY-TWO since #2942: reference/checkpoint.md gains *The chain queue in a
  # human-started run (#2942)*.
  #
  # THIRTY-THREE since #3079: reference/checkpoint.md gains *Reconciling the
  # test-case bodies before the PR (#3079)*, the procedure §6 points at.
  #
  # THIRTY-FOUR since #3082: reference/epic-tree.md gains *Same-epic siblings
  # in other repos (#3082)*, which step 0a points at.
  #
  # THIRTY-FIVE since #3127: reference/chain-steps/deferred-follow-ups.md
  # carries *A step's deferred follow-ups (#3077)*, moved out of the promotion
  # gate shard, where it was a bold paragraph, not a heading.
  #
  # THIRTY-FOUR since #3146: the promotion gate shard was deleted, taking its
  # one `##` heading.
  #
  # THIRTY-SEVEN since #3213: reference/fail-first.md carries *Detect the bug
  # spec (#3213)*, *The falsifying test first (#3213)* and *Before the PR —
  # record it again and check (#3213)*, which §2 and §6 point at.
  #
  # THIRTY-EIGHT since #3354: reference/ask-branches.md carries *Which document
  # decides (#3354)*, the target-architecture lookup §1 points at.
  #
  # FORTY since #3493: reference/chain-steps/round-handoff.md carries *The round
  # hand-off (#3493)*, and reference/chain-steps/step-records.md *Step records
  # (#2940)*, moved out of chain-steps.md to keep it under the byte cap.
  #
  # FORTY-FOUR since #3548: the new reference/plugin-sync.md declares FOUR `##`
  # sections — the declared points, the check, the stop and the resume.
  #
  # FORTY-FIVE since #3731: the new reference/escalation/drafted-guidance.md
  # carries *Drafted guidance (#3731)*, which reference/escalation.md points at.
  #
  # FIFTY-ONE since #3834: the new reference/blind-tests.md declares SIX `##`
  # sections — adoption, the plugin, the steps before the first edit, the run
  # check, the resume and the record.
  #
  # FIFTY-TWO since #3835: reference/blind-tests.md carries *Disputes (#3835)*,
  # which reference/review-loop/exit-20-awaiting-fix.md points at.
  local n
  n="$(_ref_headings | grep -c .)"
  [ "$n" -eq 52 ]
}

# --- pointers resolve -------------------------------------------------------

@test "#1503 the pointer extractor emits two non-empty fields per pointer" {
  # The heading sweep below `continue`s on a row whose file half does not resolve,
  # so an extractor that emitted the whole pointer as ONE field would make it pass
  # having checked nothing. That is not hypothetical: the first cut used
  # `sed 's/.../\1\t/'`, which emits a literal `t` on BSD sed and was therefore
  # vacuous on exactly the leg the maintainer runs. Pin the SHAPE, so the sweep
  # cannot go quiet again.
  # Over the WHOLE pointer universe, not the conductor alone: the three sweeps
  # below read the reference files too, and a malformed pointer in one of THEM
  # would otherwise vanish before every check — the same disappear-don't-reject
  # failure, closed for one file out of six. The reference files' own pointers
  # live in the connective prose OUTSIDE the byte-frozen sentinels, so the
  # verifier does not cover them either.
  local f h rows=0
  while IFS=$'\t' read -r f h; do
    [ -n "$f" ] || { echo "pointer row has an empty file field"; return 1; }
    [ -n "$h" ] || { echo "pointer row has an empty heading field: $f"; return 1; }
    case "$f" in *.md) : ;; *) echo "pointer file field is not a .md name: $f"; return 1 ;; esac
    rows=$(( rows + 1 ))
  done < <(_all_pointers)
  # EVERY raw pointer occurrence was parsed. Without this, a pointer the
  # extractor cannot match simply disappears and every sweep below reports clean
  # over a smaller set — the failure a widened charset alone does not close,
  # because the next narrowing would reintroduce it silently.
  local raw
  raw="$(_all_raw_pointer_count)" || {
    echo "could not count raw pointer occurrences"; return 1; }
  [ "$rows" -eq "$raw" ] || {
    echo "the skill holds $raw pointer occurrence(s) but the extractor parsed $rows"
    return 1
  }
}

@test "#1503 the skill carries exactly the pointers it is supposed to" {
  # A COUNT, not a floor. `-ge 5` moved WITH a deletion rather than against it:
  # delete a whole pointer line and both `rows` and `raw` drop by one and stay
  # equal, so the completeness check above cannot see it either. With 8 real
  # pointers a floor of 5 let three be deleted silently — and a delegating step
  # that loses its pointer is the failure this file's header calls worse than
  # restating, because the session reaches the step and finds no procedure.
  local rows
  rows="$(_all_pointers | grep -c .)"
  # 8 until #1226 added the two story-telemetry pointers (Step 0 and §7), and 10
  # until the Epic flow pointed at reference/sequential.md (epic_strictly_sequential),
  # and 11 until the Epic flow pointed at its own telemetry procedure (#1227),
  # and 12 until E1, E1b, E3 and E4 each pointed at reference/epic-tree.md (#2857),
  # and 16 until §0a (twice), §3.5 and §5 pointed at reference/checkpoint.md (#2920),
  # and 20 until §6 and §7 pointed at reference/ask-branches.md (#2903),
  # and 22 until §0b and reference/epic-tree.md's E1b pointed at
  # reference/readiness-cache.md (#2955),
  # and 24 until §6 and the exit-2 note pointed at RS-06a in
  # reference/ask-branches.md (#2909),
  # and 26 until §0a, §0b, §2, E1b and E3 pointed at reference/chain-steps.md (#2940),
  # and 31 until chain-steps.md's blocked verdict pointed at remediation.md's
  # *Blockers first* section (#2941), and 32 until remediation.md pointed at its new
  # shard reference/interactive/blockers-first.md (#2941), and 33 until
  # chain-steps.md's step model pointed at checkpoint.md's chain queue (#2942), and 34 until
  # §7 pointed at that chain queue for its human-started exception (#3036), and 35 until
  # §6 pointed at checkpoint.md's test-case body reconciliation (#3079), and 36
  # until chain-steps.md's issue step pointed at its deferred follow-ups shard,
  # reference/chain-steps/deferred-follow-ups.md (#3127), and 37 until §3.5 stopped
  # pointing at the promotion gate shard (#3128), and 36 until subagents.md
  # pointed at its new recovery-arms.md shard (#3293), and 39 until §2 and §6
  # pointed at reference/fail-first.md (#3213), and 40 since §1 points at the
  # target-architecture lookup in reference/ask-branches.md (#3354), and 42 since
  # chain-steps.md points at its round hand-off and step records shards (#3493),
  # and 44 since §3.5 points at reference/review-loop/workflow-round.md and that
  # shard points at round-handoff.md (#3449), and 45 since E3 points at
  # reference/plugin-sync.md's declared points (#3548), and 46 since
  # reference/escalation.md points at reference/escalation/drafted-guidance.md (#3731), and 50
  # since §2, §0a's resume and §6 point at reference/blind-tests.md and telemetry.md
  # points at its record section (#3834), and 51 since
  # reference/review-loop/exit-20-awaiting-fix.md points at blind-tests.md's
  # *Disputes (#3835)*, and 52 since §3.5's `CONVERGED` bullet points there too.
  if [ "$rows" -ne 52 ]; then
    printf 'the skill carries %s pointer(s), expected 52.\n' "$rows" >&2
    printf 'A pointer was added or removed — update this count in the same PR,\n' >&2
    printf 'and check the step that gained or lost one still reaches its procedure.\n' >&2
    _all_pointers >&2
    return 1
  fi
}

@test "#1503 non-vacuity: a pointer whose filename is unconventional is still extracted" {
  # The charset guard. A narrow class does not REJECT a malformed pointer, it
  # makes the row vanish before any check runs — so prove the extractor still
  # emits one for a name outside [a-z-]+, and that the existence check is what
  # rejects it.
  local probe="$BATS_TEST_TMPDIR/odd-name.md" f h rows=0
  printf 'see `reference/review_loop.md` § The round protocol\n' > "$probe"
  while IFS=$'\t' read -r f h; do
    [ "$f" = "review_loop.md" ] || { echo "extracted the wrong file half: $f"; return 1; }
    [ "$h" = "The round protocol" ] || { echo "extracted the wrong heading: $h"; return 1; }
    rows=$(( rows + 1 ))
  done < <(_pointers_of "$probe")
  [ "$rows" -eq 1 ]
  # ...and it does not exist, which is what the sweep is entitled to report
  [ ! -f "$REF_DIR/review_loop.md" ]
}

@test "#1503 every pointer names a reference file that exists" {
  local f h bad=""
  while IFS=$'\t' read -r f h; do
    [ -n "$f" ] || continue
    [ -f "$REF_DIR/$f" ] || bad+="$f (no such file)"$'\n'
  done < <(_all_pointers)
  [ -z "$bad" ] || { printf 'dangling pointer target(s):\n%s\n' "$bad" >&2; return 1; }
}

@test "#1503 every pointer resolves to a heading in the file it names" {
  # AC3. The half that a "file exists" check cannot see: a heading renamed in
  # the reference leaves the pointer aiming into the middle of a file that has
  # no such section, and the session reaching that step finds nothing.
  local f h bad=""
  while IFS=$'\t' read -r f h; do
    [ -n "$f" ] || continue
    [ -f "$REF_DIR/$f" ] || continue   # reported by the test above
    if ! _headings_of "$REF_DIR/$f" | grep -qxF -- "$h"; then
      bad+="$f § $h"$'\n'
    fi
  done < <(_all_pointers)
  [ -z "$bad" ] || { printf 'pointer(s) naming no such heading:\n%s\n' "$bad" >&2; return 1; }
}

@test "#1503 non-vacuity: a pointer at a renamed heading reds the sweep" {
  local probe="$BATS_TEST_TMPDIR/probe.md" f h
  printf 'see `reference/residue/risk-threshold.md` § No Such Heading At All\n' > "$probe"
  local resolved=0
  while IFS=$'\t' read -r f h; do
    _headings_of "$REF_DIR/$f" | grep -qxF -- "$h" && resolved=1
  done < <(_pointers_of "$probe")
  [ "$resolved" -eq 0 ]
  # ...and the same machinery DOES resolve the real thing, so the control is
  # measuring the sweep rather than a broken extractor
  printf 'see `reference/residue/risk-threshold.md` § Risk threshold — assess before filing (#1920)\n' > "$probe"
  resolved=0
  while IFS=$'\t' read -r f h; do
    _headings_of "$REF_DIR/$f" | grep -qxF -- "$h" && resolved=1
  done < <(_pointers_of "$probe")
  [ "$resolved" -eq 1 ]
}

@test "#1503 every reference file is pointed AT by at least one pointer" {
  # An unreferenced reference file is dead prose: nothing in the skill sends a
  # session there, so the procedure it holds is unreachable — the failure mode a
  # move is most likely to produce, and one the pointer sweep above cannot see.
  #
  # The reachable set is the whole pointer union, so reachability here is
  # TRANSITIVE: a reference file pointed at only from another reference file
  # counts. That is true of the tree today (all five are pointed at from the
  # conductor directly), but it does mean a pair of orphans pointing at each
  # other would satisfy this check.
  #
  # Scope since #2055 (see `_unreached_reference_files`): every top-level
  # reference file must be a pointer target; the review-loop/ shards and the
  # index at the old review-loop.md path are judged as one directory.
  local bad
  bad="$(_all_pointers | cut -f1 | sort -u | _unreached_reference_files "$REF_DIR")"
  [ -z "$bad" ] || { printf 'reference file(s) nothing points at:\n%s\n' "$bad" >&2; return 1; }
}

@test "#2055 non-vacuity: an orphan shard, or a shard the index stops listing, reds the reachability sweep" {
  # Both arms of the shard rule, over a COPY of the reference tree with the real
  # pointer targets, so the control exercises the same detector as the sweep.
  local fake="$BATS_TEST_TMPDIR/ref-copy" targets bad
  cp -R "$REF_DIR" "$fake"
  targets="$(_all_pointers | cut -f1 | sort -u)"
  # the unmutated copy is clean, so a red below is the mutation's doing
  bad="$(printf '%s\n' "$targets" | _unreached_reference_files "$fake")"
  [ -z "$bad" ]
  # (a) a shard nothing points at and the index does not list
  printf 'orphan\n' > "$fake/review-loop/orphan.md"
  bad="$(printf '%s\n' "$targets" | _unreached_reference_files "$fake")"
  printf '%s\n' "$bad" | grep -qxF -- 'review-loop/orphan.md'
  rm "$fake/review-loop/orphan.md"
  # (b) a listed shard whose index entry is deleted — one top-level shard and one
  # in the briefs/ subdirectory (listed by basename under its directory entry)
  sed -e '/`reference\/review-loop\/risk-pass\.md`/d' -e 's/`risk\.md`/`gone.md`/' \
    "$REF_DIR/review-loop.md" > "$fake/review-loop.md"
  bad="$(printf '%s\n' "$targets" | _unreached_reference_files "$fake")"
  printf '%s\n' "$bad" | grep -qxF -- 'review-loop/risk-pass.md'
  printf '%s\n' "$bad" | grep -qxF -- 'review-loop/briefs/risk.md'
  # (c) nothing points into review-loop/ at all: the index is unreached too
  bad="$(printf '%s\n' "$targets" | grep -v '^review-loop/' | _unreached_reference_files "$REF_DIR")"
  printf '%s\n' "$bad" | grep -qxF -- 'review-loop.md'
}

@test "#2056 non-vacuity: the residue directory is judged as one unit with its index" {
  local fake="$BATS_TEST_TMPDIR/ref-copy-residue" targets bad
  cp -R "$REF_DIR" "$fake"
  targets="$(_all_pointers | cut -f1 | sort -u)"
  bad="$(printf '%s\n' "$targets" | _unreached_reference_files "$fake")"
  [ -z "$bad" ]
  # (a) an orphan residue shard
  printf 'orphan\n' > "$fake/residue/orphan.md"
  bad="$(printf '%s\n' "$targets" | _unreached_reference_files "$fake")"
  [ "$bad" = 'residue/orphan.md' ]
  rm "$fake/residue/orphan.md"
  # (b) the one shard, with its index entry deleted AND the risk-pass pointer at
  # it dropped: since #2601 that pointer is the only one landing in residue/
  sed '/`reference\/residue\/risk-threshold\.md`/d' "$REF_DIR/residue.md" > "$fake/residue.md"
  bad="$(printf '%s\n' "$targets" | grep -vxF -- 'residue/risk-threshold.md' | _unreached_reference_files "$fake")"
  printf '%s\n' "$bad" | grep -qxF -- 'residue/risk-threshold.md'
  # ...while with only the index entry gone, the pointer still reaches it
  bad="$(printf '%s\n' "$targets" | _unreached_reference_files "$fake")"
  [ -z "$bad" ]
  # (c) nothing points into residue/ at all: the index is unreached too
  bad="$(printf '%s\n' "$targets" | grep -v '^residue/' | _unreached_reference_files "$REF_DIR")"
  printf '%s\n' "$bad" | grep -qxF -- 'residue.md'
}

@test "#2058 non-vacuity: the interactive directory is judged as one unit with its index" {
  local fake="$BATS_TEST_TMPDIR/ref-copy-interactive" targets bad
  cp -R "$REF_DIR" "$fake"
  targets="$(_all_pointers | cut -f1 | sort -u)"
  bad="$(printf '%s\n' "$targets" | _unreached_reference_files "$fake")"
  [ -z "$bad" ]
  # (a) an orphan interactive shard
  printf 'orphan\n' > "$fake/interactive/orphan.md"
  bad="$(printf '%s\n' "$targets" | _unreached_reference_files "$fake")"
  [ "$bad" = 'interactive/orphan.md' ]
  rm "$fake/interactive/orphan.md"
  # (b) a shard the index stops listing, and no pointer names
  sed '/`reference\/interactive\/extension-ceiling\.md`/d' "$REF_DIR/interactive.md" > "$fake/interactive.md"
  bad="$(printf '%s\n' "$targets" | _unreached_reference_files "$fake")"
  [ "$bad" = 'interactive/extension-ceiling.md' ]
  # (c) nothing points into interactive/ at all: the index is unreached too
  bad="$(printf '%s\n' "$targets" | grep -v '^interactive/' | _unreached_reference_files "$REF_DIR")"
  printf '%s\n' "$bad" | grep -qxF -- 'interactive.md'
}

# SKILL.md and escalation.md point straight at reference/interactive/
# extension.md, whose frozen block ends at step 4, so its two unfrozen routes
# are the only way on to steps 5-7 and to the step-5 amendments (#2058).

@test "#2058 extension.md routes on to extension-grant.md, then extension-ceiling.md, read before step 5" {
  local ext="$REF_DIR/interactive/extension.md" before after rest
  grep -qxF -- '<!-- /moved: interactive-extension -->' "$ext"
  before="$(awk '/^<!-- moved: interactive-extension -->$/ {exit} {sub(/^> ?/, ""); print}' "$ext" | LC_ALL=C tr -s '[:space:]' ' ')"
  contains "$before" 'Read the #1576 amendment in `reference/interactive/extension-ceiling.md` BEFORE acting on step 5'
  after="$(awk 'seen {print} /^<!-- \/moved: interactive-extension -->$/ {seen=1}' "$ext" | LC_ALL=C tr -s '[:space:]' ' ')"
  contains "$after" '**Read on, in this order.**'
  contains "$after" '`reference/interactive/extension-ceiling.md`'
  rest="${after%%'`reference/interactive/extension-ceiling.md`'*}"
  contains "$rest" '`reference/interactive/extension-grant.md`'
}

# --- the read-once rule (#2055) ---------------------------------------------
#
# The shards only save tokens if the conductor reads each one once, and reads
# the index's whole order before round 1. Both rules are prose, so a needle
# holds each clause, matched against whitespace-squeezed text so a reflow
# cannot retire a pin.

@test "#2055 the conductor reads each reference file once, and only next_ref adds a read" {
  local skill
  skill="$(LC_ALL=C tr -s '[:space:]' ' ' < "$CONDUCTOR")"
  contains "$skill" '**Read each reference file once (#2055).**'
  contains "$skill" 'A `reference/` file whose text is still in your context is not read again: a re-read only adds its rules a second time.'
  contains "$skill" '**The one exception is `next_ref`.**'
  contains "$skill" 'When it names a file whose text is not in your context, read that file once before acting on the exit.'
  contains "$skill" "Before any step that re-enters the round protocol — the next round's boundary, a panel re-run, or a \`--resume\` invocation — also read every shard in \`reference/review-loop.md\`'s index whose text has left your context, once each, in the index's order."
  contains "$skill" 'A compaction summary that says a file was read does not put its text back in your context.'
  # #2116: the old trigger re-read only the shards AFTER next_ref's position, so
  # an exit-20 resume skipped core.md, scope-block.md, step-1-panel.md and
  # step-2-invocation.md — exactly the shards the next round's boundary needs.
  lacks "$skill" "every later shard in the index's order"
  contains "$skill" 'A `null` `next_ref` names nothing to read.'
  contains "$skill" "relative to this skill's base directory, never to the repo under work."
}

@test "#2055 the review-loop index orders every shard read before round 1, briefs included" {
  # The sentence ends at "step 1." on purpose: an exclusion appended there would
  # skip the conductor halves of briefs/decide.md and briefs/risk.md, which no
  # other shard states.
  local idx
  idx="$(LC_ALL=C tr -s '[:space:]' ' ' < "$REF_DIR/review-loop.md")"
  contains "$idx" "read every shard below in this order before round 1's step 1. The loop's"
  contains "$idx" "The loop's status JSON names the shard each exit needs in \`next_ref\`."
}

# --- the move is still byte-preserving --------------------------------------

@test "#1503 the moved chunks are byte-identical to the pre-move conductor" {
  # AC2, kept as a live seam rather than a PR-only artefact: it is the only
  # thing that can distinguish "moved" from "rewritten while moving", and a
  # later edit inside a moved chunk is exactly what #1431's children will do
  # DELIBERATELY — at which point this test is the record of what changed.
  _require_pre_move_commit
  run zsh "$VERIFY" --base "$PRE_MOVE_SHA" --repo "$REPO_ROOT" --quiet
  [ "$status" -eq 0 ]
}

@test "#1503 the verifier itself reds on a mutated chunk" {
  # The seam above is only worth having if it discriminates. Mutate a moved
  # chunk in a throwaway copy of the tree and show the verifier says so.
  _require_pre_move_commit
  local fake="$BATS_TEST_TMPDIR/fake-repo"
  mkdir -p "$fake/development/skills/resolve-issue"
  cp -R "$REF_DIR" "$fake/development/skills/resolve-issue/reference"
  # A git dir the script can read the base ref through. The script takes ONE
  # --repo for both the object source and the reference tree, so a fake tree
  # needs one of these.
  #
  # In a worktree `.git` is a FILE holding `gitdir: <abs path>`, and copying it
  # is both correct (it still points at the real admin dir) and cheap — which is
  # why the guard below tests the SHAPE explicitly instead of trusting `cp`'s
  # status: `cp -R` succeeds on the file, so a `|| skip` could never fire and the
  # test would silently proceed on a path its own message claimed to skip.
  if [ -e "$REPO_ROOT/.git" ]; then
    cp -R "$REPO_ROOT/.git" "$fake/.git"
  else
    skip "no .git at $REPO_ROOT — cannot stage a throwaway tree"
  fi
  # the mutation must land INSIDE the sentinels to be seen, so splice it in
  python3 - "$fake/development/skills/resolve-issue/reference/interactive/remediation.md" <<'PY'
import io, sys
p = sys.argv[1]
s = io.open(p, encoding="utf-8").read()
assert s.count("Applies **only** with") == 1
s = s.replace("Applies **only** with", "Applies only with", 1)
io.open(p, "w", encoding="utf-8").write(s)
PY
  run zsh "$VERIFY" --base "$PRE_MOVE_SHA" --repo "$fake" --quiet
  [ "$status" -eq 1 ]
}

# --- #3128: a converged run goes straight to §4 -------------------------------

@test "#3128 the conductor's CONVERGED arm goes straight to §4 and offers no promotion" {
  local flat
  flat="$(LC_ALL=C tr -s '[:space:]' ' ' < "$CONDUCTOR")"
  contains "$flat" '**`CONVERGED`** (exit 0) → proceed straight to **§4 (Version bump)**, in every session mode: the run waives every suggestion the loop logged and offers none of them to anyone (#3128). This holds on every path to `CONVERGED`, a granted round of the interactive extension included, and overrides any reference file that still offers the suggestion-promotion phase there: skip that offer and continue to §4.'
  lacks "$flat" 'enable_suggestions'
  lacks "$flat" '--promote '
  lacks "$flat" 'promotion sub-loop'
}

@test "#3128 ARCHITECTURE.md states once that a converged run waives every suggestion" {
  local arch="$REPO_ROOT/ARCHITECTURE.md" flat n
  flat="$(LC_ALL=C tr -s '[:space:]' ' ' < "$arch")"
  contains "$flat" '**A converged run waives every suggestion (#3128)**: the conductor offers no promotion phase in any session mode, so it never hands the loop a `--promote`.'
  lacks "$flat" 'enable_suggestions'
  lacks "$flat" 'promotion phase is a **second, ordinary invocation**'
  n="$(grep -c 'A converged run waives every suggestion' "$arch")"
  [ "$n" -eq 1 ]
}

@test "#3128 the review-loop explanation says a converged run waives every suggestion with no prompt" {
  local flat
  flat="$(LC_ALL=C tr -s '[:space:]' ' ' < "$REPO_ROOT/docs/explanation/review-loop.md")"
  contains "$flat" 'A converged run goes straight on to the version bump and the PR, with no prompt in between.'
  lacks "$flat" 'multi-select any subset'
  lacks "$flat" 'enable_suggestions'
  lacks "$flat" 'turn-off-suggestion-prompts.md'
}

@test "#3128 non-vacuity: the reachability sweep still reds an orphan" {
  local fake="$BATS_TEST_TMPDIR/ref-copy-3128" targets bad
  cp -R "$REF_DIR" "$fake"
  targets="$(_all_pointers | cut -f1 | sort -u)"
  printf 'orphan\n' > "$fake/orphan.md"
  bad="$(printf '%s\n' "$targets" | _unreached_reference_files "$fake")"
  [ "$bad" = 'orphan.md' ]
}
