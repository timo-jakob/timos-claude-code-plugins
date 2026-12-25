#!/usr/bin/env zsh
# resolve-story-loop.zsh — the local, pre-push review loop's state machine
# (epic #557, issue #562). Ties the review panel (#560 dispatch) and the
# consolidator (#561) into an autonomous implement→review→fix loop with a hard
# round budget. No PR is opened until this exits CONVERGED (0), the only
# review-loop ending that opens a PR — no ESCALATE_* / BUDGET_EXHAUSTED exit ever
# opens one; the only earlier pushes are wip checkpoint commits to the feature
# branch, with no PR (#2920): with --checkpoint, every round this invocation
# consolidates on a green gate is committed as `wip(resolve-issue #<N>): round
# <k>` and pushed by checkpoint.zsh, so a session killed mid-run can --resume
# from it. A wip commit carries no `[skip ci]`. The residue terminal
# CONVERGED_WITH_RESIDUE (exit 14, #1435) is retired by #2580: the loop never
# emits it, and exit 14 is never reused.
#
# The agentic steps — running the review panel and applying the implementor's
# fix pass — are model-driven. The canonical wiring is STEP MODE (#971): the
# driving session runs the panel in-session (visible review agents), passes the
# aggregate findings via --findings-file, and this script processes exactly ONE
# round per invocation — exiting AWAITING_FIX (20) when blockers remain with
# budget left, so the session applies the fixes in-session (visible edits) and
# re-invokes with --resume. HOOK MODE (--review-cmd/--fix-cmd) remains as the
# deterministic seam the bats suite drives the state machine through; wiring a
# headless `claude -p` behind it is NOT a supported pattern — it hides the
# whole loop from the user behind one opaque background task.
#
# Rounds after the first ITERATE (#1434). At the START of every round the loop
# computes and persists the working-tree identity the round's reviewers will see
# (`git-tree-id.zsh` -> `<work-dir>/tree-<N>.txt`), and from round 2 on hands the
# PREVIOUS round's identity to `plan --prior-tree`, so an intermediate round is
# scoped to exactly what the last fix pass changed. This is deliberately
# INDEPENDENT of `--gate-attest` — that flag is optional, session-supplied and
# produced only by run-gate.zsh on plugin repos, so leaning on it would make
# "no prior tree" the normal case off plugin repos. Three carries ride along:
#   * `<work-dir>/verify-<N>.json` — the previous round's `.blocking` array,
#     i.e. exactly what the fix pass was told to fix, passed as
#     `--fix-verification` and exported as REVIEW_FIX_VERIFICATION;
#   (The waived-suggestion carry is gone (#3169): the consolidator discards a
#   Low with neither a `decides:` nor a `follow-up:` line, so there is no waived
#   suggestion left to carry. A file an older run left in the work-dir for it is
#   ignored, never read and never deleted.)
#   * `<work-dir>/.closing-sweep` — the round number of the CLOSING FULL SWEEP;
#   * `<work-dir>/.max-rounds` (plus, transiently, `.max-rounds.tmp.*` — the
#     writer's atomic-rename staging, swept by the same fresh-run clear)
#     — the ceiling a human GRANT bought (#1576),
#     written by `record-grant.zsh` at the interactive extension's step 5 and
#     adopted by `--resume` below, so a grant reaches the loop mechanically
#     instead of living in the conductor's memory across a context that
#     compacts. Like its siblings it is per-RUN and cleared on a fresh start.
#     `<work-dir>/grants.jsonl` is its ledger (#2576): one line per grant,
#     human or automatic, appended by the same writer, counted into the status
#     JSON's always-present `grants`, listed per grant in its always-present
#     `grant_log` (#3541) and cleared with it.
# A fifth per-run work-dir file, `<work-dir>/.possible-false-trip-continued`
# (#1498), records the identities this run has already spent its one automatic
# all-ambiguous continuation on. One line per identity, tab-separated:
#   <round><TAB><file><TAB><dimension><TAB><normtitle>
# The IDENTITY is everything after the first tab; the leading round is what makes
# the number of CONTINUATIONS (distinct rounds) derivable from the same file that
# holds the identities, so a counter can never desynchronise from its records.
# `normtitle` collapses all whitespace, so no reviewer-authored title can forge
# the separator.
# Delta scoping buys convergence but could hide a defect that only exists in the
# interaction between rounds, so no run may END on a delta round: `CONVERGED` is
# declarable only on a `scope_mode: "full"` round. A delta round that reaches
# zero blockers therefore PROMOTES the next round to a closing full sweep rather
# than converging itself — and if it was already at the ceiling, that sweep is
# granted ONE round beyond `--max-rounds` (once), because the safety net must
# not be skipped exactly when the run has been longest. `--max-rounds` in the
# status JSON keeps reporting what the caller passed; `closing_sweep_granted`
# records the grant.
#
# Per-round flow:
#   persist this round tree identity (#1434; missing prior identity => exit 1)
#     -> re-dispatch (fresh scope; ambiguous => ESCALATE_AMBIGUOUS, #912)
#     -> run review panel (scoped: full diff on round 1 and the closing sweep,
#        else the delta since the previous round) -> scope to diff (ALWAYS the
#        full story diff — scope-findings is never handed --prior-tree, or a
#        fix-verification finding in a file untouched since the last round would
#        be silently dropped) -> consolidate
#     -> no blockers on a FULL round   => CONVERGED (a round proved only by a
#        SELECTED gate first runs --test-cmd, the whole suite; red =>
#        AWAITING_FIX, or BUDGET_EXHAUSTED on the last round — #2926)
#     -> no blockers on a DELTA round  => promote the next round to the closing
#        full sweep (no fix pass runs; step mode exits AWAITING_FIX with
#        final_changelist.summary.blocking == 0). A round whose panel saw an
#        EMPTY scope stays a delta round in step mode for exactly this reason:
#        it can then never be a run's last word.
#     -> surviving conflict     => ESCALATE_CONFLICT   (early exit)
#     -> non_converging blocker => ESCALATE_NO_CONVERGENCE (early exit). Identity-
#          based (#983): a cross-round proximity match whose title identity
#          CLEARS it as a genuinely different finding is a false_trip, NOT
#          non_converging — the loop auto-continues (records it, no escalation,
#          no human grant), so only verified/ambiguous survivors escalate here.
#          ...and an AMBIGUOUS survivor (#1498) buys ONE automatic continuation
#          per identity: when EVERY carried match of the round is
#          `possible_false_trip`, none is Critical, the round is below the
#          ceiling and no identity has continued before, the loop records the
#          identities in `<work-dir>/.possible-false-trip-continued` and takes
#          the round it already had. A second ambiguous match on a recorded
#          identity escalates as before — that is evidence of a stuck blocker,
#          not of a proximity artifact. It is a CONTINUE, not a grant: nothing
#          about the budget moves.
#     -> last round + blockers  => BUDGET_EXHAUSTED
#     -> NOTHING replaces either of those two endings any more. #1435 let a
#          zero-CRITICAL window on a full sweep turn them into
#          CONVERGED_WITH_RESIDUE (14), which opened the PR with non-critical
#          blockers still open; #2580 retired that terminal, its predicate and
#          the delta-round promotion of the closing sweep it needed. A
#          residue-shaped round now ends 12 or 13 like any other non-converging
#          round, and the automatic grant (#2576), the raised bar (#2577) and the
#          clean stop (#2579) — or, attended, the interactive extension — take
#          it from there.
#     -> else: step mode        => AWAITING_FIX (fix in-session, --resume)
#              hook mode        => fix pass -> re-run tests -> next round
#
# Every round also appends a human-readable block to $work_dir/progress.md
# (#971) — the user tails it to watch a long run; writes are never fatal.
#
# Seams (for tests):
#   RESOLVE_LOOP_DIGEST_TOOL  selects WHICH of the two supported tool NAMES
#                             (`shasum` | `sha256sum`) backs the byte-identical
#                             stale-findings guard (#974), so a test can drive
#                             each arm. It is a name, NOT a path: any other
#                             value — including an absolute path to a real
#                             shasum — is rejected and the guard degrades off.
#   RESOLVE_LOOP_PAYLOAD_BIN  pins the telemetry payload builder (a PATH), so a
#                             test can drive the "failed payload build emits
#                             nothing" branch (#1004). This one follows
#                             review-dispatch.zsh's DETECT_STACK_BIN convention.
#   GIT_TREE_ID_BIN           the git binary, read by the ONE git call this
#                             script makes directly (the #1435 fix-touched
#                             diff-tree). Deliberately the SAME name
#                             git-tree-id.zsh reads rather than a second seam:
#                             that script mints the two identities this diffs, so
#                             two names would let stub-minted ids be compared by
#                             real git, which compares nothing.
#   RESOLVE_LOOP_DISPATCH_BIN pins review-dispatch.zsh (a PATH), the same
#                             convention as RESOLVE_LOOP_PAYLOAD_BIN. It governs
#                             EVERY $DISPATCH call — the pre-loop round-1 `plan`,
#                             the per-round `plan`, the empty-delta re-plan with
#                             `--final`, and `scope-findings` — so a stub can
#                             fail one of them and delegate the rest to the real
#                             script (#1491: the re-plan's scope-write arm).
#   All four are unset in production.
#
# Step mode:
#   --findings-file  this round's aggregate findings JSON (issue #558 schema,
#                    a flat array). A missing/empty file is refused on every
#                    FULL round, including a fresh run's round 1 (#1434): zero
#                    blockers on a full round is the CONVERGED condition, so an
#                    absent aggregate must never be read as a clean review. It
#                    is still read as "no findings" on a DELTA round, where the
#                    round cannot converge anyway — reachable through hook mode,
#                    since in step mode every delta round arrives via --resume,
#                    where the missing/empty arm below refuses first.
#                    On --resume, --test-cmd (when given)
#                    runs FIRST — it gates the previous round's in-session fix;
#                    red exits ERROR (1).
#
#                    Several shapes are refused as STALE_FINDINGS (exit 2, #974,
#                    #1434, #1435), most of them on one of these NAMED grounds —
#                    named rather than numbered, because a count here has already
#                    gone stale more than once. (The ALIAS arm is on none of them:
#                    it is preventive, refusing BECAUSE real panel output exists,
#                    before the sink is truncated.)
#                      NEVER PRODUCED  the round's findings were never made (the
#                                      panel is the driving session's job BETWEEN
#                                      invocations, so these are caller mistakes)
#                      NOTHING TO SEE  no reviewer could have seen anything this
#                                      round
#                      WRONG TREE      the findings describe a tree the loop is
#                                      not looking at (#1435)
#                    The EMPTY-DELTA, FULL-ROUND and CADENCE arms are
#                    WIRING-INDEPENDENT — they fire in hook mode too, where the
#                    panel is --review-cmd's job, because they key on the round's
#                    own state rather than on --findings-file — and so is the
#                    CARRY-UNACCOUNTED arm (#1583), which keys on the round's
#                    accounting. An arm that keys on --findings-file itself is
#                    step-mode-only by construction, since hook mode has no
#                    --findings-file at all.
#
#                    (NAMED, NOT NUMBERED, and the rule applies to this block
#                    itself: an ordinal goes stale the next time a shape is
#                    added, and this paragraph's own counts went stale twice
#                    before the numerals were removed. Add a shape by adding a
#                    bullet and a remedy — there is no tally to keep in step.)
#
#                    Every shape, with the wiring-independent arms marked:
#                      * missing/empty on --resume — a panel that found nothing
#                        must still write `[]`, so silence is not evidence;
#                      * content byte-identical to the round just consumed — a
#                        stale path re-passed, or the new round's file never
#                        written. WAIVED (#1434) for the promoted closing full
#                        sweep when the round before it LOOKED AT SOMETHING AND
#                        FOUND NOTHING — there `[]` twice running is the
#                        expected shape of a healthy convergence rather than
#                        evidence of a stale path. All three facts are required
#                        (a recorded sweep, empty consumed findings, a non-empty
#                        scope): the empty-delta promotion records a sweep too
#                        and follows a round WITH blockers, and a blind round
#                        found nothing only because it saw nothing;
#                      * (WIRING-INDEPENDENT) the round's delta is EMPTY and
#                        NOTHING is carried to verify (#1434) — nothing has changed since a round that
#                        already found nothing, so no reviewer would see
#                        anything, and re-running the panel cannot help. (An
#                        empty delta WITH a carry is not refused: see the
#                        verification-only round above. Nor, in step mode, is
#                        the settled-parks state (#3563): when round R's fix
#                        verdict settled every blocker, round-handoff.zsh
#                        emptied the carry, so the arm queues round R+1 as the
#                        closing full sweep and exits AWAITING_FIX instead.)
#                      * (WIRING-INDEPENDENT) the round is FULL and its panel
#                        produced NO findings file at all (#1434) — zero blockers on a full round is
#                        the CONVERGED condition, so an absent aggregate must
#                        never be read as a clean review. WIRING-INDEPENDENT:
#                        this arm keys on findings_path, so it fires on a fresh
#                        run's round 1 and on every full round in hook mode. It
#                        is what makes the panels' own "on a full round, report
#                        and write no findings file" terminal enforceable. The
#                        `[]` default survives only on a DELTA round, which
#                        cannot converge anyway;
#                      * (WIRING-INDEPENDENT) the EMPTY-STORY-DIFF arm (#1485) —
#                        the round is FULL and its scope is EMPTY: the
#                        implementation produced no diff, or every change sits
#                        inside the loop's own state (a repo-internal
#                        --work-dir, the status/findings/telemetry/
#                        carry-accounting files) and was filtered out. It fires
#                        with one wording: ahead of BOTH generic missing-file
#                        arms (the --resume arm and the FULL-ROUND arm) when the
#                        panel wrote no findings file (as its contract says it
#                        must here), and after consolidation —
#                        before any accumulator is written — when a caller wrote
#                        an actual `[]` that consolidated to zero blockers. That
#                        `[]` is "saw nothing", and converging on it would ship
#                        a story nobody reviewed;
#                      * --findings-file IS the round's own dispatch
#                        findings_path — the caller aimed at the internal sink,
#                        which this script truncates; refused up front so the
#                        panel output is never destroyed;
#                      * (WIRING-INDEPENDENT) the CADENCE arm (#1435) — the
#                        findings were produced against a different tree than the
#                        one being consolidated, so they describe a repo state
#                        that no longer exists. Step mode compares the session's
#                        --findings-tree attestation; hook mode compares this
#                        round's own dispatch stamp, catching a --review-cmd
#                        that rewrites the tree mid-round;
#                      * (WIRING-INDEPENDENT) the CARRY-UNACCOUNTED arm (#1583) —
#                        the round carries entries to verify and its accounting
#                        leaves one neither confirmed nor re-raised: no
#                        accounting was supplied at all (step mode:
#                        --carry-accounting FILE; hook mode: the panel's
#                        <findings-path>.carry.json sidecar), the file is not an
#                        array of {file, dimension, title, confirmed[],
#                        re_raised[], unconfirmed[]} records, a record names no
#                        carried identity, a record claims a re-raise the
#                        findings file does not carry (the accounting alone is
#                        not evidence), or a carried identity has no
#                        confirmation and no re-raise from any reviewer (silent
#                        or reported-unconfirmed alike — those identities are
#                        listed in the status JSON's `carry_unconfirmed[]`). It
#                        fires AFTER consolidation and BEFORE verify-<R+1>.json
#                        is written, so the carry chain survives the refusal.
#                        See _carry_account.
#                    Left unguarded, the MISSING/EMPTY and FULL-ROUND arms let
#                    a round nobody reviewed be consumed — on a full round that
#                    is the false CONVERGED that green-lights the PR — and the
#                    BYTE-IDENTICAL arm reads as a blocker surviving two rounds,
#                    the non-convergence fingerprint (#606), tripping a phantom
#                    ESCALATE_NO_CONVERGENCE that blames the fix pass for a
#                    mistake made by the caller.
#
#                    The CADENCE arm is the one that fails in the other
#                    direction: its inputs are perfectly well-formed, and it is
#                    the ORDERING that was wrong — the fix pass ran before the
#                    round it belongs to was consolidated, so the fix-touched
#                    set and every `class` derived from it would be computed
#                    from a tree the reviewers never read — and the round's
#                    findings, hence its class stamps, would describe a tree
#                    that no longer exists.
#
#   --fix-verdict FILE  (#3560) --resume only, and no findings file: the fix
#                    verdict (verdict-<R>-fix.json, in --work-dir) of the round
#                    the loop last consolidated. It ends that round by what its
#                    parks are, with no panel round: when the fix pass changed no
#                    file and every blocker of round R is a park below Critical a
#                    human settled (its parked item names an intent or gap answer
#                    of decisions-asked.json in settled_by), a FULL round ends
#                    CONVERGED and a DELTA round promotes round R+1 to the
#                    closing full sweep (AWAITING_FIX, nothing to fix). The
#                    whole-suite check a zero-blocker full round passes still
#                    runs first (#2926). Anywhere else it is REFUSED, exit 2,
#                    with no status JSON written and nothing in the work-dir
#                    changed: the step takes the next round boundary instead.
#                    When every blocker was a settled park, that boundary's
#                    delta and carry are empty, and it queues round R+1 as the
#                    closing full sweep, exit 20 with nothing to fix (#3563).
#
#   Settled parks (#3560): before it consolidates round R, the loop gathers the
#   parked items with a non-null settled_by from every fix verdict of an earlier
#   round in --work-dir into <work-dir>/settled-parks.json and hands it to the
#   consolidator, which lists an exact-identity re-raise below Critical under the
#   changelist's `parked` rather than `blocking`. round-handoff.zsh, which writes
#   the fix verdict, drops the same parks from verify-<R+1>.json.
#
#   --carry-accounting FILE  (#1583) step mode, round >= 2 with a non-empty
#                    carry: the per-reviewer accounting of the carried entries,
#                    an array of {file, dimension, title, confirmed[],
#                    re_raised[], unconfirmed[]} records (reviewer names in the
#                    three arrays), matched to verify-<R>.json by identity. A
#                    carried round without it is refused (CARRY-UNACCOUNTED,
#                    above); on an empty-carry round it is optional and an
#                    empty array. Hook mode never passes it — the panel writes
#                    the same shape to <findings-path>.carry.json instead.
#
#                    The remedy is per arm, not one rule: MISSING/EMPTY,
#                    BYTE-IDENTICAL and FULL-ROUND are cleared by producing this
#                    round's real aggregate and re-invoking; the CARRY-UNACCOUNTED
#                    arm by re-dispatching the panel for the unaccounted entries
#                    and supplying the accounting; the CADENCE arm by
#                    re-running this round's panel against the CURRENT tree and
#                    passing a freshly minted --findings-tree (or by discarding
#                    the fix that moved the tree), never by re-passing the same
#                    attestation and never by dropping the flag — it is
#                    fail-quiet, so dropping it consolidates the very round just
#                    refused; the ALIAS arm by
#                    pointing --findings-file at the panel's own file (its
#                    output is intact); and the EMPTY-DELTA arm by restoring
#                    the closing-sweep marker the previous round earned, or
#                    re-invoking under the --max-rounds it was written under.
#                    That arm fires only when the carry is EMPTY too, so there
#                    is nothing to fix there either — and no re-run of the panel
#                    can clear it. Nor can one clear the EMPTY-STORY-DIFF arm:
#                    it is cleared only by implementing the story (§2) so the
#                    story diff is non-empty, then re-invoking — or, when the
#                    story genuinely needs no code change, by saying so and
#                    stopping; never by inventing a change to fill the diff.
#
# Telemetry note: an extended run (escalate -> grant -> --resume) appends one
# record per terminal exit, each spanning from .t0 — so consecutive records of
# one extended loop overlap and wall_s must not be summed across them.
# In step mode round 1's panel runs BEFORE the first invocation, so the
# conductor passes the loop's logical start as `--t0 EPOCH` (#1976) on the
# fresh start; it replaces this invocation's own clock as `t0`, and `.t0`,
# `ts` and `wall_s` all follow from it. Without it the first invocation's
# clock is the start, as before. Refused beside --resume (which adopts `.t0`)
# and beside --review-cmd (hook mode times its own panel).
# Each terminal exit that emits a record also writes that record's `run_id` to
# `<work-dir>/.telemetry-run-id` (#995), so a later enrichment can JOIN the run
# it enriches instead of minting an orphan id. It is best-effort like the
# emission itself, and cleared both on a fresh (non---resume) start and again
# immediately before each emission attempt — so it holds the id of THIS
# terminal exit's record, or NOTHING. A failed emission therefore leaves no id
# rather than the previous exit's, which a reader would otherwise join to a
# superseded record. Each loop's sidecar lives in its OWN --work-dir, so a
# second loop against the same story, with a fresh work-dir, never touches
# this one.
# Beside that single-id sidecar, every successful emission also APPENDS its id to
# `<work-dir>/.telemetry-run-ids` (#1226) — a ledger, one id per line, cleared
# only on a fresh start. The sidecar answers "which record did THIS exit emit?"
# and is overwritten by the next terminal exit; the ledger answers "which records
# did this loop emit at all?", which is what a resolve-issue run lists in its own
# payload.review_loop_run_ids. An extended loop (escalate -> grant -> --resume)
# needs both answers, and one file cannot give them.
# --parent-run-id and --telemetry-dir (#1226) are forwarded to the emitter as
# given, beside --telemetry-file; the sink precedence is the emitter's.
#
# Hooks (run via the shell, with these env vars exported):
#   --review-cmd  must write this round's aggregate findings JSON (issue #558
#                 schema) to $REVIEW_FINDINGS. Also sees $REVIEW_ROUND,
#                 $REVIEW_SKILL, $REVIEW_MODE (#2909 — "fallback" once the
#                 fallback panel is engaged, else the empty string; it then
#                 comes with REVIEW_SKILL=development-claude-plugin:review and
#                 the repo-type plan's REVIEW_TOPIC_SKILLS (#3427: the fallback
#                 replaces only the language panel, and the topic panels keep
#                 reviewing beside it). A FULL round over a non-empty diff
#                 whose hook wrote no findings file engages it — unless the
#                 round carries entries or the repo-type panel is
#                 development-claude-plugin:review itself: the loop
#                 re-plans with `--fallback`, re-runs the hook once in that
#                 round and, once that re-run wrote findings, records a
#                 --work-dir marker; every later round, --resume included,
#                 runs it once already in fallback mode. A fresh hook-mode
#                 run clears the marker. The status JSON's review_skill and
#                 topic_review_skills keep naming the repo-type plan even
#                 then; the marker <work-dir>/.fallback-engaged is the record
#                 of the engagement),
#                 $REVIEW_TOPIC_SKILLS (#1072 — the plan's
#                 topic_review_skills as a JSON array, `[]` when no topic panel
#                 joins; every one of them reviews the same scope, and the hook
#                 merges their arrays into the one $REVIEW_FINDINGS and their
#                 carry records into its one sidecar), $REVIEW_SCOPE_FILE (changed
#                 files, one per line),
#                 $REVIEW_REPO, $REVIEW_BASE (the loop's --base, #2008), and —
#                 since #1434 — $REVIEW_SCOPE_MODE ("full" |
#                 "delta"), $REVIEW_FIX_VERIFICATION (round >= 2: the previous
#                 round's blockers, to verify the fix actually landed).
#                 $REVIEW_FIX_VERIFICATION is EMPTY on round 1, which has
#                 nothing to verify. Since #2010
#                 $REVIEW_FIX_VERIFICATION_BY_DIMENSION is the
#                 `review-dispatch.zsh split-carry` map of that carry,
#                 {dimension: path}, `{}` when nothing is carried: each
#                 reviewer is handed only its own dimension's path, so every
#                 carried entry has one owner. Since #2009
#                 $REVIEW_SKIPPABLE_DIMENSIONS is the plan's
#                 skippable_dimensions as a JSON array string (`[]` on every
#                 full round and every non-claude-plugin repo); the round's
#                 line in history.jsonl records it as skipped_dimensions, less
#                 any dimension the carry forced back in, and the plan's
#                 dimension_reasons as skip_reasons (#3311). Missing/empty
#                 output is treated as "no findings" on a DELTA round only; on
#                 a FULL round it is refused as STALE_FINDINGS (#1434), since
#                 zero blockers there is the CONVERGED condition. A full round
#                 whose $REVIEW_SCOPE_FILE is empty is refused either way, as
#                 the EMPTY-STORY-DIFF arm (#1485) — missing output and a
#                 written `[]` alike. Since #1583,
#                 on a round where $REVIEW_FIX_VERIFICATION holds entries it
#                 must ALSO write the carry accounting — an array of
#                 {file, dimension, title, confirmed[], re_raised[],
#                 unconfirmed[]} records (the owning reviewer's name in the
#                 array of its outcome — a record naming two distinct
#                 reviewers is refused, #2010), one per carried entry — to
#                 $REVIEW_FINDINGS.carry.json; the
#                 loop clears that sidecar before the hook runs and refuses the
#                 round (CARRY-UNACCOUNTED) without it.
#   --fix-cmd     applies the blockers. Sees $REVIEW_ROUND, $REVIEW_REPO,
#                 $REVIEW_CHANGELIST (full changelist) and $REVIEW_BLOCKERS
#                 (blockers-only slice). Expected to leave the tree buildable.
#   --test-cmd    the repo gate. Hook mode: re-run after each fix. Step mode:
#                 run at --resume start (see above). Nonzero aborts the loop as
#                 an operational error (exit 1), never a verdict. Also run
#                 before a round proved only by a selected gate converges
#                 (#2926), where red is a verdict: AWAITING_FIX/BUDGET_EXHAUSTED.
#   --gate-attest gate attestation (#981), step mode + --resume only. The tree
#                 identity (git-tree-id.zsh, e.g. run-gate.zsh's `tree` field)
#                 the driving session ALREADY gated green for the round it is
#                 resuming. At --resume start the loop compares it to the current
#                 working tree and SKIPS its own --test-cmd run ONLY on an exact
#                 match — the session and the loop would otherwise run the SAME
#                 full suite on the SAME tree twice (~24 min in the #976 session).
#                 Fail-closed: a mismatch, an empty/absent value, or an
#                 uncomputable current identity runs --test-cmd as before. The
#                 gate itself never weakens — this removes only a byte-identical
#                 duplicate. Ignored without --test-cmd or without --resume,
#                 except a `selected:` one (#2926): read on round 1 too, and
#                 refused (exit 2) without --test-cmd, as is a "scope":
#                 "selected" --gate-summary.
#                 SCOPE RULE (#1973): a gate's scope is the scope_mode of the
#                 round it precedes. A `selected:<id>` attestation (a
#                 run-gate.zsh --select-base run) is accepted ONLY on a --resume
#                 into a delta round, and then skips on an exact <id> match; on a
#                 --resume into a full-scope round (the closing sweep, the grant
#                 beyond the ceiling included) only a bare <id> can skip, so a
#                 selected one always runs --test-cmd — and so does a bare <id>
#                 equal to a selected one this run already accepted (kept in
#                 <work-dir>/.selected-attest until the loop's own full gate
#                 passes, or a --gate-summary proves a green full run on that
#                 tree). --test-cmd itself is always the FULL gate; the loop
#                 never selects.
#   --gate-summary the run-gate.zsh JSON summary of the gate the session ran
#                 before the round this invocation consolidates (#1973).
#                 Telemetry, and one guard: it never decides a skip on its own,
#                 but a green "scope":"full" summary of the attested tree lifts
#                 the .selected-attest backstop (see SCOPE RULE above). Its
#                 scope, wall_s and 10 slowest files are recorded as that round's
#                 history[].gate with attested:true, unless the loop ran its own
#                 --test-cmd, whose summary is recorded instead (attested:false).
#                 Unreadable or not a run-gate summary: a stderr note, no record.
#   history[].gate {scope, attested, wall_s, slowest, jobs} per round, or null
#                 when the loop neither ran a run-gate.zsh gate nor received a
#                 --gate-summary for that round. A gate belongs to the round it
#                 precedes: a --resume gate to the round it resumes into, hook
#                 mode's post-fix gate to the next round. `jobs` is the
#                 summary's job share, null when it carries none (#2197).
#   --step-timings step mode: a JSON object {panel, decide, risk, fix} of whole
#                 seconds the conductor timed for the round this invocation
#                 consolidates (#2197). Telemetry only: a missing, unreadable or
#                 non-object file, or a value that is not a non-negative number,
#                 reads as null with a stderr note and never costs the round.
#   history[].step_wall_s {panel, decide, risk, fix} per round, every key a
#                 non-negative number or null — null is "not run or not timed",
#                 never 0. Hook mode times --review-cmd as panel and --fix-cmd
#                 as fix itself, and records decide and risk as null. `fix` is the
#                 fix pass that PRECEDED the round, as for `gate`, so round 1's is
#                 always null. There is no gate key: the gate's time is
#                 history[].gate.wall_s.
#
# Usage:
#   resolve-story-loop.zsh --repo PATH [--base REF] \
#       --findings-file FILE [--test-cmd CMD] [--resume] \
#       [--max-rounds N] [--status-file PATH] [--work-dir DIR] \
#       [--issue N] [--telemetry-file PATH] [--telemetry-dir DIR] \
#       [--parent-run-id ID] [--gate-attest TREE_ID] [--gate-summary FILE] \
#       [--findings-tree TREE_ID] [--carry-accounting FILE] \
#       [--risk FILE] [--step-timings FILE] [--t0 EPOCH] \
#       [--checkpoint attended|unattended]                              # step mode
#   resolve-story-loop.zsh --repo PATH [--base REF] --resume --fix-verdict FILE \
#       [--test-cmd CMD] [--status-file PATH] [--work-dir DIR] ...  # same-round end
#   resolve-story-loop.zsh --repo PATH [--base REF] \
#       --review-cmd CMD --fix-cmd CMD [--test-cmd CMD] ...       # hook mode
#   resolve-story-loop.zsh --no-review   # skip the loop entirely (fast path;
#                                        # refused together with
#                                        # --carry-accounting (#1583),
#                                        # --risk (#1921) or
#                                        # --step-timings (#2197))
#
# Exit codes (also carried as `status` in the JSON on stdout / --status-file):
#   0   CONVERGED (or SKIPPED with --no-review)
#   14  retired by #2580          (was CONVERGED_WITH_RESIDUE, #1435. The loop
#                                  never emits it, and the code is never reused,
#                                  so an old record or caller reading 14 still
#                                  means only that.)
#   20  AWAITING_FIX              (step mode only: blockers remain, budget
#                                  left — fix in-session, then --resume; or
#                                  none, but the convergence guard's whole
#                                  suite is red, #2926)
#   10  ESCALATE_AMBIGUOUS        (dispatch could not pick a panel — #560 —
#                                  pre-loop or at any round's re-dispatch, #912)
#   11  ESCALATE_CONFLICT         (a surviving reviewer conflict)
#   12  ESCALATE_NO_CONVERGENCE   (a blocker survived two consecutive rounds)
#   13  BUDGET_EXHAUSTED          (round budget spent with blockers remaining)
#   2   usage error. Mid-run, step mode's STALE_FINDINGS refusal (#974) uses
#       this code and DOES write the status JSON (stdout + --status-file), so a
#       consumer never reads the previous round's verdict as if it were this
#       invocation's. It is a non-terminal refusal: no telemetry record and no
#       progress.md `**Final:**` line, because the loop resumes once the caller
#       supplies the round's real findings. Since #1434 the same refusal covers
#       further causes, and every arm that keys on the round's own state rather
#       than on --findings-file (EMPTY-DELTA, FULL-ROUND, CADENCE and, since
#       #1583, CARRY-UNACCOUNTED) also fires in hook mode, so exit 2 mid-run is
#       no longer step-mode-only.
#       EMPTY-DELTA (a delta round with an empty scope and nothing carried to
#       verify) and FULL-ROUND (a full round whose panel produced no findings
#       file) have no reviewed round at all, and reading either as CONVERGED is
#       the same false green. CADENCE (#1435) HAS one — but of a repo state that
#       no longer exists. CARRY-UNACCOUNTED (#1583) has one too — but a carried
#       blocker in it was neither confirmed nor re-raised by any reviewer, so
#       consuming it would drop that blocker from the next carry; the status
#       JSON names those identities in `carry_unconfirmed[]` (always present,
#       `[]` on every other exit).
#   1   internal/operational error (sub-script failed, hook failed, tests red)

