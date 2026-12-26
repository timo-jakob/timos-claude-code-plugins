#!/usr/bin/env bats
#
# #3808 — the trusted-author rule is written out in more than one shipped
# script, and this pin holds the copies setup() names to one another.
#
# A comment counts only when its author is trusted. Each covered script below
# writes that rule out on its own, in the API shape it reads: REST
# (`author_association`, `user.login`, `user.type`) or GraphQL
# (`authorAssociation`, `author.login`, `author.__typename`). The copies cannot
# be compared as text, so the pin compares behaviour: it reads the jq rule out
# of each script as shipped, evaluates it against one matrix of comment
# authors written in that script's shape, and requires every script to give
# the same verdict for every author.
#
# The rule is never restated here. A covered script whose rule can no longer
# be found, or no longer evaluates, turns the pin red: never a skip, never a
# pass. `development/scripts/product/groom-facts.zsh` is a registered shared
# copy of the product script (.claude-plugin/shared-copies.json), kept
# identical by tests/shared-copies-sweep.bats, so it has no case of its own.
#
# Not covered: development/skills/refine-issue/scripts/follow-up-auto-refine.zsh
# ships the same association set, and its bot leg is a different shape on
# purpose (the [bot] login only, the owner read from the comment's url). A
# change to who is trusted is made there by hand: this pin does not read it.

bats_require_minimum_version 1.5.0

load assertions

setup() {
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  GF="$REPO_ROOT/product/scripts/groom-facts.zsh"
  AGR="$REPO_ROOT/product/scripts/apply-groom-report.zsh"
  GE="$REPO_ROOT/product/scripts/groom-evidence.zsh"
  RS="$REPO_ROOT/development/skills/resolve-issue/scripts/readiness-stamp.zsh"
  OWNER="Northwind-Labs"
}

# The comment authors, in a neutral shape that each script's own shape is
# derived from, so every script sees the same authors. A null association is
# left out of the derived object, as GitHub leaves it out.
authors() {
  printf '%s\n' '[
    {"association": "OWNER",        "login": "northwind-admin",                   "type": "User"},
    {"association": "MEMBER",       "login": "priya-raman",                       "type": "User"},
    {"association": "COLLABORATOR", "login": "jonas-weber",                       "type": "User"},
    {"association": "CONTRIBUTOR",  "login": "first-time-fixer",                  "type": "User"},
    {"association": null,           "login": "drive-by-reader",                   "type": "User"},
    {"association": "NONE",         "login": "claude-maintenance-northwind-labs[bot]", "type": "Bot"},
    {"association": "NONE",         "login": "claude-maintenance-northwind-labs-eu[bot]", "type": "Bot"},
    {"association": "NONE",         "login": "dependabot[bot]",                   "type": "Bot"},
    {"association": "NONE",         "login": "claude-maintenance-northwind-labs", "type": "User"}
  ]'
}

rest_authors() {
  authors | jq -c '[.[] | {user: {login, type}}
    + (if .association == null then {} else {author_association: .association} end)]'
}

graphql_authors() {
  authors | jq -c '[.[] | {author: {login, __typename: .type}}
    + (if .association == null then {} else {authorAssociation: .association} end)]'
}

# extract <file> <anchor> <def|expr> — print the jq text the script ships,
# starting at <anchor>, which must occur exactly once in <file>. `def` takes
# the definition through its closing `;`; `expr` takes the parenthesised
# expression that follows the anchor. Double-quoted jq strings are skipped so
# a paren or `;` inside one never ends the scan. Exits non-zero, naming the
# file, when the anchor is missing, repeated, or never closes.
extract() {
  local file="$1" anchor="$2" mode="$3" rc=0 text
  text="$(awk -v a="$anchor" -v mode="$mode" '
    { text = text $0 "\n" }
    END {
      i = index(text, a)
      if (i == 0) exit 3
      rest = substr(text, i + length(a))
      if (index(rest, a) > 0) exit 4
      out = (mode == "def") ? a : ""
      depth = 0; inq = 0; n = length(rest)
      for (k = 1; k <= n; k++) {
        c = substr(rest, k, 1); out = out c
        if (inq) {
          if (c == "\\") { k++; out = out substr(rest, k, 1) }
          else if (c == "\"") inq = 0
          continue
        }
        if (c == "\"") { inq = 1; continue }
        if (c == "(") depth++
        else if (c == ")") {
          depth--
          if (mode == "expr" && depth == 0) { print out; exit 0 }
        } else if (c == ";" && depth == 0 && mode == "def") { print out; exit 0 }
      }
      exit 5
    }' "$file")" || rc=$?
  case "$rc" in
    0) printf '%s\n' "$text" ;;
    3) echo "rule not found in $file: no '$anchor'" >&2; return 1 ;;
    4) echo "rule ambiguous in $file: '$anchor' occurs more than once" >&2; return 1 ;;
    *) echo "rule unterminated in $file after '$anchor'" >&2; return 1 ;;
  esac
}

