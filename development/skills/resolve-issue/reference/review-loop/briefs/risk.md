<!-- Shard of reference/review-loop.md (#2055), read in its index's order:
     the risk subagent brief. -->

#### Risk subagent brief

The risk subagent makes one round's risk assessment in place of the conductor.
This brief states what it does and what the conductor does around it; the
assessment itself — what is eligible, how `p` and `impact` are judged, the
`risk-<R>.json` shape — is *The risk pass*
(`<skill-base-dir>/reference/review-loop/risk-pass.md`) and `reference/residue/risk-threshold.md` §
*1. Assess every residual blocker*, and is restated by neither. The conductor
dispatches `subagent_type: round-risk`, in the foreground
(`run_in_background: false`), one fresh subagent per job; the risk subagent
dispatches nothing.

**The conductor, before the dispatch.**

- **Threshold.** Read `corner_case_risk_threshold` and take one of its three
  states, as *The risk pass* says. **Off** or **ignored**, or **hook mode**:
  dispatch no risk subagent and pass no `--risk`; ignored keeps its narration
  line and PR Summary note. In step mode, an extension round (#2577) is the
  exception: dispatch it there whatever this threshold says, as *The risk pass*
  defines that round. **On**, in step mode: dispatch it every round, the
  closing sweep included.
- **Sequencing.**
  1. Dispatch the risk subagent only after reading an `ok` decide verdict for
     the round's latest decide dispatch.
  2. Pass `--risk` only with the `risk_file` of an `ok` risk verdict whose
     dispatch came after that decide verdict.
  3. Whenever the aggregate changes after a risk dispatch — a fresh decide
     dispatch (the CADENCE sequence) or a carry recovery's merge — re-dispatch
     the risk subagent before the next invocation that passes `--risk`.
- **The handoff.** Write `handoff-<R>-risk.json` with `round-handoff.zsh
  write-handoff`: `aggregate_findings_file` the file the round passes as
  `--findings-file` (*Risk pass, then consolidation* above),
  `worktree_root` as *What the conductor puts in a handoff* says for every kind,
  and `tree_id` the round's `T`.
- **Clear before every risk dispatch.** Delete `<work-dir>/verdict-<R>-risk.json`
  and `<work-dir>/risk-<R>.json`. A delete that fails is report-and-stop.

**The risk subagent.** Read your handoff with `round-handoff.zsh read-handoff
--file <the handoff path your prompt names>`; the scripts are under
`<skill-base-dir>/scripts/`. Then:

1. **Confirm `worktree_root`**: `git -C <worktree_root> rev-parse
   --show-toplevel` must print that path. If it does not, write no risk file,
   and write a `failed` / `wrong-worktree-root` verdict with `round-handoff.zsh
   write-verdict`, carrying `risk_file` and `assessed_count` both `null`.
2. **Assess** every `CRITICAL` and `WARNING` finding in
   `aggregate_findings_file` as *The risk pass* says: afresh, never copied from
   an earlier round, with `p`, `impact` and both rationales.
3. **Write `<work-dir>/risk-<R>.json` once, atomically**, in the #1920 shape —
   the identity verbatim, a digit-string `line` as the number it spells, `[]`
   when nothing is eligible — to a temporary file in the work-dir, then `mv` it
   into place.
4. **Write a `risk` verdict** with `round-handoff.zsh write-verdict --work-dir
   <work_dir>`: `ok` with `cause: null`, `risk_file` = `<work-dir>/risk-<R>.json`
   and `assessed_count` the number of entries in it. Then return the outcome
   document below as the whole of your result.

When you cannot read or parse the aggregate, or cannot assess an eligible
finding, write no risk file and return `failed` / `assessment-failed`. A
`failed` verdict carries `risk_file` and `assessed_count` both `null`. The risk
subagent edits no repository file, and never commits, pushes or runs the gate.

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
`recommendation`. Its `status` is `verdict_written`, with `verdict_file` the path
`write-verdict` printed, once `write-verdict` exits 0, `failed` verdicts
included. When reading the handoff or `write-verdict` fails, you write no verdict: its
`status` is `no_verdict` and its `verdict_file` is null, written to the
handoff's `work_dir`, or, when the handoff could not be read, to the directory
your handoff path names. Its `notices` is an empty array.

**The conductor, after the verdict.**

- **Passing it on.** On an `ok` risk verdict, pass the verdict's `risk_file` as
  `--risk` unopened, and the handoff's `aggregate_findings_file` as
  `--findings-file`. Open neither file. Narrate from `assessed_count`, the
  `risk-<R>.json` path, the status JSON and the progress block; demotions show
  in the progress block.
- **Not-ok and stall.** A risk verdict that validates but is not `ok` is
  report-and-stop. The stall retry above applies unchanged: one fresh
  re-dispatch on a `read-verdict` exit 3, then report-and-stop. Never fall back
  to threshold off, and never invoke the loop without `--risk` while the
  threshold is on.
- **A loop exit 2 naming `--risk`** — a malformed risk file, which writes no
  status JSON: make one fresh risk dispatch whose prompt carries that stderr
  line verbatim, then re-invoke the same round with the same flags. A second
  such exit 2 in the same round is report-and-stop.
