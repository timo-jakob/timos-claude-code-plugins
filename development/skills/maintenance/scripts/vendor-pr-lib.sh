# shellcheck shell=bash
# vendor-pr-lib.sh — lists the open vendor pull requests for the maintenance
# gathers (#4061). Source this file, from bash or zsh; do not execute it.

# _vendor_pr_reason <exit status> <stderr file> — a failure's reason on one line.
_vendor_pr_reason() {
	local text
	text="$(tr '\n' ' ' <"$2" 2>/dev/null | sed 's/[[:space:]]*$//' || true)"
	printf '%s' "${text:-exit status $1 with no error output}"
}

# list_vendor_prs <label> <author|search> <query>...
#
# Runs one `gh pr list` per <query>, as --author or --search, and sets
# `vendor_prs` to the pull requests of every listing that succeeded, as one JSON
# array. A failed listing appends a note to the caller's `notes`, so its missing
# pull requests never read as "none open":
#   <label> PR listing (failed): <reason>[ (search: <query>)]
# A failed merge of the listings sets `[]` and appends such a note too.
# It always returns 0. Call it directly, never in $(...): a subshell would lose
# the note.
# shellcheck disable=SC2034  # the sourcing gather reads vendor_prs
list_vendor_prs() {
	local label="$1 PR listing (failed)" kind="$2" err listed="" page query rc searched
	shift 2
	err="$(mktemp)"
	for query in "$@"; do
		rc=0
		page="$(gh pr list --state open "--$kind" "$query" \
			--json number,title,body,headRefName 2>"$err")" || rc=$?
		if [[ "$rc" -eq 0 ]]; then
			# An empty answer is no list, so `null` makes the merge below fail.
			listed+="${page:-null}"$'\n'
		else
			searched=""
			[[ "$kind" == "author" ]] || searched=" (search: $query)"
			notes+=("$label: $(_vendor_pr_reason "$rc" "$err")$searched")
		fi
	done
	rc=0
	vendor_prs="$(printf '%s' "$listed" |
		jq -cs 'map(if type == "array" then . else error("gh did not return a JSON array") end) | add // []' \
			2>"$err")" || rc=$?
	if [[ "$rc" -ne 0 ]]; then
		vendor_prs="[]"
		searched=""
		[[ "$kind" == "author" ]] || searched=" (search: $*)"
		notes+=("$label: the listed pull requests could not be merged: $(_vendor_pr_reason "$rc" "$err")$searched")
	fi
	rm -f "$err"
}
