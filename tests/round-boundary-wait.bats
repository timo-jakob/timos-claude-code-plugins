#!/usr/bin/env bats
#
# #1513: at a round boundary the driver WAITS by ending its turn — it never
# busy-polls for the reviewer panel or the background gate.
#
# WHY THIS FILE EXISTS. The rule's whole content is prose. Nothing in
# `resolve-story-loop.zsh` can see a driving session's turns, and a harness-side
# refusal (a hook that blocks `date +%T`) is explicitly out of scope on the
# story. So the only thing that can catch the rule drifting — or being lost to a
# reflow of the boundary it lives in — is a sweep.
#
# The defect it pins is measured, not theoretical: on session `eb1a0e78`
# (`/development:resolve-issue 1497`) 366 of 1 159 assistant turns were
# `Waiting.` + `Bash: date +%T`, burning 235M of 658M input tokens before the
# run hit the weekly limit mid-round. The session before it, driving the same
# loop without the new boundary prose, polled zero times — so what changed the
# behaviour was the TEXT, which is precisely what a needle sweep can hold.
#
# SHAPE, and why each half earns its place:
#
#   * the NORMATIVE half asserts one banner, exactly once, and that the
#     paragraph under it still carries all three of its parts — end-the-turn,
#     the four banned heartbeats, and the single-bounded-call exception. Pinned
#     as clauses rather than as a heading, because a heading survives having its
#     paragraph gutted;
#   * the POINTER half asserts the two consuming sites carry a pointer and no
#     restatement. Counted, so a pointer that grows back into a copy of the rule
#     reds here — the shape #1496's rule 2 bans, and the shape a fix pass
#     produces;
#   * the SCOPE pointer: #2022's foreground-dispatch carve-out in the Round
#     subagents section names the rule only to say what it governs, and points
#     at it in the same "it is not restated here" form. Counted and pinned like
#     the two consumers, so it can never grow into a third copy;
#   * the DOC half pins `docs/explanation/review-loop.md` BY CONTENT: that it
#     names the rule, and that it points at §3.5 rather than restating it;
#   * a ROSTER TRIPWIRE over `git ls-files '*.md' '*.md.tmpl'`, so a third site
#     naming the rule reds rather than passing in silence. Derived, never
#     transcribed (MAINTAINING.md, *Derive the roster, never transcribe it*);
#   * NON-VACUITY controls that mutate a real site copied into a fixture, one
#     per gap kind the sweep can report.
#
# Needles are normalised through `load prose-lockstep` (#1432) — the shared
# derivation, so emphasis, code ticks and reflows cannot silently retire a pin.
# Every gate needle fits on ONE source line, which `prose_gate_lines` requires;
# the wrap-tolerant clause tests run over `prose_window`, which collapses
# whitespace.
#
# This sweep pins WORDING, not meaning. A substantively-correct rephrase at one
# site reds it, and the red is telling you to reword every site, not to relax
# the needle.

bats_require_minimum_version 1.5.0

load assertions
load prose-lockstep

load resolve-issue-corpus

setup() {
  export HOME="$BATS_TEST_TMPDIR/home"  # the user-level telemetry default stays out of the real ~/.claude (#1972)
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  # #1503 split this skill into a conductor plus reference/*.md. Sweeps that
  # COUNT sites across the skill read the corpus; sweeps that pin WHERE a
  # sentence lives read the one file it lives in. See resolve-issue-corpus.bash.
  CONDUCTOR="$REPO_ROOT/development/skills/resolve-issue/SKILL.md"
  # #2055 split reference/review-loop.md into reference/review-loop/ shards.
  # The normative paragraph and the gate-launch pointer live in core.md, the
  # panel-step pointer and the #2113 carve-out in step-1-panel.md, the #2022
  # scope pointer in subagents.md; INDEX is what review-loop.md became.
  INDEX="$REPO_ROOT/development/skills/resolve-issue/reference/review-loop.md"
  SHARDS="$REPO_ROOT/development/skills/resolve-issue/reference/review-loop"
  CORE="$SHARDS/core.md"
  STEP1="$SHARDS/step-1-panel.md"
  SUBAGENTS="$SHARDS/subagents.md"
  SKILL="$(resolve_issue_corpus "$REPO_ROOT" "$BATS_TEST_TMPDIR/resolve-issue-corpus.md")"
  # #2055: the corpus helper walks reference/*.md flat, so the shards are not in
  # it. Append every shard it did not already list — the COUNTING sweeps below
  # must read every site — and stay idempotent once the helper learns them.
  local _listed _shards _s
  _listed="$(resolve_issue_files "$REPO_ROOT")" || return 1
  _shards="$(find "$SHARDS" -type f -name '*.md' | LC_ALL=C sort)" || return 1
  [ -n "$_shards" ]
  while IFS= read -r _s; do
    grep -qxF -e "$_s" <<< "$_listed" && continue
    cat "$_s" >> "$SKILL" || return 1
    printf '\n' >> "$SKILL" || return 1
  done <<< "$_shards"
  EXPLAIN="$REPO_ROOT/docs/explanation/review-loop.md"

  # The banner of the one normative statement. It carries the issue number, so
  # it can never collide with a pointer, which names the paragraph instead.
  BANNER='How to wait — end the turn (#1513).'
  # What a POINTER looks like: the rule's name plus where it lives, and no rule.
  # Direction-neutral ("this section") on purpose — the paragraph sits between
  # its two consumers, so "above"/"below" would make the two pointers differ and
  # the count below impossible to write.
  POINTER='How to wait (this section) governs the wait'
  # #2022's scope pointer, in the Round subagents section: it carves the
  # conductor's round dispatches out of the rule and points at it. Its own
  # needle, NOT a third use of $POINTER — it does not sit beside the paragraph,
  # so "(this section)" would be false there, and the between-the-pointers pin
  # below would then measure the wrong pair. #2034 narrowed it to the gate
  # alone: a round dispatch that launched in the background is waited on
  # in-turn, never by a turn that ends with no loop armed, which an E3 child
  # conductor — itself a subagent — could never be re-invoked from.
  SCOPE_POINTER='How to wait governs only the gate — it is not restated here'
  # The bare phrase, for the roster tripwire and the SKILL-wide count.
  # Deliberately WITHOUT the issue number, so the tripwire sees a new site that
  # names the rule in prose as readily as one that cites it.
  ROSTER_NEEDLE='How to wait'

  # What a RESTATEMENT looks like — one needle per substantive clause of the
  # paragraph, since a copy built only from the unguarded ones would pass.
  # Wrap-tolerant, so they are only ever used against `prose_window`.
  #
  # NONE of them starts with the pronoun the source happens to use: `lacks`
  # matches literally and `prose-lockstep` deliberately does not fold case, so a
  # needle anchored on a mid-sentence `it` misses the very shape a restatement
  # takes — a SENTENCE, which begins `It does not run …`.
  RESTATEMENT_NEEDLES=(
    'does not run date, sleep, echo, git status or any other heartbeat'
    'one background until loop (#3044)'
    'does not schedule short wake-ups to poll work the harness already tracks'
    'there is nothing left for this turn to do, so end it'
    'arrives as a harness notification that re-invokes you'
    'The gate is not one of these'
    'for a signal the harness does not deliver'
    'Never Monitor for a marker-file wait'
    'One call, never one probe per turn'
    'signal-never-arrived arm instead of blocking again'
  )
}

