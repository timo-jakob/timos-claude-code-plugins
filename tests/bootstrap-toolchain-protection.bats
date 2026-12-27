#!/usr/bin/env bats
#
# #1671 — branch-protection.sh and preflight.sh take the RESOLVED toolchain (--static-analysis / --vulnerabilities), never
# --visibility. The oracle is #1670's D1 context rule and its D4 table of eight
# combinations, restated below as literal sets: the expected values are the
# issue's, never read back from the script under test.

bats_require_minimum_version 1.5.0

load assertions

setup() {
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  SCRIPTS="$REPO_ROOT/development/skills/bootstrap/scripts"
  PROTECT="$SCRIPTS/branch-protection.sh"
  PREFLIGHT="$SCRIPTS/preflight.sh"
  SKILL="$REPO_ROOT/development/skills/bootstrap/SKILL.md"
  GOLDEN="$REPO_ROOT/tests/fixtures/branch-protection-golden"
  STUB_BIN="$BATS_TEST_TMPDIR/stub-bin"
  mkdir -p "$STUB_BIN"
  # the fixture repo branch-protection.sh probes for on-disk workflows
  W="$BATS_TEST_TMPDIR/repo"
  mkdir -p "$W/.github/workflows"
  CALLS="$BATS_TEST_TMPDIR/external-calls.log"
  : > "$CALLS"
  export CALLS
}

# gh answers the repo and a token; curl records each --data payload, one
# compact JSON document per line, so the first line is the protection PUT.
protection_stubs() {
  CURL_DATA="$BATS_TEST_TMPDIR/curl-data.txt"
  : > "$CURL_DATA"
  export CURL_DATA
  cat > "$STUB_BIN/gh" <<'EOF'
#!/bin/sh
case "$1 $2" in
  "repo view") echo "acme/app" ;;
  "auth token") echo "stub-token" ;;
esac
exit 0
EOF
  cat > "$STUB_BIN/curl" <<'EOF'
#!/bin/sh
prev=""
for a in "$@"; do
  if [ "$prev" = "--data" ]; then
    printf '%s' "$a" | jq -c . >> "$CURL_DATA" 2>/dev/null || printf '%s\n' "$a" >> "$CURL_DATA"
  fi
  prev="$a"
done
echo "200"
exit 0
EOF
  chmod +x "$STUB_BIN/gh" "$STUB_BIN/curl"
}

# The required contexts of the protection PUT, one per line, sorted.
put_contexts() {
  head -1 "$CURL_DATA" | jq -r '.required_status_checks.contexts[]' | LC_ALL=C sort
}

# The #1670 D4 table. Fixture: python + Dockerfile.
# row | static_analysis | vulnerabilities | code_scanning
D4_ROWS=(
  "1 sonarcloud snyk codeql"
  "2 sonarcloud snyk none"
  "3 sonarcloud trivy codeql"
  "4 sonarcloud trivy none"
  "5 sonarqube trivy none"
  "6 sonarqube snyk none"
  "7 sonarcloud trivy none"
  "8 sonarcloud snyk none"
)

# A D4 row's context set, one per line, sorted — the table's literal column.
d4_contexts() {
  local b="test-and-coverage semgrep pre-commit license-fs image"
  case "$1" in
    1) printf '%s\n' $b sonarcloud "analyze (python)" ;;
    2) printf '%s\n' $b sonarcloud ;;
    3) printf '%s\n' $b sonarcloud trivy-fs "analyze (python)" ;;
    4) printf '%s\n' $b sonarcloud trivy-fs ;;
    5) printf '%s\n' $b sonarqube trivy-fs ;;
    6) printf '%s\n' $b sonarqube ;;
    7) printf '%s\n' $b sonarcloud trivy-fs ;;
    8) printf '%s\n' $b sonarcloud ;;
  esac | LC_ALL=C sort
}

# Run branch-protection.sh for one D4 row: --has-codeql true exactly when the
# row's code_scanning is codeql, as Step 4b passes it.
protect_row() {
  local sa="$1" v="$2" cs="$3" codeql=false
  [ "$cs" = codeql ] && codeql=true
  (cd "$W" && env PATH="$STUB_BIN:$PATH" bash "$PROTECT" \
    --static-analysis "$sa" --vulnerabilities "$v" --has-dockerfile true \
    --has-codeql "$codeql" --codeql-languages python --sole-go false --default-branch main)
}

# branch-protection.sh in the fixture repo, with the given flags verbatim.
protect_in_fixture() {
  (cd "$W" && env PATH="$STUB_BIN:$PATH" bash "$PROTECT" "$@")
}

# --- AC1 / AC5: no visibility, from any source ---------------------------------------

@test "#1671 AC1: --visibility exits 1 on both scripts, naming both toolchain flags, with or without other flags" {
  protection_stubs
  local s
  for s in "$PROTECT" "$PREFLIGHT"; do
    # alone …
    run --separate-stderr env PATH="$STUB_BIN:$PATH" bash "$s" --visibility public
    [ "$status" -eq 1 ]
    contains "$stderr" '--static-analysis'
    contains "$stderr" '--vulnerabilities'
    # … after a complete, otherwise-valid toolchain (no alias beside the new flags) …
    run --separate-stderr env PATH="$STUB_BIN:$PATH" bash "$s" \
      --static-analysis sonarcloud --vulnerabilities snyk --visibility private
    [ "$status" -eq 1 ]
    contains "$stderr" '--static-analysis'
    contains "$stderr" '--vulnerabilities'
    # … and before one, on the IaC path too, where the toolchain is never read
    run --separate-stderr env PATH="$STUB_BIN:$PATH" bash "$s" \
      --visibility public --iac-only kubernetes
    [ "$status" -eq 1 ]
    contains "$stderr" '--static-analysis'
  done
  # refused before any external call: no rule was ever PUT
  [ ! -s "$CURL_DATA" ]
}

@test "#1671 AC5: neither script holds a visibility variable or looks visibility up" {
  local s
  for s in "$PROTECT" "$PREFLIGHT"; do
    run ! grep -nE 'VISIBILITY|visibility[A-Za-z_]*=' "$s"
    # no gh lookup, no visibility read from .maintenance.yml (its `gate:` is read for #2616)
    run ! grep -nE 'json[^#]*visibility|isPrivate|\.visibility|visibility[^#]*\.maintenance\.yml' "$s"
    # the one `--visibility` arm is the refusal: its next line dies
    [ "$(grep -c -- '--visibility)' "$s")" -eq 1 ]
    grep -A2 -- '--visibility)' "$s" | grep -q 'die "--visibility is no longer accepted'
  done
}

@test "#1671: a missing or out-of-set toolchain value is refused off the IaC path" {
  protection_stubs
  local s
  for s in "$PROTECT" "$PREFLIGHT"; do
    run --separate-stderr env PATH="$STUB_BIN:$PATH" bash "$s" --vulnerabilities snyk
    [ "$status" -eq 1 ]
    contains "$stderr" '--static-analysis must be sonarcloud, sonarqube or none'
    run --separate-stderr env PATH="$STUB_BIN:$PATH" bash "$s" --static-analysis sonarcloud
    [ "$status" -eq 1 ]
    contains "$stderr" '--vulnerabilities must be snyk, trivy or none'
    run --separate-stderr env PATH="$STUB_BIN:$PATH" bash "$s" \
      --static-analysis sonarcloud --vulnerabilities grype
    [ "$status" -eq 1 ]
    contains "$stderr" '--vulnerabilities must be snyk, trivy or none'
    run --separate-stderr env PATH="$STUB_BIN:$PATH" bash "$s" \
      --static-analysis public --vulnerabilities snyk
    [ "$status" -eq 1 ]
    contains "$stderr" '--static-analysis must be sonarcloud, sonarqube or none'
    # near misses pin both regex anchors and the case, as --iac-only's kubernetesx/xkubernetes/Kubernetes do (tests/iac-only-enum.bats)
    local v
    for v in sonarcloudx xsonarqube SonarCloud; do
      run --separate-stderr env PATH="$STUB_BIN:$PATH" bash "$s" --static-analysis "$v" --vulnerabilities snyk
      [ "$status" -eq 1 ]
      contains "$stderr" '--static-analysis must be sonarcloud, sonarqube or none'
    done
    for v in snykx xtrivy Snyk; do
      run --separate-stderr env PATH="$STUB_BIN:$PATH" bash "$s" --static-analysis sonarcloud --vulnerabilities "$v"
      [ "$status" -eq 1 ]
      contains "$stderr" '--vulnerabilities must be snyk, trivy or none'
    done
    # a flag with no value is named, never `$2: unbound variable`
    for v in --static-analysis --vulnerabilities; do
      run --separate-stderr env PATH="$STUB_BIN:$PATH" bash "$s" "$v"
      [ "$status" -eq 1 ]
      contains "$stderr" "$v must be"
      lacks "$stderr" 'unbound variable'
    done
  done
  [ ! -s "$CURL_DATA" ]
}

# --- #1352: the boolean flags, valueless flags and the PUT's temp file -----------------

# A complete, otherwise-valid language-app invocation, then the given flags.
protect_valid_plus() {
  (cd "$W" && env PATH="$STUB_BIN:$PATH" bash "$PROTECT" \
    --static-analysis sonarcloud --vulnerabilities snyk --sole-go false --default-branch main "$@")
}

