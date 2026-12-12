---
name: resolve-profile
description: >
  Loaded by /development:resolve-issue — not for direct use. The claude-plugin
  repo type's driver rules for the resolve-issue conductor: which test gate is
  blessed and what to capture from it, what §4's version bump means here, which
  review panel applies, and what this type expects of a fix pass, its docs and
  its residue. The conductor detects the repo type at §1b and loads the matching
  `development-<repo_type>:resolve-profile` by name; a type with no profile keeps
  the conductor's generic behaviour.
disable-model-invocation: false
---

You are the **claude-plugin resolve profile**. `/development:resolve-issue`
loaded you at its §1b step because this repo detected as `claude-plugin`. You do
not drive the run — the conductor does. You supply the rules that are true of
**this repo type and no other**, so a Go or Python run never reads them, and so
every plugin-side edit lands here rather than in the shared conductor.

Every heading below is part of the profile contract (ARCHITECTURE.md, *Resolve
profile contract*). A heading with nothing to say says **none** — it is never
dropped, because the contract's readers key on the roster, not on presence.

## Gate

These are the §3 rules for this repo type. The conductor's generic bullet says
*the whole suite, never a subset*; what follows is how that is spelled here.

- **Run the pre-review self-check before the gate (#2014).** After
  implementation and before the first gate, run
  `<this skill's base dir>/scripts/untested-surface.zsh --repo <worktree_root>`,
  redirecting its stdout to `<worktree_root>/.review/self-check.json` (create
  `.review/` first; it is git-ignored). It lists
  the exits, flags, case arms and rule sentences the story adds that no bats
  case tests and no bats needle pins. Address each item with a bats case or a
  pin, then re-run the script into the same path. Every item still listed after
  that final re-run must carry a non-empty `waiver` string you add to it, for
  example "defensive guard, not documented behaviour"; an item left without one
  breaks this rule. That file is the waiver record — keep no other. The script is
  advisory and never a gate. On an exit 2, your own malformed call, fix it and
  re-run once; on an exit 1 (no merge-base), or a second 2, delete the file the
  redirect created, so the round-1 panel gets no self-check line rather than an
  empty one.
- **Run the pin check before the gate, and start no gate on a red pin (#3546).**
  Next to the self-check, and before the round boundary's step-1 mint of `T`,
  since fixing a pin writes into the tree: it is one of §3's checks that
  write, run after the others (`pre-commit`, any C4 revisit, the docs build).
  After the self-check's final re-run and its waivers, stage the story's files
  with `git -C <worktree_root> add -A`, since the pins count what
  `git ls-files` lists, and run
  `<this skill's base dir>/scripts/check-pins.zsh --repo <worktree_root> --base <base>`.
  Stage and run it again after any later edit that precedes a gate, an
  in-session red-gate fix included; a pin fixed after a mint restarts the
  boundary at its step 1.
  It runs the derived-figure pins the story diff can move, the bats tests tagged
  `pin`, and prints `{ok, not_ok, failed, wall_s, …}` with bats' own exit.
  Unlike the self-check it is **blocking**. Fix each pin it names in the same
  pass, then run it again: where the repo carries `scripts/recount-pins.zsh`,
  `<worktree_root>/scripts/recount-pins.zsh --repo <worktree_root> --write`
  moves a derived figure, and each suite the summary's `home_isolation` names
  gets `export HOME="$BATS_TEST_TMPDIR/home"` from you, never from a script. A
  pin still red after that re-run means the gate is not started: the run ends
  as a red gate it could not fix. On an exit 2, your own malformed call or a
  file you left unstaged, fix it and re-run once; an exit 3, or a second 2, is
  a runtime failure that also starts no gate.
- **Run the blessed single-run parallel gate rather than bare `bats`:**
  `<resolve-issue skill-base-dir>/scripts/run-gate.zsh --tests-dir tests` (#980)
  — it runs the whole `bats tests` suite **exactly once**, parallelised via
  `--jobs` on a multi-core host with GNU `parallel` — a job count **shared
  across the machine's concurrent gates** (each live gate takes an equal share
  of the CPUs, fixed at its start and reported as the summary's `jobs`; it never
  waits for a slot, #1798) — and run
  sequentially otherwise — loudly (a degraded warning) only on a multi-core host
  missing GNU `parallel`, quietly on a single-core host where there is nothing to
  parallelise — prints the ok/not-ok counts plus bats' **real** exit code (a JSON
  summary on stdout), and exits with that code, so it drops in as the gate
  command. A run that reports **zero** tests is forced to a non-zero (red) exit
  — never a false green. A run that exits **129/130/143** (a signal) or
  **137** (a kill), a tool timeout say, was cut short before any summary and is
  no verdict: never read it as red. Re-run it detached, never under a tool
  timeout: the job count shared with other live gates (#1798) makes the suite's
  runtime unpredictable from any earlier run, so a timeout sized to a previous
  run can cut it short again. Launch it out of band exactly as §3.5 requires —
  *The round boundary is concurrent*, step 2, whose shape names the launches
  that die with the turn — and take the verdict from the exit status and JSON
  summary that launch records. Never re-run the identical call — the
  timeout-bounded one that was cut short. The one retry is the §3.5 detached
  launch, even when the cut-short run was already that detached launch; if that
  retry is cut short too, stop retrying and report that no gate verdict exists.
  Never hand-roll a `bats … | grep -c` that runs the suite twice to count.
  - **Capture the gate attestation (#981).** On a **green** `run-gate.zsh`,
    keep its stdout `"tree"` field — the working-tree identity it just gated. On
    the **next** review round's `--resume` you pass it as `--gate-attest` (§3.5)
    so the loop skips a byte-identical re-run of the exact same tree it already
    proved green — the single biggest per-round duplicate the #976 session paid.
    It is a plain identity, not a verdict; `exit`/`ok` counts remain the pass
    signal, and the loop re-runs the gate on any mismatch (fail-closed). From
    §3.5's round boundary on, that identity is the `T` minted **before** this
    gate was started, and the gate's `tree` field is what confirms it — see
    *The round boundary is concurrent* (§3.5), which states the ordering; this
    profile restates none of it.
  - **The whole suite runs once per story (#1973, #2926)** — both guardrails,
    #979's "the whole suite every round" and #604's "never a subset", are
    amended. The gate before **round 1** and before every **delta** round adds
    `--select-base <base>`: it runs only the bats files the story diff can
    affect, reports `"scope":"selected"`, and marks its tree `selected:<hex>`,
    which the loop accepts as a skip only into a delta round, and never as the
    proof a round converges on. The closing sweep (the grant beyond the ceiling
    included), the loop's own `--test-cmd`, hook mode, §E4 and CI stay on the
    whole suite. When and how is *Selected gates for delta rounds* in
    `reference/review-loop/delta-rounds.md`; this profile restates none of it.
- **Relay a DEGRADED gate to the user, up front (#980).** `run-gate.zsh`'s
  stdout summary carries a `"mode"` field. When it is `"sequential-degraded"`
  (GNU `parallel` is not installed), the gate still ran the **whole** suite at
  full rigor — but sequentially, so every review round's gate takes multiple
  times longer. Tell the user **clearly and immediately**: that parallelization
  is unavailable, that each round's gate will be several times slower, and that
  the fix is `brew install parallel`. Never quietly absorb the slowdown.
- **Epic verification (§E4) uses the same command.** The holistic end-to-end
  test of a merged epic's domain is the full `bats` suite via that same blessed
  single-run gate — `<resolve-issue skill-base-dir>/scripts/run-gate.zsh
  --tests-dir tests` (#980 — same parallel, single-run, real-exit command as
  Step 3; never a bare `bats … | grep -c` that runs the suite twice) — **and**
  an end-to-end half driving the affected skills/agents, which runs **in the
  session only**: E4 is an unattended step, and no autonomous flow launches a
  headless `claude` child (#2191). In this order:
  - **Check the install first.** For every plugin the epic touched, read the
    installed version — `.version` of every entry for
    `<plugin>@timos-claude-code-plugins` in
    `${CLAUDE_CONFIG_DIR:-$HOME/.claude}/plugins/installed_plugins.json` that
    applies here: the user-scope entry and any project-scope entry whose path is
    this repository's main checkout, not a worktree — and `main`'s, `.version`
    in `git show origin/main:<plugin>/.claude-plugin/plugin.json` after a
    `git fetch origin main`. Each must look like semver and equal `main`'s. A
    missing file or entry, a failed fetch, a non-semver value or a mismatch
    means the end-to-end half is reported as **not run against `main`**, never
    as a pass: E4 is then not green, so do not proceed to E5 — leave the epic
    open and report the versions. Never infer the installed version from the
    highest plugin cache directory: stale version directories stay there.
  - **Scripts first.** Run the epic's deterministic scripts directly against a
    scratch target built outside the repository.
  - **Then a foreground subagent, only where a model-driven skill must be
    exercised.** It invokes that skill through the Skill tool against the
    scratch target, in the foreground only: it never arms a Monitor, never ends
    its turn while waiting, and never starts a background task.
- **Run targeted bats files quietly (#2059).** During implementation and fix
  passes, run a targeted bats file through
  `<resolve-issue skill-base-dir>/scripts/bats-quiet.zsh <bats-args…>` rather
  than bare `bats`. It prints `N/M passed`, each `not ok` line, then a `log:`
  path, and exits with bats' real status. Read the `log:` file only on a
  non-zero exit. A targeted run is never the gate: never a substitute for
  `run-gate.zsh`, never a `--test-cmd`, never a `--gate-attest` source.

## Version bump

This is §4's procedure for this repo type. The conductor keeps the `### 4.`
heading as the anchor its reference files cross-reference; the rule lives here.

If you changed any plugin's installable content (`<plugin>/…`), bump that
plugin's `plugin.json` **and** its matching `.claude-plugin/marketplace.json`
entry (per the version-bump convention) — otherwise installs never see the
change. A patch for a fix, a minor for a feature, a **major** for a breaking
change to a plugin's external contract (input schema, response shape, expected
file layout) — MAINTAINING.md's table is the authoritative statement of the
tiers, and this heading adds only the type-specific exception that follows.

**One plugin-local override.** A plugin whose version prefix is pinned to a
shipped-slice label moves only its **patch** digit until the slice itself grows,
whatever the tiers above would say (MAINTAINING.md states the rule under that
same name). **Membership is a condition, not a list**: any plugin whose
`tests/<topic>-plugin-skeleton.bats` asserts a version prefix is under it, since
that assertion is what reds when the label and the manifest disagree. Today
those are `development-kubernetes` (`0.3.`), `development-opentofu` (`0.3.`) and
`development-composition` (`0.2.`), so cutting a minor on one means moving its
label sites in the same PR. Skip for root-only docs.

## Panel

**`/development-claude-plugin:review`** — that skill is the panel, and its
agents under `development-claude-plugin/agents/` carry their own severity bars.
It is the same value `review-dispatch.zsh plan` emits as `review_skill`, which is
what §3.5 actually dispatches; this heading **records** that, it does not
override it.

This profile deliberately states **no** dimension list and **no** bar. Each of
those rules already has exactly one home, with the agent that applies it;
restating them here would mint the second statement that drifts (#1432). Read
them where they live.

**This panel's read-only agents (`tools: Read, Grep, Glob`) additionally carry an
evidence rule (#1584): a finding whose claim is a tool's verdict names the command
that decides it, and the conductor runs that command before consolidating.** Both
halves live elsewhere — the rule with each agent, the conductor's
run-and-promote step stated **once** in that skill's
`reference/review-loop/decided-pass.md`, under
*The decided pass* in its round protocol
(`development/skills/resolve-issue/reference/review-loop/decided-pass.md`). This is the
pointer; neither half is restated here, severity included.

## Fix-pass rules

**Run the pin check as each fix pass's last step (#3546).** After its last
edit, the fix pass stages its files with `git -C <worktree_root> add -A` and
runs
`<this skill's base dir>/scripts/check-pins.zsh --repo <worktree_root> --base <base>`,
`<base>` being the run's recorded base, the loop's `--base`. It fixes every
pin the check names in the same pass and runs it again: where the repo carries
`scripts/recount-pins.zsh`,
`<worktree_root>/scripts/recount-pins.zsh --repo <worktree_root> --write`
moves a derived figure, and each suite the summary's `home_isolation` names
gets `export HOME="$BATS_TEST_TMPDIR/home"` from the fix pass, never from a
script. A pin still red after that re-run makes the fix verdict `failed` /
`cannot-fix`, written as that verdict always is, with `fix_applied: false`,
`files_changed: 0`, `parked: []` and `base_checks: []`: the fix pass leaves
its edits in the tree and reverts nothing. On an exit 2, its own malformed
call or a file it left unstaged, the fix pass fixes that and re-runs once; an
exit 3, or a second 2, is a runtime failure that makes the same verdict.
Whoever carries this body into a fix prompt writes
`<this skill's base dir>` as that directory's absolute path, since the fix
subagent cannot load this skill, and `<base>` as the run's recorded base, read
from the launch input's `loop_argv` or the story state: the fix handoff
carries no base, and a gate-red pass at a serial boundary runs before the
round's panel handoff exists.

The other claude-plugin fix-pass rules still live inside
`development/skills/resolve-issue/reference/*.md` byte-frozen
`<!-- moved: … -->` sentinel spans, which #1504 deliberately did not touch.
Extracting them into this heading is **#1804**.

## Documentation expectations

**none** *beyond* the conductor's generic §2 same-PR user-docs step (#767) —
which is not the same as no duty at all. A change here that alters a contract
still carries a **maintainer-facing** duty, stated once in ARCHITECTURE.md,
MAINTAINING.md and `docs/reference/commands.md` rather than restated here. Read
them there; this heading adds no type-specific rule of its own.

## Residue

**none**, and — unlike Fix-pass rules above — not because the rule is parked
in a frozen span. The residue procedure (#1435) in
`development/skills/resolve-issue/reference/residue.md` is entirely
repo-type-agnostic: issue filing, labels and the dossier, with nothing specific
to a plugin repo in it. It applies to every repo type as it stands, so there is
no claude-plugin residue rule to extract, and none will be moved here.
