package runtime

import (
	"bytes"
	"context"
	"errors"
	"fmt"
	"io/fs"
	"os"
	"os/exec"
	"path/filepath"
	"regexp"
	"strings"
	"syscall"
	"testing"
	"time"
)

// findCC locates a C compiler, or "" when none is installed.
func findCC() string {
	for _, name := range []string{"cc", "clang", "gcc"} {
		if p, err := exec.LookPath(name); err == nil {
			return p
		}
	}
	return ""
}

// buildConcurrent compiles a C driver against the core runtime plus the concurrency
// units and returns the binary. Every scheduler test opens with the same six lines, and
// spelling them out each time buries what the test is actually about.
func buildConcurrent(t *testing.T, name, src string) string {
	t.Helper()
	return buildUnits(t, name, src, true, "")
}

// buildCore is buildConcurrent without the scheduler: a driver that runs on the one thread
// it started on links the core runtime and nothing else. That is the shape of a
// non-concurrent program, whose user code runs on main's native stack through the entry.c
// shims — which is what the stack-overflow tests need in order to fault there.
func buildCore(t *testing.T, name, src string) string {
	t.Helper()
	return buildUnits(t, name, src, false, "")
}

// buildUnits links every materialized unit but `except` (none when it is "").
func buildUnits(t *testing.T, name, src string, conc bool, except string) string {
	t.Helper()
	cc := findCC()
	if cc == "" {
		t.Skip("no C compiler found")
	}
	dir := t.TempDir()
	cfiles, err := Materialize(dir)
	if err != nil {
		t.Fatalf("materialize: %v", err)
	}
	if conc {
		cfiles = append(cfiles, ConcurrencyCUnits(dir, HostArch())...)
	}
	driver := filepath.Join(dir, name+".c")
	if err := os.WriteFile(driver, []byte(src), 0o644); err != nil {
		t.Fatalf("write driver: %v", err)
	}
	bin := filepath.Join(dir, name+".bin")
	args := append([]string{"-std=c11", "-I", dir, "-o", bin, driver}, coreUnitsExcept(cfiles, except)...)
	if out, err := exec.Command(cc, args...).CombinedOutput(); err != nil {
		t.Fatalf("cc failed: %v\n%s", err, out)
	}
	return bin
}

// runBounded runs bin under a deadline and returns its STDOUT and exit code; stderr is
// dropped, since an abort's diagnostic goes there and would interleave with the assertions.
//
// The deadline is the point of this helper. Everything the scheduler tests guard against —
// a lost wake-up, a deadlock the detector stopped catching, a timer that never fires, a
// waiter left dangling in a queue — presents as a program that simply never finishes, and
// a test that hangs eats the whole suite's budget without naming what broke.
//
// `workers` is the ZRT_WORKERS value: "1" forces the single-worker path, which is how a
// bug in the scheduler's logic is told apart from a race between workers. Every test here
// runs both ways, because each has caught a failure the other did not.
func runBounded(t *testing.T, bin, workers string, d time.Duration) (string, int) {
	t.Helper()
	out, _, code := runBoundedStreams(t, bin, workers, d)
	return out, code
}

// runBoundedStreams is runBounded with the abort diagnostic KEPT. The `Kind: text` line
// the abort contract makes normative lands on stderr, so the tests that read it — the ones
// asserting a kind, and the two stack-overflow ones — need the stream every other test here
// deliberately drops.
func runBoundedStreams(t *testing.T, bin, workers string, d time.Duration) (string, string, int) {
	t.Helper()
	ctx, cancel := context.WithTimeout(context.Background(), d)
	defer cancel()
	cmd := exec.CommandContext(ctx, bin)
	if workers != "" {
		cmd.Env = append(os.Environ(), "ZRT_WORKERS="+workers)
	}
	var stdout, stderr bytes.Buffer
	cmd.Stdout = &stdout
	cmd.Stderr = &stderr
	err := cmd.Run()
	if ctx.Err() != nil {
		t.Fatalf("%s (ZRT_WORKERS=%q) did not finish within %s; output so far %q",
			filepath.Base(bin), workers, d, stdout.String())
	}
	var exit *exec.ExitError
	switch {
	case err == nil:
		return stdout.String(), stderr.String(), 0
	case errors.As(err, &exit):
		return stdout.String(), stderr.String(), exit.ExitCode()
	default:
		t.Fatalf("run %s: %v", bin, err)
		return "", "", 0
	}
}

// workerModes are the two scheduler shapes every concurrency test is run under: the
// machine's real worker count, and one worker.
var workerModes = []string{"", "1"}

// TestEmbedShipsTree asserts the runtime tree is embedded and Materialize lays
// down the header plus exactly the C translation units the driver links.
func TestEmbedShipsTree(t *testing.T) {
	dir := t.TempDir()
	cfiles, err := Materialize(dir)
	if err != nil {
		t.Fatalf("materialize: %v", err)
	}
	if _, err := os.Stat(filepath.Join(dir, "zergrt.h")); err != nil {
		t.Fatalf("zergrt.h not materialized: %v", err)
	}
	got := map[string]bool{}
	for _, c := range cfiles {
		got[filepath.Base(c)] = true
	}
	for _, want := range []string{"alloc.c", "ref.c", "list.c", "map.c", "unwind.c", "entry.c", "sys.c", "fmt.c", "conv.c", "str.c", "walk.c"} {
		if !got[want] {
			t.Errorf("materialized C files missing %s (got %v)", want, cfiles)
		}
	}
	if len(cfiles) != len(got) || len(got) != 11 {
		t.Errorf("expected 11 C units, got %v", cfiles)
	}
}

// TestRuntimeCompilesAndRuns is the runtime's own smoke: it compiles the C tree
// with a small driver that exercises the Ref refcount (drop runs once, at the
// last release), the cleanup(defer) stack ordering, and the abort/unwind entry
// shim (an aborting main returns non-zero after running its pending defer).
func TestRuntimeCompilesAndRuns(t *testing.T) {
	cc := findCC()
	if cc == "" {
		t.Skip("no C compiler found")
	}
	dir := t.TempDir()
	cfiles, err := Materialize(dir)
	if err != nil {
		t.Fatalf("materialize: %v", err)
	}

	driver := filepath.Join(dir, "smoke.c")
	if err := os.WriteFile(driver, []byte(smokeC), 0o644); err != nil {
		t.Fatalf("write driver: %v", err)
	}

	bin := filepath.Join(dir, "smoke.bin")
	args := append([]string{"-std=c11", "-I", dir, "-o", bin, driver}, cfiles...)
	if out, err := exec.Command(cc, args...).CombinedOutput(); err != nil {
		t.Fatalf("cc failed: %v\n%s", err, out)
	}

	// Capture stdout only: zrt_abort reports "boom" on stderr (expected), which
	// would otherwise interleave with the buffered stdout assertions.
	out, err := exec.Command(bin).Output()
	if err != nil {
		t.Fatalf("smoke run failed: %v\n%s", err, out)
	}
	want := "drops=1\ndefer-order=BA\nabort-run=1\n"
	if string(out) != want {
		t.Fatalf("smoke output = %q, want %q", out, want)
	}
}

// mapSanFlags are the sanitizer flags the map memory tests compile under: ASan +
// UBSan with no recover, so any heap error or UB aborts the run. macOS has no
// LeakSanitizer, so the driver's own counting allocator asserts alloc/free balance.
var mapSanFlags = []string{"-fsanitize=address,undefined", "-fno-sanitize-recover=all"}

// coreUnitsExcept returns the materialized core C units with the named file removed, so
// a test can substitute its own translation unit (here: a counting allocator in place
// of alloc.c).
func coreUnitsExcept(cfiles []string, drop string) []string {
	out := make([]string, 0, len(cfiles))
	for _, c := range cfiles {
		if filepath.Base(c) != drop {
			out = append(out, c)
		}
	}
	return out
}

// TestMapCompilesAndRuns drives map.c under ASan+UBSan with a COUNTING allocator
// (alloc.c is swapped out for the driver's zrt_alloc/zrt_free) so alloc/free balance
// stands in for the LeakSanitizer macOS lacks. It exercises every memory path the
// design calls out: a map[str,int] that grows past the 0.75 load factor (copy + drop),
// a map[int, Ref[int]] value (copy/drop through the val vtable), a nested map value, a
// key-miss abort (KeyError caught by a guard handler), and insertion-order iteration.
func TestMapCompilesAndRuns(t *testing.T) {
	cc := findCC()
	if cc == "" {
		t.Skip("no C compiler found")
	}
	dir := t.TempDir()
	cfiles, err := Materialize(dir)
	if err != nil {
		t.Fatalf("materialize: %v", err)
	}
	units := coreUnitsExcept(cfiles, "alloc.c") // driver supplies a counting zrt_alloc/zrt_free

	driver := filepath.Join(dir, "map_smoke.c")
	if err := os.WriteFile(driver, []byte(mapSmokeC), 0o644); err != nil {
		t.Fatalf("write driver: %v", err)
	}
	bin := filepath.Join(dir, "map_smoke.bin")
	args := append(append([]string{"-std=c11", "-I", dir, "-o", bin, driver}, mapSanFlags...), units...)
	if out, err := exec.Command(cc, args...).CombinedOutput(); err != nil {
		t.Fatalf("cc failed: %v\n%s", err, out)
	}

	// Capture stdout only: the key-miss path may report on stderr under a plain handler,
	// though the guard handler here suppresses it.
	out, err := exec.Command(bin).Output()
	if err != nil {
		t.Fatalf("map smoke run failed: %v\n%s", err, out)
	}
	want := "str-order=a=1,bb=2,ccc=3,dddd=4,eeeee=5,ffffff=6,ggggggg=7,hhhhhhhh=8,iiiiiiiii=9,jjjjjjjjjj=10\n" +
		"str-get=3/miss\n" +
		"str-update=99\n" +
		"copy-indep=1/1000\n" +
		"ref-sum=60\n" +
		"nested=2:3\n" +
		"cow-map=1/1:2:3\n" +
		"cow-orig=0:3\n" +
		"cow-list=6/16\n" +
		"cow-struct=1,10/2,50\n" +
		"key-miss-abort=1\n" +
		"live=0\n"
	if string(out) != want {
		t.Fatalf("map smoke output = %q, want %q", out, want)
	}
}

// mapSmokeC drives map.c through every memory path under a counting allocator. It builds
// vtables by hand exactly as the emitter would: int/str keys use the built-in Hash, a
// Ref value routes copy/drop through zrt_ref_copy/zrt_release, a nested map value through
// zrt_map_copy/zrt_map_drop.
const mapSmokeC = `
#include "zergrt.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

/* counting allocator: alloc.c is not linked, so these ARE zrt_alloc/zrt_free. */
static long g_live;
void *zrt_alloc(size_t n) { void *p = malloc(n); if (p != NULL) { g_live++; } return p; }
void zrt_free(void *p) { if (p != NULL) { g_live--; free(p); } }

static const zrt_map_vt vt_str_int = { zrt_hash_str, zrt_eq_str, NULL, NULL, NULL, NULL };
static const zrt_map_vt vt_int_int = { zrt_hash_int, zrt_eq_int, NULL, NULL, NULL, NULL };

static void ref_val_copy(void *dst, const void *src) { *(void **)dst = zrt_ref_copy(*(void *const *)src); }
static void ref_val_drop(void *v) { zrt_release(*(void **)v); }
static const zrt_map_vt vt_int_ref = { zrt_hash_int, zrt_eq_int, NULL, NULL, ref_val_copy, ref_val_drop };

static void map_val_copy(void *dst, const void *src) { zrt_map_copy((zrt_map *)dst, (const zrt_map *)src); }
static void map_val_drop(void *v) { zrt_map_drop((zrt_map *)v); }
static const zrt_map_vt vt_int_map = { zrt_hash_int, zrt_eq_int, NULL, NULL, map_val_copy, map_val_drop };

static void list_val_copy(void *dst, const void *src) { zrt_list_copy((zrt_list *)dst, (const zrt_list *)src); }
static void list_val_drop(void *v) { zrt_list_drop((zrt_list *)v); }
static const zrt_map_vt vt_int_list = { zrt_hash_int, zrt_eq_int, NULL, NULL, list_val_copy, list_val_drop };

/* a struct value { int64 n; list[int] xs }, copied and dropped field by field as the
 * emitter's struct thunks do */
typedef struct { int64_t n; zrt_list xs; } row;
static void row_copy(void *dst, const void *src) {
    ((row *)dst)->n = ((const row *)src)->n;
    zrt_list_copy(&((row *)dst)->xs, &((const row *)src)->xs);
}
static void row_drop(void *v) { zrt_list_drop(&((row *)v)->xs); }
static const zrt_map_vt vt_int_row = { zrt_hash_int, zrt_eq_int, NULL, NULL, row_copy, row_drop };

static int64_t list_sum(const zrt_list *l) {
    int64_t s = 0;
    for (size_t i = 0; i < zrt_list_len(l); i++) { s += *(int64_t *)zrt_list_at_ref((zrt_list *)l, i); }
    return s;
}

int main(void) {
    /* --- map[str,int]: insert 10 keys (grows past load factor 0.75 from nbuckets 8),
     * prove INSERTION-order iteration, get hit/miss, and an update in place. --- */
    static const char *keys[10] = {"a","bb","ccc","dddd","eeeee","ffffff","ggggggg","hhhhhhhh","iiiiiiiii","jjjjjjjjjj"};
    zrt_map m;
    zrt_map_init(&m, sizeof(const char *), sizeof(int64_t), &vt_str_int);
    for (int i = 0; i < 10; i++) {
        const char *k = keys[i]; int64_t v = i + 1;
        zrt_map_set(&m, &k, &v);
    }
    printf("str-order=");
    for (size_t i = 0; i < zrt_map_len(&m); i++) {
        const char *k = *(const char **)zrt_map_key_at(&m, i);
        int64_t v = *(int64_t *)zrt_map_val_at(&m, i);
        printf("%s%s=%lld", i ? "," : "", k, (long long)v);
    }
    printf("\n");

    const char *q = "ccc";
    int64_t *hit = (int64_t *)zrt_map_get(&m, &q);
    const char *qm = "zzz";
    void *miss = zrt_map_get(&m, &qm);
    printf("str-get=%lld/%s\n", (long long)(hit ? *hit : -1), miss == NULL ? "miss" : "hit");

    /* update in place (hit path: old val dropped [POD no-op], new stored, surplus key dropped). */
    const char *ku = "eeeee"; int64_t nv = 99;
    zrt_map_set(&m, &ku, &nv);
    printf("str-update=%lld\n", (long long)*(int64_t *)zrt_map_index(&m, &ku));

    /* --- deep copy independence: copy m, mutate the copy, original unchanged. --- */
    zrt_map c;
    zrt_map_copy(&c, &m);
    const char *ka = "a"; int64_t big = 1000;
    zrt_map_set(&c, &ka, &big);
    printf("copy-indep=%lld/%lld\n",
        (long long)*(int64_t *)zrt_map_index(&m, &ka),
        (long long)*(int64_t *)zrt_map_index(&c, &ka));
    zrt_map_drop(&c);
    zrt_map_drop(&m);

    /* --- map[int, Ref[int]]: value copy/drop routes through the Ref refcount. --- */
    zrt_map rm;
    zrt_map_init(&rm, sizeof(int64_t), sizeof(void *), &vt_int_ref);
    for (int i = 0; i < 3; i++) {
        int64_t k = i;
        void *box = zrt_ref_alloc(sizeof(int64_t), NULL);
        *(int64_t *)zrt_ref_payload(box) = (i + 1) * 10; /* 10,20,30 */
        zrt_map_set(&rm, &k, &box); /* box ownership moves into the entry */
    }
    zrt_map rc;
    zrt_map_copy(&rc, &rm); /* val_copy retains each box */
    int64_t sum = 0;
    for (size_t i = 0; i < zrt_map_len(&rc); i++) {
        void *box = *(void **)zrt_map_val_at(&rc, i);
        sum += *(int64_t *)zrt_ref_payload(box);
    }
    printf("ref-sum=%lld\n", (long long)sum); /* 60 */
    zrt_map_drop(&rc);
    zrt_map_drop(&rm);

    /* --- nested map value map[int, map[int,int]]: copy/drop through the val vtable. --- */
    zrt_map outer;
    zrt_map_init(&outer, sizeof(int64_t), sizeof(zrt_map), &vt_int_map);
    for (int i = 0; i < 2; i++) {
        zrt_map inner;
        zrt_map_init(&inner, sizeof(int64_t), sizeof(int64_t), &vt_int_int);
        for (int j = 0; j < i + 2; j++) { int64_t k = j, v = j; zrt_map_set(&inner, &k, &v); }
        int64_t ok = i;
        zrt_map_set(&outer, &ok, &inner); /* inner moves into the entry */
    }
    int64_t o0 = 0, o1 = 1;
    zrt_map *in0 = (zrt_map *)zrt_map_index(&outer, &o0);
    zrt_map *in1 = (zrt_map *)zrt_map_index(&outer, &o1);
    printf("nested=%zu:%zu\n", zrt_map_len(in0), zrt_map_len(in1)); /* 2:3 */

    /* --- copy-on-write: a copy shares the table until written; a write to the copy (the
     * emitted read-modify-store: copy the value out, change it, set it back) never shows
     * through the original, nor one to the original through the copy. --- */
    zrt_map oc;
    zrt_map_copy(&oc, &outer);
    int shared = oc.entries == outer.entries;
    zrt_map v0;
    zrt_map_copy(&v0, (zrt_map *)zrt_map_index(&oc, &o0));
    int64_t nk = 50, nvv = 50;
    zrt_map_set(&v0, &nk, &nvv);
    zrt_map_set(&oc, &o0, &v0);
    printf("cow-map=%d/%d:%zu:%zu\n", shared, oc.entries != outer.entries,
        zrt_map_len((zrt_map *)zrt_map_index(&outer, &o0)), zrt_map_len((zrt_map *)zrt_map_index(&oc, &o0)));
    zrt_map oc2;
    zrt_map_copy(&oc2, &outer);
    zrt_map fresh;
    zrt_map_init(&fresh, sizeof(int64_t), sizeof(int64_t), &vt_int_int);
    zrt_map_set(&outer, &o1, &fresh); /* the write lands on the original this time */
    printf("cow-orig=%zu:%zu\n", zrt_map_len((zrt_map *)zrt_map_index(&outer, &o1)),
        zrt_map_len((zrt_map *)zrt_map_index(&oc2, &o1))); /* 0:3 */
    zrt_map_drop(&oc2);
    zrt_map_drop(&oc);
    zrt_map_drop(&outer);

    zrt_map lm;
    zrt_map_init(&lm, sizeof(int64_t), sizeof(zrt_list), &vt_int_list);
    zrt_list xs;
    zrt_list_init(&xs, sizeof(int64_t), NULL);
    for (int64_t j = 1; j <= 3; j++) { zrt_list_push(&xs, &j); }
    zrt_map_set(&lm, &o0, &xs);
    zrt_map lc;
    zrt_map_copy(&lc, &lm);
    zrt_list ys;
    zrt_list_copy(&ys, (zrt_list *)zrt_map_index(&lc, &o0));
    int64_t ten = 10;
    zrt_list_push(&ys, &ten);
    zrt_map_set(&lc, &o0, &ys);
    printf("cow-list=%lld/%lld\n", (long long)list_sum((zrt_list *)zrt_map_index(&lm, &o0)),
        (long long)list_sum((zrt_list *)zrt_map_index(&lc, &o0))); /* 6/16 */
    zrt_map_drop(&lc);
    zrt_map_drop(&lm);

    zrt_map sm;
    zrt_map_init(&sm, sizeof(int64_t), sizeof(row), &vt_int_row);
    row r0;
    r0.n = 1;
    zrt_list_init(&r0.xs, sizeof(int64_t), NULL);
    zrt_list_push(&r0.xs, &ten);
    zrt_map_set(&sm, &o0, &r0);
    zrt_map sc;
    zrt_map_copy(&sc, &sm);
    row r1;
    row_copy(&r1, zrt_map_index(&sc, &o0));
    r1.n = 2;
    zrt_list_set(&r1.xs, 0, &nvv);
    zrt_map_set(&sc, &o0, &r1);
    row *ro = (row *)zrt_map_index(&sm, &o0);
    row *rc2 = (row *)zrt_map_index(&sc, &o0);
    printf("cow-struct=%lld,%lld/%lld,%lld\n", (long long)ro->n, (long long)list_sum(&ro->xs),
        (long long)rc2->n, (long long)list_sum(&rc2->xs)); /* 1,10/2,50 */
    zrt_map_drop(&sc);
    zrt_map_drop(&sm);

    /* --- key-miss abort: m[k] on a miss raises KeyError; a guard handler catches it. --- */
    zrt_map km;
    zrt_map_init(&km, sizeof(int64_t), sizeof(int64_t), &vt_int_int);
    int64_t only = 7, onlyv = 7;
    zrt_map_set(&km, &only, &onlyv);
    int aborted = 0;
    zrt_frame fr;
    zrt_handler_push_catch(&fr);
    if (setjmp(fr.buf) == 0) {
        int64_t bad = 8;
        zrt_map_index(&km, &bad); /* longjmps to fr */
    } else {
        aborted = 1;
        zrt_err_drop(zrt_taken_err()); /* the landing takes the Err, as an emitted guard does */
    }
    zrt_handler_pop(&fr);
    zrt_map_drop(&km);
    printf("key-miss-abort=%d\n", aborted);

    printf("live=%ld\n", g_live);
    return 0;
}
`

