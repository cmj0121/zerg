#!/bin/sh
# SPDX-License-Identifier: MIT
# Copyright (c) 2026 cmj

# Checks Zerg's own sources with zerg lint: the compiler, and each example. It checks every program, also after one with
# a warning, and only then says how many are wrong and fails. It leaves out src/std, whose files have no main, and
# testdata, whose programs are often wrong on purpose. It runs from the root of the repository, after make build.
set -eu

all=0
wrong=0
for src in src/compiler/zerg.zg examples/*.zg; do
	all=$((all + 1))
	bin/zerg lint "$src" || wrong=$((wrong + 1))
done
[ "$wrong" = 0 ] || {
	echo "FAIL  zerg lint: $wrong of $all programs have a warning or an error" >&2
	exit 1
}
echo "ok    zerg lint: $all programs have no warning"
