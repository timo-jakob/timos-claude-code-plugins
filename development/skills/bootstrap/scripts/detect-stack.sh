#!/usr/bin/env bash
# detect-stack.sh — emits JSON describing the current repository's state.
# Used by /development:bootstrap to drive its setup flow.
#
# Output keys:
#   git_initialized       bool
#   has_github_remote     bool
#   github_repo           string  (owner/repo or "")
#   default_branch        string  ("" if not detectable)
#   visibility            "public" | "private" | "unknown"
#   languages             []string  subset of [swift, javascript, python, go, java].
#                                  Inside a git work tree a marker file git
#                                  reports as ignored never counts — a
#                                  git-ignored member checkout is not this
#                                  repo's language (#3029). Untracked files
#                                  that are not ignored still count; outside a
#                                  work tree, or with no git, every marker counts.
#   has_dockerfile        bool     (unchanged semantics: an exact `Dockerfile`
#                                  exists — now a NARROWER fact than `containers`,
#                                  since a bootBuildImage repo has a container yet
#                                  has_dockerfile=false; that is correct, #799)
#   has_ko                bool     (a root `.ko.yaml`/`.ko.yml` exists — Go's
#                                  Dockerfile-less ko image path; drives the
#                                  ko-image workflow's required `image` context
#                                  the same way has_dockerfile drives DOCKER, #875)
#   containers            []object  named deployable images this repo builds, each
#                                  {name, source, evidence} — see shape below (#799)
#   detection_confidence  string   "complete" | "inconclusive" — "inconclusive"
#                                  when the repo shows container-ish evidence that
#                                  resists resolution into a named image (#799)
#   contracts             []object  committed API contracts (OpenAPI specs, .proto
#                                  files), each {type, evidence} — see shape (#799)
#   live_majors           []string  the per-major dirs carrying a canonical
#                                  contracts/vN/openapi spec, e.g. ["v1","v2"]
#                                  (#694). >1 => an anti-corruption adapter is
#                                  scaffolded per OLD major.
#   interfaces            []object  runtime interface(s) a deployed build is
#                                  exercised through, each with its detection
#                                  evidence — see shape below (#242)
#   language_meta         object   per-language detection metadata — see shape below
#   is_claude_plugin      bool     repo carries a .claude-plugin marker (selects the
#                                  Renovate dependency-bot path over Dependabot)
#   is_kubernetes         bool     repo carries the kubernetes TOPIC marker — a Helm
#                                  Chart.yaml, a Kustomize manifest (all three
#                                  spellings), or a file containing `argoproj.io`
#                                  (#1153). Language-agnostic, so it composes with
#                                  any language or none; review-dispatch.zsh reads it
#                                  as a no-language FALLBACK repo_type, after
#                                  is_claude_plugin. Kept identical to the
#                                  orchestrator's topic-marker recipe, its
#                                  manifests lister, and
#                                  gather-kubernetes-findings.zsh: marker names,
#                                  prune set and --exclude-dir/--include tokens
#                                  are derived by tests/kubernetes-topic-marker.bats;
#                                  the `! -type d` guard is pinned behaviourally
#                                  by tests/detect-stack.bats. It also selects
#                                  the IaC candidate set: the marker WITH NO
#                                  DETECTED LANGUAGE. A recorded `primary:` in
#                                  .maintenance.yml can only VETO that (any value
#                                  other than the repo's own topic -> no), never grant it.
#                                  An absent key, a blank value or a comment-only
#                                  one (`primary:  # TODO`) is NOT a recorded
#                                  primary and leaves the heuristic standing;
#                                  the mixed repo — marker plus a stray tooling
#                                  language — is #1193, not this slice. When it
#                                  resolves yes, templates/iac is collected and
#                                  the language-app artifacts (quality-*, codeql*,
#                                  sonar-project.properties, .snyk, infra/**) are
#                                  HELD OUT of missing_artifacts, per SKILL.md
#                                  §3l's not-emitted table (#1154) — together
#                                  with the #1206 direct-to-cluster gate
#                                  (scripts/check-no-cluster-deploy.zsh and
#                                  .github/workflows/no-cluster-deploy.yml),
#                                  which are COMMON artifacts rather than
#                                  language-app ones but are withheld on the same
#                                  path, since an infrastructure repo is the one
#                                  place a cluster write belongs. The
#                                  per-language fragments are swept too, though
#                                  that sweep is vacuous while the language set
#                                  is necessarily empty.
#   is_opentofu           bool     repo carries the opentofu TOPIC marker — any *.tf
#                                  outside .terraform/ and vendored trees (#1160).
#                                  Language-agnostic, so it composes with any
#                                  language or none. Kept identical — in GLOB, PRUNE SET
#                                  and the `! -type d` guard — to the orchestrator's topic-marker
#                                  recipe and to gather-opentofu-findings.zsh;
#                                  tests/opentofu-topic-marker.bats derives all
#                                  three and requires them to agree.
#                                  `.tf.json` is deliberately NOT matched;
#                                  ARCHITECTURE.md records that decision.
#                                  It selects the OpenTofu IaC candidate set
#                                  (#1162) exactly as is_kubernetes selects the
#                                  kubernetes one — the marker with no detected
#                                  language, a recorded `primary:` other than
#                                  `opentofu` vetoing — and templates/opentofu is
#                                  collected instead of templates/iac. A repo
#                                  carrying BOTH markers takes neither (#1394).
#   is_composition        bool     repo carries the composition TOPIC marker — a
#                                  `.claude-workspace.yaml` at the repo root
#                                  (#1747). Kept identical — test operator and
#                                  path — to the orchestrator's topic-marker
#                                  recipe and gather-composition-findings.zsh;
#                                  tests/composition-topic-marker.bats derives
#                                  all three. Bootstrap never ROUTES on it —
#                                  its composition path is entered on the
#                                  user's request — but its Step 1 GUARDS on
#                                  it: `true` on a run not asked to be a
#                                  composition run stops before Q4 and §3l.
#   is_shell              bool     the repo holds at least one shell script
#                                  (#3627): a file named *.sh, *.zsh, *.bash or
#                                  *.bats, or an executable file of any other
#                                  name whose shebang names sh, zsh or bash.
#                                  Inside a git work tree only the files git
#                                  would commit count (tracked, or untracked and
#                                  not ignored), so a git-ignored script never
#                                  does. A listing that did not complete with no
#                                  hit exits 2 rather than report false, the
#                                  rule is_kubernetes follows.
#   is_react              bool|null repo carries the react TOPIC marker — `react`
#                                  in the RUNTIME dependencies of any
#                                  package.json outside the prune set (#959).
#                                  `null` — this key's own third state — when,
#                                  on a repo where `javascript` was detected,
#                                  the search could not reach a verdict (a find
#                                  that did not complete with no hit, or no
#                                  jq); a non-JS repo is `false` either way. It
#                                  never aborts the run, and review-dispatch.zsh
#                                  refuses it.
#                                  Kept identical — prune set, start depth, type
#                                  guard, per-file exec and jq filter — to the
#                                  orchestrator's react-marker recipe;
#                                  tests/react-topic-marker.bats derives both.
#                                  review-dispatch.zsh reads it to add the
#                                  React review panel beside the javascript
#                                  one; bootstrap does not route on it.
#   existing_artifacts    object   path -> true for files we would otherwise generate
#   missing_artifacts     []string templates expected under THIS repo's conditions
#                                  (resolved toolchain/languages/bot path) that are absent —
#                                  the State D auto-render gap-fill signal. Carries
#                                  only confidently-expected gaps; holds out non-1:1
#                                  candidates (.gitignore, LICENSE), the non-selected
#                                  bot file, flag/spec-gated files (Approver
#                                  pair, api-stability.yml) and the acceptance
#                                  seal's three files (#3850) — see the held_out note.
#   github_state          object   GitHub-side state — see github_state shape below
#
# language_meta shape (added 2026-06-17 per issue #305 — nests what used to be
# the flat python_version / has_pytest_cov keys, keyed by language, so a second
# language (Java) can carry its own metadata without flat-key sprawl). Only
# detected languages get an entry. The maintenance skill copies the dispatched
# language's `version` into the request payload; bootstrap reads `has_cov` /
# `build_system` directly:
#   language_meta.python.version         string  ("3.13", "3.12", ...)
#   language_meta.python.version_source  "parsed" | "default"  (parsed from a
#                                         manifest vs guessed fallback, #258)
#   language_meta.python.has_cov         bool    (pytest-cov in dev deps already)
#   language_meta.java.version           string  ("21", "17", ...; default LTS 21)
#   language_meta.java.version_source    "parsed" | "default"  ("default" means
#                                         the build declared no toolchain — the
#                                         version is a guess, not a real pin)
#   language_meta.java.gradle_dsl        "kotlin" | "groovy" | ""  (#343: family
#                                        maintains build.gradle.kts ONLY; "groovy"
#                                        must be converted, "" = not Gradle)
#   language_meta.java.build_system      "gradle" | "maven" | ""  (Gradle-first;
#                                         Maven is recorded but unsupported, #296)
#   language_meta.java.has_cov           bool    (JaCoCo present in the build)
#   language_meta.swift.version          string  ("6.0", "5.10", ...; default 6.0)
#   language_meta.swift.version_source   "parsed" | "default"  ("default" means
#                                         no manifest/.swift-version/pbxproj pin
#                                         was found — the version is a guess, #258)
#   language_meta.swift.build_system     "xcode" | "swiftpm" | ""  (#297 Slice A:
#                                         Xcode wins when an .xcodeproj/.xcworkspace
#                                         is present — the app is the product; a
#                                         bare Package.swift is swiftpm)
#   language_meta.swift.has_cov          bool    (test targets present; Swift
#                                         coverage is toolchain-built-in — xccov for
#                                         Xcode, `swift test --enable-code-coverage`
#                                         for SwiftPM — so unlike JaCoCo there is no
#                                         dependency to declare; test presence is the
#                                         real coverage precondition)
#   language_meta.go.version             string  ("1.26", "1.24", ...; default 1.26.
#                                         NORMALIZED to major.minor: a modern
#                                         `go 1.24.5` directive emits "1.24" —
#                                         full precision lives in `toolchain`)
#   language_meta.go.version_source      "parsed" | "default"  (parsed from the
#                                         root go.mod `go` directive — the module's
#                                         minimum Go version; "default" is a guess,
#                                         #258. Downstream consumers read `version`
#                                         as the language version; runtime-upgrade
#                                         (#876) bumps BOTH `version` and `toolchain`)
#   language_meta.go.toolchain           string  (the root go.mod `toolchain`
#                                         directive, quote/CR-stripped, e.g.
#                                         "go1.25.1". When the directive is
#                                         absent but the `go` directive is
#                                         three-part, the EFFECTIVE default
#                                         toolchain Go itself applies is
#                                         synthesized — `go 1.24.5` with no
#                                         toolchain line means go1.24.5, per
#                                         the Go module spec — so the patch
#                                         pin survives into the JSON; "" only
#                                         when neither carries patch precision)
#   language_meta.go.module              string  (the root go.mod `module` path,
#                                         e.g. "github.com/acme/tenant-management";
#                                         "" when unparseable)
#
# interfaces shape (added 2026-07-11 per issue #242 — the runtime interface(s)
# through which a deployed build is exercised, so bootstrap can render
# interface-appropriate acceptance tests, #243). A *set*, not a scalar: a
# project can be several at once (e.g. a CLI plus a web UI). Each entry pairs
# the interface with the evidence that detected it, so the bootstrap
# conversation can show the user WHY and let them confirm/correct:
#   [{"interface":"cli","evidence":"[project.scripts] entry point in pyproject.toml"},
#    {"interface":"web-ui","evidence":"flask + jinja2 in dependencies (server-rendered templates)"}]
#   interface ∈ {cli, rest, web-ui, library}:
#     cli      invoked from a command line (entry point / __main__ / click|typer)
#     rest     serves an HTTP/REST API (a web framework, no server-rendered UI)
#     web-ui   serves a browser UI (a web framework + templates/static/frontend)
#     library  imported, no runtime interface of its own — renders no acceptance
#              workflow (unit/integration tests are the whole story)
# Detection is ADVISORY and PYTHON-only in v1 (#242) — other languages emit
# their own set under their plugins; `interfaces` is [] when Python isn't
# detected. A `--interfaces cli,rest` flag overrides detection outright (every
# named interface then carries "user override" as its evidence).
#
# containers shape (added 2026-07-17 per issue #799 — the named deployable units
# in this repo's container topology, consumed by C4 seeding (#791) and c4_drift
# (#793)). Mostly images the repo BUILDS (Dockerfile / Containerfile /
# bootBuildImage / Jib); the `compose` source additionally reports every service
# a compose file DECLARES, which for a Container diagram legitimately includes a
# pulled datastore/queue (e.g. `db: image: postgres`) — such a service is a real
# container in the deployed system even though this repo doesn't build its image.
# Each entry pairs the container's name (its real deployable identifier — compose
# service, image name, gradle project) with the mechanism that detected it and
# the on-disk evidence, mirroring the #242 `interfaces` precedent:
#   [{"name":"aido","source":"dockerfile","evidence":"./Dockerfile"},
#    {"name":"tick-client-snapper","source":"bootBuildImage",
#     "evidence":"bootBuildImage via the Spring Boot Gradle plugin in build.gradle.kts"}]
#   source ∈ {dockerfile, containerfile, compose, bootBuildImage, jib, user override}
# When a name has no intrinsic source — a root-level (or `docker/`-dir) Dockerfile,
# or a gradle root project with no `rootProject.name` — it falls back to the
# REPOSITORY directory name. That name is derived worktree-safely from the MAIN
# checkout via `git rev-parse --git-common-dir` (#833), NEVER `basename "$cwd"`,
# which inside a git worktree is the worktree dir (e.g. a resolve-issue worktree),
# not the repo — the bug that named a seeded container after the worktree.
# Detection is ADVISORY (like `interfaces`); `--containers a,b` overrides it
# outright (each carries "user override" as its source and evidence). The
# enumeration is deliberately bounded — "what image does this repo produce" has no
# general solution — so unrecognised mechanisms (ko, pack/project.toml, Nixpacks,
# PaaS manifests, k8s/Helm image refs) are NOT emitted as containers; they instead
# flip `detection_confidence` to "inconclusive" (below).
#
# detection_confidence (#799): "complete" | "inconclusive". "No containers
# detected" and "this repo has no containers" are DIFFERENT claims. It is
# "inconclusive" when the repo shows container-ish evidence that could not be
# resolved into a named image (a docker/build-push-action CI step, a Helm chart's
# image: ref, an unrecognised builder) AND no local mechanism resolved anything —
# so consumers (#791/#793) can decline to assert rather than assert wrongly:
# #791 must not fabricate a container on "inconclusive", and #793 must emit no
# declared-but-not-detected drift on "inconclusive". A `--containers` override is
# always "complete".
#
# contracts shape (#799): committed API-contract artifacts — the external-boundary
# signal a Context diagram needs. Each entry is {type, evidence}:
#   [{"type":"openapi","evidence":"api/openapi.yaml"},
#    {"type":"proto","evidence":"proto/orders.proto"}]
#   type ∈ {openapi, proto}. Independent of the `--containers` override.
#
# github_state shape (added 2026-06-04 per issue #90 — keeps detection
# honest about GitHub-side configuration the on-disk artifacts don't see):
#   branch_protection.state                "applied" | "missing" | "forbidden" | "unknown" | "skipped"
#   branch_protection.applied_contexts     []string  (when state="applied")
#   branch_protection.required_reviews     int
#   branch_protection.linear_history       bool
#   branch_protection.force_push           bool
#   branch_protection.required_signatures  bool | null  (null = couldn't probe;
#                                                       false = rule exists but
#                                                       signed-commits is off)
#   merge_settings.allow_auto_merge        bool      (repo setting; needed by the
#   merge_settings.delete_branch_on_merge  bool       maintenance approval gate #224;
#                                                     merge_settings = null when unreadable)
#   secrets.names                          []string  (configured Actions secrets)
#   sonar_project_exists                   bool | null  (null = unknown / private / no project key)
#
# `github_state` is `{}` when has_github_remote=false, OR any of `gh`, `curl`
# or `jq` is missing, OR `gh auth status` exits non-zero (which it does when
# any account on any known host has an auth problem, not only when logged
# out). So `{}` with has_github_remote=true means "could not probe", never
# "nothing configured" (#1772). State="skipped" means a specific probe didn't run
# (e.g., no project key for the Sonar probe).
#
# All paths are evaluated relative to the current working directory.
#
# Exit codes (#1177 — this script HAS an error contract now; it did not before):
#   0  the JSON above is on stdout.
#   2  detection could not complete, and NOTHING is on stdout. Every such path is
#      a MARKER failing to reach a verdict — today the kubernetes one, the
#      opentofu one or the shell one (#3627; the react marker reports
#      `is_react: null` instead, and aborts only on the unreachable `cannot
#      enter` path below), and the stderr message names which — in one of two
#      shapes: the repo became unenterable (`cannot enter <cwd> …`, nothing ran),
#      or the search came up empty with at least one half unfinished
#      (`… did not complete …`). Either way `is_kubernetes: false` /
#      `is_opentofu: false` / `is_shell: false` would be a claim about a search
#      that never ran, and
#      the JSON has no third state to say so — so the script names the reason on
#      stderr and emits nothing. Read the message rather than assuming a marker:
#      a repo with an unreadable subtree and no `.tf` aborts on the OPENTOFU
#      half even when its charts are perfectly readable.
#      EVERY CALLER MUST CHECK THE STATUS before parsing: an empty file read as
#      JSON makes every key look absent, which reads as a repo with no git, no
#      languages and no artifacts. That is an obligation on all callers, not a
#      list to keep in step here — ARCHITECTURE.md (Shared helpers) states the
#      rule and names today's call sites. Forward the stderr rather than
#      re-deriving a cause from the empty document.
#      Note the trigger is not only a locked directory: `find` also exits
#      non-zero when a path vanishes mid-traversal (a concurrent `git gc`, an
#      installer writing into node_modules). Since #1393 the KUBERNETES marker
#      prunes `.git`, `node_modules`, `vendor` and `templates` DURING the walk
#      (all four parity-pinned copies, and the oracles that hold them identical),
#      so a path vanishing under those trees no longer trips it at all — the
#      walk never enters them. The OPENTOFU marker below still filters its
#      prune set after the walk and keeps the wider trigger; a failure there
#      that does not recur on a second run was transient, and pruning it in the
#      walk is that marker's own change, not #1393's.
#   any other non-zero  an unanticipated internal failure under `set -e`. Stdout
#      is empty there too, so callers must branch on **non-zero**, never on
#      `== 2`: an enum read literally would treat those as success and parse an
#      empty document, which is the failure this contract exists to prevent.

