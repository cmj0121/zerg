#!/bin/sh
# SPDX-License-Identifier: MIT
# Copyright (c) 2026 cmj

# Proves that the primitives of the runtime do the same in the C of zerg0 and in that of zerg, and so does the
# arithmetic of src/runtime/int.zg, also with the largest and the smallest int, and src/runtime/str.zg. Then it proves
# that no owner of a str is forgotten, when zerg reads a str without an owner more, the primitives and the operators
# that only zerg has, also of a uint, a byte and a rune, and that no program can call a primitive. It runs from the root
# of the repository, after make build.
set -eu
unset ZERG_DEBUG_CC # as a user runs zerg

root=$(pwd -P)
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT
export HOME="$dir/home" # for the cache of zerg
cd "$dir"

fail() {
	echo "FAIL  $1" >&2
	exit 1
}

# A standard library with one more module, since only the library can call a primitive. zerg0 finds it from the current
# folder, and zerg from its own.
mkdir bin src
cp "$root/bin/zerg" "$root/bin/zerg0" bin
cp -R "$root/src/runtime" "$root/src/std" src
# unchecked <name>...: a function for each of these primitives
unchecked() {
	for name; do
		printf 'pub fn unchecked_%s(a: int, b: int) -> int {\n\treturn zg_unchecked_%s(a, b)\n}\n\n' "$name" "$name"
	done
}
unchecked add sub mul div mod >functions
# No program has a place to give, so the operators below show what zg_raise does.
printf 'pub fn raise(at: place) {\n\tzg_raise("a reason", "", at)\n}\n' >>functions
printf '# The primitives.\n\n' | cat - functions >src/std/primitive.zg
unchecked and or xor shl shr >more
for name in add sub mul div mod and or xor; do
	printf 'pub fn uint_%s(a: uint, b: uint) -> uint {\n\treturn zg_unchecked_%s_uint(a, b)\n}\n\n' "$name" "$name"
done >>more
for name in shl shr; do
	printf 'pub fn uint_%s(a: uint, b: int) -> uint {\n\treturn zg_unchecked_%s_uint(a, b)\n}\n\n' "$name" "$name"
done >>more
printf '# The primitives that only zerg has.\n\n' | cat - more | sed '$d' >src/std/more.zg

cat >main.zg <<'END'
# It prints arg(1) and arg(2) under the operation arg(0).

import "primitive"

fn main() {
	name := arg(0)
	a := number(arg(1))
	b := number(arg(2))
	mut result := 0
	match name {
		"add" => result = primitive.unchecked_add(a, b)
		"sub" => result = primitive.unchecked_sub(a, b)
		"mul" => result = primitive.unchecked_mul(a, b)
		"div" => result = primitive.unchecked_div(a, b)
		"mod" => result = primitive.unchecked_mod(a, b)
		"+" => result = a + b
		"-" => result = a - b
		"*" => result = a * b
		"//" => result = a // b
		"%" => result = a % b
	}
	print str(result)
}

# The int that s is. It counts down from 0, since the smallest int has no other sign.
fn number(s: str) -> int {
	mut n := 0
	mut i := 0
	if byte_at(s, 0) == 45 {
		i = 1
	}
	for i < len(s) {
		n = n * 10 - (byte_at(s, i) - 48)
		i = i + 1
	}
	return n if byte_at(s, 0) == 45
	return 0 - n
}
END
bin/zerg0 main.zg -o by_zerg0 || fail "zerg0 does not build the program"
bin/zerg main.zg -o by_zerg || fail "zerg does not build the program"

# The same for the primitives that only zerg has, and the operators that zerg0 does not read.
sed 's/^import.*/import "more"/; /^		"/d; s/^	match name {$/&\
		"and" => result = more.unchecked_and(a, b)\
		"or" => result = more.unchecked_or(a, b)\
		"xor" => result = more.unchecked_xor(a, b)\
		"shl" => result = more.unchecked_shl(a, b)\
		"shr" => result = more.unchecked_shr(a, b)\
		"**" => result = a ** b\
		"neg" => result = -a\
		"\&" => result = a \& b\
		"|" => result = a | b\
		"^" => result = a ^ b\
		"~" => result = ~a\
		"<<" => result = a << b\
		">>" => result = a >> b/' main.zg >rest.zg
bin/zerg rest.zg -o rest || fail "zerg does not build the program of the other operators"

