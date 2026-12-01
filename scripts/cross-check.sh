#!/usr/bin/env bash
#
# cross-check — `zerg build --target` builds for a platform that is not the host.
#
# The emitted C is the same C for every platform: what a target changes is the DRIVER's half —
# which C compiler runs, what it is told, and which of the runtime's platform leaves (the
# context switch, the thread backend) reach the link line. So the assertion is about the
# binary that comes out, read by `file`: built for the host's OTHER architecture on the same
# system, it has to BE that architecture. A driver that ignored `--target` would hand back a
# host binary with a success status, and the host build beside it is what makes that case
# visible — the two must differ, so the check cannot pass by both being the host.
#
# The two builds share one cache, host first. A key that did not name the target would hand
# the cross build the host's objects, and the link — or the `file` line — would say so.
#
# The other platform is the host's other architecture, because that is the one each CI runner
# reaches with a compiler it has: clang on macOS builds the other Mach-O architecture with the
# SDK it ships, and on Linux the GNU cross compiler is one package. A missing compiler FAILS
# this gate rather than skipping it: a skipped assertion is green exactly where it was never
# asked.
#
# And a triple the driver has no leaves for is refused by name, before cc is reached — as is a
# target whose compiler has no C library for it.
set -euo pipefail

ZERG=${ZERG:-./bin/zerg}
if [[ ! -x "$ZERG" ]]; then
	printf 'cross-check: %s is not built — run `make build` first\n' "$ZERG" >&2
	exit 1
fi

os=$(uname -s)
arch=$(uname -m)
case "$os/$arch" in
Darwin/arm64)
	target=x86_64-darwin host_re='arm64' cross_re='x86_64' other=aarch64-linux
	;;
Darwin/x86_64)
	target=aarch64-darwin host_re='x86_64' cross_re='arm64' other=aarch64-linux
	;;
Linux/x86_64)
	target=aarch64-linux host_re='x86-64' cross_re='aarch64' other=x86_64-darwin
	;;
Linux/aarch64)
	target=x86_64-linux host_re='aarch64' cross_re='x86-64' other=x86_64-darwin
	;;
*)
	printf 'cross-check: no cross target is written down for %s/%s\n' "$os" "$arch" >&2
	exit 1
	;;
esac

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

# A coroutine and a channel, so the context switch and the thread backend — the two leaves a
# target picks — are reached by the program and not merely linked.
cat >"$tmp/p.zg" <<'EOF'
fn send(out: chan[int]<-) {
	out <- 42
}

fn main() {
	ch := chan[int]()
	spawn send(ch)
	print (<-ch) ?? 0
}
EOF

fail=0
export ZERG_CACHE="$tmp/cache"
unset ZERG_TARGET_CC

if ! "$ZERG" build "$tmp/p.zg" -o "$tmp/host" >"$tmp/host.log" 2>&1; then
	printf 'cross-check: the host build failed\n' >&2
	cat "$tmp/host.log" >&2
	exit 1
fi
if ! "$ZERG" build --target "$target" "$tmp/p.zg" -o "$tmp/cross" >"$tmp/cross.log" 2>&1; then
	printf 'cross-check: `zerg build --target %s` failed\n' "$target" >&2
	cat "$tmp/cross.log" >&2
	exit 1
fi

host_file=$(file -b "$tmp/host")
cross_file=$(file -b "$tmp/cross")
if ! grep -q -- "$host_re" <<<"$host_file"; then
	printf 'cross-check: the host build is not %s: %s\n' "$host_re" "$host_file" >&2
	fail=1
fi
if ! grep -q -- "$cross_re" <<<"$cross_file"; then
	printf 'cross-check: --target %s built something else: %s\n' "$target" "$cross_file" >&2
	fail=1
fi
if grep -q -- "$host_re" <<<"$cross_file"; then
	printf 'cross-check: --target %s built for the host: %s\n' "$target" "$cross_file" >&2
	fail=1
fi

# Refused by name, with the usage status, and not by cc.
set +e
"$ZERG" build --target riscv64-linux "$tmp/p.zg" -o "$tmp/nope" >"$tmp/nope.log" 2>&1
st=$?
set -e
if [[ $st -ne 2 ]] || ! grep -q 'unknown target `riscv64-linux`' "$tmp/nope.log"; then
	printf 'cross-check: an unknown target was not refused by name (exit %s):\n' "$st" >&2
	cat "$tmp/nope.log" >&2
	fail=1
fi
if [[ -e "$tmp/nope" ]]; then
	printf 'cross-check: an unknown target still wrote a binary\n' >&2
	fail=1
fi

# A target on the OTHER system is one this runner has no C library for — clang finds no
# headers, or there is no compiler at all — and that is refused by name too, never reported by
# cc against the emitted C.
set +e
"$ZERG" build --target "$other" "$tmp/p.zg" -o "$tmp/other" >"$tmp/other.log" 2>&1
st=$?
set -e
if [[ $st -ne 2 ]] || ! grep -q "^zerg: .*target \`$other\`" "$tmp/other.log" || grep -q 'error:' "$tmp/other.log"; then
	printf 'cross-check: a target with no C library was not refused by name (exit %s):\n' "$st" >&2
	cat "$tmp/other.log" >&2
	fail=1
fi

if [[ $fail -ne 0 ]]; then
	exit 1
fi
printf 'cross-check: OK — %s built a %s binary beside the host build, and an unknown or unbuildable target is refused\n' "$target" "$cross_re"
