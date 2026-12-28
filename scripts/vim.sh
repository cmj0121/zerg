#!/bin/sh
# SPDX-License-Identifier: MIT
# Copyright (c) 2026 cmj

# Proves that Vim and Neovim run zerg fmt when they save a .zg file, as scripts/install.sh installs it, and that the
# user loses nothing: scripts/vim/save.vim has the checks. An editor that is not installed is skipped. It runs from the
# root of the repository, after make build.
set -eu

root=$(pwd -P)
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT

fail() {
	echo "FAIL  $1" >&2
	exit 1
}

# The editors read and write only below this home.
export HOME="$dir/home" XDG_CONFIG_HOME="$dir/home/.config" XDG_DATA_HOME="$dir/home/.local/share"
export XDG_STATE_HOME="$dir/home/.local/state" XDG_CACHE_HOME="$dir/home/.cache"
unset VIMINIT EXINIT MYVIMRC NVIM_APPNAME XDG_CONFIG_DIRS XDG_DATA_DIRS
mkdir -p "$HOME"
scripts/install.sh "$dir/prefix" >"$dir/installed" || fail "scripts/install.sh exits $?"
: >"$HOME/.vimrc"

# saves <editor> <argument>...: the editor passes every check, within a minute
saves() {
	editor=$1
	if ! command -v "$editor" >/dev/null; then
		echo "skip  $editor is not installed"
		return 0
	fi
	mkdir "$dir/$editor"
	code=0
	(cd "$dir/$editor" && PATH="$dir/prefix/bin:$PATH" perl -e 'alarm 60; exec @ARGV' "$@" -n -i NONE \
		-S "$root/scripts/vim/save.vim" </dev/null >"$dir/said" 2>&1) || code=$?
	[ "$code" = 0 ] && [ "$(cat "$dir/$editor/result" 2>/dev/null)" = ok ] ||
		fail "$editor exits $code: $(cat "$dir/$editor/result" 2>/dev/null || cat "$dir/said")"
	echo "ok    $editor"
}
saves vim -N -u "$HOME/.vimrc" -T dumb --not-a-term
saves nvim --headless