# gives <exit code> <what it says> <argument>...: each of $programs does that
programs="by_zerg0 by_zerg"
gives() {
	want=$1
	says=$2
	shift 2
	for program in $programs; do
		code=0
		said=$(./$program "$@" 2>&1) || code=$?
		[ "$code" = "$want" ] || fail "$*, $program: it exits $code, and says: $said"
		[ "$said" = "$says" ] || fail "$*, $program: it says: $said"
	done
}

# raises <why> <operator> <a> <b>: each of $programs exits 2, and says where, why, the code and the values in one line.
# Of the code, zerg0 has only the operator. $count is the name of b in a shift.
count=b
raises() {
	why=$1
	shift
	code_of="a $1 b"
	values="$2 $1 $3"
	case $1 in
	neg)
		code_of=-a
		values="-($2)"
		;;
	"<<" | ">>")
		code_of="a $1 $count"
		values="count $3"
		;;
	esac
	for program in $programs; do
		shown=$code_of
		[ "$program" != by_zerg0 ] || shown=$1
		code=0
		said=$(./$program "$@" 2>&1) || code=$?
		[ "$code" = 2 ] || fail "$*, $program: it exits $code, and says: $said"
		case $said in
		*.zg:[1-9]*": $why: $shown: $values") ;;
		*) fail "$*, $program: it says: $said" ;;
		esac
	done
}

max=9223372036854775807
min=-9223372036854775808

# A primitive takes only what has a result that is an int: C leaves the others undefined.
while read -r name a b result; do
	gives 0 "$result" "$name" "$a" "$b"
done <<END
add 2 3 5
add $max 0 $max
add $min 0 $min
add $max $min -1
add -9223372036854775807 -1 $min
sub 2 3 -1
sub $max $max 0
sub $min $min 0
sub -1 $max $min
sub -1 $min $max
mul -2 3 -6
mul $max -1 -9223372036854775807
mul $min 1 $min
mul 4611686018427387904 -2 $min
div 7 2 3
div -7 2 -3
div 7 -2 -3
div $max -1 -9223372036854775807
div $min 1 $min
div $min 2 -4611686018427387904
div $min $max -1
div $max $min 0
mod 7 2 1
mod -7 2 -1
mod 7 -2 1
mod $max $min $max
mod $min $max -1
mod $min 2 0
END
echo "ok    the primitives"

# The checks of int.zg. What starts with a ! is why it raises.
while read -r name a b result; do
	case $result in
	!*) raises "${result#!}" "$name" "$a" "$b" ;;
	*) gives 0 "$result" "$name" "$a" "$b" ;;
	esac
done <<END
+ 2 3 5
+ $max 0 $max
+ 0 $max $max
+ $max 1 !int overflow
+ 1 $max !int overflow
+ $max $max !int overflow
+ $min 0 $min
+ 0 $min $min
+ $min -1 !int overflow
+ -1 $min !int overflow
+ $min $min !int overflow
+ $max $min -1
+ $min $max -1
- 2 3 -1
- $max -1 !int overflow
- $max 0 $max
- $max $max 0
- $max $min !int overflow
- $min 1 !int overflow
- $min 0 $min
- $min $min 0
- $min $max !int overflow
- 0 $min !int overflow
- -1 $min $max
- -1 $max $min
- -2 $max !int overflow
* 3 4 12
* 0 $min 0
* $min 0 0
* $max 1 $max
* $max -1 -9223372036854775807
* $min 1 $min
* 1 $min $min
* $min -1 !int overflow
* -1 $min !int overflow
* $min $min !int overflow
* $max $max !int overflow
* $max 2 !int overflow
* -2 $max !int overflow
* 4611686018427387904 -2 $min
* -2 4611686018427387904 $min
* -4611686018427387904 -2 !int overflow
* 4611686018427387904 2 !int overflow
// 7 2 3
// -7 2 -4
// 7 -2 -3
// -7 -2 4
// -8 2 -4
// 7 0 !division by zero
// $min 0 !division by zero
// $min -1 !int overflow
// $min 1 $min
// $max -1 -9223372036854775807
// $min $max -2
// $max $min 0
// $min $min 1
// -1 $min 1
% 7 2 1
% -7 2 1
% 7 -2 1
% -7 -2 1
% -8 2 0
% 7 0 !division by zero
% $min -1 0
% $min $max 9223372036854775806
% $max $min $max
% $min $min 0
% -1 $min $max
% -1 $max 9223372036854775806
END
echo "ok    the arithmetic of int.zg"

