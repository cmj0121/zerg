#!/bin/sh
# SPDX-License-Identifier: MIT
# Copyright (c) 2026 cmj

# Proves that zerg finds its runtime and the standard library from any folder, also when
# scripts/install.sh installed them, and says so when there is none, that an import starts at the
# folder of the source, and that an error of a program does not tell where it was built. It runs from the root of the repository, after make build.
set -eu
unset ZERG_DEBUG_CC # as a user runs zerg

root=$(pwd -P)
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT
export HOME="$dir/home" # for the cache of zerg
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

# reads <what> <zerg>: a program that uses the standard library reads a file back, byte for byte
printf 'import "io"\n\nfn main() {\n\tfail(io.read_file("big") + io.read_file("empty"))\n}\n' >io_main.zg
awk 'BEGIN { for (i = 0; i < 2000; i++) print "line", i, "\303\251" }' >big
: >empty
reads() {
	rm -f io_main
	"$2" io_main.zg -o io_main || fail "io with $1: zerg does not compile"
	code=0
	./io_main >said 2>&1 || code=$?
	[ "$code" = 1 ] || fail "io with $1: the program exits $code"
	{ cat big && echo; } | cmp - said || fail "io with $1: the program reads something else"
	echo "ok    io with $1"
}

# has_no_library <what> <zerg>: without the standard library only a program that uses it is refused
has_no_library() {
	builds "$1" "$2"
	rm -f io_main
	code=0
	"$2" io_main.zg -o io_main >said 2>&1 || code=$?
	[ "$code" = 1 ] || fail "io with $1: zerg exits $code"
	[ "$(cat said)" = "no standard library: zerg looks for std/io.zg in ../lib/zerg and ../src, from its own folder" ] ||
		fail "io with $1: zerg says: $(cat said)"
	[ ! -e io_main ] || fail "io with $1: zerg writes a program"
	echo "ok    io with $1"
}

# refuses <what> <zerg>: the whole message is compared, so nothing of the C compiler is in it
refuses() {
	rm -f main
	code=0
	"$2" main.zg -o main >said 2>&1 || code=$?
	[ "$code" = 1 ] || fail "$1: zerg exits $code"
	[ "$(cat said)" = "no runtime: zerg looks for zerg.c, zerg.h, int.zg, bits.zg, unsigned.zg, float.zg, str.zg and box.zg in ../lib/zerg and ../src/runtime, from its own folder" ] ||
		fail "$1: zerg says: $(cat said)"
	[ ! -e main ] || fail "$1: zerg writes a program"
	echo "ok    $1"
}

builds "the zerg of the repository" "$root/bin/zerg"
reads "the zerg of the repository" "$root/bin/zerg"

