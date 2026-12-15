#!/usr/bin/env bats
#
# /product:capture-idea (#3620, epic #3196): park an idea in one line.
# capture-idea.zsh files one `type:idea` issue from the text as given — its
# first sentence as the title, the text verbatim under `## Idea` as the body —
# and asks, gates and validates nothing. A stub `gh` records every call, so no
# test reaches GitHub.

bats_require_minimum_version 1.5.0

load assertions

setup() {
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  SCRIPT="$REPO_ROOT/product/skills/capture-idea/scripts/capture-idea.zsh"
  SKILL="$REPO_ROOT/product/skills/capture-idea/SKILL.md"
  LABELS_SCRIPT="$REPO_ROOT/development/skills/bootstrap/scripts/ensure-type-labels.zsh"
  GH_DIR="$BATS_TEST_TMPDIR/gh"
  mkdir -p "$GH_DIR"
  export GH_DIR
  stub_gh
  stub_sync 0
}

# sync-board.zsh: PRODUCT_SYNC_BOARD names a stub that logs its argv to
# $GH_DIR/sync, prints the real sync's stdout line, writes $SYNC_ERR to stderr
# and exits <exit> (#3621).
stub_sync() {
  printf '#!/bin/sh\necho "$@" >> "$GH_DIR/sync"\necho "#42 To analyse"\n[ -z "${SYNC_ERR:-}" ] || printf "%%s\\n" "$SYNC_ERR" >&2\nexit %s\n' "$1" \
    > "$BATS_TEST_TMPDIR/sync-board.zsh"
  export PRODUCT_SYNC_BOARD="$BATS_TEST_TMPDIR/sync-board.zsh"
}

# gh: each call's argv goes to $GH_DIR/call-<n>, one argument a line, and its
# first two words to $GH_DIR/log. `issue create` saves its stdin to
# $GH_DIR/body and prints a URL. GH_FAIL=view|list|label|issue fails that call;
# GH_FAIL=exists makes the label create report that the label already exists.
# GH_LABELS holds the names `label list` prints, none by default. GH_ISSUE_WARN=1
# makes `issue create` write a line to stderr before the URL.
stub_gh() {
  local bin="$BATS_TEST_TMPDIR/bin"
  mkdir -p "$bin"
  cat > "$bin/gh" <<'EOF'
#!/bin/sh
n=$(( $(ls "$GH_DIR" | grep -c '^call-') + 1 ))
printf '%s\n' "$@" > "$GH_DIR/call-$n"
printf '%s %s\n' "$1" "$2" >> "$GH_DIR/log"
case "$1 $2" in
  "repo view")
    [ "${GH_FAIL:-}" != view ] || { echo "not a git repository" >&2; exit 1; }
    echo "acme/here" ;;
  "label list")
    [ "${GH_FAIL:-}" != list ] || { echo "HTTP 404: Not Found" >&2; exit 1; }
    [ -z "${GH_LABELS:-}" ] || printf '%s\n' "$GH_LABELS" ;;
  "label create")
    [ "${GH_FAIL:-}" != label ] || { echo "HTTP 403: Resource not accessible" >&2; exit 1; }
    [ "${GH_FAIL:-}" != exists ] || { echo "label with name \"$3\" already exists; use \`--force\` to update its color and description" >&2; exit 1; }
    ;;
  "issue create")
    cat > "$GH_DIR/body"
    [ "${GH_FAIL:-}" != issue ] || { echo "HTTP 422: Validation Failed" >&2; exit 1; }
    [ -z "${GH_ISSUE_WARN:-}" ] || echo "warning: a newer gh is available" >&2
    echo "https://github.com/acme/widgets/issues/42" ;;
  *) exit 1 ;;
esac
EOF
  chmod +x "$bin/gh"
  export PATH="$bin:$PATH"
}

# The argv of the call whose first two words are $1 $2, one argument a line.
call_of() {
  local f
  for f in "$GH_DIR"/call-*; do
    [ -e "$f" ] || continue
    if [ "$(sed -n 1p "$f") $(sed -n 2p "$f")" = "$1 $2" ]; then
      cat "$f"
      return 0
    fi
  done
  return 1
}

# The value of the issue create's --title=<value> argument.
title_of_issue() {
  call_of issue create | sed -n 's/^--title=//p'
}

issue_count() {
  grep -c '^issue create$' "$GH_DIR/log" 2>/dev/null || true
}

