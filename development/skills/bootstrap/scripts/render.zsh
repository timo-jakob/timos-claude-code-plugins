#!/usr/bin/env zsh
# Deterministic template renderer for /development:bootstrap (#546).
#
# Before this script, every bootstrap session hand-wrote its own ad-hoc
# renderer from the SKILL.md prose — a fresh reimplementation of the spec
# each run, with fresh bugs (the tick-server-simulator session's renderer
# flagged the intentional {{PYTHON_VERSION}} default in the unconditional
# pre-commit CI job as an error). This script IS the spec, in one tested
# place: the placeholder table and the conditional-block stripping rules
# from SKILL.md Step 3, byte-identical across sessions for the same inputs.
#
# What it does, per template file:
#   1. Strips `# --- TAG-START ---` / `# --- TAG-END ---` conditional blocks
#      whose tag does not apply (marker lines + content); kept blocks retain
#      their markers. Tags normalize `-` to `_` (the pre-commit template
#      spells CLAUDE-PLUGIN, the SKILL.md table CLAUDE_PLUGIN). Markdown
#      templates use the HTML-comment form `<!-- --- TAG-START --- -->` /
#      `<!-- --- TAG-END --- -->` instead (#766) — same stripping rules, and
#      a kept block's markers are invisible in rendered Markdown, unlike a
#      `#` line which Markdown would render as a heading.
#   2. Substitutes the {{UPPERCASE}} placeholder table. A placeholder is
#      substituted only when its flag was passed or has a spec default —
#      an unprovided value is NOT silently blanked; it survives and trips
#      the leftover check below, naming exactly what's missing.
#   3. Collapses runs of 3+ blank lines to one (stripped adjacent blocks
#      otherwise pile up blank lines that fail yamllint's empty-lines rule).
#   4. Writes to <out>/<relpath> with a trailing `.tmpl` suffix removed;
#      parent directories are created. Files without placeholders/blocks
#      pass through unchanged. The output carries the template's executable
#      bit (#1604): git silently ignores a non-executable hook, so a rendered
#      `hooks/pre-push` that lost the bit would never run.
#
# After all files: fails loudly (exit 1) listing every surviving
# `{{UPPERCASE}}` placeholder as file:line. GitHub `${{ ... }}` expressions
# and docker-metadata literals (`{{version}}`, `{{major}}`,
# `{{is_default_branch}}`, `{{json .SBOM}}`) never match that shape and are
# untouched by design.
#
# Usage:
#   render.zsh --templates <template-root> --out <output-dir> \
#              [value flags below] <template-relpath>...
#
#   The relpaths are relative to --templates (e.g.
#   `public/.github/workflows/quality-public.yml.tmpl`). WHICH templates
#   apply stays the skill's judgment (Step 3a-3f, dependabot-vs-renovate,
#   idempotency decisions) — except the tool-scoped set, which is
#   toolchain-templates.zsh's (#1670); this script only renders the chosen set.
#
# Value flags (source: detect-stack.sh output + the Step 1 questions):
#   --project-name <s>            {{PROJECT_NAME}}
#   --project-slug <owner/repo>   {{PROJECT_SLUG}} (+ derived {{PAGES_URL}} and
#                                 {{NPM_SCOPE}}, the owner part lowercased, #1899)
#   --project-key <s>             {{PROJECT_KEY}}
#   --org-key <s>                 {{ORG_KEY}}
#   --default-branch <s>          {{DEFAULT_BRANCH}}   (default: main)
#   --languages "<a b c>"         {{LANGUAGES}} + block keep set; may be "".
#                                 NOT_GO is GO's complement, and like the
#                                 sole-Go pair below its START/END lines are
#                                 never emitted (#2869)
#   --primary <s>                 {{PRIMARY}} (+ the GATE block keep set: kept
#                                 iff the value is in gate_primaries —
#                                 `kubernetes`, `opentofu` or `go`, #2122;
#                                 + with --languages, the SOLE_GO / NOT_SOLE_GO
#                                 keep set, from is-sole-go.zsh, #2615: SOLE_GO
#                                 kept iff sole-Go, NOT_SOLE_GO its complement;
#                                 without --languages the repo is not sole-Go.
#                                 Unlike every other tag, their START/END lines
#                                 are never emitted, so a block they wrap renders
#                                 as if they were not there)
#   --gate-command <s>            {{GATE_COMMAND}} — the repository's gate
#                                 command (#1604, #2122). Its default is per
#                                 primary and lives here alone: `make check` for
#                                 `go`, else `make lint` (the IaC topics). A
#                                 blank or multi-line value is a usage error
#                                 (exit 2), since it would render a gate that
#                                 runs nothing
#   --static-analysis <s>         {{STATIC_ANALYSIS}}  } the RESOLVED toolchain
#   --vulnerabilities <s>         {{VULNERABILITIES}}  } (resolve-tools.zsh, #1651)
#   --code-scanning <s>           {{CODE_SCANNING}}    } recorded in .maintenance.yml's
#                                 `tools:` block. No defaults — the block sits in
#                                 the TOOLCHAIN block (kept unless --primary is
#                                 an IaC topic), so a language-path render that
#                                 forgot them trips the leftover check; a blank
#                                 value, or one outside its category's set, is a
#                                 usage error (exit 2). They ALSO compose the
#                                 quality workflows per tool (#1670): the
#                                 SONARCLOUD / SONARQUBE / SNYK / TRIVY / CODEQL /
#                                 SELF_HOSTED blocks below, and three derived
#                                 placeholders, each derived only when its flag
#                                 was passed (so a quality template rendered
#                                 without the toolchain trips the leftover check):
#                                   {{RUNNER}}        self-hosted | ubuntu-latest
#                                   {{SWIFT_RUNNER}}  [self-hosted, macos] | macos-latest
#                                                     (both only when all three
#                                                     flags were passed; self-hosted
#                                                     iff sonarqube)
#                                   {{SAST_GATE}}     the SAST gate's name, from
#                                                     --code-scanning: CodeQL's
#                                                     `analyze` checks iff codeql,
#                                                     else the `semgrep` check (on
#                                                     a sole-Go render, #2616, the
#                                                     `gate` check's semgrep stage)
#                                 The two combinations resolve-tools.zsh rejects —
#                                 public + sonarqube, private + codeql — are
#                                 refused here too (exit 2), so neither renders.
#   --approval human|approver     {{APPROVAL}} — the RESOLVED approval model
#                                 (resolve-approval.zsh, #1684) recorded in
#                                 .maintenance.yml's `approval:` line (every
#                                 render of that template; §3m's composition
#                                 repo never renders it). No default, so a
#                                 render that forgot it trips the leftover
#                                 check; any other value, or `approver` with
#                                 --claude-plugin true, --primary claude-plugin
#                                 or an IaC --primary (human-only), is a
#                                 usage error (exit 2).
#   --coverage-threshold <n>      {{COVERAGE_THRESHOLD}} (default: 90)
#   --python-version <x.y>        {{PYTHON_VERSION}} (default: 3.12; the
#                                 compact form {{PYTHON_VERSION_COMPACT}} is
#                                 always derived from it)
#   --java-version <n>            {{JAVA_VERSION}} (default: 21)
#   --api-major <vN>             {{API_MAJOR}} (+ derived {{API_MAJOR_UPPER}}) —
#                                the multi-major adapter skeleton (#694), rendered
#                                once per OLD major
#   --xcode-scheme <s>            {{XCODE_SCHEME}}
#   --codeql-languages <csv>      {{CODEQL_LANGUAGES}} (default: mapped from
#                                 --languages when that was passed)
#   --acceptance-interfaces <csv> {{ACCEPTANCE_INTERFACES}} — the runtime
#                                 interfaces detect-stack.sh found (#242),
#                                 comma-joined (e.g. `cli, web-ui`), minus
#                                 `library`. No default: it survives to the
#                                 leftover check unless passed, so acceptance.yml
#                                 is only ever rendered with a real interface set.
#                                 ALSO drives the SURFACE_* block keep set (#766):
#                                 SURFACE_CLI / SURFACE_REST / SURFACE_WEB_UI /
#                                 SURFACE_GRPC blocks are kept iff their interface
#                                 is in this csv (all stripped when it's absent),
#                                 so the docs templates' nav/MOC entries track the
#                                 same interface set as the acceptance stage
#   --cli-entry-point <cmd>       {{CLI_ENTRY_POINT}} — the built cli command the
#                                 acceptance smoke test runs (#698): the
#                                 `[project.scripts]` name (e.g. `aido`) or
#                                 `python -m <package>`. No default; only needed
#                                 when rendering tests/acceptance/cli/
#   --vite-config-file <name>     {{VITE_CONFIG_FILE}} — the Vite config §3k.5
#                                 found at the root (#1967): vite.config.ts,
#                                 .mts, .js or .mjs, imported with its extension
#                                 by the React vitest.config.ts. No default, so a
#                                 React render that forgot it trips the leftover
#                                 check; any other value is a usage error (exit 2)
#   --claude-plugins-repo <o/r>   {{CLAUDE_PLUGINS_REPO}}
#                                 (default: timo-jakob/timos-claude-code-plugins)
#   --approver-lang <lang>        {{APPROVER_LANG}} — the resolved Approver
#                                 language (SKILL Step 3e), used by the
#                                 approver-policy core template (#241)
#   --security-contact-email <s>  {{SECURITY_CONTACT_BLOCK}} — email block
#                                 when non-empty, the no-email fallback block
#                                 when passed empty; without the flag the
#                                 placeholder survives to the leftover check
#   --visibility public|private   PUBLIC block (default: public). Block tags from
#                                 the toolchain flags above: SONARCLOUD, SONARQUBE
#                                 (--static-analysis), SNYK, TRIVY
#                                 (--vulnerabilities), CODEQL (--code-scanning),
#                                 SELF_HOSTED (--static-analysis sonarqube), HOSTED
#                                 (any other --static-analysis, none included) — each
#                                 kept iff its tool is resolved, all stripped when
#                                 the flag is absent (the §3l IaC path); `none`
#                                 keeps none of a category's tool blocks (#2121),
#                                 and keeps DEFERRED_<CATEGORY> plus the
#                                 DEFERRED_TOOLS block around them instead. PUBLIC
#                                 wraps only SETUP.md's public-only parts.
#   --docker true|false           DOCKER block (default: false)
#   --claude-plugin true|false    CLAUDE_PLUGIN block (default: false)
#   --styleguide true|false       STYLEGUIDE block (default: false) — the
#                                 styleguide/ submodule's Dependabot entry and
#                                 CLAUDE.md section (#3016). The skill passes
#                                 true exactly when .gitmodules declares the
#                                 styleguide submodule once its step has run;
#                                 any other value is a usage error (exit 2)
#   --acceptance-seal true|false  ACCEPTANCE_SEAL block (default: false), and
#                                 `acceptance-seal` in {{REQUIRED_CONTEXTS}} —
#                                 the skill passes true exactly when §3g seeded
#                                 all three seal files (#3851); any other value
#                                 is a usage error (exit 2)
#   --swift-build-system swiftpm|xcode
#                                 SWIFT_SWIFTPM / SWIFT_XCODE blocks
#                                 (default: swiftpm)

