#!/usr/bin/env bash
#
# refuse-check — every program here must be turned away BY THE COMPILER, by name.
#
# The gate is not that these fail. Most of them always failed; what differed is who said
# so. A program the compiler emits anyway reaches cc, which rejects generated C at a line
# number in a file under .zerg-cache that nobody wrote — a real error reported against a
# file the programmer cannot open. So each case asserts three things: a non-zero exit, the
# expected sentence, and NO mention of the cache. The third is the one that regresses
# silently, because a case that starts being emitted again still "fails".
#
# Cases are written here rather than in the test-data corpus because that corpus is a set
# of programs that must RUN; these are programs that must not build.

set -u

# shellcheck source=scripts/lib/diag.sh
. "$(dirname "$0")/lib/diag.sh"
# shellcheck source=scripts/lib/case.sh
. "$(dirname "$0")/lib/case.sh"

ZERG=${ZERG:-./bin/zerg}
ZERG0=${ZERG0:-./bin/zerg0}

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

pass=0
fail=0

# expect <compiler> <name> <code|sentence> [sentence] — the program arrives on stdin.
#
# A PLACE IS NO LONGER A FLAG. It was `place`, opt-in, and it had to be while the emitter's
# raises said only what and never where — the flag went from 73 to 149 the day the parser
# moved onto one channel, and each of those 149 was somebody remembering. All three stages
# report through a channel now (chk_at in check.zg, p_diag in parser.zg, c_diag in emit.zg),
# so the assertion is made of every `zerg` case below and there is no marker to forget. What
# a marker bought was the ability to leave one out, and there is nothing left to leave out.
#
# The seed is exempt for the reason its wording is: it is the tool that builds the shipping
# compiler, and its diagnostics are not part of the language's contract.
# EXPECT_EMIT is the stage a case is built at, and `bin` is right for all but a handful: the
# paragraph below says why linking for real is what makes the two cc assertions able to fire
# at all. A case with NO `fn main` cannot be linked — `E5001 this entry file declares no fn
# main` would be the refusal every time, and it would hide the one the case is about — so
# expect_lib builds it as a MODULE, which is what `zerg build` does with such a file and is
# the shape a defect at module level actually has.
EXPECT_EMIT=bin

expect_lib() {
	EXPECT_EMIT=lib
	expect "$@"
	EXPECT_EMIT=bin
}

# EXPECT_FINDINGS pins the COUNT, for a case whose claim is that its refusal is the only
# thing said — that a rule which follows from the refused form does not refuse it twice.
EXPECT_FINDINGS=

expect_alone() {
	EXPECT_FINDINGS=1
	expect "$@"
	EXPECT_FINDINGS=
}

expect() {
	local cc=$1 name=$2 want=$3
	shift 3

	# A SENTENCE MAY FOLLOW THE CODE, and it is there for one job: telling two cases of the
	# same rule apart. The code says which rule fired, so a case that is the only one of its
	# code needs nothing further — pinning its prose would only mean this turns red the next
	# time the prose gets better.
	#
	# WHATEVER FOLLOWS THE CODE IS THAT SENTENCE, and nothing else. It used to be told from a
	# MARKER by shape — a marker is one word, a sentence has a space in it — the way
	# reject-check still does it, and with `place` gone there is no marker here for the shape
	# rule to sort. What the rule was doing instead was dropping assertions on the floor:
	# `` '`#[obj]`' `` has no space in it, so it read as a marker, and the `flags` variable
	# that caught it was read by nothing. Five cases asserted their sentence and were checked
	# against none of it.
	local says=${1:-}
	shift || true

	# and an argument after it is a mistake rather than a marker. This is the half that keeps
	# the paragraph above true: a `place` typed out of habit, or a marker invented for a
	# future rule, would otherwise be accepted in silence — which is exactly how the five
	# above came to assert nothing.
	if [ $# -ne 0 ]; then
		echo "ARGS      $name — unrecognised argument \"$1\"; a case is <compiler> <name> <code|sentence> [sentence]"
		fail=$((fail + 1))
		return
	fi

	# A CASE MAY BE MORE THAN ONE FILE (scripts/lib/case.sh).
	local dir="$tmp/$name.d"
	local src="$dir/$name.zg"
	write_case "$dir" "$src"

	# `--emit bin`, not `--emit c`. The C stage stops BEFORE cc, so under it the two
	# assertions below about cc can NEVER FIRE — a program the compiler emits anyway and
	# only cc rejects looks ACCEPTED, and the cache path this script was written to watch
	# for cannot appear because cc never runs. That was true of all 75 cases here from the
	# day the script was written, and it was only noticed when reject-check.sh was written
	# beside it and had to answer the same question. Linking for real costs nothing while
	# the gate is green: a program the compiler refuses never reaches cc at all.
	local out status
	out=$("$cc" build --emit "$EXPECT_EMIT" -o "$tmp/$name.bin" "$src" 2>&1 >/dev/null)
	status=$?

	if [ $status -eq 0 ]; then
		echo "ACCEPTED  $name — the compiler emitted it instead of refusing"
		fail=$((fail + 1))
		return
	fi
	if is_crash "$status"; then
		echo "CRASHED   $name — the compiler died of signal $((status - 128)) instead of refusing"
		fail=$((fail + 1))
		return
	fi
	# A CODE, not a sentence, when the shipping compiler is the one being asked. `E1007` is
	# the identity of a refusal and the sentence beside it is prose that may be improved
	# without a gate turning red — which is the whole reason a code exists. A `want` that
	# looks like a code is compared as a code, by the one predicate that knows where this
	# compiler puts a code in a line (scripts/lib/diag.sh).
	#
	# The seed keeps sentence matching. Codes are the LANGUAGE's contract and the seed is
	# the tool that builds the shipping compiler, so its diagnostics are not part of it —
	# the same line docs/conformance.md draws when it declines to mark the seed's gaps.
	case $want in
	E[0-9][0-9][0-9][0-9])
		if ! opens_with_code "$out" "$want"; then
			echo "CODE      $name — wanted $want to open the message, got: $(echo "$out" | head -1)"
			fail=$((fail + 1))
			return
		fi
		;;
	*)
		# THE SHIPPING COMPILER'S CASES PIN A CODE, and this is what keeps that true as cases
		# are added: prose is what every case here used to assert, and a list that is mostly
		# codes with a few sentences left in it looks finished from the outside.
		if [ "$cc" = "$ZERG" ]; then
			echo "PROSE     $name — a \`zerg\` case asserts the rule's code, not its wording"
			fail=$((fail + 1))
			return
		fi
		case $out in
		*"$want"*) ;;
		*)
			echo "MESSAGE   $name — wanted \"$want\", got: $(echo "$out" | head -1)"
			fail=$((fail + 1))
			return
			;;
		esac
		;;
	esac
	if [ -n "$says" ]; then
		case $out in
		*"$says"*) ;;
		*)
			echo "MESSAGE   $name — wanted \"$says\", got: $(echo "$out" | head -1)"
			fail=$((fail + 1))
			return
			;;
		esac
	fi
	# CC MUST NOT BE THE ONE ANSWERING. The cache path is not the only shape a cc error takes
	# — a build given `-o` puts its intermediate C beside the output, and `#line` directives
	# point cc at the `.zg` the programmer wrote — so the SHAPE of the line is the tell that
	# survives both. Both questions are one predicate in diag.sh, asked the same way by the
	# three gates that judge a refusal; this script asked one of them for years before
	# reject-check.sh was written beside it and asked the other.
	if cc_answered "$out"; then
		echo "VIA CC    $name — cc answered this, not the compiler against the source"
		fail=$((fail + 1))
		return
	fi

	# AND IT MUST SPEAK THE READER'S VOCABULARY: a refusal may quote any name in the file and
	# no name the compiler minted for itself (`names_a_temp`, diag.sh). It is asserted of both
	# compilers because both mint names, and of every case rather than by a marker, for the
	# reason the two above are: a message naming a temporary passes every other assertion here.
	if names_a_temp "$out"; then
		echo "NAMES TEMP  $name — the message quotes \`$(temp_named "$out")\`, which is in no file the reader can open"
		fail=$((fail + 1))
		return
	fi

	if [ "$cc" = "$ZERG" ] && ! has_place "$out"; then
		echo "NO PLACE  $name — the refusal does not say where: $(echo "$out" | head -1)"
		fail=$((fail + 1))
		return
	fi

	local found
	found=$(printf '%s\n' "$out" | grep -c '^error:')
	if [ -n "$EXPECT_FINDINGS" ] && [ "$found" -ne "$EXPECT_FINDINGS" ]; then
		echo "COUNT     $name — wanted exactly $EXPECT_FINDINGS finding(s), got $found"
		fail=$((fail + 1))
		return
	fi

	pass=$((pass + 1))
}

# --- the shipped compiler ---------------------------------------------------------

expect "$ZERG" break-outside-loop E4001 <<'EOF'
fn main() {
	print "a"
	break
}
EOF

# INSIDE A BARE BLOCK, and the block is the whole case: `c_check_loop_jump` had no arm for
# one, so the walk never looked in, the rule never fired, and the `break` was emitted. What
# refused it was cc — _'break' statement not in loop or switch statement_, against generated
# code — which is the third thing the standing contract forbids, reached by a rule this
# compiler already had.
expect "$ZERG" break-in-a-bare-block E4001 <<'EOF'
fn main() {
	{
		break
	}
	print "a"
}
EOF

expect "$ZERG" break-in-select-arm E4001 <<'EOF'
fn gen(out: chan[int]<-) { out <- 1 }
fn main() {
	a := chan[int](1)
	spawn gen(a)
	select {
		v := <-a => { print v }
		_        => { break }
	}
}
EOF

# The terminal arm is gone: a select PICKS a ready arm and the loop ENDS. `close` in that
# position was an arm until this change, so it is refused by name rather than read as
# something else — and the message names the form that replaced it.
expect "$ZERG" terminal-arm-in-a-select E2001 <<'EOF'
fn main() {
	ch := chan[int](1)
	select {
		v := <-ch => print v
		close => print 0
	}
}
EOF

expect "$ZERG0" seed-terminal-arm-in-a-select "is not a select arm head" <<'EOF'
fn main() {
	ch := chan[int](1)
	select {
		v := <-ch => print v
		close => print 0
	}
}
EOF

# A receive answers `T?`, so a channel of optionals would make `nil` mean both "the value
# that was sent" and "the stream is over".
# GRAMMAR says `select-arm+`, and the reason is not pedantry: an empty select parks on no
# channel, so it never wakes — a hang with no cause to find. Both compilers say so.
# A cause chain is made of Errs. The `from` operand used to be read as whatever C type it
# happened to be and handed straight to the runtime, which takes a pointer — so an int cause
# came out as a cc warning about a generated file, not a Zerg diagnostic.
expect "$ZERG" from-cause-that-is-not-an-err E4002 <<'EOF'
fn f(n: int) -> int {
	raise ValueError("x") from n
}

fn main() {
	print f(1)
}
EOF

# A jump out of a guard would leave its handler installed on a frame that has returned.
expect "$ZERG" jump-out-of-a-guard E9043 <<'EOF'
fn f() -> int {
	r := guard {
		return 1
	}
	return r ?? -1
}

fn main() {
	print f()
}
EOF

# And the same jump one bracket deeper. `c_guard_no_jump` had no bare-block arm either, so
# the `return` left the guard unseen and E9043 never fired; what the reader got was
# _E3032 this function's answer is int, and this gives Result[int]_ — true about a
# consequence, and pointing nowhere near the `return` that caused it.
expect "$ZERG" jump-out-of-a-guard-from-a-bare-block E9043 <<'EOF'
fn f() -> int {
	r := guard {
		{
			return 1
		}
		2
	}
	return r ?? -1
}

fn main() {
	print f()
}
EOF

# The seed LOWERS guard, so it has to agree about this one. It used to accept the jump and
# emit a program that printed the right answer while leaving the handler installed on a frame
# that had returned — the next abort anywhere in the caller would longjmp into a stack frame
# that is gone.
expect "$ZERG0" seed-jump-out-of-a-guard "leaving a \`guard\` block" <<'EOF'
fn f(n: int) -> int {
	r := guard {
		if n > 0 {
			return 99
		}
		n
	}
	return r ?? -1
}

fn main() {
	print f(5)
}
EOF

expect "$ZERG" empty-select E2002 <<'EOF'
fn main() {
	for select {
	}
}
EOF

expect "$ZERG0" seed-empty-select "at least one arm" <<'EOF'
fn main() {
	select {
	}
}
EOF

# `chan[T?]` was checked here, and it does not belong here: it is not a form this compiler
# has yet to build, it is a form the LANGUAGE refuses (GRAMMAR group 9), so no future
# feature makes it legal and the case can never retire. It lives in reject-check.sh now,
# where a permanent rejection's lifetime says it belongs — with one case per POSITION that
# can spell the type, which is what the single-position check here was hiding.

# A select arm head is `_`, a receive or a send — and nothing else. This used to be
# accepted: ANY identifier before `=>` became the `_` arm, so a typo (or the old `done`
# spelling) silently made the select non-blocking AND dropped its terminal arm. Both compilers
# refuse it now, which is why it is checked twice.
expect "$ZERG" select-arm-head-typo E2003 <<'EOF'
fn gen(out: chan[int]<-) { out <- 1 }
fn main() {
	a := chan[int](1)
	spawn gen(a)
	for {
		select {
			v := <-a => print v!
			closed => break
		}
	}
}
EOF

expect "$ZERG0" seed-select-arm-head-typo "is not a select arm head" <<'EOF'
fn gen(out: chan[int]<-) { out <- 1 }
fn main() {
	a := chan[int](1)
	spawn gen(a)
	for {
		select {
			v := <-a => print v!
			closed => break
		}
	}
}
EOF


# A match lowers to a chain of ternaries whose LAST arm is the final `else`, untested. So a
# match missing a case never failed — it answered the last arm's body for everything nothing
# else matched: `C` came back "b" below, and `f(3)` came back "b" in the int case. A wrong
# answer with no diagnostic is the outcome this repo does not tolerate, and the seed has
# refused both since it had enums.
expect "$ZERG" non-exhaustive-enum-match E4019 <<'EOF'
enum K {
	A
	B
	C
}

fn name(k: K) -> str {
	return match k {
		K.A => "a"
		K.B => "b"
	}
}

fn main() {
	print name(A)
}
EOF

expect "$ZERG" non-exhaustive-int-match E4036 <<'EOF'
fn f(n: int) -> str {
	return match n {
		1 => "a"
		2 => "b"
	}
}

fn main() {
	print f(3)
}
EOF

# An arm's guard goes BEFORE the `=>` (GRAMMAR#match-arm). Written after the body it was silently
# DROPPED, so the arm compiled unconditional AND counted toward exhaustiveness as if it had
# no guard — the two halves of the guard rule, both wrong, from one easy typo.
expect "$ZERG" arm-guard-after-the-body E2030 "goes before the \`=>\`" <<'EOF'
fn f(n: int) -> str {
	return match n {
		1 => "one" if n > 0
		_ => "rest"
	}
}

fn main() {
	print f(1)
}
EOF

# A guard makes an arm conditional, so it covers nothing: the compiler cannot prove the guard
# holds (GRAMMAR#match-arm), and `A` below is uncovered even though it is named.
expect "$ZERG" guarded-arm-covers-nothing E4019 <<'EOF'
enum K {
	A
	B
}

fn f(k: K) -> str {
	return match k {
		K.A if true => "a"
		K.B => "b"
	}
}

fn main() {
	print f(A)
}
EOF

# An arm after an unguarded catch-all is dead, and worse: the lowering hands the LAST arm the
# `else`, so the arm that can never match is the one that runs by default.
expect "$ZERG" arm-after-the-catch-all E4032 <<'EOF'
enum K {
	A
	B
}

fn f(k: K) -> str {
	return match k {
		_ => "rest"
		K.A => "a"
	}
}

fn main() {
	print f(B)
}
EOF

# A discriminant belongs to a C-style integer enum, and only to one (GRAMMAR#variant): a payload
# enum's tag is opaque and match-only, so neither direction of the reading is offered on it.
expect "$ZERG" discriminant-of-a-payload-enum E4006 <<'EOF'
enum E {
	P(int)
	Q
}

fn main() {
	print int(Q)
}
EOF

expect "$ZERG" reverse-of-a-payload-enum E4014 <<'EOF'
enum E {
	P(int)
	Q
}

fn main() {
	# not `print` of the enum itself: a composite has no rendering, and that rule now
	# answers first, which would make this case measure the wrong refusal
	e := E.of(1) ?? Q
	print 1
}
EOF

expect "$ZERG" discriminant-on-a-payload-declaration E2010 <<'EOF'
enum E {
	P(int) = 3
	Q
}

fn main() {
	print "x"
}
EOF

# ...including one whose declared value HAPPENS to equal its position, which is otherwise
# indistinguishable from declaring nothing — so it was read and then quietly dropped.
expect "$ZERG" discriminant-that-looks-like-its-position E2010 <<'EOF'
enum E {
	P(int) = 0
	Q = 1
}

