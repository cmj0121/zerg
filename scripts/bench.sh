#!/bin/sh
# SPDX-License-Identifier: MIT
# Copyright (c) 2026 cmj

# Measures how long a zerg takes to build itself, and a program of 1000 and of 2000 functions
# without cc, as the user time in seconds. It takes the zerg and the repository that it is built
# from; without them, bin/zerg and the folder it runs from.
set -eu
unset ZERG_DEBUG_CC # as a user runs zerg
unset HOME # so that zerg finds no cache

zerg=${1:-bin/zerg}
case $zerg in
/*) ;;
*) zerg=$(pwd -P)/$zerg ;;
esac
source=$(cd "${2:-.}" && pwd -P)
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT

fail() {
	echo "FAIL  $1" >&2
	exit 1
}

# A cc that comes first in PATH, and only writes the file that zerg asks for.
mkdir "$dir/cc"
cat >"$dir/cc/cc" <<'END'
#!/bin/sh
while [ $# -gt 1 ]; do
	[ "$1" != -o ] || : >"$2"
	shift
done
END
chmod +x "$dir/cc/cc"

# took <line> <command>...: prints the line and the user time of the command, cc included
took() {
	line=$1
	shift
	code=0
	perl -e '$f = shift; system(@ARGV); exit($? & 127 ? 128 + ($? & 127) : $? >> 8) if $?; @t = times; open F, ">", $f or die; printf F "%.2f\n", $t[2]' \
		"$dir/time" "$@" >"$dir/said" 2>&1 || code=$?
	[ "$code" = 0 ] || fail "$line: zerg exits $code, and says: $(cat "$dir/said")"
	printf '%-10s %s\n' "$line" "$(cat "$dir/time")"
}

took itself "$zerg" "$source/src/compiler/zerg.zg" -o "$dir/zerg"

# functions <n>: each function declares a variable and calls the one before it
functions() {
	awk -v n="$1" 'BEGIN {
		print "fn f0() {\n\tx := 0\n}"
		for (i = 1; i < n; i++) {
			printf "\nfn f%d() {\n\tx := %d\n\tf%d()\n}\n", i, i, i - 1
		}
		printf "\nfn main() {\n\tf%d()\n}\n", n - 1
	}' >"$dir/f$1.zg"
}
functions 1000
functions 2000
PATH="$dir/cc:$PATH"
took 1000 "$zerg" "$dir/f1000.zg" -o "$dir/f1000"
one=$(cat "$dir/time")
took 2000 "$zerg" "$dir/f2000.zg" -o "$dir/f2000"
two=$(cat "$dir/time")
awk -v a="$one" -v b="$two" 'BEGIN { printf "%-10s %s\n", "2000/1000", (a > 0 ? sprintf("%.2f", b / a) : "-") }'
