#!/bin/sh
# SPDX-License-Identifier: MIT
# Copyright (c) 2026 cmj

# limited.sh <CPU seconds> <real seconds> <command> [argument...]: runs the command, and ends it when it uses more
# CPU time, which a busy machine changes little, or when it takes more real time, as one that hangs does. A process
# that the command starts has the same limit of CPU time for itself.
set -eu

ulimit -S -t "$1"
shift
exec perl -e 'alarm shift; exec @ARGV or die "$ARGV[0]: $!\n"' "$@"
