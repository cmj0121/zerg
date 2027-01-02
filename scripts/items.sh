#!/bin/sh
# SPDX-License-Identifier: MIT
# Copyright (c) 2026 cmj

# Proves what zerg writes for the items of a list, for each type of them: ==, str(xs) and print xs give what they
# should, the C of a program has only the item types and the functions that it uses, and a list of lists is released
# once. It runs from the root of the repository, after make build.
set -eu

root=$(pwd -P)
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT
types=$(sed -n 's/^const TYPES := ":\(.*\):"$/\1/p' src/compiler/scope.zg | tr ':' ' ')
cd "$dir"
export ASAN_OPTIONS=detect_leaks=0 # ZG_COUNT finds what is never released

fail() {
	echo "FAIL  $1" >&2
	exit 1
}

# built <what> <kind> <C file>: the program of one C file, by the cc of scripts/testdata/<kind>. That of contract refuses
# a static function that nothing calls, and that of strict finds an owner too many or too few.
built() {
	PATH="$root/scripts/testdata/$2:$PATH" cc -std=c17 "$3" -o "$2" || fail "$1: the cc of $2 does not build its C"
}

# has <what> <name>...: main.c has these names of item types, in the order of their bytes, and no other one
has() {
	what=$1
	shift
	found=$(sed -E -n 's/^static .*[ *]((items|same_list|text_list)_[a-z0-9_A-Z]*)( = |\().*/\1/p' main.c | LC_ALL=C sort)
	[ "$found" = "$(printf '%s\n' "$@")" ] || fail "$what: its C has $(echo "$found" | tr '\n' ' ')"
}

mkdir two
cat >two/shape.zg <<'END'
pub struct Dot {
	pub at: int
	pub names: list[str]
}

pub fn dots() -> list[Dot] {
	return [Dot{at: 1, names: ["a"]}]
}
END
cat >types <<'END'
import "pkg:two/shape"

struct Point {
	x: int
	name: str
}

enum Shape {
	Empty
	Named(str, int)
}

enum Tree {
	Leaf
	Node(Tree, Tree)
}

enum Nest {
	Word(str)
	Many(list[Nest])
}

END

# prove <what> <type> <its name in C> <a> <b> <text of a> <text of b> [<str of the list [a, b]>]: each way to compare
# and to show a list of the two values, which are not equal
prove() {
	cat types - >main.zg <<END
fn main() {
	a: $2 = $4
	b: $2 = $5
	xs: list[$2] = [a, b]
	none: list[$2] = []
	print xs == [a, b]
	print xs != [a, b]
	print xs == [a, a]
	print xs != [b, b]
	print xs == [a]
	print none == none
	print none == xs
	print str(xs) + "."
	print xs
	print [xs, none] == [[a, b], []]
	print [xs, none] == [[a, b], [a]]
	print str([xs, none]) + "."
	print [xs, none]
	print [[xs], []]
}
END
	text=${8:-[$6, $7]}
	printf '%s\n' true false false true false true false "$text." "$text" true false \
		"[[$6, $7], []]." "[[$6, $7], []]" "[[[$6, $7]], []]" >want
	"$root/bin/zerg" main.zg -o main || fail "$1: zerg does not build the program"
	./main >out || fail "$1: the program exits $?"
	cmp want out || fail "$1: it prints: $(cat out)"
	"$root/bin/zerg" build -c main.zg -o main.c || fail "$1: zerg does not write its C"
	for kind in contract strict; do
		built "$1" "$kind" main.c
		"./$kind" >out 2>&1 || fail "$1, $kind: it exits $?, and says: $(cat out)"
		cmp want out || fail "$1, $kind: it prints: $(cat out)"
	done
	items=items_$3
	case $3 in
	list_*) items=items_list ;;
	esac
	for name in "$items" "same_list_$3" "same_list_list_$3" "text_list_list_$3" "text_list_list_list_$3"; do
		[ "$(grep -E -c "^static .*[ *]$name( = |\()" main.c)" = 1 ] || fail "$1: its C does not have one $name"
	done
	echo "ok    a list of $1"
}

[ -n "$types" ] || fail "scope.zg has no TYPES"
for type in $types; do
	case $type in
	int) prove int int int '-7' 9223372036854775807 -7 9223372036854775807 ;;
	uint) prove uint uint uint 'uint(7)' 18446744073709551615 7 18446744073709551615 ;;
	byte) prove byte byte byte "b'a'" "b'b'" 97 98 ab ;;
	rune) prove rune rune rune "'a'" "'中'" a 中 ;;
	float) prove float float float 1.5 '1.0 / 0' 1.5 Inf ;;
	bool) prove bool bool bool '1 < 2' '2 < 1' true false ;;
	str) prove str str str 'arg(0) + "a \"b\""' '""' '"a \"b\""' '""' ;;
	object) ;; # it has only one value: below
	*) fail "$type: write here two values of the type" ;;
	esac
done
prove "a struct" Point f_Point 'Point{x: 1, name: "a"}' 'Point{x: 1, name: "b"}' '(x: 1, name: "a")' '(x: 1, name: "b")'
prove "an enum" Shape f_Shape Shape.Empty 'Shape.Named("a", 2)' Empty 'Named("a", 2)'
prove "an enum that contains itself" Tree f_Tree Tree.Leaf 'Tree.Node(Tree.Leaf, Tree.Leaf)' Leaf 'Node(Leaf, Leaf)'
prove "an enum that a list leads back to" Nest f_Nest 'Nest.Word("a")' 'Nest.Many([Nest.Word("b")])' 'Word("a")' \
	'Many([Word("b")])'
prove "a struct of a module" shape.Dot m3two5shape_Dot 'shape.Dot{at: 1, names: []}' 'shape.Dot{at: 1, names: ["a"]}' \
	'(at: 1, names: [])' '(at: 1, names: ["a"])'
