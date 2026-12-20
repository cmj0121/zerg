// SPDX-License-Identifier: MIT
// Copyright (c) 2026 cmj

// The runtime every program built with Zerg is linked with.
#ifndef ZERG_H
#define ZERG_H

// Called once before the program's main, with the arguments of the C main.
void zg_start(int argc, char **argv);

// Called once after the program's main. Returns the exit code of the program.
int zg_end(void);

#endif
