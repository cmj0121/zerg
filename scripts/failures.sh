#!/bin/sh
# SPDX-License-Identifier: MIT
# Copyright (c) 2026 cmj

# Proves what zerg says and does when the C compiler fails, with a cc in PATH that stands in for
# the real one, and that nothing the C compiler says gets to the user. It runs from the root of
# the repository, after make build.
set -eu
unset ZERG_DEBUG_CC # as a user runs zerg

zerg=$(pwd -P)/bin/zerg
real=$(command -v cc)
export real
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT
export HOME="$dir/home" # for the cache of zerg
cd "$dir"
mkdir bin empty work
PATH="$dir/bin:$PATH"
bug="internal error: the C compiler failed on generated code; please report this bug, with the source, at https://github.com/cmj0121/zerg/issues"

fail() {
	echo "FAIL  $1" >&2
	exit 1
}

# cc_is: the script on stdin is the cc
cc_is() {
	{
		echo '#!/bin/sh'
		cat
	} >bin/cc
	chmod +x bin/cc
}

# gives <what> <exit code> <all that zerg says> [out]: a build that fails leaves nothing behind
gives() {
	rm -rf work
	mkdir work
	echo 'fn main() {}' >work/main.zg
	code=0
	"$zerg" work/main.zg -o "${4:-work/main}" >said 2>&1 || code=$?
	[ "$code" = "$2" ] || fail "$1: zerg exits $code, and says: $(cat said)"
	[ "$(cat said)" = "$3" ] || fail "$1: zerg says: $(cat said)"
	want=main.zg
	[ "$2" != 0 ] || want="main
main.zg"
	[ "$(ls -A work)" = "$want" ] || fail "$1: zerg leaves: $(ls -A work)"
	echo "ok    $1"
}

cc_is <<'END'
echo "a word of cc"
echo "a word of cc" >&2
exit 1
END
gives "cc fails" 3 "$bug"

# The switch for those who work on a compiler. An empty one is off.
(
	export ZERG_DEBUG_CC=
	gives "cc fails, with an empty switch" 3 "$bug"
	export ZERG_DEBUG_CC=1
	gives "cc fails, and the switch is on" 3 "a word of cc
a word of cc
$bug"
)

# A program that is there already stays.
cc_is <<'END'
exec "$real" "$@"
END
"$zerg" work/main.zg -o program || fail "zerg does not compile"
cp program before
cc_is <<'END'
exit 1
END
code=0
"$zerg" work/main.zg -o program >said 2>&1 || code=$?
[ "$code" = 3 ] || fail "a program is there already: zerg exits $code"
cmp program before || fail "a program is there already: zerg changes it"
echo "ok    cc fails, and the program that is there already stays"

cc_is <<'END'
{ cat; echo "this is no C"; } | "$real" "$@"
END
gives "the C compiler refuses the C" 3 "$bug"

cc_is <<'END'
exec "$real" "$@" -lzerg_has_no_such_library
END
gives "the linker fails" 3 "$bug"

cc_is <<'END'
echo "a word of cc" >&2
kill -9 $$
END
gives "a signal ends cc" 3 "$bug"

cc_is <<'END'
{ cat; echo "#warning a word of cc"; } | "$real" "$@"
END
gives "cc warns" 0 ""
ZERG_DEBUG_CC=1 "$zerg" work/main.zg -o work/main >said 2>&1 || fail "cc warns, and the switch is on: zerg exits $?"
grep -q "a word of cc" said || fail "cc warns, and the switch is on: zerg says: $(cat said)"
echo "ok    cc warns, and the switch is on"

# What is not a bug of Zerg is no internal error.
cc_is <<'END'
echo "cc: not found" >&2
exit 127
END
gives "cc runs no C compiler" 1 "no C compiler: cc is not found"
(
	PATH="$dir/empty:/nowhere"
	code=0
	"$zerg" "$dir/work/main.zg" -o "$dir/none" >said 2>&1 || code=$?
	[ "$code" = 1 ] || fail "no cc: zerg exits $code"
	read -r line <said
	[ "$line" = "no C compiler: cc is not found" ] || fail "no cc: zerg says: $line"
)
echo "ok    no cc"
gives "the folder of the program is not there" 2 "runtime error: work/none/main: No such file or directory" work/none/main
