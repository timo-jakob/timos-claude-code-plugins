# Personas

An invented registry for the feature-definition validator's tests (#3598): the
people who use Courtside, a small court-booking app. Nothing here describes a
real product.

<!-- personas:prose:start -->
## Ines, the club player (`ines-club-player`)

- **Kind:** end-user
- **Role:** plays tennis three evenings a week at a small community club
- **Goals:** hold a court before leaving work; free it when a partner cancels
- **Failure costs:** a wasted drive to a club whose courts are all taken
- **Proficiency:** fluent with phones, not technical
- **Context:** Android, booking on the bus home, often one-handed
- **Data traits:** court names like `Court 3 (clay)`; slots of one hour
- **Primary for:** court-booking
<!-- personas:prose:end -->

<details>
<summary>machine-readable personas (<code>personas/v1</code>) — generated, do not hand-edit</summary>

```json
{
  "schema": "personas/v1",
  "provenance": {
    "generated_by": "persona-definer via /product:define-personas",
    "generated_at": "2026-12-01T09:00:00Z",
    "prose_sha256": "083f12a1b867b7f183b49267220a27e6ec9220c8aa4d47658d71a91bf0cc211d"
  },
  "personas": [
    {
      "id": "ines-club-player",
      "name": "Ines, the club player",
      "kind": "end-user",
      "role": "plays tennis three evenings a week at a small community club",
      "goals": ["hold a court before leaving work", "free it when a partner cancels"],
      "failure_costs": ["a wasted drive to a club whose courts are all taken"],
      "proficiency": "fluent with phones, not technical",
      "context": "Android, booking on the bus home, often one-handed",
      "data_traits": [
        { "field": "court_name", "shape": "court number with its surface", "example": "Court 3 (clay)" }
      ],
      "primary_for": ["court-booking"]
    }
  ]
}
```

</details>
