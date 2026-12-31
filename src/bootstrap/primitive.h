// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (c) 2026 cmj

// The primitives of the runtime that zerg writes as an operator of C. zerg0 puts this file into the C of a program,
// so it can call them as any other function.

static int64_t zg_unchecked_add(int64_t v_a, int64_t v_b) {
	return v_a + v_b;
}

static int64_t zg_unchecked_sub(int64_t v_a, int64_t v_b) {
	return v_a - v_b;
}

static int64_t zg_unchecked_mul(int64_t v_a, int64_t v_b) {
	return v_a * v_b;
}

static int64_t zg_unchecked_div(int64_t v_a, int64_t v_b) {
	return v_a / v_b;
}

static int64_t zg_unchecked_mod(int64_t v_a, int64_t v_b) {
	return v_a % v_b;
}
