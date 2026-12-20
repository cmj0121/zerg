<!-- SPDX-License-Identifier: CC-BY-SA-4.0 -->
<!-- Copyright (c) 2026 cmj -->

# From Zerg to a binary

`zerg0` in `src/bootstrap` is the compiler for now. It is written in Go, and it is the seed: it will build the first
`zerg`, which is written in Zerg. That `zerg` has to wait until a Zerg program can read and write files.

```text
program.zg --zerg0--> C --cc, with the runtime--> binary
```

## The stages

| Stage | File        | From → to                                                   |
| ----- | ----------- | ----------------------------------------------------------- |
| Lex   | `lexer.go`  | source → the tokens of [`GRAMMAR`](../GRAMMAR)              |
| Parse | `parser.go` | tokens → a tree; one method for each rule of `GRAMMAR`      |
| Check | `check.go`  | tree → the same tree with types, or the reason to refuse it |
| Emit  | `emit.go`   | tree → one C file                                           |
| Build | `main.go`   | C file and runtime → binary, with `cc -std=c17`             |

## The emitted C

- A program is one C file, which includes `zerg.h`. A function `f` becomes `f_f`, and a variable `v` becomes `v_v`,
  so no name of Zerg meets a name of C or of the runtime.
- Each step of an expression goes to a C variable of its own. C leaves the order of arguments open; Zerg runs them
  from left to right.
- `and` and `or` become an `if`, so the right side runs only when it is needed.
- The C `main` calls `zg_start`, the `main` of the program, and `zg_end`.

## The runtime

`src/runtime` holds `str` and checked `int`. It is compiled into every binary.

- `int` is a signed 64-bit number. An overflow raises a runtime exception.
- `str` is a run of bytes that never changes, with a count of its owners. A literal is never released.
- One rule covers ownership: each step that gives a `str` owns it, and the step that uses it takes it over. A variable
  releases its `str` when it gets another value, when its block ends, and before a `return`.
- A runtime exception says why on stderr and exits 2. A program cannot handle it yet.

There are no builtin functions, so a program cannot read or write anything yet.

## The call to the C compiler

`zerg0` calls `cc`, found in `PATH`, and finds the runtime from the root of this repository. `make install`
builds a `zerg0` that holds the path of its installed runtime, so it runs from any folder.

| Exit code | Meaning                                            |
| --------- | -------------------------------------------------- |
| 1         | the program or command line is refused, or no `cc` |
| 2         | a file cannot be read or written                   |
| 3         | `cc` refuses the emitted C; this is a bug          |

A refused program never leaves an executable.
