#!/bin/sh
# SPDX-License-Identifier: MIT
# Copyright (c) 2026 cmj

# Proves that zerg fmt writes the style of docs/format.md, changes nothing a second time, removes each ( ) that is
# not needed, keeps the lines inside brackets, refuses a wrong file without a change, and writes a file only when it
# changes; that --check changes nothing and lists what is not formatted; and that src/compiler is formatted. Also that
# the C of a statement on several lines is the one of the same statement on one line, that a real '\r' is refused
# inside brackets too, that a file whose lines end with '\r\n' does what the one with '\n' does, and that the formatted
# compiler and the formatted tests of testdata/run do what they did. It runs from the root of the repository, after
# make build.
set -eu

root=$(pwd -P)
dir=$(mktemp -d)
trap 'chmod -R u+rwx "$dir"; rm -rf "$dir"' EXIT

fail() {
	echo "FAIL  $1" >&2
	exit 1
}

zerg() {
	"$root/bin/zerg" "$@"
}

# messy <file>: a file of every case of the style, written in no style; scripts/fmt/tidy.zg is what it becomes
messy() {
	printf '\n\n# SPDX-License-Identifier: MIT   \n# Copyright (c) 2026 cmj\n\n\n# The header.   \n' >"$1"
	printf 'import "io"\nconst  LIMIT:=9\n# Prints numbers.\nfn main( ) {\n\n\n    mut i:=0 # a counter   \n' >>"$1"
	printf '    for i<LIMIT{\n        print - i*2\n\n\n        i = i+ 1\n\n    }\n  # before the struct\n' >>"$1"
	printf '    p := Point{ x:1,y : f( 2 ) }\n    if p.x==1 {\n\n    }  elif( p.x==2 ){\n  print p\n\n } else{\n}\n  xs := [ 1 , -2 ]\n' >>"$1"
	printf '    xs[0] = xs [ 1 ] - -1\n    match i {\n    1 | -2 => {}\n    _ if i > 2 => p = Point{x:1, y:2}\n' >>"$1"
	printf '    3 .. 5|7 ..= 9 => {}\n    }\n    for n in - 1 .. (i+1) {}\n    for n in 0 ..= -i {}\n' >>"$1"
	printf '    t: list[ int ] = [x*2 for x in xs if x>0]\n    io.write_file( "a", f"{i} {{" )\n}\n' >>"$1"
	printf 'fn f(a:int)->int{\n    return ~a\n} # done\nfn g(a:& mut int,b :&mut  str){}\nstruct Point {\n    x: int\n\n    y: int\n}\n\n\n\n' >>"$1"
}

cd "$dir"

messy a.zg
zerg fmt a.zg || fail "a messy file: zerg fmt exits $?"
cmp a.zg "$root/scripts/fmt/tidy.zg" || fail "a messy file: it becomes $(cat a.zg)"
echo "ok    a messy file"

cp a.zg b.zg
touch -t 200001010000 a.zg old
zerg fmt a.zg || fail "a second time: zerg fmt exits $?"
cmp a.zg b.zg || fail "a second time: it changes the file"
[ -z "$(find a.zg -newer old)" ] || fail "a second time: it writes the file"
echo "ok    a second time"

printf 'fn main() {\nx:=1+"a"\n}\n' >type.zg
zerg fmt type.zg || fail "a wrong type: zerg fmt exits $?"
[ "$(cat type.zg)" = "$(printf 'fn main() {\n\tx := 1 + "a"\n}')" ] || fail "a wrong type: it becomes $(cat type.zg)"
echo "ok    a wrong type"

printf '\n# SPDX-License-Identifier: MIT\n# Copyright (c) 2026 cmj\nimport "pkg:parser"\n\n# the lexer\n' >imports.zg
printf 'import "pkg:lexer"  # tokens\nimport "github.com/cmj0121/zloc/text" as t\npub import "strings"\n\n\n' >>imports.zg
printf 'import "io"\n# The answer.\nconst A := 1\n' >>imports.zg
zerg fmt imports.zg || fail "the imports: zerg fmt exits $?"
printf '# SPDX-License-Identifier: MIT\n# Copyright (c) 2026 cmj\nimport "io"\npub import "strings"\n\n' >want.zg
printf 'import "github.com/cmj0121/zloc/text" as t\n\n# the lexer\nimport "pkg:lexer"  # tokens\n' >>want.zg
printf 'import "pkg:parser"\n# The answer.\nconst A := 1\n' >>want.zg
cmp imports.zg want.zg || fail "the imports: they become $(cat imports.zg)"
zerg fmt --check imports.zg >said 2>&1 || fail "the imports: a second time changes them: $(cat said)"
echo "ok    the imports"

