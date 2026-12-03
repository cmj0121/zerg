#!/usr/bin/env bash
#
# lint-check — every rule in the linter has a program here that MAKES IT FIRE.
#
# `make lint` runs the linter over the compiler and the stdlib, and they are clean. That is
# the point of running it — and it means the gate cannot tell a rule that finds nothing from a
# rule that is no longer there. Delete any check in lint.zg and `make lint` stays green; the
# rule's own corpus is the only thing that would notice.
#
# This is the same shape as refuse-check and reject-check, asking the third question those two
# do not: refuse pins what the compiler has NOT built, reject pins what the language does not
# accept, and this pins what the linter can still SEE. A program here is well formed and runs
# — that is what makes it a lint finding rather than an error.
#
# Two assertions per case:
#
#   1. the expected sentence, so the rule that fired is the one meant
#   2. THE EXIT STATUS THE SEVERITY OWES. A finding fails `zerg lint`; a warning and an info
#      print and do not. That is the severity axis, and it is asserted per case rather than
#      described anywhere, because a warning that quietly started failing the tool — or a
#      finding that quietly stopped — leaves the sentence exactly as it was.
#
# And two at the bottom: every code the linter documents must appear above — a rule added
# without a case is the hole this file exists to close, and counting is what makes that
# automatic rather than remembered — and every program linted above COMPILES. A case the
# compiler refuses is not a lint case at all: `zerg lint` prints the refusal and exits 1 for
# it, so a finding's sentence and status can pass on a program no reader could ship.

set -u

ZERG=${ZERG:-./bin/zerg}
LINT_SRC=${LINT_SRC:-src/compiler/zerg/lint.zg}

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

pass=0
fail=0
seen=""

# zlint [--strict] <file> — `zerg lint`, after building the file with `--emit check` and noting
# the verdict in $tmp/linted, which the bottom of this file asserts over. It builds HERE rather
# than at the bottom because two cases may share a file name and the later one overwrites the
# earlier; and it writes a FILE rather than a variable because most calls run inside `$( )`, a
# subshell whose assignments die with it. Every lint here goes through it except the few that
# are ABOUT a program that does not compile on its own — `refused` below, and the white-box
# suite — and those carry the marker `zlint-exempt` on the line, which the bottom asserts of
# every direct call.
: >"$tmp/linted"
zlint() {
	local a last=""
	for a in "$@"; do
		last=$a
	done
	if "$ZERG" build --emit check "$last" >"$tmp/formed.out" 2>&1; then
		echo "ok $last" >>"$tmp/linted"
	else
		echo "BROKEN    $last — a lint case the compiler refuses: $(head -1 "$tmp/formed.out")" >>"$tmp/linted"
	fi
	"$ZERG" lint "$@" # zlint-exempt: the wrapper itself
}

# say <code> <wanted-substring> <wanted-status> [name] — the program arrives on stdin. The
# three `lint` / `lint_warn` / `lint_info` wrappers below are this with the status filled in,
# so a case reads as its severity and the assertion is the same one three times.
#
# `name` is the file's stem, and it defaults to the code: a rule with two cases needs two
# files, since the second `cat >` would otherwise overwrite the first.
say() {
	local code=$1 want=$2 wanted_status=$3 name=${4:-$1}
	local src="$tmp/$name.zg"
	cat >"$src"
	seen="$seen $code"

	local out status
	out=$(zlint "$src" 2>&1)
	status=$?

	case $out in
	*"$want"*) ;;
	*)
		echo "MISSED    $code — wanted \"$want\", got: $(echo "$out" | head -1)"
		fail=$((fail + 1))
		return
		;;
	esac

	if [ "$status" -ne "$wanted_status" ]; then
		echo "STATUS    $code — wanted exit $wanted_status, got $status"
		fail=$((fail + 1))
		return
	fi
	pass=$((pass + 1))
}

# lint <code> <wanted-substring> [name] — a FINDING: printed, and it fails the tool.
lint() {
	say "$1" "$2" 1 "${3:-}"
}

# lint_warn <code> <wanted-substring> [name] — a WARNING: printed, and `zerg lint` still
# exits 0. `make lint` passes --strict and fails on it; that half is asserted at the bottom.
lint_warn() {
	say "$1" "$2" 0 "${3:-}"
}

# lint_info <code> <wanted-substring> [name] — an INFO: printed, and nothing fails for it,
# ever, --strict included.
lint_info() {
	say "$1" "$2" 0 "${3:-}"
}

# quiet <code> <name> <why> — the OTHER assertion a rule owes: a well formed program the rule
# must stay SILENT on. The program arrives on stdin.
#
# Every case above asks whether a rule still fires; none of them can see a rule firing on a
# program it has no business firing on, and that is the failure this repository has just paid
# for twice — L101 called an import unused when the only thing reaching it was a TYPE, and
# L102 called a private function dead when the only thing calling it was a module-level
# `const`. Both are green boards from every angle a positive case looks from.
#
# It does NOT touch `seen`: a rule is covered by a program that MAKES IT FIRE, and counting a
# silence as coverage would let the positive case be deleted.
quiet() {
	local code=$1 name=$2 why=$3
	local src="$tmp/$name.zg"
	cat >"$src"

	local out status
	out=$(zlint "$src" 2>&1)
	status=$?

	case $out in
	*"$code"*)
		echo "SPOKE     $code fired on $why: $(echo "$out" | head -1)"
		fail=$((fail + 1))
		return
		;;
	esac

	if [ "$status" -ne 0 ]; then
		echo "STATUS    $name — wanted exit 0 on a clean program, got $status: $(echo "$out" | head -1)"
		fail=$((fail + 1))
		return
	fi
	pass=$((pass + 1))
}

# --- L1xx — dead code -------------------------------------------------------------

lint L101 'unused import' <<'EOF'
import "math"

fn main() {
	print "hi"
}
EOF

lint L102 'is never called' <<'EOF'
fn unused_helper() -> int {
	return 1
}

fn main() {
	print "hi"
}
EOF

lint L103 'is never read' <<'EOF'
fn main() {
	n := 41 + 1
	print "hi"
}
EOF

lint L104 '`_ :=`' <<'EOF'
fn side() -> int {
	print "side"
	return 1
}

fn main() {
	_ := side()
}
EOF

# `with e as x` where nothing reads `x`. The block already scopes the resource — that is
# what `with` IS — so the name buys nothing. It is a TOKEN rule: `with` expands in the
# parser, so by the time there is an AST there is no `with` left to lint.
lint L105 'nothing in the block reads the name' <<'EOF'
fn acquire() -> list[int] {
	return [1]
}

