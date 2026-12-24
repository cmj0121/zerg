---
SPDX-License-Identifier: CC-BY-SA-4.0
SPDX-FileCopyrightText: 2026 cmj
---

# The language

English | [繁體中文](language.zh-TW.md)

What a program of Zerg means. The syntax is in [`GRAMMAR`](../GRAMMAR), and what the compiler refuses is in
[errors.md](errors.md).

## The runtime

`src/runtime` holds `str`, the checked integer types, `float`, their conversions and the builtins. It is compiled into
every binary.

- `int` is a signed 64-bit number. `uint` has 64 bits, `byte` 8 and `rune` 32, all three without a sign. A result or a
  conversion that its type cannot hold raises a runtime exception, such as `int overflow` or `byte overflow`.
- `a % b` is never negative, and `a // b` is the quotient that goes with it: `a` is `(a // b) * b + a % b`. So `-7 // 2`
  is `-4`, and `7 // -2` is `-3`. A `b` of 0 raises `division by zero`. The smallest `int` `// -1` is an overflow, and
  `% -1` is always 0.
- The bits of an `int` are its two's complement. `a << n` loses the bits that it moves out, and never overflows.
  `a >> n` keeps the sign of an `int`, so it rounds down as `//` does, and moves in a 0 for the other types. Both raise
  `shift count out of range` when `n` is below 0, or not below the number of bits of the type of `a`.
- `a ** b` raises `negative exponent` when `b` is below 0, and `0 ** 0` is 1.
- `float` is the binary64 of IEEE-754, a `double` of C, and its arithmetic never raises: `1.0 / 0` is an infinity and
  `0.0 / 0` a NaN. `a / b` of two integers is `float(a) / float(b)`, so `7 / 0` is an infinity too. `float(n)` is the
  nearest `float`.
- `a // b` of two `float` is `a / b`, rounded in the direction of `//` of two integers: down when `b` is above 0, and up
  when it is below. So `-3.7 // 1` is `-4`, and `1.0 // 0.1` is 10, since `1.0 / 0.1` is. A `b` of 0 raises
  `division by zero`, a NaN `NaN is not an int`, and what an `int` cannot hold `int overflow`.
- `x ** n` of a `float` multiplies, and never calls `pow` of C, whose last digits differ between systems. Below 0, it is
  `1 / x ** -n`.
- `str(x)` of a `float` is a FLOAT, after a `-` below 0, with the fewest digits that are read as `x` again: `3.0`,
  `0.1`, `-0.0`. From `1e16` on and below `0.0001` it has an exponent, as `1.5e-7`. The others are `Inf`, `-Inf` and
  `NaN`. The runtime finds the digits with integers alone, so they are the same on every system.
- `str(x)` of an integer is `x` in decimal, but for a `rune` it is the character in UTF-8. A `rune` may hold a number
  that is no character, a surrogate or one above 0x10FFFF, and only `str(x)` raises `invalid rune`.
- `str(x)` of a `bool` is `true` or `false`, and that of a `str` is `x`.
- `str` is a run of bytes that never changes, with a count of its owners. A literal is never released.
- One rule covers ownership: each step that gives a `str` owns it, and the step that uses it takes it over. A variable
  releases its `str` when it gets another value, when its block ends, and before a `return`.
- A runtime exception says why on stderr and exits 2. A program cannot handle it yet.

The builtins are what the source of `zerg` needs and Zerg cannot express:

| Builtin                                        | What it does                                                       |
| ---------------------------------------------- | ------------------------------------------------------------------ |
| `arg(i: int) -> str`                           | an argument of the program, from 0; empty when there are fewer     |
| `program_folder() -> str`                      | the folder of the program, with its `/`; empty when not found      |
| `file_exists(folder: str, path: str) -> bool`  | a file below `folder`, by its exact case; `folder` may be empty    |
| `len(s: str) -> int`                           | the number of bytes                                                |
| `byte_at(s: str, i: int) -> int`               | one byte                                                           |
| `slice(s: str, from: int, to: int) -> str`     | the bytes from `from` up to, but not including, `to`               |
| `cc(code: str, runtime: str, out: str) -> int` | compiles C: the code of `cc`, 127 with no `cc`, -1 with no runtime |
| `fail(why: str)`                               | says why on stderr and exits 1                                     |
| `internal_error(why: str)`                     | says `internal error:` and why on stderr, and exits 3              |

## A folder with a mod.zg

A `mod.zg` makes its folder one module, and decides what the folder makes public:

```zerg
# parser/mod.zg
pub import "pkg:parser/expr"

pub fn parse(src: str) -> int {
    return expr.read(src)
}

# main.zg
import "pkg:parser"

fn main() {
    a := parser.parse("1 + 2")
    b := parser.expr.read("1 + 2")
}
```

