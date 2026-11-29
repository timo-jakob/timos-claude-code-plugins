# Target architecture format (`target-architecture/v1`)

A **target architecture** states the shape a product's systems are meant to
have, as clauses a decision can cite, with a dated log of how that shape moved.
This page is the lookup reference for writing one. The authoritative contract is
[*Target architecture contract* in ARCHITECTURE.md](https://github.com/timo-jakob/timos-claude-code-plugins/blob/main/ARCHITECTURE.md#target-architecture-contract-target-architecturev1);
how the family decides with it is
[Linked reference documents](../explanation/linked-reference-documents.md).

## Where the file lives

| What | Value |
| --- | --- |
| Path | `docs/architecture/target-architecture.md` |
| Found by | the reference-document lookup: the repo's own file wins; otherwise the first submodule declared in `.gitmodules` that holds the file at the same relative path |
| Checked by | `scripts/reference-docs/validate-target-architecture.zsh <file>`, under the installed `development` plugin's directory (see [The validator](#the-validator)) |

So the file may be the code repo's own, or one in a linked docs repository
(see [Link your reference documents](../how-to/link-your-reference-documents.md)),
where it sits at the same path inside the docs repository.

## The two layers

The file has the same two-layer shape as the persona registry and the product
charter:

1. **The prose**, human-authoritative, between
   `<!-- target-architecture:prose:start -->` and
   `<!-- target-architecture:prose:end -->`. No prose heading is fixed.
2. **The block**, a collapsed `<details>` element after the prose, holding one
   fenced `json` object: the generated mirror of the prose.

The block's `provenance.prose_sha256` is the SHA-256 of the bytes between the two
sentinels, normalised as for the persona registry: line endings to LF, trailing
whitespace stripped from each line, leading and trailing blank lines dropped,
one trailing LF added. The refine-issue skill's `story-spec-prose-hash.zsh`
computes it.

## The block

| Field | Type | Holds |
| --- | --- | --- |
| `schema` | string | `"target-architecture/v1"` |
| `provenance` | object | `generated_by`, `generated_at` (an ISO timestamp) and `prose_sha256` |
| `clauses` | array | the clauses, below |
| `changes` | array | the changes, below |

### A clause

| Field | Type | Holds |
| --- | --- | --- |
| `id` | string | `TA-<n>`, unique in the file, never reused or renumbered |
| `area` | string | a non-empty name for the part of the system the clause governs |
| `status` | string | `active` or `retired` |
| `statement` | string | the clause itself; exactly one of `statement` and `ref` |
| `ref` | object | `{ "path", "anchor", "title" }`: a page of the file's own repository where the clause is already stated, and the link's title; exactly one of `statement` and `ref` |

A `ref` clause is how an existing page, such as an API styleguide, becomes
citeable without being rewritten. A clause is never deleted: one that no longer
holds becomes `retired`, and a change names it in `affects`.

### A change

| Field | Type | Holds |
| --- | --- | --- |
| `id` | string | `TC-<yyyy>-<mm>-<n>`, the year and month of its `date` |
| `date` | string | an ISO calendar date, `YYYY-MM-DD` |
| `from` | string | what held before; a change that introduces a clause says nothing held |
| `to` | string | what holds after |
| `rationale` | string | why the shape moved |
| `affects` | array | the ids of the clauses the change introduced, changed or retired |
| `evidence` | array | issue or PR references; may be empty |

### An example

An invented ferry-booking product with two clauses and one change that
introduces the second (`prose_sha256` is an illustrative digest):

```json
{
  "schema": "target-architecture/v1",
  "provenance": {
    "generated_by": "hand-written",
    "generated_at": "2026-11-20T09:00:00Z",
    "prose_sha256": "4c1e9a7b3d5f2e8c6a0b9d7f5e3c1a2b4d6f8e0c9a7b5d3f1e2c4a6b8d0f9e7c"
  },
  "clauses": [
    { "id": "TA-1", "area": "services", "status": "active",
      "statement": "Booking and boarding are separate services that talk only through the booking API." },
    { "id": "TA-2", "area": "api", "status": "active",
      "ref": { "path": "docs/api-styleguide.md", "anchor": "resource-naming", "title": "API styleguide" } }
  ],
  "changes": [
    { "id": "TC-2026-11-1", "date": "2026-11-20",
      "from": "No rule on resource naming held.",
      "to": "Resource names follow the API styleguide.",
      "rationale": "Two teams named the same resources differently.",
      "affects": ["TA-2"], "evidence": ["#42"] }
  ]
}
```

## The validator

The script ships in the `development` plugin, at
`scripts/reference-docs/validate-target-architecture.zsh` under the installed
plugin's directory. Run it from the root of the repository that holds the file,
with `<development-plugin-dir>` replaced by that directory:

```bash
"<development-plugin-dir>/scripts/reference-docs/validate-target-architecture.zsh" \
  docs/architecture/target-architecture.md
```

It checks one file and reports every violation, not only the first, as one
stderr line each: `target-architecture: <rule>: <detail>`.

| Exit | Meaning |
| --- | --- |
| 0 | valid; stdout is `target-architecture: valid` |
| 1 | invalid; one stderr line per violation |
| 2 | a usage error, an unreadable file, or a check that cannot complete (a missing `jq` or sibling script, a lookup that fails internally): no verdict on the file |

The rules, by the name the validator prints:

| Rule | A violation |
| --- | --- |
| `schema` | the layout or the block's shape breaks the contract: the sentinels, the `<details>` block, a field's type, a clause's `area` or `status` |
| `bad-id-shape` | a clause id that is not `TA-<n>`, or a change id that is not `TC-<yyyy>-<mm>-<n>` |
| `duplicate-id` | an id used more than once |
| `statement-and-ref` | a clause with both `statement` and `ref` |
| `neither-statement-nor-ref` | a clause with neither |
| `retired-unnamed` | a retired clause that no change names in `affects` |
| `unresolved-affects` | an `affects` id the file does not have |
| `ref-missing` | a `ref` path that is not a file of the file's own repository; a path found only in a linked submodule does not count, and the anchor is not checked |
| `bad-date` | a change whose `date` is not a calendar date, or not in the month its id names |
| `stale-prose` | `provenance.prose_sha256` does not match the prose |

The repository a `ref` path is checked against is the git work tree holding the
file: for a file in a linked docs repository, that docs repository.

**What the validator cannot see.** It judges one file alone, so it cannot catch
an active clause reworded in place, a clause deleted, an id renumbered or
reused, or a retired clause named only by the change that introduced it. Those
need the file's history: whoever changes a clause's meaning adds a change, and
the person who approves the pull request reads the diff for each of them.
