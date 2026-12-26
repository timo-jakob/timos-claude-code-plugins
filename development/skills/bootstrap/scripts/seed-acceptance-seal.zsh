#!/usr/bin/env zsh
# seed-acceptance-seal.zsh — bootstrap's first acceptance-seal manifest (#3850).
#
# A repo has adopted quality when it carries tests/acceptance/SEALED.json
# (ARCHITECTURE.md, *Acceptance seal contract (`acceptance-seal/v1`)*). On a
# new repo's first bootstrap this script writes that first manifest, once
# bootstrap's last render into tests/acceptance/ has been copied into the repo:
# one entry per file bootstrap rendered there, named by --rendered, each with
# the SHA-256 of the file and `story` 0 (sealed by bootstrap), or
# `"files": {}` when it rendered none. From then on only the quality plugin's
# `acceptance-seal.zsh seal` writes the manifest.
#
# It refuses, and writes nothing, when the repo already carries the manifest or
# holds a file under tests/acceptance/ that bootstrap did not render: an
# existing repo adopts only through its adoption issue, never by a bootstrap
# run, so a manifest is never written where one exists and no file there is
# left unlisted. A file git ignores is not counted, as the seal's check does not
# count it.
#
# Usage:
#   seed-acceptance-seal.zsh --repo <dir> [--rendered <path>]…
#       <path> is relative to tests/acceptance/, one per file bootstrap
#       rendered there (e.g. `cli/test_smoke.py`).
#
# Exit codes:
#   0 — written; stdout `seed-acceptance-seal: seeded: <n> files`.
#   1 — refused, nothing written; one stderr line
#       `seed-acceptance-seal: refused: <reason>`.
#   2 — usage error (a missing, empty or unknown flag).
#   3 — runtime error: jq or a SHA-256 tool missing, --repo not a directory, a
#       --rendered path that is not a sealable path or not a regular file, a
#       file that cannot be hashed, a manifest that cannot be written.
# On every exit but 0 stdout is empty.

emulate -L zsh
set -uo pipefail
setopt extendedglob

me="seed-acceptance-seal"
tree="tests/acceptance"
manifest_name="SEALED.json"

usage() {
  print -u2 "usage: seed-acceptance-seal.zsh --repo <dir> [--rendered <path>]…"
  exit 2
}
die() { print -u2 -r -- "$me: $2"; exit "$1" }

repo=""
typeset -a rendered
while (( $# > 0 )); do
  case "$1" in
    --repo)     (( $# >= 2 )) && [[ -n "$2" ]] || usage; repo="$2"; shift 2 ;;
    --rendered) (( $# >= 2 )) && [[ -n "$2" ]] || usage; rendered+=("$2"); shift 2 ;;
    *) usage ;;
  esac
done
[[ -n "$repo" ]] || usage

command -v jq >/dev/null 2>&1 || die 3 "jq not found on PATH"
if command -v shasum >/dev/null 2>&1; then hasher=(shasum -a 256)
elif command -v sha256sum >/dev/null 2>&1; then hasher=(sha256sum)
else die 3 "no shasum/sha256sum on PATH"; fi
[[ -d "$repo" ]] || die 3 "not a directory: $repo"

root="$repo/$tree"
m="$root/$manifest_name"
[[ -e "$m" || -L "$m" ]] && die 1 "refused: $repo already carries $tree/$manifest_name"

# Every --rendered path is a sealable path and a regular file.
typeset -A named
for r in "${rendered[@]}"; do
  [[ "$r" == *[[:cntrl:]]* || "$r" == /* || "$r" == "$manifest_name" ]] && die 3 "not a sealable path: $r"
  for seg in "${(@s:/:)r}"; do
    [[ -z "$seg" || "$seg" == "." || "$seg" == ".." ]] && die 3 "not a sealable path: $r"
  done
  [[ -L "$root/$r" || ! -f "$root/$r" ]] && die 3 "not a regular file: $tree/$r"
  named[$r]=1
done

# Every other file under tests/acceptance/ is one bootstrap did not render,
# unless git ignores it.
typeset -a found cands ignored
[[ -d "$root" ]] && found=("$root"/**/*(DN^/))
for f in "${found[@]}"; do
  r="${f#$root/}"
  (( ${+named[$r]} )) || cands+=("$tree/$r")
done
if (( ${#cands} > 0 )) && git -C "$repo" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  ignored=("${(@0)$(print -rN -- "${cands[@]}" | git -C "$repo" check-ignore -z --stdin 2>/dev/null)}")
  typeset -A skip
  for f in "${ignored[@]}"; do [[ -n "$f" ]] && skip[$f]=1; done
  typeset -a left
  for f in "${cands[@]}"; do (( ${+skip[$f]} )) || left+=("$f"); done
  cands=("${left[@]}")
fi
(( ${#cands} == 0 )) || die 1 "refused: $repo already holds a file bootstrap did not render: ${cands[1]}"

typeset -a pairs
for r in "${(@ko)named}"; do
  h="$("${hasher[@]}" < "$root/$r" 2>/dev/null)" || die 3 "cannot hash: $tree/$r"
  h="${h%% *}"
  [[ "$h" == [0-9a-f](#c64) ]] || die 3 "cannot hash: $tree/$r"
  pairs+=("$r" "$h")
done

mkdir -p -- "$root" 2>/dev/null || die 3 "cannot write: $m"
tmp="$(mktemp "$root/.SEALED.XXXXXX" 2>/dev/null)" || die 3 "cannot write: $m"
# No pair prints nothing: `print -rN` with no argument would still print a NUL.
if ! { (( ${#pairs} == 0 )) || print -rN -- "${pairs[@]}" } | jq -Rs '
    (split("\u0000") | .[:-1]) as $a
    | {schema: "acceptance-seal/v1",
       files: ([range(0; $a | length; 2) as $i | {key: $a[$i], value: {sha256: $a[$i + 1], story: 0}}]
               | sort_by(.key) | from_entries)}' > "$tmp" 2>/dev/null; then
  rm -f -- "$tmp"
  die 3 "could not build the manifest"
fi
chmod 644 "$tmp" 2>/dev/null || { rm -f -- "$tmp"; die 3 "cannot write: $m" }
mv -f -- "$tmp" "$m" || { rm -f -- "$tmp"; die 3 "cannot write: $m" }
print -r -- "$me: seeded: $(( ${#pairs} / 2 )) files"