// TestEmbedHasNoStrayFiles guards that only the intended sources are embedded.
func TestEmbedHasNoStrayFiles(t *testing.T) {
	var names []string
	_ = fs.WalkDir(Files, ".", func(p string, d fs.DirEntry, err error) error {
		if err == nil && !d.IsDir() {
			names = append(names, p)
		}
		return nil
	})
	for _, n := range names {
		if !strings.HasSuffix(n, ".c") && !strings.HasSuffix(n, ".h") && !strings.HasSuffix(n, ".S") {
			t.Errorf("unexpected embedded file %q", n)
		}
	}
}

// TestSchedulerCompilesAndRuns is the concurrency smoke: it links the core runtime
// with the scheduler and the host's context switch, then drives zrt_spawn and the
// nil-main entry shim. It asserts the spawned coroutines actually run, each on its own
// stack, and that main can observe them finishing.
//
// It counts rather than naming who printed what. Two coroutines that both become
// runnable can occupy two workers at once, so the order their output reaches the pipe
// in is not a property of the scheduler — asserting it would make this test fail on a
// machine with more cores rather than on a bug.
func TestSchedulerCompilesAndRuns(t *testing.T) {
	bin := buildConcurrent(t, "sched_smoke", schedSmokeC)

	want := "main\nran=2 sum=3\n"
	for _, w := range workerModes {
		out, code := runBounded(t, bin, w, 20*time.Second)
		if out != want || code != 0 {
			t.Fatalf("ZRT_WORKERS=%q: scheduler smoke = %q exit=%d, want %q exit=0", w, out, code, want)
		}
	}
}

// TestWorkersIsACount holds ZRT_WORKERS to being the pool size. The driver spawns one more
// spinner than the cap allows workers, and each spins without parking until every spinner is
// running at once, which never happens, or its spin budget runs out. A coroutine that never
// parks holds its worker, so the most spinners ever running together IS the worker count: a
// count, a count past the cap, a number too long for any integer, and values that are not a
// positive count and read as one.
func TestWorkersIsACount(t *testing.T) {
	bin := buildConcurrent(t, "sched_count", workerCountC)

	for _, tc := range []struct{ env, want string }{
		{"2", "max=2\n"},
		{"3", "max=3\n"},
		{"64", "max=16\n"},
		{"184467440737095516170", "max=16\n"},
		{"1", "max=1\n"},
		{"0", "max=1\n"},
		{"many", "max=1\n"},
	} {
		out, code := runBounded(t, bin, tc.env, 60*time.Second)
		if out != tc.want || code != 0 {
			t.Fatalf("ZRT_WORKERS=%q: worker count = %q exit=%d, want %q exit=0", tc.env, out, code, tc.want)
		}
	}
}

// workerCountC prints the most coroutines ever running together. Each spinner counts itself
// in, spins until all of them are in or its budget is spent, and counts itself out; none
// parks until it sends, so each holds one worker for its whole spin.
const workerCountC = `
#include "zergrt.h"
#include <stdatomic.h>
#include <stdio.h>

#define SPINNERS 17
#define BUDGET 20000000L

static atomic_int g_running;
static atomic_int g_max;

static void spinner(void *env) {
    zrt_chan *ch = (zrt_chan *)env;
    int now = atomic_fetch_add(&g_running, 1) + 1;
    for (long i = 0; i < BUDGET && now < SPINNERS; i++) {
        int seen = atomic_load(&g_max);
        while (now > seen && !atomic_compare_exchange_weak(&g_max, &seen, now)) {
        }
        now = atomic_load(&g_running);
    }
    atomic_fetch_sub(&g_running, 1);
    long one = 1;
    zrt_chan_send(ch, &one);
    zrt_chan_sender_release(ch);
}

static void prog_main(void) {
    zrt_chan *ch = zrt_chan_new(sizeof(long), SPINNERS, NULL);
    for (int k = 0; k < SPINNERS; k++) {
        zrt_spawn(spinner, zrt_chan_sender_copy(ch), NULL);
    }
    zrt_chan_copy(ch);
    zrt_chan_sender_release(ch);

    long v;
    while (zrt_chan_recv(ch, &v) == 0) {
    }
    printf("max=%d\n", atomic_load(&g_max));
    zrt_chan_release(ch);
}

int main(void) {
    return zrt_sched_main_nil(prog_main);
}
`

// TestChannelsCompileAndRun is the slice-C2 channel smoke: it links the runtime with
// the scheduler and channels and drives all four behaviours the design calls out — a
// buffered producer, an unbuffered rendezvous, auto-close on the last sender leaving
// (recv -> Right/StopIteration), and a crashing last sender closing its channel with a
// crash Err (recv -> Right/Err). Each producer runs as a coroutine that parks/rendezvous
// with main, proving park/wake across a real context switch.
func TestChannelsCompileAndRun(t *testing.T) {
	bin := buildConcurrent(t, "chan_smoke", chanSmokeC)

	want := "A=1\nA=2\nA-closed err=0\n" +
		"B=10\nB=20\nB-closed err=0\n" +
		"C=1 r=0\nC-crash r=1 err=boom kind=3\n"
	for _, w := range workerModes {
		out, code := runBounded(t, bin, w, 20*time.Second)
		if out != want || code != 0 {
			t.Fatalf("ZRT_WORKERS=%q: channel smoke = %q exit=%d, want %q exit=0", w, out, code, want)
		}
	}
}

// chanSmokeC drives channels through their four moving parts. Each producer coroutine
// receives the channel as its env; a sender registers its release on the cleanup stack
// (as the compiler does for a channel parameter) so a crash auto-closes it. main holds a
// receive-only copy (rc only) so the object survives the sender's close until main reads
// the Right and releases it.
const chanSmokeC = `
#include "zergrt.h"
#include <stdio.h>

static void chan_sender_drop(void *slot) {
    zrt_chan **s = (zrt_chan **)slot;
    if (*s != NULL) { zrt_chan_sender_release(*s); }
}

static void producer_buffered(void *env) {
    zrt_chan *ch = (zrt_chan *)env;
    long v = 1; zrt_chan_send(ch, &v);
    v = 2;     zrt_chan_send(ch, &v);
    zrt_chan_sender_release(ch);
}

static void producer_rendezvous(void *env) {
    zrt_chan *ch = (zrt_chan *)env;
    long v = 10; zrt_chan_send(ch, &v);
    v = 20;      zrt_chan_send(ch, &v);
    zrt_chan_sender_release(ch);
}

static void producer_crash(void *env) {
    zrt_chan *ch = (zrt_chan *)env;
    zrt_defer(chan_sender_drop, &ch); /* released on every exit, incl. the crash unwind */
    long v = 1; zrt_chan_send(ch, &v);
    zrt_abort_kind(ZRT_ERR_IO, "boom"); /* unhandled: closes ch with THIS Err, kind and all */
}

static void prog_main(void) {
    long out;

    /* A: buffered (cap 2). main is a receive-only holder; producer is the sole sender. */
    zrt_chan *a = zrt_chan_new(sizeof(long), 2, NULL);
    zrt_chan_copy(a);
    zrt_spawn(producer_buffered, a, NULL);
    while (zrt_chan_recv(a, &out) == 0) { printf("A=%ld\n", out); }
    printf("A-closed err=%d\n", zrt_chan_close_err(a).kind != ZRT_ERR_STOP_ITERATION);
    zrt_chan_release(a);

    /* B: unbuffered rendezvous (cap 0). */
    zrt_chan *b = zrt_chan_new(sizeof(long), 0, NULL);
    zrt_chan_copy(b);
    zrt_spawn(producer_rendezvous, b, NULL);
    while (zrt_chan_recv(b, &out) == 0) { printf("B=%ld\n", out); }
    printf("B-closed err=%d\n", zrt_chan_close_err(b).kind != ZRT_ERR_STOP_ITERATION);
    zrt_chan_release(b);

    /* C: crashing last sender closes with a crash Err. */
    zrt_chan *c = zrt_chan_new(sizeof(long), 0, NULL);
    zrt_chan_copy(c);
    zrt_spawn(producer_crash, c, NULL);
    int r1 = zrt_chan_recv(c, &out);
    printf("C=%ld r=%d\n", out, r1);
    int r2 = zrt_chan_recv(c, &out);
    printf("C-crash r=%d err=%s kind=%d\n", r2, zrt_chan_close_err(c).msg, zrt_chan_close_err(c).kind);
    zrt_chan_release(c);
}

int main(void) {
    return zrt_sched_main_nil(prog_main);
}
`

// TestChannelDropsWhatItsBufferHolds is #334: a channel freed with values still buffered
// gives each one back through the drop it was made with, once, oldest first. The ring has
// wrapped before the free, so an element is found from `head` and not from slot 0.
func TestChannelDropsWhatItsBufferHolds(t *testing.T) {
	bin := buildConcurrent(t, "chan_drop", chanDropC)

	want := "recv=1\ndropped=2,3,4,\n"
	for _, w := range workerModes {
		out, code := runBounded(t, bin, w, 20*time.Second)
		if out != want || code != 0 {
			t.Fatalf("ZRT_WORKERS=%q: buffered drop = %q exit=%d, want %q exit=0", w, out, code, want)
		}
	}
}

const chanDropC = `
#include "zergrt.h"
#include <stdio.h>

static void note_drop(void *elem) { printf("%ld,", *(long *)elem); }

static void prog_main(void) {
    zrt_chan *ch = zrt_chan_new(sizeof(long), 3, note_drop);
    long v, out;
    v = 1; zrt_chan_send(ch, &v);
    v = 2; zrt_chan_send(ch, &v);
    v = 3; zrt_chan_send(ch, &v);
    zrt_chan_recv(ch, &out);
    printf("recv=%ld\n", out);
    v = 4; zrt_chan_send(ch, &v);
    printf("dropped=");
    zrt_chan_sender_release(ch);
    printf("\n");
}

int main(void) {
    return zrt_sched_main_nil(prog_main);
}
`

// schedSmokeC spawns two coroutines from a nil main and waits for both through a
// channel. Waiting is not ceremony: main returning ends the program, so a coroutine
// that must finish has to be driven to a channel-observed completion — this is the
// shape every concurrent Zerg program now has to take.
const schedSmokeC = `
#include "zergrt.h"
#include <stdio.h>

typedef struct { zrt_chan *ch; long id; } co_env;

static void co_send(void *env) {
    co_env *e = (co_env *)env;
    zrt_chan_send(e->ch, &e->id);
    zrt_chan_sender_release(e->ch);
    zrt_free(e);
}

static void spawn_sender(zrt_chan *ch, long id) {
    co_env *e = (co_env *)zrt_alloc(sizeof(co_env));
    e->ch = zrt_chan_sender_copy(ch);
    e->id = id;
    zrt_spawn(co_send, e, NULL);
}

static void prog_main(void) {
    printf("main\n");
    zrt_chan *ch = zrt_chan_new(sizeof(long), 2, NULL);
    spawn_sender(ch, 1);
    spawn_sender(ch, 2);
    zrt_chan_copy(ch);
    zrt_chan_sender_release(ch); /* main keeps a receive-only hold */

    long v, ran = 0, sum = 0;
    while (zrt_chan_recv(ch, &v) == 0) { ran++; sum += v; }
    printf("ran=%ld sum=%ld\n", ran, sum);
    zrt_chan_release(ch);
}

int main(void) {
    return zrt_sched_main_nil(prog_main);
}
`

// smokeC drives the runtime through its three moving parts and prints one line
// each so the Go test can assert observable behavior.
const smokeC = `
#include "zergrt.h"
#include <stdio.h>

static int g_drops;
static void count_drop(void *payload) { (void)payload; g_drops++; }

static char g_order[3];
static int  g_oi;
static void mark_a(void *env) { (void)env; g_order[g_oi++] = 'A'; }
static void mark_b(void *env) { (void)env; g_order[g_oi++] = 'B'; }

static int g_aborted_defer;
static void abort_defer(void *env) { (void)env; g_aborted_defer = 1; }

static zrt_result_nil aborting_main(void) {
    zrt_defer(abort_defer, NULL);
    zrt_abort("boom");           /* longjmps to zrt_run, running abort_defer */
    return zrt_result_ok();      /* unreached */
}

int main(void) {
    /* Ref refcount: copy (retain) then two releases; drop runs once at rc==0. */
    void *r = zrt_ref_alloc(sizeof(long), count_drop);
    *(long *)zrt_ref_payload(r) = 42;
    void *r2 = zrt_ref_copy(r);  /* retains and returns the same box */
    zrt_release(r);
    zrt_release(r2);
    printf("drops=%d\n", g_drops);

    /* cleanup(defer) stack runs LIFO: push A then B, unwind runs B then A. */
    size_t mark = zrt_scope_mark();
    zrt_defer(mark_a, NULL);
    zrt_defer(mark_b, NULL);
    zrt_unwind_to(mark);
    g_order[g_oi] = 0;
    printf("defer-order=%s\n", g_order);

    /* abort/unwind entry shim: aborting main returns non-zero, defer ran. */
    int rc = zrt_run(aborting_main);
    printf("abort-run=%d\n", g_aborted_defer);
    return rc == 0 ? 3 : 0;  /* expect non-zero rc from the aborting run */
}
`

// TestConcurrencyStress hammers the M:N scheduler with far more coroutines than
// workers, all contending on a few channels, and checks the ONE thing a race would
// disturb: the arithmetic. Every producer sends a known set of values and every
// consumer adds what it receives, so the total is fixed no matter which worker ran
// which coroutine or in what order — a lost wake-up, a doubly-queued coroutine, or a
// hand-off delivered twice all show up as a wrong sum or a hang.
//
// It is deliberately run many times: a race that survives one pass is common, and one
// that survives thirty is rarer. This is evidence, not proof.
//
// And it is run with one worker as well as with the machine's own count. That mode used
// to be untested here, and it was hiding a livelock: with several channels closing at
// different times, `select` kept re-scanning instead of parking, and the coroutines that
// would have unstuck it were sitting runnable behind the one worker that never yielded.
// Several workers hid it, because another worker ran them.
func TestConcurrencyStress(t *testing.T) {
	bin := buildConcurrent(t, "stress", stressC)

	const runs = 30
	want := "sum=49500 closed=10\n"
	for _, w := range workerModes {
		for i := 0; i < runs; i++ {
			out, code := runBounded(t, bin, w, 30*time.Second)
			if out != want || code != 0 {
				t.Fatalf("stress run %d (ZRT_WORKERS=%q) = %q exit=%d, want %q exit=0", i, w, out, code, want)
			}
		}
	}
}

