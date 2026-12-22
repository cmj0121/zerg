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
bin/zerg0 hello.zg -o hello         # compile hello.zg into the program hello
./hello
```

`zerg0` and `zerg` take the same command line, `[build] <file.zg> -o <out>`; `zerg0 -v` logs each step.
`zerg0` checks every rule of the language. `zerg` refuses an error in the syntax, the names, the signatures, the paths
to a `return`, or the types of expressions and calls as `zerg0` does, with the same first error and message. It does not
check what may change, the type of a `return`, or a result that is not used.
Both replace an existing `out` only when it is a program already.
See [docs/architecture.md](docs/architecture.md) for how they work, and
[editors/vim](editors/vim/README.md) for the Vim syntax.

| Command         | What it does                                                                            |
| --------------- | --------------------------------------------------------------------------------------- |
| `make build`    | build `bin/zerg0`, then `bin/zerg1` with it, then `bin/zerg` with `bin/zerg1`           |
| `make test`     | run `lint`, `grammar`, `testdata`, `selfhost`, `anywhere` and the Go tests of `zerg0`   |
| `make lint`     | run the `pre-commit` hooks on all files, and `go vet`                                   |
| `make grammar`  | prove that [`GRAMMAR`](GRAMMAR) has only one reading                                    |
| `make testdata` | run the tests written in Zerg; skipped when the `testdata` submodule is not checked out |
| `make selfhost` | prove that `zerg` builds itself, byte for byte                                          |
| `make anywhere` | prove that `zerg` finds its runtime from any folder                                     |
| `make install`  | install `zerg0` and its runtime below `PREFIX` (`~/.local`), and the Vim syntax         |

The tests in `testdata` are a private submodule, so GitHub CI runs only `make grammar` and
`make build selfhost anywhere`, with GCC and Clang.

## DDD (Dream-Driven Development)

This project is based on the DDD (dream-driven development) methodology which means the project
is based on what I dream of.

All the features are based on my needs and my dreams.