set -euo pipefail

usage() {
	print -u2 -- "usage: render.zsh --templates <root> --out <dir> [value flags] <template-relpath>..."
	print -u2 -- "       (see the header comment for the full flag list)"
	exit 2
}

die() {
	print -u2 -- "render.zsh: $1"
	exit 1
}

templates=""
out=""
languages=""
languages_set=0
visibility="public"
docker="false"
claude_plugin="false"
styleguide="false"
acceptance_seal="false"
swift_build_system="swiftpm"
security_email=""
security_email_set=0

# Placeholder values. A key is substituted iff present in this map; spec
# defaults are preloaded, no-default values only enter via their flag.
typeset -A vals
vals[DEFAULT_BRANCH]="main"
vals[COVERAGE_THRESHOLD]="90"
vals[PYTHON_VERSION]="3.12"
vals[JAVA_VERSION]="21"
vals[CLAUDE_PLUGINS_REPO]="timo-jakob/timos-claude-code-plugins"
gate_command_set=0

typeset -a files
while (($# > 0)); do
	case "$1" in
	--templates) templates="$2" && shift 2 ;;
	--out) out="$2" && shift 2 ;;
	--project-name) vals[PROJECT_NAME]="$2" && shift 2 ;;
	--project-slug) vals[PROJECT_SLUG]="$2" && shift 2 ;;
	--project-key) vals[PROJECT_KEY]="$2" && shift 2 ;;
	--org-key) vals[ORG_KEY]="$2" && shift 2 ;;
	--default-branch) vals[DEFAULT_BRANCH]="$2" && shift 2 ;;
	--languages) languages="$2" && languages_set=1 && shift 2 ;;
	--primary) vals[PRIMARY]="$2" && shift 2 ;;
	--gate-command)
		[[ "${2-}" == *[![:space:]]* && "${2-}" != *$'\n'* ]] ||
			{ print -u2 -- "render.zsh: --gate-command needs a non-blank, single-line value" && usage; }
		vals[GATE_COMMAND]="$2" && gate_command_set=1 && shift 2
		;;
	--static-analysis | --vulnerabilities | --code-scanning)
		# a blank value would render a null key that records nothing (#1651)
		[[ "${2-}" == *[![:space:]]* ]] ||
			{ print -u2 -- "render.zsh: $1 needs a non-blank value" && usage; }
		key="${${1#--}//-/_}" && vals[${key:u}]="$2" && shift 2
		;;
	--approval)
		# a blank value would render a null key that records nothing (#1684)
		[[ "${2-}" == human || "${2-}" == approver ]] ||
			{ print -u2 -- "render.zsh: --approval must be human or approver, got: ${2-}" && usage; }
		vals[APPROVAL]="$2" && shift 2
		;;
	--coverage-threshold) vals[COVERAGE_THRESHOLD]="$2" && shift 2 ;;
	--python-version) vals[PYTHON_VERSION]="$2" && shift 2 ;;
	--java-version) vals[JAVA_VERSION]="$2" && shift 2 ;;
	--api-major) vals[API_MAJOR]="$2" && shift 2 ;;
	--xcode-scheme) vals[XCODE_SCHEME]="$2" && shift 2 ;;
	--codeql-languages) vals[CODEQL_LANGUAGES]="$2" && shift 2 ;;
	--acceptance-interfaces) vals[ACCEPTANCE_INTERFACES]="$2" && shift 2 ;;
	--cli-entry-point) vals[CLI_ENTRY_POINT]="$2" && shift 2 ;;
	--vite-config-file)
		# the React vitest import (#1967): one of the four names §3k.5 accepts
		[[ "${2-}" == vite.config.(ts|mts|js|mjs) ]] ||
			{ print -u2 -- "render.zsh: --vite-config-file must be vite.config.ts | .mts | .js | .mjs, got: ${2-}" && usage; }
		vals[VITE_CONFIG_FILE]="$2" && shift 2
		;;
	--claude-plugins-repo) vals[CLAUDE_PLUGINS_REPO]="$2" && shift 2 ;;
	--approver-lang) vals[APPROVER_LANG]="$2" && shift 2 ;;
	--security-contact-email) security_email="$2" && security_email_set=1 && shift 2 ;;
	--visibility) visibility="$2" && shift 2 ;;
	--docker) docker="$2" && shift 2 ;;
	--claude-plugin) claude_plugin="$2" && shift 2 ;;
	--styleguide)
		# a typo must not silently strip the styleguide's entry and section (#3016)
		[[ "${2-}" == true || "${2-}" == false ]] ||
			{ print -u2 -- "render.zsh: --styleguide must be true or false, got: ${2-}" && usage; }
		styleguide="$2" && shift 2
		;;
	--acceptance-seal)
		# a typo must not silently drop a required context from SETUP.md (#3851)
		[[ "${2-}" == true || "${2-}" == false ]] ||
			{ print -u2 -- "render.zsh: --acceptance-seal must be true or false, got: ${2-}" && usage; }
		acceptance_seal="$2" && shift 2
		;;
	--swift-build-system) swift_build_system="$2" && shift 2 ;;
	--help | -h) usage ;;
	--*) print -u2 -- "render.zsh: unknown flag: $1" && usage ;;
	*) files+=("$1") && shift ;;
	esac