// stressC: 10 producers over 4 channels, each sending 0..99, and one consumer draining
// them all through a select until every channel has closed. 10*(0+..+99) = 49500.
const stressC = `
#include "zergrt.h"
#include <stdio.h>

#define NCHAN 4
#define NPROD 10
#define NVALS 100

static zrt_chan *chans[NCHAN];
static long total;

typedef struct { zrt_chan *ch; } prod_env;

static void producer(void *env) {
    prod_env *e = (prod_env *)env;
    for (long v = 0; v < NVALS; v++) {
        zrt_chan_send(e->ch, &v);
    }
    zrt_chan_sender_release(e->ch);   /* this producer's handle */
    zrt_free(e);
}

static void prog(void) {
    for (int i = 0; i < NCHAN; i++) {
        chans[i] = zrt_chan_new(sizeof(long), 8, NULL);
    }
    for (int p = 0; p < NPROD; p++) {
        prod_env *e = (prod_env *)zrt_alloc(sizeof(prod_env));
        e->ch = zrt_chan_sender_copy(chans[p % NCHAN]);
        zrt_spawn(producer, e, NULL);
    }
    /* main gives up its own sender on each channel, keeping the holder */
    for (int i = 0; i < NCHAN; i++) {
        zrt_chan_copy(chans[i]);
        zrt_chan_sender_release(chans[i]);
    }

    long vals[NCHAN];
    for (;;) {
        zrt_sel_case cs[NCHAN];
        for (int i = 0; i < NCHAN; i++) {
            cs[i].op = ZRT_SEL_RECV;
            cs[i].ch = chans[i];
            cs[i].val = &vals[i];
        }
        int pick = zrt_select(cs, NCHAN, false, true);
        if (pick == ZRT_SEL_DONE) {
            break;
        }
        /* an arm that fires has a VALUE: a clean close drops the arm instead of firing it */
        total += vals[pick];
    }
    for (int i = 0; i < NCHAN; i++) {
        zrt_chan_release(chans[i]);
    }
    printf("sum=%ld closed=%d\n", total, NPROD);
}

int main(void) { return zrt_sched_main_nil(prog); }
`

// TestSelectReceivesInSendOrder holds a channel to the order its one sender wrote. The
// stress above sums what it reads, and a sum is the same in any order, so it could not see
// a select read `3` before `2`: a select scans with each channel's lock and releases it
// before it pushes its waiter, a sender can fill the ring in that gap, and the next sender
// used to hand its value straight to the waiter past the ones in the ring.
//
// The overtake needs two workers in that gap at once, so this is a race the test samples
// rather than a schedule it forces; one long stream per run is where it shows most often.
const selectOrderRuns = 8

func TestSelectReceivesInSendOrder(t *testing.T) {
	bin := buildConcurrent(t, "select_order", selectOrderC)

	want := "in order: 300000\n"
	for _, w := range workerModes {
		for i := 0; i < selectOrderRuns; i++ {
			out, code := runBounded(t, bin, w, 60*time.Second)
			if out != want || code != 0 {
				t.Fatalf("select order run %d (ZRT_WORKERS=%q) = %q exit=%d, want %q exit=0", i, w, out, code, want)
			}
		}
	}
}

// selectOrderC: one producer sends 0..NVALS-1 through a two-slot buffer, and main reads them
// with a single-arm select until the channel closes, naming the first value out of place.
const selectOrderC = `
#include "zergrt.h"
#include <stdio.h>

#define NVALS 300000

static void producer(void *env) {
    zrt_chan *ch = (zrt_chan *)env;
    for (long v = 0; v < NVALS; v++) {
        zrt_chan_send(ch, &v);
    }
    zrt_chan_sender_release(ch);
}

static void prog(void) {
    zrt_chan *ch = zrt_chan_new(sizeof(long), 2, NULL);
    zrt_spawn(producer, zrt_chan_sender_copy(ch), NULL);
    zrt_chan_copy(ch);
    zrt_chan_sender_release(ch); /* main keeps a holder and gives up its sender */

    long want = 0;
    for (;;) {
        long v;
        zrt_sel_case cs[1] = {{ZRT_SEL_RECV, ch, &v}};
        int pick = zrt_select(cs, 1, false, true);
        if (pick == ZRT_SEL_DONE) {
            break;
        }
        if (v != want) {
            printf("out of order: wanted %ld, got %ld\n", want, v);
            zrt_chan_release(ch);
            return;
        }
        want++;
    }
    zrt_chan_release(ch);
    printf("in order: %ld\n", want);
}

int main(void) { return zrt_sched_main_nil(prog); }
`

// TestMainReturnEndsProgram pins the program lifetime: main's coroutine finishing ends
// the program, and a `spawn` still in flight is abandoned where it stands rather than
// drained (docs/code/coroutine.md, Termination & deadlock). The worker here is parked on
// a channel main holds the only sender for, so under the old drain-to-empty scheduler
// this program could not terminate at all — which is why the case is worth a test rather
// than a comment.
//
// It asserts the two things that do not depend on which worker ran what: the exit code is
// main's, and the sentinel only reachable by outliving main never prints. It deliberately
// does NOT assert that the worker failed to start; a coroutine already on a CPU runs to
// its next scheduling point, and that point is a property of the machine, not the design.
func TestMainReturnEndsProgram(t *testing.T) {
	bin := buildConcurrent(t, "lifetime", lifetimeC)
	for _, w := range workerModes {
		out, code := runBounded(t, bin, w, 20*time.Second)
		if code != 7 {
			t.Errorf("ZRT_WORKERS=%q: exit = %d, want main's 7", w, code)
		}
		if !strings.Contains(out, "main-end\n") {
			t.Errorf("ZRT_WORKERS=%q: main did not run to its end: %q", w, out)
		}
		if strings.Contains(out, "worker-end") {
			t.Errorf("ZRT_WORKERS=%q: an abandoned coroutine outlived main: %q", w, out)
		}
	}
}

// lifetimeC: the worker announces itself on `ready` so main knows it is really running,
// then parks forever on `never`. main takes the announcement and returns 7.
const lifetimeC = `
#include "zergrt.h"
#include <stdio.h>

typedef struct { zrt_chan *ready; zrt_chan *never; } wenv;

static void worker(void *env) {
    wenv *e = (wenv *)env;
    long v = 1;
    zrt_chan_send(e->ready, &v);
    zrt_chan_sender_release(e->ready);
    zrt_chan_recv(e->never, &v);   /* main holds the only sender: this never returns */
    printf("worker-end\n");        /* reachable only by outliving main */
}

static int64_t prog_main(void) {
    zrt_chan *ready = zrt_chan_new(sizeof(long), 0, NULL);
    zrt_chan *never = zrt_chan_new(sizeof(long), 0, NULL);
    wenv *e = (wenv *)zrt_alloc(sizeof(wenv));
    e->ready = zrt_chan_sender_copy(ready);
    e->never = zrt_chan_copy(never);   /* receive-only: adds no sender */
    zrt_spawn(worker, e, NULL);

    long v;
    zrt_chan_recv(ready, &v);      /* the worker is live and about to park */
    printf("main-end\n");
    return 7;
}

int main(void) { return zrt_sched_main_int(prog_main); }
`

// TestSchedMainArgs covers the scheduler's args entry: main runs as coroutine 0 and still
// receives the list zrt_os_args built, hands it to a coroutine it spawns, and the _int shim
// carries main's answer out as the exit status. The list holds two arguments, so a shim that
// handed main an empty or stale list answers a different count.
func TestSchedMainArgs(t *testing.T) {
	want := "main 2\nworker 2\n"
	for _, tc := range []struct {
		name, entry, prog string
		code              int
	}{
		{"nil", "zrt_sched_main_args_nil", "prog_nil", 0},
		{"int", "zrt_sched_main_args_int", "prog_int", 2},
	} {
		t.Run(tc.name, func(t *testing.T) {
			src := strings.NewReplacer("ENTRY", tc.entry, "PROG", tc.prog).Replace(schedArgsC)
			bin := buildConcurrent(t, "sched_args_"+tc.name, src)
			for _, w := range workerModes {
				out, code := runBounded(t, bin, w, 20*time.Second)
				if out != want || code != tc.code {
					t.Errorf("ZRT_WORKERS=%q: out=%q exit=%d, want %q exit=%d", w, out, code, want, tc.code)
				}
			}
		})
	}
}

// schedArgsC: main reports the count it was handed, a worker reports it back over a
// channel, and main drops its list. ENTRY is the shim under test and PROG the shape it takes.
const schedArgsC = `
#include "zergrt.h"
#include <stdio.h>

typedef struct { zrt_chan *out; long n; } wenv;

static void worker(void *env) {
    wenv *e = (wenv *)env;
    zrt_chan_send(e->out, &e->n);
    zrt_chan_sender_release(e->out);
}

static int64_t prog_int(zrt_list args) {
    long n = (long)zrt_list_len(&args);
    printf("main %ld\n", n);
    zrt_chan *out = zrt_chan_new(sizeof(long), 1, NULL);
    wenv *e = (wenv *)zrt_alloc(sizeof(wenv));
    e->out = zrt_chan_sender_copy(out);
    e->n = n;
    zrt_spawn(worker, e, NULL);
    long got = 0;
    zrt_chan_recv(out, &got);
    printf("worker %ld\n", got);
    zrt_list_drop(&args);
    return got;
}

static void prog_nil(zrt_list args) { (void)prog_int(args); }

int main(void) {
    char *argv[] = {"prog", "one", "two", NULL};
    return ENTRY(PROG, zrt_os_args(3, argv));
}
`

// TestDeadlockIsACleanAbort covers DeadlockError as the spec writes it: an abort like any
// other, so it unwinds, runs the pending `defer`s, and a `guard` catches it with the
// DeadlockError kind rather than the process dying uncatchably where it stood.
//
// The second half is the part that would otherwise only show up as memory corruption. The
// scheduler resumes a PARKED coroutine to carry the raise, and that coroutine's waiter is
// a struct on the stack the abort is about to unwind — so the raise must take it back out
// of the channel's queue first. A dangling waiter is invisible until something hands off
// to it, which is why the driver goes on to send one value: it lands in the SECOND
// receive's variable, or it lands in a dead frame and the receive never completes.
func TestDeadlockIsACleanAbort(t *testing.T) {
	t.Run("caught", func(t *testing.T) {
		bin := buildConcurrent(t, "deadlock_caught", deadlockCaughtC)
		want := "caught kind=7\nsecond-recv r=0 v=42\ndefer ran\n"
		for _, w := range workerModes {
			out, code := runBounded(t, bin, w, 20*time.Second)
			if out != want || code != 0 {
				t.Errorf("ZRT_WORKERS=%q: out=%q exit=%d, want %q exit=0", w, out, code, want)
			}
		}
	})
	t.Run("uncaught", func(t *testing.T) {
		bin := buildConcurrent(t, "deadlock_fatal", deadlockFatalC)
		want := "before\ndefer ran\n"
		for _, w := range workerModes {
			out, code := runBounded(t, bin, w, 20*time.Second)
			if out != want || code != 1 {
				t.Errorf("ZRT_WORKERS=%q: out=%q exit=%d, want %q exit=1", w, out, code, want)
			}
		}
	})
}

// deadlockCaughtC: main receives on a channel it holds the only sender for, so nothing can
// ever hand off — the detector resumes main to raise, a guard catches it, and the program
// carries on. The receive AFTER the catch is the regression: it uses a different target
// variable from the first, so a waiter left behind by the raise would take the value into
// the dead frame and this receive would hang instead of answering 42.
const deadlockCaughtC = `
#include "zergrt.h"
#include <stdio.h>
#include <setjmp.h>

static void say_defer(void *env) { (void)env; printf("defer ran\n"); }

static void sender(void *env) {
    zrt_chan *ch = (zrt_chan *)env;
    long v = 42;
    zrt_chan_send(ch, &v);
    zrt_chan_sender_release(ch);
}

static void prog(void) {
    zrt_chan *ch = zrt_chan_new(sizeof(long), 0, NULL);
    zrt_defer(say_defer, NULL);

    long first = 0;
    zrt_frame f;
    zrt_handler_push_catch(&f);
    if (setjmp(f.buf) == 0) {
        zrt_chan_recv(ch, &first);   /* nobody can ever send: the detector raises here */
        zrt_handler_pop(&f);
        printf("no raise (WRONG)\n");
        return;
    }
    zrt_handler_pop(&f);
    printf("caught kind=%d\n", zrt_taken_err().kind);

    long second = 0;
    zrt_spawn(sender, zrt_chan_sender_copy(ch), NULL);
    int r = zrt_chan_recv(ch, &second);
    printf("second-recv r=%d v=%ld\n", r, second);
    zrt_chan_release(ch);
}

int main(void) { return zrt_sched_main_nil(prog); }
`

// deadlockFatalC: the same deadlock with no guard over it. The abort still unwinds — the
// defer runs — and main dying ends the program with main's non-zero outcome, which is the
// exit code the old hard-exit produced, now reached the clean way. A second coroutine is
// parked alongside so the deadlock is a real cycle rather than a lone coroutine.
const deadlockFatalC = `
#include "zergrt.h"
#include <stdio.h>

static void say_defer(void *env) { (void)env; printf("defer ran\n"); }

static void sleeper(void *env) {
    zrt_chan *ch = (zrt_chan *)env;
    long v;
    zrt_chan_recv(ch, &v);
    printf("sleeper woke (WRONG)\n");
}

static void prog(void) {
    zrt_chan *other = zrt_chan_new(sizeof(long), 0, NULL);
    zrt_spawn(sleeper, zrt_chan_sender_copy(other), NULL);

    zrt_chan *ch = zrt_chan_new(sizeof(long), 0, NULL);
    zrt_defer(say_defer, NULL);
    printf("before\n");
    fflush(stdout);

    long v;
    zrt_chan_recv(ch, &v);
    printf("after (WRONG)\n");
}

int main(void) { return zrt_sched_main_nil(prog); }
`

// TestBuiltinAbortsNameTheirKind pins the line shape the abort contract makes normative
// (docs/conformance.md, "Runtime abort contract"): a built-in error's abort LINE is
// `Kind: text`, where the text is the runtime's to word but the `Kind:` prefix is not. It
// used to be spelled into each `zrt_abort_kind` literal, and the two the concurrency work
// added were the two that forgot — which is what this caught. `zrt_report` builds the prefix
// now, from the kind, for every site at once; a taxonomy error whose own line will not say
// which kind it is makes the conformance claim false for the reader who only ever sees
// stderr, and this is the half of that contract the runtime's own aborts owe.
func TestBuiltinAbortsNameTheirKind(t *testing.T) {
	cases := []struct {
		name   string
		src    string
		prefix string
	}{
		{"send_on_closed", sendOnClosedC, "SendOnClosedError: "},
		{"deadlock", deadlockFatalC, "DeadlockError: "},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			bin := buildConcurrent(t, tc.name, tc.src)
			for _, w := range workerModes {
				_, errOut, code := runBoundedStreams(t, bin, w, 20*time.Second)
				if code != 1 {
					t.Errorf("ZRT_WORKERS=%q: exit=%d, want 1", w, code)
				}
				// The prefix is the assertion, not the whole line: the text after it is
				// explicitly not normative, and a second detection can add a line below.
				if !strings.HasPrefix(errOut, tc.prefix) {
					t.Errorf("ZRT_WORKERS=%q: stderr=%q, want it to start %q", w, errOut, tc.prefix)
				}
				if strings.TrimSpace(strings.TrimPrefix(errOut, tc.prefix)) == "" {
					t.Errorf("ZRT_WORKERS=%q: stderr=%q is a kind with no text", w, errOut)
				}
			}
		})
	}
}

// TestRaisedErrRendersItsKind pins the other half of that contract: the `Kind: ` prefix is
// a property of the abort LINE and not of the message, so an Err a program built and raised
// itself reports exactly as an intrinsic one does.
//
// The two paths used to differ, and the difference was invisible from here because every
// runtime literal spelled the prefix into itself — `zrt_abort_kind(ZRT_ERR_INDEX,
// "IndexError: index out of range")`. A program's own `raise ValueError("bad input")` built
// the same kind with a message that had no prefix in it, so it reached stderr as `bad
// input` and docs/conformance.md's claim held only for errors the runtime raised itself.
//
// The untyped case is the reason the prefix cannot simply always be there: a bare
// `raise "…"` builds an Err with NO kind, and there is nothing to name.
func TestRaisedErrRendersItsKind(t *testing.T) {
	cases := []struct {
		name string
		stmt string
		want string
	}{
		{"constructed", `zrt_raise_err(zrt_err_new_kind(ZRT_ERR_VALUE, "bad input"));`, "ValueError: bad input\n"},
		{"intrinsic", `zrt_abort_kind(ZRT_ERR_INDEX, "index out of range");`, "IndexError: index out of range\n"},
		{"untyped", `zrt_abort("boom");`, "boom\n"},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			bin := buildCore(t, "raise_"+tc.name, fmt.Sprintf(abortLineC, tc.stmt))
			_, errOut, code := runBoundedStreams(t, bin, "", 20*time.Second)
			if code != 1 {
				t.Errorf("exit=%d, want 1", code)
			}
			// The WHOLE line, unlike the concurrency cases above: these messages are
			// this test's own, so there is no non-normative text to leave room for.
			if errOut != tc.want {
				t.Errorf("stderr=%q, want %q", errOut, tc.want)
			}
		})
	}
}

// TestAbortDuringUnwindChainsTheInFlightErr pins #483: an abort raised while another one
// unwinds to the same handler does not lose the first. The later Err reaches the handler with
// the in-flight one as its cause — below any cause it already had, without touching the
// cell that cause lives in — and a `guard` inside the unwind catches its own raise and leaves
// the outer Err where it was.
func TestAbortDuringUnwindChainsTheInFlightErr(t *testing.T) {
	bin := buildCore(t, "unwind_chain", unwindChainC)
	out, errOut, code := runBoundedStreams(t, bin, "", 20*time.Second)
	want := "defer: second > first\n" +
		"drop: dropped > first\n" +
		"third: second > third > first\n" +
		"inner: caught: inner\n" +
		"inner: first\n" +
		"from: second > user > first\n" +
		"from: user cell kept=1\n"
	if code != 0 || out != want {
		t.Errorf("exit=%d stdout=%q, want 0 and %q (stderr %q)", code, out, want, errOut)
	}
}

