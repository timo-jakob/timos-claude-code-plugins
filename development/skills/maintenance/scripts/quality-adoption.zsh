#!/usr/bin/env zsh
# quality-adoption.zsh — the `quality_adoption` maintenance finding (#3837).
#
# A repo has adopted quality when tests/acceptance/SEALED.json exists on its
# default branch (ARCHITECTURE.md, *Acceptance seal contract
# (`acceptance-seal/v1`)*). A repo
# that already has acceptance tests and no manifest adopts through one issue,
# never through a bootstrap run and never through a maintenance PR. This script
# detects that state once per maintenance run and files the adoption issue.
# ARCHITECTURE.md (*The `quality_adoption` maintenance source (#3837)*) states
# the source; this script is its implementation.
#
# It is a project-level finding, like template drift: it enters no
# findings_by_tool, no dispatch payload and no PR. It never writes under
# tests/acceptance/ and never runs `seal`: sealing at adoption is a human's step.
#
# Usage:
#   quality-adoption.zsh detect --repo <dir> [--default-branch <name>]
#       Print a JSON array: one `quality_adoption` finding when <dir> has at
#       least one file under tests/acceptance/ and no tests/acceptance/SEALED.json,
#       else []. The manifest is looked for in the checkout and on
#       `origin/HEAD`, the default branch as the clone last fetched it: either
#       one means no finding. Where the clone has no `origin/HEAD`,
#       `origin/<name>` is read instead, <name> being --default-branch's. A
#       file git ignores is not counted, as the seal's check does not count
#       it; an empty directory is no tree.
#   quality-adoption.zsh body
#       Print the adoption issue's body: the four adoption steps, in order.
#   quality-adoption.zsh file --repo <dir> [--default-branch <name>]
#       Detect as above; when there is a finding and no OPEN issue carries the
#       exact title below, create one, labelled `maintenance`. A closed issue of
#       that title does not count. gh runs in <dir>, so it targets that repo.
#       stdout, one line:
#         `none: no quality_adoption finding`
#         `skipped: #<n> is open`
#         `created: <url>`
#
# The issue's title: `[maintenance] adopt quality: seal the acceptance tests`.
#
# Exit codes:
#   0 — done (detect printed its array; body printed; file printed its line).
#   2 — usage error (no or unknown subcommand, a missing, empty or unknown flag).
#   3 — runtime error: jq or git missing, --repo not a git work tree, the
#       tree could not be listed, the open issues could not be read (nothing is
#       created then: an unreadable list may hide an open issue), the label or
#       the issue could not be created. stdout is empty for detect and file.

emulate -L zsh
set -uo pipefail

me="quality-adoption"
tree="tests/acceptance"
manifest="$tree/SEALED.json"
title="[maintenance] adopt quality: seal the acceptance tests"

usage() {
  print -u2 "usage: quality-adoption.zsh detect --repo <dir> [--default-branch <name>]"
  print -u2 "       quality-adoption.zsh body"
  print -u2 "       quality-adoption.zsh file --repo <dir> [--default-branch <name>]"
  exit 2
}
die() { print -u2 -r -- "$me: $2"; exit "$1" }

