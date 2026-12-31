#!/bin/sh
# SPDX-License-Identifier: MIT
# Copyright (c) 2026 cmj

# Proves what docs/lint.md says of zerg lint: it shows every warning of every file of the program and then a summary,
# in the order of the files and of the source, and exits with 1; it says nothing about a program without one; it
# refuses a wrong program as zerg build does, and a wrong file of tests as zerg test does; zerg build shows no
# warning; and zerg build --lint says the same as zerg lint, and builds only a program without one. scripts/explain.sh
# proves the program of each code. The end proves that scripts/lint.sh checks every program before it fails. It runs
# from the root of the repository, after make build.
set -eu

root=$(pwd -P)
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT

fail() {
	echo "FAIL  $1" >&2
	exit 1
}

# lint <exit code> <argument>...: runs zerg lint, which writes only to stderr, into said
lint() {
	want=$1
	shift
	code=0
	"$root/bin/zerg" lint "$@" >out 2>said || code=$?
	[ "$code" = "$want" ] || fail "zerg lint $*: it exits $code, and says $(cat said)"
	[ ! -s out ] || fail "zerg lint $*: it prints $(cat out)"
}

# silent <name> <file>: the program has no warning, and zerg lint says nothing
silent() {
	lint 0 "$2"
	[ ! -s said ] || fail "$1: zerg lint says $(cat said)"
}