fn main() {
	with acquire() as unused {
		print 1
	}
	print acquire().len()
}
EOF

# A `match` arm that repeats one an earlier arm already covers. Only the DUPLICATE is a lint
# finding: an arm after a catch-all is `E4032` in the emitter and refuses the build, so the
# case below repeats a literal rather than following a `_`.
lint L108 'repeats a pattern an earlier arm already covers' <<'EOF'
fn main() {
	n := 1
	print match n {
		1 => 1
		1 => 2
		_ => 0
	}
}
EOF

# --- the same two rules, on programs they must stay silent about --------------------
#
# L101 and L102 are the two rules that judge a DECLARATION by its uses, so both are only as
# good as the inventory of places a use can be written. Three places were missing at once and
# every case above stayed green through all of them; these are that inventory, asserted.

quiet L101 'l101-type-only' 'an import reached only from a TYPE position' <<'EOF'
import "testing"

pub fn takes(ctx: testing.Context) -> int {
	return 1
}

fn main() {
	print "hi"
}
EOF

# both rules at once, because a const initialiser is the one place that reaches both: `seed` is
# called from there and `math` is reached from there. The exit-0 half of the assertion is what
# covers the L101 side — no finding of any code may be printed.
# A BARE BLOCK, which is the one block form with no keyword in front of it and therefore the
# arm `walk_body` had not got. Both rules again, and for the same reason as the const case
# below: a block is the only other place this walk was blind, so the import and the call are
# put in one to prove the walk descends rather than that one arm was added.
quiet L102 'l102-from-a-bare-block' 'a private function called only from inside a bare block' <<'EOF'
import "math"

fn seed() -> int {
	return 7
}

fn main() {
	mut n := 0
	mut r := 0.0
	{
		n = seed()
		r = math.sqrt(4.0)
	}
	print n
	print r
}
EOF

quiet L101 'l101-from-a-bare-block' 'an import reached only from inside a bare block' <<'EOF'
import "math"

fn main() {
	mut r := 0.0
	{
		r = math.sqrt(9.0)
	}
	print r
}
EOF

# AN `unsafe { … }` BLOCK, the block form a function body reaches a group's `fn` through — the
# only caller such a function can have from safe code. Both rules once more, in one block: the
# walk stopped at the keyword, so the call and the binding it read were both counted as unseen.
quiet L102 'l102-from-an-unsafe-block' 'a group function called only from inside an `unsafe` block' <<'EOF'
unsafe {
	fn twice(n: int) -> int {
		return n * 2
	}
}

fn main() {
	s := 3
	print unsafe { twice(s) }
}
EOF

quiet L103 'l103-from-an-unsafe-block' 'a binding read only from inside an `unsafe` block' <<'EOF'
unsafe {
	fn twice(n: int) -> int {
		return n * 2
	}
}

fn main() {
	s := 3
	print unsafe { twice(s) }
}
EOF

# --- the three programs L1xx used to report and had no business reporting -------------
#
# Each of these was found by pointing `make lint` at `examples/`, which nothing had ever done.
# A finding on a correct program is the one failure a linter must not have, and all three were
# on a page a reader is told to copy from.

# THE PARSER WROTE THAT BINDING. A nameless `with e { … }` still binds — that is what holding a
# resource means — and the name it binds is `_with_<line>`, which the author did not type and
# cannot read, rename or delete. `examples/18_scoped.zg` carried the finding.
quiet L103 'l103-nameless-with' 'the binding a NAMELESS `with` makes, which no author wrote' <<'EOF'
fn hold() -> list[str] {
	mut xs: list[str] = []
	xs.append("x")
	return xs
}

fn main() {
	with hold() {
		print 1
	}
}
EOF

# A CALL IS A READ. `g := add` then `g(1, 2)` records `g` as a CALL and not as an identifier,
# so the binding read as never read — on `examples/1g/evalorder/main.zg`, whose whole subject
# is a call through a function value.
quiet L103 'l103-fn-value-called' 'a binding that holds a function and is only ever called' <<'EOF'
fn add(a: int, b: int) -> int {
	return a + b
}

fn main() {
	g := add
	print g(1, 2)
}
EOF

# --- every binder, not the two a hand list named ----------------------------------------
#
# L103 collected `x :=` and `if v :=` and nothing else, so each form below bound a name nobody
# read and the rule said nothing. It walks ast's own binder enumeration now (stmt_binds,
# expr_binds), and each case is a binder that enumeration names.

lint L103 'binding `b` in `main` is never read' 'l103-tuple-destructure' <<'EOF'
fn pair() -> (int, int) {
	return (1, 2)
}

fn main() {
	(a, b) := pair()
	print a
}
EOF

lint L103 'binding `y` in `main` is never read' 'l103-struct-destructure' <<'EOF'
struct P {
	pub x: int
	pub y: int
}

fn main() {
	P{x, y} := P(1, 2)
	print x
}
EOF

lint L103 'binding `x` in `main` is never read' 'l103-loop-variable' <<'EOF'
fn main() {
	mut n := 0
	for x in [1, 2] {
		n = n + 1
	}
	print n
}
EOF

lint L103 'binding `v` in `main` is never read' 'l103-select-arm' <<'EOF'
fn main() {
	ch := chan[int](1)
	ch <- 1
	select {
		v := <-ch => print "got"
	}
}
EOF

lint L103 'binding `b` in `main` is never read' 'l103-match-arm' <<'EOF'
fn main() {
	print match (1, 2) {
		(a, b) => a
	}
}
EOF

lint L103 'binding `whole` in `main` is never read' 'l103-match-as' <<'EOF'
fn main() {
	print match (1, 2) {
		(a, _) as whole => a
	}
}
EOF

# `_` is how each of those forms says the value is not wanted, and it says so without a finding
# — L103's or L104's, which is about `_ :=` alone.
quiet L103 'l103-wild-binders' 'the `_` a loop, a destructure and a match arm write for a value not wanted' <<'EOF'
fn pair() -> (int, int) {
	return (1, 2)
}

fn main() {
	mut n := 0
	for _ in [1, 2] {
		n = n + 1
	}
	(a, _) := pair()
	print match (n, a) {
		(k, _) => k
	}
}
EOF

quiet L104 'l104-loop-wild' 'a loop written `for _ in`, which binds nothing' <<'EOF'
fn main() {
	mut n := 0
	for _ in [1, 2] {
		n = n + 1
	}
	print n
}
EOF