# The primitives on memory. Only the runtime gets the address of something, so this is a runtime whose byte_at(s, i)
# does step i below in the memory of s.
mkdir memory
cp -R bin src memory
cat >steps.zg <<'END'

pub fn zg_byte_at(s: address, i: int) -> int {
	bytes := zg_load_address(zg_offset(s, BYTES))
	second := zg_offset(bytes, 1)
	half := zg_offset(bytes, 8)
	mut result := 0
	match i {
		0 => result = zg_load_byte(second)
		1 => result = stored_byte(second, 255)
		2 => result = stored_byte(second, 66)
		3 => result = stored_int(half, zg_unchecked_sub(zg_unchecked_sub(0, 9223372036854775807), 1))
		4 => result = stored_int(half, 9223372036854775807)
		5 => {
			zg_store_address(half, s)
			result = zg_load_int(zg_offset(zg_load_address(half), LENGTH))
		}
		6 => result = zg_load_byte(zg_offset(half, zg_unchecked_sub(0, 8)))
		7 => result = equal(bytes, bytes, 8)
		8 => result = equal(bytes, second, 1)
		9 => result = equal(bytes, second, 0)
		10 => {
			copied := zg_allocate(8)
			zg_copy_bytes(copied, second, 8)
			result = equal(copied, second, 8)
			zg_free(copied)
		}
		11 => {
			before := zg_load_int(zg_state())
			made := zg_new_str(5)
			result = zg_unchecked_sub(zg_load_int(zg_state()), before)
			zg_drop(made)
			result = zg_unchecked_add(result, zg_unchecked_mul(10, zg_unchecked_sub(zg_load_int(zg_state()), before)))
		}
		_ => {
			mut n := 0
			for n < 8 {
				zg_store_byte(zg_offset(half, n), zg_unchecked_add(48, n))
				n = zg_unchecked_add(n, 1)
			}
		}
	}
	return result
}

fn stored_byte(at: address, n: int) -> int {
	zg_store_byte(at, n)
	return zg_load_byte(at)
}

fn stored_int(at: address, n: int) -> int {
	zg_store_int(at, n)
	return zg_load_int(at)
}

fn equal(a: address, b: address, size: int) -> int {
	return 1 if zg_same_bytes(a, b, size)
	return 0
}
END
sed '/^pub fn zg_byte_at(/,/^}$/d' "$root/src/runtime/str.zg" | cat - steps.zg >memory/src/runtime/str.zg
cat >memory/main.zg <<'END'
# arg(0) and arg(1) are 16 bytes together, in memory of their own.
fn main() {
	s := arg(0) + arg(1)
	mut i := 0
	for i <= 12 {
		print str(byte_at(s, i))
		i = i + 1
	}
	print s
}
END
(cd memory && bin/zerg0 main.zg -o ../memory_by_zerg0) || fail "zerg0 does not build the steps in memory"
(cd memory && bin/zerg main.zg -o ../memory_by_zerg) || fail "zerg does not build the steps in memory"
programs="memory_by_zerg0 memory_by_zerg"
gives 0 "$(printf '%s\n' 98 255 66 $min $max 16 97 1 0 1 1 1 0 aBcdefgh01234567)" abcdefgh ijklmnop
echo "ok    the primitives on memory"

# str.zg itself.
cat >text.zg <<'END'
# It prints the length of arg(0), whether it is arg(1), and its byte before the length of arg(2).
fn main() {
	print str(len(arg(0)))
	if arg(0) == arg(1) {
		print "same"
	}
	if arg(0) != arg(1) {
		print "other"
	}
	print str(byte_at(arg(0), len(arg(2)) - 1))
}
END
bin/zerg0 text.zg -o text_by_zerg0 || fail "zerg0 does not build the program of a str"
bin/zerg text.zg -o text_by_zerg || fail "zerg does not build the program of a str"
programs="text_by_zerg0 text_by_zerg"
gives 0 "$(printf '3\nsame\n97')" abc abc 1
gives 0 "$(printf '3\nother\n99')" abc abd 123
gives 0 "$(printf '3\nother\n98')" abc ab 12
gives 0 "$(printf '2\nother\n195')" é ab 1
gives 2 "$(printf '3\nsame\nruntime error: str index out of range')" abc abc 1234
gives 2 "$(printf '3\nsame\nruntime error: str index out of range')" abc abc ""
gives 2 "$(printf '0\nsame\nruntime error: str index out of range')" "" "" 1

cat >cut.zg <<'END'
# It prints the bytes of arg(0) from the length of arg(1) up to that of arg(2). A "-" stands for -1.
fn main() {
	print "<" + slice(arg(0), place(arg(1)), place(arg(2))) + ">"
}

