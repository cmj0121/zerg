#!/bin/sh
# SPDX-License-Identifier: MIT
# Copyright (c) 2026 cmj

# Says why src/compiler does not build, and always fails. It runs from the root of the
# repository, when a step of make build failed.
#
# zerg0 checks nothing. A mistake in src/compiler gives C that cc refuses, or a zerg1 with the
# mistake in it, which may crash, never end or say something wrong. So the one to ask is the
# zerg1 of the last commit that builds.
set -eu

last=bin/last
export ZERG_DEBUG_CC=1 # as make sets it: what cc says may be the only cause to show

# limited <command>: SIGALRM ends it after 10 seconds. zerg1 needs less than one, and a mistake
# may keep the zerg1 of each of the 10 commits from ending.
limited() {
	perl -e 'alarm 10; exec @ARGV' "$@"
}

# builds <commit>: into $last, with the zerg0 and the runtime of that commit too
builds() {
	rm -rf "$last"
	mkdir -p "$last"
	git archive "$1" src | tar -x -C "$last" &&
		go -C "$last/src/bootstrap" build -o ../../bin/zerg0 . &&
		(cd "$last" && bin/zerg0 src/compiler/zerg.zg -o bin/zerg1 &&
			limited bin/zerg1 src/compiler/zerg.zg -o bin/zerg)
}

exec >&2
echo
for commit in $(git rev-list --abbrev-commit -n 10 HEAD -- src); do
	if builds "$commit" >/dev/null 2>&1; then
		# The mistake may be in the standard library, or in a use of what is new in it.
		if [ -d src/std ]; then
			rm -rf "$last/src/std"
			cp -R src/std "$last/src/std"
		fi
		echo "zerg1 of $commit, the last commit that builds, says:"
		code=0
		limited "$last/bin/zerg1" src/compiler/zerg.zg -o "$last/bin/zerg" || code=$?
		case $code in
		0) echo "src/compiler is right. Look for the cause in src/bootstrap and src/runtime." ;;
		142) echo "Nothing: it did not end in 10 seconds. Look for the cause in what changed since $commit." ;; # 128 + SIGALRM
		esac
		exit 1
	fi
done
echo "No commit here builds, so there is no zerg1 to say why."
exit 1
