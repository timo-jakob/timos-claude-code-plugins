# Courtside charter

An invented charter for the feature-definition validator's tests (#3598).
Courtside is not a real product. The tests copy this file to
`docs/product/charter.md` in a throwaway repo, beside `docs/personas.md` and a
Feature's `docs/product/features/12/definition.md`.

<!-- charter:prose:start -->
## Summary

Courtside books tennis courts at small community clubs from a phone. It shows
what is free, holds a court for a member and frees it again when plans change.

## Purpose and background

Small clubs still book courts on a paper sheet pinned by the door. Members drive
over to find every slot taken. Courtside puts the sheet in their pocket.

## Who it serves

Club members who play a few times a week (`ines-club-player` in the
[persona registry](../personas.md)).

## Values

- **V-1** A booking is never double-booked.
- **V-2** Two taps from opening the app to a held court.

## What we build

- **S-1** Book and cancel a court at one club.
- **S-2** See the week's free slots at a glance.

## What we deliberately don't build

- **NG-1** No payments. Clubs settle fees at the bar.

## Direction changes

No change yet.
<!-- charter:prose:end -->

<details>
<summary>machine-readable charter (<code>charter/v1</code>) — generated, do not hand-edit</summary>

```json
{
  "schema": "charter/v1",
  "provenance": {
    "generated_by": "charter-definer via /product:define-charter",
    "generated_at": "2026-12-01T09:00:00Z",
    "prose_sha256": "f6a605611f613f908846aeb571f6a3a16166e7d0d0bf1f1598b3d82fdc8ca4a0"
  },
  "title": "Courtside charter",
  "appendices": [],
  "purpose": "Book a court at a small club from a phone, in two taps.",
  "background": "Small clubs still book on a paper sheet pinned by the door.",
  "serves": ["ines-club-player"],
  "values": [
    { "id": "V-1", "status": "active", "statement": "A booking is never double-booked." },
    { "id": "V-2", "status": "active", "statement": "Two taps from opening the app to a held court." }
  ],
  "scope": [
    { "id": "S-1", "status": "active", "statement": "Book and cancel a court at one club." },
    { "id": "S-2", "status": "active", "statement": "See the week's free slots at a glance." }
  ],
  "non_goals": [
    {
      "id": "NG-1",
      "status": "active",
      "statement": "No payments.",
      "rationale": "Clubs settle fees at the bar."
    }
  ],
  "direction_changes": []
}
```

</details>