fn main() {
	print "x"
}
EOF

# A carrier is not a value to convert: `int(k)` over a `K?` cast the carrier STRUCT, which
# cc rejected against generated code. The unwrap belongs to the programmer.
expect "$ZERG" conversion-of-a-carrier E4012 <<'EOF'
enum K {
	A
	B
}

fn main() {
	k := K.of(1)
	print int(k)
}
EOF

# An enum's ONE conversion is `int`, its discriminant. Every other one fell through to a
# plain C cast of the tagged-union STRUCT.
expect "$ZERG" non-int-conversion-of-an-enum E4013 <<'EOF'
enum K {
	A
	B
}

fn main() {
	print float(A)
}
EOF

# Each side of an Either holds exactly one value.
expect "$ZERG" either-side-with-two-values E4004 <<'EOF'
fn f() -> Result[int] {
	return Either.Left(1, 2)
}

fn main() { print f() ?? 0 }
EOF

expect "$ZERG" repeated-discriminant E3095 <<'EOF'
enum K {
	A = 1
	B = 1
}

fn main() {
	print int(A)
}
EOF

# Every carrier in this backend has a `tag`, so a variant pattern applied to the wrong type
# COMPILED and compared unrelated numbers. Over a `K?` the optional's present-tag is 0 and
# the first variant's tag is 0, so this took the `A` arm for every present value.
expect "$ZERG" variant-pattern-on-an-optional E4018 <<'EOF'
enum K {
	A
	B
}

fn main() {
	k := K.of(1)
	print match k {
		K.A => "a"
		_ => "other"
	}
}
EOF

# `Ref[T]` in the two TYPE positions. Both used to answer "no type named `Ref`" — the
# misspelling message — because a type position asked only about the fixed-width ladder
# while `Ref(v)` in a CALL had been named all along. They now go through the one built-in
# namer, so a name is answered the same way wherever it is written.
# A GENERIC STRUCT IS BUILT, so what is refused is what a use of one can still get wrong. A
# TEMPLATE NAMED WITHOUT ITS ARGUMENTS is not an unknown type — `B` is declared, and what is
# missing is the thing that makes it one, which is what the sentence has to say.
expect "$ZERG" a-template-without-arguments E4094 'without arguments' <<'EOF'
struct B[T] {
	pub n: T
}

fn main() {
	b: B = B(1)
	print b.n
}
EOF

# AND A PARAMETER NO ARGUMENT CAN SOLVE. A construction solves its own parameters from the
# ARGUMENTS — docs/core/type-system.md, "`T` comes from the arguments, never from where the
# answer lands" — so what is refused is a parameter no field's type mentions, which is the
# same shape a generic `fn` call is refused for and the same sentence.
#
# IT REFUSED THE WRONG THING FIRST. This case read `b := B(1)` and expected the CONSTRUCTION
# to be refused for having no position to read, which is exactly the rule that sentence says
# does not exist. `oracle` found it, over a corpus case the seed had right.
expect "$ZERG" a-type-parameter-no-field-mentions E4095 'not decided by this construction' <<'EOF'
struct B[T] {
	pub n: int
}

fn main() {
	b := B(1)
	print b.n
}
EOF

# A `spec` is read and DROPPED — it is not a type and nothing dispatches on it — so this
# compiled and ran with no `show` at all, and the declared interface meant nothing.
# Enforcing the required members is the least it can mean.
# and the other half: a member supplied by a SEPARATE inherent block, declared after the
# spec impl. Checking at the `impl` made the answer depend on where the blocks sat.
# Left and Right name the two SIDES of an Either and have no type of their own, so they are
# read where the wanted type is known. Written where there is none, the compiler says which
# of the two problems it is — a form used without its context, not a form that does not exist.
expect "$ZERG" carrier-constructor-without-a-context E4033 <<'EOF'
fn main() {
	x := Either.Left(1)
	print 1
}
EOF

# The two sides of an Either must DIFFER: an injection could otherwise reach both, and
# nothing at the match would tell which one it took.
expect "$ZERG" either-with-equal-sides E2006 <<'EOF'
fn f(n: int) -> Either[int, int] {
	return Either.Left(n)
}
fn main() { print 1 }
EOF

# --- every form is HANDLED: implemented, or refused by name ------------------------
#
# `parse_primary` used to end `p_advance(p); return ENil` — an unread token was consumed and
# the expression became nil, which emits `0`. So every form this parser did not know became
# the number zero, in silence. These are the forms that landed there, plus the ones that
# reached cc or the linker instead. None of them may do either now.

# `print 1 as 2` is TWO statements with nothing between them: `as` joins an import spec and a
# pattern and is not an operator, so it can neither continue the expression nor start a
# statement. It used to be read as a second statement and reported as "`as` is not an
# expression this compiler reads" — true, and one step past the reason. The separator is what
# the seed answers, and now both compilers do.
expect "$ZERG" unread-token-in-an-expression E2005 <<'EOF'
fn main() {
	print 1 as 2
}
EOF

# THE ASSOCIATED VALUE IS BUILT, and this is the reading it makes possible to get wrong: a type
# is not a value, so `B.NOPE` is a name an `impl B` never declared. Before it, the type name
# lowered AS a value and `zg_B.zg_NOPE` reached cc as `expected ')'` — an escape the standing
# contract has no room for, and one every struct in the language could reach.
expect "$ZERG" a-struct-qualified-name-that-is-not-one E4089 <<'EOF'
struct B {
	pub n: int
}

impl B {
	LIMIT := 5
}

fn main() { print B.NOPE }
EOF

# `#[repr]`, `#[packed]` and `#[align]` are RESERVED on docs/core/decorators.md and unbuilt
# here, which is what E9xxx is for. Every other name is not a decorator in any Zerg — the set is
# closed and compiler-owned — and that permanent rule is reject-check's (E2076).
expect "$ZERG" a-reserved-layout-decorator E9005 <<'EOF'
#[repr]
struct P {
	pub x: int
}

fn main() { print 1 }
EOF

# `#[derive(Eq)]` + `==` used to be refused here. It is a FEATURE now, and what a working
# form owes is a program that runs, so it moved to the codegen corpus. What is left refused
# on this subject is the derive this compiler still does not write — see
# derive-of-an-unbuilt-spec below, and the two `Ord` preconditions beside it.

expect "$ZERG" equality-with-no-eq E4020 <<'EOF'
struct P {
	pub x: int
}

fn main() {
	print P(1) == P(1)
}
EOF

# A SPEC THE PRELUDE PROMISES AND NOBODY DECLARES. `E3013` is cased for one name; the chapters
# name more. `Hash` was this case until the compiler declared it; `Error` is the one a reader
# meets next, through the error tier.
expect "$ZERG" impl-error-no-such-spec E3013 'no spec named `Error`' <<'EOF'
struct P {
	pub a: int
}

impl Error for P {
	fn message() -> str {
		return "p"
	}
}

fn main() {
	print 1
}
EOF

# A CHANNEL AND A CARRIER are not values to compare, and both used to slip past the guard —
# a `chan` fell to the numeric path and compared two POINTERS. One predicate answers both,
# and it is the same one `T: Eq` asks.

expect "$ZERG" equality-on-a-channel E4034 <<'EOF'
fn main() {
	c := chan[int](1)
	d := chan[int](1)
	print c == d
}
EOF

expect "$ZERG" generic-bound-on-a-carrier E4010 <<'EOF'
fn same[T: Eq](a: T, b: T) -> bool {
	return a == b
}

fn main() {
	x: int? = 1
	print same(x, x)
}
EOF

expect "$ZERG" derive-ord-over-a-float E4098 <<'EOF'
#[derive(Eq, Ord)]
struct P {
	pub a: int
	pub r: float
}

fn main() {
	print P(1, 2.0) < P(2, 1.0)
}
EOF

# THE EXCLUSION IS ABOUT THE VALUE, so neither a payload nor a typedef's name gets past it. A
# typedef of `int` is the case that says the walk through `type` did not just refuse them all.

expect "$ZERG" derive-ord-over-a-float-payload E4098 'the payload of `A` is a `float`' <<'EOF'
#[derive(Eq, Ord)]
enum E {
	A(float)
}

fn main() {
	print E.A(1.0) < E.A(2.0)
}
EOF

expect "$ZERG" derive-ord-over-a-typedef-of-a-float E4098 'the field `t` is a `float`' <<'EOF'
type C = float
type D = C

#[derive(Eq, Ord)]
struct P {
	pub t: D
}

fn main() {
	print P(D(C(1.0))) < P(D(C(2.0)))
}
EOF

expect "$ZERG" derive-ord-over-another-modules-typedef E4098 'the field `t` is a `float`' <<'EOF'
import "./geo"

#[derive(Eq, Ord)]
struct P {
	pub t: geo.C
}

fn main() {
	print P(geo.C(1.0)) < P(geo.C(2.0))
}
--- geo/mod.zg
pub type C = float
EOF

# A `Ref[T]` is an identity as a channel is, and it used to reach cc's `==` as two pointers.
expect "$ZERG" equality-on-a-ref E4034 '`==` on a Ref[int]' <<'EOF'
fn main() {
	print Ref(1) == Ref(1)
}
EOF

expect "$ZERG" derive-eq-over-a-ref E4034 '`==` on a Ref[int]' <<'EOF'
#[derive(Eq)]
struct P {
	pub r: Ref[int]
}

fn main() {
	print P(Ref(1)) == P(Ref(1))
}
EOF

expect "$ZERG" derive-eq-over-a-ref-payload E4034 '`==` on a Ref[int]' <<'EOF'
#[derive(Eq)]
enum E {
	A(Ref[int])
}

fn main() {
	print E.A(Ref(1)) == E.A(Ref(1))
}
EOF

expect "$ZERG" derive-ord-without-eq E4099 <<'EOF'
#[derive(Ord)]
struct Q {
	pub a: int
}

fn main() {
	print Q(1) < Q(2)
}
EOF

expect "$ZERG" derive-of-a-user-spec E4024 <<'EOF'
spec Show {
	fn show() -> str
}

#[derive(Show)]
struct P {
	pub x: int
}

fn main() { print 1 }
EOF

# A DECORATOR WITH NOTHING UNDER IT AT ALL — the last item in the file. This is the whole of
# what E2007 says, and it used to be said about `#[derive(Eq)] fn main()` as well, where there
# very much IS a declaration under it: the pending list was only ever drained by a `struct`,
# an `enum` or a `spec`, so every other declaration walked past it and the leftover was
# reported at `Eof` as though nothing had followed.
expect "$ZERG" derive-with-no-declaration E2007 <<'EOF'
fn main() { print 1 }

#[derive(Eq)]
EOF

# THE DECLARATION THAT FOLLOWS IS ONE A DECORATOR CANNOT GO ON. Four spellings, one rule —
# and the `impl` one was not refused at all: the pending derive survived the block and landed
# on whichever `struct` was declared next, which is a decorator silently changing a type the
# reader never decorated.
expect "$ZERG" derive-on-a-function E2066 '`#[derive(Eq)]`' <<'EOF'
#[derive(Eq)]
fn f() {
	print 1
}

fn main() { f() }
EOF

expect "$ZERG" derive-on-a-type-alias E2066 '`#[derive(Eq)]`' <<'EOF'
#[derive(Eq)]
type X = int

fn main() { print 1 }
EOF

# `#[obj]` RIDES THE SAME PENDING LIST under a marker no spec name can be, and every sentence
# about that list spelled it as a derive — so `#[obj] fn f()` reported `#[derive(#obj)]`,
# quoting a decorator the program does not contain.
expect "$ZERG" obj-on-a-function E2066 '`#[obj]`' <<'EOF'
#[obj]
fn f() {
	print 1
}

fn main() { f() }
EOF

# `#[test]` GOES THE OTHER WAY: it is the one decorator whose declaration is a `fn`, so the
# rule cannot be "a decorator leads a type" and the sentence cannot say so either. A reader who
# writes `#[test]` on a struct and is told it belongs on a `struct` has been handed the other
# decorator's advice, which is how `#[obj] fn f()` used to report `#[derive(#obj)]`.
expect "$ZERG" test-on-a-struct E2066 '`#[test]`' <<'EOF'
#[test]
struct P {
	pub x: int
}

fn main() { print P(1).x }
EOF

expect "$ZERG" derive-on-an-impl E2066 '`#[derive(Eq)]`' <<'EOF'
struct P {
	pub x: int
}

#[derive(Eq)]
impl P {
	fn get() -> int {
		return this.x
	}
}

fn main() { print P(1).get() }
EOF

# A FIELD DEFAULT IS BUILT; a field default that reads ANOTHER FIELD is not, and it is the
# same shape docs/code/functions.md records for a parameter default reading an earlier
# parameter. The default is materialised at the construction, where a field is not a name in
# scope — so with a module constant of the same name it would quietly read that instead.
expect "$ZERG" field-default-reading-an-earlier-field E9071 <<'EOF'
a := 100

struct P {
	pub a: int
	pub b: int = a * 2
}

fn main() { print P(3).b }
EOF

# THE OTHER HALF OF THAT NUMBER (#87). `fnames` is every field including this one and the ones
# after it, so a default reading ITSELF and one reading a LATER field both wore the same
# `NotImplemented:` — and evaluation is left to right, so neither has a value to read in any
# order. There is no day that code would have retired on.
expect "$ZERG" field-default-reading-a-later-field E4080 <<'EOF'
struct P {
	pub a: int = 1
	pub b: int = c
	pub c: int = 3
}

fn main() { print P().b }
EOF

# THE `is` FAMILY. The case above tests a primitive; docs name a STRUCT and the two error
# kinds that are not in the taxonomy, and each is a different sentence out of the same rule.
# A TUPLE PATTERN'S ARITY IS A FACT ABOUT THE TYPE, so it is checked rather than left to cc.
# Both of these used to be an IndexError out of the compiler itself — the walk that registers an
# arm's bindings indexed a type list that was not there.
expect "$ZERG" a-tuple-pattern-of-the-wrong-arity E4082 <<'EOF'
fn main() {
	print match (1, 2) {
		(a, b, c) => a
	}
}
EOF

expect "$ZERG" a-tuple-pattern-on-something-else E4083 <<'EOF'
fn main() {
	print match 1 {
		(a, b) => a
	}
}
EOF

# A LIST PATTERN TAKES ONE `..`. With two, no element has a position: the ones after the first
# are counted from the front and the ones before the second from the back, and nothing decides
# where the middle belongs. This is the shape that has no answer whatever the list pattern grows into,
# that would have no answer even once it is.
expect "$ZERG" a-list-pattern-with-two-rests E2078 <<'EOF'
fn main() {
	print match [1, 2, 3] {
		[..a, ..b] => 0
		_ => 1
	}
}
EOF

# A `spec` ON THE RIGHT IS A DIFFERENT QUESTION. `x is A` asks what a value IS, and a spec
# names no type a concrete value can equal — "does this int implement Greet" is a question
# about the TYPE, answered by a bound. It is refused rather than folded, because folding it
# would answer `false` about an operand whose type may well implement the spec.
#
# The operand that DOES have an answer is a box, and it has one now: `t is A` reads the
# witness table the value was boxed against (docs/core/specs.md, Type tests).
expect "$ZERG" is-a-spec-name E9078 'is Greet' <<'EOF'
spec Greet {
	fn hello() -> str
}

fn main() {
	x := 3
	print x is Greet
}
EOF

# A NAME THAT NEEDS ARGUMENTS. `list` denotes no complete type, so there is nothing to put on
# the right of the comparison — and a fold would have answered `false` for a value that IS a
# list, which is the one wrong answer this refusal exists to prevent.
expect "$ZERG" is-an-incomplete-type E9078 'is list' <<'EOF'
fn main() {
	xs := [1, 2]
	print xs is list
}
EOF

# AN ALIAS IS THE SAME TRAP ONE STEP ALONG: `bytearray` is `list[byte]`, which renders as a
# spelling the bare name can never equal.
expect "$ZERG" is-a-builtin-alias E9078 'is bytearray' <<'EOF'
fn main() {
	xs := [1, 2]
	print xs is bytearray
}
EOF

# THE TWO KINDS THAT WERE ONLY NAMES (#465). `UnwrapError` and `MatchError` were refused under
# E9078 while the taxonomy had them and no tag did. Both are kinds now and `is` answers each from
# the tag (the corpus pins that half). `MatchError` is the one a program cannot build: coverage
# is checked at compile time, so no match fails at run time and a raised one would be a lie.
expect "$ZERG" matcherror-not-constructible E4063 '`MatchError` is testable but not constructible' <<'EOF'
fn main() {
	raise MatchError("x")
}
EOF

# AN ERROR KIND IN A TYPE POSITION is a name the language has, so it is refused as the unbuilt
# form it is rather than as a name nothing declares (#465). A constructible kind, an `is`-only
# one and the two that were only names are asked alike: the rule is the kind table, not a name.
for kind in ValueError StopIteration UnwrapError MatchError; do
	expect "$ZERG" "kind-as-type-$kind" E9124 "the error kind \`$kind\` as a type" <<EOF
