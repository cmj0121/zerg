# The verbs. Everything a person types to build, run, install or clean this toolchain is
# in this file; every target that can say NO — the gates — is in mk/gates.mk.
#
# It is `include` and not a sub-make, so the two files are ONE database: `make corpus`
# works from here, `make -n corpus` shows what it would run, and shell completion offers
# every name in both. CI depends on that, because it names the gates individually.
#
# `build` and `lint` are the exception in each direction: both are on the board of gates
# and both are verbs a person types on their own, so they are written here.
SUBDIR := editors src/bootstrap src/runtime

# The self-hosting compiler is `zerg`; the Go seed that builds it is `zerg0`. Both
# resolve `import` themselves, so each needs only an entry file.
#
# The `zerg` that ships is compiled BY zerg, not by the seed: the seed only has to produce
# a good-enough intermediate, which then builds the real one. The seed builds it from
# ZERG_SEED_ENTRY — the compiler without `doc --serve`, whose `net` the seed cannot compile —
# and that intermediate builds ZERG_ENTRY. That keeps the seed off the
# delivery path, and it means every build exercises the self-host path rather than leaving
# it to a separate command nobody runs.
ZERG_ENTRY := src/compiler/zergc.zg
ZERG_SEED_ENTRY := src/compiler/zergc_seed.zg
ZERG_STAGE1 := ./bin/.zerg-stage1

# VERSION is the toolchain's version and the repo's VERSION file is the only place it is
# written. Everything downstream is derived: the seed takes it through -ldflags, the shipping
# compiler takes it through a generated src/compiler/zerg/version.zg, and `make version-check`
# holds all three to each other.
#
# It is a file rather than a variable here because a version is also read by things that are
# not make — a release script, a packager, a person — and `cat VERSION` is an interface all of
# them already have. That is also why it holds a bare number and no comments.
#
# `tr`, not `cat`, and it is the same `tr` gen-version.sh and version-check.sh read the file
# with. One tolerance shared by three readers, because two tolerances is a file that passes
# the gate and breaks the build: `cat` keeps a leading space, which reaches the fan-out below
# as `VERSION=  0.1.0` — an EMPTY version for the sub-make, silently falling the seed back to
# 0.0.0-dev, and `0.1.0` left over as a goal make has no rule for. A leading space is exactly
# what pre-commit's trailing-whitespace hook does not look at.
VERSION := $(shell tr -d ' \t\n\r' <VERSION)

# JOBS is how many units the self-hosted compiler builds at once.
JOBS ?= 4

GATES_MK := mk/gates.mk

# `make help gates` — the word after `help` is a TOPIC and not a second goal, and make has
# no notion of that. Left alone it would build `help` and then RUN the gate called `gates`;
# defining the topic as a no-op instead collides with the real target and make says so out
# loud. So a help run that names a topic leaves the gate file out of the parse, which is the
# one thing that makes the name free. Nothing else is affected — with any other first goal
# the include below is the ordinary one, and that is what `make -n` and shell completion
# see. Only the topics listed here are treated this way; `make help build` is two goals and
# help says it has no such topic.
HELP_TOPICS := gates verbs
HELP_TOPIC := $(if $(filter help,$(firstword $(MAKECMDGOALS))),$(word 2,$(MAKECMDGOALS)))

ifeq ($(filter $(HELP_TOPIC),$(HELP_TOPICS)),)
include $(GATES_MK)
else
.PHONY: $(HELP_TOPIC)
$(HELP_TOPIC): help
	@:
endif

.PHONY: all test clean run build build-deps install install-editors uninstall uninstall-editors upgrade linux-ci lint fmt help release release-tarball release-smoke $(SUBDIR)

all: build                      # default action
	@[ -f .git/hooks/pre-commit ] || pre-commit install --install-hooks
	@git config commit.template .git-commit-template

clean: $(SUBDIR)                # clean-up environment
	@find . -name '*.sw[po]' -delete
	@rm -rf bin/examples
	@rm -f bin/zerg bin/zerg.c bin/.zerg-stage1 bin/.zerg-stage1.c
	@rm -rf .zerg-cache

