# Zerg Foreign Function Interface (FFI)

How a Zerg package meets the **C ABI** — the one boundary where Zerg values become C values and back.
Because C is Zerg's **codegen target** (not just an escape hatch), FFI is a native concept: it builds
directly on the type, memory, error, and visibility models in the [Language Reference](../language.md) and
the public-surface rules in [Modules, Packages & Programs](package.md). Also in [繁體中文](ffi.zh-TW.md).

**Group 12 is built.** The `unsafe` context a foreign call sits inside is here, and it has **one
spelling**: `unsafe { … }`. In a function body it is a **block-expression** yielding its block's value; at
module level the same braces are a **declaration group**. There is no `unsafe fn` and no `unsafe` in a
type — a signature says what a function takes and answers, and `unsafe` says who vouches. Inline assembly
is here beside them, and so are the raw-pointer type and its operations — the rest of this chapter
describes what runs.

**The import edge is built too.** `import "ffi"` binds the standard library's `ffi` module, a foreign
symbol is bound inside a group and called from there, and `handle` is a type (Importing C, below). A
top-level `unsafe` that opens neither a group nor a `fn` is a malformed group and says so — _E2075 a
top-level `unsafe` opens a GROUP or marks a `fn`_ — a parse refusal naming no unbuilt form, because
`unsafe struct P { … }` is not a shape this grammar derives anywhere.

> **[not yet]** On the **import edge**, what crosses today is the primitives, `handle` and `handle?`, a
> `str` handed **into** C, a `list` of a fixed-width number handed into C as a buffer (Buffers, below), and
> the structs built from primitives. A foreign binding whose signature names a type the table below maps and
> this compiler has no C form for — a `list` coming **out** of C or holding anything else, a `str` coming
> **out** of C, an optional over anything but a `handle`, an enum, a function value — is refused at the
> binding: _E9121 NotImplemented: the foreign binding `digits` cannot cross yet: the C boundary has no form
> for `list[int]` yet_.
>
> **[not yet]** On the **export edge**, what crosses today is the primitives and the structs built from them. A
> `pub` declaration whose types the table below maps and this compiler has no C form for — a `str`, a `list`, an
> optional or an `Either`, an enum, a function value, a `type` — is reported and left out of the header:
> _E9120 NotImplemented: `greet` is left out of the C header: the C boundary has no form for `str` yet_. So is
> every `pub` function of a build with module-level state, which only the shim before a Zerg `main` sets up, and
> a C caller runs none; and so is a name another module of the build also declares, whose symbol carries a
> module tag rather than `zg_<name>`.

## Inline assembly

`asm(template, operand*)` lowers to the C compiler's own inline assembly. The reference implementation
emits C and has no assembler of its own, and needs none: `GRAMMAR` says the template and the constraint
strings are **opaque** and belong to the target backend, which is exactly the promise that lets them be
handed to `cc` unread.

```zerg
fn main() {
 mut x := 0
 y := 7
 unsafe {
  asm("mov %1, %0", out("=r") x, in("r") y)
 }
 print x
}
```

Two things the grammar leaves open are decided here, and they are language rules rather than emitter
details:

- **The written order IS the numbering.** A C compiler numbers `%0`, `%1`, … **outputs first**, so the
  language requires an [`GRAMMAR#asm-operand`](../../GRAMMAR) that writes — `out` and `inout` — **before**
  every `in` one — _E3144 an `asm` operand list writes its `out` and `inout` operands BEFORE its `in`
  ones_. The alternative is for the compiler to renumber, which
  needs it to **parse** the template — and the template is opaque, which is the whole reason it can be
  passed through. A **`clobber`** may sit anywhere, since it lowers to the third colon whatever its position.
- **`volatile` is always emitted.** Zerg has no spelling for it. An `asm` here is reachable only inside
  `unsafe` and is rare, and eliding it is the optimisation that silently deletes a memory-mapped write, so
  never eliding it is the default — a decision rather than a gap.

An `asm(…)` outside `unsafe` is _E3143_: it is the one expression this language cannot check, so the marker
is what makes it sayable at all.

## Raw pointers

The **type** is grammar and the **operations** are not. A `ptr` / `ptr[T]` may appear in a signature or a
field — describing pointer-shaped data is safe — while taking an address, reading through one, storing,
offsetting and casting are `unsafe`-only intrinsics (_E3145_).

