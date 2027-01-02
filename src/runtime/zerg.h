// SPDX-License-Identifier: MIT
// Copyright (c) 2026 cmj

// The runtime every program built with Zerg is linked with.
#ifndef ZERG_H
#define ZERG_H

#include <stdbool.h>
#include <stdint.h>

// A str: UTF-8 that never changes, counted by its owners. A literal has refs < 0 and is
// never released. A zero byte follows the data, and is not part of it.
typedef struct {
	int64_t refs, len;
	const char *data;
} zg_str;

#define ZG_LITERAL(name, text) static zg_str name = {-1, (int64_t)sizeof(text) - 1, text}

// What the runtime has to remember while the program runs. The runtime in Zerg reaches it through zg_state().
typedef struct {
	int64_t live; // the strs, lists and boxes that are not released
	const char *waiting; // the first zg_box that waits for its release
	int64_t waits; // how many wait, with the one that is released now
} zg_states;

extern zg_states zg_globals;

// The start of a value that may hold others of its own type: a list, and an enum that contains itself. It is
// counted by its owners as a str is. empty releases what it holds.
typedef struct zg_box {
	int64_t refs;
	const char *next; // the next one that waits for its release, as the runtime in Zerg keeps an address
	void (*empty)(struct zg_box *box);
} zg_box;

// What the runtime has to know about the type of an item, to hold items of any type. keep and drop are
// NULL for a type without owners.
typedef struct {
	int64_t size;
	void (*keep)(const void *item); // one more owner
	void (*drop)(const void *item); // one owner less
	bool (*same)(const void *a, const void *b);
	zg_str *(*text)(const void *item); // as the text of a list shows it
} zg_items;

extern const zg_items zg_int_items, zg_uint_items, zg_byte_items, zg_rune_items, zg_float_items, zg_bool_items;
extern const zg_items zg_str_items, zg_list_items; // a list knows its own items, so one is enough for every list
extern const zg_items zg_object_items;

// A list: len items one after another, with room for more, counted by their owners. It changes
// only while it has one owner, so no owner sees what another one changes.
typedef struct {
	zg_box box;
	int64_t len, room;
	const zg_items *items;
	char *data;
} zg_list;

// An object has nothing in it, and C has no struct without a member.
typedef struct {
	bool none;
} zg_object;

// Called once before the program's main, with the arguments of the C main.
void zg_start(int argc, char **argv);

// Called once after the program's main. Returns the exit code of the program.
int zg_end(void);

// Runs one test in a process of its own, prints name and how it ended, and tells zerg.
void zg_test(const char *name, void (*test)(void));

// Every function below takes over the strs and the lists it is given, and gives its result to the caller.
// What cannot be done raises a runtime exception: the program says why and exits 2.
//
// The last parameter of a function that says where it raises is at, a place of the program: its file, line and column,
// a zero byte, and the code there, as "main.zg:4:9\0a + b".

// str.zg defines these, and zg_join, zg_same and f_slice. Each void * of them is a zg_str *.
void *zg_keep(void *s); // one more owner
void zg_drop(void *s);  // one owner less
void *zg_str_of(void *from, int64_t size); // a copy of the size bytes at from
void *zg_new_str(int64_t size); // whose size bytes the caller fills in

// box.zg defines these. Each void * of them is a zg_box *, or what starts with one.
void *zg_box_of(void *from, int64_t size); // a copy of the size bytes at from, which has one owner already
void zg_keep_box(void *box);
void zg_drop_box(void *box); // needs no more of the C stack for a deep value

// int.zg defines zg_add to zg_neg, and bits.zg zg_and to zg_shr.
int64_t zg_add(int64_t a, int64_t b, const char *at);
int64_t zg_sub(int64_t a, int64_t b, const char *at);
int64_t zg_mul(int64_t a, int64_t b, const char *at);
int64_t zg_div(int64_t a, int64_t b, const char *at); // rounds so that zg_mod is never negative
int64_t zg_mod(int64_t a, int64_t b, const char *at);
int64_t zg_pow(int64_t a, int64_t b, const char *at);
int64_t zg_neg(int64_t a, const char *at);

