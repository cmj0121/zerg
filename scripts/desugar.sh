#!/bin/sh
# SPDX-License-Identifier: MIT
# Copyright (c) 2026 cmj

# Proves that zerg desugar follows docs/desugar.md: each sugar of docs/language.md has a rule and a program in
# scripts/desugar, which becomes the one in scripts/desugar/plain and prints the same; no sugar is left, every comment
# is kept, and neither a second run nor zerg fmt changes the result; a new name is one that the module does not have; a
# file that is refused or cannot be written stays as it is; and the examples, the compiler and the tests of testdata/run
# do what they did. It runs from the root of the repository, after make build and make bin/testdata.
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

# sugars <file>: the first column of the table of the sugar in a document
sugars() {
	awk '/^\| Sugar /{on = 1; next} on && !/^\|/{exit} on && !/^\| -/{sub(/^\| */, ""); sub(/ *\|.*/, ""); print}' "$1"
}

# look.pl comments <file>...: every comment, without the spaces at its end
# look.pl sugar <file>...: what is left of a sugar, outside of the strings and the comments. It asks zerg nothing.
cat >"$dir/look.pl" <<'END'
undef $/;
my $what = shift @ARGV;
my $char = qr/b?'(?:[^'\\\n]|\\.)[^'\n]*'/;
my $fstr = qr/f"(?:[^"\\\n{]|\\.|\{\{|\{(?:$char|[^'}\n])*\})*"/;
my $str = qr/"(?:[^"\\\n]|\\.)*"/;
for my $file (@ARGV) {
	open(my $in, '<', $file) or die "$file: $!";
	my $src = <$in>;
	my $text = '';
	while ($src =~ /\G(?:(#[^\n]*)|($fstr)|($str|$char)|(.))/gs) {
		if (defined $1) {
			my $comment = $1;
			$comment =~ s/[ \t\r]+$//;
			print "$comment\n" if $what eq 'comments';
		} else {
			$text .= defined $2 ? '<f-string>' : defined $3 ? '0' : $4;
		}
	}
	next if $what eq 'comments';
	# A line end inside ( ) or [ ] ends no statement.
	my ($nest, $lines) = (0, '');
	for my $c (split //, $text) {
		$nest++ if $c =~ /[(\[]/;
		$nest-- if $c =~ /[)\]]/;
		$lines .= $c eq "\n" && $nest > 0 ? ' ' : $c;
	}
	for ($lines) {
		print "$file: an f-string\n" if /<f-string>/;
		print "$file: an elif\n" if /\belif\b/;
		print "$file: a range\n" if /\.\./;
		# A match on an enum stays: its first case has the name of a variant.
		while (/\bmatch\b[^\n]*\{\s*((?:_[^\n]*\n\s*)?[^\n]*)/g) {
			my $case = $1;
			print "$file: a match: $case\n" if $case !~ /^\w+\.\w+/;
		}
		# The if of a list is inside its [ ].
		1 while s/[(\[][^()\[\]]*[)\]]//g;
		print "$file: a return with an if\n" if /\breturn\b[^\n]*\bif\b/;
	}
}
END

# rewrite <name> <file>...: rewrites the files, and proves what holds for each result
rewrite() {
	name=$1
	shift
	perl "$dir/look.pl" comments "$@" | sort >"$dir/comments.before"
	zerg desugar "$@" >"$dir/said" 2>&1 || fail "$name: zerg desugar says $(cat "$dir/said")"
	[ ! -s "$dir/said" ] || fail "$name: zerg desugar says $(cat "$dir/said")"
	perl "$dir/look.pl" comments "$@" | sort >"$dir/comments.after"
	cmp "$dir/comments.before" "$dir/comments.after" || fail "$name: it loses or changes a comment"
	perl "$dir/look.pl" sugar "$@" >"$dir/left"
	[ ! -s "$dir/left" ] || fail "$name: sugar is left: $(cat "$dir/left")"
	cat "$@" >"$dir/once"
	zerg desugar "$@" || fail "$name: a second time: zerg desugar exits $?"
	cat "$@" | cmp - "$dir/once" || fail "$name: a second time changes it"
	zerg fmt --check "$@" >"$dir/said" 2>&1 || fail "$name: it is not in the style: $(cat "$dir/said")"
}

# refused <name> <exit code> <first line> <file>...: zerg desugar refuses the files, and changes none
refused() {
	name=$1 want=$2 line=$3
	shift 3
	cat "$@" >"$dir/before"
	code=0
	zerg desugar "$@" >"$dir/said" 2>&1 || code=$?
	[ "$code" = "$want" ] || fail "$name: zerg desugar exits $code, and says $(cat "$dir/said")"
	case $(head -n 1 "$dir/said") in
	"$line"*) ;;
	*) fail "$name: zerg desugar says $(cat "$dir/said")" ;;
	esac
	cat "$@" | cmp - "$dir/before" || fail "$name: it changes a file"
}

# A sugar without a rule or without a program fails here.
sugars docs/language.md >"$dir/language"
sugars docs/desugar.md >"$dir/rules"
[ -s "$dir/language" ] || fail "the sugars: docs/language.md has no table of them"
diff "$dir/language" "$dir/rules" >"$dir/said" ||
	fail "the sugars: docs/desugar.md has not the sugars of docs/language.md: $(cat "$dir/said")"
while read -r sugar; do
	count=$(grep -lxF "# The sugar: $sugar" scripts/desugar/*.zg | wc -l | tr -d ' ')
	[ "$count" -eq 1 ] || fail "the sugars: $count programs of scripts/desugar are for $sugar, and not one"
done <"$dir/language"
echo "ok    each sugar has a rule and a program"

for src in scripts/desugar/*.zg; do
	name=$(basename "$src" .zg)
	cp "$src" "$dir/$name.zg"
	zerg run "$src" >"$dir/out.before" 2>&1 || fail "$name: it exits $?: $(cat "$dir/out.before")"
	perl "$dir/look.pl" sugar "$src" | grep -q . || fail "$name: no sugar is found before"
	(cd "$dir" && rewrite "$name" "$name.zg")
	diff "scripts/desugar/plain/$name.zg" "$dir/$name.zg" >"$dir/said" || fail "$name: it becomes $(cat "$dir/said")"
	zerg run "$dir/$name.zg" >"$dir/out.after" 2>&1 || fail "$name: it exits $? after: $(cat "$dir/out.after")"
	cmp "$dir/out.before" "$dir/out.after" || fail "$name: it prints something else"
	echo "ok    $name"
done

# A file without sugar is not written.
cd "$dir"
printf 'fn main() {\n\tprint 1\n}\n' >none.zg
touch -t 200001010000 none.zg old
zerg desugar none.zg || fail "no sugar: zerg desugar exits $?"
[ -z "$(find none.zg -newer old)" ] || fail "no sugar: it writes the file"
echo "ok    a file without sugar"

# The names that a file and its tests have are taken for neither.
mkdir names
printf 'fn value() -> int {\n\treturn 1\n}\n\nfn half(n: int) -> int {\n\treturn n // 2\n}\n' >names/half.zg
printf 'const value2 := 4\n\nfn next() -> int {\n\treturn value2\n}\n\n' >names/half_test.zg
printf 'fn test_half() {\n\tmatch half(next()) {\n\t\t2 => for i in 0..2 {\n\t\t\tassert half(i) == 0\n\t\t}\n' >>names/half_test.zg
printf '\t\t_ => assert false\n\t}\n}\n' >>names/half_test.zg
rewrite "the names" names/half.zg names/half_test.zg
grep -qF 'value3 := half(next())' names/half_test.zg || fail "the names: they become $(cat names/half_test.zg)"
grep -qF 'mut next2 := 0' names/half_test.zg || fail "the names: they become $(cat names/half_test.zg)"
(cd names && zerg test half.zg) >said 2>&1 || fail "the names: zerg test says $(cat said)"
echo "ok    the new names"

# A name with more than one '.' is a constant only through a mod.zg, and else a variant.
mkdir -p mods/deep mods/lib
printf 'pub const LOW := 1\n\npub const HIGH := 2\n' >mods/lib/limit.zg
printf 'pub import "pkg:lib/limit"\n\npub enum Side {\n\tLeft\n\tRight\n}\n' >mods/lib/mod.zg
printf 'import "pkg:lib"\n\npub fn tell(n: int, s: lib.Side) {\n\tmatch n {\n\t\tlib.limit.LOW => print "low"\n' >mods/deep/tell.zg
printf '\t\tlib.limit.HIGH => print "high"\n\t}\n\tmatch s {\n\t\tlib.Side.Left => print "left"\n' >>mods/deep/tell.zg
printf '\t\tlib.Side.Right => print "right"\n\t}\n}\n' >>mods/deep/tell.zg
printf 'import "pkg:deep/tell"\nimport "pkg:lib"\n\nfn main() {\n\ttell.tell(2, lib.Side.Left)\n}\n' >mods/main.zg
zerg run mods/main.zg >before.out || fail "a constant of a module: it exits $?"
(cd mods/deep && zerg desugar tell.zg) || fail "a constant of a module: zerg desugar exits $?"
grep -qF 'if n == lib.limit.LOW {' mods/deep/tell.zg || fail "a constant of a module: it becomes $(cat mods/deep/tell.zg)"
grep -qF 'match s {' mods/deep/tell.zg || fail "a variant of a module: it becomes $(cat mods/deep/tell.zg)"
zerg run mods/main.zg >after.out && cmp before.out after.out || fail "a constant of a module: it does something else"
echo "ok    the constants and the variants of a module"

printf 'fn main() {\n\tprint f"{1}"\n}\n' >good.zg
printf 'fn main( {\n}\n' >bad.zg
refused "a syntax error" 1 "bad.zg:1:10: expected ')', found '{'" good.zg bad.zg
echo "ok    a syntax error"

# deep <cases>: a match with that many cases, each on a line from 3 on
deep() {
	printf 'fn main() {\n\tmatch 7 {\n'
	i=0
	while [ "$i" -lt "$1" ]; do
		printf '\t\t%d => {}\n' "$i"
		i=$((i + 1))
	done
	printf '\t}\n}\n'
}
deep 99 >fits.zg
zerg desugar fits.zg || fail "the levels: 99 cases are refused"
zerg fits.zg -o fits || fail "the levels: 99 cases do not build after"
deep 100 >deep.zg
zerg deep.zg -o deep || fail "the levels: 100 cases do not build before"
refused "the levels" 1 "deep.zg:102:3: nested more than 100 levels deep [E114]" good.zg deep.zg
echo "ok    the levels"

code=0
zerg desugar >said 2>&1 || code=$?
[ "$code" = 1 ] && [ "$(cat said)" = "usage: zerg desugar <file.zg>..." ] ||
	fail "no file: zerg desugar exits $code, and says $(cat said)"
echo "ok    no file"

# Nothing is forbidden to root.
if [ "$(id -u)" != 0 ]; then
	mkdir locked
	cp good.zg locked/a.zg
	chmod 555 locked
	refused "a write that fails" 2 "" locked/a.zg
	chmod 755 locked
	echo "ok    a write that fails"
fi

mkdir examples
cp "$root"/examples/*.zg "$root"/examples/*.out examples/
rewrite "the examples" examples/*.zg
for src in examples/*.zg; do
	zerg run "$src" >said 2>&1 || fail "$src: it exits $? after: $(cat said)"
	cmp said "${src%.zg}.out" || fail "$src: it prints something else"
done
echo "ok    the examples"

# The compiler without its sugar builds zerg into the same binary as bin/zerg does.
mkdir -p copy/src copy/bin again
cp -R "$root/src/compiler" "$root/src/runtime" "$root/src/std" copy/src/
rewrite "the compiler" copy/src/compiler/*.zg copy/src/std/*.zg
zerg copy/src/compiler/zerg.zg -o copy/bin/zerg || fail "the compiler: zerg does not compile it without sugar"
(cd "$root" && "$dir/copy/bin/zerg" src/compiler/zerg.zg -o "$dir/again/zerg") || fail "the compiler: it fails without sugar"
cmp "$root/bin/zerg" again/zerg || fail "the compiler: it builds another zerg without sugar"
echo "ok    the compiler"

# make testdata runs the same tests before, with the same output and the same exit code.
if [ -d "$root/testdata/run" ]; then
	mkdir tests
	cp -R "$root/testdata/run" tests/
	find tests -name '*.zg' >list
	while read -r file; do
		rewrite "$file" "$file"
	done <list
	# The tests run in a folder of their own, since one of them wants a file not to be there.
	(cd tests && "$root/bin/testdata" "$root/bin/zerg" . run) >said 2>&1 ||
		fail "testdata/run: the tests fail without sugar: $(grep -v '^ok ' said)"
	echo "ok    testdata/run"
else
	echo "skip  testdata/run: the testdata submodule is not checked out"
fi