done

[[ -n "$templates" && -n "$out" ]] || usage
((${#files} > 0)) || usage
[[ "$visibility" == public || "$visibility" == private ]] ||
	{ print -u2 -- "render.zsh: --visibility must be public or private, got: $visibility" && usage; }

# The toolchain values select blocks, so a typo must not silently strip them all.
typeset -A tool_set=(
	STATIC_ANALYSIS "sonarcloud sonarqube none"
	VULNERABILITIES "snyk trivy none"
	CODE_SCANNING "codeql none"
)
typeset _k
typeset -a _set
for _k in "${(k)tool_set[@]}"; do
	((${+vals[$_k]})) || continue
	_set=(${=tool_set[$_k]})
	((${_set[(Ie)${vals[$_k]}]})) || {
		print -u2 -- "render.zsh: --${${_k:l}//_/-} must be one of ${tool_set[$_k]// / | }, got: ${vals[$_k]}" && usage
	}
done
# resolve-tools.zsh step 4 rejects these two at the plan; no template carries a
# branch for either, so refuse them rather than render a half-right workflow.
if [[ "$visibility" == public && "${vals[STATIC_ANALYSIS]:-}" == sonarqube ]]; then
	print -u2 -- "render.zsh: public + sonarqube is never rendered (a public repository never gets a self-hosted runner)" && usage
fi
if [[ "$visibility" == private && "${vals[CODE_SCANNING]:-}" == codeql ]]; then
	print -u2 -- "render.zsh: private + codeql is never rendered (it needs GitHub Advanced Security)" && usage
fi
# The IaC topics (#2425): a --primary in this set takes the IaC path — human-only
# approval, the GATE block's `gate:` line kept, the TOOLCHAIN block dropped. Written
# out rather than derived from the template tree, and matched exactly, so
# `kubernetes-operator` or `opentofu-x` stays on the language path.
typeset -a iac_primaries=(kubernetes opentofu)
is_iac_primary() { [[ -n "${vals[PRIMARY]:-}" ]] && ((${iac_primaries[(Ie)${vals[PRIMARY]}]})); }
# The primaries that record a gate COMMAND (#2122): the IaC topics plus `go`. A
# --primary in this set keeps the GATE block's `gate:` line; any other primary
# renders no `gate:` line at all, since nothing would run it. Matched exactly, as
# iac_primaries is, and kept apart from it: `go` is not on the IaC path.
typeset -a gate_primaries=(kubernetes opentofu go)
is_gate_primary() { [[ -n "${vals[PRIMARY]:-}" ]] && ((${gate_primaries[(Ie)${vals[PRIMARY]}]})); }
# The per-primary gate default (#2122), stated once: a recorded value arrives as
# --gate-command and always wins.
if ((!gate_command_set)); then
	if [[ "${vals[PRIMARY]:-}" == go ]]; then
		vals[GATE_COMMAND]="make check"
	else
		vals[GATE_COMMAND]="make lint"
	fi
fi

# resolve-approval.zsh refuses a recorded approver on the human-only kinds (#1684);
# rendering one would stop every later bootstrap run.
if [[ "${vals[APPROVAL]:-}" == approver ]] &&
	{ [[ "$claude_plugin" == true || "${vals[PRIMARY]:-}" == claude-plugin ]] || is_iac_primary; }; then
	print -u2 -- "render.zsh: approval approver is never rendered for a plugin repo or the IaC path (both are human-only)" && usage
fi

[[ -d "$templates" ]] || die "template root not found: $templates"

# --- derived values ----------------------------------------------------------

# The multi-major adapter skeleton (#694) is rendered once per OLD major with
# --api-major vN; {{API_MAJOR_UPPER}} (V1, V2, …) is derived for the class name.
# Reject a malformed value loudly rather than blanking the package/class name.
if (( ${+vals[API_MAJOR]} )); then
	[[ "${vals[API_MAJOR]}" == v<-> ]] || die "--api-major must be vN (e.g. v1), got: '${vals[API_MAJOR]}'"
	vals[API_MAJOR_UPPER]="${vals[API_MAJOR]:u}"
fi

typeset -a langs
langs=(${=languages})

has_lang() { ((${langs[(Ie)$1]})); }

# Sole-Go (#2615): decided by is-sole-go.zsh alone, from the --primary and
# --languages this render was given (an absent --primary is not `go`). A render
# without --languages is never sole-Go: the verdict needs the language list.
sole_go=0
if ((languages_set)); then
	_rc=0
	zsh "${0:A:h}/is-sole-go.zsh" --primary "${vals[PRIMARY]:-}" --languages "$languages" || _rc=$?
	case $_rc in
	0) sole_go=1 ;;
	1) ;;
	*) die "is-sole-go.zsh failed (exit $_rc)" ;;
	esac
