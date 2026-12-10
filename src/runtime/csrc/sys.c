/*
 * sys.c - the Zerg runtime's minimal system surface.
 *
 * Abort-message output plus the Phase 1f byte-level stream primitives the stdlib
 * `io` module lowers onto. The `print` keyword still emits inline libc printf and
 * does not route through here (so a non-io program is byte-identical). Keeping this
 * isolated marks the one spot a freestanding backend swaps libc read/write for a
 * platform console.
 */

/* Ask for the POSIX.1-2008 surface BEFORE any header: under a strict `-std=c11` glibc
 * hides POSIX declarations (clock_gettime, the CLOCK_* macros, open/read/…) unless a
 * feature-test macro is set. macOS exposes them regardless; this keeps Linux in step. */
#ifndef _POSIX_C_SOURCE
#define _POSIX_C_SOURCE 200809L
#endif

/* pthread_getattr_np — the only way glibc names the calling thread's stack bounds,
 * which zrt_fault_init needs for main's — is a GNU extension a strict `-std=c11`
 * glibc hides unless _GNU_SOURCE is set. And on macOS, defining _POSIX_C_SOURCE
 * above NARROWS the default surface, hiding the Darwin `_np` pair that answers the
 * same question there; _DARWIN_C_SOURCE puts it back. Both must precede every
 * #include, feature-test macros being read at the first one. */
#if defined(__linux__) && !defined(_GNU_SOURCE)
#define _GNU_SOURCE 1
#endif
#if defined(__APPLE__) && !defined(_DARWIN_C_SOURCE)
#define _DARWIN_C_SOURCE 1
#endif

#include "zergrt.h"

#if defined(__APPLE__)
#include <mach-o/dyld.h> /* _NSGetExecutablePath, for zrt_exe_path */
#endif

#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <limits.h> /* PIPE_BUF, for the File floor */
#include <pthread.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>     /* mmap, for fs.map (#492) */
#include <sys/resource.h> /* getrlimit, for main's probe limit */
#include <sys/stat.h>
#include <sys/wait.h>
#include <time.h>
#if defined(__APPLE__)
#include <sys/ucontext.h> /* the type alone: <ucontext.h> is the deprecated routines */
#else
#include <ucontext.h>
#endif
#include <unistd.h>
#if !defined(_WIN32)
#include <arpa/inet.h>
#include <netinet/in.h>
#include <poll.h>
#include <sys/socket.h>
#endif

#if !defined(MAP_ANONYMOUS) && defined(MAP_ANON)
#define MAP_ANONYMOUS MAP_ANON
#endif

/* --- the place of a stop (zrt_site_*) -------------------------------------------
 *
 * Every statement left a record of its address in one section (ZRT_AT). The floor below is
 * here so the section exists in a program whose compiler wrote none, which is what a build by
 * the seed is: its bounds would otherwise be undefined symbols at link.
 *
 * The scan is linear and unsorted: the linker joins each object's records in an order nothing
 * promises, and this runs once, on the way out of a stop. It calls nothing and writes nothing,
 * so the fault handler may use it. */
#if defined(ZRT_HAS_SITES) && defined(__APPLE__)
extern const zrt_site zrt_sites_lo __asm("section$start$__DATA$__zrt_sites");
extern const zrt_site zrt_sites_hi __asm("section$end$__DATA$__zrt_sites");
#elif defined(ZRT_HAS_SITES)
extern const zrt_site zrt_sites_lo __asm("__start_zrt_sites");
extern const zrt_site zrt_sites_hi __asm("__stop_zrt_sites");
#endif

#if defined(ZRT_HAS_SITES)
static const zrt_site zrt_site_floor ZRT_SITE_SECTION = {NULL, NULL, 0, 0, 0};

/* site_of answers the last record at or before pc when that record names a place: past a
 * ZRT_AT_END, or below every record, the address is not in a Zerg statement. */
static const zrt_site *site_of(uintptr_t pc) {
	const zrt_site *best = &zrt_site_floor;
	for (const zrt_site *s = &zrt_sites_lo; s < &zrt_sites_hi; s++) {
		uintptr_t at = (uintptr_t)s->pc;
		if (at > pc) {
			continue;
		}
		if (at > (uintptr_t)best->pc || (at == (uintptr_t)best->pc && s->seq > best->seq)) {
			best = s;
		}
	}
	return best->path != NULL ? best : NULL;
}

/* A frame holds the caller's frame pointer and then the return address, on both of the
 * targets this is written for; the build asks for -fno-omit-frame-pointer so a frame is
 * always there to read. Anywhere else the answer is no place, never a guess. */
#if defined(__x86_64__) || defined(__aarch64__)
#define ZRT_WALKS_FRAMES 1
#define ZRT_WALK_DEPTH   256

/* walk_sites follows the chain from fp. A stack only grows one way, so a link that does not
 * move up, or is misaligned, is the end of what this code laid out. A return address is the
 * instruction AFTER the call, which is the next statement's when the call ended this one, so
 * the address looked up is one back. */
static const zrt_site *walk_sites(uintptr_t fp) {
	for (int depth = 0; depth < ZRT_WALK_DEPTH && fp != 0 && fp % sizeof(void *) == 0; depth++) {
		const uintptr_t *frame = (const uintptr_t *)fp;
		const zrt_site *site = site_of(frame[1] - 1);
		if (site != NULL) {
			return site;
		}
		if (frame[0] <= fp) {
			break;
		}
		fp = frame[0];
	}
	return NULL;
}
#endif
#endif

const zrt_site *zrt_site_here(void) {
#if defined(ZRT_HAS_SITES) && defined(ZRT_WALKS_FRAMES)
	return walk_sites((uintptr_t)__builtin_frame_address(0));
#else
	return NULL;
#endif
}

void zrt_report(const char *kind, const char *msg) {
	zrt_report_at(kind, msg, NULL);
}

void zrt_report_at(const char *kind, const char *msg, const zrt_site *site) {
	if (msg == NULL) {
		return;
	}
	/* Written in pieces rather than concatenated: this runs on the abort path, where an
	 * allocation is both a thing that can fail and a thing nothing is left to free — a
	 * reported abort inside a coroutine longjmps on and the program carries on, so a
	 * joined string would be one leak per crash, under a leak gate that is watching.
	 *
	 * AND THE PIECES ARE LOCKED TOGETHER, which is the part that does not follow from the
	 * above and was missing. Each stdio call takes the stream lock on its own, so two
	 * threads aborting at once interleaved at the seam — and the shape that produced is
	 * worse than a garbled line: `IOError: ` followed by another thread's message reads as
	 * a perfectly ordinary diagnostic while naming the wrong kind. Eight threads reporting
	 * 3000 lines each measured 9679 torn lines, 1299 of them mispaired that way; holding
	 * the lock across the group measures 0 of both, at no allocation and no length limit.
	 *
	 * flockfile is the same POSIX.1-2008 surface the rest of this file already asks for at
	 * the top, and it is re-entrant per thread, so nothing here deadlocks against stdio
	 * called underneath it. */
	flockfile(stderr);
	if (kind != NULL) {
		fputs(kind, stderr);
		fputs(": ", stderr);
	}
	fputs(msg, stderr);
	fputc('\n', stderr);
	if (site != NULL) {
		fprintf(stderr, "  --> %s:%d:%d\n", site->path, site->line, site->col);
	}
	funlockfile(stderr);
}

/* --- stack-overflow naming (zrt_fault_*) --------------------------------------
 *
 * The BACKSTOP behind ZRT_PROBE (#480): a probed function's overflow is an ordinary
 * abort, and what reaches the guard page is a C frame or an unprobed chain deeper than
 * the reserve. That fault the abort contract cannot route through zrt_abort: by the
 * time it is observable, the faulting stack is exhausted — nothing on it can run, so
 * there is no unwind and the pending `defer`s are skipped. What is fixed here is the NAME
 * and the STATUS: the overflow now dies as `StackOverflowError: stack overflow` on
 * stderr with exit status 1, the shape every other abort has, instead of as a bare
 * signal the shell reports.
 *
 * Overflow-or-not is decided by the fault address, and the two windows are as NARROW
 * as the two stacks allow, because everything they over-claim is a genuine memory bug
 * wearing this error's name. A coroutine's stack begins with a real PROT_NONE guard
 * page, so its window is that page EXACTLY — an overflow's si_addr always lands inside
 * it, and no slack below it is needed or honest (measured on macOS/arm64 and
 * Linux/aarch64, with frames from 512B to 1MB: both compilers stack-probe, so not one
 * of them stepped over the page). Main's native stack has no mapping this process
 * made, only the OS guard region under the low bound pthread reports, so its window is
 * the ONE page below that bound — measured to be enough, where zero was not.
 *
 * A fault in neither window is passed on rather than reported: the handler puts back
 * whatever action was installed before this one — a sanitizer's, or the default
 * disposition — and returns, so the faulting instruction re-fires and the fault dies
 * as itself, with the diagnostic that handler gives. That chaining is the difference
 * between an ASan build printing `SEGV on unknown address 0x10` with a stack trace and
 * printing nothing at all; restoring SIG_DFL instead threw ASan's report away.
 *
 * Everything the handler does after deciding is async-signal-safe by construction:
 * write(2), sigaction(2) and _exit(2) only — all three on POSIX's list — no printf, no
 * malloc, no unwind. It runs on its own sigaltstack because the normal stack being
 * unusable is the very case it exists for; without SA_ONSTACK the handler could not
 * even be entered.
 *
 * The state the handler reads is `volatile`: C11 7.14.1.1p5 promises nothing about any
 * other object a handler touches. */

/* the guard PAGE of the coroutine stack THIS thread is running user code on right now;
 * 0 while it runs on its own native stack. Set by the scheduler around every switch. */
static ZRT_THREAD_LOCAL volatile uintptr_t t_guard_lo;
static ZRT_THREAD_LOCAL volatile uintptr_t t_guard_hi;

/* main's native stack low bound, recorded at entry; 0 = unknown (a platform with no
 * stack query — an overflow there dies by signal, as before). THREAD-LOCAL, so it is
 * consulted only on the thread it describes: a worker whose fault arrives while it is
 * between coroutines has no bounds to compare against, and comparing it against MAIN's
 * would be a cross-thread guess that could only widen the mislabel. */
static ZRT_THREAD_LOCAL volatile uintptr_t t_main_stack_lo;

/* the host page size, read once at init — sysconf is not async-signal-safe, so the
 * handler may not ask. */
static volatile uintptr_t g_page;

static bool fault_is_overflow(uintptr_t addr) {
	if (t_guard_lo != 0) {
		/* on a coroutine stack: the guard page is the whole tripwire, exactly */
		return addr >= t_guard_lo && addr < t_guard_hi;
	}
	if (t_main_stack_lo != 0) {
		/* main's native stack: an overflow faults in the page below the low bound */
		return addr >= t_main_stack_lo - g_page && addr < t_main_stack_lo;
	}
	return false;
}