// TestUnguardedDoubleAbortReportsBoth pins the report timing #483 leaves alone: each abort
// is reported before its unwind, so a defer that aborts during an unhandled one adds a line.
func TestUnguardedDoubleAbortReportsBoth(t *testing.T) {
	bin := buildCore(t, "unwind_double", unwindDoubleC)
	_, errOut, code := runBoundedStreams(t, bin, "", 20*time.Second)
	if want := "ValueError: first\nIOError: second\n"; code != 1 || errOut != want {
		t.Errorf("exit=%d stderr=%q, want 1 and %q", code, errOut, want)
	}
}

// unwindChainC raises "first" under a guard, with cleanups that abort while it unwinds.
const unwindChainC = `
#include "zergrt.h"
#include <stdio.h>

static zrt_err g_user;
static void *g_cell;

static void raise_second(void *env) { (void)env; zrt_raise_err(zrt_err_new_kind(ZRT_ERR_IO, "second")); }
static void raise_third(void *env) { (void)env; zrt_raise_err(zrt_err_new_kind(ZRT_ERR_KEY, "third")); }
static void raise_from(void *env) { (void)env; zrt_raise_err(zrt_err_copy(g_user)); }
static void cell_drop(void *p) { (void)p; zrt_raise_err(zrt_err_new_kind(ZRT_ERR_IO, "dropped")); }

static void print_chain(const char *name, zrt_err e) {
    printf("%s: %s", name, e.msg);
    for (zrt_err *c = e.cause; c != NULL; c = c->cause) {
        printf(" > %s", c->msg);
    }
    printf("\n");
}

static void guarded(void *env) {
    (void)env;
    zrt_frame fr;
    zrt_handler_push_catch(&fr);
    if (setjmp(fr.buf) == 0) {
        zrt_raise_err(zrt_err_new_kind(ZRT_ERR_KEY, "inner"));
    } else {
        zrt_err e = zrt_taken_err();
        print_chain("inner: caught", e);
        zrt_err_drop(e);
    }
    zrt_handler_pop(&fr);
}

static void run(const char *name, void (*a)(void *), void (*b)(void *), void *env) {
    zrt_frame fr;
    zrt_handler_push_catch(&fr);
    if (setjmp(fr.buf) == 0) {
        if (b != NULL) {
            zrt_defer(b, env);
        }
        zrt_defer(a, env);
        zrt_raise_err(zrt_err_new_kind(ZRT_ERR_VALUE, "first"));
    } else {
        zrt_err e = zrt_taken_err();
        print_chain(name, e);
        zrt_err_drop(e);
    }
    zrt_handler_pop(&fr);
}

int main(void) {
    run("defer", raise_second, NULL, NULL);
    g_cell = zrt_ref_alloc(sizeof(int64_t), cell_drop);
    run("drop", zrt_defer_release, NULL, &g_cell);
    run("third", raise_third, raise_second, NULL);
    run("inner", guarded, NULL, NULL);
    g_user = zrt_err_chain(zrt_err_new_kind(ZRT_ERR_IO, "second"), zrt_err_new_kind(ZRT_ERR_VALUE, "user"));
    run("from", raise_from, NULL, NULL);
    printf("from: user cell kept=%d\n", g_user.cause->cause == NULL);
    zrt_err_drop(g_user);
    return 0;
}
`

// unwindDoubleC is the same "first" with no guard: the root handler reports both aborts.
const unwindDoubleC = `
#include "zergrt.h"

static void raise_second(void *env) { (void)env; zrt_raise_err(zrt_err_new_kind(ZRT_ERR_IO, "second")); }

static void prog(void) {
    zrt_defer(raise_second, NULL);
    zrt_raise_err(zrt_err_new_kind(ZRT_ERR_VALUE, "first"));
}

int main(void) { return zrt_main_run_nil(prog); }
`

// abortLineC aborts once, with no handler anywhere: the last-resort arm of the abort core,
// which is the shape a program that raises out of main has.
const abortLineC = `
#include "zergrt.h"

int main(void) {
    %s
    return 0;
}
`

// sendOnClosedC: main gives up the only send end, which closes the channel cleanly, then
// sends on the receive handle it kept. Nothing can take that value and nothing ever will,
// so the send is the dead letter the abort is for. The receive handle is also what keeps
// the channel alive across the release — sender_release drops the refcount too, and the
// last drop frees it.
const sendOnClosedC = `
#include "zergrt.h"
#include <stdio.h>

static void prog(void) {
    zrt_chan *ch = zrt_chan_new(sizeof(long), 1, NULL);
    zrt_chan *rx = zrt_chan_copy(ch);   /* a receive handle: refcount only, not a sender */
    zrt_chan_sender_release(ch);        /* the last sender leaves: the channel closes clean */
    printf("before\n");
    fflush(stdout);

    long v = 1;
    zrt_chan_send(rx, &v);
    printf("after (WRONG)\n");
}

int main(void) { return zrt_sched_main_nil(prog); }
`

// TestSelectResolvesClosedChannels pins how `select` ends when the channels it watches
// stop producing. The three answers follow the language's own split between an ABSENCE and
// a FAILURE (docs/code/coroutine.md, the `select` section):
//
//   - every watched receive channel closed CLEANLY, with no `close` arm and no `_`: each
//     arm is an absence, so each is dropped from the wait, and a select with nothing left
//     to wait for is waiting for something that cannot happen -> DeadlockError;
//   - a channel closed by a CRASH is a failure, so it is RAISED carrying the producer's own
//     Err, message and kind and all. It is never handed to an arm, which is what makes it
//     impossible for a receiver to run over it without noticing;
//   - a `_` arm does NOT absorb an exhausted select: "nothing ready yet" would be a lie
//     once nothing can ever be ready, and a loop around that lie spins. The clean-close
//     case therefore still raises, `_` or no `_`.
func TestSelectResolvesClosedChannels(t *testing.T) {
	bin := buildConcurrent(t, "select_closed", selectClosedC)
	want := "all-clean: kind=7\ncrash: msg=producer died kind=3\ndefault: kind=7\n"
	for _, w := range workerModes {
		out, code := runBounded(t, bin, w, 20*time.Second)
		if out != want || code != 0 {
			t.Errorf("ZRT_WORKERS=%q: out=%q exit=%d, want %q exit=0", w, out, code, want)
		}
	}
}

// selectClosedC drives the three closure answers in turn. `quiet` ends normally so its
// channel closes clean; `crasher` aborts with a kind, so its channel closes carrying that
// very Err.
const selectClosedC = `
#include "zergrt.h"
#include <stdio.h>
#include <setjmp.h>

static void chan_sender_drop(void *slot) {
    zrt_chan **s = (zrt_chan **)slot;
    if (*s != NULL) { zrt_chan_sender_release(*s); }
}

static void quiet(void *env) { zrt_chan_sender_release((zrt_chan *)env); }

static void crasher(void *env) {
    zrt_chan *ch = (zrt_chan *)env;
    zrt_defer(chan_sender_drop, &ch);   /* released on the crash unwind, closing ch */
    zrt_abort_kind(ZRT_ERR_IO, "producer died");
}

/* hand the channel to a coroutine and give up main's own sender, so the coroutine
 * leaving is what closes it. */
static zrt_chan *closed_by(void (*body)(void *)) {
    zrt_chan *ch = zrt_chan_new(sizeof(long), 0, NULL);
    zrt_spawn(body, zrt_chan_sender_copy(ch), NULL);
    zrt_chan_copy(ch);
    zrt_chan_sender_release(ch);
    return ch;
}

/* wait_shut blocks until ch is closed. Each case below is about how a select resolves
 * once every arm has shut, and without this the select can run while one producer has
 * not been scheduled yet — it would then answer the arm that HAS closed, correctly, and
 * the test would be asserting a different question than the one it means to ask. A
 * receive on a channel with no values does exactly this wait: it returns only on close. */
static void wait_shut(zrt_chan *ch) {
    long v;
    zrt_chan_recv(ch, &v);
}

static void case_all_clean(void) {
    zrt_chan *a = closed_by(quiet), *b = closed_by(quiet);
    wait_shut(a); wait_shut(b);
    long v;
    zrt_sel_case cs[2] = {{ZRT_SEL_RECV, a, &v}, {ZRT_SEL_RECV, b, &v}};
    zrt_frame f;
    zrt_handler_push_catch(&f);
    if (setjmp(f.buf) == 0) {
        int pick = zrt_select(cs, 2, false, false);   /* no close arm, no _ */
        zrt_handler_pop(&f);
        printf("all-clean: no raise, pick=%d (WRONG)\n", pick);
    } else {
        zrt_handler_pop(&f);
        printf("all-clean: kind=%d\n", zrt_taken_err().kind);
    }
    zrt_chan_release(a); zrt_chan_release(b);
}

/* the crash is RAISED, so it is caught rather than returned */
static void case_crash(void) {
    zrt_chan *a = closed_by(quiet), *b = closed_by(crasher);
    wait_shut(a); wait_shut(b);
    long v;
    zrt_sel_case cs[2] = {{ZRT_SEL_RECV, a, &v}, {ZRT_SEL_RECV, b, &v}};
    zrt_frame f;
    zrt_handler_push_catch(&f);
    if (setjmp(f.buf) == 0) {
        int pick = zrt_select(cs, 2, false, false);
        zrt_handler_pop(&f);
        printf("crash: no raise, pick=%d (WRONG)\n", pick);
    } else {
        zrt_handler_pop(&f);
        zrt_err e = zrt_taken_err();
        printf("crash: msg=%s kind=%d\n", e.msg, e.kind);
    }
    zrt_chan_release(a); zrt_chan_release(b);
}

/* the non-blocking arm is about "nothing ready YET", so it does not answer an
 * exhausted select: once nothing can be ready, that answer would be a lie */
static void case_default(void) {
    zrt_chan *a = closed_by(quiet);
    wait_shut(a);
    long v;
    zrt_sel_case cs[1] = {{ZRT_SEL_RECV, a, &v}};
    zrt_frame f;
    zrt_handler_push_catch(&f);
    if (setjmp(f.buf) == 0) {
        int pick = zrt_select(cs, 1, true, false);
        zrt_handler_pop(&f);
        printf("default: no raise, pick=%d (WRONG)\n", pick);
    } else {
        zrt_handler_pop(&f);
        printf("default: kind=%d\n", zrt_taken_err().kind);
    }
    zrt_chan_release(a);
}

static void prog(void) { case_all_clean(); case_crash(); case_default(); }
int main(void) { return zrt_sched_main_nil(prog); }
`

// TestTimerParksAndWakes covers the timer leaf the stdlib's `after`/`ticker` are built on.
// The driver is `after(d)` written in C — a coroutine that sleeps and then sends — because
// that is the whole shape of the feature: the runtime owns only the sleep, and a timer is
// a channel like any other.
//
// Three assertions, one per requirement. The select fires on the timer arm rather than
// raising, which proves a pending sleep suspends the deadlock detector — the arm it waits
// beside can never produce, so without that suspension this program would abort instead of
// waiting. The elapsed time is at least the requested one, so the sleep is a deadline and
// not a yield. And the CPU burned is a small fraction of the time waited, which is the
// no-busy-wait requirement stated as something a test can actually see.
func TestTimerParksAndWakes(t *testing.T) {
	bin := buildConcurrent(t, "timer", timerC)
	want := "pick=1 waited-full=1 cpu-under-tenth=1\n"
	for _, w := range workerModes {
		out, code := runBounded(t, bin, w, 30*time.Second)
		if out != want || code != 0 {
			t.Errorf("ZRT_WORKERS=%q: out=%q exit=%d, want %q exit=0", w, out, code, want)
		}
	}
}

const timerC = `
#include "zergrt.h"
#include <stdio.h>
#include <sys/resource.h>

#define SLEEP_MS 200
#define SLEEP_NS ((int64_t)SLEEP_MS * 1000000)

typedef struct { zrt_chan *ch; int64_t ns; } tenv;

/* stdlib after(d), in C: sleep the duration, then hand one value to the channel and let
 * go of it. Unit 5 writes this in Zerg over the same leaf. */
static void after_body(void *env) {
    tenv *e = (tenv *)env;
    zrt_sleep_ns(e->ns);
    long v = 1;
    zrt_chan_send(e->ch, &v);
    zrt_chan_sender_release(e->ch);
    zrt_free(e);
}

static long cpu_ms(void) {
    struct rusage r;
    getrusage(RUSAGE_SELF, &r);
    return (r.ru_utime.tv_sec + r.ru_stime.tv_sec) * 1000
         + (r.ru_utime.tv_usec + r.ru_stime.tv_usec) / 1000;
}

static void prog(void) {
    zrt_chan *timer = zrt_chan_new(sizeof(long), 1, NULL);
    zrt_chan *work = zrt_chan_new(sizeof(long), 1, NULL);  /* main holds its sender: never fires */
    tenv *e = (tenv *)zrt_alloc(sizeof(tenv));
    e->ch = zrt_chan_sender_copy(timer);
    e->ns = SLEEP_NS;
    zrt_spawn(after_body, e, NULL);
    zrt_chan_copy(timer);
    zrt_chan_sender_release(timer);

    int64_t t0 = zrt_time_mono();
    long c0 = cpu_ms();
    long v;
    zrt_sel_case cs[2] = {{ZRT_SEL_RECV, work, &v, 0}, {ZRT_SEL_RECV, timer, &v, 0}};
    int pick = zrt_select(cs, 2, false, false);   /* no done, no _: a deadlock would raise */
    long waited = (long)((zrt_time_mono() - t0) / 1000000);
    long burned = cpu_ms() - c0;

    /* the clock is allowed a little slack either way; the CPU budget is a tenth of the
     * wait, which a spin would blow through by two orders of magnitude. */
    printf("pick=%d waited-full=%d cpu-under-tenth=%d\n",
           pick, waited + 5 >= SLEEP_MS, burned < SLEEP_MS / 10);
    zrt_chan_release(timer);
    zrt_chan_release(work);
}

int main(void) { return zrt_sched_main_nil(prog); }
`

// TestRefcountIsAtomic hammers Ref headers from real pthreads and asserts the counts they
// land on. A `spawn` hands a `Ref[T]` — and, since S2, every managed `str` — to a coroutine
// another worker thread may run, so two threads reach the same header.
//
// It asserts the COUNT rather than waiting for a sanitizer to catch the use-after-free a
// lost update eventually causes: a wrong number is deterministic where a timing window is
// not. The shape is many SHORT races rather than one long one, which is what makes it a
// gate — against the non-atomic count, ten cells of two thousand rounds each detects the bug
// 40 times out of 40, while a single cell of two hundred thousand missed it 3 times in 40.
// A probe that passes on broken code one run in thirteen is not one.
func TestRefcountIsAtomic(t *testing.T) {
	cc := findCC()
	if cc == "" {
		t.Skip("no C compiler found")
	}
	dir := t.TempDir()
	cfiles, err := Materialize(dir)
	if err != nil {
		t.Fatalf("materialize: %v", err)
	}

	driver := filepath.Join(dir, "rc_race.c")
	if err := os.WriteFile(driver, []byte(refcountRaceC), 0o644); err != nil {
		t.Fatalf("write driver: %v", err)
	}
	bin := filepath.Join(dir, "rc_race.bin")
	args := append([]string{"-std=c11", "-I", dir, "-pthread", "-o", bin, driver}, cfiles...)
	if out, err := exec.Command(cc, args...).CombinedOutput(); err != nil {
		t.Fatalf("cc failed: %v\n%s", err, out)
	}

	out, err := exec.Command(bin).Output()
	if err != nil {
		t.Fatalf("rc race run failed: %v\n%s", err, out)
	}
	const want = "retain-balance=ok\nimmortal=ok\ndrop-once=ok\n"
	if string(out) != want {
		t.Fatalf("refcount race = %q, want %q — a lost update means the count is not atomic", out, want)
	}
}

// refcountRaceC races THREADS threads over CELLS cells, each thread balancing every retain
// with a release, so a correct count returns to exactly 1 and no drop has run. It then
// checks the two things the fast path must keep: an immortal cell is never counted or
// freed, and the last release drops each cell exactly once.
const refcountRaceC = `
#include "zergrt.h"
#include <pthread.h>
#include <stdio.h>

#define THREADS 4
#define CELLS   10
#define ROUNDS  2000

static int g_drops;
static void count_drop(void *payload) { (void)payload; g_drops++; }

static void *hammer(void *arg) {
    void *ref = arg;
    for (int i = 0; i < ROUNDS; i++) {
        zrt_retain(ref);
        zrt_release(ref);
    }
    return NULL;
}

/* Shaped like the cell the BACKEND emits for a string literal — both emitters write a
 * struct of a zrt_ref_hdr followed by the bytes, brace-initialized with the sentinel — so
 * what is hammered here is the layout that actually exists, not a header on its own. */
static struct { zrt_ref_hdr h; char b[8]; } g_immortal = {{ZRT_RC_IMMORTAL, NULL}, {0}};

int main(void) {
    pthread_t th[THREADS];

    /* Many short races rather than one long one: each cell is a fresh window, and a lost
     * update anywhere leaves that cell off 1. */
    void *cells[CELLS];
    for (int c = 0; c < CELLS; c++) { cells[c] = zrt_ref_alloc(sizeof(int), count_drop); }
    for (int c = 0; c < CELLS; c++) {
        for (int i = 0; i < THREADS; i++) { pthread_create(&th[i], NULL, hammer, cells[c]); }
        for (int i = 0; i < THREADS; i++) { pthread_join(th[i], NULL); }
    }

    int balanced = (g_drops == 0);
    for (int c = 0; c < CELLS; c++) { balanced = balanced && ((zrt_ref_hdr *)cells[c])->rc == 1; }
    printf("retain-balance=%s\n", balanced ? "ok" : "LOST");

    for (int i = 0; i < THREADS; i++) { pthread_create(&th[i], NULL, hammer, &g_immortal); }
    for (int i = 0; i < THREADS; i++) { pthread_join(th[i], NULL); }
    printf("immortal=%s\n", g_immortal.h.rc == ZRT_RC_IMMORTAL ? "ok" : "TOUCHED");

    for (int c = 0; c < CELLS; c++) { zrt_release(cells[c]); }
    printf("drop-once=%s\n", g_drops == CELLS ? "ok" : "WRONG");
    return 0;
}
`

