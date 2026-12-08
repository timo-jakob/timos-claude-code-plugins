<!-- Shard of reference/review-loop.md (#2055), read in its index's order:
     topic panels. -->

### Topic panels — every `topic_review_skills` entry joins the round (#1072)

**Review panel, in-session** (step 1 above) names one skill, `review_skill`,
and step 2's recovery arms were written for one panel per round. Step 2 sits
inside the byte-frozen span, so the topic-composition rule is recorded here.
**Where step 2 and this section disagree, this section governs.**

The plan also carries `topic_review_skills` — an always-present array of
`development-<topic>:review` skills, `[]` when no topic applies (ARCHITECTURE.md,
*Review-panel invocation contract*). With `[]` step 1 is exactly as written.
Otherwise:

- **Start every panel in the same round, against the same descriptor.** List
  the reviewers of `review_skill` **and** of every `topic_review_skills` entry
  in one dispatch request, which the round workflow dispatches at once (the
  panel brief's *The dispatch request*, #3536), each scoped exactly as step 1
  scopes the language panel — the
  same `changed_files`, the same `worktree_root` rail and opener, the same
  split-carry map — each reviewer gets only its own dimension's path (*Carry
  accounting*, #2010). A topic panel is never given
  a narrower or wider scope, and never planned by a second `plan` call.
- **Join their #558 arrays into the one round findings file.** Concatenate every
  panel's findings unchanged. Do no dedup, merge or re-severity of your own: the
  only dedup is `consolidate-findings.zsh`'s existing file + line + dimension
  key, and never drop a finding because another panel reported something
  similar. The round counts once, however many panels contributed.
- **A topic panel with nothing in scope that it reviews adds `[]`** — it
  contributes no findings and does not fail the round, whether it reported
  NOT APPLICABLE with no file or wrote an empty array. You join nothing for it,
  and joining nothing is not authoring a findings file on its behalf: step 2's
  rule against writing `[]` for a panel is about the round's file, which the
  language panel's output still fills. A topic panel that reported NOT
  APPLICABLE adds nothing and never decides the round, so a story outside the
  topic's subject is neither stopped nor re-run over it. A topic panel that
  returned a findings array keeps it when the language panel reports NOT
  APPLICABLE: the panel brief's step 2 joins it unchanged with the fallback
  panel's, or returns `ok` on the topic findings alone when the fallback
  reviews nothing (#3427).
  **Unless the round's carry holds entries of that panel's dimensions**: then it
  still owes a per-entry line for each of them (confirmed / re-raised /
  unconfirmed), exactly as any panel does on a carried round. A bare NOT
  APPLICABLE with no per-entry lines there is the carry arm's wrong branch —
  re-dispatch that panel — and never a clean contribution, since accepting it
  would retire its own blocker unreviewed.
- **A topic panel that fails fails the round**, exactly as the language panel
  failing does: return the failed verdict, and never ask for a dispatch pass
  to run that panel again. Never
  consolidate the other panels' findings as if the failed one had reported
  clean.
- **Each panel checks the carried blockers raised by its own reviewers.**
  *Carry accounting* below gives every carried entry one owner, the reviewer of
  its own dimension, and that reviewer alone accounts for it. That makes
  a dimension name identify its panel **only because no two panels in a round
  share one**: a topic panel's dimensions carry the topic's own name as a
  prefix, disjoint from every other panel's, language or topic
  (ARCHITECTURE.md, *Registering a review topic*) — otherwise
  `consolidate-findings.zsh`'s file + line + dimension dedup would also merge
  two panels' distinct findings. A reviewer's TOTAL is the length of its own
  dimension's file, so a triple whose counts sum to fewer than its TOTAL is a
  missing per-entry line: re-dispatch the panel for that reviewer's dimension,
  as *Carry accounting* says. Join **every** panel's
  per-entry lines into the round's **one** accounting file — the
  `--carry-accounting` file in step mode, the `<findings-path>.carry.json`
  sidecar in hook mode — never one file per panel.

Hook mode sees the same array as `REVIEW_TOPIC_SKILLS` (a JSON array), and the
loop's status JSON reports it as `topic_review_skills`. There the hook, not
you, does the joining: it merges every panel's array into the one
`$REVIEW_FINDINGS` and every panel's carry records into its one sidecar, rather
than letting each panel write the file in turn. Nothing about
convergence changes: the severity map, the blocking rule, the dedup key and the
round cap are untouched.
