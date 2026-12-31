#!/bin/sh
# SPDX-License-Identifier: MIT
# Copyright (c) 2026 cmj

# The design-gate check: fails when a pull request changes the language, or this check, and no person approved it with
# the label design-approved. It also fails when it cannot read every file that the pull request changes.
#
# .github/workflows/design-gate.yml sets GH_REPO, PR, ACTION, the event, and APPROVED, true with the label.
set -eu

protected='GRAMMAR|docs/language([.]zh-TW)?[.]md|editors/vim/.*|[.]github/workflows/design-gate[.]yml|scripts/design-gate[.]sh'

fail() {
	echo "::error::$1"
	exit 1
}

# The label was for the commits before this one.
if [ "$ACTION" = synchronize ] && [ "$APPROVED" = true ]; then
	gh pr edit "$PR" --remove-label design-approved || fail "The label design-approved cannot be taken away."
	APPROVED=false
fi

# One line for each file: its name, and after a tab the name that it had before a move.
want=$(gh api "repos/$GH_REPO/pulls/$PR" --jq .changed_files) ||
	fail "GitHub does not say how many files the pull request changes."
files=$(gh api --paginate "repos/$GH_REPO/pulls/$PR/files" \
	--jq '.[] | [.filename, .previous_filename // empty] | @tsv') ||
	fail "GitHub does not list the files that the pull request changes."
got=$(printf '%s' "$files" | awk 'END { print NR }')
[ "$got" = "$want" ] || fail "The pull request changes $want files, but GitHub lists $got."

changed=$(printf '%s\n' "$files" | tr '\t' '\n' | awk -v protected="^($protected)\$" '$0 ~ protected')
if [ -z "$changed" ]; then
	echo "The pull request changes no file that needs an approval."
	exit 0
fi
echo "The pull request changes files that need an approval:"
echo "$changed"
[ "$APPROVED" = true ] || fail "A person has to read this change and add the label design-approved."
echo "A person approved it with the label design-approved."