# --- AC1: the issue it files ---------------------------------------------------

@test "happy path: first sentence as title, text verbatim under ## Idea, type:idea only, URL printed, exit 0 (#3620)" {
  run "$SCRIPT" --repo acme/widgets --text 'Let teams export the board as CSV. Finance asked twice.'
  [ "$status" -eq 0 ]
  [ "$output" = 'https://github.com/acme/widgets/issues/42' ]
  [ "$(title_of_issue)" = 'Let teams export the board as CSV.' ]
  [ "$(cat "$GH_DIR/body")" = "$(printf '## Idea\n\nLet teams export the board as CSV. Finance asked twice.')" ]
  run call_of issue create
  [ "$output" = "$(printf '%s\n' issue create --repo acme/widgets '--title=Let teams export the board as CSV.' --body-file - --label type:idea)" ]
  [ "$(issue_count)" -eq 1 ]
}

@test "the label is created with --repo, colour and description and never --force (#3620)" {
  run "$SCRIPT" --repo acme/widgets --text 'An idea.'
  [ "$status" -eq 0 ]
  run call_of label list
  [ "$output" = "$(printf '%s\n' label list --repo acme/widgets --limit 1000 --json name --jq '.[].name')" ]
  run call_of label create
  [ "$output" = "$(printf '%s\n' label create type:idea --repo acme/widgets --color fbca04 --description 'A thought, not yet analysed; invisible to the roadmap until promoted')" ]
  # no code line passes --force or edits a label; the header comment may name them
  run grep -nE -e '^[^#]*(--force|label edit)' "$SCRIPT"
  [ "$status" -eq 1 ]
}

@test "a type:idea label that already exists is left alone and the issue is still filed, exit 0 (#3620)" {
  GH_FAIL=exists run "$SCRIPT" --repo acme/widgets --text 'An idea.'
  [ "$status" -eq 0 ]
  [ "$output" = 'https://github.com/acme/widgets/issues/42' ]
  [ "$(issue_count)" -eq 1 ]
}

@test "a listed type:idea label, in any case, is never created again, so a caller who cannot create labels still files (#3620)" {
  GH_LABELS="$(printf 'bug\nType:Idea')" GH_FAIL=label run "$SCRIPT" --repo acme/widgets --text 'An idea.'
  [ "$status" -eq 0 ]
  [ "$output" = 'https://github.com/acme/widgets/issues/42' ]
  [ "$(tr '\n' ',' < "$GH_DIR/log")" = 'label list,issue create,' ]
}

@test "a type:idea label listed alone is never created again (#3620)" {
  GH_LABELS='type:idea' GH_FAIL=label run "$SCRIPT" --repo acme/widgets --text 'An idea.'
  [ "$status" -eq 0 ]
  [ "$(tr '\n' ',' < "$GH_DIR/log")" = 'label list,issue create,' ]
}

@test "a label whose name only contains type:idea does not count as the label (#3620)" {
  GH_LABELS="$(printf 'old-type:idea\ntype:idea-old')" run "$SCRIPT" --repo acme/widgets --text 'An idea.'
  [ "$status" -eq 0 ]
  [ "$(tr '\n' ',' < "$GH_DIR/log")" = 'label list,label create,issue create,' ]
}

@test "only the URL is printed when gh issue create also writes to stderr (#3620)" {
  GH_ISSUE_WARN=1 run "$SCRIPT" --repo acme/widgets --text 'An idea.'
  [ "$status" -eq 0 ]
  [ "$output" = 'https://github.com/acme/widgets/issues/42' ]
}

@test "a text naming a persona id is filed verbatim and not validated (#3620)" {
  local text='persona:ops-oncall wants a quiet-hours switch. No idea if P-07 exists.'
  run "$SCRIPT" --repo acme/widgets --text "$text"
  [ "$status" -eq 0 ]
  [ "$(cat "$GH_DIR/body")" = "$(printf '## Idea\n\n%s' "$text")" ]
  [ "$(cut -d' ' -f1-2 "$GH_DIR/log" | tr '\n' ',')" = 'label list,label create,issue create,' ]
}

@test "a text with no criteria, surface or persona is still filed (#3620)" {
  run "$SCRIPT" --repo acme/widgets --text 'maybe something with dark mode'
  [ "$status" -eq 0 ]
  [ "$(title_of_issue)" = 'maybe something with dark mode' ]
  [ "$(cat "$GH_DIR/body")" = "$(printf '## Idea\n\nmaybe something with dark mode')" ]
}

