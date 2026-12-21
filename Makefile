SUBDIR :=
PREFIX ?= $(HOME)/.local

STRICT := PATH="$(CURDIR)/scripts/testdata/strict:$$PATH" ASAN_OPTIONS=detect_leaks=0

# The tests of compile-fail that zerg passes beyond the syntax ones, which the kind syntax picks
# by their .err: the rest of compile-fail needs the checks of zerg0 (#5).
ZERG_REFUSES := $(addprefix compile-fail/,shadow.zg param_twice.zg return_missing.zg return_loop.zg unreachable.zg)

.PHONY: all clean test grammar testdata selfhost run build install upgrade help $(SUBDIR)

all: $(SUBDIR) 		# default action
	@[ -f .git/hooks/pre-commit ] || pre-commit install --install-hooks
	@git config commit.template .git-commit-template

clean: $(SUBDIR)	# clean-up environment
	@find . -name '*.sw[po]' -delete
	@rm -rf bin

test: grammar testdata selfhost	# run test
	go -C src/bootstrap test ./...

grammar:			# prove that GRAMMAR has only one reading
	go -C scripts/grammar test ./...
	go -C scripts/grammar run . ../../GRAMMAR

testdata: build			# run the tests written in Zerg, if they are checked out
	go -C scripts/testdata test .
	go -C scripts/testdata build -o ../../bin/testdata .
	$(STRICT) bin/testdata bin/zerg0 testdata
	@mkdir -p bin/strict
	$(STRICT) bin/zerg src/compiler/zerg.zg -o bin/strict/zerg
	$(STRICT) bin/testdata bin/strict/zerg testdata run run-fail syntax $(ZERG_REFUSES)
	$(STRICT) bin/testdata -diff bin/zerg0 bin/strict/zerg testdata

selfhost: build			# prove that zerg builds itself, and that the result does too
	@mkdir -p bin/second bin/third
	bin/zerg src/compiler/zerg.zg -o bin/second/zerg
	bin/second/zerg src/compiler/zerg.zg -o bin/third/zerg
	cmp bin/second/zerg bin/third/zerg

run:				# run in the local environment

build:				# build the binary/library
	go -C src/bootstrap build -o ../../bin/zerg0 .
	bin/zerg0 src/compiler/zerg.zg -o bin/zerg

install:			# install zerg0 below PREFIX (~/.local), and the syntax for Vim and Neovim
	scripts/install.sh "$(PREFIX)"

upgrade:			# upgrade all the necessary packages
	pre-commit autoupdate

help:				# show this message
	@printf "Usage: make [OPTION]\n"
	@printf "\n"
	@perl -nle 'print $$& if m{^[\w-]+:.*?#.*$$}' $(MAKEFILE_LIST) | \
		awk 'BEGIN {FS = ":.*?#"} {printf "    %-18s %s\n", $$1, $$2}'

$(SUBDIR):
	$(MAKE) -C $@ $(MAKECMDGOALS)