cp scripts/lint/*.zg "$dir/"
cd "$dir"

# Two warnings, one with a side on several lines.
cat >demo.zg <<'END_ZG'
fn main() {
	total := -7
	count := 2
	avg := total / count
	print avg
	print (total + ( # a comment
		count)) / count
}
END_ZG
cat >want <<'END_SAID'
demo.zg:4:15: / of two integers gives a float [L301]
  |
4 | 	avg := total / count
  | 	             ^
  why: total and count are int, and / always gives a float
  help: write total // count for an int, or float(total) / float(count) for a float
demo.zg:7:11: / of two integers gives a float [L301]
  |
7 | 		count)) / count
  | 		        ^
  why: total + (count) and count are int, and / always gives a float
  help: write (total + (count)) // count for an int, or float(total + (count)) / float(count) for a float
2 warnings in 1 file: L301 2
END_SAID
lint 1 demo.zg
cmp said want || fail "two warnings: zerg lint says $(cat said)"
echo "ok    two warnings"

# every <file> <code>: the number that ends a line of the file tells how many warnings it has, all with the code
every() {
	awk 'match($0, /# [0-9]+$/) { for (i = substr($0, RSTART + 2); i > 0; i--) print NR }' "$1" >want
	[ -s want ] || fail "every place: no line of $1 has a warning"
	lint 1 "$1"
	grep "\\[$2\\]\$" said | cut -d: -f2 >lines
	cmp lines want || fail "every place: the lines are not those of $1: $(diff want lines)"
	count=$(wc -l <want | tr -d ' ')
	[ "$(tail -n 1 said)" = "$count warnings in 1 file: $2 $count" ] || fail "every place: the last line is $(tail -n 1 said)"
	echo "ok    every place of $2"
}
every places.zg L301
every reads.zg L201
printf 'pub fn set(n: &mut int, m: int) {\n\tn = m\n}\n\npub fn look(n: int) {\n\tprint n\n}\n' >setter.zg
every changes.zg L203
printf 'pub const MOST := 7\n\npub fn most() -> int {\n\treturn MOST\n}\n' >limits.zg
every chains.zg L401
every cases.zg L402

# A file comes after what it imports. The one without a warning does not count, nor does the standard library.
mkdir -p app/a
printf 'import "strings"\n\nimport "pkg:a/b"\nimport "pkg:clean"\n\n' >app/main.zg
printf 'fn main() {\n\tprint b.half(clean.one()) + 1 / 4\n\tprint strings.find("ab", "b", 0)\n}\n' >>app/main.zg
printf 'pub fn half(n: int) -> float {\n\tprint n / 3\n\treturn n / 2\n}\n' >app/a/b.zg
printf 'pub fn one() -> int {\n\treturn 1\n}\n' >app/clean.zg
lint 1 app/main.zg
printf 'app/a/b.zg:2:10:\napp/a/b.zg:3:11:\napp/main.zg:7:32:\n3 warnings in 2 files: L301 3\n' >want
sed -n 's/^\(.*:\) .*\[L301\]$/\1/p; $p' said >places
cmp places want || fail "several files: the places are $(cat places)"
echo "ok    several files"

# zerg build shows no warning. What the help says keeps the output, or gives an integer, and both have no warning.
"$root/bin/zerg" build demo.zg -o demo >said 2>&1 || fail "zerg build: it exits $?"
[ ! -s said ] || fail "zerg build: it says $(cat said)"
printf 'fn main() {\n' >slash.zg
for pair in '-7 2' '7 -2' '1 3' '7 0' '0 7' '9007199254740993 1' '9223372036854775807 3'; do
	printf '\tprint half(%s, %s)\n' $pair >>slash.zg
done
printf '}\n\nfn half(a: int, b: int) -> float {\n\treturn a / b\n}\n' >>slash.zg
lint 1 slash.zg
sed 's|a / b|float(a) / float(b)|' slash.zg >float.zg
silent "the help for a float" float.zg
"$root/bin/zerg" run --no-cache slash.zg >want
"$root/bin/zerg" run --no-cache float.zg >out
cmp out want || fail "the help for a float: it prints $(cat out)"
sed 's|a / b|a // b|; s|-> float|-> int|' slash.zg >whole.zg
silent "the help for an integer" whole.zg
echo "ok    the help"

# Each help of L201 for a variable that nothing reads, two codes in the order of the source, and their summary.
cat >unread.zg <<'END_ZG'
enum Shape {
	Empty
	Rect(int, int)
}

struct Point {
	x: int
	s: Shape
}

fn main() {
	count := load(1)
	mut half := 1 / 2
	half = 2.0
	p := Point{ # a comment
		x: load(2),
		s: Shape.Empty
	}
	mut text := f"{load(3)}"
	s := Shape.Rect(1, 2)
	match s {
		Shape.Rect(w, h) => print w
		Shape.Empty => print 1 / 4
	}
	t := Shape.Rect(1, 2)
	mut xs := [1, 2]
	last := xs.pop()
	print xs
}

fn load(n: int) -> int {
	print n
	return n
}
END_ZG
cat >want <<'END_SAID'
unread.zg:12:2: count is never read [L201]
  help: write _ := load(1) to run load and drop its result
unread.zg:13:6: half is never read [L201]
  help: remove this declaration; also remove each change of half
unread.zg:13:16: / of two integers gives a float [L301]
  help: write 1 // 2 for an int, or float(1) / float(2) for a float
unread.zg:15:2: p is never read [L201]
  help: write _ := Point{x: load(2), s: Shape.Empty} to run it and drop its result
unread.zg:19:6: text is never read [L201]
  help: write _ := f"{load(3)}" to run it and drop its result; also remove each change of text
unread.zg:22:17: h is never read [L201]
  help: write _ in place of h
unread.zg:23:26: / of two integers gives a float [L301]
  help: write 1 // 4 for an int, or float(1) / float(4) for a float
unread.zg:25:2: t is never read [L201]
  help: remove this declaration
unread.zg:27:2: last is never read [L201]
  help: write _ := xs.pop() to run xs.pop and drop its result
9 warnings in 1 file: L201 7, L301 2
END_SAID
lint 1 unread.zg
sed -n '/^unread\.zg/p; /^  help: /p; $p' said >helps
cmp helps want || fail "two codes: zerg lint says $(cat said)"
cat >want <<'END_SAID'
unread.zg:12:2: count is never read [L201]
   |
12 | 	count := load(1)
   | 	^^^^^
  why: nothing reads count after line 12 declares it
  help: write _ := load(1) to run load and drop its result
END_SAID
head -n 6 said >first
cmp first want || fail "L201: zerg lint says $(cat first)"
echo "ok    two codes"

# What the help of L201 says leaves no warning, and keeps the output: each function still runs.
"$root/bin/zerg" run --no-cache unread.zg >want
sed 's/^	count :=/	_ :=/; /half/d; s/^	p := Point{.*/	_ := Point{/; s/mut text :=/_ :=/; s/(w, h)/(w, _)/; /^	t :=/d; s/last :=/_ :=/
	s|1 / 4|float(1) / float(4)|' unread.zg >read.zg
silent "the help of L201" read.zg
"$root/bin/zerg" run --no-cache read.zg >out
cmp out want || fail "the help of L201: it prints $(cat out)"
echo "ok    the help of L201"

# A change that calls a function: the help tells what keeps each call, and that leaves no warning, and keeps the output
# and the exit code. A change without a call is only removed.
cat >kept.zg <<'END_ZG'
struct Point {
	x: int
}

fn main() {
	mut p := Point{x: 1}
	p.x = next(5)
	p.x = 2
	mut x := next(0)
	x = 1 + next(6)
	mut xs := [1, 2]
	xs[0] = next(7)
	xs.append(next(8))
	xs[next(0)] = next(9)
	xs.insert(0, next(10))
	mut s := ""
	s = f"{next(11)}"
	mut n := 1
	n = 2
	print 1 // zero()
}

fn next(n: int) -> int {
	print n
	return n + 1
}

fn zero() -> int {
	return 0
}
END_ZG
cat >want <<'END_SAID'
  help: remove this declaration; also remove each change of p, but write _ := next(5) on line 7
  help: write _ := next(0) to run next and drop its result; also remove each change of x, but write _ := 1 + next(6) on line 10
  help: remove this declaration; also remove each change of xs, but write _ := next(7) on line 12, _ := next(8) on line 13, _ := next(0) on line 14, _ := next(9) on line 14, _ := next(10) on line 15
  help: remove this declaration; also remove each change of s, but write _ := f"{next(11)}" on line 17
  help: remove this declaration; also remove each change of n
END_SAID
lint 1 kept.zg
sed -n '/^  help: /p' said >helps
cmp helps want || fail "a change that calls: the help is $(cat helps)"
[ "$(tail -n 1 said)" = "5 warnings in 1 file: L201 5" ] || fail "a change that calls: zerg lint says $(cat said)"

# run <file> <output>: puts what the program prints into the output, and then its exit code
run() {
	code=0
	"$root/bin/zerg" run --no-cache "$1" >"$2" 2>/dev/null || code=$?
	echo "exit $code" >>"$2"
}
run kept.zg want
[ "$(tail -n 1 want)" != "exit 0" ] || fail "a change that calls: kept.zg exits 0"
sed '6d; 8d; 11d; 16d; 18d; 19d; 7s/p\.x =/_ :=/; 9s/mut x :=/_ :=/; 10s/x =/_ :=/; 12s/xs\[0\] =/_ :=/
	13s/xs.*/_ := next(8)/; 14s/xs.*/_ := next(0); _ := next(9)/; 15s/xs.*/_ := next(10)/; 17s/s =/_ :=/' kept.zg |
	awk '{ gsub(/; /, "\n\t"); print }' >calls.zg
silent "a change that calls" calls.zg
run calls.zg out
cmp out want || fail "a change that calls: it prints $(cat out)"
echo "ok    a change that calls a function"

# What L203 says of each form of a declaration. Without each mut that it names, the program has no warning, and prints
# the same.
lint 1 changes.zg
sed -n '/^  help: /p' said | head -n 3 >helps
printf '  help: write %s\n' 'a := 1' 'b: int = 2' 'c := Point{x: show(3), items: []}' >want
cmp helps want || fail "the help of L203: it is $(cat helps)"
sed -n 's/^changes\.zg:\([0-9]*\):.*\[L203\]$/\1s|mut ||/p' said >without
sed -f without changes.zg >exact.zg
silent "the help of L203" exact.zg
"$root/bin/zerg" run --no-cache changes.zg >want
"$root/bin/zerg" run --no-cache exact.zg >out
cmp out want || fail "the help of L203: it prints $(cat out)"
cat >limit.zg <<'END_ZG'
fn main() {
	mut limit := 10
	print limit
}
END_ZG
cat >want <<'END_SAID'
limit.zg:2:6: limit never changes [L203]
  |
2 | 	mut limit := 10
  | 	    ^^^^^
  why: limit is declared with mut, and nothing changes it after line 2
  help: write limit := 10
1 warning in 1 file: L203 1
END_SAID
lint 1 limit.zg
cmp said want || fail "L203: zerg lint says $(cat said)"
echo "ok    the help of L203"

# rewrite <code> <file>: puts what the first warning in said with the code prints in place of the if or the match that
# it is about in the file, whose lines are indented as zerg fmt does it
rewrite() {
	awk -v code="[$1]" '
		NR == FNR {
			if (!at && $NF == code) { split($0, part, ":"); at = part[2]; from = part[3] }
			else if (at && !text && $0 == "  help: write it as") on = 1
			else if (on && /^[^\t]/) on = 0
			else if (on) text = text $0 "\n"
			next
		}
		FNR == at {
			match($0, /^\t*/)
			close_line = substr($0, 1, RLENGTH) "}"
			sub(/^\t*/, "", text)
			printf "%s%s", substr($0, 1, from - 1), text
			inside = 1
			next
		}
		inside {
			if (index($0, close_line) == 1 && $0 !~ /^\t*} (elif|else)/) inside = 0
			next
		}
		{ print }
	' said "$2" >written.new
	mv written.new "$2"
}