@test "a first sentence longer than 72 characters is cut to 71 plus an ellipsis (#3620)" {
  local long='Give every repository a nightly digest of what changed, who changed it and why it matters. Later.'
  run "$SCRIPT" --repo acme/widgets --text "$long"
  [ "$status" -eq 0 ]
  local t
  t="$(title_of_issue)"
  # the 71st character is a space, dropped before the ellipsis
  [ "$t" = 'Give every repository a nightly digest of what changed, who changed it…' ]
  [ "$(cat "$GH_DIR/body")" = "$(printf '## Idea\n\n%s' "$long")" ]
}

@test "a title of exactly 72 characters is kept whole (#3620)" {
  local t72
  t72="$(printf 'a%.0s' $(seq 1 71))."
  run "$SCRIPT" --repo acme/widgets --text "$t72 More."
  [ "$status" -eq 0 ]
  [ "$(title_of_issue)" = "$t72" ]
}

@test "the cut counts characters, not bytes: a multibyte title keeps whole characters (#3620)" {
  local word
  word="$(printf 'ä%.0s' $(seq 1 80))"
  local want
  want="$(printf 'ä%.0s' $(seq 1 71))…"
  # a non-UTF-8 locale: the script switches itself to a UTF-8 one
  LC_ALL=C LANG=C run "$SCRIPT" --repo acme/widgets --text "$word"
  [ "$status" -eq 0 ]
  [ "$(title_of_issue)" = "$want" ]
  rm -f "$GH_DIR"/call-* "$GH_DIR/log"
  # a UTF-8 locale is used as it is
  LC_ALL=en_US.UTF-8 run "$SCRIPT" --repo acme/widgets --text "$word"
  [ "$status" -eq 0 ]
  [ "$(title_of_issue)" = "$want" ]
}

@test "the title cut drops trailing whitespace before the ellipsis (#3620)" {
  # 70 letters, a space, then more: the 71-character cut ends in the space
  local head
  head="$(printf 'b%.0s' $(seq 1 70))"
  run "$SCRIPT" --repo acme/widgets --text "$head cdefgh."
  [ "$status" -eq 0 ]
  [ "$(title_of_issue)" = "${head}…" ]
}

@test "the first sentence ends at ! or ?, but not at a dot inside a word (#3620)" {
  run "$SCRIPT" --repo acme/widgets --text 'Why not ship v1.2 sooner? It is ready.'
  [ "$status" -eq 0 ]
  [ "$(title_of_issue)" = 'Why not ship v1.2 sooner?' ]
  rm -f "$GH_DIR"/call-* "$GH_DIR/log"
  run "$SCRIPT" --repo acme/widgets --text 'Ship it now! Really.'
  [ "$status" -eq 0 ]
  [ "$(title_of_issue)" = 'Ship it now!' ]
}

@test "the title never runs past the first non-blank line (#3620)" {
  run "$SCRIPT" --repo acme/widgets --text "$(printf '\n  first line without a stop\nsecond line. More.')"
  [ "$status" -eq 0 ]
  [ "$(title_of_issue)" = 'first line without a stop' ]
}

@test "shell metacharacters are stored literally and never evaluated (#3620)" {
  cd "$BATS_TEST_TMPDIR"
  local text='$(touch pwned-a) `touch pwned-b`; touch pwned-c && echo $HOME | * ? "q" '"'"'s'"'"' \n'
  run "$SCRIPT" --repo acme/widgets --text "$text"
  [ "$status" -eq 0 ]
  [ "$(cat "$GH_DIR/body")" = "$(printf '## Idea\n\n%s' "$text")" ]
  [ ! -e pwned-a ]
  [ ! -e pwned-b ]
  [ ! -e pwned-c ]
  # the `?` followed by a space ends the first sentence
  [ "$(title_of_issue)" = '$(touch pwned-a) `touch pwned-b`; touch pwned-c && echo $HOME | * ?' ]
}

@test "a title that starts with a dash is passed as the --title value, not as a flag (#3620)" {
  run "$SCRIPT" --repo acme/widgets --text '--label bug is what I want. Really.'
  [ "$status" -eq 0 ]
  [ "$(title_of_issue)" = '--label bug is what I want.' ]
}