// The bits of an int are its two's complement. A shift raises unless count is from 0 up to, but not
// including, the number of bits of the type; what zg_shl moves out is lost.
int64_t zg_and(int64_t a, int64_t b);
int64_t zg_or(int64_t a, int64_t b);
int64_t zg_xor(int64_t a, int64_t b);
int64_t zg_not(int64_t a);
int64_t zg_shl(int64_t a, int64_t count, const char *at);
int64_t zg_shr(int64_t a, int64_t count, const char *at); // keeps the sign

// The same for a uint, a byte or a rune, in unsigned.zg: max is the largest value of the type, and tells
// which one it is.
uint64_t zg_add_unsigned(uint64_t max, uint64_t a, uint64_t b, const char *at);
uint64_t zg_sub_unsigned(uint64_t max, uint64_t a, uint64_t b, const char *at);
uint64_t zg_mul_unsigned(uint64_t max, uint64_t a, uint64_t b, const char *at);
uint64_t zg_div_unsigned(uint64_t max, uint64_t a, uint64_t b, const char *at);
uint64_t zg_mod_unsigned(uint64_t max, uint64_t a, uint64_t b, const char *at);
uint64_t zg_pow_unsigned(uint64_t max, uint64_t a, uint64_t b, const char *at);
uint64_t zg_and_unsigned(uint64_t max, uint64_t a, uint64_t b);
uint64_t zg_or_unsigned(uint64_t max, uint64_t a, uint64_t b);
uint64_t zg_xor_unsigned(uint64_t max, uint64_t a, uint64_t b);
uint64_t zg_not_unsigned(uint64_t max, uint64_t a);
uint64_t zg_shl_unsigned(uint64_t max, uint64_t a, int64_t count, const char *at);
uint64_t zg_shr_unsigned(uint64_t max, uint64_t a, int64_t count, const char *at);

// float.zg defines these. A float is a double, and its arithmetic is that of IEEE-754, so it never raises. Only the
// int of zg_div_float may not exist.
double zg_add_float(double a, double b);
double zg_sub_float(double a, double b);
double zg_mul_float(double a, double b);
double zg_quotient(double a, double b);
int64_t zg_div_float(double a, double b, const char *at); // zg_quotient, rounded in the direction of zg_div
double zg_pow_float(double a, int64_t b);
double zg_neg_float(double a);

// The conversions. A value that the new type cannot hold is an overflow of that type. unsigned.zg defines the first
// three, and float.zg the next two.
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

zg_str *zg_object_to_str(zg_object o); // "()"
zg_str *zg_list_to_str(zg_list *list); // "[1, 2]"
zg_str *zg_bytes_to_str(zg_list *bytes); // the text that a list[byte] holds
// s as it is inside of another value: in quotes, with the escapes of a string in Zerg.
zg_str *zg_quote(zg_str *s);

void zg_print(zg_str *text); // writes text and a line end to stdout, at once
void zg_fail_assert(zg_str *message); // writes message and a line end to stderr, and exits 2

void *zg_join(void *a, void *b);
bool zg_same(void *a, void *b);
// Reads the character at the byte *i of s into *c, and moves *i after it. False at the end of s. It does not
// take s over.
bool zg_next_rune(const zg_str *s, int64_t *i, uint32_t *c);

zg_list *zg_keep_list(zg_list *list);
void zg_drop_list(zg_list *list);
// A list of the len values at from, which it takes over.
zg_list *zg_list_of(const zg_items *items, int64_t len, const void *from);
int64_t zg_len_list(zg_list *list);
bool zg_same_list(zg_list *a, zg_list *b);
// Where the item at i is. Neither one takes the list over. zg_change is for a change of the item: it
// first makes *list a list with only one owner.
void *zg_item(const zg_list *list, int64_t i);
void *zg_change(zg_list **list, int64_t i);
// Each one first makes *list a list with only one owner. zg_append and zg_insert take the value at from over,
// and zg_pop and zg_remove move the item to to. An i may be the length only for zg_insert.
void zg_append(zg_list **list, const void *from);
void zg_insert(zg_list **list, int64_t i, const void *from);
void zg_pop(zg_list **list, void *to);
void zg_remove(zg_list **list, int64_t i, void *to);

