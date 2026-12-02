/*
 * sched.c - the Zerg runtime's M:N cooperative coroutine scheduler and `spawn`.
 *
 * Linked only when a program's Manifest reports Concurrency. M worker OS threads run
 * N stackful coroutines off ONE shared FIFO run queue, with the context switch hidden
 * behind the zrt_ctx shim (ctx_arm64.S / ctx_x86_64.S / ctx_ucontext.c) and the
 * threads behind the zrt_thread shim (thread_pthread.c / thread_win32.c /
 * thread_none.c). `main` runs as the first coroutine, and its end is the PROGRAM's end:
 * the moment main's coroutine finishes the scheduler stops handing out work, every
 * worker stands down, and the process exits with main's outcome.
 *
 * That lifetime is the language's (docs/code/coroutine.md, Termination & deadlock) and
 * it is why `spawn` is fire-and-forget in the strong sense: an unfinished coroutine is
 * ABANDONED where it stands rather than drained. Abandoning it means its stack is left
 * mapped — a worker may still be standing on that stack as the program winds down, and
 * unmapping it to tidy up would be a use-after-free for the sake of a page the exiting
 * process is about to give back anyway. The OS reclaims it.
 *
 * Cooperative, not preemptive: a coroutine yields at a channel operation or an
 * explicit zrt_yield, and a worker cannot take it away between those points. What M:N
 * adds is that two coroutines which are both runnable can occupy two CPUs at once.
 *
 * A coroutine MIGRATES: it is pulled off the shared queue by whichever worker is free,
 * so it may resume on a different thread than it parked on. That is why every piece of
 * "who is running here" state below is thread-local, and why zrt_tls_load/save must
 * bracket the swap rather than sit anywhere outside it — the bundle belongs to the
 * coroutine, not to the worker.
 *
 * With one worker (thread_none.c, or a single-CPU host) this is exactly the old N:1
 * scheduler: the same queue, the same order, the same output. Only the number of
 * threads draining the queue changes.
 *
 * TIME is the one thing a cooperative scheduler cannot leave to the coroutines: a
 * coroutine that waits for a deadline is neither runnable nor waiting on a counterparty,
 * so the scheduler holds those itself (zrt_sleep_ns and the timer queue below). Two
 * consequences run through the loop. An idle worker sleeps to the nearest deadline
 * rather than polling the clock, and a pending sleep suspends the deadlock detector,
 * because "every worker idle and coroutines remain" only means deadlock when none of
 * those coroutines is going to move on its own.
 *
 * I/O IS THE OTHER. A socket operation that would block parks its coroutine on an I/O wait list
 * (zrt_io_wait's half below, the netpoller), and one idle worker at a time waits in poll(2) for
 * any of them — to the nearest timer deadline, so a sleep is still on time. A busy scheduler
 * looks too, without waiting, at most once a millisecond, so a ready socket is not starved by
 * coroutines that never leave the CPU. A pending I/O wait suspends the deadlock detector exactly
 * as a sleep does: the program is waiting on the outside world, which may yet answer. The price
 * is Go's: two coroutines each reading the other's end of one loopback connection wait forever
 * rather than raising DeadlockError, since no detector here can know the peer is in-process.
 *
 * Each coroutine carries its OWN unwind state (cleanup stack + abort handler) in
 * its zrt_coro.tls; the scheduler swaps the "current" bundle (zrt_tls_save /
 * zrt_tls_load) around every switch, so a coroutine's defers/drops and its abort
 * handler act on its own stack. A coroutine that aborts with no user handler is
 * caught by a bottom handler its trampoline installs, so a crash is contained to
 * that coroutine and does not tear down the whole process.
 */
/* A coroutine stack comes from mmap, and MAP_ANONYMOUS is in NEITHER ISO C nor POSIX:
 * glibc puts it behind __USE_MISC, which every `-std=c11` in this repo (the seed's cc
 * argv, the shipped compiler's, and every test) turns OFF. Without this the header
 * hides MAP_ANONYMOUS *and* MAP_ANON, so the fallback below has nothing to fall back
 * to and stack_alloc does not compile — on Linux only, which is why a macOS tree never
 * saw it. It must precede every #include, feature-test macros being read at the first
 * one. thread_pthread.c and sys.c already carry the POSIX half of the same knob. */
#ifndef _DEFAULT_SOURCE
#define _DEFAULT_SOURCE 1
#endif

#include "zergrt.h"

#include <errno.h>
#include <fcntl.h>
#include <poll.h>
#include <stdlib.h>
#include <sys/mman.h>
#include <unistd.h>

#if !defined(MAP_ANONYMOUS) && defined(MAP_ANON)
#define MAP_ANONYMOUS MAP_ANON
#endif

/* --- scheduler state --------------------------------------------------------- */

/* PER-WORKER. Each worker has its own scheduler context to swap back to and its own
 * notion of what it is currently running; a coroutine that parks on one worker and
 * resumes on another must find the resuming worker's context, not the one it left. */
static ZRT_THREAD_LOCAL zrt_ctx t_sched_ctx;

/* this worker's own fiber handle, so a switch back out of a coroutine can name where it
 * is going. NULL, and never read, outside a ThreadSanitizer build. */
static ZRT_THREAD_LOCAL void *t_sched_fiber;

/* where AddressSanitizer parks this WORKER's fake stack while a coroutine has the CPU.
 * NULL, and never read, outside an AddressSanitizer build. It may live in a thread-local
 * where the coroutine's may not: a worker always resumes on the thread it left. */
static ZRT_THREAD_LOCAL void *t_sched_fake;
static ZRT_THREAD_LOCAL zrt_coro *t_current;

/* SHARED, under g_lock: the one FIFO run queue every worker drains and the
 * bookkeeping that decides when the program is over. g_cond wakes a worker
 * that is waiting for work; g_idle counts the workers currently waiting on it, which
 * is what tells "everyone is idle and coroutines remain" (a deadlock) from "everyone
 * is idle because there is nothing to do this instant".
 *
 * g_done is the program's end, and only main's coroutine finishing sets it: a worker
 * that sees it stops taking work rather than draining what is left. There is no live
 * count beside it: main's coroutine outlives every other, so "main has finished" is
 * always the earlier end, and the deadlock criterion below counts what is RUNNING and
 * what is SLEEPING rather than what exists. */
static zrt_mutex g_lock;
static zrt_cond g_cond;
static zrt_coro *g_runq_head;
static zrt_coro *g_runq_tail;
static size_t g_idle;
static size_t g_workers;
static bool g_done;

/* main's outcome, mapped to the process exit code; pessimistically 1 so an
 * aborting main (whose thunk never records success) exits non-zero, as zrt_run. */
static int g_exit_code;