fn place(s: str) -> int {
	return 0 - 1 if s == "-"
	return len(s)
}
END
bin/zerg0 cut.zg -o cut_by_zerg0 || fail "zerg0 does not build the program of a slice"
bin/zerg cut.zg -o cut_by_zerg || fail "zerg does not build the program of a slice"
programs="cut_by_zerg0 cut_by_zerg"
gives 0 "<a>" aéb "" 1
gives 0 "<é>" aéb 1 123
gives 0 "<aéb>" aéb "" 1234
gives 0 "<>" aéb 1234 1234
gives 0 "<>" "" "" ""
gives 0 "<€>" €𝄞 "" 123
gives 0 "<𝄞>" €𝄞 123 1234567
for ends in "- 1" "12 1" "1 12345" "12345 12345" "- -"; do
	gives 2 "runtime error: str slice out of range" aéb $ends
done
for ends in "1 12" "12 123" "12 12"; do
	gives 2 "runtime error: str slice inside a character" aéb $ends
done
gives 2 "runtime error: str slice inside a character" €𝄞 123 123456
echo "ok    the functions of str.zg"

# No test has the memory for a str that is too long, so this is a runtime whose byte_at(s, i) only says that s has i
# bytes. Below 0, it makes a str that is one byte too long.
mkdir long
cp -R bin src long
cat >length.zg <<'END'

pub fn zg_byte_at(s: address, i: int) -> int {
	if i < 0 {
		zg_drop(zg_new_str(zg_unchecked_add(LONGEST, 1)))
	}
	zg_store_int(zg_offset(s, LENGTH), i)
	return i
}
END
sed '/^pub fn zg_byte_at(/,/^}$/d' "$root/src/runtime/str.zg" | cat - length.zg >long/src/runtime/str.zg
cat >long/main.zg <<'END'
# It says that arg(0) + "b" is as long as arg(1) tells, and then joins it.
fn main() {
	s := arg(0) + "b"
	length := arg(1)
	match length {
		"new" => print str(byte_at(s, 0 - 1))
		"most" => print str(byte_at(s, 9223372036854775781))
		"more" => print str(byte_at(s, 9223372036854775782))
		_ => print str(byte_at(s, 9223372036854775807))
	}
	print s + "c"
}
END
(cd long && bin/zerg0 main.zg -o ../long_by_zerg0) || fail "zerg0 does not build the program of a long str"
(cd long && bin/zerg main.zg -o ../long_by_zerg) || fail "zerg does not build the program of a long str"
programs="long_by_zerg0 long_by_zerg"
gives 2 "runtime error: str too long" a new
gives 2 "$(printf '9223372036854775781\nruntime error: out of memory')" a most
gives 2 "$(printf '9223372036854775782\nruntime error: str too long')" a more
gives 2 "$(printf '9223372036854775807\nruntime error: str too long')" a largest
echo "ok    a str that is too long, and one without memory"

# ZG_COUNT finds each owner that str.zg would forget: without any one of its calls of zg_drop, a program that uses all
# of its functions does not end well.
mkdir forgets
cp -R bin src forgets
cat >forgets/main.zg <<'END'
# It keeps, joins, cuts, reads and compares a str that is no literal.
fn main() {
	s := arg(0) + "b"
	copy := s
	print slice(copy + s, 1, 3)
	print len(s + copy) + byte_at(s + copy, 0)
	assert arg(0) + "b" == slice(s + s, 0, 2)
}
END
strict() {
	code=0
	(cd forgets && PATH="$root/scripts/testdata/strict:$PATH" bin/zerg --no-cache main.zg -o main) || fail "zerg does not build $1"
	said=$(ASAN_OPTIONS=detect_leaks=0 forgets/main a 2>&1) || code=$?
}
strict "the program that forgets nothing"
[ "$code $said" = "0 $(printf 'ba\n101')" ] || fail "nothing is forgotten: it exits $code, and says: $said"
drops=$(grep -n '^	zg_drop(' "$root/src/runtime/str.zg" | cut -d: -f1)
[ "$(echo "$drops" | wc -l)" -eq 7 ] || fail "str.zg does not call zg_drop 7 times"
for line in $drops; do
	sed "${line}d" "$root/src/runtime/str.zg" >forgets/src/runtime/str.zg
	strict "a str.zg without its line $line"
	case "$code $said" in
	"4 "*" values never released") ;;
	*) fail "str.zg without its line $line: it exits $code, and says: $said" ;;
	esac
