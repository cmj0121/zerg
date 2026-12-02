#!/usr/bin/env bash
#
# ffi-link-check — `zerg build` links the C libraries a foreign binding calls, named on its
# command line and nowhere else (docs/runtime/ffi.md, "Linking a C library").
#
# Each case holds one promise of that section:
#
#   vendored + lib  a `.c` beside the entry is compiled and linked, and `-L`/`-l` find a static
#                   library this gate builds; the program calls one symbol from each and prints
#                   both answers, so a build that linked only one of them fails at the link.
#   buffer          a vendored `.c` fills a `mut &list[int]` in place and sums a `list[float]`
#                   it is lent read-only; the program prints what C wrote, read back as Zerg
#                   values, and a copy taken before the call, which the write must not reach.
#   missing lib     `-l` naming a library nowhere on the search path stops at
#                   `zerg: link failed`, AFTER the linker's own line naming that library.
#   missing symbol  the same program without its vendored `.c` stops the same way, after the
#                   linker's line naming the symbol nothing provided.
#   not linking     a link input on a stage that does not link is refused (exit 2) and that
#                   stage writes nothing, rather than dropping the library without a word.
#   doc sqlite      the chapter's own sqlite program, read out of docs/runtime/ffi.md with the
#                   output printed under it, is built with `-l sqlite3` and run. It needs a
#                   libsqlite3 to link: on macOS there always is one, and CI sets
#                   FFI_LINK_REQUIRE_SQLITE=1 on Linux; anywhere else a machine without one
#                   says SKIP by name rather than passing.
#
# The seed has no `import "ffi"` (src/bootstrap/README.md), so no case here asks it.

set -u

ZERG=${ZERG:-./bin/zerg}
CC=${CC:-cc}
DOC=${DOC:-docs/runtime/ffi.md}

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

pass=0
fail=0
cases=0

ok() { pass=$((pass + 1)); }
bad() {
	echo "$1"
	fail=$((fail + 1))
}

# --- fixtures ---------------------------------------------------------------------------

mkdir -p "$tmp/vendor" "$tmp/lib"
printf 'long c_triple(long x) { return 3 * x; }\n' >"$tmp/vendor/triple.c"
printf 'long c_twice(long x) { return 2 * x; }\n' >"$tmp/lib/twice.c"
if ! "$CC" -c -o "$tmp/lib/twice.o" "$tmp/lib/twice.c" || ! ar rcs "$tmp/lib/libzgtwice.a" "$tmp/lib/twice.o"; then
	echo "ffi-link-check: could not build the fixture library with $CC and ar" >&2
	exit 1
fi
cat >"$tmp/calls.zg" <<'EOF'
import "ffi"

unsafe {
	triple: fn (int) -> int = ffi.symbol("c_triple")
	twice: fn (int) -> int = ffi.symbol("c_twice")
}

fn main() {
	print unsafe { triple(14) }
	print unsafe { twice(20) }
}
EOF

# link_fails <name> <wants> <args...> — the build exits non-zero, the linker's own line
# carrying <wants> comes first, and `zerg: link failed` is the last line.
link_fails() {
	local name=$1 wants=$2 out status
	shift 2
	cases=$((cases + 1))
	out=$("$ZERG" build "$@" 2>&1)
	status=$?
	if [ $status -eq 0 ]; then
		bad "LINKED    $name — the build was meant to fail at the link and exited 0"
		return
	fi
	if [ "${out##*$'\n'}" != "zerg: link failed" ]; then
		bad "LAST LINE $name — wanted \`zerg: link failed\` last, got: ${out##*$'\n'}"
		return
	fi
	case ${out%$'\n'*} in
	*"$wants"*) ok ;;
	*) bad "LINKER    $name — no linker line naming \`$wants\` before it: ${out%%$'\n'*}" ;;
	esac
}

# --- vendored + lib ---------------------------------------------------------------------

cases=$((cases + 1))
if ! out=$("$ZERG" build -o "$tmp/calls" "$tmp/calls.zg" "$tmp/vendor/triple.c" -L "$tmp/lib" -l zgtwice 2>&1); then
	bad "BUILD     vendored + lib — did not build: ${out%%$'\n'*}"
elif ! got=$("$tmp/calls" 2>&1); then
	bad "RUN       vendored + lib — exited non-zero: ${got%%$'\n'*}"
elif [ "$got" != $'42\n40' ]; then
	bad "OUTPUT    vendored + lib — wanted 42 and 40, got: $(printf '%s' "$got" | tr '\n' ' ')"
else
	ok
fi

# --- buffer ------------------------------------------------------------------------------

cat >"$tmp/vendor/fill.c" <<'EOF'
#include <stddef.h>
#include <stdint.h>
int64_t c_fill(int64_t *out, size_t n, int64_t base) {
	for (size_t i = 0; i < n; i++) out[i] = base + (int64_t)(i * i);
	return (int64_t)n;
}
double c_sum(const double *xs, size_t n) {
	double s = 0;
	for (size_t i = 0; i < n; i++) s += xs[i];
	return s;
}
EOF
cat >"$tmp/fill.zg" <<'EOF'
import "ffi"

unsafe {
	fill: fn (mut &list[int], int) -> int = ffi.symbol("c_fill")
	sum: fn (list[float]) -> float = ffi.symbol("c_sum")
}