/* the actions installed before this runtime's, so a fault this handler does not claim
 * goes back to whoever had the signal first. Written once, under g_fault_installed. */
static struct sigaction g_old_segv;
static struct sigaction g_old_bus;
static bool g_fault_installed;

/* fault_write writes all of s, or as much as the descriptor will take. */
static void fault_write(const char *s) {
	size_t len = strlen(s);
	size_t off = 0;
	while (off < len) {
		ssize_t w = write(2, s + off, len - off);
		if (w <= 0) {
			return;
		}
		off += (size_t)w;
	}
}

/* fault_write_int is the decimal printf would have written, and is not allowed to call. */
static void fault_write_int(int n) {
	char buf[16];
	size_t i = sizeof(buf) - 1;
	buf[i] = '\0';
	do {
		buf[--i] = (char)('0' + n % 10);
		n /= 10;
	} while (n > 0 && i > 0);
	fault_write(buf + i);
}

/* fault_site reads the place from the registers the fault stopped with, since the handler is
 * on another stack and its own frames lead nowhere.
 *
 * The pc comes first and is exact: the faulting instruction, not a return address. An
 * overflow most often lands in a callee's prologue, where the frame pointer is still the
 * caller's: a walk from it would start one call too far out, and in mutual recursion that
 * names the wrong function. So the return address comes second, from where the call left it,
 * and is read only when it does not itself lie in the guard page. A target this does not know
 * answers no place. */
static const zrt_site *fault_site(void *ctx) {
#if defined(ZRT_HAS_SITES) && defined(ZRT_WALKS_FRAMES)
	ucontext_t *uc = ctx;
	uintptr_t pc, fp, ret = 0;
#if defined(__APPLE__) && defined(__aarch64__)
	pc = (uintptr_t)uc->uc_mcontext->__ss.__pc;
	fp = (uintptr_t)uc->uc_mcontext->__ss.__fp;
	ret = (uintptr_t)uc->uc_mcontext->__ss.__lr;
#elif defined(__APPLE__) && defined(__x86_64__)
	pc = (uintptr_t)uc->uc_mcontext->__ss.__rip;
	fp = (uintptr_t)uc->uc_mcontext->__ss.__rbp;
	if (!fault_is_overflow((uintptr_t)uc->uc_mcontext->__ss.__rsp)) {
		ret = *(const uintptr_t *)uc->uc_mcontext->__ss.__rsp;
	}
#elif defined(__linux__) && defined(__aarch64__)
	pc = (uintptr_t)uc->uc_mcontext.pc;
	fp = (uintptr_t)uc->uc_mcontext.regs[29];
	ret = (uintptr_t)uc->uc_mcontext.regs[30];
#elif defined(__linux__) && defined(__x86_64__)
	pc = (uintptr_t)uc->uc_mcontext.gregs[REG_RIP];
	fp = (uintptr_t)uc->uc_mcontext.gregs[REG_RBP];
	if (!fault_is_overflow((uintptr_t)uc->uc_mcontext.gregs[REG_RSP])) {
		ret = *(const uintptr_t *)uc->uc_mcontext.gregs[REG_RSP];
	}
#else
	(void)uc;
	return NULL;
#endif
	const zrt_site *site = site_of(pc);
	if (site == NULL && ret != 0) {
		site = site_of(ret - 1);
	}
	if (site == NULL && !fault_is_overflow(fp)) {
		site = walk_sites(fp);
	}
	return site;
#else
	(void)ctx;
	return NULL;
#endif
}

/* overflow_die writes the overflow's two lines and ends the process; the guard page's
 * handler and a nested probe hit share it, so the hard fault reads one way. */
static _Noreturn void overflow_die(const zrt_site *site) {
	fault_write("StackOverflowError: stack overflow\n");
	if (site != NULL) {
		fault_write("  --> ");
		fault_write(site->path);
		fault_write(":");
		fault_write_int(site->line);
		fault_write(":");
		fault_write_int(site->col);
		fault_write("\n");
	}
	_exit(1);
}

_Noreturn void zrt_overflow_exit(void) {
	overflow_die(zrt_site_here());
}

/* --- a mapped file's fault (#492) ----------------------------------------------
 *
 * A file `fs.map` answered can be TRUNCATED by another process while the program holds it,
 * and a read of a page past the new end faults with SIGBUS. That is an IOError, not a crash:
 * the program asked for the file and the file went away under it.
 *
 * THE HANDLER DOES NOT ABORT FROM HERE. An abort runs the unwind's defers and drops, which is
 * arbitrary code, and this is a signal handler on a 32KB alternate stack. It rewrites the
 * interrupted context instead, so that returning from the handler resumes the faulting thread
 * on its own stack in zrt_map_fault — as if the faulting instruction had been a call to it —
 * and that is an ordinary abort, which `guard {}` catches. The kernel's return from the
 * handler puts back the signal mask, so a second truncation faults the same way.
 *
 * Which addresses are a mapping's is a REGISTRY the handler can walk without a lock: slots are
 * claimed and given back under a spin lock, never freed, and a slot's range is written `hi`
 * before `lo` and cleared `lo` first, so a reader never sees a live `lo` against a stale `hi`.
 * A fault outside every live mapping is passed on exactly as before. */
typedef struct zrt_map_slot {
	int64_t              lo; /* 0 while the slot is free */
	int64_t              hi;
	struct zrt_map_slot *next;
} zrt_map_slot;

static zrt_map_slot *volatile g_map_slots;
static int64_t                g_map_lock;

static bool map_owns(uintptr_t addr) {
	for (zrt_map_slot *s = g_map_slots; s != NULL; s = s->next) {
		uintptr_t lo = (uintptr_t)zrt_atomic_load(&s->lo);
		if (lo != 0 && addr >= lo && addr < (uintptr_t)zrt_atomic_load(&s->hi)) {
			return true;
		}
	}
	return false;
}

static _Noreturn __attribute__((noinline)) void zrt_map_fault(void) {
	zrt_abort_kind(ZRT_ERR_IO, "mapped file was truncated while it was read");
}

/* map_fault_resume points the interrupted context at zrt_map_fault, and answers whether this
 * target knows how. x86-64 pushes the faulting pc as the call's return address, below the red
 * zone, keeping the stack aligned as at a function's entry; arm64 puts it in the link
 * register. Nothing ever returns there: the frame is abandoned by the abort's longjmp. */
static bool map_fault_resume(void *ctx) {
	ucontext_t *uc = ctx;
	uintptr_t fn = (uintptr_t)&zrt_map_fault;
#if defined(__APPLE__) && defined(__aarch64__)
	uc->uc_mcontext->__ss.__lr = uc->uc_mcontext->__ss.__pc;
	uc->uc_mcontext->__ss.__pc = fn;
	return true;
#elif defined(__APPLE__) && defined(__x86_64__)
	uintptr_t sp = ((uintptr_t)uc->uc_mcontext->__ss.__rsp - 128) & ~(uintptr_t)15;
	sp -= 8;
	*(uintptr_t *)sp = (uintptr_t)uc->uc_mcontext->__ss.__rip;
	uc->uc_mcontext->__ss.__rsp = sp;
	uc->uc_mcontext->__ss.__rip = fn;
	return true;
#elif defined(__linux__) && defined(__aarch64__)
	uc->uc_mcontext.regs[30] = uc->uc_mcontext.pc;
	uc->uc_mcontext.pc = fn;
	return true;
#elif defined(__linux__) && defined(__x86_64__)
	uintptr_t sp = ((uintptr_t)uc->uc_mcontext.gregs[REG_RSP] - 128) & ~(uintptr_t)15;
	sp -= 8;
	*(uintptr_t *)sp = (uintptr_t)uc->uc_mcontext.gregs[REG_RIP];
	uc->uc_mcontext.gregs[REG_RSP] = (greg_t)sp;
	uc->uc_mcontext.gregs[REG_RIP] = (greg_t)fn;
	return true;
#else
	(void)uc;
	(void)fn;
	return false;
#endif
}

static void fault_handler(int sig, siginfo_t *si, void *ctx) {
	if (si != NULL && fault_is_overflow((uintptr_t)si->si_addr)) {
		overflow_die(fault_site(ctx));
	}
	if (sig == SIGBUS && si != NULL && map_owns((uintptr_t)si->si_addr)) {
		if (map_fault_resume(ctx)) {
			return;
		}
		/* a target whose context this cannot rewrite still says what happened */
		fault_write("IOError: mapped file was truncated while it was read\n");
		_exit(1);
	}
	/* not a stack overflow: hand the signal back to the action that was there before
	 * and return, so the faulting instruction re-fires into it. */
	{
		const struct sigaction *old = (sig == SIGBUS) ? &g_old_bus : &g_old_segv;
		(void)sigaction(sig, old, NULL);
	}
}

void zrt_fault_thread_init(void) {
#ifdef ZRT_ASAN
	/* ASan already gave every thread an alternate signal stack, and it UNMAPS
	 * whatever sigaltstack answers at thread exit, assuming its own mapping is
	 * still installed. Replacing it with this TLS array made that munmap fail and
	 * ASan abort the teardown — so under ASan, keep ASan's altstack: the handler
	 * above is SA_ONSTACK and runs on it just the same. */
#else
	/* the normal stack is exactly what is exhausted when this handler matters, so
	 * the handler needs its own ground. Static and thread-local: no allocation,
	 * one per thread, alive as long as the thread — nothing to free, ever. 32KB is
	 * the conventional SIGSTKSZ ceiling, spelled as a constant because glibc's
	 * SIGSTKSZ has been a sysconf call since 2.34 and cannot size an array. This
	 * handler's own needs are a few hundred bytes. */
	static ZRT_THREAD_LOCAL char altstack[32 * 1024];
	stack_t ss;
	ss.ss_sp = altstack;
	ss.ss_size = sizeof(altstack);
	ss.ss_flags = 0;
	(void)sigaltstack(&ss, NULL);
#endif
}

/* STDOUT IS UNBUFFERED, and that is a language rule rather than a tuning choice.
 *
 * `print` lowers to libc `printf` and `io.*` lowers to `write(2)` below, so with stdout
 * line- or block-buffered the two paths reach the terminal in the order their BUFFERS
 * flush rather than the order the program wrote them: a program alternating `print` and
 * `io.println` four times emitted both io lines first and both print lines after, at a
 * terminal and through a pipe alike. That is not a rare race, it is what the two paths do.
 * The same gap put an abort's stderr line ahead of output that was written before it.
 *
 * Go's stdout is unbuffered and `fmt.Println` writes straight to it, which is the model
 * this language takes: the cost is a syscall per write, and the thing bought is that what
 * a program printed is what a reader sees, in that order, without knowing which of two
 * spellings produced each line. A program that wants the syscalls amortized builds its
 * line and writes it once, which is a thing it can do and a buffer is not.
 *
 * A constructor rather than a line in each entry shim: there are six of those (entry.c),
 * and a rule that has to be repeated six times is a rule that will be five places the next
 * time an entry shape is added. */