# ran <file>: what the program prints, what it says and its exit code
ran() {
	code=0
	"$root/bin/zerg" run --no-cache "$1" 2>&1 || code=$?
	echo "exit $code"
}

# all_done <code> <file>: does what each warning of the file with the code says. The program then has no warning, is
# formatted, has the comments that it had, and does the same.
all_done() {
	ran "$2" >want
	grep -o '#[ a-z0-9].*' "$2" | sort >comments
	lint 1 "$2"
	left=$(grep -c "\\[$1\\]\$" said)
	while [ "$left" -gt 0 ]; do
		lint 1 "$2"
		rewrite "$1" "$2"
		left=$((left - 1))
	done
	silent "the help of $1" "$2"
	"$root/bin/zerg" fmt --check "$2" >out 2>&1 || fail "the help of $1: $2 is not formatted: $(cat "$2")"
	grep -o '#[ a-z0-9].*' "$2" | sort >out
	cmp out comments || fail "the help of $1: the comments of $2 are $(cat out)"
	ran "$2" >out
	cmp out want || fail "the help of $1: $2 prints $(cat out)"
}

# The whole warning of L401, with the constants of an or, an else and comments in each place that keeps one.
cat >chain.zg <<'END_ZG'
fn main() {
	show("add")
	show("s")
	show("mul")
}

