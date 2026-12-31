---
SPDX-License-Identifier: CC-BY-SA-4.0
SPDX-FileCopyrightText: 2026 cmj
---

# Zerg without its sugar

English | [繁體中文](desugar.zh-TW.md)

`zerg desugar` rewrites each file without [the sugar](language.md#the-sugar), so that anyone can see the code that a
sugar stands for. The program does what it did before.

```sh
zerg desugar main.zg lexer.zg
```

It changes the files in place, and no option turns a rule off.

## The rules

There is one rule for each sugar of the language, and `make desugar` fails for a sugar without one:

| Sugar            | Becomes                                                   |
| ---------------- | --------------------------------------------------------- |
| `return x if c`  | [an `if` around the `return`](#return-x-if-c)             |
| `return if c`    | [the same, without a value](#return-x-if-c)               |
| `match`          | [each case an `if` in the `else` of the last one](#match) |
| `elif b {}`      | [an `if` in an `else`](#elif)                             |
| `f"a {x}"`       | [its texts and the `str` of its values, with a `+`](#fx)  |
| `for i in a..b`  | [a `for` that counts](#for-i-in-ab)                       |
| `a..b` in a case | [two comparisons](#match)                                 |

A [`match` on an `enum`](language.md#match-on-an-enum) is no sugar, so it stays, and only what is in its cases changes.

### return x if c

`return x if c` becomes:

```zerg
if c {
    return x
}
```

A comment after the `return` goes above the `if`.

### elif

`if a {} elif b {} else {}` becomes:

```zerg
if a {
} else {
    if b {
    } else {
    }
}
```

### match

```zerg
match next() {
    TAB => return "tab"
    10 | 13 => return "line"
    0..32 if strict => return "control"
    _ => return "other"
}
```

becomes:

```zerg
value := next()
if value == TAB {
    return "tab"
} else {
    if value == 10 or value == 13 {
        return "line"
    } else {
        if value >= 0 and value < 32 and strict {
            return "control"
        } else {
            return "other"
        }
    }
}
```

- The value is worked out once, in a new variable. When it is only a name, and no `if` of a case calls a function,
  the conditions have the name itself, since nothing changes it between two cases.
- When no case compares the value, it is dropped, as in `_ := next()`.
- A last `_` is an `else`. So is the last case of a `bool` that names both values, since such a `match` may end every
  path.
- A `match` with only a `_` becomes the statements of that case. They go into an `if true {}` when they declare a
  variable and the `match` is not the last statement of its block.
- A comment above a case, or after the `}` of its block, goes above its `if`.

### f"{x}"

| f-string               | Becomes                     |
| ---------------------- | --------------------------- |
| `f"line {n + 1}"`      | `"line " + str(n + 1)`      |
| `f"{{{n}}}"`           | `"{" + str(n) + "}"`        |
| `f"{n}"`               | `str(n)`                    |
| `s + f"{n}!"`          | `s + (str(n) + "!")`        |
| `f"{n}!" + s == other` | `str(n) + "!" + s == other` |

It gets a `( )` where the operator beside it would else take only a part of it.

### for i in a..b

`for i in a..b { f(i) }` becomes:

```zerg
bounds := [a, b]
mut next := bounds[0]
for next < bounds[1] {
    i := next
    next = next + 1
    f(i)
}
```

`for i in 0..=9 { f(i) }` becomes:

```zerg
mut next := 0
mut more := next <= 9
for more {
    i := next
    more = next < 9
    if more {
        next = next + 1
    }
    f(i)
}
```

- `a` and `b` run once, in this order. The list gives both the same type, as the range does. Two numbers, two runes or
  two bytes that are written out need no list.
- The next number is worked out before the statements of the loop, so a `continue` does not skip it. With a `..=`, it is
  only worked out when there is one, so nothing overflows.

## The new names

A new variable is named `value`, `bounds`, `next` or `more`, and `value2`, `value3` and so on after that. It never has a
name that the file already uses, nor one of the file of tests beside it, or of the module beside a file of tests.

## What zerg desugar does

1. It reads every file and checks its syntax. A file that breaks it is refused as [`zerg fmt`](format.md) refuses it,
   and no file changes. Nothing else is checked, so only a program that `zerg` builds is sure to keep its meaning.
2. It writes each file in [the style](format.md) of `zerg fmt`, with every comment. A second run changes nothing, and
   neither does `zerg fmt`.
3. It writes a file only when its text changes, as a whole or not at all, as `io.write_file` does.

Each case of a `match` and each `elif` is one level deeper than the one before it, and a program has at most
[100 levels](errors.md#the-parser). A file that would have more is refused with an `E114` at the place in the file, and
no file changes.

The exit codes are those of `zerg fmt`.
