#!/bin/sh
# SPDX-License-Identifier: MIT
# Copyright (c) 2026 cmj

# Proves which pull requests scripts/design-gate.sh stops. The gh is a stand-in that reads the answers of GitHub from
# files, and runs the --jq filter with jq, as gh does. It runs from the root of the repository.
set -eu

dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT

cat >"$dir/gh" <<'EOF'
#!/bin/sh
case "$*" in
"pr edit 7 --remove-label design-approved") echo removed >>"$FAKE/label" ;;
"api repos/o/r/pulls/7 --jq "*) [ "$BROKEN" != count ] && jq -r "$4" "$FAKE/pull" ;;
"api --paginate repos/o/r/pulls/7/files --jq "*) jq -r "$5" "$FAKE/files" && [ "$BROKEN" != files ] ;;
*) echo "gh $*: not expected" >&2 && exit 2 ;;
esac
EOF
chmod +x "$dir/gh"

# gate <what> <exit code> <text that it says> <action> <approved>: with the pull request of the last call of pull
gate() {
	code=0
	rm -f "$dir/label"
	PATH="$dir:$PATH" FAKE=$dir BROKEN=${broken-} GH_REPO=o/r PR=7 ACTION=$4 APPROVED=$5 \
		scripts/design-gate.sh >"$dir/said" 2>&1 || code=$?
	[ "$code" = "$2" ] && grep -qF -- "$3" "$dir/said" || {
		echo "FAIL  $1: it exits $code and says: $(cat "$dir/said")" >&2
		exit 1
	}
	label=kept
	[ ! -f "$dir/label" ] || label=removed
	want=kept
	[ "$4 $5" != "synchronize true" ] || want=removed
	[ "$label" = "$want" ] || {
		echo "FAIL  $1: the label is $label, not $want" >&2
		exit 1
	}
	echo "ok    $1"
}

# pull <number of files> <files as JSON>...: each argument after the first is one page of the list
pull() {
	echo "{\"changed_files\": $1}" >"$dir/pull"
	shift
	printf '%s\n' "$@" >"$dir/files"
}

needs="add the label design-approved"
passes="changes no file that needs an approval"

pull 2 '[{"filename": "README.md"}]' '[{"filename": "docs/language.md.txt", "previous_filename": "src/GRAMMAR"}]'
gate "a pull request that changes no protected file" 0 "$passes" opened false
gate "a new commit that changes no protected file" 0 "$passes" synchronize true

for file in GRAMMAR docs/language.md docs/language.zh-TW.md editors/vim/syntax/zerg.vim \
	.github/workflows/design-gate.yml scripts/design-gate.sh; do
	pull 2 '[{"filename": "README.md"}]' "[{\"filename\": \"$file\"}]"
	gate "a change of $file" 1 "$needs" opened false
	gate "an approved change of $file" 0 "A person approved it" labeled true
	pull 1 "[{\"filename\": \"old/file\", \"previous_filename\": \"$file\"}]"
	gate "a move of $file" 1 "$needs" opened false
done
gate "an approved change with a new commit" 1 "$needs" synchronize true

pull 1 '[{"filename": "README.md"}]'
broken=count
gate "no number of files" 1 "GitHub does not say how many files" opened false
broken=files
gate "a list of files that fails" 1 "GitHub does not list the files" opened false
gate "an approved pull request with a list that fails" 1 "GitHub does not list the files" labeled true
broken=
pull 3 '[{"filename": "README.md"}]' '[{"filename": "LICENSE"}]'
gate "a list that is not whole" 1 "changes 3 files, but GitHub lists 2" opened false
pull 3 '[]'
gate "an empty list" 1 "changes 3 files, but GitHub lists 0" opened false