/* main's coroutine, under g_lock. The scheduler needs to reach it by name for one
 * thing: a deadlock is an abort, an abort runs on the stack it belongs to, and the
 * scheduler has no stack of its own to raise on — so it hands the raise to a parked
 * coroutine and resumes it to die.
 *
 * WHICH coroutine, since every one of them is equally stuck? main. It is the only one
 * certain to be alive when the detector fires (its finishing is what ends the program),
 * it is certain to be parked (nothing is runnable, or this would not be a deadlock), and
 * a deadlock is a statement about the WHOLE program, so it belongs where the program's
 * outcome is decided: main's `guard`, and main's exit code. The alternative — raise on
 * some arbitrary member of the cycle — hands a program-wide failure to whichever
 * coroutine happens to be first in a list, and a `guard` in a coroutine that has nothing
 * to do with the deadlock would swallow it.
 *
 * That a `guard` in main can also catch it is the point rather than a hazard: the spec
 * asks for a catchable abort. What follows a catch is that the other coroutines are
 * still blocked, so the next time main waits the detector fires again — every detection
 * raises, one-shot is not on offer. A `guard` in a retry loop therefore turns a deadlock
 * into a livelock, and that is the honest trade: a livelock reports its reason on every
 * turn, where a detector that gave up after one raise would leave the program hanging
 * silently, which is the failure this whole mechanism exists to prevent. */
static zrt_coro *g_main_co;

/* the number of coroutines executing on some worker right now. A worker that finds the
 * queue empty while this is non-zero must NOT call deadlock: the running coroutines can
 * still enqueue or wake others. It is the difference between "no work available at this
 * instant" and "no work will ever be available again". */
static size_t g_live_running;

/* the coroutines parked in zrt_sleep_ns, under g_lock, ordered by deadline so the head
 * is always the next one due. They are threaded on qnext, which they can borrow because
 * a sleeping coroutine is on no other queue — it is BLOCKED, so the run queue does not
 * hold it, and it never joined a channel's wait queue.
 *
 * A NON-EMPTY LIST IS READ FOR TWO THINGS: whether anything may be due, and whether the
 * deadlock detector should stand down. Every worker idle with coroutines left is a
 * deadlock only if none of those coroutines is going to move again by itself, and a
 * sleeping one is. */
static zrt_coro *g_timerq;

/* --- the netpoller's state, all under g_lock ----------------------------------
 *
 * g_ioq is the coroutines parked on a socket, threaded on qnext for the reason the timer queue
 * may be: a parked coroutine is on no other queue. Like g_timerq, a non-empty list also stands
 * the deadlock detector down.
 *
 * g_polling is true while some worker is inside poll(2) with the lock dropped; it is what makes
 * that worker THE poller, and two things key off it. Anything that adds work while it is set
 * writes a byte to the wake pipe, so the poll returns and the new work is seen. And a release
 * of a socket does not close a descriptor the poll may be watching: it files the close on
 * g_closeq, which the poller empties once poll returns, so no live pollfd is ever closed.
 *
 * The poller's own arrays (g_pfds, g_pco, g_pgen) are a SNAPSHOT of g_ioq taken before the lock
 * is dropped, and nothing in them is trusted afterwards: a coroutine is queued only if it is
 * still on g_ioq, on the same fd, with the generation the snapshot saw. */
static zrt_coro *g_ioq;
static bool g_polling;
static int g_wake_rd;
static int g_wake_wr;
static int *g_closeq;
static size_t g_closeq_len;
static size_t g_closeq_cap;
static uint64_t g_io_gen;
static int64_t g_last_poll;
static struct pollfd *g_pfds;
static zrt_coro **g_pco;
static uint64_t *g_pgen;
static size_t g_pcap;

/* poller_kick cuts a poll in flight short; g_lock is HELD. Only while one is in flight: the
 * pipe is drained by the poller alone, so a byte written with no poll to read it would end
 * the next one at once for nothing. A full pipe already holds a wake, so a failed write is
 * one too. */
static void poller_kick(void) {
	if (g_polling) {
		char b = 1;
		ssize_t n = write(g_wake_wr, &b, 1);
		(void)n;
	}
}

/* --- the schedule seed --------------------------------------------------------
 *
 * ZRT_SEED turns the run queue's order from ONE schedule into a sampled space of them,
 * and — this is the whole point — a REPRODUCIBLE one.
 *
 * A cooperative scheduler this program owns has a property a preemptive one does not:
 * with a single worker the interleaving is entirely decided here, so a seed makes a run
 * a pure function of (program, seed).
 *
 * It samples the RUN QUEUE and nothing else. A channel's wait queues are FIFO, so which
 * parked receiver a hand-off goes to is still fixed, and timers fire by deadline before
 * the pop. Calling this "every schedule" would stop the next person widening it.
 *
 * That matters because a concurrency bug in this
 * runtime has, until now, been found only by CI and only by chance — the last one showed
 * up one run in several hundred, was fixed by reading the code, and could not be verified
 * at all, because nothing could make it happen twice.
 *
 * The default is 0, which is the FIFO order the shipped runtime has always used: a build
 * that does not ask for a seed behaves exactly as before, down to the schedule.
 *
 * It only exhausts the space under ZRT_WORKERS=1. With several workers the OS decides
 * things this cannot, so a seed there widens the search without making it repeatable —
 * still useful, still not a repro. */
static uint64_t g_seed;
static uint64_t g_rng;

/* rng_next is xorshift64*, chosen because it is eight lines and needs nothing. The
 * quality wanted here is "spreads the choices", not cryptographic. */
static uint64_t rng_next(void) {
	g_rng ^= g_rng >> 12;
	g_rng ^= g_rng << 25;
	g_rng ^= g_rng >> 27;
	return g_rng * 2685821657736338717ULL;
}

static void seed_init(void) {
	const char *s = getenv("ZRT_SEED");
	if (s == NULL || *s == '\0') {
		return;
	}
	uint64_t v = 0;
	for (const char *p = s; *p >= '0' && *p <= '9'; p++) {
		v = v * 10 + (uint64_t)(*p - '0');
	}
	if (v == 0) {
		return; /* ZRT_SEED=0 asks for the ordinary order, and says so */
	}
	g_seed = v;
	g_rng = v;
}

/* runq_push / runq_pop assume g_lock is HELD. They are the only two places the queue
 * is touched, which is what keeps the locking discipline reviewable in one screen. */
static void runq_push(zrt_coro *co) {
	co->qnext = NULL;
	if (g_runq_tail != NULL) {
		g_runq_tail->qnext = co;
	} else {
		g_runq_head = co;
	}
	g_runq_tail = co;
	poller_kick(); /* a worker blocked in poll(2) has work to come back for */
}

static zrt_coro *runq_pop_seeded(void);

static zrt_coro *runq_pop(void) {
	if (g_seed != 0) {
		return runq_pop_seeded();
	}
	zrt_coro *co = g_runq_head;
	if (co != NULL) {
		g_runq_head = co->qnext;
		if (g_runq_head == NULL) {
			g_runq_tail = NULL;
		}
		co->qnext = NULL;
	}
	return co;
}

/* runq_pop_seeded takes the k-th runnable coroutine rather than the first. A linear walk
 * twice over a queue whose length is the number of RUNNABLE coroutines — not of all of
 * them, since a parked one is not here — which is small, and this path is only taken by a
 * build that asked for it. */