__attribute__((constructor)) static void zrt_stdio_init(void) {
	setvbuf(stdout, NULL, _IONBF, 0);
}

void zrt_fault_init(void) {
	long pg = sysconf(_SC_PAGESIZE);
	g_page = (pg > 0) ? (uintptr_t)pg : 4096;
	zrt_fault_thread_init();
	uintptr_t hi = 0;
#if defined(__APPLE__)
	{
		pthread_t self = pthread_self();
		hi = (uintptr_t)pthread_get_stackaddr_np(self);
		t_main_stack_lo = hi - (uintptr_t)pthread_get_stacksize_np(self);
	}
#elif defined(__linux__)
	{
		pthread_attr_t attr;
		if (pthread_getattr_np(pthread_self(), &attr) == 0) {
			void *lo = NULL;
			size_t size = 0;
			if (pthread_attr_getstack(&attr, &lo, &size) == 0) {
				t_main_stack_lo = (uintptr_t)lo;
				hi = (uintptr_t)lo + size;
			}
			(void)pthread_attr_destroy(&attr);
		}
	}
#endif
	/* main's probe limit (#480), RESERVE above the low bound. Under `ulimit -s unlimited`
	 * the bound pthread reports is no real floor, so the probe counts from 8 MiB below the
	 * top instead; an unknown bound leaves main unprobed, on the guard-page backstop. */
	if (t_main_stack_lo != 0) {
		uintptr_t lo_eff = t_main_stack_lo;
		struct rlimit rl;
		if (getrlimit(RLIMIT_STACK, &rl) == 0 && rl.rlim_cur == RLIM_INFINITY && hi - lo_eff > (uintptr_t)8 << 20) {
			lo_eff = hi - ((uintptr_t)8 << 20);
		}
		zrt_stack_limit_put((char *)(lo_eff + ZRT_STACK_RESERVE));
	} else {
		zrt_stack_limit_put(NULL);
	}
	/* ONCE, and the guard is not a nicety: there are seven callers (six entry.c
	 * shims and sched_init), and a second install would save THIS handler as the
	 * old one — after which an unclaimed fault hands the signal to itself and
	 * ping-pongs forever instead of dying. */
	if (!g_fault_installed) {
		struct sigaction sa;
		memset(&sa, 0, sizeof(sa));
		sa.sa_sigaction = fault_handler;
		sa.sa_flags = SA_SIGINFO | SA_ONSTACK;
		sigemptyset(&sa.sa_mask);
		g_fault_installed = true;
		(void)sigaction(SIGSEGV, &sa, &g_old_segv);
		(void)sigaction(SIGBUS, &sa, &g_old_bus);
	}
}

void zrt_fault_stack_set(void *base, size_t guard_len) {
	/* hi BEFORE lo: lo != 0 is what arms the coroutine window, so writing it last
	 * means the handler never reads a live lo against a stale hi. */
	t_guard_hi = (uintptr_t)base + guard_len;
	t_guard_lo = (uintptr_t)base;
}

long zrt_write(int fd, const uint8_t *buf, size_t n) {
	size_t off = 0;
	while (off < n) {
		ssize_t w = write(fd, buf + off, n - off);
		if (w < 0) {
			return -1;
		}
		off += (size_t)w;
	}
	return (long)off;
}

long zrt_read(int fd, uint8_t *buf, size_t n) {
	ssize_t r = read(fd, buf, n);
	return (long)r;
}

long zrt_write_str(int fd, const char *s) {
	if (s == NULL) {
		return 0;
	}
	return zrt_write(fd, (const uint8_t *)s, strlen(s));
}

long zrt_write_int(int fd, int64_t v) {
	char buf[32];
	int len = snprintf(buf, sizeof(buf), "%lld", (long long)v);
	if (len < 0) {
		return -1;
	}
	return zrt_write(fd, (const uint8_t *)buf, (size_t)len);
}

/*
 * Atomic[int] cell operations (Phase 1f U2). The stdlib `atomic` module lowers a
 * shared Atomic[int] onto a Ref[int] box and calls these on its payload pointer,
 * so every copy of the box (including one sent across `spawn`) names one cell.
 * Sequential-consistency ordering is what makes them correct under the M:N
 * scheduler, where two coroutines really do run on two CPUs at once — it was
 * already the ordering before M:N landed, so nothing about the Zerg surface
 * changed when it did. The __atomic_* builtins operate on a plain int64_t*, so
 * the payload needs no _Atomic storage qualifier.
 */
int64_t zrt_atomic_load(int64_t *p) {
	return __atomic_load_n(p, __ATOMIC_SEQ_CST);
}

int64_t zrt_atomic_store(int64_t *p, int64_t v) {
	__atomic_store_n(p, v, __ATOMIC_SEQ_CST);
	return v;
}

int64_t zrt_atomic_swap(int64_t *p, int64_t v) {
	return __atomic_exchange_n(p, v, __ATOMIC_SEQ_CST);
}

int64_t zrt_atomic_add(int64_t *p, int64_t n) {
	return __atomic_fetch_add(p, n, __ATOMIC_SEQ_CST);
}

bool zrt_atomic_cas(int64_t *p, int64_t expect, int64_t desired) {
	return __atomic_compare_exchange_n(p, &expect, desired, false, __ATOMIC_SEQ_CST,
	                                   __ATOMIC_SEQ_CST);
}

/* zrt_os_args builds a `list[str]` of the command-line arguments — the value a
 * `fn main(args: list[str])` receives. The program name (argv[0]) is skipped: `args`
 * is the program's own interface, so `myprog build a.zg` yields ["build", "a.zg"]
 * (docs/runtime/package.md). Each element is a `const char*` copied BY VALUE (a str is a
 * pointer); the argv strings the C runtime owns outlive the program, so nothing is
 * duplicated. The one heap allocation is the list's own buffer, which main frees as
 * its by-value parameter at scope exit. */
zrt_list zrt_os_args(int argc, char **argv) {
	zrt_list l;
	/* Each argv string is copied into an rc=1 string CELL (S2), and the list carries the
	 * str element vtable (retain on copy, release on drop). This gives a str-managed program
	 * a real cell to retain/release — a raw argv pointer would crash header recovery — while
	 * keeping the list alloc/free BALANCED: the list's own drop releases each cell. The one
	 * shape serves managed and unmanaged programs alike. */
	zrt_list_init(&l, sizeof(const char *), &zrt_str_elem_vt);
	for (int i = 1; i < argc; i++) {
		size_t      n = strlen(argv[i]);
		char       *p = (char *)zrt_ref_payload(zrt_ref_alloc(n + 1, NULL));
		memcpy(p, argv[i], n + 1);
		const char *s = p; /* rc=1, owned by the list */
		zrt_list_push(&l, &s);
	}
	return l;
}

/*
 * Whole-file read floor (Phase 1, pure-Zerg io). These are the irreducible syscall
 * leaves the stdlib `io.read_file` lowers onto — thin 1:1 wrappers, no loop of their
 * own: the open/read-chunk/close ORCHESTRATION lives in pure Zerg (src/stdlib/io.zg),
 * per the zero-external-dependency principle (the runtime is the self syscall layer,
 * like Go's). An fd crosses to Zerg as a plain int.
 */

/* zrt_open opens path read-only and returns its fd, aborting IOError when the file
 * cannot be opened (a value-failure that `guard { io.read_file(p) }` demotes). */
int64_t zrt_open(const char *path) {
	int fd = open(path, O_RDONLY);
	if (fd < 0) {
		zrt_abort_kind(ZRT_ERR_IO, "cannot open file");
	}
	return (int64_t)fd;
}

/* zrt_read_fd reads up to 4096 bytes from fd into a fresh list[byte] chunk — the bounded
 * read an `io.Fd` stream and the language server take. An empty chunk marks end of input;
 * a read error aborts IOError. */
zrt_list zrt_read_fd(int64_t fd) {
	zrt_list l;
	zrt_list_init(&l, sizeof(uint8_t), NULL);
	uint8_t buf[4096];
	ssize_t n = read((int)fd, buf, sizeof(buf));
	if (n < 0) {
		zrt_abort_kind(ZRT_ERR_IO, "read failed");
	}
	zrt_list_append_raw(&l, buf, (size_t)n);
	return l;
}

/* zrt_read_all reads fd to end of input into one list[byte] — io.read_file's and
 * io.read_stdin's whole read. The loop is here and not in Zerg because the language has
 * no bulk append: a Zerg loop over zrt_read_fd paid one append per BYTE, and this pays one
 * per 4096-byte chunk. A read error aborts IOError; EINTR is retried. */
zrt_list zrt_read_all(int64_t fd) {
	zrt_list l;
	zrt_list_init(&l, sizeof(uint8_t), NULL);
	uint8_t buf[4096];
	for (;;) {
		ssize_t n = read((int)fd, buf, sizeof(buf));
		if (n < 0 && errno == EINTR) {
			continue;
		}
		if (n < 0) {
			zrt_abort_kind(ZRT_ERR_IO, "read failed");
		}
		if (n == 0) {
			return l;
		}
		zrt_list_append_raw(&l, buf, (size_t)n);
	}
}

/* zrt_close closes fd, returning close(2)'s status; io.read_file calls it once
 * zrt_read_all hits end of input. */
int64_t zrt_close(int64_t fd) {
	return (int64_t)close((int)fd);
}

/*
 * fs.map (#492): a file answered as a list[byte] without being read.
 *
 * THE LAYOUT keeps zrt_list as it is. One anonymous page is reserved and the file is mapped
 * with MAP_FIXED directly after it, so `data` is the file's first byte and the list buffer's
 * header — list.c's, with the mapped release kind — sits at the end of the reserved page,
 * where every buffer's header sits. The start of that page holds what only a mapping needs:
 *
 *   [ zrt_map_info ... | rc ][ the file's pages ............ ]
 *   ^ base               ^ data - header        ^ data
 *
 * THE FIRST MAPPING IS THE FILE'S, SHARED AND READ-ONLY, and that is the rule that `mut` is a
 * write permission, not a stability guarantee (docs/core/memory.md): a binding that is not
 * `mut` never writes, and the bytes it reads are the file's, including a change another
 * process makes. MAP_PRIVATE would not do for it: on macOS a private mapping is a snapshot
 * that neither sees an outside write nor faults on a truncation, and Linux shows both.
 *
 * A WRITE GETS A PRIVATE MAPPING. list.c asks zrt_map_private before any write, and the
 * answer is a fresh MAP_PRIVATE writable mapping of the same file: the kernel copies a page
 * at its first write, and no write ever reaches the file. It is fresh even for a sole owner,
 * because a MAP_FIXED over a live range that fails may already have unmapped it. A buffer
 * already private has been written, and its bytes are no longer the file's, so a sharer that
 * writes copies it to the heap like any other buffer — that is the NULL answer.
 *
 * Each mapping keeps a duplicate of the fd, closed with the mapping, since a private remap
 * needs the file and a path may have been renamed or removed since.
 */
