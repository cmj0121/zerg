#!/bin/sh
# SPDX-License-Identifier: MIT
# Copyright (c) 2026 cmj

# Proves that zerg takes an object file from its cache only when nothing that it comes from has changed, that the
# cache changes no result, also when it is damaged, shared or not writable, and that it keeps its size. The cache is
# in a home of the test. It runs from the root of the repository, after make build.
set -eu
unset ZERG_DEBUG_CC # as a user runs zerg

root=$(pwd -P)
zerg=$root/bin/zerg
real=$(command -v cc)
export real
dir=$(mktemp -d)
dir=$(cd "$dir" && pwd -P)
trap 'rm -rf "$dir"' EXIT
cd "$dir"
mkdir bin home work
export HOME="$dir/home" TEST="$dir"
cache=$HOME/.cache/zerg

fail() {
	echo "FAIL  $1" >&2
	exit 1
}

# cc_is <flag>: a cc with the flag, which notes the number of each file that it compiles, in the order of the imports
cc_is() {
	cat >bin/cc <<END
#!/bin/sh
for out; do :; done
case " \$* " in
*" --version "*) exec cat "\$TEST/version" ;;
*" -c "*) printf '%s ' "\$(basename "\$out" .o)" >>"\$TEST/ran" ;;
esac
exec "\$real" $1 "\$@"
END
	chmod +x bin/cc
}
echo "cc 1" >version
cc_is -O0
PATH="$dir/bin:$PATH"

# compiles <what> <numbers> [option]: a build compiles just these files, and its program is right
compiles() {
	: >ran
	rm -f work/main
	"$zerg" ${3:-} work/main.zg -o work/main >said 2>&1 || fail "$1: zerg exits $?, and says: $(cat said)"
	[ ! -s said ] || fail "$1: zerg says: $(cat said)"
	[ "$(cat ran)" = "$2" ] || fail "$1: cc compiles $(cat ran)and not $2"
	[ "$(work/main)" = "$want" ] || fail "$1: the program prints: $(work/main)"
	echo "ok    $1"
}

# state: every file of the cache, with its sum
state() {
	find "$cache" -type f -exec cksum {} + 2>/dev/null | sort
}

# The files are 0 for shape, 1 for strings, 2 for text, 3 for main, and 4 for int.zg, 5 for bits.zg, 6 for
# unsigned.zg, 7 for float.zg, 8 for str.zg and 9 for box.zg of the runtime.
shape() {
	printf 'pub fn name(%s) -> str {\n\treturn "%s"\n}\n' "$1" "$2" >work/shape.zg
}
text() {
	printf 'import "strings"\nimport "pkg:shape"\n\npub fn at() -> int {\n\treturn strings.find(shape.name(%s), "r", 0)%s\n}\n%s' \
		"$1" "$2" "$3" >work/text.zg
}
main() {
	printf 'import "pkg:shape"\nimport "pkg:text"\n\nfn main() {\n\tprint shape.name(%s) + str(text.at())\n}\n' "$1" >work/main.zg
}
shape "" square
text "" "" ""
main ""

