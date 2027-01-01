#!/bin/sh
# SPDX-License-Identifier: MIT
# Copyright (c) 2026 cmj

# Proves which tests zerg test runs and in which order, what it says of each one, how it refuses a file of tests,
# that zerg build never sees one, and that nothing is left behind, also after Ctrl-C. It runs from the root of the
# repository, after make build.
set -eu
unset ZERG_DEBUG_CC # as a user runs zerg

zerg=$(pwd -P)/bin/zerg
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT
export HOME="$dir/home" # for the cache of zerg
cd "$dir"
mkdir bin tmp work
TMPDIR=$dir/tmp
export TMPDIR
cd work

fail() {
	echo "FAIL  $1" >&2
	exit 1
}

# file <path>: writes the file, with what is on stdin, and its folder
file() {
	case $1 in */*) mkdir -p "${1%/*}" ;; esac
	cat >"$1"
}

# says <what> <exit code> [argument...]: zerg test with the arguments exits so, prints what is on stdin and leaves
# nothing
says() {
	what=$1 want=$2
	shift 2
	cat >"$dir/want"
	code=0
	"$zerg" test "$@" >"$dir/said" 2>&1 || code=$?
	[ "$code" = "$want" ] || fail "$what: zerg test exits $code, not $want, and says: $(cat "$dir/said")"
	cmp "$dir/want" "$dir/said" || fail "$what: zerg test says: $(cat "$dir/said")"
	clean "$what"
}

# clean <what>: nothing is left in the folder for temporary files, nor in the current one
clean() {
	[ -z "$(ls -A "$dir/tmp")" ] || fail "$1: it leaves: $(ls -A "$dir/tmp")"
	[ -z "$(find . -name '.zerg-*')" ] || fail "$1: it leaves: $(find . -name '.zerg-*')"
	echo "ok    $1"
}

says "no test" 1 <<'END'
no test is found: a test is a function of a _test.zg, and its name starts with test
END

file text.zg <<'END'
import "strings"

const LIMIT := 3

struct Point {
	x: int
}

enum Kind {
	Empty
	Size(int)
}

fn first(line: str) -> str {
	return slice(line, 0, 1)
}

fn main() {
	print strings.find("no main runs", "n", 0)
}
END
file text_test.zg <<'END'
import "pkg:user"
import "strings"

const MORE := LIMIT + 1

fn test_first() {
	assert first("ab") == "a"
}

fn testprivate() {
	print "not shown"
	p := Point{x: LIMIT}
	k := Kind.Size(p.x)
	assert str(k) == "Size(3)"
	assert MORE == 4
	assert user.f() == 1
	assert strings.find("ab", "b", 0) == 1
}

fn helper() -> int {
	return 0
}

fn Test_space() {
	print "shown"
	assert first(" ab") == "a"
}
END
file user.zg <<'END'
import "pkg:text"

pub fn f() -> int {
	return 1
}
END
says "one file" 1 text.zg <<'END'
ok    text_test.zg  test_first
ok    text_test.zg  testprivate
FAIL  text_test.zg  Test_space
shown
text_test.zg:26:2: assert failed: first(" ab") == "a"
  left:  " "
  right: "a"

2 passed, 1 failed
END
rm text_test.zg

# The order does not come from the system: the files are not made in the order of their names.
for path in b/x a/z a-b a/B a/a .hidden/x a/.hidden; do
	echo 'fn f() {
}' | file "$path.zg"
	echo 'fn test() {
}' | file "${path}_test.zg"
done
ln -s ../a b/link
ln -s a/z_test.zg link_test.zg
says "every file, in order" 0 <<'END'
ok    a-b_test.zg  test
ok    a/B_test.zg  test
ok    a/a_test.zg  test
ok    a/z_test.zg  test
ok    b/x_test.zg  test

5 passed, 0 failed
END
says "a file of a folder" 0 ./a/z.zg <<'END'
ok    a/z_test.zg  test

1 passed, 0 failed
END
rm -r a b a-b* .hidden link_test.zg

# However a test or a file fails, the others run.
file fails.zg <<'END'
fn deep(n: int) -> int {
	if n < 0 {
		return 0
	}
	return deep(n + 1) + 1
}
END
file fails_test.zg <<'END'
fn test_assert() {
	assert false
}

fn test_raise() {
	print 1 // len("")
}

fn test_fail() {
	fail("no")
}

fn test_crash() {
	print deep(0)
}

fn test_last() {
}
END
echo 'fn test() {
}' | file alone_test.zg
echo 'fn f() {
}' | file wrong.zg
echo 'fn test() {
	g()
}' | file wrong_test.zg
code=0
"$zerg" test >"$dir/said" 2>&1 || code=$?
[ "$code" = 1 ] || fail "tests that fail: zerg test exits $code"
sed 's/ended by signal [0-9]*$/ended by signal N/' "$dir/said" >"$dir/shown"
cat >"$dir/want" <<'END'
FAIL  alone_test.zg
there is no file alone.zg, and alone_test.zg is a part of that module
FAIL  fails_test.zg  test_assert
fails_test.zg:2:2: assert failed: false
FAIL  fails_test.zg  test_raise
fails_test.zg:6:8: division by zero: 1 // len(""): 1 // 0
FAIL  fails_test.zg  test_fail
no
FAIL  fails_test.zg  test_crash
ended by signal N
ok    fails_test.zg  test_last
FAIL  wrong_test.zg
wrong_test.zg:2:2: g is not declared [E218]
  |
2 | 	g()
  | 	^
  why: only a function of this file, a builtin or a type can be called without a module before it

1 passed, 6 failed
END
cmp "$dir/want" "$dir/shown" || fail "tests that fail: zerg test says: $(cat "$dir/said")"
clean "tests that fail"
rm ./*.zg

says "a file without tests" 1 none.zg <<'END'
FAIL  none_test.zg
there is no file none_test.zg, in this exact case

0 passed, 1 failed
END

# refused <what> <place and message> <file of tests>: the file is refused there
file m.zg <<'END'
const C := 1

struct P {
	x: int
}

fn f() {
}
END
refused() {
	printf '%b' "$3" >m_test.zg
	! "$zerg" test m.zg >"$dir/said" 2>&1 || fail "$1: zerg test exits 0"
	[ "$(sed -n 2p "$dir/said")" = "m_test.zg:$2" ] || fail "$1: zerg test says: $(cat "$dir/said")"
	clean "$1"
}
refused "a test with a parameter" "1:9: a test takes no parameters [E412]" 'fn test(n: int) {\n}\n'
refused "a test with a result" "1:15: a test returns nothing [E413]" 'fn Test1() -> int {\n\treturn 1\n}\n'
refused "a function of the module" "1:4: f is already declared [E214]" 'fn f() {\n}\n'
refused "a constant of the module" "1:7: C is already declared [E214]" 'const C := 2\n'
refused "a struct of the module" "1:6: P is already declared [E214]" 'enum P {\n\tA\n}\n'
refused "a module with a name of the module" "1:21: f is already declared [E214]" 'import "strings" as f\n'
refused "an import of the module" "2:2: strings is not an imported module; write import \"strings\" [E225]" 'fn test() {\n\tstrings.find("", "", 0)\n}\n'
refused "an import of tests" "1:8: a_test.zg holds tests, which no file imports [E245]" 'import "pkg:a_test"\n'
rm m.zg m_test.zg

# A folder that no import can name, a mod.zg, and a file outside of the current folder.
for path in my-app/main p/mod; do
	echo 'fn f() -> int {
	return 1
}' | file "$path.zg"
	echo 'fn test() {
	assert f() == 1
}' | file "${path}_test.zg"
done
says "any folder" 0 <<'END'
ok    my-app/main_test.zg  test
ok    p/mod_test.zg  test

2 passed, 0 failed
END
cd my-app
says "a file outside" 0 ../p/mod.zg <<'END'
ok    ../p/mod_test.zg  test

1 passed, 0 failed
END
cd ..
rm -r my-app p

# zerg build gives cc the same C with and without a file of tests.
cat >"$dir/bin/cc" <<'END'
#!/bin/sh
cat >"$KEPT"
exit 1
END
chmod +x "$dir/bin/cc"
echo 'fn main() {
	print 1
}' | file main.zg
for kept in without with; do
	! KEPT=$dir/$kept PATH="$dir/bin:$PATH" "$zerg" build main.zg -o main 2>/dev/null || fail "the C: cc never runs"
	echo 'this is no Zerg' >main_test.zg
done
[ -s "$dir/with" ] || fail "the C: cc gets none"
cmp "$dir/without" "$dir/with" || fail "the C: a file of tests changes it"
clean "the C of zerg build"

# A test that never ends, until a signal goes to the group of processes as a terminal sends it, or to zerg alone.
# Then no process stays: each holds the pipe that perl reads to its end.
echo 'import "io"

fn test() {
	io.write_file("ready", "")
	for true {
	}
}' | file main_test.zg
signals() {
	rm -f ready
	code=0
	perl -e '
		my ($signal, $to, @command) = @ARGV;
		pipe(my $read, my $write);
		my $pid = fork();
		if ($pid == 0) {
			setpgrp(0, 0);
			$SIG{$signal} = "DEFAULT";
			$^F = 1000;
			open(STDOUT, ">&", $write);
			open(STDERR, ">&", $write);
			exec @command;
		}
		close($write);
		for (my $i = 0; !-e "ready" && $i < 1200; $i++) { select(undef, undef, undef, 0.05) }
		kill($signal, $to eq "group" ? -$pid : $pid);
		$SIG{ALRM} = sub { print "it never ends\n"; kill("KILL", -$pid) };
		alarm 60;
		print while <$read>;
		waitpid($pid, 0);
		exit($? & 127 ? 99 : $? >> 8);
	' "$2" "$3" "$zerg" test main.zg >"$dir/said" 2>&1 || code=$?
	[ -e ready ] || fail "$1: it never starts, and says: $(cat "$dir/said")"
	[ "$code" = "$4" ] || fail "$1: zerg test exits $code, and says: $(cat "$dir/said")"
	[ ! -s "$dir/said" ] || fail "$1: zerg test says: $(cat "$dir/said")"
	clean "$1"
}
signals "Ctrl-C" INT group 130
signals "a SIGTERM for zerg alone" TERM zerg 143