# One boolean flag refuses every non-boolean value with its typed message, before
# any rule is PUT: case variants, affixes that pin both regex anchors, an empty
# value and a following flag swallowed as the value.
assert_boolean_flag_refuses() {
  local flag="$1" v
  protection_stubs
  for v in True TRUE yes 1 truex xfalse "" --default-branch; do
    run --separate-stderr protect_valid_plus "$flag" "$v"
    [ "$status" -eq 1 ]
    contains "$stderr" "$flag must be true or false"
  done
  [ ! -s "$CURL_DATA" ]
  # both literal values still get past validation to the PUT
  for v in true false; do
    run --separate-stderr protect_valid_plus "$flag" "$v"
    lacks "$stderr" "$flag must be true or false"
  done
  [ -s "$CURL_DATA" ]
}

@test "#1352: --has-dockerfile refuses a non-boolean value" {
  assert_boolean_flag_refuses --has-dockerfile
}

@test "#1352: --has-ko refuses a non-boolean value" {
  assert_boolean_flag_refuses --has-ko
}

@test "#1352: --has-codeql refuses a non-boolean value" {
  assert_boolean_flag_refuses --has-codeql
}

@test "#1352: --require-signed-commits refuses a non-boolean value" {
  assert_boolean_flag_refuses --require-signed-commits
}

@test "#1352: every value-taking flag given last with no value is named, never '\$2: unbound variable'" {
  protection_stubs
  local flag
  for flag in --has-dockerfile --has-ko --has-codeql --require-signed-commits; do
    run --separate-stderr protect_valid_plus "$flag"
    [ "$status" -eq 1 ]
    contains "$stderr" "$flag must be true or false"
    lacks "$stderr" 'unbound variable'
  done
  run --separate-stderr protect_valid_plus --codeql-languages
  [ "$status" -eq 1 ]
  contains "$stderr" '--codeql-languages needs a value'
  lacks "$stderr" 'unbound variable'
  run --separate-stderr protect_valid_plus --default-branch
  [ "$status" -eq 1 ]
  contains "$stderr" '--default-branch needs a value'
  lacks "$stderr" 'unbound variable'
  [ ! -s "$CURL_DATA" ]
}

# curl answering $1 to the request whose -X verb is $2 (PUT, PATCH or POST): an
# exit code > 0 is a transport failure (curl's own message on stderr, `000` on
# stdout); every other request answers 200.
curl_fails_on() {
  CURL_FAIL_EXIT="$1" CURL_FAIL_VERB="$2"
  export CURL_FAIL_EXIT CURL_FAIL_VERB
  cat > "$STUB_BIN/curl" <<'EOF'
#!/bin/sh
prev=""
verb=""
for a in "$@"; do
  [ "$prev" = "-X" ] && verb="$a"
  prev="$a"
done
if [ "$verb" = "$CURL_FAIL_VERB" ]; then
  echo "curl: (6) Could not resolve host: api.github.com" >&2
  printf '000'
  exit "$CURL_FAIL_EXIT"
fi
printf '200'
exit 0
EOF
  chmod +x "$STUB_BIN/curl"
}

# branch-protection.sh with mktemp stubbed to create its file in $PROTECT_TMP, so
# a leftover can be seen (a TMPDIR override is not portable: some macOS mktemp
# builds ignore it), then the given flags.
protect_with_tmpdir() {
  export PROTECT_TMP
  # each file it hands out is also logged, so a test can prove one was made
  printf '#!/bin/sh\nf="$PROTECT_TMP/body.$$"\n: > "$f"\necho "$f" >> "$PROTECT_TMP.log"\necho "$f"\n' \
    > "$STUB_BIN/mktemp"
  chmod +x "$STUB_BIN/mktemp"
  (cd "$W" && env PATH="$STUB_BIN:$PATH" bash "$PROTECT" \
    --static-analysis sonarcloud --vulnerabilities snyk --has-dockerfile false \
    --has-codeql false --sole-go false --default-branch main "$@")
}

@test "#1352: a curl transport failure on the protection PUT is diagnosed and leaves no temp file" {
  protection_stubs
  curl_fails_on 6 PUT
  PROTECT_TMP="$BATS_TEST_TMPDIR/tmp"
  mkdir -p "$PROTECT_TMP"
  run --separate-stderr protect_with_tmpdir
  [ "$status" -eq 1 ]
  contains "$stderr" 'could not reach the GitHub API (curl exited 6) — branch protection NOT applied'
  # a body file was made, and it is gone
  [ -s "$PROTECT_TMP.log" ]
  [ -z "$(ls -A "$PROTECT_TMP")" ]
}

@test "#1352: every answer to the protection PUT — 200, 403 or any other — leaves no temp file" {
  protection_stubs
  PROTECT_TMP="$BATS_TEST_TMPDIR/tmp"
  mkdir -p "$PROTECT_TMP"
  local code
  for code in 200 403 422; do
    printf '#!/bin/sh\nprintf %s\n' "$code" > "$STUB_BIN/curl"
    chmod +x "$STUB_BIN/curl"
    run --separate-stderr protect_with_tmpdir
    [ "$status" -eq "$([ "$code" = 422 ] && echo 1 || echo 0)" ]
    [ -z "$(ls -A "$PROTECT_TMP")" ]
  done
  # one body file per run was made, and every one is gone
  [ "$(wc -l < "$PROTECT_TMP.log")" -eq 3 ]
  contains "$stderr" 'Branch protection failed (HTTP 422)'
}

@test "#1352: a curl transport failure after the PUT says protection IS applied and names what is not" {
  protection_stubs
  PROTECT_TMP="$BATS_TEST_TMPDIR/tmp"
  mkdir -p "$PROTECT_TMP"
  curl_fails_on 7 PATCH
  run --separate-stderr protect_with_tmpdir
  [ "$status" -eq 1 ]
  contains "$output" 'Branch protection applied'
  contains "$stderr" 'could not reach the GitHub API (curl exited 7) — branch protection IS applied, but the repo merge settings are NOT'
  curl_fails_on 35 POST
  run --separate-stderr protect_with_tmpdir --require-signed-commits true
  [ "$status" -eq 1 ]
  contains "$stderr" 'could not reach the GitHub API (curl exited 35) — branch protection IS applied, but signed commits are NOT required'
  [ -z "$(ls -A "$PROTECT_TMP")" ]
}

# --- AC2: the eight D4 rows, as sets ----------------------------------------------------

@test "#1671 AC2: every D4 row requires exactly its D4 context set (codeql.yml on disk, no #1206 pair)" {
  protection_stubs
  touch "$W/.github/workflows/codeql.yml"
  local row n sa v cs
  for row in "${D4_ROWS[@]}"; do
    read -r n sa v cs <<< "$row"
    : > "$CURL_DATA"
    run protect_row "$sa" "$v" "$cs"
    [ "$status" -eq 0 ] || { echo "row $n exited $status: $output"; return 1; }
    [ "$(put_contexts)" = "$(d4_contexts "$n")" ] ||
      { echo "row $n: got [$(put_contexts | paste -sd, -)] want [$(d4_contexts "$n" | paste -sd, -)]"; return 1; }
  done
}

@test "#1671 AC2: with both #1206 halves on disk, every D4 row adds exactly no-cluster-deploy" {
  protection_stubs
  touch "$W/.github/workflows/codeql.yml" "$W/.github/workflows/no-cluster-deploy.yml"
  mkdir -p "$W/scripts"
  touch "$W/scripts/check-no-cluster-deploy.zsh"
  local row n sa v cs want
  for row in "${D4_ROWS[@]}"; do
    read -r n sa v cs <<< "$row"
    : > "$CURL_DATA"
    run protect_row "$sa" "$v" "$cs"
    [ "$status" -eq 0 ]
    want="$({ d4_contexts "$n"; echo no-cluster-deploy; } | LC_ALL=C sort)"
    [ "$(put_contexts)" = "$want" ] || { echo "row $n: got [$(put_contexts | paste -sd, -)]"; return 1; }
  done
}

# --- #3851: the acceptance seal's context, on the evidence of its two halves ----------

SEAL_WF=.github/workflows/acceptance-seal.yml
SEAL_SCRIPT=scripts/check-acceptance-seal.zsh

stage_seal() {
  mkdir -p "$W/scripts"
  touch "$W/$SEAL_WF" "$W/$SEAL_SCRIPT"
}

@test "#3851: with both seal halves on disk, every D4 row adds exactly acceptance-seal" {
  protection_stubs
  touch "$W/.github/workflows/codeql.yml"
  stage_seal
  local row n sa v cs want
  for row in "${D4_ROWS[@]}"; do
    read -r n sa v cs <<< "$row"
    : > "$CURL_DATA"
    run protect_row "$sa" "$v" "$cs"
    [ "$status" -eq 0 ] || { echo "row $n exited $status: $output"; return 1; }
    lacks "$output" 'NOT requiring the `acceptance-seal`'
    want="$({ d4_contexts "$n"; echo acceptance-seal; } | LC_ALL=C sort)"
    [ "$(put_contexts)" = "$want" ] || { echo "row $n: got [$(put_contexts | paste -sd, -)]"; return 1; }
  done
}

