#!/bin/sh
# SPDX-License-Identifier: MIT
# Copyright (c) 2026 cmj

# Proves that zerg build -c writes a program as one C file, which cc builds without anything else of Zerg, that it
# needs no cc, that a refusal is the one of zerg build and changes no file, and that a zerg built this way compiles
# itself. It runs from the root of the repository, after make build.
set -eu
unset ZERG_DEBUG_CC # as a user runs zerg

root=$(pwd -P)
zerg=$root/bin/zerg
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT
export HOME="$dir/home" # for the cache of zerg
cd "$dir"
mkdir empty work

fail() {
	echo "FAIL  $1" >&2
	exit 1
}

# refuses <what> <exit code> <source> <out>: zerg build -c says what is in the file want, and changes nothing in work
refuses() {
	find work -type f -exec cksum {} + | sort >before
	code=0
	"$zerg" build -c "$3" -o "$4" >said 2>&1 || code=$?
	[ "$code" = "$2" ] || fail "$1: zerg exits $code, and says: $(cat said)"
	cmp want said || fail "$1: zerg says: $(cat said)"
	find work -type f -exec cksum {} + | sort | cmp before - || fail "$1: zerg changes a file"
	[ -z "$(find work -name '.zerg-*')" ] || fail "$1: zerg leaves a folder"
	echo "ok    $1"
}

# Each example is a program whose output is known. Its C has a folder of its own, so nothing is beside it.
for source in "$root"/examples/*.zg; do
	name=$(basename "$source" .zg)
	mkdir "$name"
	"$zerg" build -c "$source" -o "$name/out.c" || fail "$name: zerg does not write its C"
	(cd "$name" && cc -std=c17 out.c -o out) || fail "$name: cc does not build its C"
	"$name/out" | cmp "${source%.zg}.out" - || fail "$name: the program prints something else"
	echo "ok    $name"
done

# A program of two files, without a cc in PATH, over a .c that is there already.
mkdir two
printf 'import "pkg:two/word"\n\nfn main() {\n\tprint word.WORD\n}\n' >main.zg
printf 'pub const WORD := "#include \\"zerg.h\\""\n' >two/word.zg
echo "an older one" >two/main.c
PATH="$dir/empty" "$zerg" build -c main.zg -o two/main.c || fail "no cc: zerg exits $?"
cc -std=c17 two/main.c -o two/main || fail "no cc: cc does not build the C"
[ "$(two/main)" = '#include "zerg.h"' ] || fail "no cc: the program prints: $(two/main)"
echo "ok    two files, without a cc"

# A refusal is the one of zerg build, with and without a file at out.
printf 'fn main() {\n\tprint a\n}\n' >work/wrong.zg
echo "an older one" >work/there.c
code=0
"$zerg" build work/wrong.zg -o work/wrong >want 2>&1 || code=$?
[ "$code" = 1 ] || fail "a wrong program: zerg build exits $code"
refuses "a wrong program" 1 work/wrong.zg work/new.c
refuses "a wrong program, over a file" 1 work/wrong.zg work/there.c

# The command line: only a .c is written, so no source is lost.
"$zerg" >want 2>&1 || :
grep -q "zerg build -c <file.zg> -o <out.c>" want || fail "the usage: zerg says: $(cat want)"
refuses "an out without .c" 1 main.zg work/wrong.zg
refuses "no out" 1 main.zg ""

# What the runtime raises for a file that it cannot write.
echo "runtime error: work/none/a.c: No such file or directory" >want
refuses "a folder that is not there" 2 main.zg work/none/a.c

# A zerg without a runtime beside it.
mkdir alone
cp "$zerg" alone/zerg
echo "no runtime: zerg looks for zerg.c, zerg.h, int.zg, bits.zg, unsigned.zg, float.zg, str.zg and box.zg in ../lib/zerg and ../src/runtime, from its own folder" >want
echo 'fn main() {}' >empty.zg
(
	zerg=$dir/alone/zerg
	refuses "no runtime" 1 empty.zg work/new.c
)

# zerg from its one C file finds the runtime and the library as bin/zerg does, and writes the same C.
mkdir -p self/bin
ln -s "$root/src" self/src
(cd "$root" && bin/zerg build -c src/compiler/zerg.zg -o "$dir/self/zerg.c") || fail "zerg itself: zerg exits $?"
cc -std=c17 self/zerg.c -o self/bin/zerg || fail "zerg itself: cc does not build its C"
(cd "$root" && "$dir/self/bin/zerg" build -c src/compiler/zerg.zg -o "$dir/self/again.c") ||
	fail "zerg itself: the zerg of its C does not write its C"
cmp self/zerg.c self/again.c || fail "zerg itself: the zerg of its C writes another C"
(cd "$root" && "$dir/self/bin/zerg" src/compiler/zerg.zg -o "$dir/self/bin/again") ||
	fail "zerg itself: the zerg of its C does not compile itself"
echo "ok    zerg itself"
