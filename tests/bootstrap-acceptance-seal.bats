#!/usr/bin/env bats
#
# Bootstrap seeds the acceptance seal (#3850, epic #3830): a new repo with a
# runtime surface is adopted from its first commit. Four artifacts under test:
#
#   * templates/common/scripts/check-acceptance-seal.zsh — a byte-identical
#     copy of quality/scripts/acceptance-seal.zsh;
#   * templates/common/.github/workflows/acceptance-seal.yml.tmpl — the job that
#     runs its integrity check on every pull request;
#   * scripts/seed-acceptance-seal.zsh — writes the first manifest;
#   * detect-stack.sh — never lists the three seal files as a gap, and holds the
#     cli smoke test out once a repo carries the manifest.
#
# The seed script and the check are executed against scratch repos; the
# workflow is read structurally with `yq` (the tests/no-cluster-deploy.bats
# precedent), so a `paths:` key is told apart from the word in a comment.

bats_require_minimum_version 1.5.0

load assertions

setup() {
  unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_OBJECT_DIRECTORY GIT_COMMON_DIR
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  B="$REPO_ROOT/development/skills/bootstrap"
  SEED="$B/scripts/seed-acceptance-seal.zsh"
  DETECT="$B/scripts/detect-stack.sh"
  RENDER="$B/scripts/render.zsh"
  QUALITY="$REPO_ROOT/quality/scripts/acceptance-seal.zsh"
  COPY="$B/templates/common/scripts/check-acceptance-seal.zsh"
  WF_TMPL="common/.github/workflows/acceptance-seal.yml.tmpl"
  SKILL="$B/SKILL.md"
  ARCH="$REPO_ROOT/ARCHITECTURE.md"
  STAGE="$BATS_TEST_TMPDIR/stage"
  WORK="$BATS_TEST_TMPDIR/repo"
  mkdir -p "$STAGE" "$WORK"
}

# render_smoke — render the cli smoke test into the staging dir and copy it into
# the repo, as §3g's step 1 does.
render_smoke() {
  zsh "$RENDER" --templates "$B/templates" --out "$STAGE" --cli-entry-point aido \
    languages/python/tests/acceptance/cli/test_smoke.py.tmpl >/dev/null
  mkdir -p "$WORK/tests/acceptance/cli"
  cp "$STAGE/languages/python/tests/acceptance/cli/test_smoke.py" "$WORK/tests/acceptance/cli/"
}

# render_seal_pair — render the check script and the workflow into the repo.
render_seal_pair() {
  zsh "$RENDER" --templates "$B/templates" --out "$STAGE" --default-branch main \
    common/scripts/check-acceptance-seal.zsh "$WF_TMPL" >/dev/null
  mkdir -p "$WORK/scripts" "$WORK/.github/workflows"
  cp -p "$STAGE/common/scripts/check-acceptance-seal.zsh" "$WORK/scripts/"
  cp "$STAGE/common/.github/workflows/acceptance-seal.yml" "$WORK/.github/workflows/"
}

sha() { shasum -a 256 "$1" | cut -d' ' -f1; }

@test "#3850 the seeded check script is byte-identical to quality's acceptance-seal.zsh" {
  cmp "$QUALITY" "$COPY"
  [ -x "$COPY" ]
}

@test "#3850 a fresh cli render is sealed: one story 0 entry, and the check is intact" {
  render_smoke
  run -0 zsh "$SEED" --repo "$WORK" --rendered cli/test_smoke.py
  [ "$output" = "seed-acceptance-seal: seeded: 1 files" ]
  local m="$WORK/tests/acceptance/SEALED.json"
  [ "$(jq -c '.files | keys' "$m")" = '["cli/test_smoke.py"]' ]
  [ "$(jq -r '.schema' "$m")" = "acceptance-seal/v1" ]
  [ "$(jq -r '.files["cli/test_smoke.py"].story' "$m")" = "0" ]
  [ "$(jq -r '.files["cli/test_smoke.py"].sha256' "$m")" = "$(sha "$WORK/tests/acceptance/cli/test_smoke.py")" ]
  render_seal_pair
  run -0 zsh "$WORK/scripts/check-acceptance-seal.zsh" check --repo "$WORK"
  [ "$output" = "acceptance-seal: intact" ]
}