@test "#3851: with one seal half missing, the context is not required and the warning names the missing file" {
  protection_stubs
  local present missing
  for present in "$SEAL_WF" "$SEAL_SCRIPT"; do
    rm -f "$W/$SEAL_WF" "$W/$SEAL_SCRIPT"
    mkdir -p "$W/scripts"
    touch "$W/$present"
    missing="$SEAL_SCRIPT"
    [ "$present" = "$SEAL_SCRIPT" ] && missing="$SEAL_WF"
    : > "$CURL_DATA"
    run protect_row sonarcloud snyk none
    [ "$status" -eq 0 ] || { echo "$present exited $status: $output"; return 1; }
    contains "$output" "\`$missing\` is absent — NOT requiring the \`acceptance-seal\`"
    lacks "$output" "\`$present\` is absent"
    run ! grep -qx acceptance-seal <<< "$(put_contexts)"
    # positive control: the rule was PUT with the rest of the set
    [ "$(put_contexts)" = "$(d4_contexts 2)" ]
  done
}

@test "#3851: with neither seal half on disk, the context is not required and nothing warns about it" {
  protection_stubs
  run protect_row sonarcloud snyk none
  [ "$status" -eq 0 ]
  lacks "$output" 'acceptance-seal'
  [ "$(put_contexts)" = "$(d4_contexts 2)" ]
}

@test "#3851: a narrowed sole-Go repo keeps acceptance-seal, with both halves on disk" {
  protection_stubs
  stage_go_ci
  stage_go_gate
  stage_seal
  run protect_in_fixture --static-analysis sonarcloud --vulnerabilities trivy --has-dockerfile false \
    --has-ko false --has-codeql false --sole-go true --default-branch main
  [ "$status" -eq 0 ] || { echo "$output"; return 1; }
  [ "$(put_contexts)" = "$(printf '%s\n' acceptance-seal gate sonarcloud | LC_ALL=C sort)" ] ||
    { echo "got [$(put_contexts | paste -sd, -)]"; return 1; }
  # and the sole-Go set without the seal: the narrowing itself adds nothing
  rm -f "$W/$SEAL_WF" "$W/$SEAL_SCRIPT"
  : > "$CURL_DATA"
  run protect_in_fixture --static-analysis sonarcloud --vulnerabilities trivy --has-dockerfile false \
    --has-ko false --has-codeql false --sole-go true --default-branch main
  [ "$status" -eq 0 ]
  [ "$(put_contexts)" = "$(printf '%s\n' gate sonarcloud | LC_ALL=C sort)" ]
}

@test "#3851: the IaC path never requires acceptance-seal, whatever is on disk" {
  protection_stubs
  cp "$REPO_ROOT/development/skills/bootstrap/templates/iac/.github/workflows/kubernetes-ci.yml.tmpl" \
    "$W/.github/workflows/kubernetes-ci.yml"
  cp "$REPO_ROOT/development/skills/bootstrap/templates/opentofu/.github/workflows/opentofu-ci.yml.tmpl" \
    "$W/.github/workflows/opentofu-ci.yml"
  local topic state
  for topic in kubernetes opentofu; do
    for state in both workflow script; do
      rm -f "$W/$SEAL_WF" "$W/$SEAL_SCRIPT"
      mkdir -p "$W/scripts"
      case "$state" in
        both) touch "$W/$SEAL_WF" "$W/$SEAL_SCRIPT" ;;
        workflow) touch "$W/$SEAL_WF" ;;
        script) touch "$W/$SEAL_SCRIPT" ;;
      esac
      : > "$CURL_DATA"
      run protect_in_fixture --has-dockerfile false --has-codeql false --iac-only "$topic" --default-branch main
      [ "$status" -eq 0 ] || { echo "$topic/$state exited $status: $output"; return 1; }
      [ "$(put_contexts)" = gate ] || { echo "$topic/$state: got [$(put_contexts | paste -sd, -)]"; return 1; }
      lacks "$output" 'acceptance-seal'
    done
  done
}

# bats test_tags=pin
@test "#3851: SKILL.md Step 4b states when acceptance-seal is required, and its one-half fallback" {
  local joined
  joined="$(tr '\n' ' ' < "$SKILL" | tr -s ' ')"
  contains "$joined" 'and `acceptance-seal` when both `.github/workflows/acceptance-seal.yml` and `scripts/check-acceptance-seal.zsh` are on disk (#3851), on a sole-Go repo too, since its gate runs no seal check, and never on the IaC path.'
  contains "$joined" '**The acceptance seal'"'"'s fallback (#3851).** The script also exits 0 after `WARN`ing that one of the seal'"'"'s two halves'
  contains "$joined" 'When `tests/acceptance/SEALED.json` is in the repo, restore the missing half as §3g step 3 renders it and re-run the script, or list it as an outstanding Step 5 item. When it is not, the half on disk is what a failed seed left: delete it and report the seal as not seeded, never restore the other.'
  contains "$joined" 'Never report `acceptance-seal` as required after that warning. A repo with neither half and no `SEALED.json` was never sealed, and the script says nothing; a `SEALED.json` with neither half is an outstanding Step 5 item.'
  contains "$joined" '4. Once all three are in the repo, render `SETUP.md` with `render.zsh --acceptance-seal true`'
  contains "$joined" 'Every render of `SETUP.md` takes the flag from disk, on a re-run too, and the toolchain refresh passes it among its value flags: `--acceptance-seal true` exactly when'
  contains "$joined" 'the condition Step 4b'"'"'s script requires the context on, and `--acceptance-seal false` otherwise.'
  contains "$joined" '| `ACCEPTANCE_SEAL` | `--acceptance-seal true` — §3g step 4'"'"'s rule (#3851)'
  local arch
  arch="$(tr '\n' ' ' < "$REPO_ROOT/ARCHITECTURE.md" | tr -s ' ')"
  contains "$arch" 'Bootstrap'"'"'s `branch-protection.sh` makes `acceptance-seal` a required context exactly when the workflow and the script are both on disk, off the IaC path'
}

@test "#1671 AC2: no Dockerfile drops image and nothing else (the per-stack half of D1)" {
  protection_stubs
  cd "$W"
  run env PATH="$STUB_BIN:$PATH" bash "$PROTECT" --static-analysis sonarcloud \
    --vulnerabilities snyk --has-dockerfile false --has-codeql false --sole-go false --default-branch main
  [ "$status" -eq 0 ]
  # the use case's row 8: private, python, no Dockerfile
  [ "$(put_contexts)" = "$(printf '%s\n' license-fs pre-commit semgrep sonarcloud test-and-coverage)" ]
}

# --- AC3: the analyze contexts ---------------------------------------------------------

@test "#1671 AC3: --has-codeql false drops every analyze context in every row" {
  protection_stubs
  touch "$W/.github/workflows/codeql.yml"
  local row n sa v cs
  for row in "${D4_ROWS[@]}"; do
    read -r n sa v cs <<< "$row"
    : > "$CURL_DATA"
    run protect_row "$sa" "$v" none
    [ "$status" -eq 0 ]
    run ! grep -q '^analyze' <<< "$(put_contexts)"
    # positive control: the PUT happened and carried the rest of the set
    grep -qx test-and-coverage <<< "$(put_contexts)"
  done
}

@test "#1671 AC3: --has-codeql true without codeql.yml on disk requires no analyze context and warns" {
  protection_stubs
  local row n sa v cs out
  for row in "${D4_ROWS[@]}"; do
    read -r n sa v cs <<< "$row"
    : > "$CURL_DATA"
    run protect_row "$sa" "$v" codeql
    [ "$status" -eq 0 ]
    out="$output"
    run ! grep -q '^analyze' <<< "$(put_contexts)"
    contains "$out" 'codeql.yml is absent'
    contains "$out" 'NOT requiring any'
  done
  # positive control: the same call WITH the workflow on disk does require it
  touch "$W/.github/workflows/codeql.yml"
  : > "$CURL_DATA"
  run protect_row sonarcloud snyk codeql
  grep -qx 'analyze (python)' <<< "$(put_contexts)"
  lacks "$output" 'codeql.yml is absent'
}

@test "#1671: --has-codeql true with codeql.yml on disk but no --codeql-languages requires no analyze context and warns" {
  protection_stubs
  touch "$W/.github/workflows/codeql.yml"
  run protect_in_fixture --static-analysis sonarcloud --vulnerabilities snyk \
    --has-dockerfile true --has-codeql true --sole-go false --default-branch main
  [ "$status" -eq 0 ]
  contains "$output" '--codeql-languages was not provided'
  run ! grep -q '^analyze' <<< "$(put_contexts)"
  # the rest of row 1 still came through
  [ "$(put_contexts)" = "$(d4_contexts 2)" ]
}

@test "#1671: every CodeQL language becomes its own analyze context" {
  protection_stubs
  touch "$W/.github/workflows/codeql.yml"
  run protect_in_fixture --static-analysis sonarcloud --vulnerabilities trivy \
    --has-dockerfile true --has-codeql true --codeql-languages "python javascript go" --sole-go false --default-branch main
  [ "$status" -eq 0 ]
  local want
  want="$({ d4_contexts 4; printf '%s\n' "analyze (python)" "analyze (javascript)" "analyze (go)"; } | LC_ALL=C sort)"
  [ "$(put_contexts)" = "$want" ]
}