set -euo pipefail

cwd="$(pwd)"

# --- args --------------------------------------------------------------------
# --interfaces cli,rest,web-ui,library  overrides interface auto-detection
# (detection is advisory; bootstrap presents the detected set and lets the user
# confirm/correct before rendering acceptance workflows — #242). Unknown args
# are ignored so the JSON contract stays additive for existing callers.
interfaces_override=""
containers_override=""
while [[ $# -gt 0 ]]; do
	case "$1" in
	--interfaces)
		interfaces_override="${2:-}"
		shift 2 2>/dev/null || shift
		;;
	--interfaces=*)
		interfaces_override="${1#*=}"
		shift
		;;
	--containers)
		containers_override="${2:-}"
		shift 2 2>/dev/null || shift
		;;
	--containers=*)
		containers_override="${1#*=}"
		shift
		;;
	*)
		shift
		;;
	esac
done

json_bool() { [[ "$1" == "true" ]] && printf "true" || printf "false"; }
# Escape backslash FIRST, then double-quote — #799 widened this helper's input
# domain to filesystem/content-derived values (dir names, evidence paths,
# rootProject.name), so an unescaped backslash would emit invalid JSON.
json_str() {
	local s="${1//\\/\\\\}"
	s="${s//\"/\\\"}"
	# escape the control chars that can appear in filesystem-derived values; a raw
	# tab/newline/CR in a JSON string is invalid and breaks jq-consuming callers.
	s="${s//$'\t'/\\t}"
	s="${s//$'\n'/\\n}"
	s="${s//$'\r'/\\r}"
	printf '"%s"' "$s"
}

# --- git ---------------------------------------------------------------------
if git -C "$cwd" rev-parse --git-dir >/dev/null 2>&1; then
	git_initialized="true"
else
	git_initialized="false"
fi

# --- github remote -----------------------------------------------------------
has_github_remote="false"
github_repo=""
default_branch=""
visibility="unknown"

if [[ "$git_initialized" == "true" ]]; then
	origin_url="$(git -C "$cwd" remote get-url origin 2>/dev/null || true)"
	if [[ "$origin_url" =~ github\.com[:/]+([^/]+/[^/.]+) ]]; then
		has_github_remote="true"
		github_repo="${BASH_REMATCH[1]}"
	fi

	if command -v gh >/dev/null 2>&1 && [[ "$has_github_remote" == "true" ]]; then
		gh_json="$(gh repo view "$github_repo" --json visibility,defaultBranchRef 2>/dev/null || true)"
		if [[ -n "$gh_json" ]]; then
			vis_raw="$(printf '%s' "$gh_json" | sed -n 's/.*"visibility":"\([^"]*\)".*/\1/p')"
			case "$vis_raw" in
			PUBLIC) visibility="public" ;;
			PRIVATE) visibility="private" ;;
			*) visibility="unknown" ;;
			esac
			default_branch="$(printf '%s' "$gh_json" | sed -n 's/.*"defaultBranchRef":{"name":"\([^"]*\)".*/\1/p')"
		fi
	fi

	# Fall back to the locally-checked-out branch when gh didn't tell us
	# (no remote, no auth, or repo view failed). Without this fallback the
	# orchestrator has no value to substitute for {{DEFAULT_BRANCH}}.
	if [[ -z "$default_branch" ]]; then
		default_branch="$(git -C "$cwd" symbolic-ref --short HEAD 2>/dev/null || echo "")"
	fi
fi

# --- languages ---------------------------------------------------------------
# A `templates/` payload is NOT a project language marker (#976). A generator
# repo — this plugin repo above all — ships template files that ARE marker files
# (bootstrap's `templates/languages/python/ops-api/requirements.txt`,
# `templates/languages/javascript/tsconfig.json`); counting them detected the
# plugin repo itself as python+javascript, so the §3.5 review loop dispatched the
# python panel instead of `development-claude-plugin:review`. Pruning any
# `templates/` directory keeps such payloads out of detection while leaving a
# real target's root-level markers — and a runtime `templates/` dir of `.html`
# views, which carries no manifest markers — untouched.
#
# `-mindepth 1` guards the start directory: `find` applies the prune expression
# to `$cwd` itself, so without it a repo checked out into a directory literally
# named `templates` (or any other pruned name) would match `*/templates` at depth
# 0, prune the whole tree, and silently detect zero languages. Skipping depth 0
# means the root is always descended into regardless of its name, while every
# deeper prune still fires.
#
# A composition repo's root `mfe-contract/` is bootstrap §3m's own publish
# output (#1899), not application code, so it is pruned there too — otherwise
# its package.json reads as javascript and §3m's language guard stops a re-run.
#
# The repo-root `tests/acceptance/` tree is where the pipeline writes acceptance
# harnesses (`tests/acceptance/<surface>/`, #243), so it is pruned for every
# language's markers (#2930). A GitOps repo whose only JavaScript is a Playwright
# harness's package.json detected as javascript, and resolve-issue loaded the
# javascript profile and panel instead of kubernetes. The prune is anchored at
# `$cwd` and unconditional: a nested `services/api/tests/acceptance/` or a
# root `tests/e2e/` still counts. Like the mfe-contract prune it is a `$cwd`
# path, not a `*/<dir>` token, so the topic-marker parity suites do not see it.
#
# A marker file git reports as IGNORED is not a project language marker (#3029).
# A composition repo keeps local checkouts of its member repos beside its own
# files and git-ignores them; their package.json counted, so the composition
# detected as javascript and resolve-issue loaded the wrong resolve-profile.
# Inside a git work tree each hit is therefore asked `git check-ignore`, and only
# its exit 0 (ignored) drops it. An untracked file that is not ignored still
# counts, and so does any hit check-ignore cannot judge (exit 128). A directory
# that is not a git work tree, or a host with no git, is scanned exactly as
# before. detect_lang's prune set is untouched: the topic-marker suites derive it.
# is_ignored is the one copy of that test: detect_lang, the is_react search and
# the language_meta scans all call it (#3037, #3038), so language_meta and
# is_react never read a manifest `languages` skipped. A $cwd that an enclosing
# repository itself ignores is scanned as if outside a work tree, since that
# repository's ignore rules say nothing about the project being detected.
in_work_tree="false"
if [[ "$(git -C "$cwd" rev-parse --is-inside-work-tree 2>/dev/null)" == "true" ]] &&
	! git -C "$cwd" check-ignore -q -- . 2>/dev/null; then
	in_work_tree="true"
fi

# is_ignored PATH — true only when git reports PATH (absolute under $cwd, or
# relative to it) as ignored. Relative to $cwd, so a symlinked prefix (macOS
# /tmp -> /private/tmp) can never read as a path outside the repository.
is_ignored() {
	[[ "$in_work_tree" == "true" ]] && git -C "$cwd" check-ignore -q -- "${1#"$cwd"/}" 2>/dev/null
}

# drop_ignored — the newline-separated path list on stdin, less every path
# is_ignored reports.
drop_ignored() {
	local p
	while IFS= read -r p; do
		if [[ -n "$p" ]] && ! is_ignored "$p"; then printf '%s\n' "$p"; fi
	done
}

detect_lang() {
	local lang="$1"
	shift
	local -a mfe_prune=()
	[[ -f "$cwd/.claude-workspace.yaml" ]] && mfe_prune=(-path "$cwd/mfe-contract" -prune -o)
	local hit
	for marker in "$@"; do
		while IFS= read -r -d '' hit; do
			is_ignored "$hit" && continue
			printf '%s\n' "$lang"
			return
		done < <(find "$cwd" -mindepth 1 ${mfe_prune[@]+"${mfe_prune[@]}"} \
			-path "$cwd/tests/acceptance" -prune -o \
			-path '*/node_modules' -prune -o \
			-path '*/.git' -prune -o \
			-path '*/vendor' -prune -o \
			-path '*/.build' -prune -o \
			-path '*/dist' -prune -o \
			-path '*/templates' -prune -o \
			-name "$marker" -print0 2>/dev/null)
	done
}

langs=()
[[ -n "$(detect_lang swift Package.swift '*.xcodeproj' '*.xcworkspace')" ]] && langs+=("swift")
[[ -n "$(detect_lang javascript package.json tsconfig.json jsconfig.json)" ]] && langs+=("javascript")
[[ -n "$(detect_lang python pyproject.toml requirements.txt setup.py)" ]] && langs+=("python")
# Go (#870): a ROOT go.mod carrying a `module` directive — filename presence
# alone is not enough (a malformed/empty go.mod must not emit a false token).
# Nested go.mod files don't count; known slice-A limitation: a go.work
# workspace with only nested modules detects as not-Go — a PURE-Go workspace
# then lands in the bootstrap no-language question (that is the surfacing
# mechanism); a polyglot workspace is NOT surfaced in slice A (no go.work
# signal exists yet). go.sum is deliberately ignored — neither required nor
# consulted.
if [[ -f "$cwd/go.mod" ]] && grep -qE '^[[:space:]]*module[[:space:]]+[^[:space:]]+' "$cwd/go.mod" 2>/dev/null; then
	langs+=("go")
fi
[[ -n "$(detect_lang java build.gradle 'build.gradle.kts' settings.gradle 'settings.gradle.kts' pom.xml)" ]] && langs+=("java")

languages_json="["
for i in "${!langs[@]}"; do
	[[ "$i" -gt 0 ]] && languages_json+=","
	languages_json+="$(json_str "${langs[$i]}")"
done
languages_json+="]"

# --- python version + pytest-cov --------------------------------------------
# Both only meaningful when Python is in the detected language set. We still
# emit defaults ("3.12" / false) when Python isn't detected so the
# orchestrator doesn't have to special-case the JSON shape.
python_version=""
python_version_source="default"
has_pytest_cov="false"

python_in_langs="false"
for l in ${langs[@]+"${langs[@]}"}; do
	[[ "$l" == "python" ]] && python_in_langs="true"
done

if [[ "$python_in_langs" == "true" ]]; then
	pyproject="$cwd/pyproject.toml"

	# ONE interpreter for both tomllib probes below (#2313): the first of these
	# on PATH whose `import tomllib` (stdlib 3.11+) succeeds. The bare python3
	# alone is not enough — on a host whose Homebrew Python links only the
	# versioned names, python3 is the system /usr/bin/python3 (3.9 on macOS).
	# Empty when none qualifies: both probes are then skipped, exactly as when
	# no python3 exists at all.
	toml_python=""
	for cand in python3.14 python3.13 python3.12 python3.11 python3; do
		if command -v "$cand" >/dev/null 2>&1 && "$cand" -c 'import tomllib' >/dev/null 2>&1; then
			toml_python="$cand"
			break
		fi
	done

	# Parse `requires-python` and strip operators (>=, ~=, ^, <, >). Prefer
	# tomllib; fall back to grep so the script doesn't hard-require a recent
	# Python on the host.
	if [[ -f "$pyproject" && -n "$toml_python" ]]; then
		python_version="$(
			"$toml_python" - <<EOF 2>/dev/null || true
import re, sys
try:
    import tomllib
    with open("$pyproject", "rb") as f:
        data = tomllib.load(f)
    rp = data.get("project", {}).get("requires-python", "")
    m = re.search(r"\d+\.\d+", rp)
    print(m.group(0) if m else "")
except Exception:
    pass
EOF
		)"
	fi

	# Fallback: grep for "requires-python" if Python's tomllib path didn't
	# yield anything (no tomllib-capable Python on host, malformed file, etc.).
	if [[ -z "$python_version" && -f "$pyproject" ]]; then
		# `|| true`: a no-match grep exits 1, which under `set -euo pipefail`
		# (pipefail) would abort the script before the 3.12 fallback below — the
		# common case of a pyproject.toml without `requires-python`.
		python_version="$(grep -E '^[[:space:]]*requires-python' "$pyproject" 2>/dev/null |
			grep -oE '[0-9]+\.[0-9]+' | head -n1 || true)"
	fi

	# Sensible default — current stable interpreter at time of writing.
	# Track whether the version was parsed from a manifest or guessed, so
	# downstream can distinguish a real pin from a fallback (#258 reliability).
	if [[ -n "$python_version" ]]; then
		python_version_source="parsed"
	else
		python_version="3.12"
		python_version_source="default"
	fi

	# pytest-cov detection: search pyproject dev extras + requirements files.
	if [[ -f "$pyproject" && -n "$toml_python" ]]; then
		if "$toml_python" - <<EOF >/dev/null 2>&1; then
import sys
try:
    import tomllib
    with open("$pyproject", "rb") as f:
        data = tomllib.load(f)
    deps = data.get("project", {}).get("optional-dependencies", {}).get("dev", [])
    for d in deps:
        if d.lower().startswith("pytest-cov"):
            sys.exit(0)
    sys.exit(1)
except Exception:
    sys.exit(1)
EOF
			has_pytest_cov="true"
		fi
	fi

	# Also scan requirements*.txt files (a common pattern for projects that
	# split runtime + dev deps across multiple manifest files).
	if [[ "$has_pytest_cov" == "false" ]]; then
		for rf in "$cwd"/requirements*.txt; do
			[[ -f "$rf" ]] || continue
			if grep -qiE '^[[:space:]]*pytest-cov' "$rf" 2>/dev/null; then
				has_pytest_cov="true"
				break
			fi
		done
	fi
fi

# --- java version + build system + jacoco -----------------------------------
# Only meaningful when Java is detected. Gradle-first (#296): when both Gradle
# and Maven markers exist, classify as gradle. Maven is recorded but
# unsupported. Version sources, in priority order: Gradle toolchain
# `JavaLanguageVersion.of(N)`, Gradle source/targetCompatibility, `.java-version`,
# then Maven compiler properties; default to the current LTS.
java_version=""
java_version_source="default"
java_build_system=""
has_jacoco="false"

java_in_langs="false"
for l in ${langs[@]+"${langs[@]}"}; do
	[[ "$l" == "java" ]] && java_in_langs="true"
done