| written                | what it is                                                |
| ---------------------- | --------------------------------------------------------- |
| `addr(x)`              | the address of a place, typed to what is there — `ptr[T]` |
| `p.load()`             | the pointee, read back                                    |
| `p.store(v)`           | a write through the pointer                               |
| `p.offset(n)`          | the address `n` pointees along                            |
| `uint(p)` / `int(p)`   | the address as a number                                   |
| `ptr(p)` / `ptr[T](p)` | the casts between the two pointer forms                   |

`[T]` is what types the load, the store and the offset, so a **bare `ptr`** has no pointee and each of the
three is refused on one (_E3146_). A cast is made **from a pointer or from an address held as a number**,
and from nothing else — a value is not an address (_E3148_).

A `ptr` is **nullable by construction** (address 0) and **orthogonal to `T?`**: there is no `ptr[T]?`, and a
null test is `p == 0`.

## Two edges, one contract

FFI has two directions, and they deliberately reuse machinery you already have rather than adding a new
surface for each:

| Edge       | Direction | How it is expressed                                                              |
| ---------- | --------- | -------------------------------------------------------------------------------- |
| **export** | Zerg → C  | **no new syntax** — a package's public surface _is_ its C ABI, emitted on demand |
| **import** | C → Zerg  | **no new syntax** — the **stdlib** binds a foreign C symbol inside a group       |

Both edges share **one** definition of which values may cross (FFI-safe types), **one** rule for who
owns memory at the boundary, and **one** treatment of errors and concurrency. **Neither edge is
grammar**: export rides the `pub` surface, and import is a **stdlib facility** — there is no `extern`
keyword — whose foreign calls are **`unsafe`** and sit inside an `unsafe` context (below).

## FFI-safe types

Only values with a **fixed, C-representable layout known at the boundary** may cross. Formally, a
declaration is **FFI-safe** when every type it mentions is FFI-safe; the FFI-safe types are the
primitives, `list[T]` over an FFI-safe `T`, opaque foreign handles, a non-capturing top-level `fn`, and
any **non-recursive** `struct`/`enum` built transitively from those.

| Zerg                           | C representation                  | Notes                                          |
| ------------------------------ | --------------------------------- | ---------------------------------------------- |
| `bool`                         | `bool` (`<stdbool.h>`)            |                                                |
| `byte`                         | `uint8_t`                         | Zerg's char / a raw octet                      |
| `rune`                         | `int32_t`                         | a Unicode **code point** (a scalar, not UTF-8) |
| `int`                          | `int64_t`                         | overflow still aborts inside Zerg (see Errors) |
| `uint`                         | `uint64_t`                        | unsigned; overflow still aborts inside Zerg    |
| `float`                        | `double`                          | pure IEEE-754, unchanged                       |
| `str`                          | `const char*`                     | NUL-terminated UTF-8; copied in / borrowed out |
| `list[T]` (FFI-safe `T`)       | `T*` **+** `size_t` length        | two C arguments; lent for the call (Buffers)   |
| non-capturing top-level `fn`   | C function pointer                | a `mut &` parameter lowers to a pointer        |
| `struct` (all fields FFI-safe) | C `struct`, by value              | field-for-field; a `list`/`str` field is fat   |
| `enum` (FFI-safe payloads)     | tagged union `{ tag; union … }`   | discriminant + payload (layout deferred below) |
| `T?`                           | tagged union — except see below   | pointer-shaped `T` → a nullable pointer        |
| opaque handle                  | opaque `typedef` (pointer-shaped) | a foreign resource, never dereferenced by Zerg |

A **`T?` whose `T` is pointer-shaped** (an opaque handle, or a `fn`) does **not** grow a tag: `nil` is
the **null pointer** and the value is the bare pointer. Only a `T?` over a non-pointer `T` (e.g. `int?`)
needs the tagged form. That's what lets a handle out-parameter map to C's `T**` idiom (see the example).

**Not FFI-safe** — rejected in a foreign binding's signature and left off the exported header, always
with a diagnostic, never silently:

- **Generics and `spec` bounds** — a generic isn't one type until it's monomorphized, so it has no single C
  signature. Cross a **concrete** instance instead (a `pub` wrapper at a fixed type).
