// SPDX-License-Identifier: MIT
// Copyright (c) 2026 cmj

#define _XOPEN_SOURCE 700 // POSIX.1-2008, with realpath
#define _DARWIN_C_SOURCE // mkdtemp, which macOS hides from POSIX

#include "zerg.h"

#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <float.h>
#include <inttypes.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/types.h>
#include <sys/wait.h>
#include <unistd.h>

// A float is the same on every platform only when a double is the binary64 of IEEE-754, and is not
// computed with more bits than it holds.
_Static_assert(FLT_RADIX == 2 && DBL_MANT_DIG == 53 && DBL_MAX_EXP == 1024, "a double is not a binary64");
_Static_assert(FLT_EVAL_METHOD == 0, "a double is computed with more bits than it holds");

static int arg_count;
static char **arg_values;
static int64_t live; // strs and boxes that are not released

// raise_error ends the program, until a program can handle an exception.
static _Noreturn void raise_error(const char *why) {
	fprintf(stderr, "runtime error: %s\n", why);
	exit(2);
}

static _Noreturn void raise_about(zg_str *path, const char *why) {
	fprintf(stderr, "runtime error: %s: %s\n", path->data, why);
	exit(2);
}

// A path is a str without a zero byte: C would stop reading it there, at another file.
static const char *path_of(zg_str *path) {
	if (memchr(path->data, 0, (size_t)path->len)) {
		raise_about(path, "a path cannot hold a zero byte");
	}
	return path->data;
}

