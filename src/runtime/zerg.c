// SPDX-License-Identifier: MIT
// Copyright (c) 2026 cmj

#include "zerg.h"

#include <inttypes.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static int64_t live; // strs that are not released

// raise_error ends the program, until a program can handle an exception.
static _Noreturn void raise_error(const char *why) {
	fprintf(stderr, "runtime error: %s\n", why);
	exit(2);
}

// make gives a str of len bytes, which the caller fills in through data. The memory holds the
// str, its bytes and a zero byte, and its size must not wrap around.
static zg_str *make(int64_t len, char **data) {
	if (len < 0 || (uint64_t)len > SIZE_MAX - sizeof(zg_str) - 1) {
		raise_error("str too long");
	}
	zg_str *s = malloc(sizeof *s + (size_t)len + 1);
	if (!s) {
		raise_error("out of memory");
	}
	*data = (char *)(s + 1);
	(*data)[len] = 0;
	*s = (zg_str){1, len, *data};
	live++;
	return s;
}

void zg_start(int argc, char **argv) {
	(void)argc;
	(void)argv;
}

int zg_end(void) {
#ifdef ZG_COUNT // only in the tests
	if (live != 0) {
		fprintf(stderr, "%" PRId64 " str never released\n", live);
		return 4;
	}
#endif
	return 0;
}

zg_str *zg_keep(zg_str *s) {
	if (s->refs > 0) {
		s->refs++;
	}
	return s;
}

void zg_drop(zg_str *s) {
	if (s->refs > 0 && --s->refs == 0) {
		live--;
		free(s);
	}
}

int64_t zg_add(int64_t a, int64_t b) {
	if (b > 0 ? a > INT64_MAX - b : a < INT64_MIN - b) {
		raise_error("int overflow");
	}
	return a + b;
}

int64_t zg_sub(int64_t a, int64_t b) {
	if (b < 0 ? a > INT64_MAX + b : a < INT64_MIN + b) {
		raise_error("int overflow");
	}
	return a - b;
}

zg_str *zg_join(zg_str *a, zg_str *b) {
	if (b->len > INT64_MAX - a->len) {
		raise_error("str too long");
	}
	char *data;
	zg_str *s = make(a->len + b->len, &data);
	memcpy(data, a->data, (size_t)a->len);
	memcpy(data + a->len, b->data, (size_t)b->len);
	zg_drop(a);
	zg_drop(b);
	return s;
}

bool zg_same(zg_str *a, zg_str *b) {
	bool same = a->len == b->len && memcmp(a->data, b->data, (size_t)a->len) == 0;
	zg_drop(a);
	zg_drop(b);
	return same;
}