quiet L102 'l102-from-const' 'a private function called only from a module-level const' <<'EOF'
import "math"

fn seed() -> int {
	return 7
}

const START := seed()
const ROOT := math.sqrt(4.0)

fn main() {
	print START
	print ROOT
}
EOF

quiet L102 'l102-from-field-default' 'a private function called only from a struct field default' <<'EOF'
fn seed() -> int {
	return 7
}

struct Box {
	n: int = seed()
}

fn main() {
	b := Box()
	print b.n
}
EOF

# AN ASSOCIATED FN NAMED AS A VALUE IS USED. `f := Bag.wrap` names the fn without a call
# (docs/code/functions.md), and the walk read only what stands left of the dot. The same through
# a generic type, which is named bare, and through a namespace — the last is two files, so the
# module is written first and the entry handed to `quiet` under its directory.
quiet L102 'l102-assoc-value' 'an associated fn named as a value' <<'EOF'
struct Bag {
	pub n: int
}

impl Bag {
	fn wrap(n: int) -> Bag {
		return Bag(n)
	}
}

fn main() {
	f := Bag.wrap
	b := f(3)
	print b.n
}
EOF

quiet L102 'l102-assoc-value-generic' 'an associated fn of a generic type named as a value' <<'EOF'
struct Box[T] {
	pub v: T
}

impl Box[T] {
	fn one() -> int {
		return 1
	}
}

fn main() {
	f := Box.one
	print f()
}
EOF

mkdir -p "$tmp/l102-ns/s"
cat >"$tmp/l102-ns/s/mod.zg" <<'EOF'
pub struct Bag {
	pub n: int
}

impl Bag {
	fn wrap(n: int) -> Bag {
		return Bag(n)
	}
}
EOF
quiet L102 'l102-ns/main' 'an associated fn named as a value through a namespace' <<'EOF'
import "./s"

fn main() {
	f := s.Bag.wrap
	b := f(3)
	print b.n
}
EOF

# and it is the PAIR that is used, not the name: a field read `c.wrap` on a value is not
# `Bag.wrap`, and a walk that recorded the bare name would keep the dead fn alive
lint L102 'private function `wrap` is never called' 'L102-field-not-assoc' <<'EOF'
struct Bag {
	pub n: int
}

impl Bag {
	fn wrap(n: int) -> Bag {
		return Bag(n)
	}
}

struct Cup {
	pub wrap: int
}

fn main() {
	c := Cup(2)
	print c.wrap
}
EOF

# --- the suppression, and the two things worth saying about one ---------------------
#
# A `#[allow(…)]` that WORKS is silent, so the first case here proves the mechanism by the
# only evidence there is: the same program, with and without the decorator. L102 fires above
# and must not fire here.
cat >"$tmp/allow-l102.zg" <<'EOF'
#[allow(L102)]
fn unused_helper() -> int {
	return 1
}

fn main() {
	print "hi"
}
EOF
out=$(zlint "$tmp/allow-l102.zg" 2>&1)
status=$?
if [ $status -ne 0 ] || [ -n "$out" ]; then
	echo "ALLOWED   the suppression did not suppress — wanted silence and exit 0, got status $status: $(echo "$out" | head -1)"
	fail=$((fail + 1))
else
	pass=$((pass + 1))
fi

# The INFO. A stale allow silences a rule that stopped firing, and nobody learns when the
# real problem returns — the "measures nothing looks like finds nothing" shape this project
# spent a span taking out of its gates, arriving through the suppression mechanism.
lint_info L106 'has nothing to suppress' <<'EOF'
#[allow(L102)]
fn main() {
	print "hi"
}
EOF

# and an allow naming a WALK rule, judged on a program that compiles: the walk ran to its end
# and noted no literal here, so this allow is as stale as the tree-rule one above. The refused
# program's allow, which is NOT judged, is held further down beside the other refusals.
lint_info L106 '`#[allow(L502)]` has nothing to suppress' 'L106-walk' <<'EOF'
fn main() {
	#[allow(L502)]
	b: byte = byte(5)
	print b
}
EOF

# The WARNING, in the spelling that matters: an `E` code. `#[allow]` must never suppress a
# compiler diagnostic, so naming one is a suppression that can never apply.
lint_warn L107 'an `E` code is a COMPILER diagnostic' <<'EOF'
#[allow(E2074)]
fn main() {
	print "hi"
}
EOF

# and the other spelling — a code no rule has at all
lint_warn L107 'the `L…` codes documented in lint.zg' 'L107-unknown' <<'EOF'
fn main() {
	#[allow(L999)]
	print "hi"
}
EOF

# --- L2xx — null safety -----------------------------------------------------------

# `L201` stood here too, over `?? nil`, and the case went with the rule: every `?? nil` on a
# `T?` is refused by E3036, and the one shape that compiles, `Result[T?] ?? nil`, is a real
# conversion the rule called a no-op — so no program here could make it fire and be right.
lint L202 'hands the absence back' <<'EOF'
fn find(n: int) -> int? {
	return nil if n < 0
	return n
}

fn twice(n: int) -> int? {
	return find(n)! * 2
}

fn main() {
	print twice(1) ?? 0
}
EOF

# EVERY EXPRESSION A `!` CAN BE WRITTEN IN. The walk descended into a hand list of forms, and
# each case here is one it did not name — each compiled, and lint said nothing. It walks ast's
# enumerations now, so a form is reached by being in the tree rather than by being remembered.
# One `!` per program, so the finding can only have come from the shape the case is named for.
l202_shape() {
	local name=$1 body=$2
	lint L202 'in `f`, which answers a `T?`' "$name" <<EOF
fn get(k: int) -> int? {
	return nil if k < 0
	return k
}

fn show(n: int) {
	print n
}

$body

fn main() {
	show(0)
	print f(1) ?? 0
}
EOF
}

l202_shape l202-list-literal 'fn f(k: int) -> int? {
	xs := [get(k)!, 1]
	return xs[0]
}'

l202_shape l202-if-expression 'fn f(k: int) -> int? {
	v := if k > 5 { 1 } else { get(k)! }
	return v
}'

l202_shape l202-fstring-hole 'fn f(k: int) -> int? {
	print f"{get(k)!}"
	return 1
}'

l202_shape l202-return-if 'fn f(k: int) -> int? {
	return get(k)! * 2 if k > 0
	return 0
}'

l202_shape l202-match-arm 'fn f(k: int) -> int? {
	return match k {
		1 => get(k)!
		_ => 0
	}
}'

l202_shape l202-tuple 'fn f(k: int) -> int? {
	t := (get(k)!, 2)
	return t.0
}'