# A PLACEHOLDER, and deliberately one. `run` is one of the three verbs this Makefile is meant
# to be readable through, and until there is something for it to run it does nothing rather
# than something wrong: it used to depend on $(SUBDIR), which reached the bootstrap
# Makefile's own `run` and executed ZERG0 — the seed a reader is told they never meet — then
# exited 0 on the seed's own usage error.
#
# What it is waiting for is `zerg run`, the build-then-execute subcommand this toolchain does
# not have. When that lands this becomes one line; until then a verb that does nothing is
# honest and a verb that runs the wrong program is not.
run:                            # run in the local environment (not yet built)
	@echo 'make run: nothing to run yet — the `zerg run` subcommand is not built'

# WHAT CAN CHANGE `bin/zerg`, and nothing else may be left out of this list. Thirty-one gates
# begin by rebuilding the toolchain, and a no-op rebuild is 19s here, so a third of the board's
# wall clock was spent recompiling a tree that had not changed (#84). What makes that safe to
# stop is not the speed — it is that a gate must never run against a stale binary, so the
# prerequisite list IS the design and a name missing from it is a silently wrong board.
#
# The four kinds, and why each is here:
#
#   the compiler's own sources    it is what is being compiled
#   the standard library          `zergc.zg` imports it, so it is compiled in
#   the runtime's C               a build ends in `cc` over `src/runtime/csrc`, read from the
#                                 tree at build time (cmd/layout.zg), and linked into the result
#   VERSION                       `gen-version.sh` turns it into one of the compiler's sources
#
# `$(SUBDIR)` is deliberately NOT among them. It is phony, and a phony prerequisite is newer
# than everything forever — listing it would leave this rule exactly as unconditional as the
# one it replaces, while looking like it had been fixed.
ZERG_SRCS := $(shell find src/compiler src/stdlib -name '*.zg' 2>/dev/null)
RUNTIME_SRCS := $(shell find src/runtime/csrc -type f 2>/dev/null)
# The seed is more than src/bootstrap: `go.work` resolves the runtime and stdlib modules it
# imports, and their Go files `go:embed` the C runtime and the .zg library into the binary.
# The embedded files are read from plain-file `//go:embed` lists; a quoted pattern, an `all:`
# prefix or a directory is not followed here, and `build-deps-check`, which holds this list to
# `go list`'s own answer, is what catches that drift.
SEED_GO := $(filter-out %_test.go,$(wildcard src/runtime/*.go src/stdlib/*.go))
SEED_SRCS := $(shell find src/bootstrap -name '*.go' 2>/dev/null) src/bootstrap/go.mod go.work \
	$(SEED_GO) $(addsuffix go.mod,$(sort $(dir $(SEED_GO)))) \
	$(foreach f,$(SEED_GO),$(addprefix $(dir $(f)),$(shell sed -n 's|^//go:embed ||p' $(f))))

# `src/bootstrap` IS NOT IN THIS FAN-OUT, and leaving it there is what made the first attempt
# at this rule useless: the sub-make runs `go build -o bin/zerg0`, which REWRITES the file
# whether or not a line of Go changed, so `bin/zerg0` came out newer than `bin/zerg` on every
# invocation and the prerequisite list below was consulted only to be overruled. It has its own
# file rule now, and the two that stay here produce nothing `bin/zerg` reads — `editors` is
# editor integration and `src/runtime` type-checks the Go wrapper around the C the compiler
# reads from the tree.
BUILD_SUBDIR := editors src/runtime

# build-deps prints the prerequisite list as data, so `build-deps-check` can hold the rule to
# it without keeping a second copy of the list. A gate that re-listed these by hand would go
# green over exactly the omission it exists to find.
build-deps:                     # every file `bin/zerg` is rebuilt for, one per line
	@printf '%s\n' $(ZERG_SRCS) $(RUNTIME_SRCS) $(SEED_SRCS) VERSION

build: $(BUILD_SUBDIR) bin/zerg  # build the toolchain: zerg0, an intermediate, then zerg

# The seed is a Go program and Go's own build is incremental, so this rule is about ORDER
# rather than speed: `bin/zerg` names it as a prerequisite, and a file target is the only way
# to say that without reaching for the phony fan-out above.
bin/zerg0: $(SEED_SRCS) VERSION
	$(MAKE) -C src/bootstrap build VERSION=$(VERSION)

bin/zerg: bin/zerg0 $(ZERG_SRCS) $(RUNTIME_SRCS) VERSION
	@# THE SEED'S STAMP IS AN INPUT ITS TIMESTAMP CANNOT CARRY. `-X main.version=` is a make
	@# VARIABLE, not a file, so a `bin/zerg0` built by any other route — `make -C src/bootstrap
	@# build` on its own, which is what CI does first — is newer than every prerequisite of the
	@# rule above and carries `0.0.0-dev`. The old `build` re-ran that sub-make unconditionally
	@# and re-stamped it by accident; nothing else did, and `version-check` is what noticed.
	@#
	@# So it is ASKED rather than assumed, here, where the answer is about to be compiled in.
	@./bin/zerg0 --version | grep -q ' $(VERSION) ' || $(MAKE) -C src/bootstrap build VERSION=$(VERSION)
	@# BEFORE the seed reads a line of the compiler: version.zg is one of the compiler's own
	@# sources, so regenerating it afterwards would put the new number into the NEXT build and
	@# leave this one quietly claiming the old one.
	@#
	@# It writes only when the content differs, which is what keeps VERSION's mtime from
	@# making every build dirty — and `bin/zerg` is written after it, so a version bump costs
	@# one rebuild rather than two.
	@./scripts/gen-version.sh
	./bin/zerg0 build $(ZERG_SEED_ENTRY) -o $(ZERG_STAGE1)
	$(ZERG_STAGE1) build --emit bin -j $(JOBS) -o ./bin/zerg $(ZERG_ENTRY)
	@rm -f $(ZERG_STAGE1) $(ZERG_STAGE1).c

# PREFIX is where a release lands. The layout is the one `zerg` looks for when it is not
# running from its own source tree: the binary at <prefix>/bin, and the two source trees a
# build needs — the runtime C and the standard library — at <prefix>/lib/zerg. The compiler
# finds them from its OWN path (zrt_exe_path), so nothing has to be exported and no
# directory has to be the current one.
PREFIX ?= /usr/local

# Where cloc looks for its own default switches, which is NOT under $(PREFIX): it is the
# user's, one per machine, and cloc reads it from wherever it is standing.
#
# `$(HOME)/.config` and NOT `$(XDG_CONFIG_HOME)`, which is where the nvim install next door
# looks and is the obvious thing to copy. cloc does not read that variable — it builds the
# path as $ENV{HOME}/.config/cloc/options.txt and has no fallback — so honouring XDG here
# would write a correct file to a path cloc never opens, on exactly the machines that set it,
# and the install would report success while `cloc .` went on not knowing what Zerg is.
#
# Overridable for the reason `install-check` needs its own PREFIX: a gate that writes the
# developer's real dotfiles is a gate nobody can afford to run.
CLOC_CONFIG ?= $(HOME)/.config/cloc

# `build` runs as a recipe line, not a prerequisite: as a prerequisite it would race the
# submodule work under `make -j`, and what is installed must be the binary this run built.
# INSTALL WRITES UNDER $(PREFIX) AND NOWHERE ELSE. It used to reach into the user's home as
# well — `$(SUBDIR)` pulled in `editors`, which links into `$(NVIM_CONFIG)`, and the cloc
# definition was registered in `$(CLOC_CONFIG)` — and that makes the target UNPACKAGEABLE: a
# package manager builds into a staging prefix and a formula that rewrites somebody's editor
# configuration is not one anybody would run twice. Measured on the 0.1.0 source tarball, where
# it also exits nonzero when the home directory is not writable, having already installed the
# toolchain correctly.
#
# Wiring an editor up is a USER'S action and now has a verb of its own, `install-editors`.
# `PREFIX` means where the toolchain goes, and it is the only thing this target answers.
install: src/bootstrap src/runtime  # install the toolchain into PREFIX
	$(MAKE) build
	@# `mkdir -p` and NOT `install -d`. BSD install(1) chmods the directory even when it
	@# already exists, so `install -d /usr/local/bin` fails with
	@#
	@#     install: chmod 755 /usr/local/bin: Operation not permitted
	@#
	@# on any macOS where that directory belongs to root — which is the default. The chmod is
	@# to the mode it already has, on a directory this target did not create and was only ever
	@# going to write one file into. `mkdir -p` asks for exactly what is wanted: the path
	@# exists, and nothing is said about a path that already did.
	@mkdir -p "$(PREFIX)/bin" "$(PREFIX)/lib/zerg/csrc" "$(PREFIX)/lib/zerg/stdlib" 2>/dev/null || true
	@# and then the question the user actually has to answer, asked before three commands fail
	@# one at a time. `install` reports one path per failure; this reports what to do about it.
	@[ -w "$(PREFIX)/bin" ] && [ -w "$(PREFIX)/lib/zerg/csrc" ] && [ -w "$(PREFIX)/lib/zerg/stdlib" ] || { \
		echo "install: $(PREFIX) is not writable by $$(id -un)."; \
		echo "    sudo make install                   install for everyone"; \
		echo "    make install PREFIX=$$HOME/.local   install for you (put $$HOME/.local/bin on PATH)"; \
		exit 1; }
	install -m 0755 bin/zerg "$(PREFIX)/bin/zerg"
	@# zrt_test.* is the C suite's harness and belongs to no program; the others are the
	@# per-platform slots the driver picks between, and it needs all of them present.
	@cp $(filter-out %/zrt_test.c,$(wildcard src/runtime/csrc/*.c)) $(filter-out %/zrt_test.h,$(wildcard src/runtime/csrc/*.h)) src/runtime/csrc/*.S "$(PREFIX)/lib/zerg/csrc/"
	@# and the suites are filtered out for the reason the line above filters `zrt_test.*`: a
	@# `*_test.zg` belongs to no program. Nothing would break if they went — `module_at`
	@# resolves no test file, so no import could ever reach one — but an install is what a
	@# user's `import "strings"` reads, and 2,400 lines of somebody else's assertions is not
	@# part of that answer. It is the same glob `src/stdlib/*.zg` everywhere else in this file,
	@# and the one place where widening it leaves this tree.
	@cp $(filter-out %_test.zg,$(wildcard src/stdlib/*.zg)) "$(PREFIX)/lib/zerg/stdlib/"
	@# cloc ships no Zerg, so a count of any tree holding some reports a large unnamed
	@# remainder. `.cloc.def` is the missing definition and cloc reads
	@# `$(CLOC_CONFIG)/options.txt` before every run, so installing it there is what makes
	@# plain `cloc .` count Zerg — no flag, and no target here to run instead of cloc.
	@cp .cloc.def "$(PREFIX)/lib/zerg/cloc.def"
	@echo "installed: $(PREFIX)/bin/zerg with its runtime and stdlib under $(PREFIX)/lib/zerg"
	@echo "           \`make install-editors\` wires up nvim and cloc for you"

# The half that belongs to a PERSON rather than to a prefix: the nvim syntax and LSP client,
# and the cloc definition registered where cloc reads it. Both write under the user's home, and
# that is exactly why they are not in `install`.
install-editors:                # wire nvim and cloc up for the current user
	@# THE SUBDIRECTORY IS CALLED BY NAME, not through $(SUBDIR): that rule forwards
	@# $(MAKECMDGOALS), so depending on it here would look for an `install-editors` in
	@# editors/Makefile, which has `install`.
	@$(MAKE) -C editors install VERSION=$(VERSION)
	@# AFTER the toolchain, because the cloc line names a path under $(PREFIX): registering a
	@# definition that is not there yet leaves every `cloc` run on the machine answering
	@# `Unable to read`.
	@./scripts/cloc-config.sh install "$(PREFIX)/lib/zerg/cloc.def" "$(CLOC_CONFIG)"

# --- the release artifact -----------------------------------------------------------------
#
# `release-tarball` stages an install and tars it, so what a person downloads is decided by
# `install` above and never by a second list. `release-smoke` is the gate on that artifact and
# it is deliberately NOT part of the board: the board tests a repository, and this tests a
# tarball on a machine that has no repository — which is a question only a release can ask.
#
# A TARBALL THAT FAILS `release-smoke` IS NOT PUBLISHED. `release` is the pair, in that order,
# so there is one command a person or a workflow runs and no way to do the first without the
# second.
DIST ?= dist

release-tarball:                # stage an install and tar it, named by the compiler inside it
	@DIST=$(DIST) ./scripts/release-tarball.sh

release-smoke:                  # the artifact, on a machine with nothing else on it
	@for t in $(DIST)/*.tar.gz; do ./scripts/release-smoke.sh "$$t" || exit 1; done

release: release-tarball release-smoke

uninstall: src/bootstrap src/runtime  # remove what `make install` put in $(PREFIX)
	rm -f "$(PREFIX)/bin/zerg"
	rm -rf "$(PREFIX)/lib/zerg"

uninstall-editors:              # remove what `make install-editors` wired up
	@$(MAKE) -C editors uninstall VERSION=$(VERSION)
	@# BEFORE the files go, and not after: the config line names a path under $(PREFIX), and
	@# a cloc pointed at a deleted definition answers `Unable to read` and counts nothing —
	@# in every project on the machine, not only this one. An uninstall that stopped halfway
	@# would leave the machine worse than not having run it.
	@./scripts/cloc-config.sh uninstall "$(CLOC_CONFIG)"

upgrade:			            # upgrade all the necessary packages
	pre-commit autoupdate

# The six a person needs to know. Fifty-two flat lines was the whole of `make help` and it
# answered nobody's question: a reader looking for how to build this thing had to pick
# `build` out of forty-odd gates, and a reader who wanted a gate got no more than a name.
#
# The rest are one topic away rather than absent, which is the trade — every target here
# and in mk/gates.mk still has a line, and `make help verbs` / `make help gates` are where
# the line is. A target that is in NEITHER listing is a target nobody can find.
HELP_VERBS := build run test install clean help

# `target: … # what it does` is where a description is written in this project, so a
# listing reads them out of the file instead of keeping a second copy that can disagree
# with the target it describes. $(1) is the name column's width.
#
# HASH, because a `#` in a variable assignment starts a make comment and would take the
# rest of the line with it — the field separator this splits on is the very character.
# It costs nothing in a recipe, which is why the one-line `help` this replaces never
# needed it, and it is silent: the truncated awk is still a program, and it prints the
# whole line in one column rather than failing.
# It splits at the FIRST `#` rather than with a field separator, and that is a fix and not
# a style: awk has no lazy repetition, so the `FS = ":.*?#"` this replaces was greedy and
# split at the LAST one. `docs-links` describes itself as ``every `#fragment` names a
# heading`` and `make help` printed it as ``fragment` names a heading``, silently, for as
# long as that sentence has been there.
HASH := \#
help-column = awk '{ n = $$0; sub(/:.*/, "", n); d = $$0; \
	sub(/^[^$(HASH)]*$(HASH)[ \t]*/, "", d); printf "    %-$(1)s %s\n", n, d }'