done
echo "ok    no owner of a str is forgotten"

# len and byte_at of a variable or of a field of one only read it. When the other argument changes it, they read what it
# was before. Each read_ function does the first, and each kept_ function the second. f_len and f_byte_at are what takes
# an owner over, and ZG_COUNT finds an owner that nothing takes.
cat >reads.zg <<'END'
struct Name {
	text: str
	size: int
	all: list[str]
}

struct Card {
	name: Name
}

enum Found {
	None
	Some(str)
}

# It changes s, and releases what s had before.
fn change(s: &mut str) -> int {
	s = f"{s}{s}"
	s = slice(s, 1, len(s))
	return 1
}

fn change_name(name: &mut Name) -> int {
	return change(name.text)
}

fn change_card(card: &mut Card) -> int {
	card = Card{name: Name{text: "-" + card.name.text, size: 0, all: []}}
	return 1
}

fn count(n: &mut int) -> int {
	n = n + 1
	return n
}

fn read_variable(s: str, i: int) -> int {
	return byte_at(s, i) + len(s)
}

fn read_field(card: Card) -> int {
	return byte_at(card.name.text, len(card.name.text) - 1)
}

fn read_mut(s: &mut str, name: &mut Name) -> int {
	return byte_at(s, len(name.text) - len(s))
}

# The names of the changed variables start as that of the str, or are another field beside it.
fn read_beside(s: str, name: &mut Name) -> int {
	mut s2 := 0
	return byte_at(s, count(s2)) + byte_at(name.text, count(name.size)) + byte_at(name.text, change(name.all[0]))
}

fn read_shadow(s: str) -> int {
	if len(s) > 0 {
		s := "x" + s
		return byte_at(s, 1)
	}
	return 0
}

fn read_taken(xs: list[str], found: Found) -> int {
	mut sum := 0
	for x in xs {
		sum = sum + byte_at(x, 0)
	}
	match found {
		Found.Some(x) if len(x) > 1 => sum = sum + byte_at(x, 1)
		_ => sum = 0
	}
	return sum + len([x for x in xs if len(x) > 0 and byte_at(x, 0) == 97])
}

fn kept_variable(given: str) -> int {
	mut s := given + "!"
	return byte_at(s, change(s))
}

fn kept_mut(s: &mut str) -> int {
	return byte_at(s, change(s))
}

fn kept_field(name: &mut Name) -> int {
	return byte_at(name.text, change(name.text))
}

fn kept_holder(name: &mut Name) -> int {
	return byte_at(name.text, change_name(name))
}

fn kept_outer(card: &mut Card) -> int {
	return byte_at(card.name.text, change_card(card))
}

fn kept_deep(s: &mut str) -> int {
	return byte_at(s, len(f"{change(s)}") + len([change(s) for c in "ab"]) - 2)
}

fn kept_item(xs: &mut list[str]) -> int {
	return byte_at(xs[0], change(xs[0])) + byte_at(xs[0], len(xs.pop()) - 1)
}

fn main() {
	# arg(0) is abc, and no s below is a literal: so a str that is released too early is freed.
	mut s := arg(0) + "d"
	mut name := Name{text: s + "e", size: 0, all: [s + "f", "g"]}
	mut card := Card{name: name}
	print [read_variable(s, 1), read_field(card), read_mut(s, name), read_beside(s, name)]
	print [read_shadow(s), read_taken([s, "b", "a" + s], Found.Some(s))]
	print [kept_variable(s), kept_mut(s), kept_field(name), kept_holder(name), kept_outer(card), kept_deep(s)]
	mut xs := [arg(0) + "1", arg(0)]
	print kept_item(xs)
	print [s, name.text, card.name.text, xs[0]]
	print name
	# A str without a name is released after it is read.
	print byte_at(s + "x", len(s)) + len(arg(0) + s)
	if arg(1) == "end" {
		print byte_at(s, len(s))
	}
}
END
bin/zerg build -c reads.zg -o reads.c || fail "zerg does not write the C of the reads"
for name in $(grep -o '^fn \(read\|kept\)_[a-z]*' reads.zg | cut -d' ' -f2); do
	# An empty line is after each function.
	awk -v start="int64_t f_$name(" 'BEGIN { RS = "" } index($0, start) == 1' reads.c >body
	case $name in
	read_*) grep -q 'zg_len(\|zg_byte_at(' body && ! grep 'f_len(\|f_byte_at(' body ;;
	*) grep -q 'zg_keep(' body && grep -q 'f_byte_at(' body && ! grep 'zg_byte_at(' body ;;
	esac || fail "$name reads its str in the wrong way: $(cat body)"