typedef struct {
	int64_t       fd;   /* this mapping's own duplicate of the file's fd */
	size_t        span; /* bytes reserved from base: the header page and the file's pages */
	bool          priv; /* MAP_PRIVATE and writable; false while it is the file's, read-only */
	zrt_map_slot *slot; /* this mapping's range in the fault registry */
} zrt_map_info;

static size_t map_page(void) {
	static size_t page;
	if (page == 0) {
		long pg = sysconf(_SC_PAGESIZE);
		page = pg > 0 ? (size_t)pg : 4096;
	}
	return page;
}

static zrt_map_info *map_info(uint8_t *data) {
	return (zrt_map_info *)(void *)(data - map_page());
}

static void map_lock(void) {
	while (!zrt_atomic_cas(&g_map_lock, 0, 1)) {
	}
}

static void map_unlock(void) {
	zrt_atomic_store(&g_map_lock, 0);
}

static zrt_map_slot *map_register(uintptr_t lo, uintptr_t hi) {
	map_lock();
	zrt_map_slot *s = g_map_slots;
	while (s != NULL && zrt_atomic_load(&s->lo) != 0) {
		s = s->next;
	}
	if (s == NULL) {
		s = zrt_alloc(sizeof(*s));
		s->lo = 0;
		s->hi = 0;
		s->next = g_map_slots;
		__atomic_store_n(&g_map_slots, s, __ATOMIC_SEQ_CST);
	}
	zrt_atomic_store(&s->hi, (int64_t)hi);
	zrt_atomic_store(&s->lo, (int64_t)lo);
	map_unlock();
	return s;
}

static void map_unregister(zrt_map_slot *s) {
	map_lock();
	zrt_atomic_store(&s->lo, 0);
	zrt_atomic_store(&s->hi, 0);
	map_unlock();
}

/* map_region maps len bytes of fd behind a reserved header page and answers `data`, or NULL
 * when the system will not map it. It takes fd: a failure closes it. */
