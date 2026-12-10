# Zerg Types

The primitive scalars, the `struct` / `enum` / tuple you declare, how a value is constructed, and
how one type converts to another. Part of the [Language Reference](../language.md). Also in
[繁體中文](types.zh-TW.md).

## Primitive Types

A small, fixed set — three integer widths (signed `int`, unsigned `uint`, and the `byte` octet), the code
point `rune` and the double `float`. There is **no fixed-width ladder** beside them: each already maps to a
fixed C type at the boundary ([FFI](../runtime/ffi.md)), so `i32` or `u8` would add nothing, and C's
platform widths are the boundary-only aliases (`c_int`, `c_size`, …), not language types:

| Type    | Description                              |
| ------- | ---------------------------------------- |
| `bool`  | `true` / `false`                         |
| `byte`  | unsigned 8-bit — Zerg's char             |
| `rune`  | a single valid Unicode code point        |
| `int`   | signed 64-bit integer                    |
| `uint`  | unsigned 64-bit integer                  |
| `float` | IEEE-754 double (f64)                    |
| `f32`   | IEEE-754 single — a storage format       |
| `str`   | immutable Unicode text (no embedded NUL) |

`nil` is not a type of its own — it is the placeholder value of a `T?`
([Null-safety & Errors](../code/errors.md)); the NUL-terminated in-memory form of a `str` is the C
boundary's business ([FFI](../runtime/ffi.md)), not a property of the type.

Two forms **answer `nil`** without saying so on their face: a `fn` with no `-> type` (`GRAMMAR#fn-decl`)
and a **block** whose last statement is not an expression, or that has none at all (`GRAMMAR#block`). What
they answer is an absence, and **an absence is not a value a position can hold** — it has no width, no
storage and no rendering. So `x := f()` and `z := { nop }` are refused with a place, as are `print f()`,
an f-string's `{f()}` and `str(f())`, and so is a **container** built out of one: `[f()]` and `(f(), 1)`
are storage too, one level down. The position that **does** take an absence is a `T?`, which is what
`z: int? = { nop }` writes — a carrier moves the position in and wraps, exactly as
[Type System](type-system.md) says a position may.

`i8` … `i64`, `u8` … `u64`, `f16` and `f64` are therefore not types, and a program that names one is
refused **by name** — _E3166 `i32` is not a Zerg type — the integers are `int`, `uint`, `byte` and `rune`
and the float is `float`_. A width is an ordinary identifier rather than a keyword, so without the rule
`i32(5)` would read as a misspelled call. The **seed** builds and runs the ladder it declares, a gap
recorded as its own. `f32` is not on the ladder: it is a storage format (below).

- **Integer overflow and division by zero raise** (`OverflowError`, `DivideByZeroError`) — an
  **abort**, not a value (see [Null-safety & Errors](../code/errors.md)); `int`/`uint`/`byte`/`rune` never
  wrap (opt into roll-over with `+%`/`-%`/`*%`, below).
- **`float` is IEEE-754:** overflow → `±Inf`, invalid → `NaN`, neither raises; `NaN` is unequal to
  everything (including itself).
- **`str` iterates as `rune` and is not indexable** — convert it with **`bytearray(s)`** when you want
  raw bytes (or binary that may contain a NUL, which a `str` never holds), or **`runearray(s)`** for its
  code points. Each names the list it builds — `bytearray` **is** `list[byte]` and `runearray` **is**
  `list[rune]`, the same type under a shorter name, interchangeable with the spelled-out form everywhere
  and **not** a strong typedef (see [Collections](../code/collections.md)).
- **A `rune`'s values are not a range**, which makes it the one scalar whose bound is a
  **predicate**: a code point is `0..=0x10FFFF` **minus** the UTF-16 surrogates `0xD800..=0xDFFF`, which
  are not characters. So `rune(0xD800)` raises `OverflowError` even though the number fits the type's
  32 bits comfortably, and `r: rune = 0xD800` is the compile error the same rule makes of a known
  value. This is also why `rune` is not a 32-bit integer: `i32` would be a range and a `rune` is not.

### Storage formats

