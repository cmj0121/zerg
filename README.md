# Zerg

English | [繁體中文](README.zh-TW.md)

> Write the code as you think — one way, and only one way, to do it.

Zerg is a **compiled, general-purpose language**. The compiler translates your source to **C**, then hands
it to a C compiler (`cc`) for the native binary.

## Hello, world

```zerg
fn main() {
    print "Hello, Zerg!"
}
```

```sh
zerg run hello.zg                    # build it and run it
zerg hello.zg -o hello               # build the program hello
zerg build -c hello.zg -o hello.c    # write it as one C file, without a C compiler
zerg test                            # run the tests of every _test.zg
zerg lint hello.zg                   # warn about code that has a more standard form
```

`hello.c` holds the whole program, and needs nothing else of Zerg. On any machine with a C compiler,
`cc -std=c17 hello.c -o hello` builds it.

## Highlights

| Highlight              | What it means                                                                            |
| ---------------------- | ---------------------------------------------------------------------------------------- |
| **One way to do it**   | one form for each idea, and a [grammar](GRAMMAR) with only one reading                   |
| **Errors that teach**  | each one shows the line, says why it is wrong, and often how to fix it                   |
| **Static types**       | they are inferred, and never convert by themselves                                       |
| **Safe by default**    | only a `mut` variable changes, and an `int` that overflows ends the program, never wraps |
| **Small and portable** | a program becomes C17, and GCC or Clang makes it a native binary                         |
| **Written in itself**  | the compiler is a Zerg program, and rebuilds itself byte for byte                        |

A mistake looks like this:

```text
demo.zg:3:5: count is not mut [E220]
  |
3 |     count = count + 1
  |     ^^^^^
  why: only a variable declared with mut can change, and line 2 declares count without it
  help: declare it as mut count := ...
```

## The codes

`zerg build` refuses a wrong program with an `E` code. `zerg lint` warns about a right one that has
a more standard form, with an `L` code. The first digit tells what it is about:

| Codes          | `E`: an error                               | `L`: a warning                                |
| -------------- | ------------------------------------------- | --------------------------------------------- |
| `E1xx`, `L1xx` | the tokens and the syntax                   | a shorter standard form, such as a sugar      |
| `E2xx`, `L2xx` | the imports, the names and the declarations | a declaration that is not needed or not exact |
| `E3xx`, `L3xx` | the types and the constants                 | an operation whose type is easy to mistake    |
| `E4xx`, `L4xx` | the flow of a function, `main` and tests    | the branches and the flow                     |

`zerg explain E220` tells the rule, with a program that breaks it and one that keeps it.
[docs/errors.md](docs/errors.md) and [docs/lint.md](docs/lint.md) list every code.

## Getting started

You need Go 1.27, `make`, and GCC or Clang as `cc` in `PATH`.

```sh
make build      # bin/zerg
make install    # ~/.local/bin/zerg
```

`make help` shows the other commands.

## Read more

- [docs/language.md](docs/language.md): the language and its standard library
- [docs/errors.md](docs/errors.md): every error message
- [docs/architecture.md](docs/architecture.md): how the compiler works
- [docs/format.md](docs/format.md): the one style, which `zerg fmt` writes
- [docs/desugar.md](docs/desugar.md): the code that each sugar stands for, which `zerg desugar` writes
- [docs/lint.md](docs/lint.md): what `zerg lint` warns about
- [docs/testing.md](docs/testing.md): what `make test` runs
- [docs/c-contract.md](docs/c-contract.md): the C that it writes
- [examples](examples/README.md): small programs, from easy to more complex
- [editors/vim](editors/vim/README.md): the syntax for Vim and Neovim, and `zerg fmt` on save

## DDD (Dream-Driven Development)

This project is based on the DDD (dream-driven development) methodology which means the project
is based on what I dream of.

All the features are based on my needs and my dreams.
