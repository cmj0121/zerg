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
int64_t zg_mul(int64_t a, int64_t b);
int64_t zg_div(int64_t a, int64_t b); // rounds so that zg_mod is never negative
int64_t zg_mod(int64_t a, int64_t b);
int64_t zg_pow(int64_t a, int64_t b);
int64_t zg_neg(int64_t a);

// The bits of an int are its two's complement. A shift raises unless count is from 0 up to, but not
// including, the number of bits of the type; what zg_shl moves out is lost.
int64_t zg_and(int64_t a, int64_t b);
int64_t zg_or(int64_t a, int64_t b);
int64_t zg_xor(int64_t a, int64_t b);
int64_t zg_not(int64_t a);
int64_t zg_shl(int64_t a, int64_t count);
int64_t zg_shr(int64_t a, int64_t count); // keeps the sign

// The same for a uint, a byte or a rune: max is the largest value of the type, and tells which
// one it is.
uint64_t zg_add_unsigned(uint64_t max, uint64_t a, uint64_t b);
uint64_t zg_sub_unsigned(uint64_t max, uint64_t a, uint64_t b);
uint64_t zg_mul_unsigned(uint64_t max, uint64_t a, uint64_t b);
uint64_t zg_div_unsigned(uint64_t max, uint64_t a, uint64_t b);
uint64_t zg_mod_unsigned(uint64_t max, uint64_t a, uint64_t b);
uint64_t zg_pow_unsigned(uint64_t max, uint64_t a, uint64_t b);
uint64_t zg_and_unsigned(uint64_t max, uint64_t a, uint64_t b);
uint64_t zg_or_unsigned(uint64_t max, uint64_t a, uint64_t b);
uint64_t zg_xor_unsigned(uint64_t max, uint64_t a, uint64_t b);
uint64_t zg_not_unsigned(uint64_t max, uint64_t a);
uint64_t zg_shl_unsigned(uint64_t max, uint64_t a, int64_t count);
uint64_t zg_shr_unsigned(uint64_t max, uint64_t a, int64_t count);

// A float is a double, and its arithmetic is that of IEEE-754, so it never raises. Only the int of
// zg_div_float may not exist.
double zg_add_float(double a, double b);
double zg_sub_float(double a, double b);
double zg_mul_float(double a, double b);
double zg_quotient(double a, double b);
int64_t zg_div_float(double a, double b); // zg_quotient, rounded in the direction of zg_div
double zg_pow_float(double a, int64_t b);
double zg_neg_float(double a);

// The conversions. A value that the new type cannot hold is an overflow of that type.
int64_t zg_unsigned_to_int(uint64_t n);
uint64_t zg_int_to_unsigned(uint64_t max, int64_t n);
uint64_t zg_unsigned_to_unsigned(uint64_t max, uint64_t n);
double zg_int_to_float(int64_t n); // the nearest one
double zg_unsigned_to_float(uint64_t n);
zg_str *zg_int_to_str(int64_t n); // in decimal
zg_str *zg_unsigned_to_str(uint64_t n);
zg_str *zg_float_to_str(double x); // the fewest digits that no other float is nearer to
zg_str *zg_rune_to_str(uint32_t c); // the character itself, in UTF-8
zg_str *zg_bool_to_str(bool b); // "true" or "false"

void zg_print(zg_str *text); // writes text and a line end to stdout, at once

zg_str *zg_join(zg_str *a, zg_str *b);
bool zg_same(zg_str *a, zg_str *b);

// The files of the system, for the standard library: no other file of Zerg can call these.
zg_str *zg_read_file(zg_str *path); // the whole file
// Makes s all that the file at path holds, or changes nothing and leaves nothing behind.
void zg_write_file(zg_str *path, zg_str *s);

// The builtins: what Zerg cannot express. They have the names that a compiler gives to the
// functions of a program, so a call needs no special case.

zg_str *f_arg(int64_t i); // an argument of the program; empty when there are fewer
// The folder of the running program, after links and with its "/"; empty when it cannot be found.
zg_str *f_program_folder(void);
// Tells whether path is a file below a folder, an empty one for the current folder. Each part of
// path has the case it has on the disk; that of the folder does not matter.
bool f_file_exists(zg_str *folder, zg_str *path);
int64_t f_len(zg_str *s);
int64_t f_byte_at(zg_str *s, int64_t i);
zg_str *f_slice(zg_str *s, int64_t from, int64_t to);
// Compiles C with the runtime in a folder, whose path starts at the folder of the program unless
// it starts with "/". Gives the exit code of cc, 1 when a signal ends it, 127 without a cc, or -1
// without the runtime. What cc says is shown only when ZERG_DEBUG_CC is set in the environment, and
// is not empty.
int64_t f_cc(zg_str *code, zg_str *runtime, zg_str *out);
void f_fail(zg_str *why); // says why and exits 1
void f_internal_error(zg_str *why); // says why the program itself is wrong and exits 3

#endif