// TestFormatSpecIsBounded drives the `:spec` formatters with SPECS A PROGRAM CAN WRITE and
// asserts the runtime answers rather than dies. `zrt_fmt_float` builds a printf pattern out
// of the spec's own bytes — the precision digits and the trailing type letter — and then
// hands it a `double`, so a spec is a format string a caller controls:
//
//	f"{x:.6s}"   a double read as a `char *`      — a wild pointer dereference
//	f"{x:.6n}"   %n, which WRITES through its argument — a write-what-where primitive
//
// Both are reachable from ordinary source; both crashed. The digits are the other half:
// width and precision accumulate into a `long` with no bound, so twenty of them are signed
// overflow, and a precision wide enough truncates the pattern buffer into a conversion that
// is no longer one.
//
// It runs the hostile specs as SEPARATE PROCESSES because the answer to one is an abort:
// what the gate pins is that the abort is the runtime's own, by name, and not a signal —
// the same distinction scripts/reject-check.sh draws between a diagnostic and a crash. The
// valid specs run together and their output is pinned exactly, because a bound that also
// broke formatting would pass a test that only asked about the crash.
func TestFormatSpecIsBounded(t *testing.T) {
	cc := findCC()
	if cc == "" {
		t.Skip("no C compiler found")
	}
	dir := t.TempDir()
	cfiles, err := Materialize(dir)
	if err != nil {
		t.Fatalf("materialize: %v", err)
	}

	driver := filepath.Join(dir, "fmt_spec.c")
	if err := os.WriteFile(driver, []byte(fmtSpecC), 0o644); err != nil {
		t.Fatalf("write driver: %v", err)
	}
	bin := filepath.Join(dir, "fmt_spec.bin")
	args := append(append([]string{"-std=c11", "-I", dir, "-o", bin, driver}, mapSanFlags...), cfiles...)
	if out, err := exec.Command(cc, args...).CombinedOutput(); err != nil {
		t.Fatalf("cc failed: %v\n%s", err, out)
	}

	out, err := exec.Command(bin, "valid").Output()
	if err != nil {
		t.Fatalf("valid specs run failed: %v\n%s", err, out)
	}
	const want = "f-2=1.50\n" +
		"e-3=+1.500e+00\n" +
		"zero=00001.50\n" +
		"right=    1.50\n" +
		"int-hex=0xff\n" +
		"str-pad=  abc\n" +
		"char-ascii=A\n" +
		"char-wide=Ĭ\n" +
		"str-trunc=abcde\n"
	if string(out) != want {
		t.Fatalf("valid specs = %q, want %q — a bound that breaks formatting is not one", out, want)
	}

	// Each of these is a spec a program can write, and each must end the run the way every
	// other runtime refusal does: a ValueError on stderr and an ordinary exit status. A
	// SIGNAL here is the bug this test exists for.
	for _, spec := range []string{"type-s", "type-n", "wide-prec", "huge-width", "huge-prec", "char-past-max", "char-surrogate", "char-nul", "char-negative", "float-prec"} {
		cmd := exec.Command(bin, spec)
		var stderr strings.Builder
		cmd.Stderr = &stderr
		err := cmd.Run()
		if err == nil {
			t.Errorf("%s: the runtime accepted a spec it cannot render", spec)
			continue
		}
		ee, ok := err.(*exec.ExitError)
		if !ok {
			t.Errorf("%s: %v", spec, err)
			continue
		}
		if ws, ok := ee.Sys().(syscall.WaitStatus); ok && ws.Signaled() {
			t.Errorf("%s: died of signal %v instead of refusing by name\n%s", spec, ws.Signal(), stderr.String())
			continue
		}
		if !strings.Contains(stderr.String(), "ValueError") {
			t.Errorf("%s: wanted a ValueError, got: %s", spec, stderr.String())
		}
	}
}

// fmtSpecC formats one thing per argv selector, so the four specs that must end the run can
// each be a run of its own. The valid set is deliberately one of each shape the formatters
// take a different path for: a fixed float, a signed exponent, the sign-aware zero pad, a
// plain right pad, an integer with a base prefix, and a padded string.
const fmtSpecC = `
#include "zergrt.h"
#include <stdio.h>
#include <string.h>

static void say(const char *k, const char *v) { printf("%s=%s\n", k, v); zrt_str_release(v); }

int main(int argc, char **argv) {
    const char *what = argc > 1 ? argv[1] : "valid";
    if (strcmp(what, "valid") == 0) {
        say("f-2",     zrt_fmt_float(1.5, ".2f"));
        say("e-3",     zrt_fmt_float(1.5, "+.3e"));
        say("zero",    zrt_fmt_float(1.5, "08.2f"));
        say("right",   zrt_fmt_float(1.5, ">8.2f"));
        say("int-hex", zrt_fmt_int(255, "#x"));
        say("str-pad", zrt_fmt_str("abc", ">5"));
        say("char-ascii", zrt_fmt_int(65, "c"));
        say("char-wide", zrt_fmt_int(300, "c"));
        say("str-trunc", zrt_fmt_str("abcdefghij", ".5"));
        return 0;
    }
    if (strcmp(what, "type-s")     == 0) { say("out", zrt_fmt_float(1.5, ".6s")); }
    if (strcmp(what, "type-n")     == 0) { say("out", zrt_fmt_float(1.5, ".6n")); }
    if (strcmp(what, "wide-prec")  == 0) { say("out", zrt_fmt_float(1.5, ".99999999f")); }
    if (strcmp(what, "huge-width") == 0) { say("out", zrt_fmt_float(1.5, "99999999999999999999f")); }
    if (strcmp(what, "huge-prec")  == 0) { say("out", zrt_fmt_float(1.5, ".99999999999999999999f")); }
    if (strcmp(what, "char-past-max")  == 0) { say("out", zrt_fmt_int(1114112, "c")); }
    if (strcmp(what, "char-surrogate") == 0) { say("out", zrt_fmt_int(0xD800, "c")); }
    if (strcmp(what, "char-nul")       == 0) { say("out", zrt_fmt_int(0, "c")); }
    if (strcmp(what, "char-negative")  == 0) { say("out", zrt_fmt_int(-1, "c")); }
    if (strcmp(what, "float-prec")     == 0) { say("out", zrt_fmt_float(1.5, ".200f")); }
    return 0;
}
`

// TestRuntimeFormatsAreLiterals asserts that no printf-family call in the runtime takes a
// format string built at run time. That is the CLASS the float formatter's crash belonged
// to, rather than the crash itself: a pattern assembled from a spec's own bytes is a format
// string the program chose, and every such call is one `%n` away from a write primitive.
//
// It reads the sources rather than running anything, because a call that no input reaches
// today is still a call the next input might. The check is deliberately shape-based and
// strict — the format argument must OPEN with a quote — so the way to satisfy it is to write
// the literal at the call site, which is also the way to make it true.
func TestRuntimeFormatsAreLiterals(t *testing.T) {
	dir := t.TempDir()
	cfiles, err := Materialize(dir)
	if err != nil {
		t.Fatalf("materialize: %v", err)
	}
	// The map is the whole statement: which functions take a format, and which argument it
	// is. The regex finds candidates loosely — anything ending in `printf`, plus syslog —
	// and a name the map does not know is skipped, so adding one is one line in one place
	// rather than two lists to keep in step.
	call := regexp.MustCompile(`\b(\w*printf|syslog)\s*\(`)
	skip := map[string]int{
		"printf": 0, "vprintf": 0, "asprintf": 1, "vasprintf": 1,
		"snprintf": 2, "vsnprintf": 2, "sprintf": 1, "vsprintf": 1,
		"fprintf": 1, "vfprintf": 1, "dprintf": 1, "syslog": 1,
	}
	for _, c := range cfiles {
		src, err := os.ReadFile(c)
		if err != nil {
			t.Fatalf("read %s: %v", c, err)
		}
		for i, line := range strings.Split(string(src), "\n") {
			m := call.FindStringSubmatchIndex(line)
			if m == nil || strings.HasPrefix(strings.TrimSpace(line), "*") || strings.HasPrefix(strings.TrimSpace(line), "/*") {
				continue
			}
			name := line[m[2]:m[3]]
			args := splitArgs(line[m[1]:])
			n, ok := skip[name]
			if !ok {
				continue // not a call that takes a format
			}
			if len(args) <= n {
				// A CALL THIS CANNOT READ IS A FINDING, not a pass. Skipping one silently is
				// how a gate comes to depend on how the sources happen to be wrapped: the
				// day a call spans two lines it stops being checked and nothing says so.
				t.Errorf("%s:%d: %s spans lines, so its format cannot be read here: %s",
					filepath.Base(c), i+1, name, strings.TrimSpace(line))
				continue
			}
			if !strings.HasPrefix(strings.TrimSpace(args[n]), `"`) {
				t.Errorf("%s:%d: %s takes a format that is not a literal: %s",
					filepath.Base(c), i+1, name, strings.TrimSpace(line))
			}
		}
	}
}

// splitArgs splits an argument list at top-level commas, ignoring the ones inside nested
// parentheses or inside a string literal. It stops at the closing paren of the call.
func splitArgs(s string) []string {
	var out []string
	depth, start, inStr := 0, 0, false
	for i := 0; i < len(s); i++ {
		switch {
		case inStr:
			if s[i] == '\\' {
				i++
			} else if s[i] == '"' {
				inStr = false
			}
		case s[i] == '"':
			inStr = true
		case s[i] == '(' || s[i] == '[':
			depth++
		case s[i] == ')' && depth == 0:
			return append(out, s[start:i])
		case s[i] == ')' || s[i] == ']':
			depth--
		case s[i] == ',' && depth == 0:
			out = append(out, s[start:i])
			start = i + 1
		}
	}
	return append(out, s[start:])
}

// TestStackOverflowNamedOnMainStack pins the narrowed runtime-abort deviation
// (docs/conformance.md): a runaway recursion on main's native stack no longer dies as
// a bare signal. The fault is named — `StackOverflowError: stack overflow` on stderr —
// and the process exits 1, the message-then-status shape every other abort has. The
// pending `defer`s are still skipped; that half of the deviation stands, and nothing
// here asserts otherwise.
func TestStackOverflowNamedOnMainStack(t *testing.T) {
	bin := buildCore(t, "so_main", stackOverflowMainC)
	_, errOut, code := runBoundedStreams(t, bin, "", 20*time.Second)
	if code != 1 {
		t.Fatalf("main-stack overflow exit=%d, want 1 (stderr %q)", code, errOut)
	}
	if !strings.Contains(errOut, "StackOverflowError: stack overflow") {
		t.Fatalf("main-stack overflow stderr = %q, want the StackOverflowError line", errOut)
	}
}

const stackOverflowMainC = `
#include "zergrt.h"

/* the volatile pad forces a real frame per call, so no compiler turns the
 * recursion into a loop that never grows the stack */
static void boom(void) {
    volatile char pad[512];
    pad[0] = 1;
    boom();
}

int main(void) { return zrt_main_run_nil(boom); }
`

// TestStackOverflowNamedInCoroutine is the guard-page half of the same contract: a
// runaway recursion inside a `spawn`ed coroutine runs into its stack's PROT_NONE
// guard page, and that fault too is named and exits 1 rather than dying by signal.
func TestStackOverflowNamedInCoroutine(t *testing.T) {
	bin := buildConcurrent(t, "so_coro", stackOverflowCoroC)
	for _, w := range workerModes {
		_, errOut, code := runBoundedStreams(t, bin, w, 20*time.Second)
		if code != 1 {
			t.Fatalf("ZRT_WORKERS=%q: coroutine overflow exit=%d, want 1 (stderr %q)", w, code, errOut)
		}
		if !strings.Contains(errOut, "StackOverflowError: stack overflow") {
			t.Fatalf("ZRT_WORKERS=%q: coroutine overflow stderr = %q, want the StackOverflowError line", w, errOut)
		}
	}
}

const stackOverflowCoroC = `
#include "zergrt.h"

static void boom(void) {
    volatile char pad[512];
    pad[0] = 1;
    boom();
}

static void spawned(void *env) {
    (void)env;
    boom();
}

static void prog(void) {
    /* main parks on a channel it is itself the only sender of, so the program can
     * only end the way the spawned coroutine ends it: no deadlock is declared
     * while the recursion is RUNNING, and the overflow's _exit(1) is the exit. */
    zrt_chan *never = zrt_chan_new(sizeof(long), 0, NULL);
    zrt_spawn(spawned, NULL, NULL);
    long v;
    zrt_chan_recv(never, &v);
}

int main(void) { return zrt_sched_main_nil(prog); }
`

// TestStackOverflowAtAProbeIsAnAbort is #480's contract, driven from C the way the emitter
// drives it: a function that opens with ZRT_PROBE and recurses ends in an ordinary
// `StackOverflowError` abort. Its cleanups run, a handler catches it and finds the limit and
// the unwind flag restored, an overflow inside the overflow's own unwind is the hard fault
// rather than a second landing, and on a coroutine only that coroutine ends. The drivers
// above carry no probe, so they still pin the guard-page backstop.
func TestStackOverflowAtAProbeIsAnAbort(t *testing.T) {
	t.Run("caught", func(t *testing.T) {
		bin := buildCore(t, "probe_caught", probeRecC+probeCaughtC)
		out, errOut, code := runBoundedStreams(t, bin, "", 20*time.Second)
		want := "round 0 kind=13 deep=1 cleanups=1 mark=1 limit=1 flag=0\n" +
			"round 1 kind=13 deep=1 cleanups=1 mark=1 limit=1 flag=0\n"
		if code != 0 || out != want || errOut != "" {
			t.Fatalf("caught probe overflow: exit=%d stdout %q stderr %q, want exit 0 stdout %q", code, out, errOut, want)
		}
	})
	t.Run("uncaught", func(t *testing.T) {
		bin := buildCore(t, "probe_uncaught", probeRecC+probeUncaughtC)
		out, errOut, code := runBoundedStreams(t, bin, "", 20*time.Second)
		if code != 1 || out != "rc=1 cleanups=1 deep=1\n" ||
			!strings.HasPrefix(errOut, "StackOverflowError: stack overflow\n") {
			t.Fatalf("uncaught probe overflow: exit=%d stdout %q stderr %q", code, out, errOut)
		}
	})
	t.Run("nested", func(t *testing.T) {
		bin := buildCore(t, "probe_nested", probeRecC+probeNestedC)
		out, errOut, code := runBoundedStreams(t, bin, "", 20*time.Second)
		want := "StackOverflowError: stack overflow\nStackOverflowError: stack overflow\n"
		if code != 1 || out != "cleanup runs\n" || errOut != want {
			t.Fatalf("overflow inside the overflow's unwind: exit=%d stdout %q stderr %q, "+
				"want exit 1, the cleanup's line alone, and stderr %q: the abort, then the hard fault", code, out, errOut, want)
		}
	})
	t.Run("coroutine", func(t *testing.T) {
		bin := buildConcurrent(t, "probe_coro", probeRecC+probeCoroC)
		want := "crashed coroutine ran its cleanups: 1\ncaught on coroutine: 1\nmain alive\n"
		for _, w := range workerModes {
			out, errOut, code := runBoundedStreams(t, bin, w, 20*time.Second)
			if code != 0 || out != want || !strings.HasPrefix(errOut, "StackOverflowError: stack overflow\n") {
				t.Fatalf("ZRT_WORKERS=%q: coroutine probe overflow exit=%d stdout %q stderr %q, want exit 0 stdout %q",
					w, code, out, errOut, want)
			}
		}
	})
}

// probeRecC is the recursion every probe driver shares: a probed function with a real frame
// and one cleanup per level, counted so a driver can tell every level's cleanup ran.
const probeRecC = `
#include "zergrt.h"
#include <stdio.h>

static int cleanups, depth;
static void note(void *env) { (void)env; cleanups++; }
static int rec(int n) {
    ZRT_PROBE
    volatile char pad[256];
    pad[0] = (char)n;
    zrt_defer(note, NULL);
    depth++;
    return rec(n + 1) + pad[0];
}
`

// probeCaughtC catches the overflow twice in a row on main's native stack: a second round
// that still overflows deep, and lands with the same limit, is the limit and the flag
// restored by the first landing.
const probeCaughtC = `
int main(void) {
    zrt_fault_init();
    char *lim0 = ZRT_STACK_LIMIT();
    if (lim0 == NULL || lim0 != zrt_tls_cur()->stack_lim) { puts("no limit, or its mirror drifted"); return 3; }
    for (int round = 0; round < 2; round++) {
        cleanups = depth = 0;
        size_t mark = zrt_scope_mark();
        zrt_frame f;
        zrt_handler_push_catch(&f);
        if (setjmp(f.buf) == 0) { rec(0); puts("no overflow"); return 2; }
        zrt_handler_pop(&f);
        zrt_err e = zrt_taken_err();
        printf("round %d kind=%d deep=%d cleanups=%d mark=%d limit=%d flag=%d\n", round, e.kind, depth > 1000,
               cleanups == depth, zrt_scope_mark() == mark,
               ZRT_STACK_LIMIT() == lim0 && zrt_tls_cur()->stack_lim == lim0, zrt_tls_cur()->overflow_unwind);
        zrt_err_drop(e);
    }
    return 0;
}
`

// probeUncaughtC lets the overflow reach the entry's own handler: the program's exit status.
const probeUncaughtC = `
static void go(void) { rec(0); }
int main(void) {
    int rc = zrt_main_run_nil(go);
    printf("rc=%d cleanups=%d deep=%d\n", rc, cleanups == depth, depth > 1000);
    return rc;
}
`

