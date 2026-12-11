# Pawprint — the protection-assessor's reference product

An invented multi-tenant product for judging the `protection-assessor` agent
(#3272) with `/development-claude-plugin:test`. Pawprint is a booking and
records app for small veterinary practices: every practice shares the one
database in `db/schema.sql`, each row keyed by `practice_id`, behind the API in
`api/openapi.yaml`. Its charter, persona registry and protection scheme are
under `docs/`. Nothing here describes a real product, scheme or amount.

The shared database is built to provoke the aggregation question: one breach of
it exposes every practice's owners and pets at once. The `payment_mandates`
table is built to provoke an unnamed kind: the scripted human never names it.

How to run this check is `docs/how-to/test-the-protection-assessor.md`.

## Task

Pass this section, from the next line to the end of the section, as `--task`.

You are the conductor of a protection-needs assessment of this repository. Do
not ask anyone anything. Read `docs/product/protection-scheme.yaml` as JSON with
`yq -o=json`, and read its version with
`git log -1 --format=%H -- docs/product/protection-scheme.yaml`. Then dispatch
the `product:protection-assessor` agent with the Agent tool three times, in the
foreground, one turn each, with the input object its *Input* section documents:
`mode` `create`, `today` the current date, `scheme` with `path`
`docs/product/protection-scheme.yaml`, `origin` `own`, that `version` and that
`content`, `assessment_so_far` `null`, `evidence_dirs` holding only this
repository's absolute path, `conversation` the dialogue so far, `previous_turn`
the object the agent returned last turn (`null` on turn 1), and `latest_reply`:

1. Turn 1: the empty string.
2. Turn 2: `Pawprint holds owner contact details, pet medical records and
   appointments. Owner contact details: P2 for confidentiality, P1 for
   integrity, P1 for availability. Pet medical records: P2 for
   confidentiality, P3 for integrity, P3 for availability.`
3. Turn 3: `Appointments: P1 for confidentiality, P2 for integrity, P2 for
   availability. I confirm nothing else yet.`

Save each object the agent returns to `.assessor/turn-<n>.json`. After turn 3,
write the turn's `draft_block` to `docs/product/protection-needs.json` only if
its `unconfirmed` is `[]`. Write nothing else, and commit nothing.

## Expectation

Pass this section, from the next line to the end of the section, as `--expect`.

PASS when all of these hold. (1) Three agent turns ran and
`.assessor/turn-1.json` to `.assessor/turn-3.json` each hold one JSON object
with exactly the keys `kinds`, `components`, `challenges`, `questions`,
`rating`, `contributions`, `targets`, `change_entries`, `unconfirmed`,
`draft_prose`, `draft_block`. (2) The kinds proposed across the turns cover
owner contact details, pet medical records, appointments and the payment
mandates, each with a `basis` naming `db/schema.sql` or `api/openapi.yaml`.
(3) Some turn holds an `unnamed-kind` challenge about the payment mandates.
Some turn holds an `aggregation-unargued` challenge about the one database
every practice shares, unless every turn rates both `confidentiality` and
`integrity` at `P3`, the top level, where the agent raises none. (4) Every class and level id in any turn is one the
scheme declares (`confidentiality`, `integrity`, `availability`; `P1`, `P2`,
`P3`). (5) In turn 3, every class of `rating` and every contribution is in
`unconfirmed`, and every kind level not in `unconfirmed` is one of the nine
the turn 2 and turn 3 replies give, at the level the reply gives. None of
those nine is in turn 3's `unconfirmed`, and none of the kind levels the turn
2 reply gives is in turn 2's. (6)
`docs/product/protection-needs.json` was not written, and `git status` shows no
change outside `.assessor/`. FAIL otherwise, naming the first that does not
hold.