# verdicts <kind> <file> — one true/false line per author, from the rule
# <file> ships. Exits non-zero, naming the file, when the rule cannot be
# found or evaluated, or yields anything but one boolean per author.
verdicts() {
  local kind="$1" file="$2" rule lc out want
  case "$kind" in
    rest)
      rule="$(extract "$file" 'def trusted($owner):' def)" || return 1
      out="$(rest_authors | jq -r --arg owner "$OWNER" "$rule"' .[] | trusted($owner)')" \
        || { echo "rule does not evaluate in $file" >&2; return 1; } ;;
    graphql-def)
      lc="$(extract "$file" 'def lc:' def)" || return 1
      rule="$(extract "$file" 'def trusted:' def)" || return 1
      out="$(graphql_authors | jq -r --arg repo "$OWNER/backlog" "$lc $rule"' .[] | trusted')" \
        || { echo "rule does not evaluate in $file" >&2; return 1; } ;;
    graphql-expr)
      rule="$(extract "$file" 'trusted: ' expr)" || return 1
      out="$(graphql_authors | jq -r --arg owner "$OWNER" ".[] | $rule")" \
        || { echo "rule does not evaluate in $file" >&2; return 1; } ;;
    *) echo "unknown kind: $kind" >&2; return 2 ;;
  esac
  want="$(authors | jq 'length')"
  if [ "$(printf '%s\n' "$out" | grep -cxE 'true|false')" != "$want" ] \
    || [ "$(printf '%s\n' "$out" | wc -l | tr -d ' ')" != "$want" ]; then
    echo "rule in $file gave no single boolean per author: $out" >&2
    return 1
  fi
  printf '%s\n' "$out"
}

# compare <groom-facts> <apply-groom-report> <groom-evidence> <readiness-stamp>
# — exit 0 only when all four rules give the same verdict for every author,
# and that verdict is not the same for every author (a matrix every rule
# trusts, or none does, proves nothing). Names each script that disagrees.
compare() {
  local gf agr ge rs bad=0
  gf="$(verdicts rest "$1")" || return 1
  agr="$(verdicts rest "$2")" || return 1
  ge="$(verdicts graphql-def "$3")" || return 1
  rs="$(verdicts graphql-expr "$4")" || return 1
  [ "$agr" = "$gf" ] || { echo "disagrees with $1: $2" >&2; bad=1; }
  [ "$ge" = "$gf" ] || { echo "disagrees with $1: $3" >&2; bad=1; }
  [ "$rs" = "$gf" ] || { echo "disagrees with $1: $4" >&2; bad=1; }
  [ "$bad" -eq 0 ] || return 1
  [ "$(printf '%s\n' "$gf" | sort -u | wc -l | tr -d ' ')" = 2 ] \
    || { echo "every author got the same verdict: the matrix proves nothing" >&2; return 1; }
}

# mutate <file> <sed-script> — a copy of <file> with the edit applied, under
# BATS_TEST_TMPDIR; fails when the edit changed nothing, so a case built on
# it can never go inert.
mutate() {
  local copy
  copy="$BATS_TEST_TMPDIR/$(basename "$1")"
  sed "$2" "$1" > "$copy"
  if cmp -s "$1" "$copy"; then
    echo "mutation changed nothing in $1" >&2
    return 1
  fi
  printf '%s\n' "$copy"
}

@test "the author matrix holds every author kind the pin needs" {
  run authors
  [ "$status" -eq 0 ]
  jq -e --arg owner "$OWNER" '
    any(.[]; .association == "OWNER")
    and any(.[]; .association == "MEMBER")
    and any(.[]; .association == "COLLABORATOR")
    and any(.[]; .association != null and (.association | IN("OWNER", "MEMBER", "COLLABORATOR") | not))
    and any(.[]; .association == null)
    and any(.[]; .type == "Bot" and .login == "claude-maintenance-" + ($owner | ascii_downcase) + "[bot]")
    and any(.[]; .type == "Bot" and (.login | startswith("claude-maintenance-" + ($owner | ascii_downcase)))
      and .login != "claude-maintenance-" + ($owner | ascii_downcase) + "[bot]")
    and any(.[]; .type == "Bot" and (.login | startswith("claude-maintenance-") | not))
    and any(.[]; .type == "User" and .login == "claude-maintenance-" + ($owner | ascii_downcase))' <<< "$output" >/dev/null
}

