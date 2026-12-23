#!/bin/sh
# SPDX-License-Identifier: MIT
# Copyright (c) 2026 cmj

# Proves that scripts/why.sh ends, and says why, when a zerg1 does not end. It runs from the root
# of the repository, and takes as long as the limit of why.sh.
#
# The repositories are stand-ins: zerg0 copies its source, so zerg.zg is a shell script and is
# zerg1 too. It reads every file beside its source, as zerg reads what zerg.zg imports. One that does
# not end sleeps for longer than the limit, so nothing is left running.
set -eu

why=$(pwd -P)/scripts/why.sh
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT

commit() {
	git add src
	git -c user.name=test -c user.email=test@localhost -c commit.gpgsign=false commit -q --no-verify -m "$1"
}

# repository <folder>: with one commit, whose zerg1 refuses "mistake" and does not end on "endless"
repository() {
	git init -q "$dir/$1"
	cd "$dir/$1"
	mkdir -p src/bootstrap src/compiler
	printf 'module zerg0\n\ngo 1.21\n' >src/bootstrap/go.mod
	cat >src/bootstrap/main.go <<'EOF'
package main

import "os"

func main() {
	source, err := os.ReadFile(os.Args[1])
	if err == nil {
		err = os.WriteFile(os.Args[3], source, 0o755)
	}
	if err != nil {
		panic(err)
	}
}
EOF
	cat >src/compiler/zerg.zg <<'EOF'
#!/bin/sh
for file in "${1%/*}"/*.zg; do
	case $(tail -n 1 "$file") in
	*mistake) echo "$file:3:1: a mistake" >&2 && exit 1 ;;
	*endless) exec sleep 30 ;;
	esac
done
EOF
	commit good
	good=$(git rev-parse --short HEAD)
}

# says <what> <line>: why.sh fails, and this is its last line
says() {
	code=0
	"$why" >said 2>&1 || code=$?
	[ "$code" = 1 ] && grep -q "^zerg1 of $good, the last commit that builds, says:" said &&
		[ "$(tail -n 1 said)" = "$2" ] || {
		echo "FAIL  $1: why.sh exits $code and says: $(cat said)" >&2
		exit 1
	}
	echo "ok    $1"
}

(
	repository committed
	printf '#!/bin/sh\nexec sleep 30\n# mistake\n' >src/compiler/zerg.zg
	commit mistake
	says "a committed mistake that keeps zerg1 from ending" "src/compiler/zerg.zg:3:1: a mistake"
) &
committed=$!
(
	repository last
	echo '# endless' >>src/compiler/zerg.zg
	says "a source that keeps the last good zerg1 from ending" \
		"Nothing: it did not end in 10 seconds. Look for the cause in what changed since $good."
) &
last=$!
(
	repository split
	printf '# one\n# two\n# mistake\n' >src/compiler/part.zg
	says "a mistake in a file that the last good commit does not have" "src/compiler/part.zg:3:1: a mistake"
) &
split=$!
code=0
wait "$committed" || code=1
wait "$last" || code=1
wait "$split" || code=1
exit "$code"
