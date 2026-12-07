#!/usr/bin/env bash
#
# test-runner-check — the runner can see a test that fails, on both of the paths it has.
#
# A TEST RUNNER THAT CANNOT DETECT A FAILING TEST IS THE ULTIMATE GATE THAT MEASURES
# NOTHING. Every other gate in this repository asks the compiler a question; this one asks
# the thing that will be asking the questions from now on, and it has to be asked in the one
# direction that is hard to fake: a run must go RED for a test that does not hold, and it
# must go red for each of the ways a test can fail to hold, not just the tidy one.
#
# THERE ARE TWO PATHS AND BOTH ARE MEASURED. `zerg test` runs a package's tests as
# coroutines in one process, and re-runs whatever that process did not get back from one
# process each. The two are chosen by the runner and not by the caller, so a fixture picks
# which one it exercises by picking what its tests DO:
#
#   the spawn path — a `guard` around a coroutine contains it
#     pass      a test that holds                 reported `ok`
#     fail      an assertion that does not hold   reported FAIL with the message
#     skip      `ctx.skip(reason)`                reported SKIP with the reason, counted apart
#     abort     an uncaught `IndexError`          reported CRASH — and the tests after it run,
#                                                 in the SAME process, which is the whole
#                                                 claim: no NOTE line for that file
#
# FAIL AND CRASH ARE TWO VERDICTS, and which one a test gets is the ERROR'S KIND: `assert`
# raises AssertionError and nothing else does, so a claim that did not hold is a FAIL and
# anything else that reached the top of the body is a program that fell over. Reporting the
# second as a failed assertion sends the reader looking for an assertion that is not there.
#
#   the fallback path — the process itself went, so a process each is the only way back
#     crash     a test that overflows its stack   reported CRASH, attributed to that test
#     exit      a test that calls `os.exit(0)`    NOT counted as passing: it did not finish,
#                                                 and its exit status is a passing test's
#     after     a test declared after both        still runs, and reports `ok`
#     said      the report SAYS the strategy changed — a run that quietly ran half of itself
#               another way is a run whose result nobody can interpret
#
#   the fixtures — a test declares what it needs and the framework builds it
#     once      two tests sharing one fixture      both see build 1, asserted from inside
#     chain     `schema` is built from `db`        the test names only `schema` and gets it
#     reverse   setup outermost, teardown inner    the whole sequence, not four greps
#     survives  a test fails under a fixture       the level runs on and the teardown still runs
#     broken    a fixture that raises              every test needing it FAILS, by name and reason
#     inherited `fixtures_test.zg` two levels up   available below, and its copy taken away after
#     rebuilt   the fallback re-runs one test      it stands that test's fixtures up again
#     refused   no such fixture / a circle / a type that is not what the fixture produces —
#               each reported with a place BEFORE anything runs, and nothing runs
#
#   none    a directory with no test in it     exit 3, and it SAYS so rather than printing
#                                              nothing — a silent run that found nothing is
#                                              indistinguishable from one where all passed,
#                                              and 3 is told from the 2 a bad path gets
#   skips   a package that only passes and skips   exit 0: a skip is not a failure
#
#   the path it is GIVEN, and what a declaration is found by
#     file      `zerg test <file.zg>`             runs the package that file is in, and only
#                                                 that one — the commonest thing anybody asks
#                                                 a runner for, and it used to answer "no
#                                                 tests" about a file holding three
#     anywhere  a `#[test]` in an ordinary file   runs, wherever it is written, while `zerg
#                                                 lint` goes on warning (L601) that it SHIPS.
#                                                 Both, not one
#     returns   a `#[test]` declaring `-> T`      refused with a place, and nothing in its
#                                                 package runs: the value would be dropped,
#                                                 and it was reported `ok`
#     stdlib    a project's own `stdlib/`         is the project's, however the path is
#                                                 spelled: the standard library is a
#                                                 directory, not a name
#
# The fixtures live here rather than in the tree for the reason refuse-check's cases do: a
# package checked into the repository is a package every other gate then has to know about —
# `fmt-self` would format it, `treesitter` would parse it, `examples` would try to run it —
# and a fixture whose whole point is that it FAILS has no business on any of those lists.
#
# A FLOOR under the assertion count, for the reason every negative assertion here has one: a
# script that stops making assertions makes none of them fail.
set -u

ZERG=${ZERG:-./bin/zerg}

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

pass=0
fail=0

# say <what> <status> — record one assertion. The status is the shell's own, so a claim is
# written as the command that decides it followed by `say "..." $?`.
say() {
	if [ "$2" -eq 0 ]; then
		pass=$((pass + 1))
	else
		printf 'test-runner: %s\n' "$1" >&2
		fail=$((fail + 1))
	fi
}

# --- the fixture package ---------------------------------------------------------------

mkdir -p "$tmp/pkg/lib" "$tmp/pkg/edge" "$tmp/none/quiet" "$tmp/skips/plat"

# lib — everything the in-process path is supposed to contain. `twice` is module-private and
# the test calls it with no import and no `pub`, which is the white-box position
# docs/runtime/package.md describes: a test file is a file OF the module, so there is nothing
# to grant it.
cat >"$tmp/pkg/lib/lib.zg" <<'EOF'
fn twice(n: int) -> int {
	return n * 2
}

pub fn thrice(n: int) -> int {
	return twice(n) + n
}
EOF

# THE PARAMETER LIST IS PART OF THE FIXTURE. `test_twice_holds` takes no parameter at all and
# `test_knows_its_name` takes a context, in one file, because the runner writes the call from
# the SIGNATURE — a runner that got that wrong would fail to compile one of the two.
#
# `test_reads_off_the_end` is second-to-last on purpose: an uncaught abort inside a coroutine
# is caught by the `guard` around it, so the test after it runs in the SAME process, and the
# absence of a NOTE line for this file is what says so.
cat >"$tmp/pkg/lib/lib_test.zg" <<'EOF'
import (
	"testing"
)

#[test]
fn test_twice_holds(ctx: testing.Context) {
	ctx.log("a note from a test that passes")
	assert twice(21) == 42
}

#[test]
fn test_knows_its_name(ctx: testing.Context) {
	assert ctx.name() == "test_knows_its_name"
}

#[test]
fn test_thrice_does_not(ctx: testing.Context) {
	ctx.log("thrice(2) is twice(2) + 2")
	assert thrice(2) == 7
}

#[test]
fn test_not_on_this_platform(ctx: testing.Context) {
	ctx.skip("not on this platform")
	assert false
}

#[test]
fn test_reads_off_the_end() {
	xs: list[int] = []
	print xs[9]
}

#[test]
fn test_after_the_abort() {
	assert true
}
EOF

# edge — the two that no `guard` and no coroutine can contain, because they end the PROCESS.
# The ORDER matters and is the assertion: the stack overflow is FIRST, so `test_c_after_the_end`
# reporting `ok` is the proof that the fallback re-ran the remainder rather than giving up at
# the first death.
cat >"$tmp/pkg/edge/edge.zg" <<'EOF'
fn deep(n: int) -> int {
	return n if n == 0

	return deep(n + 1) + 1
}

pub fn plunge() -> int {
	return deep(1)
}
EOF

cat >"$tmp/pkg/edge/edge_test.zg" <<'EOF'
import (
	"os"
	"testing"
)

#[test]
fn test_a_overflows_the_stack() {
	print plunge()
}

#[test]
fn test_b_exits_early() {
	os.exit(0)
	print 1
}

#[test]
fn test_c_after_the_end() {
	assert true
}
EOF

# none — a module with sources and no test file at all.
cat >"$tmp/none/quiet/quiet.zg" <<'EOF'
pub fn one() -> int {
	return 1
}
EOF

# skips — a package where nothing fails and something did not apply. A run of it must exit 0:
# a skip is not a failure, and a runner that treated it as one would make "this does not run
# here" the same as "this is broken".
cat >"$tmp/skips/plat/plat_test.zg" <<'EOF'
import (
	"testing"
)

#[test]
fn test_holds() {
	assert true
}

#[test]
fn test_elsewhere(ctx: testing.Context) {
	ctx.skip("only on the other platform")
}
EOF

# --- the run ------------------------------------------------------------------------------

before=$(ls "$tmp/pkg/lib" "$tmp/pkg/edge")

out=$("$ZERG" test "$tmp/pkg" 2>&1)
status=$?
printf '%s\n' "$out" >"$tmp/out"

[ "$status" -ne 0 ]
say "a run holding a failing test exited 0" $?

# --- the spawn path ------------------------------------------------------------------------

# 1. the passing test, and the two signatures. `test_twice_holds` takes a context and
#    `test_after_the_abort` takes nothing; both must be called, so both must be `ok`.
grep -qE '^  ok    test_twice_holds$' "$tmp/out"
say "the passing test is not reported \`ok\`" $?