done
bin/zerg reads.zg -o reads || fail "zerg does not build the reads"
PATH="$root/scripts/testdata/strict:$PATH" bin/zerg --no-cache reads.zg -o strict_reads || fail "zerg does not build the reads with the sanitizers"
read_all='[102, 101, 98, 294]
[97, 392]
[98, 98, 98, 99, 98, 99]
147
["abcdbcdabcdcdabcdbcdabcddabcdbcdabcdcdabcdbcdabcd", "cdeabcdebcdeabcde", "-abcde", "bc1abc1"]
(text: "cdeabcdebcdeabcde", size: 1, all: ["bcdfabcdf", "g"])
172'
export ASAN_OPTIONS=detect_leaks=0 # ZG_COUNT finds what is never released
programs="reads strict_reads"
gives 0 "$read_all" abc
gives 2 "$read_all
runtime error: str index out of range" abc end
echo "ok    len and byte_at only read a variable, unless the other argument changes it"

# A shift to the left takes only what C defines, as above, and one to the right no negative int.
programs=rest
while read -r name a b result; do
	gives 0 "$result" "$name" "$a" "$b"
done <<END
and -4 -6 -8
and $min $max 0
or $min $max -1
or -4 1 -3
xor -4 $min 9223372036854775804
xor $max -1 $min
shl 1 0 1
shl 1 62 4611686018427387904
shl $max 0 $max
shl 0 63 0
shr $max 0 $max
shr $max 62 1
shr $max 63 0
END
echo "ok    the primitives that only zerg has"

# The operators that zerg0 does not read. neg and ~ take one int, and leave the other alone.
while read -r name a b result; do
	case $result in
	!*) raises "${result#!}" "$name" "$a" "$b" ;;
	*) gives 0 "$result" "$name" "$a" "$b" ;;
	esac
done <<END
** 2 10 1024
** 0 0 1
** $min 0 1
** 0 $max 0
** 1 $max 1
** -1 $max -1
** -1 9223372036854775806 1
** 2 62 4611686018427387904
** 2 63 !int overflow
** 2 $max !int overflow
** -2 62 4611686018427387904
** -2 63 $min
** -2 64 !int overflow
** -2 65 !int overflow
** -3 3 -27
** 7 22 3909821048582988049
** 7 23 !int overflow
** -8 21 $min
** 3037000499 2 9223372030926249001
** 3037000500 2 !int overflow
** -3037000500 2 !int overflow
** 2097151 3 9223358842721533951
** 2097152 3 !int overflow
** -2097152 3 $min
** $max 1 $max
** $min 1 $min
** $min 2 !int overflow
** 2 -1 !negative exponent
** 1 -1 !negative exponent
** 0 $min !negative exponent
neg 0 0 0
neg 5 0 -5
neg -5 0 5
neg $max 0 -9223372036854775807
neg -9223372036854775807 0 $max
neg $min 0 !int overflow
& 12 10 8
& -4 255 252
& -4 -6 -8
& $min -1 $min
& $min $max 0
& $max -1 $max
| 12 10 14
| -4 1 -3
| $min $max -1
| $min 0 $min
| $min 1 -9223372036854775807
^ 12 10 6
^ -4 -6 6
^ -1 $max $min
^ $min $max -1
^ $min $min 0
^ -4 $min 9223372036854775804
~ 0 0 -1
~ -1 0 0
~ 5 0 -6
~ $max 0 $min
~ $min 0 $max
<< 1 0 1
<< $min 0 $min
<< $max 0 $max
<< -7 0 -7
<< 1 62 4611686018427387904
<< 1 63 $min
<< 2 63 0
<< 3 62 -4611686018427387904
<< 3 63 $min
<< -1 63 $min
<< -1 1 -2
<< -7 2 -28
<< $max 1 -2
<< $max 63 $min
<< $min 1 0
<< $min 63 0
<< 4611686018427387904 1 $min
<< 1 64 !shift count out of range
<< 1 -1 !shift count out of range
<< 0 $max !shift count out of range
<< 0 $min !shift count out of range
>> 7 0 7
>> $min 0 $min
>> 7 1 3
>> -7 1 -4
>> -1 1 -1
>> -1 63 -1
>> $min 1 -4611686018427387904
>> $min 62 -2
>> $min 63 -1
>> $max 62 1
>> $max 63 0
>> 1 64 !shift count out of range
>> 1 -1 !shift count out of range
>> 0 $max !shift count out of range
>> 0 $min !shift count out of range
END
echo "ok    the other operators of an int"

