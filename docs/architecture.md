---
SPDX-License-Identifier: CC-BY-SA-4.0
SPDX-FileCopyrightText: 2026 cmj
---

# From Zerg to a binary

English | [繁體中文](architecture.zh-TW.md)

Zerg has two compilers, and both turn Zerg into C and call `cc`:

- `zerg0` in `src/bootstrap` is the seed, written in Go. It only builds `zerg1`, the first build of `zerg.zg`, and is
  as small as that allows.
- `zerg` in `src/compiler` is written in Zerg, and compiles itself. `zerg.zg` is its main file, and stands here for
  [all of them](#the-files-of-zerg).

```text
zerg.zg --zerg0--> zerg1 --zerg.zg--> zerg --zerg.zg--> zerg
```

`make build` has `zerg0` build `zerg1` from `zerg.zg`, then `zerg1` build `zerg`. `make selfhost` proves that `zerg`
compiles itself: `zerg` rebuilds `zerg.zg` into the same file, byte for byte.

## The stages of zerg0

| Stage | File        | From → to                                              |
| ----- | ----------- | ------------------------------------------------------ |
| Lex   | `lexer.go`  | source → the tokens of [`GRAMMAR`](../GRAMMAR)         |
| Parse | `parser.go` | tokens → a tree; one method for each rule of `GRAMMAR` |
| Emit  | `emit.go`   | the trees of all files → one C file                    |
| Build | `main.go`   | C file and runtime → binary, with `cc -std=c17`        |

`zerg0` reads only the forms that `zerg.zg` uses: `{}` on one line, `not not a`, `/`, `**`, a `-` with one side, the
operators on bits, a number in hex, a FLOAT, a RUNE, a BYTE, an `import` with `as` or `pub` or of a file in another
folder, a name with two `.`, [`print`](language.md#print) and [sugar](language.md#the-sugar) are in `GRAMMAR`, but not
in `zerg0`. Neither is [shadowing](language.md#shadowing). When `zerg.zg` starts to use a form, a builtin or an escape
that differs in C, `zerg0` grows by it.

`zerg0` checks nothing, so it builds wrong programs too: every error is for `zerg` to find. It works a type out only
where the C depends on it, for the type of a C variable and for what a `str` does.

### A mistake in zerg.zg

A mistake gives C that `cc` refuses, or a `zerg1` with the mistake in it. That `zerg1` may say what is wrong, but it may
also crash, blame a line that is right, or never end, so `make build` stops it after a minute.

So when a step of `make build` fails, `scripts/why.sh` builds `zerg1` again, from the last commit that builds, and has
it read the `src/compiler` of now. Its message names the file with the mistake. It comes last, after the words `zerg1 of
<commit>, the last commit that builds, says:`, and is the one to trust. A mistake that is already committed is found the
same way, up to 10 commits back. `scripts/why.sh` stops each `zerg1` after 10 seconds, so one that never ends does not
hold `make build`.

The C has a `#line` for each line, so an error of `cc` names the file and the line of `src/compiler` too. `make` sets
`ZERG_DEBUG_CC`, so `zerg1` shows [what `cc` says](#when-the-c-compiler-fails).

## The first zerg

`zerg` is a dummy: it can do what its own source needs, and little more, such as the arithmetic of the integer types and
of `float`, and `import`.

- It turns the forms of `GRAMMAR` into C one by one, without a tree. A token is a position in the source, because
  there is no list yet.
- It refuses every program that has an error: see the contract below.
- Its C is C17 without extensions, as the [C contract](c-contract.md) says.

### The files of zerg

A file imports only files above it here, since imports never form a cycle:

| File          | What it holds                                                                   |
| ------------- | ------------------------------------------------------------------------------- |
| `bytes.zg`    | how to find, to replace and to tell the bytes of a `str`                        |
| `scan.zg`     | where each token starts and ends, and why a bad one is bad                      |
| `source.zg`   | the source of one file, its name, and `refuse`                                  |
| `integer.zg`  | integers of any size, as decimal digits                                         |
| `token.zg`    | what each token says, and the refusal of a bad one                              |
| `syntax.zg`   | the `read_` functions, one for each rule of `GRAMMAR`, and where its parts are  |
| `scope.zg`    | the names declared so far, the builtins among them, and what each one means     |
| `package.zg`  | the files of a program, and the imports between them                            |
| `type.zg`     | the types of expressions                                                        |
| `constant.zg` | the values of constants                                                         |
| `check.zg`    | the checks of a file, from its signatures to its statements                     |
| `emit.zg`     | the C of a function                                                             |
| `zerg.zg`     | `main`: the command line, the order of the work, and the call of the C compiler |

## How zerg finds the first error

`zerg` reads each file three times: a recognizer, one function for each rule of `GRAMMAR`, then
the checks of the tables above, then the C generator. A token is its offset, and is
lexed when a rule asks for it, so a bad token is refused only when it is reached. The checks and the C generator have no
reader of their own: they find where a statement, a block or an expression ends with the `read_` functions, so a syntax
error comes only from the recognizer. The C generator refuses nothing.

```text
load(src: str, files: str, loading: str) -> str         # reads src and what it imports; returns files with them
read_program(src: str)                                  # refuses the first syntax error, or returns
read_import(src: str, pos: int) -> int                  # pos: the first token; returns the token after the rule
read_definition(src: str, pos: int) -> int              # also read_function, for one without pub
read_param(src: str, pos: int) -> int
read_block(src: str, pos: int, depth: int) -> int       # depth: the levels outside the rule
read_stmt(src: str, pos: int, depth: int) -> int
read_case(src: str, pos: int, depth: int) -> int        # one line of a match
read_expr(src: str, pos: int, depth: int) -> int        # also read_or, read_and, read_not, read_compare,
read_call(src: str, pos: int, depth: int) -> int        #   read_add, read_mul, read_unary, read_power and
read_call_args(src: str, pos: int, depth: int) -> int   #   read_primary, with the same arguments
check(src: str, known: str) -> str                      # refuses the first error of the checks, or returns the names
work_out(src: str, pos: int, functions: str, loading: str) -> str       # adds the value of the constant at pos
expr_type(src: str, pos: int, functions: str, variables: str) -> str    # refuses, or returns a type, or number
kind(src: str, pos: int) -> str     # its token in GRAMMAR, EOF, a keyword or an operator; refuses a bad token
next(src: str, pos: int) -> int     # the offset of the next token; stops at a comment that is not UTF-8
end_of(src: str, pos: int) -> int   # the offset after the token at pos, or below 0 for why it is bad; refuses nothing
nest(src: str, pos: int, depth: int) -> int             # depth + 1, or the depth error at pos; reads no token
expected(src: str, pos: int, wanted: str, why: str, help: str)          # refuses expected <wanted>, found <found>
refuse(src: str, pos: int, message: str, why: str, help: str)           # refuses the token at pos, and ends zerg
```

- Every `src` starts with the path of its module and a `:`, as `a/b:`, or with only the `:` for the main file. So a
  position is enough for a message to name its file, and no function needs the file as one more argument.
- `load` gives every file once, as one `str`, each after its size and after the files it imports. `loading` holds the
  files that wait for `src`, which is how a cycle is found.
- A token that starts right after a letter, a digit or `_` is the bad token of `a number cannot be followed by`.
- The checks and the C generator call the same `read_` functions at depth 0, on a source that `read_program` accepted.
- The names declared so far are one `str`, each with its type after a `=`: `:f:=int(str,):` is `fn f(a: str) -> int`,
  `:a:=str:` is a variable, and `:a:=str mut:` is one that may change. `:return:=int:` among the variables is the result
  of the function they are in. The newest variable comes first, so it is the one that is found. No name holds a `:` or a
  `=`, and no name is a keyword, so there is no need for a list. A block gets the variables around it as a value, so its
  own end with it. Each name but a builtin also has the line that declares it, for the `why` of a refusal, such
  as the 3 in `:a:=int mut 3:`. The forms given here leave it out.
- The types `number`, `signed` and `whole` are those of an expression without a type, and tell what it can become: any
  type of a number, only an `int` or a `float`, or only an integer. `settle` gives it the type of what is beside it, or
  `int` when it cannot be that, and checks each number. The C generator writes such steps with a gap where the C depends
  on the type, and `typed` fills it.
- Each file has functions of its own. `:import b:=a/b:` among them is the module `b`, `:a/b.f:=int(str,):` a `pub`
  function of `a/b.zg`, and `:private a/b.g:` one that is not. `:module a.b:=a/b:` is the module `b` that `a/mod.zg`
  makes public, and `:private module a.c:` one that it does not. `:@io.f:=int(str,):` is a function of the standard
  library: its paths start with an `@`, so `io` and `pkg:io` never meet. No name of Zerg has a space, a `/`, a `.` or an
  `@` in it.
- `:at C:=12:` is a constant of this file, whose name is at 12, and `:const C:=int 9:` is its value, which `work_out`
  adds. `:const a/b.C:=int 9:` is a `pub` constant of `a/b.zg`, and `:private const a/b.D:` one that is not. A value is
  an integer in decimal, a `float` as the source has it, `true` or `false`, or the text of a `str` in C, where a `:` is
  always an escape.
- Integers are worked out as decimal digits, so no result is too large for `zerg` before its size is checked: `zerg.zg`
  has only `int`, which cannot hold every `uint`.
- `expr_type`, with one function for each level of an expression, works the type out from the source and keeps
  nothing. The C generator does not ask it: each step it writes carries its type, so no expression is typed twice.

## The C that both write

The C of `zerg`, and of `zerg0` for `zerg.zg`, keeps the [C contract](c-contract.md).

- A program is one C file, which includes `zerg.h`. A function `f` becomes `f_f`, and a variable `v` becomes `v_v`,
  so no name of Zerg meets a name of C or of the runtime. In `zerg`, a `v` that shadows another variable becomes
  `v57_v`, after the offset of its name: both may be alive in one block, and C has only one variable of a name there.
- The function `f` of the module `a/b` becomes `m1a1b_f`: `m`, each part of the path after its size, `_` and the name. A
  part never starts with a digit, so two functions never get one name. The name depends on nothing else, not on the
  file with the import or its `as`. A function of `a/mod.zg` is one of the module `a`: `m1a_f`.
  One of the module `io` of the standard library is `std2io_f`, and in the C of `zerg0` `m2io_f`.
- A constant has no name in C: each use of it is a step with its value.
- Each step of an expression goes to a C variable of its own, with its type. In `zerg` it is named after the offset of
  its token, so no counter is needed. In an f-string these are the offsets of its braces and its texts. C leaves
  the order of arguments open; Zerg runs them from left to right.
- `and` and `or` become an `if`, so the right side runs only when it is needed.
- A `match` becomes a `for (;;)` that runs once, and each case in it an `if` that ends with a `break`. So more cases do
  not make the C deeper. The value is a step before the loop, and its `str` is released before the statements of a case.
- A `print` is a call of `zg_print` with the step of `str(x)`.
- The C `main` calls `zg_start`, the `main` of the program, and `zg_end`.

## The call to the C compiler

Both call `cc`, found in `PATH`. The command line is `zerg [build] <file.zg> -o <out>`, and `zerg0 -v` logs each step.

`zerg0` finds the runtime from the root of this repository, so it runs only there, and `make install` does not
install it. `make install PREFIX=<folder>` installs `zerg` in another place than `~/.local`.

`zerg` runs from any folder. It holds no path of its own, so every build of it is the same: it looks for the runtime in
`../lib/zerg`, where `make install` puts it, and then in `../src/runtime`, both from the folder of the `zerg` that runs,
after links. The builtin `program_folder` gives that folder. POSIX cannot tell which program runs, so it follows the
name `zerg` was started by, and looks a name without a `/` up in `PATH`. It never looks in the current folder, where
anyone may have put a runtime. Without a runtime `zerg` says so, and does not call `cc`.

`zerg` builds the program in a folder beside `out`, and moves it to `out` only when `cc` succeeds, so a build
that fails leaves `out` as it was. It replaces an `out` only when it is a program already, and never a file that
appears at `out`, or takes the place of the program there, while `cc` runs. It refuses a path with a zero byte in it.

| Exit code of `zerg` | Meaning                                                                |
| ------------------- | ---------------------------------------------------------------------- |
| 1                   | the program or command line is refused, or no `cc`, runtime or library |
| 2                   | a runtime exception, such as a file that cannot be read or written     |
| 3                   | an internal error: `cc` failed on the C that `zerg` wrote              |

`zerg0` has `cc` write to `out`, whatever is there: only `make build` calls it.

A build that fails never leaves an executable.

### When the C compiler fails

`zerg` refuses a wrong program before it calls `cc`, so C that `cc` refuses is a bug of `zerg`. It says
`internal error: the C compiler failed on generated code`, asks for a bug report, and exits 3.

What `cc` says is about C that the user never wrote, so `zerg` hides all of it: errors, warnings and the words of the
linker. For those who work on a compiler, `ZERG_DEBUG_CC=1 zerg main.zg -o main` shows it. Any value but an empty one
does, and `make` sets it. It is a variable of the environment and not an option, so it also reaches a `zerg` that a
script runs. The builtin `cc` reads it, so it works in every program that calls `cc`.

| What happens                                                     | Exit code of `zerg` |
| ---------------------------------------------------------------- | ------------------- |
| `cc` exits with an error, from the compiler or the linker        | 3                   |
| a signal ends `cc`                                               | 3                   |
| `cc` is not in `PATH`, or exits 127, as a shell without it does  | 1                   |
| `out` cannot be written, which `zerg` finds before or after `cc` | 2                   |

`cc` gives the same exit code when it refuses the C, when the disk is full and when its own installation is broken. So
`zerg` calls each of them an internal error; `ZERG_DEBUG_CC` tells them apart. `make failures` checks this table with a
`cc` that stands in for the real one.
