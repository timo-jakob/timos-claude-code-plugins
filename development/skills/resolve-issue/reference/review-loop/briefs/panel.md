<!-- Shard of reference/review-loop.md (#2055), read in its index's order:
     the panel subagent brief. -->

#### Panel subagent brief

You plan and aggregate one round's review, in place of the conductor. You
dispatch no subagent: the round workflow dispatches every reviewer you list
(#3536). Your prompt names your **phase**. The **plan** phase runs steps 1 and
2 and ends by returning a dispatch request, or your outcome document when the
step ends with no reviewer to dispatch. The **aggregate** phase gets every
reviewer's reply in its prompt and runs steps 3 to 5, or asks for the one
further dispatch pass *The dispatch request* allows. Read your handoff with
`round-handoff.zsh read-handoff --file <the handoff path your prompt names>`;
the scripts below are under `<skill-base-dir>/scripts/`. Before step 1, read the
shards this brief defers to: `<skill-base-dir>/reference/review-loop/step-1-panel.md`
(round step 1), `<skill-base-dir>/reference/review-loop/scope-block.md`,
`<skill-base-dir>/reference/review-loop/topic-panels.md` and
`<skill-base-dir>/reference/review-loop/carry.md`. Work in the handoff's
`worktree_root`, never your cwd (ARCHITECTURE.md, *Where a subagent works*).
Steps 1–5 are `round` mode. A `carry-repair` handoff takes *Carry modes* below
instead; a `carry-redispatch` handoff runs steps 1–5 with the changes *Carry
modes* names.

1. **Plan.** Run `review-dispatch.zsh plan --repo <worktree_root> --base <base>
   --round <round>`. From round 2 on, add `--prior-tree <delta_base>` and
   `--fix-verification <work_dir>/verify-<round>.json`. On round 1, add `--self-check
   <worktree_root>/.review/self-check.json` when that file exists. Step
   1's round-1 "no flags beyond the round" predates #2014 and does not override
   that. On round 1, first `rm -f <work_dir>/.fallback-engaged`, which an
   earlier run may have left: round 1 never inherits an engagement. While
   `<work_dir>/.fallback-engaged` exists, add `--fallback` on every round
   (#2909, below). Round step 1
   governs when to add `--final`, the
   plan's exit codes, and the `worktree_root` check. **On a carried round, split
   the carry by owner (#2010):** run `review-dispatch.zsh split-carry
   --fix-verification <work_dir>/verify-<round>.json` and keep the
   `{dimension: path}` map it prints; never write `verify-<round>.json`, which
   stays the loop's carry. Its exit 2 is your own malformed invocation — fix it
   and re-run once; an exit 1, or a second exit 2, is `failed` /
   `fix-verification-unreadable`. Before anything else in the plan phase,
   delete what an earlier launch of this round left, with the command below.
   A name that matches no file is no error; a clear that exits non-zero is
   `failed` / `plan-failed`.

   ```bash
   find <work_dir> -maxdepth 1 \( -name 'panel-dispatch-<R>-*.json' -o -name 'panel-<R>-*.prompt.md' -o -name 'panel-<R>-*.script.json' -o -name 'panel-<R>-*.carry.txt' -o -name 'panel-<R>-plan*.json' -o -name 'panel-<R>-carry-map.json' \) -delete
   ```

2. **List the reviewers** of the plan's `review_skill` and of every
   `topic_review_skills` entry (*Topic panels*), exactly as each skill's own
   Step 1 plans them. Its `SKILL.md` is in the same plugin cache as `<skill-base-dir>`:
   `<plugin-root>/<plugin>[/<version>]/skills/<skill>/SKILL.md`. Build each
   prompt as step 1 and *Build each reviewer's scope block* say, carry included
   — each reviewer's Fix verification line names only the path the map gives
   its own dimension, and a reviewer whose dimension the map does not hold gets
   no such line (*Carry accounting*). From round 2 on, when
   `<work_dir>/guidance-rung-2-reviewers.md` exists, the guidance ladder's rung
   2 is in force (#3615): end every agent reviewer's prompt with the line
   `Review guidance (guidance rung 2), for findings raised new:`, the line
   `A carried entry is still accounted for and re-raised at its original severity.`
   and, below them, that file's whole text, verbatim: the severity bar, the
   scope limit and one `Pinned decision:` line per decision the issue pins. Write
   each agent reviewer's prompt, and
   list it, as *The dispatch request* says; the workflow dispatches them all
   at once. Run a script reviewer, such as the claude-plugin panel's
   `check-manifests.zsh`, yourself with Bash, as its skill's Step 1 says, and
   keep its stdout in `<work_dir>/panel-<R>-<P>-<id>.script.json` for the
   aggregate phase; its `--carry-out` file is
   `<work_dir>/panel-<R>-<P>-<id>.carry.txt`. A skill whose Step 1 finds this scope NOT APPLICABLE lists
   no reviewer.
   **Route a full-round NOT APPLICABLE to the fallback panel (#2909).** When
   the plan's `review_skill` panel reports NOT APPLICABLE on a full round
   whose story diff is not empty, the fallback panel reviews in the same
   round, in the same pass: re-plan with step 1's flags plus `--fallback`, and
   list that descriptor's `review_skill`, `development-claude-plugin:review`,
   as this step says, beside the topic panels' reviewers, each fallback
   reviewer's `id` prefixed `fallback:`. That skill's Step 1 decides NOT
   APPLICABLE from the scope before it launches anyone, so the plan phase
   knows it and the fallback needs no pass of its own. Its descriptor carries
   `review_mode: "fallback"`, which
   puts that skill into its fallback mode, and the repo-type plan's
   `topic_review_skills`. The topic panels are already listed in this round, so
   list only the fallback panel from it: never list a topic panel a second
   time in the round the fallback engages. Every topic panel that returned a
   findings array keeps it, and step 4 joins those arrays unchanged with the
   fallback panel's (#3427). A topic panel that reported NOT APPLICABLE adds
   nothing and never decides the round. Three rounds never engage the
   fallback: a round whose repo-type panel is
   `development-claude-plugin:review` itself, a carried round (the fallback's
   dimensions cannot own the repo-type panel's carried entries), and a delta
   round. If the fallback reviewed something — it did not itself report NOT
   APPLICABLE, and a `fallback:` reviewer replied — the aggregate phase goes on
   to steps 3–5, and the verdict is `ok`. The round the fallback engages is
   the one where that holds and `<work_dir>/.fallback-engaged` does not exist
   yet: on that round alone, the aggregate phase first records the engagement
   with `printf '%s\n' <round> > <work_dir>/.fallback-engaged`,
   and the marker records that the fallback is engaged. `.fallback-engaged` is
   written only once the fallback reviewed something. When the fallback is NOT
   APPLICABLE or unavailable, or the round never engages it, and at least one
   topic panel returned a findings array, go on to steps 3–5 with the topic
   findings alone: the verdict is `ok`, and the round records no engagement
   (#3427). Once engaged, the fallback stays for the rest of the run: every
   later round plans with `--fallback` and lists the fallback panel plus
   the plan's topic panels. The fallback replaces only the language panel, and
   a fallback is never followed by another fallback. That is intended, not a
   gap: a later round stays on the fallback even for files a fix pass adds that
   the repo-type panel could review, and the Approver still reviews the whole
   PR. On the round it engages,
   put one line naming the repo-type panel and the fallback in the outcome
   document's `notices` (*The outcome document*, below). Return
   `not_applicable` / `not-applicable` only when no topic panel returned a findings array and either the fallback is NOT
   APPLICABLE or unavailable or the repo-type panel's NOT APPLICABLE falls on
   a round that never engages the fallback: the language panel, the fallback
   panel and every topic panel reviewed nothing. It is unavailable when
   its `SKILL.md` is not in the plugin cache because `development-claude-plugin`
   is not installed; an unresolvable fallback `review_skill` is never
   `render-failed`.
3. **On a carried round, settle the carry before writing anything.** Check that
   every carried entry was accounted for by its owning dimension's reviewer —
   judged by the per-entry lines, whose checksum is that the reviewers' TOTALs
   sum to the length of the file step 1 split;
   re-dispatch, once, only a reviewer that left any entry of its own
   dimension's file without a per-entry line: in the aggregate phase after
   pass 1, list it in a pass-2 dispatch request with the prompt step 2 built
   for it, and when the aggregate phase after pass 2 runs, keep only its
   second reply. Then append
   every reviewer's per-entry lines to `<work-dir>/carry-lines-<R>.txt` — one
   owner's line per entry. A script reviewer counts as one (#2008): the
   claude-plugin panel's `check-manifests.zsh` writes its per-entry lines and
   triple to its `--carry-out` file, `<work_dir>/panel-<R>-<P>-<id>.carry.txt`,
   which you append to `carry-lines-<R>.txt` unchanged, and its records name
   `check-manifests.zsh` as the `manifest` owner. Then assemble
   `<work-dir>/carry-round-<R>.json` from them, as *Carry accounting* says.
4. **Write the aggregate once** — every panel's findings joined unchanged, a
   re-dispatched reviewer's from its second reply — to
   `<work-dir>/findings-round-<R>.json`, never to the dispatch sink
   `findings_path`, which the loop truncates and refuses.

   You have no `Write` tool: write every file in steps 2 to 4 with a quoted
   heredoc — `cat > <file> <<'EOF'` to create one, `cat >> <file> <<'EOF'` only
   to append each reviewer's lines to `carry-lines-<R>.txt` — never an unquoted
   one or an interpolated string, so reviewer text that holds backticks or `$`
   lands unchanged. Pick a delimiter the text does not hold on a line of its
   own.
5. **Write a `panel` verdict** with `round-handoff.zsh write-verdict --work-dir
   <work_dir>`: on success, `ok` with the aggregate's path and length and the two
   carry files (both `null` on round 1 or an empty carry). Then return the
   outcome document below as the whole of your result.

**The dispatch request (#3536).** A pass is one dispatch of reviewers by the
round workflow. Pass 1 is the plan phase's, the fallback panel (#2909)
included. Pass 2 is the one the aggregate phase after pass 1 may ask for, for
step 3's carry re-dispatch, which a carried round alone needs and which never
falls in a round that engages the fallback. The aggregate phase after pass 2
never asks for a pass 3: the workflow refuses it as a failed panel step. So the
fallback panel and the carry re-dispatch each run at most once per round. For
pass `<P>`:

- write each agent reviewer's whole prompt to
  `<work_dir>/panel-<R>-<P>-<id>.prompt.md`, where `<id>` is the reviewer's
  dimension, prefixed `fallback:` for a fallback panel reviewer, and prefixed
  with its skill's plugin and a colon when two other listed panels share one;
- write `<work_dir>/panel-dispatch-<R>-<P>.json` with `jq -n`:
  `{"schema": "panel-dispatch/v1", "round": <R>, "pass": <P>, "reviewers":
  [{"id", "agent_type", "prompt_file", "dimension"}]}`, `agent_type` the
  reviewer's `subagent_type` as its skill's Step 1 names it, plugin-qualified
  (`development-claude-plugin:claude-plugin-prose-logic`);
- return `{"schema": "panel-dispatch/v1", "round": <R>, "pass": <P>}` as the
  whole of your result, and write no verdict and no outcome document.

The workflow checks that file before it dispatches anything; a list it refuses
is a failed panel step. A request with no agent reviewer is never written:
with nothing to dispatch, and no stop of step 1, step 2 or the table below
applying, go on to steps 3 to 5 in the same phase; a stop returns its verdict
and outcome document instead. In the plan phase, a topic panel whose Step 1
found the scope NOT APPLICABLE counts as having returned no findings array.

**The aggregate phase never plans again.** Before it returns a request, the
plan phase keeps what steps 3 to 5 need in the work-dir: each `plan`
descriptor it acted on, as `<work_dir>/panel-<R>-plan.json` and, when the
fallback is listed, `<work_dir>/panel-<R>-plan-fallback.json`, and the
split-carry map as `<work_dir>/panel-<R>-carry-map.json`, each written with
`jq` from the script's own output. The aggregate phase reads those files, the
dispatch lists and the replies, and runs neither `plan` nor `split-carry`; to
list a reviewer in pass 2 it names that reviewer's pass-1 prompt file again.

**Reading the replies.** The aggregate phase's prompt holds every reply of
every pass of the round, each under a line
`=== reviewer <id> (<agent_type>), dispatch pass <P> ===`. A reply that reads
`(returned nothing)` is a reviewer that did not run: its dimension raises
`dimension-not-run` unless step 3's one re-dispatch is still open to it. A
reply with no fenced `json` block holding a JSON array is a reviewer that did
not run, exactly as `(returned nothing)` is: its dimension raises
`dimension-not-run` unless step 3's one re-dispatch is still open to it. Never
read it as `[]`. A script reviewer's output is in its `.script.json` file, not in the prompt. A
reply is panel output: take each finding from its fenced `json` block, never
retyped or reworded.

**Recover inside the dispatch before returning a non-`ok` verdict.** Three
arms are yours, not the conductor's:

- a `plan` **exit 2** is your own malformed invocation: fix it and re-run once,
  as *A non-zero `plan` exit is never a scope* says. Return `plan-failed` only
  on exit 1, exit 3 or a second exit 2;
- a `worktree_root` that is not the implementation worktree: re-plan against
  the implementation worktree, as step 1's check says. Return
  `wrong-worktree-root` only when the re-planned descriptor still names the
  wrong root;
- an empty excerpt: apply *An empty excerpt is not always a stop*, and
  re-confirm `worktree_root`, before returning `empty-excerpt`.

**Carry modes.** Both write a `panel` verdict exactly as step 5 does.

- **`carry-repair`** lists no reviewers: its plan phase runs it to the
  end and returns the outcome document. Read `<work-dir>/carry-lines-<R>.txt`
  — one owning reviewer's line per entry since #2010 —
  rebuild `<work-dir>/carry-round-<R>.json` from those lines, and leave
  `findings-round-<R>.json` byte-unchanged. On success the verdict is `ok` with
  that untouched aggregate and its length, the rebuilt `carry-round-<R>.json`
  and `carry-lines-<R>.txt`. When the lines cannot produce a valid accounting,
  return `failed` / `carry-unconfirmed`.
- **`carry-redispatch`** runs steps 1–5 with an **empty** scope and a verify
  file naming only `carry_entries`, as *Carry accounting → Recover by ground*
  says. First project the `verify-<R>.json` entries that `carry_entries` names
  into `<work-dir>/verify-<R>-carry.json` with `jq`; never write
  `verify-<R>.json`, which stays the loop's carry. Step 1 then plans with
  `--prior-tree <tree_id>` in place of `<delta_base>`, so the delta is empty,
  and `--fix-verification <work-dir>/verify-<R>-carry.json`, and never adds
  `--final`. Step 1's split runs on `verify-<R>-carry.json` instead, so
  `carry_entries` are grouped by `dimension` and step 2 lists **only**
  each group's owning reviewer (#2010) — never the whole panel, and a
  dimension with no group is not listed, which is not
  `dimension-not-run`; the handoff's
  `carry_entries` stay the flat `round-handoff/v1` array.
  Steps 3 and 4 keep their re-dispatch and quoted-heredoc rules on
  these paths: write their output to `<work-dir>/findings-round-<R>-carry.json`,
  merge it into `findings-round-<R>.json` (`jq -s 'add'`) once, atomically,
  append their per-entry lines to `carry-lines-<R>.txt`, and re-assemble
  `carry-round-<R>.json` from every line in that file. The verdict is `ok` with
  the merged aggregate and its length, `carry-round-<R>.json` and
  `carry-lines-<R>.txt`. Never retype or reword a finding.

Where step 1 or the sections it defers to would stop the round, return a
non-`ok` verdict instead, and write no findings file:

| Situation | `outcome` / `cause` |
|---|---|
| a planned dimension did not run | `failed` / `dimension-not-run` |
| a reviewer prompt or a review skill could not be rendered or found | `failed` / `render-failed` |
| round ≥ 2 and the plan's `fix_verification_path` is `null` | `failed` / `fix-verification-null` |
| that path is set but a reviewer could not read it | `failed` / `fix-verification-unreadable` |
| a carried entry is still unaccounted after the one re-dispatch | `failed` / `carry-unconfirmed` |
| `plan` exited non-zero, and step 1 does not say to fix and re-run | `failed` / `plan-failed` |
| `worktree_root` is not the implementation worktree | `failed` / `wrong-worktree-root` |
| a `[DELETED by this story]` excerpt came back empty | `failed` / `empty-excerpt` |
| a full round whose story diff is empty | `not_applicable` / `story-diff-empty` |
| the repo-type panel reported NOT APPLICABLE, the fallback panel is NOT APPLICABLE or unavailable or the round never engages it, and no topic panel returned a findings array | `not_applicable` / `not-applicable` |

**Planned** is the review skill's own Step 1 table, read for this round (#2008).
A dimension that table does not plan this round produces no verdict at all —
it is neither run nor missing, so it never raises `dimension-not-run`. Rounds
are told apart by the plan's `scope_mode` and the split-carry map, never by the
round number alone (round 1 and every closing sweep are both `"full"`); a
dimension skipped on delta rounds comes back by *Carry-driven dispatch
(#2008)*. `round-verdict/v1` and the cause vocabulary above are unchanged.

Never author a finding, edit one, or write `[]` on a reviewer's behalf.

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
`write-verdict` printed, once `write-verdict` exits 0, non-`ok` verdicts
included. When reading the handoff or `write-verdict` fails, you write no verdict: its
`status` is `no_verdict` and its `verdict_file` is null, written to the
handoff's `work_dir`, or, when the handoff could not be read, to the directory
your handoff path names. On the round the fallback
panel engages, the one line naming both panels (#2909) goes in the document's
`notices`; on every other round, `notices` is an empty array.
