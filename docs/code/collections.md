# Zerg Collections

Zerg's built-in containers — **`list`**, **`map`**, **`set`**, plus the fixed-size **`[T; N]`** array —
one canonical type per role, no variant zoo. They're just ordinary **scope-owned values**, built on the
[Language Reference](../language.md). Also in [繁體中文](collections.zh-TW.md).

| Type        | Role                        | Element / key requirement | Iteration order     | Status |
| ----------- | --------------------------- | ------------------------- | ------------------- | ------ |
| `list[T]`   | an **ordered sequence**     | any `T` (no bound)        | index order         |        |
| `map[K, V]` | an **associative** table    | `K: Eq + Hash`            | **insertion** order |        |
| `set[T]`    | a **unique-membership** set | `T: Eq + Hash`            | **insertion** order |        |
| `[T; N]`    | a **fixed-size array**      | any `T` (no bound)        | index order         |        |

The `map` key requirement above is the intended one; this phase a key — and a **set element**, which is the
same question — is restricted to **`int`** or **`str`** (see [Keys](#keys--eq-free-hash-explicit) below).

A **set has no literal**: `{1}` cannot be told from a one-statement block, so it is built through its
**constructor** — `set([1, 2])` from a list, and `set()` at a
[typed position](../core/types.md#typed-positions), whose type says what it holds (`s: set[int] = set()`,
`return set()`). Written where nothing says, `set()` is _E4100_. It is a `map` whose value nobody
wrote: the same hashing, the same insertion order, the same value semantics, and it renders as `{1, 2}`.

Richer shapes are compositions, not new built-ins. `list[byte]` is the raw byte sequence (indexable, may
hold a NUL); `str` stays a separate immutable primitive (below).

## Values, not references

A collection is a **scope-owned value**: **copy-by-value** (the compiler elides or moves when safe), freed
at scope exit, **no aliasing** — copying gives the holder **its own** elements and **retains**
(refcount-bumps) any
**reference-counted** element it holds: a `chan`, a `Ref[T]`, a `str`, or the boxed tail of a recursive
type. That is exactly the memory rule — the value-type parts are copied, the reference-counted parts shared
(see [Values & Memory](../core/memory.md#copy-vs-reference-semantics)). There's no shared container hiding behind two
names: you share for **reading** with an immutable pass, for **mutation** with a `mut &` parameter; a
collection sent over a channel is copied like any other payload.

## Mutability — one per-binding knob

Mutability is the ordinary **per-instance** axis: a **single knob** unlocking _both_ content edits and
rebinding — the Rust `let mut` / Swift `var` model, not a variable-vs-elements split.

- **`mut xs`** — may **edit elements** (`xs[i] = v`), **grow/shrink** (append, insert, remove), and
  **rebind** (`xs = other`). Edits and growth are `mut this` methods, like a struct's mutators.
- **plain `xs`** — **fully frozen**: fixed _contents_, though its length is still a runtime value on the
  heap. (You may still `:=` re-declare the name — a _new_ binding, the old one `del`-ed — never a mutation.)
  For a fixed _size_ known at compile time and laid out inline, reach for a `[T; N]` array (below).

So one `list` type is both a frozen sequence (plain) and a growable vector (`mut`); **only a `mut`
collection can modify its elements**.

> **[not yet]** Of the growth methods named above, only `append` is built: `insert` and `remove` are each
> refused by name on both `list` and `map`, and each container answers with its own code — _E9056
> NotImplemented: the list method `insert` — this compiler has `len`, `append` and `get`_ and _NotImplemented: the
> list method `remove`_ on a `list`, _E9100 NotImplemented: the container method `insert`_ and _E9100
> NotImplemented: the container method `remove`_ on a `map`. So a collection grows at its end and does not shrink
> at all. Each name is quoted rather than described, because each container's code is split by a list of
> names — `E9056`'s and `E9100`'s alike, one half a form that is coming and the other a method the language
> does not have — and `make method-gaps` reads these markers to hold both lists to them: a method promised
> here and missing there is refused for good, and one listed there and promised nowhere is a compiler
> promising a form alone.

```text
xs := [1, 2, 3]            # frozen: xs.append(4) and xs[0] = 9 are errors
mut ys := [1, 2, 3]
ys.append(4)               # grow  ·  ys[0] = 9  # edit  ·  ys = [2, 4]  # rebind
```

## Keys — `Eq` free, `Hash` explicit

`list[T]` takes **any** `T` (only the structural ops every value has). A `map` key / `set` element needs
both **equality** and **`Hash`** — a key compares by `==` and hashes. Neither is automatic: equality is
opt-in via **`derive(Eq)`** (or a hand-written `impl Eq`), and **`Hash` is likewise explicit** — a type gains
it through `derive(Hash)` or by hand — keeping "what can be a key" an opt-in, `safe by default` choice. The
author owns the contract the compiler can't check: **equal ⇒ same hash**. Because a key is **copied in** as a
frozen snapshot, even a `mut` collection is usable as one.

A **`struct`** or an **`enum`** is a key through its own `Eq` and `Hash`, derived or hand-written: two keys
`eq` calls equal are one entry. One missing either is _E4119 a map key of type P — a key is compared with
`Eq` and found with `Hash`, and `P` has no `Hash`_, which the program closes with `#[derive(Eq, Hash)]`.

An integer (`int`, `uint`, `byte`, `rune`), a `bool` and a `str` are keys through the `Hash` the language builds in,
and a **tuple** is one when every part is: `{(1, "a"): 3}` is a `map[(int, str), int]`, and `set([(1, 2)])` a
`set[(int, int)]`. A tuple holding a part with no `Hash` is refused for that part, under that part's own code.

> **Status.** The rest of the intended rule — **any `Eq + Hash` type** as a key — is **[not yet]**: a typedef or a
> container is _E9052 NotImplemented: a map key of type … — it needs `Hash`, and this compiler has one for an integer,
> a `bool`, a `str`, a tuple of those and a declared struct or enum that implements it_. A **`float`** key is a
> different answer and not a `[not yet]` one: [Derive & Default Behavior](../core/derive.md) refuses `Hash` on any
> `float` field, so there is no day it retires on — _E4079 a map key of type float — a key needs `Hash`, and a `float`
> has no equality a hash can agree with_.

## Access — `[]` asserts, `.get` checks

Indexing mirrors the force-vs-check split of `!` / `?`:

- **`xs[i]` / `m[k]`** — the element **by value**; **aborts** on a bad index or missing key
  (`IndexError` / `KeyError`). A bad index is a **bug**, just like overflow.
- **`xs.get(i)` / `m.get(k)`** — the checked path → **`T?`** / **`V?`**, for when you expect absence.
- **`x in xs` / `x in s` / `k in m`** → `bool`; on a `mut` collection **`xs[i] = v`** sets in place. A list
  is **scanned** and a map **hashes** — same question, different cost — and the value looked for meets the
  element type like a value entering any other [typed position](../core/types.md#typed-positions), so
  `72 in bytearray(…)` is a byte.

> **A list is scanned with the `==` its element has**, whatever the element is: a declared type through its
> `Eq`, and a container, a tuple or an array [by its parts](#order--equality) — so `[3] in [[1, 2], [3]]` is
> `true`. The value looked for stands on the left of each comparison, the way it stands on the left of `in`,
> and the scan stops at the first match. An element type carrying **no** `Eq` is _E3118_, which the program
> closes itself by writing `#[derive(Eq)]` on the type; an unnamed element with such a part is refused for
> that part (_E4020_).
>
> **[not yet]** A `map` or a `set` hashes instead, and a container has no `Hash` here: `k in m`
> for a `map[list[int], V]` is _E9052 NotImplemented: a map key of type list[int] — it needs `Hash`_, the
> refusal that map already meets where it is built.
>
> **Every one of these says `in`, and none of them says `==`.** The rule `in` asks IS the equality rule —
> which is why the codes are shared with `a == b` rather than doubled — but a program containing `x in xs`
> contains no `==`, and a message quoting one sends its reader through their own file looking for it. The
> remedy differs with the site too: where a value is compared you can unwrap it, and at an `in` the thing
> with the wrong element type is the COLLECTION.
>
> An element the language gives **no equality at all** is a third answer and a permanent one, and it is
> `==`'s own: a **channel** or a **function value** is an identity — _E4034 a chan[int] is an identity
> rather than a value, and the language gives it no equality_ — and a **carrier** may hold nothing to
> compare, _E4038_. `in` compares its elements with `==`, so where `==` means nothing `in` means nothing,
> and the reader is told by the code they would have met writing the comparison out.

```text
first := xs[0]                 # aborts if empty
name  := m.get(id) ?? "anon"   # checked, then default
```

`get` is built on both. `xs.get(i)` answers the element where `i` names one and nothing where it does not, a
negative `i` included, and `m.get(k)` answers the value or nothing — so the `m.get(id) ?? "anon"` line above
reads a map with no `k in m` in front of it, and neither form aborts. What comes back is a **copy**, as every
optional a program holds is. A `set` has no `get`: `has` is the whole of what it can be asked.

### Checks a loop proves

Every `xs[i]` checks its index, and inside a counted loop that check can be the loop condition said again.
Where it provably is, the compiler leaves it out; the answer, and the iteration an `IndexError` is raised on,
never change. There is no switch that turns the checks off.

The proof needs all of these:

- the loop is `for i in <literal>..hi` — an exclusive range whose start is an integer literal, so `i` is
  never negative;
- the read is `xs[i]`, with `i` that loop's own variable, and it reads rather than writes;
- `xs` is an **immutable** list — a by-value parameter or a binding without `mut` — bound before the loop.
  Its length cannot change while the loop runs, because a list is a value and no other holder can resize
  this one.

When `hi` is `xs.len()` itself, the read has no check at all. Any other such list is checked **once**, ahead
of the loop: if it is at least `hi` long, a copy of the loop with no checks runs; if not, the original loop
runs with every check, and raises where it always did. So a dot product checks nothing per element:

```zerg
fn dot(xs: list[int], ys: list[int]) -> int {
    mut s := 0
    for i in 0..xs.len() {
        s = s + xs[i] * ys[i]
    }
    return s
}
```

A body that holds another loop is not copied, so its reads of a second list keep their checks. Everything
else keeps them too: an inclusive or open range, a `mut` list, `xs[i + 1]`, a start that is not a literal. Arithmetic
is not elided: `+`, `-` and `*` still raise `OverflowError`. `make elide` holds both halves.

## Slicing — read-only subranges

A **subrange** — `xs.slice(a, b)`, the elements `[a, b)` — is an ordinary **read-only `list[T]` value**,
not a borrow: it never writes back into its parent, so there is **no aliasing** and no borrow checker, and
it obeys the same copy-by-value model as any collection.

A slice is a **snapshot**: taking it copies the elements `[a, b)` into a fresh buffer, each one the way a copy
of it would be (Values & Memory), so it costs O(b − a). It never shares its parent's storage. A window into
that storage would keep the whole parent alive for as long as any slice of it lives, a leak no reader of the
program can see; so a short slice of a long list holds only its own elements. Copying a whole list (`ys = xs`)
is the copy-on-write case; a slice is not.

So code that reads a large region reads it **by offset**, not by slicing: a lexer keeps the source and an
index, scans with `xs[i]` (O(1)), hands a helper the list and a pair of bounds rather than `xs[lo..hi]` —
passing the list itself is a copy-on-write share — and materializes a `str` only when it keeps a token.

An **open-ended** slice runs to the end: `xs[2..]` is `xs[2..xs.len()]`, a fresh list like any other slice,
and `xs[xs.len()..]` is the empty one. A slice of the whole list is `xs[..]`, **sugar** for `xs[0..]` and the
spelling `zerg fmt` writes (`F412`); `zerg desugar` writes it back out (`D106`).

> **[not yet]** The **method** spelling is what is unbuilt: `xs.slice(a, b)` is _E9056 NotImplemented: the
> list method `slice`_. The
> **`x[a..b]`** slice-index sugar is built and correct — `xs[1..3]` yields a fresh two-element `list`,
> `xs[0..=2]` a three-element one, each an independent value — so a subrange is written with the bracket
> form until the method lands. The read-only snapshot rule above is the semantics of both.
>
> A slice with no **lower** bound is not a form at all: a lower bound is MANDATORY in `GRAMMAR#range-expr`,
> so `xs[..2]` is not waiting to be built — it is _E2071 a range with no lower bound — write `xs[0..n]`_ (the
> bare `xs[..]`, with no bound on either side, is the whole-slice sugar above and not this form),
> which also names the list PATTERN `[a, ..rest]` as a different form this compiler does not have.
>
> **[not yet]** A growth method needs a PLACE, and a MAP INDEX is one this compiler cannot take the
> address of: `m["a"].append(3)` is _E9049 NotImplemented: `append` MUTATES its list, and `a map index` is
> a value rather than a place_. A list index already is a place — `xs[0].append(3)` edits in place — and
> nothing here makes a map's element different. A **slice**, a **call result** and a **literal** are not
> waiting for anything, because a subrange is a read-only value and a written value has no storage at all:
> _E4081 `append` MUTATES its list, and `a slice` is a value rather than a place — bind it to a name
> first_. A store asks the same question of its target: `m["a"].n = 2` and `xs[0..1] = [3]` are _E3012
> cannot store through a map index_ and _… a slice_ — set the whole element (`m["a"] = v`) instead.

A map is built with the literal and not by calling its type: a postfix `[ … ]` is an index, so GRAMMAR derives
no call of `map[str, int]`, and `map[str, int](…)` is _E2094 `map[…](…)` is not a constructor — … an empty map
is the literal `{:}`_, typed by what it is bound to.

## Order & equality

`list` walks in index order; `map`/`set` in **insertion order** — deterministic, no hash-ordering surprise.
Iterating reads each element **by value** (elidable to read-only by-ref); to edit in place, bind `mut x`
(a by-ref, requiring the collection be `mut`). Two collections of one type compare with `==` / `!=`:
`list`s compare **in order**, and `map`s / `set`s compare **order-insensitively** (insertion order governs
iteration, never equality). Each element is compared by its own `==`, so a collection compares exactly
when what it holds does: over a `list[N]` whose `N` has no `Eq` it is _E4020 `==` on a list[N], which
compares its N: a N has no `Eq`_. The two sides are one type, and a literal is typed by its own elements —
`bs == [1, 2]` over a `list[byte]` is `E3046`, and `xs == []` is `E3034`.

```text
for x in xs { total = total + x }         # read
for mut x in ys { x = x * 2 }             # edit in place
```

## Iterating & mutation

Within a `for … in xs`, `xs` is **frozen against structural change** — appending, inserting, removing,
growing/shrinking, or rebinding it inside the loop is a **compile error** — so an iterator can **never be
invalidated** (no dangling cursor, no runtime fail-fast check). This is a **local** rule — the loop knows
the collection it walks — so it needs no borrow checker and costs you nothing at runtime. Editing an
**element** in place (`for mut x`) stays fine: it never moves the cursor.

`for mut x in ys` binds `x` to **the element's slot** for the round, over a `list` or an array: every edit —
an assignment, a field or an index written through `x`, a `mut this` method, a `mut &` argument — lands in
`ys` as it is made, so leaving the round by `continue`, `break`, `return`, a `?` or an abort keeps what the
round had already changed. It is a write through `ys`, so `ys` must be one this scope may write (_E3006_), and
the freeze above is what keeps the slot where it is — which is why `ys` must be a place spelled by names,
fields and literal indexes, as the freeze spells it (_E3164_ for a call result or a computed index). A map, a
set, a `str`, a range and a channel have no slots to bind (_E3163_). Value semantics hold across a copy: a
body that writes `zs = ys` and then edits `x` changes `ys` alone.

The freeze sees a **path** as well as a bare name, and what says two of them are the same collection is
that they are **spelled the same way**: `for x in p.xs { p.xs.append(v) }` and `for x in xs[0] {
xs[0].append(v) }` are both `E3089`. That is the local rule read one step further out rather than an
aliasing analysis, which value semantics makes unnecessary — one written path names one place. An index is
part of the spelling only when it is an **integer literal**: `xs[i]` would compare equal to another `xs[i]`
whose `i` had moved on, and refusing on that would be a rule about a spelling rather than about a place.

**Handing the walked collection to a `mut &` parameter is refused too**, and it is the one spelling that
leaves the loop's body: a `mut &` is a writable name for the caller's own storage, so `for x in xs {
grow(xs, x) }` is a structural change whatever `grow` does with it. The rule stays local by refusing the
**borrow**, at the call, rather than by reading the callee.

**What holds the walked collection is frozen with it.** Inside `for x in p.xs`, a write to `p` could grow or
replace `p.xs` without ever spelling it, so the write is `E3089` where it is written — a `mut &` of the holder
(`grow(p, x)`), a `mut fn` called on it (`p.grow(x)`), a rebind of it (`p = Box([x, x])`), or a mutating
method on a holder that is itself a collection (`for x in xs[0] { xs.append([x]) }`). **Holds** is read off
the spelling too: the written place is the walked path cut short at a `.` or an index, in the same binding.
So `p` and `p.inner` both hold `p.inner.xs`, `p` does not hold `pq.xs`, and a `p` the body declares for itself
is another `p`. Reading `p`, calling its non-`mut` methods, passing it by value, lending a sibling field
(`bump(p.n)`) and assigning an element (`p.xs[0] = 9`) are no structural change and compile. The index rule
above holds here as well: `grow(ps[i], x)` inside `for x in ps[0].xs` compiles, and the loop still walks the
list as it stood when the loop began.

To transform in place, use a single `mut` method whose internal walk is controlled (`xs.retain(pred)`), or
rebuild (`xs = xs.filter(pred)` — a rebind after the loop). To accumulate while reading `xs`, append to a
**different** collection.

> **[not yet]** Neither alternative exists: `xs.retain(pred)` is _E9056 NotImplemented: the list method
> `retain`_ and `xs.filter(pred)` is _NotImplemented: the list method `filter`_, so a transform is written
> as a `for` that appends into a second `list`, and a rebind after the loop.

## Fixed-size arrays — `[T; N]`

A **`[T; N]`** is a **fixed-size array** — `N` values of `T` laid out **inline** (on the stack, or within
its enclosing value), with **no heap and no `Ref`**. Its length **`N` is part of the type** and fixed at
**compile time**, so `[int; 3]` and `[int; 4]` are **different types** with no implicit conversion between
them. This is the one thing a `list` cannot be: a `list[T]` is heap-backed and its length is a runtime
value, whereas an array's size is known statically and its storage is inline — which is why an array, not a
`list`, is what maps to a C `T[N]` field (see [FFI](../runtime/ffi.md)) and what you reach for when layout matters.

`N` is a **compile-time constant** — an integer literal, a top-level or **type `const`** (see
[Type constants](../core/specs.md)), or an arithmetic/bitwise combination of those folded by the compiler
(`[int; ROWS * COLS]`). It is never a runtime value and never a **function call**: Zerg does no general
compile-time evaluation, so `[int; f(x)]` is an error.

```text
xs: [int; 4] = [1, 2, 3, 4]     # a list literal, typed as an array by its target — length must be 4
buf := [0; 256]                 # bare := — this is a list[int] of 256, NOT an array [int; 256]
row := [b'\0'; WIDTH]           # WIDTH is a top-level const — also a list under bare :=
```

An array is an ordinary **value**: copy-by-value copies all `N` elements (bumping any contained `Ref`), it
is freed at scope exit, and it never aliases — exactly the container value model. Everything else falls out
of the rules already stated for `list`:

- **Build** — the list literal `[a, b, …]` is **context-typed**: a `list[T]` by default, an array when the
  target is `[T; N]` (its length is checked at compile time — _E3139 a [int; 3] slot takes 3 element(s) and
  this literal has 2_). The **fill form `[v; N]`** makes **`N` copies of `v`** — the way to build a large
  collection without spelling every element; there is no implicit zero-fill. Under a bare `:=` the fill form
  builds a **`list[T]`**, not the array type `[T; N]`.

  Each element is a typed position of its own, so an untyped one adopts: `xs: [float; 2] = [1, 2]` holds
  `1.0` and `2.0`. What is context-typed is the **literal** and never a list: a list binding, a call's
  result, and a `match` or `if` whose arms are literals are `list[T]` values — an arm is not the slot's
  position — so none of them fits an array slot (_E3033 cannot bind list[int] to a [int; 3] binding_).

  The **count is the same compile-time constant** an array length is — a literal, a name whose binding
  folds (module-level or local), or the arithmetic over them: `[0; 256]`, `[0; ROWS * COLS]` and
  `[b'\0'; WIDTH]` are one form. A count that does not fold — a value read at run time, a call — is an
  error **at the fill**, not at the binding it names, because the fill is the line that wanted a
  compile-time value; so is a negative one, since a count is how many copies to make.

  `v` is evaluated **once** and copied `N` times, which is what "N copies of v" means: a fill whose element
  expression has a side effect or an observable cost runs it once, not `N` times. Every copy after the first
  is a real copy, so a fill of a `str` or a `list` gives `N` independent elements rather than `N` slots
  sharing one.

- **Access** — `a[i]` by value, bounds-checked → `IndexError`, with a constant index outside `[0, N)` caught
  at **compile time** (_E3140 `5` is outside [int; 3]_); `a.get(i) -> T?` is the checked path. `mut a` edits
  elements in place (`a[i] = v`) but can **never grow or shrink** — the size is in the type
  (_E3141 an array answers `len`_); a plain `a` is frozen.

  > **[not yet]** `get` is unbuilt — _E9112 NotImplemented: the array method `get`_ — as is `slice` below.
  > An element is read with `a[i]`, whose bound is checked at run time.

- **Length** — `a.len()` is `N`, itself a compile-time constant.
- **In a signature** — a function is generic over the length through a **value generic**,
  `fn sum[N: int](xs: [int; N])`, with `N` inferred from the argument and never written at the call site.
  In the body `N` is the length, as a value and as a type's length (`ys: [int; N]`), and each distinct
  length is its own specialization.

- **A named length** — `N` in `[T; N]` is a **const-expr**, so it may be a name: `const W: int = 4` and
  then `[byte; W]`, or arithmetic over such names. It is resolved **over the whole program** before any
  two types are compared, which is what makes `[byte; W]` and `[byte; 4]` **one type** rather than two —
  the length is part of the type, and two types meet long before anything with a constant table runs.
  Declaration **order does not matter**: the table is a fixpoint, so `const B = A * 2` may sit above
  `const A = 2`.

  What a name may be is exactly what the build can **fold**: a literal, or arithmetic over names that are.
  A name nothing declares, and one whose value is a call, are both _E3153 an array length names `…`, and
  no compile-time constant this build can FOLD answers to it_.

  > **[not yet]** A constant reached through an **import** is the one const-expr a name cannot answer —
  > _E9111 NotImplemented: an array length reached through an import_. Lengths resolve by NAME over the
  > merged program, so two modules declaring `WIDTH` would be one key; telling them apart is module
  > identity, which this compiler settles for a call and not for a length.

- **Iterate / derive / slice** — it implements `Iterator` / `Iterable` (`for x in a`, and `for mut x in a`
  in place), and derives **element-wise**: an array derives `Eq` / `Ord`
  (and, when built, `Hash` / `Encode`) exactly when its element type `T` does — two same-type arrays then
  compare (and hash) element-wise. There is **no** blanket auto-derived `Object`; equality comes only from
  `derive(Eq)` on the element. `a.slice(p, q)` is intended to yield a **read-only `list[T]`** view — the COW
  bridge from an array back into the list family — but the `slice` **method** is **[not yet]** — _E9112
  NotImplemented: the array method `slice`_ (see [Slicing](#slicing--read-only-subranges)).

  > **[not yet]** The SUBSCRIPT spelling is unbuilt for its own reason, and it is a question about the
  > language rather than about this compiler: `a[1..3]` is _E9117 NotImplemented: a slice of [int; 4] — an
  > array's length is part of its type, so what a slice of one would BE is not yet specified_. A `list`
  > answers a range subscript with a fresh `list[T]`; an array's would have a type that depends on its
  > bounds, and nothing has said what that type is. Copy into a `list` and slice that.

## Strings & bytes

`str` is a **distinct immutable primitive**, not a collection — it iterates as `rune` and is **not
indexable**. Bridge through **`bytearray(s)`** (raw bytes, may hold a NUL) or **`runearray(s)`** (code
points). Each names a list rather than a new type: **`bytearray` IS `list[byte]`** and **`runearray` IS
`list[rune]`** — interchangeable with the spelled-out form in every position, and **not** a strong typedef
(`type X = Y`, [Types](../core/types.md)). The set is **closed** at these two. Going the other way, build a
string by collecting into a `list` and converting with
**`str(...)`**, which **validates** the
`str` invariant (valid UTF-8 from bytes, no embedded NUL) and **raises** on violation — for untrusted
input, `guard { str(bytes) }` demotes that to a `Result[str]` (the checked path from the error model; no
separate constructor). Editing text always yields a **new** `str`.

`str` implements **`Ord`**, **`Hash`**, and **`Add`** — catalogued in the
[Specs & Generics](../core/specs.md) (Built-in specs): it sorts lexicographically by code point, is a natural
`map`/`set` key (being immutable), and `a + b` **concatenates** into a new `str`. Build a string up in a
loop with that list-collect, not by repeated `+`, which would copy the whole
accumulator each step. A `float` implements neither `Ord` nor `Hash`, so it is never a sorted-collection
element or a key. (Rendering a non-text value to text — an `int` to `"42"`, `f"…"` interpolation — is
**[Formatting & Text](../runtime/format.md)**, built on `display`.)

## Deferred

Everything marked **[not yet]** above is deferred with the feature it names. One shape is deferred without
being specified anywhere else: an **ordered variant** — a sorted `map` / `set` keyed on `Ord` rather than
`Hash` — if the need proves real.
