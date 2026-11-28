#!/usr/bin/env zsh
# gather-docs-findings.zsh — the docs topic's finding gatherer (epic #746 child
# (d), #793). Emits the v2 gather payload the `development-docs` dispatcher
# consumes: `tooling_configured` / `findings_by_tool` / `coverage` / `notes`.
# Topics aren't code with tests, so `coverage` is always null.
#
# v1 ships exactly one tool: **c4_drift** — the C4 Container diagram has fallen
# behind the code. It is a mechanical comparison of the containers the diagram
# DECLARES against the containers detection FINDS, surfaced as a normal
# maintenance finding rather than discovered stale months later:
#
#   declared  ← ../../bootstrap/scripts/extract-declared-containers.zsh (#790 — the
#               canonical parser; this gather never re-implements the parse, or it
#               would diverge from #792 on the same diagram).
#   detected  ← ../../bootstrap/scripts/detect-stack.sh's `containers` +
#               `detection_confidence` (#799 — consumed, not re-derived).
#
# The join folds case and every non-[a-z0-9_] char to `_` — the SAME fold #791's
# seeder and #792's currency check use, so all three agree about the same diagram.
# Two directions:
#   declared_not_detected — in the diagram, not found in the repo. SUPPRESSED when
#       detection_confidence is `inconclusive` (absence of detection is not
#       evidence of absence, #799 — a false finding would train users to ignore
#       the source). A suppression note is emitted.
#   detected_not_declared — found in the repo, missing from the diagram.
#
# `tooling_configured.c4_drift` is the presence of `docs/architecture/` (the topic
# home). When true but `c4-container.md` is absent or unparseable, the tool runs
# and degrades to `[]` + a note — it never crashes the payload.
#
# The second tool is **linked_docs_pin** (#3356): a linked docs repository — a
# submodule whose `.gitmodules` entry carries `reference-docs = true` (#3355) —
# whose pin is not at the newest version tag of its remote. The pin is the
# gitlink HEAD holds, never the mount's checkout; the remote's tags are listed by
# `git ls-remote` inside the initialised submodule against its `origin`, without
# ever prompting. `tooling_configured.linked_docs_pin` is true exactly when at
# least one submodule is marked; when false the tool adds no key and no note. A
# submodule that cannot be judged (remote unreachable, no version tag, not
# initialised, pin not committed) degrades to no finding plus one note. A finding
# carries tags and commits only, never the remote's URL.
#
# Usage: gather-docs-findings.zsh [<repo_path>]   (default: current directory)
# Output: JSON on stdout (always exit 0 on a well-formed run).

emulate -L zsh
set -euo pipefail

local repo="${1:-.}"
[[ -d "$repo" ]] || { print -r -u2 -- "gather-docs-findings.zsh: not a directory: $repo"; exit 2; }
command -v jq >/dev/null 2>&1 || { print -r -u2 -- "gather-docs-findings.zsh: jq not found on PATH"; exit 3; }

# This gather lives in development/skills/maintenance/scripts/; the shared #790/#799
# helpers live in development/skills/bootstrap/scripts/ — two levels up, then over.
local here="${0:A:h}"
local extract="$here/../../bootstrap/scripts/extract-declared-containers.zsh"
local detect="$here/../../bootstrap/scripts/detect-stack.sh"
[[ -f "$extract" && -f "$detect" ]] || { print -r -u2 -- "gather-docs-findings.zsh: shared helpers not found under $here/../../bootstrap/scripts/"; exit 3; }

local -a notes=()
local has_c4_drift="false"
local findings="[]"

