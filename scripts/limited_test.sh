#!/bin/sh
# SPDX-License-Identifier: MIT
# Copyright (c) 2026 cmj

# Proves that scripts/limited.sh ends a command that uses too much CPU time or that hangs, and no other one. It runs
# from the root of the repository.
set -eu

# ends <what> <signal, or exit code> <CPU seconds> <real seconds> <command> [argument...]
ends() {
	what=$1 want=$2
	shift 2
	code=0
	{ scripts/limited.sh "$@" || code=$?; } 2>/dev/null # also what this shell says of the signal
	[ "$code" -le 128 ] || code=$(kill -l "$code")
	[ "$code" = "$want" ] || {
		echo "FAIL  $what: it ends with $code, not $want" >&2
		exit 1
	}
	echo "ok    $what"
}

ends "a command that uses too much CPU time" XCPU 1 60 perl -e '1 while 1'
ends "a child that uses too much CPU time" 7 1 60 sh -c 'perl -e "1 while 1" || exit 7'
ends "a command that hangs" ALRM 60 1 sleep 60
ends "a command that only takes long" 3 1 60 sh -c 'sleep 2; exit 3'
