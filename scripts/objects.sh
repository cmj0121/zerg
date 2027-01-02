#!/bin/sh
# SPDX-License-Identifier: MIT
# Copyright (c) 2026 cmj

# Proves that zerg compiles each file of a program to an object file of its own and links them, that a file sees
# only the pub functions of another one, and that nothing is left behind. It runs from the root of the repository,
# after make build.
set -eu
unset ZERG_DEBUG_CC # as a user runs zerg

zerg=$(pwd -P)/bin/zerg
real=$(command -v cc)
export real
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT
export HOME="$dir/none" # so that the cache of zerg is not that of the user
cd "$dir"
mkdir bin work

fail() {
	echo "FAIL  $1" >&2
	exit 1
}

# clean <what>: only the program and its files are in work
clean() {
	[ "$(ls -A work)" = "$(printf 'main.zg\nmain_test.zg\nshape.zg\ntext.zg\n%s' "${2:-}" | sort)" ] ||
		fail "$1: zerg leaves: $(ls -A work)"
	echo "ok    $1"
}

cat >work/shape.zg <<'END'
struct Hidden {
	n: int
}

pub struct Shape {
	pub name: str
	sides: list[Hidden]
}

pub enum Tree {
	Leaf(int)
	Node(Tree, Tree)
}

pub fn square() -> Shape {
	return Shape{name: "square", sides: [side(1), side(2)]}
}

fn side(n: int) -> Hidden {
	return Hidden{n: n}
}
END
cat >work/text.zg <<'END'
import "strings"
import "pkg:shape"

pub fn has_square(s: str) -> bool {
	return strings.find(s, shape.square().name, 0) >= 0
}
END
cat >work/main.zg <<'END'
import "pkg:shape"
import "pkg:text"

fn main() {
	print shape.square()
	print [shape.square()] == [shape.square()]
	print shape.Tree.Node(shape.Tree.Leaf(1), shape.Tree.Leaf(2))
	print text.has_square("a square")
}

fn twice(n: int) -> int {
	return 2 * n
}
END
cat >work/main_test.zg <<'END'
fn test_twice() {
	assert twice(2) == 4
}
END
cat >want <<'END'
(name: "square", sides: [(n: 1), (n: 2)])
true
Node(Leaf(1), Leaf(2))
true
END

# The cc keeps the C of each object file, and the names of what it links.
cat >bin/cc <<'END'
#!/bin/sh
for out; do :; done
case " $* " in
*" -c "*)
	name=$(basename "$out" .o)
	cat >"$KEPT/$name.c"
	exec "$real" "$@" <"$KEPT/$name.c"
	;;
esac
for arg; do
	case $arg in
	*.o | *.c) basename "$arg" ;;
	esac
done >"$KEPT/linked"
exec "$real" "$@"
END
chmod +x bin/cc
PATH="$dir/bin:$PATH"

# kept <folder>: builds the program, with its C in the folder
kept() {
	mkdir "$1"
	KEPT=$dir/$1 "$zerg" --no-cache work/main.zg -o work/main || fail "$1: zerg exits $?"
	work/main | cmp want - || fail "$1: the program prints something else"
	rm work/main
}

# shape, strings, text and main, in the order of the imports, and then int.zg, bits.zg, unsigned.zg, float.zg,
# str.zg and box.zg of the runtime.
kept one
[ "$(cd one && ls)" = "$(printf '0.c\n1.c\n2.c\n3.c\n4.c\n5.c\n6.c\n7.c\n8.c\n9.c\nlinked')" ] || fail "the object files: cc makes $(ls one)"
[ "$(cat one/linked)" = "$(printf '0.o\n1.o\n2.o\n3.o\n4.o\n5.o\n6.o\n7.o\n8.o\n9.o\nzerg.c')" ] ||
	fail "the object files: cc links $(cat one/linked)"
clean "an object file for each file"

grep -q 'm5shape_side(' one/0.c || fail "the signatures: shape.zg has no side"
for file in 1 2 3; do
	grep -q 'm5shape_square(void);' one/$file.c || fail "the signatures: $file.c does not know square"
	! grep -q 'm5shape_side(' one/$file.c || fail "the signatures: $file.c knows side, which is not pub"
done
echo "ok    a file knows only the pub functions of another one"

sed 's/Hidden{n: n}/Hidden{n: n + 0}/' work/shape.zg >changed
cat changed >work/shape.zg
kept two
! cmp -s one/0.c two/0.c || fail "a change: the C of shape.zg stays"
for file in 1 2 3 4 5; do
	cmp one/$file.c two/$file.c || fail "a change: it is in $file.c too"
done
clean "a change inside of a function changes the C of its file alone"

# The tests know what is not pub in their module.
mkdir test
(cd work && KEPT=$dir/test "$zerg" test --no-cache main.zg) >said 2>&1 || fail "zerg test: it exits $?, and says: $(cat said)"
[ -e test/10.c ] || fail "zerg test: the file of tests has no object file"
clean "zerg test"

mkdir named
KEPT=$dir/named "$zerg" --no-cache work/main.zg -o work/0.o || fail "a program with the name of an object file: zerg exits $?"
work/0.o | cmp want - || fail "a program with the name of an object file: it prints something else"
clean "a program with the name of an object file" 0.o
rm work/0.o

# The first cc that fails is the last one that runs, and its files go too.
cat >bin/cc <<'END'
#!/bin/sh
for out; do :; done
echo "$(basename "$out")" >>"$KEPT/ran"
case $out in
*/2.o) exit 1 ;;
esac
exec "$real" "$@"
END
mkdir failed
code=0
KEPT=$dir/failed "$zerg" --no-cache work/main.zg -o work/main >said 2>&1 || code=$?
[ "$code" = 3 ] || fail "cc fails at the third file: zerg exits $code, and says: $(cat said)"
[ "$(cat failed/ran)" = "$(printf '0.o\n1.o\n2.o')" ] || fail "cc fails at the third file: cc makes $(cat failed/ran)"
clean "cc fails at the third file"