emulate -L zsh
setopt nounset pipefail

# --- Constants (issue #557 / #562 / #993) -----------------------------------
# 5, not 3 (#993): the cap is an UPPER bound — the loop stops the moment blocking
# findings reach 0 — so a larger default costs the easy majority nothing and only
# affects the hard tail, where it buys fewer human approval round-trips. Telemetry
# also showed convergence is non-monotonic (blocking counts rise again as fixes
# surface new problems), so a longer leash avoids escalating runs that self-resolve.
typeset -gr MAX_REVIEW_ROUNDS=5
typeset -gra BLOCKING_SEVERITIES=(CRITICAL WARNING)   # == Critical + High
# How far above the PASSED --max-rounds a `.max-rounds` grant sidecar (#1576)
# may raise the ceiling before it is refused as stale/foreign. Derived from the
# interactive extension's own budget: a soft cap of 5 grants x the +3 increment,
# PLUS the one #1434 closing-sweep round record-grant.zsh folds into its base
# (5 * 3 + 1 = 16). The +1 is not slop: a run that was granted its closing sweep
# before its first grant reaches exactly max_rounds + 16 after the fifth, and
# the interactive extension still sanctions that fifth grant ("the cap is a
# nudge by design, not a hard stop"), so a 15 would clamp away exactly the round
# that fifth grant bought, precisely at the sanctioned limit. It is a named
# constant
# because the bare number reads as arbitrary and would drift the moment any of
# those three figures is retuned.
typeset -gr MAX_ROUNDS_SIDECAR_SLACK=16

local self_dir="${0:A:h}"
local DISPATCH="${RESOLVE_LOOP_DISPATCH_BIN:-${self_dir}/review-dispatch.zsh}"
local CONSOLIDATE="${self_dir}/consolidate-findings.zsh"
local RENDER_PROGRESS="${self_dir}/render-progress-block.zsh"
local TREE_ID="${self_dir}/git-tree-id.zsh"

local repo="" base="origin/main" review_cmd="" fix_cmd="" test_cmd="" findings_file=""
local max_rounds=$MAX_REVIEW_ROUNDS status_file="" work_dir="" no_review=0
local issue="" telemetry_file="" resume=0 gate_attest="" findings_tree=""
local carry_accounting="" parent_run_id="" telemetry_dir="" risk="" gate_summary=""
local step_timings="" t0_given="" checkpoint_mode="" fix_verdict=""

# A value flag with no value, or one whose value is the NEXT FLAG, is a caller
# mistake — and both are silent disasters here. Under `nounset` a dangling
# `--issue` aborts on the bare `$2` with zsh's raw "2: parameter not set" and
# exit 1, which this script's taxonomy reserves for *internal* errors. And the
# unquoted `--telemetry-file $VAR` idiom with VAR unset collapses so the next
# flag becomes the value: `--telemetry-file --resume` would swallow `--resume`,
# silently running FRESH (truncating the prior rounds' accumulators) and then
# losing the telemetry record when the emitter rejects the flag-shaped path.
# Both sibling scripts guard exactly this way; a half-applied rule is the
# inconsistency the next caller trips on, so it covers EVERY value flag.
_need_val() {  # $1 = flag, $2 = remaining arg count, $3 = candidate value
  [[ $2 -ge 2 ]] || {
    print -u2 -- "resolve-story-loop: $1 requires a value"; exit 2 }
  [[ "$3" != --* ]] || {
    print -u2 -- "resolve-story-loop: $1 requires a value (got the flag $3)"; exit 2 }
  # An EXPLICIT empty value is the same mistake wearing a third hat — the
  # realistic `--flag "$VAR"` with VAR unset — and left alone it reads
  # downstream as "flag omitted", exit 0. The damage varies by flag and the
  # worst is silent: `--test-cmd ""` makes BOTH gate call sites fall to their
  # `[[ -n "$test_cmd" ]]` branches, so the loop can converge having never run
  # the suite. `--issue ""` drops the envelope's issue linkage; `--status-file
  # ""` writes no verdict file. Both sibling scripts refuse it, so refuse it
  # here too — for every value flag EXCEPT the one whose contract already
  # assigns empty a meaning (see _need_val_optional below).
  [[ -n "$3" ]] || {
    print -u2 -- "resolve-story-loop: $1 requires a non-empty value"; exit 2 }
}

# --gate-attest is the deliberate exception: #981 defines an empty value as
# FAIL-CLOSED ("a mismatch, an empty/absent value, or an uncomputable current
# identity runs --test-cmd as before"), so `--gate-attest ""` must degrade to
# "no attestation" and run the gate, NOT abort as a usage error. Refusing it
# would turn a documented safe default into a hard failure. The arg-count and
# flag-shape checks still apply — those are caller mistakes under any contract.
_need_val_optional() {  # $1 = flag, $2 = remaining arg count, $3 = candidate
  [[ $2 -ge 2 ]] || {
    print -u2 -- "resolve-story-loop: $1 requires a value"; exit 2 }
  [[ "$3" != --* ]] || {
    print -u2 -- "resolve-story-loop: $1 requires a value (got the flag $3)"; exit 2 }
}

while [[ $# -gt 0 ]]; do
  case "$1" in
  --repo) _need_val "$1" $# "${2:-}"; repo="$2"; shift 2 ;;
  --base) _need_val "$1" $# "${2:-}"; base="$2"; shift 2 ;;
  --review-cmd) _need_val "$1" $# "${2:-}"; review_cmd="$2"; shift 2 ;;
  --fix-cmd) _need_val "$1" $# "${2:-}"; fix_cmd="$2"; shift 2 ;;
  --test-cmd) _need_val "$1" $# "${2:-}"; test_cmd="$2"; shift 2 ;;
  --gate-attest) _need_val_optional "$1" $# "${2:-}"; gate_attest="$2"; shift 2 ;;
  # --gate-summary (#1973): telemetry (recorded by _gate_record below), plus one
  # guard — a green full summary of the attested tree lifts the .selected-attest
  # backstop.
  --gate-summary) _need_val "$1" $# "${2:-}"; gate_summary="$2"; shift 2 ;;
  --findings-tree) _need_val "$1" $# "${2:-}"; findings_tree="$2"; shift 2 ;;
  --findings-file) _need_val "$1" $# "${2:-}"; findings_file="$2"; shift 2 ;;
  # --carry-accounting (#1583): step mode's per-reviewer carry accounting — one
  # record per carried identity saying which reviewers CONFIRMED it, which
  # RE-RAISED it (with evidence, in the findings file) and which reported it
  # UNCONFIRMED. Hook mode reads the same shape from the panel's
  # `<findings-path>.carry.json` sidecar instead. Consumed by _carry_account.
  --carry-accounting) _need_val "$1" $# "${2:-}"; carry_accounting="$2"; shift 2 ;;
  # --risk (#1921): the conductor's risk assessment of THIS round's CRITICAL and
  # WARNING findings, forwarded to the consolidator for this round only — it is
  # never persisted, because every round is assessed afresh (a
  # fix pass can change a finding's probability). Checked up front while the
  # threshold is on, so a malformed file refuses the round before any state is
  # written; with the threshold off or ignored it is forwarded unread — except
  # into an extension round (#2577), whose bar reads it unless
  # extension_risk_threshold turns that bar off.
  --risk) _need_val "$1" $# "${2:-}"; risk="$2"; shift 2 ;;
  # --step-timings (#2197): the conductor's per-step wall times for the round
  # this invocation consolidates. Telemetry only — read by _step_wall_rec, which
  # turns anything unusable into nulls rather than failing the round.
  --step-timings) _need_val "$1" $# "${2:-}"; step_timings="$2"; shift 2 ;;
  # --t0 (#1976): the loop's logical start, captured by the conductor before
  # round 1's panel ran. Validated below, then it replaces the loop's own t0.
  --t0) _need_val "$1" $# "${2:-}"; t0_given="$2"; shift 2 ;;
  --max-rounds) _need_val "$1" $# "${2:-}"; max_rounds="$2"; shift 2 ;;
  --status-file) _need_val "$1" $# "${2:-}"; status_file="$2"; shift 2 ;;
  --work-dir) _need_val "$1" $# "${2:-}"; work_dir="$2"; shift 2 ;;
  --issue) _need_val "$1" $# "${2:-}"; issue="$2"; shift 2 ;;
  # A literal `null` sink value (#1761) is the absent flag, as for --repo-type and
  # story-telemetry.zsh start: it is what `jq -r` prints for an unset sink in the
  # `args` JSON, and forwarding it would write a file or dir named `null` in-repo.
  --telemetry-file) _need_val "$1" $# "${2:-}"
    [[ "$2" == "null" ]] || telemetry_file="$2"; shift 2 ;;
  # --telemetry-dir / --parent-run-id (#1226): forwarded to the emitter on every
  # terminal record, so a resolve-issue run's nested loop records land in the
  # sink the run was given and point back at the run that spawned them. Both go
  # through _need_val, so an empty value is a usage error rather than a record
  # silently written to the default sink or silently unparented.
  --telemetry-dir) _need_val "$1" $# "${2:-}"
    [[ "$2" == "null" ]] || telemetry_dir="$2"; shift 2 ;;
  --parent-run-id) _need_val "$1" $# "${2:-}"; parent_run_id="$2"; shift 2 ;;
  # --checkpoint (#2920): the session mode the run resolved; with it, every round
  # this invocation consolidates is checkpointed (checkpoint.zsh write)
  --checkpoint) _need_val "$1" $# "${2:-}"; checkpoint_mode="$2"; shift 2 ;;
  # --fix-verdict (#3560): end the last consolidated round by its fix verdict's
  # parks, with no panel round — see the header
  --fix-verdict) _need_val "$1" $# "${2:-}"; fix_verdict="$2"; shift 2 ;;
  --no-review) no_review=1; shift ;;
  --resume) resume=1; shift ;;
  -h|--help)
    print -r -- "usage: resolve-story-loop.zsh --repo PATH (--findings-file FILE | --review-cmd CMD --fix-cmd CMD)"
    print -r -- "  [--test-cmd CMD] [--gate-attest TREE_ID] [--base REF] [--max-rounds N] [--resume] [--issue N]"
    print -r -- "  [--gate-summary FILE]      # the session gate's run-gate.zsh summary (#1973): telemetry, and a"
    print -r -- "                             # green full one of the attested tree lifts the selected backstop."
    print -r -- "                             # A selected:<id> --gate-attest skips only into a delta round."
    print -r -- "  [--findings-tree TREE_ID]  # step mode: the tree the round's panel READ (git-tree-id.zsh),"
    print -r -- "                             # minted BEFORE the panel ran. Omitting it disables the #1435"
    print -r -- "                             # cadence check; it is not --gate-attest and neither implies the other."
    print -r -- "  [--carry-accounting FILE]  # step mode, round >= 2 with a non-empty carry: per-reviewer"
    print -r -- "                             # confirmed / re_raised / unconfirmed per carried entry (#1583)."
    print -r -- "                             # Hook mode reads <findings-path>.carry.json instead."
    print -r -- "  [--risk FILE]              # step mode: this round's risk assessment (#1921), read only"
    print -r -- "                             # while corner_case_risk_threshold is on, or in an extension round"
    print -r -- "                             # (extension_risk_threshold, #2577); demotes low-risk Warnings."
    print -r -- "  [--step-timings FILE]      # step mode: {panel, decide, risk, fix} seconds for this round (#2197)"
    print -r -- "  [--t0 EPOCH]               # step mode, fresh start only: the loop's logical start, taken"
    print -r -- "                             # before round 1's panel (#1976); refused beside --resume"
    print -r -- "  [--work-dir DIR] [--status-file PATH] [--telemetry-file PATH] [--telemetry-dir DIR]"
    print -r -- "  [--parent-run-id ID]       # the resolve-issue run this loop runs under (#1226)"
    print -r -- "  [--checkpoint MODE]        # attended|unattended: commit + push each consolidated round as a"
    print -r -- "                             # wip checkpoint (#2920); needs --issue"
    print -r -- "  [--fix-verdict FILE]       # --resume, no findings file: end the last round by its fix verdict's"
    print -r -- "                             # parks (#3560); refused (exit 2, nothing written) unless every"
    print -r -- "                             # blocker is a settled park below Critical and no file changed"
    print -r -- "  [--no-review]   # fast path; mutually exclusive with --carry-accounting and --risk"
    exit 0 ;;
  -*) print -u2 -- "unknown flag: $1"; exit 2 ;;
  *) print -u2 -- "unexpected argument: $1"; exit 2 ;;
  esac
done
local t0=$(date +%s)   # for the telemetry wall-clock (#566)

# The closing-sweep grant (#1434), read by emit_and_exit on EVERY exit — so it
# must exist before the first one (the --no-review fast path). A plain
# assignment, not `local`: at top level there is no new scope, and a bare
# `local NAME` whose name already exists in the environment PRINTS `NAME=value`
# on stdout, ahead of the status JSON.
closing_sweep_granted=0
# set once this invocation has consolidated a round (#2920): emit_and_exit
# checkpoints only then, never on a refusal, an ERROR or a pre-round exit
round_consolidated=0
# the round number of the closing full sweep, 0 until a zero-blocker delta round
# promotes one (or a --resume adopts one from <work-dir>/.closing-sweep)
closing_sweep_round=0
# How many automatic all-ambiguous continuations this RUN has spent (#1498),
# read by emit_and_exit on EVERY exit for the same reason closing_sweep_granted
# is — so it must exist before the first one (the --no-review fast path). Seeded
# from the marker on --resume, since step mode runs each round as its own
# invocation. A plain assignment, not `local`: see the note above.
pft_continues=0
# The carried identities the CARRY-UNACCOUNTED refusal (#1583) found neither
# confirmed nor re-raised — `[]` on every other exit. Read by emit_and_exit on
# EVERY exit so the status JSON always carries `carry_unconfirmed`, for the same
# reason the three fields above are always present: a consumer must never have
# to tell "nothing unconfirmed" from "a status file that predates the key". A
# plain assignment, not `local`: see the note above.
carry_unconfirmed_json='[]'
# The dispatch plan's `topic_review_skills` (#1072) — the topic panels that join
# the language panel each round (the repo-type plan's, even once the fallback
# panel engages, #2909 — <work-dir>/.fallback-engaged records that). `[]` until the plan is read, and on every exit
# that precedes it (--no-review, a refused input, an exit-3 escalation), so the
# status JSON always carries the field for the same reason as the four above.
# A plain assignment, not `local`: see the note above.
topic_review_skills='[]'

# Clear a stale telemetry run-id sidecar (#995) as EARLY as the run is known to
# be fresh — here, right after argument parsing, where `work_dir` and `resume`
# are final. The invariant is "a fresh run never hands back the PREVIOUS run's
# id", and everything that can exit before the fresh-run setup would otherwise
# break it: the --issue guards just below, the --no-review fast path (which
# returns SKIPPED before any work-dir setup, and skips telemetry entirely when
# --repo is not a directory), and every usage exit
# down to the input validators'. A caller then reads a foreign story's id and joins its enrichment onto
# that run's record. The in-parse exits above (_need_val, unknown flag)
# necessarily precede this and are not covered; they need a two-pass parse,
# which is not worth it for a caller-visible failure the caller re-invokes past.
# `rm -f` on a path whose directory does not exist yet is a no-op, and a
# --resume deliberately KEEPS the sidecar: it continues the same loop, whose
# next terminal exit overwrites it.
if (( ! resume )) && [[ -n "$work_dir" ]]; then
  # create it here rather than letting the telemetry block below do it as a side
  # effect: the --no-review fast path exits above the loop's own `mkdir -p`, so
  # without this the sidecar write would be the sole creator of the tree. `--`
  # because a --work-dir value may legitimately begin with a single dash.
  mkdir -p -- "$work_dir" 2>/dev/null || true
  # non-fatal, but never silent: rm -f still fails on an unwritable work-dir or
  # a directory at that path, and a silent failure leaves the stale id in place
  # — the exact state this clear exists to prevent, with nothing to notice it.
  # keep rm's OWN message: it is the only thing that separates the three
  # reachable failures (unwritable/unsearchable work-dir, a directory planted at
  # the sidecar path, --work-dir naming a regular file), and the diagnostic
  # below names none of them
  # `local rm_err=""`, never a bare `local rm_err`: at TOP LEVEL there is no new
  # scope, so a bare typeset whose name already exists in the environment PRINTS
  # `rm_err=value` — on stdout, ahead of the status JSON. Same hazard this file
  # documents for the loop-local declarations further down.
  local rm_err=""
  # -r: rm_err holds an EXTERNAL command's output, and print without -r
  # escape-processes it — mangling the very path that distinguishes the three
  # reachable failures
  rm_err=$(rm -f -- "$work_dir/.telemetry-run-id" 2>&1) || \
    print -ru2 -- "resolve-story-loop: could not clear the stale telemetry run-id sidecar at $work_dir/.telemetry-run-id (${rm_err}) — a later read may return a PREVIOUS run's id (#995)"
  # the ledger (#1226) follows the same rule for the same reason: a fresh run
  # that inherited a previous run's ids would list them in the parent's
  # payload.review_loop_run_ids, joining this story to records it never made
  rm_err=$(rm -f -- "$work_dir/.telemetry-run-ids" 2>&1) || \
    print -ru2 -- "resolve-story-loop: could not clear the stale telemetry run-id ledger at $work_dir/.telemetry-run-ids (${rm_err}) — a parent run may list a PREVIOUS run's ids (#1226)"
fi


# --carry-accounting is step mode's channel (#1583); hook mode reads the panel's
# <findings-path>.carry.json sidecar instead. Accepting the flag beside
# --review-cmd and then ignoring it would tell the caller "no carry accounting
# was supplied" for a file they did supply. The same holds beside
# --no-review, which consolidates nothing and would ignore the file just as
# silently.
[[ -n "$carry_accounting" && ( -n "$review_cmd" || $no_review -eq 1 ) ]] && {
  print -u2 -- "resolve-story-loop: --carry-accounting is step-mode only; in hook mode the panel writes <findings-path>.carry.json, and --no-review consolidates nothing"; exit 2 }
# --risk (#1921) is one round's assessment, so it has the same two refusals for
# the same reasons: hook mode runs every round in one invocation (a single file
# would be applied to rounds it never saw), and --no-review consolidates nothing,
# so the file would be silently ignored.
[[ -n "$risk" && ( -n "$review_cmd" || $no_review -eq 1 ) ]] && {
  print -u2 -- "resolve-story-loop: --risk is step-mode only; hook mode supplies no assessment (every blocker is kept), and --no-review consolidates nothing"; exit 2 }
# --step-timings (#2197) is one round's timings, refused for the same two reasons.
[[ -n "$step_timings" && ( -n "$review_cmd" || $no_review -eq 1 ) ]] && {
  print -u2 -- "resolve-story-loop: --step-timings is step-mode only; hook mode times its own --review-cmd and --fix-cmd, and --no-review consolidates nothing"; exit 2 }

# --fix-verdict (#3560) is its own invocation: it consolidates no findings, so
# it takes none of the round inputs, and it ends a round the loop already
# consolidated, so it needs --resume.
if [[ -n "$fix_verdict" ]]; then
  (( resume )) || {
    print -u2 -- "resolve-story-loop: --fix-verdict needs --resume — it ends the round the work-dir last consolidated"; exit 2 }
  [[ -z "$findings_file" && -z "$review_cmd" && -z "$fix_cmd" && $no_review -eq 0 && -z "$carry_accounting" \
     && -z "$risk" && -z "$findings_tree" && -z "$step_timings" ]] || {
    print -u2 -- "resolve-story-loop: --fix-verdict consolidates no findings, so it takes no --findings-file, --review-cmd, --fix-cmd, --no-review, --carry-accounting, --risk, --findings-tree or --step-timings"; exit 2 }
fi

# --issue rides straight into the telemetry envelope, whose contract is a
# non-negative integer. Before #1004 a junk value (`--issue '#123'` from a
# caller's glue) was coerced to null and the record still landed; now the
# emitter rejects it and `|| true` swallows the rejection, costing the ENTIRE
# terminal record at the very end of a run. Fail at parse time instead, where
# the caller can still see it.
[[ -z "$issue" || "$issue" == <-> ]] || {
  print -u2 -- "resolve-story-loop: --issue must be a non-negative integer (got: $issue)"; exit 2 }
