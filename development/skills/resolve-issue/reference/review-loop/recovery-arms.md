<!-- Shard of reference/review-loop.md (#2055), read in its index's order:
     the verdict recovery arms, moved verbatim out of subagents.md (#3293). -->

#### Verdict recovery arms (#1937)

This is the one statement of what the conductor does with a non-`ok` panel
verdict, and with the loop's CARRY-UNACCOUNTED, CADENCE and never-ran
refusals. Each row names an arm
that already exists; for its reasoning read that arm, which is not restated
here.

**A non-`ok` panel verdict is boundary step 3 refusing or aborting the round.**
Stop the gate with the handle step 2 recorded, then take the arm below. An arm
that resumes the round resumes at step 1, except on a no-fix round, exactly as
step 3 says. **A non-`ok` verdict from a `carry-repair` or `carry-redispatch`
panel takes no row:** its gate has already finished, so nothing is stopped or
resumed, and it is that ground's cap — report-and-stop.

**Dispatch on `cause`.** `not-applicable` and `story-diff-empty` pair with
`not_applicable`; the other nine causes pair with `failed`. A verdict whose
outcome/cause pair is off this table is report-and-stop.

| `cause` | `outcome` | arm |
|---|---|---|
| `dimension-not-run`, `render-failed` | `failed` | step 2's **FAILED** arm: relaunch the round; the same cause again is report-and-stop |
| `fix-verification-null` | `failed` | the FAILED arm's null carry: re-run the carry precondition on `verify-<R>.json`, then relaunch the round, whose panel plans with `--fix-verification`; the same cause again is report-and-stop |
| `fix-verification-unreadable` | `failed` | the FAILED arm's unreadable carry: re-run the carry precondition — an unreadable `verify-<R>.json` is report-and-stop — then relaunch the round; the same cause again is report-and-stop |
| `carry-unconfirmed` | `failed` | the **missing-confirmation** arm: relaunch the round, and "if the re-run again reports no confirmation count, report it in the conversation and stop" |
| `plan-failed` | `failed` | report-and-stop: the panel brief has already fixed and re-run a `plan` exit 2 once |
| `wrong-worktree-root` | `failed` | report-and-stop: the panel brief has already re-planned against the implementation worktree |
| `empty-excerpt` | `failed` | report-and-stop: the panel brief has already applied *An empty excerpt is not always a stop*, and a fresh panel "fails the same way" |
| `no-agent-tool` | `failed` | report-and-stop; no panel raises it since #3536, which moved reviewer dispatch to the round workflow |
| `not-applicable` | `not_applicable` | fires only when the fallback panel is NOT APPLICABLE or unavailable, or on a round that never engages it (#2909), and in either case only when no topic panel returned a findings array (#3427): the panel brief has already routed the repo-type panel's NOT APPLICABLE to the fallback wherever the round engages it. Then the **NOT APPLICABLE on a full round** arm: autonomous, stop with no commit and no PR; interactive, its three options, none taken without an explicit choice. Never coerced to `[]`, and the panel is not re-run |
| `story-diff-empty` | `not_applicable` | the **empty story diff** shape: go back to **§2 (Implement)** and take the boundary again, or, if the story needs no code change, say so and stop. The three NOT APPLICABLE options are never offered, and, per the #1485 note, neither the re-invoke arm nor the panel re-run arm is taken |

Whether a human is present is §0a's determination, read from
`scripts/resolve-session.zsh`: `attended` takes the interactive arm, `unattended`
takes the autonomous arm and never prompts.

**The never-ran arm is not a verdict.** It applies only when the conductor can
show that no panel subagent was dispatched this round — on a missing/empty
STALE_FINDINGS refusal, say. Relaunch the round. A
panel that was dispatched and returned no valid verdict is a stall, not
never-ran.

**CARRY-UNACCOUNTED.** A mid-run exit 2 on that arm takes this section. Read the
ground from the loop's refusal stderr and the status JSON's
`carry_unconfirmed[]` — loop output, never reviewer output. The #1647
tool-verdict exception applies only on the *neither confirmed nor re-raised*
ground, and only to an entry the refusal names in `carry_unconfirmed[]`: such
an entry stamped `"decided": "red"` in
`verify-<R>.json`, or one the *Decide subagent brief*'s narrow `decided-<R'>.log`
lookup finds a red for, is a tool-verdict carry — report it and its `decides:`
command and stop, dispatching nothing. It reaches no other entry and no other
ground: the three `carry-repair` grounds and an unevidenced re-raise never take
it, whatever else `verify-<R>.json` holds. Otherwise, by ground (*Carry
accounting → Recover by ground*):

- **no accounting supplied, a file of the wrong shape, a record naming no
  carried identity** → relaunch the round, whose round-mode panel stands in
  for a **`carry-repair`** panel;
- **an unevidenced re-raise, an entry neither confirmed nor re-raised** →
  relaunch the round, whose round-mode panel stands in for a
  **`carry-redispatch`** panel.

The cap is that arm's own, per ground: "If the re-run again leaves an entry
unaccounted, report it in the conversation and stop". A different ground takes
its own arm once.

**Every relaunch is `round-handoff.md`'s.** Each arm above that relaunches
the round does so as `reference/chain-steps/round-handoff.md` says for a
recovery that dispatches a panel in any mode: it deletes
`outcome-<R>-panel.json` and relaunches the round from its resume point, under
the one-retry cap that file keeps.

**The CADENCE refusal, in full.** The *Decide subagent brief*'s sequence,
unchanged: both recoveries, the panel re-run and discarding the fix, relaunch
the round as that sequence says.

**Each arm's cap is its own**, and a verdict that validates but is not `ok`
is never a stall.
