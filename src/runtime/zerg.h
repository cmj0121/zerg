// SPDX-License-Identifier: MIT
// Copyright (c) 2026 cmj

// The runtime every program built with Zerg is linked with.
#ifndef ZERG_H
#define ZERG_H

#include <stdbool.h>
#include <stdint.h>

// A str: bytes that never change, counted by their owners. A literal has refs < 0 and is
// never released. A zero byte follows the data, and is not part of it.
typedef struct {
	int64_t refs, len;
	const char *data;
} zg_str;

#define ZG_LITERAL(name, text) static zg_str name = {-1, (int64_t)sizeof(text) - 1, text}

// Called once before the program's main, with the arguments of the C main.
void zg_start(int argc, char **argv);

// Called once after the program's main. Returns the exit code of the program.
int zg_end(void);

// Every function below takes over the strs it is given, and gives its result to the caller.
// What cannot be done raises a runtime exception: the program says why and exits 2.

zg_str *zg_keep(zg_str *s); // one more owner
void zg_drop(zg_str *s);    // one owner less

int64_t zg_add(int64_t a, int64_t b);
int64_t zg_sub(int64_t a, int64_t b);
zg_str *zg_join(zg_str *a, zg_str *b);
bool zg_same(zg_str *a, zg_str *b);

#endif