static zrt_coro *runq_pop_seeded(void) {
	size_t n = 0;
	for (zrt_coro *c = g_runq_head; c != NULL; c = c->qnext) {
		n++;
	}
	if (n == 0) {
		return NULL;
	}
	size_t k = (size_t)(rng_next() % (uint64_t)n);
	zrt_coro **link = &g_runq_head;
	zrt_coro *prev = NULL;
	for (size_t i = 0; i < k; i++) {
		prev = *link;
		link = &(*link)->qnext;
	}
	zrt_coro *co = *link;
	*link = co->qnext;
	if (co == g_runq_tail) {
		g_runq_tail = prev;
	}
	co->qnext = NULL;
	return co;
}

/* --- timers ------------------------------------------------------------------ */

/* timerq_insert files a sleeping coroutine by deadline; g_lock is HELD. A sorted insert
 * rather than a heap: the list is the set of sleeps pending at one instant, which is
 * small, and keeping the next deadline at the head is the only query the scheduler
 * makes of it. */
static void timerq_insert(zrt_coro *co) {
	zrt_coro **link = &g_timerq;
	while (*link != NULL && (*link)->deadline <= co->deadline) {
		link = &(*link)->qnext;
	}
	co->qnext = *link;
	*link = co;
	poller_kick(); /* a poll in flight was timed to the old head */
}

/* timers_fire_due moves every coroutine whose deadline has passed back onto the run
 * queue; g_lock is HELD. Sorted order means it stops at the first one that is not due,
 * so this costs nothing on the overwhelmingly common pass where none is — and the empty
 * list is answered before the clock is read, since the scheduler loop calls this on every
 * turn and most programs never sleep at all. */
static void timers_fire_due(void) {
	if (g_timerq == NULL) {
		return;
	}
	int64_t now = zrt_time_mono();
	while (g_timerq != NULL && g_timerq->deadline <= now) {
		zrt_coro *co = g_timerq;
		g_timerq = co->qnext;
		co->state = ZRT_CORO_RUNNABLE;
		runq_push(co); /* clears qnext, which the timer queue was borrowing */
	}
}

void zrt_sleep_ns(int64_t ns) {
	zrt_coro *co = t_current;
	if (co == NULL || ns <= 0) {
		return; /* outside a coroutine there is nothing to park, and a past deadline is now */
	}
	int64_t deadline = zrt_time_mono() + ns;
	/* A LOOP, re-reading the clock, because a park is not a promise that the thing you
	 * parked for has happened — it is only a promise that you left the CPU. A wake token
	 * left standing by an earlier `select` (chan.c: the token is one-shot and survives to
	 * the coroutine's NEXT park) makes the very next park return at once, and a sleep that
	 * trusted one park returned before its deadline. Every other park site in this runtime
	 * already re-scans in a loop; a deadline is just the condition this one re-scans.
	 *
	 * The deadline is re-armed each turn: co->deadline is what tells the worker swapping
	 * us out to file us on the timer queue rather than leave us blocked forever, and the
	 * worker is what does the filing — for the reason PARKING exists at all, that until
	 * the switch is complete this coroutine is still on a CPU and a queue another worker
	 * can reach must not name it yet. */
	while (zrt_time_mono() < deadline) {
		co->deadline = deadline;
		zrt_sched_park();
	}
	co->deadline = 0;
}

/* --- the netpoller ------------------------------------------------------------ */

/* io_wait is the TCP floor's park (zrt_io_install): record what this coroutine waits for and
 * leave the CPU. The worker completing the park files it on g_ioq, as it files a sleep on the
 * timer queue, and for the same reason — until the switch is done another worker must not be
 * able to find it. Off a coroutine it answers false and the floor blocks in poll(2) itself.
 *
 * Like every park, a return is not a promise the fd is ready; the floor re-tries its call. */
static bool io_wait(int64_t *cell, int fd, int events) {
	zrt_coro *co = t_current;
	if (co == NULL) {
		return false;
	}
	co->io_cell = cell;
	co->io_fd = fd;
	co->io_events = events;
	co->io_wait = true;
	zrt_sched_park();
	co->io_wait = false;
	return true;
}

/* io_file puts a parked I/O waiter on g_ioq; g_lock is HELD, and the switch out is complete.
 * A cell already released since the floor read it is not waited on: the coroutine goes straight
 * back to the queue to read the -1. Release writes the cell under this lock, so it is either
 * seen here or finds the waiter on g_ioq — never neither. */
static void io_file(zrt_coro *co) {
	if (co->io_cell != NULL && *co->io_cell != co->io_fd) {
		co->state = ZRT_CORO_RUNNABLE;
		runq_push(co);
		zrt_cond_signal(&g_cond);
		return;
	}
	co->io_gen = ++g_io_gen;
	co->qnext = g_ioq;
	g_ioq = co;
	poller_kick();             /* a poll in flight does not watch this fd yet */
	zrt_cond_signal(&g_cond); /* an idle worker may become the poller */
}

/* io_unlink takes co off g_ioq and queues it, when it is still there on fd with generation gen;
 * g_lock is HELD. */
static void io_unlink(zrt_coro *co, int fd, uint64_t gen) {
	for (zrt_coro **link = &g_ioq; *link != NULL; link = &(*link)->qnext) {
		zrt_coro *c = *link;
		if (c == co && c->io_fd == fd && c->io_gen == gen) {
			*link = c->qnext;
			c->state = ZRT_CORO_RUNNABLE;
			runq_push(c);
			zrt_cond_signal(&g_cond);
			return;
		}
	}
}

/* io_release is the TCP floor's release under the scheduler (zrt_io_install): the cell is
 * marked, every coroutine waiting on its fd is woken to read the mark, and the fd is closed —
 * at once, or by the poller after its poll returns when one is in flight. Never waits. */
static void io_release(int64_t *cell) {
	zrt_mutex_lock(&g_lock);
	int fd = (int)*cell;
	*cell = -1;
	if (fd >= 0) {
		zrt_coro **link = &g_ioq;
		while (*link != NULL) {
			zrt_coro *c = *link;
			if (c->io_fd == fd) {
				*link = c->qnext;
				c->state = ZRT_CORO_RUNNABLE;
				runq_push(c);
				zrt_cond_signal(&g_cond);
			} else {
				link = &c->qnext;
			}
		}
		if (g_polling) {
			if (g_closeq_len == g_closeq_cap) {
				g_closeq_cap = g_closeq_cap == 0 ? 8 : g_closeq_cap * 2;
				g_closeq = (int *)realloc(g_closeq, g_closeq_cap * sizeof(int));
				if (g_closeq == NULL) {
					zrt_abort("out of memory (netpoller)");
				}
			}
			g_closeq[g_closeq_len++] = fd;
			/* the close may be what a polled fd is waiting for — the peer's end of a
			 * loopback connection reads end-of-stream only once this one is gone */
			poller_kick();
		} else {
			close(fd);
		}
	}
	zrt_mutex_unlock(&g_lock);
}

