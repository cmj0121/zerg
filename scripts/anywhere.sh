#!/bin/sh
# SPDX-License-Identifier: MIT
# Copyright (c) 2026 cmj

# Proves that zerg finds its runtime from any folder, and says so when there is none. It runs
# from the root of the repository, after make build.
set -eu

root=$(pwd -P)
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT
cd "$dir"
echo 'fn main() {}' >main.zg

fail() {
	echo "FAIL  $1" >&2
	exit 1
}

# builds <what> <zerg>
builds() {
	rm -f main
	"$2" main.zg -o main || fail "$1: zerg does not compile"
	./main || fail "$1: the program exits $?"
	echo "ok    $1"
}

# refuses <what> <zerg>: the whole message is compared, so nothing of the C compiler is in it
refuses() {
	rm -f main
	code=0
	"$2" main.zg -o main >said 2>&1 || code=$?
	[ "$code" = 1 ] || fail "$1: zerg exits $code"
	[ "$(cat said)" = "no runtime: zerg looks for zerg.c and zerg.h in ../lib/zerg and ../src/runtime, from its own folder" ] ||
		fail "$1: zerg says: $(cat said)"
	[ ! -e main ] || fail "$1: zerg writes a program"
	echo "ok    $1"
}

builds "the zerg of the repository" "$root/bin/zerg"

ln -s "$root/bin/zerg" link
builds "a link to zerg" ./link

mkdir -p "a prefix/bin" "a prefix/lib/zerg"
cp "$root/bin/zerg" "a prefix/bin/"
cp "$root/src/runtime/zerg.c" "$root/src/runtime/zerg.h" "a prefix/lib/zerg/"
builds "an installed zerg" "a prefix/bin/zerg"
PATH="$dir/a prefix/bin:$PATH"
builds "an installed zerg, found in PATH" zerg
(
	PATH="a prefix/bin:$PATH"
	builds "a zerg in a relative folder of PATH" zerg
)

rm "a prefix/lib/zerg/zerg.h"
refuses "a runtime without zerg.h" "a prefix/bin/zerg"
rm -r "a prefix/lib"
refuses "no runtime" "a prefix/bin/zerg"

# A runtime in the current folder may be from anyone.
mkdir -p src lib
cp -R "$root/src/runtime" src/runtime
cp -R "$root/src/runtime" lib/zerg
refuses "a runtime only in the current folder" "a prefix/bin/zerg"
