#!/usr/bin/env bats
#
# Behavioral tests for the language detection in detect-stack.sh and
# verify-python-state.sh.
#
# Python regression net for #271: a no-match `requires-python` grep used to trip
# `set -euo pipefail` and abort before the 3.12 fallback, so any Python project
# without a `requires-python` pin crashed detection.
#
# Java detection + the nested `language_meta` block were added in #305 (first
# slice of the #296 Java/Gradle epic). The Python assertions read the migrated
# `.language_meta.python.*` paths (formerly the flat `.python_version` key).

# `run !` is the family's negative-assertion form (tests/no-inert-negative-
# assertions.bats, #829) — a bare `! cmd` is inert here. Flags on `run` need
# this declaration, or bats emits BW02 for every one of them.
bats_require_minimum_version 1.5.0

load marker-find-stub
load assertions

setup() {
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  DETECT="$REPO_ROOT/development/skills/bootstrap/scripts/detect-stack.sh"
  VERIFY="$REPO_ROOT/development/skills/maintenance/scripts/verify-python-state.sh"
  WORK="$BATS_TEST_TMPDIR/repo"
  mkdir -p "$WORK"
  cd "$WORK"
  git init -q
}

@test "detect-stack: pyproject WITHOUT requires-python -> exit 0, python 3.12 fallback" {
  printf '[project]\nname = "x"\nversion = "0.1.0"\n' > pyproject.toml
  out=$(bash "$DETECT" 2>/dev/null); rc=$?
  [ "$rc" -eq 0 ]
  [ "$(jq -r .language_meta.python.version <<<"$out")" = "3.12" ]
  [ "$(jq -r .language_meta.python.version_source <<<"$out")" = "default" ]
  [ "$(jq -r '.languages | index("python")' <<<"$out")" != "null" ]
}

@test "detect-stack: pyproject WITH requires-python -> parsed version" {
  printf '[project]\nname = "x"\nversion = "0.1.0"\nrequires-python = ">=3.13"\n' > pyproject.toml
  out=$(bash "$DETECT" 2>/dev/null); rc=$?
  [ "$rc" -eq 0 ]
  [ "$(jq -r .language_meta.python.version <<<"$out")" = "3.13" ]
  [ "$(jq -r .language_meta.python.version_source <<<"$out")" = "parsed" ]
}

@test "detect-stack: pyproject WITH pytest-cov -> language_meta.python.has_cov true" {
  printf '[project]\nname = "x"\nversion = "0.1.0"\n[project.optional-dependencies]\ndev = ["pytest-cov>=5"]\n' > pyproject.toml
  out=$(bash "$DETECT" 2>/dev/null); rc=$?
  [ "$rc" -eq 0 ]
  [ "$(jq -r .language_meta.python.has_cov <<<"$out")" = "true" ]
}

# Stub interpreters for EVERY candidate name detect-stack tries (#2313), in a
# directory put first on PATH, so no host Python — macOS's /usr/bin/python3, or
# a runner's /usr/bin/python3.12 — is ever the one chosen. The names in $@ get
# tomllib; every other candidate fails `import tomllib`. A tomllib stub answers
# the two probe programs by their text, no real TOML parsing: the
# requires-python one prints 3.13, the pytest-cov one exits 0. Each program run
# is logged as the stub's name in $BATS_TEST_TMPDIR/py-runs.
python_stubs() {
  PY_STUBS="$BATS_TEST_TMPDIR/py-stubs"
  mkdir -p "$PY_STUBS"
  : > "$BATS_TEST_TMPDIR/py-runs"
  local cand capable
  for cand in python3.14 python3.13 python3.12 python3.11 python3; do
    capable=0
    case " $* " in *" $cand "*) capable=1 ;; esac
    cat > "$PY_STUBS/$cand" <<EOF
#!/bin/sh
if [ "\$1" = "-c" ]; then exit \$(( 1 - $capable )); fi
echo "$cand" >> "$BATS_TEST_TMPDIR/py-runs"
[ $capable -eq 1 ] || exit 1
prog="\$(cat)"
case "\$prog" in
  *requires-python*) echo 3.13 ;;
  *pytest-cov*) exit 0 ;;
esac
EOF
    chmod +x "$PY_STUBS/$cand"
  done
}

@test "detect-stack: #2313 python3 without tomllib, a versioned python3.N with it -> both probes use python3.N" {
  printf '[project]\nname = "x"\nversion = "0.1.0"\nrequires-python = ">=3.13"\n[project.optional-dependencies]\ndev = ["pytest-cov>=5"]\n' > pyproject.toml
  # 3.11 has tomllib too: the EARLIER candidate wins
  python_stubs python3.12 python3.11
  out=$(PATH="$PY_STUBS:$PATH" bash "$DETECT" 2>/dev/null); rc=$?
  [ "$rc" -eq 0 ]
  [ "$(jq -r .language_meta.python.has_cov <<<"$out")" = "true" ]
  [ "$(jq -r .language_meta.python.version <<<"$out")" = "3.13" ]
  [ "$(jq -r .language_meta.python.version_source <<<"$out")" = "parsed" ]
  # both programs ran under the one chosen interpreter, and nothing else ran one
  [ "$(cat "$BATS_TEST_TMPDIR/py-runs")" = "$(printf '%s\n' python3.12 python3.12)" ]
}

@test "detect-stack: #2313 each candidate, the only one with tomllib, runs both probes" {
  printf '[project]\nname = "x"\nversion = "0.1.0"\n[project.optional-dependencies]\ndev = ["pytest-cov>=5"]\n' > pyproject.toml
  for cand in python3.14 python3.13 python3.12 python3.11 python3; do
    python_stubs "$cand"
    PATH="$PY_STUBS:$PATH" bash "$DETECT" >/dev/null 2>&1
    [ "$(cat "$BATS_TEST_TMPDIR/py-runs")" = "$(printf '%s\n' "$cand" "$cand")" ]
  done
}

@test "detect-stack: #2313 no candidate has tomllib -> grep version, has_cov only from requirements*.txt" {
  printf '[project]\nname = "x"\nversion = "0.1.0"\nrequires-python = ">=3.11"\n[project.optional-dependencies]\ndev = ["pytest-cov>=5"]\n' > pyproject.toml
  python_stubs
  out=$(PATH="$PY_STUBS:$PATH" bash "$DETECT" 2>/dev/null); rc=$?
  [ "$rc" -eq 0 ]
  # the grep fallback: 3.11, not the tomllib stub's 3.13
  [ "$(jq -r .language_meta.python.version <<<"$out")" = "3.11" ]
  [ "$(jq -r .language_meta.python.version_source <<<"$out")" = "parsed" ]
  # the pyproject dev extra is not read without tomllib…
  [ "$(jq -r .language_meta.python.has_cov <<<"$out")" = "false" ]
  # …no stub ran a program…
  [ ! -s "$BATS_TEST_TMPDIR/py-runs" ]
  # …and requirements*.txt still counts
  printf 'pytest-cov>=5\n' > requirements-dev.txt
  out=$(PATH="$PY_STUBS:$PATH" bash "$DETECT" 2>/dev/null); rc=$?
  [ "$rc" -eq 0 ]
  [ "$(jq -r .language_meta.python.has_cov <<<"$out")" = "true" ]
}

@test "detect-stack: no pyproject -> exit 0, python not detected" {
  out=$(bash "$DETECT" 2>/dev/null); rc=$?
  [ "$rc" -eq 0 ]
  [ "$(jq -r '.languages | index("python")' <<<"$out")" = "null" ]
  # No Python -> no python entry in language_meta.
  [ "$(jq -r '.language_meta.python // "absent"' <<<"$out")" = "absent" ]
}

# --- Java / Gradle detection (#305) -----------------------------------------

@test "detect-stack: gradle groovy toolchain + jacoco -> java 21, gradle, has_cov" {
  printf 'plugins {\n  id "java"\n  id "jacoco"\n}\njava {\n  toolchain {\n    languageVersion = JavaLanguageVersion.of(21)\n  }\n}\n' > build.gradle
  printf "rootProject.name = 'x'\n" > settings.gradle
  out=$(bash "$DETECT" 2>/dev/null); rc=$?
  [ "$rc" -eq 0 ]
  [ "$(jq -r '.languages | index("java")' <<<"$out")" != "null" ]
  [ "$(jq -r .language_meta.java.version <<<"$out")" = "21" ]
  [ "$(jq -r .language_meta.java.version_source <<<"$out")" = "parsed" ]
  [ "$(jq -r .language_meta.java.build_system <<<"$out")" = "gradle" ]
  [ "$(jq -r .language_meta.java.gradle_dsl <<<"$out")" = "groovy" ]
  [ "$(jq -r .language_meta.java.has_cov <<<"$out")" = "true" ]
}

@test "detect-stack: gradle kts sourceCompatibility VERSION_17, no jacoco" {
  printf 'plugins {\n  java\n}\njava {\n  sourceCompatibility = JavaVersion.VERSION_17\n}\n' > build.gradle.kts
  out=$(bash "$DETECT" 2>/dev/null); rc=$?
  [ "$rc" -eq 0 ]
  [ "$(jq -r .language_meta.java.version <<<"$out")" = "17" ]
  [ "$(jq -r .language_meta.java.version_source <<<"$out")" = "parsed" ]
  [ "$(jq -r .language_meta.java.build_system <<<"$out")" = "gradle" ]
  [ "$(jq -r .language_meta.java.gradle_dsl <<<"$out")" = "kotlin" ]
  [ "$(jq -r .language_meta.java.has_cov <<<"$out")" = "false" ]
}

# --- #343 Gradle DSL policy: Kotlin DSL only, Groovy needs conversion --------

@test "detect-stack: #343 Groovy build.gradle only -> gradle_dsl groovy (needs conversion)" {
  printf 'plugins { id "java" }\n' > build.gradle
  out=$(bash "$DETECT" 2>/dev/null); rc=$?
  [ "$rc" -eq 0 ]
  [ "$(jq -r .language_meta.java.build_system <<<"$out")" = "gradle" ]
  [ "$(jq -r .language_meta.java.gradle_dsl <<<"$out")" = "groovy" ]
}

@test "detect-stack: #343 build.gradle.kts -> gradle_dsl kotlin (blessed)" {
  printf 'plugins { java }\n' > build.gradle.kts
  out=$(bash "$DETECT" 2>/dev/null)
  [ "$(jq -r .language_meta.java.gradle_dsl <<<"$out")" = "kotlin" ]
}

@test "detect-stack: #343 both DSLs present -> kotlin wins (the one we maintain)" {
  printf 'plugins { id "java" }\n' > build.gradle
  printf 'plugins { java }\n' > build.gradle.kts
  out=$(bash "$DETECT" 2>/dev/null)
  [ "$(jq -r .language_meta.java.gradle_dsl <<<"$out")" = "kotlin" ]
}

@test "detect-stack: #343 settings.gradle.kts only -> gradle_dsl kotlin" {
  printf 'rootProject.name = "x"\n' > settings.gradle.kts
  out=$(bash "$DETECT" 2>/dev/null)
  [ "$(jq -r .language_meta.java.build_system <<<"$out")" = "gradle" ]
  [ "$(jq -r .language_meta.java.gradle_dsl <<<"$out")" = "kotlin" ]
}

@test "detect-stack: gradle without any version marker -> default LTS 21, source=default" {
  printf 'plugins {\n  java\n}\n' > build.gradle.kts
  out=$(bash "$DETECT" 2>/dev/null); rc=$?
  [ "$rc" -eq 0 ]
  [ "$(jq -r .language_meta.java.version <<<"$out")" = "21" ]
  [ "$(jq -r .language_meta.java.version_source <<<"$out")" = "default" ]
}

@test "detect-stack: maven pom -> build_system maven, jacoco-maven-plugin detected" {
  printf '<project><properties><maven.compiler.release>21</maven.compiler.release></properties><build><plugins><plugin><artifactId>jacoco-maven-plugin</artifactId></plugin></plugins></build></project>\n' > pom.xml
  out=$(bash "$DETECT" 2>/dev/null); rc=$?
  [ "$rc" -eq 0 ]
  [ "$(jq -r '.languages | index("java")' <<<"$out")" != "null" ]
  [ "$(jq -r .language_meta.java.version <<<"$out")" = "21" ]
  [ "$(jq -r .language_meta.java.build_system <<<"$out")" = "maven" ]
  # #343: Maven has no Gradle DSL — gradle_dsl is empty (consumers reject Maven).
  [ "$(jq -r .language_meta.java.gradle_dsl <<<"$out")" = "" ]
  [ "$(jq -r .language_meta.java.has_cov <<<"$out")" = "true" ]
}

@test "detect-stack: gradle wins when both gradle and maven markers present" {
  printf 'plugins { java }\n' > build.gradle.kts
  printf '<project></project>\n' > pom.xml
  out=$(bash "$DETECT" 2>/dev/null); rc=$?
  [ "$rc" -eq 0 ]
  [ "$(jq -r .language_meta.java.build_system <<<"$out")" = "gradle" ]
  [ "$(jq -r .language_meta.java.gradle_dsl <<<"$out")" = "kotlin" ]
}

@test "detect-stack: python + java coexist in language_meta" {
  printf '[project]\nname = "x"\nversion = "0.1.0"\nrequires-python = ">=3.13"\n' > pyproject.toml
  printf 'plugins { java }\n' > build.gradle.kts
  out=$(bash "$DETECT" 2>/dev/null); rc=$?
  [ "$rc" -eq 0 ]
  [ "$(jq -r .language_meta.python.version <<<"$out")" = "3.13" ]
  [ "$(jq -r .language_meta.java.version <<<"$out")" = "21" ]
}

# --- Swift detection (#297 Slice A) -----------------------------------------

@test "detect-stack: SwiftPM Package.swift tools-version + testTarget -> swiftpm, parsed, has_cov" {
  printf '// swift-tools-version:6.0\nimport PackageDescription\nlet package = Package(\n  name: "X",\n  targets: [\n    .target(name: "X"),\n    .testTarget(name: "XTests", dependencies: ["X"]),\n  ]\n)\n' > Package.swift
  out=$(bash "$DETECT" 2>/dev/null); rc=$?
  [ "$rc" -eq 0 ]
  [ "$(jq -r '.languages | index("swift")' <<<"$out")" != "null" ]
  [ "$(jq -r .language_meta.swift.version <<<"$out")" = "6.0" ]
  [ "$(jq -r .language_meta.swift.version_source <<<"$out")" = "parsed" ]
  [ "$(jq -r .language_meta.swift.build_system <<<"$out")" = "swiftpm" ]
  [ "$(jq -r .language_meta.swift.has_cov <<<"$out")" = "true" ]
}

@test "detect-stack: Xcode project SWIFT_VERSION -> xcode build_system, parsed version, no tests -> has_cov false" {
  mkdir -p App.xcodeproj
  printf '\t\t\t\tSWIFT_VERSION = 5.0;\n' > App.xcodeproj/project.pbxproj
  out=$(bash "$DETECT" 2>/dev/null); rc=$?
  [ "$rc" -eq 0 ]
  [ "$(jq -r '.languages | index("swift")' <<<"$out")" != "null" ]
  [ "$(jq -r .language_meta.swift.build_system <<<"$out")" = "xcode" ]
  [ "$(jq -r .language_meta.swift.version <<<"$out")" = "5.0" ]
  [ "$(jq -r .language_meta.swift.version_source <<<"$out")" = "parsed" ]
  [ "$(jq -r .language_meta.swift.has_cov <<<"$out")" = "false" ]
}

@test "detect-stack: Swift both Package.swift and .xcodeproj -> xcode wins (the app is the product)" {
  printf '// swift-tools-version:5.9\n' > Package.swift
  mkdir -p App.xcodeproj
  printf '\t\t\t\tSWIFT_VERSION = 6.0;\n' > App.xcodeproj/project.pbxproj
  out=$(bash "$DETECT" 2>/dev/null)
  [ "$(jq -r .language_meta.swift.build_system <<<"$out")" = "xcode" ]
  # version: first match wins = Package.swift tools-version (5.9)
  [ "$(jq -r .language_meta.swift.version <<<"$out")" = "5.9" ]
}

@test "detect-stack: SwiftPM no tools-version pin -> default 6.0, source=default" {
  printf 'import PackageDescription\nlet package = Package(name: "X")\n' > Package.swift
  out=$(bash "$DETECT" 2>/dev/null); rc=$?
  [ "$rc" -eq 0 ]
  [ "$(jq -r .language_meta.swift.version <<<"$out")" = "6.0" ]
  [ "$(jq -r .language_meta.swift.version_source <<<"$out")" = "default" ]
  [ "$(jq -r .language_meta.swift.build_system <<<"$out")" = "swiftpm" ]
}

@test "detect-stack: Swift .swift-version pin + Tests/ dir -> parsed version, has_cov true" {
  printf 'import PackageDescription\n' > Package.swift
  printf '5.10\n' > .swift-version
  mkdir -p Tests
  out=$(bash "$DETECT" 2>/dev/null); rc=$?
  [ "$rc" -eq 0 ]
  [ "$(jq -r .language_meta.swift.version <<<"$out")" = "5.10" ]
  [ "$(jq -r .language_meta.swift.version_source <<<"$out")" = "parsed" ]
  [ "$(jq -r .language_meta.swift.has_cov <<<"$out")" = "true" ]
}

@test "detect-stack: no Swift markers -> swift not detected, no language_meta.swift" {
  printf '[project]\nname = "x"\nversion = "0.1.0"\n' > pyproject.toml
  out=$(bash "$DETECT" 2>/dev/null); rc=$?
  [ "$rc" -eq 0 ]
  [ "$(jq -r '.languages | index("swift")' <<<"$out")" = "null" ]
  [ "$(jq -r '.language_meta.swift // "absent"' <<<"$out")" = "absent" ]
}

# --- Go detection (#870, slice A of #868) -------------------------------------

@test "detect-stack: #870 root go.mod with module+go+toolchain -> go token, parsed meta" {
  printf 'module github.com/acme/tenant-management\n\ngo 1.25\n\ntoolchain go1.25.1\n' > go.mod
  out=$(bash "$DETECT" 2>/dev/null); rc=$?
  [ "$rc" -eq 0 ]
  [ "$(jq -r '.languages | index("go")' <<<"$out")" != "null" ]
  [ "$(jq -r .language_meta.go.version <<<"$out")" = "1.25" ]
  [ "$(jq -r .language_meta.go.version_source <<<"$out")" = "parsed" ]
  [ "$(jq -r .language_meta.go.toolchain <<<"$out")" = "go1.25.1" ]
  [ "$(jq -r .language_meta.go.module <<<"$out")" = "github.com/acme/tenant-management" ]
}

@test "detect-stack: #870 no go.mod -> go not detected, no language_meta.go, others unaffected" {
  printf '[project]\nname = "x"\nversion = "0.1.0"\n' > pyproject.toml
  out=$(bash "$DETECT" 2>/dev/null); rc=$?
  [ "$rc" -eq 0 ]
  [ "$(jq -r '.languages | index("go")' <<<"$out")" = "null" ]
  [ "$(jq -r '.language_meta.go // "absent"' <<<"$out")" = "absent" ]
  [ "$(jq -r '.languages | index("python")' <<<"$out")" != "null" ]
}

@test "detect-stack: #870 go.mod without toolchain directive -> toolchain empty" {
  printf 'module example.com/svc\n\ngo 1.24\n' > go.mod
  out=$(bash "$DETECT" 2>/dev/null); rc=$?
  [ "$rc" -eq 0 ]
  [ "$(jq -r .language_meta.go.version <<<"$out")" = "1.24" ]
  [ "$(jq -r .language_meta.go.version_source <<<"$out")" = "parsed" ]
  [ "$(jq -r .language_meta.go.toolchain <<<"$out")" = "" ]
}

@test "detect-stack: #870 malformed go.mod (no module directive) -> no crash, no false go token" {
  printf 'this is not a valid go.mod at all\n' > go.mod
  out=$(bash "$DETECT" 2>/dev/null); rc=$?
  [ "$rc" -eq 0 ]
  [ "$(jq -r '.languages | index("go")' <<<"$out")" = "null" ]
  [ "$(jq -r '.language_meta.go // "absent"' <<<"$out")" = "absent" ]
}

@test "detect-stack: #870 go.mod with module but no go directive -> default version 1.26" {
  printf 'module example.com/minimal\n' > go.mod
  out=$(bash "$DETECT" 2>/dev/null); rc=$?
  [ "$rc" -eq 0 ]
  [ "$(jq -r '.languages | index("go")' <<<"$out")" != "null" ]
  [ "$(jq -r .language_meta.go.version <<<"$out")" = "1.26" ]
  [ "$(jq -r .language_meta.go.version_source <<<"$out")" = "default" ]
}

@test "detect-stack: #870 three-part go directive (go 1.24.5) -> version 1.24, toolchain synthesized" {
  printf 'module example.com/modern\n\ngo 1.24.5\n' > go.mod
  out=$(bash "$DETECT" 2>/dev/null); rc=$?
  [ "$rc" -eq 0 ]
  # Modern `go mod tidy` writes three-part directives; the contract emits
  # major.minor. With no toolchain directive, the go directive IS the
  # effective toolchain pin (Go module spec) -> synthesized go1.24.5.
  [ "$(jq -r .language_meta.go.version <<<"$out")" = "1.24" ]
  [ "$(jq -r .language_meta.go.version_source <<<"$out")" = "parsed" ]
  [ "$(jq -r .language_meta.go.toolchain <<<"$out")" = "go1.24.5" ]
}

@test "detect-stack: #870 explicit toolchain + three-part go directive -> explicit wins, no synthesis clobber" {
  printf 'module example.com/both\n\ngo 1.24.5\n\ntoolchain go1.25.1\n' > go.mod
  out=$(bash "$DETECT" 2>/dev/null); rc=$?
  [ "$rc" -eq 0 ]
  # The -z guard is load-bearing: an explicit toolchain directive must never
  # be overwritten by the value synthesized from the go directive.
  [ "$(jq -r .language_meta.go.toolchain <<<"$out")" = "go1.25.1" ]
  [ "$(jq -r .language_meta.go.version <<<"$out")" = "1.24" ]
}

@test "detect-stack: #870 quoted module path -> quotes stripped from module" {
  printf 'module "github.com/acme/quoted"\n\ngo 1.25\n' > go.mod
  out=$(bash "$DETECT" 2>/dev/null); rc=$?
  [ "$rc" -eq 0 ]
  # go.mod's lexer permits quoted directive arguments; the value must not
  # keep the quotes.
  [ "$(jq -r .language_meta.go.module <<<"$out")" = "github.com/acme/quoted" ]
}

@test "detect-stack: #870 CRLF go.mod -> no carriage returns leak into values" {
  printf 'module example.com/crlf\r\n\r\ngo 1.24\r\ntoolchain go1.24.5\r\n' > go.mod
  out=$(bash "$DETECT" 2>/dev/null); rc=$?
  [ "$rc" -eq 0 ]
  jq -e . <<<"$out" >/dev/null
  [ "$(jq -r .language_meta.go.module <<<"$out")" = "example.com/crlf" ]
  [ "$(jq -r .language_meta.go.toolchain <<<"$out")" = "go1.24.5" ]
  [ "$(jq -r .language_meta.go.version <<<"$out")" = "1.24" ]
}

@test "detect-stack: #870 go + python coexist -> valid JSON, both language_meta entries" {
  printf 'module example.com/poly\n\ngo 1.25\n' > go.mod
  printf '[project]\nname = "x"\nversion = "0.1.0"\nrequires-python = ">=3.13"\n' > pyproject.toml
  out=$(bash "$DETECT" 2>/dev/null); rc=$?
  [ "$rc" -eq 0 ]
  # The go entry is the last comma-joined language_meta branch — a broken
  # separator only shows up in a polyglot repo (cf. the python+java test).
  jq -e . <<<"$out" >/dev/null
  [ "$(jq -r .language_meta.go.version <<<"$out")" = "1.25" ]
  [ "$(jq -r .language_meta.go.module <<<"$out")" = "example.com/poly" ]
  [ "$(jq -r .language_meta.python.version <<<"$out")" = "3.13" ]
}