# Occurrences of the literal $2 in $1's WHOLE normalised body, as a COUNT.
#
# Counted over `prose_body`, which collapses whitespace — NOT over
# `prose_gate_lines`, which is per line. That distinction is the difference
# between a tripwire and a decoration: a mention that happens to wrap between
# `How to` and `wait` is invisible to a per-line matcher, so a fourth naming
# site could land while the "exactly three" pin below still counted three. For a
# COUNT the fail-open direction is under-counting, and every count in this file
# exists to catch an occurrence that should not be there. `prose_gate_lines`
# stays in use for LOCATING windows, where a wrap fails closed instead.
#
# `-i` for the same reason `_roster_hits` uses it: a site may name the rule
# mid-sentence, where the article is lowercase. Without the fold this counting
# half declares such a mention invisible while the roster half declares it a
# site — so a fourth naming site spelled `… how to wait …` would leave the
# "exactly three" tripwire reading three. Under-counting is the fail-open
# direction for every pin here, since each exists to catch an occurrence that
# should not be there.
_hits() {
  local body out rc=0
  body="$(prose_body "$1")" || return 2
  # Only grep's status 1 is a genuine zero. `|| true` would absorb a 2 (an I/O
  # or resource error on the collapsed body) as a clean count of 0 — fail-OPEN
  # for exactly the pins that read 0 as clean.
  out="$(printf '%s\n' "$body" | grep -oiF -e "$2")" || rc=$?
  case "$rc" in
    0) printf '%s\n' "$out" | grep -c . ;;
    1) printf '0\n' ;;
    *) printf '_hits: grep failed (%s)\n' "$rc" >&2; return 2 ;;
  esac
}

