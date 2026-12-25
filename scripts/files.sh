#!/bin/sh
# SPDX-License-Identifier: MIT
# Copyright (c) 2026 cmj

# Proves that io.write_file writes a file as a whole or changes nothing, and what it keeps of a
# file that is there. Also that io.read_bytes gives every byte of a file, and that nothing from outside of
# a program becomes a str when it is not UTF-8. It runs from the root of the repository, after make build.
set -eu

root=$(pwd -P)
dir=$(mktemp -d)
trap 'chmod -R u+rwx "$dir"; rm -rf "$dir"' EXIT
cd "$dir"
umask 022

fail() {
	echo "FAIL  $1" >&2
	exit 1
}

# write <path> <source>: writes what the source holds to path
printf 'import "io"\n\nfn main() {\n\tio.write_file(arg(0), io.read_file(arg(1)))\n}\n' >write.zg
"$root/bin/zerg" write.zg -o write || fail "zerg does not compile"

awk 'BEGIN { for (i = 0; i < 20000; i++) print "line", i, "\303\251" }' >big
printf 'a\0b\r\n\303\251' >bytes
: >empty
echo old >old

# builds <name> <statements>: a program that imports io
builds() {
	printf 'import "io"\n\nfn main() {\n%b\n}\n' "$2" >"$1.zg"
	"$root/bin/zerg" "$1.zg" -o "$1" || fail "zerg does not compile $1.zg"
}

# reads <what> <file>: io.read_bytes gives each byte of it
builds bytes_of '\tfor b in io.read_bytes(arg(0)) {\n\t\tprint b\n\t}'
reads() {
	./bytes_of "$2" >said || fail "read $1: the program exits $?"
	od -An -v -tu1 "$2" | tr -s ' ' '\n' | sed '/^$/d' | cmp - said || fail "read $1: it gives something else"
	echo "ok    read $1"
}
printf %b "$(awk 'BEGIN { for (i = 0; i < 256; i++) printf "\\0%03o", i }')" >every
[ "$(wc -c <every | tr -d ' ')" = 256 ] || fail "printf does not write every byte"
reads "every byte there is" every
reads "an empty file" empty
reads "a file of many blocks" big
reads "a program" write

# raises <what> <reason> <command>...
raises() {
	what=$1 reason=$2
	shift 2
	code=0
	"$@" >said 2>&1 || code=$?
	[ "$code" = 2 ] || fail "$what: the program exits $code, and says: $(cat said)"
	[ "$(cat said)" = "runtime error: $reason" ] || fail "$what: the program says: $(cat said)"
	echo "ok    $what"
}
builds text_of '\ta := io.read_file(arg(0))\n\tprint arg(1)'
raises "a file that is not UTF-8" "every: is not UTF-8" ./text_of every
raises "an argument that is not UTF-8" "an argument is not UTF-8" ./text_of old "$(printf 'a\377')"
[ "$(./text_of old "$(printf '\303\251')" "$(printf '\377')")" = "$(printf '\303\251')" ] ||
	fail "an argument that is not used is read"
builds folder_of '\tprint program_folder()'
wrong=$(printf 'a\377')
if mkdir "$wrong" 2>/dev/null; then # macOS has no such folder
	cp folder_of "$wrong/"
	raises "a program in a folder that is not UTF-8" "the program folder is not UTF-8" "./$wrong/folder_of"
fi

# start: every test has a folder of its own
start() {
	rm -rf work
	mkdir work
}

# mode <file>: its type and permissions, as ls shows them
mode() {
	ls -l "$1" | cut -c1-10
}

# holds <what> <file> <source> <mode> <all names in work>
holds() {
	cmp "$2" "$3" || fail "$1: the file holds something else"
	[ "$(mode "$2")" = "$4" ] || fail "$1: the mode is $(mode "$2")"
	leaves "$1" "$5"
	echo "ok    $1"
}