- **A `spec` used as a type** (existential) — heap-boxed with dynamic dispatch, so no stable layout.
  That's why **`Result[T]` is never FFI-safe**: its right side is always `Err`, the `Error` spec used
  as a type. No exceptions. Export uses `T?` (whose right side is the concrete `nil`) or
  `Either[T, C]` for a concrete, FFI-safe error `C` — no new rule, just the type mapping applied.
- **`chan` and coroutine handles** — runtime-managed, reference-counted, scheduler-bound; meaningless to C.
- **A capturing closure** — it is a scope-owned struct of captures (see Language Reference). Only a
  **non-capturing top-level `fn`** may cross, as a plain C function pointer (see Concurrency).
- **A recursive or self-referential type** — the compiler **auto-boxes** it (an inserted heap
  indirection, see Language Reference), so it has no **flat** (contiguous, non-boxed) C layout and would
  drag Zerg-owned heap across the boundary. Flatten it to an FFI-safe shape (an id or index) first.

**C's integer widths.** Zerg's `int`/`uint`/`byte`/`rune` are fixed (i64/u64/u8/i32) — `uint` maps to
`uint64_t` exactly — but C's **platform-width** `int`, `unsigned`, `long`, `size_t`, … still have **no
fixed Zerg counterpart** (`size_t` is not portably 64-bit). A `list`'s `size_t` length is
compiler-emitted, never a value you name — but a foreign binding that must name a C `int` or `size_t`
needs a set of boundary-only C-width aliases. Their names are decided — `c_int`, `c_uint`, `c_long`,
`c_ulong`, `c_size`, `c_ssize` — and they are not built (see Open questions); until they land, only Zerg's
fixed widths cross.

## Opaque handles — foreign resources without a pointer

Zerg has **no safe pointer surface** and is **safe by default**, so FFI must not smuggle a dereferenceable
raw pointer into the language. It doesn't. A foreign resource crosses as an **opaque handle** — the
stdlib's pointer-shaped **`handle`** token, which Zerg can hold but never inspect. There is **no bodyless
type declaration** for it (a bare `type sqlite3` does not parse — `type` is a strong typedef and needs a
right-hand side); the raw token is the stdlib `handle`, and a named resource is a `Ref[handle]` wrapped
in a newtype you own (the same **foreign-handle pattern** as `File = Ref[handle]` in
[Process & I/O](io.md)).

The stdlib binds each foreign symbol **inside a group**, with the signature you supply — the linker name
taken **verbatim**, no mangling:

```zerg
import "ffi"

unsafe {
    sqlite3_open: fn (str, mut &handle?) -> int = ffi.symbol("sqlite3_open")
    sqlite3_close: fn (handle) -> int = ffi.symbol("sqlite3_close")
}
```

What the **language** fixes is **where** the binding may live; the API is the stdlib's. The signature is
the binding's own type, a plain `fn` — `unsafe` is not part of a type — because a call carries no type
arguments here (_E2035_), so the annotation is the one place a `fn` type is written without new syntax.
What makes the symbol unreachable from safe code is the group it is bound in, which is also where the
thin wrappers that vouch for it go. A binding in any other shape — outside a group, `mut`, `pub`, named
`main`, with no `fn` type, or naming anything but one C identifier as a string literal — is _E4122_, and
`ffi.symbol(…)` written where no binding is, _E4123_. A `pub fn` of the group that wraps the call is how
a foreign symbol reaches another module, and it is still a member of the group: another module calls it
inside `unsafe { … }` — `unsafe { m.wrap(x) }` — and from safe code `m.wrap(x)` is _E3083_. A wrapper that
vouches for the call itself is an ordinary `pub fn` outside the group, with the `unsafe` block in its body.