# The markdown files under $1 that name the rule, one per line.
#
# Takes a ROOT and a NUL-SEPARATED file list on stdin rather than shelling out
# to git itself, so the non-vacuity control below can drive the same code over a
# synthetic roster instead of writing a decoy site into the repo — a control
# that mutated the repo would leave the real tripwire above testing the
# mutation. NUL-separated because `git ls-files` without `-z` C-quotes any path
# holding a non-ASCII byte, a quote or a backslash, and splits one holding a
# newline: both then fail the existence check and drop out of the roster
# SILENTLY, which is the one direction a tripwire cannot afford.
_roster_hits() {
  local root="$1" needle="$2" f rc
  while IFS= read -r -d '' f; do
    case "$f" in docs/superpowers/*) continue ;; esac
    # -r as well as -f: `grep` never opens the file here — `sed` does, and
    # `grep` reads a pipe — and bats runs no `pipefail`, so an unreadable file
    # would leave `grep` on an empty stream returning 1, i.e. folded into "does
    # not name the rule".
    if [ ! -f "$root/$f" ] || [ ! -r "$root/$f" ]; then
      printf 'roster: listed path is not a readable file: %s\n' "$f" >&2
      return 2
    fi
    rc=0
    # -a so a stray NUL cannot turn a match into "Binary file … matches";
    # -i because a site may name the rule mid-sentence, where the article is
    # lowercase — the shape that would otherwise be a third site in silence.
    # `tr -s '[:space:]' ' '` because this asks a FILE-level question and needs
    # no line numbers: without it a mention wrapped mid-phrase across two lines
    # drops out of the roster silently.
    # captured first, then searched: GNU grep quits at the first match even
    # when its stdout is /dev/null, so a pipe into it races the writer (#1797)
    local flat
    flat="$(sed 's/^[[:space:]]*#[[:space:]]\{0,1\}//' "$root/$f" | tr -d '*`' \
      | tr -s '[:space:]' ' ')"
    grep -qaiF -e "$needle" <<< "$flat" || rc=$?
    case "$rc" in
      0) printf '%s\n' "$f" ;;
      1) ;;
      *) printf 'roster: grep failed (%s) on %s\n' "$rc" "$f" >&2; return 2 ;;
    esac
  done
}

# --- AC1: the normative statement, stated exactly once ----------------------

@test "#1513 AC1 the How to wait paragraph carries its banner, exactly once" {
  # The single-occurrence half of AC1. A second copy is the defect a fix pass
  # produces when it "corrects" a stale restatement by pasting a fixed copy
  # beside the original, so the count is the pin, not mere presence.
  local n
  n="$(_hits "$SKILL" "$BANNER")" || return 1
  case "$n" in ''|*[!0-9]*)
    printf 'count is not a number: %s\n' "$n" >&2; return 1 ;;
  esac
  if [ "$n" -ne 1 ]; then
    printf 'expected exactly 1 occurrence of the banner, found %s\n' "$n" >&2
    return 1
  fi
}

@test "#1513 AC1 the paragraph lives INSIDE the round protocol, between its two pointers" {
  # AC1 says "in 3.5", and both pointers say "(this section)" — a claim that is
  # true only while the paragraph sits between them. Since #1503 the section
  # itself lives in reference/review-loop.md, so the bound is that file's
  # `## The round protocol` heading rather than §3.5's own; the conductor keeps
  # only the invocation contract and a pointer, and the corpus would let the
  # paragraph drift between the two files without reddening anything. Nothing else here asserts
  # POSITION: every locator re-finds the banner wherever it landed, so the whole
  # paragraph could be cut out of 3.5 and pasted under a later heading with every
  # other pin still green — both pointers then aiming at a section that does not
  # hold the rule, and the explanation page's pointer dangling.
  #
  # Needles carry no leading marker: prose_gate_lines strips one comment marker,
  # so a needle spelled with the heading's hashes could never match.
  #
  # #2055 split the section into shards: `## The round protocol` opens core.md,
  # which holds the paragraph and the gate-launch pointer; the panel-step
  # pointer is in step-1-panel.md, which the index orders after core.md.
  local sec next banner ptr first last _v core_at step1_at
  sec="$(prose_gate_lines "$CORE" 'The round protocol')"
  # The paragraph must sit in core.md, so the upper bound is one past that
  # shard's last line — derived, never a transcribed number.
  next="$(( $(grep -c '' "$CORE") + 1 ))"
  banner="$(prose_gate_lines "$CORE" "$BANNER")"
  # One assertion per line, never an `&&` chain: bash's errexit exempts every
  # command in an AND list but the last, so a chained guard whose FIRST operand
  # fails merely returns 1 and the body runs on. The comparisons below then get
  # an empty operand, error with status 2 inside an errexit-exempt `if`
  # condition, and the failure branch is never reached — the test reports ok
  # having asserted nothing. `find-inert-bracket-assertions.zsh` records this
  # shape as caught by NEITHER of its rules (#1067), so it would ship green.
  #
  # The numeric guard earns its place separately: `prose_gate_lines` can return
  # SEVERAL lines, and a two-line locator errors into the same false pass — the
  # state a duplicated banner produces, which is what this pin exists to catch.
  for _v in "$sec" "$next" "$banner"; do
    case "$_v" in ''|*[!0-9]*)
      printf 'locator missing or ambiguous: %s\n' "$_v" >&2; return 1 ;;
    esac
  done
  if [ "$banner" -le "$sec" ] || [ "$banner" -ge "$next" ]; then
    printf 'the paragraph is at line %s, outside the round protocol (%s..%s)\n' \
      "$banner" "$sec" "$next" >&2
    return 1
  fi
  # …and BETWEEN the two pointers, which is the precise claim "(this section)"
  # makes: a paragraph that drifted above the gate-launch step, or below the
  # panel step, would still be inside 3.5 and still read as pointed-at.
  # The first pointer (gate launch) precedes it in core.md; the second (panel
  # step) is in step-1-panel.md, after core.md in the index's read order.
  first="$(prose_gate_lines "$CORE" "$POINTER")"
  last="$(prose_gate_lines "$STEP1" "$POINTER")"
  core_at="$(grep -n 'reference/review-loop/core\.md' "$INDEX" | head -1 | cut -d: -f1)"
  step1_at="$(grep -n 'reference/review-loop/step-1-panel\.md' "$INDEX" | head -1 | cut -d: -f1)"
  for _v in "$first" "$last" "$core_at" "$step1_at"; do
    case "$_v" in ''|*[!0-9]*)
      printf 'pointer locator missing or ambiguous: %s\n' "$_v" >&2; return 1 ;;
    esac
  done
  if [ "$banner" -le "$first" ]; then
    printf 'the paragraph is at line %s, not after the gate-launch pointer (%s)\n' \
      "$banner" "$first" >&2
    return 1
  fi
  if [ "$core_at" -ge "$step1_at" ]; then
    printf 'the index reads step-1-panel.md (%s) before core.md (%s)\n' \
      "$step1_at" "$core_at" >&2
    return 1
  fi
}

@test "#1513 AC1 the paragraph states END THE TURN, not merely that waiting is bad" {
  # The operative instruction. Without it the paragraph can describe the
  # problem at length and never say what to do, which is how the #1497 prose
  # licensed the poll it was meant to prevent.
  local ln body
  ln="$(prose_gate_lines "$CORE" "$BANNER")"
  [ -n "$ln" ]
  # FORWARD-ONLY and paragraph-tight — [banner, banner+18], which is exactly the
  # paragraph. A symmetric span reaches twenty lines back into the attestation
  # paragraph and twenty forward into the panel step, so every clause needle
  # would be satisfiable by prose that is not the rule: move the exception
  # sentence up into the attestation paragraph and these pins stay green while
  # AC1 is false. The AC2 and AC4 pins are forward-only for the same reason.
  body="$(prose_window "$CORE" "$((ln + 9))" 9)"
  contains "$body" 'there is nothing left for this turn to do, so end it'
  # …and what "dispatched" means at a boundary: the round launched or handed
  # off, never the gate's start alone, since the workflow observes the gate
  contains "$body" 'at a boundary, the round launched or handed off, its workflow observing the gate itself'
  # …and WHY ending is safe, which is the fact a driver has to believe before
  # it will stop polling: the notifications bring it back.
  contains "$body" 'arrives as a harness notification that re-invokes you'
  # …and that the claim stops at the reviewers. The gate is launched out of
  # band, so nothing re-invokes the session when it finishes: a paragraph that
  # swept it into the same sentence would send a driver back to ending its turn
  # on a notification that never comes, and the round would never consolidate.
  contains "$body" 'The gate is not one of these'
  contains "$body" 'its completion is the file case below'
}

@test "#1513 AC1 the paragraph bans the four heartbeats BY NAME" {
  # Named, never "no-op commands": the #1497 session ran `date +%T` while
  # satisfying a rule that banned polling in the abstract. A generic ban is
  # what a driver argues its way past; a list of four is not.
  local ln body
  ln="$(prose_gate_lines "$CORE" "$BANNER")"
  [ -n "$ln" ]
  body="$(prose_window "$CORE" "$((ln + 9))" 9)"
  contains "$body" 'it does not run date, sleep, echo, git status or any other heartbeat'
  # the scheduled-wakeup half — a different mechanism, and the one the harness
  # itself calls out; without it the ban reads as being about shell commands
  contains "$body" 'does not schedule short wake-ups to poll work the harness already tracks'
}

@test "#1513 AC1 the paragraph states the single-background-loop EXCEPTION" {
  # The exception is what keeps the rule usable: a driver that may never block
  # in-turn has no way to collect the gate's marker, and would go back to
  # per-turn probes. Pinned with its scope (a signal the harness does not
  # deliver), its bound (one call), and its single sanctioned form — since
  # #3044 a background until loop, never Monitor, whose 30-minute cap stranded
  # a step for hours behind a green gate.
  local ln body
  ln="$(prose_gate_lines "$CORE" "$BANNER")"
  [ -n "$ln" ]
  body="$(prose_window "$CORE" "$((ln + 40))" 40)"
  contains "$body" 'for a signal the harness does not deliver'
  contains "$body" 'it is one background until loop (#3044): one Bash call with run_in_background: true whose command exits once its condition holds'
  # ONE form. The ban is spelled out with its reason, so a later edit cannot
  # bring Monitor back as "also fine".
  contains "$body" 'Never Monitor for a marker-file wait: it caps every bound at thirty minutes'
  # what the turn does once the loop is launched, and the harness behaviour that
  # makes it safe, reconciled with step 2's #811 note
  contains "$body" 'The harness keeps that command running across turns and re-invokes the agent that launched it, a subagent included, when it exits'
  contains "$body" "once the loop is launched the turn ends and the loop's notice resumes it."
  contains "$body" "the loop is only ever the waiter, never the gate's launch: the suite must not die with its waiter."
  # the handle the loop probes is a suite-owned process group, never a pid
  contains "$body" 'gate.pgid holds the id of a process group the launch created for the suite (setsid, or perl'"'"'s setpgrp), never a plain pid and never the reference shape'"'"'s printed pid'
  contains "$body" 'sleep 2; [ -e "$G/gate.done" ] && break'
  contains "$body" 'The two-second re-check before gate-gone covers a launch whose gate.done writer sits outside the group and lands just after it ends.'
  # #3044 AC2: the gate loop ends on BOTH terminal states and says which
  contains "$body" 'The loop exits on every terminal state, never only the happy path, and its last line says which one it reached.'
  # #3044 round 10: the block binds G on its own first line, as the verdict
  # loop binds V, because the waiter starts in a fresh shell
  contains "$body" "G=<the round's gate dir> # the literal path: this call starts in a fresh shell"
  contains "$body" 'until [ -e "$G/gate.done" ]; do'
  contains "$body" 'if ! kill -0 -- "-$(cat "$G/gate.pgid" 2>/dev/null)" 2>/dev/null; then'
  contains "$body" 'echo "gate-gone: the process group ended without gate.done"; exit 3'
  contains "$body" 'echo "gate-done: gate.done exists"'
  # …and only a step waiting before the serial boundary's mint runs that loop;
  # at a concurrent boundary the workflow judges the gate (#3466)
  contains "$body" "At a concurrent boundary the workflow observes and judges it; the gate loop below is only for a step that waits on the gate itself, before the serial boundary's mint."
  # #3519: the serial boundary never reaches step 7, which its own bullet says
  contains "$body" "gate-done means the serial boundary's gate recorded a verdict, read as steps 4 to 6 say, and gate-gone — an unreadable gate.pgid included — is step 4's signal-never-arrived arm."
  lacks "$body" "read as steps 4 to 7 say"
  # …and how the driver learns which way the call ended. The loop's exit status
  # is 0 whether the signal arrived or not, so a rule that says what to do on
  # expiry without saying how to detect it sends a healthy round to report-and-stop.
  contains "$body" 'A call that returns without its signal is not a retry'
  contains "$body" "judge by re-testing the condition, never by the call's exit status"
  # #3044 round 6: the last printed line decides, and a waiter that died re-arms once
  contains "$body" 'decide by the loop'"'"'s last printed line, never by the missing file alone.'
  contains "$body" 'A call that returns with neither line is a waiter that died: re-test both conditions'
  contains "$body" 're-arms the same loop once; a second early return is report-and-stop, and the conductor does not stop the gate or the subagent then.'
  # the bound, spelled as the thing it excludes — the exception is worthless if
  # "one call" can be read as "one call per turn"
  contains "$body" 'One call, never one probe per turn.'
}

# The #2113 carve-out in reference file $1: its wording, and its POSITION. A
# helper rather than an inline body so the non-vacuity control below drives the
# SAME assertion over its mutated fixture, never a hand-written copy of it.
#
# Why it is not in the normative paragraph: that paragraph sits inside the
# byte-frozen `round-protocol-head` span (#1503), and so did the panel step's
# pointer, in `round-protocol-tail`, until #3168 retired that chunk —
# verify-reference-move.zsh reds on a single changed byte in a frozen one. The
# carve-out sits in the #1582 gap, which ends right where the panel step begins:
# the last thing a driver reads before that step's pointer sends it to the
# paragraph's "end it". So the pin is the position as much as the words — moved
# away from the panel step, the carve-out stops meeting the driver at the pointer
# it limits.
_round_dispatch_carveout() {
  #
  # #2055 split the gap: the #1582 scope block is now scope-block.md, and the
  # carve-out heads step-1-panel.md, before the panel step. Until #3168 the step
  # opened with the `round-protocol-tail` sentinel; #3168 retired that chunk, so
  # "in the gap" is now "before the panel step's own first line, with no moved
  # sentinel anywhere in this shard".
  local ln panel body _v
  ln="$(prose_gate_lines "$1" 'The end-the-turn wait that step 1')"
  panel="$(prose_gate_lines "$1" 'Review panel, in-session. Get the dispatch plan (review-dispatch.zsh')"
  for _v in "$ln" "$panel"; do
    case "$_v" in ''|*[!0-9]*)
      printf 'carve-out locator missing or ambiguous: %s\n' "$_v" >&2; return 1 ;;
    esac
  done
  # By WHOLE-LINE match on the raw file, never a prose locator: a header that
  # names a sentinel in backticks would normalise to a hit.
  if grep -qE '^<!-- /?moved: [a-z0-9-]+ -->$' "$1"; then
    printf 'the panel shard carries a moved sentinel again; this pin assumes none (#3168)\n' >&2
    return 1
  fi
  # In the gap, and the gap's LAST prose before the panel step.
  if [ "$ln" -ge "$panel" ]; then
    printf 'the carve-out is at line %s, not before the panel step (%s)\n' "$ln" "$panel" >&2
    return 1
  fi
  if [ "$((panel - ln))" -gt 5 ]; then
    printf 'the carve-out (line %s) is not directly before the panel step (%s)\n' "$ln" "$panel" >&2
    return 1
  fi
  # Forward-only: the carve-out paragraph and nothing past the panel step.
  body="$(prose_window "$1" "$((ln + 2))" 2)"
  contains "$body" "The end-the-turn wait that step 1's pointer names covers a round subagent dispatch only through its loop (#2113)." \
    || return 1
  contains "$body" 'round-panel, round-fix, round-decide or round-risk dispatch that launched in the background' \
    || return 1
  contains "$body" 'is waited on in-turn, as A background round dispatch (Round subagents) says' || return 1
  lacks "$body" 'by ending the turn' || return 1
  # …and it stays a pointer at the #2034 paragraph, never a copy of that wait
  lacks "$body" 'one bounded Monitor call' || return 1
}

@test "#2113 round subagent dispatches are carved out of the end-the-turn wait, before the panel step" {
  # #2034 narrowed the Round subagents scope pointer to "the gate alone", but
  # the panel-dispatch step's frozen pointer still sends a driver to the
  # normative paragraph, whose end-the-turn clause carves out only the gate. An
  # E3 child conductor whose round-panel dispatch launched in the background
  # therefore read "end it" — and, being itself a subagent, returned to its
  # parent mid-round and was never re-invoked.
  _round_dispatch_carveout "$STEP1"
}

# --- AC2: the two consuming sites point, and do not restate -----------------

@test "#1513 AC2 exactly two SKILL.md sites carry the pointer" {
  # The panel-dispatch step and the gate-launch step. A third would mean a
  # consumer was added without being counted; a single one would mean the other
  # lost its pointer to a rewrite.
  local n
  n="$(_hits "$SKILL" "$POINTER")" || return 1
  case "$n" in ''|*[!0-9]*)
    printf 'count is not a number: %s\n' "$n" >&2; return 1 ;;
  esac
  if [ "$n" -ne 2 ]; then
    printf 'expected exactly 2 pointer sites, found %s\n' "$n" >&2
    return 1
  fi
}

@test "#1513 AC2 the phrase appears exactly four times in SKILL.md" {
  # The banner, the two pointers and #2022's scope pointer, and nothing else.
  # This is the tripwire the counts above cannot be: a FIFTH mention that is
  # none of them — a paraphrase in some other step, or a restatement that
  # dropped the pointer wording — passes all of them and reds only here. Counted
  # over the corpus plus the #2055 shards; the split's navigation text (the
  # index and the shard headers) deliberately does not name the rule.
  local n
  n="$(_hits "$SKILL" "$ROSTER_NEEDLE")" || return 1
  case "$n" in ''|*[!0-9]*)
    printf 'count is not a number: %s\n' "$n" >&2; return 1 ;;
  esac
  if [ "$n" -ne 4 ]; then
    printf 'expected 4 mentions of "%s" in SKILL.md (banner + 2 pointers + scope pointer), found %s\n' \
      "$ROSTER_NEEDLE" "$n" >&2
    return 1
  fi
}

@test "#1513 AC2 the panel-dispatch step points at the rule instead of restating it" {
  # Anchored on the step's own heading text, per the #1189 convention — never
  # on a step ordinal, which this epic renumbers.
  local ln body needle
  ln="$(prose_gate_lines "$STEP1" 'Review panel, in-session. Get the dispatch plan (review-dispatch.zsh')"
  [ -n "$ln" ]
  # FORWARD-ONLY, and it is load-bearing: the normative paragraph sits a few
  # lines ABOVE this step, so a symmetric window would satisfy the `contains`
  # from the rule itself and trip the `lacks` on it — a pin that passes whether
  # or not this step points at anything. Centring at `ln + span` makes the
  # window exactly [ln, ln + 2*span].
  body="$(prose_window "$STEP1" "$((ln + 6))" 6)"
  contains "$body" "$POINTER"
  contains "$body" 'it is not restated here'
  for needle in "${RESTATEMENT_NEEDLES[@]}"; do
    lacks "$body" "$needle"
  done
}

@test "#1513 AC2 the gate-launch step points at the rule instead of restating it" {
  # Anchored on "Start the gate out of band" — the landed heading of #1497's
  # gate-launch step. Its body deliberately gives no `run-gate.zsh` invocation,
  # so the invocation could never have been the anchor.
  local ln body needle
  ln="$(prose_gate_lines "$CORE" 'Start the gate out of band, so that it runs without blocking the panel —')"
  [ -n "$ln" ]
  # Forward-only (see the panel pin), and wide: the pointer sits at the far end
  # of a step whose body runs four properties deep, so the window is
  # [ln, ln + 56] and a tighter span would silently stop pinning it.
  body="$(prose_window "$CORE" "$((ln + 28))" 28)"
  contains "$body" "$POINTER"
  contains "$body" 'it is not restated here'
  # #3466 deleted the trigger sentence that sequenced the gate's wait after the
  # panel dispatch: the round workflow observes the gate, after its panel step
  lacks "$body" 'The wait itself begins after step 3'
  # …and replaced it with the trigger the workflow round needs: ending the turn
  # once the gate starts, before the round is launched, stalls the run
  contains "$body" 'The wait begins once the round is launched or handed off, not here'
  for needle in "${RESTATEMENT_NEEDLES[@]}"; do
    lacks "$body" "$needle"
  done
}

@test "#2022 the foreground-dispatch scope pointer points at the rule, exactly once" {
  # Counted, so a second carve-out cannot land beside it uncounted; and the
  # count of four above holds only while this is the fourth mention.
  local n ln body needle
  n="$(_hits "$SKILL" "$SCOPE_POINTER")" || return 1
  case "$n" in ''|*[!0-9]*)
    printf 'count is not a number: %s\n' "$n" >&2; return 1 ;;
  esac
  if [ "$n" -ne 1 ]; then
    printf 'expected exactly 1 scope pointer, found %s\n' "$n" >&2
    return 1
  fi
  # …and it stays a POINTER: anchored on its own lead sentence, forward-only so
  # the window holds the carve-out and not the normative paragraph, and free of
  # every clause a restatement would carry.
  ln="$(prose_gate_lines "$SUBAGENTS" 'A foreground dispatch returns its verdict in the same turn, so the conductor')"
  case "$ln" in ''|*[!0-9]*)
    printf 'scope pointer locator missing or ambiguous: %s\n' "$ln" >&2; return 1 ;;
  esac
  body="$(prose_window "$SUBAGENTS" "$((ln + 3))" 3)"
  contains "$body" "$SCOPE_POINTER"
  # #2034: the background half left the rule, so the pointer must not carry it
  # back — that wording sent an E3 child conductor to end its turn mid-round.
  lacks "$body" 'and a dispatch that did launch in the background'
  for needle in "${RESTATEMENT_NEEDLES[@]}"; do
    lacks "$body" "$needle"
  done
}

# --- AC4: the documentation site, pinned by content -------------------------

@test "#1513 AC4 the review-loop explanation names the rule and points at §3.5" {
  local ln body needle
  ln="$(prose_gate_lines "$EXPLAIN" 'The wait between the two is a turn boundary, not a poll.')"
  [ -n "$ln" ]
  # FORWARD-ONLY, for the reason the AC2 pins give. What makes the needle below
  # safe is stated once, where the needle is; this span is the second guard.
  body="$(prose_window "$EXPLAIN" "$((ln + 6))" 6)"
  # what the rule IS — without this the page names it and points at §3.5 while
  # saying nothing about what it does
  contains "$body" 'the driver ends its turn'
  contains "$body" 'comes back as a harness notification that re-invokes it'
  # #3455: what is launched is the round's workflow, and one result comes back
  contains "$body" "Having started the gate and launched the round's workflow, the driver ends its turn: the round's result comes back"
  lacks "$body" "every reviewer's result"
  # the page must not sweep the gate into that clause either — the same defect
  # as the SKILL pin above, in the voice a reader meets first
  contains "$body" 'The background suite is the one thing nothing announces'
  # …and the half that carries the operative instruction. Without it the page
  # can keep the "nothing announces it" clause and still tell a reader to watch
  # the suite, contradicting the rule it claims to defer to.
  contains "$body" "so the round's workflow waits for it and its verdict comes back inside the round's result; the driver starts no waiter of its own"
  # …and why it is a cost rule, which is the half that makes it non-negotiable
  contains "$body" 'a third of its turns and a third of its input tokens'
  # ONE needle, carrying the pointer and the disclaimer together. It is the
  # POINTER half that makes it unique, not the pronoun: the fix-pass paragraph
  # ends in the same singular "…restates it.", so a bare 'nothing here restates
  # it' would be satisfied by that one the moment this window widened.
  contains "$body" "§3.5's How to wait, and nothing here restates it"
  # …and it really does not restate it
  for needle in "${RESTATEMENT_NEEDLES[@]}"; do
    lacks "$body" "$needle"
  done
}

@test "#1513 AC4 the explanation names the rule exactly once" {
  local n
  n="$(_hits "$EXPLAIN" "$ROSTER_NEEDLE")" || return 1
  case "$n" in ''|*[!0-9]*)
    printf 'count is not a number: %s\n' "$n" >&2; return 1 ;;
  esac
  if [ "$n" -ne 1 ]; then
    printf 'expected exactly 1 mention in the explanation, found %s\n' "$n" >&2
    return 1
  fi
}

# --- roster tripwire --------------------------------------------------------

@test "#1513 exactly four tracked markdown sites name the rule" {
  # Derived, not transcribed. `docs/superpowers/` is vendored and restates
  # nothing of ours — the same exclusion the sibling sweeps use. SHIPPED
  # TEMPLATES are in scope: `approver-policy-core.md.tmpl` already restates
  # review-loop rules, so a copy landing there is exactly the third site this
  # tripwire exists to see.
  local hits n raw
  # Probe git first. `&&` binds looser than `|`, so a failed `git ls-files`
  # inside the pipeline would leave the status of `_roster_hits` (0 over empty
  # stdin) and the test would red as "found 0" — sending the reader to hunt a
  # deleted mention that never happened.
  git -C "$REPO_ROOT" rev-parse --show-toplevel >/dev/null 2>&1 || {
    printf 'not a git worktree, cannot derive the roster: %s\n' "$REPO_ROOT" >&2
    return 1
  }
  # Capture the helper's OWN status. Piping it straight into `sort -u` would
  # hand the substitution sort's status (always 0), so a `return 2` mid-walk —
  # an unreadable path — would leave the hits it had already printed and the
  # count could still read 2.
  raw="$(_roster_hits "$REPO_ROOT" "$ROSTER_NEEDLE" \
    < <(cd "$REPO_ROOT" && git -c core.quotePath=false ls-files -z '*.md' '*.md.tmpl'))" \
    || return 1
  # `sort -u`: a conflicted index lists a path once per STAGE, which would
  # otherwise report more sites while nothing drifted.
  hits="$(printf '%s\n' "$raw" | sort -u)"
  n="$(printf '%s\n' "$hits" | grep -c . || true)"
  case "$n" in ''|*[!0-9]*)
    printf 'roster tripwire: grep produced no count\n' >&2; return 1 ;;
  esac
  # #2055 split review-loop.md into shards: its one site became the banner and
  # gate-launch pointer (core.md), the panel-step pointer (step-1-panel.md) and
  # the #2022 scope pointer (subagents.md) — three files where there was one, so
  # four sites in all. The index (review-loop.md) does not name the rule.
  if [ "$n" -ne 4 ]; then
    printf 'expected 4 markdown sites naming the rule, found %s:\n%s\n' "$n" "$hits" >&2
    return 1
  fi
  # …and they are the roster the story named, so a swap reds here too. -F
  # because an unanchored `.` in a path is a regex wildcard.
  # #1503 moved the review-loop procedure into reference/*.md, so the roster
  # names those files where the text now lives — the same sites, re-homed.
  printf '%s\n' "$hits" | grep -qxF 'development/skills/resolve-issue/reference/review-loop/core.md'
  printf '%s\n' "$hits" | grep -qxF 'development/skills/resolve-issue/reference/review-loop/step-1-panel.md'
  printf '%s\n' "$hits" | grep -qxF 'development/skills/resolve-issue/reference/review-loop/subagents.md'
  printf '%s\n' "$hits" | grep -qxF 'docs/explanation/review-loop.md'
}

# --- non-vacuity ------------------------------------------------------------
#
# Each control mutates a REAL site copied into $BATS_TEST_TMPDIR and shows the
# corresponding assertion reds. Fixtures rather than the repo, so a control can
# never leave a decoy behind for the tripwire above to measure.

@test "#1513 AC3 non-vacuity: a SECOND How to wait paragraph reds the single-occurrence pin" {
  # AC3, and the exact defect this file exists to catch. The fixture plants the
  # paragraph WITHOUT its surrounding step, which is the shape a fix pass
  # produces: it copies the rule it is obeying, not the section around it.
  local F="$BATS_TEST_TMPDIR/skill-doubled.md" n
  cp "$SKILL" "$F"
  {
    printf '\n**How to wait — end the turn (#1513).** Once the boundary has dispatched\n'
    printf 'there is nothing left for this turn to do, so end it.\n'
  } >> "$F"
  n="$(_hits "$F" "$BANNER")" || return 1
  case "$n" in ''|*[!0-9]*)
    printf 'count is not a number: %s\n' "$n" >&2; return 1 ;;
  esac
  if [ "$n" -ne 2 ]; then
    printf 'the doubled fixture should show 2 banners, showed %s\n' "$n" >&2
    return 1
  fi
  # …and the bare-phrase tripwire sees it too, so a planted copy that dropped
  # the issue number would still be caught
  n="$(_hits "$F" "$ROSTER_NEEDLE")" || return 1
  case "$n" in ''|*[!0-9]*)
    printf 'count is not a number: %s\n' "$n" >&2; return 1 ;;
  esac
  [ "$n" -eq 5 ]
  # …including one whose phrase WRAPS mid-source-line, the shape a per-line
  # count cannot see at all. This is the control for counting over the collapsed
  # body rather than line by line: without it, a fourth naming site could land
  # green simply by falling across a reflow.
  {
    printf '\nthe section headed **How to\n'
    printf 'wait** states the rule again here.\n'
  } >> "$F"
  n="$(_hits "$F" "$ROSTER_NEEDLE")" || return 1
  case "$n" in ''|*[!0-9]*)
    printf 'count is not a number: %s\n' "$n" >&2; return 1 ;;
  esac
  if [ "$n" -ne 6 ]; then
    printf 'a wrapped mention was not counted: expected 6, found %s\n' "$n" >&2
    return 1
  fi
}

@test "#1513 non-vacuity: a consuming site that loses its pointer reds the count" {
  local F="$BATS_TEST_TMPDIR/skill-pointer-lost.md" n
  # drop the FIRST pointer line only, leaving the other site intact
  awk 'BEGIN{dropped=0}
       dropped==0 && index($0, "**How to wait** (this section) governs the wait") > 0 { dropped=1; next }
       { print }' "$SKILL" > "$F"
  n="$(_hits "$F" "$POINTER")" || return 1
  case "$n" in ''|*[!0-9]*)
    printf 'count is not a number: %s\n' "$n" >&2; return 1 ;;
  esac
  [ "$n" -eq 1 ]
}

@test "#1513 non-vacuity: a pointer that grows back into a RESTATEMENT reds" {
  # The #1496 rule-2 shape: a pointer site that "helpfully" inlines the rule.
  # Without this control the pointer tests would pass on a site carrying both.
  #
  # The planted text is a SENTENCE — capitalised, as a restatement really is —
  # and the assertion is `${RESTATEMENT_NEEDLES[i]}` itself rather than a
  # hand-written copy. Both matter: a control that asserts its own spelling can
  # go green while the pin it claims to validate would not fire on the very
  # mutation just planted, which is how the first draft of this file shipped a
  # needle anchored on a lowercase mid-sentence pronoun.
  local F="$BATS_TEST_TMPDIR/skill-restated.md" ln body needle
  awk '{ print }
       index($0, "governs the wait — it is not restated here") > 0 && n == 0 {
         n = 1
         print "   It does not run date, sleep, echo, git status or any other heartbeat"
         print "   to hold itself open, and it does not schedule short wake-ups to poll"
         print "   work the harness already tracks. Once dispatched there is nothing left"
         print "   for this turn to do, so end it: every reviewer'"'"'s result arrives as a"
         print "   harness notification that re-invokes you. The gate is not one of these,"
         print "   so the wait for a signal the harness does not deliver is one"
         print "   background until loop (#3044). Never Monitor for a marker-file wait."
         print "   One call, never one probe per turn — then take the boundary'"'"'s own"
         print "   signal-never-arrived arm instead of blocking again." }' \
    "$CORE" > "$F"
  ln="$(prose_gate_lines "$F" 'Start the gate out of band, so that it runs without blocking the panel —')"
  [ -n "$ln" ]
  # the same forward-only window the real pin uses, or the control would be
  # measuring the normative paragraph rather than the mutation
  body="$(prose_window "$F" "$((ln + 28))" 28)"
  # `contains`, deliberately: this asserts the mutation is VISIBLE to the same
  # window the real pin runs `lacks` over — which is what makes that `lacks`
  # meaningful rather than vacuous.
  #
  # EVERY needle, over the array itself rather than hand-written copies. Both
  # halves earn their place: a needle exercised only by the three `lacks` loops
  # has never been shown capable of FIRING, so one that mis-transcribes the
  # source — a hyphen dropped, a word reflowed — sits in the array permanently
  # green and permanently dead; and a control asserting its own spelling can
  # pass while the pin it claims to validate would miss the very text just
  # planted.
  for needle in "${RESTATEMENT_NEEDLES[@]}"; do
    contains "$body" "$needle"
  done
}

@test "#2113 non-vacuity: a removed or relocated carve-out reds the pin" {
  # Two mutations, one per half of the pin, each asserted on the real helper's
  # status. REMOVED: the paragraph cut, the shape a "tidy" of the gap produces.
  #
  # #2055: the carve-out lives in step-1-panel.md, so every fixture mutates that
  # shard. The gap it heads used to begin with the #1582 scope block, now
  # scope-block.md, so "moved to the top of the gap" is re-derived as that
  # block's opening paragraph landing between the carve-out and the sentinel.
  local F="$BATS_TEST_TMPDIR/step1-no-carveout.md" G="$BATS_TEST_TMPDIR/step1-moved-carveout.md"
  local H="$BATS_TEST_TMPDIR/step1-pushed-carveout.md" rc scope_para
  perl -0pe 's/\*\*The end-the-turn wait that step 1.*?\(Round subagents\) says\.\n\n//s' "$STEP1" > "$F"
  # the mutation really happened — else the red below would prove nothing
  if cmp -s "$STEP1" "$F"; then
    printf 'removal fixture is identical to the source\n' >&2
    return 1
  fi
  rc=0
  _round_dispatch_carveout "$F" 2>/dev/null || rc=$?
  if [ "$rc" -ne 1 ]; then
    printf 'expected the pin to fail (1) on the removal fixture, got %s\n' "$rc" >&2
    return 1
  fi
  # RELOCATED past the panel step, to the end of the shard, wording intact —
  # the words pass, so only the position half (before the panel step) can red it.
  perl -0pe 's/(\*\*The end-the-turn wait that step 1.*?\(Round subagents\) says\.\n\n)//s and $p = $1;
             s/\z/\n$p/' "$STEP1" > "$G"
  if cmp -s "$STEP1" "$G"; then
    printf 'relocation fixture is identical to the source\n' >&2
    return 1
  fi
  rc=0
  _round_dispatch_carveout "$G" 2>/dev/null || rc=$?
  if [ "$rc" -ne 1 ]; then
    printf 'expected the pin to fail (1) on the relocation fixture, got %s\n' "$rc" >&2
    return 1
  fi
  # PUSHED to the top of the gap: the scope block's opening paragraph planted
  # between the carve-out and the panel step — still in the gap, still before
  # the panel step, so only the directly-before half can red it.
  # the first paragraph after the shard's header comment, however many lines
  # that header wraps to
  scope_para="$(awk '!hdr { if (/-->$/) hdr = 1; next }
                     /^$/ { if (seen) exit; next }
                     { seen = 1; print }' "$SHARDS/scope-block.md")"
  [ "$(printf '%s\n' "$scope_para" | grep -c .)" -gt 5 ]
  SCOPE_PARA="$scope_para" perl -0pe \
    's/(^1\. \*\*Review panel, in-session\.\*\*)/$ENV{SCOPE_PARA}\n\n$1/m' "$STEP1" > "$H"
  if cmp -s "$STEP1" "$H"; then
    printf 'push-up fixture is identical to the source\n' >&2
    return 1
  fi
  rc=0
  _round_dispatch_carveout "$H" 2>/dev/null || rc=$?
  if [ "$rc" -ne 1 ]; then
    printf 'expected the pin to fail (1) on the push-up fixture, got %s\n' "$rc" >&2
    return 1
  fi
}

@test "#1513 non-vacuity: a doc site that loses its §3.5 pointer reds" {
  local F="$BATS_TEST_TMPDIR/explain-no-pointer.md" ln body
  sed "s/§3.5's \*\*How to wait\*\*/elsewhere/" "$EXPLAIN" > "$F"
  ln="$(prose_gate_lines "$F" 'The wait between the two is a turn boundary, not a poll.')"
  [ -n "$ln" ]
  body="$(prose_window "$F" "$ln" 12)"
  lacks "$body" "§3.5's How to wait"
}

