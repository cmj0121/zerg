// SPDX-License-Identifier: MIT
// Copyright (c) 2026 cmj

#define _XOPEN_SOURCE 700 // POSIX.1-2008, with realpath
#define _DARWIN_C_SOURCE // mkdtemp, which macOS hides from POSIX

#include "zerg.h"

#include <dirent.h>
#include <errno.h>
#include <inttypes.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/types.h>
#include <sys/wait.h>
#include <unistd.h>

static int arg_count;
static char **arg_values;
static int64_t live; // strs that are not released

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

void zg_start(int argc, char **argv) {
	arg_count = argc;
	arg_values = argv;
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

zg_str *f_arg(int64_t i) {
	// The first one of C is the name of the program.
	if (i < 0 || i >= (int64_t)arg_count - 1) {
		return copy("", 0);
	}
	return copy(arg_values[i + 1], strlen(arg_values[i + 1]));
}

zg_str *f_read_file(zg_str *path) {
	FILE *file = fopen(path_of(path), "rb");
	if (!file) {
		raise_about(path, strerror(errno));
	}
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
		raise_about(path, strerror(errno));
	}
	fclose(file);
	zg_str *s = copy(text, len);
	free(text);
	zg_drop(path);
	return s;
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

zg_str *f_slice(zg_str *s, int64_t from, int64_t to) {
	if (from < 0 || to < from || to > s->len) {
		raise_error("str slice out of range");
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

// find_runtime gives the folder of the runtime, or NULL when a file of it is not there. A path
// that does not start with "/" starts at the folder of the program: in the current folder anyone
// may have put a runtime.
static zg_str *find_runtime(zg_str *runtime) {
	zg_str *dir = zg_keep(runtime);
	if (path_of(runtime)[0] != '/') {
		char *program = program_path();
		if (!program) {
			raise_error("cannot find the folder of the program");
		}
		dir = zg_join(copy(program, (size_t)(strrchr(program, '/') - program + 1)), dir);
		free(program);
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

	// cc reads the C from a file without a name, so nothing is left behind.
	FILE *in = tmpfile();
	if (!in || fwrite(code->data, 1, (size_t)code->len, in) != (size_t)code->len || fflush(in) != 0) {
		raise_error("cannot write the C of the program");
	}
	rewind(in);
	// What cc says is about C that the user never wrote, so only those who work on a compiler see it.
	const char *debug = getenv("ZERG_DEBUG_CC");
	FILE *hidden = NULL;
	if (!debug || !*debug) {
		hidden = fopen("/dev/null", "w");
		if (!hidden) {
			raise_error("cannot open /dev/null");
		}
	}
	// The program is built in a folder beside out, under the same name, since the linker may
	// write the name into it. It takes the place of out only when cc succeeds, so a build that
	// fails changes nothing. cc takes a name that starts with "@" for a list of arguments.
	zg_str *target = out->data[0] == '/' ? zg_keep(out) : zg_join(copy("./", 2), zg_keep(out));
	const char *slash = strrchr(target->data, '/');
	zg_str *dir = zg_join(copy(target->data, (size_t)(slash - target->data + 1)), copy(".zerg-XXXXXX", 12));
	if (!mkdtemp((char *)dir->data)) {
		raise_about(out, strerror(errno));
	}
	zg_str *build = zg_join(zg_keep(dir), copy(slash, strlen(slash)));

	// Whoever starts the program may ignore SIGCHLD, and then no exit code arrives.
	signal(SIGCHLD, SIG_DFL);
	// Without a cc the code is 127, as a shell gives.
	zg_str *cc = find_in_path("cc", false);
	pid_t pid = cc ? fork() : 0;
	if (cc && pid == 0) {
		dup2(fileno(in), STDIN_FILENO);
		if (hidden) {
			dup2(fileno(hidden), STDOUT_FILENO);
			dup2(fileno(hidden), STDERR_FILENO);
		}
		char *argv[] = {"cc", "-std=c17", "-I", (char *)lib->data, "-x", "c", "-", "-x", "none", (char *)file->data, "-o", (char *)build->data, NULL};
		execv(cc->data, argv);
		_exit(127);
	}
	int status = 0;
	while (pid > 0 && waitpid(pid, &status, 0) < 0) {
		if (errno != EINTR) {
			pid = -1;
		}
	}
	int64_t code_of_cc = !cc ? 127 : pid < 0 ? -1 : WIFEXITED(status) ? WEXITSTATUS(status) : 1;
	const char *why = code_of_cc == 0 ? put(build->data, target->data, exists ? &old : NULL) : NULL;
	unlink(build->data);
	rmdir(dir->data);
	if (why) {
		raise_about(out, why);
	}
	if (pid < 0) {
		raise_error("cannot run cc");
	}

	fclose(in);
	if (hidden) {
		fclose(hidden);
	}
	if (cc) {
		zg_drop(cc);
	}
	zg_drop(file);
	zg_drop(build);
	zg_drop(dir);
	zg_drop(target);
	zg_drop(code);
	zg_drop(lib);
	zg_drop(out);
	return code_of_cc;
}

void f_fail(zg_str *why) {
	fprintf(stderr, "%s\n", why->data);
	exit(1);
}

void f_internal_error(zg_str *why) {
	fprintf(stderr, "internal error: %s\n", why->data);
	exit(3);
}