fi

if ((languages_set)); then
	vals[LANGUAGES]="$languages"
	# CodeQL identifier mapping from the SKILL.md placeholder table; an
	# explicit --codeql-languages wins. Unsupported languages map to nothing
	# (whether to drop codeql.yml entirely stays the skill's judgment).
	if [[ -z "${vals[CODEQL_LANGUAGES]:-}" ]]; then
		typeset -a codeql
		typeset l
		for l in "${langs[@]}"; do
			case "$l" in
			javascript) codeql+=("javascript-typescript") ;;
			python | go | swift | java) codeql+=("$l") ;;
			esac
		done
		# Comma+space join: the value renders inside a YAML flow sequence
		# (`language: [{{CODEQL_LANGUAGES}}]`), where a bare comma is a
		# yamllint `commas` ERROR — any multi-language repo would fail its
		# own gate (#781).
		((${#codeql})) && vals[CODEQL_LANGUAGES]="${(j:, :)codeql}"
	fi
fi

# The runner rule (#1670): the quality workflows run self-hosted iff the static
# analyser is sonarqube, the Swift leg on its own macOS label. Derived only when
# the WHOLE toolchain was passed, so a quality template rendered without it — or
# with only part of it, which would silently strip its scanner blocks — fails the
# leftover check instead of guessing.
if (( ${+vals[STATIC_ANALYSIS]} && ${+vals[VULNERABILITIES]} && ${+vals[CODE_SCANNING]} )); then
	if [[ "${vals[STATIC_ANALYSIS]}" == sonarqube ]]; then
		vals[RUNNER]="self-hosted" vals[SWIFT_RUNNER]="[self-hosted, macos]"
	else
		vals[RUNNER]="ubuntu-latest" vals[SWIFT_RUNNER]="macos-latest"
	fi
fi
# The SAST gate Snyk Code defers to: CodeQL where it runs (a CodeQL language to
# analyse, as {{REQUIRED_CONTEXTS}} lists it), else the semgrep job — which a
# sole-Go repo does not require on its own (#2616): there semgrep is a stage of
# the required `gate` check, so the name is that stage.
if (( ${+vals[CODE_SCANNING]} )); then
	if [[ "${vals[CODE_SCANNING]}" == codeql && -n "${vals[CODEQL_LANGUAGES]:-}" ]]; then
		vals[SAST_GATE]="CodeQL's required \`analyze (<lang>)\` checks"
	elif ((sole_go)); then
		vals[SAST_GATE]="the semgrep stage of the required \`gate\` check"
	else
		vals[SAST_GATE]="the required \`semgrep\` check"
	fi
fi

# {{REQUIRED_CONTEXTS}} (#1670): SETUP.md §4's required-status-check list, one
# markdown bullet per context. The context set is fixed by the toolchain and the
# stack, never read back from a render: always test-and-coverage, semgrep,
# pre-commit, license-fs; the analyser's job unless static_analysis is none
# (#2121); trivy-fs iff trivy (Snyk has no CI job, and `none` has nothing); one
# `analyze (<lang>)` per CodeQL language iff codeql; image iff a
# Dockerfile — plus no-cluster-deploy, which comes from its own workflow. Derived
# only when all three toolchain flags were passed, so a SETUP.md rendered without
# the toolchain trips the leftover check (its §4 list sits in the TOOLCHAIN
# block, which the §3l IaC path strips). A sole-Go render (#2616) lists the
# sole-Go set instead — `gate`, the analyser's job, the analyze legs and image —
# since its gate runs every other check (#2614), matching branch-protection.sh —
# plus test-and-coverage on a Go+Swift render, whose Swift job reports under that
# name and runs the Swift tests the gate does not. Either set ends with
# acceptance-seal iff --acceptance-seal true (#3851).
contexts_block=""
if (( ${+vals[STATIC_ANALYSIS]} && ${+vals[VULNERABILITIES]} && ${+vals[CODE_SCANNING]} )); then
	typeset -a ctx=()
	if ((sole_go)); then
		ctx=(gate)
		has_lang swift && ctx+=(test-and-coverage)
		[[ "${vals[STATIC_ANALYSIS]}" != none ]] && ctx+=("${vals[STATIC_ANALYSIS]}")
	else
		ctx=(test-and-coverage)
		[[ "${vals[STATIC_ANALYSIS]}" != none ]] && ctx+=("${vals[STATIC_ANALYSIS]}")
		[[ "${vals[VULNERABILITIES]}" == trivy ]] && ctx+=(trivy-fs)
		ctx+=(semgrep license-fs pre-commit no-cluster-deploy)
	fi
	if [[ "${vals[CODE_SCANNING]}" == codeql && -n "${vals[CODEQL_LANGUAGES]:-}" ]]; then
		typeset _l
		for _l in "${(@s:,:)vals[CODEQL_LANGUAGES]}"; do
			_l="${_l// /}"
			[[ -n "$_l" ]] && ctx+=("analyze ($_l)")
		done
	fi
	[[ "$docker" == "true" ]] && ctx+=(image)
	# the seal's own workflow (#3851): on the sole-Go set too, since its gate runs no seal check
	[[ "$acceptance_seal" == "true" ]] && ctx+=(acceptance-seal)
	typeset -a _items=()
	typeset _c
	for _c in "${ctx[@]}"; do _items+=("  - \`$_c\`"); done
	contexts_block="${(F)_items}"
fi

# {{PYTHON_VERSION_COMPACT}} is always PYTHON_VERSION minus the dot.
vals[PYTHON_VERSION_COMPACT]="${vals[PYTHON_VERSION]//./}"

# {{PAGES_URL}} is always derived from PROJECT_SLUG: the repo's GitHub Pages
# site URL (mkdocs.yml.tmpl's site_url, #766). owner/repo -> owner.github.io/repo.
if [[ -n "${vals[PROJECT_SLUG]:-}" ]]; then
	vals[PAGES_URL]="https://${vals[PROJECT_SLUG]%%/*}.github.io/${vals[PROJECT_SLUG]#*/}/"
	# {{NPM_SCOPE}} is the owner part, lowercased and nothing else (#1899):
	# an npm scope is lowercase only, and a GitHub owner needs no other change.
	vals[NPM_SCOPE]="${${vals[PROJECT_SLUG]%%/*}:l}"
fi

# The SURFACE_* block keep set (#766): the interfaces csv, normalized to tag
# form (lowercase names like `web-ui` become `WEB_UI` fragments for matching).
typeset -a surfaces
if [[ -n "${vals[ACCEPTANCE_INTERFACES]:-}" ]]; then
	typeset _s
	for _s in "${(@s:,:)vals[ACCEPTANCE_INTERFACES]}"; do
		_s="${_s// /}"
		[[ -n "$_s" ]] && surfaces+=("${_s//-/_}")
	done
fi

has_surface() { ((${surfaces[(Ie)$1]})); }

# The two canonical SECURITY_CONTACT_BLOCK bodies from SKILL.md Step 3
# (4-space indented to sit at the template's markdown list level).
security_block=""
if ((security_email_set)); then
	if [[ -n "$security_email" ]]; then
		security_block="   Email **${security_email}**. For sensitive material, include the line
   \"Please respond via a private channel\" in your subject so we route the
   reply appropriately."
	else
		security_block="   No email channel is configured for this project. If you cannot reach us
   through GitHub Security Advisories, open a public issue *only* with the
   description \"request to contact maintainers privately about a security
   matter\" — do not include vulnerability details — and a maintainer will
   follow up over a private channel."
	fi
fi

# --- block keep set (SKILL.md "Block stripping in templates" table) ----------

keep_block() {
	local tag="${1//-/_}" # CLAUDE-PLUGIN (template) == CLAUDE_PLUGIN (table)
	case "$tag" in
	JAVASCRIPT) has_lang javascript ;;
	PYTHON) has_lang python ;;
	GO) has_lang go ;;
	# GO's complement (#2869); like the sole-Go pair, its marker lines are never emitted
	NOT_GO) ! has_lang go ;;
	JAVA) has_lang java ;;
	SWIFT) has_lang swift ;;
	LINUX_TESTS) has_lang javascript || has_lang python || has_lang go || has_lang java ;;
	SWIFT_SWIFTPM) has_lang swift && [[ "$swift_build_system" == "swiftpm" ]] ;;
	SWIFT_XCODE) has_lang swift && [[ "$swift_build_system" == "xcode" ]] ;;
	DOCKER) [[ "$docker" == "true" ]] ;;
	PUBLIC) [[ "$visibility" == "public" ]] ;;
	# the per-tool tags (#1670): kept iff that tool is resolved; an absent
	# toolchain flag resolves nothing, so all of them strip
	SONARCLOUD) [[ "${vals[STATIC_ANALYSIS]:-}" == sonarcloud ]] ;;
	SONARQUBE) [[ "${vals[STATIC_ANALYSIS]:-}" == sonarqube ]] ;;
	SELF_HOSTED) [[ "${vals[STATIC_ANALYSIS]:-}" == sonarqube ]] ;;
	# its complement (#2121): GitHub-hosted runners, so any resolved analyser but
	# sonarqube — `none` included, which SONARCLOUD used to stand in for
	HOSTED) [[ -n "${vals[STATIC_ANALYSIS]:-}" && "${vals[STATIC_ANALYSIS]}" != sonarqube ]] ;;
	SNYK) [[ "${vals[VULNERABILITIES]:-}" == snyk ]] ;;
	TRIVY) [[ "${vals[VULNERABILITIES]:-}" == trivy ]] ;;
	CODEQL) [[ "${vals[CODE_SCANNING]:-}" == codeql ]] ;;
	# the deferred tools (#2121): SETUP.md's DEFERRED-TOOLS block is kept iff any
	# category resolved to `none`, and each DEFERRED_<CATEGORY> entry iff that one did
	DEFERRED_STATIC_ANALYSIS) [[ "${vals[STATIC_ANALYSIS]:-}" == none ]] ;;
	DEFERRED_VULNERABILITIES) [[ "${vals[VULNERABILITIES]:-}" == none ]] ;;
	DEFERRED_CODE_SCANNING) [[ "${vals[CODE_SCANNING]:-}" == none ]] ;;
	DEFERRED_TOOLS) [[ "${vals[STATIC_ANALYSIS]:-}" == none || "${vals[VULNERABILITIES]:-}" == none ||
		"${vals[CODE_SCANNING]:-}" == none ]] ;;
	CLAUDE_PLUGIN) [[ "$claude_plugin" == "true" ]] ;;
	# the styleguide/ submodule's Dependabot entry and CLAUDE.md section (#3016)
	STYLEGUIDE) [[ "$styleguide" == "true" ]] ;;
	# SETUP.md §4's note on the acceptance-seal context (#3851)
	ACCEPTANCE_SEAL) [[ "$acceptance_seal" == "true" ]] ;;
	SURFACE_CLI) has_surface cli ;;
	SURFACE_REST) has_surface rest ;;
	SURFACE_WEB_UI) has_surface web_ui ;;
	SURFACE_GRPC) has_surface grpc ;;
	GATE) is_gate_primary ;;
	# the sole-Go pair (#2615); their marker lines are never emitted (render_file)
	SOLE_GO) ((sole_go)) ;;
	NOT_SOLE_GO) ((!sole_go)) ;;
	# the IaC path renders no quality workflow, so it declares no toolchain (#1651)
	TOOLCHAIN) ! is_iac_primary ;;
	*) return 2 ;; # unknown tag — the caller fails loudly
	esac
}

