#!/bin/sh
# SPDX-License-Identifier: MIT
# Copyright (c) 2026 cmj

# Installs zerg, its runtime, the standard library and the explanations of the codes below a prefix, and the
# package of Zerg for the editors that are found. It runs from the root of the repository, after make build.
set -eu

mkdir -p "$1/bin" "$1/lib/zerg/std" "$1/lib/zerg/explain"
prefix=$(cd "$1" && pwd)

# zerg finds its runtime, the standard library and the explanations from its own folder. install(1) replaces a file,
# where cp writes into it: into a zerg that runs, or through a link.
install -m 644 src/runtime/zerg.h src/runtime/zerg.c src/runtime/*.zg "$prefix/lib/zerg/"
install -m 644 src/std/*.zg "$prefix/lib/zerg/std/"
install -m 644 src/compiler/explain/*.txt "$prefix/lib/zerg/explain/"
install -m 755 bin/zerg "$prefix/bin/zerg"
echo "installed $prefix/bin/zerg"

# An earlier make install put zerg0 there. It may be in use, so the user removes it.
if [ -e "$prefix/bin/zerg0" ]; then
	echo "$prefix/bin/zerg0 is from an earlier install and is not updated: use zerg, and remove zerg0"
fi

# package <editor> <folder of its packages>
package() {
	if ! command -v "$1" >/dev/null; then
		return 0
	fi
	folder=$2/pack/zerg/start/zerg
	mkdir -p "$folder/syntax" "$folder/ftdetect" "$folder/plugin"
	cp editors/vim/syntax/zerg.vim "$folder/syntax/"
	cp editors/vim/ftdetect/zerg.vim "$folder/ftdetect/"
	cp editors/vim/plugin/zerg.vim "$folder/plugin/"
	echo "installed $folder"
}
package vim "$HOME/.vim"
package nvim "${XDG_DATA_HOME:-$HOME/.local/share}/nvim/site"
