<!-- Part of reference/chain-steps.md, kept in its own file because chain-steps.md
     sits at the 20,000-byte reference cap: which run each side of a
     human-started chain stamps and emits (#2940), which chain-steps.md
     § The step model points at. -->

## Step records (#2940)

- **The root stamps the chain.** It runs `story-telemetry.zsh start --run-file
  <scratch_dir>/chain-run-<N>.json --origin human` once, with the sink flags it
  was given, and passes its `run_id` as every handoff's `parent_run_id`. For an
  epic entry, that run is the epic run `reference/epic-telemetry.md` step 1
  stamps, in `epic-run-<N>.json`.
- **Each issue-run step stamps its own run.** It runs `start --parent-run-id
  <parent_run_id> --origin <origin>` and emits its record at its ending.
- **What the root emits.** For an epic entry, the root emits the epic record.
  For a single-issue entry, it emits no story record of its own: its `run_id`
  is a correlation key that groups the chain's step records, with no record of
  its own. The root never stamps or emits `story-run-<N>.json`: that file is the
  issue step's (`reference/telemetry.md` step 2).
- **A single-issue entry that splits.** When a refinement `split`s the named
  issue, the chain run becomes the epic run. The root stamps no
  `epic-run-<N>.json`, and uses `chain-run-<N>.json` wherever
  `reference/epic-telemetry.md` names the epic run file: its `child_start_args`,
  and its `run_id` as each child handoff's `parent_run_id`. It emits the epic
  record from it when the walk ends. `child_run_ids` lists only the children's
  runs, in start order, as the epic record's contract defines it: the named
  issue's own step runs are not children, and their records reach the run
  through their `parent_run_id`.