@test "detect-stack: #870 nested-only go.mod (no root) -> go not detected (root-manifest rule)" {
  mkdir -p examples/demo
  printf 'module example.com/demo\n\ngo 1.25\n' > examples/demo/go.mod
  out=$(bash "$DETECT" 2>/dev/null); rc=$?
  [ "$rc" -eq 0 ]
  [ "$(jq -r '.languages | index("go")' <<<"$out")" = "null" ]
}

# --- #406 missing_artifacts: gap-fill detection that drift can't see ----------

@test "detect-stack: #406 missing_artifacts flags every-repo templates that are absent" {
  printf 'plugins { java }\n' > build.gradle.kts
  out=$(bash "$DETECT" 2>/dev/null); rc=$?
  [ "$rc" -eq 0 ]
  # template-drift-watch is an every-repo template -> a bare repo is missing it.
  [ "$(jq -r '.missing_artifacts | index(".github/workflows/template-drift-watch.yml")' <<<"$out")" != "null" ]
  # the Go gate's shared checkers (#2640) are no gap on a non-Go repo
  [ "$(jq -r '.missing_artifacts | index("scripts/check-docs.zsh")' <<<"$out")" = "null" ]
}

@test "detect-stack: #2640 the Go gate's shared checkers are a gap on a Go repo" {
  printf 'module example.com/svc\n\ngo 1.25\n' > go.mod
  printf 'package main\n\nfunc main() {}\n' > main.go
  out=$(bash "$DETECT" 2>/dev/null)
  [ "$(jq -r '.missing_artifacts | index("scripts/check-docs.zsh")' <<<"$out")" != "null" ]
}

# --- #1330 ops majors: gap-fill installs the NEWEST only ---------------------
#
# templates/common/ now carries TWO ops majors, and collect_from walks the whole
# tree — so without the hold-out a State-D gap-fill would render the FROZEN v1
# into a repo that never served it, beside payloads emitting RFC 9457 problem
# details, and contracts-semver would then refuse to let it be deleted.
# SKILL.md §3i states the rule ("Install v2, not v1"); this pins the mechanism.

@test "detect-stack: #1330 the frozen ops v1 major is never a gap-fill candidate" {
  printf 'plugins { java }\n' > build.gradle.kts
  _openapi_surface
  out=$(bash "$DETECT" 2>/dev/null); rc=$?
  [ "$rc" -eq 0 ]
  # The newest ops major IS an expected gap on a repo that has no ops surface...
  [ "$(jq -r '.missing_artifacts | index("contracts/ops/v2/openapi.yaml")' <<<"$out")" != "null" ]
  # ...and every older major is held out, so blind rendering can't install it.
  [ "$(jq -r '.missing_artifacts | index("contracts/ops/v1/openapi.yaml")' <<<"$out")" = "null" ]
}

@test "detect-stack: #1330 an EXISTING ops v1 is still reported present, not erased" {
  printf 'plugins { java }\n' > build.gradle.kts
  _openapi_surface
  mkdir -p contracts/ops/v1
  printf 'openapi: 3.1.0\n' > contracts/ops/v1/openapi.yaml
  out=$(bash "$DETECT" 2>/dev/null); rc=$?
  [ "$rc" -eq 0 ]
  # Held out of the GAP list, but a repo migrating from v1 must still see it in
  # existing_artifacts — the hold-out suppresses installation, never detection.
  [ "$(jq -r '.existing_artifacts["contracts/ops/v1/openapi.yaml"]' <<<"$out")" = "true" ]
  # The migration story this case is named for: a v1 repo is still told to adopt
  # the newest major. (The v1 line above cannot fail on its own — the emit loop
  # short-circuits on an existing file before it ever consults held_out — so this
  # is the assertion that carries the case.)
  [ "$(jq -r '.missing_artifacts | index("contracts/ops/v2/openapi.yaml")' <<<"$out")" != "null" ]
  [ "$(jq -r '.missing_artifacts | index("contracts/ops/v1/openapi.yaml")' <<<"$out")" = "null" ]
}

# The two cases above run against TODAY's template tree (v1 + v2), so they pass
# byte-identically against a hardcoded `held_out+=("contracts/ops/v1/…")` with the
# derivation deleted. These two run detect-stack against a SYNTHETIC templates
# tree, which is what actually pins the loop's own claim ("derived from the tree,
# never a hardcoded ban"). templates_dir resolves as $script_dir/../templates, so
# copying the script beside a fake tree is enough to redirect it.

_openapi_surface() {
  # The business contract that unlocks the contracts machinery. Since #1330 the
  # ops surface is gated on the SAME signal — it rides with contracts-lint and
  # contracts-semver, never ahead of them — so every ops gap-fill case needs one.
  # (contracts/v1/openapi.yaml is itself held out unconditionally, so adding it
  # never shows up as a gap of its own.)
  mkdir -p contracts/v1
  cat > contracts/v1/openapi.yaml <<'EOS'
openapi: 3.1.0
info:
  title: T
  version: "1.0.0"
servers:
  - url: /v1
paths: {}
EOS
}

_fake_tree() {  # $1.. = ops major dirs; "vN" -> openapi.yaml, "vN:tmpl" -> openapi.yaml.tmpl
  local root="$BATS_TEST_TMPDIR/fake" d name spec
  rm -rf "$root"
  mkdir -p "$root/scripts" "$root/templates/common"
  cp "$DETECT" "$root/scripts/detect-stack.sh"
  for d in "$@"; do
    name="${d%%:*}"
    spec="openapi.yaml"
    if [ "$d" != "$name" ]; then spec="openapi.yaml.tmpl"; fi
    mkdir -p "$root/templates/common/contracts/ops/$name"
    printf 'openapi: 3.1.0\n' > "$root/templates/common/contracts/ops/$name/$spec"
  done
  printf '%s' "$root"
}

@test "detect-stack: #1330 NO OpenAPI surface -> the whole ops trio is held out" {
  # The ops surface rides WITH the contracts machinery, never ahead of it: SKILL
  # §3i is headed "when an OpenAPI surface is detected" and renders the fragment
  # + checker inside that block, and ARCHITECTURE.md and the ops how-to agree.
  # Installing the fragment without the six contracts files would hand a repo an
  # ops CONTRACT with no Spectral lint and no oasdiff semver gate — making the
  # "a breaking change to the ops surface is a new ops major" promise unkeepable.
  # Deliberately NO _openapi_surface call here; a root Dockerfile is present so
  # the workflow's own gate cannot be what withholds it.
  printf 'plugins { java }\n' > build.gradle.kts
  printf 'FROM eclipse-temurin:21-jre\n' > Dockerfile
  out=$(bash "$DETECT" 2>/dev/null); rc=$?
  [ "$rc" -eq 0 ]
  [ "$(jq -r .has_dockerfile <<<"$out")" = "true" ]
  [ "$(jq -r '.missing_artifacts | index("contracts/ops/v2/openapi.yaml")' <<<"$out")" = "null" ]
  [ "$(jq -r '.missing_artifacts | index("scripts/check-ops-conformance.zsh")' <<<"$out")" = "null" ]
  [ "$(jq -r '.missing_artifacts | index(".github/workflows/ops-conformance.yml")' <<<"$out")" = "null" ]
  # Positive control: the machinery it rides with is withheld for the same reason,
  # so this case cannot pass merely because missing_artifacts is empty.
  [ "$(jq -r '.missing_artifacts | index(".github/workflows/contracts-lint.yml")' <<<"$out")" = "null" ]
  [ "$(jq -r '.missing_artifacts | index(".github/workflows/template-drift-watch.yml")' <<<"$out")" != "null" ]
}

@test "detect-stack: #1330 ops-conformance.yml is not a gap without a Dockerfile" {
  # Its first step is `docker build .`, so SKILL §3i renders it only when the repo
  # has a Dockerfile. State-D renders missing_artifacts BLIND, and the workflow's
  # own `paths: contracts/ops/**` trigger matches the fragment landing beside it —
  # so an ungated gap-fill fires a guaranteed-red check on the PR that installs it.
  printf 'plugins { java }\n' > build.gradle.kts
  _openapi_surface
  out=$(bash "$DETECT" 2>/dev/null); rc=$?
  [ "$rc" -eq 0 ]
  [ "$(jq -r .has_dockerfile <<<"$out")" = "false" ]
  [ "$(jq -r '.missing_artifacts | index(".github/workflows/ops-conformance.yml")' <<<"$out")" = "null" ]
  # The gate is WORKFLOW-ONLY: only the workflow needs a container to run, so the
  # fragment and the checker stay gappable. Widening it to the trio — the
  # "never one without the other" reflex this script applies to genuine pairs —
  # would silently stop offering the ops surface to Dockerfile-less repos.
  [ "$(jq -r '.missing_artifacts | index("contracts/ops/v2/openapi.yaml")' <<<"$out")" != "null" ]
  [ "$(jq -r '.missing_artifacts | index("scripts/check-ops-conformance.zsh")' <<<"$out")" != "null" ]
}

@test "detect-stack: #1330 ops-conformance.yml IS a gap once a Dockerfile exists" {
  printf 'plugins { java }\n' > build.gradle.kts
  _openapi_surface
  printf 'FROM eclipse-temurin:21-jre\n' > Dockerfile
  out=$(bash "$DETECT" 2>/dev/null); rc=$?
  [ "$rc" -eq 0 ]
  [ "$(jq -r .has_dockerfile <<<"$out")" = "true" ]
  # The positive control: without it the case above passes on a hold-out that
  # suppressed the workflow unconditionally.
  [ "$(jq -r '.missing_artifacts | index(".github/workflows/ops-conformance.yml")' <<<"$out")" != "null" ]
}

@test "detect-stack: #1330 the hold-out follows the TREE — a v3 tree gaps v3, not v2" {
  printf 'plugins { java }\n' > build.gradle.kts
  _openapi_surface
  local root; root="$(_fake_tree v2 v3)"
  out=$(bash "$root/scripts/detect-stack.sh" 2>/dev/null); rc=$?
  [ "$rc" -eq 0 ]
  # A hardcoded v1 ban would leave BOTH v2 and v3 as blind-renderable gaps —
  # two live ops majors installed into one repo, neither deletable afterwards.
  [ "$(jq -r '.missing_artifacts | index("contracts/ops/v3/openapi.yaml")' <<<"$out")" != "null" ]
  [ "$(jq -r '.missing_artifacts | index("contracts/ops/v2/openapi.yaml")' <<<"$out")" = "null" ]
}

@test "detect-stack: #1330 the derivation sees .tmpl-suffixed ops majors too" {
  # collect_from strips `.tmpl`, so a major shipped as openapi.yaml.tmpl produces
  # a contracts/ops/vN/openapi.yaml candidate. If the derivation globbed only the
  # literal name it would not see that major: dropping the .tmpl glob from the
  # NEWEST loop inverts the hold-out (the frozen major becomes the gap), and
  # dropping it from the HOLD-OUT loop blind-installs a frozen major. Neither is
  # visible without a .tmpl fixture — the shipped tree has only literal specs.
  printf 'plugins { java }\n' > build.gradle.kts
  _openapi_surface
  local root; root="$(_fake_tree v2:tmpl v3:tmpl)"
  out=$(bash "$root/scripts/detect-stack.sh" 2>/dev/null); rc=$?
  [ "$rc" -eq 0 ]
  [ "$(jq -r '.missing_artifacts | index("contracts/ops/v3/openapi.yaml")' <<<"$out")" != "null" ]
  [ "$(jq -r '.missing_artifacts | index("contracts/ops/v2/openapi.yaml")' <<<"$out")" = "null" ]
}

@test "detect-stack: #1330 literal and .tmpl ops majors compare against each other" {
  printf 'plugins { java }\n' > build.gradle.kts
  _openapi_surface
  local root; root="$(_fake_tree v2:tmpl v3)"
  out=$(bash "$root/scripts/detect-stack.sh" 2>/dev/null); rc=$?
  [ "$rc" -eq 0 ]
  [ "$(jq -r '.missing_artifacts | index("contracts/ops/v3/openapi.yaml")' <<<"$out")" != "null" ]
  [ "$(jq -r '.missing_artifacts | index("contracts/ops/v2/openapi.yaml")' <<<"$out")" = "null" ]
}

@test "detect-stack: #1330 a NESTED-only Dockerfile does not unlock ops-conformance.yml" {
  # The gate must key on the build context the workflow actually uses — a bare
  # `docker build .` reads ./Dockerfile — NOT on has_dockerfile, which is also
  # true for docker/Dockerfile and any Dockerfile at depth<=3. Gating on the
  # coarse flag reproduces the guaranteed-red install the gate exists to prevent.
  printf 'plugins { java }\n' > build.gradle.kts
  _openapi_surface
  mkdir -p services/api
  printf 'FROM eclipse-temurin:21-jre\n' > services/api/Dockerfile
  out=$(bash "$DETECT" 2>/dev/null); rc=$?
  [ "$rc" -eq 0 ]
  # The loose flag IS true here — that is precisely the trap.
  [ "$(jq -r .has_dockerfile <<<"$out")" = "true" ]
  [ "$(jq -r '.missing_artifacts | index(".github/workflows/ops-conformance.yml")' <<<"$out")" = "null" ]
  # Positive control: the ops surface itself is still offered to this repo.
  [ "$(jq -r '.missing_artifacts | index("contracts/ops/v2/openapi.yaml")' <<<"$out")" != "null" ]
}

@test "detect-stack: #1330 majors are compared arithmetically — v10 beats v9" {
  printf 'plugins { java }\n' > build.gradle.kts
  _openapi_surface
  local root; root="$(_fake_tree v9 v10)"
  out=$(bash "$root/scripts/detect-stack.sh" 2>/dev/null); rc=$?
  [ "$rc" -eq 0 ]
  # Under a lexical comparison "v9" > "v10", so the live major would be held out
  # and the frozen one installed — the hold-out inverted, silently.
  [ "$(jq -r '.missing_artifacts | index("contracts/ops/v10/openapi.yaml")' <<<"$out")" != "null" ]
  [ "$(jq -r '.missing_artifacts | index("contracts/ops/v9/openapi.yaml")' <<<"$out")" = "null" ]
}

@test "detect-stack: #406 a present every-repo file is NOT flagged missing" {
  printf 'plugins { java }\n' > build.gradle.kts
  mkdir -p .github/workflows
  printf 'name: drift\n' > .github/workflows/template-drift-watch.yml
  out=$(bash "$DETECT" 2>/dev/null)
  [ "$(jq -r '.missing_artifacts | index(".github/workflows/template-drift-watch.yml")' <<<"$out")" = "null" ]
  [ "$(jq -r '.existing_artifacts["'".github/workflows/template-drift-watch.yml"'"]' <<<"$out")" = "true" ]
}

# whether detect-stack reports the Approver policy as a gap: true | false
policy_gap() {
  bash "$DETECT" 2>/dev/null | jq '.missing_artifacts | index(".claude/approver-policy.md") != null'
}

@test "detect-stack: #3661 a python, java or swift repo without a policy has the gap, whatever approval: records" {
  local lang approval
  for lang in python java swift; do
    rm -f pyproject.toml build.gradle.kts Package.swift
    case "$lang" in
      python) printf '[project]\nname = "x"\n' > pyproject.toml ;;
      java) printf 'plugins { java }\n' > build.gradle.kts ;;
      swift) printf '// swift-tools-version:6.0\n' > Package.swift ;;
    esac
    rm -f .maintenance.yml
    [ "$(policy_gap)" = true ] || { echo "$lang, no record"; return 1; }
    for approval in human approver; do
      printf 'primary: %s\napproval: %s\n' "$lang" "$approval" > .maintenance.yml
      [ "$(policy_gap)" = true ] || { echo "$lang, $approval"; return 1; }
    done
  done
}

@test "detect-stack: #3661 a repo that has its Approver policy has no gap" {
  printf 'plugins { java }\n' > build.gradle.kts
  mkdir -p .claude && printf '# policy\n' > .claude/approver-policy.md
  [ "$(policy_gap)" = false ]
}

@test "detect-stack: #3661 a go repo has no policy gap, even with a python auxiliary" {
  printf 'module example.com/x\n\ngo 1.24\n' > go.mod
  [ "$(policy_gap)" = false ]
  printf '[project]\nname = "x"\n' > pyproject.toml
  printf 'primary: go\n' > .maintenance.yml
  [ "$(policy_gap)" = false ]
  # control: the same two languages with the primary flipped
  printf 'primary: python\n' > .maintenance.yml
  [ "$(policy_gap)" = true ]
}

@test "detect-stack: #3661 a claude-plugin repo has no policy gap, whatever approval: records" {
  local approval
  mkdir -p .claude-plugin && printf '{}\n' > .claude-plugin/marketplace.json
  [ "$(policy_gap)" = false ]
  for approval in human approver; do
    printf 'primary: claude-plugin\napproval: %s\n' "$approval" > .maintenance.yml
    [ "$(policy_gap)" = false ] || { echo "$approval"; return 1; }
  done
  # with a language the repo's type is that language, as review-dispatch.zsh detect reports it
  printf '[project]\nname = "x"\n' > pyproject.toml
  [ "$(policy_gap)" = true ]
}

@test "detect-stack: #406 language-spec-gated api-stability.yml is held out" {
  printf 'plugins { java }\n' > build.gradle.kts
  out=$(bash "$DETECT" 2>/dev/null)
  [ "$(jq -r '.missing_artifacts | index(".github/workflows/api-stability.yml")' <<<"$out")" = "null" ]
}

@test "detect-stack: #406 no bot present + not a plugin -> dependabot expected, renovate held out" {
  printf 'plugins { java }\n' > build.gradle.kts
  out=$(bash "$DETECT" 2>/dev/null)
  [ "$(jq -r .is_claude_plugin <<<"$out")" = "false" ]
  [ "$(jq -r '.missing_artifacts | index(".github/dependabot.yml")' <<<"$out")" != "null" ]
  [ "$(jq -r '.missing_artifacts | index("renovate.json")' <<<"$out")" = "null" ]
}

@test "detect-stack: #406 renovate.json present -> dependabot held out (no dueling bots)" {
  printf 'plugins { java }\n' > build.gradle.kts
  printf '{ "extends": ["config:recommended"] }\n' > renovate.json
  out=$(bash "$DETECT" 2>/dev/null)
  [ "$(jq -r .is_claude_plugin <<<"$out")" = "false" ]
  [ "$(jq -r '.missing_artifacts | index(".github/dependabot.yml")' <<<"$out")" = "null" ]
}

@test "detect-stack: #406 claude-plugin repo -> is_claude_plugin true, renovate expected, dependabot held out" {
  mkdir -p .claude-plugin
  printf '{}\n' > .claude-plugin/marketplace.json
  out=$(bash "$DETECT" 2>/dev/null)
  [ "$(jq -r .is_claude_plugin <<<"$out")" = "true" ]
  [ "$(jq -r '.missing_artifacts | index("renovate.json")' <<<"$out")" != "null" ]
  [ "$(jq -r '.missing_artifacts | index(".github/dependabot.yml")' <<<"$out")" = "null" ]
}

@test "detect-stack: #408 present check-api-stability.py is tracked at its deploy path, not flagged missing" {
  # The script's template lives at languages/python/check-api-stability.py but
  # deploys to .github/scripts/check-api-stability.py. A 1:1 tree->target mapping
  # probed the bare-root path and reported a present file as a phantom gap.
  printf '[project]\nname = "x"\nversion = "0.1.0"\n' > pyproject.toml
  mkdir -p .github/scripts
  printf '# api stability wrapper\n' > .github/scripts/check-api-stability.py
  out=$(bash "$DETECT" 2>/dev/null)
  [ "$(jq -r '.existing_artifacts["'".github/scripts/check-api-stability.py"'"]' <<<"$out")" = "true" ]
  [ "$(jq -r '.existing_artifacts["check-api-stability.py"] // "absent"' <<<"$out")" = "absent" ]
  [ "$(jq -r '.missing_artifacts | index(".github/scripts/check-api-stability.py")' <<<"$out")" = "null" ]
  [ "$(jq -r '.missing_artifacts | index("check-api-stability.py")' <<<"$out")" = "null" ]
}

@test "detect-stack: #408 absent check-api-stability.py is held out (gated like api-stability.yml)" {
  # The script + its workflow render together as one api-stability feature gated
  # by a signal detect-stack can't observe, so an absent script is never an
  # auto-render gap (would otherwise orphan the script without its workflow).
  printf '[project]\nname = "x"\nversion = "0.1.0"\n' > pyproject.toml
  out=$(bash "$DETECT" 2>/dev/null)
  [ "$(jq -r '.missing_artifacts | index(".github/scripts/check-api-stability.py")' <<<"$out")" = "null" ]
  [ "$(jq -r '.missing_artifacts | index("check-api-stability.py")' <<<"$out")" = "null" ]
}

@test "detect-stack: #406 approver-policy candidate maps to .claude/approver-policy.md" {
  printf 'plugins { java }\n' > build.gradle.kts
  mkdir -p .claude
  printf '# policy\n' > .claude/approver-policy.md
  out=$(bash "$DETECT" 2>/dev/null)
  # The present policy is tracked at its real render path, not a bare root file.
  [ "$(jq -r '.existing_artifacts["'".claude/approver-policy.md"'"]' <<<"$out")" = "true" ]
  [ "$(jq -r '.existing_artifacts["approver-policy.md"] // "absent"' <<<"$out")" = "absent" ]
}

# --- #242 interfaces: runtime interface detection (cli/rest/web-ui/library) --

@test "detect-stack: #242 [project.scripts] -> cli interface with evidence" {
  printf '[project]\nname = "x"\nversion = "0.1.0"\n[project.scripts]\nx = "x.cli:main"\n' > pyproject.toml
  out=$(bash "$DETECT" 2>/dev/null); rc=$?
  [ "$rc" -eq 0 ]
  [ "$(jq -r '[.interfaces[].interface] | index("cli")' <<<"$out")" != "null" ]
  [ "$(jq -r '.interfaces[] | select(.interface=="cli") | .evidence' <<<"$out")" = "[project.scripts] entry point in pyproject.toml" ]
}

@test "detect-stack: #242 typer dependency -> cli interface" {
  printf '[project]\nname = "x"\nversion = "0.1.0"\ndependencies = ["typer>=0.9"]\n' > pyproject.toml
  out=$(bash "$DETECT" 2>/dev/null)
  [ "$(jq -r '[.interfaces[].interface] | index("cli")' <<<"$out")" != "null" ]
}

@test "detect-stack: #242 fastapi without UI markers -> rest (not web-ui)" {
  printf '[project]\nname = "x"\nversion = "0.1.0"\ndependencies = ["fastapi>=0.110"]\n' > pyproject.toml
  out=$(bash "$DETECT" 2>/dev/null)
  [ "$(jq -r '[.interfaces[].interface] | index("rest")' <<<"$out")" != "null" ]
  [ "$(jq -r '[.interfaces[].interface] | index("web-ui")' <<<"$out")" = "null" ]
}

@test "detect-stack: #242 flask + jinja2 -> web-ui (UI markers disambiguate from rest)" {
  printf '[project]\nname = "x"\nversion = "0.1.0"\ndependencies = ["flask>=3", "jinja2>=3"]\n' > pyproject.toml
  out=$(bash "$DETECT" 2>/dev/null)
  [ "$(jq -r '[.interfaces[].interface] | index("web-ui")' <<<"$out")" != "null" ]
  [ "$(jq -r '[.interfaces[].interface] | index("rest")' <<<"$out")" = "null" ]
}