static uint8_t *map_region(int fd, size_t len, bool priv) {
	size_t page = map_page();
	size_t span = page + (len + page - 1) / page * page;
	uint8_t *base = mmap(NULL, span, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
	if (base == MAP_FAILED) {
		close(fd);
		return NULL;
	}
	int prot = priv ? PROT_READ | PROT_WRITE : PROT_READ;
	int flags = (priv ? MAP_PRIVATE : MAP_SHARED) | MAP_FIXED;
	if (mmap(base + page, len, prot, flags, fd, 0) == MAP_FAILED) {
		munmap(base, span);
		close(fd);
		return NULL;
	}
	zrt_map_info *info = (zrt_map_info *)(void *)base;
	info->fd = fd;
	info->span = span;
	info->priv = priv;
	info->slot = map_register((uintptr_t)(base + page), (uintptr_t)(base + span));
	zrt_buf_mapped_init(base + page);
	return base + page;
}

zrt_list zrt_map_fd(int64_t fd) {
	struct stat st;
	if (fstat((int)fd, &st) != 0) {
		zrt_abort_kind(ZRT_ERR_IO, "cannot stat file");
	}
	/* a pipe or a device has no pages to map, and an empty file has none either: mmap refuses
	 * a zero length, and a /proc file says 0 and has bytes, which only a read finds */
	if (!S_ISREG(st.st_mode) || st.st_size <= 0) {
		return zrt_read_all(fd);
	}
	int own = fcntl((int)fd, F_DUPFD_CLOEXEC, 0);
	uint8_t *data = own < 0 ? NULL : map_region(own, (size_t)st.st_size, false);
	if (data == NULL) {
		return zrt_read_all(fd);
	}
	zrt_list l;
	zrt_list_init(&l, sizeof(uint8_t), NULL);
	l.data = data;
	l.len = (size_t)st.st_size;
	l.cap = l.len;
	return l;
}

uint8_t *zrt_map_private(uint8_t *data, size_t len, bool sole) {
	zrt_map_info *info = map_info(data);
	if (info->priv) {
		return sole ? data : NULL;
	}
	int own = fcntl((int)info->fd, F_DUPFD_CLOEXEC, 0);
	return own < 0 ? NULL : map_region(own, len, true);
}

void zrt_map_free(uint8_t *data) {
	zrt_map_info *info = map_info(data);
	uint8_t *base = (uint8_t *)info;
	size_t span = info->span;
	map_unregister(info->slot);
	close((int)info->fd);
	munmap(base, span);
}

/*
 * Clock leaves the stdlib `time` module lowers onto. Thin wrappers over clock_gettime;
 * all higher-level logic (durations, formatting) is pure Zerg above them.
 */

/* zrt_time_unix returns the wall-clock time in whole seconds since the Unix epoch. `ts`
 * is zero-initialised so a (near-impossible) clock_gettime failure yields 0, not garbage. */
int64_t zrt_time_unix(void) {
	struct timespec ts = {0};
	clock_gettime(CLOCK_REALTIME, &ts);
	return (int64_t)ts.tv_sec;
}

/* zrt_time_mono returns a monotonic clock reading in nanoseconds — meaningful only as a
 * difference between two readings (measuring elapsed time), not as an absolute date. */
int64_t zrt_time_mono(void) {
	struct timespec ts = {0};
	clock_gettime(CLOCK_MONOTONIC, &ts);
	return (int64_t)ts.tv_sec * 1000000000 + (int64_t)ts.tv_nsec;
}

/*
 * Process & platform leaves the stdlib `os` module lowers onto. A str returned to Zerg
 * must be a MANAGED cell (a str-managed program releases it, so a static/foreign pointer
 * would crash header recovery) — sys_str_cell copies a C string into a fresh rc=1 cell,
 * the same shape zrt_os_args builds.
 */

/* sys_str_cell copies the NUL-terminated s (NULL treated as "") into a fresh str cell. */
static const char *sys_str_cell(const char *s) {
	if (s == NULL) {
		s = "";
	}
	size_t n = strlen(s);
	char  *p = (char *)zrt_ref_payload(zrt_ref_alloc(n + 1, NULL));
	memcpy(p, s, n + 1);
	return p;
}

/* zrt_platform / zrt_arch return the TARGET OS / architecture as a str. They resolve at
 * C-compile time (#ifdef), so the value is exactly the platform `cc` built for. */
const char *zrt_platform(void) {
#if defined(__APPLE__)
	return sys_str_cell("darwin");
#elif defined(__linux__)
	return sys_str_cell("linux");
#elif defined(_WIN32)
	return sys_str_cell("windows");
#elif defined(__FreeBSD__)
	return sys_str_cell("freebsd");
#else
	return sys_str_cell("unknown");
#endif
}

/* zrt_exe_path answers the path of the RUNNING executable, or "" when the host will not
 * say. It is how a toolchain finds the files it was installed beside — its runtime C
 * sources and its standard library — without being told where it lives by an environment
 * variable or by the current directory, neither of which the user set.
 *
 * argv[0] is not enough and is deliberately not used: it is whatever the caller passed,
 * which is a bare name when the binary came off PATH. Each host has one call that answers
 * the real thing, and a host with none answers "" — the caller falls back rather than
 * guessing from a name.
 */
const char *zrt_exe_path(void) {
#if defined(__APPLE__)
	char     buf[4096];
	uint32_t n = (uint32_t)sizeof(buf);
	if (_NSGetExecutablePath(buf, &n) != 0) {
		return sys_str_cell("");
	}
	char real[4096];
	if (realpath(buf, real) == NULL) {
		return sys_str_cell(buf);
	}
	return sys_str_cell(real);
#elif defined(__linux__)
	char    buf[4096];
	ssize_t n = readlink("/proc/self/exe", buf, sizeof(buf) - 1);
	if (n <= 0) {
		return sys_str_cell("");
	}
	buf[n] = '\0';
	return sys_str_cell(buf);
#else
	return sys_str_cell("");
#endif
}

const char *zrt_arch(void) {
#if defined(__aarch64__) || defined(__arm64__)
	return sys_str_cell("arm64");
#elif defined(__x86_64__) || defined(_M_X64)
	return sys_str_cell("x86_64");
#elif defined(__i386__)
	return sys_str_cell("x86");
#elif defined(__riscv) && __riscv_xlen == 64
	return sys_str_cell("riscv64");
#else
	return sys_str_cell("unknown");
#endif
}

/* zrt_getenv returns a COPY of environment variable key's value (an empty str when the
 * variable is unset — pair with zrt_has_env to tell the two apart). */
const char *zrt_getenv(const char *key) {
	return sys_str_cell(getenv(key));
}

/* zrt_has_env reports whether environment variable key is set. */
bool zrt_has_env(const char *key) {
	return getenv(key) != NULL;
}

/*
 * The two WRITES to the environment, and the one hazard neither of them can close.
 *
 * POSIX'S `environ` IS NOT THREAD-SAFE, AND THAT IS NOT THIS RUNTIME'S RACE TO FIX. setenv(3)
 * may REALLOC the `environ` array and free the old one; getenv(3) hands back a pointer INTO
 * it. So a setenv on one thread while another is inside getenv is a use-after-free in libc,
 * where this project's memory model does not reach — POSIX.1-2024 says as much, and neither
 * glibc nor Darwin locks the two against each other. It is categorically unlike the `log`
 * cell, which is this runtime's own state and could be made atomic one day: no amount of work
 * HERE can make these safe, because the data structure belongs to the C library.
 *
 * The rule is therefore about WHEN and not about how: set the environment at startup, before
 * any coroutine is spawned. This runtime already runs several OS worker threads (sched.c), so
 * two coroutines are two real threads often enough that "it worked on my machine" means
 * nothing. See docs/runtime/stdlib.md for the same sentence aimed at a caller.
 */

/* zrt_set_env sets environment variable key to value, replacing any current one.
 *
 * IT RAISES RATHER THAN FAILING QUIETLY. setenv(3) refuses a name that is empty or contains
 * `=` (EINVAL), and can run out of memory (ENOMEM); in every one of those cases the caller
 * believes it wrote a variable that is not there, which is the class of defect this tree
 * spends its gates on. ValueError is the kind: the argument is what was wrong. */
void zrt_set_env(const char *key, const char *value) {
	if (setenv(key, value, 1) != 0) {
		zrt_abort_kind(ZRT_ERR_VALUE, "cannot set environment variable");
	}
}

/* zrt_del_env removes environment variable key and answers WHETHER IT WAS THERE — the one
 * thing a caller cannot find out for itself, because zrt_has_env followed by this is two
 * queries with a window between them. unsetenv(3) reports success either way, so this reads
 * before it removes and hands back what it saw.
 *
 * IT IS TOTAL, unlike its sibling above. unsetenv refuses the same names setenv does, and a
 * name that cannot exist WAS NOT SET — `false` is the true answer rather than an absence of
 * one, so there is nothing here to raise about. */
bool zrt_del_env(const char *key) {
	bool had = getenv(key) != NULL;
	unsetenv(key);
	return had;
}

/* zrt_isatty answers whether fd is a terminal — the one question a program has to ask
 * before it decides to colour its output, and the one the stdlib could not ask at all.
 *
 * IT IS ABOUT THE DEVICE AND NOTHING ELSE. A caller uses it to choose a RENDERING (colour
 * or no colour), never a FORMAT: a program whose output changes shape when it is piped is
 * a program whose logs cannot be read the same way twice. isatty(3) is POSIX.1-2001 and
 * <unistd.h> is already included above; a bad fd answers false, which is the right answer
 * here — a descriptor that is not open is not a terminal. */
bool zrt_isatty(int64_t fd) {
	return isatty((int)fd) == 1;
}

/* zrt_exit terminates the process with the given status code; it does not return. */
void zrt_exit(int64_t code) {
	exit((int)code);
}

/*
 * Filesystem-write leaves the stdlib `io.write_file` and `fs` modules lower onto. Thin
 * wrappers; the open/write/close orchestration of io.write_file is pure Zerg.
 */

/* zrt_open_write opens path for writing, creating or truncating it (mode 0644), and
 * returns its fd — aborting IOError when it cannot be opened. */
int64_t zrt_open_write(const char *path) {
	int fd = open(path, O_WRONLY | O_CREAT | O_TRUNC, 0644);
	if (fd < 0) {
		zrt_abort_kind(ZRT_ERR_IO, "cannot open file for writing");
	}
	return (int64_t)fd;
}

/* zrt_write_bytes writes all of a list[byte] to fd, aborting IOError on failure. It only
 * READS the list (the caller keeps ownership and drops it as usual). */
void zrt_write_bytes(int64_t fd, zrt_list bytes) {
	if (bytes.len > 0 && zrt_write((int)fd, bytes.data, bytes.len) < 0) {
		zrt_abort_kind(ZRT_ERR_IO, "write failed");
	}
}

/* zrt_exists reports whether a file or directory exists at path. */
bool zrt_exists(const char *path) {
	return access(path, F_OK) == 0;
}

/* zrt_path_kind answers WHAT a path is: 0 missing, 1 file, 2 directory, 3 symlink.
 *
 * LSTAT, NOT STAT, and that is the whole reason this exists. A walk has to ask "is this a
 * link" BEFORE it descends, and `stat` answers about the target — so a link pointing at an
 * ancestor reads as an ordinary directory and the walk steps into a cycle it cannot see.
 * `zerg test` did exactly that: it re-found the same test under
 * inner/up/inner/up/inner/… and never stopped.
 *
 * A missing path is an ANSWER, not an abort, for the reason zrt_listdir's empty list is
 * one: the caller is probing. */
int64_t zrt_path_kind(const char *path) {
	struct stat st;
	if (lstat(path, &st) != 0) {
		return 0;
	}
	if (S_ISLNK(st.st_mode)) {
		return 3;
	}
	if (S_ISDIR(st.st_mode)) {
		return 2;
	}
	return 1;
}

/* zrt_real_path answers the ABSOLUTE, CANONICAL path of an existing file or directory — no
 * `.` or `..`, no doubled slash, every symbolic link followed — or "" when there is none.
 *
 * It is how a caller asks whether two spellings are THE SAME DIRECTORY. `stdlib`, `./stdlib`,
 * `../proj/stdlib` and `/tmp/proj/stdlib` are one directory or several depending on where the
 * process stands and what the links say, and none of that is in the strings. A suffix test on
 * them made a project's own `stdlib/` the standard library's.
 *
 * A missing path is an ANSWER, not an abort, for the reason zrt_path_kind's 0 is one: the
 * caller is probing, and a directory that is not there is not the one it asked about. */
const char *zrt_real_path(const char *path) {
	char *real = realpath(path, NULL);
	if (real == NULL) {
		return sys_str_cell("");
	}
	const char *out = sys_str_cell(real);
	free(real);
	return out;
}

/* sys_name_cmp orders two entries of a list[str] by strcmp, for qsort. */
static int sys_name_cmp(const void *a, const void *b) {
	return strcmp(*(const char *const *)a, *(const char *const *)b);
}

/* zrt_listdir returns the entry NAMES directly under path (no "." or "..", no recursion,
 * not path-prefixed) as a list[str], or an empty list when path is not a readable
 * directory — a missing directory is an answer here, not an abort, since the caller is
 * probing a search path. The names are sorted, because a compiler that reads a directory
 * must not let the filesystem's order decide its output: the emitted C has to be
 * reproducible for the self-host fixpoint to mean anything.
 *
 * THE SORT IS ONE PASS AFTER THE READ. It used to insert each name into its place as readdir
 * answered it, on the reading that a directory read is small — a module's files. A tool also
 * lists directories it did not make (the language server reads the one above a buffer, which
 * may be $TMPDIR), and insertion over readdir's order is quadratic: forty thousand entries
 * took seconds (#361). strcmp is still the order, so nothing that reads the answer moves. */
zrt_list zrt_listdir(const char *path) {
	zrt_list l;
	zrt_list_init(&l, sizeof(const char *), &zrt_str_elem_vt);
	DIR *d = opendir(path);
	if (d == NULL) {
		return l;
	}
	struct dirent *e;
	while ((e = readdir(d)) != NULL) {
		if (strcmp(e->d_name, ".") == 0 || strcmp(e->d_name, "..") == 0) {
			continue;
		}
		size_t      n = strlen(e->d_name);
		char       *p = (char *)zrt_ref_payload(zrt_ref_alloc(n + 1, NULL));
		memcpy(p, e->d_name, n + 1);
		const char *s = p; /* rc=1, owned by the list */
		zrt_list_push(&l, &s);
	}
	closedir(d);
	size_t n = zrt_list_len(&l);
	if (n > 1) {
		qsort(zrt_list_at(&l, 0), n, sizeof(const char *), sys_name_cmp);
	}
	return l;
}

/* zrt_mkdir creates a directory, including any missing parents, and says nothing when it
 * already exists — the `mkdir -p` shape, because every caller wants "make sure this path
 * is there" rather than "create exactly this one". It returns true when the directory
 * exists afterwards, so a caller that cannot write its cache can carry on without one
 * instead of dying over a convenience. */
bool zrt_mkdir(const char *path) {
	char   buf[1024];
	size_t n = strlen(path);
	if (n == 0 || n >= sizeof(buf)) {
		return false;
	}
	memcpy(buf, path, n + 1);
	for (size_t i = 1; i <= n; i++) {
		if (buf[i] != '/' && buf[i] != '\0') {
			continue;
		}
		char saved = buf[i];
		buf[i]     = '\0';
		if (mkdir(buf, 0755) != 0 && errno != EEXIST) {
			return false;
		}
		buf[i] = saved;
	}
	return true;
}

/* zrt_remove deletes the file at path, aborting IOError on failure — e.g. it is missing,
 * or it is a directory (unlink removes files only, never a directory). */
void zrt_remove(const char *path) {
	if (unlink(path) != 0) {
		zrt_abort_kind(ZRT_ERR_IO, "cannot remove file");
	}
}

/* zrt_exec runs argv[0] with arguments argv (PATH-searched), waits for the child, and
 * returns its exit status — 128+signal if it died on a signal, 127 if exec failed, -1 if
 * it could not fork. The process-spawn floor the stdlib `os.run` and command literals
 * lower onto, over the POSIX fork / exec / wait syscalls only (zero third-party
 * dependency). argv holds `const char *` elements; the child image is a shallow view of
 * them, valid until exec replaces the address space. */
int64_t zrt_exec(zrt_list argv) {
	int64_t pid = zrt_proc_spawn(argv);
	if (pid < 0) {
		return -1;
	}
	return zrt_proc_wait(pid);
}

/* zrt_proc_spawn starts argv[0] with arguments argv (PATH-searched) and returns immediately
 * with the child's pid, or -1. It is the half of exec that lets a caller have SEVERAL
 * children running at once — a build compiling its units in parallel is the reason it
 * exists — and it pairs with zrt_wait, which collects one. */
/* proc_close_pair closes both ends of a pipe that was opened, and is a no-op on one that was
 * not — the unwinding above has three of them to give back and only some may exist. */
static void proc_close_pair(int fd[2]) {
	if (fd[0] >= 0) {
		close(fd[0]);
	}
	if (fd[1] >= 0) {
		close(fd[1]);
	}
}

int64_t zrt_proc_spawn(zrt_list argv) {
	size_t n  = zrt_list_len(&argv);
	char **av = (char **)malloc((n + 1) * sizeof(char *));
	if (av == NULL) {
		return -1;
	}
	for (size_t i = 0; i < n; i++) {
		av[i] = *(char **)zrt_list_at_ref(&argv, i);
	}
	av[n] = NULL;
	pid_t pid = fork();
	if (pid < 0) {
		free(av);
		return -1;
	}
	if (pid == 0) {
		execvp(av[0], av);
		_exit(127); /* exec failed */
	}
	free(av);
	return (int64_t)pid;
}

/* zrt_proc_open3 starts argv[0] with its three standard streams on PIPES and answers
 * `[pid, stdin, stdout, stderr]` — the child's write end of its input, and the read ends of
 * its output and its errors, from the PARENT'S side.
 *
 * A LIST OF FOUR AND NOT A STRUCT, because that is what crosses the intrinsic boundary
 * without a new C type on either side of it: the compiler already lowers `list[int]`, and a
 * handle whose shape is a struct would need one spelling in the runtime and another in the
 * stdlib that declares it.
 *
 * EVERY UNUSED END IS CLOSED IN BOTH PROCESSES, which is what makes end-of-input mean
 * anything: a reader whose write end is still open in its own process waits forever for a
 * writer that is itself. That is the classic pipe deadlock and it is silent — the program
 * simply stops — so it is worth the six explicit closes below.
 *
 * On any failure everything opened so far is closed and the list comes back holding a
 * negative pid, which is what the stdlib reports as an IOError. */
zrt_list zrt_proc_open3(zrt_list argv) {
	zrt_list out;
	zrt_list_init(&out, sizeof(int64_t), NULL);

	int in_p[2] = {-1, -1}, out_p[2] = {-1, -1}, err_p[2] = {-1, -1};
	int64_t fail = -1;
	if (pipe(in_p) < 0 || pipe(out_p) < 0 || pipe(err_p) < 0) {
		proc_close_pair(in_p);
		proc_close_pair(out_p);
		proc_close_pair(err_p);
		zrt_list_push(&out, &fail);
		return out;
	}

	size_t n  = zrt_list_len(&argv);
	char **av = (char **)malloc((n + 1) * sizeof(char *));
	if (av == NULL) {
		proc_close_pair(in_p);
		proc_close_pair(out_p);
		proc_close_pair(err_p);
		zrt_list_push(&out, &fail);
		return out;
	}
	for (size_t i = 0; i < n; i++) {
		av[i] = *(char **)zrt_list_at_ref(&argv, i);
	}
	av[n] = NULL;

	pid_t pid = fork();
	if (pid < 0) {
		free(av);
		proc_close_pair(in_p);
		proc_close_pair(out_p);
		proc_close_pair(err_p);
		zrt_list_push(&out, &fail);
		return out;
	}
	if (pid == 0) {
		dup2(in_p[0], 0);
		dup2(out_p[1], 1);
		dup2(err_p[1], 2);
		close(in_p[0]);
		close(in_p[1]);
		close(out_p[0]);
		close(out_p[1]);
		close(err_p[0]);
		close(err_p[1]);
		execvp(av[0], av);
		_exit(127); /* exec failed */
	}

	free(av);
	close(in_p[0]);
	close(out_p[1]);
	close(err_p[1]);

	int64_t row[4] = {(int64_t)pid, (int64_t)in_p[1], (int64_t)out_p[0], (int64_t)err_p[0]};
	for (int i = 0; i < 4; i++) {
		zrt_list_push(&out, &row[i]);
	}
	return out;
}

/* zrt_proc_wait blocks until the given child exits and returns its status the way a shell
 * reports one: the exit code, or 128+signal when it was killed. */
int64_t zrt_proc_wait(int64_t pid) {
	int status = 0;
	if (waitpid((pid_t)pid, &status, 0) < 0) {
		return -1;
	}
	if (WIFEXITED(status)) {
		return (int64_t)WEXITSTATUS(status);
	}
	if (WIFSIGNALED(status)) {
		return (int64_t)(128 + WTERMSIG(status));
	}
	return -1;
}

/* --- a child a tool can bound (#196) --------------------------------------------------
 *
 * What `zerg doc --check` and `zerg test` need from a child, and what a `sh` wrapper used to
 * give them: its streams sent to files rather than pipes, a limit on how long it may run, a
 * way to stop it together with everything it started, and a directory no other run shares. */

/* proc_open_out opens the file a child's stream is sent to — created, or emptied — and answers
 * the descriptor, or -1. It is CLOSE-ON-EXEC, so a child another thread forks in the same
 * instant does not inherit it; dup2 onto 1 or 2 clears the flag in the one child meant to. */
static int proc_open_out(const char *path) {
	return open(path, O_WRONLY | O_CREAT | O_TRUNC | O_CLOEXEC, 0644);
}

/* THE STOP SIGNALS a wait passes on to its child: a hangup, an interrupt, a TERM. From the
 * moment zrt_proc_start forks a child until zrt_proc_wait_for has collected it, each is caught
 * into g_proc_stop rather than ending this process where it stands, so the caller is told and
 * can clean up after the child; outside that span they do what they did before. The span
 * opens BEFORE the fork, because a child that signals its parent at once must not find the
 * old action still there. One that was IGNORED when it opened stays ignored — a job a shell
 * started in the background without job control was meant not to see Ctrl-C. The child puts
 * the old actions back before it execs, so it never runs with this process's handler.
 *
 * Spans may overlap, from two coroutines; the handlers go in with the first and come out with
 * the last, under g_proc_sig_mu. */
static const int             g_proc_sigs[3] = {SIGHUP, SIGINT, SIGTERM};
static struct sigaction      g_proc_old[3];
static volatile sig_atomic_t g_proc_stop = 0;
static int                   g_proc_waiters = 0;
static pthread_mutex_t       g_proc_sig_mu  = PTHREAD_MUTEX_INITIALIZER;

static void proc_stop_handler(int sig) {
	g_proc_stop = sig;
}

static void proc_watch_stops(bool on) {
	pthread_mutex_lock(&g_proc_sig_mu);
	if (on && g_proc_waiters++ == 0) {
		g_proc_stop = 0;
		for (int i = 0; i < 3; i++) {
			struct sigaction sa;
			memset(&sa, 0, sizeof(sa));
			sigemptyset(&sa.sa_mask);
			sa.sa_handler = proc_stop_handler;
			(void)sigaction(g_proc_sigs[i], NULL, &g_proc_old[i]);
			if (g_proc_old[i].sa_handler != SIG_IGN) {
				(void)sigaction(g_proc_sigs[i], &sa, NULL);
			}
		}
	} else if (!on && --g_proc_waiters == 0) {
		for (int i = 0; i < 3; i++) {
			(void)sigaction(g_proc_sigs[i], &g_proc_old[i], NULL);
		}
	}
	pthread_mutex_unlock(&g_proc_sig_mu);
}

/* zrt_proc_start starts argv[0] (PATH-searched) and answers its pid, or -1, with no pipe to
 * drain: its input is empty and its output goes to files.
 *
 * `out` is the file its stdout is written to, and "" leaves it this process's own. `err` is
 * the same for stderr, and NAMING THE SAME PATH AS `out` JOINS THE TWO — one descriptor shared
 * by both, so the lines land in the order they were written. A stream is discarded by naming
 * `/dev/null`. No pipe means nothing the child starts can hold one open and keep the caller
 * reading, which is the deadlock a pair of pipes read one after the other has.
 *
 * THE CHILD LEADS A PROCESS GROUP OF ITS OWN, and that is what makes it stoppable as a whole:
 * what it starts joins that group, so one signal to the group reaches all of it — even a
 * process whose parent has already ended. Both sides call setpgid, so the group exists before
 * either the child execs or the parent can signal it. A terminal's Ctrl-C then reaches this
 * process and not the child, which is why zrt_proc_wait_for passes it on — and why a child
 * this starts is one zrt_proc_wait_for collects, which is what closes the span opened here. */
int64_t zrt_proc_start(zrt_list argv, const char *out, const char *err) {
	int in_fd = open("/dev/null", O_RDONLY | O_CLOEXEC);
	if (in_fd < 0) {
		return -1;
	}
	int out_fd = -1, err_fd = -1;
	if (out[0] != '\0' && (out_fd = proc_open_out(out)) < 0) {
		close(in_fd);
		return -1;
	}
	bool joined = err[0] != '\0' && strcmp(err, out) == 0;
	if (err[0] != '\0' && !joined && (err_fd = proc_open_out(err)) < 0) {
		close(in_fd);
		if (out_fd >= 0) {
			close(out_fd);
		}
		return -1;
	}

	size_t n  = zrt_list_len(&argv);
	char **av = (char **)malloc((n + 1) * sizeof(char *));
	pid_t  pid = -1;
	if (av != NULL) {
		for (size_t i = 0; i < n; i++) {
			av[i] = *(char **)zrt_list_at_ref(&argv, i);
		}
		av[n] = NULL;
		/* the stop signals are HELD across the fork: the child puts the old actions back
		 * before it can receive one, and the parent's handler is in place before then */
		sigset_t stops, was;
		sigemptyset(&stops);
		for (int i = 0; i < 3; i++) {
			sigaddset(&stops, g_proc_sigs[i]);
		}
		pthread_sigmask(SIG_BLOCK, &stops, &was);
		proc_watch_stops(true);
		pid = fork();
		if (pid == 0) {
			for (int i = 0; i < 3; i++) {
				(void)sigaction(g_proc_sigs[i], &g_proc_old[i], NULL);
			}
		} else if (pid < 0) {
			proc_watch_stops(false);
		}
		pthread_sigmask(SIG_SETMASK, &was, NULL);
	}
	if (pid == 0) {
		(void)setpgid(0, 0);
		dup2(in_fd, 0);
		if (out_fd >= 0) {
			dup2(out_fd, 1);
		}
		if (joined) {
			dup2(out_fd, 2);
		} else if (err_fd >= 0) {
			dup2(err_fd, 2);
		}
		execvp(av[0], av);
		_exit(127); /* exec failed */
	}
	if (pid > 0) {
		(void)setpgid(pid, pid); /* EACCES once the child has exec'd: it set it itself */
	}
	free(av);
	close(in_fd);
	if (out_fd >= 0) {
		close(out_fd);
	}
	if (err_fd >= 0) {
		close(err_fd);
	}
	return (int64_t)pid;
}

/* zrt_proc_kill sends sig to the child's process group, and to the child itself when it leads
 * none (one zrt_proc_spawn started), and answers whether either was delivered. */
bool zrt_proc_kill(int64_t pid, int64_t sig) {
	if (pid <= 0) {
		return false;
	}
	bool group = kill(-(pid_t)pid, (int)sig) == 0;
	bool self  = kill((pid_t)pid, (int)sig) == 0;
	return group || self;
}

static int64_t proc_mono_ms(void) {
	struct timespec ts;
	clock_gettime(CLOCK_MONOTONIC, &ts);
	return (int64_t)ts.tv_sec * 1000 + (int64_t)(ts.tv_nsec / 1000000);
}

/* proc_status reads a waitpid status the way a shell reports one. */
static int64_t proc_status(int status) {
	if (WIFEXITED(status)) {
		return (int64_t)WEXITSTATUS(status);
	}
	if (WIFSIGNALED(status)) {
		return (int64_t)(128 + WTERMSIG(status));
	}
	return -1;
}

/* proc_end_group kills a child's whole group, in PROC_KILL_ROUNDS rounds a couple of
 * milliseconds apart, while the child is still unreaped (zrt_proc_wait_for says why). */
#define PROC_KILL_ROUNDS 5
static void proc_end_group(int64_t pid) {
	for (int i = 0; i < PROC_KILL_ROUNDS; i++) {
		(void)zrt_proc_kill(pid, SIGKILL);
		struct timespec ts = {0, 2000000L};
		(void)nanosleep(&ts, NULL);
	}
}

/* zrt_proc_wait_for waits for a child for at most `ms` milliseconds (a negative `ms` is no
 * limit) and answers its status as zrt_proc_wait does — or ZRT_PROC_LATE when the limit
 * passed, or ZRT_PROC_STOPPED when this process was sent a hangup, an interrupt or a TERM
 * meanwhile. In both of those the child's whole process group is KILLED and the child reaped
 * before it answers, so nothing the child started is left running on the caller's behalf.
 *
 * THE GROUP IS KILLED BEFORE THE CHILD IS REAPED, never after: until it is reaped its pid
 * cannot be handed to another process, so the signal cannot reach a stranger — the window a
 * shell's `kill` of a pid it had already waited for left open.
 *
 * AND IT IS KILLED MORE THAN ONCE (proc_end_group). A member in the middle of fork when the
 * group is signalled can hand the kernel a child that missed the signal — macOS was measured
 * leaving a shell's `sleep` running one run in a few — and that child is in the group too, so
 * a second signal a moment later reaches it.
 *
 * IT POLLS, starting at a millisecond and backing off to 25, because POSIX has no wait with a
 * timeout on a child; a signal cuts the sleep short. */
int64_t zrt_proc_wait_for(int64_t pid, int64_t ms) {
	int64_t start = proc_mono_ms();
	long    nap   = 1000000L;
	int64_t res   = -1;
	for (;;) {
		int   status = 0;
		pid_t r      = waitpid((pid_t)pid, &status, WNOHANG);
		if (r == (pid_t)pid) {
			res = proc_status(status);
			break;
		}
		if (r < 0 && errno != EINTR) {
			break;
		}
		bool stop = g_proc_stop != 0;
		if (stop || (ms >= 0 && proc_mono_ms() - start >= ms)) {
			proc_end_group(pid);
			while (waitpid((pid_t)pid, &status, 0) < 0 && errno == EINTR) {
			}
			res = stop ? ZRT_PROC_STOPPED : ZRT_PROC_LATE;
			break;
		}
		struct timespec ts = {0, nap};
		(void)nanosleep(&ts, NULL);
		if (nap < 25000000L) {
			nap *= 2;
		}
	}
	proc_watch_stops(false);
	return res;
}

/* zrt_mkdtemp makes a directory no other run shares and answers its path, or "" when it cannot.
 * The name is `prefix` and six characters mkdtemp(3) picks, and the directory is CREATED by
 * the same call that picks them — mode 0700, failing on a name that exists — so two runs at
 * once, or two hosts on one shared file system, cannot both be handed it. */
const char *zrt_mkdtemp(const char *prefix) {
	size_t n   = strlen(prefix);
	char  *tpl = (char *)malloc(n + 7);
	if (tpl == NULL) {
		return sys_str_cell("");
	}
	memcpy(tpl, prefix, n);
	memcpy(tpl + n, "XXXXXX", 7);
	const char *out = sys_str_cell(mkdtemp(tpl) != NULL ? tpl : "");
	free(tpl);
	return out;
}

/* zrt_remove_dir removes an EMPTY directory and answers whether it did — rmdir(2), the half of
 * a tree's removal zrt_remove cannot do; what is in it is the caller's to remove first. */
bool zrt_remove_dir(const char *path) {
	return rmdir(path) == 0;
}

/* --- TCP (the `net` module's floor) ----------------------------------------------
 *
 * Every leaf answers a failure as a negative code and never aborts: `net` turns the code into
 * an IOError value, so a refused connection is something a program reads and carries on from.
 *
 * ONE LOCK, g_tcp_mu, holds a cell still while it is used. An operation reads the descriptor
 * out of the cell and makes its (non-blocking) call under it, and release writes -1 and closes
 * under it, so an operation never reaches a descriptor number the OS has already handed to
 * someone else. It is never held across a wait. */

static bool (*g_io_wait)(int64_t *cell, int fd, int events);
static void (*g_io_release)(int64_t *cell);

void zrt_io_install(bool (*wait)(int64_t *cell, int fd, int events), void (*release)(int64_t *cell)) {
	g_io_wait = wait;
	g_io_release = release;
}

/* the status zrt_tcp_read leaves for zrt_tcp_status. Per thread, which is per coroutine for
 * the span it is read in: the read returns and the status is asked for with no park between. */
static ZRT_THREAD_LOCAL int64_t t_tcp_status;

int64_t zrt_tcp_status(void) {
	return t_tcp_status;
}

const char *zrt_tcp_reason(int64_t code) {
	switch (code) {
	case ZRT_TCP_BADADDR:
		return sys_str_cell("not a numeric IPv4 address");
	case ZRT_TCP_BADPORT:
		return sys_str_cell("port out of range 0..65535");
	case ZRT_TCP_RELEASED:
		return sys_str_cell("the socket was released");
	case ZRT_TCP_UNSUPPORTED:
		return sys_str_cell("TCP is not supported on this platform");
	default:
		break;
	}
	/* strerror's buffer is shared, and two workers may fail at once: the common answers are
	 * spelled here, and the rest carry their number. */
	switch (-code) {
	case ECONNREFUSED:
		return sys_str_cell("connection refused");
	case ECONNRESET:
		return sys_str_cell("connection reset by peer");
	case ECONNABORTED:
		return sys_str_cell("connection aborted");
	case EPIPE:
		return sys_str_cell("broken pipe");
	case ETIMEDOUT:
		return sys_str_cell("connection timed out");
	case ENETUNREACH:
		return sys_str_cell("network is unreachable");
	case EHOSTUNREACH:
		return sys_str_cell("host is unreachable");
	case EADDRINUSE:
		return sys_str_cell("address already in use");
	case EADDRNOTAVAIL:
		return sys_str_cell("address not available");
	case EACCES:
		return sys_str_cell("permission denied");
	case EMFILE:
	case ENFILE:
		return sys_str_cell("too many open files");
	default:
		break;
	}
	char buf[48];
	snprintf(buf, sizeof(buf), "system error %lld", (long long)-code);
	return sys_str_cell(buf);
}

#if defined(_WIN32)

int64_t zrt_tcp_dial(const char *host, int64_t port) {
	(void)host;
	(void)port;
	return ZRT_TCP_UNSUPPORTED;
}

int64_t zrt_tcp_listen(const char *host, int64_t port) {
	(void)host;
	(void)port;
	return ZRT_TCP_UNSUPPORTED;
}

int64_t zrt_tcp_accept(int64_t *cell) {
	(void)cell;
	return ZRT_TCP_UNSUPPORTED;
}

int64_t zrt_tcp_port(int64_t *cell) {
	(void)cell;
	return ZRT_TCP_UNSUPPORTED;
}

zrt_list zrt_tcp_read(int64_t *cell, uint64_t n) {
	(void)cell;
	(void)n;
	zrt_list out;
	zrt_list_init(&out, sizeof(uint8_t), NULL);
	t_tcp_status = ZRT_TCP_UNSUPPORTED;
	return out;
}

int64_t zrt_tcp_write(int64_t *cell, zrt_list bytes) {
	(void)cell;
	(void)bytes;
	return ZRT_TCP_UNSUPPORTED;
}

void zrt_tcp_release(int64_t *cell) {
	*cell = -1;
}

void *zrt_tcp_box(int64_t fd) {
	void *box = zrt_ref_alloc(sizeof(int64_t), NULL);
	*(int64_t *)zrt_ref_payload(box) = fd;
	return box;
}

#else

static pthread_mutex_t g_tcp_mu = PTHREAD_MUTEX_INITIALIZER;

/* tcp_wait waits until fd is ready for events: a park when a coroutine is running, poll(2)
 * otherwise. It answers nothing — the caller re-tries its call and reads what happened. */
static void tcp_wait(int64_t *cell, int fd, int events) {
	if (g_io_wait != NULL && g_io_wait(cell, fd, events)) {
		return;
	}
	struct pollfd p = {fd, (short)events, 0};
	while (poll(&p, 1, -1) < 0 && errno == EINTR) {
	}
}

/* tcp_socket_setup makes fd non-blocking, closed across exec, and silent on a write to a closed
 * peer (SO_NOSIGPIPE where it exists; MSG_NOSIGNAL on each send elsewhere). */
static int64_t tcp_socket_setup(int fd) {
	int flags = fcntl(fd, F_GETFL, 0);
	if (flags < 0 || fcntl(fd, F_SETFL, flags | O_NONBLOCK) < 0 || fcntl(fd, F_SETFD, FD_CLOEXEC) < 0) {
		return -errno;
	}
#ifdef SO_NOSIGPIPE
	int on = 1;
	if (setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, sizeof(on)) < 0) {
		return -errno;
	}
#endif
	return 0;
}