// probeNestedC overflows again inside a cleanup the overflow's unwind runs, under a handler
// of the cleanup's own. Landing there would leave the outer unwind with no reserve below it,
// so the second hit is the hard fault and the handler never lands.
const probeNestedC = `
static void bad_cleanup(void *env) {
    (void)env;
    puts("cleanup runs");
    fflush(stdout);
    zrt_frame f;
    zrt_handler_push_catch(&f);
    if (setjmp(f.buf) == 0) { rec(0); }
    zrt_handler_pop(&f);
    puts("WRONG: the handler inside the overflow's unwind landed");
}
static int outer(int n) {
    ZRT_PROBE
    volatile char pad[256];
    pad[0] = (char)n;
    if (n == 5) zrt_defer(bad_cleanup, NULL);
    return outer(n + 1) + pad[0];
}
static void go(void) { outer(0); }
int main(void) { return zrt_main_run_nil(go); }
`

// probeCoroC overflows on two coroutines: one with no handler, which ends that coroutine
// only, its cleanups run; and one that catches it on its own stack with its limit restored.
const probeCoroC = `
static zrt_chan *ch;
static void tell(void *env) { (void)env; long v = cleanups; zrt_chan_send(ch, &v); }
static void crashes(void *env) { (void)env; zrt_defer(tell, NULL); rec(0); }
static void catches(void *env) {
    (void)env;
    char *lim0 = ZRT_STACK_LIMIT();
    zrt_frame f;
    zrt_handler_push_catch(&f);
    long v;
    if (setjmp(f.buf) == 0) {
        rec(0);
        v = -1;
    } else {
        zrt_handler_pop(&f);
        zrt_err e = zrt_taken_err();
        v = e.kind == ZRT_ERR_STACK_OVERFLOW && lim0 != NULL && ZRT_STACK_LIMIT() == lim0 &&
            !zrt_tls_cur()->overflow_unwind;
        zrt_err_drop(e);
    }
    zrt_chan_send(ch, &v);
}
static void prog(void) {
    ch = zrt_chan_new(sizeof(long), 4, NULL);
    zrt_spawn(crashes, NULL, NULL);
    long v = 0;
    zrt_chan_recv(ch, &v);
    printf("crashed coroutine ran its cleanups: %d\n", v == depth && v > 500);
    zrt_spawn(catches, NULL, NULL);
    zrt_chan_recv(ch, &v);
    printf("caught on coroutine: %ld\n", v);
    printf("main alive\n");
}
int main(void) { return zrt_sched_main_nil(prog); }
`

// TestStackOverflowUnwindDefersContainerDrain is #486: a list, map or channel a stack
// overflow's unwind frees holds Refs whose drop releases the next link through the same kind
// of container, each drop entered by a probed thunk the way the emitted one is. A drain run in
// place on the deep stack nests a thunk per link and hits the probe a second time, which is
// the hard fault (exit 1). Under the fix the release in the cleanup only pushes — no drop has
// run when it returns — and land_drain's flat loop drops every link once, so the handler
// lands with the StackOverflowError. Only relations are printed, never a depth, so the
// stack's size does not matter.
func TestStackOverflowUnwindDefersContainerDrain(t *testing.T) {
	const want = "kind=13 deep=1 deferred=1 drops=1 once=1 bad=0 flag=0 live=0\n"
	cases := []struct {
		name, cont string
		conc       bool
	}{
		{"list", unwindListC, false},
		{"map", unwindMapC, false},
		{"chan", unwindChanC, true},
	}
	for _, c := range cases {
		t.Run(c.name, func(t *testing.T) {
			main := unwindCoreMainC
			if c.conc {
				main = unwindSchedMainC
			}
			bin := buildCounted(t, "unwind_"+c.name, unwindHeadC+c.cont+unwindTailC+main, c.conc)
			workers := ""
			if c.conc {
				workers = "1"
			}
			out, errOut, code := runBoundedStreams(t, bin, workers, 60*time.Second)
			if code != 0 || out != want || errOut != "" {
				t.Fatalf("%s freed in an overflow's unwind: exit=%d stdout %q stderr %q, want exit 0 stdout %q",
					c.name, code, out, errOut, want)
			}
		})
	}
}

// unwindHeadC is the counting allocator (atomic: the channel case links the scheduler's
// workers) and the element drop every container case shares: releasing the Ref it holds.
const unwindHeadC = `
#include "zergrt.h"
#include <stdio.h>
#include <stdlib.h>

#define HEADS 3
#define CHAIN 20000
#define CELLS (HEADS * CHAIN)

static long g_live;
void *zrt_alloc(size_t n) { void *p = malloc(n); if (p != NULL) { __atomic_add_fetch(&g_live, 1, __ATOMIC_RELAXED); } return p; }
void zrt_free(void *p) { if (p != NULL) { __atomic_sub_fetch(&g_live, 1, __ATOMIC_RELAXED); free(p); } }

static void cell_elem_drop(void *e) { zrt_release(*(void **)e); }
`

// unwindListC, unwindMapC and unwindChanC are the container a link holds its successor in.
const unwindListC = `
typedef zrt_list cont;
static const zrt_elem_vt vt_cell = { NULL, cell_elem_drop };
static void cont_init(cont *c) { zrt_list_init(c, sizeof(void *), &vt_cell); }
static void cont_put(cont *c, void *cell) { zrt_list_push(c, &cell); }
static void cont_drop(cont *c) { zrt_list_drop(c); }
`

const unwindMapC = `
typedef zrt_map cont;
static const zrt_map_vt vt_cell = { zrt_hash_int, zrt_eq_int, NULL, NULL, NULL, cell_elem_drop };
static int64_t g_key;
static void cont_init(cont *c) { zrt_map_init(c, sizeof(int64_t), sizeof(void *), &vt_cell); }
static void cont_put(cont *c, void *cell) { int64_t k = g_key++; zrt_map_set(c, &k, &cell); }
static void cont_drop(cont *c) { zrt_map_drop(c); }
`

const unwindChanC = `
typedef zrt_chan *cont;
static void cont_init(cont *c) { *c = zrt_chan_new(sizeof(void *), HEADS, cell_elem_drop); }
static void cont_put(cont *c, void *cell) { zrt_chan_send(*c, &cell); }
static void cont_drop(cont *c) { zrt_chan_release(*c); }
`

// unwindTailC builds HEADS chains of CHAIN links into a root container, and a probed
// recursion whose level-0 cleanup releases that root. The cleanup records whether the
// release returned with no drop run and entries pushed, while overflow_unwind was set.
const unwindTailC = `
typedef struct { int64_t id; cont c; } link;

static unsigned char seen[CELLS];
static long g_drops, g_bad;
static int depth, deferred;
static cont g_root;

static void link_drop(link *l) {
    if (l->id < 0 || l->id >= CELLS || seen[l->id]++ != 0) { g_bad++; }
    g_drops++;
    cont_drop(&l->c);
}
static void link_thunk(void *p) {
    ZRT_PROBE
    zrt_drain_scope ds = zrt_drain_open();
    link_drop((link *)p);
    zrt_drain_close(ds);
}

static void build(void) {
    cont_init(&g_root);
    for (int h = 0; h < HEADS; h++) {
        void *prev = NULL;
        for (int i = 0; i < CHAIN; i++) {
            void *c = zrt_ref_alloc(sizeof(link), link_thunk);
            link *l = (link *)zrt_ref_payload(c);
            l->id = (int64_t)h * CHAIN + i;
            cont_init(&l->c);
            if (prev != NULL) { cont_put(&l->c, prev); }
            prev = c;
        }
        cont_put(&g_root, prev);
    }
}

static void root_cleanup(void *env) {
    (void)env;
    size_t before = zrt_tls_cur()->plen;
    long d0 = g_drops;
    cont_drop(&g_root);
    zrt_tls *t = zrt_tls_cur();
    deferred = t->overflow_unwind && g_drops == d0 && t->plen > before;
}

static int rec(int n) {
    ZRT_PROBE
    volatile char pad[256];
    pad[0] = (char)n;
    if (n == 0) { zrt_defer(root_cleanup, NULL); }
    depth++;
    return rec(n + 1) + pad[0];
}

static long g_live0;
static void run(void) {
    g_live0 = g_live;
    build();
    zrt_frame f;
    zrt_handler_push_catch(&f);
    if (setjmp(f.buf) == 0) { rec(0); puts("no overflow"); return; }
    zrt_handler_pop(&f);
    zrt_err e = zrt_taken_err();
    long once = 0;
    for (long i = 0; i < CELLS; i++) { once += seen[i] == 1; }
    printf("kind=%d deep=%d deferred=%d drops=%d once=%d bad=%ld flag=%d ", e.kind, depth > 100, deferred,
           g_drops == CELLS, once == CELLS, g_bad, zrt_tls_cur()->overflow_unwind);
    zrt_err_drop(e);
    printf("live=%ld\n", g_live - g_live0);
}
`

const unwindCoreMainC = `
int main(void) { zrt_fault_init(); run(); return 0; }
`

// unwindSchedMainC runs the case on a spawned coroutine, its own probed stack, and waits. It
// runs with ZRT_WORKERS=1: an idle worker frees scheduler blocks of its own during the window,
// which the global live count cannot tell from a cell, and the drain here is one thread's.
const unwindSchedMainC = `
static zrt_chan *g_done;
static void co(void *env) { (void)env; run(); fflush(stdout); long v = 1; zrt_chan_send(g_done, &v); }
static void prog(void) {
    g_done = zrt_chan_new(sizeof(long), 1, NULL);
    zrt_spawn(co, NULL, NULL);
    long v = 0;
    zrt_chan_recv(g_done, &v);
}
int main(void) { return zrt_sched_main_nil(prog); }
`

// TestStackOverflowAtADropActionEntry is #487: a Ref's drop thunk arms before it calls its
// action, and the action's ZRT_PROBE_VALUE — after its parameter's registration, before its
// body, as the emitted one sits — disarms once passed. An unprobed recursion releasing a cell
// per level can hit only at an action's probe: that action, counted entering again, runs at
// the landing instead, once, its payload released once. An action that started and
// overflowed deeper is not run again; an abort on either side of the probe leaves no arm for
// a later overflow to trip on; a foreign-style thunk calls a plain C function unarmed. Only
// relations are printed, never a depth.
func TestStackOverflowAtADropActionEntry(t *testing.T) {
	const entry = "kind=13 deep=1 pre=1 acts=1 once=1 bad=0 flag=0 arm=0 live=0\n"
	cases := []struct{ name, src, want string }{
		{"entry", dropArmHeadC + dropArmEntryC, entry},
		{"entry_large_payload", "#define PAD 512\n" + dropArmHeadC + dropArmEntryC, entry},
		{"started", dropArmHeadC + dropArmStartedC, "kind=13 deep=1 made=1 acts=1 bad=0 flag=0 arm=0 live=0\n"},
		{"stale_arm", dropArmHeadC + dropArmStaleC,
			"before=1 after=1 arm=0 plain=-1 kind=13 acts=1 bad=0 flag=0 live=0\n"},
		{"foreign", dropArmHeadC + dropArmForeignC, "ext=1 arm=0 kind=13 again=1 acts=1 flag=0 live=0\n"},
	}
	for _, c := range cases {
		t.Run(c.name, func(t *testing.T) {
			bin := buildCounted(t, "darm_"+c.name, c.src, false)
			out, errOut, code := runBoundedStreams(t, bin, "", 60*time.Second)
			if code != 0 || out != c.want || errOut != "" {
				t.Fatalf("%s: exit=%d stdout %q stderr %q, want exit 0 stdout %q", c.name, code, out, errOut, c.want)
			}
		})
	}
}

// dropArmHeadC is the counting allocator, a payload owning one block (PAD widens it past what
// a register pair passes), the action and its arming thunk in the emitted shapes, and a
// probed recursion for an overflow outside any action. g_pre counts entries before the probe.
const dropArmHeadC = `
#include "zergrt.h"
#include <stdio.h>
#include <stdlib.h>

#ifndef PAD
#define PAD 8
#endif
#define CAP (1 << 22)

static long g_live;
void *zrt_alloc(size_t n) { void *p = malloc(n); if (p != NULL) { g_live++; } return p; }
void zrt_free(void *p) { if (p != NULL) { g_live--; free(p); } }

typedef struct { int64_t id; void *res; char big[PAD]; } pay;
static void pay_drop(void *e) { zrt_free(((pay *)e)->res); }

static unsigned char seen[CAP];
static long g_made, g_pre, g_acts, g_bad;
static int g_abort_at;
static void (*g_body)(void);

static void act(pay a) {
    ZRT_AT_FN
    size_t mk = zrt_scope_mark();
    zrt_defer(pay_drop, &a);
    g_pre++;
    if (g_abort_at == 1) { zrt_abort("drop aborts before its probe"); }
    ZRT_PROBE_VALUE
    if (g_abort_at == 2) { zrt_abort("drop aborts after its probe"); }
    if (a.id < 0 || a.id >= CAP || seen[a.id]++ != 0) { g_bad++; }
    g_acts++;
    if (g_body != NULL) { g_body(); }
    zrt_unwind_to(mk);
ZRT_AT_END
}
static void act_thunk(void *p) { zrt_drop_arm(p); zrt_drain_scope ds = zrt_drain_open(); act(*(pay *)p); zrt_drain_close(ds); }

static void *mk_cell(void (*drop)(void *)) {
    void *c = zrt_ref_alloc(sizeof(pay), drop);
    pay *p = (pay *)zrt_ref_payload(c);
    p->id = g_made++;
    p->res = zrt_alloc(16);
    p->big[0] = 0;
    return c;
}
static void release_one(void) { zrt_release(mk_cell(act_thunk)); }

static int depth;
static int rec(int n) {
    ZRT_PROBE
    volatile char pad[256];
    pad[0] = (char)n;
    depth++;
    return rec(n + 1) + pad[0];
}
static void go_rec(void) { rec(0); }

/* try_run runs fn under a catching handler: -1 when it returns, else the kind it aborted with. */
static int try_run(void (*fn)(void)) {
    zrt_frame f;
    zrt_handler_push_catch(&f);
    if (setjmp(f.buf) == 0) { fn(); zrt_handler_pop(&f); return -1; }
    zrt_handler_pop(&f);
    zrt_err e = zrt_taken_err();
    int k = e.kind;
    zrt_err_drop(e);
    return k;
}
static int armed(void) { return zrt_tls_cur()->darm != NULL; }
static int flag(void) { return zrt_tls_cur()->overflow_unwind; }
`

// dropArmEntryC overflows in a recursion with no probe of its own, releasing a cell per level,
// so the only probe the stack can hit is an action's: pre says one action entered twice.
const dropArmEntryC = `
static int rec_cells(int n) {
    volatile char pad[256];
    pad[0] = (char)n;
    depth++;
    zrt_release(mk_cell(act_thunk));
    return rec_cells(n + 1) + pad[0];
}
static void go_cells(void) { rec_cells(0); }
int main(void) {
    zrt_fault_init();
    long live0 = g_live;
    int k = try_run(go_cells);
    long once = 0;
    for (long i = 0; i < g_made && i < CAP; i++) { once += seen[i] == 1; }
    printf("kind=%d deep=%d pre=%d acts=%d once=%d bad=%ld flag=%d arm=%d live=%ld\n", k, depth > 100,
           g_pre == g_made + 1, g_acts == g_made, once == g_made, g_bad, flag(), armed(), g_live - live0);
    return 0;
}
`

// dropArmStartedC releases one cell whose action, past its probe, recurses until the probe
// hits deeper: the action had started, so the landing only frees its cell. The body hook
// clears itself, so a second run would count rather than overflow again.
const dropArmStartedC = `
static int deep(int n) {
    ZRT_PROBE
    volatile char pad[256];
    pad[0] = (char)n;
    depth++;
    return deep(n + 1) + pad[0];
}
static void body_deep(void) { g_body = NULL; deep(0); }
int main(void) {
    zrt_fault_init();
    long live0 = g_live;
    g_body = body_deep;
    int k = try_run(release_one);
    printf("kind=%d deep=%d made=%ld acts=%ld bad=%ld flag=%d arm=%d live=%ld\n", k, depth > 100, g_made, g_acts,
           g_bad, flag(), armed(), g_live - live0);
    return 0;
}
`

// dropArmStaleC aborts one action before its probe and one after it, then releases a cell
// (the thunk would refuse an arm left set) and overflows a recursion that releases nothing
// (a stale arm there would be the hard fault, not the catch).
const dropArmStaleC = `
int main(void) {
    zrt_fault_init();
    long live0 = g_live;
    g_abort_at = 1;
    int a1 = try_run(release_one);
    int arm1 = armed();
    g_abort_at = 2;
    int a2 = try_run(release_one);
    int arm2 = armed();
    g_abort_at = 0;
    int plain = try_run(release_one);
    int k = try_run(go_rec);
    printf("before=%d after=%d arm=%d plain=%d kind=%d acts=%ld bad=%ld flag=%d live=%ld\n",
           a1 >= 0 && a1 != ZRT_ERR_STACK_OVERFLOW, a2 >= 0 && a2 != ZRT_ERR_STACK_OVERFLOW, arm1 || arm2, plain, k,
           g_acts, g_bad, flag(), g_live - live0);
    return 0;
}
`

// dropArmForeignC is a foreign binding's thunk: no arm, a plain C function with no probe,
// released repeatedly; a later overflow is still caught, and an armed action still runs.
const dropArmForeignC = `
#define EXT 3
static long g_ext;
static void ext_close(pay a) { g_ext++; zrt_free(a.res); }
static void ext_thunk(void *p) { zrt_drain_scope ds = zrt_drain_open(); ext_close(*(pay *)p); zrt_drain_close(ds); }
int main(void) {
    zrt_fault_init();
    long live0 = g_live;
    for (int i = 0; i < EXT; i++) { zrt_release(mk_cell(ext_thunk)); }
    int arm = armed();
    int k = try_run(go_rec);
    int again = try_run(release_one);
    printf("ext=%d arm=%d kind=%d again=%d acts=%ld flag=%d live=%ld\n", g_ext == EXT, arm, k, again == -1, g_acts,
           flag(), g_live - live0);
    return 0;
}
`

