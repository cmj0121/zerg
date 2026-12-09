#!/usr/bin/env bash
#
# reject-check — every program here is ILL-FORMED, and the compiler must say so itself.
#
# This is the sibling of refuse-check.sh, and the two ask different questions on purpose:
#
#   refuse   a form this compiler has not BUILT yet. `NotImplemented: …`, and the case
#            disappears from that script when the feature lands.
#   reject   a program that is not Zerg. The answer is the LANGUAGE's, it is permanent,
#            and no future feature makes it legal.
#
# They are separate files because those two lists have different lifetimes, and mixing a
# temporary refusal with a normative rejection makes it impossible to read either as a
# contract.
#
# The gate is not that these fail. Every one of them failed before this script existed —
# what differed is WHO said so. A program the compiler emits anyway reaches cc, which
# rejects generated C at a line in a file nobody wrote, and before and after a fix the
# case still "fails", so no build gate can tell them apart. Hence seven assertions per
# case:
#
#   1. a non-zero exit
#   2. the code the rule is reported by, and a sentence too where one case of that code
#      has to be told from another
#   3. no mention of .zerg-cache
#   4. nothing shaped like a cc diagnostic (`<file>:LINE:COL: error:` opening a line)
#   5. no name the COMPILER minted — a message may quote what is in the file and nothing else
#   6. a `--> file:line:col` line, so the reader is told WHERE
#   7. the SEED refuses it too — unless the case says `seed-gap`, naming a rule the seed
#      does not enforce (its gaps are its own contract, in src/bootstrap/README.md)
#
# The fourth is not redundant with the third. A build given `-o` puts its intermediate C
# beside the output rather than in the cache, so a cc error can carry no cache path at all
# and still be a cc error — which is exactly the failure this gate exists to catch.
#
# The fifth is the one a reader can act on, and it is the one no other gate can see: a
# message that names a compiler temporary is still a refusal, still carries its code and
# still says where, so every other assertion here goes green while the reader is told about
# a binding that is in no file they can open.
#
# The sixth is what this branch's diagnostics work bought: every rule in check.zg reports
# through one place that knows the statement's file, line and column, so a rule that loses
# its position is caught here rather than noticed by a user. Nothing else would see it —
# the sentence still matches.
#
# The seventh makes zerg0 the ORACLE. The seed has had a semantic-analysis pass all along
# and diagnoses every rule here; a rule it enforces and `zerg` does not is a rule `zerg`
# LOST on the way to self-hosting, which is how this whole class went unnoticed. Only what
# `zerg` prints is normative — the seed merely has to say no — because the two word their
# diagnostics differently and pinning both wordings would pin nothing useful. The seed
# carries no codes at all, for the same reason.

set -u

# shellcheck source=scripts/lib/diag.sh
. "$(dirname "$0")/lib/diag.sh"
# shellcheck source=scripts/lib/case.sh
. "$(dirname "$0")/lib/case.sh"

ZERG=${ZERG:-./bin/zerg}
ZERG0=${ZERG0:-./bin/zerg0}

# ABSOLUTE, because the `bare-entry` marker below runs the compiler from the case's OWN
# directory — and a `./bin/zerg` resolved from there names nothing. Computed once, from
# whatever the two variables above ended up holding, so an overridden $ZERG travels too.
abspath() {
	case $1 in
	/*) printf '%s\n' "$1" ;;
	*) printf '%s/%s\n' "$(pwd)" "${1#./}" ;;
	esac
}
ZERG_ABS=$(abspath "$ZERG")

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

pass=0
fail=0

# reject <name> <code> [<sentence>] [<marker>...] — the program arrives on stdin. It is put
# to BOTH compilers: `zerg` must answer with the wanted code, and the seed must merely refuse
# it, since the two word their diagnostics differently and only the reject list is normative.
#
# Quoting a wanted sentence, which is fiddlier than it looks because these sentences carry
# both backticks and apostrophes:
#
#   contains a backtick    SINGLE-quote it. In double quotes bash reads a backtick as
#                          command substitution, which does NOT fail — it silently shortens
#                          the string being matched, so a correct message reports as a
#                          mismatch. Most messages here quote source in backticks.
#   contains an apostrophe DOUBLE-quote it, or the apostrophe closes the single quote and
#                          the rest of the file is read as one string.
#   contains both          rephrase the assertion to a substring that has only one.
# has_flag <flags> <marker> — one BOOLEAN marker is present. The flags arrive as a
# space-padded list, so a marker is matched as a whole word: `one-finding` must not answer
# true for a hypothetical `one-finding-only`. It exists because the three boolean markers
# there were then were each asked for in a different way — a `case`, and two spellings of
# `${flags#* … }` — and the fourth would have picked a fourth. All of them ask through here,
# which is the whole of what this bought.
has_flag() {
	case $1 in *" $2 "*) return 0 ;; esac
	return 1
}

reject() {
	local name=$1 code=$2
	shift 2

	# A SENTENCE IS OPTIONAL, and it is there for one job: telling two cases of the SAME
	# rule apart. The code says which rule fired, so a case that is the only one of its
	# code needs nothing further — and pinning its prose would only mean the gate turns red
	# the next time the prose gets better. Where several cases share a code, what each one
	# proves is which VALUES the rule named (`Line` carries 1 argument and this gives 2, as
	# against 2 and 1), and that lives in the sentence alone.
	#
	# It is told from a marker BY SHAPE: a marker is one word or one `key=value`, and every
	# sentence here has a space in it. Enumerating the markers instead would have put their
	# names in a second place — which is the defect `has_flag` below was written to end, and
	# it would be back the first time a fifth marker was added to one list and not the other.
	local want=""
	case ${1:-} in *" "*)
		want=$1
		shift
		;;
	esac

	# the markers COMPOSE: a case can be both a seed gap and a place the parser owes, and
	# reading one `$3` silently dropped the second — the gate then failed on an exception
	# that was declared right beside the one it honoured.
	local flags=" $* "

	# A CASE MAY BE MORE THAN ONE FILE. A line `--- <relative path>` starts a new one, so a
	# rule about MODULES can be written here at all — a module is a directory, and every case
	# until now was a single file in one. The entry lives in the case's own directory so that
	# a module beside it resolves the way it would in a real tree.
	local dir="$tmp/$name.d"
	local src="$dir/$name.zg"
	write_case "$dir" "$src"

	# at=LINE:COL narrows the place assertion below to a SPECIFIC line — for a case whose
	# whole claim is that the finding sits at the declaration, not at a use site.
	local at="" emit_max="" findings="" fl
	for fl in $flags; do
		case $fl in
		at=*) at=${fl#at=} ;;
		# `findings=N` is `one-finding` for a case whose claim is N messages — two rules that
		# each answer one half of a program, where a third would be one of them said twice.
		findings=*) findings=${fl#findings=} ;;
		# `emit-max=N` runs the case with `$ZERG_EMIT_MAX` set, and it is the only way to
		# write a case for a rule about a program's SIZE: the ceiling is an environment
		# variable, and lowering it is cheaper than writing a program that reaches the real
		# one. It belongs in this family — `bare-entry` and `emit-lib` are also "run the
		# same case a different way".
		emit-max=*) emit_max=${fl#emit-max=} ;;
		esac
	done

	# `--emit bin`, not `--emit c`: the C stage stops BEFORE cc, so under it a program
	# only cc would reject looks accepted and assertions 3 and 4 can never fire. Linking
	# for real is what makes "the compiler said so, not cc" a claim this gate can check —
	# and it costs nothing while the gate is green, because a program the compiler rejects
	# never reaches cc anyway.
	#
	# THE ENTRY PATH'S SPELLING IS PART OF THE PROGRAM, for one class of rule: a module is a
	# directory, so a rule that asks "which module is this declaration in" answers from the
	# path a file was read at — and a BARE filename has no directory component to answer
	# with. Every case above hands the compiler `$tmp/<name>.d/<name>.zg`, which always has
	# one, so the whole class was invisible here. `bare-entry` runs the build from the case's
	# own directory and names the entry with no directory at all, which is what a reader
	# standing in their own source tree types.
	# `emit-lib` BUILDS THE CASE AS A LIBRARY, and it is here because the two paths do not
	# check the same program. `--emit bin` emits unit by unit, so every module of the build is
	# walked; `--emit lib` emits ONE unit (zergc.zg's `emit_unit_at(merge_asts(trees),
	# trees[last])`), and a declaration rule that only reads the unit being emitted therefore
	# stops seeing every module the entry imported. That is not hypothetical: narrowing the
	# declaration passes to `own` sent a dependency's bad return type to cc under this flag
	# and nothing here noticed, because no case built a multi-module program this way.
	local out status first
	if [ -n "$emit_max" ]; then
		out=$(ZERG_EMIT_MAX="$emit_max" "$ZERG" build --emit bin -o "$tmp/$name.bin" "$src" 2>&1 >/dev/null)
		status=$?
	elif has_flag "$flags" emit-lib; then
		out=$("$ZERG" build --emit lib -o "$tmp/$name.o" "$src" 2>&1 >/dev/null)
		status=$?
	elif has_flag "$flags" bare-entry; then
		out=$(cd "$dir" && "$ZERG_ABS" build --emit bin -o "$tmp/$name.bin" "$name.zg" 2>&1 >/dev/null)
		status=$?
	else
		out=$("$ZERG" build --emit bin -o "$tmp/$name.bin" "$src" 2>&1 >/dev/null)
		status=$?
	fi
	first=${out%%$'\n'*}

	if [ $status -eq 0 ]; then
		echo "ACCEPTED  $name — the compiler emitted an ill-formed program instead of rejecting it"
		fail=$((fail + 1))
		return
	fi
	if is_crash "$status"; then
		echo "CRASHED   $name — the compiler died of signal $((status - 128)) instead of refusing"
		fail=$((fail + 1))
		return
	fi
	if ! opens_with_code "$out" "$code"; then
		echo "CODE      $name — wanted $code to open the message, got: $first"
		fail=$((fail + 1))
		return
	fi
	if [ -n "$want" ]; then
		case $out in
		*"$want"*) ;;
		*)
			echo "MESSAGE   $name — wanted \"$want\", got: $first"
			fail=$((fail + 1))
			return
			;;
		esac
	fi
	# CC MUST NOT BE THE ONE ANSWERING. Both tells — the message's SHAPE and a path into the
	# build cache — are one predicate in diag.sh, asked the same way by the three gates that
	# judge a refusal. They used to be two `case`/`if` pairs written out per script, which
	# is exactly how one of them came to be asked in two places and not in the third.
	if cc_answered "$out"; then
		echo "VIA CC    $name — cc answered this, not the compiler against the source"
		fail=$((fail + 1))
		return
	fi

	# AND IT MUST SPEAK THE READER'S VOCABULARY. A rule may quote any name in the file and no
	# name that is not — see `names_a_temp` in diag.sh for what the compiler mints and why
	# `assert` is the form that made this reachable from rules with nothing to do with it.
	if names_a_temp "$out"; then
		echo "NAMES TEMP  $name — the message quotes \`$(temp_named "$out")\`, which is in no file the reader can open"
		fail=$((fail + 1))
		return
	fi

	# every rule in check.zg reports through chk_at, which knows the statement's place —
	# so a case that comes back without one is a rule that lost it, and nothing else here
	# would notice: the sentence would still match.
	#
	# The EMITTER's refusals were the exception, and the PARSER's before them; both report
	# through a channel of their own now (p_diag in parser.zg, c_diag in emit.zg), which takes
	# the code and reads the place, so every one of them says where. Thirty-one of these
	# markers came off with the parser's channel and the rest with the emitter's. That is what
	# the marker is for — it retires itself, because a case that gains a place while still
	# carrying one is a failure by name rather than a quiet pass.
	#
	# AND NOTHING IS LEFT: the marker retired itself, which is what it was for. The last two
	# were a `chan[T?]` that a SUBSTITUTION built — a type written nowhere in the source, so
	# there was no position on it to point at. The answer was that the place worth reporting
	# was never the type: it is whatever CHOSE the type argument, the call that instantiated
	# the template or the `impl` that bound the spec's parameter (#55). So the `no-place`
	# branch is gone with its cases, and every rule reached from here says where — which is
	# a stronger contract than the one this file could state while the exception existed.
	if ! has_place "$out"; then
		echo "NO PLACE  $name — the message does not say where: $first"
		fail=$((fail + 1))
		return
	fi
	if [ -n "$at" ] && ! place_is "$out" "$name\.zg:$at"; then
		echo "PLACE     $name — the finding does not sit at $at: $first"
		fail=$((fail + 1))
		return
	fi

	# one-finding pins the COUNT, for a case whose claim is "exactly one message": a rule
	# that keeps a refused name resolvable ON PURPOSE (so its uses do not each add a
	# second finding) is asserted here, since a second message would match every other
	# assertion and still be the regression.
	if has_flag "$flags" one-finding && [ -n "$findings" ]; then
		echo "MARKERS   $name — \`one-finding\` and \`findings=$findings\` both pin the count; keep one"
		fail=$((fail + 1))
		return
	fi
	has_flag "$flags" one-finding && findings=1
	if [ -n "$findings" ]; then
		local found
		found=$(printf '%s\n' "$out" | grep -c '^error:')
		if [ "$found" -ne "$findings" ]; then
			echo "COUNT     $name — wanted exactly $findings finding(s), got $found"
			fail=$((fail + 1))
			return
		fi
	fi

	# A third argument names a rule the SEED does not enforce yet, and says which. The
	# oracle is worth having and the seed is not perfect; recording the exception beside the
	# case is better than dropping the case or weakening the assertion for everything.
	#
	# It asserts the OPPOSITE, so the exception retires itself: an xfail that merely returns
	# `pass` can never report an unexpected pass, and the day the seed learns the rule the
	# marker and its entry in the seed's README would rot with nothing to say so.
	if has_flag "$flags" seed-gap; then
		if seed_refuses "$name" "$src"; then
			echo "SEED GAP CLOSED  $name — the seed now rejects this; drop the seed-gap marker and its src/bootstrap/README.md entry"
			fail=$((fail + 1))
		else
			pass=$((pass + 1))
		fi
		return
	fi

	if ! seed_refuses "$name" "$src"; then
		echo "SEED      $name — the seed did not reject a program the language rejects"
		fail=$((fail + 1))
		return
	fi

	pass=$((pass + 1))
}

# seed_refuses is whether the SEED itself turned the program away — not whether its build
# failed somehow. The difference is a whole platform: `defer poke(k)` on a `mut &` produced
# C that clang rejects (`-Wint-conversion` is an error there) and gcc only warns about, so
# this gate read as green on macOS and red on Linux for one program and one seed. A cc
# diagnostic is the seed EMITTING the program, which is the thing being asserted against.
seed_refuses() {
	local name=$1 src=$2 out
	out=$("$ZERG0" build "$src" -o "$tmp/$name.seed.o" 2>&1 >/dev/null)
	[ $? -ne 0 ] || return 1
	! is_cc_diag "$out"
}

# --- mutability -------------------------------------------------------------------
#
# A binding is immutable unless it says `mut`, and a write to a field or an element is a
# write to the binding that owns it.

reject assign-to-plain-binding E3006 <<'EOF'
fn main() {
	x := 1
	x = 2
	print(f"{x}")
}
EOF

reject assign-to-value-parameter E3006 <<'EOF'
fn f(a: int) {
	a = 2
	print(f"{a}")
}

fn main() {
	f(1)
}
EOF

reject assign-to-field-of-immutable E3007 <<'EOF'
struct P {
	pub x: int
}

fn main() {
	p := P(1)
	p.x = 5
	print(f"{p.x}")
}
EOF

reject assign-to-element-of-immutable E3007 <<'EOF'
fn main() {
	xs := [1, 2]
	xs[0] = 9
	print(f"{xs[0]}")
}
EOF

reject assign-to-module-const E3003 <<'EOF'
const N: int = 5

fn main() {
	N = 6
	print(f"{N}")
}
EOF

# A plain top-level binding is a module binding too, and immutable for a DIFFERENT reason:
# not because `const` says so, but because the top level is (docs/runtime/package.md). Both
# used to answer "it is a module `const`", which sends the reader to look up a keyword they
# did not write; the two sentences are asserted apart because one message covering two
# rules is how a message comes to be wrong about one of them.
reject assign-to-module-binding E3004 <<'EOF'
N := 5

fn main() {
	N = 6
	print(f"{N}")
}
EOF

reject assign-to-loop-variable E3006 <<'EOF'
fn main() {
	for i in 0..2 {
		i = 5
		print(f"{i}")
	}
}
EOF

# --- the frozen half of the collection model ---------------------------------------
#
# docs/code/collections.md, in two halves. Only a `mut` collection can modify its
# elements — and that must hold for a METHOD's receiver, not only for the assignment
# forms above: `xs.append(4)` on a plain `xs` compiled and really grew the list, because
# a method call was never asked whether its receiver is `mut`. And within `for … in xs`,
# `xs` is frozen against STRUCTURAL change — growing, shrinking or rebinding — for the
# loop's whole extent, `mut` or not, so an iterator can never be invalidated;
# `for x in xs { xs = [9] }` rebound the very buffer the cursor was walking, which is
# reachable undefined behaviour from safe code. The receiver rule already held for a
# user-declared `mut fn` (mut-fn-on-an-immutable-receiver, below) — what these pin is the
# built-in method and the freeze.

reject append-on-a-plain-binding E3088 <<'EOF'
fn main() {
	xs := [1, 2, 3]
	xs.append(4)
	print(f"{xs.len()}")
}
EOF

reject append-inside-its-own-for E3089 'cannot `append` to' <<'EOF'
fn main() {
	mut xs := [1, 2, 3]
	for x in xs {
		xs.append(x)
	}
	print(f"{xs.len()}")
}
EOF

reject rebind-inside-its-own-for E3089 'cannot rebind' <<'EOF'
fn main() {
	mut xs := [1, 2, 3]
	for x in xs {
		xs = [9]
	}
	print(f"{xs.len()}")
}
EOF

# `for mut` BINDS A SLOT, so the three things it needs are three rules: slots to bind (a map
# has keys, not slots), a place the freeze can spell (a call result is no place, and a computed
# index would move), and a place this scope may write — each round writes through it.
reject for-mut-over-a-map E3163 'has no slots to bind' <<'EOF'
fn main() {
	mut m: map[str, int] = {"a": 1}
	for mut k in m {
		print k
	}
}
EOF

reject for-mut-over-a-call-result E3164 'and this `call mk` is not one' seed-gap <<'EOF'
fn mk() -> list[int] {
	return [1, 2]
}

fn main() {
	for mut x in mk() {
		x = x + 1
	}
}
EOF

reject for-mut-over-an-immutable-list E3006 'cannot assign to `xs`' seed-gap <<'EOF'
fn main() {
	xs := [1, 2]
	for mut x in xs {
		x = 0
	}
	print xs.len()
}
EOF

# `m[k] = v` INSERTS when `k` is new, and whether it is new is a runtime fact — so inside
# the map's own loop the whole form is refused. The LIST spelling of the same syntax stays
# legal there (`xs[0] = 9` moves no cursor), which is why the case pins the map.
reject map-index-assign-inside-its-own-for E3089 'cannot assign into' <<'EOF'
fn main() {
	mut m := {"a": 1}
	for k in m {
		m["b"] = 2
	}
	print(f"{m.len()}")
}
EOF

# AND THROUGH A PATH, which is the same collection reached by a longer name. What says two
# of them are one collection is that they are spelled the same way — not an aliasing
# analysis, which value semantics makes unnecessary, but the observation that one written
# path names one place. The three shapes are the three the chapter used to carry as its
# deviation: a mutating method, a rebind, and an index by a literal.
reject append-through-a-path-inside-its-own-for E3089 'cannot `append` to `p.xs`' seed-gap <<'EOF'
struct P {
	pub xs: list[int]
}

fn main() {
	mut p := P([1, 2, 3])
	for x in p.xs {
		p.xs.append(x)
	}
	print(f"{p.xs.len()}")
}
EOF

reject rebind-a-path-inside-its-own-for E3089 'cannot rebind `p.xs`' seed-gap <<'EOF'
struct P {
	pub xs: list[int]
}

fn main() {
	mut p := P([1, 2, 3])
	for x in p.xs {
		p.xs = [9]
		print x
	}
	print(f"{p.xs.len()}")
}
EOF

reject append-through-a-literal-index-inside-its-own-for E3089 'cannot `append` to `xs[0]`' seed-gap <<'EOF'
fn main() {
	mut xs: list[list[int]] = [[1, 2]]
	for x in xs[0] {
		xs[0].append(x)
	}
	print(f"{xs[0].len()}")
}
EOF

# AND HANDING IT OVER, which is the one spelling that leaves the loop's body. A `mut &` is a
# writable name for the caller's own storage, so passing the walked collection as one is a
# structural change whatever the callee does with it — and the rule stays local by refusing
# the BORROW, at the call, rather than by reading the callee.
reject borrow-the-walked-collection E3089 'cannot hand over a `mut &` to `xs`' seed-gap <<'EOF'
fn grow(mut &ys: list[int], v: int) {
	ys.append(v)
}

fn main() {
	mut xs := [1, 2, 3]
	for x in xs {
		grow(xs, x)
	}
	print(f"{xs.len()}")
}
EOF

# AND WHAT HOLDS IT. `p.xs` lives inside `p`, so a write to `p` is a write to the walked
# collection by a SHORTER name: a `mut &` to `p` lets the callee grow `p.xs`, and a rebind of
# `p` replaces it outright (#286). The rule is still one of spelling — a written path that is
# a proper prefix of the walked one — and the sentence names BOTH places, the one written and
# the one walked, which is what each case pins: a message that named only the walked
# collection would send the reader to a line that never mentions it.
#
# One case per way a holder is written. A case is `seed-gap` where the seed builds the program.
reject borrow-what-holds-the-walked-collection E3089 'cannot hand over a `mut &` to `p`: it holds `p.xs`' seed-gap <<'EOF'
struct Box {
	pub xs: list[int]
}

fn grow(mut &b: Box, v: int) {
	b.xs.append(v)
}

fn main() {
	mut p := Box([1, 2, 3])
	for x in p.xs {
		grow(p, x)
	}
	print(f"{p.xs.len()}")
}
EOF

# A `mut fn` receiver is the same borrow with the argument written before the dot, and it is
# answered in the borrow's sentence.
#
# NO `seed-gap` MARKER, AND THE SEED DOES NOT ENFORCE THIS EITHER: it refuses the DECLARATION
# ("a `mut fn` method's receiver is not yet written back to the caller"), so it says no for a
# reason that is not this rule, and a marker here would report a gap closed that never was.
reject mut-fn-on-what-holds-the-walked-collection E3089 'cannot hand over a `mut &` to `p`: it holds `p.xs`' <<'EOF'
struct Box {
	pub xs: list[int]
}

impl Box {
	mut fn grow(v: int) {
		this.xs.append(v)
	}
}

fn main() {
	mut p := Box([1, 2, 3])
	for x in p.xs {
		p.grow(x)
	}
	print(f"{p.xs.len()}")
}
EOF

reject rebind-what-holds-the-walked-collection E3089 'cannot rebind `p`: it holds `p.xs`' seed-gap <<'EOF'
struct Box {
	pub xs: list[int]
}

fn main() {
	mut p := Box([1, 2, 3])
	for x in p.xs {
		p = Box([x, x])
	}
	print(f"{p.xs.len()}")
}
EOF

# A holder need not be a struct: `xs` holds `xs[0]`, and growing the outer list may move the
# inner one the cursor is in. The built-in method is refused where a user's `mut fn` is.
reject append-to-what-holds-the-walked-collection E3089 'cannot `append` to `xs`: it holds `xs[0]`' seed-gap <<'EOF'
fn main() {
	mut xs: list[list[int]] = [[1, 2]]
	for x in xs[0] {
		xs.append([x])
	}
	print(f"{xs.len()}")
}
EOF

# And the holder is whatever prefix was WRITTEN, not the root of the path: handing over
# `o.inner` is named as `o.inner`, so the sentence is true of the line it points at.
reject borrow-a-nested-holder-of-the-walked-collection E3089 'cannot hand over a `mut &` to `o.inner`: it holds `o.inner.xs`' seed-gap <<'EOF'
struct In {
	pub xs: list[int]
}

struct Out {
	pub inner: In
}

fn tweak(mut &i: In, v: int) {
	i.xs.append(v)
}

fn main() {
	mut o := Out(In([1, 2, 3]))
	for x in o.inner.xs {
		tweak(o.inner, x)
	}
	print(f"{o.inner.xs.len()}")
}
EOF

# The freeze is the loop's OWN collection and nothing wider: appending to a DIFFERENT
# collection while reading `xs` is the accumulation idiom the spec itself recommends, so
# it is asserted to stay accepted right beside the rules that could over-reach into it.
cat >"$tmp/append-to-a-different-collection.zg" <<'EOF'
fn main() {
	mut xs := [1, 2, 3]
	mut out: list[int] = []
	for x in xs {
		out.append(x)
	}
	print(f"{out.len()}")
}
EOF
if "$ZERG" build --emit bin -o "$tmp/append-to-a-different-collection.bin" "$tmp/append-to-a-different-collection.zg" >/dev/null 2>&1; then
	pass=$((pass + 1))
else
	echo "FROZEN    append-to-a-different-collection — the freeze over-reached into the accumulation idiom the spec blesses"
	fail=$((fail + 1))
fi

# And the same edge one step in: a DIFFERENT collection may wear the SAME NAME. A plain `:=`
# is shadowable (GRAMMAR group 4 exempts only `const`), so a body declaring its own `xs`
# inside `for x in xs` names a second collection — and a freeze keyed on the spelling
# refused an append to it, in a sentence that was not true of that `xs`. The case above
# could not see it, because it only ever appends to another NAME. The seed accepts this and
# prints 2 2 2.
cat >"$tmp/append-to-a-shadowing-binding.zg" <<'EOF'
fn main() {
	mut xs: list[int] = [1, 2, 3]
	for x in xs {
		mut xs: list[str] = ["a"]
		xs.append("b")
		print(f"{xs.len()}")
	}
}
EOF
if "$ZERG" build --emit bin -o "$tmp/append-to-a-shadowing-binding.bin" "$tmp/append-to-a-shadowing-binding.zg" >/dev/null 2>&1; then
	pass=$((pass + 1))
else
	echo "FROZEN    append-to-a-shadowing-binding — the freeze matched a NAME, not the loop's binding"
	fail=$((fail + 1))
fi

# The holder rule has the same two edges, and each is asserted to stay accepted. A holder is
# a PREFIX of the walked path and nothing beside it: another struct of the same type, a
# sibling collection in the same struct and a scalar field of it are all written through a
# `mut &` here while `p.xs` is walked, and none of them holds `p.xs`. A rule that froze the
# root name `p` instead of the prefix would refuse the last two. The seed builds it.
cat >"$tmp/borrow-beside-the-walked-collection.zg" <<'EOF'
struct Box {
	pub xs: list[int]
	pub seen: list[int]
	pub n: int
}

fn grow(mut &b: Box, v: int) {
	b.xs.append(v)
}

fn keep(mut &ys: list[int], v: int) {
	ys.append(v)
}

fn bump(mut &n: int) {
	n = n + 1
}

fn main() {
	mut p := Box([1, 2, 3], [], 0)
	mut q := Box([7], [], 0)
	for x in p.xs {
		grow(q, x)
		keep(p.seen, x)
		bump(p.n)
	}
	print(f"{p.xs.len()} {q.xs.len()} {p.seen.len()} {p.n}")
}
EOF
if "$ZERG" build --emit bin -o "$tmp/borrow-beside-the-walked-collection.bin" "$tmp/borrow-beside-the-walked-collection.zg" >/dev/null 2>&1; then
	pass=$((pass + 1))
else
	echo "FROZEN    borrow-beside-the-walked-collection — the freeze reached a place that does not hold the walked collection"
	fail=$((fail + 1))
fi

# And a body's own `p` is a different holder wearing the same name. It is a different TYPE
# with a differently named field, so nothing about it could be mistaken for the walked `p.xs`
# except the spelling of its root. The seed builds it.
cat >"$tmp/borrow-a-shadowing-holder.zg" <<'EOF'
struct Box {
	pub xs: list[int]
}

struct Crate {
	pub ys: list[str]
}

fn grow(mut &c: Crate, v: str) {
	c.ys.append(v)
}

fn main() {
	mut p := Box([1, 2, 3])
	for x in p.xs {
		mut p := Crate(["a"])
		grow(p, f"{x}")
		print(f"{p.ys.len()}")
	}
}
EOF
if "$ZERG" build --emit bin -o "$tmp/borrow-a-shadowing-holder.bin" "$tmp/borrow-a-shadowing-holder.zg" >/dev/null 2>&1; then
	pass=$((pass + 1))
else
	echo "FROZEN    borrow-a-shadowing-holder — the freeze matched a holder's NAME, not the loop's binding"
	fail=$((fail + 1))
fi

# --- `const` is shadow-proof, in BOTH directions ----------------------------------
#
# GRAMMAR group 4: a `const` binding is immutable and SHADOW-PROOF — no later binding may
# take its name, and it may not itself take a name a visible binding holds. Neither
# direction used to be checked: `k := 2` in a block under `const k := 1` compiled and
# printed 2, silently, which is the exact answer the keyword exists to rule out. The
# negative half — a plain `:=` may still be shadowed and `mut n := n` still works — is
# pinned by the corpus (const_shadow_allowed), because a program that must COMPILE belongs
# there, not here.

reject shadow-a-const-from-an-inner-block E3054 <<'EOF'
const k := 1

fn main() {
	if true {
		k := 2
		print k
	}
}
EOF

# a LOOP VARIABLE is a binding too. The rule rides c_add_var — the one gate every
# name-introducing site enters the environment through — because D103 desugars this loop
# to a core form that CONTAINS a binding: refusing the desugared program and accepting the
# surface one would break `make desugar`'s contract that the two behave the same, and the
# seed refuses the surface form as well.
reject loop-variable-takes-a-const-name E3054 <<'EOF'
const k := 1

fn main() {
	for k in 0..3 {
		print k
	}
}
EOF

reject const-shadowing-an-outer-binding E3055 <<'EOF'
fn main() {
	x := 1
	if true {
		const x := 2
		print x
	}
	print x
}
EOF

# the SAME-block collision is one mistake and gets one message — the const one, whose
# advice is right. The redeclaration message says "an inner block may shadow it", which is
# exactly what a `const` does not allow.
reject const-collision-in-the-same-block E3054 <<'EOF'
fn main() {
	const k := 1
	k := 2
	print k
}
EOF

# a match ARM's bind is registered up to three times — condition, body, and the body's
# type inference — so this one mistake used to collect SIX findings, one per pass, all
# identical. One mistake earns one message (chk_at_place drops an exact repeat), which is
# what `one-finding` pins; the place is the whole STATEMENT's, the SAt marker's
# documented grain, so the arm itself is not pointed at and this case does not claim it.
reject const-rebound-by-a-match-arm E3054 one-finding <<'EOF'
const v := 1

enum E {
	A(int)
	B
}

fn main() {
	e := E.A(7)
	x := match e { E.A(v) => v  E.B => 0 }
	print x
}
EOF

# a `select` ARM's receive binding is a binding too, and it was the one name-introducing
# site in the language that did not go through c_add_var: it wrote the environment's
# columns out by hand, so it asked neither this rule nor the substitution rule beside it.
# Its real cost was worse than a missed refusal — one of the eight columns was left off
# and every later binding read the wrong row of it — but this is the half a gate can see.
reject const-rebound-by-a-select-arm E3054 <<'EOF'
fn gen(out: chan[int]<-) {
	out <- 1
}

fn main() {
	const v := 9
	a := chan[int](1)
	spawn gen(a)
	select {
		v := <-a => print v
	}
	print v
}
EOF

# --- the top level is immutable in safe code --------------------------------------
#
# docs/runtime/package.md: a top-level binding may not be `mut` outside a module-level
# `unsafe { … }` group. The declaration used to be dropped by the parser's top-level skip,
# which split the mistake into two wrong answers: unused, the program compiled; used,
# every use site said `undefined name` about a name the program plainly declares. Inside
# the group the same spelling IS the language's mutable global — the corpus case
# unsafe_group_mut pins that half, so the refusal here cannot leak into the group without
# a gate noticing from both sides.

reject top-level-mut-in-safe-code E3056 <<'EOF'
mut counter := 0

fn main() {
	print "ok"
}
EOF

reject top-level-pub-mut E3056 <<'EOF'
pub mut counter := 0

fn main() {
	print "ok"
}
EOF

# A USED `mut` global earns exactly ONE finding, at the declaration — the name stays
# resolvable and writable on purpose, so the program is told the one line to fix rather
# than a second `undefined name` or `cannot assign` at every use site. `at=` and
# `one-finding` are those two claims as markers; the case used to fork the helper's first
# half by hand, and the fork silently lost the cache, cc-shape and seed assertions.
reject top-level-mut-that-is-used E3056 at=1:1 one-finding <<'EOF'
mut counter := 0

fn main() {
	counter = counter + 1
	print counter
}
EOF

# A STATEMENT inside the group is ill-formed, not a nop: GRAMMAR#unsafe-item derives
# `unsafe-item ::= decorated-decl | binding` and nothing else, and the top level's
# statement fallback must not bless code into an unsafe CONTEXT nobody runs. Before the
# group's contents were parsed at all, this was dropped one token at a time — the same
# shredder that ate the group's `mut` bindings — so the case pins the refusal that
# replaced the silence.
reject statement-in-unsafe-group E2022 <<'EOF'
unsafe {
	print "hello"
}

fn main() {
	print "ok"
}
EOF

# THE GROUP HAS TO END. The context was tracked as loop state that nothing checked at
# `Eof`, so a missing `}` left every declaration below it inside the group — and this
# program built, ran and printed 1: `counter` became the language's mutable global and
# chk_top_muts' refusal, the whole reason the flag exists, was switchable by a typo with
# no diagnostic anywhere. The place is the `unsafe` that was never closed, which is where
# the reader has to go, so `at=` pins it rather than accepting an answer at the last line.
reject unsafe-group-never-closed E2024 at=1:1 <<'EOF'
unsafe {
	fn raw() -> int { return 1 }

mut counter := 0

fn main() {
	counter = counter + raw()
	print counter
}
EOF

# `unsafe-item ::= decorated-decl | binding` derives no GROUP, so a group inside a group is
# not a form. It used to nest, which is the other half of the same counter: the inner `}`
# closed the outer one as far as it could tell, leaving the tail of the file outside a
# context the reader thinks it is in.
reject unsafe-group-nested E2021 at=2:2 <<'EOF'
unsafe {
	unsafe {
		mut counter := 0
	}
}

fn main() {
	print "ok"
}
EOF

# A `fn` DECLARED IN THE GROUP IS AN UNSAFE FN, and GRAMMAR group 12 says what that buys:
# "a `fn` is an unsafe fn (unsafe throughout its body, callable only from unsafe)". The
# group was built for its `mut` bindings — the language's only mutable global — and the
# `fn` beside them came along accepted and callable from anywhere, so a safe `main` could
# reach straight into the one context the compiler makes no guarantee about, with no
# diagnostic. That is the trust boundary the keyword exists to draw, erased silently.
#
# The seed refuses both of these by not parsing a module-level group at all, which is its
# own contract (src/bootstrap/README.md) and not a gap in this rule.
reject unsafe-group-fn-called-from-safe E3083 'only from unsafe — calling it from safe code is what the group is there to prevent' <<'EOF'
unsafe {
	fn poke() -> int {
		return 7
	}
}

fn main() {
	print poke()
}
EOF

# THE SAME RULE THROUGH A VALUE, which is where the marker had to become part of the TYPE.
# Binding the name is ordinary code now — an unsafe function is storable, which is what makes
# a table of them writable at all — and the value it binds is an `unsafe fn(…)`, so the CALL
# one line later is the checked thing. Before the type could carry the marker, the value
# became a plain `fn` and the rule had nothing left to read, which is why the NAME was refused
# instead.
reject unsafe-fn-called-through-a-value E3149 'this value is an `unsafe fn() -> int`' <<'EOF'
unsafe {
	fn poke() -> int {
		return 7
	}
}

fn main() {
	f := poke
	print f()
}
EOF

# AND THE THIRD SPELLING — a method. GRAMMAR#fn-decl puts the marker in one place and
# GRAMMAR#impl-item takes a fn-decl, so an `unsafe fn` method carries what the other two carry;
# what makes this a case and not a repetition is WHERE the rule is asked. A declared method is
# lowered down a path of its own, and a rule enforced at one of a form's spellings is one
# spelling away from meaning nothing — which is what E9109 was hiding: the form was refused, so
# nobody could find out that the call site had no rule.
#
# THE `impl` SITS IN A GROUP because there is no `unsafe fn` any more (#182). The method is
# unsafe by being declared in one, which is the only spelling left, and the caller rule reads
# the same `in_unsafe` it always did.
reject unsafe-method-called-from-safe-code E3083 '`B.peek` is declared inside a module-level' <<'EOF'
struct B {
	pub n: int
}

unsafe {
	impl B {
		fn peek() -> int {
			return this.n
		}
	}
}

fn main() {
	b := B(7)
	print b.peek()
}
EOF

# --- destructuring targets (GRAMMAR#bind-target, GRAMMAR#assign-target) --------------
#
# A target is not a pattern: `match` asks whether a value has a shape and a destructuring
# binding is TOLD it. That is the whole of what these rules come to — a leaf that tests has no
# meaning where nothing can fail, and a shape written against the wrong type is wrong at the
# place it is written rather than at the arm it did not take.
#
# THE STRUCT SHAPE'S THREE RULES ARE THE MATCH ARM'S. GRAMMAR derives one `struct-pat` and puts
# it in two positions, so `Q{x} := p` meets the same E4085 that `Q{x} => …` does — which it did
# not, for as long as the rule lived inside the pattern walk.

reject a-destructuring-leaf-that-is-not-a-name E2054 'a destructuring target needs a name' <<'EOF'
fn main() {
	t := (1, 2)
	(1, b) := t
	print b
}
EOF

reject a-rest-that-is-not-last-in-a-target E2088 'so it comes last' <<'EOF'
struct P {
	pub x: int
	pub y: int
}

fn main() {
	p := P(1, 2)
	P{.., x} := p
	print x
}
EOF

reject a-destructuring-assignment-leaf-that-is-not-a-place E3002 'is not a place' <<'EOF'
fn main() {
	mut b := 0
	t := (1, 2)
	(b + 1, b) = t
	print b
}
EOF

reject a-struct-target-naming-the-wrong-type E4085 'a struct pattern names `Q`' seed-gap <<'EOF'
struct P {
	pub x: int
}

fn main() {
	p := P(1)
	Q{x} := p
	print x
}
EOF

reject a-struct-target-that-names-no-such-field E4086 'has no field' <<'EOF'
struct P {
	pub x: int
}

fn main() {
	p := P(1)
	P{nope, ..} := p
	print nope
}
EOF

reject a-struct-target-missing-a-field-and-a-rest E4087 'does not name `y`' seed-gap <<'EOF'
struct P {
	pub x: int
	pub y: int
}

fn main() {
	p := P(1, 2)
	P{x} := p
	print x
}
EOF

reject a-tuple-target-wider-than-its-value E3074 'has no `.2`' <<'EOF'
fn main() {
	t := (1, 2)
	(a, b, c) := t
	print a
}
EOF

# --- associated fns (GRAMMAR#impl-decl) ---------------------------------------------
#
# An INHERENT `impl` holds both — *a named constructor `User.from_json(…)` (an associated fn, no
# `this`) or a private method `u.recompute()` (uses `this`)* — and the body is what tells them
# apart, because the language gives no other spelling. They share one namespace, so the two
# refusals below are one rule from its two sides: each names what the declaration IS and how the
# other spelling would read.

reject a-method-reached-through-its-type E3151 '`twice` is a METHOD of `P` — its body uses `this`' <<'EOF'
struct P {
	pub x: int
}

impl P {
	fn twice() -> int {
		return this.x * 2
	}
}

fn main() {
	print P.twice()
}
EOF

# A SPEC impl's member is a method whatever its body reads (docs/core/specs.md: only `fn This.f`
# declares an associated fn), so its reason is the spec's and never a `this` it did not write.

reject a-spec-member-reached-through-its-type E3151 'member of the spec `Shape`' <<'EOF'
spec Shape {
	fn helper(v: int) -> int
}

struct Sq {
	pub n: int
}

impl Shape for Sq {
	fn helper(v: int) -> int {
		return v + 1
	}
}

fn main() {
	print Sq.helper(1)
}
EOF

# A RENDERING override is the language's own requirement written in an inherent `impl`
# (docs/runtime/format.md), a method for the same reason, so its body is not the reason either.

reject a-rendering-override-reached-through-its-type E3151 'is a rendering override' <<'EOF'
struct P {
	pub x: int
}

impl P {
	fn display() -> str {
		return "p"
	}
}

fn main() {
	print P.display()
}
EOF

reject an-associated-fn-reached-through-an-instance E3152 'is an ASSOCIATED FN of `P`' seed-gap <<'EOF'
struct P {
	pub x: int
}

impl P {
	fn make(v: int) -> P {
		return P(v)
	}
}

fn main() {
	p := P(1)
	q := p.make(2)
	print q.x
}
EOF

reject a-type-that-declares-no-such-name E3150 'declares no `nope`' <<'EOF'
struct P {
	pub x: int
}

impl P {
	fn make(v: int) -> P {
		return P(v)
	}
}

fn main() {
	print P.nope(1).x
}
EOF

# A GENERIC fn is told apart by the same body, and both refusals hold for it. The instance used
# to be solved as the first argument of every generic fn of an impl, so `p.wrap(9)` answered
# `Maybe[P]` and reported arity against an argument nobody wrote — and `P.pick(1)` said the type
# declares no `pick`.

reject a-generic-associated-fn-reached-through-an-instance E3152 'is an ASSOCIATED FN of `P`' <<'EOF'
struct P {
	pub x: int
}

impl P {
	fn wrap[U](v: U) -> list[U] {
		return [v]
	}
}

fn main() {
	p := P(1)
	print p.wrap(9).len()
}
EOF

# ON A GENERIC RECEIVER the type is written BARE: a postfix `[…]` is an index, so the spelling
# the refusal hands back is `Box.make(…)` and never `Box[int].make(…)`, which is no form at all.
reject an-associated-fn-of-a-generic-type-reached-through-an-instance E3152 'reached through the type (`Box.make(…)`)' <<'EOF'
struct Box[T] {
	pub v: T
}

impl[T] Box[T] {
	fn make(v: T) -> Box[T] {
		return Box(v)
	}
}

fn main() {
	b := Box(1)
	print b.make(2).v
}
EOF

reject a-generic-method-reached-through-its-type E3151 'is a METHOD of `P`' <<'EOF'
struct P {
	pub x: int
}

impl P {
	fn pick[U](v: U) -> U {
		print this.x
		return v
	}
}

fn main() {
	print P.pick(1)
}
EOF

# NAMED WITHOUT A CALL, an associated fn is a value (docs/code/functions.md), and each refusal is
# the call's own rule met without the call: a method has no receiver to be bound to, and a
# generic fn is not a value until a call's arguments decide its parameters.

reject a-method-named-through-its-type-without-a-call E3151 '`twice` is a METHOD of `P`' <<'EOF'
struct P {
	pub x: int
}

impl P {
	fn twice() -> int {
		return this.x * 2
	}
}

fn main() {
	f := P.twice
	print f()
}
EOF

reject a-generic-associated-fn-named-without-a-call E4009 '`P.wrap` is named without one' <<'EOF'
struct P {
	pub x: int
}

impl P {
	fn wrap[U](v: U) -> list[U] {
		return [v]
	}
}

fn main() {
	f := P.wrap
	print f(1).len()
}
EOF

# ONE THAT WRITES THE TYPE'S PARAMETER needs a call to solve it, and a declared binding does not
# stand in for one — as `f: fn (int) -> int = id` does not for a generic `fn`.
reject a-generic-types-fn-named-without-a-call E4009 '`Box.make` is named without one' <<'EOF'
struct Box[T] {
	pub v: T
}

impl[T] Box[T] {
	fn make(v: T) -> Box[T] {
		return Box(v)
	}
}

fn main() {
	f: fn (int) -> Box[int] = Box.make
	print f(3).v
}
EOF

# --- an array length that names a constant (GRAMMAR#array-type) ----------------------
#
# The length is part of the TYPE, so `[int; N]` and `[int; 4]` have to be ONE type wherever two
# types meet — which is why the name is resolved over the whole program before anything compares
# them, and why what a name may be is exactly what this build can FOLD.

reject an-array-length-naming-nothing E3153 'no compile-time constant this build can FOLD' <<'EOF'
fn main() {
	xs: [int; NOPE] = [0; 2]
	print xs.len()
}
EOF

reject an-array-length-naming-a-constant-that-is-a-call E3153 'no compile-time constant this build can FOLD' <<'EOF'
fn g() -> int {
	return 2
}

const N: int = g()

fn main() {
	xs: [int; N] = [0; 2]
	print xs.len()
}
EOF

# --- an `impl` on a type reached through an import (GRAMMAR#impl-decl) ---------------
#
# The target is a `type` and GRAMMAR#base-type derives a dotted name, so `impl Show for
# shape.P` is a form — and the name it resolves to is the BARE one, because every module of a
# program flattens into one namespace here and two modules declaring one type name is E3078.
#
# WHAT THAT LEAVES IS TWO QUESTIONS THE REFUSAL WAS HIDING. The qualifier is a claim about
# which module the type came from, and it joins the list every other type position's qualifier
# joins — so an invented one is `undefined name`, the same sentence a type position gives. And
# an INHERENT impl has no spec whose module could own it, so it belongs with the type: that is
# the orphan rule with one of its two owners missing, and it was unreachable while the dotted
# target was refused.

reject an-impl-target-through-a-module-that-is-not-imported E3069 'undefined name `bogus`' seed-gap <<'EOF'
struct P {
	pub x: int
}

spec Show {
	fn show() -> int
}

impl Show for bogus.P {
	fn show() -> int {
		return this.x
	}
}

fn main() {
	print 1
}
EOF

# --- a top-level annotation is honoured --------------------------------------------
#
# `answer: bool = 42` used to compile: the top level inferred from the value and silently
# discarded the annotation, so the program got an int named answer — an annotation the
# compiler does not check is a comment. The positive half (the annotation DECIDING the
# type, `half: float = 1` printing 0.5 for `half / 2`) is the corpus case topconst_typed.
reject top-level-annotation-mismatch E3033 'cannot bind int to a bool binding' at=1:1 seed-gap <<'EOF'
answer: bool = 42

fn main() {
	print answer
}
EOF

# A finding INSIDE a module constant's initializer sits at the declaration, with a file. A
# module constant belongs to no function, so no SAt marker ever covers its value: the
# emitter used to clear the statement marker's path around the initializer walk (for the
# visibility rule's sake) and a rule firing in there reported a bare `line:col` — the line
# a STALE marker still held, near some use inside `main`. `at=1:1` is the whole claim:
# the constant's own place, not a marker left over from whatever was emitted before it.
reject const-initializer-reports-the-declaration E3043 'operator `+` takes numeric operands' at=1:1 <<'EOF'
const answer := 1 + "s"

fn main() {
	print 1
}
EOF

# --- `pub` binds to a declaration ---------------------------------------------------
#
# `pub` is a visibility flag on the declaration that follows it. The parser used to read
# it in a second, hand-copied dispatch that fell off its end silently — `pub impl` dropped
# the `pub` on the floor and picked the `impl` up as if the marker were never written.
# There is now ONE dispatch, and a form that takes no `pub` (GRAMMAR derives none for an
# `import`, an `impl`, an `init()`, a decorator, an `unsafe { … }` group, or a statement)
# says so by name — and every one of them says WHERE, at the declaration's own first
# token. `at=` pins that: the place must be the marker the reader wrote, not wherever the
# parser happened to stop.
#
# ONE ARM PER FORM, because the dispatch is a chain and a form that takes no `pub` is
# exactly a form whose arm has to say so; a case for one of them proves nothing about the
# next. These are the six.

reject pub-on-an-impl-block E2017 at=9:1 <<'EOF'
spec S {
	fn f() -> int
}

struct A {
	pub x: int
}

pub impl S for A {
	fn f() -> int {
		return 1
	}
}

fn main() {
	print "ok"
}
EOF

reject pub-before-a-statement E2023 at=1:1 <<'EOF'
pub 42

fn main() {
	print "ok"
}
EOF

reject pub-on-an-import E2015 at=1:1 <<'EOF'
pub import "io"

fn main() {
	print "ok"
}
EOF

reject pub-on-init E2016 at=1:1 <<'EOF'
pub init() {
	print "ok"
}

fn main() {
	print "ok"
}
EOF

reject pub-before-a-decorator E2018 at=1:1 <<'EOF'
pub #[derive(Eq)]
struct A {
	pub x: int
}

fn main() {
	print "ok"
}
EOF

# --- one decorator per item, and which decorators lead a statement -------------------
#
# A decorator may lead a STATEMENT now (GRAMMAR#statement), which is what `#[allow(…)]` is
# for. That makes `#[derive(Eq)]` above a statement SYNTACTICALLY legal and semantically
# nothing, so it owes its own refusal — a decorator changes what a declaration means, and
# there is no declaration in a body for one to change.
#
# It is a rejection rather than a refusal: no future feature makes `#[derive]` on a binding
# mean something. The seed refuses it too, by not reading a decorator inside a body at all.
reject derive-leading-a-statement E2062 '`#[derive(Eq)]`' at=2:2 <<'EOF'
fn main() {
	#[derive(Eq)]
	n := 1
	print n
}
EOF

# `#[test]` gets the sentence about a `fn`, not the derive's about a type — the same split
# E2066 makes one position up, and the reason is the same: advice for the other decorator is
# advice the reader cannot act on.
reject test-leading-a-statement E2062 '`#[test]`' at=2:2 <<'EOF'
fn main() {
	#[test]
	n := 1
	print n
}
EOF

# `#[bench]` is the third decorator about a `fn`, and above a statement it gets the sentence
# `#[test]` does rather than the unknown-decorator one it had before it was built.
reject bench-leading-a-statement E2062 '`#[bench]`' at=2:2 <<'EOF'
fn main() {
	#[bench]
	n := 1
	print n
}
EOF

# ONE DECORATOR PER ITEM. Stacking parsed in both compilers and said exactly what the comma
# list says — two spellings for one thing, which is what `zerg fmt` exists to remove and what
# it cannot remove once both are legal.
reject stacked-decorators-on-a-declaration E2063 at=2:1 <<'EOF'
#[derive(Eq)]
#[obj]
spec Draw {
	fn draw() -> str
}

fn main() {
	print "ok"
}
EOF

# and in the position that opened this: `#[allow]` puts nothing on the pending list, so a
# stack that began with one would have read as no decorator at all without a flag of its own
reject stacked-decorators-on-a-statement E2063 at=3:2 <<'EOF'
fn main() {
	#[allow(L103)]
	#[allow(L104)]
	n := 1
	print n
}
EOF

# `#[allow]` NAMES THE CODES IT SUPPRESSES. With none it suppresses nothing while reading as
# though it did — E2069's argument for `#[derive]`, one decorator over.
reject an-allow-with-no-codes E2064 at=2:4 <<'EOF'
fn main() {
	#[allow]
	n := 1
	print n
}
EOF

reject pub-on-an-unsafe-group E2020 at=1:1 <<'EOF'
pub unsafe {
	mut counter := 0
}

fn main() {
	print "ok"
}
EOF

# --- an import binds a namespace, and the prefix is real -----------------------------
#
# GRAMMAR#import-stmt: an `import` BINDS A NAMESPACE — the `as` alias, else the path's last
# segment — and the bound name lives in the one value namespace, "so colliding with a local
# name is an error". Neither half was checked.
#
# The prefix was not read AT ALL. A qualified name flattened to its last identifier and that
# identifier was looked up in the one program-wide function space, so with `util/text`
# imported, `bogus.text.shout(…)` and `util.shout(…)` compiled, linked and ran — the first
# naming nothing whatever, the second naming a directory. Every case below built a working
# binary before this branch, which is why they are here and not next door: none of them is a
# form this compiler had not got to, and no future feature makes any of them legal.
#
# The seed has said `undefined name` to all four of them since it was written. That is the
# reason reject-check makes it the oracle, said once more.

# AN UNDEFINED NAME INDEXED AND THEN CALLED is the same finding, at any index (#355). The call
# inferred its callee, found no type, and reported _E4101 `index` is a ? and this calls it_ —
# the node's kind and an unresolved type, where every other spelling of the mistake names it.
# The bound twin is E4101 still, and its sentence names no node kind and no `?`.
reject an-undefined-name-indexed-and-called E3069 'undefined name `nope`' <<'EOF'
fn main() {
	print nope[0](1)
}
EOF

reject an-undefined-name-indexed-by-a-name-and-called E3069 'undefined name `nope`' <<'EOF'
fn main() {
	i := 0
	print nope[i](1)
}
EOF

reject an-undefined-name-indexed-by-an-expression-and-called E3069 'undefined name `nope`' <<'EOF'
fn main() {
	i := 0
	print nope[i + 0](1)
}
EOF

reject a-bound-element-that-is-not-a-function-called E4101 'this callee is a int, and a callee that is not a name' <<'EOF'
fn main() {
	fs := [1]
	i := 0
	print fs[i](1)
}
EOF

reject an-invented-namespace-prefix E3069 'undefined name `bogus`' <<'EOF'
import "./util/text"

fn main() {
	print bogus.text.shout("x")
}
--- util/text/mod.zg
pub fn shout(s: str) -> str {
	return s + "!"
}
EOF

reject a-path-segment-is-not-a-namespace E3069 'undefined name `util`' <<'EOF'
import "./util/text"

fn main() {
	print util.shout("z")
}
--- util/text/mod.zg
pub fn shout(s: str) -> str {
	return s + "!"
}
EOF

# TWO SINGLE-FILE MODULES IN ONE DIRECTORY ARE TWO MODULES. `lib/a.zg` and `lib/b.zg` are
# reached by `./lib/a` and `./lib/b` — independent modules that happen to share a directory,
# which is exactly the shape `src/stdlib` has fifteen of — and `b` here calls `a`'s
# module-private `secret()` with no import and no `pub`.
#
# It COMPILED AND PRINTED 42. The module a declaration belonged to was `dirname` of its path,
# so every file of a directory was one module to every visibility rule, and the whole of
# `io`'s private surface was reachable from `strings`. The seed refuses it — placelessly, as
# "undefined function" — which is how the gap was measured. #36.
reject two-single-file-modules-in-one-directory E3001 'is not a public member of' <<'EOF'
import (
	"./lib/a"
	"./lib/b"
)

fn main() {
	print b.peek()
}
--- lib/a.zg
fn secret() -> int {
	return 42
}

pub fn shown() -> int {
	return secret()
}
--- lib/b.zg
pub fn peek() -> int {
	return secret()
}
EOF

# THE NAMING HOLE IS NOT THE VISIBILITY HOLE, and this is the case that tells them apart.
# `hidden` is module-private, and the visibility rule caught it — through the invented
# prefix, reporting "`hidden` is not a public member of module `text`" about a module the
# program never named here. The right answer is about `bogus`, and it is now the only one.
reject an-invented-prefix-onto-a-private-member E3069 'undefined name `bogus`' <<'EOF'
import "./caller"

fn main() {
	print caller.go()
}
--- caller/mod.zg
import "/util/text"

pub fn go() -> str {
	return bogus.hidden()
}
--- util/text/mod.zg
fn hidden() -> str {
	return "private"
}
EOF

# A MEMBER OF ANOTHER MODULE, reached through a prefix that does not declare it. `a` declares
# `helper`, `COUNT` and `Box`; `b` declares none of them, and all three printed `a`'s answer.
#
# THE PREFIX DECIDED NOTHING. Every module flattens into one program-wide space, so the member
# was looked up there and the qualifier was never compared against where the declaration came
# from — `emit.zg` had deleted the column that would have said (`ns_mods`, "deleted as
# unread"). It is readable again only since #36: a module's identity is the import path it was
# reached by, so what the import wrote and what the loader recorded are the same string.
#
# Four cases and not one, because four paths resolve a qualified name and they used to
# disagree: a call, a module constant, a type used as its constructor, and a type POSITION.
reject a-function-of-another-module E3084 'module `b` has no `helper`' <<'EOF'
import (
	"./a"
	"./b"
)

fn main() {
	print b.helper()
}
--- a/mod.zg
pub fn helper() -> str {
	return "A"
}
--- b/mod.zg
pub fn other() -> int {
	return 1
}
EOF

reject a-constant-of-another-module E3084 'module `b` has no `COUNT`' <<'EOF'
import (
	"./a"
	"./b"
)

fn main() {
	print b.COUNT
}
--- a/mod.zg
pub COUNT := 7
--- b/mod.zg
pub fn other() -> int {
	return 1
}
EOF

reject a-type-of-another-module E3084 'module `b` has no `Box`' <<'EOF'
import (
	"./a"
	"./b"
)

fn main() {
	print b.Box(1).v
}
--- a/mod.zg
pub struct Box {
	pub v: int
}
--- b/mod.zg
pub fn other() -> int {
	return 1
}
EOF

# THE TYPE POSITION IS THE FOURTH, and it needed the parser to write down WHICH type a
# qualifier stood in front of. It recorded that one was typed and where — enough for the
# no-transitivity rule — and not what it qualified, so `p: b.Box` was a `b.` nobody could
# compare against `Box`'s module.
reject a-type-position-qualified-by-another-module E3084 'module `b` has no `Box`' <<'EOF'
import (
	"./a"
	"./b"
)

fn main() {
	p: b.Box = a.Box(4)
	print p.v
}
--- a/mod.zg
pub struct Box {
	pub v: int
}
--- b/mod.zg
pub fn other() -> int {
	return 1
}
EOF

# AN INVENTED QUALIFIER IN A TYPE POSITION was DISCARDED, and the program ran. The expression
# side has always called `bogus` an undefined name; a type position asked a weaker question
# about the same text, dropped the qualifier and resolved the last segment. Same rule, and now
# the same sentence.
reject an-invented-qualifier-in-a-type-position E3069 'undefined name `bogus`' <<'EOF'
struct Counter {
	pub n: int
}

fn main() {
	c: bogus.Counter = Counter(3)
	print c.n
}
EOF

# `spawn` and `defer` resolve a callee down their own path, so a rule the ordinary call
# enforces is one they get only by asking the same question — which is why this asks it
# once (c_ns_kind) and all three read the answer.
reject an-invented-prefix-in-a-defer E3069 'undefined name `bogus`' <<'EOF'
import "./util/text"

fn main() {
	defer bogus.shout("a")
	print text.shout("b")
}
--- util/text/mod.zg
pub fn shout(s: str) -> str {
	return s + "!"
}
EOF

# A REAL namespace and a member no module declares. It is the other half of the same
# resolution — the prefix resolved, the member did not — and it used to be three different
# answers depending on which shape asked: a placeless raise from a member read, "the method
# `nosuch` on a ?" from a call, and a not-built refusal from a `spawn`.
reject a-namespace-without-that-member E3084 <<'EOF'
import "./util/text"

fn main() {
	print text.nosuch("a")
}
--- util/text/mod.zg
pub fn shout(s: str) -> str {
	return s + "!"
}
EOF

# THE SAME MEMBER, ONE POSITION ALONG: the missing member is a method call's RECEIVER rather
# than the whole expression. `io.stdout.write(…)` is how a reader spells the stream surface
# docs/runtime/io.md marks `[not yet]`, and the answer was "the method `write` on a ?" — the
# fourth shape of the finding above, and the one that survived it, because the method path
# INFERS its receiver's type and never LOWERS it, so the receiver's own rule was never asked.
reject a-namespace-member-that-does-not-exist-as-a-receiver E3084 'has no `stdout`' <<'EOF'
import "io"

fn main() {
	io.stdout.write("x")
}
EOF

# TWO IMPORTS SHARING A LAST SEGMENT both bound `text`, and both answered through it: one
# namespace holding the union of two modules' members, with no diagnostic. GRAMMAR says
# `as` is "how two imports sharing a last segment coexist", which is only true if not
# renaming them is an error.
reject two-imports-sharing-a-last-segment E3085 'is already the namespace of' at=3:2 <<'EOF'
import (
	"./alt/text"
	"./util/text"
)

fn main() {
	print text.shout("a")
}
--- alt/text/mod.zg
pub fn whisper(s: str) -> str {
	return s + "..."
}
--- util/text/mod.zg
pub fn shout(s: str) -> str {
	return s + "!"
}
EOF

# AND THE COLLISION WITH A LOCAL NAME, which is the one GRAMMAR states outright. `text()`
# and `text.shout()` both worked, and which of the two a reader reached depended on whether
# they wrote a `(` or a `.`.
#
# IN THIS FILE, and the wording is the rule: an import binds the name into the importing
# FILE's namespace, so what can take it is what that file declares. Asked of the merged
# program it refused `import "atomic"` for the module's own `pub fn atomic` — a name reached
# as `atomic.atomic` and never bare from outside.
reject an-import-colliding-with-a-function E3085 'is already a function in this file' at=1:8 <<'EOF'
import "./util/text"

fn text() -> str {
	return "local"
}

fn main() {
	print text()
}
--- util/text/mod.zg
pub fn shout(s: str) -> str {
	return s + "!"
}
EOF

# A TEMPLATE IS A NAME AT THE TOP LEVEL even though it is not a function to lower, and this
# is the case that says which walk the rule reads. The import rule used to ask what a name
# is by re-walking the top-level lists of the program with its TEMPLATES ALREADY REMOVED, so
# a generic took an import's name in silence — while the identical non-generic pair above
# was refused. It reads the table c_build_top_names records now, and that walk runs over the
# whole program, templates and all, for exactly this reason.
reject an-import-colliding-with-a-generic-function E3085 'is already a function in this file' at=1:8 <<'EOF'
import "./util/text"

fn text[T](v: T) -> T {
	return v
}

fn main() {
	print text(1)
}
--- util/text/mod.zg
pub fn shout(s: str) -> str {
	return s + "!"
}
EOF

# EVERY FILE THAT DECLARES THE NAME, not the first one the walk records: the table used to
# keep one file per name, so an import in any OTHER declaring file was asked of the wrong one
# and went through. Two shapes, both in a module's second file. A plain `strconv` in a sibling
# file and a template in this one went quiet when the walk moved templates after plain
# functions (#388); two templates, one per file, never reached the rule at all.
reject an-import-beside-a-generic-a-sibling-declares-plain E3085 'is already a function in this file' <<'EOF'
import "./m"

fn main() {
	print m.go()
}
--- m/mod.zg
import pub "./one"
--- m/one.zg
import "strconv"

pub fn go() -> str {
	return strconv.to_string(1, 10)
}

fn strconv[T](x: T) -> T {
	return x
}
--- m/two.zg
fn strconv() -> int {
	return 3
}
EOF

reject an-import-beside-a-generic-a-sibling-also-declares E3085 'is already a function in this file' <<'EOF'
import "./m"

fn main() {
	print m.go()
}
--- m/mod.zg
import pub "./one"
import pub "./two"
--- m/one.zg
fn strconv[T](x: T) -> T {
	return x
}
--- m/two.zg
import "strconv"

pub fn go() -> str {
	return strconv.to_string(1, 10)
}

fn strconv[T](x: T) -> T {
	return x
}
EOF

# --- generics -----------------------------------------------------------------------
#
# Both of these were `refuse` cases until the forms they name were built. What is left when
# a form arrives is not nothing: it is the PROGRAM's own mistake, which is permanent and
# belongs here.

reject explicit-type-args-on-a-plain-fn E2035 <<'EOF'
fn id(x: int) -> int {
	return x
}

fn main() {
	print id[int](7)
}
EOF

# THE SAME TOKENS OVER A BINDING ARE AN INDEX (#308), so this is decided where the name can be
# looked up and no longer in the parser, which refused `fs[i](1)` along with it. What is held
# here is that the refusal survived the move: on a generic, which is the declaration the form
# was written for; inside a generic, where the type argument is a type parameter; and on a
# function indexed by a local. That last one differs from a program that builds by one line —
# a local list of the same name, which is a binding and shadows the function. The seed
# instantiates a generic from a written type argument, so the two on a generic are its gap.
reject explicit-type-args-on-a-generic E2035 'writes a call' seed-gap <<'EOF'
fn id[T](x: T) -> T {
	return x
}

fn main() {
	print id[int](7)
}
EOF

reject explicit-type-args-inside-a-generic E2035 'writes a call' seed-gap <<'EOF'
fn id[T](x: T) -> T {
	return x
}

fn wrap[T](x: T) -> T {
	return id[T](x)
}

fn main() {
	print wrap(3)
}
EOF

reject explicit-type-args-with-no-local-of-that-name E2035 'writes a call' <<'EOF'
fn fs(x: int) -> int {
	return x
}

fn main() {
	i := 0
	print fs[i](1)
}
EOF

# THE MULTI-ARGUMENT SHAPE, which never looked like an index at all — a comma is what
# settles the bracket. It is the same rule and it is refused in the same place.
reject explicit-type-args-multi E2035 seed-gap <<'EOF'
fn pairup[A, B](a: A, b: B) -> A {
	return a
}

fn main() {
	print pairup[str, int]("k", 9)
}
EOF

# A VALUE PARAMETER IS NOT PASSED AT THE CALL SITE either (GRAMMAR#generics): it is read from an
# argument's `[T; N]`, so a literal written in the brackets is the same written argument a type
# name is.
reject explicit-value-arg-on-a-generic E2035 'writes a call' <<'EOF'
fn width[N: int](xs: [int; N]) -> int {
	return N
}

fn main() {
	xs: [int; 2] = [1, 2]
	print width[2](xs)
}
EOF

# AND WHAT FILLS ONE IS A LENGTH. The three ways a call solves the one kind of parameter for the
# other: a length into a type parameter, a type into a value parameter, and a length into a value
# parameter whose type is not a whole number. Each makes the two kinds differ, so a check that
# confused them would let the wrong one through. The seed has no value parameter and builds the third, so it is
# its gap.
reject length-into-a-type-parameter E4010 'takes a type' <<'EOF'
fn count[T](xs: [int; T]) -> int {
	return 1
}

fn main() {
	xs: [int; 2] = [1, 2]
	print count(xs)
}
EOF

reject type-into-a-value-parameter E4010 'to the type `int`' <<'EOF'
fn count[N: int](x: N) -> int {
	return 1
}

fn main() {
	print count(3)
}
EOF

reject length-into-a-bool-value-parameter E4010 'fills only an `int`' seed-gap <<'EOF'
fn count[N: bool](xs: [int; N]) -> int {
	return 1
}

fn main() {
	xs: [int; 2] = [1, 2]
	print count(xs)
}
EOF

# A SPEC CARRIES BEHAVIOUR AND NOTHING ELSE (GRAMMAR#spec-member). These three were
# `NotImplemented` — a form this compiler had not built — and they are not: the grammar
# derives no member but a signature and a provided method, so an associated type, an
# associated value and anything else that is not one are what the language does not have.
#
# The third is the one that was not refused at all. `spec Buf { SIZE := 4096 }` was accepted
# in silence and the member vanished: no impl had to supply it, and nothing said so.
reject associated-type-in-a-spec E2011 seed-gap <<'EOF'
spec It {
	type Item

	fn get() -> int
}

fn main() {
	print 1
}
EOF

reject associated-value-in-a-spec E2008 seed-gap <<'EOF'
spec Bits {
	BITS: int
}

fn main() {
	print 1
}
EOF

reject a-spec-member-that-is-not-one E2036 <<'EOF'
spec Buf {
	SIZE := 4096
	fn f()
}

fn main() {
	print 1
}
EOF

# THE ORPHAN RULE, at the only scope this compiler has one. docs/core/specs.md specifies
# coherence with the orphan rule enforced across PACKAGES; there is no package layer, so it
# lands one scope in — across modules. A spec and a type belong to whoever declared them,
# and an impl belongs with one of the two.
#
# It is the first case here that needs TWO FILES, which is why `reject` learned to split one.
reject an-orphan-impl E3096 <<'EOF'
import "./far"

impl Show for P {
	fn show() -> str {
		return "p"
	}
}

fn main() {
	print 1
}
--- far/mod.zg
pub spec Show {
	fn show() -> str
}

pub struct P {
	pub x: int
}
EOF

# `#[derive(S)]` ON AN ENUM is DELEGATION, and the two shapes it refuses are refused because
# THE REWRITE DOES NOT EXIST — which is the whole test a decorator has to pass here. A method
# taking `This` would have to match the other argument too, and nothing says the two arms
# agree; a variant with no payload has nothing to delegate to.
reject derive-delegation-with-a-self-parameter E3097 <<'EOF'
spec Show {
	fn show() -> str
	fn same(o: This) -> bool
}

struct C {
	pub r: int
}

impl Show for C {
	fn show() -> str {
		return "c"
	}

	fn same(o: C) -> bool {
		return true
	}
}

#[derive(Show)]
enum Shape {
	Circle(C)
}

fn main() {
	print 1
}
EOF

reject derive-delegation-over-a-bare-variant E3098 <<'EOF'
spec Show {
	fn show() -> str
}

struct C {
	pub r: int
}

impl Show for C {
	fn show() -> str {
		return "c"
	}
}

#[derive(Show)]
enum Shape {
	Circle(C)
	None
}

fn main() {
	print 1
}
EOF

# and the OTHER half of derive is unchanged: on a struct the generated code is read out of
# the type's STRUCTURE, which only compiler-owned code may do.
reject derive-a-user-spec-on-a-struct E4024 <<'EOF'
spec Show {
	fn show() -> str
}

#[derive(Show)]
struct P {
	pub x: int
}

fn main() {
	print 1
}
EOF

# `#[obj]` REFUSES BY THE SAME TEST the delegating derive does: does the rewrite exist? A
# `mut fn` would write through a COPY, so the write reaches nothing anybody can read; a
# method taking `This` needs the type an object has forgotten, which is what the enum
# delegation is for; and a `spec` is the only thing with methods to hold as values.
reject obj-on-a-mut-method E3100 <<'EOF'
#[obj]
spec Draw {
	mut fn bump()
}

fn main() {
	print 1
}
EOF

reject obj-with-a-self-parameter E3101 <<'EOF'
#[obj]
spec Draw {
	fn same(o: This) -> bool
}

fn main() {
	print 1
}
EOF

reject obj-on-something-that-is-not-a-spec E3099 <<'EOF'
#[obj]
struct P {
	pub x: int
}

fn main() {
	print 1
}
EOF

# and its mirror: a `spec` has no structure for a derive to read.
reject derive-on-a-spec E3102 seed-gap <<'EOF'
#[derive(Eq)]
spec Draw {
	fn draw() -> str
}

fn main() {
	print 1
}
EOF

# --- redeclaration ----------------------------------------------------------------
#
# Two cases stood here pinning "a name is bound once per block", and their retirement is
# the rare one this file's header says must be justified: the rejection was never the
# LANGUAGE's. docs/core/memory.md has always specified re-declaration as legal in the
# same block — declare-del-declare, the RHS reading the old binding — and worked through
# an example this compiler refused; the refusal was a compiler rule miscarrying a marker,
# carried in the spec as a [deviation], and a [deviation] is a bug with a fix owed, not a
# documented state. The legal half now lives where programs that must run live: the
# corpus case redeclare_same_block. What survives HERE is the boundary that really is the
# language's — a `const` is shadow-proof, so a re-declaration may not cross one in either
# direction, same block included (the const cases above and below).

reject redeclare-plain-then-const-in-one-block E3055 <<'EOF'
fn main() {
	x := 1
	const x := 2
	print x
}
EOF

# --- conditions -------------------------------------------------------------------
#
# Zerg has no truthiness. Every form that asks a question asks it of a bool.

reject int-as-if-condition E3053 "must be bool, and this one is int" <<'EOF'
fn main() {
	if 1 {
		print("yes")
	}
}
EOF

reject str-as-if-condition E3053 "must be bool, and this one is str" <<'EOF'
fn main() {
	s := "abc"
	if s {
		print("yes")
	}
}
EOF

reject int-as-for-condition E3053 'the condition of a `for` must be bool' <<'EOF'
fn main() {
	mut n := 3
	for n {
		n = n - 1
	}
	print(f"{n}")
}
EOF

reject int-as-conditional-return E3053 'the condition of a conditional `return` must be bool' <<'EOF'
fn f() -> int {
	return 1 if 2
	return 0
}

fn main() {
	print(f"{f()}")
}
EOF

reject int-as-if-expression-condition E3053 'the condition of an `if` expression must be bool' <<'EOF'
fn main() {
	x := if 5 {
		1
	} else {
		2
	}
	print(f"{x}")
}
EOF

# --- operands ---------------------------------------------------------------------
#
# An operator says what it takes, and C's answer to the same question is not this
# language's: `1 + "s"` was pointer arithmetic and printed an address, `true + 1` printed
# 2, `not 1` printed false. A str operand is BOUND first rather than written inline: a
# quote inside an f-string hole is its own unrelated argument.

reject int-plus-str E3043 'operator `+` takes numeric operands' <<'EOF'
fn main() {
	s := "s"
	print(f"{1 + s}")
}
EOF

reject str-plus-int E3043 'operator `+` takes numeric operands' <<'EOF'
fn main() {
	s := "s"
	print(f"{s + 1}")
}
EOF

# `//` is the floor-division operator, so its operands are numbers like the rest of the
# arithmetic family — a str is not one. It matters more than the others that this is said:
# `//` opens a comment in most languages a reader arrives from, and silently accepting
# `a // b` on two strings would be the worst possible way to learn that Zerg's is `#`.
reject floor-div-on-str E3043 'operator `//` takes numeric operands' <<'EOF'
fn main() {
	s := "s"
	print s // s
}
EOF

reject bool-plus-int E3043 'operator `+` takes numeric operands' <<'EOF'
fn main() {
	print(f"{true + 1}")
}
EOF

reject int-as-logical-operand E3041 <<'EOF'
fn main() {
	print(f"{1 and 2}")
}
EOF

reject order-int-against-str E3044 <<'EOF'
fn main() {
	s := "s"
	print(f"{1 < s}")
}
EOF

# AN AGGREGATE has no ordering either, and `#[derive(Eq)]` does not give it one: equality and
# ordering are two questions, and `Ord` is what would answer the second. This case lived next
# door among the not-yet-built forms, asserting a `NotImplemented` the EMITTER raised — and a
# raise ends the run, so those words replaced this rule's on every program that hit both. The
# rule that answers is this one, and it always was.
reject order-a-struct-that-has-eq E3044 'and these are P and P' <<'EOF'
#[derive(Eq)]
struct P {
	pub x: int
}

fn main() {
	print P(1) < P(2)
}
EOF

reject compare-int-with-str E3046 <<'EOF'
fn main() {
	s := "s"
	print(f"{1 == s}")
}
EOF

# AN AGGREGATE IS A PAIR TOO, and equality was the last family that only judged the scalars.
# The relation it asked was `ty_name(a) == ty_name(b)` — a type's diagnostic SPELLING, which
# is unique only where a type has a name of its own — so every composite fell out of the rule
# and was left to cc, which reported `invalid operands to binary expression
# ('zgt_tup_int64_t_int64_t' and 'zgt_tup_constcharp_constcharp')` against generated C.
#
# FOUR SHAPES, because ty_eq answers structurally and a mismatch can be at any depth: a tuple
# against a tuple of other components, a map against a map of other values, a list against a
# list of other elements, a function against a function of another signature. The seed has
# refused all four since it had a semantic pass, with the same words minus the code.

reject compare-two-different-tuples E3046 'cannot compare (int, int) and (str, str)' <<'EOF'
fn main() {
	t := (1, 2)
	u := ("a", "b")
	print t == u
}
EOF

reject compare-two-different-maps E3046 'cannot compare map[str, int] and map[str, str]' <<'EOF'
fn main() {
	a: map[str, int] = {"x": 1}
	b: map[str, str] = {"x": "y"}
	print a == b
}
EOF

reject compare-two-different-lists E3046 'cannot compare list[int] and list[str]' <<'EOF'
fn main() {
	xs := [1, 2]
	ys := ["a"]
	print xs == ys
}
EOF

reject compare-two-different-fns E3046 'cannot compare fn(int) -> int and fn(str) -> str' <<'EOF'
fn takes_int(x: int) -> int {
	return x
}

fn takes_str(s: str) -> str {
	return s
}

fn main() {
	a := takes_int
	b := takes_str
	print a == b
}
EOF

reject add-an-int-to-a-uint E3051 <<'EOF'
fn main() {
	i: int = 3
	u: uint = 5
	print(f"{i + u}")
}
EOF

reject compare-an-int-with-a-uint E3051 <<'EOF'
fn main() {
	i: int = -1
	u: uint = 1
	print(f"{i < u}")
}
EOF

reject equate-an-int-with-a-uint E3051 <<'EOF'
fn main() {
	i: int = -1
	u: uint = 1
	print(f"{i == u}")
}
EOF

reject bitwise-on-float E3042 <<'EOF'
fn main() {
	print(f"{3.0 & 1}")
}
EOF

reject bitwise-on-bool E3042 <<'EOF'
fn main() {
	print(f"{true & 1}")
}
EOF

reject negate-a-str E3049 <<'EOF'
fn main() {
	s := "a"
	print(f"{-s}")
}
EOF

reject not-an-int E3048 <<'EOF'
fn main() {
	print(f"{not 1}")
}
EOF

# --- the qualification must be true ------------------------------------------------
#
# GRAMMAR#variant-pat says a variant is named by its enum and that the qualification must be
# TRUE. It was not asked: the parser read the enum name and threw it away, so the only check
# was on the VARIANT — which caught a qualifier naming a DIFFERENT enum (its variant is
# elsewhere) and ignored one naming NOTHING AT ALL. `Nope.Red` on a `Colour` built, ran and
# took the arm, so renaming an enum left every pattern of it still matching and said nothing.
#
# The enum written in a pattern is an ASSERTION and not a reference: the subject's type
# decides which enum this is, and the name is there to be checked against it. Found by the
# 0.2.0 re-measurement (#74).
reject pattern-qualifier-names-nothing E4074 'names the enum `Nope`' seed-gap <<'EOF'
enum Colour {
	Red
	Green
}

fn main() {
	c := Colour.Red
	n := match c {
		Nope.Red => 1
		Nope.Green => 2
	}
	print(f"{n}")
}
EOF

# A VARIANT PATTERN NEVER NAMES A MODULE (GRAMMAR#variant-pat). `g.Opt.Some(v)` reaches the enum
# through an import, and a pattern's enum is an assertion checked against the subject rather
# than a reference, so `Opt.Some(v)` is the spelling in every module. It was `E2004 expected
# `=>``, a complaint about the dot and not about the form (#519). The arm above it is the
# module-free spelling on the same subject, which builds, so the refusal is the qualifier's.
reject a-variant-pattern-reached-through-an-import E2097 'write `Opt.Some`' at=6:3 <<'EOF'
import "./g"

fn show(x: g.Opt) -> int {
	return match x {
		Opt.None => 0
		g.Opt.Some(v) => v
	}
}

fn main() {
	print show(g.Opt.Some(5))
}
--- g/mod.zg
pub enum Opt {
	Some(int)
	None
}
EOF

# A NAMESPACE IS REACHED BY WRITING ITS NAME AND NOTHING ELSE. There is no path
# qualification in this language, so a binding that takes an import's name does not shadow it
# for one expression — it puts the import out of reach for the rest of the block, with no
# spelling left that reaches it.
#
# It was silent, and the two front halves disagreed about it: `zerg` resolved a qualified name
# past a parameter of that name to the namespace, and the seed's checker agreed while its
# emitter did not — `SystemError: unresolved call target`, about generated code. Found by #57
# step 4, which is what first put module names in scope beside ordinary locals.
reject local-shadows-namespace E4075 'is the name an import bound in this file' seed-gap <<'EOF'
import "strings"

fn main() {
	strings := 1
	print(f"{strings}")
}
EOF

# --- the entry's own shape ---------------------------------------------------------
#
# `main`'s parameter is the command-line arguments and there is nothing else it could be
# (docs/runtime/package.md). Nothing asked what the DECLARATION wanted, so four bad shapes
# were emitted anyway and cc reported the mismatch against generated code nobody wrote — and
# a fifth, `fn main(args: list[int])`, matched by shape at the C level and printed argv's
# pointers back as integers. Found by the 0.2.0 re-measurement sweep (#52).
#
# Each case pins the half of the declaration that is wrong, because that is what the sentence
# differs on; the code is one, because the rule is one.
reject main-takes-an-int E3113 'takes `n: int`' <<'EOF'
fn main(n: int) {
	print(f"{n}")
}
EOF

reject main-takes-a-str E3113 'takes `s: str`' <<'EOF'
fn main(s: str) {
	print s
}
EOF

reject main-takes-a-list-of-the-wrong-element E3113 'takes `args: list[int]`' <<'EOF'
fn main(args: list[int]) {
	print(f"{args.len()}")
}
EOF

reject main-takes-two-parameters E3113 'takes 2 parameters' <<'EOF'
fn main(args: list[str], n: int) {
	print(f"{n}")
}
EOF

reject main-borrows-its-arguments E3113 'borrows `args` with `mut &`' seed-gap <<'EOF'
fn main(mut &args: list[str]) {
	print(f"{args.len()}")
}
EOF

# --- declared type versus value ---------------------------------------------------
#
# `b: bool = 1` is the one that reached nothing at all: a bool and an int are both
# int64_t in C, so it compiled and printed `true`. The others reached cc.
#
# The legal neighbours are NOT here — `x: float = 1` widens, `x: int? = 5` wraps,
# `xs: list[str] = []` has nothing to disagree with — because those must run.
#
# `x: float = 1` and `y: float = i` are the pair worth reading together: the LITERAL adopts
# its context like every untyped literal, and the already-typed int VALUE does not. That is
# the line docs/core/types.md draws, and it is drawn inside one type pair rather than
# between two, which is why the accepting half lives in the examples and the four rejecting
# ones are below — a binding, an assignment, a return and an argument, because a rule that
# holds in one slot and not the others is the shape this whole rule set exists to catch.

reject bind-str-to-int E3033 'cannot bind str to a int binding' <<'EOF'
fn main() {
	x: int = "hello"
	print(f"{x}")
}
EOF

reject bind-int-to-bool E3033 'cannot bind int to a bool binding' <<'EOF'
fn main() {
	b: bool = 1
	print(f"{b}")
}
EOF

reject bind-float-to-int E3033 'cannot bind float to a int binding' <<'EOF'
fn main() {
	x: int = 1.5
	print(f"{x}")
}
EOF

reject bind-int-list-to-str-list E3028 <<'EOF'
fn main() {
	ys: list[str] = [1, 2]
	print(f"{ys[0]}")
}
EOF

reject typedef-value-into-its-underlying E3038 'argument 1 of `f` is int, and this gives Celsius' <<'EOF'
type Celsius = int

fn f(n: int) -> int {
	return n
}

fn main() {
	print(f"{f(Celsius(20))}")
}
EOF

# WHAT A TYPEDEF REFUSES IS A MIXED PAIR, and no longer an operator. `type X = Y` takes Y's
# operators between two X's — `f and f`, `c + c`, `not f` all work and `examples/20_typedefs.zg`
# is the case that says so — because an identity governs what a value may MEET and an operator
# governs what may be DONE with it. So each case below writes TWO different types, which is
# the half that is still an error; the ones that wrote one type twice were the rule's own
# counterexamples and went with it, and `E3047` retired for want of anything left to report.
reject logical-operator-across-two-typedefs E3040 'has no meaning on Flag and Guard' <<'EOF'
type Flag = bool
type Guard = bool

fn main() {
	f := Flag(true)
	g := Guard(false)
	print(f"{f and g}")
}
EOF

reject bitwise-operator-on-a-typedef E3040 'has no meaning on Mask and int' <<'EOF'
type Mask = int

fn main() {
	m := Mask(3)
	print(f"{m & 1}")
}
EOF

reject arithmetic-on-a-typedef E3040 <<'EOF'
type Celsius = int

fn main() {
	c := Celsius(20)
	print(f"{c + 1}")
}
EOF

reject typedef-declared-twice E4073 'the first is at line 1' seed-gap <<'EOF'
type Celsius = int
type Celsius = float

fn main() {
	print(f"{int(Celsius(1))}")
}
EOF

# a typedef over a typedef is a type of its own (#382): it computes in the `int` at its root,
# and still meets neither the typedef it names nor that `int`
reject typedef-over-a-typedef-is-its-own-type E3038 'is Age, and this gives Old' <<'EOF'
type Age = int
type Old = Age

fn take(a: Age) -> Age {
	return a
}

fn main() {
	print(f"{int(take(Old(3)))}")
}
EOF

reject typedef-over-an-undeclared-type E3035 <<'EOF'
type Celsius = Nope

fn main() {
	print(f"{int(Celsius(1))}")
}
EOF

reject typedef-conversion-takes-one-value E3064 <<'EOF'
type Celsius = int

fn main() {
	print(f"{int(Celsius(1, 2))}")
}
EOF

reject str-sent-on-an-int-channel E3036 'the value sent on this channel is int' <<'EOF'
fn main() {
	ch := chan[int](1)
	ch <- "hi"
	print(f"{(<-ch)!}")
}
EOF

reject str-appended-to-an-int-list E3036 'the element `append` adds is int' <<'EOF'
fn main() {
	mut xs: list[int] = []
	xs.append("hi")
	print(f"{xs.len()}")
}
EOF

reject str-written-into-an-int-map E3036 'the value written into this map is int' <<'EOF'
fn main() {
	mut m: map[str, int] = {:}
	m["a"] = "hi"
	print(f"{m.len()}")
}
EOF

reject str-among-a-map-literals-ints E3036 'a value of this map literal is int' <<'EOF'
fn main() {
	m := {"a": 1, "b": "hi"}
	print(f"{m.len()}")
}
EOF

reject str-as-an-int-coalesce-fallback E3036 'the `??` fallback is int' <<'EOF'
fn main() {
	x: int? = 1
	print(f"{x ?? "no"}")
}
EOF

reject str-into-an-int-variant-payload E3036 'payload 1 of `Line` is int' <<'EOF'
enum Shape {
	Line(int)
}

fn take(s: Shape) -> int {
	return 0
}

fn main() {
	print(f"{take(Shape.Line("hi"))}")
}
EOF

reject str-into-an-int-struct-field E3036 'the field `x` of `P` is int, and this gives str' <<'EOF'
struct P {
	pub x: int
}

fn main() {
	p := P("hi")
	print(f"{p.x}")
}
EOF

reject oversized-literal-into-a-byte-struct-field E3029 '`300` is not a value a byte holds' <<'EOF'
struct P {
	pub x: byte
}

fn main() {
	p := P(300)
	print(f"{int(p.x)}")
}
EOF

reject bind-oversized-literal-to-byte E3029 '`300` is not a value a byte holds' <<'EOF'
fn main() {
	b: byte = 300
	print(f"{b}")
}
EOF

reject bind-negative-literal-to-uint E3029 '`-1` is not a value a uint holds' <<'EOF'
fn main() {
	u: uint = -1
	print(f"{u}")
}
EOF

# The same rule reached through a GENERIC. `y: T = 300` says nothing about a range until T is
# known, and it is known only in the specialization — so this is what "the constant rule survives
# monomorphization" means, and nothing pinned it.
#
# WHAT IS PINNED HERE IS `zerg`'s CONTRACT, and only `zerg`'s. It needs no `seed-gap` because the
# seed refuses the program too — but for a different reason, and the difference is worth writing
# down rather than letting the shared exit status imply agreement. `zerg` substitutes and then
# reports `E3029` against the `byte` it substituted; the seed says `cannot bind int to a T binding`,
# which is the whole FORM turned away with no substitution having happened. The harness only asks
# the seed to say no, so the case is honest; the seed is not evidence for the rule.
reject oversized-literal-in-a-specialization E3029 '`300` is not a value a byte holds' <<'EOF'
fn hold[T](v: T) -> T {
	y: T = 300
	return v
}

fn main() {
	b: byte = 1
	print(f"{int(hold(b))}")
}
EOF

# --- the conversion's constant layer -------------------------------------------------
#
# docs/core/types.md reports a conversion at compile time when "THE VALUE IS KNOWN", and what the
# compiler means by known is one notion, shared with the fill count `[v; N]`: a literal, a plain
# binding, a `const`, and constant arithmetic over any of them. The conversion used to ask a
# narrower question — the written literal tree alone — so `[0; big]` folded while `byte(big)` died
# at run time, which is one sentence of spec with two answers.
#
# All three are `seed-gap`: the seed folds a literal and nothing else, so it builds each of these
# and raises where it runs. Where the line ENDS is held by test-data/codegen/conv_const_line.zg,
# because a rule that only ever appears here is a rule nobody has watched stop.

reject oversized-binding-converted E3029 '`big`, which is 300' seed-gap <<'EOF'
fn main() {
	big := 300
	print(f"{int(byte(big))}")
}
EOF

reject oversized-const-converted E3029 '`N`, which is 300' seed-gap <<'EOF'
const N := 300

fn main() {
	print(f"{int(byte(N))}")
}
EOF

# The sentence is pinned because it is the one that must NOT quote `300`: nothing on this line
# says 300, and a reader shown it in backticks goes looking for it. A name can be quoted — it is
# written — and the two cases above pin that half.
reject oversized-const-arithmetic-converted E3029 'this expression, whose value is 300' seed-gap <<'EOF'
const N := 100

fn main() {
	print(f"{int(byte(N * 3))}")
}
EOF

# --- the conversion table, closed --------------------------------------------------
#
# docs/core/types.md lists the pairs `T(x)` accepts "and no others", and `int` is the hub
# every one of them has on a side. A pair that is not on it is not a conversion this
# language has, and the two ways to be off the table read differently:
#
#   E3090  the source is a FLOAT. Dropping a fraction is a decision, not a step, so it is
#         spelled with a verb — `math.trunc` / `floor` / `ceil` / `round`, each answering
#         an `int` — and there is no second conversion to send a reader to.
#   E3091  any other absent pair, which is the two steps through `int` written as one.
#
# Every case here is `seed-gap`. The seed lowers a conversion by SHAPE, and a shape has an
# answer for every pair of scalars; this is a chapter where `zerg` is the stricter compiler.

reject int-of-a-float E3090 '`int(…)` drops the fraction of a `float`' seed-gap <<'EOF'
fn main() {
	print(f"{int(1.9)}")
}
EOF

reject byte-of-a-float E3090 '`byte(…)` drops the fraction of a `float`' seed-gap <<'EOF'
fn main() {
	print(f"{int(byte(3.5))}")
}
EOF

reject uint-of-a-float E3090 '`uint(…)` drops the fraction of a `float`' seed-gap <<'EOF'
fn main() {
	print(f"{int(uint(3.5))}")
}
EOF

reject rune-of-a-float E3090 '`rune(…)` drops the fraction of a `float`' seed-gap <<'EOF'
fn main() {
	print(f"{int(rune(65.5))}")
}
EOF

reject float-of-a-byte E3091 '`byte` -> `float`' seed-gap <<'EOF'
fn main() {
	b: byte = 65
	print(f"{float(b)}")
}
EOF

reject rune-of-a-byte E3091 '`byte` -> `rune`' seed-gap <<'EOF'
fn main() {
	b: byte = 65
	print(f"{int(rune(b))}")
}
EOF

reject uint-of-a-byte E3091 '`byte` -> `uint`' seed-gap <<'EOF'
fn main() {
	b: byte = 65
	print(f"{int(uint(b))}")
}
EOF

reject byte-of-a-uint E3091 '`uint` -> `byte`' seed-gap <<'EOF'
fn main() {
	u: uint = 65
	print(f"{int(byte(u))}")
}
EOF

reject rune-of-a-uint E3091 '`uint` -> `rune`' seed-gap <<'EOF'
fn main() {
	u: uint = 65
	print(f"{int(rune(u))}")
}
EOF

reject float-of-a-uint E3091 '`uint` -> `float`' seed-gap <<'EOF'
fn main() {
	u: uint = 65
	print(f"{float(u)}")
}
EOF

reject byte-of-a-rune E3091 '`rune` -> `byte`' seed-gap <<'EOF'
fn main() {
	r: rune = 'A'
	print(f"{int(byte(r))}")
}
EOF

reject uint-of-a-rune E3091 '`rune` -> `uint`' seed-gap <<'EOF'
fn main() {
	r: rune = 'A'
	print(f"{int(uint(r))}")
}
EOF

reject float-of-a-rune E3091 '`rune` -> `float`' seed-gap <<'EOF'
fn main() {
	r: rune = 'A'
	print(f"{float(r)}")
}
EOF

# THE SOURCE IS A BINDING and not a literal, which is the same rule reached down the other
# path. A written `1.9` is a literal tree, and the folding rule types it from the position it
# stands in before this rule ever looks; a `float` binding arrives already typed. The four
# cases above are all literals, so the whole of E3090 rested on one of its two approaches —
# and the half nobody wrote a case for is the half a change to constant folding moves.

reject int-of-a-float-binding E3090 '`int(…)` drops the fraction of a `float`' seed-gap <<'EOF'
fn main() {
	f: float = 1.9
	print(f"{int(f)}")
}
EOF

reject byte-of-a-float-binding E3090 '`byte(…)` drops the fraction of a `float`' seed-gap <<'EOF'
fn main() {
	f: float = 3.5
	print(f"{int(byte(f))}")
}
EOF

reject uint-of-a-float-binding E3090 '`uint(…)` drops the fraction of a `float`' seed-gap <<'EOF'
fn main() {
	f: float = 3.5
	print(f"{int(uint(f))}")
}
EOF

reject rune-of-a-float-binding E3090 '`rune(…)` drops the fraction of a `float`' seed-gap <<'EOF'
fn main() {
	f: float = 65.5
	print(f"{int(rune(f))}")
}
EOF

# A COMPILER PRIMITIVE IS NOT A NAME A PROGRAM INVENTS. The `__zrt_…` set is closed — it is the
# standard library's way down to the runtime — and the emitter used to lower ANY name spelled with
# two leading underscores by stripping them, so a typo reached cc as a call to a symbol nothing
# declares. The seed turns the same program away (as an undefined function, which is its own
# sentence rather than this rule), so there is no gap to mark.
#
# THE PREFIX IS `__zrt_` AND NOT `__`. GRAMMAR#identifier reserves no prefix at all, so
# `fn __my_helper()` is an ordinary declaration; the first cut of this rule refused it, which is a
# legal program turned away and exactly what this list must not grow. There is a codegen case for
# that spelling, because a narrowing nobody exercises is a narrowing nobody checks.
reject an-unknown-compiler-primitive E3092 <<'EOF'
fn main() {
	__zrt_trunk(1.5)
}
EOF

# The NAME being in the set does not make the CALL one. Arity was one half escaping: the emitter
# wrote the operands out as given, so `__zrt_trunc()` reached clang as a call with no argument,
# against generated C, with no code and no place.
reject a-compiler-primitive-with-no-argument E3093 'takes 1 argument and this gives 0' <<'EOF'
fn main() {
	print __zrt_trunc()
}
EOF

reject a-compiler-primitive-with-too-many-arguments E3093 'takes 1 argument and this gives 2' <<'EOF'
fn main() {
	print __zrt_trunc(1.5, 2.5)
}
EOF

# and the operand TYPES were the other half, escaping in both directions. A primitive is
# lowered by NAME to a C function with a real signature, so a wrong operand is either a cc
# diagnostic against a file nobody wrote, or an answer that is quietly wrong where C converts
# it for you: `__zrt_trunc(true)` built under BOTH compilers and printed `1`.
#
# Both carry `seed-gap`. The seed has the machinery — `unaryIntrinsic(n, Float, Int)` names the
# argument type — and it does not fire, so it builds the bool and hands the str to cc.
reject a-compiler-primitive-given-a-bool E3094 'is float, and this gives bool' seed-gap <<'EOF'
fn main() {
	print __zrt_trunc(true)
}
EOF

reject a-compiler-primitive-given-a-str E3094 'is float, and this gives str' seed-gap <<'EOF'
fn main() {
	print __zrt_trunc("hello")
}
EOF

# The set is CLOSED and it also GROWS, and both halves need a case. `__zrt_isatty` is the
# newest leaf — the one `os.isatty` lowers onto — and the row that gives it an operand type is
# a different line from the row that gives it a result type. A leaf added to one and not the
# other is accepted with the wrong arity or handed the wrong operand, which reaches cc as a
# diagnostic against a file nobody wrote.
reject the-newest-primitive-given-a-str E3094 'is int, and this gives str' seed-gap <<'EOF'
fn main() {
	print __zrt_isatty("2")
}
EOF

reject the-newest-primitive-with-no-argument E3093 'takes 1 argument and this gives 0' <<'EOF'
fn main() {
	print __zrt_isatty()
}
EOF

# AND A TWO-OPERAND LEAF IS A DIFFERENT SHAPE, which is why `__zrt_set_env` gets its own three
# rather than riding on the unary ones above. `__zrt_write` has been two-operand since the `io`
# floor was written and no case ever exercised that row, so until the environment became
# writable nothing here asked whether an arity above one is checked at all — or whether the
# SECOND operand's type is, which is a different index into a different list.
#
# The seed grew a `binaryIntrinsic` for the same leaf, and it is the operand half of it that
# does not fire, exactly as `unaryIntrinsic`'s does not: hence `seed-gap` on the two type cases
# and not on the arity one.
reject a-two-operand-primitive-given-one E3093 'takes 2 arguments and this gives 1' <<'EOF'
fn main() {
	__zrt_set_env("K")
}
EOF

reject a-two-operand-primitives-second-operand E3094 'operand 2 of the compiler primitive `__zrt_set_env` is str, and this gives int' seed-gap <<'EOF'
fn main() {
	__zrt_set_env("K", 1)
}
EOF

reject the-environment-removal-given-an-int E3094 'is str, and this gives int' seed-gap <<'EOF'
fn main() {
	print __zrt_del_env(2)
}
EOF

# --- returned value ---------------------------------------------------------------
#
# A signature is a promise. The conditional `return` is here on its own because it takes a
# different path through the emitter than the plain one.

reject return-str-from-int-fn E3032 "this function's answer is int, and this gives str" <<'EOF'
fn f() -> int {
	return "nope"
}

fn main() {
	print(f"{f()}")
}
EOF

reject return-int-from-bool-fn E3032 "this function's answer is bool, and this gives int" <<'EOF'
fn f() -> bool {
	return 1
}

fn main() {
	print(f"{f()}")
}
EOF

reject conditional-return-wrong-type E3032 "this function's answer is int, and this gives str" <<'EOF'
fn f(n: int) -> int {
	return "x" if n > 0
	return 0
}

fn main() {
	print(f"{f(1)}")
}
EOF

# --- call shape -------------------------------------------------------------------
#
# The counts are knowable where the call and the signature are both in hand. They used to
# be cc's answer, about a C prototype this compiler wrote.
#
# The METHOD case is here because its receiver already fills parameter 0, so the count a
# call is measured against is shifted by one — and the message says `P.add`, which is what
# was written, not the `P#add` the signature table keys on.

reject call-with-too-few-arguments E3027 '`add` needs 2 arguments and this gives 1' <<'EOF'
fn add(a: int, b: int) -> int {
	return a + b
}

fn main() {
	print(f"{add(1)}")
}
EOF

reject call-with-too-many-arguments E3026 '`add` takes 2 arguments and this gives 3' <<'EOF'
fn add(a: int, b: int) -> int {
	return a + b
}

fn main() {
	print(f"{add(1, 2, 3)}")
}
EOF

reject call-past-a-default E3026 '`scale` takes 2 arguments and this gives 3' <<'EOF'
fn scale(n: int, by: int = 2) -> int {
	return n * by
}

fn main() {
	print(f"{scale(5, 3, 9)}")
}
EOF

# THE RECEIVER IS NOT AN ARGUMENT THE READER WROTE (#519). `this` fills parameter 0, so both
# counts leave it out: a method taking nothing, given one, was reported as taking one and
# given two.
reject method-with-too-many-arguments E3026 '`P.add` takes 1 argument and this gives 2' <<'EOF'
struct P {
	pub x: int
}

impl P {
	fn add(k: int) -> int {
		return this.x + k
	}
}

fn main() {
	p := P(3)
	print(f"{p.add(1, 2)}")
}
EOF

reject a-method-taking-nothing-given-one E3026 '`Bx.sz` takes 0 arguments and this gives 1' <<'EOF'
struct Bx {
	pub n: int
}

impl Bx {
	fn sz() -> int {
		return this.n
	}
}

fn main() {
	e := Bx(1)
	print e.sz(1)
}
EOF

reject a-method-missing-an-argument E3027 '`Bx.two` needs 2 arguments and this gives 1' <<'EOF'
struct Bx {
	pub n: int
}

impl Bx {
	fn two(a: int, b: int) -> int {
		return this.n + a + b
	}
}

fn main() {
	e := Bx(1)
	print e.two(1)
}
EOF

# A GENERIC CALL IS COUNTED BEFORE IT IS SOLVED (#519). Solving pairs each argument with a
# parameter, so a wrong count used to reach it first and be answered with what solving tripped
# over — an argument that decides nothing (E4009), a variant with no position (E3156).
reject a-generic-call-with-an-undecidable-extra-argument E3026 '`idf` takes 1 argument and this gives 2' <<'EOF'
fn idf[T](x: T) -> T {
	return x
}

fn main() {
	v := idf(nosuch, 3)
	print 1
}
EOF

reject a-generic-call-with-a-variant-and-an-extra-argument E3026 '`idf` takes 1 argument and this gives 2' <<'EOF'
struct P {
	pub x: int
}

enum Two[T] {
	L(T)
	R
}

fn idf[T](x: T) -> T {
	return x
}

fn main() {
	a := idf(Two.L(P(1)), 3)
	b := idf(Two.R, 3)
	print 1
}
EOF

reject a-generic-method-with-an-undecidable-extra-argument E3026 '`Bx.pick` takes 1 argument and this gives 2' <<'EOF'
struct Bx {
	pub n: int
}

impl Bx {
	fn pick[U](u: U) -> U {
		print this.n
		return u
	}
}

fn main() {
	b := Bx(1)
	print b.pick(nosuch, 2)
}
EOF

reject a-generic-method-missing-an-argument E3027 '`Bx.pair` needs 2 arguments and this gives 1' <<'EOF'
struct Bx {
	pub n: int
}

impl Bx {
	fn pair[U](u: U, w: U) -> U {
		print this.n
		return u
	}
}

fn main() {
	b := Bx(1)
	print b.pair(nosuch)
}
EOF

reject a-generic-call-missing-an-argument E3027 '`two` needs 2 arguments and this gives 1' <<'EOF'
fn two[T, U](x: T, y: U) -> T {
	return x
}

fn main() {
	v := two(nosuch)
	print 1
}
EOF

# --- argument versus parameter ----------------------------------------------------
#
# The method case pins the two numbers apart: its receiver fills parameter 0 without being
# written, so the parameter index and the argument's place on the line differ by one, and
# the message says the one the reader can count.

reject float-argument-into-int-parameter E3038 'argument 1 of `f` is int, and this gives float' <<'EOF'
fn f(a: int) -> int {
	return a
}

fn main() {
	print(f"{f(1.5)}")
}
EOF

reject str-argument-into-int-parameter E3038 'argument 2 of `add` is int, and this gives str' <<'EOF'
fn add(a: int, b: int) -> int {
	return a + b
}

fn main() {
	s := "x"
	print(f"{add(1, s)}")
}
EOF

reject str-argument-into-a-method E3038 'argument 1 of `P.add` is int, and this gives str' <<'EOF'
struct P {
	pub x: int
}

impl P {
	fn add(k: int) -> int {
		return this.x + k
	}
}

fn main() {
	p := P(3)
	s := "z"
	print(f"{p.add(s)}")
}
EOF

# --- the shapes a review found, after the eight rules were written -----------------
#
# A match arm's GUARD is a condition and reached no checker — it is rendered in three
# places and none of them was c_cond. The WRAPPING arithmetic operators (`+%`, `-%`, `*%`)
# differ from the checked ones in what they do on overflow, not in what they take, and the
# family list had been retyped rather than derived. And an ASSIGNMENT is the fourth slot a
# value enters: `mut b: bool = true` then `b = 1` is the declaration bug one statement
# later, and the rule set had covered the other three.

reject int-as-match-arm-guard E3053 "the condition of a match arm's guard must be bool" <<'EOF'
fn main() {
	n := 1
	print(match n {
		_ if 1 => "yes"
		_      => "no"
	})
}
EOF

reject wrapping-operator-on-a-bool E3043 'operator `+%` takes numeric operands' <<'EOF'
fn main() {
	print(f"{true +% 1}")
}
EOF

reject assign-int-to-a-bool-binding E3037 'cannot assign int to `b`, which holds bool' <<'EOF'
fn main() {
	mut b: bool = true
	b = 1
	print(f"{b}")
}
EOF

reject assign-str-to-an-int-field E3037 'cannot assign str to that part of `p`, which holds int' <<'EOF'
struct P {
	pub x: int
}

fn main() {
	mut p := P(1)
	p.x = "s"
	print(f"{p.x}")
}
EOF

# --- the aggregates ty_name could not tell apart ------------------------------------
#
# `chk_fits` compared with `ty_name`, which is the DIAGNOSTIC SPELLING of a type and
# collapses TUnknown, TTuple and TMap onto one name — so every caller had to restrict
# itself to the scalars, and a struct bound to the wrong struct went to cc. `ty_eq` is a
# real comparison over the Ty enum, and these are the shapes it reaches that the spelling
# could not: two unrelated structs through all three slots, and a nested list whose
# elements differ two levels down.

reject bind-a-struct-to-another-struct E3033 'cannot bind B to a A binding' <<'EOF'
struct A {
	pub x: int
}

struct B {
	pub y: int
}

fn main() {
	a: A = B(1)
	print(f"{a.x}")
}
EOF

reject pass-a-struct-where-another-goes E3038 'argument 1 of `take` is A, and this gives B' <<'EOF'
struct A {
	pub x: int
}

struct B {
	pub y: int
}

fn take(v: A) -> int {
	return v.x
}

fn main() {
	print(f"{take(B(1))}")
}
EOF

reject return-a-struct-the-signature-does-not-name E3032 "this function's answer is A, and this gives B" <<'EOF'
struct A {
	pub x: int
}

struct B {
	pub y: int
}

fn f() -> A {
	return B(1)
}

fn main() {
	print(f"{f().x}")
}
EOF

reject bind-a-nested-list-of-the-wrong-element E3028 <<'EOF'
fn main() {
	xs: list[list[str]] = [[1]]
	print(f"{xs.len()}")
}
EOF

# --- the text the lexer could not read ---------------------------------------------
#
# These are LEXICAL errors and used to be reported by the parser, as "`b'b` is not an
# expression this compiler reads" — the wrong layer, the wrong problem, and a lexeme that
# is a fragment of what was written. `0x` did not report at all: it lowered to a C `0x`,
# which cc read as zero, so a malformed literal compiled and answered 0.
#
# `b'ba'` is here beside `'ba'` because a bad rune literal used to leave the lexer standing
# INSIDE it, and the surviving quote opened a second one — one mistake, two messages.

reject rune-with-two-characters E1003 <<'EOF'
fn main() {
	c := 'ba'
	print(f"{c}")
}
EOF

reject byte-with-two-characters E1003 <<'EOF'
fn main() {
	c := b'ba'
	print(f"{c}")
}
EOF

reject string-that-never-closes E1001 <<'EOF'
fn main() {
	s := "no closing quote
	print(s)
}
EOF

reject a-character-no-token-uses E1004 <<'EOF'
fn main() {
	x := 1 @ 2
	print(f"{x}")
}
EOF

# THE SAME RULE, WRITTEN IN A CHARACTER THAT IS NOT ASCII. `GRAMMAR#identifier` derives ASCII
# letters, digits and `_` and nothing else, so a character outside a string, a rune or a
# comment is the same lexical error `@` is — and this used to KILL the compiler instead:
# `EncodingError: bytes are not valid UTF-8 for a str`, an uncaught runtime abort with no
# code, no place and no form named. The lexer had reached its own E1004 and then built the
# diagnostic's lexeme out of ONE byte of a three-byte character.
#
# It is in the reject list rather than the refuse list because no future feature makes it
# legal: `GRAMMAR#letter` says the source is UTF-8, which is what lets this character be WRITTEN
# in a comment or a literal, and identifier says which characters can spell a name.
reject a-character-that-is-not-ascii E1004 <<'EOF'
fn main() {
	x := 1
	print 值
}
EOF

# A FILE THAT IS NOT UTF-8 AT ALL, which is the same abort one stage earlier: the driver turns
# the bytes it read into a `str` before the lexer sees a character, and `str(bytes)` checks the
# invariant and KILLS the process on a violation. `zerg build`, `zerg fmt`, `zerg desugar`,
# `zerg lint` and the language server all died the same way, on `EncodingError: bytes are not
# valid UTF-8 for a str` — no code, no place, and not even the name of the file it was reading.
#
# `GRAMMAR#letter` says the source is UTF-8, so a file that is not is not a Zerg source file, and
# WHICH FILE is the whole of the answer — there is no line to count to, the thing that would
# read one being what refused. It carries `1:1` anyway, and that is not a pretence: an editor
# handed a file lands in the right buffer, where before it landed at the top of whatever
# happened to be open.
#
# The byte is spelled through the shell rather than written here, because a script holding an
# invalid sequence is a script no editor, formatter or diff opens twice.
#
# `seed-gap`: the seed is byte-oriented and has no str invariant to violate, so it emits
# `"\377"` into the C and answers nothing at all — the one direction where zerg is the
# stricter compiler on an encoding.
reject a-source-file-that-is-not-utf8 E1011 seed-gap <<EOF
fn main() {
	print "$(printf '\377')"
}
EOF

reject based-number-with-no-digits E1008 <<'EOF'
fn main() {
	n := 0x
	print(f"{n}")
}
EOF

# GRAMMAR group 3 spells the prefix and its first digit as one thing — `'0x' hex-digit ( '_'?
# hex-digit )*` — so the `_` that groups digits has a digit on BOTH sides, and there is no
# digit to its left when it comes first. `0x_1F` used to lex as an Int, and the digits it did
# have were worth 31, so a literal the grammar has no production for compiled and answered a
# number: the one shape of this mistake that never reaches a reader.
#
# The other two prefixes and the DOUBLED underscore ride on this one. `0o_7`, `0b_1` and
# `0x__1F` are all the same question asked at the same place — is the byte after the prefix a
# digit — and differ only in which `based_valid` they ask it with; the seed has answered no to
# all four since it was written, and it is the oracle here.
reject based-number-with-a-leading-underscore E1008 <<'EOF'
fn main() {
	n := 0x_1F
	print(f"{n}")
}
EOF

# --- the escapes the decoder cannot read -------------------------------------------
#
# A malformed escape used to abort the COMPILER: `b'\xzz'` reached `byte(hi * 16 + lo)`
# with hex_val's -1 in it and died as `OverflowError`, `'\u{}'` decoded to a NUL that the
# str bridge refused as `EncodingError` — no file, no line, no form named. Worse were the
# quiet ones: `b'\x1z'` compiled and meant 15, `\q` compiled and meant `q`, `'\u41'` read
# its digits without the braces and meant whatever they said. One case per DISTINCT path
# through the decoder and its callers; the shapes that share one (`b'\xz1'`, `'\x41'`,
# `'\u{41'`) are the same fix and ride on these.

reject byte-escape-with-non-hex-digits E1009 'invalid escape in a byte literal' <<'EOF'
fn main() {
	print(int(b'\xzz'))
}
EOF

reject byte-escape-with-one-hex-digit E1009 'invalid escape in a byte literal' <<'EOF'
fn main() {
	print(int(b'\x1'))
}
EOF

reject unicode-escape-in-a-byte-literal E1009 'invalid escape in a byte literal' <<'EOF'
fn main() {
	print(int(b'\u{41}'))
}
EOF

reject unknown-escape-in-a-rune-literal E1009 'invalid escape in a rune literal' <<'EOF'
fn main() {
	print(int('\q'))
}
EOF

reject unicode-escape-with-no-digits E1009 'invalid escape in a rune literal' <<'EOF'
fn main() {
	print(int('\u{}'))
}
EOF

reject unicode-escape-without-braces E1009 'invalid escape in a rune literal' <<'EOF'
fn main() {
	print(int('\u41'))
}
EOF

reject unknown-escape-in-a-string E1009 'invalid escape in a string literal' <<'EOF'
fn main() {
	print("a\qb")
}
EOF

reject unknown-escape-in-a-triple-string E1009 'invalid escape in a string literal' <<'EOF'
fn main() {
	s := """
a\qb
"""
	print(s)
}
EOF

reject string-that-spells-a-nul E1010 <<'EOF'
fn main() {
	print("a\0b")
}
EOF

# --- the forms that used to escape to cc -------------------------------------------
#
# `x == nil` is the first thing anyone reaches for to test an optional, and it lowered to a
# comparison between the carrier struct and 0. `spawn` and `defer` resolve a callee and
# render its arguments with a loop of their own, so neither passed through the one place
# every other call is measured — and they are the two forms whose bad arguments are
# hardest to read back from generated C, since the call cc sees is a thunk.

reject compare-an-optional-with-nil E3039 'an optional is not an operand of `==`' <<'EOF'
fn main() {
	x: int? = nil
	print(f"{x == nil}")
}
EOF

reject compare-an-optional-with-a-value E3039 'an optional is not an operand of `==`' <<'EOF'
fn main() {
	x: int? = 1
	print(f"{x == 1}")
}
EOF

reject spawn-with-too-few-arguments E3027 '`work` needs 2 arguments and this gives 1' <<'EOF'
fn work(a: int, b: int) {
	print(f"{a + b}")
}

fn main() {
	spawn work(1)
}
EOF

# a spawned or deferred METHOD carries its receiver in the argument list, and the count the
# reader sees still leaves it out (#519)
reject spawn-a-method-with-too-many-arguments E3026 '`Bx.sz` takes 0 arguments and this gives 1' <<'EOF'
struct Bx {
	pub n: int
}

impl Bx {
	fn sz() {
		print this.n
	}
}

fn main() {
	e := Bx(1)
	spawn e.sz(1)
}
EOF

reject defer-a-method-missing-an-argument E3027 '`Bx.two` needs 2 arguments and this gives 1' <<'EOF'
struct Bx {
	pub n: int
}

impl Bx {
	fn two(a: int, b: int) {
		print this.n + a + b
	}
}

fn main() {
	e := Bx(1)
	defer e.two(1)
}
EOF

reject defer-with-the-wrong-argument-type E3038 'argument 1 of `note` is str, and this gives int' <<'EOF'
fn note(s: str) {
	print(s)
}

fn main() {
	defer note(1)
	print("body")
}
EOF

# --- an optional is nobody's operand -----------------------------------------------
#
# The first version of this rule went under the EQUALITY branch and closed one operator
# family of five: a carrier is not a scalar, so every other family's own test answered
# "not my business" and `x > 0`, `x + 1`, `x & 1` and `x and true` all still reached cc.
# And a match arm builds its comparison as TEXT, so `1..=2 =>` is one more spelling that
# meets no rule of its own unless one is hung there. `nil =>` was a second, until it earned
# a refusal that names the PATTERN rather than the `==` nobody wrote; it lives in
# refuse-check now.

reject order-an-optional E3039 'an optional is not an operand of `>`' <<'EOF'
fn main() {
	x: int? = 1
	print(f"{x > 0}")
}
EOF

reject add-to-an-optional E3039 'an optional is not an operand of `+`' <<'EOF'
fn main() {
	x: int? = 1
	print(f"{x + 1}")
}
EOF

reject and-an-optional E3039 'an optional is not an operand of `and`' <<'EOF'
fn main() {
	x: bool? = true
	print(f"{x and true}")
}
EOF

reject match-an-optional-against-a-range E3039 'an optional is not an operand of `>=`' seed-gap <<'EOF'
fn f(x: int?) -> int {
	return match x {
		1..=2 => 10
		_     => 0
	}
}

fn main() {
	print(f"{f(nil)}")
}
EOF

# --- a borrow may not be captured --------------------------------------------------
#
# GRAMMAR#param: a `mut &` "cannot ESCAPE (be captured by a spawn or stored past the call)".
# `spawn` refused it in a pass of its own and `defer`, which the same sentence covers,
# reached cc — so the refusal moved to the choke point both of them share.

reject spawn-captures-a-borrow E3011 'is a `mut &` and cannot cross a `spawn`' <<'EOF'
fn bump(mut &n: int) {
	n = n + 1
}

fn main() {
	mut k := 1
	spawn bump(k)
	print(f"{k}")
}
EOF

reject defer-captures-a-borrow E3011 'is a `mut &` and cannot cross a `defer`' seed-gap <<'EOF'
fn bump(mut &n: int) {
	n = n + 1
}

fn main() {
	mut k := 1
	defer bump(k)
	print(f"{k}")
}
EOF

# --- a variant's arity, from both sides, and a default judged where it is written ---
#
# `Line(w, h) =>` against a `Line(int)` and `Line(7, 8)` are the same disagreement between
# an arm and a declaration, and both used to write a union member that was never declared.
# A DEFAULT is judged at the signature rather than at the calls that omit it: `spawn` and
# `defer` capture the defaults they backfill, so a bad one was diagnosed only when spawned,
# with a message naming an argument nobody wrote.

reject a-default-that-does-not-fit E3009 seed-gap <<'EOF'
fn f(a: int, b: str = 1) {
	print(f"{a}{b}")
}

fn main() {
	f(2)
}
EOF

# seed-gap: zerg0 accepts this, and a call that USES the default segfaults — it emits the
# literal where a pointer goes. Recorded in src/bootstrap/README.md.
reject a-mut-ref-with-a-default E3008 seed-gap <<'EOF'
fn f(a: int, mut &b: int = 0) {
	b = a
}

fn main() {
	print("declared")
}
EOF

reject a-pattern-that-binds-too-much E3010 '`Line` carries 1 argument and this pattern binds 2' <<'EOF'
enum Shape {
	Line(int)
	Dot
}

fn area(s: Shape) -> int {
	return match s {
		Shape.Line(n, m) => n
		_          => 0
	}
}

fn main() {
	print(f"{area(Shape.Dot)}")
}
EOF

reject a-construction-that-gives-too-few E3010 '`Line` carries 2 arguments and this gives 1' <<'EOF'
enum Shape {
	Line(int, int)
	Dot
}

fn main() {
	s := Shape.Line(7)
	print("built")
}
EOF

reject a-pattern-that-binds-too-few E3010 '`Line` carries 2 arguments and this pattern binds 1' <<'EOF'
enum Shape {
	Line(int, int)
	Dot
}

fn area(s: Shape) -> int {
	return match s {
		Shape.Line(n) => n
		_       => 0
	}
}

fn main() {
	print(f"{area(Shape.Dot)}")
}
EOF

reject a-construction-that-gives-too-much E3010 '`Line` carries 1 argument and this gives 2' <<'EOF'
enum Shape {
	Line(int)
	Dot
}

fn main() {
	s := Shape.Line(7, 8)
	print("built")
}
EOF

# --- group 12: the unsafe boundary, raw pointers, inline assembly ------------------
#
# `unsafe` marks a boundary the compiler does not check, so what it guards is checked instead:
# every raw-pointer OPERATION and every `asm` is legal only inside it, and both the TYPE of a
# pointer and the TYPE of an unsafe function are writable anywhere. That split is GRAMMAR's —
# describing pointer-shaped data is safe; reading through one is not.
#
# THE ASM ORDER IS A LANGUAGE RULE AND NOT AN EMITTER DETAIL. A C compiler numbers `%0`, `%1`,
# … outputs first, so an operand list written the other way round would have the reader
# counting one order and the template numbering another. Renumbering would need the emitter to
# PARSE the template, and the template is opaque — which is the whole reason it can be handed
# to `cc` unread.

reject asm-outside-unsafe E3143 'legal only inside `unsafe`' <<'EOF'
fn main() {
	asm("nop")
	print 1
}
EOF

reject asm-an-input-before-an-output E3144 'BEFORE its `in` ones' <<'EOF'
fn main() {
	mut x := 0
	y := 7
	unsafe {
		asm("mov %1, %0", in("r") y, out("=r") x)
	}
	print x
}
EOF

reject asm-template-is-not-a-string E2085 'opens with its TEMPLATE' <<'EOF'
fn main() {
	unsafe {
		asm(1)
	}
	print 1
}
EOF

reject asm-constraint-is-not-a-string E2086 'CONSTRAINT is a string literal' <<'EOF'
fn main() {
	y := 1
	unsafe {
		asm("nop", in(2) y)
	}
	print 1
}
EOF

reject asm-operand-head-is-none-of-the-four E2087 'in`, `out`, `inout` or `clobber`' <<'EOF'
fn main() {
	mut x := 0
	unsafe {
		asm("nop", into("=r") x)
	}
	print x
}
EOF

reject a-raw-pointer-operation-outside-unsafe E3145 'raw-pointer operation' <<'EOF'
fn main() {
	mut n := 1
	p := addr(n)
	print 1
}
EOF

reject a-load-through-an-untyped-pointer E3146 'needs a pointee' <<'EOF'
fn main() {
	mut n := 1
	unsafe {
		b := ptr(addr(n))
		print b.load()
	}
}
EOF

reject a-pointer-operation-with-the-wrong-arity E3147 '`load` takes 0 arguments' <<'EOF'
fn main() {
	mut n := 1
	unsafe {
		p: ptr[int] = addr(n)
		print p.load(1)
	}
}
EOF

reject a-pointer-cast-of-something-that-is-not-an-address E3148 'a value is not an address' <<'EOF'
fn main() {
	b := true
	unsafe {
		p := ptr(b)
		print 1
	}
}
EOF

# --- `#[derive(From)]` --------------------------------------------------------------
#
# It wraps a VARIANT'S PAYLOAD into the enum that holds it, so the three refusals are about
# what it has to read: a type with no variants, two variants that would give one payload type
# two conversions, and an enum with no payload to wrap at all.

reject derive-from-on-a-struct E4090 'is not an enum' <<'EOF'
#[derive(From)]
struct Q {
	pub y: int
}

fn main() { print 1 }
EOF

reject derive-from-two-variants-of-one-type E4091 'both carry a `P`' <<'EOF'
struct P {
	pub x: int
}

#[derive(From)]
enum E {
	A(P)
	B(P)
}

fn main() { print 1 }
EOF

reject derive-from-with-nothing-to-wrap E4092 'no variant of `E` carries exactly one' <<'EOF'
#[derive(From)]
enum E {
	A
	B
}

fn main() { print 1 }
EOF

# --- the command literal -----------------------------------------------------------
#
# `` `ls -l` `` IS `os.command(["ls", "-l"])` — an argument vector and no shell — so the two
# refusals are about the argument vector: a hole is ONE argument and cannot be joined to the
# text beside it, and a literal names a program to run.
#
# THE THIRD IS ABOUT THE MODULE. Without the import the desugared call reaches "undefined name
# `os`", which names a word the reader did not write; the literal is what they wrote.

reject command-literal-hole-inside-a-word E2081 'is ONE argument' <<'EOF'
import "os"

fn main() {
	x := "X"
	p := f`echo -{x}`
	print p.wait()
}
EOF

reject command-literal-hole-with-two-expressions E2084 'a single expression' <<'EOF'
import "os"

fn main() {
	x := "X"
	p := f`echo {x 1}`
	print p.wait()
}
EOF

reject command-literal-with-no-program E2082 'names the program to run' <<'EOF'
import "os"

fn main() {
	p := ``
	print p.wait()
}
EOF

reject command-literal-without-the-os-import E2083 'does not `import "os"`' <<'EOF'
fn main() {
	p := `echo hi`
	print p.wait()
}
EOF

# --- the f-string's tails ---------------------------------------------------------
#
# A SPEC AND ITS VALUE ARE BOTH IN THE SOURCE — the spec is a literal and the type is inferred
# — so a program the runtime would end the same way on every run is refused here instead. The
# sentences are the runtime's own, because they answer the same question one stage earlier.
#
# THE BRACE IS A FORM AND NOT A MEANING: GRAMMAR#fmt-char excludes `{` and `}`, so Python's
# nested replacement field is not derived here, and it used to reach the runtime as an
# unreadable spec.

reject fstring-spec-an-int-cannot-render E3142 'an int renders as `b`, `o`, `x`, `X`, `c` or `d`' seed-gap <<'EOF'
fn main() {
	n := 42
	print f"{n:z}"
}
EOF

reject fstring-spec-a-float-cannot-render E3142 'a float renders as `e`, `f` or `g`' seed-gap <<'EOF'
fn main() {
	pi := 3.5
	print f"{pi:d}"
}
EOF

reject fstring-spec-holds-a-brace E2080 'a brace is not one' <<'EOF'
fn main() {
	n := 42
	print f"{n:>{4}}"
}
EOF

# --- the fixed-size array ---------------------------------------------------------
#
# The LENGTH IS PART OF THE TYPE, which is the whole of what separates `[T; N]` from a list —
# so a literal of the wrong length, a constant index outside it, and a method that would
# change the size are all mistakes the type already knows about. Each is checked at compile
# time rather than left to the bound check that guards a variable index.
#
# The CONSTANT INDEX is the seed's gap: it has no array type at all, so what it refuses is the
# type, and a rule about an index inside one is a rule it never reaches.

reject array-length-that-is-not-a-constant E2079 'an array length is a compile-time constant' <<'EOF'
fn f() -> int {
	return 3
}

fn main() {
	xs: [int; f()] = [1, 2, 3]
	print xs[0]
}
EOF

reject array-literal-of-the-wrong-length E3139 'takes 3 element(s) and this literal has 2' <<'EOF'
fn main() {
	xs: [int; 3] = [1, 2]
	print xs[0]
}
EOF

reject array-constant-index-outside-the-length E3140 'is outside [int; 3]' seed-gap <<'EOF'
fn main() {
	xs: [int; 3] = [1, 2, 3]
	print xs[5]
}
EOF

reject array-has-no-append E3141 'an array answers `len`' <<'EOF'
fn main() {
	mut xs: [int; 2] = [1, 2]
	xs.append(3)
	print xs[0]
}
EOF

# --- a borrow needs a place ------------------------------------------------------
#
# A `mut &` argument is the caller's own storage handed over to be written. `m["k"]` reads
# like one and is not: it lowers to a statement expression, so `&` on it reached cc.

reject a-borrow-of-a-map-index E3022 <<'EOF'
fn poke(mut &n: int) {
	n = 5
}

fn main() {
	mut m: map[str, int] = {"k": 1}
	poke(m["k"])
	print(f"{m["k"]}")
}
EOF

# --- a `mut &` through a function VALUE ------------------------------------------
#
# `mut &` is part of the TYPE (GRAMMAR#param-type), so a call through a value reads the
# convention from what it is calling rather than from a name it has not got. These are the
# three rules that used to be unreachable because the type itself was refused: two function
# types that differ only in the marker are different types, and the borrow rules hold at a
# call site with no name exactly as they do at one with a name.
#
# THE TWO BORROW RULES ARE THE SEED'S GAP, and a familiar one: the seed reads a `mut &` from
# the callee's NAME, so a call through a value asks the rules of nothing at all and takes the
# address of whatever it was handed. That is the same gap the shipping compiler had until the
# marker moved into the type.

reject bind-a-mut-ref-fn-to-a-plain-fn-type E3033 'cannot bind fn(mut &int) -> void to a fn(int) -> void binding' <<'EOF'
fn bump(mut &n: int) {
	n = n + 1
}

fn main() {
	f: fn (int) = bump
	mut x := 1
	f(x)
	print x
}
EOF

reject bind-a-plain-fn-to-a-mut-ref-fn-type E3033 'cannot bind fn(int) -> void to a fn(mut &int) -> void binding' <<'EOF'
fn plain(n: int) {
	print n
}

fn main() {
	f: fn (mut &int) = plain
	mut x := 1
	f(x)
	print x
}
EOF

reject a-borrow-of-a-value-through-a-fn-value E3022 'argument 1 of this call' seed-gap <<'EOF'
fn bump(mut &n: int) {
	n = n + 1
}

fn main() {
	f: fn (mut &int) = bump
	f(1 + 2)
	print 1
}
EOF

reject a-write-back-to-a-non-mut-through-a-fn-value E3024 'argument 1 of this call' seed-gap <<'EOF'
fn bump(mut &n: int) {
	n = n + 1
}

fn main() {
	f: fn (mut &int) = bump
	x := 1
	f(x)
	print x
}
EOF

# --- a write needs storage all the way down -------------------------------------
#
# `chk_root_name` asks what the target is rooted at; these are the STEPS between. Each of
# them stores into a value C has no address for, and cc said "expression is not assignable"
# about a statement expression this compiler wrote.

reject store-through-a-map-index E3012 'cannot store through a map index' <<'EOF'
fn main() {
	mut d: map[str, list[int]] = {"k": [1, 2]}
	d["k"][0] = 7
	print("x")
}
EOF

reject store-through-a-call-result E3012 'cannot store through a call result' <<'EOF'
fn get() -> list[int] {
	return [1, 2]
}

fn main() {
	get()[0] = 99
	print("x")
}
EOF

# A FIELD STEP IS A STEP (#337). The question was put to index steps only, so a field read
# out of a map's element was stepped over and the index under it reads from a name: cc said
# "expression is not assignable" for an `int` field and "cannot take the address of an
# rvalue" for a `str` one, which is why two field types are held. The longer path, the map
# reached through a list, and the leaf of a tuple target are the same step further in.
reject store-to-a-field-of-a-map-element E3012 'cannot store through a map index' <<'EOF'
struct P {
	pub n: int
}

fn main() {
	mut m := {"k": P(1)}
	m["k"].n = 2
	print m["k"].n
}
EOF

reject store-to-a-str-field-of-a-map-element E3012 'cannot store through a map index' <<'EOF'
struct P {
	pub s: str
}

fn main() {
	mut m := {1: P("a")}
	m[1].s = "z"
	print m[1].s
}
EOF

reject store-to-a-field-path-of-a-map-element E3012 'cannot store through a map index' <<'EOF'
struct Q {
	pub n: int
}

struct P {
	pub q: Q
}

fn main() {
	mut m := {"k": P(Q(1))}
	m["k"].q.n = 2
	print m["k"].q.n
}
EOF

reject store-to-a-field-of-a-map-element-in-a-list E3012 'cannot store through a map index' <<'EOF'
struct P {
	pub n: int
}

fn main() {
	mut ms := [{"k": P(1)}]
	ms[0]["k"].n = 2
	print ms[0]["k"].n
}
EOF

reject store-to-a-field-of-a-map-element-in-a-tuple-target E3012 'cannot store through a map index' <<'EOF'
struct P {
	pub n: int
}

fn main() {
	mut m := {"k": P(1)}
	mut a := 0
	(a, m["k"].n) = (1, 2)
	print a + m["k"].n
}
EOF

# AND A STEP IS ASKED ABOUT ITSELF (#338). A subrange reads from a place and is not one: it
# is the list the slice built, and the assignment took that list's address.
reject store-to-a-slice E3012 'cannot store through a slice' <<'EOF'
fn main() {
	mut xs := [1, 2]
	xs[0..1] = [3]
	print xs.len()
}
EOF

reject store-to-a-slice-of-a-field E3012 'cannot store through a slice' <<'EOF'
struct P {
	pub xs: list[str]
}

fn main() {
	mut p := P(["a", "b"])
	p.xs[0..1] = ["c"]
	print p.xs.len()
}
EOF

# --- the checked index asks about one thing --------------------------------------
#
# `get` is built on a list and on a map, so what is left to turn away is the program's own
# mistake: an argument count that is not one, said in the container's own word, and a `get`
# on a set — which has membership and nothing to hand back, so the name is not one it answers.

reject list-get-takes-one-index E4116 'asks about one index, and this gives 0' <<'EOF'
fn main() {
	xs := [1]
	print xs.get() ?? 0
}
EOF

reject map-get-takes-one-key E4116 'asks about one key, and this gives 2' <<'EOF'
fn main() {
	m := {"a": 1}
	print m.get("a", "b") ?? 0
}
EOF

reject set-has-no-get E3134 'the method `get` on a set[int]' <<'EOF'
fn main() {
	s := set([1, 2])
	print s.has(1)
	print s.get(1)
}
EOF

# --- a match answers one type ----------------------------------------------------
#
# The whole match took its type from the FIRST arm, the only one anything looked at, so a
# later arm answering something else went to cc — as a WARNING under clang, which links.

reject match-arms-disagree E3021 <<'EOF'
fn pick(n: int) -> int {
	return match n {
		0 => 1
		_ => "other"
	}
}

fn main() {
	print(pick(0))
}
EOF

# --- an optional is not its payload, at any slot ----------------------------------
#
# chk_fits answered yes to every `T?` handed to a value slot, on the promise that emit had a
# better sentence. Only the annotated binding did (E4021), so the other slots reached cc with a
# carrier struct where a scalar goes. Each slot now says it in its own words.

reject an-optional-into-a-value-argument E3038 'argument 1 of `take` is int, and this gives int?' <<'EOF'
fn pick(n: int) -> int? {
	return n if n > 0
	return nil
}

fn take(n: int) {
	print n
}

fn main() {
	take(pick(1))
}
EOF

reject an-optional-returned-as-a-value E3032 "this function's answer is int, and this gives int?" <<'EOF'
fn pick(n: int) -> int? {
	return n if n > 0
	return nil
}

fn f() -> int {
	return pick(1)
}

fn main() {
	print f()
}
EOF

reject an-optional-assigned-to-a-value E3037 'cannot assign int? to `x`, which holds int' <<'EOF'
fn pick(n: int) -> int? {
	return n if n > 0
	return nil
}

fn main() {
	mut x := 1
	x = pick(1)
	print x
}
EOF

reject an-optional-assigned-to-a-field E3037 'cannot assign int? to that part of `s`, which holds int' <<'EOF'
fn pick(n: int) -> int? {
	return n if n > 0
	return nil
}

struct S {
	pub a: int
}

fn main() {
	mut s := S(1)
	s.a = pick(1)
	print s.a
}
EOF

reject an-optional-assigned-to-an-element E3037 'cannot assign int? to that part of `xs`, which holds int' <<'EOF'
fn pick(n: int) -> int? {
	return n if n > 0
	return nil
}

fn main() {
	mut xs := [1, 2]
	xs[0] = pick(1)
	print xs[0]
}
EOF

reject an-optional-written-into-a-map E3036 'the value written into this map is int, and this gives int?' <<'EOF'
fn pick(n: int) -> int? {
	return n if n > 0
	return nil
}

fn main() {
	mut m := {"a": 1}
	m["b"] = pick(1)
	print m["a"]
}
EOF

reject an-optional-into-a-struct-field E3036 'the field `a` of `S` is int, and this gives int?' <<'EOF'
fn pick(n: int) -> int? {
	return n if n > 0
	return nil
}

struct S {
	pub a: int
}

fn main() {
	s := S(pick(1))
	print s.a
}
EOF

reject an-optional-as-a-later-list-element E3036 'element 2 of this list literal is int, and this gives int?' <<'EOF'
fn pick(n: int) -> int? {
	return n if n > 0
	return nil
}

fn main() {
	xs := [2, pick(1)]
	print xs[0]
}
EOF

# A LIST LITERAL WITH NO DECLARED TYPE FOLLOWS THE BINDING RULE wherever it stands (#481): its
# elements meet at one type, and an element that fits none of theirs is refused as it is in
# `xs := [1, "s"]`. In a tuple, a `print` or a `for` the literal used to be built from its
# elements as they stood. Both orders are refused (#518): the meet never reads source order.
reject a-str-after-an-int-in-a-tuples-list E3036 'element 2 of this list literal is int, and this gives str' <<'EOF'
fn main() {
	t := (1, [1, "s"])
	print t
}
EOF

reject an-int-after-a-str-in-a-printed-list E3036 'element 2 of this list literal is str, and this gives int' <<'EOF'
fn main() {
	print ["s", 1]
}
EOF

reject a-float-name-after-an-int-name-in-a-tuples-list E3036 'element 2 of this list literal is int, and this gives float' <<'EOF'
fn main() {
	n := 3
	f := 2.5
	print (1, [n, f])
}
EOF

reject a-byte-after-an-out-of-range-int-in-a-tuples-list E3036 'element 2 of this list literal is int, and this gives byte' <<'EOF'
fn main() {
	b: byte = 7
	print (1, [300, b])
}
EOF

reject a-str-after-an-int-in-a-for-list E3036 'element 2 of this list literal is int, and this gives str' <<'EOF'
fn main() {
	for e in [1, "s"] {
		print e
	}
}
EOF

reject an-optional-as-a-later-map-value E3036 'a value of this map literal is int, and this gives int?' <<'EOF'
fn pick(n: int) -> int? {
	return n if n > 0
	return nil
}

fn main() {
	m := {"a": 2, "b": pick(1)}
	print m["a"]
}
EOF

reject an-optional-as-an-array-element E3028 'element 2 of this list literal is int, and this gives int?' <<'EOF'
fn pick(n: int) -> int? {
	return n if n > 0
	return nil
}

fn main() {
	a: [int; 2] = [2, pick(1)]
	print a[0]
}
EOF

reject an-optional-appended-to-a-value-list E3036 'the element `append` adds is int, and this gives int?' <<'EOF'
fn pick(n: int) -> int? {
	return n if n > 0
	return nil
}

fn main() {
	mut xs := [1]
	xs.append(pick(1))
	print xs[0]
}
EOF

# the binding keeps its own sentence, which names the three unwraps: the slot rule above does
# not speak for it.
reject an-optional-bound-to-a-value E4021 'unwrap it with' <<'EOF'
fn pick(n: int) -> int? {
	return n if n > 0
	return nil
}

fn main() {
	x: int = pick(1)
	print x
}
EOF

# --- a `T` arm and a `T?` arm are two types (#437) -------------------------------
#
# chk_fits lets a bare value into a carrier SLOT, and the arm and branch rules asked it, so one
# order of the pair passed — and the two lowered into one C conditional that cc refused. A
# sibling arm is not a slot: the pair is refused in either order, under a `T?` context too.

reject a-match-answering-a-value-then-an-optional E3021 'its arms give int and int?' <<'EOF'
fn pick(n: int) -> int? {
	return n if n > 0
	return nil
}

fn main() {
	x := 1
	print match x {
		0 => 1
		_ => pick(x)
	}
}
EOF

reject a-match-answering-an-optional-then-a-value E3021 'its arms give int? and int' seed-gap <<'EOF'
fn pick(n: int) -> int? {
	return n if n > 0
	return nil
}

fn main() {
	x := 1
	y := match x {
		0 => pick(x)
		_ => 1
	}
	print y!
}
EOF

reject a-match-of-value-and-optional-arms-under-an-annotation E3021 'its arms give int and int?' <<'EOF'
fn pick(n: int) -> int? {
	return n if n > 0
	return nil
}

fn main() {
	x := 1
	y: int? = match x {
		0 => 1
		_ => pick(x)
	}
	print y ?? 0
}
EOF

reject an-if-answering-a-value-then-an-optional E3020 'its branches give int and int?' <<'EOF'
fn pick(n: int) -> int? {
	return n if n > 0
	return nil
}

fn main() {
	x := 1
	y := if x > 0 { 2 } else { pick(x) }
	print y
}
EOF

reject an-if-answering-an-optional-then-a-value E3020 'its branches give int? and int' <<'EOF'
fn pick(n: int) -> int? {
	return n if n > 0
	return nil
}

fn main() {
	x := 1
	y := if x > 0 { pick(x) } else { 2 }
	print y ?? 0
}
EOF

reject an-if-of-value-and-optional-branches-returned-as-optional E3020 'its branches give int and int?' <<'EOF'
fn pick(n: int) -> int? {
	return n if n > 0
	return nil
}

fn f(x: int) -> int? {
	return if x > 0 { 2 } else { pick(x) }
}

fn main() {
	print f(1) ?? 0
}
EOF

# --- a spec value and its implementer are two types ------------------------------------
#
# chk_fits lets an implementer into a spec SLOT, which builds a box, and the arm and branch rules
# asked it, so a spec-first pair passed — and the unboxed implementer met the box in one C
# conditional that cc refused. A sibling is not a slot: the pair is refused in either order.

reject an-if-answering-a-spec-then-its-implementer E3020 'its branches give Sz and Q' <<'EOF'
spec Sz {
	fn sz() -> int
}

struct Q {
	pub y: int
}

impl Sz for Q {
	fn sz() -> int {
		return this.y
	}
}

fn main() {
	e: Sz = Q(1)
	f := if e.sz() == 1 { e } else { Q(3) }
	print f.sz()
}
EOF

reject a-match-answering-a-spec-then-its-implementer E3021 'its arms give Sz and Q' <<'EOF'
spec Sz {
	fn sz() -> int
}

struct Q {
	pub y: int
}

impl Sz for Q {
	fn sz() -> int {
		return this.y
	}
}

fn main() {
	e: Sz = Q(1)
	f := match e.sz() {
		1 => e
		_ => Q(3)
	}
	print f.sz()
}
EOF

reject an-if-of-a-result-and-a-value E3020 'its branches give Result[int] and int' <<'EOF'
fn r(n: int) -> Result[int] {
	return n
}

fn main() {
	x := 1
	y := if x > 0 { r(0) } else { 2 }
	print y ?? 0
}
EOF

# a `nil` branch fits a slot that holds absence, and a sibling branch is no slot. Beside a `T?`
# it is the optional's absent side; beside anything else, with no `T?` slot around the `if`,
# the `if` took the other branch's type and the `nil` read back as a zero — and beside a
# `Result[T]`, which takes no `nil`, it reached cc.
reject an-if-of-a-value-and-nil-with-no-slot E3020 'its branches give int and nil' <<'EOF'
fn main() {
	x := 0
	y := if x > 0 { 3 } else { nil }
	print y
}
EOF

reject an-if-of-a-str-and-nil-with-no-slot E3020 'its branches give str and nil' <<'EOF'
fn main() {
	x := 0
	y := if x > 0 { "s" } else { nil }
	print y
}
EOF

reject an-if-of-a-result-and-nil E3020 'its branches give Result[int] and nil' <<'EOF'
fn r(n: int) -> Result[int] {
	return n
}

fn main() {
	x := 1
	y := if x > 0 { r(0) } else { nil }
	print y ?? 9
}
EOF

reject a-match-of-a-result-and-nil E3021 'its arms give Result[int] and nil' <<'EOF'
fn r(n: int) -> Result[int] {
	return n
}

fn main() {
	x := 1
	y := match x {
		0 => r(0)
		_ => nil
	}
	print y ?? 9
}
EOF

# --- a container's elements are its own type ---------------------------------------
#
# A bare value is injected into a carrier when it is WRITTEN. A `list[int]` that already exists
# has no carrier around its elements, so read as a `list[int?]` each int was a tag: `ys[0] ?? 9`
# answered 9 for a list holding 7. Its elements must match exactly, wherever it lands.

reject a-value-list-bound-as-an-optional-list E3033 'cannot bind list[int] to a list[int?] binding' <<'EOF'
fn main() {
	b := [7, 8]
	ys: list[int?] = b
	print ys[0] ?? 9
}
EOF

reject a-value-list-passed-as-an-optional-list E3038 'argument 1 of `f` is list[int?], and this gives list[int]' <<'EOF'
fn f(ys: list[int?]) {
	print ys[0] ?? 9
}

fn main() {
	b := [7, 8]
	f(b)
}
EOF

reject a-value-map-bound-as-an-optional-map E3033 'cannot bind map[str, int] to a map[str, int?] binding' <<'EOF'
fn main() {
	b := {"a": 7}
	m: map[str, int?] = b
	print m["a"] ?? 9
}
EOF

reject a-match-of-an-optional-list-and-a-value-list E3021 'its arms give list[int?] and list[int]' <<'EOF'
fn main() {
	x := 2
	a: list[int?] = [nil, 5]
	b := [7, 8]
	ys := match x {
		1 => a
		_ => b
	}
	print ys[0] ?? 9
}
EOF

reject an-if-of-a-value-list-and-an-optional-list E3020 'its branches give list[int] and list[int?]' <<'EOF'
fn main() {
	x := 2
	b := [7, 8]
	a: list[int?] = [nil, 5]
	ys := if x > 1 { b } else { a }
	print ys[0]
}
EOF

# --- `this` is a method's receiver, and nothing else -----------------------------
#
# GRAMMAR#keyword makes `this` a reserved word, and GRAMMAR#param says it is NOT a parameter,
# that a `fn` whose body uses it with no instance bound is a compile error, and that the self
# type is `This`. The seed enforces all of it. `zerg` enforced none of it: every naming
# position read `cur(p).lexeme` — whatever token was there — so `this` passed as a
# parameter, a field, a function, a type, a variant, a pattern binding. In a METHOD it
# reached cc, because the parser has already put a `this` at parameter 0.

reject this-as-a-parameter E2013 'is a reserved word and cannot name a parameter' <<'EOF'
fn f(this: int) -> int {
	return this
}

fn main() {
	print(f(7))
}
EOF

reject this-as-a-method-parameter E2013 'is a reserved word and cannot name a parameter' <<'EOF'
struct P {
	pub x: int
}

impl P {
	fn get(this: int) -> int {
		return 1
	}
}

fn main() {
	print(1)
}
EOF

reject this-as-a-field E2013 'is a reserved word and cannot name a struct field' <<'EOF'
struct P {
	pub this: int
}

fn main() {
	p := P(1)
	print(p.this)
}
EOF

reject this-as-a-function E2013 'is a reserved word and cannot name a function' <<'EOF'
fn this() -> int {
	return 1
}

fn main() {
	print(this())
}
EOF

reject this-as-a-type E2013 'is a reserved word and cannot name a struct' <<'EOF'
struct this {
	pub x: int
}

fn main() {
	print(1)
}
EOF

reject this-as-a-variant E2013 'is a reserved word and cannot name an enum variant' <<'EOF'
enum E {
	this
	B
}

fn main() {
	print(1)
}
EOF

reject this-as-a-pattern-binding E2013 'is a reserved word and cannot name a pattern binding' <<'EOF'
enum E {
	A(int)
	B
}

fn main() {
	e := E.A(7)
	print(match e {
		E.A(this) => this
		_ => 0
	})
}
EOF

# `This` IS RESERVED TOO, and it is the one reserved word the lexer reads as an ordinary
# identifier: it is the SELF TYPE, written by every `impl` and declared by none. A migration
# is what found it — `enum Kind { … This … }` had a variant with that name, and once a
# variant had to be written through its enum there was no telling `Kind.This` the value from
# `This` the type.
#
# The seed has no reserved-name rule at all for it, which is why these four are marked: it
# refuses `this` only because its lexer makes that a keyword token, and `This` is not one.
reject capital-this-as-a-variant E2013 'cannot name an enum variant' seed-gap <<'EOF'
enum E {
	This
	B
}

fn main() {
	print 1
}
EOF

reject capital-this-as-a-type E2013 'cannot name a struct' seed-gap <<'EOF'
struct This {
	pub x: int
}

fn main() {
	print 1
}
EOF

reject capital-this-as-a-function E2013 'cannot name a function' seed-gap <<'EOF'
fn This() {
	print 1
}

fn main() {
	This()
}
EOF

reject capital-this-as-a-parameter E2013 'cannot name a parameter' seed-gap <<'EOF'
fn f(This: int) {
	print This
}

fn main() {
	f(1)
}
EOF

# A TYPE ALIAS is a declaration like any other, and it was the one that never asked. Every
# naming position above reaches p_name and is answered there; `type X = Y` read its own
# identifier with a bare `expect`, so `type This = int` declared the self type as a synonym
# for `int` at module level while `This` inside an `impl` went on meaning the implementing
# type — the same word with two meanings in one program, which is exactly what reserving it
# is for.
reject capital-this-as-a-type-alias E2013 'cannot name a type alias' seed-gap <<'EOF'
type This = int

fn main() {
	print 1
}
EOF

reject this-outside-a-method E3068 <<'EOF'
fn f() -> int {
	return this
}

fn main() {
	print(1)
}
EOF

reject self-type-outside-an-impl E3062 <<'EOF'
fn f() -> This {
	return 1
}

fn main() {
	print(1)
}
EOF

# --- a borrow needs both halves, and may not alias -------------------------------
#
# GRAMMAR#param — "the CALLER decides whether its variable is `mut`, the CALLEE decides
# via `mut &` whether it writes back, so a caller-visible mutation needs BOTH", and a
# borrow "cannot ALIAS (the same variable to two `mut &` in one call), which keeps it safe
# with no borrow checker". Only the callee's half was ever read.

reject mut-ref-of-an-immutable E3024 'writes back to `k`, which is not `mut`' <<'EOF'
fn bump(mut &n: int) {
	n = n + 1
}

fn main() {
	k := 1
	bump(k)
	print(f"{k}")
}
EOF

reject mut-ref-aliased E3025 <<'EOF'
fn two(mut &a: int, mut &b: int) {
	a = a + 1
	b = b + 10
}

fn main() {
	mut k := 0
	two(k, k)
	print(f"{k}")
}
EOF

reject mut-fn-on-an-immutable-receiver E3024 'which is a `mut fn`, writes back to `p`' <<'EOF'
struct P {
	pub x: int
}

impl P {
	mut fn bump() {
		this.x = this.x + 1
	}
}

fn main() {
	p := P(1)
	p.bump()
	print(f"{p.x}")
}
EOF

# GRAMMAR#fn-decl — `mut fn` is meaningful only on a method; "a free function or closure
# has no receiver, so it is never `mut fn`". The token fell into the top-level skip, so the
# `mut` was swallowed and the function compiled as if it had never been written.
reject mut-fn-free-function E2019 at=1:1 seed-gap <<'EOF'
mut fn f() -> int {
	return 1
}

fn main() {
	print(f())
}
EOF

# --- an enum is a strong type, and a qualification must be true ------------------
#
# `Red == Apple` — one variant of each of two unrelated enums — answered `true`, because an
# enum is not a scalar and the equality branch returned early for it, leaving the tags to be
# compared as whatever C made of them. Both are tag 0.

reject compare-two-enums E3045 'cannot compare Color and Fruit' <<'EOF'
enum Color {
	Red
	Green
}

enum Fruit {
	Apple
}

fn main() {
	print(f"{Color.Red == Fruit.Apple}")
}
EOF

reject compare-an-enum-and-an-int E3045 'cannot compare Color and int' <<'EOF'
enum Color {
	Red
	Green
}

fn main() {
	c := Color.Red
	print(f"{c == 0}")
}
EOF

reject qualify-with-the-wrong-enum E4031 <<'EOF'
enum Color {
	Red
}

enum Fruit {
	Apple
}

fn main() {
	c := Color.Apple
	print(f"{int(c)}")
}
EOF

reject qualify-a-name-that-is-not-a-variant E4030 <<'EOF'
enum Color {
	Red
}

fn main() {
	c := Color.Purple
	print(f"{int(c)}")
}
EOF

# AND THE SENTENCE HAS TO BE TRUE ABOUT THE PROGRAM. E4031 used to read the FLAT variant
# table — which enum declares this bare name, program-wide, first — so with two enums that
# both declare a `Red` it said "`Red` is a variant of `Color`, not of `Fruit`" about a `Fruit`
# that has one, and the second enum's variant was unreachable. The shared name is in this case
# on purpose: it is what the rule used to answer from, and the finding is about `Apple`.
reject qualify-with-the-wrong-enum-of-two-that-share-a-name E4031 '`Apple` is a variant of `Fruit`, not of `Color`' <<'EOF'
enum Color {
	Red
	Green
}

enum Fruit {
	Red
	Apple
}

fn main() {
	c := Color.Apple
	print(f"{int(c)}")
}
EOF

# --- a place is a place all the way down, and a conversion takes a value ---------
#
# Four shapes reached cc as "cannot take the address of an rvalue": `c_is_place` asked
# about the LAST step of a path, and the map-index lowering never bound a non-place at all.
# `list[int]()` was worse — the parser indexed an empty argument list, so the COMPILER
# aborted with its own IndexError, no place and no form named.

reject convert-nothing-to-a-list E2028 <<'EOF'
fn main() {
	xs := list[int]()
	print(f"{xs.len()}")
}
EOF

reject convert-nothing-to-an-int E2026 <<'EOF'
fn main() {
	print(f"{int()}")
}
EOF

reject convert-two-values E2027 <<'EOF'
fn main() {
	print(f"{int(1, 2)}")
}
EOF

# --- and it takes a value it can READ --------------------------------------------
#
# `int(s)`, `uint(s)` and `float(s)` parse a number out of a str; no other target does
# (docs/runtime/builtins.md, "Parsing a string"). `bool(s)` and `byte(s)` fell through to
# a C cast OF THE POINTER, so `bool(s)` was every non-empty string's `true` and `byte(s)`
# was an address's low octet — both silent, both wrong.
#
# A composite is not a scalar to re-construct at all, and that one reached cc.

reject parse-a-str-as-a-bool E3065 <<'EOF'
fn main() {
	print(f"{bool("1")}")
}
EOF

reject parse-a-str-as-a-byte E3065 <<'EOF'
fn main() {
	print(f"{byte("65")}")
}
EOF

reject convert-a-list-to-an-int E4029 <<'EOF'
fn main() {
	xs := [1, 2]
	print(f"{int(xs)}")
}
EOF

# The SAME rule with a NAMED type as the source, which is a different path through it: the
# conversion asks what the name is REPRESENTED by, and a struct is represented by itself.
# While the type tables were four, "is it a typedef" and "what is it underneath" were the
# same scan of the same list, so a name with no row answered "not a typedef" for free. With
# one table every type name has a row, and the second question had to learn to ask the kind
# — an unguarded read answered UNKNOWN for a struct, which is the one answer that makes this
# rule stand down, and `((int64_t)(zg_p))` went to cc.
#
# No emitted byte moved. A valid program never converts a struct, so the differential that
# accepted that refactor could not have seen it: what a compiler REFUSES is not visible in
# what it emits.
reject convert-a-struct-to-an-int E4029 <<'EOF'
struct P {
	pub v: int
}

fn main() {
	p := P(1)
	print(f"{int(p)}")
}
EOF

# --- and a str is not a container to subscript -----------------------------------
#
# docs/core/types.md: a str "iterates as `rune` and is NOT indexable" — it is UTF-8, so a
# subscript would name a byte and not a character. The emitter named every other
# non-container and let a str through to the LIST path: `s[0]` read a `const char*` as a
# list header and printed a different number every run, and `s[1..3]` reached cc.

reject index-a-str E3019 <<'EOF'
fn main() {
	s := "hello"
	print(f"{s[0]}")
}
EOF

reject slice-a-str E3019 <<'EOF'
fn main() {
	s := "hello"
	print(s[1..3])
}
EOF

# THE SAME RULE, SEEN THROUGH `assert` — and the reason the two below are here is not E3019
# at all. `assert` hoists each operand of its condition into a temporary of its own so that
# the failure message can report the value without running the condition twice, and a
# temporary is a binding in the ordinary environment: a rejected operand left it there with
# no type, every read of it came back _E3069 undefined name `zga_l3c9`_, and the reader was
# told about a name that appears nowhere in their file. One per conjunct, so an `and` with
# two bad operands answered with three messages for two mistakes.
#
# `one-finding` is the whole claim, and the assertion above about minted names is the other
# half of it: the count catches the cascade and the vocabulary catches what it said.
#
# The SEED refuses both for a reason of its own — `assert` is not a word it knows
# (src/bootstrap/README.md) — so its half of this gate is honest about the program and says
# nothing about the rule. Only `zerg`'s answer is normative here, which is what that split
# is for.
reject assert-on-a-str-index E3019 one-finding <<'EOF'
fn main() {
	s := "hello"
	assert s[0] == 104
}
EOF

reject assert-and-on-two-str-indexes E3019 one-finding <<'EOF'
fn main() {
	s := "hello"
	t := "world"
	assert s[0] == 104 and t[1] == 111
}
EOF

# A TEMPLATE SHARES THE ONE FLAT FUNCTION NAMESPACE, and it used to skip the rules that say
# so — it is removed from the program before the pass holding them runs. Every collision was
# therefore silent AND the template won, including against a module: `strconv.to_string` and a
# local `to_string[T]` are one name here, and the local one answered.

#
# ONE PAIR, ONE REPORT (#388): a pair that holds a template is E3060's or E3061's, and E4073
# stays quiet about it — in either source order. It is suppressed PER PAIR, not per name: two
# plain `idg`s beside a template still meet each other, and E4073 says where the first PLAIN
# one is, never the template's line.
reject generic-shadows-a-plain-function E3061 one-finding <<'EOF'
fn idg[T](x: T) -> T {
	return x
}

fn idg(x: int) -> int {
	return x + 100
}

fn main() {
	print(f"{idg(1)}")
}
EOF

reject a-plain-function-then-a-generic-of-its-name E3061 at=5:1 one-finding <<'EOF'
fn idg(x: int) -> int {
	return x + 100
}

fn idg[T](x: T) -> T {
	return x
}

fn main() {
	print(f"{idg(1)}")
}
EOF

reject generic-declared-twice E3060 one-finding <<'EOF'
fn idg[T](x: T) -> T {
	return x
}

fn idg[U](x: U, y: U) -> U {
	return y
}

fn main() {
	print(f"{idg(1)}")
}
EOF

reject two-plain-functions-beside-a-generic-of-their-name E3061 'E4073 `idg` is declared twice in this file — the first is at line 5' findings=2 <<'EOF'
fn idg[T](x: T) -> T {
	return x
}

fn idg(x: int) -> int {
	return x + 100
}

fn idg(x: int) -> int {
	return x + 200
}

fn main() {
	print(f"{idg(1)}")
}
EOF

# A RULE THAT DOES REACH AN INSTANCE NAMES ITS TEMPLATE. Another module's private generic is
# refused at a call as any private function is, and the row the rule reads is the instance's:
# the message said `least$int`, and `least$_28_int_2c__20_str_29_` for a tuple argument.
reject a-module-private-generic E3001 '`least` is not a public member of' <<'EOF'
import "./lib"

fn main() {
	print lib.least((1, "a"), (2, "b"))
}
--- lib/mod.zg
fn least[T: Ord](a: T, b: T) -> T {
	return a if a < b
	return b
}

pub fn other() -> int {
	return least(2, 1)
}
EOF

# AND WHEN A SECOND FILE DECLARES ONE TOO. Each template is its file's (#380) and is kept under
# a key of its file's, so the instance the rule reads is that key's — and the sentence still
# names `least`, as written, never the key nor a mangled instance.
reject a-module-private-generic-beside-own E3001 '`least` is not a public member of' <<'EOF'
import "./lib"

fn least[T: Ord](a: T, b: T) -> T {
	return a if a < b
	return b
}

fn main() {
	print least(1, 2)
	print lib.least((1, "a"), (2, "b"))
}
--- lib/mod.zg
fn least[T: Ord](a: T, b: T) -> T {
	return a if a < b
	return b
}

pub fn other() -> int {
	return least(2, 1)
}
EOF

# AND A BARE CALL TO A NAME TWO OTHER MODULES DECLARE AS A GENERIC. Neither template is this
# file's, so the call meets the rule a bare call to another file's private name meets — the
# same E3001 one declaring module gets — and not an undefined name.
reject a-generic-two-modules-declare-called-bare E3001 '`least` is not a public member of' <<'EOF'
import "./a"
import "./b"

fn main() {
	print least(1, 2)
	print a.x()
	print b.x()
}
--- a/mod.zg
fn least[T: Ord](p: T, q: T) -> T {
	return p if p < q
	return q
}

pub fn x() -> int {
	return least(1, 2)
}
--- b/mod.zg
fn least[T: Ord](p: T, q: T) -> T {
	return q
}

pub fn x() -> int {
	return least(1, 2)
}
EOF

reject a-sibling-generic-named-bare E3114 '`least` is declared in' seed-gap one-finding <<'EOF'
import "./pair"

fn main() {
	print pair.both()
}
--- pair/one.zg
pub fn least[T: Ord](a: T, b: T) -> T {
	return a if a < b
	return b
}
--- pair/two.zg
pub fn both() -> int {
	return least(2, 1)
}
--- pair/mod.zg
import pub "./one"
import pub "./two"
EOF

# A SIBLING'S PRIVATE NAME CALLED BARE IS E3001 ALONE (#384). E3114's fix — spell it
# `one.least` — cannot work for a name its file never exported, so the privacy rule speaks and
# the spelling rule stays quiet; the PUBLIC name above keeps E3114 alone. Plain and generic
# are two cases because they reach the rule through different rows: a function's own, and an
# instance's that carries its template's file and `pub`.
reject a-sibling-private-fn-named-bare E3001 '`least` is not a public member of' seed-gap one-finding <<'EOF'
import "./pair"

fn main() {
	print pair.both()
}
--- pair/one.zg
fn least(a: int, b: int) -> int {
	return a if a < b
	return b
}
--- pair/two.zg
pub fn both() -> int {
	return least(2, 1)
}
--- pair/mod.zg
import pub "./one"
import pub "./two"
EOF

# THE SAME NAME TAKEN AS A VALUE (#390). `f := least` used to emit the thunk without
# asking the two questions the call above asks, so a sibling's private fn was a value
# where the call is E3001. The `pub` sibling is E3114 alone, the spelling rule, which
# speaks only once privacy has stayed quiet. The seed keys a function by its module and
# builds both.
reject a-sibling-private-fn-taken-as-a-value E3001 '`least` is not a public member of' seed-gap one-finding <<'EOF'
import "./pair"

fn main() {
	print pair.both()
}
--- pair/one.zg
fn least(a: int, b: int) -> int {
	return a if a < b
	return b
}
--- pair/two.zg
pub fn both() -> int {
	f := least
	return f(2, 1)
}
--- pair/mod.zg
import pub "./one"
import pub "./two"
EOF

reject a-sibling-public-fn-taken-as-a-value E3114 'spell it `one.least`' seed-gap one-finding <<'EOF'
import "./pair"

fn main() {
	print pair.both()
}
--- pair/one.zg
pub fn least(a: int, b: int) -> int {
	return a if a < b
	return b
}
--- pair/two.zg
pub fn both() -> int {
	f := least
	return f(2, 1)
}
--- pair/mod.zg
import pub "./one"
import pub "./two"
EOF

reject a-sibling-private-generic-named-bare E3001 '`least` is not a public member of' seed-gap one-finding <<'EOF'
import "./pair"

fn main() {
	print pair.both()
}
--- pair/one.zg
fn least[T: Ord](a: T, b: T) -> T {
	return a if a < b
	return b
}
--- pair/two.zg
pub fn both() -> int {
	return least(2, 1)
}
--- pair/mod.zg
import pub "./one"
import pub "./two"
EOF

# AND WHEN TWO SIBLINGS DECLARE IT. Neither template is the caller's, so the call falls back
# to the first declaring file's (#380), and that route meets the same one rule.
reject two-sibling-private-generics-named-bare E3001 '`least` is not a public member of' one-finding <<'EOF'
import "./pair"

fn main() {
	print pair.both()
}
--- pair/one.zg
fn least[T: Ord](a: T, b: T) -> T {
	return a if a < b
	return b
}
--- pair/three.zg
fn least[T: Ord](a: T, b: T) -> T {
	return b if a < b
	return a
}
--- pair/two.zg
pub fn both() -> int {
	return least(2, 1)
}
--- pair/mod.zg
import pub "./one"
import pub "./two"
import pub "./three"
EOF

# A SIBLING QUALIFIER NAMES THAT FILE'S TEMPLATE (#391). `two.least` is `two.zg`'s even when
# `one.zg` is recorded first and declares `least` too. Both are private, so the finding is
# E3001 naming `two.zg`: naming `one.zg` would be the module scan keeping the first file.
reject a-sibling-qualifier-naming-that-files-private-generic E3001 'pair/two.zg` — the file' one-finding <<'EOF'
import "./pair"

fn main() {
	print pair.go()
}
--- pair/one.zg
fn least[T](a: T, b: T) -> T {
	return a
}
--- pair/two.zg
fn least[T](a: T, b: T) -> T {
	return b
}
--- pair/mm.zg
import "./two"

pub fn go() -> int {
	return two.least(1, 2)
}
--- pair/mod.zg
import (
	pub "./one"
	pub "./two"
	pub "./mm"
)
EOF

# AND WHEN THE OTHER FILE'S IS `pub`. The module scan prefers that public template, so
# `two.least` used to be answered from `one.zg` — or told to spell `two.least`, which this
# file already does. The private file was named, and the finding names it.
reject a-sibling-qualifier-naming-the-private-generic-beside-a-public-one E3001 'pair/two.zg` — the file' one-finding <<'EOF'
import "./pair"

fn main() {
	print pair.go()
}
--- pair/one.zg
pub fn least[T](a: T, b: T) -> T {
	return a
}
--- pair/two.zg
fn least[T](a: T, b: T) -> T {
	return b
}
--- pair/mm.zg
import "./two"

pub fn go() -> int {
	return two.least(1, 2)
}
--- pair/mod.zg
import (
	pub "./one"
	pub "./two"
	pub "./mm"
)
EOF

# `spawn` OF THE SAME QUALIFIER. The thunk names the specialization directly, so the visibility
# rule has to be asked there too: otherwise a private template `two.zg` keeps is reached.
reject a-sibling-private-generic-spawned E3001 'pair/two.zg` — the file' one-finding <<'EOF'
import "./pair"

fn main() {
	print pair.go()
}
--- pair/one.zg
fn least[T](a: T, b: T) -> T {
	return a
}
--- pair/two.zg
fn least[T](a: T, b: T) -> T {
	return b
}
--- pair/mm.zg
import "./two"

pub fn go() -> int {
	spawn two.least(1, 2)
	return 0
}
--- pair/mod.zg
import (
	pub "./one"
	pub "./two"
	pub "./mm"
)
EOF

# TWO `pub` TEMPLATES, NAMED AS THE MODULE. A sibling qualifier chooses its file; the module's
# qualifier cannot. The collision is reported at the second public template, which is where
# the scan sees it (E4077).
reject two-public-generics-of-one-module-named-from-outside E4077 'both define `least`' <<'EOF'
import "./pair"

fn main() {
	print pair.least(1, 2)
}
--- pair/one.zg
pub fn least[T](a: T, b: T) -> T {
	return a
}
--- pair/two.zg
pub fn least[T](a: T, b: T) -> T {
	return b
}
--- pair/mod.zg
import (
	pub "./one"
	pub "./two"
)
EOF

reject an-unsafe-group-generic-called-from-safe E3083 '`poke` is declared inside a module-level' <<'EOF'
unsafe {
	fn poke[T](x: T) -> T {
		return x
	}
}

fn main() {
	print poke(1)
}
EOF

# --- and a literal is a value the type can hold -----------------------------------
#
# docs/core/types.md: "A literal that does not fit its required type is a COMPILE ERROR …
# never a runtime overflow", and the chapter's own deviation note says an int literal past
# i64 "is still rejected". It was not: the lexer accumulated the digits in a wrapping i64,
# so three literals gave three wrong numbers with no diagnostic anywhere.

reject int-literal-past-i64 E3018 <<'EOF'
fn main() {
	print(f"{9223372036854775808}")
}
EOF

reject int-literal-far-past-i64 E3018 <<'EOF'
fn main() {
	print(f"{99999999999999999999999}")
}
EOF

reject hex-literal-past-i64 E3018 <<'EOF'
fn main() {
	print(f"{0xFFFFFFFFFFFFFFFFF}")
}
EOF

# A RUNE's bound is not a width, so a literal meets a predicate rather than a range: `rune`
# is "a single valid Unicode code point" (docs/core/types.md), and U+D800..U+DFFF are UTF-16
# surrogates, which are not characters. The second case is the one a width test cannot see —
# 55296 fits an i32 comfortably, and no rune holds it.

reject rune-literal-past-the-last-code-point E3029 'is not a value a rune holds' <<'EOF'
fn main() {
	r: rune = 1114112
	print(f"{int(r)}")
}
EOF

reject rune-literal-inside-the-surrogates E3029 'is not a value a rune holds' <<'EOF'
fn main() {
	r: rune = 55296
	print(f"{int(r)}")
}
EOF

# --- a declared interface means its members exist -------------------------------
#
# A `spec` is otherwise read and DROPPED — it is not a type and nothing dispatches on it —
# so `impl Show for P { }` with no `show` compiled and ran, and the declared interface meant
# nothing at all. This is a LANGUAGE rule and no future feature makes it legal, which is why
# it lives here and not with the not-yet-built forms next door.

reject impl-misses-a-required-member E3017 'does not implement `show`' seed-gap <<'EOF'
struct P {
	pub n: int
}

spec Show {
	fn show() -> int
}

impl Show for P {
}

fn main() {
	print("x")
}
EOF

reject impl-misses-one-of-two E3017 'does not implement `tag`' seed-gap <<'EOF'
struct P {
	pub n: int
}

spec Show {
	fn show() -> int
	fn tag() -> int
}

impl Show for P {
	fn show() -> int {
		return this.n
	}
}

fn main() {
	print("x")
}
EOF

# --- and a member that is there but is not the one the spec asked for -------------
#
# A spec guarantees a SIGNATURE. The check compared NAMES — a spec was a token scan into a
# comma-joined list of them — so every one of these compiled and ran:
#
#   fn tag() -> str          satisfying   fn tag(n: int) -> int
#   spec Ord: Eq             requiring    nothing at all of Eq
#   impl Nope for A          naming       a spec that does not exist
#
# Position matters because Zerg has positional calls: if the order were free, every call
# through a spec would have to be written with named arguments.

reject impl-returns-the-wrong-type E3016 'it returns str, and the spec declares int' seed-gap <<'EOF'
spec Tag {
	fn tag() -> int
}

struct A {
	pub v: int
}

impl Tag for A {
	fn tag() -> str {
		return "x"
	}
}

fn main() {
	print(A(1).tag())
}
EOF

reject impl-takes-the-wrong-count E3016 'it takes 0 arguments, and the spec declares 1' seed-gap <<'EOF'
spec Tag {
	fn tag(n: int) -> int
}

struct A {
	pub v: int
}

impl Tag for A {
	fn tag() -> int {
		return 1
	}
}

fn main() {
	print(A(1).tag())
}
EOF

reject impl-renames-a-parameter E3016 'a named argument selects by that name' seed-gap <<'EOF'
spec Tag {
	fn tag(n: int) -> int
}

struct A {
	pub v: int
}

impl Tag for A {
	fn tag(m: int) -> int {
		return m
	}
}

fn main() {
	print(A(1).tag(2))
}
EOF

reject impl-drops-the-by-ref E3016 'is not `mut &` and the spec' seed-gap <<'EOF'
spec Tag {
	fn tag(mut &n: int) -> int
}

struct A {
	pub v: int
}

impl Tag for A {
	fn tag(n: int) -> int {
		return n
	}
}

fn main() {
	mut k := 1
	print(A(1).tag(k))
}
EOF

reject impl-adds-a-default E3016 'has a default and the spec declares none' seed-gap <<'EOF'
spec Tag {
	fn tag(n: int) -> int
}

struct A {
	pub v: int
}

impl Tag for A {
	fn tag(n: int = 5) -> int {
		return n
	}
}

fn main() {
	print(A(1).tag(2))
}
EOF

reject impl-drops-the-mut-fn E3016 'it is not a `mut fn` and the spec' seed-gap <<'EOF'
spec Bump {
	mut fn bump() -> int
}

struct A {
	pub v: int
}

impl Bump for A {
	fn bump() -> int {
		return 2
	}
}

fn main() {
	mut a := A(1)
	print(f"{a.bump()}")
}
EOF

reject impl-adds-a-mut-fn E3016 'it is a `mut fn` and the spec' <<'EOF'
spec Bump {
	fn bump() -> int
}

struct A {
	pub v: int
}

impl Bump for A {
	mut fn bump() -> int {
		return 2
	}
}

fn main() {
	mut a := A(1)
	print(f"{a.bump()}")
}
EOF

reject impl-breaks-the-self-type E3016 'parameter `other` is int, and the spec declares A' seed-gap <<'EOF'
spec Same {
	fn same(other: This) -> bool
}

struct A {
	pub v: int
}

impl Same for A {
	fn same(other: int) -> bool {
		return this.v == other
	}
}

fn main() {
	print(A(1).same(1))
}
EOF

reject impl-breaks-a-spec-parameter E3016 'parameter `k` is str, and the spec declares int' <<'EOF'
spec Ix[K] {
	fn at(k: K) -> int
}

struct A {
	pub v: int
}

impl Ix[int] for A {
	fn at(k: str) -> int {
		return this.v
	}
}

fn main() {
	print(A(1).at("x"))
}
EOF

reject super-spec-is-not-satisfied E3017 'does not implement `same`, which `Same` requires' <<'EOF'
spec Same {
	fn same() -> bool
}

spec Ranked: Same {
	fn lt() -> bool
}

struct A {
	pub v: int
}

impl Ranked for A {
	fn lt() -> bool {
		return false
	}
}

fn main() {
	print(A(1).lt())
}
EOF

reject impl-of-a-spec-that-does-not-exist E3013 <<'EOF'
struct A {
	pub v: int
}

impl Nope for A {
	fn f() -> int {
		return 1
	}
}

fn main() {
	print(A(1).f())
}
EOF

reject a-type-declares-a-method-twice E4025 <<'EOF'
spec Tag {
	fn tag() -> int
}

struct A {
	pub v: int
}

impl Tag for A {
	fn tag() -> int {
		return 1
	}
}

impl Tag for A {
	fn tag() -> int {
		return 2
	}
}

fn main() {
	print(A(1).tag())
}
EOF

reject impl-does-not-bind-a-spec-parameter E3014 <<'EOF'
spec Ix[K] {
	fn at(k: K) -> int
}

struct A {
	pub v: int
}

impl Ix for A {
	fn at(k: int) -> int {
		return k
	}
}

fn main() {
	print(A(1).at(2))
}
EOF

# --- the top level is one namespace ----------------------------------------------
#
# A struct, an enum, a type declaration, a spec, a free function and a module constant all
# live in it — every module flattens into one scope here, and GRAMMAR's construction note
# puts a type name into the VALUE namespace besides ("a type and a function cannot share a
# name (a duplicate is an error — Zerg has no overloading)"), since `struct User` is what
# makes `User(…)` a call. Nothing checked most of it, and the shapes failed several
# different ways: two structs MERGED into one of both their fields, two of the same reached
# cc as a "typedef redefinition" against .zerg-cache, two specs were simply accepted, and a
# type beside a function reached cc as "redefinition of 'zg_Foo' as different kind of
# symbol" — after `Foo(3)` had already been read as the CONSTRUCTOR rather than the call
# the program wrote.
#
# One walk answers all of it (c_build_top_names), which is why the constant-versus-function
# pair is here rather than in a section of its own: it used to be a second check, in the
# constant walk, and a second check had a second extent — it knew about functions and not
# about types, so `const A := 1` beside `struct A` went straight to cc.

# The construction below reports E3067 as well, because this rule RECORDS now rather than
# ending the run: `A(7)` is read against the second declaration, whose `w` it leaves unset.
# The follow-on is deliberate and c_dup_say's comment says why, so this case does not pin a
# count — a later change that suppressed it would be a decision, and one this file should be
# made to state rather than absorb.
# TWO FILES of one module declaring a PUBLIC type, which is what is left of E3078: a thing
# the reader can only have done across files, and since #201 only for a name one program
# still spells once — a private struct, enum or `type` is its file's. The same-file half is
# E4073 below, and the pair mirrors E4077 / E4073 for functions — a rule whose two halves
# have different LIFETIMES is two rules, and types had one.
reject two-files-of-one-module-declaring-a-struct E3078 'any other type name is one name across the program' <<'EOF'
import "./one"

fn main() {
	print(f"{one.make().v}")
}
--- one/a.zg
pub struct A {
	pub v: int
}

pub fn make() -> A {
	return A(1)
}
--- one/b.zg
pub struct A {
	pub w: str
}
--- one/mod.zg
import pub "./a"
import pub "./b"
EOF

# A PRIVATE TYPE IS ITS FILE'S (#201), and each file names its own `P` bare — but a TYPE
# POSITION drops the qualifier it is written with, so a file that declares a `P` and also
# writes `sink.P` in a type spells two declarations alike, and is refused rather than read
# as the wrong one; the expression `sink.P(3)` keeps its qualifier and is not refused.
reject a-type-position-naming-another-files-type-beside-this-files-own E3158 '`sink.P` in a type position is spelled as this file' seed-gap <<'EOF'
import "./sink"

struct P {
	pub name: str
}

fn main() {
	q: sink.P = sink.P(3)
	print(q.x)
	print(P("own").name)
}
--- sink/mod.zg
pub struct P {
	pub x: int
}
EOF

# EVERY FINDING NAMES THE TYPE AS ITS FILE WROTE IT. Two files each declaring a private `P`
# are two types, which the compiler keeps apart under names of its own — and a sentence
# about either one says `P`, whichever file it is in.
reject a-private-type-of-two-files-is-named-as-written E3033 'cannot bind int to a P binding' <<'EOF'
import "./sink"

struct P {
	pub name: str
}

fn main() {
	print(P("a").name)
	print(sink.get())
}
--- sink/mod.zg
struct P {
	pub x: int
}

pub fn get() -> int {
	p: P = 5
	return p.x
}
EOF

reject a-private-type-declared-twice-in-one-file-beside-another-files E4073 '`P` is declared twice in this file' seed-gap <<'EOF'
import "./sink"

struct P {
	pub name: str
}

fn main() {
	print(P("a").name)
	print(sink.get())
}
--- sink/mod.zg
struct P {
	pub x: int
}

struct P {
	pub y: int
}

pub fn get() -> int {
	return 1
}
EOF

reject a-struct-declared-twice E4073 'the first is at line 1' <<'EOF'
struct A {
	pub v: int
}

struct A {
	pub w: str
}

fn main() {
	print(f"{A(7).v}")
}
EOF

reject an-enum-declared-twice E4073 'the first is at line 1' seed-gap <<'EOF'
enum E {
	X
}

enum E {
	Y
}

fn main() {
	print(f"{int(E.X)}")
}
EOF

reject a-spec-declared-twice E4073 'the first is at line 1' seed-gap <<'EOF'
spec Tag {
	fn tag() -> int
}

spec Tag {
	fn other() -> int
}

struct A {
	pub v: int
}

impl Tag for A {
	fn tag() -> int {
		return 1
	}
}

fn main() {
	print(f"{A(1).tag()}")
}
EOF

reject a-struct-and-a-spec-share-a-name E3077 'once as a struct, once as a spec' seed-gap <<'EOF'
struct A {
	pub v: int
}

spec A {
	fn f() -> int
}

fn main() {
	print(f"{A(1).v}")
}
EOF

# and the pairings a TYPE makes with a FUNCTION, which is the half GRAMMAR states outright
# and nothing enforced. All four kinds of type are here because all four spell a different
# C declaration and each failed cc its own way, and both source orders are here because the
# finding must land on the `fn` either way: a FnDecl knows its place and a struct does not,
# so walking the types first is what makes this whole family a rule that says WHERE.

reject a-struct-and-a-function-share-a-name E3077 'once as a struct, once as a function' at=5:1 <<'EOF'
struct A {
	pub v: int
}

fn A(n: int) -> int {
	return n
}

fn main() {
	print "ok"
}
EOF

reject a-function-and-a-struct-share-a-name E3077 'once as a struct, once as a function' at=1:1 <<'EOF'
fn A(n: int) -> int {
	return n
}

struct A {
	pub v: int
}

fn main() {
	print "ok"
}
EOF

reject an-enum-and-a-function-share-a-name E3077 'once as an enum, once as a function' at=5:1 <<'EOF'
enum E {
	X
}

fn E(n: int) -> int {
	return n
}

fn main() {
	print "ok"
}
EOF

reject a-typedef-and-a-function-share-a-name E3077 'once as a type declaration, once as a function' at=3:1 <<'EOF'
type Celsius = int

fn Celsius(n: int) -> int {
	return n
}

fn main() {
	print "ok"
}
EOF

reject a-spec-and-a-function-share-a-name E3077 'once as a spec, once as a function' at=5:1 <<'EOF'
spec Tag {
	fn tag() -> int
}

fn Tag(n: int) -> int {
	return n
}

fn main() {
	print "ok"
}
EOF

# A TEMPLATE IS A NAME TOO. `fn Box[T](…)` is removed from the program before the passes
# that lower it, on the grounds that a template is not a function — but it still claims
# `Box` at the top level, and `Box(3)` beside `struct Box` quietly meant the constructor.
# This case is what holds the name walk to the list that still has the templates in it.
reject a-generic-function-and-a-struct-share-a-name E3077 'once as a struct, once as a function' at=5:1 <<'EOF'
struct Box {
	pub v: int
}

fn Box[T](x: T) -> T {
	return x
}

fn main() {
	print "ok"
}
EOF

# and the pairings a MODULE CONSTANT makes. The constant-versus-function pair was already
# refused; the constant-versus-type pair is what the separate check could not see, and it
# is the case that would go quiet again the day this rule is asked in two places. Every one
# of them is reported at the CONSTANT, which is where the old check reported it from.
reject a-struct-and-a-module-constant-share-a-name E3077 'once as a struct, once as a module constant' at=1:1 <<'EOF'
const A := 1

struct A {
	pub v: int
}

fn main() {
	print "ok"
}
EOF

reject const-taking-a-function-name E3077 'once as a function, once as a module constant' at=1:1 <<'EOF'
const f := 1

fn f() {
	print "x"
}

fn main() {
	print "ok"
}
EOF

reject function-taking-a-const-name E3077 'once as a function, once as a module constant' at=5:1 <<'EOF'
fn f() {
	print "x"
}

const f := 1

fn main() {
	print "ok"
}
EOF

# and one level down, where the same question has the same answer and three more ways of
# going wrong: a repeated FIELD and a repeated PARAMETER both reached cc as a C redefinition
# against .zerg-cache, and a repeated VARIANT was accepted — the second took the next
# discriminant, so it was unreachable, and a `match` naming the first was "exhaustive" over
# an enum that had two.

reject a-field-declared-twice E4027 'declares a field named `v` twice' seed-gap <<'EOF'
struct A {
	pub v: int
	pub v: str
}

fn main() {
	print("x")
}
EOF

reject a-variant-declared-twice E4027 'declares a variant named `X` twice' seed-gap <<'EOF'
enum E {
	X
	X
}

fn main() {
	print(f"{int(E.X)}")
}
EOF

reject a-parameter-declared-twice E3063 <<'EOF'
fn f(a: int, a: int) -> int {
	return a
}

fn main() {
	print(f"{f(1, 2)}")
}
EOF

# --- a tuple type has two elements ------------------------------------------------
#
# GRAMMAR#tuple-type says two or more. `(T)` is a grouped type everywhere else in the language and
# `()` is not a type at all — a function with no result returns nothing, which `-> ` says by
# being absent. The whole tuple TYPE was unparsed until this branch, so every position that
# wanted one reported whatever token came next instead: five positions, five messages.

reject a-one-element-tuple-type E2014 <<'EOF'
fn f() -> (int) {
	return 1
}

fn main() {
	print(f())
}
EOF

# --- a reserved word cannot name a binding either -------------------------------
#
# The last naming position that read whatever token was there. A binding is recognised by
# the SHAPE `name := …`, so a keyword in the name slot matched no arm, fell through to the
# expression fallback, and was reported as `` `:=` is not an expression`` — the token after
# the name rather than the reserved word in it. `print := 1` never even got that far: the
# `print` statement arm answered first and read `:= 1` as the thing to print.

reject reserved-word-as-a-binding E2025 <<'EOF'
fn main() {
	this := 1
	print(f"{this}")
}
EOF

reject reserved-word-as-a-loop-binding E2013 'cannot name a loop binding' <<'EOF'
fn main() {
	xs: list[int] = [1, 2]
	for this in xs {
		print(f"{this}")
	}
}
EOF

reject reserved-word-as-an-if-let-binding E2013 'cannot name an `if let` binding' <<'EOF'
fn main() {
	o: int? = 5
	if this := o {
		print(f"{this}")
	}
	print("x")
}
EOF

reject statement-keyword-as-a-binding E2025 <<'EOF'
fn main() {
	print := 1
	print(f"{print}")
}
EOF

# --- the SELECTOR half of the same rule -------------------------------------------------
#
# `GRAMMAR#keyword` says outright that none of them can be an identifier, and `GRAMMAR#postfix`
# derives `'.' identifier` and `'.' dec-int`. Every DECLARING position above already answers
# that way; the postfix did not — it read whatever token followed the `.` as a field name and
# handed it downstream, so `x.if` was answered by the CHECKER as ``E3072 no field `if` on int``:
# a sentence that treats a reserved word as a field somebody might plausibly have declared.
#
# The four sites that read a selector — `.` and `?.`, in `parse_postfix` and in
# `parse_chain_tail` — now share one function, because a rule written at one of four slots is
# the shape of bug this repo keeps finding.
reject a-reserved-word-as-a-field E2048 '`if` is a reserved word' <<'EOF'
fn main() {
	x := 1
	print x.if
}
EOF

# THE SWALLOWED LINE, and it is why this belongs at the postfix rather than at the checker.
# A `.` suppresses ASI, so the `print` on the NEXT line was read as the field name of `1.` and
# the line vanished from the program — what got reported was `2`, on a line that is correct,
# under E2005. Two statements in, three lines down, about the wrong one.
reject a-dot-that-eats-the-next-line E2048 '`print` is a reserved word' <<'EOF'
fn main() {
	print 1.
	print 2
}
EOF

# NOT A NAME AT ALL is the rest of the production, and it went the same way: an operator or a
# literal after the `.` became a "field" whose name is `+` or `"a"`, and E3072 said no int has
# one. The seed has asked for "a field name or tuple index" since it was written and is the
# oracle for all four of these.
reject a-field-name-that-is-not-a-name E2049 'found `+`' <<'EOF'
fn main() {
	x := 1
	print x.+
}
EOF

# `?.` derives ONLY an identifier — a tuple index is on `.` alone (GRAMMAR#postfix) — and this
# read the `0` as a field, reaching the checker as ``no field `0` on (int, int)``, with no code
# and no place on it at all.
reject a-tuple-index-through-an-optional-chain E2049 'after `?.`' <<'EOF'
fn main() {
	t := (1, 2)
	p: (int, int)? = t
	print p?.0
}
EOF

# --- a type is not called ------------------------------------------------------------
#
# GRAMMAR#postfix: a `[ … ]` after a name is an index, so `map[str, int](…)` calls nothing. It
# was refused as a constructor not yet built (`E9067`); GRAMMAR derives none, and an empty map
# is the literal `{:}`. A built-in container's type arguments are not a genericity it lacks —
# `map` takes exactly two — so "`map` is not generic" would be false; the sentence names the
# literal instead.
reject a-map-type-called-as-a-constructor E2094 'an empty map is the literal `{:}`' <<'EOF'
fn main() {
	m := map[str, int]()
	print m.len()
}
EOF

reject a-map-type-called-into-a-typed-binding E2094 'is not a constructor' <<'EOF'
fn main() {
	m: map[str, int] = map[str, int]()
	print m.len()
}
EOF

# GRAMMAR#type-decl derives no generics. `type X[T] = …` was refused as an alias not yet built
# (`E9075`); a parameterized newtype is a generic `struct`, and a `type` lowers to its scalar
# root, which no type argument reaches. The seed builds the alias, which is its gap.
reject a-generic-type-alias E2098 'a `type` takes no generics' seed-gap <<'EOF'
type Pairs[T] = list[T]

fn main() {
	print 0
}
EOF

reject a-generic-type-alias-over-a-tuple E2098 '`type Pair[…] = …`' seed-gap <<'EOF'
type Pair[T] = (T, T)

fn main() {
	print 0
}
EOF

# --- the decorator set is closed -----------------------------------------------
#
# A decorator is a compiler directive, and the set is compiler-owned (docs/core/decorators.md):
# a name not on that page is not a directive in any Zerg, so it is rejected rather than
# refused. `#[dyn]` is a name the seed reserves; `zerg` reads it as unknown.
reject unknown-decorator E2076 'the decorator `#[dyn]`' <<'EOF'
#[dyn]
struct P {
	pub x: int
}

fn main() { print 1 }
EOF

# `#[repr]`, `#[packed]` and `#[align]` were RESERVED, refused as an unbuilt layout (`E9005`).
# The language dropped them: a struct is a C struct at natural alignment already, and no program
# names a layout in bytes. So each is a name off the closed set, and the case is one per name.
reject a-former-layout-decorator-repr E2076 'the decorator `#[repr]`' <<'EOF'
#[repr]
struct P {
	pub x: int
}

fn main() { print 1 }
EOF

reject a-former-layout-decorator-packed E2076 'the decorator `#[packed]`' <<'EOF'
#[packed]
struct P {
	pub x: int
}

fn main() { print 1 }
EOF

reject a-former-layout-decorator-align E2076 'the decorator `#[align]`' <<'EOF'
#[align(16)]
struct P {
	pub x: int
}

fn main() { print 1 }
EOF

# GRAMMAR#decorator is a COMMA LIST of items, and this read the brackets as one item with a
# bag of identifiers in it: every name that was not `derive` went on as a derive argument,
# so `#[derive(Eq), frobnicate]` asked to derive `frobnicate`. Each item now gets its own
# answer, and an unknown one alone has had one all along.
reject second-decorator-in-a-comma-list E2076 'the decorator `#[frobnicate]`' <<'EOF'
#[derive(Eq), frobnicate]
struct P {
	pub v: int
}

fn main() {
	print 1
}
EOF

# --- a range operator does not end a line ---------------------------------------
#
# GRAMMAR#range-expr: `b := x in 1..` over a line holding `10` reads two ways — the open range
# and a statement, or `1..10` — and whichever one is taken drops what the other meant. Both
# compilers took one silently, and not the same one, so the seed is no oracle here. Inside `(`
# or `[` a range spans lines like any expression, and `x in 1..; f()` on one line is the open
# range; neither is refused.
reject range-ends-a-line-in-membership E2093 '`..` ends the line' seed-gap <<'EOF'
fn main() {
	x := 50
	b := x in 1..
		10
	print b
}
EOF

reject range-ends-a-line-as-a-value E2093 '`..` ends the line' <<'EOF'
fn main() {
	x := 1..
	print 3
}
EOF

reject range-ends-a-line-in-a-postfix-guard E2093 '`..` ends the line' seed-gap <<'EOF'
fn lim() -> int {
	return 10
}

fn main() {
	x := 50
	raise "no" if x in 0..
		lim()
}
EOF

reject range-ends-a-line-in-a-for-header E2093 '`..` ends the line' <<'EOF'
fn main() {
	for i in 1..
	{
		break
	}
}
EOF

reject inclusive-range-ends-a-line E2093 '`..=` ends the line' seed-gap <<'EOF'
fn main() {
	x := 50
	b := x in 1..=
		10
	print b
}
EOF

# --- a byte converts; a LIST of them does not ------------------------------------
#
# `Into` carries a `byte` into an `int` slot one value at a time. A `list[byte]` does not
# become a `list[int]`, and that is not an omission from the matrix — a conversion BUILDS the
# target value, and a container handed over whole is not built, it is reinterpreted. The
# buffer's stride is its element's size, so reading one as the other walks 8 bytes per 1-byte
# slot: `ys: list[int] = list[byte]("Hi")` printed 26952, and a longer string read past the
# end. Convert the elements, or take the bytes as bytes.

reject bind-a-byte-list-to-an-int-list E3033 'cannot bind list[byte] to a list[int] binding' <<'EOF'
fn main() {
	ys: list[int] = list[byte]("Hi")
	print(f"{ys[0]}")
}
EOF

# `take(1000)` on a `byte` parameter is the CONSTANT layer of Into: `int -> byte` is a real
# conversion, so it type-checks, and then the compiler evaluates it and reports the value
# rather than emitting the truncation cc used to complain about.
reject narrow-an-int-to-a-byte E3029 '`1000` is not a value a byte holds' <<'EOF'
fn take(b: byte) -> int {
	return int(b)
}

fn main() {
	print(f"{take(1000)}")
}
EOF

# --- a carrier's PAYLOAD is a typed position too ----------------------------------
#
# docs/core/types.md lists the positions where a value meets a declared type, and a
# carrier's payload is one of them: `int?` and `Result[int]` both promise an int, one
# indirection down. Nothing asked. The check was hand-attached at the positions somebody
# thought of, and the payload is reached by a DIFFERENT route — the declaration is fitted
# by c_carrier_fit, which lowers the payload through a second call that had no rule on it.
#
# Five of the seven below reached cc, which reported an int-conversion warning against
# generated C. The last two compiled and RAN: an int in a `float?` printed `5`, and 300 in
# a `Result[byte]` truncated in silence. Both are the same omission — the payload, not the
# carrier, is where the declared type lives.

# AND THE SENTENCE MUST NOT DROP THE `?`. The payload is where the declared type lives, so
# the comparison is right to be against the `int`; what was wrong is that the label went on
# saying "the binding `x`", so the message read `the binding `x` is int` about a binding the
# reader had declared `int?` two words earlier. The slot the value is entering is the
# carrier's payload, and the label now says which carrier.
reject str-into-an-optional-binding E3036 'the int? payload of the binding `x`' <<'EOF'
fn main() {
	x: int? = "s"
	print x ?? 0
}
EOF

reject str-into-an-optional-list-element E3036 'element 1 of this list literal is int' <<'EOF'
fn main() {
	xs: list[int?] = ["a"]
	print xs.len()
}
EOF

reject str-into-an-optional-struct-field E3036 'the field `v` of `Box`' <<'EOF'
struct Box {
	pub v: int?
}

fn main() {
	b := Box("hi")
	print "ok"
}
EOF

reject str-assigned-into-an-optional E3036 '`x` is int, and this gives str' <<'EOF'
fn main() {
	mut x: int? = 1
	x = "hi"
	print x!
}
EOF

reject str-into-a-result-left E3036 "this function's answer is int, and this gives str" <<'EOF'
fn f() -> Result[int] {
	return Either.Left("hi")
}

fn main() {
	print f()!
}
EOF

reject int-into-an-either-right E3036 "this function's answer is str, and this gives int" <<'EOF'
fn f() -> Either[int, str] {
	return Either.Right(7)
}

fn main() {
	print "ok"
}
EOF

# the two that RAN. An int64_t into a double field and an int64_t into a uint8_t are both
# legal C, so neither cc nor any gate had anything to say — the program simply answered
# something other than what it was written to answer.

# --- a channel does not carry an optional ------------------------------------------
#
# `chan[T?]` is refused by the LANGUAGE (GRAMMAR#chan-type, docs/code/coroutine.md), and
# the reason is the one fact the whole receive story rests on: a receive answers `T?`, and
# a clean close IS nil, so on a channel of optionals "a nil was sent" and "the stream is
# over" are the same observation and no operator can tell them apart.
#
# It used to be checked at the CONSTRUCTOR alone — `chan[int?](1)`, one call in the
# emitter — so every other position carrying the same type was accepted in silence: a
# parameter, a result, a struct field, a typed binding, a typedef, a chan nested inside
# another type. The rule now sits where a channel's element type is READ, which is one
# place per compiler, so each case below is the same rule arriving through a position
# rather than a rule written out per position. That is what makes this list a list of
# POSITIONS and not a list of copies.
#
# The one case that does not come through the parser is the last: a template's `chan[T]`
# becomes a `chan[int?]` by SUBSTITUTION, with nothing written in the source to point at.

reject a-channel-of-optionals-constructed E3107 <<'EOF'
fn main() {
	ch := chan[int?](1)
	print 1
}
EOF

reject a-channel-of-optionals-as-a-parameter E3107 <<'EOF'
fn f(ch: <-chan[int?]) {
	print 1
}

fn main() {
	print 2
}
EOF

reject a-channel-of-optionals-as-a-result E3107 <<'EOF'
fn f() -> chan[int?] {
	return chan[int](1)
}

fn main() {
	print 1
}
EOF

# the place is PINNED on this one, because a struct field is the position that carries no
# statement and no declaration position of its own: the finding has to come from the type
# as it is written, and nothing else here would notice it drifting to the file's first line.
reject a-channel-of-optionals-as-a-field E3107 at=2:10 <<'EOF'
struct Box {
	pub ch: chan[int?]
}

fn main() {
	print 1
}
EOF

reject a-channel-of-optionals-in-a-typed-binding E3107 <<'EOF'
fn main() {
	ch: chan[int?] = chan[int](1)
	print 1
}
EOF

reject a-channel-of-optionals-under-a-typedef E3107 <<'EOF'
type C = chan[int?]

fn main() {
	print 1
}
EOF

reject a-channel-of-optionals-inside-a-list E3107 <<'EOF'
struct Box {
	pub xs: list[chan[int?]]
}

fn main() {
	print 1
}
EOF

# by SUBSTITUTION: nothing in this source spells `chan[int?]`, and the specialization of
# `mk` for `int?` is one. The parser never sees that type, so the rule has to be on the
# substitution too — and the place it reports is not the type, which is written nowhere, but
# the CALL that chose the argument: `mk(x)` on line 9 is what makes `chan[T]` a `chan[int?]`.
reject a-channel-of-optionals-by-substitution E3107 at=9:2 <<'EOF'
fn mk[T](v: T) {
	ch := chan[T](1)
	ch <- v
	print 1
}

fn main() {
	mut x: int? = nil
	mk(x)
}
EOF

# by SPEC SUBSTITUTION, which was the FOURTH door and the one that proved a list of doors
# is the wrong shape for this rule. A spec's required signature writes `chan[K]`, and
# `impl Ix[int?]` says `K` is `int?` — so the type the impl is being held to is a
# `chan[int?]`. The checker rebuilt it by hand and asked nothing, so this position quietly
# accepted what the parser and the specializer both refuse, and named the type back in a
# mismatch message as though it were a type. The rule sits on CONSTRUCTION now (ty_chan),
# which is the one door that cannot be walked around.
#
# The place is the `impl` line, for the reason the case above gives: nothing here spells the
# type, and what chose it is `impl Ix[int?]` binding the spec's `K`.
reject a-channel-of-optionals-by-spec-substitution E3107 at=9:1 <<'EOF'
spec Ix[K] {
	fn c() -> chan[K]
}

struct A {
	pub v: int
}

impl Ix[int?] for A {
	fn c() -> int {
		return this.v
	}
}

fn main() {
	print(A(1).v)
}
EOF

# --- and a channel, a map and a carrier are COMPARED like everything else ------------
#
# `chk_fits` opened with one line — "a carrier, a channel or a map is never a mismatch" —
# and that line answered yes for every pairing whose WANTED side was one of the three,
# whatever stood on the other. It was written to protect three real reshapes: a bare value
# wrapping into a `T?` or a `Result[T]`, a bidirectional channel narrowing to one end, and
# a map literal taking its key and value types from the declaration. All three are still
# reshapes, and each now has its own clause — what they never licensed is the five below.
#
# The seed refuses every one of them, and has all along: this is a rule `zerg` lost on the
# way to self-hosting, which `make oracle` cannot see because oracle compares the two
# compilers on programs the seed ACCEPTS.

reject a-channel-of-another-element E3033 'cannot bind chan[int] to a chan[str] binding' <<'EOF'
fn main() {
	ch: chan[str] = chan[int](1)
	print 1
}
EOF

# it compiled to `zrt_chan *zg_ch = 7;`, which cc reported as an integer-to-pointer
# conversion against a line nobody wrote
reject an-int-into-a-channel E3033 'cannot bind int to a chan[int] binding' <<'EOF'
fn main() {
	ch: chan[int] = 7
	print 1
}
EOF

# --- a channel's DIRECTION, which is the other half of its type -------------------------
#
# Four rules, and until now none of them carried a code or a place — so a reader was told a
# direction was wrong and left to find which of their sends it was, and no gate could pin
# any of the four without pinning its prose. The SEED reports all four with a place, and
# numbers a call's arguments from 1 the way `E3038` does; these numbered from 0, so a reader
# following one of them looked at the wrong parameter.
#
# Two rules and not one: what a NAME MAY DO with an end (E3109-E3111) is a different question
# from where an end MAY GO (E3112), which is why the narrowing rule has a code of its own.

reject receive-on-a-send-only-channel E3109 <<'EOF'
fn take(ch: chan[int]<-) {
	print <-ch!
}

fn main() {
	c := chan[int]()
	take(c)
}
EOF

reject send-on-a-receive-only-channel E3110 <<'EOF'
fn take(ch: <-chan[int]) {
	ch <- 1
}

fn main() {
	c := chan[int]()
	take(c)
}
EOF

reject close-a-receive-only-channel E3111 <<'EOF'
fn take(ch: <-chan[int]) {
	close(ch)
}

fn main() {
	c := chan[int]()
	take(c)
}
EOF

# THE ARGUMENT IS NUMBERED FROM 1, which is what the sentence is asserted for: `take` has
# one parameter, and this used to call it argument 0.
reject a-direction-that-does-not-narrow-at-an-argument E3112 'argument 1 of `take`' <<'EOF'
fn take(ch: chan[int]<-) {
	ch <- 1
}

fn main() {
	c := chan[int]()
	r: <-chan[int] = c
	take(r)
}
EOF

reject a-direction-that-does-not-narrow-at-a-binding E3112 'binding `s`' <<'EOF'
fn main() {
	c := chan[int]()
	r: <-chan[int] = c
	s: chan[int]<- = r
	print 1
}
EOF

reject a-direction-that-does-not-narrow-at-a-return E3112 "this function's answer" <<'EOF'
fn f(c: <-chan[int]) -> chan[int]<- {
	return c
}

fn main() {
	print 1
}
EOF

reject an-int-into-a-map E3033 'cannot bind int to a map[str, int] binding' <<'EOF'
fn main() {
	m: map[str, int] = 7
	print 1
}
EOF

# a map against a map is the pairing the literal escape does NOT cover: both sides are
# maps and neither is a literal, so nothing here is taking its shape from the declaration
reject a-map-of-another-value-type E3033 'cannot bind map[str, int] to a map[str, str] binding' <<'EOF'
fn main() {
	a: map[str, int] = {"a": 1}
	b: map[str, str] = a
	print b.len()
}
EOF

# A CARRIER PASSES THROUGH OR IS INJECTED, and a carrier of another shape does neither: an
# `int?` cannot pass through into a `str?` — they are different C types — and cannot be the
# `str` payload either. It reached cc as an incompatible-pointer argument to `zrt_str_retain`.
reject an-optional-of-another-element E3033 'cannot bind int? to a str? binding' <<'EOF'
fn main() {
	y: int? = 5
	x: str? = y
	print y ?? 0
}
EOF

# --- a channel operation needs a channel --------------------------------------------
#
# `<-x`, `x <- v`, `close(x)` and a `select` arm all name an END of a channel, and the
# question of whether `x` IS one had an answer at exactly one of those six sites: `close`.
# Everywhere else the emitter asked for the element type of whatever it had been given and
# took the `TUnknown` it got back for a type, so a receive on a non-channel came out as
# `TOpt(TUnknown)` — an optional of nothing, printed `?` — and the program went on being
# compiled around it. What the reader was told about afterwards was the `?`: `` `??` on a
# ? ``, `E3117 … over a ?`, sentences about a type nothing in the source had written. Where
# the walk did not touch the broken type at all, the C came out with a carrier struct in a
# `zrt_chan *` slot and cc rejected generated code nobody wrote.
#
# The rule is one sentence in `c_chan_op_check` now, which is the place all six operations
# already went through to be told whether a DIRECTION permits them; "it is not a channel
# end at all" is the first thing that same question asks. So the cases below are again a
# list of POSITIONS, not a list of copies.
#
# The nested receive is the case that motivated the rest, and it is worth reading twice:
# `<-(<-cc)` is what the self-recursive GRAMMAR#recv-base derives, and it is ill-typed
# for a reason that has nothing to do with nesting — a receive answers `T?` (group 9), and
# `chan[int]?` is not a channel. The well-formed spelling unwraps in between, `<-((<-cc)!)`,
# and it lives in the corpus as `chan_of_chan`.

reject a-receive-of-a-receive E4043 "chan[int]? is not one" at=6:2 <<'EOF'
fn main() {
	cc := chan[chan[int]](1)
	inner := chan[int](1)
	inner <- 7
	cc <- inner
	x := <-(<-cc)
	print x ?? -1
}
EOF

reject a-receive-on-an-int E4043 "and int is not one" <<'EOF'
fn main() {
	n := 3
	x := <-n
	print x ?? -1
}
EOF

reject a-send-on-an-int E4043 "and int is not one" <<'EOF'
fn main() {
	mut n := 3
	n <- 7
	print n
}
EOF

reject a-close-on-an-int E4043 "and int is not one" <<'EOF'
fn main() {
	n := 3
	close(n)
	print n
}
EOF

reject a-select-receive-arm-on-an-int E4043 "and int is not one" <<'EOF'
fn main() {
	n := 3
	select {
		v := <-n => print v
	}
}
EOF

reject a-select-send-arm-on-an-int E4043 "and int is not one" <<'EOF'
fn main() {
	n := 3
	select {
		n <- 7 => print "sent"
	}
}
EOF

# --- what only the driver can reject ------------------------------------------------
#
# A program build needs an entry point. `program ::= stmt-list` makes a main-less source
# grammatical — script mode is real, and a module is exactly a source with no `fn main` —
# so no parser or checker rule can own this: what is ill-formed is the BUILD, an entry
# file handed to `--emit bin` that defines no entry (docs/runtime/package.md). Before the
# driver said so, the answer was the LINKER's `undefined symbol _main` against an object
# nobody wrote; the seed has enforced this rule all along, which is why no marker excuses
# it below.

reject program-without-fn-main E5001 at=1:1 <<'EOF'
x := 1
EOF

# The SAME source under `--emit lib` must stay accepted — a module is exactly a source
# with no entry point. Nothing else in the repo builds a main-less object, so the
# acceptance half of the build rule is asserted here, beside its rejection half: the
# regression this catches is the entry-point check drifting somewhere every emit stage
# passes through.
printf 'x := 1\n' >"$tmp/module-without-main.zg"
if "$ZERG" build --emit lib -o "$tmp/module-without-main.o" "$tmp/module-without-main.zg" >/dev/null 2>&1 &&
	[ -f "$tmp/module-without-main.o" ]; then
	pass=$((pass + 1))
else
	echo "LIB       module-without-main — a main-less module no longer builds with --emit lib"
	fail=$((fail + 1))
fi

# --- `-o` NAMES THE FILE WRITTEN, AT EVERY STAGE -----------------------------------
#
# It is asserted here for the reason the case above is: this file already owns the repo's
# only `-o` assertion, and no other gate runs the DRIVER rather than the language. What it
# catches is the flag meaning a different thing per stage — which is what it meant, in both
# directions. `--emit lib` appended `.o` to a path the user had spelled in full, so `-o
# out.o` wrote `out.o.o` and `out.o.o.c`; and `--emit c`, `--emit tokens` and `--emit ast`
# discarded the flag and wrote stdout, so a build that asked for a file got none, said
# nothing, and exited 0.
printf 'fn main() {\n\tprint 1\n}\n' >"$tmp/oflag.zg"

o_case() {
	local name=$1
	shift
	if "$@" >/dev/null 2>&1 && [ -s "$tmp/$name" ]; then
		pass=$((pass + 1))
	else
		echo "OUTPUT    $name — \`-o\` did not write the file it was given"
		fail=$((fail + 1))
	fi
}

o_case o-lib.o "$ZERG" build --emit lib -o "$tmp/o-lib.o" "$tmp/oflag.zg"
o_case o-emit.c "$ZERG" build --emit c -o "$tmp/o-emit.c" "$tmp/oflag.zg"
o_case o-tokens.txt "$ZERG" build --emit tokens -o "$tmp/o-tokens.txt" "$tmp/oflag.zg"
o_case o-ast.txt "$ZERG" build --emit ast -o "$tmp/o-ast.txt" "$tmp/oflag.zg"
o_case o-bin "$ZERG" build --emit bin -o "$tmp/o-bin" "$tmp/oflag.zg"

# and the suffix is NOT appended twice: `out.o.o` is what the old rule left behind.
if [ ! -e "$tmp/o-lib.o.o" ]; then
	pass=$((pass + 1))
else
	echo "OUTPUT    o-lib-double-suffix — \`--emit lib -o out.o\` wrote out.o.o"
	fail=$((fail + 1))
fi

# WITH NO `-o` the three reading stages stay on stdout, which is the pipe every other gate
# here uses: only the DEFAULT differs per stage, never what an explicit `-o` means.
if [ -n "$("$ZERG" build --emit c "$tmp/oflag.zg" 2>/dev/null)" ]; then
	pass=$((pass + 1))
else
	echo "OUTPUT    c-without-o — \`--emit c\` with no \`-o\` wrote nothing to stdout"
	fail=$((fail + 1))
fi

# --- the rendering overrides -------------------------------------------------------
#
# docs/runtime/format.md: a `display` / `debug` override is `fn display() -> str` — the
# value alone in, the text it shows as out. The shape is what the render sites dispatch
# on, so a mis-shaped one would be silently passed over; chk_render_overrides makes it a
# finding at the declaration instead. The seed has no rendering dispatch and builds both
# programs, hence seed-gap. The `mut fn` half of the same rule is pinned by the working
# corpus case's boundary (a rendering may not mutate), and the seed refuses `mut fn` for
# reasons of its own, so that spelling needs no case here.

reject display-override-with-arguments E3057 seed-gap <<'EOF'
struct Point {
	pub x: int
}

impl Point {
	fn display(width: int) -> str {
		return "bad"
	}
}

fn main() {
	print Point(1).x
}
EOF

reject display-override-wrong-answer E3059 seed-gap <<'EOF'
struct Point {
	pub x: int
}

impl Point {
	fn display() -> int {
		return 3
	}
}

fn main() {
	print Point(1).x
}
EOF

# --- translation limits --------------------------------------------------------------
#
# Deep nesting is refused by count, not parsed until the stack runs out. Every pass that
# handles an expression recurses once per level — the parser, the checker, the emitter,
# monomorphization — and each of them died of SIGSEGV, no diagnostic, exit 139, somewhere
# between 300 and 500 levels on an 8 MB stack. The bound is ZG_MAX_NESTING in parser.zg,
# a documented translation limit of this implementation (docs/conformance.md), so
# exceeding it is a permanent answer and the cases live here rather than with the
# not-yet-built forms.
#
# The claim is UNIVERSAL — however a program reaches 200 levels, the answer is this one
# refusal — so it is asserted as a matrix rather than as an example. Two SHAPES, because
# they reach the parser by different routes: `(((…)))` recurses without deepening the
# tree, and `1 + 1 + …` deepens the tree without recursing, since the precedence levels
# build a left-deep chain in a LOOP. Four PLACES, because the shape reaches a different
# set of walks in each: an ordinary body is emitted directly, a generic template body is
# rewritten by subst_expr BEFORE the emitter counts anything (a 400-term chain there was
# an unreported SIGSEGV, and it took `zerg lsp` down with it, since a guard catches a
# raise and cannot catch a signal), a module constant is emitted on its own path, and a
# default parameter is spliced into each call site.
#
# The refusal comes from the PARSER for all eight, because that is where the bound now
# is: a tree too deep is refused where it is built, so no later walk needs a counter to
# stay honest. `reject` asserts a non-zero exit AND the sentence, so a case that returned
# to crashing would report as a message mismatch on empty output — and the signal check
# in `reject` names it as the crash it is.
#
# The sources are GENERATED because a program that nests 240 levels deep is not something
# to hand-maintain; 240 clears the 200 bound while staying far under where any of the
# walks used to crash, so the refusal is the counter answering, not luck. The seed
# inherits Go's growable stack and accepts all eight — a gap its own contract records
# (src/bootstrap/README.md).

# The source reaches `reject` by process substitution and never down a pipe: every stage of
# a pipeline runs in a subshell, so a `reject` on the right of a `|` counts its verdict in a
# copy of $pass and $fail that is thrown away, and a case that fails leaves the gate green.

# deep_expr <nested|flat> writes ONE too-deep expression, with no statement around it, so
# the four placements below differ only in where they put it.
deep_expr() {
	awk -v shape="$1" 'BEGIN {
		s = "1"
		for (i = 0; i < 240; i++) {
			if (shape == "nested") s = "(" s ")"
			else s = s " + 1"
		}
		printf "%s", s
	}'
}

for shape in nested flat; do
	e=$(deep_expr "$shape")

	reject "deep-$shape-in-a-body" E2012 seed-gap \
		< <(printf 'fn main() {\n\tprint %s\n}\n' "$e")

	reject "deep-$shape-in-an-instantiated-generic" E2012 seed-gap \
		< <(printf 'fn deep[T](v: T) -> int {\n\treturn %s\n}\n\nfn main() {\n\tprint deep(1)\n}\n' "$e")

	reject "deep-$shape-in-a-module-constant" E2012 seed-gap \
		< <(printf 'K := %s\n\nfn main() {\n\tprint K\n}\n' "$e")

	reject "deep-$shape-in-a-default-parameter" E2012 seed-gap \
		< <(printf 'fn f(a: int = %s) -> int {\n\treturn a\n}\n\nfn main() {\n\tprint f()\n}\n' "$e")
done

# The ninth case, and the only one the PARSER cannot answer: a tree the compiler COMPOSES.
# Neither expression below is 200 levels deep as written, so p_expr_root passes both — but
# a call that omits a defaulted parameter has the default spliced in (c_defaults_from), and
# the emitter then walks 190 terms of default underneath 190 terms of call. The bound that
# fires is the EMITTER's (c_deeper), which is why its sentence differs, and why the counter
# is not the defence-in-depth its own header used to claim: it is the only mechanism that
# sees a depth no source expression states.
#
# 190 is chosen to sit UNDER the 200 bound on each half and over it once composed; the two
# halves are the same chain so the arithmetic is visible rather than tuned.
half=$(awk 'BEGIN { s = "1"; for (i = 0; i < 190; i++) s = s " + 1"; printf "%s", s }')
reject deep-composed-by-a-default-splice E4028 seed-gap \
	< <(printf 'fn f(a: int = %s) -> int {\n\treturn a\n}\n\nfn main() {\n\tprint f() + %s\n}\n' "$half" "$half")

# --- report ------------------------------------------------------------------------

# --- the bad paths that reached cc ------------------------------------------------------
#
# Each of these compiled to C and was reported by the C compiler, against a file under
# .zerg-cache that nobody wrote — the standing rule ("lowered correctly, or refused by name",
# docs/conformance.md) breached six times in one sweep. They are written here BEFORE the rules
# that turn them away, so the sentence each one is owed is decided by what a reader needs and
# not by whatever the fix happened to produce.

reject add-two-lists E3043 'operator `+` takes numeric operands' <<'EOF'
fn main() {
	xs := [1]
	ys := xs + [2]
	print ys.len()
}
EOF

reject subtract-two-lists E3043 'operator `-` takes numeric operands' <<'EOF'
fn main() {
	xs := [1]
	ys := xs - [2]
	print ys.len()
}
EOF

reject add-two-maps E3043 'operator `+` takes numeric operands' <<'EOF'
fn main() {
	m := {"a": 1}
	n := {"b": 2}
	o := m + n
	print o.len()
}
EOF

# THE SAME HOLE IN FOUR OF THE FIVE OPERATOR FAMILIES. Each family asks "is this a scalar of
# the wrong kind", which answers NO for a value that is not a scalar at all — so every
# aggregate walked past every one of them. Only ORDER had a rule of its own (`Ord`).

reject bitwise-on-two-lists E3042 <<'EOF'
fn main() {
	xs := [1]
	ys := xs & [2]
	print ys.len()
}
EOF

# A DECLARED TYPE ANSWERS A BITWISE OPERATOR THROUGH ITS SPEC, so one without the impl is
# told which spec it lacks — and one with it is held to the method's parameter, which is the
# call's own argument rule and not a second rule about the operator.

reject bitwise-on-a-struct-without-its-spec E3042 'implements `BitAnd`' <<'EOF'
struct P {
	pub x: int
}

fn main() {
	a := P(1)
	print (a & a).x
}
EOF

reject bitwise-spec-right-operand-is-its-parameter E3038 <<'EOF'
struct P {
	pub x: int
}

impl BitAnd for P {
	fn bitand(o: This) -> This {
		return P(this.x & o.x)
	}
}

fn main() {
	a := P(1)
	print (a & 1).x
}
EOF

# `~` IS THE PREFIX MEMBER OF THE SAME FAMILY, answered through `Not` and its `bitnot`, so a
# declared type without the impl is told the spec it lacks too.

reject complement-on-a-struct-without-its-spec E3050 'implements `Not`' <<'EOF'
struct P {
	pub x: int
}

fn main() {
	a := P(1)
	print (~a).x
}
EOF

reject logical-on-two-lists E3041 <<'EOF'
fn main() {
	xs := [1]
	print str(xs and [2])
}
EOF

reject negate-a-list E3049 <<'EOF'
fn main() {
	xs := [1]
	ys := -xs
	print ys.len()
}
EOF

reject complement-a-list E3050 <<'EOF'
fn main() {
	xs := [1]
	ys := ~xs
	print ys.len()
}
EOF

reject index-a-map-with-the-wrong-key E3036 'a key of this map[str, int] is str, and this gives int' <<'EOF'
fn main() {
	m := {"a": 1}
	print m[1]
}
EOF

reject call-a-binding-that-shadows-a-function E3066 <<'EOF'
fn f() -> int {
	return 1
}

fn main() {
	f := 2
	print f()
}
EOF

# and a closure written under that binding is asked the same question and gives the same
# answer. A closure used to skip every name a function also carries when it worked out what
# it captures, so the call below went past the local to the function and the program was
# built: a wrong answer, and a quiet one (#280). The function and the local differ in KIND
# here, so there is no reading of this program under which the call is right — the half
# where the local IS callable, and answers, is examples/24_closures.zg.
reject a-closure-calling-a-binding-that-shadows-a-function E3066 '`tally` holds an int' <<'EOF'
fn tally(x: int) -> int {
	return x + 100
}

fn main() {
	tally := 3
	h := fn () -> int {
		return tally(4)
	}
	print h()
}
EOF

reject field-on-a-non-struct E3072 <<'EOF'
fn main() {
	n := 5
	print n.a
}
EOF

# the OTHER half of the same rule, and it used to be a third of a file away with a code of
# its own: a struct that lacks the field, rather than a value that has no fields at all. It
# lived among the not-yet-built forms because it raised without a place, which is what a
# form this compiler has not reached looks like — and it is neither. It is the language's
# answer, and it is permanent.
reject field-the-struct-does-not-have E3072 <<'EOF'
struct P {
	pub n: int
}

fn main() {
	p := P(1)
	print p.z
}
EOF

# --- bad paths, sweep two: tuples, slices, iteration ------------------------------------

reject tuple-index-past-its-arity E3074 <<'EOF'
fn main() {
	t := (1, 2)
	print t.5
}
EOF

reject tuple-index-on-a-non-tuple E3073 <<'EOF'
fn main() {
	n := 5
	print n.0
}
EOF

# SILENT: a str bound on a slice was accepted and lowered, so the range walked from a pointer
reject slice-with-a-str-bound E3070 <<'EOF'
fn main() {
	xs := [1, 2]
	ys := xs["a"..1]
	print ys.len()
}
EOF

reject open-slice-with-a-str-bound E3070 <<'EOF'
fn main() {
	xs := [1, 2]
	ys := xs["a"..]
	print ys.len()
}
EOF

# A `for … in` BOUND IS AN INT, because the loop variable is one. It was asked of nothing: a str
# bound reached cc as a pointer initialising an `int64_t`, and a float one was truncated by a C
# conversion. The open range would have sent `for i in "a"..` the same way, once it was built.
reject for-range-with-a-str-bound E3036 'a bound of a `for … in` range is int, and this gives str' <<'EOF'
fn main() {
	for i in "a"..3 {
		print i
	}
}
EOF

reject for-range-with-a-float-bound E3036 'a bound of a `for … in` range is int, and this gives float' <<'EOF'
fn main() {
	for i in 0..2.5 {
		print i
	}
}
EOF

reject open-for-range-with-a-str-bound E3036 'a bound of a `for … in` range is int, and this gives str' <<'EOF'
fn main() {
	for i in "a".. {
		print i
		break
	}
}
EOF

# `..=` HAS A MANDATORY BOUND, and `nil` is an expression the parser accepts in its place —
# so `1..=nil` is the range with no upper bound that `..=` cannot be, in every position. The
# membership test read it as the open range and answered `true`.
reject inclusive-range-with-no-bound-in-a-slice E3136 <<'EOF'
fn main() {
	xs := [1, 2]
	print xs[1..=nil]
}
EOF

reject inclusive-range-with-no-bound-in-a-for E3136 <<'EOF'
fn main() {
	for i in 1..=nil {
		print i
		break
	}
}
EOF

reject inclusive-range-with-no-bound-in-membership E3136 <<'EOF'
fn main() {
	print 3 in 1..=nil
}
EOF

# AND `..nil` IS NOT THE OPEN RANGE. GRAMMAR derives `lo..` with nothing after it, and a written
# `nil` was read as that absence — so `xs[1..nil]` sliced to the end and `for i in 1..nil` never
# stopped, in a spelling no chapter gives. The sentence tells the two `nil`s apart.
reject nil-upper-bound-in-a-slice E3136 'an open range is written `500..`, with nothing after the `..`' <<'EOF'
fn main() {
	xs := [1, 2]
	print xs[1..nil]
}
EOF

reject nil-upper-bound-in-a-for E3136 'with nothing after the `..`' <<'EOF'
fn main() {
	for i in 1..nil {
		print i
		break
	}
}
EOF

reject nil-upper-bound-in-membership E3136 'with nothing after the `..`' <<'EOF'
fn main() {
	print 3 in 1..nil
}
EOF

reject nil-upper-bound-in-an-arm E3136 'with nothing after the `..`' <<'EOF'
fn main() {
	n := 3
	print match n {
		1..nil => "a"
		_ => "b"
	}
}
EOF

reject nil-upper-bound-in-a-range-value E3136 'with nothing after the `..`' <<'EOF'
fn main() {
	r := 1..nil
	print 3 in r
}
EOF

# The message named the LOOP VARIABLE as undefined, which is the consequence: the loop gave it
# no type because the thing being walked is not walkable, and `x` was blamed for it.
reject for-over-a-non-iterable E3075 <<'EOF'
fn main() {
	n := 5
	for x in n {
		print x
	}
}
EOF

# --- bad paths, sweep three: a crash and a silent import --------------------------------

# THE COMPILER SEGFAULTED on this one-line program. The cycle detector catches an indirect
# cycle (`A` holding `B` holding `A`) and skipped the simplest case of all — a field of the
# struct's own type — so the copy helper recursed until the stack ran out. A compiler that
# dies says nothing at all, about anything.
#
# A CYCLE THROUGH A CARRIER IS NO LONGER ONE OF THESE (#171). `p: P?` is a linked list, and
# the sweep breaks it at the carrier rather than refusing it — `E4026` is now the cycle with
# no carrier on it, which is what this case is and why it still stands.
reject struct-holding-itself-by-value E4026 <<'EOF'
struct P {
	pub p: P
}

fn main() {
	print 1
}
EOF

# SILENT: the import resolved to nothing and the program ran. Using the module then reported
# "the method `thing` on a ?", which names neither the module nor the import.
#
# It carried no place until the resolver was handed the `ImportDecl` rather than the path
# string — the last of the three import rules to be told which line wrote the import. The
# other half of that old sentence, a method call whose RECEIVER is the ill-formed part, is
# now the receiver's own finding (a-method-on-a-namespace-member-that-does-not-exist below).
reject import-a-module-that-does-not-exist E5002 <<'EOF'
import "nope"

fn main() {
	print 1
}
EOF

# BOTH SHAPES AT ONE NAME IS NO MODULE, and it is refused rather than ranked. `zerg` used to
# read the file and never the directory, the seed reads the directory and never the file, and
# `docs/runtime/package.md` wrote the first down as if it were a decision. Any silent
# precedence is a question a reader eventually has to ask; there should be nothing to ask.
#
# It lives here rather than beside the other import-path cases because it is the one of them
# that is not about the STRING: the path is well formed and the disk is ambiguous, so the case
# needs two files on disk to be one.
reject a-module-that-is-both-a-file-and-a-directory E5013 'is both a file and a directory' <<'EOF'
import "./two"

fn main() {
	print two.hi()
}
--- two.zg
pub fn hi() -> int {
	return 1
}
--- two/mod.zg
pub fn hi() -> int {
	return 2
}
EOF

# --- bad paths, sweep four: what `raise` takes ------------------------------------------
#
# `raise e` carries an `Err`, and `raise "…"` is the shorthand that builds one from a message
# (docs/code/errors.md). Anything else was handed to the runtime's unwind as though it were an
# Err — `raise 5` reached cc as an incompatible-type argument, and a struct the same way.

reject raise-an-int E3076 <<'EOF'
fn main() {
	raise 5
}
EOF

reject raise-a-struct E3076 <<'EOF'
struct P {
	pub a: int
}

fn main() {
	raise P(1)
}
EOF

# --- bad paths, sweep five: a constant known to fail ------------------------------------
#
# docs/core/types.md: "A conversion the compiler can carry out is carried out. `byte(300)` is
# well-formed — and then fails as a CONSTANT: the value is known, the conversion is known to
# raise, and it is reported at compile time rather than left to run." That was implemented for
# a literal ADOPTING a type (`b: byte = 300`) and not for the WRITTEN conversion beside it,
# which is the spelling the sentence uses.

reject written-byte-conversion-out-of-range E3029 'is not a value a byte holds' <<'EOF'
fn main() {
	print int(byte(300))
}
EOF

reject written-rune-conversion-out-of-range E3029 'is not a value a rune holds' <<'EOF'
fn main() {
	print int(rune(1114112))
}
EOF

reject written-uint-conversion-negative E3029 'is not a value a uint holds' <<'EOF'
fn main() {
	print int(uint(-1))
}
EOF

# --- bad paths, sweep six: what an assignment may be written to -------------------------
#
# An assignment needs a PLACE — a name, a field, an index. A call's result and a literal are
# values with nowhere to live, and both were rendered to the left of a C `=`.

reject assign-to-a-call E3002 <<'EOF'
fn f() -> int {
	return 1
}

fn main() {
	f() = 2
	print 1
}
EOF

reject assign-to-a-literal E3002 <<'EOF'
fn main() {
	5 = 2
	print 1
}
EOF

# --- a list index is a typed position too -----------------------------------------------
#
# The map's KEY gained its rule and the list's INDEX did not, so the subscript accepted
# anything at all: `xs["a"]` reached cc, and `xs[1.5]` and `xs[true]` COMPILED AND RAN — the
# float silently truncated to 1 by a C conversion cc only warned about, the bool read as 1.

reject index-a-list-with-a-str E3071 <<'EOF'
fn main() {
	xs := [1, 2]
	print xs["a"]
}
EOF

reject index-a-list-with-a-float E3071 <<'EOF'
fn main() {
	xs := [1, 2]
	print xs[1.5]
}
EOF

reject index-a-list-with-a-bool E3071 <<'EOF'
fn main() {
	xs := [1, 2]
	print xs[true]
}
EOF

reject index-assign-a-list-with-a-str E3071 <<'EOF'
fn main() {
	mut xs := [1, 2]
	xs["a"] = 5
	print xs.len()
}
EOF

# An ANNOTATION HAS TO NAME A TYPE. A parameter's is checked where it is resolved and a
# `type X = Y`'s underlying name too; a local's was the one that did not have to, and reported
# "cannot bind int to a Nope binding" — a sentence about the VALUE that treats an unknown name
# as a type the value failed to be.
reject local-annotation-names-no-type E4056 '(the binding `x`)' <<'EOF'
fn main() {
	x: Nope = 5
	print 1
}
EOF

# AND IT IS THE WHOLE TYPE THAT IS ASKED. The rule above was written against the bare name
# and read the annotation with `c_named_of`, which answers "" for every type that WRAPS one —
# so `Nope` was refused and `Nope?` was emitted as `zg_Nope` for cc to report against a file
# under .zerg-cache. These are the two wrappers a local is likeliest to spell; the walk that
# answers them answers `chan[…]`, `map[…]`, a tuple and a fn type by the same recursion.
reject local-optional-annotation-names-no-type E4056 '(the binding `h`)' <<'EOF'
fn main() {
	mut h: Nope? = nil
	print 1
}
EOF

reject local-list-annotation-names-no-type E4056 '(the binding `xs`)' <<'EOF'
fn main() {
	mut xs: list[Nope] = []
	print xs.len()
}
EOF

# --- the import edge (docs/runtime/ffi.md, "Importing C") -------------------------------
#
# A foreign binding is a function of its `unsafe { … }` group, so what keeps it out of safe code
# is the group's own caller rule — and the binding has exactly one shape, refused by what is
# wrong with it when it is written any other way. Each case imports `ffi`, which the seed does
# not ship, so the seed's refusal is the import's and not a rule it would have to share.
reject a-foreign-call-from-safe-code E3083 '`labs` is declared inside a module-level' <<'EOF'
import "ffi"

unsafe {
	labs: fn(int) -> int = ffi.symbol("labs")
}

fn main() {
	print labs(-5)
}
EOF

reject a-foreign-binding-outside-a-group E4122 'outside a module-level `unsafe' <<'EOF'
import "ffi"

labs: fn(int) -> int = ffi.symbol("labs")

fn main() {
	print 1
}
EOF

reject a-foreign-binding-with-no-signature E4122 'with no signature' <<'EOF'
import "ffi"

unsafe {
	labs := ffi.symbol("labs")
}

fn main() {
	print 1
}
EOF

reject a-foreign-binding-that-is-mut E4122 'and is `mut`' <<'EOF'
import "ffi"

unsafe {
	mut labs: fn(int) -> int = ffi.symbol("labs")
}

fn main() {
	print 1
}
EOF

reject a-foreign-binding-that-is-pub E4122 'and is `pub`' <<'EOF'
import "ffi"

unsafe {
	pub labs: fn (int) -> int = ffi.symbol("labs")
}

fn main() {
	print 1
}
EOF

reject a-foreign-binding-named-main E4122 'as `main`' <<'EOF'
import "ffi"

unsafe {
	main: fn () = ffi.symbol("abort")
}
EOF

reject a-foreign-symbol-not-a-literal E4122 'names no single symbol' <<'EOF'
import "ffi"

unsafe {
	labs: fn(int) -> int = ffi.symbol("la" + "bs")
}

fn main() {
	print 1
}
EOF

reject a-foreign-symbol-not-a-c-name E4122 'which is not a C identifier' <<'EOF'
import "ffi"

unsafe {
	labs: fn(int) -> int = ffi.symbol("labs()")
}

fn main() {
	print 1
}
EOF

reject ffi-symbol-in-a-function-body E4123 'is written only as the whole value of a binding' <<'EOF'
import "ffi"

fn main() {
	f := ffi.symbol("labs")
	print 1
}
EOF

# NOT FFI-SAFE is the language's answer, and unlike the export edge's E4120 it stops the build:
# a binding is a call the program makes, and there is nothing to leave out.
reject a-foreign-binding-takes-a-channel E4121 '`chan[int]` is not FFI-safe' <<'EOF'
import "ffi"

unsafe {
	feed: fn(chan[int]) -> int = ffi.symbol("feed")
}

fn main() {
	print 1
}
EOF

reject a-foreign-binding-answers-a-result E4121 '`Result[int]` is not FFI-safe' <<'EOF'
import "ffi"

unsafe {
	parse: fn(str) -> Result[int] = ffi.symbol("atol")
}

fn main() {
	print 1
}
EOF

# `handle` IS A PRELUDE TYPE, opaque by the chapter's rule: held, copied and handed back to C,
# and never inspected. A declaration may not take the name, and a field read, a rendering and a
# comparison are each refused by name rather than spelled through C's `void*` for cc to answer.
reject a-struct-named-handle E2061 'the opaque foreign handle type' <<'EOF'
import "ffi"

struct handle {
	x: int = 0
}

fn main() {
	print 1
}
EOF

reject a-handle-has-no-field E3072 'no field `x` on handle' <<'EOF'
import "ffi"

unsafe {
	getenv: fn(str) -> handle = ffi.symbol("getenv")
}

fn main() {
	h := unsafe { getenv("HOME") }
	print h.x
}
EOF

reject a-handle-has-no-rendering E4076 'a token naming a foreign resource' <<'EOF'
import "ffi"

unsafe {
	getenv: fn(str) -> handle = ffi.symbol("getenv")
}

fn main() {
	h := unsafe { getenv("HOME") }
	print h
}
EOF

reject a-handle-has-no-equality E4034 '`==` on a handle' <<'EOF'
import "ffi"

unsafe {
	getenv: fn(str) -> handle = ffi.symbol("getenv")
}

fn main() {
	h := unsafe { getenv("HOME") }
	print h == h
}
EOF

# AND NO KEY, for the reason it has no `==`: a key is compared and hashed, and an identity has
# nothing to compare. Refused for good, as a float key is, rather than as a hash not built yet.
reject a-handle-as-a-map-key E4079 'a handle is an identity rather than a value' <<'EOF'
import "ffi"

fn main() {
	m: map[handle, int] = {:}
	print m.len()
}
EOF

# A BINDING TAKES ITS PLACE IN THE FILE. It becomes a function before any table is built, and a
# name declared twice is reported at the SECOND declaration — which is the `fn` below it, not
# the binding written first.
reject a-foreign-binding-and-a-fn-of-one-name E4073 'the first is at line 4' at=7:1 <<'EOF'
import "ffi"

unsafe {
	labs: fn (int) -> int = ffi.symbol("labs")
}

fn labs(x: int) -> int {
	return x
}

fn main() {
	print 1
}
EOF

# A QUALIFIED CALL INTO A GROUP IS STILL A CALL INTO A GROUP. Naming the module out loud does
# not make a group's `pub fn` safe to call, and the bare call's caller rule was asked of that
# spelling alone — so a safe `main` reached another module's group by writing its prefix.
reject a-group-fn-called-across-modules-from-safe-code E3083 '`m.wrap` is declared inside a module-level' <<'EOF'
import "./m"

fn main() {
	print m.wrap(-5)
}
--- m/mod.zg
unsafe {
	pub fn wrap(x: int) -> int {
		return x * 2
	}
}
EOF

# --- one step past each edge ------------------------------------------------------------
#
# The refusals above use comfortable numbers — 300 for a byte, 1000 for a narrowing — and a
# comfortable number cannot tell `<=` from `<`. These are the FIRST value each rule turns away,
# paired one for one with the last it admits in test-data/codegen/type_boundaries.zg. A range
# rule's defects live entirely at its ends.

reject byte-one-past-the-last E3029 'is not a value a byte holds' <<'EOF'
fn main() {
	x: byte = 256
	print int(x)
}
EOF

reject rune-one-past-the-last E3029 'is not a value a rune holds' <<'EOF'
fn main() {
	r: rune = 1114112
	print int(r)
}
EOF

reject uint-one-past-the-last E3018 <<'EOF'
fn main() {
	u: uint = 18446744073709551616
	print u
}
EOF

# AND THE FOLD'S OWN EDGE, which has two: `200 + 55` is `255` and adopts, `200 + 56` is `256`
# and does not — the answer measured after the operands, both of which fit either way.
reject fold-one-past-the-last E3029 'is not a value a byte holds' <<'EOF'
fn main() {
	x: byte = 200 + 56
	print int(x)
}
EOF

# --- the rules no case had reached ------------------------------------------------------
#
# THE CODES FOUND THESE. Giving every rule an identity made it possible to ask a question no
# reading of this file could answer — which rules the compiler reports and no case here
# provokes — and `scripts/error-codes-check.sh` answered it with thirteen. Each was a rule
# written, shipped and never once made to fire: not a gap in the language, a gap in the
# evidence that the language does what it says.
#
# They are gathered here rather than filed beside their neighbours because what they have in
# common is how they were found, and that is worth being able to see.

reject a-list-conversion-of-two-values E2029 <<'EOF'
fn main() {
	b := list[byte]("a", "b")
	print b.len()
}
EOF

reject a-module-private-name E3001 <<'EOF'
import "strings"

fn main() {
	print strings.pad_count("a", 3, " ")
}
EOF

# THE SAME NAME, ONE KEYWORD EARLIER. `spawn` and `defer` resolve their callee down a path
# of their own (c_callee_raw), and that path asked neither of the two rules the ordinary
# call asks about the function it found — so a module-private name and an `unsafe { … }`
# group's function were both reachable by writing `spawn` in front of the call that is
# refused without it. Three cases, because they are the two shapes the path resolves (a
# plain name and a namespaced one) and the two rules it skipped.
reject a-module-private-name-spawned E3001 <<'EOF'
import "./util/text"

fn main() {
	spawn text.hidden("a")
	print text.shout("b")
}
--- util/text/mod.zg
fn hidden(s: str) {
	print s
}

pub fn shout(s: str) -> str {
	return s + "!"
}
EOF

reject a-module-private-name-deferred E3001 <<'EOF'
import "./util/text"

fn main() {
	defer text.hidden("a")
	print text.shout("b")
}
--- util/text/mod.zg
fn hidden(s: str) {
	print s
}

pub fn shout(s: str) -> str {
	return s + "!"
}
EOF

# THE SAME NAME, AND THE ENTRY NAMED WITH NO DIRECTORY. Every case above hands the compiler a
# path that has one, and a module is a directory — so the rule asks a file's path which
# module it is in, and for `zerg build m.zg` the answer was the empty string, which is also
# the value that means "generated, no module a reader could have written". The entry module
# collapsed into the sentinel and every visibility question went quiet: this exact program,
# spelled `./m.zg`, was refused, and spelled `m.zg`, printed 42.
reject a-module-private-name-from-a-bare-entry-path E3001 bare-entry <<'EOF'
import "./text"

fn main() {
	print text.helper()
}
--- text/mod.zg
fn helper() -> int {
	return 42
}
EOF

# --- module-level `unsafe { … }`, on its `mut` binding ------------------------------------
#
# A module-level `unsafe { … }` group holds two kinds of item, and only one of them had a rule
# about who may reach it. Its `fn` is an unsafe fn and a safe caller is refused (E3083); its
# `mut` binding — the language's ONLY mutable global (GRAMMAR group 12) — could be written
# `pub`, and was then genuinely exported: another module's SAFE `main` both read `glob.shared`
# and assigned it, with no `unsafe` anywhere in that file.
#
# The grammar makes the binding module-PRIVATE, which is what these cases pin, and it is the
# whole of the crossing: without the `pub` a reader outside is refused by the ordinary
# visibility rule, so there is no second rule owed. A SAME-module safe read or write stays
# legal, deliberately — GRAMMAR says "callable only from unsafe" of the `fn` alone, and a
# binding is not a call. What reads a mutable global is ordinary code in the module that
# declared it; what may not is another module, which the visibility rule already answers.

reject a-pub-mutable-global E3108 at=2:2 <<'EOF'
unsafe {
	pub mut shared := 5
}

fn main() {
	print 1
}
EOF

# AND WITHOUT THE `pub` THE EXPORT IS GONE, which is the other half of the same claim: the
# binding is module-private, so a reader outside is refused by the ordinary visibility rule
# and there is no second rule owed for a mutable global in particular. Both directions, since
# a write is what the hole was really about.
reject a-mutable-global-read-from-another-module E3001 'is not a public member of' <<'EOF'
import "./glob"

fn main() {
	print glob.shared
}
--- glob/mod.zg
unsafe {
	mut shared := 5
}

pub fn read() -> int {
	return shared
}
EOF

reject a-mutable-global-assigned-from-another-module E3001 'is not a public member of' <<'EOF'
import "./glob"

fn main() {
	glob.shared = 11
	print glob.read()
}
--- glob/mod.zg
unsafe {
	mut shared := 5
}

pub fn read() -> int {
	return shared
}
EOF

# ACROSS THE MODULE BOUNDARY, which is the shape the hole was found in: the group was in
# another module and a safe `main` both read `glob.shared` and assigned it, with no `unsafe`
# anywhere in the file. The finding lands on the DECLARATION and not on either use — the
# export is what made the uses possible, and the module that wrote `pub` is the one with a
# line to change. It is here because the rule walks the unit being emitted, so an imported
# module has to be spoken about while ITS unit is compiled, not the entry's.
reject a-pub-mutable-global-in-an-imported-module E3108 'may not be `pub`' <<'EOF'
import "./glob"

fn main() {
	print glob.shared
	glob.shared = 11
}
--- glob/mod.zg
unsafe {
	pub mut shared := 5
}
EOF

# --- visibility past functions ------------------------------------------------------------
#
# `pub` was enforced on functions and module constants and on NOTHING ELSE, which left the
# three holes below. Each of them is the same sentence from docs/runtime/package.md read at a
# different declaration, and each was measured before it was closed:
#
#   a module-private TYPE was nameable from outside its module (E5008)
#   a `pub` declaration could name a type that is not `pub` (E5009)
#   a module-private FIELD was readable from outside (E5010)
#   a namespace ANY module of the build imported was nameable from EVERY module (E5007)
#
# THE SEED IS THE ORACLE FOR THE FIRST and for nothing else here — it has refused a private
# type through a qualified name since it was written (resolveTypeRef), so that one is a rule
# `zerg` LOST rather than a rule invented. The other three are seed gaps, recorded by name in
# src/bootstrap/README.md.

# `#[sealed]` makes the field-wise `T(…)` constructor module-private (GRAMMAR group 7): the
# type and its field are `pub`, so the only thing refused is the construction outside the
# declaring file. The public associated fn beside it is how a dependent builds one, and the
# declaring file still writes `Cents(…)` inside it.
reject a-sealed-constructor-called-outside-its-module E3165 at=4:2 <<'EOF'
import "./money"

fn main() {
	c := money.Cents(5)
	print money.Cents.of(5).n + c.n
}
--- money/mod.zg
#[sealed]
pub struct Cents {
	pub n: int
}

impl Cents {
	pub fn of(n: int) -> Cents {
		return Cents(n * 100)
	}
}
EOF

# An `impl New` seals the same constructor. Outside the file `Pair(a)` is `Pair.new(a)!`, so the
# one shape left to refuse is every other: two values here, where the field-wise constructor
# would take them and the declaring file still does.
reject a-constructor-sealed-by-new-given-two-values E3165 at=4:2 <<'EOF'
import "./pair"

fn main() {
	p := pair.Pair(1, 2)
	print pair.Pair(3).a + p.a
}
--- pair/mod.zg
pub struct Pair {
	pub a: int
	pub b: int
}

impl New[int] for Pair {
	fn This.new(a: int) -> Result[Pair] {
		return Either.Left(Pair(a, a))
	}
}
EOF

# A GENERIC type's `impl New` seals it the same way: its template impl answers for every
# instantiation, so two values outside the file are refused while `Pair(3)` builds through `new`.
reject a-generic-constructor-sealed-by-new-given-two-values E3165 at=4:2 <<'EOF'
import "./pair"

fn main() {
	p := pair.Pair(1, 2)
	print pair.Pair(3).a + p.a
}
--- pair/mod.zg
pub struct Pair[T] {
	pub a: T
	pub b: T
}

impl[T] New[T] for Pair[T] {
	fn This.new(a: T) -> Result[Pair[T]] {
		return Either.Left(Pair(a, a))
	}
}
EOF

# Two template impls of `New` on one generic type declare `new` twice, and `Box(3)` outside the
# file says which by nothing: the two take different argument types, so either one picked would
# build something.
reject a-generic-new-declared-by-two-impls E3154 at=4:2 <<'EOF'
import "./bx"

fn main() {
	b: bx.Box[int] = bx.Box(3)
	print b.v
}
--- bx/mod.zg
pub struct Box[T] {
	pub v: T
}

impl[T] New[int] for Box[T] {
	fn This.new(a: int) -> Result[Box[T]] {
		return Either.Right(ValueError("int"))
	}
}

impl[T] New[str] for Box[T] {
	fn This.new(a: str) -> Result[Box[T]] {
		return Either.Right(ValueError("str"))
	}
}
EOF

# A scalar's `new` is its conversion under a guard, read so by the parser, so an impl written
# beside it is a second `new` no call reaches.
reject an-impl-new-on-a-scalar E3170 <<'EOF'
impl New[str] for int {
	fn This.new(a: str) -> Result[int] {
		return Either.Left(a.len())
	}
}

fn main() {
	print int.new("12") ?? 0
}
EOF

# An INHERENT impl belongs with its type, and a built-in's owner is the language: no spec's
# module can own it either, so the orphan rule has neither owner. It was `E9047`, a method on a
# primitive waiting to be built; a spec's impl on a scalar is built, and that is the way in.
reject an-inherent-impl-on-a-scalar E3171 'an inherent `impl` on the built-in type `int`' <<'EOF'
impl int {
	fn tag() -> int {
		return 1
	}
}

fn main() {
	print 1
}
EOF

reject an-inherent-impl-on-str E3171 'the built-in type `str`' <<'EOF'
impl str {
	fn tag() -> int {
		return 1
	}
}

fn main() {
	print 1
}
EOF

# GRAMMAR#impl-decl keys an implementation by a type's name, and a built-in container has none:
# `list[int]` is a structure over an element. It was `E9038`; a `struct` holding the list is
# the type a program implements. The seed accepts the impl while nothing calls it, its gap.
reject a-spec-impl-on-a-builtin-container E2099 'an `impl` on `list[int]`' seed-gap <<'EOF'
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

reject an-inherent-impl-on-a-builtin-container E2099 'an `impl` on `map[str, int]`' <<'EOF'
impl map[str, int] {
	fn size() -> int {
		return 1
	}
}

fn main() {
	print 1
}
EOF

# A no-argument directive written twice in one comma list says nothing the first did not, and a
# list that means the same with an item gone is two spellings for one thing.
reject a-decorator-repeated-in-its-list E2095 <<'EOF'
#[sealed, sealed]
struct P {
	pub x: int
}

fn main() {
	print P(1).x
}
EOF

# `#[sealed]`, `#[obj]`, `#[test]` and `#[fixture]` take no arguments. A `(` after one reached the
# comma list's `expect` and was answered with the bracket it wanted rather than with the rule;
# the place is the `(`.
reject a-bare-decorator-given-arguments E2096 at=1:9 <<'EOF'
#[sealed(x)]
struct P {
	pub x: int
}

fn main() {
	print P(1).x
}
EOF

# EVERY ITEM OF A DECORATOR LIST MUST FIT WHAT IT LEADS. The list was judged by its first
# entry's kind, so a `#[test]` first let a `#[sealed]` or a `#[derive(Eq)]` onto a `fn`, where
# it was dropped. Each case puts the misfit SECOND, which is the order that used to pass.
reject sealed-after-test-on-a-fn E2066 '`#[sealed]` applies to the `struct`' seed-gap <<'EOF'
#[test, sealed]
fn t() {
	nop
}

fn main() {
	print 1
}
EOF

reject derive-after-test-on-a-fn E2066 '`#[derive(Eq)]` applies to the `struct`, `enum` or `spec`' seed-gap <<'EOF'
#[test, derive(Eq)]
fn t() {
	nop
}

fn main() {
	print 1
}
EOF

# --- there is no fixed-width ladder ------------------------------------------------
#
# `i8`…`i64`, `u8`…`u64`, `f16` and `f64` are not Zerg types: the five scalars are each a fixed C
# type at the boundary already (docs/runtime/ffi.md). They were refused as a ladder not yet
# declared (`E9063`). A width is an ordinary identifier, so without the rule `i32(x)` would read
# as a misspelled call. The SEED builds the ladder it declares, which is its gap and not a form.
#
# `f32` LEFT THE LADDER (#506): it is a storage format for `float`, and its own rules follow.
# Every other name on the ladder is held here, one case each, so a name that drops off the list
# in emit.zg's c_fixed_width_check turns its case red.
reject fixed-width-conversion E3166 seed-gap <<'EOF'
fn main() {
	print i32(5)
}
EOF

reject fixed-width-annotation E3166 seed-gap <<'EOF'
fn main() {
	x: u8 = 5
	print int(x)
}
EOF

reject fixed-width-float E3166 seed-gap <<'EOF'
fn main() {
	print f64(1.5)
}
EOF

for w in i8 i16 i64 u16 u32 u64; do
	reject "fixed-width-$w" E3166 "\`$w\` is not a Zerg type" seed-gap <<EOF
fn main() {
	x: $w = 1
	print 1
}
EOF
done

# `f16` is no width the seed declares either, so both compilers refuse it.
reject fixed-width-f16 E3166 <<'EOF'
fn main() {
	x: f16 = 1.5
	print 1
}
EOF

reject fixed-width-typedef E3166 seed-gap <<'EOF'
type W = u8

fn main() {
	print 1
}
EOF

# --- `f32` is a storage format -------------------------------------------------------
#
# docs/core/types.md: an `f32` converts to and from `float` alone (`E3172`), takes no operator
# (`E3173`) and has no rendering (`E3174`). The SEED gives `f32` a numeric profile — arithmetic,
# every conversion, a rendering — which is its gap, not a form.
reject f32-from-int E3172 '`f32(…)` over int' seed-gap <<'EOF'
fn main() {
	n := 3
	x := f32(n)
	print float(x)
}
EOF

reject f32-to-int E3172 '`int(…)` over f32' seed-gap <<'EOF'
fn main() {
	x := f32(1.5)
	print int(x)
}
EOF

reject f32-to-str E3172 '`str(…)` over f32' seed-gap <<'EOF'
fn main() {
	x := f32(1.5)
	print str(x)
}
EOF

reject f32-arithmetic E3173 'operator `+` on f32 and f32' seed-gap <<'EOF'
fn main() {
	x := f32(1.5)
	y := x + x
	print float(y)
}
EOF

reject f32-equality E3173 'operator `==` on f32 and f32' seed-gap <<'EOF'
fn main() {
	x := f32(1.5)
	print x == x
}
EOF

reject f32-negation E3173 'operator `-` on f32' seed-gap <<'EOF'
fn main() {
	x := f32(1.5)
	print float(-x)
}
EOF

reject f32-membership E3173 'operator `in` on f32' <<'EOF'
fn main() {
	x := f32(1.5)
	print x in [x]
}
EOF

reject f32-print E3174 'an f32 is a storage format and has no rendering' seed-gap <<'EOF'
fn main() {
	x := f32(1.5)
	print x
}
EOF

reject f32-print-list E3174 'a list[f32] renders by its parts' <<'EOF'
fn main() {
	xs: list[f32] = [1.5, 2.5]
	print xs
}
EOF

reject f32-binds-a-float E3033 'cannot bind float to a f32 binding' <<'EOF'
fn main() {
	v := 1.5
	x: f32 = v
	print float(x)
}
EOF

# --- no program names a layout ------------------------------------------------
#
# `sizeof[T]` and `alignof[T]` were refused as compile-time built-ins not yet built (`E9046`).
# A primitive's size is fixed by the language and `p.offset(n)` counts pointees, so neither is a
# Zerg form. The seed builds both, which is its gap.
reject sizeof-builtin E3167 '`sizeof[T]`' seed-gap <<'EOF'
fn main() {
	print sizeof[int]
}
EOF

reject alignof-builtin E3167 '`alignof[T]`' seed-gap <<'EOF'
fn main() {
	print alignof[int]
}
EOF

reject a-module-private-type-named-outside-its-module E5008 <<'EOF'
import "./lib"

fn main() {
	s: Secret = Secret("t")
	print s.tag
}
--- lib/mod.zg
struct Secret {
	pub tag: str
}

pub fn tag_of(s: str) -> str {
	return Secret(s).tag
}
EOF

# AND THE SAME RULE ON A GENERIC ONE, which had it and lost it: a template is removed from the
# program before the type table is built — it is not a type — so every rule that reads that
# table about a type had nothing to read about this one, and privacy was not enforced on a
# generic at all while the plain `struct` above was refused.
reject a-module-private-generic-type E5008 <<'EOF'
import "./lib"

fn main() {
	print lib.Hidden(1).v
}
--- lib/mod.zg
struct Hidden[T] {
	pub v: T
}

pub fn ok() -> int {
	return 1
}
EOF

# THE SAME TYPE, SPELLED THROUGH THE NAMESPACE. `lib.Secret` is rewritten to its last segment
# before anything is lowered (c_ns_unqualify), so a rule written only on the bare form would
# have left the qualified one — which is the ONLY form the seed refuses — accepted by the
# compiler the seed builds.
reject a-module-private-type-named-through-its-namespace E5008 <<'EOF'
import "./lib"

fn main() {
	s: lib.Secret = lib.Secret("t")
	print s.tag
}
--- lib/mod.zg
struct Secret {
	pub tag: str
}

pub fn tag_of(s: str) -> str {
	return Secret(s).tag
}
EOF

# A VARIANT NAMES ITS ENUM, and so does a construction through one: `s.P.Pv` spells the type
# `P` as surely as `x: s.P` does, and only the type position refused a private one — the
# variant read built and printed `P.Pv` (#206). The qualifier is dropped in one place for
# every value form (c_ns_unqualify), so that is where the question is asked.
reject a-module-private-enum-variant-read-through-its-namespace E5008 <<'EOF'
import "./mid/sink" as s

fn main() {
	v := s.P.Pv
	print v
	print s.first()
}
--- mid/sink/mod.zg
enum P {
	Pv
	Pw
}

pub fn first() -> int {
	return 1
}
EOF

# THE VARIANT WITH A PAYLOAD, which is a CALL one node up from the read above and lowered by
# the other door (c_ns_unqualify_meth); it printed `R.Box(4)`.
reject a-module-private-enum-variant-constructed-through-its-namespace E5008 <<'EOF'
import "./mid/sink" as s

fn main() {
	b := s.R.Box(4)
	print b
	print s.first()
}
--- mid/sink/mod.zg
enum R {
	Box(int)
	None
}

pub fn first() -> int {
	return 1
}
EOF

# AND BARE. Every module flattens into one program here, so `P.Pv` with no qualifier found the
# other module's private enum too, and built — where the bare TYPE position `x: P` was
# E5008 already. A file's own private enum is its own and stays nameable; that is every
# program that writes one.
reject a-module-private-enum-variant-read-bare E5008 <<'EOF'
import "./mid/sink" as s

fn main() {
	print P.Pv
	print s.first()
}
--- mid/sink/mod.zg
enum P {
	Pv
	Pw
}

pub fn first() -> int {
	return 1
}
EOF

reject a-module-private-enum-variant-constructed-bare E5008 <<'EOF'
import "./mid/sink" as s

fn main() {
	print R.Box(4)
	print s.first()
}
--- mid/sink/mod.zg
enum R {
	Box(int)
	None
}

pub fn first() -> int {
	return 1
}
EOF

# A GENERIC ONE IS A TEMPLATE, which the privacy question read as `pub` with no file — the
# hole a generic struct had and lost (`a-module-private-generic-type`) — and this one went to
# cc: the construction was lowered and its binding typed as something else.
reject a-module-private-generic-enum-constructed-bare E5008 <<'EOF'
import "./mid/sink" as s

fn main() {
	x := Opt.Some(1)
	print s.first()
}
--- mid/sink/mod.zg
enum Opt[T] {
	Some(T)
	Nothing
}

pub fn first() -> int {
	return 1
}
EOF

# THE SAME DOOR ON A `type`: `s.T(3)` is a conversion into it, and it went to cc.
reject a-module-private-type-converted-into-through-its-namespace E5008 <<'EOF'
import "./mid/sink" as s

fn main() {
	print int(s.T(3))
	print s.first()
}
--- mid/sink/mod.zg
type T = int

pub fn first() -> int {
	return 1
}
EOF

# AND A PRIVATE TYPE THAT GOT A NAME OF ITS OWN. The importer declares a `P` too, so the
# module's is kept under a name no source can spell (c_file_types) and `s.P` no longer matches
# it by name — which answered E3084, _module `s` has no `P`_, false about a module that
# declares one. The finding is the privacy one, spoken with the name the file wrote.
reject a-module-private-enum-beside-the-importers-own-through-its-namespace E5008 '`P` is not a public type' <<'EOF'
import "./mid/sink" as s

enum P {
	A
	B
}

fn own() -> P {
	return P.A
}

fn main() {
	print own()
	print s.P.Pv
	print s.first()
}
--- mid/sink/mod.zg
enum P {
	Pv
	Pw
}

pub fn first() -> int {
	return 1
}
EOF

# A `pub` DECLARATION MAY NOT NAME A PRIVATE TYPE — "a declaration can never be more visible
# than the types it names". It is a finding in the DECLARING module, on a program that has no
# second module at all, because the mistake is the export and not any use of it.
#
# seed-gap: the seed lets a `pub fn` return a module-private struct, and a dependent then
# obtains a value of a type it could never have named.
reject a-pub-fn-that-returns-a-module-private-type E5009 'the result of `make`' seed-gap <<'EOF'
import "./lib"

fn main() {
	print lib.make().tag
}
--- lib/mod.zg
struct Secret {
	pub tag: str
}

pub fn make() -> Secret {
	return Secret("s")
}
EOF

# THE PARAMETER SIDE OF THE SAME RULE, which is not the return side read backwards: a
# dependent cannot CALL the function either, having no way to spell an argument for it.
reject a-pub-fn-that-takes-a-module-private-type E5009 'parameter `s` of `use`' seed-gap <<'EOF'
import "./lib"

fn main() {
	print lib.tag()
}
--- lib/mod.zg
struct Secret {
	pub tag: str
}

pub fn use(s: Secret) -> str {
	return s.tag
}

pub fn tag() -> str {
	return use(Secret("s"))
}
EOF

# AND THE FIELD OF A `pub` STRUCT, where the struct is on the surface and the field's type is
# not — the same leak one level in, and the case that says `decl_pub` is a fact about the pair
# rather than about the struct.
reject a-pub-field-whose-type-is-module-private E5009 'field `Box.it`' seed-gap <<'EOF'
import "./lib"

fn main() {
	print lib.tag()
}
--- lib/mod.zg
struct Secret {
	pub tag: str
}

pub struct Box {
	pub it: Secret
}

pub fn tag() -> str {
	return Box(Secret("s")).it.tag
}
EOF

# A MODULE-PRIVATE FIELD IS NOT READABLE FROM OUTSIDE, which is the other half of the rule
# E4045 already enforces: a non-`pub` field must carry a DEFAULT so external code can
# construct the type without naming a value it may not read. The default was required and the
# value was readable anyway, so the requirement protected nothing.
#
# seed-gap: the seed prints the private field's value.
reject a-module-private-field-read-outside-its-module E5010 at=5:2 seed-gap <<'EOF'
import "./lib"

fn main() {
	s := lib.make()
	print s.hidden
}
--- lib/mod.zg
pub struct Secret {
	pub tag: str
	hidden: int = 42
}

pub fn make() -> Secret {
	return Secret("s")
}
EOF

# AND IT IS NOT WRITABLE EITHER. A write reaches the field through the same lowering as a
# read (c_lvalue goes through c_expr), so one rule covers both — and a rule written on the
# assignment path alone would have covered the half nobody tries first.
reject a-module-private-field-written-outside-its-module E5010 at=5:2 seed-gap <<'EOF'
import "./lib"

fn main() {
	mut s := lib.make()
	s.hidden = 7
	print s.tag
}
--- lib/mod.zg
pub struct Secret {
	pub tag: str
	hidden: int = 42
}

pub fn make() -> Secret {
	return Secret("s")
}
EOF

# THE SAME LEAK UNDER `--emit lib`, which is a DIFFERENT WALK and not a second spelling of
# the case above. `--emit bin` emits every unit, so a dependency's declaration is reached
# while its own unit is compiled; `--emit lib` emits one unit, and a rule that reads only the
# unit being emitted goes silent about every module the entry imported. Both halves of this
# branch's declaration rules — the leak below and the private type beside it — were
# unenforced that way for a while, and a `pub fn make() -> Nonexistent` in a dependency
# reached cc as `unknown type name 'zg_Nonexistent'`: an escape to cc, which is the class
# this file exists to keep empty.
reject a-pub-fn-leaking-a-private-type-under-emit-lib E5009 'the result of `make`' emit-lib seed-gap <<'EOF'
import "./lib"

fn main() {
	print lib.make().tag
}
--- lib/mod.zg
struct Secret {
	pub tag: str
}

pub fn make() -> Secret {
	return Secret("s")
}
EOF

# A `pub` METHOD ON A MODULE-PRIVATE TYPE is the same sentence about a receiver, and the
# receiver is what makes it worth its own case: `this` is SYNTHESIZED, so a message naming it
# as a parameter names a word the author never wrote — and one this compiler refuses as a
# parameter name elsewhere (E2013). The sentence is pinned here because that is the whole
# claim.
#
# It is a real narrowing of the language: docs/runtime/package.md says a type's `pub` methods
# travel WITH it, so a `pub` method on a type that never reaches a surface promises something
# to nobody. Both the seed and this compiler accepted it before.
reject a-pub-method-on-a-module-private-type E5009 'the receiver of `shout`' seed-gap <<'EOF'
struct Secret {
	pub tag: str
}

impl Secret {
	pub fn shout() -> str {
		return this.tag
	}
}

fn main() {
	print Secret("s").shout()
}
EOF

# --- an import is not transitive ----------------------------------------------------------
#
# "importing a package gives you its public surface only, never the packages it imports in
# turn" (docs/runtime/package.md). Every module flattened into one namespace here, so the
# binding an `import` introduced belonged to the BUILD: `main` importing only `mid` could
# still write `lib.make()`, a module it never named.
#
# seed-gap: the seed binds namespaces program-wide too, and builds this.
# THE NEIGHBOUR'S IMPORT IS NOT THIS FILE'S. The six cases below are about one MODULE naming
# what another module imported, and they held while a binding was module-grained — a file
# reaching a sibling's import was the ordinary case then, and this program built.
#
# A binding belongs to the FILE that wrote it, so `two.zg` names a namespace nothing in it
# bound. It is the half of the rule the other six cannot see: they would all still pass if the
# binding went back to being shared with the file's neighbours.
#
# seed-gap: the seed binds namespaces program-wide, so it builds this.
# #57 decision 2: THE NAMESPACE UNIT IS THE FILE. A sibling's name arrives through an import
# and is written with the namespace that import bound — the bare spelling is gone, whether or
# not the file imported the sibling, because the import binds a NAMESPACE and not a set of
# names.
#
# The two files here are one module (one directory, and `zerg build` compiles them together),
# so this is not a visibility question and not an unknown name: the declaration is found, and
# the SPELLING is what is refused. That is why the sentence can carry the fix.
reject bare-name-from-a-sibling-file E3114 'and a file names what it uses' seed-gap one-finding <<'EOF'
import "./pair"

fn main() {
	print pair.both()
}
--- pair/one.zg
pub fn both() -> str {
	return tail()
}
--- pair/two.zg
pub fn tail() -> str {
	return "b"
}
--- pair/mod.zg
import pub "./one"
import pub "./two"
EOF

# The same rule at a TYPE POSITION, and a separate case because it is a separate table: a
# function's row carries its file and a type's carries it in the type registry. It is also a
# separate PARSE — the qualifier a type position wrote is dropped by `parse_base_type`, so the
# fact that none was written is recorded on the side (File.ty_quals with an empty `ns`) or the
# rule would have nothing to read.
reject bare-type-from-a-sibling-file E3115 'and a file names what it uses' seed-gap one-finding <<'EOF'
import "./pair"

fn main() {
	print pair.both()
}
--- pair/one.zg
pub fn take(b: Box) -> int {
	return b.x
}

pub fn both() -> int {
	return 1
}
--- pair/two.zg
pub struct Box {
	pub x: int
}
--- pair/mod.zg
import pub "./one"
import pub "./two"
EOF

# THE CONSTRUCTION IS THE OTHER POSITION. A type annotation's walk lists `b: Box`
# and never the call, and `return Box(1)` used to lower while the annotation was
# refused. It is its own case so the two positions cannot hide each other: a
# function that wrote both would be two findings of one rule.
reject bare-type-constructed-from-a-sibling-file E3115 'and a file names what it uses' seed-gap one-finding <<'EOF'
import "./pair"

fn main() {
	print pair.both()
}
--- pair/one.zg
pub fn both() -> int {
	return Box(1).x
}
--- pair/two.zg
pub struct Box {
	pub x: int
}
--- pair/mod.zg
import pub "./one"
import pub "./two"
EOF

# THE SAME RULE, ONE BOUNDARY OUT. A public type another module declares is
# spelled with the namespace THIS file bound — `aa.P`, the directory an import
# of `./shape` bound, or the name an `as` clause bound — and the flattened
# registry is what made the bare name resolve. The seed names that spelling
# too, where it used to say the declaration was missing.
reject bare-type-from-another-module E3115 'spell it `aa.P`' one-finding <<'EOF'
import "./aa"

fn main() {
	print P(x: 1).x
}
--- aa/mod.zg
pub struct P {
	pub x: int
}
EOF

reject bare-type-annotated-from-another-module E3115 'spell it `aa.P`' one-finding <<'EOF'
import "./aa"

fn main() {
	p: P = aa.P(x: 1)
	print p.x
}
--- aa/mod.zg
pub struct P {
	pub x: int
}
EOF

# A directory module's qualifier is the import's name, not the file `mod.zg`.
reject bare-type-from-a-directory-module E3115 'spell it `shape.Point`' one-finding <<'EOF'
import "./shape"

fn main() {
	print Point(x: 1, y: 2).x
}
--- shape/mod.zg
pub struct Point {
	pub x: int
	pub y: int
}
EOF

reject bare-type-through-an-import-alias E3115 'spell it `box.P`' one-finding <<'EOF'
import "./aa" as box

fn main() {
	print P(x: 1).x
}
--- aa/mod.zg
pub struct P {
	pub x: int
}
EOF

reject bare-generic-type-from-another-module E3115 'spell it `aa.Box`' one-finding <<'EOF'
import "./aa"

fn main() {
	print Box(1).v
}
--- aa/mod.zg
pub struct Box[T] {
	pub v: T
}
EOF

# A SIBLING'S PRIVATE TYPE WRITTEN BARE IS E5008 ALONE (#384), the type twin of the call
# case: E3115's fix would only meet E5008 again.
reject a-sibling-private-type-named-bare E5008 '`Box` is not a public type of' seed-gap one-finding <<'EOF'
import "./pair"

fn main() {
	print pair.both()
}
--- pair/one.zg
struct Box {
	pub x: int
}
--- pair/two.zg
fn take(b: Box) -> int {
	return b.x
}

pub fn both() -> int {
	return 2
}
--- pair/mod.zg
import pub "./one"
import pub "./two"
EOF

# And the same rule for a MODULE CONSTANT, which is the one declaration that reached every
# body by being BOUND rather than looked up — so the rule is enforced by not binding a
# sibling's, and the read then lands where an unknown name would with a sentence of its own.
reject bare-const-from-a-sibling-file E3116 'and a file names what it uses' seed-gap one-finding <<'EOF'
import "./pair"

fn main() {
	print pair.both()
}
--- pair/one.zg
pub fn both() -> int {
	return LIMIT
}
--- pair/two.zg
pub const LIMIT := 7
--- pair/mod.zg
import pub "./one"
import pub "./two"
EOF

# A SIBLING'S PRIVATE CONSTANT READ BARE IS E3001 ALONE (#387), as a private fn is (#384):
# E3116's fix — spell it `two.LIMIT` — cannot work for a name its file never exported, so the
# privacy rule speaks and the spelling rule stays quiet; the PUBLIC constant above keeps E3116.
reject a-sibling-private-const-named-bare E3001 '`LIMIT` is not a public member of' seed-gap one-finding <<'EOF'
import "./pair"

fn main() {
	print pair.both()
}
--- pair/one.zg
pub fn both() -> int {
	return LIMIT
}
--- pair/two.zg
const LIMIT := 7
--- pair/mod.zg
import pub "./one"
import pub "./two"
EOF

# #57 decision 6: ONE WAY IN. A folder that holds a `mod.zg` has a surface, and what that
# surface carries is reached THROUGH it — reaching around it would write the folder's internal
# file layout into every caller, which is the thing a surface exists to prevent.
#
# What is NOT refused is a child the surface does not carry: a file `mod.zg` never re-exports
# is not part of the door, so its own path is the only way to it and stays open. That is the
# other half of "exactly one way in" rather than an exception to it, and `bar` below is there
# to keep this case honest about which half it is testing.
reject an-import-past-a-surface E5017 'reaches past a surface' seed-gap <<'EOF'
import "./demo/foo"

fn main() {
	print foo.run()
}
--- demo/mod.zg
import pub "./foo"
--- demo/foo.zg
pub fn run() -> int {
	return 1
}
--- demo/bar.zg
pub fn aside() -> int {
	return 2
}
EOF

reject a-namespace-a-neighbour-imported E5007 seed-gap <<'EOF'
import "./pair"

fn main() {
	print pair.both()
}
--- pair/one.zg
import (
	"strings"

	"./two"
)

pub fn both() -> str {
	return strings.trim(" a ") + two.tail()
}
--- pair/two.zg
pub fn tail() -> str {
	return strings.trim(" b ")
}
--- pair/mod.zg
import pub "./one"
import pub "./two"
EOF

reject a-namespace-this-module-did-not-import E5007 at=5:2 seed-gap <<'EOF'
import "./mid"

fn main() {
	print mid.relay()
	print lib.make().tag
}
--- mid/mod.zg
import "/lib"

pub fn relay() -> str {
	return lib.make().tag
}
--- lib/mod.zg
pub struct Open {
	pub tag: str
}

pub fn make() -> Open {
	return Open("s")
}
EOF

# THE SAME NAME, ONE KEYWORD EARLIER — `spawn` and `defer` resolve their callee down a path
# of their own, which is where every other rule about a namespaced call has had to be asked
# twice (see the E3001 pair above).
#
# NO `seed-gap` MARKER, AND THE SEED DOES NOT ENFORCE THIS EITHER: it refuses `spawn` outright
# ("concurrency belongs to the self-hosting compiler"), so it says no for a reason that is not
# this rule. The marker asserts its own opposite — it fails the day the seed starts refusing —
# so carrying one here would report a gap closed the first time anybody read the line, and
# what is actually pinned is the shipping compiler's second callee path.
# AND AT A TYPE POSITION, which is where the rule was first built and did NOT reach. The
# three shapes above are expressions; `c: lib.Counter` is not, and parse_base_type resolves
# `lib.Counter` to `Counter` before anything is emitted — correctly, since every module
# flattens into one scope — so the qualifier the rule asks about was already gone. Four
# positions went silent that way while three were loud, for one rule; the parser now writes
# down that a qualifier was typed (File.ty_quals) and the checker asks over the whole program.
#
# Four cases because the four are four different paths to the same qualifier: an annotation
# and a signature reach it as a TYPE, and a construction and a variant read reach it as an
# EXPRESSION that names a type.
reject a-namespace-this-module-did-not-import-in-an-annotation E5007 at=4:2 seed-gap <<'EOF'
import "./mid"

fn main() {
	c: lib.Counter = lib.Counter("a")
	print c.tag
	print mid.relay()
}
--- mid/mod.zg
import "/lib"

pub fn relay() -> str {
	return "r"
}
--- lib/mod.zg
pub struct Counter {
	pub tag: str
}
EOF

reject a-namespace-this-module-did-not-import-in-a-signature E5007 seed-gap <<'EOF'
import "./mid"

fn take(c: lib.Counter) -> str {
	return c.tag
}

fn main() {
	print take(lib.Counter("a"))
	print mid.relay()
}
--- mid/mod.zg
import "/lib"

pub fn relay() -> str {
	return "r"
}
--- lib/mod.zg
pub struct Counter {
	pub tag: str
}
EOF

reject a-namespace-this-module-did-not-import-constructing E5007 at=4:2 seed-gap <<'EOF'
import "./mid"

fn main() {
	c := lib.Counter("a")
	print c.tag
	print mid.relay()
}
--- mid/mod.zg
import "/lib"

pub fn relay() -> str {
	return "r"
}
--- lib/mod.zg
pub struct Counter {
	pub tag: str
}
EOF

# `seed-gap`, and it EARNED the marker rather than always having carried it: the seed used to
# refuse `lib.Colour.Red` with `type "Colour" used as a value` — a no about a form it did not
# read, and one it gave identically when `lib` WAS imported — so a marker here would have
# asserted its own opposite. It reads the form now (the compiler's own diagnostic registry is
# an enum one module over), and reading it is what leaves the rule about WHO IMPORTED WHAT
# unenforced, exactly as it is for every other member a namespace reaches.
reject a-namespace-this-module-did-not-import-naming-a-variant E5007 at=4:2 seed-gap <<'EOF'
import "./mid"

fn main() {
	c := lib.Colour.Red
	print int(c)
	print mid.relay()
}
--- mid/mod.zg
import "/lib"

pub fn relay() -> str {
	return "r"
}
--- lib/mod.zg
pub enum Colour {
	Red
	Green
}
EOF

reject a-namespace-this-module-did-not-import-spawned E5007 <<'EOF'
import "./mid"

fn main() {
	spawn lib.shout("a")
	print mid.relay()
}
--- mid/mod.zg
import "/lib"

pub fn relay() -> str {
	return "r"
}
--- lib/mod.zg
pub fn shout(s: str) {
	print s
}
EOF

# A PROGRAM TOO LARGE TO ASSEMBLE, which was a SIGKILL: no code, no place, nothing to read —
# the one failure shape the standing contract exists to prevent, and the reason #10 is more
# than a performance note. The ceiling is lowered to 200 bytes here rather than a program being
# written that reaches the real one; what is asserted is that there IS a size at which this
# compiler says so, by name.
reject a-unit-larger-than-the-emit-budget E5016 'bytes of C, and that is the ceiling' emit-max=200 seed-gap <<'EOF'
fn main() {
	print "the C for this is more than two hundred bytes"
}
EOF

# --- import cycles ------------------------------------------------------------------------
#
# "Import cycles between modules are rejected" (docs/runtime/package.md). Nothing detected
# one, at either layer: `ca` importing `cb` importing `ca` compiled and ran, on an
# initialization order no chapter defines.
reject an-import-cycle-between-two-modules E5014 <<'EOF'
import "./ca"

fn main() {
	print ca.a_one()
}
--- ca/mod.zg
import "/cb"

pub fn a_one() -> int {
	return cb.b_one() + 1
}
--- cb/mod.zg
import "/ca"

pub fn b_one() -> int {
	return 10
}
EOF

# A FILE THAT IMPORTS ITS OWN MODULE IS NOT A CYCLE, and it used to be reported as one. A
# cycle is two modules with no order between them; this has a perfectly good order and is
# simply meaningless — the file is IN the module it named, so the names are already in scope.
# The advice E5014 gives ("put the mutually recursive declarations in ONE module") is exactly
# what this author already did.
reject a-file-that-imports-its-own-module E5015 'is the module this file is already part of' <<'EOF'
import "./solo"

fn main() {
	print solo.one()
}
--- solo/solo.zg
import "/solo"

pub fn one() -> int {
	return 1
}
--- solo/mod.zg
import pub "./solo"
EOF

# THE ENTRY FILE'S OWN NAME, and this half was SILENT under `--emit check`. The cycle rule
# reads the stack of modules imported on the way down, and the flat loader never pushes the
# file's OWN module — so `zerg build` refused this (it walks units, which do push it) and
# `--emit check` passed it clean. One compiler, one program, two answers, and the silent one
# is the question an editor asks on every keystroke.
# The case NAME is the entry's file name here, so it has to be a package name itself.
reject entry_imports_itself E5015 'is the module this file is already part of' at=1:8 <<'EOF'
import "./entry_imports_itself"

fn main() {
	print 1
}
EOF

# THE SENTENCE SAYS WHICH WAY IN, AND SAYS "SAFE CODE" ONCE (#383). A caller hands the rule the
# phrase its clause opens with; a whole clause handed in read "this call is in safe code it from
# safe code". A `spawn` and a `defer` reach the callee down a resolver of their own, so each
# pins its own phrase.
reject unsafe-group-fn-spawned E3083 'only from unsafe — calling it through a `spawn` from safe code is what' <<'EOF'
unsafe {
	fn poke() {
		print 7
	}
}

fn main() {
	spawn poke()
	print 1
}
EOF

reject unsafe-group-fn-deferred E3083 'only from unsafe — calling it through a `defer` from safe code is what' <<'EOF'
unsafe {
	fn poke() {
		print 7
	}
}

fn main() {
	defer poke()
	print 1
}
EOF

reject assign-to-the-receiver E3005 <<'EOF'
struct P {
	pub x: int
}
impl P {
	fn set() {
		this = P(1)
	}
}
fn main() {
	p := P(0)
	p.set()
}
EOF

reject a-spec-extending-no-spec E3015 <<'EOF'
spec A: Nope {
	fn f()
}
struct P {
	pub x: int
}
impl A for P {
	fn f() {
		print this.x
	}
}
fn main() {
	p := P(1)
	p.f()
}
EOF

reject an-if-expression-with-two-types E3020 <<'EOF'
fn main() {
	x := if true { 1 } else { "s" }
	print x
}
EOF

# the borrow reaches `this` THROUGH a field, so the method mutates its receiver without
# saying `mut fn` — the half of the rule that is not about the argument at all.
reject a-borrow-of-a-field-of-an-immutable-receiver E3023 <<'EOF'
struct P {
	pub x: int
}
fn bump(mut &n: int) {
	n = n + 1
}
impl P {
	fn go() {
		bump(this.x)
	}
}
fn main() {
	p := P(1)
	p.go()
}
EOF

# the seed RAISES this one at run time, where `zerg` reads the constant and answers now.
reject divide-by-a-constant-zero E3030 seed-gap <<'EOF'
fn main() {
	x := 1 / 0
	print x
}
EOF

reject a-fold-past-int-measured-against-a-byte E3031 <<'EOF'
fn main() {
	x: byte = 9223372036854775807 * 2
	print int(x)
}
EOF

reject a-binding-of-nil E3034 <<'EOF'
fn main() {
	x := nil
	print 1
}
EOF

# --- an empty list that no position types -----------------------------------------
#
# `x := []` is already refused, in refuse-check. These are the same literal where
# the missing type is not a binding's: each one used to lower to `(zrt_list){0}` and cc
# reported it against generated C. A typed position (`xs: list[int] = []`, `return []`
# from `-> list[int]`) still builds. A bare `[]` as an if or match arm is refused too,
# because the arm supplies no element type; adopting the other arm is a different rule.

reject printing-an-empty-list E3034 'the empty list' <<'EOF'
fn main() {
	print []
}
EOF

reject comparing-with-an-empty-list E3034 'the empty list' <<'EOF'
fn main() {
	xs := [1]
	print xs == []
}
EOF

reject a-list-of-an-empty-list E3034 'the empty list' <<'EOF'
fn main() {
	xs := [[]]
	print xs.len()
}
EOF

reject a-tuple-holding-an-empty-list E3034 'the empty list' <<'EOF'
fn main() {
	t := (1, [])
	print t.0
}
EOF

reject a-fill-of-an-empty-list E3034 'the empty list' <<'EOF'
fn main() {
	xs := [[]; 2]
	print xs.len()
}
EOF

reject assigning-a-tuple-holding-an-empty-list E3034 'the empty list' <<'EOF'
fn main() {
	mut a := 0
	mut b: list[int] = []
	(a, b) = (1, [])
	print a
}
EOF

# AS A BRANCH OR AN ARM (#342). A branch is typed by what it holds and not by the slot the whole
# expression fills, so the literal has nothing to read an element type from — wherever the
# result then goes, a `return` or a typed binding. It used to build a list of zero-byte
# elements: every later append wrote nothing, and the program printed `[0, 0]`. Each case
# appends afterwards, which is the read that was wrong.
reject an-empty-list-in-an-if-branch E3034 'the empty list' <<'EOF'
fn pick(k: int) -> list[int] {
	return if k == 2 { [] } else { [9] }
}

fn main() {
	mut xs := pick(2)
	xs.append(1)
	xs.append(2)
	print xs
}
EOF

reject an-empty-list-in-an-else-branch E3034 'the empty list' <<'EOF'
fn main() {
	k := 2
	mut xs: list[int] = if k != 2 { [9] } else { [] }
	xs.append(1)
	print xs
}
EOF

reject an-empty-list-in-a-match-arm E3034 'the empty list' <<'EOF'
fn main() {
	k := 1
	mut xs: list[str] = match k {
		1 => []
		_ => ["z"]
	}
	xs.append(str(k) + "!")
	print xs
}
EOF

reject an-empty-list-in-the-last-match-arm E3034 'the empty list' <<'EOF'
fn pick(k: int) -> list[str] {
	return match k {
		3 => ["z"]
		_ => []
	}
}

fn main() {
	mut xs := pick(1)
	xs.append("a")
	print xs
}
EOF

# AN EMPTY MAP WHERE NO POSITION SAYS WHAT IT HOLDS (#332). `x := {:}` was always turned away;
# the same literal one step further from a declared type was not. It was built as a table of
# integers and handed to whatever asked, so a `map[str, int]` taken from a branch compared its
# keys by where they live — a wrong answer, from a program that compiled in silence. A branch
# is typed by what it holds and not by the slot the whole expression fills, so the literal has
# nothing to read a type from in either an `if` or a `match`, wherever the result then goes.
# The seed has had this rule all along, which is how the loss reads from here.
reject an-empty-map-in-an-if-branch E3034 'the empty map `{:}`' <<'EOF'
fn main() {
	k := 2
	x: map[str, int] = if k == 2 { {:} } else { {"a": 1} }
	print x.len()
}
EOF

reject an-empty-map-in-an-else-branch E3034 'the empty map `{:}`' <<'EOF'
fn main() {
	k := 2
	x: map[str, int] = if k != 2 { {"a": 1} } else { {:} }
	print x.len()
}
EOF

reject an-empty-map-in-a-branch-passed-on E3034 'the empty map `{:}`' <<'EOF'
fn size(m: map[str, int]) -> int {
	return m.len()
}

fn main() {
	k := 2
	print size(if k == 2 { {:} } else { {"a": 1} })
}
EOF

reject an-empty-map-in-a-match-arm E3034 'the empty map `{:}`' <<'EOF'
fn main() {
	k := 2
	x: map[str, int] = match k {
		2 => {:}
		_ => {"a": 1}
	}
	print x.len()
}
EOF

reject an-empty-map-in-the-last-match-arm E3034 'the empty map `{:}`' <<'EOF'
fn main() {
	k := 2
	x: map[str, int] = match k {
		3 => {"a": 1}
		_ => {:}
	}
	print x.len()
}
EOF

reject an-empty-map-in-a-match-returned E3034 'the empty map `{:}`' <<'EOF'
fn pick(k: int) -> map[str, int] {
	return match k {
		2 => {:}
		_ => {"a": 1}
	}
}

fn main() {
	print pick(2).len()
}
EOF

# A TUPLE ELEMENT, AND AN ELEMENT OF A LITERAL NOBODY TYPED. The tuple's own type is read from
# its elements and so is an untyped list's, map's or fill's, which leaves this one unread —
# also when the tuple is then assigned to names that do have types.
reject an-empty-map-in-a-tuple E3034 'the empty map `{:}`' <<'EOF'
fn main() {
	t := (1, {:})
	print t.0
}
EOF

reject an-empty-map-in-a-tuple-assigned E3034 'the empty map `{:}`' <<'EOF'
fn main() {
	mut a: int = 0
	mut b: map[str, int] = {"a": 1}
	(a, b) = (1, {:})
	print a + b.len()
}
EOF

reject an-empty-map-in-an-untyped-list E3034 'the empty map `{:}`' <<'EOF'
fn main() {
	xs := [{:}]
	print xs.len()
}
EOF

reject an-empty-map-in-an-untyped-map E3034 'the empty map `{:}`' <<'EOF'
fn main() {
	mm := {1: {:}}
	print mm.len()
}
EOF

reject an-empty-map-in-an-untyped-fill E3034 'the empty map `{:}`' <<'EOF'
fn main() {
	xs := [{:}; 2]
	print xs.len()
}
EOF

# AN ARGUMENT ONLY A TYPE PARAMETER DESCRIBES. `T` is solved FROM the argument, so the
# parameter is not a position that gives one a type — and the typed binding the call's answer
# lands in is too late to.
reject an-empty-map-for-a-type-parameter E3034 'the empty map `{:}`' <<'EOF'
fn same[T](q: T) -> T {
	return q
}

fn main() {
	x: map[str, int] = same({:})
	print x.len()
}
EOF

# AND WHERE THERE IS NO POSITION AT ALL: printed, asked a question, walked. Each of these
# built, and each answered as a map of integers would.
reject an-empty-map-printed E3034 'the empty map `{:}`' <<'EOF'
fn main() {
	print {:}
}
EOF

reject an-empty-map-as-a-receiver E3034 'the empty map `{:}`' <<'EOF'
fn main() {
	print {:}.len()
}
EOF

reject an-empty-map-walked E3034 'the empty map `{:}`' <<'EOF'
fn main() {
	for v in {:} {
		print v
	}
	print 0
}
EOF

# --- nil is not a value ------------------------------------------------------------
#
# Two forms ANSWER nil and neither says so on its face: a `fn` with no `-> type`
# (GRAMMAR#fn-decl) and a block whose last statement is not an expression (GRAMMAR#block).
# A TYPED position already judged both; the inference path had no rule at all, so all of
# these reached cc — as `variable has incomplete type 'void'`, as `initializing 'int64_t'
# with an expression of incompatible type 'void'`, and as a `void` list element and struct
# field. The sentence tells the pair apart from the container pair.

reject a-binding-inferred-from-a-void-call E3086 'and this one is nil' <<'EOF'
fn f() {
	print "f"
}

fn main() {
	x := f()
	print 1
}
EOF

reject a-binding-inferred-from-a-valueless-block E3086 'and this one is nil' <<'EOF'
fn main() {
	z := {
		nop
	}
	print 1
}
EOF

reject printing-a-void-call E3086 '`print` needs a value' <<'EOF'
fn f() {
	print "f"
}

fn main() {
	print f()
}
EOF

reject an-f-string-hole-holding-nil E3086 'this rendering needs a value' <<'EOF'
fn f() {
	print "f"
}

fn main() {
	print(f"{f()}")
}
EOF

reject a-list-of-a-void-call E3086 'a part of this one is nil' <<'EOF'
fn f() {
	print "f"
}

fn main() {
	xs := [f()]
	print xs.len()
}
EOF

reject a-tuple-holding-a-void-call E3086 'a part of this one is nil' <<'EOF'
fn f() {
	print "f"
}

fn main() {
	t := (f(), 1)
	print t.1
}
EOF

# --- the top level runs nothing ----------------------------------------------------
#
# `program ::= stmt-list` (GRAMMAR#program) is script mode, and a compiled program has no
# moment at which to run a statement — outside `main` lives only immutable state readied
# before it (docs/runtime/package.md). All three used to be parsed and then DROPPED: the
# program built, and printed nothing.
#
# The seed drops them too, which is the narrower compiler being narrower; its README says so.

reject a-print-at-the-top-level E3087 '`print` opens a statement' at=1:1 seed-gap <<'EOF'
print 999

fn main() {
	print 1
}
EOF

reject an-if-at-the-top-level E3087 '`if` opens a statement' at=1:1 seed-gap <<'EOF'
if true {
	print 1
}

fn main() {
	print 2
}
EOF

reject a-loop-at-the-top-level E3087 '`for` opens a statement' at=1:1 seed-gap <<'EOF'
for {
	break
}

fn main() {
	print 1
}
EOF

reject an-if-on-an-optional E3052 <<'EOF'
fn main() {
	x: int? = 1
	if x {
		print 1
	}
}
EOF

reject a-display-that-mutates E3058 <<'EOF'
struct P {
	pub x: int
}
impl P {
	mut fn display() -> str {
		return "p"
	}
}
fn main() {
	p := P(1)
	print p.display()
}
EOF

reject a-struct-literal-missing-a-field E3067 <<'EOF'
struct P {
	pub a: int
	pub b: int
}
fn main() {
	p := P(1)
	print p.a
}
EOF

# A DEFAULT MAKES ONE FIELD OPTIONAL, NOT THE ONES BEFORE IT. Backfilling runs from the end
# of the written arguments forward, so a construction that stops short of a field with no
# default is still short — the same rule a `fn` parameter default follows, and the one that
# would go quiet if a defaulted field anywhere in the type were read as "this may be empty".
reject a-required-field-before-a-defaulted-one E3067 'the field `w` of `Box`' <<'EOF'
struct Box {
	pub w: int
	pub h: int = 4
}

fn main() {
	b := Box()
	print b.h
}
EOF

# --- a private field must carry a default -----------------------------------------------
#
# GRAMMAR's FIELD VISIBILITY & DEFAULTS note: a non-`pub` field is module-private, and MUST
# carry a default. The field-wise `T(...)` constructor is public and there are no zero
# values, so a field with no default is one every construction has to supply — and outside
# the module a private field cannot even be read, which makes the type unbuildable from
# where it is used.
#
# The rule was UNENFORCEABLE until field defaults existed, so the compiler accepted this and
# the MUST was dead in both directions: no program could obey it, and none was asked to.
reject a-private-field-with-no-default E4045 '`m` of `Q`' <<'EOF'
struct Q {
	pub n: int
	m: int
}

fn main() {
	q := Q(9, 4)
	print q.m
}
EOF

# A `T?` IS THE EXCEPTION THE NOTE NAMES — its implicit default is `nil` — so the rule has to
# be written against a field that is NOT one, and this pins that it still fires when the
# struct has an optional beside it.
reject a-private-field-beside-an-optional E4045 '`m` of `R`' <<'EOF'
struct R {
	pub n: int
	o: int?
	m: str
}

fn main() {
	r := R(9, 1, "x")
	print r.m
}
EOF

reject an-undefined-name E3069 <<'EOF'
fn main() {
	print nosuchname
}
EOF

# THE STR BRIDGES UNDER THEIR OWN NAMES. `bytearray` is `list[byte]` and `runearray` is
# `list[rune]`, so each converts exactly one value — a name that IS a type is a conversion,
# not a constructor, and `[]` is what builds an empty list.
reject a-bytearray-of-nothing E2033 <<'EOF'
fn main() {
	b := bytearray()
	print b.len()
}
EOF

reject a-bytearray-of-two-values E2034 <<'EOF'
fn main() {
	b := bytearray("a", "b")
	print b.len()
}
EOF

# A VARIANT PATTERN WRITTEN WITHOUT ITS ENUM, which is the mistake the pattern rule is really
# about — the author meant two variants and wrote two BARE names, and a bare name in pattern
# position is always a fresh binding (GRAMMAR#pattern). So `Red` binds the subject and covers
# everything, and `Green` below it can never run.
#
# It is E4032 rather than a rule of its own, and that is the point: this is refused for what
# the arms DO and not for how the first letter is typed. The rule that used to stand here
# read the capital instead, so `n := 3; match n { 1 => …  Zzz => … }` was refused with
# "`Zzz` is a variant of some enum" in a program that declared no enum at all.
reject a-bare-name-pattern-covers-the-arms-below E4032 <<'EOF'
enum Color {
	Red
	Green
}

fn main() {
	c := Color.Red
	print match c {
		Red   => "r"
		Green => "g"
	}
}
EOF

# THE VALUE POSITION, the other half of the same rule. A bare variant here is not a silent
# meaning change the way a pattern is — it simply resolves, which is the problem: two enums
# that both declare a `Red` cannot both have it, and an enum that GAINS one takes a name the
# program was already using.
reject a-bare-variant-value E3079 seed-gap <<'EOF'
enum Color {
	Red
	Green
}

fn main() {
	c := Red
	print 1
}
EOF

# A LOCAL SPELLED LIKE A VARIANT ONLY SHADOWS IT WHILE IT IS LIVE. The binding wins where it is
# in scope (codegen/local_named_like_variant); past its block nothing binds the name, and the
# bare spelling is the variant again — refused, not read from a binding that has ended.
reject a-bare-variant-past-a-local-of-its-name E3079 'write `Color.Red`' seed-gap <<'EOF'
enum Color {
	Red
	Green
}

fn main() {
	if true {
		Red := 7
		print Red
	}
	c := Red
	print 1
}
EOF

reject a-bare-generic-variant-past-a-local-of-its-name E3079 'write `M.B`' <<'EOF'
enum M[T] {
	A(T)
	B
}

fn main() {
	if true {
		B := 7
		print B
	}
	k: M[int] = B
	print 1
}
EOF

# A BARE VARIANT IS THIS FILE'S (#57), and the sentence names the enum THIS file declared even
# when another file of the program declares a variant of the same name. The lookup used to be
# program-wide and answered the first enum loaded, so it named the other module's — and typed
# the value as that enum too, which opened the finding with a wrong-answer E3032.
#
# IN PAIRS that differ only in which file writes the bare name. Whichever enum a program-wide
# lookup meets first, one case of each pair is answered with the other file's enum; a single
# case could agree with that lookup by accident.
reject a-bare-payload-variant-names-this-files-enum E3079 'write `Local.Chan`' seed-gap <<'EOF'
import "./far"

enum Local {
	Chan(int)
	Idle
}

fn pick() -> Local {
	return Chan(1)
}

fn main() {
	pick()
	print far.one()
}
--- far/mod.zg
pub enum Remote {
	Chan(int)
	Idle
}

pub fn one() -> int {
	return 1
}
EOF

reject a-bare-payload-variant-in-a-module-names-its-enum E3079 'write `Remote.Chan`' seed-gap <<'EOF'
import "./far"

enum Local {
	Chan(int)
	Idle
}

fn main() {
	l := Local.Chan(1)
	print far.one()
}
--- far/mod.zg
pub enum Remote {
	Chan(int)
	Idle
}

fn pick() -> Remote {
	return Chan(1)
}

pub fn one() -> int {
	pick()
	return 1
}
EOF

reject a-bare-payload-free-variant-names-this-files-enum E3079 'write `Local.Idle`' seed-gap <<'EOF'
import "./far"

enum Local {
	Chan(int)
	Idle
}

fn pick() -> Local {
	return Idle
}

fn main() {
	pick()
	print far.one()
}
--- far/mod.zg
pub enum Remote {
	Chan(int)
	Idle
}

pub fn one() -> int {
	return 1
}
EOF

reject a-bare-payload-free-variant-in-a-module-names-its-enum E3079 'write `Remote.Idle`' seed-gap <<'EOF'
import "./far"

enum Local {
	Chan(int)
	Idle
}

fn main() {
	l := Local.Idle
	print far.one()
}
--- far/mod.zg
pub enum Remote {
	Chan(int)
	Idle
}

fn pick() -> Remote {
	return Idle
}

pub fn one() -> int {
	pick()
	return 1
}
EOF

# A GENERIC ENUM'S VARIANT IS NO DIFFERENT. It used to be read bare as a construction whose
# arguments solved the enum (`A(1)` built an `M[int]`), and where they did not the reader was
# told about an unsolved parameter (E3156) or an undefined name (E3069) rather than that the
# name needs its enum. The sentence names the enum as it is declared — `M.B`, never
# `M[int].B`, which is not a spelling a reader can write — whether the type came from the
# arguments, from the position, or from neither, and wherever the bare name stands.
reject a-bare-generic-variant-solved-by-its-argument E3079 'write `M.A`' seed-gap <<'EOF'
enum M[T] {
	A(T)
	B
}

fn main() {
	k := A(1)
	print 1
}
EOF

reject a-bare-generic-variant-at-a-typed-position E3079 'write `Two.L`' seed-gap <<'EOF'
enum Two[X, Y] {
	L(X)
	R(Y)
}

fn main() {
	t: Two[int, str] = L(3)
	print 1
}
EOF

reject a-bare-payload-free-generic-variant E3079 'write `M.B`' seed-gap <<'EOF'
enum M[T] {
	A(T)
	B
}

fn main() {
	k := B
	print 1
}
EOF

reject a-bare-generic-variant-names-the-enum-not-its-instance E3079 '`B` is a variant of `M`, and a variant is named through its enum — write `M.B`' <<'EOF'
enum M[T] {
	A(T)
	B
}

fn main() {
	k: M[int] = B
	print 1
}
EOF

reject a-bare-generic-variant-as-an-argument E3079 'write `M.A`' seed-gap <<'EOF'
enum M[T] {
	A(T)
	B
}

fn take(m: M[int]) -> int {
	return 1
}

fn main() {
	print take(A(2))
}
EOF

reject a-bare-generic-variant-as-a-list-element E3079 'write `M.A`' seed-gap <<'EOF'
enum M[T] {
	A(T)
	B
}

fn main() {
	ks: list[M[int]] = [M.A(1), A(2)]
	print ks.len()
}
EOF

# Two generic enums declaring the same variant: the one named is the one the position asks
# for, the way `a-bare-payload-variant-names-this-files-enum` holds it for two plain ones.
reject a-bare-generic-variant-two-enums-declare E3079 'write `L1.A`' seed-gap <<'EOF'
enum L1[T] {
	A(T)
	B
}

enum L2[T] {
	A(T)
	C
}

fn main() {
	k: L1[int] = A(1)
	print 1
}
EOF

# ANOTHER MODULE'S GENERIC VARIANT is not in this file's scope at all, so the name is undefined
# — and the sentence says which enum has it and how to reach it, through the module and the
# enum as declared. A private enum is not reachable, and the sentence says where it lives.
reject a-bare-generic-variant-of-another-module E3069 '`B` is a variant of `gm.M` — name it through its module (`gm.M.B`)' <<'EOF'
import "./gm"

fn main() {
	k: gm.M[int] = B
	print 1
}
--- gm/mod.zg
pub enum M[T] {
	A(T)
	B
}
EOF

reject a-bare-generic-variant-call-of-another-module E4016 '`A` is a variant of `gm.M` — name it through its module (`gm.M.A`)' <<'EOF'
import "./gm"

fn main() {
	k := A(1)
	print 1
}
--- gm/mod.zg
pub enum M[T] {
	A(T)
	B
}
EOF

reject a-bare-generic-variant-of-a-private-enum E4016 '`A` is a variant of `P`, declared in' <<'EOF'
import "./pm"

fn main() {
	k := A(1)
	print pm.one()
}
--- pm/mod.zg
enum P[T] {
	A(T)
	B
}

pub fn one() -> int {
	return 1
}
EOF

# A GENERIC VARIANT READ AGAINST THE TYPE ITS POSITION ASKS FOR. The position decides the
# specialization (docs/core/type-system.md), so a payload that disagrees with it is a wrong
# payload, named at the payload — never the variant of a plain enum that happens to declare
# the same name. The program declares such a `K` beside `Two`, so a reading that picks the
# wrong enum shows in the sentence. Wherever a position states the type, the rule is this one.
#
# The program each case below is a `main` appended to: `Two` beside a plain `K` declaring
# the same variant names, and a parameter of each kind of position.
two_prelude='enum Two[A, B] {
	L(A)
	R(B)
	N
}

struct P {
	pub x: int
}

enum K {
	L(int)
	R(str)
}

struct Box[T] {
	pub v: T
}

fn tp(t: Two[P, int]) -> int {
	return 2
}

fn gk[T](xs: list[T]) -> T {
	return xs[0]
}

fn idf[T](x: T) -> T {
	return x
}

fn fk(k: K) -> int {
	return 3
}'

reject a-generic-variant-payload-against-its-parameter E3036 'payload 1 of `L` is P, and this gives int' <<EOF
$two_prelude

fn main() {
	print tp(Two.L(3))
}
EOF

reject a-generic-variant-payload-against-its-list-element E3036 'payload 1 of `L` is P, and this gives int' <<EOF
$two_prelude

fn main() {
	xs: list[Two[P, int]] = [Two.L(3)]
	print xs.len()
}
EOF

reject a-generic-variant-payload-against-its-assignment E3036 'payload 1 of `L` is P, and this gives int' <<EOF
$two_prelude

fn main() {
	mut t: Two[P, int] = Two.N
	t = Two.L(3)
	print tp(t)
}
EOF

reject a-generic-variant-payload-against-its-option-slot E3036 'payload 1 of `L` is P, and this gives int' <<EOF
$two_prelude

fn main() {
	o: Two[P, int]? = Two.L(3)
	print 1
}
EOF

reject a-generic-variant-list-join-disagrees E3036 'payload 1 of `L` is P, and this gives int' <<EOF
$two_prelude

fn main() {
	xs := [Two.L(P(1)), Two.R(2), Two.L(3)]
	print xs.len()
}
EOF

reject a-generic-variant-map-join-disagrees E3036 'payload 1 of `L` is P, and this gives int' <<EOF
$two_prelude

fn main() {
	m := {"a": Two.L(P(1)), "b": Two.R(2), "c": Two.L(3)}
	print m.len()
}
EOF

# AND WHERE NOTHING ASKS FOR A `Two`, NOTHING DECIDES: a position that states no
# specialization of it leaves the unmentioned parameter unsolved, and a generic call's `T`
# never comes from where its answer lands (docs/core/type-system.md). These hold the boundary
# the position rule must not cross.
reject a-generic-variant-as-a-match-subject E3156 'leaves `B` unsolved' seed-gap <<EOF
$two_prelude

fn main() {
	match Two.L(3) {
		Two.L(v) => { print v }
		_ => { print 0 }
	}
}
EOF

reject a-generic-variant-bound-by-walrus E3156 'leaves `B` unsolved' seed-gap <<EOF
$two_prelude

fn main() {
	a := Two.L(3)
	print 1
}
EOF

reject a-generic-variant-in-an-int-slot E3156 'leaves `A` unsolved' <<EOF
$two_prelude

fn main() {
	x: int = Two.R(3)
	print x
}
EOF

reject a-generic-variant-for-a-plain-enum-parameter E3156 'leaves `B` unsolved' <<EOF
$two_prelude

fn main() {
	print fk(Two.L(3))
}
EOF

reject a-generic-variant-as-a-generic-fn-argument E3156 'leaves `B` unsolved' seed-gap <<EOF
$two_prelude

fn main() {
	print tp(idf(Two.L(P(1))))
}
EOF

reject a-generic-variant-as-a-generic-struct-field E3156 'leaves `B` unsolved' seed-gap <<EOF
$two_prelude

fn main() {
	b := Box(Two.L(3))
	print 1
}
EOF

reject a-generic-variant-under-a-generic-call-answer E3156 'leaves `B` unsolved' seed-gap <<EOF
$two_prelude

fn main() {
	print tp(gk([Two.L(P(7))]))
}
EOF

# A MAP'S VALUES ARE JOINED AS A LIST'S ELEMENTS ARE, so values that leave a parameter open
# are the variant's refusal there too. The map is not empty, and "the empty map" would blame a
# form the reader did not write — for one value, and for several that leave `B` open. The
# program is `Two` and `P` alone: a map that nothing else in the file explains.
two_bare='enum Two[A, B] {
	L(A)
	R(B)
	N
}

struct P {
	pub x: int
}'

reject a-generic-variant-map-leaves-a-parameter E3156 'leaves `B` unsolved' <<EOF
$two_bare

fn main() {
	m := {"a": Two.L(P(5))}
	print m.len()
}
EOF

reject a-generic-variant-map-join-leaves-a-parameter E3156 'leaves `B` unsolved' <<EOF
$two_bare

fn main() {
	m := {"a": Two.L(P(5)), "b": Two.L(6)}
	print m.len()
}
EOF

# A PATTERN IS TYPED BY ITS SUBJECT, not by the file, so a bare `Chan(n)` against a `Local`
# that has no `Chan` is the wrong enum's variant when another file declares one — never "no
# variant named `Chan`". The file-scoped lookup above must not reach this question.
reject a-bare-pattern-of-another-files-variant E4018 <<'EOF'
import "./far"

enum Local {
	Idle
	Busy
}

fn main() {
	l := Local.Idle
	print match l {
		Chan(n) => n
		_       => far.one()
	}
}
--- far/mod.zg
pub enum Remote {
	Chan(int)
	Idle
}

pub fn one() -> int {
	return 1
}
EOF

# A BARE NAME ONLY ANOTHER FILE DECLARES AS A VARIANT is undefined here, and the finding says
# where the variant does live — spelled through the namespace this file bound for its module,
# which is the one spelling that reaches it. A call and a value are the two codes it reaches.
reject a-bare-call-of-another-modules-variant E4016 '`Chan` is a variant of `far.Remote` — name it through its module (`far.Remote.Chan`)' <<'EOF'
import "./far"

fn main() {
	x := Chan(1)
	print far.one()
}
--- far/mod.zg
pub enum Remote {
	Chan(int)
	Idle
}

pub fn one() -> int {
	return 1
}
EOF

reject a-bare-value-of-another-modules-variant E3069 '`Idle` is a variant of `far.Remote` — name it through its module (`far.Remote.Idle`)' <<'EOF'
import "./far"

fn main() {
	x := Idle
	print far.one()
}
--- far/mod.zg
pub enum Remote {
	Chan(int)
	Idle
}

pub fn one() -> int {
	return 1
}
EOF

# and a module this file did not import has no spelling here, so the finding names its file
reject a-bare-call-of-an-unimported-modules-variant E4016 'is a variant of `Remote`, declared in' <<'EOF'
import "./near"

fn main() {
	x := Chan(1)
	print near.one()
}
--- near/mod.zg
import "./far"

pub fn one() -> int {
	return far.one()
}
--- near/far/mod.zg
pub enum Remote {
	Chan(int)
	Idle
}

pub fn one() -> int {
	return 1
}
EOF

# a RE-EXPORT is a spelling too: `mid` puts `sink` on its surface, so `mid.Remote.Chan` reaches it
reject a-bare-call-of-a-re-exported-variant E4016 '`Chan` is a variant of `mid.Remote` — name it through its module (`mid.Remote.Chan`)' <<'EOF'
import "./mid"

fn main() {
	x := Chan(1)
	print mid.one()
}
--- mid/mod.zg
import pub "./sink"

pub fn one() -> int {
	return 1
}
--- mid/sink/mod.zg
pub enum Remote {
	Chan(int)
	Idle
}
EOF

# and a PRIVATE enum has no spelling here either, so the finding never offers one the reader
# would then be refused for
reject a-bare-call-of-another-modules-private-variant E4016 'is a variant of `Remote`, declared in' <<'EOF'
import "./far"

fn main() {
	x := Chan(1)
	print far.one()
}
--- far/mod.zg
enum Remote {
	Chan(int)
	Idle
}

pub fn one() -> int {
	return 1
}
EOF

# `del` says what a name IS, which is a program-wide question: a variant another file declares
# is still a variant and not "nothing this program declares".
reject del-of-another-modules-variant E3104 'names a variant' <<'EOF'
import "./far"

fn main() {
	del Idle
	print far.one()
}
--- far/mod.zg
pub enum Remote {
	Chan(int)
	Idle
}

pub fn one() -> int {
	return 1
}
EOF

# AN ENTRY WHOSE PATH STARTS WITH `<` IS STILL A FILE. The bracket is how a tree the compiler
# wrote is marked, and read by the bracket alone `zerg build '<a-bracketed-entry>.zg'` was
# compiler-written: every privacy silence applied, and a private name of another module was
# callable from it.
reject '<a-bracketed-entry>' E3001 bare-entry <<'EOF'
import "./far"

fn main() {
	print far.hid()
}
--- far/mod.zg
fn hid() -> int {
	return 7
}

pub fn one() -> int {
	return 1
}
EOF

# AND THE BUILT-IN IS NOT AN EXCEPTION. `Left` and `Right` are variants of `Either`, and
# they were the last two names in this language that read as themselves — for a mechanical
# reason rather than a decided one: they are context-typed, so this compiler matched them by
# name instead of resolving them through their type.
# A CALL THROUGH A FUNCTION VALUE COUNTS ITS ARGUMENTS. chk_call_arity's table is keyed by
# NAME, and a value has none — its comment said so and handed the case to emit, which never
# took it, so both spellings of the wrong count were rendered into the cast and reported by
# cc. `reject-fuzz` found it the first time the corpus held a program that calls one.
reject too-many-arguments-through-a-fn-value E3082 <<'EOF'
fn apply(f: fn (int) -> int, v: int) -> int {
	return f(v, 1)
}

fn main() {
	print apply(fn (x: int) -> int { return x }, 1)
}
EOF

reject too-few-arguments-through-a-fn-value E3082 <<'EOF'
fn apply(f: fn (int) -> int) -> int {
	return f()
}

fn main() {
	print apply(fn (x: int) -> int { return x })
}
EOF

# A CLOSURE'S DEFAULT IS NOT IN ITS TYPE (docs/code/functions.md). A call by the name it was
# bound to with `:=` fills one; a call through any other value has only the type to go by, so
# leaving the argument off is the arity rule above — a parameter of fn type, a `mut` binding,
# a copy and a capture each — and never a default filled from a declaration it cannot see.
reject a-closure-default-through-a-parameter E3082 <<'EOF'
fn apply(g: fn (int, int) -> int) -> int {
	return g(1)
}

fn main() {
	f := fn (x: int, y: int = 2) -> int {
		return x + y
	}
	print apply(f)
}
EOF

reject a-closure-default-through-a-mut-binding E3082 <<'EOF'
fn main() {
	mut f := fn (x: int, y: int = 2) -> int {
		return x + y
	}
	print f(1)
}
EOF

reject a-closure-default-through-a-copy E3082 <<'EOF'
fn main() {
	f := fn (x: int, y: int = 2) -> int {
		return x + y
	}
	g := f
	print g(1)
}
EOF

reject a-closure-default-through-a-capture E3082 <<'EOF'
fn main() {
	f := fn (x: int, y: int = 2) -> int {
		return x + y
	}
	h := fn () -> int {
		return f(1)
	}
	print h()
}
EOF

# and a call by the name is held to the rules a named call is: a name skipping a parameter that
# has no default — before the last one written, since past it the call simply stops short, which
# is the arity rule's — and the two rules a named declaration's default is judged by where it is
# written
reject a-closure-call-skipping-a-required-parameter E4109 <<'EOF'
fn main() {
	f := fn (x: int, y: int, z: int = 3) -> int {
		return x + y + z
	}
	print f(x: 1, z: 2)
}
EOF

reject a-closure-call-stopping-short-of-a-required-parameter E3082 <<'EOF'
fn main() {
	f := fn (x: int = 1, y: int) -> int {
		return x + y
	}
	print f(x: 1)
}
EOF

reject a-closure-default-that-does-not-fit E3009 <<'EOF'
fn main() {
	f := fn (x: int, y: str = 2) -> int {
		return x
	}
	print f(1, "a")
}
EOF

reject a-closure-mut-ref-with-a-default E3008 <<'EOF'
fn main() {
	f := fn (x: int, mut &y: int = 2) {
		y = x
	}
	mut a := 1
	f(1, a)
}
EOF

# CARVE-OUT (c)'s second sentence. A closure's omitted parameter types come from the
# function type it is checked against, so a closure that meets no such position has nowhere
# to take them from — and the specification says that is an error rather than a guess. It
# was a parser NotImplemented while the carve-out was unbuilt; now the form is read,
# and this is what is left of it: a rule, with a place, at the closure.
reject a-closure-with-no-position-to-type-it E3081 <<'EOF'
fn main() {
	f := fn (x) { return x + 1 }
	print f(1)
}
EOF

reject a-bare-either-side E3080 <<'EOF'
fn f(n: int) -> Either[int, str] {
	return Right("negative") if n < 0

	return Either.Left(n)
}

fn main() {
	print 1
}
EOF

# the FIFTH sentence of `c_eq_says`, and the one its own comment did not know it had: the
# helper said "three different sentences" while answering five, and the two it had not
# counted were the two with no code. A comment cannot count a function's branches; a gate
# that asks which codes nothing provokes can.
# AN UNNAMED FORM COMPARES BY ITS PARTS (#295), so what is refused is the PART that cannot be
# compared, and the sentence names it beside the form the reader wrote — a `list[N]` has no
# declaration to put a `derive` on, and `N` does. Each class of part keeps the code it has
# on its own: a declared type with no `Eq`, a carrier, an identity. The second case is three
# forms deep, which is the walk and not the first step of it.
reject equality-over-a-list-of-no-eq E4020 'on a list[N], which compares its N' <<'EOF'
struct N {
	pub n: int
}

fn main() {
	print [N(1)] == [N(1)]
}
EOF

reject equality-over-a-nested-part-of-no-eq E4020 'on a map[str, list[(int, N)]], which compares its N' <<'EOF'
struct N {
	pub n: int
}

fn main() {
	a := {"k": [(1, N(1))]}
	print a != a
}
EOF

reject equality-over-a-list-of-carriers E4038 'on a list[int?], which compares its int?' <<'EOF'
fn main() {
	a: list[int?] = [1, nil]
	print a == a
}
EOF

reject equality-over-a-tuple-of-channels E4034 'which compares its chan[int]' <<'EOF'
fn main() {
	a := (1, chan[int](1))
	print a == a
}
EOF

# THE BOUND IS THE SAME QUESTION, asked at the call: a `list[N]` meets `T: Eq` exactly when
# `N` does, and the case beside it in the corpus is the one that does.
reject a-list-of-no-eq-does-not-meet-the-bound E4010 '`list[N]` does not implement `Eq`' <<'EOF'
struct N {
	pub n: int
}

fn same[T: Eq](a: T, b: T) -> bool {
	return a == b
}

fn main() {
	print same([N(1)], [N(1)])
}
EOF

# and `T: Ord` asks what `<` asks: a tuple meets it when every part orders, and a `float` part
# does not (docs/core/specs.md), so the one beside it in the corpus is a tuple whose parts do.
reject a-tuple-with-a-float-does-not-meet-the-ord-bound E4010 '`(int, float)` does not implement `Ord`' <<'EOF'
fn least[T: Ord](a: T, b: T) -> T {
	return a if a < b
	return b
}

fn main() {
	print least((1, 2.5), (1, 0.5))
}
EOF

# A DERIVED `Eq` OVER A FIELD THAT IS A FORM asks the form, which asks its parts.
reject a-derived-eq-over-a-list-of-no-eq E4020 'on a list[N], which compares its N' <<'EOF'
struct N {
	pub n: int
}

#[derive(Eq)]
struct W {
	pub ns: list[N]
}

fn main() {
	print W([N(1)]) == W([N(1)])
}
EOF

# A METHOD A SPEC DOES NOT DECLARE HAS NO SLOT, so a call on a box is the finding every type
# gives for a method it lacks. `copy` is such a name: a box is copied by binding it, as every
# value is (docs/core/specs.md). Until this stood the compiler stopped with "index out of
# range" and no diagnostic, reading the arguments against a signature row that is not there.
reject a-method-a-spec-lacks-on-a-box E3131 'the method `copy` on a Sz' <<'EOF'
spec Sz {
	fn sz() -> int
}

struct P {
	pub x: int
}

impl Sz for P {
	fn sz() -> int {
		return this.x
	}
}

fn main() {
	e: Sz = P(1)
	g := e.copy()
	print g.sz()
}
EOF

# TWO BOXES ARE NEVER COMPARED BY VALUE (docs/core/specs.md): erasure removed the concrete type
# `Eq` needs. A box is a pointer in C, so before this `e == f` compared the two cells'
# ADDRESSES — two boxes holding an equal `P(1)` answered false and `!=` true, a wrong answer
# with nothing said. The two boxes here hold equal values, so the old answer was wrong rather
# than merely unasked.
reject eq-on-two-boxes E3155 '`==` on a Sz' <<'EOF'
spec Sz {
	fn sz() -> int
}

#[derive(Eq)]
struct P {
	pub x: int
}

impl Sz for P {
	fn sz() -> int {
		return this.x
	}
}

fn main() {
	e: Sz = P(1)
	f: Sz = P(1)
	print e == f
}
EOF

reject ne-on-two-boxes E3155 '`!=` on a Sz' <<'EOF'
spec Sz {
	fn sz() -> int
}

#[derive(Eq)]
struct P {
	pub x: int
}

impl Sz for P {
	fn sz() -> int {
		return this.x
	}
}

fn main() {
	e: Sz = P(1)
	f: Sz = P(1)
	print e != f
}
EOF

# and every spelling that compares a box as a part asks the same question: `in` compares with
# `==`, and a list's `==` compares its parts — each of which answered by address before.
reject in-over-a-list-of-boxes E3155 '`in` over a collection of Sz' <<'EOF'
spec Sz {
	fn sz() -> int
}

#[derive(Eq)]
struct P {
	pub x: int
}

impl Sz for P {
	fn sz() -> int {
		return this.x
	}
}

fn main() {
	e: Sz = P(1)
	f: Sz = P(1)
	print e in [f]
}
EOF

reject eq-on-two-lists-of-boxes E3155 'on a list[Sz], which compares its Sz' <<'EOF'
spec Sz {
	fn sz() -> int
}

#[derive(Eq)]
struct P {
	pub x: int
}

impl Sz for P {
	fn sz() -> int {
		return this.x
	}
}

fn main() {
	e: Sz = P(1)
	f: Sz = P(1)
	print [e] == [f]
}
EOF

# THE BOUND IS THE SAME QUESTION, asked at the call: a box does not meet `T: Eq`, or the
# generic body's `==` would be the address comparison above.
reject a-box-does-not-meet-the-eq-bound E4010 '`Sz` does not implement `Eq`' seed-gap <<'EOF'
spec Sz {
	fn sz() -> int
}

#[derive(Eq)]
struct P {
	pub x: int
}

impl Sz for P {
	fn sz() -> int {
		return this.x
	}
}

fn same[T: Eq](a: T, b: T) -> bool {
	return a == b
}

fn main() {
	e: Sz = P(1)
	print same(e, e)
}
EOF

# A DERIVED `Encode` ON A GENERIC TYPE is `impl[T: Encode]`, and a `rune` is the built-in with no
# row and so no impl of the spec, so `Bx[rune]` has no `encode` and the call asking for one is
# the finding — at the call, not inside the `<derive>` file the reader never wrote
# (docs/core/derive.md).
reject a-derived-encode-at-a-built-in-argument E4010 '`rune` does not implement `Encode`, which `Bx[T]`' at=12:2 <<'EOF'
import "codec"

#[derive(Encode)]
struct Bx[T] {
	pub v: T
}

fn main() {
	mut o := codec.Encoder()
	b: Bx[rune] = Bx('a')
	print b.v
	b.encode(o)
}
EOF

reject a-derived-encode-on-an-enum-at-a-built-in-argument E4010 '`rune` does not implement `Encode`, which `M[T]`' at=12:2 <<'EOF'
import "codec"

#[derive(Encode)]
enum M[T] {
	A(T)
	B(M[T])
}

fn main() {
	mut o := codec.Encoder()
	m: M[rune] = M.B(M.A('a'))
	m.encode(o)
}
EOF

# and a DERIVED PARENT asks it of its field: `Bx[rune]` has no `Encode` to delegate to, so the
# field is refused at the parent's declaration (E4124, as a field of a type with no `Encode`
# is), not as E4010 inside the body the derive generated.
reject a-derived-encode-over-a-field-at-a-built-in-argument E4124 'the field `b` is a `Bx[rune]`, and `rune` has no `Encode`' at=9:1 <<'EOF'
import "codec"

#[derive(Encode)]
struct Bx[T] {
	pub v: T
}

#[derive(Encode)]
struct W {
	pub b: Bx[rune]
}

fn main() {
	mut o := codec.Encoder()
	W(Bx('a')).encode(o)
}
EOF

reject a-derived-encode-from-a-module-at-a-built-in-argument E4010 '`rune` does not implement `Encode`, which `Bx[T]`' at=7:2 <<'EOF'
import "./lib/ge"
import "codec"

fn main() {
	mut o := codec.Encoder()
	b := ge.Bx('a')
	b.encode(o)
}
--- lib/ge.zg
import "codec"

#[derive(Encode)]
pub struct Bx[T] {
	pub v: T
}

pub fn unused() -> int {
	o := codec.Encoder()
	return o.bytes.len()
}
EOF

# AN `Eq` OR `Ord` TEMPLATE IMPL IS BOUNDED THE SAME WAY: `impl[T: Eq] Eq for Bx[T]` is no impl
# for `Bx[N]` while `N` has no `Eq`, so the `==` asking for one is refused at the use, for the
# bound. A body that never compares a `T` answered it, and one that does was refused inside it.
reject an-eq-template-impl-at-an-argument-without-eq E4010 '`N` does not implement `Eq`, which `Bx[T]`' at=20:2 <<'EOF'
struct N {
	pub n: int
}

struct Bx[T] {
	pub v: T
}

impl[T: Eq] Eq for Bx[T] {
	fn eq(o: Bx[T]) -> bool {
		return true
	}

	fn ne(o: Bx[T]) -> bool {
		return false
	}
}

fn main() {
	print Bx(N(1)) == Bx(N(2))
}
EOF

# and a form meets the bound by its parts, so `Bx[list[N]]` misses it for the `N`
reject an-eq-template-impl-at-a-list-without-eq E4010 '`list[N]` does not implement `Eq`, which `Bx[T]`' at=20:2 <<'EOF'
struct N {
	pub n: int
}

struct Bx[T] {
	pub v: T
}

impl[T: Eq] Eq for Bx[T] {
	fn eq(o: Bx[T]) -> bool {
		return this.v == o.v
	}

	fn ne(o: Bx[T]) -> bool {
		return this.v != o.v
	}
}

fn main() {
	print Bx([N(1)]) != Bx([N(1)])
}
EOF

# `Ord` asks what `<` asks, and a `float` does not order
reject an-ord-template-impl-at-a-float E4010 '`float` does not implement `Ord`, which `Bx[T]`' at=18:2 <<'EOF'
#[derive(Eq)]
struct Bx[T] {
	pub v: T
}

impl[T: Ord] Ord for Bx[T] {
	fn less(o: Bx[T]) -> bool {
		return this.v < o.v
	}
}

fn main() {
	a := Bx(1)
	b := Bx(2)
	print a < b
	c := Bx(1.5)
	d := Bx(2.5)
	print c < d
}
EOF

# A DERIVED `Eq` ON A GENERIC TYPE IS THAT BOUNDED IMPL: `#[derive(Eq)] struct Bx[T]` writes
# `impl[T: Eq] Eq for Bx[T]`, so `Bx[Bx[P]]` misses it for the `P` one level down and the `==`
# is refused where it is written. Unbounded, the impl was built at `Bx[P]` and its `==` on a
# `P` refused as E4020 inside the derived source, drawn at the decorator on line 5.
reject a-derived-eq-at-a-nested-argument-without-eq E4010 '`Bx[P]` does not implement `Eq`, which `Bx[T]`' at=11:2 <<'EOF'
struct P {
	pub x: int
}

#[derive(Eq)]
struct Bx[T] {
	pub v: T
}

fn main() {
	print Bx(Bx(P(1))) == Bx(Bx(P(1)))
}
EOF

# A SPEC'S PROVIDED METHOD COMES WITH THE IMPL, so a template impl whose bound is missed seats
# no default either: `greet` on `Bx[N]` is refused for the bound, as `name` is. With an `Eq`
# or `Ord` bound the instance was built and the default answered (#519).
reject a-provided-method-of-an-eq-bounded-template-impl E4010 '`N` does not implement `Eq`, which `Bx[T]`' at=25:2 <<'EOF'
spec Named {
	fn name() -> str

	fn greet() -> str {
		return "hi " + this.name()
	}
}

struct N {
	pub n: int
}

struct Bx[T] {
	pub v: T
}

impl[T: Eq] Named for Bx[T] {
	fn name() -> str {
		return "x"
	}
}

fn main() {
	print Bx(1).greet()
	print Bx(N(1)).greet()
}
EOF

# and a generic bound asks the same impl, so `Bx[float]` is no `Named` for `hail`
reject a-provided-method-through-a-bound-at-an-unmet-ord E4010 '`Bx[float]` does not implement `Named`, which `hail`' at=25:2 <<'EOF'
spec Named {
	fn name() -> str

	fn greet() -> str {
		return "hi " + this.name()
	}
}

struct Bx[T] {
	pub v: T
}

impl[T: Ord] Named for Bx[T] {
	fn name() -> str {
		return "x"
	}
}

fn hail[U: Named](u: U) -> str {
	return u.greet()
}

fn main() {
	print hail(Bx(1))
	print hail(Bx(1.5))
}
EOF

# and a spec position is no way around it
reject a-provided-method-through-a-spec-box-at-an-unmet-ord E4010 '`float` does not implement `Ord`, which `Bx[T]`' at=22:2 <<'EOF'
spec Named {
	fn name() -> str

	fn greet() -> str {
		return "hi " + this.name()
	}
}

struct Bx[T] {
	pub v: T
}

impl[T: Ord] Named for Bx[T] {
	fn name() -> str {
		return "x"
	}
}

fn main() {
	a: Named = Bx(1)
	print a.greet()
	b: Named = Bx(1.5)
	print b.greet()
}
EOF

# AN INHERENT `impl[T: X]` KEEPS ITS BOUND: `impl[T: Show] Box[T]` is no impl for `Box[N]` while
# `N` has no `Show`, so its methods are not there and a use is refused for the bound, even one
# whose body never asks for it. The bound was dropped, `get` was built at `Box[N]` and refused
# inside the impl as E3131, and `Box.make(N(1))` was accepted (#519).
reject an-inherent-template-impl-at-an-argument-without-its-bound E4010 '`N` does not implement `Show`, which `Box[T]`' at=35:2 <<'EOF'
spec Show {
	fn show() -> str
}

struct P {
	pub v: int
}

impl Show for P {
	fn show() -> str {
		return "p"
	}
}

struct N {
	pub v: int
}

struct Box[T] {
	pub x: T
}

impl[T: Show] Box[T] {
	fn get() -> str {
		return this.x.show()
	}

	fn size() -> int {
		return this.x.v
	}
}

fn main() {
	print Box(P(1)).get()
	print Box(N(1)).size()
}
EOF

# and an associated fn of it is reached through the type, which solves the same `Box[N]`
reject an-inherent-template-impl-assoc-fn-at-an-argument-without-its-bound E4010 '`N` does not implement `Show`, which `Box[T]`' at=20:2 <<'EOF'
spec Show {
	fn show() -> str
}

struct N {
	pub v: int
}

struct Box[T] {
	pub x: T
}

impl[T: Show] Box[T] {
	fn make(x: T) -> Box[T] {
		return Box(x)
	}
}

fn main() {
	b := Box.make(N(1))
	print b.x.v
}
EOF

# THE TWO SIDES ARE ONE TYPE. A literal is typed by its own elements and not by the operand
# beside it, so a `list[byte]` and `[1, 2]` are two kinds of value, and an empty literal has
# nothing to be typed by at all.
reject equality-with-a-literal-of-another-element E3046 'cannot compare list[byte] and list[int]' <<'EOF'
fn main() {
	bs: list[byte] = [1, 2]
	print bs == [1, 2]
}
EOF

reject equality-with-an-empty-literal E3034 'the empty list' <<'EOF'
fn main() {
	xs := [1]
	print xs == []
}
EOF

# AND AN ORDERING IS NOT AN EQUALITY. A list, a map and a set have none, whatever they hold;
# a tuple and an array order by their parts, and one with a part that does not is refused for
# that part — a `float`, whose NaN breaks a total order, and a declared type with an `Eq` and
# no `Ord`, which is the pair a reader is most likely to think is enough. The part is named
# depth first, so a nested one is found inside the tuple holding it.
reject ordering-over-two-lists E3044 'these are list[int] and list[int]' <<'EOF'
fn main() {
	print [1] < [2]
}
EOF

reject ordering-over-a-tuple-with-a-float E3044 'orders two (int, float) part by part, and a float has no `Ord`' <<'EOF'
fn main() {
	print (1, 2.5) < (1, 3.5)
}
EOF

reject ordering-over-a-tuple-of-eq-only E3044 'and a P has no `Ord`' <<'EOF'
#[derive(Eq)]
struct P {
	pub x: int
}

fn main() {
	print (1, P(1)) >= (1, P(2))
}
EOF

reject ordering-over-a-nested-part-of-no-order E3044 'and a bool has no `Ord`' <<'EOF'
fn main() {
	a: [(int, bool); 2] = [(1, true), (2, false)]
	print a < a
}
EOF

reject equality-on-a-carrier E4038 <<'EOF'
fn main() {
	a: Either[int, str] = Either.Left(1)
	b: Either[int, str] = Either.Left(2)
	if a == b {
		print 1
	}
}
EOF

# A DERIVED `Eq` OVER A CARRIER FIELD is refused for that field, and the finding sits at the
# decorator in the reader's file. The comparison it names is in the impl `#[derive(Eq)]` wrote,
# which is walked at `<derive:FILE>`: a place there is a line of text nobody has, so the driver
# draws it at the decorator, as the language server does. The field is a `Node?`, so the impl
# reaches its own type through the carrier.
reject derived-eq-over-a-carrier-field E3039 'a Node? may hold no value' at=1:1 seed-gap <<'EOF'
#[derive(Eq)]
struct Node {
	pub v: int
	pub next: Node?
}

fn main() {
	a := Node(1, nil)
	print a == a
}
EOF

# --- a diverge on a `??`'s right takes no postfix guard ---------------------------------
#
# GRAMMAR#coalesce-rhs takes the bare DIVERGE, and GRAMMAR#raise-stmt is where the postfix
# `if` guard lives: "'p ?? raise Err' takes no trailing 'if': the guard would read as the
# coalesce's, not the raise's."
#
# The parser read it anyway, and what came out was UNDEFINED BEHAVIOUR FROM SAFE CODE —
# the only such case the audit that found this turned up. The emitter lowers a `??` whose
# right side diverges on the assumption that the diverge is unconditional, so it writes no
# `else` for the temp the coalesce answers with: `q := p ?? raise ValueError("x") if false`
# compiled clean and printed whatever the stack happened to hold. Every one of the five
# shapes below did.
#
# Five cases and not one, because the guard is folded in at three different places —
# parse_jump_guard for `break`/`continue`/`raise`, and two branches of parse_return for a
# `return` with a value and one without — and a rule written against only the first would
# have left the other two silently compiling.

for kw in break continue; do
	reject "a-coalesce-${kw}-with-a-guard" E2044 "a \`??\` right-hand \`${kw}\` takes no trailing \`if\`" <<EOF
fn main() {
	mut total := 0
	for i in 0..3 {
		p: int? = nil
		v := p ?? ${kw} if false
		total = total + v
	}
	print total
}
EOF
done

reject a-coalesce-raise-with-a-guard E2044 'a `??` right-hand `raise` takes no trailing `if`' <<'EOF'
fn get() -> int? {
	return nil
}

fn main() {
	p := get()
	q := p ?? raise ValueError("x") if false
	print q
}
EOF

reject a-coalesce-return-with-a-guard E2044 'a `??` right-hand `return` takes no trailing `if`' <<'EOF'
fn f() -> int {
	p: int? = nil
	q := p ?? return 7 if false
	return q
}

fn main() {
	print f()
}
EOF

# the same rule reached through parse_return's OTHER branch: a bare `return` under a guard
# is desugared into `if c { return }`, so it comes back as an `if` statement where the one
# above comes back as a conditional return. Both are the guard, and neither is the form.
reject a-coalesce-bare-return-with-a-guard E2044 'a `??` right-hand `return` takes no trailing `if`' <<'EOF'
fn f() {
	p: int? = nil
	q := p ?? return if false
	print q
}

fn main() {
	f()
}
EOF

# --- a compile-time position takes a CONST-EXPR, and only a const-expr -------------------
#
# GRAMMAR group 7: a const-expr is an ordinary expression "RESTRICTED to what the compiler
# folds with no evaluation engine: literals, other const-foldable names, an enum's
# discriminant, and the arithmetic / bitwise / comparison / logical operators. There are NO
# function calls and no runtime values". The two positions below are the ones it names by
# hand — an enum discriminant and a fill count — and each is rejected two ways, because the
# two failures are different: a name whose binding is not constant, and a call, which no
# binding can make constant.
#
# A MATCH ARM'S RANGE BOUND is the third position, and it fails the same two ways. Its call
# form is turned away one step earlier than the other two: `range-bound ::= '-'? literal |
# identifier` derives no call at all, so `f()..300` is not a range arm and never reaches a
# fold — which is why that one is a parse rejection and its siblings are not.
#
# The fill count's runtime form is the one worth having a case for: the SEED used to accept
# it. It lowers `[v; N]` to a loop bounded by N, so `[0; n]` for an n read at run time built
# a list of whatever n happened to be — a form the language does not have, compiled in
# silence, and one the shipping compiler always refused.

reject a-discriminant-that-names-a-non-constant E4039 'the discriminant of `E.A`' <<'EOF'
fn size() -> int {
	return 3
}

n := size()

enum E {
	A = n
	B
}

fn main() {
	print int(E.A)
}
EOF

reject a-discriminant-that-calls E4039 'the discriminant of `E.B`' <<'EOF'
fn size() -> int {
	return 3
}

enum E {
	A
	B = size()
}

fn main() {
	print int(E.B)
}
EOF

reject a-fill-count-read-at-run-time E4040 <<'EOF'
fn size() -> int {
	return 3
}

fn main() {
	n := size()
	xs := [0; n]
	print xs.len()
}
EOF

reject a-fill-count-that-calls E4040 <<'EOF'
fn size() -> int {
	return 3
}

fn main() {
	xs := [0; size()]
	print xs.len()
}
EOF

# A COUNT IS A COUNT. The parser read one integer token here, so `-1` was refused as "not an
# integer literal" and the case never reached a rule; the fold reaches it, and a negative
# count that quietly built the empty list is not what `[0; -1]` asks for.
reject a-negative-fill-count E4041 <<'EOF'
fn main() {
	xs := [0; -1]
	print xs.len()
}
EOF

reject a-range-bound-read-at-run-time E4042 '`lo`' <<'EOF'
fn size() -> int {
	return 3
}

fn main() {
	lo := size()
	n := 5
	print match n {
		lo..10 => "in"
		_      => "out"
	}
}
EOF

# --- the forms GRAMMAR does not derive --------------------------------------------------
#
# A production is a contract about what the language HAS, and a parser that reads past it
# is one that silently invents. The three below are each a form `GRAMMAR` states in so many
# words is not there, and each one compiled and ran.
#
# GRAMMAR#tuple-lit is `'(' expr ',' expr ( ',' expr )* ')'` — two or more elements, with
# the prose beside it saying that "a single `( expr )` is just grouping". So `(1, )` is not
# a tuple; it built one, of arity one, whose `.0` read back the element.
reject a-one-tuple E2045 <<'EOF'
fn main() {
	x := (1, )
	print x.0
}
EOF

# NO comma-separated list in GRAMMAR derives a trailing comma — not `tuple-lit`, not
# `list-lit`, not `map-lit`, not `arg-list` — and all four read one silently. `zerg fmt`
# already removed them, which is the tell: the toolchain knew the form was not canonical
# and the parser was the one place that did not.
#
# Four cases and not one, because the four are four separate loops: the tuple's is the
# comma loop in parse_primary, the list's is that primary's `[` branch, the map's is
# parse_map_lit, and the argument list's is parse_call_args. A rule written against one of
# them leaves the other three accepting.
reject a-trailing-comma-in-a-tuple E2046 'the closing `)` of a tuple literal' <<'EOF'
fn main() {
	t := (1, 2,)
	print t.0
}
EOF

reject a-trailing-comma-in-a-list E2046 'the closing `]` of a list literal' <<'EOF'
fn main() {
	xs := [1, 2, ]
	print xs.len()
}
EOF

reject a-trailing-comma-in-a-map E2046 'the closing `}` of a map literal' <<'EOF'
fn main() {
	m := {"a": 1,}
	print m.len()
}
EOF

reject a-trailing-comma-in-an-argument-list E2046 'the closing `)` of an argument list' <<'EOF'
fn add(a: int, b: int) -> int {
	return a + b
}

fn main() {
	print add(1, 2,)
}
EOF

# THE THREE LIST READERS THAT WERE STILL SPELLING THE RULE THEIR OWN WAY. Twelve readers
# were brought to "the comma is required between elements and absent before the closer" and
# these three were not, which is the N+1 that a rule stated per site always has: a spec's
# own type parameters, a function's, and a call's type arguments.
#
# The spec's list was the SILENT one — `spec Ix[K V]` read as two parameters and said
# nothing, so a correct `impl Ix[int]` was then told the spec is "parameterized by K, V"
# about a list nobody wrote. The other two were not silent, but the `]` below the loop was
# what complained, so a missing separator was reported as a missing bracket.
reject a-spec-type-parameter-list-without-a-comma E2004 'expected `,`' <<'EOF'
spec Ix[K V] {
	fn at(k: K) -> int
}

struct A {
	pub v: int
}

impl Ix[int, int] for A {
	fn at(k: int) -> int {
		return k
	}
}

fn main() {
	print(A(1).at(2))
}
EOF

reject a-trailing-comma-in-a-spec-type-parameter-list E2046 "the closing \`]\` of a spec's type parameter list" <<'EOF'
spec Ix[K,] {
	fn at(k: K) -> int
}

struct A {
	pub v: int
}

impl Ix[int] for A {
	fn at(k: int) -> int {
		return k
	}
}

fn main() {
	print(A(1).at(2))
}
EOF

reject a-type-parameter-list-without-a-comma E2004 'expected `,`' <<'EOF'
fn f[T U](a: T, b: U) -> int {
	return 1
}

fn main() {
	print(f(1, 2))
}
EOF

reject a-trailing-comma-in-a-type-parameter-list E2046 'the closing `]` of a type parameter list' <<'EOF'
fn f[T,](a: T) -> int {
	return 1
}

fn main() {
	print(f(1))
}
EOF

# The type ARGUMENT list, which is reached only through a built-in type's own arguments:
# a program's own `f[int, str](…)` is refused as a form before the list is read (E2035), so
# `map[K, V]` is where this loop still runs.
reject a-trailing-comma-in-a-type-argument-list E2046 'the closing `]` of a type argument list' <<'EOF'
fn main() {
	m := map[str, int,]()
	print m.len()
}
EOF

# GRAMMAR, group 7: "ANY '{'-opening expression — a block OR a map literal — at the start
# of an if/for/with/match head must be parenthesized", which follows from `{` being the
# block opener. The `if` head read the brace as a map literal and ran the program; the
# `for` head read it as the loop's BODY and reported a misparse from inside it — "a binding
# needs a name, and `"a"` is not one", about a key nobody wrote as a binding.
#
# Both say the same thing now, because it is the same rule: a head that begins with `{`
# needs parentheses. The `for` case is the one with something to decide, since `for { … }`
# with no head IS the infinite loop — what separates them is whether the brace is CONTINUED
# as an expression, which is the only reading under which it was a head at all.
reject a-brace-opening-if-head E2047 'the start of an `if` head' <<'EOF'
fn main() {
	if {"a": 1}.len() == 1 {
		print "yes"
	}
}
EOF

# THE INNERMOST BINDING ANSWERS, and it answers even when the answer is "not a constant".
# A module binding named `lo` is a perfectly good bound everywhere else in the program; here a
# local of the same name shadows it, and a fold that reached past the shadow to the module
# would compile this arm against a number the reader cannot see on any line in scope.
reject a-range-bound-shadowed-by-a-local E4042 '`lo`' <<'EOF'
fn size() -> int {
	return 3
}

lo := 1

fn main() {
	lo := size()
	n := 5
	print match n {
		lo..10 => "in"
		_      => "out"
	}
}
EOF

# A CALL IS NOT A BOUND, and it is refused by the parser rather than by the fold: the arm head
# `f()` is read as an ordinary pattern, and the `..` after it is then a token no arm can hold.
# The other two positions parse their const-expr and reject it on its value; this one has no
# const-expr to parse.
reject a-range-bound-that-calls E2004 'found `..`' <<'EOF'
fn lo() -> int {
	return 3
}

fn main() {
	n := 5
	print match n {
		lo()..10 => "in"
		_        => "out"
	}
}
EOF

reject a-brace-opening-for-head E2047 'the start of a `for` head' <<'EOF'
fn main() {
	for {"a": 1}.len() == 1 {
		break
	}
}
EOF

# --- a block is an expression, and what is left over -------------------------------------
#
# A `{ … }` where an expression is wanted is a BLOCK (GRAMMAR, group 2, and `block` is in
# `primary`), and only a `:` makes it a map instead. Settling that in the parser leaves one
# ill-formed program behind that used to be reported as something else.
#
# THE MAP ENTRY WITHOUT A `:`. It used to be where the block/map ambiguity was
# reported — `a block used as an expression`, which is what a match arm's block body got —
# and with that ambiguity gone what reaches it is a genuine map literal missing a value.
reject a-map-entry-with-no-colon E2065 'a map entry is `key: value`' at=2:30 <<'EOF'
fn main() {
	m: map[str, int] = {"a": 1, "b"}
	print m.len()
}
EOF

# --- a binding belongs to the construct that made it -------------------------------------
#
# docs/code/control-flow.md gives the if-let binding one scope: "`x` is not in scope in the
# `else`, nor after the `if`". Only the second half was enforced, and the first half's failure
# was worse than an ordinary miss — the name resolved to a C local declared inside the `if`
# body, so `else { print x }` escaped to cc as `use of undeclared identifier 'zg_x'`, an error
# against generated code nobody wrote, wearing the `.zg` filename the `#line` directives give
# it. Assertions 4 and 5 are what these cases are here for.
#
# A `select` arm's receive binding is the same rule at the other binding site, and it was the
# one construct that opened no scope at all: the name stayed live in every LATER arm and after
# the whole `select`. The later arm is the case worth having twice over, because it was not an
# escape but a silent ACCEPT — it compiled, and read the slot another arm's receive would fill.

reject an-if-let-bind-in-the-else E3069 'undefined name `x`' at=9:3 <<'EOF'
fn find() -> int? {
	return nil
}

fn main() {
	if x := find() {
		print x
	} else {
		print x
	}
}
EOF

# the `else if` HEAD, which is a distinct place rather than a distinct rule: a chain is a
# nested if STATEMENT in the else BODY, so the one removal covers it — and the head is where
# the place assertion has teeth, since that statement is built outside parse_block.
reject an-if-let-bind-in-an-else-if-head E3069 'undefined name `x`' at=8:9 <<'EOF'
fn a() -> int? {
	return 1
}

fn main() {
	if x := a() {
		print x
	} else if x > 0 {
		print 2
	} else {
		print 3
	}
}
EOF

# and the far end of a chain — past a second if-let, whose own binding must not be what puts
# the first one back within reach
reject an-if-let-bind-in-the-final-else-of-a-chain E3069 'undefined name `x`' at=15:3 <<'EOF'
fn a() -> int? {
	return 1
}

fn b() -> int? {
	return 2
}

fn main() {
	if x := a() {
		print x
	} else if y := b() {
		print y
	} else {
		print x
	}
}
EOF

# the same name bound again INSIDE the outer else. Both bindings are out of scope at the read,
# and the inner one is what makes this more than a repeat: it took a C name of its own
# (`zg_x__1`) precisely because the outer one was still in the environment, so a fix that only
# hid the outer name would leave this reading the inner one.
reject an-if-let-bind-shadowed-in-a-nested-else E3069 'undefined name `x`' at=16:4 <<'EOF'
fn a() -> int? {
	return 1
}

fn b() -> int? {
	return 2
}

fn main() {
	if x := a() {
		print x
	} else {
		if x := b() {
			print x
		} else {
			print x
		}
	}
}
EOF

reject a-select-arm-bind-after-the-select E3069 'undefined name `v`' at=12:2 <<'EOF'
fn feed(ch: chan[int]) {
	ch <- 1
	close(ch)
}

fn main() {
	ch := chan[int]()
	spawn feed(ch)
	for select {
		v := <-ch => print v
	}
	print v
}
EOF

reject a-select-arm-bind-in-a-later-arm E3069 'undefined name `v`' at=13:15 <<'EOF'
fn feed(ch: chan[int]) {
	ch <- 1
	close(ch)
}

fn main() {
	a := chan[int]()
	b := chan[int]()
	spawn feed(a)
	spawn feed(b)
	for select {
		v := <-a => print v
		w := <-b => print v
	}
}
EOF

# --- `del` revokes a NAME, and it has to have one to revoke ------------------------------
#
# GRAMMAR#del-stmt is `'del' identifier`, and docs/core/memory.md says what the statement
# means: it revokes THAT NAME's access to its storage. Both halves of that sentence are a
# rule, and neither was checked.
#
# The name half: `del` looked the name up, and where nothing answered it revoked nothing and
# said nothing — so `del totally_undefined` compiled and ran. The same spelling one line
# further down, in a `print`, is `E3069`; the difference was that the read path asks and the
# `del` path did not. A function name is the same finding with a different reason: `g` names
# something, and what it names has no storage a name can be revoked from.
#
# The storage half is the `mut &` parameter, which is the one binding whose reads never went
# past the liveness check — a mutable reference is a pointer and is dereferenced on use, and
# that dereference returned BEFORE the check every other read funnels through. So `del x` on
# one revoked nothing observable: the parameter carried on reading and, worse, carried on
# WRITING THROUGH to the caller's variable.
#
# The two `used after del` findings are here for a second reason as well. Both are rules the
# compiler genuinely CHECKS, and both reported with neither a code nor a place — two of the
# code-less sites docs/conformance.md counts — so nothing could pin either, and a case
# asserting the sentence alone would have gone green against a message that says where
# nothing.

reject a-del-of-an-undefined-name E3103 <<'EOF'
fn main() {
	del totally_undefined
	print "unreached"
}
EOF

reject a-del-of-a-function-name E3104 <<'EOF'
fn g() {
	print "g"
}

fn main() {
	del g
}
EOF

reject a-read-after-del E3105 '`x` is used after del' <<'EOF'
fn main() {
	x := 1
	del x
	print x
}
EOF

reject a-write-after-del E3105 '`x` is used after del' <<'EOF'
fn main() {
	mut x := 1
	del x
	x = 9
	print "unreached"
}
EOF

reject a-read-after-del-on-a-mutable-reference E3105 '`x` is used after del' <<'EOF'
fn f(mut &x: int) -> int {
	del x
	return x
}

fn main() {
	mut a := 1
	print f(a)
}
EOF

reject a-write-after-del-on-a-mutable-reference E3105 '`x` is used after del' <<'EOF'
fn f(mut &x: int) {
	del x
	x = 9
}

fn main() {
	mut a := 1
	f(a)
	print a
}
EOF

reject a-read-after-del-on-some-paths E3106 'used after del on some paths' <<'EOF'
fn main() {
	x := 1
	if x == 1 {
		del x
	}
	print x
}
EOF

# A LOOP'S NEXT ITERATION IS A LATER PATH (#472). The liveness walk sees a body once, so a `del`
# of a name declared outside the loop revoked it for the second round with nothing said — and
# once `del` paid its release there, the second round read freed storage. The scalar case is
# here because the rule is about the name, not about what it owns.
reject a-del-in-a-loop-of-an-outer-name E3168 'the next iteration would use `x` after del' seed-gap <<'EOF'
fn main() {
	x := 1
	mut i := 0
	for i < 2 {
		del x
		i = i + 1
	}
	print i
}
EOF

# A `break` leaves the INNERMOST loop only. A `del` of a name the enclosing loop goes round with,
# followed by a `break` out of an inner loop, freed it for the outer loop's next round: a `Ref`
# read there was a use after free, a list an IndexError. `return` leaves them all and stays.
reject a-del-and-break-in-an-inner-loop E3168 'the next iteration would use `xs` after del' <<'EOF'
fn main() {
	xs := [10, 20, 30]
	for i in 0..3 {
		print xs[1]
		for j in 0..2 {
			del xs
			break
		}
	}
}
EOF

# and a `break` right after it does NOT excuse the name the loop is WALKING: the loop reads
# its operand on the way out too. Which of the two rules answers is the point of the pair —
# this one is E3169, the one above E3168, and each would fail if the other were picked.
reject a-del-of-the-walked-channel E3169 'inside the `for … in` that walks `ch`' <<'EOF'
fn main() {
	ch := chan[int](2)
	ch <- 1
	for v in ch {
		print v
		del ch
		break
	}
}
EOF

# TWO ELEMENTS OF ONE LIST are told apart by their indexes (#474): distinct literals build with
# no check and two literals or immutable names are compared at run time, so what is left for
# E3025 is the pair no comparison can decide. Equal literals are the aliasing itself; a MUTABLE
# index is the pair the guard would have to evaluate twice. Each case is the one its neighbour
# in the corpus is not — `two(xs[0], xs[1])` there builds.
reject two-mut-refs-to-one-literal-index E3025 '`xs` is given to two `mut &` parameters' <<'EOF'
fn two(mut &a: int, mut &b: int) {
	a = a + 1
	b = b + 1
}

fn main() {
	mut xs := [1, 2]
	two(xs[1], xs[1])
	print xs
}
EOF

# Two literals are one element when their VALUES agree, whatever they are spelled as: the
# lexemes `0x1` and `1` differ, and comparing those built this call with both writes on xs[1].
reject two-mut-refs-to-one-index-spelled-twice E3025 '`xs` is given to two `mut &` parameters' <<'EOF'
fn two(mut &a: int, mut &b: int) {
	a = a + 1
	b = b + 1
}

fn main() {
	mut xs := [1, 2]
	two(xs[0x1], xs[1])
	print xs
}
EOF

# A `mut fn`'s RECEIVER IS A `mut &` (#477). The rule was asked of the written arguments only,
# so a receiver handed back to the method as its own argument was two borrows of one value and
# both writes landed on it.
reject a-mut-fn-receiver-given-as-its-argument E3025 '`p` is given to two `mut &` parameters' <<'EOF'
struct P {
	pub n: int
}

impl P {
	mut fn take(mut &o: P) {
		this.n = this.n + 1
		o.n = o.n - 1
	}
}

fn main() {
	mut p := P(0)
	p.take(p)
	print p.n
}
EOF

reject two-mut-refs-by-a-mutable-index E3025 '`xs` is given to two `mut &` parameters' <<'EOF'
fn two(mut &a: int, mut &b: int) {
	a = a + 1
	b = b + 1
}

fn main() {
	mut xs := [1, 2]
	mut i := 0
	two(xs[i], xs[1])
	print xs
}
EOF

# --- the parser's channel: the rules that used to raise with no code ------------------
#
# Every one of these was refused before this list existed, and every one said only a
# sentence: no code, so no case here could pin it, and no place, so the reader was told what
# and never where. They are the rules that fell out of the split docs/conformance.md names —
# a refusal carried a code only where its author had written one into the string — and they
# are cases now because the parser reports through one channel that carries both.

reject a-function-name-that-is-not-a-name E2054 'a function needs a name' <<'EOF'
fn 1() {
	print "a"
}
EOF

reject a-binding-name-that-is-not-a-name E2054 'a binding needs a name' <<'EOF'
fn main() {
	5 := 1
	print 5
}
EOF

reject a-receive-arrow-on-something-that-is-not-a-channel E2055 <<'EOF'
fn f(c: <-int) {
	print "a"
}

fn main() {
	f(1)
}
EOF

reject mut-before-something-that-is-not-a-method E2056 <<'EOF'
struct S {
	pub a: int
}

impl S {
	mut a := 1
}

fn main() {
	print S(1).a
}
EOF

reject is-against-something-that-is-not-a-type E2057 <<'EOF'
fn main() {
	e := Err("x")
	if e is 3 {
		print "y"
	}
}
EOF

reject an-f-string-whose-literal-text-is-malformed E2058 <<'EOF'
fn main() {
	print f"\q"
}
EOF

reject an-f-string-hole-holding-two-expressions E2059 <<'EOF'
fn main() {
	print f"{1 2}"
}
EOF

# A DECLARED TYPE'S NAME BEGINS WITH AN UPPER-CASE LETTER (GRAMMAR#type-ident). The case of
# that letter is how the language separates its two namespaces, and two of the three readers
# are in the PARSER — `cli.Opt` the module qualifier against `It.Item` the associated-type
# projection, and a bound naming a spec against one naming a concrete type — where nothing
# is resolved and there is no table to consult. So a lower-case type name cannot be made to
# work by teaching the constructor alone: it would be legal in one position and misread in
# three.


# --- the emitter's own rules, one case per code -------------------------------------------
#
# Every refusal emit.zg makes reports through c_diag now, which takes the code as an argument
# and reads the place off the walk, so each of these asserts the rule's IDENTITY rather than
# its wording. Half of them had no code at all before that change and were pinned, where they
# were pinned at all, by a sentence.

reject a-bare-value-that-is-neither-side-of-an-either E4053 <<'EOF'
fn g(r: Either[int, str]) -> int {
	return 1
}

fn main() {
	print g(true)
}
EOF

reject an-optional-chain-reading-a-field-that-is-not-there E4054 <<'EOF'
struct P {
	pub v: int
}

fn main() {
	p: P? = P(1)
	print p?.zz
}
EOF

# THE OPTIONAL CHAIN'S CALL (#439) asks what `.` would ask of the payload, and one thing more:
# the receiver is the payload COPIED out of the operand, a value rather than a place, so a method
# that writes through its receiver is refused exactly as it is on `p!` — for the built-in
# `append` and for a declared `mut fn`. Without it the write would land on the copy.
reject an-optional-method-call-on-a-non-optional E4005 'and int is not one' <<'EOF'
fn main() {
	n := 3
	print n?.display()
}
EOF

reject an-optional-method-call-to-a-method-that-is-not-there E3131 'the method `zz` on a P' <<'EOF'
struct P {
	pub v: int
}

fn main() {
	p: P? = P(1)
	print p?.zz(2)
}
EOF

reject an-optional-method-call-that-appends E4081 '`an unwrapped payload` is a value rather than a place — it is a copy of the payload' <<'EOF'
fn main() {
	mut xs: list[int]? = [1]
	xs?.append(2)
	print xs!.len()
}
EOF

reject an-optional-method-call-to-a-mut-fn E3022 'borrows an unwrapped payload, which is a value rather than a place — it is a copy of the payload' <<'EOF'
struct P {
	pub v: int
}

impl P {
	mut fn bump() {
		this.v = this.v + 1
	}
}

fn main() {
	mut p: P? = P(1)
	p?.bump()
	print p!.v
}
EOF

reject an-optional-method-call-answering-nothing-bound E3086 <<'EOF'
struct P {
	pub v: int
}

impl P {
	fn show() {
		print this.v
	}
}

fn main() {
	p: P? = P(1)
	x := p?.show()
}
EOF

# `if v := e` BINDS THE LEFT OF A CARRIER, and an enum is not one. It arrived from
# `refuse-check.sh` with #74: the rule was an `E9xxx` wearing a `NotImplemented:` prefix, and
# a head the language does not give this form is not a form waiting to be built.
reject if-let-over-an-enum E3117 <<'EOF'
enum E {
	A(int)
	B
}

fn main() {
	e := A(5)
	if v := e {
		print 1
	}
	print 2
}
EOF

reject unwrap-a-value-that-carries-nothing E3120 <<'EOF'
fn f() -> int? {
	x := 1
	return x?
}

fn main() {
	print f() ?? 0
}
EOF

reject propagate-a-right-the-enclosing-function-does-not-answer E4055 <<'EOF'
fn g() -> int? {
	return nil
}

fn f() -> Result[int] {
	v := g()?
	return Left(v)
}

fn main() {
	print 1
}
EOF

# TWO `pub` FILES OF ONE MODULE ARE ONE MODULE (#87). The `pub` test used to be asked before
# the same-module test, so this program was told "two modules both define `work`" — which sends
# a reader looking for a second module that is not there. The two rules also have different
# LIFETIMES: the flat namespace is what this compiler does today, and a public name having no
# package to be unique within is what the package layer retires.
reject two-public-files-of-one-module E4077 'both define `work`' <<'EOF'
import "./one"

fn main() {
	print one.first()
}
--- one/a.zg
pub fn work() -> int {
	return 1
}
--- one/b.zg
pub fn work() -> int {
	return 2
}
--- one/mod.zg
pub fn first() -> int {
	return 1
}
EOF

# TWO `pub` ONES AFTER A PRIVATE ONE. Files of one module may each declare a private function of
# one name, and a `pub` one beside them (#386, `examples/1g/filefns`) — so the first declaration
# a second `pub` one meets may be the private one, and the rule must look past it. The sentence
# names the two PUBLIC files: naming `a.zg` would refuse the one pair that is legal.
reject two-public-functions-of-one-module-after-a-private-one E4077 'one/b.zg` and `' <<'EOF'
import "./one"

fn main() {
	print one.first()
}
--- one/a.zg
fn work() -> int {
	return 1
}

pub fn first() -> int {
	return work()
}
--- one/b.zg
pub fn work() -> int {
	return 2
}
--- one/c.zg
pub fn work() -> int {
	return 3
}
--- one/mod.zg
import pub "./a"
EOF

# A THIRD FILE CALLING BARE a name two files of its module keep private. Neither is its own, and
# the finding names the first declaring file SORTED — `aa.zg` — and not the first imported, so it
# does not move when `mod.zg` is reordered (#386; the generics' rule, c_generic_row). One finding:
# E3114's advice to import `aa` would only meet E3001.
reject a-third-file-calling-a-name-two-files-keep-private E3001 'lib/aa.zg` — the file' one-finding <<'EOF'
import "./lib"

fn main() {
	print lib.go()
}
--- lib/zz.zg
fn helper() -> int {
	return 2
}

pub fn z() -> int {
	return helper()
}
--- lib/aa.zg
fn helper() -> int {
	return 1
}

pub fn a() -> int {
	return helper()
}
--- lib/mm.zg
pub fn go() -> int {
	return helper()
}
--- lib/mod.zg
import (
	pub "./zz"
	pub "./aa"
	pub "./mm"
)
EOF

# AND TAKEN AS A VALUE (#390). The call above is E3001 naming the sorted-first file; the
# value used to reach that file's function with nothing said. The seed refuses the two
# declarations themselves, so this case is not a seed gap.
reject a-third-file-taking-a-name-two-files-keep-private E3001 'lib/aa.zg` — the file' one-finding <<'EOF'
import "./lib"

fn main() {
	print lib.go()
}
--- lib/zz.zg
fn helper() -> int {
	return 2
}
--- lib/aa.zg
fn helper() -> int {
	return 1
}
--- lib/mm.zg
pub fn go() -> int {
	f := helper
	return f()
}
--- lib/mod.zg
import (
	pub "./zz"
	pub "./aa"
	pub "./mm"
)
EOF

# AND WHEN ONE OF THEM IS `pub`, the public one answers first: it is the one an import would
# reach, so E3114's advice — import `zz` — is advice that works.
reject a-third-file-calling-a-name-one-file-keeps-public E3114 'spell it `zz.helper`' one-finding <<'EOF'
import "./lib"

fn main() {
	print lib.go()
}
--- lib/zz.zg
pub fn helper() -> int {
	return 2
}
--- lib/aa.zg
fn helper() -> int {
	return 1
}

pub fn a() -> int {
	return helper()
}
--- lib/mm.zg
pub fn go() -> int {
	return helper()
}
--- lib/mod.zg
import (
	pub "./zz"
	pub "./aa"
	pub "./mm"
)
EOF

# A SIBLING'S IMPORT NAMES THAT FILE. `aa.helper` is `aa.zg`'s private `helper`, refused — not
# the module's public one in `zz.zg`, which the module alone would answer (c_ns_scope).
reject a-sibling-qualifier-naming-its-files-private-function E3001 'lib/aa.zg` — the file' one-finding <<'EOF'
import "./lib"

fn main() {
	print lib.go()
}
--- lib/zz.zg
pub fn helper() -> int {
	return 2
}
--- lib/aa.zg
fn helper() -> int {
	return 1
}

pub fn a() -> int {
	return helper()
}
--- lib/mm.zg
import "./aa"

pub fn go() -> int {
	return aa.helper()
}
--- lib/mod.zg
import (
	pub "./zz"
	pub "./aa"
	pub "./mm"
)
EOF

# THE SAME RULES FOR A MODULE CONSTANT (#386). Files of one module may each declare a private
# constant of one name, and a `pub` one beside them (`examples/1g/fileconsts`); two `pub` ones
# are the collision a qualified read from outside cannot choose between. The seed builds it and
# answers the second file's.
reject two-public-constants-of-one-module E4077 'both define `LIMIT` — one module offers one public name once' seed-gap <<'EOF'
import "./lib"

fn main() {
	print lib.LIMIT
}
--- lib/one.zg
pub const LIMIT := 1
--- lib/two.zg
pub const LIMIT := 2
--- lib/mod.zg
import pub "./one"
import pub "./two"
EOF

# A THIRD FILE READING BARE a constant two files of its module keep private: the finding names
# the first declaring file SORTED — `aa.zg` — not the first imported, as for a function. The
# seed builds it and answers one of them.
reject a-third-file-reading-a-constant-two-files-keep-private E3001 'lib/aa.zg` — the file' seed-gap one-finding <<'EOF'
import "./lib"

fn main() {
	print lib.go()
}
--- lib/zz.zg
const LIMIT := 2
--- lib/aa.zg
const LIMIT := 1
--- lib/mm.zg
pub fn go() -> int {
	return LIMIT
}
--- lib/mod.zg
import (
	pub "./zz"
	pub "./aa"
	pub "./mm"
)
EOF

# AN ARRAY LENGTH IS A READ OF THE CONSTANT it names, and obeys the file rule a bare read does.
# A length resolves by its own file, so a sibling's constant there used to resolve anyway — the
# one place a sibling's private `LIMIT` was reachable bare. Said once, though `xs.len()` asks the
# length again.
reject a-sibling-private-constant-as-an-array-length E3001 'lib/one.zg` — the file' one-finding <<'EOF'
import "./lib"

fn main() {
	print lib.get()
}
--- lib/one.zg
const LIMIT := 2
--- lib/two.zg
pub fn get() -> int {
	xs: [int; LIMIT] = [1, 2]
	return xs.len()
}
--- lib/mod.zg
import pub "./one"
import pub "./two"
EOF

reject a-sibling-public-constant-as-an-array-length E3116 'spell it `one.LIMIT`' one-finding <<'EOF'
import "./lib"

fn main() {
	print lib.get()
}
--- lib/one.zg
pub const LIMIT := 2
--- lib/two.zg
pub fn get() -> int {
	xs: [int; LIMIT] = [1, 2]
	return xs.len()
}
--- lib/mod.zg
import pub "./one"
import pub "./two"
EOF

# A PRIVATE FUNCTION AND A PRIVATE CONSTANT of one name, one per file of a module, stay refused:
# each kind is its file's, but a module's top level still holds one name once across kinds.
reject a-private-function-and-a-private-constant-in-two-files E3077 'once as a function, once as a module constant' one-finding <<'EOF'
import "./lib"

fn main() {
	print lib.go()
}
--- lib/one.zg
const helper := 1

pub fn go() -> int {
	return helper
}
--- lib/two.zg
fn helper() -> int {
	return 2
}
--- lib/mod.zg
import pub "./one"
import pub "./two"
EOF

# A BARE NAME TWO IMPORTED MODULES EACH DECLARE, and the reader's module none: nothing chooses
# between them, so it is refused by name with both spellings (#386). It used to read whichever
# row the environment met last — for a constant silently, for a function as a C call to a symbol
# no unit declares. The seed refuses both.
reject a-bare-constant-two-imported-modules-declare E3116 'and a bare name cannot choose between them — spell it `aa.LIMIT` or `bb.LIMIT`' one-finding <<'EOF'
import (
	"./bb"
	"./aa"
)

fn main() {
	print LIMIT
}
--- aa/mod.zg
pub const LIMIT := 1
--- bb/mod.zg
pub const LIMIT := 2
EOF

reject a-bare-call-two-imported-modules-declare E3114 'and a bare name cannot choose between them — spell it `aa.f` or `bb.f`' one-finding <<'EOF'
import (
	"./bb"
	"./aa"
)

fn main() {
	print f()
}
--- aa/mod.zg
pub fn f() -> int {
	return 1
}
--- bb/mod.zg
pub fn f() -> int {
	return 2
}
EOF

# AND THE OTHER SPELLINGS OF THAT BARE NAME (#393). The call above is E3114. `spawn`, `defer`
# and a value used to emit `zg_m0_f`, which cc refused as an undeclared function. Each form is
# the one finding, at the name.
reject a-bare-spawn-two-imported-modules-declare E3114 'and a bare name cannot choose between them — spell it `aa.f` or `bb.f`' one-finding <<'EOF'
import (
	"./bb"
	"./aa"
)

fn main() {
	spawn f()
}
--- aa/mod.zg
pub fn f() -> int {
	return 1
}
--- bb/mod.zg
pub fn f() -> int {
	return 2
}
EOF

reject a-bare-defer-two-imported-modules-declare E3114 'and a bare name cannot choose between them — spell it `aa.f` or `bb.f`' one-finding <<'EOF'
import (
	"./bb"
	"./aa"
)

fn main() {
	defer f()
}
--- aa/mod.zg
pub fn f() -> int {
	return 1
}
--- bb/mod.zg
pub fn f() -> int {
	return 2
}
EOF

reject a-bare-fn-value-two-imported-modules-declare E3114 'and a bare name cannot choose between them — spell it `aa.f` or `bb.f`' one-finding <<'EOF'
import (
	"./bb"
	"./aa"
)

fn main() {
	g := f
}
--- aa/mod.zg
pub fn f() -> int {
	return 1
}
--- bb/mod.zg
pub fn f() -> int {
	return 2
}
EOF

# A BARE NAME ONE IMPORTED MODULE DECLARES is the file rule one boundary further out (#394): an
# import binds a namespace and nothing else, so a `pub` name of another module is spelled through
# it, as a sibling file's is. Each shape a bare name reaches a function or a constant by — a call,
# a read, a fn value, a `defer`, an array length — names the spelling the file bound. The seed
# has refused all of them as undefined names since it was written.
reject a-bare-constant-another-module-declares E3116 'another module, and a file names what it uses — spell it `aa.LIMIT`' one-finding <<'EOF'
import "./aa"

fn main() {
	print LIMIT
}
--- aa/mod.zg
pub const LIMIT := 1
EOF

reject a-bare-call-another-module-declares E3114 'another module, and a file names what it uses — spell it `aa.f`' one-finding <<'EOF'
import "./aa"

fn main() {
	print f()
}
--- aa/mod.zg
pub fn f() -> int {
	return 1
}
EOF

# THE SPELLING IS THE BINDING THE FILE WROTE, so an `as` rename is what the sentence names.
reject a-bare-call-a-renamed-module-declares E3114 'spell it `bb.f`' one-finding <<'EOF'
import "./aa" as bb

fn main() {
	print f()
}
--- aa.zg
pub fn f() -> int {
	return 1
}
EOF

reject a-bare-fn-value-another-module-declares E3114 'another module, and a file names what it uses — spell it `aa.f`' one-finding <<'EOF'
import "./aa"

fn main() {
	g := f
	print g()
}
--- aa/mod.zg
pub fn f() -> int {
	return 1
}
EOF

reject a-bare-defer-another-module-declares E3114 'another module, and a file names what it uses — spell it `aa.f`' one-finding <<'EOF'
import "./aa"

fn main() {
	defer f()
	print 1
}
--- aa/mod.zg
pub fn f() -> int {
	return 1
}
EOF

reject a-bare-constant-another-module-declares-as-an-array-length E3116 'spell it `aa.LIMIT`' one-finding <<'EOF'
import "./aa"

fn main() {
	xs: [int; LIMIT] = [0; 2]
	print xs[0]
}
--- aa/mod.zg
pub const LIMIT := 2
EOF

reject a-bare-constant-another-module-declares-in-a-constant E3116 'spell it `aa.LIMIT`' one-finding <<'EOF'
import "./aa"

const MORE := LIMIT + 1

fn main() {
	print MORE
}
--- aa/mod.zg
pub const LIMIT := 1
EOF

# A MODULE THIS FILE NEVER IMPORTED has no namespace here, so the sentence names the module's
# own last segment — what an import of it with no `as` would bind — as E3115 does for a type.
reject a-bare-call-a-module-this-file-never-imported-declares E3114 'another module, and a file names what it uses — spell it `aa.f`' one-finding <<'EOF'
import "./lib"

fn main() {
	print lib.g() + f()
}
--- lib/mod.zg
import "/aa"

pub fn g() -> int {
	return aa.f()
}
--- aa/mod.zg
pub fn f() -> int {
	return 1
}
EOF

# AN ASSOCIATED VALUE IS ITS TYPE'S, and two files' `impl P` blocks of one module may not each
# give `P` a `K` — whatever their visibility, so the sentence says so rather than "make one
# private". The seed builds it.
reject one-associated-value-in-two-files E4077 'both define `P.K` — a type holds one associated value of a name' seed-gap <<'EOF'
import "./lib"

fn main() {
	print 1
}
--- lib/one.zg
pub struct P {
	pub x: int
}

impl P {
	K := 1
}
--- lib/two.zg
impl P {
	K := 2
}
--- lib/mod.zg
import pub "./one"
import pub "./two"
EOF

# ONE FILE declaring a name twice, which is the other half of the same collision and is a
# different RULE: E4077 is a `NotImplemented` the package layer retires, and this is refused by
# every compiler there will ever be. It was reported as E4077 — "two modules both define
# `test_same`" about two `#[test]` functions in one file — and a reader following that sentence
# goes looking for a second module.
#
# The sentence is pinned on the half no place carries: the marker points at the SECOND
# declaration, so the first one's line is the thing the reader cannot see from the caret.
reject one-file-declaring-a-function-twice E4073 'the first is at line 1' one-finding <<'EOF'
fn work() -> int {
	return 1
}

fn work() -> int {
	return 2
}

fn main() {
	print work()
}
EOF

# AND THE CONSTANT, which is the rule's other walk over its other table. The two are one rule
# and two tables (emit.zg says so where the wording lives), so a case on the function alone
# pins half of it — and the constant half was the half that used to LINK rather than refuse.
reject one-file-declaring-a-constant-twice E4073 'the first is at line 1' seed-gap <<'EOF'
const N := 1
const N := 2

fn main() {
	print N
}
EOF

reject a-parameter-typed-by-a-name-no-declaration-carries E4056 <<'EOF'
fn f(x: Zork) -> int {
	return 1
}

fn main() {
	print f(1)
}
EOF

reject force-a-value-that-carries-nothing E3121 <<'EOF'
fn main() {
	x := 1
	print x!
}
EOF

reject coalesce-a-value-that-carries-nothing E3122 <<'EOF'
fn main() {
	x := 1
	print x ?? 2
}
EOF

reject an-is-test-on-something-that-is-not-an-err E4057 <<'EOF'
fn main() {
	x := 1
	b := x is IOError
	print b
}
EOF

reject an-in-test-on-something-that-is-not-an-err E4058 <<'EOF'
fn main() {
	x := 1
	b := x in IOError
	print b
}
EOF

# --- `in` over a set the LANGUAGE does not give it ------------------------------------
#
# Both arrived from `refuse-check.sh` with #74, and both are half of a site that used to
# answer two questions under one number. The other halves ARE unbuilt forms and stayed there:
# a list whose elements carry an `Eq` — built since (#358), so that number is retired — and a
# range of `str` whose bounds C's `>=` cannot be handed (`E9062`).
#
# So each of these names its SENTENCE as well as its code, which is what the second assertion
# asks for where one case of a rule has to be told from another. Here the other case is not in
# this file at all — it is the sibling half, one number away, asserting the same site — and
# that is the pair a reader is most likely to confuse.

reject in-over-a-list-of-structs E3118 'add `#[derive(Eq)]` to it' <<'EOF'
struct P {
	pub x: int
}

fn main() {
	ps := [P(1)]
	print str(P(2) in ps)
}
EOF

# AN UNNAMED ELEMENT IS REFUSED FOR ITS PART, in that part's class — the answer `==` gives two
# of them, in the words of `in`: the source contains no `==`, and no `xs == ys` to be told
# about. Each names the form the reader looks in and the part they have to change.
reject in-over-a-list-of-lists-of-no-eq E4020 '`in` over a collection of list[P] compares its elements for equality, and a P has no `Eq`' <<'EOF'
struct P {
	pub x: int
}

fn main() {
	pss := [[P(1)]]
	print str([P(1)] in pss)
}
EOF

reject in-over-a-list-of-lists-of-carriers E4038 '`in` over a collection of list[int?] compares its elements for equality, and a int? may hold no value' <<'EOF'
fn main() {
	xss: list[list[int?]] = [[1]]
	xs: list[int?] = [1]
	print str(xs in xss)
}
EOF

reject in-over-a-list-of-tuples-of-channels E4034 '`in` over a collection of (int, chan[int]) compares its elements for equality' <<'EOF'
fn main() {
	ch := chan[int](1)
	ts := [(1, ch)]
	print str((1, ch) in ts)
}
EOF

# seed-gap: the seed does not read `in` here at all. It emits `(3 ? 5)` — C's conditional,
# missing its second arm — and leaves clang to answer against generated code nobody wrote,
# which is a build that failed rather than a program that was refused. `seed_refuses` tells
# those two apart on purpose, so the marker is the honest record and not a weakened assertion.
reject in-over-a-plain-int E3119 'and this is none of them' seed-gap <<'EOF'
fn main() {
	print str(3 in 5)
}
EOF

# --- `in` over an element `==` MEANS NOTHING ON -----------------------------------------
#
# `in` compares its elements with `==`, so the four answers `==` gives are the four answers
# `in` owes, and it was asking a narrower question — `c_is_aggregate` — that names two of
# them and excludes two. What fell through the gap was not a worse message, it was NO message:
# `ch in chans` compiled and answered about two channel ADDRESSES, and a `fn` or a carrier
# element reached cc against a line nobody wrote.
#
# THE CODE IS `==`'s OWN. A channel and a `fn` are one class (`E4034`, `c_is_identity`) and a
# carrier is the other (`E4038`); both are permanent answers of the language, both already have
# a sentence, and a second number for a finding that already has one is what #74 exists to
# undo. So these three cases assert the codes the sibling `==` cases in this file and in
# `refuse-check.sh` assert, from the other spelling of the same comparison.
#
# The SENTENCE is asserted with the code because each of these codes now has two cases, and
# what has to be told apart is `a == b` from `a in bs` — same code, same words, different site.
reject in-over-a-list-of-channels E4034 'an identity rather than a value' <<'EOF'
fn main() {
	ch := chan[int](1)
	chans := [ch]
	print str(ch in chans)
}
EOF

reject in-over-a-list-of-fns E4034 'a fn(int) -> int is an identity' <<'EOF'
fn g(a: int) -> int {
	return a
}

fn main() {
	fs := [g]
	print str(g in fs)
}
EOF

reject in-over-a-list-of-carriers E4038 'may hold no value' <<'EOF'
fn main() {
	a: int? = 1
	xs: list[int?] = [a]
	print str(a in xs)
}
EOF

reject convert-a-list-into-a-list E4059 <<'EOF'
fn main() {
	xs := [1, 2]
	print list[byte](xs).len()
}
EOF

reject bridge-a-str-to-a-list-of-something-that-is-not-a-byte E4060 <<'EOF'
fn main() {
	s := "ab"
	print list[int](s).len()
}
EOF

reject index-something-that-is-neither-a-list-nor-a-map E4061 <<'EOF'
fn main() {
	x := 1
	print x[0]
}
EOF

reject an-err-method-given-an-argument E3123 <<'EOF'
fn main() {
	r := guard {
		raise "boom"
	}
	match r {
		Right(e) => { print e.message(1) }
		_ => { print 0 }
	}
}
EOF

reject a-method-the-error-interface-does-not-declare E3124 <<'EOF'
fn main() {
	r := guard {
		raise "boom"
	}
	match r {
		Right(e) => { print e.reason() }
		_ => { print 0 }
	}
}
EOF

reject ok-or-with-no-error-to-answer-with E3125 <<'EOF'
fn g() -> int? {
	return nil
}

fn main() {
	r := g().ok_or()
	print 1
}
EOF

reject ok-or-with-two-errors-to-answer-with E3126 <<'EOF'
fn g() -> int? {
	return nil
}

fn main() {
	r := g().ok_or(IOError("a"), IOError("b"))
	print 1
}
EOF

reject ok-or-answering-an-absence-with-something-that-is-not-an-err E3127 <<'EOF'
fn g() -> int? {
	return nil
}

fn main() {
	r := g().ok_or(1)
	print 1
}
EOF

reject ok-given-an-argument E3128 <<'EOF'
fn g() -> Result[int] {
	return Left(1)
}

fn main() {
	r := g().ok(1)
	print 1
}
EOF

reject a-carrier-method-neither-carrier-answers E3129 <<'EOF'
fn g() -> int? {
	return nil
}

fn main() {
	print g().unwrap_or(1)
}
EOF

reject an-enum-type-method-that-is-not-of E3130 <<'EOF'
enum Color {
	Red
	Green
}

fn main() {
	c := Color.pick(1)
	print 1
}
EOF

reject reverse-a-discriminant-with-two-arguments E4062 <<'EOF'
enum Color {
	Red
	Green
}

fn main() {
	c := Color.of(1, 2)
	print 1
}
EOF

reject a-method-on-a-value-whose-type-declares-none E3131 <<'EOF'
fn main() {
	x := 1
	print x.wobble()
}
EOF

# THE RECEIVER HALF OF `E9107`'s SPLIT, which is the half no gate reads. Two of its five names
# are given on a RECEIVER SET rather than on every value — `next` on a channel, `iter` on what
# `for … in` walks — and `scripts/method-gaps-check.sh` compares names against the chapters and
# never the predicate that decides which receivers get them. Delete the receiver test from
# either clause and the compiler starts promising an `int` a loop nothing walks, in a
# `NotImplemented:` sentence that says to write `for v in x`. These two cases are what notices:
# an `int` is not iterated and is not an iterator, so both names are permanently wrong on one,
# and that verdict is `E3131`.
reject iter-on-a-value-no-loop-walks E3131 <<'EOF'
fn main() {
	x := 1
	print x.iter()
}
EOF

reject next-on-a-value-that-is-not-an-iterator E3131 <<'EOF'
fn main() {
	x := 1
	print x.next()
}
EOF

reject construct-the-end-of-stream-sentinel E4063 <<'EOF'
fn main() {
	e := StopIteration("x")
	print 1
}
EOF

# A NAME NO DECLARATION CARRIES is an undefined NAME, and the call shape is what it is met by.
# It used to be `E4064 no type named Zork to construct`, because a capital made a name a type
# before anything was resolved; with the namespace rule retired, `Zork` is a type only if the
# program declared one, so a call to nothing is the same finding whatever the letter.
reject construct-a-name-no-declaration-carries E4016 'undefined function `Zork`' <<'EOF'
fn main() {
	print Zork(1)
}
EOF

# AND `E4064` KEPT A POPULATION, which is why it did not retire with the rule: reaching it now
# means the name IS a declared type and a call is not how one of THAT kind is built.
reject construct-a-spec E4064 '`S` is a spec' <<'EOF'
spec S {
	fn f() -> int
}

fn main() {
	print S(1)
}
EOF

reject a-constructor-pattern-naming-no-variant-of-the-subject E4065 <<'EOF'
enum Color {
	Red
	Green
}

fn main() {
	c := Color.Red
	match c {
		Nope(v) => { print 1 }
		_ => { print 2 }
	}
}
EOF

reject a-match-over-an-either-naming-one-side E4066 <<'EOF'
fn g() -> Result[int] {
	return Left(1)
}

fn main() {
	match g() {
		Left(v) => { print v }
	}
}
EOF

reject a-match-over-a-bool-naming-one-value E4067 <<'EOF'
fn main() {
	b := true
	match b {
		true => { print 1 }
	}
}
EOF

# A PATTERN BINDS EACH NAME ONCE: the body reads a name through one substitution and types it
# from one registration, and with two of each they disagreed. The two names have DIFFERENT
# types, and each shape is one way a pattern holds a name twice — two elements, an element and
# a named rest, an `as` over what binds it — so a rule that missed one leaves its case red.
reject a-tuple-pattern-binding-one-name-twice E4126 'binds `a` twice' <<'EOF'
fn main() {
	x := match (1, "s") {
		(a, a) => a
	}
	print x
}
EOF

reject a-list-pattern-whose-rest-has-an-elements-name E4126 'binds `r` twice' <<'EOF'
fn main() {
	x := match [1, 2] {
		[r, ..r] => r
		_ => 0
	}
	print x
}
EOF

reject an-as-name-the-pattern-under-it-binds E4126 'binds `a` twice' <<'EOF'
fn main() {
	x := match (1, "s") {
		(a, b) as a => b
	}
	print x
}
EOF

# A PROBED FRAME FITS IN WHAT AN OVERFLOW LEAVES TO UNWIND IN (#480). The recursive function's
# two arrays are each under the floor and over it together, so the rule sums a frame; the larger
# array in `once` is on no cycle and carries no probe, so it is not refused — and it comes first,
# so a rule that asked every function would be reported at the wrong place. The seed has no
# probe and no such rule, and refuses this program only for its fill-form literals.
reject a-probed-frame-past-the-unwind-floor E4127 at=6:1 <<'EOF'
fn once() -> int {
	big: [int; 4096] = [0; 4096]
	return big[1]
}

fn deep(n: int) -> int {
	a: [int; 1500] = [0; 1500]
	b: [int; 1500] = [0; 1500]
	return a[0] + b[0] if n == 0

	return deep(n - 1)
}

fn main() {
	print once() + deep(3)
}
EOF

# A CONSTRUCTOR PATTERN IS ASKED ABOUT ITS OWN SUBJECT WHEREVER IT SITS. Only the arm's own
# pattern was, so one inside a tuple compared another enum's tag and took the arm — `F.C` and
# `E.A` are both tag 0. One case per position and per rule, each wrong in a different way.
reject a-wrong-enum-variant-inside-a-tuple-pattern E4018 'variant pattern `C` cannot match a subject of type E' <<'EOF'
enum E {
	A(int)
	B
}

enum F {
	C
}

fn main() {
	x := match (E.A(1), 2) {
		(F.C, _) => 1
		_ => 0
	}
	print x
}
EOF

reject an-unknown-variant-inside-a-list-pattern E4065 'no variant named `Nope`' <<'EOF'
enum E {
	A(int)
	B
}

fn main() {
	x := match [E.B] {
		[Nope(q)] => q
		_ => 0
	}
	print x
}
EOF

reject a-wrong-qualifier-inside-an-or-pattern E4074 'names the enum `F`' seed-gap <<'EOF'
enum E {
	A
	B
}

fn main() {
	x := match E.A {
		E.A | F.B => 1
		_ => 0
	}
	print x
}
EOF

reject a-variant-of-the-wrong-arity-inside-a-tuple-pattern E3010 'carries 1 argument and this pattern binds 2' <<'EOF'
enum E {
	A(int)
	B
}

fn main() {
	x := match (E.A(1), 2) {
		(A(a, b), _) => a + b
		_ => 0
	}
	print x
}
EOF

# A PAYLOAD POSITION HOLDING A PATTERN is asked about the field's type, as any position is: an
# arm over the wrong enum there compared another enum's tag. And it COVERS its variant only when
# it matches everything, so `A(0)` beside `E.B` leaves `A(1)` to an untested `else`.
reject a-wrong-enum-variant-inside-a-payload E4018 'variant pattern `C` cannot match a subject of type E2' <<'EOF'
enum E {
	A(E2)
	B
}

enum E2 {
	X
}

enum F {
	C
}

fn main() {
	x := match E.B {
		A(F.C) => 1
		_ => 2
	}
	print x
}
EOF

reject a-literal-payload-does-not-cover-its-variant E4019 'missing variant E.A' seed-gap <<'EOF'
enum E {
	A(int)
	B
}

fn main() {
	x := match E.A(1) {
		A(0) => 1
		E.B => 2
	}
	print x
}
EOF

reject a-constructor-pattern-on-an-either-that-is-neither-side E3132 <<'EOF'
fn g() -> Result[int] {
	return Left(1)
}

fn main() {
	match g() {
		Nope(v) => { print 1 }
		_ => { print 0 }
	}
}
EOF

# `Ok` and `Err` name a Result[T]'s two sides and no other Either's: a plain Either has no
# success side for them to mean. Each spelling is its own case, so a rule that let one of the
# two through on an Either would leave the other case red.
reject ok-on-an-either-that-is-not-a-result E3132 'the pattern `Ok` on an Either[int, str]' <<'EOF'
fn g() -> Either[int, str] {
	return Either.Left(1)
}

fn main() {
	match g() {
		Ok(v) => { print v }
		Right(s) => { print s }
	}
}
EOF

reject err-on-an-either-that-is-not-a-result E3132 'the pattern `Err` on an Either[int, str]' <<'EOF'
fn g() -> Either[int, str] {
	return Either.Left(1)
}

fn main() {
	match g() {
		Left(v) => { print v }
		Err(s) => { print s }
	}
}
EOF

# `Ok` covers the Left side and nothing more: a match on a Result[T] that names only `Ok` is
# still missing its Err, and the sentence names that side by the spelling the type gives it.
reject a-match-over-a-result-naming-only-ok E4066 'missing the Err (Right) case' <<'EOF'
fn g() -> Result[int] {
	return Either.Left(1)
}

fn main() {
	match g() {
		Ok(v) => { print v }
	}
}
EOF

reject a-match-over-a-result-naming-only-err E4066 'missing the Ok (Left) case' <<'EOF'
fn g() -> Result[int] {
	return Either.Left(1)
}

fn main() {
	match g() {
		Err(e) => { print e.message() }
	}
}
EOF

reject two-constants-that-name-each-other E4068 <<'EOF'
const A := B + 1
const B := A + 1

fn main() {
	print A
}
EOF

reject an-entry-answering-something-that-is-neither-int-nor-result E3133 <<'EOF'
fn main() -> str {
	return "a"
}
EOF

# THE NAME IS THE ASSERTION. A closure's capture is a name the enclosing function BOUND and
# nothing else: a name nobody bound is the body's own to resolve, so it is told what it would
# be told outside a closure. It was once refused as a capture with no type, and so were a
# namespace, an enum's name and a type's name before a `.` (#281); before that, a name the
# body binds for itself was counted as read from outside and refused the same way (#269).
# The second case holds the body's own binders out of it: `x` is bound before `nowhere` is
# read, and the sentence turns away a compiler that reports `x`.
reject a-closure-reading-a-name-nothing-binds E3069 'undefined name `zz`' <<'EOF'
fn main() {
	f := fn () -> int {
		return zz
	}
	print f()
}
EOF

reject a-closure-that-binds-its-own-names-reading-one-nothing-binds E3069 'undefined name `nowhere`' <<'EOF'
fn main() {
	f := fn () -> int {
		mut t := 0

		for x in [1, 2] {
			t = t + x
		}
		return t + nowhere
	}
	print f()
}
EOF

# a name the enclosing function binds only BELOW the closure is not bound where the closure
# is written, so it is no capture either
reject a-closure-reading-a-name-bound-below-it E3069 'undefined name `later`' <<'EOF'
fn main() {
	f := fn () -> int {
		return later + 1
	}
	later := 4
	print f()
}
EOF

# WHAT IS LEFT OF THE UNTYPED CAPTURE: a binding the enclosing function did make and never
# typed. The closure is where that type would have to be written down, so it is named there.
reject a-closure-capturing-a-binding-with-no-type E4069 'a closure captures `xs`' <<'EOF'
fn main() {
	xs := []
	f := fn () -> int {
		return xs.len()
	}
	print f()
}
EOF

# AND A TYPE'S NAME WITH NO `.` AFTER IT is a name no value answers to, in a closure and out
# of one. A struct's was let through the undefined-name rule and written into the C as the
# type it names, which cc refused; an enum's was already turned away here. The closure half
# is what #281 uncovered: while a type's name was taken for a capture the closure was
# refused before the read was ever lowered.
reject a-struct-name-read-as-a-value E3069 'undefined name `P`' <<'EOF'
struct P {
	pub x: int
}

fn main() {
	q := P
	print 1
}
EOF

reject a-closure-reading-a-struct-name-as-a-value E3069 'undefined name `P`' <<'EOF'
struct P {
	pub x: int
}

fn main() {
	f := fn () -> int {
		q := P
		return 1
	}
	print f()
}
EOF

reject spawn-of-something-that-is-not-a-call E4078 <<'EOF'
fn main() {
	x := 1
	spawn x
}
EOF

# ONE NUMBER, TWO QUESTIONS (#87). A named type has a complete method table, so a miss is a
# WRONG PROGRAM and gets the ordinary call's sentence; a built-in receiver answers through a
# dispatch the thunk does not reach, and THAT is the unbuilt form. The old code said
# "not a function, a method, or a namespaced function" to both, which is false of both.
reject spawn-of-a-method-the-receiver-does-not-declare E3131 <<'EOF'
struct P {
	pub v: int
}

fn main() {
	p := P(1)
	spawn p.nope()
}
EOF

reject defer-of-a-method-on-a-built-in-receiver E9099 <<'EOF'
fn main() {
	mut xs := [1, 2]
	defer xs.append(3)
	print xs.len()
}
EOF

# A `spawn` AND A `defer` NEVER ASKED WHETHER THE CALLEE IS A FUNCTION. Visibility and the
# `unsafe` rule are read off a signature ROW and a missing row is deliberately quiet, so a
# name nothing declares asked two rules with nothing to say and went straight on to spell
# `zg_<name>()` inside the thunk — reported by cc, against a file under .zerg-cache. The
# ordinary call has answered by name since `E4016` existed; these are the two keywords that
# reached the same emitter down a path of their own.
reject spawn-of-a-function-nothing-declares E4016 <<'EOF'
fn main() {
	spawn nosuchfn()
}
EOF

reject defer-of-a-function-nothing-declares E4016 <<'EOF'
fn main() {
	defer nosuchfn()
}
EOF

# and the same path missed the SHADOWING half of the question, which the ordinary call
# answers with `E3066`: the innermost binding wins, so a `defer x()` under an `x := 1` is a
# call that cannot happen rather than a call to the function of that name.
reject defer-of-a-binding-that-holds-an-int E3066 'is not callable' <<'EOF'
fn main() {
	x := 1
	defer x()
}
EOF

reject map-len-given-an-argument E4070 <<'EOF'
fn main() {
	m := {1: 2}
	print m.len(1)
}
EOF

reject map-has-given-no-key E4071 <<'EOF'
fn main() {
	m := {1: 2}
	print m.has()
}
EOF

reject a-map-method-this-compiler-does-not-have E3134 <<'EOF'
fn main() {
	m := {1: 2}
	print m.drop(1)
}
EOF

reject a-field-an-err-does-not-carry E3135 <<'EOF'
fn main() {
	r := guard {
		raise "boom"
	}
	match r {
		Right(e) => { print e.reason }
		_ => { print 0 }
	}
}
EOF

# An Err's message is `message()`, not a field: `.msg` is refused like any field it does not
# carry, as the seed refuses it.
reject an-err-message-is-not-a-field E3135 <<'EOF'
fn main() {
	zero := 0
	e := match guard { 7 / zero } {
		Either.Left(_) => ValueError("did not raise")
		Either.Right(x) => x
	}
	print e.msg
}
EOF

# THE HALF OF THE LIST'S FALLBACK THAT IS NOT A FORM. `E9056` used to answer every name a
# `list` does not have, so `xs.pop()` — which no chapter promises and no build will ever grow
# — was refused with `NotImplemented:`, in the temporary corpus, one arm away from the map's
# fallback that #74 had already split. The eight names the chapters DO promise keep `E9056`
# and are pinned one case each in scripts/refuse-check.sh; this is the boundary from the
# other side, and a name that joins that list stops matching this line.
reject a-list-method-this-compiler-does-not-have E3137 <<'EOF'
fn main() {
	xs := [1, 2]
	xs.pop()
	print xs.len()
}
EOF


# --- the shapes a declaration's TYPE is written in -----------------------------------------
#
# Each of the four rules below already had a case, and every one of them stood in a position
# whose place the emitter reads from a FnDecl: a parameter, a result, an impl receiver. The
# two positions with no function behind them — a struct field and an enum payload — reported
# at `--> 0:0`, and no case here was in a shape that could see it. The rule is one rule; the
# case list is what decides which of its positions is exercised.

reject a-generic-whose-written-type-arguments-outnumber-its-parameters E4072 seed-gap <<'EOF'
fn set[T](a: T) -> int {
	return 1
}

fn main() {
	print set[int, str](1)
}
EOF

reject an-inclusive-range-arm-whose-upper-bound-is-nil E3136 seed-gap <<'EOF'
fn main() {
	x := 3
	match x {
		1..=nil => { print 1 }
		_ => { print 0 }
	}
}
EOF

reject a-struct-field-typed-by-a-name-no-declaration-carries E4056 '(field `A.v`)' <<'EOF'
struct A {
	pub v: Zork
}

fn main() {
	print 1
}
EOF

reject an-enum-payload-typed-by-a-name-no-declaration-carries E4056 '(payload 0 of `E.A`)' <<'EOF'
enum E {
	A(Zork)
	B
}

fn main() {
	print 1
}
EOF

# THE SAME RULE, ASKED OF A TEMPLATE. A generic declaration is removed from the program before
# its declarations are sited, so an unknown name in one was never asked about: `Self` (the self
# type is `This`) in `impl[T] Bag[T]` was judged as a type by the first body that met a
# specialization — _E3032 this function's answer is Self_ — and in a template nothing
# instantiated it was not seen at all. One case per kind of template, each with its site.
reject a-generic-impl-result-typed-by-a-name-no-declaration-carries E4056 '(the result of `same`)' <<'EOF'
struct Bag[T] {
	pub v: T
}

impl[T] Bag[T] {
	fn same() -> Self {
		return this
	}
}

fn main() {
	b := Bag(1)
	print b.same().v
}
EOF

reject a-generic-impl-parameter-typed-by-a-name-no-declaration-carries E4056 '(parameter `x` of `bad`)' <<'EOF'
struct Bag[T] {
	pub v: T
}

impl[T] Bag[T] {
	fn bad(x: Self) -> int {
		return 1
	}
}

fn main() {
	print 1
}
EOF

reject a-generic-fn-parameter-typed-by-a-name-no-declaration-carries E4056 '(parameter `y` of `f`)' <<'EOF'
fn f[T](x: T, y: Zork) -> T {
	return x
}

fn main() {
	print 1
}
EOF

reject a-generic-struct-field-typed-by-a-name-no-declaration-carries E4056 '(field `Box.w`)' <<'EOF'
struct Box[T] {
	pub v: T
	pub w: Zork
}

fn main() {
	print 1
}
EOF

reject a-generic-enum-payload-typed-by-a-name-no-declaration-carries E4056 '(payload 1 of `E.A`)' <<'EOF'
enum E[T] {
	A(T, Zork)
	B
}

fn main() {
	print 1
}
EOF

# AN ASSOCIATED FN OF A GENERIC TYPE solves the impl's parameters from the call, and one the fn
# WRITES that no argument decides is the unanswered call a generic `fn` is refused for. Written
# in the signature, and written only in the body — `Box.count()` has no parameter at all, and
# still a different body per `T`.
reject a-generic-assoc-fn-leaves-a-written-parameter-unsolved E4009 '`Box.empty` writes it' <<'EOF'
struct Box[T] {
	pub v: T
}

impl[T] Box[T] {
	fn empty() -> list[T] {
		return []
	}
}

fn main() {
	print Box.empty().len()
}
EOF

reject a-generic-assoc-fn-writes-a-parameter-only-in-its-body E4009 '`Box.count` writes it' <<'EOF'
struct Box[T] {
	pub v: T
}

impl[T] Box[T] {
	fn count() -> int {
		xs: list[T] = []
		return xs.len()
	}
}

fn main() {
	print Box.count()
}
EOF

reject the-self-type-as-a-struct-field E3062 'field `A.v` is outside an `impl`' <<'EOF'
struct A {
	pub v: This
}

fn main() {
	print 1
}
EOF

# --- the prelude's names, and what a test file is on the surface of ------------------
#
# A PRELUDE NAME IS TAKEN BEFORE THE PROGRAM IS READ, so a declaration cannot have one
# (docs/runtime/package.md). Each case here is `at=1:8` or `at=1:4`, because the whole claim
# is that the refusal lands on the DECLARATION: `struct list` used to be accepted and the
# complaint arrived at the first `list(1)` after it, as `E4016 undefined function` — a
# sentence that is false about a program that does declare one.
#
# The three kinds are here rather than one because the message names the slot, and a slot
# that stopped asking would leave the other two green.
#
# A TYPE DECLARATION'S NAME IS ASKED TWICE, and the struct case is written with an UPPER-CASE
# prelude name so that this half of it is what answers. The case below is the other half.
reject a-prelude-name-names-a-struct E2061 'cannot name a struct' at=1:8 <<'EOF'
struct Either {
	pub n: int
}

fn main() {
	print 1
}
EOF

# AND `struct list` USED TO BE BOTH — a prelude name and a lower-case one — so it was the case
# that pinned WHICH of two rules answered, and the case rule answered first. There is one rule
# now. `E2060` retired with the namespace rule it enforced, and what refuses this is `E2061`,
# which is about the NAME rather than about its first letter: `list` is taken, and PascalCasing
# it was only ever advice about a rule that no longer exists.
reject a-lower-case-prelude-name-at-a-type-declaration E2061 'is a prelude name' at=1:8 <<'EOF'
struct list {
	pub n: int
}

fn main() {
	print 1
}
EOF

reject a-prelude-name-names-a-spec E2061 'cannot name a spec' at=1:6 <<'EOF'
spec Eq {
	fn eq(o: This) -> bool
}

fn main() {
	print 1
}
EOF

reject a-prelude-name-names-a-function E2061 'cannot name a function' at=1:4 <<'EOF'
fn int() -> int {
	return 1
}

fn main() {
	print 1
}
EOF

# THE FUNCTION SLOT TAKES A NARROWER SET THAN THE TYPE SLOTS, and `map` is the whole of the
# difference. A type declaration's name lands in the namespace every prelude name is bound
# in; a function's lands where only the ones a CALL can spell are, and `map[…](…)` as a
# constructor is built by neither compiler — so `fn map(xs, f)` takes nothing.
#
# It is pinned here, in the reject list, because the claim is about WHICH rule answers: this
# program is ill-formed for a reason six lines below the declaration, and if `map` were
# reserved at this slot the answer would be `E2061` at `1:4` and this case would never reach
# `nope`. Swap `map` for `list` — the other container, and one a call CAN spell through
# `list[byte](s)` — and that is exactly what happens.
reject a-prelude-name-with-no-call-form-may-name-a-function E4016 'undefined function' at=6:2 <<'EOF'
fn map(zz: int) -> int {
	return zz + 1
}

fn main() {
	print nope(1)
}
EOF

# THE CARRIER'S CONSTRUCTORS ARE IN THE SET for the same reason its type name is: the emitter
# reads `Left` and `Right` BY NAME — an arity rule, a tag, and the match-exhaustiveness rule
# that says which side an arm covers — so a declaration taking one leaves those rules reading
# a name the program means something else by.
reject a-prelude-name-names-an-enum E2061 'cannot name an enum' at=1:6 <<'EOF'
enum Left {
	A
}

fn main() {
	print 1
}
EOF

# A TEST FILE IS ON NO MODULE'S SURFACE. `*_test.zg` is the build tool's convention and a
# normal build compiles none of them (docs/runtime/package.md), so this pair is what the
# exclusion looks like from a program: the name is not there, and naming the FILE is refused
# where it is written rather than resolved to an empty module.
#
# The positive half — that a module with a test file beside it still builds, and builds
# without it — is examples/1g/testfile, because a program that must BUILD cannot be written
# in this script.
reject a-member-a-test-file-declares E3084 'has no `only_in_test`' <<'EOF'
import "./lib"

fn main() {
	print lib.only_in_test()
}
--- lib/mod.zg
pub fn hello() -> int {
	return 1
}
--- lib/lib_test.zg
pub fn only_in_test() -> int {
	return 42
}
EOF

reject an-import-that-names-a-test-file E5011 at=1:8 <<'EOF'
import "./lib/lib_test"

fn main() {
	print lib_test.only_in_test()
}
--- lib/lib_test.zg
pub fn only_in_test() -> int {
	return 42
}
EOF

# --- an identity has no rendering ---------------------------------------------------
#
# A CHANNEL and a FUNCTION VALUE are the class `E4034` refuses `==` on: a place to send to
# and a place to jump to. `docs/runtime/format.md` already says a `Display` would not be
# their answer if it arrived — and the three rendering positions did not ask. They failed
# DIFFERENTLY for it, which is why both members are here: a `chan` printed its address, a
# different number on every run, and a `fn` reached cc with `operand of type 'zg_fnptr'
# where arithmetic or pointer type is required` (#88).
#
# One case per SPELLING as well as per member, because the rule is at the shared check and
# a reader who trusts that has to be able to see it: `print x`, `str(x)` and `f"{x}"`.
reject a-channel-printed E4076 <<'EOF'
fn main() {
	ch := chan[int](1)

	print ch
}
EOF

reject a-channel-through-str E4076 <<'EOF'
fn main() {
	ch := chan[int](1)

	print str(ch)
}
EOF

reject a-channel-in-an-f-string E4076 <<'EOF'
fn main() {
	ch := chan[int](1)

	print f"{ch}"
}
EOF

reject a-function-value-printed E4076 <<'EOF'
fn twice(n: int) -> int {
	return n * 2
}

fn main() {
	g := twice

	print g
}
EOF

# AND ONE INSIDE A COMPOSITE, named for the part (#368). The structural renderer walks the parts,
# so `print [ch]` printed `[4313537872]` and `print [f]` reached cc — the two failures above, one
# level down. One case per kind of container the walk descends through, a member of each kind
# of identity, and a spelling of each kind of rendering; the sentence names the part and the
# whole, so a case that refused the whole for some other reason would not pass.
reject a-channel-in-a-list E4076 'a chan[int] is an identity rather than a value, and the language gives it no rendering — a list[chan[int]] renders by its parts' <<'EOF'
fn main() {
	ch := chan[int](1)

	print [ch]
}
EOF

reject a-function-value-deep-in-a-tuple E4076 'a fn(int) -> int is an identity rather than a value, and the language gives it no rendering — a (int, list[fn(int) -> int]) renders' <<'EOF'
fn twice(n: int) -> int {
	return n * 2
}

fn main() {
	g := twice

	print str((1, [g]))
}
EOF

reject a-channel-as-a-map-value E4076 'a map[str, chan[int]] renders by its parts' <<'EOF'
fn main() {
	m := {"a": chan[int](1)}

	print f"{m}"
}
EOF

reject a-channel-in-a-struct-field E4076 'a P renders by its parts' <<'EOF'
struct P {
	pub n: int
	pub c: chan[int]
}

fn main() {
	ch := chan[int](1)

	print P(1, ch).display()
}
EOF

reject a-channel-in-a-variant E4076 'a E renders by its parts' <<'EOF'
enum E {
	A(chan[int])
	B
}

fn main() {
	ch := chan[int](1)

	print E.A(ch)
}
EOF

# --- a build is one entry file ----------------------------------------------------
#
# docs/runtime/package.md: a build is an entry file and the modules its imports reach, so a
# stage that reads one entry refuses a second file and names it (cmd/build.zg one_entry_only).
# The second file is ill-formed on purpose: a stage that read it would refuse too, but not by
# naming it this way.
drv="$tmp/one-entry.d"
mkdir -p "$drv"
printf 'fn main() {\n\tprint 1\n}\n' >"$drv/main.zg"
printf 'pub fn other() {\n\tx: int = "no"\n}\n' >"$drv/second.zg"
for stage in tokens lib bin; do
	out=$(cd "$drv" && "$ZERG_ABS" build --emit "$stage" -o "$tmp/one-entry.$stage" main.zg second.zg 2>&1 >/dev/null)
	status=$?
	if [ $status -eq 0 ]; then
		echo "ACCEPTED  one-entry-$stage — \`--emit $stage\` exited 0 with a second file it never read"
		fail=$((fail + 1))
		continue
	fi
	case $out in
	*'`second.zg` would never be read'*) pass=$((pass + 1)) ;;
	*)
		echo "MESSAGE   one-entry-$stage — wanted the dropped file named, got: ${out%%$'\n'*}"
		fail=$((fail + 1))
		;;
	esac
done

if [ $fail -ne 0 ]; then
	echo "reject-check: $fail case(s) the compiler did not reject by itself"
	exit 1
fi
echo "reject-check: $pass ill-formed programs rejected by the compiler, none left to cc"
