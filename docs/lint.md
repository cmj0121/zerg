---
SPDX-License-Identifier: CC-BY-SA-4.0
SPDX-FileCopyrightText: 2026 cmj
---

# The warnings

English | [繁體中文](lint.zh-TW.md)

`zerg lint` warns about code that is right for `zerg build` but easy to read in a wrong way, or longer than it has to
be. `zerg build` shows no warning.

```sh
zerg lint main.zg
```

It reads `main.zg` and every file that it imports with `pkg:`, but warns about nothing in the standard library.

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
   warning.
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

| Code   | Rule                                      | Message                           |
| ------ | ----------------------------------------- | --------------------------------- |
| `L301` | a `/` has no integer on both of its sides | `/ of two integers gives a float` |

### L301

`/` always gives a `float`, also for two integers, where many languages round. So the code says which one it means:

| Write                 | What it gives                                         |
| --------------------- | ----------------------------------------------------- |
| `a // b`              | an integer, [rounded down](language.md#the-operators) |
| `float(a) / float(b)` | the `float` that `a / b` gives                        |

There is one warning for each `/` between two integers of any type, also between two numbers, as in `1 / 2`. A `/` with
a `float` on one side has a `float` on the other too, and gives no warning.