@test "#1793: comma- and space-separated --codeql-languages require the identical set, and no context holds a comma" {
  protection_stubs
  touch "$W/.github/workflows/codeql.yml"
  # the literal oracle: row 4's set plus one analyze context per language
  local want langs
  want="$({ d4_contexts 4; printf '%s\n' "analyze (python)" "analyze (javascript)"; } | LC_ALL=C sort)"
  # space-separated, comma-separated, and the rendered `, ` form of {{CODEQL_LANGUAGES}}
  for langs in "python javascript" "python,javascript" "python, javascript"; do
    : > "$CURL_DATA"
    run protect_in_fixture --static-analysis sonarcloud --vulnerabilities trivy \
      --has-dockerfile true --has-codeql true --codeql-languages "$langs" --sole-go false --default-branch main
    [ "$status" -eq 0 ] || { echo "[$langs] exited $status: $output"; return 1; }
    [ "$(put_contexts)" = "$want" ] ||
      { echo "[$langs]: got [$(put_contexts | paste -sd '|' -)] want [$(printf '%s\n' "$want" | paste -sd '|' -)]"; return 1; }
    run ! grep -q ',' <<< "$(put_contexts)"
  done
  # every comma is a separator, not just the first
  : > "$CURL_DATA"
  run protect_in_fixture --static-analysis sonarcloud --vulnerabilities trivy \
    --has-dockerfile true --has-codeql true --codeql-languages "python,javascript,go" --sole-go false --default-branch main
  [ "$(put_contexts)" = "$({ d4_contexts 4; printf '%s\n' "analyze (python)" "analyze (javascript)" "analyze (go)"; } | LC_ALL=C sort)" ]
}

@test "#1793: SKILL.md Step 4b accepts either --codeql-languages form" {
  local block
  block="$(awk -v s="scripts/branch-protection.sh\" \\\\" 'index($0, s) { on = 1 } on { print } on && !/\\$/ { exit }' "$SKILL")"
  contains "$block" '--codeql-languages "<CodeQL language list when has-codeql=true'
  contains "$block" 'either form is accepted'
  lacks "$block" 'NOT the comma-separated'
  # the example is the mapped CodeQL ID a codeql.yml matrix reports, never the detected name
  contains "$block" "the same mapped IDs as {{CODEQL_LANGUAGES}}, e.g. 'python javascript-typescript'"
  lacks "$block" "e.g. 'python javascript'"
}

@test "#1671: the ko lane provides image only when ko-image.yml is on disk, and says so otherwise" {
  protection_stubs
  # ko without its workflow: no image, and the fail-open is visible
  run protect_in_fixture --static-analysis sonarcloud --vulnerabilities snyk \
    --has-dockerfile false --has-ko true --has-codeql false --sole-go false --default-branch main
  [ "$status" -eq 0 ]
  contains "$output" '.ko.yaml was detected but .github/workflows/ko-image.yml is absent'
  run ! grep -qx image <<< "$(put_contexts)"
  # with it: image is required
  touch "$W/.github/workflows/ko-image.yml"
  : > "$CURL_DATA"
  run protect_in_fixture --static-analysis sonarcloud --vulnerabilities snyk \
    --has-dockerfile false --has-ko true --has-codeql false --sole-go false --default-branch main
  [ "$status" -eq 0 ]
  grep -qx image <<< "$(put_contexts)"
  # both lanes at once: one image context, and the collision is named
  : > "$CURL_DATA"
  run protect_in_fixture --static-analysis sonarcloud --vulnerabilities snyk \
    --has-dockerfile true --has-ko true --has-codeql false --sole-go false --default-branch main
  [ "$status" -eq 0 ]
  [ "$(put_contexts | grep -cx image)" -eq 1 ]
  contains "$output" 'Both a Dockerfile and a root .ko.yaml were detected'
}

@test "#1946: the React WebUI contexts are required if and only if webui-quality.yml and its noop are both on disk" {
  protection_stubs
  local without with half
  # without either workflow: neither context, and no warning (a non-React repo)
  run protect_in_fixture --static-analysis sonarcloud --vulnerabilities snyk \
    --has-dockerfile false --has-codeql false --sole-go false --default-branch main
  [ "$status" -eq 0 ]
  without="$(put_contexts)"
  run ! grep -qx 'e2e (playwright)' <<< "$without"
  run ! grep -qx 'lighthouse (budgets)' <<< "$without"
  lacks "$output" 'lighthouse (budgets)'
  # either half alone: still neither, and the missing half is named
  for half in webui-quality.yml webui-quality-noop.yml; do
    rm -f "$W/.github/workflows/webui-quality.yml" "$W/.github/workflows/webui-quality-noop.yml"
    touch "$W/.github/workflows/$half"
    : > "$CURL_DATA"
    run protect_in_fixture --static-analysis sonarcloud --vulnerabilities snyk \
      --has-dockerfile false --has-codeql false --sole-go false --default-branch main
    [ "$status" -eq 0 ]
    [ "$(put_contexts)" = "$without" ] || { echo "with only $half: $(put_contexts)"; false; }
    if [ "$half" = webui-quality.yml ]; then
      contains "$output" '`.github/workflows/webui-quality-noop.yml` is absent — NOT requiring `e2e (playwright)`'
    else
      contains "$output" '`.github/workflows/webui-quality.yml` is absent — NOT requiring `e2e (playwright)`'
    fi
  done
  # with both: exactly those two contexts are added, each once, and nothing else moves
  touch "$W/.github/workflows/webui-quality.yml" "$W/.github/workflows/webui-quality-noop.yml"
  : > "$CURL_DATA"
  run protect_in_fixture --static-analysis sonarcloud --vulnerabilities snyk \
    --has-dockerfile false --has-codeql false --sole-go false --default-branch main
  [ "$status" -eq 0 ]
  with="$(put_contexts)"
  [ "$with" = "$({ printf '%s\n' "$without"; echo 'e2e (playwright)'; echo 'lighthouse (budgets)'; } | LC_ALL=C sort)" ] \
    || { printf 'without:\n%s\nwith:\n%s\n' "$without" "$with"; false; }
}

@test "#2122: a Go repo's gate is required in addition to its contexts if and only if go-ci.yml is on disk" {
  protection_stubs
  local without with
  # the Go language-app set as a ko lane bootstraps it: ko-image.yml on disk
  touch "$W/.github/workflows/ko-image.yml"
  run protect_in_fixture --static-analysis sonarcloud --vulnerabilities trivy \
    --has-dockerfile false --has-ko true --has-codeql false --sole-go false --default-branch main
  [ "$status" -eq 0 ]
  without="$(put_contexts)"
  # a Go repo bootstrapped before #2122 has no go-ci.yml: nothing would report `gate`
  run ! grep -qx gate <<< "$without"
  # a go-ci.yml with no `gate` job would never report it either
  touch "$W/.github/workflows/go-ci.yml"
  : > "$CURL_DATA"
  run protect_in_fixture --static-analysis sonarcloud --vulnerabilities trivy \
    --has-dockerfile false --has-ko true --has-codeql false --sole-go false --default-branch main
  [ "$status" -eq 0 ]
  [ "$(put_contexts)" = "$without" ]
  cp "$REPO_ROOT/development/skills/bootstrap/templates/languages/go/.github/workflows/go-ci.yml.tmpl" \
    "$W/.github/workflows/go-ci.yml"
  : > "$CURL_DATA"
  run protect_in_fixture --static-analysis sonarcloud --vulnerabilities trivy \
    --has-dockerfile false --has-ko true --has-codeql false --sole-go false --default-branch main
  [ "$status" -eq 0 ]
  with="$(put_contexts)"
  # in ADDITION: every existing context stays, and `gate` is added exactly once
  [ "$with" = "$({ printf '%s\n' "$without"; echo gate; } | LC_ALL=C sort)" ] \
    || { printf 'without:\n%s\nwith:\n%s\n' "$without" "$with"; false; }
  grep -qx test-and-coverage <<< "$with"
  grep -qx image <<< "$with"
}

# --- #2616: a sole-Go repo requires gate plus the service-backed and publishing contexts ---

GO_CI_TMPL_REL=development/skills/bootstrap/templates/languages/go/.github/workflows/go-ci.yml.tmpl

GO_GATE_TMPL_REL=development/skills/bootstrap/templates/languages/go/scripts/go-gate.zsh.tmpl

stage_go_ci() {
  cp "$REPO_ROOT/$GO_CI_TMPL_REL" "$W/.github/workflows/go-ci.yml"
}

# the template's gate script, which carries #2614's secrets stage (its `gitleaks git` line),
# plus bootstrap's own .pre-commit-config.yaml, whose semgrep hook the gate's pre-commit stage runs
stage_go_gate() {
  mkdir -p "$W/scripts"
  cp "$REPO_ROOT/$GO_GATE_TMPL_REL" "$W/scripts/go-gate.zsh"
  cp "$REPO_ROOT/development/skills/bootstrap/templates/common/.pre-commit-config.yaml.tmpl" "$W/.pre-commit-config.yaml"
}