# The folder of the source is where an import starts, however its path is typed.
imports() {
	rm -f main
	"$root/bin/zerg" "$1" -o main || fail "import from $1: zerg does not compile"
	./main || fail "import from $1: the program exits $?"
	code=0
	"$root/bin/zerg" "$2" -o main >said 2>&1 || code=$?
	[ "$code" = 1 ] || fail "import from $2: zerg exits $code"
	[ "$(cat said)" = "$3a/wrong.zg:1:1: expected a function, a constant, a struct or an enum, found wrong [E113]
  |
1 | wrong
  | ^^^^^
  why: outside every function, a file has only imports, functions, constants, structs and enums" ] ||
		fail "import from $2: zerg says: $(cat said)"
	echo "ok    import from $1"
}
mkdir -p "The src:2/a"
printf 'import "pkg:a/b"\n\nfn main() {\n\tb.f()\n}\n' >"The src:2/good"
printf 'import "pkg:a/wrong"\n\nfn main() {}\n' >"The src:2/bad"
echo 'pub fn f() {}' >"The src:2/a/b.zg"
echo 'wrong' >"The src:2/a/wrong.zg"
imports "The src:2/good" "The src:2/bad" "The src:2/"
imports "$dir/The src:2/good" "$dir/The src:2/bad" "$dir/The src:2/"
if [ -e "THE SRC:2" ]; then # the file system takes a name in any case
	imports "THE SRC:2/GOOD" "THE SRC:2/BAD" "THE SRC:2/"
fi

# An error in an imported file names that file from the folder of the main one.
printf 'pub fn of(n: int, parts: int) -> int {\n\treturn n // parts\n}\n' >"The src:2/a/half.zg"
printf 'import "pkg:a/half"\n\nfn main() {\n\tprint half.of(1, 0)\n}\n' >"The src:2/raise.zg"
raises() {
	code=0
	"$1" >said 2>&1 || code=$?
	[ "$code" = 2 ] || fail "an error, $2: the program exits $code"
	[ "$(cat said)" = "a/half.zg:2:9: division by zero: n // parts: 1 // 0" ] || fail "an error, $2: it says: $(cat said)"
	echo "ok    an error, $2"
}
"$root/bin/zerg" "The src:2/raise.zg" -o main || fail "an error: zerg does not compile"
raises ./main "built from the folder above"
(cd "The src:2/a" && "$root/bin/zerg" ../raise.zg -o "$dir/main") || fail "an error: zerg does not compile"
raises ./main "built from a folder below"
"$root/bin/zerg" build -c "$dir/The src:2/raise.zg" -o main.c || fail "an error: zerg does not write its C"
cc -std=c17 main.c -o main || fail "an error: cc does not build the C"
raises ./main "built from one C file"
rm main.c "The src:2/raise.zg" "The src:2/a/half.zg"

cp -R "The src:2/." .
imports good bad ""
imports ./good ./bad ./
rm -r a

ln -s "$root/bin/zerg" link
builds "a link to zerg" ./link
reads "a link to zerg" ./link

# installs: the editors get their syntax in a home of the test, not in the one of the user.
installs() {
	mkdir -p home
	(cd "$root" && HOME="$dir/home" XDG_DATA_HOME="$dir/home/share" scripts/install.sh "$dir/$prefix") >said ||
		fail "scripts/install.sh exits $?"
	cmp "$root/bin/zerg" "$prefix/bin/zerg" || fail "scripts/install.sh installs another zerg"
}

prefix="a user's prefix"
installs
cmp "$root/src/std/io.zg" "$prefix/lib/zerg/std/io.zg" || fail "scripts/install.sh installs another io.zg"
"$prefix/bin/zerg" explain E101 | cmp - "$root/src/compiler/explain/E101.txt" || fail "an installed zerg explains E101 in another way"
echo "ok    an installed zerg explains a code"
builds "an installed zerg" "$prefix/bin/zerg"
reads "an installed zerg" "$prefix/bin/zerg"
PATH="$dir/$prefix/bin:$PATH"
builds "an installed zerg, found in PATH" zerg
reads "an installed zerg, found in PATH" zerg
(
	PATH="a prefix/bin:$PATH"
	builds "a zerg in a relative folder of PATH" zerg
)

# Over an earlier install: zerg0 stays, and a link at zerg is replaced, not written through.
echo old >"$prefix/bin/zerg0"
echo old >linked
ln -sf "$dir/linked" "$prefix/bin/zerg"
echo old >"$prefix/lib/zerg/zerg.c"
installs
[ "$(cat "$prefix/bin/zerg0" linked)" = "old
old" ] || fail "scripts/install.sh changes a file that is not its own"
grep -q "zerg0 is from an earlier install" said || fail "scripts/install.sh does not tell of the old zerg0"
builds "a zerg installed over an earlier one" "$prefix/bin/zerg"

# A library in the current folder may be from anyone.
mkdir -p src lib/zerg
cp -R "$root/src/std" src/std
cp -R "$root/src/std" lib/zerg/std
cp src/std/io.zg io.zg
rm -r "$prefix/lib/zerg/std"
has_no_library "a library only in the current folder" "$prefix/bin/zerg"
rm -r src lib io.zg

# The builtin cc looks for the same files as zerg does.
printf 'fn main() {\n\tprint cc("", "../lib/zerg", "none")\n}\n' >calls_cc.zg
"$prefix/bin/zerg" calls_cc.zg -o "$prefix/bin/calls_cc"
for file in int.zg bits.zg unsigned.zg float.zg str.zg box.zg zerg.h; do
	mv "$prefix/lib/zerg/$file" .
	refuses "a runtime without $file" "$prefix/bin/zerg"
	[ "$("$prefix/bin/calls_cc")" = -1 ] || fail "a runtime without $file: the builtin cc finds one"
	mv "$file" "$prefix/lib/zerg/"
done
rm -r "$prefix/lib"
refuses "no runtime" "$prefix/bin/zerg"

# A runtime in the current folder may be from anyone.
mkdir -p src lib
cp -R "$root/src/runtime" src/runtime
cp -R "$root/src/runtime" lib/zerg
refuses "a runtime only in the current folder" "$prefix/bin/zerg"
