#!/usr/bin/env bats
#
# Needles for #3852 (epic #3830): in a repo that has adopted quality, a PR that
# changes a sealed acceptance test without quality evidence goes to a human.
# The core Approver policy carries the never-approve line that decides it, in
# its *Sealed acceptance tests* section. The policy is rendered with render.zsh,
# as bootstrap renders it, and each load-bearing sentence of the line is pinned:
# the merge-base as the one base, the merge-base's script copy as the judge, the
# head checkout as `--repo`, COMMENT on exit 1, on a removed manifest, on a
# changed or removed script and on any other outcome that is not exit 0, and no
# change of verdict without a manifest on the merge-base. Prose is matched as
# flattened paragraphs (lines joined by single spaces), so re-wrapping a
# paragraph never reds a needle.

bats_require_minimum_version 1.5.0

setup() {
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  RENDER="$REPO_ROOT/development/skills/bootstrap/scripts/render.zsh"
  TEMPLATES="$REPO_ROOT/development/skills/bootstrap/templates"
  OUT="$BATS_TEST_TMPDIR/out"
  HEADING='Sealed acceptance tests (when the merge-base carries `tests/acceptance/SEALED.json`)'
  export LC_ALL=C
  mkdir -p "$OUT"
  run zsh "$RENDER" --templates "$TEMPLATES" --out "$OUT" --approver-lang python \
    common/approver-policy-core.md.tmpl
  [ "$status" -eq 0 ] || { printf 'render failed (%s): %s\n' "$status" "$output" >&2; return 1; }
  CORE="$OUT/common/approver-policy-core.md"
  [ -s "$CORE" ]
  SEAL="$(_h2_section "$CORE" "$HEADING")"
  [ -n "$SEAL" ] || { printf 'no ## %s section in the rendered core\n' "$HEADING" >&2; return 1; }
}

# The body of the `## <heading>` section of <file>, up to the next `## `
# heading, flattened into one line.
_h2_section() {
  awk -v h="## $2" '
    $0 == h { on = 1; next }
    on && /^## / { exit }
    on { print }
  ' "$1" | tr '\n' ' ' | tr -s ' '
}

# _has <haystack> <needle> <what> — fail naming <what> when the needle is absent.
_has() {
  case "$1" in
    *"$2"*) : ;;
    *) printf 'the policy does not say %s; missing needle:\n  %s\n' "$3" "$2" >&2; return 1 ;;
  esac
}

@test "#3852 the merge-base is the one base, never the base branch's tip or the PR's head" {
  _has "$SEAL" "**One base: the merge-base.** \"The merge-base\" in this section is the merge-base of the PR's head and its base branch (\`git merge-base <head SHA> origin/<base branch>\`)." \
    'what the merge-base is'
  _has "$SEAL" "Whether this section applies, the script that decides and the manifest entries compared are all read on the merge-base, never on the base branch's tip and never on the PR's head." \
    'that every read is on the merge-base'
  _has "$SEAL" 'The Approver fetches both sides first (`git fetch origin <base branch> refs/pull/<N>/head`), so the merge-base is never computed from a stale local ref.' \
    'that the base branch and the head are fetched before the merge-base is computed'
  _has "$SEAL" 'When that fetch fails, or `git merge-base` exits non-zero or prints no commit, the Approver does not approve and posts `COMMENT` for a human, naming what failed.' \
    'COMMENT on a merge-base that could not be computed'
  _has "$SEAL" 'A merge-base that could not be computed is never read as a merge-base without a manifest.' \
    'that an uncomputable merge-base is never read as no manifest'
}

@test "#3852 whether the line applies is judged on the merge-base alone" {
  _has "$SEAL" "**Whether this section applies is judged on the merge-base alone, whatever the PR's head carries:** it applies when \`git cat-file -e <merge-base>:tests/acceptance/SEALED.json\` succeeds." \
    'that the merge-base alone decides whether the line applies'
}

@test "#3852 no manifest on the merge-base changes no verdict" {
  _has "$SEAL" "Where the merge-base carries no manifest, this section changes no verdict: the PR is judged by the rest of this policy exactly as before, whatever its head adds under \`tests/acceptance/\`." \
    'that a merge-base without a manifest changes no verdict'
}

@test "#3852 a removed manifest posts COMMENT for a human" {
  _has "$SEAL" "1. **A removed manifest goes to a human.** When the PR's head no longer carries \`tests/acceptance/SEALED.json\`, the Approver does not approve and posts \`COMMENT\` for a human." \
    'COMMENT on a removed manifest'
}

@test "#3852 a changed or removed seal script posts COMMENT for a human" {
  _has "$SEAL" "2. **A changed or removed seal script goes to a human.** When the PR changes or removes \`scripts/check-acceptance-seal.zsh\` (the head's copy differs from the merge-base's, or the head has none), the Approver does not approve and posts \`COMMENT\` for a human." \
    'COMMENT on a changed or removed script'
}