if [[ -d "$repo/docs/architecture" ]]; then
  has_c4_drift="true"

  # --- declared half (#790's parser). Capture stderr so its named cause (which
  # line/alias) can be carried into the degrade note. ---
  local declared rc errf why
  errf="$(mktemp)" || { print -r -u2 -- "gather-docs-findings.zsh: mktemp failed"; exit 3; }
  trap 'rm -f "$errf"' EXIT INT TERM
  declared="$(zsh "$extract" --repo "$repo" 2>"$errf")" && rc=0 || rc=$?
  local declared_ok="false"
  case $rc in
    0) # a helper contract breach (exit 0 but non-array stdout) must degrade with a
       # note, never crash the jq below — validate the shape symmetrically.
       if print -r -- "$declared" | jq -e 'type == "array"' >/dev/null 2>&1; then
         declared_ok="true"
       else
         notes+=("c4_drift: extract-declared-containers.zsh returned unexpected output — skipped.")
       fi ;;
    1) notes+=("c4_drift: no docs/architecture/c4-container.md yet — nothing to compare.") ;;
    *) why="$(head -1 "$errf" 2>/dev/null || true)"
       notes+=("c4_drift: docs/architecture/c4-container.md is unparseable — skipped${why:+ (${why})}.") ;;
  esac

  # --- detected half (#799's detect-stack, consumed not re-derived). A detection
  # FAILURE (weaker than inconclusive) must skip the comparison, keep findings [],
  # and note it (naming the cause) — never crash the payload. The guard requires an
  # OBJECT: a bare truthy scalar/array would clear `jq -e .` but crash `.containers`. ---
  local detected drc
  if [[ "$declared_ok" == "true" ]]; then
    detected="$( ( cd "$repo" && bash "$detect" ) 2>"$errf" )" && drc=0 || drc=$?
    if (( drc != 0 )) || ! print -r -- "$detected" | jq -e 'type == "object"' >/dev/null 2>&1; then
      declared_ok="false"
      why="$(head -1 "$errf" 2>/dev/null || true)"
      notes+=("c4_drift: container detection failed — skipped (cannot compare without a detected set)${why:+ (${why})}.")
    fi
  fi

  if [[ "$declared_ok" == "true" ]]; then
    local confidence
    confidence="$(print -r -- "$detected" | jq -r '.detection_confidence // "inconclusive"')"

    # Folded identifier sets — the shared #790/#791/#792 rule.
    local declared_set detected_set
    declared_set="$(print -r -- "$declared" | jq -c '[.[].alias | ascii_downcase | gsub("[^a-z0-9_]";"_")] | unique')"
    detected_set="$(print -r -- "$detected" | jq -c '[(.containers // [])[].name | ascii_downcase | gsub("[^a-z0-9_]";"_")] | unique')"

    # Set-diff each direction, captured to a variable first (a jq failure inside a
    # for-word expansion would silently swallow findings). Both sides are folded to
    # [a-z0-9_], so newline word-splitting is safe.
    local detected_only declared_only nm
    detected_only="$(print -r -- "$detected_set" | jq -r --argjson d "$declared_set" '.[] | select(. as $x | ($d | index($x)) | not)')"
    declared_only="$(print -r -- "$declared_set" | jq -r --argjson d "$detected_set" '.[] | select(. as $x | ($d | index($x)) | not)')"

    local -a objs=()
    # detected_not_declared: found in the repo, missing from the diagram.
    for nm in ${(f)detected_only}; do
      [[ -n "$nm" ]] || continue
      objs+=("$(jq -n --arg n "$nm" '{
        id: ("c4_drift:detected_not_declared:" + $n), tool: "c4_drift",
        type: "detected_not_declared", severity: "MINOR",
        message: ("Container `" + $n + "` is detected in the repo but not declared in docs/architecture/c4-container.md."),
        fix: ("Add `" + $n + "` to the Container diagram (see the c4/v1 contract in ARCHITECTURE.md)."),
        files: ["docs/architecture/c4-container.md"]}')")
    done

    # declared_not_detected: in the diagram, not found in the repo — SUPPRESSED on
    # an inconclusive detection (absence of detection is not evidence of absence).
    local -a declared_arr=()
    for nm in ${(f)declared_only}; do [[ -n "$nm" ]] && declared_arr+=("$nm"); done
    if [[ "$confidence" == "inconclusive" ]]; then
      (( ${#declared_arr[@]} > 0 )) && notes+=("c4_drift: detection is inconclusive — suppressed ${#declared_arr[@]} declared-but-not-detected finding(s); absence of detection is not evidence the container is gone.")
    else
      for nm in "${declared_arr[@]}"; do
        objs+=("$(jq -n --arg n "$nm" '{
          id: ("c4_drift:declared_not_detected:" + $n), tool: "c4_drift",
          type: "declared_not_detected", severity: "MINOR",
          message: ("Container `" + $n + "` is declared in docs/architecture/c4-container.md but not detected in the repo."),
          fix: ("Remove `" + $n + "` from the Container diagram, or add the missing Dockerfile/compose service/build config if it should exist."),
          files: ["docs/architecture/c4-container.md"]}')")
      done
    fi

    (( ${#objs[@]} > 0 )) && findings="$(printf '%s\n' "${objs[@]}" | jq -s '.')"
  fi
else
  notes+=("c4_drift: no docs/architecture/ directory — the docs topic is not configured for this repo, skipped.")
fi

# --- linked_docs_pin (#3356) -------------------------------------------------------

# The newest version tag among the tag names on stdin: the exact form vX.Y.Z or
# X.Y.Z (no leading zeros), highest by the three numbers, the `v` form where both
# name one version. The same pipeline as link-reference-docs.zsh (#3355); a bats
# case links a repository with that script and expects no finding here.
newest_version_tag() {
  grep -E '^v?(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$' |
    awk '{ t = $0; v = (substr(t, 1, 1) == "v"); if (v) t = substr(t, 2); split(t, p, ".");
           print p[1] "\t" p[2] "\t" p[3] "\t" v "\t" $0 }' |
    LC_ALL=C sort -t$'\t' -k1,1n -k2,2n -k3,3n -k4,4n | tail -n 1 | cut -f5
}

local has_pin="false"
local pin_findings="[]"
local -a marked=()   # "<path>\t<name>" per marked submodule

if [[ -f "$repo/.gitmodules" ]] && git -C "$repo" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  # -z: each record is `<key>\n<value>\0`, so a path holding a space stays whole.
  local rec key value sm_name lf=$'\n' tab=$'\t'
  local entries
  entries="$(git config -f "$repo/.gitmodules" -z --get-regexp '^submodule\..*\.path$' 2>/dev/null || true)"
  for rec in "${(@0)entries}"; do
    [[ -n "$rec" && "$rec" == *$lf* ]] || continue
    key="${rec%%$lf*}" value="${rec#*$lf}"
    while [[ "$value" == */ && "$value" != / ]]; do value="${value%/}"; done
    [[ -n "$value" ]] || continue
    sm_name="${key#submodule.}"; sm_name="${sm_name%.path}"
    [[ "$(git config -f "$repo/.gitmodules" --type=bool --get "submodule.$sm_name.reference-docs" 2>/dev/null || true)" == true ]] ||
      continue
    marked+=("$value$tab$sm_name")
  done
fi

if (( ${#marked[@]} > 0 )); then
  has_pin="true"
  marked=("${(@f)$(printf '%s\n' "${marked[@]}" | LC_ALL=C sort -t$'\t' -k1,1)}")

  # Never prompt: no terminal prompt, no askpass helper, ssh in batch mode, no
  # stdin. A caller's own GIT_SSH_COMMAND / GIT_SSH is kept.
  export GIT_TERMINAL_PROMPT=0 GIT_ASKPASS=false SSH_ASKPASS=false

  local -a pin_objs=()
  local entry sub mount_dir lsline pinned refs line sha ref t newest newest_commit pinned_tag ssh_cmd top
  local -i rc=0
  local peel='^{}' vre='^v?(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$'
  local -A tag_commit
  for entry in "${marked[@]}"; do
    sub="${entry%%$tab*}"

    # The pin: the gitlink HEAD holds for the submodule (mode 160000).
    lsline="$(git -C "$repo" --literal-pathspecs ls-tree HEAD -- "$sub" 2>/dev/null || true)"
    if [[ "$lsline" != 160000\ commit\ * ]]; then
      notes+=("linked_docs_pin: $sub: its pin is not committed yet — skipped.")
      continue
    fi
    pinned="${${lsline#160000 commit }%%$tab*}"

    # Initialised: the mount is the top of a work tree of its own.
    mount_dir="$repo/$sub"
    top="$(git -C "$mount_dir" rev-parse --show-toplevel 2>/dev/null || true)"
    if [[ ! -d "$mount_dir" || -z "$top" || "${top:A}" != "${mount_dir:A}" ]]; then
      notes+=("linked_docs_pin: $sub: the submodule is not initialised (git submodule update --init) — skipped.")
      continue
    fi

    if [[ -z "${GIT_SSH_COMMAND-}" && -z "${GIT_SSH-}" ]]; then
      ssh_cmd="$(git -C "$mount_dir" config --get core.sshCommand 2>/dev/null || true)"
      refs="$(GIT_SSH_COMMAND="${ssh_cmd:-ssh} -o BatchMode=yes" \
        git -C "$mount_dir" ls-remote --tags origin </dev/null 2>/dev/null)" && rc=0 || rc=$?
    else
      refs="$(git -C "$mount_dir" ls-remote --tags origin </dev/null 2>/dev/null)" && rc=0 || rc=$?
    fi
    if (( rc != 0 )); then
      notes+=("linked_docs_pin: $sub: the remote cannot be reached — skipped.")
      continue
    fi

    # tag -> commit, peeled: an annotated tag's `^{}` line names its commit.
    # Only version tags enter the map, so no other tag name is ever a key.
    tag_commit=()
    for line in ${(f)refs}; do
      sha="${line%%$tab*}" ref="${line#*$tab}"
      [[ "$ref" == refs/tags/* ]] || continue
      t="${ref#refs/tags/}"
      if [[ "$t" == *"$peel" ]]; then
        t="${t%"$peel"}"
        [[ "$t" =~ $vre ]] && tag_commit[$t]="$sha"
      elif [[ "$t" =~ $vre ]]; then
        [[ -n "${tag_commit[$t]-}" ]] || tag_commit[$t]="$sha"
      fi
    done

    newest="$( (( ${#tag_commit[@]} > 0 )) && printf '%s\n' "${(@k)tag_commit}" | newest_version_tag || true)"
    if [[ -z "$newest" ]]; then
      notes+=("linked_docs_pin: $sub: the remote has no version tag (vX.Y.Z or X.Y.Z) — skipped.")
      continue
    fi
    newest_commit="${tag_commit[$newest]}"
    [[ "$pinned" != "$newest_commit" ]] || continue

    pinned_tag="$(for t in "${(@k)tag_commit}"; do [[ "${tag_commit[$t]}" == "$pinned" ]] && print -r -- "$t"; done |
      newest_version_tag || true)"

    pin_objs+=("$(jq -n --arg s "$sub" --arg pc "$pinned" --arg pt "$pinned_tag" --arg nt "$newest" --arg nc "$newest_commit" '
      ($pt | if . == "" then null else . end) as $ptag | {
      id: ("linked_docs_pin:not_at_newest_tag:" + $s), tool: "linked_docs_pin",
      type: "not_at_newest_tag", severity: "MINOR",
      message: ("Linked docs repository `" + $s + "` is pinned at " + ($ptag // ("untagged commit " + $pc[0:12]))
        + "; its newest version tag is " + $nt + "."),
      fix: ("The pin of `" + $s + "` moves to " + $nt + " (commit " + $nc[0:12] + ") by a maintenance PR, never by hand."),
      files: [$s],
      submodule: $s, pinned_commit: $pc, pinned_tag: $ptag, newest_tag: $nt, newest_commit: $nc}')")
  done
  (( ${#pin_objs[@]} > 0 )) && pin_findings="$(printf '%s\n' "${pin_objs[@]}" | jq -s '.')"
fi

local notes_json
if (( ${#notes[@]} > 0 )); then
  notes_json="$(printf '%s\n' "${notes[@]}" | jq -R . | jq -s '.')"
else
  notes_json='[]'
fi

jq -n \
  --argjson c4_cfg "$has_c4_drift" \
  --argjson c4_findings "$findings" \
  --argjson pin_cfg "$has_pin" \
  --argjson pin_findings "$pin_findings" \
  --argjson notes "$notes_json" '
{
  tooling_configured: { c4_drift: $c4_cfg, linked_docs_pin: $pin_cfg },
  findings_by_tool: ( {}
    + (if $c4_cfg then {c4_drift: $c4_findings} else {} end)
    + (if $pin_cfg then {linked_docs_pin: $pin_findings} else {} end) ),
  coverage: null,
  notes: $notes
}
'