@test "#1513 non-vacuity: the roster tripwire counts a third site" {
  # Drives the SAME derivation over a synthetic roster, so the count really is
  # what the tripwire reads — not a restatement of the number 2. The third site
  # spells the rule with emphasis INSIDE the phrase, the fourth is a shipped
  # TEMPLATE, the fifth names it mid-sentence and the sixth WRAPS it across two
  # lines: four shapes a raw-bytes, `*.md`-only, per-line derivation misses.
  local D="$BATS_TEST_TMPDIR/roster" n raw
  mkdir -p "$D/docs/superpowers"
  printf 'How to wait\n' > "$D/one.md"
  printf 'How to wait\n' > "$D/two.md"
  printf 'see **How to wait** for the rule\n' > "$D/three.md"
  printf '# How to wait\n' > "$D/four.md.tmpl"
  printf 'the boundary explains how to wait for both\n' > "$D/five.md"
  printf 'the section headed How to\nwait states the rule\n' > "$D/six.md"
  # the vendored tree is excluded even when it names the rule
  printf 'How to wait\n' > "$D/docs/superpowers/vendored.md"
  raw="$(_roster_hits "$D" "$ROSTER_NEEDLE" \
    < <(printf '%s\0' one.md two.md three.md four.md.tmpl five.md six.md \
          docs/superpowers/vendored.md))" || return 1
  n="$(printf '%s\n' "$raw" | grep -c . || true)"
  case "$n" in ''|*[!0-9]*)
    printf 'roster control: grep produced no count\n' >&2; return 1 ;;
  esac
  if [ "$n" -ne 6 ]; then
    printf 'expected 6 synthetic roster hits, found %s\n' "$n" >&2
    return 1
  fi
}