l202_shape l202-index 'fn f(k: int) -> int? {
	xs := [1, 2, 3]
	return xs[get(k)!]
}'

l202_shape l202-if-condition 'fn f(k: int) -> int? {
	if get(k)! > 0 {
		return 1
	}
	return 0
}'

l202_shape l202-block-expression 'fn f(k: int) -> int? {
	v := { get(k)! }
	return v
}'

l202_shape l202-defer 'fn f(k: int) -> int? {
	defer show(get(k)!)
	return 1
}'

l202_shape l202-spawn 'fn f(k: int) -> int? {
	spawn show(get(k)!)
	return 1
}'

l202_shape l202-raise 'fn f(k: int) -> int? {
	raise ValueError(f"bad {get(k)!}") if k > 100
	return 1
}'

# A CLOSURE ANSWERS FOR ITSELF: `?` in it hands the absence back from the closure, so its own
# result type decides. One answering `int?` is named as the closure it is …
lint L202 'in a closure in `f`, which answers a `T?`' 'l202-closure' <<'EOF'
fn get(k: int) -> int? {
	return nil if k < 0
	return k
}

fn f(k: int) -> int {
	g := fn() -> int? {
		return get(k)!
	}
	return g() ?? 0
}

fn main() {
	print f(1)
}
EOF

# … and one answering `int`, inside a function answering `int?`, has no `?` to reach for.
quiet L202 'l202-closure-answers-int' 'a `!` in a closure answering `int`, inside a fn answering `int?`' <<'EOF'
fn get(k: int) -> int? {
	return nil if k < 0
	return k
}

fn f(k: int) -> int? {
	g := fn() -> int {
		return get(k)!
	}
	return g()
}

fn main() {
	print f(1) ?? 0
}
EOF

# A `guard` CATCHES what `!` raises and makes it the guard's error value — the `!` does not end
# the function, so there is no absence for `?` to have handed back instead.
quiet L202 'l202-in-guard' 'a `!` inside a `guard`, which catches the abort it raises' <<'EOF'
fn get(k: int) -> int? {
	return nil if k < 0
	return k
}

fn f(k: int) -> int? {
	r := guard {
		get(k)!
	}
	return r ?? 0
}

fn main() {
	print f(1) ?? 0
}
EOF

# --- L3xx — capture ---------------------------------------------------------------

lint L301 'not the later one' <<'EOF'
fn note(n: int) {
	print n
}

fn main() {
	mut n := 1
	defer note(n)
	n = 2
	print n
}
EOF

# --- L4xx — resolution ------------------------------------------------------------
#
# `L401` stood here, over a variant name two enums declare. Its program is not ambiguous any
# more: a bare `Red` is E3079 in either enum, and a qualified `Color.Red` resolves inside the
# enum it names — so the case went with the rule, the same way `L501`'s did below.

lint L402 'never writes through `this`' <<'EOF'
struct P {
	pub x: int
}

impl P {
	mut fn peek() -> int {
		return this.x
	}
}

fn main() {
	mut p := P(1)
	print p.peek()
}
EOF

# A CALL THROUGH `this` IS A WRITE WHEN WHAT IT CALLS IS A `mut fn`, and only then. The first
# three are the shapes the compiler holds to E3023 when the caller is a plain `fn` — a method
# of the type, a method of a field, a spec's own `mut fn` — so L402's advice on any of them is
# a program that does not compile. The last calls a PLAIN method, which writes nothing.
quiet L402 'l402-calls-own-mut' 'a `mut fn` whose only write is a call to another `mut fn`' <<'EOF'
struct C {
	pub n: int
}

impl C {
	mut fn bump() {
		this.n = this.n + 1
	}

	mut fn twice() {
		this.bump()
		this.bump()
	}
}

fn main() {
	mut c := C(0)
	c.twice()
	print c.n
}
EOF

quiet L402 'l402-calls-field-mut' 'a `mut fn` whose only write is a `mut fn` of a field of `this`' <<'EOF'
struct In {
	pub n: int
}

impl In {
	mut fn bump() {
		this.n = this.n + 1
	}
}

struct C {
	pub inner: In
}

impl C {
	mut fn poke() {
		this.inner.bump()
	}
}

fn main() {
	mut c := C(In(0))
	c.poke()
	print c.inner.n
}
EOF

quiet L402 'l402-calls-spec-mut' 'a `mut fn` whose only write is a spec default that is a `mut fn`' <<'EOF'
spec Tick {
	mut fn tick()

	mut fn twice() {
		this.tick()
		this.tick()
	}
}

struct C {
	pub n: int
}

impl Tick for C {
	mut fn tick() {
		this.n = this.n + 1
	}
}

impl C {
	mut fn four() {
		this.twice()
		this.twice()
	}
}

fn main() {
	mut c := C(0)
	c.four()
	print c.n
}
EOF

lint L402 'never writes through `this`' 'L402-calls-plain' <<'EOF'
struct P {
	pub x: int
}

impl P {
	fn log() {
		print this.x
	}

	mut fn show() {
		this.log()
	}
}

fn main() {
	mut p := P(1)
	p.show()
}
EOF

# THE CALL MAY SIT INSIDE AN EXPRESSION — a binding's value, a returned value, another call's
# argument — and it is the same write. A parser's `mut fn` reads its cursor that way and never
# as a bare statement; E3023 holds each of these three as firmly as the statement form.
quiet L402 'l402-calls-mut-nested' 'a `mut fn` whose writes are `mut fn` calls inside expressions' <<'EOF'
struct C {
	pub n: int
}

impl C {
	mut fn take() -> int {
		this.n = this.n + 1
		return this.n
	}

	mut fn bound() -> int {
		v := this.take()
		return v
	}

	mut fn returned() -> int {
		return this.take() + 1
	}

	mut fn argument() -> list[int] {
		mut xs: list[int] = []
		xs.append(this.take())
		return xs
	}
}

fn main() {
	mut c := C(0)
	print c.bound() + c.returned() + c.argument()[0]
}
EOF

# and a PLAIN method nested the same way still writes nothing.
lint L402 'never writes through `this`' 'L402-nested-plain' <<'EOF'
struct P {
	pub x: int
}

impl P {
	fn get() -> int {
		return this.x
	}

	mut fn show() -> int {
		return this.get() + 1
	}
}

fn main() {
	mut p := P(1)
	print p.show()
}
EOF

