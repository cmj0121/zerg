# The gates: every target in this project that can say no.
#
# They are INCLUDED by the root Makefile rather than run through a sub-make, so there is
# one namespace and one database: `make corpus` works from the root, `make -n corpus`
# shows what it would run, and shell completion offers every name here. CI depends on
# that — it runs the gates as separate parallel jobs, one `run: make <gate>` per step,
# so that a red board says which gate rather than that the board is red.
#
# `make test` runs the lot, in the order LINUX_GATES gives below. `make help gates`
# lists them with the sentence each one is worth.
#
# Two gates are NOT here, and both are on the board: `build` and `lint`. They are verbs
# a person types on their own, so they live beside the other verbs in the root Makefile;
# `make gates` does not care which file a target is written in, only that it is on the
# board and run by CI.
#
# WHAT A GATE OWES: a `# comment` on its own line saying what it holds — that is the
# text `make help gates` prints and the only description a reader gets — a name on
# LINUX_GATES, and a step in .github/workflows/ci.yml in exactly one of its two tiers.
# `make gates` holds all three to each other.

.PHONY: suites test-runner stdlib-test compiler-test install-check examples corpus fixpoint sanitize-conc sanitize-corpus \
	mem-check refuse reject ffi-export ffi-link stop-place oracle lsp editor-align treesitter desugar gates reject-fuzz \
	check-equal fmt-corpus fmt-self fmt-tokens fmt-roundtrip docs-links docs-mirror docs-zerg docs-refused \
	grammar-cites grammar-cited grammar-keywords grammar-mirror refusal-cites docs-repeat generic-walks sha256 layering conformance productions \
	counterexamples behaviour version-check cache-key-check cross error-codes-check seed-gaps lint-check \
	deviation-check marker-codes cname-space elide vectorize nesting \
	chapter-codes method-gaps \
	doc-check doc-serve stmt-walk entry-path examples-index mem-peak release-notes release-sums formula \
	precheck

# The unit suites each subdirectory keeps — the Go seed's, the runtime's C suite — plus the
# examples corpus. It answered to `test` until the board took that name, and `suites` is what
# it holds: four collections of unit tests, none of which is the whole toolchain.
#
# It fans out with an explicit `test` goal rather than through the `$(SUBDIR)` rule's
# `$(MAKECMDGOALS)`, and that is the one line the rename could not be done without: each
# sub-Makefile still calls its own suite `test`, so passing this target's name down would
# ask all three of them for a target none of them has.
suites: examples                # each subdirectory's own unit suite, and the examples corpus
	@for d in $(SUBDIR); do $(MAKE) -C $$d test VERSION=$(VERSION) || exit 1; done

# `zerg test` is the command the tests of this project will eventually be written for, and
# this is the gate on IT rather than on them: a runner that cannot detect a failing test
# reports a green board for a broken program, which is the one failure a test corpus must
# never have. The fixtures are in the script, chosen by failure mode.
test-runner:                    # the test runner can see a test that fails
	$(MAKE) build
	./scripts/test-runner-check.sh

# And the suites written FOR that runner. `test-runner` asks whether the runner can see a
# failure; this asks the standard library the questions, and it is a separate target because
# a red board should say which of the two broke.
#
# THE SUITES ARE BESIDE THE MODULES THEY TEST, which is where docs/runtime/package.md puts a
# white-box test, and this target reads `src/stdlib` for that reason. A test build resolves a
# test file's package the way an import is resolved, so `strings_test.zg` beside `strings.zg`
# is a package of that pair and none of `src/stdlib`'s other seventeen modules is compiled
# with it. They sat under `tests/` for years because that is where they were written; what it
# cost was the white-box position, and a suite that reached its module through `import` could
# ask nothing about a module-private name.
#
# A FLOOR, of the kind `corpus` and `test-runner` carry, and here it is not a formality: a
# `zerg test` over a tree it finds no test in prints `no tests` and EXITS 0. So a walk that
# broke, a directory that moved, or a suite somebody deleted all leave this target green for
# having asked nothing — the one failure a test gate must not have.
STDLIB_TEST_MIN ?= 302

stdlib-test:                    # the standard library's own suites, and a floor under them
	$(MAKE) build
	@# `log`'s claims a suite inside the process cannot make — `fatal` exits, the default stream
	@# is stderr, one line is one write, colour follows the terminal, `ZERG_LOG_LEVEL` names a
	@# level, and the pattern `log` is the tree's reference for is still the shape of its
	@# source. It rides here rather than on the board of its own because it is the same question
	@# this target already asks: does the standard library do what it says.
	./scripts/log-check.sh
	@# ZERO DEPENDENCY, LIKE GO (docs/runtime/ffi.md): the standard library reaches the operating
	@# system through the runtime and never binds a foreign symbol, so no module of it but `ffi`
	@# itself names `"ffi"`. The floor is the modules searched, since an empty glob names nothing.
	@mods="$(filter-out src/stdlib/ffi.zg,$(wildcard src/stdlib/*.zg))"; \
	n=$$(printf '%s\n' $$mods | grep -c '\.zg$$'); \
	[ $$n -ge 10 ] || { echo "stdlib-test: searched $$n stdlib modules for \"ffi\", below the floor of 10"; exit 1; }; \
	bad=$$(grep -l '"ffi"' $$mods); \
	[ -z "$$bad" ] || { echo "stdlib-test: the standard library binds foreign symbols — $$bad imports \"ffi\""; exit 1; }
	@out=$$(./bin/zerg test src/stdlib); status=$$?; \
	printf '%s\n' "$$out"; \
	[ $$status -eq 0 ] || exit 1; \
	n=$$(printf '%s\n' "$$out" | sed -n 's/^\([0-9][0-9]*\) passed,.*/\1/p'); \
	[ -n "$$n" ] && [ $$n -ge $(STDLIB_TEST_MIN) ] || \
		{ echo "stdlib-test: $${n:-no} tests passed, and the floor is $(STDLIB_TEST_MIN) — the gate did not run itself"; exit 1; }

# The compiler library's own suites — the `*_test.zg` beside the files of src/compiler/zerg —
# which nothing ran. They are a target of their own rather than a second walk in `stdlib-test`
# because a red board should say WHICH library broke.
#
# A PACKAGE THAT CANNOT BE BUILT IS A FAILURE HERE, and that is the case this gate was written
# for: `testing` imports `log`, and while a bare name was answered from the whole program the
# compiler's own `Kind.Chan` took `log`'s `Chan(ch)`, so no suite of this library could be
# compiled at all (#195).
#
# The floor is `stdlib-test`'s, for its reason: `zerg test` over a tree with no test in it exits
# with a status of its own, but a suite deleted beside one that stays still passes.
COMPILER_TEST_MIN ?= 32

