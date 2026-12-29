#!/bin/sh
# SPDX-License-Identifier: MIT
# Copyright (c) 2026 cmj

# Proves that zerg run does what zerg build and then the program do, that the program gets its arguments and
# gives its exit code as they are, and that nothing is left behind, also after Ctrl-C. It runs from the root
# of the repository, after make build.
set -eu
unset ZERG_DEBUG_CC # as a user runs zerg

zerg=$(pwd -P)/bin/zerg
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT
export HOME="$dir/home" # for the cache of zerg
cd "$dir"
mkdir bin tmp work
path=$PATH
TMPDIR=$dir/tmp
export TMPDIR

fail() {
	echo "FAIL  $1" >&2
	exit 1
}

# clean <what>: nothing is left in the folder for temporary files, nor in the current one
clean() {
	[ -z "$(ls -A tmp)" ] || fail "$1: it leaves: $(ls -A tmp)"
	[ -z "$(find . -name '.zerg-*')" ] || fail "$1: it leaves: $(find . -name '.zerg-*')"
	echo "ok    $1"
}

# same <what> <source> [argument...]: zerg run says, prints and exits as zerg build and then the program do
same() {
	what=$1 source=$2
	shift 2
	rm -f work/built
	want=0
	"$zerg" build "$source" -o work/built >want.out 2>want.err || want=$?
	[ ! -e work/built ] || ./work/built "$@" <input >want.out 2>want.err || want=$?
	code=0
	"$zerg" run "$source" "$@" <input >said.out 2>said.err || code=$?
	[ "$code" = "$want" ] || fail "$what: zerg run exits $code, not $want, and says: $(cat said.err)"
	cmp want.out said.out || fail "$what: zerg run prints something else"
	cmp want.err said.err || fail "$what: zerg run says something else"
	clean "$what"
}

echo "a line of input" >input
printf 'import "io"\n\nfn main() {\n\tprint arg(0) + "|" + arg(1) + "|" + arg(2)\n\tprint io.read_file("/dev/stdin")\n\tprint io.read_file("input")\n}\n' >work/good.zg
same "a program" work/good.zg "a b" "" -o
printf 'fn main() {\n\tprint 1\n\tfail("no")\n}\n' >work/fails.zg
same "a program that fails" work/fails.zg
printf 'fn main() {\n\tassert arg(0) == "a"\n}\n' >work/assert.zg
same "an assert that fails" work/assert.zg b
cp work/assert.zg 'work/a\é"0.zg'
same "an assert in a file with a strange name" 'work/a\é"0.zg' b
grep -qF 'a\é"0.zg:2:2: assert failed: ' said.err || fail "an assert in a file with a strange name: it says: $(cat said.err)"
printf 'fn main() {\n\tprint nothing\n}\n' >work/bad.zg
same "a program that zerg refuses" work/bad.zg
same "a source that is not there" work/none.zg

# cc_is: the script on stdin is the cc
cc_is() {
	{
		echo '#!/bin/sh'
		cat
	} >bin/cc
	chmod +x bin/cc
}
PATH="$dir/bin:$path"

cc_is <<'END'
exit 1
END
same "cc fails" work/good.zg
cc_is <<'END'
exit 127
END
same "no C compiler" work/good.zg

# From here on cc gives the script program in place of the program, which can tell what Zerg cannot.
cc_is <<'END'
for out; do :; done
cp program "$out"
END
program_is() {
	{
		echo '#!/bin/sh'
		cat
	} >program
	chmod +x program
}

program_is <<'END'
echo "$#"
for a; do printf '<%s>\n' "$a"; done
END
wrong=$(printf 'a\377')
"$zerg" run work/good.zg "" "a  b" -o --help "*" "a
b" "$wrong" "" >said || fail "the arguments: zerg run exits $?"
printf '8\n<>\n<a  b>\n<-o>\n<--help>\n<*>\n<a\nb>\n<a\377>\n<>\n' | cmp - said || fail "the arguments: $(cat said)"
clean "the arguments"
[ "$("$zerg" run work/good.zg)" = 0 ] || fail "no argument: the program gets one"
clean "no argument"

for want in 0 1 3 127 255; do
	echo "exit $want" | program_is
	code=0
	"$zerg" run work/good.zg >said 2>&1 || code=$?
	[ "$code" = "$want" ] || fail "the exit code $want: zerg run exits $code"
	[ ! -s said ] || fail "the exit code $want: zerg run says: $(cat said)"
	clean "the exit code $want"
done
for number in 6 9 15; do
	echo "kill -$number \$\$" | program_is
	code=0
	"$zerg" run work/good.zg >said 2>&1 || code=$?
	[ "$code" = $((128 + number)) ] || fail "the signal $number: zerg run exits $code"
	clean "the signal $number"
done

# signals <what> <signal> <group or zerg> <exit code> <all that is said>: sends the signal once the file ready is
# there, to the group of processes as a terminal does, or to zerg alone
signals() {
	rm -f ready
	code=0
	perl -e '
		my ($signal, $to, @command) = @ARGV;
		my $pid = fork();
		if ($pid == 0) {
			setpgrp(0, 0);
			$SIG{$signal} = "DEFAULT";
			exec @command;
		}
		for (my $i = 0; !-e "ready" && $i < 200; $i++) { select(undef, undef, undef, 0.05) }
		kill($signal, $to eq "group" ? -$pid : $pid);
		$SIG{ALRM} = sub { kill("KILL", -$pid) };
		alarm 20;
		waitpid($pid, 0);
		exit($? & 127 ? 99 : $? >> 8);
	' "$2" "$3" "$zerg" run work/good.zg >said 2>&1 || code=$?
	[ -e ready ] || fail "$1: it never starts, and says: $(cat said)"
	[ "$code" = "$4" ] || fail "$1: zerg run exits $code, and says: $(cat said)"
	[ "$(cat said)" = "$5" ] || fail "$1: zerg run says: $(cat said)"
	clean "$1"
}

program_is <<'END'
: >ready
exec sleep 60
END
signals "Ctrl-C" INT group 130 ""
signals "a SIGTERM for zerg alone" TERM zerg 143 ""
program_is <<'END'
trap 'echo bye; exit 7' INT
: >ready
while :; do sleep 0.1; done
END
signals "Ctrl-C, which the program takes" INT group 7 "bye"

cc_is <<'END'
for out; do :; done
echo half >"$out"
: >ready
exec sleep 60
END
signals "Ctrl-C while cc runs" INT group 130 ""
