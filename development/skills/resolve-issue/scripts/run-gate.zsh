#!/usr/bin/env zsh
# run-gate.zsh — the single blessed way a skill runs the bats gate (#980).
#
# Why: the review-loop gate (resolve-issue Step 3 / resolve-story-loop's
# --test-cmd) legitimately runs the WHOLE bats suite once per review round. The
# suite is ~1,220 tests and ran ~4.7 min SEQUENTIALLY; a #976-shaped session ran
# it 12 times (~61 min, ~58% of active wall-clock), and one ad-hoc invocation ran
# it TWICE in a single call just to count `ok` vs `not ok` (~9 min) — also
# violating "read bats' real exit, not the pipe's". This helper fixes both:
#   * it runs the suite EXACTLY ONCE, tees the TAP to a file, and reports the
#     ok/not-ok counts AND bats' real exit code (never a pipe's);
#   * it parallelises via bats' `--jobs` (GNU parallel) at its share of the CPUs
#     (below), so the same full suite finishes in a fraction of the sequential
#     wall-clock.
#
# Quality guardrail (epic #979, amended by #1973 for delta review rounds and by
# #2926 for round 1): the WHOLE suite runs once per story — before the closing
# sweep, including the grant beyond the ceiling — and in hook mode and CI. The
# gate before round 1 and before a delta round may subset: `--select-base REF`
# runs just the bats files select-tests.zsh says the story diff can affect,
# reports `"scope":"selected"`, and marks its tree `selected:<hex>` so the
# attestation fails closed into any full-scope round (the review loop accepts a
# `selected:` attestation as a skip only on a --resume into a delta round, runs
# its own --test-cmd before a round only a selected gate proved can converge,
# and that --test-cmd is always this script WITHOUT --select-base). Without the
# speedup is parallelism + never double-running — never subsetting or skipping.
#
# Degradation is allowed, silence is not. GNU `parallel` is bats' `--jobs`
# backend; when it is absent the gate still runs — SEQUENTIALLY, at identical
# rigor — but says so LOUDLY: a prominent stderr warning AND a machine-readable
# `"mode":"sequential-degraded"` marker in the stdout summary, so the calling
# skill can relay the slowdown (and the `brew install parallel` fix) to the user.
#
# Job count is derived from CPUs at runtime — no tuning knob (bats tests are
# process-spawn/I/O heavy, so jobs = cores is the one good default, per the
# minimize-options policy) — and SHARED across concurrent gates (#1798). Several
# sessions each claiming every core drove a 10-core host to load 70–130 and
# surfaced timing races, yet serialising gates is not an option. So each live
# gate holds one slot in a per-user registry directory, and a gate's job count is
#   jobs = max(1, floor(getconf _NPROCESSORS_ONLN / live gates, itself included))
# fixed once at start. A gate NEVER waits for a slot — it starts at whatever
# share it computed. A slot is a file named by the gate's PID holding that
# process's start time; an entry whose PID is gone (or was reused by another
# process — the start time no longer matches) is an orphan: not counted, removed.
# A gate removes its own slot on exit, and on SIGTERM/SIGINT/SIGHUP, which it
# also forwards to the suite it started. The suite runs under `nice` so
# interactive work stays responsive. An unusable registry is not fatal: the gate
# takes every core, as before the registry existed, and says so on stderr.
#
# Usage:
#   run-gate.zsh [--tests-dir DIR] [--tap-out FILE] [--select-base REF | --files-from FILE]
#     --tests-dir DIR   directory of .bats files to run (default: tests), given
#                       relative to the repo root when --select-base is used
#     --tap-out FILE    where to tee the TAP stream (default: a mktemp file)
#     --select-base REF run only the bats files select-tests.zsh selects for the
#                       diff against merge-base(REF, HEAD) — for the gate before
#                       round 1 or a delta review round (#1973, #2926). When the
#                       selector falls back to the whole suite, or fails, the run
#                       is an ordinary full run and reports "scope":"full".
#     --files-from FILE run only the bats files FILE lists, one path per line
#                       (blank lines ignored) — for one leg of CI's sharded
#                       suite (#3084), whose legs together run every file.
#                       Reports "scope":"selected", since one leg is a subset —
#                       unless the list holds every *.bats file under
#                       --tests-dir in git's view (tracked plus untracked-not-
#                       ignored, less deleted paths, regular files only), which
#                       is a full run, "scope":"full" with a bare tree (#3729).
#                       A run where that comparison cannot be computed, such as
#                       one outside a git work tree, stays "selected".
#                       A listed path that is not a regular file, a list with
#                       no paths, or combining it with --select-base is a
#                       usage error (2) — never a fall-back to the full suite.
#
# Output:
#   stdout — ONE JSON summary object (machine-readable), e.g.
#     {"mode":"parallel","jobs":10,"scope":"full","ok":1220,"not_ok":0,
#      "total":1220,"exit":0,"wall_s":212.407,"tap":"/tmp/run-gate.XXXX.tap",
#      "tree":"<40-hex or empty>","files":[{"file":"tests/a.bats","wall_s":3.1}],
#      "flaky":[]}
#     mode is one of: "parallel" | "sequential" | "sequential-degraded".
#     scope is "full" (the whole --tests-dir) or "selected" (a subset, #1973:
#     a --select-base selection, or a --files-from list short of the whole
#     suite, #3084, #3729).
#     wall_s is the whole run's wall-clock seconds; `files` lists every bats
#     file the run ran with the time bats' JUnit report gives it (empty when no
#     report was written — a timing gap, never a verdict).
#     `tree` is the working-tree identity (git-tree-id.zsh) captured at the run —
#     empty outside a git repo. On a GREEN run the caller passes it to the review
#     loop's --gate-attest so the loop skips its own byte-identical re-run of this
#     same tree (#981 gate attestation). A SELECTED run reports it as
#     `selected:<hex>`: the loop strips the prefix and accepts it only on a
#     --resume into a delta round; into the closing sweep it is dropped (and a
#     bare re-pass of the same hex is caught too), so it can never skip the
#     gate before a full-scope round. It is a plain field; NEVER
#     read it as the pass/fail signal — `exit` is the gate verdict, `tree` only
#     says which tree was gated.
#     `flaky` (#2962) is always present: the bats files that failed only under
#     load and passed on their solo re-run (below) — `[]` when nothing was
#     re-run, or when a re-run failed again.
#   stderr — the live TAP stream, a human count line, and (degraded) the warning.
#     Two lines on it are a contract a reader of the captured stderr relies on
#     (gate-eta.zsh, #2196): one unconditional start line, printed before the
#     suite runs,
#       run-gate: start epoch=<integer epoch seconds> mode=<mode> scope=<scope> jobs=<jobs>
#     with the same mode, scope and jobs as the stdout summary, and the count
#     line, which ends in ` wall_s=<seconds>` equal to the summary's wall_s.
#
# Exit codes:
#   run-gate.zsh EXITS WITH THE SUITE'S REAL EXIT CODE (0 green, non-zero red),
#   so it drops in as a --test-cmd. Its own errors are distinct:
#     2    usage error (bad flag, missing/unwritable path, no temp file)
#     127  the bats binary is not found
#     129/130/143  the gate got SIGHUP/SIGINT/SIGTERM: its slot is removed and
#          its suite TERMed — the run is not a verdict
#   A run that reports ZERO tests is FORCED to a non-zero exit — a gate that ran
#   no tests must never read green (an empty/wrong --tests-dir is a red gate, not
#   a pass): if bats exited 0 but total==0, run-gate exits 1 with a loud error.
#
# Solo re-run of failing files (#2962). A parallel run that fails re-runs each
# failing bats file once, alone and in sequence, before it gives a verdict, when
# at most 5 distinct files hold the failing tests. A file is read from the
# `in test file <path>, line N` comment bats prints under each `not ok`. Each
# re-run is `bats <file>` with no `--jobs`, under the same `nice`, LC_ALL and
# environment, its TAP mirrored to stderr behind a `run-gate solo: ` prefix,
# which gate-eta.zsh does not count. The main run's TAP has already met its
# plan, so gate-eta.zsh reads the whole re-run phase as finished until the
# count line follows it. Any file still failing is red: the gate exits with that re-run's
# status and `not_ok` counts the re-runs' failures. Every file passing is green:
# `flaky` names them and stderr says
#   run-gate: flaky under load (passed on solo re-run): <file>, <file>
# No re-run happens when more than 5 files fail, when a failing test names no
# file, when the run was not parallel, when the TAP plan line `1..N` is missing
# or N differs from the tests counted, or when bats exited above 128 (a signal
# or a kill — no verdict). A real bug fails both times and stays red, and
# no sleep or timeout is added.
#
# GNU parallel specifically: bats' `--jobs` backend requires GNU parallel. A
# non-GNU `parallel` (e.g. Homebrew moreutils, which conflicts with the GNU
# formula) would make `bats --jobs` abort, so presence is decided by a GNU-ness
# probe (`parallel --version` mentioning "GNU parallel"), not a bare `command -v`
# — otherwise a moreutils machine would false-red on the blessed gate.
#
# Seams (for tests):
#   GATE_BATS_BIN      overrides the `bats` binary (a stub can emit canned TAP).
#   GATE_PARALLEL_BIN  overrides the `parallel` binary probed for GNU-ness. This
#                      is a TEST probe seam, not a "use this parallel" knob (bats
#                      still resolves `parallel` from PATH): point it at a missing
#                      name to force degraded mode, or at a stub whose `--version`
#                      prints "GNU parallel" to force parallel mode.
#   GATE_NPROC         overrides the derived CPU count the job share is taken
#                      from (test job derivation without depending on the host's
#                      core count).
#   GATE_SLOTS_DIR     overrides the slot registry directory (default:
#                      ${TMPDIR:-/tmp}/run-gate-slots.$UID), so a test can
#                      register "other live gates" without running any.
#   GATE_SELECT_BIN    overrides the selector --select-base calls (default:
#                      select-tests.zsh beside this script), so a test can hand
#                      the gate a canned selection.