# AN ASSOCIATED FN HAS NO RECEIVER, so a `mut &` first parameter is an argument it writes and
# never a `this` it idles: `fn This.make(mut &src: …)` is not a `mut fn` at all.
quiet L402 'l402-assoc-mut-param' 'an associated fn whose first parameter is `mut &`' <<'EOF'
struct Src {
	pub at: int
}

spec Make {
	fn This.make(mut &src: Src) -> This
}

struct P {
	pub x: int
}

impl Make for P {
	fn This.make(mut &src: Src) -> P {
		return P(src.at)
	}
}

fn main() {
	mut s := Src(0)
	print P.make(s).x
}
EOF

# --- L5xx — conversion ------------------------------------------------------------
#
# The family that needs TYPES, which is why the linter asks the lowering walk for it. `L501`
# stood here too, over a VALUE that converted at a position; that program is a compile error
# now, so the case went with the rule. What is left is the LITERAL that took a type the page
# does not show — and `1.5 + 1.0` is in the program on purpose, because it must NOT be
# reported, which is the whole argument for reporting `1.5 + 1`.

lint L502 'is a float here — write `1.0`' <<'EOF'
fn main() {
	print 1.5 + 1
	print 1.5 + 1.0
}
EOF

# --- L6xx — what the binary carries -------------------------------------------------
#
# A `#[test]` outside a `*_test.zg` file. The owner's decision is that it is LEGAL and SHIPS,
# so this is a warning and not an error — and the sentence has to carry the CONSEQUENCE, or
# it is style advice a reader learns to scroll past. What is asserted is that half.
lint_warn L601 'so it SHIPS' <<'EOF'
#[test]
fn checks_something() {
	print "ran"
}

fn main() {
	print "hi"
}
EOF

# and the SAME function in a file whose name says where it belongs is silent. That is the
# other half of the rule and the only thing that shows it is about the FILE rather than about
# the decorator — without it, a rule that reported every `#[test]` anywhere would pass above.
mkdir -p "$tmp/l601"
cat >"$tmp/l601/lib_test.zg" <<'EOF'
#[test]
fn checks_something() {
	print "ran"
}

fn main() {
	print "hi"
}
EOF
out=$(zlint "$tmp/l601/lib_test.zg" 2>&1)
status=$?
if [ $status -ne 0 ] || [ -n "$out" ]; then
	echo "L601      fired inside a *_test.zg file, where a test BELONGS: $(echo "$out" | head -1)"
	fail=$((fail + 1))
else
	pass=$((pass + 1))
fi

# L601's sibling: an `assert` outside a `*_test.zg` file. Also legal, also a warning, and the
# consequence is the sharper one — the claim is compiled in and can abort a running program.
# What is asserted is the half of the sentence that names the REPLACEMENT, since a warning
# that only says "don't" is the style advice L601's comment is about.
lint_warn L602 'raise ValueError("xs must be non-empty") if xs.len() == 0' <<'EOF'
fn head(xs: list[int]) -> int {
	assert xs.len() > 0
	return xs[0]
}

fn main() {
	print head([1])
}
EOF

# and the same `assert` in a file whose name says where it belongs is silent — the half that
# shows the rule is about the FILE and not about the word
mkdir -p "$tmp/l602"
cat >"$tmp/l602/claim_test.zg" <<'EOF'
fn head(xs: list[int]) -> int {
	assert xs.len() > 0
	return xs[0]
}

fn main() {
	print head([1])
}
EOF
out=$(zlint "$tmp/l602/claim_test.zg" 2>&1)
status=$?
if [ $status -ne 0 ] || [ -n "$out" ]; then
	echo "L602      fired inside a *_test.zg file, where a claim BELONGS: $(echo "$out" | head -1)"
	fail=$((fail + 1))
else
	pass=$((pass + 1))
fi

# the suppression, on the two scopes a reader reaches for: a whole function, and one
# statement. Both must be silent AND must not leave an L106 behind saying they suppressed
# nothing — a stale-allow report here would mean the rule and the allow disagree about where
# the finding is.
cat >"$tmp/allowed.zg" <<'EOF'
#[allow(L602)]
fn head(xs: list[int]) -> int {
	assert xs.len() > 0
	return xs[0]
}

fn main() {
	print head([1])

	#[allow(L602)]
	assert head([2]) == 2
}
EOF
out=$(zlint --strict "$tmp/allowed.zg" 2>&1)
status=$?
if [ $status -ne 0 ] || [ -n "$out" ]; then
	echo "L602      \`#[allow(L602)]\` did not suppress: $(echo "$out" | head -1)"
	fail=$((fail + 1))
else
	pass=$((pass + 1))
fi

# --- --strict, which is what `make lint` runs ---------------------------------------
#
# The two exit codes are one rule each and neither can be read off the other: a warning that
# does not fail the tool has to fail the board, or `make lint` is asserting less than it says.
cat >"$tmp/strict.zg" <<'EOF'
#[test]
fn checks_something() {
	print "ran"
}

fn main() {
	print "hi"
}
EOF
if zlint --strict "$tmp/strict.zg" >/dev/null 2>&1; then
	echo "STRICT    --strict exited 0 on a warning, so \`make lint\` would pass a test that ships"
	fail=$((fail + 1))
else
	pass=$((pass + 1))
fi

# an INFO must NOT fail even under --strict — the severity below warning is the one that
# never changes an exit status, and without this the two would be one severity with two names
cat >"$tmp/strict-info.zg" <<'EOF'
#[allow(L102)]
fn main() {
	print "hi"
}
EOF
if zlint --strict "$tmp/strict-info.zg" >/dev/null 2>&1; then
	pass=$((pass + 1))
else
	echo "STRICT    --strict failed on an info, which never changes an exit status"
	fail=$((fail + 1))
fi

# --- an import whose only job is to supply a `spec` -----------------------------------
#
# A SPEC IS REACHED BY A BARE NAME. `impl Tag for A` names the interface, `Tag` is declared in
# another module, and nothing about the import's NAMESPACE is written anywhere in the file — so
# the rule that judges an import by what reaches through its namespace called it unused. It is
# the opposite: delete the import and the compiler answers `E3013 no spec named \`Tag\``, which
# is what the assertion below proves before it asks the linter anything.
#
# It is written out rather than handed to `quiet`, because that helper takes ONE file on stdin
# and this is the one rule whose subject cannot be one file.
mkdir -p "$tmp/spec/proto"
cat >"$tmp/spec/proto/mod.zg" <<'EOF'
pub spec Tag {
	fn tag(n: int) -> int
}
EOF
cat >"$tmp/spec/main.zg" <<'EOF'
import "./proto"

