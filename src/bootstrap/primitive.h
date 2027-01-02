// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (c) 2026 cmj

// The primitives of int.zg, str.zg and box.zg that zerg writes as an expression of C. zerg0 puts this file into the C
// of a program, so it can call them as any other function. None is static: cc warns about a static one that nothing
// calls.

// The only type of items that zerg0 has.
const zg_items items_byte = {1, 0, 0};

int64_t zg_unchecked_add(int64_t v_a, int64_t v_b) {
	return v_a + v_b;
}

int64_t zg_unchecked_sub(int64_t v_a, int64_t v_b) {
	return v_a - v_b;
}

int64_t zg_unchecked_mul(int64_t v_a, int64_t v_b) {
	return v_a * v_b;
}

int64_t zg_unchecked_div(int64_t v_a, int64_t v_b) {
	return v_a / v_b;
}

int64_t zg_unchecked_mod(int64_t v_a, int64_t v_b) {
	return v_a % v_b;
}

void *zg_offset(void *v_at, int64_t v_n) {
	return (char *)v_at + v_n;
}

int64_t zg_load_int(void *v_at) {
	return *(int64_t *)v_at;
}

void *zg_load_address(void *v_at) {
	return (void *)*(const char **)v_at;
}

int64_t zg_load_byte(void *v_at) {
	return *(uint8_t *)v_at;
}

void zg_store_int(void *v_at, int64_t v_n) {
	*(int64_t *)v_at = v_n;
}

void zg_store_address(void *v_at, void *v_a) {
	*(const char **)v_at = v_a;
}

void zg_store_byte(void *v_at, int64_t v_n) {
	*(uint8_t *)v_at = (uint8_t)v_n;
}

void *zg_state(void) {
	return &zg_globals;
}