@test "#2616: every sole-Go static_analysis x image provider x CodeQL row requires exactly its sole-Go set" {
  protection_stubs
  stage_go_ci
  stage_go_gate
  # both #1206 halves on disk: no-cluster-deploy is folded into the gate all the same
  touch "$W/.github/workflows/no-cluster-deploy.yml"
  mkdir -p "$W/scripts"
  touch "$W/scripts/check-no-cluster-deploy.zsh"
  local sa img cs df ko codeql want
  for sa in sonarcloud sonarqube none; do
    for img in none dockerfile ko; do
      for cs in none codeql; do
        df=false ko=false codeql=false
        rm -f "$W/.github/workflows/ko-image.yml" "$W/.github/workflows/codeql.yml"
        [ "$img" = dockerfile ] && df=true
        if [ "$img" = ko ]; then ko=true; touch "$W/.github/workflows/ko-image.yml"; fi
        if [ "$cs" = codeql ]; then codeql=true; touch "$W/.github/workflows/codeql.yml"; fi
        : > "$CURL_DATA"
        run protect_in_fixture --static-analysis "$sa" --vulnerabilities trivy --has-dockerfile "$df" \
          --has-ko "$ko" --has-codeql "$codeql" --codeql-languages go --sole-go true --default-branch main
        [ "$status" -eq 0 ] || { echo "$sa/$img/$cs exited $status: $output"; return 1; }
        # the literal oracle from #2128's Design §5
        want="$({
          echo gate
          [ "$sa" = none ] || echo "$sa"
          [ "$img" = none ] || echo image
          [ "$cs" = none ] || echo "analyze (go)"
        } | LC_ALL=C sort)"
        [ "$(put_contexts)" = "$want" ] ||
          { echo "$sa/$img/$cs: got [$(put_contexts | paste -sd, -)] want [$(printf '%s\n' "$want" | paste -sd, -)]"; return 1; }
      done
    done
  done
}

@test "#2616: a narrowed Go+Swift repo keeps test-and-coverage, which its quality workflow's Swift job reports" {
  protection_stubs
  stage_go_ci
  stage_go_gate
  touch "$W/.github/workflows/ko-image.yml"
  local vis
  for vis in public private; do
    rm -f "$W"/.github/workflows/quality-*.yml
    printf 'jobs:\n  test-and-coverage-swift:\n    name: test-and-coverage\n' > "$W/.github/workflows/quality-$vis.yml"
    : > "$CURL_DATA"
    run protect_in_fixture --static-analysis sonarcloud --vulnerabilities trivy --has-dockerfile false \
      --has-ko true --has-codeql false --sole-go true --default-branch main
    [ "$status" -eq 0 ] || { echo "$vis exited $status: $output"; return 1; }
    [ "$(put_contexts)" = "$(printf '%s\n' gate image sonarcloud test-and-coverage | LC_ALL=C sort)" ] ||
      { echo "$vis: got [$(put_contexts | paste -sd, -)]"; return 1; }
  done
  # the keep applies only to a narrowed repo: --sole-go false, and a sole-Go fallback,
  # keep the full set with the Swift job on disk, semgrep and pre-commit included
  local full
  full="$(printf '%s\n' gate image license-fs pre-commit semgrep sonarcloud test-and-coverage trivy-fs | LC_ALL=C sort)"
  : > "$CURL_DATA"
  run protect_in_fixture --static-analysis sonarcloud --vulnerabilities trivy --has-dockerfile false \
    --has-ko true --has-codeql false --sole-go false --default-branch main
  [ "$status" -eq 0 ]
  [ "$(put_contexts)" = "$full" ] || { echo "sole-go false: got [$(put_contexts | paste -sd, -)]"; return 1; }
  mv "$W/scripts/go-gate.zsh" "$W/scripts/go-gate.zsh.off"
  : > "$CURL_DATA"
  run protect_in_fixture --static-analysis sonarcloud --vulnerabilities trivy --has-dockerfile false \
    --has-ko true --has-codeql false --sole-go true --default-branch main
  [ "$status" -eq 0 ]
  [ "$(put_contexts)" = "$full" ] || { echo "fallback: got [$(put_contexts | paste -sd, -)]"; return 1; }
  mv "$W/scripts/go-gate.zsh.off" "$W/scripts/go-gate.zsh"
  # a sole-Go quality workflow that names the Swift job only outside a job key keeps the plain sole-Go set
  printf 'jobs:\n  # test-and-coverage-swift: rendered only with Swift\n  license-fs:\n    needs: [test-and-coverage-swift]\n' \
    > "$W/.github/workflows/quality-private.yml"
  : > "$CURL_DATA"
  run protect_in_fixture --static-analysis sonarcloud --vulnerabilities trivy --has-dockerfile false \
    --has-ko true --has-codeql false --sole-go true --default-branch main
  [ "$status" -eq 0 ]
  [ "$(put_contexts)" = "$(printf '%s\n' gate image sonarcloud | LC_ALL=C sort)" ]
}

@test "#2616: a mixed-Go repo (--sole-go false) with a real gate job requires the full language-app set plus gate" {
  protection_stubs
  stage_go_ci
  # every sole-Go narrowing probe passes on disk, so only --sole-go false keeps the full set
  stage_go_gate
  printf 'primary: go\ngate: make check\n' > "$W/.maintenance.yml"
  touch "$W/.github/workflows/ko-image.yml"
  run protect_in_fixture --static-analysis sonarcloud --vulnerabilities trivy --has-dockerfile false \
    --has-ko true --has-codeql false --sole-go false --default-branch main
  [ "$status" -eq 0 ]
  [ "$(put_contexts)" = "$(printf '%s\n' gate image license-fs pre-commit semgrep sonarcloud test-and-coverage trivy-fs | LC_ALL=C sort)" ]
  lacks "$output" 'NOT narrowing to the sole-Go set'
}

@test "#2616: --sole-go true without go-ci.yml requires the full language-app set and warns" {
  protection_stubs
  touch "$W/.github/workflows/ko-image.yml"
  run protect_in_fixture --static-analysis sonarcloud --vulnerabilities trivy --has-dockerfile false \
    --has-ko true --has-codeql false --sole-go true --default-branch main
  [ "$status" -eq 0 ]
  contains "$output" '`.github/workflows/go-ci.yml` is absent — NOT narrowing to the sole-Go set'
  # exactly the --sole-go false set for the same repo
  local sole
  sole="$(put_contexts)"
  : > "$CURL_DATA"
  run protect_in_fixture --static-analysis sonarcloud --vulnerabilities trivy --has-dockerfile false \
    --has-ko true --has-codeql false --sole-go false --default-branch main
  [ "$sole" = "$(put_contexts)" ]
  grep -qx test-and-coverage <<< "$sole"
}

# the full language-app set plus gate for the go-ci.yml + ko fixture: the --sole-go false oracle
full_go_set() {
  printf '%s\n' gate image license-fs pre-commit semgrep sonarcloud test-and-coverage trivy-fs | LC_ALL=C sort
}

@test "#2616: --sole-go true with a pre-#2614 scripts/go-gate.zsh (no secrets stage) requires the full set and warns" {
  protection_stubs
  stage_go_ci
  touch "$W/.github/workflows/ko-image.yml"
  # a pre-#2614 gate script: the template with its secrets stage removed
  mkdir -p "$W/scripts"
  grep -v '^gitleaks git ' "$REPO_ROOT/$GO_GATE_TMPL_REL" > "$W/scripts/go-gate.zsh"
  run protect_in_fixture --static-analysis sonarcloud --vulnerabilities trivy --has-dockerfile false \
    --has-ko true --has-codeql false --sole-go true --default-branch main
  [ "$status" -eq 0 ]
  contains "$output" '`scripts/go-gate.zsh` is absent or predates #2614 — NOT narrowing to the sole-Go set:'
  contains "$output" 'Re-run /development:bootstrap to refresh scripts/go-gate.zsh.'
  [ "$(put_contexts)" = "$(full_go_set)" ]
}

@test "#2616: --sole-go true with go-ci.yml but no scripts/go-gate.zsh requires the full set and warns" {
  protection_stubs
  stage_go_ci
  touch "$W/.github/workflows/ko-image.yml"
  run protect_in_fixture --static-analysis sonarcloud --vulnerabilities trivy --has-dockerfile false \
    --has-ko true --has-codeql false --sole-go true --default-branch main
  [ "$status" -eq 0 ]
  contains "$output" '`scripts/go-gate.zsh` is absent or predates #2614 — NOT narrowing to the sole-Go set:'
  contains "$output" 'Re-run /development:bootstrap to refresh scripts/go-gate.zsh.'
  [ "$(put_contexts)" = "$(full_go_set)" ]
}

@test "#2616: --sole-go true with a custom recorded gate: command requires the full set and warns" {
  protection_stubs
  stage_go_ci
  stage_go_gate
  touch "$W/.github/workflows/ko-image.yml"
  printf 'primary: go\ngate: golangci-lint run\n' > "$W/.maintenance.yml"
  run protect_in_fixture --static-analysis sonarcloud --vulnerabilities trivy --has-dockerfile false \
    --has-ko true --has-codeql false --sole-go true --default-branch main
  [ "$status" -eq 0 ]
  contains "$output" '`.maintenance.yml` records the gate command `golangci-lint run`, not `make check` —'
  [ "$(put_contexts)" = "$(full_go_set)" ]
}

@test "#2616: --sole-go true with no .pre-commit-config.yaml requires the full set and warns" {
  protection_stubs
  stage_go_ci
  stage_go_gate
  rm "$W/.pre-commit-config.yaml"
  touch "$W/.github/workflows/ko-image.yml"
  printf 'primary: go\ngate: make check\n' > "$W/.maintenance.yml"
  run protect_in_fixture --static-analysis sonarcloud --vulnerabilities trivy --has-dockerfile false \
    --has-ko true --has-codeql false --sole-go true --default-branch main
  [ "$status" -eq 0 ]
  contains "$output" '`.pre-commit-config.yaml` is absent — NOT narrowing to the sole-Go set:'
  [ "$(put_contexts)" = "$(full_go_set)" ]
}