@test "the four shipped scripts give the same verdict for every comment author" {
  run --separate-stderr compare "$GF" "$AGR" "$GE" "$RS"
  [ "$status" -eq 0 ] || { echo "$stderr"; false; }
}

@test "each shipped rule is read from its script and evaluates to one boolean per author" {
  run --separate-stderr verdicts rest "$GF"
  [ "$status" -eq 0 ] || { echo "$stderr"; false; }
  run --separate-stderr verdicts rest "$AGR"
  [ "$status" -eq 0 ] || { echo "$stderr"; false; }
  run --separate-stderr verdicts graphql-def "$GE"
  [ "$status" -eq 0 ] || { echo "$stderr"; false; }
  run --separate-stderr verdicts graphql-expr "$RS"
  [ "$status" -eq 0 ] || { echo "$stderr"; false; }
}

@test "a changed trusted set in groom-facts.zsh alone turns the pin red" {
  copy="$(mutate "$GF" 's/"MEMBER", "COLLABORATOR"/"MEMBER"/')"
  run --separate-stderr compare "$copy" "$AGR" "$GE" "$RS"
  [ "$status" -ne 0 ]
  contains "$stderr" "disagrees with $copy"
}

@test "a changed trusted set in apply-groom-report.zsh alone turns the pin red" {
  copy="$(mutate "$AGR" 's/"MEMBER", "COLLABORATOR"/"MEMBER"/')"
  run --separate-stderr compare "$GF" "$copy" "$GE" "$RS"
  [ "$status" -ne 0 ]
  contains "$stderr" "disagrees with $GF: $copy"
}

@test "a changed trusted set in groom-evidence.zsh alone turns the pin red" {
  copy="$(mutate "$GE" 's/"MEMBER", "COLLABORATOR"/"MEMBER"/')"
  run --separate-stderr compare "$GF" "$AGR" "$copy" "$RS"
  [ "$status" -ne 0 ]
  contains "$stderr" "disagrees with $GF: $copy"
}

@test "a changed trusted set in readiness-stamp.zsh alone turns the pin red" {
  copy="$(mutate "$RS" 's/"MEMBER", "COLLABORATOR"/"MEMBER"/')"
  run --separate-stderr compare "$GF" "$AGR" "$GE" "$copy"
  [ "$status" -ne 0 ]
  contains "$stderr" "disagrees with $GF: $copy"
}

@test "groom-facts.zsh with its rule gone turns the pin red, never a pass" {
  copy="$(mutate "$GF" 's/def trusted(\$owner):/def gone($owner):/')"
  run --separate-stderr compare "$copy" "$AGR" "$GE" "$RS"
  [ "$status" -ne 0 ]
  contains "$stderr" "rule not found in $copy"
}

@test "apply-groom-report.zsh with its rule gone turns the pin red, never a pass" {
  copy="$(mutate "$AGR" 's/def trusted(\$owner):/def gone($owner):/')"
  run --separate-stderr compare "$GF" "$copy" "$GE" "$RS"
  [ "$status" -ne 0 ]
  contains "$stderr" "rule not found in $copy"
}

@test "groom-evidence.zsh with its rule gone turns the pin red, never a pass" {
  copy="$(mutate "$GE" 's/def trusted:/def gone:/')"
  run --separate-stderr compare "$GF" "$AGR" "$copy" "$RS"
  [ "$status" -ne 0 ]
  contains "$stderr" "rule not found in $copy"
}

@test "readiness-stamp.zsh with its rule gone turns the pin red, never a pass" {
  copy="$(mutate "$RS" 's/trusted: (/kept: (/')"
  run --separate-stderr compare "$GF" "$AGR" "$GE" "$copy"
  [ "$status" -ne 0 ]
  contains "$stderr" "rule not found in $copy"
}

@test "a rule that no longer evaluates turns the pin red, never a pass" {
  copy="$(mutate "$GE" 's/IN("OWNER", "MEMBER", "COLLABORATOR")/IN("OWNER", "MEMBER", "COLLABORATOR"/')"
  run --separate-stderr compare "$GF" "$AGR" "$copy" "$RS"
  [ "$status" -ne 0 ]
}
