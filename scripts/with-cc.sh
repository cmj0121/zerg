#!/bin/sh
# SPDX-License-Identifier: MIT
# Copyright (c) 2026 cmj

# Runs a command with one C compiler as the cc that zerg0 and zerg find in PATH:
#
#	scripts/with-cc.sh gcc make build
#
# On macOS, gcc is another name of Clang. The newest gcc-<version> in PATH, as Homebrew installs
# it, is taken instead.
set -eu

is_clang() {
	"$1" -dM -E -x c /dev/null | grep -q __clang__
}

# newest_gcc: the gcc-<version> with the highest version in PATH
newest_gcc() {
	(
		IFS=:
		for dir in $PATH; do
			for gcc in "$dir"/gcc-[0-9]*; do
				[ ! -x "$gcc" ] || echo "${gcc##*/gcc-} $gcc"
			done
		done
	) | sort -V | tail -n 1 | cut -d ' ' -f 2-
}

[ $# -ge 2 ] || {
	echo "usage: with-cc.sh <C compiler> <command> [argument ...]" >&2
	exit 2
}
cc=$(command -v "$1") || cc=
if [ "$1" = gcc ] && { [ -z "$cc" ] || is_clang "$cc"; }; then
	cc=$(newest_gcc)
fi
[ -n "$cc" ] || {
	echo "with-cc.sh: no $1 in PATH; a gcc that is Clang does not count" >&2
	exit 2
}
shift

dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT
ln -s "$cc" "$dir/cc"
PATH="$dir:$PATH"
export PATH
echo "cc is $cc: $(cc --version 2>/dev/null | head -n 1)"
"$@"