grep -qE '^  ok    test_after_the_abort$' "$tmp/out"
say "a test declared with no parameter was not called" $?

# 2. the context knows which test it is. Asserted from INSIDE the test — `ctx.name()`
#    compared against the literal name — so a runner that handed every test the same context
#    goes red here and nowhere else.
grep -qE '^  ok    test_knows_its_name$' "$tmp/out"
say "\`ctx.name()\` did not answer the test's own name" $?

# 3. the failing assertion — the verdict AND the message, because a FAIL that does not say
#    what went wrong sends the reader back to the source to guess.
grep -qE '^  FAIL  test_thrice_does_not$' "$tmp/out"
say "the failing assertion is not reported FAIL" $?

# the message the KEYWORD writes, and all three of the things it says: where the claim was
# written, the claim as it was written, and the value of the operand that made it false. A
# function could say none of them — `assert_eq` reported `2 != 3` and no position at all —
# so each is asserted rather than the line as a whole.
grep -qE '^        lib_test\.zg:[0-9]+  assert thrice\(2\) == 7$' "$tmp/out"
say "the failure does not say where the claim was written, or what it was" $?

grep -qE '^          thrice\(2\) = 6$' "$tmp/out"
say "the failure does not say what the operand actually was" $?

# 4. a note is shown for the test that FAILED and for no other. Both halves are the rule —
#    `ctx.log` that always prints is a debug print with a longer name.
grep -qF 'thrice(2) is twice(2) + 2' "$tmp/out"
say "a failing test's \`ctx.log\` note was not shown" $?

grep -qF 'a note from a test that passes' "$tmp/out"
[ $? -ne 0 ]
say "a passing test's \`ctx.log\` note was shown — a note is for explaining a failure" $?

# 5. the skip: its own verdict, its reason on the line, and NOT a failure.
grep -qE '^  SKIP  test_not_on_this_platform +not on this platform$' "$tmp/out"
say "\`ctx.skip\` is not reported SKIP with its reason" $?

grep -qE '^  (FAIL |CRASH) test_not_on_this_platform$' "$tmp/out"
[ $? -ne 0 ]
say "a skipped test was reported as a failure" $?

# 6. an uncaught abort IN THE COROUTINE: contained, reported, and the tests after it run in
#    the same process. The NOTE line is what the fallback prints when it has to take over, so
#    its ABSENCE for this file is the claim that no process died here.
#
#    IT IS A CRASH AND NOT A FAIL, which is the other half of the verdict rule: nothing here
#    made a claim, so there is no failed assertion to send a reader looking for. Asserted as
#    the ABSENCE of a FAIL line too, since a runner that reported both would satisfy the
#    positive half on its own.
grep -qE '^  CRASH test_reads_off_the_end$' "$tmp/out"
say "an uncaught abort inside a test is not reported as that test crashing" $?

grep -qE '^  FAIL  test_reads_off_the_end$' "$tmp/out"
[ $? -ne 0 ]
say "an abort that made no claim was reported as a failed assertion" $?

# the message must be a REPORT line — indented under the verdict — and not merely present
# in the captured output: the runtime prints an uncaught abort on stderr on its way past, so
# a plain search for the text passes even when the report itself said nothing
grep -qE '^        index out of range$' "$tmp/out"
say "the abort's own message did not reach the report" $?

awk '/lib_test.zg/{f=1} f&&/NOTE/{found=1} END{exit found?1:0}' "$tmp/out"
say "the file whose worst test merely aborted still fell back to one process per test" $?

# --- the fallback path ---------------------------------------------------------------------

# 7. the stack overflow, attributed to the test that caused it rather than to the run.
grep -qE '^  CRASH test_a_overflows_the_stack$' "$tmp/out"
say "a test that overflows its stack is not reported as a crash" $?

# 8. `os.exit(0)` is not a pass. Asserted as the ABSENCE of an ok line as well as the
#    presence of a FAIL one: the failure this fixture exists for is the runner reading the
#    process's status, and a status of 0 is what it would have read.
grep -qE '^  ok    test_b_exits_early$' "$tmp/out"
[ $? -ne 0 ]
say "a test that called \`os.exit(0)\` was counted as passing" $?

grep -qE '^  FAIL  test_b_exits_early$' "$tmp/out"
say "a test that exited early is not reported as a failure" $?

# 9. the tests after them still run — the whole reason the isolated path was kept.
grep -qE '^  ok    test_c_after_the_end$' "$tmp/out"
say "a test declared after the two that end the process did not run" $?

# 10. and the report SAYS the strategy changed, exactly once — for the file that needed it.
grep -qE '^  NOTE  the in-process run ended here' "$tmp/out"
say "the report did not say that the run fell back to one process per test" $?

[ "$(grep -cE '^  NOTE  ' "$tmp/out")" -eq 1 ]
say "the fallback note appears for a file that did not need it" $?

# --- the summary ---------------------------------------------------------------------------

# 11. the counts, and the grouping. The summary is the line a person reads, and it is the one
#     place the whole run is stated in numbers — with the skip counted APART from both, since
#     a suite whose skips are passes goes green on a platform where none of it ran.
grep -qE '^4 passed, 4 failed, 1 skipped, 0 timed out$' "$tmp/out"
say "the summary does not count 4 passed, 4 failed, 1 skipped and 0 timed out" $?

grep -qF 'lib/lib_test.zg' "$tmp/out"
say "the report does not name the file its tests came from" $?

# 12. nothing left behind. The driver is written INTO the package — that is what puts it in
#     the module's scope — so a run that does not take it away leaves a `fn main` in somebody's
#     source directory.
after=$(ls "$tmp/pkg/lib" "$tmp/pkg/edge")
[ "$before" = "$after" ]
say "the run left a generated file behind in the package" $?

# 13. a directory with no test in it: it SAYS so, and it says so in the STATUS.
#
#     A RUN THAT FOUND NOTHING IS NOT A RUN THAT PASSED. Rename a directory, move a suite,
#     edit a glob, or mistype a path into a CI line, and a runner answering 0 leaves the board
#     green forever while running nothing — this repository's own sentence for it is that a
#     gate measuring nothing looks like a gate finding nothing. The sentence alone does not
#     close it, because the reader of a CI line is a shell, so 3 is asserted here.
#
#     3 AND NOT 2, asserted as the exact number rather than as "non-zero": 2 is already "the
#     command was wrong" — no such path, a `--only` that matched nothing — and a gate that
#     accepted either could not tell a search that found nothing from a command line nobody
#     can run.
none=$("$ZERG" test "$tmp/none" 2>&1)
status=$?

[ "$status" -eq 3 ]
say "a tree with no test in it did not exit 3 — a run that found nothing is not a run that passed" $?

printf '%s\n' "$none" | grep -qF 'no tests'
say "a tree with no test in it said nothing — a silent run is indistinguishable from one where everything passed" $?

# and the two non-zero answers are TOLD APART. A path that is not there is a command nobody
# can run; a path that is there and holds no test is a tree to go and look at.
"$ZERG" test "$tmp/none/nosuchdir" >/dev/null 2>&1
[ $? -eq 2 ]
say "a path that does not exist did not exit 2 — a bad command line and an empty search are not one answer" $?

# 14. a skip is not a failure, said in the one place it decides something: the exit status.
skips=$("$ZERG" test "$tmp/skips" 2>&1)
status=$?

[ "$status" -eq 0 ]
say "a run whose only non-pass was a skip exited non-zero" $?

printf '%s\n' "$skips" | grep -qE '^1 passed, 0 failed, 1 skipped, 0 timed out$'
say "a run of one pass and one skip did not count them apart" $?

# --- the fixture packages ------------------------------------------------------------------
#
# A TEST DECLARES WHAT IT NEEDS AND THE FRAMEWORK BUILDS IT, so what is measured here is what
# a fixture is FOR: that it is built once for the tests that share it, that a chain of them
# stands up in order and comes down in reverse, that a test failing under one does not take
# the rest of the level with it, and that a fixture which cannot be built fails the tests that
# needed it instead of leaving them looking like passes.
#
# THE TREE IS THE FIXTURE. `fixt/fixtures_test.zg` is the file an ancestor contributes
# downward, `fixt/pkg` inherits it, and `fixt/pkg/deep` inherits it from TWO levels up —
# because "every directory below" is the claim, not "the next one".

mkdir -p "$tmp/fixt/pkg/deep" "$tmp/fixt/broke" "$tmp/fell/a" \
	"$tmp/noname/a" "$tmp/cycle/a" "$tmp/mistyped/a" "$tmp/uninherited/pkg/sub"

# the inherited file: two fixtures, one built from the other, each announcing both ends of its
# life so the ORDER they run in is observable from outside
cat >"$tmp/fixt/fixtures_test.zg" <<'EOF'
import (
	"io"
)