compiler-test:                  # the compiler library's own suites, and a floor under them
	$(MAKE) build
	@out=$$(./bin/zerg test src/compiler/zerg 2>&1); status=$$?; \
	printf '%s\n' "$$out"; \
	[ $$status -eq 0 ] || exit 1; \
	n=$$(printf '%s\n' "$$out" | sed -n 's/^\([0-9][0-9]*\) passed,.*/\1/p'); \
	[ -n "$$n" ] && [ $$n -ge $(COMPILER_TEST_MIN) ] || \
		{ echo "compiler-test: $${n:-no} tests passed, and the floor is $(COMPILER_TEST_MIN) — the gate did not run itself"; exit 1; }

# `make install` is the first command a user runs and was the one command nothing ran: every
# other gate here uses the compiler out of ./bin, so a broken install was invisible until
# somebody hit it. This does the round trip into a temporary prefix — install, compile and
# RUN with nothing exported, uninstall, look at what is left.
install-check:                  # the installed toolchain works, and uninstall takes it away
	@./scripts/install-check.sh

# The examples are the corpus a reader meets first, so they are built by the compiler that
# SHIPS — `zerg` — and they are RUN, not merely emitted. Until now the seed compiled them
# to C and nothing ever executed the result, so an example could abort on its first line
# and still pass; and the seed is deliberately narrower than the language, which kept the
# corpus inside a subset a reader is not writing in. Note `--emit bin`: `zerg build` alone
# stops at an object file, so a target that omits it links nothing and tests nothing.
#
# `$(MAKE) build` is the dependency, as in `corpus`, `lint` and `fmt-corpus`.
#
# ONE compiler. Two demos used to be built by `zerg0` here, because `zerg` could not build
# them — which made the gate answer a narrower question than its name: two shipped examples
# were provable only by the compiler the README says a reader never meets, and the
# `zerg build …` line in each one's own header answered `NotImplemented` when typed. The
# forms they needed were a named argument and a module-level inferred binding; both examples
# are now written in the language this compiler has, and the seed is off this target.
#
# The list is a GLOB, not names. `examples/1g/private` was absent from the hand-written list
# and so was built by nothing at all — a negative example asserting a refusal this compiler
# does not make, sitting in the tree with no gate to notice. A glob makes a new example
# directory gated the moment it exists, which is the same reason `corpus` names what CANNOT
# pass instead of what can.
#
# The example sources, named once. `examples` inlined these globs and so did the tree-sitter
# gate, which is the `SELF_SRCS` hazard again: a scope written twice goes stale on whichever
# copy the next directory is not added to. The floor a shrinking glob runs into is the
# script's, beside the loop the floor is about.
EXAMPLE_SRCS := examples/[0-9][0-9]_*.zg examples/*/main.zg examples/1g/*/main.zg

# The examples that must be REFUSED, and the sentence they must be refused with. An example
# is a claim about the language, and a NEGATIVE one — this program is not Zerg — is a claim
# a build-and-run loop cannot check: it can only report that the build failed, which is what
# a typo does too. So the refusal is held to what it SAYS and to carrying a place, which is
# the same standard `make reject` holds its own cases to. That gate takes single files from a
# heredoc and this example is a module and an entry, which is why it is checked here.
EXAMPLE_REFUSED ?= examples/1g/private/main.zg examples/1g/privconst/main.zg examples/1g/orphan/main.zg

# The loop itself is scripts/examples-check.sh: the run is compared through
# scripts/lib/runcmp.sh, which a recipe cannot source, and which is where this repository now
# decides what comparing a run means. The two floors and the expected-output rules went with
# it; the two lists stay here because the linter and the tree-sitter gate walk the same glob.
examples:                       # every example builds, runs, and prints what its file says
	$(MAKE) build
	@REFUSED="$(EXAMPLE_REFUSED)" ./scripts/examples-check.sh $(EXAMPLE_SRCS)

# Where the fmt cases live, and a FLOOR under how many of them were checked. Same shape as
# `corpus`: the directory guard below catches an absent submodule, and a checkout that has
# test-data/fmt with two cases in it satisfies every assertion here — `zerg fmt --check` is
# happy with an argument list of two, and the gate says `2 cases are fmt's fixpoint` and
# exits 0.
#
# 24 against the 31 there are today, the same judgement fmt-tokens made with 100 against 137:
# far enough below that retiring or renaming a case is not a chore, far enough above that a
# corpus which lost most of itself cannot pass.
#
# The directory is a variable for the reason reject-fuzz's $CORPUS is one — a floor nobody
# has watched fire is a floor nobody knows works, and watching this one fire means pointing
# the gate at a directory holding fewer cases than test-data/fmt does.
FMT_CORPUS ?= test-data/fmt
FMT_CORPUS_MIN ?= 24

# A FIXPOINT CANNOT SHOW A RULE THAT ONLY ADDS. A formatter that stopped writing F406's blank
# line, or stopped joining a group F403 says fits, still leaves the blank or the joined line an
# author wrote exactly where it is — so a canonical case of either is green on the formatter
# that lost it. Those are held from the input side: `$(FMT_CORPUS)/rewrite/<name>.zg` is a
# source that is NOT canonical, and `<name>.fmt.zg` beside it is what `zerg fmt` must write.
# A pair whose input is already its output is a fixpoint filed in the wrong place, and is
# refused. The floor is the fixpoints' reason: an empty directory satisfies every assertion.
FMT_REWRITE_MIN ?= 2