struct A {
	pub v: int
}

impl Tag for A {
	fn tag(n: int) -> int {
		return this.v + n
	}
}

fn main() {
	print A(1).tag(2)
}
EOF

# the import is LOad-BEARING, and this is what says so: with the line gone the program does not
# compile. A silence asserted about an import the program does not need would prove nothing.
grep -v '^import "./proto"$' "$tmp/spec/main.zg" >"$tmp/spec/without.zg"
if "$ZERG" build "$tmp/spec/without.zg" --emit check >/dev/null 2>&1; then
	echo "NEEDLESS  the spec fixture builds without its import, so the silence below proves nothing"
	fail=$((fail + 1))
else
	pass=$((pass + 1))
fi

spec_out=$(zlint "$tmp/spec/main.zg" 2>&1)
spec_status=$?
case $spec_out in
*L101*)
	echo "SPOKE     L101 fired on an import that supplies a spec: $(echo "$spec_out" | head -1)"
	fail=$((fail + 1))
	;;
*)
	if [ "$spec_status" -ne 0 ]; then
		echo "STATUS    l101-supplies-a-spec — wanted exit 0 on a clean program, got $spec_status: $(echo "$spec_out" | head -1)"
		fail=$((fail + 1))
	else
		pass=$((pass + 1))
	fi
	;;
esac

# --- an import is the FILE's, not the module's -----------------------------------------
#
# `import` binds a namespace in the file that writes it: it is neither transitive nor shared
# with the file's neighbours, and the compiler says so out loud (`E5007`). The rule that judges
# an import by what reaches through its namespace was asking the whole MERGED program, so an
# import one file wrote and never used read as used because a SIBLING in the same module wrote
# the name. Three lines in this repository's own compiler were dead that way.
#
# It is two files of one module rather than one file, because one file cannot pose the question.
mkdir -p "$tmp/sib/pair"
cat >"$tmp/sib/pair/mod.zg" <<'EOF'
import (
	pub "./a"
	pub "./b"
)
EOF
cat >"$tmp/sib/pair/a.zg" <<'EOF'
import "strings"

pub fn shout(s: str) -> str {
	return strings.repeat(s, 2)
}
EOF
cat >"$tmp/sib/pair/b.zg" <<'EOF'
import "strings"

pub fn plain(s: str) -> str {
	return s
}
EOF
cat >"$tmp/sib/main.zg" <<'EOF'
import "./pair"

fn main() {
	print pair.shout("x")
	print pair.plain("y")
}
EOF

# THE SIBLING'S USE IS REAL, and this is what says so: `a.zg` does not compile without its own
# import. Without that, `b.zg` being reported would prove only that nothing in the program used
# `strings` at all, which is the weaker claim the old rule already made.
grep -v '^import "strings"$' "$tmp/sib/pair/a.zg" >"$tmp/sib/pair/a.without" &&
	mv "$tmp/sib/pair/a.zg" "$tmp/sib/pair/a.kept" &&
	mv "$tmp/sib/pair/a.without" "$tmp/sib/pair/a.zg"
if "$ZERG" build "$tmp/sib/main.zg" --emit check >/dev/null 2>&1; then
	echo "NEEDLESS  the sibling fixture builds without the import a.zg writes, so the finding below proves nothing"
	fail=$((fail + 1))
else
	pass=$((pass + 1))
fi
mv "$tmp/sib/pair/a.kept" "$tmp/sib/pair/a.zg"

sib_out=$(zlint "$tmp/sib/main.zg" 2>&1)
case $sib_out in
*"b.zg"*L101*)
	case $sib_out in
	*"a.zg"*)
		echo "SPOKE     l101-is-the-file's — L101 fired on a.zg, which uses what it imports: $(echo "$sib_out" | head -1)"
		fail=$((fail + 1))
		;;
	*) pass=$((pass + 1)) ;;
	esac
	;;
*)
	echo "QUIET     l101-is-the-file's — b.zg imports \`strings\` and never writes it, and only its SIBLING does: $sib_out"
	fail=$((fail + 1))
	;;
esac

# --- a program the compiler refuses ------------------------------------------------------
#
# The rules run on the compiler's own walk, so what that walk refuses is this tool's to report:
# lint's exit status says whether the program is fit to ship, and one that does not build is
# not (#238). It used to drop the walk's findings and swallow its abort, and every program
# below linted clean and exited 0. Loader and parse errors never had the hole; a refusal the
# TYPE WALK makes, collected or raised, did.
#
# refused <code> <dir> <entry> — the program is already written under $tmp/<dir>. Three
# assertions: the check refuses it with <code> (or the case proves nothing); `zerg lint` prints
# on stderr EXACTLY what `zerg build --emit check` prints, the same lines through the same
# renderer; and it exits 1.
refused() {
	local code=$1 dir=$2 entry=$3
	local src="$tmp/$dir/$entry"
	"$ZERG" build --emit check "$src" >/dev/null 2>"$tmp/$dir.check"
	case $(cat "$tmp/$dir.check") in
	*"$code"*) ;;
	*)
		echo "NEEDLESS  refused-$dir — \`zerg build --emit check\` does not refuse it with $code: $(head -1 "$tmp/$dir.check")"
		fail=$((fail + 1))
		return
		;;
	esac

	local status
	"$ZERG" lint "$src" >/dev/null 2>"$tmp/$dir.lint" # zlint-exempt: refused by name
	status=$?
	if ! cmp -s "$tmp/$dir.check" "$tmp/$dir.lint"; then
		echo "UNSAID    refused-$dir — \`zerg lint\` did not print what the check prints ($code): $(head -1 "$tmp/$dir.lint")"
		fail=$((fail + 1))
		return
	fi
	if [ "$status" -ne 1 ]; then
		echo "STATUS    refused-$dir — wanted exit 1 on a program the compiler refuses, got $status"
		fail=$((fail + 1))
		return
	fi
	pass=$((pass + 1))
}

# a generic in ANOTHER FILE that grows its own type argument: an abort the walk RAISES, about a
# place in the imported file
mkdir -p "$tmp/e4008"
cat >"$tmp/e4008/lib.zg" <<'EOF'
pub fn grow[T](x: T) -> int {
	return grow([x])
}
EOF
cat >"$tmp/e4008/main.zg" <<'EOF'
import "./lib"

fn main() {
	print lib.grow(1)
}
EOF
refused E4008 e4008 main.zg

# a plain type error: a finding the walk COLLECTS and goes on past
mkdir -p "$tmp/e3033"
cat >"$tmp/e3033/main.zg" <<'EOF'
fn main() {
	y: int = "s"
	print y
}
EOF
refused E3033 e3033 main.zg

