# Free a held court

An invented Feature definition for the feature-definition validator's tests
(#3598). Courtside is not a real product. The tests copy this file to
`docs/product/features/12/definition.md` in a throwaway repo, beside the
Courtside charter and persona registry.

<!-- feature-definition:prose:start -->
## Problem

Ines holds a court on the bus home, then her partner cancels. Today the court
stays held until the slot ends, so another member drives over for nothing. This
Feature serves V-1 and S-1 of the charter.

## Use case

Ines opens her bookings, picks the held court and frees it. Anyone looking at
the week's slots sees it free at once.

## Acceptance criteria

- **AC-1** A member can free a court she holds, up to the start of its slot.
- **AC-2** A freed slot shows as free to every member within five seconds.
- **AC-3** A member cannot free a court another member holds.

## Non-functional targets

- **NF-1** Freeing a court completes within two seconds on a 3G connection,
  measured at the 95th percentile, because members free courts on the move.

## Out of scope

- Moving a booking to another slot.
- Freeing a court on someone else's behalf.
<!-- feature-definition:prose:end -->

<details>
<summary>machine-readable definition (<code>feature-definition/v1</code>) — generated, do not hand-edit</summary>

```json
{
  "schema": "feature-definition/v1",
  "provenance": {
    "generated_by": "feature-definer via /product:define-feature",
    "generated_at": "2026-12-02T10:00:00Z",
    "prose_sha256": "37fc08df69eb6445c367ce4e12c42678d7c672c6e49ea3d9973ad5843438069b"
  },
  "issue": 12,
  "title": "Free a held court",
  "personas": ["ines-club-player"],
  "problem": {
    "statement": "A court a member no longer needs stays held, so another member drives over for nothing.",
    "serves": ["V-1", "S-1"]
  },
  "use_case": {
    "actor": "ines-club-player",
    "goal": "free a court she no longer needs",
    "scenario": "Ines opens her bookings, picks the held court and frees it; the slot shows free to everyone."
  },
  "acceptance_criteria": [
    { "id": "AC-1", "text": "A member can free a court she holds, up to the start of its slot." },
    { "id": "AC-2", "text": "A freed slot shows as free to every member within five seconds." },
    { "id": "AC-3", "text": "A member cannot free a court another member holds." }
  ],
  "non_functional": [
    {
      "id": "NF-1",
      "target": "freeing a court completes within two seconds",
      "measure": "95th percentile on a 3G connection",
      "reason": "members free courts on the move"
    }
  ],
  "out_of_scope": ["Moving a booking to another slot.", "Freeing a court on someone else's behalf."],
  "extensions": {
    "has_ui": true
  },
  "gate": {
    "verdict": "defined",
    "sha256": "1111111111111111111111111111111111111111111111111111111111111111",
    "charter_version": "2026-12-01T09:00:00Z",
    "judged_at": "2026-12-02T10:05:00Z"
  }
}
```

</details>
