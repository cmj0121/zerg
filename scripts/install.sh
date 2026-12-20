#!/bin/sh
# SPDX-License-Identifier: MIT
# Copyright (c) 2026 cmj

# Installs zerg0 and the runtime below a prefix, and the syntax of Zerg for the editors that are
# found. It runs from the root of the repository.
set -eu

mkdir -p "$1/bin" "$1/lib/zerg"
prefix=$(cd "$1" && pwd)
case $prefix in
*\'*)
	echo "cannot install to a path with a quote: $prefix" >&2
	exit 1
	;;
esac

# The installed zerg0 holds the path of its runtime, so it runs from any folder.
cp src/runtime/zerg.h src/runtime/zerg.c "$prefix/lib/zerg/"
go -C src/bootstrap build -ldflags "-X 'main.runtimeDir=$prefix/lib/zerg'" -o "$prefix/bin/zerg0" .
echo "installed $prefix/bin/zerg0"

# syntax <editor> <folder of its packages>
syntax() {
	if ! command -v "$1" >/dev/null; then
		return 0
	fi
	package=$2/pack/zerg/start/zerg
	mkdir -p "$package/syntax" "$package/ftdetect"
	cp editors/vim/syntax/zerg.vim "$package/syntax/"
	cp editors/vim/ftdetect/zerg.vim "$package/ftdetect/"
	echo "installed $package"
}
syntax vim "$HOME/.vim"
syntax nvim "${XDG_DATA_HOME:-$HOME/.local/share}/nvim/site"