# --- #3044: no marker-file wait prescribes Monitor -----------------------------
#
# Monitor caps every bound at thirty minutes and returns at once, and a step
# whose turn ended on one that expired was never woken (the #3040 run idled
# three hours behind a green gate). The round protocol's shards and the two
# step agents are where a marker-file wait is prescribed, so in those files
# every mention of Monitor must be a ban: each occurrence is preceded by
# "never". Counted over the normalised body (`prose_body`), so emphasis, code
# ticks and a reflow cannot hide a mention. The frontmatter `tools:` line is
# excluded: it grants the tool, which the bounded-wait.zsh PR and issue waits
# elsewhere still use, and prescribes no wait.

# Prints "<file>: <Monitor mentions> <negated mentions>" for each file whose two
# counts differ; prints nothing when every mention is a ban.
_monitor_not_banned() {
  local f body total neg
  for f in "$@"; do
    body="$(sed '/^tools:/d' "$f" > "$BATS_TEST_TMPDIR/monitor-sweep.md" \
      && prose_body "$BATS_TEST_TMPDIR/monitor-sweep.md")" || return 2
    total="$(printf '%s' "$body" | grep -o 'Monitor' | wc -l | tr -d ' ')"
    neg="$(printf '%s' "$body" | grep -oE '[Nn]ever Monitor' | wc -l | tr -d ' ')"
    [ "$total" -eq "$neg" ] || printf '%s: %s %s\n' "$f" "$total" "$neg"
  done
}

