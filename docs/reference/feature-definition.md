# Feature definition format

A Feature definition (`feature-definition/v1`) says what one Feature is for, who it serves, the scenario it enables
and the behaviour that shows it works. `/product:define-feature` writes it
([Define a Feature](../how-to/define-a-feature.md)), and the technical stage of `/development:refine-issue` builds
its stories from it ([Make a Feature ready](../how-to/make-a-feature-ready.md)). This page is the lookup; the
authoritative contract is ARCHITECTURE.md's
[Feature definition contract](https://github.com/timo-jakob/timos-claude-code-plugins/blob/main/ARCHITECTURE.md#feature-definition-contract-feature-definitionv1).

## The file

- **Path:** `docs/product/features/<issue>/definition.md`, in the repository where the Feature's issue is filed.
  `<issue>` is that issue's number. A Feature's other product documents, its mockups for one, share the directory.
- **One source.** The issue body carries one link line to the file and no copy of its content, so the definition
  changes only through a pull request.
- **Two layers.** The prose sits between `<!-- feature-definition:prose:start -->` and
  `<!-- feature-definition:prose:end -->` and is what people read. A collapsed `<details>` block after it holds one
  fenced `json` object, the machine-readable mirror the tools read. The prose sections are the writer's to choose.
- **Rendered** to a PDF and an ePub under `dist/product/` by the `product` plugin's renderer.

## The block's fields

| Field | Value |
| --- | --- |
| `schema` | `"feature-definition/v1"` |
| `provenance` | `generated_by`, `generated_at`, and `prose_sha256`, the hash of the prose between the sentinels |
| `issue` | the Feature's issue number, equal to the name of its directory |
| `title` | the Feature's title |
| `personas` | at least one persona id from the repository's persona registry |
| `problem` | `statement`, why the Feature exists in the user's terms, and `serves`, at least one charter id: `V-<n>` for a value, `S-<n>` for a scope item |
| `use_case` | `actor`, `goal` and `scenario`, told outside-in |
| `acceptance_criteria` | at least one `{ "id": "AC-<n>", "text" }`, each stating behaviour a user can observe |
| `non_functional` | `{ "id": "NF-<n>", "target", "measure", "reason" }` entries; may be empty |
| `out_of_scope` | what the Feature leaves out; may be empty |
| `extensions` | the one extension point: keys other epics add and validate themselves; may be empty |
| `gate` | the product gate's verdict, `{ "verdict", "sha256", "charter_version", "judged_at" }`, or `null` until the gate has run |

An acceptance criterion names no file, module, library, table or wiring. The validator cannot judge that; the product
gate does.

## The validator's rules

`product/scripts/validate-feature-definition.zsh <definition.md>` checks one definition. It exits 0 and prints
`feature-definition: valid`, or exits 1 with one stderr line `feature-definition: <rule>: <detail>` per violation,
every violation and not only the first. It exits 2 on a usage error, an unreadable file, or a check that cannot
complete, none of which is a verdict on the definition. It reads the charter (`docs/product/charter.md`) and the
persona registry (`docs/personas.md`) of the repository holding the definition, a linked docs submodule included.

| Rule | A violation |
| --- | --- |
| `schema` | the layout or the block's shape breaks the contract: the sentinels, the `<details>` block, the `schema` value, a field of the wrong type, a digest that is not 64 lowercase hex digits, a gate verdict other than `defined` or `needs-work` |
| `stale-prose` | `provenance.prose_sha256` does not match the prose |
| `missing-field` | a required field that is absent, `null` (except `gate`) or empty, or an empty `personas`, `problem.serves` or `acceptance_criteria` |
| `bad-id-shape` | a criterion id that is not `AC-<n>`, a target id that is not `NF-<n>`, or a `serves` id that is not `V-<n>` or `S-<n>` |
| `duplicate-id` | an id used more than once among the criteria and the targets |
| `unresolved-serves` | a `serves` id the charter does not have, active or retired |
| `unknown-persona` | a `personas` id the persona registry does not have |
| `issue-mismatch` | a block `issue` that is not the name of the file's directory |

Keys under `extensions` are never checked by the validator.

## The gate, the stamp and the Defined check

| Part | What it does |
| --- | --- |
| `definition-gate` agent | judges a valid definition from the product side only and returns `defined`, `needs-work` or `cannot-judge`, with findings; it writes nothing |
| `product/scripts/stamp-definition-gate.zsh --file <definition.md> --verdict-file <verdict.json>` | the one writer of `gate`: the verdict, the content digest and the charter version. Exit 0 stamped, 2 usage or a check that cannot complete, 3 the file fails the validator and is left unchanged |
| `product/scripts/feature-defined.zsh --repo-dir <dir> --issue <N> [--ref <ref>]` | reads the definition at `<ref>`, `origin/HEAD` by default, never the working tree. Exit 0 Defined, 1 not Defined with a reason, 2 usage, 3 a git failure |

**A Feature is Defined** only when a valid definition whose gate verdict is `defined` and whose `gate.sha256` matches
its content is on the default branch. The not-Defined reasons, first match wins:

| Reason | When |
| --- | --- |
| `missing` | no definition at the ref |
| `invalid` | the definition fails the validator |
| `not-gated` | `gate` is `null` |
| `stale-gate` | the content was edited after the gate ran |
| `needs-work` | the gate's verdict is `needs-work` |

## Example

An invented Feature for Courtside, an invented court-booking product: one persona (`ines-club-player`), three
criteria, one non-functional target and one `extensions` key. Its ids resolve against the Courtside charter and
persona registry in this repository's test fixtures (`tests/fixtures/product-feature-definition/`), and the file below
passes the validator and the Defined check there.

````markdown
# See the week's free courts

Generated by `/product:define-feature`.

<!-- feature-definition:prose:start -->
## Problem

Ines plans her week on Sunday evening. Today she cannot see which courts are
free later in the week without opening each day in turn, so she gives up and
books nothing. This Feature serves V-2 and S-2 of the charter.

## Use case

Ines opens Courtside, sees every court's free slots for the next seven days on
one screen, and holds the Thursday slot she wants.

## Acceptance criteria

- **AC-1** A member sees every free slot of the next seven days on one screen.
- **AC-2** A slot another member holds is shown as taken, never as free.
- **AC-3** A member can hold a free slot straight from that screen.

## Non-functional targets

- **NF-1** The week's slots appear within one second of opening the screen,
  measured at the 95th percentile on a 4G connection, because members check
  the week in a spare moment.

## Out of scope

- Slots more than seven days ahead.
- Courts at a second club.
<!-- feature-definition:prose:end -->

<details>
<summary>machine-readable definition (<code>feature-definition/v1</code>) — generated, do not hand-edit</summary>

```json
{
  "schema": "feature-definition/v1",
  "provenance": {
    "generated_by": "feature-definer via /product:define-feature",
    "generated_at": "2026-12-19T09:00:00Z",
    "prose_sha256": "22edd3b36721f7724b4dc0729581fd38829ae2296e6a8e00a6b0e60c93d281c5"
  },
  "issue": 14,
  "title": "See the week's free courts",
  "personas": ["ines-club-player"],
  "problem": {
    "statement": "A member cannot see the week's free courts at once, so she books nothing.",
    "serves": ["V-2", "S-2"]
  },
  "use_case": {
    "actor": "ines-club-player",
    "goal": "find and hold a free court for later in the week",
    "scenario": "Ines opens Courtside, sees the next seven days' free slots on one screen and holds Thursday's."
  },
  "acceptance_criteria": [
    { "id": "AC-1", "text": "A member sees every free slot of the next seven days on one screen." },
    { "id": "AC-2", "text": "A slot another member holds is shown as taken, never as free." },
    { "id": "AC-3", "text": "A member can hold a free slot straight from that screen." }
  ],
  "non_functional": [
    {
      "id": "NF-1",
      "target": "the week's slots appear within one second of opening the screen",
      "measure": "95th percentile on a 4G connection",
      "reason": "members check the week in a spare moment"
    }
  ],
  "out_of_scope": ["Slots more than seven days ahead.", "Courts at a second club."],
  "extensions": { "has_ui": true },
  "gate": {
    "verdict": "defined",
    "sha256": "9456e53e9f8b0a4889c3f4985a666094fd3c91b00593e05d10b2a1a9a1e21757",
    "charter_version": "f6a605611f613f908846aeb571f6a3a16166e7d0d0bf1f1598b3d82fdc8ca4a0",
    "judged_at": "2026-12-19T09:05:00Z"
  }
}
```

</details>
````