if [[ "$java_in_langs" == "true" ]]; then
	# Candidate build files (prune build-output + VCS dirs). Newline-separated;
	# passed unquoted to grep below, which is safe for the conventional
	# space-free Gradle/Maven filenames these globs match.
	# `-path '*/templates' -prune` keeps a generator repo's template payloads out
	# of the build-metadata scan too (#976): a repo with a genuine root
	# build.gradle.kts that ALSO ships gradle templates must parse its version /
	# DSL / JaCoCo from the REAL build, never a template file (which would be
	# reported as version_source="parsed" and break the #258 reliability
	# contract). `-mindepth 1` guards a repo dir literally named `templates`.
	# Every scan here and in the Swift block drops what is_ignored reports, so a
	# git-ignored member checkout never feeds language_meta (#3038).
	gradle_files="$(find "$cwd" -mindepth 1 \
		-path '*/.git' -prune -o \
		-path '*/.gradle' -prune -o \
		-path '*/build' -prune -o \
		-path '*/templates' -prune -o \
		\( -name 'build.gradle' -o -name 'build.gradle.kts' \) -print 2>/dev/null | drop_ignored)"
	pom_files="$(find "$cwd" -mindepth 1 \
		-path '*/.git' -prune -o \
		-path '*/target' -prune -o \
		-path '*/templates' -prune -o \
		-name 'pom.xml' -print 2>/dev/null | drop_ignored)"

	# Build system: Gradle wins when both are present.
	gradle_settings="$(find "$cwd" -mindepth 1 \
		-path '*/.git' -prune -o \
		-path '*/templates' -prune -o \
		\( -name 'settings.gradle' -o -name 'settings.gradle.kts' \) -print 2>/dev/null | drop_ignored)"
	gradle_settings="${gradle_settings%%$'\n'*}"
	if [[ -n "$gradle_files" || -n "$gradle_settings" ]]; then
		java_build_system="gradle"
	elif [[ -n "$pom_files" ]]; then
		java_build_system="maven"
	fi

	# Gradle DSL flavor (#343 Kotlin-DSL-only policy). The family maintains
	# ONLY build.gradle.kts; a Groovy build.gradle must be converted to be
	# maintained, and Maven is out of scope. Emit the flavor so consumers
	# (bootstrap, maintenance) can route: "kotlin" → proceed; "groovy" →
	# needs conversion; "" → not Gradle (Maven/none). A `.kts` anywhere wins
	# (a repo with both is treated as Kotlin — that's the one we maintain).
	# A here-string, never `printf … | grep -q`: grep -q exits on its first
	# match, printf's next write then fails with EPIPE, and pipefail turns the
	# match into a miss — a repo with both DSLs was reported "groovy" under load.
	java_gradle_dsl=""
	if [[ "$java_build_system" == "gradle" ]]; then
		if grep -q '\.kts$' <<<"$gradle_files"$'\n'"$gradle_settings"; then
			java_gradle_dsl="kotlin"
		elif [[ -n "$gradle_files" || -n "$gradle_settings" ]]; then
			java_gradle_dsl="groovy"
		fi
	fi

	# --- version (first match wins) ---
	# 1) Gradle toolchain languageVersion = JavaLanguageVersion.of(N)
	if [[ -z "$java_version" && -n "$gradle_files" ]]; then
		# shellcheck disable=SC2086
		java_version="$(grep -hoE 'JavaLanguageVersion\.of\([0-9]+\)' $gradle_files 2>/dev/null |
			grep -oE '[0-9]+' | head -n1 || true)"
	fi
	# 2) Gradle source/targetCompatibility (JavaVersion.VERSION_N or numeric)
	if [[ -z "$java_version" && -n "$gradle_files" ]]; then
		# shellcheck disable=SC2086
		java_version="$(grep -hoE '(source|target)Compatibility[^0-9]*[0-9]+' $gradle_files 2>/dev/null |
			grep -oE '[0-9]+' | head -n1 || true)"
	fi
	# 3) .java-version (asdf / jenv)
	if [[ -z "$java_version" && -f "$cwd/.java-version" ]]; then
		java_version="$(grep -oE '[0-9]+' "$cwd/.java-version" 2>/dev/null | head -n1 || true)"
	fi
	# 4) Maven compiler properties
	if [[ -z "$java_version" && -n "$pom_files" ]]; then
		# shellcheck disable=SC2086
		java_version="$(grep -hoE '<(maven\.compiler\.release|java\.version|maven\.compiler\.source)>[0-9]+' $pom_files 2>/dev/null |
			grep -oE '[0-9]+' | head -n1 || true)"
	fi
	# Default to the current LTS at time of writing. Track parsed-vs-guessed
	# (#258 reliability) — the build SHOULD declare its toolchain, and the
	# maintainer's forward-compat matrix (deploy on LTS, probe newer non-LTS)
	# needs to know the real declared version, not a fallback.
	if [[ -n "$java_version" ]]; then
		java_version_source="parsed"
	else
		java_version="21"
		java_version_source="default"
	fi

	# --- jacoco (coverage analog of pytest-cov) ---
	# shellcheck disable=SC2086
	if [[ -n "$gradle_files" ]] && grep -qE 'jacoco' $gradle_files 2>/dev/null; then
		has_jacoco="true"
	elif [[ -n "$pom_files" ]] && grep -qE 'jacoco-maven-plugin' $pom_files 2>/dev/null; then
		has_jacoco="true"
	fi
fi

# --- swift version + build system + coverage --------------------------------
# Only meaningful when Swift is detected (#297 Slice A). Build system: Xcode
# wins when an .xcodeproj/.xcworkspace is present (the app is the product); a
# bare Package.swift (no Xcode project) is SwiftPM. Version sources, first match
# wins: Package.swift `// swift-tools-version:`, then `.swift-version`, then the
# Xcode `SWIFT_VERSION` build setting; default to the current stable. Coverage
# is toolchain-built-in for Swift (no JaCoCo-style dependency to declare), so
# `has_cov` records the real precondition: whether test targets exist to measure.
swift_version=""
swift_version_source="default"
swift_build_system=""
has_swift_cov="false"

swift_in_langs="false"
for l in ${langs[@]+"${langs[@]}"}; do
	[[ "$l" == "swift" ]] && swift_in_langs="true"
done

if [[ "$swift_in_langs" == "true" ]]; then
	# Build system: Xcode wins when a project/workspace is present. The
	# `templates` prune (+ `-mindepth 1`) keeps a generator repo's Swift template
	# payloads out of the build-system/version scan too (#976), the same
	# #258-reliability guard the Java scan uses.
	xcode_proj="$(find "$cwd" -mindepth 1 \
		-path '*/.git' -prune -o \
		-path '*/.build' -prune -o \
		-path '*/templates' -prune -o \
		\( -name '*.xcodeproj' -o -name '*.xcworkspace' \) -print 2>/dev/null | drop_ignored)"
	xcode_proj="${xcode_proj%%$'\n'*}"
	package_swift="$(find "$cwd" -mindepth 1 \
		-path '*/.git' -prune -o \
		-path '*/.build' -prune -o \
		-path '*/templates' -prune -o \
		-name 'Package.swift' -print 2>/dev/null | drop_ignored)"
	package_swift="${package_swift%%$'\n'*}"
	if [[ -n "$xcode_proj" ]]; then
		swift_build_system="xcode"
	elif [[ -n "$package_swift" ]]; then
		swift_build_system="swiftpm"
	fi

	# --- version (first match wins) ---
	# 1) Package.swift tools-version pin: `// swift-tools-version:6.0`
	if [[ -z "$swift_version" && -n "$package_swift" ]]; then
		swift_version="$(grep -oiE 'swift-tools-version:[[:space:]]*[0-9]+(\.[0-9]+)?' "$package_swift" 2>/dev/null |
			grep -oE '[0-9]+(\.[0-9]+)?' | head -n1 || true)"
	fi
	# 2) .swift-version (swiftenv)
	if [[ -z "$swift_version" && -f "$cwd/.swift-version" ]]; then
		swift_version="$(grep -oE '[0-9]+(\.[0-9]+)?' "$cwd/.swift-version" 2>/dev/null | head -n1 || true)"
	fi
	# 3) Xcode SWIFT_VERSION build setting (language mode) from the pbxproj
	if [[ -z "$swift_version" ]]; then
		pbxproj="$(find "$cwd" -mindepth 1 \
			-path '*/.git' -prune -o \
			-path '*/templates' -prune -o \
			-name 'project.pbxproj' -print 2>/dev/null | drop_ignored)"
		pbxproj="${pbxproj%%$'\n'*}"
		if [[ -n "$pbxproj" ]]; then
			swift_version="$(grep -oE 'SWIFT_VERSION = [0-9]+(\.[0-9]+)?' "$pbxproj" 2>/dev/null |
				grep -oE '[0-9]+(\.[0-9]+)?' | head -n1 || true)"
		fi
	fi
	# Default to the current stable Swift at time of writing. Track parsed-vs-
	# guessed (#258 reliability) — Swift 6 migration work (Slice G) needs the
	# real declared version, not a fallback.
	if [[ -n "$swift_version" ]]; then
		swift_version_source="parsed"
	else
		swift_version="6.0"
		swift_version_source="default"
	fi

	# --- coverage precondition: test targets present ---
	# SwiftPM: a `.testTarget(` in Package.swift or a Tests/ dir. Otherwise any
	# XCTest file (conventionally named `*Tests.swift` / `*Test.swift`).
	if [[ -n "$package_swift" ]] && grep -qE '\.testTarget\(' "$package_swift" 2>/dev/null; then
		has_swift_cov="true"
	elif [[ -d "$cwd/Tests" ]]; then
		has_swift_cov="true"
	elif [[ -n "$(find "$cwd" -mindepth 1 \
		-path '*/.git' -prune -o \
		-path '*/.build' -prune -o \
		-path '*/templates' -prune -o \
		\( -name '*Tests.swift' -o -name '*Test.swift' \) -print 2>/dev/null | drop_ignored)" ]]; then
		has_swift_cov="true"
	fi
fi

# --- go version + toolchain + module (#870, slice A of #868) -----------------
# Only meaningful when Go is detected. All three come from the ROOT go.mod —
# the same root-manifest rule as Python's pyproject.toml. `version` is the
# `go` directive (the module's minimum Go version); `toolchain` is the
# optional pinned toolchain, kept verbatim (e.g. "go1.25.1") because
# runtime-upgrade (#876) bumps both. Plain greps: a malformed go.mod yields
# empty matches and falls through to defaults — never a crash (#271 lesson).
go_version=""
go_version_source="default"
go_toolchain=""
go_module=""

go_in_langs="false"
for l in ${langs[@]+"${langs[@]}"}; do
	[[ "$l" == "go" ]] && go_in_langs="true"
done

if [[ "$go_in_langs" == "true" ]]; then
	gomod="$cwd/go.mod"
	# Same directive regex as the language gate above, so a matched gate can
	# never yield an empty module; strip quotes (go.mod allows a quoted path)
	# and CRs (CRLF-authored files) so json_str never embeds them.
	go_module="$(grep -E '^[[:space:]]*module[[:space:]]+[^[:space:]]+' "$gomod" 2>/dev/null |
		head -n1 | awk '{print $2}' | tr -d '"\r' || true)"
	# Capture the FULL `go` directive first (modern `go mod tidy` writes
	# three-part directives, `go 1.24.5`), then NORMALIZE `version` to
	# major.minor (the python parse pattern) — consumers compare it as
	# major.minor; patch precision lives in `toolchain` (below).
	go_full="$(grep -E '^[[:space:]]*go[[:space:]]+[0-9]+\.[0-9]+' "$gomod" 2>/dev/null |
		head -n1 | grep -oE '[0-9]+(\.[0-9]+)+' | head -n1 || true)"
	go_version="$(printf '%s' "$go_full" | grep -oE '^[0-9]+\.[0-9]+' || true)"
	go_toolchain="$(grep -E '^[[:space:]]*toolchain[[:space:]]+[^[:space:]]+' "$gomod" 2>/dev/null |
		head -n1 | awk '{print $2}' | tr -d '"\r' || true)"
	# No toolchain directive + a three-part go directive: per the Go module
	# spec the go directive IS the effective toolchain pin (go1.24.5) —
	# synthesize it so the patch precision #876 acts on survives into the
	# JSON instead of silently degrading to "".
	if [[ -z "$go_toolchain" ]] && printf '%s' "$go_full" | grep -qE '^[0-9]+\.[0-9]+\.[0-9]+$'; then
		go_toolchain="go$go_full"
	fi

	# Default to a recent stable Go (update alongside runtime-upgrade #876).
	# Track parsed-vs-guessed (#258 reliability) — toolchain bumps need the
	# real declared version, not this fallback.
	if [[ -n "$go_version" ]]; then
		go_version_source="parsed"
	else
		go_version="1.26"
		go_version_source="default"
	fi
fi

# --- interfaces (issue #242) -------------------------------------------------
# The runtime interface(s) through which a deployed build is exercised — the
# signal that lets bootstrap render interface-appropriate acceptance tests
# (#243). A *set*: a project can be several at once (a CLI plus a web UI). v1
# heuristics are PYTHON-only; other languages emit their own under their
# plugins, so `interfaces` is [] when Python isn't detected. Detection is
# ADVISORY — `--interfaces` overrides it outright.
#
# The Flask/Django dependency alone can't tell rest from web-ui — the UI
# markers disambiguate: a web framework serving templates/static/a frontend
# build is a browser UI (web-ui); serving neither is a bare API (rest).
# `library` is the fallback — a [project] build target with no cli/rest/web-ui.
interfaces_json="[]"
# Space-separated interface names (e.g. "cli web-ui"), used below to decide
# whether the interface-gated acceptance artifacts are an expected gap (#714).
detected_ifaces=""

# emit_interfaces_json: newline-separated "interface|evidence" pairs -> JSON array.
emit_interfaces_json() {
	local pairs="$1" out="[" first=1 line iface ev
	while IFS= read -r line; do
		[[ -z "$line" ]] && continue
		iface="${line%%|*}"
		ev="${line#*|}"
		[[ $first -eq 1 ]] && first=0 || out+=","
		out+="$(printf '{"interface":%s,"evidence":%s}' "$(json_str "$iface")" "$(json_str "$ev")")"
	done <<<"$pairs"
	out+="]"
	printf '%s' "$out"
}

if [[ -n "$interfaces_override" ]]; then
	# User-specified set wins outright; each named interface records the override.
	iface_pairs=""
	iface_oldifs="$IFS"
	IFS=','
	for iface in $interfaces_override; do
		iface="$(printf '%s' "$iface" | tr -d '[:space:]')"
		[[ -z "$iface" ]] && continue
		iface_pairs+="$iface|user override"$'\n'
	done
	IFS="$iface_oldifs"
	interfaces_json="$(emit_interfaces_json "$iface_pairs")"
	detected_ifaces="$(printf '%s' "$iface_pairs" | sed 's/|.*//' | tr '\n' ' ')"
elif [[ "$python_in_langs" == "true" ]]; then
	pyproject="$cwd/pyproject.toml"
	iface_pairs=""

	# Lowercased pyproject as a dependency haystack for framework/lib checks.
	# Coarse (the whole file, not just [dependencies]) but adequate for a
	# name-presence heuristic, and it degrades to "" when there's no pyproject.
	dep_hay=""
	[[ -f "$pyproject" ]] && dep_hay="$(tr '[:upper:]' '[:lower:]' <"$pyproject" 2>/dev/null || true)"

	# --- cli: an installable entry point, a runnable module, or a CLI framework.
	cli_ev=""
	if [[ -f "$pyproject" ]] && grep -qE '^\[project\.scripts\]' "$pyproject" 2>/dev/null; then
		cli_ev="[project.scripts] entry point in pyproject.toml"
	elif [[ -f "$pyproject" ]] && grep -qE '^\[project\.entry-points\."?console_scripts"?\]' "$pyproject" 2>/dev/null; then
		cli_ev="console_scripts entry point in pyproject.toml"
	elif find "$cwd" \
		-path '*/.git' -prune -o \
		-path '*/.venv' -prune -o \
		-path '*/venv' -prune -o \
		-path '*/.tox' -prune -o \
		-path '*/node_modules' -prune -o \
		-path '*/.build' -prune -o \
		-path '*/dist' -prune -o \
		-name '__main__.py' -print 2>/dev/null | grep -q .; then
		cli_ev="__main__.py runnable module present"
	elif [[ -n "$dep_hay" ]] && printf '%s' "$dep_hay" | grep -qE '(^|[^a-z])(click|typer)([^a-z]|$)'; then
		cli_ev="click/typer in dependencies"
	fi
	[[ -n "$cli_ev" ]] && iface_pairs+="cli|$cli_ev"$'\n'

	# --- web framework? -> rest vs web-ui, disambiguated by UI markers.
	web_fw=""
	if [[ -n "$dep_hay" ]]; then
		for fw in fastapi flask django starlette aiohttp sanic tornado bottle falcon quart; do
			if printf '%s' "$dep_hay" | grep -qE "(^|[^a-z])$fw([^a-z]|\$)"; then
				web_fw="$fw"
				break
			fi
		done
	fi
	if [[ -n "$web_fw" ]]; then
		ui_ev=""
		# 1) a server-side template engine in deps
		if printf '%s' "$dep_hay" | grep -qE '(^|[^a-z])jinja2([^a-z]|$)'; then
			ui_ev="$web_fw + jinja2 in dependencies (server-rendered templates)"
		fi
		# 2) template/static assets wired into pyproject package-data
		if [[ -z "$ui_ev" && -f "$pyproject" ]] && grep -qiE '(templates?/|static/|\.html)' "$pyproject" 2>/dev/null; then
			ui_ev="$web_fw + templates/static in pyproject package-data"
		fi
		# 3) a templates/ or static/ directory in the source tree
		if [[ -z "$ui_ev" ]]; then
			ui_dir="$(find "$cwd" \
				-path '*/.git' -prune -o \
				-path '*/.venv' -prune -o \
				-path '*/venv' -prune -o \
				-path '*/node_modules' -prune -o \
				-path '*/.build' -prune -o \
				-type d \( -name templates -o -name static \) -print -quit 2>/dev/null)"
			[[ -n "$ui_dir" ]] && ui_ev="$web_fw + ${ui_dir##*/}/ directory in source tree"
		fi
		# 4) a frontend build (package.json with a build script) alongside python
		if [[ -z "$ui_ev" ]]; then
			fe_pkg="$(find "$cwd" -maxdepth 2 -name package.json \
				-not -path '*/node_modules/*' -not -path '*/.git/*' -print -quit 2>/dev/null)"
			if [[ -n "$fe_pkg" ]] && grep -qE '"build"[[:space:]]*:' "$fe_pkg" 2>/dev/null; then
				ui_ev="$web_fw + frontend build (package.json build script)"
			fi
		fi
		if [[ -n "$ui_ev" ]]; then
			iface_pairs+="web-ui|$ui_ev"$'\n'
		else
			iface_pairs+="rest|$web_fw in dependencies (no server-rendered UI detected)"$'\n'
		fi
	fi

	# --- library: a [project] build target with no runtime interface of its own.
	if [[ -z "$iface_pairs" && -f "$pyproject" ]] && grep -qE '^\[project\]' "$pyproject" 2>/dev/null; then
		iface_pairs="library|[project] build target with no cli/rest/web-ui interface"$'\n'
	fi

	interfaces_json="$(emit_interfaces_json "$iface_pairs")"
	detected_ifaces="$(printf '%s' "$iface_pairs" | sed 's/|.*//' | tr '\n' ' ')"
