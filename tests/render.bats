#!/usr/bin/env bats
#
# Tests for render.zsh — the deterministic bootstrap template renderer (#546).
# Before it, every bootstrap session hand-wrote its own renderer from the
# SKILL.md prose, each with fresh bugs (the tick-server-simulator session's
# flagged the intentional {{PYTHON_VERSION}} default in the unconditional
# pre-commit CI job as an error). These tests pin the spec in one place:
# the placeholder table, the conditional-block stripping rules, the loud
# leftover-placeholder failure, and byte-identical reruns.
#
# `run !` (negated assertions that must fail the test regardless of position)
# needs bats >= 1.5.0; declare it so BW02 doesn't warn on every use.
bats_require_minimum_version 1.5.0
load assertions

setup() {
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  SCRIPT="$REPO_ROOT/development/skills/bootstrap/scripts/render.zsh"
  REAL_TEMPLATES="$REPO_ROOT/development/skills/bootstrap/templates"
  T="$BATS_TEST_TMPDIR/templates"
  OUT="$BATS_TEST_TMPDIR/out"
  mkdir -p "$T" "$OUT"
}

# --- argument handling --------------------------------------------------------

@test "render: no args -> usage (exit 2)" {
  run zsh "$SCRIPT"
  [ "$status" -eq 2 ]
  contains "$output" "usage:"
}

@test "render: missing file list -> usage (exit 2)" {
  run zsh "$SCRIPT" --templates "$T" --out "$OUT"
  [ "$status" -eq 2 ]
}

@test "render: unknown flag -> usage (exit 2)" {
  echo "x" > "$T/a.tmpl"
  run zsh "$SCRIPT" --templates "$T" --out "$OUT" --frobnicate yes a.tmpl
  [ "$status" -eq 2 ]
  contains "$output" "unknown flag"
}

@test "render: nonexistent template -> error naming it (exit 1)" {
  run zsh "$SCRIPT" --templates "$T" --out "$OUT" missing.tmpl
  [ "$status" -eq 1 ]
  contains "$output" "template not found"
}

# --- substitution + output mapping ---------------------------------------------

@test "render: substitutes placeholders and strips the .tmpl suffix" {
  printf 'name: {{PROJECT_NAME}} on {{DEFAULT_BRANCH}}\nslug: {{PROJECT_SLUG}}\n' > "$T/f.yml.tmpl"
  run zsh "$SCRIPT" --templates "$T" --out "$OUT" --project-name demo --project-slug o/r f.yml.tmpl
  [ "$status" -eq 0 ]
  [ -f "$OUT/f.yml" ]
  [ "$(sed -n 1p "$OUT/f.yml")" = "name: demo on main" ]
  [ "$(sed -n 2p "$OUT/f.yml")" = "slug: o/r" ]
}

@test "render: creates nested output directories mirroring the relpath" {
  mkdir -p "$T/public/.github/workflows"
  echo "branch: {{DEFAULT_BRANCH}}" > "$T/public/.github/workflows/q.yml.tmpl"
  run zsh "$SCRIPT" --templates "$T" --out "$OUT" public/.github/workflows/q.yml.tmpl
  [ "$status" -eq 0 ]
  [ -f "$OUT/public/.github/workflows/q.yml" ]
}

@test "render: PYTHON_VERSION defaults to 3.12 even when python is not detected (#546 regression)" {
  # The unconditional pre-commit CI job uses {{PYTHON_VERSION}} outside any
  # PYTHON block — the ad-hoc renderer this script replaces flagged that as
  # a leftover instead of applying the SKILL.md table's default.
  printf 'python-version: "{{PYTHON_VERSION}}"\ncompact: py{{PYTHON_VERSION_COMPACT}}\n' > "$T/f.tmpl"
  run zsh "$SCRIPT" --templates "$T" --out "$OUT" --languages "java" f.tmpl
  [ "$status" -eq 0 ]
  [ "$(sed -n 1p "$OUT/f")" = 'python-version: "3.12"' ]
  [ "$(sed -n 2p "$OUT/f")" = "compact: py312" ]
}

@test "render: explicit --python-version drives the compact form too" {
  echo 'v={{PYTHON_VERSION}} c={{PYTHON_VERSION_COMPACT}}' > "$T/f.tmpl"
  run zsh "$SCRIPT" --templates "$T" --out "$OUT" --python-version 3.13 f.tmpl
  [ "$status" -eq 0 ]
  [ "$(cat "$OUT/f")" = "v=3.13 c=313" ]
}

@test "render: JAVA_VERSION and COVERAGE_THRESHOLD defaults apply" {
  echo 'j={{JAVA_VERSION}} t={{COVERAGE_THRESHOLD}}' > "$T/f.tmpl"
  run zsh "$SCRIPT" --templates "$T" --out "$OUT" f.tmpl
  [ "$status" -eq 0 ]
  [ "$(cat "$OUT/f")" = "j=21 t=90" ]
}

@test "render: CODEQL_LANGUAGES is mapped from --languages (javascript -> javascript-typescript)" {
  # Comma+space join (#781): the value sits in a YAML flow sequence, where a
  # bare comma is a yamllint `commas` error on the rendered workflow.
  echo 'langs: [{{CODEQL_LANGUAGES}}]' > "$T/f.tmpl"
  run zsh "$SCRIPT" --templates "$T" --out "$OUT" --languages "javascript python" f.tmpl
  [ "$status" -eq 0 ]
  [ "$(cat "$OUT/f")" = "langs: [javascript-typescript, python]" ]
}

@test "render: #781 a stripped end-of-file block leaves no trailing blank line" {
  # yamllint's empty-lines rule rejects a blank final line at ERROR level, so
  # trailing blanks are dropped entirely, not collapsed to one.
  printf 'key: value\n\n# --- DOCKER-START ---\ndocker: bits\n# --- DOCKER-END ---\n' > "$T/f.yml.tmpl"
  run zsh "$SCRIPT" --templates "$T" --out "$OUT" f.yml.tmpl
  [ "$status" -eq 0 ]
  [ "$(tail -1 "$OUT/f.yml")" = "key: value" ]
}

@test "render: explicit --codeql-languages overrides the mapping" {
  echo '{{CODEQL_LANGUAGES}}' > "$T/f.tmpl"
  run zsh "$SCRIPT" --templates "$T" --out "$OUT" --languages "python" --codeql-languages "go,swift" f.tmpl
  [ "$status" -eq 0 ]
  [ "$(cat "$OUT/f")" = "go,swift" ]
}

@test "render: SECURITY_CONTACT_BLOCK with an email renders the email block" {
  printf 'head\n{{SECURITY_CONTACT_BLOCK}}\ntail\n' > "$T/s.md.tmpl"
  run zsh "$SCRIPT" --templates "$T" --out "$OUT" --security-contact-email sec@example.org s.md.tmpl
  [ "$status" -eq 0 ]
  grep -q 'Email \*\*sec@example.org\*\*' "$OUT/s.md"
  run ! grep -q 'SECURITY_CONTACT_BLOCK' "$OUT/s.md"
}

@test "render: SECURITY_CONTACT_BLOCK with empty email renders the no-email fallback" {
  printf '{{SECURITY_CONTACT_BLOCK}}\n' > "$T/s.md.tmpl"
  run zsh "$SCRIPT" --templates "$T" --out "$OUT" --security-contact-email "" s.md.tmpl
  [ "$status" -eq 0 ]
  grep -q 'No email channel is configured' "$OUT/s.md"
}

