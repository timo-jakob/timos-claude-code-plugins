# Adopt quality

How an existing repo takes up the quality part's seal on its acceptance tests, and how a human edits and reseals a
sealed test afterwards. Why the seal exists is on [The quality part](../explanation/quality-part.md); every mode, rule
and exit code of the seal script is on the [acceptance seal reference](../reference/acceptance-seal.md).

A new repo needs none of this. On its first bootstrap, a repo that gets the acceptance workflow, one with an outside
interface other than a library and off the IaC path, also gets the manifest, the check script and the
`acceptance-seal` workflow from `/development:bootstrap`, and its branch protection makes `acceptance-seal` a required
check.

## Adopt quality in an existing repo

A repo has adopted quality once `tests/acceptance/SEALED.json` is on its default branch. When a repo has files under
`tests/acceptance/` and no manifest, `/development:maintenance` files one issue,
`[maintenance] adopt quality: seal the acceptance tests`, whose body is these steps. Maintenance writes no manifest,
seals nothing and opens no pull request for it. Take the steps in this order.

Steps 1 to 3 land in **one pull request**, and a human takes step 3 on its branch before it merges. Until then that
pull request's `acceptance-seal` check is red, and no automated run makes it green.

### 1. Add the manifest, the check script and the workflow

- Add `tests/acceptance/SEALED.json` holding `{"schema": "acceptance-seal/v1", "files": {}}`, the manifest with no
  file sealed yet.
- Add `scripts/check-acceptance-seal.zsh`, a byte-identical copy of the bootstrap template
  `development/skills/bootstrap/templates/common/scripts/check-acceptance-seal.zsh`.
- Add `.github/workflows/acceptance-seal.yml` from the bootstrap template
  `development/skills/bootstrap/templates/common/.github/workflows/acceptance-seal.yml.tmpl`, with
  `{{DEFAULT_BRANCH}}` replaced by the repo's default branch.
- Exclude `tests/acceptance/` from every formatter and linter the repo runs, as the bootstrap templates do, so none
  rewrites a sealed file or fails on its style. The secret, vulnerability and static-analysis scanners still scan it.

### 2. Add the Approver policy line

Where the repo has an Approver policy (`.claude/approver-policy.md`), add the *Sealed acceptance tests* section of the
bootstrap template `development/skills/bootstrap/templates/common/approver-policy-core.md.tmpl`, and step 6 of its
*How the Approver reads this file* list, which applies that section. A repo with no Approver policy skips this step.

### 3. Seal the existing tests, by hand

This step is a human's: no automated run seals or reseals a test. Seal every file under `tests/acceptance/` once, as
it is, with the adoption issue's number as `--story`. First make sure `git status --short tests/acceptance` lists no
untracked file: commit or delete each one, since the seal takes every file it is given. `<scratch>` is the absolute
path of a new, empty directory outside the repository:

```sh
mkdir -p <scratch>/adopt
cp -R tests/acceptance/. <scratch>/adopt/
rm <scratch>/adopt/SEALED.json
(cd tests/acceptance && git ls-files --others --ignored --exclude-standard -z) \
  | (cd <scratch>/adopt && xargs -0 rm -f)
zsh scripts/check-acceptance-seal.zsh seal --repo . --story <the adoption issue's number> \
  --from <scratch>/adopt --ledger <scratch>/adopt-ledger.jsonl --verdict written
```

The `git ls-files` pipeline removes every file git ignores from the copy, such as a test runner's cache: the check
does not count it, and a CI checkout does not have it. The manifest's `story` field then shows which entries came
from the adoption. Commit the manifest and every file under `tests/acceptance/` it lists; the pull request's
`acceptance-seal` check turns green.

### 4. Make `acceptance-seal` a required check

Once the pull request has merged and

```sh
zsh scripts/check-acceptance-seal.zsh check --repo .
```

reports `acceptance-seal: intact` on the default branch, make `acceptance-seal` a required status check of the
default branch's protection. Made required any earlier, it would fail every pull request on files the manifest does
not list yet.

From then on the existing tests are sealed like any other: a session can no longer edit them, a wrong one goes to a
dispute or to a human who reseals it, and quality rewrites one when a later story changes the behaviour it checks.

## Edit and reseal a sealed test

A human may change a sealed test. Editing it in place is not enough: the `acceptance-seal` check reports
`acceptance-seal: changed: <path>` until the file is resealed. Reseal it with the script, then have a human approve
the pull request. The example paths are invented.

1. **Copy the test outside the repository, under the same relative path.** `<scratch>` is again a new, empty
   directory, never one an earlier reseal used. For `tests/acceptance/cli/export-orders.bats`:

   ```sh
   mkdir -p <scratch>/reseal/cli
   cp tests/acceptance/cli/export-orders.bats <scratch>/reseal/cli/
   ```

2. **Edit the copy** in `<scratch>/reseal/cli/export-orders.bats`.
3. **Reseal it**, with the number of the issue the change is for as `--story`:

   ```sh
   zsh scripts/check-acceptance-seal.zsh seal --repo . --story <issue> \
     --from <scratch>/reseal --ledger <scratch>/reseal-ledger.jsonl --verdict corrected
   ```

   It prints `acceptance-seal: sealed: 0 added, 1 changed, 0 removed`. Any other count means `--from` held something
   other than the one edited test: stop and discard the change. To delete a sealed test instead, pass an empty
   `--from` directory and `--remove cli/export-orders.bats`.
4. **Check the seal**: `zsh scripts/check-acceptance-seal.zsh check --repo .` prints `acceptance-seal: intact`.
5. **Commit the test and `tests/acceptance/SEALED.json` together**, and open the pull request.
6. **A human approves it.** A hand reseal's ledger is never rendered into a pull request body, so the body carries no
   quality evidence for the changed entry: the Approver's `approval` check prints
   `acceptance-seal: human-approval: cli/export-orders.bats` and leaves the pull request to a human. That is the
   intended outcome, not a failure.

Automated pull requests, from maintenance, Renovate or a CI fixer, never take these steps. One that cannot go green
without changing a sealed file goes to human review.