@test "#3850 a render of two acceptance files is sealed with one story 0 entry each" {
  render_smoke
  mkdir -p "$WORK/tests/acceptance/rest"
  printf 'def test_smoke():\n    assert True\n' > "$WORK/tests/acceptance/rest/test_smoke.py"
  run -0 zsh "$SEED" --repo "$WORK" --rendered cli/test_smoke.py --rendered rest/test_smoke.py
  [ "$output" = "seed-acceptance-seal: seeded: 2 files" ]
  local m="$WORK/tests/acceptance/SEALED.json"
  [ "$(jq -c '.files | keys' "$m")" = '["cli/test_smoke.py","rest/test_smoke.py"]' ]
  [ "$(jq -c '[.files[].story]' "$m")" = '[0,0]' ]
  [ "$(jq -r '.files["cli/test_smoke.py"].sha256' "$m")" = "$(sha "$WORK/tests/acceptance/cli/test_smoke.py")" ]
  [ "$(jq -r '.files["rest/test_smoke.py"].sha256' "$m")" = "$(sha "$WORK/tests/acceptance/rest/test_smoke.py")" ]
  run -0 zsh "$QUALITY" check --repo "$WORK"
  [ "$output" = "acceptance-seal: intact" ]
}

@test "#3850 a fresh render with no acceptance test gets an empty manifest, and the check is intact" {
  run -0 zsh "$SEED" --repo "$WORK"
  [ "$output" = "seed-acceptance-seal: seeded: 0 files" ]
  [ "$(jq -c . "$WORK/tests/acceptance/SEALED.json")" = '{"schema":"acceptance-seal/v1","files":{}}' ]
  render_seal_pair
  run -0 zsh "$WORK/scripts/check-acceptance-seal.zsh" check --repo "$WORK"
  [ "$output" = "acceptance-seal: intact" ]
}

@test "#3850 the seed refuses a repo that already carries the manifest and changes nothing" {
  mkdir -p "$WORK/tests/acceptance"
  printf '{"schema":"acceptance-seal/v1","files":{}}\n' > "$WORK/tests/acceptance/SEALED.json"
  cp "$WORK/tests/acceptance/SEALED.json" "$BATS_TEST_TMPDIR/before.json"
  run -1 --separate-stderr zsh "$SEED" --repo "$WORK"
  [ -z "$output" ]
  contains "$stderr" "seed-acceptance-seal: refused: $WORK already carries tests/acceptance/SEALED.json"
  cmp "$BATS_TEST_TMPDIR/before.json" "$WORK/tests/acceptance/SEALED.json"
}

@test "#3850 the seed refuses a repo holding a file bootstrap did not render, and writes no manifest" {
  render_smoke
  printf 'old\n' > "$WORK/tests/acceptance/cli/old_case.py"
  run -1 --separate-stderr zsh "$SEED" --repo "$WORK" --rendered cli/test_smoke.py
  [ -z "$output" ]
  contains "$stderr" "refused: $WORK already holds a file bootstrap did not render: tests/acceptance/cli/old_case.py"
  [ ! -e "$WORK/tests/acceptance/SEALED.json" ]
}

@test "#3850 the seed does not count a file git ignores, as the check does not" {
  git -C "$WORK" init -q
  printf '__pycache__/\n' > "$WORK/.gitignore"
  render_smoke
  mkdir -p "$WORK/tests/acceptance/cli/__pycache__"
  printf 'x' > "$WORK/tests/acceptance/cli/__pycache__/c.pyc"
  printf 'old\n' > "$WORK/tests/acceptance/cli/old_case.py"
  run -1 --separate-stderr zsh "$SEED" --repo "$WORK" --rendered cli/test_smoke.py
  contains "$stderr" "refused: $WORK already holds a file bootstrap did not render: tests/acceptance/cli/old_case.py"
  [ ! -e "$WORK/tests/acceptance/SEALED.json" ]
  rm "$WORK/tests/acceptance/cli/old_case.py"
  run -0 zsh "$SEED" --repo "$WORK" --rendered cli/test_smoke.py
  [ "$(jq -c '.files | keys' "$WORK/tests/acceptance/SEALED.json")" = '["cli/test_smoke.py"]' ]
  run -0 zsh "$QUALITY" check --repo "$WORK"
  [ "$output" = "acceptance-seal: intact" ]
}

@test "#3850 the seed exits 3, writing nothing, on a rendered path that is not a sealable regular file" {
  render_smoke
  ln -s cli/test_smoke.py "$WORK/tests/acceptance/link.py"
  run -3 --separate-stderr zsh "$SEED" --repo "$WORK" --rendered link.py
  [ -z "$output" ]
  contains "$stderr" "not a regular file: tests/acceptance/link.py"
  run -3 --separate-stderr zsh "$SEED" --repo "$WORK" --rendered cli/missing.py
  contains "$stderr" "not a regular file: tests/acceptance/cli/missing.py"
  run -3 --separate-stderr zsh "$SEED" --repo "$WORK" --rendered ../x.py
  contains "$stderr" "not a sealable path: ../x.py"
  run -3 --separate-stderr zsh "$SEED" --repo "$WORK" --rendered SEALED.json
  contains "$stderr" "not a sealable path: SEALED.json"
  run -3 --separate-stderr zsh "$SEED" --repo "$BATS_TEST_TMPDIR/absent"
  contains "$stderr" "not a directory: $BATS_TEST_TMPDIR/absent"
  [ ! -e "$WORK/tests/acceptance/SEALED.json" ]
}