# parens <before> <after>: a line of the table of docs/format.md becomes its other side, and then stays
parens() {
	printf 'fn main() {\n\t%s\n}\n' "$1" >parens.zg
	zerg fmt parens.zg || fail "the ( ) of $1: zerg fmt exits $?"
	[ "$(sed -n 2p parens.zg)" = "$(printf '\t%s' "$2")" ] || fail "the ( ) of $1: it becomes $(sed -n 2p parens.zg)"
	zerg fmt --check parens.zg >said 2>&1 || fail "the ( ) of $1: a second time changes it"
}
parens 'x := ((a + b)) - c' 'x := (a + b) - c'
parens 'if (a == b) {}' 'if a == b {}'
parens 'if a {} elif (b == c) {} else {}' 'if a {} elif b == c {} else {}'
parens 'x := (a + b)' 'x := a + b'
parens 'f((a), (1))' 'f(a, 1)'
parens 'x := (a and b) or c' 'x := (a and b) or c'
parens 'x := -(2) ** ((n)) # a comment (here)' 'x := -2 ** n  # a comment (here)'
parens 'xs := [(x * 2) for x in (xs) if (x > (0))]' 'xs := [x * 2 for x in xs if x > 0]'
parens 'return (-a) if (c)' 'return -a if c'
echo "ok    the ( ) that are not needed"

# The lines inside brackets, written in no style; scripts/fmt/lines.zg is what they become.
printf '# SPDX-License-Identifier: MIT\n# Copyright (c) 2026 cmj\n\n' >lines.zg
printf 'fn f( # c\n  a:int,\n\n\n      # b\n   b: int\n\n   )->int{\nreturn (a\n+b)\n}\n' >>lines.zg
printf 'fn main(){\nxs:=[\n\n1 , (2) # two\n,3 ]\nx := (f(f(1,\n(2)),\n3))\n' >>lines.zg
printf 'p := P{ # p\n\nx: 1,\nq: Q{\ny:(2)}\n}\nif ( x==\n1 ) {\n\nprint f(\n0,xs[\n0])\n}\n' >>lines.zg
printf 'match x {\n1 => p = P{\nx: 1, q: Q{y: 2}\n }\n_ => {}\n}\n' >>lines.zg
printf 'for q in [ Q {y:1},Q{\ny:(2)\n} ] {\n\n}\nqs := [\nQ{ y: 1 } ,\n\nQ{\ny:2}\n]\n' >>lines.zg
printf 'print [\nQ{\ny:n } for n in xs\n]\n}\n' >>lines.zg
zerg fmt lines.zg || fail "the lines inside brackets: zerg fmt exits $?"
cmp lines.zg "$root/scripts/fmt/lines.zg" || fail "the lines inside brackets: they become $(cat lines.zg)"
zerg fmt --check lines.zg >said 2>&1 || fail "the lines inside brackets: a second time changes them: $(cat said)"
echo "ok    the lines inside brackets"

# A statement on several lines and the same one on one line give the same C: each @ is a line end or a space.
mkdir cc
cat >cc/cc <<'END'
#!/bin/sh
case " $* " in
*" -c "*) exec cat >>"$ZERG_TEST_C" ;; # one call for each file of the program
esac
exit 1
END
chmod +x cc/cc
c_of() {
	printf 'struct P {\n\tx: int\n\tys: list[int]\n}\n\nenum E {\n\tA(@int,@int@)\n}\n\n' >c.in
	printf 'fn f(@a: int,@@b: int@) -> int {\n\treturn (a@+ b)\n}\n\nfn g(@n: &@mut@int@) {\n\tn = f(n, 1)\n}\n\nfn main() {\n' >>c.in
	printf '\txs := [@1,@f(@2, 3)@]\n\tp := P{@x: xs[@0@]@,@ys: [x for x@in xs@if x > 1]@}\n' >>c.in
	printf '\te := E.A(1,@2)\n\tmut n := 1\n\tg(@n@)\n\tprint [@P{@x: 1, ys: []@}@,@p@]\n\tprint p\n\tprint e\n}\n' >>c.in
	tr @ "$1" <c.in >c_of.zg
	ZERG_TEST_C="$dir/$2" PATH="$dir/cc:$PATH" zerg c_of.zg -o c_of >said 2>&1 || true
	[ -s "$2" ] || fail "the C of the lines inside brackets: zerg says $(cat said)"
	# Only the line and the column of the place of an operator differ.
	perl -pi -e 's/"c_of\.zg:\d+:\d+\\000/"c_of.zg:\\000/g' "$2"
}
c_of '\n' several.c
c_of ' ' one.c
cmp several.c one.c || fail "the C of the lines inside brackets: it is not the C of one line"
echo "ok    the C of the lines inside brackets"

