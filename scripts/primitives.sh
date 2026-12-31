#!/bin/sh
# SPDX-License-Identifier: MIT
# Copyright (c) 2026 cmj

# Proves that the primitives of the runtime do the same in the C of zerg0 and in that of zerg, and so does the
# arithmetic of src/runtime/int.zg, also with the largest and the smallest int, and that no program can call a
# primitive. It runs from the root of the repository, after make build.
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
for name in add sub mul div mod; do
	printf 'pub fn %s(a: int, b: int) -> int {\n\treturn zg_unchecked_%s(a, b)\n}\n\n' $name $name
done >functions
printf 'pub fn raise(why: str) {\n\tzg_raise(why)\n}\n' >>functions
printf '# The primitives.\n\n' | cat - functions >src/std/primitive.zg

cat >main.zg <<'END'
# It prints arg(1) and arg(2) under the operation arg(0).

import "primitive"

fn main() {
	name := arg(0)
	if name == "raise" {
		primitive.raise(arg(1))
	}
	a := number(arg(1))
	b := number(arg(2))
	mut result := 0
	match name {
		"add" => result = primitive.add(a, b)
		"sub" => result = primitive.sub(a, b)
		"mul" => result = primitive.mul(a, b)
		"div" => result = primitive.div(a, b)
		"mod" => result = primitive.mod(a, b)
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

# gives <exit code> <what it says> <argument>...: both programs do that
gives() {
	want=$1
	says=$2
	shift 2
	for program in by_zerg0 by_zerg; do
		code=0
		said=$(./$program "$@" 2>&1) || code=$?
		[ "$code" = "$want" ] || fail "$*, $program: it exits $code, and says: $said"
		[ "$said" = "$says" ] || fail "$*, $program: it says: $said"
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
gives 2 "runtime error: a reason, é" raise "a reason, é"
echo "ok    the primitives"

# The checks of int.zg. What starts with a ! is why it raises.
while read -r name a b result; do
	case $result in
	!*) gives 2 "runtime error: ${result#!}" "$name" "$a" "$b" ;;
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

# Every primitive that zerg knows is in the module above, and unknown to a program.
sed -n '/^pub const RUNTIME/,/^)/p' "$root/src/compiler/scope.zg" |
	grep -o 'zg_raise\|zg_unchecked_[a-z]*' | sort >known
grep -o 'zg_[a-z_]*' functions | sort | cmp - known || fail "the primitives of scope.zg are not those of this test"
while read -r name; do
	args="1, 2"
	[ "$name" != zg_raise ] || args='"a"'
	printf 'fn main() {\n\t%s(%s)\n}\n' "$name" "$args" >wrong.zg
	code=0
	bin/zerg wrong.zg -o wrong >said 2>&1 || code=$?
	[ "$code" = 1 ] || fail "$name in a program: zerg exits $code, and says: $(cat said)"
	head -1 said | grep -q "^wrong.zg:2:2: $name is not .*\[E[0-9]*\]$" || fail "$name in a program: zerg says: $(cat said)"
	[ ! -e wrong ] || fail "$name in a program: zerg writes a program"
done <known
echo "ok    no program can call a primitive"