# The Go coverage step checks gocover-cobertura resolves, and names the fix,
# before it converts (#2864): check, ::error::, hint, then the conversion.
assert_go_tool_check() {
  local q="$1" check err hint conv
  check="$(grep -n 'go tool -n gocover-cobertura >/dev/null || {' "$q" | cut -d: -f1)"
  err="$(grep -n 'echo "::error::go tool gocover-cobertura failed (go'"'"'s error above) — if go.mod has no tool directive,' "$q" | cut -d: -f1)"
  hint="$(grep -n '"run: go get -tool github.com/boumenot/gocover-cobertura@latest"$' "$q" | cut -d: -f1)"
  conv="$(grep -n 'go tool gocover-cobertura -ignore-gen-files < coverage.out' "$q" | cut -d: -f1)"
  [ -n "$check" ] && [ -n "$err" ] && [ -n "$hint" ] && [ -n "$conv" ] || { echo "missing: $check/$err/$hint/$conv"; false; }
  [ "$check" -lt "$err" ] && [ "$hint" -eq $((err + 1)) ] && [ "$hint" -lt "$conv" ] \
    || { echo "order: $check/$err/$hint/$conv"; false; }
  grep -qx ' *exit 1' <<< "$(sed -n "$((hint + 1))p" "$q")"
  grep -qx ' *}' <<< "$(sed -n "$((hint + 2))p" "$q")" && [ "$conv" -eq $((hint + 3)) ]
}

# --- conditional blocks ---------------------------------------------------------

make_blocky() {
  cat > "$T/b.yml.tmpl" <<'EOF'
top: 1
# --- PYTHON-START ----------------------------------------------------------
python: yes
# --- PYTHON-END ------------------------------------------------------------
# --- JAVA-START --------------------------------------------------------------
java: yes
# --- JAVA-END ----------------------------------------------------------------
bottom: 1
EOF
}

@test "render: strips a block whose language is not detected, keeps the detected one WITH markers" {
  make_blocky
  run zsh "$SCRIPT" --templates "$T" --out "$OUT" --languages "java" b.yml.tmpl
  [ "$status" -eq 0 ]
  run ! grep -q 'python: yes' "$OUT/b.yml"
  run ! grep -q 'PYTHON-START' "$OUT/b.yml"
  grep -q 'java: yes' "$OUT/b.yml"
  grep -q 'JAVA-START' "$OUT/b.yml"
  grep -q 'JAVA-END' "$OUT/b.yml"
}

@test "render: LINUX_TESTS kept for java, stripped for swift-only" {
  printf '# --- LINUX_TESTS-START ---\nlinux: yes\n# --- LINUX_TESTS-END ---\n' > "$T/l.tmpl"
  run zsh "$SCRIPT" --templates "$T" --out "$OUT" --languages "java" l.tmpl
  [ "$status" -eq 0 ]
  grep -q 'linux: yes' "$OUT/l"
  rm -rf "$OUT"; mkdir -p "$OUT"
  run zsh "$SCRIPT" --templates "$T" --out "$OUT" --languages "swift" l.tmpl
  [ "$status" -eq 0 ]
  run ! grep -q 'linux: yes' "$OUT/l"
}

@test "render: nested SWIFT_SWIFTPM/SWIFT_XCODE resolve inside a kept SWIFT block" {
  cat > "$T/n.tmpl" <<'EOF'
# --- SWIFT-START ---
swift: yes
# --- SWIFT_SWIFTPM-START ---
spm: yes
# --- SWIFT_SWIFTPM-END ---
# --- SWIFT_XCODE-START ---
xcode: yes
# --- SWIFT_XCODE-END ---
# --- SWIFT-END ---
EOF
  run zsh "$SCRIPT" --templates "$T" --out "$OUT" --languages "swift" --swift-build-system xcode n.tmpl
  [ "$status" -eq 0 ]
  grep -q 'swift: yes' "$OUT/n"
  grep -q 'xcode: yes' "$OUT/n"
  run ! grep -q 'spm: yes' "$OUT/n"
}

@test "render: a stripped outer block swallows its inner markers entirely" {
  cat > "$T/n.tmpl" <<'EOF'
# --- SWIFT-START ---
# --- SWIFT_SWIFTPM-START ---
spm: yes
# --- SWIFT_SWIFTPM-END ---
# --- SWIFT-END ---
after: yes
EOF
  run zsh "$SCRIPT" --templates "$T" --out "$OUT" --languages "java" n.tmpl
  [ "$status" -eq 0 ]
  run ! grep -q 'spm' "$OUT/n"
  run ! grep -q 'SWIFT' "$OUT/n"
  grep -q 'after: yes' "$OUT/n"
}

@test "render: CLAUDE-PLUGIN (hyphen) marker matches the CLAUDE_PLUGIN table entry" {
  printf '# --- CLAUDE-PLUGIN-START ---\nplugin: yes\n# --- CLAUDE-PLUGIN-END ---\n' > "$T/c.tmpl"
  run zsh "$SCRIPT" --templates "$T" --out "$OUT" --claude-plugin true c.tmpl
  [ "$status" -eq 0 ]
  grep -q 'plugin: yes' "$OUT/c"
  rm -rf "$OUT"; mkdir -p "$OUT"
  run zsh "$SCRIPT" --templates "$T" --out "$OUT" --claude-plugin false c.tmpl
  [ "$status" -eq 0 ]
  run ! grep -q 'plugin: yes' "$OUT/c"
}

@test "render: #1670 PUBLIC block follows --visibility, and PRIVATE is no longer a tag" {
  printf '# --- PUBLIC-START ---\npub: yes\n# --- PUBLIC-END ---\n' > "$T/p.tmpl"
  run zsh "$SCRIPT" --templates "$T" --out "$OUT" p.tmpl
  [ "$status" -eq 0 ]
  grep -q 'pub: yes' "$OUT/p"
  run zsh "$SCRIPT" --templates "$T" --out "$OUT" --visibility private p.tmpl
  [ "$status" -eq 0 ]
  run ! grep -q 'pub: yes' "$OUT/p"
  # the retired tag now fails loudly, like any unknown tag
  printf '# --- PRIVATE-START ---\npriv: yes\n# --- PRIVATE-END ---\n' > "$T/q.tmpl"
  run zsh "$SCRIPT" --templates "$T" --out "$OUT" --visibility private q.tmpl
  [ "$status" -eq 1 ]
  contains "$output" "unknown block tag 'PRIVATE'"
}

@test "render: #1670 each per-tool tag is kept iff its tool is resolved, and all strip with no toolchain flag" {
  local tag
  for tag in SONARCLOUD SONARQUBE SELF_HOSTED SNYK TRIVY CODEQL; do
    printf 'a: 1\n# --- %s-START ---\nkept: %s\n# --- %s-END ---\n' "$tag" "$tag" "$tag" > "$T/$tag.tmpl"
  done
  local -a files=(SONARCLOUD.tmpl SONARQUBE.tmpl SELF_HOSTED.tmpl SNYK.tmpl TRIVY.tmpl CODEQL.tmpl)
  kept() {
    local k="" t
    for t in SONARCLOUD SONARQUBE SELF_HOSTED SNYK TRIVY CODEQL; do
      if grep -q "kept: $t" "$OUT/$t"; then k="$k $t"; fi
    done
    printf '%s' "${k# }"
  }
  run zsh "$SCRIPT" --templates "$T" --out "$OUT" --visibility public \
    --static-analysis sonarcloud --vulnerabilities snyk --code-scanning codeql "${files[@]}"
  [ "$status" -eq 0 ]
  [ "$(kept)" = "SONARCLOUD SNYK CODEQL" ]
  run zsh "$SCRIPT" --templates "$T" --out "$OUT" --visibility private \
    --static-analysis sonarqube --vulnerabilities trivy --code-scanning none "${files[@]}"
  [ "$status" -eq 0 ]
  [ "$(kept)" = "SONARQUBE SELF_HOSTED TRIVY" ]
  # the §3l IaC path passes no toolchain: every tool block strips, nothing fails
  run zsh "$SCRIPT" --templates "$T" --out "$OUT" "${files[@]}"
  [ "$status" -eq 0 ]
  [ "$(kept)" = "" ]
  grep -qx 'a: 1' "$OUT/SNYK"
}

@test "render: #2121 HOSTED and the DEFERRED_* tags are kept iff their condition holds, and all strip with no toolchain flag" {
  local -a tags=(HOSTED DEFERRED_STATIC_ANALYSIS DEFERRED_VULNERABILITIES DEFERRED_CODE_SCANNING DEFERRED_TOOLS)
  local tag
  for tag in "${tags[@]}"; do
    printf 'a: 1\n# --- %s-START ---\nkept: %s\n# --- %s-END ---\n' "$tag" "$tag" "$tag" > "$T/$tag.tmpl"
  done
  local -a files=("${tags[@]/%/.tmpl}")
  kept() {
    local k="" t
    for t in "${tags[@]}"; do
      if grep -q "kept: $t" "$OUT/$t"; then k="$k $t"; fi
    done
    printf '%s' "${k# }"
  }
  # nothing deferred, GitHub-hosted
  run zsh "$SCRIPT" --templates "$T" --out "$OUT" --visibility public \
    --static-analysis sonarcloud --vulnerabilities snyk --code-scanning codeql "${files[@]}"
  [ "$status" -eq 0 ]
  [ "$(kept)" = "HOSTED" ]
  # sonarqube is the one analyser that is not HOSTED; code_scanning none is deferred
  run zsh "$SCRIPT" --templates "$T" --out "$OUT" --visibility private \
    --static-analysis sonarqube --vulnerabilities trivy --code-scanning none "${files[@]}"
  [ "$status" -eq 0 ]
  [ "$(kept)" = "DEFERRED_CODE_SCANNING DEFERRED_TOOLS" ]
  # each category alone
  run zsh "$SCRIPT" --templates "$T" --out "$OUT" --visibility public \
    --static-analysis none --vulnerabilities snyk --code-scanning codeql "${files[@]}"
  [ "$(kept)" = "HOSTED DEFERRED_STATIC_ANALYSIS DEFERRED_TOOLS" ]
  run zsh "$SCRIPT" --templates "$T" --out "$OUT" --visibility public \
    --static-analysis sonarcloud --vulnerabilities none --code-scanning codeql "${files[@]}"
  [ "$(kept)" = "HOSTED DEFERRED_VULNERABILITIES DEFERRED_TOOLS" ]
  # all three none
  run zsh "$SCRIPT" --templates "$T" --out "$OUT" --visibility private \
    --static-analysis none --vulnerabilities none --code-scanning none "${files[@]}"
  [ "$(kept)" = "HOSTED DEFERRED_STATIC_ANALYSIS DEFERRED_VULNERABILITIES DEFERRED_CODE_SCANNING DEFERRED_TOOLS" ]
  # the §3l IaC path passes no toolchain: every one strips
  run zsh "$SCRIPT" --templates "$T" --out "$OUT" "${files[@]}"
  [ "$status" -eq 0 ]
  [ "$(kept)" = "" ]
}

@test "render: #1670 a toolchain value outside its set, or a rejected combination, is a usage error" {
  printf 'x: 1\n' > "$T/x.tmpl"
  local flag bad want
  for flag in --static-analysis --vulnerabilities --code-scanning; do
    case "$flag" in
    --static-analysis) bad=sonarcube want="sonarcloud | sonarqube | none" ;;
    --vulnerabilities) bad=snik want="snyk | trivy | none" ;;
    --code-scanning) bad=cdoeql want="codeql | none" ;;
    esac
    run zsh "$SCRIPT" --templates "$T" --out "$OUT" "$flag" "$bad" x.tmpl
    [ "$status" -eq 2 ]
    contains "$output" "$flag must be one of $want, got: $bad"
    [ ! -e "$OUT/x" ]
  done
  run zsh "$SCRIPT" --templates "$T" --out "$OUT" --visibility public --static-analysis sonarqube x.tmpl
  [ "$status" -eq 2 ]
  contains "$output" "public + sonarqube is never rendered"
  run zsh "$SCRIPT" --templates "$T" --out "$OUT" --visibility private --code-scanning codeql x.tmpl
  [ "$status" -eq 2 ]
  contains "$output" "private + codeql is never rendered"
  run zsh "$SCRIPT" --templates "$T" --out "$OUT" --visibility internal x.tmpl
  [ "$status" -eq 2 ]
  contains "$output" "--visibility must be public or private"
  [ ! -e "$OUT/x" ]
}

