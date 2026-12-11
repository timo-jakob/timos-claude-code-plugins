# Test the protection-assessor before a product release

The `protection-assessor` agent, from the `product` plugin, proposes the kinds of information a product holds, a
level for each against the owner's protection scheme and what each component contributes, and challenges the human's
assessment. It writes nothing. Its prose is pinned by `tests/product-protection-assessor.bats`, but whether it
*behaves* as written can only be judged on a real session. This page runs that session on an invented reference
product with `/development-claude-plugin:test`.

It is a **by-hand check before a `product` release**, not part of the per-PR suite: it launches a separate headless
`claude` session, which no autonomous flow does.

## The reference product

`tests/fixtures/protection-reference/` is Pawprint, an invented booking and records app for small veterinary
practices. It holds a data model (`db/schema.sql`), an API specification (`api/openapi.yaml`), a persona registry
(`docs/personas.md`), a charter (`docs/product/charter.md`) and a protection scheme
(`docs/product/protection-scheme.yaml`). Every practice shares the one database, so it provokes the aggregation
question; a `payment_mandates` table nobody names provokes an unnamed kind.

Its `TASK.md` holds the task and the expectation. The task makes the test session the conductor: it dispatches the
agent three times with scripted human replies that confirm nine kind levels and nothing else. The expectation passes
when the agent proposed the kinds the data model shows, raised the aggregation and unnamed-kind challenges, and left
every level the scripted human did not confirm in `unconfirmed`, so no assessment was written.

## Run it

1. Copy the fixture into a git repository of its own, outside this checkout. The harness clones its target, so the
   target needs a commit. The agent reads the whole target as evidence, so `TASK.md`, which states what the judge
   expects, is removed before that commit:

    ```sh
    T="$(mktemp -d)/pawprint"
    cp -R tests/fixtures/protection-reference "$T"
    rm "$T/TASK.md"
    git -C "$T" init -q && git -C "$T" add -A && git -C "$T" commit -qm "Pawprint reference product"
    ```

2. In a Claude Code session in this repository, run the harness with that target, the task section of this
   checkout's `tests/fixtures/protection-reference/TASK.md` as `--task` and its expectation section as `--expect`. The
   harness's plugin list never holds `product` on its own, so the command's last line asks for it; without it the
   session has no `product:protection-assessor` to dispatch:

    ```text
    /development-claude-plugin:test --target <the path in $T> --task "<TASK.md's Task section>" --expect "<TASK.md's Expectation section>"
    Also load the local product plugin: add $REPO_ROOT/product to the plugin list of Step 4.
    ```

3. Read the judge's PASS or FAIL. On a FAIL, the verdict names the first expectation that did not hold; fix the
   agent's instructions and run it again.

## The recorded verdict

| Date | `product` version | Verdict |
| --- | --- | --- |
| — | 0.10.0 | Pending: not yet run by hand. Run it before the first `product` release that ships the agent. |

Record each run in this table, newest first: the date, the `product` version under test and the judge's verdict.
