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

// The builtins: what Zerg cannot express. They have the names that a compiler gives to the
// functions of a program, so a call needs no special case.

zg_str *f_arg(int64_t i); // an argument of the program; empty when there are fewer
zg_str *f_read_file(zg_str *path);
int64_t f_len(zg_str *s);
int64_t f_byte_at(zg_str *s, int64_t i);
zg_str *f_slice(zg_str *s, int64_t from, int64_t to);
// Compiles C with the runtime in a folder, whose path starts at the folder of the program unless
// it starts with "/". Gives the exit code of cc, 127 without a cc, or -1 without the runtime.
int64_t f_cc(zg_str *code, zg_str *runtime, zg_str *out);
void f_fail(zg_str *why); // says why and exits 1

// The C that zerg writes. It does not know the types, so the C compiler picks the function. Each
// side of an operator goes to a variable first, so they run from left to right.

int64_t zg_number(int64_t n);
void zg_nothing(int64_t n);
bool zg_equal_int(int64_t a, int64_t b);

#define ZG_TEXT(text) ({ ZG_LITERAL(literal, text); &literal; })
#define ZG_USE(v) _Generic((v), zg_str *: zg_keep, default: zg_number)(v)
#define ZG_FREE(v) _Generic((v), zg_str *: zg_drop, default: zg_nothing)(v)
#define ZG_PLUS(a, b) \
	({ __auto_type l = a; __auto_type r = b; _Generic(l, zg_str *: zg_join, default: zg_add)(l, r); })
#define ZG_MINUS(a, b) ({ __auto_type l = a; __auto_type r = b; zg_sub(l, r); })
#define ZG_EQUAL(a, b) \
	({ __auto_type l = a; __auto_type r = b; _Generic(l, zg_str *: zg_same, default: zg_equal_int)(l, r); })
// Only an int has an order: a str would be ordered by its address, so C refuses one here.
#define ZG_INT(v) _Generic((v), int64_t: (v))
#define ZG_ORDER(a, op, b) ({ __auto_type l = a; __auto_type r = b; ZG_INT(l) op ZG_INT(r); })

#endif