help:				            # show this message
	@case "$(HELP_TOPIC)" in \
	"") printf "Usage: make [target]\n\n"; \
		$(foreach v,$(HELP_VERBS),grep -hE '^$(v):' Makefile | $(call help-column,10);) \
		printf "\n  make help gates    the %s gates, and what each one holds\n" "$(words $(LINUX_GATES))"; \
		printf "  make help verbs    every verb, including the ones above\n" ;; \
	gates) printf "The gates. \`make test\` runs them all; each also runs alone by its own name.\n\n"; \
		grep -hE '^[a-z][a-z0-9-]*:.*#' $(GATES_MK) | $(call help-column,18); \
		printf "\n  build and lint are gates too, and are listed under \`make help verbs\`.\n" ;; \
	verbs) printf "Usage: make [target]\n\n"; \
		grep -hE '^[a-z][a-z0-9-]*:.*#' Makefile | $(call help-column,18) ;; \
	*) echo "make help: there is no topic called '$(HELP_TOPIC)' — try: $(HELP_TOPICS)"; exit 1 ;; \
	esac

# VERSION rides along on the fan-out because the seed's Makefile stamps it into the binary,
# and a sub-make inherits nothing that is not handed to it. It is passed to every
# subdirectory rather than only to src/bootstrap: the ones with no use for it ignore it, and
# a list of which subdirectory cares is a thing that goes stale the day another one starts to.
$(SUBDIR):
	$(MAKE) -C $@ $(MAKECMDGOALS) VERSION=$(VERSION)

