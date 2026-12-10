# Zerg Derive & Default Behavior

Two ways a type can pick up an implementation without its author spelling out every method — and the
firm line between them. This builds on **[Specs & Generics](specs.md)**. Also in
[繁體中文](derive.zh-TW.md).

## Two sources of "free" behavior

A type can be handed an implementation it didn't hand-write in **two** distinct ways, and Zerg keeps
them strictly apart:

| Source                      | Who writes it       | May read fields? | Input it works from    | User-definable? |
| --------------------------- | ------------------- | ---------------- | ---------------------- | --------------- |
| **behavioral default body** | the **spec** author | **no**           | `this` and its methods | **yes**         |
| **concrete impl**           | the **type** owner  | yes              | the type's own fields  | yes (by hand)   |
| **structural derive**       | the **compiler**    | yes (privileged) | the type's structure   | **no**          |

The concrete impl is the manual baseline — ordinary module-local code that can of course read its own
fields. The other two are the "free" tiers, and the rest of this note is about the line between them.

## The invariant: specs are field-blind

A `spec` — both its **required** signatures and its **provided** default bodies — sees a value only
through **`this`** and the methods its interface (and other specs') expose. It **never reads a field**.

Reading a value's **structure** — its fields, its variants — is a **compiler privilege**, not a
language-level capability. Nothing written as a `spec` can do it. This keeps three things intact at once:

- **abstraction stays independent of representation** — a bound `T: X` exposes behavior, never layout;
- **spec code carries no structural `match`** — no destructuring a struct or switching on a variant to
  provide a method, so specs stay small and general-purpose;
- **there is one place structure is read** — the compiler — so "who can see the fields?" has a single,
  auditable answer.

## Behavioral default — the spec's own, and user-definable

A provided method is a **default body written over other methods on `this`**, never over fields (the
invariant above). It lets a spec expose many methods from a small required core; an implementer
**inherits** them or **overrides** one. Every user spec can carry these — this is the **extensible**
tier.

```zerg
spec Summable {
 fn zero() -> This                       # required
 fn add(other: This) -> This             # required

 fn sum(items: list[This]) -> This {     # provided — reads only methods, no fields, no match
  mut acc := this.zero()
  for x in items {
   acc = acc.add(x)
  }
  return acc
 }
}

struct Cents {
 pub v: int
}

impl Summable for Cents {
 fn zero() -> Cents {
  return Cents(0)
 }

 fn add(other: Cents) -> Cents {
  return Cents(this.v + other.v)
 }
}

fn main() {
 print Cents(0).sum([Cents(1), Cents(2), Cents(3)]).v
}
```

Implement `zero` and `add`; `sum` comes free. This derives **behavior from behavior** and touches no
structure, so it obeys field-blindness and is fully user-definable — the answer to "how do I define my
own reusable default?"

## Structural derive — the compiler's privilege, and closed

`#[derive(X)]` asks the **compiler** to generate the canonical `(T, X)` implementation by **reading
T's structure** — a product **field-by-field**, a sum **variant-by-variant**, recursing into each
field's own `X`. It's **not** sugar for an empty impl inheriting a default body: a spec has no
structural default (it's field-blind), so `derive` is a compiler **code generator keyed on a blessed
spec**, distinct from both tiers above.

**Why a user can't define a new structural derive.** Generating an impl from structure needs code that
**reads structure**. Such code can only be:

- a **spec / default body** — forbidden by field-blindness, or
- a **macro** — Zerg has none, by design, or
- the **compiler** — which is not user-authored.

So a user-defined structural derive is impossible **by construction**, not by omission. The derivable
set is **fixed and compiler-owned**; a user spec is never in it — _E4024 cannot derive `Show`: on a struct
the derivable specs are compiler-owned, and a `spec` you write is never one of them … write
`impl Show for P` instead_. The extensible tier is the behavioral default above; the structural tier is
closed.

## Delegating derive — on an `enum`, for any spec

`#[derive(S)]` on an **enum** is a different rule from the one above, and the difference is where the
generated code comes from. On a struct it is read out of the type's **structure**, which is why that
half is a closed set of compiler-owned specs. On an enum it is **delegation** — each arm hands the call
to the payload, which already implements `S` — and that rewrite is mechanical for **any** spec at all,
including one you wrote.

```text
#[derive(Show)]
enum Shape {
    Circle(C)
    Square(S)
}

# is the impl you would otherwise write, and extend by hand on every new variant:
impl Show for Shape {
    fn show() -> str {
        return match this {
            Shape.Circle(v) => v.show()
            Shape.Square(v) => v.show()
        }
    }
}
```

Adding a variant regenerates the delegation, which is the point of deriving it.

Two shapes are **refused**, and both for the same reason — the rewrite does not exist:

- a method taking a **`This`** (`fn same(o: This) -> bool`) would have to match the _other_ argument
  too, and nothing says the two arms agree;
- a variant that carries **no value** has nothing to delegate to.

## The derivable specs

The blessed set — each with a canonical structural reading the compiler owns. Every one is **opt-in**
via `derive`; there is **no auto-derived equality** and no implicit `Object` spec. **`Eq`**, **`From`**,
**`Ord`**, **`Hash`**, **`Encode`** and **`Decode`** are built; the last two are the `codec` module's
specs, so a file that derives one imports it.

A derive on a **generic** target derives for every instantiation of it: `#[derive(Eq)] struct Box[T]` is
one implementation written with the type's own parameters, materialized per instantiation the way any
`impl[T]` is ([Specs & Generics](specs.md)). It reads the structure once and the answer follows the
argument — `Box[int]` compares its `int` and `Box[str]` its `str`. Each parameter is bounded by the spec,
`impl[T: Eq] Eq for Box[T]`, since the body asks it of a value of one: `Box[N]` with `N` lacking `Eq`, or
`Box[Box[N]]`, has no `Eq`, and the `==` asking for one is refused where it is written (_E4010_).

**`From`** is the one whose reading is not the type's own structure but a variant's: on an `enum` it
generates the conversion each variant implies, `impl Into[E] for P` per single-payload variant, so a
layer's error becomes the caller's with `e.into()` rather than a `match` written per variant. It is the
wrapping this language chose to cost — there is no open error downcast, and a per-layer error enum is the
answer taken instead. The conversion is still WRITTEN: a position never converts, so `?` does not lift an
error by itself. A variant carrying nothing implies no conversion and is skipped; two variants carrying
one type would give it two conversions and are refused (_E4091_), since a type has one `Into` per
destination.

**There is no `#[derive(Reflect)]`, and the threshold for one is a caller.** A per-type constant
describing a type's fields and their types is derivable — the knowledge is the compiler's already — but
nothing yet needs a general description that `Encode` / `Decode` do not answer more directly. The case for
one is that a description several derives share is cheaper than several derives that each read structure;
until a caller exists, that is a saving with nobody to save.

`#[derive(Eq)]` and `#[derive(Ord)]` on a **payload** `enum` match the tag **and** the payload on both
sides at once: an arm per variant, and inside it a second `match` on the other operand. Equality answers
`false` where the tags differ; the order answers by **declaration order**, which is written out as a
literal per pair — the tag of an enum whose variants carry values is opaque and match-only (`E4006`), so
there is no discriminant to subtract.

| Spec     | Structural rule                               | Requires (each field) | Excludes           |
| -------- | --------------------------------------------- | --------------------- | ------------------ |
| `Eq`     | `eq`/`ne` (`==` / `!=`) per field             | `Eq`                  | `chan`/`Ref`/`fn`  |
| `Ord`    | lexicographic by field, then by variant order | `Eq` and `Ord`        | any `float` field  |
| `Hash`   | mix field / tag hashes (`equal ⇒ same hash`)  | `Hash`                | any `float` field  |
| `Encode` | product per field; sum: tag then payload      | `Encode`              | a form with no row |
| `Decode` | rebuild per field / from tag + payload        | `Decode`              | a form with no row |

`Eq` is the sole source of `==` / `!=` on a `struct` or `enum`, and `Ord` is the sole source of
`<` `<=` `>` `>=`: a type with neither the derive nor a hand-written impl **cannot** be compared — that is
a compile error, not a silent structural default. `Ord` requires `Eq` (the super-spec `spec Ord: Eq`), so
`#[derive(Ord)]` obliges you to derive — or hand-write — `Eq` as well, and a derive without it is refused
where the decorator is written (`E4099`). A `float` field or payload is refused the same way (`E4098`), through
a `type` name too: `NaN` is neither less than, equal to nor greater than anything, so no order over one is total.

`Hash` requires a single method, `fn hash() -> uint` ([Specs & Generics](specs.md)), and the derive
writes it as a fold: a product mixes each field's own hash in declaration order, and a sum mixes its
payload into a start that is the variant's position, so two variants carrying equal payloads still differ.
An integer, a `bool` and a `str` field hash as an `int` and a `str` key do; a declared field calls its own
`hash()`. Two values a derived `Eq` calls equal therefore fold the same numbers and answer the same
`uint`. `Hash` does not require `Eq` — `spec Hash` names no super-spec — but a `map` key and a `set`
element need both, and a declared type missing either is refused there (`E4119`). A `float` field is
refused at the decorator (`E4117`), and so is a field whose type has no `Hash` to mix (`E4118`).

> **[not yet]** A field whose `Hash` the chapters promise and this compiler has not built — a `list`, a
> tuple, an optional, a typedef or a type parameter — is _E9119 NotImplemented: `#[derive(Hash)]` on
> `P`: the field `xs` is a `list[int]`_.

`Ord` requires a single method, `less`. The other three orderings are written out of it at the operator
rather than required of an implementer — and each operand appears once, `a <= b` lowering to
`not (b < a)` rather than to `a < b or a == b`, so a call on either side runs once. The operands still run left
to right, whichever way the lowering asks `less`.

A field that fails the requirement makes the derive a **compile error naming that field**, never a
silent skip — `#[derive(Ord)]` on a `T` with a `float` field is rejected exactly as the hand-written rule in
[Specs & Generics](specs.md) demands (a `float` has no total order; author it by hand with a
canonical `±0.0` and `NaN` at an end).

Cross-cutting cases fall out of the existing memory model, no new rule:

- **Recursive / self-referential** (auto-boxed) types derive fine — the generated impl recurses through
  the transparent box like any other field.
- **A `Ref` value** (`chan`, `Ref[T]`) copies by refcount-bump (the memory model's rule, not a spec). It
  is **not** compared by identity under a derived `Eq`, and it is not `Encode`/`Decode` either, so a type
  holding one cannot derive any of the three. The derive is refused by the code the operator uses: _E4034
  a `chan[int]` is an identity rather than a value, and the language gives it no equality_. A `Ref[T]` and a
  `fn` field are the same class and the same answer, which is why the `Eq` row excludes them by name.
- **Adding an `enum` variant** re-derives automatically — there is no `match` for the author to update,
  because the compiler, not user code, walks the structure.

## `derive` semantics & coherence

- `#[derive(X)]` yields **the one canonical** `(T, X)` implementation — the same slot a hand impl
  fills, generated instead of written.
- To specialize, **hand-write `impl X for T { … }` instead** of deriving; you may not have both
  (duplicate impl is an error), consistent with **one canonical implementation per `(type, spec)`**.
- The **orphan rule is unchanged**: a `derive` is authored where a hand impl legally could be — the
  package that owns `T` or the package that owns `X`.
- Only a **blessed** spec may appear in `#[derive(…)]`; a user spec there is a compile error.

## Serialization — the worked example

Serialization is the case structural derive exists to serve: a mechanical, field-by-field mapping no
one should hand-write per type, yet one that needs neither reflection nor a macro. The specs and the two
cursors they write through are the `codec` module's, so a file that derives either one imports it; a
derive in a file that does not is _E4125_.

```zerg
import "codec"

#[derive(Encode, Decode)]
struct User {
 pub id: int
 pub name: str
 pub tags: list[str]
 pub email: str?
}

fn main() {
 mut out := codec.Encoder()
 User(1, "ann", ["a"], nil).encode(out)
 mut src := codec.Decoder(out.bytes)
 back := User.decode(src)!
 print back.name
}
```

`codec` declares `Encode` as `fn encode(mut &out: Encoder)` and `Decode` as the associated fn
`fn This.decode(mut &src: Decoder) -> Result[This]`, since there is no value yet to call it on.

`Encoder` collects the bytes in `bytes`, and `Decoder(bytes)` reads them back from the front. Both are
concrete types rather than specs: a spec parameter is a box, and a box behind `mut &` would dispatch every
byte. The derived `encode` writes each field's row in declaration order by calling that field's own
`f.encode(out)`, and `decode` reads it back through `F.decode(src)`, whether `F` is declared or built in.

**Every primitive answers both.** `codec` implements `Encode` and `Decode` for `int`, `uint`, `float`,
`bool`, `byte` and `str`, with the rows below, so `int.decode(src)?` and `x.encode(out)` are how any value
is read and written, by a derive and by a hand-written impl alike. A `list`, a `[T; N]` and an optional have
no impl of their own: the derive writes their count, nothing, or presence byte, then calls the element's.
`Decoder` keeps four methods a hand-written impl builds on:

- `remaining()` is the number of bytes left;
- `advance(n)` moves past `n` bytes without copying them and answers the index they start at;
- `count()` reads a `str`'s or a `list`'s checked count;
- `presence()` reads an optional's `00` / `01`.

A sum type derives over its variants the same way — **tag, then payload**.

**The bytes.** Everything is little-endian, and nothing is padded. An `Encoder` writes a value's bytes and
a `Decoder` reads those same bytes back. A value nested in another — a field, a list element, a payload,
the `T` of a present `T?` — uses the same row, and an auto-boxed recursive slot is the value, not the box.

| Form      | Bytes                                                  |
| --------- | ------------------------------------------------------ |
| `int`     | 8 bytes, little-endian, two's complement               |
| `uint`    | 8 bytes, little-endian, unsigned                       |
| `bool`    | one byte: `00` is false, `01` is true                  |
| `byte`    | the byte                                               |
| `float`   | 8 bytes, little-endian, the IEEE-754 binary64 bits     |
| `str`     | a `uint` byte count, then those UTF-8 bytes            |
| `list[T]` | a `uint` element count, then each element              |
| `[T; N]`  | its `N` elements, in order, and no count               |
| `T?`      | one byte: `0` is nil, `1` is present, then the `T`     |
| struct    | its fields, in declaration order, and nothing else     |
| enum      | its tag as an `int`, then each payload value, in order |

An `int` is the signed 64-bit. `1` is `01 00 00 00 00 00 00 00`, and `-1` is `ff ff ff ff ff ff ff ff`.
A `uint` is the unsigned 64-bit, and a count is one of those: a `str` counts **bytes**, not code points,
and writes no trailing NUL, so `"ab"` is `02 00 00 00 00 00 00 00 61 62`. An empty `str` or an empty
`list` is eight `00` bytes and then nothing.

A `float` is the binary64 bit pattern as a little-endian `uint`, so `1.0` is `00 00 00 00 00 00 f0 3f`
and `-0.0` is `00 00 00 00 00 00 00 80`. Both directions are arithmetic: `encode` finds the sign, exponent
and mantissa by scaling by powers of two, and `decode` rebuilds the value with `math.ldexp`. Neither
reinterprets bytes in memory. Every finite value, either zero and either infinity comes back bit for
bit, subnormals included. A NaN is written as the one quiet NaN `00 00 00 00 00 00 f8 7f`, so it comes
back a NaN without its sign or payload.

A `[T; N]` writes no count, because its length is in the type and the reader already has it: a
`[byte; 4]` holding `1 2 3 4` is exactly `01 02 03 04`. That is the row a fixed-length field of an
external format needs, such as a 16-byte block of packed nibbles. A length known only at run time is
a `list[T]`, whose count is on the wire.

A `T?` is one byte, `00` for nil and `01` for present, and the `T` follows only when that byte is `01`.
Nil as an `int?` is `00`. A present `7` is `01` and then the eight bytes of the `int` `7`. This is not
the enum rule — an optional is not a tag plus a payload.

A struct is its fields in declaration order and nothing around them: no names, no count. An empty struct
writes nothing. A `struct P { x: int; y: int? }` holding `1` and nil is the eight bytes of that `int`
and then one `00`.

An enum writes its tag as an `int`, then each payload type in the parentheses, in order. A variant with
no payload stops at the tag. When every variant is fieldless the tag is that variant's discriminant, the
number `int(v)` reads, including one written `= n`. When any variant carries a payload the tag is opaque
(`E4006`), so the number is the declaration index counting from `0`. `enum E { A; B = 4 }` writes `B` as
`04 00 00 00 00 00 00 00`. `enum Shape { Dot; Line(int) }` writes `Line(3)` as the eight bytes of `int`
`1` and then the eight bytes of `int` `3`, and writes `Dot` as the eight bytes of `int` `0`.

**What has no row is refused at the field** (_E4124_): a `rune`, a tuple, a `map` and a `set` have
no row, a `chan`, a `Ref`, a `fn` and a handle are identities rather than values,
and a declared type delegates only when it has the spec itself. A field whose type is an applied generic
type, `Box[P]` for a `P` that derives both, encodes through its own `encode` and decodes through
`Box[P].decode(src)`, the type with its arguments. Only an argument that is a parameter of the type being
derived is refused for `decode`: `B[T]` in `struct P[T]` has no type for the derived body to name. A derived
`Encode` on `Box` asks it of every type argument, so a field of type `Box[rune]` is _E4124_ at the
parent's declaration, since `rune` has no `Encode`. A hand-written `impl[T: Encode] Encode for Box[T]` is
delegated to the same way, and its bounds are asked at the field too. A `Box[int]` field encodes through
`int`'s.

**What `decode` fails on.** Each of these is the `Result`'s failure, never an abort:

- the input ends before the value does;
- a tag no variant has, on a fieldless enum and on a payload enum alike;
- an optional's presence byte, or a `bool`, that is neither `00` nor `01`;
- a count that does not fit an `int`, or that is larger than the bytes remaining after it — checked
  before anything is built for it, so a list of empty structs is held to the same bound;
- a `str` whose bytes are not valid UTF-8 or hold a NUL, read through `guard { str(bytes) }`.

Bytes left over after the value are **not** a failure of `decode`: a nested value always has bytes after
it, so whether the input should end there is the caller's question, answered by `src.remaining()`.

On a **generic** type each parameter is bounded by the spec — `impl[T: Encode] Encode for Box[T]`. A
primitive meets the bound through its `codec` impl, so `Box(3).encode(out)` writes the `int`, while a
`Box[rune]` has no `encode` and the call is _E4010_. A derived `decode` has no argument that mentions `T`,
so it takes `T` from where its answer lands: `r: Result[Box[int]] = Box.decode(src)` decodes a
`Box[int]`, and `r := Box.decode(src)` is _E4009_.

When the wire format must differ — a different key, a field deliberately left off the wire —
**hand-write the impl instead of deriving**; it replaces the generated one, so there is still one
canonical implementation and still no macro.

`Decode` returns `Result[This]`, so a malformed input is an ordinary value-tier failure — `guard`-free
on the happy path, `?`-propagated on error — never an abort. (`Result[T]` is not FFI-safe, but that's
no constraint here: `Encode`/`Decode` are pure-Zerg specs and never cross the C boundary — see the
[FFI](../runtime/ffi.md) reference.)
