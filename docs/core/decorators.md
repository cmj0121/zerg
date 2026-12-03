# Zerg Decorators

A **decorator** is a `#[…]` prefix on a statement — a directive to the compiler. The set is **fixed and
compiler-owned**: users cannot define new ones (Zerg has **no macros**), so nothing outside this page can
rewrite your code. Because the set is closed, an **unknown or misspelled decorator is a compile error** — it
is never silently ignored. Each decorator binds to the statement that follows it. Part of the
[Language Reference](../language.md). Also in [繁體中文](decorators.zh-TW.md).

## Shape

Four rules hold for every decorator, whatever it names.

- **It leads a statement**, and a declaration is one — so `#[derive(Eq)]` above a `struct` and
  `#[allow(L103)]` above a binding are the same form (`statement`, `decorated-decl`,
  [`GRAMMAR`](../../GRAMMAR) group 1). **Which** decorator is legal where is a **semantic** rule, and a
  short one: `#[derive]`, `#[obj]` and `#[test]` are about a **declaration**, and above a plain statement
  each is refused by name — _E2062 `#[derive(Eq)]` applies to the `struct`, `enum` or `spec` that follows
  it, and a statement is not one_. `#[allow(…)]` is the one that belongs on a statement.
- **One decorator per item.** An item that wants several writes the **comma list** — `#[allow(L601), test]`
  — and stacking one over another is a compile error: _E2063 a second decorator on one item — an item takes
  ONE decorator, so merge them into its comma list_. Two spellings for one thing is what `zerg fmt` exists
  to remove, and it cannot remove one once both are legal.
- **It stands on its own line.** A decorator is an item of the statement list like any other, so a
  separator divides it from what it leads; `#[derive(Eq)] struct P` on one line is not a form.
- **It names a name.** The slot between `#[` and `]` is an `identifier` (`deco-item`,
  [`GRAMMAR`](../../GRAMMAR) group 7), so a token that is not one is refused as a **name** and not as an
  unknown decorator — `#[42]` is _E2054 a decorator needs a name, and `42` is not one_, and `#[mut]` is
  _E2013 `mut` is a reserved word and cannot name a decorator_. The two answers are different on purpose:
  the unknown-decorator arm below answers for a **name** no Zerg reads, and telling a reader who wrote `#[+]`
  that the set holds no such decorator names a decorator they never wrote.

## The set

`#[derive]`, `#[obj]`, `#[sealed]`, `#[test]`, `#[fixture]`, `#[bench]` and `#[allow]` are the decorators the
compiler reads. The layout directives are **[not yet]** and refused by name (Reserved, below), and any other name is
_E2076_: a permanent rule of the closed set, not a form waiting to be built.

- **`#[derive(Spec, …)]`** — on a `struct` / `enum`. Generates the canonical impl of each named blessed spec
  from the type's **structure**. The blessed set is **`Eq`** — built, generating a correct `==` / `!=` on a
  `struct` and on a fieldless `enum` — together with **`Ord`**, **`Hash`**, **`Encode`** and **`Decode`**,
  each specified here and each built; `Encode` and `Decode` are the `codec` module's specs, so a file that
  derives one imports it. `Eq` and `Ord` both reach a
  **payload** `enum`, by matching the tag and the payload on both sides at once. There is **no auto-derived `Object`**.
  A user spec can never be derived **on a struct** — `E4024` — while on an **`enum`** any spec may be,
  because the generated impl is delegation to the payload rather than a reading of structure. See
  **[Derive & Default Behavior](derive.md)**.
- **`#[obj]`** — on a `spec`, no arguments. Generates a companion **struct of function values** and a
  **generic wrap**, which is how a heterogeneous collection is written in a language where a spec is a bound
  and never a type. A `mut fn`, a method taking `This`, and anything that is not a spec are refused by name.
  See **[Specs & Generics](specs.md)**.
- **`#[test]`** — on a `fn`. Marks the function as a test case, run by `zerg test` and by nothing else. It
  **returns nothing** and takes a **`testing.Context`** (by type), the **fixtures** it needs (by name), or no
  parameter at all; a failing assertion or an abort inside it fails the test. A declared return type is
  **refused** by `zerg test`, with a place: the driver calls a test as a statement, so the value would be
  dropped, and a reader who thinks it is the verdict has to be told it is not. It may be written
  **anywhere** and `zerg test` discovers it wherever it is; written outside a `*_test.zg` it is legal and it
  **ships**, so `zerg lint` warns about it (**L601**, see [the linter](../tooling/lint.md)) — the linter says
  where a test ought to live and the runner runs what is written. Where tests live is
  [Modules, Packages & Programs](../runtime/package.md).