fn f() -> Either[int, $kind] {
	return Either.Left(1)
}

fn main() {
	print f() ?? 0
}
EOF
done

# THE OTHER HALF OF THAT NUMBER (#87). `kind == 0` was asked before any "does this name a
# type" question, so a `spec` the file declares two lines up and a name nothing declares
# anywhere were one raise — and `NotImplemented:` is true of the first and false of the
# second. A type position already knows how to answer the second, and now does.
expect "$ZERG" is-a-name-nothing-declares E4056 'no type named `Banana`' <<'EOF'
struct P {
	pub a: int
}

fn main() {
	p := P(1)
	print p is Banana
}
EOF

# A body that declares a result and falls off the end used to emit a C function with no
# return: the call answered whatever was in the return register.
expect "$ZERG" body-falls-off-the-end E4023 <<'EOF'
fn f(n: int) -> int {
	if n > 0 {
		return 1
	}
}

fn main() { print f(1) }
EOF

expect "$ZERG" struct-cycle-by-value E4026 'no edge of it is a carrier' <<'EOF'
struct A {
	pub b: B
}

struct B {
	pub a: A
}

fn main() { print 1 }
EOF

# THE SAME CYCLE UNDER A `#[derive]`, between two enums: the derive asks whether a copy is
# owed before the declaration sweep reaches the cycle, and that walk followed the cycle until
# the compiler's own stack overflowed.
expect "$ZERG" enum-cycle-by-value-derived E4026 'no edge of it is a carrier' <<'EOF'
#[derive(Eq, Hash)]
enum A { X(int, B, str); E }

#[derive(Eq, Hash)]
enum B { Y(A, bool); Z(int) }

fn main() { print A.E == A.E }
EOF

# A struct and an enum holding each other by value under a derive: the same walk, entered
# from the struct's field rather than from a payload.
expect "$ZERG" struct-enum-cycle-by-value-derived E4026 'no edge of it is a carrier' <<'EOF'
#[derive(Eq, Hash)]
struct W { pub n: int = 0; pub t: Tm; pub s: str = "" }

#[derive(Eq, Hash)]
enum Tm { Leaf(int); Node(int, W) }

fn main() { print Tm.Leaf(1) == Tm.Leaf(1) }
EOF

# AND THE SAME CYCLE WITH A CARRIER ON IT IS NOT REFUSED — it is a linked list, and #171
# builds it. There is no `expect` for that here, because this file is the refusals; what
# holds the positive half is `codegen/struct_self_recursive` in the corpus, and the two
# together are what make `E4026` mean the narrower thing rather than merely say it.

# A NAME NOTHING BINDS is the commonest mistake anyone makes, and it used to be spelled
# `zg_<n>` and handed to cc. So did a call to a function nothing declares — which is also
# how a specified-but-unbuilt built-in such as `sizeof` arrived.
expect "$ZERG" undefined-name E3069 <<'EOF'
fn main() {
	print nope
}
EOF

expect "$ZERG" undefined-function E4016 <<'EOF'
fn main() {
	print nope(1)
}
EOF

# THE SAME CALL AT MODULE LEVEL, AND NEITHER FILE DECLARES A `main` — which is the whole of
# what these two add, and it is the condition the defect actually had. A module-level
# initializer is lowered inside the ENTRY's wrapper, and that wrapper is only written for a
# unit that declares `main`; c_const_globals runs everywhere and infers each row's type, but
# inference is silent about a callee nothing declares. So `zerg build` on a module — its
# documented behaviour when the entry has no `main`, an object rather than an executable —
# resolved NOTHING at module level: the second case below is the issue's own repro, and it
# built, linked and exited 0 with no `nope` anywhere in the program.
#
# The seed refused both all along and pointed at the call rather than the declaration, which
# makes this a rule the shipping compiler LOST on the way to self-hosting — the shape
# reject-check's header describes and the reason `$ZERG0` is an oracle at all.
# --- import paths ------------------------------------------------------------------------
#
# An import path is a PREFIX and a PACKAGE PATH (GRAMMAR#import-path), and E5012 is the one
# code for a string that is neither. Every shape below fails the same test — a segment that is
# not a `[a-z][a-z0-9_]*` package name — so they are one rule wearing several sentences, and
# the sentence is what each case pins.
#
# `..` FIRST, because it is the one a person actually types. It is also the one that got
# classified wrong while this was being written: `..` holds two dots, a first segment holding a
# dot is the test for a HOST, and `../shared` was answering _a remote package … names a host_.
expect "$ZERG" an-import-reaching-above-the-project E5012 'is not part of an import path' <<'EOF'
import "../shared"

fn main() {
	print 1
}
EOF

# A LEADING `/` IS A PREFIX NOW — this package's root — so what is left to refuse are the two
# strings that name no root at all. An import path is never a filesystem path: `/x` is `x` under
# the package root, not `/usr/x`.
expect "$ZERG" an-import-path-with-a-doubled-root E5012 '`//` names no root' <<'EOF'
import "//abs/x"

fn main() {
	print 1
}
EOF

expect "$ZERG" an-import-path-that-is-only-the-root E5012 'names no module on its own' <<'EOF'
import "/"

fn main() {
	print 1
}
EOF

# A SECOND SPELLING OF ONE PATH. Nothing is normalised here, and that is the decision rather
# than an omission: cleaning `./x/` into `./x` makes two spellings one module, and a module's
# identity goes back to being computed from whatever somebody happened to type.
expect "$ZERG" an-import-path-spelled-twice E5012 'has an empty segment' <<'EOF'
import "./x/"

fn main() {
	print 1
}
EOF

expect "$ZERG" an-import-naming-a-file E5012 'names a MODULE and not a file' <<'EOF'
import "./x.zg"

fn main() {
	print 1
}
EOF

# UPPER CASE IS OUTSIDE THE GRAMMAR, and that is what keeps the one difference between the two
# filesystems this compiler ships for — macOS folds case, Linux does not — from deciding
# whether a program builds.
expect "$ZERG" an-import-path-in-upper-case E5012 'is not a package name' <<'EOF'
import "./Http"

fn main() {
	print 1
}
EOF

# A module's last segment is BOUND AS AN IDENTIFIER. All 45 reserved words are legal package
# names by the character grammar, and this used to be reported at the USE — `match.hit()` read
# as the keyword, answering _E2074 `.` is not an expression this compiler reads_, which is a
# true sentence about a line that is not the mistake.
expect "$ZERG" an-import-named-for-a-reserved-word E5012 'is a reserved word' <<'EOF'
import "./match"

fn main() {
	print 1
}
EOF

# THE ACTION IS A NAMED FUNCTION. The cell's drop slot is one `void (*)(void*)`, and a held
# function value carries an environment beside it that the slot has nowhere to keep — so the
# second argument is a name that resolves to a function, and anything else is told so.
expect "$ZERG" ref-drop-that-is-not-a-function E4097 'has to be a NAMED function' <<'EOF'
fn main() {
	f := 5
	r := Ref(1, f)
	print deref(r)
}
EOF

# `deref` READS A BOX, and what is refused is asking it of something else. `Ref[T]` is built
# now, so the five cases that pinned its absence are gone; this is the rule that took their
# place, and it is a wrong program rather than an unbuilt form.
expect "$ZERG" deref-on-a-non-ref E4096 'reads a `Ref[T]`' <<'EOF'
fn main() {
	print deref(5)
}
EOF

# THE REMOTE SHAPE IS RESERVED, which is why it is refused HERE and not as an unresolved
# import: a package name may not hold a dot, so a first segment that holds one can only be a
# host, and nothing else can ever take the shape. The sentence says the layer is not built and
# says nothing further — how a remote package is fetched, named or versioned is undecided, and
# a promise in a diagnostic is still a promise.
expect "$ZERG" a-remote-package E9105 <<'EOF'
import "github.com/a/b"

fn main() {
	print 1
}
EOF

expect_lib "$ZERG" undefined-function-in-a-module-constant E4016 <<'EOF'
const N := nope()
EOF

expect_lib "$ZERG" undefined-function-in-a-top-level-binding E4016 <<'EOF'
a := nope().run()
EOF

# THE THIRD OF THE THREE, and it became reachable the moment a generic method was built. A
# witness table holds one slot per required member and a generic one would need one per type
# ARGUMENT, so a box has nothing to dispatch it through. Unrefused, the answer came out as
# _this function's answer is int, and this gives T_ — about a parameter the reader can see and
# a reason they cannot.

expect "$ZERG" a-generic-method-on-a-box E3157 'nothing to dispatch it through' <<'EOF'
spec Mapper {
	fn pick[T](v: T) -> T
	fn n() -> int
}

struct A {
	pub k: int
}

impl Mapper for A {
	fn pick[T](v: T) -> T {
		print this.k
		return v
	}

	fn n() -> int {
		return this.k
	}
}

fn go(m: Mapper) -> int {
	return m.pick(1)
}

fn main() {
	print go(A(4))
}
EOF

# A BOX OFFERS WHAT DISPATCHES THROUGH `this` ALONE (docs/core/specs.md). `eq`'s other operand
# is a `This` — exactly the concrete type erasure removed — so a witness table has no slot for
# it and two boxed values are never comparable by value. Until this stood, cc answered: _no
# member named `eq`_, about generated C.
#
# It refuses the CALL and not the type. `fn go(a: Same, b: Same)` is a well-formed signature;
# what cannot be done is asking one box to compare itself with another.

expect "$ZERG" a-binary-member-on-a-box E3155 'takes another Same' <<'EOF'
spec Same {
	fn eq(other: This) -> bool
}

struct N {
	pub v: int
}

impl Same for N {
	fn eq(other: This) -> bool {
		return this.v == other.v
	}
}

fn go(a: Same, b: Same) -> bool {
	return a.eq(b)
}

fn main() {
	print go(N(1), N(1))
}
EOF

# An INHERENT method on a built-in is what stays refused; a spec's impl on one is built, which
# is how `codec` gives each primitive its row.
expect "$ZERG" impl-on-a-primitive E9047 <<'EOF'
impl int {
	fn tag() -> int {
		return 1
	}
}

fn main() {
	print 1
}
EOF

# GRAMMAR#impl-decl derives type parameters on the `impl` itself — `impl generics? …` —
# and its comment says why they sit there: a `T` introduced at that position is what the
# TARGET is allowed to spell. There was no parse path for it at all, so the head began at
# a `[` where a name was expected and the compiler answered "an `impl` needs a name, and
# `[` is not one": a complaint about the token under the cursor, for a production the
# grammar derives in full. The parameters are read now, and the form is named.

# A TARGET WITH TYPE ARGUMENTS NAMES A SPECIALIZATION, and an `impl` on one is built: the
# applied name is a type. What is left of the gap is the BUILT-IN container, which is not a
# declared type at all — a `list[int]` is `TList(TInt)` — so there is no name to key an
# implementation by.

expect "$ZERG" impl-on-a-builtin-container E9038 'on `list[int]`' <<'EOF'
spec Size {
	fn size() -> int
}

impl Size for list[int] {
	fn size() -> int {
		return 1
	}
}

fn main() {
	print 1
}
EOF

# AND THE ARITY, from the side a declaration that takes NO parameters is on. It used to be
# accepted with the `[int]` silently erased, then refused as `no type named Box[int]` — true,
# and silent about the `[int]` that made it so.
expect "$ZERG" an-application-of-a-plain-type E4093 'has 0 type parameters' <<'EOF'
struct Box {
	pub v: int
}

impl Box[int] {
	fn get() -> int {
		return this.v
	}
}

fn main() {
	print 1
}
EOF

expect "$ZERG" parameterized-bound E9001 <<'EOF'
spec Same[T] {
	fn same(o: T) -> bool
}

spec Ix[K: Same[int]] {
	fn at(k: K) -> int
}

fn main() {
	print 1
}
EOF

# A CALLEE THAT IS NOT A NAME. Three forms reached the emitter as `ECall("", args)` and were
# reported as ``undefined function ` ``` — an empty name, naming nothing, for a program with
# no typo in it. They were one root cause and three separate unbuilt features.
#
# ALL THREE ARE BUILT: `fs[0](…)` calls the element and a lambda called where it is written calls
# the lambda (#172), and `p?.m(…)` calls `m` when `p` is present (#439), so the cases left this
# file for the corpus, where a form that WORKS is pinned.
#
# WHAT A VALUE CALLEE CAN STILL GET WRONG is not being a function, and that is a wrong program
# rather than an unbuilt form: there is nothing to look up, only a type that is not a `fn`.
expect "$ZERG" callee-value-is-not-a-function E4101 'has to be a function VALUE' <<'EOF'
fn main() {
	xs := [1, 2]
	print xs[0](5)
}
EOF

# A `spawn` AND A `defer` CANNOT TAKE A FUNCTION VALUE, which the ordinary call can. Both
# lower to a C THUNK — `static void zg_spawn_1(void *p) { … }` — whose body names a symbol,
# and a value has none: `spawn work()` on a named closure emitted `zg_work()` and cc reported
# a call to an undeclared function, at a line under .zerg-cache. The thunk's one `void *` is
# already the argument snapshot, so a closure's environment has nowhere to go either.
expect "$ZERG" spawn-of-a-named-closure E9103 'a `spawn` of `work`' <<'EOF'
fn main() {
	work := fn () {
		print "hi"
	}
	spawn work()
}
EOF

expect "$ZERG" defer-of-a-named-closure E9103 'a `defer` of `work`' <<'EOF'
fn main() {
	work := fn () {
		print "bye"
	}
	defer work()
	print "hi"
}
EOF

# A NAMED ARGUMENT is GRAMMAR#arg's `( identifier ':' )? expr`, the sanctioned way to skip
# the middle (docs/code/functions.md). It is BUILT (#173), in a call and in a construction
# alike, so both of its cases have left this file for the corpus — where a form that works is
# pinned. What stays here is every way the names can fail to pick a parameter, which is a
# wrong program rather than a missing form.

expect "$ZERG" named-argument-unknown E4106 'names no parameter' <<'EOF'
fn f(a: int, b: int) -> int {
	return a - b
}

fn main() {
	print f(a: 1, z: 5)
}
EOF

expect "$ZERG" named-argument-twice E4107 'already gives' <<'EOF'
fn f(a: int, b: int) -> int {
	return a - b
}

fn main() {
	print f(1, a: 5)
}
EOF

expect "$ZERG" positional-after-a-named-argument E4108 'no longer readable' <<'EOF'
fn f(a: int, b: int) -> int {
	return a - b
}

fn main() {
	print f(a: 1, 5)
}
EOF

expect "$ZERG" named-argument-skips-a-required-one E4109 'no default' <<'EOF'
fn f(a: int, b: int) -> int {
	return a - b
}

fn main() {
	print f(b: 5)
}
EOF

expect "$ZERG" named-field-unknown E4106 'names no field' <<'EOF'
struct P {
	pub x: int
	pub y: int
}

fn main() {
	p := P(x: 1, z: 2)
	print p.x
}
EOF

# `unsafe` HAS ONE SPELLING (#182): the module-level `unsafe { … }` group. It is not a marker
# on a declaration and not part of a type, because a signature says what a function takes and
# answers while `unsafe` says who vouches — and a marker that propagates outward makes a caller
# have to know what it is calling, which is what the group exists so it never does.
expect "$ZERG" no-standalone-unsafe-fn E4113 'there is no `unsafe fn`' <<'EOF'
unsafe fn raw() -> int {
	return 1
}

fn main() {
	print 1
}
EOF

expect "$ZERG" no-unsafe-fn-method E4113 'there is no `unsafe fn`' <<'EOF'
struct P {
	pub v: int
}

impl P {
	unsafe fn raw() -> int {
		return this.v
	}
}

fn main() {
	print 1
}
EOF

expect "$ZERG" unsafe-is-not-part-of-a-type E4114 'not part of a type' <<'EOF'
fn hold(f: unsafe fn(int) -> int) -> int {
	return 1
}

fn main() {
	print 1
}
EOF

# A RAW ADDRESS MAY BE NAMED ONLY INSIDE A GROUP. The TYPE used to be writable anywhere and
# only the OPERATIONS were `unsafe`-only, which let a SAFE signature take a pointer it could
# not check and vouch for it in the body — every signature safe, and a dangling read.
expect "$ZERG" ptr-in-a-safe-result E4115 'may be named only inside' <<'EOF'
fn leak() -> ptr[int] {
	mut local := 1234
	return unsafe { addr(local) }
}

fn main() {
	print 1
}
EOF

expect "$ZERG" ptr-in-a-safe-parameter E4115 'may be named only inside' <<'EOF'
fn read(p: ptr[int]) -> int {
	return unsafe { p.load() }
}

fn main() {
	print 1
}
EOF

# A NAME IS ONLY A NAME WHERE THERE ARE PARAMETERS TO BIND TO. A CONVERSION has none — it
# reads one value as another — and neither does a built-in receiver's method, so neither runs
# the reorder that unwraps a named argument and one that reaches the general lowering is in a
# position that has no parameter for it.
expect "$ZERG" named-argument-in-a-conversion E4105 'not an argument position' <<'EOF'
fn main() {
	print int(x: 1)
}
EOF