- The path of the module is that of the folder, `parser`, and this is the only way to write it. No path ends in `mod`.
- The folder is closed: a file outside it imports only the folder itself. A file is inside when it is anywhere below the
  folder, and `mod.zg` is too. A file inside imports the others as in any folder, and also `pkg:parser` when that makes
  no cycle.
- A folder in it may have a `mod.zg` of its own, and is then closed to the rest of `parser`. The message names the
  outermost folder that is closed to the file, since that is what the file can import.
- The folder of the main file is the package, and every file is inside it. So a `mod.zg` there closes nothing, and no
  file can import it. It may be the main file, and then has `pub import` too.
- `pub import` gives `mod.zg` the module, as `import` does, and also makes it public under its own name. It takes no
  `as`, so the name in `parser.expr` always tells which module it is. It may name every module that `mod.zg` can import,
  also one outside the folder, or a folder inside with a `mod.zg`: then `parser.deep.leaf.f()` works.
- The module and the definitions of `mod.zg` share their names, so `pub import "pkg:parser/expr"` and `fn expr` are an
  error, as they are in any file.
- What `parser.expr` has is what `expr.zg` makes `pub`, functions and constants.
- A folder without a `mod.zg` is only a part of a path.

## Shadowing

A name in scope may be declared again when it never changes. The new variable shadows the old one:

| The name in scope                           | May be shadowed                                           |
| ------------------------------------------- | --------------------------------------------------------- |
| a variable without `mut`, or a parameter    | yes, in the same block and in a block inside              |
| a `mut` variable                            | no, not in a block inside either                          |
| a constant, a function, a module, a builtin | no, wherever the file defines it, also after the variable |

```zerg
fn show(n: int) -> str {
    n := n + 1          # the n on the right is the parameter
    if n > 9 {
        n := "many"     # another type, up to the end of this block
        return n
    }
    return str(n)       # the int again
}
```

- The new variable may have another type, and may be `mut`, as in `mut x := x`. From there on `x` is a `mut` variable,
  so one more `x := ...` in its scope is an error.
- A block may use the variable around it first and shadow it later. Each turn of a loop starts with the one around the
  loop again.
- A `mut` variable is protected because `i := i + 1` in a loop is most likely `i = i + 1`: the loop would never end. The
  message says so: `i is already a mut variable; write i = ... to change it`. When its scope ends, its name is free.
- Two parameters of one function never have the same name.
- The old variable stays alive until its own block ends, and so does its `str`.

## print

`print x` is a statement. It writes the text of `x` and a line end to stdout:

```zerg
fn main() {
    print "Hello, Zerg!"
    print 7 / 2             # 3.5
    print ""                # an empty line
}
```

- The text is that of `str(x)`, so it is the value alone, without its type.
- It takes one value of any type. That type is `object`, which every type is. So far only `print` has it: `object` is a
  keyword that no rule of `GRAMMAR` uses, so a program cannot write it.
- The text is written before the next statement runs, so nothing is lost, however the program ends. A write that fails
  raises, as in `stdout: No space left on device`.
- `TYPES` in `scope.zg` has every type. `make print` prints a value of each, and fails for a type that it has no value
  of.

## The sugar

Sugar is a shorter way to write what Zerg can already say:

| Sugar           | The same as         |
| --------------- | ------------------- |
| `return x if c` | `if c { return x }` |
| `match`         | one `if` in another |
| `f"a {x}"`      | `"a " + str(x)`     |

### return x if c

- `return x if c` runs `c` first, and `x` only when `c` is true. The function goes on when it is false, so this never
  ends a path.
- The `if` belongs to the `return`, and is no part of an expression: after any other statement, as in `x := a if c`, it
  is a syntax error. It has no `else`.
- Errors come in the order of the source, so one in `x` comes before one in `c`.

### match

`match` tells apart the cases of one value, each on a line of its own:

```zerg
match c {                               # v := c, and then:
    TAB => return "tab"                 # if v == TAB { return "tab" } else {
    10 | 13 => return "line"            # if v == 10 or v == 13 { return "line" } else {
    _ if c < 32 => return "control"     # if c < 32 { return "control" } else {
    _ => {                              # n = n + 1
        n = n + 1                       # return "other"
        return "other"                  # } } }
    }
}
```

- The value is worked out once. The first case that fits runs, and no other one. A case that does not fit because of
  its `if` leaves the value to the next case.
- A case is one or more values with a `|` between them, or `_` for every value. After the `=>` is one statement or a
  block, and a variable declared there ends with the case.
- The value has any type but `float`, and every value of a case has that type. A case holds an integer, perhaps after a
  `-`, a string, a rune, a byte, `true`, `false`, or the name of a constant, as `TAB` or `lexer.TAB`. A name never
  declares a variable.