@test "#3850 the seed exits 2 on a usage error" {
  run -2 --separate-stderr zsh "$SEED"
  [ -z "$output" ]
  contains "$stderr" "usage: seed-acceptance-seal.zsh --repo <dir>"
  run -2 zsh "$SEED" --repo "$WORK" --rendered
  run -2 zsh "$SEED" --repo "$WORK" --bogus x
}

@test "#3850 a manifest the seed wrote is broken by an unlisted file, so the check is not vacuous" {
  render_smoke
  run -0 zsh "$SEED" --repo "$WORK" --rendered cli/test_smoke.py
  render_seal_pair
  printf 'def test_y():\n    assert True\n' > "$WORK/tests/acceptance/cli/test_more.py"
  run -1 --separate-stderr zsh "$WORK/scripts/check-acceptance-seal.zsh" check --repo "$WORK"
  contains "$stderr" "acceptance-seal: unlisted: cli/test_more.py"
}

@test "#3850 the workflow's job acceptance-seal runs the check on every pull request, with no path filter" {
  render_seal_pair
  local wf="$WORK/.github/workflows/acceptance-seal.yml"
  [ "$(yq -r '.jobs | keys | .[]' "$wf")" = "acceptance-seal" ]
  [ "$(yq -r '.on | has("pull_request")' "$wf")" = "true" ]
  [ "$(yq -r '.on.pull_request.paths // "none"' "$wf")" = "none" ]
  [ "$(yq -r '.on.pull_request["paths-ignore"] // "none"' "$wf")" = "none" ]
  [ "$(yq -r '.jobs["acceptance-seal"].steps[-1].run' "$wf")" = "zsh scripts/check-acceptance-seal.zsh check --repo ." ]
  [ "$(yq -r '.jobs["acceptance-seal"].steps[-1] | has("continue-on-error")' "$wf")" = "false" ]
  [ "$(yq -r '.jobs["acceptance-seal"] | has("continue-on-error")' "$wf")" = "false" ]
}

@test "#3850 detect-stack never lists the three seal files as a gap, whatever interfaces it detects" {
  cd "$WORK"
  git init -q
  printf '[project]\nname = "x"\nversion = "0.1.0"\ndependencies = ["flask", "jinja2"]\n[project.scripts]\nx = "x:main"\n' > pyproject.toml
  out=$(bash "$DETECT" 2>/dev/null)
  [ "$(jq -r '.missing_artifacts | index(".github/workflows/acceptance.yml")' <<<"$out")" != "null" ]
  [ "$(jq -r '[.missing_artifacts[] | select(. == "tests/acceptance/SEALED.json" or . == "scripts/check-acceptance-seal.zsh" or . == ".github/workflows/acceptance-seal.yml")] | length' <<<"$out")" = "0" ]
  mkdir -p tests/acceptance
  printf '{"schema":"acceptance-seal/v1","files":{}}\n' > tests/acceptance/SEALED.json
  out=$(bash "$DETECT" 2>/dev/null)
  [ "$(jq -r '[.missing_artifacts[] | select(. == "scripts/check-acceptance-seal.zsh" or . == ".github/workflows/acceptance-seal.yml")] | length' <<<"$out")" = "0" ]
  # A library-only repo: no interface makes the acceptance stage a gap.
  rm -rf tests
  printf '[project]\nname = "x"\nversion = "0.1.0"\n' > pyproject.toml
  out=$(bash "$DETECT" 2>/dev/null)
  [ "$(jq -r '.missing_artifacts | index(".maintenance.yml")' <<<"$out")" != "null" ]
  [ "$(jq -r '.missing_artifacts | index(".github/workflows/acceptance.yml")' <<<"$out")" = "null" ]
  [ "$(jq -r '[.missing_artifacts[] | select(. == "tests/acceptance/SEALED.json" or . == "scripts/check-acceptance-seal.zsh" or . == ".github/workflows/acceptance-seal.yml")] | length' <<<"$out")" = "0" ]
}