expect "$ZERG" named-argument-on-a-builtin-method E4105 'not an argument position' <<'EOF'
fn main() {
	mut xs := [1, 2]
	xs.append(v: 3)
	print xs.len()
}
EOF

# `expect` used to advance on a match and say NOTHING otherwise, so every truncated form
# derailed quietly and whatever the parser built from the wreckage reached the emitter.
expect "$ZERG" truncated-guard E2004 <<'EOF'
fn main() {
	print guard
}
EOF

expect "$ZERG" truncated-fn E2004 <<'EOF'
fn main() {
	print fn
}
EOF

expect "$ZERG" truncated-chan-type E2004 <<'EOF'
fn main() {
	chan
	print 1
}
EOF

expect "$ZERG" associated-type-binding E9015 <<'EOF'
struct B {
	pub n: int
}

impl B {
	type Item = int
}

fn main() { print 1 }
EOF

expect "$ZERG" impl-item-that-is-not-a-method E2077 <<'EOF'
struct B {
	pub n: int
}

impl B {
	print 1
}

fn main() { print 1 }
EOF

# A method that MUTATES its receiver cannot be served from a materialised temp: the edit
# lands on the copy and is lost. `m["a"].append(3)` compiled and silently did nothing.
expect "$ZERG" mutating-method-on-a-map-index E9049 <<'EOF'
fn main() {
	mut m: map[str, list[int]] = {:}
	m["a"] = [1, 2]
	m["a"].append(3)
	print m["a"].len()
}
EOF

# THE OTHER HALF OF THAT NUMBER (#87). A map index is a place this compiler cannot take the
# address of — a LIST index already is one — so that really is an unbuilt form. A slice, a call
# result and a literal are not waiting for anything: `docs/code/collections.md` calls a subrange
# a read-only value, and a written value has no storage anywhere in the program.
expect "$ZERG" mutating-method-on-a-slice E4081 'a slice' <<'EOF'
fn main() {
	mut xs := [1, 2, 3]
	xs[0..2].append(9)
	print 1
}
EOF

expect "$ZERG" mutating-method-on-a-literal E4081 'a literal' <<'EOF'
fn main() {
	[1, 2].append(3)
	print 1
}
EOF

# Too FEW constructor arguments has been named for a while; too many reached cc as an
# "excess elements" WARNING, so it compiled and the extra values were dropped.
expect "$ZERG" too-many-constructor-arguments E4017 <<'EOF'
struct P {
	pub n: int
}

fn main() {
	print P(1, 2).n
}
EOF

expect "$ZERG" list-slice E9056 'the list method `slice`' <<'EOF'
fn main() {
	xs := [1, 2, 3]
	print xs.slice(0, 2).len()
}
EOF

# THE COLLECTION METHODS docs/code/collections.md SPECIFIES AND THIS COMPILER HAS NOT BUILT.
# E9056 and E9100 each had one case, and each of those cases named a method the language does
# not have either — `xs.pop()`, `m.drop(1)` — which is the reject list's question, not this
# one. So the methods the chapters name as `[not yet]` were pinned by nothing: every one
# of them answered correctly, and would have gone on answering correctly if the rule that
# says so were deleted, because the case that would notice tested a different sentence.
#
# THE SENTENCE IS ASSERTED, not just the code, and that is the whole point here: one code
# covers every method of its container, so the code alone cannot tell `retain` from `pop`.
# The list below IS the list, and a method that lands stops matching its own line.
expect "$ZERG" list-retain E9056 'the list method `retain`' <<'EOF'
fn main() {
	xs := [1, 2, 3]
	xs.retain(fn(v: int) -> bool { return v > 1 })
	print xs.len()
}
EOF

expect "$ZERG" list-filter E9056 'the list method `filter`' <<'EOF'
fn main() {
	xs := [1, 2, 3]
	print xs.filter(fn(v: int) -> bool { return v > 1 }).len()
}
EOF

expect "$ZERG" list-insert E9056 'the list method `insert`' <<'EOF'
fn main() {
	xs := [1, 2, 3]
	xs.insert(0, 9)
	print xs.len()
}
EOF

expect "$ZERG" list-remove E9056 'the list method `remove`' <<'EOF'
fn main() {
	xs := [1, 2, 3]
	xs.remove(0)
	print xs.len()
}
EOF

expect "$ZERG" list-map E9056 'the list method `map`' <<'EOF'
fn main() {
	xs := [1, 2, 3]
	print xs.map(fn(v: int) -> int { return v + 1 }).len()
}
EOF

expect "$ZERG" list-fold E9056 'the list method `fold`' <<'EOF'
fn main() {
	xs := [1, 2, 3]
	print xs.fold(0, fn(a: int, b: int) -> int { return a + b })
}
EOF

expect "$ZERG" map-insert E9100 'the container method `insert` on a map[int, int]' <<'EOF'
fn main() {
	m := {1: 2}
	m.insert(3, 4)
	print m.len()
}
EOF

expect "$ZERG" map-remove E9100 'the container method `remove` on a map[int, int]' <<'EOF'
fn main() {
	m := {1: 2}
	m.remove(1)
	print m.len()
}
EOF

# THE FOUR METHOD NAMES THE LANGUAGE HANDS OUT WITHOUT A DECLARATION. `c_free_method`'s
# fallback is the last resort for a `x.meth(…)` no type answers, and it says `E3131` — this
# program is permanently wrong. It is, for `x.wobble()`; it is not for these, which three
# chapters specify and this compiler has not lowered. Same shape as the pair above: the
# SENTENCE is asserted, because one code covers all four and the code alone cannot tell
# `display` from `next`, so a name that lands stops matching its own line.
#
# AND THE SENTENCE RUNS PAST THE NAME, as far as the SUBSTITUTE, for the three renderings.
# `format` is given on every receiver and what to write instead is not, which is why its two
# clauses are pinned by the words that differ. `display` and `debug` are no longer in that
# split at all: they are BUILT (#112), so every value that renders answers them, and what is
# left of E9107 for them is the class that renders nowhere — an identity, which E4076 names.
expect "$ZERG" builtin-format E9107 'the method `format` on a int — a spec is unread here' <<'EOF'
fn main() {
	x := 5
	print x.format("04d")
}
EOF

expect "$ZERG" channel-next E9107 'the method `next` on a chan[int]' <<'EOF'
fn main() {
	ch := chan[int](1)
	ch <- 1
	print ch.next()
}
EOF

expect "$ZERG" channel-iter E9107 'the method `iter` on a chan[int]' <<'EOF'
fn main() {
	ch := chan[int](1)
	ch <- 1
	print ch.iter()
}
EOF

# AND ON THE CLASS THAT HAS NO RENDERING AND NEVER WILL. A composite renders structurally now
# (#112), so `x.display()` answers on every value that renders at all — and these three are
# what is left. An IDENTITY has no parts and is not waiting for a generator: `E4034` names the
# class, a channel and a function value, and the rendering positions name it as `E4076`. NIL is
# a third answer and neither of those: it is `E3086` by name.
#
# THE FOURTH SPELLING REACHES THE SAME GATE AS THE OTHER THREE, which is what these pin: the
# method form used to have refusals of its own — four codes for one question — and now
# `x.display()` is asked exactly what `print x` is asked.
expect "$ZERG" chan-display E4076 'a chan[int] is an identity rather than a value, and the language gives it no rendering' <<'EOF'
fn main() {
	ch := chan[int](1)
	print ch.display()
}
EOF

expect "$ZERG" fn-display E4076 'a fn() -> int is an identity rather than a value, and the language gives it no rendering' <<'EOF'
fn g() -> int {
	return 1
}

fn main() {
	f := g
	print f.display()
}
EOF

expect "$ZERG" nil-display E3086 '`display` needs a value, and this one is nil' <<'EOF'
fn h() {
	nop
}

fn main() {
	print h().display()
}
EOF

# `format` IS THE SAME DOOR. Its substitute is `f"{x}"`, which lowers through the `str(…)`
# arm, and a LIST is offered it: a composite renders by its parts (#359), and this case said
# there was no rendering to fall back on after there was one (#371).
expect "$ZERG" list-format E9107 'and `f"{x}"` renders without one' <<'EOF'
fn main() {
	xs := [1, 2]
	print xs.format("04d")
}
EOF

# and one HOLDING an identity is told about the part, as every rendering spelling tells it
expect "$ZERG" list-of-chan-format E9107 'fall back on — a list[chan[int]] renders by its parts, and a chan[int] among them is an identity' <<'EOF'
fn main() {
	ch := chan[int](1)
	print [ch].format("04d")
}
EOF

# AND THE IDENTITY'S REASON REACHES IT, which is the half a composite case cannot show: both
# clauses of `format` end in the same `c_no_render_says`, so if the second copy of that reason
# ever grows back this case is the one that says which copy the reader got.
expect "$ZERG" chan-format E9107 'fall back on — a chan[int] is an identity rather than a value' <<'EOF'
fn main() {
	ch := chan[int](1)
	print ch.format("04d")
}
EOF

# `iter` IS GIVEN ON WHAT `for … in` WALKS, not on a channel alone. docs/core/specs.md derives
# it from `for x in X` requiring `X: Iterable[T]`, and that loop walks a list, a map and a str
# as well — each of which was answering its own family's permanent rejection for a loop the
# language gives it. The channel case above pins the fourth.
expect "$ZERG" list-iter E9107 'the method `iter` on a list[int]' <<'EOF'
fn main() {
	xs := [1, 2]
	print xs.iter()
}
EOF

expect "$ZERG" map-iter E9107 'the method `iter` on a map[str, int]' <<'EOF'
fn main() {
	m := {"a": 1}
	print m.iter()
}
EOF

expect "$ZERG" str-iter E9107 'the method `iter` on a str' <<'EOF'
fn main() {
	s := "ab"
	print s.iter()
}
EOF

# THE TUPLE PATTERN IS BUILT, and this is what its being a CATCH-ALL means: a pattern whose
# elements all bind covers every tuple there is, so an arm after it is unreachable and E4032
# says so. The working program moved to the codegen corpus; what is left refused is the
# consequence, which is the half a reader is more likely to meet by accident.
expect "$ZERG" an-arm-after-a-tuple-catch-all E4032 <<'EOF'
fn main() {
	t := (1, 2)
	print match t {
		(a, b) => a
		_      => 0
	}
}
EOF

# --- the seed ---------------------------------------------------------------------

# The seed TYPES a map for-in (it binds the key) and does not lower one. The unchecked
# assertion that followed was a nil dereference: it crashed with a Go stack trace instead
# of reporting anything.
expect "$ZERG0" seed-map-for-in "does not lower a for-in over" <<'EOF'
fn main() {
	mut m: map[str, int] = {:}
	m["a"] = 1
	for k in m {
		print k
	}
}
EOF


# Tier 2 of src/bootstrap/README.md: the seed carries no opinion about concurrency, because
# the self-host chain contains none of it and a compiler that lowers what it is not the
# authority on is a second implementation that can disagree.
expect "$ZERG0" seed-concurrency "the bootstrap seed does not lower" <<'EOF'
fn feed(o: chan[int]) {
	o <- 1
}
fn main() {
	ch := chan[int](1)
	spawn feed(ch)
	print (<-ch)!
}
EOF

expect "$ZERG0" seed-close-on-receive-only "cannot close a receive-only channel <-chan[int]" <<'EOF'
fn bad(rx: <-chan[int]) {
	defer close(rx)
}
fn main() { print "x" }
EOF

expect "$ZERG0" seed-send-on-receive-only "cannot send on a receive-only channel <-chan[int]" <<'EOF'
fn bad(rx: <-chan[int]) { rx <- 1 }
fn main() { print "x" }
EOF

expect "$ZERG0" seed-recv-on-send-only "cannot receive from a send-only channel chan[int]<-" <<'EOF'
fn bad(tx: chan[int]<-) { print (<-tx)! }
fn main() { print "x" }
EOF


# --- null safety: an optional says what it is at every edge ------------------------

expect "$ZERG" optional-into-a-value E4021 <<'EOF'
fn main() {
	x: int? = 5
	y: int = x
	print y
}
EOF

expect "$ZERG" print-of-an-optional E4022 <<'EOF'
fn main() {
	x: int? = nil
	print x
}
EOF

expect "$ZERG" chain-through-a-value E4005 <<'EOF'
struct P {
	pub n: int
}
fn main() {
	p := P(1)
	print p?.n
}
EOF

expect "$ZERG" missing-required-field E3067 <<'EOF'
struct P {
	pub n: int
	pub m: int
}
fn main() {
	p := P(1)
	print p.n
}
EOF

expect "$ZERG" try-without-a-carrier-result E4007 <<'EOF'
fn head(x: int?) -> int {
	return x?
}
fn main() { print head(1) }
EOF

# `?? nil` on a `T?`: the fallback is not a value of `T`. It sat below as L201's lint case, but
# the compiler refuses the program before lint could advise on it, and the rule has retired.
expect "$ZERG" coalesce-with-nil E3036 <<'EOF'
fn keep(x: int?) -> int? {
	return x ?? nil
}
fn main() { print keep(1) ?? -1 }
EOF

# --- lint: what the toolchain must SAY something about ----------------------------
#
# A finding is not a refusal — these programs compile and run — so they are checked
# through `zerg lint`, which exits non-zero when it has something to report. Same three
# assertions: it must speak, it must say the expected thing, and it must be the compiler
# saying it.
expect_lint() {
	local name=$1 want=$2
	local src="$tmp/$name.zg"
	cat >"$src"

	local out status
	out=$("$ZERG" lint "$src" 2>&1)
	status=$?

	if [ $status -eq 0 ]; then
		echo "SILENT    $name — lint had nothing to say"
		fail=$((fail + 1))
		return
	fi
	case $out in
	*"$want"*) pass=$((pass + 1)) ;;
	*)
		echo "MESSAGE   $name — wanted \"$want\", got: $(echo "$out" | head -1)"
		fail=$((fail + 1))
		;;
	esac
}

# expect_no_lint is the other half. A rule with only positive cases can be widened until it
# fires on everything and every case still passes — which is how L301 came to report
# `show(k)`, a READ, as a write. What a rule refuses to say is as much its definition as
# what it says.
expect_no_lint() {
	local name=$1 unwanted=$2
	local src="$tmp/$name.zg"
	cat >"$src"

	local out
	out=$("$ZERG" lint "$src" 2>&1)
	case $out in
	*"$unwanted"*)
		echo "FALSE     $name — lint said $unwanted about a program it should be quiet about: $(echo "$out" | head -1)"
		fail=$((fail + 1))
		;;
	*) pass=$((pass + 1)) ;;
	esac
}

expect_lint force-where-try-fits "L202" <<'EOF'
fn forced(x: int?) -> int? {
	return x!
}
fn main() { print forced(2) ?? -1 }
EOF


# GRAMMAR#param — "There is NO plain `mut x` parameter". It was accepted and the keyword
# dropped, so a write in the body said `cannot assign through b: it is immutable` about a
# parameter the programmer had marked `mut`.
expect "$ZERG" a-plain-mut-parameter E2031 "a parameter is \`mut &\` or nothing" <<'EOF'
struct Bag {
	pub n: int
}

fn f(mut b: Bag) {
	print(f"{b.n}")
}

fn main() {
	f(Bag(1))
}
EOF

# EIGHT FORMS whose refusal named a TOKEN and not the form. A reader could not tell "this
# is not built" from "you made a typo", which is the whole of the implemented-or-named
# contract — every one of these is in GRAMMAR and none of them was being turned away by
# the name GRAMMAR gives it.
# WHAT IS LEFT OF THAT FORM. A length naming a constant is RESOLVED, over the whole program and
# by NAME — so what stays refused is the one const-expr a name cannot answer: a constant reached
# through an import. Two modules declaring `WIDTH` would be one key, and telling them apart is
# module identity, which this compiler settles for a call and not for a length.
expect "$ZERG" array-length-reached-through-an-import E9111 <<'EOF'
import "./sizes"

fn main() {
	xs: [int; sizes.WIDTH] = [1, 2, 3, 4]
	print xs[0]
}
EOF

expect "$ZERG" array-method E9112 <<'EOF'
fn main() {
	xs: [int; 2] = [1, 2]
	print xs.get(0)
}
EOF

# A SPEC NOTHING IMPLEMENTS (#317). The witness table is written from an `impl`, so with none
# there is no table type, and the two dispatchers that name it reached cc. The spec is still a
# type — a parameter that is never called through builds — so what is refused is the call and
# the rendering. A parameterized spec is refused at the type: an application's own C type is
# written per `impl` too, and `Conv[int]` being implemented says nothing for `Conv[str]`.
expect "$ZERG" a-call-through-a-spec-nothing-implements E9118 'a call to `area` through the spec `Shape`' <<'EOF'
spec Shape {
	fn area() -> int
}

fn one(x: Shape) -> int {
	return x.area()
}

fn main() {
	print 1
}
EOF

