# Acceptance seal

The seal on a repo's acceptance tests, `acceptance-seal/v1`: the manifest, the ledger, the four modes of
`quality/scripts/acceptance-seal.zsh` and their exit codes. In a bootstrapped or adopted repo the same script is
committed as `scripts/check-acceptance-seal.zsh`, a byte-identical copy. Why the seal exists and what it does not
guarantee is explained on [The quality part](../explanation/quality-part.md); ARCHITECTURE.md's section
[*Acceptance seal contract (`acceptance-seal/v1`)*](https://github.com/timo-jakob/timos-claude-code-plugins/blob/main/ARCHITECTURE.md#acceptance-seal-contract-acceptance-sealv1)
is the authoritative contract.

## Adoption

A repo **has adopted quality** when `tests/acceptance/SEALED.json` exists on its default branch. Nothing else means
adopted. A repo that has not adopted runs `resolve-issue` exactly as before. The seal covers every file under
`tests/acceptance/` except `SEALED.json` itself: the tests, their helpers and their fixtures. A file git ignores and
the manifest does not list, such as a test runner's cache, is not counted.

## The manifest

`tests/acceptance/SEALED.json`, committed beside the tests:

```json
{
  "schema": "acceptance-seal/v1",
  "files": {
    "cli/export-orders.bats": {
      "sha256": "0a1b2c3d0a1b2c3d0a1b2c3d0a1b2c3d0a1b2c3d0a1b2c3d0a1b2c3d0a1b2c3d",
      "story": 412
    }
  }
}
```

| Field | Value |
| --- | --- |
| `schema` | `"acceptance-seal/v1"` |
| `files` | one entry per sealed file, keyed by its path relative to `tests/acceptance/`, keys sorted; `{}` when nothing is sealed yet |
| `files.<path>.sha256` | the SHA-256 of the file's bytes, 64 lowercase hex digits |
| `files.<path>.story` | the story whose run last sealed the file, 1 or more; `0` means sealed by bootstrap |

Only `acceptance-seal.zsh seal` writes the manifest once adoption has added it. The example is invented.

## The ledger

A JSON Lines file a run keeps outside the repository. `seal` appends one line per entry it added, changed or removed:

```json
{"ts":"2026-12-23T10:15:00Z","story":412,"path":"cli/export-orders.bats","change":"added","sha256":"0a1b2c3d0a1b2c3d0a1b2c3d0a1b2c3d0a1b2c3d0a1b2c3d0a1b2c3d0a1b2c3d","verdict":"written"}
```

| Field | Value |
| --- | --- |
| `ts` | when `seal` ran, UTC `YYYY-MM-DDTHH:MM:SSZ` |
| `story` | the `--story` the call was given |
| `path` | the entry's path, relative to `tests/acceptance/` |
| `change` | `added`, `changed` or `removed` |
| `sha256` | the entry's new hash, `null` when `change` is `removed` |
| `verdict` | the `--verdict` the call was given, `written` or `corrected` |

The ledger accounts for a manifest entry when its last line for that path says what the entry is now: the same hash
and story, or `removed` when the entry is gone.

## The modes

```text
acceptance-seal.zsh seal --repo <dir> --story <N> --from <dir> --ledger <file>
    --verdict <written|corrected> [--remove <path>]...
acceptance-seal.zsh check --repo <dir> [--base <sha> --ledger <file>]
acceptance-seal.zsh evidence --ledger <file>
acceptance-seal.zsh approval --repo <dir> --base <sha> --body-file <pr-body.md>
```

| Mode | What it does |
| --- | --- |
| `seal` | copies every file under `--from` to the same path under `tests/acceptance/`, removes each `--remove` path, rewrites the manifest and appends one ledger line per entry it added, changed or removed |
| `check --repo` | the integrity check: every file under `tests/acceptance/` is listed and matches its hash, and every listed file exists |
| `check --repo --base --ledger` | the run check: integrity, and every manifest entry that differs from the manifest at `--base` is accounted for by the ledger |
| `evidence` | prints the PR body's **Quality evidence** section, ending in one hidden line `<!-- quality-evidence/v1: <the ledger lines as one compact JSON array> -->`; an empty or absent ledger prints nothing |
| `approval` | decides whether the PR checked out at `--repo` needs a human approval |

`--base` is the commit the branch started from, the merge base of `HEAD` and the default branch, never the default
branch's tip.

## The three checks

| Check | Where it runs | Command |
| --- | --- | --- |
| Integrity | the `acceptance-seal` CI job, on every pull request | `check --repo .` |
| The run check | `resolve-issue`, before it opens a PR | `check --repo <worktree> --base <base> --ledger <ledger>` |
| Approval | the Approver, among its local checks | `approval --repo . --base <base> --body-file <pr-body.md>` |

`check` reports one stderr line per finding, `acceptance-seal: <rule>: <path>`:

| Rule | Meaning |
| --- | --- |
| `changed` | a listed file's bytes no longer match its hash |
| `unlisted` | a file under `tests/acceptance/` the manifest does not list |
| `missing` | a listed file that does not exist |
| `unaccounted` | the run check only: a manifest entry that differs from the base with no ledger line saying so |

`approval` prints one stderr line, `acceptance-seal: human-approval: <path>`, per entry that exists in the manifest at
`--base` and was changed or removed without the body's `quality-evidence/v1` line accounting for it. A PR that only
adds entries needs no human for the seal's sake.

## Exit codes

| Exit | `seal` | `check` | `evidence` | `approval` |
| --- | --- | --- | --- | --- |
| 0 | sealed; stdout `acceptance-seal: sealed: <n> added, <n> changed, <n> removed` | intact; stdout `acceptance-seal: intact` | the section is printed, or there is nothing to print | no human approval is needed, when integrity also exits 0 |
| 1 | — | the seal is broken, one stderr line per finding | — | a human approves, one stderr line per entry |
| 2 | usage error | usage error | usage error | usage error |
| 3 | runtime error | runtime error | runtime error | runtime error |
| 4 | the checkout has no manifest | the checkout has no manifest | — | — |

A runtime error is `jq` or a SHA-256 tool missing, a file or directory that cannot be read or written, a malformed
manifest or ledger, a `--from` entry that is not a regular file or names the manifest, or a `--base` that is no commit
of the repo. `seal` also exits 3 for a path it is asked both to seal and to remove, for a `--remove` path that is
neither sealed nor present, and for a `--from` that holds no file when no `--remove` is given. On 2, 3 and 4 nothing
is printed on stdout.

**Exit 4 describes the checkout, never adoption.** In an adopted repo an exit 4 is a broken seal: the checkout
deleted the manifest.
