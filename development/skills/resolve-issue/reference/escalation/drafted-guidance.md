<!-- Part of reference/escalation.md, kept in its own file because escalation.md
     sits at the 20,000-byte reference cap: the drafted-guidance grant
     (#3731), which escalation.md's automatic grants point at. -->

## Drafted guidance (#3731)

**A carried blocker whose fix the reviewers drafted takes that fix as its own
guidance.** When a `BUDGET_EXHAUSTED` or `ESCALATE_NO_CONVERGENCE` exit's
verdict fails, and neither the rung-bought grant nor, on an unattended run, the
self-guided retry is taken, read the verdict's `drafted_grant` before the clean
stop and before the interactive extension. This holds in mode `attended` as in
mode `unattended`, on a direct run and on a chain step alike, and it asks no
one.

It is eligible only when every carried blocker that is not parked has a
non-empty `suggested_fix`, at least one such blocker exists, no grant ledger
line already names one of them, and the critical line is not reached. An open
or carried Critical does not bar it. A possible false trip and a parked blocker
are not carried blockers here, so a round whose carried set holds only those
refuses it as `no-carried`. `ESCALATE_CONFLICT` and `ESCALATE_AMBIGUOUS` never
read it.

On `"eligible": true`:

1. Write the verdict to `<scratch>/drafted-verdict.json`, outside the
   repository and the work-dir, and build the guidance into a file, before the
   grant's ledger line makes the verdict refuse it as `already-guided`:
   `build-escalation.zsh --status <status.json> --format drafted-guidance
   --work-dir <work-dir>`. It holds each carried blocker's `suggested_fix` and
   evidence, tagged `<!-- review-loop-guidance-source: drafted -->`.
2. Record the grant:
   `record-grant.zsh --work-dir <work-dir> --status <status.json> --add 3
   --source automatic --drafted <scratch>/drafted-verdict.json`. Its ledger
   line names the guided blockers under `drafted`, which tells it apart from a
   human grant and from every other automatic one. Its exit 3 is the critical
   line and its exit 6 (a blocker it names was already guided) a refusal: either
   way the guidance is never posted, and the run takes the path a refused
   grant takes, below.
3. On its exit 0, post the file on the issue with `gh issue comment <N>
   --body-file`, as a human's guidance is posted (step 4 in
   `reference/interactive/extension.md`). Hand the file's text to the fix pass
   as granted-round guidance, in `fix.guidance` on a chain step, apply one fix
   pass, then resume exactly as the automatic grant in `reference/escalation.md`
   does.

**Once per carried blocker.** A blocker carried again after the round that ran
under its own drafted guidance finds its key in the ledger, so the verdict
refuses the grant as `already-guided` and the run takes the path it takes
today: the interactive extension when attended, the clean stop when unattended,
and a chain step's stop up to its root. A blocker no grant guided yet can still
buy one, so a later round whose carried set is wholly new is granted again,
below the critical line.

**What it never changes.** The critical line still stops the run and still
recommends **Stop**: no drafted grant crosses it. A carried blocker with no
`suggested_fix` keeps today's path, and so do `ESCALATE_CONFLICT` and
`ESCALATE_AMBIGUOUS`. Every status the loop writes after the grant counts it
in `drafted_grants`, and the run's review-loop records carry that count.