fi

# --- language_meta (nested per-language detection metadata) ------------------
# Replaces the former flat python_version / has_pytest_cov keys; keyed by
# language so each carries its own metadata (issue #305). Only detected
# languages get an entry.
language_meta_json="{"
lm_first=1
if [[ "$python_in_langs" == "true" ]]; then
	[[ $lm_first -eq 1 ]] && lm_first=0 || language_meta_json+=","
	language_meta_json+="$(printf '"python":{"version":%s,"version_source":%s,"has_cov":%s}' \
		"$(json_str "$python_version")" "$(json_str "$python_version_source")" "$(json_bool "$has_pytest_cov")")"
fi
if [[ "$java_in_langs" == "true" ]]; then
	[[ $lm_first -eq 1 ]] && lm_first=0 || language_meta_json+=","
	language_meta_json+="$(printf '"java":{"version":%s,"version_source":%s,"build_system":%s,"gradle_dsl":%s,"has_cov":%s}' \
		"$(json_str "$java_version")" "$(json_str "$java_version_source")" "$(json_str "$java_build_system")" "$(json_str "$java_gradle_dsl")" "$(json_bool "$has_jacoco")")"
fi
if [[ "$swift_in_langs" == "true" ]]; then
	[[ $lm_first -eq 1 ]] && lm_first=0 || language_meta_json+=","
	language_meta_json+="$(printf '"swift":{"version":%s,"version_source":%s,"build_system":%s,"has_cov":%s}' \
		"$(json_str "$swift_version")" "$(json_str "$swift_version_source")" "$(json_str "$swift_build_system")" "$(json_bool "$has_swift_cov")")"
fi
if [[ "$go_in_langs" == "true" ]]; then
	[[ $lm_first -eq 1 ]] && lm_first=0 || language_meta_json+=","
	language_meta_json+="$(printf '"go":{"version":%s,"version_source":%s,"toolchain":%s,"module":%s}' \
		"$(json_str "$go_version")" "$(json_str "$go_version_source")" "$(json_str "$go_toolchain")" "$(json_str "$go_module")")"
fi
language_meta_json+="}"

# --- dockerfile --------------------------------------------------------------
has_dockerfile="false"
if [[ -f "$cwd/Dockerfile" ]] ||
	[[ -f "$cwd/docker/Dockerfile" ]] ||
	find "$cwd" -maxdepth 3 -name 'Dockerfile' -not -path '*/node_modules/*' -not -path '*/.git/*' -print -quit 2>/dev/null | grep -q .; then
	has_dockerfile="true"
fi

# --- ko (Go's blessed, Dockerfile-less image path) — #875 -------------------
# A committed root .ko.yaml means the repo builds its image with ko, not a
# Dockerfile. This drives the ko-image workflow's required `image` context in
# branch protection (the ko analogue of has_dockerfile), so bootstrap enforces
# the ko image gate the same way it enforces the Dockerfile one.
has_ko="false"
if [[ -f "$cwd/.ko.yaml" || -f "$cwd/.ko.yml" ]]; then
	has_ko="true"
fi

# --- containers + contracts (issue #799) -------------------------------------
# The named deployable images this repo builds, detected across the family's
# blessed mechanisms and emitted as evidence-bearing entries (not a boolean), so
# C4 seeding (#791) and c4_drift (#793) can name real containers. Purely additive:
# has_dockerfile keeps its exact prior semantics.

# emit_containers_json: newline-separated "name|source|evidence" -> JSON array.
emit_containers_json() {
	local pairs="$1" out="[" first=1 line nm rest src ev
	while IFS= read -r line; do
		[[ -z "$line" ]] && continue
		nm="${line%%|*}"
		rest="${line#*|}"
		src="${rest%%|*}"
		ev="${rest#*|}"
		[[ $first -eq 1 ]] && first=0 || out+=","
		out+="$(printf '{"name":%s,"source":%s,"evidence":%s}' \
			"$(json_str "$nm")" "$(json_str "$src")" "$(json_str "$ev")")"
	done <<<"$pairs"
	out+="]"
	printf '%s' "$out"
}

# emit_contracts_json: newline-separated "type|evidence" -> JSON array.
emit_contracts_json() {
	local pairs="$1" out="[" first=1 line ty ev
	while IFS= read -r line; do
		[[ -z "$line" ]] && continue
		ty="${line%%|*}"
		ev="${line#*|}"
		[[ $first -eq 1 ]] && first=0 || out+=","
		out+="$(printf '{"type":%s,"evidence":%s}' "$(json_str "$ty")" "$(json_str "$ev")")"
	done <<<"$pairs"
	out+="]"
	printf '%s' "$out"
}

# repo_dir_name: the repository's directory name, worktree-SAFE (#833). Inside a
# git worktree (e.g. a resolve-issue worktree under .claude/worktrees/<name>),
# `basename "$cwd"` is the WORKTREE's name, not the repo — which wrongly named a
# seeded container after the worktree dir (session c2561459). `git rev-parse
# --git-common-dir` resolves to the MAIN repo's .git regardless of which worktree
# we're in; its parent directory is the main checkout's toplevel, whose basename
# is the repo name. Falls back to `basename "$cwd"` only when cwd is not a git
# repo at all (State A, before `git init`).
repo_dir_name() {
	local common_dir root
	# --git-common-dir resolves to the MAIN repo's .git even from a linked
	# worktree (--path-format=absolute guarantees an absolute path; needs git
	# >= 2.31). Only the standard "<root>/.git" shape lets us take its PARENT as
	# the repo toplevel — a submodule (".git/modules/<p>"), a --separate-git-dir,
	# or a bare setup does NOT, so those fall back to the checkout dir name
	# (correct for a submodule, and .claude/worktrees don't apply to them here).
	if common_dir="$(git -C "$cwd" rev-parse --path-format=absolute --git-common-dir 2>/dev/null)" &&
		[[ -n "$common_dir" && "$(basename "$common_dir")" == ".git" ]]; then
		root="$(dirname "$common_dir")"
		basename "$root"
	else
		basename "$cwd"
	fi
}

# The gradle root project name (the deployable identifier for a bootBuildImage /
# Jib image), falling back to the repo directory name.
gradle_project_name() {
	local sf line val
	for sf in "$cwd/settings.gradle.kts" "$cwd/settings.gradle"; do
		[[ -f "$sf" ]] || continue
		# first uncommented rootProject.name assignment
		line="$(grep -E '^[[:space:]]*rootProject\.name[[:space:]]*=' "$sf" 2>/dev/null | head -1 || true)"
		[[ -z "$line" ]] && continue
		# the value must be a quoted LITERAL directly after '=' — this rejects a
		# non-literal form like `= System.getenv("APP_NAME")` (whose first quote
		# would otherwise be mistaken for the name), falling through to basename.
		val="${line#*=}"
		val="${val#"${val%%[![:space:]]*}"}" # strip leading whitespace
		case "$val" in
		\"*)
			val="${val#\"}"
			val="${val%%\"*}"
			;;
		\'*)
			val="${val#\'}"
			val="${val%%\'*}"
			;;
		*) val="" ;;
		esac
		[[ -n "$val" ]] && {
			printf '%s' "$val"
			return
		}
	done
	repo_dir_name
}