struct Conn {
	id: int = 0
}

struct Schema {
	tag: str = ""
}

#[fixture]
fn db(use: fn (Conn)) {
	defer io.println("teardown db")
	io.println("setup db")
	use(Conn(7))
}

#[fixture]
fn schema(db: Conn, use: fn (Schema)) {
	defer io.println("teardown schema")
	io.println("setup schema")
	use(Schema(f"from db {db.id}"))
}
EOF

# THE COUNT IS ASSERTED FROM INSIDE A TEST, not read off a print. `counted` appends one byte to
# a file per build and hands back its length, so "built once for two tests" is two tests that
# both see 1 — a claim that arrives through the REPORT. A driver that built the fixture per
# test would leave the second one reading 2, and only the second one would go red.
#
# The heredoc is UNQUOTED for this one file, because the counter has to live outside the tree
# `zerg test` walks and only the shell knows where that is.
cat >"$tmp/fixt/pkg/pkg_test.zg" <<EOF
import (
	"io"
	"testing"
)

struct Serial {
	n: int = 0
}

fn bump(path: str) -> int {
	mut s := ""
	guard {
		s = str(io.read_file(path))
	}
	s = s + "x"
	guard {
		io.write_file(path, bytearray(s))
	}
	return bytearray(s).len()
}

#[fixture]
fn counted(use: fn (Serial)) {
	use(Serial(bump("$tmp/serial")))
}

#[test]
fn test_a_first_sees_the_first_build(counted: Serial) {
	assert counted.n == 1
}

#[test]
fn test_b_second_sees_the_same_one(counted: Serial) {
	assert counted.n == 1
}

#[test]
fn test_c_gets_the_whole_chain(schema: Schema) {
	assert schema.tag == "from db 7"
}

#[test]
fn test_d_fails_under_a_fixture(db: Conn) {
	assert db.id == 99
}

#[test]
fn test_e_still_ran_after_it(db: Conn, ctx: testing.Context) {
	assert ctx.name() == "test_e_still_ran_after_it"
	assert db.id == 7
}

#[test]
fn test_f_needs_nothing() {
	assert true
}
EOF

# two levels below the file that declares them
cat >"$tmp/fixt/pkg/deep/deep_test.zg" <<'EOF'
import (
	"testing"
)

#[test]
fn test_g_two_levels_down(schema: Schema) {
	assert schema.tag == "from db 7"
}
EOF

# a fixture that cannot be built, and the two tests that asked for it
cat >"$tmp/fixt/broke/broke_test.zg" <<'EOF'
import (
	"testing"
)

struct Sock {
	fd: int = 0
}

#[fixture]
fn sock(use: fn (Sock)) {
	raise "the socket was refused"
	use(Sock(1))
}

#[test]
fn test_h_needs_the_broken_one(sock: Sock) {
	assert sock.fd == 1
}

#[test]
fn test_i_also_needs_it(sock: Sock) {
	assert sock.fd == 1
}
EOF

# fell — the fallback, with a fixture over it. `test_j` ends the PROCESS, so `test_k` is re-run
# on its own, and it can only pass if that process built `res` again.
cat >"$tmp/fell/a/a_test.zg" <<'EOF'
import (
	"io"
	"os"
	"testing"
)

struct Res {
	n: int = 0
}

#[fixture]
fn res(use: fn (Res)) {
	io.println("built res")
	use(Res(5))
}

#[test]
fn test_j_ends_the_process(res: Res) {
	os.exit(0)
	print res.n
}

#[test]
fn test_k_after_it(res: Res) {
	assert res.n == 5
}
EOF

# the three refusals, each in a tree of its own because each ends the run before it starts
cat >"$tmp/noname/a/a_test.zg" <<'EOF'
import (
	"testing"
)

struct Conn {
	id: int = 0
}

#[fixture]
fn db(use: fn (Conn)) {
	use(Conn(1))
}

#[test]
fn test_asks_for_nobody(conn: Conn) {
	assert conn.id == 1
}

#[test]
fn test_would_have_passed() {
	assert true
}
EOF

cat >"$tmp/cycle/a/a_test.zg" <<'EOF'
import (
	"testing"
)

struct A {
	n: int = 0
}

struct B {
	n: int = 0
}

#[fixture]
fn one(two: B, use: fn (A)) {
	use(A(two.n))
}

#[fixture]
fn two(one: A, use: fn (B)) {
	use(B(one.n))
}

#[test]
fn test_round(one: A) {
	assert one.n == 0
}
EOF

cat >"$tmp/mistyped/a/a_test.zg" <<'EOF'
import (
	"testing"
)

struct Conn {
	id: int = 0
}

#[fixture]
fn db(use: fn (Conn)) {
	use(Conn(1))
}

#[test]
fn test_declares_the_wrong_type(db: int) {
	assert db == 1
}
EOF

# uninherited — a fixture in a plain `*_test.zg` serves its OWN directory and no other. That is
# the whole of what the `fixtures_test.zg` name buys, so it is asserted rather than assumed.
cat >"$tmp/uninherited/pkg/pkg_test.zg" <<'EOF'
import (
	"testing"
)

struct Local {
	n: int = 0
}

#[fixture]
fn local(use: fn (Local)) {
	use(Local(1))
}

#[test]
fn test_here_can_have_it(local: Local) {
	assert local.n == 1
}
EOF

cat >"$tmp/uninherited/pkg/sub/sub_test.zg" <<'EOF'
import (
	"testing"
)

#[test]
fn test_below_cannot(local: Local) {
	assert local.n == 1
}
EOF

# --- fixtures: the run ----------------------------------------------------------------------

fxbefore=$(ls "$tmp/fixt" "$tmp/fixt/pkg" "$tmp/fixt/pkg/deep" "$tmp/fixt/broke")

fx=$("$ZERG" test "$tmp/fixt" 2>&1)
status=$?
printf '%s\n' "$fx" >"$tmp/fx"

[ "$status" -ne 0 ]
say "a run whose fixture could not be built exited 0" $?

# 15. built ONCE for the tests that share it. Both halves are the assertion: the first test
#     seeing build 1 says the fixture ran, and the SECOND one seeing build 1 says it did not
#     run again. A driver that built it per test leaves only the second red.
grep -qE '^  ok    test_a_first_sees_the_first_build$' "$tmp/fx"
say "the first test under a fixture did not get the fixture's first build" $?

grep -qE '^  ok    test_b_second_sees_the_same_one$' "$tmp/fx"
say "the fixture was built again for the second test that needed it — it is built once for the tests that share it" $?

# 16. a dependency chain: `schema` names `db`, and the test names only `schema`.
grep -qE '^  ok    test_c_gets_the_whole_chain$' "$tmp/fx"
say "a fixture built from another fixture did not receive it" $?

# 17. the ORDER, both ways. Setup outermost first and teardown innermost first is what the
#     nesting is for, and it is asserted as the whole sequence rather than as two greps: a
#     driver that tore down in the wrong order still prints all four lines.
seq=$(printf '%s\n' "$fx" | grep -E '^(setup|teardown) (db|schema)$' | tr '\n' '|')
[ "$seq" = "setup db|setup schema|teardown schema|teardown db|setup db|setup schema|teardown schema|teardown db|" ]
say "the fixtures did not stand up outermost-first and come down innermost-first" $?

# 18. and teardown ran EVEN THOUGH a test under it failed. Counted rather than grepped: one
#     teardown per package that built it, and a package that skipped teardown after a failure
#     would leave one.
[ "$(grep -cE '^teardown db$' "$tmp/fx")" -eq 2 ]
say "a fixture was not torn down once per package — a failing test under it swallowed the teardown" $?

# 19. the failing test, and the one after it. A test failing inside `use(...)` must not abort
#     the continuation: the rest of the level runs and the fixture still comes down.
grep -qE '^  FAIL  test_d_fails_under_a_fixture$' "$tmp/fx"
say "a test that failed under a fixture is not reported FAIL" $?

grep -qE '^  ok    test_e_still_ran_after_it$' "$tmp/fx"
say "a test after a failing one under the same fixture did not run — a failure inside \`use\` aborted the continuation" $?

# 20. a test that asks for nothing still runs, beside ones that do.
grep -qE '^  ok    test_f_needs_nothing$' "$tmp/fx"
say "a test with no parameter did not run in a package that has fixtures" $?

# 21. inheritance, TWO levels down — pytest's conftest model, all sub-levels.
grep -qE '^  ok    test_g_two_levels_down$' "$tmp/fx"
say "a fixture two directories up was not available to the tests below it" $?

