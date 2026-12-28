#!/bin/sh
# SPDX-License-Identifier: MIT
# Copyright (c) 2026 cmj

# Proves that print writes a value of each type, that no text is lost however the program ends, and that
# a program that cannot write does not end well. It runs from the root of the repository, after make build.
set -eu

root=$(pwd -P)
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT
types=$(sed -n 's/^const TYPES := ":\(.*\):"$/\1/p' src/compiler/scope.zg | tr ':' ' ')
cd "$dir"

fail() {
	echo "FAIL  $1" >&2
	exit 1
}

# program <statements>: builds a program with them in its main
program() {
	printf 'fn main() {\n%b\n}\n' "$1" >a.zg
	"$root/bin/zerg" a.zg -o a || fail "zerg does not compile: $1"
}

[ -n "$types" ] || fail "scope.zg has no TYPES"
for type in $types; do
	case $type in
	int) value='-7' text=-7 ;;
	uint) value='uint(7)' text=7 ;;
	byte) value="b'a'" text=97 ;;
	rune) value="'a'" text=a ;;
	float) value='1.0' text=1.0 ;;
	bool) value='1 < 2' text=true ;;
	str) value='"a b"' text='a b' ;;
	object) value='object{}' text='()' ;;
	*) fail "$type: write here a value of the type, and what print writes" ;;
	esac
	program "\tprint $value"
	[ "$(./a)" = "$text" ] || fail "$type: it prints $(./a)"
	echo "ok    a value of the type $type"
	[ "$type" != str ] || text='"a b"'
	list="[$text, $text]"
	[ "$type" != byte ] || list=aa # the text that the bytes are
	program "\tx := $value\n\tprint [x, x]\n\tprint [[x], []]"
	[ "$(./a)" = "$(printf '%s\n[[%s], []]' "$list" "$text")" ] || fail "a list of $type: it prints $(./a)"
	echo "ok    a list of the type $type"
done

# ends <what> <exit code> <statements>: what the program printed is there, though stdout is a file
ends() {
	program "\tprint \"one\"\n\tprint \"two\"\n$3"
	code=0
	./a >out 2>err || code=$?
	[ "$code" = "$2" ] || fail "$1: it exits $code, and says: $(cat err)"
	[ "$(cat out)" = "$(printf 'one\ntwo')" ] || fail "$1: it prints: $(cat out)"
	echo "ok    $1"
}

ends "a program that ends well" 0 ""
ends "a program that fails" 1 '\tfail("no")'
ends "a program with an internal error" 3 '\tinternal_error("no")'
ends "a program that raises" 2 '\tmut n := 0\n\tn = 1 // n'

# A text of C ends at a zero byte, and a str does not.
for call in print fail internal_error; do
	program "\t$call(\"a\\\\0b\\\\r\")"
	./a >out 2>&1 || true
	before=
	[ "$call" != internal_error ] || before='internal error: '
	printf '%sa\0b\r\n' "$before" | cmp - out || fail "$call loses the text after a zero byte"
	echo "ok    $call of a zero byte"
done

program '\tprint "one"\n\tfor true {\n\t}'
rm out
./a >out &
pid=$!
tries=0
until [ -s out ] || [ "$tries" = 50 ]; do
	sleep 0.1
	tries=$((tries + 1))
done
kill -9 "$pid"
wait "$pid" 2>/dev/null || true
[ "$(cat out)" = one ] || fail "a program that is killed: it prints: $(cat out)"
echo "ok    a program that is killed"

# raises <what>: the last program exited with $code, and said why
raises() {
	[ "$code" = 2 ] || fail "$1: it exits $code"
	grep -q '^runtime error: stdout: ' err || fail "$1: it says: $(cat err)"
	echo "ok    $1"
}

program '\tprint "one"'
code=0
./a >&- 2>err || code=$?
raises "a stdout that is closed"
if [ -c /dev/full ]; then
	code=0
	./a >/dev/full 2>err || code=$?
	raises "a disk that is full"
fi

program '\tfor true {\n\t\tprint "one"\n\t}'
code=0
(
	trap '' PIPE
	./a 2>err || echo "$?" >code
) | head -n 1 >out
code=$(cat code)
raises "a reader that is gone"