@test "--text-file reads the text from a file, trailing newline kept, exit 0 (#3620)" {
  printf 'From a file. With $(no) expansion.\n\n' > "$BATS_TEST_TMPDIR/idea.txt"
  run "$SCRIPT" --repo acme/widgets --text-file "$BATS_TEST_TMPDIR/idea.txt"
  [ "$status" -eq 0 ]
  [ "$(title_of_issue)" = 'From a file.' ]
  cmp "$GH_DIR/body" <(printf '## Idea\n\nFrom a file. With $(no) expansion.\n\n')
}

# --- AC1 / AC2: --repo defaults to the current repository ----------------------

@test "without --repo the current repository is used (#3620)" {
  run "$SCRIPT" --text 'Default repo.'
  [ "$status" -eq 0 ]
  run call_of issue create
  contains "$output" "$(printf '%s\n' --repo acme/here)"
  [ "$(head -1 "$GH_DIR/log")" = 'repo view' ]
  run call_of repo view
  [ "$output" = "$(printf '%s\n' repo view --json nameWithOwner --jq .nameWithOwner)" ]
}

@test "without --repo, a gh repo view failure exits 3 and files nothing (#3620)" {
  GH_FAIL=view run "$SCRIPT" --text 'Default repo.'
  [ "$status" -eq 3 ]
  contains "$output" 'gh repo view failed'
  [ "$(issue_count)" -eq 0 ]
}

# --- AC1: exits ------------------------------------------------------------------

@test "empty text exits 2 and files nothing (#3620)" {
  run "$SCRIPT" --repo acme/widgets --text ''
  [ "$status" -eq 2 ]
  contains "$output" "the idea's text is empty"
  [ ! -e "$GH_DIR/log" ]
}

@test "whitespace-only text exits 2 and files nothing (#3620)" {
  run "$SCRIPT" --repo acme/widgets --text "$(printf ' \n\t ')"
  [ "$status" -eq 2 ]
  [ ! -e "$GH_DIR/log" ]
}

@test "usage errors exit 2 and file nothing: no text, both sources, unknown flag, bad --repo, unreadable file (#3620)" {
  run "$SCRIPT" --repo acme/widgets
  [ "$status" -eq 2 ]
  contains "$output" 'give exactly one of --text and --text-file'
  printf 'x.\n' > "$BATS_TEST_TMPDIR/t.txt"
  run "$SCRIPT" --text 'a.' --text-file "$BATS_TEST_TMPDIR/t.txt"
  [ "$status" -eq 2 ]
  run "$SCRIPT" --text 'a.' --bogus
  [ "$status" -eq 2 ]
  contains "$output" 'unknown argument: --bogus'
  local bad
  for bad in 'not-a-repo' 'a/b/c' 'acme/wid gets' '/widgets' 'acme/'; do
    run "$SCRIPT" --repo "$bad" --text 'a.'
    [ "$status" -eq 2 ]
    contains "$output" '--repo must be <owner/name>'
  done
  run "$SCRIPT" --repo acme/widgets --text-file "$BATS_TEST_TMPDIR/missing.txt"
  [ "$status" -eq 2 ]
  contains "$output" 'cannot read --text-file'
  run "$SCRIPT" --text
  [ "$status" -eq 2 ]
  contains "$output" '--text needs a value'
  run "$SCRIPT" --text 'a.' --repo
  [ "$status" -eq 2 ]
  contains "$output" '--repo needs a value'
  run "$SCRIPT" --repo '' --text 'a.'
  [ "$status" -eq 2 ]
  contains "$output" '--repo needs a value'
  run "$SCRIPT" --text-file
  [ "$status" -eq 2 ]
  contains "$output" '--text-file needs a value'
  contains "$output" 'usage: capture-idea.zsh [--repo <owner/name>] (--text <text> | --text-file <path>)'
  [ ! -e "$GH_DIR/log" ]
}

@test "a failed label list exits 3 and files nothing (#3620)" {
  GH_FAIL=list run "$SCRIPT" --repo acme/widgets --text 'An idea.'
  [ "$status" -eq 3 ]
  contains "$output" 'gh label list failed for acme/widgets'
  [ "$(issue_count)" -eq 0 ]
}

@test "a failed label create exits 3 and files nothing (#3620)" {
  GH_FAIL=label run "$SCRIPT" --repo acme/widgets --text 'An idea.'
  [ "$status" -eq 3 ]
  contains "$output" 'gh label create type:idea failed for acme/widgets'
  [ "$(issue_count)" -eq 0 ]
}

