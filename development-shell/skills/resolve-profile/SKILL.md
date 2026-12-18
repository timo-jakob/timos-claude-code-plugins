---
name: resolve-profile
description: >
  Loaded by /development:resolve-issue — not for direct use. The shell repo
  type's driver rules for the resolve-issue conductor: which gate a change to a
  shell repo must pass (a gitleaks secret scan, a syntax check by each script's
  shell, ShellCheck on sh and bash, hadolint on container files, and the whole
  bats suite through run-gate.zsh), what §4's version bump means here, and which
  review panel applies. The conductor detects the repo type at §1b and loads the
  matching `development-<repo_type>:resolve-profile` by name; a type with no
  profile keeps the conductor's generic behaviour.
disable-model-invocation: false
---

You are the **shell resolve profile**. `/development:resolve-issue` loaded you
at its §1b step because this repo detected as `shell` — a repo whose content is
shell scripts, the container files they build or drive, and the bats tests that
test them, with no application language of its own. You do not drive the run —
the conductor does. You supply the rules that are true of **this repo type and
no other**, so a Go or claude-plugin run never reads them, and so every
shell-side edit lands here rather than in the shared conductor.

Every heading below is part of the profile contract (ARCHITECTURE.md, *Resolve
profile contract*). A heading with nothing to say says **none** — it is never
dropped, because the contract's readers key on the roster, not on presence.

## Gate

These are the §3 rules for this repo type. The conductor's generic bullet says
*the whole suite, never a subset*; what follows is how that is spelled here.

- **The gate reads the repo's files, and only those.** Its file set is what
  `git -C <worktree_root> ls-files -z --cached --others --exclude-standard`
  prints, less every path `git -C <worktree_root> ls-files -z --deleted`
  prints, keeping only the paths that are regular files in the work tree
  (`-z` because git otherwise prints some names quoted and escaped, and a
  submodule is listed as a directory): every tracked file still in the work
  tree plus every new file git would track, so a file the story adds is
  checked before it is committed,
  and a git-ignored file — a local `.env`, the `.review/` directory — never
  is.
- **Five checks, run in this order over that set, and every one must pass:**
  1. **the secret scan:** `gitleaks dir --redact --no-banner <file>` on each
     file of the set, with `--config <worktree_root>/.gitleaks.toml` when that
     file exists: gitleaks loads a repo's own config for a directory, never for
     a single file. A finding turns the gate red, and so does any other
     non-zero exit: a scan that could not finish proved nothing;
  2. **the syntax check:** each script is parsed with the shell its shebang
     names — `zsh -n`, `sh -n` or `bash -n`. A script is a file of the set
     whose first line is a shebang naming `zsh`, `sh` or `bash`, directly
     (`#!/bin/sh`) or through `env` (`#!/usr/bin/env zsh`). A shebang naming
     `dash` or `ash` names an sh script, as the review panel reads it, and is
     parsed with `sh -n`. A file of the set with no shebang whose name ends
     `.zsh`, `.sh` or `.bash` is a script too: a library that is only sourced.
     **A library takes the shell of the script that sources it, and the shell
     its extension names only when no sourcer lends it one** — the rule the
     review panel judges it by. Only a script, a `*.bats` file or a library
     lends a shell: a sourcing line in any other file of the set — a workflow,
     a Makefile, a container file — lends none. One of those three sources a
     library when one of its lines runs `.` or `source` on the library's path,
     or, in a `*.bats` file, `load` on that path with or without its `.bash`
     suffix; a path whose last segment is literal names, by that basename,
     every library of the set that carries it, even when an earlier segment is
     a variable (`. "$(dirname "$0")/lib.sh"`). A script lends the shell its
     shebang names, a `*.bats` file lends bash, and a library that sources
     another lends it the shell this rule gives the sourcing library; but when
     the `.` or `source` of such a line sits inside a command string handed to
     a named shell (`zsh -c "source lib/common.zsh"`), the line lends that
     shell, never the shell of the file it sits in. Libraries that only source each other, in a
     loop, take the shells their extensions name. When a library is lent more
     than one shell, it is parsed once with each of those shells and every
     parse must pass. A shebang naming any other shell is a script this gate
     cannot parse, and so is a library lent only such shells: checks 2
     and 3 skip it, which turns the gate neither red nor degraded, and the
     report names it by path as unchecked — never count it as passed;
  3. **ShellCheck:** `shellcheck --severity=warning <file>` on the sh and bash
     scripts only, because ShellCheck does not parse zsh — a zsh script's only
     static check is the syntax check above. A script with no shebang also
     takes `--shell=sh` or `--shell=bash`, which ShellCheck cannot tell from a
     `.sh` name: the shell check 2 parsed it with, once for each such shell,
     and a library check 2 parsed only as zsh takes no ShellCheck run. A `dash`
     or `ash` script takes `--shell=sh`, so it is held to POSIX sh whatever its
     shebang;
  4. **hadolint:** `hadolint --failure-threshold warning <file>` on every
     container file of the set — a file whose basename matches `Dockerfile`,
     `Containerfile`, `*.dockerfile`, `*.containerfile`, `Dockerfile.*` or
     `Containerfile.*`, less a basename ending `.dockerignore`,
     `.containerignore` or `.md`, which is not a container file — whatever the
     builder: Docker, Podman or Apple's `container`. The review panel's
     container-file list is this same list, so gate and panel agree;
  5. **the whole bats suite, run once:** every `*.bats` file of the set,
     nested directories included, through
     `<resolve-issue skill-base-dir>/scripts/run-gate.zsh` (#980's single-run
     gate). When every one of them sits directly in `tests/`, the call is
     `run-gate.zsh --tests-dir tests`. When any sits deeper or elsewhere, that
     call would miss it, because bats reads a directory without descending into
     it: write the full list, one path per line, to a file in the run's scratch
     directory outside the work tree and run, from the worktree root,
     `run-gate.zsh --files-from <that file> --tests-dir .` (`run-gate.zsh`
     refuses a `--tests-dir` that does not exist, and a repo whose suite lives
     elsewhere may have no `tests/`). Its summary then reads `"scope":"full"`,
     since the list holds every bats file of the set; a `"scope":"selected"`
     there means the list fell short, and that gate is never reported as the
     whole suite.

  As one command — the `<full gate>` that §3 runs and the loop's `--test-cmd`
  repeats — write the five checks, in that order, into one zsh script in the
  run's scratch directory, outside the work tree. On every run the script
  itself changes to the worktree root, derives the file set again, picks the
  check-5 call from where the `*.bats` files sit now and rewrites the
  `--files-from` list: it never carries a file list written at an earlier
  round. It stops at the first check that is red or degraded and exits
  non-zero, so a secret never spends a suite run.
