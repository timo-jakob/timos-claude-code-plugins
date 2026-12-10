# Tablebook protection needs

An invented assessment (protection-needs/v1) of an invented table-booking
product, against the invented scheme in ../valid.yaml. Every kind, level,
scenario and target here is made up for the tests.

<!-- protection-needs:prose:start -->
## Summary

- Secrecy: Severe (L3), raised: thousands of guests' contact details sit in one store.
- Uptime: Serious (L2), the highest level of any kind.

## Scope

Tablebook takes table bookings for one restaurant group. Its components are the
booking API and the web app guests book through.

## Kinds of information

- **K-1 Guest contact details** — Secrecy Serious (L2): a leaked list of guests
  reaches the press. Uptime Routine (L1): staff call guests back later.
- **K-2 Booking calendar** — Secrecy Routine (L1): a competitor sees how full
  the tables are. Uptime Serious (L2): guests are turned away for a day.
- **K-3 Menu and opening hours** — Secrecy Routine (L1): nothing here is
  private. Uptime Routine (L1): guests phone instead.
- **K-4 Scanned paper booking book** — retired in PC-2026-11-2.

## The product's rating

- Secrecy: Severe (L3), raised. Each guest's details alone are Serious, but the
  booking API holds every guest of the group in one database, so one breach
  exposes all of them at once.
- Uptime: Serious (L2), the highest level of any kind (K-2).

## Components

- **booking-api** — handles K-1, K-2 and K-3. If it is compromised, every
  guest's details leak (breaks Secrecy); if it is down, nobody can book
  (breaks Uptime).
- **web-app** — handles K-2 and K-3. It stores nothing (degrades Secrecy); if
  it is down, guests book by phone (degrades Uptime).

## Decided targets

- Uptime: the booking API is back within PT12H, decided in #12.

## Changes

- **PC-2026-11-2** (2026-11-20) — K-4 retired: the scans were destroyed,
  backups included.
- **PC-2026-11-1** (2026-11-12) — first assessment.
<!-- protection-needs:prose:end -->

<details>
<summary>protection-needs/v1 (generated)</summary>

```json
{
  "schema": "protection-needs/v1",
  "provenance": {
    "generated_by": "protection-assessor via /product:assess-protection-needs",
    "generated_at": "2026-11-20T10:00:00Z",
    "prose_sha256": "73028f32a426bb5e4bf44c107f37eb6bf49c24184618100eb2510bf85c75f496"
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
        "secrecy": { "level": "L2", "scenario": "A leaked list of guests reaches the press." },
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
    },
    {
      "id": "K-3",
      "name": "Menu and opening hours",
      "status": "active",
      "classes": {
        "secrecy": { "level": "L1", "scenario": "Nothing here is private." },
        "uptime": { "level": "L1", "scenario": "Guests phone instead." }
      }
    },
    {
      "id": "K-4",
      "name": "Scanned paper booking book",
      "status": "retired",
      "classes": {
        "secrecy": { "level": "L2", "scenario": "Old guest names leak." },
        "uptime": { "level": "L1", "scenario": "Nobody reads the scans." }
      }
    }
  ],
  "rating": {
    "secrecy": {
      "level": "L3",
      "derivation": "raised",
      "justification": "The booking API holds every guest of the group in one database, so one breach exposes all of them."
    },
    "uptime": { "level": "L2", "derivation": "highest", "justification": null }
  },
  "contributions": [
    {
      "component": "booking-api",
      "handles": ["K-1", "K-2", "K-3"],
      "classes": {
        "secrecy": { "contribution": "breaks", "reason": "Every guest's details leak." },
        "uptime": { "contribution": "breaks", "reason": "Nobody can book." }
      }
    },
    {
      "component": "web-app",
      "handles": ["K-2", "K-3"],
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
      "id": "PC-2026-11-2",
      "date": "2026-11-20",
      "what": "K-4 retired.",
      "why": "The scans were destroyed, backups included.",
      "affects": ["K-4"],
      "evidence": ["#14"]
    },
    {
      "id": "PC-2026-11-1",
      "date": "2026-11-12",
      "what": "First assessment.",
      "why": "Tablebook goes live.",
      "affects": ["K-1", "K-2", "K-3", "K-4", "booking-api", "web-app"],
      "evidence": ["#12"]
    }
  ]
}
```

</details>