want=square4
compiles "--no-cache" "0 1 2 3 4 5 6 7 8 9 " --no-cache
[ ! -e "$HOME/.cache" ] || fail "--no-cache: zerg writes a cache"
compiles "the first build" "0 1 2 3 4 5 6 7 8 9 "
[ "$(ls "$cache" | sed 's/-[0-9a-f]\{16\}$/-hash/')" = work-hash ] || fail "the folder: it is $(ls "$cache")"
[ "$(ls "$cache"/* | sed 's/^[0-9a-f]\{16\}//' | sort | uniq -c | tr -s ' ')" = " 10 .c
 10 .o" ] || fail "the files: they are $(ls "$cache"/*)"
compiles "nothing changes" ""
state >before
compiles "--no-cache with a cache" "0 1 2 3 4 5 6 7 8 9 " --no-cache
state | cmp before - || fail "--no-cache: zerg changes the cache"

shape "" circle
want=circle2
compiles "the body of a function" "0 "
shape "" square
want=square4
compiles "the body that it had before" ""
text "" " + 1" ""
want=square5
compiles "the body of a function that uses others" "2 "
printf '\nfn more() {\n}\n' >>work/text.zg
compiles "a function that is not pub" "2 "
printf '\npub fn most() {\n}\n' >>work/text.zg
compiles "a new pub function" "2 3 "
shape "n: int" square
text 1 "" ""
main 1
want=square4
compiles "another signature" "0 1 2 3 "
compiles "nothing changes again" ""

# What is not in the sources.
zerg=$root/bin/zerg1
compiles "another zerg that writes the same C" "0 1 2 3 4 5 6 7 8 9 "
mkdir -p own/bin own/src
cp "$root/bin/zerg" own/bin/zerg
cp -R "$root/src/runtime" "$root/src/std" own/src
zerg=$dir/own/bin/zerg
compiles "another folder of zerg" "0 1 2 3 4 5 6 7 8 9 "
echo "// changed" >>own/src/runtime/zerg.h
compiles "another zerg.h" "0 1 2 3 4 5 6 7 8 9 "
text 1 " + 1" ""
want=square5
compiles "a sum" "2 "
sed 's/^	return zg_unchecked_add(a, b)$/	return zg_unchecked_add(zg_unchecked_add(a, b), 1)/' \
	"$root/src/runtime/int.zg" >own/src/runtime/int.zg
want=square6
compiles "another int.zg" "4 "
sed 's/count > 63/count > 62/' "$root/src/runtime/bits.zg" >own/src/runtime/bits.zg
compiles "another bits.zg" "5 "
sed 's/count > 63/count > 62/' "$root/src/runtime/unsigned.zg" >own/src/runtime/unsigned.zg
compiles "another unsigned.zg" "6 "
sed 's/if b == 0\.0 {/if 0.0 == b {/' "$root/src/runtime/float.zg" >own/src/runtime/float.zg
compiles "another float.zg" "7 "
sed 's/^	return length$/	return zg_unchecked_add(length, 0)/' "$root/src/runtime/str.zg" >own/src/runtime/str.zg
compiles "another str.zg" "8 "
sed 's/^		if waits == 0 {$/		if waits < 1 {/' "$root/src/runtime/box.zg" >own/src/runtime/box.zg
compiles "another box.zg" "9 "
text 1 "" ""
want=square4
zerg=$root/bin/zerg
compiles "the first zerg" ""
echo "cc 2" >version
compiles "another version of cc" "0 1 2 3 4 5 6 7 8 9 "
echo "cc 1" >version
compiles "the version before" ""
cc_is "-O1 -DMORE"
compiles "another flag of cc" "0 1 2 3 4 5 6 7 8 9 "
export CPATH="$dir/work"
compiles "another CPATH" "0 1 2 3 4 5 6 7 8 9 "
unset CPATH
compiles "the CPATH before" ""

# Another project of the same name has a cache of its own.
mkdir other
cp -R work other/work
: >ran
"$zerg" other/work/main.zg -o other/main || fail "another project: zerg exits $?"
[ "$(cat ran)" = "0 1 2 3 4 5 6 7 8 9 " ] || fail "another project: cc compiles $(cat ran)"
[ "$(ls "$cache" | wc -l)" -eq 2 ] || fail "another project: the folders are $(ls "$cache")"
echo "ok    another project of the same name"

# same <what> <argument>...: zerg with the cache, when it is empty and when it is full, does what it does without
same() {
	what=$1 word=$2
	shift 2
	rm -rf "$cache"
	for turn in none empty full; do
		option=
		[ $turn != none ] || option=--no-cache
		code=0
		(cd work && "$zerg" "$word" $option "$@") >$turn.out 2>$turn.err || code=$?
		echo "exit $code" >>$turn.err
		cmp none.out $turn.out || fail "$what: the output with a cache is another one: $turn"
		cmp none.err $turn.err || fail "$what: the errors with a cache are others: $turn"
	done
	echo "ok    $what"
}
printf 'fn main() {\n\tprint arg(0) + "|" + arg(1)\n\tfail("no")\n}\n' >work/fails.zg
same "zerg run, and a program that fails" run fails.zg --no-cache b
[ "$(cat full.out)" = "--no-cache|b" ] || fail "zerg run: the program gets $(cat full.out)"
printf 'fn main() {\n\tassert arg(0) == "a"\n}\n' >work/assert.zg
same "an assert that fails" run assert.zg b
printf 'import "pkg:shape"\n\nfn main() {\n\tprint shape.name(nothing)\n}\n' >work/wrong.zg
same "a program that zerg refuses" build wrong.zg -o wrong
[ ! -e "$cache" ] || fail "a program that zerg refuses: it is in the cache"
printf 'fn test_right() {\n\tassert at() == 4\n}\n\nfn test_wrong() {\n\tassert at() == 5\n}\n' >work/text_test.zg
same "zerg test" test
same "zerg test of a file" test text.zg
: >ran
(cd work && ! "$zerg" test text.zg >/dev/null 2>&1) || fail "zerg test: it exits 0"
[ ! -s ran ] || fail "zerg test: cc compiles $(cat ran)"
rm work/text_test.zg

# Each file of a full cache is damaged in turn, and the next build repairs it.
rm -rf "$cache"
compiles "a new cache" "0 1 2 3 4 5 6 7 8 9 "
for file in "$cache"/*/*; do
	for how in empty short other; do
		case $how in
		empty) : >"$file" ;;
		short) head -c 100 "$file" >part && cat part >"$file" ;;
		other) printf X | dd of="$file" bs=1 seek=60 conv=notrunc 2>/dev/null ;;
		esac
		: >ran
		"$zerg" work/main.zg -o work/main || fail "a damaged file: zerg exits $?"
		[ "$(work/main)" = "$want" ] || fail "a damaged file: the program prints: $(work/main)"
		[ "$(wc -w <ran)" -eq 1 ] || fail "a damaged file, $how: cc compiles $(cat ran)"
	done