- **A missing tool makes the gate degraded, never green.** A check whose tool
  is not installed — `gitleaks`, `shellcheck`, `hadolint` or `bats` — did not
  run, so the gate proves nothing about what that check reads. Name the check
  that did not run and its tool, in the round's narration and in the PR's Test
  plan, and never report the gate as green or as a pass. A degraded gate blocks
  consolidation and the commit exactly as a red one does: install the tool, or
  report the missing tool and stop. A tool is needed only when its check has
  files to read: a repo with no container file needs no `hadolint`, and one
  with no sh or bash script needs no `shellcheck`. This is not
  `run-gate.zsh`'s `"mode":"sequential-degraded"`, which still ran every test
  (the relay bullet below).
- **Skipped tests are reported with their count.** A bats test that called
  `skip` passed nothing. Count the `ok … # skip` lines in the TAP file the
  summary's `tap` field names, and report that count, `0` included, beside the
  summary's `ok`/`not_ok` figures in the round's narration and in the PR's Test
  plan.
- **A repo with no bats suite gives check 5 nothing to run, never a green.**
  When the file set holds no `*.bats` file, do not run `run-gate.zsh` (its
  zero-test guard would report red, a claim about tests that do not exist), and
  never report that check as green or as a pass: say *no bats suite — nothing
  to gate* in those words, in the round's narration and in the PR's Test plan.
  The `<full gate>` of that round is then checks 1 to 4, and the report says
  the change is proven by them and nothing else. Re-check this condition at
  every round boundary and before every loop invocation, before choosing
  `--test-cmd`: once a fix pass adds the first `*.bats` file, check 5 runs for
  every later round, the closing sweep and E4.
- **`--gate-attest`: not applicable.** The `<full gate>` here is compound —
  four checks no `run-gate.zsh` runs, then `run-gate.zsh` — and a tree match
  would let the loop skip the checks the attested run never executed.
  Omit `--gate-attest` entirely and pass only `--findings-tree`. The round
  boundary's compound arm states the ordering; this profile restates none of
  it.
- **Relay a degraded suite run.** When `run-gate.zsh`'s summary reports
  `"mode":"sequential-degraded"`, tell the user up front that each round's gate
  runs several times slower and that `brew install parallel` fixes it.
- **Epic verification (§E4) runs the same five checks** over the merged epic's
  tree, with the same missing-tool, skipped-test and no-bats-suite rules. The
  bats suite is a shell repo's end-to-end exercise: this gate deploys nothing,
  so E4 has no further half to drive here.

## Version bump

This is §4's procedure for this repo type. The conductor keeps the `### 4.`
heading as the anchor its reference files cross-reference; the rule lives here.

**none** — a shell repo ships no installable plugin content, so §4's subject
does not exist here and the step is a no-op. The contract (ARCHITECTURE.md,
*Resolve profile contract*) has the fallback ordering reach `shell` only when
`is_claude_plugin` is false, so a repo that does carry plugin content loads the
claude-plugin profile instead. This heading
supersedes the conductor's generic floor rather than narrowing it: that floor
governs the no-profile case, where the conductor cannot know what kind of repo
it is in. A version a shell repo records for itself — a `VERSION` file, a tag,
a constant in a script — is a property of the change being made, decided in the
change itself, never a bump this step performs on the side.

Note that this heading is about a **target** repo of type `shell`. The
`development-shell` **plugin** in this family is a different thing, and its own
version rule lives with the claude-plugin profile that governs edits to it.

## Panel

**`/development-shell:review`** — that skill is the panel, and the agents it
dispatches carry their own severity bars. It is the same value
`review-dispatch.zsh plan` emits as `review_skill` (the script builds it as
`development-${repo_type}:review`), which is what §3.5 actually dispatches;
this heading **records** that, it does not override it.

This profile deliberately states **no** dimension list and **no** bar. Each of
those rules already has exactly one home, with the agent that applies it;
restating them here would mint the second statement that drifts (#1432). Read
them where they live.

## Fix-pass rules

**none** — no shell-specific fix-pass rule has been established. #1502's
read-out is the evidence that would produce one; until it arrives, a rule here
would encode a guess as contract.

## Documentation expectations

**none** *beyond* the conductor's generic §2 same-PR user-docs step (#767),
which applies to every repo type and is not restated here. No shell-specific
documentation duty has been established; #1502's read-out is where one would
come from.

## Residue

**none** — the residue procedure (#1435) in
`development/skills/resolve-issue/reference/residue.md` is repo-type-agnostic:
issue filing, labels and the dossier, with nothing shell-specific in it.