The symbol is resolved by the **linker**, against the C library a program always links and the libraries
the build names ([Linking a C library](#linking-a-c-library)). A symbol none of them provides is reported
by the link — `zerg: link failed`, after the linker's own undefined-symbol line — and not by this
compiler, which has no way to ask a library what it holds before the link does. Every binding is linked
whether the program calls it or not, so one naming a missing symbol fails the link even when nothing
calls it.

A handle **can** be stored in a binding or field, copied, passed to other foreign calls, and `del`-ed. It
**cannot** be dereferenced, indexed, arithmetic'd, or built from a constructor (it has no fields, _E3072_)
— it arrives only as a foreign call's return or out-parameter. Nor is it inspected: like a channel it is
an **identity** rather than a value, so it has no equality (_E4034_) and no rendering (_E4076_). `handle`
is a prelude name, so no declaration may take it (_E2061_).

A handle is an **opaque token copied by value like any primitive** — duplicating it copies the bits,
shares nothing in Zerg's terms, and frees nothing. So a bare handle is **not** a new exception to the
memory model: it stays plain bits, and a struct containing one still deep-copies like any other (the
reference-counted values remain `chan` and `Ref[T]`, which a bare handle is neither). The one subtlety is
that the token **names a resource Zerg does not own**: the foreign
allocation lives entirely outside the memory model, so scope exit frees the token (trivially, being mere
bits) but never the resource, and `del` on a handle binding ends the name without releasing anything
foreign. The resource is released **only** by an explicit paired **foreign free**.

Wrap the raw `handle` in a **`Ref[handle]`** — the reference-counted resource box (Language Reference)
whose `drop` is the paired foreign free — inside a **newtype you own** (a single-field `struct`, the
pattern from [package.md](package.md), **without** the accessor that would re-expose the box). Its
**private field makes it opaque** outside its module, so it offers only safe methods, and `Ref[T]` makes
the close **exact**: copied, returned, or sent across `spawn`, every `Db` names one connection that closes
**once**, at the last holder's scope exit:

```text
struct Db { h: Ref[handle] }                           # private + refcounted ⇒ opaque, closed once

pub fn open(path: str) -> Db? {
    mut raw: handle? = nil                             # a mut handle out-parameter: C's sqlite3**
    status := unsafe { sqlite3_open(path, raw) }       # a foreign call is UNSAFE — only inside `unsafe`
    if status != 0 { return nil }                      # map C's status by hand — no magic
    return Db(h: Ref(raw!, sqlite3_close))             # construction is a CALL; the box's drop is the paired free
}
```

`unsafe { … }` is a **block-expression** here: it yields the call's `int`, which the next line inspects.
The `mut &handle?` out-parameter works because a handle is a **scalar token written back by value** — the
ordinary `mut &`-parameter path (Language Reference), nothing new; note the `mut &` marker sits **before**
the name in the signature. A C function that fills a caller's **byte buffer in place** is a different
mechanism (it writes _through_ a pointer, not a value copy-back); that write-back protocol is deferred
(see Open questions).

A bare `struct Db { h: handle }` **can't** give that once-only close: two copies would each try to close
the one connection. The private field keeps the raw token from escaping, so the guarantee holds through
ordinary "safe" code. `Ref[T]` is the home for a resource that **escapes its scope** — a handle opened
and closed within a single scope wants `defer` instead (Language Reference).

## Ownership & lifetime at the boundary

The rule that keeps **scope-owned** intact: the compiler's automatic free applies **only to
Zerg-allocated storage**. Foreign storage lives outside the memory model; Zerg never frees it implicitly,
and never retains a Zerg buffer on C's behalf. Character and element buffers follow Zerg's "across the
boundary, copy" ethos — **copied into Zerg, borrowed out to C**:

- **`str` / `list[T]` passed _into_ C** (an argument) — C receives a **borrowed, read-only view** valid
  only for the duration of the call. C must not free it, write through it, or retain the pointer past
  return. Zerg keeps ownership and frees at scope exit as usual.
- **A `mut &list[T]` lent to C** — C receives the list's **own storage, writable**, for the duration of the
  call. It may write any of the `len` elements and nothing past them; it cannot grow, shrink, free or
  retain the buffer. What it wrote is the list's contents when the call returns (Buffers).
- **`str` / `list[T]` coming _out_ of C** (a return, or a field of a returned `struct`) — the bytes are
  **copied into a fresh Zerg-owned value** at the boundary, so C's buffer need only be valid at return
  time and Zerg frees **only its own copy**, never C's. An inbound `str` is accepted only when C
  guarantees **valid UTF-8 with no embedded NUL** (the `str` invariant); otherwise take it as
  `list[byte]`.
- **Plain scalar values returned from C** — a `struct` of scalars, an `int`, a `bool`: a copy Zerg now
  owns outright, freed by the ordinary scope rule.
- **A buffer or resource C allocated that _Zerg must later free_** — does **not** come back as
  `str`/`list` (that would leak C's original after Zerg copies it) but as an **opaque handle** with an
  explicit paired **foreign free** (see Opaque handles). There's no implicit free of foreign memory — ever.

## Exporting a package (Zerg → C)

A package's C ABI is exactly its **package-public surface** — the `pub`
declarations re-exported on the **root module** (see [package.md](package.md), "Visibility"). Any such
`pub` declaration is a candidate C entry point; the boundary adds nothing to say so.

A normal build produces a program from an entry `main`. A **library build** — a compile option, not a
source change — instead emits, in the same pass:

1. a C library exposing the **FFI-safe subset** of the root public surface under stable symbols, and
2. a matching **`.h` header** — include-guarded, holding the opaque `typedef`s, the `struct`/`enum`
   layouts, and the function prototypes.

A `pub` **method** exports too: it lowers to a C function whose **first parameter is the receiver** — a
by-value `this` becomes the struct by value, a `mut &this` becomes a pointer to it (in-place) — so the
recommended handle-wrapper methods reach C as ordinary functions. A `pub` root declaration that is
**not** FFI-safe is **reported and left out** of the header rather than silently dropped: a package may
legitimately offer a richer API to Zerg dependents than it can to C, and the diagnostic keeps the C ABI
honest about what actually crosses. A Zerg function that returns nothing maps to C `void`.

The header is written **beside the object**, under its name with the `.o` replaced — `-o lib/calc.o`
writes `lib/calc.h`, include-guarded as `ZG_CALC_H` — and holds the layout of every struct an exported
signature names, fields spelled `zg_<field>`, ahead of the prototypes. A declaration left out is
reported under `warning:` with its place, as _E4120 `first` is left out of the C header: a generic `fn`
is not FFI-safe_, and the library still builds. A C caller links the object and the runtime units a
Zerg program links, since the object's own bodies call into them.

**Symbol names are stable and unmangled.** C's symbol space is flat and a stable ABI forbids mangling, so
an exported name is deterministic: it is the declaration name under a fixed prefix, and a method also
carries its type. A method or associated item whose C name another declaration also spells (`fn Foo_bar`
beside `Foo.bar`, both `zg_Foo_bar`) is refused in every build, _E4128_ (see
[Diagnostics](../tooling/diagnostics.md)); a name declared twice is reported as a duplicate. The names
the compiler generates for itself never share the `zg_` space, so a declaration's symbol can only ever meet
another declaration's. (The exact scheme, and any per-declaration link-name override, are open questions —
see below.)

**The prefix is `zg_`, and it carries no package segment** — `pub fn add` in a `--emit lib` build exports
`zg_add`, which `nm` will show you. That is not a placeholder for `zg_<pkg>_add`: there is no package
layer for a segment to name (Four layers, [package.md](package.md)), and a scheme that anticipates one
would be a name nothing can compute today. What the segment would buy is collision-freedom **across**
packages, and that arrives with the layer it belongs to.

> A package segment, and with it a name that cannot collide across packages, waits on the layer it belongs
> to. That is the package layer's own `[not yet]` in [package.md](package.md) and not a second one here:
> until a build
> knows what package a declaration belongs to, `zg_<pkg>_<name>` has no `<pkg>` to write.

## Importing C — a stdlib facility

There is **no import block** in the grammar either. Binding a foreign C symbol — naming
`sqlite3_open` so Zerg may call it — is a **stdlib facility**: the stdlib resolves a linker symbol
**verbatim** (no mangling, the name taken as written) into a callable whose signature you supply,
type-checked as FFI-safe like any boundary declaration, and bound **inside a group** — which is what
keeps it out of safe code, there being no marker on the type to do it.

> **The standard library does not use this to reach the OS.** Binding a foreign symbol is for a program
> that links a **third-party** C library (sqlite, a codec, …). Zerg itself is **zero-dependency, like Go**:
> its own standard library reaches the operating system only through the **self runtime** — the syscall
> floor in the C runtime — and never binds libc / libm here. So `io` and `math` are **pure Zerg over the
> runtime**, not FFI clients (`io.read_file` calls the runtime's syscall leaves; `math.sqrt` is a numerical
> algorithm). The runtime is the one floor; the FFI import above is how a **program** reaches beyond it.

**A foreign call is `unsafe`.** Calling such a binding is legal **only inside an `unsafe` context**. The
current unsafe model has three shapes: an **`unsafe { … }` block-expression** in a function body (it
yields the block's value, as in `open` above) and a **module-level `unsafe { … }`** that **groups
declarations** in an unsafe context (a `fn` inside is unsafe, a `mut` binding is a mutable global). Two
positions of one word, and no third shape: there is **no `unsafe fn`** and **no `unsafe mut` prefix**. Inside
any of them the compiler makes no safety guarantee across the foreign call —
the thin wrapper you write is where you vouch. Group the raw bindings and their wrappers together:

The module-level group is **one context with a beginning and an end**, and both are checked:
`unsafe-item ::= decorated-decl | binding` ([`GRAMMAR`](../../GRAMMAR) group 12) derives no nested group,
so a group inside a group is refused, and a group left **unclosed** is refused at the `unsafe` that opened
it rather than swallowing the rest of the file. Neither is pedantry about braces: a missing `}` makes every
declaration below it read as being inside, which is exactly how a `mut` binding in safe code becomes a
mutable global with nothing said.

**There is no standalone `unsafe fn`**, and that is the point rather than an omission. A marker on a
declaration propagates the obligation **outward**: every caller then has to know whether the thing it is
calling is unsafe, and so does every caller of _that_. What the group offers instead is that a caller never
has to ask — what a group holds cannot reach it. A function whose body needs unsafety and whose
preconditions it can discharge itself writes the safe signature and vouches inside; one that cannot
discharge them belongs in the group with the things it touches.

The group's own rule **is** enforced: a `fn` declared inside a module-level `unsafe { … }` group is
unsafe, and naming it from safe code — calling it, or binding the bare name as a function value — is
rejected as `E3083`, with a place. Its callers are the other declarations in the group, which is what the
group is for, and an `unsafe { … }` block, where a safe function vouches for the call itself.

A foreign binding is one of those functions. It lowers to a function of its group whose body is the call
across the boundary, so calling it from safe code is the same `E3083`, and calling it from an
`unsafe { … }` block or from another member of its group is what runs:

```zerg
import "ffi"

unsafe {
 labs: fn (int) -> int = ffi.symbol("labs")
}

fn main() {
 print unsafe {
  labs(-42)
 }
}
```

A signature is held to the FFI-safe table where the binding is written: a type that is not FFI-safe is
_E4121_, and stops the build — a binding is a call the program makes, and unlike a `pub` declaration on
the export edge there is nothing to leave out.

```text
unsafe {
    fn raw_open(path: str, mut &db: handle?) -> int { sqlite3_open(path, db) }
}
```

The binding is **raw**: it mirrors the C contract exactly and carries none of C's error conventions into
Zerg. A C function that signals failure by `errno`, a return code, or a `NULL` result returns those raw
to Zerg; the **thin, hand-written wrapper** — running the call inside `unsafe` — is what maps them into
the null-safety model: `res.ok_or(err)`, an early `return nil`, or a constructed `Either`. Nothing's
automatic, and that's exactly what keeps the mapping explicit and auditable.

### Buffers

A `list` whose element is a **fixed-width number** — `byte`, `int`, `uint`, `float` or `rune` — is laid out
in its buffer exactly as C lays out an array of that number, so a binding lends C the list's **own storage**
rather than a copy. One such parameter is **two adjacent C arguments**, the data and its length, the
`(buf, len)` shape C APIs are written in:

| Parameter      | C arguments               | C may                                     |
| -------------- | ------------------------- | ----------------------------------------- |
| `list[T]`      | `const T *data, size_t n` | read `n` elements, for the call           |
| `mut &list[T]` | `T *data, size_t n`       | read and write `n` elements, for the call |

The length is the list's own, taken at the call, so C is never told a length the buffer does not have. An
empty list is a null `data` and a zero `n`. C cannot change the length: to receive "up to `n`" bytes, make
the list `n` long, let C fill it, and keep the prefix its return says it wrote.

**A write needs the storage to be this list's alone, and the boundary makes it so.** A list's buffer is
**copy-on-write**: `kept := buf` shares it, and a write through one name is never seen through the other.
C's write is not a Zerg write, so the binding **unshares** a `mut &` buffer before the call — a buffer
another holder shares is copied first, one nobody shares is lent as it is. The program is never asked to
prove uniqueness, and no call is refused for lacking it.

```zerg
import "ffi"

unsafe {
    strnlen: fn (list[byte]) -> int = ffi.symbol("strnlen")
    bzero: fn (mut &list[byte]) = ffi.symbol("bzero")
}

fn main() {
    word: list[byte] = [104, 105, 0, 33]
    print unsafe { strnlen(word) }
    mut buf: list[byte] = [7, 7, 7]
    kept := buf
    unsafe { bzero(buf) }
    print buf
    print kept
}
```

It prints the length C counted, what C wrote, and the copy the write did not reach:

```text
2
[0, 0, 0]
[7, 7, 7]
```

A list **coming out** of C has no length the boundary could trust, and a list of anything but a fixed-width
number has no C layout; both stay refused at the binding (E9121, above).

### Linking a C library

**The build names the libraries; a binding module never does.** A binding states the ABI — which symbols
it calls, with which signatures. Which library provides them is a fact about the machine the program is
built on: the same `cblas_dgemm` binding is Accelerate on macOS and OpenBLAS on Linux, and a `-L`
directory is one machine's path. Written in the module, that choice would need a platform conditional in
the language. So there is **one way** to name a link input, and it is `zerg build`'s command line:

| Input              | Means                                       | Handed to the link as |
| ------------------ | ------------------------------------------- | --------------------- |
| `-l <name>`        | link the C library `<name>`                 | `-l<name>`            |
| `-L <dir>`         | search `<dir>` for the libraries `-l` names | `-L<dir>`             |
| `--framework <fw>` | link the macOS framework `<fw>`             | `-framework <fw>`     |
| a `.c` file        | vendored C, compiled by the same `cc`       | its object            |

Each may be repeated. The entry is the one `.zg` file named; every `.c` beside it is compiled with the
program's compiler, dialect and `--target` and linked with it, on every build — its object is never read
back from the cache, because the headers it includes are not inputs this driver reads. Only `--emit bin`
links, so a link input on any other stage is refused rather than dropped. A build that names none links
exactly what it always did: the C library and the runtime, nothing else. `zerg test` names none.

A binding's Zerg name becomes a C symbol `zg_<name>` (Exporting a package, above), so a vendored C
function must not be called `zg_<name>` for a binding name the program declares, or the link reports a
duplicate symbol.

This program links the system sqlite — `zerg build db.zg -l sqlite3` — and runs:

```zerg
import "ffi"

unsafe {
    sqlite3_open: fn (str, mut &handle?) -> int = ffi.symbol("sqlite3_open")
    sqlite3_exec: fn (handle, str, handle?, handle?, handle?) -> int = ffi.symbol("sqlite3_exec")
    sqlite3_changes: fn (handle) -> int = ffi.symbol("sqlite3_changes")
    sqlite3_close: fn (handle) -> int = ffi.symbol("sqlite3_close")
}

fn main() {
    mut raw: handle? = nil
    if unsafe { sqlite3_open(":memory:", raw) } != 0 {
        print "cannot open"
        return
    }
    db := raw!
    print unsafe { sqlite3_exec(db, "CREATE TABLE t (x INTEGER)", nil, nil, nil) }
    print unsafe { sqlite3_exec(db, "INSERT INTO t VALUES (1), (2), (3)", nil, nil, nil) }
    print unsafe { sqlite3_changes(db) }
    print unsafe { sqlite3_close(db) }
}
```

It prints each call's status and the inserted row count:

```text
0
0
3
0
```

Without `-l sqlite3` the same build stops at `zerg: link failed`, after the linker's line naming
`sqlite3_open` as undefined; with `-l` naming a library that is not installed, after the linker's line
saying it cannot find that library.

## Errors across the boundary

**An abort never crosses.** An abort (`OverflowError`, `DivideByZeroError`, `UnwrapError`, any _raised_
error) is a Zerg stack unwind that runs scope cleanup (see Language Reference); a C frame has no such
cleanup and Zerg does not own C's unwind path. So when an **exported** `pub` function (or a Zerg callback
C invokes) aborts, the unwind **traps at the boundary** — it **terminates the process** rather than
tearing through the C caller's frames (there is no Zerg `main` stack to stop at when C is the caller). To
hand a C caller a failure it can read, **demote the abort to a value at the edge with `guard`**, so the
exported function returns an FFI-safe result instead of unwinding:

```text
pub fn parse_port(s: str) -> int? {
    return guard { parse_int(s) }.ok()                 # an overflow inside becomes nil, not a trap
}
```

In the other direction, a **`Either`/`T?` value** crosses as an ordinary tagged union (or, for a
pointer-shaped `T?`, a nullable pointer) when its payloads are FFI-safe — recall `Result[T]` is not, so
export a concrete error type or `T?`. The C caller reads the **discriminant** to tell the sides apart.
Expected failure is data both sides can inspect; a bug is an abort that never leaves Zerg. (The concrete
C layout of that discriminant is a deferred detail — see Open questions.)

## Concurrency across the boundary

Zerg's concurrency — `spawn` on the cooperative scheduler, and `chan` — is **runtime-internal and does not
cross**. `chan` and coroutine handles are not FFI-safe and may not appear in a foreign binding's signature
or on the exported surface; results and completion still travel by channel **inside** Zerg only.

- **A blocking foreign call blocks its OS thread.** The scheduler multiplexes many coroutines onto few
  OS threads; a C call that blocks (a syscall, a sleep) parks the whole underlying thread, so coroutines
  sharing it do not advance. Prefer non-blocking C APIs, or treat a long blocking call as
  thread-occupying. How the runtime sizes or grows that thread pool is an implementation detail (TBD).
- **A `Ref[handle]` crossing coroutines** shares one foreign resource whose thread-safety Zerg cannot
  vouch for — it never sees the C-side state. Serialize it the ordinary way: give the handle to **one
  owner coroutine** and message it (the actor pattern, see [Coroutines & Channels](../code/coroutine.md)), unless
  the C library is itself thread-safe.
- **Callbacks (C → Zerg)** are allowed only as a **non-capturing, FFI-safe top-level `fn`** handed over
  as a plain C function pointer. Such a callback runs on **whatever thread C invokes it from** — not a
  Zerg-scheduled coroutine — so it must not assume a scheduler context, and an abort inside it **traps at
  the boundary** exactly as in an exported function. Its context is decided: C's `void* userdata` is a
  **`handle`** on both sides — the program passes one to the registering call, and the callback receives
  it back as a `handle` parameter. A function value does not cross yet (E9121, above), so neither does
  the callback nor its context.

## Consistency with the rest of the language

FFI adds no exception to the existing models — it mostly falls out of them:

- **Coherence & the orphan rule** are untouched: specs and existentials are not FFI-safe, so a `(type,
spec)` implementation never appears at the C boundary.
- **`main`** is unaffected — a library build has no `main`.
- **The prelude & std** _are_ the import mechanism: the `handle` token and the symbol-binding facility
  are **stdlib**, riding on the language-level `unsafe` boundary and `Ref[T]`; std may also offer
  convenience helpers (e.g. a `str` ⇄ C-string bridge), under the same rules above.
- **Testing** treats foreign bindings and exported code as ordinary code under the usual visibility rules;
  a black-box test may link the generated header, exactly as a C dependent would.

## Open questions

Deferred for a later design pass — none blocks the model above:

- **C-width integer aliases** so a foreign binding can name C's platform-width integers, not just Zerg's
  fixed widths. The names are decided (`c_int`, `c_uint`, `c_long`, `c_ulong`, `c_size`, `c_ssize`); what
  is open is whether each is a distinct type or a boundary-only spelling of a Zerg width.
- The concrete **C layout of a tagged union** (discriminant type, variant values, member names,
  alignment) that a C caller reads as `.tag`.
- Whether a foreign-invoked **callback may `spawn`**; its context is a `handle` (Concurrency, above).
- The exact **stable-symbol scheme**, and whether a per-declaration **link-name override** is offered.
- Library mode on a non-FFI-safe public declaration: **skip-with-diagnostic** (current lean) vs. a hard
  error.
- The scheduler's policy for **blocking foreign calls** (thread-pool growth) — a runtime detail.
- Whether the import facility will ever bind **ABIs other than `"C"`**; only `"C"` is defined today.
