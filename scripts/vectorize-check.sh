#!/usr/bin/env bash
#
# vectorize — a dot product built with `--release` runs at the speed of the same loop in C.
#
# docs/tooling/build.md#vectorization states the route: Zerg has no vector type and no intrinsics,
# and a loop is vectorized by cc at `-O2`, as the same loop written in C would be. That holds only
# while the C a counted loop lowers to is the loop C would have written, so this gate holds both:
#
#   THE SHAPE. A dot product over `list[float]`, `--emit c`: the copy of the loop the length guard
#   selects calls nothing in the runtime — no index check, no overflow check — so cc sees a plain
#   multiply-add over two arrays. This half is the same on every architecture. A floor: exactly
#   one guarded copy must be found, so an emitter that stops versioning fails here instead of
#   passing on nothing.
#
#   THE SPEED. One `--release` program times each Zerg kernel against its C twin, a vendored `.c`
#   compiled by the same cc with the same flags, so the two differ only in the language they were
#   written in. The pairs are interleaved and each keeps its best of several rounds, which makes the
#   ratio robust to a machine shared with other builds; a Zerg kernel slower than RATIO times its C
#   twin fails. Each pair must also give its twin's answer. A floor: every pair the program declares
#   must be reported, so a program that stops timing one fails instead of passing on fewer.
#
# A checked `+` or `*` raises OverflowError, which C's does not, so the integer pair uses the
# wrapping `+%` and `*%` — the operators that compute what C computes.
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ZERG=${ZERG:-"$ROOT/bin/zerg"}
RATIO=${RATIO:-1.5}
tmp=$(mktemp -d) || exit 2
trap 'rm -rf "$tmp"' EXIT

fail=0
note() {
	printf 'vectorize: %s\n' "$1" >&2
	fail=1
}

mkdir -p "$tmp/bench"
cat >"$tmp/bench/dot.zg" <<'EOF'
import (
	"ffi"
	"time"
)

unsafe {
	c_dot_float: fn (list[float], list[float]) -> float = ffi.symbol("c_dot_float")
	c_dot_wrap: fn (list[int], list[int]) -> int = ffi.symbol("c_dot_wrap")
}

fn dot_float(xs: list[float], ys: list[float]) -> float {
	mut s := 0.0
	for i in 0..xs.len() {
		s = s + xs[i] * ys[i]
	}
	return s
}

fn dot_wrap(xs: list[int], ys: list[int]) -> int {
	mut s := 0
	for i in 0..xs.len() {
		s = s +% xs[i] *% ys[i]
	}
	return s
}

fn main() {
	mut fx: list[float] = []
	mut fy: list[float] = []
	mut ix: list[int] = []
	mut iy: list[int] = []
	for i in 0..4096 {
		fx.append(float(i % 7) * 0.5)
		fy.append(float(i % 5) * 0.25)
		ix.append(i % 7)
		iy.append(i % 5)
	}
	reps := 4000
	mut zf := 1 << 62
	mut cf := 1 << 62
	mut zw := 1 << 62
	mut cw := 1 << 62
	mut zfa := 0.0
	mut cfa := 0.0
	mut zwa := 0
	mut cwa := 0
	for round in 0..7 {
		t0 := time.monotonic()
		for r in 0..reps {
			zfa = zfa + dot_float(fx, fy)
		}
		t1 := time.monotonic()
		for r in 0..reps {
			cfa = cfa + unsafe { c_dot_float(fx, fy) }
		}
		t2 := time.monotonic()
		for r in 0..reps {
			zwa = zwa +% dot_wrap(ix, iy)
		}
		t3 := time.monotonic()
		for r in 0..reps {
			cwa = cwa +% unsafe { c_dot_wrap(ix, iy) }
		}
		t4 := time.monotonic()
		if t1 - t0 < zf {
			zf = t1 - t0
		}
		if t2 - t1 < cf {
			cf = t2 - t1
		}
		if t3 - t2 < zw {
			zw = t3 - t2
		}
		if t4 - t3 < cw {
			cw = t4 - t3
		}
	}
	print f"pair float {zf} {cf} {zfa == cfa}"
	print f"pair wrap {zw} {cw} {zwa == cwa}"
}
EOF

