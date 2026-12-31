---
SPDX-License-Identifier: CC-BY-SA-4.0
SPDX-FileCopyrightText: 2026 cmj
---

# The warnings

English | [繁體中文](lint.zh-TW.md)

`zerg lint` warns about code that is right for `zerg build` but easy to read in a wrong way, or longer than it has to
be. `zerg build` shows no warning, unless it gets [`--lint`](#zerg-build---lint).

```sh
zerg lint main.zg
```

It reads `main.zg` and every file that it imports with `pkg:`, but warns about nothing in the standard library. It reads
[the tests](language.md#the-tests-of-a-module) beside each of them too, only to find [what they call](#l202).

```text
demo.zg:4:15: / of two integers gives a float [L301]
  |
4 |     avg := total / count
  |                  ^
  why: total and count are int, and / always gives a float
  help: write total // count for an int, or float(total) / float(count) for a float
1 warning in 1 file: L301 1
```

## What zerg lint does

1. It checks the whole program first. An error is shown as `zerg build` shows it, with the same exit code and no
   warning. Then it checks each `_test.zg` beside a file, and shows an error in one as `zerg test` does.
2. It finds every warning of every file, and never stops at the first one. A file comes after all that it imports, and
   the warnings of a file are in the order of the source.
3. It writes them to stderr, each in the form of [a refusal](errors.md#the-contract-of-every-refusal). The last line is
   the summary: how many warnings in how many files, and how many of each code, as
   `3 warnings in 2 files: L201 2, L301 1`.

| Exit code | Meaning                                                                |
| --------- | ---------------------------------------------------------------------- |
| 0         | no warning, and no output                                              |
| 1         | at least one warning, or a refusal                                     |
| 2 and 3   | as [those of `zerg build`](architecture.md#the-call-to-the-c-compiler) |

Nothing turns a warning off: there is no file of settings, no option and no comment for it. Write the code in the way
that the `help` tells.

## zerg build --lint

`zerg build --lint main.zg -o main` builds the program only when `zerg lint main.zg` has nothing to say:

| The program    | What `zerg build --lint` does                                                      |
| -------------- | ---------------------------------------------------------------------------------- |
| has no warning | it builds the same program as without `--lint`, and exits 0                        |
| has a warning  | it says what `zerg lint` says, exits 1, builds nothing and leaves `main` as it was |
| has an error   | it shows the error as without `--lint`, with the same exit code and no warning     |

- It reads the tests beside each file as `zerg lint` does, and refuses an error in one. `zerg build` alone never does.
- It looks for the warnings also when [the cache](architecture.md#the-cache) has the whole program.
- `--lint` comes before `--no-cache`. `zerg build -c`, `zerg run` and `zerg test` do not take it.

## The codes

A code is `L` and three digits. The first digit means what it does in [a code of a refusal](errors.md#the-codes):

| Codes  | What they are about                           |
| ------ | --------------------------------------------- |
| `L1xx` | a shorter standard form, such as a sugar      |
| `L2xx` | a declaration that is not needed or not exact |
| `L3xx` | an operation whose type is easy to mistake    |
| `L4xx` | the branches and the flow                     |

- Each rule has one code. The text of its message may change, and the code stays.
- A code is never used for another rule. A rule that is gone keeps its line in the table below, as `retired`.
- No warning is worse than another: any of them makes `zerg lint` exit with 1.
- `zerg explain L301` prints the rule, a program that breaks it and one that keeps it. `make explain` proves that
  `zerg lint` warns about the first with that code, and says nothing about the second.
- Of a code without a rule, `zerg explain` says `no warning has the code <code>; the codes are in docs/lint.md`, and
  exits 1.

| Code   | Rule                                        | Message                                          |
| ------ | ------------------------------------------- | ------------------------------------------------ |
| `L201` | something reads each variable               | `<name> is never read`                           |
| `L202` | something calls each function without `pub` | `<name> is never called`                         |
| `L203` | something changes each `mut` variable       | `<name> never changes`                           |
| `L301` | a `/` has no integer on both of its sides   | `/ of two integers gives a float`                |
| `L401` | a chain that compares one name is a `match` | `each condition compares <name> with a constant` |
| `L402` | a `match` has a case with a value           | `no case of this match has a value`              |

### L201

A variable that nothing reads is code that does nothing, or a wrong name. The warning is about the name in its
declaration:

```text
demo.zg:2:5: count is never read [L201]
  |
2 |     count := load()
  |     ^^^^^
  why: nothing reads count after line 2 declares it
  help: write _ := load() to run load and drop its result
```

| The variable                        | Write                                                |
| ----------------------------------- | ---------------------------------------------------- |
| its value calls a function          | [`_ := f()`](language.md#a-value-that-is-not-needed) |
| its value calls none                | nothing: remove the declaration                      |
| a `match` takes it out of an `enum` | `_` in its place, as in `Shape.Rect(w, _)`           |

Remove each change of the variable too. One that calls a function, such as `x = f()`, `p.x = f()`, `xs[0] = f()` or
`xs.append(f())`, becomes `_ := f()`. The help names it, as in
`also remove each change of p, but write _ := f() on line 7`.

| Code                                                                      | Reads `x` or `xs`            |
| ------------------------------------------------------------------------- | ---------------------------- |
| `x` in an expression, a condition, an `f"{x}"`, an `assert` or a `return` | yes                          |
| `f(x)`, an argument of a function                                         | yes                          |
| `x = x + 1`                                                               | yes, on the right of the `=` |
| `x = 1`, `x.y = 1` or `xs[0] = 1`                                         | no                           |
| `xs.append(1)` as a statement                                             | no                           |

- Each variable counts alone, also when it [shadows](language.md#shadowing) one with the same name.
- A parameter gives no warning, and neither does the `x` of a `for x in xs`, also in a list: a `for` always names it.

### L202

A function without `pub` that nothing calls is code that never runs. The warning is about its name:

```text
demo.zg:5:4: old_total is never called [L202]
  |
5 | fn old_total(n: int) -> int {
  |    ^^^^^^^^^
  why: old_total has no pub, and nothing in demo.zg or demo_test.zg calls it
  help: delete old_total
```

Delete the whole function.

| The function                                                      | Warning                        |
| ----------------------------------------------------------------- | ------------------------------ |
| another function of its file calls it, also above its declaration | no                             |
| only the `_test.zg` beside its file calls it                      | no                             |
| only the function itself calls it                                 | yes                            |
| nothing calls it                                                  | yes                            |
| it is `pub`                                                       | no: another program may use it |
| it is `main`                                                      | no                             |

- A `_test.zg` only tells what is called, and gives no warning of its own.
- A function that only an unused one calls gives a warning once that one is deleted.

### L203

A `mut` says that a variable changes, so one that never changes has none. The warning is about the name in its
declaration:

```text
demo.zg:2:9: limit never changes [L203]
  |
2 |     mut limit := 10
  |         ^^^^^
  why: limit is declared with mut, and nothing changes it after line 2
  help: write limit := 10
```

Remove the `mut` and nothing else: `mut x: int = 1` becomes `x: int = 1`.

| Code                                                                  | Changes the variable         |
| --------------------------------------------------------------------- | ---------------------------- |
| `x = 1`                                                               | yes                          |
| `p.x = 1`, `xs[0] = 1` or `line.from.x = 1`                           | yes, `p`, `xs` and `line`    |
| `xs.append(1)`, also `insert`, `pop` and `remove`, or `c.items.pop()` | yes, `xs` and `c`            |
| `add_one(x)` or `add_one(p.x)`, for a `&mut` parameter                | yes, whatever `add_one` does |
| `f(x)`, for any other parameter                                       | no, the function gets a copy |
| `y := x`, and then a change of `y`                                    | no                           |

- One change is enough, in any block and also where it never runs.
- A variable that nothing reads has [an `L201`](#l201) alone.
- [A `&mut` parameter](language.md#a-mut-parameter) gives no warning itself.

### L301

`/` always gives a `float`, also for two integers, where many languages round. So the code says which one it means:

| Write                 | What it gives                                         |
| --------------------- | ----------------------------------------------------- |
| `a // b`              | an integer, [rounded down](language.md#the-operators) |
| `float(a) / float(b)` | the `float` that `a / b` gives                        |

There is one warning for each `/` between two integers of any type, also between two numbers, as in `1 / 2`. A `/` with
a `float` on one side has a `float` on the other too, and gives no warning.

### L401

An `if` with an `elif` whose conditions only compare one name with constants is a `match`. The warning is about the
`if`, and its `help` is the whole [`match`](language.md#match):

```text
demo.zg:3:5: each condition compares kind with a constant [L401]
  |
3 |     if kind == "add" {
  |     ^^
  why: match tells apart the cases of one value, and this chain only does that
  help: write it as
    match kind {
        "add" => print a + b
        "sub" => print a - b
        _ => print "unknown"
    }
```

| The chain                                                                          | Warning                       |
| ---------------------------------------------------------------------------------- | ----------------------------- |
| each condition is `n ==` a constant                                                | yes                           |
| a condition joins some with `or`, as in `n == 1 or n == 2`                         | yes, with `1 \| 2 =>`         |
| a condition is any other one, or is about another name                             | no                            |
| `n` has a type that no `match` takes: a `float`, an `object`, a `struct` or a list | no                            |
| `n` is an `enum`, as in `e == Shape.A`                                             | no                            |
| a constant is there twice, also written in another way, as `10` and `0xA`          | no: it is `E408` in a `match` |

- One `if` alone, also with an `else`, gives no warning.
- An `else` becomes `_`. Without an `else` there is no `_`.
- Every comment stays. One inside a condition goes above its case.
- A chain with both `true` and `false`, no `else`, and a `return`, a `break` or a `continue` at the end of each path
  gives no warning: as a `match` it covers every value, so what follows it would be an error, `E406`.

### L402

A `match` whose cases are all `_ if`, perhaps with a last `_`, is an `if`. The warning is about the `match`, and its
`help` is the whole [`if`](language.md#elif):

```text
demo.zg:3:5: no case of this match has a value [L402]
  |
3 |     match n {
  |     ^^^^^
  why: each case has only a condition, and if and elif are for conditions
  help: write it as
    if n < 0 {
        print "below"
    } elif n < 10 {
        print "small"
    } else {
        print "large"
    }
```

| The `match`                                                           | Warning                                   |
| --------------------------------------------------------------------- | ----------------------------------------- |
| each case is a `_ if`, also with a last `_`                           | yes                                       |
| its conditions are those of [an `L401`](#l401), as in `_ if n == 1`   | yes, with a `match` that has these values |
| its value calls a function or may stop the program, as `f()`, `xs[i]` | yes, with `_ := f()` above the `if`       |
| it has only a `_`                                                     | no                                        |
| a case has a value                                                    | no                                        |
| its value is an `enum`                                                | no                                        |

- A last `_` becomes the `else`. Without one there is no `else`.
- Every comment stays. One above a case goes into its block, and one above the first case goes above the `if`.
- When the `match` is the only statement of a case, and a `_ := f()` or a comment goes above the `if`, the `help` has a
  block around them.
- A variable that only the value of the `match` read has [an `L201`](#l201) once the value is gone.
- Each `elif` is [one level](errors.md#the-parser) deeper. A `match` whose `if` would have more than 100 levels gives no
  warning.