A **storage format** is a primitive type that holds a number in fewer bytes than the type it is computed
in, and has **no numeric profile** of its own. `f32` is the one built today: an IEEE-754 binary32, four
bytes, stored for a `float`. It exists for buffers — weights, activations, a cache — where a
`list[float]` costs twice the memory and twice the bandwidth; a `list[f32]` is laid out at four bytes
per element. It does not reopen the ladder above: a width is a second way to compute, and a storage
format is a way to **store** what is computed in the one float there is. The 8-bit formats `fp8` and
`bf8` (#564) belong to the same class; `f16` and `bf16` are not decided.

- **It converts to and from `float` alone.** `f32(x)` rounds a `float` to the nearest binary32 (an
  out-of-range one is `±Inf`, as `float` overflow is), and `float(v)` widens one back exactly. Every
  other pair goes through `float` and says so — _E3172 `int(…)` over f32_ asks for `int(float(v))`.
- **A float literal adopts it**, as it adopts `float`: `w: f32 = 1.5` and `[0.5, 1.5]` in a
  `list[f32]` position are computed in `float` and rounded once, at the store. A `float` **value** is
  not adopted — `w: f32 = x` is _E3033_; write `f32(x)`.
- **No operator takes one** — arithmetic, comparison, `==` and `in` alike are _E3173_. The value is
  widened, computed in `float`, and stored back: `f32(float(a) + float(b))`.
- **It has no rendering.** `print v`, `str(v)`, an f-string's `{v}`, and a composite holding one, are
  refused (_E3172_ for the conversion, _E3174_ for the rest); render `float(v)`. Nor does it derive
  `Eq`, `Hash` or `Encode`.

It is otherwise an ordinary value: a binding, a field, a parameter, a return, an element and a map value
may each be one.

### Integer operations

- **Bitwise** — `&`, `|`, `^`, `~` (and, or, xor, complement) and the shifts `<<`, `>>`, on `int`/`uint`/`byte`.
  `>>` is **arithmetic** on signed `int` (sign-extends) and **logical** on unsigned `uint`/`byte`
  (zero-fills) — the type's sign decides, so no separate logical-shift operator exists; a shift distance
  **outside the type width** — negative, or ≥ the width — raises (`OverflowError`). These desugar to
  specs, so a user type may overload them: on a declared type `a & b` is `a.bitand(b)` from its `BitAnd`
  impl, and `|` `^` `<<` `>>` are `bitor` (`BitOr`), `bitxor` (`BitXor`), `shl` (`Shl`) and `shr` (`Shr`),
  a shift's distance being an `int`. The prefix `~a` is `a.bitnot()` from `Not`: like its siblings it carries
  `bit`, because `not` is a keyword (see [Built-in specs](specs.md)). A declared type without the impl is
  refused by the operator's own code, which names the spec it lacks. The bitwise **symbols** never
  collide with the logical **keywords** `not`/`and`/`or`.
- **Wrapping** — `+`, `-`, `*` raise on overflow; the **`%`-suffixed** `+%`, `-%`, `*%` (and unary `-%`)
  instead **wrap modulo 2^n** — for hashing, checksums, and bit-mixing where roll-over is the intent. The
  **checked** form is already `guard { a + b }` → `Result` (no `checked_*` API); **saturating** is deferred.
- **`int` and `uint` are two types and never mix** — `int + uint` is a compile error, and not a special
  case: an operator's operands must already be one type, whatever the pair (below). This pair is the one
  worth naming because C's answer is the trap — there the signed operand converts to unsigned, so
  `-1 < 1u` is false. Cast one side: `int(u) + i`.
- **Division & remainder** — `/` and `%` follow the **Euclidean** definition: the remainder is **always
  non-negative** (`0 ≤ a % b < |b|`) and `a == (a / b) * b + a % b` holds for every sign, so `a % n` is a
  valid index or bucket for any `b`. This is the canonical mathematical `div`/`mod`, not C's
  sign-of-dividend truncation. What that costs is an implementation matter and not a promise this page
  makes: the correction is a couple of instructions, an implementation **may** elide it where it can prove
  both operands non-negative, and the reference compiler emits it unconditionally today. `a / 0` and
  `a % 0` raise `DivideByZeroError`, and `INT_MIN / -1` overflows (`OverflowError`); truncating and
  flooring variants are stdlib (deferred).
- **`//` always yields an `int`** — `a // b` is that same Euclidean division, spelled so the reader
  sees an integer whatever the operands are. On two integers it _is_ `/`: the language has **one**
  integer division, and a second rule for negative divisors would be a trap rather than a feature. On
  two `float`s it divides as a double and lands in `int` through the same range check `int(x)` is, so
  `7.5 // 2.0` is `3` and `-7.5 // 2.0` is `-4` with no `int(...)` round trip (`7 // 2.0` is the same —
  the untyped `7` adopts `float` from its operand). `/` is unchanged and
  stays type-driven — `int / int` is an `int`, `float / float` is a `float` — because an already-typed
  `int` value never becomes a `float` implicitly (see "Numeric literals" below). `//` does **not**
  open a comment — a Zerg comment starts with `#`.

### Typed positions

Several rules below are about **a value meeting a declared type** — what fits, what a literal adopts,
what is refused. They all need the same answer to one question, so it is given once, here, and each of
them refers to it: **a typed position** is a place where the language already knows what type is wanted.

They are these, and the list is **exhaustive**:

| position                      | example                       |
| ----------------------------- | ----------------------------- |
| a typed binding               | `x: byte = e`                 |
| an assignment                 | `x = e` where `x` is declared |
| a `return`                    | `return e`                    |
| an argument                   | `f(e)`                        |
| a parameter's default         | `fn f(x: byte = e)`           |
| a field's default             | `struct P { x: byte = e }`    |
| a struct literal's field      | `P(e)`                        |
| an enum variant's payload     | `Shape.Line(e)`               |
| a list literal's element      | `xs: list[byte] = [e]`        |
| a map literal's key and value | `{e: e}`                      |
| a map write                   | `m[k] = e`                    |
| a container method's argument | `xs.append(e)`                |
| a channel send                | `ch <- e`, and a `select` arm |
| a `??` fallback               | `x ?? e`                      |
| the other operand             | `a + e`                       |

A position is **structural**, not syntactic: it is what the expression IS to the construct around it, not
how it is written. **Grouping parentheses are not a position** — `(e)` is the same position `e` was —
which is what keeps a rule stated over positions from being defeated by typing more brackets.

**A position may wrap a value; it never converts one.** What a position builds around a value is a
carrier (next) or a spec's box ([Specs & Generics](specs.md)) — the value inside keeps its type. One
that does not fit its position is refused, and the fix is the **written** conversion, `T(x)`
(Type Conversion, below).

**A carrier does not end a position — it moves it one level in.** Where the declared type is a `T?`, a
`Result[T]` or an `Either[X, Y]`, what meets a value is the **payload**, and the payload is the same
position: `x: int? = e` puts `e` at the binding's position against `int`, and `return Either.Left(e)` puts it at
the `return`'s. Every rule below reads `T` there, never the wrapper.

The list grew one silent miscompile at a time — each position the compiler had not yet been told about
lowered a value into a type it did not fit, the carrier cases included (`x: float? = i` printed `5`;
`Left(300)` into a `Result[byte]` truncated in silence). The list is the contract: a new syntactic form
owes an answer to "is this a typed position", and the answer belongs here. Each position now refuses a
value of another type, and names the place it refused.

**A literal that does not fit is refused at every one of them, the other operand included.** `b: byte = 1`
followed by `b + 300` is a compile error: `300` is not a value of `byte`, so it does not adopt, and what
is left is a `byte` beside an `int` — two types, no expression. It used to retype the whole expression to
`int` and write `301`, which made the operand slot the one position where a literal escaped the range it
was supposed to be measured against.

### Where a type flows in — the four carve-outs

Types are worked out **bottom-up**: an expression's type comes from its parts. Four carve-outs, and
**only** these four, let a declared type flow the other way — into an expression that cannot speak for
itself:

- **(a) a literal's type.** An **untyped literal** adopts the type of the position it lands in, and is
  computed in it (Numeric literals, below).
- **(b) a composite's type.** A **composite literal with nothing to speak for it** — `[]`, `{:}`, and the
  fill form `[v; N]` choosing between a `list` and a `[T; N]` array. An empty `{:}` is built at the type of
  the typed position it lands in. A place that is not one gives it nothing — a branch of an `if` or a
  `match`, a tuple's element, an element of `x := [{:}]`, the operand of `print` — and it is refused
  there: _E3034 this expression gives the empty map `{:}`, which has no type of its own_, unless a declared
  type around it reports the mismatch first.
- **(c) a closure's parameter types.** A closure's **omitted `: type`**, taken from the function type it
  is checked against; one that never meets an expected type is an error.
- **(d) a carrier's payload type.** A value, an `Err` or `nil` entering a `T?`, `Result[T]` or
  `Either[X, Y]` — the payload is the same position, one level in.

A **value generic** is not a fifth: a function's `N` is inferred **from** an argument's type
(`fn sum[N: int](xs: [int; N])`), which runs the same direction as everything else here.

**Four, and only four**, is checked rather than asserted: `make layering` holds the seed's bidirectional
checker to exactly this list — every node kind it pushes a wanted type into, and no other — and holds
`zerg`'s inference family to taking no wanted type at all. A fifth carve-out cannot be added without the
gate naming it.

Conversion is **not a fifth carve-out**: each of these decides a type the expression **does not have
yet**, where a conversion changes one it already has.

### Numeric literals

A numeric literal is **untyped** — it adopts the type its **position** demands, at any of the typed
positions above — checked **at compile time**.
Unconstrained, an integer literal defaults to `int` and a fractional/exponent literal (`1.0`, `1e3`) to
`float`; the non-decimal bases `0x…` / `0o…` / `0b…` are ordinary integer literals.

- A literal that **does not fit** its required type is a **compile error** (`byte = 300`, `uint = -1`, an
  `int` literal past i64) — never a runtime overflow. It is the constant twin of the
  written conversion (`byte(300)`, [Type Conversion](#into--an-ordinary-conversion-spec)): the target's
  type is known, the value is known, so the answer is known now.

- **A typed `float` context accepts an untyped integer literal — and only a literal**: `x: float = 1`
  is legal (the literal adopts), while `x: float = i` for an `int` value is a **conversion** and is
  written — `x: float = float(i)`. A fractional or exponent literal (`1.0`, `1e3`) is a `float` from
  the start and never an `int`.

- **A literal adopts where a value converts, and the two are worth telling apart.** `b: byte = 5` writes a
  byte with no conversion at all; `b: byte = n` for an `int` value is a **conversion**, and a conversion is
  written: `b: byte = byte(n)`, which may raise `OverflowError` at run time. Adoption settles at compile
  time; a written conversion runs.

  An adoption away from the literal's default is a **lint** finding (`L502`) — `1.5 + 1` is reported and
  `1.5 + 1.0` is not — because the reader of `xs: list[byte] = [1, 2]` should be able to see bytes on the
  page rather than infer them from the declaration. It is advisory, not a rule of the language. The finding
  names each literal and hands over the spelling that shows it — `1.0` for a `float`, `byte(1)` where the
  type has no literal form of its own.

- **An expression of literals is a literal.** Nothing in `100 + 100` has a type of its own, so the whole
  of it adopts: `x: byte = 100 + 100` is byte arithmetic answering `200`. Each part is measured against
  the target **before** the operator runs — `x: byte = 300 - 100` is refused, naming the `300`, not the
  `200` it would come to — and the arithmetic that follows is the target's own, so `x: byte = 200 + 100`
  is refused too. A `float` target makes the operators float operators: **`x: float = 1 / 2` is `0.5`**,
  because both literals are floats before the `/` runs.

  A division by a constant `0` is a compile error wherever it is written, reachable or not — the same
  argument as a literal that does not fit, at the one operator that fails without any type being wrong.

- **The bound is the position's.** An integer literal is measured against `int` where nothing asks for
  anything else, and against `uint` where a `uint` position does — so `u: uint = 18446744073709551615` is
  that value and not an error, while `x := 18446744073709551615` and `int(18446744073709551615)` are still
  refused. A literal past **both** bounds is a compile error whatever the position: it is not a number this
  machine holds.

## User-Defined Types

Declare your own **product types** (`struct`) and **sum types** (`enum`), each generic over `[...]`.

**A declared type's name is an ordinary identifier** ([GRAMMAR#type-ident](../../GRAMMAR)): a name does
not decide what a thing is. What makes `Point` a type is the `struct Point` that declared it, and what
makes `point` one is a `struct point`; `struct _Box` is a type for the same reason. PascalCase for types
is a **convention** this library follows and the compiler does not enforce.

`Point(1, 2)` constructs and `point(1, 2)` calls because of what each name was **declared** as, not how
it is spelled — the two share one namespace, so declaring `struct Fine` and `fn Fine` together is an
error naming both, and at most one meaning of a name is ever in scope. A call to a name nothing declares
is an undefined name (`E4016`); a call to a declared type that is not a `struct` says which kind it is
(`E4064`).

Until 0.2.0 the first letter WAS the rule, and it cost more than it bought: `fn Fine` was a legal
declaration that could not be called, a type could not be named `_Box` for the accident that `_` has no
case at all, and `point(1, 2)` was refused by naming a type the program had never written.

**Visibility (`pub`)** — every declaration (a type, a field, a function) is **private to its module
by default**; prefix it with `pub` to export it for use elsewhere. Mutability is a separate axis and
is **not** declared here: it belongs to the **instance** (the binding; see [Values & Memory](memory.md)), never to
a field or type. What a module and a package are — and how visibility, coherence, and the program
entry point work across them — is the [Modules, Packages & Programs](../runtime/package.md) reference.

```text
struct Node {
    value: int
    next:  Node?            # self-referential — auto-boxed (see Values & Memory)
}

enum Either[X, Y] {         # generic sum type
    Left(X)
    Right(Y)
}
```

A generic **`enum`** is built, one specialization per application, and a recursive one needs no pointer:
`enum Tree[T] { Leaf; Node(T, Tree[T], Tree[T]) }` auto-boxes its own slot the way any recursive type does.
A variant solves the parameters it **mentions** and the position supplies the rest — `Either.Left(1)` says
nothing about `Y`, so it is written where the type is, and a construction with no position is _E3156_.
With `enum Two[A, B] { L(A); R(B) }` and a struct `P`, a list or map literal of such variants joins what
its elements solve: `[Two.L(P(1)), Two.R(2)]` is a `list[Two[P, int]]`. The elements must agree, in any
order: once every parameter is solved, an element that answers one differently is _E3036_, naming the
payload, and `[Two.L(P(1)), Two.L(3)]`, which solves no `B`, is _E3156_. A tuple is not joined, so
`[(1, Two.L(P(1))), (2, Two.R(2))]` is _E3156_. Like a plain enum's, a generic enum's variant is named
through its enum: a bare `L(1)` is _E3079_.

A generic **`struct`** is built. The declaration is a **template**, and an application (`Box[int]`) is an
ordinary type under that name. A construction **solves its own parameters from the arguments**, which is
[Type System](type-system.md)'s rule for a call and a construction is one: `Box(7)` is a `Box[int]`
wherever it is written, and `b: Box[str] = Box(1)` solves `Box[int]` and is refused at the **binding** —
the same two steps `x: float = id(5)` takes. What a use can still get wrong is refused on its own terms:
the wrong number of arguments (`E4093`) and the template named without them (`E4094`).

A parameter no field's type mentions — a **phantom**, such as `C` in `struct List[C, T] { pub items: list[T] }`
— is the one the arguments cannot solve, so it comes from the **position**, as a generic `fn` call's result
does: `n: List[U32, int] = List([1, 2])` solves `T` from the argument and takes `C` from the binding. A `return`
and an argument whose parameter mentions none of its callee's type parameters are positions too. The arguments
solve first, and the position fills only what they left open. A construction with no position, such as
`b := List([1, 2])`, is _E4095_. Outside the declaring file, a type that implements `New` is built through it,
and its parameters are written on the type: `List[U32, int].new(xs)`.

A type parameter is carried **through** an application: `fn get[T](b: Box[T])` and a template whose field
names another (`struct Wrap[T] { inner: Box[T] }`) both specialize, and the type each produces is declared
where whoever spells it can see it.

**Recursive and self-referential types** work directly — a `struct Node { next: Node? }`, an
`enum Expr { Num(int); Add(Expr, Expr) }` — with **no pointer**: the compiler auto-boxes the self-referential
slot behind a refcounted cell, so such a value copies **by reference** (refcount-shared), not by deep clone.
How deep such a value can be freed, copied, compared and printed is the [Values & Memory](memory.md) reference's.

`Either`, `Result[T]`, and `T?` aren't special — they're ordinary stdlib types built on `enum`
(see [Null-safety & Errors](../code/errors.md)). An `enum`'s **variants share the type's visibility** — a
`pub enum` exposes every variant, to construct and to `match`; there is no per-variant privacy.

An `enum`'s **discriminant behaves differently for a fieldless enum than for a payload one** — the split
turns on whether _every_ variant is fieldless. A **fieldless** `enum` may give a variant an explicit
`= <discriminant>` — a **compile-time-constant integer**, distinct across variants (an unspecified one is
the previous `+ 1`, counting from `0`) — making it a **C-style integer enum**: `variant = <int>`. It is the
same **compile-time constant** an array length is, so `A = BASE`, `A = 2 + 3` and `A = BASE * 2 - 1` are all
the form and a call is not; one that does not fold is an error **at the variant**. Such an
enum has a **native, C-compatible integer repr** (backing `int` by one default rule, no annotation needed);
the **enum name is a value namespace** — `Color.Green` names the variant and `Color.of(n)` reverses a number
— with `int(v)` **reading** the discriminant and `E.of(n) -> E?` **reversing** it (an unknown `n` yielding
`nil`, never a wrong variant).

The namespace is the **enum's**, and two enums may each declare a `Red`: with `enum Colour { Red; Green }`
and `enum Signal { Amber; Red }`, `Colour.Red` and `Signal.Red` are two different variants that are spelled
alike, each with its own discriminant. A qualified name is resolved **inside the enum it names**, so naming
one the enum does not declare is _E4031 `Apple` is a variant of `Fruit`, not of `Colour`_ — a sentence about
the enum on the line, with a place.

**A bare variant name is not a value**, and the paragraph above is the reason: `c := Red` is _E3079 `Red` is
a variant of `Colour`, and a variant is named through its enum_. Deciding it by what happens to be in scope
would mean that declaring a variant in one file changes what a name in another file means — the argument
[Grammar](../surface/grammar.md) makes for pattern position, which holds identically here. A variant IS the
pair, so the pair is how it is written, in every position. The converse holds too: a variant takes no name from a
binding, so `Red := 7` binds an int, and `Red` and `Red(…)` read that binding while it is in scope; past it, the bare
spelling is _E3079_ again.

The rule is asked of **this file's** enums, because a bare name is this file's
([Modules, Packages & Programs](../runtime/package.md)). A variant another file declares is not reached by a
bare spelling here at all: `Chan(ch)` in a file that declares a struct `Chan` builds that struct, whatever
enum elsewhere in the program has a `Chan`, and a bare name that only another file declares as a variant is an
undefined name — whose finding names the variant through a namespace this file bound that reaches its module,
directly or through a re-export (`far.Remote.Chan`), and names the file that declares it instead when no import
of this file reaches that module or the enum is private. The same holds inside a default, which is its
declaring file's expression wherever it is called, and inside what a decorator expands to. Where two of this
file's enums declare the name, the suggestion names the first of them: it is one of the two spellings that
would work, and the reader is the one who knows which.

No decorator picks another width: the layout decorators were dropped ([Decorators](decorators.md)), and the
serialized/wire form is the `Encode` / `Decode` impl ([Derive](derive.md)), never a decorator.

A **payload** `enum` (any variant carries fields) keeps its **tag opaque and match-only** — no `= 5` is
allowed, and you `match` on the variant, never on a tag. To bind such a variant to a specific integer,
write an **explicit conversion**: a `match` from the variant to the number, and one back that **validates**.
This is _convert by re-construction, never reinterpret_ again — the number is _built_ from the variant, not
the tag's bytes reread — and it absorbs the non-contiguous values, aliases, and versioning a baked-in value
cannot.

A **tuple** — `(int, str)`, its fields reached positionally as `.0`, `.1` — is nothing but an **anonymous
`struct`**: the same product type, spelled without a name for a transient positional bundle (a multiple
return, a `divmod -> (int, int)`). Being anonymous it is the language's **one structurally typed** form —
`(int, str)` is the same type wherever written, while every named `struct` and `enum` stays **nominal**.
It rides the whole product machinery — copy-by-value, and the structural tier by one rule: **a named
type opts in; an unnamed form inherits its parts' opt-ins.** A tuple (and an array) has `Eq` / `Ord` /
`Hash` exactly when **every part** has it — no declaration needed, since an unnamed form has no
declaration point and its parts already opted in (see [Specs & Generics](specs.md)). What it cannot
carry is behavior of its **own** — no inherent methods, no hand-written `spec` impl: reach for a named
`struct` the moment a value wants behavior, a nominal identity, or field names worth reading. A tuple
result is **first-class** — stored, passed, or destructured — so multiple return needs no separate
mechanism ([Pattern matching](../code/control-flow.md)).

`==` and `!=` are that rule built: `(1, "a") == (1, "a")` compares part by part, and a tuple holding a
part with no `Eq` is refused for that part (`E4020`). So are `<` `<=` `>` `>=`: `(1, 2) < (1, 3)` is
`true`, the first part that differs decides, and a part with no `Ord` — a `float`, or a type with an `Eq`
and no `Ord` — is refused for that part (`E3044`). A `list`, a `map` and a `set` have no order.

`Hash` is the same rule: a tuple whose every part has `Hash` is a map key or a set element — `{(1, 2): 3}` —
and one holding a part with none is refused for that part (`E4079` for a `float`, `E4119` for a declared type
with no `Hash`).

> **Destructuring** is built and is the ordinary way to read one — `(a, b) := two()`. The unparenthesized
> `a, b := two()` is not a form: GRAMMAR#bind-target derives the tuple shape with its brackets, so what the
> comma reports is punctuation (_E2005 expected a newline or `;` to separate statements, found `,`_).

**`type X = Y`** defines a **new, distinct type** — not a transparent alias. `X` takes on `Y`'s
representation and implementation (its fields or variants, and its `spec` impls, now with `This` = `X`), yet
is a **separate identity**: `X` and `Y` are **different types even when structurally identical**, and there
is **no cast** between them — you convert by **re-construction** (`X(y)` / `Y(x)`), like any conversion.
**An operator `Y` has, `X` has between two `X`s**, and the result is an `X`: `c + d` on two
`Celsius` is a `Celsius`, `c < d` is a `bool`, `not f` on a `type Flag = bool` is a `bool`. That
is not in tension with the identity — the identity decides what a value may **meet** and an
operator decides what may be **done** with it — and it is what the strong-typedef tool is for.
One `X` beside anything else is refused: `c + 1` needs `Celsius(1)` and `c + i` needs `int(c)`,
because an untyped literal does **not** adopt a named type the way it adopts `Y` itself.

One inheritance is withheld on purpose: `X` does **not** take `Y`'s `Into` impls — what `X` is
convertible to is `X`'s own declaration to make. A
**monomorphic** `type X = Y` **lowers to `Y`** at runtime — the distinctness is **compile-time only**, so a
`Celsius = int` costs nothing (no box, no wrapper) yet a `Celsius` is never an `int` without an explicit
`int(c)` / `Celsius(x)`. A `type` takes **no generics**, and `type Pair[T] = (T, T)` is refused at the `[`
(_E2098_): its root is a scalar, which no type argument reaches, and a parameterized newtype is a generic
`struct`, instantiated per argument with impls of its own. This is the **strong-typedef** tool — a `UserId`
that behaves like an `int` but can never be passed where a plain `int` or a `ProductId` is wanted — and it is
distinct from the single-field-struct **newtype**, which _wraps_ a value behind a new field and fresh impls
rather than reusing the whole shape. The prelude's
**`Result[T]`** and **`T?`** are the compiler-provided, generic form of exactly this over `Either` (built in,
not something a `type` spells, since a `type` takes no generics), which is why they are distinct from each other
and need an explicit `ok_or` / `ok` to cross.

`Y` may itself be a `type X = Y`, to any depth and declared in any order. Over `type Celsius = int`, a
`type Reading = Celsius` is neither a `Celsius` nor an `int`: it computes in the `int` at the root of its
chain, and `int(r)` steps out to that root. A chain that goes round a cycle has no root, and each declaration
on it is _E3159_.

> **[not yet]** The underlying `Y`, or the root of its chain, must be a **scalar**. Anything else is refused by
> name, with a place: _E9042 NotImplemented: `type Name = str` over a non-scalar — this compiler builds a strong
> typedef over a scalar, where the new name costs nothing at runtime; a `str`, a container or a struct underneath
> needs the copy and drop rules to follow the name_. What is missing is exactly that: a name the ownership rules
> follow, which is a question about `drop` and the copy helper rather than about the type layer. The operator half
> above **is** built, over every scalar the language has, and so is a `spec` impl written on `X` itself; what `X`
> does not do is inherit an impl written on `Y`.

## Construction & encapsulation

The one primitive for building a value is the **struct literal** — it names every field, so it is
usable only where every field is visible. A "constructor" is not a separate feature: it is an ordinary
(usually `pub`) associated function that returns a literal, which runs inside the type's module and can
establish the type's invariant at the moment of construction. What makes a `fn` in an inherent `impl` an
associated function rather than a method is its **body**: [`GRAMMAR#impl-decl`](../../GRAMMAR) draws the
line at `this` — a `fn` that does not use it takes no receiver and is reached through the **type**,
`User.from_id(…)` — and, named without a call, `User.from_id` is that function as a
[value](../code/functions.md). A **private field is one an outsider never
names**: it must carry a default (below), so an outside construction leaves it off and the declaration
decides its value. Making the literal itself unavailable outside the module is what the `#[sealed]`
decorator does: the declaring file still writes `T(…)`, and a construction anywhere else is _E3165_, so an
outsider builds one through a public associated fn ([Decorators](decorators.md)).

### Field defaults

A field may declare a **default** — `h: int = 4` — and the default is what lets that field's
constructor argument be **omitted**: `Box(1)` on a `Box(w, h)` builds the same value `Box(1, 4)` does.
It is the rule a [function parameter's default](../code/functions.md) already follows, at the field-wise
constructor, and it follows it in both directions: the backfill runs from the end of the written
arguments, so a default makes **that** field optional and not the ones before it, and a default is
evaluated **per construction** rather than once at the declaration — an expression in it (a call, a sum
over module constants) runs again for every construction that omits the field.

A default may read the **earlier fields** of the same struct, as a parameter default reads the earlier
parameters: `struct P { pub a: int; pub b: int = a * 2 }` makes `P(3).b` 6. It reads the value **this
construction** gave the field — written, skipped by a name, or itself defaulted — so the field's name
hides a module constant of the same name, and no binding of the constructing code is visible to it.
Reading the field ITSELF, or one written AFTER it, is an error: evaluation is left to right, so neither
has a value to read in any order — _E4080 the default on field `a` of `P` reads the field `a`, which is
not an EARLIER field_.

There are **no zero values**. A non-optional field with no default is therefore **required** at
construction, and a construction short of one is an error naming the field. The **one implicit default**
is `nil` for a `T?` field, its natural absent state — a `T?` is omittable with no `=` written.

The two halves meet at visibility: a **non-`pub` field is module-private, and must carry a default**. The
field-wise constructor is public, so a required field is one every construction has to supply a value for
— and an outsider cannot supply a value for a field it may not read. A private field with no default is
rejected at the field's own declaration (`E4045`), naming the field.

Field visibility is a **single knob covering read and write together** — a `pub` field is readable
and, given a `mut` binding, writable; a private field is neither, and naming one from another module is
a compile error in both directions, reported with a place (see
[Modules, Packages & Programs](../runtime/package.md)). There is
no separate "public read, private write" axis; finer control is expressed with methods.

Copy-by-value reframes what a writable `pub` field means: writing one only ever changes the holder's
**own copy**, never anyone else's value (there is no aliasing). So a `pub` mutable field is not a
shared-mutation hazard. The reason to keep a field private is not to stop others changing your value —
copy already does — but to **protect an invariant**: only the type's own methods may change the field,
so every value of the type stays valid. A plain data type with no invariant can expose its fields
freely; a type that must stay valid keeps them private and offers:

- **read** — a `pub` getter method returning a copy of the field (cheap under copy-by-value);
- **change** — a `pub mut fn` mutator (its receiver is `This`, mutated in place — `this` is not a
  parameter), which re-establishes the invariant.

To build a value that is an existing one with a few fields changed, call the constructor with the new
field and copy the rest explicitly — `Foo(age: 2, name: base.name)` produces a **new** value, leaving
`base` untouched — for a type whose fields are visible, or a `with`-style method returning a new instance
for an opaque type. A spread / `..base` shorthand that would copy the untouched fields for you is **not
yet in the grammar** — it is a separate open design question, not sugar you can write today. Zerg has
**no mutating builder or cascade**: it would work only for public-field types (where the constructor call
already says everything), could not touch a private field, and would drag a value through invalid
intermediate states — against immutable-by-default and valid-at-construction.

## Type Conversion

Zerg **converts by re-construction, never by reinterpretation** — a conversion `T(x)` _builds a new `T`_
from `x`'s value, the way a constructor does; there is **no C-style cast** that views one type's bytes as
another (a `reinterpret`), and none is offered. The three type operations stay cleanly apart: **build** a
new value (`T(x)`, here), **test** a value's identity (`x is T` → `bool`, [Type tests](specs.md) — an
error kind from the tag it carries, a boxed value from the witness table it was boxed against, every other
name as a compile-time constant on the operand's own type), and **never** reinterpret one type's
storage as another.

Conversion is **explicit by default** — an `int` isn't a `bool`; build one with a constructor-style call
(`bool(8)`, `int(c)`). `bool(x)` on a number answers `x != 0` — the question truthiness would have asked
is spelled, so it never enters a condition unwritten. Primitive conversions are **compiler built-in**; a
user type cannot add one to a primitive.

**Narrowing a primitive** can lose the value, so it is checked like arithmetic:

- An integer conversion whose value **does not fit** the target raises (`OverflowError`) — `byte(300)`,
  `uint(-5)`, `int(u)` for a `uint` past i64. The **checked** form is `byte.new(x)` → `Result` (`New`, below); to
  **truncate** to the low bits, mask first — `byte(x & 0xFF)` always fits, so it never raises. Saturating
  is deferred.
- **`float` → integer** drops the fractional part (`int(3.7)` is `3` — the intent, not a bug) but raises
  when the integer part is **out of range** or the float is `NaN` / `±Inf`.

### `Into` — an ordinary conversion spec

A conversion is **written**. `T(x)` converts between the scalars; a user type converts through a
constructor or a named function; and nothing converts on its own — **a position wraps a value; it never
converts one** (Typed positions, above). `Into` is not a mechanism the language runs for you: it is the
**spec that names "convertible"**, so generic code can ask for the capability —

```text
spec Into[T] {
    fn into() -> T
}
```

- **A type opts in** by implementing it. **No built-in type does**, and the two reasons are separate.
  Between numbers the conversion is written `T(x)` — that is the whole of the rule above, and an
  `.into()` beside it would need the position to say which target it meant, which
  [Type System](type-system.md) forbids in the same breath. And to text there is nothing to opt into:
  `display` is a built-in value **rendering** rather than a spec ([Format](../runtime/format.md)), so
  a generic that wants text needs **no bound at all**. That is a fact about `display` not being a spec, and
  not a promise that every value renders. (A **composite** renders structurally — `str(P(7))` is
  `P(x: 7)` — and so does a generic once monomorphized. A **channel**, a **function value** and **nil** never render — see
  [Format](../runtime/format.md). The no-bound rule is what holds; the rendering behind it is not universal.)
- **What is left is the conversion the language does not have**: `impl Into[Meters] for Feet`, called
  as the written `x.into()`. `into` on a built-in is refused by name, and says what to write instead.
- **Generic code bounds on it** — `fn f[T: Into[Meters]](x: T)` may call `x.into()`, the target fixed
  by the bound. The **arguments are part of the bound**: a type implementing `Into[Feet]` does not
  meet `Into[Meters]`.
- **One step, never chained** — `X → Y` and `Y → Z` do not give you `X → Z`. Write two steps, or
  declare `X → Z` yourself.

A **super-spec** carries its arguments too: `spec Keyed: Into[str]` says `Keyed` extends `Into` **at**
`str`, so what an `impl Keyed` owes is `Into`'s signatures with `str` where `Into`'s own parameter stands.
A bound's arguments are MATCHED against an impl's; a super's are **substituted** into the named spec's
parameters, which is a different thing done in a different place. (`Eq` takes no parameter, so the
super-spec [Specs & Generics](specs.md) writes for `Ord` is the bare `spec Ord: Eq`.)

**An operator's operands must already be one type.** An untyped literal adopts the other operand — the
_other operand_ position, above — so `1.5 + 1` is two `float`s. Two **typed** operands of different
types are a compile error, whatever the pair: `i + f` and `i + u` are the same mistake with the same
fix, a written cast on one side — `float(i) + f`, `int(u) + i`. One rule for every pair; nothing is
promoted, and no target is ever pushed down into an expression.

**The conversions `T(x)` accepts** are these, and no others. They are not `Into` impls and never were
one: `T(x)` is a built-in form, and this is the list of pairs it has an answer for.

| from    | to                               | can raise   | note                                                    |
| ------- | -------------------------------- | ----------- | ------------------------------------------------------- |
| `byte`  | `int`                            | no          | every byte is an int                                    |
| `rune`  | `int`                            | no          | every code point is an int                              |
| `int`   | `float`                          | no          | never fails; may lose precision past 2^53               |
| `int`   | `byte`                           | yes         | out of range → `OverflowError`                          |
| `int`   | `rune`                           | yes         | not a code point → `OverflowError`                      |
| `int`   | `uint`                           | yes         | negative → `OverflowError`                              |
| `uint`  | `int`                            | yes         | past the signed maximum → `OverflowError`               |
| `str`   | `int` / `uint` / `float`         | yes         | **parses** the text — `ValueError` / `OverflowError`    |
| `float` | `int` / `byte` / `uint` / `rune` | **refused** | `E3090` — dropping a fraction is a decision; use a verb |

**The table's shape is a hub, and the hub is `int`.** Every accepted pair has `int` on one side, which
is the one-step rule stated as a picture. So a pair that is not on it is not a conversion this language
has, and there are exactly two ways to be off it.

**`byte → float` is absent** because it would be `byte → int → float`, and one step is what a conversion
is: write the two, `float(int(b))`. Every missing pair between two numbers is that same sentence with
other names in it — `byte → rune`, `byte → uint`, `rune → uint` — and each is `E3091`, which prints the
two steps it wants.

**A `float` SOURCE is absent for a different reason**, and it is the only asymmetry here: dropping a
fraction is not a missing step but a **decision**, and four answers are defensible. So the language
declines to make it and the program spells it with a verb — `math.trunc`, `math.floor`, `math.ceil` or
`math.round`, each of which answers an `int` and is therefore the whole conversion rather than half of
one — or takes it with `//`, the division that lands in an `int` already. `int(x)` on a float is `E3090`,
and it names the verb to write; a narrower target is the verb and then the conversion,
`byte(math.trunc(x))`. A magnitude no `int` holds raises `OverflowError`, like every other conversion
that can fail (see [Standard Library](../runtime/stdlib.md)).

**`bool(x)` and `str(x)` are not on this table**, which is why the row above names four targets and not
every one. Neither is a conversion in this sense: `bool(3.5)` is the zero test above, answering `true`,
and `str(x)` renders a value through `display` — a rendering the language gives rather than a spec a type
implements, and not one every value has ([Format](../runtime/format.md)). A fraction is not dropped by
either, so neither has a decision to make.

`int("42")` is on the table as its own row because it is a different operation wearing the same
spelling: it **parses** the number's text rather than re-constructing a value, and only `int`, `uint`
and `float` do it (see [Built-in Functions](../runtime/builtins.md)).

**A conversion the compiler can carry out is carried out.** `byte(300)` is well-formed — and then fails
as a **constant**: the value is known, the conversion is known to raise, and it is reported at compile
time rather than left to run. Reachability does not enter into it; `if false { b := byte(300) }` is the
same error.

**"Known" is one notion, and it is the const-expr.** A literal, a binding whose initializer is one, a
`const`, and the operators over any of them: `300`, `200 + 100`, `big` for `big := 300`, `N` and `N * 3`
for `const N := 100`. It is the same notion a fill count `[v; N]` requires, and deliberately so — one
sentence in this document with two readings is how a language grows two answers to one question.

**It stops at a call, and at a `mut` binding.** `byte(f(300))` raises where it runs, for an ordinary `f`
and a generic one alike: a call is not a constant form, which the enum-discriminant rule above says in
the same words. A `mut` binding is excluded for a reason of its own: it can be written between the binding
and the conversion, so what it holds there is not what it holds here.

**The two positions differ in what they DO with an unknown value, not in what counts as one.** A fill
count must have a number, so it is refused (`E4040`); a conversion of a value is an ordinary conversion, so
it is checked where it runs.

**It survives monomorphization.** A generic body is checked as its **specialization** — `y: T = 300` in
`fn hold[T](v: T)` called with a `byte` is refused, naming the byte — because substitution happens before
the constant rule runs, not after it. The type argument is what makes the range question askable, and it
is known by then.

A type may carry **several**, and that follows from the identity rather than being a rule of its own: a
parameterized spec's arguments are folded into the (type, spec) pair ([Specs & Generics](specs.md)), so
`impl Into[Meters] for Feet` and `impl Into[Yards] for Feet` are two canonical implementations and not one
type declaring `into` twice.

What a bare `x.into()` then means is fixed by the **bound**, exactly as the third bullet above says: inside
`fn f[T: Into[Meters]](x: T)` the call resolves to that impl. Outside one there is no such fact to read, and
a call on a type carrying several is _E3154 `into` on a Feet is declared by more than one spec
implementation, and this call says which by nothing_ — refused rather than answered by declaration order,
which would make the result depend on which file was loaded first.

A value, an `Err`, or `nil` entering an `Either` at a typed position is the **wrap** rule at work, not a
conversion (see [Null-safety & Errors](../code/errors.md)): the carrier is built around the value, which
keeps its type inside — still a build, never a reinterpret.

### `New` — the checked constructor

`T(x)` builds a `T` or **aborts**; `T.new(x)` asks the same question and **answers** it, as a `Result[T]`. The
spec is the language's own, so no program declares it:

```zerg
spec New[A] {
    fn This.new(a: A) -> Result[This]
}
```

- **A scalar's `new` is its conversion, guarded.** `int.new(s)` is `guard { int(s) }`, and the parser reads it
  that way. So it accepts exactly the pairs the table above accepts, and its `Right` carries the kind the abort
  would have: `int.new("zz")` is a `ValueError`, `byte.new(n)` with `n` holding 300 and `uint.new(n)` with `n`
  holding -1 are `OverflowError`s, and none of them aborts. A **constant** argument is the constant rule above:
  `byte.new(300)` is _E3029_ at compile time, as `byte(300)` is. `str.new(x)` and `bool.new(x)` are the guarded
  `str(x)` and `bool(x)`.
- **It is built in and closed.** `impl New[str] for int` is _E3170_, because `int.new(…)` would never reach it.
  A scalar therefore meets no `New[A]` bound, just as no built-in type implements `Into`.
- **A declared type opts in** by implementing it, and `new` is where it validates: it answers `Right(err)` for
  an input it refuses.
- **`T(a)` is then `T.new(a)!`** outside the file that declares `T`. One positional value builds through
  `new`, and an `Err` it answers is raised unchanged, so `guard { T(a) }` answers the same `Err` that
  `T.new(a)` does.
- **Implementing `New` seals the field-wise constructor**, as `#[sealed]` does ([Decorators](decorators.md)).
  Inside the declaring file `T(…)` is still field-wise, which is what `new`'s own body builds its answer with;
  outside it, any other shape — two values, a named argument — is _E3165_.
- **A call resolves one `new`.** A type implementing both `New[str]` and `New[int]` declares `new` twice, so
  `T.new(x)` outside a bound is _E3154_, as for any associated fn two impls declare — and `T(x)` with it.

- **A generic type is no different.** `impl[T] New[list[T]] for Span[T]` makes `Span([1, 9])` outside its file
  `Span.new([1, 9])!`, and the impl's `T` is solved from the value as a bare-type associated fn's is
  ([Specs & Generics](specs.md)): this one is `Span[int]`'s `new`.

`zerg fmt` writes `guard { int(s) }` as `int.new(s)` (`F411`, [Formatter](../tooling/fmt.md)). It leaves a
declared type's `guard { T(x) }` alone: whether `T` implements `New`, and whether the line sits in `T`'s own
file, are facts a token pass does not have. `zerg desugar` **declines** to write `T(a)` as `T.new(a)!` for the
same reason, and that is the decision, not a gap ([Desugar](../tooling/desugar.md)): the rule stays the
compiler's lowering, and a pass that guessed would rewrite a plain construction into a call that does not exist.
