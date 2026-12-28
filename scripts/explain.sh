#!/bin/sh
# SPDX-License-Identifier: MIT
# Copyright (c) 2026 cmj

# Proves that each code of a refusal is explained: src/compiler, src/compiler/explain and the tables of
# docs/errors.md have the same codes, zerg explain prints the file of each one, its wrong program is refused with it,
# and its right program builds. It runs from the root of the repository, after make build.
set -eu

root=$(pwd -P)
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT

fail() {
	echo "FAIL  $1" >&2
	exit 1
}

# The codes that src/compiler refuses with, that have a file, and that each table lists and has not retired.
grep -ho '"E[0-9][0-9][0-9]"' src/compiler/*.zg | tr -d '"' | sort -u >"$dir/used"
ls src/compiler/explain | sed -n 's/^\(E[0-9][0-9][0-9]\)\.txt$/\1/p' | sort >"$dir/files"
[ "$(ls src/compiler/explain | wc -l)" -eq "$(wc -l <"$dir/files")" ] || fail "src/compiler/explain has a file that is no <code>.txt"
cmp -s "$dir/used" "$dir/files" || fail "the codes of src/compiler and of src/compiler/explain differ: $(diff "$dir/used" "$dir/files" | grep '^[<>]' | tr '\n' ' ')"
for doc in docs/errors.md docs/errors.zh-TW.md; do
	grep '^| `E[0-9][0-9][0-9]` ' "$doc" | grep -v 'retired' | cut -c4-7 | sort >"$dir/listed"
	cmp -s "$dir/used" "$dir/listed" || fail "the codes of src/compiler and of $doc differ: $(diff "$dir/used" "$dir/listed" | grep '^[<>]' | tr '\n' ' ')"
	[ "$(grep -c '^| `E[0-9][0-9][0-9]` ' "$doc")" -eq "$(grep '^| `E[0-9][0-9][0-9]` ' "$doc" | cut -c4-7 | sort -u | wc -l)" ] || fail "$doc lists a code twice"
	for code in $(grep '^| `E[0-9][0-9][0-9]` .*retired' "$doc" | cut -c4-7); do
		! grep -qx "$code" "$dir/used" || fail "$code is retired in $doc, and still used"
	done
done

# A code without a file, and a text that is no code, are refused.
for code in E000 e101 ../E101 E1011; do
	if "$root/bin/zerg" explain "$code" >/dev/null 2>"$dir/err"; then
		fail "zerg explain $code: it exits 0"
	fi
	grep -q "^no refusal has the code" "$dir/err" || fail "zerg explain $code: it says $(cat "$dir/err")"
done
echo "ok    the codes"

# build <code> <side>: builds the main.zg of the program that the file of the code has after the line <side>:, or
# runs its tests when it has a main_test.zg. The first line of err is what zerg refuses it with.
build() {
	rm -rf "$dir/$2"
	mkdir "$dir/$2"
	awk -v d="$dir/$2" -v side="$2:" '
		/^(wrong|right):$/ { on = ($0 == side); out = d "/main.zg"; next }
		on && /^file: / { out = d "/" substr($0, 7); f = out; sub(/\/[^\/]*$/, "", f); system("mkdir -p \"" f "\""); next }
		on { print > out }
	' "src/compiler/explain/$1.txt"
	# <0xNN> stands for the one byte NN, which a file of text cannot hold when it is no UTF-8.
	find "$dir/$2" -name '*.zg' -exec perl -pi -e 's/<0x([0-9a-f]{2})>/chr(hex($1))/ge' {} +
	[ -s "$dir/$2/main.zg" ] || fail "$1: it has no $2 program"
	if [ -e "$dir/$2/main_test.zg" ]; then
		(cd "$dir/$2" && "$root/bin/zerg" test main.zg) >"$dir/tests" 2>&1 && return
		sed 1d "$dir/tests" >"$dir/err"
		return 1
	fi
	(cd "$dir/$2" && "$root/bin/zerg" main.zg -o prog) >/dev/null 2>"$dir/err"
}

for code in $(cat "$dir/files"); do
	file=src/compiler/explain/$code.txt
	"$root/bin/zerg" explain "$code" >"$dir/said" || fail "$code: zerg explain exits $?"
	cmp -s "$dir/said" "$file" || fail "$code: zerg explain prints what $file does not say"
	head -n 1 "$file" | grep -q "^$code: " || fail "$code: $file does not start with $code: and the rule"
	if build "$code" wrong; then
		fail "$code: its wrong program builds"
	fi
	head -n 1 "$dir/err" | grep -q " \[$code\]\$" || fail "$code: its wrong program is refused with $(head -n 1 "$dir/err")"
	build "$code" right || fail "$code: its right program is refused with $(head -n 1 "$dir/err")"
	echo "ok    $code"
done