@test "#2616: --sole-go true with a .pre-commit-config.yaml lacking the semgrep hook requires the full set and warns" {
  protection_stubs
  stage_go_ci
  stage_go_gate
  # a user-owned config with hooks, none of them semgrep
  printf 'repos:\n  - repo: https://github.com/golangci/golangci-lint\n    hooks:\n      - id: golangci-lint\n' \
    > "$W/.pre-commit-config.yaml"
  touch "$W/.github/workflows/ko-image.yml"
  printf 'primary: go\ngate: make check\n' > "$W/.maintenance.yml"
  run protect_in_fixture --static-analysis sonarcloud --vulnerabilities trivy --has-dockerfile false \
    --has-ko true --has-codeql false --sole-go true --default-branch main
  [ "$status" -eq 0 ]
  contains "$output" '`.pre-commit-config.yaml` carries no semgrep hook — NOT narrowing to the sole-Go'
  [ "$(put_contexts)" = "$(full_go_set)" ]
}

@test "#2616: --sole-go true with a go-ci.yml whose gate job fails the probes refuses and writes no rule" {
  protection_stubs
  stage_go_gate
  # a gate job carrying name: — GitHub would report it under that name
  printf 'on:\n  pull_request:\njobs:\n  gate:\n    name: Gate\n    runs-on: ubuntu-latest\n' > "$W/.github/workflows/go-ci.yml"
  run --separate-stderr protect_in_fixture --static-analysis sonarcloud --vulnerabilities trivy \
    --has-dockerfile false --has-codeql false --sole-go true --default-branch main
  [ "$status" -eq 1 ]
  contains "$stderr" 'NOT applying branch protection'
  [ ! -s "$CURL_DATA" ]
  # a workflow with no gate job at all refuses the same way
  printf 'on:\n  pull_request:\njobs:\n  test:\n    runs-on: ubuntu-latest\n' > "$W/.github/workflows/go-ci.yml"
  run --separate-stderr protect_in_fixture --static-analysis sonarcloud --vulnerabilities trivy \
    --has-dockerfile false --has-codeql false --sole-go true --default-branch main
  [ "$status" -eq 1 ]
  contains "$stderr" 'NOT applying branch protection'
  [ ! -s "$CURL_DATA" ]
  # a well-formed gate job behind a trigger that never reports on a pull request
  printf 'on:\n  push:\njobs:\n  gate:\n    runs-on: ubuntu-latest\n' > "$W/.github/workflows/go-ci.yml"
  run --separate-stderr protect_in_fixture --static-analysis sonarcloud --vulnerabilities trivy \
    --has-dockerfile false --has-codeql false --sole-go true --default-branch main
  [ "$status" -eq 1 ]
  contains "$stderr" 'NOT applying branch protection'
  [ ! -s "$CURL_DATA" ]
}

@test "#2616: a missing or out-of-set --sole-go is refused off the IaC path, and ignored under --iac-only" {
  protection_stubs
  local v
  run --separate-stderr protect_in_fixture --static-analysis sonarcloud --vulnerabilities snyk \
    --has-dockerfile false --has-codeql false --default-branch main
  [ "$status" -eq 1 ]
  contains "$stderr" '--sole-go must be true or false'
  for v in yes True 1 ""; do
    run --separate-stderr protect_in_fixture --static-analysis sonarcloud --vulnerabilities snyk \
      --has-dockerfile false --has-codeql false --sole-go "$v" --default-branch main
    [ "$status" -eq 1 ] || { echo "--sole-go '$v' exited $status"; return 1; }
    contains "$stderr" '--sole-go must be true or false'
  done
  # a flag with no value is named, never `$2: unbound variable`
  run --separate-stderr protect_in_fixture --static-analysis sonarcloud --vulnerabilities snyk --sole-go
  [ "$status" -eq 1 ]
  contains "$stderr" '--sole-go must be true or false'
  lacks "$stderr" 'unbound variable'
  [ ! -s "$CURL_DATA" ]
  # the IaC path neither validates nor reads it
  stage_iac_workflow
  run --separate-stderr protect_in_fixture --has-dockerfile false --has-codeql false \
    --sole-go bogus --iac-only kubernetes --default-branch main
  [ "$status" -eq 0 ] || { echo "$stderr"; return 1; }
  [ "$(put_contexts)" = gate ]
}

@test "#2616: SKILL.md Step 4b passes --sole-go from is-sole-go.zsh and states the sole-Go set" {
  local block joined
  block="$(awk -v s="scripts/branch-protection.sh\" \\\\" 'index($0, s) { on = 1 } on { print } on && !/\\$/ { exit }' "$SKILL")"
  contains "$block" "--sole-go \"<is-sole-go.zsh --primary <primary> --languages '<languages>': exit 0 → true, exit 1 → false, exit 2 → stop and relay its usage error — OMIT on the §3l IaC path>\""
  joined="$(tr -s '[:space:]' ' ' < "$SKILL")"
  contains "$joined" 'A **sole-Go** repo (`--sole-go true`, #2616) with `go-ci.yml` on disk, a `scripts/go-gate.zsh` that carries #2614'"'"'s secrets stage (its `gitleaks git` line), a recorded `gate:` in `.maintenance.yml` that is absent or the default `make check` (read as `{{GATE_COMMAND}}`'"'"'s row reads it) and a `.pre-commit-config.yaml` on disk carrying the semgrep hook (`id: semgrep`) requires exactly `gate`, the `static_analysis` job unless it is `none`, `image` as above, the `analyze (<lang>)` legs as above and `acceptance-seal` as above'
  contains "$joined" 'existing rule the same way. Otherwise the script keeps the full set.'
  contains "$joined" 'else the required `semgrep` check — on a **sole-Go** render (#2616) the semgrep stage of the required `gate` check instead |'
  contains "$joined" 'With `go-ci.yml` on disk but `scripts/go-gate.zsh` absent or predating #2614 (no `gitleaks git` secrets stage), the gate does not yet run the folded checks: the script exits 0 after `WARN`ing so, having applied the **full** language-app set — re-run `/development:bootstrap` to refresh `scripts/go-gate.zsh`, or list it as an outstanding Step 5 item quoting the warning.'
  contains "$joined" 'With a recorded `gate:` other than `make check`, or no `.pre-commit-config.yaml` on disk, or one without the semgrep hook (the gate runs semgrep only as that hook), the script likewise exits 0 after `WARN`ing which condition held, having applied the **full** language-app set: list it as an outstanding Step 5 item quoting the warning.'
  contains "$joined" 'With `--sole-go true` and no `go-ci.yml` on disk the script exits 0 after `WARN`ing that it is absent, having applied the **full** language-app set: list the missing `go-ci.yml` as an outstanding Step 5 item quoting the warning.'
  contains "$joined" 'refuses** — exit 1, `NOT applying branch protection`, no rule written — as the IaC path does: list the unapplied rule and merge settings as an outstanding Step 5 item quoting the message.'
  contains "$joined" '`--sole-go` (off the §3l path), `--default-branch` and'
  contains "$joined" 'For a sole-Go repo that `branch-protection.sh` narrows the comparison set is the **sole-Go set** (Step 4b states when, #2616)'
  contains "$joined" 'For a **sole-Go** render (render.zsh'"'"'s own sole-Go derivation, #2615) the list is the sole-Go set instead (#2616): `gate`, the analyser'"'"'s job, the `analyze (<lang>)` legs and `image` on the same conditions, plus `test-and-coverage` when `--languages` includes `swift` (its Swift job reports under that name and the gate runs no Swift). Either list adds `acceptance-seal` when `--acceptance-seal true` is passed, by §3g step 4'"'"'s rule (#3851) |'
  contains "$joined" 'A narrowed Go+Swift repo still requires `test-and-coverage` when a `quality-*.yml` on disk carries the `test-and-coverage-swift` job: that job runs the Swift tests and coverage floor, reports as `test-and-coverage`, and the gate runs no Swift.'
  contains "$(tr -s '[:space:]' ' ' < "$REPO_ROOT/development/skills/bootstrap/templates/common/SETUP.md.tmpl")" \
    'A Go repository with Swift keeps `test-and-coverage`: its Swift job reports under that name, and the gate runs no Swift.'
}

@test "#2616: the consistency agent's §2 and the no-cluster-deploy how-to state the sole-Go exception" {
  local agent howto
  agent="$(tr -s '[:space:]' ' ' < "$REPO_ROOT/development/agents/bootstrap-config-consistency.md")"
  contains "$agent" 'Sole-Go exception (#2616): for a Go repo with no JavaScript, Python or Java (`is-sole-go.zsh` exits 0), `branch-protection.sh` decides at apply time (bootstrap Step 4b) whether to require `gate` instead of the folded contexts — `test-and-coverage`, `semgrep`, `pre-commit`, `license-fs`, `trivy-fs` and `no-cluster-deploy` included.'
  contains "$agent" 'You need no verdict on that decision: a folded job present in such a repo'"'"'s workflows but absent from `checks` is not a finding when `checks` holds the narrowed set — `gate`, the analyser'"'"'s job, `image` and the `analyze (<lang>)` legs.'
  contains "$agent" 'On a Go+Swift repo that set also holds `test-and-coverage`, which the `test-and-coverage-swift` job reports: the gate runs no Swift.'
  howto="$(tr -s '[:space:]' ' ' < "$REPO_ROOT/docs/how-to/keep-app-repos-out-of-the-cluster.md")"
  contains "$howto" 'so once `branch-protection.sh` narrows its rule it requires `gate` instead of the folded contexts, `no-cluster-deploy` included — even with both halves on disk.'
  contains "$howto" 'The narrowing applies only when the script can tell the gate runs those stages (bootstrap'"'"'s Step 4b lists the conditions); otherwise the full set, with `no-cluster-deploy`, stays required.'
}