# A '\r' without a '\n' after it is no line end, inside brackets either: zerg0 and zerg both refuse it.
for text in 'x := 1\rprint x' 'x := 1\r\r' 'x := 1 # a\rb' 'print f(1,\r2)' 'x := [1,\r2]'; do
	printf "fn main() {\n\t$text\n}\n" >cr.zg
	"$root/bin/zerg0" cr.zg -o cr >said 2>&1 && fail "a real \\r: zerg0 takes $text"
	grep -qF 'zerg0 cannot read "\r"' said || fail "a real \\r: zerg0 says $(cat said)"
	zerg cr.zg -o cr >said 2>&1 && fail "a real \\r: zerg takes $text"
	grep -qF '[E101]' said || fail "a real \\r: zerg says $(cat said)"
done
printf 'fn main() {}\r' >cr.zg
code=0
zerg cr.zg -o cr >said 2>&1 || code=$?
[ "$code" = 1 ] && [ "$(head -n 1 said)" = "cr.zg:1:13: unexpected character '\\r' [E101]" ] ||
	fail "a \\r at the end of the file: zerg exits $code, and says $(cat said)"
echo "ok    a real \\\\r"

# The same files with each line end as '\n' in lf, and as '\r\n' in crlf. No '\r\n' is in the repository, where git may
# change it.
mkdir lf crlf
cp -R "$root/examples" "$root/src" lf/
for kind in run run-fail compile-fail; do
	[ ! -d "$root/testdata/$kind" ] || cp -R "$root/testdata/$kind" lf/
done
printf 'fn half(n: int) -> int {\n\treturn n // 2  # rounds down\n}\n\nfn main() {}\n' >lf/half.zg
printf 'fn test_half() {\n\tassert half(\n\t\t4\n\t) == 2\n\tassert half(5) == 3  # wrong\n}\n' >lf/half_test.zg
cp -R lf/. crlf/
find crlf -name '*.zg' -exec perl -pi -e 'binmode ARGVOUT; s/\n/\r\n/' {} +
grep -q "$(printf '\r')" crlf/half.zg || fail "the line end \\r\\n: no file has it"

# built <folder>: what zerg says of every program in the folder, and the C that it gives cc
built() {
	(
		cd "$1"
		find . -name '*.zg' ! -path './src/*' ! -path './*/*/*' | sort
		find . -name main.zg | sort
		echo ./src/compiler/zerg.zg
	) >"$1.list"
	while read -r file; do
		echo "== $file"
		(cd "$1" && ZERG_TEST_C="$dir/$1.one" PATH="$dir/cc:$PATH" zerg "$file" -o "$dir/none" 2>&1) || true
		[ ! -f "$1.one" ] || cat "$1.one"
		rm -f "$1.one"
	done <"$1.list" >"$1.said"
}
built lf &
built crlf || fail "the line end \\r\\n: a build stops"
wait
grep -q 'zg_start' lf.said && grep -q '\[E' lf.said || fail "the line end \\r\\n: nothing is compared"
cmp lf.said crlf.said || fail "the line end \\r\\n: $(diff lf.said crlf.said | head -n 20)"
for lines in lf crlf; do
	(cd "$lines" && zerg test half.zg) >"$lines.said" 2>&1 && fail "the line end \\r\\n: a wrong test passes"
done
grep -qF 'half_test.zg:5:2' lf.said || fail "the line end \\r\\n: zerg test says $(cat lf.said)"
cmp lf.said crlf.said || fail "the line end \\r\\n: zerg test says $(cat crlf.said)"
echo "ok    the line end \\\\r\\\\n"

# zerg0 gives the same C too. It gives cc a file.
printf '#!/bin/sh\nfor file; do\n\tcase $file in */main.c) cat "$file" >"$ZERG_TEST_C" ;; esac\ndone\n' >cc/cc
for lines in lf crlf; do
	(cd "$lines" && ZERG_TEST_C="$dir/$lines.c" PATH="$dir/cc:$PATH" "$root/bin/zerg0" src/compiler/zerg.zg -o none) ||
		fail "the line end \\r\\n: zerg0 exits $?"
done
[ -s lf.c ] && cmp lf.c crlf.c || fail "the line end \\r\\n: zerg0 gives another C"
echo "ok    the line end \\\\r\\\\n in zerg0"

# zerg fmt writes only '\n', also when nothing else changes, and when only some lines have a '\r'.
messy ends.zg
perl -pi -e 's/\n/\r\n/ if $. % 3' ends.zg
zerg fmt ends.zg || fail "zerg fmt of \\r\\n: it exits $?"
cmp ends.zg "$root/scripts/fmt/tidy.zg" || fail "zerg fmt of \\r\\n: a messy file becomes $(cat ends.zg)"
for name in tidy lines; do
	perl -pe 's/\n/\r\n/' "$root/scripts/fmt/$name.zg" >ends.zg
	zerg fmt --check ends.zg >said 2>&1 && fail "zerg fmt of \\r\\n: --check takes $name.zg"
	zerg fmt ends.zg || fail "zerg fmt of \\r\\n: it exits $?"
	cmp ends.zg "$root/scripts/fmt/$name.zg" || fail "zerg fmt of \\r\\n: $name.zg becomes $(cat ends.zg)"