done
compiles "every damaged file is repaired" ""

# Builds at once, while the cache is taken away under them.
rm -rf "$cache"
pids=
for n in 1 2 3 4 5 6 7 8; do
	(
		for turn in 1 2 3; do
			[ $((n * turn % 5)) != 0 ] || rm -rf "$cache" 2>/dev/null || :
			"$zerg" work/main.zg -o "at$n" && [ "$("./at$n")" = "$want" ] || exit 1
		done
	) &
	pids="$pids $!"
done
for pid in $pids; do
	wait "$pid" || fail "builds at once: one of them is wrong"
done
"$zerg" work/main.zg -o work/main || fail "builds at once: zerg exits $?"
compiles "the cache after builds at once" ""
[ -z "$(find "$cache" -name '*-??????' -type f)" ] || fail "builds at once: they leave $(find "$cache" -type f)"
echo "ok    builds at once"

# The largest size is 256 MiB. The files that no build used for the longest time go.
size() {
	find "$cache" -type f -exec wc -c {} \; | awk '{ n += $1 } END { print n }'
}
big() {
	mkdir -p "$cache/big"
	perl -e 'open(my $f, ">", $ARGV[0]) or die; truncate($f, 150 << 20) or die' "$cache/big/$1"
	touch -t "$2" "$cache/big/$1"
}
rm -rf "$cache"
compiles "a cache that will be full" "0 1 2 3 4 5 6 7 8 9 "
find "$cache" -type f -exec touch -t 200101010000 {} +
big old 200201010000
big new 200301010000
compiles "a full cache that has every file" ""
shape "n: int" circle
want=circle2
compiles "one more file" "0 "
[ "$(size)" -le $((256 << 20)) ] || fail "the size: it is $(size)"
[ "$(ls "$cache/big")" = new ] || fail "the size: $(ls "$cache/big") stays"
shape "n: int" square
want=square4
compiles "the files that were used stay" ""

# Without a cache to write, or to find, a build does the same and says nothing.
rm -rf "$HOME/.cache"
: >"$HOME/.cache"
compiles "a cache that cannot be made" "0 1 2 3 4 5 6 7 8 9 "
rm "$HOME/.cache"
mkdir -p "$cache"
chmod 500 "$cache"
compiles "a cache that cannot be written" "0 1 2 3 4 5 6 7 8 9 "
chmod 700 "$cache"
HOME=relative
compiles "no absolute home" "0 1 2 3 4 5 6 7 8 9 "
unset HOME
compiles "no home" "0 1 2 3 4 5 6 7 8 9 "
export HOME="$dir/home"
[ -z "$(ls -A "$cache")" ] || fail "no home: zerg writes $(ls -A "$cache")"

# Who works on a compiler sees what cc says each time.
cat >bin/cc <<'END'
#!/bin/sh
echo "a word of cc" >&2
exec "$real" "$@"
END
for turn in 1 2; do
	ZERG_DEBUG_CC=1 "$zerg" work/main.zg -o work/main >said 2>&1 || fail "ZERG_DEBUG_CC: zerg exits $?"
	[ "$(wc -l <said)" -eq 11 ] || fail "ZERG_DEBUG_CC: zerg says: $(cat said)"
done
[ -z "$(ls -A "$cache")" ] || fail "ZERG_DEBUG_CC: zerg writes $(ls -A "$cache")"
echo "ok    ZERG_DEBUG_CC"