# 22. a fixture that cannot be built FAILS every test that needed it, by name and with the
#     reason. Asserted as the FAIL line, the message under it, and the ABSENCE of an ok line:
#     a test that could not run must never look like one that passed.
grep -qE '^  FAIL  test_h_needs_the_broken_one$' "$tmp/fx"
say "a test whose fixture could not be built is not reported FAIL" $?

grep -qE '^        fixture `sock` could not be built: the socket was refused$' "$tmp/fx"
say "the failure does not say which fixture could not be built, or why" $?

grep -qE '^  FAIL  test_i_also_needs_it$' "$tmp/fx"
say "only the first test of the two needing a broken fixture was failed" $?

grep -qE '^  ok    test_(h|i)_' "$tmp/fx"
[ $? -ne 0 ]
say "a test that never ran because its fixture broke was counted as passing" $?

# 23. the counts.
grep -qE '^6 passed, 3 failed, 0 skipped, 0 timed out$' "$tmp/fx"
say "the fixture run does not count 6 passed, 3 failed and 0 skipped" $?

# 24. nothing left behind — and for fixtures that is one file more than the driver: an
#     inherited fixture file is COPIED into the package, and a run that does not take the copy
#     away leaves somebody else's declarations in a source directory.
fxafter=$(ls "$tmp/fixt" "$tmp/fixt/pkg" "$tmp/fixt/pkg/deep" "$tmp/fixt/broke")
[ "$fxbefore" = "$fxafter" ]
say "the run left the copy of an inherited fixture file behind in the package" $?

# --- fixtures: the fallback -----------------------------------------------------------------
#
# 25. THE FALLBACK MUST REBUILD WHAT THE TEST IT RE-RUNS NEEDS. `test_j` ends the process, so
#     `test_k` is re-run alone — and it can only pass if that process stood `res` up again.
fell=$("$ZERG" test "$tmp/fell" 2>&1)
printf '%s\n' "$fell" >"$tmp/fell.out"

grep -qE '^  ok    test_k_after_it$' "$tmp/fell.out"
say "the fallback did not rebuild the fixture the test it re-ran needed" $?

# once for the run that died, and once for each of the two re-runs — no more, because a
# fallback process enters only the levels the test it was asked for is under
[ "$(grep -cE '^built res$' "$tmp/fell.out")" -eq 3 ]
say "the fallback built the fixture a number of times that is not once per process that needed it" $?

# --- fixtures: what is refused before anything runs ------------------------------------------

# 26. a parameter naming no fixture. The exit status, a sentence with a PLACE, and — the part
#     that matters — that NOTHING RAN: a resolution failure found halfway through a run would
#     have already reported verdicts for tests whose neighbours never got to run.
noname=$("$ZERG" test "$tmp/noname" 2>&1)
status=$?

[ "$status" -eq 2 ]
say "a test naming no fixture did not end the run with status 2" $?

printf '%s\n' "$noname" | grep -qE 'a_test\.zg:[0-9]+:[0-9]+: the test `test_asks_for_nobody` asks for `conn` and no `#\[fixture\]` of that name is in scope'
say "the parameter naming no fixture was not reported by name and with a place" $?

printf '%s\n' "$noname" | grep -qE '^  ok    '
[ $? -ne 0 ]
say "a package with an unresolvable parameter ran some of its tests anyway" $?

# 27. a circle. Reported ONCE, by name, in the order it was walked — a report per member would
#     be one circle described three ways.
cyc=$("$ZERG" test "$tmp/cycle" 2>&1)
status=$?

[ "$status" -eq 2 ]
say "a circle among fixtures did not end the run with status 2" $?

printf '%s\n' "$cyc" | grep -qE 'a_test\.zg:[0-9]+:[0-9]+: the fixtures `one` -> `two` -> `one` depend on each other in a circle'
say "the circle was not named end to end with a place" $?

[ "$(printf '%s\n' "$cyc" | grep -c 'depend on each other in a circle')" -eq 1 ]
say "one circle was reported once per fixture in it" $?

# 28. a parameter whose type is not what the fixture produces.
mis=$("$ZERG" test "$tmp/mistyped" 2>&1)
status=$?

[ "$status" -eq 2 ]
say "a parameter typed differently from what its fixture produces did not end the run with status 2" $?

printf '%s\n' "$mis" | grep -qE 'declares `db: int` and the fixture `db` produces `Conn`'
say "the type a fixture produces and the type the parameter declared were not both named" $?

# 29. THE FILE NAME IS THE INHERITANCE RULE. A fixture in a plain `*_test.zg` serves its own
#     directory; only `fixtures_test.zg` goes downward. Asserted from below, where a test asks
#     for a sibling directory's fixture and is told there is none.
uni=$("$ZERG" test "$tmp/uninherited" 2>&1)
status=$?

[ "$status" -eq 2 ]
say "a fixture declared in a plain \`*_test.zg\` was inherited by the directory below it" $?

printf '%s\n' "$uni" | grep -qE 'the test `test_below_cannot` asks for `local` and no `#\[fixture\]` of that name is in scope'
say "the test below was not told that the fixture it named is not in its scope" $?

# --- a flat directory of independent modules ------------------------------------------------
#
# THE SHAPE THE STANDARD LIBRARY HAS, and the one a test build used to be unable to reach. A
# `.zg` file beside its neighbours is a module in its own right — `module_at` resolves an
# import to a single `<name>.zg` BEFORE it resolves one to a directory — so `flat` here is
# three independent modules, exactly as `src/stdlib` is sixteen.
#
# `broken.zg` and `clash.zg` are the two failures the pilot actually met, reproduced: an `impl`
# on a built-in container is `E2099` in this compiler, and two modules defining one `pub` name is
# `E9081`. Neither
# is imported by anything. A runner that took the DIRECTORY as the package would compile both
# beside `good.zg` and report an error inside a file the author never wrote — before one test
# had run.

mkdir -p "$tmp/flat"

cat >"$tmp/flat/good.zg" <<'EOF'
fn doubled(n: int) -> int {
	return n + n
}

pub fn shared() -> int {
	return doubled(21)
}
EOF

cat >"$tmp/flat/broken.zg" <<'EOF'
spec Size {
	fn size() -> int
}

impl Size for list[int] {
	fn size() -> int {
		return 1
	}
}
EOF

cat >"$tmp/flat/clash.zg" <<'EOF'
pub fn shared() -> int {
	return 0
}
EOF

cat >"$tmp/flat/good_test.zg" <<'EOF'
import (
	"testing"
)

#[test]
fn test_reaches_the_modules_private_name() {
	assert doubled(3) == 6
}

#[test]
fn test_reaches_its_public_one_too() {
	assert shared() == 42
}
EOF

flat=$("$ZERG" test "$tmp/flat" 2>&1)
status=$?
printf '%s\n' "$flat" >"$tmp/flat.out"

# 30. the tests of the one-file module RAN — white-box, with no `pub` and no import, which is
#     the whole of what was lost when a suite had to move out to a package of its own.
[ "$status" -eq 0 ]
say "a test beside a module in a flat directory of modules did not exit 0" $?

grep -qE '^  ok    test_reaches_the_modules_private_name$' "$tmp/flat.out"
say "a test beside its module could not reach the module's private name" $?

grep -qE '^  ok    test_reaches_its_public_one_too$' "$tmp/flat.out"
say "a test beside its module could not reach the module's public name" $?

grep -qE '^2 passed, 0 failed, 0 skipped, 0 timed out$' "$tmp/flat.out"
say "the flat-directory run does not count 2 passed" $?

# 31. and the two SIBLINGS were never compiled. Asserted by their error codes rather than by
#     their names: `E2099` and `E9081` are what reaching them costs, and they are what the pilot
#     was shown instead of a test result.
#
#     IT WAS `E9004` UNTIL A GENERIC STRUCT WAS BUILT, AND `E9038` AFTER. A code that retires
#     takes an assertion with it: `grep -qF 'E9004'` against output that can no longer hold one
#     is a test that passes for having measured nothing, and `broken.zg` had gone on declaring a
#     generic struct that compiles. It declares an `impl` on `list[int]` now, which the
#     language refuses for good (#452), so the code below is one reaching it would print.
grep -qF 'E2099' "$tmp/flat.out"
[ $? -ne 0 ]
say "an independent module beside the one under test was compiled into the same package (E2099)" $?

grep -qF 'E9081' "$tmp/flat.out"
[ $? -ne 0 ]
say "a \`pub\` name in an unrelated module of the same directory collided with the one under test (E9081)" $?

