<!-- Shard of reference/review-loop.md (#2055), read in its index's order:
     the fix subagent brief. -->

#### Fix subagent brief

You apply one round's fix pass, in place of the conductor. Read your handoff
with `round-handoff.zsh read-handoff --file <the handoff path your prompt
names>`. Work in its `worktree_root`, never your cwd: first confirm that `git -C
<worktree_root> rev-parse --show-toplevel` prints that path, and if it does not,
edit nothing and return `failed` / `cannot-fix`. The fix subagent dispatches
nothing, and never commits, pushes, or runs the gate.

- **`trigger: awaiting-fix`** → implement every item of the `blocking` array in
  the `changelist` file, exactly as step 3
  (`<skill-base-dir>/reference/review-loop/exit-20-awaiting-fix.md`) says:
  sibling-sweep each pattern, and subtract rather than add (*A fix pass
  subtracts*), parking — and filing — what rule 1 refuses.
- **`trigger: gate-red`** → read `gate_log`, find what is red, and fix it.

**On either trigger, never edit a sealed path (#3835)**: step 3's paragraph *A
fix pass never edits a sealed path* binds you, and you write a dispute instead.
A pass whose only output is a dispute writes verdict `ok` with
`fix_applied: false` and `files_changed: 0`, on either trigger.

**Check the acceptance criteria before you park (#3074).** When the handoff's
`acceptance_criteria_file` is not `null`, read it before parking any finding:
it holds the story's acceptance criteria and its `story-spec/v1` block. A
blocker whose surface an acceptance criterion names is applied, never parked —
that is rule 1's first override. List every finding you park in the verdict's
`parked` array as `{issue, ac_check, file, dimension, title, settled_by}`:
`issue` is its follow-up's number; `file`, `dimension` and `title` are the
blocking item's own, as the changelist gives them; and `ac_check` is `checked`
when you read the file, or `no-ac-file` when the field is `null`. When the
field is not `null` but the file cannot be read, edit nothing and return
`failed` / `cannot-fix`.

**Name the human answer that settles a park (#3560).** Read
`<work_dir>/decisions-asked.json` for this one purpose. Set a parked item's
`settled_by` to the `question` of the `decisions-asked.json` entry whose
`choice` puts the finding outside this story's scope, and to `null` when no
entry does, or when the file does not exist. Only an entry of kind `intent` or
`gap` can settle a park, and an entry of `decisions-taken.json` never does:
`round-handoff.zsh write-verdict` refuses a `settled_by` that names no such
entry. A settled park below Critical stops counting as a blocker; a parked
Critical stays one either way.

**Check the base before you park (#3075).** A finding still headed for a park
after the acceptance-criteria check is first checked against the story's base,
the merge-base of `HEAD` with the loop's own base — the `base` of this round's
panel handoff, `handoff-<round>-panel.json` in the handoff's `work_dir` — by
reading what the story's diff removed or changed:

```bash
loop_base="$("<skill-base-dir>/scripts/round-handoff.zsh" read-handoff \
  --file <work_dir>/handoff-<round>-panel.json | jq -r .base)"
base="$(git -C <worktree_root> merge-base HEAD "$loop_base")"
git -C <worktree_root> diff "$base" HEAD
```

When the behaviour the finding asks for is carried by the base side of that
diff, a line it removes or replaces, in whichever file, it existed at the base
and the story's diff removed or broke it: the finding is a regression, so apply
the restoration and never park it. Park only when the
story's diff removed or broke none of it. Record every check in the verdict's
`base_checks` array as `{base, at_base}`: `base` is the full commit id you read,
and `at_base` is `true` for a restoration you applied and `false` for a finding
you parked, so every parked finding has its own `at_base: false` check. The
base cannot be computed when the panel handoff cannot be read or `merge-base`
fails. When the base cannot be computed, edit nothing and return `failed` /
`cannot-fix`.

**Negative assertions are scoped (#3075).** A test you write or edit that
asserts something is absent is scoped to the container under test, for example
`within(form).queryByRole("alert")`, never the whole screen or document as in
`screen.queryByRole("alert")`. A screen-wide absence pins everything else on
the screen as intended, a regression included. The one exception is a finding
that is itself about the absence being global.

**Parked follow-ups carry their origin (#2581).** When you park a finding and
file its follow-up, also post one origin comment on that issue. Write the parked
finding's identity — its changelist entry's `file`, `line`, `dimension` and
`title`, verbatim, plus this round's number as `round` — to a JSON file outside
the worktree, and render the comment:

```bash
"<skill-base-dir>/scripts/follow-up-origin.zsh" render --kind parked-finding \
  --repo <owner/name> --source <story> --finding <file>
```

Take `--repo` from `gh repo view --json nameWithOwner -q .nameWithOwner`, run in
`worktree_root`. Take `--source` from the branch name, which
`/development:git-branch-naming` fixes as `<type>/<N>-<slug>`: run
`git -C <worktree_root> rev-parse --abbrev-ref HEAD` and use the digits after
the first `/`. When the branch does not have that shape, post no origin comment
and write the parked note as
`- parked: <title> (no origin: branch <name>) -> #<issue>`; never guess a
number. Otherwise post the render output as a comment on the issue you just
filed, with no `--pr`:
the PR does not exist yet, and SKILL.md §6 adds it once it opens. Post it once,
when the issue is filed — a later round that reuses the number posts nothing.
An exit 2 is your own malformed identity: fix the file and re-run. The comment
is how #2588 reads, by machine, which story and which finding the follow-up
came from.

A `guidance` line that begins `Guidance rung 1:` is the review loop's own
guidance rung (#3614): follow it as guidance within step 3's *A fix pass
subtracts* as that rule is written. It changes none of that rule's bindings, so
a surface an acceptance criterion names and a `Decision:` line still win.
Lines that begin `Guidance rung 2,` and `Pinned decision:` (#3615) are the bar
and the scope limit the reviewers were given. They change none of step 3's
rules either: every blocker in the changelist is fixed, and only rule 1 parks
one. `grant.severity_bar` still applies beside them.

On either trigger, apply `grant.severity_bar` when a grant is set, the human's
`guidance`, rule 2's collapse as **mandatory** when `rule2_mandatory` is `true`
(advisory otherwise, *The third histogram state* in
`<skill-base-dir>/reference/review-loop/carry.md`), and the profile's *Fix-pass
rules* when the prompt carries them. A `guidance` line of the form
`Decision: <question> — the human chose: <answer>` is the human's answer to that
decision: follow it, and never record that question again as an open decision.
Then write a `fix` verdict with
`round-handoff.zsh write-verdict --work-dir <work_dir>`: `ok` with
`fix_applied`, `files_changed` (the number of distinct files you edited),
`parked` and `base_checks`, or
`failed` / `cannot-fix` with `fix_applied: false` and `files_changed: 0` when
you could not fix it, and `parked: []` and `base_checks: []`. Then return
the outcome document below as the whole of your result.

**The outcome document (#3443).** Once your verdict is written as above,
write your `round-outcome/v1` document (ARCHITECTURE.md, *Round outcome
contract*) with `round-outcome.zsh write --work-dir <work_dir>`, and return the
same JSON object as the whole of your result. When that write rejects the
object (exit 3), correct it from the `round-outcome:` reason and re-run it
once; if it fails again, or exits 1, return the object as it stands: never
write the outcome file yourself, and never change your verdict for it. You
never put a question to a human. Record an open decision only where you would
otherwise have had to guess a human's answer, and still finish every item the
decision does not block: an open decision is never an occasion to stop, and it
never replaces or changes your verdict. How an open decision is asked and
answered is `<skill-base-dir>/reference/chain-steps/round-handoff.md`'s; this
brief does not restate it. Do what an open decision blocks too, by its
`recommendation`. Its `status` is `verdict_written`, with `verdict_file` the path
`write-verdict` printed, once `write-verdict` exits 0.
When reading the handoff or `write-verdict` fails, you write no verdict: its
`status` is `no_verdict` and its `verdict_file` is null, written to the
handoff's `work_dir`, or, when the handoff could not be read, to the directory
your handoff path names. Its `notices` is an empty array.
