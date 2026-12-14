#!/usr/bin/env zsh
# Which Approver policy does bootstrap have for this repo (#3661)? The one place
# the question is answered: SKILL.md §3e asks it before rendering, and
# detect-stack.sh asks it before reporting a missing policy as a gap.
#
# Bootstrap has a policy for a repo type that ships an overlay,
# templates/languages/<lang>/approver-policy-overlay.md.tmpl, so a new overlay is
# picked up without an edit here. The repo type is the primary when the primary
# is one of the repo's languages, else the repo's only language: the order of
# review-dispatch.zsh detect, which approver-can-judge.zsh reads, so the two
# never disagree about which language's policy a repo needs. A type with an
# approve skill but no overlay, go today, gets none here, and the helper answers
# no-policy. A repo with no language gets none, a claude-plugin repo among them:
# its approve skill ships the policy. Who approves, which Apps are installed and
# what .maintenance.yml records play no part.
#
# Usage:
#   approver-policy-lang.zsh --primary <p> --languages "<a b c>"
#
#   --primary is the repo's primary, "" while none is settled; --languages is the
#   space-separated language list, and may be "".
#
# Exit codes: 0 the language, on stdout; 1 bootstrap has no policy for this repo
# (nothing on stdout); 2 usage error.

set -euo pipefail

usage() {
	print -u2 -- "usage: approver-policy-lang.zsh --primary <p> --languages \"<a b c>\""
	exit 2
}

primary="" languages=""
primary_set=0 languages_set=0
while (($# > 0)); do
	case "$1" in
	--primary | --languages)
		(($# >= 2)) || { print -u2 -- "approver-policy-lang: $1 needs a value" && usage; }
		if [[ "$1" == --primary ]]; then
			primary="$2" primary_set=1
		else
			languages="$2" languages_set=1
		fi
		shift 2
		;;
	*) print -u2 -- "approver-policy-lang: unknown argument: $1" && usage ;;
	esac
done
((primary_set && languages_set)) || { print -u2 -- "approver-policy-lang: --primary and --languages are required" && usage; }

typeset -a langs=(${=languages})
if ((${langs[(Ie)$primary]})); then
	repo_type="$primary"
elif ((${#langs} == 1)); then
	repo_type="${langs[1]}"
else
	exit 1
fi
[[ -f "${0:A:h:h}/templates/languages/$repo_type/approver-policy-overlay.md.tmpl" ]] || exit 1
print -r -- "$repo_type"