# --- a module whose file is named after its directory ----------------------------------------
#
# `greet/greet.zg` — the shape `docs/getting-started.md` teaches, and the shape every module in
# a directory of its own has once its file is named for it. `zerg test greet` CRASHED on it:
# `IndexError: index out of range`, no sentence, no place, on a program that is perfectly well
# formed. From INSIDE the directory the same suite ran green, which is why nothing here had
# caught it.
#
# The cause was one list asked two questions. The entry unit of a test build is named by the
# DIRECTORY it is built in, and `seen` is seeded with the one-file module that unit already IS
# — so for `greet/greet.zg` the entry answered "already loaded" to itself, no unit was loaded,
# and the emitter indexed an empty program. `load_import` in `cmd/unit.zg` now asks the
# question where it belongs, at the import.
#
# THE PATH IS RELATIVE AND THE RUN IS FROM ITS PARENT, both of which the failure needed: the
# flat-directory case above passes an absolute path whose last segment names no file in it.

mkdir -p "$tmp/named/greet"

cat >"$tmp/named/greet/greet.zg" <<'EOF'
fn punctuated(s: str) -> str {
	return s + "!"
}

pub fn hello(name: str) -> str {
	return punctuated("hello, " + name)
}
EOF

cat >"$tmp/named/greet/greet_test.zg" <<'EOF'
#[test]
fn test_the_module_named_for_its_directory_runs() {
	assert hello("a") == "hello, a!"
}
EOF

# An absolute compiler, because this is the one case that runs from somewhere else.
zabs=$(cd "$(dirname "$ZERG")" && pwd)/$(basename "$ZERG")
named=$(cd "$tmp/named" && "$zabs" test greet 2>&1)
status=$?
printf '%s\n' "$named" >"$tmp/named.out"

[ "$status" -eq 0 ]
say "a module whose file is named after its directory did not exit 0 under \`zerg test <dir>\`" $?

grep -qE '^  ok    test_the_module_named_for_its_directory_runs$' "$tmp/named.out"
say "the test of a module named after its directory did not run" $?

grep -qF 'IndexError' "$tmp/named.out"
[ $? -ne 0 ]
say "\`zerg test <dir>\` crashed on a module named after its directory instead of running it" $?

# --- nothing is left behind on a path that FAILED --------------------------------------------
#
# The success path is asserted above (12, 24). This is the other one, and it is the one that
# actually happened: `zerg test src/stdlib` stopped inside `atomic.zg` and left a generated
# `zerg_test_driver_test.zg` behind — in the directory the compiler resolves the standard
# library by LISTING.
#
# The two failures are the two SHAPES a build has: a raise carried out of the loader (an
# import that resolves nowhere) and a diagnostic reported by the compiler proper (a write to
# an immutable). Neither returns through the end of the run, and neither may leave a file.

mkdir -p "$tmp/left/raises" "$tmp/left/diags"

cat >"$tmp/left/fixtures_test.zg" <<'EOF'
struct Held {
	n: int = 0
}

#[fixture]
fn held(use: fn (Held)) {
	use(Held(1))
}
EOF

cat >"$tmp/left/raises/raises_test.zg" <<'EOF'
import (
	"no_such_module_anywhere"
	"testing"
)

#[test]
fn test_never_gets_to_run() {
	assert no_such_module_anywhere.value() == 1
}
EOF

cat >"$tmp/left/diags/diags_test.zg" <<'EOF'
import (
	"testing"
)

#[test]
fn test_writes_to_an_immutable() {
	n := 1
	n = 2
	assert n == 2
}
EOF

# 32. the raise: the loader gave up, and the driver AND the copy of the inherited fixture file
#     it had already written are both gone. The copy is the half a `rm` at the end of the happy
#     path would still have missed.
raises=$("$ZERG" test "$tmp/left/raises" 2>&1)
status=$?

[ "$status" -ne 0 ]
say "a test build whose import resolves nowhere exited 0" $?

printf '%s\n' "$raises" | grep -qF 'E5002'
say "the unresolvable import was not reported" $?

[ "$(ls "$tmp/left/raises")" = "raises_test.zg" ]
say "a test build that raised left its generated files behind in the package" $?

# 33. the diagnostic: the compiler reported and exited, and the driver is still gone.
diags=$("$ZERG" test "$tmp/left/diags" 2>&1)
status=$?

[ "$status" -ne 0 ]
say "a test build with a compile error exited 0" $?

[ "$(ls "$tmp/left/diags")" = "diags_test.zg" ]
say "a test build that reported a diagnostic left its generated files behind in the package" $?

# --- --only ----------------------------------------------------------------------------------
#
# THE FILTER IS APPLIED BEFORE THE DRIVER IS WRITTEN, which is what makes the claim about
# fixtures exact: a test that was not selected is not resolved, not generated and not compiled,
# so the level that would have stood its fixtures up is never written at all. `setup db` is
# printed BY the fixture, so its absence is the assertion — and `fixt` is used rather than a new
# tree because that is where the fixtures that announce themselves already are.

only=$("$ZERG" test "$tmp/fixt" --only test_f_needs_nothing 2>&1)
status=$?
printf '%s\n' "$only" >"$tmp/only.out"

# 34. the one test named ran, and nothing else did.
[ "$status" -eq 0 ]
say "a run filtered down to one passing test did not exit 0" $?

grep -qE '^  ok    test_f_needs_nothing$' "$tmp/only.out"
say "--only did not run the test it named" $?

grep -qE '^1 passed, 0 failed, 0 skipped, 0 timed out$' "$tmp/only.out"
say "--only ran a test it was not asked for" $?

# 35. AND THE FIXTURES OF THE TESTS IT DROPPED WERE NEVER BUILT. Without this the filter is
#     only a filter on the report: the run would still stand `db` and `schema` up, pay for
#     them, and then skip past the tests that needed them.
grep -qF 'setup db' "$tmp/only.out"
[ $? -ne 0 ]
say "--only built a fixture that only the tests it filtered out had asked for" $?

# 36. a PREFIX selects a family, which is the form a suite is iterated on. `serial` is the
#     counter the `counted` fixture appends to, and it is reset because this run stands that
#     fixture up a second time — the earlier run above left one build in it.
rm -f "$tmp/serial"
fam=$("$ZERG" test "$tmp/fixt" --only test_a 2>&1)
printf '%s\n' "$fam" | grep -qE '^  ok    test_a_first_sees_the_first_build$'
say "--only with a name stem did not select the test under it" $?

# 37. and a filter that selected NOTHING is a typo, not a green run — the one failure mode a
#     filter adds to a runner, and the one every gate here is written against.
none=$("$ZERG" test "$tmp/fixt" --only test_no_such_thing 2>&1)
status=$?

[ "$status" -eq 2 ]
say "--only naming no test did not end the run with status 2" $?

printf '%s\n' "$none" | grep -qF 'has a name beginning with `test_no_such_thing`'
say "--only naming no test did not say so" $?

# --- the per-test timeout ---------------------------------------------------------------------
#
# A HUNG TEST AND A SLOW TEST LOOK IDENTICAL until something decides which is which. With
# nothing deciding, the hung one takes the whole run with it and CI's own timeout kills the job
# with nothing in the log saying which test did it.
#
# `test_a_hangs` sleeps far longer than the limit this run is given, and `test_b_after_it` is
# what says the run went ON — a runner that treated a timeout as the end of the world would
# report nothing after it.

mkdir -p "$tmp/slow/a"

cat >"$tmp/slow/a/a_test.zg" <<'EOF'
import (
	"testing"
)

#[test]
fn test_a_hangs() {
	__zrt_sleep_ns(30000000000)
	assert true
}

#[test]
fn test_b_after_it() {
	assert true
}
EOF

slow=$("$ZERG" test "$tmp/slow" --timeout 1 2>&1)
status=$?
printf '%s\n' "$slow" >"$tmp/slow.out"

# 38. the verdict is its OWN, and it is not a failure: nothing was checked and nothing was
#     claimed, so a reader sent looking for the assertion that failed would find none.
grep -qE '^  STUCK test_a_hangs$' "$tmp/slow.out"
say "a test that never finishes is not reported STUCK" $?

grep -qE '^  (FAIL |CRASH) test_a_hangs$' "$tmp/slow.out"
[ $? -ne 0 ]
say "a test that timed out was reported as a failed assertion" $?

grep -qE '^        the test did not finish within 1s' "$tmp/slow.out"
say "the timeout does not say how long it waited" $?

# 39. counted apart, in the line a person reads.
grep -qE '^1 passed, 0 failed, 0 skipped, 1 timed out$' "$tmp/slow.out"
say "a timeout is not counted apart from the failures and the passes" $?

# 40. it still fails the RUN — a suite with a hung test in it is not a green suite.
[ "$status" -ne 0 ]
say "a run holding a test that never finished exited 0" $?

# 41. and the run went on. This is the half that makes the limit worth having: the tests after
#     the hung one still ran, in the same process, and answered for themselves.
grep -qE '^  ok    test_b_after_it$' "$tmp/slow.out"
say "the tests after a hung one did not run" $?