_monitor_sweep_files() {
  find "$SHARDS" -type f -name '*.md' | LC_ALL=C sort
  printf '%s\n' "$INDEX" \
    "$REPO_ROOT/development/agents/resolve-step.md" \
    "$REPO_ROOT/development/agents/refine-step.md"
}

@test "#3044 AC4 no round-protocol shard or step agent prescribes Monitor for a marker-file wait" {
  local files out
  files="$(_monitor_sweep_files)"
  [ -n "$files" ]
  # the four sites the story rewrote are in the sweep
  grep -qxF -- "$CORE" <<< "$files"
  grep -qxF -- "$SUBAGENTS" <<< "$files"
  grep -qxF -- "$REPO_ROOT/development/agents/resolve-step.md" <<< "$files"
  grep -qxF -- "$REPO_ROOT/development/agents/refine-step.md" <<< "$files"
  local -a arr=()
  local _l
  while IFS= read -r _l; do arr+=("$_l"); done <<< "$files"
  out="$(_monitor_not_banned "${arr[@]}")" || return 1
  if [ -n "$out" ]; then
    printf 'a Monitor mention that is not a ban (file: mentions negated):\n%s\n' "$out" >&2
    return 1
  fi
  # …and each rewritten site does carry the ban, so the sweep is not vacuous
  local f
  for f in "$CORE" "$SUBAGENTS" "$REPO_ROOT/development/agents/resolve-step.md" \
           "$REPO_ROOT/development/agents/refine-step.md"; do
    prose_body "$f" | grep -qE '[Nn]ever Monitor' || {
      printf '%s no longer bans Monitor\n' "$f" >&2; return 1; }
  done
}