@test "detect-stack: #242 flask + templates/ directory -> web-ui" {
  printf '[project]\nname = "x"\nversion = "0.1.0"\ndependencies = ["flask>=3"]\n' > pyproject.toml
  mkdir -p app/templates
  out=$(bash "$DETECT" 2>/dev/null)
  [ "$(jq -r '[.interfaces[].interface] | index("web-ui")' <<<"$out")" != "null" ]
}

@test "detect-stack: #242 cli + web-ui coexist (the ai-doc-organizer shape)" {
  printf '[project]\nname = "aido"\nversion = "0.1.0"\ndependencies = ["flask>=3", "jinja2>=3"]\n[project.scripts]\naido = "aido.cli:main"\n' > pyproject.toml
  out=$(bash "$DETECT" 2>/dev/null)
  [ "$(jq -r '[.interfaces[].interface] | index("cli")' <<<"$out")" != "null" ]
  [ "$(jq -r '[.interfaces[].interface] | index("web-ui")' <<<"$out")" != "null" ]
  [ "$(jq -r '.interfaces | length' <<<"$out")" = "2" ]
}

@test "detect-stack: #242 plain [project] with no interface -> library" {
  printf '[project]\nname = "x"\nversion = "0.1.0"\ndependencies = ["requests"]\n' > pyproject.toml
  out=$(bash "$DETECT" 2>/dev/null)
  [ "$(jq -r '.interfaces[0].interface' <<<"$out")" = "library" ]
  [ "$(jq -r '.interfaces | length' <<<"$out")" = "1" ]
}

@test "detect-stack: #242 --interfaces overrides detection outright" {
  # A CLI-looking project, overridden to rest+web-ui — the override wins and
  # every named interface carries "user override" as its evidence.
  printf '[project]\nname = "x"\nversion = "0.1.0"\n[project.scripts]\nx = "x:main"\n' > pyproject.toml
  out=$(bash "$DETECT" --interfaces "rest, web-ui" 2>/dev/null)
  [ "$(jq -r '[.interfaces[].interface]' <<<"$out" | tr -d ' \n')" = '["rest","web-ui"]' ]
  [ "$(jq -r '.interfaces[0].evidence' <<<"$out")" = "user override" ]
}

@test "detect-stack: #242 non-Python project -> interfaces [] (Python-only in v1)" {
  printf 'plugins { java }\n' > build.gradle.kts
  out=$(bash "$DETECT" 2>/dev/null); rc=$?
  [ "$rc" -eq 0 ]
  [ "$(jq -r '.interfaces' <<<"$out")" = "[]" ]
}

@test "detect-stack: #242 interfaces key is additive — prior keys unchanged, valid JSON" {
  printf '[project]\nname = "x"\nversion = "0.1.0"\nrequires-python = ">=3.13"\n' > pyproject.toml
  out=$(bash "$DETECT" 2>/dev/null); rc=$?
  [ "$rc" -eq 0 ]
  # Still valid JSON and prior keys intact.
  jq -e . <<<"$out" >/dev/null
  [ "$(jq -r .language_meta.python.version <<<"$out")" = "3.13" ]
  [ "$(jq -r '.interfaces | type' <<<"$out")" = "array" ]
}

# --- #714 acceptance stage: conditional gap so existing repos adopt it ---------

@test "detect-stack: #714 cli repo lacking acceptance.yml -> it IS a missing_artifact" {
  # An already-bootstrapped repo with a runtime interface but no acceptance stage
  # must see it as a gap, so a re-bootstrap adopts it (the whole point of #714).
  printf '[project]\nname = "x"\nversion = "0.1.0"\ndependencies = ["flask", "jinja2"]\n[project.scripts]\nx = "x:main"\n' > pyproject.toml
  out=$(bash "$DETECT" 2>/dev/null)
  [ "$(jq -r '.missing_artifacts | index(".github/workflows/acceptance.yml")' <<<"$out")" != "null" ]
  [ "$(jq -r '.missing_artifacts | index("tests/acceptance/cli/test_smoke.py")' <<<"$out")" != "null" ]
}

@test "detect-stack: #714 library-only repo -> acceptance stage stays held out" {
  # `library` has no runtime interface -> renders no acceptance stage at all.
  printf '[project]\nname = "x"\nversion = "0.1.0"\ndependencies = ["requests"]\n' > pyproject.toml
  out=$(bash "$DETECT" 2>/dev/null)
  [ "$(jq -r '.interfaces[0].interface' <<<"$out")" = "library" ]
  [ "$(jq -r '.missing_artifacts | index(".github/workflows/acceptance.yml")' <<<"$out")" = "null" ]
  [ "$(jq -r '.missing_artifacts | index("tests/acceptance/cli/test_smoke.py")' <<<"$out")" = "null" ]
}

@test "detect-stack: #714 rest-only repo -> acceptance.yml is a gap, cli smoke is held out" {
  # A non-library interface warrants acceptance.yml; the cli smoke test only when
  # cli is present (rest/web-ui harnesses land with #704).
  printf '[project]\nname = "x"\nversion = "0.1.0"\ndependencies = ["fastapi>=0.110"]\n' > pyproject.toml
  out=$(bash "$DETECT" 2>/dev/null)
  [ "$(jq -r '.missing_artifacts | index(".github/workflows/acceptance.yml")' <<<"$out")" != "null" ]
  [ "$(jq -r '.missing_artifacts | index("tests/acceptance/cli/test_smoke.py")' <<<"$out")" = "null" ]
}

@test "detect-stack: #714 non-Python repo -> acceptance.yml stays held out (no interfaces)" {
  printf 'plugins { java }\n' > build.gradle.kts
  out=$(bash "$DETECT" 2>/dev/null)
  [ "$(jq -r '.missing_artifacts | index(".github/workflows/acceptance.yml")' <<<"$out")" = "null" ]
}

@test "detect-stack: #714 present acceptance stage is tracked, not re-flagged as a gap" {
  printf '[project]\nname = "x"\nversion = "0.1.0"\n[project.scripts]\nx = "x:main"\n' > pyproject.toml
  mkdir -p .github/workflows tests/acceptance/cli
  printf 'name: acceptance\n' > .github/workflows/acceptance.yml
  printf 'def test_x():\n    assert True\n' > tests/acceptance/cli/test_smoke.py
  out=$(bash "$DETECT" 2>/dev/null)
  [ "$(jq -r '.existing_artifacts["'".github/workflows/acceptance.yml"'"]' <<<"$out")" = "true" ]
  [ "$(jq -r '.existing_artifacts["tests/acceptance/cli/test_smoke.py"]' <<<"$out")" = "true" ]
  [ "$(jq -r '.missing_artifacts | index(".github/workflows/acceptance.yml")' <<<"$out")" = "null" ]
  [ "$(jq -r '.missing_artifacts | index("tests/acceptance/cli/test_smoke.py")' <<<"$out")" = "null" ]
}

@test "verify-python-state: pyproject WITHOUT requires-python -> exit 0 (no crash)" {
  printf '[project]\nname = "x"\nversion = "0.1.0"\n' > pyproject.toml
  bash "$VERIFY" "$WORK" >/dev/null 2>&1
  [ "$?" -eq 0 ]
}

@test "verify-python-state: Dockerfile without a python FROM -> exit 0 (no crash)" {
  printf '[project]\nname = "x"\nversion = "0.1.0"\n' > pyproject.toml
  printf 'FROM alpine:3.20\n' > Dockerfile
  bash "$VERIFY" "$WORK" >/dev/null 2>&1
  [ "$?" -eq 0 ]
}

# --- #766 docs machinery: unconditional gaps + interface-conditional stubs -----

@test "detect-stack: #766 repo without docs machinery -> mkdocs.yml + docs tree are missing_artifacts" {
  # The docs set is an unconditionally-expected gap: this is how an
  # already-bootstrapped repo adopts the end-user docs machinery (SKILL §3h).
  printf '[project]\nname = "x"\nversion = "0.1.0"\n' > pyproject.toml
  out=$(bash "$DETECT" 2>/dev/null)
  [ "$(jq -r '.missing_artifacts | index("mkdocs.yml")' <<<"$out")" != "null" ]
  [ "$(jq -r '.missing_artifacts | index("docs/index.md")' <<<"$out")" != "null" ]
  [ "$(jq -r '.missing_artifacts | index(".github/workflows/docs.yml")' <<<"$out")" != "null" ]
  [ "$(jq -r '.missing_artifacts | index(".github/workflows/docs-deploy.yml")' <<<"$out")" != "null" ]
  [ "$(jq -r '.missing_artifacts | index(".github/workflows/docs-publish.yml")' <<<"$out")" != "null" ]
  [ "$(jq -r '.missing_artifacts | index("Dockerfile.docs")' <<<"$out")" != "null" ]
  [ "$(jq -r '.missing_artifacts | index("requirements-docs.txt")' <<<"$out")" != "null" ]
  [ "$(jq -r '.missing_artifacts | index("scripts/docs-nav-to-chapters.zsh")' <<<"$out")" != "null" ]
}

@test "detect-stack: #766 cli repo -> cli docs stub is a gap, rest/web-ui stubs held out" {
  printf '[project]\nname = "x"\nversion = "0.1.0"\n[project.scripts]\nx = "x:main"\n' > pyproject.toml
  out=$(bash "$DETECT" 2>/dev/null)
  [ "$(jq -r '.missing_artifacts | index("docs/how-to/use-the-cli.md")' <<<"$out")" != "null" ]
  [ "$(jq -r '.missing_artifacts | index("docs/how-to/use-the-rest-api.md")' <<<"$out")" = "null" ]
  [ "$(jq -r '.missing_artifacts | index("docs/how-to/use-the-web-ui.md")' <<<"$out")" = "null" ]
}

@test "detect-stack: #766 rest-only repo -> rest docs stub is a gap, cli/web-ui stubs held out" {
  printf '[project]\nname = "x"\nversion = "0.1.0"\ndependencies = ["fastapi>=0.110"]\n' > pyproject.toml
  out=$(bash "$DETECT" 2>/dev/null)
  [ "$(jq -r '.missing_artifacts | index("docs/how-to/use-the-rest-api.md")' <<<"$out")" != "null" ]
  [ "$(jq -r '.missing_artifacts | index("docs/how-to/use-the-cli.md")' <<<"$out")" = "null" ]
  [ "$(jq -r '.missing_artifacts | index("docs/how-to/use-the-web-ui.md")' <<<"$out")" = "null" ]
}

@test "detect-stack: #766 no-interface repo -> all docs surface stubs held out, docs tree still a gap" {
  printf 'plugins { java }\n' > build.gradle.kts
  out=$(bash "$DETECT" 2>/dev/null)
  [ "$(jq -r '.missing_artifacts | index("docs/how-to/use-the-cli.md")' <<<"$out")" = "null" ]
  [ "$(jq -r '.missing_artifacts | index("docs/how-to/use-the-rest-api.md")' <<<"$out")" = "null" ]
  [ "$(jq -r '.missing_artifacts | index("docs/how-to/use-the-web-ui.md")' <<<"$out")" = "null" ]
  [ "$(jq -r '.missing_artifacts | index("mkdocs.yml")' <<<"$out")" != "null" ]
}

@test "detect-stack: #766 present docs machinery is tracked, not re-flagged as a gap" {
  printf '[project]\nname = "x"\nversion = "0.1.0"\n' > pyproject.toml
  printf 'site_name: x\n' > mkdocs.yml
  mkdir -p docs
  printf '# x\n' > docs/index.md
  out=$(bash "$DETECT" 2>/dev/null)
  [ "$(jq -r '.existing_artifacts["mkdocs.yml"]' <<<"$out")" = "true" ]
  [ "$(jq -r '.existing_artifacts["docs/index.md"]' <<<"$out")" = "true" ]
  [ "$(jq -r '.missing_artifacts | index("mkdocs.yml")' <<<"$out")" = "null" ]
  [ "$(jq -r '.missing_artifacts | index("docs/index.md")' <<<"$out")" = "null" ]
}

# --- container + contract detection (issue #799) -----------------------------
# Additive structural detection: named deployable images across the family's
# blessed mechanisms, committed API contracts, and a complete/inconclusive
# confidence flag. has_dockerfile keeps its exact prior semantics.

@test "detect-stack #799: a Dockerfile emits a container with its path as evidence, has_dockerfile true" {
  printf 'FROM alpine\n' > Dockerfile
  out=$(bash "$DETECT" 2>/dev/null); rc=$?
  [ "$rc" -eq 0 ]
  [ "$(jq -r '.containers | length' <<<"$out")" = "1" ]
  [ "$(jq -r '.containers[0].source' <<<"$out")" = "dockerfile" ]
  [ "$(jq -r '.containers[0].evidence' <<<"$out")" = "./Dockerfile" ]
  [ "$(jq -r '.has_dockerfile' <<<"$out")" = "true" ]
  [ "$(jq -r '.detection_confidence' <<<"$out")" = "complete" ]
}

@test "detect-stack #799: a Containerfile is detected identically, has_dockerfile stays false" {
  printf 'FROM alpine\n' > Containerfile
  out=$(bash "$DETECT" 2>/dev/null)
  [ "$(jq -r '.containers[0].source' <<<"$out")" = "containerfile" ]
  [ "$(jq -r '.containers[0].evidence' <<<"$out")" = "./Containerfile" ]
  [ "$(jq -r '.has_dockerfile' <<<"$out")" = "false" ]
}

@test "detect-stack #875: a root .ko.yaml sets has_ko true (Dockerfile-less ko image path)" {
  printf 'defaultBaseImage: gcr.io/distroless/static\n' > .ko.yaml
  out=$(bash "$DETECT" 2>/dev/null)
  [ "$(jq -r '.has_ko' <<<"$out")" = "true" ]
  # ko is Dockerfile-LESS — has_dockerfile must stay false so the two never
  # both drive the required `image` context in a normal Go repo.
  [ "$(jq -r '.has_dockerfile' <<<"$out")" = "false" ]
}

@test "detect-stack #875: .ko.yml (the other spelling) also sets has_ko true" {
  printf 'defaultBaseImage: gcr.io/distroless/static\n' > .ko.yml
  out=$(bash "$DETECT" 2>/dev/null)
  [ "$(jq -r '.has_ko' <<<"$out")" = "true" ]
  # Both ko spellings must flip detection_confidence to inconclusive — ko builds
  # an image we don't resolve into a named container, so asserting complete+[]
  # would be the false "this repo has no containers" claim #799 guards against.
  [ "$(jq -r '.detection_confidence' <<<"$out")" = "inconclusive" ]
}

@test "detect-stack #875: a root .ko.yaml flips detection_confidence to inconclusive" {
  printf 'defaultBaseImage: gcr.io/distroless/static\n' > .ko.yaml
  out=$(bash "$DETECT" 2>/dev/null)
  [ "$(jq -r '.detection_confidence' <<<"$out")" = "inconclusive" ]
  [ "$(jq -r '.containers' <<<"$out")" = "[]" ]
}

@test "detect-stack #875: no .ko.yaml -> has_ko false, key always present" {
  out=$(bash "$DETECT" 2>/dev/null)
  [ "$(jq -r '.has_ko' <<<"$out")" = "false" ]
  [ "$(jq -r 'has("has_ko")' <<<"$out")" = "true" ]
}

@test "detect-stack #799: multiple Dockerfiles all emit, named by their directory" {
  mkdir -p services/api services/worker
  printf 'FROM x\n' > services/api/Dockerfile
  printf 'FROM x\n' > services/worker/Dockerfile
  out=$(bash "$DETECT" 2>/dev/null)
  [ "$(jq -r '[.containers[].name] | sort | join(",")' <<<"$out")" = "api,worker" ]
  [ "$(jq -r 'all(.containers[]; .source=="dockerfile")' <<<"$out")" = "true" ]
}

@test "detect-stack #799: docker-compose emits each service name; a repo with none emits no compose entries" {
  printf 'services:\n  web:\n    image: nginx\n  db:\n    image: postgres\nvolumes:\n  data:\n' > docker-compose.yml
  out=$(bash "$DETECT" 2>/dev/null)
  [ "$(jq -r '[.containers[] | select(.source=="compose") | .name] | sort | join(",")' <<<"$out")" = "db,web" ]
  # the volumes: key is not a service
  [ "$(jq -r 'any(.containers[]; .name=="data")' <<<"$out")" = "false" ]
}

@test "detect-stack #799: bootBuildImage with NO Dockerfile emits a bootBuildImage container and has_dockerfile false" {
  printf 'rootProject.name = "tick-client-snapper"\n' > settings.gradle.kts
  printf 'plugins {\n  id("org.springframework.boot") version "3.2.0"\n}\n' > build.gradle.kts
  out=$(bash "$DETECT" 2>/dev/null)
  [ "$(jq -r '.containers[0].name' <<<"$out")" = "tick-client-snapper" ]
  [ "$(jq -r '.containers[0].source' <<<"$out")" = "bootBuildImage" ]
  [ "$(jq -r '.has_dockerfile' <<<"$out")" = "false" ]
}

@test "detect-stack #799: a Jib-configured build emits a jib-sourced container" {
  printf 'rootProject.name = "jibby"\n' > settings.gradle.kts
  printf 'plugins {\n  id("com.google.cloud.tools.jib") version "3.4.0"\n}\n' > build.gradle.kts
  out=$(bash "$DETECT" 2>/dev/null)
  [ "$(jq -r '.containers[0].source' <<<"$out")" = "jib" ]
  [ "$(jq -r '.containers[0].name' <<<"$out")" = "jibby" ]
}

@test "detect-stack #799: committed OpenAPI spec and .proto files are emitted as contracts; neither -> empty" {
  mkdir -p proto
  printf 'openapi: 3.0.0\n' > openapi.yaml
  printf 'syntax="proto3";\n' > proto/orders.proto
  out=$(bash "$DETECT" 2>/dev/null)
  [ "$(jq -r '[.contracts[].type] | sort | join(",")' <<<"$out")" = "openapi,proto" ]
  [ "$(jq -r '.contracts[] | select(.type=="proto") | .evidence' <<<"$out")" = "proto/orders.proto" ]
}

@test "detect-stack #799: a repo with no contract files emits contracts: []" {
  printf '[project]\nname = "x"\nversion = "0.1.0"\n' > pyproject.toml
  out=$(bash "$DETECT" 2>/dev/null)
  [ "$(jq -c '.contracts' <<<"$out")" = "[]" ]
}

@test "detect-stack #799: a repo with no container evidence emits containers [] + detection_confidence complete" {
  printf '[project]\nname = "x"\nversion = "0.1.0"\n' > pyproject.toml
  out=$(bash "$DETECT" 2>/dev/null)
  [ "$(jq -c '.containers' <<<"$out")" = "[]" ]
  [ "$(jq -r '.detection_confidence' <<<"$out")" = "complete" ]
}

@test "detect-stack #799: unresolvable container evidence (build-push-action, no local mechanism) -> inconclusive, not []" {
  mkdir -p .github/workflows
  printf 'jobs:\n  build:\n    steps:\n      - uses: docker/build-push-action@v5\n' > .github/workflows/ci.yml
  out=$(bash "$DETECT" 2>/dev/null)
  [ "$(jq -c '.containers' <<<"$out")" = "[]" ]
  [ "$(jq -r '.detection_confidence' <<<"$out")" = "inconclusive" ]
}

@test "detect-stack #799: a resolved Dockerfile alongside a build-push-action stays complete (the action builds it)" {
  mkdir -p .github/workflows
  printf 'FROM alpine\n' > Dockerfile
  printf 'jobs:\n  build:\n    steps:\n      - uses: docker/build-push-action@v5\n' > .github/workflows/ci.yml
  out=$(bash "$DETECT" 2>/dev/null)
  [ "$(jq -r '.detection_confidence' <<<"$out")" = "complete" ]
}

@test "detect-stack #859: compose service that builds from the repo's own Dockerfile collapses to ONE container (block build form)" {
  # The ai-doc-organizer case: a bare ./Dockerfile AND a compose service that
  # builds from it (context: .) are one deployable, not two. The compose service
  # name is authoritative; the repo-dir-name Dockerfile entry must be dropped.
  printf 'FROM alpine\n' > Dockerfile
  printf 'services:\n  aido:\n    build:\n      context: .\n    image: aido:latest\n' > docker-compose.yml
  out=$(bash "$DETECT" 2>/dev/null)
  [ "$(jq -r '.containers | length' <<<"$out")" = "1" ]
  [ "$(jq -r '.containers[0].name' <<<"$out")" = "aido" ]
  [ "$(jq -r '.containers[0].source' <<<"$out")" = "compose" ]
  # no phantom dockerfile-source entry named after the repo directory
  [ "$(jq -r 'any(.containers[]; .source=="dockerfile")' <<<"$out")" = "false" ]
  [ "$(jq -r '.detection_confidence' <<<"$out")" = "complete" ]
}

@test "detect-stack #859: inline 'build: .' scalar form also collapses" {
  printf 'FROM alpine\n' > Dockerfile
  printf 'services:\n  app:\n    build: .\n    image: app:latest\n' > docker-compose.yml
  out=$(bash "$DETECT" 2>/dev/null)
  [ "$(jq -r '.containers | length' <<<"$out")" = "1" ]
  [ "$(jq -r '.containers[0].name' <<<"$out")" = "app" ]
  [ "$(jq -r '.containers[0].source' <<<"$out")" = "compose" ]
}

@test "detect-stack #859: a Dockerfile NOT referenced by any compose build stays its own container" {
  # Guard against over-collapsing: the compose service pulls a prebuilt image and
  # does not build; the standalone Dockerfile is a genuinely separate deployable.
  printf 'FROM alpine\n' > Dockerfile
  printf 'services:\n  cache:\n    image: redis:7\n' > docker-compose.yml
  out=$(bash "$DETECT" 2>/dev/null)
  [ "$(jq -r '[.containers[].source] | sort | join(",")' <<<"$out")" = "compose,dockerfile" ]
}

@test "detect-stack #859: subdir Dockerfile built by a compose service in the same dir collapses" {
  mkdir -p svc
  printf 'FROM alpine\n' > svc/Dockerfile
  printf 'services:\n  svc:\n    build:\n      context: .\n    image: svc:latest\n' > svc/docker-compose.yml
  out=$(bash "$DETECT" 2>/dev/null)
  [ "$(jq -r '.containers | length' <<<"$out")" = "1" ]
  [ "$(jq -r '.containers[0].name' <<<"$out")" = "svc" ]
  [ "$(jq -r '.containers[0].source' <<<"$out")" = "compose" ]
}

@test "detect-stack #799: --containers overrides detection outright with source 'user override'" {
  printf 'FROM alpine\n' > Dockerfile
  out=$(bash "$DETECT" --containers "alpha,beta" 2>/dev/null)
  [ "$(jq -r '[.containers[].name] | join(",")' <<<"$out")" = "alpha,beta" ]
  [ "$(jq -r 'all(.containers[]; .source=="user override")' <<<"$out")" = "true" ]
  [ "$(jq -r '.detection_confidence' <<<"$out")" = "complete" ]
}

@test "detect-stack #799: the full output is still valid JSON with all pre-existing keys (additive contract)" {
  printf 'FROM alpine\n' > Dockerfile
  out=$(bash "$DETECT" 2>/dev/null)
  echo "$out" | jq -e . >/dev/null
  for k in git_initialized has_github_remote languages has_dockerfile interfaces language_meta \
           is_claude_plugin is_kubernetes is_opentofu is_composition is_react existing_artifacts missing_artifacts github_state containers \
           detection_confidence contracts; do
    [ "$(jq --arg k "$k" 'has($k)' <<<"$out")" = "true" ]
  done
}

# --- #799 round-2: naming, all inconclusive triggers, override precedence ----

@test "detect-stack #799: a root Dockerfile is named by the repo directory" {
  printf 'FROM x\n' > Dockerfile
  out=$(bash "$DETECT" 2>/dev/null)
  [ "$(jq -r '.containers[0].name' <<<"$out")" = "$(basename "$WORK")" ]
}

