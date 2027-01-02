---
SPDX-License-Identifier: CC-BY-SA-4.0
SPDX-FileCopyrightText: 2026 cmj
---

# The C contract

English | [繁體中文](c-contract.zh-TW.md)

The C that `zerg` writes, and the runtime it is linked with, keep one contract, so any C17 compiler on a POSIX system
can build them. `make contract`, a part of `make test`, checks it with the `cc` in `PATH`.

## The rules

| Rule | What it asks                 | In detail                                                                 |
| ---- | ---------------------------- | ------------------------------------------------------------------------- |
| 1    | **The language is ISO C17**  | without extensions of a compiler                                          |
| 2    | **The library is ISO C17**   | and the POSIX functions listed below, nothing else of the platform        |
| 3    | **No warning**               | the C passes `-std=c17 -Wall -Wextra -pedantic -Werror`                   |
| 4    | **No name meets another**    | no name of a program meets a keyword or library name of C, or the runtime |
| 5    | **The behaviour is defined** | what C leaves to a compiler changes no program, except as listed below    |

## What it covers

| C                                              | Covered                                                  |
| ---------------------------------------------- | -------------------------------------------------------- |
| The runtime, `src/runtime`                     | yes, every rule                                          |
| What `zerg` writes for a program it accepts    | yes, every rule, also with the runtime in one file       |
| What `zerg0` writes for `src/compiler/zerg.zg` | yes, every rule: each compiler builds `zerg` from this C |
| What `zerg0` writes for any other program      | no: `zerg0` is only there to build `zerg`                |
| The C that a program gives to the builtin `cc` | no: it is the program's own                              |

One warning is about the program and not its C: Clang warns about a function that calls itself on every path
(`-Winfinite-recursion`). `zerg` accepts such a function, and its C keeps the call.

## The names

| In the C               | What it is                                                                 |
| ---------------------- | -------------------------------------------------------------------------- |
| `f_<name>`             | a function of the main file, or a builtin                                  |
| `m<n><part>_<name>`    | a function of a module: each part of its path comes after its size, `<n>`  |
| `std<n><part>_<name>`  | in `zerg`, a function of a library module, or one only for the runtime     |
| `type_<f>`             | a `struct` or an `enum`; `<f>` is as for a function, as in `f_Point`       |
| `keep_<f>`, `drop_<f>` | the functions that copy and release that type                              |
| `box_<f>`              | what an `enum` that contains itself points to; it starts with `v_box`      |
| `empty_<f>`            | the function that releases what a `box_<f>` holds                          |
| `text_<f>`             | the function that gives its `str(x)`                                       |
| `same_<f>`             | the function that tells whether two of them are equal                      |
| `items_<t>`            | the `zg_items` of a list; `<t>` is the type of its items, as in `int`      |
| `item_<name>_<t>`      | the `keep` and `drop` of `items_`, for the place of an item                |
| `same_list_<t>`        | the function that tells whether two lists of that type are equal           |
| `text_list_<t>`        | the function that gives the text of a list of that type                    |
| `v_<name>`             | a variable of Zerg, a field of a `struct`, or a variant of an `enum`       |
| `v_case`, `v_held`     | which variant an `enum` is, and the values of it                           |
| `v_<n>`                | the value `<n>` of a variant, from 0                                       |
| `v<n>_<name>`          | in `zerg`, one that shadows another; `<n>` is the offset of its name       |
| `t<n>`                 | a step of an expression; in `zerg`, `<n>` is an offset in its token        |
| `c<n>`                 | in `zerg`, whether the value at the offset `<n>` of a case fits            |
| `b<n>`, `n<n>`         | in `zerg`, the labels after and before the loop at the offset `<n>`        |
| `l<n>`, `s<n>`, `d<n>` | a literal of `zerg`, a literal of `zerg0`, and the bytes of a long literal |
| `zg_<name>`            | the runtime, in C and in Zerg                                              |
| `len`                  | the length of a `zg_list`, in `same_list_` and `text_list_`                |
| `ZG_<NAME>`            | a macro of the runtime                                                     |
| `main`, `argc`, `argv` | the start of the program                                                   |

The prefix is always there, so the function `printf` of a program is `f_printf`, and its variable `while` is
`v_while`. No name starts with `_`. `zerg0` also writes `#line`, so an error of the C compiler names the file and
the line of `src/compiler`. Generated C includes only `zerg.h`, which includes only `<stdbool.h>` and `<stdint.h>`.

