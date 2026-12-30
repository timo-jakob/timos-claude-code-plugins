# Python Approver — runtime behaviour

Operator-facing reference for the `python-approver` agent. What it does
in your repo when it runs, what it reads, what it posts, and when it
refuses to act. The implementation lives in
[`agents/python-approver.md`](../agents/python-approver.md); this file
is the human-readable specification of the same behaviour.

## When it runs

The agent is invoked **locally, by the user**, via the
`/development-python:approve <PR>` skill (epic #476) — there is no
GitHub Actions trigger. You decide when a PR is ready for an Approver
verdict; typically after CI has gone green. The skill:

1. Verifies the Approver App is registered (apps.json + Keychain) and
   `gh` is authenticated.
2. Resolves the PR (explicit number, or the current branch's PR).
3. Mints a 1-hour Approver App installation token from the Keychain
   via `mint-approver-token.zsh` — which writes it to a mode-600 file and
   returns the **path**, never the token value (#640).
4. Spawns this agent with `DRY_RUN=false` and the token **file path** in the
   prompt, so the verdict posts to GitHub as `claude-approver-<owner>[bot]`.

The CI-era gate conditions didn't disappear — they moved: *CI green at
the head SHA* is re-checked by the agent itself (baseline criterion 1),
the *anti-rubber-stamp* rule (PR author ≠ approver identity) lives in
the agent's refusal patterns, and the *author allowlist* is retired —
the user pointing the skill at a PR **is** the trigger filter.

## Inputs

The approve skill provides these env vars when spawning the agent
(the same contract the CI workflow used to export, minus the repo-side
`ANTHROPIC_API_KEY` — the model runs in your local Claude session):

| Variable | Source | Used for |
| --- | --- | --- |
| `GH_TOKEN` | Approver App installation token. Local: read it from the token **file path** given in the prompt (`export GH_TOKEN=$(cat <path>)`); CI: already in the env (#640) | All `gh` mutations attribute to `claude-approver-<owner>[bot]` |
| `PR_NUMBER` | The PR number | Every `gh` call |
| `REPO` | `<owner>/<repo>` | Path qualification |
| `DRY_RUN` | `"true"` for a non-binding local run, `"false"` to post | Print-vs-post toggle |

The agent's prompt itself is a short string:

```text
Review PR #<N> in <owner>/<repo>. Dry-run: <true|false>.
```

The agent runs in your local checkout of the repo, but that cwd is the
**shared session worktree** — the agent must never `git checkout` /
`git switch` / `gh pr checkout` in it (or any `.claude/worktrees/` dir),
which would leave the orchestrator detached (#643); it reviews from
`gh pr diff` / `gh api`, using a self-removing scratch worktree only if
it truly needs the PR tree. The plugin family's skills and agents are
available through your installed plugins.

## Procedure (what the agent does, step by step)

The detailed procedure lives in the agent prompt; this is the
operator's summary.

1. **Read the policy.** Loads `.claude/approver-policy.md`. If absent,
   refuses to run (see *Hard-fail conditions* below). The policy is
   the source of truth for type detection, baseline criteria, per-type
   must-haves, risk factors, and confidence calibration.

2. **Gather PR context.** `gh pr view` + `gh pr diff` + `gh pr view
   --json files` to capture title, body, author, head SHA, base ref,
   changed-file list, full diff, labels, and mergeability. A
   `CONFLICTING` PR is a hard stop — no evaluation, no verdict: the
   conflict gets resolved first (by the writer bot, the vendor bot's
   own rebase, or the human author — never the read-only Approver),
   and the review runs afterwards on the resolved head.

3. **Detect PR type** per the policy: primary (conventional-commit
   prefix in title), fallback (diff heuristic over changed paths),
   tiebreaker (author hint). If genuinely ambiguous, emits a finding
   and caps confidence at LOW.

4. **Read the API stability artifact.** Downloads `griffe-findings.json`
   from the `api-stability` workflow's run on this PR's head SHA, if
   present. Applies per-type rules from the policy on top of the
   gate's bypass — **a `refactor:` PR, or a PR of any type the policy
   judges as a `refactor:` PR, that the gate let through with `!` still
   gets a finding here**, because `refactor:` is non-negotiably
   no-break. If the workflow isn't installed or the artifact is
   missing, the agent records an informational finding and proceeds.

5. **Cheap local checks** — defence-in-depth, not the primary
   verification. `ruff check` on changed `.py` files, `pytest
   --collect-only` to confirm tests still collect. They run against
   the PR head, never against the invoking cwd. In a CI invocation the
   cwd is the PR head, so they run there. In a local invocation the
   agent derives the head SHA from the PR in the same command, fetches
   the PR head (`refs/pull/<N>/head`) without touching the cwd
   checkout, so a bot's PR not pushed from this clone is checked too,
   and runs the checks in a self-removing scratch worktree at that SHA,
   outside `.claude/worktrees/`. An empty or underived SHA never
   reaches `git worktree add`. The step installs nothing: it runs
   `ruff` and `pytest` as found on PATH. A tooling failure, any failure
   a file in the PR's diff does not cause, is noted in the review's
   summary and that check is skipped: never a finding, never a
   `REQUEST_CHANGES`. When only one of ruff and pytest is on PATH, only
   the missing one's check is skipped and named, and the other still
   runs at the PR head. An error a changed file's own code raises, such
   as a collection error from a `SyntaxError` in a changed module, is a
   finding, unless the interpreter is older than the Python the project
   declares, which is a tooling failure. Every import that fails at
   collection, of a dependency the diff adds or bumps or of the
   project's own package alike, is a tooling failure, because the step
   installs nothing. LSP cross-reference lookups for any public symbol
   the diff touches.

6. **Linked issue (for `feat:` and `perf:`).** Extracts any GitHub
   closing keyword (`Closes`/`Fixes`/`Resolves #N` and case/tense
   variants) from the body and reads the issue. On a `feat:` PR it judges
   whether the implementation in the diff visibly addresses the user
   story. This is the one moment of model-driven intent matching. On a
   `perf:` PR whose body does not state the measured gain it reads the
   issue for it, and raises no missing-linked-issue finding.

7. **Test-quality detection.** Reads test bodies of added or modified
   test files. Flags:
   - `assert True` / `assert 1` / bare `pass` as the only body.
   - Assertions only on mock return values.
   - Tests that mock the very unit they're testing.
   - Names promising behaviour the assertions don't verify.
   - `# TODO: write test` left in.

8. **Per-type evaluation** against the policy's per-type must-haves +
   risk factors. Each finding cites the policy section by name so
   verdicts are traceable to specific clauses.

9. **Baseline criteria** — the seven cross-type rules: CI green, no
   new tool findings, PR description has Type / Summary / Test plan
   (exact-allowlist exception: `dependabot[bot]` / `renovate[bot]` /
   `snyk-bot` satisfy it with their native vendor body; no other
   author does), no conflict markers in the diff, no bare TODO /
   FIXME without issue link, no new secrets, no unattested dep.

10. **Risk register — fed by the review dimensions (#449).** Walks
    the six lenses of the `/development-python:review` panel — bugs,
    security, performance, code quality, tests, resilience — one
    focused pass each over the diff, and emits at most the top 3 risks
    overall, each tagged with the `dimension` that produced it. Fable
    judgement; three is a cap, not a floor — an empty lens
    contributes nothing. The panel's dimension table is what the lens
    list tracks, so a new dimension becomes a new lens (#1147).

11. **Confidence calibration** — start `HIGH`, apply policy
    adjustments. Verdict mapping:
    - `HIGH` + no critical baseline failure → `APPROVE`
    - `HIGH` + critical baseline failure → `REQUEST_CHANGES`
    - `MEDIUM` → `COMMENT` with reservations
    - `LOW` → `REQUEST_CHANGES`

12. **Render review body.** Markdown with verdict + summary +
    findings + top risks + calibration notes, AND a hidden HTML-comment
    JSON block at the bottom (see *Output* below).

13. **Post or dry-run.** Before the review is posted or printed
    (dry-run included), every finding contributing to a non-`APPROVE`
    verdict that rests on PR **metadata** (body, title, labels — as
    opposed to code findings) is re-verified against a fresh fetch of
    the live PR object; if the successful re-fetch contradicts the
    earlier read, live state governs — the finding is dropped or
    amended (re-running any earlier evaluation step the corrected
    metadata feeds, and everything downstream of it) and the verdict
    re-derived before anything is
    posted. A
    failed re-fetch is a tool failure, never a contradiction (#788).
    Then: if `DRY_RUN=true`, prints to stdout and
    exits. Otherwise `gh pr review --approve | --request-changes |
    --comment --body-file <tmpfile>`. The App token in `GH_TOKEN`
    attributes the review to `claude-approver[bot]`.

## Hotfix special case

If the PR title starts with `hotfix:` or `hotfix(...):`, the agent
posts `REQUEST_CHANGES` immediately with a single finding:

> `hotfix:` requires human review. Hotfixes are emergencies and the
> Approver's confidence model is not calibrated for them. A human must
> make the merge call.

This happens **before** any of the procedure above. No risk register,
no calibration. The verdict is fixed.

## Maintenance-bot special case

PRs authored by `claude-maintenance[bot]` (which `/development:maintenance`
opens in Phase 4 of #89) start at `HIGH` confidence and can `APPROVE`
directly when CI is green and there are zero new tool findings. The
maintenance pipeline already ran tests + tool-specific verification on
the worktree before opening the PR, so the Approver's job on those is
mainly a sanity check.

## API stability coupling

When [`#174`](https://github.com/timo-jakob/timos-claude-code-plugins/issues/174)'s
`api-stability` workflow is also installed (gated by
`pyproject.toml [project]` presence — see
[`api-stability.md`](./api-stability.md)), the Approver reads
`griffe-findings.json` from that workflow's artifact in step 4 above.

The relationship between the gate's bypass and the Approver's per-type
rules is deliberate:

| Layer | When breaking changes are allowed | What it checks |
| --- | --- | --- |
| Gate (CI) | Major version bumped OR title has `!` | Binary: was the break declared? |
| Approver (this agent) | Depends on PR type — `feat!:` allows it; `refactor:`, and any type the policy judges as a `refactor:` PR, does not | Type-aware: does this kind of PR even have permission to break? |

The gate is the deterministic enforcement; the Approver is the
type-aware nuance. Both layers exist on purpose.

## Output: review body + hidden JSON

The review body is markdown structured as:

```markdown
## Verdict: <APPROVE | REQUEST_CHANGES | COMMENT (with reservations)>

**PR type detected:** <type>
**Confidence:** <HIGH | MEDIUM | LOW>

### Summary
...

### Findings
- <category>: <title> [<file:line>]
  <detail>

### Top risks
- <risk 1>
- <risk 2>
- <risk 3>

### Calibration
- Started HIGH.
- Dropped to MEDIUM because <reason>.
- ...

---

<!-- claude-approver:findings
{
  "approver_version": "v1",
  "language": "python",
  "dimensions": ["bugs", "security", "performance", "code_quality", "tests", "resilience"],
  "started_at": ...,
  "verdict": "...",
  "confidence": "...",
  "type_detected": "...",
  "findings": [ ... ]
}
-->
```

The hidden HTML-comment JSON block at the bottom is **load-bearing** —
it is what `/development:maintenance` parses on the next maintenance run
to re-dispatch the right triage agents on `REQUEST_CHANGES` verdicts.
Don't strip it; don't reformat it; don't substitute prose for it.

### JSON schema

```json
{
  "approver_version": "v1",
  "language": "python",
  "dimensions": ["bugs", "security", "performance", "code_quality", "tests", "resilience"],
  "started_at": 1791108000,
  "verdict": "APPROVE | REQUEST_CHANGES | COMMENT",
  "confidence": "HIGH | MEDIUM | LOW",
  "type_detected": "feat | fix | refactor | perf | chore_deps | chore_deps_major | chore_runtime | security | docs | test | ci | chore | revert | hotfix | ambiguous",
  "findings": [
    {
      "category": "test_quality | api_stability | coverage | baseline | type_ambiguity | feat_no_linked_issue | risk | type_policy | approver_permission | …",
      "dimension": "bugs | security | performance | code_quality | tests | resilience | null",
      "title": "Short headline",
      "detail": "Multi-line markdown explanation citing the policy clause that drove this finding.",
      "suggested_agent": "python-coverage-improver | python-semgrep-triage | python-sonar-triage | python-code-scanning-triage | null",
      "file": "path/to/file.py",
      "line": 42
    }
  ]
}
```

`language`, `dimensions` and `started_at` are run metadata for approver
telemetry (#1231): `language` is `python`, `dimensions` lists the lenses the
risk register walks, in walk order, in full on every block (the hotfix and
refusal blocks too), and `started_at` is the unix seconds the
agent recorded at its first step. `collect-approver-telemetry.zsh` reads
them back from the posted review; no verdict, finding or calibration
reads them.

`dimension` is not a closed enum: the values above are the
`/development-python:review` panel's dimensions as it ships today, and
the panel's dimension table is authoritative — a lens added there is
legal here on arrival (#1147).

Every JSON finding has a counterpart in the prose; the prose may not
add findings the JSON omits. The JSON is the contract; the prose is
the human view.

### `suggested_agent` mapping

Determines which triage agent `/development:maintenance` dispatches
when re-ingesting findings in Phase 4 of #89:

| Category | Suggested agent | Rationale |
| --- | --- | --- |
| `test_quality` | `python-coverage-improver` | Same skill writes meaningful tests as fixes bad ones |
| `coverage` | `python-coverage-improver` | Direct match |
| `baseline` (Sonar findings) | `python-sonar-triage` | Category matches scanner |
| `baseline` (semgrep findings) | `python-semgrep-triage` | Category matches scanner |
| `baseline` (CodeQL / Code Scanning alerts) | `python-code-scanning-triage` | Category matches scanner |
| `api_stability` | `null` | Author must decide on intent — no auto-fix |
| `feat_no_linked_issue` | `null` | Author needs to link the issue |
| `type_ambiguity` | `null` | Author needs to rename the PR |
| `risk` | `null` | Judgement-only |
| `type_policy` (e.g. hotfix) | `null` | Human review required |
| `approver_permission` | `null` | Operator re-accepts the App grant |

## Hard-fail conditions (refuses to run)

The agent exits non-zero with a clear `stderr` message and **does NOT
post a review** when:

- `.claude/approver-policy.md` is missing.
- `gh` is not on `PATH`.
- `GH_TOKEN` is unset or empty.
- `PR_NUMBER` or `REPO` are unset.

These are operator errors, not PR problems. Surfacing them as review
verdicts would be wrong — the operator needs to fix their setup
(registration, Keychain, `gh` auth), not the PR author.

## Refusal patterns (will NOT do)

- **Never approve a PR not actually evaluated.** If a tool the
  evaluation depends on failed mid-run (gh, jq, git), the verdict is
  `REQUEST_CHANGES` with a finding describing the failure, never
  `APPROVE` with reduced confidence. (A failed *cheap check* is not
  this: a step-5 tooling failure is noted and skipped, per step 5,
  because CI already verified the tree. It is not the
  `REQUEST_CHANGES` case. An import that fails at collection is such a
  tooling failure, of a dependency the PR adds or bumps or of the
  project's own package alike.)
- **Never post a duplicate review on the same head SHA.** If a previous
  Approver review with the same verdict on the current head SHA already
  exists, the agent exits 0 silently — re-running the skill on an
  unchanged PR doesn't need a redundant review. (A fresh run *may*
  supersede a prior COMMENT/REQUEST_CHANGES when its blocking condition
  has since been addressed.)
- **Never modify the PR branch.** The agent is review-only. Even if it
  spots a one-line fix, its output is a finding, not a commit. Pushes
  to PR branches come from `/development:maintenance` (in Phase 4 of
  #89), not from here.
- **Never approve `hotfix:` PRs.** Always `REQUEST_CHANGES` with "human
  review required."

## Cost expectations

Fable, ~50–150 K tokens per PR depending on diff size and how many
test bodies the agent reads. The model is deliberately the
high-judgement tier because the questions (is this test meaningful?
does the implementation match the story? what could still go wrong?)
are not mechanical. The Approver runs only after every other gate is
green, so the per-PR Fable cost is bounded by the rate at which PRs
reach the all-green state — typically once per PR per push, not per
push.

## Related

- `/development:maintenance` reads the hidden JSON block from this
  agent's most recent review and re-dispatches the triage agents listed
  under `suggested_agent`. The JSON schema above is the contract.
- `/development-python:approve` is the invocation path (epic #476):
  user-triggered, token minted locally, verdict posted as the Approver
  App. It takes an optional PR number and nothing else — the
  `--dry-run` flag is **Go-only** today (`/development-go:approve`), so
  every Python invocation posts.
- The end-to-end validation of the local flow ran against
  `ai-doc-organizer` (#487): COMMENT-with-reservations and APPROVE
  paths both exercised for real, merge completed on the locally posted
  review alone.
- The operator-facing adoption guide, troubleshooting, and worked
  examples live in
  `development/skills/bootstrap/docs/APPROVER.md`.