# THE PROCESS IS HELD TO THE LIMIT TOO (#196). With one worker, a test blocked in a child of its
# own holds the only thread the driver's timer could run on, so the driver's deadline cannot
# fire and only the runner's wait on the test PROCESS can end it: the in-process run is killed,
# the test is re-run in a process of its own, and that one is killed in turn and reported STUCK.
# The child the test started is in the killed group, so it must not outlive the run either.
wmark="zerg-test-wedged-$$"
mkdir -p "$tmp/wedge/a"
cat >"$tmp/wedge/a/a_test.zg" <<EOF
import "os"

#[test]
fn test_a_wedges() {
	os.run(["sh", "-c", "sleep 30; : $wmark"])
}

#[test]
fn test_b_after_it() {
	assert true
}
EOF

wstart=$(date +%s)
ZRT_WORKERS=1 "$ZERG" test "$tmp/wedge" --timeout 1 >"$tmp/wedge.out" 2>&1
wstatus=$?
wtook=$(($(date +%s) - wstart))

grep -qE '^  STUCK test_a_wedges$' "$tmp/wedge.out" &&
	grep -qE '^        the test process did not finish within 7s and was killed' "$tmp/wedge.out"
say "a test that holds its whole process was not reported STUCK by the process's limit" $?

grep -qE '^  ok    test_b_after_it$' "$tmp/wedge.out" && [ "$wstatus" -ne 0 ] && [ "$wtook" -lt 28 ]
say "a run holding a wedged process did not go on, exited 0, or waited the child out (${wtook}s)" $?

ps -A -o args= >"$tmp/wedge.ps"
grep -q "[z]erg-test-wedged-$$" "$tmp/wedge.ps"
[ $? -ne 0 ]
say "a child a wedged test started outlived the process that was killed" $?
pkill -9 -f "$wmark" 2>/dev/null

# --- a run pointed at one file --------------------------------------------------------------
#
# ITERATING ON ONE FILE IS THE COMMONEST THING ANYBODY DOES WITH A TEST RUNNER, and a walk that
# knew only directories answered it with "no tests" and exited 0 — a wrong answer delivered
# calmly, about a file holding three of them. What a file path names is the PACKAGE it is in,
# which the package model already answers, so both halves are measured here: the package runs,
# and only that package does.

mkdir -p "$tmp/one"

cat >"$tmp/one/mod.zg" <<'EOF'
fn secret() -> int {
	return 4
}

pub fn twice_secret() -> int {
	return secret() * 2
}
EOF

cat >"$tmp/one/mod_test.zg" <<'EOF'
#[test]
fn test_mod_sees_its_private_name() {
	assert secret() == 4
}
EOF

cat >"$tmp/one/loose_test.zg" <<'EOF'
#[test]
fn test_the_other_package() {
	assert true
}
EOF

file_out=$("$ZERG" test "$tmp/one/mod_test.zg" 2>&1)
status=$?

[ "$status" -eq 0 ]
say "a run pointed at one file did not exit 0" $?

printf '%s\n' "$file_out" | grep -qE '^  ok    test_mod_sees_its_private_name$'
say "a run pointed at a test file did not run the test in it" $?

# and it is the PACKAGE that runs, not the file: `mod_test.zg` names the module `mod.zg`, so
# the private name it reaches has to have been compiled beside it. A driver built from the test
# file alone would not compile at all.
printf '%s\n' "$file_out" | grep -qF 'no tests'
[ $? -ne 0 ]
say "a run pointed at a file that holds a test still reported an empty search" $?

# the OTHER package of that directory is not swept in. A file names one package, and a runner
# that ran the whole directory would make `--only` the only way to narrow anything.
printf '%s\n' "$file_out" | grep -qF 'test_the_other_package'
[ $? -ne 0 ]
say "a run pointed at one file ran another package of the same directory" $?

# pointed at the MODULE file rather than at the test file, which is the same package read from
# its other end
"$ZERG" test "$tmp/one/mod.zg" 2>&1 | grep -qE '^  ok    test_mod_sees_its_private_name$'
say "a run pointed at a module's own file did not run that module's tests" $?

# a `.zg` file whose directory holds no test package at all is an EMPTY SEARCH, not a green
# run. `none/quiet/quiet.zg` is that file: no `#[test]` in it, and no test file beside it.
"$ZERG" test "$tmp/none/quiet/quiet.zg" >/dev/null 2>&1
[ $? -eq 3 ]
say "a file that is in no test package did not report an empty search" $?

# --- a `#[test]` outside a `*_test.zg` --------------------------------------------------------
#
# THE DECORATOR MAY BE WRITTEN ANYWHERE, so discovery finds one wherever it is — and `zerg
# lint` goes on warning (L601) that a `#[test]` in an ordinary file SHIPS. BOTH, not one: the
# linter says where a test ought to live and the runner runs what is written, and a runner that
# skipped a `#[test]` because of its file's NAME reported a green suite it had not run.

mkdir -p "$tmp/anywhere/mixed" "$tmp/anywhere/bare"

cat >"$tmp/anywhere/mixed/ships.zg" <<'EOF'
#[test]
fn test_written_in_an_ordinary_file() {
	assert helper() == 3
}

fn helper() -> int {
	return 3
}
EOF

cat >"$tmp/anywhere/mixed/ships_test.zg" <<'EOF'
#[test]
fn test_written_where_it_belongs() {
	assert helper() == 3
}
EOF

# bare — a directory with NO `*_test.zg` at all, which is the strongest form of the claim: the
# only thing making this a test package is a declaration inside an ordinary module file.
#
# AND ITS FIXTURE IS READ THERE TOO, which is not a second feature but the same one: a package's
# declarations are collected from the files it is built from, so a `#[fixture]` beside a
# `#[test]` in one ordinary file serves it. Reading one decorator and not the other would leave
# the test refused for a fixture that is written three lines above it.
cat >"$tmp/anywhere/bare/only.zg" <<'EOF'
struct Bag {
	n: int = 0
}

#[fixture]
fn bag(use: fn (Bag)) {
	use(Bag(5))
}

#[test]
fn test_no_test_file_in_this_directory(bag: Bag) {
	assert bag.n == 5
}
EOF

any_out=$("$ZERG" test "$tmp/anywhere" 2>&1)
status=$?

[ "$status" -eq 0 ]
say "a run over a tree whose tests are outside a \`*_test.zg\` did not exit 0" $?

printf '%s\n' "$any_out" | grep -qE '^  ok    test_written_in_an_ordinary_file$'
say "a \`#[test]\` in an ordinary file beside a test file was not run" $?

printf '%s\n' "$any_out" | grep -qE '^  ok    test_written_where_it_belongs$'
say 'the test in the `*_test.zg` beside it stopped running' $?

# it PASSES, which is two claims in one line: the directory formed a package on the strength of
# a declaration in an ordinary file, and the `#[fixture]` written beside it was read from there
# too — an unresolved parameter would have ended the whole run with status 2 before this.
printf '%s\n' "$any_out" | grep -qE '^  ok    test_no_test_file_in_this_directory$'
say "a directory whose only \`#[test]\` is in an ordinary file did not form a test package, or the \`#[fixture]\` beside it was not read" $?

# the report names the file the test came from, which for these is not a `*_test.zg`
printf '%s\n' "$any_out" | grep -qF 'mixed/ships.zg'
say "the report did not name the ordinary file a test was written in" $?

# AND THE LINTER STILL WARNS. This is the half a runner change could silently take away: if
# running it were taken as blessing it, the rule that says such a test SHIPS would be the next
# thing deleted.
"$ZERG" lint "$tmp/anywhere/mixed/ships.zg" 2>&1 | grep -qF 'L601'
say "L601 stopped warning that a \`#[test]\` outside a \`*_test.zg\` ships" $?

# --- a `#[test]` with a return type -----------------------------------------------------------
#
# `#[test] fn t() -> bool { return false }` was reported `ok`. The driver calls a test as a
# STATEMENT, so the value goes nowhere — and the one person who could be told, the one who
# believes the value is the verdict, was told the opposite. It is refused where the decorator
# means something, with a place, before anything is compiled or run.

mkdir -p "$tmp/returns"

cat >"$tmp/returns/ret_test.zg" <<'EOF'
#[test]
fn test_returns_false() -> bool {
	return false
}

#[test]
fn test_beside_it() {
	assert true
}
EOF

ret_out=$("$ZERG" test "$tmp/returns" 2>&1)
status=$?

[ "$status" -eq 2 ]
say "a \`#[test]\` declaring a return type was not refused" $?

printf '%s\n' "$ret_out" | grep -qE 'ret_test\.zg:[0-9]+:[0-9]+: the test `test_returns_false` declares `-> bool`'
say "the refusal does not name the test, its return type, or where it was written" $?