prove "lists" 'list[int]' list_int '[1, 2]' '[1, 3]' '[1, 2]' '[1, 3]'
prove "lists of lists" 'list[list[str]]' list_list_str '[["a"], []]' '[[""]]' '[["a"], []]' '[[""]]'

# An object has one value, and a NaN is not equal to itself. Of two names, one may end as the other one does.
cat >main.zg <<'END'
struct P {
	n: int
}

struct items_f_P {
	n: int
}

struct same_list_f_P {
	n: int
}

fn main() {
	print [object{}, object{}] == [object{}, object{}]
	print [object{}] != [object{}, object{}]
	print str([object{}]) + "."
	print [object{}, object{}]
	nan := 1.0 / 0 - 1.0 / 0
	print [nan] == [nan]
	print [same_list_f_P{n: 1}] == [same_list_f_P{n: 1}]
	print [items_f_P{n: 1}] == [items_f_P{n: 2}]
	print [P{n: 1}] == [P{n: 1}]
	print "	items_rune 	same_list_rune(a) &	text_list_rune("
}
END
printf '%s\n' true true '[()].' '[(), ()]' false true false true "	items_rune 	same_list_rune(a) &	text_list_rune(" >want
"$root/bin/zerg" build -c main.zg -o main.c || fail "the other values: zerg does not write the C"
built "the other values" contract main.c
./contract | cmp want - || fail "the other values: it prints: $(./contract)"
has "the other values" items_f_P items_f_items_f_P items_f_same_list_f_P items_float items_object same_list_f_P \
	same_list_f_items_f_P same_list_f_same_list_f_P same_list_float same_list_object text_list_object
echo "ok    an object, a NaN, and names that look alike"

# Only what is used has C: nothing, then a list that is only read, then one that is compared, and one that is shown.
printf 'fn main() {\n\tprint 1\n}\n' >main.zg
"$root/bin/zerg" build -c main.zg -o main.c
has "no list" ""
printf 'fn main() {\n\txs := [[1, 2]]\n\tprint xs[0][1]\n}\n' >main.zg
"$root/bin/zerg" build -c main.zg -o main.c
has "a list that is only read" items_int items_list
printf 'fn main() {\n\tprint [1] == [2]\n}\n' >main.zg
"$root/bin/zerg" build -c main.zg -o main.c
has "a list that is compared" items_int same_list_int
printf 'fn main() {\n\tprint [[1.5]]\n}\n' >main.zg
"$root/bin/zerg" build -c main.zg -o main.c
has "a list that is shown" items_float items_list text_list_float text_list_list_float
printf 'import "io"\n\nfn main() {\n\tprint len(io.read_bytes("types"))\n}\n' >main.zg
"$root/bin/zerg" build -c main.zg -o main.c
has "a list of the runtime" items_byte
built "a list of the runtime" strict main.c
[ "$(./strict)" = "$(wc -c <types | tr -d ' ')" ] || fail "a list of the runtime: it prints $(./strict)"
echo "ok    the C has only the item types that are used"

# Two files use one type: each has its own C of it, and one C file has it once.
printf 'import "pkg:two/shape"\n\nfn main() {\n\tprint shape.dots() == shape.dots()\n\tprint [shape.dots(), []]\n}\n' >main.zg
printf 'true\n[[(at: 1, names: ["a"])], []]\n' >want
"$root/bin/zerg" --no-cache main.zg -o main || fail "two files: zerg does not build them"
./main | cmp want - || fail "two files: it prints: $(./main)"
"$root/bin/zerg" build -c main.zg -o main.c
built "two files" contract main.c
./contract | cmp want - || fail "two files, as one C file: it prints: $(./contract)"
echo "ok    two files that use one item type"

# A list of lists, whose items have more than one owner: variables, other lists, a struct and the places of a call.
cat >main.zg <<'END'
struct Box {
	all: list[list[str]]
}

fn same(xs: list[list[str]]) -> list[list[str]] {
	return xs
}

fn main() {
	word := [arg(0) + "!"]
	mut xs := [word, [], word]
	old := xs
	box := Box{all: same(xs)}
	xs[1] = xs[0]
	xs[0].append("b")
	xs.append(word)
	xs.insert(0, xs[1])
	last := xs.pop()
	first := xs.remove(0)
	assert first == last and last == word
	assert xs != old and box.all == old
	deep := [[xs, old], [], [old]]
	mut copy := deep
	copy[0] = []
	print xs
	print old
	print [deep, copy] == [deep, deep]
	print deep[0][1] == copy[2][0]
}
END
"$root/bin/zerg" build -c main.zg -o main.c || fail "a list of lists: zerg does not write its C"
built "a list of lists" strict main.c
code=0
said=$(./strict a 2>&1) || code=$?
[ "$code $said" = "0 $(printf '[["a!", "b"], ["a!"], ["a!"]]\n[["a!"], [], ["a!"]]\nfalse\ntrue')" ] ||
	fail "a list of lists: it exits $code, and says: $said"

# without <function> <what it says>: the same C, whose function of an item of a list of lists does nothing
without() {
	sed "/^static void $1(/{n;s/.*/(void)v_item;/;}" main.c >without.c
	! cmp -s main.c without.c || fail "a list of lists: its C has no $1"
	built "a list of lists without $1" strict without.c
	code=0
	said=$(./strict a 2>&1) || code=$?
	[ "$code" != 0 ] || fail "a list of lists without $1: it exits 0"
	echo "$said" | grep -q "$2" || fail "a list of lists without $1: it says: $said"
}
without item_keep_list "AddressSanitizer: heap-use-after-free"
without item_drop_list "values never released"
echo "ok    a list of lists is released once"