# The operators of unsigned.zg, in a program for each of its types, and the primitives of a uint.
cat >unsigned.zg <<'EOF'
# It prints arg(1) and arg(2) under the operation arg(0), for two numbers of the type TYPE. A shift takes an int as
# arg(2).

import "more"

fn main() {
	name := arg(0)
	a := TYPE(unsigned(arg(1)))
	mut b := TYPE(0)
	mut count := 0
	if name == "<<" or name == ">>" or name == "shl" or name == "shr" {
		count = number(arg(2))
	} else {
		b = TYPE(unsigned(arg(2)))
	}
	mut result := TYPE(0)
	match name {
		"+" => result = a + b
		"-" => result = a - b
		"*" => result = a * b
		"//" => result = a // b
		"%" => result = a % b
		"**" => result = a ** b
		"&" => result = a & b
		"|" => result = a | b
		"^" => result = a ^ b
		"~" => result = ~a
		"<<" => result = a << count
		">>" => result = a >> count
		"add" => result = TYPE(more.uint_add(uint(a), uint(b)))
		"sub" => result = TYPE(more.uint_sub(uint(a), uint(b)))
		"mul" => result = TYPE(more.uint_mul(uint(a), uint(b)))
		"div" => result = TYPE(more.uint_div(uint(a), uint(b)))
		"mod" => result = TYPE(more.uint_mod(uint(a), uint(b)))
		"and" => result = TYPE(more.uint_and(uint(a), uint(b)))
		"or" => result = TYPE(more.uint_or(uint(a), uint(b)))
		"xor" => result = TYPE(more.uint_xor(uint(a), uint(b)))
		"shl" => result = TYPE(more.uint_shl(uint(a), count))
		"shr" => result = TYPE(more.uint_shr(uint(a), count))
	}
	print str(uint(result))
}

fn unsigned(s: str) -> uint {
	mut n := uint(0)
	for i in 0..len(s) {
		n = n * 10 + uint(byte_at(s, i) - 48)
	}
	return n
}

EOF
sed -n '/^# The int that s is/,$p' main.zg >>unsigned.zg
for type in uint byte rune; do
	sed "s/TYPE/$type/g" unsigned.zg >"of_$type.zg"
	bin/zerg "of_$type.zg" -o "of_$type" || fail "zerg does not build the program of a $type"
done

# C computes a uint without a sign, and drops what is above its 64 bits.
umax=18446744073709551615
count="count"
uhalf=9223372036854775808
programs=of_uint
while read -r name a b result; do
	gives 0 "$result" "$name" "$a" "$b"
done <<END
add $max 1 $uhalf
add $umax 1 0
sub $umax 1 18446744073709551614
sub 0 1 $umax
mul 4294967296 4294967295 18446744069414584320
mul $umax 2 18446744073709551614
div $umax 2 $max
div $umax $umax 1
mod $umax 10 5
mod $uhalf $umax $uhalf
and $umax $uhalf $uhalf
or $max $uhalf $umax
xor $umax $max $uhalf
shl 1 63 $uhalf
shl $umax 1 18446744073709551614
shl $umax 0 $umax
shr $umax 63 1
shr $umax 0 $umax
END
echo "ok    the primitives of a uint"

# operators <type> <bits> <its largest value> <that - 1> <2 ** (bits - 1)>: proves each operator on the type
operators() {
	type=$1
	width=$2
	top=$3
	next=$4
	half=$5
	programs=of_$type
	while read -r name a b result; do
		case $result in
		!*) raises "${result#!}" "$name" "$a" "$b" ;;
		*) gives 0 "$result" "$name" "$a" "$b" ;;
		esac
	done <<END