static int64_t tcp_socket(void) {
	int fd = socket(AF_INET, SOCK_STREAM, 0);
	if (fd < 0) {
		return -errno;
	}
	int64_t rc = tcp_socket_setup(fd);
	if (rc < 0) {
		close(fd);
		return rc;
	}
	return fd;
}

static int64_t tcp_address(const char *host, int64_t port, struct sockaddr_in *addr) {
	memset(addr, 0, sizeof(*addr));
	addr->sin_family = AF_INET;
	if (inet_pton(AF_INET, host, &addr->sin_addr) != 1) {
		return ZRT_TCP_BADADDR;
	}
	if (port < 0 || port > 65535) {
		return ZRT_TCP_BADPORT;
	}
	addr->sin_port = htons((uint16_t)port);
	return 0;
}

int64_t zrt_tcp_dial(const char *host, int64_t port) {
	struct sockaddr_in addr;
	int64_t rc = tcp_address(host, port, &addr);
	if (rc < 0) {
		return rc;
	}
	int64_t s = tcp_socket();
	if (s < 0) {
		return s;
	}
	int fd = (int)s;
	if (connect(fd, (struct sockaddr *)&addr, sizeof(addr)) == 0) {
		return fd;
	}
	if (errno != EINPROGRESS && errno != EINTR) {
		int64_t e = -errno;
		close(fd);
		return e;
	}
	/* The connect finishes in the background; writable is its end, and SO_ERROR says how it
	 * ended. No other holder can reach this fd yet, so no cell guards it. */
	for (;;) {
		struct pollfd p = {fd, POLLOUT, 0};
		int n = poll(&p, 1, 0);
		if (n < 0 && errno != EINTR) {
			int64_t e = -errno;
			close(fd);
			return e;
		}
		if (n > 0) {
			int err = 0;
			socklen_t size = sizeof(err);
			if (getsockopt(fd, SOL_SOCKET, SO_ERROR, &err, &size) < 0) {
				err = errno;
			}
			if (err != 0) {
				close(fd);
				return -(int64_t)err;
			}
			return fd;
		}
		tcp_wait(NULL, fd, POLLOUT);
	}
}