# two files of one module defining one public name: the collision no module tag can separate
mkdir -p "$tmp/e4077/one"
cat >"$tmp/e4077/one/a.zg" <<'EOF'
pub fn helper() -> int {
	return 1
}
EOF
cat >"$tmp/e4077/one/b.zg" <<'EOF'
pub fn helper() -> int {
	return 2
}
EOF
cat >"$tmp/e4077/one/mod.zg" <<'EOF'
pub fn first() -> int {
	return helper()
}
EOF
cat >"$tmp/e4077/main.zg" <<'EOF'
import "./one"

fn main() {
	print one.first()
}
EOF
refused E4077 e4077 main.zg

# AND THE LINT FINDINGS STILL PRINT BESIDE COLLECTED ONES, on stdout where they always go: the
# tree rules are true of a program the walk refused, which is what the language server shows
# too. A WARNING is the finding asked for, so the exit status is the refusal's alone.
mkdir -p "$tmp/beside"
cat >"$tmp/beside/main.zg" <<'EOF'
#[test]
fn ships() {
	print 1
}

fn main() {
	y: int = "s"
	print y
}
EOF
refused E3033 beside main.zg
beside_out=$("$ZERG" lint "$tmp/beside/main.zg" 2>/dev/null) # zlint-exempt: refused above
case $beside_out in
*"warning: L601"*) pass=$((pass + 1)) ;;
*)
	echo "BESIDE    a refused program's lint findings are no longer printed beside the compiler's: $beside_out"
	fail=$((fail + 1))
	;;
esac

# BUT L106 JUDGES ONLY A RULE THAT RAN (#245). The walk hands back no L5xx note on a program it
# refused, so an L5xx allow there suppressed nothing because nothing was asked — while a stale
# TREE-rule allow beside it is still stale, since the tree rules ran. The two allows differ in
# exactly that, and the case asserts both halves, so saying L106 of both or of neither fails.
mkdir -p "$tmp/unrun"
cat >"$tmp/unrun/main.zg" <<'EOF'
#[allow(L102)]
fn main() {
	#[allow(L502)]
	b: byte = 5
	print b
	y: int = "s"
	print y
}
EOF
refused E3033 unrun main.zg
unrun_out=$("$ZERG" lint "$tmp/unrun/main.zg" 2>/dev/null) # zlint-exempt: refused above
case $unrun_out in
*'`#[allow(L502)]` has nothing to suppress'*)
	echo "UNRUN     L106 judged an L5xx allow on a program the walk refused: $unrun_out"
	fail=$((fail + 1))
	;;
*'`#[allow(L102)]` has nothing to suppress'*) pass=$((pass + 1)) ;;
*)
	echo "UNRUN     a stale tree-rule allow on a refused program went unreported: $unrun_out"
	fail=$((fail + 1))
	;;
esac
# --- a private function is the FILE's, not the program's --------------------------------
#
# The file is the unit of privacy (#57, #201): two files that each declare a private `helper`
# declare two functions, and two private types `P` each with a method `hid` declare two
# methods. `y` calls its own of each and `x` calls neither, so L102 owes `x` both findings and
# `y` none. Judged by name across the program, `y`'s calls were counted for `x` and it was
# silent.
mkdir -p "$tmp/own/x" "$tmp/own/y"
cat >"$tmp/own/x/mod.zg" <<'EOF'
fn helper() -> int {
	return 1
}

struct P {
	pub n: int
}

impl P {
	fn hid() -> int {
		return this.n
	}
}

pub fn a() -> int {
	return P(2).n
}
EOF
cat >"$tmp/own/y/mod.zg" <<'EOF'
fn helper() -> int {
	return 3
}

struct P {
	pub n: int
}

impl P {
	fn hid() -> int {
		return this.n
	}
}

pub fn b() -> int {
	return helper() + P(4).hid()
}
EOF
cat >"$tmp/own/main.zg" <<'EOF'
import "./x"
import "./y"

fn main() {
	print x.a() + y.b()
}
EOF

own_out=$(zlint "$tmp/own/main.zg" 2>&1)
seen="$seen L102"
for want in helper hid; do
	if echo "$own_out" | grep -q "/own/x/mod\.zg:[0-9]*:[0-9]*: L102 private function \`$want\`"; then
		pass=$((pass + 1))
	else
		echo "QUIET     l102-is-the-file's — x/mod.zg never calls its own \`$want\`, and only y/mod.zg's is called: $(echo "$own_out" | head -1)"
		fail=$((fail + 1))
	fi
done
if echo "$own_out" | grep -q "/own/y/mod\.zg:.*L102"; then
	echo "SPOKE     l102-is-the-file's — L102 fired on y/mod.zg, which calls its own: $(echo "$own_out" | grep '/own/y/mod\.zg' | head -1)"
	fail=$((fail + 1))
else
	pass=$((pass + 1))
fi

# A PRIVATE METHOD OF A `pub` TYPE is still judged across the program, because the compiler
# lets another module call it: `b.hid()` below builds. Reporting `hid` would tell the author to
# delete a method the build needs.
mkdir -p "$tmp/l102-pub-type/s"
cat >"$tmp/l102-pub-type/s/mod.zg" <<'EOF'
pub struct Bag {
	pub n: int
}

impl Bag {
	fn hid() -> int {
		return this.n
	}
}
EOF
quiet L102 'l102-pub-type/main' 'a private method of a `pub` type called from another module' <<'EOF'
import "./s"

fn main() {
	b := s.Bag(3)
	print b.hid()
}
EOF

# AN ASSOCIATED FN NAMED AS A VALUE IS A USE IN THE FILE THAT NAMES IT, like a call. Two files
# each declare a private `P` with a method `wrap`: `y` takes its own as a value (`P.wrap`), `x`
# never names its own, so L102 owes `x` its finding and `y` none. The pair a value names is keyed
# by the file that wrote it, the same as a call — the other half of `l102-assoc-value` above.
mkdir -p "$tmp/ownval/x" "$tmp/ownval/y"
cat >"$tmp/ownval/x/mod.zg" <<'EOF'
struct P {
	pub n: int
}

impl P {
	fn wrap(n: int) -> P {
		return P(n)
	}
}

pub fn a() -> int {
	return P(2).n
}
EOF
cat >"$tmp/ownval/y/mod.zg" <<'EOF'
struct P {
	pub n: int
}

impl P {
	fn wrap(n: int) -> P {
		return P(n)
	}
}