// TestGenuineSegvUndisguised is the other edge of the naming: a wild pointer is NOT a
// stack overflow, and the handler must not dress it as one. It puts back the action that
// was installed before it and lets the fault re-fire, so the process still dies by the
// genuine signal — observable here as a signal death, with no StackOverflowError line.
// Which action that is, is what TestUnclaimedFaultReachesThePreviousHandler pins below;
// here the previous action IS the default, which is why this dies by the signal.
func TestGenuineSegvUndisguised(t *testing.T) {
	bin := buildCore(t, "wild", wildPointerC)
	var stderr bytes.Buffer
	cmd := exec.Command(bin)
	cmd.Stderr = &stderr
	err := cmd.Run()
	var exit *exec.ExitError
	if !errors.As(err, &exit) {
		t.Fatalf("wild-pointer run: expected a signal death, got err=%v", err)
	}
	ws, ok := exit.Sys().(syscall.WaitStatus)
	if !ok || !ws.Signaled() {
		t.Fatalf("wild-pointer run: expected a signal death, got status %d", exit.ExitCode())
	}
	if sig := ws.Signal(); sig != syscall.SIGSEGV && sig != syscall.SIGBUS {
		t.Fatalf("wild-pointer run: died by %v, want SIGSEGV or SIGBUS", sig)
	}
	if strings.Contains(stderr.String(), "StackOverflowError") {
		t.Fatalf("wild-pointer death was disguised as a stack overflow: stderr %q", stderr.String())
	}
}

const wildPointerC = `
#include "zergrt.h"

/* address 16: inside the never-mapped NULL page, far from every stack bound */
static void wild(void) { *(volatile int *)16 = 7; }

int main(void) { return zrt_main_run_nil(wild); }
`

// TestUnclaimedFaultReachesThePreviousHandler pins the CHAINING: a fault the runtime
// does not claim must reach whoever held the signal before it, not the default
// disposition. The loss this guards against is invisible in a plain build — where the
// previous action IS the default — and shows only under a sanitizer, whose SEGV report
// (`SEGV on unknown address 0x10`, with the stack trace) simply vanished when the
// handler restored SIG_DFL instead of what it replaced. No gate here runs a sanitizer
// over a faulting program, so the driver stands in for one: it installs a handler of
// its own BEFORE the runtime's, and that handler is what must run.
func TestUnclaimedFaultReachesThePreviousHandler(t *testing.T) {
	bin := buildCore(t, "chained", chainedHandlerC)
	var stdout bytes.Buffer
	cmd := exec.Command(bin)
	cmd.Stdout = &stdout
	err := cmd.Run()
	var exit *exec.ExitError
	if !errors.As(err, &exit) || exit.ExitCode() != 3 {
		t.Fatalf("unclaimed fault did not reach the previous handler: err=%v stdout=%q", err, stdout.String())
	}
	if stdout.String() != "chained\n" {
		t.Fatalf("previous handler output = %q, want %q", stdout.String(), "chained\n")
	}
}

const chainedHandlerC = `
/* sigaction/sigemptyset — and write/_exit below — are POSIX, which a strict '-std=c11'
 * glibc hides from <signal.h> unless a feature-test macro asks for them; macOS exposes
 * them regardless, so the omission was invisible from there. src/runtime/csrc/sys.c
 * carries the same pair for the same reason, including the _DARWIN_C_SOURCE that puts
 * back what _POSIX_C_SOURCE narrows away on macOS. Both must precede EVERY #include:
 * a feature-test macro is read at the first one. */
#ifndef _POSIX_C_SOURCE
#define _POSIX_C_SOURCE 200809L
#endif
#if defined(__APPLE__) && !defined(_DARWIN_C_SOURCE)
#define _DARWIN_C_SOURCE 1
#endif

#include "zergrt.h"
#include <signal.h>
#include <string.h>
#include <unistd.h>

/* stands in for the sanitizer's handler: whatever held SIGSEGV before the runtime did */
static void previous(int sig) {
    (void)sig;
    (void)write(1, "chained\n", 8);
    _exit(3);
}

static void wild(void) { *(volatile int *)16 = 7; }

int main(void) {
    struct sigaction sa;
    memset(&sa, 0, sizeof(sa));
    sa.sa_handler = previous;
    sigemptyset(&sa.sa_mask);
    sigaction(SIGSEGV, &sa, NULL);
    sigaction(SIGBUS, &sa, NULL);
    return zrt_main_run_nil(wild); /* installs the runtime's over this one */
}
`

// TestNearMissBelowMainStackNotClaimed measures the WIDTH of the overflow window, which
// the two tests above cannot see: they only ask whether a real overflow is named and
// whether a fault at address 16 is left alone, and both stay true however much ground
// below main's stack the runtime claims. The first version of this handler claimed 64KB
// of it, so a wild write 8 pages under the bound was reported as a StackOverflowError —
// a genuine memory bug renamed AND stripped of its sanitizer diagnostic, with nothing on
// the board able to say so.
//
// The driver faults at a deliberate distance below the bound (32KB), on a page it maps
// PROT_NONE itself so the fault is certain and its address exact. That must die as the
// signal it is: the window is ONE page, and this is eight.
func TestNearMissBelowMainStackNotClaimed(t *testing.T) {
	bin := buildCore(t, "near_miss", nearMissC)
	var stdout, stderr bytes.Buffer
	cmd := exec.Command(bin)
	cmd.Stdout = &stdout
	cmd.Stderr = &stderr
	err := cmd.Run()
	if strings.Contains(stdout.String(), "skip") {
		t.Skip("host answered no stack bounds, or refused the fixed mapping")
	}
	var exit *exec.ExitError
	if !errors.As(err, &exit) {
		t.Fatalf("near-miss run: expected a signal death, got err=%v (stderr %q)", err, stderr.String())
	}
	ws, ok := exit.Sys().(syscall.WaitStatus)
	if !ok || !ws.Signaled() {
		t.Fatalf("near-miss run: expected a signal death, got status %d (stderr %q)", exit.ExitCode(), stderr.String())
	}
	if strings.Contains(stderr.String(), "StackOverflowError") {
		t.Fatalf("a fault 32KB below main's stack was claimed as an overflow: stderr %q", stderr.String())
	}
}

const nearMissC = `
#if defined(__linux__) && !defined(_GNU_SOURCE)
#define _GNU_SOURCE 1
#endif
#if defined(__APPLE__) && !defined(_DARWIN_C_SOURCE)
#define _DARWIN_C_SOURCE 1
#endif
#ifndef _DEFAULT_SOURCE
#define _DEFAULT_SOURCE 1
#endif
#include "zergrt.h"
#include <pthread.h>
#include <stdio.h>
#include <sys/mman.h>
#include <unistd.h>

#if !defined(MAP_ANONYMOUS) && defined(MAP_ANON)
#define MAP_ANONYMOUS MAP_ANON
#endif

/* the same low bound the runtime records for main, asked the same way */
static uintptr_t stack_lo(void) {
#if defined(__APPLE__)
    pthread_t self = pthread_self();
    uintptr_t hi = (uintptr_t)pthread_get_stackaddr_np(self);
    return hi - (uintptr_t)pthread_get_stacksize_np(self);
#elif defined(__linux__)
    pthread_attr_t attr;
    uintptr_t lo = 0;
    if (pthread_getattr_np(pthread_self(), &attr) == 0) {
        void *p = NULL; size_t n = 0;
        if (pthread_attr_getstack(&attr, &p, &n) == 0) { lo = (uintptr_t)p; }
        pthread_attr_destroy(&attr);
    }
    return lo;
#else
    return 0;
#endif
}

static void near_miss(void) {
    uintptr_t lo = stack_lo();
    long pg = sysconf(_SC_PAGESIZE);
    uintptr_t page = (pg > 0) ? (uintptr_t)pg : 4096;
    if (lo == 0) { printf("skip\n"); fflush(stdout); return; }
    uintptr_t at = (lo - 32768) & ~(page - 1);
    /* map it PROT_NONE ourselves so the fault is certain and lands exactly here */
    if (mmap((void *)at, page, PROT_NONE,
             MAP_PRIVATE | MAP_ANONYMOUS | MAP_FIXED, -1, 0) == MAP_FAILED) {
        printf("skip\n"); fflush(stdout); return;
    }
    *(volatile int *)at = 7;
}

int main(void) { return zrt_main_run_nil(near_miss); }
`

// TestListdirScales holds zrt_listdir to one sort over the whole read. It built its sorted
// answer by inserting each name as readdir gave it, which is quadratic in the directory, and
// a tool lists directories it did not make: the language server reads the one above a
// buffer, and under a crowded $TMPDIR that was tens of thousands of entries and seconds per
// listing (#361).
//
// The directory is written here in an order that is not sorted, so the read has work to do,
// and the driver checks the answer is every name in strcmp order — the order the fixpoint
// depends on. The FLOOR is a wall-clock bound far above what one sort takes and far below
// what the insertion took at this size; the build is outside it.
func TestListdirScales(t *testing.T) {
	const entries = 30000
	const floor = 2 * time.Second

	dir := t.TempDir()
	for i := 0; i < entries; i++ {
		// a stride coprime to the count visits every index once, out of order
		name := fmt.Sprintf("f%06d", (i*7919)%entries)
		if err := os.WriteFile(filepath.Join(dir, name), nil, 0o644); err != nil {
			t.Fatalf("write entry: %v", err)
		}
	}

	bin := buildCore(t, "listdir_scales", fmt.Sprintf(listdirScalesC, dir))
	start := time.Now()
	out, code := runBounded(t, bin, "", 60*time.Second)
	took := time.Since(start)
	if code != 0 {
		t.Fatalf("exit=%d, out=%q", code, out)
	}
	if want := fmt.Sprintf("%d sorted\n", entries); out != want {
		t.Fatalf("out=%q, want %q", out, want)
	}
	t.Logf("listing %d entries took %v", entries, took)
	if took > floor {
		t.Errorf("listing %d entries took %v, want under %v", entries, took, floor)
	}
}

// listdirScalesC lists one directory and reports how many names came back and whether each
// is strictly after the one before it.
const listdirScalesC = `
#include <stdio.h>
#include <string.h>
#include "zergrt.h"

int main(void) {
    zrt_list l = zrt_listdir(%q);
    size_t n = zrt_list_len(&l);
    for (size_t i = 1; i < n; i++) {
        const char *a = *(const char **)zrt_list_at(&l, i - 1);
        const char *b = *(const char **)zrt_list_at(&l, i);
        if (strcmp(a, b) >= 0) {
            printf("out of order at %%zu\n", i);
            return 1;
        }
    }
    printf("%%zu sorted\n", n);
    return 0;
}
`

// TestReleaseDrainsWithoutRecursion holds the teardown of a value to heap, not stack (#479):
// a release that frees a value whose drop releases the next one runs a worklist in zrt_tls
// instead of nesting a C frame per level. Every driver links a COUNTING allocator in place of
// alloc.c, so each case also proves the whole value was freed (live=0).
//
// The depth cases overflow main's native stack on a recursive release; the width case holds
// the pending array to the value's depth, not its element count; the order case pins the
// depth-first order the recursion gave; the abort case is the one behaviour #479 changes — an
// abort out of one element's drop used to be longjmp'd past the loop over its siblings.
func TestReleaseDrainsWithoutRecursion(t *testing.T) {
	cases := []struct{ name, body, want string }{
		{"ref_chain", drainRefChainC, "live=0\n"},
		{"list_chain", drainListChainC, "live=0\n"},
		{"map_chain", drainMapChainC, "live=0\n"},
		{"wide_list", drainWideListC, "drops=2000000 pcap-small=1 live=0\n"},
		{"order", drainOrderC, "order=1,3,5,6,7,8,9,2,10,12,11 live=0\n"},
		{"abort_mid_list", drainAbortC, "caught=1 order=1,4,5,2,3 live=0\n"},
	}
	for _, c := range cases {
		t.Run(c.name, func(t *testing.T) {
			bin := buildCounted(t, "drain_"+c.name, drainPreludeC+c.body, false)
			out, code := runBounded(t, bin, "", 60*time.Second)
			if code != 0 || out != c.want {
				t.Fatalf("%s exit=%d output %q, want exit 0 and %q", c.name, code, out, c.want)
			}
		})
	}
}

// buildCounted compiles a driver against the core runtime, plus the concurrency units when
// conc is set, with alloc.c left out: the driver defines zrt_alloc/zrt_free itself.
func buildCounted(t *testing.T, name, src string, conc bool) string {
	t.Helper()
	return buildUnits(t, name, src, conc, "alloc.c")
}

// drainPreludeC is what every drain driver shares: the counting allocator, an id log, and a
// node cell whose drop logs its id and then releases what it holds in field order — `a`, the
// list `l`, the map `m` — the shape of a compiler-generated struct drop.
const drainPreludeC = `
#include "zergrt.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define DEEP 1000000

static long g_live;
void *zrt_alloc(size_t n) { void *p = malloc(n); if (p != NULL) { g_live++; } return p; }
void zrt_free(void *p) { if (p != NULL) { g_live--; free(p); } }

static char g_log[256];
static size_t g_loglen;
static void log_id(int64_t id) {
    g_loglen += (size_t)snprintf(g_log + g_loglen, sizeof g_log - g_loglen, "%s%lld",
                                 g_loglen ? "," : "", (long long)id);
}

static void next_drop(void *p) { void *n = *(void **)p; if (n != NULL) { zrt_release(n); } }
static void cell_elem_drop(void *e) { zrt_release(*(void **)e); }
static const zrt_elem_vt vt_cell = { NULL, cell_elem_drop };

typedef struct { int64_t id; void *a; zrt_list l; zrt_map m; } node;
static int64_t g_abort_id = -1;

static size_t node_hash(const void *k) { return zrt_hash_int(&((node *)zrt_ref_payload(*(void *const *)k))->id); }
static bool node_eq(const void *x, const void *y) {
    return ((node *)zrt_ref_payload(*(void *const *)x))->id == ((node *)zrt_ref_payload(*(void *const *)y))->id;
}
static const zrt_map_vt vt_node_map = { node_hash, node_eq, NULL, cell_elem_drop, NULL, cell_elem_drop };

static void node_drop(void *p) {
    node *n = (node *)p;
    log_id(n->id);
    if (n->id == g_abort_id) {
        zrt_abort("drop aborts");
    }
    if (n->a != NULL) {
        zrt_release(n->a);
    }
    zrt_list_drop(&n->l);
    zrt_map_drop(&n->m);
}

static void *mk(int64_t id) {
    void *c = zrt_ref_alloc(sizeof(node), node_drop);
    node *n = (node *)zrt_ref_payload(c);
    n->id = id;
    n->a = NULL;
    zrt_list_init(&n->l, sizeof(void *), &vt_cell);
    zrt_map_init(&n->m, sizeof(void *), sizeof(void *), &vt_node_map);
    return c;
}
static node *nd(void *c) { return (node *)zrt_ref_payload(c); }
`

const drainRefChainC = `
int main(void) {
    void *r = NULL;
    for (int i = 0; i < DEEP; i++) {
        void *c = zrt_ref_alloc(sizeof(void *), next_drop);
        *(void **)zrt_ref_payload(c) = r;
        r = c;
    }
    zrt_release(r);
    printf("live=%ld\n", g_live);
    return 0;
}
`

const drainListChainC = `
static void list_elem_drop(void *e) { zrt_list_drop((zrt_list *)e); }
static const zrt_elem_vt vt_list = { NULL, list_elem_drop };

int main(void) {
    zrt_list cur;
    zrt_list_init(&cur, sizeof(int64_t), NULL);
    int64_t z = 0;
    zrt_list_push(&cur, &z);
    for (int i = 0; i < DEEP; i++) {
        zrt_list outer;
        zrt_list_init(&outer, sizeof(zrt_list), &vt_list);
        zrt_list_push(&outer, &cur);
        cur = outer;
    }
    zrt_list_drop(&cur);
    printf("live=%ld\n", g_live);
    return 0;
}
`

const drainMapChainC = `
static void map_val_drop(void *v) { zrt_map_drop((zrt_map *)v); }
static const zrt_map_vt vt_int_int = { zrt_hash_int, zrt_eq_int, NULL, NULL, NULL, NULL };
static const zrt_map_vt vt_int_map = { zrt_hash_int, zrt_eq_int, NULL, NULL, NULL, map_val_drop };

int main(void) {
    zrt_map cur;
    zrt_map_init(&cur, sizeof(int64_t), sizeof(int64_t), &vt_int_int);
    int64_t k = 0, v = 0;
    zrt_map_set(&cur, &k, &v);
    for (int i = 0; i < DEEP; i++) {
        zrt_map outer;
        zrt_map_init(&outer, sizeof(int64_t), sizeof(zrt_map), &vt_int_map);
        zrt_map_set(&outer, &k, &cur);
        cur = outer;
    }
    zrt_map_drop(&cur);
    printf("live=%ld\n", g_live);
    return 0;
}
`

// drainWideListC: a list whose every element owns a cell that owns another. The drain's
// list entry is a cursor, so the pending array holds the value's depth, not its width.
const drainWideListC = `
static long g_drops;
static void leaf_drop(void *p) { (void)p; g_drops++; }
static void mid_drop(void *p) { g_drops++; zrt_release(*(void **)p); }

int main(void) {
    zrt_list l;
    zrt_list_init(&l, sizeof(void *), &vt_cell);
    for (int i = 0; i < DEEP; i++) {
        void *leaf = zrt_ref_alloc(sizeof(int64_t), leaf_drop);
        void *mid = zrt_ref_alloc(sizeof(void *), mid_drop);
        *(void **)zrt_ref_payload(mid) = leaf;
        zrt_list_push(&l, &mid);
    }
    zrt_list_drop(&l);
    printf("drops=%ld pcap-small=%d live=%ld\n", g_drops, zrt_tls_cur()->pcap > 0 && zrt_tls_cur()->pcap < 64, g_live);
    return 0;
}
`