emulate -L zsh
setopt nounset pipefail
# The suite runs as a background job (below); zsh's default BG_NICE would add
# its own +5 on top of the explicit `nice -n 10`.
setopt no_bg_nice
zmodload -F zsh/datetime p:EPOCHREALTIME

local self_dir="${0:A:h}"
local t_start=$EPOCHREALTIME

die_usage() { print -u2 -- "run-gate: $1"; exit 2 }

local tests_dir="tests" tap_out="" select_base="" files_from=""
while [[ $# -gt 0 ]]; do
  case "$1" in
  --tests-dir) (( $# >= 2 )) || die_usage "--tests-dir needs a value"; tests_dir="$2"; shift 2 ;;
  --tap-out)   { (( $# >= 2 )) && [[ -n "$2" ]]; } || die_usage "--tap-out needs a non-empty value"; tap_out="$2"; shift 2 ;;
  --select-base) { (( $# >= 2 )) && [[ -n "$2" && "$2" != -* ]]; } || die_usage "--select-base needs a ref"; select_base="$2"; shift 2 ;;
  --files-from) { (( $# >= 2 )) && [[ -n "$2" && "$2" != -* ]]; } || die_usage "--files-from needs a file"; files_from="$2"; shift 2 ;;
  -h|--help) awk 'NR==1{next} /^#/{sub(/^# ?/,""); print; next} {exit}' "$0"; exit 0 ;;
  *) die_usage "unknown argument: $1" ;;
  esac
done

local bats_bin="${GATE_BATS_BIN:-bats}"
command -v "$bats_bin" >/dev/null 2>&1 \
  || { print -u2 -- "run-gate: bats binary not found ('$bats_bin'). Install it (brew install bats-core)."; exit 127 }

[[ -d "$tests_dir" ]] || die_usage "tests dir not found: $tests_dir"

# --files-from (#3084): read and validate the list up front, before any slot or
# suite exists. Every failure is a usage error — a leg that silently ran the
# whole suite instead would hide a broken split behind a slow green.
local -a listed_files=()
if [[ -n "$files_from" ]]; then
  [[ -z "$select_base" ]] || die_usage "--files-from and --select-base are mutually exclusive"
  [[ -f "$files_from" && -r "$files_from" ]] || die_usage "--files-from list not readable: $files_from"
  local lf
  for lf in "${(@f)$(<"$files_from")}"; do
    [[ -n "${lf//[[:space:]]/}" ]] || continue
    [[ -f "$lf" ]] || die_usage "--files-from lists a path that is not a file: $lf"
    listed_files+=("$lf")
  done
  (( ${#listed_files} )) || die_usage "--files-from lists no files: $files_from"
fi

# --- cleanup: our slot, the rc file, and the suite on a signal ---------------
# Set BEFORE the slot exists, so no window leaves a slot behind. zsh defers a
# trap until a FOREGROUND child exits, so the suite runs as a background job the
# script `wait`s on (below) — that is what lets a signal act immediately.
local slot="" slot_tmp="" rc_file="" junit_dir="" solo_tap=""
cleanup() {
  local f; for f in "$slot" "$slot_tmp" "$rc_file" "$solo_tap"; do [[ -n "$f" ]] && rm -f -- "$f" 2>/dev/null; done
  [[ -n "$junit_dir" ]] && rm -rf -- "$junit_dir" 2>/dev/null
  return 0
}
# TERM every descendant, collected in full BEFORE any is signalled: a killed
# parent's children re-parent away and could no longer be found. Always TERM,
# whatever the gate received — a background job starts with SIGINT ignored, so
# forwarding an INT would leave the suite running.
signal_suite() {
  local -a queue=($$) tree=()
  local p c
  while (( ${#queue} )); do
    p=${queue[1]}; shift queue
    for c in ${(f)"$(pgrep -P "$p" 2>/dev/null)"}; do
      [[ "$c" == <-> ]] && { tree+=($c); queue+=($c) }
    done
  done
  (( ${#tree} )) && kill -TERM -- "${tree[@]}" 2>/dev/null
}
on_signal() { trap - EXIT; signal_suite; cleanup; exit "$1" }
trap 'cleanup' EXIT
trap 'on_signal 143' TERM
trap 'on_signal 130' INT
trap 'on_signal 129' HUP

# --- job count: this gate's share of the cores, floor 1, no knob -------------
local cpus="${GATE_NPROC:-$(getconf _NPROCESSORS_ONLN 2>/dev/null || echo 1)}"
[[ "$cpus" == <-> ]] || cpus=1     # non-numeric -> 1
(( cpus < 1 )) && cpus=1

# A process's start time — the half of a slot's identity that survives PID reuse.
# UTC, so gates with different TZ settings print one process's start identically.
start_time() { TZ=UTC LC_ALL=C ps -o lstart= -p "$1" 2>/dev/null }

# Register first, then count: two gates starting together each see the other.
# The slot is written under a name the <-> glob never matches and renamed into
# place, so no gate ever reads it half-written (empty) and prunes it as an orphan.
local slots_dir="${GATE_SLOTS_DIR:-${TMPDIR:-/tmp}/run-gate-slots.$UID}"
local others=0 me_start entry
me_start="$(start_time $$)"
slot_tmp="$slots_dir/.$$"
if [[ -n "$me_start" ]] && mkdir -p -m 700 -- "$slots_dir" 2>/dev/null \
   && print -r -- "$me_start" 2>/dev/null >| "$slot_tmp" \
   && slot="$slots_dir/$$" && mv -f -- "$slot_tmp" "$slot" 2>/dev/null; then
  for entry in "$slots_dir"/<->(N); do
    [[ "${entry:t}" == "$$" ]] && continue
    if [[ -n "$(start_time "${entry:t}")" && "$(start_time "${entry:t}")" == "$(<"$entry")" ]]; then
      (( others++ ))
    else
      rm -f -- "$entry"    # orphan: its gate is gone (or its PID was reused)
    fi
  done
else
  print -u2 -- "run-gate: slot registry unusable ('$slots_dir') — taking all ${cpus} cores, unshared (#1798)"
fi
local jobs=$(( cpus / (others + 1) ))
(( jobs < 1 )) && jobs=1
(( others > 0 )) && print -u2 -- "run-gate: ${others} other live gate(s) — sharing ${cpus} cores, jobs=${jobs} (#1798)"

# --- parallel? decide the mode -----------------------------------------------
# GNU-ness probe, not a bare `command -v`: a non-GNU `parallel` (moreutils)
# exists on PATH but breaks `bats --jobs`, so it must NOT count as present.
local parallel_bin="${GATE_PARALLEL_BIN:-parallel}"
local have_parallel=0
if command -v "$parallel_bin" >/dev/null 2>&1 \
   && "$parallel_bin" --version </dev/null 2>/dev/null | grep -i 'GNU parallel' >/dev/null; then
  have_parallel=1
fi

# Mode matrix, decided cores-first so a 1-core host is plain `sequential` (the
# optimum — nothing to parallelise) and NEVER the loud `sequential-degraded`
# nag: only a MULTI-core host with no GNU parallel is genuinely degraded. A share
# of one job on a multi-core host with GNU parallel is plain `sequential` too.
local mode bats_args=()
if (( cpus <= 1 )); then
  mode="sequential"
elif (( ! have_parallel )); then
  # multi-core but GNU parallel absent: run sequentially, at identical rigor,
  # but LOUDLY — this is the only case the calling skill relays to the user.
  mode="sequential-degraded"
  print -u2 -- "############################################################"
  print -u2 -- "DEGRADED: GNU parallel not found — running the full bats suite"
  print -u2 -- "SEQUENTIALLY. Expect a multiple-times-longer gate (roughly"
  print -u2 -- "${cpus}x slower on this ${cpus}-core machine). Rigor is UNCHANGED"
  print -u2 -- "— the whole suite still runs. Fix: brew install parallel"
  print -u2 -- "############################################################"
elif (( jobs > 1 )); then
  mode="parallel"
  bats_args=(--jobs "$jobs")
else
  mode="sequential"
fi

# --- working-tree identity for gate attestation (#981) -----------------------
# Captured BEFORE the run — the tree being gated. The suite is read-only, so the
# identity is stable across the run; empty outside a git repo / when git-tree-id
# can't compute one (the caller then simply gets no attestation to pass, so the
# loop falls back to running its own gate — fail-closed). Never fatal to the gate.
# Degradation is allowed, silence is not: if the helper is missing/non-exec the
# optimization is permanently dead, so say so once (on stderr) rather than
# emitting a silent empty tree forever.
local tree=""
if [[ -x "${self_dir}/git-tree-id.zsh" ]]; then
  tree="$("${self_dir}/git-tree-id.zsh" . 2>/dev/null)" || tree=""
else
  print -u2 -- "run-gate: git-tree-id.zsh not found/executable next to run-gate — gate attestation unavailable (#981)"
fi

# --- what to run: the whole --tests-dir, or a selection (#1973) ---------------
# Only --select-base and --files-from narrow the run. --files-from was
# validated above, so it always runs exactly its list (#3084). Every way the
# selection can fail — the selector missing, erroring, printing something
# unreadable, or choosing the whole suite itself — is an ordinary FULL run (the
# fail-safe direction), and it reports "scope":"full" with a bare tree, because
# the whole suite is what ran.
#
# A --files-from list that holds the whole suite is a full run (#3729): the
# shell resolve profile gates a nested suite as --files-from <every bats file>
# --tests-dir ., and reporting that "selected" would make build-dossier refuse
# every converged run. "The whole suite" is every *.bats file under --tests-dir
# in git's view — tracked files plus untracked files git does not ignore, less
# deleted paths, regular files only (a symlink is not one), so a submodule's
# contents and ignored directories never count — and it must be non-empty.
# Every way the comparison can fail (no git work tree, a --tests-dir git cannot
# list) keeps the run "selected": a subset is never reported as full.
list_is_whole_suite() {
  local out p
  local -a suite=()
  local -A listed=()
  out="$(git ls-files -z --cached --others --exclude-standard -- ":(literal)$tests_dir" 2>/dev/null)" \
    || return 1
  for p in "${(@0)out}"; do
    [[ -n "$p" && "$p" == *.bats && -f "$p" && ! -L "$p" ]] && suite+=("$p")
  done
  (( ${#suite} )) || return 1
  for p in "${listed_files[@]}"; do listed[${p:a}]=1; done
  for p in "${suite[@]}"; do
    (( ${+listed[${p:a}]} )) || return 1
  done
  return 0
}

local scope="full"
local -a targets=("$tests_dir")
if (( ${#listed_files} )); then
  targets=( "${listed_files[@]}" )
  if list_is_whole_suite; then
    print -u2 -- "run-gate: running the ${#listed_files} bats file(s) --files-from lists — the whole suite under ${tests_dir}, a full run (#3729)"
  else
    scope="selected"
    print -u2 -- "run-gate: running the ${#listed_files} bats file(s) --files-from lists (#3084)"
  fi
elif [[ -n "$select_base" ]]; then
  local select_bin="${GATE_SELECT_BIN:-${self_dir}/select-tests.zsh}" sel="" sel_kind=""
  local -a sel_files=()
  if sel="$("$select_bin" --repo . --tests-dir "$tests_dir" --base "$select_base" 2>/dev/null)" \
     && sel_kind="$(print -r -- "$sel" | jq -r '.selection' 2>/dev/null)"; then
    if [[ "$sel_kind" == "selected" ]]; then
      sel_files=( ${(f)"$(print -r -- "$sel" | jq -r '.files[]' 2>/dev/null)"} )
      if (( ${#sel_files} )); then
        scope="selected"; targets=( "${sel_files[@]}" )
        print -u2 -- "run-gate: selected ${#sel_files} bats file(s) for the diff against ${select_base} (#1973)"
      else
        print -u2 -- "run-gate: the selector chose no files — running the full suite (#1973)"
      fi
    else
      print -u2 -- "run-gate: the selector chose the full suite ($(print -r -- "$sel" | jq -r '.reason // "no reason"' 2>/dev/null)) (#1973)"
    fi
  else
    print -u2 -- "run-gate: test selection failed ('$select_bin') — running the full suite (#1973)"
  fi
fi

# --- run the suite EXACTLY ONCE, tee TAP, keep bats' REAL exit ----------------
if [[ -z "$tap_out" ]]; then
  # NB: the X's MUST be trailing — BSD/macOS mktemp rejects a mid-string
  # template (e.g. run-gate.XXXXXX.tap), unlike GNU mktemp.
  tap_out="$(mktemp "${TMPDIR:-/tmp}/run-gate-tap.XXXXXX")" \
    || die_usage "could not create a TAP temp file"
else
  # --tap-out must be a REGULAR file. A device (e.g. /dev/null) is writable but
  # would swallow the TAP so the counts read 0 — misfiring the zero-tests guard
  # into a false RED on a green suite; a FIFO would block the open forever.
  [[ ! -e "$tap_out" || -f "$tap_out" ]] \
    || die_usage "--tap-out must be a regular file: $tap_out"
  # A missing/unwritable directory would otherwise make tee die and bats take
  # SIGPIPE (exit 141), misread as a red suite. Fail fast with the usage
  # taxonomy instead (2>/dev/null FIRST so a failed open is quiet).
  { : 2>/dev/null >| "$tap_out"; } || die_usage "cannot write --tap-out path: $tap_out"
fi

# TAP (bats stdout) is tee'd to the file AND mirrored to stderr so the user sees
# live progress, leaving OUR stdout clean for the single JSON summary. The suite
# is a background job so a signal's trap runs at once (see cleanup above); a
# background pipeline's `wait` status is tee's, so bats' REAL exit — never tee's
# — travels through $rc_file instead. A missing one (the subshell itself died)
# reads red, never green.
rc_file="$(mktemp "${TMPDIR:-/tmp}/run-gate-rc.XXXXXX")" \
  || die_usage "could not create an exit-code temp file"
# The start line (#2196): the epoch is the gate's own start (t_start), so a
# reader's now − epoch measures the same clock as the summary's wall_s.
print -u2 -- "run-gate: start epoch=${t_start%%.*} mode=${mode} scope=${scope} jobs=${jobs}"
# Per-file timings (#1973) come from bats' JUnit report, one <testsuite> per
# file. A report that cannot be set up costs the timings, never the run.
junit_dir="$(mktemp -d "${TMPDIR:-/tmp}/run-gate-junit.XXXXXX" 2>/dev/null)" || junit_dir=""
[[ -n "$junit_dir" ]] && bats_args+=(--report-formatter junit --output "$junit_dir")
{ nice -n 10 "$bats_bin" "${bats_args[@]}" "${targets[@]}"; print -r -- $? >| "$rc_file" } \
  | tee "$tap_out" >&2 &
wait
local rc="$(<"$rc_file")"
[[ "$rc" == <-> ]] || rc=1

# --- counts from the TAP (single source, no second run) ----------------------
# `grep -c` already prints 0 (and exits 1) when nothing matches; a `|| echo 0`
# would print a SECOND 0. No errexit is set, so the exit-1 is harmless here.
local ok not_ok total
ok=$(grep -c '^ok ' "$tap_out" 2>/dev/null); ok=${ok:-0}
not_ok=$(grep -c '^not ok ' "$tap_out" 2>/dev/null); not_ok=${not_ok:-0}
total=$(( ok + not_ok ))

# --- solo re-run of the failing files, once (#2962) ---------------------------
# Only a parallel run that finished red with attributable `not ok` lines, in at
# most 5 files, that no signal cut short and whose TAP plan equals `total` (a
# shortfall is a failure no re-run can explain). Each `not ok` must be followed
# by bats' `in test file <path>, line N` comment; one that names no existing
# file leaves the failure unattributable, so nothing is re-run (fail closed).
local -a flaky=()
local -i max_rerun_files=5
local plan
plan=$(grep -m1 -E '^1\.\.[0-9]+' "$tap_out" 2>/dev/null); plan=${${plan#1..}%%[^0-9]*}
if [[ "$mode" == "parallel" && -n "$plan" ]] \
   && (( rc != 0 && rc <= 128 && not_ok > 0 && plan == total )); then
  local -a fail_files=()
  local tline pending=0 unattributed=0
  while IFS= read -r tline; do
    if [[ "$tline" == "not ok "* || "$tline" == "ok "* ]]; then
      (( pending )) && unattributed=1
      pending=0
      [[ "$tline" == "not ok "* ]] && pending=1
    elif (( pending )) && [[ "$tline" =~ 'in test file (.+), line [0-9]+' ]]; then
      if [[ -f "$match[1]" ]]; then
        (( ${fail_files[(Ie)$match[1]]} )) || fail_files+=("$match[1]")
      else
        unattributed=1
      fi
      pending=0
    fi
  done < "$tap_out"
  (( pending )) && unattributed=1
  if (( unattributed )); then
    print -u2 -- "run-gate: a failing test names no bats file — no solo re-run (#2962)"
  elif (( ${#fail_files} > max_rerun_files )); then
    print -u2 -- "run-gate: ${#fail_files} files failed (> ${max_rerun_files}) — no solo re-run (#2962)"
  elif (( ${#fail_files} )) \
       && ! solo_tap="$(mktemp "${TMPDIR:-/tmp}/run-gate-solo.XXXXXX" 2>/dev/null)"; then
    solo_tap=""   # never fatal: the run stays red, as without the re-run
    print -u2 -- "run-gate: could not create a solo re-run temp file — no solo re-run (#2962)"
  elif (( ${#fail_files} )); then
    local f solo_rc solo_not_ok rerun_not_ok=0 rerun_rc=0
    for f in "${fail_files[@]}"; do
      print -u2 -- "run-gate: solo re-run of ${f} (#2962)"
      : >| "$solo_tap"; : >| "$rc_file"
      { nice -n 10 "$bats_bin" "$f"; print -r -- $? >| "$rc_file" } \
        | tee "$solo_tap" | sed 's/^/run-gate solo: /' >&2 &
      wait
      solo_rc="$(<"$rc_file")"
      [[ "$solo_rc" == <-> ]] || solo_rc=1
      solo_not_ok=$(grep -c '^not ok ' "$solo_tap" 2>/dev/null); solo_not_ok=${solo_not_ok:-0}
      if (( solo_rc != 0 )); then
        (( rerun_rc == 0 )) && rerun_rc=$solo_rc
        (( solo_not_ok == 0 )) && solo_not_ok=1   # a red re-run is never 0 failures
        (( rerun_not_ok += solo_not_ok ))
      fi
    done
    if (( rerun_rc == 0 )); then
      flaky=("${fail_files[@]}")
      rc=0; not_ok=0; ok=$total
      print -u2 -- "run-gate: flaky under load (passed on solo re-run): ${(j:, :)flaky}"
    else
      rc=$rerun_rc; not_ok=$rerun_not_ok; ok=$(( total - not_ok ))
      (( ok < 0 )) && ok=0
    fi
  fi
fi

# A gate that ran ZERO tests must never read green — an empty or wrong
# --tests-dir is a red gate, not a pass (the elevated false-green class this
# helper exists to prevent). Force a non-zero exit and say why, loudly.
if (( total == 0 && rc == 0 )); then
  print -u2 -- "run-gate: ERROR — 0 tests ran under '${tests_dir}'; refusing to report green (forcing exit 1)."
  rc=1
fi

# Measured once, here, so the count line and the stdout summary carry the same
# wall_s (#2196).
local wall_s
wall_s=$(LC_ALL=C printf '%.3f' $(( EPOCHREALTIME - t_start )))
print -u2 -- "run-gate: mode=${mode} jobs=${jobs} ok=${ok} not_ok=${not_ok} total=${total} exit=${rc} wall_s=${wall_s}"

# --- machine-readable summary on stdout --------------------------------------
# Escape the tap path (the only free-form field) so a quote/backslash/control
# char in a caller-supplied --tap-out can't produce invalid JSON on the machine
# channel. Order matters: backslash first, then the others.
local tap_json="${tap_out//\\/\\\\}"
tap_json="${tap_json//\"/\\\"}"
tap_json="${tap_json//$'\n'/\\n}"
tap_json="${tap_json//$'\t'/\\t}"
# The attestation is a GREEN-run identity: a RED run (incl. the zero-tests guard
# above forcing rc=1) must be UNATTESTABLE, so no caller — however careless —
# can pass a red run's tree and skip the suite on a tree that was never proven
# green (the #974 "silence is not evidence" rule, enforced at the source rather
# than trusting SKILL.md prose). And a shape guard keeps a stray non-hex value
# (a stub / future edit) from corrupting the machine-readable summary — `tree`
# is either 40 hex chars or the empty string.
[[ "$rc" -eq 0 ]] || tree=""
# 40 hex (SHA-1) or 64 hex (SHA-256 repos) — else blank it, so a stray value
# never corrupts the JSON summary. Exact-match by the loop is length-agnostic.
[[ "$tree" =~ '^([0-9a-f]{40}|[0-9a-f]{64})$' ]] || tree=""
# A selected run's identity carries the prefix the loop keys the scope rule on
# (#1973): the loop accepts it only into a delta round.
[[ -n "$tree" && "$scope" == "selected" ]] && tree="selected:$tree"

# Per-file timings from the JUnit report: `<testsuite name="x.bats" … time="T"`.
# bats names a suite by the file's basename, so it is re-joined to the
# directory it ran from. A missing or unreadable report leaves `files` empty.
local files_json="" line fname ftime fdir
typeset -A dir_of=()
local tgt
for tgt in "${targets[@]}"; do
  if [[ -d "$tgt" ]]; then
    for fname in "$tgt"/*.bats(N:t); do dir_of[$fname]="${tgt%/}"; done
  else
    dir_of[${tgt:t}]="${tgt:h}"
  fi
done
if [[ -n "$junit_dir" && -r "$junit_dir/report.xml" ]]; then
  for line in ${(f)"$(grep -o '<testsuite [^>]*>' "$junit_dir/report.xml" 2>/dev/null)"}; do
    [[ "$line" =~ 'name="([^"]*)"' ]] || continue; fname="$match[1]"
    [[ "$line" =~ 'time="([0-9]*\.?[0-9]+)"' ]] || continue
    ftime=$(LC_ALL=C printf '%.3f' "$match[1]")
    fdir="${dir_of[$fname]:-$tests_dir}"
    fname="${fdir%/}/$fname"
    fname="${fname//\\/\\\\}"; fname="${fname//\"/\\\"}"
    files_json+="${files_json:+,}{\"file\":\"${fname}\",\"wall_s\":${ftime}}"
  done
fi
# `flaky` (#2962): always present, `[]` when nothing passed on a solo re-run.
local flaky_json="" fl
for fl in "${flaky[@]}"; do
  fl="${fl//\\/\\\\}"; fl="${fl//\"/\\\"}"
  flaky_json+="${flaky_json:+,}\"${fl}\""
done
printf '{"mode":"%s","jobs":%d,"scope":"%s","ok":%d,"not_ok":%d,"total":%d,"exit":%d,"wall_s":%s,"tap":"%s","tree":"%s","files":[%s],"flaky":[%s]}\n' \
  "$mode" "$jobs" "$scope" "$ok" "$not_ok" "$total" "$rc" "$wall_s" "$tap_json" "$tree" "$files_json" "$flaky_json"

exit $rc