pub fn b() -> int {
	f := P.wrap
	return f(4).n
}
EOF
cat >"$tmp/ownval/main.zg" <<'EOF'
import "./x"
import "./y"

fn main() {
	print x.a() + y.b()
}
EOF
ownval_out=$(zlint "$tmp/ownval/main.zg" 2>&1)
if echo "$ownval_out" | grep -q "/ownval/x/mod\.zg:[0-9]*:[0-9]*: L102 private function \`wrap\`"; then
	pass=$((pass + 1))
else
	echo "QUIET     l102-value-is-the-file's — x/mod.zg never names its own \`wrap\`: $(echo "$ownval_out" | head -1)"
	fail=$((fail + 1))
fi
if echo "$ownval_out" | grep -q "/ownval/y/mod\.zg:.*L102"; then
	echo "SPOKE     l102-value-is-the-file's — L102 fired on y/mod.zg, which takes its own \`P.wrap\`: $(echo "$ownval_out" | grep '/ownval/y/mod\.zg' | head -1)"
	fail=$((fail + 1))
else
	pass=$((pass + 1))
fi

# --- a white-box suite is linted as its package ---------------------------------------------
#
# A suite beside its module calls the module's private functions unqualified, so as a file on
# its own it is a program the compiler refuses (E4016), and `zerg lint` says what the compiler
# says. Named alone, a `*_test.zg` is therefore linted as the program `zerg test` builds from it.
# The finding asked for is one only a program that COMPILES reaches: the walk has to get past
# `twice` for the rule to be asked anything, and on the suite alone it aborts first.
mkdir -p "$tmp/wb"
cat >"$tmp/wb/calc.zg" <<'EOF'
fn twice(n: int) -> int {
	return n * 2
}

pub fn quad(n: int) -> int {
	return twice(twice(n))
}
EOF
cat >"$tmp/wb/calc_test.zg" <<'EOF'
#[test]
fn test_twice() {
	n := 41 + 1
	assert twice(2) == 4
}
EOF
wb_out=$("$ZERG" lint "$tmp/wb/calc_test.zg" 2>&1) # zlint-exempt: a suite is its package's
wb_status=$?
case $wb_out in
*"calc_test.zg:3:2: L103"*)
	if [ "$wb_status" -ne 1 ]; then
		echo "STATUS    white-box suite — wanted exit 1 on its L103, got $wb_status"
		fail=$((fail + 1))
	else
		pass=$((pass + 1))
	fi
	;;
*)
	echo "PACKAGE   a white-box suite was not linted as its package: $(echo "$wb_out" | head -1)"
	fail=$((fail + 1))
	;;
esac

# --- every documented rule has a case ----------------------------------------------
#
# BOTH LISTS BELOW ARE READ OUT OF ONE FILE BY ONE ANCHOR, and an anchor that stops matching
# makes every assertion under it vacuous rather than red: the coverage loop runs zero times,
# the equality compares an empty string against an empty string, and the summary then reports
# the two things it did not check. A rename of the `#   Lxxx` comment convention, or a move of
# the rules to another file, was invisible (#89). So the anchor is asserted before it is used.
documented=$(sed -n 's/^#   \(L[0-9][0-9][0-9]\).*/\1/p' "$LINT_SRC" | sort -u)
if [ "$(printf '%s\n' "$documented" | grep -c .)" -lt 10 ]; then
	echo "lint-check: the \`#   Lxxx\` anchor found $(printf '%s\n' "$documented" | grep -c .) codes in $LINT_SRC — it no longer matches, and every assertion below it is vacuous"
	exit 1
fi

for code in $documented; do
	case " $seen " in
	*" $code "*) ;;
	*)
		echo "NO CASE   $code is documented in $LINT_SRC and no program here makes it fire"
		fail=$((fail + 1))
		;;
	esac
done

# --- the catalogue `#[allow]` is checked against says the same set --------------------
#
# `lint_codes()` is what a suppression is validated against and the doc block above it is
# what a reader consults, and they are two lists in one file. A code in one and not the other
# is either a rule that can never be allowed or an allow for a rule nobody documented — and
# both look exactly like nothing at all from the outside.
catalogued=$(sed -nE '/^(pub )?fn lint_codes\(\)/,/^\}/p' "$LINT_SRC" | grep -oE 'L[0-9]{3}' | sort -u)
if [ "$documented" != "$catalogued" ]; then
	echo "CATALOGUE lint_codes() and the doc block in $LINT_SRC name different sets:"
	diff <(echo "$documented") <(echo "$catalogued") | sed 's/^/          /'
	fail=$((fail + 1))
else
	pass=$((pass + 1))
fi

# --- every program linted above compiles -------------------------------------------
#
# The verdicts are the ones `zlint` wrote down as it linted, not a list kept here, and they
# have a floor: every rule seen firing had a program, so fewer verdicts than rules means the
# wrapper stopped recording. A direct `zerg lint` call that skips the wrapper is refused unless
# its line says why (`zlint-exempt`), so a case cannot leave the list by being written the
# other way.
formed=0
while read -r verdict; do
	formed=$((formed + 1))
	case $verdict in
	"ok "*) pass=$((pass + 1)) ;;
	*)
		echo "$verdict"
		fail=$((fail + 1))
		;;
	esac
done <"$tmp/linted"
rules=$(printf '%s\n' $seen | sort -u | grep -c .)
if [ "$formed" -lt "$rules" ]; then
	echo "lint-check: $formed programs built for $rules rules seen firing — \`zlint\` stopped recording what it lints"
	exit 1
fi
direct='"$ZERG"'" lint"
bypass=$(grep -nF "$direct" "$0" | grep -v 'zlint-exempt')
if [ -n "$bypass" ]; then
	echo "BYPASS    a \`zerg lint\` call skips zlint, so its program is never built:"
	echo "$bypass" | sed 's/^/          /'
	fail=$((fail + 1))
else
	pass=$((pass + 1))
fi

if [ $fail -ne 0 ]; then
	echo "lint-check: $fail failure(s) — a rule the linter no longer reports, or a case that is not a lint case"
	exit 1
fi
# WHAT THE NUMBER IS. `pass` counts ASSERTIONS — a rule seen firing, a rule seen staying
# silent, an exit status, a catalogue comparison — and the line used to call every one of them
# a "rule seen firing", which read as a coverage figure four times the size of the rule set.
# The rules are `seen`, and that is the number a reader of this gate wants.
echo "lint-check: $rules rules seen firing over $pass assertions, every documented code covered, every program linted compiles"