- **`#[fixture]`** — on a `fn`, and it belongs in a `*_test.zg`. Marks the function as something `zerg test`
  **builds for the tests that name it**. It takes its tests as a **continuation**: one parameter of type
  `fn (T)`, identified by type, which is both where those tests run and the declaration of what the fixture
  **produces**. Every other parameter **names another fixture**. It is read **wherever it is written**,
  exactly as a `#[test]` is, and the same **L601** applies. See
  [Modules, Packages & Programs](../runtime/package.md).
- **`#[bench]`** — on a `fn`, and it belongs in a `*_test.zg`. Marks the function as a **benchmark**, which
  `zerg test --bench` calls as many times as a measurement needs and reports with the time of one call. It takes
  **no parameter** and **returns nothing**, and either is refused by `zerg test` with a place. It is read wherever it
  is written, and the same **L601** applies. See [Modules, Packages & Programs](../runtime/package.md).
- **`#[allow(Lxxx, …)]`** — on any **statement**, declarations included. Suppresses the named **lint**
  findings over that statement, and over its block when it has one: the scope is the size of the statement
  it leads, which is one rule rather than a choice between a line and a scope. It does not reach the next
  statement and cannot reach another file — there is deliberately **no file-level scope**.

  It names **`L` codes only**. An `E` code is a **compiler diagnostic** and `#[allow]` never suppresses one:
  a program able to switch a compiler check off would make bypassing one an official feature. A lint finding
  is advisory, so suppressing one is legitimate.

  It is the one decorator the **compiler reads and never uses**. The parser accepts the name and attributes
  no meaning to it — the catalogue of codes belongs to the linter, and a copy of it in the compiler would be
  the second place a language fact is written down. The linter therefore says two things about a suppression
  itself: **L106** (**info**) when it had nothing to suppress, and **L107** (**warning**) when it names a
  code no rule has. An `#[allow]` naming no code at all is refused outright — _E2064_.

## Reserved, and what a reserved name actually gets

Three names are **specified and unbuilt**. A fourth, `#[sealed]`, used to be reserved here and is built:

- **`#[sealed]`** — on a `struct`. Demotes the default field-wise `T(…)` constructor to **module-private**,
  so external code must build through a public custom constructor (a named associated `fn`) while the
  declaring file still builds with `T(…)` — pairing with private, defaulted fields to enforce an invariant.
  The type and its fields keep their own visibility; what a construction outside the file gets is _E3165
  `Cents(…)` is sealed — `#[sealed]` makes the field-wise constructor private to `money/mod.zg`, so build one
  through a public associated fn of `Cents`_. On anything but a `struct` it is _E2066_.

  **Implementing `New` seals the same constructor**, with the same _E3165_, and gives back one shape outside the
  file: `Cents(a)` is `Cents.new(a)!` ([Type Conversion](types.md#new--the-checked-constructor)). A sealed type
  without `New` has no such shape — every construction outside goes through a named associated fn. What
  `#[sealed]` is for once `New` exists is an open question, and nothing on this page answers it yet.

- **`#[repr]`** / **`#[packed]`** / **`#[align]`** — the memory-**layout** decorators, for in-memory
  width, padding and alignment against an external ABI (see _Kept rare_ and
  [Values & Memory](memory.md)). **[not yet]**, under `E9005`, which is now theirs alone (below).

> **[not yet]** The layout three are **reserved on this page and not built in the compiler**, and they say
> so by name: _E9005 NotImplemented: the decorator `#[repr]` — it is a reserved LAYOUT decorator (in-memory
> width, padding and alignment against an external ABI) and this compiler does not build it, so the type is
> laid out as it would be without it_. They used to share the unknown-decorator arm with a misspelled
> `#[frobnicate]`, which lost the distinction between a name awaiting implementation and a typo — the same
> distinction `#[sealed]` had its own code for while it was reserved. A typo now carries a code that promises
> nothing: _E2076 the decorator `#[frobnicate]` — the set is closed and compiler-owned, so an unknown name
> is not a directive this compiler has yet to build_.

The set grows only as the compiler gains directives; **logging** / instrumentation and **FFI** are the
likely next entries. Any name **not** listed on this page is not a reserved decorator at all — it is a
compile error, so a typo can never pass as a directive the compiler silently drops.

## Not a macro

A decorator only selects a **compiler-provided** behavior — it never runs user code at compile time and
cannot expand into arbitrary source. That is why the set is closed: the guarantee that no directive can
silently rewrite your program holds precisely because you cannot add one.

## Kept rare

Decorators are meant to be reached for **seldom**. Two everyday concerns are **not** their job: the
**serialized / wire form** of a value is customized by hand-writing its `Encode` / `Decode` **spec impl** (a
`#[repr]` controls in-memory width, never the bytes on a wire); and **memory layout** follows one predictable
default (declaration order, natural alignment) — you add a layout decorator only to **deviate** for an
external ABI. On the default path, day to day, you write no decorators at all.