// drainOrderC: [n1, n2] with n1 = {a: n3 {a: n5}, m: {n6: n7, n8: n9}} and n2 = {l: [n10 {a:
// n12}, n11]}. The recursive release ran a drop, then its first child to the end before the
// second; list elements in index order; each map entry's key, then its value.
const drainOrderC = `
int main(void) {
    void *n1 = mk(1), *n2 = mk(2), *n3 = mk(3), *n10 = mk(10);
    nd(n3)->a = mk(5);
    nd(n1)->a = n3;
    void *k6 = mk(6), *v7 = mk(7), *k8 = mk(8), *v9 = mk(9);
    zrt_map_set(&nd(n1)->m, &k6, &v7);
    zrt_map_set(&nd(n1)->m, &k8, &v9);
    nd(n10)->a = mk(12);
    void *n11 = mk(11);
    zrt_list_push(&nd(n2)->l, &n10);
    zrt_list_push(&nd(n2)->l, &n11);
    zrt_list root;
    zrt_list_init(&root, sizeof(void *), &vt_cell);
    zrt_list_push(&root, &n1);
    zrt_list_push(&root, &n2);
    zrt_list_drop(&root);
    printf("order=%s live=%ld\n", g_log, g_live);
    return 0;
}
`

// drainAbortC: [n1 {l: [n4, n5]}, n2, n3] where n4's drop aborts under a guard. The landing
// drains what the abort interrupted: n4's sibling n5, then n1's siblings n2 and n3.
const drainAbortC = `
int main(void) {
    void *n1 = mk(1), *n2 = mk(2), *n3 = mk(3), *n4 = mk(4), *n5 = mk(5);
    zrt_list_push(&nd(n1)->l, &n4);
    zrt_list_push(&nd(n1)->l, &n5);
    zrt_list root;
    zrt_list_init(&root, sizeof(void *), &vt_cell);
    zrt_list_push(&root, &n1);
    zrt_list_push(&root, &n2);
    zrt_list_push(&root, &n3);
    g_abort_id = 4;
    int caught = 0;
    zrt_frame fr;
    zrt_handler_push_catch(&fr);
    if (setjmp(fr.buf) == 0) {
        zrt_list_drop(&root);
    } else {
        caught = 1;
        zrt_err_drop(zrt_taken_err());
    }
    zrt_handler_pop(&fr);
    printf("caught=%d order=%s live=%ld\n", caught, g_log, g_live);
    return 0;
}
`

// TestEqWalkIsIterative drives walk.c's `==` walker over chains far deeper than a C stack
// holds, through both container steps: each cell keeps its one child in a list at an odd
// depth and in a map at an even one, the shape of a derived `==` on an enum whose payload
// is a container of itself. It holds the walker to its four answers — equal, a leaf that
// differs, a list and a map whose lengths differ, a key the other map lacks — and to its
// `held` contract: a step that aborts 100000 frames down (the program's own `eq`) leaves the
// heap where it was once the chains are freed.
func TestEqWalkIsIterative(t *testing.T) {
	bin := buildCounted(t, "eqwalk", eqWalkC, false)
	out, code := runBounded(t, bin, "", 60*time.Second)
	want := "same=1 leaf=0 listlen=0 maplen=0 key=0 caught=1 live=0\n"
	if code != 0 || out != want {
		t.Fatalf("eqwalk exit=%d output %q, want exit 0 and %q", code, out, want)
	}
}

const eqWalkC = `
#include "zergrt.h"
#include <setjmp.h>
#include <stdio.h>
#include <stdlib.h>

#define DEEP 200000

static long g_live;
void *zrt_alloc(size_t n) { void *p = malloc(n); if (p != NULL) { g_live++; } return p; }
void zrt_free(void *p) { if (p != NULL) { g_live--; free(p); } }

static const zrt_map_vt vt_int = { zrt_hash_int, zrt_eq_int, NULL, NULL, NULL, NULL };

typedef struct cell { int64_t v; zrt_list l; zrt_map m; } cell;
static int64_t g_abort_v = -1;

static int step_cell(zrt_eqw *w, const void *pa, const void *pb, size_t *at);
static int step_ptr(zrt_eqw *w, const void *pa, const void *pb, size_t *at) {
    if (*at > 0) { return ZRT_EQ_YES; }
    *at = 1;
    zrt_eqw_push(w, step_cell, *(cell *const *)pa, *(cell *const *)pb);
    return ZRT_EQ_PUSHED;
}
static int step_list(zrt_eqw *w, const void *pa, const void *pb, size_t *at) {
    return zrt_eqstep_list(w, step_ptr, (const zrt_list *)pa, (const zrt_list *)pb, at);
}
static int step_map(zrt_eqw *w, const void *pa, const void *pb, size_t *at) {
    return zrt_eqstep_map(w, step_ptr, (const zrt_map *)pa, (const zrt_map *)pb, at);
}
static int step_cell(zrt_eqw *w, const void *pa, const void *pb, size_t *at) {
    const cell *a = (const cell *)pa;
    const cell *b = (const cell *)pb;
    switch (*at) {
    case 0:
        if (a->v == g_abort_v) { zrt_abort("eq aborts"); }
        if (a->v != b->v) { return ZRT_EQ_NO; }
        *at = 1;
        zrt_eqw_push(w, step_list, &a->l, &b->l);
        return ZRT_EQ_PUSHED;
    case 1:
        *at = 2;
        zrt_eqw_push(w, step_map, &a->m, &b->m);
        return ZRT_EQ_PUSHED;
    default:
        return ZRT_EQ_YES;
    }
}

static cell *mk(int64_t v) {
    cell *c = (cell *)zrt_alloc(sizeof(cell));
    c->v = v;
    zrt_list_init(&c->l, sizeof(cell *), NULL);
    zrt_map_init(&c->m, sizeof(int64_t), sizeof(cell *), &vt_int);
    return c;
}

/* build: DEEP cells, the child of depth d in the list when d is odd, else the map under key */
static cell *build(int64_t last, int64_t key) {
    cell *root = mk(0), *c = root;
    for (int64_t d = 1; d <= DEEP; d++) {
        cell *n = mk(d == DEEP ? last : d);
        if (d % 2) { zrt_list_push(&c->l, &n); } else { zrt_map_set(&c->m, &key, &n); }
        c = n;
    }
    return root;
}

static cell *at_depth(cell *c, int64_t d) {
    for (int64_t i = 0; i < d; i++) {
        c = zrt_list_len(&c->l) ? *(cell **)zrt_list_at_ref(&c->l, 0) : *(cell **)zrt_map_val_at(&c->m, 0);
    }
    return c;
}

static void drop(cell *c) {
    while (c != NULL) {
        cell *n = NULL;
        if (zrt_list_len(&c->l)) { n = *(cell **)zrt_list_at_ref(&c->l, 0); }
        else if (zrt_map_len(&c->m)) { n = *(cell **)zrt_map_val_at(&c->m, 0); }
        zrt_list_drop(&c->l);
        zrt_map_drop(&c->m);
        zrt_free(c);
        c = n;
    }
}

static int eq(cell *a, cell *b, bool held) { return zrt_eq_walk(step_cell, a, b, held) ? 1 : 0; }

int main(void) {
    long base = g_live;
    cell *a = build(7, 0), *b = build(7, 0);
    int same = eq(a, b, false);
    cell *c = build(8, 0);
    int leaf = eq(a, c, false);
    drop(c);
    c = build(7, 0);
    cell *extra = mk(DEEP + 1);
    zrt_list_push(&at_depth(c, DEEP - 2)->l, &extra);
    int listlen = eq(a, c, false);
    drop(extra);
    drop(c);
    c = build(7, 0);
    int64_t k2 = 2;
    extra = mk(DEEP + 1);
    zrt_map_set(&at_depth(c, DEEP - 1)->m, &k2, &extra);
    int maplen = eq(a, c, false);
    drop(extra);
    drop(c);
    c = build(7, 1);
    int key = eq(a, c, false);
    drop(c);

    g_abort_v = DEEP / 2;
    int caught = 0;
    long before = g_live;
    zrt_frame fr;
    zrt_handler_push_catch(&fr);
    if (setjmp(fr.buf) == 0) {
        (void)eq(a, b, true);
    } else {
        caught = 1;
        zrt_err_drop(zrt_taken_err());
    }
    zrt_handler_pop(&fr);
    caught = caught && g_live == before;
    drop(a);
    drop(b);
    printf("same=%d leaf=%d listlen=%d maplen=%d key=%d caught=%d live=%ld\n", same, leaf, listlen, maplen, key, caught, g_live - base);
    return 0;
}
`

// TestHashWalkIsIterative drives walk.c's `Hash` walker over a chain far deeper than a C stack
// holds. Each cell hashes like a derived enum payload — a start, its own value mixed in, then
// a left and a right child, then a second value — and the walk must fold each child's hash
// into its parent exactly as the recursion it replaces did: against a recursive reference on a
// small tree, and against the chain's hashes computed bottom-up. A step that aborts 100000
// frames down under a held walk leaves the heap where it was.
func TestHashWalkIsIterative(t *testing.T) {
	bin := buildCounted(t, "hashwalk", hashWalkC, false)
	out, code := runBounded(t, bin, "", 60*time.Second)
	want := "tree=1 chain=1 caught=1 live=0\n"
	if code != 0 || out != want {
		t.Fatalf("hashwalk exit=%d output %q, want exit 0 and %q", code, out, want)
	}
}

const hashWalkC = `
#include "zergrt.h"
#include <setjmp.h>
#include <stdio.h>
#include <stdlib.h>

#define DEEP 200000
#define FNV 1099511628211ull

static long g_live;
void *zrt_alloc(size_t n) { void *p = malloc(n); if (p != NULL) { g_live++; } return p; }
void zrt_free(void *p) { if (p != NULL) { g_live--; free(p); } }

typedef struct cell { int64_t v; struct cell *l; struct cell *r; } cell;
static int64_t g_abort_v = -1;

static uint64_t mix(uint64_t acc, uint64_t h) { return (acc ^ h) * FNV; }

static int step_cell(zrt_hw *w, const void *px, uint64_t *acc, size_t *at) {
    const cell *c = (const cell *)px;
    switch (*at) {
    case 0:
        if (c->v == g_abort_v) { zrt_abort("hash aborts"); }
        *acc = 1;
        *acc = mix(*acc, zrt_hash_word(c->v));
        if (c->l != NULL) { *at = 1; zrt_hw_push(w, step_cell, c->l); return ZRT_H_PUSHED; }
    case 1:
        if (c->r != NULL) { *at = 2; zrt_hw_push(w, step_cell, c->r); return ZRT_H_PUSHED; }
    case 2:;
    }
    *acc = mix(*acc, zrt_hash_word(c->v + 1));
    return ZRT_H_DONE;
}

static uint64_t ref(const cell *c) {
    uint64_t acc = mix(1, zrt_hash_word(c->v));
    if (c->l != NULL) { acc = mix(acc, ref(c->l)); }
    if (c->r != NULL) { acc = mix(acc, ref(c->r)); }
    return mix(acc, zrt_hash_word(c->v + 1));
}

static cell *mk(int64_t v, cell *l, cell *r) {
    cell *c = (cell *)zrt_alloc(sizeof(cell));
    c->v = v;
    c->l = l;
    c->r = r;
    return c;
}

static void drop_tree(cell *c) {
    if (c == NULL) { return; }
    drop_tree(c->l);
    drop_tree(c->r);
    zrt_free(c);
}

int main(void) {
    long base = g_live;
    cell *t = mk(1, mk(2, mk(3, NULL, NULL), NULL), mk(4, mk(5, NULL, mk(6, NULL, NULL)), mk(7, NULL, NULL)));
    int tree = zrt_hash_walk(step_cell, t, false) == ref(t);
    drop_tree(t);

    cell **cs = (cell **)malloc((DEEP + 1) * sizeof(cell *));
    cs[DEEP] = mk(DEEP, NULL, NULL);
    for (int64_t d = DEEP - 1; d >= 0; d--) {
        cs[d] = d % 2 ? mk(d, cs[d + 1], NULL) : mk(d, NULL, cs[d + 1]);
    }
    uint64_t want = 0;
    for (int64_t d = DEEP; d >= 0; d--) {
        uint64_t acc = mix(1, zrt_hash_word(d));
        if (d < DEEP) { acc = mix(acc, want); }
        want = mix(acc, zrt_hash_word(d + 1));
    }
    int chain = zrt_hash_walk(step_cell, cs[0], false) == want;

    g_abort_v = DEEP / 2;
    int caught = 0;
    long before = g_live;
    zrt_frame fr;
    zrt_handler_push_catch(&fr);
    if (setjmp(fr.buf) == 0) {
        (void)zrt_hash_walk(step_cell, cs[0], true);
    } else {
        caught = 1;
        zrt_err_drop(zrt_taken_err());
    }
    zrt_handler_pop(&fr);
    caught = caught && g_live == before;
    for (int64_t d = 0; d <= DEEP; d++) { zrt_free(cs[d]); }
    free(cs);
    printf("tree=%d chain=%d caught=%d live=%ld\n", tree, chain, caught, g_live - base);
    return 0;
}
`

// TestRenderWalkIsIterative drives walk.c's render walker over a chain far deeper than a C
// stack holds. Each cell renders like a derived payload — its name, its value as a cell the
// step hands over, then a left and a right child between separators — and the walk must write
// exactly the text the recursion it replaces built: against a recursive reference on a small
// tree, and against the chain's text written out in a loop. The answer is a managed str cell
// the caller gives back. A step that aborts 100000 frames down under a held walk leaves the
// heap where it was: the frames and the half-built text are both given back.
func TestRenderWalkIsIterative(t *testing.T) {
	bin := buildCounted(t, "renderwalk", renderWalkC, false)
	out, code := runBounded(t, bin, "", 60*time.Second)
	want := "tree=1 chain=1 caught=1 live=0\n"
	if code != 0 || out != want {
		t.Fatalf("renderwalk exit=%d output %q, want exit 0 and %q", code, out, want)
	}
}

const renderWalkC = `
#include "zergrt.h"
#include <setjmp.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define DEEP 200000

static long g_live;
void *zrt_alloc(size_t n) { void *p = malloc(n); if (p != NULL) { g_live++; } return p; }
void zrt_free(void *p) { if (p != NULL) { g_live--; free(p); } }

typedef struct cell { int64_t v; struct cell *l; struct cell *r; } cell;
static int64_t g_abort_v = -1;

static int step_cell(zrt_rw *w, zrt_sb *b, const void *px, size_t *at) {
    const cell *c = (const cell *)px;
    char num[32];
    switch (*at) {
    case 0:
        if (c->v == g_abort_v) { zrt_abort("render aborts"); }
        zrt_sb_put(b, "C(");
        snprintf(num, sizeof num, "%lld", (long long)c->v);
        zrt_sb_put_cell(b, zrt_str_dup(num));
        if (c->l != NULL) { zrt_sb_put(b, ", "); *at = 1; zrt_rw_push(w, step_cell, c->l); return ZRT_R_PUSHED; }
    case 1:
        if (c->r != NULL) { zrt_sb_put(b, ", "); *at = 2; zrt_rw_push(w, step_cell, c->r); return ZRT_R_PUSHED; }
    case 2:;
    }
    zrt_sb_put(b, ")");
    return ZRT_R_DONE;
}

static size_t ref(const cell *c, char *o) {
    size_t n = (size_t)sprintf(o, "C(%lld", (long long)c->v);
    if (c->l != NULL) { n += (size_t)sprintf(o + n, ", "); n += ref(c->l, o + n); }
    if (c->r != NULL) { n += (size_t)sprintf(o + n, ", "); n += ref(c->r, o + n); }
    n += (size_t)sprintf(o + n, ")");
    return n;
}

static cell *mk(int64_t v, cell *l, cell *r) {
    cell *c = (cell *)zrt_alloc(sizeof(cell));
    c->v = v;
    c->l = l;
    c->r = r;
    return c;
}

static void drop_tree(cell *c) {
    if (c == NULL) { return; }
    drop_tree(c->l);
    drop_tree(c->r);
    zrt_free(c);
}

int main(void) {
    long base = g_live;
    char small[256];
    cell *t = mk(1, mk(2, mk(3, NULL, NULL), NULL), mk(4, mk(5, NULL, mk(6, NULL, NULL)), mk(7, NULL, NULL)));
    ref(t, small);
    const char *got = zrt_render_walk(step_cell, t, false);
    int tree = strcmp(got, small) == 0;
    zrt_str_release(got);
    drop_tree(t);

    cell **cs = (cell **)malloc((DEEP + 1) * sizeof(cell *));
    cs[DEEP] = mk(DEEP, NULL, NULL);
    for (int64_t d = DEEP - 1; d >= 0; d--) {
        cs[d] = d % 2 ? mk(d, cs[d + 1], NULL) : mk(d, NULL, cs[d + 1]);
    }
    char *want = (char *)malloc((size_t)DEEP * 16 + 64);
    size_t n = 0;
    for (int64_t d = 0; d <= DEEP; d++) {
        n += (size_t)sprintf(want + n, d < DEEP ? "C(%lld, " : "C(%lld", (long long)d);
    }
    for (int64_t d = 0; d <= DEEP; d++) { want[n++] = ')'; }
    want[n] = 0;
    got = zrt_render_walk(step_cell, cs[0], false);
    int chain = strcmp(got, want) == 0;
    zrt_str_release(got);
    free(want);

    g_abort_v = DEEP / 2;
    int caught = 0;
    long before = g_live;
    zrt_frame fr;
    zrt_handler_push_catch(&fr);
    if (setjmp(fr.buf) == 0) {
        (void)zrt_render_walk(step_cell, cs[0], true);
    } else {
        caught = 1;
        zrt_err_drop(zrt_taken_err());
    }
    zrt_handler_pop(&fr);
    caught = caught && g_live == before;
    for (int64_t d = 0; d <= DEEP; d++) { zrt_free(cs[d]); }
    free(cs);
    printf("tree=%d chain=%d caught=%d live=%ld\n", tree, chain, caught, g_live - base);
    return 0;
}
`