# NOTHING RAN. A refusal that reported a verdict for the test beside it would have compiled and
# executed a package it had already found a fault in — which is the arrangement every other
# resolution error here is refused before.
printf '%s\n' "$ret_out" | grep -qE '^  ok    test_beside_it$'
[ $? -ne 0 ]
say "a package holding a test with a return type ran its other tests anyway" $?

# and it is NOT reported `ok` itself, which is the measured defect
printf '%s\n' "$ret_out" | grep -qF 'ok    test_returns_false'
[ $? -ne 0 ]
say "a test that returned \`false\` was still reported \`ok\`" $?

# 42. THE SOURCES THIS GATE WRITES ARE CANONICAL. They are the example a reader copies out of
#     here, and a gate whose examples `zerg fmt` would rewrite teaches a spelling the toolchain
#     does not have — which is exactly how `fn(T)` came to be written all through this file for
#     the canonical `fn (T)`, with nothing to say so. No generated driver is among them: every
#     run above took its own away, which the `before`/`after` checks already assert.
#
#     THE LIST IS GUARDED BEFORE IT IS READ, and that is not a formality here: `$tmp` is a
#     scratch tree this gate writes itself, so it is emptied by any earlier case that stops
#     writing sources or starts cleaning up after itself. BSD xargs handed NO input exits 0
#     WITHOUT RUNNING the command, so an empty tree makes `say` record a PASS for a sweep that
#     read nothing — and GNU xargs runs `zerg fmt --check` once with no operands, which is a
#     different answer, so the same defect would be green on macOS and red in CI. The same
#     shape and the same measurement as `chapter-codes-check.sh`, one gate over.
find "$tmp" -name '*.zg' -print0 >"$tmp/canonical-sources"
[ -s "$tmp/canonical-sources" ] || {
	echo "test-runner-check: no source was found under the scratch tree — the sweep has gone stale" >&2
	exit 1
}
xargs -0 "$ZERG" fmt --check <"$tmp/canonical-sources" >/dev/null 2>&1
say "a source this gate holds up as the way to write a test or a fixture is not in canonical form" $?


# --- a symlink that points back up ----------------------------------------------------------
#
# THE WALK MUST END. Discovery descends into every directory it can list, and until it could
# ask what a path IS, a symlink to an ancestor read as an ordinary directory: the same test was
# found again under `up/`, and again under `up/up/`, and the run rebuilt and re-ran it every
# round without ever stopping.
#
# The alarm is the assertion. A regression here does not fail, it HANGS — and a gate that hangs
# takes the board with it rather than reporting anything, so the bound is part of the case and
# not a convenience. Exit 142 is the alarm firing.
mkdir -p "$tmp/link/inner"
cat >"$tmp/link/inner/lib_test.zg" <<'EOF'
#[test]
fn test_reached_once() {
	assert 1 == 1
}
EOF
ln -sfn .. "$tmp/link/inner/up"

link=$(perl -e 'alarm 60; exec @ARGV' "$ZERG" test "$tmp/link" 2>&1)
lstatus=$?

[ "$lstatus" -ne 142 ]
say "a run under a symlink pointing at an ancestor did not end" $?

[ "$(printf '%s\n' "$link" | grep -c '^  ok    test_reached_once$')" -eq 1 ]
say "the test under a symlinked ancestor was reached more than once" $?

# --- a project's own `stdlib/` --------------------------------------------------------------
#
# THE STANDARD LIBRARY IS A DIRECTORY, NOT A NAME. A package is the stdlib's by being in the
# stdlib's tree, and whether it is was decided by asking if the stdlib's absolute path ENDED
# WITH the argument as typed — so a project's own `stdlib/`, named relatively, passed, its
# `ascii` took the identity `stdlib:ascii`, and the real `strings` imported it in place of the
# real `ascii`: E3084 in a file the user never wrote. Spelled absolutely, the same tree passed.
#
# The three spellings of one directory are the case, from the project's root: relative, `.`,
# and absolute. The test imports `strings`, whose own `import "ascii"` is what goes wrong.
mkdir -p "$tmp/proj/stdlib"
cat >"$tmp/proj/stdlib/ascii.zg" <<'EOF'
pub fn twice(n: int) -> int {
	return n * 2
}
EOF
cat >"$tmp/proj/stdlib/ascii_test.zg" <<'EOF'
import "strings"

#[test]
fn test_twice() {
	assert twice(2) == 4
	assert strings.contains("abc", "b")
}
EOF
zabs="$(cd "$(dirname "$ZERG")" && pwd)/$(basename "$ZERG")"
for spelled in stdlib . "$tmp/proj/stdlib"; do
	own=$(cd "$tmp/proj" && "$zabs" test "$spelled" 2>&1)
	printf '%s\n' "$own" | grep -q '^1 passed, 0 failed, 0 skipped, 0 timed out$'
	say "a project's own stdlib/, spelled \`$spelled\`, was taken for the standard library: $own" $?
done

# --- a bare constant two files of the module keep ---------------------------------------------
#
# A `_test.zg` FILE NAMES ITS WHOLE MODULE, so where two files each keep a private `LIMIT` its
# bare `LIMIT` has two answers (#386). It is refused by name with both spellings — it used to
# read whichever row the environment met last, and the test passed or failed on that.
mkdir -p "$tmp/twolimit"
printf 'const LIMIT := 1\n\npub fn fa() -> int {\n\treturn LIMIT\n}\n' >"$tmp/twolimit/a.zg"
printf 'const LIMIT := 2\n\npub fn fb() -> int {\n\treturn LIMIT\n}\n' >"$tmp/twolimit/b.zg"
cat >"$tmp/twolimit/mod_test.zg" <<'EOF'
#[test]
fn test_limit() {
	assert LIMIT == 1
}
EOF
twolimit=$("$ZERG" test "$tmp/twolimit" 2>&1)
tlstatus=$?

[ "$tlstatus" -ne 0 ]
say "a test file's bare constant that two files of its module keep private did not fail the run" $?

printf '%s\n' "$twolimit" | grep -q 'E3116 `LIMIT` is declared in `.*a\.zg` and `.*b\.zg`, and a bare name cannot choose between them — spell it `a.LIMIT` or `b.LIMIT`'
say "a test file's bare constant two files keep was not refused naming both: $twolimit" $?

# --- packages run at once, and are reported in order -------------------------------------
#
# TWO PACKAGES THAT CAN ONLY PASS TOGETHER. Each writes a file and waits for the other's, so a
# run that starts the second only once the first has ended fails the first — which is what
# makes `--jobs 1` the control here: the same tree goes red one package at a time and green at
# once, and a runner that only claimed to be concurrent would pass neither half.
#
# Each also prints a line before it waits and one after, and those are the interleaving claim:
# what a package printed is replayed where its own run would have put it, above its report,
# so `a one` / `a two` / a's report / `b one` / `b two` is the only order there is.
mkdir -p "$tmp/meet/a" "$tmp/meet/b"
for me in a b; do
	if [ "$me" = a ]; then other=b; else other=a; fi
	printf 'pub fn me() -> str {\n\treturn "%s"\n}\n' "$me" >"$tmp/meet/$me/$me.zg"
	cat >"$tmp/meet/$me/${me}_test.zg" <<EOF
import (
	"fs"
	"io"
	"time"
)

#[test]
fn test_meets_the_other() {
	print "$me one"
	io.write_file("$tmp/$me.here", bytearray("x"))
	mut n := 0
	for not fs.exists("$tmp/$other.here") and n < 300 {
		if tick := <-time.after(10000000) {
			n = n + 1
		}
	}
	print "$me two"
	assert fs.exists("$tmp/$other.here")
}
EOF
done
meet=$("$ZERG" test "$tmp/meet" 2>&1)
mstatus=$?
rm -f "$tmp/a.here" "$tmp/b.here"

[ "$mstatus" -eq 0 ]
say "two packages that meet each other did not pass when run at once (status $mstatus): $meet" $?

printf '%s\n' "$meet" | grep -q '^2 passed, 0 failed, 0 skipped, 0 timed out$'
say "two packages run at once were not both counted: $meet" $?

order=$(printf '%s\n' "$meet" | grep -E '^(a one|a two|b one|b two|.*/(a|b)_test\.zg)$' | sed -E 's|.*/||' | tr '\n' ' ')
[ "$order" = "a one a two a_test.zg b one b two b_test.zg " ]
say "what two packages printed was not replayed in order above each one's report: $order" $?

serial=$("$ZERG" test --jobs 1 "$tmp/meet" 2>&1)
sstatus=$?
rm -f "$tmp/a.here" "$tmp/b.here"

[ "$sstatus" -eq 1 ]
say "--jobs 1 did not run the packages one at a time (status $sstatus): $serial" $?

printf '%s\n' "$serial" | grep -q '^1 passed, 1 failed, 0 skipped, 0 timed out$'
say "--jobs 1 did not fail the package that waited for one not yet started: $serial" $?