# --- AC4: rows 1 and 5 are today's defaults, byte for byte as sets ------------------

@test "#1671 AC4: rows 1 and 5 produce exactly the pre-change golden context lists" {
  protection_stubs
  touch "$W/.github/workflows/codeql.yml"
  run protect_row sonarcloud snyk codeql
  [ "$status" -eq 0 ]
  [ "$(put_contexts)" = "$(LC_ALL=C sort "$GOLDEN/row1-public-contexts.txt")" ]
  : > "$CURL_DATA"
  run protect_row sonarqube trivy none
  [ "$status" -eq 0 ]
  [ "$(put_contexts)" = "$(LC_ALL=C sort "$GOLDEN/row5-private-contexts.txt")" ]
}

# --- AC6 / AC7: preflight follows the tools ------------------------------------------

# uname answers Darwin, brew reports every formula present (so nothing is
# installed and the run is non-interactive), gh is authenticated, and docker
# answers every probe — logging each call, so a Docker check is observable.
preflight_stubs() {
  printf '#!/bin/sh\necho Darwin\n' > "$STUB_BIN/uname"
  printf '#!/bin/sh\nexit 0\n' > "$STUB_BIN/brew"
  printf '#!/bin/sh\nexit 0\n' > "$STUB_BIN/gh"
  printf '#!/bin/sh\necho "docker $*" >> "$CALLS"\nexit 0\n' > "$STUB_BIN/docker"
  # the IaC list's yq must be mikefarah's v4, and a host yq must not answer for it
  printf '#!/bin/sh\necho "yq (https://github.com/mikefarah/yq/) version v4.44.3"\n' > "$STUB_BIN/yq"
  chmod +x "$STUB_BIN/uname" "$STUB_BIN/brew" "$STUB_BIN/gh" "$STUB_BIN/docker" "$STUB_BIN/yq"
}

# The tools a preflight run CHECKED, one per line, sorted: the name on each
# `✓ <tool>` / `✓ <tool> (<variant>)` / `! <tool> — missing` line of the tool
# loop, colour codes removed. A line with any other shape — `✓ gh is
# authenticated`, which follows directly when nothing is installed — ends it.
# A `done` flag rather than `exit`: awk keeps draining its input, so sed never
# writes into a closed pipe (#1797).
checked_tools() {
  printf '%s\n' "$1" | sed $'s/\e\\[[0-9;]*m//g' | awk '
    done { next }
    /Checking required tools/ { on = 1; next }
    on && !(($1 == "✓" || $1 == "!") && (NF == 2 || $3 ~ /^(—|\()/)) { on = 0; done = 1; next }
    on { print $2 }
  ' | LC_ALL=C sort
}

run_preflight() {
  (cd "$W" && env PATH="$STUB_BIN:/usr/bin:/bin" bash "$PREFLIGHT" --languages "" "$@" </dev/null)
}

@test "#1671 AC6: --vulnerabilities snyk requires snyk-cli and not trivy, whatever the Dockerfile or analyser" {
  preflight_stubs
  local sa df checked
  for sa in sonarcloud sonarqube; do
    for df in true false; do
      run --separate-stderr run_preflight --static-analysis "$sa" --vulnerabilities snyk --has-dockerfile "$df"
      [ "$status" -eq 0 ]
      checked="$(checked_tools "$output")"
      grep -qx snyk-cli <<< "$checked"
      run ! grep -qx trivy <<< "$checked"
    done
  done
}

@test "#1671 AC6: --vulnerabilities trivy requires trivy and not snyk-cli, whatever the Dockerfile or analyser" {
  preflight_stubs
  local sa df checked
  for sa in sonarcloud sonarqube; do
    for df in true false; do
      run --separate-stderr run_preflight --static-analysis "$sa" --vulnerabilities trivy --has-dockerfile "$df"
      [ "$status" -eq 0 ]
      checked="$(checked_tools "$output")"
      grep -qx trivy <<< "$checked"
      run ! grep -qx snyk-cli <<< "$checked"
    done
  done
}

@test "#1671 AC7: row 8 (sonarcloud + snyk) without a Dockerfile runs no Docker-daemon check" {
  preflight_stubs
  run --separate-stderr run_preflight --static-analysis sonarcloud --vulnerabilities snyk --has-dockerfile false
  [ "$status" -eq 0 ]
  lacks "$output" 'Checking Docker'
  [ ! -s "$CALLS" ]
}

@test "#1671: the Docker check runs exactly when sonarqube, trivy or a Dockerfile asks for it" {
  preflight_stubs
  local sa v df want
  for sa in sonarcloud sonarqube; do
    for v in snyk trivy; do
      for df in true false; do
        : > "$CALLS"
        run --separate-stderr run_preflight --static-analysis "$sa" --vulnerabilities "$v" --has-dockerfile "$df"
        [ "$status" -eq 0 ]
        want=no
        [ "$sa" = sonarqube ] || [ "$v" = trivy ] || [ "$df" = true ] && want=yes
        if [ "$want" = yes ]; then
          contains "$output" 'Checking Docker'
          # sonarqube reaches exactly today's needs_docker block: daemon + compose
          grep -qx 'docker info' "$CALLS"
          grep -qx 'docker compose version' "$CALLS"
        else
          lacks "$output" 'Checking Docker'
          [ ! -s "$CALLS" ]
        fi
      done
    done
  done
}


@test "#1671: every --require-signed-commits in SKILL.md takes Step 4b's one signing value, which never defaults an unreadable setting to false" {
  # the script clears the requirement on anything but `true`, so every site —
  # Step 4b and State D's gap-fill (Step 4.5 re-applies nothing since #1769) —
  # derives the value once
  local joined
  joined="$(tr -s '[:space:]' ' ' < "$SKILL")"
  # the one normative statement: the live setting counts, only a known "no rule"
  # is false, and every unreadable state asks
  contains "$joined" "\`true\` when \`--signed-commits\` was passed at invocation or \`github_state.branch_protection.required_signatures\` is \`true\`;"
  # #1772: "no rule" must be KNOWN — an empty github_state with a GitHub remote
  # is detection's probe not running (gh auth status non-zero, curl/jq missing),
  # so it asks rather than passing false and deleting a live requirement
  contains "$joined" "either that field is \`false\` or no rule is known to exist (\`branch_protection.state\` is \`missing\`, or \`has_github_remote\` is \`false\`)."
  contains "$joined" "the field is \`null\`, \`state\` is \`forbidden\` or \`unknown\`, or \`github_state\` is \`{}\` while \`has_github_remote\` is \`true\` (detection's GitHub probe could not run) — and the flag was not passed, **ask the user**"
  lacks "$joined" "or there is no \`github_state\`"
  contains "$joined" 'passed, **ask the user** whether signed commits are required, once per run — never default to `false`, because the script clears the requirement on anything but `true`.'
  # the github_state contract it reads: {} with a remote is "could not probe"
  contains "$joined" "with a GitHub remote, \`{}\` means the probe could not run, never \"nothing configured\"."
  contains "$joined" '"files present + Step 4 done" from "files present + Step 4 never ran"'
  # Step 4b's own block takes it too
  local block
  block="$(awk -v s="scripts/branch-protection.sh\" \\\\" 'index($0, s) { on = 1 } on { print } on && !/\\$/ { exit }' "$SKILL")"
  contains "$block" "--require-signed-commits \"<Step 4b's signing value — below>\""
  # State D's gap-fill points at it rather than restating it
  contains "$joined" "\`--require-signed-commits\` with *Step 4b's signing value*"
  # and no site still derives it from the invocation flag alone
  lacks "$joined" 'true if --signed-commits was passed at invocation, else false'
}

# --- AC10: the IaC path neither requires nor reads the toolchain --------------------------

stage_iac_workflow() {
  cp "$REPO_ROOT/development/skills/bootstrap/templates/iac/.github/workflows/kubernetes-ci.yml.tmpl" \
    "$W/.github/workflows/kubernetes-ci.yml"
}

# The IaC preflight set: gh, jq, git and the script's own iac_brews, sorted.
iac_expected() {
  { printf '%s\n' gh jq git; sed -n 's/^iac_brews=(\(.*\))$/\1/p' "$PREFLIGHT" | tr ' ' '\n'; } |
    awk 'NF' | LC_ALL=C sort
}

@test "#1671 AC10: --iac-only kubernetes with neither toolchain flag behaves as today on both scripts" {
  protection_stubs
  stage_iac_workflow
  cd "$W"
  run --separate-stderr env PATH="$STUB_BIN:$PATH" bash "$PROTECT" \
    --has-dockerfile false --has-codeql false --iac-only kubernetes --default-branch main
  [ "$status" -eq 0 ]
  [ "$(put_contexts)" = "gate" ]
  preflight_stubs
  run --separate-stderr run_preflight --has-dockerfile true --iac-only kubernetes --assume-yes
  [ "$status" -eq 0 ]
  [ "$(checked_tools "$output")" = "$(iac_expected)" ]
  lacks "$output" 'Checking Docker'
}