/* io_poll asks poll(2) which waiters are ready, waiting at most timeout_ms (-1: until one is,
 * or the wake pipe says there is other work); g_lock is HELD on entry and on return, and
 * dropped across the poll. The caller has checked g_ioq is non-empty and nobody is polling,
 * and says whether it is an idle worker (counted in g_idle).
 *
 * POLLHUP, POLLERR and POLLNVAL count as ready: the woken operation re-tries and answers the
 * failure itself. */
static void io_poll(int timeout_ms, bool idle_caller) {
	size_t n = 1;
	for (zrt_coro *c = g_ioq; c != NULL; c = c->qnext) {
		n++;
	}
	if (n > g_pcap) {
		size_t cap = g_pcap == 0 ? 16 : g_pcap;
		while (cap < n) {
			cap *= 2;
		}
		g_pfds = (struct pollfd *)realloc(g_pfds, cap * sizeof(*g_pfds));
		g_pco = (zrt_coro **)realloc(g_pco, cap * sizeof(*g_pco));
		g_pgen = (uint64_t *)realloc(g_pgen, cap * sizeof(*g_pgen));
		if (g_pfds == NULL || g_pco == NULL || g_pgen == NULL) {
			zrt_abort("out of memory (netpoller)");
		}
		g_pcap = cap;
	}
	g_pfds[0].fd = g_wake_rd;
	g_pfds[0].events = POLLIN;
	g_pfds[0].revents = 0;
	size_t i = 1;
	for (zrt_coro *c = g_ioq; c != NULL; c = c->qnext, i++) {
		g_pfds[i].fd = c->io_fd;
		g_pfds[i].events = (short)c->io_events;
		g_pfds[i].revents = 0;
		g_pco[i] = c;
		g_pgen[i] = c->io_gen;
	}
	g_polling = true;
	zrt_mutex_unlock(&g_lock);
	int rc = poll(g_pfds, (nfds_t)n, timeout_ms);
	/* a poll that FAILED (not one interrupted) would fail the same way on every retry, and the
	 * idle poller would spin on it: every waiter is woken instead, to re-try its own call and
	 * answer whatever the fd says now */
	bool failed = rc < 0 && errno != EINTR;
	zrt_mutex_lock(&g_lock);
	g_polling = false;
	g_last_poll = zrt_time_mono();
	if (rc > 0 || failed) {
		if (g_pfds[0].revents != 0) {
			char buf[64];
			while (read(g_wake_rd, buf, sizeof(buf)) > 0) {
			}
		}
		for (i = 1; i < n; i++) {
			if (failed || g_pfds[i].revents != 0) {
				io_unlink(g_pco[i], g_pfds[i].fd, g_pgen[i]);
			}
		}
	}
	/* An idle worker that found this poll in flight went to an untimed wait. Nothing it queued
	 * may wake it, so the poller's chair is handed back: one of them takes it. An idle poller
	 * is itself counted in g_idle, and comes back round to the chair on its own. */
	if (g_ioq != NULL && g_idle > (idle_caller ? 1u : 0u)) {
		zrt_cond_signal(&g_cond);
	}
	for (i = 0; i < g_closeq_len; i++) {
		close(g_closeq[i]);
	}
	g_closeq_len = 0;
}

/* io_poll_due is the look a BUSY scheduler takes; g_lock is HELD. Without it a worker that
 * always has a coroutine to run never becomes the poller, and a ready socket waits on code that
 * does not yield to it. At most once a millisecond and never waiting, and the empty list is
 * answered before the clock is read: most programs never touch a socket. Answers whether it
 * polled, since the lock was dropped and the caller's view of the world is stale. */
static bool io_poll_due(void) {
	if (g_ioq == NULL || g_polling) {
		return false;
	}
	if (zrt_time_mono() - g_last_poll < 1000000) {
		return false;
	}
	io_poll(0, false);
	return true;
}

/* io_timeout is the poller's wait: to the next timer deadline, rounded up so the timer is due
 * when it wakes, or without limit when nothing sleeps. */
static int io_timeout(void) {
	if (g_timerq == NULL) {
		return -1;
	}
	int64_t ns = g_timerq->deadline - zrt_time_mono();
	if (ns <= 0) {
		return 0;
	}
	int64_t ms = (ns + 999999) / 1000000;
	return ms > 1000000000 ? 1000000000 : (int)ms;
}

/* --- coroutine stacks (fixed size + guard page) ------------------------------ */

/* stack_alloc maps a fresh coroutine stack of `size` usable bytes plus a low-end
 * guard page: the stack grows down from the high end, so an overflow runs into the
 * PROT_NONE guard and faults at once (Fork-B). Returns the mapping base; the whole
 * mapped range (guard + usable) is handed to zrt_ctx_init, whose sp starts at the
 * high end. */
/* the size of every coroutine stack's guard page — one value for all stacks, since
 * every mapping uses the same page size. It is what sched_run hands
 * zrt_fault_stack_set so a fault in the guard reads as a StackOverflowError rather
 * than a bare signal. Written ONCE by sched_init, before any worker exists: filling
 * it in from stack_alloc instead made it an unsynchronised write every spawn races
 * with every worker's read. */
static size_t g_guard_page;

