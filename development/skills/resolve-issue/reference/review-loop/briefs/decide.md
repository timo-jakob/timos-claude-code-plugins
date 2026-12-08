<!-- Shard of reference/review-loop.md (#2055), read in its index's order:
     the decide subagent brief. -->

#### Decide subagent brief

The decide subagent runs one round's decided pass in place of the conductor.
This brief states what the decide subagent does and what the conductor keeps
around it; the per-finding procedure — which commands run, how each verdict is
settled, the malformed shapes and the retirement rule — is *The decided pass*
(`<skill-base-dir>/reference/review-loop/decided-pass.md`), and is not restated
here. The round workflow dispatches `subagent_type: round-decide`; the
decide subagent dispatches nothing.

**The conductor, around the launch.**

- **The round workflow runs the pass.** It writes `handoff-<R>-decide.json`,
  clears what an earlier decide dispatch of the round left, dispatches the
  decide subagent and passes it nothing beyond that handoff. The conductor does
  none of it: it launches the round as
  `<skill-base-dir>/reference/chain-steps/round-handoff.md` says.
- **When it runs.** The round workflow dispatches it once the round's gate is
  judged green, or straight after the panel on a round that runs with no gate —
  the closing-sweep promotion. A findings-file recovery or a CADENCE refusal is
  a relaunch: its relaunched round dispatches it as that round's resume point
  says, over the new aggregate when the panel re-runs.
  Never on a red gate, and never on a green gate that reported a tree other than
  `T`.
- **The handoff** carries `aggregate_findings_file` from the panel verdict,
  `worktree_root` the panel handoff's, and `retired_file` =
  `<work-dir>/decides-retired.txt`.
- **The file lifecycle.** Create `decides-retired.txt` empty before round 1's
  panel dispatch, which clears any earlier run's file. The round workflow
  truncates `decided-<R>.log` and `<work-dir>/decides-ran-<R>.txt` each time it
  writes a decide handoff, a relaunch's included, so each decide subagent starts
  them empty and appends to them. An absent retired file reads as empty. None
  of these writes is a read.

**The decide subagent.** Read your handoff with `round-handoff.zsh read-handoff
--file <the handoff path your prompt names>`; the scripts are under
`<skill-base-dir>/scripts/`. Then:

1. **Confirm `worktree_root`**: `git -C <worktree_root> rev-parse
   --show-toplevel` must print that path. If it does not, run nothing, edit
   nothing, and return `failed` / `wrong-worktree-root`.
2. **Settle every retired command as retired, without running it**, before
   anything runs: each command listed in `retired_file` is settled like an
   unrunnable one — step 5, `"decided": "green"`, logged as a writing command —
   including a finding a decide pass already decided.
3. **Run the decided pass** over `aggregate_findings_file`, as *The decided
   pass* specifies, in `worktree_root`. Step 2's findings are already settled:
   never run a command `retired_file` lists. Run every command in the foreground
   and wait for it; a `decides:` command that names the gate script is a
   decided-pass command, not the round's gate, which has already returned.
4. **Append** each finding's entry to `<work-dir>/decided-<R>.log`, and each
   distinct command you ran to `<work-dir>/decides-ran-<R>.txt`, one per line.
5. **Write the aggregate once, atomically**, after every verdict is in: write
   the whole edited aggregate to a temporary file in the work-dir and `mv` it
   over `aggregate_findings_file`, so a re-dispatch never meets a partly edited
   aggregate.
6. **Write a `decide` verdict** with `round-handoff.zsh write-verdict --work-dir
   <work_dir>`: `ok` with `cause: null` and only `decided_red`, `decided_green`
   and `malformed` (the counts of findings this pass stamped `red`, stamped
   `green`, and named malformed) and `ran_commands_file` =
   `<work-dir>/decides-ran-<R>.txt`; or, from step 1, `failed` /
   `wrong-worktree-root` with `decided_red`, `decided_green`, `malformed` and
   `ran_commands_file` all `null`. Then return the outcome document below as
   the whole of your result.

**Any other failure writes no verdict.** If reading the handoff, reading
`retired_file` or the aggregate, an append, or the aggregate write or `mv` of
this brief's step 5 fails, write no verdict and return that you failed: the
round is relaunched as *Non-ok and stall* below says. Never write `ok` unless
that `mv` succeeded.

**The outcome document (#3443).** Once your verdict is written as above,
write your `round-outcome/v1` document (ARCHITECTURE.md, *Round outcome
contract*) with `round-outcome.zsh write --work-dir <work_dir>`, and return the
same JSON object as the whole of your result. When that write rejects the
object (exit 3), correct it from the `round-outcome:` reason and re-run it
once; if it fails again, or exits 1, return the object as it stands: never
write the outcome file yourself, and never change your verdict for it. You
never put a question to a human. An entry of the JSON array
`<work_dir>/decisions-asked.json`, when that file exists, is the human's answer
to the question it names: follow its `choice`, and never record that question
again as an open decision. Record an open decision only where you would
otherwise have had to guess a human's answer, and still finish every item the
decision does not block: an open decision is never an occasion to stop, and it
never replaces or changes your verdict. How an open decision is asked and
answered is `<skill-base-dir>/reference/chain-steps/round-handoff.md`'s; this
brief does not restate it. Do what an open decision blocks too, by its
`recommendation`. Its `notices` is an empty array. Where *Any other failure
writes no verdict* ends the pass, or `write-verdict` fails, you return that you failed by this document: its
`status` is `no_verdict` and its `verdict_file` is null, written to the
handoff's `work_dir`, or, when the handoff could not be read, to the directory
your handoff path names. Otherwise its `status` is `verdict_written`, with
`verdict_file` the path `write-verdict` printed.

**The conductor, from the round result.**

- **Risk pass, then consolidation.** The round workflow runs the risk pass
  only after an `ok` decide verdict, then passes the panel verdict's
  `aggregate_findings_file` to the loop as `--findings-file`. The conductor
  opens neither the aggregate, `decides-ran-<R>.txt` nor `decides-retired.txt`.
- **Narration.** Report the verdict's `decided_red`, `decided_green` and
  `malformed` counts and the `decided-<R>.log` path. Findings are named in
  `decided-<R>.log` only.
- **Non-ok and stall.** A decide verdict that is not `ok` is report-and-stop,
  with no consolidation. A stalled decide pass is never re-dispatched: its
  round is relaunched once from its resume point, as
  `<skill-base-dir>/reference/chain-steps/round-handoff.md` says, then
  report-and-stop.
- **A CADENCE refusal right after a decide pass** is a relaunch, in this order:
  1. append `decides-ran-<R>.txt` to `decides-retired.txt` without reading it;
  2. delete `outcome-<R>-decide.json`, so the relaunch resumes at decide and
     re-settles the retired commands over the same aggregate. On the panel
     re-run arm, delete `outcome-<R>-panel.json` too; the new aggregate then
     gets its own decide pass;
  3. relaunch as `<skill-base-dir>/reference/chain-steps/round-handoff.md`
     says.
- **A CARRY-UNACCOUNTED refusal on the *neither confirmed nor re-raised* ground
  naming a tool-verdict carry** (*The decided pass*'s KNOWN LIMITATION;
  *Verdict recovery arms*). To report the entry and its `decides:` command, the
  conductor may look up only the `decided-<R'>.log` entries matching a
  `carry_unconfirmed[]` identity's `file` and `dimension`, reading only their
  `decides:` command and exit status. That lookup happens only on that
  report-and-stop path, and it counts as work-dir state.