(( $# >= 1 )) || usage
mode="$1"; shift
[[ "$mode" == (detect|body|file) ]] || usage

repo=""
default_branch=""
while (( $# > 0 )); do
  case "$1" in
    --repo) [[ "$mode" != body ]] && (( $# >= 2 )) && [[ -n "$2" ]] || usage; repo="$2"; shift 2 ;;
    --default-branch)
      [[ "$mode" != body ]] && (( $# >= 2 )) && [[ -n "$2" ]] || usage; default_branch="$2"; shift 2 ;;
    *) usage ;;
  esac
done
[[ "$mode" == body || -n "$repo" ]] || usage

render_body() {
  cat <<'EOF'
This repository has acceptance tests under `tests/acceptance/` and no seal manifest, `tests/acceptance/SEALED.json`. A repository has adopted quality when it carries that manifest. Adopting it seals the existing tests and gives this repository the same three seal checks a new repository gets from `/development:bootstrap`: the manifest, the check script and the `acceptance-seal` workflow.

Filed by `/development:maintenance` (the `quality_adoption` finding). Maintenance writes no manifest, seals nothing and opens no pull request for it. Take the steps below in this order.

Steps 1 to 3 land in one pull request: a human takes step 3 on that pull request's branch before it merges. Until then its `acceptance-seal` check is red, and no automated run makes it green.

### 1. Add the manifest, the check script and the workflow

- Add `tests/acceptance/SEALED.json` holding `{"schema": "acceptance-seal/v1", "files": {}}`, the manifest with no file sealed yet.
- Add `scripts/check-acceptance-seal.zsh`, a byte-identical copy of the bootstrap template `development/skills/bootstrap/templates/common/scripts/check-acceptance-seal.zsh`.
- Add `.github/workflows/acceptance-seal.yml` from the bootstrap template `development/skills/bootstrap/templates/common/.github/workflows/acceptance-seal.yml.tmpl`, with `{{DEFAULT_BRANCH}}` replaced by this repository's default branch.
- Exclude `tests/acceptance/` from every formatter and linter this repository runs, as the bootstrap templates do (for example `development/skills/bootstrap/templates/common/.pre-commit-config.yaml.tmpl` and `development/skills/bootstrap/templates/common/.yamllint`), so none rewrites a sealed file or fails on its style.

### 2. Add the Approver policy line

Where this repository has an Approver policy (`.claude/approver-policy.md`), add the *Sealed acceptance tests* section of the bootstrap template `development/skills/bootstrap/templates/common/approver-policy-core.md.tmpl`, and step 6 of its *How the Approver reads this file* list, which applies that section. A repository with no Approver policy skips this step.

### 3. A human seals every existing file under `tests/acceptance/`

This step is a human's. No automated run seals or reseals a test: not maintenance, not a review run, not an agent. Seal every file under `tests/acceptance/` once, as it is, with the seal script's `seal` command and this issue's number as `--story`:

```sh
mkdir -p <scratch>/adopt
cp -R tests/acceptance/. <scratch>/adopt/
rm <scratch>/adopt/SEALED.json
(cd tests/acceptance && git ls-files --others --ignored --exclude-standard -z) \
  | (cd <scratch>/adopt && xargs -0 rm -f)
zsh scripts/check-acceptance-seal.zsh seal --repo . --story <this issue's number> \
  --from <scratch>/adopt --ledger <scratch>/adopt-ledger.jsonl --verdict written
```

`<scratch>` is the absolute path of a directory outside the repository. The `git ls-files` pipeline removes from the copy every file git ignores, such as a test runner's cache: the check does not count it, and a CI checkout does not have it. The manifest's `story` field then shows which entries came from this adoption. From then on the existing tests are sealed like any other test: a session can no longer edit them, a wrong one goes to a dispute or to a human who reseals it, and quality rewrites one when a later story changes the behaviour it checks.

### 4. Make `acceptance-seal` a required check

Only when `zsh scripts/check-acceptance-seal.zsh check --repo .` reports `acceptance-seal: intact` on the default branch, make `acceptance-seal` a required status check of the default branch's protection. Made required any earlier, the check would fail every pull request on the files the manifest does not list yet.
EOF
}

if [[ "$mode" == body ]]; then
  render_body
  exit 0
fi

command -v jq >/dev/null 2>&1 || die 3 "jq not found on PATH"
command -v git >/dev/null 2>&1 || die 3 "git not found on PATH"
[[ -d "$repo" ]] || die 3 "not a directory: $repo"
[[ "$(git -C "$repo" rev-parse --is-inside-work-tree 2>/dev/null)" == true ]] \
  || die 3 "not a git work tree: $repo"
top="$(git -C "$repo" rev-parse --show-toplevel 2>/dev/null)" || die 3 "cannot read the work tree's root: $repo"

# detect: print the findings array, `[]` or one finding.
detect() {
  local listed count ref
  if [[ -e "$top/$manifest" || -L "$top/$manifest" ]]; then
    print -r -- "[]"
    return 0
  fi
  # Adoption is decided from the default branch: a checkout cut before the
  # adoption merged has no manifest, and its repo has adopted all the same.
  # Only `git clone` writes origin/HEAD: without it, read origin/<default>.
  ref="refs/remotes/origin/HEAD"
  if [[ -n "$default_branch" ]] \
    && ! git -C "$top" rev-parse -q --verify "$ref^{commit}" >/dev/null 2>&1; then
    ref="refs/remotes/origin/$default_branch"
  fi
  if git -C "$top" cat-file -e "$ref:$manifest" 2>/dev/null; then
    print -r -- "[]"
    return 0
  fi
  # Tracked and untracked files, minus those git ignores; a path listed in the
  # index but gone from disk is not a file.
  listed="$(git -C "$top" ls-files --cached --others --exclude-standard -z -- "$tree" 2>/dev/null)" \
    || die 3 "cannot list $tree in $top"
  count=0
  local p
  for p in ${(0)listed}; do
    [[ -n "$p" && -f "$top/$p" ]] && (( count++ ))
  done
  if (( count == 0 )); then
    print -r -- "[]"
    return 0
  fi
  jq -cn --argjson n "$count" --arg t "$title" \
    '[{tool: "quality_adoption", unsealed_files: $n,
       message: ("\($n) file(s) under tests/acceptance/ and no tests/acceptance/SEALED.json: the repo has not adopted quality"),
       issue_title: $t}]'
}

findings="$(detect)" || exit $?

if [[ "$mode" == detect ]]; then
  print -r -- "$findings"
  exit 0
fi

# file
if [[ "$findings" == "[]" ]]; then
  print -r -- "none: no quality_adoption finding"
  exit 0
fi
command -v gh >/dev/null 2>&1 || die 3 "gh not found on PATH"
cd "$top" || die 3 "cannot enter $top"

open_json="$(gh issue list --state open --search "\"$title\" in:title" --json number,title --limit 100 2>/dev/null)" \
  || die 3 "cannot read the open issues: nothing filed"
open_n="$(print -r -- "$open_json" | jq -r --arg t "$title" \
  'if type == "array" then ([.[] | select(.title == $t) | .number] | first // empty) else error("not an array") end' 2>/dev/null)" \
  || die 3 "cannot read the open issues: nothing filed"
if [[ -n "$open_n" ]]; then
  print -r -- "skipped: #$open_n is open"
  exit 0
fi

if ! out="$(gh label create maintenance --color 5319e7 --description "Tracked by /development:maintenance" 2>&1)"; then
  [[ "$out" == *"already exists"* ]] || die 3 "cannot create the maintenance label: $out"
fi

body_file="$(mktemp "${TMPDIR:-/tmp}/quality-adoption.XXXXXXXX")" || die 3 "cannot write the issue body"
render_body > "$body_file" || { rm -f "$body_file"; die 3 "cannot write the issue body"; }
url="$(gh issue create --title "$title" --label maintenance --body-file "$body_file")"
rc=$?
rm -f "$body_file"
(( rc == 0 )) && [[ -n "$url" ]] || die 3 "cannot create the adoption issue"
print -r -- "created: $url"
