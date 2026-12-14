# Wait for a held court

The reference Feature for `/product:define-feature`'s tests (#3600): the shape
the skill writes after the human approves a draft and before the product gate
runs, so its `gate` is `null`. Courtside is an invented product. The tests copy
this file to `docs/product/features/14/definition.md` in a throwaway repo,
beside the Courtside charter and persona registry one directory up.

<!-- feature-definition:prose:start -->
## Problem

Ines wants the Thursday seven o'clock court, but another member holds it. When
that member frees it, nobody who wanted it hears, so the court often stands
empty while Ines stays home. This Feature serves V-2 and S-1 of the charter.

## Use case

Ines opens the held slot and asks to wait for it. When the holder frees it, the
court is offered to her first, and she takes it with one tap.

## Acceptance criteria

- **AC-1** A member can ask to wait for a court another member holds.
- **AC-2** When a held court is freed, the first member waiting for it is told
  within one minute and can take it before anyone else.
- **AC-3** A member who no longer wants the court can stop waiting at any time.

## Non-functional targets

- **NF-1** The member waiting first is told within one minute of the court
  being freed, measured at the 95th percentile over a week of frees, because a
  late notice gives the court to a member who walks in.

## Out of scope

- Paying to jump the queue.
- Waiting for a court at another club.
<!-- feature-definition:prose:end -->

<details>
<summary>machine-readable definition (<code>feature-definition/v1</code>) — generated, do not hand-edit</summary>

```json
{
  "schema": "feature-definition/v1",
  "provenance": {
    "generated_by": "feature-definer via /product:define-feature",
    "generated_at": "2026-12-14T09:00:00Z",
    "prose_sha256": "ea78f286d8b15f3a233955646212a0cfab435f83f6c158554be8ceddfde329c7"
  },
  "issue": 14,
  "title": "Wait for a held court",
  "personas": ["ines-club-player"],
  "problem": {
    "statement": "A court another member frees reaches nobody who wanted it, so it stands empty while they stay home.",
    "serves": ["V-2", "S-1"]
  },
  "use_case": {
    "actor": "ines-club-player",
    "goal": "get a held court as soon as its holder frees it",
    "scenario": "Ines asks to wait for the held Thursday court; when it is freed she is offered it first and takes it with one tap."
  },
  "acceptance_criteria": [
    { "id": "AC-1", "text": "A member can ask to wait for a court another member holds." },
    { "id": "AC-2", "text": "When a held court is freed, the first member waiting for it is told within one minute and can take it before anyone else." },
    { "id": "AC-3", "text": "A member who no longer wants the court can stop waiting at any time." }
  ],
  "non_functional": [
    {
      "id": "NF-1",
      "target": "the member waiting first is told within one minute of the court being freed",
      "measure": "95th percentile over a week of frees",
      "reason": "a late notice gives the court to a member who walks in"
    }
  ],
  "out_of_scope": ["Paying to jump the queue.", "Waiting for a court at another club."],
  "extensions": {},
  "gate": null
}
```

</details>
