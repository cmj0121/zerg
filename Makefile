SUBDIR :=
PREFIX ?= $(HOME)/.local

# The sanitizer keeps the last 4 calls of each stack that allocates. With its usual 30, a long compile fills its first
# block of them, and on macOS a fork whose child needs the next block dies there, before it runs cc.
STRICT := PATH="$(CURDIR)/scripts/testdata/strict:$$PATH" ASAN_OPTIONS=detect_leaks=0:malloc_context_size=4

# Who runs make works on the compiler, and a test must not miss a warning: zerg shows what cc says,
# and never uses the cache of the user.
export ZERG_DEBUG_CC := 1

.PHONY: all clean test lint grammar testdata record same selfhost anywhere failures objects cache primitives items run testfiles files print fmt desugar vim examples explain why gate limits contract programs single build install upgrade help bench $(SUBDIR)

all: $(SUBDIR) 		# set up the git hooks and the commit template
	@[ -f .git/hooks/pre-commit ] || pre-commit install --install-hooks
	@git config commit.template .git-commit-template

clean: $(SUBDIR)	## clean-up environment
	@find . -name '*.sw[po]' -delete
	@rm -rf bin

test: lint grammar testdata same selfhost anywhere failures objects cache primitives items run testfiles files print fmt desugar vim examples explain why gate limits contract programs single	## run the linters and the tests

lint: build			# run the pre-commit hooks on all files, go vet, and zerg lint on Zerg's own sources
	pre-commit run --all-files
	go -C src/bootstrap vet ./...
	go -C scripts/grammar vet ./...
	go -C scripts/testdata vet ./...
	go -C scripts/contract vet ./...
	scripts/lint.sh

grammar:			# prove that GRAMMAR has only one reading
	go -C scripts/grammar test ./...
	go -C scripts/grammar run . ../../GRAMMAR

testdata: bin/zerg-strict	# run the tests written in Zerg, if they are checked out
	go -C scripts/testdata test .
	$(STRICT) bin/testdata bin/zerg-strict testdata
	$(STRICT) bin/testdata -cuts bin/zerg-strict testdata

record: bin/zerg-strict		# write down what zerg says about every cut of the tests that run
	$(STRICT) bin/testdata -record bin/zerg-strict testdata

same: build bin/testdata	# prove that zerg1 and zerg do the same, and write the same C
	bin/testdata -same bin/zerg1 bin/zerg testdata src/compiler/zerg.zg

.PHONY: bin/testdata bin/zerg-strict
bin/testdata:
	go -C scripts/testdata build -o ../../bin/testdata .

bin/zerg-strict: build bin/testdata
	$(STRICT) bin/zerg src/compiler/zerg.zg -o bin/zerg-strict

selfhost: build			# prove that zerg builds itself into the same binary
	@mkdir -p bin/self
	bin/zerg --no-cache src/compiler/zerg.zg -o bin/self/zerg
	cmp bin/zerg bin/self/zerg

anywhere: build			# prove that zerg finds its runtime from any folder
	scripts/anywhere.sh

failures: build			# prove what zerg says when the C compiler fails, and that it hides what cc says
	scripts/failures.sh

objects: build			# prove that each file of a program becomes an object file of its own
	scripts/objects.sh

cache: build			# prove that a build takes from the cache only what is the same, and that the cache changes no result
	scripts/cache.sh

primitives: build		# prove that zerg0 and zerg give the primitives of the runtime one meaning, and that no program has them
	scripts/primitives.sh

items: build			# prove what zerg writes for the items of a list: ==, the text and the release, only for the types in use
	scripts/items.sh

run: build			# prove that zerg run does what a build and the program do, and leaves nothing behind
	scripts/run.sh

testfiles: build		# prove which tests zerg test runs, what it says of each, and that it leaves nothing behind
	PATH="$(CURDIR)/scripts/testdata/contract:$$PATH" scripts/testfiles.sh

files: build			# prove that a program writes a whole file or changes nothing
	scripts/files.sh

print: build			# prove that print writes a value of each type, and that no text is lost
	scripts/print.sh

fmt: build bin/testdata	# prove that zerg fmt writes the one style, and changes no behaviour
	scripts/fmt.sh

desugar: build bin/testdata	# prove that zerg desugar leaves no sugar, and changes no behaviour
	scripts/desugar.sh

vim: build			# prove that Vim and Neovim run zerg fmt on save, and lose nothing
	scripts/vim.sh

examples: build			# prove that every example in examples/ prints what its .out says
	scripts/examples.sh

explain: build			# prove what zerg lint warns of, and that each code is explained by a wrong and a right program
	scripts/explain.sh
	scripts/lint_test.sh

why:				# prove that make build ends, and says why, when a mistake keeps zerg1 from ending
	scripts/why_test.sh

gate:				# prove which pull requests the design-gate check stops
	scripts/design-gate_test.sh

limits:				# prove that a time limit ends what is too slow or hangs, and not what a busy machine slows down
	scripts/limited_test.sh
	go -C scripts/testdata test -run Limits .

# The cache of go does not watch the scripts that this test runs, so it is off.
contract: build			# prove that generated C and the runtime keep docs/c-contract.md
	go -C scripts/contract test -count=1 ./...
	go -C scripts/contract build -o ../../bin/contract .
	bin/contract

programs: build bin/testdata	# run the tests written in Zerg, built with the flags of docs/c-contract.md
	PATH="$(CURDIR)/scripts/testdata/contract:$$PATH" bin/testdata bin/zerg testdata

single: build bin/testdata	# prove that the one C file of zerg build -c builds, and does what a build does
	scripts/single.sh
	PATH="$(CURDIR)/scripts/testdata/contract:$$PATH" bin/testdata scripts/testdata/single testdata

# The time changes from one machine to the next, so make test leaves it out. BENCH_ZERG is another zerg to measure,
# and BENCH_SOURCE the repository that it is built from.
bench: $(if $(BENCH_ZERG),,build)	# time how long zerg takes to build itself and large programs
	scripts/bench.sh "$(or $(BENCH_ZERG),bin/zerg)" "$(BENCH_SOURCE)"

# A mistake in src/compiler is in zerg1 too, and may keep it from ending: it gets a minute of
# CPU time, and 5 minutes of real time.
build:				## build zerg0, then zerg1 from zerg0, then zerg from zerg1
	go -C src/bootstrap build -o ../../bin/zerg0 .
	bin/zerg0 src/compiler/zerg.zg -o bin/zerg1 || scripts/why.sh
	scripts/limited.sh 60 300 bin/zerg1 src/compiler/zerg.zg -o bin/zerg || scripts/why.sh

install: build			## install zerg below PREFIX (~/.local), and the package for Vim and Neovim
	scripts/install.sh "$(PREFIX)"

upgrade:			# upgrade all the necessary packages
	pre-commit autoupdate

# make help shows only the targets with ##. docs/testing.md tells what the checks behind make test prove.
help:				## show this message
	@printf "Usage: make [OPTION]\n"
	@printf "\n"
	@printf "Without an option, make sets up the git hooks and the commit template.\n"
	@printf "\n"
	@perl -nle 'print $$& if m{^[\w-]+:.*?##.*$$}' $(MAKEFILE_LIST) | \
		awk 'BEGIN {FS = ":.*?##"} {printf "    %-18s %s\n", $$1, $$2}'

$(SUBDIR):
	$(MAKE) -C $@ $(MAKECMDGOALS)