@test "#3044 AC4 the step agents and subagents.md prescribe the background until loop" {
  local f
  for f in "$REPO_ROOT/development/agents/resolve-step.md" "$REPO_ROOT/development/agents/refine-step.md"; do
    contains "$(prose_body "$f")" 'with one background Bash until loop, never Monitor and never a foreground poll (#3044)'
  done
  local body
  body="$(prose_body "$SUBAGENTS")"
  contains "$body" 'one background until loop on that file, never Monitor and never a foreground Bash poll (#3044)'
  contains "$body" 'echo "verdict-stalled: $V"; exit 3;'
  contains "$body" 'echo "verdict-written: $V"'
  contains "$body" 'The bound is an elapsed-time ceiling inside the loop'
}

@test "#3044 AC3 round step 4 no longer claims a full suite runs in minutes" {
  local body ln
  body="$(prose_body "$CORE")"
  lacks "$body" 'a full suite runs minutes, not hours'
}

@test "#3044 AC4 non-vacuity: restoring one Monitor sentence reds the sweep" {
  # Each mutation restores the exact sentence the story removed from one site.
  local D="$BATS_TEST_TMPDIR/monitor-mutants" out
  mkdir -p "$D"
  local rs="$D/resolve-step.md" rf="$D/refine-step.md" co="$D/core.md" sa="$D/subagents.md"
  cp "$REPO_ROOT/development/agents/resolve-step.md" "$rs"
  printf 'Wait with one bounded Monitor call, never a Bash poll.\n' >> "$rs"
  cp "$REPO_ROOT/development/agents/refine-step.md" "$rf"
  printf 'Wait with one bounded\nMonitor call, never a Bash poll.\n' >> "$rf"
  cp "$CORE" "$co"
  printf 'and it is **one bounded\nblocking call**: `Monitor`, with a timeout generous enough for the wait.\n' >> "$co"
  cp "$SUBAGENTS" "$sa"
  printf 'with one bounded `Monitor` call for that file, never a Bash poll.\n' >> "$sa"
  local f
  for f in "$rs" "$rf" "$co" "$sa"; do
    out="$(_monitor_not_banned "$f")" || return 1
    [ -n "$out" ] || { printf 'the sweep missed the restored sentence in %s\n' "$f" >&2; return 1; }
  done
  # …and the unmutated originals are clean, so the red is the mutation's
  out="$(_monitor_not_banned "$CORE" "$SUBAGENTS" \
    "$REPO_ROOT/development/agents/resolve-step.md" "$REPO_ROOT/development/agents/refine-step.md")" || return 1
  [ -z "$out" ]
}

# --- #3044 AC2: the gate loop, DRIVEN ----------------------------------------
# The loop is extracted from core.md as written, so the text a driver copies is
# the code under test. Its G placeholder is substituted with the gate dir ($1),
# as a driver substitutes it, and its poll interval is shortened, so the cases
# run in well under a second each.
_gate_loop() {
  awk '
    /The \*\*gate loop\*\*, with/ { armed = 1 }
    armed && /^```bash$/      { inside = 1; next }
    inside && /^```$/         { exit }
    inside                    { print }
  ' "$CORE" | sed -e "s|^G=<the round's gate dir>|G=\"$1\"|" \
    -e 's/sleep 20$/sleep 0.1/' -e 's/sleep 2; /sleep 0.1; /'
}

@test "#3044 AC2 the gate loop is extracted from core.md, with both exit lines" {
  local code first
  code="$(_gate_loop /x/g)"
  [ -n "$code" ]
  # the block's first line binds G, so a verbatim copy never runs with it unset
  first="$(printf '%s\n' "$code" | head -n 1)"
  [ "${first%%#*}" = 'G="/x/g"   ' ]
  contains "$code" 'until [ -e "$G/gate.done" ]; do'
  contains "$code" 'echo "gate-gone: the process group ended without gate.done"; exit 3'
  contains "$code" 'echo "gate-done: gate.done exists"'
}

@test "#3044 AC2 the gate loop ends gate-done when gate.done is already there" {
  local G="$BATS_TEST_TMPDIR/g-done"
  mkdir -p "$G"; : > "$G/gate.done"
  run bash -c "$(_gate_loop "$G")"
  [ "$status" -eq 0 ]
  [ "$output" = "gate-done: gate.done exists" ]
}

