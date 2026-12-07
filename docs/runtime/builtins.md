# Zerg Built-in Functions

English | [繁體中文](builtins.zh-TW.md)

The **fixed, compiler-recognized functions** every program can call with **no `import`** — the only
free-function calls the language itself provides. The set is **closed**: a user cannot add to it. Part of the
[Language Reference](../language.md); this page is the per-function detail.

Not listed here, because they are **not** built-in functions: `print` / `raise` / `guard` / `spawn` / `defer`
/ `del` are **keywords**; `list.len()` / `map.get()` are **methods** on a built-in type; and `math.sqrt` /
`io.read_file` are **[standard-library](stdlib.md)** functions reached with `import`.

## Summary

| Built-in                              | Signature                     | Summary                        |
| ------------------------------------- | ----------------------------- | ------------------------------ |
| [`Ref`](#ref) / [`deref`](#deref)     | `Ref(x)`, `deref(r)`          | build / read a refcounted box  |
| [conversions](#primitive-conversions) | `int(x)` … `T(x)`             | primitive re-construction      |
| [number parse](#parsing-a-string)     | `int(s)` `uint(s)` `float(s)` | parse a number from a str      |
| [str bridges](#str--list-bridges)     | `str(42)`, `str(bytes)`       | scalar display / str ⇄ list    |
| [error kinds](#error-constructors)    | `ValueError(msg)` …           | build an `Err` of a kind       |
| [raw pointers](#raw-pointers-unsafe)  | `addr` `ptr` `.load` …        | bare-metal — **`unsafe` only** |

## `Ref`

`Ref(x: T) -> Ref[T]` — allocate a **reference-counted heap box** holding `x` and return it. A `Ref[T]`
is the one value shared **by reference** (copies retain, the last holder frees it once); it is how a value
outlives its defining scope or is shared across a `spawn`. See [Values & Memory](../core/memory.md).

Both are built. The cell is the one the compiler already boxes a `chan`, a `str` and a recursive type in;
`Ref` puts a name on it, so a program can share a value the way those three are shared. The `atomic` module
is what waited on it, and `import "atomic"` works.

`Ref(x: T, drop: fn(T))` is the second form: the action the cell runs when the last holder lets go, which is
how a foreign handle is closed exactly once ([FFI](ffi.md)). It runs instead of the payload's own give-back
— the box carries one drop action — and it is a NAMED function, the cell having one pointer for it.

## `deref`

`deref(r: Ref[T]) -> T` — read the payload out of a box. The read is a value (a copy for a non-POD `T`);
the box itself is unaffected.

## Primitive conversions

`T(x)` where `T` is `int` / `uint` / `float` / `bool` / `byte` / `rune` **re-constructs** `x`'s value as a `T` —
never a reinterpretation of bits. A value that does not fit the target **aborts** with `OverflowError` (e.g.
`uint(-1)`, or a narrowing that loses range), so a conversion is checked, not silent. See [Types](../core/types.md).

**Which pairs `T(x)` accepts is a closed table**, and `int` is the hub every one of them has on a side. A
pair that is not on it is not a conversion — `float(b)` on a `byte` is `E3091`, and the two steps through
the hub are written instead. A `float` SOURCE is absent by decision rather than by a missing step:
`int(x)` on a float is `E3090`, and the fraction is dropped by a verb. The table and both reasons are in
[Types](../core/types.md).

There is **no fixed-width ladder**: `i8`…`i64`, `u8`…`u64`, `f16` and `f64` are neither types nor
conversions ([Types](../core/types.md)), and both positions say so by name — `i32(5)` and `fn f(x: i32)`
alike report _E3166 `i32` is not a Zerg type_. The six named above all work, and a negative the compiler
cannot see aborts with _OverflowError: integer conversion out of range_ exactly as specified — one it CAN see
is refused at compile time instead (`E3029`), by the constant rule in [Types](../core/types.md).

`f32` is off the table: it is a storage format, and its two conversions are `f32(x)` from a `float` and
`float(v)` back. Any other pair is `E3172`, and goes through `float` ([Types](../core/types.md)).

## Parsing a string

`int(s: str) -> int`, `uint(s: str) -> uint`, and `float(s: str) -> float` are the conversions that
**parse** a string rather than re-construct a value: each reads the number's text, raising `ValueError` on
a malformed string and `OverflowError` on an out-of-range value. Demote the failure with
`guard { int(s) } ?? default`. No other target parses (`bool(s)` / `byte(s)` are rejected).

**The text each accepts is the language's own literal**, and nothing else. `float(s)` reads digits, an
optional `.` with digits on both sides, and an optional exponent ([`GRAMMAR#float-lit`](../../GRAMMAR)) —
a bare run of digits too, since `float(12)` is a legal conversion and `float("12")` is the same value read
from text. What it does **not** read is anything the language never describes: a hexadecimal float
(`0x1p3`), `inf`, `nan`, or a decimal separator that depends on the host's locale. Handing the text to a C
library and taking whatever it accepted is how a conversion comes to have a grammar nobody wrote down.

## `str` ⇄ `list` bridges

- `str(x: T) -> str` where `T` is a **scalar** — render the value's built-in `display()` as text
  (`str(42)` → `"42"`), the same text `print` and an f-string hole produce.
- `str(bytes: list[byte]) -> str` / `str(runes: list[rune]) -> str` — build a `str`, **validating** the
  invariant (valid UTF-8, no embedded NUL); an invalid sequence raises `EncodingError`.
- `bytearray(s: str) -> list[byte]` / `runearray(s: str) -> list[rune]` — decode a `str` to its octets
  or its Unicode code points.

See [Collections](../code/collections.md).

## Error constructors

The taxonomy is a set of **compiler-owned kinds**, and each one a program may raise is
`Kind(msg: str) -> Err` — an `Err` of that kind carrying the message. Use one with `raise` to abort, or in
an `Either` value; test an erased `Err` with `e is IOError`. A program cannot define a new kind this phase. See
[Null-safety & Errors](../code/errors.md).

`ValueError` · `OverflowError` · `IOError` · `EncodingError` · `IndexError` · `KeyError` ·
`DeadlockError` · `SendOnClosedError` · `StopIteration` · `DivideByZeroError` · `AssertionError` ·
`AliasError` · `StackOverflowError`

Their **numbering is an ABI** shared between the runtime (`ZRT_ERR_*`) and both compilers, which is why the
table stops nowhere: a kind added to one and not the others would make one number mean two things depending
on which compiler built the program.

**`StopIteration` is testable but not constructible**. It is the sentinel a clean channel close carries, so a
sender able to build one could close its channel wearing the marker for an ordinary ending and its consumer would
read the crash as a clean finish. Writing it is _E4063 `StopIteration` is testable but not constructible_;
`e is StopIteration` costs nothing and stays.

**`StackOverflowError` is testable but not constructible** for a reason of its own: the runtime raises it when
a call cannot fit on its stack, and a program that could raise one would make `e is StackOverflowError` a
lie. Writing it is _E4063_ too.

**`AssertionError` is raised by `assert` and by nothing else**, which is what lets `zerg test` tell a claim
that did not hold from a program that fell over without reading a message as a protocol.

## Raw pointers (`unsafe`)

Legal **only inside an `unsafe` context**. The free functions `addr(x) -> ptr[T]` (the address of an
addressable value), `ptr(p) -> ptr` / `ptr[T](p) -> ptr[T]` (a raw-address cast), and `uint(p) -> uint`
(a pointer-to-integer cast); plus the pointer **methods** `p.load()`, `p.store(v)`, and `p.offset(n)`.
These are the one door to bare-metal work. See [Values & Memory](../core/memory.md).

All of it is built. The **type** may be written anywhere — describing pointer-shaped data is safe — and
every **operation** is `unsafe`-only: outside one, _E3145_ names it as a raw-pointer operation rather than
letting it read as ordinary code.

## `sizeof` / `alignof` — not part of the language

**Neither is a built-in, and neither is a library facility.** Every primitive's size is fixed by the
specification ([Types](../core/types.md)), and the raw-pointer door counts in pointees — `p.offset(n)` is the
address `n` elements along — so nothing a program writes needs a layout in bytes. Both are refused by name —
_E3167 `sizeof[T]` is not a Zerg built-in — every primitive's size is fixed by the language_. The question of
which kind of facility they were was left open here until it was decided; the decision is that they are none.