@test "render: #1670 RUNNER, SWIFT_RUNNER and SAST_GATE derive from the toolchain, and only from a passed flag" {
  printf 'r: {{RUNNER}}\ns: {{SWIFT_RUNNER}}\ng: {{SAST_GATE}}\n' > "$T/d.tmpl"
  run zsh "$SCRIPT" --templates "$T" --out "$OUT" --visibility private \
    --static-analysis sonarqube --vulnerabilities trivy --code-scanning none d.tmpl
  [ "$status" -eq 0 ]
  [ "$(cat "$OUT/d")" = "$(printf 'r: self-hosted\ns: [self-hosted, macos]\ng: the required `semgrep` check')" ]
  run zsh "$SCRIPT" --templates "$T" --out "$OUT" --languages python --static-analysis sonarcloud \
    --vulnerabilities snyk --code-scanning codeql d.tmpl
  [ "$status" -eq 0 ]
  [ "$(cat "$OUT/d")" = "$(printf 'r: ubuntu-latest\ns: macos-latest\ng: CodeQL'"'"'s required `analyze (<lang>)` checks')" ]
  # codeql with no CodeQL language to analyse: no analyze leg exists, so semgrep gates
  run zsh "$SCRIPT" --templates "$T" --out "$OUT" --languages "" --static-analysis sonarcloud \
    --vulnerabilities snyk --code-scanning codeql d.tmpl
  [ "$status" -eq 0 ]
  [ "$(sed -n 3p "$OUT/d")" = 'g: the required `semgrep` check' ]
  # #2616: a sole-Go render without CodeQL requires no semgrep context, so the gate is named
  run zsh "$SCRIPT" --templates "$T" --out "$OUT" --primary go --languages go --visibility private \
    --static-analysis sonarqube --vulnerabilities snyk --code-scanning none d.tmpl
  [ "$status" -eq 0 ]
  [ "$(sed -n 3p "$OUT/d")" = 'g: the semgrep stage of the required `gate` check' ]
  # a mixed-Go render is not sole-Go: unchanged
  run zsh "$SCRIPT" --templates "$T" --out "$OUT" --primary go --languages "go python" --visibility private \
    --static-analysis sonarqube --vulnerabilities snyk --code-scanning none d.tmpl
  [ "$status" -eq 0 ]
  [ "$(sed -n 3p "$OUT/d")" = 'g: the required `semgrep` check' ]
  # no toolchain: never a guessed runner — the leftover check names each one
  run zsh "$SCRIPT" --templates "$T" --out "$OUT" d.tmpl
  [ "$status" -eq 1 ]
  contains "$output" "{{RUNNER}}"
  contains "$output" "{{SWIFT_RUNNER}}"
  contains "$output" "{{SAST_GATE}}"
  # nor from part of the toolchain, whichever flag is missing: a partial one would
  # strip the missing tool's blocks
  local -a all=(--static-analysis sonarcloud --vulnerabilities snyk --code-scanning none)
  local i
  for i in 0 2 4; do
    run zsh "$SCRIPT" --templates "$T" --out "$OUT" "${all[@]:0:i}" "${all[@]:i+2}" d.tmpl
    [ "$status" -eq 1 ]
    contains "$output" "{{RUNNER}}"
  done
}

@test "render: #1670 REQUIRED_CONTEXTS lists D1's contexts plus no-cluster-deploy, one bullet each" {
  printf 'before\n{{REQUIRED_CONTEXTS}}\nafter\n' > "$T/c.tmpl"
  run zsh "$SCRIPT" --templates "$T" --out "$OUT" --languages "python javascript" --docker true \
    --static-analysis sonarcloud --vulnerabilities trivy --code-scanning codeql c.tmpl
  [ "$status" -eq 0 ]
  local want
  want="$(printf 'before\n'; printf '  - `%s`\n' test-and-coverage sonarcloud trivy-fs semgrep license-fs \
    pre-commit no-cluster-deploy 'analyze (python)' 'analyze (javascript-typescript)' image; printf 'after')"
  [ "$(cat "$OUT/c")" = "$want" ]
  # snyk has no CI job, codeql none has no analyze leg, no Dockerfile no image
  run zsh "$SCRIPT" --templates "$T" --out "$OUT" --languages python --visibility private \
    --static-analysis sonarqube --vulnerabilities snyk --code-scanning none c.tmpl
  [ "$status" -eq 0 ]
  [ "$(grep -c '^  - ' "$OUT/c")" -eq 6 ]
  run ! grep -qE 'trivy-fs|analyze|image' "$OUT/c"
  grep -qx '  - `sonarqube`' "$OUT/c"
  # without the full toolchain it is never guessed — whichever flag is missing
  local -a all=(--static-analysis sonarqube --vulnerabilities snyk --code-scanning none)
  local i
  for i in 0 2 4; do
    run zsh "$SCRIPT" --templates "$T" --out "$OUT" --languages python --visibility private \
      "${all[@]:0:i}" "${all[@]:i+2}" c.tmpl
    [ "$status" -eq 1 ]
    contains "$output" "{{REQUIRED_CONTEXTS}}"
  done
}

@test "render: #3851 --acceptance-seal true adds acceptance-seal to REQUIRED_CONTEXTS, on the sole-Go set too" {
  printf '{{REQUIRED_CONTEXTS}}\n' > "$T/c.tmpl"
  local -a tc=(--static-analysis sonarcloud --vulnerabilities trivy --code-scanning none)
  run zsh "$SCRIPT" --templates "$T" --out "$OUT/on" --languages python "${tc[@]}" --acceptance-seal true c.tmpl
  [ "$status" -eq 0 ]
  local want
  want="$(printf '  - `%s`\n' test-and-coverage sonarcloud trivy-fs semgrep license-fs pre-commit \
    no-cluster-deploy acceptance-seal)"
  [ "$(cat "$OUT/on/c")" = "$want" ]
  # a sole-Go render keeps it: its gate runs no seal check
  run zsh "$SCRIPT" --templates "$T" --out "$OUT/go" --languages go --primary go "${tc[@]}" \
    --acceptance-seal true c.tmpl
  [ "$status" -eq 0 ]
  [ "$(cat "$OUT/go/c")" = "$(printf '  - `%s`\n' gate sonarcloud acceptance-seal)" ]
  # --acceptance-seal false and no flag at all name it nowhere
  local v
  for v in false default; do
    if [ "$v" = default ]; then
      run zsh "$SCRIPT" --templates "$T" --out "$OUT/$v" --languages python "${tc[@]}" c.tmpl
    else
      run zsh "$SCRIPT" --templates "$T" --out "$OUT/$v" --languages python "${tc[@]}" --acceptance-seal "$v" c.tmpl
    fi
    [ "$status" -eq 0 ]
    run ! grep -q 'acceptance-seal' "$OUT/$v/c"
    grep -qx '  - `no-cluster-deploy`' "$OUT/$v/c"
  done
}

@test "render: #3851 --acceptance-seal refuses a value that is not true or false, writing nothing" {
  printf '{{REQUIRED_CONTEXTS}}\n' > "$T/c.tmpl"
  local bad
  for bad in yes True ''; do
    run zsh "$SCRIPT" --templates "$T" --out "$OUT" --languages python --static-analysis none \
      --vulnerabilities none --code-scanning none --acceptance-seal "$bad" c.tmpl
    [ "$status" -eq 2 ]
    contains "$output" "--acceptance-seal must be true or false"
    [ ! -e "$OUT/c" ]
  done
}

@test "render: #3851 the real SETUP.md names acceptance-seal in its required checks exactly when the seal is seeded" {
  local -a common=(--languages python --project-name demo --project-slug acme/demo --project-key acme_demo
    --org-key acme --static-analysis sonarcloud --vulnerabilities trivy --code-scanning none)
  run zsh "$SCRIPT" --templates "$REAL_TEMPLATES" --out "$OUT/on" "${common[@]}" --acceptance-seal true \
    common/SETUP.md.tmpl
  [ "$status" -eq 0 ]
  grep -qx '  - `acceptance-seal`' "$OUT/on/common/SETUP.md"
  grep -qF '  - **`acceptance-seal` (#3851)**, listed above,' "$OUT/on/common/SETUP.md"
  run zsh "$SCRIPT" --templates "$REAL_TEMPLATES" --out "$OUT/off" "${common[@]}" common/SETUP.md.tmpl
  [ "$status" -eq 0 ]
  run ! grep -q 'acceptance-seal' "$OUT/off/common/SETUP.md"
  # positive control: the list itself was rendered
  grep -qx '  - `no-cluster-deploy`' "$OUT/off/common/SETUP.md"
  # the IaC path renders no list at all, so it never names it
  run zsh "$SCRIPT" --templates "$REAL_TEMPLATES" --out "$OUT/iac" --primary kubernetes --languages "" \
    --project-name demo --project-slug acme/demo --project-key acme_demo --org-key acme common/SETUP.md.tmpl
  [ "$status" -eq 0 ]
  run ! grep -q 'acceptance-seal' "$OUT/iac/common/SETUP.md"
}

@test "render: DOCKER block follows --docker" {
  printf '# --- DOCKER-START ---\ndocker: yes\n# --- DOCKER-END ---\n' > "$T/d.tmpl"
  run zsh "$SCRIPT" --templates "$T" --out "$OUT" --docker false d.tmpl
  [ "$status" -eq 0 ]
  run ! grep -q 'docker: yes' "$OUT/d"
}

@test "render: #3016 STYLEGUIDE block follows --styleguide, stripped by default" {
  printf 'a\n# --- STYLEGUIDE-START ---\nsg: yes\n# --- STYLEGUIDE-END ---\n<!-- --- STYLEGUIDE-START --- -->\n## SG\n<!-- --- STYLEGUIDE-END --- -->\n' > "$T/s.tmpl"
  run zsh "$SCRIPT" --templates "$T" --out "$OUT/on" --styleguide true s.tmpl
  [ "$status" -eq 0 ]
  grep -qx 'sg: yes' "$OUT/on/s"
  grep -qx '## SG' "$OUT/on/s"
  grep -q 'STYLEGUIDE-START' "$OUT/on/s"
  local v
  for v in false default; do
    if [ "$v" = default ]; then
      run zsh "$SCRIPT" --templates "$T" --out "$OUT/$v" s.tmpl
    else
      run zsh "$SCRIPT" --templates "$T" --out "$OUT/$v" --styleguide "$v" s.tmpl
    fi
    [ "$status" -eq 0 ]
    [ "$(cat "$OUT/$v/s")" = a ]
  done
}

@test "render: #1604 --gate-command defaults to make lint, and an explicit value replaces it verbatim" {
  printf 'run: {{GATE_COMMAND}}\n' > "$T/g.tmpl"
  run zsh "$SCRIPT" --templates "$T" --out "$OUT" g.tmpl
  [ "$status" -eq 0 ]
  [ "$(cat "$OUT/g")" = "run: make lint" ]
  run zsh "$SCRIPT" --templates "$T" --out "$OUT" --gate-command 'make a && make b' g.tmpl
  [ "$status" -eq 0 ]
  [ "$(cat "$OUT/g")" = "run: make a && make b" ]
}

@test "render: #1604 a BLANK or multi-line --gate-command is a usage error that writes nothing" {
  # a blank command renders a gate that runs nothing — green on every PR — and a
  # newline breaks the workflow's `run: |` block
  printf 'run: {{GATE_COMMAND}}\n' > "$T/g.tmpl"
  local bad
  for bad in '' ' ' $'make lint\nmake more'; do
    run zsh "$SCRIPT" --templates "$T" --out "$OUT" --gate-command "$bad" g.tmpl
    [ "$status" -eq 2 ]
    contains "$output" "--gate-command needs a non-blank, single-line value"
    [ ! -e "$OUT/g" ]
  done
}

@test "render: #1604 #2425 #2122 GATE block follows a gate --primary (kubernetes, opentofu, go)" {
  printf 'a: 1\n# --- GATE-START ---\ngate: yes\n# --- GATE-END ---\n' > "$T/k.tmpl"
  local primary
  for primary in kubernetes opentofu go; do
    run zsh "$SCRIPT" --templates "$T" --out "$OUT" --primary "$primary" k.tmpl
    [ "$status" -eq 0 ]
    grep -qx 'gate: yes' "$OUT/k"
  done
  # an EXACT match only: another primary, an extension of any of them, and no
  # --primary at all each strip it
  for primary in --primary=python --primary=java --primary=claude-plugin --primary=kubernetes-operator \
    --primary=opentofu-x --primary=golang none; do
    if [ "$primary" = none ]; then
      run zsh "$SCRIPT" --templates "$T" --out "$OUT" k.tmpl
    else
      run zsh "$SCRIPT" --templates "$T" --out "$OUT" --primary "${primary#--primary=}" k.tmpl
    fi
    [ "$status" -eq 0 ]
    run ! grep -q 'gate: yes' "$OUT/k"
    # the rest of the file still rendered, so the strip is a decision, not a blank file
    grep -qx 'a: 1' "$OUT/k"
  done
}

@test "render: #2615 SOLE_GO and NOT_SOLE_GO follow is-sole-go.zsh, and their marker lines are never emitted" {
  printf 'a: 1\n# --- SOLE_GO-START ---\n# --- SONARCLOUD-START ---\nsole: yes\n# --- SONARCLOUD-END ---\n# --- SOLE_GO-END ---\n  # --- NOT_SOLE_GO-START ---\nmixed: yes\n  # --- NOT_SOLE_GO-END ---\nz: 1\n' > "$T/s.tmpl"
  local sole mixed
  # a nested tag keeps its own markers; the sole-Go pair's never appear
  sole="$(printf 'a: 1\n# --- SONARCLOUD-START ---\nsole: yes\n# --- SONARCLOUD-END ---\nz: 1')"
  mixed="$(printf 'a: 1\nmixed: yes\nz: 1')"
  # sole-Go: go alone, and go with swift
  run zsh "$SCRIPT" --templates "$T" --out "$OUT" --primary go --languages go --static-analysis sonarcloud s.tmpl
  [ "$status" -eq 0 ]
  [ "$(cat "$OUT/s")" = "$sole" ]
  run zsh "$SCRIPT" --templates "$T" --out "$OUT" --primary go --languages "go swift" --static-analysis sonarcloud s.tmpl
  [ "$status" -eq 0 ]
  [ "$(cat "$OUT/s")" = "$sole" ]
  # not sole-Go: go with no --languages at all (the verdict needs the list)
  run zsh "$SCRIPT" --templates "$T" --out "$OUT" --primary go --static-analysis sonarcloud s.tmpl
  [ "$status" -eq 0 ]
  [ "$(cat "$OUT/s")" = "$mixed" ]
  # not sole-Go: an auxiliary Linux-tested language, a non-Go primary, no --primary
  run zsh "$SCRIPT" --templates "$T" --out "$OUT" --primary go --languages "go python" --static-analysis sonarcloud s.tmpl
  [ "$status" -eq 0 ]
  [ "$(cat "$OUT/s")" = "$mixed" ]
  run zsh "$SCRIPT" --templates "$T" --out "$OUT" --primary python --languages python --static-analysis sonarcloud s.tmpl
  [ "$status" -eq 0 ]
  [ "$(cat "$OUT/s")" = "$mixed" ]
  run zsh "$SCRIPT" --templates "$T" --out "$OUT" --languages go --static-analysis sonarcloud s.tmpl
  [ "$status" -eq 0 ]
  [ "$(cat "$OUT/s")" = "$mixed" ]
}

@test "render: #2869 NOT_GO is GO's complement, and its marker lines are never emitted" {
  printf 'a: 1\n  # --- GO-START ---\ngo: yes\n  # --- GO-END ---\n  # --- NOT_GO-START ---\nnogo: yes\n  # --- NOT_GO-END ---\nz: 1\n' > "$T/g.tmpl"
  local lang
  for lang in go "go python" "python go"; do
    run zsh "$SCRIPT" --templates "$T" --out "$OUT" --languages "$lang" g.tmpl
    [ "$status" -eq 0 ]
    [ "$(cat "$OUT/g")" = "$(printf 'a: 1\n  # --- GO-START ---\ngo: yes\n  # --- GO-END ---\nz: 1')" ] || { echo "[$lang]"; return 1; }
  done
  for lang in python "javascript java" ""; do
    run zsh "$SCRIPT" --templates "$T" --out "$OUT" --languages "$lang" g.tmpl
    [ "$status" -eq 0 ]
    [ "$(cat "$OUT/g")" = "$(printf 'a: 1\nnogo: yes\nz: 1')" ] || { echo "[$lang]"; return 1; }
  done
}

@test "render: #2615 a failing is-sole-go.zsh fails the render loudly, writing nothing" {
  local scripts="$BATS_TEST_TMPDIR/scripts"
  mkdir -p "$scripts"
  cp "$SCRIPT" "$scripts/render.zsh"
  printf '#!/usr/bin/env zsh\nexit 3\n' > "$scripts/is-sole-go.zsh"
  printf 'a: 1\n' > "$T/a.tmpl"
  run --separate-stderr zsh "$scripts/render.zsh" --templates "$T" --out "$OUT" --primary go --languages go a.tmpl
  [ "$status" -eq 1 ]
  contains "$stderr" "is-sole-go.zsh failed (exit 3)"
  [ ! -e "$OUT/a" ]
}

@test "render: #1604 #2425 #2122 the real .maintenance.yml.tmpl records gate: only on a gate primary, with its per-primary default" {
  local primary
  for primary in kubernetes opentofu; do
    run zsh "$SCRIPT" --templates "$REAL_TEMPLATES" --out "$OUT" --approval human --primary "$primary" \
      common/.maintenance.yml.tmpl
    [ "$status" -eq 0 ]
    [ "$(yq -r '.gate' "$OUT/common/.maintenance.yml")" = "make lint" ]
    [ "$(yq -r '.tools' "$OUT/common/.maintenance.yml")" = null ]
  done
  # go: the gate line beside the toolchain, defaulting to make check (#2122)
  run zsh "$SCRIPT" --templates "$REAL_TEMPLATES" --out "$OUT" --approval human --primary go --languages go \
    --static-analysis none --vulnerabilities trivy --code-scanning none common/.maintenance.yml.tmpl
  [ "$status" -eq 0 ]
  [ "$(yq -r '.gate' "$OUT/common/.maintenance.yml")" = "make check" ]
  [ "$(yq -r '.tools.vulnerabilities' "$OUT/common/.maintenance.yml")" = trivy ]
  # a recorded value always wins over the per-primary default, on every gate primary
  for primary in go kubernetes opentofu; do
    run zsh "$SCRIPT" --templates "$REAL_TEMPLATES" --out "$OUT" --approval human --primary "$primary" \
      --languages go --static-analysis none --vulnerabilities trivy --code-scanning none \
      --gate-command 'task gate' common/.maintenance.yml.tmpl
    [ "$status" -eq 0 ]
    [ "$(yq -r '.gate' "$OUT/common/.maintenance.yml")" = "task gate" ]
  done
  run zsh "$SCRIPT" --templates "$REAL_TEMPLATES" --out "$OUT" --approval human --primary python --languages python \
    --static-analysis sonarcloud --vulnerabilities snyk --code-scanning codeql \
    common/.maintenance.yml.tmpl
  [ "$status" -eq 0 ]
  [ "$(yq -r '.primary' "$OUT/common/.maintenance.yml")" = "python" ]
  run ! grep -q '^gate:' "$OUT/common/.maintenance.yml"
  run ! grep -qE 'IAC|GATE-' "$OUT/common/.maintenance.yml"
}

@test "render: #2122 the per-primary gate default reaches every {{GATE_COMMAND}} site" {
  printf 'run: {{GATE_COMMAND}}\n' > "$T/g.tmpl"
  run zsh "$SCRIPT" --templates "$T" --out "$OUT" --primary go g.tmpl
  [ "$status" -eq 0 ]
  grep -qx 'run: make check' "$OUT/g"
  local primary
  for primary in kubernetes opentofu; do
    run zsh "$SCRIPT" --templates "$T" --out "$OUT" --primary "$primary" g.tmpl
    [ "$status" -eq 0 ]
    grep -qx 'run: make lint' "$OUT/g"
  done
  # no --primary at all keeps the historical make lint
  run zsh "$SCRIPT" --templates "$T" --out "$OUT" g.tmpl
  [ "$status" -eq 0 ]
  grep -qx 'run: make lint' "$OUT/g"
}

@test "render: #2425 --primary kubernetes and --primary opentofu render the same IaC .maintenance.yml" {
  local primary
  for primary in kubernetes opentofu; do
    run zsh "$SCRIPT" --templates "$REAL_TEMPLATES" --out "$OUT" --approval human --primary "$primary" \
      --languages "" common/.maintenance.yml.tmpl
    [ "$status" -eq 0 ]
    # the pre-#2425 kubernetes render, byte for byte, but for the reworded gate: comment
    # and the #3249 scheduled-maintenance comment
    [ "$(cat "$OUT/common/.maintenance.yml")" = "# Declares this repo's PRIMARY type for /development:maintenance.
# The primary stack gets the full pipeline (its app-grade gates: coverage floor,
# dependency upgrades, ...); everything else detected is AUXILIARY and gets a
# mechanical/lint-level treatment only. See ARCHITECTURE.md \"Primary / auxiliary
# model\" in the development plugin family.
primary: $primary
# The approval model /development:bootstrap resolved (#1684). A recorded value wins on every
# re-run: human (a human approves; armed auto-merge then merges) | approver (the Claude Approver).
approval: human
# --- GATE-START ---
# The repository's gate COMMAND: what the gate workflow's \`gate\` job and hooks/pre-push run. A re-run of
# bootstrap keeps a recorded value and renders it into both.
gate: make lint
# --- GATE-END ---
# Scheduled maintenance is opt-in (#3249): add \`schedule: true\` for the defaults, or the long
# form, and this repo asks to be maintained on a schedule. The working window is set per Mac,
# never in this file, and a run's caps and queue cap in \`budget:\`, not \`schedule:\`. See ARCHITECTURE.md
# \"Scheduled maintenance declaration (\`schedule:\`)\" in the development plugin family." ]
  done
}

@test "render: #3249 the .maintenance.yml template mentions schedule: in a comment and renders no schedule: key" {
  local arch="$REPO_ROOT/ARCHITECTURE.md" heading='Scheduled maintenance declaration (`schedule:`)'
  # the heading the comment names is ARCHITECTURE.md's .maintenance.yml schedule contract
  grep -qF "### $heading" "$arch"
  local -a lang=(--primary python --languages python --static-analysis sonarcloud --vulnerabilities snyk
    --code-scanning codeql)
  local -a iac=(--primary kubernetes --languages "")
  local -a flags
  local which
  for which in lang iac; do
    if [ "$which" = lang ]; then flags=("${lang[@]}"); else flags=("${iac[@]}"); fi
    run zsh "$SCRIPT" --templates "$REAL_TEMPLATES" --out "$OUT" --approval human "${flags[@]}" \
      common/.maintenance.yml.tmpl
    [ "$status" -eq 0 ]
    local m="$OUT/common/.maintenance.yml"
    # the comment: both forms, the per-Mac window, budget: as the run's figures, and the contract
    grep -qF '# Scheduled maintenance is opt-in (#3249): add `schedule: true` for the defaults' "$m"
    grep -qF '# form, and this repo asks to be maintained on a schedule.' "$m"
    grep -qF 'The working window is set per Mac,' "$m"
    grep -qF "# never in this file, and a run's caps and queue cap in \`budget:\`, not \`schedule:\`." "$m"
    grep -qF "# \"$heading\" in the development plugin family." "$m"
    # ...and no schedule: key, so a bootstrapped repo is not scheduled until its maintainer opts in
    [ "$(yq -r '.schedule' "$m")" = null ]
    run ! grep -qE '^[[:space:]]*schedule:' "$m"
  done
}

# --- #1651: the declared toolchain in .maintenance.yml's tools: block -------------

@test "render: #1651 the toolchain flags fill .maintenance.yml's tools: block exactly" {
  run zsh "$SCRIPT" --templates "$REAL_TEMPLATES" --out "$OUT" --approval human --primary java --languages java \
    --static-analysis sonarcloud --vulnerabilities snyk --code-scanning none \
    common/.maintenance.yml.tmpl
  [ "$status" -eq 0 ]
  [ "$(yq -o=json -I=0 '.tools' "$OUT/common/.maintenance.yml")" = \
    '{"static_analysis":"sonarcloud","vulnerabilities":"snyk","code_scanning":"none"}' ]
  run ! grep -qE '\{\{(STATIC_ANALYSIS|VULNERABILITIES|CODE_SCANNING)\}\}' "$OUT/common/.maintenance.yml"
}

@test "render: #1651 a language-path render that forgot a toolchain flag trips the leftover check" {
  # each of the three in turn: none has a default to fall back on
  local -a all=(--static-analysis sonarcloud --vulnerabilities snyk --code-scanning codeql)
  local i
  for i in 0 2 4; do
    local -a flags=("${all[@]:0:i}" "${all[@]:i+2}")
    run zsh "$SCRIPT" --templates "$REAL_TEMPLATES" --out "$OUT" --approval human --primary java --languages java \
      "${flags[@]}" common/.maintenance.yml.tmpl
    [ "$status" -eq 1 ]
    local omitted="${all[i]#--}"
    omitted="${omitted//-/_}"
    contains "$output" "{{$(printf '%s' "$omitted" | tr '[:lower:]' '[:upper:]')}}"
  done
}

@test "render: #1651 a blank toolchain flag is a usage error that writes nothing" {
  # a blank value would render `code_scanning: ` — a null that records nothing
  printf 'cs: {{CODE_SCANNING}}\n' > "$T/c.tmpl"
  local flag bad
  for flag in --static-analysis --vulnerabilities --code-scanning; do
    for bad in '' ' '; do
      run zsh "$SCRIPT" --templates "$T" --out "$OUT" "$flag" "$bad" c.tmpl
      [ "$status" -eq 2 ]
      contains "$output" "$flag needs a non-blank value"
      [ ! -e "$OUT/c" ]
    done
  done
}

@test "render: #1651 the §3l IaC path renders no tools: block and needs no toolchain flag" {
  run zsh "$SCRIPT" --templates "$REAL_TEMPLATES" --out "$OUT" --approval human --primary kubernetes --languages "" \
    common/.maintenance.yml.tmpl
  [ "$status" -eq 0 ]
  [ "$(yq -r '.tools' "$OUT/common/.maintenance.yml")" = null ]
  run ! grep -q 'TOOLCHAIN' "$OUT/common/.maintenance.yml"
}

@test "render: #1651 #2425 TOOLCHAIN block is kept for every primary but an IaC topic, and with no --primary" {
  printf 'a: 1\n# --- TOOLCHAIN-START ---\ntools: yes\n# --- TOOLCHAIN-END ---\n' > "$T/t.tmpl"
  local primary
  for primary in python java claude-plugin kubernetes-operator opentofu-x; do
    run zsh "$SCRIPT" --templates "$T" --out "$OUT" --primary "$primary" t.tmpl
    [ "$status" -eq 0 ]
    grep -qx 'tools: yes' "$OUT/t"
  done
  run zsh "$SCRIPT" --templates "$T" --out "$OUT" t.tmpl
  [ "$status" -eq 0 ]
  grep -qx 'tools: yes' "$OUT/t"
  for primary in kubernetes opentofu; do
    run zsh "$SCRIPT" --templates "$T" --out "$OUT" --primary "$primary" t.tmpl
    [ "$status" -eq 0 ]
    run ! grep -q 'tools: yes' "$OUT/t"
    grep -qx 'a: 1' "$OUT/t"
  done
}

@test "render: #1651 a declare-nothing .maintenance.yml is today's file plus the appended tools: block" {
  local vis sa v cs
  for vis in public private; do
    if [ "$vis" = public ]; then sa=sonarcloud v=snyk cs=codeql; else sa=sonarqube v=trivy cs=none; fi
    run zsh "$SCRIPT" --templates "$REAL_TEMPLATES" --out "$OUT" --approval human --primary python --languages python \
      --visibility "$vis" --static-analysis "$sa" --vulnerabilities "$v" --code-scanning "$cs" \
      common/.maintenance.yml.tmpl
    [ "$status" -eq 0 ]
    # the pre-#1651 render, byte for byte, then the block holding the visibility default
    # and the #3249 scheduled-maintenance comment
    [ "$(cat "$OUT/common/.maintenance.yml")" = "# Declares this repo's PRIMARY type for /development:maintenance.
# The primary stack gets the full pipeline (its app-grade gates: coverage floor,
# dependency upgrades, ...); everything else detected is AUXILIARY and gets a
# mechanical/lint-level treatment only. See ARCHITECTURE.md \"Primary / auxiliary
# model\" in the development plugin family.
primary: python
# The approval model /development:bootstrap resolved (#1684). A recorded value wins on every
# re-run: human (a human approves; armed auto-merge then merges) | approver (the Claude Approver).
approval: human
# --- TOOLCHAIN-START ---
# The quality toolchain /development:bootstrap resolved (#1651). A recorded value wins on every
# re-run: static_analysis sonarcloud | sonarqube | none, vulnerabilities snyk | trivy | none,
# code_scanning codeql | none. \`none\` defers a tool: set the value and re-run bootstrap to add it.
tools:
  static_analysis: $sa
  vulnerabilities: $v
  code_scanning: $cs
# --- TOOLCHAIN-END ---
# Scheduled maintenance is opt-in (#3249): add \`schedule: true\` for the defaults, or the long
# form, and this repo asks to be maintained on a schedule. The working window is set per Mac,
# never in this file, and a run's caps and queue cap in \`budget:\`, not \`schedule:\`. See ARCHITECTURE.md
# \"Scheduled maintenance declaration (\`schedule:\`)\" in the development plugin family." ]
  done
}

# --- #1684: the declared approval model in .maintenance.yml's approval: line ------

@test "render: #1684 --approval fills approval: on the language path, either value" {
  local value
  for value in human approver; do
    run zsh "$SCRIPT" --templates "$REAL_TEMPLATES" --out "$OUT" --approval "$value" --primary python \
      --languages python --static-analysis sonarcloud --vulnerabilities snyk --code-scanning codeql \
      common/.maintenance.yml.tmpl
    [ "$status" -eq 0 ]
    [ "$(yq -r '.approval' "$OUT/common/.maintenance.yml")" = "$value" ]
  done
}

@test "render: #1684 --approval fills approval: beside gate: on the IaC path" {
  run zsh "$SCRIPT" --templates "$REAL_TEMPLATES" --out "$OUT" --approval human --primary kubernetes \
    --languages "" common/.maintenance.yml.tmpl
  [ "$status" -eq 0 ]
  [ "$(yq -r '.approval' "$OUT/common/.maintenance.yml")" = human ]
  [ "$(yq -r '.gate' "$OUT/common/.maintenance.yml")" = "make lint" ]
}

@test "render: #1684 a render that forgot --approval trips the leftover check" {
  run zsh "$SCRIPT" --templates "$REAL_TEMPLATES" --out "$OUT" --primary kubernetes --languages "" \
    common/.maintenance.yml.tmpl
  [ "$status" -eq 1 ]
  contains "$output" "{{APPROVAL}}"
}

@test "render: #1684 an --approval outside human | approver is a usage error that writes nothing" {
  printf 'approval: {{APPROVAL}}\n' > "$T/a.tmpl"
  local value
  for value in '' ' ' Human auto true; do
    run zsh "$SCRIPT" --templates "$T" --out "$OUT" --approval "$value" a.tmpl
    [ "$status" -eq 2 ]
    contains "$output" "--approval must be human or approver"
    [ ! -e "$OUT/a" ]
  done
}

@test "render: #1684 --approval as the last argument, with no value, is a usage error" {
  printf 'approval: {{APPROVAL}}\n' > "$T/a.tmpl"
  run zsh "$SCRIPT" --templates "$T" --out "$OUT" a.tmpl --approval
  [ "$status" -eq 2 ]
  contains "$output" "--approval must be human or approver"
}

@test "render: #1684 approval approver is refused for a plugin repo and for the IaC path" {
  printf 'approval: {{APPROVAL}}\n' > "$T/a.tmpl"
  run zsh "$SCRIPT" --templates "$T" --out "$OUT" --approval approver --claude-plugin true a.tmpl
  [ "$status" -eq 2 ]
  contains "$output" "approval approver is never rendered for a plugin repo or the IaC path"
  local primary
  for primary in kubernetes opentofu; do
    rm -f "$OUT/a"
    run zsh "$SCRIPT" --templates "$T" --out "$OUT" --approval approver --primary "$primary" a.tmpl
    [ "$status" -eq 2 ]
    contains "$output" "approval approver is never rendered for a plugin repo or the IaC path"
    [ ! -e "$OUT/a" ]
    run zsh "$SCRIPT" --templates "$T" --out "$OUT" --approval human --primary "$primary" a.tmpl
    [ "$status" -eq 0 ]
  done
  # exact matching: an extension of either topic is a language primary, so approver renders
  for primary in kubernetes-operator opentofu-x; do
    run zsh "$SCRIPT" --templates "$T" --out "$OUT" --approval approver --primary "$primary" a.tmpl
    [ "$status" -eq 0 ]
    grep -qx 'approval: approver' "$OUT/a"
  done
}

@test "render: #1684 approval approver is refused for --primary claude-plugin without --claude-plugin" {
  printf 'approval: {{APPROVAL}}\n' > "$T/a.tmpl"
  run zsh "$SCRIPT" --templates "$T" --out "$OUT" --approval approver --primary claude-plugin a.tmpl
  [ "$status" -eq 2 ]
  contains "$output" "approval approver is never rendered for a plugin repo or the IaC path"
  [ ! -e "$OUT/a" ]
}

@test "render: #1670 an IaC-path render (no toolchain flags) of SETUP.md and the pre-commit config still succeeds" {
  # §3l renders SETUP.md with --primary kubernetes and no toolchain: its §4 list
  # sits in the TOOLCHAIN block, and every tool block strips
  run zsh "$SCRIPT" --templates "$REAL_TEMPLATES" --out "$OUT" --primary kubernetes --languages "" \
    --project-name demo --project-slug acme/demo --project-key acme_demo --org-key acme \
    common/SETUP.md.tmpl common/.pre-commit-config.yaml.tmpl
  [ "$status" -eq 0 ]
  # (§2a Scorecard stays: it is PUBLIC-scoped, and §3l keeps scorecard.yml)
  run ! grep -qE '^## (2|2b|3)\. ' "$OUT/common/SETUP.md"
  run ! grep -q 'trivy-fs' "$OUT/common/.pre-commit-config.yaml"
}

@test "render: #1604 the output carries the template's executable bit, in both directions" {
  mkdir -p "$T/hooks"
  printf '#!/bin/sh\ntrue\n' > "$T/hooks/x.tmpl"
  chmod 0755 "$T/hooks/x.tmpl"
  printf 'notes\n' > "$T/notes.md.tmpl"
  chmod 0644 "$T/notes.md.tmpl"
  # a stale executable output from an earlier render must not keep its bit
  printf 'old\n' > "$OUT/notes.md"
  chmod 0755 "$OUT/notes.md"
  run zsh "$SCRIPT" --templates "$T" --out "$OUT" hooks/x.tmpl notes.md.tmpl
  [ "$status" -eq 0 ]
  [ -x "$OUT/hooks/x" ]
  [ ! -x "$OUT/notes.md" ]
  [ "$(cat "$OUT/notes.md")" = "notes" ]
}

@test "render: #1632 the shipped check-ops-conformance.zsh template renders executable" {
  # the resilience READMEs run scripts/check-ops-conformance.zsh by path, so the
  # real template must carry the bit the mirror above copies onto the output
  run zsh "$SCRIPT" --templates "$REAL_TEMPLATES" --out "$OUT" \
    common/scripts/check-ops-conformance.zsh
  [ "$status" -eq 0 ]
  [ -x "$OUT/common/scripts/check-ops-conformance.zsh" ]
}

@test "render: #1604 #2425 the retired KUBERNETES tag is no longer taught and fails loudly" {
  # IAC replaced KUBERNETES in the keep-rules; a stale template still carrying
  # the old tag must fail, not silently strip its gate: line
  # the tag is assembled, so this file's own source never spells the retired
  # marker the sweep below forbids
  local tag=KUBER"NETES"
  printf '# --- %s-START ---\nx\n# --- %s-END ---\n' "$tag" "$tag" > "$T/i.tmpl"
  run zsh "$SCRIPT" --templates "$T" --out "$OUT" --primary kubernetes i.tmpl
  [ "$status" -eq 1 ]
  contains "$output" "unknown block tag '$tag'"
}

@test "render: #2425 no tracked file outside docs/superpowers carries the retired KUBERNETES block marker or tag row" {
  local tag=KUBER"NETES" files hits
  files="$(cd "$REPO_ROOT" && git ls-files -- ':!docs/superpowers/**')"
  # anchored positively: an enumeration that came back empty would pass vacuously
  [ "$(printf '%s\n' "$files" | grep -c .)" -gt 500 ]
  grep -qx 'development/skills/bootstrap/templates/common/.maintenance.yml.tmpl' <<< "$files"
  hits="$(cd "$REPO_ROOT" && printf '%s\n' "$files" | tr '\n' '\0' |
    xargs -0 grep -lE -- "$tag-(START|END)|^\\| \`$tag\` \\|" 2>/dev/null || true)"
  [ -z "$hits" ] || { echo "$hits"; return 1; }
  # non-vacuity: the same pattern fires on a planted copy
  printf '# --- %s-START ---\n' "$tag" > "$BATS_TEST_TMPDIR/planted"
  grep -qE -- "$tag-(START|END)" "$BATS_TEST_TMPDIR/planted"
  printf '| `%s` | x |\n' "$tag" > "$BATS_TEST_TMPDIR/planted-row"
  grep -qE -- "^\\| \`$tag\` \\|" "$BATS_TEST_TMPDIR/planted-row"
}

@test "render: unknown block tag fails loudly with file:line" {
  printf 'a\n# --- MYSTERY-START ---\nx\n# --- MYSTERY-END ---\n' > "$T/u.tmpl"
  run zsh "$SCRIPT" --templates "$T" --out "$OUT" u.tmpl
  [ "$status" -eq 1 ]
  contains "$output" "u.tmpl:2"
  contains "$output" "MYSTERY"
}

@test "render: unterminated block fails loudly" {
  printf '# --- JAVA-START ---\nx\n' > "$T/u.tmpl"
  run zsh "$SCRIPT" --templates "$T" --out "$OUT" u.tmpl
  [ "$status" -eq 1 ]
  contains "$output" "unterminated"
}

@test "render: 3+ blank lines left by adjacent stripped blocks collapse to one" {
  printf 'a\n\n# --- PYTHON-START ---\np\n# --- PYTHON-END ---\n\n# --- GO-START ---\ng\n# --- GO-END ---\n\nb\n' > "$T/g.tmpl"
  run zsh "$SCRIPT" --templates "$T" --out "$OUT" --languages "java" g.tmpl
  [ "$status" -eq 0 ]
  # a, one blank, b — never two-plus consecutive blanks
  max=$(awk 'BEGIN{b=0;m=0} /^$/{b++; if(b>m)m=b; next} {b=0} END{print m}' "$OUT/g")
  [ "$max" -le 1 ]
  grep -q '^a$' "$OUT/g"
  grep -q '^b$' "$OUT/g"
}

@test "render: an existing double blank line without stripping is preserved" {
  printf 'a\n\n\nb\n' > "$T/g.tmpl"
  run zsh "$SCRIPT" --templates "$T" --out "$OUT" g.tmpl
  [ "$status" -eq 0 ]
  [ "$(printf 'a\n\n\nb\n')" = "$(cat "$OUT/g")" ]
}

# --- leftover-placeholder check --------------------------------------------------

@test "render: surviving {{UPPERCASE}} placeholder -> exit 1 listing file and name" {
  echo 'key: {{PROJECT_KEY}}' > "$T/f.tmpl"
  run zsh "$SCRIPT" --templates "$T" --out "$OUT" f.tmpl
  [ "$status" -eq 1 ]
  contains "$output" "{{PROJECT_KEY}}"
  contains "$output" "unsubstituted placeholders"
}

@test "render: GitHub \${{ }} expressions and docker-metadata literals are not flagged" {
  cat > "$T/f.yml.tmpl" <<'EOF'
a: ${{ secrets.GITHUB_TOKEN }}
b: ${{ github.base_ref }}
c: type=semver,pattern={{version}}
d: type=semver,pattern={{major}}.{{minor}}
e: type=raw,value=latest,enable={{is_default_branch}}
f: --format '{{json .SBOM}}'
EOF
  run zsh "$SCRIPT" --templates "$T" --out "$OUT" f.yml.tmpl
  [ "$status" -eq 0 ]
  grep -q '{{version}}' "$OUT/f.yml"
  grep -q '\${{ secrets.GITHUB_TOKEN }}' "$OUT/f.yml"
}

# --- determinism + real templates -------------------------------------------------

@test "render: reruns are byte-identical (acceptance: deterministic across sessions)" {
  mkdir -p "$BATS_TEST_TMPDIR/o1" "$BATS_TEST_TMPDIR/o2"
  args=(--templates "$REAL_TEMPLATES"
    --project-name tick --project-slug o/tick --project-key o_tick --org-key o
    --languages "java" --docker true --security-contact-email ""
    --static-analysis sonarcloud --vulnerabilities snyk --code-scanning codeql
    public/.github/workflows/quality-public.yml.tmpl
    common/.github/SECURITY.md.tmpl
    common/.pre-commit-config.yaml.tmpl)
  zsh "$SCRIPT" --out "$BATS_TEST_TMPDIR/o1" "${args[@]}"
  zsh "$SCRIPT" --out "$BATS_TEST_TMPDIR/o2" "${args[@]}"
  diff -r "$BATS_TEST_TMPDIR/o1" "$BATS_TEST_TMPDIR/o2"
}

@test "render: real quality-public.yml.tmpl for a java+docker repo renders clean" {
  run zsh "$SCRIPT" --templates "$REAL_TEMPLATES" --out "$OUT" \
    --project-name tick --project-slug o/tick --project-key o_tick --org-key o \
    --languages "java" --docker true \
    --static-analysis sonarcloud --vulnerabilities snyk --code-scanning codeql \
    public/.github/workflows/quality-public.yml.tmpl
  [ "$status" -eq 0 ]
  Q="$OUT/public/.github/workflows/quality-public.yml"
  # the #546-reported case: the unconditional pre-commit job got the default
  grep -q 'python-version: "3.12"' "$Q"
  # java kept, other language lanes stripped
  grep -q 'JAVA-START' "$Q"
  run ! grep -q 'PYTHON-START' "$Q"
  run ! grep -q 'JAVASCRIPT-START' "$Q"
  # docker lane kept, with the #547 split intact
  grep -q 'push-and-sign:' "$Q"
  # no uppercase placeholder survives
  run ! grep -qE '\{\{[A-Z_][A-Z0-9_]*\}\}' "$Q"
}

@test "render: real quality-public.yml.tmpl for a go repo keeps the GO coverage-floor block (#875)" {
  run zsh "$SCRIPT" --templates "$REAL_TEMPLATES" --out "$OUT" \
    --project-name svc --project-slug o/svc --project-key o_svc --org-key o \
    --languages "go" \
    --static-analysis sonarcloud --vulnerabilities snyk --code-scanning codeql \
    public/.github/workflows/quality-public.yml.tmpl
  [ "$status" -eq 0 ]
  Q="$OUT/public/.github/workflows/quality-public.yml"
  # GO lane kept with -race + the coverage-floor step (#874/#875), others stripped.
  grep -q 'Test (Go, -race)' "$Q"
  grep -q 'go test -race ./\.\.\. -coverprofile=coverage.out' "$Q"
  grep -q 'Coverage floor — 90% on new code (Go)' "$Q"
  grep -q 'go tool gocover-cobertura -ignore-gen-files < coverage.out > coverage.xml' "$Q"
  assert_go_tool_check "$Q"
  grep -q "pip install 'diff-cover==10.2.0'" "$Q"
  run ! grep -q 'go run github.com/boumenot/gocover-cobertura' "$Q"
  run ! grep -q 'PYTHON-START' "$Q"
  run ! grep -q 'JAVA-START' "$Q"
  run ! grep -qE '\{\{[A-Z_][A-Z0-9_]*\}\}' "$Q"
}

@test "render: #2620 private quality workflow for a go + python repo converts coverage with go tool gocover-cobertura" {
  run zsh "$SCRIPT" --templates "$REAL_TEMPLATES" --out "$OUT" \
    --project-name svc --project-slug o/svc --project-key o_svc --org-key o \
    --primary python --languages "python go" --visibility private \
    --static-analysis sonarqube --vulnerabilities trivy --code-scanning none \
    private/.github/workflows/quality-private.yml.tmpl
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  Q="$OUT/private/.github/workflows/quality-private.yml"
  # the Go lane converts with the go.mod-pinned tool, as make test and go-gate.zsh do
  grep -q 'go tool gocover-cobertura -ignore-gen-files < coverage.out > coverage.xml' "$Q"
  assert_go_tool_check "$Q"
  run ! grep -q 'go run github.com/boumenot/gocover-cobertura' "$Q"
  # one diff-cover pin per lane: the Go lane's, then the Python lane's (out of scope, unchanged)
  grep -q "pip install 'diff-cover==10.2.0'" "$Q"
  grep -q "pip install 'diff-cover>=9'" "$Q"
}

@test "render: #2620 the quality workflows' Go diff-cover pin is the Makefile's DIFF_COVER_VERSION, and no go run gocover-cobertura remains" {
  local make="$REAL_TEMPLATES/languages/go/Makefile.tmpl" want f block
  want="$(sed -n 's/^DIFF_COVER_VERSION := //p' "$make")"
  [ -n "$want" ]
  for f in private/.github/workflows/quality-private.yml.tmpl public/.github/workflows/quality-public.yml.tmpl; do
    block="$(awk '/--- GO-START/{s=1} s{print} /--- GO-END/{s=0}' "$REAL_TEMPLATES/$f")"
    [ -n "$block" ]
    [ "$(printf '%s\n' "$block" | grep -c "pip install 'diff-cover==$want'")" -eq 1 ] || { echo "$f"; false; }
    [ "$(printf '%s\n' "$block" | grep -c 'go tool gocover-cobertura -ignore-gen-files')" -eq 1 ] || { echo "$f"; false; }
  done
  # the #2864 fix hint, once per quality workflow, is the only gocover-cobertura@ a template carries
  [ "$(grep -rh 'gocover-cobertura@' "$REAL_TEMPLATES" | wc -l)" -eq 2 ]
  [ "$(grep -rh 'go get -tool github.com/boumenot/gocover-cobertura@latest"$' "$REAL_TEMPLATES" | wc -l)" -eq 2 ]
}

@test "render: #2864 both GO blocks credit the converter to make test and the diff-cover pin to make setup" {
  local f block
  for f in private/.github/workflows/quality-private.yml.tmpl public/.github/workflows/quality-public.yml.tmpl; do
    block="$(awk '/--- GO-START/{s=1} s{print} /--- GO-END/{s=0}' "$REAL_TEMPLATES/$f" | tr -s ' \n#' ' ')"
    [ -n "$block" ]
    printf '%s\n' "$block" | grep -q 'tool `make test` uses, and the diff-cover pin `make setup` installs' \
      || { echo "$f"; false; }
    run ! grep -q 'diff-cover pin `make test`' <<<"$block"
  done
}

@test "render: real ko-image.yml.tmpl renders clean with DEFAULT_BRANCH substituted (#875)" {
  # Pass a non-default branch so the assertion proves the caller-supplied
  # --default-branch actually flows into {{DEFAULT_BRANCH}}, rather than merely
  # coinciding with render.zsh's built-in 'main' default.
  run zsh "$SCRIPT" --templates "$REAL_TEMPLATES" --out "$OUT" \
    --project-name svc --project-slug o/svc --project-key o_svc --org-key o \
    --languages "go" --default-branch trunk \
    languages/go/.github/workflows/ko-image.yml.tmpl
  [ "$status" -eq 0 ]
  K="$OUT/languages/go/.github/workflows/ko-image.yml"
  grep -q 'name: ko-image' "$K"
  grep -q 'branches: \["trunk"\]' "$K"          # caller's --default-branch propagated
  grep -q 'ko build --sbom=spdx' "$K"
  grep -q 'cosign sign --yes' "$K"
  grep -q 'ko_decision' "$K"                    # path-conditional on .ko.yaml
  # GHCR repo name is lowercased before ko push (a mixed-case owner would break
  # the publish otherwise) — lock the fix in.
  grep -q "tr '\[:upper:\]' '\[:lower:\]'" "$K"
  run ! grep -qE '\{\{[A-Z_][A-Z0-9_]*\}\}' "$K"
}

@test "render: real ko-base-digest-refresh.yml.tmpl renders clean (#876)" {
  run zsh "$SCRIPT" --templates "$REAL_TEMPLATES" --out "$OUT" \
    --project-name svc --project-slug o/svc --project-key o_svc --org-key o \
    --languages "go" --default-branch trunk \
    languages/go/.github/workflows/ko-base-digest-refresh.yml.tmpl
  [ "$status" -eq 0 ]
  K="$OUT/languages/go/.github/workflows/ko-base-digest-refresh.yml"
  grep -q 'name: ko-base-digest-refresh' "$K"
  grep -q 'schedule:' "$K"                          # scheduled, not PR-triggered
  grep -q 'defaultBaseImage:' "$K"                  # reads the .ko.yaml pin
  grep -q 'imagetools inspect' "$K"                 # resolves the current digest
  grep -q -- '--base "trunk"' "$K"                   # caller's --default-branch propagated
  run ! grep -qE '\{\{[A-Z_][A-Z0-9_]*\}\}' "$K"
}

@test "render: real pre-commit template for a go repo keeps golangci-lint and no coverage-floor-go hook (#875, #2122)" {
  run zsh "$SCRIPT" --templates "$REAL_TEMPLATES" --out "$OUT" \
    --languages "go" common/.pre-commit-config.yaml.tmpl
  [ "$status" -eq 0 ]
  P="$OUT/common/.pre-commit-config.yaml"
  grep -q 'id: golangci-lint' "$P"
  # the floor moved into the gate's test stage, which hooks/pre-push runs (#2122)
  run ! grep -q 'coverage-floor-go' "$P"
  run ! grep -qiE 'taskfile|task test' "$P"
  run ! grep -q 'coverage-floor-swift' "$P"     # other languages' hooks stripped
  run ! grep -qE '\{\{[A-Z_][A-Z0-9_]*\}\}' "$P"
}

@test "render: real pre-commit template for a non-plugin java repo drops the CLAUDE-PLUGIN hooks" {
  run zsh "$SCRIPT" --templates "$REAL_TEMPLATES" --out "$OUT" \
    --languages "java" common/.pre-commit-config.yaml.tmpl
  [ "$status" -eq 0 ]
  P="$OUT/common/.pre-commit-config.yaml"
  run ! grep -q 'CLAUDE-PLUGIN' "$P"
  grep -q 'JAVA-START' "$P"
}

@test "render: --approver-lang substitutes {{APPROVER_LANG}} (#241)" {
  echo 'skill: /development-{{APPROVER_LANG}}:approve agent: {{APPROVER_LANG}}-approver' > "$T/f.tmpl"
  run zsh "$SCRIPT" --templates "$T" --out "$OUT" --approver-lang python f.tmpl
  [ "$status" -eq 0 ]
  [ "$(cat "$OUT/f")" = "skill: /development-python:approve agent: python-approver" ]
}

@test "render: real approver-policy core + overlay render clean for all three languages (#241)" {
  for lang in python java swift; do
    rm -rf "$OUT"; mkdir -p "$OUT"
    run zsh "$SCRIPT" --templates "$REAL_TEMPLATES" --out "$OUT" --approver-lang "$lang" \
      common/approver-policy-core.md.tmpl \
      "languages/$lang/approver-policy-overlay.md.tmpl"
    [ "$status" -eq 0 ]
    CORE="$OUT/common/approver-policy-core.md"
    OVERLAY="$OUT/languages/$lang/approver-policy-overlay.md"
    grep -q "approver-policy: core" "$CORE"
    grep -q "approver-policy: overlay ($lang)" "$OVERLAY"
    grep -q "/development-$lang:approve" "$CORE"
    # the #788 live-state metadata re-verification rule must survive renders
    grep -q "live state governs" "$CORE"
    grep -q "tool failure, never a contradiction" "$CORE"
    # concatenated single-file shape: core then overlay, no leftovers
    cat "$CORE" "$OVERLAY" > "$BATS_TEST_TMPDIR/policy-$lang.md"
    run ! grep -qE '\{\{[A-Z_][A-Z0-9_]*\}\}' "$BATS_TEST_TMPDIR/policy-$lang.md"
    grep -q "suggested_agent" "$BATS_TEST_TMPDIR/policy-$lang.md"
  done
}

@test "render: real acceptance.yml spine renders a matrix leg per interface (#697)" {
  run zsh "$SCRIPT" --templates "$REAL_TEMPLATES" --out "$OUT" \
    --default-branch main --acceptance-interfaces "cli, web-ui" \
    common/.github/workflows/acceptance.yml.tmpl
  [ "$status" -eq 0 ]
  A="$OUT/common/.github/workflows/acceptance.yml"
  # matrix over the passed interfaces -> check surfaces as `acceptance (<iface>)`
  grep -q 'interface: \[cli, web-ui\]' "$A"
  grep -qE '^\s+acceptance:' "$A"
  # report contract: acceptance-report-<interface> artifact, JUnit XML
  grep -q 'name: acceptance-report-${{ matrix.interface }}' "$A"
  grep -q 'if: always()' "$A"
  grep -q 'testsuites' "$A"
  # no uppercase placeholder survives
  run ! grep -qE '\{\{[A-Z_][A-Z0-9_]*\}\}' "$A"
}

@test "render: acceptance.yml without --acceptance-interfaces fails the leftover check (#697)" {
  # No default for {{ACCEPTANCE_INTERFACES}} — omitting the flag must trip the
  # loud leftover-placeholder failure, so the workflow is never rendered with an
  # empty interface set.
  run zsh "$SCRIPT" --templates "$REAL_TEMPLATES" --out "$OUT" \
    --default-branch main \
    common/.github/workflows/acceptance.yml.tmpl
  [ "$status" -eq 1 ]
  contains "$output" "ACCEPTANCE_INTERFACES"
}

@test "render: acceptance.yml single interface renders a one-leg matrix (#697)" {
  run zsh "$SCRIPT" --templates "$REAL_TEMPLATES" --out "$OUT" \
    --default-branch main --acceptance-interfaces "cli" \
    common/.github/workflows/acceptance.yml.tmpl
  [ "$status" -eq 0 ]
  grep -q 'interface: \[cli\]' "$OUT/common/.github/workflows/acceptance.yml"
}

@test "render: acceptance.yml wires the cli exercise into the spine (#698)" {
  run zsh "$SCRIPT" --templates "$REAL_TEMPLATES" --out "$OUT" \
    --default-branch main --python-version 3.13 --acceptance-interfaces "cli" \
    common/.github/workflows/acceptance.yml.tmpl
  [ "$status" -eq 0 ]
  A="$OUT/common/.github/workflows/acceptance.yml"
  # cli leg installs the package and runs pytest -> JUnit into acceptance-report/
  grep -q "if: matrix.interface == 'cli'" "$A"
  grep -q 'python-version: "3.13"' "$A"
  grep -q 'pytest tests/acceptance/cli/' "$A"
  grep -q -- '--junitxml="acceptance-report/acceptance-cli.xml"' "$A"
  run ! grep -qE '\{\{[A-Z_][A-Z0-9_]*\}\}' "$A"
}

@test "render: cli acceptance smoke test substitutes the entry point (#698)" {
  run zsh "$SCRIPT" --templates "$REAL_TEMPLATES" --out "$OUT" \
    --cli-entry-point "aido" \
    languages/python/tests/acceptance/cli/test_smoke.py.tmpl
  [ "$status" -eq 0 ]
  S="$OUT/languages/python/tests/acceptance/cli/test_smoke.py"
  grep -q 'ENTRY_POINT = "aido"' "$S"
  run ! grep -qE '\{\{[A-Z_][A-Z0-9_]*\}\}' "$S"
  # valid Python
  python3 -m py_compile "$S"
}

@test "render: cli smoke test without --cli-entry-point fails the leftover check (#698)" {
  run zsh "$SCRIPT" --templates "$REAL_TEMPLATES" --out "$OUT" \
    languages/python/tests/acceptance/cli/test_smoke.py.tmpl
  [ "$status" -eq 1 ]
  contains "$output" "CLI_ENTRY_POINT"
}

@test "render: --vite-config-file substitutes each of the four Vite config names (#1967)" {
  local name
  printf 'import viteConfig from "./{{VITE_CONFIG_FILE}}";\n' > "$T/v.ts"
  for name in vite.config.ts vite.config.mts vite.config.js vite.config.mjs; do
    run zsh "$SCRIPT" --templates "$T" --out "$OUT/$name" --vite-config-file "$name" v.ts
    [ "$status" -eq 0 ] || { echo "$name: $output"; false; }
    [ "$(cat "$OUT/$name/v.ts")" = "import viteConfig from \"./$name\";" ]
  done
}

@test "render: --vite-config-file refuses any other name with usage (exit 2) (#1967)" {
  local bad
  printf 'import viteConfig from "./{{VITE_CONFIG_FILE}}";\n' > "$T/v.ts"
  for bad in vite.config vite.config.tsx vite.config.cts ./vite.config.ts my.vite.config.ts ""; do
    run zsh "$SCRIPT" --templates "$T" --out "$OUT" --vite-config-file "$bad" v.ts
    [ "$status" -eq 2 ] || { echo "'$bad' -> $status: $output"; false; }
    contains "$output" "--vite-config-file must be vite.config.ts | .mts | .js | .mjs"
    [ ! -e "$OUT/v.ts" ]
  done
}

@test "render: a React vitest variant without --vite-config-file fails the leftover check (#1967)" {
  run zsh "$SCRIPT" --templates "$REAL_TEMPLATES" --out "$OUT" \
    languages/javascript/react/vitest.config.ts
  [ "$status" -eq 1 ]
  contains "$output" "VITE_CONFIG_FILE"
}

@test "render: static file without placeholders or blocks passes through unchanged" {
  printf 'plain: file\nno: templating\n' > "$T/static.yml"
  run zsh "$SCRIPT" --templates "$T" --out "$OUT" static.yml
  [ "$status" -eq 0 ]
  diff "$T/static.yml" "$OUT/static.yml"
}

# --- #766 docs machinery: markdown markers, SURFACE_* tags, PAGES_URL ---------

@test "render: #766 markdown HTML-comment block is stripped when its tag does not apply" {
  printf '# T\n\n<!-- --- SURFACE_REST-START --- -->\n- [REST](use-the-rest-api.md)\n<!-- --- SURFACE_REST-END --- -->\nafter\n' > "$T/m.md.tmpl"
  run zsh "$SCRIPT" --templates "$T" --out "$OUT" m.md.tmpl
  [ "$status" -eq 0 ]
  run ! grep -q "SURFACE_REST" "$OUT/m.md"
  run ! grep -q "use-the-rest-api" "$OUT/m.md"
  grep -q "after" "$OUT/m.md"
}

@test "render: #766 markdown HTML-comment block is kept (markers retained) when its tag applies" {
  printf '<!-- --- SURFACE_CLI-START --- -->\n- [CLI](use-the-cli.md)\n<!-- --- SURFACE_CLI-END --- -->\n' > "$T/m.md.tmpl"
  run zsh "$SCRIPT" --templates "$T" --out "$OUT" --acceptance-interfaces "cli" m.md.tmpl
  [ "$status" -eq 0 ]
  grep -q "use-the-cli.md" "$OUT/m.md"
  grep -q "SURFACE_CLI-START" "$OUT/m.md"
}

@test "render: #766 SURFACE tags follow --acceptance-interfaces (kept + stripped in one file)" {
  cat > "$T/nav.yml.tmpl" <<'TMPL'
nav:
# --- SURFACE_CLI-START ---
  - cli: how-to/use-the-cli.md
# --- SURFACE_CLI-END ---
# --- SURFACE_REST-START ---
  - rest: how-to/use-the-rest-api.md
# --- SURFACE_REST-END ---
# --- SURFACE_WEB_UI-START ---
  - web: how-to/use-the-web-ui.md
# --- SURFACE_WEB_UI-END ---
TMPL
  run zsh "$SCRIPT" --templates "$T" --out "$OUT" --acceptance-interfaces "cli, web-ui" nav.yml.tmpl
  [ "$status" -eq 0 ]
  grep -q "use-the-cli.md" "$OUT/nav.yml"
  grep -q "use-the-web-ui.md" "$OUT/nav.yml"
  run ! grep -q "use-the-rest-api.md" "$OUT/nav.yml"
}

@test "render: #766 no --acceptance-interfaces -> every SURFACE block is stripped" {
  printf '# --- SURFACE_CLI-START ---\nx\n# --- SURFACE_CLI-END ---\n# --- SURFACE_GRPC-START ---\ny\n# --- SURFACE_GRPC-END ---\nkeep\n' > "$T/s.tmpl"
  run zsh "$SCRIPT" --templates "$T" --out "$OUT" s.tmpl
  [ "$status" -eq 0 ]
  run ! grep -qE '^(x|y)$' "$OUT/s"
  grep -q "keep" "$OUT/s"
}

@test "render: #766 PAGES_URL derives from --project-slug" {
  printf 'site_url: {{PAGES_URL}}\n' > "$T/mk.yml.tmpl"
  run zsh "$SCRIPT" --templates "$T" --out "$OUT" --project-slug "owner/some-repo" mk.yml.tmpl
  [ "$status" -eq 0 ]
  [ "$(cat "$OUT/mk.yml")" = "site_url: https://owner.github.io/some-repo/" ]
}

@test "render: #766 PAGES_URL without --project-slug survives to the leftover check" {
  printf 'site_url: {{PAGES_URL}}\n' > "$T/mk.yml.tmpl"
  run zsh "$SCRIPT" --templates "$T" --out "$OUT" mk.yml.tmpl
  [ "$status" -eq 1 ]
  contains "$output" "PAGES_URL"
}
