#!/bin/sh
# SPDX-License-Identifier: MIT
# Copyright (c) 2026 cmj

# Proves that the primitives of the runtime do the same in the C of zerg0 and in that of zerg, and so does the
# arithmetic of src/runtime/int.zg, also with the largest and the smallest int, and src/runtime/str.zg. Then it proves
# the primitives and the operators that only zerg has, and that no program can call a primitive. It runs from the root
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
# Of the code, zerg0 has only the operator.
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
	"<<" | ">>") values="count $3" ;;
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

pub fn f_byte_at(s: address, i: int) -> int {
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
		_ => {
			mut n := 0
			for n < 8 {
				zg_store_byte(zg_offset(half, n), zg_unchecked_add(48, n))
				n = zg_unchecked_add(n, 1)
			}
		}
	}
	zg_drop(s)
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
sed '/^pub fn f_byte_at(/,/^}$/d' "$root/src/runtime/str.zg" | cat - steps.zg >memory/src/runtime/str.zg
cat >memory/main.zg <<'END'
# arg(0) and arg(1) are 16 bytes together, in memory of their own.
fn main() {
	s := arg(0) + arg(1)
	mut i := 0
	for i <= 10 {
		print str(byte_at(s, i))
		i = i + 1
	}
	print s
}
END
(cd memory && bin/zerg0 main.zg -o ../memory_by_zerg0) || fail "zerg0 does not build the steps in memory"
(cd memory && bin/zerg main.zg -o ../memory_by_zerg) || fail "zerg does not build the steps in memory"
programs="memory_by_zerg0 memory_by_zerg"
gives 0 "$(printf '%s\n' 98 255 66 $min $max 16 97 1 0 1 0 aBcdefgh01234567)" abcdefgh ijklmnop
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
echo "ok    the functions of str.zg"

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

# zerg does not ask cc to optimize, so a step for each value would make an operator of the runtime slow: it is one
# expression.
bin/zerg build -c rest.zg -o rest.c || fail "zerg does not write the C of the operators"
sed -n '/^int64_t zg_and(int64_t v_a, int64_t v_b) {/,$p' rest.c >bits.c
grep -qF 'return (v_a & v_b);' bits.c || fail "zg_and is no single expression: $(sed '/^}/q' bits.c)"
grep -q '^int64_t f_byte_at(' bits.c || fail "str.zg is not after bits.zg"
grep '^\(int64_t \|bool \|void \*\)t[0-9]* =' bits.c >steps && fail "bits.zg and str.zg have steps in C: $(cat steps)"
echo "ok    the operators on bits and the functions of str.zg have no step in C"

# Every primitive that zerg knows is in the files above, and unknown to a program.
sed -n '/^pub const RUNTIME/,/^)/p' "$root/src/compiler/scope.zg" |
	grep -o 'zg_[a-z_]*' | grep -v '^zg_\(read\|write\|find\)' | sort >known
cat functions more steps.zg "$root/src/runtime/str.zg" | grep -v '^#\|^pub fn zg_same(' | grep -o 'zg_[a-z_]*' | sort -u | cmp - known || fail "the primitives of scope.zg are not those of this test"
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