# The tags whose marker lines a render never emits, kept or stripped (#2615,
# #2869): a block they wrap renders byte-identically to the same content unwrapped.
is_unmarked_tag() {
	local tag="${1//-/_}"
	[[ "$tag" == SOLE_GO || "$tag" == NOT_SOLE_GO || "$tag" == NOT_GO ]]
}

# --- rendering ---------------------------------------------------------------

render_file() {
	local rel="$1"
	local src="$templates/$rel"
	[[ -f "$src" ]] || die "template not found: $src"
	local dst="$out/${rel%.tmpl}"
	mkdir -p "${dst:h}"

	local -a in_lines out_lines
	in_lines=("${(@f)$(<"$src")}")

	local line tag key i rc skip_tag="" lineno=0
	for line in "${in_lines[@]}"; do
		((lineno += 1))
		if [[ "$line" =~ '^[[:space:]]*# --- ([A-Z_-]+)-START' ||
			"$line" =~ '^[[:space:]]*<!-- --- ([A-Z_-]+)-START' ]]; then
			tag="${match[1]}"
			if [[ -n "$skip_tag" ]]; then
				continue # inside a stripped block — inner markers go with it
			fi
			rc=0
			keep_block "$tag" || rc=$?
			case $rc in
			0) # kept blocks retain their markers — except the unmarked tags'
				is_unmarked_tag "$tag" || out_lines+=("$line") ;;
			2) die "$rel:$lineno: unknown block tag '$tag' — teach render.zsh its keep-rule first" ;;
			*) skip_tag="$tag" ;;
			esac
			continue
		fi
		if [[ "$line" =~ '^[[:space:]]*# --- ([A-Z_-]+)-END' ||
			"$line" =~ '^[[:space:]]*<!-- --- ([A-Z_-]+)-END' ]]; then
			if [[ -n "$skip_tag" ]]; then
				[[ "${match[1]}" == "$skip_tag" ]] && skip_tag=""
				continue
			fi
			# kept block's END marker falls through and stays — except the unmarked tags'
			is_unmarked_tag "${match[1]}" && continue
		fi
		[[ -n "$skip_tag" ]] && continue

		if [[ "$line" == *'{{SECURITY_CONTACT_BLOCK}}'* && -n "$security_block" ]]; then
			out_lines+=("${(@f)security_block}")
			continue
		fi
		if [[ "$line" == *'{{REQUIRED_CONTEXTS}}'* && -n "$contexts_block" ]]; then
			out_lines+=("${(@f)contexts_block}")
			continue
		fi
		for key in "${(k)vals[@]}"; do
			line="${line//\{\{${key}\}\}/${vals[$key]}}"
		done
		out_lines+=("$line")
	done
	[[ -n "$skip_tag" ]] && die "$rel: unterminated block '${skip_tag}-START' (no matching END)"

	# Collapse runs of 3+ blank lines to one (adjacent stripped blocks pile
	# up blanks that fail yamllint's empty-lines max).
	local -a final
	local blanks=0
	for line in "${out_lines[@]}"; do
		if [[ -z "$line" ]]; then
			((blanks += 1))
			continue
		fi
		if ((blanks > 0)); then
			if ((blanks >= 3)); then
				final+=("")
			else
				for ((i = 0; i < blanks; i++)); do final+=(""); done
			fi
			blanks=0
		fi
		final+=("$line")
	done
	# Trailing blank lines are dropped entirely (not collapsed to one): a
	# stripped end-of-file conditional block otherwise leaves a blank final
	# line, which yamllint's empty-lines rule rejects at ERROR level (#781).

	if ((${#final})); then
		print -rl -- "${final[@]}" >"$dst"
	else
		: >"$dst"
	fi
	# Mirrored both ways, so a re-render into an existing out dir cannot leave a
	# stale bit behind on a file whose template has none.
	if [[ -x "$src" ]]; then
		chmod +x "$dst"
	else
		chmod a-x "$dst"
	fi
	rendered+=("$dst")
}

typeset -a rendered
typeset rel
for rel in "${files[@]}"; do
	render_file "$rel"
done

# --- leftover-placeholder check ------------------------------------------------
# Only {{UPPERCASE_NAMES}} count: GitHub `${{ ... }}` expressions carry spaces
# after the braces and docker-metadata literals are lowercase, so neither
# matches. Any hit means a needed value flag wasn't passed — fail loudly.

typeset -a leftovers
typeset f hits h
for f in "${rendered[@]}"; do
	hits="$(grep -nEo '\{\{[A-Z_][A-Z0-9_]*\}\}' "$f" 2>/dev/null)" || continue
	for h in "${(@f)hits}"; do leftovers+=("$f:$h"); done
done
if ((${#leftovers})); then
	print -u2 -- "render.zsh: unsubstituted placeholders survive — pass the matching value flags:"
	for f in "${leftovers[@]}"; do print -u2 -- "  $f"; done
	exit 1
fi

print -rl -- "${rendered[@]}"