@test "#1671 AC10: under --iac-only kubernetes a passed toolchain — even an out-of-set one — is neither validated nor read" {
  protection_stubs
  stage_iac_workflow
  local sa v
  for sa in sonarqube bogus; do
    for v in snyk grype; do
      : > "$CURL_DATA"
      run --separate-stderr protect_in_fixture --static-analysis "$sa" --vulnerabilities "$v" \
        --has-dockerfile false --has-codeql false --iac-only kubernetes --default-branch main
      [ "$status" -eq 0 ] || { echo "branch-protection $sa/$v: $stderr"; return 1; }
      lacks "$stderr" 'must be'
      [ "$(put_contexts)" = "gate" ]
    done
  done
  preflight_stubs
  for sa in sonarqube bogus; do
    for v in snyk grype; do
      run --separate-stderr run_preflight --static-analysis "$sa" --vulnerabilities "$v" \
        --has-dockerfile false --iac-only kubernetes --assume-yes
      [ "$status" -eq 0 ] || { echo "preflight $sa/$v: $stderr"; return 1; }
      lacks "$stderr" 'must be'
      # the IaC set exactly: snyk-cli is never added, and no Docker check runs
      [ "$(checked_tools "$output")" = "$(iac_expected)" ]
      lacks "$output" 'Checking Docker'
    done
  done
}

@test "#1671 AC10: the §3l IaC-path invocations in SKILL.md pass neither toolchain flag" {
  # Step 4b's and Step 4.5's shared blocks mark both flags as omitted there …
  local s block
  for s in branch-protection.sh preflight.sh; do
    block="$(awk -v s="scripts/$s\" \\\\" 'index($0, s) { on = 1 } on { print } on && !/\\$/ { exit }' "$SKILL")"
    [ -n "$block" ]
    contains "$block" '--static-analysis "<static_analysis from resolve-tools.zsh — OMIT on the §3l IaC path>"'
    contains "$block" '--vulnerabilities "<vulnerabilities from resolve-tools.zsh — OMIT on the §3l IaC path>"'
  done
  # … and the three IaC-path sites say so: §3l's Step 4b call, State D's gap-fill
  # and the Step 4.5 preflight note
  grep -qF '`branch-protection.sh` with `--iac-only kubernetes` and neither toolchain flag' "$SKILL"
  # joined, since the prose wraps wherever its paragraph does
  local joined
  joined="$(tr -s '[:space:]' ' ' < "$SKILL" | sed 's/ > / /g')"
  contains "$joined" '**On the §3l path pass neither toolchain flag**'
  contains "$joined" '**with `--iac-only kubernetes` and neither toolchain flag**'
}

# --- AC8: no --visibility invocation anywhere -------------------------------------------

# The sweep, shared by the AC8 test and its MUTATION check so the two cannot
# drift: a command is joined across `\` continuations, so a flag on a later line
# of a multi-line invocation is attributed to it; each hit prints FILE:LINE.
SWEEP_AWK='
  FNR == 1 { cmd = ""; start = 0 }
  {
    if (cmd == "") start = FNR
    cmd = cmd " " $0
    if ($0 ~ /\\$/) next
    if (cmd ~ /(branch-protection|preflight)\.sh|\$PROTECT|\$PREFLIGHT/ && cmd ~ /--visibility/) print FILENAME ":" start
    cmd = ""
  }'

@test "#1671 AC8: no tracked invocation of branch-protection.sh or preflight.sh passes --visibility" {
  # This file is the one exclusion: its AC1 test must pass the refused flag to
  # prove the refusal. The two scripts' own refusal arms name the flag they refuse.
  local files hits
  files="$(cd "$REPO_ROOT" && git ls-files -- . ':!docs/superpowers' ':!tests/fixtures' \
    ':!tests/bootstrap-toolchain-protection.bats')"
  # the sweep must actually have something to sweep — an empty listing (no .git,
  # a pathspec typo) would otherwise pass vacuously
  [ "$(printf '%s\n' "$files" | grep -c .)" -gt 100 ]
  grep -qx 'development/skills/bootstrap/SKILL.md' <<< "$files"
  hits="$(cd "$REPO_ROOT" && printf '%s\n' "$files" | tr '\n' '\0' | xargs -0 awk "$SWEEP_AWK" |
    grep -vE '^development/skills/bootstrap/scripts/(branch-protection|preflight)\.sh:' || true)"
  [ -z "$hits" ] || { echo "$hits"; return 1; }
}

@test "#1671 AC8: SETUP.md.tmpl 3g's re-run command passes the toolchain and the CodeQL languages" {
  local block
  # from the heading through its fenced block's closing fence
  block="$(awk '/^### What if the rule is too strict\?/ { on = 1 } on { print } on && /^```/ { if (++n == 2) exit }' \
    "$REPO_ROOT/development/skills/bootstrap/templates/common/SETUP.md.tmpl")"
  contains "$block" 'branch-protection.sh'
  contains "$block" '--static-analysis <sonarcloud|sonarqube|none>'
  contains "$block" '--vulnerabilities <snyk|trivy|none>'
  contains "$block" '--codeql-languages'
  contains "$block" '--has-ko'
  contains "$block" '--sole-go <true|false>'
  contains "$block" '--iac-only false'
  # the IaC caller comment names the topic generically (#2425)
  contains "$block" 'pass --iac-only <topic>'
  contains "$block" '`kubernetes` or `opentofu`:'
  lacks "$block" '--visibility'
}

@test "MUTATION: the AC8 sweep catches a --visibility on a continuation line of a branch-protection.sh call" {
  # the sweep's reason to join continuations: prove the SHARED program bites on
  # the multi-line shape, and stays quiet on the same call without the flag
  local f="$BATS_TEST_TMPDIR/sample.md"
  printf '%s\n' '"<dir>/scripts/branch-protection.sh" \' '  --visibility public \' '  --default-branch main' > "$f"
  run awk "$SWEEP_AWK" "$f"
  [ "$output" = "$f:1" ]
  printf '%s\n' '"<dir>/scripts/branch-protection.sh" \' '  --static-analysis sonarcloud \' '  --default-branch main' > "$f"
  run awk "$SWEEP_AWK" "$f"
  [ -z "$output" ]
}

# --- #2121: a `none` category contributes no context, secret or preflight tool ------------

@test "#2121: static_analysis none requires no analyser context; vulnerabilities none requires no trivy-fs" {
  protection_stubs
  local b="test-and-coverage semgrep pre-commit license-fs image" sa v want
  for sa in sonarcloud sonarqube none; do
    for v in snyk trivy none; do
      : > "$CURL_DATA"
      run protect_row "$sa" "$v" none
      [ "$status" -eq 0 ] || { echo "$sa/$v exited $status: $output"; return 1; }
      want="$({
        printf '%s\n' $b
        [ "$sa" = none ] || echo "$sa"
        [ "$v" != trivy ] || echo trivy-fs
      } | LC_ALL=C sort)"
      [ "$(put_contexts)" = "$want" ] ||
        { echo "$sa/$v: got [$(put_contexts | paste -sd, -)] want [$(printf '%s\n' "$want" | paste -sd, -)]"; return 1; }
    done
  done
  # the story's own case: private Go, static_analysis none, vulnerabilities trivy — no Sonar context
  : > "$CURL_DATA"
  run protect_row none trivy none
  [ "$status" -eq 0 ]
  run ! grep -qE '^sonar' <<< "$(put_contexts)"
  grep -qx trivy-fs <<< "$(put_contexts)"
  # all three none: only the stack's and the always-contexts
  : > "$CURL_DATA"
  run protect_row none none none
  [ "$status" -eq 0 ]
  [ "$(put_contexts)" = "$(printf '%s\n' $b | LC_ALL=C sort)" ]
}

@test "#2121: preflight asks sonar-scanner only for an analyser, and nothing for vulnerabilities none" {
  preflight_stubs
  local sa v checked
  for sa in sonarcloud sonarqube none; do
    for v in snyk trivy none; do
      run --separate-stderr run_preflight --static-analysis "$sa" --vulnerabilities "$v" --has-dockerfile false
      [ "$status" -eq 0 ] || { echo "$sa/$v: $stderr"; return 1; }
      checked="$(checked_tools "$output")"
      if [ "$sa" = none ]; then run ! grep -qx sonar-scanner <<< "$checked"; else grep -qx sonar-scanner <<< "$checked"; fi
      if [ "$v" = snyk ]; then grep -qx snyk-cli <<< "$checked"; else run ! grep -qx snyk-cli <<< "$checked"; fi
      if [ "$v" = trivy ]; then grep -qx trivy <<< "$checked"; else run ! grep -qx trivy <<< "$checked"; fi
      # the always-set is still checked
      grep -qx semgrep <<< "$checked"
    done
  done
  # all three none and no Dockerfile: no Docker-daemon check either
  : > "$CALLS"
  run --separate-stderr run_preflight --static-analysis none --vulnerabilities none --has-dockerfile false
  [ "$status" -eq 0 ]
  lacks "$output" 'Checking Docker'
  [ ! -s "$CALLS" ]
}

@test "#2121: SKILL.md expects SONAR_TOKEN only for an analyser, and no secret for a none category" {
  local joined
  joined="$(tr -s '[:space:]' ' ' < "$SKILL")"
  contains "$joined" '`SONAR_TOKEN` iff `static_analysis` is not `none`'
  lacks "$joined" '`SONAR_TOKEN` always'
}
