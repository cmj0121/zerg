<!-- SPDX-License-Identifier: CC-BY-SA-4.0 -->
<!-- Copyright (c) 2026 cmj -->

# From Zerg to a binary

Zerg has two compilers, and both turn Zerg into C and call `cc`:

- `zerg0` in `src/bootstrap` is the seed, written in Go. It exists to build the first `zerg`.
- `zerg` in `src/compiler` is written in Zerg, and compiles itself.

```text
zerg.zg --zerg0--> zerg --zerg.zg--> second zerg --zerg.zg--> third zerg
```

`make selfhost` proves it: the second and the third `zerg` are the same file, byte for byte.

## The stages of zerg0

| Stage | File        | From → to                                                   |
| ----- | ----------- | ----------------------------------------------------------- |
| Lex   | `lexer.go`  | source → the tokens of [`GRAMMAR`](../GRAMMAR)              |
| Parse | `parser.go` | tokens → a tree; one method for each rule of `GRAMMAR`      |
| Check | `check.go`  | tree → the same tree with types, or the reason to refuse it |
| Emit  | `emit.go`   | tree → one C file                                           |
| Build | `main.go`   | C file and runtime → binary, with `cc -std=c17`             |

## The first zerg

`zerg` is a dummy: it can do what its own source needs, and no more.

- It turns the forms of `GRAMMAR` into C one by one, without a tree. A token is a position in the source, because
  there is no list yet.
- It checks the syntax, and of the meaning only what would break the C it writes: a name declared twice in the blocks
  that a return releases, and a function that can end without a return or holds a statement after one. It does not
  check other names, types, what may change, or that a comment and a string are UTF-8. A program with such a mistake
  may be refused by `cc`, or be accepted; `zerg0` refuses it.
- It leaves the choice by type to the C compiler, with the `ZG_` macros of `zerg.h`. They use extensions of C that GCC
  and Clang have: `__auto_type` and statement expressions.

## The C that zerg0 writes

- A program is one C file, which includes `zerg.h`. A function `f` becomes `f_f`, and a variable `v` becomes `v_v`,
  so no name of Zerg meets a name of C or of the runtime.
- Each step of an expression goes to a C variable of its own. C leaves the order of arguments open; Zerg runs them
  from left to right.
- `and` and `or` become an `if`, so the right side runs only when it is needed.
- The C `main` calls `zg_start`, the `main` of the program, and `zg_end`.

## The runtime

`src/runtime` holds `str`, checked `int` and the builtins. It is compiled into every binary.

- `int` is a signed 64-bit number. An overflow raises a runtime exception.
- `str` is a run of bytes that never changes, with a count of its owners. A literal is never released.
- One rule covers ownership: each step that gives a `str` owns it, and the step that uses it takes it over. A variable
  releases its `str` when it gets another value, when its block ends, and before a `return`.
- A runtime exception says why on stderr and exits 2. A program cannot handle it yet.

The builtins are what the source of `zerg` needs and Zerg cannot express:

| Builtin                                        | What it does                                                       |
| ---------------------------------------------- | ------------------------------------------------------------------ |
| `arg(i: int) -> str`                           | an argument of the program, from 0; empty when there are fewer     |
| `read_file(path: str) -> str`                  | the whole file                                                     |
| `len(s: str) -> int`                           | the number of bytes                                                |
| `byte_at(s: str, i: int) -> int`               | one byte                                                           |
| `slice(s: str, from: int, to: int) -> str`     | the bytes from `from` up to, but not including, `to`               |
| `cc(code: str, runtime: str, out: str) -> int` | compiles C with the runtime; the exit code of `cc`, 127 without it |
| `fail(why: str)`                               | says why on stderr and exits 1                                     |

## The call to the C compiler

Both call `cc`, found in `PATH`, and find the runtime from the root of this repository. `make install`
builds a `zerg0` that holds the path of its installed runtime, so it runs from any folder.

Both build the program in a folder beside `out`, and move it to `out` only when `cc` succeeds, so a build
that fails leaves `out` as it was. Both replace an `out` only when it is a program already, and never a file that
appears at `out`, or takes the place of the program there, while `cc` runs. `zerg0` also refuses an `out` that is its
own source, and `zerg` a path with a zero byte in it.

| Exit code | Meaning                                            |
| --------- | -------------------------------------------------- |
| 1         | the program or command line is refused, or no `cc` |
| 2         | a file cannot be read or written                   |
| 3         | `cc` refuses the C of `zerg0`; this is a bug       |

A refused program never leaves an executable.