fn main() {
	mut squares: list[int] = [0, 0, 0, 0, 0]
	before := squares
	print unsafe { fill(squares, 100) }
	print squares
	print before
	print unsafe { sum([1.5, 2.25, 0.25]) }
}
EOF

cases=$((cases + 1))
if ! out=$("$ZERG" build -o "$tmp/fill" "$tmp/fill.zg" "$tmp/vendor/fill.c" 2>&1); then
	bad "BUILD     buffer — did not build: ${out%%$'\n'*}"
elif ! got=$("$tmp/fill" 2>&1); then
	bad "RUN       buffer — exited non-zero: ${got%%$'\n'*}"
elif [ "$got" != $'5\n[100, 101, 104, 109, 116]\n[0, 0, 0, 0, 0]\n4' ]; then
	bad "OUTPUT    buffer — wanted C's writes read back and the copy untouched, got: $(printf '%s' "$got" | tr '\n' ' ')"
else
	ok
fi

# --- the two ways a link fails ----------------------------------------------------------

link_fails "missing lib" zg_no_such_lib -o "$tmp/nolib" "$tmp/calls.zg" "$tmp/vendor/triple.c" -L "$tmp/lib" -l zgtwice -l zg_no_such_lib
link_fails "missing symbol" c_triple -o "$tmp/nosym" "$tmp/calls.zg" -L "$tmp/lib" -l zgtwice

# --- a stage that does not link ---------------------------------------------------------

for stage in c lib check; do
	cases=$((cases + 1))
	out=$("$ZERG" build --emit "$stage" -o "$tmp/stage-$stage" "$tmp/calls.zg" -l zgtwice 2>&1)
	status=$?
	if [ $status -ne 2 ]; then
		bad "STAGE     --emit $stage — a link input was not refused (exit $status): ${out%%$'\n'*}"
	elif [ -e "$tmp/stage-$stage" ]; then
		bad "STAGE     --emit $stage — refused, and still wrote $tmp/stage-$stage"
	else
		case $out in
		*"does not link"*) ok ;;
		*) bad "STAGE     --emit $stage — the refusal does not say why: ${out%%$'\n'*}" ;;
		esac
	fi
done

# --- the chapter's sqlite program -------------------------------------------------------

# The program is the ```zerg block under "### Linking a C library" that declares `fn main`,
# and what it prints is the ```text block after it.
extract() {
	awk -v want="$1" '
		/^### Linking a C library/ { in_sec = 1; next }
		in_sec && /^## / { exit }
		in_sec && /^```zerg$/ && !code_done { in_code = 1; next }
		in_sec && /^```text$/ && code_done && !text_done { in_text = 1; next }
		in_code && /^```$/ { in_code = 0; code_done = 1; next }
		in_text && /^```$/ { in_text = 0; text_done = 1; next }
		in_code && want == "code" { print }
		in_text && want == "text" { print }
	' "$DOC"
}
extract code >"$tmp/db.zg"
extract text >"$tmp/db.want"

sqlite_links() {
	printf 'int sqlite3_libversion_number(void);\nint main(void) { return sqlite3_libversion_number() < 0; }\n' >"$tmp/probe.c"
	"$CC" -o "$tmp/probe" "$tmp/probe.c" -lsqlite3 >/dev/null 2>&1
}

cases=$((cases + 1))
if ! grep -q 'fn main' "$tmp/db.zg" || ! grep -q 'sqlite3_open' "$tmp/db.zg" || [ ! -s "$tmp/db.want" ]; then
	bad "EXTRACT   doc sqlite — no sqlite program with its printed output under \"Linking a C library\" in $DOC"
elif ! sqlite_links; then
	if [ "$(uname -s)" = Darwin ] || [ "${FFI_LINK_REQUIRE_SQLITE:-}" = 1 ]; then
		bad "SQLITE    doc sqlite — $CC cannot link -lsqlite3 here, and this machine is required to"
	else
		echo "SKIP      doc sqlite — $CC cannot link -lsqlite3 on this machine (set FFI_LINK_REQUIRE_SQLITE=1 to fail)"
		cases=$((cases - 1))
	fi
elif ! out=$("$ZERG" build -o "$tmp/db" "$tmp/db.zg" -l sqlite3 2>&1); then
	bad "BUILD     doc sqlite — did not build with -l sqlite3: ${out%%$'\n'*}"
elif ! got=$("$tmp/db" 2>&1); then
	bad "RUN       doc sqlite — exited non-zero: ${got%%$'\n'*}"
elif [ "$got" != "$(cat "$tmp/db.want")" ]; then
	bad "OUTPUT    doc sqlite — printed something other than the chapter says: $(printf '%s' "$got" | tr '\n' ' ')"
else
	ok
fi

# A FLOOR under the cases, so a harness that stopped reaching them cannot pass on none.
if [ "$cases" -lt 7 ]; then
	echo "ffi-link-check: ran $cases case(s), below the floor of 7" >&2
	exit 1
fi

if [ $fail -ne 0 ]; then
	echo "ffi-link-check: $fail of $((pass + fail)) case(s) failed"
	exit 1
fi
echo "ffi-link-check: $pass link case(s) hold"