expect "$ZERG" rendering-a-spec-nothing-implements E9118 'rendering a value of the spec `Shape`' <<'EOF'
spec Shape {
	fn area() -> int
}

fn one(x: Shape) {
	print x
}

fn main() {
	print 1
}
EOF

expect "$ZERG" an-application-nothing-implements E9118 'names the spec `Conv[str]`' <<'EOF'
spec Conv[T] {
	fn to() -> T
}

struct A {
	pub n: int
}

impl Conv[int] for A {
	fn to() -> int {
		return this.n
	}
}

fn one(x: Conv[str]) -> int {
	return 3
}

fn main() {
	print 1
}
EOF

# A LIST IS NEVER AN ARRAY — ONLY A LITERAL IS CONTEXT-TYPED (docs/code/collections.md). The
# rule used to be written on the two TYPES, so every `list[T]` meeting a `[T; N]` slot passed the
# checker and cc was the one to refuse it: a `match` or an `if` whose arms are list literals
# (#276), a list binding, a call's result. An arm is not the slot's position, so its literal
# answers a `list` — the same reason `x: float = if c { 1 } else { 2 }` is refused. Each slot is
# here once, because the failure this guards against is one slot being forgotten.
expect "$ZERG" array-slot-return-of-a-match-of-literals E3032 'answer is [int; 3], and this gives list[int]' <<'EOF'
enum E {
	Int(int)
	Other
}

fn f(e: E) -> [int; 3] {
	return match e {
		E.Int(_) => [1, 2, 3]
		E.Other => [4, 5, 6]
	}
}

fn main() {
	a := f(E.Int(1))
	print a[0]
}
EOF

expect "$ZERG" array-slot-binding-of-an-if-of-literals E3033 'cannot bind list[int] to a [int; 3] binding' <<'EOF'
fn main() {
	b := false
	a: [int; 3] = if b { [1, 2, 3] } else { [4, 5, 6] }
	print a[1]
}
EOF

expect "$ZERG" array-slot-argument-of-a-match-of-literals E3038 'is [int; 3], and this gives list[int]' <<'EOF'
fn g(x: [int; 3]) -> int {
	return x[0]
}

fn main() {
	b := true
	print g(match b {
		true => [1, 2, 3]
		false => [4, 5, 6]
	})
}
EOF

expect "$ZERG" array-slot-field-of-a-match-of-fills E3036 'is [int; 3], and this gives list[int]' <<'EOF'
struct S {
	pub a: [int; 3]
}

fn main() {
	b := true
	s := S(a: match b {
		true => [7; 3]
		false => [4, 5, 6]
	})
	print s.a[0]
}
EOF

expect "$ZERG" array-slot-return-of-a-block-arm-binding E3032 'answer is [int; 3], and this gives list[int]' <<'EOF'
enum E {
	Int(int)
	Other
}

fn f(e: E) -> [int; 3] {
	return match e {
		E.Int(n) => {
			m := n * 2
			[m, m, m]
		}
		E.Other => [4, 5, 6]
	}
}

fn main() {
	print f(E.Int(1))[0]
}
EOF

expect "$ZERG" array-slot-binding-of-a-call-answering-a-list E3033 'cannot bind list[int] to a [int; 3] binding' <<'EOF'
fn mk() -> list[int] {
	return [1, 2, 3]
}

fn main() {
	a: [int; 3] = mk()
	print a[0]
}
EOF

expect "$ZERG" array-slot-assignment-of-a-list E3037 'holds [int; 3]' <<'EOF'
fn main() {
	xs := [1, 2, 3]
	mut a: [int; 3] = [0; 3]
	a = xs
	print a[0]
}
EOF

expect "$ZERG" array-slot-list-element-of-a-list E3028 'is [int; 3], and this gives list[int]' <<'EOF'
fn main() {
	xs := [1, 2, 3]
	ys: list[[int; 3]] = [xs]
	print ys.len()
}
EOF

# and the two constructs that answer one type from several places: a literal arm adopts nothing
# from an array-typed sibling, so the two arms give two types
expect "$ZERG" array-and-list-literal-match-arms E3021 'give [int; 3] and list[int]' <<'EOF'
fn f(b: bool) -> [int; 3] {
	x: [int; 3] = [1, 2, 3]
	return match b {
		true => x
		false => [4, 5, 6]
	}
}

fn main() {
	print f(false)[0]
}
EOF

expect "$ZERG" array-and-list-literal-if-branches E3020 'give [int; 3] and list[int]' <<'EOF'
fn main() {
	x: [int; 3] = [1, 2, 3]
	b := false
	a: [int; 3] = if b { x } else { [4, 5, 6] }
	print a[0]
}
EOF

# THE STRUCT PATTERN IS BUILT, and these are the three questions naming its fields makes it
# ask. The type name is an ASSERTION and not a reference — the scrutinee's type decides which
# struct the pattern is about — and without a `..` the pattern names every field, so a struct
# gaining one breaks the patterns written before it BY NAME.
expect "$ZERG" a-struct-pattern-naming-another-type E4085 <<'EOF'
struct P {
	pub x: int
}

struct Q {
	pub x: int
}

fn main() {
	print match P(1) {
		Q{x} => x
	}
}
EOF

expect "$ZERG" a-struct-pattern-field-that-is-not-one E4086 <<'EOF'
struct P {
	pub x: int
}

fn main() {
	print match P(1) {
		P{z} => z
	}
}
EOF

expect "$ZERG" a-struct-pattern-that-names-only-some E4087 <<'EOF'
struct P {
	pub x: int
	pub y: int
}

fn main() {
	print match P(1, 2) {
		P{x} => x
	}
}
EOF

# THE `as` BINDING IS BUILT, and this is where GRAMMAR does NOT put it: `sub-pattern` attaches
# `as` to a `pattern-core`, and `match-arm` makes a range arm the SIBLING of a pattern rather
# than one of its forms — so `1..=9 as n` is derived by nothing.
expect "$ZERG" an-as-binding-on-a-range-arm E2004 <<'EOF'
fn main() {
	print match 5 {
		1..=9 as n => n
		_ => 0
	}
}
EOF


# Every module flattens into ONE namespace, so two that declare the same constant mangle to
# one symbol. The FUNCTION case has been refused since the tables were written; this one
# LINKED — two definitions of `zg_N`, tolerated by a linker that still allows a common
# symbol — and the reader got whichever one it chose. `-fno-common` makes it a duplicate
# symbol instead, so the same program built two ways gave two answers and then an error.
#
# It needs two modules, which this harness writes one file for, so the case lives in the
# multi-module example instead: see examples/1g/reexport.

# A KEY NEEDS `Hash`, and this compiler has one for an integer, a `bool`, a `str`, a tuple of
# those and a declared type's own. A typedef carries its base's keying, which is not built.
expect "$ZERG" map-key-without-a-hash E9052 'a map key of type Id' <<'EOF'
type Id = int

fn main() {
	m := {Id(1): 1}
	print m.len()
}
EOF

# A TUPLE IS A KEY WHEN EVERY PART IS, so one holding a part with no `Hash` is refused for
# that PART, under the part's own code, and the sentence names the tuple the reader wrote.
expect "$ZERG" map-key-tuple-with-a-float-part E4079 'a map key of type (int, float) holds a part of type float' <<'EOF'
fn main() {
	m := {(1, 1.5): 1}
	print m.len()
}
EOF

# THE OTHER HALF OF THAT NUMBER (#87). A `byte` key is `collections.md`'s intended rule and
# waits for it; a `float` key waits for nothing, because `docs/core/derive.md` refuses `Hash`
# on any `float` field — a float has no equality a hash can agree with — so there is no day
# `NotImplemented:` was promising.
expect "$ZERG" map-key-that-can-never-hash E4079 <<'EOF'
fn main() {
	m := {1.5: 1}
	print m.len()
}
EOF

# THE REST OF THE `[not yet]` TABLE in docs/surface/grammar.md. That table claims a case
# holds every entry; half of them had none, so the claim was the third unsynchronised copy
# of a list that already lives in the parser's raises and in this file.

# A generic FUNCTION is built — it monomorphizes, one specialization per set of type
# arguments — so its case moved to the codegen corpus, where a working form belongs. What
# is still refused is everything around it, and each shape is here rather than one standing
# for the rest: a generic TYPE, a generic METHOD, a bound this compiler cannot carry, a call
# that decides nothing, and a bound the argument does not meet.

# AND THE ARITY, counted at the application because that is where the reader wrote it.
expect "$ZERG" a-type-argument-count E4093 'type parameters' <<'EOF'
struct Box[T] {
	pub v: T
}

fn main() {
	b: Box[int, str] = Box(1)
	print b.v
}
EOF

# A VARIANT SOLVES WHAT IT MENTIONS AND THE POSITION SUPPLIES THE REST, so a construction with
# no position has nothing to decide the specialization. `Side.Lft(1)` solves `X` and no variant of
# a sum type mentions every parameter — that is what a sum type IS — so `Y` is named as the
# one the position was going to answer. (A bare `Lft(1)` is not a value: E3079, in reject.)

expect "$ZERG" a-generic-variant-with-no-position E3156 'leaves `Y` unsolved' <<'EOF'
enum Side[X, Y] {
	Lft(X)
	Rgt(Y)
}

fn main() {
	a := Side.Lft(1)
	print 1
}
EOF

# A bound is a CONJUNCTION — `T: Eq + Show` asks for both — and the one that is not met is
# the one named. The form itself is built; what is refused here is the type that does not
# keep the promise.
expect "$ZERG" generic-bound-unmet-in-a-conjunction E4010 'does not implement `Show`' <<'EOF'
spec Show {
	fn show() -> str
}

fn f[T: Eq + Show](a: T) -> T {
	return a
}

fn main() {
	print f(1)
}
EOF

expect "$ZERG" generic-undecidable E4009 <<'EOF'
fn f[T](n: int) -> int {
	return n
}

fn main() { print f(1) }
EOF

expect "$ZERG" generic-bound-unmet E4010 <<'EOF'
struct P {
	pub x: int
}

fn same[T: Eq](a: T, b: T) -> bool {
	return a == b
}

fn main() { print same(P(1), P(1)) }
EOF

# POLYMORPHIC RECURSION — a template calling itself at a LARGER type. Its specializations are
# `int`, `list[int]`, `list[list[int]]`, … without end, and whether the program stops depends
# on `n`, a runtime value. No monomorphizing compiler can answer that by looking, so each
# stops at a depth; this one used to spin until it was killed, saying nothing at all.
expect "$ZERG" generic-polymorphic-recursion E4008 <<'EOF'
fn deep[T](x: T, n: int) {
	if n > 0 {
		deep([x], n - 1)
	}
}

fn main() { deep(1, 3) }
EOF

expect "$ZERG" spec-default-reads-a-field E3138 <<'EOF'
spec Show {
	fn show() -> int {
		return this.n
	}
}

fn main() { print 1 }
EOF


expect "$ZERG" open-range-with-no-lower-bound E2071 <<'EOF'
fn main() {
	xs: list[int] = [1, 2, 3]
	print xs[..2].len()
}
EOF

# `xs[..]` is the whole-slice sugar, and it is an INDEX's form: a bare `..` elsewhere makes no
# range value, so the same token that is sugar inside an index is the refusal outside one.
expect "$ZERG" bare-range-is-no-value E2071 <<'EOF'
fn main() {
	r := ..
	print r
}
EOF

expect "$ZERG" bare-range-in-a-list-literal E2071 <<'EOF'
fn main() {
	xs := [..]
	print xs.len()
}
EOF

expect "$ZERG" a-list-pattern-on-a-scalar E4084 <<'EOF'
fn main() {
	print match 1 {
		[a] => a
		[..] => 0
	}
}
EOF

# An INDEX needs a list or a map. `a[0]` on a `list[int]?` handed the runtime the carrier
# struct where a header goes, which cc reported as a WARNING — so the program linked and
# segfaulted. A warning is not a gate.
expect "$ZERG" index-an-optional E4015 <<'EOF'
fn main() {
	a: list[int]? = [1, 2, 3]
	print(a[0])
}
EOF

# A strong typedef is built over a SCALAR this phase, which docs/core/types.md records as a
# deviation and the seed refuses too. It is named rather than emitted because it LOOKED like
# it worked: a str is a refcounted cell and the typedef name is not a str to c_is_str, so
# nothing retained it, nothing released it, and `str(l)` printed the pointer as a number.
expect "$ZERG" typedef-over-a-str E9042 <<'EOF'
type Label = str

fn main() {
	print(f"{str(Label("hi"))}")
}
EOF

# A CHAIN IS ASKED OF ITS ROOT (#382): `Tag` names a typedef, not a `str`, and is refused for the
# `str` at the end of its chain — at its own declaration, which is written above the one it
# names, so the chain is followed in the source and not in the order types were registered.
expect "$ZERG" typedef-chain-over-a-str E9042 '`type Tag = Label`' <<'EOF'
type Tag = Label
type Label = str

fn main() {
	print 1
}
EOF

# A CHAIN THAT COMES BACK ON ITSELF has no root, and is refused by name at each declaration on it
# rather than told its type "is not declared". Here and not in reject-check.sh: the seed does
# not return on this program, so it cannot be the oracle for it.
expect "$ZERG" typedef-cycle E3159 '`type A = B`' <<'EOF'
type A = B
type B = A

fn main() {
	print int(A(1))
}
EOF

# TWO PUBLIC TEMPLATES IN ONE MODULE. A template is its file's (#380), so two files of `pair`
# may each declare a `least` — but a qualified `pair.least` names the MODULE, and a module offers
# one public name, not two. It is the collision two plain functions of one module are (E4077),
# met at the qualified call, and the sentence names `least` as written, not the key a file's
# template is kept under.
expect "$ZERG" two-public-generics-of-one-module E4077 '`least`' <<'EOF'
import "./pair"

fn main() {
	print pair.least(1, 2)
}
--- pair/mod.zg
import (
	pub "./one"
	pub "./two"
)
--- pair/one.zg
pub fn least[T: Ord](a: T, b: T) -> T {
	return a if a < b
	return b
}
--- pair/two.zg
pub fn least[T: Ord](a: T, b: T) -> T {
	return b
}
EOF

# TWO DECLARATIONS, ONE C SYMBOL (#489). A method is `zg_<Type>_<name>` in the flat `zg_` space
# every free function, type and constant is spelled in, so a different Zerg name can arrive at
# the same symbol — and cc used to say so against the cache. Each case is a different pair of
# kinds; the names differ, which is what keeps it off the duplicate-declaration rules.
expect "$ZERG" a-fn-spells-a-method E4128 '`fn Foo_bar` and method `Foo.bar` are both zg_Foo_bar in C' <<'EOF'
struct Foo {
	pub x: int
}

impl Foo {
	fn bar() -> int {
		return this.x
	}
}

fn Foo_bar(n: int) -> int {
	return n
}

fn main() {
	print Foo(1).bar()
	print Foo_bar(2)
}
EOF

expect "$ZERG" a-method-spells-a-method E4128 'method `B_.x` and method `B._x` are both zg_B__x in C' <<'EOF'
struct B {
	pub v: int
}

struct B_ {
	pub v: int
}

impl B {
	fn _x() -> int {
		return this.v
	}
}

impl B_ {
	fn x() -> int {
		return this.v
	}
}

fn main() {
	print B(1)._x()
	print B_(2).x()
}
EOF

expect "$ZERG" a-method-spells-a-method-of-a-longer-type E4128 'method `A_b.c` and method `A.b_c` are both zg_A_b_c in C' <<'EOF'
struct A {
	pub v: int
}

struct A_b {
	pub v: int
}

impl A {
	fn b_c() -> int {
		return this.v
	}
}

impl A_b {
	fn c() -> int {
		return this.v
	}
}

fn main() {
	print A(1).b_c()
	print A_b(2).c()
}
EOF

expect "$ZERG" a-method-spells-a-type E4128 'method `Foo.bar` and struct `Foo_bar` are both zg_Foo_bar in C' <<'EOF'
pub struct Foo_bar {
	pub v: int
}

struct Foo {
	pub x: int
}

impl Foo {
	fn bar() -> int {
		return this.x
	}
}

fn main() {
	print Foo(1).bar()
	print Foo_bar(2).v
}
EOF

expect "$ZERG" an-associated-value-spells-a-fn E4128 'associated value `P.LIMIT` and `fn P_LIMIT` are both zg_P_LIMIT in C' <<'EOF'
struct P {
	pub v: int
}

impl P {
	LIMIT := 5
}

fn P_LIMIT() -> int {
	return 3
}

fn main() {
	print P.LIMIT
	print P_LIMIT()
}
EOF

expect "$ZERG" an-associated-value-spells-a-type E4128 'associated value `Foo.LIM` and struct `Foo_LIM` are both zg_Foo_LIM in C' <<'EOF'
struct Foo {
	pub x: int
}

impl Foo {
	LIM := 4
}

struct Foo_LIM {
	pub v: int
}

fn main() {
	print Foo_LIM(3).v
	print Foo.LIM
}
EOF

