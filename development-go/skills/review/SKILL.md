---
name: review
description: Perform a comprehensive Go code review using 6 specialized parallel agents
disable-model-invocation: false
---

You are a senior Go code review orchestrator. The user has requested a comprehensive code review.

**Scope:** $ARGUMENTS

If the scope is empty, review all Go files in the current project. Otherwise, restrict the review to the specified
files, directories, or areas.

**The whole-project fallback is for a standalone invocation only.** When the
**review loop** drives this panel (`/development:resolve-issue` §3.5), the scope
it hands you is a round's `changed_files` — and from round 2 on that is the
*delta* since the previous round, which can legitimately be empty (#1434). An
empty scope from the loop is never a licence to re-review the whole project:
that is exactly the independent-repeat behaviour delta scoping removes, and the
in-diff findings it produced would be consolidated as the round's result. The
loop's caller is required to re-plan or stop rather than run a panel over an
empty delta, so if you are invoked by the loop with nothing in scope, say so and
review nothing — but still write `[]` to this round's findings file. A panel
that produces no file at all is refused as `STALE_FINDINGS`, so the round cannot
be consumed at all; what the driving session does about that is split by cause
in `/development:resolve-issue` §3.5 step 2, and re-running you is only one of
its arms.

**On a DELTA round that `[]` also needs an accounted-for CARRY.** A delta round
claims two things, not one: that nothing changed since the previous round, *and*
that the previous round's fixes landed. An empty scope covers only the first. So
when the plan names a `fix_verification_path` holding at least one entry, do not
write a bare `[]`: account for every carried entry of your own dimension. For each
carried entry report ONE of: confirmed (name the file:line where the fix is), re-raised (name the
file:line and the unchanged text or the passing mutation you observed still
present), unconfirmed (you could not establish either).
Never re-raise on the absence of a fix. A re-raise goes into the findings file
at its original severity, citing the carried entry; an unconfirmed entry goes
into your report only, never into the findings file — the loop, not you, decides
what a carried entry nobody confirmed or re-raised means (#1583).

If you re-raised nothing and found nothing new, `[]` **is** correct — including
when some carried entries are unconfirmed: the triple, not the findings file,
carries the unconfirmed count, and the loop decides what it means. The rule
forbids a `[]` that skipped the verification, not one that reported it.

**Report the triple whenever your own carry is non-empty** — `say in your report that
you confirmed N carried entries, re-raised M and left K unconfirmed, of TOTAL` —
**whatever you write to the findings file**, `[]` or otherwise. That count is the
only thing that tells a caller a result which passed verification from one that
skipped it, so a round that confirms the carry and *also* finds new blockers
still owes it. Omitting it is treated as a failed round.

**Each reviewer is handed only its own dimension's carry (#2010).** Split the
carry with `review-dispatch.zsh split-carry --fix-verification <path>`: it
prints a `{dimension: path}` map (in hook mode the loop exports that map as
`$REVIEW_FIX_VERIFICATION_BY_DIMENSION`), and each reviewer's Fix
verification line names only the path its own dimension maps to. A reviewer
whose dimension is not in the map gets no Fix verification line and reports
no triple, so every carried entry is accounted for by exactly one reviewer,
its owner, and the reviewers' TOTALs sum to the length of the carry. The
caller-slip rule below is judged against the whole-round carry, never
against one dimension's file.

**A `null` or unreadable carry on a round ≥ 2 is a caller slip, not an empty
carry.** Read it from the plan's `fix_verification_path` **or, in hook mode,
from `$REVIEW_FIX_VERIFICATION`** — a hook-mode panel sees no dispatch
descriptor at all, so treating a
null `fix_verification_path` as decisive there would declare every hook-mode
round's carry absent when the loop had in fact passed one. The terminal fires
only when **neither** names a readable carry; then it means
`--fix-verification` was omitted. You
cannot enumerate what to re-raise and have no entry to cite, so do not write
`[]` and do not write a findings file at all: report to the caller that the
carry path was absent or unreadable and that the round could not be verified,
naming `--fix-verification` as what to fix. Absence of the carry is never
evidence of an empty one.

**In hook mode, write the accounting too (#1583).** The loop's hook mode reads
the per-entry records behind your triple from `$REVIEW_FINDINGS.carry.json` — an
array of `{file, dimension, title, confirmed[], re_raised[], unconfirmed[]}`
records, one per carried entry, naming its owning reviewer (#2010) — and
refuses the round (CARRY-UNACCOUNTED) without it whenever the carry is
non-empty. In step mode the driving session assembles the same records from
your per-entry lines and passes them as `--carry-accounting`.

**That `[]` is the DELTA-round rule.** Read `scope_mode` from the round's
dispatch descriptor (in hook mode, `$REVIEW_SCOPE_MODE`). An empty scope on a
**full** round is a different fact: it means the *story diff itself* is empty,
so the story changed nothing. Do **not** write `[]` there — zero blockers on a
full round is the loop's CONVERGED condition, and a run that changed nothing
would converge and open a PR. Report the empty story diff to the caller and
write no findings file.

Exclude generated sources from the review scope — `*.pb.go` and `*.pb.gw.go` are emitted by `buf generate` from the
authoritative `.proto` files, so findings against them are unactionable: the fix belongs in the proto or the codegen
config. Say so if the scope named them explicitly.

## Step 1: Launch All 6 Review Agents in Parallel

Use the Task tool to spawn all 6 agents below **simultaneously in a single message** with `run_in_background: true`.
Each agent is defined in the `agents/` directory and already knows what to look for — just pass the review scope.

Launch these 6 agents in one message:

| Agent | Model | Dimension |
| ------------------------ | ------ | ------------ |
| go-bug-hunter | fable | bugs |
| go-security-reviewer | fable | security |
| go-performance-reviewer | opus | performance |
| go-code-quality | opus | code_quality |
| go-test-reviewer | opus | tests |
| go-resilience-reviewer | opus | resilience |

For each agent, use its name as the `subagent_type` (e.g. `subagent_type: go-bug-hunter`) so it runs on the model
declared in its definition, and pass the prompt below — substituting that agent's **Dimension** (from the table
above) for `{DIMENSION}`, its **name** for `{AGENT NAME}`, and the current review **round** for `{ROUND}` (`1` for a
standalone run). This is where the machine-readable JSON layer is wired in once, for every agent, so the reviewer
definitions stay pure prose:

When the **review loop** drives this panel from round 2 on, its dispatch plan
also carries `fix_verification_path`, and the reviewers must be told about it.
It is the point of a delta round, not decoration: it is the only way a fix that
silently did not land gets re-raised (a delta round cannot re-derive it). Add
the line below only when the plan names a **non-null** path for it — that one
test covers both cases you would otherwise reason about separately: a
standalone run has no descriptor at all, and on round 1 the loop's own caller
passes no `--fix-verification`.
The Fix verification line carries the path the split-carry map (above) gives the
reviewer's **own** dimension, never `fix_verification_path` itself, and is
added only when the map holds that dimension (#2010).

```text
Review scope: {the review scope}
Fix verification (round >= 2): {own_fix_verification_path} — the previous round's blockers. Confirm each one actually landed BEFORE looking for anything new. For each carried entry report ONE of confirmed / re-raised / unconfirmed, as one line keyed by the carry's own spelling — carried entry "<title>" (<file>, <dimension>): confirmed at <file:line> | re-raised (see finding) | unconfirmed — re-raising ONLY what you observed still present, at its ORIGINAL severity, citing the carried entry and the file:line plus the unchanged text or passing mutation in the findings file, even when its file is outside this round's scope; never re-raise on the absence of a fix; a carried omission whose file:line you checked and found unchanged is observed still present, so re-raise it, unless the fix pass added the missing thing there or elsewhere, which confirms the entry at that file:line; when the carried line is null, the file is what you check; unchanged means the missing thing is still missing where you checked, whatever else the fix pass edited in that file, and a site you checked is never the absence of a fix; in this panel a carried omission whose need the fix pass removed (the function, method, call, error return, goroutine, channel, lock, context, type, field, branch, loop, outbound dependency call or its dependency declaration, CI or Makefile step, test or file that required the missing thing is gone, or was rewritten so that nothing is missing any more; a thing only moved or renamed is not gone, so an omission still missing at its new place is re-raised at the carried file with a null line, naming that place, even where the carried section marks the carried file `[DELETED by this story]`, unless its note there is `exists in neither tree`, which stays confirmed; deleting or cutting down a test removes no need while the behaviour it had to cover still stands untested, so that entry is re-raised at the carried file with a null line, naming the untested behaviour, even where the carried section marks that file `[DELETED by this story]`, unless its note there is `exists in neither tree`, which stays confirmed) is confirmed at the file:line that shows it, or at the file when it was deleted, never re-raised. A re-raise is a finding whose file, dimension and title are the carried entry's own spelling (title verbatim) and whose line is the carried line or null, with what you observed in its description — under a different title it is not matched to the carry and the round is refused. Every entry in that file is of your own dimension ("{DIMENSION}", which the identity includes) and is yours alone to account for: no other reviewer is shown it. End your report with the triple: carried: confirmed N / re-raised M / unconfirmed K of TOTAL, where TOTAL is the number of entries in that file.

Analyze all Go code in scope following your instructions. Report every finding using the prose reporting format defined in your agent definition.

Then, after the prose, emit those same findings once more as a single fenced `json` block — a JSON array of finding objects — per the Review finding schema in ARCHITECTURE.md. Each object has exactly: severity (the CRITICAL|WARNING|SUGGESTION tag from the prose), dimension ("{DIMENSION}"), file, line (integer, or null when file-level), title, description, suggested_fix (may be ""), reviewer ("{AGENT NAME}"), round ({ROUND}). Emit [] if you found nothing.
```

**Tell the agents the module's Go version.** Read the `go` directive from the root `go.mod` and include it in the
scope line (e.g. `Review scope: ./internal/... (module go 1.24)`). Several Go review judgements turn on it — most
sharply the per-iteration loop-variable semantics that changed in Go 1.22 (where the same `go func()` capture is a
bug below and correct at or above) and the Go 1.23 timer-collection change that turns a `time.After`-in-loop leak
into a mere allocation nit. Without the version an agent must guess, and a confidently-wrong concurrency finding is
worse than none.

Resolve it explicitly rather than assuming one root module:

- **No root `go.mod`** (a `go.work` workspace, or the scope points inside a submodule) — use the `go` directive of
  the module that actually **contains each scoped path**.
- **The scope spans modules with different directives** — pass a per-module **mapping**, e.g.
  `(module ./svc-a go 1.21; module ./svc-b go 1.24)`, and tell the agents to judge each file by its own module's
  directive. Do **not** collapse them to a single version. Collapsing to the *lowest* looks conservative and is
  the opposite: these gates fire in the false-positive direction, so applying 1.21 semantics to a 1.24 module
  makes the bug-hunter flag a correct loop-variable capture as a CRITICAL race. Collapsing to the *highest*
  suppresses real findings in the older module. Neither is safe; the mapping is.
- **Undeterminable** — say `(go version unknown)` in the scope line. The agents are instructed to state the
  semantics they assumed; that is the honest outcome, and far better than silently defaulting to "latest".

## Step 2: Collect Results

Wait for all 6 background agents to complete. Read each agent's output.

**An agent that fails is not an agent that found nothing.** If one errors, times out, or returns prose with no
fenced `json` block, re-launch that one agent once. If it fails again:

1. Name the missing dimension in the Overview and in Metrics, and
2. **Do not write the findings file at all.** Report the round as **failed** to the caller, naming the dimension
   that did not run.

Step 4's aggregate is only written when all six dimensions completed. This is deliberately blunt because the
machine channel cannot express partial: the #558 finding schema is a flat array of finding objects with no
round-status field, so a five-dimension array written to `findings_path` is byte-indistinguishable from a clean
six-dimension review, and the consolidator would waive the missing dimension's blockers. Writing nothing is not a
safe fallback either — a caller that maps an absent file to `[]` reads that as clean too — which is exactly why the
failure has to be surfaced **to the caller**, not merely recorded in prose. (The schema gap is family-wide, not
Go-specific; it is tracked separately.)

## Step 3: Synthesize the Review

Combine all findings into a single, well-organized review report with this structure:

```text
# Code Review Summary

## Overview
Brief summary of what was reviewed and overall code health assessment.

## Critical Issues
{All CRITICAL findings from all agents, grouped logically}

## Warnings
{All WARNING findings from all agents, grouped logically}

## Suggested follow-ups and capped claims
{Only the SUGGESTION findings that carry a `follow-up:` or `decides:` line, from all agents, grouped logically}

## Metrics
- **Total findings:** X (Y critical, Z warnings, W capped or follow-up suggestions)
- **Carried entries:** confirmed N / re-raised M / unconfirmed K of TOTAL — required
  on any round whose `fix_verification_path` holds entries, whatever this
  report's findings are (#1583, #2010: each entry's outcome is its owning
  reviewer's — confirmed, else re-raised when that re-raise is in the findings
  file, else unconfirmed; reproduce each reviewer's per-entry
  lines under this line — they are the source of the accounting records)
- **Areas reviewed:** Bugs, Security, Performance, Code Quality, Tests, Resilience

## Verdict
One-paragraph overall assessment with the most important action items.
```

Deduplicate findings that multiple agents flagged. If two agents found the same issue, keep the more detailed
version and note that it was flagged by multiple reviewers. Expect genuine overlap on goroutine lifetime: the
bug-hunter frames an unstoppable goroutine as a leak, the performance reviewer frames it as unbounded growth. That
is one issue seen through two lenses — merge it, keeping both framings' detail.

## Step 4: Emit the machine-readable findings file

Alongside the human-readable summary above, aggregate the machine-readable JSON
blocks the agents emitted (schema: ARCHITECTURE.md → *Review finding schema*)
into one findings array for this round — **only when all six dimensions
completed** (Step 2 owns the incomplete case, and it does not reach here). Each
agent emitted a fenced `json` block of finding objects; concatenate them all
into a single flat array. Every finding
already carries its own `reviewer`, `dimension`, and `round`, so this is a plain
concatenation, not a join. Preserve every finding — do not drop the exact-
duplicate lines you merged in the prose; the machine layer keeps them and the
consolidator (#561) deduplicates downstream.

Write that array to the findings file for this round — the path the caller /
orchestrator passed, or `review-findings-round-<round>.json` when none is given
(default `round` 1 when the panel runs standalone). Also include it inline as
one fenced `json` block under a `## Findings (JSON)` heading so a caller reading
stdout can pick it up.

The aggregate is what the consolidator and `jq` consume, e.g.:

```bash
jq '[.[].severity] | group_by(.) | map({severity: .[0], count: length})' \
  review-findings-round-1.json
```