@test "a failed issue create exits 3 (#3620)" {
  GH_FAIL=issue run "$SCRIPT" --repo acme/widgets --text 'An idea.'
  [ "$status" -eq 3 ]
  contains "$output" 'gh issue create failed for acme/widgets'
  lacks "$output" 'https://github.com/'
}

# --- AC3: the label contract is bootstrap's ---------------------------------------

@test "type:idea's colour and description equal ensure-type-labels.zsh's (#3620)" {
  local entry colour desc
  entry="$(grep -E "^  'type:idea\|" "$LABELS_SCRIPT")"
  [ -n "$entry" ]
  entry="${entry#  \'}"
  entry="${entry%\'}"
  colour="$(printf '%s' "$entry" | cut -d'|' -f2)"
  desc="$(printf '%s' "$entry" | cut -d'|' -f3)"
  [ -n "$colour" ]
  [ -n "$desc" ]
  run grep -cxF "IDEA_COLOUR='$colour'" "$SCRIPT"
  [ "$output" = "1" ]
  run grep -cxF "IDEA_DESCRIPTION='$desc'" "$SCRIPT"
  [ "$output" = "1" ]
  run grep -cxF "IDEA_LABEL='type:idea'" "$SCRIPT"
  [ "$output" = "1" ]
}

# --- AC2: the skill asks, gates and writes nothing else ----------------------------

@test "the skill's frontmatter names it capture-idea (#3620)" {
  [ -s "$SKILL" ]
  run sed -n '2p' "$SKILL"
  [ "$output" = "name: capture-idea" ]
}

@test "the skill states it asks nothing, spawns no agent, gates nothing and writes no story-spec block (#3620)" {
  local s
  s="$(tr -s '[:space:]' ' ' < "$SKILL")"
  contains "$s" '**It asks nothing.** Not a clarifying question, not a confirmation.'
  contains "$s" '**It spawns no agent** and runs no `story-readiness` gate.'
  contains "$s" '**It writes no `story-spec/v1` block** and adds nothing to the text'
  contains "$s" '**It validates nothing in the text.** A persona id, a missing acceptance criterion or an unknown surface is filed as it stands.'
  # and it really dispatches nothing: no Agent/Task call and no gate invocation
  run grep -nE 'subagent_type|story-readiness\.md|readiness-stamp' "$SKILL"
  [ "$status" -eq 1 ]
}

@test "the skill hands the text over as a file written with the Write tool, never through shell quoting (#3620)" {
  local s
  s="$(tr -s '[:space:]' ' ' < "$SKILL")"
  contains "$s" 'with the Write tool to `<scratch>/idea.txt`'
  contains "$s" 'The text never goes through a shell'"'"'s quoting'
  contains "$s" '"<skill-base-dir>/scripts/capture-idea.zsh" --text-file <scratch>/idea.txt [--repo <owner/name>]'
  contains "$s" 'Pass `--repo` only when the user named one.'
  [ -x "$(dirname "$SKILL")/scripts/capture-idea.zsh" ]
}

@test "the skill's exit arms: 0 prints the URL, 2 relays and never changes the user's repo, 3 relays and never retries (#3620)" {
  local s
  s="$(tr -s '[:space:]' ' ' < "$SKILL")"
  contains "$s" '**Exit 0** — the issue was filed. Print the URL it printed'
  contains "$s" "**Exit 2** — a usage error; nothing was filed. Relay its first stderr line, not the script's own usage line under it."
  contains "$s" '`--repo must be <owner/name>` is about the value the user gave: relay it and stop, and never guess or drop the repo.'
  contains "$s" 'Only `cannot read --text-file`, `unknown argument` or `needs a value` is your own call: fix it and run it once more.'
  contains "$s" '**Exit 3** — a `gh` call failed. Relay its stderr line, which names the call, and stop. Do not retry'
  contains "$s" 'When the text is empty or only whitespace, print the usage line `/product:capture-idea <text> [--repo <owner/name>]` and stop: nothing is filed.'
}

# --- AC4: docs -----------------------------------------------------------------------

@test "commands.md lists /product:capture-idea under product (#3620)" {
  local section
  section="$(sed -n '/^## product$/,/^## /p' "$REPO_ROOT/docs/reference/commands.md")"
  contains "$section" '| `/product:capture-idea` | Park an idea in one line'
}

