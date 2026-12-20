SUBDIR :=
PREFIX ?= $(HOME)/.local

.PHONY: all clean test grammar testdata run build install upgrade help $(SUBDIR)

all: $(SUBDIR) 		# default action
	@[ -f .git/hooks/pre-commit ] || pre-commit install --install-hooks
	@git config commit.template .git-commit-template

clean: $(SUBDIR)	# clean-up environment
	@find . -name '*.sw[po]' -delete
	@rm -rf bin

test: grammar testdata		# run test

grammar:			# prove that GRAMMAR has only one reading
	go -C scripts/grammar test ./...
	go -C scripts/grammar run . ../../GRAMMAR

testdata: build			# run the tests written in Zerg, if they are checked out
	go -C scripts/testdata test .
	go -C scripts/testdata build -o ../../bin/testdata .
	PATH="$(CURDIR)/scripts/testdata/strict:$$PATH" ASAN_OPTIONS=detect_leaks=0 bin/testdata bin/zerg0 testdata

run:				# run in the local environment

build:				# build the binary/library
	go -C src/bootstrap build -o ../../bin/zerg0 .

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