# ...and the emitter's WIDTH cap too. Porting only the digits-only half would
# leave the same hole this guard exists to close: a 19+ digit value is
# digit-only, so it would sail past here, be rejected by the emitter at
# terminal-exit time, and lose the whole record behind `|| true`.
[[ -z "$issue" || ${#issue} -le 18 ]] || {
  print -u2 -- "resolve-story-loop: --issue is out of range (max 18 digits, got: $issue)"; exit 2 }

# --checkpoint (#2920) names the marker's session mode and keys the durable
# directory by issue, so it needs --issue. Under --no-review it checkpoints
# nothing, since no round is consolidated.
[[ -z "$checkpoint_mode" || "$checkpoint_mode" == attended || "$checkpoint_mode" == unattended ]] || {
  print -u2 -- "resolve-story-loop: --checkpoint must be attended or unattended (got: $checkpoint_mode)"; exit 2 }
[[ -n "$checkpoint_mode" && -z "$issue" ]] && {
  print -u2 -- "resolve-story-loop: --checkpoint needs --issue — the checkpoint lives in the issue's durable directory"; exit 2 }

# --t0 (#1976) becomes the record's `--ts`, so it carries the same two guards as
# --issue for the same reason: a value the emitter rejects at terminal-exit time
# costs the whole record behind `|| true`. A future-dated value needs no guard —
# the wall_s clamp turns it into 0.
[[ -z "$t0_given" || "$t0_given" == <-> ]] || {
  print -u2 -- "resolve-story-loop: --t0 must be a non-negative integer epoch (got: $t0_given)"; exit 2 }
[[ -z "$t0_given" || ${#t0_given} -le 18 ]] || {
  print -u2 -- "resolve-story-loop: --t0 is out of range (max 18 digits, got: $t0_given)"; exit 2 }
# A --resume adopts <work-dir>/.t0, so a second start would either be silently
# dropped or split the loop's (repo, issue, ts) group. Hook mode runs round 1's
# panel inside this invocation, so its own clock is already right.
[[ -n "$t0_given" ]] && (( resume )) && {
  print -u2 -- "resolve-story-loop: --t0 is fresh-start only; a --resume adopts <work-dir>/.t0"; exit 2 }
[[ -n "$t0_given" && -n "$review_cmd" ]] && {
  print -u2 -- "resolve-story-loop: --t0 is step-mode only; hook mode runs round 1's panel inside the invocation and times it itself"; exit 2 }
[[ -n "$t0_given" ]] && t0="$t0_given"

# emit the status JSON (stdout + optional --status-file) and exit with `code`.
emit_and_exit() {
  local st="$1" rounds="$2" code="$3" repo_type="$4" review_skill="$5" \
        final_changelist_file="$6" history_file="$7" changelists_file="${8:-}"
  local final='null'
  [[ -n "$final_changelist_file" && -s "$final_changelist_file" ]] && final=$(<"$final_changelist_file")
  local history='[]'
  [[ -n "$history_file" && -s "$history_file" ]] && history=$(jq -sc '.' "$history_file")
  # every round's full changelist, in order — the review dossier (#563) needs
  # per-round, per-dimension detail that the final (converged, clean) round lacks
  local clists='[]'
  [[ -n "$changelists_file" && -s "$changelists_file" ]] && clists=$(jq -sc '.' "$changelists_file")
  local esc='[]'
  [[ "$final" != "null" ]] && esc=$(print -r -- "$final" | jq -c '.escalation_reasons // []')
  # `residue_replaced_reasons` (#1435) recorded what the residue terminal took
  # the place of. That terminal is retired (#2580), so nothing replaces an
  # escalation any more and the key is always `[]`. It stays in the status JSON
  # rather than disappearing, for the same reason `closing_sweep_granted` is
  # always present: a consumer must never have to
  # tell "no reasons" from "a status file predating the key".
  local residue_replaced='[]'
  local out
  # The status JSON carries no promotion_phase since #3134: the promotion
  # sub-loop it marked is retired, and no invocation carries a promoted set.
  # closing_sweep_granted (#1434) is ALWAYS present: a consumer must never have
  # to tell `false` from "a status file that predates the key". `max_rounds` deliberately keeps reporting the
  # value the caller PASSED — the one-round grant is a fact about this run, not a
  # retune of the budget, and a mutated ceiling here would make every downstream
  # budget reader (the SKILL soft cap, the escalation summary) disagree with the
  # command line that produced it.
  local granted_json='false'
  (( closing_sweep_granted )) && granted_json='true'
  # possible_false_trip_auto_continues (#1498) is ALWAYS present — an integer,
  # 0 on every run that never auto-continued — for the same reason
  # closing_sweep_granted is: a consumer must never have to
  # tell 0 from "a status file that predates the key". It counts CONTINUATIONS,
  # not identities, so a round that continues on three ambiguous matches adds 1.
  # It is deliberately NOT a budget field: `max_rounds` still reports the
  # caller's value and `closing_sweep_granted` keeps its meaning, because an
  # auto-continue takes the round the run already had rather than granting one.
  # effective_max_rounds / max_rounds_source (#1576) are ALWAYS present, for the
  # same reason closing_sweep_granted is. They report the
  # ceiling actually in force and where it came from — `flag` or `work-dir` —
  # WITHOUT touching `max_rounds`, which keeps reporting the caller's value.
  # That split is deliberate and mirrors #1434: a mutated `max_rounds` would put
  # the status JSON at odds with the command line that produced it, and every
  # downstream budget reader (build-escalation.zsh's header and its
  # BUDGET_EXHAUSTED line, build-telemetry-record.zsh's payload) would silently
  # change meaning. On a run with no grant the two agree, which is why a
  # consumer can read `max_rounds` exactly as before.
  # next_ref (#2055) is ALWAYS present: the reference shard the conductor reads
  # for the exit just taken, a path relative to the resolve-issue SKILL's base
  # directory — never to the target repo, since the plugin lives in the plugin
  # cache and a repo-relative path would resolve nowhere. The table is closed;
  # every status it does not name (CONVERGED, SKIPPED, ERROR) carries null. It
  # has no residue row since #2580: the loop never emits that status.
  # grants (#2576) is ALWAYS present: how many grants record-grant.zsh logged
  # in this run's ledger, by source. An absent or unreadable ledger counts 0/0,
  # which is a run with no grant — never a reason to fail the status.
  local grants_json='{"human":0,"automatic":0}'
  if [[ -s "$work_dir/grants.jsonl" ]]; then
    grants_json=$(jq -sc '{human: ([.[] | select(.source == "human")] | length),
                           automatic: ([.[] | select(.source == "automatic")] | length)}' \
      "$work_dir/grants.jsonl" 2>/dev/null) || grants_json='{"human":0,"automatic":0}'
  fi
  # auto_guided_retry (#3076) is ALWAYS present: true once the ledger holds the
  # run's self-guided retry (a line record-grant.zsh --guided wrote), so every
  # record the loop emits after that retry says it ran, and its outcome is that
  # record's own. An absent or unreadable ledger reads false.
  local auto_guided="false"
  if [[ -s "$work_dir/grants.jsonl" ]]; then
    auto_guided=$(jq -R 'fromjson? | select(type == "object" and .guided == true)' \
      "$work_dir/grants.jsonl" 2>/dev/null | jq -s 'length > 0' 2>/dev/null) || auto_guided="false"
    [[ "$auto_guided" == true ]] || auto_guided="false"
  fi
  # drafted_grants (#3731) is ALWAYS present: how many of the ledger's grants
  # were drafted-guidance grants (a line record-grant.zsh --drafted wrote, its
  # `drafted` an array), the stops a run avoided by taking the reviewers' own
  # fixes as its guidance. An absent or unreadable ledger reads 0.
  local drafted_grants=0
  if [[ -s "$work_dir/grants.jsonl" ]]; then
    drafted_grants=$(jq -R 'fromjson? | select(type == "object" and (.drafted | type) == "array")' \
      "$work_dir/grants.jsonl" 2>/dev/null | jq -s 'length' 2>/dev/null) || drafted_grants=0
    [[ "$drafted_grants" == <-> ]] || drafted_grants=0
  fi
  # grant_log (#3541) is ALWAYS present: one {source, round, rung} entry per
  # ledger line, in ledger order — the round the grant was recorded in and the
  # guidance rung that bought it, each null when its line names none (a human
  # grant, or a line written before #3541). An unreadable line is skipped, and
  # an absent or unreadable ledger reads [].
  local grant_log="[]"
  if [[ -s "$work_dir/grants.jsonl" ]]; then
    grant_log=$(jq -R 'fromjson? | select(type == "object")
        | {source: (.source // null), round: (.round // null), rung: (.rung // null)}' \
      "$work_dir/grants.jsonl" 2>/dev/null | jq -sc '.' 2>/dev/null) || grant_log="[]"
    [[ "$grant_log" == \[* ]] || grant_log="[]"
  fi
  local next_ref=""
  case "$st" in
    AWAITING_FIX)           next_ref="reference/review-loop/exit-20-awaiting-fix.md" ;;
    STALE_FINDINGS)         next_ref="reference/review-loop/exit-2-stale-findings.md" ;;
    ESCALATE_*|BUDGET_EXHAUSTED) next_ref="reference/escalation.md" ;;
  esac
  out=$(jq -nc \
    --arg next_ref "$next_ref" \
    --arg status "$st" --argjson rounds "$rounds" --argjson max "$max_rounds" \
    --argjson effmax "$effective_max" --arg maxsrc "$max_rounds_source" \
    --arg repo_type "$repo_type" --arg review_skill "$review_skill" \
    --argjson final "$final" --argjson history "$history" --argjson esc "$esc" \
    --argjson clists "$clists" \
    --argjson granted "$granted_json" --argjson residue_replaced "$residue_replaced" \
    --argjson pftc "$pft_continues" --argjson cu "$carry_unconfirmed_json" \
    --argjson topics "$topic_review_skills" --argjson grants "$grants_json" \
    --argjson guided "$auto_guided" --argjson grant_log "$grant_log" --argjson drafted "$drafted_grants" \
    '{status:$status, rounds:$rounds, max_rounds:$max,
      effective_max_rounds:$effmax, max_rounds_source:$maxsrc, grants:$grants,
      grant_log:$grant_log, auto_guided_retry:$guided, drafted_grants:$drafted,
      closing_sweep_granted:$granted,
      possible_false_trip_auto_continues:$pftc,
      carry_unconfirmed:$cu,
      repo_type:(if $repo_type=="" then null else $repo_type end),
      review_skill:(if $review_skill=="" then null else $review_skill end),
      topic_review_skills:$topics,
      escalation_reasons:$esc, residue_replaced_reasons:$residue_replaced,
      history:$history, round_changelists:$clists,
      final_changelist:$final,
      next_ref:(if $next_ref=="" then null else $next_ref end)}')
  print -r -- "$out"
  [[ -n "$status_file" ]] && print -r -- "$out" > "$status_file"

  # progress.md terminal line (#971) — non-fatal; neither AWAITING_FIX nor the
  # STALE_FINDINGS refusal (#974) is terminal, so neither closes the file.
  # Same brace-group rationale as append_progress_round above: a redirection
  # setup failure must not leak to the real stderr.
  if [[ -n "$work_dir" && -d "$work_dir" && "$st" != "AWAITING_FIX" && "$st" != "STALE_FINDINGS" ]]; then
    local reasons=""
    [[ -n "$esc" && "$esc" != "[]" ]] && reasons=" — $(print -r -- "$esc" | jq -r 'join(", ")' 2>/dev/null)"
    { print -r -- "**Final:** ${st}${reasons} ($(date +%H:%M:%S))" >> "$work_dir/progress.md" ; } 2>/dev/null || true
  fi

  # telemetry (#566, on the shared `telemetry/v1` contract since #1004): append
  # exactly one JSONL record per TERMINAL EXIT — terminal statuses only, never the
  # non-terminal AWAITING_FIX (#971) or the STALE_FINDINGS refusal (#974), which
  # would double-count the loop that resumes right after it. The envelope AND
  # the sink belong to the shared emitter (#740 child (a)); this loop supplies
  # only its own `payload` and the envelope's linkage fields. Never fatal — a
  # telemetry failure can't change the loop's exit.
  #
  # `repo` must be an existing directory: the emitter derives the repo identity
  # from it, and from that identity (#1972) the default sink file. It always is
  # by the time a loop runs, but the
  # --no-review fast path short-circuits BEFORE the --repo checks, so guard here
  # rather than hand the emitter a path it would reject.
  if [[ "$st" != "AWAITING_FIX" && "$st" != "STALE_FINDINGS" && -d "$repo" ]]; then
    local t_begin="$t0"
    if [[ -n "$work_dir" && -s "$work_dir/.t0" ]]; then
      t_begin=$(<"$work_dir/.t0")
      # digits AND width: `--ts` carries the emitter's 18-digit cap, so an
      # over-wide .t0 would be rejected there and cost the whole record
      [[ "$t_begin" == <-> && ${#t_begin} -le 18 ]] || t_begin="$t0"
    fi
    # The loop's own status narrows onto the 4-value cross-pipeline `outcome`
    # enum dashboards group on; nothing is lost, because the full status stays
    # in the payload. The catch-all is `failed` (ERROR today) rather than a
    # guess, so a status added later is never silently counted as a success.
    local outcome
    # The catch-all is `failed` on purpose, so a status added later is never
    # silently counted as a success. CONVERGED_WITH_RESIDUE has no arm here since
    # #2580 retired it: this loop never emits it. Historical records carrying it
    # are still counted a success — by the rollup's mapping (rollup-telemetry.zsh
    # and ARCHITECTURE.md's two copies), which reads them; this case only ever
    # sees the status this invocation is about to write.
    case "$st" in
      CONVERGED|SKIPPED)           outcome="success" ;;
      ESCALATE_*|BUDGET_EXHAUSTED) outcome="escalated" ;;
      *)                           outcome="failed" ;;
    esac
    # wall_s is REQUIRED and must be non-negative; the emitter rejects a
    # negative outright (exit 2), which `|| true` would swallow — costing the
    # whole record. A backwards clock step (NTP) or a work-dir whose `.t0` is
    # stamped ahead of now both produce one, so clamp rather than lose the run.
    local wall_s=$(( $(date +%s) - t_begin ))
    (( wall_s >= 0 )) || wall_s=0
    local tmp_status="" tmp_payload=""
    tmp_status=$(mktemp) && tmp_payload=$(mktemp) && {
      print -r -- "$out" > "$tmp_status"
      # a failed payload build emits NOTHING: an envelope wrapped around an
      # empty/partial payload would validate (payload is OPEN) and still be
      # useless — it would silently poison the convergence metrics.
      # RESOLVE_LOOP_PAYLOAD_BIN pins the builder so a test can exercise that
      # branch — the DETECT_STACK_BIN / RESOLVE_LOOP_DIGEST_TOOL convention;
      # unset in production.
      local payload_bin="${RESOLVE_LOOP_PAYLOAD_BIN:-${self_dir}/build-telemetry-record.zsh}"
      if "$payload_bin" --status "$tmp_status" > "$tmp_payload"; then
        local -a emit_args
        emit_args=(--pipeline review-loop --kind run --outcome "$outcome"
                   --repo-dir "$repo" --ts "$t_begin"
                   --wall-s "$wall_s"
                   --payload "$tmp_payload")
        [[ -n "$issue" ]] && emit_args+=(--issue "$issue")
        [[ -n "$repo_type" && "$repo_type" != "null" ]] && emit_args+=(--repo-type "$repo_type")
        [[ -n "$telemetry_file" ]] && emit_args+=(--telemetry-file "$telemetry_file")
        [[ -n "$telemetry_dir" ]] && emit_args+=(--telemetry-dir "$telemetry_dir")
        [[ -n "$parent_run_id" ]] && emit_args+=(--parent-run-id "$parent_run_id")
        # The emitter echoes the record to stdout. The loop's stdout is the
        # status JSON contract, so it is CAPTURED, never printed (stderr stays
        # visible for diagnosis) — and the capture is what makes the minted
        # `run_id` recoverable (#995): a promotion enrichment must carry the
        # enriched run's id, and a fresh one would validate cleanly while being
        # permanently orphaned. It goes to a `<work-dir>/.telemetry-run-id`
        # sidecar rather than into the status JSON, because the status JSON is
        # written BEFORE telemetry runs — deliberately, so a slow or broken
        # emitter can neither delay nor damage the loop's primary output. The
        # sidecar mirrors the existing `.t0` idiom, is rewritten on every
        # terminal exit, and every failure here stays swallowed.
        # Clear before attempting: the sidecar is otherwise cleared only at
        # fresh-run start, so on an extended run (escalate -> grant -> resume)
        # a FAILED emission on the later terminal exit would leave the EARLIER
        # exit's id in place. A reader then finds a non-empty sidecar — the
        # "no id, no enrichment" valve never fires — and joins the enrichment to
        # a superseded record. Clearing here makes the invariant exact: the
        # sidecar holds the id of THIS terminal exit's record, or nothing.
        [[ -d "$work_dir" ]] && { rm -f -- "$work_dir/.telemetry-run-id" 2>/dev/null || true }
        local rec=""
        if rec=$("${self_dir}/../../../scripts/telemetry/emit-telemetry.zsh" "${emit_args[@]}"); then
          # `-d`, not `-n`: the work-dir is created up front (next to the
          # stale-sidecar clear, and again in the fresh-run setup), so this
          # branch never has to create it — directory creation must not be an
          # emergent side effect of a best-effort telemetry path. A work-dir
          # that still does not exist here is one the write would fail on
          # anyway. The one gap this leaves is `--no-review --resume` with a
          # nonexistent work-dir: the up-front mkdir is resume-gated and the
          # fast path exits above the fresh-run setup, so that exit emits its
          # record and writes no sidecar.
          if [[ -n "$work_dir" && -d "$work_dir" && -n "$rec" ]]; then
            local rid=""
            rid=$(print -r -- "$rec" | jq -r '.run_id // empty' 2>/dev/null) || rid=""
            # only a non-empty id is worth persisting: an empty file would read
            # as "there is an id" to a naive consumer, and the promotion
            # enrichment's guard treated absent and empty identically for
            # exactly that reason.
            # brace-group the redirection so a failure to OPEN the sidecar path
            # (a read-only work-dir, a directory at that path) is swallowed too
            # — zsh installs redirections left to right, so `print … > f
            # 2>/dev/null` would report the open failure on the real stderr
            # before the discard is in place. Same idiom as the progress.md and
            # history writes above.
            # a MULTI-LINE rid is unusable as a join key but would pass a bare
            # -n guard, and the emitter only requires --run-id to be non-empty —
            # so it would land as a cleanly-validating orphan
            [[ -n "$rid" && "$rid" != *$'\n'* ]] && { { print -r -- "$rid" > "$work_dir/.telemetry-run-id" ; } 2>/dev/null || true }
            # ...and APPENDED to the ledger (#1226), under the same guard and
            # the same swallow-everything idiom. Appended, never rewritten: an
            # extended loop's earlier escalation record is still this loop's.
            [[ -n "$rid" && "$rid" != *$'\n'* ]] && { { print -r -- "$rid" >> "$work_dir/.telemetry-run-ids" ; } 2>/dev/null || true }
          fi
        fi
      fi
    }
    rm -f -- "$tmp_status" "$tmp_payload" 2>/dev/null || true
  fi

  # the round's checkpoint (#2920) — last, after the status file and the
  # telemetry ledger, so the kept state holds both. Only a round this
  # invocation consolidated, which it does only on a green gate; a red gate
  # ends ERROR before consolidating and checkpoints nothing. The marker's
  # ceiling is the caller's --max-rounds: a grant lives in the work-dir's
  # sidecar, which the kept state carries. Hook mode consolidates several rounds per invocation and so
  # checkpoints only its last. Never fatal: a failed checkpoint leaves the
  # previous marker standing and costs only the recovery point.
  if [[ -n "$checkpoint_mode" ]] && (( round_consolidated )); then
    case "$st" in
      AWAITING_FIX|CONVERGED|ESCALATE_CONFLICT|ESCALATE_NO_CONVERGENCE|BUDGET_EXHAUSTED)
        local -a cp_args=(write --repo-dir "$repo" --issue "$issue" --round "$rounds"
          --mode "$checkpoint_mode" --ceiling "$max_rounds" --work-dir "$work_dir")
        [[ -n "$status_file" ]] && cp_args+=(--status-file "$status_file")
        [[ -n "$parent_run_id" ]] && cp_args+=(--run-id "$parent_run_id")
        zsh "${self_dir}/checkpoint.zsh" "${cp_args[@]}" >/dev/null || \
          print -u2 -- "resolve-story-loop: could not checkpoint round $rounds — the previous checkpoint stands (#2920)"
        ;;
    esac
  fi
  exit "$code"
}

# build the ambiguous-dispatch carrier and emit the typed escalation (#912).
# Shared by the pre-loop and per-round dispatch paths so exit 10's contract
# (typed status JSON + code 10) holds wherever detection turns ambiguous.
# `rounds` is the completed-round count — the prior run's on --resume, the
# current round minus one mid-loop — so it always agrees with history.
emit_ambiguous() {
  local err_json="$1" rounds="$2" rtype="$3" rskill="$4"
  local carrier="$work_dir/dispatch-error.json"
  jq -nc --argjson e "$err_json" --argjson r "$rounds" \
    '{escalation_reasons:["ambiguous_dispatch"], dispatch_error:$e,
      summary:{critical:0,high:0,low:0,blocking:0,conflicts:0,false_trips:0}, blocking:[], suggestions:[],
      conflicts:[], non_converging:false, false_trips:[], round:$r}' > "$carrier"
  emit_and_exit "ESCALATE_AMBIGUOUS" "$rounds" 10 "$rtype" "$rskill" "$carrier" "$history_file" "$changelists_file"
}

# append one per-round block to the tail-able progress file (#971). Rendering
# is render-progress-block.zsh (a testable pure function); transparency must
# never abort a run, so every failure here is swallowed.
append_progress_round() {
  local cl="$1" r="$2" v="$3" prev_cl="${4:-}" pftc="${5:-0}"
  [[ -n "$work_dir" ]] || return 0
  # judgment-grade per-round counts (#969): the previous round changelist
  # enables fixed-since, the history (which already holds this round — it is
  # appended before this call) enables the cumulative trend line
  local -a extra
  [[ -n "$prev_cl" && -s "$prev_cl" ]] && extra+=(--prev "$prev_cl")
  [[ -s "$history_file" ]] && extra+=(--history "$history_file")
  # #1498: the renderer is a pure function of the changelist, which carries no
  # record of which way the ladder went — so the loop has to tell it that THIS
  # round's ambiguous carried set was auto-continued rather than escalated.
  (( pftc )) && extra+=(--possible-false-trip-continued)
  # the append target's OWN open failure (e.g. a directory sits at the path)
  # is a shell-level redirection error, reported on the CURRENT stderr before
  # the trailing `2>/dev/null` would apply to it — brace-group it so the
  # 2>/dev/null covers the redirection setup too, not just the command (#971).
  { "$RENDER_PROGRESS" --changelist "$cl" --round "$r" --verdict "$v" "${extra[@]}" \
    >> "$work_dir/progress.md" ; } 2>/dev/null || true
}

# Write this round's review scope: the dispatch descriptor's changed_files
# (#911 — refreshed per round, so a file the previous fix pass created is
# reviewed rather than invisible behind a scope frozen at invocation start),
# minus a repo-internal work-dir's own state files (#909/#911 — those are loop
# state, never story code, and the dispatch's own exclusions cover only the
# default artifact prefixes). ONE definition, because #1434 may re-plan a round
# and must re-derive the scope the same way; two copies is how they drift.
# Returns non-zero on a failed extraction — the caller aborts the round rather
# than leaving a truncated scope behind.
write_round_scope() {  # $1 = descriptor JSON, $2 = round
  local desc="$1" r="$2"
  print -r -- "$desc" | jq -r '.changed_files[]?' > "$scope_file" || {
    print -u2 -- "resolve-story-loop: could not extract scope at round $r"; return 1 }
  # ONE definition of "a path the loop wrote, not the story" — the same helper
  # `_capture_fix_touched` uses. This function used to inline a work-dir-only
  # copy of it, which was strictly weaker: an in-repo `--status-file` (written by
  # `emit_and_exit` at every AWAITING_FIX, so an untracked changed file from
  # round 2 on) stayed in the scope and was handed to the panel as story code to
  # review, while the fix-touched set correctly dropped it. Two consumers of one
  # fact, disagreeing about the same path, is exactly what this function's own
  # header warns against.
  _drop_loop_internal_paths "$scope_file"
}

# Mint a working-tree identity, with the git seam BRIDGED explicitly (#1435).
#
# `GIT_TREE_ID_BIN` is one name in two scopes, and that is the whole reason this
# helper exists. `_capture_fix_touched` reads it as a parameter of THIS shell,
# while `$TREE_ID` is a child process that sees it only if it was EXPORTED — so a
# caller or test that sets it without exporting would get one binary minting the
# identities and another diffing them, which compares nothing and degrades
# SILENTLY (an unrelated tree pair diffs to some arbitrary set, so every
# `class` is mis-stamped rather than refused). Setting it on the invocation closes that,
# exactly as review-dispatch.zsh's `_delta_files` does. EVERY identity in this
# file goes through here, not just the #1435 ones: the #981 gate attestation and
# the #1434 round identity are comparisons of the same kind.
_tree_id() {  # $1 = repo
  GIT_TREE_ID_BIN="${GIT_TREE_ID_BIN:-git}" "$TREE_ID" "$1"
}

# --- per-round gate records (#1973) ------------------------------------------
# `<work-dir>/gate-<R>.json` holds {scope, attested, wall_s, slowest, jobs} for the
# gate that PRECEDED round R, and round R's history line carries it as `gate`
# (null without one). Measurement only: nothing here decides whether a gate
# runs or skips, and every failure costs the record, never the round.
#
# $3 is text holding a run-gate.zsh summary — a file's content, or a gate's
# captured stdout, of which the LAST line that is a summary counts. Anything
# else records nothing; $4 = "quiet" suppresses the note for that case (the
# loop's own --test-cmd need not be run-gate.zsh at all).
_gate_record() {  # $1 = round, $2 = attested (true|false), $3 = summary text, $4 = quiet
  [[ -n "$work_dir" && -d "$work_dir" ]] || return 0
  local rec=""
  rec=$(print -r -- "$3" | jq -Rsc --argjson att "$2" '
      [ split("\n")[] | (try fromjson catch null)
        | select(type == "object" and (.scope | type) == "string"
                 and (.wall_s | type) == "number" and (.files | type) == "array") ]
      | last
      | if . == null then empty else
          { scope, attested: $att, wall_s,
            slowest: ( [ .files[] | select(type == "object" and (.wall_s | type) == "number") ]
                       | sort_by(-.wall_s) | .[:10] | map({file, wall_s}) ),
            jobs: (if (.jobs | type) == "number" then .jobs else null end) }
        end' 2>/dev/null) || rec=""
  if [[ -z "$rec" ]]; then
    [[ "${4:-}" == quiet ]] || \
      print -u2 -- "resolve-story-loop: no run-gate.zsh summary for the round $1 gate — its history[].gate stays null (#1973)"
    return 0
  fi
  print -r -- "$rec" 2>/dev/null >| "$work_dir/gate-$1.json" || \
    print -u2 -- "resolve-story-loop: could not write the round $1 gate record to $work_dir/gate-$1.json (#1973)"
  return 0
}

# --- per-round step wall times (#2197) ---------------------------------------
# Prints round $1's history `step_wall_s` object, {panel, decide, risk, fix},
# every key a non-negative number or null. Step mode reads the conductor's
# --step-timings file; hook mode passes its own measured panel and fix seconds
# as $2 and $3 (empty = not timed). Telemetry only: anything unusable is a
# stderr note and a null, never a failed round. `fix` is the fix pass that
# preceded the round, so round 1's is always null.
_step_wall_rec() {  # $1 = round, $2 = hook panel seconds, $3 = hook fix seconds
  local nulls='{"panel":null,"decide":null,"risk":null,"fix":null}' raw="" rec=""
  if [[ -n "$review_cmd" ]]; then
    raw=$(jq -nc --arg p "${2:-}" --arg f "${3:-}" \
      '{panel: ($p | tonumber? // null), decide: null, risk: null, fix: ($f | tonumber? // null)}')
  elif [[ -z "$step_timings" ]]; then
    raw="$nulls"
  elif [[ ! -f "$step_timings" || ! -r "$step_timings" ]]; then
    print -u2 -- "resolve-story-loop: --step-timings is not a readable file ($step_timings) — round $1's step_wall_s stays null (#2197)"
    raw="$nulls"
  else
    raw=$(jq -ce 'if type == "object" then . else error end' -- "$step_timings" 2>/dev/null) || {
      print -u2 -- "resolve-story-loop: --step-timings is not one JSON object ($step_timings) — round $1's step_wall_s stays null (#2197)"
      raw="$nulls" }
  fi
  rec=$(jq -c '
      { panel, decide, risk, fix } as $in
      | [ $in | to_entries[] | select(.value != null and ((.value | type) != "number" or .value < 0)) | .key ] as $bad
      | { bad: $bad,
          rec: ($in | with_entries(.value |= (if type == "number" and . >= 0 then . else null end))) }' <<< "$raw" 2>/dev/null) || rec=""
  if [[ -z "$rec" ]]; then
    print -r -- "$nulls"; return 0
  fi
  local bad; bad=$(jq -r '.bad | join(", ")' <<< "$rec")
  [[ -z "$bad" ]] || \
    print -u2 -- "resolve-story-loop: --step-timings value(s) not a non-negative number for round $1: $bad — recorded as null (#2197)"
  if (( $1 == 1 )); then
    jq -c '.rec | .fix = null' <<< "$rec"
  else
    jq -c '.rec' <<< "$rec"
  fi
}

# Run --test-cmd — always the FULL gate: the loop never selects (#1973). Its
# stdout is captured, mirrored to stderr (the loop's stdout is the status JSON),
# and read for a run-gate.zsh summary to record against round $1, the round this
# gate precedes. Returns the command's own exit status.
_run_test_cmd() {  # $1 = the round this gate precedes
  local out="" rc=0
  [[ -n "$work_dir" && -d "$work_dir" ]] && out="$work_dir/.gate-out-$1.txt"
  if [[ -n "$out" ]] && { : 2>/dev/null >| "$out"; }; then
    ( cd "$repo" && eval "$test_cmd" ) >> "$out"; rc=$?
    cat -- "$out" >&2 2>/dev/null
    (( rc == 0 )) && _gate_record "$1" false "$(<"$out")" quiet
    rm -f -- "$out" 2>/dev/null
  else
    ( cd "$repo" && eval "$test_cmd" ) >&2; rc=$?
  fi
  return $rc
}

# --- fix-touched capture (#1435) -------------------------------------------
# The set of repo artifacts a round's FIX PASS created or modified, persisted as
# `<work-dir>/fix-touched-<round>.txt` — repo-relative, one path per line. It is
# what `consolidate-findings.zsh --fix-touched` derives its `class` from. No
# verdict reads it: the residue predicate stopped in #1571 and was retired with
# its terminal by #2580, so a failure here costs the round's `class` and nothing
# else.
#
# FILE-SET membership, not hunk-level: it matches the finding's own `.file`
# granularity and stays robust to the line drift that the #983 proximity matcher
# had to be rebuilt around.
#
# Normalisation and exclusions are review-dispatch.zsh's `_normalise_paths`,
# deliberately identical: the loop's own artifacts under `.review/` and the
# telemetry JSONL are never story code, so a fix pass that only wrote there
# touched NOTHING reviewable — and an empty set means every blocker is a
# `new_defect`. One rule for what counts as a repo path, or the `class` stamp and
# the review scope would disagree about the same file.
#
# Both ends are `git write-tree` identities (git-tree-id.zsh), so tracked edits,
# deletions and untracked additions are compared by one uniform rule — the same
# reason `_delta_files` uses `diff-tree` rather than `git diff <tree>`.
_capture_fix_touched() {   # $1 = base tree id, $2 = round
  local base_tree="$1" r="$2" cur="" out=""
  out="$work_dir/fix-touched-$r.txt"
  # Every failure below leaves NO file, which is deliberate: an ABSENT set makes
  # the loop omit `--fix-touched` entirely, so NO blocker is stamped — which is
  # how a reader tells "no fix-touched information" from "the fix pass touched
  # nothing" (an EMPTY set, which stamps every blocker `new_defect`). Announce
  # it, because a round whose `by class:` row is dark is otherwise
  # indistinguishable from one whose fix pass genuinely touched nothing.
  # It gates no verdict.
  rm -f -- "$out"
  [[ -n "$base_tree" ]] || {
    print -u2 -- "resolve-story-loop: no pre-fix tree identity for round $r — the fix-touched set cannot be computed (#1435); the round that consolidates against it will carry no class, so its by-class row is dark (no verdict reads the set)"
    return 1 }
  cur=$(_tree_id "$repo" 2>/dev/null) || cur=""
  [[ -n "$cur" ]] || {
    print -u2 -- "resolve-story-loop: could not compute the post-fix tree identity for round $r — the fix-touched set cannot be computed (#1435); the round that consolidates against it will carry no class, so its by-class row is dark (no verdict reads the set)"
    return 1 }
  # `pipefail` is set, so a failing diff-tree fails the pipeline rather than
  # yielding an empty set that would read as "the fix pass touched nothing" —
  # which classifies every blocker `new_defect` and is a claim, not a gap.
  # ONE seam for BOTH halves of the comparison. The two tree ids are minted by
  # git-tree-id.zsh, which honours GIT_TREE_ID_BIN — so pinning a different
  # variable here would let stub-minted ids be diffed by real git (or the
  # reverse), which is not a comparison of anything. review-dispatch.zsh bridges
  # the two the same way in `_delta_files`.
  #
  # `-c core.quotePath=false`: the default TRUE makes diff-tree emit a non-ASCII
  # path as `"src/caf\303\251.zsh"` — quotes and octal escapes included — a
  # spelling that can never equal the plain UTF-8 `.file` a reviewer reports. The
  # blocker would then be stamped `new_defect` and counted outside the set: fail-
  # closed for the VERDICT, but a confidently wrong number in the class histogram
  # the grant decision reads. review-dispatch.zsh's own path listings carry the
  # same flag for the same reason, so the two sets keep one spelling.
  #
  "${GIT_TREE_ID_BIN:-git}" -C "$repo" -c core.quotePath=false \
    diff-tree -r --name-only "$base_tree" "$cur" \
    | sed -E 's#^\./##' | sort -u \
    | sed -e '/^$/d' -e '\#^\.review/#d' -e '\#^\.claude/telemetry/#d' > "$out" || {
    print -u2 -- "resolve-story-loop: could not diff $base_tree..$cur for the round $r fix-touched set (#1435); the round that consolidates against it will carry no class, so its by-class row is dark (no verdict reads the set)"
    rm -f -- "$out"
    return 1 }
  # ...then drop the loop's OWN caller-chosen in-repo artifacts (#1435). Done
  # here rather than as another `sed` address: these paths come from the command
  # line, and splicing one into a regex makes the caller's directory name a
  # PATTERN. `.loop-wd` would delete a genuine `xloop-wd/foo.py` (`.` is a
  # wildcard), a `#` in the name would close sed's address early — and with
  # `pipefail` set that kills the whole capture, so a supported work-dir silently
  # blanks the round's `class` stamps. `${(b)…}` glob-quotes the prefix, so the match is
  # literal, and it is the same idiom `write_round_scope` uses on the same fact.
  _drop_loop_internal_paths "$out"
  return 0
}

# Filter $1 IN PLACE, removing every line under the repo-internal work-dir and
# every line naming a repo-internal --status-file / --findings-file, plus the
# in-repo --telemetry-dir sink (#1226, `tdir_active` / `tdir_rel`). All are
# resolved once near the top of the run; when they are empty this is a no-op.
_drop_loop_internal_paths() {  # $1 = file of repo-relative paths
  local f="$1"
  [[ -s "$f" ]] || return 0
  (( ${#loop_internal_files} > 0 )) || [[ -n "$wd_rel" ]] || (( tdir_active )) || return 0
  local -a lines
  lines=("${(@f)$(<"$f")}")
  # `${(b)…}` alone is NOT enough: it produces the escaped text, but a parameter
  # expansion result is not re-read as a pattern, so the backslashes match
  # literally and nothing is removed. The pattern has to go through `${~…}` to be
  # interpreted. Invisible for a metachar-free name like `.loop-wd` — which is
  # why it survived unnoticed — and wrong for any work-dir carrying `[`, `?`,
  # `(`, `|` or `^`, where the loop's own state files then leak straight back
  # into the set that stamps `class`.
  local pat=""
  if [[ -n "$wd_rel" ]]; then
    pat="${(b)wd_rel}*"
    lines=(${lines:#${~pat}})
  fi
  local _f=""
  for _f in "${loop_internal_files[@]}"; do
    pat="${(b)_f}"
    lines=(${lines:#${~pat}})
  done
  # the in-repo --telemetry-dir sink (#1226): a `.jsonl` directly inside it.
  # `[^/]##` needs extendedglob, scoped to this function by localoptions.
  if (( tdir_active )); then
    setopt localoptions extendedglob
    pat="${(b)tdir_rel}[^/]##.jsonl"
    lines=(${lines:#${~pat}})
  fi
  if (( ${#lines} )); then
    print -rl -- "${lines[@]}" > "$f"
  else
    : > "$f"
  fi
}

# Promote the NEXT round to the closing full sweep (#1434), granting the one
# round beyond --max-rounds when the budget is already spent. Its one trigger is
# a zero-blocker delta round. #1435 §9 gave it a second — a delta round whose
# residue conditions held — and #2580 retired that trigger with the residue
# terminal, so `CONVERGED` is still only ever declared on a full sweep.
_promote_closing_sweep() {  # $1 = the round doing the promoting
  # The parameter is named `round` — shadowing the caller's loop variable, which
  # is harmless here (this function reads nothing else from it) and deliberate:
  # the increment is pinned across code and prose by a tripwire that greps for
  # the literal `closing_sweep_round=$(( round + N ))`, so spelling it any other
  # way silently removes the guard that keeps every restatement of the one-round
  # grant in lockstep (#993/#1434).
  local round="$1"
  closing_sweep_round=$(( round + 1 ))
  print -r -- "$closing_sweep_round" > "$closing_sweep_file" || {
    print -u2 -- "resolve-story-loop: could not record the closing sweep at $closing_sweep_file"; return 1 }
  # The grant, once and by exactly one round: a run that spent its whole budget
  # is precisely the run whose safety net matters most, so skipping the sweep
  # there would remove it exactly when it is least affordable to. --max-rounds
  # itself is untouched (see emit_and_exit).
  # Compare and assign against the ceiling IN FORCE, never the passed flag.
  # Since #1576 `effective_max` can already sit above `max_rounds` on a human
  # grant, and a plain assignment keyed on the flag would pull it back DOWN —
  # throwing away granted rounds and reporting BUDGET_EXHAUSTED for rounds the
  # human had already given. `closing_sweep_granted` therefore means what it
  # says: the sweep needed a round beyond the ceiling in force.
  if (( closing_sweep_round > effective_max )); then
    effective_max=$closing_sweep_round
    closing_sweep_granted=1
  fi
  return 0
}

# The cadence guard (#1435 §10). Refuses the round when its findings were
# produced against a different tree than the one about to be consolidated.
#
# Silent when it cannot tell — an absent stamp (an older work-dir, a hand-seeded
# resume) or an unmintable identity. That is the same fail-quiet direction the
# rest of this file takes for missing state: the guard catches a cadence
# MISTAKE, and a toolless or half-migrated environment should lose the detection
# rather than the run.
_cadence_check() {   # $1 = round, $2 = source: "attested" | "stamp"
  local r="$1" want="$2" recorded="" now="" moved="" n_moved=0 src=""
  # TWO sources, one per wiring — see the `case` below for which runs when.
  #
  #   * `--findings-tree` — the identity the SESSION minted before it ran this
  #     round's panel. In step mode the panel runs BETWEEN invocations, so the
  #     loop's own stamp is taken after any fix the session applied first and
  #     would agree with itself no matter what: the session has to attest what
  #     its reviewers actually read. Same identity, same binary
  #     (`git-tree-id.zsh`), so the two are directly comparable.
  #   * the loop's own per-round stamp — covers HOOK mode, where the panel runs
  #     inside the invocation and a `--review-cmd` that rewrites the tree is
  #     caught without any cooperation.
  #
  # Deliberately NOT `--gate-attest`: that answers "may I skip the duplicate
  # test run", which is a claim about the SUITE, not about which tree the
  # reviewers read. Conflating them would let one flag suppress the other.
  # The CALLER picks the source, because the two are checked at different
  # moments and letting either stand in for the other refuses honest runs:
  #
  #   * `attested` runs ONCE, early, before the resume capture and before
  #     `--test-cmd`. It must precede the gate — a suite that writes into the
  #     tree (a regenerated fixture, a formatter invoked from a test) would
  #     otherwise look like a cadence violation, and on the non-plugin stacks
  #     the loop is told to run that gate itself.
  #   * `stamp` runs at consolidation, and is hook mode's arm: there the panel
  #     runs INSIDE the invocation, so a `--review-cmd` that rewrites the tree
  #     is caught with no cooperation from the caller.
  local stamp_file=""
  case "$want" in
    attested)
      [[ -n "$findings_tree" ]] || return 0
      recorded="${findings_tree//[[:space:]]/}"
      src="--findings-tree" ;;
    stamp)
      stamp_file="$work_dir/dispatch-tree-$r.txt"
      [[ -s "$stamp_file" ]] || return 0
      recorded="${$(<"$stamp_file")//[[:space:]]/}"
      src="this round's recorded dispatch tree" ;;
    *) return 0 ;;
  esac
  [[ -n "$recorded" ]] || return 0
  # A caller-supplied identity this repo cannot resolve is NOT the documented
  # silent case: the caller believes the guard ran. Announce it and degrade,
  # rather than letting the `diff-tree` below fail into a bare `return 0`.
  if [[ "$want" == "attested" ]]; then
    "${GIT_TREE_ID_BIN:-git}" -C "$repo" rev-parse --verify --quiet "${recorded}^{tree}" >/dev/null 2>&1 || {
      print -u2 -- "resolve-story-loop: --findings-tree ($recorded) does not resolve to a tree in $repo — the #1435 cadence guard is OFF for round $r"
      return 0 }
  fi
  now=$(_tree_id "$repo" 2>/dev/null) || now=""
  [[ -n "$now" ]] || return 0
  [[ "$recorded" == "$now" ]] && return 0
  # The identities differ — but a bare inequality is NOT the question. The
  # panel writes its findings sink, and the loop its own bookkeeping, inside the
  # repo on perfectly healthy runs, and both move the tree id. Ask the question
  # that matters instead: did any REVIEWABLE file change? Same normalisation and
  # same exclusions as the fix-touched capture, because it is the same notion of
  # "a file the story is about" — a second definition here would fire on runs the
  # capture considers untouched.
  moved="$work_dir/.cadence-$r.txt"
  rm -f -- "$moved"
  "${GIT_TREE_ID_BIN:-git}" -C "$repo" -c core.quotePath=false \
    diff-tree -r --name-only "$recorded" "$now" \
    | sed -E 's#^\./##' | sort -u \
    | sed -e '/^$/d' -e '\#^\.review/#d' -e '\#^\.claude/telemetry/#d' > "$moved" || {
    # cannot tell -> say nothing, like every other gap in this file
    rm -f -- "$moved"; return 0 }
  _drop_loop_internal_paths "$moved"
  n_moved=$(grep -c . -- "$moved" 2>/dev/null) || n_moved=0
  (( n_moved > 0 )) || { rm -f -- "$moved"; return 0 }
  local listing=""
  listing=$(head -n 10 -- "$moved" | sed 's/^/    /')
  rm -f -- "$moved"
  refuse_stale_findings "round $r's findings were produced against tree $recorded ($src), but the working tree is now $now, and $n_moved reviewable file(s) changed in between:
$listing
Those findings describe a tree that no longer exists. The cadence is: a round's findings reach the loop BEFORE that round's fix pass runs, always — otherwise the fix-touched set (and every \`class\` derived from it) attributes this round's blockers to a fix pass that had already happened. Re-run this round's panel against the current tree and pass its aggregate, or discard the fix and re-consolidate. (This is not --gate-attest, which answers a different question and neither causes nor suppresses this refusal.)"
}

# The residue predicate `_residue_holds` (#1435, amended #1571) lived here. It
# decided when a zero-CRITICAL window on a full sweep could turn the two
# escalating rungs into CONVERGED_WITH_RESIDUE (14). #2580 retired that
# terminal, so the predicate and both of its ladder rungs are gone; nothing
# here decides that a run with open blockers may open a PR.

# --- the one-shot all-ambiguous auto-continue (#1498) ------------------------
# #983 already auto-continues a VERIFIED false trip — a carried match whose title
# is fully disjoint from its matched prior's, so the finding is demonstrably a
# different one that merely landed inside the proximity window. A POSSIBLE false
# trip (#913/#969) is the case in between: the titles differ but are not
# disjoint, so the loop cannot tell a reworded survivor from a new neighbour. It
# still ends the run today, and twice in one #1435 session it did so on a round
# where EVERY carried match was one and the assessment said as much — 41 minutes
# of a human's wall clock spent confirming what the loop had already reported.
#
# The rung below buys exactly one round in that state, and nothing else. It is
# NOT a bar lowered: the matches stay carried blockers the next round must
# verify, one Critical anywhere in the carried set vetoes, an exact-title match
# beside them vetoes, the ceiling is untouched, and an identity gets one
# continuation for the whole run — a second ambiguous match on it is evidence of
# a stuck blocker, which is what the escalation is for.

# The identities of this round's carried set, one per line, deduplicated.
# BOTH titles of each match are recorded — the item's own and its matched
# prior's — because the ambiguity being continued is precisely a rewording, and
# recording only the current title would let the next round's fresh wording buy
# a second continuation for the same defect.
#
# `normtitle` is the CONSOLIDATOR's own normalisation, transcribed rather than
# invented: one definition, two readers. Because it collapses every whitespace
# run to a single space, a reviewer-authored title can hold no tab and no
# newline, so it can neither forge a field separator nor forge a record.
_pft_identities() {   # $1 = changelist -> identity lines on stdout
  jq -r '
    def normtitle: ((. // "") | tostring | ascii_downcase | gsub("\\s+"; " ")
      | sub("^ +"; "") | sub(" +$"; ""));
    def normfile: ((. // "") | tostring | sub("^\\./"; ""));
    [ (.blocking // [])[] | select(.non_converging == true)
      | (.file | normfile) as $f
      | ((.dimension // "") | tostring) as $d
      | ( [$f, $d, (.title | normtitle)] | join("\t") ),
        ( [$f, $d, (.matched_prior.title | normtitle)] | join("\t") ) ]
    | unique | .[]' -- "$1"
}

# Does this round's carried set meet the FINDINGS half of the rung? The ceiling
# and marker halves are the caller's, so this stays a pure read of one file.
#
# `$stamped` is the same predicate the four sibling surfaces use (progress
# block, escalation table, escalation assessment, telemetry payload): an
# unstamped changelist escalates as it does today, and an ABSENT flag is never
# read as a pass. The empty-carried-set guard runs before the `all` tests
# because `[] | all` is true, and a vacuous yes here would auto-continue a round
# that has no ambiguity at all.
_pft_findings_qualify() {   # $1 = changelist
  local v=""
  v=$(jq -r '
    (.blocking // []) as $blk
    | ((($blk | length) == 0) or ([ $blk[] | has("non_converging") ] | all)) as $stamped
    | ([ $blk[] | select(.non_converging == true) ]) as $carried
    | if ($stamped | not) then "no"
      elif ($carried | length) == 0 then "no"
      elif ([ $carried[] | .possible_false_trip == true ] | all | not) then "no"
      elif ([ $carried[] | select(.priority == "Critical") ] | length) > 0 then "no"
      else "yes" end' -- "$1" 2>/dev/null) || return 1
  [[ "$v" == "yes" ]]
}

# How many continuations the marker records: distinct leading round fields.
# Derived from the same file that holds the identities, so there is no second
# artifact for a partial write to desynchronise.
# An absent or empty marker is a real 0. A marker that EXISTS but yields no
# numeric round field is a degradation, not a fact, and it is announced —
# the same treatment the closing-sweep adoption gives a garbage sidecar, and
# what keeps a reported number either reliable or visibly withheld.
_pft_count() {
  [[ -s "$pft_marker" ]] || { print -r -- 0; return 0 }
  local n=""
  n=$(cut -f1 -- "$pft_marker" 2>/dev/null | sort -u | grep -c '^[0-9][0-9]*$') || n=""
  [[ "$n" == <-> ]] && (( n > 0 )) || {
    print -u2 -- "resolve-story-loop: ignoring an unreadable possible-false-trip marker in $pft_marker — this run's spent continuations will report as 0 (#1498)"
    n=0 }
  print -r -- "$n"
}

# Is round $1 an EXTENSION round (#2577)? Decided from the GRANT LEDGER, never
# from this invocation's --max-rounds: the documented resume after a grant
# passes the RAISED ceiling as the flag (extension-grant.md step 5, and the
# automatic grant's echoed ceiling), so a flag-relative test would see no
# granted round at all. `<work-dir>/grants.jsonl` is written by record-grant.zsh
# for human and automatic grants alike (#2576) and cleared on a fresh run; every
# line carries the run's `original_max_rounds`. A round is an extension round
# when the ledger is non-empty and the round is past the first line's
# `original_max_rounds` — so the #1434 closing sweep of an extended run counts,
# and that of a run with no grant does not. With no readable ledger (absent, or
# a first line that is not a bounded integer) the fallback is the flag-relative
# test: past --max-rounds AND the ceiling adopted from the work-dir sidecar.
# Exit 0 = extension round. ONE definition, used by both call sites (the
# up-front --risk validation and the consolidator's --extension), so the two
# cannot disagree.
_is_extension_round() {   # $1 = round
  local ledger="$work_dir/grants.jsonl" orig=""
  if [[ -s "$ledger" ]]; then
    orig=$(head -n 1 -- "$ledger" | jq -r '.original_max_rounds // empty' 2>/dev/null) || orig=""
    if [[ "$orig" == <-> ]] && (( ${#orig} <= 18 )); then
      (( $1 > 10#$orig ))
      return
    fi
  fi
  (( $1 > max_rounds )) && [[ "$max_rounds_source" == "work-dir" ]]
}

# The rung itself: 0 (and the marker appended, the count incremented) when the
# round auto-continues, non-zero when it must escalate.
#
# Every refusal BEFORE the append leaves the marker untouched, which is what
# lets the vetoes be asserted on an absent file. A failed append refuses too,
# and the records it did write only make the bound STRICTER — never looser — so
# the failure direction is the safe one: continuing on a lost record would spend
# the one-shot bound invisibly and let the same identity continue again next
# round, which is the one thing this rung must never do.
_pft_auto_continue() {   # $1 = round, $2 = this round's changelist
  local r="$1" cl="$2" ids="" recorded="" rc=0
  local -a recs
  # The ceiling bound is load-bearing, not decorative: the `while (( round <=
  # effective_max ))` loop exited with an EMPTY loop_status falls through to the
  # `*)` arm of the exit `case` and emits a bare-status exit 1 — an operational
  # failure, not a terminal. At the ceiling the existing paths stand as they are.
  (( r < effective_max )) || return 1
  [[ -n "$work_dir" && -n "$pft_marker" ]] || return 1
  _pft_findings_qualify "$cl" || return 1
  ids=$(_pft_identities "$cl") || return 1
  [[ -n "$ids" ]] || return 1
  # ...and the one-shot bound. A hit on EITHER recorded title counts, which is
  # what stops the rewording that made the match ambiguous from buying a second
  # continuation. The comparison is against everything after the marker's first
  # tab, so a path holding a tab cannot shift the fields apart.
  # ...matched by ONE grep over the whole identity list rather than a grep per
  # identity, so a grep ERROR (exit 2) is distinguishable from "no match"
  # (exit 1). Treating the two alike would make this the one fail-OPEN path in a
  # helper whose every other failure escalates — and the state it would fail
  # open into, spending the one-shot bound while believing nothing was recorded,
  # is the one the rung must never reach.
  if [[ -s "$pft_marker" ]]; then
    recorded=$(cut -f2- -- "$pft_marker" 2>/dev/null) || return 1
    rc=0
    print -r -- "$recorded" | grep -qxF -f <(print -r -- "$ids") || rc=$?
    (( rc == 0 )) && return 1
    (( rc == 1 )) || {
      print -u2 -- "resolve-story-loop: could not test the recorded possible-false-trip identities in $pft_marker — declining the auto-continue (#1498)"
      return 1 }
  fi
  # ONE append, not one per identity. A partial write would leave the marker
  # holding this round while `pft_continues` had never moved — and since the
  # count is DERIVED from the marker on the next --resume, the two would then
  # disagree about the same run, which is exactly what deriving it from one file
  # exists to prevent. Derived here too, for the same reason: after the write
  # the marker is the answer, so nothing is incremented alongside it.
  recs=("${(@f)ids}")
  print -rl -- "${(@)recs/#/$r	}" >> "$pft_marker" || {
    print -u2 -- "resolve-story-loop: could not record the round $r possible-false-trip auto-continue at $pft_marker — declining the auto-continue (#1498)"
    return 1 }
  pft_continues=$(_pft_count)
  return 0
}

# Carry accounting (#1583) — the CARRY-UNACCOUNTED arm of STALE_FINDINGS.
#
# From round 2 on the panel is handed the previous round's blockers to verify
# (`verify-<R>.json`, #1434). Since #2010 each carried entry has ONE owner — the
# reviewer of its own dimension, the only one shown it (`review-dispatch.zsh
# split-carry`) — and that reviewer reports ONE of three outcomes for it:
# CONFIRMED (it names where the fix is), RE-RAISED (it observed the defect
# still present, with evidence, and the re-raise is in the findings file) or
# UNCONFIRMED (it could not establish either). (Retired: before #2010 every
# reviewer accounted for every entry and one confirmation from any of them
# retired it.) An owner's ignorance is a count, not a defect: an unconfirmed
# entry never becomes a blocking finding on its own. What the loop refuses is
# a carried identity that its owner neither confirmed nor re-raised — silent,
# reported-unconfirmed, or never dispatched alike (fail-closed on EVERY round,
# the closing sweep and the final round included), and a record naming more
# than one reviewer — because consuming such a round would drop it from
# `verify-<R+1>.json` (written from `.blocking`) and the run could converge with
# the blocker unfixed.
#
# The accounting reaches the loop as an array of per-identity records —
#   [{file, dimension, title, confirmed:[reviewer…], re_raised:[…], unconfirmed:[…]}]
# — via `--carry-accounting FILE` in step mode, or the panel's
# `<findings-path>.carry.json` sidecar in hook mode. Entries are matched to the
# carry by the consolidator's own identity normalisation (file stripped of
# `./`, dimension verbatim, title lower-cased and whitespace-collapsed), and an
# entry in the findings file AT the carried identity — same file, dimension
# and title, whatever its line — or one the consolidator matched to the carried
# prior (`non_converging: true`) counts as a re-raise whether or not the
# accounting lists one — the findings file IS the evidence. The identity test
# is deliberately line-free: the consolidator's proximity window (ten lines)
# is a cross-round MATCHING heuristic, and a fix pass that inserts more than
# that above the defect would otherwise turn an honest re-raise at the shifted
# line into an "unevidenced" refusal whose remedy is already satisfied.
# A re-raise the risk pass demoted (#1921) — a suggestion at the carried
# identity stamped `demoted: true` — is evidence too, and RETIRES the entry as
# `demoted`: the reviewer did re-raise it, the risk pass judged it below the
# floor, and the carry is written from `.blocking`, so it is not carried on.
# Refusing it instead could never clear: every re-dispatch re-raises the same
# finding and the same assessment demotes it again. A reviewer's OWN
# SUGGESTION-level re-raise carries no `demoted` stamp and is still refused.
#
# Ordering is the safety property: this runs AFTER consolidation (it needs the
# matched priors) and BEFORE the changelists append and the `verify-<R+1>.json`
# write, so a refused round leaves `verify-<R>.json` as the carry and the
# accumulators untouched — the round simply re-runs on --resume. Every refusal
# here is a caller mistake, resumable, so it takes the STALE_FINDINGS door:
#   * a non-empty carry with NO accounting supplied;
#   * an accounting file that is not the shape above — including, since
#     #2010, a record whose three arrays together name more than one distinct
#     reviewer (the retired every-reviewer shape);
#   * an accounting entry that names no carried identity (a typo, or a stale
#     file from another round — silently ignoring it would let the real entry
#     go unaccounted);
#   * a record that claims a re-raise the findings file does not carry — the
#     accounting alone is not evidence; refused by name, and it does NOT
#     populate carry_unconfirmed[] (the entry was accounted for, wrongly);
#   * a carried identity neither confirmed nor re-raised — the status JSON's
#     `carry_unconfirmed[]` names each one for the progress block; nothing here
#     ever reaches `.blocking`.
# On an accepted round the changelist is stamped with
#   carry_accounting: {total, confirmed:[id…], re_raised:[id…], unconfirmed:[id…]}
# plus `demoted:[id…]` only when the risk pass retired a carried entry (absent
# means none, as the consolidator's `summary.risk_demoted` is absent when no
# demotion ran)
# (each id `{file, dimension, title}` as the carry spelled it; `total: 0` with
# three empty arrays on an empty-carry round, round 1 included) so
# render-progress-block.zsh reads the triple from the changelist it already
# consumes — an ABSENT key is a pre-#1583 changelist, which it renders as
# `(no accounting)` rather than as three zeros.
_carry_account() {   # $1 = round; reads $fix_verification, $changelist, $findings_path
  local r="$1" src="" carried=0 carry_json='[]' acct="" stamp="" detail="" unmatched=""
  if [[ -n "$fix_verification" && -s "$fix_verification" ]]; then
    carried=$(jq 'length' -- "$fix_verification") || {
      print -u2 -- "resolve-story-loop: could not read the fix-verification carry $fix_verification for the carry accounting at round $r"; exit 1 }
    [[ "$carried" == <-> ]] || {
      print -u2 -- "resolve-story-loop: non-numeric fix-verification length at round $r ($fix_verification): ${carried:-<empty>}"; exit 1 }
    carry_json=$(<"$fix_verification")
  fi
  if (( step_mode )); then
    src="$carry_accounting"
  else
    [[ -s "$findings_path.carry.json" ]] && src="$findings_path.carry.json"
  fi
  if [[ -z "$src" ]]; then
    if (( carried > 0 )); then
      local expected="--carry-accounting FILE in step mode, <findings-path>.carry.json in hook mode"
      if (( ! step_mode )); then
        # name the concrete sidecar, and tell a failed hook write ("exists but
        # is empty") from a hook that never wrote one
        if [[ -e "$findings_path.carry.json" ]]; then
          expected="$findings_path.carry.json, which exists but is empty — the hook's write failed"
        else
          expected="$findings_path.carry.json, which the hook must write on a carried round"
        fi
      fi
      refuse_stale_findings "carry unaccounted: round $r carries $carried entries but no carry accounting was supplied (expected $expected) — verify-$(( r + 1 )).json was NOT written and verify-$r.json remains the carry."
    fi
    stamp='{"total":0,"confirmed":[],"re_raised":[],"unconfirmed":[]}'
  else
    [[ -s "$src" ]] || \
      refuse_stale_findings "carry unaccounted: round $r names the carry accounting $src, which is missing or empty — verify-$(( r + 1 )).json was NOT written and verify-$r.json remains the carry."
    # -s + `length == 1`, like every sibling guard: a multi-value file (the `>>`
    # slip) must not pass on its LAST value while --slurpfile below reads its
    # FIRST
    jq -e -s 'length == 1 and (.[0] | type == "array" and all(.[];
             type == "object" and (.file | type) == "string" and (.dimension | type) == "string"
             and (.title | type) == "string" and ((.confirmed // []) | type) == "array"
             and ((.re_raised // []) | type) == "array" and ((.unconfirmed // []) | type) == "array"))' \
       -- "$src" >/dev/null 2>&1 || \
      refuse_stale_findings "carry unaccounted: round $r's carry accounting $src is not an array of {file, dimension, title, confirmed[], re_raised[], unconfirmed[]} records — verify-$(( r + 1 )).json was NOT written and verify-$r.json remains the carry."
    # One owner per carried entry (#2010): the records of one carried identity
    # speak for ONE reviewer, the owner of its dimension, so records whose arrays
    # together name two distinct reviewers — in one record or split across
    # several, which the accounting below merges — are the pre-#2010
    # every-reviewer shape: the same wrong-shape ground as above, so they take
    # the same carry-repair recovery. Grouped by the identity the accounting
    # matches on.
    local multi=""
    multi=$(jq -r '
      def safe: tostring | gsub("[\r\n`\\\\]"; " ") | .[0:200];
      def normtitle: ((. // "") | tostring | ascii_downcase | gsub("\\s+"; " ")
        | sub("^ +"; "") | sub(" +$"; ""));
      def normfile: ((. // "") | tostring | sub("^\\./"; ""));
      def names: [ (.confirmed // [])[], (.re_raised // [])[], (.unconfirmed // [])[] ] | map(tostring);
      [ group_by([ (.file | normfile), ((.dimension // "") | tostring), (.title | normtitle) ])[]
        | select(([ .[] | names[] ] | unique | length) > 1)
        | .[0] as $r
        | "\"\($r.title | safe)\" (\($r.file | safe), \($r.dimension | safe)) names "
          + ([ .[] | names[] ] | unique | map(safe) | join(", ")) ]
      | join("; ")' -- "$src") || {
      print -u2 -- "resolve-story-loop: could not read the carry accounting at round $r"; exit 1 }
    [[ -z "$multi" ]] || \
      refuse_stale_findings "carry unaccounted: round $r's carry accounting $src is not an array of {file, dimension, title, confirmed[], re_raised[], unconfirmed[]} records with one reviewer each — every carried entry is accounted for by its owning dimension's reviewer alone, and these records name more than one: $multi — verify-$(( r + 1 )).json was NOT written and verify-$r.json remains the carry."
    # NB: no apostrophes in this block — the jq program is single-quoted. Element
    # equality is tested with any(), never index(): on an array-of-arrays input
    # jq's index() searches for a SUBSEQUENCE, not an element.
    acct=$(jq -c --argjson carry "$carry_json" --slurpfile acct "$src" --slurpfile cl "$changelist" '
      def normtitle: ((. // "") | tostring | ascii_downcase | gsub("\\s+"; " ")
        | sub("^ +"; "") | sub(" +$"; ""));
      def normfile: ((. // "") | tostring | sub("^\\./"; ""));
      def ident: [ (.file | normfile), ((.dimension // "") | tostring), (.title | normtitle) ];
      def strs: (. // []) | map(tostring) | unique;
      ($acct[0]) as $a | ($cl[0]) as $c
      | ([ ($c.blocking // [])[]
           | (.file | normfile) as $f | ((.dimension // "") | tostring) as $d
           | [$f, $d, (.title | normtitle)],
             (if .non_converging == true then [$f, $d, (.matched_prior.title | normtitle)] else empty end) ]) as $rr_ids
      | ([ ($c.suggestions // [])[] | select(.demoted == true)
           | [(.file | normfile), ((.dimension // "") | tostring), (.title | normtitle)] ]) as $demoted_ids
      | ([ $carry[] | ident ]) as $carry_ids
      | ([ $a[] | (ident) as $i | select(any($carry_ids[]; . == $i) | not) | {file, dimension, title} ]) as $unmatched
      | ([ $carry[] | . as $e | (ident) as $i
           | ([ $a[] | select((ident) == $i) ]) as $m
           | ([ $m[] | .confirmed | strs[] ] | unique) as $conf
           | ([ $m[] | .re_raised | strs[] ] | unique) as $rr
           | ([ $m[] | .unconfirmed | strs[] ] | unique) as $unc
           | (any($rr_ids[]; . == $i)) as $in_findings
           | { id: {file: $e.file, dimension: ($e.dimension // ""), title: $e.title},
               outcome: (if ($conf | length) > 0 then "confirmed"
                         elif $in_findings then "re_raised"
                         elif any($demoted_ids[]; . == $i) then "demoted"
                         elif ($rr | length) > 0 then "unevidenced"
                         else "unconfirmed" end),
               reporters: $unc, claimants: $rr } ]) as $rows
      | { total: ($carry | length),
          confirmed: [ $rows[] | select(.outcome == "confirmed") | .id ],
          re_raised: [ $rows[] | select(.outcome == "re_raised") | .id ],
          unconfirmed: [ $rows[] | select(.outcome == "unconfirmed") | .id ],
          demoted: [ $rows[] | select(.outcome == "demoted") | .id ],
          detail: [ $rows[] | select(.outcome == "unconfirmed") | {id, reporters} ],
          unevidenced: [ $rows[] | select(.outcome == "unevidenced") | {id, claimants} ],
          unmatched: $unmatched }' -n) || {
      print -u2 -- "resolve-story-loop: could not compute the carry accounting at round $r"; exit 1 }
    # Every string below lands in progress.md and on stderr, and every one of
    # them is reviewer-authored (a carried title, a record's file/dimension, a
    # reviewer name) — the same threat model render-progress-block.zsh states
    # for the same file, so the same `safe`: no newline or backtick may forge a
    # progress line or break out of its markdown span. NB: no apostrophes in
    # these jq programs — they are single-quoted.
    unmatched=$(print -r -- "$acct" | jq -r '
      def safe: tostring | gsub("[\r\n`\\\\]"; " ") | .[0:200];
      .unmatched | map("\"\(.title | safe)\" (\(.file | safe), \(.dimension | safe))") | join("; ")') || {
      print -u2 -- "resolve-story-loop: could not read the carry accounting at round $r"; exit 1 }
    [[ -z "$unmatched" ]] || \
      refuse_stale_findings "carry unaccounted: round $r's carry accounting names entries that are not in verify-$r.json: $unmatched — every record must name a carried identity (file, dimension, title); fix the file and re-invoke. verify-$(( r + 1 )).json was NOT written and verify-$r.json remains the carry."
    # ONE refusal for every unaccounted identity of the round, two shapes in it:
    #   * a re-raise the accounting CLAIMS but the findings file does not carry
    #     — not evidence: the carry is written from `.blocking`, so accepting
    #     the claim would retire the entry with nothing to carry it forward,
    #     the exact ride-out this arm exists to close. Named as such, so the
    #     operator can tell it from an unconfirmed entry, and it does NOT
    #     populate carry_unconfirmed[] (the entry was accounted for — wrongly);
    #   * an entry no reviewer confirmed and no reviewer re-raised — silent or
    #     reported-unconfirmed alike — which carry_unconfirmed[] lists.
    # Both shapes are named in the same message so the operator learns every
    # unaccounted identity in one invocation rather than one per re-invoke, and
    # carry_unconfirmed[] is set BEFORE the refusal for the same reason.
    carry_unconfirmed_json=$(print -r -- "$acct" | jq -c '.unconfirmed') || carry_unconfirmed_json='[]'
    detail=$(print -r -- "$acct" | jq -r '
      def safe: tostring | gsub("[\r\n`\\\\]"; " ") | .[0:200];
      def ident: "carried entry \"\(.id.title | safe)\" (\(.id.file | safe), \(.id.dimension | safe))";
      ( [ .unevidenced[] | ident + " is re-raised in the accounting by " + (.claimants | map(safe) | join(", "))
                           + " but the findings file of this round carries no blocking entry at that identity (same file, dimension and title)" ]
        + [ .detail[] | ident + " was neither confirmed nor re-raised by any reviewer ("
                        + (if (.reporters | length) > 0 then "unconfirmed by: " + (.reporters | map(safe) | join(", ")) else "no reviewer reported it" end) + ")" ] )
      | join("; ")') || {
      print -u2 -- "resolve-story-loop: could not read the carry accounting at round $r"; exit 1 }
    [[ -z "$detail" ]] || \
      refuse_stale_findings "carry unaccounted: round $r $detail — a carried entry retires only on a confirmation or an evidence-bearing re-raise: a re-raise must be in the findings file at its original severity under the carried entry's own file, dimension and title (the accounting alone is not evidence), and an entry nobody confirmed or re-raised needs the panel re-dispatched for it. Fix the accounting; for a re-raise, re-dispatch the panel for that entry so the finding reaches the findings file of this round under the carried file, dimension and title — never edit the findings file by hand — then re-invoke; verify-$(( r + 1 )).json was NOT written and verify-$r.json remains the carry."
    stamp=$(print -r -- "$acct" | jq -c '{total, confirmed, re_raised, unconfirmed}
      + (if (.demoted | length) > 0 then {demoted} else {} end)') || {
      print -u2 -- "resolve-story-loop: could not build the carry_accounting stamp at round $r"; exit 1 }
  fi
  # -c, because the changelist is appended VERBATIM to changelists.jsonl as one
  # line per round — a pretty-printed stamp would corrupt the resume state
  jq -c --argjson ca "$stamp" '. + {carry_accounting: $ca}' -- "$changelist" > "$changelist.carry-tmp" \
    && mv -- "$changelist.carry-tmp" "$changelist" || {
    rm -f -- "$changelist.carry-tmp"
    print -u2 -- "resolve-story-loop: could not stamp carry_accounting into the round $r changelist"; exit 1 }
}

# refuse this round's findings as never-produced (#974) and exit 2. Typed, so
# --status-file can never keep the PREVIOUS invocation's AWAITING_FIX and read
# as this one's verdict (the #912 lesson) — but NOT terminal: emit_and_exit
# skips telemetry and the progress `**Final:**` line for this status, because
# the caller fixes the invocation and resumes the same work-dir. `rounds` is
# the completed-round count, so it agrees with history as everywhere else.
refuse_stale_findings() {
  local detail="$1"
  # -r: since #1583 a detail can carry reviewer-authored text (a carried title,
  # a reviewer name); without -r, print would escape-process a `\n` or `\c` in
  # it and forge or truncate the very line the caller recovers by
  print -ru2 -- "resolve-story-loop: $detail"
  # a refusal is still worth a progress line — the user tailing progress.md
  # must see WHY a round they expected did not happen (same non-fatal rules)
  if [[ -n "$work_dir" && -d "$work_dir" ]]; then
    { print -r -- "**Refused (round ${round}):** stale findings — $detail" \
      >> "$work_dir/progress.md" ; } 2>/dev/null || true
  fi
  emit_and_exit "STALE_FINDINGS" "$(( round - 1 ))" 2 "$repo_type" "$review_skill" \
    "$prev_changelist" "$history_file" "$changelists_file"
}

# The EMPTY-STORY-DIFF refusal (#1485), worded ONCE. Two sites raise it — the
# full-round missing-file arm (a panel that honoured its own "empty scope on a
# full round: report it and write no findings file" contract) and the
# post-consolidation arm (a caller that wrote `[]` anyway) — and they must advise
# the same remedy: a second wording there would be one cause with two
# contradictory refusals, "write []" followed by "re-running cannot clear this".
refuse_empty_story_diff() {
  refuse_stale_findings "round $round is a FULL round over an EMPTY story diff — nothing outside the loop's own state (its --work-dir and its status, findings, telemetry and carry-accounting files) differs from $base, so the panel was handed nothing to review: a [] (or no findings file) here means it saw nothing, not that it found nothing, and zero blockers on a full round is the CONVERGED condition. Nothing was implemented, so there is nothing to review or ship: go back to §2 (Implement) and re-invoke once the story diff is non-empty — or, if the story genuinely needs no code change, say so and stop; never invent a change just to make the diff non-empty. Re-running the panel cannot clear this — it would be handed the same empty scope."
}

# content digest of a findings file, for the stale-findings guard (#974).
# Prints the hex digest, or NOTHING when no digest tool is available — the
# guard is a caller-mistake detector, so a toolless environment loses the
# detection rather than the run.
#
# The tool is chosen by existence, so on any host that ships `shasum` (both CI
# lanes do) the `sha256sum` arm is otherwise unreachable and untestable.
# RESOLVE_LOOP_DIGEST_TOOL pins the implementation to exercise each arm — the
# DETECT_STACK_BIN convention; unset in production.
findings_digest() {
  local tool="${RESOLVE_LOOP_DIGEST_TOOL:-}"
  if [[ -n "$tool" ]]; then
    # an explicit pin that names an unknown tool, or one absent on this host,
    # would otherwise fall through to the silent no-digest arm and read as
    # "toolless" — say why the guard went dark, so a mis-pinned test run is
    # diagnosable rather than a mysterious non-refusal
    if [[ "$tool" != shasum && "$tool" != sha256sum ]] || (( ! $+commands[$tool] )); then
      print -u2 -- "resolve-story-loop: RESOLVE_LOOP_DIGEST_TOOL=$tool not usable — byte-identical guard disabled"
      return 0
    fi
  else
    (( $+commands[shasum] )) && tool=shasum || { (( $+commands[sha256sum] )) && tool=sha256sum }
  fi
  case "$tool" in
    shasum)    shasum -a 256 -- "$1" 2>/dev/null | awk '{print $1}' ;;
    sha256sum) sha256sum -- "$1" 2>/dev/null | awk '{print $1}' ;;
    *)         return 0 ;;
  esac
}

# --no-review is the fast path — it short-circuits before any other requirement.
# --max-rounds reaches `--argjson max` in emit_and_exit on EVERY exit — the
# --no-review fast path below included — so it must be validated BEFORE that
# path, not after it. A non-positive/non-numeric ceiling would otherwise make
# jq fail, blanking the status JSON while still exiting 0.
[[ "$max_rounds" == <-> ]] && [[ ${#max_rounds} -le 18 ]] && (( 10#$max_rounds >= 1 )) || {
  print -u2 -- "resolve-story-loop: --max-rounds must be a positive integer of at most 18 digits (got: $max_rounds)"; exit 2 }
# `<->` accepts leading zeros but JSON forbids them, so a `03` would reach
# --argjson and fail there — emptying `out`, printing a BLANK line as the
# status JSON, and losing the telemetry record while the exit code still
# claimed a verdict. Normalize, exactly as the shared emitter does.
max_rounds=$(( 10#$max_rounds ))

# The ceiling the WHILE loop and the BUDGET_EXHAUSTED test actually use, and
# where it came from (#1434 closing sweep, #1576 grant sidecar). Both are
# declared HERE, above the --no-review fast path, for the same reason
# --max-rounds is validated here: that path reaches emit_and_exit without ever
# entering the --resume block below, and `effective_max_rounds` /
# `max_rounds_source` are contracted as ALWAYS-PRESENT — a consumer must never
# have to tell a value from "a status file that predates the key". Declared any
# lower, a SKIPPED record would carry neither.
# `--max-rounds` itself is never mutated (see emit_and_exit): the raised ceiling
# is reported alongside it, never in place of it.
local effective_max=$max_rounds
local max_rounds_source="flag"

if (( no_review )); then
  emit_and_exit "SKIPPED" 0 0 "" "" "" "" ""
fi

[[ -n "$repo" ]] || { print -u2 -- "resolve-story-loop: --repo is required"; exit 2 }
[[ -d "$repo" ]] || { print -u2 -- "resolve-story-loop: --repo not a directory: $repo"; exit 1 }
# Step mode (#971): --findings-file replaces BOTH model-driven hooks — the
# driving session runs the panel and the fix pass in-session, one round per
# invocation. Mixing the two wirings is a contradiction, not a fallback.
local step_mode=0
[[ -n "$findings_file" ]] && step_mode=1
if (( step_mode )) && [[ -n "$review_cmd" || -n "$fix_cmd" ]]; then
  print -u2 -- "resolve-story-loop: --findings-file is mutually exclusive with --review-cmd/--fix-cmd"; exit 2
fi
# `--findings-tree` attests ONE round's panel, and hook mode runs many rounds in
# a single invocation — so the value would be compared against round 2's, 3's, …
# working tree, each of which the previous round's fix pass has legitimately
# moved. That is a guaranteed false refusal, and it would also displace the
# per-round stamp, which is hook mode's own (and sufficient) arm.
if (( ! step_mode )) && [[ -n "$findings_tree" ]]; then
  print -u2 -- "resolve-story-loop: --findings-tree is a step-mode flag (it attests ONE round's panel) — hook mode runs every round in one invocation and uses the per-round dispatch stamp instead"; exit 2
fi
# A selected gate (#2926) proves only the files it ran, so a full round it
# precedes converges only once the loop has run the whole suite — --test-cmd.
# Without one that round could only converge on the selected proof, so a
# selected attestation — the prefix, or on a --resume a bare copy of the
# remembered selected id — or a selected --gate-summary, is refused up front.
if (( step_mode )) && [[ -z "$test_cmd" ]] \
   && { [[ "$gate_attest" == selected:* ]] \
        || { (( resume )) && [[ -n "$gate_attest" && -n "$work_dir" && -s "$work_dir/.selected-attest" \
                && "$gate_attest" == "${$(<"$work_dir/.selected-attest")//[[:space:]]/}" ]]; } \
        || { [[ -n "$gate_summary" && -f "$gate_summary" && -r "$gate_summary" ]] \
             && jq -e '.scope == "selected"' -- "$gate_summary" >/dev/null 2>&1; }; }; then
  print -u2 -- "resolve-story-loop: a selected gate (--gate-attest selected:… or a \"scope\":\"selected\" --gate-summary) needs --test-cmd — the loop must be able to run the whole suite before a full round converges (#2926)"; exit 2
fi
if (( ! step_mode )) && [[ -z "$fix_verdict" ]]; then
  [[ -n "$review_cmd" ]] || {
    print -u2 -- "resolve-story-loop: --review-cmd is required (or use --findings-file / --no-review)"; exit 2 }
  [[ -n "$fix_cmd" ]] || {
    print -u2 -- "resolve-story-loop: --fix-cmd is required (or use --findings-file / --no-review)"; exit 2 }
fi

[[ -n "$work_dir" ]] || work_dir=$(mktemp -d)
mkdir -p -- "$work_dir"
local history_file="$work_dir/history.jsonl"
# Hook mode's own step timings (#2197), whole seconds: the panel of the round in
# progress, and the fix pass that will precede the next round.
local hook_panel_s="" hook_fix_s="" step_t0=""

# --- the loop's own in-repo artifacts, resolved ONCE (#1435) -----------------
# Every path here is CALLER-CHOSEN and may legitimately sit inside the repo. All
# of them are written by the loop itself, and all are written AFTER the pre-fix
# tree identity is minted — `--status-file` from `emit_and_exit`, the work-dir
# every round, `--findings-file` between step-mode invocations. So each one
# shows up in the `--resume` diff as a file the SESSION's fix pass supposedly
# touched, inflating the very set that stamps `class`.
#
# Hook mode dodges this by minting the identity after the round's own writes.
# Step mode cannot: `fix-base-<round>.txt` RECORDS that identity, so it is
# necessarily written after it. Hence an explicit exclusion list rather than an
# ordering rule.
#
# Computed with `:A` on BOTH sides, because the question is about paths and not
# about spellings: `--repo .` with an absolute work-dir, an absolute repo with a
# relative work-dir, a trailing slash, a `./` segment, or the macOS
# `/tmp` -> `/private/tmp` symlink all name the same file and must all match.
# `write_round_scope` already applies exactly this rule to the review scope, so
# this is ONE definition with two consumers rather than two definitions that
# drift.
local wd_rel=""
if [[ "${work_dir:A}" == "${repo:A}"/* ]]; then
  wd_rel="${${work_dir:A}#"${repo:A}"/}/"
fi
# An in-repo --telemetry-dir (#1226) is the fourth caller-chosen sink, and the
# emitter appends to it at every terminal exit exactly as it does to an in-repo
# --telemetry-file. It is neither a DIRECTORY the loop owns (the work-dir) nor a
# FILE the loop can name: the sink is DIR/<repo-slug>.jsonl, and deriving that
# slug here would be a second copy of the emitter's identity derivation, free to
# drift from the first. So the rule is the emitter's own write pattern — a
# `.jsonl` file DIRECTLY inside DIR — which is exact for every file the emitter
# can produce there and leaves a story's nested or non-.jsonl files alone, even
# when DIR is the repo root itself (`tdir_rel` is then empty, not `/`).
# Only when DIR is the EFFECTIVE sink: under --telemetry-file the emitter never
# writes to it, and excluding files there would hide story files for nothing.
local tdir_active=0 tdir_rel=""
if [[ -n "$telemetry_dir" && -z "$telemetry_file" ]]; then
  if [[ "${telemetry_dir:A}" == "${repo:A}" ]]; then
    tdir_active=1
  elif [[ "${telemetry_dir:A}" == "${repo:A}"/* ]]; then
    tdir_active=1
    tdir_rel="${${telemetry_dir:A}#"${repo:A}"/}/"
  fi
fi
# The work-dir is a DIRECTORY (prefix match, trailing slash); the caller-chosen
# file paths below (status, findings, telemetry, carry accounting) are single
# FILES (exact match). Keeping them in separate lists is what stops
# `--status-file "$repo/loop.json"` from also swallowing `loop.json.bak`.
#
# `--telemetry-file` belongs here for a reason the static `.claude/telemetry/`
# exclusion hides: that prefix matches the pre-#1972 in-repo default sink (and an
# in-repo --telemetry-dir) only, never an arbitrary
# explicit in-repo path — and the promotion flow tells the caller to re-pass "the
# same file the loop was given", so an explicit value is the documented shape.
# `emit_and_exit` appends to it AFTER the fix-base stamp, so on a granted
# escalate -> resume it lands in the diff as a file the session's fix pass
# supposedly touched: the fail-OPEN direction this whole list exists to close.
local -a loop_internal_files=()
local _lp=""
for _lp in "$status_file" "$findings_file" "$telemetry_file" "$carry_accounting" "$risk"; do
  [[ -n "$_lp" ]] || continue
  [[ "${_lp:A}" == "${repo:A}"/* ]] || continue
  loop_internal_files+=("${${_lp:A}#"${repo:A}"/}")
done
# --risk (#1921), validated up front: the consolidator
# refuses a malformed assessment with exit 2, but mid-round that surfaces as a
# BARE exit 1 after the round's setup has already run. Checked with the SAME
# library the consolidator uses, so the refusal names the same entry in the same
# words. Only while the threshold is ON — off or ignored, the file is forwarded
# and never read, which is what keeps such a round byte-identical to one without
# it. Canonicalised because the consolidator runs later, possibly from another
# cwd, and the in-repo exclusion above already matched it by `:A`.
if [[ -n "$risk" ]]; then
  source "${self_dir}/risk-threshold-lib.zsh" || {
    print -u2 -- "resolve-story-loop: could not load risk-threshold-lib.zsh"; exit 1 }
  local thr_raw="" thr_state="off" thr_milli=0
  risk_threshold_parse
  if [[ "$thr_state" == "on" ]]; then
    risk_validate_file "resolve-story-loop" "$risk" || exit 2
  fi
  risk="${risk:A}"
fi

local changelists_file="$work_dir/changelists.jsonl"
# On --resume we CONTINUE a prior run: the work-dir IS the state. Read the last
# completed round from history, and re-use its persisted changelist file as the
# prior round so non-convergence detection spans the extension. A fresh run
# (no --resume) truncates both accumulators as before.
local resume_round=0 resume_prev=""
# Per-round iteration state (#1434), all of it per-RUN: truncated on a fresh
# start beside .findings-digest-*, adopted on --resume.
local closing_sweep_file="$work_dir/.closing-sweep"
# the identities this run has already spent its one all-ambiguous continuation
# on (#1498) — per-run like the two above, truncated on a fresh start and
# adopted on --resume, because step mode runs each round as its own invocation
local pft_marker="$work_dir/.possible-false-trip-continued"
# the ceiling a human grant bought (#1576), written by record-grant.zsh at the
# interactive extension's step 5 and adopted below — per-run like the markers
# above, so a re-used work-dir cannot fund a run that never earned the rounds
local max_rounds_file="$work_dir/.max-rounds"
# `effective_max` / `max_rounds_source` are declared far above, beside the
# --max-rounds validation, so the --no-review fast path emits them too.
if (( resume )); then
  [[ -s "$history_file" ]] || {
    print -u2 -- "resolve-story-loop: --resume needs an existing non-empty history in --work-dir"; exit 2 }
  # the accumulators ARE the resume state — a partial line left by a killed run
  # would otherwise surface only at the final emit, as an empty status JSON
  jq -e -sc '.' "$history_file" >/dev/null 2>&1 || {
    print -u2 -- "resolve-story-loop: --resume found corrupt history in $history_file"; exit 1 }
  if [[ -s "$changelists_file" ]]; then
    jq -e -sc '.' "$changelists_file" >/dev/null 2>&1 || {
      print -u2 -- "resolve-story-loop: --resume found corrupt changelists in $changelists_file"; exit 1 }
  fi
  # kill-window skew (#913): each round appends its changelist BEFORE its
  # history line, so a run killed between the two appends leaves changelists
  # EXACTLY ONE valid line ahead of history — both accumulators individually
  # valid JSONL, so the checks above pass. The orphaned round re-runs on resume;
  # keeping its stale line would duplicate the round in .round_changelists,
  # skewing the dossier (#563) and the SKILL soft-cap read. Truncate that one
  # orphan. Any OTHER skew (surplus >1, or history ahead) cannot come from the
  # single kill window — it is foreign corruption, and silently repairing it
  # could drop a completed round's record, so it errors like the corrupt-JSONL
  # cases above.
  local hist_n=0 clist_n=0
  hist_n=$(jq -sc 'length' "$history_file")
  clist_n=0
  [[ -s "$changelists_file" ]] && clist_n=$(jq -sc 'length' "$changelists_file")
  if (( clist_n == hist_n + 1 )); then
    print -u2 -- "resolve-story-loop: --resume dropping 1 orphaned changelist line — prior run killed mid-append"
    local clist_trunc="$work_dir/.changelists-trunc"
    head -n "$hist_n" -- "$changelists_file" > "$clist_trunc" && mv -- "$clist_trunc" "$changelists_file" || {
      print -u2 -- "resolve-story-loop: --resume could not truncate $changelists_file"; exit 1 }
  elif (( clist_n != hist_n )); then
    print -u2 -- "resolve-story-loop: --resume accumulator skew beyond the kill window (history $hist_n vs changelists $clist_n) in $work_dir — corrupt work-dir"; exit 1
  fi
  resume_round=$(tail -n 1 -- "$history_file" | jq -r '.round')
  [[ "$resume_round" == <-> ]] || {
    print -u2 -- "resolve-story-loop: --resume could not read a round number from $history_file"; exit 1 }
  resume_prev="$work_dir/changelist-$resume_round.json"
  [[ -s "$resume_prev" ]] || {
    print -u2 -- "resolve-story-loop: --resume cannot find prior changelist $resume_prev"; exit 1 }
  # VALIDATE the human grant's ceiling (#1576) before the closing-sweep block,
  # but do NOT publish it yet — the two adoptions are applied together further
  # down. The split exists because the sweep's clamp needs to know the ceiling
  # this run is really working under: with the grant adopted only afterwards,
  # the clamp would measure a legitimate sweep promoted DURING granted rounds
  # against the un-raised flag and refuse it as stale. That refusal is not
  # cosmetic — a refused marker means the promoted round runs as a delta round,
  # and §9 forbids a delta round from declaring CONVERGED, so the run could
  # only ever end BUDGET_EXHAUSTED however clean it was; at the ceiling it also
  # bricks the resume guard below into a permanent exit 2.
  #
  # Four arms, none of them fatal. A grant sidecar outranks the command line,
  # so it is the file where a WELL-FORMED but wrong number does the damage —
  # the same lesson `.closing-sweep` already learned. The two loud arms end
  # DIFFERENTLY: (b) cannot read a number, so it falls back to the flag; (c)
  # reads one that is merely too large, so it CLAMPS and adopts the cap (see
  # its own note). Either way nothing dies — losing a grant costs one re-grant
  # while dying costs the whole resumable run.
  local sidecar_ceiling=0
  if [[ -s "$max_rounds_file" ]]; then
    # `local mr_val=""`, never a bare `local mr_val`: at TOP LEVEL there is no
    # new scope, so a bare typeset whose name already exists in the environment
    # PRINTS `mr_val=value` — on stdout, ahead of the status JSON. Same hazard
    # the closing-sweep adoption documents just below.
    local mr_val=""
    mr_val=$(<"$max_rounds_file")
    # (a) strip only LEADING and TRAILING whitespace. Collapsing internal
    # whitespace too would repair a multi-token file into a number nobody
    # wrote — `8\n3` reading as `83` — where the point of the shape check is to
    # send anything that is not one integer into the loud arm below.
    # (the `${x#"${x%%[![:space:]]*}"}` idiom rather than `[[:space:]]##`,
    # which needs EXTENDED_GLOB — not set in this file, so the `##` would be
    # taken literally and strip nothing)
    mr_val="${mr_val#"${mr_val%%[![:space:]]*}"}"
    mr_val="${mr_val%"${mr_val##*[![:space:]]}"}"
    if [[ "$mr_val" == <-> ]] && (( ${#mr_val} <= 18 )); then
      local mr_num=$(( 10#$mr_val ))
      # (c) The semantic clamp — it CLAMPS, it does not discard. Beyond
      # MAX_ROUNDS_SIDECAR_SLACK above the flag the file is stale, foreign or
      # corrupt (a `99` must not buy 94 rounds of agent time), but *dropping*
      # it would collapse the ceiling all the way back to `--max-rounds` — and
      # on a run already past that round the resume guard below would then
      # refuse EVERY subsequent `--resume` with exit 2, stranding a granted,
      # in-progress run whose only escape is hand-editing `.max-rounds`, which
      # the docs forbid (raising `--max-rounds` stays sanctioned — the higher of
      # the two wins — and is exactly what the diagnostic points at). The sweep grant is repeatable, so a long legitimate
      # run can reach the cap honestly. Bounding the value keeps the budget
      # honest AND the run resumable; the diagnostic is what makes the
      # difference visible.
      local mr_cap=$(( max_rounds + MAX_ROUNDS_SIDECAR_SLACK ))
      if (( mr_num > mr_cap )); then
        print -u2 -- "resolve-story-loop: clamping a max-rounds sidecar beyond the soft cap (got $mr_num, --max-rounds $max_rounds, cap $mr_cap) in $max_rounds_file — using $mr_cap; raise --max-rounds if the run genuinely earned more"
        mr_num=$mr_cap
      fi
      # (d) At or below the passed flag the flag simply wins, silently — nothing
      # is wrong with the file. This is what makes "a passed value ABOVE the
      # file wins" a special case of one rule rather than a second rule to keep
      # in sync: a human raising --max-rounds further needs no sidecar edit.
      if (( mr_num > max_rounds )); then
        sidecar_ceiling=$mr_num
      fi
    else
      # (b) not a bounded integer — say so and keep the flag
      print -u2 -- "resolve-story-loop: ignoring an unreadable max-rounds sidecar in $max_rounds_file (got: ${mr_val:-<empty>}) — using --max-rounds $max_rounds"
    fi
  fi
  # APPLY the grant here, before the sweep is judged, so there is exactly ONE
  # ceiling in force for the block below to clamp against AND to measure its
  # own grant against. Keeping them as two variables is what let the sweep be
  # clamped against the raised ceiling while still being *stamped* a grant
  # against the un-raised one. `max_rounds` itself is still never mutated.
  if (( sidecar_ceiling > effective_max )); then
    effective_max=$sidecar_ceiling
    # The source is stamped where the value is actually ADOPTED, never merely
    # where a sidecar was found: a sidecar that lost to an already-higher
    # ceiling did not produce `effective_max_rounds`, and claiming it did would
    # make the two keys disagree about the same run.
    max_rounds_source="work-dir"
  fi

  # Adopt a granted closing sweep BEFORE the ceiling guard (#1434). Without
  # this, the one case the grant exists for — a zero-blocker delta round at the
  # ceiling — would be refused by the very next --resume, so the safety net
  # would be unreachable in step mode, which is the canonical wiring.
  if [[ -s "$closing_sweep_file" ]]; then
    # `local cs_round=""`, never a bare `local cs_round`: at TOP LEVEL there is
    # no new scope, so a bare typeset whose name already exists in the
    # environment PRINTS `cs_round=value` — on stdout, ahead of the status JSON.
    local cs_round=""
    cs_round=$(<"$closing_sweep_file")
    cs_round="${cs_round//[[:space:]]/}"
    # a garbage sidecar must not become a ceiling: fall back to --max-rounds and
    # say so, rather than silently granting or silently refusing
    if [[ "$cs_round" == <-> ]] && (( ${#cs_round} <= 18 )); then
      closing_sweep_round=$(( 10#$cs_round ))
      # The format check above is not enough: a WELL-FORMED but wrong number is
      # the road that actually defeats the budget. The grant is contracted as
      # ONE round beyond --max-rounds, so anything past that is refused rather
      # than adopted — a foreign or corrupted marker holding `99` would
      # otherwise raise the ceiling by 94 rounds with no diagnostic, and a
      # resume passing a SMALLER --max-rounds than the run that wrote the
      # marker would adopt a sweep two or more rounds out while also stamping
      # closing_sweep_granted on a sweep that was never a grant. The promotion
      # path cannot produce this (it always writes round + 1); only adoption
      # can, so only adoption needs the clamp.
      # `effective_max`, not `max_rounds`: the sweep is granted ONE round beyond
      # the ceiling this run is really working under, and since #1576 a human
      # grant can raise that. Measuring against the bare flag would refuse a
      # LEGITIMATE sweep promoted during granted rounds — and a refused marker
      # makes the promoted round a delta round, which §9 forbids from declaring
      # CONVERGED, so the run could only ever end BUDGET_EXHAUSTED however clean
      # it was. The stale-marker protection is untouched: a foreign `99` is
      # still far beyond `effective_max + 1`.
      if (( closing_sweep_round > effective_max + 1 )); then
        print -u2 -- "resolve-story-loop: ignoring a closing-sweep marker beyond the one-round grant (got $closing_sweep_round, ceiling in force $effective_max, so the highest grantable sweep is $(( effective_max + 1 ))) in $closing_sweep_file"
        closing_sweep_round=0
      elif (( closing_sweep_round > effective_max )); then
        effective_max=$closing_sweep_round
        closing_sweep_granted=1
      fi
    else
      print -u2 -- "resolve-story-loop: ignoring an unreadable closing-sweep marker in $closing_sweep_file (got: ${cs_round:-<empty>})"
      closing_sweep_round=0
    fi
  fi
  # Adopt this run's spent all-ambiguous continuations (#1498). Step mode runs
  # each round as its own invocation, so without this the escalating round after
  # an auto-continue would report 0 and the escalation summary would claim no
  # continuation was ever spent. Derived from the marker rather than a separate
  # counter, so the two can never disagree; an absent or unreadable marker
  # simply reads 0, the same fail-quiet direction the closing-sweep adoption
  # takes for a garbage sidecar.
  pft_continues=$(_pft_count)
  # a ceiling at or below the resumed round would run zero rounds and fall out
  # of the loop with an empty status — refuse it as a usage error instead
  (( resume_round + 1 <= effective_max )) || {
    print -u2 -- "resolve-story-loop: --resume would start at round $(( resume_round + 1 )) but the ceiling in force is $effective_max (--max-rounds $max_rounds, source $max_rounds_source) — raise --max-rounds above $effective_max"; exit 2 }
  # The round about to run is an EXTENSION round (#2577) when a grant bought it
  # (_is_extension_round, decided from the grant ledger), and the consolidator
  # then reads --risk against the extension bar even with
  # corner_case_risk_threshold off — so the up-front check above, which skipped
  # a base-off file, runs here for that case, with the same library and words.
  if [[ -n "$risk" && "${thr_state-off}" != "on" ]] && _is_extension_round $(( resume_round + 1 )); then
    local ext_raw="" ext_state="off" ext_milli=0
    risk_extension_parse
    if [[ "$ext_state" != "off" ]]; then
      risk_validate_file "resolve-story-loop" "$risk" || exit 2
    fi
  fi
else
  : > "$history_file" || {
    print -u2 -- "resolve-story-loop: could not truncate $history_file for a fresh run"; exit 1 }
  : > "$changelists_file" || {
    print -u2 -- "resolve-story-loop: could not truncate $changelists_file for a fresh run"; exit 1 }
  # the consumed-findings digests are per-run state too (#974): a re-used
  # work-dir must not let a previous run's round-N digest veto this run's
  # round N+1
  rm -f -- "$work_dir"/.findings-digest-*(N) "$work_dir"/.findings-empty-*(N)
  # the iteration state (#1434) is per-run for exactly the same reason: a
  # re-used work-dir must not let a previous run's tree identity scope THIS
  # run's round 2 (a delta against a foreign tree is arbitrary), nor its
  # closing-sweep marker grant a round this run never earned. `(N)` so an empty glob is not an error.
  # DIAGNOSED, not silent — the same argument the telemetry-sidecar clear above
  # makes: a silent failure leaves the previous run's state in place, which is
  # the exact condition this clear exists to prevent, with nothing to notice it.
  # A foreign `verify-2.json` in particular is read as present by the round-2
  # fallback (`! -s`), so a PREVIOUS run's blockers would be forwarded to this
  # run's panel as its fix-verification carry.
  local rm_state_err=""
  # fix-touched / fix-base (#1435) are per-run for the same reason: a previous
  # run's set would attribute THIS run's blockers to a fix pass that never
  # happened here, which would stamp this run's blockers `incomplete_propagation`
  # against a fix pass that is not ours.
  # ...and the possible-false-trip marker (#1498) for the same reason: a
  # previous run's identities would silently deny THIS run the continuation it
  # has not spent, and its rounds would inflate this run's reported count.
  # ...and the max-rounds grant sidecar (#1576), which is the largest blast
  # radius of the set: a previous story's granted ceiling would silently FUND
  # rounds this run never earned, and nothing downstream would notice.
  # ...and the per-round gate records (#1973), so a previous run's timings are
  # never reported as this run's rounds.
  rm_state_err=$(rm -f -- "$work_dir"/tree-*.txt(N) "$work_dir"/dispatch-tree-*.txt(N) "$work_dir"/verify-*.json(N) "$closing_sweep_file" \
    "$pft_marker" "$max_rounds_file" "$work_dir"/.max-rounds.tmp.*(N) "$work_dir"/fix-touched-*.txt(N) "$work_dir"/fix-base-*.txt(N) \
    "$work_dir"/gate-[0-9]*.json(N) "$work_dir/.selected-attest" "$work_dir/grants.jsonl" \
    "$work_dir"/scope-mode-*.txt(N) "$work_dir/settled-parks.json" \
    "$work_dir"/guidance-rung-*.json(N) "$work_dir"/guidance-rung-*.md(N) "$work_dir"/closing-sweep-lines-*.json(N) 2>&1) || \
    print -ru2 -- "resolve-story-loop: could not clear the previous run's iteration state in $work_dir (${rm_state_err}) — a foreign fix-verification carry, closing-sweep marker, possible-false-trip marker, max-rounds sidecar (.max-rounds, .max-rounds.tmp.*), grant ledger, fix-touched set or gate record may be adopted (#1434, #1435, #1498, #1576, #1973, #2576)"
  # (the telemetry run-id sidecar is cleared far earlier — see the #995 note
  # above the --no-review fast path, which must run before every exit that can
  # precede this setup)
  # the loop's logical start — a step-mode run spans several invocations, and
  # the terminal telemetry must report whole-loop wall clock, not the last
  # round's (#971)
  print -r -- "$t0" > "$work_dir/.t0"
fi

# --- the same-round end (#3560) ---------------------------------------------
# A fix pass that changed nothing and parked every blocker under a park a human
# settled leaves a round whose panel, re-run on the unchanged tree, could raise
# nothing it has not already seen. So --fix-verdict ends that round here, before
# anything below writes: every refusal is exit 2 with no status JSON and no
# work-dir change, and the caller takes the next round boundary instead.
_fix_verdict_refuse() {
  print -u2 -- "resolve-story-loop: --fix-verdict refused: $1 — take the next round boundary instead (#3560)"
  exit 2
}
# $3 (#3563): `keep-escalation` keeps every escalation reason but
# non_converging_blocker on the round, for the closing-sweep arm below, which a
# conflict round can reach; --fix-verdict refuses such a round first, so it
# clears them all.
_settled_changelist() {  # $1 = changelist, $2 = verdict JSON [, $3] -> the round with its parks moved
  jq -c --argjson v "$2" --arg keep "${3:-}" '
    def nf: (. // "") | tostring | sub("^\\./"; "");
    def nt: (. // "") | tostring | ascii_downcase | gsub("\\s+"; " ") | sub("^ +"; "") | sub(" +$"; "");
    ([ $v.parked[] | select(.settled_by != null)
       | {k: [(.file | nf), .dimension, (.title | nt)], issue, settled_by} ]) as $sp
    | ([ .blocking[] | . as $b
         | ([ $sp[] | select(.k == [($b.file | nf), (($b.dimension // "") | tostring), ($b.title | nt)]) ] | first) as $m
         | $b + {non_converging: false, issue: $m.issue, settled_by: $m.settled_by} ]) as $parked
    | .blocking = [] | .parked = ((.parked // []) + $parked) | .non_converging = false
    | .false_trips = []
    | .escalation_reasons = (if $keep == "keep-escalation"
        then ((.escalation_reasons // []) - ["non_converging_blocker"]) else [] end)
    | .summary.blocking = 0 | .summary.high = 0 | .summary.false_trips = 0
    | .summary.parked = (.parked | length)' -- "$1"
}
# Why round R is not "every blocker a park a human settled", or "" when it is.
# $1 = changelist, $2 = verdict JSON; $3 `any-escalation` (#3563) skips the
# escalation test, which only --fix-verdict applies. A changelist jq cannot
# read is a nonzero exit, for the caller to name.
_settled_why() {
  jq -r --argjson v "$2" --arg any "${3:-}" '
    def nf: (. // "") | tostring | sub("^\\./"; "");
    def nt: (. // "") | tostring | ascii_downcase | gsub("\\s+"; " ") | sub("^ +"; "") | sub(" +$"; "");
    ([ $v.parked[] | select(.settled_by != null) | [(.file | nf), .dimension, (.title | nt)] ]) as $sp
    | (if $any == "any-escalation" then [] else ((.escalation_reasons // []) - ["non_converging_blocker"]) end) as $esc
    # a settled park never counts toward non-convergence, so that reason alone refuses nothing
    | if ($esc | length) > 0 then "round \(.round) escalated (\($esc | join(", ")))"
      elif ((.blocking // []) | length) == 0 then "round \(.round) has no blocker to end"
      elif any(.blocking[]; .priority == "Critical") then "a blocker of round \(.round) is Critical, which no park settles"
      elif any(.blocking[]; [(.file | nf), ((.dimension // "") | tostring), (.title | nt)] as $k | ($sp | index([$k])) == null)
        then "a blocker of round \(.round) is not a park a human settled"
      else "" end' -- "$1" 2>/dev/null
}
# Round R's own records say what its settled changelist says: its changelists
# line becomes that changelist and its history line counts no blocker, so no
# reader of round_changelists or history takes a settled park for a blocker.
# $1 = round, $2 = the settled changelist file. Exit 1 on a write failure.
_record_settled_round() {
  local rs_tmp=""
  if rs_tmp=$(mktemp "$work_dir/.changelists.XXXXXX") \
     && jq -c --argjson r "$1" --slurpfile s "$2" \
          'if .round == $r then $s[0] else . end' -- "$changelists_file" > "$rs_tmp" \
     && mv -f -- "$rs_tmp" "$changelists_file" \
     && rs_tmp=$(mktemp "$work_dir/.history.XXXXXX") \
     && jq -c --argjson r "$1" \
          'if .round == $r then .blocking = 0 | .non_converging = false else . end' -- "$history_file" > "$rs_tmp" \
     && mv -f -- "$rs_tmp" "$history_file"; then
    return 0
  fi
  [[ -n "$rs_tmp" ]] && rm -f -- "$rs_tmp"
  print -u2 -- "resolve-story-loop: could not record round ${1}'s settled parks in $changelists_file and $history_file"
  return 1
}
# The settled-parks state (#3563), read at the round R+1 boundary whose delta
# and carry are both empty, in step mode: round R's fix verdict
# (verdict-<R>-fix.json, read through round-handoff.zsh read-verdict) is kind
# fix, round R, outcome ok, and every blocker of changelist-<R>.json is a park
# below Critical a human settled. When it holds, round R is recorded as the
# --fix-verdict delta branch records it, an escalation reason other than
# non_converging_blocker kept, round R+1 is queued as the closing full sweep and
# the invocation exits 20 AWAITING_FIX, consuming nothing of round R+1. When it
# does not hold it returns 1 having written nothing, and the caller refuses.
_settled_parks_sweep() {
  local sp_r=$(( round - 1 ))
  local sp_clist="$work_dir/changelist-$sp_r.json" sp_vfile="$work_dir/verdict-$sp_r-fix.json"
  [[ -s "$fix_verification" ]] && [[ "$(jq -c '.' -- "$fix_verification" 2>/dev/null)" == '[]' ]] || return 1
  [[ -f "$sp_vfile" && -r "$sp_vfile" && -s "$sp_clist" ]] || return 1
  local sp_json="" sp_why=""
  sp_json=$(zsh "${self_dir}/round-handoff.zsh" read-verdict --file "$sp_vfile" 2>/dev/null) || return 1
  jq -e --argjson r "$sp_r" '.kind == "fix" and .round == $r and .outcome == "ok"' <<< "$sp_json" >/dev/null 2>&1 || return 1
  sp_why=$(_settled_why "$sp_clist" "$sp_json" any-escalation) || return 1
  [[ -z "$sp_why" ]] || return 1
  # The --findings-file handed in is the [] of a panel that listed no reviewer,
  # at the path the queued sweep's --resume is handed too. It is emptied before
  # anything is written, so a --resume that re-passes it is refused as a missing
  # aggregate and never consumed as the closing full sweep.
  : > "$findings_file" || {
    print -u2 -- "resolve-story-loop: could not empty the round $round findings file $findings_file"; exit 1 }
  local sp_final="$work_dir/changelist-$sp_r-settled.json"
  _settled_changelist "$sp_clist" "$sp_json" keep-escalation > "$sp_final" || {
    print -u2 -- "resolve-story-loop: could not write the settled changelist $sp_final"; exit 1 }
  _record_settled_round "$sp_r" "$sp_final" || exit 1
  _promote_closing_sweep "$sp_r" || exit 1
  local sp_n=0
  sp_n=$(jq '.parked | length' -- "$sp_final")
  { print -r -- "**Round $round, queued as the closing full sweep (#3563):** every blocker of round $sp_r is a park a human settled ($sp_n), its fix pass left the tree as it was and nothing is carried — round $closing_sweep_round is the closing full sweep; apply no fix, run its panel again with --final, then --resume" \
      >> "$work_dir/progress.md" ; } 2>/dev/null || true
  emit_and_exit "AWAITING_FIX" "$sp_r" 20 "$repo_type" "$review_skill" "$sp_final" "$history_file" "$changelists_file"
}
if [[ -n "$fix_verdict" ]]; then
  [[ -f "$fix_verdict" && -r "$fix_verdict" ]] || _fix_verdict_refuse "$fix_verdict is not a readable file"
  [[ "${fix_verdict:A:h}" == "${work_dir:A}" ]] || _fix_verdict_refuse "$fix_verdict is not in --work-dir $work_dir"
  local fv_json="" fv_err=""
  fv_json=$(zsh "${self_dir}/round-handoff.zsh" read-verdict --file "$fix_verdict" 2>&1) || {
    fv_err="$fv_json"; _fix_verdict_refuse "${fv_err//$'\n'/ }" }
  local fv_round=""
  fv_round=$(jq -r 'if .kind == "fix" then .round else "" end' <<< "$fv_json")
  [[ "$fv_round" == "$resume_round" ]] || \
    _fix_verdict_refuse "it is not round ${resume_round}'s fix verdict (kind fix, round ${fv_round:-?})"
  jq -e '.outcome == "ok"' <<< "$fv_json" >/dev/null || _fix_verdict_refuse "the fix pass did not end ok"
  jq -e '.files_changed == 0' <<< "$fv_json" >/dev/null || _fix_verdict_refuse "the fix pass changed files"
  local fv_scope=""
  [[ -s "$work_dir/scope-mode-$resume_round.txt" ]] && fv_scope="${$(<"$work_dir/scope-mode-$resume_round.txt")//[[:space:]]/}"
  [[ "$fv_scope" == full || "$fv_scope" == delta ]] || \
    _fix_verdict_refuse "round ${resume_round}'s scope is not recorded in $work_dir/scope-mode-$resume_round.txt"
  local fv_clist="$work_dir/changelist-$resume_round.json" fv_why=""
  fv_why=$(_settled_why "$fv_clist" "$fv_json") || _fix_verdict_refuse "round ${resume_round}'s changelist $fv_clist is unreadable"
  [[ -z "$fv_why" ]] || _fix_verdict_refuse "$fv_why"
  # The whole-suite check (#2926) a zero-blocker full round passes: a round only
  # a selected gate proved runs --test-cmd before it can converge. Without one it
  # could converge only on the selected proof, so that is refused too — before
  # anything is written.
  local fv_selected=0
  if [[ "$fv_scope" == full ]]; then
    { [[ -s "$work_dir/gate-$resume_round.json" ]] \
        && jq -e '.scope == "selected"' -- "$work_dir/gate-$resume_round.json" >/dev/null 2>&1; } && fv_selected=1
    [[ -s "$work_dir/.selected-attest" ]] && fv_selected=1
    (( fv_selected )) && [[ -z "$test_cmd" ]] && \
      _fix_verdict_refuse "only a selected gate proved round ${resume_round}, and there is no --test-cmd to run the whole suite (#2926)"
  fi
  # "Changed nothing" is read off the tree, never off the verdict's own count:
  # the tree must still be the one stamped at round R's AWAITING_FIX, which is
  # the one its panel read. Loop-internal paths are dropped as
  # _capture_fix_touched drops them, and the diff lands outside the work-dir.
  local fv_base="" fv_cur="" fv_moved=""
  [[ -s "$work_dir/fix-base-$resume_round.txt" ]] && fv_base="${$(<"$work_dir/fix-base-$resume_round.txt")//[[:space:]]/}"
  [[ -n "$fv_base" ]] || \
    _fix_verdict_refuse "round ${resume_round}'s pre-fix tree identity is not recorded in $work_dir/fix-base-$resume_round.txt"
  fv_cur=$(_tree_id "$repo" 2>/dev/null) || fv_cur=""
  [[ -n "$fv_cur" ]] || _fix_verdict_refuse "the working tree's identity could not be computed"
  if [[ "$fv_cur" != "$fv_base" ]]; then
    fv_moved=$(mktemp "${TMPDIR:-/tmp}/fix-verdict-moved.XXXXXX") || \
      _fix_verdict_refuse "the tree could not be compared with the one round ${resume_round}'s panel read"
    "${GIT_TREE_ID_BIN:-git}" -C "$repo" -c core.quotePath=false \
      diff-tree -r --name-only "$fv_base" "$fv_cur" \
      | sed -E 's#^\./##' | sort -u \
      | sed -e '/^$/d' -e '\#^\.review/#d' -e '\#^\.claude/telemetry/#d' > "$fv_moved" || {
      rm -f -- "$fv_moved"
      _fix_verdict_refuse "the tree could not be compared with the one round ${resume_round}'s panel read" }
    _drop_loop_internal_paths "$fv_moved"
    if [[ -s "$fv_moved" ]]; then
      local fv_moved_list="${(j:, :)${(@f)$(<"$fv_moved")}}"
      rm -f -- "$fv_moved"
      _fix_verdict_refuse "the tree moved since round ${resume_round}'s panel read it ($fv_moved_list)"
    fi
    rm -f -- "$fv_moved"
  fi
  # accepted: from here on the round ends
  local fv_plan="" fv_rc=0
  fv_plan=$("$DISPATCH" plan --repo "$repo" --base "$base" --round 1); fv_rc=$?
  local repo_type="" review_skill=""
  if (( fv_rc == 0 )); then
    repo_type=$(print -r -- "$fv_plan" | jq -r '.repo_type // empty')
    review_skill=$(print -r -- "$fv_plan" | jq -r '.review_skill // empty')
    topic_review_skills=$(print -r -- "$fv_plan" | jq -c '.topic_review_skills // []') || topic_review_skills='[]'
  fi
  local fv_final="$work_dir/changelist-$resume_round-settled.json"
  _settled_changelist "$fv_clist" "$fv_json" > "$fv_final" || {
    print -u2 -- "resolve-story-loop: could not write the settled changelist $fv_final"; exit 1 }
  # round R's own records say what the status says
  _record_settled_round "$resume_round" "$fv_final" || exit 1
  local fv_n=0
  fv_n=$(jq '.parked | length' -- "$fv_final")
  local fv_status="" fv_note=""
  if [[ "$fv_scope" == delta ]]; then
    _promote_closing_sweep "$resume_round" || exit 1
    fv_status="AWAITING_FIX"
    fv_note="every blocker is a park a human settled ($fv_n) and the fix pass changed nothing — round $closing_sweep_round is the closing full sweep; apply no fix, just --resume"
  elif (( fv_selected )) && ! _run_test_cmd "$resume_round"; then
    print -u2 -- "resolve-story-loop: --test-cmd red on round ${resume_round}'s tree — the selected gate missed a failing test; the round does not converge (#2926)"
    # a round is always left here: the --resume ceiling guard above refused a
    # resume whose next round sits past the ceiling in force
    _promote_closing_sweep "$resume_round" || exit 1
    fv_status="AWAITING_FIX"
    fv_note="every blocker is a park a human settled, but the whole suite is red on a tree only a selected gate proved (#2926) — make the gate green in-session, then --resume"
  else
    if (( fv_selected )); then
      rm -f -- "$work_dir/.selected-attest" 2>/dev/null
      { print -r -- "**Gate (round $resume_round):** the whole suite ran green before convergence — the round's gate had only selected (#2926)" \
          >> "$work_dir/progress.md" ; } 2>/dev/null || true
      # the round's history line was written at consolidation, with the selected
      # gate: it now carries the whole-suite record, or null without one, so the
      # dossier does not refuse this CONVERGED as selected-only (#2926)
      local fv_gate='null' fv_hist_tmp=""
      [[ -s "$work_dir/gate-$resume_round.json" ]] && fv_gate=$(jq -ce \
        'if type == "object" and .scope != "selected" then . else null end' \
        -- "$work_dir/gate-$resume_round.json" 2>/dev/null)
      [[ -n "$fv_gate" ]] || fv_gate='null'
      if fv_hist_tmp=$(mktemp "$work_dir/.history.XXXXXX") \
         && jq -c --argjson r "$resume_round" --argjson g "$fv_gate" \
              'if .round == $r then .gate = $g else . end' -- "$history_file" > "$fv_hist_tmp" \
         && mv -f -- "$fv_hist_tmp" "$history_file"; then
        :
      else
        [[ -n "$fv_hist_tmp" ]] && rm -f -- "$fv_hist_tmp"
        print -u2 -- "resolve-story-loop: could not record the whole-suite gate in round ${resume_round}'s history line in $history_file"
        exit 1
      fi
    fi
    fv_status="CONVERGED"
    fv_note="every blocker is a park a human settled ($fv_n) and the fix pass changed nothing — converged with no further panel"
  fi
  { print -r -- "**Round $resume_round, ended by its fix verdict (#3560):** $fv_note" >> "$work_dir/progress.md" ; } 2>/dev/null || true
  local fv_code=1
  case "$fv_status" in
    CONVERGED) fv_code=0 ;;
    AWAITING_FIX) fv_code=20 ;;
  esac
  emit_and_exit "$fv_status" "$resume_round" "$fv_code" "$repo_type" "$review_skill" "$fv_final" "$history_file" "$changelists_file"
fi

# Step mode gates the PREVIOUS round's in-session fix here (#971): the fix ran
# between invocations, so the "red after a fix aborts" check runs at resume
# start — deterministically, before any new round work.
#
# Gate attestation (#981): the driving session already ran this identical full
# suite green in SKILL.md Step 3 right after applying the fix. When it passes the
# tree identity it gated (--gate-attest) and that identity EXACTLY matches the
# current working tree, the --test-cmd run here is a byte-identical duplicate — so
# skip it. Fail-closed: skip ONLY on a successfully-computed exact match; a
# mismatch (tree changed since the attestation), an empty/absent value, or an
# uncomputable current identity all fall through to running --test-cmd as before.
# The gate never weakens — this removes only the duplicate, never the check.
# STEP MODE's other half of the fix-touched capture (#1435) — the DIFF. The
# session applied the previous round's fixes between invocations, so this is the
# first moment the loop can see what they touched: diff the identity stamped at
# that round's AWAITING_FIX against the tree as it stands now.
#
# It runs BEFORE the gate below, deliberately. --test-cmd is the repo's own
# suite, and a suite that writes into the tree (a regenerated fixture, a
# formatter run from a test) would otherwise land in the set as though the
# session's fix pass had made the edit. Before the gate, the set is exactly the
# session's edits and nothing else.
#
# Unconditional on --test-cmd, unlike the gate block: the capture is about the
# fix pass, not about the gate: the `class` stamp and its by-class histogram must
# not depend on whether a gate was configured.
# The three names `refuse_stale_findings` reads, declared BEFORE the cadence
# guard below so an early refusal emits a well-formed status JSON rather than
# dying on an unset parameter. They are filled in from the dispatch plan further
# down; empty here is the honest value — no plan has been parsed yet, and a
# refusal at this point is about the INPUT, not about the stack.
local repo_type="" review_skill="" prev_changelist=""
prev_changelist="$resume_prev"

# --- the cadence guard, BEFORE anything is captured (#1435 §10) --------------
# Placed ahead of the capture, not beside the consolidation, because the capture
# is the first thing that WRITES from the suspect input: it would stamp
# `fix-touched-<resume_round>.txt` from a tree the reviewers never read, and that
# file is what `class` is computed from. Refusing
# afterwards would leave that artifact behind for the next `--resume` to adopt.
#
# `round` is not in scope yet (it is derived below), so the refusal is raised for
# the round being resumed.
#
# NOT gated on `--resume`. Round 1 needs this most, not least: a fresh step-mode
# round is a FULL round, where zero blockers IS the `CONVERGED` condition — so a
# session that runs the panel, then edits, then invokes would exit 0 and open a
# PR on a panel that read a tree which no longer exists. That is the false green
# the guard exists for, and gating on `resume` left exactly it uncovered while
# the flag was accepted without complaint. On a fresh run `resume_round` is 0, so
# the derived round is 1 and the comparison is the right one; the block still
# precedes the capture and the gate.
if (( step_mode )) && [[ -n "$findings_tree" ]]; then
  local round=$(( resume_round + 1 ))
  _cadence_check "$round" attested
  unset round
fi

if (( step_mode && resume )) && [[ -n "$work_dir" && -d "$work_dir" ]]; then
  local fix_base_file="$work_dir/fix-base-$resume_round.txt" fix_base=""
  [[ -s "$fix_base_file" ]] && fix_base="${$(<"$fix_base_file")//[[:space:]]/}"
  if [[ -n "$fix_base" ]]; then
    _capture_fix_touched "$fix_base" "$resume_round" || true
  else
    # An ABSENT stamp is the ordinary older-work-dir case (a run that started
    # before #1435, or a hand-seeded resume), not an anomaly — so it is SILENT.
    # The one shape that is worth saying out loud, a round that could not
    # compute its own identity, already said so at its AWAITING_FIX exit; and
    # the visible consequence either way is the same and fail-closed: no set, so
    # the round that follows stamps no `class` and its by-class row is dark
    # (no verdict reads the set). Clearing anything left
    # at the path keeps that promise absolute rather than merely likely.
    rm -f -- "$work_dir/fix-touched-$resume_round.txt"
  fi
fi

# The round this invocation consolidates — the round the gate below PRECEDES,
# and so the round its record belongs to (#1973). A re-invocation of the same
# round (a STALE_FINDINGS recovery) re-decides its gate, so an earlier attempt's
# record is dropped first.
local gate_round=$(( resume_round + 1 )) gate_ran=0
[[ -n "$work_dir" && -d "$work_dir" ]] && rm -f -- "$work_dir/gate-$gate_round.json" 2>/dev/null

if (( step_mode && resume )) && [[ -n "$test_cmd" ]]; then
  local gate_skipped=0 attest_id="$gate_attest" attest_label="full-suite"
  # The scope rule (#1973): a gate's scope is the scope_mode of the round it
  # precedes. A `selected:<id>` attestation proves only the bats files the
  # story diff selected, so it may skip the gate before a DELTA round and never
  # the gate before a full-scope one — the closing sweep, which is the only
  # full-scope round a --resume can enter (round 1 is never resumed into), the
  # grant beyond the ceiling included since that grant is a closing sweep too.
  # A full-scope round's `selected:` attestation is dropped here, so the round
  # takes the ordinary fail-closed path below and runs --test-cmd — the FULL
  # gate. A bare <id> is #981's attestation, unchanged in every round.
  #
  # The prefix is not the whole guard, because a session can drop it: the sweep a
  # zero-blocker delta round promotes runs no fix pass and no new gate, so the
  # attestation it consolidates with is the one HELD from that delta round — and
  # a session rebuilding it from the bare T it minted would hand in a matching
  # bare id for a tree only a selected run ever proved. So every selected id the
  # loop accepts is remembered in <work-dir>/.selected-attest, and a BARE id equal
  # to it is treated as selected here. The loop's own green full gate clears it.
  local selected_seen="" selected_file="$work_dir/.selected-attest"
  [[ -n "$work_dir" && -s "$selected_file" ]] && selected_seen="${$(<"$selected_file")//[[:space:]]/}"
  # ...unless the session proves a FULL run on that very tree: at the sweep a
  # zero-blocker delta round promotes, the tree has not moved, so the full gate
  # the session starts there reports the same hex its selected gate did. Its
  # summary — green, "scope":"full", the attested tree — is that proof, and lifts
  # the backstop; without it the bare id is still treated as selected.
  if [[ -n "$selected_seen" && "$gate_attest" == "$selected_seen" \
        && -n "$gate_summary" && -f "$gate_summary" && -r "$gate_summary" ]] \
     && jq -e --arg t "$gate_attest" '.scope == "full" and .tree == $t and .exit == 0' \
          -- "$gate_summary" >/dev/null 2>&1; then
    print -u2 -- "resolve-story-loop: --gate-summary proves a green FULL run on the attested tree ($gate_attest) — the selected-run backstop is lifted (#1973)"
    rm -f -- "$selected_file" 2>/dev/null
    selected_seen=""
  fi
  if [[ "$gate_attest" == selected:* ]]; then
    attest_id="${gate_attest#selected:}" attest_label="selected-gate"
  elif [[ -n "$gate_attest" && "$gate_attest" == "$selected_seen" ]]; then
    attest_label="selected-gate"
  fi
  if [[ "$attest_label" == selected-gate ]] \
     && (( closing_sweep_round > 0 && gate_round == closing_sweep_round )); then
    print -u2 -- "resolve-story-loop: --gate-attest '${gate_attest}' names a tree only a SELECTED gate run proved, and round ${gate_round} is the closing full sweep — only a full gate can attest a full-scope round; running --test-cmd (#1973)"
    attest_id=""
  fi
  if [[ -n "$attest_id" ]]; then
    local cur_tree=""
    [[ -x "$TREE_ID" ]] && cur_tree="$(_tree_id "$repo" 2>/dev/null)"
    if [[ -n "$cur_tree" && "$cur_tree" == "$attest_id" ]]; then
      gate_skipped=1
      if [[ "$attest_label" == selected-gate && -n "$work_dir" && -d "$work_dir" ]]; then
        print -r -- "$attest_id" 2>/dev/null >| "$selected_file" || \
          print -u2 -- "resolve-story-loop: could not record the selected attestation in $selected_file — a bare re-pass of it into the closing sweep would not be caught (#1973)"
      fi
      print -u2 -- "resolve-story-loop: --gate-attest matches the working tree ($cur_tree) — skipping the duplicate --test-cmd run (#981)"
      if [[ -n "$work_dir" && -d "$work_dir" ]]; then
        { print -r -- "**Gate (round $(( resume_round + 1 ))):** attested green — skipped the duplicate ${attest_label} run (#981)" \
          >> "$work_dir/progress.md" ; } 2>/dev/null || true
      fi
    else
      print -u2 -- "resolve-story-loop: --gate-attest does not match the working tree (attested '${gate_attest}', current '${cur_tree:-<uncomputable>}') — running --test-cmd (fail-closed, #981)"
    fi
  fi
  if (( ! gate_skipped )); then
    gate_ran=1
    _run_test_cmd "$gate_round" || {
      print -u2 -- "resolve-story-loop: --test-cmd red on --resume (prior round's fix broke the gate)"
      emit_and_exit "ERROR" "$resume_round" 1 "" "" "$resume_prev" "$history_file" "$changelists_file" }
    # a green FULL gate on this tree supersedes any selected proof of it
    [[ -n "$work_dir" ]] && rm -f -- "$selected_file" 2>/dev/null
  fi
fi
# The session's own gate for this round, when the loop did not run one: its
# summary is the round's record (attested:true). This recording is telemetry
# only — the skip decision above has already used the summary (to lift the
# backstop), and nothing below consults it.
if (( ! gate_ran )) && [[ -n "$gate_summary" ]]; then
  if [[ -f "$gate_summary" && -r "$gate_summary" ]]; then
    _gate_record "$gate_round" true "$(<"$gate_summary")"
  else
    print -u2 -- "resolve-story-loop: --gate-summary is not a readable file ($gate_summary) — round ${gate_round}'s history[].gate stays null (#1973)"
  fi
fi
# Did only a SELECTED gate prove this round's tree (#2926)? Round 1's gate
# selects too, and the loop runs no gate before round 1, so a full round 1 with
# zero blockers would otherwise converge on a selected proof — as would a
# --resume round whose selected attestation skipped the loop's gate. Any sign
# of a selected gate counts — the prefix, the remembered selected id, or a
# "scope":"selected" summary — unless the loop's own full gate ran here. The
# round then converges only after the whole suite runs (the convergence guard
# below). Hook mode never selects.
local gate_selected_only=0 selected_gate_red=0
if (( step_mode && ! gate_ran )); then
  if [[ "${attest_label:-}" == selected-gate || "$gate_attest" == selected:* ]]; then
    gate_selected_only=1
  elif [[ -n "$gate_summary" && -f "$gate_summary" && -r "$gate_summary" ]] \
       && jq -e '.scope == "selected"' -- "$gate_summary" >/dev/null 2>&1; then
    gate_selected_only=1
  fi
fi

# --- dispatch: which panel, on what scope (typed escalation on failure) -----
local plan="" rc=0
plan=$("$DISPATCH" plan --repo "$repo" --base "$base" --round 1); rc=$?
if (( rc == 3 )); then
  # unsupported / ambiguous repo type — surface as an escalation. On --resume
  # the prior run's rounds and changelists are real state and must ride out
  # with the status, never a hardcoded fresh-run zero (#912).
  emit_ambiguous "$plan" "$resume_round" "" ""
elif (( rc != 0 )); then
  print -u2 -- "resolve-story-loop: dispatch plan failed (rc=$rc)"; exit 1
fi

local scope_file="$work_dir/scope.txt"
repo_type=$(print -r -- "$plan" | jq -r '.repo_type')
review_skill=$(print -r -- "$plan" | jq -r '.review_skill')
# the topic panels (#1072), handed to --review-cmd as REVIEW_TOPIC_SKILLS and
# reported in the status JSON. Checked, and held to its contract shape: the key
# is ALWAYS present in the plan and is an array of strings. A MISSING key is
# refused too, not defaulted — the loop ships beside the dispatch that emits it,
# so its absence means a drifted dispatch whose topic panels would otherwise be
# skipped at exit 0 with nothing reported.
# Read into a TEMPORARY and refuse through emit_and_exit: a bare `exit 1` would
# leave --status-file holding the previous round's verdict on a --resume (#912),
# and a failed substitution straight into the global would blank the `[]` every
# emit_and_exit reads with --argjson.
local topics_read=""
topics_read=$(print -r -- "$plan" \
  | jq -ce 'if has("topic_review_skills") and (.topic_review_skills | type) == "array"
              and all(.topic_review_skills[]; type == "string")
            then .topic_review_skills else error("topic_review_skills missing or malformed") end') || {
  print -u2 -- "resolve-story-loop: dispatch plan carries a missing or malformed topic_review_skills"
  emit_and_exit "ERROR" "$resume_round" 1 "$repo_type" "$review_skill" "$resume_prev" "$history_file" "$changelists_file"
}
topic_review_skills="$topics_read"
# scope_file is written per round inside the loop (#911) — no pre-loop write,
# so a stale copy can never be mistaken for the round's real scope.
# A --work-dir INSIDE the repo would sweep the loop's own state files
# (scope.txt, changelist-N.json, history.jsonl, …) into the refreshed scope as
# untracked files — the dispatch's #909 exclusion only covers the default
# artifact prefixes. `wd_rel` is computed ONCE near the top of this function
# (beside `loop_internal_files`), because the step-mode fix-touched capture runs
# BEFORE this point and needs the same value; every refresh filters on it.

# --- the loop ---------------------------------------------------------------
# All loop-locals are declared ONCE here: re-running a bare `local NAME` on a
# later iteration makes zsh PRINT the existing parameter to stdout, which would
# corrupt the status JSON. Inside the loop we plain-assign only.
local round=$(( resume_round + 1 )) loop_status="" final_changelist=""
prev_changelist="$resume_prev"
# EVERY declaration here carries an initialiser. At top level zsh opens no new
# scope, so a bare `local NAME` for a name that already exists in the
# environment PRINTS `NAME=value` on stdout — ahead of the status JSON, which is
# this script's stdout contract. The file states that rule three times above,
# and `blocking`, `verdict`, `changelist`, `scoped` and `carried` are ordinary
# enough words to inherit from a caller's environment — so the rule now covers
# the whole block rather than only the lines #1434 added.
local rp="" findings_path="" scoped="" scoped_filtered="" changelist="" blockers=""
local fix_base_tree=""
local digest="" prev_digest_file=""
local prev_findings_empty=0
local blocking=0 conflict=0 nonconv=0 nconf=0 verdict="" ftrips=0
local gate_rec='null' skippable_json='[]' skipped_rec='[]' carry_dims='[]' reasons_json='{}' reasons_rec='{}'
local step_rec=''
local cur_tree="" prior_tree="" prior_tree_file="" fix_verification=""
local scope_mode="" replanned_scope_mode="" carried=0
local is_final=0 is_closing_sweep=0 is_empty_delta=0 empty_delta_note=""
local round_scope_empty=0 round_findings_empty=0 rc_empty=0
local skip_fix=0 pft_continued_round=0
local -a consolidate_args=() plan_args=()
# One --review-cmd run (#2909: called a second time, in the same round, when the
# fallback panel engages). Reads the round's locals by zsh's dynamic scope.
# REVIEW_MODE is exported EMPTY until the fallback engages, so a value left in
# the caller's environment never puts the panel into fallback mode.
_run_review_hook() {
  hook_review_skill="$review_skill" hook_topic_skills="$topic_review_skills" hook_review_mode=""
  if (( fallback_engaged )); then
    # the fallback replaces only the language panel: the topic panels keep
    # the repo-type plan's list (#3427)
    hook_review_skill="development-claude-plugin:review" hook_review_mode="fallback"
  fi
  ( export REVIEW_ROUND="$round" REVIEW_FINDINGS="$findings_path" \
           REVIEW_SKILL="$hook_review_skill" REVIEW_TOPIC_SKILLS="$hook_topic_skills" \
           REVIEW_MODE="$hook_review_mode" \
           REVIEW_SCOPE_FILE="$scope_file" \
           REVIEW_REPO="$repo" REVIEW_BASE="$base" REVIEW_SCOPE_MODE="$scope_mode" \
           REVIEW_FIX_VERIFICATION="$fix_verification" \
           REVIEW_FIX_VERIFICATION_BY_DIMENSION="$carry_by_dim" \
           REVIEW_SKIPPABLE_DIMENSIONS="$skippable_json"; eval "$review_cmd" ) || {
    print -u2 -- "resolve-story-loop: --review-cmd failed at round $round"; exit 1 }
}
# The fallback review panel (#2909), hook mode only. A full round over a
# non-empty story diff whose --review-cmd wrote no findings file is the hook
# seam's only sign that the repo-type panel was NOT APPLICABLE; the loop then
# engages development-claude-plugin:review's fallback mode for the rest of the
# run. The engagement is a --work-dir marker, so it survives --resume. In step
# mode the round-panel brief owns the marker: it clears it on round 1 and
# writes it before the loop's first invocation, so the loop neither reads nor
# clears it there.
local fallback_marker="$work_dir/.fallback-engaged" fallback_engaged=0
local hook_review_skill="" hook_topic_skills="" hook_review_mode="" fallback_note=""
# A FRESH run never inherits an engagement: only a --resume continues the run
# whose rounds engaged it. A per-issue --work-dir is reused across runs, so a
# stale marker would otherwise put round 1 straight into fallback mode.
if (( resume_round == 0 && ! step_mode )); then
  rm -f -- "$fallback_marker" || {
    print -u2 -- "resolve-story-loop: could not clear a previous run's fallback marker $fallback_marker"; exit 1 }
fi
while (( round <= effective_max )); do
  # --- this round's working-tree identity (#1434) ---------------------------
  # Computed BEFORE anything else in the round, so it is exactly the tree the
  # round's reviewers see; the NEXT round diffs against it, which makes its delta
  # precisely what this round's fix pass changed.
  cur_tree=$(_tree_id "$repo" 2>/dev/null) || cur_tree=""
  [[ -n "$cur_tree" ]] || {
    print -u2 -- "resolve-story-loop: could not compute the working-tree identity for round $round in $repo — the next round would have nothing to iterate on"; exit 1 }
  print -r -- "$cur_tree" > "$work_dir/tree-$round.txt" || {
    print -u2 -- "resolve-story-loop: could not persist the round $round tree identity to $work_dir/tree-$round.txt"; exit 1 }

  # the PREVIOUS round's identity is what scopes this one. A missing or blank
  # one is a hard error, never a silent fall back to the full diff: that
  # fallback is the defect this story fixes, and it would be invisible.
  prior_tree=""
  if (( round >= 2 )); then
    prior_tree_file="$work_dir/tree-$(( round - 1 )).txt"
    prior_tree=""
    [[ -s "$prior_tree_file" ]] && prior_tree="${$(<"$prior_tree_file")//[[:space:]]/}"
    [[ -n "$prior_tree" ]] || {
      print -u2 -- "resolve-story-loop: round $round has no usable prior tree identity at $prior_tree_file — cannot scope a delta round; start a fresh --work-dir"; exit 1 }
  fi

  # --- fix-verification carry (#1434) --------------------------------------
  # Exactly what the previous round's fix pass was told to fix, so this round's
  # panel can verify each item actually landed instead of re-deriving it.
  #
  # It is normally written at the END of the PREVIOUS round (see below), because
  # in step mode — the canonical wiring — this round's panel runs BEFORE this
  # invocation exists, so a file first created here would never be readable by
  # the reviewers who are supposed to consume it. This block is the FALLBACK for
  # the cases where no such file is on disk: an older work-dir, or the first
  # round of a `--resume` into a run that predates the end-of-round write.
  fix_verification=""
  if (( round >= 2 )); then
    fix_verification="$work_dir/verify-$round.json"
    # `! -s`, not `! -e`: the end-of-round write opens and truncates its target
    # before jq fills it, so a run killed in that window (or an ENOSPC) leaves a
    # ZERO-BYTE carry behind. Read as "present", it would be forwarded as an
    # empty carry — the panel gets nothing to verify and a blocker rides out to
    # CONVERGED, the exact guarantee this carry exists to add — or, on an
    # empty-delta round, refuse with "the previous round left no blockers",
    # a claim about the previous round the loop never established. A legitimate
    # `[]` is three bytes and still counts as present.
    if [[ ! -s "$fix_verification" ]]; then
      if [[ -n "$prev_changelist" && -s "$prev_changelist" ]]; then
        jq -c '.blocking // []' -- "$prev_changelist" > "$fix_verification" || {
          print -u2 -- "resolve-story-loop: could not build the fix-verification carry at $fix_verification"; exit 1 }
      else
        print -r -- '[]' > "$fix_verification" || {
          print -u2 -- "resolve-story-loop: could not build the fix-verification carry at $fix_verification"; exit 1 }
      fi
    fi
    # ...and it must be a JSON ARRAY before anything consumes it. A corrupt
    # carry is otherwise invisible on an ordinary delta round: only the
    # empty-delta path ever runs `jq length` on it, so a truncated or
    # half-written file would be handed to the panel as though it were a carry.
    jq -e -s 'length == 1 and (.[0] | type == "array")' -- "$fix_verification" >/dev/null 2>&1 || {
      print -u2 -- "resolve-story-loop: the fix-verification carry $fix_verification is not a JSON array — the round $(( round - 1 )) blockers cannot be verified"; exit 1 }
  fi

  # a round is the closing full sweep only if a prior zero-blocker delta round
  # promoted it — never by default, and never twice. `is_closing_sweep` keeps
  # that fact separate from `is_final`, which the empty-delta branch below may
  # also set: only the PROMOTED sweep follows a round that found nothing, and
  # the stale-findings digest guard needs to tell the two apart.
  is_closing_sweep=0
  (( closing_sweep_round > 0 && round == closing_sweep_round )) && is_closing_sweep=1
  is_final=$is_closing_sweep
  # ...and a third, set by the empty-delta branch below: a round whose delta was
  # empty knows NOTHING in the tree changed since the round before, so identical
  # findings are a shape its own scope explains. The digest guard reads it only
  # to word its refusal, never to waive it.
  is_empty_delta=0

  # per-round dispatch: the round's well-known findings path AND a fresh scope
  plan_args=( plan --repo "$repo" --base "$base" --round "$round" )
  # once engaged (#2909), every later round plans the fallback panel — delta
  # rounds and the closing sweep alike, including after --resume
  fallback_engaged=0
  (( ! step_mode )) && [[ -f "$fallback_marker" ]] && fallback_engaged=1
  (( fallback_engaged )) && plan_args+=( --fallback )
  [[ -n "$prior_tree" ]] && plan_args+=( --prior-tree "$prior_tree" )
  (( is_final )) && plan_args+=( --final )
  [[ -n "$fix_verification" ]] && plan_args+=( --fix-verification "$fix_verification" )
  rp=$("$DISPATCH" "${plan_args[@]}"); rc=$?
  if (( rc == 3 )); then
    # a fix pass changed what detection sees (e.g. added a second supported
    # language) — the same typed escalation as the pre-loop path, not a bare
    # exit 1 that leaves --status-file holding the previous verdict (#912)
    emit_ambiguous "$rp" "$(( round - 1 ))" "$repo_type" "$review_skill"
  elif (( rc != 0 )); then
    print -u2 -- "resolve-story-loop: dispatch plan failed at round $round (rc=$rc)"; exit 1
  fi
  # --- the cadence guard (#1435 §10) ---------------------------------------
  # Record the tree this round's dispatch plan was built against. The round's
  # findings are only about THIS tree, and the fix-touched set — hence `class`,
  # hence the by-class histogram — is true only if the panel ran before the
  # round's fix pass.
  # A session that fixes first hands the loop findings describing a tree that no
  # longer exists; the arithmetic then stays internally consistent while every
  # input is false, which is the one failure a terminal that opens a PR without
  # human review must not make.
  #
  # Written per round rather than kept in a variable so it survives the
  # invocation boundary: in step mode the panel runs BETWEEN invocations, so the
  # plan and the findings that answer it can be minted in different processes.
  print -r -- "$cur_tree" > "$work_dir/dispatch-tree-$round.txt" || {
    print -u2 -- "resolve-story-loop: could not persist the round $round dispatch tree identity to $work_dir/dispatch-tree-$round.txt"; exit 1 }
  # --- an EMPTY delta is never a reviewed round (#1434) ---------------------
  # A delta round whose scope is empty saw nothing. Consuming it as an ordinary
  # round would let it reach zero blockers and — via the closing-sweep
  # promotion — green-light a PR on the strength of a round in which no reviewer
  # looked at anything. Two shapes, and they end differently:
  #   * something IS carried to verify (the previous round's blockers) — a
  #     legitimate verification-only round, and the two wirings handle it
  #     differently (see the branch below). HOOK MODE promotes it to a full
  #     sweep in place, because its panel runs after the re-plan, and it may then
  #     declare CONVERGED. STEP MODE leaves it a DELTA round — its panel already
  #     ran against the empty delta — so it is consumed normally but cannot
  #     converge; a clean result promotes the closing full sweep instead;
  #   * nothing carried either — refuse it, typed, exactly as a never-produced
  #     findings file is refused. This is the ONLY empty-delta refusal.
  #
  # Emptiness is judged on the WRITTEN scope, not on the descriptor's
  # `scope_empty`. The two differ in exactly one case, and it is a real one: a
  # repo-internal `--work-dir` puts the loop's own state files (history.jsonl,
  # the changelists, progress.md, the tree ids) squarely inside every delta, so
  # the descriptor reports a non-empty scope while the #909/#911 filter leaves
  # the panel with nothing at all. Trusting `scope_empty` there would wave
  # through precisely the unreviewed round this branch exists to catch. A
  # descriptor-empty scope is filtered-empty too, so this is a superset.
  # The descriptor's own `scope_empty` is deliberately NOT read: it would be a
  # second, weaker answer to the question the line below already answers, and a
  # dead read carrying `|| exit 1` gives an unused value the power to end a run.
  scope_mode=$(print -r -- "$rp" | jq -r '.scope_mode // "full"') || {
    print -u2 -- "resolve-story-loop: could not read scope_mode at round $round"; exit 1 }
  write_round_scope "$rp" "$round" || exit 1
  if [[ "$scope_mode" == "delta" && ! -s "$scope_file" ]]; then
    # A DAMAGED carry is not "nothing to verify". Collapsing the two would make
    # the refusal below claim "the previous round left no blockers to verify" —
    # a statement about the previous round the loop never established — and
    # advise stopping on a run whose blockers are merely unreadable.
    carried=0
    if [[ -n "$fix_verification" && -s "$fix_verification" ]]; then
      carried=$(jq 'length' -- "$fix_verification") || {
        print -u2 -- "resolve-story-loop: could not read the fix-verification carry $fix_verification at round $round"; exit 1 }
      [[ "$carried" == <-> ]] || {
        print -u2 -- "resolve-story-loop: non-numeric fix-verification length at round $round ($fix_verification): ${carried:-<empty>}"; exit 1 }
    fi
    if (( carried > 0 )); then
      is_empty_delta=1
      # A legitimate verification-only round: nothing changed, but the previous
      # round's blockers still need checking. WHERE the panel runs relative to
      # this invocation decides what the loop may do about it, and the two
      # wirings differ:
      #
      # HOOK MODE — `--review-cmd` runs BELOW, after the re-plan, so widening
      # the round to a full sweep here genuinely widens what the panel sees. The
      # round is then a real full sweep and may declare CONVERGED.
      #
      # STEP MODE — the panel already ran, BEFORE this invocation, against the
      # scope the session's own plan returned: the empty delta. Re-planning
      # would change only the descriptor, not what anybody reviewed, and
      # `scope_mode: "full"` with zero blockers is exactly the CONVERGED
      # condition — a false green that ships the previous round's unfixed
      # blockers AND skips the closing sweep, since CONVERGED ends the run. So
      # the round is left a DELTA round: it is consumed normally (its blockers,
      # if any, still count) but it CANNOT converge, and a zero-blocker result
      # promotes the next round to the closing full sweep, which the session
      # scopes with --final and really does review. The guarantee is structural
      # — a round whose panel saw an empty scope can never be a run's last word
      # — rather than a refusal that would pre-empt the more specific #974
      # findings guards below.
      #
      # progress.md, not stderr: a normal-path event on a healthy run, and the
      # loop keeps its two streams clean (stdout is the status JSON contract).
      # Same non-fatal brace-group idiom as the `**Gate (round N):**` line.
      if [[ -n "$work_dir" && -d "$work_dir" ]]; then
        if (( step_mode )); then
          { print -r -- "**Scope (round ${round}):** empty delta with ${carried} carried blocker(s) to verify — this round cannot converge; a clean result promotes the closing full sweep (#1434)" \
            >> "$work_dir/progress.md" ; } 2>/dev/null || true
        else
          { print -r -- "**Scope (round ${round}):** empty delta with ${carried} carried blocker(s) to verify — running this round as a full sweep (#1434)" \
            >> "$work_dir/progress.md" ; } 2>/dev/null || true
        fi
      fi
      # BOTH wirings re-plan and re-derive the SCOPE, because in both the round
      # is reviewed against the whole story diff: hook mode's `--review-cmd`
      # runs below, after this, and step mode's session-side panel was told the
      # same by `reference/review-loop/step-1-panel.md` ("re-plan with `--final` and review the
      # whole story diff"). Recording the delta's empty scope here would contradict what was
      # actually reviewed: the loop's own record of the round would say the
      # panel saw nothing when it saw everything, and every downstream reader of
      # that record — the empty-findings marker, the progress tail, a
      # maintainer — would be reasoning about a round that did not happen.
      is_final=1
      plan_args+=( --final )
      rp=$("$DISPATCH" "${plan_args[@]}"); rc=$?
      if (( rc == 3 )); then
        emit_ambiguous "$rp" "$(( round - 1 ))" "$repo_type" "$review_skill"
      elif (( rc != 0 )); then
        print -u2 -- "resolve-story-loop: dispatch plan failed at round $round (rc=$rc)"; exit 1
      fi
      # the SAME status guard as the first read (#1434 review): an unchecked
      # jq here leaves scope_mode EMPTY, which fails the `== "full"` test
      # below, so a round that should be classified as full would be read as a
      # delta round — promoting yet another sweep, and at the ceiling burning
      # the one-round grant, instead of being able to converge
      replanned_scope_mode=$(print -r -- "$rp" | jq -r '.scope_mode // "full"') || {
        print -u2 -- "resolve-story-loop: could not read scope_mode after the re-plan at round $round"; exit 1 }
      write_round_scope "$rp" "$round" || exit 1
      # ...but only HOOK mode adopts the full mode for the CONVERGENCE decision.
      # In step mode the panel ran before this invocation, so however wide its
      # scope was, this round must not be able to end the run: it stays a delta
      # round, and a clean result promotes the closing full sweep.
      if (( ! step_mode )); then
        scope_mode="$replanned_scope_mode"
      fi
    else
      # "or stop" is deliberately NOT offered here. The previous round found
      # nothing, but a zero-blocker round is either a full sweep (which would
      # have ended the run as CONVERGED, so it cannot be the round before this
      # one — a #2926 whole-suite red there queues the closing sweep instead,
      # whether or not its fix moves the tree) or a DELTA round — and no run
      # may end on a delta round, which is the whole point of the closing
      # sweep. So reaching this branch means the
      # sweep the previous round earned is not queued: either the tree really
      # has not moved and the fix pass has not happened yet, or the run's
      # `.closing-sweep` marker was lost after that round was recorded.
      #
      # ...or a third way, which is not a lost marker (#3563): round R's fix
      # pass changed nothing and parked every blocker under a park a human
      # settled, round-handoff.zsh dropped those parks from the carry, and
      # --fix-verdict refused to end the round (an unrecorded scope or pre-fix
      # tree, a selected-only gate with no --test-cmd, a conflict). Then round
      # R did not find nothing; its every blocker is settled. So this
      # invocation queues round R+1 as the closing full sweep, consumes
      # nothing of round R+1, and exits AWAITING_FIX with no fix to apply.
      # Step mode only: hook mode writes no fix verdict, so it never empties
      # the carry of settled parks. That the tree has not moved is read off
      # this round's empty written scope alone, never fix-base-<R>.txt or the
      # verdict's files_changed; and it cannot fire twice in a row, because
      # round R+1 is then a full round.
      # _settled_parks_sweep exits when the state holds, and returns when not.
      (( step_mode )) && _settled_parks_sweep
      refuse_stale_findings "the round $round delta against the previous round is EMPTY and the previous round left no blockers to verify — nothing has changed since it, so no reviewer would see anything — and with an empty carry there is nothing to fix either. The previous round found nothing, so its closing full sweep should have been queued in $closing_sweep_file: restore that marker (its content is round $round), or re-invoke under the --max-rounds it was written under, rather than ending the run on a delta round. Do NOT invent a code change just to move the tree."
    fi
  fi
  # skippable_dimensions (#2009), read AFTER any re-plan, so it describes the
  # descriptor the round actually ran with: an empty-delta round re-planned with
  # --final is a full round, whose field is
  # `[]`. Persisted per round so the history line below can record what this
  # round's plan offered to skip, and exported to a hook-mode panel. A descriptor
  # predating the field reads `[]` — nothing skipped, the fail-closed answer.
  skippable_json=$(print -r -- "$rp" | jq -c '.skippable_dimensions // []') || {
    print -u2 -- "resolve-story-loop: could not read skippable_dimensions at round $round"; exit 1 }
  print -r -- "$skippable_json" > "$work_dir/skippable-$round.json" || {
    print -u2 -- "resolve-story-loop: could not write $work_dir/skippable-$round.json"; exit 1 }
  # dimension_reasons (#3311), kept beside it for the history line's
  # skip_reasons. Telemetry, so it never costs the round: a descriptor
  # predating the field, or one whose value is not an object, keeps `{}`.
  reasons_json=$(print -r -- "$rp" | jq -c 'if (.dimension_reasons | type) == "object" then .dimension_reasons else {} end' 2>/dev/null) \
    || reasons_json='{}'
  [[ -n "$reasons_json" ]] || reasons_json='{}'
  print -r -- "$reasons_json" > "$work_dir/skip-reasons-$round.json" 2>/dev/null || true

  # Whether this round's panel was handed an EMPTY scope — derived once, HERE,
  # for both wirings (#1485). It used to be set only inside the step-mode arm
  # below, so hook mode never knew it and the empty-story-diff refusal after
  # consolidation could not fire there. Read AFTER any re-plan above, so it
  # describes the scope the round actually ran with; the WRITTEN scope, for the
  # same reason the empty-delta branch reads it — the work-dir filter can leave
  # it empty while the descriptor's `changed_files` is not.
  round_scope_empty=0
  [[ -s "$scope_file" ]] || round_scope_empty=1
  findings_path=$(print -r -- "$rp" | jq -r '.findings_path')
  # (the scope was written by write_round_scope above, before the empty-delta
  # decision that has to read it)
  mkdir -p -- "${findings_path:h}" || {
    print -u2 -- "resolve-story-loop: could not create the findings sink directory ${findings_path:h} at round $round"; exit 1 }
  # (#974) refuse the alias BEFORE truncating: findings_path is the round's
  # internal sink, and the very next line zero-bytes it. A session that passed
  # the dispatch plan's findings_path as --findings-file (instead of its own
  # findings-round-R.json, per `reference/review-loop/step-2-invocation.md`)
  # would have its real panel output destroyed here, then be told "the panel
  # never ran" — a confidently wrong verdict, and the cp below would fail on
  # identical files anyway. Name the
  # mistake instead, while the bytes are still intact. Compare canonical paths
  # (catches symlinks and ./-prefixed spellings) AND device+inode via -ef
  # (catches a hardlink to the same file, which canonicalizes differently).
  if (( step_mode )) && [[ -n "$findings_file" ]] && \
     { [[ "${findings_file:A}" == "${findings_path:A}" ]] || [[ "$findings_file" -ef "$findings_path" ]] }; then
    refuse_stale_findings "--findings-file must not be the round's own findings_path ($findings_path) — pass this round's aggregated findings (e.g. findings-round-${round}.json), not the dispatch sink."
  fi
  : > "$findings_path" || {
    print -u2 -- "resolve-story-loop: could not truncate the round $round findings sink $findings_path"; exit 1 }

  # 1. obtain this round's findings: step mode consumes --findings-file (the
  # session already ran the panel in-session, #971); hook mode runs the
  # injected panel command
  if (( step_mode )); then
    # (#974) silence is not evidence on a resumed round: the panel runs between
    # invocations, and one that found nothing still writes `[]`. Consuming a
    # missing/empty file as "no findings" here would converge the loop on a
    # round nobody reviewed — the false CONVERGED that per-round file names
    # make the LIKELIER shape of this mistake. A fresh run's round 1 is a FULL
    # round, so a missing/empty --findings-file is refused there too — by the
    # full-round guard further down, not by this --resume arm.
    # ...except on a FULL round over an EMPTY story diff (#1485), where writing
    # no file is exactly what the panel's contract says to do — so name that
    # cause here, before the generic "must still write []" advice can send the
    # caller into the post-consolidation refusal of the same cause. A resumed
    # round reaches this whenever a fix pass reverted the story and the closing
    # sweep was then planned over what is left.
    if [[ "$scope_mode" == "full" && ! -s "$findings_file" ]] && (( round_scope_empty )); then
      refuse_empty_story_diff
    fi
    if (( resume )) && [[ ! -s "$findings_file" ]]; then
      refuse_stale_findings "--findings-file is missing or empty on --resume ($findings_file) — did this round's review panel run? A panel that found nothing must still write []."
    fi
    if [[ -s "$findings_file" ]]; then
      # `--slurp`, never a bare `jq -e`: `jq -e`'s status reflects only the LAST
      # output value, so a file holding two concatenated arrays (a panel that
      # wrote with `>>` instead of `>` — the likeliest slip in a file a model
      # writes between invocations) emits true,true and PASSES. Every consumer
      # downstream then multiplies: two scoped arrays, two changelist objects,
      # a two-line `blocking` capture that aborts the arithmetic, and a BLANK
      # status JSON emitted beside an exit code that claims a verdict.
      jq -e -s 'length == 1 and (.[0] | type == "array")' -- "$findings_file" >/dev/null 2>&1 || {
        print -u2 -- "resolve-story-loop: --findings-file must hold exactly ONE JSON array: $findings_file"; exit 1 }
      # stale-findings guard (#974): the panel is the session's job, run between
      # invocations — so findings byte-identical to the round just consumed mean
      # it did NOT run (a stale path re-passed, or the new round's file never
      # written). Refuse as the usage error it is, naming the actual mistake,
      # rather than consuming it and reporting the phantom non-convergence
      # (#606) that identical blockers across two rounds would otherwise look
      # like. Content-based, not path-based: a fresh per-round path holding the
      # previous round's bytes is the same mistake. Only the IMMEDIATELY
      # preceding round is compared — a blocker legitimately re-found by a real
      # panel run varies in its evidence text, and non-convergence is gathered on
      # [file, dimension, line-proximity] with a title-identity verdict (#983), so
      # an exact or token-sharing re-find still escalates (only a fully disjoint
      # retitle auto-continues as a false trip, which this guard is unrelated to).
      #
      # ONE exception (#1434): a round that follows a round which itself found
      # NOTHING. That is the promoted closing full sweep — it exists precisely
      # because the delta round before it was clean, so the previous round's
      # findings were `[]`, and a full sweep that also finds nothing writes `[]`
      # again, byte for byte. The guard cannot tell that from a stale path, and
      # refusing it would make convergence unreachable on exactly the healthiest
      # runs.
      #
      # The waiver is keyed on ALL THREE facts — a recorded sweep, the previous
      # round's consumed findings being `[]`, and that round's scope having been
      # non-empty — never on `is_closing_sweep` alone: a sweep is also recorded
      # by the empty-delta promotion, which follows a round WITH blockers, where
      # a byte-identical repeat is still the real mistake the guard exists to
      # catch.
      #
      # And the second fact is read from the previous round's CONSUMED findings
      # (`.findings-empty-<N>`), not from its scoped ones. `scoped-<N>.json` is
      # what survives `scope-findings` and the work-dir filter, so it is empty
      # whenever a panel reported ONLY out-of-diff findings — a round whose raw
      # findings were substantial. Keying on that would waive the guard for a
      # round the justification does not cover, and a caller re-passing the
      # stale path would have it consumed by the sweep, filtered to nothing
      # again, and exit CONVERGED on a panel that never ran. The consumed file
      # is the fact the sentence above is actually about.
      # The missing/empty half of the guard always applies: a panel that found
      # nothing must still write `[]`.
      digest=$(findings_digest "$findings_file")
      prev_digest_file="$work_dir/.findings-digest-$(( round - 1 ))"
      prev_findings_empty=0
      # `-f && -s`, both conjuncts load-bearing, and the same parity the other
      # work-dir reads carry. `-s` because the marker's own write truncates
      # before it fills, so a zero-byte file is a FAILED write; `-f` because
      # `-s` alone is TRUE for a directory, so anything that left one at this
      # path — a failed write into it, a restored backup — would read as a
      # valid marker. Either misread waives the guard on the run's last word:
      # fail-OPEN, and the opposite of what the write's own diagnostic promises.
      (( is_closing_sweep )) && [[ -f "$work_dir/.findings-empty-$(( round - 1 ))" && -s "$work_dir/.findings-empty-$(( round - 1 ))" ]] && prev_findings_empty=1
      # ...and the DIGEST half takes the same `-f && -s` shape, as PARITY rather
      # than as a behaviour change — state it honestly, because the two halves
      # are not alike. On the marker read above `-f` is load-bearing: a
      # directory there passes `-s`, sets prev_findings_empty and WAIVES the
      # guard. Here the condition ends in a content comparison, so a directory
      # or a partial file makes it false either way (`$(<dir)` yields the empty
      # string, which never equals a real hex digest) — the guard does not
      # refuse with or without the conjuncts. They are kept so both halves read
      # the same way and neither invites the other's mistake; if a damaged
      # digest sidecar should ever REFUSE rather than silently not-refuse, that
      # needs its own diagnostic arm, not these conjuncts.
      if (( ! prev_findings_empty )) && [[ -n "$digest" && -f "$prev_digest_file" && -s "$prev_digest_file" && "$digest" == "$(<"$prev_digest_file")" ]]; then
        # The refusal is EXTENDED by the round's own scope, never waived by it.
        # The stale-path diagnosis stays first — it is the likelier cause and
        # the only one the caller can fix by re-invoking. But on an empty-delta
        # round the loop additionally KNOWS the tree did not move, so a panel
        # that really did run would legitimately re-find the same things; left
        # unsaid, the caller reads "run the panel again" as the whole remedy and
        # loops on it, since no per-round path can change the bytes.
        empty_delta_note=""
        (( is_empty_delta )) && empty_delta_note=" Round $round's delta was also EMPTY: if the panel DID run, nothing in the tree changed since round $(( round - 1 )), so the same blockers are simply still unfixed — apply the fixes, or stop and escalate."
        refuse_stale_findings "--findings-file is byte-identical to round $(( round - 1 ))'s consumed findings ($findings_file) — did this round's review panel run? Write each round's aggregate findings to its own path (findings-round-N.json) before --resume.${empty_delta_note}"
      fi
      # Unreachable in practice, and deliberately untested (#1491): `: >` has
      # just truncated the destination successfully and `jq -s` has just read
      # the source, so no fixture can fail it — only a shimmed `cp`, or a fault
      # mid-copy (a full disk or an I/O error: truncating needs no free space,
      # copying does). Kept as defence-in-depth — a half-copied sink must never
      # be consolidated.
      cp -- "$findings_file" "$findings_path" || {
        print -u2 -- "resolve-story-loop: could not copy --findings-file"; exit 1 }
      # Classify the round once, for both records below.
      # `jq -e`'s status is read, never used as a verdict: it exits 1 for a
      # false result but 5 for a program error, and treating a dead jq as "the
      # findings are not empty" would flip BOTH records the wrong way at once —
      # a blind round would record a digest again, and the marker would be
      # cleared, leaving the sweep's waiver disarmed. Same rule the sibling
      # dispatch applies to its language probe (#1177). (`round_scope_empty` is
      # already set for this round, above the wiring split — #1485.)
      round_findings_empty=0
      jq -e -s 'length == 1 and (.[0] | length == 0)' -- "$findings_path" >/dev/null 2>&1
      rc_empty=$?
      (( rc_empty <= 1 )) || {
        print -u2 -- "resolve-story-loop: could not classify the round $round findings as empty ($findings_path)"; exit 1 }
      (( rc_empty == 0 )) && round_findings_empty=1

      # record only AFTER a successful consume, so a failed round leaves no
      # digest to veto its retry
      #
      # ...and record NOTHING for a BLIND round that consumed `[]` (#1434): its
      # panel saw an empty scope, so `[]` is not a fingerprint of anything and a
      # byte comparison against it carries no information. Keeping one would
      # wedge the run: the closing sweep such a round promotes reviews the whole
      # diff, legitimately finds nothing, writes `[]` — and would be refused as
      # a stale re-pass, with no action able to change the bytes of an empty
      # array. The guard loses nothing, because an empty findings file asserts
      # nothing that a re-pass could falsify. The stale `rm -f` matters for a
      # retried round: a previous attempt's digest must not veto this one.
      if (( round_scope_empty && round_findings_empty )); then
        rm -f -- "$work_dir/.findings-digest-$round"
      elif [[ -n "$digest" ]]; then
        print -r -- "$digest" > "$work_dir/.findings-digest-$round" || \
          print -u2 -- "resolve-story-loop: could not record the round $round findings digest — the byte-identical stale-findings guard will be off for round $(( round + 1 ))"
      fi
      # ...and, beside it, whether this round's panel LOOKED AT SOMETHING AND
      # FOUND NOTHING (#1434). That is the fact the closing sweep's digest
      # waiver rests on, and both halves matter:
      #   * the consumed findings must be `[]` — knowable only here, because
      #     downstream they have been scope-filtered, which also empties a round
      #     whose panel reported plenty but all of it out of diff;
      #   * the round's SCOPE must have been non-empty — otherwise "found
      #     nothing" is really "saw nothing", and waiving after such a round
      #     would disarm the guard on the sweep that is the last chance to catch
      #     what it never saw. (A verification-only round is re-planned to the
      #     full diff above, so the remaining scope-empty case is a FULL round
      #     over a story diff that is itself empty.)
      # A marker file rather than a value, so its ABSENCE (an older work-dir, a
      # round that never got this far, a failed write) reads as "not empty" and
      # the guard stays armed — fail-closed, like every other arm; the reader
      # uses `-f && -s`, so a zero-byte partial write AND a directory left at
      # the path both read as absent too (the `-f` half is load-bearing on this
      # guard — see the read site's own note). The clear on
      # the else branch is diagnosed rather than silent: it is the one direction
      # that fails OPEN (a stale marker from a retried round would disarm the
      # waiver), and nothing else would notice.
      if (( ! round_scope_empty && round_findings_empty )); then
        print -r -- 1 > "$work_dir/.findings-empty-$round" || \
          print -u2 -- "resolve-story-loop: could not record the round $round empty-findings marker — the closing-sweep digest waiver will stay armed (fail-closed)"
      else
        rm -f -- "$work_dir/.findings-empty-$round" || \
          print -u2 -- "resolve-story-loop: could not clear the round $round empty-findings marker — the closing-sweep digest waiver may be wrongly disarmed"
      fi
    fi
  else
    # #1434 adds the round's scope mode and the previous round's blockers to
    # verify. REVIEW_FIX_VERIFICATION is an empty string on round 1 (nothing to
    # verify). The waived list is not exported to the panel (#3168).
    # A stale `<findings-path>.carry.json` (#1583) from a previous round must
    # never be read as THIS round's accounting — clear it before the panel runs,
    # so only what this round's panel writes is consulted.
    rm -f -- "$findings_path.carry.json" || {
      print -u2 -- "resolve-story-loop: could not clear the stale carry-accounting sidecar $findings_path.carry.json at round $round"; exit 1 }
    # One owner per carried entry (#2010): the same split the step-mode panel
    # brief runs, so a hook hands each reviewer only its own dimension's file.
    # `{}` when nothing is carried (round 1, or an empty carry). The whole-round
    # carry is still exported unchanged — the caller-slip rule is judged on it.
    local carry_by_dim='{}'
    if [[ -n "$fix_verification" && -s "$fix_verification" ]] \
       && [[ "$(jq 'length' -- "$fix_verification" 2>/dev/null)" != 0 ]]; then
      carry_by_dim=$("$DISPATCH" split-carry --fix-verification "$fix_verification") || {
        print -u2 -- "resolve-story-loop: could not split the fix-verification carry $fix_verification by dimension at round $round"; exit 1 }
    fi
    step_t0=$(date +%s 2>/dev/null) || step_t0=""
    _run_review_hook
    hook_panel_s=""
    [[ "$step_t0" == <-> ]] && hook_panel_s=$(( $(date +%s 2>/dev/null || print -r -- "$step_t0") - step_t0 ))
    # --- engage the fallback panel (#2909) ---------------------------------
    # A FULL round over a non-empty story diff whose hook wrote no findings
    # file: the repo-type panel was NOT APPLICABLE. Engage the fallback in the
    # same round — re-plan with --fallback, clear the sink and the carry
    # sidecar, re-run the hook once, and record it once that re-run wrote
    # findings. The EMPTY-STORY-DIFF arm keeps
    # its precedence: an empty scope never engages anything.
    # Three more conditions keep the takeover honest: the repo-type panel is
    # not development-claude-plugin:review itself (a fallback never follows a
    # fallback), and the round carries nothing — the fallback's dimensions
    # cannot own the repo-type panel's carried entries, so a carried round's
    # NOT APPLICABLE stays the human-owned stop.
    if [[ ! -s "$findings_path" && "$scope_mode" == "full" \
          && "$review_skill" != "development-claude-plugin:review" ]] \
       && (( ! round_scope_empty && ! fallback_engaged )) \
       && [[ "$carry_by_dim" == '{}' ]]; then
      fallback_engaged=1
      plan_args+=( --fallback )
      rp=$("$DISPATCH" "${plan_args[@]}"); rc=$?
      if (( rc == 3 )); then
        emit_ambiguous "$rp" "$(( round - 1 ))" "$repo_type" "$review_skill"
      elif (( rc != 0 )); then
        print -u2 -- "resolve-story-loop: fallback dispatch plan failed at round $round (rc=$rc)"; exit 1
      fi
      rm -f -- "$findings_path" "$findings_path.carry.json" || {
        print -u2 -- "resolve-story-loop: could not clear the round $round findings sink before the fallback re-run"; exit 1 }
      step_t0=$(date +%s 2>/dev/null) || step_t0=""
      _run_review_hook
      [[ "$step_t0" == <-> && "$hook_panel_s" == <-> ]] && \
        hook_panel_s=$(( hook_panel_s + $(date +%s 2>/dev/null || print -r -- "$step_t0") - step_t0 ))
      # recorded only once the fallback reviewed something, so no failure path
      # leaves a false engagement (the refusal below still names the fallback,
      # from fallback_engaged)
      if [[ -s "$findings_path" ]]; then
        print -r -- "$round" > "$fallback_marker" || {
          print -u2 -- "resolve-story-loop: could not record the fallback engagement at $fallback_marker"; exit 1 }
        # RS-06a's notice (reference/ask-branches.md), word for word, printed
        # only once the fallback has reviewed something
        print -u2 -- "Decision taken (not asked): $review_skill is NOT APPLICABLE on this diff, so development-claude-plugin:review reviews it in fallback mode"
      fi
    fi
  fi
  # The `[]` default is a DELTA-round convenience, never a full-round one
  # (#1434). On a full round zero blockers IS the CONVERGED condition, so
  # synthesizing `[]` for a panel that produced no file would converge the run
  # on a review nobody performed — and it would silently overrule the terminal
  # every panel now carries, which says that on a full round with an empty
  # scope (or, for the render-first `kubernetes` panel, any not-applicable
  # shape) the panel reports to its caller and writes NO findings file
  # precisely so the loop refuses. Without this the promise is unenforced on
  # exactly the rounds that matter: a fresh run's round 1, which is always
  # full and never `--resume`, and every full round in hook mode, where the
  # `--findings-file` guards do not apply at all.
  if [[ ! -s "$findings_path" ]]; then
    if [[ "$scope_mode" == "full" ]]; then
      # An EMPTY scope first (#1485): a panel that wrote nothing here did what
      # its contract says, and the generic arms below would tell it to write
      # `[]` — advice that only leads into the post-consolidation refusal of
      # the same cause. Name the real cause, with its real remedy, up front.
      (( round_scope_empty )) && refuse_empty_story_diff
      # Branched on the wiring, because the two name DIFFERENT files. In step
      # mode the caller's own --findings-file is what was empty, and pointing
      # them at $findings_path would send them to write into the internal sink
      # — which the alias guard above then refuses, so one mistake would cost
      # two contradictory refusals.
      if (( step_mode )); then
        refuse_stale_findings "round $round is a FULL round and --findings-file is missing or empty ($findings_file) — a full round with zero blockers is the CONVERGED condition, so an absent aggregate is refused rather than read as a clean review. If the panel reported the round failed or not applicable, act on that (see §3.5 step 2); otherwise run the panel and write its aggregate to its OWN path (findings-round-${round}.json), never the dispatch sink $findings_path."
      fi
      fallback_note=""
      (( fallback_engaged )) && fallback_note=" The fallback panel development-claude-plugin:review (\$REVIEW_MODE=fallback, #2909) wrote no findings either: it is NOT APPLICABLE or unavailable, so the run stops here."
      refuse_stale_findings "round $round is a FULL round and --review-cmd produced no findings at \$REVIEW_FINDINGS ($findings_path) — a full round with zero blockers is the CONVERGED condition, so an absent aggregate is refused rather than read as a clean review. A panel that found nothing must still write [].$fallback_note"
    fi
    print -r -- '[]' > "$findings_path" || {
      print -u2 -- "resolve-story-loop: could not initialise the round $round findings sink $findings_path"; exit 1 }
  fi

  # 2. scope findings to the story's diff (#560)
  scoped="$work_dir/scoped-$round.json"
  "$DISPATCH" scope-findings --repo "$repo" --base "$base" --findings "$findings_path" > "$scoped" || {
    print -u2 -- "resolve-story-loop: scope-findings failed at round $round"; exit 1 }
  # A repo-internal work-dir's own files are loop state, never story findings —
  # the #909/#911 exclusion must hold in step mode too (final-review fix, #971).
  #
  # The EXACT list (`--status-file` / `--findings-file` / `--telemetry-file` /
  # `--carry-accounting`) is filtered here as well, not just the work-dir
  # prefix (#1435). Leaving it out
  # made this path strictly worse than before that change: the loop rewrites
  # those files every round, so a blocker raised on one is unfixable and
  # re-appears each round — driving the run to non-convergence over the loop's
  # own bookkeeping. Same fact, same three consumers, one definition.
  if [[ -n "$wd_rel" ]] || (( ${#loop_internal_files} > 0 )) || (( tdir_active )); then
    scoped_filtered="$work_dir/.scoped-filtered-$round.json"
    local internal_json="[]"
    internal_json=$(print -rl -- "${loop_internal_files[@]}" \
      | jq -Rsc 'split("\n") | map(select(length > 0))') || internal_json="[]"
    # the in-repo --telemetry-dir rule (#1226) is the same one
    # _drop_loop_internal_paths applies: a `.jsonl` DIRECTLY inside the dir
    jq -c --arg wd "$wd_rel" --argjson internal "$internal_json" \
      --argjson tdon "$tdir_active" --arg td "$tdir_rel" \
      '[ .[] | ((.file // "") | sub("^\\./"; "")) as $p
         | select( (($wd != "") and ($p | startswith($wd)))
                   or (($internal | index($p)) != null)
                   or (($tdon == 1) and ($p | startswith($td))
                       and ($p[($td | length):] | test("^[^/]+\\.jsonl$")))
                   | not ) ]' \
      "$scoped" > "$scoped_filtered" || {
      print -u2 -- "resolve-story-loop: work-dir scope filter failed at round $round"; exit 1 }
    mv -- "$scoped_filtered" "$scoped" || {
    print -u2 -- "resolve-story-loop: could not write back the work-dir-filtered scope at round $round"; exit 1 }
  fi

  # 3. consolidate (#561), carrying the previous round for non-convergence
  changelist="$work_dir/changelist-$round.json"
  # built as an array so the optional flags compose without a branch per pair
  consolidate_args=( --findings "$scoped" --round "$round" )
  [[ -n "$prev_changelist" ]] && consolidate_args+=( --prev "$prev_changelist" )
  # this round's risk assessment (#1921) — this invocation's round only, since
  # step mode runs one round per invocation and each round is assessed afresh
  [[ -n "$risk" ]] && consolidate_args+=( --risk "$risk" )
  # an EXTENSION round (#2577) — past the run's original --max-rounds as the
  # grant ledger records it (_is_extension_round, the same test the up-front
  # --risk validation uses). The #1434 closing sweep of a run with no grant is
  # past the ceiling too, but it has no ledger, so it keeps the normal bar; the
  # closing sweep of an extended run is an extension round.
  _is_extension_round "$round" && consolidate_args+=( --extension )
  # the PREVIOUS round's fix-touched set (#1435), so each blocker is stamped with
  # where it came from. `-f` not `-s`: an empty set is a real answer (every
  # blocker is then a `new_defect`), and an ABSENT one means the capture could
  # not run — so the flag is omitted and NO item is stamped, which is exactly how
  # every downstream reader tells "no fix-touched information" from "the fix pass
  # touched nothing".
  [[ -f "$work_dir/fix-touched-$(( round - 1 )).txt" ]] && \
    consolidate_args+=( --fix-touched "$work_dir/fix-touched-$(( round - 1 )).txt" )
  # the run's settled parks (#3560): every parked item a human answer settled,
  # from the fix verdicts of the rounds before this one. An unreadable verdict
  # set costs the match, never the round: its parks then count as before.
  rm -f -- "$work_dir/settled-parks.json" 2>/dev/null
  local -a fv_files=( "$work_dir"/verdict-<->-fix.json(N) )
  if (( ${#fv_files} > 0 )); then
    jq -cs --argjson r "$round" '
      [ .[] | select(type == "object" and (.round | type) == "number" and .round < $r)
        | (.parked // [])[]
        | select(type == "object" and (.settled_by | type) == "string" and (.file | type) == "string"
                 and (.dimension | type) == "string" and (.title | type) == "string"
                 and (.issue | type) == "number")
        | {file, dimension, title, issue, settled_by} ]' -- "${fv_files[@]}" \
      > "$work_dir/settled-parks.json" 2>/dev/null || {
      rm -f -- "$work_dir/settled-parks.json" 2>/dev/null
      print -u2 -- "resolve-story-loop: could not read the fix verdicts in $work_dir for round $round's settled parks — a re-raise of one counts as a blocker (#3560)" }
  fi
  [[ -s "$work_dir/settled-parks.json" ]] && [[ "$(jq 'length' -- "$work_dir/settled-parks.json" 2>/dev/null)" != 0 ]] && \
    consolidate_args+=( --settled-parks "$work_dir/settled-parks.json" )
  # the checkout's acceptance seal (#3835): a finding on a sealed test is
  # disputed, never fixed, so it leaves the blockers for `sealed_findings[]`.
  # Only in an adopted repo, where the dispute procedure runs: --base carries
  # the manifest too. A branch that adds the first manifest, and a checkout
  # with none, pass nothing and consolidate as before.
  [[ -f "$repo/tests/acceptance/SEALED.json" ]] && \
    "${GIT_TREE_ID_BIN:-git}" -C "$repo" cat-file -e "${base}:tests/acceptance/SEALED.json" 2>/dev/null && \
    consolidate_args+=( --sealed-manifest "$repo/tests/acceptance/SEALED.json" )
  # the closing-sweep limit (#3616): the closing full sweep only, and only with
  # the changed lines post-rung-guidance.zsh wrote for it at rung 2, computed
  # against the tree this round reviewed. Any other round, or a list computed
  # for another tree, passes nothing, so every finding blocks as before.
  local sweep_lines="$work_dir/closing-sweep-lines-$round.json"
  if (( is_closing_sweep )) && [[ -s "$sweep_lines" ]]; then
    if [[ "$(jq -r '.to // empty' -- "$sweep_lines" 2>/dev/null)" == "$cur_tree" ]]; then
      consolidate_args+=( --closing-sweep-lines "$sweep_lines" )
    else
      print -u2 -- "resolve-story-loop: $sweep_lines lists the lines changed up to another tree than round $round's; its findings block as before (#3616)"
    fi
  fi
  # --- the cadence guard fires HERE (#1435 §10) -----------------------------
  # Last moment before the findings become a changelist. Compare the tree this
  # round's plan was built against with the tree as it stands now: if they
  # differ, something rewrote the repo between the panel being scoped and its
  # findings being consumed, and those findings describe a tree that no longer
  # exists.
  #
  # A REFUSAL, never a repair. The loop cannot know which of the two trees the
  # reviewers actually read, so it cannot pick one — and a `class` stamp
  # computed from the wrong one is exactly the false audit record this guard
  # exists to prevent. `--gate-attest` is a different question ("may I skip
  # the duplicate test run"), so it neither causes nor suppresses this.
  _cadence_check "$round" stamp
  "$CONSOLIDATE" "${consolidate_args[@]}" > "$changelist" || {
    print -u2 -- "resolve-story-loop: consolidate failed at round $round"; exit 1 }
  final_changelist="$changelist"
  # 3a. a FULL round over an EMPTY story diff is never a clean review (#1485).
  # Zero blockers on a full round is the CONVERGED condition, and #1434 closed
  # the half where the panel wrote NO findings file. This is the other half: a
  # caller that writes an actual `[]` for a round whose scope is empty. Its `[]`
  # means "saw nothing", not "found nothing", and nothing downstream tests the
  # scope — the panels' own "empty scope on a full round: report it and write no
  # findings file" contract was the only thing keeping it from converging.
  # Two shapes reach it: the implementation produced no diff at all, or every
  # change sits inside a repo-internal --work-dir (or another loop-owned file)
  # and the filter strips it. (A panel that honoured that contract and wrote
  # NOTHING is refused earlier, with the same wording, by the missing-file arm.)
  #
  # Keyed on `blocking == 0`, exactly the condition it would otherwise converge
  # on, and fired HERE — after consolidation, before the carry accounting and
  # every accumulator write — so a refused round leaves history, changelists and
  # the carry chain as the previous round left them, like the CARRY-UNACCOUNTED
  # arm below. Not a re-run-the-panel case: a re-invocation plans the same empty
  # scope. The remedy is implementation — or, when none is needed, stopping.
  if [[ "$scope_mode" == "full" ]] && (( round_scope_empty )); then
    blocking=$(jq '.summary.blocking' -- "$changelist") || {
      print -u2 -- "resolve-story-loop: could not read summary.blocking at round $round"; exit 1 }
    [[ "$blocking" == <-> ]] || {
      print -u2 -- "resolve-story-loop: non-numeric summary.blocking at round $round ($changelist): ${blocking:-<empty>}"; exit 1 }
    (( blocking == 0 )) && refuse_empty_story_diff
  fi
  # 3b. carry accounting (#1583) — BEFORE the accumulators and the next carry
  # are written, so a refused round leaves both exactly as the previous round
  # left them (see _carry_account for the ordering argument).
  _carry_account "$round"
  # CHECKED, because the accumulators ARE the resume state. A failed or partial
  # write leaves changelists BEHIND history, and the --resume repair only knows
  # how to fix the other direction (exactly one line AHEAD, the kill-window
  # orphan) — this skew falls to "corrupt work-dir" with no recovery but
  # discarding every prior round. Aborting here instead leaves the two equal, so
  # the round simply re-runs.
  # the round's scope (#3560): --fix-verdict ends a round by it, in a later
  # invocation that has no plan of its own for that round
  print -r -- "$scope_mode" > "$work_dir/scope-mode-$round.txt" 2>/dev/null || \
    print -u2 -- "resolve-story-loop: could not record round $round's scope in $work_dir/scope-mode-$round.txt — --fix-verdict will refuse that round (#3560)"
  cat -- "$changelist" >> "$changelists_file" || {   # one compact line per round (for the dossier, #563)
    print -u2 -- "resolve-story-loop: could not append the round $round changelist to $changelists_file"; exit 1 }

  # Write the NEXT round's fix-verification carry HERE, not at that round's
  # start (#1434 review). In step mode the next round's panel runs between
  # invocations, so a file created at the start of the next invocation would be
  # written after the reviewers who are meant to read it have already finished —
  # the carry would be contracted, passed to `plan`, and inert. Writing it now
  # means it is on disk before the session spawns that panel.
  jq -c '.blocking // []' -- "$changelist" > "$work_dir/verify-$(( round + 1 )).json" || {
    print -u2 -- "resolve-story-loop: could not write the round $(( round + 1 )) fix-verification carry"; exit 1 }

  blocking=$(jq '.summary.blocking' "$changelist")
  conflict=$(jq 'if ((.escalation_reasons // []) | index("unresolved_conflict")) then 1 else 0 end' "$changelist")
  nonconv=$(jq 'if .non_converging then 1 else 0 end' "$changelist")
  nconf=$(jq '.summary.conflicts' "$changelist")
  # false_trips (#983): proximity matches identity cleared as genuinely different —
  # recorded per round so telemetry/history show the auto-continue, but they NEVER
  # drive an escalation (that is $nonconv, which the consolidator already excludes
  # them from).
  ftrips=$(jq '.summary.false_trips // 0' "$changelist")
  # The convergence guard (#2926): a full round with zero blockers is
  # CONVERGED, and CONVERGED opens the PR, so the whole suite must be green on
  # this tree first. When only a selected gate proved it, run --test-cmd — the
  # FULL gate — here, before the history line, so a green run's record is this
  # round's gate. A red one is not an ERROR: the selection missed a failing
  # test, which is a fix like any other, so the round awaits it (below) instead
  # of converging.
  if (( gate_selected_only && blocking == 0 )) && [[ "$scope_mode" == "full" ]]; then
    print -u2 -- "resolve-story-loop: round $round found no blockers, but only a SELECTED gate proved this tree — running --test-cmd (the whole suite) before it can converge (#2926)"
    if _run_test_cmd "$round"; then
      rm -f -- "$work_dir/.selected-attest" 2>/dev/null
      { print -r -- "**Gate (round $round):** the whole suite ran green before convergence — the round's gate had only selected (#2926)" \
          >> "$work_dir/progress.md" ; } 2>/dev/null || true
    else
      selected_gate_red=1
      print -u2 -- "resolve-story-loop: --test-cmd red on round $round's tree — the selected gate missed a failing test; the round does not converge (#2926)"
      # remember the selected id, so a bare re-pass of it into the queued
      # closing sweep runs the full gate (the backstop above, #1973)
      local red_tree="${gate_attest#selected:}"
      if [[ -z "$red_tree" ]]; then
        red_tree=$(_tree_id "$repo" 2>/dev/null) || red_tree=""
      fi
      if [[ -n "$red_tree" ]]; then
        print -r -- "$red_tree" 2>/dev/null >| "$work_dir/.selected-attest" || \
          print -u2 -- "resolve-story-loop: could not record the selected attestation in $work_dir/.selected-attest — a bare re-pass of it into the closing sweep would not be caught (#1973)"
      fi
    fi
  fi
  # the gate that preceded this round (#1973): its record, or null. A record
  # that is not a JSON object reads as null, so it can never cost the history
  # line.
  gate_rec='null'
  if [[ -s "$work_dir/gate-$round.json" ]]; then
    gate_rec=$(jq -ce 'if type == "object" then . else null end' -- "$work_dir/gate-$round.json" 2>/dev/null) || gate_rec='null'
    [[ -n "$gate_rec" ]] || gate_rec='null'
  fi
  # skipped_dimensions (#2009): what the plan let this round's panel leave out,
  # minus every dimension its carry forced back in (*Carry-driven dispatch
  # (#2008)*: a dimension holding a carried entry runs whatever the plan says).
  # `[]` when nothing was skipped. Like `gate`, it is telemetry and never costs
  # the history line: an unreadable skippable file or carry reads as `[]`.
  skipped_rec='[]'
  if [[ -f "$work_dir/skippable-$round.json" && -s "$work_dir/skippable-$round.json" ]]; then
    carry_dims='[]'
    if [[ -n "$fix_verification" && -s "$fix_verification" ]]; then
      carry_dims=$(jq -c '[ .[]? | .dimension? // empty ] | unique' -- "$fix_verification" 2>/dev/null) || carry_dims='[]'
      [[ -n "$carry_dims" ]] || carry_dims='[]'
    fi
    skipped_rec=$(jq -ce --argjson carried "$carry_dims" \
      'if type == "array" then [ .[] | select(. as $d | any($carried[]; . == $d) | not) ] else empty end' \
      -- "$work_dir/skippable-$round.json" 2>/dev/null) || skipped_rec='[]'
    [[ -n "$skipped_rec" ]] || skipped_rec='[]'
  fi
  # skip_reasons (#3311): the plan's dimension_reasons for this round, as the
  # plan wrote them — the plan already names a carried dimension `carried` on a
  # delta round, and every dimension `full` on a full one. `{}` when the plan
  # named none; an unreadable file reads as `{}`, never a lost line.
  reasons_rec='{}'
  if [[ -s "$work_dir/skip-reasons-$round.json" ]]; then
    reasons_rec=$(jq -ce 'if type == "object" then . else empty end' \
      -- "$work_dir/skip-reasons-$round.json" 2>/dev/null) || reasons_rec='{}'
    [[ -n "$reasons_rec" ]] || reasons_rec='{}'
  fi
  # step_wall_s (#2197): telemetry like `gate`, so _step_wall_rec never fails —
  # and a capture that somehow comes back empty is all-null, never a lost line.
  step_rec=$(_step_wall_rec "$round" "$hook_panel_s" "$hook_fix_s")
  [[ -n "$step_rec" ]] || step_rec='{"panel":null,"decide":null,"risk":null,"fix":null}'
  hook_panel_s="" hook_fix_s=""
  jq -c --argjson r "$round" --argjson b "$blocking" --argjson c "$nconf" --argjson nc "$nonconv" \
     --argjson ft "$ftrips" --argjson g "$gate_rec" --argjson sk "$skipped_rec" \
     --argjson sw "$step_rec" --argjson sr "$reasons_rec" \
     '{round:$r, blocking:$b, conflicts:$c, non_converging:($nc==1), false_trips:$ft,
       gate:$g, skipped_dimensions:$sk, skip_reasons:$sr, step_wall_s:$sw}' <<< '{}' >> "$history_file" || {
    print -u2 -- "resolve-story-loop: could not append the round $round history line to $history_file"; exit 1 }

  # 4. decide the round's fate. In step mode a survivable round (blockers,
  # budget left) exits AWAITING_FIX (20): the fix pass is the driving session's
  # job, in-session, before it re-invokes with --resume (#971).
  # #1434: CONVERGED is declarable only on a FULL round. A delta round that
  # reaches zero blockers has proved nothing about the story as a whole — only
  # about the slice it looked at — so it promotes the NEXT round to a closing
  # full sweep instead of ending the run. That sweep is the safety net against
  # the one thing delta scoping could hide: a defect that exists only in the
  # interaction between rounds.
  skip_fix=0
  pft_continued_round=0
  if (( blocking == 0 )); then
    if [[ "$scope_mode" == "full" ]] && (( selected_gate_red )); then
      # #2926: the whole suite is red on a tree only a selected gate proved —
      # the fix pass makes it green, and the next round reviews that fix; with
      # no round left to review it, the budget is spent. The next round is the
      # closing full sweep — a full gate and a full-scope panel — so a no-edit
      # re-run of a flaky red, which leaves the tree unmoved, converges there
      # instead of reaching the empty-delta refusal. No marker on the last
      # round: there it would sit past the ceiling, and the next --resume would
      # adopt it as a one-round grant, turning BUDGET_EXHAUSTED into a round
      # nobody granted.
      if (( round == effective_max )); then loop_status="BUDGET_EXHAUSTED"
      else
        _promote_closing_sweep "$round" || exit 1
        loop_status="AWAITING_FIX"
      fi
    elif [[ "$scope_mode" == "full" ]]; then
      loop_status="CONVERGED"
    else
      _promote_closing_sweep "$round" || exit 1
      # nothing to fix — the round found no blockers; the next round only
      # re-reviews, at full scope
      skip_fix=1
      (( step_mode )) && loop_status="AWAITING_FIX"
    fi
  elif (( conflict == 1 )); then loop_status="ESCALATE_CONFLICT"
  # The two rungs below END the run, and nothing replaces either ending: #2580
  # retired the residue rung (#1435) that once turned a zero-CRITICAL window on a
  # full sweep into CONVERGED_WITH_RESIDUE (14), and with it the delta-round
  # promotion of the closing sweep that rung needed. A residue-shaped round ends
  # 12 or 13 here like any other; what happens next is the automatic grant
  # (#2576) or the clean stop (#2579) unattended, and the interactive extension
  # attended — never a PR.
  elif (( nonconv == 1 )); then
    if _pft_auto_continue "$round" "$changelist"; then
      # #1498: every carried match of this round is a POSSIBLE false trip, none
      # is Critical, the round is below the ceiling, and no identity has
      # continued before — so take the round this run already had rather than
      # spend a human's attention confirming what the assessment just reported.
      # An auto-continue is not a grant — nothing here touches effective_max,
      # max_rounds or closing_sweep_granted — so the round falls through exactly
      # as an ordinary continuing round does: empty loop_status in hook mode
      # (the fix hook runs, then the next round), AWAITING_FIX in step mode.
      pft_continued_round=1
      (( step_mode )) && loop_status="AWAITING_FIX"
    else
      loop_status="ESCALATE_NO_CONVERGENCE"
    fi
  elif (( round == effective_max )); then loop_status="BUDGET_EXHAUSTED"
  elif (( step_mode )); then loop_status="AWAITING_FIX"
  fi
  case "$loop_status" in
    CONVERGED) verdict="converged" ;;
    ESCALATE_CONFLICT) verdict="escalating (unresolved conflict)" ;;
    ESCALATE_NO_CONVERGENCE) verdict="escalating (non-converging blocker)" ;;
    BUDGET_EXHAUSTED) verdict="budget exhausted" ;;
    AWAITING_FIX)
      if (( skip_fix )); then
        verdict="no blockers in the delta — round $closing_sweep_round is the closing full sweep; apply no fix, just --resume"
      elif (( selected_gate_red )); then
        verdict="no blockers, but the whole suite is red on a tree only a selected gate proved (#2926) — make the gate green in-session, then --resume"
      elif (( pft_continued_round )); then
        verdict="every non-convergence match is a possible false trip and none has continued before — auto-continued once, no grant consumed (#1498); apply blockers in-session, then --resume"
      else
        verdict="awaiting fix — apply blockers in-session, then --resume"
      fi ;;
    *) if (( skip_fix )); then
         verdict="no blockers in the delta — promoting round $closing_sweep_round to the closing full sweep"
       elif (( pft_continued_round )); then
         verdict="every non-convergence match is a possible false trip and none has continued before — auto-continued once, no grant consumed (#1498); fix pass (in-loop), continuing"
       else
         verdict="fix pass (in-loop), continuing"
       fi ;;
  esac
  append_progress_round "$changelist" "$round" "$verdict" "$prev_changelist" "$pft_continued_round"
  round_consolidated=1
  # STEP MODE's half of the fix-touched capture (#1435) — the SNAPSHOT. The fix
  # pass happens BETWEEN invocations, where this script never observes it, so the
  # pair is split: stamp the pre-fix identity here, diff against it at --resume
  # start (beside the --gate-attest comparison, which reads the same kind of
  # identity for the same reason). Taken after the round's own writes, so a
  # repo-internal --work-dir cannot charge the loop's bookkeeping to the session's
  # fix pass. Written on EVERY AWAITING_FIX, including a zero-blocker delta round
  # that promotes the closing sweep and applies no fix at all: the resulting
  # empty set is the honest answer there ("no fix ran, so every blocker the sweep
  # raises is a `new_defect`").
  # ...and on every GRANTABLE ESCALATING terminal too, not only AWAITING_FIX. An
  # interactive run can be GRANTED more rounds there, and the interactive
  # extension's step 5 (`reference/interactive/extension-grant.md`) requires a
  # fix pass BEFORE the resume — so a fix pass really does follow those exits,
  # and without a stamp its touched set is unrecoverable. The visible cost of
  # omitting it is that the round after a grant carries no `class` at all: no
  # `by_class` and no progress row — i.e. the histogram #1435 adds
  # for the grant decision goes dark exactly one round after a grant was spent,
  # which is when it is most wanted. (Observed on this story's own round 3.)
  # A run that stops instead simply leaves an unused stamp behind, which the next
  # fresh run clears — so the cost of listing one terminal too many is nil, and
  # the cost of listing one too few is a silently classless round.
  #
  # ESCALATE_CONFLICT is in the list for the same reason as the other two: the
  # interactive extension covers it, a human picks the winner, and a fix pass
  # follows the grant. ESCALATE_AMBIGUOUS is NOT — `emit_ambiguous` exits before
  # the round produces any findings to classify, so there is nothing for a stamp
  # to serve.
  if [[ "$loop_status" == "AWAITING_FIX" || "$loop_status" == "ESCALATE_NO_CONVERGENCE" \
        || "$loop_status" == "BUDGET_EXHAUSTED" || "$loop_status" == "ESCALATE_CONFLICT" ]]; then
    fix_base_tree=$(_tree_id "$repo" 2>/dev/null) || fix_base_tree=""
    if [[ -n "$fix_base_tree" ]]; then
      print -r -- "$fix_base_tree" > "$work_dir/fix-base-$round.txt" || \
        print -u2 -- "resolve-story-loop: could not persist the round $round pre-fix tree identity to $work_dir/fix-base-$round.txt — next round's blockers will carry no class (#1435; no verdict reads the set)"
    else
      print -u2 -- "resolve-story-loop: could not compute the round $round pre-fix tree identity — next round's blockers will carry no class (#1435; no verdict reads the set)"
    fi
  fi
  if [[ -n "$loop_status" ]]; then break; fi
  # a zero-blocker delta round has nothing for the fix hook; advancing straight
  # to the closing sweep is the whole point (hook mode)
  if (( skip_fix )); then
    # ...but record the fix-touched fact FIRST (#1435). No fix pass ran, so the
    # honest answer is an EMPTY set, and step mode already produces exactly that
    # (its AWAITING_FIX snapshot diffs against an unmoved tree at the next
    # --resume). Falling through without writing one would make hook mode omit
    # `--fix-touched` on the closing sweep and stamp NO class at all, so the two
    # wirings would disagree about the same state — and hook mode is the seam the
    # bats suite drives, i.e. the one that would stop being able to exercise what
    # production does.
    : > "$work_dir/fix-touched-$round.txt" || \
      print -u2 -- "resolve-story-loop: could not record the empty round $round fix-touched set (#1435); the closing sweep's blockers will carry no class"
    prev_changelist="$changelist"
    (( round++ ))
    continue
  fi

  # 5. fix pass — blockers only (Low suggestions never loop)
  blockers="$work_dir/blockers-$round.json"
  jq -c '{round, blocking, conflicts}' -- "$changelist" > "$blockers" || {
    print -u2 -- "resolve-story-loop: could not build the round $round blockers slice at $blockers"; exit 1 }
  # HOOK MODE's half of the fix-touched capture (#1435): the identity is taken
  # here, immediately before the hook, NOT reused from `tree-$round.txt`. The
  # round has written its changelist, history line and progress block since that
  # snapshot, and a repo-internal --work-dir puts all three inside the tree — so
  # the round's own bookkeeping would otherwise be attributed to the fix pass.
  # A failed identity is not fatal: it only costs the next round's `class`
  # stamps, and _capture_fix_touched says so on stderr.
  fix_base_tree=$(_tree_id "$repo" 2>/dev/null) || fix_base_tree=""
  step_t0=$(date +%s 2>/dev/null) || step_t0=""
  ( export REVIEW_ROUND="$round" REVIEW_REPO="$repo" \
           REVIEW_CHANGELIST="$changelist" REVIEW_BLOCKERS="$blockers"; eval "$fix_cmd" ) || {
    print -u2 -- "resolve-story-loop: --fix-cmd failed at round $round"; exit 1 }
  # the fix pass precedes the next round, so its time is that round's (#2197)
  hook_fix_s=""
  [[ "$step_t0" == <-> ]] && hook_fix_s=$(( $(date +%s 2>/dev/null || print -r -- "$step_t0") - step_t0 ))
  _capture_fix_touched "$fix_base_tree" "$round" || true

  # 6. re-run the gate (optional); red after a fix is an operational abort. It
  # precedes the NEXT round, so its record is that round's (#1973) — and hook
  # mode never selects: --test-cmd is the full gate here as everywhere.
  if [[ -n "$test_cmd" ]]; then
    _run_test_cmd "$(( round + 1 ))" || {
      print -u2 -- "resolve-story-loop: --test-cmd red after fix in round $round"
      emit_and_exit "ERROR" "$round" 1 "$repo_type" "$review_skill" "$final_changelist" "$history_file" "$changelists_file" }
  fi

  prev_changelist="$changelist"
  (( round++ ))
done

local code=1
case "$loop_status" in
  CONVERGED) code=0 ;;
  # 14 is RETIRED (#2580), never reused: it was CONVERGED_WITH_RESIDUE (#1435),
  # and a caller or an old record reading 14 must still mean only that.
  AWAITING_FIX) code=20 ;;
  ESCALATE_CONFLICT) code=11 ;;
  ESCALATE_NO_CONVERGENCE) code=12 ;;
  BUDGET_EXHAUSTED) code=13 ;;
  *) code=1 ;;
esac
emit_and_exit "$loop_status" "$round" "$code" "$repo_type" "$review_skill" "$final_changelist" "$history_file" "$changelists_file"