# gradle_plugin_applied: true when a Gradle build file APPLIES the given plugin
# id and NOT merely declares it `apply false` (the multi-module root aggregator
# pattern, which builds no image on the root). Matches the Kotlin `id("<id>")`,
# the paren-less Groovy `id '<id>'`, and the `apply plugin: "<id>"` forms; a
# dependency coordinate (`<id>:artifact`) never matches because it has a `:`
# where the closing quote would be. $2 is a dot-escaped literal.
gradle_plugin_applied() {
	local f="$1" pid="$2" lines
	lines="$(grep -E "id[[:space:]]*\\(?[[:space:]]*[\"']${pid}[\"']|apply plugin:[[:space:]]*[\"']${pid}[\"']" "$f" 2>/dev/null || true)"
	[[ -z "$lines" ]] && return 1
	# applied iff at least one matching line is NOT an `apply false` / `apply(false)`
	printf '%s\n' "$lines" | grep -qvE 'apply[[:space:]]*\(?[[:space:]]*false'
}

# extract_compose_services: the service names under a compose file's top-level
# `services:` key, indentation-agnostic (locks to the first service's indent).
extract_compose_services() {
	awk '
		BEGIN { inservices=0; svc_indent=-1 }
		/^[^[:space:]#]/ { if (inservices) inservices=0 }
		/^services:/ { inservices=1; svc_indent=-1; next }
		inservices {
			if ($0 ~ /^[[:space:]]*$/ || $0 ~ /^[[:space:]]*#/) next
			match($0, /^[[:space:]]*/); ind=RLENGTH
			if (svc_indent==-1) svc_indent=ind
			if (ind==svc_indent && $0 ~ /^[[:space:]]*["'\'']?[A-Za-z0-9._-]+["'\'']?:/) {
				name=$0
				sub(/^[[:space:]]*/,"",name)
				sub(/:.*$/,"",name)
				gsub(/["'\'']/,"",name)
				print name
			} else if (ind < svc_indent) { inservices=0 }
		}
	' "$1" 2>/dev/null || true
}

# extract_compose_builds: for each service that BUILDS (rather than only pulling a
# prebuilt `image:`), emit "context|dockerfile" — the build context and the
# Dockerfile name it builds. Both the inline scalar (`build: .`) and the block
# (`build:` / `context:` / `dockerfile:`) forms are handled. Empty fields mean the
# compose defaults (context ".", dockerfile "Dockerfile"). Used by #859 to collapse
# a compose service that builds from a Dockerfile we ALSO detected as its own
# `dockerfile`-source container — one deployable, not two.
extract_compose_builds() {
	awk '
		BEGIN { inservices=0; svc_indent=-1; buildseen=0; inbuild=0; ctx=""; dfile="" }
		function flush() {
			if (buildseen) print ctx "|" dfile
			buildseen=0; inbuild=0; ctx=""; dfile=""
		}
		/^[^[:space:]#]/ { if (inservices) { flush(); inservices=0 } }
		/^services:/ { inservices=1; svc_indent=-1; next }
		inservices {
			if ($0 ~ /^[[:space:]]*$/ || $0 ~ /^[[:space:]]*#/) next
			match($0, /^[[:space:]]*/); ind=RLENGTH
			if (svc_indent==-1) svc_indent=ind
			if (ind==svc_indent && $0 ~ /^[[:space:]]*["'\'']?[A-Za-z0-9._-]+["'\'']?:/) {
				flush()   # entering a new service — close the previous one
			} else if (ind < svc_indent) { flush(); inservices=0; next }
			# inline scalar: build: <ctx>
			if ($0 ~ /^[[:space:]]*build:[[:space:]]*[^[:space:]#]/) {
				buildseen=1; inbuild=0
				v=$0; sub(/^[[:space:]]*build:[[:space:]]*/,"",v); sub(/[[:space:]]*(#.*)?$/,"",v); gsub(/["'\'']/,"",v)
				ctx=v
			} else if ($0 ~ /^[[:space:]]*build:[[:space:]]*$/) {
				buildseen=1; inbuild=1
			} else if (inbuild && $0 ~ /^[[:space:]]*context:/) {
				v=$0; sub(/^[[:space:]]*context:[[:space:]]*/,"",v); sub(/[[:space:]]*(#.*)?$/,"",v); gsub(/["'\'']/,"",v); ctx=v
			} else if (inbuild && $0 ~ /^[[:space:]]*dockerfile:/) {
				v=$0; sub(/^[[:space:]]*dockerfile:[[:space:]]*/,"",v); sub(/[[:space:]]*(#.*)?$/,"",v); gsub(/["'\'']/,"",v); dfile=v
			}
		}
		END { if (inservices) flush() }
	' "$1" 2>/dev/null || true
}

# normalize_relpath: collapse "//", "/./", and leading "./" in a repo-relative
# path so a built Dockerfile path can be matched against a detected one. Uses sed
# (the bash `${p//\/.\//\/}` form inserts a literal backslash in the replacement).
# "../" is left as-is: a compose context above its own dir is vanishingly rare and
# never matches a repo-local Dockerfile entry anyway.
normalize_relpath() {
	printf '%s' "$1" | sed -e 's#//*#/#g' -e 's#/\./#/#g' -e 's#^\(\./\)*##' -e 's#/\.$##'
}

container_pairs="" # name|source|evidence, newline-separated
contract_pairs=""  # type|evidence, newline-separated
detection_confidence="complete"

if [[ -n "$containers_override" ]]; then
	# The user's set wins outright (mirrors --interfaces). Split into an array so
	# a field like '*' is NOT pathname-expanded against the cwd (read -a is
	# bash-3.2-safe and does no globbing).
	IFS=',' read -r -a override_names <<<"$containers_override"
	# bash 3.2: an empty array under set -u errors on "${arr[@]}" — guard it.
	for cnm in ${override_names[@]+"${override_names[@]}"}; do
		cnm="$(printf '%s' "$cnm" | tr -d '[:space:]')"
		[[ -z "$cnm" ]] && continue
		container_pairs+="$cnm|user override|user override"$'\n'
	done
else
	# --- Dockerfile / Containerfile (paths, not presence) ---
	while IFS= read -r df; do
		[[ -z "$df" ]] && continue
		rel="${df#"$cwd"/}"
		d="$(dirname "$rel")"
		bn="$(basename "$df")"
		if [[ "$d" == "." || "$d" == "docker" ]]; then
			cname="$(repo_dir_name)"
		else
			pdir="$(basename "$d")"
			if [[ "$pdir" == "docker" ]]; then cname="$(basename "$(dirname "$d")")"; else cname="$pdir"; fi
		fi
		if [[ "$bn" == "Containerfile" ]]; then csrc="containerfile"; else csrc="dockerfile"; fi
		container_pairs+="$cname|$csrc|./$rel"$'\n'
	done < <(find "$cwd" -maxdepth 3 \( -name Dockerfile -o -name Containerfile \) \
		-not -path '*/node_modules/*' -not -path '*/.git/*' -print 2>/dev/null | sort)

	# --- compose services ---
	# compose_built_df collects the repo-relative Dockerfile path each building
	# service compiles, so #859 can drop a `dockerfile`-source entry that is the
	# same deployable as a compose service that builds it.
	compose_built_df=""
	while IFS= read -r cf; do
		[[ -z "$cf" ]] && continue
		crel="${cf#"$cwd"/}"
		cdir="$(dirname "$crel")"
		while IFS= read -r svc; do
			[[ -z "$svc" ]] && continue
			container_pairs+="$svc|compose|$crel#services.$svc"$'\n'
		done < <(extract_compose_services "$cf")
		while IFS='|' read -r bctx bdfile; do
			[[ -z "$bctx" ]] && bctx="."
			[[ -z "$bdfile" ]] && bdfile="Dockerfile"
			compose_built_df+="$(normalize_relpath "$cdir/$bctx/$bdfile")"$'\n'
		done < <(extract_compose_builds "$cf")
	done < <(find "$cwd" -maxdepth 2 \
		\( -name 'docker-compose.yml' -o -name 'docker-compose.yaml' -o -name 'compose.yml' -o -name 'compose.yaml' \) \
		-not -path '*/node_modules/*' -not -path '*/.git/*' -print 2>/dev/null | sort)

	# #859: a compose service that builds from a Dockerfile we also emitted as a
	# `dockerfile`/`containerfile` container is ONE deployable — drop the Dockerfile
	# entry (its name is a repo-dir-name guess) and keep the compose service (whose
	# name is the real image identity). Match on the resolved Dockerfile path
	# (a dockerfile entry's evidence `./<rel>` vs the built `<rel>`).
	if [[ -n "$compose_built_df" ]]; then
		# Pass the built-Dockerfile set through the environment, not `-v`: a `-v`
		# value carrying newlines aborts BSD awk ("newline in string").
		container_pairs="$(printf '%s' "$container_pairs" | COMPOSE_BUILT_DF="$compose_built_df" awk -F'|' '
			BEGIN { n=split(ENVIRON["COMPOSE_BUILT_DF"], a, "\n"); for (i=1;i<=n;i++) if (a[i]!="") B[a[i]]=1 }
			NF {
				ev=$3; sub(/^\.\//,"",ev)
				if (($2=="dockerfile" || $2=="containerfile") && (ev in B)) next
				print
			}')"
	fi

	# --- bootBuildImage (Spring Boot Gradle plugin, no Dockerfile) + Jib ---
	while IFS= read -r bf; do
		[[ -z "$bf" ]] && continue
		brel="${bf#"$cwd"/}"
		bdir="$(dirname "$brel")"
		if [[ "$bdir" == "." ]]; then bname="$(gradle_project_name)"; else bname="$(basename "$bdir")"; fi
		if gradle_plugin_applied "$bf" 'com\.google\.cloud\.tools\.jib'; then
			container_pairs+="$bname|jib|Jib plugin applied in $brel"$'\n'
		fi
		# bootBuildImage is available when the Spring Boot plugin is APPLIED (not
		# `apply false`, not a dependency coordinate), or configured explicitly via
		# a bootBuildImage task block. The literal fallback is GATED so it does not
		# re-admit an `apply false` aggregator root (which may still mention the
		# task in a subprojects{} block or a comment) that builds no image itself.
		if gradle_plugin_applied "$bf" 'org\.springframework\.boot' ||
			{ grep -qE 'bootBuildImage' "$bf" 2>/dev/null &&
				! grep -qE 'org\.springframework\.boot.*apply[[:space:]]*\(?[[:space:]]*false' "$bf" 2>/dev/null; }; then
			container_pairs+="$bname|bootBuildImage|bootBuildImage via the Spring Boot Gradle plugin in $brel"$'\n'
		fi
	done < <(find "$cwd" -maxdepth 2 \( -name 'build.gradle.kts' -o -name 'build.gradle' \) \
		-not -path '*/build/*' -not -path '*/.git/*' -print 2>/dev/null | sort)
fi

# --- contracts (OpenAPI + proto), independent of the --containers override ---
while IFS= read -r sp; do
	[[ -z "$sp" ]] && continue
	contract_pairs+="openapi|${sp#"$cwd"/}"$'\n'
done < <(find "$cwd" -maxdepth 3 \
	\( -iname 'openapi.yaml' -o -iname 'openapi.yml' -o -iname 'openapi.json' \
	-o -iname 'swagger.yaml' -o -iname 'swagger.yml' -o -iname 'swagger.json' \
	-o -iname '*.openapi.yaml' -o -iname '*.openapi.yml' -o -iname '*.openapi.json' \) \
	-not -path '*/node_modules/*' -not -path '*/.git/*' \
	-not -path '*/build/*' -not -path '*/.build/*' -not -path '*/dist/*' -not -path '*/target/*' \
	-print 2>/dev/null | sort)
while IFS= read -r pr; do
	[[ -z "$pr" ]] && continue
	contract_pairs+="proto|${pr#"$cwd"/}"$'\n'
done < <(find "$cwd" -maxdepth 4 -name '*.proto' \
	-not -path '*/node_modules/*' -not -path '*/.git/*' \
	-not -path '*/build/*' -not -path '*/.build/*' -not -path '*/dist/*' -not -path '*/target/*' \
	-print 2>/dev/null | sort)

# Dedupe by the identity consumers care about. For containers that is (name,
# source): a repo carrying both ./Dockerfile and ./docker/Dockerfile resolves the
# same name+source under two evidence paths — one container node, not two. (Two
# different sources for one name, e.g. jib + bootBuildImage, are kept: they are
# genuinely distinct mechanisms.) Contracts dedupe on the whole line (a path is a
# contract's identity). Order is preserved.
container_pairs="$(printf '%s' "$container_pairs" | awk -F'|' 'NF && !seen[$1 FS $2]++')"
contract_pairs="$(printf '%s' "$contract_pairs" | awk 'NF && !seen[$0]++')"

containers_json="$(emit_containers_json "$container_pairs")"
contracts_json="$(emit_contracts_json "$contract_pairs")"

# live_majors (#694): the distinct per-major dirs under contracts/ that carry the
# canonical (lowercase) openapi spec — contracts/vN/openapi.{yaml,yml,json}. This
# is the signal that decides whether bootstrap scaffolds an anti-corruption
# adapter — a repo serving >1 live major needs one adapter per OLD major (the
# service natively implements only the newest; older majors are served by a
# translating adapter). A single (or zero) major needs no adapter.
live_majors_lines=""
while IFS= read -r _cp; do
	[[ "$_cp" == openapi\|* ]] || continue
	_ev="${_cp#openapi|}"
	if [[ "$_ev" =~ ^contracts/(v[0-9]+)/openapi\.(yaml|yml|json)$ ]]; then
		live_majors_lines+="${BASH_REMATCH[1]}"$'\n'
	fi
done <<<"$contract_pairs"
# Build the array by hand (json_str, no jq — detect-stack degrades gracefully
# when jq is absent, so the core output never depends on it), deduped and sorted
# NUMERICALLY on the digits after `v`: a lexical sort orders v10 before v2, and a
# consumer reading "the highest" as the newest major would then pick the wrong one.
live_majors_json="["
_lm_first=1
while IFS= read -r _m; do
	[[ -z "$_m" ]] && continue
	[[ $_lm_first -eq 1 ]] && _lm_first=0 || live_majors_json+=","
	live_majors_json+="$(json_str "$_m")"
done < <(printf '%s' "$live_majors_lines" | awk 'NF && !seen[$0]++' | sort -t v -k2,2n)
live_majors_json+="]"

# --- detection_confidence ----------------------------------------------------
# "complete" unless the repo shows container-ish evidence we could NOT resolve
# into a named image AND we resolved nothing locally. A user override is always
# complete; anything we DID resolve makes the soft signal moot (it plausibly
# refers to what we found).
if [[ -n "$containers_override" || "$containers_json" != "[]" ]]; then
	detection_confidence="complete"
else
	detection_confidence="complete"
	if [[ -d "$cwd/.github/workflows" ]] &&
		grep -rqE 'docker/build-push-action|buildx|docker[[:space:]]+build' "$cwd/.github/workflows" 2>/dev/null; then
		detection_confidence="inconclusive"
	elif find "$cwd" -maxdepth 3 -name 'Chart.yaml' -not -path '*/.git/*' -print -quit 2>/dev/null | grep -q .; then
		detection_confidence="inconclusive"
	else
		for m in project.toml nixpacks.toml Procfile fly.toml heroku.yml app.yaml .ko.yaml .ko.yml; do
			if [[ -e "$cwd/$m" ]]; then
				detection_confidence="inconclusive"
				break
			fi
		done
	fi
	# Maven container mechanisms (jib-maven-plugin, spring-boot-maven-plugin's
	# build-image) are NOT resolved here — this family is Gradle-first — but their
	# presence means "this repo has no containers" would be a false claim, so flip
	# to inconclusive rather than assert complete+[].
	if [[ "$detection_confidence" == "complete" ]]; then
		while IFS= read -r pf; do
			[[ -z "$pf" ]] && continue
			if grep -qE 'jib-maven-plugin|spring-boot-maven-plugin' "$pf" 2>/dev/null; then
				detection_confidence="inconclusive"
				break
			fi
		done < <(find "$cwd" -maxdepth 2 -name pom.xml -not -path '*/target/*' -not -path '*/.git/*' -print 2>/dev/null)
	fi
fi

# --- existing artifacts ------------------------------------------------------
# Files we would generate. We mark which already exist so the skill can
# skip/diff. The candidate list is derived dynamically from the templates
# directory so new templates auto-include without touching this script —
# except templates/public and templates/private, whose tool-scoped files come
# from toolchain-templates.zsh's map (#1670), so a new one is added there.
#
# Mapping rules:
#   templates/<scope>/foo              → foo
#   templates/<scope>/foo.tmpl         → foo
#   templates/<scope>/.github/x.yml    → .github/x.yml
# Language fragments (templates/languages/<lang>/*) follow the same shape
# but are only candidates for languages actually detected above.
# The merged .gitignore and conditional LICENSE are added explicitly.
script_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" &>/dev/null && pwd)"
templates_dir="$(cd -- "$script_dir/../templates" &>/dev/null && pwd)"

# A "gitignore" fragment inside templates/languages/<lang>/ is merged into the
# project's single top-level .gitignore — not a stand-alone file. Skip it from
# the candidate list (the merged .gitignore is added explicitly below).
collect_from() {
	local dir="$1"
	[[ -d "$dir" ]] || return 0
	while IFS= read -r tmpl_path; do
		rel="${tmpl_path#"$dir"/}"              # strip prefix
		rel="${rel%.tmpl}"                      # strip .tmpl suffix if present
		[[ "$rel" == "gitignore" ]] && continue # fragment, not a target file
		# The JavaScript prettierignore fragment (#3417) is merged into
		# .prettierignore by SKILL §3d, the same way — never a target file.
		[[ "$rel" == "prettierignore" ]] && continue
		# The multi-major anti-corruption adapter (#694) is a per-OLD-major
		# scaffold seed (rendered to src/api/<vN>/… once per OLD major by SKILL
		# §3j), not a fixed 1:1 artifact — never a gap-fill candidate.
		[[ "$rel" == src/api/* ]] && continue
		# The mfe-contract/v1 package (#1123) is published by the org's
		# composition repo, which renders it and its publish workflow (#1899) —
		# never an artifact an ordinary JavaScript repo is missing.
		[[ "$rel" == mfe-contract/* ]] && continue
		[[ "$rel" == .github/workflows/mfe-contract-publish.yml ]] && continue
		# The React shell (#1124), canvas (#1939) and remote (#1125) overlays
		# render only via SKILL §3k.7, §3k.8 and §3k.9, and a State D gap-fill
		# only when their marker (src/shell/loader.ts, src/canvas/canvas.ts,
		# src/remote/entry.tsx) is present — never an artifact an ordinary
		# JavaScript repo is missing. The MFE conformance check (#1126, §3k.10)
		# renders only for a repo carrying the remote marker; its State D gap is
		# §3k.10's adoption-gap rule, not this list.
		[[ "$rel" == react-shell/* ]] && continue
		[[ "$rel" == react-canvas/* ]] && continue
		[[ "$rel" == react-remote/* ]] && continue
		[[ "$rel" == mfe-conformance/* ]] && continue
		# The Go identity payload (#2861) is a destination-detected payload: the
		# bootstrap SKILL.md Go identity block places it beside the ops package,
		# and offers it in State D as that block's adoption gap (#2887) — never a
		# fixed 1:1 artifact rendered at the repo root.
		[[ "$rel" == identity/* ]] && continue
		# The JavaScript Makefile and gate ship unwired until #2515 wires them.
		if [[ "$dir" == */languages/javascript ]]; then
			[[ "$rel" == Makefile || "$rel" == scripts/javascript-gate.zsh ]] && continue
		fi
		candidate_paths+=("$rel")
	done < <(find "$dir" -type f 2>/dev/null)
}

candidate_paths=()
collect_from "$templates_dir/common"
# Scope by the resolved quality TOOLCHAIN (#1670), not by visibility alone: a
# repo expects exactly the tool-scoped artifacts of the tools it resolved — a
# private sonarcloud+snyk repo never expects SonarQube's infra/, the runner
# README or a trivy job, and vice versa. Over-collecting was harmless for the
# present-only existing_artifacts map, but missing_artifacts must not flag
# out-of-scope files as gaps. The toolchain comes from resolve-tools.zsh with no
# choice flags — a recorded `tools:` wins, else the visibility defaults — and the
# file-level artifact map from toolchain-templates.zsh, the one place it is
# written down. When visibility is still unknown (no remote yet), or resolution
# fails for any reason (a malformed or rejected `tools:`, yq missing), the scope
# can't be determined, so collect none — missing_artifacts then carries only
# scope-free candidates until the toolchain is settled.
tc_templates=""
case "$visibility" in
public | private)
	# the resolver's own message names the fix (install yq, correct tools:), so
	# it is forwarded rather than swallowed — the JSON alone cannot say why no
	# tool-scoped gap was reported
	if tc_resolved="$(zsh "$script_dir/resolve-tools.zsh" --visibility "$visibility" \
		--maintenance-file "$cwd/.maintenance.yml" 2> >(sed 's/^/detect-stack: toolchain unresolved — /' >&2))"; then
		tc_static_analysis="$(printf '%s\n' "$tc_resolved" | sed -n 's/^static_analysis=//p')"
		tc_vulnerabilities="$(printf '%s\n' "$tc_resolved" | sed -n 's/^vulnerabilities=//p')"
		tc_code_scanning="$(printf '%s\n' "$tc_resolved" | sed -n 's/^code_scanning=//p')"
		tc_templates="$(zsh "$script_dir/toolchain-templates.zsh" --visibility "$visibility" \
			--static-analysis "$tc_static_analysis" --vulnerabilities "$tc_vulnerabilities" \
			--code-scanning "$tc_code_scanning" 2>/dev/null)" || tc_templates=""
	fi
	;;
esac
while IFS= read -r tool_tmpl; do
	[[ -n "$tool_tmpl" ]] || continue
	# public/.snyk.tmpl -> .snyk: the tree dir is not part of the deploy path
	rel="${tool_tmpl#*/}"
	candidate_paths+=("${rel%.tmpl}")
done <<<"$tc_templates"

# Language-specific fragments (only for detected languages).
# `${langs[@]+...}` guards against the array being empty under `set -u`.
for lang in ${langs[@]+"${langs[@]}"}; do
	collect_from "$templates_dir/languages/$lang"
done

# Always-check files that don't map 1:1 to a template:
#   .gitignore (merged from language fragments above)
#   LICENSE (asked of user if missing)
candidate_paths+=(".gitignore" "LICENSE")

# Dedupe (defensive: two templates collected from different trees could share a
# deploy path — we'd otherwise list it twice).
# NOTE: `mapfile`/`readarray` is bash 4+; this script runs on macOS's stock bash
# 3.2, so we use the array-from-command-substitution form instead. The candidate
# paths are known config filenames from `find` (no spaces), so the intentional
# word-splitting is safe.
# shellcheck disable=SC2207
candidate_paths=($(printf '%s\n' "${candidate_paths[@]}" | awk '!seen[$0]++'))

# The two seeded C4 pages (#791) are generated OUTPUT, not templates, so they are
# never collected from templates/ above — append them explicitly so State-D
# gap-fill adopts them on an already-bootstrapped repo. The guard keys on the docs
# machinery being in scope (the collected architecture/index.md candidate). Note:
# the #766 docs tree is UNIVERSAL — collect_from always adds
# architecture/index.md.tmpl for every repo — so this guard is true on every
# reachable input today; it is defensive, staying correct if the docs tree ever
# becomes conditionally scoped (then the C4 pages would follow it out of scope,
# never appearing as phantom gaps on a repo that legitimately has no docs tree).
# When in scope, the C4 pages are unconditionally-expected gaps (not held out), so
# a docs repo missing them is flagged for adoption.
if grep -qx 'docs/architecture/index.md' <<<"$(printf '%s\n' "${candidate_paths[@]}")"; then
	candidate_paths+=("docs/architecture/c4-context.md" "docs/architecture/c4-container.md")
fi

# A few templates render to a deploy path that differs from their location in
# the templates tree, so the 1:1 mapping above produces the wrong (bare-root)
# candidate — and the existence probe then checks a path the file never lands at,
# reporting a present file as a phantom gap. Rewrite each such candidate to its
# real on-disk deploy path (SKILL Step 3 mapping table) so existing_artifacts and
# missing_artifacts probe where the file actually is. Keep this in sync whenever a
# template's deploy path != its tree path:
#   approver-policy-core.md     common/            -> .claude/approver-policy.md
#   approver-policy-overlay.md  languages/<lang>/  -> .claude/approver-policy.md
#                                  (core + overlay render INTO one file, #241)
#   check-api-stability.py      languages/python/  -> .github/scripts/...   (#408)
# Indexed array of from=to pairs (not an associative array — this script runs on
# macOS's stock bash 3.2, which has no `declare -A`).
deploy_path_overrides=(
	"approver-policy-core.md=.claude/approver-policy.md"
	"approver-policy-overlay.md=.claude/approver-policy.md"
	"check-api-stability.py=.github/scripts/check-api-stability.py"
)
for i in "${!candidate_paths[@]}"; do
	for ov in "${deploy_path_overrides[@]}"; do
		from="${ov%%=*}"
		to="${ov#*=}"
		[[ "${candidate_paths[i]}" == "$from" ]] && candidate_paths[i]="$to" && break
	done
done
# Re-dedupe: the core + overlay templates both map to the single policy file,
# so the override step can reintroduce a duplicate.
# shellcheck disable=SC2207
candidate_paths=($(printf '%s\n' "${candidate_paths[@]}" | awk '!seen[$0]++'))

# Dependency-update bot is renovate.json XOR .github/dependabot.yml — both live in
# templates/common, so collect_from picks up both, but exactly one is ever
# rendered. A claude-plugin repo (or a repo already carrying renovate.json) is the
# Renovate path; everything else is the Dependabot default. Resolve which file is
# the real gap so auto-render never installs the wrong (or a dueling second) bot.
is_claude_plugin="false"
if [[ -e "$cwd/.claude-plugin/marketplace.json" ]] ||
	[[ -n "$(find "$cwd" -path '*/.claude-plugin/plugin.json' -not -path '*/.git/*' 2>/dev/null | head -n1)" ]]; then
	is_claude_plugin="true"
fi
# kubernetes topic marker (#1153) — the SAME recipe the maintenance orchestrator's
# topic-marker block and gather-kubernetes-findings.zsh use, kept identical on
# purpose: ARCHITECTURE's rule is that detection lives here, so a second
# implementation probing the marker inside review-dispatch.zsh would give the
# family two recipes for one signal that can silently diverge.
# A Helm Chart.yaml, a Kustomize manifest (all three spellings kustomize
# accepts), or the literal `argoproj.io`, which nothing else carries by accident
# — deliberately NOT "any YAML with apiVersion", which matches a workflow file or
# an OpenAPI document in half the repos in existence.
# Capture, never pipe into a test: `find | grep -q` loses the match to SIGPIPE
# under `set -o pipefail`. `! -type d` because a DIRECTORY named `Kustomization`
# is not a manifest, while a symlinked one still counts. The vendored trees are
# PRUNED during the walk (`-path '*/x' -prune -o`, detect_lang's shape — #1393),
# never filtered out of the captured paths after it: a post-walk `grep -v` still
# DESCENDS them, and find exits non-zero when any path under them vanishes
# mid-traversal (a background `git gc` inside `.git`, an installer rewriting
# `node_modules`) — which, in THIS script, promoted to a whole-run exit 2 for
# every repo, Kubernetes or not, over a tree the recipe discards anyway. The
# explicit `-print` is load-bearing: without it find's implicit print covers the
# WHOLE expression and every pruned directory is printed as a hit. `cd` first so
# the prune patterns test repo-RELATIVE paths — `-path '*/templates'` against an
# absolute prefix would match a checkout living under ~/templates/ at its root,
# prune the whole tree and report it manifest-free; `.` never matches `*/x`.
#
# The `is-kubernetes-marker:begin`/`:end` sentinels are LOAD-BEARING, like the
# orchestrator SKILL.md recipe's: tests/kubernetes-topic-marker.bats extracts
# the text between them and derives the parity oracles from that bounded block
# rather than from this whole 2000-plus-line file. Unbounded, a `--exclude-dir=` or
# `--include=` token added anywhere else in this script would mask its deletion
# from THIS recipe — the union would be unchanged and the parity test green
# while the argoproj grep quietly became "any file mentioning Argo". Keep the
# whole recipe (both halves — the find AND the argoproj elif) between them, and
# keep them a single unique pair.
# Each search's status is captured SEPARATELY (#1177). The old single `|| true`
# spanned `cd … && find … | grep -v …`, so a failed `cd`, an I/O error or a find
# killed mid-run all produced the same empty string as a repo with no charts —
# "could not look" emitted as `is_kubernetes: false`, which every consumer reads
# as a completed search. An unfinished search taints only the NEGATIVE verdict:
# a hit stands whatever else failed, so an argoproj-only repo with one unreadable
# sibling directory still reports true. Only when the hits are empty AND the
# find or the argoproj grep did not finish does this script refuse to answer —
# loudly, on stderr, with a non-zero exit, because its JSON has no third state
# and `is_kubernetes: false` would be a lie about a search that never ran. (The
# post-walk prune filter whose own status #1428 captured is gone since #1393 —
# the trees are pruned inside the find — so there is no third status to name.)
# is-kubernetes-marker:begin
is_kubernetes="false"
k8s_hits="$(
	cd "$cwd" 2>/dev/null || exit 125
	find . -path '*/node_modules' -prune -o -path '*/.git' -prune -o \
		-path '*/vendor' -prune -o -path '*/templates' -prune -o \
		\( -name Chart.yaml -o -name kustomization.yaml \
		-o -name kustomization.yml -o -name Kustomization \) \
		! -type d -print 2>/dev/null
)" && k8s_find_rc=0 || k8s_find_rc=$?
if [[ "$k8s_find_rc" -eq 125 ]]; then
	# 125 is the subshell's own sentinel for a failed `cd`, which no find returns:
	# nothing was searched at all, so there is no verdict to soften.
	# Deliberately UNTESTED: `$cwd` is this script's own `$(pwd)`, so no seam can
	# make the `cd` fail — it is defence-in-depth for a repo path that becomes
	# unenterable mid-run. A test that cannot tell the branch's presence from its
	# absence would be inert, which is worse than none.
	printf 'detect-stack: cannot enter %s to run the kubernetes marker\n' "$cwd" >&2
	exit 2
fi
k8s_argo_rc=1
if [[ -z "$k8s_hits" ]]; then
	# grep the literal `.` after cd, not "$cwd": GNU grep documents
	# --exclude-dir as skipping any COMMAND-LINE directory whose name matches, so
	# passing "$cwd" would skip a repo literally named `templates`/`vendor`/
	# `node_modules` in its ENTIRETY and report it manifest-free with exit 0.
	# the SAME 125 sentinel as the find half. Without it a failed `cd` returns 1 —
	# byte-identical to grep's no-match — and the ladder below would read "could
	# not enter the repo" as "searched it, no Argo". 125 needs no branch of its
	# own: it is >= 2, so the operational-error arm already refuses to answer.
	(
		cd "$cwd" 2>/dev/null || exit 125
		grep -rqlF 'argoproj.io' \
			--include='*.yaml' --include='*.yml' \
			--exclude-dir=node_modules --exclude-dir=vendor --exclude-dir=.git \
			--exclude-dir=templates . 2>/dev/null
		# stdout REDIRECTED, not merely quiet: this subshell inherits the script's
		# stdout, which is the JSON document stream. Today only `-q` keeps it
		# silent — and the prose says the four copies are "kept identical" while
		# the manifests lister deliberately drops `-q` (it needs the paths), so a
		# maintainer harmonising them would print yaml paths ahead of the JSON and
		# every consumer would report "invalid JSON" instead of the real cause. No
		# parity oracle pins `-q`; this redirect does not depend on one.
	) >/dev/null && k8s_argo_rc=0 || k8s_argo_rc=$?
fi
# 125 again — named, not folded into the generic arm below, which would render it
# as "grep exit 125"; grep only ever returns 0, 1 or 2, and this stderr is the
# ONLY thing the user sees for a whole aborted run, since every caller is
# required to forward it verbatim (ARCHITECTURE.md, Shared helpers).
if [[ "$k8s_argo_rc" -eq 125 ]]; then
	printf 'detect-stack: cannot enter %s to run the kubernetes marker\n' "$cwd" >&2
	exit 2
fi
if [[ -n "$k8s_hits" || "$k8s_argo_rc" -eq 0 ]]; then
	is_kubernetes="true"
elif [[ "$k8s_find_rc" -ne 0 || "$k8s_argo_rc" -ge 2 ]]; then
	# grep exit 2 is an OPERATIONAL error, not a no-match — and an unreadable
	# subtree may equally have hidden a find hit, so neither half can be
	# reported as "searched, nothing there".
	printf 'detect-stack: the kubernetes marker search did not complete (find exit %s, grep exit %s) — refusing to report is_kubernetes false\n' \
		"$k8s_find_rc" "$k8s_argo_rc" >&2
	exit 2
fi
# is-kubernetes-marker:end
# The `is-opentofu-marker:begin`/`:end` sentinels are LOAD-BEARING for the same
# reason the kubernetes pair above is: tests/opentofu-topic-marker.bats extracts
# the text between them and derives the parity oracles — the marker GLOB, the
# PRUNE SET and the `! -type d` type guard — from that bounded block rather than
# from this whole file.
# Unbounded, a prune token added anywhere else would mask its deletion from THIS
# recipe and leave the parity test green while the search quietly widened.
#
# One half, not two: the marker is pure file presence, so there is no fallback
# search to soften a failed NEGATIVE. A hit stands whatever else failed — the
# hits test comes first — but an EMPTY result from a find or a prune filter that
# did not complete refuses to answer, rather than emitting `is_opentofu: false` — which every consumer reads as a
# completed search, and which this script's JSON has no third state to qualify.
# is-opentofu-marker:begin
is_opentofu="false"
tofu_hits="$(
	cd "$cwd" 2>/dev/null || exit 125
	find . -name '*.tf' ! -type d 2>/dev/null
)" && tofu_find_rc=0 || tofu_find_rc=$?
if [[ "$tofu_find_rc" -eq 125 ]]; then
	# 125 is the subshell's own sentinel for a failed `cd`, which no find returns:
	# nothing was searched at all, so there is no verdict to soften. Deliberately
	# UNTESTED for the same reason the kubernetes twin's is: `$cwd` is this
	# script's own `$(pwd)`, so no seam can make the `cd` fail.
	printf 'detect-stack: cannot enter %s to run the opentofu marker\n' "$cwd" >&2
	exit 2
fi
# the filter reads the captured string, not the filesystem — but `|| true`
# absorbs a status without inspecting it, so grep's operational error (exit 2)
# and a missing grep (127) were absorbed exactly like the intended no-match 1,
# leaving `tofu_hits` empty with `tofu_find_rc` still 0. The refusal below then
# did not fire and the script emitted `is_opentofu: false` — the very claim this
# block's header says it will never make. A filter status of 2 or more is
# therefore an unfinished search, exactly as a non-zero find is; 1 is the
# genuine "everything was pruned" answer.
tofu_hits="$(
	printf '%s\n' "$tofu_hits" |
		grep -v -e '/\.terraform/' -e /node_modules/ -e '/\.git/' -e /vendor/
)" && tofu_filter_rc=0 || tofu_filter_rc=$?
if [[ -n "$tofu_hits" ]]; then
	is_opentofu="true"
elif [[ "$tofu_find_rc" -ne 0 || "$tofu_filter_rc" -ge 2 ]]; then
	printf 'detect-stack: the opentofu marker search did not complete (find exit %s, filter exit %s) — refusing to report is_opentofu false\n' \
		"$tofu_find_rc" "$tofu_filter_rc" >&2
	exit 2
fi
# is-opentofu-marker:end
# The `is-composition-marker:begin`/`:end` sentinels are load-bearing too:
# tests/composition-topic-marker.bats derives the test operator and the path
# from this block, from SKILL.md's `composition-marker` recipe and from
# gather-composition-findings.zsh's own block, and requires all three to agree.
# One file test at the repo root, so there is no search that could fail to
# complete and no third state to report.
# is-composition-marker:begin
is_composition="false"
if test -f "$cwd/.claude-workspace.yaml"; then is_composition="true"; fi
# is-composition-marker:end
# shell marker (#3627) — does the repo hold at least one shell script? A shell
# repo has no supported language, so without this key it detects exactly like a
# repo detection knows nothing about. A script is a file named *.sh, *.zsh,
# *.bash or *.bats, or an executable file of any other name whose shebang names
# sh, zsh or bash (`bin/tool`, `init`: many shell repos keep commands
# extension-less).
#
# The candidate files are the ones git would commit. Inside a work tree that is
# `git ls-files --cached --others --exclude-standard`: tracked files plus
# untracked ones that are not ignored, the same rule `languages` follows (#3029),
# so a git-ignored script never counts. Outside a work tree, or in a $cwd an
# enclosing repository ignores (in_work_tree above), every file under $cwd
# counts, less the .git and node_modules trees.
#
# The search follows is_kubernetes's failure rule: a hit stands whatever else
# failed, but an EMPTY result from a listing that did not complete refuses to
# answer, on stderr with exit 2, rather than emit `is_shell: false` for files it
# never saw. The listing goes to a temporary file, never a pipe, so its status
# is read on its own and a NUL-separated path survives intact.
is_shell="false"
shell_list="$(mktemp "${TMPDIR:-/tmp}/detect-stack-shell.XXXXXX")" || {
	printf 'detect-stack: the shell marker search did not complete (no temporary file) — refusing to report is_shell false\n' >&2
	exit 2
}
if [[ "$in_work_tree" == "true" ]]; then
	git -C "$cwd" ls-files -z --cached --others --exclude-standard >"$shell_list" 2>/dev/null &&
		shell_list_rc=0 || shell_list_rc=$?
else
	(
		cd "$cwd" 2>/dev/null || exit 125
		find . -path '*/.git' -prune -o -path '*/node_modules' -prune -o \
			! -type d -print0 2>/dev/null
	) >"$shell_list" && shell_list_rc=0 || shell_list_rc=$?
fi
# is_shell_script PATH — PATH (relative to $cwd) is a shell script by name, or
# an executable file whose first line is a shebang naming sh, zsh or bash, by
# path (`#!/bin/sh`) or through env (`#!/usr/bin/env -S bash -e`).
shell_shebang_re='^#![[:space:]]*([^[:space:]]*/)?(env([[:space:]]+-[^[:space:]]*)*[[:space:]]+)?(sh|zsh|bash)([[:space:]]|$)'
is_shell_script() {
	local p="$1" first=""
	case "$p" in
	*.sh | *.zsh | *.bash | *.bats) return 0 ;;
	esac
	[[ -f "$cwd/$p" && -x "$cwd/$p" ]] || return 1
	# at most 256 bytes: an executable binary may hold no newline at all
	IFS= read -r -n 256 first <"$cwd/$p" 2>/dev/null || [[ -n "$first" ]] || return 1
	[[ "$first" =~ $shell_shebang_re ]]
}
while IFS= read -r -d '' shell_path; do
	shell_path="${shell_path#./}"
	if is_shell_script "$shell_path"; then
		is_shell="true"
		break
	fi
done <"$shell_list"
rm -f "$shell_list"
if [[ "$is_shell" != "true" && "$shell_list_rc" -ne 0 ]]; then
	printf 'detect-stack: the shell marker search did not complete (listing exit %s) — refusing to report is_shell false\n' \
		"$shell_list_rc" >&2
	exit 2
fi
# The `is-react-marker:begin`/`:end` sentinels are load-bearing too (#959):
# tests/react-topic-marker.bats derives the search from this block and from
# SKILL.md's `react-marker` recipe — the prune set, the `-mindepth 1` start, the
# `-name package.json ! -type d` guard, the per-file `-exec … {} \;` form and the
# `.dependencies.react // empty` filter — and requires the two to agree. It is the
# marker review-dispatch.zsh reads to add the React review panel beside the
# javascript one, so a copy that drifted would review a repo the maintenance
# orchestrator does not treat as React, or skip one it does.
#
# What is deliberately NOT shared with the recipe is the failure handling, and it
# differs from the kubernetes and opentofu blocks above too. A hit stands whatever
# else failed, as there. But on a repo where `javascript` was detected, a search
# that could NOT reach a verdict — a find that did not complete with no hit, or a
# missing jq — reports `is_react: null`, this key's own third state, and never
# aborts the run. Only review-dispatch.zsh reads this key, and it refuses a null
# marker (exit 1), so the one consumer still fails closed; aborting here instead
# would stop bootstrap and maintenance, which never read it — bootstrap before the
# very preflight that offers to install jq. A repo where `javascript` was NOT
# detected is `false` either way, since the javascript detector found no manifest
# under the same prune set — accepting one residual gap: detect_lang does not
# report an unfinished walk, so a React manifest inside an unreadable directory
# of a repo with no other JS manifest (and with the kubernetes and opentofu
# walks answering from hits elsewhere) reads as `false`, not `null`. A manifest
# jq cannot parse is a non-match, as in the recipe: `-exec`'s status is the
# predicate, never find's exit status.
#
# A manifest is_ignored reports never counts either (#3037), the rule
# detect_lang applies. The search stays the recipe's, with `-print0` after its
# `-exec`, so each match arrives as jq's output, a newline, then its path and a
# NUL; keep_unignored_react prints the output of every match whose path is not
# ignored.
keep_unignored_react() {
	local rec
	while IFS= read -r -d '' rec; do
		if ! is_ignored "${rec##*$'\n'}"; then printf '%s\n' "${rec%$'\n'*}"; fi
	done
}
# is-react-marker:begin
is_react="false"
react_hits=""
react_find_rc=0
if command -v jq >/dev/null 2>&1; then
	react_hits="$(
		cd "$cwd" 2>/dev/null || exit 125
		find . -mindepth 1 \
			-path '*/node_modules' -prune -o \
			-path '*/.git' -prune -o \
			-path '*/vendor' -prune -o \
			-path '*/.build' -prune -o \
			-path '*/dist' -prune -o \
			-path '*/templates' -prune -o \
			-name package.json ! -type d \
			-exec jq -er '.dependencies.react // empty' {} \; -print0 2>/dev/null | keep_unignored_react
	)" && react_find_rc=0 || react_find_rc=$?
elif [[ " ${langs[*]-} " == *" javascript "* ]]; then
	# no jq to evaluate the manifests with: could not evaluate. Silent on stderr,
	# like every other success path — the null IS the report (its consumer names
	# both causes when it refuses), and a stderr line on a run that exits 0
	# would corrupt any caller that captures stdout and stderr together
	is_react="null"
fi
if [[ "$react_find_rc" -eq 125 ]]; then
	# the kubernetes and opentofu blocks' own sentinel for a failed `cd`, and
	# untested for the same reason theirs is: `$cwd` is this script's own `$(pwd)`
	printf 'detect-stack: cannot enter %s to run the react marker\n' "$cwd" >&2
	exit 2
fi
if [[ -n "$react_hits" ]]; then
	is_react="true"
elif [[ "$react_find_rc" -ne 0 && " ${langs[*]-} " == *" javascript "* ]]; then
	# the search did not finish and found nothing, on a repo that has a JS
	# manifest: could not evaluate (silent, for the reason above). The same
	# javascript gate as the missing-jq branch — without it a GitOps or Go repo
	# with one unreadable directory would report null, and review-dispatch,
	# which refuses a null on every repo type, would stop planning a repo that
	# cannot be React
	is_react="null"
fi
# is-react-marker:end
# The infrastructure-as-code tree (SKILL.md §3l, #1154): the kubernetes or the
# opentofu topic marker with no application language (#1162).
# `.github/workflows/kubernetes-ci.yml` (or `opentofu-ci.yml`) becomes a
# candidate there — and only there. Without it the one workflow that
# path renders appears in neither existing_artifacts nor missing_artifacts, so a
# repo that lost it is reported complete by the signal SKILL.md calls "the only
# completeness signal"; with it on the wrong repo, State-D gap-fill would
# blind-render a six-check workflow into a language repo.
#
# The condition is the marker AND no detected language — the MIXED repo (a
# kubernetes marker plus a stray tooling language) is deliberately NOT this
# slice's; see #1193. A recorded `primary: kubernetes` therefore does not
# OVERRIDE a detected language here: admitting a stray language makes every
# detection-keyed section of the skill (the Approver's {{APPROVER_LANG}}, the
# interface-derived acceptance/docs sets, the per-language edit steps) fire for
# a pipeline this path never generates, which is one coherent slice of work
# rather than a qualifier.
#
# A recorded primary is still read, but only in the NEGATIVE direction: any
# other recorded primary (a language, claude-plugin) vetoes the heuristic, so a
# language repo whose language the detector happens to miss cannot gain a
# six-check workflow candidate it would then be gap-filled with.
# Two IaC topics take this path (#1162): kubernetes and opentofu, each keyed on
# its own marker. EXACTLY ONE marker must fire — a repo carrying both (and no
# language) is the dual-marker repo SKILL.md halts with a pointer to #1394, so it
# takes neither tree here: collecting both would render two workflows that each
# report a `gate` context.
iac_only="false"
iac_topic=""
if [[ ${#langs[@]} -eq 0 ]]; then
	if [[ "$is_kubernetes" == "true" && "$is_opentofu" != "true" ]]; then
		iac_topic="kubernetes"
	elif [[ "$is_opentofu" == "true" && "$is_kubernetes" != "true" ]]; then
		iac_topic="opentofu"
	fi
fi
if [[ -n "$iac_topic" ]]; then
	iac_only="true"
fi
if [[ -f "$cwd/.maintenance.yml" ]]; then
	# Read the VALUE once and normalise it, rather than pattern-matching the line
	# twice: `primary:  # TODO decide` is valid YAML with an empty value, and a
	# "any non-space follows" test would read the `#` as a recorded language
	# primary — stripping a genuine GitOps repo of its candidate. Quotes are
	# stripped for the same reason the render probes tolerate them, and the
	# comparison is exact, so a future `primary: kubernetes-operator` does not
	# take the IaC path on a prefix match.
	# comment + trailing whitespace stripped END-ANCHORED FIRST, quotes after —
	# the order the family's two sibling `primary:` parsers use (the maintenance
	# SKILL recipe and review-dispatch.zsh). Reversed, a CRLF-authored file's
	# `primary: "kubernetes"` leaves a trailing \r that defeats the closing-quote
	# strip, the value reads as `kubernetes"`, and the *) arm below would then
	# OVERRIDE a correct heuristic and strip a real GitOps repo of its candidate.
	# `|| true` like every other PARSE in this file: `[[ -f ]]` is true for a
	# file we can stat but not READ (a 0600 .maintenance.yml from another user),
	# where sed exits 2, pipefail propagates it, and errexit would kill
	# detect-stack.sh before any JSON is printed — the orchestrator would get an
	# empty stdout and a bare non-zero status. An empty value is already handled:
	# the `kubernetes | ""` arm leaves the heuristic standing.
	# The kubernetes marker (#1177) deliberately does the opposite and exits 2 on
	# an incomplete SEARCH — the difference is what the failure costs. An
	# unreadable `primary:` line loses a TIE-BREAK whose absence the heuristic
	# already handles; an unread subtree loses the ANSWER, and the boolean has no
	# way to say so. The exit-code block at the top of this file is the contract.
	recorded_primary="$(sed -n 's/^[[:space:]]*primary:[[:space:]]*//p' "$cwd/.maintenance.yml" 2>/dev/null |
		head -n1 | sed -E -e 's/[[:space:]]*(#.*)?$//' -e 's/^["'"'"']//' -e 's/["'"'"']$//' || true)"
	case "$recorded_primary" in
	# The repo's OWN topic does NOT force true (#1193): on a zero-language repo
	# the heuristic already said true, and on a repo WITH a detected language
	# forcing it is exactly the mixed-repo case this slice excludes. Grouped
	# with the empty value because both leave the heuristic standing. Any other
	# value — a language, `claude-plugin`, or the OTHER IaC topic — vetoes.
	"") : ;;
	*) if [[ "$recorded_primary" != "$iac_topic" ]]; then iac_only="false"; fi ;;
	esac
fi
if [[ "$iac_only" == "true" ]]; then
	if [[ "$iac_topic" == "opentofu" ]]; then
		collect_from "$templates_dir/opentofu"
	else
		collect_from "$templates_dir/iac"
	fi
	# re-run the normalisation passes this late append missed: the dedupe above
	# and the deploy-path override both ran before templates/iac was collected,
	# and the candidate list is documented as deriving dynamically from the
	# templates tree, so the first iac template that shadows a common one (or
	# renders to a different deploy path) must go through them like any other.
	# override FIRST, then dedupe: the override can map two distinct tree paths
	# onto one deploy path (core + overlay -> .claude/approver-policy.md), which
	# is why the original sequence ends on a re-dedupe. Deduping first and
	# overriding after would leave that duplicate in the list.
	for i in "${!candidate_paths[@]}"; do
		for ov in "${deploy_path_overrides[@]}"; do
			from="${ov%%=*}"
			to="${ov#*=}"
			[[ "${candidate_paths[i]}" == "$from" ]] && candidate_paths[i]="$to" && break
		done
	done
	# shellcheck disable=SC2207
	candidate_paths=($(printf '%s\n' "${candidate_paths[@]}" | awk '!seen[$0]++'))
fi

renovate_present="false"
[[ -e "$cwd/renovate.json" || -e "$cwd/.github/renovate.json" ]] && renovate_present="true"
# Renovate path when the repo is a plugin repo OR already on Renovate.
if [[ "$is_claude_plugin" == "true" || "$renovate_present" == "true" ]]; then
	excluded_bot=".github/dependabot.yml"
else
	excluded_bot="renovate.json"
fi

# existing_artifacts: present-only map (path -> true) — unchanged.
# missing_artifacts: candidates that detect-stack can say WITH CONFIDENCE are an
#   expected-but-absent gap, given only what it reliably sees (the resolved
#   toolchain, languages, bot path). It is the deterministic auto-render signal for State D,
#   so it must never include a file whose render is gated by a signal detect-stack
#   can't observe — otherwise gap-fill installs something a fresh bootstrap would
#   not have. Held-out candidates (tracked in existing_artifacts when PRESENT, but
#   never reported as a gap when absent):
#     - .gitignore / LICENSE     — not 1:1 templates (merged / user-chosen)
#     - the non-selected bot file — renovate.json XOR dependabot.yml
#     - the Approver policy       — gated by --claude-approver (no filesystem trace
#                                   when opted out; the workflow half is gone since
#                                   epic #476 — approval is a local skill, not CI)
#     - api-stability.yml +       — gated by a language plugin's api-stability spec
#       check-api-stability.py       (Python-only today); detect-stack can't see
#                                    it, and the workflow + its wrapper script
#                                    render together as one feature (#408), so the
#                                    script is held out for the same reason as the
#                                    workflow — never one without the other.
#   The acceptance stage (acceptance.yml + tests/acceptance/cli/test_smoke.py,
#   #242/#697/#698) is held out CONDITIONALLY, not unconditionally (#714): unlike
#   api-stability's language-plugin spec, its gating signal — the detected
#   `interfaces` — IS in this script's own output, so it can legitimately flag the
#   gap. It is an expected gap only when its interface is present:
#     - acceptance.yml           when a NON-`library` interface is detected;
#     - tests/acceptance/cli/…    when `cli` is detected.
#   Otherwise (no interface / `library`-only / non-cli) both stay held out — a
#   `library` project renders no acceptance stage at all. When surfaced, they are
#   the one exception to "render blind": the State-D gap-fill renders them with
#   the interface flags detection already supplies (--acceptance-interfaces from
#   `interfaces` minus library; --cli-entry-point from [project.scripts]) — see
#   SKILL.md §"State D" step 4 and §3g. This is what lets an already-bootstrapped
#   repo (e.g. ai-doc-organizer) adopt the stage on re-bootstrap — except in a
#   repo that carries tests/acceptance/SEALED.json, where the smoke test is
#   always held out (#3850).
#   The acceptance seal (tests/acceptance/SEALED.json,
#   scripts/check-acceptance-seal.zsh, acceptance-seal.yml, #3850) is held out
#   UNCONDITIONALLY: it is seeded on a repo's first bootstrap only.
#   The per-surface docs how-to stubs (docs/how-to/use-the-{cli,rest-api,web-ui}.md,
#   #766) are held out CONDITIONALLY on the same interface signal: each is an
#   expected gap only when its interface is detected. Like the acceptance pair,
#   their State-D render is NOT blind — the docs set renders with
#   --project-name/--project-slug plus --acceptance-interfaces so mkdocs.yml's
#   surface-conditional nav and the stub files stay in lockstep (SKILL.md §3h).
#   These stay installable via a full re-bootstrap with the right flags; only the
#   unconditionally-expected gaps auto-render.
held_out=(
	".gitignore" "LICENSE" "$excluded_bot"
	".claude/approver-policy.md"
	".github/workflows/api-stability.yml" ".github/scripts/check-api-stability.py"
)
# Conditionally hold out the acceptance stage unless its interface is present.
acceptance_gappable="false"
cli_gappable="false"
rest_gappable="false"
webui_gappable="false"
for _iface in ${detected_ifaces}; do
	[[ "$_iface" != "library" ]] && acceptance_gappable="true"
	[[ "$_iface" == "cli" ]] && cli_gappable="true"
	[[ "$_iface" == "rest" ]] && rest_gappable="true"
	[[ "$_iface" == "web-ui" ]] && webui_gappable="true"
done
[[ "$acceptance_gappable" == "true" ]] || held_out+=(".github/workflows/acceptance.yml")
[[ "$cli_gappable" == "true" ]] || held_out+=("tests/acceptance/cli/test_smoke.py")
# The acceptance seal (#3850) is held out UNCONDITIONALLY: bootstrap seeds the
# manifest, its check script and its workflow on a repo's first bootstrap only,
# together, so none of the three is ever a gap — a re-run's gap-fill that
# rendered one would adopt an existing repo nobody decided to adopt, or leave a
# manifest without its check (or the reverse). And once a repo carries the
# manifest, tests/acceptance/ belongs to quality: bootstrap renders nothing into
# it, so the cli smoke test is held out too, whatever interfaces are detected —
# an unlisted file there would break the seal.
held_out+=("tests/acceptance/SEALED.json" "scripts/check-acceptance-seal.zsh" ".github/workflows/acceptance-seal.yml")
if [[ -e "$cwd/tests/acceptance/SEALED.json" || -L "$cwd/tests/acceptance/SEALED.json" ]]; then
	held_out+=("tests/acceptance/cli/test_smoke.py")
fi
# The per-surface docs how-to stubs (#766) follow the same conditional pattern:
# each is an expected gap only when its interface is detected — a CLI-only repo
# must never be told it's missing the REST how-to (and blind-rendering it would
# desync the stub set from mkdocs.yml's surface-conditional nav, failing the
# strict docs build on an omitted-from-nav page).
[[ "$cli_gappable" == "true" ]] || held_out+=("docs/how-to/use-the-cli.md")
# The language-app gates are NOT gaps on the §3l IaC path — they are deliberately
# never rendered there (SKILL.md §3l's not-emitted table). missing_artifacts is
# documented as safe to render blind, so leaving them in would have State-D
# gap-fill re-create exactly what §3l excludes; and `codeql-noop.yml` is worse
# than wrong, because its {{CODEQL_LANGUAGES}} placeholder cannot resolve with no
# language and render.zsh's leftover check would hard-fail the render.
if [[ "$iac_only" == "true" ]]; then
	# Every candidate the per-language trees contributed goes too. Today this
	# loop is VACUOUS by construction — `iac_only` can only be true when the
	# detected language set is empty (the recorded primary vetoes, it never
	# grants — see the precedence above), so the per-language trees contributed
	# nothing to strip. It is kept, and stated to be vacuous rather than left to
	# look load-bearing, because it is exactly the guard the mixed repo needs:
	# once #1193 admits a stray tooling language, a GitOps repo would otherwise
	# report .nvmrc, eslint.config.js, tsconfig.json and the rest as
	# blind-renderable gaps — language config §3l's not-emitted table excludes.
	for lang in ${langs[@]+"${langs[@]}"}; do
		while IFS= read -r lang_path; do
			[[ -n "$lang_path" ]] || continue
			# through the SAME deploy-path rewrite the candidates went through, or
			# the held-out identity would not match the candidate identity: a
			# language template whose target is not independently held out (today
			# both happen to be) would leak into missing_artifacts on this path.
			for ov in "${deploy_path_overrides[@]}"; do
				[[ "$lang_path" == "${ov%%=*}" ]] && lang_path="${ov#*=}" && break
			done
			held_out+=("$lang_path")
			# The process substitution's subshell IS the isolation — resetting
			# candidate_paths inside it cannot leak to the parent, so no save/restore
			# is needed. Its body carries NO comments: macOS's stock bash 3.2 fails to
			# find the closing paren of a `<( … )` whose first line is a comment
			# ("bad substitution: no closing `)'"), and this script must run there.
		done < <(
			candidate_paths=()
			collect_from "$templates_dir/languages/$lang"
			printf '%s\n' ${candidate_paths[@]+"${candidate_paths[@]}"}
		)
	done
	held_out+=(
		# the #1206 direct-to-cluster gate: an infrastructure repo is the one
		# place a cluster write BELONGS, so its checker is not rendered there and
		# must not be reported as a gap either — State-D gap-fill would otherwise
		# install a required check that fails the repo for doing its job. Both
		# halves go together (the workflow runs the script), the same
		# never-one-without-the-other rule api-stability.yml follows.
		"scripts/check-no-cluster-deploy.zsh" ".github/workflows/no-cluster-deploy.yml"
		".github/workflows/quality-public.yml" ".github/workflows/quality-public-noop.yml"
		".github/workflows/quality-private.yml" ".github/workflows/quality-private-noop.yml"
		".github/workflows/codeql.yml" ".github/workflows/codeql-noop.yml"
		"sonar-project.properties" ".snyk"
		"infra/sonarqube/docker-compose.yml" "infra/sonarqube/README.md"
		"infra/github-runner/README.md"
		# the pre-commit framework config (#1604): this path's hook is a
		# version-controlled file (hooks/pre-push, wired by `make hooks`), not a
		# per-machine framework install, so the config is never rendered here and
		# State-D gap-fill must not be told it is missing.
		".pre-commit-config.yaml"
	)
	# NOTE: the interface-gated common artifacts (acceptance.yml, the how-to
	# stubs) need no entry here. `iac_only` implies a zero-language repo, so
	# interface detection finds nothing and the `detected_ifaces` conditionals
	# below hold them out already. That equivalence is exactly what the mixed
	# repo would break — a stray Python tree detecting `cli` — which is why
	# #1193 owns it rather than this slice.
fi
# The shared gate checkers (#2640) live in templates/common/ but only the Go gate
# calls them so far, so they are a gap only where go-gate.zsh is.
case " ${langs[*]-} " in
*" go "*) ;;
*) held_out+=("scripts/check-contracts-lint.zsh" "scripts/check-docs.zsh") ;;
esac
[[ "$rest_gappable" == "true" ]] || held_out+=("docs/how-to/use-the-rest-api.md")
[[ "$webui_gappable" == "true" ]] || held_out+=("docs/how-to/use-the-web-ui.md")
# The API contracts machinery (#692) is held out CONDITIONALLY on an OpenAPI
# surface — the same pattern as the acceptance stage (#714). Its gating signal,
# a committed OpenAPI contract, IS in this script's own `contracts` output, so a
# repo that exposes one can legitimately be told the Spectral ruleset and the
# lint + publish workflows are an expected gap; a repo with no OpenAPI surface
# never sees them as gaps (and State-D never blind-installs an API contract
# pipeline into a repo that has no API). When surfaced, those three render NOT
# blind — the set renders with core flags detection already supplies
# (--project-name, --default-branch), and both workflows no-op on an empty
# contracts/. See SKILL.md §3i.
#
# The per-major SEED spec (contracts/v1/openapi.yaml) is held out
# UNCONDITIONALLY: it is a scaffold, not a drift-tracked artifact, and blind-
# rendering a stub v1 contract is actively wrong when the repo's real spec lives
# elsewhere (e.g. api/openapi.yaml) or when v1 was retired and only
# contracts/v2/ is live — in both cases the stub would then be published as the
# authoritative contract. §3i seeds it only under human/model judgment on a
# fresh bootstrap, never via State-D gap-fill. (`^openapi|` matches only the
# openapi contract lines, built as `openapi|<path>` above; the here-string
# avoids a SIGPIPE from grep -q short-circuiting a large proto-heavy pipe.)
openapi_surface="false"
if grep -q '^openapi|' <<<"$contract_pairs"; then
	openapi_surface="true"
fi
held_out+=("contracts/v1/openapi.yaml")
# Ops majors: bootstrap installs ONLY the newest (#1330, SKILL.md §3i "Install
# v2, not v1"). Older ops majors stay in the template tree so a repo migrating an
# EXISTING installation can keep its frozen major byte-identical (see
# docs/how-to/adopt-the-ops-surface.md) — but a State-D gap-fill must never
# INSTALL one: a repo that never served ops v1 would gain a live major it never
# agreed to, beside payloads that emit RFC 9457 problem details, and
# contracts-semver's oasdiff leg then refuses to let it be deleted.
# Derived from the tree, never a hardcoded ban, so the next ops major closes this
# hole by existing instead of re-opening it. The globs match BOTH the literal and
# the .tmpl form because collect_from strips `.tmpl` when it builds candidates —
# an ops major shipped as openapi.yaml.tmpl would otherwise be invisible here
# while still producing a candidate, silently un-holding-out the major below it.
ops_newest_n=-1
for _ops_spec in "$templates_dir"/common/contracts/ops/v[0-9]*/openapi.yaml \
	"$templates_dir"/common/contracts/ops/v[0-9]*/openapi.yaml.tmpl; do
	[[ -f "$_ops_spec" ]] || continue
	_n="${_ops_spec#"$templates_dir"/common/contracts/ops/v}"
	_n="${_n%%/*}"
	[[ "$_n" == *[!0-9]* ]] && continue
	if [[ "$_n" -gt "$ops_newest_n" ]]; then ops_newest_n="$_n"; fi
done
for _ops_spec in "$templates_dir"/common/contracts/ops/v[0-9]*/openapi.yaml \
	"$templates_dir"/common/contracts/ops/v[0-9]*/openapi.yaml.tmpl; do
	[[ -f "$_ops_spec" ]] || continue
	_n="${_ops_spec#"$templates_dir"/common/contracts/ops/v}"
	_n="${_n%%/*}"
	[[ "$_n" == *[!0-9]* ]] && continue
	[[ "$_n" == "$ops_newest_n" ]] || held_out+=("contracts/ops/v$_n/openapi.yaml")
done
# ops-conformance.yml builds the canonical container as its FIRST step, so SKILL
# §3i renders it only when the repo has a Dockerfile ("shipping it into a
# Dockerfile-less repo is a guaranteed-red check on every PR"). The script said
# so; nothing enforced it, and a State-D gap-fill renders missing_artifacts BLIND
# — landing the workflow together with contracts/ops/vN, which matches its own
# `paths: contracts/ops/**` trigger, so it fires and fails on the very PR that
# installs it.
#
# Gated on a ROOT Dockerfile, NOT on has_dockerfile: that flag is also true for
# docker/Dockerfile and for any Dockerfile at depth<=3, while the workflow runs a
# bare `docker build .`, which reads ./Dockerfile only. Gating on the coarse flag
# would leave exactly the guaranteed-red install this block exists to prevent for
# every repo whose container lives outside the root.
[[ -f "$cwd/Dockerfile" ]] || held_out+=(".github/workflows/ops-conformance.yml")
if [[ "$openapi_surface" != "true" ]]; then
	held_out+=(
		".spectral.yaml" "CONTRACTS.md"
		".github/workflows/contracts-lint.yml" ".github/workflows/spec-publish.yml"
		".github/workflows/contracts-semver.yml" ".github/scripts/check-contracts-semver.sh"
	)
	# The ops surface rides WITH that machinery, never ahead of it. SKILL §3i is
	# headed "when an OpenAPI surface is detected" and renders the fragment +
	# checker inside that block; ARCHITECTURE.md and the ops how-to say the same.
	# Installing them here without it would hand a repo an ops CONTRACT with no
	# Spectral lint and no oasdiff semver gate — the six files above are exactly
	# what enforces "a breaking change to the ops surface is a new ops major", so
	# an ungated fragment makes that promise unkeepable. The newest major only:
	# older ones are already held out above, unconditionally.
	[[ "$ops_newest_n" -lt 0 ]] || held_out+=("contracts/ops/v${ops_newest_n}/openapi.yaml")
	held_out+=("scripts/check-ops-conformance.zsh" ".github/workflows/ops-conformance.yml")
fi
# A sole-Go repo (#2617) no longer renders the workflows its gate replaced, so
# they are not gaps either: State-D gap-fill renders missing_artifacts blind and
# would bring every one of them back. The set is sole-go-skipped-templates.zsh's,
# the one place it is written down, judged by is-sole-go.zsh from the recorded
# `primary:` and the detected languages; a repo with no recorded primary is not
# sole-Go. Each template relpath is held out at its deploy path (tree dir and
# `.tmpl` dropped). existing_artifacts is untouched: a leftover still on disk is
# reported there, and as a leftover by sole-go-leftovers.zsh.
if [[ "$iac_only" != "true" && -n "${recorded_primary:-}" ]]; then
	sg_visibility="$visibility"
	[[ "$sg_visibility" == "public" || "$sg_visibility" == "private" ]] || sg_visibility="public"
	if sg_skipped="$(zsh "$script_dir/sole-go-skipped-templates.zsh" --primary "$recorded_primary" \
		--languages "${langs[*]+"${langs[*]}"}" --visibility "$sg_visibility" --docker "$has_dockerfile" 2>/dev/null)"; then
		while IFS= read -r sg_rel; do
			[[ -n "$sg_rel" ]] || continue
			sg_rel="${sg_rel#*/}"
			held_out+=("${sg_rel%.tmpl}")
		done <<<"$sg_skipped"
	fi
fi
artifacts_json="{"
missing_json="["
first=1
mfirst=1
for p in "${candidate_paths[@]}"; do
	if [[ -e "$cwd/$p" ]]; then
		[[ $first -eq 1 ]] && first=0 || artifacts_json+=","
		artifacts_json+="$(json_str "$p"):true"
		continue
	fi
	# Absent — flag as a gap only if it is not a held-out candidate.
	skip=""
	for h in "${held_out[@]}"; do [[ "$p" == "$h" ]] && skip="1" && break; done
	[[ -n "$skip" ]] && continue
	[[ $mfirst -eq 1 ]] && mfirst=0 || missing_json+=","
	missing_json+="$(json_str "$p")"
done
# A tool-scoped file the repo HAS stays in the present-only map even when it is
# outside the resolved scope, or the scope could not be resolved at all: only
# missing_artifacts is scoped by the toolchain, never what is already on disk.
while IFS= read -r tool_tmpl; do
	[[ -n "$tool_tmpl" ]] || continue
	rel="${tool_tmpl#*/}"
	p="${rel%.tmpl}"
	[[ -e "$cwd/$p" ]] || continue
	case "$artifacts_json" in *"$(json_str "$p"):true"*) continue ;; esac
	[[ $first -eq 1 ]] && first=0 || artifacts_json+=","
	artifacts_json+="$(json_str "$p"):true"
done < <(cd "$templates_dir" && find public private -type f 2>/dev/null | LC_ALL=C sort)
artifacts_json+="}"
missing_json+="]"

# --- github-side state (issue #90) -------------------------------------------
# Probe GitHub for state the bootstrap installs in Step 4 (branch protection,
# secrets, SonarCloud project). detect_stack used to be files-only, so a repo
# with all 19 generated artifacts looked "fully bootstrapped" even when none
# of Step 4 had completed. This block makes the JSON honest about what's
# actually configured on the remote.
#
# Behavior:
#   - Returns {} when has_github_remote=false, OR gh/curl/jq is missing, OR
#     `gh auth status` exits non-zero (see the github_state shape above).
#   - Each probe degrades gracefully on auth/network failure; the orchestrator
#     can distinguish "not yet applied" from "could not check" by reading
#     the per-probe state field.
github_state="{}"

if [[ "$has_github_remote" == "true" ]] &&
	command -v gh >/dev/null 2>&1 &&
	command -v curl >/dev/null 2>&1 &&
	command -v jq >/dev/null 2>&1 &&
	gh auth status >/dev/null 2>&1; then

	gh_token="$(gh auth token 2>/dev/null || true)"

	# --- branch protection ---
	bp_tmp="$(mktemp)"
	bp_status=$(curl -sS -o "$bp_tmp" -w '%{http_code}' \
		-H "Accept: application/vnd.github+json" \
		-H "Authorization: token $gh_token" \
		-H "X-GitHub-Api-Version: 2022-11-28" \
		"https://api.github.com/repos/$github_repo/branches/$default_branch/protection" \
		2>/dev/null || echo "000")
	case "$bp_status" in
	200)
		bp_contexts=$(jq -c '.required_status_checks.contexts // []' "$bp_tmp" 2>/dev/null || echo "[]")
		bp_reviews=$(jq -r '.required_pull_request_reviews.required_approving_review_count // 0' "$bp_tmp" 2>/dev/null || echo "0")
		bp_linear=$(jq -r '.required_linear_history.enabled // false' "$bp_tmp" 2>/dev/null || echo "false")
		bp_force=$(jq -r '.allow_force_pushes.enabled // false' "$bp_tmp" 2>/dev/null || echo "false")

		# `required_signatures` lives on its own endpoint, not the main
		# protection object. Probe separately. Endpoint returns 200 with
		# `enabled: true|false` when the parent rule exists.
		sig_status=$(curl -sS -o "$bp_tmp.sig" -w '%{http_code}' \
			-H "Accept: application/vnd.github+json" \
			-H "Authorization: token $gh_token" \
			-H "X-GitHub-Api-Version: 2022-11-28" \
			"https://api.github.com/repos/$github_repo/branches/$default_branch/protection/required_signatures" \
			2>/dev/null || echo "000")
		case "$sig_status" in
		200) bp_sigs=$(jq -r '.enabled // false' "$bp_tmp.sig" 2>/dev/null || echo "false") ;;
		*) bp_sigs="null" ;;
		esac
		rm -f "$bp_tmp.sig"

		bp_json=$(printf '{"state":"applied","applied_contexts":%s,"required_reviews":%s,"linear_history":%s,"force_push":%s,"required_signatures":%s}' \
			"$bp_contexts" "$bp_reviews" "$bp_linear" "$bp_force" "$bp_sigs")
		;;
	404) bp_json='{"state":"missing"}' ;;
	403) bp_json='{"state":"forbidden"}' ;;
	*) bp_json=$(printf '{"state":"unknown","http_code":"%s"}' "$bp_status") ;;
	esac
	rm -f "$bp_tmp"

	# --- repo merge settings (#226) ---
	# The maintenance approval gate (plugins#224) arms GitHub native auto-merge,
	# which needs allow_auto_merge; delete_branch_on_merge handles head-branch
	# cleanup for those armed merges. branch-protection.sh sets both; probe them
	# so the State D gap-fill can see when they're missing. null = couldn't read.
	merge_settings=$(gh api "repos/$github_repo" \
		--jq '{allow_auto_merge: (.allow_auto_merge // false), delete_branch_on_merge: (.delete_branch_on_merge // false)}' \
		2>/dev/null || echo "null")
	[[ -z "$merge_settings" ]] && merge_settings="null"

	# --- secrets (Actions scope) ---
	secrets_names=$(gh secret list --repo "$github_repo" --json name --jq '[.[].name]' 2>/dev/null || echo "[]")
	[[ -z "$secrets_names" ]] && secrets_names="[]"

	# --- SonarCloud project (anonymous query — no token needed) ---
	# Only meaningful for public-path bootstraps. Skip when visibility is
	# private or the project key can't be derived from sonar-project.properties.
	sonar_exists="null"
	if [[ "$visibility" == "public" && -f "$cwd/sonar-project.properties" ]]; then
		sonar_key=$(grep -E '^[[:space:]]*sonar\.projectKey[[:space:]]*=' "$cwd/sonar-project.properties" 2>/dev/null |
			head -n1 | cut -d= -f2- | tr -d '[:space:]')
		if [[ -n "$sonar_key" ]]; then
			sonar_status=$(curl -sS -o /dev/null -w '%{http_code}' \
				"https://sonarcloud.io/api/components/show?component=$sonar_key" 2>/dev/null || echo "000")
			case "$sonar_status" in
			200) sonar_exists="true" ;;
			404) sonar_exists="false" ;;
			*) sonar_exists="null" ;;
			esac
		fi
	fi

	github_state=$(printf '{"branch_protection":%s,"merge_settings":%s,"secrets":{"names":%s},"sonar_project_exists":%s}' \
		"$bp_json" "$merge_settings" "$secrets_names" "$sonar_exists")
