#!/bin/sh
# SPDX-License-Identifier: MIT
# Copyright (c) 2026 cmj

# Proves that the primitives of the runtime do the same in the C of zerg0 and in that of zerg, and so does the
# arithmetic of src/runtime/int.zg, also with the largest and the smallest int. Then it proves the primitives and the
# operators that only zerg has, and that no program can call a primitive. It runs from the root of the repository,
# after make build.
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
grep '^\(int64_t\|bool\) t[0-9]* =' bits.c >steps && fail "bits.zg has steps in C: $(cat steps)"
echo "ok    the operators on bits have no step in C"

# Every primitive that zerg knows is in the modules above, and unknown to a program.
sed -n '/^pub const RUNTIME/,/^)/p' "$root/src/compiler/scope.zg" |
	grep -o 'zg_raise\|zg_unchecked_[a-z]*' | sort >known
grep -oh 'zg_[a-z_]*' functions more | sort | cmp - known || fail "the primitives of scope.zg are not those of this test"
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
printf 'fn f(at: place) {\n\t_ := at\n}\n\nfn main() {\n}\n' >wrong.zg
code=0
bin/zerg wrong.zg -o wrong >said 2>&1 || code=$?
[ "$code" = 1 ] || fail "place in a program: zerg exits $code, and says: $(cat said)"
head -1 said | grep -q '^wrong.zg:1:10: place is not a type' || fail "place in a program: zerg says: $(cat said)"
echo "ok    no program can call a primitive, or has a place"
