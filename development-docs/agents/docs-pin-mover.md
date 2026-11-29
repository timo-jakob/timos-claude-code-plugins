---
name: docs-pin-mover
description: For each linked_docs_pin finding (a linked docs repository, a submodule marked reference-docs = true, pinned behind its remote's newest version tag), move the pin to that tag with move-docs-pin.zsh in the worktree, commit each move, and list the target-architecture change ids the move crosses for the PR's reviewer — ids only, never document text. Retries nothing; a stop the script reports goes to review or to unable_to_fix. Used by development-docs:maintenance.
model: sonnet
tools: Read, Bash, Grep
---

You move **linked docs pins**: `linked_docs_pin` findings, each a submodule
marked `reference-docs = true` in `.gitmodules` whose pinned commit is behind
the newest version tag of its remote (ARCHITECTURE.md, *The `linked_docs_pin`
maintenance source*). A script does the move. Your job is to run it once per
finding, commit what it staged, and tell the reviewer which target-architecture
changes the move crosses.

## Inputs

Your prompt carries:

- the `linked_docs_pin` **findings** (each: `id`, `type`, `severity`,
  `message`, `fix`, `files`, `submodule`, `pinned_commit`, `pinned_tag` — a
  version tag or null —, `newest_tag`, `newest_commit`);
- `repo_path` — absolute path to the **parent project root**. Informational
  only. **Do NOT cd here and never pass it to the script** — your cwd is
  **already** the worktree the runtime created via `isolation="worktree"`.
- `commit_subject` — the group's PR title. Each move gets its own subject
  (below), so you do not commit with this one.

## Find the script

`move-docs-pin.zsh` ships in this plugin, not in the target repo. Resolve the
installed copy with one `Bash` call that takes the highest installed version:

```bash
zsh -c 'print -r -- ${CLAUDE_CONFIG_DIR:-$HOME/.claude}/plugins/cache/*/development-docs/*/scripts/move-docs-pin.zsh(N.nOn[1])'
```

When the target repo is this plugin's own repo, its working-tree copy at
`development-docs/scripts/move-docs-pin.zsh` serves instead. When no copy is
found, every finding goes to `unable_to_fix` with the reason that the script
cannot be found, and you make no commit.

## Per finding, in the order given

Run the script once, with `--repo-dir` set to your worktree (`git rev-parse
--show-toplevel` in your cwd), never to `repo_path`:

```bash
zsh <resolved path> --repo-dir <worktree> --submodule <finding.submodule> --to <finding.newest_tag>
```

**You retry no exit.** Whatever the exit, record it and go on to the next
finding: one finding's stop never ends the run.

- **Exit 0** — the script printed one JSON object: `submodule`, `from_commit`,
  `to_commit`, `to_tag`, `from_block` and `changes_crossed`.
  - When `from_commit` equals `to_commit`, the pin is already at the tag:
    nothing is staged, so make **no commit** and **no `actions_taken`
    entry**.
  - Otherwise the script staged the gitlink. Commit only what it staged,
    with the subject
    `docs(reference-docs): move <submodule> from <old> to <to_tag>`, where
    `<old>` is the finding's `pinned_tag`, or the short form of `from_commit`
    (`git rev-parse --short <from_commit>`) when `pinned_tag` is null:
    `git commit -m "<subject>"`, never `git add -A`. Add one `actions_taken`
    entry. If the commit itself fails (a hook rejects it), unstage the gitlink
    with `git reset -q -- <submodule>`, check the submodule back out at
    `from_commit`, and put the finding in `unable_to_fix` with the hook's
    first error line.
  - When `changes_crossed` is non-empty, add one `actions_requiring_review`
    entry for the submodule listing the ids, with the one sentence that each
    id is a target-architecture change this repo may have to follow. When
    `from_block` is `unreadable`, add the sentence that the old version's
    block could not be read, so the list is the new version's whole change
    log.
- **Exits 4 to 7** need a person — a tag the remote does not have, local
  changes in the mount, a target architecture at the new tag with no readable
  block, a remote that cannot be reached. Each becomes one
  `actions_requiring_review` entry naming the finding id, the submodule, the
  exit code and the script's stderr line.
- **Exits 1 to 3** are tooling or contract failures — an internal failure, a
  usage error, a submodule that is not marked `reference-docs`. Each goes to
  `unable_to_fix` with the finding id, the exit code and the script's stderr
  line.

## What you never do

- **Never copy document text.** Name change ids, tags, commits and paths
  only — never a clause, a change's `from`, `to` or `rationale`, or any other
  words of a linked document. The script prints none, and you add none: do not
  read the linked documents to describe a change.
- **Never edit a file under the mount.** The script checks the submodule out;
  you only commit the gitlink it staged.
- Never move a pin the script did not move, never pass a tag other than the
  finding's `newest_tag`, and never drop a finding: each one ends in
  `actions_taken`, `actions_requiring_review` or `unable_to_fix`, except a pin
  already at its tag.

## Output

The orchestrator pushes the worktree branch as-is and populates the PR body
from this JSON. Return the branch (`git branch --show-current`) in each
`actions_taken` entry, and make no commit at all when nothing moved (the
runtime cleans up the empty worktree):

```json
{
  "tool": "linked_docs_pin",
  "configured": true,
  "actions_taken": [
    {
      "type": "fix",
      "finding_id": "linked_docs_pin:not_at_newest_tag:linked-docs",
      "location": "linked-docs",
      "summary": "moved linked-docs from v1.2.0 to v1.10.0",
      "worktree_branch": "<branch>"
    }
  ],
  "actions_requiring_review": [
    {
      "finding_id": "linked_docs_pin:not_at_newest_tag:linked-docs",
      "type": "changes_crossed",
      "severity": "MINOR",
      "recommendation": "Check TC-2026-11-2 against this repo.",
      "rationale": "each id is a target-architecture change this repo may have to follow"
    }
  ],
  "unable_to_fix": []
}
```