expect "$ZERG" a-module-constant-spells-a-method E4128 'module constant `Foo_bar` and method `Foo.bar` are both zg_Foo_bar in C' <<'EOF'
Foo_bar := 7

struct Foo {
	pub x: int
}

impl Foo {
	fn bar() -> int {
		return this.x
	}
}

fn main() {
	print Foo(1).bar()
	print Foo_bar
}
EOF

# ACROSS MODULES, which is where the flat space bites: neither file has both declarations, so
# the check is over the program's names and not one file's.
expect "$ZERG" a-module-fn-spells-a-method E4128 'method `Foo.bar` and `fn Foo_bar` are both zg_Foo_bar in C' <<'EOF'
import "./m"

struct Foo {
	pub x: int
}

impl Foo {
	fn bar() -> int {
		return this.x
	}
}

fn main() {
	print Foo(1).bar()
	print m.twice(2)
}
--- m/mod.zg
fn Foo_bar(n: int) -> int {
	return n
}

pub fn twice(n: int) -> int {
	return Foo_bar(n) * 2
}
EOF


# L301: the snapshot semantics of a captured argument. It is here rather than in the reject
# list because the program is CORRECT — this is the one thing in the language a competent
# reader has to ask about, so the tool answers instead of waiting to be asked.
expect_lint spawn-captures-a-value-then-writes-it "L301" <<'EOF'
fn show(n: int) {
	print(f"{n}")
}

fn main() {
	mut k := 5
	spawn show(k)
	k = 99
}
EOF

expect_lint defer-captures-a-value-then-writes-it "L301" <<'EOF'
fn show(n: int) {
	print(f"{n}")
}

fn main() {
	mut j := 1
	defer show(j)
	j = 2
}
EOF

# What L301 is, said from both sides. A method that writes through its receiver is a write
# — a captured `list` is snapshotted by deep copy, so an append after the capture is exactly
# the misreading — and a REBINDING of a channel is a write, because after it the coroutine
# holds the old handle. A read, a send, and a write BEFORE the capture are not.

expect_lint spawn-captures-a-list-then-appends "L301" <<'EOF'
fn take(xs: list[int]) {
	print(f"{xs[0]}")
}

fn main() {
	mut xs: list[int] = [1]
	spawn take(xs)
	xs.append(2)
}
EOF

expect_lint spawn-captures-a-channel-then-rebinds-it "L301" <<'EOF'
fn work(ch: chan[int]) {
	print("w")
}

fn main() {
	mut ch := chan[int](1)
	spawn work(ch)
	ch = chan[int](1)
}
EOF

expect_lint spawn-inside-a-closure "L301" <<'EOF'
fn show(n: int) {
	print(f"{n}")
}

fn run(f: fn()) {
	f()
}

fn main() {
	run(fn() {
		mut k := 5
		spawn show(k)
		k = 99
	})
}
EOF

expect_no_lint a-read-after-the-capture "L301" <<'EOF'
fn show(n: int) {
	print(f"{n}")
}

fn main() {
	mut k := 5
	spawn show(k)
	show(k)
}
EOF

expect_no_lint a-send-after-the-capture "L301" <<'EOF'
fn work(ch: chan[int]<-) {
	ch <- 1
}

fn main() {
	mut ch := chan[int](1)
	spawn work(ch)
	ch <- 2
}
EOF

expect_no_lint a-write-before-the-capture "L301" <<'EOF'
fn show(n: int) {
	print(f"{n}")
}

fn main() {
	mut k := 5
	k = 99
	spawn show(k)
}
EOF

# --- a second `Into` on one type ------------------------------------------------
#
# A TYPE MAY NOW CARRY SEVERAL, and what is refused is the CALL that says which by nothing.
# docs/core/types.md fixes the target by the bound — `fn f[T: Into[Kelvin]](x: T)` — so a bare
# `x.into()` on a type with two has no fact to read, and answering it by declaration order
# would make the result depend on which file was loaded first.
expect "$ZERG" a-bare-into-with-two-impls E3154 'says which by nothing' <<'EOF'
struct Celsius {
	pub deg: int
}

struct Kelvin {
	pub deg: int
}

impl Into[int] for Celsius {
	fn into() -> int {
		return this.deg
	}
}

impl Into[Kelvin] for Celsius {
	fn into() -> Kelvin {
		return Kelvin(this.deg + 273)
	}
}

fn main() {
	print Celsius(20).into()
}
EOF

# --- two specs declaring one method name on one type ----------------------------
#
# THE TWO IMPLS COEXIST, and what is refused is a use that must satisfy both at once
# (docs/core/specs.md): a bare call, and a bound naming both. Either answer would be one
# spec's method picked by the order something was written in, so neither is given.
expect "$ZERG" a-bare-call-on-two-specs-one-name E3154 '`label` on a P is declared by more than one spec implementation' <<'EOF'
spec Show {
	fn label() -> str
}

spec Tag {
	fn label() -> str
}

struct P {
	pub n: int
}

impl Show for P {
	fn label() -> str {
		return "show"
	}
}

impl Tag for P {
	fn label() -> str {
		return "tag"
	}
}

fn main() {
	print P(1).label()
}
EOF

expect "$ZERG" a-bound-naming-both-specs-of-one-name E3154 '`label` on a P is declared by more than one spec implementation' <<'EOF'
spec Show {
	fn label() -> str
}

spec Tag {
	fn label() -> str
}

struct P {
	pub n: int
}

impl Show for P {
	fn label() -> str {
		return "show"
	}
}

impl Tag for P {
	fn label() -> str {
		return "tag"
	}
}

fn both[T: Tag + Show](x: T) -> str {
	return x.label()
}

fn main() {
	print both(P(1))
}
EOF

# AN INHERENT METHOD STILL MAY NOT SHARE THE NAME. docs/core/specs.md: inherent methods are
# for behaviour outside any spec, so the collision is a mistake rather than a third answer —
# and keying the two spec methods apart must not leave the inherent one as what a bare call
# silently means.
expect "$ZERG" an-inherent-method-beside-two-specs-of-its-name E4025 '`P` declares `label` twice' <<'EOF'
spec Show {
	fn label() -> str
}

spec Tag {
	fn label() -> str
}

struct P {
	pub n: int
}

impl P {
	fn label() -> str {
		return "own"
	}
}

impl Show for P {
	fn label() -> str {
		return "show"
	}
}

impl Tag for P {
	fn label() -> str {
		return "tag"
	}
}

fn main() {
	print P(1).label()
}
EOF

# TWO GENERIC IMPLS ARE NOT KEYED APART. Their methods are templates, materialized per
# instantiation, and the two used to become one C function that cc reported redefined.
expect "$ZERG" two-generic-impls-of-specs-sharing-a-name E4025 '`Box` declares `label` twice' <<'EOF'
spec Show {
	fn label() -> str
}

spec Tag {
	fn label() -> str
}

struct Box[T] {
	pub v: T
}

impl[T] Show for Box[T] {
	fn label() -> str {
		return "show"
	}
}

impl[T] Tag for Box[T] {
	fn label() -> str {
		return "tag"
	}
}

fn main() {
	print Box(1).v
}
EOF

# --- `in` over a set this compiler does not read ---------------------------------
#
# `in` tests MEMBERSHIP, and what a set is depends on what names it: a container names its
# elements, a range its members, an error kind itself and everything below it. A RANGE is the
# one that is not built — the grammar makes `v in 0..10` sugar for `r.contains(v)` over stdlib
# machinery that does not exist — so it is named rather than left to be read as something else,
# and the message says which set was written.
#
# EVERY PERMANENT ANSWER `in` GIVES IS IN reject-check.sh, and this comment does not list them
# — it used to name two, and the set has grown twice since. `in` over a struct that carries no
# `Eq` and over a set that is no set at all came out of the two splits below and sit one number
# away from their siblings here, deliberately: the two halves of a split site are what a reader
# most needs to be able to tell apart. What `in` answers permanently is the LANGUAGE's and no
# future feature makes it legal, so it belongs in the corpus with that lifetime (#74).

# an ELEMENT that the list cannot hold: the same rule every typed position uses, which is what
# makes `in` refuse a str looked for among ints rather than compare a pointer to a number
expect "$ZERG" in-over-a-list-of-the-wrong-element E3036 'the value looked for by `in` is int' <<'EOF'
fn main() {
	xs := [1, 2]
	print str("a" in xs)
}
EOF

# A MAP AND A SET ARE ASKED BY HASH, and a container key has none here whatever its equality
# is — the same gap a map BUILT with one is refused for, under the same number. A parameter is
# the one place such a map can be named without being built, so `in` is where it is met. Each
# case names its WORD: the two differ in nothing else, and a program holding a set contains no
# map for a reader to go looking for.
expect "$ZERG" in-over-a-map-keyed-by-a-list E9052 'a map key of type list[int]' <<'EOF'
fn has(m: map[list[int], int], k: list[int]) -> bool {
	return k in m
}

fn main() {
	print 1
}
EOF

expect "$ZERG" in-over-a-set-of-lists E9052 'a set element of type list[int]' <<'EOF'
fn has(s: set[list[int]], k: list[int]) -> bool {
	return k in s
}

fn main() {
	print 1
}
EOF

# AND THE TWO THAT ARE NOT AN AGGREGATE, each pinned to the SENTENCE rather than only to
# the code. `in` asks the equality rule, and the rule used to answer in the words of `==` — an
# operator the source does not contain — and to offer `??` / `!` / `if v := …`, three
# unwrappings that can be written where a value is compared and nowhere at an `in` whose
# COLLECTION has the wrong element type. The code was already right; the sentence was the
# defect, so the sentence is what these cases hold.
expect "$ZERG" in-over-a-list-of-optionals E4038 '`in` over a collection of int? compares its elements for equality' <<'EOF'
fn main() {
	xs: list[int?] = [1, nil]
	print str(1 in xs)
}
EOF

expect "$ZERG" in-over-a-list-of-channels E4034 '`in` over a collection of chan[int] compares its elements for equality' <<'EOF'
fn main() {
	mut cs: list[chan[int]] = []
	ch := chan[int](1)
	cs.append(ch)
	print str(ch in cs)
}
EOF

# A range of NUMBERS and of STRS is built — the corpus cases in_range_once and
# range_value_held are that half, a str compared by `strcmp` rather than by its pointer — and
# what is left is a range whose bounds neither compares: an aggregate's order is its `Ord`.
expect "$ZERG" in-over-a-range-of-a-struct E9062 '`in` over a range of P' <<'EOF'
struct P {
	x: int
}

fn main() {
	print str(P(x: 1) in P(x: 0)..P(x: 2))
}
EOF

# --- a position wraps a value; it never converts one --------------------------------
#
# docs/core/type-system.md's second rule, at every position that used to break it. Each of
# these compiled until the type-system pass: the value was converted where it landed, the
# lint said so afterwards (`L501`, retired with the route), and the source said nothing. The
# fix in every sentence is the same one — write the conversion — so the cases are here as a
# GROUP, because the failure they guard against is one position being forgotten rather than
# the rule being lost. That is the shape this file has caught four times.
#
# The seed refuses all of them too, and has all along.

expect "$ZERG" position-binding-int-to-float E3033 'cannot bind int to a float binding' <<'EOF'
fn main() {
	i := 5
	x: float = i
	print x
}
EOF

expect "$ZERG" position-binding-int-to-byte E3033 'cannot bind int to a byte binding' <<'EOF'
fn main() {
	n := 5
	b: byte = n
	print int(b)
}
EOF

expect "$ZERG" position-argument E3038 <<'EOF'
fn f(x: float) -> float {
	return x
}

fn main() {
	i := 5
	print f(i)
}
EOF

expect "$ZERG" position-return E3032 <<'EOF'
fn f() -> float {
	i := 5
	return i
}

fn main() {
	print f()
}
EOF

expect "$ZERG" position-assignment E3037 <<'EOF'
fn main() {
	mut acc: float = 0.0
	i := 5
	acc = i
	print acc
}
EOF

expect "$ZERG" position-struct-field E3036 'is float, and this gives int' <<'EOF'
struct R {
	pub deg: float
}

fn main() {
	i := 5
	print R(i).deg
}
EOF

expect "$ZERG" position-list-element E3028 <<'EOF'
fn main() {
	i := 5
	xs: list[float] = [i]
	print xs[0]
}
EOF

# A CARRIER WRAPS, and the value inside it is at the position one level in — so the payload
# is checked exactly as the bare binding above is. This is the case the old route reached
# LAST: `x: float? = i` printed 5 for a year after the bare form had a rule.
expect "$ZERG" position-carrier-payload E3036 'is float, and this gives int' <<'EOF'
fn main() {
	i := 5
	x: float? = i
	print x!
}
EOF

# A CALL SOLVES ITS OWN PARAMETERS and the demand neither solves them nor converts the
# answer, so `T` is `int` here and the `int` is refused at the binding. It used to raise
# `OverflowError` at RUN TIME, one monomorphization later.
expect "$ZERG" position-generic-answer E3033 'cannot bind int to a byte binding' <<'EOF'
fn id[T](x: T) -> T {
	return x
}

fn main() {
	b: byte = id(300)
	print int(b)
}
EOF

# A USER `Into` IS A SPEC, not a position's licence. The method exists and `c.into()` runs
# (test-data/codegen/into_user.zg); what is refused is the position performing it.
expect "$ZERG" position-user-into E3033 'cannot bind C to a int binding' <<'EOF'
struct C {
	pub deg: int
}

impl Into[int] for C {
	fn into() -> int {
		return this.deg
	}
}

fn main() {
	c := C(20)
	n: int = c
	print n
}
EOF

# --- an operator's operands are already one type ------------------------------------
#
# `i + u` was refused and `i + f` was promoted, and the difference between them was a
# containment table nothing in the source mentions. One rule, one sentence, one fix.

expect "$ZERG" operands-int-and-float E3051 <<'EOF'
fn main() {
	i := 5
	f := 1.5
	print i + f
}
EOF

expect "$ZERG" operands-int-and-uint E3051 <<'EOF'
fn main() {
	i := 5
	u := uint(2)
	print i + u
}
EOF

expect "$ZERG" operands-byte-and-int E3051 <<'EOF'
fn main() {
	b := b'A'
	n := 200
	print b + n
}
EOF

# ORDER ASKS THE SAME QUESTION, which is where the C trap lives: in C the signed operand
# converts to unsigned, so `-1 < 1u` is false.
expect "$ZERG" operands-compared E3051 <<'EOF'
fn main() {
	i := 0 - 1
	u := uint(1)
	print str(i < u)
}
EOF

# --- a form with no type, and no position to take one from ---------------------------
#
# "ambiguity is an error" — the consequence with no demand and no declared default to fall
# back on. All three were quiet: `[]` reached cc against generated C in a cache file nobody
# wrote, and the other two compiled in silence.

expect "$ZERG" typeless-empty-list E3034 'the empty list `[]`' <<'EOF'
fn main() {
	x := []
	print 1
}
EOF

expect "$ZERG" typeless-empty-map E3034 'the empty map `{:}`' <<'EOF'
fn main() {
	x := {:}
	print 2
}
EOF

expect "$ZERG" typeless-nil E3034 '`nil`' <<'EOF'
fn main() {
	x := nil
	print 3
}
EOF

# --- a folded literal is measured in the type it guessed ------------------------------
#
# An all-literal expression takes the type its position asks for and the arithmetic then
# happens IN that type, so every step is measured against it — the operands first, and then
# what they make. The sentence names the number the reader has to change, which is not always
# the one the expression folds to: `300 - 100` folds to `200`, a perfectly good byte, and what
# is wrong with the line is the `300`.

expect "$ZERG" folded-result-out-of-range E3029 '`300` is not a value a byte holds' <<'EOF'
fn main() {
	x: byte = 200 + 100
	print int(x)
}
EOF

expect "$ZERG" folded-operand-out-of-range E3029 '`300` is not a value a byte holds' <<'EOF'
fn main() {
	x: byte = 300 - 100
	print int(x)
}
EOF

expect "$ZERG" folded-negative-into-uint E3029 '`-1` is not a value a uint holds' <<'EOF'
fn main() {
	x: uint = 0 - 1
	print int(x)
}
EOF

# A SHAPE THE TARGET CANNOT CARRY is not a value out of range, and gets the ordinary sentence
# rather than a false one about `1` not being a float: no double carries `%`, so the tree does
# not adopt at all.
expect "$ZERG" folded-shape-a-float-cannot-carry E3033 'cannot bind int to a float binding' <<'EOF'
fn main() {
	x: float = 1 % 2
	print x
}
EOF

# A LITERAL TREE IS RENDERED WHOLE, so it is the one expression c_expr never walks — and both
# questions that walk asks had to be carried to it by hand. Neither is hypothetical: the first
# printed `inf`, the second printed `1`.
expect "$ZERG" folded-divisor-at-the-other-operand E3030 <<'EOF'
fn main() {
	n: float = 4.0
	print n + 1 / 0
}
EOF

expect "$ZERG" folded-leaf-past-int E3018 <<'EOF'
fn main() {
	x: float = 99999999999999999999 + 1
	print x
}
EOF