In `<t>`, a builtin type has its name, a `struct` or an `enum` is `<f>`, and a list is `list_<t>`, as in `list_int`. Only
`items_list` is for a list of any type. In the C of `zerg`, all of these are `static`, and a file has only
[those that it uses](architecture.md#the-items-of-a-list).

[`zerg build -c`](architecture.md#zerg-build--c) puts the runtime and the program into one file. The headers of the
runtime and its `static` names are then in the C of the program too, and none of them has a form of this table.

## What the runtime may use

`make contract` reads these tables. A function that is not in them is refused, and so is a header or a name that starts
with `__` or with `_` and a capital.

| Header of ISO C | What is used                                                                                     |
| --------------- | ------------------------------------------------------------------------------------------------ |
| `<errno.h>`     | `errno`                                                                                          |
| `<float.h>`     | `FLT_RADIX`, `FLT_EVAL_METHOD`, `DBL_MANT_DIG`, `DBL_MAX_EXP`                                    |
| `<inttypes.h>`  | `PRId64`                                                                                         |
| `<signal.h>`    | `signal`, `sig_atomic_t`, `SIG_DFL`, `SIG_IGN`, `SIGINT`, `SIGTERM`                              |
| `<stdbool.h>`   | `bool`, `true`, `false`                                                                          |
| `<stdint.h>`    | `int64_t`, `uint64_t`, `uint32_t`, `uint8_t` and their limits, `SIZE_MAX`, `INT64_C`, `UINT64_C` |
| `<stddef.h>`    | `offsetof`                                                                                       |
| `<stdio.h>`     | `fclose`, `ferror`, `fflush`, `fopen`, `fprintf`, `fread`, `fwrite`                              |
| `<stdio.h>`     | `rename`, `rewind`, `tmpfile`                                                                    |
| `<stdlib.h>`    | `atexit`, `exit`, `free`, `getenv`, `malloc`, `qsort`, `realloc`                                 |
| `<string.h>`    | `memchr`, `memcmp`, `memcpy`, `memmove`, `strcmp`                                                |
| `<string.h>`    | `strchr`, `strerror`, `strlen`, `strrchr`                                                        |

| Header of POSIX | What is used                                                  | For                              |
| --------------- | ------------------------------------------------------------- | -------------------------------- |
| `<unistd.h>`    | `fork`, `execv`, `_exit`, `dup2`, `STDIN_FILENO`              | to run `cc` or a program         |
| `<unistd.h>`    | `STDOUT_FILENO`, `STDERR_FILENO`                              | to hide what `cc` says           |
| `<sys/wait.h>`  | `waitpid`, `WIFEXITED`, `WEXITSTATUS`                         | its exit code                    |
| `<sys/wait.h>`  | `WIFSIGNALED`, `WTERMSIG`                                     | the signal that ended a program  |
| `<signal.h>`    | `sigaction`, `sigemptyset`, `kill`, `SIGHUP`, `SIGQUIT`       | to end after a program           |
| `<signal.h>`    | `SIGCHLD`                                                     | its exit code                    |
| `<signal.h>`    | `SIGXFSZ`                                                     | a file that grows too large      |
| `<stdio.h>`     | `fileno`                                                      | the stdin and output of `cc`     |
| `<unistd.h>`    | `write`                                                       | to tell the result of a test     |
| `<unistd.h>`    | `access`, `R_OK`, `X_OK`, `link`, `rmdir`, `unlink`           | to find and to place files       |
| `<unistd.h>`    | `W_OK`, `fchown`, `readlink`                                  | to write a file                  |
| `<dirent.h>`    | `opendir`, `readdir`, `closedir`                              | to read the exact name of a file |
| `<sys/stat.h>`  | `stat`, `lstat`, `S_ISREG`                                    | to tell what a file is           |
| `<sys/stat.h>`  | `S_ISDIR`                                                     | to find the files of tests       |
| `<sys/stat.h>`  | `S_ISLNK`, `fchmod`                                           | to write a file                  |
| `<stdlib.h>`    | `mkdtemp`, `realpath`                                         | a new folder, a path             |
| `<stdlib.h>`    | `mkstemp`                                                     | a new file of the cache          |
| `<unistd.h>`    | `close`                                                       | a new file of the cache          |
| `<sys/stat.h>`  | `mkdir`, `utimensat`                                          | the folders and times of it      |
| `<fcntl.h>`     | `AT_FDCWD`                                                    | the current folder               |
| `<sys/types.h>` | `pid_t`                                                       | the type of a process            |
| `<sys/types.h>` | `ssize_t`                                                     | the size of a link               |
| `<errno.h>`     | `EEXIST`, `EINTR`, `ENOENT`, `ENOTSUP`, `EOPNOTSUPP`, `EPERM` | why a call failed                |
| `<errno.h>`     | `ENOTDIR`                                                     | a part of a path is a file       |

`run()` does not exist yet. It will need `fork`, `waitpid` and `execvp`, and adds `execvp` here when it comes.

| Other name         | Why                                                                        |
| ------------------ | -------------------------------------------------------------------------- |
| `_Noreturn`        | a keyword of C17                                                           |
| `_Static_assert`   | a keyword of C17                                                           |
| `_XOPEN_SOURCE`    | asks the headers for POSIX.1-2008                                          |
| `_DARWIN_C_SOURCE` | asks the headers of macOS for `mkdtemp`, which they hide; others ignore it |

A new function goes into both languages of this document, in the same change as the code that calls it.

## What the C still relies on

POSIX promises a byte of 8 bits and `int64_t`, which is two's complement. The rest is implementation-defined:

- **All characters of a name count.** C17 promises 63 inside a file, and 31 between files.
- **A program may be larger than C17 promises.** It promises 127 nested blocks, 511 names in a block and 4095
  external names. A string of more than 4095 bytes is written as an array of characters, since `-pedantic` refuses a
  longer literal.
- **A `double` is the binary64 of IEEE-754**, with the arithmetic of Annex F of C17, so a division by 0 is defined. The
  runtime does not compile where a `double` has another size, or is computed with more bits than it holds.
- **A number is read as the nearest `double`.** C17 allows the one beside it for a number with many digits, but GCC and
  Clang give the nearest.
- **The text of an error of the system** comes from `strerror`, so it differs between systems.

What C leaves open is never left to it:

- **Order.** Each step of an expression is a statement of its own, so the steps run from left to right.
  In the runtime in Zerg, one may hold operators on variables, constants and memory that it only reads, where no order
  shows, and a call of a `zg_` function that changes none of them.
- **Memory** is read in the runtime in Zerg as the type that it was written as: an `int64_t`, a `const char *` for each
  address, or a `uint8_t` for a byte of anything. `zerg.c` does not compile where a part of a `zg_str`, a `zg_text`, a
  `zg_box` or the state has another place than the one that `str.zg` and `box.zg` use. The memory of a new `str` comes from
  `malloc`, so it has the type of what is written, and that of a new box has the type of the `box_` that is copied
  there.
- **A function** never becomes a `void *`, which C17 does not allow: the generated C writes `empty_` into a box, and
  `zg_empty_box` of `zerg.c` calls it.
- **Overflow** of an integer is checked before it happens, also in the runtime in Zerg, whose primitives are
  plain operators of C. The unsigned types are computed in 64 bits, so C never turns a `uint8_t` into an `int` in the
  middle of a sum.
- **A shift** by a count that C does not define raises. The bits of an `int` are moved without its sign, so no result
  depends on how a compiler shifts or converts a negative number.
- **A `double` becomes an `int64_t`** only after a check that it fits.
- **Two operations on a `double` that round** never share an expression, also in the runtime in Zerg: the first one goes
  to a variable. So a compiler never joins two of them into one that rounds once: Clang does that only inside of one
  expression, and GCC not at all with `-std=c17`.
- **The text of a `double`** comes from integers alone, not from `printf`, and never holds the sign of a NaN.
- **A `char` may be signed.** A byte is read as an `unsigned char`, and written as an octal escape when it is not
  printable ASCII.
- **Two addresses** are subtracted only inside of one object: what `memchr` finds becomes its distance from the start, and
  -1 when it finds nothing.
- **A loop without an end** is `for (;;)`, which C may not take for one that ends.

## The check

`make contract` runs `scripts/contract`. It needs no fixed place or port, and reads only the repository.

- It compiles the runtime in C, the C of `zerg0` and `zerg` for `zerg.zg`, and the C of `zerg` for every test in
  `testdata/run` and `testdata/run-fail`, each under the flags of rule 3. Each of these programs has the C
  of `int.zg`, `bits.zg`, `unsigned.zg`, `float.zg`, `str.zg` and `box.zg`, the runtime in Zerg. Without the submodule
  it skips the tests.
- It refuses any name in generated C that is not in [The names](#the-names), so it also finds an extension that no flag
  reports, such as `__auto_type` in GCC.
- It refuses what the runtime uses and the tables above do not list.

`make programs` also builds the tests with these flags, runs them, and holds the output and the exit code of each to one
record, so every compiler gives the same. CI runs both with GCC and Clang, on Linux and macOS.

`make single` builds them again, each from the one file of `zerg build -c`, under the same flags.

None of them can see rule 5: that is for the review of a change.
