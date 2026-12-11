# Personas

An invented registry for the protection-assessor's reference product (#3272):
the people who use Pawprint, a booking and records app for veterinary practices.
Nothing here describes a real product.

<!-- personas:prose:start -->
## Dana, the practice receptionist (`dana-reception`)

- **Kind:** end-user
- **Role:** books appointments and takes payments at the front desk of a small practice
- **Goals:** find an owner by phone number in seconds; fill the day's calendar
- **Failure costs:** a lost booking is an owner who walks to the next practice
- **Proficiency:** fluent with the web app, not technical
- **Context:** a shared desktop at the front desk, interrupted constantly
- **Data traits:** owner phone numbers like `+49 170 5550123`; pet names like `Biscuit`
- **Primary for:** bookings
<!-- personas:prose:end -->

<details>
<summary>machine-readable personas (<code>personas/v1</code>) — generated, do not hand-edit</summary>

```json
{
  "schema": "personas/v1",
  "provenance": {
    "generated_by": "persona-definer via /product:define-personas",
    "generated_at": "2026-11-20T09:00:00Z",
    "prose_sha256": "db30359bad4af3324c8bf320416430eec9e16ae24642c2d3ada3c8480156355b"
  },
  "personas": [
    {
      "id": "dana-reception",
      "name": "Dana, the practice receptionist",
      "kind": "end-user",
      "role": "books appointments and takes payments at the front desk of a small practice",
      "goals": ["find an owner by phone number in seconds", "fill the day's calendar"],
      "failure_costs": ["a lost booking is an owner who walks to the next practice"],
      "proficiency": "fluent with the web app, not technical",
      "context": "a shared desktop at the front desk, interrupted constantly",
      "data_traits": [
        { "field": "owner_phone", "shape": "an international mobile number", "example": "+49 170 5550123" }
      ],
      "primary_for": ["bookings"]
    }
  ]
}
```

</details>
