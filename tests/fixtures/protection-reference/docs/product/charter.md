# Pawprint charter

An invented charter for the protection-assessor's reference product (#3272).
Pawprint is not a real product.

<!-- charter:prose:start -->
## Summary

Pawprint runs the front desk and the records of small veterinary practices:
bookings, pet histories and care-plan payments, in one web app.

## Purpose and background

Small practices keep paper cards and a phone diary. Pawprint gives every
practice the same app, hosted once for all of them, so a two-vet practice pays
for what a hospital would build.

## Who it serves

Front-desk staff who book and take payments (`dana-reception` in the
[persona registry](../personas.md)).

## Values

- **V-1** A vet always sees a pet's full history before treating it.
- **V-2** One practice never sees another practice's owners or pets.

## What we build

- **S-1** Bookings and the day's calendar.
- **S-2** Pet medical records with prescriptions.
- **S-3** Care plans paid by direct debit.

## What we deliberately don't build

- **NG-1** No owner-facing app. Owners phone the practice.

## Direction changes

None yet.
<!-- charter:prose:end -->

<details>
<summary>machine-readable charter (<code>charter/v1</code>) — generated, do not hand-edit</summary>

```json
{
  "schema": "charter/v1",
  "provenance": {
    "generated_by": "charter-definer via /product:define-charter",
    "generated_at": "2026-11-20T10:00:00Z",
    "prose_sha256": "67393298b678489a0c12735368e3b5c1101827e295dd8eec66e486a6a6a903df"
  },
  "title": "Pawprint charter",
  "appendices": [],
  "purpose": "Run the front desk and the records of small veterinary practices in one web app.",
  "background": "Hosted once for every practice, so a two-vet practice pays for what a hospital would build.",
  "serves": ["dana-reception"],
  "values": [
    { "id": "V-1", "status": "active", "statement": "A vet always sees a pet's full history before treating it." },
    { "id": "V-2", "status": "active", "statement": "One practice never sees another practice's owners or pets." }
  ],
  "scope": [
    { "id": "S-1", "status": "active", "statement": "Bookings and the day's calendar." },
    { "id": "S-2", "status": "active", "statement": "Pet medical records with prescriptions." },
    { "id": "S-3", "status": "active", "statement": "Care plans paid by direct debit." }
  ],
  "non_goals": [
    {
      "id": "NG-1",
      "status": "active",
      "statement": "No owner-facing app.",
      "rationale": "Owners phone the practice."
    }
  ],
  "direction_changes": []
}
```

</details>