# The whole board, natively. `linux-ci` runs the same list in a container for the defects
# only Linux shows; this is what a developer runs before asking for that. The LIST is the
# point — `make gates` holds it to the makefiles' own targets and to what CI runs, because
# a gate that is only on one of the three is a gate somebody has to remember.
#
# It is called `test` because a gate IS a test: every one of them is a question this
# project can be told no to, and a person who types `make test` wants all of them asked,
# not the four subdirectory suites that used to answer to the name. Those are `suites`.
#
# WHAT IT COSTS: about 26 minutes from a cold tree on an M-series laptop, half of that in
# the four gates that rebuild a corpus against the compiler. That is a verb worth typing
# before asking for review and not one to type while waiting; `make suites` is seconds and
# `make build` a minute, and any single gate runs alone by its own name.
test:                           # everything that can say no — the whole board of gates
	@fail=""; for t in $(LINUX_GATES); do printf '%-20s ' $$t; \
		$(MAKE) $$t >/dev/null 2>&1 && echo OK || { echo FAIL; fail="$$fail $$t"; }; \
	done; \
	[ -z "$$fail" ] || { echo "test: failed —$$fail (run each alone for its report)"; exit 1; }; \
	echo "test: $(words $(LINUX_GATES)) gates green"

# Two Linux-only defects reached main this month — a preprocessor `#if` no GCC before 14
# can parse, and a `MAP_ANONYMOUS` glibc hides under `-std=c11` — and neither was visible
# from macOS. The docker flow that found them was driven by hand every time; this is it,
# written down. It is not part of any other target: it needs docker, and a developer
# without it should still be able to run everything else.
linux-ci:                       # run the Linux gates in a container, as CI does
	@docker info >/dev/null 2>&1 || { echo "linux-ci: docker is not running"; exit 1; }
	@# cloc comes first because `install-check` is on the board and needs it, the same way the
	@# workflow installs it beside that step. The image has no reason to carry it, and a
	@# container that reached the gate without it would fail on a missing tool rather than on
	@# anything about this repository. The two GNU cross compilers are there for `cross`, which
	@# builds for whichever architecture the container is not.
	docker run --rm -v "$(PWD):/src:ro" $(LINUX_IMAGE) bash -c '\
		apt-get update >/dev/null && apt-get install -y cloc gcc-aarch64-linux-gnu gcc-x86-64-linux-gnu >/dev/null && \
		mkdir -p /w && cp -a /src/. /w/ && cd /w && rm -rf bin .zerg-cache && make test'