done
echo "ok    zerg fmt of \\\\r\\\\n"

messy c.zg
cp c.zg c.old
printf 'fn main( {\n}\n' >bad.zg
cp bad.zg bad.old
code=0
zerg fmt c.zg bad.zg >said 2>&1 || code=$?
[ "$code" = 1 ] || fail "a syntax error: zerg fmt exits $code"
case $(head -n 1 said) in
"bad.zg:1:10: expected ')', found '{'"*) ;;
*) fail "a syntax error: zerg fmt says $(cat said)" ;;
esac
cmp c.zg c.old || fail "a syntax error: it changes the other file"
cmp bad.zg bad.old || fail "a syntax error: it changes the wrong file"
echo "ok    a syntax error"

code=0
zerg fmt >said 2>&1 || code=$?
[ "$code" = 1 ] && [ "$(cat said)" = "usage: zerg fmt [--check] <file.zg>..." ] || fail "no file: zerg fmt exits $code, and says $(cat said)"
code=0
zerg fmt --check >said 2>&1 || code=$?
[ "$code" = 1 ] && [ "$(cat said)" = "usage: zerg fmt [--check] <file.zg>..." ] || fail "no file: zerg fmt --check exits $code, and says $(cat said)"
echo "ok    no file"

messy d.zg
cp d.zg d.old
code=0
zerg fmt --check d.zg a.zg c.zg >listed 2>said || code=$?
[ "$code" = 1 ] || fail "--check: zerg fmt exits $code"
[ "$(cat listed)" = "$(printf 'd.zg\nc.zg')" ] || fail "--check: it lists $(cat listed)"
[ "$(cat said)" = "run zerg fmt d.zg c.zg to format them" ] || fail "--check: it says $(cat said)"
cmp d.zg d.old || fail "--check: it changes a file"
code=0
zerg fmt --check a.zg >said 2>&1 || code=$?
[ "$code" = 0 ] && [ ! -s said ] || fail "--check a formatted file: zerg fmt exits $code, and says $(cat said)"
echo "ok    --check"

# The source of zerg is in the style: CI runs this.
(cd "$root" && "$root/bin/zerg" fmt --check src/compiler/*.zg) || fail "src/compiler is not formatted"
echo "ok    src/compiler is formatted"

# Nothing is forbidden to root.
if [ "$(id -u)" != 0 ]; then
	mkdir locked
	messy locked/a.zg
	cp locked/a.zg a.old
	chmod 555 locked
	code=0
	zerg fmt locked/a.zg >said 2>&1 || code=$?
	[ "$code" = 2 ] || fail "a write that fails: zerg fmt exits $code, and says $(cat said)"
	cmp locked/a.zg a.old || fail "a write that fails: it changes the file"
	chmod 755 locked
	echo "ok    a write that fails"
fi

# The formatted compiler builds zerg into the same binary as bin/zerg does. On macOS the name of the file is in it.
mkdir -p copy/src copy/bin again
cp -R "$root/src/compiler" "$root/src/runtime" "$root/src/std" copy/src/
zerg fmt copy/src/compiler/*.zg copy/src/std/*.zg || fail "the compiler: zerg fmt exits $?"
cp -R copy/src/compiler compiler.once
zerg fmt copy/src/compiler/*.zg || fail "the compiler: zerg fmt exits $?"
diff -r compiler.once copy/src/compiler >/dev/null || fail "the compiler: a second time changes it"
zerg copy/src/compiler/zerg.zg -o copy/bin/zerg || fail "the compiler: zerg does not compile the formatted one"
(cd "$root" && "$dir/copy/bin/zerg" src/compiler/zerg.zg -o "$dir/again/zerg") || fail "the compiler: the formatted one fails"
cmp "$root/bin/zerg" again/zerg || fail "the compiler: the formatted one builds another zerg"
echo "ok    the compiler"

if [ -d "$root/testdata/run" ]; then
	mkdir tests
	cp -R "$root/testdata/run" tests/
	find tests -name '*.zg' -exec "$root/bin/zerg" fmt {} + || fail "testdata/run: zerg fmt exits $?"
	"$root/bin/testdata" "$root/bin/zerg" tests run >said 2>&1 || fail "testdata/run: the formatted tests fail: $(cat said)"
	echo "ok    testdata/run"
else
	echo "skip  testdata/run: the testdata submodule is not checked out"
fi
