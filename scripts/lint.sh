#!/bin/sh
# SPDX-License-Identifier: MIT
# Copyright (c) 2026 cmj

# Proves what docs/lint.md says of zerg lint: it shows every warning of every file of the program and then a summary,
# in the order of the files and of the source, and exits with 1; it says nothing about a program without one; it
# refuses a wrong program as zerg build does; and zerg build shows no warning. scripts/explain.sh proves the program
# of each code. It runs from the root of the repository, after make build.
set -eu

root=$(pwd -P)
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT

fail() {
	echo "FAIL  $1" >&2
	exit 1
}

# lint <exit code> <argument>...: runs zerg lint, which writes only to stderr, into said
lint() {
	want=$1
	shift
	code=0
	"$root/bin/zerg" lint "$@" >out 2>said || code=$?
	[ "$code" = "$want" ] || fail "zerg lint $*: it exits $code, and says $(cat said)"
	[ ! -s out ] || fail "zerg lint $*: it prints $(cat out)"
}

# silent <name> <file>: the program has no warning, and zerg lint says nothing
silent() {
	lint 0 "$2"
	[ ! -s said ] || fail "$1: zerg lint says $(cat said)"
}

cp scripts/lint/places.zg "$dir/"
cd "$dir"

# Two warnings, one with a side on several lines.
cat >demo.zg <<'END_ZG'
fn main() {
	total := -7
	count := 2
	avg := total / count
	print avg
	print (total + ( # a comment
		count)) / count
}
END_ZG
cat >want <<'END_SAID'
demo.zg:4:15: / of two integers gives a float [L301]
  |
4 | 	avg := total / count
  | 	             ^
  why: total and count are int, and / always gives a float
  help: write total // count for an int, or float(total) / float(count) for a float
demo.zg:7:11: / of two integers gives a float [L301]
  |
7 | 		count)) / count
  | 		        ^
  why: total + (count) and count are int, and / always gives a float
  help: write (total + (count)) // count for an int, or float(total + (count)) / float(count) for a float
2 warnings in 1 file: L301 2
END_SAID
lint 1 demo.zg
cmp said want || fail "two warnings: zerg lint says $(cat said)"
echo "ok    two warnings"

# The number that ends a line of places.zg tells how many warnings it has.
awk 'match($0, /# [0-9]+$/) { for (i = substr($0, RSTART + 2); i > 0; i--) print NR }' places.zg >want
[ -s want ] || fail "every place: no line of places.zg has a warning"
lint 1 places.zg
grep '\[L301\]$' said | cut -d: -f2 >lines
cmp lines want || fail "every place: the lines are not those of places.zg: $(diff want lines)"
[ "$(tail -n 1 said)" = "$(wc -l <want | tr -d ' ') warnings in 1 file: L301 $(wc -l <want | tr -d ' ')" ] ||
	fail "every place: the last line is $(tail -n 1 said)"
echo "ok    every place"

# A file comes after what it imports. The one without a warning does not count, nor does the standard library.
mkdir -p app/a
printf 'import "strings"\n\nimport "pkg:a/b"\nimport "pkg:clean"\n\n' >app/main.zg
printf 'fn main() {\n\tprint b.half(clean.one()) + 1 / 4\n\tprint strings.find("ab", "b", 0)\n}\n' >>app/main.zg
printf 'pub fn half(n: int) -> float {\n\tprint n / 3\n\treturn n / 2\n}\n' >app/a/b.zg
printf 'pub fn one() -> int {\n\treturn 1\n}\n' >app/clean.zg
lint 1 app/main.zg
printf 'app/a/b.zg:2:10:\napp/a/b.zg:3:11:\napp/main.zg:7:32:\n3 warnings in 2 files: L301 3\n' >want
sed -n 's/^\(.*:\) .*\[L301\]$/\1/p; $p' said >places
cmp places want || fail "several files: the places are $(cat places)"
echo "ok    several files"

# zerg build shows no warning. What the help says keeps the output, or gives an integer, and both have no warning.
"$root/bin/zerg" build demo.zg -o demo >said 2>&1 || fail "zerg build: it exits $?"
[ ! -s said ] || fail "zerg build: it says $(cat said)"
printf 'fn main() {\n' >slash.zg
for pair in '-7 2' '7 -2' '1 3' '7 0' '0 7' '9007199254740993 1' '9223372036854775807 3'; do
	printf '\tprint half(%s, %s)\n' $pair >>slash.zg
done
printf '}\n\nfn half(a: int, b: int) -> float {\n\treturn a / b\n}\n' >>slash.zg
lint 1 slash.zg
sed 's|a / b|float(a) / float(b)|' slash.zg >float.zg
silent "the help for a float" float.zg
"$root/bin/zerg" run --no-cache slash.zg >want
"$root/bin/zerg" run --no-cache float.zg >out
cmp out want || fail "the help for a float: it prints $(cat out)"
sed 's|a / b|a // b|; s|-> float|-> int|' slash.zg >whole.zg
silent "the help for an integer" whole.zg
echo "ok    the help"

# same <name> <file>: zerg lint refuses the program as zerg build does
same() {
	code=0
	"$root/bin/zerg" build "$2" -o none >want 2>&1 || code=$?
	[ "$code" != 0 ] || fail "$1: zerg build takes it"
	lint "$code" "$2"
	cmp said want || fail "$1: zerg lint says $(cat said)"
}
printf 'fn main() {\n\tprint 1 / 2\n\tx: int = "a"\n}\n' >type.zg
printf 'fn main() {\n\tprint 1 / 2\n\tprint (\n}\n' >syntax.zg
printf 'fn half() -> float {\n\treturn 1 / 2\n}\n' >nomain.zg
printf 'import "pkg:a/b"\n\nfn main() {\n\tprint b.half(1) + "a"\n}\n' >app/wrong.zg
same "a wrong type" type.zg
same "a syntax error" syntax.zg
same "no main" nomain.zg
same "an error after a file with a warning" app/wrong.zg
same "no file" missing.zg
echo "ok    a wrong program"

# usage <argument>...: zerg lint takes one file, and no option
usage() {
	lint 1 "$@"
	[ "$(cat said)" = "usage: zerg lint <file.zg>" ] || fail "zerg lint $*: it says $(cat said)"
}
usage
usage demo.zg slash.zg
usage --fix demo.zg
usage demo.zg --fix
usage --no-cache demo.zg
usage --no-cache
usage demo.zg -o demo
echo "ok    the usage"
