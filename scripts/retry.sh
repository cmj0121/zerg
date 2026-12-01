#!/usr/bin/env bash
#
# retry — run a command that FETCHES something, a bounded number of times.
#
# Usage: retry.sh <tries> <command> [args...]
#
# A tool this board downloads at run time — `tree-sitter-cli` from npm, `cloc` and the cross
# compiler from apt or brew — fails for reasons that are not this repository: a registry that
# answered 503 for two seconds, a mirror mid-sync. One such blip used to turn `main` red and
# hold every PR landing behind it. So the fetch is asked again, with a growing pause, and only
# a fetch that fails EVERY time fails the step.
#
# It wraps fetches and nothing else. A gate's assertion that failed once has found something,
# and asking it again until it passes would be the opposite of a gate.
#
# The exit status is the command's last one, and every attempt's failure is named on stderr,
# so a step that does go red says what was tried and how often.

set -u

tries=${1:?usage: retry.sh <tries> <command> [args...]}
shift
[ $# -gt 0 ] || {
	echo "usage: retry.sh <tries> <command> [args...]" >&2
	exit 2
}
pause=${RETRY_PAUSE:-5}

i=1
while :; do
	"$@" && exit 0
	rc=$?
	if [ "$i" -ge "$tries" ]; then
		echo "retry: \`$*\` failed $i of $i times (last exit $rc) — giving up" >&2
		exit "$rc"
	fi
	echo "retry: \`$*\` failed (exit $rc), attempt $i of $tries — again in $((pause * i))s" >&2
	sleep $((pause * i))
	i=$((i + 1))
done
