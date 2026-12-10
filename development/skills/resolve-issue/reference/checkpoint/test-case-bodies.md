<!-- Part of reference/checkpoint.md, kept in its own file because checkpoint.md
     sits at the 20,000-byte reference cap: the test-case body reconciliation
     §6 runs before open-pr (#3079), which SKILL.md §6 points at. -->

## Reconciling the test-case bodies before the PR (#3079)

§6 points here when the same-PR test-case lifecycle ran, before open-pr runs.
Compare each plan entry's `test-case` issue with the acceptance test written for
it. When the test asserts a different expectation than the story-spec entry's
`shape` states, whether or not that entry is `provisional`, reconcile the entry
in the story's `story-spec/v1` block (#3089), the single source of truth for
that expectation. Never edit a test-case body by hand: `test-case-spinout.zsh`
generates it and regenerates it on every refine write-back. Only when a case is
contradicted, write a map of every contradicted case to a scratch file outside
the repository, each id naming the shipped expectation and its one-line note:

```json
{ "<test-case id>": { "shape": "<the expectation the shipped test asserts>",
  "note": "Reconciled before close: the build found <shipped behaviour>, not <the old expectation> (story #<N>)." } }
```

and run:

```bash
"<skill-base-dir>/scripts/reconcile-test-case-spec.zsh" --repo "$REPO" --story <N> --map <map.json>
```

For each mapped entry whose `shape` differs, it sets `shape` to the shipped
expectation, removes `provisional` and sets `reconciled` to the note. It then
re-renders the linked bodies with `test-case-spinout.zsh`, which prints the
note beneath each body's `## Shape` section, and writes the block back. It
replaces only the fenced block, so the prose region and `provenance` stay
byte-identical and `prose_sha256` still verifies. A `provisional` entry's
`assumption` names the expectation to check first. An entry that already
matches is left alone, so a re-run writes nothing. An exit 2, or an exit 1
naming an id the block lacks, means the map is wrong: correct it from the
stderr message and run again. On any other non-zero exit, re-run it once; if
it fails again, name every mapped case's test-case issue and its shipped
expectation in the PR's Summary and open the PR all the same. The
Summary also names every body this step updated: the `updated` entries the
script prints.