// Tells whether a file starts as a program of ELF or Mach-O does, so a source with the mode of
// a program is still not one.
static bool is_program(const char *path) {
	static const unsigned char magic[][4] = {
		{0x7f, 'E', 'L', 'F'}, {0xcf, 0xfa, 0xed, 0xfe}, {0xce, 0xfa, 0xed, 0xfe}, {0xca, 0xfe, 0xba, 0xbe},
	};
	unsigned char head[4] = {0};
	FILE *file = fopen(path, "rb");
	size_t n = file ? fread(head, 1, sizeof head, file) : 0;
	if (file) {
		fclose(file);
	}
	for (size_t i = 0; n == sizeof head && i < sizeof magic / sizeof magic[0]; i++) {
		if (memcmp(head, magic[i], sizeof head) == 0) {
			return true;
		}
	}
	return false;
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

// What is in memory already is shorter than the largest int.
static zg_str *copy(const char *from, size_t len) {
	char *data;
	zg_str *s = make((int64_t)len, &data);
	memcpy(data, from, len);
	return s;
}

// Tells whether len bytes are UTF-8: no overlong form, no surrogate and nothing above U+10FFFF.
static bool is_utf8(const char *from, size_t len) {
	const unsigned char *bytes = (const unsigned char *)from;
	size_t i = 0;
	while (i < len) {
		unsigned char c = bytes[i++];
		if (c < 0x80) {
			continue;
		}
		size_t more = c >= 0xC2 && c <= 0xDF ? 1 : c >= 0xE0 && c <= 0xEF ? 2 : c >= 0xF0 && c <= 0xF4 ? 3 : 0;
		if (more == 0 || more > len - i) {
			return false;
		}
		// Only the second byte is ever narrower than the others.
		unsigned char low = c == 0xE0 ? 0xA0 : c == 0xF0 ? 0x90 : 0x80;
		unsigned char high = c == 0xED ? 0x9F : c == 0xF4 ? 0x8F : 0xBF;
		for (; more > 0; more--, i++) {
			if (bytes[i] < low || bytes[i] > high) {
				return false;
			}
			low = 0x80;
			high = 0xBF;
		}
	}
	return true;
}

void zg_start(int argc, char **argv) {
	arg_count = argc;
	arg_values = argv;
}

int zg_end(void) {
#ifdef ZG_COUNT // only in the tests
	if (live != 0) {
		fprintf(stderr, "%" PRId64 " values never released\n", live);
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

void *zg_box_of(const void *from, uint64_t size, void (*empty)(zg_box *box)) {
	zg_box *box = malloc((size_t)size);
	if (!box) {
		raise_error("out of memory");
	}
	memcpy(box, from, (size_t)size);
	*box = (zg_box){1, NULL, empty};
	live++;
	return box;
}

void zg_keep_box(zg_box *box) {
	box->refs++;
}

// To empty a box drops the boxes in it, also those that start a list. They only wait here, and the first call
// releases them one after another, so the calls are never deeper than for one box.
void zg_drop_box(zg_box *box) {
	static zg_box *waiting;
	static bool releasing;
	if (--box->refs > 0) {
		return;
	}
	box->next = waiting;
	waiting = box;
	if (releasing) {
		return;
	}
	releasing = true;
	while (waiting) {
		box = waiting;
		waiting = box->next;
		(*box->empty)(box);
		live--;
		free(box);
	}
	releasing = false;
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

int64_t zg_mul(int64_t a, int64_t b) {
	bool fits = a > 0 ? (b > 0 ? a <= INT64_MAX / b : b >= INT64_MIN / a)
	                  : (b > 0 ? a >= INT64_MIN / b : a == 0 || b >= INT64_MAX / a);
	if (!fits) {
		raise_error("int overflow");
	}
	return a * b;
}

// C rounds toward zero, so its remainder has the sign of a. A negative one moves up by the size
// of b, and the quotient moves with it.
int64_t zg_div(int64_t a, int64_t b) {
	if (b == 0) {
		raise_error("division by zero");
	}
	if (a == INT64_MIN && b == -1) {
		raise_error("int overflow");
	}
	return a / b - (a % b < 0 ? (b > 0 ? 1 : -1) : 0);
}

int64_t zg_mod(int64_t a, int64_t b) {
	if (b == 0) {
		raise_error("division by zero");
	}
	if (b == -1) { // C leaves the smallest int % -1 undefined
		return 0;
	}
	int64_t rest = a % b;
	return rest >= 0 ? rest : b > 0 ? rest + b : rest - b;
}

int64_t zg_pow(int64_t a, int64_t b) {
	if (b < 0) {
		raise_error("negative exponent");
	}
	int64_t result = 1;
	for (;;) {
		if (b % 2 == 1) {
			result = zg_mul(result, a);
		}
		b /= 2;
		if (b == 0) {
			return result;
		}
		a = zg_mul(a, a); // the result still takes this square, so it overflows only with the result
	}
}

int64_t zg_neg(int64_t a) {
	return zg_sub(0, a);
}

// The int with these bits. C leaves it to the compiler what a cast gives above the largest int.
static int64_t from_bits(uint64_t bits) {
	return bits <= INT64_MAX ? (int64_t)bits : -1 - (int64_t)(UINT64_MAX - bits);
}

int64_t zg_and(int64_t a, int64_t b) {
	return from_bits((uint64_t)a & (uint64_t)b);
}

int64_t zg_or(int64_t a, int64_t b) {
	return from_bits((uint64_t)a | (uint64_t)b);
}

int64_t zg_xor(int64_t a, int64_t b) {
	return from_bits((uint64_t)a ^ (uint64_t)b);
}

int64_t zg_not(int64_t a) {
	return -1 - a;
}

// C leaves a shift by any other count undefined.
static void check_count(int64_t count, int64_t bits) {
	if (count < 0 || count >= bits) {
		raise_error("shift count out of range");
	}
}

int64_t zg_shl(int64_t a, int64_t count) {
	check_count(count, 64);
	return from_bits((uint64_t)a << count);
}

// C leaves it to the compiler what moves into a negative number, so only others are shifted.
int64_t zg_shr(int64_t a, int64_t count) {
	check_count(count, 64);
	return a >= 0 ? a >> count : -1 - ((-1 - a) >> count);
}

static _Noreturn void raise_overflow(uint64_t max) {
	raise_error(max == UINT8_MAX ? "byte overflow" : max == UINT32_MAX ? "rune overflow" : "uint overflow");
}

uint64_t zg_add_unsigned(uint64_t max, uint64_t a, uint64_t b) {
	if (a > max - b) {
		raise_overflow(max);
	}
	return a + b;
}

uint64_t zg_sub_unsigned(uint64_t max, uint64_t a, uint64_t b) {
	if (a < b) {
		raise_overflow(max);
	}
	return a - b;
}

uint64_t zg_mul_unsigned(uint64_t max, uint64_t a, uint64_t b) {
	if (b != 0 && a > max / b) {
		raise_overflow(max);
	}
	return a * b;
}

// No quotient and no remainder is larger than a, so max is not needed.
uint64_t zg_div_unsigned(uint64_t max, uint64_t a, uint64_t b) {
	(void)max;
	if (b == 0) {
		raise_error("division by zero");
	}
	return a / b;
}

uint64_t zg_mod_unsigned(uint64_t max, uint64_t a, uint64_t b) {
	(void)max;
	if (b == 0) {
		raise_error("division by zero");
	}
	return a % b;
}

uint64_t zg_pow_unsigned(uint64_t max, uint64_t a, uint64_t b) {
	uint64_t result = 1;
	for (;;) {
		if (b % 2 == 1) {
			result = zg_mul_unsigned(max, result, a);
		}
		b /= 2;
		if (b == 0) {
			return result;
		}
		a = zg_mul_unsigned(max, a, a); // as in zg_pow
	}
}

// No bit is above those of a and b, so max is not needed.
uint64_t zg_and_unsigned(uint64_t max, uint64_t a, uint64_t b) {
	(void)max;
	return a & b;
}

uint64_t zg_or_unsigned(uint64_t max, uint64_t a, uint64_t b) {
	(void)max;
	return a | b;
}

uint64_t zg_xor_unsigned(uint64_t max, uint64_t a, uint64_t b) {
	(void)max;
	return a ^ b;
}

uint64_t zg_not_unsigned(uint64_t max, uint64_t a) {
	return max - a;
}

static int64_t bits_of(uint64_t max) {
	return max == UINT8_MAX ? 8 : max == UINT32_MAX ? 32 : 64;
}

uint64_t zg_shl_unsigned(uint64_t max, uint64_t a, int64_t count) {
	check_count(count, bits_of(max));
	return (a << count) & max;
}

uint64_t zg_shr_unsigned(uint64_t max, uint64_t a, int64_t count) {
	check_count(count, bits_of(max));
	return a >> count;
}

double zg_add_float(double a, double b) {
	return a + b;
}

double zg_sub_float(double a, double b) {
	return a - b;
}

double zg_mul_float(double a, double b) {
	return a * b;
}

double zg_quotient(double a, double b) {
	return a / b;
}

// C leaves the cast of a double undefined when the int cannot hold it. Both limits are powers of 2,
// so they are exact.
int64_t zg_div_float(double a, double b) {
	if (b == 0) {
		raise_error("division by zero");
	}
	double quotient = a / b;
	if (quotient != quotient) {
		raise_error("NaN is not an int");
	}
	if (quotient < -0x1p63 || quotient >= 0x1p63) {
		raise_error("int overflow");
	}
	int64_t whole = (int64_t)quotient; // toward zero; one with a fraction is far from the limits
	if (b > 0) {
		return (double)whole > quotient ? whole - 1 : whole;
	}
	return (double)whole < quotient ? whole + 1 : whole;
}

static double power(double a, uint64_t b) {
	double result = 1;
	for (;;) {
		if (b % 2 == 1) {
			result *= a;
		}
		b /= 2;
		if (b == 0) {
			return result;
		}
		a *= a;
	}
}

double zg_pow_float(double a, int64_t b) {
	if (b >= 0) {
		return power(a, (uint64_t)b);
	}
	uint64_t size = 0 - (uint64_t)b;
	double whole = power(a, size);
	// The power may be too large for a double when one divided by it is not too small.
	return whole > DBL_MAX || whole < -DBL_MAX ? power(1 / a, size) : 1 / whole;
}

double zg_neg_float(double a) {
	return -a;
}

double zg_int_to_float(int64_t n) {
	return (double)n;
}

double zg_unsigned_to_float(uint64_t n) {
	return (double)n;
}

int64_t zg_unsigned_to_int(uint64_t n) {
	if (n > INT64_MAX) {
		raise_error("int overflow");
	}
	return (int64_t)n;
}

uint64_t zg_int_to_unsigned(uint64_t max, int64_t n) {
	if (n < 0) {
		raise_overflow(max);
	}
	return zg_unsigned_to_unsigned(max, (uint64_t)n);
}

uint64_t zg_unsigned_to_unsigned(uint64_t max, uint64_t n) {
	if (n > max) {
		raise_overflow(max);
	}
	return n;
}

// The largest number has 20 digits, and the longest one with a sign has 19.
static zg_str *decimal(uint64_t n, bool minus) {
	char text[20];
	size_t at = sizeof text;
	do {
		text[--at] = (char)('0' + n % 10);
		n /= 10;
	} while (n > 0);
	if (minus) {
		text[--at] = '-';
	}
	return copy(text + at, sizeof text - at);
}

zg_str *zg_int_to_str(int64_t n) {
	return n < 0 ? decimal(0 - (uint64_t)n, true) : decimal((uint64_t)n, false);
}

zg_str *zg_unsigned_to_str(uint64_t n) {
	return decimal(n, false);
}

// A natural number, its lowest 32 bits first. The largest one below is less than 2 ** 1140: ten
// times the scale of the smallest double, 2 ** 1076, or of the largest one.
enum { WORDS = 36 };
typedef struct {
	uint32_t words[WORDS];
} big;

static void big_scale(big *a, uint32_t by) {
	uint64_t carry = 0;
	for (size_t i = 0; i < WORDS; i++) {
		carry += (uint64_t)a->words[i] * by;
		a->words[i] = (uint32_t)(carry & UINT32_MAX);
		carry >>= 32;
	}
}

// n * 2 ** shift
static big big_of(uint64_t n, int shift) {
	big a = {{(uint32_t)(n & UINT32_MAX), (uint32_t)(n >> 32)}};
	for (; shift >= 31; shift -= 31) {
		big_scale(&a, (uint32_t)1 << 31);
	}
	big_scale(&a, (uint32_t)1 << shift);
	return a;
}

static big big_sum(const big *a, const big *b) {
	big sum;
	uint64_t carry = 0;
	for (size_t i = 0; i < WORDS; i++) {
		carry += (uint64_t)a->words[i] + b->words[i];
		sum.words[i] = (uint32_t)(carry & UINT32_MAX);
		carry >>= 32;
	}
	return sum;
}

// Takes b, which is not larger, from a.
static void big_take(big *a, const big *b) {
	uint64_t borrow = 0;
	for (size_t i = 0; i < WORDS; i++) {
		uint64_t taken = b->words[i] + borrow;
		borrow = a->words[i] < taken;
		a->words[i] = (uint32_t)((a->words[i] + (borrow << 32) - taken) & UINT32_MAX);
	}
}

// Below 0, 0 or above 0, as a is less than, equal to or larger than b.
static int big_compare(const big *a, const big *b) {
	for (size_t i = WORDS; i > 0; i--) {
		if (a->words[i - 1] != b->words[i - 1]) {
			return a->words[i - 1] < b->words[i - 1] ? -1 : 1;
		}
	}
	return 0;
}

// shortest writes the fewest digits that are read as fraction * 2 ** exponent again, the nearest
// ones if there are more. It gives their number, and in point how many are before the point; that
// is below 0 when zeros follow the point. This is the free-format algorithm of Steele and White:
// with whole numbers only, so no step rounds.
static int shortest(uint64_t fraction, int exponent, char digits[17], int *point) {
	// The value is rest / scale. Whatever is nearer to it than below or above, both also over
	// scale, is read as it; a distance of exactly that is too when the fraction is even.
	bool even = fraction % 2 == 0;
	// At a power of 2, the double below is half as far away as the one above.
	bool near = fraction == UINT64_C(1) << 52 && exponent > -1074;
	int up = exponent > 0 ? exponent : 0;
	big rest = big_of(fraction * 4, up);
	big scale = big_of(4, up - exponent);
	big below = big_of(near ? 1 : 2, up);
	big above = big_of(2, up);

	*point = 0;
	for (;;) { // until the value, or what is read as it, is below 1
		big top = big_sum(&rest, &above);
		if (big_compare(&top, &scale) < (even ? 0 : 1)) {
			break;
		}
		big_scale(&scale, 10);
		++*point;
	}
	for (;;) { // until ten times that is not
		big top = big_sum(&rest, &above);
		big_scale(&top, 10);
		if (big_compare(&top, &scale) >= (even ? 0 : 1)) {
			break;
		}
		big_scale(&rest, 10);
		big_scale(&below, 10);
		big_scale(&above, 10);
		--*point;
	}

	int count = 0;
	for (;;) {
		big_scale(&rest, 10);
		big_scale(&below, 10);
		big_scale(&above, 10);
		int digit = 0;
		while (big_compare(&rest, &scale) >= 0) {
			big_take(&rest, &scale);
			digit++;
		}
		big top = big_sum(&rest, &above);
		bool low = big_compare(&rest, &below) < (even ? 1 : 0);
		bool high = big_compare(&top, &scale) >= (even ? 0 : 1);
		if (low || high) {
			big twice = big_sum(&rest, &rest);
			int half = big_compare(&twice, &scale);
			bool more = low && high ? half > 0 || (half == 0 && digit % 2 == 1) : high;
			digits[count++] = (char)('0' + digit + more);
			return count;
		}
		digits[count++] = (char)('0' + digit);
	}
}

// The text is a FLOAT of Zerg, so there is always a point or an exponent. The exponent comes where
// a value has more digits before the point than a double can tell apart, or many zeros after it.
zg_str *zg_float_to_str(double x) {
	if (x != x) {
		return copy("NaN", 3); // the sign of a NaN differs between processors
	}
	uint64_t bits;
	memcpy(&bits, &x, sizeof bits);
	char text[32]; // the longest one is as -1.2345678901234567e-100
	size_t len = 0;
	if (bits >> 63) {
		text[len++] = '-';
	}
	uint64_t fraction = bits & ((UINT64_C(1) << 52) - 1);
	int exponent = (int)(bits >> 52 & 0x7FF);
	if (exponent == 0x7FF) {
		memcpy(text + len, "Inf", 3);
		return copy(text, len + 3);
	}
	char digits[17] = "0";
	int count = 1, point = 1;
	if (exponent > 0) {
		count = shortest(fraction | UINT64_C(1) << 52, exponent - 1075, digits, &point);
	} else if (fraction > 0) {
		count = shortest(fraction, -1074, digits, &point);
	}

	bool plain = point > -4 && point <= 16;
	int before = plain ? point : 1; // the digits before the point
	if (before <= 0) {
		text[len++] = '0';
	}
	for (int i = 0; i < before; i++) {
		text[len++] = i < count ? digits[i] : '0';
	}
	if (plain || count > 1) {
		text[len++] = '.';
		for (int i = before; i < 0; i++) {
			text[len++] = '0';
		}
		for (int i = before > 0 ? before : 0; i < count; i++) {
			text[len++] = digits[i];
		}
		if (count <= before) {
			text[len++] = '0';
		}
	}
	if (plain) {
		return copy(text, len);
	}
	text[len++] = 'e';
	return zg_join(copy(text, len), zg_int_to_str(point - 1));
}

zg_str *zg_rune_to_str(uint32_t c) {
	if (c > 0x10FFFF || (c >= 0xD800 && c <= 0xDFFF)) {
		raise_error("invalid rune");
	}
	// Each byte after the first holds 6 bits, and the first one says how many follow.
	size_t more = c < 0x80 ? 0 : c < 0x800 ? 1 : c < 0x10000 ? 2 : 3;
	static const unsigned char lead[] = {0, 0xC0, 0xE0, 0xF0};
	unsigned char bytes[4];
	for (size_t i = more; i > 0; i--) {
		bytes[i] = (unsigned char)(0x80 | (c & 0x3F));
		c >>= 6;
	}
	bytes[0] = (unsigned char)(lead[more] | c);
	return copy((const char *)bytes, more + 1);
}

bool zg_next_rune(const zg_str *s, int64_t *i, uint32_t *c) {
	if (*i >= s->len) {
		return false;
	}
	// A str is UTF-8, so the first byte tells how many follow, and each of them holds 6 bits.
	const unsigned char *bytes = (const unsigned char *)s->data + *i;
	int64_t more = bytes[0] < 0x80 ? 0 : bytes[0] < 0xE0 ? 1 : bytes[0] < 0xF0 ? 2 : 3;
	static const unsigned char mask[] = {0x7F, 0x1F, 0x0F, 0x07};
	uint32_t code = bytes[0] & mask[more];
	for (int64_t k = 1; k <= more; k++) {
		code = (code << 6) | (bytes[k] & 0x3Fu);
	}
	*c = code;
	*i += more + 1;
	return true;
}

zg_str *zg_bool_to_str(bool b) {
	return b ? copy("true", 4) : copy("false", 5);
}

zg_str *zg_object_to_str(zg_object o) {
	(void)o;
	return copy("()", 2);
}

// The character after the '\\' that stands for c in a string of Zerg, or 0 when c stands for itself.
static char escape_of(char c) {
	return c == '\n' ? 'n' : c == '\r' ? 'r' : c == '\t' ? 't' : c == 0 ? '0' : c == '"' || c == '\\' ? c : 0;
}

zg_str *zg_quote(zg_str *s) {
	int64_t len = 2;
	for (int64_t i = 0; i < s->len; i++) {
		int64_t size = escape_of(s->data[i]) ? 2 : 1;
		if (len > INT64_MAX - size) {
			raise_error("str too long");
		}
		len += size;
	}
	char *data;
	zg_str *quoted = make(len, &data);
	*data++ = '"';
	for (int64_t i = 0; i < s->len; i++) {
		char escape = escape_of(s->data[i]);
		if (escape) {
			*data++ = '\\';
		}
		*data++ = escape ? escape : s->data[i];
	}
	*data = '"';
	zg_drop(s);
	return quoted;
}

// Nothing stays in the buffer of stdout: however the program ends, what it printed is written, and
// what cannot be written raises here.
void zg_print(zg_str *text) {
	size_t len = (size_t)text->len;
	if (fwrite(text->data, 1, len, stdout) != len || fwrite("\n", 1, 1, stdout) != 1 || fflush(stdout) != 0) {
		const char *why = strerror(errno);
		raise_about(copy("stdout", 6), why);
	}
	zg_drop(text);
}

// say writes a line on stderr, also the text after a zero byte in it.
static void say(zg_str *text) {
	fwrite(text->data, 1, (size_t)text->len, stderr);
	fwrite("\n", 1, 1, stderr);
}

// An assert that is false is a runtime exception, but its message tells the place, so it is not said
// to be a runtime error.
void zg_fail_assert(zg_str *message) {
	say(message);
	exit(2);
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

// The items of a list, for each type. C has no function for any type, so each one reads its own.

static void keep_str(const void *item) {
	zg_keep(*(zg_str *const *)item);
}

static void drop_str(const void *item) {
	zg_drop(*(zg_str *const *)item);
}

static void keep_list(const void *item) {
	zg_keep_list(*(zg_list *const *)item);
}

static void drop_list(const void *item) {
	zg_drop_list(*(zg_list *const *)item);
}

static bool same_int(const void *a, const void *b) {
	return *(const int64_t *)a == *(const int64_t *)b;
}

static bool same_uint(const void *a, const void *b) {
	return *(const uint64_t *)a == *(const uint64_t *)b;
}

static bool same_byte(const void *a, const void *b) {
	return *(const uint8_t *)a == *(const uint8_t *)b;
}

static bool same_rune(const void *a, const void *b) {
	return *(const uint32_t *)a == *(const uint32_t *)b;
}

static bool same_float(const void *a, const void *b) {
	return *(const double *)a == *(const double *)b;
}

static bool same_bool(const void *a, const void *b) {
	return *(const bool *)a == *(const bool *)b;
}

static bool same_str(const void *a, const void *b) {
	return zg_same(zg_keep(*(zg_str *const *)a), zg_keep(*(zg_str *const *)b));
}

static bool same_list(const void *a, const void *b) {
	return zg_same_list(zg_keep_list(*(zg_list *const *)a), zg_keep_list(*(zg_list *const *)b));
}

// An object has only one value.
static bool same_object(const void *a, const void *b) {
	(void)a;
	(void)b;
	return true;
}

static zg_str *text_int(const void *item) {
	return zg_int_to_str(*(const int64_t *)item);
}

static zg_str *text_uint(const void *item) {
	return zg_unsigned_to_str(*(const uint64_t *)item);
}

static zg_str *text_byte(const void *item) {
	return zg_unsigned_to_str(*(const uint8_t *)item);
}

static zg_str *text_rune(const void *item) {
	return zg_rune_to_str(*(const uint32_t *)item);
}

static zg_str *text_float(const void *item) {
	return zg_float_to_str(*(const double *)item);
}

static zg_str *text_bool(const void *item) {
	return zg_bool_to_str(*(const bool *)item);
}

static zg_str *text_str(const void *item) {
	return zg_quote(zg_keep(*(zg_str *const *)item));
}

static zg_str *text_list(const void *item) {
	return zg_list_to_str(zg_keep_list(*(zg_list *const *)item));
}

static zg_str *text_object(const void *item) {
	return zg_object_to_str(*(const zg_object *)item);
}

const zg_items zg_int_items = {sizeof(int64_t), NULL, NULL, same_int, text_int};
const zg_items zg_uint_items = {sizeof(uint64_t), NULL, NULL, same_uint, text_uint};
const zg_items zg_byte_items = {sizeof(uint8_t), NULL, NULL, same_byte, text_byte};
const zg_items zg_rune_items = {sizeof(uint32_t), NULL, NULL, same_rune, text_rune};
const zg_items zg_float_items = {sizeof(double), NULL, NULL, same_float, text_float};
const zg_items zg_bool_items = {sizeof(bool), NULL, NULL, same_bool, text_bool};
const zg_items zg_str_items = {sizeof(zg_str *), keep_str, drop_str, same_str, text_str};
const zg_items zg_list_items = {sizeof(zg_list *), keep_list, drop_list, same_list, text_list};
const zg_items zg_object_items = {sizeof(zg_object), NULL, NULL, same_object, text_object};

static void empty_list(zg_box *box) {
	zg_list *list = (zg_list *)box;
	for (int64_t i = 0; list->items->drop && i < list->len; i++) {
		(*list->items->drop)(zg_item(list, i));
	}
	free(list->data);
}

zg_list *zg_list_of(const zg_items *items, int64_t len, const void *from) {
	zg_list *list = malloc(sizeof *list);
	char *data = NULL;
	if (len > 0) { // the values are in memory already, so their size does not wrap around
		data = malloc((size_t)(len * items->size));
	}
	if (!list || (len > 0 && !data)) {
		raise_error("out of memory");
	}
	if (len > 0) {
		memcpy(data, from, (size_t)(len * items->size));
	}
	*list = (zg_list){{1, NULL, empty_list}, len, len, items, data};
	live++;
	return list;
}

zg_list *zg_keep_list(zg_list *list) {
	zg_keep_box(&list->box);
	return list;
}

void zg_drop_list(zg_list *list) {
	zg_drop_box(&list->box);
}

int64_t zg_len_list(zg_list *list) {
	int64_t len = list->len;
	zg_drop_list(list);
	return len;
}

bool zg_same_list(zg_list *a, zg_list *b) {
	bool same = a->len == b->len;
	for (int64_t i = 0; same && i < a->len; i++) {
		same = (*a->items->same)(zg_item(a, i), zg_item(b, i));
	}
	zg_drop_list(a);
	zg_drop_list(b);
	return same;
}

void *zg_item(const zg_list *list, int64_t i) {
	if (i < 0 || i >= list->len) {
		raise_error("list index out of range");
	}
	return list->data + i * list->items->size;
}

// own makes *list a list with only one owner, and returns it.
static zg_list *own(zg_list **list) {
	zg_list *old = *list;
	if (old->box.refs > 1) {
		*list = zg_list_of(old->items, old->len, old->data);
		for (int64_t k = 0; old->items->keep && k < old->len; k++) {
			(*old->items->keep)(zg_item(old, k));
		}
		old->box.refs--;
	}
	return *list;
}

void *zg_change(zg_list **list, int64_t i) {
	return zg_item(own(list), i);
}

void zg_append(zg_list **list, const void *from) {
	zg_insert(list, (*list)->len, from);
}

// The room doubles, so the time of n calls of zg_append grows only with n.
void zg_insert(zg_list **list, int64_t i, const void *from) {
	if (i < 0 || i > (*list)->len) {
		raise_error("list index out of range");
	}
	zg_list *mine = own(list);
	int64_t size = mine->items->size;
	if (mine->len == mine->room) {
		int64_t room = mine->room > 0 ? mine->room : 2;
		if ((uint64_t)room > SIZE_MAX / 4 / (uint64_t)size) {
			raise_error("list too long");
		}
		char *data = realloc(mine->data, (size_t)(2 * room * size));
		if (!data) {
			raise_error("out of memory");
		}
		mine->data = data;
		mine->room = 2 * room;
	}
	char *place = mine->data + i * size;
	memmove(place + size, place, (size_t)((mine->len - i) * size));
	memcpy(place, from, (size_t)size);
	mine->len++;
}

void zg_pop(zg_list **list, void *to) {
	if ((*list)->len == 0) {
		raise_error("pop from an empty list");
	}
	zg_remove(list, (*list)->len - 1, to);
}

void zg_remove(zg_list **list, int64_t i, void *to) {
	zg_list *mine = own(list);
	int64_t size = mine->items->size;
	char *place = zg_item(mine, i);
	memcpy(to, place, (size_t)size);
	mine->len--;
	memmove(place, place + size, (size_t)((mine->len - i) * size));
}

// Adds the len bytes at from to the *used ones at data, which has room for *room, and gives the new place
// of data.
static char *append(char *data, size_t *used, size_t *room, const char *from, size_t len) {
	if (len > SIZE_MAX / 2 - *used) {
		raise_error("str too long");
	}
	if (*used + len > *room) {
		*room = 2 * (*used + len);
		data = realloc(data, *room);
		if (!data) {
			raise_error("out of memory");
		}
	}
	memcpy(data + *used, from, len);
	*used += len;
	return data;
}

zg_str *zg_list_to_str(zg_list *list) {
	size_t used = 0, room = 0;
	char *data = append(NULL, &used, &room, "[", 1);
	for (int64_t i = 0; i < list->len; i++) {
		if (i > 0) {
			data = append(data, &used, &room, ", ", 2);
		}
		zg_str *text = (*list->items->text)(zg_item(list, i));
		data = append(data, &used, &room, text->data, (size_t)text->len);
		zg_drop(text);
	}
	data = append(data, &used, &room, "]", 1);
	zg_str *s = copy(data, used);
	free(data);
	zg_drop_list(list);
	return s;
}

zg_str *zg_bytes_to_str(zg_list *bytes) {
	size_t len = (size_t)bytes->len;
	if (!is_utf8(bytes->data, len)) {
		raise_error("list[byte] is not UTF-8");
	}
	zg_str *s = len > 0 ? copy(bytes->data, len) : copy("", 0); // an empty list may have no data
	zg_drop_list(bytes);
	return s;
}

// read_open gives the bytes of an open file up to its end, which the caller releases, and their number in length. It
// gives NULL when the file cannot be read, and errno tells why.
static char *read_open(FILE *file, size_t *length) {
	char *text = NULL;
	size_t len = 0, size = 0, n;
	do {
		if (len == size) {
			size = size ? size * 2 : 4096;
			text = realloc(text, size);
			if (!text) {
				raise_error("out of memory");
			}
		}
		n = fread(text + len, 1, size - len, file);
		len += n;
	} while (n > 0);
	if (ferror(file)) {
		int why = errno;
		free(text);
		errno = why;
		return NULL;
	}
	*length = len;
	return text;
}

// read_all gives the bytes of the whole file at path, as read_open does.
static char *read_all(zg_str *path, size_t *length) {
	FILE *file = fopen(path_of(path), "rb");
	char *text = file ? read_open(file, length) : NULL;
	if (!text) {
		raise_about(path, strerror(errno));
	}
	fclose(file);
	return text;
}

zg_str *zg_read_file(zg_str *path) {
	size_t len;
	char *text = read_all(path, &len);
	if (!is_utf8(text, len)) {
		raise_about(path, "is not UTF-8");
	}
	zg_str *s = copy(text, len);
	free(text);
	zg_drop(path);
	return s;
}

zg_list *zg_read_bytes(zg_str *path) {
	size_t len;
	char *text = read_all(path, &len);
	zg_list *bytes = zg_list_of(&zg_byte_items, (int64_t)len, text);
	free(text);
	zg_drop(path);
	return bytes;
}

// folder_beside makes a new folder beside target, which only this user can open, and gives its path.
// What is built in it can take the place of target in one step. An error names path.
static zg_str *folder_beside(zg_str *target, zg_str *path) {
	const char *slash = strrchr(target->data, '/');
	size_t len = slash ? (size_t)(slash - target->data + 1) : 0;
	zg_str *dir = zg_join(copy(target->data, len), copy(".zerg-XXXXXX", 12));
	if (!mkdtemp((char *)dir->data)) {
		raise_about(path, strerror(errno));
	}
	return dir;
}

// follow gives the path of what path leads to in the end, which may not be there yet. The caller
// knows that the links have an end.
static zg_str *follow(zg_str *path) {
	zg_str *at = zg_keep(path);
	struct stat st;
	while (lstat(at->data, &st) == 0 && S_ISLNK(st.st_mode)) {
		char to[4096]; // no system has a longer link
		ssize_t len = readlink(at->data, to, sizeof to);
		if (len < 0) {
			raise_about(path, strerror(errno));
		}
		// A link that does not start with "/" starts at its own folder.
		const char *slash = strrchr(at->data, '/');
		size_t folder = slash && to[0] != '/' ? (size_t)(slash - at->data + 1) : 0;
		zg_str *next = zg_join(copy(at->data, folder), copy(to, (size_t)len));
		zg_drop(at);
		at = next;
	}
	return at;
}

// fill writes a new file, and gives why it cannot, or NULL. The file belongs to the owner and the
// group of old, with its permissions, unless old is NULL. It has them before it holds a byte.
static const char *fill(const char *path, zg_str *s, const struct stat *old) {
	FILE *file = fopen(path, "wb");
	if (!file) {
		return strerror(errno);
	}
	// A file that grows too large is an error of the write, not a signal that leaves a file behind.
	void (*handler)(int) = signal(SIGXFSZ, SIG_IGN);
	bool done = !old || (fchown(fileno(file), old->st_uid, old->st_gid) == 0 && fchmod(fileno(file), old->st_mode & 0777) == 0);
	done = done && fwrite(s->data, 1, (size_t)s->len, file) == (size_t)s->len;
	const char *why = done ? NULL : strerror(errno);
	// The last bytes may only be written now.
	if (fclose(file) != 0 && !why) {
		why = strerror(errno);
	}
	signal(SIGXFSZ, handler);
	return why;
}

void zg_write_file(zg_str *path, zg_str *s) {
	struct stat old;
	bool exists = stat(path_of(path), &old) == 0;
	if (!exists && errno != ENOENT) {
		raise_about(path, strerror(errno));
	}
	// To take the place of a device would break it for every program.
	if (exists && !S_ISREG(old.st_mode)) {
		raise_about(path, "is not a file");
	}
	// The folder alone decides whether a file can be replaced, but a file may forbid to be written.
	if (exists && access(path->data, W_OK) != 0) {
		raise_about(path, strerror(errno));
	}
	zg_str *target = follow(path);
	zg_str *dir = folder_beside(target, path);
	zg_str *build = zg_join(zg_keep(dir), copy("/file", 5));

	const char *why = fill(build->data, s, exists ? &old : NULL);
	if (!why && rename(build->data, target->data) != 0) {
		why = strerror(errno);
	}
	unlink(build->data);
	rmdir(dir->data);
	if (why) {
		raise_about(path, why);
	}
	zg_drop(build);
	zg_drop(dir);
	zg_drop(target);
	zg_drop(path);
	zg_drop(s);
}

zg_str *f_arg(int64_t i) {
	// The first one of C is the name of the program.
	if (i < 0 || i >= (int64_t)arg_count - 1) {
		return copy("", 0);
	}
	const char *text = arg_values[i + 1];
	if (!is_utf8(text, strlen(text))) {
		raise_error("an argument is not UTF-8");
	}
	return copy(text, strlen(text));
}

// lists tells whether a folder holds a name, byte for byte: a file system may take another case of
// a letter for the same name, but it still lists the name as it is.
static bool lists(zg_str *folder, const char *name, size_t len) {
	DIR *dir = opendir(folder->data);
	if (!dir && (errno == ENOENT || errno == ENOTDIR)) {
		return false;
	}
	if (!dir) {
		raise_about(folder, strerror(errno));
	}
	bool found = false;
	struct dirent *entry;
	errno = 0;
	while (!found && (entry = readdir(dir))) {
		found = strlen(entry->d_name) == len && memcmp(entry->d_name, name, len) == 0;
	}
	if (!found && errno != 0) {
		raise_about(folder, strerror(errno));
	}
	closedir(dir);
	return found;
}

bool f_file_exists(zg_str *folder, zg_str *path) {
	zg_str *at = *path_of(folder) ? zg_keep(folder) : copy(".", 1);
	const char *part = path_of(path);
	bool found = true;
	while (found && part) {
		const char *end = strchr(part, '/');
		size_t len = end ? (size_t)(end - part) : strlen(part);
		found = lists(at, part, len);
		at = zg_join(zg_join(at, copy("/", 1)), copy(part, len));
		part = end ? end + 1 : NULL;
	}
	struct stat st;
	found = found && stat(at->data, &st) == 0 && S_ISREG(st.st_mode);
	zg_drop(at);
	zg_drop(folder);
	zg_drop(path);
	return found;
}

// The bytes that part may start at are from up to last. memchr finds the next one with its first byte.
int64_t zg_find(zg_str *s, zg_str *part, int64_t from) {
	if (from < 0 || from > s->len) {
		raise_error("str index out of range");
	}
	int64_t found = part->len == 0 ? from : -1;
	int64_t last = s->len - part->len;
	for (int64_t at = from; found < 0 && part->len > 0 && at <= last; at++) {
		const char *first = memchr(s->data + at, part->data[0], (size_t)(last - at + 1));
		if (!first) {
			break;
		}
		at = first - s->data;
		if (memcmp(first, part->data, (size_t)part->len) == 0) {
			found = at;
		}
	}
	zg_drop(part);
	zg_drop(s);
	return found;
}

int64_t f_len(zg_str *s) {
	int64_t len = s->len;
	zg_drop(s);
	return len;
}

int64_t f_byte_at(zg_str *s, int64_t i) {
	if (i < 0 || i >= s->len) {
		raise_error("str index out of range");
	}
	int64_t c = (unsigned char)s->data[i];
	zg_drop(s);
	return c;
}

// Tells whether i is inside of a character of s. The zero byte after the data starts one.
static bool is_inside(const zg_str *s, int64_t i) {
	return ((unsigned char)s->data[i] & 0xC0) == 0x80;
}

zg_str *f_slice(zg_str *s, int64_t from, int64_t to) {
	if (from < 0 || to < from || to > s->len) {
		raise_error("str slice out of range");
	}
	if (is_inside(s, from) || is_inside(s, to)) {
		raise_error("str slice inside a character");
	}
	zg_str *part = copy(s->data + from, (size_t)(to - from));
	zg_drop(s);
	return part;
}

// put moves the program that cc built to target, and gives why it cannot, or NULL. A file may
// appear at target while cc runs, or take the place of the program there: neither is replaced.
// A new target is a hard link, which never replaces a file, unless the file system has none.
static const char *put(const char *build, const char *target, const struct stat *old) {
	if (!old && link(build, target) == 0) {
		return NULL;
	}
	if (!old && errno != EPERM && errno != ENOTSUP && errno != EOPNOTSUPP) {
		return errno == EEXIST ? "is there already, and is not a program" : strerror(errno);
	}
	struct stat now;
	bool there = lstat(target, &now) == 0;
	if (!there && errno != ENOENT) {
		return strerror(errno);
	}
	if (there && !(old && now.st_dev == old->st_dev && now.st_ino == old->st_ino)) {
		return "is there already, and is not a program";
	}
	return rename(build, target) == 0 ? NULL : strerror(errno);
}

// find_in_path gives the path of a program in PATH, or NULL. Without relative, only a folder that
// starts with "/" is looked in: an empty one or "." means the current folder, where anyone may
// have put a program.
static zg_str *find_in_path(const char *name, bool relative) {
	const char *at = getenv("PATH");
	while (at) {
		const char *end = strchr(at, ':');
		size_t len = end ? (size_t)(end - at) : strlen(at);
		if (relative || at[0] == '/') {
			zg_str *folder = len > 0 ? copy(at, len) : copy(".", 1);
			zg_str *path = zg_join(zg_join(folder, copy("/", 1)), copy(name, strlen(name)));
			struct stat st;
			if (stat(path->data, &st) == 0 && S_ISREG(st.st_mode) && access(path->data, X_OK) == 0) {
				return path;
			}
			zg_drop(path);
		}
		at = end ? end + 1 : NULL;
	}
	return NULL;
}

// program_path gives the path of the running program, without links, or NULL. POSIX has no call
// for it, so it follows the name the program was started by, as whoever started it did: a name
// without a "/" is the first one in PATH.
static char *program_path(void) {
	const char *name = arg_count > 0 ? arg_values[0] : "";
	if (strchr(name, '/')) {
		return realpath(name, NULL);
	}
	zg_str *found = *name ? find_in_path(name, true) : NULL;
	if (!found) {
		return NULL;
	}
	char *path = realpath(found->data, NULL);
	zg_drop(found);
	return path;
}

zg_str *f_program_folder(void) {
	char *program = program_path();
	if (!program) {
		return copy("", 0);
	}
	size_t len = (size_t)(strrchr(program, '/') - program + 1);
	if (!is_utf8(program, len)) {
		raise_error("the program folder is not UTF-8");
	}
	zg_str *folder = copy(program, len);
	free(program);
	return folder;
}

// find_runtime gives the folder of the runtime, or NULL when a file of it is not there. A path
// that does not start with "/" starts at the folder of the program: in the current folder anyone
// may have put a runtime.
static zg_str *find_runtime(zg_str *runtime) {
	zg_str *dir = zg_keep(runtime);
	if (path_of(runtime)[0] != '/') {
		zg_str *folder = f_program_folder();
		if (folder->len == 0) {
			raise_error("cannot find the folder of the program");
		}
		dir = zg_join(folder, dir);
	}
	static const char *const names[] = {"/zerg.c", "/zerg.h"};
	bool found = true;
	for (size_t i = 0; i < sizeof names / sizeof names[0]; i++) {
		zg_str *file = zg_join(zg_keep(dir), copy(names[i], strlen(names[i])));
		struct stat st;
		found = found && stat(file->data, &st) == 0 && S_ISREG(st.st_mode) && access(file->data, R_OK) == 0;
		zg_drop(file);
	}
	if (!found) {
		zg_drop(dir);
		return NULL;
	}
	return dir;
}

// run_cc runs one cc until it ends, and gives its exit code, or 1 when a signal ends it, or -1 when it cannot run.
// It reads in, and what it says goes to hidden, unless that is NULL.
static int64_t run_cc(zg_str *cc, char **argv, FILE *in, FILE *hidden) {
	pid_t pid = fork();
	if (pid == 0) {
		dup2(fileno(in), STDIN_FILENO);
		if (hidden) {
			dup2(fileno(hidden), STDOUT_FILENO);
			dup2(fileno(hidden), STDERR_FILENO);
		}
		execv(cc->data, argv);
		_exit(127);
	}
	int status = 0;
	while (pid > 0 && waitpid(pid, &status, 0) < 0) {
		if (errno != EINTR) {
			pid = -1;
		}
	}
	return pid < 0 ? -1 : WIFEXITED(status) ? WEXITSTATUS(status) : 1;
}

// The last signal that asked this program to end while another one ran, or 0.
static volatile sig_atomic_t ended_by;

// The cache of the object files, as docs/architecture.md tells it. All its files hold at most so many bytes.
enum { CACHE_LIMIT = 256 * 1024 * 1024 };

typedef struct {
	zg_str *all; // the folder of every project
	zg_str *folder; // the one of this project
	zg_str *setup; // the hash of what an object file comes from, but for its C
	int64_t used; // the bytes of the files below all, or -1 when no file of this build went there
} zg_cache;

// hash goes on with a hash of FNV-1a, which starts with HASH_START. It finds damage, but no attack.
#define HASH_START UINT64_C(14695981039346656037)
static uint64_t hash(uint64_t sum, const void *data, size_t len) {
	const unsigned char *bytes = data;
	for (size_t i = 0; i < len; i++) {
		sum = (sum ^ bytes[i]) * UINT64_C(1099511628211);
	}
	return sum;
}

static zg_str *hex(uint64_t n) {
	char *data;
	zg_str *s = make(16, &data);
	for (int i = 15; i >= 0; i--, n /= 16) {
		data[i] = "0123456789abcdef"[n % 16];
	}
	return s;
}

// load gives what a file holds, or NULL when it cannot be read.
static zg_str *load(const char *path) {
	FILE *file = fopen(path, "rb");
	size_t len;
	char *text = file ? read_open(file, &len) : NULL;
	zg_str *s = text ? copy(text, len) : NULL;
	free(text);
	if (file) {
		fclose(file);
	}
	return s;
}

// add_file goes on with a hash, and tells whether it could read the file.
static bool add_file(uint64_t *sum, const char *path) {
	zg_str *s = load(path);
	if (!s) {
		return false;
	}
	*sum = hash(*sum, &s->len, sizeof s->len);
	*sum = hash(*sum, s->data, (size_t)s->len);
	zg_drop(s);
	return true;
}

// add_cc goes on with a hash, for the C compiler and its version, and tells whether it could.
static bool add_cc(uint64_t *sum, zg_str *cc, FILE *none) {
	struct stat st;
	FILE *said = tmpfile();
	if (!said) {
		return false;
	}
	char *argv[] = {"cc", "--version", NULL}, *text = NULL;
	size_t len = 0;
	if (stat(cc->data, &st) == 0 && run_cc(cc, argv, none, said) == 0) {
		rewind(said);
		text = read_open(said, &len);
	}
	fclose(said);
	if (!text) {
		return false;
	}
	int64_t numbers[] = {(int64_t)st.st_size, (int64_t)st.st_mtime, (int64_t)st.st_ino};
	*sum = hash(*sum, cc->data, (size_t)cc->len + 1);
	*sum = hash(*sum, numbers, sizeof numbers);
	*sum = hash(*sum, text, len);
	free(text);
	return true;
}

// open_cache finds the cache of a project, and tells whether there is one. argv is how cc compiles a file, without
// the name of the object file.
static bool open_cache(zg_cache *cache, const char *project, zg_str *cc, zg_str *lib, char **argv, FILE *none) {
	const char *home = getenv("HOME");
	char *path = home && home[0] == '/' ? realpath(*project ? project : ".", NULL) : NULL;
	char *program = path ? program_path() : NULL;
	zg_str *header = zg_join(zg_keep(lib), copy("/zerg.h", 7));
	uint64_t sum = HASH_START;
	bool found = program && add_file(&sum, program) && add_file(&sum, header->data) && add_cc(&sum, cc, none);
	zg_drop(header);
	free(program);
	for (; *argv; argv++) {
		sum = hash(sum, *argv, strlen(*argv) + 1);
	}
	static const char *const names[] = {
		"CPATH", "C_INCLUDE_PATH", "COMPILER_PATH", "GCC_EXEC_PREFIX", "CCC_OVERRIDE_OPTIONS", "SDKROOT", "DEVELOPER_DIR",
		"MACOSX_DEPLOYMENT_TARGET",
	};
	for (size_t i = 0; i < sizeof names / sizeof names[0]; i++) {
		const char *value = getenv(names[i]);
		sum = hash(sum, value ? "=" : "-", 1);
		sum = hash(sum, value ? value : "", value ? strlen(value) + 1 : 0);
	}
	if (found) {
		const char *name = strrchr(path, '/') + 1;
		zg_str *id = zg_join(copy("-", 1), hex(hash(HASH_START, path, strlen(path))));
		cache->all = zg_join(copy(home, strlen(home)), copy("/.cache/zerg", 12));
		cache->folder = zg_join(zg_join(zg_keep(cache->all), copy("/", 1)), zg_join(copy(name, strlen(name)), id));
		cache->setup = hex(sum);
		cache->used = -1;
	}
	free(path);
	return found;
}

typedef struct {
	zg_str *path;
	int64_t size;
	time_t used;
} zg_kept;

static int older(const void *a, const void *b) {
	time_t one = ((const zg_kept *)a)->used, two = ((const zg_kept *)b)->used;
	return (one > two) - (one < two);
}

// find_kept adds each file in a folder of the cache to the *count ones at files, and gives their new place. In the
// folder of every project, it does so for each project.
static zg_kept *find_kept(zg_str *folder, bool projects, zg_kept *files, size_t *count) {
	DIR *dir = opendir(folder->data);
	struct dirent *entry;
	while (dir && (entry = readdir(dir))) {
		zg_str *path = zg_join(zg_join(zg_keep(folder), copy("/", 1)), copy(entry->d_name, strlen(entry->d_name)));
		struct stat st;
		bool there = strcmp(entry->d_name, ".") != 0 && strcmp(entry->d_name, "..") != 0 && lstat(path->data, &st) == 0;
		if (there && projects && S_ISDIR(st.st_mode)) {
			files = find_kept(path, false, files, count);
		} else if (there && !projects && S_ISREG(st.st_mode)) {
			// The room doubles when it is full, which it is at 0 and at each power of 2.
			if ((*count & (*count - 1)) == 0) {
				files = realloc(files, (*count ? 2 * *count : 1) * sizeof *files);
				if (!files) {
					raise_error("out of memory");
				}
			}
			files[(*count)++] = (zg_kept){zg_keep(path), (int64_t)st.st_size, st.st_mtime};
		}
		zg_drop(path);
	}
	if (dir) {
		closedir(dir);
	}
	return files;
}

// make_room gives the bytes of the files in the cache. When they are more than limit, the ones that no build used for
// the longest time go first, until a quarter of the cache is free too.
static int64_t make_room(zg_cache *cache, int64_t limit) {
	size_t count = 0;
	zg_kept *files = find_kept(cache->all, true, NULL, &count);
	int64_t used = 0;
	for (size_t i = 0; i < count; i++) {
		used += files[i].size;
	}
	if (used > limit) {
		qsort(files, count, sizeof *files, older);
		for (size_t i = 0; i < count && used > limit - CACHE_LIMIT / 4; i++) {
			if (unlink(files[i].path->data) == 0 || errno == ENOENT) {
				used -= files[i].size;
			}
			*strrchr((char *)files[i].path->data, '/') = 0;
			rmdir(files[i].path->data); // only an empty one goes
		}
	}
	for (size_t i = 0; i < count; i++) {
		zg_drop(files[i].path);
	}
	free(files);
	return used;
}

// file_of gives the path of a file of the entry for some C.
static zg_str *file_of(zg_cache *cache, const char *code, size_t len, const char *end) {
	uint64_t sum = hash(hash(HASH_START, cache->setup->data, (size_t)cache->setup->len), code, len);
	return zg_join(zg_join(zg_keep(cache->folder), copy("/", 1)), zg_join(hex(sum), copy(end, 2)));
}

// kept_c gives what the .c of an entry holds: the setup, the hash of the object file, and the C.
static zg_str *kept_c(zg_cache *cache, const char *code, size_t len, zg_str *object) {
	zg_str *setup = zg_join(copy("// ", 3), zg_join(zg_keep(cache->setup), copy(" ", 1)));
	zg_str *sum = zg_join(hex(hash(HASH_START, object->data, (size_t)object->len)), copy("\n", 1));
	return zg_join(zg_join(setup, sum), copy(code, len));
}

// take writes the object file of some C to out, and tells whether the cache has it.
static bool take(zg_cache *cache, const char *code, size_t len, zg_str *out) {
	zg_str *c = file_of(cache, code, len, ".c"), *o = file_of(cache, code, len, ".o");
	zg_str *kept = load(c->data), *object = load(o->data);
	bool found = false;
	if (kept && object) {
		zg_str *want = kept_c(cache, code, len, object);
		found = kept->len == want->len && memcmp(kept->data, want->data, (size_t)want->len) == 0;
		found = found && !fill(out->data, object, NULL);
		zg_drop(want);
	}
	if (found) { // it was used now
		utimensat(AT_FDCWD, c->data, NULL, 0);
		utimensat(AT_FDCWD, o->data, NULL, 0);
	}
	if (kept) {
		zg_drop(kept);
	}
	if (object) {
		zg_drop(object);
	}
	zg_drop(c);
	zg_drop(o);
	return found;
}

// write_new makes s all that the file at path holds, in one step, and tells whether it could.
static bool write_new(zg_str *path, zg_str *s) {
	zg_str *build = zg_join(zg_keep(path), copy("-XXXXXX", 7));
	int file = mkstemp((char *)build->data);
	bool done = file >= 0 && close(file) == 0 && !fill(build->data, s, NULL) && rename(build->data, path->data) == 0;
	if (file >= 0 && !done) {
		unlink(build->data);
	}
	zg_drop(build);
	return done;
}

// give puts the object file that cc made from some C into the cache, or changes nothing.
static void give(zg_cache *cache, const char *code, size_t len, zg_str *made) {
	zg_str *object = load(made->data);
	if (!object) {
		return;
	}
	zg_str *kept = kept_c(cache, code, len, object);
	int64_t size = kept->len + object->len;
	if (size <= CACHE_LIMIT) {
		if (cache->used < 0 || cache->used > CACHE_LIMIT - size) {
			cache->used = make_room(cache, CACHE_LIMIT - size);
		}
		zg_str *parent = copy(cache->all->data, (size_t)cache->all->len - 5); // without the /zerg
		mkdir(parent->data, 0700);
		mkdir(cache->all->data, 0700);
		mkdir(cache->folder->data, 0700);
		zg_str *c = file_of(cache, code, len, ".c"), *o = file_of(cache, code, len, ".o");
		if (write_new(o, object) && write_new(c, kept)) {
			cache->used += size;
		}
		zg_drop(parent);
		zg_drop(c);
		zg_drop(o);
	}
	zg_drop(kept);
	zg_drop(object);
}

static void close_cache(zg_cache *cache) {
	if (cache->used >= 0) {
		make_room(cache, CACHE_LIMIT); // another build may have filled it too
	}
	zg_drop(cache->all);
	zg_drop(cache->folder);
	zg_drop(cache->setup);
}

int64_t f_cc(zg_str *code, zg_str *runtime, zg_str *out) {
	zg_str *lib = find_runtime(runtime);
	zg_drop(runtime);
	if (!lib) {
		zg_drop(code);
		zg_drop(out);
		return -1;
	}
	// Only a program is replaced, never a source or another file of the user. A link is not a
	// program, even when it leads to one: the program would replace the link, not what it leads to.
	struct stat old;
	bool exists = lstat(path_of(out), &old) == 0;
	if (!exists && errno != ENOENT) {
		raise_about(out, strerror(errno));
	}
	if (exists && !(S_ISREG(old.st_mode) && (old.st_mode & 0111) && is_program(out->data))) {
		raise_about(out, "is there already, and is not a program");
	}
	zg_str *file = zg_join(zg_keep(lib), copy("/zerg.c", 7));

	// What cc says is about C that the user never wrote, so only those who work on a compiler see it.
	const char *debug = getenv("ZERG_DEBUG_CC");
	FILE *none = fopen("/dev/null", "r+");
	if (!none) {
		raise_error("cannot open /dev/null");
	}
	FILE *hidden = debug && *debug ? NULL : none;
	// The program is built in a folder beside out, under the same name, since the linker may
	// write the name into it. It takes the place of out only when cc succeeds, so a build that
	// fails changes nothing. cc takes a name that starts with "@" for a list of arguments. The object
	// files have a folder of their own, since the program may have the name of any of them.
	zg_str *target = out->data[0] == '/' ? zg_keep(out) : zg_join(copy("./", 2), zg_keep(out));
	const char *slash = strrchr(target->data, '/');
	zg_str *dir = folder_beside(target, out);
	zg_str *build = zg_join(zg_keep(dir), copy(slash, strlen(slash)));
	zg_str *parts = folder_beside(target, out);
	zg_list *objects = zg_list_of(&zg_str_items, 0, NULL);

	// Whoever starts the program may ignore SIGCHLD, and then no exit code arrives.
	signal(SIGCHLD, SIG_DFL);
	// Without a cc the code is 127, as a shell gives.
	zg_str *cc = find_in_path("cc", false);
	int64_t code_of_cc = cc ? 0 : 127;
	const char *wrong = NULL;
	// The object file goes at the end.
	char *compile[] = {"cc", "-std=c17", "-I", (char *)lib->data, "-x", "c", "-c", "-", "-o", NULL, NULL};
	const char *at = code->data;
	zg_cache cache = {0};
	bool cached = false;
	if (code->len > 0 && !*at) { // the folder of the project comes first
		const char *project = at + 1;
		at = project + strlen(project) + 1;
		// What cc says about a file of the cache would be missed.
		cached = cc && hidden && open_cache(&cache, project, cc, lib, compile, none);
		if (ended_by) {
			code_of_cc = 1;
		}
	}
	// A zero byte follows the last file too, as it does each one before it.
	while (code_of_cc == 0 && at <= code->data + code->len) {
		const char *text = at;
		size_t len = strlen(text);
		at += len + 1;
		zg_str *object = zg_join(zg_join(zg_keep(parts), copy("/", 1)), zg_join(zg_int_to_str(objects->len), copy(".o", 2)));
		zg_append(&objects, &object);
		if (cached && take(&cache, text, len, object)) {
			continue;
		}
		// cc reads the C from a file without a name, so nothing is left behind.
		FILE *in = tmpfile();
		if (!in || fwrite(text, 1, len, in) != len || fflush(in) != 0) {
			wrong = "cannot write the C of the program";
			break;
		}
		rewind(in);
		compile[sizeof compile / sizeof *compile - 2] = (char *)object->data;
		code_of_cc = run_cc(cc, compile, in, hidden);
		fclose(in);
		if (ended_by) { // f_run_c ends this program, so no other cc has to run
			code_of_cc = 1;
		}
		if (cached && code_of_cc == 0) {
			give(&cache, text, len, object);
		}
	}
	if (cached) {
		close_cache(&cache);
	}
	if (code_of_cc == 0 && !wrong) {
		char *first[] = {"cc", "-std=c17", "-I", (char *)lib->data}, *last[] = {(char *)file->data, "-o", (char *)build->data, NULL};
		char **argv = malloc(sizeof first + (size_t)objects->len * sizeof *argv + sizeof last);
		if (argv) {
			char **next = argv + sizeof first / sizeof *first;
			memcpy(argv, first, sizeof first);
			for (int64_t i = 0; i < objects->len; i++) {
				*next++ = (char *)(*(zg_str **)zg_item(objects, i))->data;
			}
			memcpy(next, last, sizeof last);
			code_of_cc = run_cc(cc, argv, none, hidden);
			free(argv);
		} else {
			wrong = "out of memory";
		}
	}
	if (code_of_cc < 0) {
		wrong = "cannot run cc";
	}
	const char *why = code_of_cc == 0 && !wrong ? put(build->data, target->data, exists ? &old : NULL) : NULL;
	for (int64_t i = 0; i < objects->len; i++) {
		unlink((*(zg_str **)zg_item(objects, i))->data);
	}
	unlink(build->data);
	rmdir(parts->data);
	rmdir(dir->data);
	if (why) {
		raise_about(out, why);
	}
	if (wrong) {
		raise_error(wrong);
	}

	fclose(none);
	if (cc) {
		zg_drop(cc);
	}
	zg_drop_list(objects);
	zg_drop(file);
	zg_drop(build);
	zg_drop(dir);
	zg_drop(parts);
	zg_drop(target);
	zg_drop(code);
	zg_drop(lib);
	zg_drop(out);
	return code_of_cc;
}

// What f_run_c makes and removes: a new folder, and the program in it. Both are NULL before and after.
static zg_str *run_folder, *run_program;

static void clean_run(void) {
	if (run_folder) {
		unlink(run_program->data);
		rmdir(run_folder->data); // it stays when the program put a file of its own there
		zg_drop(run_program);
		zg_drop(run_folder);
		run_program = run_folder = NULL;
	}
}

// The signals that ask a program to end. While another program runs, this one only notes them: it ends after
// the other one, so that it can clean up.
static const int ends[] = {SIGHUP, SIGINT, SIGQUIT, SIGTERM};
static volatile sig_atomic_t running; // the process of the other program, or 0

// A terminal sends SIGINT and SIGQUIT to both programs, but the others may come to this one alone.
static void pass_on(int number) {
	if (running > 0 && (number == SIGHUP || number == SIGTERM)) {
		kill((pid_t)running, number);
	}
}

static void note(int number) {
	int before = errno;
	ended_by = number;
	pass_on(number);
	errno = before;
}

// on_end has handler take every signal of ends that whoever started this program does not ignore.
static void on_end(void (*handler)(int)) {
	struct sigaction new = {0}, old;
	new.sa_handler = handler;
	sigemptyset(&new.sa_mask);
	for (size_t i = 0; i < sizeof ends / sizeof ends[0]; i++) {
		if (sigaction(ends[i], NULL, &old) == 0 && old.sa_handler != SIG_IGN) {
			sigaction(ends[i], &new, NULL);
		}
	}
}

// begin starts the work of a new process: a signal ends it again. child is its handler of SIGCHLD.
static void begin(void (*child)(int)) {
	signal(SIGCHLD, child);
	on_end(SIG_DFL);
	if (ended_by) { // before this process could take it
		_exit(128 + ended_by);
	}
}

// wait_for waits until a process ends, and gives its status. on_end(note) is on.
static int wait_for(pid_t pid) {
	if (pid < 0) {
		raise_error("cannot run the program");
	}
	running = pid;
	pass_on(ended_by); // one that came before running was known
	int status = 0;
	while (waitpid(pid, &status, 0) < 0) {
		if (errno != EINTR) {
			raise_error("cannot wait for the program");
		}
	}
	running = 0;
	return status;
}

// run runs a program until it ends, and gives its exit code as a shell does: 128 and the number of the signal
// that ended it. The program gets child as its handler of SIGCHLD, and on_end(note) is on.
static int run(const char *path, char **argv, void (*child)(int)) {
	pid_t pid = fork();
	if (pid == 0) {
		begin(child);
		execv(path, argv);
		fprintf(stderr, "runtime error: %s: %s\n", path, strerror(errno));
		_exit(2);
	}
	int status = wait_for(pid);
	return WIFSIGNALED(status) ? 128 + WTERMSIG(status) : WEXITSTATUS(status);
}

int64_t f_run_c(zg_str *code, zg_str *runtime, int64_t from) {
	const char *place = getenv("TMPDIR");
	place = place && *place ? place : "/tmp";
	zg_str *folder = zg_join(copy(place, strlen(place)), copy("/zerg-XXXXXX", 12));
	void (*child)(int) = signal(SIGCHLD, SIG_DFL);
	on_end(note);
	if (!mkdtemp((char *)folder->data)) {
		raise_about(folder, strerror(errno));
	}
	run_program = zg_join(zg_keep(folder), copy("/program", 8));
	run_folder = folder;
	atexit(clean_run); // also when this program raises

	int64_t code_of_cc = f_cc(code, runtime, zg_keep(run_program));
	if (ended_by) {
		exit(128 + ended_by);
	}
	if (code_of_cc != 0) {
		clean_run();
		on_end(SIG_DFL);
		signal(SIGCHLD, child);
		return code_of_cc;
	}
	// The arguments never become a str, so the program gets every byte of them.
	int64_t count = (int64_t)arg_count - 1;
	from = from < 0 ? 0 : from > count ? count : from;
	char **argv = malloc((size_t)(count - from + 2) * sizeof *argv);
	if (!argv) {
		raise_error("out of memory");
	}
	argv[0] = (char *)run_program->data;
	memcpy(argv + 1, arg_values + 1 + from, (size_t)(count - from + 1) * sizeof *argv);
	exit(run(argv[0], argv, child));
}

// Where a program of tests leaves a byte for each test: '1' for one that passed and '0' for one that failed. It
// is the first file after stdin, stdout and stderr, and stays open when a process starts another program.
enum { RESULTS = 3 };

// new_file makes a file without a name, so nothing is left behind.
static FILE *new_file(void) {
	FILE *file = tmpfile();
	if (!file) {
		raise_about(copy("a temporary file", 16), strerror(errno));
	}
	return file;
}

// tell prints the line of a test or of a file, then what it said, and the signal that ended it. result and said
// may be NULL, for nothing to print.
static void tell(const char *result, const char *name, FILE *said, int status) {
	if (ended_by) {
		exit(128 + ended_by);
	}
	if (result) {
		zg_print(zg_join(copy(result, strlen(result)), copy(name, strlen(name))));
	}
	if (said) {
		rewind(said);
		char text[4096];
		size_t len;
		while ((len = fread(text, 1, sizeof text, said)) > 0) {
			fwrite(text, 1, len, stdout);
		}
	}
	if (WIFSIGNALED(status)) {
		fprintf(stdout, "ended by signal %d\n", WTERMSIG(status));
	}
	if (fflush(stdout) != 0) {
		raise_about(copy("stdout", 6), strerror(errno));
	}
}

void zg_test(const char *name, void (*test)(void)) {
	FILE *said = new_file();
	on_end(note);
	pid_t pid = fork();
	if (pid == 0) {
		begin(SIG_DFL);
		dup2(fileno(said), STDOUT_FILENO);
		dup2(fileno(said), STDERR_FILENO);
		(*test)();
		exit(zg_end());
	}
	int status = wait_for(pid);
	tell(status == 0 ? "ok    " : "FAIL  ", name, status == 0 ? NULL : said, status);
	fclose(said);
	if (write(RESULTS, status == 0 ? "1" : "0", 1) != 1) {
		raise_error("cannot tell the result of a test");
	}
}

// find_tests adds the path of every file of tests below folder, which is empty or ends with "/", to files. They
// are in the order of their bytes, whatever the order that the system lists them in.
static void find_tests(zg_list **files, zg_str *folder) {
	static const char end[] = "_test.zg";
	const char *at = folder->len > 0 ? folder->data : ".";
	DIR *dir = opendir(at);
	struct dirent *entry;
	while (dir && (errno = 0, entry = readdir(dir))) {
		if (entry->d_name[0] == '.') {
			continue;
		}
		size_t len = strlen(entry->d_name);
		zg_str *path = zg_join(zg_keep(folder), copy(entry->d_name, len));
		struct stat st;
		bool there = lstat(path->data, &st) == 0;
		if (there && S_ISDIR(st.st_mode)) {
			find_tests(files, zg_join(path, copy("/", 1)));
		} else if (there && S_ISREG(st.st_mode) && len >= sizeof end - 1 && strcmp(entry->d_name + len - (sizeof end - 1), end) == 0) {
			if (!is_utf8(path->data, (size_t)path->len)) {
				raise_about(path, "is not UTF-8");
			}
			int64_t i = (*files)->len;
			while (i > 0 && strcmp((*(zg_str **)zg_item(*files, i - 1))->data, path->data) > 0) {
				i--;
			}
			zg_insert(files, i, &path);
		} else {
			zg_drop(path);
		}
	}
	if (errno != 0) {
		fprintf(stderr, "runtime error: %s: %s\n", at, strerror(errno));
		exit(2);
	}
	closedir(dir);
	zg_drop(folder);
}

zg_str *f_test_file(zg_str *path) {
	zg_list *files = zg_list_of(&zg_str_items, 0, NULL);
	if (path->len > 0) {
		zg_append(&files, &path);
	} else {
		find_tests(&files, path);
	}
	FILE *results = new_file();
	signal(SIGCHLD, SIG_DFL);
	on_end(note);
	int64_t passed = 0, failed = 0;
	for (int64_t i = 0; i < files->len; i++) {
		zg_str *file = *(zg_str **)zg_item(files, i);
		FILE *said = new_file();
		pid_t pid = fork();
		if (pid == 0) {
			begin(SIG_DFL);
			dup2(fileno(said), STDERR_FILENO);
			dup2(fileno(results), RESULTS);
			zg_keep(file);
			zg_drop_list(files);
			return file;
		}
		int status = wait_for(pid);
		failed += status != 0;
		tell(status == 0 ? NULL : "FAIL  ", file->data, said, status);
		fclose(said);
	}
	rewind(results);
	char result;
	while (fread(&result, 1, 1, results) == 1) {
		if (result == '1') {
			passed++;
		} else {
			failed++;
		}
	}
	if (passed + failed == 0) {
		fprintf(stderr, "no test is found: a test is a function of a _test.zg, and its name starts with test\n");
		exit(1);
	}
	fprintf(stdout, "\n%" PRId64 " passed, %" PRId64 " failed\n", passed, failed);
	exit(failed > 0 || fflush(stdout) != 0 ? 1 : 0);
}

void f_fail(zg_str *why) {
	say(why);
	exit(1);
}

void f_internal_error(zg_str *why) {
	say(zg_join(copy("internal error: ", 16), why));
	exit(3);
}