- A value that no case fits does nothing, as in an `if` without an `else`. It is no error.
- A value has only one case without an `if`, also when it is written in two ways, as `10` and `0xA`. Nothing comes after
  a `_` without an `if`. Both are errors, since such a case never runs. A case with an `if` takes no value away from
  those after it.
- The cases cover every value when one of them is a `_` without an `if`, or when `true` and `false` each have a case
  without one. Only then can a `match` end every path.
- It checks its value, and then each case in the order of the source: that it can be reached, its values from left to
  right, its condition, and its statements.
- `match` and `_` are keywords, so neither is a name.

### f"{x}"

An f-string is text that looks like its result, with the values in it:

| f-string               | The same as                 |
| ---------------------- | --------------------------- |
| `f"{word} is not mut"` | `str(word) + " is not mut"` |
| `f"line {n + 1}"`      | `"line " + str(n + 1)`      |
| `f"{{{n}}}"`           | `"{" + str(n) + "}"`        |

- In each `{}` is one expression, of any type, and it becomes the text that `str(x)` gives. The values are worked out
  from left to right, each one once.
- `{{` is the character `{`, and `}}` is `}`. The other escapes are those of a string. In a string without the `f`,
  braces are characters like any other.
- No string, no other f-string and no comment is inside a `{}`: give the text a name first. A rune or a byte is allowed,
  also `'}'` and `'"'`. So the end of the token is found without reading an expression.
- The `f` is right before the `"`. A variable may still be named `f`.
- A constant may be an f-string, of what a constant can hold.
- An `import` and a case of a `match` take a string, and no f-string.

An error in the expression is where the expression has it. These are about the braces:

| Message                                                 | At      | When                                         |
| ------------------------------------------------------- | ------- | -------------------------------------------- |
| `this '{' has no '}'; ...`                              | the `{` | the end of the line or a `{` before its `}`  |
| `this '}' has no '{'; ...`                              | the `}` | a single `}` in the text                     |
| `a string cannot be inside {...}; give it a name first` | the `"` | a `"` in a `{}`, and a `}` later on the line |
| `a comment cannot be inside {...}`                      | the `#` | a `#` in a `{}`, and a `}` later on the line |
| `this {} is empty; ...`                                 | the `{` | nothing, or only spaces, in a `{}`           |

The parser finds the last one, and the lexer the others. Without a `}` later on the line, a `"` or a `#` in a `{}` means
that the `{` has no `}`.

### A new sugar

A new sugar is added only when all of these hold, and the change that adds it puts it in the table:

1. It is the same as one longer form that Zerg already has.
2. It does exactly what that form does: the same parts run, in the same order.
3. Real programs write the longer form again and again.

## The standard library

`src/std` holds the standard library, written in Zerg. `import "io"` reads `src/std/io.zg`, and compiles it into the
program as any other module:

| Module | Function                        | What it does                                                 |
| ------ | ------------------------------- | ------------------------------------------------------------ |
| `io`   | `read_file(path: str) -> str`   | the whole file; a runtime exception when it cannot be read   |
| `io`   | `write_file(path: str, s: str)` | makes `s` the whole file; a runtime exception when it cannot |

```zerg
import "io"

fn size(path: str) -> int {
    return len(io.read_file(path))
}
```

- `make install` puts the library in `lib/zerg/std`. `zerg` looks for it as it looks for
  [the runtime](architecture.md#the-call-to-the-c-compiler): in `../lib/zerg/std` and then in `../src/std`, both from
  its own folder, and never in the current one. Without a library, a program that imports none of it still compiles; any
  other is refused with `no standard library: ...`.
- Its files may call functions of the runtime that no other file can: those of `RUNTIME` in `scope.zg`, such as
  `zg_read_file`, under their names in C. In a program, `zg_read_file` is a name like any other, and is not declared.
- A new function of this kind goes into `zerg.c`, `zerg.h`, `RUNTIME` and the names that `scripts/contract` knows, and
  into the builtins of `zerg0` when it is in a module that `zerg.zg` imports, such as `io`.
- `zerg0` reads the library from `src/std`, since `zerg.zg` uses it too.

`io.write_file` changes the whole file or nothing:

- It writes to a new folder `.zerg-XXXXXX` beside the file, which only the user can open, and then renames what it wrote
  over the file. So another program sees the old file or the new one, never a part. When a step fails, it removes the
  folder before it raises. Only a signal that ends the program can leave the folder behind.
- A link stays, and the file it leads to is written, also when no file is there yet.
- A file that is there keeps its owner, its group and its permissions to read, write and execute; when it cannot keep
  them, the write raises. A new file gets the permissions that the umask leaves.
- It raises for a folder or a device, such as `/dev/null`, and for a file that the user may not write. The user must
  also be able to write to the folder of the file.
- The file is a new one for the system: another hard link to the old one keeps the old bytes, and what
  else the old one had, such as an ACL, is lost.