+ 2 3 5
+ $top 0 $top
+ 0 $top $top
+ $next 1 $top
+ $top 1 !$type overflow
+ 1 $top !$type overflow
+ $top $top !$type overflow
+ $half $half !$type overflow
- 3 2 1
- $top 0 $top
- $top 1 $next
- $top $top 0
- 0 0 0
- 0 1 !$type overflow
- 0 $top !$type overflow
- $next $top !$type overflow
* 3 4 12
* 0 $top 0
* $top 0 0
* $top 1 $top
* 1 $top $top
* $half 2 !$type overflow
* 2 $half !$type overflow
* $top $top !$type overflow
// 7 2 3
// $top 1 $top
// $top $top 1
// $next $top 0
// 7 0 !division by zero
// 0 0 !division by zero
// $top 0 !division by zero
% 7 2 1
% $top 2 1
% $top $top 0
% $next $top $next
% 7 0 !division by zero
% $top 0 !division by zero
** 0 0 1
** $top 0 1
** $top 1 $top
** 0 $top 0
** 1 $top 1
** 3 5 243
** 2 $((width - 1)) $half
** 2 $width !$type overflow
** 3 $width !$type overflow
** 2 $top !$type overflow
** $top 2 !$type overflow
& 12 10 8
& $top $half $half
| 12 10 14
| $next 1 $top
^ 12 10 6
^ $top 1 $next
^ $top $top 0
~ 0 0 $top
~ $top 0 0
~ 1 0 $next
<< 1 0 1
<< $top 0 $top
<< $top 1 $next
<< 1 $((width - 1)) $half
<< $top $((width - 1)) $half
<< $half 1 0
<< 1 $width !shift count out of range
<< 1 -1 !shift count out of range
<< 0 $max !shift count out of range
<< 0 $min !shift count out of range
>> 7 0 7
>> 7 1 3
>> $top 0 $top
>> $top $((width - 1)) 1
>> $half $((width - 1)) 1
>> 1 $width !shift count out of range
>> 1 -1 !shift count out of range
>> 0 $max !shift count out of range
>> 0 $min !shift count out of range
END
}
operators uint 64 $umax 18446744073709551614 $uhalf
operators byte 8 255 254 128
operators rune 32 4294967295 4294967294 2147483648
echo "ok    the operators of a uint, a byte and a rune"

# zerg does not ask cc to optimize, so a step for each value would make an operator of the runtime slow: it is one
# expression.
bin/zerg build -c rest.zg -o rest.c || fail "zerg does not write the C of the operators"
sed -n '/^int64_t zg_and(int64_t v_a, int64_t v_b) {/,$p' rest.c >bits.c
grep -qF 'return (v_a & v_b);' bits.c || fail "zg_and is no single expression: $(sed '/^}/q' bits.c)"
for name in zg_add_unsigned zg_byte_at f_byte_at; do
	grep -q "^u*int64_t $name(" bits.c || fail "$name is not after bits.zg"
done
grep '^\(u*int64_t \|bool \|void \*\)t[0-9]* =' bits.c >steps &&
	fail "bits.zg, unsigned.zg and str.zg have steps in C: $(cat steps)"
echo "ok    bits.zg, unsigned.zg and str.zg have no step in C"

# Every primitive that zerg knows is in the files above, and unknown to a program.
sed -n '/^pub const RUNTIME/,/^)/p' "$root/src/compiler/scope.zg" |
	grep -o 'zg_[a-z_]*' | grep -v '^zg_\(read\|write\|find\)' | sort >known
cat functions more steps.zg "$root/src/runtime/str.zg" | grep -v '^#' | grep -o 'zg_[a-z_]*' |
	grep -v '^zg_\(new_str\|str_of\|keep\|drop\|join\|same\|len\|byte_at\)$' | sort -u | cmp - known || fail "the primitives of scope.zg are not those of this test"
while read -r name; do
	args="1, 2"
	[ "$name" != zg_raise ] || args='"a", "b", "c"'
	printf 'fn main() {\n\t%s(%s)\n}\n' "$name" "$args" >wrong.zg
	code=0
	bin/zerg wrong.zg -o wrong >said 2>&1 || code=$?
	[ "$code" = 1 ] || fail "$name in a program: zerg exits $code, and says: $(cat said)"
	head -1 said | grep -q "^wrong.zg:2:2: $name is not .*\[E[0-9]*\]$" || fail "$name in a program: zerg says: $(cat said)"
	[ ! -e wrong ] || fail "$name in a program: zerg writes a program"
done <known
for type in place address; do
	printf 'fn f(at: %s) {\n\t_ := at\n}\n\nfn main() {\n}\n' "$type" >wrong.zg
	code=0
	bin/zerg wrong.zg -o wrong >said 2>&1 || code=$?
	[ "$code" = 1 ] || fail "$type in a program: zerg exits $code, and says: $(cat said)"
	head -1 said | grep -q "^wrong.zg:1:10: $type is not a type" || fail "$type in a program: zerg says: $(cat said)"
done
echo "ok    no program can call a primitive, or has a place or an address"
