---
SPDX-License-Identifier: CC-BY-SA-4.0
SPDX-FileCopyrightText: 2026 cmj
---

# The tests of Zerg

English | [繁體中文](testing.zh-TW.md)

What `make test` runs, and how the tests written in Zerg work.

## What make test runs

Each step is a target of its own, and `make help` leaves it out:

| Command           | What it does                                                                             |
| ----------------- | ---------------------------------------------------------------------------------------- |
| `make lint`       | run the `pre-commit` hooks on all files, `go vet`, and `zerg lint`                       |
| `make grammar`    | prove that [`GRAMMAR`](../GRAMMAR) has only one reading                                  |
| `make testdata`   | run the tests written in Zerg; skipped without the `testdata` submodule                  |
| `make same`       | prove that `zerg1` and `zerg` do the same, and write the same C                          |
| `make selfhost`   | prove that `zerg` builds itself, byte for byte                                           |
| `make anywhere`   | prove that `zerg` finds its runtime and the standard library from any folder             |
| `make failures`   | prove what `zerg` says when the C compiler fails, and that it hides what `cc` says       |
| `make objects`    | prove that each file of a program becomes an object file of its own                      |
| `make cache`      | prove that a build takes from the cache only what is the same, with the same result      |
| `make primitives` | prove that [the primitives](architecture.md#the-runtime-in-zerg) are the same in `zerg0` |
| `make items`      | prove `==`, the text and the release of a list of each type, and that no other has any C |
| `make run`        | prove that `zerg run` does what a build and the program do, and leaves nothing           |
| `make testfiles`  | prove which tests `zerg test` runs, what it says of each, and that it leaves nothing     |
| `make files`      | prove that `io` reads and writes whole files, and that no `str` is not UTF-8             |
| `make print`      | prove that `print` writes a value and a list of each type, and loses no text             |
| `make fmt`        | prove that `zerg fmt` writes [the style](format.md), and changes no behaviour            |
| `make desugar`    | prove that `zerg desugar` leaves [no sugar](desugar.md), and changes no behaviour        |
| `make vim`        | prove that Vim and Neovim run `zerg fmt` on save, and lose nothing                       |
| `make examples`   | run every program in `examples/`, and compare what it prints with its `.out`             |
| `make explain`    | prove what [`zerg lint`](lint.md) says, and that each code has two example programs      |
| `make why`        | prove that `make build` says why when a mistake keeps `zerg1` from ending                |
| `make gate`       | prove which pull requests the `design-gate` check stops, with a stand-in for `gh`        |
| `make limits`     | prove that [a time limit](#the-time-limits) stops only what is too slow or hangs         |
| `make contract`   | prove that generated C and the runtime keep the [C contract](c-contract.md)              |
| `make programs`   | run the tests written in Zerg, built with the flags of the C contract                    |
| `make single`     | prove that the one C file of `zerg build -c` builds and does what a build does           |

`make lint` runs [`zerg lint`](lint.md) on Zerg's own sources with `scripts/lint.sh`: on the compiler and on each
program in `examples/`. It shows every warning of every program, and only then fails.

`make fmt` also builds the programs of the repository with `\r\n` in place of each `\n`, and proves that `zerg` says the
same and writes the same C. It makes these files itself, since git may change the line ends of a file.

`make desugar` has a program for each sugar in `scripts/desugar`, and what it becomes in `scripts/desugar/plain`. It
fails for a sugar of [the language](language.md#the-sugar) that has no such program or no rule. It also runs the
examples, the compiler and every test of `testdata/run` without their sugar.

The tests in `testdata` are a private submodule, so GitHub CI runs only `make grammar`, and with GCC and Clang on Linux
`make build selfhost anywhere failures objects cache primitives items run testfiles files print fmt desugar vim examples`
and `make explain gate limits contract single`, and then `scripts/lint.sh`. The CI of `zerg-testdata` runs the tests
with the same compilers once a week, also on macOS. `scripts/with-cc.sh gcc make programs` runs a command with one C
compiler as `cc`.

The `design-gate` check fails when a pull request changes, moves or deletes one of these files:

- the language: `GRAMMAR`, `docs/language.md`, `docs/language.zh-TW.md` and everything in `editors/vim/`
- the check itself: `.github/workflows/design-gate.yml` and `scripts/design-gate.sh`

A person reads the change and adds the label `design-approved`, and the check passes. A new commit takes the label away
again. The check also fails, with or without the label, when it cannot read every file that the pull request changes.

## The time limits

These commands of `make test` have two limits, and fail when they go over one of them:

| Command                                          | CPU time   | Real time   |
| ------------------------------------------------ | ---------- | ----------- |
| a compiler or a program that `bin/testdata` runs | 30 seconds | 300 seconds |
| `zerg1`, when `make build` builds `zerg` with it | 60 seconds | 300 seconds |

- The CPU time is the user time and the system time. It finds what is too slow, also on a busy machine, which changes
  it much less than the real time. `bin/testdata` adds the time of the processes that the command starts, such as `cc`;
  in `make build` each process has the limit for itself.
- The real time is generous. It only stops a command that hangs and uses no CPU time.

`bin/testdata` then says `<name> takes longer than <limit>`, and `make build` runs `scripts/why.sh`.

## The tests

`bin/testdata <zerg> <testdata>` builds and runs every test in `run`, `run-fail` and `compile-fail` of the tests. After
the two folders it takes the kinds or the tests to run, such as `run`, `run/a.zg` or `run/two_files`.

- A test is a file `<kind>/<name>.zg`, or a folder `<kind>/<name>/` for a program of several files. Only the `main.zg`
  of a folder is built; no other `.zg` in it is a test. `<kind>/<name>.err` is beside either one, with what the program
  says on stderr, and `<kind>/<name>.out` with what it prints; without the file it prints nothing.
- In `compile-fail`, the `.err` of a file starts with the line. That of a folder starts with the path of the wrong file
  from the folder on, such as `a/b.zg:3:5: reason`. [The line of the source](errors.md#the-line-of-the-source) comes
  after it.
- `bin/testdata` works out that line and its mark from the source, for every refusal of a test and of a cut. A refusal
  without them, or without [a code](errors.md#the-codes) at the end of its first line, fails, whatever its `.err` says.
- What would never run, or could be read in two ways, fails, such as a folder without a `main.zg`, a `.err` without a
  test, or a file and a folder with the same name.

## The cuts

`bin/testdata -cuts <zerg> <testdata>` cuts every `run/*.zg`, compiles each cut, and compares the answer with the one
in `cuts/<name>.txt` of the tests. A test that is a folder is not cut.

- A boundary is an offset where a token starts or ends, and every offset inside a string or a character; 0 and the end
  of the file are boundaries. A NEWLINE is its one `\n`; the NEWLINE and the EOF added at the end have no bytes.
- A cut is the source up to a boundary, or the source with the bytes of one token removed.
- An answer is `ok`, or the place and the reason of the refusal. Anything else, such as C that `cc` refuses, fails. The
  line of the source is checked, and is not in the record.

A record has one line for each cut: how the cut is made, and the answer. After a change of a `run/*.zg`, or of a
message, `make record` writes the records again; read their diff as you read the change of a test.

`make testdata` runs the tests and the cuts with the `zerg` built under the sanitizers of `scripts/testdata/strict`. Both
are skipped when the `testdata` submodule is not checked out. Only `make primitives` asks `zerg0` for an
answer: it only has to compile `zerg.zg`.

## zerg1 and zerg do the same

`bin/testdata -same <zerg1> <zerg> <folder>...` builds every `.zg` below the folders with both compilers; a file may
stand in for a folder. Both give the same exit code and output, hand `cc` the same C, and build programs that do the
same. The C is taken on its way: a `cc` that comes first in `PATH` keeps its standard input, and calls the real one. Of
a test that is a folder, only the `main.zg` is built.

`make same` runs it on the tests and on `src/compiler/zerg.zg`. A difference means that the C of `zerg0` and the C of
`zerg` do not do the same with one source.

## The examples

[`examples/`](../examples/README.md) holds small programs, from easy to more complex. Each one teaches one or two
things, and its `README.md` gives the order.

- `examples/<name>.zg` is one program, and starts with its SPDX line. `examples/<name>.out` beside it is exactly what
  it prints, with no SPDX line.
- An example exits with 0, prints nothing on stderr, reads no input and takes no argument.

`scripts/examples.sh` runs from the root of the repository after `make build`, as `scripts/print.sh` does. It builds
each `examples/*.zg` with `bin/zerg`, runs it, and compares what it prints with its `.out`. An example fails when it
writes on stderr or exits with other than 0. A `.zg` without a `.out`, or a `.out` without a `.zg`, fails. At the first
failure it prints `FAIL  <name>: <why>` and exits with 1. `make examples` runs it, in `make test` and in GitHub CI with
both compilers. The examples have no cuts, are not run by `-same`, and are not built with the sanitizers.

## The one C file

`make single` runs `scripts/single.sh`, which holds [`zerg build -c`](architecture.md#zerg-build--c) to its rules, builds
every example from its one C file, and has a `zerg` built that way compile itself. It then runs the tests with
`scripts/testdata/single`, a compiler that goes through that file, so each test has to give the output and the exit code
of a normal build.

## The editors

`scripts/vim.sh` installs `zerg` and `editors/vim` with `scripts/install.sh` into a temporary home, and runs the checks
of `scripts/vim/save.vim` in Vim and in Neovim, without a screen. An editor that is not installed is skipped, and the
script says so. The CI installs both.

## The time of a build

`make bench` measures how long `zerg` takes to build, as the user time in seconds: a busy machine changes it less than
the real time. It is no check, since the time changes from one machine to the next: `make test` and CI never run it.

```text
make bench
make bench BENCH_ZERG=<zerg> BENCH_SOURCE=<folder>
```

| Line        | What it measures                                                                          |
| ----------- | ----------------------------------------------------------------------------------------- |
| `itself`    | `zerg` builds `src/compiler/zerg.zg` of the folder, `cc` included                         |
| `1000`      | `zerg` builds a program of 1000 functions, without `cc`: a `cc` first in `PATH` stands in |
| `2000`      | the same with 2000 functions                                                              |
| `2000/1000` | the time of `2000` divided by the time of `1000`                                          |

Each function of the program declares a variable and calls the function before it. Without `BENCH_ZERG`, `make bench`
builds `bin/zerg` first and measures it. `BENCH_SOURCE` is the repository that `BENCH_ZERG` is built from, and this one
without it. When a build fails, `make bench` prints `FAIL  <line>: <why>` instead of its time, and exits with 1.