int64_t zrt_tcp_listen(const char *host, int64_t port) {
	struct sockaddr_in addr;
	int64_t rc = tcp_address(host, port, &addr);
	if (rc < 0) {
		return rc;
	}
	int64_t s = tcp_socket();
	if (s < 0) {
		return s;
	}
	int fd = (int)s;
	int on = 1;
	if (setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &on, sizeof(on)) < 0 ||
	    bind(fd, (struct sockaddr *)&addr, sizeof(addr)) < 0 || listen(fd, SOMAXCONN) < 0) {
		int64_t e = -errno;
		close(fd);
		return e;
	}
	return fd;
}

int64_t zrt_tcp_accept(int64_t *cell) {
	for (;;) {
		pthread_mutex_lock(&g_tcp_mu);
		int fd = (int)*cell;
		if (fd < 0) {
			pthread_mutex_unlock(&g_tcp_mu);
			return ZRT_TCP_RELEASED;
		}
		int got = accept(fd, NULL, NULL);
		int err = errno;
		pthread_mutex_unlock(&g_tcp_mu);
		if (got >= 0) {
			int64_t rc = tcp_socket_setup(got);
			if (rc < 0) {
				close(got);
				return rc;
			}
			return got;
		}
		if (err == EAGAIN || err == EWOULDBLOCK) {
			tcp_wait(cell, fd, POLLIN);
			continue;
		}
		/* a connection the peer gave up on before it was taken is not the listener's failure */
		if (err != EINTR && err != ECONNABORTED) {
			return -(int64_t)err;
		}
	}
}

int64_t zrt_tcp_port(int64_t *cell) {
	pthread_mutex_lock(&g_tcp_mu);
	int fd = (int)*cell;
	int64_t rc = ZRT_TCP_RELEASED;
	if (fd >= 0) {
		struct sockaddr_in addr;
		socklen_t size = sizeof(addr);
		rc = getsockname(fd, (struct sockaddr *)&addr, &size) < 0 ? -errno : (int64_t)ntohs(addr.sin_port);
	}
	pthread_mutex_unlock(&g_tcp_mu);
	return rc;
}

