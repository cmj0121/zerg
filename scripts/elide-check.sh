#!/usr/bin/env bash
#
# elide-check — a counted loop drops the `xs[i]` checks it proves, and only those.
#
# docs/code/collections.md#checks-a-loop-proves states the rule: inside `for i in <literal>..hi`,
# a read `xs[i]` of an immutable list bound before the loop needs no check when `hi` is
# `xs.len()`, and is guarded once ahead of the loop otherwise — the body is written twice, and the
# copy that runs when the guard fails keeps every check. Nothing about the answer may change, so
# this gate holds both halves:
#
#   THE BENCHMARK. A dot product, `--emit c`: the copy the guard selects has no `zrt_list_at_ref`
#   left in it, the other copy still checks, and the program, built with `--release`, gives the
#   answer. A floor: exactly one guarded copy must be found, so an emitter that stops versioning
#   fails here instead of passing on nothing.
#
#   THE NEAR MISSES. Each program is one step away from the proof — a shorter second list, an
#   inclusive or open range, a `mut` list, `xs[i + 1]`, a shadowing binding, a non-literal start, a
#   body holding a loop, a bound that is not a length — and must print what it printed before and then
#   raise `IndexError` from the same read. An elision that reached one of them would read past the
#   end instead of raising.
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ZERG=${ZERG:-"$ROOT/bin/zerg"}
tmp=$(mktemp -d) || exit 2
trap 'rm -rf "$tmp"' EXIT

fail=0
note() {
	printf 'elide: %s\n' "$1" >&2
	fail=1
}

# --- the benchmark --------------------------------------------------------------------------
cat >"$tmp/dot.zg" <<'EOF'
fn dot(xs: list[int], ys: list[int]) -> int {
	mut s := 0
	for i in 0..xs.len() {
		s = s + xs[i] * ys[i]
	}
	return s
}

fn main() {
	mut xs: list[int] = []
	mut ys: list[int] = []
	for i in 0..100000 {
		xs.append(i % 7)
		ys.append(i % 5)
	}
	mut t := 0
	for r in 0..20 {
		t = t + dot(xs, ys)
	}
	print t
}
EOF

if ! "$ZERG" build --emit c -o "$tmp/dot.c" "$tmp/dot.zg" 2>"$tmp/dot.err"; then
	note "the dot product did not emit: $(cat "$tmp/dot.err")"
else
	# the function's body, from its definition to the closing brace at column 0
	sed -n '/^int64_t zg_dot(zrt_list zg_xs, zrt_list zg_ys) {$/,/^}$/p' "$tmp/dot.c" >"$tmp/fn.c"
	guards=$(grep -c 'if (zgt_hi <= (int64_t)zrt_list_len(&(zg_ys)))' "$tmp/fn.c")
	if [ "$guards" != 1 ]; then
		note "zg_dot holds $guards guarded copies of its loop, and the floor is exactly 1"
	else
		awk '/if \(zgt_hi <= /{c=1; next} /^ *} else {$/{c=2; next} c==1{print > F} c==2{print > S}' \
			F="$tmp/fast.c" S="$tmp/slow.c" "$tmp/fn.c"
		grep -q 'for (int64_t zg_i' "$tmp/fast.c" || note "the guarded copy of zg_dot holds no loop"
		n=$(grep -c 'zrt_list_at_ref' "$tmp/fast.c")
		[ "$n" = 0 ] || note "the guarded copy of zg_dot still checks an index on $n line(s)"
		grep -q 'zrt_list_at_ref(&(zg_ys), zg_i)' "$tmp/slow.c" ||
			note "the unguarded copy of zg_dot no longer checks ys[i]"
	fi
fi

if ! "$ZERG" build --release -o "$tmp/dot" "$tmp/dot.zg" 2>"$tmp/dot.err"; then
	note "the dot product did not build with --release: $(cat "$tmp/dot.err")"
else
	got=$("$tmp/dot")
	[ "$got" = 12000000 ] || note "the dot product answered '$got', not 12000000"
fi

# --- the near misses ------------------------------------------------------------------------
# near <name> <expected stdout, one line per value, `|`-separated> <main's body> <functions>
near() {
	name=$1
	want=$(printf '%s' "$2" | tr '|' '\n')
	printf '%s\n\nfn main() {\n\t%s\n}\n' "$4" "$3" >"$tmp/$name.zg"
	if ! "$ZERG" build -o "$tmp/$name" "$tmp/$name.zg" 2>"$tmp/$name.err"; then
		note "$name did not build: $(cat "$tmp/$name.err")"
		return
	fi
	"$tmp/$name" >"$tmp/$name.out" 2>"$tmp/$name.err"
	rc=$?
	[ "$rc" != 0 ] || note "$name exited 0, and it reads past the end of a list"
	grep -q '^IndexError: index out of range' "$tmp/$name.err" || note "$name raised no IndexError: $(cat "$tmp/$name.err")"
	[ "$(cat "$tmp/$name.out")" = "$want" ] || note "$name printed '$(tr '\n' '|' <"$tmp/$name.out")', not '$2'"
	cases=$((cases + 1))
}
cases=0

near shorter '0|1|2' 'print dot([1, 2, 3], [4, 5])' 'fn dot(xs: list[int], ys: list[int]) -> int {
	mut s := 0
	for i in 0..xs.len() {
		print i
		s = s + xs[i] * ys[i]
	}
	return s
}'

near inclusive '1|2' 'f([1, 2])' 'fn f(xs: list[int]) {
	for i in 0..=xs.len() {
		print xs[i]
	}
}'

near mutable '1' 'f()' 'fn f() {
	mut xs := [1, 2, 3, 4]
	for i in 0..xs.len() {
		print xs[i]
		xs = [9]
	}
}'

near ahead '2' 'f([1, 2])' 'fn f(xs: list[int]) {
	for i in 0..xs.len() {
		print xs[i + 1]
	}
}'

near shadowed '7' 'f([1, 2, 3])' 'fn f(xs: list[int]) {
	for i in 0..xs.len() {
		xs := [7]
		print xs[i]
	}
}'

near rebound '' 'f([1, 2])' 'fn f(xs: list[int]) {
	for i in 0..xs.len() {
		o: int? = 9
		if i := o {
			print xs[i]
		}
	}
}'

near start '' 'f([1, 2], 0 - 1)' 'fn f(xs: list[int], k: int) {
	for i in k..xs.len() {
		print xs[i]
	}
}'

near nested '0|5|0' 'f([1, 2, 3], [5])' 'fn f(xs: list[int], ys: list[int]) {
	for i in 0..xs.len() {
		for j in 0..1 {
			print j
		}
		print ys[i]
	}
}'

near open '1|2' 'f([1, 2])' 'fn f(ys: list[int]) {
	for i in 0.. {
		print ys[i]
	}
}'

near bound '1|2' 'f([1, 2], 3)' 'fn f(xs: list[int], n: int) {
	for i in 0..n {
		print xs[i]
	}
}'

[ "$cases" -ge 10 ] || note "only $cases near misses ran, and the floor is 10"

if [ "$fail" != 0 ]; then
	echo "elide: FAIL" >&2
	exit 1
fi
echo "elide: the dot product's guarded loop checks nothing; $cases near misses still raise IndexError"