@test "detect-stack #799: a docker/Dockerfile is named by the repo directory, not 'docker'" {
  mkdir -p docker; printf 'FROM x\n' > docker/Dockerfile
  out=$(bash "$DETECT" 2>/dev/null)
  [ "$(jq -r '.containers[0].name' <<<"$out")" = "$(basename "$WORK")" ]
}

@test "detect-stack #799: a sub/docker/Dockerfile is named by the module dir (parent of docker/)" {
  mkdir -p svc/docker; printf 'FROM x\n' > svc/docker/Dockerfile
  out=$(bash "$DETECT" 2>/dev/null)
  [ "$(jq -r '.containers[0].name' <<<"$out")" = "svc" ]
}

@test "detect-stack #799: Helm Chart.yaml (unresolvable image ref) -> inconclusive" {
  printf 'name: x\nversion: 0.1.0\n' > Chart.yaml
  out=$(bash "$DETECT" 2>/dev/null)
  [ "$(jq -c '.containers' <<<"$out")" = "[]" ]
  [ "$(jq -r '.detection_confidence' <<<"$out")" = "inconclusive" ]
}

@test "detect-stack #799: a PaaS/builder marker file (fly.toml) -> inconclusive" {
  printf 'app = "x"\n' > fly.toml
  out=$(bash "$DETECT" 2>/dev/null)
  [ "$(jq -r '.detection_confidence' <<<"$out")" = "inconclusive" ]
}

@test "detect-stack #799: a Maven jib-maven-plugin pom.xml (unresolved by this family) -> inconclusive" {
  printf '<project><build><plugins><plugin><artifactId>jib-maven-plugin</artifactId></plugin></plugins></build></project>\n' > pom.xml
  out=$(bash "$DETECT" 2>/dev/null)
  [ "$(jq -c '.containers' <<<"$out")" = "[]" ]
  [ "$(jq -r '.detection_confidence' <<<"$out")" = "inconclusive" ]
}

@test "detect-stack #799: --containers forces complete even over otherwise-inconclusive evidence" {
  mkdir -p .github/workflows
  printf 'jobs:\n  b:\n    steps:\n      - uses: docker/build-push-action@v5\n' > .github/workflows/ci.yml
  out=$(bash "$DETECT" --containers "alpha" 2>/dev/null)
  [ "$(jq -r '[.containers[].name] | join(",")' <<<"$out")" = "alpha" ]
  [ "$(jq -r '.detection_confidence' <<<"$out")" = "complete" ]
}

@test "detect-stack #799: contracts are detected independently of the --containers override" {
  printf 'openapi: 3.0.0\n' > openapi.yaml
  out=$(bash "$DETECT" --containers "alpha" 2>/dev/null)
  [ "$(jq -r '[.contracts[].type] | join(",")' <<<"$out")" = "openapi" ]
}

@test "detect-stack #799: --containers does not pathname-expand a glob field" {
  touch aaa bbb
  out=$(bash "$DETECT" --containers '*' 2>/dev/null)
  [ "$(jq -r '[.containers[].name] | join(",")' <<<"$out")" = "*" ]
}

@test "detect-stack #799: compose service extraction is indent-agnostic and skips nested keys" {
  printf 'services:\n    web:\n        build: .\n        ports:\n          - "80:80"\n    db:\n        image: postgres\n' > compose.yaml
  out=$(bash "$DETECT" 2>/dev/null)
  [ "$(jq -r '[.containers[]|select(.source=="compose")|.name] | sort | join(",")' <<<"$out")" = "db,web" ]
}

@test "detect-stack #799: bootBuildImage without a settings file falls back to the repo dir name" {
  printf 'plugins {\n  id("org.springframework.boot")\n}\n' > build.gradle.kts
  out=$(bash "$DETECT" 2>/dev/null)
  [ "$(jq -r '.containers[0].source' <<<"$out")" = "bootBuildImage" ]
  [ "$(jq -r '.containers[0].name' <<<"$out")" = "$(basename "$WORK")" ]
}

@test "detect-stack #799: an 'apply false' root aggregator is NOT a container; only the applied module is" {
  printf 'rootProject.name = "myroot"\n' > settings.gradle.kts
  printf 'plugins {\n  id("org.springframework.boot") version "3.2.0" apply false\n}\n' > build.gradle.kts
  mkdir -p app; printf 'plugins {\n  id("org.springframework.boot")\n}\n' > app/build.gradle.kts
  out=$(bash "$DETECT" 2>/dev/null)
  [ "$(jq -r '[.containers[].name] | join(",")' <<<"$out")" = "app" ]
  [ "$(jq -r 'any(.containers[]; .name=="myroot")' <<<"$out")" = "false" ]
}

@test "detect-stack #799: a Spring Boot dependency coordinate (BOM use, no plugin) is NOT a container" {
  printf 'dependencies {\n  implementation("org.springframework.boot:spring-boot-starter-web")\n}\n' > build.gradle.kts
  out=$(bash "$DETECT" 2>/dev/null)
  [ "$(jq -c '.containers' <<<"$out")" = "[]" ]
}

# --- #799 round-3: Groovy plugin form, dedup, getenv fallback, apply(false) ---

@test "detect-stack #799: the paren-less Groovy plugins-DSL form id 'org.springframework.boot' is detected" {
  printf "rootProject.name = 'groovyapp'\n" > settings.gradle
  printf "plugins {\n  id 'org.springframework.boot' version '3.2.0'\n}\n" > build.gradle
  out=$(bash "$DETECT" 2>/dev/null)
  [ "$(jq -r '.containers[0].source' <<<"$out")" = "bootBuildImage" ]
  [ "$(jq -r '.containers[0].name' <<<"$out")" = "groovyapp" ]
}

@test "detect-stack #799: a repo with both ./Dockerfile and ./docker/Dockerfile dedupes to one container" {
  mkdir -p docker
  printf 'FROM x\n' > Dockerfile
  printf 'FROM x\n' > docker/Dockerfile
  out=$(bash "$DETECT" 2>/dev/null)
  [ "$(jq -r '[.containers[]|select(.source=="dockerfile")] | length' <<<"$out")" = "1" ]
}

@test "detect-stack #799: a non-literal rootProject.name (System.getenv) falls back to the repo dir name" {
  printf 'rootProject.name = System.getenv("APP_NAME")\n' > settings.gradle.kts
  printf 'plugins {\n  id("org.springframework.boot")\n}\n' > build.gradle.kts
  out=$(bash "$DETECT" 2>/dev/null)
  [ "$(jq -r '.containers[0].name' <<<"$out")" = "$(basename "$WORK")" ]
}

@test "detect-stack #799: an apply-false aggregator that also mentions bootBuildImage in subprojects{} is NOT a container" {
  printf 'rootProject.name = "aggroot"\n' > settings.gradle.kts
  printf 'plugins {\n  id("org.springframework.boot") version "3.2.0" apply false\n}\nsubprojects {\n  tasks.named("bootBuildImage") { }\n}\n' > build.gradle.kts
  mkdir -p app; printf 'plugins {\n  id("org.springframework.boot")\n}\n' > app/build.gradle.kts
  out=$(bash "$DETECT" 2>/dev/null)
  [ "$(jq -r '[.containers[].name] | join(",")' <<<"$out")" = "app" ]
}

@test "detect-stack #799: the Kotlin apply(false) method form is treated as not-applied" {
  printf 'plugins {\n  id("org.springframework.boot").version("3.2.0").apply(false)\n}\n' > build.gradle.kts
  out=$(bash "$DETECT" 2>/dev/null)
  [ "$(jq -c '.containers' <<<"$out")" = "[]" ]
}

# --- C4 pages in State-D adoption path (#791) ---------------------------------

@test "detect-stack #791: a repo lacking the C4 pages flags both as missing_artifacts (State-D adoption)" {
  printf '[project]\nname = "x"\nversion = "0.1.0"\n' > pyproject.toml
  out=$(bash "$DETECT" 2>/dev/null)
  [ "$(jq -r '.missing_artifacts | index("docs/architecture/c4-context.md")' <<<"$out")" != "null" ]
  [ "$(jq -r '.missing_artifacts | index("docs/architecture/c4-container.md")' <<<"$out")" != "null" ]
}

@test "detect-stack #791: once the C4 pages exist they are existing_artifacts, not gaps (idempotent re-run)" {
  printf '[project]\nname = "x"\nversion = "0.1.0"\n' > pyproject.toml
  mkdir -p docs/architecture
  printf '# ctx\n' > docs/architecture/c4-context.md
  printf '# cont\n' > docs/architecture/c4-container.md
  out=$(bash "$DETECT" 2>/dev/null)
  [ "$(jq -r '.existing_artifacts["docs/architecture/c4-context.md"]' <<<"$out")" = "true" ]
  [ "$(jq -r '.existing_artifacts["docs/architecture/c4-container.md"]' <<<"$out")" = "true" ]
  [ "$(jq -r '.missing_artifacts | index("docs/architecture/c4-context.md")' <<<"$out")" = "null" ]
}

# --- #833: worktree-safe container/project naming -----------------------------
# Inside a git worktree, `basename "$cwd"` is the worktree dir, not the repo —
# which named a seeded container after the worktree (session c2561459). The name
# must derive from the MAIN checkout. Two call sites: the root/docker Dockerfile
# branch, and gradle_project_name's fallback (bootBuildImage/Jib).

@test "detect-stack #833: a root Dockerfile run from a worktree is named by the repo, not the worktree dir" {
  printf 'FROM x\n' > Dockerfile
  git -c user.email=t@e -c user.name=t add -A
  git -c user.email=t@e -c user.name=t commit -qm init
  main_name=$(bash "$DETECT" 2>/dev/null | jq -r '.containers[0].name')
  [ "$main_name" = "$(basename "$WORK")" ]

  wt="$BATS_TEST_TMPDIR/worktree-fizzy-booping-kitten"
  git worktree add -q "$wt" HEAD
  cd "$wt"
  out=$(bash "$DETECT" 2>/dev/null)
  # named after the REPO, identical to the main-checkout run — never the worktree
  [ "$(jq -r '.containers[0].name' <<<"$out")" = "$main_name" ]
  [ "$(jq -r '.containers[0].name' <<<"$out")" != "$(basename "$wt")" ]
}

@test "detect-stack #833: a gradle project with no rootProject.name run from a worktree is named by the repo, not the worktree dir" {
  # no settings.gradle rootProject.name -> gradle_project_name falls back to repo_dir_name
  printf 'plugins {\n  id("org.springframework.boot") version "3.2.0"\n}\n' > build.gradle.kts
  git -c user.email=t@e -c user.name=t add -A
  git -c user.email=t@e -c user.name=t commit -qm init
  main_name=$(bash "$DETECT" 2>/dev/null | jq -r '.containers[0].name')
  [ "$main_name" = "$(basename "$WORK")" ]

  wt="$BATS_TEST_TMPDIR/worktree-zesty-otter"
  git worktree add -q "$wt" HEAD
  cd "$wt"
  out=$(bash "$DETECT" 2>/dev/null)
  [ "$(jq -r '.containers[0].source' <<<"$out")" = "bootBuildImage" ]
  [ "$(jq -r '.containers[0].name' <<<"$out")" = "$main_name" ]
  [ "$(jq -r '.containers[0].name' <<<"$out")" != "$(basename "$wt")" ]
}

@test "detect-stack #833: outside a git repo (State A, pre git-init) a root Dockerfile falls back to the cwd dir name" {
  # exercises repo_dir_name's non-git fallback (else branch): no git repo -> basename "$cwd"
  ng="$BATS_TEST_TMPDIR/nogit-alpha"
  mkdir -p "$ng"
  cd "$ng"
  # Hermetic: stop `git rev-parse` from discovering an ancestor repo if TMPDIR is
  # itself nested inside a checkout (bats-in-Docker with a mounted repo).
  export GIT_CEILING_DIRECTORIES="$BATS_TEST_TMPDIR"
  printf 'FROM x\n' > Dockerfile
  out=$(bash "$DETECT" 2>/dev/null)
  # self-verify the non-git branch was actually taken, then the fallback name
  [ "$(jq -r '.git_initialized' <<<"$out")" = "false" ]
  [ "$(jq -r '.containers[0].name' <<<"$out")" = "nogit-alpha" ]
}

# --- #692 API contracts machinery: detection + conditional gap-fill -----------
# The per-major contracts/vN/ layout must be detected as an OpenAPI surface, and
# the machinery's Spectral ruleset + lint/publish workflows are held out of
# missing_artifacts UNLESS such a surface is present (the same conditional
# pattern as the acceptance stage, #714). The SEED spec (contracts/v1/openapi.yaml)
# is held out UNCONDITIONALLY — it is a scaffold, never blind-gap-filled.

@test "detect-stack #692: a per-major contracts/v1/openapi.yaml is detected as an openapi contract" {
  mkdir -p contracts/v1
  printf 'openapi: 3.1.0\n' > contracts/v1/openapi.yaml
  out=$(bash "$DETECT" 2>/dev/null); rc=$?
  [ "$rc" -eq 0 ]
  [ "$(jq -r '[.contracts[] | select(.type=="openapi") | .evidence] | join(",")' <<<"$out")" = "contracts/v1/openapi.yaml" ]
}

@test "detect-stack #692: two live majors (v1 + v2) are both detected as openapi contracts" {
  mkdir -p contracts/v1 contracts/v2
  printf 'openapi: 3.1.0\n' > contracts/v1/openapi.yaml
  printf 'openapi: 3.1.0\n' > contracts/v2/openapi.yaml
  out=$(bash "$DETECT" 2>/dev/null)
  [ "$(jq -r '[.contracts[] | select(.type=="openapi") | .evidence] | sort | join(",")' <<<"$out")" = "contracts/v1/openapi.yaml,contracts/v2/openapi.yaml" ]
}

@test "detect-stack #692: OpenAPI surface present -> the ruleset + workflows + semver gate ARE missing_artifacts when absent" {
  mkdir -p contracts/v1
  printf 'openapi: 3.1.0\n' > contracts/v1/openapi.yaml
  # only the seed spec exists; the ruleset + workflows + gate do not
  out=$(bash "$DETECT" 2>/dev/null)
  [ "$(jq -r '.missing_artifacts | index(".spectral.yaml")' <<<"$out")" != "null" ]
  [ "$(jq -r '.missing_artifacts | index(".github/workflows/contracts-lint.yml")' <<<"$out")" != "null" ]
  [ "$(jq -r '.missing_artifacts | index(".github/workflows/spec-publish.yml")' <<<"$out")" != "null" ]
  # #693 semver gate (workflow + wrapper) is surfaced on the same signal
  [ "$(jq -r '.missing_artifacts | index(".github/workflows/contracts-semver.yml")' <<<"$out")" != "null" ]
  [ "$(jq -r '.missing_artifacts | index(".github/scripts/check-contracts-semver.sh")' <<<"$out")" != "null" ]
  # #695 CONTRACTS.md policy index is surfaced on the same signal
  [ "$(jq -r '.missing_artifacts | index("CONTRACTS.md")' <<<"$out")" != "null" ]
  # the present seed spec is tracked, and is NEVER a gap (held out unconditionally)
  [ "$(jq -r '.existing_artifacts["contracts/v1/openapi.yaml"]' <<<"$out")" = "true" ]
  [ "$(jq -r '.missing_artifacts | index("contracts/v1/openapi.yaml")' <<<"$out")" = "null" ]
}

@test "detect-stack #692: surface present but ALL machinery present -> nothing re-flagged as a gap (idempotent)" {
  mkdir -p contracts/v1 .github/workflows
  printf 'openapi: 3.1.0\n' > contracts/v1/openapi.yaml
  printf 'extends: ["spectral:oas"]\n' > .spectral.yaml
  printf 'name: Contracts Lint\n' > .github/workflows/contracts-lint.yml
  printf 'name: Spec Publish\n' > .github/workflows/spec-publish.yml
  out=$(bash "$DETECT" 2>/dev/null)
  [ "$(jq -r '.missing_artifacts | index(".spectral.yaml")' <<<"$out")" = "null" ]
  [ "$(jq -r '.missing_artifacts | index(".github/workflows/contracts-lint.yml")' <<<"$out")" = "null" ]
  [ "$(jq -r '.missing_artifacts | index(".github/workflows/spec-publish.yml")' <<<"$out")" = "null" ]
  [ "$(jq -r '.existing_artifacts[".spectral.yaml"]' <<<"$out")" = "true" ]
}

@test "detect-stack #692: seed spec is held out UNCONDITIONALLY even when the surface lives elsewhere" {
  # real spec at api/openapi.yaml, NO contracts/v1/ — the stub must NOT be a gap
  # (blind-rendering it would publish a placeholder as the authoritative contract)
  mkdir -p api
  printf 'openapi: 3.1.0\n' > api/openapi.yaml
  out=$(bash "$DETECT" 2>/dev/null)
  [ "$(jq -r '.missing_artifacts | index("contracts/v1/openapi.yaml")' <<<"$out")" = "null" ]
  # but the surface IS detected, so the ruleset + workflows are legitimate gaps
  [ "$(jq -r '.missing_artifacts | index(".spectral.yaml")' <<<"$out")" != "null" ]
  [ "$(jq -r '.missing_artifacts | index(".github/workflows/spec-publish.yml")' <<<"$out")" != "null" ]
}

@test "detect-stack #692: no OpenAPI surface -> the contracts machinery is held out of missing_artifacts" {
  printf '[project]\nname = "x"\nversion = "0.1.0"\n' > pyproject.toml
  out=$(bash "$DETECT" 2>/dev/null)
  [ "$(jq -r '.missing_artifacts | index("contracts/v1/openapi.yaml")' <<<"$out")" = "null" ]
  [ "$(jq -r '.missing_artifacts | index(".spectral.yaml")' <<<"$out")" = "null" ]
  [ "$(jq -r '.missing_artifacts | index(".github/workflows/contracts-lint.yml")' <<<"$out")" = "null" ]
  [ "$(jq -r '.missing_artifacts | index(".github/workflows/spec-publish.yml")' <<<"$out")" = "null" ]
  [ "$(jq -r '.missing_artifacts | index(".github/workflows/contracts-semver.yml")' <<<"$out")" = "null" ]
  [ "$(jq -r '.missing_artifacts | index(".github/scripts/check-contracts-semver.sh")' <<<"$out")" = "null" ]
  [ "$(jq -r '.missing_artifacts | index("CONTRACTS.md")' <<<"$out")" = "null" ]
}

@test "detect-stack #692: a proto-only surface does NOT trigger the OpenAPI contracts machinery" {
  mkdir -p proto
  printf 'syntax="proto3";\n' > proto/orders.proto
  out=$(bash "$DETECT" 2>/dev/null)
  # proto is a contract, but the openapi-gated machinery stays held out
  [ "$(jq -r '.missing_artifacts | index(".spectral.yaml")' <<<"$out")" = "null" ]
  [ "$(jq -r '.missing_artifacts | index(".github/workflows/spec-publish.yml")' <<<"$out")" = "null" ]
}

# --- #694 live_majors: the multi-major-serving signal -------------------------
# live_majors is the sorted set of contracts/vN/ dirs carrying a canonical
# openapi spec — bootstrap scaffolds an anti-corruption adapter per OLD major
# only when there is more than one. The producer-side adapter skeleton is a
# per-major scaffold seed, never a fixed gap-fill artifact.

@test "detect-stack #694: no OpenAPI surface -> live_majors is []" {
  printf '[project]\nname = "x"\nversion = "0.1.0"\n' > pyproject.toml
  out=$(bash "$DETECT" 2>/dev/null); rc=$?
  [ "$rc" -eq 0 ]
  [ "$(jq -c '.live_majors' <<<"$out")" = "[]" ]
}

@test "detect-stack #694: a single contracts/v1 -> live_majors [\"v1\"]" {
  mkdir -p contracts/v1
  printf 'openapi: 3.1.0\n' > contracts/v1/openapi.yaml
  out=$(bash "$DETECT" 2>/dev/null)
  [ "$(jq -c '.live_majors' <<<"$out")" = '["v1"]' ]
}

@test "detect-stack #694: contracts/v1 + contracts/v2 -> live_majors [\"v1\",\"v2\"] (multi-major)" {
  mkdir -p contracts/v1 contracts/v2
  printf 'openapi: 3.1.0\n' > contracts/v1/openapi.yaml
  printf 'openapi: 3.1.0\n' > contracts/v2/openapi.yaml
  out=$(bash "$DETECT" 2>/dev/null)
  [ "$(jq -c '.live_majors' <<<"$out")" = '["v1","v2"]' ]
  [ "$(jq -r '.live_majors | length' <<<"$out")" -eq 2 ]
}

@test "detect-stack #694: a non-per-major spec (api/openapi.yaml) is NOT a live major" {
  mkdir -p api
  printf 'openapi: 3.1.0\n' > api/openapi.yaml
  out=$(bash "$DETECT" 2>/dev/null)
  # it is still a detected contract, but not a contracts/vN/ live major
  [ "$(jq -c '.live_majors' <<<"$out")" = "[]" ]
  [ "$(jq -r '[.contracts[].evidence] | index("api/openapi.yaml")' <<<"$out")" != "null" ]
}

@test "detect-stack #694: the multi-major adapter skeleton is never a missing/existing artifact" {
  mkdir -p contracts/v1 contracts/v2
  printf 'openapi: 3.1.0\n' > contracts/v1/openapi.yaml
  printf 'openapi: 3.1.0\n' > contracts/v2/openapi.yaml
  out=$(bash "$DETECT" 2>/dev/null)
  # nothing under src/api/ is a gap-fill candidate (it is a per-major scaffold)
  [ "$(jq -r '[.missing_artifacts[] | select(startswith("src/api/"))] | length' <<<"$out")" -eq 0 ]
  [ "$(jq -r '[.existing_artifacts | keys[] | select(startswith("src/api/"))] | length' <<<"$out")" -eq 0 ]
}

@test "detect-stack #694: live_majors is sorted NUMERICALLY (v10 after v2, not lexically)" {
  mkdir -p contracts/v1 contracts/v2 contracts/v10
  for d in v1 v2 v10; do printf 'openapi: 3.1.0\n' > "contracts/$d/openapi.yaml"; done
  out=$(bash "$DETECT" 2>/dev/null)
  [ "$(jq -c '.live_majors' <<<"$out")" = '["v1","v2","v10"]' ]
}

@test "detect-stack #694: a contracts/vN/openapi.json (or .yml) major counts too" {
  mkdir -p contracts/v1 contracts/v3
  printf 'openapi: 3.1.0\n' > contracts/v1/openapi.json
  printf 'openapi: 3.1.0\n' > contracts/v3/openapi.yml
  out=$(bash "$DETECT" 2>/dev/null)
  [ "$(jq -c '.live_majors' <<<"$out")" = '["v1","v3"]' ]
}

@test "detect-stack #694: a non-canonical filename in a vN dir is a contract but NOT a live major" {
  mkdir -p contracts/v4
  printf 'openapi: 3.1.0\n' > contracts/v4/orders.openapi.yaml
  out=$(bash "$DETECT" 2>/dev/null)
  [ "$(jq -c '.live_majors' <<<"$out")" = "[]" ]
  [ "$(jq -r '[.contracts[].evidence] | index("contracts/v4/orders.openapi.yaml")' <<<"$out")" != "null" ]
}

@test "detect-stack #694: live_majors does not require jq (core output degrades gracefully without it)" {
  mkdir -p contracts/v1 contracts/v2
  printf 'openapi: 3.1.0\n' > contracts/v1/openapi.yaml
  printf 'openapi: 3.1.0\n' > contracts/v2/openapi.yaml
  # run detection with jq removed from PATH; the JSON (incl. live_majors) must
  # still be produced (json_str-built, no jq dependency in the core output)
  out=$(PATH=/usr/bin:/bin bash "$DETECT" 2>/dev/null); rc=$?
  [ "$rc" -eq 0 ]
  # parse with the real jq (back on PATH) to assert the field is correct JSON
  [ "$(jq -c '.live_majors' <<<"$out")" = '["v1","v2"]' ]
}