zrt_list zrt_tcp_read(int64_t *cell, uint64_t n) {
	zrt_list out;
	zrt_list_init(&out, sizeof(uint8_t), NULL);
	uint8_t buf[4096];
	size_t cap = n < sizeof(buf) ? (size_t)n : sizeof(buf);
	for (;;) {
		pthread_mutex_lock(&g_tcp_mu);
		int fd = (int)*cell;
		if (fd < 0) {
			pthread_mutex_unlock(&g_tcp_mu);
			t_tcp_status = ZRT_TCP_RELEASED;
			return out;
		}
		ssize_t got = cap == 0 ? 0 : recv(fd, buf, cap, 0);
		int err = errno;
		pthread_mutex_unlock(&g_tcp_mu);
		if (got >= 0) {
			zrt_list_append_raw(&out, buf, (size_t)got);
			t_tcp_status = 0;
			return out;
		}
		if (err == EAGAIN || err == EWOULDBLOCK) {
			tcp_wait(cell, fd, POLLIN);
		} else if (err != EINTR) {
			t_tcp_status = -(int64_t)err;
			return out;
		}
	}
}

/* zrt_tcp_write sends every byte, waiting as often as the socket's buffer fills, and answers
 * the count sent — or the code of the failure that stopped it. */
int64_t zrt_tcp_write(int64_t *cell, zrt_list bytes) {
	int flags = 0;
#ifdef MSG_NOSIGNAL
	flags = MSG_NOSIGNAL;
#endif
	size_t sent = 0;
	while (sent < bytes.len) {
		pthread_mutex_lock(&g_tcp_mu);
		int fd = (int)*cell;
		if (fd < 0) {
			pthread_mutex_unlock(&g_tcp_mu);
			return ZRT_TCP_RELEASED;
		}
		ssize_t n = send(fd, bytes.data + sent, bytes.len - sent, flags);
		int err = errno;
		pthread_mutex_unlock(&g_tcp_mu);
		if (n >= 0) {
			sent += (size_t)n;
		} else if (err == EAGAIN || err == EWOULDBLOCK) {
			tcp_wait(cell, fd, POLLOUT);
		} else if (err != EINTR) {
			return -(int64_t)err;
		}
	}
	return (int64_t)sent;
}

/* zrt_tcp_release closes the socket once: a second call, or the drop after an explicit one,
 * finds -1. Under the scheduler the close goes through it, which wakes a coroutine parked on
 * the fd and never closes one a poll(2) is watching. Never retried: an interrupted close may
 * already have handed the number back to the OS. */
void zrt_tcp_release(int64_t *cell) {
	pthread_mutex_lock(&g_tcp_mu);
	if (g_io_release != NULL) {
		g_io_release(cell);
	} else if (*cell >= 0) {
		int fd = (int)*cell;
		*cell = -1;
		close(fd);
	}
	pthread_mutex_unlock(&g_tcp_mu);
}

static void tcp_drop(void *payload) {
	zrt_tcp_release((int64_t *)payload);
}

void *zrt_tcp_box(int64_t fd) {
	void *box = zrt_ref_alloc(sizeof(int64_t), tcp_drop);
	*(int64_t *)zrt_ref_payload(box) = fd;
	return box;
}

#endif

/* --- files (the `io` module's File floor) ------------------------------------------
 *
 * A File is a descriptor in a `Ref[int]` cell, as a socket is, and every leaf answers a failure
 * as a negative code (`-errno`, or ZRT_FILE_RELEASED) for `io` to hand back as an IOError.
 *
 * THE DESCRIPTOR IS NEVER MADE NON-BLOCKING. A file's descriptor may be one the program shares
 * with its parent — the standard streams always are — and O_NONBLOCK is a flag on the open file
 * description, so setting it here would change the shell's own terminal under it. A wait is
 * found the other way round: poll(2) with no timeout asks whether the call would block, and only
 * a `no` parks the coroutine on the netpoller. A regular file is always ready, so a read of one
 * never parks; a pipe or a terminal with nothing in it does. A descriptor poll(2) cannot watch
 * (a terminal on macOS answers POLLNVAL) is handed straight to the call, which blocks its worker.
 *
 * g_file_mu holds a cell still while its descriptor is read out of it and while release writes
 * the -1, so a release is seen whole. The call itself runs outside it: a read of a terminal may
 * wait for a person, and nothing else may wait for that. */

#if defined(_WIN32)
#define POLLIN 0x1 /* file_wait's events, which nothing polls here */
#define POLLOUT 0x4
#endif

static pthread_mutex_t g_file_mu = PTHREAD_MUTEX_INITIALIZER;

static ZRT_THREAD_LOCAL int64_t t_file_status;

int64_t zrt_file_status(void) {
	return t_file_status;
}

/* file_fd is the descriptor a cell holds now, or -1 once it was released. */
static int file_fd(int64_t *cell) {
	pthread_mutex_lock(&g_file_mu);
	int fd = (int)*cell;
	pthread_mutex_unlock(&g_file_mu);
	return fd;
}

/* file_wait parks the coroutine until fd is ready for events, answering true when it did (the
 * caller then reads its cell again: a park ends on a release too). It answers false when the
 * call should be made now: the fd is ready, poll(2) cannot watch it, or nothing can park. */
static bool file_wait(int64_t *cell, int fd, short events) {
#if !defined(_WIN32)
	struct pollfd p = {fd, events, 0};
	int rc = poll(&p, 1, 0);
	if (rc == 0 && g_io_wait != NULL) {
		return g_io_wait(cell, fd, events);
	}
#else
	(void)cell;
	(void)fd;
	(void)events;
#endif
	return false;
}

int64_t zrt_file_open(const char *path, int64_t mode) {
	int flags = mode == 0 ? O_RDONLY : (O_WRONLY | O_CREAT | O_TRUNC);
#ifdef O_CLOEXEC
	flags |= O_CLOEXEC;
#endif
	for (;;) {
		int fd = open(path, flags, 0644);
		if (fd >= 0) {
			return fd;
		}
		if (errno != EINTR) {
			return -(int64_t)errno;
		}
	}
}

zrt_list zrt_file_read(int64_t *cell, uint64_t n) {
	zrt_list out;
	zrt_list_init(&out, sizeof(uint8_t), NULL);
	uint8_t buf[4096];
	size_t cap = n < sizeof(buf) ? (size_t)n : sizeof(buf);
	for (;;) {
		int fd = file_fd(cell);
		if (fd < 0) {
			t_file_status = ZRT_FILE_RELEASED;
			return out;
		}
		if (cap == 0) {
			t_file_status = 0;
			return out;
		}
		if (file_wait(cell, fd, POLLIN)) {
			continue;
		}
		ssize_t got = read(fd, buf, cap);
		int err = errno;
		if (got >= 0) {
			zrt_list_append_raw(&out, buf, (size_t)got);
			t_file_status = 0;
			return out;
		}
		if (err == EAGAIN || err == EWOULDBLOCK) {
			/* a descriptor some other program made non-blocking: wait on it the long way */
#if !defined(_WIN32)
			if (g_io_wait == NULL || !g_io_wait(cell, fd, POLLIN)) {
				struct pollfd p = {fd, POLLIN, 0};
				while (poll(&p, 1, -1) < 0 && errno == EINTR) {
				}
			}
#endif
		} else if (err != EINTR) {
			t_file_status = -(int64_t)err;
			return out;
		}
	}
}

/* file_chunk is how much of `left` one write(2) is handed. A pipe takes a write of at most
 * PIPE_BUF whole once poll(2) says it is writable; a larger one may block half done, so a
 * descriptor that is not a regular file is written in PIPE_BUF pieces. */
static size_t file_chunk(int fd, size_t left) {
#if !defined(_WIN32)
	struct stat st;
	if (left > PIPE_BUF && (fstat(fd, &st) != 0 || !S_ISREG(st.st_mode))) {
		return PIPE_BUF;
	}
#else
	(void)fd;
#endif
	return left;
}

int64_t zrt_file_write(int64_t *cell, zrt_list bytes) {
	size_t sent = 0;
	while (sent < bytes.len) {
		int fd = file_fd(cell);
		if (fd < 0) {
			return ZRT_FILE_RELEASED;
		}
		if (file_wait(cell, fd, POLLOUT)) {
			continue;
		}
		ssize_t n = write(fd, bytes.data + sent, file_chunk(fd, bytes.len - sent));
		int err = errno;
		if (n >= 0) {
			sent += (size_t)n;
		} else if (err == EAGAIN || err == EWOULDBLOCK) {
#if !defined(_WIN32)
			if (g_io_wait == NULL || !g_io_wait(cell, fd, POLLOUT)) {
				struct pollfd p = {fd, POLLOUT, 0};
				while (poll(&p, 1, -1) < 0 && errno == EINTR) {
				}
			}
#endif
		} else if (err != EINTR) {
			return -(int64_t)err;
		}
	}
	return (int64_t)sent;
}

/* zrt_file_release closes the file once, as zrt_tcp_release closes a socket: through the
 * scheduler when it runs, so a coroutine parked on the descriptor wakes to read the -1. */
void zrt_file_release(int64_t *cell) {
	pthread_mutex_lock(&g_file_mu);
	if (g_io_release != NULL) {
		g_io_release(cell);
	} else if (*cell >= 0) {
		int fd = (int)*cell;
		*cell = -1;
		close(fd);
	}
	pthread_mutex_unlock(&g_file_mu);
}

static void file_drop(void *payload) {
	zrt_file_release((int64_t *)payload);
}

void *zrt_file_box(int64_t fd) {
	void *box = zrt_ref_alloc(sizeof(int64_t), file_drop);
	*(int64_t *)zrt_ref_payload(box) = fd;
	return box;
}

/* zrt_file_reason is the sentence for a file leaf's code. */
const char *zrt_file_reason(int64_t code) {
	if (code == ZRT_FILE_RELEASED) {
		return sys_str_cell("the file was released");
	}
	switch (-code) {
	case ENOENT:
		return sys_str_cell("no such file or directory");
	case EACCES:
	case EPERM:
		return sys_str_cell("permission denied");
	case EISDIR:
		return sys_str_cell("is a directory");
	case ENOTDIR:
		return sys_str_cell("not a directory");
	case EEXIST:
		return sys_str_cell("file exists");
	case EBADF:
		return sys_str_cell("the file is not open for this");
	case ENOSPC:
		return sys_str_cell("no space left on device");
	case EPIPE:
		return sys_str_cell("broken pipe");
	case EMFILE:
	case ENFILE:
		return sys_str_cell("too many open files");
	default:
		break;
	}
	char buf[48];
	snprintf(buf, sizeof(buf), "system error %lld", (long long)-code);
	return sys_str_cell(buf);
}