@test "#3044 AC2 the gate loop waits on a live process group, then ends gate-done" {
  local G="$BATS_TEST_TMPDIR/g-live"
  mkdir -p "$G"
  # A live process group of its own: perl puts a sleeper in a new group and
  # prints that group's id, which stands in for the detached gate's handle.
  # The parent sets the group too, before printing, so the group exists before
  # anything reads gate.pgid — the child's own setpgrp may not have run yet.
  perl -e 'if (my $p = fork) { setpgrp($p, $p); print "$p\n"; exit 0 } setpgrp(0, 0); exec "sleep", "30"' > "$G/gate.pgid"
  local pg; pg="$(cat "$G/gate.pgid")"
  kill -0 -- "-$pg"
  ( sleep 1; : > "$G/gate.done" ) &
  run bash -c "$(_gate_loop "$G")"
  kill -- "-$pg" 2>/dev/null || true
  [ "$status" -eq 0 ]
  [ "$output" = "gate-done: gate.done exists" ]
}

@test "#3044 AC2 the gate loop ends gate-gone when the process group dies without gate.done" {
  local G="$BATS_TEST_TMPDIR/g-gone"
  mkdir -p "$G"
  perl -e 'if (my $p = fork) { setpgrp($p, $p); print "$p\n"; exit 0 } setpgrp(0, 0); exec "sleep", "1"' > "$G/gate.pgid"
  run bash -c "$(_gate_loop "$G")"
  [ "$status" -eq 3 ]
  [ "$output" = "gate-gone: the process group ended without gate.done" ]
  [ ! -e "$G/gate.done" ]
}

@test "#3044 AC2 the gate loop ends gate-done when gate.done lands just after the group ends" {
  # The grace re-check, driven: a `kill` stub stands in for a group that has
  # just ended (returns 1) and for a gate.done writer outside it that lands at
  # that moment (creates the file). Without the re-check, or with it after the
  # gate-gone echo, the loop reports a finished gate as gone.
  local G="$BATS_TEST_TMPDIR/g-late"
  mkdir -p "$G"
  echo 4242 > "$G/gate.pgid"
  run bash -c 'kill() { : > "$G/gate.done"; return 1; }; '"$(_gate_loop "$G")"
  [ "$status" -eq 0 ]
  [ "$output" = "gate-done: gate.done exists" ]
}

@test "#3044 AC2 the gate loop ends gate-gone when gate.pgid is missing" {
  local G="$BATS_TEST_TMPDIR/g-nopgid"
  mkdir -p "$G"
  run bash -c "$(_gate_loop "$G")"
  [ "$status" -eq 3 ]
  [ "$output" = "gate-gone: the process group ended without gate.done" ]
}

@test "#3044 round 10 the gate loop refuses an unset G with exit 2, never as gate-gone" {
  # A driver that leaves G empty must not read as a dead gate: gate-gone sends
  # the round to the signal-never-arrived arm, which stops a healthy suite.
  run env -u G bash -c "$(_gate_loop "")"
  [ "$status" -eq 2 ]
  [ -n "$output" ]
  lacks "$output" 'gate-gone'
}

# --- #3044: the verdict-file loop, DRIVEN -------------------------------------
# Extracted from subagents.md as written; the placeholders are substituted with
# a temp path ($1) and a bound in seconds ($2), and the poll is shortened.
_verdict_loop() {
  awk '
    /printing `verdict-stalled`:/ { armed = 1 }
    armed && /^```bash$/          { inside = 1; next }
    inside && /^```$/             { exit }
    inside                        { print }
  ' "$SUBAGENTS" \
    | sed -e "s|<work-dir>/verdict-<R>-<kind>.json|$1|" \
          -e "s|<bound in seconds>|$2|" -e 's/sleep 15$/sleep 0.1/'
}

@test "#3044 the verdict-file loop is extracted from subagents.md, placeholders substituted" {
  local code
  code="$(_verdict_loop /x/v.json 7)"
  contains "$code" 'V=/x/v.json end=$(( $(date +%s) + 7 ))'
  contains "$code" 'until [ -e "$V" ]; do'
  contains "$code" 'sleep 0.1'
  lacks "$code" '<'
}

@test "#3044 the verdict-file loop ends verdict-written when the file is already there" {
  local V="$BATS_TEST_TMPDIR/verdict-1-fix.json"
  : > "$V"
  run bash -c "$(_verdict_loop "$V" 5)"
  [ "$status" -eq 0 ]
  [ "$output" = "verdict-written: $V" ]
}

@test "#3044 the verdict-file loop waits within its bound, then ends verdict-written" {
  local V="$BATS_TEST_TMPDIR/verdict-1-panel.json"
  ( sleep 1; : > "$V" ) &
  run bash -c "$(_verdict_loop "$V" 5)"
  [ "$status" -eq 0 ]
  [ "$output" = "verdict-written: $V" ]
}

@test "#3044 the verdict-file loop ends verdict-stalled once its bound passes" {
  local V="$BATS_TEST_TMPDIR/verdict-1-risk.json"
  run bash -c "$(_verdict_loop "$V" 1)"
  [ "$status" -eq 3 ]
  [ "$output" = "verdict-stalled: $V" ]
  [ ! -e "$V" ]
}

@test "#3044 a subagent ends its turn once the loop is armed, and the harness re-invokes it" {
  contains "$(prose_body "$SUBAGENTS")" 'That is an ending with no loop armed: once the loop is launched the turn ends, and the harness re-invokes the conductor, a subagent included, when the loop exits.'
  local f
  for f in "$REPO_ROOT/development/agents/resolve-step.md" "$REPO_ROOT/development/agents/refine-step.md"; do
    # the step agents point at that one rule; their only turn-ending exception is the wait below
    contains "$(prose_body "$f")" 'is waited on in-turn says; follow it as written, its turn ending and its retry included.'
    lacks "$(prose_body "$f")" 'The ending forbidden above'
    lacks "$(prose_body "$f")" 'end your turn, and the harness'
    # #3308: a dispatch with no verdict file is waited on through its completion notification, never stopped
    contains "$(prose_body "$f")" 'has no loop to wait on: wait for its completion notification instead (#3308).'
    lacks "$(prose_body "$f")" 'has no loop to wait on: stop it'
    # one the stall arm cannot stop: never a Bash kill; its notification is waited on before the stopped verdict
    contains "$(prose_body "$f")" "One the rule's stall arm cannot stop without Bash you never stop through Bash: wait for its completion notification the same way, then write"
    lacks "$(prose_body "$f")" 'save for th'
  done
  # the root keeps no unbounded wait arm beside its one-message rule
  local steps; steps="$(prose_body "$REPO_ROOT/development/skills/resolve-issue/reference/chain-steps.md")"
  lacks "$steps" 'waiting on <subagent>'
  contains "$(prose_body "$REPO_ROOT/development/agents/refine-step.md")" 'such as the issue-refiner or the readiness gate, has no loop to wait on'
  contains "$(prose_body "$REPO_ROOT/development/agents/resolve-step.md")" 'such as the readiness gate, has no loop to wait on'
}

@test "#3044 the verdict-file loop and the move verifier's gap record are stated" {
  local body
  body="$(prose_body "$CORE")"
  contains "$body" 'A verdict-file loop waits on a file a subagent writes (subagents.md); it ends when the file exists or when its stall bound passes, and the bound is the only clock it carries.'
  body="$(prose_body "$SUBAGENTS")"
  contains "$body" 'The loop ends when the file exists, printing verdict-written, or when its stall bound passes, printing verdict-stalled:'
  contains "$body" 'A call that returns with neither line is a waiter that died, not a stall: re-test the verdict file, read it when it is there, and otherwise re-arm the same loop once.'
  contains "$body" 'A second early return is report-and-stop, with the background dispatch left running.'
  contains "$body" 'A dispatch completion notice is not a call that returns with neither line, and it never re-arms the loop.'
  # The gap record lives in the move verifier's header since #3293 cut the
  # index's moved-block narration down to a pointer at that script.
  body="$(prose_body "$REPO_ROOT/development/skills/resolve-issue/scripts/verify-reference-move.zsh")"
  # #3466 retired the two #3044 gaps with the chunks that bounded them
  contains "$body" 'the two gapped seams around step 4 and the How to wait paragraph are gone, and the whole boundary is verified by nothing'
}