# --- JavaScript detection (#729, slice 1 of #683) ----------------------------
# The token was renamed typescript -> javascript; package.json is the primary
# marker, tsconfig.json / jsconfig.json strengthen it.

@test "detect-stack #729: package.json -> javascript token (never typescript)" {
  printf '{ "name": "x", "version": "0.1.0" }\n' > package.json
  out=$(bash "$DETECT" 2>/dev/null); rc=$?
  [ "$rc" -eq 0 ]
  [ "$(jq -r '.languages | index("javascript")' <<<"$out")" != "null" ]
  [ "$(jq -r '.languages | index("typescript")' <<<"$out")" = "null" ]
}

@test "detect-stack #1123: a javascript repo is never missing the mfe-contract package" {
  printf '{ "name": "x", "version": "0.1.0" }\n' > package.json
  out=$(bash "$DETECT" 2>/dev/null)
  [ "$(jq -r '.languages | index("javascript")' <<<"$out")" != "null" ]
  # the template ships beside the javascript fragments, but only the composition
  # repo renders it (#1899), so no gap-fill may ever write it
  [ "$(jq -r '[.missing_artifacts[] | select(startswith("mfe-contract/"))] | length' <<<"$out")" -eq 0 ]
  # ...nor its publish workflow, which ships beside it (#1899)
  [ "$(jq -r '[.missing_artifacts[] | select(. == ".github/workflows/mfe-contract-publish.yml")] | length' <<<"$out")" -eq 0 ]
}

@test "detect-stack #1899: a composition repo's published mfe-contract/package.json is not a language" {
  printf 'apiVersion: claude-workspace/v1\n' > .claude-workspace.yaml
  mkdir -p mfe-contract
  printf '{ "name": "@acme/mfe-contract", "version": "1.0.0" }\n' > mfe-contract/package.json
  out=$(bash "$DETECT" 2>/dev/null)
  [ "$(jq -c '.languages' <<<"$out")" = '[]' ]
}

@test "detect-stack #1899: a composition repo still detects a javascript marker outside mfe-contract/" {
  printf 'apiVersion: claude-workspace/v1\n' > .claude-workspace.yaml
  mkdir -p mfe-contract apps/web
  printf '{ "name": "@acme/mfe-contract", "version": "1.0.0" }\n' > mfe-contract/package.json
  printf '{ "name": "web", "version": "0.1.0" }\n' > apps/web/package.json
  out=$(bash "$DETECT" 2>/dev/null)
  [ "$(jq -c '.languages' <<<"$out")" = '["javascript"]' ]
}

@test "detect-stack #1899: a composition repo prunes only the root mfe-contract/, never a nested one" {
  printf 'apiVersion: claude-workspace/v1\n' > .claude-workspace.yaml
  mkdir -p apps/web/mfe-contract
  printf '{ "name": "@acme/mfe-contract", "version": "1.0.0" }\n' > apps/web/mfe-contract/package.json
  out=$(bash "$DETECT" 2>/dev/null)
  [ "$(jq -c '.languages' <<<"$out")" = '["javascript"]' ]
}

@test "detect-stack #1899: outside a composition repo, mfe-contract/package.json is still a javascript marker" {
  mkdir -p mfe-contract
  printf '{ "name": "@acme/mfe-contract", "version": "1.0.0" }\n' > mfe-contract/package.json
  out=$(bash "$DETECT" 2>/dev/null)
  [ "$(jq -c '.languages' <<<"$out")" = '["javascript"]' ]
}

# --- #2930: the repo-root tests/acceptance/ harness tree is not a language ---
# The pipeline writes acceptance harnesses under tests/acceptance/<surface>/
# (#243). A GitOps repo whose only JavaScript was a Playwright harness detected
# as javascript, so resolve-issue loaded the javascript profile and panel.

@test "detect-stack #2930: a kubernetes repo whose only package.json is an acceptance harness detects no language" {
  printf 'resources: []\n' > kustomization.yaml
  mkdir -p tests/acceptance/web-ui
  printf '{ "name": "web-ui-acceptance", "devDependencies": { "@playwright/test": "1.48.0" } }\n' \
    > tests/acceptance/web-ui/package.json
  out=$(bash "$DETECT" 2>/dev/null)
  [ "$(jq -c '.languages' <<<"$out")" = '[]' ]
  [ "$(jq -r '.is_kubernetes' <<<"$out")" = "true" ]
}

@test "detect-stack #2930: a nested frontend/package.json is still javascript" {
  mkdir -p frontend
  printf '{ "name": "frontend", "version": "0.1.0" }\n' > frontend/package.json
  out=$(bash "$DETECT" 2>/dev/null)
  [ "$(jq -c '.languages' <<<"$out")" = '["javascript"]' ]
}

@test "detect-stack #2930: a kubernetes repo with a root package.json is still javascript" {
  printf 'resources: []\n' > kustomization.yaml
  printf '{ "name": "ops-console", "version": "0.1.0" }\n' > package.json
  mkdir -p tests/acceptance/web-ui
  printf '{ "name": "web-ui-acceptance" }\n' > tests/acceptance/web-ui/package.json
  out=$(bash "$DETECT" 2>/dev/null)
  [ "$(jq -c '.languages' <<<"$out")" = '["javascript"]' ]
}

@test "detect-stack #2930: a go module with an acceptance harness package.json is go alone" {
  printf 'module github.com/acme/ledger\n\ngo 1.23\n' > go.mod
  mkdir -p tests/acceptance/web
  printf '{ "name": "ledger-web-acceptance" }\n' > tests/acceptance/web/package.json
  out=$(bash "$DETECT" 2>/dev/null)
  [ "$(jq -c '.languages' <<<"$out")" = '["go"]' ]
}

@test "detect-stack #2930: every language's marker under the root tests/acceptance/ is pruned" {
  mkdir -p tests/acceptance/cli tests/acceptance/rest
  printf 'pytest==8.3.3\n' > tests/acceptance/cli/requirements.txt
  printf 'plugins { java }\n' > tests/acceptance/rest/build.gradle.kts
  printf '{ "name": "harness" }\n' > tests/acceptance/package.json
  out=$(bash "$DETECT" 2>/dev/null)
  [ "$(jq -c '.languages' <<<"$out")" = '[]' ]
}

@test "detect-stack #2930: a nested services/api/tests/acceptance/ is not pruned" {
  mkdir -p services/api/tests/acceptance
  printf '{ "name": "api-acceptance" }\n' > services/api/tests/acceptance/package.json
  out=$(bash "$DETECT" 2>/dev/null)
  [ "$(jq -c '.languages' <<<"$out")" = '["javascript"]' ]
}

@test "detect-stack #2930: ARCHITECTURE.md records the trees that are never language markers" {
  local arch="$REPO_ROOT/ARCHITECTURE.md" flat
  flat="$(awk '/^### Primary \/ auxiliary model$/{f=1;next} f&&/^### /{exit} f' "$arch" | tr '\n' ' ')"
  contains "$flat" "A detected language comes from a marker file outside the trees the pipeline itself writes."
  contains "$flat" 'A `templates/` payload, a composition repo'"'"'s root `mfe-contract/`, a git-ignored file and the repo-root `tests/acceptance/` harness tree are never language markers, so an acceptance harness never changes what a repo is detected as'
  contains "$flat" 'a nested `services/api/tests/acceptance/` or a root `tests/e2e/` still counts'
}

@test "detect-stack #2930: a root tests/e2e/package.json is not pruned" {
  mkdir -p tests/e2e
  printf '{ "name": "e2e" }\n' > tests/e2e/package.json
  out=$(bash "$DETECT" 2>/dev/null)
  [ "$(jq -c '.languages' <<<"$out")" = '["javascript"]' ]
}

@test "detect-stack #1124: a javascript repo is never missing the react-shell overlay" {
  printf '{ "name": "x", "version": "0.1.0" }\n' > package.json
  out=$(bash "$DETECT" 2>/dev/null)
  [ "$(jq -r '.languages | index("javascript")' <<<"$out")" != "null" ]
  # §3k.7 offers the shell only to a repo that already has src/shell/loader.ts,
  # so the generic gap-fill list must never carry the overlay's template paths
  [ "$(jq -r '[.missing_artifacts[] | select(startswith("react-shell/"))] | length' <<<"$out")" -eq 0 ]
}

@test "detect-stack #1939: a javascript repo is never missing the react-canvas overlay" {
  printf '{ "name": "x", "version": "0.1.0" }\n' > package.json
  out=$(bash "$DETECT" 2>/dev/null)
  [ "$(jq -r '.languages | index("javascript")' <<<"$out")" != "null" ]
  # §3k.8 offers a State D gap-fill only to a repo that has src/canvas/canvas.ts
  [ "$(jq -r '[.missing_artifacts[] | select(startswith("react-canvas/"))] | length' <<<"$out")" -eq 0 ]
}

@test "detect-stack #1125: a javascript repo is never missing the react-remote overlay" {
  printf '{ "name": "x", "version": "0.1.0" }\n' > package.json
  out=$(bash "$DETECT" 2>/dev/null)
  [ "$(jq -r '.languages | index("javascript")' <<<"$out")" != "null" ]
  # §3k.9 offers a State D gap-fill only to a repo that has src/remote/entry.tsx
  [ "$(jq -r '[.missing_artifacts[] | select(startswith("react-remote/"))] | length' <<<"$out")" -eq 0 ]
}

@test "detect-stack #1126: a javascript repo is never missing the mfe-conformance check" {
  printf '{ "name": "x", "version": "0.1.0" }\n' > package.json
  out=$(bash "$DETECT" 2>/dev/null)
  [ "$(jq -r '.languages | index("javascript")' <<<"$out")" != "null" ]
  # §3k.10 renders the check only for a repo carrying src/remote/entry.tsx
  [ "$(jq -r '[.missing_artifacts[] | select(startswith("mfe-conformance/"))] | length' <<<"$out")" -eq 0 ]
}

@test "detect-stack #2513: a javascript repo is never missing the unwired Makefile or gate" {
  printf '{ "name": "x", "version": "0.1.0" }\n' > package.json
  out=$(bash "$DETECT" 2>/dev/null)
  [ "$(jq -r '.languages | index("javascript")' <<<"$out")" != "null" ]
  # #2515 wires the javascript Makefile and gate; until then they are no gap
  [ "$(jq -r '.missing_artifacts | index("Makefile")' <<<"$out")" = "null" ]
  [ "$(jq -r '.missing_artifacts | index("scripts/javascript-gate.zsh")' <<<"$out")" = "null" ]
}

@test "detect-stack #3417: a javascript repo is never missing the prettierignore fragment" {
  printf '{ "name": "x", "version": "0.1.0" }\n' > package.json
  out=$(bash "$DETECT" 2>/dev/null)
  # the javascript tree was collected: .nvmrc is a gap, so the check below is not vacuous
  [ "$(jq -r '.missing_artifacts | index(".nvmrc")' <<<"$out")" != "null" ]
  # §3d merges the fragment into .prettierignore; it is never rendered at the root
  [ "$(jq -r '.missing_artifacts | index("prettierignore")' <<<"$out")" = "null" ]
}

@test "detect-stack #2887: a go repo is never missing the identity payload" {
  printf 'module example.com/svc\n\ngo 1.25\n' > go.mod
  printf 'package main\n\nfunc main() {}\n' > main.go
  out=$(bash "$DETECT" 2>/dev/null)
  [ "$(jq -r '.languages | index("go")' <<<"$out")" != "null" ]
  # the go tree was collected: its Makefile is a gap, so the check below is not vacuous
  [ "$(jq -r '.missing_artifacts | index("Makefile")' <<<"$out")" != "null" ]
  # the Go identity block places the payload as a State D adoption gap, never at the root
  [ "$(jq -r '[.missing_artifacts[] | select(startswith("identity/"))] | length' <<<"$out")" -eq 0 ]
}

@test "detect-stack #729: tsconfig.json alone also detects javascript (never typescript)" {
  printf '{ "compilerOptions": {} }\n' > tsconfig.json
  out=$(bash "$DETECT" 2>/dev/null); rc=$?
  [ "$rc" -eq 0 ]
  [ "$(jq -r '.languages | index("javascript")' <<<"$out")" != "null" ]
  [ "$(jq -r '.languages | index("typescript")' <<<"$out")" = "null" ]
}

@test "detect-stack #729: jsconfig.json (pure-JS repo) detects javascript (never typescript)" {
  printf '{ "compilerOptions": {} }\n' > jsconfig.json
  out=$(bash "$DETECT" 2>/dev/null); rc=$?
  [ "$rc" -eq 0 ]
  [ "$(jq -r '.languages | index("javascript")' <<<"$out")" != "null" ]
  [ "$(jq -r '.languages | index("typescript")' <<<"$out")" = "null" ]
}

@test "detect-stack #729: no JS markers -> javascript not detected" {
  printf '[project]\nname = "x"\nversion = "0.1.0"\n' > pyproject.toml
  out=$(bash "$DETECT" 2>/dev/null)
  [ "$(jq -r '.languages | index("javascript")' <<<"$out")" = "null" ]
}

# --- #976: template-payload markers are NOT project language markers ---------
# A generator repo (this plugin repo above all) ships template files that ARE
# marker files under a `templates/` payload tree. Counting them detected the
# plugin repo itself as python+javascript, so the §3.5 review loop dispatched
# the python panel instead of development-claude-plugin:review. detect_lang now
# prunes any `templates/` directory.

@test "detect-stack #976: markers under templates/ are NOT counted as languages" {
  mkdir -p templates/languages/python/ops-api templates/languages/javascript
  printf 'flask\n' > templates/languages/python/ops-api/requirements.txt
  printf '{ "compilerOptions": {} }\n' > templates/languages/javascript/tsconfig.json
  out=$(bash "$DETECT" 2>/dev/null); rc=$?
  [ "$rc" -eq 0 ]
  [ "$(jq -r '.languages | index("python")' <<<"$out")" = "null" ]
  [ "$(jq -r '.languages | index("javascript")' <<<"$out")" = "null" ]
  [ "$(jq -c '.languages' <<<"$out")" = '[]' ]
}

@test "detect-stack #976: a genuine root marker still detects despite a templates/ payload" {
  # Root-level pyproject is real project source; the templates/ payload must not
  # add a spurious javascript token.
  printf '[project]\nname = "x"\nversion = "0.1.0"\n' > pyproject.toml
  mkdir -p templates/languages/javascript
  printf '{ "compilerOptions": {} }\n' > templates/languages/javascript/tsconfig.json
  out=$(bash "$DETECT" 2>/dev/null); rc=$?
  [ "$rc" -eq 0 ]
  [ "$(jq -r '.languages | index("python")' <<<"$out")" != "null" ]
  [ "$(jq -r '.languages | index("javascript")' <<<"$out")" = "null" ]
}

@test "detect-stack #976: nested templates/ (e.g. skills/bootstrap/templates) is pruned" {
  # Mirror this repo's real layout: the payload lives deep under the tree, not at
  # the repo root, so the prune must match a templates/ dir at any depth.
  mkdir -p development/skills/bootstrap/templates/languages/python/ops-api
  printf 'flask\n' > development/skills/bootstrap/templates/languages/python/ops-api/requirements.txt
  out=$(bash "$DETECT" 2>/dev/null); rc=$?
  [ "$rc" -eq 0 ]
  [ "$(jq -r '.languages | index("python")' <<<"$out")" = "null" ]
}

@test "detect-stack #976: the real repo shape (.claude-plugin marker + templates payload) -> languages [] AND is_claude_plugin true" {
  # Mirror this plugin repo: a .claude-plugin marker co-present with template
  # payloads. This is the combined state the §3.5 review dispatch keys on.
  mkdir -p .claude-plugin templates/languages/python/ops-api templates/languages/javascript
  printf '{ "name": "fam" }\n' > .claude-plugin/marketplace.json
  printf 'flask\n' > templates/languages/python/ops-api/requirements.txt
  printf '{ "compilerOptions": {} }\n' > templates/languages/javascript/tsconfig.json
  out=$(bash "$DETECT" 2>/dev/null); rc=$?
  [ "$rc" -eq 0 ]
  [ "$(jq -c '.languages' <<<"$out")" = '[]' ]
  [ "$(jq -r '.is_claude_plugin' <<<"$out")" = "true" ]
}

@test "detect-stack #976: a similarly-named directory (report-templates) is NOT pruned" {
  # The exact-component match '*/templates' must not prune a dir whose name only
  # CONTAINS 'templates'; a regression loosening the glob to '*templates*' would
  # over-prune and drop a real marker.
  mkdir -p tools/report-templates
  printf '[project]\nname = "x"\nversion = "0.1.0"\n' > tools/report-templates/pyproject.toml
  out=$(bash "$DETECT" 2>/dev/null); rc=$?
  [ "$rc" -eq 0 ]
  [ "$(jq -r '.languages | index("python")' <<<"$out")" != "null" ]
}

@test "detect-stack #976: a genuine root JS marker still detects despite a templates/ JS payload" {
  # Symmetric to the python survival test — a root package.json survives while a
  # templates/ JS payload is ignored, and javascript appears exactly once.
  printf '{ "name": "x", "version": "0.1.0" }\n' > package.json
  mkdir -p templates/languages/javascript
  printf '{ "compilerOptions": {} }\n' > templates/languages/javascript/tsconfig.json
  out=$(bash "$DETECT" 2>/dev/null); rc=$?
  [ "$rc" -eq 0 ]
  [ "$(jq -r '[.languages[] | select(. == "javascript")] | length' <<<"$out")" = "1" ]
}

@test "detect-stack #976: java version is NOT read from a templates/ payload (order-independent)" {
  # The templates prune must extend to the build-metadata scan (#258 reliability).
  # Make the assertion independent of find's enumeration order: the REAL root
  # build carries NO version pin (so the default 21 / source=default applies),
  # while the templates payload holds the ONLY parseable pin, of(8). With the
  # prune working, version=21 / source=default. If the prune regresses, the
  # template's 8 becomes the only parseable version (source=parsed) regardless of
  # which file find lists first — so this fails unambiguously on a regression.
  printf 'plugins {\n  java\n}\n' > build.gradle.kts
  printf "rootProject.name = 'x'\n" > settings.gradle.kts
  mkdir -p templates/languages/java
  printf 'java {\n  toolchain {\n    languageVersion = JavaLanguageVersion.of(8)\n  }\n}\n' > templates/languages/java/build.gradle.kts
  out=$(bash "$DETECT" 2>/dev/null); rc=$?
  [ "$rc" -eq 0 ]
  [ "$(jq -r '.languages | index("java")' <<<"$out")" != "null" ]
  [ "$(jq -r .language_meta.java.version <<<"$out")" = "21" ]
  [ "$(jq -r .language_meta.java.version_source <<<"$out")" = "default" ]
}

@test "detect-stack #976: swift version is NOT read from a templates/ payload (order-independent)" {
  # Swift twin of the Java metadata-prune test — the Swift build-metadata scan
  # carries the same #258 reliability contract. Unlike Java (which greps an
  # aggregated -print list), the Swift version source is package_swift = a single
  # `-print -quit` file, so a competing root Package.swift would make the mutant
  # kill filesystem-order-dependent. Make the templates Package.swift the ONLY
  # Package.swift and detect the root as Swift via a root .xcodeproj: with the
  # prune working, package_swift is empty and the (SWIFT_VERSION-free) root pbxproj
  # yields the default 6.0 / source=default; with the prune removed, package_swift
  # DETERMINISTICALLY resolves to the templates file -> 5.5 / source=parsed,
  # failing this test on every filesystem.
  mkdir -p App.xcodeproj templates/languages/swift
  : > App.xcodeproj/project.pbxproj
  printf '// swift-tools-version:5.5\nimport PackageDescription\nlet package = Package(name: "tmpl")\n' > templates/languages/swift/Package.swift
  out=$(bash "$DETECT" 2>/dev/null); rc=$?
  [ "$rc" -eq 0 ]
  [ "$(jq -r '.languages | index("swift")' <<<"$out")" != "null" ]
  [ "$(jq -r .language_meta.swift.version <<<"$out")" = "6.0" ]
  [ "$(jq -r .language_meta.swift.version_source <<<"$out")" = "default" ]
}

@test "detect-stack #976: java version is NOT read from a templates/ pom payload (order-independent)" {
  # Cover the pom_files templates prune too: a gradle-first repo whose root build
  # declares no version falls through to Maven compiler properties (version step
  # 4). The REAL root gradle build carries no pin (default 21 / source=default);
  # the templates payload pom.xml holds the ONLY parseable version (release 8).
  # With the pom_files prune working the template pom is ignored -> 21 / default;
  # a prune regression makes 8 the only parseable version (source=parsed).
  printf 'plugins {\n  java\n}\n' > build.gradle.kts
  printf "rootProject.name = 'x'\n" > settings.gradle.kts
  mkdir -p templates/languages/java
  printf '<project><properties><maven.compiler.release>8</maven.compiler.release></properties></project>\n' > templates/languages/java/pom.xml
  out=$(bash "$DETECT" 2>/dev/null); rc=$?
  [ "$rc" -eq 0 ]
  [ "$(jq -r '.languages | index("java")' <<<"$out")" != "null" ]
  [ "$(jq -r .language_meta.java.version <<<"$out")" = "21" ]
  [ "$(jq -r .language_meta.java.version_source <<<"$out")" = "default" ]
}

@test "detect-stack #976: a repo dir literally named 'templates' still detects its root language (-mindepth 1 guard)" {
  # -path '*/templates' -prune would match the search root itself; -mindepth 1
  # skips depth 0 so a repo checked out as 'templates/' is still descended into.
  tdir="$BATS_TEST_TMPDIR/templates"
  mkdir -p "$tdir"
  cd "$tdir"
  git init -q
  printf '[project]\nname = "x"\nversion = "0.1.0"\n' > pyproject.toml
  out=$(bash "$DETECT" 2>/dev/null); rc=$?
  [ "$rc" -eq 0 ]
  [ "$(jq -r '.languages | index("python")' <<<"$out")" != "null" ]
}

@test "detect-stack #976: in a 'templates'-named repo the METADATA finds still read the real root build (-mindepth 1 guard)" {
  # The -mindepth 1 guard must hold on the language-metadata finds too, not only
  # detect_lang. In a repo whose dir basename is literally 'templates', a metadata
  # find missing -mindepth 1 would match '*/templates' at depth 0 and prune the
  # whole tree, silently degrading version_source to "default" (a #258 regression)
  # even though the language is still detected. Assert the metadata is PARSED from
  # the real pinned root build for both Java and Swift.
  tdir="$BATS_TEST_TMPDIR/templates"
  mkdir -p "$tdir"
  cd "$tdir"
  git init -q
  printf 'plugins {\n  java\n}\njava {\n  toolchain {\n    languageVersion = JavaLanguageVersion.of(21)\n  }\n}\n' > build.gradle.kts
  printf "rootProject.name = 'x'\n" > settings.gradle.kts
  printf '// swift-tools-version:6.0\nimport PackageDescription\nlet package = Package(name: "x")\n' > Package.swift
  out=$(bash "$DETECT" 2>/dev/null); rc=$?
  [ "$rc" -eq 0 ]
  [ "$(jq -r '.languages | index("java")' <<<"$out")" != "null" ]
  [ "$(jq -r .language_meta.java.version <<<"$out")" = "21" ]
  [ "$(jq -r .language_meta.java.version_source <<<"$out")" = "parsed" ]
  [ "$(jq -r .language_meta.java.build_system <<<"$out")" = "gradle" ]
  [ "$(jq -r '.languages | index("swift")' <<<"$out")" != "null" ]
  [ "$(jq -r .language_meta.swift.version <<<"$out")" = "6.0" ]
  [ "$(jq -r .language_meta.swift.version_source <<<"$out")" = "parsed" ]
}