static void *stack_alloc(size_t size, size_t *total_out) {
	size_t page = g_guard_page;
	size_t total = size + page; /* one guard page below the usable stack */
	void *base = mmap(NULL, total, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
	if (base == MAP_FAILED) {
		zrt_abort("out of memory (coroutine stack)");
	}
	if (mprotect(base, page, PROT_NONE) != 0) {
		zrt_abort("cannot guard coroutine stack");
	}
	*total_out = total;
	return base;
}

/* --- the spawned coroutine's entry ------------------------------------------- */

/* coro_swap_out is the COROUTINE half of every switch back to the scheduler: park,
 * yield, and the end of the trampoline all leave through here, which is what keeps the
 * sanitizer bracket in one place rather than at four call sites that must not drift.
 *
 * `finished` says this coroutine is not coming back, so its fake stack is destroyed
 * rather than saved — and the line after the switch is unreachable on that path.
 *
 * The stack to announce is the one in `co`, refreshed by the finishing half below on
 * every resume. It is deliberately not read from a thread-local: this function returns
 * on whichever worker resumed the coroutine, which need not be the one it left. */
static void coro_swap_out(zrt_coro *co, bool finished) {
	ZRT_ASAN_SWITCH_TO(finished ? NULL : &co->asan_fake, co->asan_sched_stack, co->asan_sched_stack_size);
	zrt_ctx_swap(&co->ctx, &t_sched_ctx);
	ZRT_ASAN_SWITCH_DONE(co->asan_fake, &co->asan_sched_stack, &co->asan_sched_stack_size);
}

/* coro_trampoline is where every coroutine begins, on its own stack. It installs a
 * bottom abort handler in this coroutine's (already current) unwind bundle, runs the
 * marshalled thunk, and unwinds its cleanup stack on the normal path. If the thunk
 * aborts with no inner handler, the longjmp lands here (the else branch): the crash
 * is contained to this coroutine - reported, and the coroutine simply finishes -
 * rather than exiting the process. Either way it marks DONE and swaps back to the
 * scheduler, which reclaims the stack. */
static void coro_trampoline(void *arg) {
	zrt_coro *co = (zrt_coro *)arg;
	zrt_frame frame;
	/* the finishing half of the switch that STARTED this coroutine. There is no saved
	 * fake stack to restore — this stack has never run — and the answer is the stack of
	 * the worker that started us, which is where the end of this function goes back to. */
	ZRT_ASAN_SWITCH_DONE(NULL, &co->asan_sched_stack, &co->asan_sched_stack_size);
	/* THE BODY OWNS THE ENVIRONMENT FROM HERE. Its first act is a `zrt_defer` of the same
	 * teardown, which runs on both exits, so the end-of-run sweep must not reach it as
	 * well. Clearing the pointer is what says the hand-over happened. */
	co->started = true;
	co->envdrop = NULL;
	zrt_handler_push(&frame);
	if (setjmp(frame.buf) == 0) {
		co->thunk(co->env);
		zrt_unwind_to(frame.mark); /* run pending defers/drops on the normal path */
		zrt_handler_pop(&frame);
	} else {
		/* aborted with no user handler: zrt_abort already ran cleanups to frame.mark
		 * and reported its message; contain the crash to this coroutine. */
		zrt_handler_pop(&frame);
	}
	co->state = ZRT_CORO_DONE;
	coro_swap_out(co, true); /* back to THIS worker's loop; never returns */
}

/* --- spawn ------------------------------------------------------------------- */

/* spawn_coro is the body of zrt_spawn, with the one thing a `spawn` may not ask for:
 * whether this is coroutine 0. Only the program-entry shims below pass true, and they
 * do it before any worker exists, so the flag is set long before it can be read. */
static void spawn_coro(void (*thunk)(void *env), void *env, void (*envdrop)(void *env), bool is_main) {
	zrt_coro *co = (zrt_coro *)zrt_alloc(sizeof(*co));
	size_t total = 0;
	/* the probe's reserve is mapped on top, so the program keeps the whole ZRT_CORO_STACK */
	co->stack = stack_alloc(ZRT_CORO_STACK + ZRT_STACK_RESERVE, &total);
	co->stack_size = total;
	/* LeakSanitizer scans thread stacks and globals, and a coroutine stack is neither. A
	 * coroutine ABANDONED at program end (the language's `spawn` lifetime — sched.c's
	 * header says why) still holds everything its frames point at, and every one of those
	 * read as leaked with nothing left pointing at them. Registering the stack says what is
	 * true: this is a root while the coroutine lives. A genuine leak — an object no live
	 * coroutine can still reach — is reported exactly as before. */
	ZRT_LSAN_ROOT_ADD(co->stack, co->stack_size);
	co->state = ZRT_CORO_RUNNABLE;
	co->woken = false; /* zrt_alloc is malloc, not calloc: an unset flag is a stray wake */
	co->is_main = is_main;
	co->deadlocked = false;
	co->deadline = 0;
	co->io_wait = false;
	co->io_fd = -1;
	co->io_events = 0;
	co->io_cell = NULL;
	co->io_gen = 0;
	co->tsan_fiber = ZRT_TSAN_FIBER_NEW(); /* NULL, and free, unless this is a TSan build */
	co->asan_fake = NULL;                  /* ASan only; the first switch out fills it in */
	co->asan_sched_stack = NULL;           /* learned from the worker that starts us */
	co->asan_sched_stack_size = 0;
	co->thunk = thunk;
	co->env = env;
	co->envdrop = envdrop;
	co->started = false;
	/* the WHOLE bundle, not four of its fields. Initialising it member by member left
	 * `taken` uninitialised from the day it was added, and adding `crashing` beside it
	 * made that visible: UBSan reported a `_Bool` holding 190 on the first sender release
	 * of almost every concurrent program. A field added to zrt_tls must not need an edit
	 * here to be safe. */
	co->tls = (zrt_tls){0};
	co->tls.stack_lim = (char *)co->stack + g_guard_page + ZRT_STACK_RESERVE;
	co->qnext = NULL;
	zrt_ctx_init(&co->ctx, co->stack, co->stack_size, coro_trampoline, co);
	zrt_mutex_lock(&g_lock);
	if (is_main) {
		g_main_co = co;
	}
	runq_push(co);
	zrt_cond_signal(&g_cond); /* a worker may be waiting for exactly this */
	zrt_mutex_unlock(&g_lock);
}

void zrt_spawn(void (*thunk)(void *env), void *env, void (*envdrop)(void *env)) {
	spawn_coro(thunk, env, envdrop, false);
}

void zrt_yield(void) {
	zrt_coro *co = t_current;
	if (co == NULL) {
		return; /* not inside a coroutine */
	}
	co->state = ZRT_CORO_RUNNABLE;
	coro_swap_out(co, false);
}

/* --- park / wake (channel blocking primitives, used by chan.c) --------------- */

zrt_coro *zrt_sched_current(void) {
	return t_current;
}

/* park_resumed is the tail both parks share: the coroutine is back on a CPU, and the
 * one question it has is why. `deadlocked` was written by the worker that queued it,
 * under g_lock, and this coroutine only runs again after being popped under that same
 * lock — so the flag is ordered without needing one of its own. It is consumed here:
 * the raise happens once, and a park later in the same coroutine starts clean. */
static bool park_resumed(zrt_coro *co) {
	bool dl = co->deadlocked;
	co->deadlocked = false;
	return dl;
}

bool zrt_sched_park_unlock(zrt_mutex *m) {
	zrt_coro *co = t_current;
	if (co == NULL) {
		zrt_mutex_unlock(m);
		return false; /* not inside a coroutine: cannot block */
	}
	co->park_lock = m;
	co->state = ZRT_CORO_PARKING;
	coro_swap_out(co, false);
	/* Resumed by some worker — not necessarily the one we left. */
	return park_resumed(co);
}

void zrt_sched_park(void) {
	zrt_coro *co = t_current;
	if (co == NULL) {
		return; /* not inside a coroutine: cannot block */
	}
	co->park_lock = NULL;
	co->state = ZRT_CORO_PARKING;
	coro_swap_out(co, false);
	/* Resumed. A wake re-enqueued us and SOME worker swapped us back in — not
	 * necessarily the one we parked on, which is why nothing here may cache a worker.
	 *
	 * The deadlock flag is consumed rather than answered: the bare park is only reached
	 * from zrt_sleep_ns and the netpoller's io_wait, and the detector stands down while any
	 * sleep or I/O wait is pending, so it cannot be set here. Consuming it keeps the one-shot
	 * rule true for the next park. */
	(void)park_resumed(co);
}

_Noreturn void zrt_sched_deadlock(void) {
	zrt_abort_kind(ZRT_ERR_DEADLOCK, "all coroutines blocked (deadlock)");
}

void zrt_sched_wake(zrt_coro *co) {
	/* Idempotent: only a still-parked coroutine is re-enqueued. A select parks on
	 * several channels at once, so more than one counterparty (or a close) may try to
	 * wake it; waking only a BLOCKED coroutine keeps it on the run queue exactly once.
	 *
	 * The test and the transition must be ATOMIC together, which is why they are under
	 * g_lock rather than a bare read: with two workers, two counterparties can reach
	 * the test at the same moment and both find BLOCKED, and the coroutine would be
	 * enqueued twice — run twice, freed twice. This is the one place M:N turns a
	 * previously harmless check-then-act into a real race, and chan.c calls it while
	 * holding the channel's own lock, so the two locks are always taken in that order:
	 * channel first, scheduler second. */
	zrt_mutex_lock(&g_lock);
	if (co->state == ZRT_CORO_BLOCKED) {
		co->state = ZRT_CORO_RUNNABLE;
		runq_push(co);
		zrt_cond_signal(&g_cond);
	} else if (co->state == ZRT_CORO_RUNNING || co->state == ZRT_CORO_PARKING) {
		/* Not parked yet, so it cannot be queued: queueing a coroutine that is on a CPU
		 * would let a second worker run it on its own stack while it is still on this
		 * one. The wake is REMEMBERED instead, and the worker completing the park honours
		 * it rather than marking the coroutine blocked.
		 *
		 * The flag is a park token, in the sense Go's note and Rust's thread::park use:
		 * it does not name a channel or a reason, it only says "the next park must not
		 * block, because the news you are about to wait for has already arrived". That is
		 * why a stray one is harmless — every parking caller here (both channel ops and
		 * select) re-scans in a loop and parks again if nothing was actually ready.
		 *
		 * Only select SETS one for a channel. A plain send or recv hands its one channel
		 * lock to the scheduler, so a counterparty cannot even find the waiter until the
		 * switch is done; a select pushes a waiter onto every channel it watches and can
		 * hold only one of those locks at a time, so from the first push onward it is
		 * visible to a counterparty while still RUNNING. Missing that wake is not a wrong
		 * answer, it is a hang — the select parks on a hand-off that has already happened.
		 *
		 * BUT A PLAIN OP CAN STILL BE WOKEN EARLY. The token is the coroutine's, not the
		 * channel's, and one a select left standing ends the coroutine's next park at once
		 * — a plain `<-ch` included, while a sender on another worker may be mid-hand-off
		 * to it. So both channel ops read their waiter's `done` under the channel lock the
		 * counterparty writes it under (chan.c, #261). */
		co->woken = true;
	}
	zrt_mutex_unlock(&g_lock);
}

/* --- the scheduler loop ------------------------------------------------------ */

static void sched_init(void) {
	/* the concurrent entries come through here rather than entry.c's shims, so this
	 * is where their stack overflows get their name (and main's native bounds, for
	 * the little that runs on them before and after the drain). */
	zrt_fault_init();
	long pg = sysconf(_SC_PAGESIZE);
	g_guard_page = (pg > 0) ? (size_t)pg : 4096;
	zrt_mutex_init(&g_lock);
	zrt_cond_init(&g_cond);
	zrt_chan_select_init();
	g_runq_head = NULL;
	g_runq_tail = NULL;
	t_current = NULL;
	g_main_co = NULL;
	g_timerq = NULL;
	g_ioq = NULL;
	g_polling = false;
	g_closeq_len = 0;
	g_last_poll = 0;
	/* the poller's wake pipe: both ends non-blocking, so a kick never stalls a worker and the
	 * drain stops when the pipe is empty, and closed across exec like every runtime fd. */
	int wp[2];
	if (pipe(wp) != 0) {
		zrt_abort("cannot create the scheduler's wake pipe");
	}
	for (int i = 0; i < 2; i++) {
		int fl = fcntl(wp[i], F_GETFL, 0);
		if (fl < 0 || fcntl(wp[i], F_SETFL, fl | O_NONBLOCK) < 0 || fcntl(wp[i], F_SETFD, FD_CLOEXEC) < 0) {
			zrt_abort("cannot configure the scheduler's wake pipe");
		}
	}
	g_wake_rd = wp[0];
	g_wake_wr = wp[1];
	zrt_io_install(io_wait, io_release);
	g_live_running = 0;
	g_idle = 0;
	g_workers = 0;
	g_done = false;
	g_exit_code = 1; /* pessimistic: main's thunk overwrites this on success */
}

/* sched_run pops and runs coroutines until main's coroutine ends the program. Each
 * switch is bracketed by the current coroutine's unwind bundle: load it before swapping
 * in, snapshot it back on return. A DONE coroutine is reclaimed (its stack unmapped and
 * its cleanup buffer freed); a coroutine that yielded is re-enqueued.
 *
 * g_done is tested before the queue rather than only when the queue runs dry, so main
 * finishing stops the other workers at their next scheduling point instead of letting
 * them work through whatever `spawn` left behind. */
static void sched_run(void) {
	t_sched_fiber = ZRT_TSAN_FIBER_SELF();
	zrt_mutex_lock(&g_lock);
	for (;;) {
		if (g_done) {
			break; /* main has finished: stand down, whatever is still queued */
		}
		timers_fire_due(); /* a due sleep is runnable work, so look before the queue */
		if (io_poll_due()) {
			continue; /* the lock was dropped: g_done may have been set meanwhile */
		}
		zrt_coro *co = runq_pop();
		if (co == NULL) {
			/* Coroutines remain but none is runnable HERE, which is three different
			 * situations and they are told apart below in this order: a sleep is pending
			 * and will become runnable by itself; every worker is idle with nothing running
			 * and nothing sleeping, so nobody can ever wake anybody and this is a deadlock;
			 * or the other workers still hold work, and this one waits for them. */
			g_idle++;
			if (g_ioq != NULL && !g_polling) {
				/* A coroutine waits on a socket and nobody is polling: this worker is the
				 * poller, until a socket is ready, the next sleep is due, or the wake pipe says
				 * there is work. Its peers wait on the condition as below, and stand the
				 * deadlock detector down while it polls. */
				io_poll(io_timeout(), true);
				g_idle--;
				continue;
			}
			if (g_timerq != NULL) {
				/* A sleep is pending, so this is not a deadlock however idle everyone is —
				 * that coroutine will become runnable on its own. Sleep to its deadline
				 * rather than to a signal: with one worker there is nobody to signal, and
				 * with several an enqueue still cuts the wait short. */
				zrt_cond_timedwait(&g_cond, &g_lock, g_timerq->deadline - zrt_time_mono());
				g_idle--;
				continue;
			}
			/* A pending I/O wait is the outside world's to end, so it stands the detector
			 * down like a sleep — even when the peer is a coroutine of this program that is
			 * itself stuck, which only the sockets' far end could tell (the header's trade). */
			if (g_idle == g_workers && g_live_running == 0 && g_ioq == NULL) {
				/* Hand the raise to main and put it back on the queue. Marking and queueing
				 * are both under g_lock and main is BLOCKED (the precondition above says so),
				 * so this is the same transition a wake makes — the park site main resumes in
				 * unlinks its waiter and calls zrt_sched_deadlock, which raises on main's own
				 * stack with main's own defers and abort handler.
				 *
				 * No cond_wait after it: the work just queued is this worker's own, and with
				 * one worker there is nobody left to signal it awake. */
				g_main_co->deadlocked = true;
				g_main_co->state = ZRT_CORO_RUNNABLE;
				runq_push(g_main_co);
				g_idle--;
				continue;
			}
			zrt_cond_wait(&g_cond, &g_lock);
			g_idle--;
			continue;
		}
		g_live_running++;
		/* under g_lock, before any other thread can observe it: from here until it parks
		 * or finishes, a wake must be remembered rather than queued or discarded. */
		co->state = ZRT_CORO_RUNNING;
		zrt_mutex_unlock(&g_lock);

		/* OUTSIDE the lock: this is the only part that runs user code, and holding the
		 * scheduler lock across it would serialise the whole program — the M in M:N is
		 * precisely that several workers are in here at once. The unwind bundle brackets
		 * the swap because it belongs to the COROUTINE: it parked on some worker and may
		 * resume on this one. */
		t_current = co;
		zrt_tls_load(&co->tls);
		/* the two announcements bracketing the switch are what let ThreadSanitizer follow
		 * a coroutine across stacks and across workers; both vanish in a normal build. */
		ZRT_TSAN_FIBER_SWITCH(co->tsan_fiber);
		/* the fault bracket names the stack for the SIGSEGV handler, so a fault in
		 * this coroutine's guard page reads as its StackOverflowError while the swap
		 * is out, and stops reading as one the moment this worker is back on its own
		 * native stack. */
		zrt_fault_stack_set(co->stack, g_guard_page);
		/* the ASan bracket names the stack the machine is about to stand on, and parks this
		 * worker's own fake stack for the duration; without it every instrumented frame the
		 * coroutine runs is allocated out of THIS thread's arena and dies with it. */
		ZRT_ASAN_SWITCH_TO(&t_sched_fake, co->stack, co->stack_size);
		zrt_ctx_swap(&t_sched_ctx, &co->ctx); /* run it until it yields, parks, or finishes */
		ZRT_ASAN_SWITCH_DONE(t_sched_fake, NULL, NULL);
		zrt_fault_stack_set(NULL, 0);
		ZRT_TSAN_FIBER_SWITCH(t_sched_fiber);
		zrt_tls_save(&co->tls);
		/* the pending array is the coroutine's now: a release this worker runs before the
		 * next load (an envdrop, the sweep) must grow one of its own, not write into an
		 * array ZRT_CORO_DONE below is about to free (#479 D7) */
		zrt_tls_detach();
		t_current = NULL;

		zrt_mutex_lock(&g_lock);
		g_live_running--;
		if (co->state == ZRT_CORO_PARKING) {
			/* the switch is complete, so the coroutine may now be woken. Both halves
			 * happen under g_lock, which is the lock zrt_sched_wake takes — so a wake
			 * cannot land between them and be missed. */
			if (co->park_lock != NULL) {
				zrt_mutex_unlock(co->park_lock);
				co->park_lock = NULL;
			}
			if (co->woken) {
				/* a wake arrived while it was still switching out: honour it now */
				co->woken = false;
				co->state = ZRT_CORO_RUNNABLE;
			} else {
				co->state = ZRT_CORO_BLOCKED;
			}
		}
		switch (co->state) {
		case ZRT_CORO_DONE: {
			bool was_main = co->is_main;
			zrt_tls_free(&co->tls);
			ZRT_TSAN_FIBER_FREE(co->tsan_fiber);
			ZRT_LSAN_ROOT_DEL(co->stack, co->stack_size);
			munmap(co->stack, co->stack_size);
			zrt_free(co);
			if (was_main) {
				/* main is over, so the program is. Every other worker is either idle or
				 * between two coroutines, so broadcast rather than signal: each has to
				 * come back round and see g_done, and none of them is waiting for work
				 * any more. Whatever is still queued or parked stays where it is. */
				g_done = true;
				poller_kick(); /* a poller has to come back round and see it too */
				zrt_cond_broadcast(&g_cond);
			}
			break;
		}
		case ZRT_CORO_RUNNING: /* swapped out without saying why: treat as a yield */
		case ZRT_CORO_RUNNABLE:
			co->state = ZRT_CORO_RUNNABLE;
			runq_push(co); /* voluntarily yielded: back on the queue */
			zrt_cond_signal(&g_cond);
			break;
		case ZRT_CORO_PARKING:
		case ZRT_CORO_BLOCKED:
			if (co->deadline != 0) {
				/* a sleep, not a channel wait: nothing will ever wake it, so the scheduler
				 * itself has to, and files it by deadline now that the switch is complete. */
				timerq_insert(co);
			} else if (co->io_wait) {
				io_file(co); /* a socket wait: the poller wakes it */
			}
			break; /* parked on a channel wait queue; a wake re-enqueues it */
		}
	}
	zrt_mutex_unlock(&g_lock);
}

/* worker_main is what every extra OS thread runs: the same loop the calling thread
 * runs, so there is no "main worker" special case beyond who starts the others. */
static void worker_main(void *arg) {
	(void)arg;
	/* the fault handler is process-wide already, but a sigaltstack is per-thread:
	 * without one of its own this worker's overflow handler has no ground to run on. */
	zrt_fault_thread_init();
	sched_run();
	zrt_pend_free_local();
}

/* ZRT_MAX_WORKERS caps the pool. The work here is coroutines, not CPU-saturating
 * kernels, and every extra worker is another contender for the one run-queue lock —
 * past a point that costs more than it buys. */
#define ZRT_MAX_WORKERS ((size_t)16)

/* workers_wanted reads ZRT_WORKERS: unset is one worker per CPU, a positive count is that
 * count, and anything else is 1. Digits past the cap stop accumulating, so a long number
 * cannot overflow into a small one. */
static size_t workers_wanted(void) {
	const char *s = getenv("ZRT_WORKERS");
	if (s == NULL) {
		return zrt_cpu_count();
	}
	size_t v = 0;
	for (const char *p = s; *p >= '0' && *p <= '9' && v <= ZRT_MAX_WORKERS; p++) {
		v = v * 10 + (size_t)(*p - '0');
	}
	return (v == 0) ? 1 : v;
}

/* sweep_unstarted gives back what a coroutine that NEVER RAN is still holding.
 *
 * `main` returning ends the program and whatever is queued stays where it is (the language's
 * `spawn` lifetime — this file's header says why). What that left behind was not only the
 * coroutine: its environment was filled at the `spawn`, with a reference taken for each
 * captured value, and released only by the body — so a `spawn` the scheduler never got to
 * leaked a reference per capture and the environment block with them.
 *
 * It runs AFTER every worker has joined, so the queue is nobody's any more and no lock is
 * needed to walk it. Only coroutines that never started are reachable here: one that ran and
 * parked is on a channel's waiter list rather than this queue, and giving ITS environment
 * back would mean unwinding a stack the language says is abandoned.
 *
 * `envdrop` is NULL once the trampoline has run — the body's own `zrt_defer` owns the
 * teardown from that moment — so this cannot double-free a coroutine that started and
 * yielded back onto the queue. */
static void sweep_unstarted(void) {
	zrt_coro *co = g_runq_head;
	while (co != NULL) {
		zrt_coro *next = co->qnext;
		if (!co->started) {
			if (co->envdrop != NULL) {
				co->envdrop(co->env);
			}
			zrt_tls_free(&co->tls);
			ZRT_TSAN_FIBER_FREE(co->tsan_fiber);
			ZRT_LSAN_ROOT_DEL(co->stack, co->stack_size);
			munmap(co->stack, co->stack_size);
			zrt_free(co);
		}
		co = next;
	}
	g_runq_head = NULL;
	g_runq_tail = NULL;
}

/* sched_drain runs the program: it starts the extra workers, joins the loop itself,
 * and waits for them. With no thread support, or one CPU, g_workers is 1 and this is
 * exactly the old single-threaded drain — the same queue in the same order.
 *
 * The CALLING thread is a worker, not a supervisor. That keeps the M = 1 case honest
 * (no thread is created at all) and means a host that fails to create threads simply
 * runs with fewer, rather than failing to run. */
static void sched_drain(void) {
	static zrt_thread workers[ZRT_MAX_WORKERS];
	size_t want = 1;
	/* ZRT_WORKERS=<n> asks for n workers instead of one per CPU, still capped. =1 forces the
	 * single-worker path on a host that has threads, which is how a concurrency failure is
	 * told apart: if it survives with one worker it is a bug in the scheduler's logic, and
	 * if it only appears with several it is a race. Any other count is how a data-parallel
	 * program's speedup is measured against the pool size. */
	seed_init();
	if (zrt_thread_supported()) {
		want = workers_wanted();
		if (want > ZRT_MAX_WORKERS) {
			want = ZRT_MAX_WORKERS;
		}
	}

	/* g_workers must be right BEFORE any worker can observe it: it is what the idle
	 * count is compared against to call a deadlock. Setting it after starting threads
	 * would let an early worker see a smaller pool and declare deadlock wrongly. */
	zrt_mutex_lock(&g_lock);
	g_workers = want;
	zrt_mutex_unlock(&g_lock);

	size_t started = 0;
	for (size_t i = 0; i + 1 < want; i++) {
		if (!zrt_thread_start(&workers[started], worker_main, NULL)) {
			break; /* the host refused: run with the workers we have */
		}
		started++;
	}
	if (started + 1 < want) {
		/* fewer threads than planned: correct the count the deadlock test uses */
		zrt_mutex_lock(&g_lock);
		g_workers = started + 1;
		zrt_cond_broadcast(&g_cond);
		zrt_mutex_unlock(&g_lock);
	}

	sched_run(); /* the calling thread is a worker too */

	for (size_t i = 0; i < started; i++) {
		zrt_thread_join(&workers[i]);
	}
	sweep_unstarted();
	zrt_pend_free_local();
	/* A coroutine still parked on a socket is abandoned like one parked on a channel: its stack
	 * stays mapped and stays a leak root. What the netpoller owns is given back, and the floor
	 * is taken off it first, so a socket a global still holds is closed by the floor alone once
	 * this lock is gone. No poll is in flight now, so g_closeq is empty. */
	zrt_io_install(NULL, NULL);
	g_ioq = NULL;
	close(g_wake_rd);
	close(g_wake_wr);
	free(g_closeq);
	free(g_pfds);
	free(g_pco);
	free(g_pgen);
	g_closeq = NULL;
	g_closeq_cap = 0;
	g_pfds = NULL;
	g_pco = NULL;
	g_pgen = NULL;
	g_pcap = 0;
	zrt_mutex_destroy(&g_lock);
	zrt_cond_destroy(&g_cond);
}

/* --- program-entry shims (one per main return shape) ------------------------- */

/* main's function pointer is stashed in a global so a fixed-signature thunk can run
 * it as coroutine 0 and record the exit code. Only one is used per program. */
static zrt_main_fn g_main_result;
static void (*g_main_nil)(void);
static int64_t (*g_main_int)(void);

static void main_thunk_result(void *env) {
	(void)env;
	zrt_result_nil r = g_main_result();
	g_exit_code = zrt_result_is_err(r) ? 1 : 0;
}

static void main_thunk_nil(void *env) {
	(void)env;
	g_main_nil();
	g_exit_code = 0;
}

static void main_thunk_int(void *env) {
	(void)env;
	g_exit_code = (int)g_main_int();
}

int zrt_sched_main(zrt_main_fn fn) {
	sched_init();
	g_main_result = fn;
	spawn_coro(main_thunk_result, NULL, NULL, true);
	sched_drain();
	return g_exit_code;
}

int zrt_sched_main_nil(void (*fn)(void)) {
	sched_init();
	g_main_nil = fn;
	spawn_coro(main_thunk_nil, NULL, NULL, true);
	sched_drain();
	return g_exit_code;
}

int zrt_sched_main_int(int64_t (*fn)(void)) {
	sched_init();
	g_main_int = fn;
	spawn_coro(main_thunk_int, NULL, NULL, true);
	sched_drain();
	return g_exit_code;
}

/* The _args pair is _nil and _int for a main taking the command-line args list, which is
 * stashed beside the function pointer for the thunk to hand on. main owns the list as its
 * by-value parameter, exactly as under zrt_main_run_args, so its own scope exit frees it.
 * There is no Result shape: `zerg` carries a Result main out as an int64 exit code. */
static void (*g_main_args_nil)(zrt_list);
static int64_t (*g_main_args_int)(zrt_list);
static zrt_list g_main_args;

static void main_thunk_args_nil(void *env) {
	(void)env;
	g_main_args_nil(g_main_args);
	g_exit_code = 0;
}

static void main_thunk_args_int(void *env) {
	(void)env;
	g_exit_code = (int)g_main_args_int(g_main_args);
}

int zrt_sched_main_args_nil(void (*fn)(zrt_list), zrt_list args) {
	sched_init();
	g_main_args_nil = fn;
	g_main_args = args;
	spawn_coro(main_thunk_args_nil, NULL, NULL, true);
	sched_drain();
	return g_exit_code;
}

int zrt_sched_main_args_int(int64_t (*fn)(zrt_list), zrt_list args) {
	sched_init();
	g_main_args_int = fn;
	g_main_args = args;
	spawn_coro(main_thunk_args_int, NULL, NULL, true);
	sched_drain();
	return g_exit_code;
}

/* the test-driver body pointer, run as coroutine 0 by zrt_sched_run. */
static void (*g_run_body)(void);

static void run_body_thunk(void *env) {
	(void)env;
	g_run_body();
}

void zrt_sched_run(void (*fn)(void)) {
	sched_init();
	g_run_body = fn;
	spawn_coro(run_body_thunk, NULL, NULL, true);
	sched_drain();
}
