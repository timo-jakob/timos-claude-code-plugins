# Quillnote grooming rules

Invented grooming rules for the validator's tests (#3781). Quillnote is not a
real product. The tests copy this file to `docs/product/grooming-rules.md` in a
throwaway directory.

<!-- grooming-rules:prose:start -->
## Rules

Each rule closes an issue only as not worth building. No rule closes an epic, an
issue that touches security, or a defect a user or operator can observe.

- **GR-1** A change of wording in the settings screen with no effect on
  behaviour.
- **GR-2** *(retired)* A request for a new colour theme.
- **GR-3** A request to support an export format nobody has asked for twice.
<!-- grooming-rules:prose:end -->

<!-- markdownlint-disable-next-line MD033 -->
<details>
<!-- The collapsed <details>/<summary> wrapper is mandated by the
     grooming-rules/v1 contract in ARCHITECTURE.md, so MD033 is disabled for
     exactly these two lines rather than repo-wide. -->
<!-- markdownlint-disable-next-line MD033 -->
<summary>machine-readable grooming rules (<code>grooming-rules/v1</code>) — generated, do not hand-edit</summary>

```json
{
  "schema": "grooming-rules/v1",
  "provenance": {
    "generated_by": "the backlog groomer via /product:groom-backlog",
    "generated_at": "2026-12-20T10:00:00Z",
    "prose_sha256": "eb9b00400833b2bb2f394d128447e9c7e1ddbb10c438568bc5f2462934772b5c"
  },
  "rules": [
    {
      "id": "GR-1",
      "text": "A change of wording in the settings screen with no effect on behaviour.",
      "status": "active",
      "approved_at": "2026-12-20T10:00:00Z"
    },
    {
      "id": "GR-2",
      "text": "A request for a new colour theme.",
      "status": "retired",
      "approved_at": "2026-12-20T10:00:00Z"
    },
    {
      "id": "GR-3",
      "text": "A request to support an export format nobody has asked for twice.",
      "status": "active",
      "approved_at": "2026-12-20T10:05:00Z"
    }
  ]
}
```

</details>
