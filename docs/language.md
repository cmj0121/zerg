---
SPDX-License-Identifier: CC-BY-SA-4.0
SPDX-FileCopyrightText: 2026 cmj
---

# The language

English | [繁體中文](language.zh-TW.md)

What a program of Zerg means. The syntax is in [`GRAMMAR`](../GRAMMAR), and what the compiler refuses is in
[errors.md](errors.md).

## The types

| Type      | What it holds                                                        |
| --------- | -------------------------------------------------------------------- |
| `int`     | a signed integer of 64 bits                                          |
| `uint`    | an integer of 64 bits, without a sign                                |
| `byte`    | an integer of 8 bits, without a sign; `b'a'` is one                  |
| `rune`    | an integer of 32 bits, without a sign, for a character; `'a'` is one |
| `float`   | the binary64 of IEEE-754                                             |
| `bool`    | `true` or `false`                                                    |
| `str`     | text in UTF-8 that never changes; see [str](#str)                    |
| `object`  | nothing: its only value is `object{}`                                |
| `list[T]` | any number of values of the type `T`; see [list](#list)              |

A program adds types of its own with [`struct`](#struct) and [`enum`](#enum). Nothing changes its type but a conversion
`T(x)`. A number takes the type of what is beside it, or of the place it is for, and is an `int` where nothing gives it
one:

```zerg
fn half(b: byte) -> float {
    n := 1              # an int
    c := b + 1          # the 1 is a byte
    x := 1.5            # a FLOAT is always a float
    return x + 7        # the 7 is a float
}
```

- An expression made only of numbers takes a type as one number does. With a `//`, a `%` or an operator on bits in it,
  it is never a `float`, so for a `float` `x` write `x + float(7 // 2)`. With a `-` with one side, it is an `int` or a
  `float`.
- A number in hex is a number like any other: `0xFFFFFFFFFFFFFFFF` is too large for an `int`, and is not `-1`.
- A `-` right before a number is part of it, so `-9223372036854775808` is the smallest `int`, also in hex, in a `const`
  and in a `match`. A `**` comes before the `-`: in `-9223372036854775808 ** 2` the number is too large for an `int`.
- A number in decimal becomes the nearest `float`.

### The operators

Both sides have the same type, but for a shift and for the `**` of a `float`:

| Operator             | Takes                                        | Gives                            |
| -------------------- | -------------------------------------------- | -------------------------------- |
| `+`                  | the integer types, `float`, `str`            | the same type                    |
| `-`, `*`             | the integer types, `float`                   | the same type                    |
| `/`                  | the integer types, `float`                   | a `float`                        |
| `//`                 | the integer types, `float`                   | the same type; `int` for `float` |
| `%`                  | the integer types                            | the same type                    |
| `**`                 | the integer types, or a `float` and an `int` | the type of its left side        |
| `-` with one side    | `int`, `float`                               | the same type                    |
| `&`, `\|`, `^`, `~`  | the integer types                            | the same type                    |
| `<<`, `>>`           | an integer, and an `int` for the count       | the type of its left side        |
| `<`, `<=`, `>`, `>=` | the integer types, `float`                   | a `bool`                         |
| `==`, `!=`           | every type                                   | a `bool`                         |
| `and`, `or`, `not`   | `bool`                                       | a `bool`                         |

- The steps of an expression run from left to right. `and` and `or` run their right side only when it is needed.
- **Integers.** A result that its type cannot hold raises, as `int overflow`. `a // b` rounds so that `a % b` is never
  negative: `-7 // 2` is `-4`, and `7 // -2` is `-3`. A `b` of 0 raises `division by zero`. A `**` with a right side
  below 0 raises `negative exponent`, and `0 ** 0` is 1.
- **Shifts.** `a << n` loses the bits that it moves out, and never overflows. `a >> n` keeps the sign of an `int`. Both
  raise `shift count out of range` when `n` is below 0, or not below the number of bits of the type.
- **Floats.** `/` never raises: `1.0 / 0` and `7 / 0` are an infinity, and `0.0 / 0` is a NaN. `/` of two integers is
  that of their `float(x)`. `x ** n` multiplies, so it is the same on every system; below 0 it is `1 / x ** -n`.
- **`//` of two `float`** is `a / b` rounded to an `int`: down when `b` is above 0, and up when it is below. So
  `-3.7 // 1` is `-4`. It raises `division by zero`, `NaN is not an int` or `int overflow`.

### The conversions

- `int`, `uint`, `byte` and `rune` take any integer, and raise when they cannot hold it. `float` takes any integer or
  `float`, and gives the nearest one.
- No integer type takes a `float`, since each way to round it is a choice: `x // 1` rounds down.
- There is no `bool(x)`: compare instead, as in `x != 0`.
- `str` takes every type:

| `str(x)` of    | Gives                                                                                             |
| -------------- | ------------------------------------------------------------------------------------------------- |
| an integer     | `x` in decimal                                                                                    |
| a `rune`       | the character in UTF-8; raises `invalid rune` for a surrogate, or above 0x10FFFF                  |
| a `float`      | the fewest digits that are read as `x` again: `3.0`, `-0.0`, `1.5e-7`, or `Inf`, `-Inf` and `NaN` |
| a `bool`       | `true` or `false`                                                                                 |
| a `str`        | `x`                                                                                               |
| a `struct`     | [its fields](#the-text-of-a-struct), as `(x: 1, y: 2)`; `()` for an `object{}`                    |
| an `enum`      | [its variant](#the-text-of-an-enum), as `Rect(2, 3)` or `Empty`                                   |
| a `list[byte]` | the text that the bytes are; raises when they are not UTF-8                                       |
| another list   | the `str(x)` of each item, as `[1, 2]`; a `str` inside is in quotes, as `["a", "b"]`              |

A `float` has an exponent from `1e16` on, and below `0.0001`. A `list[byte]` inside of another value has its numbers,
as `[[97, 98]]` or `(data: [97, 98])`, so no value raises for the bytes in it.

### A runtime exception

What raises says why on stderr, and the program exits 2. A program cannot handle it yet. An operator on numbers says it
in one line: the place, why, the code there, and the values at that time.

```text
main.zg:4:9: int overflow: a + b: 9223372036854775807 + 1
main.zg:5:9: division by zero: a // b: 7 // 0
main.zg:6:9: shift count out of range: a << n: count 64
```

- The place is the file, the line and the column where that code starts. The file is named from the folder of the main
  file, so the message is the same wherever the program is built.
- The code is as the source has it, on one line. When it is longer than 120 bytes, each side of its operator that is
  long ends with a `...`.
- The values are those of both sides, with the operator between them. A `byte` and a `rune` are numbers here, and a
  `float` is its `str(x)`. A shift shows only its count, and a `-` with one side its value, as in
  `-(-9223372036854775808)`.

## The names

A variable ends with its block, and its name may then be declared again. The value of a declaration comes before the
name it declares.

No definition, module, variable or parameter has the name of a builtin or a type, so `str(x)` is always a conversion.
A field may have one, as in `s.len` or `s.str`: it is only written after a `.`.

A keyword is never a name. `impl` and `spec` are keywords for a syntax that Zerg does not have yet, so a program cannot
write them.

### The type of a variable

`x := v` declares a variable with the type of its value. `x: T = v` declares one of the type `T`, for every type:

```zerg
fn main() {
    n: uint = 1             # the 1 is a uint
    mut total: float = 0    # the 0 is a float
    total = total + 1.5
}
```

- Nothing is converted: `v` has the type `T`, and a number in it becomes a `T`, as anywhere else.
- Everything else is as with `:=`. There is always a value, and only a `mut` variable changes.

### A value that is not needed

`_ := v` runs `v` and drops what it gives. A call whose result is not used is an error, so this is how a program says
that it does not need the result:

```zerg
fn main() {
    mut xs := [1, 2, 3]
    _ := xs.pop()           # only the change of xs matters
    _ := str(xs)            # again, and of another type
}
```

- `_` takes a value and never gives one. It is a keyword and no variable, so using it as a value is an error, and so is
  a function, a parameter or any other name `_`. A name that only starts with it, as `_x`, is one like any other.
- It has no `mut`, no type and no `=`: there is nothing to change. `v` has a value, so a call without a result is an
  error.
- The value is released at once, and not at the end of the block.

### Shadowing

A name in scope may be declared again when it never changes. The new variable shadows the old one:

| The name in scope                           | May be shadowed                                           |
| ------------------------------------------- | --------------------------------------------------------- |
| a variable without `mut`, or a parameter    | yes, in the same block and in a block inside              |
| a `mut` variable, or a `&mut` parameter     | no, not in a block inside either                          |
| any other name: a function, a `struct`, ... | no, wherever the file defines it, also after the variable |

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

- The new variable may be `mut`, as in `mut x := x`, and is then protected itself.
- Each turn of a loop starts with the variable around the loop again.
- A `mut` variable is protected because `i := i + 1` in a loop is most likely `i = i + 1`: the loop would never end.

### The constants

`const TAB := 9` defines a constant of a file, and `pub const` one that other files use as `lexer.TAB`. Its value holds
literals, operators, conversions `T(x)` and other constants, in any order in the file.

- `zerg` works it out, exactly as the program would, so an import runs nothing. What would raise in the program is an
  error of the compiler, also when nothing uses the constant.
- A constant may be a `float`: a number, a `-` before it, another constant, or `float(x)` of an integer. Nothing else is
  computed with a `float`, since `zerg` does not round as IEEE-754 does.

## The lines

A statement ends where its line ends. Only inside a `( )`, a `[ ]` or the `{ }` that creates a `struct` does it go on
over more than one line:

```zerg
fn area(
    width: int,
    height: int
) -> int {
    return width * height
}

fn main() {
    sizes := [
        area(1, 2),     # a comment

        area(3, 4)
    ]
    p := Point{
        x: 1,
        y: sizes[0]
    }
    same := (p.x == 1
        and p.y == 2)
}
```

- A line ends with `\n` or `\r\n`, and a file may have both. A `\r` anywhere else is an error.
- An empty line and a comment may be anywhere between two of these lines.
- Nothing else makes a line go on, so a long expression goes into a `( )`, as that of `same`.
- There is no `,` after the last argument, parameter, item, type or field.
- In the `{ }` of a `struct`, a line ends after the `{`, a `,` or a value. A value that is longer than its line has a
  `( )` or a `[ ]` of its own.
- The `{ }` of an [f-string](#fx) is on one line, since a string is.

## str

A `str` is always valid UTF-8, so a program can use every one as text. Bytes of any other kind are a `list[byte]`:

```zerg
import "io"

fn main() {
    text := io.read_file("a.txt")       # a str
    data := io.read_bytes("a.png")      # a list[byte], whatever the file holds
    name := str([b'a', b'b'])           # "ab"
}
```

What would give any other `str` raises at once:

| What                        | Raises                            | When                                    |
| --------------------------- | --------------------------------- | --------------------------------------- |
| `io.read_file(path)`        | `<path>: is not UTF-8`            | the file is not UTF-8                   |
| `arg(i)`                    | `an argument is not UTF-8`        | that argument is not UTF-8              |
| `slice(s, from, to)`        | `str slice inside a character`    | `from` or `to` is inside of a character |
| `str(b)` for a `list[byte]` | `list[byte] is not UTF-8`         | the bytes are not UTF-8                 |
| `program_folder()`          | `the program folder is not UTF-8` | the path of the folder is not UTF-8     |

`len`, `byte_at` and `slice` count bytes, not characters.

A string, a rune and a byte are written with these escapes, and no other one:

| Escape     | The character                                                 |
| ---------- | ------------------------------------------------------------- |
| `\n`       | the end of a line, 10                                         |
| `\r`       | the carriage return, 13, as in `"a\r\n"`                      |
| `\t`       | the tab, 9                                                    |
| `\0`       | the character 0, also before a digit: `"\01"` is it and a `1` |
| `\"`, `\'` | the quote, each only between its own quotes                   |
| `\\`       | the `\`                                                       |

## struct

A `struct` is a type of its own, made of fields with a name:

```zerg
struct Point {
    x: int
    y: int
}

struct Line {
    from: Point
    to: Point
}

fn main() {
    mut p := Point{x: 1, y: 2}
    line := Line{from: Point{x: 0, y: 0}, to: p}
    p.x = 5
    print p             # (x: 5, y: 2)
    print line.to.x     # 1
}
```

- Each field is on a line of its own, and has any type, also another `struct`, [a list](#a-list-in-a-struct) or an
  `enum`. The order of the definitions in a file does not matter. A `struct` may
  [contain itself](#a-type-that-contains-itself) only through a list or an `enum`.
- A value is created with the name and the value of every field, in the order of the definition, on one line or
  [on several](#the-lines).
- Only a field of a `mut` variable can change, also one further inside, as in `line.from.x = 1`.
- It is copied with all of its fields, [as every value is](#a-copy-of-a-value).
- `Point(...)` is kept for a function that creates a `Point`, which Zerg does not have yet.
- No operator but [`==` and `!=`](#the-comparison-of-two-structs) takes a `struct`, a `match` takes none, and no
  constant is one.

### Where a value is created

`Point{x: 1, y: 2}` is always a whole value, and never a part of an expression:

| Place                                  | Example                                | Allowed |
| -------------------------------------- | -------------------------------------- | ------- |
| a declaration, an assignment           | `p := Point{x: 1, y: 2}`               | yes     |
| a field of another value               | `Line{from: Point{x: 0, y: 0}, to: p}` | yes     |
| a `return`                             | `return Point{x: 1, y: 2}`             | yes     |
| an argument                            | `move(Point{x: 1, y: 2})`              | yes     |
| a `print`                              | `print Point{x: 1, y: 2}`              | yes     |
| an item of a list in `[ ]`             | `[Point{x: 1, y: 2}, p]`               | yes     |
| the item before the `for` of a list    | `[Point{x: n, y: 0} for n in ns]`      | yes     |
| a side of an operator, or in `( )`     | `(Point{x: 1, y: 2})`                  | no      |
| an index                               | `xs[Point{x: 1, y: 2}]`                | no      |
| a condition, or the value of a `match` | `if p == Point{x: 1, y: 2} {`          | no      |
| the list of a `for`                    | `for p in Path{points: ps} {`          | no      |
| a statement                            | `Point{x: 1, y: 2}`                    | no      |

Where it is not allowed, give it a name first. So a `{` after a condition or the list of a `for` always starts a block,
and `if a {}` has only one reading. In `for p in [Point{x: 1, y: 2}] {`, the block starts after the `]`.

### The fields of another file

A field without `pub` is private: only the file that defines the `struct` can use it.

```zerg
# shape.zg
pub struct Point {
    pub x: int
    pub y: int
}

pub struct Counter {
    pub name: str
    count: int
}
```

- Another file reads a `pub` field, as in `c.name`, and changes it when the variable is `mut`.
- Another file creates a value only when every field is `pub`, as in `shape.Point{x: 1, y: 2}`. It gets a `Counter` from
  a function of `shape.zg`.
- A copy and the text of a value have every field, also a private one.

### The comparison of two structs

`p == q` is `true` when every field of `p` is equal to that of `q`, and `p != q` is its opposite:

```zerg
fn main() {
    p := Point{x: 1, y: 2}
    origin := Point{x: 0, y: 0}
    if p != origin {
        print "moved"
    }
}
```

- Both sides have the same type. Two types with the same fields are still two types, and cannot be compared.
- Each field is compared by the `==` of its own type: a `struct` inside by its fields, a list by its items, and
  a NaN is not equal to itself.
- Another file can compare two values too, and all of their fields count, also a private one.
- `<`, `<=`, `>` and `>=` take no `struct`.

### The text of a struct

`str(x)` and `print x` show the names and the values of the fields, and not the name of the type:

- A `str` inside is in quotes, with [its escapes](#str), as in `(name: "a \"b\"")`. A `list[byte]` has its
  numbers, as in `(data: [97, 98])`. Any other field is as `str(x)` gives it.
- A `struct` inside has its own `( )`, as in `(from: (x: 0, y: 0), to: (x: 1, y: 2))`.

### object

`object` is the type without fields, and `object{}` its only value, so two of them are always equal. It holds no value
of another type. A `struct` of a program may have no fields too, as `struct Empty {}`.

## list

A `list[T]` holds any number of values of one type `T`, in order:

```zerg
fn first(xs: list[int]) -> int {
    return xs[0]
}

fn main() {
    mut xs := [1, 2, 3]
    ys := xs                    # a copy
    xs[0] = 9
    print xs                    # [9, 2, 3]
    print first(ys)             # 1
    print len(xs)               # 3
    names: list[str] = []       # an empty list
    mut grid := [[1, 2], [3]]   # a list[list[int]]
    grid[0][1] = 5
}
```

- `T` is any type, also a `struct`, an `enum` or another list. The type is known when `zerg` builds the program.
- All items have one type. A list made only of numbers takes a type as one number does, so `[1, 2]` is a `list[byte]`
  beside one, and a `list[int]` where nothing gives it a type.
- `[]` takes its type from its place: a declaration with a type, an assignment, an argument, a `return`, or what is
  beside it. So `xs := []` is an error; write `xs: list[int] = []`.
- `xs[i]` is the item at `i`, an `int` that counts from 0. An `i` below 0, or not below the length, raises
  `list index out of range`.
- Only an item of a `mut` variable can change, also one further inside. The indexes run first, then the value, and then
  the item changes.
- It is copied with all of its items, [as every value is](#a-copy-of-a-value).
- `==` and `!=` compare the lengths, and then each item. No other operator takes a list, a `match` takes none, and no
  constant is one.

### Add and remove items

```zerg
fn main() {
    mut xs: list[int] = []
    xs.append(1)            # [1]
    xs.append(3)            # [1, 3]
    xs.insert(1, 2)         # [1, 2, 3]
    last := xs.pop()        # 3, and xs is [1, 2]
    head := xs.remove(0)    # 1, and xs is [2]
    mut grid := [[1], [2]]
    grid[0].append(4)       # [[1, 4], [2]]
}
```

| Function          | What it does                                              | Raises                    |
| ----------------- | --------------------------------------------------------- | ------------------------- |
| `xs.append(v)`    | adds `v` at the end                                       |                           |
| `xs.insert(i, v)` | adds `v` before the item at `i`, or at the end, `len(xs)` | `list index out of range` |
| `xs.pop()`        | removes the last item, and gives it                       | `pop from an empty list`  |
| `xs.remove(i)`    | removes the item at `i`, and gives it                     | `list index out of range` |

- They change the list of a `mut` variable, or a list inside it, and no other one. The indexes run first, then the
  arguments, and then the list changes. An argument may create a `struct`, as in `ps.append(Point{x: 1, y: 2})`.
- `v` is [copied](#a-copy-of-a-value). The time of `append` and `pop` does not grow with the length of a list that has
  no copy.
- The result of `pop` and `remove` has to be used, as that of every function.

### for x in xs

`for x in xs` runs its block once for each item, from the first to the last:

```zerg
fn sum(xs: list[int]) -> int {
    mut total := 0
    for x in xs {
        total = total + x
    }
    return total
}
```

- `xs` is any expression that gives a list. It runs once, before the first turn. The block of an empty list never runs.
- `x` is a copy of the item. It never changes, nor does a field or an item of it, and it ends with the block.
- The loop goes through the list as it was before the first turn: a change of `xs` in the block does not show in it.

`for c in s` takes each character of a `str` the same way, as a `rune`:

```zerg
fn count(s: str, want: rune) -> int {
    mut n := 0
    for c in s {
        if c == want {
            n = n + 1
        }
    }
    return n
}
```

- `c` is one Unicode code point, from the first to the last. The block of an empty `str` never runs.
- What looks like one character may be several code points, such as some emoji, and then it takes several turns.
- `byte_at` gives the bytes of a `str` one by one.

### A list comprehension

`[v for x in xs if c]` makes a new list, with a `v` for each item of `xs` that `c` is true for:

```zerg
fn main() {
    mut xs := [1, 2, 3, 4]
    xs = [x * 2 for x in xs]        # [2, 4, 6, 8]
    xs = [x for x in xs if x > 2]   # [4, 6, 8]
    names := [str(x) for x in xs]   # a list[str]
}
```

- It gives what a `for x in xs` gives that appends each `v` to an empty list. So `xs` runs once, and `x` is a copy that
  never changes. `xs` may be a `str` too, as in `[c for c in "a中"]`, a `list[rune]`.
- `if c` may be left out. `c` runs first, and `v` only when it is true.
- `x` is only known in `v` and `c`, and ends with the `]`.
- The items have the type of `v`, and take one from the place of the list when `v` is made only of numbers.
- There is one `for`, and at most one `if`. `v` may be a list comprehension too, which makes a list of lists.
- `v` may [create a `struct`](#where-a-value-is-created), as in `[Point{x: n, y: 0} for n in ns]`, but `xs` and `c` may
  not.

### A list in a struct

A field may be a list, and an item may be a `struct`, also one in another:

```zerg
struct Item {
    name: str
    count: int
}

struct Cart {
    owner: str
    items: list[Item]
}

fn main() {
    mut c := Cart{owner: "ann", items: []}
    c.items.append(Item{name: "tea", count: 1})
    old := c                    # a copy
    c.items[0].count = 2
    print c                     # (owner: "ann", items: [(name: "tea", count: 2)])
    print old.items[0].count    # 1
}
```

- The rules of both hold at each `.` and each `[ ]`: only a `mut` variable changes, a field is only for the file of its
  `struct`, and an index out of range raises. An assignment runs the indexes on its left side first, then the value.
- A `struct` may have a list of its own type, as [a `Tree`](#a-type-that-contains-itself) with a `list[Tree]`.
- `==` and `!=` compare the items of a `list[Point]` as they compare two `Point`, also when the list is a field.

### A part of any value

A `.x` and a `[i]` follow any value, such as the result of a call, and not only a variable:

```zerg
fn cart() -> Cart {
    return Cart{owner: "ann", items: [item("tea"), item("rice")]}
}

fn item(name: str) -> Item {
    return Item{name: name, count: 1}
}

fn main() {
    print cart().owner              # ann
    print cart().items[1].name      # rice
    mut c := cart()
    print (c).owner                 # ann
    print c.items.pop().name        # rice
    print f"{cart().items[0].name}"  # tea
}
```

- It gives what the value gives with a name of its own first, as `c := cart()` and then `c.owner`.
- Only a variable changes. So `cart().owner = "bob"` is a syntax error, and `cart().items.pop()` is an error too.
- Only a `struct` has fields: `1.x` and `"a".x` are errors.

## enum

An `enum` is a type of its own. A value of it is one of its variants, and holds the values of that variant:

```zerg
enum Shape {
    Empty
    Circle(int)
    Rect(int, int)
}

fn area(s: Shape) -> int {
    match s {
        Shape.Empty => return 0
        Shape.Circle(r) => return 3 * r * r
        Shape.Rect(w, h) => return w * h
    }
}

fn main() {
    print area(Shape.Rect(2, 3))    # 6
    print Shape.Circle(1)           # Circle(1)
}
```

- Each variant is on a line of its own, and holds no value, or values of any type, also a `struct`, a list or another
  `enum`. There is at least one variant. An `enum` may [contain itself](#a-type-that-contains-itself).
- A variant always has the name of its type before it, as `Shape.Empty`, so two types may have variants of one name.
- A value is created with every value of its variant, in the order of the definition. It is an expression as any other,
  so `s == Shape.Empty` is allowed. A `struct` can be created in the `( )`, as in `Shape.Dot(Point{x: 1, y: 2})`.
- It is copied with all that it holds, [as every value is](#a-copy-of-a-value). Only a [`match`](#match-on-an-enum)
  takes out what it holds. No constant is an `enum`.
- `a == b` is `true` when both are the same variant, and each value is equal to that of the other by the `==` of its own
  type. Both sides have the same type, and `<`, `<=`, `>` and `>=` take no `enum`.

### match on an enum

This [`match`](#match) is no sugar: nothing else tells which variant a value is and gives what it holds.

- A case is one variant with a name for each of its values, as `Shape.Rect(w, h)`, and `_` for one that is not needed.
- Each name is a new variable without `mut`, for the condition and the statements of its case. It may
  [shadow](#shadowing) another one.
- A case with a `|` takes no value out, as in `Shape.Circle(_) | Shape.Empty`.
- There is a case for every variant, or a `_`. One with an `if` counts for none, since it may not run. So a variant that
  is added later is an error in each `match` that does not know it.

### The text of an enum

`str(x)` and `print x` show the name of the variant and its values, as `Rect(2, 3)`, and not the name of the type. A
variant without values is only its name. A `str` inside is in quotes, and a `list[byte]` has its numbers,
[as in a `struct`](#the-text-of-a-struct).

### A type that contains itself

A type may contain itself through a variant of an `enum` or through a list, also with other types between. So a tree
needs no pointer:

```zerg
enum Expr {
    Num(int)
    Add(Expr, Expr)
}

fn value(e: Expr) -> int {
    match e {
        Expr.Num(n) => return n
        Expr.Add(a, b) => return value(a) + value(b)
    }
}

fn main() {
    print value(Expr.Add(Expr.Num(1), Expr.Num(2)))    # 3
}
```

```zerg
struct Node {
    name: str
    kids: list[Node]
}

fn main() {
    mut n := Node{name: "a", kids: []}
    n.kids.append(Node{name: "b", kids: []})
    old := n
    n.kids[0].kids.append(n)    # a copy of n
    print len(n.kids[0].kids)   # 1
    print len(old.kids[0].kids) # 0
}
```

- Every type has a value that can be created: a `struct` needs one of each field, an `enum` those of one variant, and a
  list needs none, since it may be empty. So a `struct` with a field of its own type is an error, and so is an `enum`
  that contains itself in every variant, unless it does so through a list.
- It is [copied](#a-copy-of-a-value) as any other value. That takes the same time for a tree of any size.
- No value contains itself: it is created after all that it holds, and a list takes in a copy, also with
  `n.kids.append(n)`. So nothing forms a cycle, and every value [is released](#when-a-value-is-released).
- A value may be of any depth: to create, copy, match and release it needs no more of the stack. But `==`, `!=`,
  `str(x)` and `print x` go through it as a recursive function does, so a value too deep for it ends the program.

## A copy of a value

Each variable, field and item has a value of its own. A value that goes to another place is copied, whatever its type
is, with all that it holds. So a change of one never shows in the other:

| Where the value goes                                                    | Is it a copy?                        |
| ----------------------------------------------------------------------- | ------------------------------------ |
| a variable, with `:=` or `=`                                            | yes                                  |
| a parameter, or the result of a `return`                                | yes                                  |
| a field of a `struct`, an item of a list, or a value of an `enum`       | yes                                  |
| the `x` of a `for x in xs`, or a name of a [`match`](#match-on-an-enum) | yes                                  |
| [a `&mut` parameter](#a-mut-parameter)                                  | no, it is the variable of the caller |

An assignment, an argument and a `return` copy:

```zerg
fn grow(xs: list[int]) -> list[int] {
    mut ys := xs
    ys.append(3)
    return ys
}

fn main() {
    mut a := [1, 2]
    b := a
    a[0] = 9
    print b             # [1, 2]
    print grow(a)       # [9, 2, 3]
    print a             # [9, 2]
}
```

A `struct`, a list and an `enum` hold a copy of what they are created with. So do `append` and `insert`:

```zerg
struct Cart {
    items: list[int]
}

enum Order {
    Open(list[int])
    Closed
}

fn main() {
    mut xs := [1]
    cart := Cart{items: xs}
    all := [xs, xs]
    order := Order.Open(xs)
    xs.append(2)
    print cart          # (items: [1])
    print all           # [[1], [1]]
    print order         # Open([1])
}
```

What a loop and a `match` take out is a copy too. So a change of the list or of the `enum` does not show in it:

```zerg
enum Order {
    Open(list[int])
    Closed
}

fn main() {
    mut grid := [[1], [2]]
    for row in grid {
        mut r := row
        r.append(0)
        grid[1] = r
        print row       # [1], [2]
    }
    print grid          # [[1], [2, 0]]

    mut order := Order.Open([1])
    match order {
        Order.Open(items) => {
            order = Order.Closed
            print items # [1]
        }
        Order.Closed => print "closed"
    }
    print order         # Closed
}
```

A `&mut` parameter is the only one that is no copy:

```zerg
fn add(xs: &mut list[int], x: int) -> list[int] {
    xs.append(x)
    return xs           # a copy, as any other result
}

fn main() {
    mut a := [1]
    b := add(a, 2)
    a.append(3)
    print a             # [1, 2, 3]
    print b             # [1, 2]
}
```

A copy of a large value is cheap: [the compiler shares what the copies hold](architecture.md#the-owners-of-a-value)
until one of them changes. A program sees no difference but the time and the memory it takes.

### When a value is released

A program never releases a value itself. It happens at a fixed place:

| The value                                    | Is released                                             |
| -------------------------------------------- | ------------------------------------------------------- |
| of a variable, or of a parameter             | when its block ends; in a loop, at the end of each turn |
| that an `=` replaces                         | at the `=`, after the new value is worked out           |
| without a name, as the `f(x)` in `len(f(x))` | when it has been used                                   |
| of a `_ := v`                                | [at once](#a-value-that-is-not-needed)                  |
| of the list of a `for x in xs`               | when the loop ends                                      |
| of a `&mut` parameter                        | not by the function: it is the variable of the caller   |

- A `return`, a `break` or a `continue` releases the variables of every block that it leaves, also an early one. The
  result of a `return` is worked out first. A `return` in `main` does the same, and then the program ends.
- To release a value releases all that it holds, and no other copy of it.
- A [runtime exception](#a-runtime-exception), a failed `assert` and a `fail` end the program at once, and release
  nothing first. The system then takes back all of its memory.
- No code of the program runs when a value is released, so it only shows in the memory that the program uses.

## The modules

| The path                               | The source                                             |
| -------------------------------------- | ------------------------------------------------------ |
| starts with `pkg:`                     | this package: a file below the folder of the main file |
| otherwise, has a `.` in its first part | a remote repository, which `zerg` cannot read yet      |
| any other                              | [the standard library](#the-standard-library)          |

`import "pkg:a/b"` names the module `b`, and `import "pkg:a/b" as c` names it `c`. The module is the file `a/b.zg`, or
`a/b/mod.zg` when [the folder](#a-folder-with-a-modzg) `a/b` has one.

- A module gives other files only what is `pub`: its functions, its constants, and its `struct` and `enum` types.
- Another file uses a `pub struct` as a type, as in `fn area(p: shape.Point) -> int`, and
  [its `pub` fields](#the-fields-of-another-file).
- The variants of a `pub enum` are public with it: another file creates and matches them, as `shape.Shape.Rect(2, 3)`.
- Only the file with the import has the module: it is not passed on, unless it is a `pub import`.
- The case of a path is exact, on macOS as on Linux. The imports form no cycle.
- A file that is imported may have a `main`, which does not run.

### A folder with a mod.zg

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

- The path of the module is that of the folder, and this is the only way to write it. No path ends in `mod`.
- The folder is closed: a file outside it imports only the folder itself. A file anywhere below it is inside, and
  imports the others as in any folder. A folder in it may have a `mod.zg` of its own, and is then closed to the rest.
- The folder of the main file is the package, so a `mod.zg` there closes nothing, and no file can import it.
- `pub import` also makes the module public, under its own name, so it takes no `as`. It may name every module that
  `mod.zg` can import, also one outside the folder.
- The modules and the definitions of `mod.zg` share their names, as in any file.

## A &mut parameter

A function changes a variable of its caller through a parameter with a `&mut` before its type:

```zerg
fn add_one(x: &mut int) {
    x = x + 1
}

fn add_two(x: &mut int) {
    add_one(x)
    add_one(x)
}

fn main() {
    mut n := 1
    add_two(n)
    print n             # 3
}
```

- The `&mut` belongs to the parameter and not to the type: `x` is an `int`. A parameter of every type may have one, and
  nothing else has: no variable, result, field or item.
- The argument is what may stand on the left of an `=`: a `mut` variable, or a field or an item of one, as in
  `add_one(p.x)`, `add_one(xs[0])` and `add_one(p.items[0].x)`. Only that part changes. The call does not mark it.
- In the function, `x` follows the rules of a `mut` variable. It is assigned to, its fields and items change, `append`
  and the others change it, another `&mut` parameter takes it, and no new variable shadows it.
- `y := x` is [a copy](#a-copy-of-a-value), as always, so a change of `y` never shows in the caller.
- Every argument runs before the function gets the variable. So for `f(x: &mut int, y: int)`, the `y` of `f(n, n)` is a
  copy of `n` from before the call. In `n + g(n)`, the `n` on the left is read before `g` changes it.
- The indexes in the arguments of the `&mut` parameters run first, then the other arguments, and then each item is found:
  an index out of range raises `list index out of range`.
- One call does not give the same variable to two `&mut` parameters, nor two parts of it: `swap(p.x, p.y)` and
  `swap(xs[i], xs[j])` are errors, whatever `i` and `j` are.

## return

`return x` ends the function with the result `x`. In a function without a result, `return` stands alone, and ends it
early:

```zerg
fn greet(name: str) {
    if name == "" {
        return              # nothing is printed
    }
    print "Hello, " + name
}
```

- A function with a result gives one at each `return`, so a `return` alone is an error there. In a function without a
  result, a `return x` is an error.
- A function without a result also ends at its `}`, so it needs no `return` there. In `main`, a `return` ends the
  program, which exits 0.
- Nothing after a `return` in its block runs, so a statement there is an error.

## break and continue

`break` ends the innermost loop around it. `continue` starts the next turn of that loop, and its condition is checked
again:

```zerg
fn main() {
    mut i := 0
    for i < 10 {
        i = i + 1
        if i == 3 {
            continue        # no 3
        }
        if i == 6 {
            break           # the loop ends at 6
        }
        print i             # 1, 2, 4, 5
    }
}
```

- In a `for x in xs`, the next turn has the next item. There is none after the last one, so the loop ends.
- Both are statements, and only inside a `for`. In a case of a `match`, they are for the loop around the `match`.
- Nothing after them in their block runs, so a statement there is an error.

## print

`print x` is a statement. It writes the text of `x` and a line end to stdout:

```zerg
fn main() {
    print "Hello, Zerg!"
    print 7 / 2             # 3.5
    print ""                # an empty line
}
```

- It takes one value of any type, and writes what `str(x)` gives. No function of a program can take any type.
- The text is written before the next statement runs, so nothing is lost, however the program ends. A write that fails
  raises, as in `stdout: No space left on device`.

## assert

`assert c` is a statement. When the `bool` `c` is true, the program goes on. When it is false, the program says where
and why on stderr, and exits 2, as a [runtime exception](#a-runtime-exception) does:

```zerg
fn add(a: int, b: int) -> int {
    return a + b
}

fn main() {
    assert add(1, 2) == 3   # goes on
    assert add(1, 2) == 4   # exits 2
}
```

```text
math.zg:7:5: assert failed: add(1, 2) == 4
  left:  3
  right: 4
```

- The message starts with the file, the line and the column of the `assert`. The file is named from the folder of the
  main file, as `math.zg` or `a/b.zg`, so it is the same wherever the program is built.
- The condition follows as the source has it. When it is a comparison, the message shows both sides too. Each side runs
  once, before the comparison.
- A side shows what `str(x)` gives, but a `str` is in quotes, with the escapes of a string, as `"a\n"`, and a
  `list[byte]` has its numbers, as inside of another value.
- Any other condition, also one with `not`, `and`, `or` or `( )` around a comparison, shows only its source.
- It takes no message of its own. Every build runs it, and nothing turns it off.

## The tests of a module

A file whose name ends with `_test.zg` holds the tests of the module beside it, and `zerg test` runs them:

```zerg
# text.zg
fn first(line: str) -> str {
    return slice(line, 0, 1)
}

# text_test.zg
fn test_first() {
    assert first("ab") == "a"
}

fn test_space() {
    assert first(" ab") == "a"
}
```

```text
$ zerg test
ok    text_test.zg  test_first
FAIL  text_test.zg  test_space
text_test.zg:6:5: assert failed: first(" ab") == "a"
  left:  " "
  right: "a"

1 passed, 1 failed
```

- `text_test.zg` is a part of the module `text`: it uses every name of `text.zg`, also one without `pub`, and no
  definition of both has the same name. Its imports are its own. Without a `text.zg` beside it, it is an error.
- A function whose name starts with `test` or `Test` is a test. It takes no parameters and returns nothing. Any other
  function only helps the tests.
- A test passes when it ends. It fails when an `assert` is false, when it raises, and when a signal ends it. Each test
  runs in a process of its own, so the others still run.
- No file imports a `_test.zg`, and `zerg build` never reads one that it is not given.

[zerg test](architecture.md#zerg-test) tells which files it runs, and in which order.

## The sugar

Sugar is a shorter way to write what Zerg can already say:

| Sugar            | The same as             |
| ---------------- | ----------------------- |
| `return x if c`  | `if c { return x }`     |
| `return if c`    | `if c { return }`       |
| `match`          | one `if` in another     |
| `elif b {}`      | `else { if b {} }`      |
| `f"a {x}"`       | `"a " + str(x)`         |
| `for i in a..b`  | a `for` that counts     |
| `a..b` in a case | `_ if x >= a and x < b` |

### return x if c

`return x if c` runs `c` first, and `x` only when `c` is true. The function goes on when it is false, so this never ends
a path. The `if` belongs to the `return`: it follows no other statement, and has no `else`.

`return if c` is the same in a function without a result: it ends the function only when `c` is true.

### elif

`elif` gives an `if` one more condition, for when those before it are false:

```zerg
if n < 0 {
    print "below"
} elif n == 0 {         # } else { if n == 0 {
    print "zero"
} else {
    print "above"
}                       # } }
```

- The conditions run in order, up to the first one that is true. Only its block runs, and no condition after it.
- An `if` has any number of `elif`, and then at most one `else`. Without an `else`, it may do nothing.
- The chain ends a path when it has an `else` and each of its blocks ends one, as an `if` with an `else` does.
- Each `elif` is on the line of the `}` before it, and one [level](errors.md#the-parser) deeper than the `if` or the
  `elif` before it. So a chain has at most about 100 conditions.
- There is no `else if`.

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

- The value is worked out once. The first case that fits runs, and no other one. When none fits, nothing happens.
- A case is one or more values with a `|` between them, or `_` for every value, perhaps with an `if`. After the `=>` is
  one statement or a block.
- The value has any type but `float`, `object`, a `struct` or a list. A case holds an integer, a string, a rune, a byte,
  `true`, `false`, [a range](#ab), or the name of a constant, as `TAB` or `lexer.TAB`. A name never declares a variable.
  An [`enum`](#match-on-an-enum) has cases of its own.
- A case that never runs is an error: a value that already has a case without an `if`, also when it is written in
  another way, as `10` and `0xA`, and any case after a `_` without an `if`.
- The cases cover every value with a `_` without an `if`, or with both `true` and `false`, or every variant, without
  one. Only then can a `match` end every path.

### f"{x}"

An f-string is text that looks like its result, with the values in it:

| f-string               | The same as                 |
| ---------------------- | --------------------------- |
| `f"{word} is not mut"` | `str(word) + " is not mut"` |
| `f"line {n + 1}"`      | `"line " + str(n + 1)`      |
| `f"{{{n}}}"`           | `"{" + str(n) + "}"`        |

- In each `{}` is one expression of any type. `{{` is the character `{`, and `}}` is `}`.
- No string, no other f-string and no comment is inside a `{}`: give the text a name first. A rune or a byte is allowed.
  So the end of the token is found without reading an expression.
- A constant may be an f-string. An `import` and a case of a `match` take none.

### a..b

`a..b` is the integers from `a` up to, but not including, `b`, and `a..=b` has `b` too:

```zerg
fn size(first: byte) -> int {
    match first {
        0..=127 => return 1             # _ if first >= 0 and first <= 127 => return 1
        194..=223 => return 2
        _ => return 0
    }
}

fn main() {
    for i in 0..3 {                     # mut next := 0, then for next < 3 {
        print i                         # 0, 1, 2
    }
    for b in b'a'..=b'c' {
        print b                         # 97, 98, 99
    }
}
```

- A range is only after the `in` of a `for` statement and in a case. It is no value, so no variable holds one.
- `a` and `b` have the same type, `int`, `uint`, `byte` or `rune`. As beside an operator, a number takes the type of the
  other one.
- In a `for`, `a` and then `b` are any expression. Each runs once, before the first turn. `i` never changes, as the `x`
  of a [`for x in xs`](#for-x-in-xs). When no integer is in the range, the block never runs.
- `a..=b` may end at the largest value of the type: nothing overflows.
- In a case, `a` and `b` are written out, as `1`, `-1`, `0xFF`, `'a'` or `b'a'`, and are no constant. A range without an
  integer is an error. A range may be beside other values, as in `1 | 5..9`.
- As the condition that it stands for, a range covers no value. So a `match` that has to cover every value still needs a
  `_`, and a later case may have a value that is in the range.

### A new sugar

A new sugar is added only when all of these hold, and the change that adds it puts it in the table:

1. It is the same as one longer form that Zerg already has.
2. It does exactly what that form does: the same parts run, in the same order.
3. Real programs write the longer form again and again.

## The builtins

They are what the source of `zerg` needs and Zerg cannot express:

| Builtin                                         | What it does                                                       |
| ----------------------------------------------- | ------------------------------------------------------------------ |
| `arg(i: int) -> str`                            | an argument of the program, from 0; empty when there are fewer     |
| `program_folder() -> str`                       | the folder of the program, with its `/`; empty when not found      |
| `file_exists(folder: str, path: str) -> bool`   | a file below `folder`, by its exact case; `folder` may be empty    |
| `len(s: str) -> int`                            | the number of bytes                                                |
| `len(xs: list[T]) -> int`                       | the number of items, for a list of any type                        |
| `byte_at(s: str, i: int) -> int`                | one byte                                                           |
| `slice(s: str, from: int, to: int) -> str`      | the bytes from `from` up to, but not including, `to`               |
| `cc(code: str, runtime: str, out: str) -> int`  | compiles C: the code of `cc`, 127 with no `cc`, -1 with no runtime |
| `run_c(code: str, runtime: str, i: int) -> int` | compiles C, runs it, and ends as it does                           |
| `test_file(path: str) -> str`                   | goes on once for each file of tests, in a process of its own       |
| `fail(why: str)`                                | says why on stderr and exits 1                                     |
| `internal_error(why: str)`                      | says `internal error:` and why on stderr, and exits 3              |

When the C does not compile, `run_c` runs nothing and gives what `cc` gives. The program gets the arguments
from the one at `i` on. [zerg run](architecture.md#zerg-run) tells the rest.

`test_file` gives the file at `path`, or each one that [zerg test](architecture.md#zerg-test) finds when `path` is
empty. The program itself never goes on: it waits, counts the tests, and exits.

## The standard library

`import "io"` gives a module of the standard library, which is written in Zerg:

| Module | Function                              | What it does                                                   |
| ------ | ------------------------------------- | -------------------------------------------------------------- |
| `io`   | `read_file(path: str) -> str`         | the whole file; raises when it cannot be read, or is not UTF-8 |
| `io`   | `read_bytes(path: str) -> list[byte]` | the whole file, byte for byte; raises when it cannot be read   |
| `io`   | `write_file(path: str, s: str)`       | makes `s` the whole file; raises when it cannot                |

| Module    | Function                                    | What it does                                        |
| --------- | ------------------------------------------- | --------------------------------------------------- |
| `strings` | `find(s: str, part: str, from: int) -> int` | where the first `part` from `from` on starts, or -1 |

```zerg
import "io"

fn size(path: str) -> int {
    return len(io.read_file(path))
}
```

`io.write_file` changes the whole file or nothing:

- It writes to a new folder `.zerg-XXXXXX` beside the file, and then renames what it wrote over the file. So another
  program never sees a part. Only a signal that ends the program can leave the folder behind.
- A link stays, and the file it leads to is written.
- A file that is there keeps its owner, its group and its permissions; when it cannot keep them, the write raises. A new
  file gets the permissions that the umask leaves.
- It raises for a folder or a device, and for a file or a folder of the file that the user may not write.
- The file is a new one for the system: another hard link keeps the old bytes, and an ACL is lost.

`strings.find` counts bytes, as `slice` does:

```zerg
import "strings"

fn main() {
    print strings.find("a:b:c", ":", 0)      # 1
    print strings.find("a:b:c", ":", 2)      # 3
    print strings.find("a:b:c", "x", 0)      # -1
}
```

An empty `part` is found at `from`. A `from` below 0, or above `len(s)`, raises `str index out of range`.