// For the runtime in Zerg: ends the program with a runtime error at a place, and shows the values there, which may be
// empty.
void zg_raise(zg_str *why, zg_str *values, const char *at);
void zg_raise_error(zg_str *why); // the same without a place

// For the runtime in Zerg: the memory of the system.
void *zg_allocate(int64_t size); // size bytes, or a runtime error
void zg_free(void *at);
void zg_copy_bytes(void *to, const void *from, int64_t size); // the two never overlap
bool zg_same_bytes(const void *a, const void *b, int64_t size); // whether both hold the same
// Where the first such byte of at is, from from on and before to, or -1. from is never above to.
int64_t zg_find_byte(const char *at, int64_t byte, int64_t from, int64_t to);

// For the runtime in Zerg: releases what the zg_box at at holds, with the empty of it.
void zg_empty_box(void *at);

// The files of the system, for the standard library: no other file of Zerg can call these.
zg_str *zg_read_file(zg_str *path); // the whole file, which is UTF-8
zg_list *zg_read_bytes(zg_str *path); // the whole file, as a list[byte]
// Makes s all that the file at path holds, or changes nothing and leaves nothing behind.
void zg_write_file(zg_str *path, zg_str *s);
// For the standard library too: where the first part of s from from on starts, or -1. An empty part is at from. str.zg
// has it.
int64_t zg_find(void *s, void *part, int64_t from);

// The builtins: what Zerg cannot express. They have the names that a compiler gives to the
// functions of a program, so a call needs no special case.

zg_str *f_arg(int64_t i); // an argument of the program; empty when there are fewer
// The folder of the running program, after links and with its "/"; empty when it cannot be found.
zg_str *f_program_folder(void);
// Tells whether path is a file below a folder, an empty one for the current folder. Each part of
// path has the case it has on the disk; that of the folder does not matter.
bool f_file_exists(zg_str *folder, zg_str *path);
int64_t zg_len(void *s); // these two only read s, and leave it its owners
int64_t zg_byte_at(void *s, int64_t i);
int64_t f_len(void *s); // of a str, as in f_byte_at; str.zg has both
int64_t f_byte_at(void *s, int64_t i);
void *f_slice(void *s, int64_t from, int64_t to);
// Compiles C and links it with the runtime in a folder, whose path starts at the folder of the program unless
// it starts with "/". code may hold several C files, with a zero byte between two: each becomes an object file
// of its own. When code starts with a zero byte, the folder of the project and one more zero byte come before the
// first file, and the object files come from the cache when it has them. Gives the exit code of the first cc that fails, 1 when a signal ends it, 127 without a cc, or -1
// without the runtime. What cc says is shown only when ZERG_DEBUG_CC is set in the environment, and
// is not empty.
int64_t f_cc(zg_str *code, zg_str *runtime, zg_str *out);
// Compiles C as cc does, into a new folder for temporary files, and runs the program with the arguments of
// this one from the one at from on. Then it ends this one with the exit code of the program, or 128 and the
// number of the signal that ended it, and leaves no program behind. When cc fails, it gives what cc gives.
int64_t f_run_c(zg_str *code, zg_str *runtime, int64_t from);
// Goes on once for each file of tests, in a process of its own, and gives the file: the one at path, or all those
// below the current folder when path is empty. This process waits, counts what zg_test tells, and ends.
zg_str *f_test_file(zg_str *path);
void f_fail(zg_str *why); // says why and exits 1
void f_internal_error(zg_str *why); // says why the program itself is wrong and exits 3

#endif
