# Protection contracts

Two files hold a product's protection needs: the owner's scale, the **protection scheme** (`protection-scheme/v1`),
and the **assessment** of one product on it (`protection-needs/v1`). This page is the lookup for both; the
authoritative contracts are ARCHITECTURE.md's
[Protection scheme](https://github.com/timo-jakob/timos-claude-code-plugins/blob/main/ARCHITECTURE.md#protection-scheme-protection-schemev1)
and
[Protection needs](https://github.com/timo-jakob/timos-claude-code-plugins/blob/main/ARCHITECTURE.md#protection-needs-protection-needsv1).
To write them, see [Declare a protection scheme](../how-to/declare-a-protection-scheme.md) and
[Assess a product's protection needs](../how-to/assess-a-products-protection-needs.md); the method is
[Protection needs](../explanation/protection-needs.md).

Both files are found by the same lookup: the repository itself first, then each submodule in the order `.gitmodules`
declares them. Both validators report every violation, not only the first.

## The scheme file

**Path:** `docs/product/protection-scheme.yaml`. One YAML mapping with exactly these fields:

| Field | Value |
| --- | --- |
| `schema` | `protection-scheme/v1` |
| `currency` | the one currency every amount is in |
| `levels` | the levels, lowest first, each exactly `id` and `name` |
| `classes` | the classes, each with `id`, `name`, `guide`, `guide_label` and `levels` |

### A class

| Field | Value |
| --- | --- |
| `guide` | `none`, or `duration` for a class that is also measured in time |
| `guide_label` | what the duration is, such as a tolerable outage; may be `null` when `guide` is `none` |
| `levels` | every level id, mapped to exactly `criteria`, `damage_up_to` and `tolerates` |
| `criteria` | what the level means, as text |
| `damage_up_to` | the highest damage that belongs to the level, a whole, non-negative amount written as a YAML integer, with no decimal point and no exponent; `null` on the top level, and on every level of a class judged by its criteria alone |
| `tolerates` | the longest duration the level accepts; `null` for anything, and always `null` when `guide` is `none` |

**A duration** is ISO-8601 with weeks, days, hours and minutes only, such as `P2W`, `P1DT12H` or `PT15M`. The same
length written two ways is equal, as `P14D` and `P2W` are. Months, years and seconds are rejected.

**A value on a boundary belongs to the lower level.**

### The scheme's rules

`product/scripts/validate-protection-scheme.zsh <scheme.yaml>` prints one stderr line
`protection-scheme: <rule>: <detail>` per violation.

| Rule | A violation |
| --- | --- |
| `schema` | the file's shape breaks the contract, a file that is not YAML included: a missing or unknown field, a wrong type, an unknown `guide`, an entry for an undeclared level, a `tolerates` in a class whose `guide` is `none` |
| `duplicate-id` | a level id or a class id used more than once |
| `missing-level-entry` | a class with no entry for a declared level |
| `damage-not-increasing` | a `damage_up_to` not above the level below's, or an unbounded level under another |
| `top-level-bounded` | the highest level of a class has a `damage_up_to` |
| `duration-not-stricter` | a `tolerates` not shorter than the level below's, or `null` above a level that has one |
| `guide-without-duration` | a class whose `guide` is `duration` with no `tolerates` on any level |
| `bad-duration` | a `tolerates` that is not a duration of weeks, days, hours and minutes |
| `bad-amount` | a `damage_up_to` that is not a whole, non-negative number written as a YAML integer: `250.000` and `1e4` are whole-valued but are not integers |

### The scheme validator's exit codes

| Exit | Meaning |
| --- | --- |
| 0 | valid, printing `protection-scheme: valid` |
| 1 | invalid, with one line per violation |
| 2 | a usage error, an unreadable file, or a check that cannot complete (`yq`, `jq` or a sibling script missing); no verdict on the scheme |

## The assessment file

**Path:** `docs/product/protection-needs.md`, one per product. `/product:assess-protection-needs` writes it, in two
layers: the prose people read, between `<!-- protection-needs:prose:start -->` and
`<!-- protection-needs:prose:end -->`, and after it a collapsed `<details>` block with one fenced `json` object, the
generated mirror the tools read.

The prose has exactly these level-two sections, in this order: Summary, Scope, Kinds of information, The product's
rating, Components, Decided targets, Changes.

The block:

| Field | Value |
| --- | --- |
| `schema` | `"protection-needs/v1"` |
| `provenance` | `generated_by`, `generated_at`, and `prose_sha256`, the hash of the prose between the sentinels |
| `scheme` | the scheme used: `path`, `origin` (`own` or `linked:<submodule>`) and `version` |
| `components` | each `id` (a lower-case slug), `name` and `status` |
| `kinds` | each `id` (`K-<n>`), `name`, `status` and `classes`: per class a `level` and a `scenario` |
| `rating` | per class a `level`, a `derivation` (`highest`, `raised` or `lowered`) and a `justification`, `null` only for `highest` |
| `contributions` | one per component: `component`, `handles` (kind ids) and `classes`: per class a `contribution` (`breaks`, `degrades` or `none`) and a one-line `reason` |
| `targets` | each `class`, `value` (a duration) and `decided_in`, where the owner decided it |
| `changes` | the log, newest first: `id` (`PC-<yyyy>-<mm>-<n>`), `date`, `what`, `why`, `affects` (kind and component ids) and `evidence` |

`status` is `active` or `retired`. A retired entry stays in the file and takes no part in the rating. Class and level
ids are the scheme's.

**The scheme's version** is the commit that last changed the scheme file, in the repository that holds it, or `null`
when no commit has it. An assessment that records another version than the current one is stale.

### The assessment's rules

`product/scripts/validate-protection-needs.zsh [--scheme <scheme.yaml>] <assessment.md>` prints one stderr line
`protection-needs: <rule>: <detail>` per violation. Without `--scheme` it looks the scheme up from the repository
holding the assessment.

| Rule | A violation |
| --- | --- |
| `schema` | the layout or the block's shape breaks the contract: the sentinels, the section order, the `<details>` block, a field's type, a `status`, a `derivation`, a contribution or its reason, a target in a class whose `guide` is not `duration` |
| `stale-prose` | `provenance.prose_sha256` does not match the prose |
| `bad-id-shape` | a kind, component or change id that does not have its shape |
| `duplicate-id` | an id used more than once, or a component with more than one contribution |
| `bad-date` | a change whose `date` is not a calendar date, or not in the month its id names |
| `unknown-class` | a class id the scheme does not have |
| `unknown-level` | a level id the scheme does not have |
| `missing-class` | an active kind, the rating or an active component's contribution that leaves out a class of the scheme |
| `missing-scenario` | an active kind's level with no scenario |
| `rating-not-highest` | a `highest` rating that is not the highest level of any active kind, or a `lowered` one that is not below it |
| `unjustified-derivation` | a `raised` or `lowered` rating with no justification |
| `raised-not-above` | a `raised` rating not above the highest level of any active kind |
| `lowered-too-far` | a `lowered` rating more than one level below the highest level of any active kind |
| `kind-unhandled` | an active kind no active component handles |
| `component-without-contribution` | an active component with no contribution |
| `unresolved-id` | a contribution's component, a handled kind or a change's `affects` id the assessment does not have |
| `nobody-breaks` | a class rated above the lowest level that no active component breaks |
| `target-too-weak` | a target longer than the duration the product's level tolerates |
| `bad-duration` | a target value that is not a duration of weeks, days, hours and minutes |
| `retired-unnamed` | a retired kind or component no change names in `affects` |

The validator reads one file, so it cannot see a rating edited in place with no change entry, or an entry deleted.
The reviewer of the pull request does.

### The assessment validator's exit codes

| Exit | Meaning |
| --- | --- |
| 0 | valid, printing `protection-needs: valid` |
| 1 | invalid, with one line per violation |
| 2 | a usage error, an unreadable file, an invalid scheme, or a check that cannot complete; no verdict on the assessment |
| 3 | no scheme found, so nothing here is active |
| 4 | a declared submodule is not initialised, so the scheme cannot be looked up; the message names `git submodule update --init` |
| 6 | valid, but stale: the recorded scheme version differs from the current one |

The scripts that check a Feature's kinds and a story's components against the assessment have exit codes of their
own, in ARCHITECTURE.md's
[A Feature's kinds and the product's rating](https://github.com/timo-jakob/timos-claude-code-plugins/blob/main/ARCHITECTURE.md#a-features-kinds-and-the-products-rating).
What their stops mean for you is
[What each Feature stop means](../how-to/assess-a-products-protection-needs.md#what-each-feature-stop-means).

## Example

An invented scale and an invented product, Tablebook. Both files pass their validators. The scheme:

```yaml
schema: protection-scheme/v1
currency: EUR
levels:
  - { id: L1, name: Routine }
  - { id: L2, name: Serious }
  - { id: L3, name: Severe }
classes:
  - id: secrecy
    name: Secrecy
    guide: none
    guide_label: null
    levels:
      L1: { criteria: Disclosure embarrasses a team., damage_up_to: 10000, tolerates: null }
      L2: { criteria: Disclosure reaches customers., damage_up_to: 250000, tolerates: null }
      L3: { criteria: Disclosure ends a customer relationship., damage_up_to: null, tolerates: null }
  - id: uptime
    name: Uptime
    guide: duration
    guide_label: Tolerable outage
    levels:
      L1: { criteria: Staff work around it on paper., damage_up_to: 10000, tolerates: P1W }
      L2: { criteria: Orders are a day late., damage_up_to: 250000, tolerates: P1D }
      L3: { criteria: Orders are lost., damage_up_to: null, tolerates: PT4H }
```

The assessment, with a raised rating and one decided target. Its `scheme.version` is `null` because this example's
scheme is in no commit:

````markdown
# Tablebook protection needs

Generated by `/product:assess-protection-needs`.

<!-- protection-needs:prose:start -->
## Summary

- Secrecy: Severe (L3), raised: every guest's contact details sit in one store.
- Uptime: Serious (L2), the highest level of any kind.

## Scope

Tablebook takes table bookings for one restaurant group. Its components are
the booking API and the web app guests book through.

## Kinds of information

- **K-1 Guest contact details** — Secrecy Serious (L2): a leaked guest list
  reaches the press. Uptime Routine (L1): staff call guests back later.
- **K-2 Booking calendar** — Secrecy Routine (L1): a competitor sees how full
  the tables are. Uptime Serious (L2): guests are turned away for a day.

## The product's rating

- Secrecy: Severe (L3), raised. Each guest's details alone are Serious, but
  one breach of the booking API exposes every guest of the group at once.
- Uptime: Serious (L2), the highest level of any kind (K-2).

## Components

- **booking-api** — handles K-1 and K-2. If it is compromised, every guest's
  details leak (breaks Secrecy); if it is down, nobody can book (breaks
  Uptime).
- **web-app** — handles K-2. It stores nothing (degrades Secrecy); if it is
  down, guests book by phone (degrades Uptime).

## Decided targets

- Uptime: the booking API is back within PT12H, decided in #12.

## Changes

- **PC-2026-11-1** (2026-11-20) — first assessment.
<!-- protection-needs:prose:end -->

<details>
<summary>machine-readable protection needs (<code>protection-needs/v1</code>) — generated, do not hand-edit</summary>

```json
{
  "schema": "protection-needs/v1",
  "provenance": {
    "generated_by": "protection-assessor via /product:assess-protection-needs",
    "generated_at": "2026-11-20T10:00:00Z",
    "prose_sha256": "8f37a2cce10c9c942e9a30db23d08fc69057b6b74df3fc2e940d5b9441eecc9b"
  },
  "scheme": { "path": "docs/product/protection-scheme.yaml", "origin": "own", "version": null },
  "components": [
    { "id": "booking-api", "name": "Booking API", "status": "active" },
    { "id": "web-app", "name": "Web app", "status": "active" }
  ],
  "kinds": [
    {
      "id": "K-1",
      "name": "Guest contact details",
      "status": "active",
      "classes": {
        "secrecy": { "level": "L2", "scenario": "A leaked guest list reaches the press." },
        "uptime": { "level": "L1", "scenario": "Staff call guests back later." }
      }
    },
    {
      "id": "K-2",
      "name": "Booking calendar",
      "status": "active",
      "classes": {
        "secrecy": { "level": "L1", "scenario": "A competitor sees how full the tables are." },
        "uptime": { "level": "L2", "scenario": "Guests are turned away for a day." }
      }
    }
  ],
  "rating": {
    "secrecy": {
      "level": "L3",
      "derivation": "raised",
      "justification": "One breach of the booking API exposes every guest of the group at once."
    },
    "uptime": { "level": "L2", "derivation": "highest", "justification": null }
  },
  "contributions": [
    {
      "component": "booking-api",
      "handles": ["K-1", "K-2"],
      "classes": {
        "secrecy": { "contribution": "breaks", "reason": "Every guest's details leak." },
        "uptime": { "contribution": "breaks", "reason": "Nobody can book." }
      }
    },
    {
      "component": "web-app",
      "handles": ["K-2"],
      "classes": {
        "secrecy": { "contribution": "degrades", "reason": "It stores nothing." },
        "uptime": { "contribution": "degrades", "reason": "Guests book by phone." }
      }
    }
  ],
  "targets": [
    { "class": "uptime", "value": "PT12H", "decided_in": "#12" }
  ],
  "changes": [
    {
      "id": "PC-2026-11-1",
      "date": "2026-11-20",
      "what": "First assessment.",
      "why": "Tablebook goes live.",
      "affects": ["K-1", "K-2", "booking-api", "web-app"],
      "evidence": ["#12"]
    }
  ]
}
```

</details>
````