@test "the how-to page exists and is registered in the how-to index and the nav (#3620)" {
  [ -s "$REPO_ROOT/docs/how-to/capture-an-idea.md" ]
  run grep -cxF -- '- [Capture an idea in one line (`/product:capture-idea`)](capture-an-idea.md)' "$REPO_ROOT/docs/how-to/index.md"
  [ "$output" = "1" ]
  run grep -cxF -- '      - Capture an idea: how-to/capture-an-idea.md' "$REPO_ROOT/mkdocs.yml"
  [ "$output" = "1" ]
}

@test "the how-to page states the title rule, the label and that nothing is checked (#3620)" {
  local p
  p="$(tr -s '[:space:]' ' ' < "$REPO_ROOT/docs/how-to/capture-an-idea.md")"
  contains "$p" 'A first sentence longer than 72 characters is cut to 71 and ends with `…`.'
  contains "$p" '**Label**: `type:idea` and nothing else.'
  contains "$p" 'A `type:idea` label that already exists is left as it is.'
  contains "$p" 'all of it is filed literally, and none of it is checked.'
  contains "$p" 'There is no interview, no clarifying question, no readiness gate and no `story-spec/v1` block.'
}

@test "the how-to page states what a board that cannot be synced means (#3621)" {
  local p
  p="$(tr -s '[:space:]' ' ' < "$REPO_ROOT/docs/how-to/capture-an-idea.md")"
  contains "$p" 'the idea is still filed, and the skill prints one warning line saying why. Run `gh auth refresh -h github.com -s project` for the first.'
  contains "$p" 'For the second, bootstrap will create the board (#3622); until then, create it by hand as [Product board](../reference/product-board.md) describes.'
}

@test "the script header, the skill and the how-to say the capture's sync passes no --repo-dir and needs no checkout (#3621)" {
  local h s p
  h="$(sed -n '/^# Then it puts the issue/,/^# Exit codes:/p' "$SCRIPT" | sed 's/^# *//' | tr -s '[:space:]' ' ')"
  contains "$h" 'It passes no --repo-dir: the sync reads that checkout only for an open `type:feature`, and an issue filed here carries `type:idea` alone, so --repo may name a repository with no checkout here.'
  s="$(tr -s '[:space:]' ' ' < "$SKILL")"
  contains "$s" 'It passes no `--repo-dir`: the sync reads that checkout only for an open `type:feature`, and the idea carries `type:idea` alone, so `--repo` needs no checkout of the repository it names.'
  p="$(tr -s '[:space:]' ' ' < "$REPO_ROOT/docs/how-to/capture-an-idea.md")"
  contains "$p" 'You need no checkout of that repository: a new idea is never a `type:feature`, so its board sync reads no checkout.'
}

@test "plugins.md and README name the skill and link the how-to (#3620)" {
  local plugins readme
  plugins="$(sed -n '/^## product$/,/^## /p' "$REPO_ROOT/docs/reference/plugins.md" | tr -s '[:space:]' ' ')"
  contains "$plugins" '| Capture Idea | `/product:capture-idea` | **Non-interactive** —'
  contains "$plugins" '[Capture an idea](../how-to/capture-an-idea.md)'
  readme="$(grep -F '| **product** |' "$REPO_ROOT/README.md")"
  contains "$readme" '`/product:capture-idea` parks an idea as one `type:idea` issue, with no interview and no readiness gate ([how-to](docs/how-to/capture-an-idea.md))'
}

@test "ARCHITECTURE.md's Issue types states capture-idea's own label copy and the test that keeps it equal (#3620)" {
  local section
  section="$(sed -n '/^## Issue types (#3619)/,/^## Issue-dependency model/p' "$REPO_ROOT/ARCHITECTURE.md" | tr -s '[:space:]' ' ')"
  contains "$section" 'An Idea can also be filed without the form: `/product:capture-idea` (#3620) files a sentence or two as one issue labelled `type:idea` and nothing else, with no interview and no readiness gate.'
  contains "$section" 'from its own copy in `product/skills/capture-idea/scripts/capture-idea.zsh`, since `product` never reaches into `development`; `tests/product-capture-idea.bats` keeps that copy equal to `ensure-type-labels.zsh`'"'"'s.'
}