@test "#3852 the merge-base's copy of the script is the judge, never the head's" {
  _has "$SEAL" "The script that decides is the copy of \`scripts/check-acceptance-seal.zsh\` on the merge-base, never the PR head's copy, so a PR that changes or removes the script does not change its own verdict." \
    "that the merge-base's script copy decides"
  _has "$SEAL" "git show <merge-base>:scripts/check-acceptance-seal.zsh > <scratch>/check-acceptance-seal.zsh && zsh <scratch>/check-acceptance-seal.zsh check --repo <checkout of the PR's head> && zsh <scratch>/check-acceptance-seal.zsh approval" \
    "how the merge-base's copy is taken"
  _has "$SEAL" "zsh <scratch>/check-acceptance-seal.zsh approval --repo <checkout of the PR's head>" \
    "that the merge-base's copy is the one run"
  _has "$SEAL" '--base <merge-base> --body-file <pr body>' \
    'the --base and --body-file of the approval check'
  _has "$SEAL" 'The three commands are one chain, read by its exit status: a command that fails stops it, so a script that could not be taken from the merge-base is never run as an empty file.' \
    'that a failed command stops the chain'
}

@test "#3852 the check's --repo is a checkout of the PR's head, a scratch worktree removed afterwards" {
  _has "$SEAL" "The check's \`--repo\` is a checkout of the PR's head SHA, never the Approver's invoking directory when that is another tree." \
    "that --repo is the head's checkout"
  _has "$SEAL" 'On a local run it is a scratch worktree at the head SHA (`git worktree add --detach <scratch>/head <head SHA>`)' \
    'the scratch worktree at the head SHA'
  _has "$SEAL" 'removed afterwards (`git worktree remove --force <scratch>/head`).' \
    'that the scratch worktree is removed'
}

@test "#3852 exit 1 posts COMMENT for a human, exit 0 changes no verdict" {
  _has "$SEAL" '- **Exit 1:** the head'"'"'s sealed files do not match its manifest (the `check` line), or the PR changes or removes a manifest entry that exists on the merge-base without quality evidence in the PR body (the `approval` line). The Approver does not approve and posts `COMMENT` for a human' \
    'COMMENT on exit 1'
  _has "$SEAL" '- **Exit 0:** no sealed entry needs a human; this section changes no verdict.' \
    'that exit 0 changes no verdict'
}

@test "#3852 a check that does not run to a verdict posts COMMENT for a human" {
  _has "$SEAL" '4. **A check that does not run to a verdict goes to a human.** When the approval check cannot be run, a merge-base without `scripts/check-acceptance-seal.zsh` included, or ends in any exit other than 0 or 1, the Approver does not approve and posts `COMMENT` for a human, naming what failed.' \
    'COMMENT on any outcome that is not exit 0 or 1'
  _has "$SEAL" 'A check that did not run is never read as exit 0.' \
    'that a check that did not run is never a pass'
}

@test "#3852 the line is never-approve: it caps confidence at MEDIUM and no special case lifts it" {
  _has "$SEAL" '**This is a never-approve line.** Each case above that sends the PR to a human caps confidence at `MEDIUM` (*Confidence calibration*), whatever else holds, so no special case lifts the PR to `APPROVE`' \
    'that the line is never-approve'
  flat="$(tr '\n' ' ' < "$CORE" | tr -s ' ')"
  _has "$flat" '- *Sealed acceptance tests* sending the PR to a human: cap at `MEDIUM`, whatever else holds.' \
    'the cap in Confidence calibration'
  _has "$flat" 'Nor does it apply when *Sealed acceptance tests* sends the PR to a human: the cap at `MEDIUM` above holds, wherever this special case is restated.' \
    'that the maintenance-bot special case does not lift the cap, wherever it is restated'
}

@test "#3852 the section binds on its own and overrides every restated special case" {
  _has "$SEAL" "**This section binds on its own.** It is step 6 of *How the Approver reads this file*, and everything it needs is stated here: the commands it runs and what each outcome means." \
    'that the section is self-contained'
  _has "$SEAL" 'An Approver runs it whether or not its own procedure names a step for it.' \
    "that it runs whatever the Approver's own procedure lists"
  _has "$SEAL" "Where an Approver's procedure, or any restatement of this policy elsewhere, says otherwise, this section decides: the \`claude-maintenance[bot]\` special case (*Confidence calibration*) included, however it is restated, it never lifts a PR this section sends to a human." \
    'that it overrides the maintenance-bot special case wherever it is restated'
}

@test "#3852 the reading order applies the section before confidence is calibrated" {
  flat="$(tr '\n' ' ' < "$CORE" | tr -s ' ')"
  _has "$flat" '6. Apply **Sealed acceptance tests** when the PR'"'"'s merge-base carries `tests/acceptance/SEALED.json`. That section binds on its own: it is run here, before confidence is calibrated, whatever else the Approver'"'"'s procedure lists, and no special case lifts a PR it sends to a human. 7. Calibrate confidence per **Confidence calibration**' \
    'when the section is applied, and that it binds on its own'
}

@test "#3852 the section survives a render with every language overlay" {
  for overlay in "$TEMPLATES"/languages/*/approver-policy-overlay.md.tmpl; do
    lang="$(basename "$(dirname "$overlay")")"
    rm -rf "$OUT"; mkdir -p "$OUT"
    run zsh "$RENDER" --templates "$TEMPLATES" --out "$OUT" --approver-lang "$lang" \
      common/approver-policy-core.md.tmpl "languages/$lang/approver-policy-overlay.md.tmpl"
    [ "$status" -eq 0 ] || { printf 'render failed for %s (%s): %s\n' "$lang" "$status" "$output" >&2; return 1; }
    grep -qxF "## $HEADING" "$OUT/common/approver-policy-core.md" || {
      printf 'the %s render lost the section\n' "$lang" >&2; return 1; }
    run ! grep -qE '\{\{[A-Z_][A-Z0-9_]*\}\}' "$OUT/common/approver-policy-core.md"
  done
}