# THE SAME TREE READS THE SAME AT ONCE AS ONE AT A TIME — the fixture tree above, with its
# failure, its skip, its crash and its fallback, run both ways and compared whole.
# A `ctx.log` line carries the second it was written, which is the one thing two runs of one
# tree may differ by, so it is taken out of both.
"$ZERG" test --jobs 1 "$tmp/pkg" >"$tmp/one.out" 2>&1
ostatus=$?
"$ZERG" test --jobs 8 "$tmp/pkg" >"$tmp/many.out" 2>&1
nstatus=$?
one=$(sed -E 's/[0-9-]+T[0-9:]+Z //' "$tmp/one.out")
many=$(sed -E 's/[0-9-]+T[0-9:]+Z //' "$tmp/many.out")
[ "$one" = "$many" ] && [ "$ostatus" -eq "$nstatus" ]
say "the fixture tree did not report the same at --jobs 8 as at --jobs 1" $?

# --- a module's `##` examples run as a test ----------------------------------------------
#
# THE EXAMPLES ARE A CLAIM THE RUN HOLDS, like a `#[test]`. Both shapes of module are here —
# `good` and `bad` are one-file modules beside each other, `whole` is a directory with its
# `mod.zg` — and every test in the tree passes, so the run going red is the wrong example and
# nothing else. `bad`'s example says 5 where it prints 4: the finding names both, under a FAIL
# for that module.
mkdir -p "$tmp/ex/whole"
for m in good bad; do
	if [ "$m" = good ]; then claim=4; else claim=5; fi
	cat >"$tmp/ex/$m.zg" <<EOF
## twice doubles n.
##
## \`\`\`zerg
## $m.twice(2)
## \`\`\`
## \`\`\`output
## $claim
## \`\`\`
pub fn twice(n: int) -> int {
	return n * 2
}
EOF
	cat >"$tmp/ex/${m}_test.zg" <<'EOF'
#[test]
fn test_twice() {
	assert twice(3) == 6
}
EOF
done
cat >"$tmp/ex/whole/mod.zg" <<'EOF'
## three is three.
##
## ```zerg
## whole.three()
## ```
## ```output
## 3
## ```
pub fn three() -> int {
	return 3
}
EOF
cat >"$tmp/ex/whole/whole_test.zg" <<'EOF'
#[test]
fn test_three() {
	assert three() == 3
}
EOF
ex=$("$ZERG" test "$tmp/ex" 2>&1)
exstatus=$?

[ "$exstatus" -eq 1 ]
say "a module whose example prints what its output fence does not claim did not fail the run (status $exstatus): $ex" $?

printf '%s\n' "$ex" | grep -q '^  FAIL  examples of bad$'
say "the wrong example was not reported FAIL under its module: $ex" $?

printf '%s\n' "$ex" | grep -q "^        .*/bad\.zg:3: this example's \`\`\`output is not what it prints — line 1 says \`5\`, and the example printed \`4\`$"
say "the wrong example's finding did not name its place and both values: $ex" $?

printf '%s\n' "$ex" | grep -q '^  ok    examples of good$' && printf '%s\n' "$ex" | grep -q '^  ok    examples of whole$'
say "the examples that hold, in a one-file module and in a directory, were not reported ok: $ex" $?

printf '%s\n' "$ex" | grep -q '^5 passed, 1 failed, 0 skipped, 0 timed out$'
say "a module's examples were not counted as one test each: $ex" $?

[ -z "$(find "$tmp/ex" -name '.zerg-doc-*')" ]
say "the program the examples were built from was left beside the module" $?

# `--only` picks tests by name, and an example has none: the run it asks for is the tests it
# names, so the wrong example is not what turns it red.
only=$("$ZERG" test --only test_twice "$tmp/ex" 2>&1)
ostat=$?
[ "$ostat" -eq 0 ] && ! printf '%s\n' "$only" | grep -q 'examples of'
say "--only ran a module's examples (status $ostat): $only" $?

# --- benchmarks ----------------------------------------------------------------------------
#
# A `#[bench]` IS MEASURED ONLY WHEN ASKED. Without `--bench` the run is the tests, and the
# benchmarks beside them are compiled and never called; with it, each one is reported with how
# many runs the measurement took and the time of one. `bench_broken` raises, so a benchmark
# run goes red for the reason a test run does, and `--only` picks benchmarks by the prefix rule
# it picks tests by.
mkdir -p "$tmp/bench/lib" "$tmp/bench/bad"
cat >"$tmp/bench/lib/lib.zg" <<'EOF'
pub fn sum(n: int) -> int {
	mut t := 0
	mut i := 0
	for i < n {
		t = t + i
		i = i + 1
	}
	return t
}
EOF
cat >"$tmp/bench/lib/lib_test.zg" <<'EOF'
#[test]
fn test_sum() {
	assert sum(4) == 6
}

#[bench]
fn bench_sum() {
	assert sum(100) == 4950
}

#[bench]
fn bench_broken() {
	assert sum(3) == 4
}
EOF
cat >"$tmp/bench/bad/bad_test.zg" <<'EOF'
#[bench]
fn bench_takes(n: int) {
}

#[bench]
fn bench_gives() -> int {
	return 1
}
EOF

bq=$("$ZERG" test "$tmp/bench/lib" 2>&1)
bqstat=$?
[ "$bqstat" -eq 0 ] && printf '%s\n' "$bq" | grep -q '^  ok    test_sum$' && ! printf '%s\n' "$bq" | grep -q 'bench_'
say "a run without --bench measured a benchmark, or did not pass (status $bqstat): $bq" $?

bm=$("$ZERG" test --bench "$tmp/bench/lib" 2>&1)
bmstat=$?
[ "$bmstat" -eq 1 ]
say "a benchmark that raised did not fail the run (status $bmstat): $bm" $?

printf '%s\n' "$bm" | grep -Eq '^  bench bench_sum +[0-9]+ runs  [0-9]+\.[0-9][0-9] ns/op$'
say "a benchmark was not reported with its runs and its time per run: $bm" $?

printf '%s\n' "$bm" | grep -q '^  FAIL  bench_broken$' && printf '%s\n' "$bm" | grep -q 'assert sum(3) == 4'
say "the benchmark that raised was not reported FAIL with its claim: $bm" $?

printf '%s\n' "$bm" | grep -q '^1 measured$' && printf '%s\n' "$bm" | grep -q '^  ok    test_sum$'
say "a benchmark run did not run the tests too, or did not count what it measured: $bm" $?

bo=$("$ZERG" test --bench --only bench_sum "$tmp/bench/lib" 2>&1)
bostat=$?
[ "$bostat" -eq 0 ] && ! printf '%s\n' "$bo" | grep -q 'bench_broken' && printf '%s\n' "$bo" | grep -q '^  bench bench_sum '
say "--only did not pick the benchmark it named and only that one (status $bostat): $bo" $?

bb=$("$ZERG" test --bench "$tmp/bench/bad" 2>&1)
bbstat=$?
[ "$bbstat" -eq 2 ] && printf '%s\n' "$bb" | grep -q 'bad_test\.zg:2:1: the benchmark `bench_takes` declares a parameter' &&
	printf '%s\n' "$bb" | grep -q 'bad_test\.zg:6:1: the benchmark `bench_gives` declares `-> int`'
say "a benchmark with a parameter or a return type was not refused with a place (status $bbstat): $bb" $?

[ -z "$(find "$tmp/bench" -name 'zerg_test_driver_*')" ]
say "a benchmark run left its driver beside the package" $?

# --- the floor -----------------------------------------------------------------------------
#
# 132 assertions today. The floor is what keeps this from reporting success after a rewrite
# that stops asserting — the failure every gate here is written against, one level up.
MIN_ASSERTS=${MIN_ASSERTS:-132}
total=$((pass + fail))
if [ "$total" -lt "$MIN_ASSERTS" ]; then
	printf 'test-runner-check: %s assertions were made, below the floor of %s — the gate did not run itself\n' \
		"$total" "$MIN_ASSERTS" >&2
	exit 1
fi

if [ "$fail" -ne 0 ]; then
	printf 'test-runner-check: %s of %s assertions failed\n' "$fail" "$total" >&2
	printf '%s\n' "$out" >&2
	exit 1
fi

printf 'test-runner-check: %s assertions — both paths, a failure, a skip, a crash, an early exit and an empty tree that says so in its status, packages run at once and reported in order, `##` examples held as a test, a run pointed at one file, a module named after its own directory, a user `stdlib/` directory however it is spelled, a `#[test]` written outside a `*_test.zg` and one declaring a return type, a fixture built once, chained, torn down in reverse, broken, unnamed and circular, and a `#[bench]` measured only when asked, failing when it raises and refused when it takes a parameter or returns\n' "$total"