@test "the skill names its input, its default repo and that the script does the work (#3620)" {
  local s
  s="$(tr -s '[:space:]' ' ' < "$SKILL")"
  contains "$s" 'The script `<skill-base-dir>/scripts/capture-idea.zsh` does all of it; you only hand it the text and report what it prints.'
  contains "$s" "**User input:** the idea's text (a sentence or two), and optionally \`--repo <owner/name>\`."
  contains "$s" 'Without `--repo` the idea goes to the current repository.'
  contains "$s" '## What this skill never does'
  contains "$s" '**Exit 3** — a `gh` call failed.'
}

# --- the board (#3621) --------------------------------------------------------

@test "after filing, the issue is synced onto the board with --repo and --issue <N>, silently on success (#3621)" {
  run --separate-stderr "$SCRIPT" --repo acme/widgets --text 'An idea.'
  [ "$status" -eq 0 ]
  [ "$output" = 'https://github.com/acme/widgets/issues/42' ]
  [ -z "$stderr" ]
  [ "$(cat "$GH_DIR/sync")" = '--repo acme/widgets --issue 42' ]
}

@test "sync exit 4 or 5 is one warning line, the URL still printed and the capture exit 0 (#3621)" {
  stub_sync 4
  SYNC_ERR="$(printf 'sync-board.zsh: the gh token lacks the project scope; run: gh auth refresh -h github.com -s project\nsecond line')" \
    run --separate-stderr "$SCRIPT" --repo acme/widgets --text 'An idea.'
  [ "$status" -eq 0 ]
  [ "$output" = 'https://github.com/acme/widgets/issues/42' ]
  [ "$stderr" = 'warning: the board was not synced: sync-board.zsh: the gh token lacks the project scope; run: gh auth refresh -h github.com -s project' ]
  stub_sync 5
  SYNC_ERR="sync-board.zsh: no open project titled 'widgets board' is linked to acme/widgets; bootstrap will create it (#3622); until then create it by hand and link it to the repository" \
    run --separate-stderr "$SCRIPT" --repo acme/widgets --text 'An idea.'
  [ "$status" -eq 0 ]
  [ "$output" = 'https://github.com/acme/widgets/issues/42' ]
  [ "$stderr" = "warning: the board was not synced: sync-board.zsh: no open project titled 'widgets board' is linked to acme/widgets; bootstrap will create it (#3622); until then create it by hand and link it to the repository" ]
}

@test "any other failed sync, even a silent one, is one warning and exit 0 (#3621)" {
  stub_sync 3
  run --separate-stderr "$SCRIPT" --repo acme/widgets --text 'An idea.'
  [ "$status" -eq 0 ]
  [ "$stderr" = 'warning: the board was not synced: sync-board.zsh exited 3' ]
}

@test "a URL with no issue number is one warning and no sync (#3621)" {
  sed -i.bak 's|issues/42|issues/new|' "$BATS_TEST_TMPDIR/bin/gh"
  run --separate-stderr "$SCRIPT" --repo acme/widgets --text 'An idea.'
  [ "$status" -eq 0 ]
  [ "$stderr" = 'warning: the board was not synced: no issue number in the URL https://github.com/acme/widgets/issues/new' ]
  [ ! -e "$GH_DIR/sync" ]
}

@test "a failed capture never syncs (#3621)" {
  GH_FAIL=issue run -3 "$SCRIPT" --repo acme/widgets --text 'An idea.'
  [ ! -e "$GH_DIR/sync" ]
}

@test "with no PRODUCT_SYNC_BOARD the script calls product/scripts/sync-board.zsh (#3621)" {
  [ -x "$(dirname "$SCRIPT")/../../../scripts/sync-board.zsh" ]
  unset PRODUCT_SYNC_BOARD
  run --separate-stderr "$SCRIPT" --repo acme/widgets --text 'An idea.'
  [ "$status" -eq 0 ]
  # the real sync reached the stub gh, which knows no GraphQL: one warning line
  starts_with "$stderr" 'warning: the board was not synced: sync-board.zsh: '
  [ "${#stderr_lines[@]}" -eq 1 ]
}

@test "the skill relays a failed board sync once, as a warning (#3621)" {
  local s
  s="$(tr -s '[:space:]' ' ' < "$SKILL")"
  contains "$s" 'The script then syncs the issue onto the repository'"'"'s board with `sync-board.zsh --issue <N>` (#3621).'
  contains "$s" 'When that sync fails — exit 4, the gh token lacks the `project` scope; exit 5, the repository has no board; or any other — the script prints one line beginning `warning: the board was not synced:` on stderr and still exits 0.'
  contains "$s" 'Relay that line once, as a warning, and nothing more: the capture succeeded.'
}
