#!/bin/sh
# SPDX-License-Identifier: MIT
# Copyright (c) 2026 cmj

# Proves that zerg fmt writes the style of docs/format.md, changes nothing a second time, removes each ( ) that is
# not needed, refuses a wrong file without a change, and writes a file only when it changes; that --check changes
# nothing and lists what is not formatted; and that src/compiler is formatted. Also that the formatted compiler and
# the formatted tests of testdata/run do what they did. It runs from the root of the repository, after make build.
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
	printf '    p := Point{ x:1,y : f( 2 ) }\n    if p.x==1 {\n\n    }\n  xs := [ 1 , -2 ]\n' >>"$1"
	printf '    xs[0] = xs [ 1 ] - -1\n    match i {\n    1 | -2 => {}\n    _ if i > 2 => p = Point{x:1, y:2}\n' >>"$1"
	printf '    }\n    t: list[ int ] = [x*2 for x in xs if x>0]\n    io.write_file( "a", f"{i} {{" )\n}\n' >>"$1"
	printf 'fn f(a:int)->int{\n    return ~a\n} # done\nstruct Point {\n    x: int\n\n    y: int\n}\n\n\n\n' >>"$1"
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
parens 'x := (a + b)' 'x := a + b'
parens 'f((a), (1))' 'f(a, 1)'
parens 'x := (a and b) or c' 'x := (a and b) or c'
parens 'x := -(2) ** ((n)) # a comment (here)' 'x := -2 ** n  # a comment (here)'
parens 'xs := [(x * 2) for x in (xs) if (x > (0))]' 'xs := [x * 2 for x in xs if x > 0]'
parens 'return (-a) if (c)' 'return -a if c'
echo "ok    the ( ) that are not needed"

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