cat >"$tmp/bench/dot_c.c" <<'EOF'
#include <stddef.h>
#include <stdint.h>

double c_dot_float(const double *x, size_t n, const double *y, size_t m) {
	(void)m;
	double s = 0;
	for (size_t i = 0; i < n; i++) {
		s += x[i] * y[i];
	}
	return s;
}

int64_t c_dot_wrap(const int64_t *x, size_t n, const int64_t *y, size_t m) {
	(void)m;
	uint64_t s = 0;
	for (size_t i = 0; i < n; i++) {
		s += (uint64_t)x[i] * (uint64_t)y[i];
	}
	return (int64_t)s;
}
EOF

# --- the shape ------------------------------------------------------------------------------
if ! "$ZERG" build --emit c -o "$tmp/dot.c" "$tmp/bench/dot.zg" 2>"$tmp/dot.err"; then
	note "the dot product did not emit: $(cat "$tmp/dot.err")"
else
	sed -n '/^double zg_dot_float(zrt_list zg_xs, zrt_list zg_ys) {$/,/^}$/p' "$tmp/dot.c" >"$tmp/fn.c"
	guards=$(grep -c 'if (zgt_hi <= (int64_t)zrt_list_len(&(zg_ys)))' "$tmp/fn.c")
	if [ "$guards" != 1 ]; then
		note "zg_dot_float holds $guards guarded copies of its loop, and the floor is exactly 1"
	else
		awk '/if \(zgt_hi <= /{c=1; next} /^ *} else {$/{c=0} c==1{print}' "$tmp/fn.c" >"$tmp/fast.c"
		grep -q 'for (int64_t zg_i' "$tmp/fast.c" || note "the guarded copy of zg_dot_float holds no loop"
		calls=$(grep -v '^#line' "$tmp/fast.c" | grep -v 'ZRT_AT(' | grep -oE 'zrt_[a-z0-9_]+\(' | sort -u | tr '\n' ' ')
		[ -z "$calls" ] || note "the guarded copy of zg_dot_float calls the runtime ($calls), and cc cannot vectorize a call"
	fi
fi

# --- the speed ------------------------------------------------------------------------------
if ! "$ZERG" build --release -o "$tmp/dot" "$tmp/bench/dot.zg" "$tmp/bench/dot_c.c" 2>"$tmp/dot.err"; then
	note "the dot product did not build with --release: $(cat "$tmp/dot.err")"
else
	"$tmp/dot" >"$tmp/dot.out" 2>"$tmp/dot.err" || note "the dot product exited non-zero: $(cat "$tmp/dot.err")"
	declared=$(grep -c '^fn dot_' "$tmp/bench/dot.zg")
	pairs=0
	summary=""
	while read -r tag name zns cns same; do
		[ "$tag" = pair ] || continue
		pairs=$((pairs + 1))
		[ "$same" = true ] || note "the $name pair disagrees with its C twin"
		r=$(awk -v z="$zns" -v c="$cns" 'BEGIN { if (c <= 0) print "inf"; else printf "%.2f", z / c }')
		awk -v r="$r" -v m="$RATIO" 'BEGIN { exit !(r != "inf" && r + 0 <= m + 0) }' ||
			note "the $name dot product took $r times its C twin's time, and the ceiling is $RATIO"
		summary="$summary $name ${r}x"
	done <"$tmp/dot.out"
	[ "$pairs" = "$declared" ] || note "$pairs pairs were timed, and the program declares $declared kernels"
fi

if [ "$fail" != 0 ]; then
	echo "vectorize: FAIL" >&2
	exit 1
fi
echo "vectorize: the guarded loop calls nothing; against C:$summary"