# THE FOLD LEAVES i64 while every leaf fits it, which is not a value out of range and does not
# get that sentence: 2^63 is a perfectly good `uint`, and the compiler never worked it out.
expect "$ZERG" folded-past-what-an-int-holds E3031 "past what an \`int\` holds" <<'EOF'
fn main() {
	x: uint = 9223372036854775807 + 1
	print int(x)
}
EOF

# --- an `if` expression answers ONE type -----------------------------------------------
#
# `match` has had this rule since its arms could answer at all; `if` did not, so
# `x := if false { 1 } else { 2.5 }` printed `2` — the float arm truncated into the int the
# first branch settled on — and a pair with no C conversion between them escaped to cc.

expect "$ZERG" if-branches-int-and-float E3020 <<'EOF'
fn main() {
	x := if false { 1 } else { 2.5 }
	print x
}
EOF

expect "$ZERG" if-branches-int-and-bool E3020 <<'EOF'
fn main() {
	x := if false { 1 } else { true }
	print x
}
EOF

expect "$ZERG" if-branches-int-and-str E3020 <<'EOF'
fn main() {
	x := if false { 1 } else { "s" }
	print x
}
EOF

# --- no built-in type implements `Into` -----------------------------------------------
#
# It is a REFUSAL and not a gap, which is why it has a sentence of its own rather than the
# generic unknown-method one: between numbers the conversion is written `T(x)`, and to text it
# is `str(x)`, which every type answers through `display`. An `.into()` beside either would
# need the position to say which target it meant, and a demand never does that.

expect "$ZERG" into-on-an-int E4035 <<'EOF'
fn main() {
	print 1.into()
}
EOF

expect "$ZERG" into-on-a-str E4035 <<'EOF'
fn main() {
	s := "a"
	print s.into()
}
EOF

# --- a bound names the spec AND its arguments ------------------------------------------
#
# The arguments are what the bound MEANS, so a type meeting `Into[int]` does not meet
# `Into[str]` — and the registry keys on them too, or the two impls would be one entry.

expect "$ZERG" bound-with-the-wrong-argument E4010 'does not implement `Into[str]`' <<'EOF'
struct S {
	pub v: int
}

impl Into[int] for S {
	fn into() -> int {
		return this.v
	}
}

fn take[T: Into[str]](x: T) -> str {
	return x.into()
}

fn main() {
	print take(S(3))
}
EOF

# --- five grammar forms that read as a typo ---------------------------------------------
#
# Each is a form GRAMMAR has and this compiler does not, and each was refused with the message
# a MISSPELLING gets — "no type named `ptr`", "undefined function `set`" — so a reader was told
# their own name was unknown and would go looking for a typo that is not there. The same class
# as the fixed-width ladder above, and found the same way: by writing the happy path and
# reading the answer.

# the NAME shape of the or-pattern, and the reason the rule lives in the parser. Its sibling
# THE OR-PATTERN IS BUILT, and this is the rule that makes it one: the arm's body is ONE body,
# so a name only one side supplies is a name that is sometimes there. `E.A | B` reads as a
# variant on the left and a BINDING on the right — a bare name in pattern position always is —
# so the two sides bind nothing and one thing.
expect "$ZERG" an-or-pattern-whose-sides-bind-differently E4088 <<'EOF'
enum E {
	A
	B
}

fn main() {
	print match E.A {
		E.A | B => 1
	}
}
EOF

expect "$ZERG" associated-type-projection E9028 <<'EOF'
spec It {
	fn next() -> int
}

fn f(x: It.Item) -> int {
	return 1
}

fn main() {
	print 1
}
EOF

# A FUNCTION'S VALUE PARAMETER IS BUILT, read from an argument's `[T; N]`; a TYPE's is written in
# type position (`Matrix[3, 4]`), and nothing reads a value there yet.
expect "$ZERG" value-generic-parameter-on-a-type E9122 <<'EOF'
struct Grid[N: int] {
	pub w: int
}

fn main() {
	print 1
}
EOF

# A GENERIC TYPE'S `New` IS NOT BUILT. Outside its file `Box(3)` would be `Box.new(3)!`, which a
# template's spec impl does not answer through the bare type; a field-wise build instead would
# step round the `new` the type wrote, so the call is refused rather than built either way.
expect "$ZERG" generic-new-sugar-outside-its-file E9123 <<'EOF'
import "./bx"

fn main() {
	print bx.Box(3).v
}
--- bx/mod.zg
pub struct Box[T] {
	pub v: T
}

impl[T] New[T] for Box[T] {
	fn This.new(a: T) -> Result[Box[T]] {
		return Either.Left(Box(a))
	}
}
EOF

# `set()` HAS NO ELEMENT TO READ, so it is built where the type is written. Inference answers
# `set[?]` rather than refusing, because the position it lands in may say what it is — the
# refusal belongs to the spelling that has no position, not to the form.
expect "$ZERG" empty-set-with-no-position E4100 <<'EOF'
fn main() {
	s := set()
	print 1
}
EOF

# A DECLARED TYPE IS A KEY BY ITS OWN `Eq` AND `Hash`, and one with neither is a program the
# reader closes — not a form waiting. Each half is cased: a case that only ever lacked both
# would still pass if the rule asked about one of them.
expect "$ZERG" set-of-something-unhashable E4119 'has no `Eq` and `Hash`' <<'EOF'
struct P {
	pub a: int
}

fn main() {
	print set([P(1)]).len()
}
EOF

expect "$ZERG" map-key-with-eq-and-no-hash E4119 'a map key of type P — a key is compared with `Eq` and found with `Hash`, and `P` has no `Hash`' <<'EOF'
#[derive(Eq)]
struct P {
	pub a: int
}

fn main() {
	m := {P(1): 1}
	print m.len()
}
EOF

expect "$ZERG" set-element-with-hash-and-no-eq E4119 'has no `Eq`.' <<'EOF'
#[derive(Hash)]
enum Color {
	Red
	Blue
}

fn main() {
	print set([Color.Red]).len()
}
EOF

# --- forms whose failure used to escape this compiler ----------------------------------
#
# They are here rather than beside their chapter because what they have in common is not
# the form. Most built, crashed, or exited 0 with nothing to show for it: the compiler had
# no opinion, and something further down the line — cc, the loader, a deadlocked runtime —
# was left to have one. The last two had an answer already, and it was not true of the
# program it was about.

# A function declared `-> T` whose `return` carries nothing emitted `return;` into a
# non-void C function. cc reported it, against generated source and a mangled name. The
# rule one level up — a body that FALLS OFF THE END — already existed; this was its
# other slot. `return if c` is the same statement with GRAMMAR's postfix `if`.
expect "$ZERG" bare-return-in-a-non-void-fn E4037 <<'EOF'
fn f() -> int {
	return
}

fn main() {
	print f()
}
EOF

expect "$ZERG" bare-conditional-return-in-a-non-void-fn E4037 <<'EOF'
fn f(n: int) -> int {
	return if n < 0
	return 5
}

fn main() {
	print f(3)
}
EOF

# GRAMMAR#import-path is a str-lit and nothing else. The bare spelling answered "no spec
# here", so the import was not made and `util/text` fell through to the statement loop as
# a top-level expression — which compile mode treats as a nop. Built, printed, exited 0,
# and had imported nothing.
expect "$ZERG" bare-import-path E2032 'write `import "util/text"`' <<'EOF'
import util/text

fn main() {
	print 1
}
EOF

# A GUESS IS A PATH OR IT IS NOTHING. The reassembly used to run to the next `;` — and ASI
# inserts none after `import`, a keyword that cannot END an item — so a bare `import` with
# no path at all swept up the following declarations and offered `import "structQ{puba:int"`
# as the spelling to write. What is quoted back at a reader has to be something they wrote.
expect "$ZERG" import-with-no-path-at-all E2032 'derives a str-lit and nothing else' <<'EOF'
import

struct Q {
	pub a: int
}

fn main() {
	print 1
}
EOF

# The same branch, one token along: a path is `identifier ( '/' identifier )*` and `3` starts
# none, so there is nothing of the reader's to quote back.
expect "$ZERG" import-path-that-is-not-a-path E2032 'derives a str-lit and nothing else' <<'EOF'
import 3

fn main() {
	print 1
}
EOF

# GRAMMAR#postfix puts type arguments in the postfix chain, so `f[A, B]` with no call is
# grammatical. This compiler instantiates a generic at the call and has nothing for a bare
# one to be.
expect "$ZERG" type-arguments-with-no-call E2072 <<'EOF'
fn main() {
	m := map[str, int]
	print 1
}
EOF

# GRAMMAR#stmt-list separates statements with `stmt-sep+`, and the parser asked for one only
# if it was there. So a second statement on the same line was read, quietly: `print "a" "b"`
# printed `a` and `x := 1 2` bound 1. The seed has refused this since it was written, so the
# two compilers disagreed about which programs exist.
expect "$ZERG" two-statements-on-one-line E2005 <<'EOF'
fn main() {
	print "a" "b"
}
EOF

expect "$ZERG" two-bindings-on-one-line E2005 <<'EOF'
fn main() {
	x := 1 2
	print x
}
EOF

# `\u{…}` past U+10FFFF, or inside the surrogate block, is not a code point — so not an
# escape. BOTH compilers used to substitute U+FFFD and say nothing, so a program that named
# one character got another: these two printed 65533.
expect "$ZERG" unicode-escape-past-the-code-space E1009 <<'EOF'
fn main() {
	print int('\u{110000}')
}
EOF

expect "$ZERG" unicode-escape-on-a-surrogate E1009 <<'EOF'
fn main() {
	print int('\u{D800}')
}
EOF

# The four unclosed-literal codes. Each is a rule the lexer has reported since it was
# written and NOTHING asserted — found by the meta-gate over the catalogue, which is the
# failure that gate exists for: a code with no case is an identity nobody checks, and it
# breaks nothing while it drifts.
expect "$ZERG" empty-rune-literal E1002 <<'EOF'
fn main() {
	x := ''
	print x
}
EOF