# --- #1153: the `kubernetes` topic marker (`is_kubernetes`) -------------------
#
# This key is the FALLBACK repo_type signal review-dispatch.zsh reads
# (`jq -r '.is_kubernetes // false'`), so a regression here does not crash — it
# degrades to `false`, and every GitOps repo escalates as `unsupported_repo_type`
# instead of reaching its review panel. tests/kubernetes-topic-marker.bats holds
# this recipe to its three siblings by comparing extracted TOKENS, and
# tests/review-dispatch.bats stubs detect-stack out entirely, so neither of them
# ever EXECUTES this block. These tests do — the producer half of that contract.

k8s_detect() { bash "$DETECT" 2>/dev/null | jq -r .is_kubernetes; }

@test "detect-stack #1153: a Helm Chart.yaml makes the repo kubernetes" {
  mkdir -p charts/app
  printf 'apiVersion: v2\nname: app\nversion: 0.1.0\n' > charts/app/Chart.yaml
  [ "$(k8s_detect)" = "true" ]
}

@test "detect-stack #1153: each of the three Kustomize spellings fires the marker" {
  # kustomize accepts all three; recognising only kustomization.yaml would leave
  # the other two shapes of repo undetected
  local spelling
  for spelling in kustomization.yaml kustomization.yml Kustomization; do
    rm -rf "$WORK"/*; cd "$WORK"
    printf 'resources:\n  - deployment.yaml\n' > "$spelling"
    [ "$(k8s_detect)" = "true" ]
  done
}

@test "detect-stack #1153: an argoproj.io resource fires the marker with no chart present" {
  # the content half of the marker — a GitOps repo may hold only Argo CD
  # Application manifests, with no chart and no kustomization anywhere
  mkdir -p argocd
  printf 'apiVersion: argoproj.io/v1alpha1\nkind: Application\nmetadata:\n  name: app\n' > argocd/app.yaml
  [ "$(k8s_detect)" = "true" ]
}

@test "detect-stack #1153: an argoproj.io resource written as .yml also fires" {
  # the grep carries --include for BOTH extensions; dropping .yml would report a
  # .yml-only Argo repo as manifest-free
  mkdir -p argocd
  printf 'apiVersion: argoproj.io/v1alpha1\nkind: AppProject\n' > argocd/proj.yml
  [ "$(k8s_detect)" = "true" ]
}

@test "detect-stack #1153: an empty repo is NOT kubernetes" {
  [ "$(k8s_detect)" = "false" ]
}

@test "detect-stack #1153: an unrelated YAML-bearing repo is NOT kubernetes" {
  # the marker is deliberately NOT "any YAML with apiVersion", which would match
  # a workflow file or an OpenAPI document in half the repos in existence
  mkdir -p .github/workflows
  printf 'name: ci\non: [push]\njobs:\n  a:\n    runs-on: ubuntu-latest\n' > .github/workflows/ci.yml
  printf 'openapi: 3.0.0\ninfo:\n  title: x\n  version: "1"\n' > openapi.yaml
  [ "$(k8s_detect)" = "false" ]
}

@test "detect-stack #1153: argoproj.io mentioned in PROSE does not fire the marker" {
  # the --include globs narrow the grep to YAML; without them any README
  # discussing Argo CD would mark the repo kubernetes
  printf '# Notes\n\nWe deploy with argoproj.io Applications elsewhere.\n' > README.md
  printf 'argoproj.io is the Argo CD API group.\n' > notes.txt
  [ "$(k8s_detect)" = "false" ]
}

@test "detect-stack #1153: charts under every pruned tree are ignored" {
  # vendored/generated trees are not this repo's deployables; a chart inside
  # node_modules or a template directory must not make the repo a GitOps repo
  local pruned
  for pruned in node_modules vendor templates .git; do
    rm -rf "$WORK"/*; rm -rf "$WORK"/.git; cd "$WORK"; git init -q
    mkdir -p "$pruned/pkg"
    printf 'apiVersion: v2\nname: x\nversion: 0.1.0\n' > "$pruned/pkg/Chart.yaml"
    [ "$(k8s_detect)" = "false" ]
  done
}

@test "detect-stack #1153: argoproj.io under every pruned tree is ignored" {
  # all four --exclude-dir values, not just one: testing a single directory
  # leaves the other three pinned only TEXTUALLY (by the parity oracle in
  # kubernetes-topic-marker.bats) and behaviourally dependent on the sibling
  # suite's coverage of the SKILL recipe rather than on this copy
  local pruned
  for pruned in node_modules vendor templates .git; do
    rm -rf "$WORK"/*; rm -rf "$WORK"/.git; cd "$WORK"; git init -q
    mkdir -p "$pruned/dep"
    printf 'apiVersion: argoproj.io/v1alpha1\nkind: Application\n' > "$pruned/dep/app.yaml"
    [ "$(k8s_detect)" = "false" ]
  done
}

@test "detect-stack #1153: a DIRECTORY named like a manifest is not a manifest" {
  # the `! -type d` guard: `Kustomization/` is a directory someone happened to
  # name that way, not a kustomize manifest
  mkdir -p Kustomization
  [ "$(k8s_detect)" = "false" ]
}

@test "detect-stack #1153: a SYMLINKED manifest still counts" {
  # the other half of `! -type d`: find does not follow symlinks, so the link is
  # type `l` and `-type f` (the tempting simplification) would drop it.
  # The link TARGET is deliberately not itself named Chart.yaml — otherwise
  # `-name Chart.yaml` matches the real file too and the test passes under the
  # very mutation it exists to catch.
  mkdir -p shared charts/app
  printf 'apiVersion: v2\nname: app\nversion: 0.1.0\n' > shared/chart-source.yaml
  ln -s ../../shared/chart-source.yaml charts/app/Chart.yaml
  [ -L charts/app/Chart.yaml ]
  [ "$(k8s_detect)" = "true" ]
}

@test "detect-stack #1153: a repo whose own directory is named 'templates' still detects its chart" {
  # the prune substrings must test REPO-RELATIVE paths. With an absolute prefix,
  # a checkout living under a directory named templates/ (or vendor/, or
  # node_modules/) would filter every hit and report itself manifest-free —
  # the same hazard the #976 language tests pin for the -mindepth 1 guard.
  tdir="$BATS_TEST_TMPDIR/templates"
  mkdir -p "$tdir/charts/app"
  cd "$tdir"
  git init -q
  printf 'apiVersion: v2\nname: app\nversion: 0.1.0\n' > charts/app/Chart.yaml
  [ "$(k8s_detect)" = "true" ]
}

@test "detect-stack #1153: a repo named like a pruned dir still detects an argoproj-only tree" {
  # the grep half of the same hazard, and a sharper one: GNU grep's
  # --exclude-dir skips any COMMAND-LINE directory whose name matches, so
  # grepping "$cwd" rather than `.` would skip such a repo in its ENTIRETY.
  # Looped over every --exclude-dir token, so the test name is true of each.
  local base tdir
  for base in templates vendor node_modules; do
    tdir="$BATS_TEST_TMPDIR/argo-$base/$base"
    mkdir -p "$tdir/argocd"
    cd "$tdir"
    git init -q
    printf 'apiVersion: argoproj.io/v1alpha1\nkind: Application\n' > argocd/app.yaml
    [ "$(basename "$PWD")" = "$base" ]
    [ "$(k8s_detect)" = "true" ]
  done
}

@test "detect-stack #1153: is_kubernetes is a JSON boolean, not a string" {
  # review-dispatch.zsh compares the jq -r output to the literal "true"; a
  # quoted "true" would still read true there, but a consumer using `jq -e
  # .is_kubernetes` on a string would silently accept "false" as truthy
  mkdir -p charts/app
  printf 'apiVersion: v2\nname: app\nversion: 0.1.0\n' > charts/app/Chart.yaml
  out=$(bash "$DETECT" 2>/dev/null)
  [ "$(jq -r '.is_kubernetes | type' <<<"$out")" = "boolean" ]
}

@test "detect-stack #1153: the kubernetes marker does not disturb language detection" {
  # the marker is language-agnostic and composes: a Go service that also ships a
  # chart must still detect as go, or the topic would cannibalise the language
  printf 'module example.com/x\n\ngo 1.23\n' > go.mod
  mkdir -p charts/app
  printf 'apiVersion: v2\nname: app\nversion: 0.1.0\n' > charts/app/Chart.yaml
  out=$(bash "$DETECT" 2>/dev/null); rc=$?
  [ "$rc" -eq 0 ]
  [ "$(jq -r '.languages | index("go")' <<<"$out")" != "null" ]
  [ "$(jq -r .is_kubernetes <<<"$out")" = "true" ]
}

@test "detect-stack #1153: the marker survives an unreadable subtree under errexit" {
  # detect-stack.sh runs under `set -euo pipefail`, and this recipe depends on
  # `2>/dev/null` on BOTH halves plus each search's status captured as
  # `&& rc=0 || rc=$?` (never a blanket `|| true`, #1177/#1428) to survive one
  # unreadable directory. The parity oracles in kubernetes-topic-marker.bats
  # compare only -name / prune / --exclude-dir / --include tokens, so they are
  # blind to those guards — drop one and detect-stack aborts non-zero on any
  # repo containing an unreadable subtree, review-dispatch's `plan` exits 1 and
  # bootstrap breaks with it, all with the suite green. The sibling suite pins
  # exactly this for the other three copies of the recipe.
  if [ "$(id -u)" -eq 0 ]; then
    skip "root reads every directory, so the guard cannot be exercised"
  fi
  mkdir -p charts/app locked
  printf 'apiVersion: v2\nname: app\nversion: 0.1.0\n' > charts/app/Chart.yaml
  # A readable .tf so the OPENTOFU marker also reaches a verdict (#1160). Since
  # that second refusing marker landed, a fixture leaving ANY marker unresolvable
  # aborts the whole script — so a test pinning ONE marker's tolerance must leave
  # the others resolvable, or it stops testing what its title says and starts
  # testing the other marker's refusal.
  printf 'provider "aws" {}\n' > main.tf
  chmod 000 locked
  # `run` rather than `out=$(...)`: bats runs bodies under errexit, so the exact
  # regression this test guards would abort before the chmod and strand a
  # mode-000 directory bats cannot clean up (#1177)
  run bash "$DETECT"
  chmod 755 locked   # restore BEFORE asserting, so a failure still cleans up
  [ "$status" -eq 0 ]
  [ "$(jq -r .is_kubernetes <<<"$output")" = "true" ]
}

@test "detect-stack #1153: an argoproj-only repo survives an unreadable subtree too" {
  # the grep half of the same guard — its `2>/dev/null` is a separate token from
  # the find half's, so a deletion of either must red somewhere
  if [ "$(id -u)" -eq 0 ]; then
    skip "root reads every directory, so the guard cannot be exercised"
  fi
  mkdir -p argocd locked
  printf 'apiVersion: argoproj.io/v1alpha1\nkind: Application\n' > argocd/app.yaml
  # a readable .tf for the same reason as the test above (#1160): the opentofu
  # marker must reach a verdict, or its refusal — not the argoproj half — is
  # what this test would be measuring
  printf 'provider "aws" {}\n' > main.tf
  chmod 000 locked
  # `run`, same errexit-restore reason as the test above (#1177)
  run bash "$DETECT"
  chmod 755 locked
  [ "$status" -eq 0 ]
  [ "$(jq -r .is_kubernetes <<<"$output")" = "true" ]
}

@test "detect-stack #1177: an unreadable subtree with NO marker fails loudly" {
  # the two tests above pin the tolerant half — a search that hit a locked
  # directory but still FOUND something answers true. This pins the other half.
  # With nothing found, `is_kubernetes: false` would assert a completed search
  # that never completed, and the JSON has no third state to say so — so the
  # script refuses to answer at all: a non-zero exit and a named message on
  # stderr. Reverting to `|| true` makes this a silent, confident false.
  if [ "$(id -u)" -eq 0 ]; then
    skip "root reads every directory, so the guard cannot be exercised"
  fi
  mkdir -p locked
  chmod 000 locked
  # --separate-stderr, like the three sibling suites: it lets the assertion be
  # "stdout is EMPTY" rather than "one key is absent from the merged streams",
  # which would still pass for a regression emitting a partial document
  run --separate-stderr bash "$DETECT"
  chmod 755 locked   # restore BEFORE asserting, so a failure still cleans up
  # -eq 2, not -ne 0: the script chose 2, the three sibling copies' suites pin it
  # exactly, and "any non-zero" could not tell the guard firing from the 1600-line
  # script breaking somewhere else (an errexit abort, a 127)
  [ "$status" -eq 2 ]
  [ -z "$output" ]
  # arm-UNIQUE needles. Since #1160 added a SECOND refusing marker, a bare
  # 'did not complete' needle no longer identifies WHICH arm spoke; pin the
  # arm-unique strings so a future reorder, or a third refusing marker, cannot
  # satisfy this test from the wrong guard. (On this fixture the kubernetes
  # block exits before the opentofu one runs, so the opentofu arm is not an
  # alternative source TODAY — the needles guard the ordering, not a live
  # ambiguity.)
  echo "$stderr" | grep -q 'the kubernetes marker search did not complete'
  echo "$stderr" | grep -q 'refusing to report is_kubernetes false'
}

@test "detect-stack #1160: the OPENTOFU marker refuses on its own, with charts readable" {
  # the opentofu twin of the test above, and it needs its own fixture: with NO
  # marker at all the kubernetes half refuses FIRST and its message is what
  # reaches stderr, so that test cannot tell whether the opentofu arm exists.
  # A readable chart settles the kubernetes verdict, leaving the *.tf search as
  # the only one that could not finish — which is exactly the state that must
  # refuse rather than emit `is_opentofu: false`.
  if [ "$(id -u)" -eq 0 ]; then
    skip "root reads every directory, so the guard cannot be exercised"
  fi
  mkdir -p charts/app locked
  printf 'apiVersion: v2\nname: app\nversion: 0.1.0\n' > charts/app/Chart.yaml
  chmod 000 locked
  run --separate-stderr bash "$DETECT"
  chmod 755 locked
  [ "$status" -eq 2 ]
  [ -z "$output" ]
  # needles unique to THIS arm, so the kubernetes refusal cannot satisfy them
  echo "$stderr" | grep -q 'the opentofu marker search did not complete'
  echo "$stderr" | grep -q 'refusing to report is_opentofu false'
}

@test "detect-stack #1177: an unreadable FILE trips the argoproj half specifically" {
  # the locked-DIRECTORY test above fails BOTH halves, so it is satisfied by the
  # find disjunct alone; deleting `|| "$k8s_argo_rc" -ge 2` keeps it green while
  # is_kubernetes:false is emitted for a repo whose argoproj grep aborted —
  # review-dispatch then routes that repo away from the kubernetes panel and
  # bootstrap treats it as non-GitOps, both silently. A locked FILE is the
  # discriminating fixture: find completes (it never reads content), grep exits 2.
  if [ "$(id -u)" -eq 0 ]; then
    skip "root reads every file, so the guard cannot be exercised"
  fi
  printf 'apiVersion: argoproj.io/v1alpha1\nkind: Application\n' > notes.yaml
  chmod 000 notes.yaml
  run --separate-stderr bash "$DETECT"
  chmod 644 notes.yaml
  [ "$status" -eq 2 ]
  [ -z "$output" ]
  # BOTH halves named, so the fixture provably isolates the grep disjunct
  echo "$stderr" | grep -q 'grep exit 2'
  echo "$stderr" | grep -q 'find exit 0'
}

@test "detect-stack #1393: a find that fails AFTER returning a chart still answers true" {
  # the tolerant half, isolated to the find disjunct, and with the widest blast
  # radius of the four copies: this script's refusal is a whole-script exit 2
  # that writes NO JSON, so every caller halts. A walk that died after printing
  # the chart — the stub's shape, a mid-run `git gc`'s shape — must still
  # report true: hoisting the find refusal above the positive arm keeps the
  # refusal test above green while bootstrap halts on a repo it should detect.
  mkdir -p charts/app
  printf 'apiVersion: v2\nname: app\nversion: 0.1.0\n' > charts/app/Chart.yaml
  local stub="$BATS_TEST_TMPDIR/find-stub"
  failing_marker_find_stub "$stub"
  run --separate-stderr env "PATH=$stub:$PATH" bash "$DETECT"
  [ -f "$stub/fired" ]
  [ "$status" -eq 0 ]
  [ "$(jq -r .is_kubernetes <<<"$output")" = "true" ]
  # the stub writes to stderr; the find's 2>/dev/null keeps it out of the run
  [ -z "$stderr" ]
}

@test "detect-stack #1177/#1393: a find that fails with NO hits trips the FIND half specifically" {
  # the mirror gap: both fixtures above are satisfied by the grep disjunct, so
  # `"$k8s_find_rc" -ne 0 ||` could be deleted with the suite green. Until
  # #1393 an unreadable node_modules discriminated — the argoproj grep skipped
  # it while find descended it and filtered afterwards — but both halves now
  # skip the same trees, so no directory can fail find alone (the "never
  # entered" test below). The stub is the seam: it fails only the invocation
  # carrying the marker operands and delegates every other find in this script.
  # Consequence of the regression: is_kubernetes:false for a repo whose find
  # aborted, which routes a GitOps repo away from the kubernetes review panel
  # and makes bootstrap treat it as non-GitOps — both silently.
  local stub="$BATS_TEST_TMPDIR/find-stub"
  failing_marker_find_stub "$stub"
  run --separate-stderr env "PATH=$stub:$PATH" bash "$DETECT"
  [ -f "$stub/fired" ]
  [ "$status" -eq 2 ]
  [ -z "$output" ]
  echo "$stderr" | grep -q 'find exit 1'
  echo "$stderr" | grep -q 'grep exit 1'
  # two statuses, not three: the post-walk filter #1428 captured is gone
  echo "$stderr" | grep -q '(find exit 1, grep exit 1)'
  run ! grep -q 'filter' <<< "$stderr"
  # the script's own message and ONLY that — every caller forwards this stderr
  # verbatim, and the find's 2>/dev/null is what keeps the stub's line out
  run ! grep -q 'stub: marker find failed' <<< "$stderr"
}

@test "detect-stack #1393: an unreadable node_modules no longer halts the run — the tree is never entered" {
  # the sharp end of #1393. Before it, a vanished or unreadable path under
  # node_modules/.git/vendor/templates failed the marker's find, and in THIS
  # script that promoted to a whole-run exit 2 with no JSON — bootstrap Step 1
  # and maintenance Phase 1 halted for EVERY repo, Kubernetes or not, even
  # though detect_lang prunes those same trees and completed fine. Pruned in
  # the walk, the tree is never opened: a repo with no manifests is
  # is_kubernetes:false at exit 0 — a completed search — and silent. Exit 2
  # here is the post-filter shape regressing.
  #
  # A readable .tf at the root, because the OPENTOFU marker still filters its
  # prune set AFTER the walk (out of #1393's scope) and would refuse on the
  # same locked directory with no hit to stand on; one `*.tf` settles its
  # verdict whatever else failed. So this test proves the KUBERNETES half never
  # enters the tree — it says nothing about the opentofu twin, which is that
  # marker's own change. A readable build.sh at the root for the same reason:
  # the SHELL marker (#3627) follows is_kubernetes's failure rule but walks
  # every tree except .git and node_modules, so with no hit it refuses on a
  # locked vendor or templates; one `*.sh` settles its verdict.
  if [ "$(id -u)" -eq 0 ]; then
    skip "root reads every directory, so the guard cannot be exercised"
  fi
  printf 'provider "aws" {}\n' > main.tf
  printf 'echo build\n' > build.sh
  local dir
  for dir in node_modules .git vendor templates; do
    rm -rf "$dir"; mkdir -p "$dir/pkg"
    chmod 000 "$dir"
    run --separate-stderr bash "$DETECT"
    chmod 755 "$dir"
    [ "$status" -eq 0 ]
    [ "$(jq -r .is_kubernetes <<<"$output")" = "false" ]
    [ -z "$stderr" ]
  done
}

@test "detect-stack #1393: the Exit codes header names the pruned walk and the opentofu deferral" {
  # AC (4) of #1393: the deferral note links the issue and says WHICH marker was
  # fixed, rather than describing the deferral abstractly. Prose, so the
  # recipe-level tests cannot see it: without this pin the paragraph can be
  # deleted, or simplified into "both markers were fixed", with the suite green
  # — and it is the one place a caller reading the exit contract learns that a
  # mid-walk git gc under .git/node_modules no longer aborts the whole script,
  # while the opentofu half deliberately still can. The same shape
  # tests/kubernetes-topic-marker.bats uses for the SKILL.md twin.
  # BOUNDED to the contract block (the `Exit codes (…):` line down to `set -euo
  # pipefail`), the way the sibling suite bounds its sentinel extractions: a
  # needle satisfied by a stray comment elsewhere in this 2000-line script
  # would pass while the header said nothing. Strip the comment prefixes BEFORE
  # folding whitespace, so a needle may span two header lines.
  local header
  header="$(sed -n '/^# Exit codes (/,/^set -euo pipefail$/p' "$DETECT" | sed 's/^#[[:space:]]*//' | tr -s '[:space:]' ' ')"
  [ -n "$header" ]
  [ "$(printf '%s' "$header" | wc -c | tr -d ' ')" -lt 6000 ]
  echo "$header" | grep -qF 'Since #1393 the KUBERNETES marker prunes'
  echo "$header" | grep -qF 'the walk never enters them'
  # the deferral half, so the note cannot claim both markers were fixed
  echo "$header" | grep -qF 'The OPENTOFU marker below still filters its prune set after the walk'
  # and the abstract pre-#1393 wording is gone — both needles are VERBATIM
  # from the superseded header ("… are filtered AFTER the walk rather than
  # pruned during it … tracked as #1393"), so a revert restores exactly them
  run ! grep -qF 'tracked as #1393' <<< "$header"
  run ! grep -qF 'filtered AFTER the walk rather than pruned during it' <<< "$header"
}

@test "detect-stack #1177: an unreadable subtree with a chart still answers true" {
  # the tolerant half, restated against the NEW code path: the find fails (exit
  # 1) yet its hits are non-empty, so the positive verdict stands and no error
  # fires. An over-correction that treated any non-zero find as fatal would
  # break every repo with one locked directory.
  if [ "$(id -u)" -eq 0 ]; then
    skip "root reads every directory, so the guard cannot be exercised"
  fi
  mkdir -p charts/app locked
  printf 'apiVersion: v2\nname: app\nversion: 0.1.0\n' > charts/app/Chart.yaml
  # a readable .tf so the opentofu marker reaches a verdict too (#1160) — see
  # the #1153 tolerant tests above for why a fixture must leave every marker
  # resolvable once a second refusing marker exists
  printf 'provider "aws" {}\n' > main.tf
  chmod 000 locked
  # `run`, not `out=$(...)`: bats runs test bodies under errexit and a plain
  # assignment carries the substitution's status, so the very regression this
  # test guards (a tolerated partial walk being treated as fatal) would abort the
  # body BEFORE the chmod below — stranding a mode-000 directory that bats'
  # cleanup cannot remove, and turning one failure into a noisy cascade.
  run --separate-stderr bash "$DETECT"
  chmod 755 locked
  [ "$status" -eq 0 ]
  [ "$(jq -r .is_kubernetes <<<"$output")" = "true" ]
  # silent on the tolerant path, like the sibling suites' tolerant tests
  [ -z "$stderr" ]
}

@test "detect-stack #1153: a plugin repo carrying charts sets BOTH markers" {
  # the composition the review-dispatch ordering rule exists for, pinned on the
  # PRODUCER side: review-dispatch.bats can only stub both keys true, so nothing
  # otherwise proves detect-stack can actually emit that pair. This repo becomes
  # exactly this shape once #1155 lands its Kubernetes fixtures.
  mkdir -p .claude-plugin charts/app
  printf '{"name":"x","version":"0.1.0"}\n' > .claude-plugin/plugin.json
  printf 'apiVersion: v2\nname: app\nversion: 0.1.0\n' > charts/app/Chart.yaml
  out=$(bash "$DETECT" 2>/dev/null); rc=$?
  [ "$rc" -eq 0 ]
  [ "$(jq -r .is_claude_plugin <<<"$out")" = "true" ]
  [ "$(jq -r .is_kubernetes <<<"$out")" = "true" ]
}

