# Zerg

English | [繁體中文](README.zh-TW.md)

> Write the code as you think — one way, and only one way, to do it.

Zerg is a **compiled, general-purpose language**. The compiler translates your source to **C**, then hands
it to a C compiler (`cc`) for the native binary.

```text
hello.zg → lexer → parser → type check → C codegen → C17 → cc → ./hello
```

## Getting started

You need Go 1.27, `make`, and GCC or Clang as `cc` in `PATH`.

```sh
make build                          # bin/zerg0, the seed compiler; bin/zerg1, built by it; bin/zerg, built by bin/zerg1
bin/zerg hello.zg -o hello          # compile hello.zg into the program hello
./hello
```

`make install` builds `zerg` and installs it as `~/.local/bin/zerg`; `make install PREFIX=<folder>` installs it
elsewhere. With that `bin` in `PATH`, `zerg hello.zg -o hello` works in any folder. `zerg0` is not installed: it runs
only from the root of this repository. A `zerg0` of an earlier install stays, and you may remove it.

A program may have several files. `import "pkg:a/b"` at the top of a file gives it the `pub` functions of `a/b.zg`, below
the folder of `hello.zg`, as `b.f()`; `import "pkg:a/b" as c` gives them as `c.f()`.

A folder with a file `mod.zg` is one module: `import "pkg:parser"` reads `parser/mod.zg`, and no file outside the folder
can import another file of it. `pub import "pkg:parser/expr"` in `mod.zg` makes that file public, as `parser.expr.f()`.

`import "io"`, without `pkg:`, is a module of the standard library, which is written in Zerg in `src/std`:
`io.read_file(path)` gives the whole file at `path`, and `io.write_file(path, s)` makes `s` all that the file holds. When
either fails, the program ends with an error; a file that cannot be written stays as it was.

`const TAB := 9`, outside every function, names a value that the compiler works out. The whole file can use it, and with
`pub const` other files too, as `b.TAB`.

The command line is `zerg [build] <file.zg> -o <out>`. `zerg` checks every rule of the language, and replaces an
existing `out` only when it is a program already. `zerg0` only builds `zerg1`: it checks nothing, knows only the forms
that `src/compiler` uses, and `zerg0 -v` logs each step. When `src/compiler` has a mistake, `make build` fails and ends
with the message of a `zerg1` that names it. `ZERG_DEBUG_CC=1` makes `zerg` show what the C compiler says.
See [docs/architecture.md](docs/architecture.md) for how they work, [docs/c-contract.md](docs/c-contract.md) for the C
they write, and [editors/vim](editors/vim/README.md) for the Vim syntax.

| Command         | What it does                                                                       |
| --------------- | ---------------------------------------------------------------------------------- |
| `make build`    | build `bin/zerg0`, then `bin/zerg1` with it, then `bin/zerg` with `bin/zerg1`      |
| `make test`     | run every check below: all but `record` and `install`                              |
| `make lint`     | run the `pre-commit` hooks on all files, and `go vet`                              |
| `make grammar`  | prove that [`GRAMMAR`](GRAMMAR) has only one reading                               |
| `make testdata` | run the tests written in Zerg; skipped without the `testdata` submodule            |
| `make record`   | write down what `zerg` says about every cut of the tests that run                  |
| `make same`     | prove that `zerg1` and `zerg` do the same, and write the same C                    |
| `make selfhost` | prove that `zerg` builds itself, byte for byte                                     |
| `make anywhere` | prove that `zerg` finds its runtime and the standard library from any folder       |
| `make failures` | prove what `zerg` says when the C compiler fails, and that it hides what `cc` says |
| `make files`    | prove that `io.write_file` writes a whole file or changes nothing                  |
| `make print`    | prove that `print` writes a value of each type, and that no text is lost           |
| `make why`      | prove that `make build` says why when a mistake keeps `zerg1` from ending          |
| `make contract` | prove that generated C and the runtime keep the [C contract](docs/c-contract.md)   |
| `make programs` | run the tests written in Zerg, built with the flags of the C contract              |
| `make install`  | install `zerg` and all it needs below `PREFIX` (`~/.local`), and the Vim syntax    |

The tests in `testdata` are a private submodule, so GitHub CI runs only `make grammar` and
`make build selfhost anywhere failures files print contract`, with GCC and Clang on Linux. The CI of `zerg-testdata` runs
the tests with the same compilers once a week, also on macOS. `scripts/with-cc.sh gcc make programs` runs a command with
one C compiler as `cc`.

## DDD (Dream-Driven Development)

This project is based on the DDD (dream-driven development) methodology which means the project
is based on what I dream of.

All the features are based on my needs and my dreams.