@test "#3850 detect-stack holds the cli smoke test out once the repo carries the manifest" {
  cd "$WORK"
  git init -q
  printf '[project]\nname = "x"\nversion = "0.1.0"\n[project.scripts]\nx = "x:main"\n' > pyproject.toml
  out=$(bash "$DETECT" 2>/dev/null)
  [ "$(jq -r '.missing_artifacts | index("tests/acceptance/cli/test_smoke.py")' <<<"$out")" != "null" ]
  mkdir -p tests/acceptance
  printf '{"schema":"acceptance-seal/v1","files":{}}\n' > tests/acceptance/SEALED.json
  out=$(bash "$DETECT" 2>/dev/null)
  [ "$(jq -r '.missing_artifacts | index("tests/acceptance/cli/test_smoke.py")' <<<"$out")" = "null" ]
  [ "$(jq -r '[.missing_artifacts[] | select(startswith("tests/acceptance/"))] | length' <<<"$out")" = "0" ]
  run -0 zsh "$QUALITY" check --repo "$WORK"
  [ "$output" = "acceptance-seal: intact" ]
}

# bats test_tags=pin
@test "#3850 ARCHITECTURE.md records bootstrap's first manifest under the acceptance seal contract" {
  local sec
  sec="$(awk '/^## Acceptance seal contract/{f=1; print; next} f && /^## /{exit} f' "$ARCH" | tr '\n' ' ' | tr -s ' ')"
  contains "$sec" 'In a new repo, bootstrap writes the first manifest. It lists every file bootstrap rendered under `tests/acceptance/`, each with the hash of the rendered file and `story` 0, so no file there is unlisted on the first commit; a repo where bootstrap rendered none gets `"files": {}`. From then on only `seal` writes the manifest. Once a repo carries the manifest, bootstrap renders no file under `tests/acceptance/`.'
}

# bats test_tags=pin
@test "#3850 SKILL.md §3g seeds the seal with the acceptance stage, in order, and never on a re-run" {
  local sec
  sec="$(awk '/^### 3g\. /{f=1; print; next} f && /^### /{exit} f' "$SKILL" | tr '\n' ' ' | tr -s ' ')"
  contains "$sec" 'whenever the working tree holds `.github/workflows/acceptance.yml` and `HEAD` does not, rendered by this run or by an earlier attempt of it, bootstrap also makes the repo adopted'
  contains "$sec" 'all three or none. A repo with no interface or only `library`, and every repo on the §3l IaC path, gets none of them.'
  contains "$sec" 'A run is a first bootstrap when `HEAD` holds no `.maintenance.yml` and no file with a provenance marker (Step 3.6), or the repo has no commit; every other run is a re-run.'
  contains "$sec" 'a first bootstrap that lands in State D seeds too'
  contains "$sec" '1. Copy every file this run renders under `tests/acceptance/` into the repo first'
  contains "$sec" '2. Write the first manifest, after that last render into `tests/acceptance/`:'
  contains "$sec" '"<skill-base-dir>/scripts/seed-acceptance-seal.zsh" --repo "<repo-path>"'
  contains "$sec" 'If either of the two cannot be rendered and copied, delete the `SEALED.json` step 2 wrote and whichever of the two was copied, and name it in the final report, so none of the three stays.'
  contains "$sec" 'A manifest `HEAD` does not hold is not an adoption but what an earlier attempt of this first bootstrap left: delete it and run step 2 again.'
  contains "$sec" '3. Only on its exit 0, render the other two'
  contains "$sec" 'On exit 1 — the repo already carries a manifest, or holds a file under `tests/acceptance/` no `--rendered` names — render neither'
  contains "$sec" '`detect-stack.sh` never lists one of the three in `missing_artifacts`, so a re-run'\''s gap-fill adds none of them.'
  contains "$sec" 'It lists each rendered file with the SHA-256 of the file and `story` 0, and writes `"files": {}` when none was rendered.'
  contains "$sec" 'It reports on every pull request, and Step 4b makes it a required context (#3851).'
  contains "$sec" '**A re-run never seeds, and never renders into an adopted tree.**'
}

# bats test_tags=pin
@test "#3850 SKILL.md State D's gap-fill neither adopts a repo nor renders into an adopted tree" {
  local flat
  flat="$(tr '\n' ' ' < "$SKILL" | tr -s ' ')"
  contains "$flat" "(Rendering either blind trips \`render.zsh\`'s leftover check by design, so this never fails silently.) The smoke test is never listed in a repo that carries \`tests/acceptance/SEALED.json\`, and the acceptance seal's three files are never listed at all: a re-run's gap-fill neither adopts a repo nor renders into an adopted \`tests/acceptance/\`, and a first bootstrap that lands here seeds the seal after this gap-fill"
}