expect "$ZERG" triple-quoted-string-never-closed E1005 <<'EOF'
fn main() {
	x := """abc
	print x
}
EOF

expect "$ZERG" raw-string-with-no-closing-quote E1006 <<'EOF'
fn main() {
	x := r"abc
	print x
}
EOF

expect "$ZERG" command-literal-with-no-closing-backtick E1007 <<'EOF'
fn main() {
	x := `ls
	print x
}
EOF

# The f-string scanner's two, which had no code to assert until now. `scan_fstring` answers
# a Token and every other refusal in it goes out through `bad` — these two `raise`d a bare
# sentence instead, so they arrived with no `error:` line, no code, and no place, and the
# assertion below could not be written. It is the last of the diagnostics deviation in
# docs/conformance.md, and it was the whole of it once the lexer's own refusals moved onto
# the channel.
expect "$ZERG" f-string-never-closed E1012 <<'EOF'
fn main() {
	x := f"abc
	print x
}
EOF

expect "$ZERG" f-string-with-a-bare-closing-brace E1013 <<'EOF'
fn main() {
	x := f"a } b"
	print x
}
EOF

# A TOP-LEVEL `unsafe` OPENS A GROUP OR MARKS A `fn`, and a third thing used to fall through
# to the statement fallback and be read as an EXPRESSION — an answer describing a form the file
# does not contain, since there is no expression in `unsafe struct P`. GRAMMAR derives no
# `unsafe struct` in any position, which is what this code says (#87).
expect "$ZERG" a-top-level-unsafe-that-opens-neither E2075 <<'EOF'
unsafe struct P {
	pub x: int
}

fn main() {
	print 1
}
EOF


# `nil` AS A PATTERN IS BUILT (#173) and its case is in the corpus. What is left of `E9068` is
# `nil` written over something with no absent side to name, which is a wrong program: the rule
# is about an OPTIONAL, and a scrutinee that is not one has no absence for it to mean.
expect "$ZERG" nil-pattern-on-a-plain-value E4102 'there is no absence to name' <<'EOF'
fn f(x: int) -> int {
	return match x {
		nil => 0
		_ => 1
	}
}

fn main() {
	print f(1)
}
EOF

# AND A `match` OVER AN OPTIONAL COVERS BOTH SIDES. A name binds what the optional HOLDS, so
# the arm it heads cannot match the side that holds nothing — without this the lowering's
# untested final `else` answered the payload slot of an absent carrier, with no diagnostic.
expect "$ZERG" match-optional-missing-nil E4103 'missing the `nil` case' <<'EOF'
fn f(x: int?) -> int {
	return match x {
		v => v
	}
}

fn main() {
	print f(nil)
}
EOF

expect "$ZERG" match-optional-missing-present E4104 'missing the present case' <<'EOF'
fn f(x: int?) -> int {
	return match x {
		nil => 0
	}
}

fn main() {
	print f(nil)
}
EOF

# `type Alias = P` three lines under `struct P` was told "`P` is not declared in this
# program". c_build_typedefs runs before the struct and enum registries exist, so the
# lookup answered no for every type the program declares — a diagnostic stating something
# false about the reader's own source, which sends them looking for a declaration that is
# already there. The rule under it is the true one, and the one this case pins.
expect "$ZERG" typedef-over-a-user-struct E9042 <<'EOF'
struct P {
	pub v: int
}

type Alias = P

fn main() {
	print 1
}
EOF

# An OPERATOR on a refused typedef reaches the refusal, and not the end of the stack: the
# operand rules look through a typedef to what it computes in and ask again, and one whose
# underlying type was refused answered itself, so `p < p` asked the same question forever.
expect "$ZERG" operator-on-a-typedef-over-a-tuple E9042 '`type Pair = (int, str)` over a non-scalar' <<'EOF'
type Pair = (int, str)

fn main() {
	p: Pair = (1, "b")
	print p < p
}
EOF

# --- productions GRAMMAR derives that once had no parse path -------------------------
#
# Each of these had NO parse path at all, so the answer was whatever token the reader
# tripped over — the message a TYPO gets, about a form the grammar plainly derives. That
# breaks the contract in docs/conformance.md: a form is either lowered correctly or refused
# BY NAME. The parser now READS each one to its end and refuses it as itself, with a place.

# GRAMMAR#fn-sig opens a spec member with `'unsafe'? 'mut'? 'fn'`, so `unsafe fn f()` in a
# spec IS a derivation. It used to be turned away by E2036 — the catch-all for a token that
# starts no member at all — which DENIED the derivation and cited GRAMMAR#spec-member while
# doing it.
#
# IT IS A POSITION NOW AND NOT A GAP (#123). `unsafe` says who VOUCHES and a `spec` says what
# a method DOES; a requirement states a contract, and how an implementation keeps it is its own
# business. So the case names the sentence, which is the part that would have to be deleted on
# purpose for the rule to change.
expect "$ZERG" unsafe-in-a-spec-signature E4111 'never `unsafe`' <<'EOF'
spec Raw {
	unsafe fn peek() -> int
}

fn main() {
	print 1
}
EOF

# AND THE SAME RULE FROM THE IMPLEMENTATION'S END. It has to be at the declaration because of
# the BOX: on the concrete type and through a bound the marker is visible and `E3083` finds it,
# but a box erases the type and the witness table holds the unsafe function directly — safe
# code called one and printed its answer with no diagnostic anywhere (#183).
#
# THE `impl` IS IN A GROUP because `unsafe fn` is gone (#182), and that is the whole of what
# #182 took away here: one of two spellings. An `impl` is an `unsafe-item`, so a method can
# still be unsafe by being declared in a group, and this rule still has something to refuse —
# which is the half the issue predicted wrong when it said #182 would close this by
# construction.
expect "$ZERG" unsafe-method-for-a-spec-requirement E4112 'requires a safe one' <<'EOF'
spec Peek {
	fn peek() -> int
}

struct P {
	pub v: int
}

unsafe {
	impl Peek for P {
		fn peek() -> int {
			return this.v
		}
	}
}

fn thru(p: Peek) -> int {
	return p.peek()
}

fn main() {
	print thru(P(7))
}
EOF

# The SEED had the opposite failure on the same form, and it is the worse one: it read the
# signature, recorded `unsafe` on it, and then dropped the requirement — a plain `fn peek()`
# satisfied `unsafe fn peek()`, built, and RAN. Its Tier 2 table has claimed `unsafe` is
# refused since it was written; this is the path where that was not true.
expect "$ZERG0" seed-unsafe-in-a-spec-signature "an \`unsafe\` spec signature is not yet supported" <<'EOF'
spec Raw {
	unsafe fn peek() -> int
}

struct T {
	pub v: int
}

impl Raw for T {
	fn peek() -> int {
		return this.v
	}
}

fn main() {
	t := T(7)
	print t.peek()
}
EOF

# --- what a block expression still cannot do ---------------------------------------------
#
# A `{ … }` is an expression now (GRAMMAR, group 2), and these two are what the form owes.
#
# A BLOCK'S VALUE NEEDS A TYPE THE COMPILER CAN NAME. The last statement is typed against
# what the block binds, so a name bound inside it is no longer the problem it once was —
# but a value with no type at all still is, and it is said rather than emitted as whatever
# `int64_t` would make of it.
expect "$ZERG" a-block-whose-value-has-no-type E9069 <<'EOF'
fn main() {
	xs := {
		[]
	}
	print xs.len()
}
EOF

# THE OTHER HALF OF THAT NUMBER. `c_infer_ident` answers TUnknown for a name nothing bound —
# silently, because inference is not where a name is checked — so a bare undefined name as a
# block's value arrived at the raise above and was told the BLOCK has no nameable type. That is
# a wrong program wearing a `NotImplemented:` prefix, and everywhere else the same mistake is
# this sentence (#87).
expect "$ZERG" a-block-whose-value-is-an-undefined-name E3069 <<'EOF'
fn main() {
	x := { bogus }
	print x
}
EOF

# A MATCH ARM'S BINDING IS SPLICED IN AS TEXT, not opened as a scope: every read of the
# name inside the arm answers from the substitution before it asks what is bound. So a
# binding taking that same name inside the arm's block would declare a C local nothing ever
# reads — the arm's payload answering in its place, silently — and it is refused instead.
expect "$ZERG" a-binding-shadowing-a-match-arms-pattern E9070 <<'EOF'
enum Shape {
	Dot
	Line(int)
}

fn main() {
	s := Shape.Line(4)
	print match s {
		Shape.Dot     => 0
		Shape.Line(n) => {
			n := 1
			n
		}
	}
}
EOF

# The other half, and not the same question: GRAMMAR writes an `impl`'s SPEC as a bare
# `type-name`, so a dotted name there is a form the grammar does not derive at all.
expect "$ZERG" an-impl-spec-reached-through-an-import E2067 <<'EOF'
import "./text"

struct Bot {
	pub n: int
}

impl text.Named for Bot {
	fn label() -> str {
		return "bot"
	}
}

fn main() {
	print 0
}
EOF

# A parameterized alias is one instantiation per argument, the reason a generic `enum` is
# a generic `enum` and a generic `struct`, each of which is built. This one had no code and no
# place until it had this.
expect "$ZERG" a-generic-type-alias E9075 <<'EOF'
type Pairs[T] = list[T]

fn main() {
	print 0
}
EOF

# A RANGE IS A VALUE WHATEVER IT BOUNDS (#173, #439) — a range of int, float, uint or str binds,
# passes and returns, and the corpus case range_value_held is that half. What is left is a range
# over an AGGREGATE, whose members are found through `Ord`: a call the bounds test does not
# write. It is the membership test's gap, under its code, and a value says so too.
expect "$ZERG" a-range-of-a-struct-as-a-value E9062 'a range of P' <<'EOF'
struct P {
	x: int
}

fn main() {
	r := P(x: 1)..P(x: 2)
	print 1
}
EOF

# A RANGE OF STR IS NOT WALKED: a walk counts, and a str has no next member.
expect "$ZERG" a-walk-over-a-range-of-str E3075 'str has no next member' <<'EOF'
fn main() {
	r := "a".."z"
	for x in r {
		print x
	}
}
EOF

# AND AN OPEN-ENDED RANGE IS NOT ONE. A value that could be unbounded would make every walk
# and every test ask about it, for a form whose only use is the loop it is written in — where
# the loop is the thing that never ends. The loop form keeps its own code.
expect "$ZERG" an-open-range-as-a-value E4110 'has no upper bound to carry' <<'EOF'
fn take(r: range[int]) -> int {
	return 1
}

fn main() {
	print take(2..)
}
EOF

# THE SAME RANGE, IN THE ONE POSITION THAT ESCAPED IT. An array's `len` is answered from the
# type, and the arm that answers it was the only one of the method dispatch handed no
# receiver — so `xs[1..3].len()` never rendered `xs[1..3]`, the range never reached the index
# path, and the answer was the array's own length for ANY range (`xs[2..2].len()` was 4).
# An array has no `x[a..b]` spelling at all (docs/code/collections.md gives it `a.slice(p, q)`,
# itself [not yet]), so the refusal above is the right one and this pins that it arrives.
expect "$ZERG" a-range-index-on-an-array E9117 'not yet specified' <<'EOF'
fn main() {
	xs: [int; 4] = [1, 2, 3, 4]
	print xs[1..3].len()
}
EOF

# `is` names one of the built-in error kinds here, where GRAMMAR#cmp-expr takes any type-name.
# A SPEC'S ASSOCIATED FN. `fn This.f` is the mark, so a case per thing the mark rules out, and one per
# place a receiver-less member has nothing to work from. The two sides of E3016 differ by which of
# the spec and the impl carries the mark; the third is an enum whose variant would answer instead.
expect "$ZERG" assoc-mark-in-an-inherent-impl E2089 <<'EOF'
struct P {
	pub n: int
}

impl P {
	fn This.make() -> P {
		return P(1)
	}
}

fn main() {
	print P.make().n
}
EOF

expect "$ZERG" assoc-fn-marked-mut E2090 <<'EOF'
spec S {
	mut fn This.make() -> This
}

fn main() {
	print 1
}
EOF

expect "$ZERG" assoc-fn-provided-reads-this E2091 <<'EOF'
spec S {
	fn v() -> int
	fn This.make() -> int {
		return this.v()
	}
}

fn main() {
	print 1
}
EOF

expect "$ZERG" assoc-fn-supplied-reads-this E2091 <<'EOF'
spec S {
	fn This.make() -> This
}

struct P {
	pub n: int
}

impl S for P {
	fn This.make() -> P {
		return this
	}
}

fn main() {
	print 1
}
EOF

expect "$ZERG" assoc-fn-supplied-as-a-method E3016 'write `fn This.make`' <<'EOF'
spec S {
	fn This.make() -> This
}

struct P {
	pub n: int
}

impl S for P {
	fn make() -> P {
		return P(1)
	}
}

fn main() {
	print 1
}
EOF

expect "$ZERG" method-supplied-as-an-assoc-fn E3016 'drop the `This.`' <<'EOF'
spec S {
	fn make() -> This
}

struct P {
	pub n: int
}

impl S for P {
	fn This.make() -> P {
		return P(1)
	}
}

fn main() {
	print 1
}
EOF

expect "$ZERG" assoc-fn-beside-a-variant E3016 'is a variant of `E`' <<'EOF'
spec S {
	fn This.zero() -> This
}

enum E {
	zero
	B
}

impl S for E {
	fn This.zero() -> E {
		return E.B
	}
}

fn main() {
	print 1
}
EOF

expect "$ZERG" assoc-fn-through-a-box E3160 'a box of it' <<'EOF'
spec S {
	fn This.make() -> This
	fn v() -> int
}

struct P {
	pub n: int
}

impl S for P {
	fn This.make() -> P {
		return P(1)
	}

	fn v() -> int {
		return this.n
	}
}

fn go(s: S) -> int {
	return s.make().v()
}

fn main() {
	print go(P(1))
}
EOF

expect "$ZERG" assoc-fn-through-the-spec E3160 'the spec'"'"'s own name' <<'EOF'
spec S {
	fn This.make() -> This
	fn v() -> int
}

fn main() {
	print S.make().v()
}
EOF

expect "$ZERG" assoc-fn-delegated E3161 <<'EOF'
spec S {
	fn This.make() -> This
}

struct P {
	pub n: int
}

impl S for P {
	fn This.make() -> P {
		return P(1)
	}
}

#[derive(S)]
enum E {
	A(P)
}

fn main() {
	print 1
}
EOF

expect "$ZERG" assoc-fn-in-an-object E3162 <<'EOF'
#[obj]
spec S {
	fn This.make() -> This
}

fn main() {
	print 1
}
EOF

expect "$ZERG" assoc-fn-type-not-decided E4009 <<'EOF'
spec S {
	fn This.make() -> This
}

fn mk[T: S]() -> T {
	return T.make()
}

struct P {
	pub n: int
}

impl S for P {
	fn This.make() -> P {
		return P(1)
	}
}

fn main() {
	x := mk()
	print x.n
}
EOF

# WHERE THE ANSWER LANDS FILLS ONLY WHAT THE ARGUMENTS LEFT OPEN (docs/core/type-system.md). The
# case above has no position; these have one that may not decide. An argument whose parameter
# mentions its callee's type parameter is being solved, not a position, so `wrap(mk())` leaves
# `mk`'s `T` open; and a parameter the arguments solved keeps their answer, so `id(5)` is an
# `int` refused at a `float` binding rather than an `id[float]`.
expect "$ZERG" generic-landing-into-a-generic-parameter E4009 <<'EOF'
spec S {
	fn This.make() -> This
}

fn mk[T: S]() -> T {
	return T.make()
}

fn wrap[T](x: T) -> T {
	return x
}

struct P {
	pub n: int
}

impl S for P {
	fn This.make() -> P {
		return P(1)
	}
}

fn main() {
	x: P = wrap(mk())
	print x.n
}
EOF

expect "$ZERG" generic-landing-does-not-revise E3033 'cannot bind int to a float binding' <<'EOF'
fn id[T](x: T) -> T {
	return x
}

fn main() {
	x: float = id(5)
	print x
}
EOF

# A DERIVE'S REFUSALS ARE ABOUT A FIELD. What is refused about `Hash` is a FIELD: one the
# chapter excludes (a `float`), one with no `Hash` to mix (a declared type without one, or an
# identity), and one whose `Hash` the chapter promises and this compiler has not built.
expect "$ZERG" derive-hash-over-a-float E4117 'the field `r` is a `float`' <<'EOF'
#[derive(Eq, Hash)]
struct P {
	pub a: int
	pub r: float
}

fn main() {
	print 1
}
EOF

expect "$ZERG" derive-hash-over-a-float-payload E4117 'the payload of `Big` is a `float`' <<'EOF'
#[derive(Hash)]
enum E {
	Small(int)
	Big(float)
}

fn main() {
	print 1
}
EOF

expect "$ZERG" derive-hash-over-a-field-with-none E4118 '`Q` has no `Hash`' <<'EOF'
#[derive(Eq)]
struct Q {
	pub a: int
}

#[derive(Hash)]
struct P {
	pub q: Q
}

fn main() {
	print 1
}
EOF

expect "$ZERG" derive-hash-over-a-channel E4118 'is an identity' <<'EOF'
#[derive(Hash)]
struct P {
	pub c: chan[int]
}

fn main() {
	print 1
}
EOF

expect "$ZERG" derive-hash-over-a-list E9119 'the field `xs` is a `list[int]`' <<'EOF'
#[derive(Hash)]
struct P {
	pub xs: list[int]
}

fn main() {
	print 1
}
EOF

expect "$ZERG" derive-hash-over-a-type-parameter E9119 'the field `v` is a `T`' <<'EOF'
#[derive(Hash)]
struct Box[T] {
	pub v: T
}

fn main() {
	print Box(1).v
}
EOF

# `Encode` and `Decode` are `codec`'s, so a derive of either is refused in a file that does not
# import it, and a field is refused for each way it can have no row: a form with none, an
# identity, a declared type with no spec to delegate to, and the decode of an applied generic
# type, whose encode is a delegation like any other.
expect "$ZERG" derive-encode-without-codec E4125 'does not import it' <<'EOF'
#[derive(Encode)]
struct P {
	pub x: int
}

fn main() {
	print 1
}
EOF

expect "$ZERG" derive-encode-over-a-rune E4124 'the field `r` is a `rune`' <<'EOF'
import "codec"

#[derive(Encode)]
struct P {
	pub r: rune
}

fn main() {
	print 1
}
EOF

# A `[T; N]` has a row, and its element is held to the rule a field is.
expect "$ZERG" derive-decode-over-an-array-of-runes E4124 'an element of the field `r` is a `rune`' <<'EOF'
import "codec"

#[derive(Decode)]
struct P {
	pub r: [rune; 2]
}

fn main() {
	print 1
}
EOF

expect "$ZERG" derive-decode-over-a-map-payload E4124 'the payload of `B` is a `map[str, int]`' <<'EOF'
import "codec"

#[derive(Decode)]
enum E {
	A
	B(map[str, int])
}

fn main() {
	print 1
}
EOF

expect "$ZERG" derive-encode-over-a-channel E4124 'the field `c` is a `chan[int]`' <<'EOF'
import "codec"

#[derive(Encode)]
struct P {
	pub c: chan[int]
}

fn main() {
	print 1
}
EOF

expect "$ZERG" derive-decode-over-a-field-with-none E4124 '`Q` has no `Decode`' <<'EOF'
import "codec"

#[derive(Encode)]
struct Q {
	pub a: int
}

#[derive(Decode)]
struct P {
	pub q: Q
}

fn main() {
	print 1
}
EOF

expect "$ZERG" derive-decode-over-an-applied-generic E4124 'an applied generic type' <<'EOF'
import "codec"

#[derive(Encode, Decode)]
struct Q {
	pub n: int
}

#[derive(Encode, Decode)]
struct B[T] {
	pub x: T
}

#[derive(Encode, Decode)]
struct P {
	pub b: B[Q]
}

fn main() {
	print 1
}
EOF

# GRAMMAR#decorator is one item or more. The loop that reads them never ran when the `]` was
# already there, so `#[]` was read, dropped, and the declaration compiled unchanged.
expect "$ZERG" an-empty-decorator E2068 <<'EOF'
#[]
fn work() {
	nop
}

fn main() {
	work()
}
EOF

# The arguments are what a derive IS. A bare `#[derive]` or `#[derive()]` was read and dropped,
# so the type went on with no impls while the line above it said it had some.
expect "$ZERG" a-derive-with-no-specs E2069 <<'EOF'
#[derive()]
struct P {
	pub x: int
}

fn main() {
	print P(1).x
}
EOF

# GRAMMAR#chan-type has three alternatives and `<-chan[T]<-` is none of them. The trailing
# arrow was read after the `]` with no regard for the leading one, so a send-only signature
# was honoured as a receive-only one.
expect "$ZERG" a-channel-facing-both-ways E2070 <<'EOF'
fn take(c: <-chan[int]<-) {
	nop
}

fn main() {
	ch := chan[int](1)
	take(ch)
}
EOF

# --- the parser's channel: forms that used to be refused with no code ------------------
#
# Each of these was already named — a sentence, and nothing a case here could pin, because
# refuse-check asserts a `zerg` case's CODE and these had none. They are the not-yet half of
# the split docs/conformance.md names; the permanent half is in reject-check.sh under the
# same heading.

expect "$ZERG" a-statement-where-an-expression-is-wanted E2073 <<'EOF'
fn main() {
	x := break
	print x
}
EOF

expect "$ZERG" a-token-that-opens-no-expression E2074 <<'EOF'
fn main() {
	x := =
	print x
}
EOF

expect "$ZERG" a-reassignment-as-a-match-arm-body E2092 'a reassignment is a statement' <<'EOF'
fn main() {
	mut y := 0
	match 1 {
		1 => y = 2
		_ => y = 3
	}
	print y
}
EOF

expect "$ZERG" a-send-as-a-match-arm-body E2092 'a send is a statement' <<'EOF'
fn main() {
	ch := chan[int](1)
	match 1 {
		1 => ch <- 2
		_ => print "n"
	}
}
EOF

# A FOREIGN SIGNATURE THE BOUNDARY HAS NO FORM FOR YET (docs/runtime/ffi.md). A `list` of a
# fixed-width number crosses INTO C as a buffer, a pointer and a length; one C hands back has no
# length the boundary could trust, a `list[str]` has no C layout, and a `str` coming OUT of C is
# a copy whose validity C has to vouch for. None is built, and each is refused at the binding.
expect "$ZERG" a-foreign-binding-answers-a-list E9121 'no form for `list[int]`' <<'EOF'
import "ffi"

unsafe {
	digits: fn(int) -> list[int] = ffi.symbol("digits")
}

fn main() {
	print 1
}
EOF

expect "$ZERG" a-foreign-binding-takes-a-list-of-str E9121 'no form for `list[str]`' <<'EOF'
import "ffi"

unsafe {
	join: fn(mut &list[str]) -> int = ffi.symbol("join")
}

fn main() {
	print 1
}
EOF

expect "$ZERG" a-foreign-binding-answers-a-str E9121 'no form for `str`' <<'EOF'
import "ffi"

unsafe {
	getenv: fn(str) -> str = ffi.symbol("getenv")
}

fn main() {
	print 1
}
EOF

# A MODULE THAT SHIPS AND CANNOT BE IMPORTED. `atomic` writes `impl Atomic[int]`, and an
# `impl` on a type ARGUMENT is a form this compiler has not built, so the import used to fail
# with that refusal pointing INTO src/stdlib/atomic.zg — a real error against
# a file the reader did not write and cannot fix, which is this script's whole subject wearing
# a stdlib path instead of a cache one.
#
# It belongs HERE and not in reject-check.sh: `import "atomic"` is a program that will be
# legal, and this case disappears the day a generic struct is built.
if [ $fail -ne 0 ]; then
	echo "refuse-check: $fail of $((pass + fail)) cases were not refused as they should be"
	exit 1
fi
echo "refuse-check: $pass cases refused by name, none left to cc"
