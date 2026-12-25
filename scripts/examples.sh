#!/bin/sh
# SPDX-License-Identifier: MIT
# Copyright (c) 2026 cmj

# Proves that every example in examples/ prints exactly what its .out says, with nothing on stderr, and exits with 0.
# It runs from the root of the repository, after make build.
set -eu

root=$(pwd -P)
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT

fail() {
	echo "FAIL  $1" >&2
	exit 1
}

for out in examples/*.out; do
	[ -e "$out" ] || continue
	name=$(basename "$out" .out)
	[ -e "examples/$name.zg" ] || fail "$name: it has a .out without a .zg"
done

for src in examples/*.zg; do
	[ -e "$src" ] || continue
	name=$(basename "$src" .zg)
	[ -e "examples/$name.out" ] || fail "$name: it has a .zg without a .out"
	"$root/bin/zerg" "$src" -o "$dir/$name" >"$dir/err" 2>&1 || fail "$name: zerg does not compile it: $(cat "$dir/err")"
	code=0
	(cd "$dir" && "./$name" >out 2>err </dev/null) || code=$?
	[ "$code" = 0 ] || fail "$name: it exits $code, and says: $(cat "$dir/err")"
	[ ! -s "$dir/err" ] || fail "$name: it writes on stderr: $(cat "$dir/err")"
	cmp -s "$dir/out" "examples/$name.out" || fail "$name: it prints what its .out does not say: $(cat "$dir/out")"
	echo "ok    $name"
done