fn show(kind: str) {
	if kind == "add" {
		print 1 + 2  # a sum
	} elif (
		kind == "sub"  # the long name
		or kind == "s"
	) {
		print 1 - 2
	} else {
		# any other
		print "unknown"
	}  # the end
}
END_ZG
cat >want <<'END_SAID'
chain.zg:8:2: each condition compares kind with a constant [L401]
  |
8 | 	if kind == "add" {
  | 	^^
  why: match tells apart the cases of one value, and this chain only does that
  help: write it as
	match kind {
		"add" => print 1 + 2  # a sum
		# the long name
		"sub" | "s" => print 1 - 2
		_ => {
			# any other
			print "unknown"
		}
	}  # the end
1 warning in 1 file: L401 1
END_SAID
lint 1 chain.zg
cmp said want || fail "L401: zerg lint says $(cat said)"
cp chain.zg matched.zg
all_done L401 matched.zg
cp chains.zg matched.zg
all_done L401 matched.zg
grep -qx 'exit 1' want || fail "the help of L401: chains.zg does not fail: $(cat want)"

# A source that is not formatted keeps its own indent, also none, and a ( ) around a condition makes no difference.
printf 'fn main() {\n    x := 2\n    if ((x == 1) or # one \n        x == - 2) {\n    } elif (x == 2) {\n        print "a"  \n    }\n' >indent.zg
printf 'if x == 3 {} elif x == 2 {\nprint (1 +\n2)\n}\n}\n' >>indent.zg
cat >want <<'END_SAID'
    match x {
        # one
        1 | - 2 => {}
        2 => print "a"
    }
match x {
	3 => {}
	2 => {
	print (1 +
	2)
	}
}
END_SAID
lint 1 indent.zg
sed -n '/^ *match/,/^ *}$/p' said >out
cmp out want || fail "L401 without the style: zerg lint says $(cat said)"
echo "ok    the help of L401"

# The whole warning of L402, with a value that has to run, a last case and comments in each place that keeps one.
cat >case.zg <<'END_ZG'
fn main() {
	show(12)
	show(0 - 1)
}

fn show(n: int) {
	match str(n) {  # a text
		# no more
		_ if n < 0 => print "below"
		# a digit
		_ if n < 10 => {
			print "small"
		}  # the end of it
		_ => {}
	}
	match n {
		_ if n == 1 => print "one"
		_ if n == 12 or n == 13 => print "a dozen"  # or so
	}
}
END_ZG
cat >want <<'END_SAID'
case.zg:7:2: no case of this match has a value [L402]
  |
7 | 	match str(n) {  # a text
  | 	^^^^^
  why: each case has only a condition, and if and elif are for conditions
  help: write it as
	_ := str(n)
	# a text
	# no more
	if n < 0 {
		print "below"
	} elif n < 10 {
		# a digit
		print "small"
		# the end of it
	} else {}
case.zg:16:2: no case of this match has a value [L402]
   |
16 | 	match n {
   | 	^^^^^
  why: each condition compares n with a constant, and a case can have the constant itself
  help: write it as
	match n {
		1 => print "one"
		12 | 13 => print "a dozen"  # or so
	}
2 warnings in 1 file: L402 2
END_SAID
lint 1 case.zg
cmp said want || fail "L402: zerg lint says $(cat said)"
cp case.zg written.zg
all_done L402 written.zg
cp cases.zg written.zg
all_done L402 written.zg
grep -qx 'exit 2' want || fail "the help of L402: cases.zg does not fail: $(cat want)"

# A source that is not formatted keeps its own indent, also none.
printf 'fn main() {\n    x := 2\n    match (x) { # one \n        _ if (x > 1) => { # two\n            print "a"  \n        }\n' >indent.zg
printf '        _ => print "b" # three\n    }\nmatch x {\n_ if x > 2 => {\nprint (1 +\n2)\n}\n}\n}\n' >>indent.zg
cat >want <<'END_SAID'
    # one
    if (x > 1) { # two
        print "a"
    } else {
        print "b" # three
    }
if x > 2 {
print (1 +
2)
}
END_SAID
lint 1 indent.zg
awk '/^  help: /{ on = 1; next } /^indent\.zg:|^[0-9]+ warnings/{ on = 0 } on' said >out
cmp out want || fail "L402 without the style: zerg lint says $(cat said)"

# An elif is one level, so a match with more cases than an if can have branches has no warning.
# many <cases>: a program with a match that has them
many() {
	awk -v n="$1" 'BEGIN {
		print "fn main() {\n\tn := 90\n\tmatch n {"
		for (i = 1; i <= n; i++) printf "\t\t_ if n == %d + 1 => print %d\n", i, i
		print "\t}\n}"
	}'
}
many 98 >levels.zg
all_done L402 levels.zg
many 99 >levels.zg
silent "an if with too many levels" levels.zg

# A variable that only the value of the match reads has an L201 once the value is gone.
printf 'fn main() {\n\tn := 1\n\tm := 2\n\tmatch n {\n\t\t_ if m > 1 => print m\n\t}\n}\n' >unused.zg
lint 1 unused.zg
rewrite L402 unused.zg
lint 1 unused.zg
[ "$(tail -n 1 said)" = "1 warning in 1 file: L201 1" ] || fail "L402 and L201: zerg lint says $(cat said)"
echo "ok    the help of L402"

# Each row of the table of L202, and a function that only an unused one calls. The _test.zg beside the file calls two
# functions, and its own warnings are not shown.
mkdir -p called/a
cat >called/demo.zg <<'END_ZG'
import "pkg:a/b"

const LIMIT := 3

fn old_total(n: int) -> int {
	return below(n)
}

fn below(n: int) -> int {
	return n
}

fn main() {
	print f"{in_text(1)}"
	xs := [in_list(x) for x in [1, 2] if in_condition(x)]
	print xs
	if b.shown() == LIMIT {
		print late(2)
	}
}

fn late(n: int) -> int {
	return n
}

fn in_text(n: int) -> int {
	return n
}

fn in_list(n: int) -> int {
	return n
}

fn in_condition(n: int) -> bool {
	return n > 1
}

fn again(n: int) -> int {
	return 0 if n == 0
	return again(n - 1)
}

fn tested() -> int {
	return 1
}

pub fn public() -> int {
	return 2
}
END_ZG
cat >called/demo_test.zg <<'END_ZG'
import "pkg:only_tests"

fn test_tested() {
	unread := 1 / 2
	assert helper() == only_tests.one()
}

fn helper() -> int {
	return tested()
}

fn unused() {
}
END_ZG
cat >called/only_tests.zg <<'END_ZG'
pub fn one() -> int {
	return 1
}

fn not_of_the_program() {
}
END_ZG
cat >called/a/b.zg <<'END_ZG'
pub fn shown() -> int {
	return 3
}

fn lost() {
}

fn tested() {
}

fn main() {
}
END_ZG
cat >called/a/b_test.zg <<'END_ZG'
fn test_tested() {
	tested()
}
END_ZG
cat >want <<'END_SAID'
called/a/b.zg:5:4: lost is never called [L202]
  |
5 | fn lost() {
  |    ^^^^
  why: lost has no pub, and nothing in a/b.zg or a/b_test.zg calls it
  help: delete lost
called/demo.zg:5:4: old_total is never called [L202]
  |
5 | fn old_total(n: int) -> int {
  |    ^^^^^^^^^
  why: old_total has no pub, and nothing in demo.zg or demo_test.zg calls it
  help: delete old_total
called/demo.zg:38:4: again is never called [L202]
   |
38 | fn again(n: int) -> int {
   |    ^^^^^
  why: again has no pub, and only again itself calls it
  help: delete again
3 warnings in 2 files: L202 3
END_SAID
lint 1 called/demo.zg
cmp said want || fail "L202: zerg lint says $(cat said)"
echo "ok    every row of L202"

# Without their file of tests, the functions that only it calls have a warning too, which names no such file.
mkdir alone alone/a
cp called/demo.zg alone/
cp called/a/b.zg alone/a/
lint 1 alone/demo.zg
sed -n 's/^\(.*\): .*\[L202\]$/\1/p' said >places
printf 'alone/a/b.zg:5:4\nalone/a/b.zg:8:4\nalone/demo.zg:5:4\nalone/demo.zg:38:4\nalone/demo.zg:43:4\n' >want
cmp places want || fail "L202 without tests: the places are $(cat places)"
grep -qx '  why: tested has no pub, and nothing in demo.zg calls it' said || fail "L202 without tests: zerg lint says $(cat said)"
echo "ok    L202 without tests"

# drop <function> <file>: does what the help of L202 says
drop() {
	sed "/^fn $1(/,/^}/d" "$2" >dropped
	mv dropped "$2"
}
"$root/bin/zerg" run --no-cache called/demo.zg >want
drop old_total called/demo.zg
drop again called/demo.zg
drop lost called/a/b.zg
lint 1 called/demo.zg
[ "$(sed -n '1p; $p' said)" = "called/demo.zg:6:4: below is never called [L202]
1 warning in 1 file: L202 1" ] || fail "the help of L202: zerg lint says $(cat said)"
drop below called/demo.zg
silent "the help of L202" called/demo.zg
"$root/bin/zerg" run --no-cache called/demo.zg >out
cmp out want || fail "the help of L202: it prints $(cat out)"
echo "ok    the help of L202"

# wrong_tests <name> <text>: zerg lint refuses the file of tests with this text as zerg test does, with no warning
wrong_tests() {
	printf 'fn main() {\n\tprint 1 / 2\n}\n\nfn lost() {\n}\n' >tests.zg
	printf '%b' "$2" >tests_test.zg
	! "$root/bin/zerg" test tests.zg >said 2>&1 || fail "$1: zerg test takes it"
	sed '1d; /^$/,$d' said >want
	[ -s want ] || fail "$1: zerg test says $(cat said)"
	lint 1 tests.zg
	cmp said want || fail "$1: zerg lint says $(cat said)"
}
wrong_tests "a wrong type in the tests" 'fn test() {\n\tx: int = "a"\n}\n'
wrong_tests "a syntax error in the tests" 'fn test() {\n\tprint (\n}\n'
wrong_tests "a name of the module in the tests" 'fn lost() {\n}\n'
wrong_tests "a wrong import in the tests" 'import "pkg:gone"\n'
printf 'fn main() {\n\tx: int = "a"\n}\n' >tests.zg
echo "ok    wrong tests"

# same <name> <file>: zerg lint refuses the program as zerg build does
same() {
	code=0
	"$root/bin/zerg" build "$2" -o none >want 2>&1 || code=$?
	[ "$code" != 0 ] || fail "$1: zerg build takes it"
	lint "$code" "$2"
	cmp said want || fail "$1: zerg lint says $(cat said)"
}
printf 'fn main() {\n\tprint 1 / 2\n\tx: int = "a"\n}\n' >type.zg
printf 'fn main() {\n\tprint 1 / 2\n\tprint (\n}\n' >syntax.zg
printf 'fn half() -> float {\n\treturn 1 / 2\n}\n' >nomain.zg
printf 'import "pkg:a/b"\n\nfn main() {\n\tprint b.half(1) + "a"\n}\n' >app/wrong.zg
same "a wrong type" type.zg
same "a syntax error" syntax.zg
same "no main" nomain.zg
same "an error after a file with a warning" app/wrong.zg
same "no file" missing.zg
same "an error before those of the tests" tests.zg
echo "ok    a wrong program"

# usage <argument>...: zerg lint takes one file, and no option
usage() {
	lint 1 "$@"
	[ "$(cat said)" = "usage: zerg lint <file.zg>" ] || fail "zerg lint $*: it says $(cat said)"
}
usage
usage demo.zg slash.zg
usage --fix demo.zg
usage demo.zg --fix
usage --no-cache demo.zg
usage --no-cache
usage demo.zg -o demo
echo "ok    the usage"

# built <exit code> <argument>...: runs zerg build with the arguments and -o work/out, which writes only to stderr, into said
built() {
	want=$1
	shift
	code=0
	"$root/bin/zerg" build "$@" -o work/out >out 2>said || code=$?
	[ "$code" = "$want" ] || fail "zerg build $*: it exits $code, and says $(cat said)"
	[ ! -s out ] || fail "zerg build $*: it prints $(cat out)"
}

# refused <name> <exit code> <file>: zerg build --lint says what is in the file want. It makes no program, and leaves
# the one that is there as it was.
refused() {
	rm -rf work
	mkdir work
	built "$2" --lint "$3"
	cmp said want || fail "$1: zerg build --lint $3 says $(cat said)"
	[ -z "$(ls -A work)" ] || fail "$1: zerg build --lint $3 leaves $(ls -A work)"
	cp old work/out
	built "$2" --lint "$3"
	cmp said want || fail "$1: zerg build --lint $3 says $(cat said) when there is a program"
	[ "$(ls -A work)" = out ] || fail "$1: zerg build --lint $3 leaves $(ls -A work)"
	cmp work/out old || fail "$1: zerg build --lint $3 changes the program"
}
mkdir work
built 0 whole.zg
cp work/out old
for file in demo.zg places.zg reads.zg changes.zg chains.zg cases.zg app/main.zg slash.zg unread.zg alone/demo.zg; do
	lint 1 "$file"
	cp said want
	refused "a warning" 1 "$file"
done
echo "ok    zerg build --lint with a warning"

printf 'fn main() {\n\tprint 1 / 2\n}\n' >beside.zg
printf 'fn test() {\n\tx: int = "a"\n}\n' >beside_test.zg
for file in type.zg syntax.zg nomain.zg app/wrong.zg missing.zg tests.zg; do
	code=0
	"$root/bin/zerg" build "$file" -o none >want 2>&1 || code=$?
	refused "a wrong program" "$code" "$file"
done
lint 1 beside.zg
cp said want
grep -q '^beside_test.zg:2:' want || fail "a wrong file of tests: zerg lint says $(cat want)"
refused "a wrong file of tests" 1 beside.zg
built 0 beside.zg
[ ! -s said ] || fail "a wrong file of tests: zerg build says $(cat said)"
echo "ok    zerg build --lint with an error"

# A cc that notes each file that it compiles tells what the cache has. The cache is one of this test alone.
real=$(command -v cc)
export real TEST="$dir"
mkdir bin home
cat >bin/cc <<'END_CC'
#!/bin/sh
case " $* " in
*" --version "*) ;;
*" -c "*) echo file >>"$TEST/ran" ;;
esac
exec "$real" "$@"
END_CC
chmod +x bin/cc
# cached <exit code> <argument>...: as built, but with the cache, and with the number of files that cc compiles in ran
cached() {
	: >ran
	(
		export HOME="$dir/home" ZERG_DEBUG_CC="" PATH="$dir/bin:$PATH"
		built "$@"
	) || exit 1
}
rm -rf work
mkdir work
cached 0 app/main.zg
[ -s ran ] || fail "the cache: cc compiles no file of a new program"
cached 0 app/main.zg
[ ! -s ran ] || fail "the cache: cc compiles a file again"
cp work/out old
lint 1 app/main.zg
cp said want
cached 1 --lint app/main.zg
cmp said want || fail "the cache: zerg build --lint says $(cat said)"
cmp work/out old || fail "the cache: zerg build --lint changes the program"

# Without a warning, the program is the same as without --lint, also with the other option and without the word build.
cached 0 float.zg
cp work/out old
for options in "--lint" "--lint --no-cache"; do
	rm work/out
	# shellcheck disable=SC2086 # each option is a word
	cached 0 $options float.zg
	[ ! -s said ] || fail "no warning: zerg build $options says $(cat said)"
	cmp work/out old || fail "no warning: zerg build $options makes another program"
	[ "$options" != --lint ] || [ ! -s ran ] || fail "no warning: zerg build --lint does not use the cache"
done
[ -s ran ] || fail "no warning: zerg build --lint --no-cache uses the cache"
rm work/out
"$root/bin/zerg" --lint float.zg -o work/out >said 2>&1 || fail "zerg --lint: it exits $?, and says $(cat said)"
cmp work/out old || fail "zerg --lint: it makes another program"
echo "ok    zerg build --lint and the cache"

built 1 --lint
grep -qF 'usage: zerg [build] [--lint] [--no-cache] <file.zg> -o <out>, ' said || fail "zerg build --lint: it says $(cat said)"
echo "ok    the usage of zerg build --lint"

# scripts/lint.sh checks every program of a repository, also after a wrong one, and only then says how many are wrong.
mkdir -p own/bin own/src/compiler own/examples
printf '#!/bin/sh\nexec "%s" "$@"\n' "$root/bin/zerg" >own/bin/zerg
chmod +x own/bin/zerg
cp whole.zg own/src/compiler/zerg.zg
cp whole.zg own/examples/a.zg
cp whole.zg own/examples/c.zg
(cd own && "$root/scripts/lint.sh") >out 2>said || fail "scripts/lint.sh: it exits $?, and says $(cat said)"
[ ! -s said ] || fail "scripts/lint.sh: it says $(cat said)"
[ "$(cat out)" = "ok    zerg lint: 3 programs have no warning" ] || fail "scripts/lint.sh: it prints $(cat out)"
cp limit.zg own/src/compiler/zerg.zg
cp type.zg own/examples/b.zg
cp beside.zg own/examples/c.zg
code=0
(cd own && "$root/scripts/lint.sh") >out 2>said || code=$?
[ "$code" = 1 ] || fail "scripts/lint.sh: it exits $code with wrong programs"
[ ! -s out ] || fail "scripts/lint.sh: it prints $(cat out) with wrong programs"
sed -n 's/^\([a-z/]*\.zg\):[0-9]*:.*/\1/p; $p' said >places
cat >want <<'END_SAID'
src/compiler/zerg.zg
examples/b.zg
examples/c.zg
FAIL  zerg lint: 3 of 4 programs have a warning or an error
END_SAID
cmp places want || fail "scripts/lint.sh: it says $(cat said)"
echo "ok    scripts/lint.sh"