fi

# --- emit --------------------------------------------------------------------
cat <<EOF
{
  "git_initialized": $(json_bool "$git_initialized"),
  "has_github_remote": $(json_bool "$has_github_remote"),
  "github_repo": $(json_str "$github_repo"),
  "default_branch": $(json_str "$default_branch"),
  "visibility": $(json_str "$visibility"),
  "languages": $languages_json,
  "has_dockerfile": $(json_bool "$has_dockerfile"),
  "has_ko": $(json_bool "$has_ko"),
  "containers": $containers_json,
  "detection_confidence": $(json_str "$detection_confidence"),
  "contracts": $contracts_json,
  "live_majors": $live_majors_json,
  "interfaces": $interfaces_json,
  "language_meta": $language_meta_json,
  "is_claude_plugin": $(json_bool "$is_claude_plugin"),
  "is_kubernetes": $(json_bool "$is_kubernetes"),
  "is_opentofu": $(json_bool "$is_opentofu"),
  "is_composition": $(json_bool "$is_composition"),
  "is_shell": $(json_bool "$is_shell"),
  "is_react": $([[ "$is_react" == "null" ]] && printf 'null' || json_bool "$is_react"),
  "existing_artifacts": $artifacts_json,
  "missing_artifacts": $missing_json,
  "github_state": $github_state
}
EOF