# --- #1154: the IaC candidate set (SKILL.md §3l) ------------------------------
#
# The branch under test is the ONLY thing that makes
# `.github/workflows/kubernetes-ci.yml` a candidate path, and the only thing
# that keeps the language-app artifacts OUT of missing_artifacts on a GitOps
# repo. Both directions ship a regression: without the collect, a repo that lost
# its one workflow is reported complete by what the script calls the only
# completeness signal; without the hold-out, State-D gap-fill blind-renders the
# set §3l forbids — and `codeql-noop.yml` cannot even render with no language
# (its {{CODEQL_LANGUAGES}} placeholder never resolves), so that one hard-fails.
#
# VISIBILITY IS LOAD-BEARING here: the tool-scoped templates (templates/public|
# private) are collected only for a resolved toolchain (#1670), which needs a
# known visibility — with no remote the visibility is "unknown" and none is
# collected. A hold-out assertion written without the
# stub below would pass with the whole `iac_only` block deleted, so each of
# these stubs `gh` and asserts a positive control.

k8s_chart() {
  mkdir -p charts/app
  printf 'apiVersion: v2\nname: app\nversion: 0.1.0\n' > charts/app/Chart.yaml
}

# `gh` answering as an authenticated CLI on a repo of the given visibility, so
# the visibility-scoped templates are actually collected.
stub_gh() {
  local vis="$1"
  mkdir -p "$BATS_TEST_TMPDIR/bin"
  cat > "$BATS_TEST_TMPDIR/bin/gh" <<EOF
#!/bin/sh
case "\$*" in
  # auth status FAILS on purpose (the tests/gather-spring.bats precedent):
  # detect-stack's github_state block is gated on it, and it really curls
  # api.github.com with no --max-time — the suite must not depend on host
  # network reachability or GitHub's unauthenticated rate limit. Visibility is
  # read from \`gh repo view\` independently, so it still resolves.
  *"auth status"*) exit 1 ;;
  *nameWithOwner*) echo "acme/gitops" ;;
  *visibility*) printf '{"visibility":"$vis","defaultBranchRef":{"name":"main"}}\n' ;;
  *) echo '{}' ;;
esac
exit 0
EOF
  chmod +x "$BATS_TEST_TMPDIR/bin/gh"
  PATH="$BATS_TEST_TMPDIR/bin:$PATH"
  export PATH
  git remote add origin https://github.com/acme/gitops.git 2>/dev/null || true
}

missing_has() { jq -r --arg p "$2" '.missing_artifacts | index($p) | type' <<<"$1"; }

@test "detect-stack #1154: a chart-only repo gets kubernetes-ci.yml as a gap" {
  k8s_chart
  out=$(bash "$DETECT" 2>/dev/null)
  [ "$(jq -r .is_kubernetes <<<"$out")" = "true" ]
  [ "$(missing_has "$out" ".github/workflows/kubernetes-ci.yml")" = "number" ]
}

@test "detect-stack #1604: the kubernetes fixture gets the four emission artifacts as gaps, never the pre-commit config" {
  # everything under templates/iac is collected, so the Makefile, the hook and
  # the gate script arrive by construction; .pre-commit-config.yaml comes from
  # templates/common and is held out, because this path's hook is a versioned
  # file rather than a framework install — gap-filling it would re-add one
  cp -R "$REPO_ROOT/tests/fixtures/kubernetes-repo/." .
  out=$(bash "$DETECT" 2>/dev/null)
  [ "$(jq -r .is_kubernetes <<<"$out")" = "true" ]
  local p
  for p in Makefile hooks/pre-push scripts/k8s-gate.zsh .github/workflows/kubernetes-ci.yml; do
    [ "$(missing_has "$out" "$p")" = "number" ]
  done
  [ "$(missing_has "$out" ".pre-commit-config.yaml")" = "null" ]
}

@test "detect-stack #1604: a language repo still reports .pre-commit-config.yaml as a gap" {
  # the control for the hold-out above: it is the IaC path's alone
  printf 'module example.com/x\n\ngo 1.23\n' > go.mod
  out=$(bash "$DETECT" 2>/dev/null)
  [ "$(missing_has "$out" ".pre-commit-config.yaml")" = "number" ]
}

@test "detect-stack #1154: a present kubernetes-ci.yml is existing, not missing" {
  k8s_chart
  mkdir -p .github/workflows
  printf 'name: kubernetes-ci\n' > .github/workflows/kubernetes-ci.yml
  out=$(bash "$DETECT" 2>/dev/null)
  [ "$(jq -r '.existing_artifacts[".github/workflows/kubernetes-ci.yml"]' <<<"$out")" = "true" ]
  [ "$(missing_has "$out" ".github/workflows/kubernetes-ci.yml")" = "null" ]
}

@test "detect-stack #1154: a LANGUAGE repo that also ships a chart gets no IaC candidate" {
  # the "and only there" half — §3l forbids the template on a mixed repo, and
  # missing_artifacts is documented as safe to render blind
  k8s_chart
  printf 'module example.com/x\n\ngo 1.23\n' > go.mod
  out=$(bash "$DETECT" 2>/dev/null)
  [ "$(jq -r .is_kubernetes <<<"$out")" = "true" ]
  [ "$(jq -r '.languages | index("go")' <<<"$out")" != "null" ]
  [ "$(missing_has "$out" ".github/workflows/kubernetes-ci.yml")" = "null" ]
  # the #1604 pre-commit hold-out is keyed on the IaC PATH, not on the marker
  [ "$(missing_has "$out" ".pre-commit-config.yaml")" = "number" ]
  # POSITIVE CONTROL: candidates ARE collected, so the null above is a
  # decision rather than an empty candidate set (this file's convention)
  [ "$(missing_has "$out" ".github/workflows/gitleaks.yml")" = "number" ]
}

@test "detect-stack #1154: a language-less NON-kubernetes repo gets no IaC candidate" {
  # keyed on the MARKER, not merely on the absence of a language
  printf 'hello\n' > README.md
  out=$(bash "$DETECT" 2>/dev/null)
  [ "$(jq -r .is_kubernetes <<<"$out")" = "false" ]
  [ "$(missing_has "$out" ".github/workflows/kubernetes-ci.yml")" = "null" ]
  # POSITIVE CONTROL: candidates ARE collected, so the null above is a
  # decision rather than an empty candidate set (this file's convention)
  [ "$(missing_has "$out" ".github/workflows/gitleaks.yml")" = "number" ]
}

@test "detect-stack #1154: a stray tooling language takes the repo OFF the IaC path" {
  # the husky/commitlint package.json a GitOps repo commonly carries. A recorded
  # `primary: kubernetes` does NOT override it: the MIXED repo is #1193, and
  # admitting one here would make every detection-keyed section of the skill
  # fire for a pipeline this path never generates.
  k8s_chart
  printf '{"name":"x","dependencies":{"husky":"^9"}}\n' > package.json
  printf 'primary: kubernetes\n' > .maintenance.yml
  out=$(bash "$DETECT" 2>/dev/null)
  [ "$(jq -r '.languages | index("javascript")' <<<"$out")" != "null" ]
  # no IaC candidate — this is a language repo as far as this slice is concerned
  [ "$(missing_has "$out" ".github/workflows/kubernetes-ci.yml")" = "null" ]
  # …and it KEEPS its per-language gaps: a regression that let the record force
  # iac_only=true would strip these while leaving the candidate collect intact,
  # and the kubernetes-ci needle alone could not see it
  [ "$(missing_has "$out" ".nvmrc")" = "number" ]
  [ "$(missing_has "$out" "tsconfig.json")" = "number" ]
  [ "$(missing_has "$out" ".pre-commit-config.yaml")" = "number" ]
  # POSITIVE CONTROL: candidates ARE being collected, so the null above is a
  # decision rather than an empty candidate set
  [ "$(missing_has "$out" ".github/workflows/gitleaks.yml")" = "number" ]
}

@test "detect-stack #1154: a RECORDED language primary wins over the marker heuristic" {
  k8s_chart
  printf 'primary: go\n' > .maintenance.yml
  out=$(bash "$DETECT" 2>/dev/null)
  [ "$(jq -r .is_kubernetes <<<"$out")" = "true" ]
  [ "$(missing_has "$out" ".github/workflows/kubernetes-ci.yml")" = "null" ]
  [ "$(missing_has "$out" ".pre-commit-config.yaml")" = "number" ]
  # POSITIVE CONTROL: candidates ARE collected, so the null above is a
  # decision rather than an empty candidate set (this file's convention).
  # Not gitleaks.yml: a recorded `primary: go` with no other language is
  # sole-Go, whose render skips it (#2617).
  [ "$(missing_has "$out" ".github/workflows/template-drift-watch.yml")" = "number" ]
}

# The OpenTofu IaC path (#1162): the opentofu marker with no detected language
# selects templates/opentofu/, exactly as the kubernetes marker selects
# templates/iac/, and never both.
tofu_root() {
  mkdir -p environments/dev
  printf 'provider "aws" {}\n' > environments/dev/main.tf
}

OPENTOFU_SET=".github/workflows/opentofu-ci.yml scripts/tofu-gate.zsh hooks/pre-push Makefile"

@test "detect-stack #1162: a .tf-only repo gets the four OpenTofu artifacts and nothing of templates/iac" {
  tofu_root
  out=$(bash "$DETECT" 2>/dev/null)
  [ "$(jq -r .is_opentofu <<<"$out")" = "true" ]
  local p
  for p in $OPENTOFU_SET; do
    [ "$(missing_has "$out" "$p")" = "number" ]
  done
  [ "$(missing_has "$out" ".github/workflows/kubernetes-ci.yml")" = "null" ]
  [ "$(missing_has "$out" "scripts/k8s-gate.zsh")" = "null" ]
  # the IaC path's hold-outs apply to this topic too
  [ "$(missing_has "$out" ".pre-commit-config.yaml")" = "null" ]
  [ "$(missing_has "$out" ".github/workflows/no-cluster-deploy.yml")" = "null" ]
}

@test "detect-stack #1162: a kubernetes repo gets nothing of templates/opentofu" {
  k8s_chart
  out=$(bash "$DETECT" 2>/dev/null)
  [ "$(missing_has "$out" ".github/workflows/kubernetes-ci.yml")" = "number" ]
  [ "$(missing_has "$out" ".github/workflows/opentofu-ci.yml")" = "null" ]
  [ "$(missing_has "$out" "scripts/tofu-gate.zsh")" = "null" ]
}

@test "detect-stack #1162: a dual-marker zero-language repo takes NEITHER tree (#1394)" {
  k8s_chart
  tofu_root
  out=$(bash "$DETECT" 2>/dev/null)
  [ "$(jq -r .is_kubernetes <<<"$out")" = "true" ]
  [ "$(jq -r .is_opentofu <<<"$out")" = "true" ]
  [ "$(missing_has "$out" ".github/workflows/kubernetes-ci.yml")" = "null" ]
  [ "$(missing_has "$out" ".github/workflows/opentofu-ci.yml")" = "null" ]
  # POSITIVE CONTROL: candidates ARE collected
  [ "$(missing_has "$out" ".github/workflows/gitleaks.yml")" = "number" ]
}

@test "detect-stack #1162: a recorded primary keeps its own topic on the path and vetoes the other" {
  tofu_root
  printf 'primary: opentofu\n' > .maintenance.yml
  out=$(bash "$DETECT" 2>/dev/null)
  [ "$(missing_has "$out" ".github/workflows/opentofu-ci.yml")" = "number" ]
  printf 'primary: kubernetes\n' > .maintenance.yml
  out=$(bash "$DETECT" 2>/dev/null)
  [ "$(missing_has "$out" ".github/workflows/opentofu-ci.yml")" = "null" ]
  [ "$(missing_has "$out" ".pre-commit-config.yaml")" = "number" ]
  rm -rf environments
  k8s_chart
  printf 'primary: opentofu\n' > .maintenance.yml
  out=$(bash "$DETECT" 2>/dev/null)
  [ "$(missing_has "$out" ".github/workflows/kubernetes-ci.yml")" = "null" ]
  [ "$(missing_has "$out" ".github/workflows/gitleaks.yml")" = "number" ]
}

@test "detect-stack #1162: a .tf repo WITH a language gets no OpenTofu candidate" {
  tofu_root
  printf 'module example.com/x\n\ngo 1.23\n' > go.mod
  out=$(bash "$DETECT" 2>/dev/null)
  [ "$(jq -r .is_opentofu <<<"$out")" = "true" ]
  [ "$(missing_has "$out" ".github/workflows/opentofu-ci.yml")" = "null" ]
  [ "$(missing_has "$out" ".pre-commit-config.yaml")" = "number" ]
}

@test "detect-stack #1154: the PUBLIC language-app gates are held out on an IaC repo" {
  k8s_chart
  stub_gh PUBLIC
  out=$(bash "$DETECT" 2>/dev/null)
  [ "$(jq -r .visibility <<<"$out")" = "public" ]
  local p
  for p in .github/workflows/quality-public.yml .github/workflows/quality-public-noop.yml \
    .github/workflows/codeql.yml .github/workflows/codeql-noop.yml \
    sonar-project.properties .snyk; do
    [ "$(missing_has "$out" "$p")" = "null" ]
  done
  # scorecard.yml is language-agnostic and §3l keeps it — this is also the
  # POSITIVE CONTROL proving the public templates were collected at all, without
  # which every assertion above would pass on an empty candidate set
  [ "$(missing_has "$out" ".github/workflows/scorecard.yml")" = "number" ]
}

@test "detect-stack #1772: a GitHub remote whose gh auth status fails yields has_github_remote=true with github_state {}" {
  # the premise of bootstrap's Step 4b signing value: an empty github_state does
  # NOT mean "no remote" — gh repo view resolves visibility on its own, while
  # the github_state probe is gated on `gh auth status`, so this pairing is the
  # could-not-be-read case that must ask rather than clear signed commits
  stub_gh PUBLIC
  out=$(bash "$DETECT" 2>/dev/null)
  [ "$(jq -r .has_github_remote <<<"$out")" = "true" ]
  # positive control: the stubbed gh WAS consulted, so the {} below is the
  # auth-status gate and not a gh that never ran
  [ "$(jq -r .visibility <<<"$out")" = "public" ]
  [ "$(jq -c .github_state <<<"$out")" = "{}" ]
}

@test "detect-stack #1154: the PRIVATE Sonar/runner scaffolding is held out on an IaC repo" {
  k8s_chart
  stub_gh PRIVATE
  out=$(bash "$DETECT" 2>/dev/null)
  [ "$(jq -r .visibility <<<"$out")" = "private" ]
  local p
  for p in .github/workflows/quality-private.yml .github/workflows/quality-private-noop.yml \
    infra/sonarqube/docker-compose.yml infra/sonarqube/README.md \
    infra/github-runner/README.md; do
    [ "$(missing_has "$out" "$p")" = "null" ]
  done
  [ "$(missing_has "$out" ".github/workflows/kubernetes-ci.yml")" = "number" ]
}

@test "detect-stack #1154: a PRIVATE language repo still reports the private gates" {
  # the control the private hold-out test needs: its five null needles ARE the
  # whole templates/private tree, and its only positive assertion comes from
  # templates/iac, which is collected irrespective of visibility — so without
  # this, a break in private-scope collection would leave them all passing on an
  # empty candidate set
  k8s_chart
  printf 'module example.com/x\n\ngo 1.23\n' > go.mod
  stub_gh PRIVATE
  out=$(bash "$DETECT" 2>/dev/null)
  [ "$(missing_has "$out" ".github/workflows/quality-private.yml")" = "number" ]
  [ "$(missing_has "$out" "infra/sonarqube/docker-compose.yml")" = "number" ]
}

# --- #1670: the tool-scoped candidates follow the RESOLVED toolchain (D7) --------

# every tool-scoped deploy path the templates/public|private trees can produce
TOOL_SCOPED=(.github/workflows/quality-public.yml .github/workflows/quality-public-noop.yml
  .github/workflows/quality-private.yml .github/workflows/quality-private-noop.yml
  .github/workflows/codeql.yml .github/workflows/codeql-noop.yml .github/workflows/scorecard.yml
  sonar-project.properties .snyk infra/sonarqube/docker-compose.yml infra/sonarqube/README.md
  infra/github-runner/README.md)

@test "detect-stack #1670: a private sonarcloud+snyk repo is scoped to its own tools, not the private default" {
  printf '[project]\nname = "x"\n' > pyproject.toml
  printf 'primary: python\ntools:\n  static_analysis: sonarcloud\n  vulnerabilities: snyk\n  code_scanning: none\n' \
    > .maintenance.yml
  stub_gh PRIVATE
  out=$(bash "$DETECT" 2>/dev/null)
  [ "$(jq -r .visibility <<<"$out")" = "private" ]
  # no SonarQube, runner or CodeQL artifact — and no other visibility's workflows
  local p
  for p in infra/sonarqube/docker-compose.yml infra/sonarqube/README.md infra/github-runner/README.md \
    .github/workflows/codeql.yml .github/workflows/codeql-noop.yml .github/workflows/scorecard.yml \
    .github/workflows/quality-public.yml .github/workflows/quality-public-noop.yml; do
    [ "$(missing_has "$out" "$p")" = "null" ]
  done
  # POSITIVE CONTROL: its own tools' artifacts ARE the gaps
  for p in .github/workflows/quality-private.yml .github/workflows/quality-private-noop.yml \
    sonar-project.properties .snyk; do
    [ "$(missing_has "$out" "$p")" = "number" ]
  done
  # a tool file the repo HAS stays in existing_artifacts though outside the resolved scope
  mkdir -p infra/sonarqube
  printf 'services: {}\n' > infra/sonarqube/docker-compose.yml
  out=$(bash "$DETECT" 2>/dev/null)
  [ "$(jq -r '.existing_artifacts["infra/sonarqube/docker-compose.yml"]' <<<"$out")" = true ]
}

@test "detect-stack #1670: with no .maintenance.yml the visibility defaults scope the candidates" {
  printf '[project]\nname = "x"\n' > pyproject.toml
  stub_gh PRIVATE
  out=$(bash "$DETECT" 2>/dev/null)
  local p
  for p in infra/sonarqube/docker-compose.yml infra/github-runner/README.md sonar-project.properties; do
    [ "$(missing_has "$out" "$p")" = "number" ]
  done
  # the private default is trivy + none: no Snyk policy, no CodeQL
  for p in .snyk .github/workflows/codeql.yml; do
    [ "$(missing_has "$out" "$p")" = "null" ]
  done
}

@test "detect-stack #1670: an unresolvable toolchain proposes no tool-scoped candidate" {
  printf '[project]\nname = "x"\n' > pyproject.toml
  # private + codeql is rejected at resolve-tools.zsh step 4 — so nothing is scoped
  printf 'primary: python\ntools:\n  code_scanning: codeql\n' > .maintenance.yml
  stub_gh PRIVATE
  out=$(bash "$DETECT" 2>/dev/null)
  local p
  for p in "${TOOL_SCOPED[@]}"; do
    [ "$(missing_has "$out" "$p")" = "null" ]
  done
  # POSITIVE CONTROL: scope-free candidates are still reported
  [ "$(missing_has "$out" ".github/workflows/gitleaks.yml")" = "number" ]
  # and the resolver really runs here: the same repo on code_scanning: none scopes
  printf 'primary: python\ntools:\n  code_scanning: none\n' > .maintenance.yml
  out=$(bash "$DETECT" 2>/dev/null)
  [ "$(missing_has "$out" ".github/workflows/quality-private.yml")" = "number" ]
}

@test "detect-stack #1670: an unresolvable toolchain still lists present tool files, and says why on stderr" {
  printf '[project]\nname = "x"\n' > pyproject.toml
  printf 'primary: python\ntools:\n  code_scanning: codeql\n' > .maintenance.yml
  mkdir -p .github/workflows
  printf 'name: q\n' > .github/workflows/quality-private.yml
  stub_gh PRIVATE
  run --separate-stderr bash "$DETECT"
  [ "$status" -eq 0 ]
  [ "$(jq -r '.existing_artifacts[".github/workflows/quality-private.yml"]' <<<"$output")" = true ]
  [ "$(missing_has "$output" "sonar-project.properties")" = "null" ]
  printf '%s\n' "$stderr" | grep -qF "detect-stack: toolchain unresolved — resolve-tools: tools.code_scanning: codeql is not supported on a private repository"
}

@test "detect-stack #1670: a public repo recording trivy + none drops .snyk and CodeQL from its candidates" {
  printf '[project]\nname = "x"\n' > pyproject.toml
  printf 'primary: python\ntools:\n  vulnerabilities: trivy\n  code_scanning: none\n' > .maintenance.yml
  stub_gh PUBLIC
  out=$(bash "$DETECT" 2>/dev/null)
  local p
  for p in .snyk .github/workflows/codeql.yml .github/workflows/codeql-noop.yml; do
    [ "$(missing_has "$out" "$p")" = "null" ]
  done
  for p in .github/workflows/scorecard.yml .github/workflows/quality-public.yml sonar-project.properties; do
    [ "$(missing_has "$out" "$p")" = "number" ]
  done
}

@test "detect-stack #1670: unknown visibility lists no tool-scoped artifact at all" {
  printf '[project]\nname = "x"\n' > pyproject.toml
  out=$(bash "$DETECT" 2>/dev/null)
  [ "$(jq -r .visibility <<<"$out")" = "unknown" ]
  local p
  for p in "${TOOL_SCOPED[@]}"; do
    [ "$(missing_has "$out" "$p")" = "null" ]
  done
  [ "$(missing_has "$out" ".github/workflows/gitleaks.yml")" = "number" ]
}

@test "detect-stack #1154: a .maintenance.yml with no resolvable primary keeps the heuristic" {
  # the third arm of the precedence block: a file recording only topics, or a
  # commented-out primary, must not be read as a recorded LANGUAGE primary — that
  # would strip a genuine GitOps repo of its one workflow candidate
  k8s_chart
  printf 'topics:\n  - kubernetes\n' > .maintenance.yml
  out=$(bash "$DETECT" 2>/dev/null)
  [ "$(missing_has "$out" ".github/workflows/kubernetes-ci.yml")" = "number" ]
}

@test "detect-stack #1154: a comment-only primary value keeps the heuristic too" {
  k8s_chart
  printf 'primary:  # TODO decide\n' > .maintenance.yml
  out=$(bash "$DETECT" 2>/dev/null)
  [ "$(missing_has "$out" ".github/workflows/kubernetes-ci.yml")" = "number" ]
}

@test "detect-stack #1154: a zero-language IaC repo reports the workflow and holds the gates" {
  # the per-language hold-out sweep is vacuous while iac_only implies an empty
  # language set (the recorded primary vetoes, never grants) — so what is pinned
  # here is the condition itself: no language, marker present, workflow reported,
  # language-app gates held out.
  k8s_chart
  printf 'primary: kubernetes\n' > .maintenance.yml
  stub_gh PUBLIC
  out=$(bash "$DETECT" 2>/dev/null)
  [ "$(jq -r '.languages | length' <<<"$out")" -eq 0 ]
  [ "$(missing_has "$out" ".github/workflows/kubernetes-ci.yml")" = "number" ]
  [ "$(missing_has "$out" ".github/workflows/quality-public.yml")" = "null" ]
  [ "$(missing_has "$out" ".github/workflows/scorecard.yml")" = "number" ]
}