# `zerg fmt --check` is the tool answering its own question. This target used to copy each
# case to a temp file, format the copy and `cmp` — the Makefile reimplementing in shell
# something the formatter knew and had no way to say. The rewrite pairs are the one place a
# copy is formatted, because what they hold is an output, which `--check` has no way to name.
fmt-corpus:                     # every test-data/fmt case is canonical; every rewrite pair formats to its twin
	$(MAKE) build
	@[ -d $(FMT_CORPUS) ] || { echo "test-data submodule not initialized (git submodule update --init)"; exit 1; }
	@./bin/zerg fmt --check $(FMT_CORPUS)/*.zg || { echo "fmt-corpus: a case is not in canonical form"; exit 1; }
	@n=$$(ls $(FMT_CORPUS)/*.zg | wc -l | tr -d ' '); \
	[ $$n -ge $(FMT_CORPUS_MIN) ] || { echo "fmt-corpus: only $$n cases were checked, and the floor is $(FMT_CORPUS_MIN)"; exit 1; }; \
	echo "fmt-corpus: $$n cases are fmt's fixpoint"
	@tmp=$$(mktemp -d); trap 'rm -rf "$$tmp"' EXIT; n=0; \
	for src in $(FMT_CORPUS)/rewrite/*.zg; do \
		case "$$src" in *.fmt.zg) continue ;; esac; \
		[ -f "$$src" ] || continue; \
		want="$${src%.zg}.fmt.zg"; \
		[ -f "$$want" ] || { echo "fmt-corpus: $$src has no $$want to format to"; exit 1; }; \
		! cmp -s "$$src" "$$want" || { echo "fmt-corpus: $$src is already canonical — a fixpoint belongs in $(FMT_CORPUS)"; exit 1; }; \
		cp "$$src" "$$tmp/case.zg"; \
		./bin/zerg fmt "$$tmp/case.zg" >/dev/null || { echo "fmt-corpus: zerg fmt failed on $$src"; exit 1; }; \
		cmp -s "$$tmp/case.zg" "$$want" || { echo "fmt-corpus: $$src does not format to $$want"; diff "$$want" "$$tmp/case.zg"; exit 1; }; \
		./bin/zerg fmt --check "$$want" || { echo "fmt-corpus: $$want is not fmt's fixpoint"; exit 1; }; \
		n=$$((n + 1)); \
	done; \
	[ $$n -ge $(FMT_REWRITE_MIN) ] || { echo "fmt-corpus: only $$n rewrite pairs were checked, and the floor is $(FMT_REWRITE_MIN)"; exit 1; }; \
	echo "fmt-corpus: $$n rewrite pairs format to their twins"

# The sources this repository WRITES, which no gate covered. That is how three fresh deviations
# landed in one branch: `zerg fmt` would have silently reverted four lines of it. This
# needs no submodule, so it runs everywhere. The set it checks is SELF_TREES, which is
# defined beside `fmt` in the root Makefile because that verb writes what this one reads.
#
# `examples` JOINED THAT SET and immediately had two: the corpus a reader meets first had
# never been handed to the formatter, so `05_bitwise` shipped `0b1100 &0b1010` — the operand
# spacing of a chapter whose subject IS that operator.
#
# TEST-DATA IS NOT IN THE SET, and that is a decision rather than an omission. 93 of the 204
# `codegen` sources are not canonical: their subject is what a program DOES, and a case
# written before a formatting rule landed says what it always said. `test-data/fmt` is the
# corpus whose subject IS the formatting, and `fmt-corpus` holds it. The line above this
# recipe used to say "every Zerg source this repository writes", which is 93 sources wider
# than what runs — and the recipe's own closing line had it right all along.
fmt-self:                       # the compiler, the stdlib and the examples are in canonical form
	$(MAKE) build
	@./bin/zerg fmt --check $(SELF_TREES) \
		|| { echo "fmt-self: a source this repository writes is not in canonical form"; exit 1; }
	@echo "fmt-self: the compiler, the standard library and the examples are fmt's fixpoint"

# A target of its own, and it stays one now that CI runs both: they ask different questions
# of the same cases. `fmt-corpus` asks whether a case is already canonical — a rule that is
# stably wrong passes it — and this asks the property that rule cannot fake, that the token
# stream survives being formatted. It is the gate written to catch `fn main( {` -> `fn main({`.
fmt-tokens:                     # formatting changes spacing, never the token stream
	$(MAKE) build
	@[ -d test-data/fmt ] || { echo "test-data submodule not initialized (git submodule update --init)"; exit 1; }
	@./scripts/fmt-tokens.sh

# The third question about the same cases, and the one that was missing. `fmt-corpus` and
# `fmt-self` ask whether a source is ALREADY canonical, which every rule that does not fire
# on it passes; `fmt-tokens` asks that spacing does not move a token, and turns the F4xx
# REWRITES off to ask it. So the rules that change the code's shape — the only ones that can
# write a form the grammar does not have — were measured by nothing, and F401 turned
# `if s := v { return s }` into `return s if s := v` for months while all three stayed green.
#
# This asks whether the formatter's output is still a PROGRAM. See the script for why the
# question is one-way — if the input parses, the output must — and for the two halves, since
# a module's file is not an entry point and cannot be parsed on its own.
#
# FMT_ROUNDTRIP_MIN is the floor, and the reason is fmt-corpus's: the directory guard below
# catches an ABSENT submodule and nothing else, while a partial or wrong-commit checkout
# leaves test-data/ there with a handful of cases in it and every assertion here satisfied.
# 180 against the 214 measured today.
FMT_ROUNDTRIP_MIN ?= 180

fmt-roundtrip:                  # what the formatter writes, the parser reads
	$(MAKE) build
	@[ -d test-data/fmt ] || { echo "test-data submodule not initialized (git submodule update --init)"; exit 1; }
	@MIN_SOURCES=$(FMT_ROUNDTRIP_MIN) ./scripts/fmt-roundtrip.sh

# The corpus gate lives in scripts/corpus-check.sh, because a recipe cannot source a library
# and two of them now decide what this loop does: scripts/lib/runcmp.sh for what comparing a
# run means, and scripts/lib/ledger.sh for the three clauses a tolerated set is held to.
#
# The skip list moved with it, from a variable here to scripts/corpus-skips.txt, and gained a
# reason per line — the CODE the compiler refuses each case with. This target still needs the
# names, because `sanitize-corpus` below subtracts them from its own sweep, so it reads the
# same file rather than keeping a second copy of the list.
CORPUS_SKIP := $(shell cat scripts/corpus-skips.txt test-data/corpus-skips.txt 2>/dev/null | grep -v '^\#' | cut -f1 | grep .)

corpus:                         # run zerg against the test-data corpus it now owns
	$(MAKE) build
	./scripts/corpus-check.sh

# The compiler compiles itself, so the one program big enough to find a rare emitter path
# is the compiler — and until now nothing compared the two stages `build` already makes.
#
# This is NOT in `make suites`, for the same reason `corpus` is not. `suites` is the fan-out
# over the subdirectories, and each of those suites answers for the code beside it: it
# stays runnable while the whole-program build is in pieces, which is exactly when a unit
# suite is the thing worth having. This target answers for the toolchain as a whole and
# builds the compiler twice from a bare tree, so a compiler mid-rewrite fails it for
# reasons the unit suites have already said more precisely. It takes about five seconds on
# a warm tree and it runs on every pull request, which is where a whole-toolchain gate
# belongs — the argument for it is cheapness plus reach, not habit.
fixpoint:                       # prove the compiler still emits the same C for itself
	./scripts/selfhost-fixpoint.sh

# `corpus` checks what these cases PRINT, which is blind to a coroutine stack freed under a
# live fiber or a channel the scheduler forgot on the way out — the program answers
# correctly and leaves the damage behind. Deliberate rather than in `suites`, again: it
# rebuilds every case against the sanitizers, and on Linux it is the only leak gate the
# concurrency path has (LeakSanitizer does not exist on macOS).
sanitize-conc:                  # run the concurrency corpus under address/UB/leak sanitizers
	$(MAKE) build
	./scripts/sanitize-conc.sh

# `sanitize-conc` is the only leak gate this repository had, and it can only run where
# LeakSanitizer exists — Linux — AND where the private corpus was fetched, which on a fork
# is nowhere. So the whole memory contract was defended on one platform, behind a secret.
#
# This asks a narrower question that needs neither: the same program is run at 5 rounds and
# at 200 against a counting allocator, and the number of allocations still live at exit must
# be the SAME. That is exactly the shape a per-round leak has, it is an exact integer rather
# than an RSS reading, and its programs are written inside the script — so it runs on every
# platform, on every fork, with nothing fetched. What it cannot see is written at the top of
# the script: a leak that is bounded per PROGRAM is invisible to a difference.
# THE OTHER 179. `sanitize-conc` above runs the twenty `conc_*` cases, which is what its name
# says and what its repetitions are for — but those twenty are not where `list`, `str`, `map`
# and `conv` are exercised. The rest of the corpus had never been under a sanitizer at all, and
# the first run of it found sixteen cases leaking, in four classes.
#
# THIS GATE IS THE DEBT, HELD STILL. It is the same script with the same compile and the same
# sanitizers, given the whole corpus and a list of what reports today; the argument for a named
# list rather than a count is in scripts/sanitize-leaks.txt. One schedule and one run each,
# because these are not concurrent programs — repetition buys nothing and the corpus is nine
# times the size.
#
# AND PARALLEL=1. The repetitions were turned off and the load siblings were not: `many` mode
# spawns PARALLEL-1 background instances as CPU pressure to shake out races, which is three
# extra launches of a sanitized binary per case here, buying nothing a single run does not
# already say.
#
# CORPUS_PASS and not a glob, so the five cases waiting on a feature are out for the reason
# `corpus` has them out, and a sixth joining that list does not become a failure here.
# `conc_*` is taken out with a WILDCARD and not a `%` pattern: make's filter-out allows one
# `%` per pattern, so `%/conc_%` matches nothing and silently filtered nobody — the first run
# of this gate measured 199 cases and reported it as a success.
SANITIZE_CORPUS_CASES := $(filter-out $(wildcard test-data/codegen/conc_*.zg) $(addprefix test-data/codegen/,$(addsuffix .zg,$(CORPUS_SKIP))),$(wildcard test-data/codegen/*.zg))

sanitize-corpus:                # the rest of the corpus under the sanitizers, against a named list
	$(MAKE) build
	@GATE=sanitize-corpus CORPUS="the codegen corpus" \
		CASES="$(SANITIZE_CORPUS_CASES)" \
		KNOWN="scripts/sanitize-leaks.txt test-data/sanitize-leaks.txt" \
		MIN_CASES=150 SCHEDULES=1 RUNS=1 PARALLEL=1 ./scripts/sanitize-conc.sh

mem-check:                      # a value that outlives its scope, counted rather than estimated
	$(MAKE) build
	./scripts/mem-check.sh

# Every other gate here asks what the toolchain BUILDS. This one asks what it turns away,
# and the property it pins is not that a bad program fails — it always did — but WHO says
# so. A program the compiler emits anyway reaches cc, which reports a real error against
# generated C in .zerg-cache, at a line the programmer cannot open. That regresses silently,
# because the case still "fails". Not in `suites` for the same reason `corpus` is not: it
# needs the whole toolchain, both compilers, built.
refuse:                         # every program that must be turned away, is — by the compiler
	$(MAKE) build
	./scripts/refuse-check.sh

# `refuse` asks about forms this compiler has not built; this one asks about programs that
# are not Zerg, and the difference is a lifetime. A refusal disappears when the feature
# lands. A rejection is the LANGUAGE's answer and never does — so the two lists stay
# apart, or neither reads as a contract.
#
# It exists because every other gate here only ever compiles WELL-FORMED programs, and the
# whole class of ill-formed ones was therefore invisible: the self-hosting compiler shipped
# without the seed's semantic analysis, and nothing in ten targets could see it.
reject:                         # every program that is not Zerg is rejected — by the compiler
	$(MAKE) build
	./scripts/reject-check.sh

# The one gate that hands the compiler's output to a C program a person wrote. `--emit lib`
# writes a header beside the object (docs/runtime/ffi.md), and nothing else here compiles C
# that includes one: a prototype that disagreed with the object's definition would pass every
# other gate and fail the first C caller. It also holds the other half of that promise — the
# `pub` declarations the header leaves out are reported, and the library still builds.
ffi-export:                     # a C file includes a --emit lib header, links, and runs
	$(MAKE) build
	./scripts/ffi-export-check.sh

# The import edge's other half: a binding names symbols, and the BUILD names the library that
# provides them (docs/runtime/ffi.md, "Linking a C library"). A vendored `.c`, `-L`/`-l` against
# a library the gate builds, both ways a link fails, and the chapter's own sqlite program.
ffi-link:                       # zerg build links the C libraries a foreign binding calls
	$(MAKE) build
	./scripts/ffi-link-check.sh

# The place a stop names is the one runtime answer no golden can hold: a golden records text and
# a build chooses the path, so `run_stderr` (scripts/lib/runcmp.sh) reads past it everywhere else.
# This is where it is read. Each case holds a second statement the answer could wrongly be.
stop-place:                     # a stop names the .zg statement, and -g resolves a Zerg line
	$(MAKE) build
	./scripts/stop-place-check.sh

# `reject` makes the seed the oracle for programs that must be turned away. This asks the
# same question about programs that must be ACCEPTED: two compilers of one language may not
# disagree about what a valid program prints.
#
# Nothing else could see that class. `build` needs only that the compiler compile itself,
# and its own source does not write every form; `examples` gates on the exit status, which
# a wrong number leaves at 0; the corpus is compiled by `zerg` alone. `int("42")` printed a
# POINTER for a whole release under a full board of green gates.
oracle:                         # the seed and the shipping compiler agree about a valid program
	$(MAKE) build
	@./scripts/oracle-check.sh examples/[0-9][0-9]_*.zg $$(ls test-data/codegen/*.zg 2>/dev/null)

# `oracle` compares two COMPILERS on one program. This compares two PROGRAMS on one
# compiler: a source as written, and the same source with its sugar undone.
#
# GRAMMAR defines `return x if c`, a while-`for` and a range-`for` as something else, and
# the emitter lowers each surface form directly — so the core form those definitions name
# goes down a different path, and no gate compared the two paths. `zerg desugar` writes the
# core form and this builds and runs both. The corpus is the input, so the gate grows with
# the corpus rather than when somebody remembers to extend it.
#
# The floor is what makes the run mean something: every assertion inside is "these two
# agree", which an empty list satisfies. It sits above what the examples and the codegen
# corpus hold together, so the behaviour corpus going missing is a failure and not a smaller
# green.
#
# `test-data/behaviour` is read because it is a program per GRAMMAR production that runs and
# prints, so a sugar form has one like any other form does. Its sibling
# `test-data/productions` is not: a production sample is script-mode statements, which a build
# treats as a nop, so both spellings would print nothing and agree about it.
DESUGAR_MIN ?= 400

# The language server has no analysis of its own — every answer it gives is a call into the
# compiler's own `pub` surface — so the way it goes wrong is by growing one. This drives a
# REAL session over stdio and holds what it publishes to what `zerg build` and `zerg lint`
# say about the same file, which is `oracle`'s argument applied to the second front end.
#
# It is also the only thing in this tree that exercises the wire: Content-Length framing, a
# request/response loop over a stream that does not end, and a reply for every id.
LSP_MIN ?= 20

lsp:                            # the language server says what the compiler says
	$(MAKE) build
	@MIN_SESSIONS=$(LSP_MIN) ./scripts/lsp-check.sh examples/[0-9][0-9]_*.zg $$(ls test-data/codegen/*.zg 2>/dev/null | head -40)

# An editor file is the one place a language fact is REPEATED rather than asked for, so it
# is the one place that needs a diff rather than a call. Two facts today: the reserved-word
# list, and which character an indent is.
editor-align:                   # no editor file states a language fact the compiler denies
	$(MAKE) build
	@./scripts/editor-align.sh

# The one gate here that does NOT ask the compiler. `editors/tree-sitter-zerg` is a second
# implementation of GRAMMAR, so there is nothing to diff it against — what it is held to is a
# corpus: every `.zg` file in the tree must parse with no ERROR and no MISSING node. The
# script says at length why that is weaker than everything else on this board.
#
# It needs the tree-sitter CLI, and therefore node, which is a developer's tool and not a
# dependency of this language. A machine without it SKIPS: the toolchain does not need the
# parser to build, and a gate that goes red over a missing editor tool teaches people to stop
# reading the board.
treesitter:                     # the tree-sitter grammar reads every Zerg file in the tree
	# THE LIST IS FOUND, NOT WRITTEN. It used to be four globs — SELF_SRCS, EXAMPLE_SRCS,
	# codegen and fmt — which came to 347 of the 769 `.zg` files in the tree, while the line
	# above this recipe said "every Zerg file in the tree". Everything left out parses: the
	# 175 behaviour cases, the 175 production cases, desugar, parser, lexer, and the example
	# MODULE files that `EXAMPLE_SRCS` skips because it takes entries only.
	#
	# TWO DIRECTORIES ARE EXCLUDED BY NAME, and both for the same reason: they deliberately
	# hold what this compiler will not read. `counterexamples` is programs GRAMMAR does not
	# derive. `conformance` holds forms refused BY NAME — its `g04_expressions` is `E9010`,
	# `g07_types` is `E2011` — and a grammar that read them
	# would be the defect. The gate's own sentence is "the grammar cannot read files the
	# compiler CAN", so a file the compiler cannot read is outside the claim.
	#
	# `find` and not a glob, so a corpus directory added tomorrow is covered the day it
	# appears rather than on the day somebody remembers this line.
	@./scripts/treesitter-check.sh $$(find src examples test-data -name '*.zg' \
		-not -path 'test-data/counterexamples/*' \
		-not -path 'test-data/conformance/*' | sort)

desugar:                        # a program and the same program desugared do the same thing
	$(MAKE) build
	@MIN_COMPARED=$(DESUGAR_MIN) ./scripts/desugar-check.sh examples/[0-9][0-9]_*.zg $$(ls test-data/codegen/*.zg 2>/dev/null) $$(ls test-data/desugar/*.zg 2>/dev/null | grep -v '\.core\.zg$$') $$(ls test-data/behaviour/*.zg 2>/dev/null)
	@./scripts/desugar-golden.sh

# Three places a gate has to appear before it protects anything: the makefiles, the board,
# and the workflow. Nine were on fewer than three when this was written, and the first of
# those three is now two files — this one and the root Makefile, where `build` and `lint`
# live. The script follows the root Makefile's `include` lines rather than being told.
gates:                          # every gate is on the board, and the board is run by CI
	./scripts/gates-check.sh

# `version-check` sits straight after `build` because it reads bin/ rather than filling it.
LINUX_GATES ?= build version-check suites test-runner stdlib-test compiler-test examples corpus desugar lsp editor-align treesitter install-check refuse reject nesting ffi-export ffi-link stop-place oracle reject-fuzz check-equal fmt-corpus fmt-tokens fmt-roundtrip fmt-self lint lint-check doc-check doc-serve fixpoint docs-links docs-mirror docs-repeat docs-zerg docs-refused generic-walks grammar-cites grammar-cited grammar-keywords grammar-mirror refusal-cites layering stmt-walk cname-space elide vectorize dead-code entry-path examples-index conformance productions counterexamples behaviour error-codes-check seed-gaps deviation-check marker-codes chapter-codes method-gaps build-deps-check cache-key-check cross sha256 gates mem-check mem-peak release-notes release-sums formula sanitize-conc sanitize-corpus

# THE GATES A PULL REQUEST DOES NOT WAIT FOR. Each costs minutes on a CI runner, and together
# they held every pull request for most of an hour; they run in ci.yml's release tier instead —
# on the tag, on a `workflow_dispatch` and nightly on `main` — and `make <gate>` asks any of
# them locally. A change to what one of them measures is checked with
# `gh workflow run ci.yml --ref <branch>` before it merges, since its pull request will not.
#
# The list is not a choice made here either: `make gates` holds it to the gates the workflow's
# release-tier jobs run, in both directions, and every other gate on the board to the PR tier.
RELEASE_GATES ?= desugar lsp oracle behaviour entry-path reject-fuzz mem-peak

# THE GATES CI TURNS A PULL REQUEST AWAY ON THAT NEED NO BOARD, asked before pushing rather
# than answered forty minutes after. `lint` asks nothing about layout and nothing about the
# error catalogue, so a change green under `make build` and `make lint` was still refused by
# `fmt-self` or `error-codes-check` — and that is what most red pull requests were.
#
# THE SET IS CI'S AND NOT A CHOICE MADE HERE: every gate the workflow runs in a job that sets
# up no toolchain, and `fmt-self` and `cname-space`: each reads only sources through the
# `bin/zerg` that `fmt-self` builds anyway, in seconds, yet CI asks it only after the long
# bootstrap job. `make gates` holds this list to the workflow, so a step added to those jobs
# is added here or excused there with its reason.
#
# It is NOT on the board: every name in it already is, and a board that ran it would ask each
# of them twice. Each gate prints its own OK or FAIL, a failing one prints what it said, and
# all of them run, so one run shows every failure.
PRECHECK_GATES ?= fmt-self error-codes-check docs-links docs-mirror grammar-cites grammar-cited generic-walks docs-repeat refusal-cites grammar-mirror grammar-keywords layering stmt-walk cname-space dead-code examples-index release-notes release-sums formula seed-gaps deviation-check marker-codes chapter-codes method-gaps gates

precheck:                       # the fast gates CI turns a pull request away on, before pushing
	@fail=""; for t in $(PRECHECK_GATES); do \
		if out=$$($(MAKE) --no-print-directory $$t 2>&1); then printf '%-20s OK\n' $$t; \
		else printf '%-20s FAIL\n' $$t; printf '%s\n' "$$out" | sed 's/^/    /'; fail="$$fail $$t"; fi; \
	done; \
	[ -z "$$fail" ] || { echo "precheck: failed —$$fail"; exit 1; }; \
	echo "precheck: $(words $(PRECHECK_GATES)) gates green"

# The dead-code questions `zerg lint` cannot be asked, because neither is a question about one
# program: a `pub` function of the COMPILER that nothing in the compiler calls, and a script
# under `scripts/` that no makefile, workflow, script or document names. The stdlib is not
# swept — it is a library, and a library's exports answer to callers this repository does not
# contain. The script carries the argument for both.
dead-code:                      # what is written here and reached by nothing
	./scripts/dead-code-check.sh

# `reject` holds the mistakes somebody thought of; this holds the ones nobody did. It takes
# the corpus's WELL-FORMED programs, breaks each in a way the language has a rule about,
# and holds the result to the standing contract — refused by the compiler, never by cc. It
# found two things on its first run: an enum payload whose type was not a type name, and
# how many refusals still carry no position.
reject-fuzz:                    # break the corpus's working programs and hold the contract
	$(MAKE) build
	@[ -d test-data/codegen ] || { echo "test-data submodule not initialized (git submodule update --init)"; exit 1; }
	./scripts/reject-fuzz.sh

# `--emit check` is the same walk as `--emit c` with the C dropped instead of accumulated,
# and this is the gate that says so. It is not a speed gate: the failure worth guarding
# against is a check that finds LESS than the build finds, because that is an editor
# painting a clean buffer for a file which will not compile — the one bug the language
# server already had once. Same corpus, same mutations, byte-for-byte the same report.
check-equal:                    # the check stage finds exactly what the build finds
	$(MAKE) build
	@[ -d test-data/codegen ] || { echo "test-data submodule not initialized (git submodule update --init)"; exit 1; }
	./scripts/check-equal.sh

docs-links:                     # every docs path resolves, and every `#fragment` names a heading
	./scripts/docs-links.sh

docs-mirror:                    # a page and its zh-TW twin are the same document
	./scripts/docs-mirror.sh

# docs-mirror's blind spot, and the reason this exists. It compares the LANGUAGE of a fence
# between a page and its twin, so a diagram tagged ` ```zerg ` in both is a pair that matches
# and a claim that is false — 21 of the 30 in the English chapters were exactly that. The only
# reader that can tell is the compiler, so this asks it.
docs-zerg:                      # every ```zerg block in the docs is a program that compiles
	$(MAKE) build
	./scripts/docs-zerg.sh

# docs-zerg's third tag. ` ```zerg ` says the block compiles and ` ```text ` says nothing at
# all; a marker beside an unbuilt form wants the one in between — a program, and the refusal
# it earns. The code rides on the fence, so the claim cannot come apart from the sample.
#
# It exists because `docs/core/specs.md` carried a `[not yet]` whose four sentences were each
# false for two releases, and every gate passed it: the code it quoted still existed, the
# inventory agreed with the catalogue, and the translation said the same wrong thing. Nothing
# ran the program, because the program was prose.
docs-refused:                   # every ```refused block is turned away with the code it names
	$(MAKE) build
	./scripts/docs-refused.sh

# docs-links's sibling, for the other half of the specification. It builds nothing and reads
# no binary: a citation is text, and whether it resolves is a fact about the tree.
grammar-cites:                  # every GRAMMAR citation the repo makes must resolve
	./scripts/grammar-cites.sh

# AND THE OTHER DIRECTION, which nothing asked until #116: `grammar-cites` can be green over a
# handful of citations, so it says every anchor resolves and nothing about whether a form has
# one. A reader who meets a production should be able to find the chapter that explains it —
# the same shape `chapter-codes` gives an error code.
#
# ITS NUMBER IS A FLOOR AND THE SCRIPT SAYS SO. It reads the anchor, not the paragraph, and a
# pass that scattered anchors into the nearest paragraph would turn it green while saying
# nothing. What keeps it honest is the rule the pass follows, which is written in the script.
grammar-cited:                  # every production a reader writes is named by a chapter
	./scripts/grammar-cited-check.sh

# `docs-mirror` holds a page to its translation by SHAPE, and a paragraph is the unit that shape
# cannot see: repeated inside a section, it changes no count the mirror compares. This asks the
# narrower question that needs no translation to survive anything — a paragraph against itself.
docs-repeat:                    # no paragraph of prose is written twice in one document
	./scripts/docs-repeat.sh

# What the solver takes a type APART into, the substituter has to put BACK. A shape either walk
# does not name is a specialization that keeps the type parameter it has just decided — and both
# halves of that have happened, days apart, each with a diagnostic naming a parameter it had
# already solved. They are held to EACH OTHER, so no list of shapes is maintained anywhere.
generic-walks:                  # gen_parts and subst_ty answer the same set of shapes
	./scripts/generic-walks-check.sh

# The third direction, and the one neither of the two above could ask. `grammar-cites` holds a
# citation to a real production and `grammar-cited` holds a production to being cited; both read
# the DOCS. This reads the COMPILER: a refusal has to say where the form it turns away is
# specified, which is what makes "a production that runs and still has a form inside it refused
# by name" a number rather than a sweep by hand.
refusal-cites:                  # every `NotImplemented:` names where its form is specified
	./scripts/refusal-cites-check.sh

# The one thing in this tree with an OUTSIDE authority. `make oracle` is no use for a hash:
# both compilers would run the same Zerg source, so a wrong rotation is wrong identically on
# both sides and the comparison stays green. FIPS 180-4's vectors and the system tool are
# where the right answer comes from.
sha256:                         # the pure-Zerg digest is the digest everyone else computes
	$(MAKE) build
	./scripts/sha256-check.sh

# Two claims no test can reach, because both are about what the code MAY REACH rather than
# what it does: the parser builds the AST from tokens alone, and inference runs bottom-up
# over four named carve-outs. A compiler that broke either one passes every test it has,
# until the day somebody formats a file with an undefined name in it.
layering:                       # each stage knows only what it is allowed to know
	./scripts/layering-check.sh

# The block form with no keyword in front of it, and therefore the arm a hand-written match
# forgets. Ten walks across three files had, and what fell out was a legal program refused
# with an untrue reason, two rules that never fired, a linter finding about correct code, and
# two escapes to cc. Every one was one arm; finding them was the work, so the rule is written
# down here rather than left to the next reader to rediscover.
stmt-walk:                      # a walk that reaches into a block reaches into a bare one
	./scripts/stmt-walk-check.sh

# `reject` sends a program past the nesting bound and the parser refuses it; nothing sent one AT
# the bound, where every later walk runs too. Nested calls accepted by the parser overflowed the
# emitter on an 8 MB stack, and macOS make raises the stack for its recipes, so the script sets
# the 8 MB itself and derives each shape's deepest accepted depth from the compiler. A walk can
# also answer right and slowly (#519), so each deepest case is checked within a time ceiling.
nesting:                        # every shape nested as deep as the bound allows checks in time, builds and runs on an 8 MB stack
	$(MAKE) build
	./scripts/nesting-check.sh

# A declaration is `zg_<name>` in C, and that is the `--emit lib` ABI; a name the emitter makes for
# itself is `zgh_`, through one function. A generated `zg_render_Foo` met a `fn render_Foo` and cc
# refused generated C (#489). The compiler's own lexer reads the sources, and a nested fixture holds
# a generated name to linear growth: no test sees either until a program picks the name or the depth.
cname-space:                    # a `zg_` name is the program's own; a generated one is `zgh_`, linear in its key
	$(MAKE) build
	./scripts/cname-space-check.sh

# A counted loop drops the `xs[i]` checks it can prove and no others: a dot product's guarded
# loop is read in the C it emits, and every near miss to the proof must still raise IndexError.
elide:                          # a counted loop drops only the index checks it proves
	$(MAKE) build
	./scripts/elide-check.sh

# Zerg has no vector type: a loop is vectorized by cc, as the same loop in C is. A dot product's
# guarded loop is read in the C it emits, and timed in one `--release` program against its C twin.
vectorize:                      # a --release dot product calls nothing per element and runs at the speed of its C twin
	$(MAKE) build
	./scripts/vectorize-check.sh

# Thirty-three example programs sat here and no document linked to any of them; `examples/README.md`
# is the door now, and an index of forty-six names is a list written twice. This is the direction
# the drift goes — somebody adds an example, the glob starts building it, and nothing reminds them
# to write a line about it. `docs-links` cannot see it: an example nobody cites is invisible to a
# gate that asks whether a citation resolves.
examples-index:                 # every example the gate builds is named in the index a reader opens
	./scripts/examples-index-check.sh

# The compiler's own footprint. Nothing else on this board can see it: `mem-check` is about a
# value outliving the scope that made it. Building the compiler with itself once peaked at
# 2.4 GB to produce 3.6 MB of C, and it was rediscovered by hand twice, months apart. The
# ceiling is a REGRESSION ALARM and not a target — it sits above what a healthy build costs
# (89 MB today) and below what the quadratic accumulation cost (355 MB on the same command).
MEM_PEAK_MAX_MB ?= 320
mem-peak:                       # the compiler emits its own C under a memory ceiling
	$(MAKE) build
	MEM_PEAK_MAX_MB=$(MEM_PEAK_MAX_MB) ./scripts/mem-peak-check.sh

# The body of a GitHub release is rendered from CHANGELOG.md's section for the version in
# VERSION, and a script that runs only on a tag is a script whose first run is the day it must
# not fail. What this asserts is the invariant behind it: THE CHANGELOG HAS A SECTION FOR THE
# VERSION THIS BUILD REPORTS. A heading that drifts, or a VERSION bumped without an entry
# written, turns this red on the commit that did it rather than on release day.
release-notes:                  # the changelog has a section for the version being built
	@./scripts/release-notes.sh >/dev/null
	@echo "release-notes: CHANGELOG.md has a section for $$(cat VERSION), and the notes it links are there"

# AND THE STEP THAT ASSEMBLES THE RELEASE, which is the other thing that runs once a year. Three
# runners each write a `SHA256SUMS` beside their own tarball, and the publish job used to collect
# them with `merge-multiple: true` — which flattens three directories into one, where three files
# of that NAME overwrite each other. The published file named one platform, a different one each
# release, and `sha256sum -c SHA256SUMS` passed beside it because it verifies the tarball the file
# names: a true check over a population of one (#167).
#
# `make release` could not see it. It builds and smoke-tests ONE tarball on ONE machine, so the
# step where three become one had no gate — the collision needs three artifacts at once, which
# happens only on a tag. The script below makes three out of `dd` and a tar and runs the real
# assembly on them, in both directions: the fixed layout has to pass, and the layout that shipped
# has to be refused.
release-sums:                   # the release's SHA256SUMS covers every tarball it publishes
	./scripts/release-sums-check.sh

# AND THE OTHER WAY IN. The release publishes three native tarballs and none of them is
# darwin/x86_64, so `Formula/zerg.rb` is not a convenience beside them — it is the platform they
# do not reach, and it builds from source for exactly that reason. Its own comment says updating
# its two lines is part of cutting a release; that instruction was followed once, and 0.2.0,
# 0.3.0 and 0.4.0 all shipped with the formula still installing v0.1.0.
#
# What is asserted is the weakest thing that would have caught it. A source tarball has no
# sha256 until its tag exists, so the formula is REQUIRED to be one release behind between the
# version bump and the tag — holding it to VERSION would paint that window red for a rule the
# window cannot obey. One release of lag is allowed here; two is not.
formula:                        # the Homebrew formula installs a version this project released
	./scripts/formula-check.sh

# `zerg build src/…/zergc.zg` and `zerg build /abs/…/zergc.zg` are one program, and nothing
# about it changed between the two commands — only the string a person typed. The C used to
# differ by 450 KB with the module tags shifted, because a module's identity is the directory
# it was read from and `c_mod_tag` sorts those to number them. Nothing else on this board asks
# whether the output depends on how the build was INVOKED.
entry-path:                     # the same program, however its entry was spelled
	$(MAKE) build
	./scripts/entry-path-check.sh

# test-data/conformance is one file per GRAMMAR chapter and NOTHING RAN IT: twelve files,
# 375 lines, named in no runner and no test, and eleven of the twelve did not build the day
# this target was added. A corpus written to say "this is the language" was saying it to
# nobody. What it asserts, and why these files cannot be run-and-compared the way `corpus`
# does it, are set out in the script.
conformance:                    # every GRAMMAR chapter is read, or refused by name
	$(MAKE) build
	./scripts/conformance-check.sh

# `conformance` claims the sentence below and cannot deliver it: a chapter file stops at its
# FIRST refusal, so twelve files measure at most twelve of GRAMMAR's 171 productions — two
# of them were masking `mut &` and `unsafe fn`, forms that gate had never once put to the
# compiler. The unit here is the PRODUCTION: one sample each, one per file, so a refusal
# costs the one form it is about. Coverage is asserted, not assumed.
productions:                    # every GRAMMAR production is read, or refused by name
	$(MAKE) build
	./scripts/productions-check.sh

# Every gate above asks the compiler about programs that ARE Zerg, so none of them can see
# an OVER-ACCEPTANCE. That blind spot held a 1-tuple `(1, )`, a trailing comma in four
# bracket kinds, `0x_1F`, an unparenthesised `{`-opening head, `?? raise … if`, and a comma
# that was simply optional in nine readers — each accepted in silence, under a full board.
counterexamples:                # a program GRAMMAR does not derive must be refused
	$(MAKE) build
	./scripts/counterexample-check.sh

# The third question about a production, and the one the other two say out loud they do not
# answer. `productions` samples every form at the AST stage — read, or refused by name — and
# `counterexamples` breaks each form to check the refusal holds. Neither runs anything, so a
# form could parse, be counted as covered, and be unbuilt past the parse. This is the half
# that runs it.
behaviour:                      # every form this compiler builds has a program that runs it
	$(MAKE) build
	./scripts/behaviour-check.sh

# A reserved word no production uses is a word nobody can write and every lexer refuses as a
# name — which is what `package` was for years. It is grammar-cites reversed: not "does every
# citation resolve" but "does every keyword get reached".
grammar-keywords:               # every reserved word is reached by the grammar that reserves it
	./scripts/grammar-keywords.sh

# The productions on docs/surface/grammar.md are a SECOND COPY of GRAMMAR's, and its zh-TW
# twin a third. This is what holds the copies to the original; the page may abbreviate with
# `…`, and may not say something else. Three had already drifted when it was written.
grammar-mirror:                 # the prose companion still says what GRAMMAR says
	./scripts/grammar-mirror.sh

# No `$(MAKE) build` above the recipe, unlike almost everything else here, and that is the
# one thing about this target worth knowing from the Makefile: it reads bin/ instead of
# filling it, so it must be run after a build rather than instead of one. What it compares
# and why nothing else can see it are set out in the script.
version-check:                  # VERSION, the generated source, both compilers and the READMEs agree
	./scripts/version-check.sh

build-deps-check:               # `bin/zerg` is rebuilt for every file that can change it
	./scripts/build-deps-check.sh

cache-key-check:                # the build cache names the compiler that filled it
	./scripts/cache-key-check.sh

# A build for a platform that is not the host, read back by `file`: the other architecture of
# the host's system, beside a host build in the same cache. It reads bin/ like the two above,
# and it needs that platform's C compiler — clang on macOS, `gcc-aarch64-linux-gnu` on Linux.
cross:                          # `zerg build --target` builds a binary for another platform
	./scripts/cross-check.sh

error-codes-check:              # every error code is reported once, asserted, and listed
	./scripts/error-codes-check.sh

# What the 0.2.0 criterion is, as a gate rather than a promise (#52). A `[deviation]` is the
# specification saying the compiler does something else and we know — and the failure mode
# this guards is not the marker, it is the SILENCE: "no deviations" met by deleting markers
# rather than by fixing compilers. So a marker that is not on the inherited list must name an
# issue, and an inherited entry whose marker is gone must come off the list.
deviation-check:                # every deviation names a ticket, and the inherited list is honest
	./scripts/deviation-check.sh

# The other direction of the same idea, and the other marker. A `[deviation]` owes a ticket
# because somebody must be accountable for a document that is knowingly wrong; a `[not yet]`
# owes an ERROR CODE, because the standing rule it leans on — the form is refused by name —
# is a claim about the compiler that nothing else can reach from the documents' side.
marker-codes:                   # every `[not yet]` names the rule that refuses it
	./scripts/marker-codes-check.sh

chapter-codes:                  # every unbuilt form is named where its readers are, not only in the catalogue
	./scripts/chapter-codes-check.sh

# `chapter-codes` asks whether a live `E9xxx` is quoted in some chapter; it cannot ask WHICH
# FORMS that code covers, because the answer is a list of method names hard-coded in emit.zg.
# Each such list is a second copy of a chapter's `[not yet]` marker. This holds the copies to
# each other, in both directions, using the compiler's own sentence as the needle so there is
# no third place to write the fact down (#74).
#
# HOW MANY LISTS THERE ARE IS NOT WRITTEN HERE. It was, and it said two while the gate printed
# three on every run from the day `E9056` split — a header stating a count its own gate
# contradicts out loud. The gate discovers the lists; it does not check a number against this
# comment, and one more split makes it four.
method-gaps:                    # a method the compiler calls unbuilt is one a chapter promises
	./scripts/method-gaps-check.sh

seed-gaps:                      # the seed's gap list says the same thing in both languages
	./scripts/seed-gaps-check.sh

# `lint` asks whether the compiler is clean, and it is — which is exactly why it cannot tell a
# rule that finds nothing from a rule that is gone. This one makes every rule fire.
lint-check:                     # every linter rule has a program that makes it fire
	$(MAKE) build
	./scripts/lint-check.sh

# `zerg doc` reads the source and prints what a module exposes, and for its first release
# nothing measured it. The direction it fails in is the reason this is a gate rather than a
# test: a declaration it quietly leaves out makes the documentation look MORE complete than
# it is, and a reader cannot tell that from a module with nothing else in it. So the `pub`
# declarations in the SOURCE are compared by name against the ones in the DOCUMENT, module by
# module; the undocumented ones are counted and the number pinned; and every comment-
# attachment rule gets a fixture case of its own, because two of them were wrong once with
# no gate able to see it.
#
# AND EVERY EXAMPLE IS RUN, by `zerg doc --check` itself: each ` ```zerg ` fence in any comment
# of any standard library module is built and run, and what it prints is held to the
# ` ```output ` fence beside it. The modules are the command's own index, not a list here, so
# a module that gains an example is covered the day it does.
doc-check:                      # the document is every exposed declaration, and every example runs
	$(MAKE) build
	./scripts/doc-check.sh

# `zerg doc --serve` against the files `zerg doc --html` writes: every file, by its name, served
# byte for byte, and the few rules of the HTTP around them — 404, 405, HEAD, 400, and a 500 for
# a page that cannot be rendered that leaves the server serving. The server runs in the
# background on a port the kernel picks, and every wait on it is bounded.
doc-serve:                      # `doc --serve` answers each path with the bytes `--html` writes
	$(MAKE) build
	./scripts/doc-serve.sh