leaves() {
	[ "$(ls -A work | tr '\n' ' ')" = "$2 " ] || fail "$1: it leaves: $(ls -A work)"
}

# refuses <what> <path> <reason>: the program raises, and says only why
refuses() {
	code=0
	./write "$2" big >said 2>&1 || code=$?
	[ "$code" = 2 ] || fail "$1: the program exits $code, and says: $(cat said)"
	[ "$(cat said)" = "runtime error: $2: $3" ] || fail "$1: the program says: $(cat said)"
}

for source in big bytes empty; do
	start
	./write work/a "$source"
	holds "a new file, from $source" work/a "$source" -rw-r--r-- a
	./write work/a old
	./write work/a "$source"
	holds "a file that is there, from $source" work/a "$source" -rw-r--r-- a
done

start
(cd work && ../write a ../big)
holds "a path without a folder" work/a big -rw-r--r-- a
./write "$dir/work/a" old
holds "a path from the root" work/a old -rw-r--r-- a
(umask 077 && ./write work/b old)
holds "the umask, for a new file" work/b old -rw------- "a b"

for bits in 600:-rw------- 755:-rwxr-xr-x 666:-rw-rw-rw-; do
	start
	cp old work/a
	chmod "${bits%%:*}" work/a
	(umask 077 && ./write work/a big)
	holds "the permissions ${bits%%:*} stay" work/a big "${bits#*:}" a
done

start
mkdir work/to
cp old work/to/a
chmod 640 work/to/a
ln -s to/a work/second
ln -s "$dir/work/second" work/first
./write work/first big
[ -L work/first ] && [ -L work/second ] || fail "links: a link is replaced"
[ "$(ls -A work/to)" = a ] || fail "links: it leaves: $(ls -A work/to)"
holds "a link to a link in another folder" work/to/a big -rw-r----- "first second to"
rm work/to/a
./write work/first old
[ -L work/first ] && [ -L work/second ] || fail "links: a link is replaced"
holds "a link to a file that is not there yet" work/to/a old -rw-r--r-- "first second to"

# From here on every write fails: what is there stays, and nothing is added.
start
cp old work/a
(
	trap '' XFSZ
	ulimit -f 8
	refuses "a write that fails" work/a "File too large"
	refuses "a write that fails" work/b "File too large"
)
holds "a write that fails" work/a old -rw-r--r-- a
(
	ulimit -f 8
	refuses "a limit that sends a signal" work/a "File too large"
)
holds "a limit that sends a signal" work/a old -rw-r--r-- a

refuses "a folder" work "is not a file"
refuses "a device" /dev/null "is not a file"
[ -c /dev/null ] || fail "a device: it is replaced"
refuses "an empty path" "" "No such file or directory"
refuses "no folder" work/none/a "No such file or directory"
refuses "a file as a folder" work/a/b "Not a directory"
holds "a path that is no file" work/a old -rw-r--r-- a

ln -s b work/c
ln -s c work/b
code=0
./write work/b big >said 2>&1 || code=$?
[ "$code" = 2 ] || fail "links without an end: the program exits $code"
[ -L work/b ] && [ -L work/c ] || fail "links without an end: a link is replaced"
holds "links without an end" work/a old -rw-r--r-- "a b c"

[ -z "$(find . -name '.zerg-*')" ] || fail "it leaves: $(find . -name '.zerg-*')"

# Nothing is forbidden to root.
if [ "$(id -u)" != 0 ]; then
	start
	cp old work/a
	chmod 444 work/a
	refuses "a file that is read-only" work/a "Permission denied"
	holds "a file that is read-only" work/a old -r--r--r-- a
	chmod 644 work/a
	chmod 555 work
	refuses "a folder that is read-only" work/a "Permission denied"
	refuses "a folder that is read-only" work/b "Permission denied"
	holds "a folder that is read-only" work/a old -rw-r--r-- a
	chmod 755 work
fi