# NO BACKTICKS in the description. bats *evaluates* every @test description to
# resolve variable references, so a backticked word runs as command substitution:
# this one emitted `kubernetes: command not found` to stderr once per test in
# this file and silently STRIPPED the word from the test's own name
# (#1360). tests/no-inert-permission-barriers.bats sweeps for it.
@test "detect-stack #1154: a quoted, CRLF-authored 'kubernetes' still reaches its arm" {
  # the quote-stripping arm of the parser, and the ordering that makes it work:
  # comment/trailing whitespace are stripped END-ANCHORED first, so a CRLF file's
  # trailing \r cannot defeat the closing-quote strip.
  #
  # The fixture must be `kubernetes`, not a language: under the narrowing EVERY
  # value except `kubernetes` and the empty string falls to the same `*)` veto,
  # so a `"python"\r` fixture yields the identical null whether the strips work,
  # are deleted, or are reversed — it could not fail. Only a quoted CRLF
  # `kubernetes` discriminates: a botched strip leaves `kubernetes"` (or
  # `kubernetes"\r`), which the `*)` arm then VETOES, stripping a real GitOps
  # repo of its one candidate — the regression detect-stack.sh's own comment warns of.
  k8s_chart
  printf 'primary: "kubernetes"\r\n' > .maintenance.yml
  stub_gh PUBLIC
  out=$(bash "$DETECT" 2>/dev/null)
  [ "$(jq -r '.languages | length' <<<"$out")" -eq 0 ]
  [ "$(missing_has "$out" ".github/workflows/kubernetes-ci.yml")" = "number" ]
  # and it really is on the IaC path, not merely un-vetoed
  [ "$(missing_has "$out" ".github/workflows/quality-public.yml")" = "null" ]
}

@test "detect-stack #1154: a primary that merely STARTS with kubernetes still vetoes" {
  # detect-stack.sh states the property — "the comparison is exact, so a future
  # `primary: kubernetes-operator` does not take the IaC path on a prefix match"
  # — and nothing tested it. Loosening the arm to `kubernetes*)` would put a
  # kubernetes-operator repo on the IaC path, requiring only the `gate` context.
  k8s_chart
  printf 'primary: kubernetes-operator\n' > .maintenance.yml
  out=$(bash "$DETECT" 2>/dev/null)
  [ "$(missing_has "$out" ".github/workflows/kubernetes-ci.yml")" = "null" ]
  [ "$(missing_has "$out" ".pre-commit-config.yaml")" = "number" ]
  [ "$(missing_has "$out" ".github/workflows/gitleaks.yml")" = "number" ]
}

# --- #1206: the direct-to-cluster gate's adoption wiring ----------------------
#
# The pair (checker + workflow) is collected from templates/common like any
# other artifact, so what actually needs pinning is (a) that both halves DO reach
# missing_artifacts on an application repo — that is the only route by which an
# already-bootstrapped repo adopts a required check, since detect-template-drift
# reports drift only on files that already exist — and (b) that BOTH are held out
# on the IaC path, where the gate would fail the repo for doing its job.

@test "detect-stack #1206: an app repo reports BOTH halves of the gate as gaps" {
  printf 'module example.com/x\n\ngo 1.23\n' > go.mod
  out=$(bash "$DETECT" 2>/dev/null)
  [ "$(missing_has "$out" "scripts/check-no-cluster-deploy.zsh")" = "number" ]
  [ "$(missing_has "$out" ".github/workflows/no-cluster-deploy.yml")" = "number" ]
}

@test "detect-stack #1206: a PRESENT pair is existing, not missing" {
  printf 'module example.com/x\n\ngo 1.23\n' > go.mod
  mkdir -p scripts .github/workflows
  printf '#!/usr/bin/env zsh\n' > scripts/check-no-cluster-deploy.zsh
  printf 'name: no-cluster-deploy\n' > .github/workflows/no-cluster-deploy.yml
  out=$(bash "$DETECT" 2>/dev/null)
  [ "$(jq -r '.existing_artifacts["scripts/check-no-cluster-deploy.zsh"]' <<<"$out")" = "true" ]
  [ "$(jq -r '.existing_artifacts[".github/workflows/no-cluster-deploy.yml"]' <<<"$out")" = "true" ]
  [ "$(missing_has "$out" "scripts/check-no-cluster-deploy.zsh")" = "null" ]
  [ "$(missing_has "$out" ".github/workflows/no-cluster-deploy.yml")" = "null" ]
}

@test "detect-stack #1206: BOTH halves are held out on the IaC path" {
  # never one without the other — the workflow runs the script, so gap-filling
  # either alone installs a required check that cannot pass. And an IaC repo is
  # the one place a cluster write BELONGS, so neither belongs here at all.
  k8s_chart
  printf 'primary: kubernetes\n' > .maintenance.yml
  stub_gh PUBLIC
  out=$(bash "$DETECT" 2>/dev/null)
  [ "$(jq -r '.languages | length' <<<"$out")" -eq 0 ]
  [ "$(missing_has "$out" "scripts/check-no-cluster-deploy.zsh")" = "null" ]
  [ "$(missing_has "$out" ".github/workflows/no-cluster-deploy.yml")" = "null" ]
  # POSITIVE CONTROL: templates/common IS being collected on this path, so the
  # two nulls above are a decision rather than an empty candidate set
  [ "$(missing_has "$out" ".github/workflows/gitleaks.yml")" = "number" ]
}

@test "detect-stack #1206: a MIXED repo keeps the gate as a gap (#1193)" {
  # a chart plus a stray tooling language is an application repo as far as this
  # slice is concerned, so it must still be told it is missing the gate — the
  # hold-out keys on the IaC path, never on the kubernetes marker
  k8s_chart
  printf '{"name":"x","dependencies":{"husky":"^9"}}\n' > package.json
  out=$(bash "$DETECT" 2>/dev/null)
  [ "$(jq -r .is_kubernetes <<<"$out")" = "true" ]
  [ "$(missing_has "$out" "scripts/check-no-cluster-deploy.zsh")" = "number" ]
  [ "$(missing_has "$out" ".github/workflows/no-cluster-deploy.yml")" = "number" ]
}

@test "detect-stack #1154: a javascript repo DOES report its per-language fragments" {
  # the positive control the hold-out sweep needs: its own positive assertion
  # comes from templates/iac, a different collect_from, so without this a break
  # in per-language collection would leave those null needles vacuous. No test
  # anywhere else asserts a per-language template IS a gap.
  printf '{"name":"x","dependencies":{"husky":"^9"}}\n' > package.json
  out=$(bash "$DETECT" 2>/dev/null)
  [ "$(jq -r '.languages | index("javascript")' <<<"$out")" != "null" ]
  [ "$(missing_has "$out" ".nvmrc")" = "number" ]
  [ "$(missing_has "$out" "tsconfig.json")" = "number" ]
}

@test "detect-stack #1154: a LANGUAGE repo still reports the language-app gates" {
  # the control that proves the hold-out — not the visibility stub — is what
  # removes them above
  k8s_chart
  printf 'module example.com/x\n\ngo 1.23\n' > go.mod
  stub_gh PUBLIC
  out=$(bash "$DETECT" 2>/dev/null)
  [ "$(missing_has "$out" ".github/workflows/quality-public.yml")" = "number" ]
  [ "$(missing_has "$out" ".github/workflows/codeql.yml")" = "number" ]
}

# --- #2617: a sole-Go repo's skipped workflows are not gaps ------------------
#
# A sole-Go render no longer emits the workflows its gate replaced, so State-D
# gap-fill, which renders missing_artifacts blind, must not bring them back. The
# set is sole-go-skipped-templates.zsh's; detect-stack judges sole-Go from the
# recorded `primary:` and the detected languages.

sole_go_fixture() { # [visibility, default PUBLIC]
  printf 'module example.com/x\n\ngo 1.25\n' > go.mod
  printf 'package main\n\nfunc main() {}\n' > main.go
  printf 'primary: go\n' > .maintenance.yml
  _openapi_surface
  stub_gh "${1:-PUBLIC}"
}

SOLE_GO_SKIPPED=(.github/workflows/gitleaks.yml .github/workflows/no-cluster-deploy.yml .github/workflows/docs.yml
  .github/workflows/contracts-lint.yml .github/workflows/contracts-semver.yml
  .github/workflows/quality-public.yml .github/workflows/quality-public-noop.yml)

@test "detect-stack #2617: a sole-Go repo's missing_artifacts lists none of the skipped workflows" {
  sole_go_fixture
  out=$(bash "$DETECT" 2>/dev/null)
  local p
  for p in "${SOLE_GO_SKIPPED[@]}"; do
    [ "$(missing_has "$out" "$p")" = "null" ] || { echo "still a gap: $p"; return 1; }
  done
  # what still renders is still a gap
  [ "$(missing_has "$out" ".github/workflows/docs-deploy.yml")" = "number" ]
  [ "$(missing_has "$out" ".github/workflows/spec-publish.yml")" = "number" ]
  [ "$(missing_has "$out" "scripts/check-no-cluster-deploy.zsh")" = "number" ]
  [ "$(missing_has "$out" ".github/scripts/check-contracts-semver.sh")" = "number" ]
  [ "$(missing_has "$out" ".github/workflows/go-ci.yml")" = "number" ]
}

@test "detect-stack #2617: a PRIVATE sole-Go repo holds out its own quality files, not the public pair" {
  sole_go_fixture PRIVATE
  out=$(bash "$DETECT" 2>/dev/null)
  [ "$(jq -r .visibility <<<"$out")" = "private" ]
  [ "$(missing_has "$out" ".github/workflows/quality-private.yml")" = "null" ]
  [ "$(missing_has "$out" ".github/workflows/quality-private-noop.yml")" = "null" ]
  [ "$(missing_has "$out" ".github/workflows/gitleaks.yml")" = "null" ]
  # the control: the same private repo with a Dockerfile still expects them
  printf 'FROM scratch\n' > Dockerfile
  out=$(bash "$DETECT" 2>/dev/null)
  [ "$(missing_has "$out" ".github/workflows/quality-private.yml")" = "number" ]
  [ "$(missing_has "$out" ".github/workflows/quality-private-noop.yml")" = "number" ]
}

@test "detect-stack #2617: a sole-Go repo with a Dockerfile keeps the quality files as gaps" {
  sole_go_fixture
  printf 'FROM scratch\n' > Dockerfile
  out=$(bash "$DETECT" 2>/dev/null)
  [ "$(missing_has "$out" ".github/workflows/quality-public.yml")" = "number" ]
  [ "$(missing_has "$out" ".github/workflows/quality-public-noop.yml")" = "number" ]
  [ "$(missing_has "$out" ".github/workflows/gitleaks.yml")" = "null" ]
}

@test "detect-stack #2617: a leftover skipped workflow stays in existing_artifacts" {
  sole_go_fixture
  mkdir -p .github/workflows
  printf 'name: gitleaks\n' > .github/workflows/gitleaks.yml
  out=$(bash "$DETECT" 2>/dev/null)
  [ "$(jq -r '.existing_artifacts[".github/workflows/gitleaks.yml"]' <<<"$out")" = "true" ]
}

@test "detect-stack #2617: a Go+python repo, and a Go repo with no recorded primary, still list them" {
  sole_go_fixture
  printf 'requests\n' > requirements.txt
  printf 'print(1)\n' > app.py
  out=$(bash "$DETECT" 2>/dev/null)
  local p
  for p in "${SOLE_GO_SKIPPED[@]}"; do
    [ "$(missing_has "$out" "$p")" = "number" ] || { echo "go+python lost the gap: $p"; return 1; }
  done
  rm requirements.txt app.py .maintenance.yml
  out=$(bash "$DETECT" 2>/dev/null)
  for p in "${SOLE_GO_SKIPPED[@]}"; do
    [ "$(missing_has "$out" "$p")" = "number" ] || { echo "no primary lost the gap: $p"; return 1; }
  done
}

# ---- #3029: a git-ignored marker file is not a project language marker -------
# A composition repo git-ignores its local member checkouts; their package.json
# detected the composition as javascript. Each case runs with git's own
# environment cleared, so a gate launched from a git hook cannot point these
# fixtures at another repository.

ignored_member_fixture() {
  mkdir -p member
  printf '{}\n' > member/package.json
  printf 'member/\n' > .gitignore
}

detect_langs() {
  env -u GIT_DIR -u GIT_WORK_TREE -u GIT_INDEX_FILE bash "$DETECT" 2>/dev/null | jq -c .languages
}

@test "detect-stack #3029: the only marker sits in a git-ignored member -> no languages" {
  ignored_member_fixture
  [ "$(detect_langs)" = '[]' ]
}

@test "detect-stack #3029: an ignored member that is itself a git checkout -> no languages" {
  ignored_member_fixture
  env -u GIT_DIR -u GIT_WORK_TREE -u GIT_INDEX_FILE git -C member init -q
  [ "$(detect_langs)" = '[]' ]
}

@test "detect-stack #3029: the same member untracked but NOT ignored still counts" {
  ignored_member_fixture
  printf 'other/\n' > .gitignore
  [ "$(detect_langs)" = '["javascript"]' ]
}

@test "detect-stack #3029: outside any git work tree every marker counts, as before" {
  local plain="$BATS_TEST_TMPDIR/plain"
  mkdir -p "$plain/member"
  cd "$plain"
  printf '{}\n' > member/package.json
  printf 'member/\n' > .gitignore
  # The ceiling keeps git from finding a repository above the fixture.
  [ "$(GIT_CEILING_DIRECTORIES="$BATS_TEST_TMPDIR" detect_langs)" = '["javascript"]' ]
}

@test "detect-stack #3029: a root marker plus an ignored marker of another language -> only the root's" {
  ignored_member_fixture
  printf '[project]\nname = "x"\nversion = "0.1.0"\n' > pyproject.toml
  [ "$(detect_langs)" = '["python"]' ]
}

@test "detect-stack #3029: an ignored marker does not hide a real marker of the same language" {
  ignored_member_fixture
  printf '{}\n' > tsconfig.json
  [ "$(detect_langs)" = '["javascript"]' ]
}

@test "detect-stack #3029: a TRACKED marker matching an ignore pattern still counts" {
  ignored_member_fixture
  env -u GIT_DIR -u GIT_WORK_TREE -u GIT_INDEX_FILE git add -f member/package.json
  [ "$(detect_langs)" = '["javascript"]' ]
}

@test "detect-stack #3029: an ignored member whose path starts with - is still dropped" {
  mkdir -p -- -member
  printf '{}\n' > -member/package.json
  printf '/-member/\n' > .gitignore
  [ "$(detect_langs)" = '[]' ]
}

@test "detect-stack #3029: a cwd its enclosing repository ignores is scanned as outside a work tree" {
  ignored_member_fixture
  cd member
  [ "$(detect_langs)" = '["javascript"]' ]
}

# ---- #3037 / #3038: is_react and language_meta share detect_lang's ignore rule --

detect_field() {
  env -u GIT_DIR -u GIT_WORK_TREE -u GIT_INDEX_FILE bash "$DETECT" 2>/dev/null | jq -c "$1"
}

@test "detect-stack #3037: react only in a git-ignored member -> is_react false" {
  jq -n '{name: "root", dependencies: {lodash: "4.0.0"}}' > package.json
  mkdir -p member
  jq -n '{name: "m", dependencies: {react: "19.0.0"}}' > member/package.json
  printf 'member/\n' > .gitignore
  [ "$(detect_field .is_react)" = 'false' ]
}

@test "detect-stack #3037: react in an untracked member that is NOT ignored -> is_react true" {
  jq -n '{name: "root", dependencies: {lodash: "4.0.0"}}' > package.json
  mkdir -p member
  jq -n '{name: "m", dependencies: {react: "19.0.0"}}' > member/package.json
  printf 'other/\n' > .gitignore
  [ "$(detect_field .is_react)" = 'true' ]
}

@test "detect-stack #3038: java language_meta ignores a git-ignored member's build file" {
  printf 'plugins { java }\n' > build.gradle.kts
  mkdir -p member
  printf 'java { toolchain { languageVersion = JavaLanguageVersion.of(17) } }\n' > member/build.gradle.kts
  printf 'member/\n' > .gitignore
  [ "$(detect_field '.language_meta.java.version_source')" = '"default"' ]
}

@test "detect-stack #3038: swift language_meta ignores a git-ignored member's Xcode project" {
  printf '// swift-tools-version:6.0\n' > Package.swift
  mkdir -p member/App.xcodeproj
  printf 'member/\n' > .gitignore
  [ "$(detect_field '.language_meta.swift.build_system')" = '"swiftpm"' ]
}

# --- is_shell (#3627) ---------------------------------------------------------
# One boolean: the repo holds a shell script, by name or by an executable's
# shebang. Inside a work tree only the files git would commit count.

# failing_ls_files_git DIR MODE — a `git` under DIR that fails only `ls-files`:
# MODE `empty` prints nothing and exits 128; MODE `partial` prints the real
# listing first, the shape of a listing that died after printing. Every other
# git call delegates to the real one. The failing branch touches DIR/fired, so
# a stub that stopped matching cannot pass for free.
failing_ls_files_git() {
  local dir="$1" mode="$2" real
  real="$(type -P git)"
  mkdir -p "$dir"
  rm -f "$dir/fired"
  if [ "$mode" = partial ]; then
    printf '#!/usr/bin/env bash\ncase "$*" in *ls-files*) %q "$@"; : > %q; exit 1 ;; esac\nexec %q "$@"\n' \
      "$real" "$dir/fired" "$real" > "$dir/git"
  else
    printf '#!/usr/bin/env bash\ncase "$*" in *ls-files*) : > %q; exit 128 ;; esac\nexec %q "$@"\n' \
      "$dir/fired" "$real" > "$dir/git"
  fi
  chmod +x "$dir/git"
}

@test "detect-stack #3627: a tracked scripts/build.sh -> is_shell true" {
  mkdir -p scripts
  printf 'echo build\n' > scripts/build.sh
  git add scripts/build.sh
  run --separate-stderr bash "$DETECT"
  [ "$status" -eq 0 ]
  [ "$(jq -r '.is_shell' <<<"$output")" = "true" ]
}

@test "detect-stack #3627: an executable extension-less bin/tool with a zsh shebang -> true" {
  mkdir -p bin
  printf '#!/usr/bin/env zsh\necho tool\n' > bin/tool
  chmod +x bin/tool
  run --separate-stderr bash "$DETECT"
  [ "$status" -eq 0 ]
  [ "$(jq -r '.is_shell' <<<"$output")" = "true" ]
}

@test "detect-stack #3627: shebangs by path and through env with flags each count" {
  local line
  for line in '#!/bin/sh' '#!/bin/bash -e' '#! /usr/local/bin/zsh' '#!/usr/bin/env -S bash -eu'; do
    rm -rf bin && mkdir -p bin
    printf '%s\necho tool\n' "$line" > bin/tool
    chmod +x bin/tool
    run --separate-stderr bash "$DETECT"
    [ "$status" -eq 0 ]
    [ "$(jq -r '.is_shell' <<<"$output")" = "true" ] || { echo "shebang: $line"; false; }
  done
}

@test "detect-stack #3627: an executable with another interpreter, or a shell shebang without +x -> false" {
  mkdir -p bin
  printf '#!/usr/bin/env python3\nprint(1)\n' > bin/py
  chmod +x bin/py
  printf '#!/usr/bin/env dash\necho\n' > bin/dashy
  chmod +x bin/dashy
  printf '#!/usr/bin/env bash\necho\n' > bin/notexec
  chmod -x bin/notexec
  run --separate-stderr bash "$DETECT"
  [ "$status" -eq 0 ]
  [ "$(jq -r '.is_shell' <<<"$output")" = "false" ]
}

@test "detect-stack #3627: a repo whose only shell content is tests/x.bats -> true" {
  mkdir -p tests
  printf '@test "x" { true; }\n' > tests/x.bats
  run --separate-stderr bash "$DETECT"
  [ "$status" -eq 0 ]
  [ "$(jq -r '.is_shell' <<<"$output")" = "true" ]
}

@test "detect-stack #3627: *.zsh and *.bash names count too" {
  printf 'echo\n' > a.zsh
  run --separate-stderr bash "$DETECT"
  [ "$(jq -r '.is_shell' <<<"$output")" = "true" ]
  rm a.zsh
  printf 'echo\n' > a.bash
  run --separate-stderr bash "$DETECT"
  [ "$(jq -r '.is_shell' <<<"$output")" = "true" ]
}

@test "detect-stack #3627: a repo with no shell script -> false" {
  printf '# readme\n' > README.md
  run --separate-stderr bash "$DETECT"
  [ "$status" -eq 0 ]
  [ "$(jq -r '.is_shell' <<<"$output")" = "false" ]
}

@test "detect-stack #3627: a repo whose only *.sh file is git-ignored -> false" {
  printf 'local/\n' > .gitignore
  mkdir -p local
  printf 'echo\n' > local/run.sh
  # an ignored executable with a shell shebang never counts either
  printf '#!/bin/sh\necho\n' > local/tool
  chmod +x local/tool
  run --separate-stderr bash "$DETECT"
  [ "$status" -eq 0 ]
  [ "$(jq -r '.is_shell' <<<"$output")" = "false" ]
}

@test "detect-stack #3627: a failed listing with no script exits 2 and emits no is_shell false" {
  printf '# readme\n' > README.md
  failing_ls_files_git "$BATS_TEST_TMPDIR/gitstub" empty
  PATH="$BATS_TEST_TMPDIR/gitstub:$PATH" run --separate-stderr bash "$DETECT"
  [ -f "$BATS_TEST_TMPDIR/gitstub/fired" ]
  [ "$status" -eq 2 ]
  [ -z "$output" ]
  echo "$stderr" | grep -q 'the shell marker search did not complete'
  echo "$stderr" | grep -q 'refusing to report is_shell false'
}

@test "detect-stack #3627: a failed listing that already reached a script keeps is_shell true" {
  printf 'echo\n' > run.sh
  failing_ls_files_git "$BATS_TEST_TMPDIR/gitstub" partial
  PATH="$BATS_TEST_TMPDIR/gitstub:$PATH" run --separate-stderr bash "$DETECT"
  [ -f "$BATS_TEST_TMPDIR/gitstub/fired" ]
  [ "$status" -eq 0 ]
  [ "$(jq -r '.is_shell' <<<"$output")" = "true" ]
}

@test "detect-stack #3627: outside a work tree every file counts, less node_modules" {
  rm -rf .git
  mkdir -p node_modules/pkg
  printf 'echo\n' > node_modules/pkg/install.sh
  run --separate-stderr bash "$DETECT"
  [ "$status" -eq 0 ]
  [ "$(jq -r '.is_shell' <<<"$output")" = "false" ]
  printf 'echo\n' > run.sh
  run --separate-stderr bash "$DETECT"
  [ "$status" -eq 0 ]
  [ "$(jq -r '.is_shell' <<<"$output")" = "true" ]
}

@test "detect-stack #3627: outside a work tree an unreadable subtree with no script exits 2" {
  if [ "$(id -u)" -eq 0 ]; then
    skip "root reads every directory, so the guard cannot be exercised"
  fi
  rm -rf .git
  # a readable chart and *.tf settle the two earlier markers, so the shell
  # listing is the only search left that could refuse
  mkdir -p charts/app infra locked
  printf 'apiVersion: v2\nname: app\nversion: 0.1.0\n' > charts/app/Chart.yaml
  printf 'terraform {}\n' > infra/main.tf
  chmod 000 locked
  run --separate-stderr bash "$DETECT"
  chmod 755 locked
  [ "$status" -eq 2 ]
  [ -z "$output" ]
  echo "$stderr" | grep -q 'the shell marker search did not complete'
}

@test "detect-stack #3627: the document's keys are the previous set plus is_shell" {
  run --separate-stderr bash "$DETECT"
  [ "$status" -eq 0 ]
  [ "$(jq -c 'keys_unsorted' <<<"$output")" = '["git_initialized","has_github_remote","github_repo","default_branch","visibility","languages","has_dockerfile","has_ko","containers","detection_confidence","contracts","live_majors","interfaces","language_meta","is_claude_plugin","is_kubernetes","is_opentofu","is_composition","is_shell","is_react","existing_artifacts","missing_artifacts","github_state"]' ]
}