LINUX_IMAGE ?= golang:1.26-bookworm

# What this gate lints, and it is EVERY ZERG SOURCE THIS PROJECT WRITES — which is what the
# target has always claimed and what, for a long time, it did not do: the recipe below was one
# `zerg lint $(ZERG_ENTRY)`, so the compiler was gated and nothing else was. A stdlib module the
# compiler does not import was unlinted, and so was every test suite. Both shipped findings —
# `src/stdlib/os_test.zg` carried an `L103` into main, hours after it was written.
#
# THE UNIT IS AN ENTRY, NOT A FILE, and that is the one way this list differs from SELF_SRCS
# next door. `zerg lint` takes a program: it resolves the entry's imports and lints the merged
# whole, because L101 and L102 are whole-program questions — a private function called from
# another module of the same program is not dead. So the compiler contributes ONE entry and not
# its forty files, while a stdlib module and a test suite are each a program of their own.
#
# A SUITE IS STILL AN ENTRY OF ITS OWN, and now that it lives beside its module that is what
# the one glob below says rather than a second one: `src/stdlib/*.zg` reaches `strings.zg` and
# `strings_test.zg` alike, and both are handed to `zerg lint` separately. There is no
# `filter-out %_test.zg` here, and the absence is the DECISION and not an oversight — a suite
# the linter never reads is exactly how the `L103` above shipped, and it is the one file in a
# package a `zerg lint <module>` cannot see, because a normal build resolves no `*_test.zg`.
#
# A SUITE IS LINTED AS ITS PACKAGE, the program `zerg test` builds from it (#238): a white-box
# suite calls its module's private functions unqualified, so on its own it is a program the
# compiler refuses, and `zerg lint` says what the compiler says. The MODULE is still an entry
# of its own, as a shipping build compiles it: a module-private function used ONLY from the
# suite beside it is `L102` there — correctly, in the sense the rule means it: nothing a
# shipping build compiles calls it. The way out is to delete it or to use it.
#
# `atomic` is the one exclusion and it is not a judgement about the module: it declares
# `Atomic[T]`, a generic struct this compiler has not built, so `import "atomic"` is refused by
# name (`E9104`, chk_unbuilt_module) and there is no program for the linter to be handed. The
# entry deletes itself the day a generic struct is built — the same end state CORPUS_SKIP has.
#
# THE EXAMPLES ARE ENTRIES TOO, and they were linted by nothing. `zerg lint` is advice a
# reader is meant to take, so a corpus that exists to be COPIED is the last place a finding
# may sit: six of them did, and half were the linter's own fault rather than the example's —
# a binding the parser wrote (`_with_36`), a function value that is called and so is read, an
# import that supplies a `spec` by a bare name. A rule nobody points at its own examples is a
# rule measured only against code written by people who already know it.
#
# The unit is `EXAMPLE_SRCS`, the same glob `make examples` builds, because an entry is what
# `zerg lint` takes: a module file of an example — `1g/siblings/lib/text.zg` — is not a
# program and answers `E5014 import cycle` when handed over as one. The two REFUSED examples
# are in, not filtered out: neither has a finding, and a negative example is source a reader
# copies from too.
# `atomic.zg` was held out of this list, unexplained, because the module could not be built
# at all: `import "atomic"` was E9104 and a linter that cannot resolve a module has nothing
# to say about it. The module builds now, the code retired, and the exclusion outlived both —
# one stdlib file linted by nothing, on a line whose only record of WHY was that it existed.
#
# There is no exclusion list any more. If one is ever needed again it owes the shape
# CORPUS_SKIP now has: a name is a claim, and the gate checks the claim rather than
# remembering it.
LINT_ENTRIES := $(ZERG_ENTRY) $(ZERG_SEED_ENTRY) $(wildcard src/compiler/zerg/*_test.zg) $(wildcard src/stdlib/*.zg) $(wildcard $(EXAMPLE_SRCS))

# A FLOOR under how many entries were linted, of the kind `corpus`, `examples` and `fmt-corpus`
# carry. The one glob above reaches a directory, and a glob that matches nothing leaves a loop
# with nothing to iterate and a gate that exits 0 for having asked one question.
#
# The floor sits well below what the globs match: far enough that adding a module or retiring a
# suite is not a chore here, and high enough that a pattern which stopped matching cannot pass.
LINT_MIN ?= 50

# `--strict`, and the tool without it exits 0 on a warning. That is not two answers to one
# question: `zerg lint` reports on somebody else's program, where a `#[test]` that ships and a
# suppression that will never apply are decisions they are allowed to have made. This board is
# over THIS project's own source, where neither is. A gate stricter than the tool has
# precedent next door — refuse-check asserts more about a refusal than `zerg build` requires.
#
# EVERY ENTRY IS LINTED BEFORE THE GATE FAILS, rather than the loop stopping at the first —
# a board that reports one finding per run makes a reader run it once per finding.
#
# A REFUSED EXAMPLE IS ASKED FOR ITS LINT FINDINGS ALONE. `zerg lint` fails it — the compiler
# refuses it, and on purpose — and prints the refusal on stderr, where `make examples` already
# holds it to its sentence. What is left to ask here is stdout, the rules' half, and it must be
# empty as it is for every other entry.
lint:                           # lint the compiler, the stdlib, the suites and the examples
	$(MAKE) build
	@fail=0; n=0; \
	for f in $(filter-out $(EXAMPLE_REFUSED),$(LINT_ENTRIES)); do \
		./bin/zerg lint --strict $$f || fail=1; \
		n=$$((n+1)); \
	done; \
	for f in $(filter $(EXAMPLE_REFUSED),$(LINT_ENTRIES)); do \
		out=$$(./bin/zerg lint --strict $$f 2>/dev/null); \
		[ -z "$$out" ] || { printf '%s\n' "$$out"; fail=1; }; \
		n=$$((n+1)); \
	done; \
	[ $$fail -eq 0 ] || { echo "lint: a source this project writes has a finding"; exit 1; }; \
	[ $$n -ge $(LINT_MIN) ] || { echo "lint: only $$n entries were linted, and the floor is $(LINT_MIN)"; exit 1; }; \
	echo "lint: $$n entries clean"

# Every source this repository writes IN Zerg. It is one variable because `fmt` and
# `fmt-self` have to name the same set: they were two globs, and the day the `lsp` module
# was added it landed in neither — `make fmt` did not reach it and `make fmt-self` did not
# notice, so a whole directory of the compiler was outside the rule that every other line
# of it is held to. A gate whose SCOPE is written twice is a gate with a blind spot the
# size of whatever was added last.
#
# `src/stdlib/*.zg` REACHES THE SUITES TOO now that they sit beside their modules, and there
# is no `filter-out` in front of it: a suite is checked here AS A FILE, which is the only
# thing `zerg fmt` ever asks about one. Formatting has no package — the tool reads a source,
# writes the canonical form of it and compares, and which module a file belongs to is not a
# question it can be handed. So `strings_test.zg` is held to the rule `strings.zg` is held
# to, and the glob that used to reach the suites under `tests/` is GONE rather than
# rewritten: the set is the same set, named once instead of twice.
# THE TREES, not a glob per directory. `zerg fmt` takes a path and a path is the tree under it,
# so the scope is three names and adding a directory under any of them changes nothing here —
# which is what this list existed to get wrong. It is still a list for `treesitter`, and the
# comment there says why.
#
# `examples` IS ONE OF THE THREE, and it was outside the rule until a reader asked why
# `print 0b1100 &0b1010` had lost the space in front of its operand. It had never been
# formatted: `zerg fmt` fixed the spacing the day `&` stopped being read as only-ever-a-prefix
# (fmt.zg, is_dual_fix) and no gate ever ran it over this directory, so the corpus a reader
# meets FIRST was the one corpus written in a style the tool does not write. Two files were
# stale; one of them was the bitwise chapter, whose whole subject is that operator.
SELF_TREES := src/compiler src/stdlib examples

SELF_SRCS := src/compiler/*.zg src/compiler/cmd/*.zg src/compiler/zerg/*.zg src/compiler/lsp/*.zg src/compiler/serve/*.zg src/stdlib/*.zg

fmt:                            # rewrite every Zerg source this repository writes in canonical style
	$(MAKE) build
	@./bin/zerg fmt $(SELF_TREES)
