# Zerg Specs & Generics

How Zerg abstracts over behavior — the `spec` interface, generic bounds, spec-as-type existentials,
and the built-in specs every type gets. Part of the [Language Reference](../language.md). Also in
[繁體中文](specs.zh-TW.md).

Behavior comes in two tiers. A type may define **inherent methods** — its own behavior, usable only
when you hold the concrete type. **Abstraction**, however, always goes through a **`spec`**: a named
interface of behavior — method signatures, some carrying a **default body** (below) — and **never
fields**, **never an associated type**, and **never an associated value** (Associated types and values,
below). Satisfaction is **nominal**: a type
must explicitly declare it implements a `spec`, and there is **one canonical implementation per
(type, spec)** pair — a **parameterized** spec counts its parameters into the pair, so
`Indexable[int, T]` and `Indexable[Range, list[T]]` are distinct, each with its own canonical impl
(Resolving a parameterized spec, below).

A `spec` is the sole mechanism for abstracting over behavior, so it plays three roles — the **bound**
on a generic parameter, the interface a type **conforms** to, and (below) a **type** in its own right.
The built-in behaviors are specs too, not compiler magic: `Err` is the `Error` spec, and equality,
ordering, hashing, iteration, and opt-in conversions are ordinary stdlib specs. A type's inherent methods
need not belong to any spec; **only what a spec guarantees is ever abstractable**.

**A spec bound is the complete interface to a generic type.** In code generic over `T`, the only
operations available on a `T` value are the methods its spec bound declares — its fields and any
inherent methods are invisible. So:

- The **empty `spec`** is a valid bound, satisfied by every type, but it guarantees **no** behavior:
  such a `T` supports only the structural operations every value has from the memory model — copy it,
  `del` it, pass it, store it, or send it over a channel — not a single method.
- **Equality, ordering, and hashing are opt-in, never automatic.** There is **no auto-implemented
  `Object` spec** and no implicit `==`. A type gains structural equality (`==` / `!=`) only through
  **`#[derive(Eq)]`** or a hand-written `impl Eq`, a total order through `derive(Ord)`, and a hash through
  `derive(Hash)`; comparing two values of a type that has no `Eq` impl is a compile
  error. The structural memory operations above are the exception, because they are properties of the
  representation rather than behavior a spec abstracts. The compiler-owned **structural derivation** that
  backs `derive` (built for **`Eq`**, **`Ord`**, **`Hash`**, **`Encode`** and **`Decode`** on a `struct` and
  on an `enum`, payload or not) is the
  [Derive & Default Behavior](derive.md) reference.

A `spec` may also be used **as a type**, not only a bound: a spec-typed value holds any implementing
type — heap-boxed, single-owner, scope-owned, and **dynamically dispatched** (the method to run is
picked at runtime from the value's real type). Erasure is **one-way for the value** — once boxed, the
concrete value is hidden and **can never be recovered** (no downcast, no reinterpret; the only route to a
concrete type is to have kept it, never to un-erase one). Its **identity** is a separate matter: **`x is
T`** asks whether the boxed value's concrete type is `T` and yields a plain **`bool`**, read off the
dispatch identity the box already carries (Type tests, below).

**There is no `dyn`, and there will not be.** Both encodings of an existential are already here: the **open**
one is a closure — a struct of function values over a captured implementer, which is what
[`#[obj]`](#obj--a-specs-methods-held-as-values) generates — and the **closed** one is an `enum`, whose
`match` gives back the concrete type. A `dyn` keyword would be a third spelling of the first, with a vtable
where the closure already is. Two things stay out whatever else changes: a **per-instance header**, which
would make every value pay for a use site most programs do not have and would still not solve heterogeneous
size; and an **object-safety gate**, since the matrix `#[obj]` already refuses by is the same one.

On a boxed value, **unary** operations dispatch to the real type and work: its spec methods, plus `debug`,
and the structural memory ops (`del`, pass, store, send). A box is copied by binding it, never by a method:
`g := e` builds an independent box (a contained `Ref` refcount-bumps), and `e.copy()` is _E3131_, the
finding any type gives for a method it lacks. The **binary same-type** operations — `Eq`'s `==` / `!=`, `Ord`
comparison, and so `Hash` keying — **do not**: their `other: This` operand is exactly the concrete type erasure
removes, and `is` tests only identity, never supplying it. Two boxed values are therefore **never
comparable by value**. Box a value to dynamically dispatch its spec's methods; to compare, sort, or key
it, keep the concrete type (a monomorphized `[T: S]` bound).

The same bar falls on two further member kinds: a spec's **associated functions** (`fn This.zero() -> This`
— receiver-less, so a box gives nothing to dispatch _from_) and its **generic methods** (a vtable
holds one entry per type, not one per type-argument). Each needs a **named concrete type**, so each is a
compile error **on an existential** — never a ban on using the spec as a type, only on that call, exactly as
for the binary ops. So there is **no object-safety gate**: a spec is **always usable as a type**, and the box
offers precisely what dispatches through `this` alone — re-boxing a `This`-returning result as the same spec.

A spec **used as a type is built**. `fn go(g: Greet)` takes a box, `g: Greet = En(7)` builds one, a
`list[Greet]` holds a mixed set of them, `g.hello()` dispatches through the witness table the box carries,
and `g is En` reads that same table. A box is a counted cell that owns its payload: copying one builds an
independent cell — a spec value is a **value** — and it is given back when its scope ends, like every other
owned value.

> **[not yet]** A spec **nothing implements** has no witness table, since the table is written from an
> `impl`. It is still a type — `fn go(g: Greet)`, a field, a `list[Greet]` and `g is En` compile with no
> implementer — but a call or a rendering through it is _E9118 NotImplemented: a call to `hello` through the
> spec `Greet` while nothing implements it_. A parameterized spec is narrower: `c: Conv[str]` beside only an
> `impl Conv[int] for A` is `E9118` at the type itself.

A box **renders**. The witness table carries a rendering beside the copy and the drop, filled with the
payload's own — so `print sk` on a `Sink` shows the `Stderr` or the `Chan` it holds, and a `list[Shape]`
prints each element as its own type.

A **parameterized** spec is a type too, and it is the third role finished: `fn go(c: Conv[int])` takes a
box, `list[Conv[int]]` holds two implementers, and one type may implement a spec at **two** arguments —
`impl Conv[int] for A` beside `impl Conv[str] for A` gives two boxes that dispatch to their own. The key is
`ast.spec_key`'s throughout: the witness tables were already keyed by name **and** arguments, and the
members are seated under the same key.

Each of the three member kinds a box cannot serve is refused at the call: a **binary same-type** member is
_E3155_, and so are `==` and `!=` on two boxes, any `==` that compares a box as a part (`[e] == [f]`), and
`in` over a collection of them (a box at a `T: Eq` bound is _E4010_); a **generic method** is _E3157_ — a
table holds one slot per required member and a generic one would need one per type argument — and an
**associated fn** is _E3160_, through a box or through the spec's own name.

Concrete-bound generics are **monomorphized** in the emitted C — the compiler emits a separate
specialized version for each concrete type — while a spec used as a type is the one place codegen uses
dynamic dispatch. **Type arguments are solved from the call**, structurally: a `list[T]` parameter given a
`list[int]` decides `T`, so `max(a, b)` needs no `[int]` written. A parameter no argument mentions is a
compile error rather than a guess, and a **bound is checked at the instantiation** — that is where a
concrete type first exists to check it against. There is **no subtyping** between concrete types, so
generics are **invariant**: `list[Cat]` is not a `list[Animal]` — abstract over a family with a spec bound
(`[T: X]`), not subtype substitution.

A generic **`fn`**, a generic **`struct`**, a generic **`enum`** and a generic **method** are all built, and
so is a bound naming more than one spec — `T: Eq + Show` is a conjunction, and the spec that is not met is
the one the refusal names. A method carrying its own `[U]` on a type carrying its own `[T]` resolves both
lists: the receiver decides `T` because it is the first parameter, and the arguments decide `U`.

> **[not yet]** A parameterized spec bounds a **spec's own** type parameter nowhere: `spec Ix[K: Same[int]]`
> is _E9001 NotImplemented: a parameterized `S[…]` as a bound — this compiler carries a spec's type arguments
> only on an `impl`_. A function's and a struct's bound take one — `fn go[T: Conv[int]]` and
> `struct Holder[T: Conv[int]]` both build — so the position is one, not "anywhere".

```refused E9001
spec Same[T] {
 fn same(o: T) -> bool
}

spec Ix[K: Same[int]] {
 fn at(k: K) -> int
}

fn main() {
 print 1
}
```

An **implementation** (a type satisfying a spec) carries no visibility marker of its own: coherence
requires a `(type, spec)` pair — parameters included — to resolve to the same implementation everywhere,
so an implementation can be neither hidden nor duplicated — it is in effect exactly where both its type
and its spec are visible. Implementations are written for a **declared type**, concrete or generic, and a
spec's for a built-in scalar too — `Box[T]` may implement `Iterator`.

An `impl` whose target carries type arguments is built when the target is a **declared** generic type:
`impl Atomic[int]` and `impl Show for Box[int]` are implementations of those specializations, keyed by the
applied name the type itself carries. Two of them on one template are two implementations, not one — which
is what the bare-name key used to make impossible.

A **built-in container** target is not, and that is the language's answer rather than a gap: _E2099 an
`impl` on `list[int]` — a built-in container is not a declared type, so there is no name to key an
implementation by_. A `list[int]` has no name at all — it is a structure over an element — and an
implementation is keyed by one. A program that wants a list to meet a spec holds it in a `struct` and
implements that:

```zerg
spec Size {
    fn size() -> int
}

struct Ints {
    pub xs: list[int]
}

impl Size for Ints {
    fn size() -> int {
        return this.xs.len()
    }
}

fn main() {
    print Ints([1, 2, 3]).size()
}
```

An **inherent** `impl` on a built-in type is refused for good as well — _E3171 an inherent `impl` on the
built-in type `int` — an inherent impl belongs with its type_. That is the orphan rule below with both of
its owners missing: no spec's module can own an inherent impl, and the type's owner is the language.

A **spec's** `impl` on a built-in scalar is built: the spec is the program's, which is what coherence
asks. `codec`'s `impl Encode for int` is one, and it is what `int.decode(src)` and `x.encode(out)` reach.
A scalar meets a bound through such an impl, so `Box[int]` meets `T: Encode`.

An `impl` carrying its **own** type parameters is built, which is what `GRAMMAR#impl-decl` puts them there
for: `impl[T] Show for Box[T]` is ONE implementation standing for every instantiation of its target, and it
is materialized per instantiation the way a generic `fn` is per call. An inherent `impl[T] Box[T]` is the
same shape without a spec. A concrete `impl Box[int]` beside it implements what only that instantiation has,
and the two do not collide: they are implementations of two different types.

A parameter's **bound** is kept by both shapes alike: `impl[T: Show] Box[T]` is no implementation of
`Box[N]` while `N` has no `Show`, so its methods and associated fns are not there and a use that asks for one —
`Box(N(1)).get()` or `Box.make(N(1))` — is refused for the bound (_E4010_), even one whose body never asks it.

An **associated fn** of such an impl is reached through the bare type — `Box.make(3)` — and the impl's parameters are
solved from the call as a generic `fn`'s are, so `Box.make(3)` is `Box[int]`'s `make`. Or it is reached through the
instantiation written with its arguments — `Box[int].make(3)`, `Pair[int, str].make(1, "a")`
([`GRAMMAR#type-call`](../../GRAMMAR)) — which decides every parameter before the call is read. A parameter the fn never
writes, in its signature or its body, has nothing to decide — `fn one() -> int` is one body under every `T`. One it
writes that no argument decides is taken from where the answer lands, so `b: Box[int] = Box.empty()` is `Box[int]`'s
`empty`, and with no position it is refused (_E4009_).

A target reached **through a module** — `impl Show for shape.P` — is the ordinary way to make a foreign
type satisfy an interface you own, and the orphan rule above is what allows it: the impl is in the spec's
module. The name it resolves to is the **bare** one, because a type another module can reach is a `pub`
one and two modules declaring one public type name is refused; the qualifier is a separate claim about where
the type came from, and it is checked the way every other type position's is — an invented one is
`undefined name`.

An **inherent** `impl` on such a type is not allowed, and that is the orphan rule with one of its two
owners missing: there is no spec whose module could own it, so it belongs with the type.

A **blanket implementation** conditioned on a bound — one covering every type that satisfies some spec — is
not offered, keeping resolution decidable; and there is **no "every type" implementation** either, the
per-type opt-in `Eq` above included.

**A method is keyed by its name, and by the spec that declared it when the name alone is not unique.** A
type's methods share a single namespace — spec-declared and inherent alike — so a second `impl X for A` is
still _E4025 `A` declares … twice_. Two DIFFERENT specs that happen to declare the same method name do not
collide: `impl Show for P` beside `impl Tag for P`, each with a `label`, are two implementations, and their
two `label`s are told apart by the spec, as `impl Ix[int]` and `impl Ix[str]` are told apart by its
ARGUMENTS — which is also what gave [Types](types.md#into--an-ordinary-conversion-spec) its second `Into`.
Which one a use means is the narrowing rule under `#[obj]` below.

> **[not yet]** Three collisions are still one name. An INHERENT method beside them is _E4025 `P` declares
> `label` twice_, as the rule below says it must be; so is a collision with `Eq`, `Ord` or `Hash`, whose
> members an operator is lowered to by name, and one where either impl carries its own type parameters.
>
> One neighbour of the key is not built either. The ORPHAN half is enforced one scope in — an `impl`
> belongs in the spec's module or the type's, because a module is the only scope this implementation has
> and there is no package layer for the rule to reach.

## `#[obj]` — a spec's methods, held as values

`#[obj]` is what you write when you want a **heterogeneous collection**: on a spec, it generates a companion
**struct of function values** — one field per method — and a **generic wrap** that turns any implementer into
one. That struct is the **open encoding** of an existential (above), so a `spec` used **as a type** is this
same thing with the compiler doing the writing. Both are built; they differ in what they cost and in what
they can hold — an object is a struct of function values over a captured implementer, a box is one pointer
with a table beside it.

```zerg
#[obj]
spec Draw { fn draw() -> str }
```

is:

```zerg
struct DrawObj { pub draw: fn () -> str }
fn draw_obj[T: Draw](v: T) -> DrawObj {
    return DrawObj(fn () -> str { return v.draw() })
}
```

Two fences rather than one, because they are two spellings of the same declarations and not a program that
holds both: writing them together is _E3078 `DrawObj` is declared twice_.

**The openness comes from the wrap point**, not from anything at run time: `draw_obj` is monomorphized
per implementer, and what comes back has one type. So `list[DrawObj]` is heterogeneous with **no vtable,
no header on any value, and no downcast** — you may call what the spec declares, and you may not ask what
is inside. When you need to ask, the answer is an `enum` and a `match`.

Three shapes are **refused**, by the same test the delegating `derive` uses — does the rewrite exist:

- a **`mut fn`**: a wrapped value is a copy, so writing through it would change something nobody can
  reach. An object is immutable here;
- a method taking **`This`**: it needs the type an object has forgotten — that shape is what
  `#[derive(S)]` on an `enum` is for;
- anything that is **not a spec**: there are no methods to hold.

Because specs are nominal, two independently declared specs may share a method name. A type can still
implement both and be used as either one on its own — the ambiguity exists only where a single value
must satisfy **both at once** (a `T: X + Y` bound, a value typed as `X + Y`, or a bare `x.foo()` on a value
implementing both). Zerg rejects that at compile time rather than adding fully-qualified call syntax to
disambiguate — resolve it by narrowing the static context to one spec (a single-spec bound `[T: X]`, a
spec-typed value, or a body written inside one of the two impls); to share one method across specs, have them
obtain it from one shared spec. A bare `x.foo()` and a `[T: X + Y]` bound are each _E3154 `foo` on a P is
declared by more than one spec implementation, and this call says which by nothing_. Where a spec
may be implemented across package boundaries, and how coherence stays globally unique, is the
[Modules, Packages & Programs](../runtime/package.md) reference.

**A name resolved on a concrete value must name exactly one method** — the same anti-ambiguity rule, now at
a concrete call. An **inherent method may not share a name with any spec method the type implements**: a
compile error at the implementation. To give a type its own version of a spec method, **override** it
(dispatch stays canonical); inherent methods are for behavior _outside_ any spec, so a collision is a
mistake, not a priority to resolve.

**A spec may require a super-spec.** After the spec's name, `: Bound` names one or more specs every
implementer must **also** implement — `spec Ord: Eq` makes an `impl Ord` also require `impl Eq`, and a
`+` conjunction requires several (`spec Sorted: Ord + Hash`). A super-spec does two jobs: it is a
**precondition** (you cannot implement `Ord` without `Eq`), and it puts the super-spec's methods **in
scope on `This`** inside the spec's own default bodies — so `Ord`'s provided body may call `Eq`'s methods
on `this`. That is exactly the **cross-spec default-body reuse** a flat model would have to give up. A
super-spec is distinct from a **use-site** bound: needing several capabilities _at a call_ is still said
with a combined bound — `[T: Ord + Hash]`, the `+` reading as "and" — whereas a super-spec bakes a genuine
implementation dependency into the spec itself. Where a capability is merely shared, not depended on, it
can still be its own spec listed alongside the others in a bound.

## Resolving a parameterized spec

A **parameterized** spec folds its argument into an implementation's identity, so a type may implement
several at once — a sequence `Seq[T]` implements `Indexable[int, T]` (element access) and
`Indexable[Range, list[T]]` (slicing),
each keeping its own output type as a second parameter:

```text
spec Indexable[K, V] {
    fn index(k: K) -> V
}
impl[T] Indexable[int, T]         for Seq[T] { fn index(i: int)   -> T       { … } }
impl[T] Indexable[Range, list[T]] for Seq[T] { fn index(r: Range) -> list[T] { … } }
```

Because the parameter `K` appears in the method signature, a use `xs[k]` **resolves statically on `k`'s
type** — the compiler picks the unique impl whose `K` matches, by the same machinery that types an untyped
literal. Three outcomes, with **no default fallback**:

- **exactly one** impl matches the argument type → resolved, no annotation;
- **none** → an ordinary type error;
- **two or more** (only when the argument is an untyped literal fitting several `K`s) → a **hard compile
  error demanding an annotation**. It is never demoted to a warning or picked by a default: unlike an
  uncovered `match` (whose fallback is a loud `MatchError`), a mis-resolved impl has no safe fallback — it
  would silently run the wrong code.

Distinct concrete parameters never overlap, so resolution is well-defined; the open question is only which
of several matches a use means. A concrete-bound generic names the parameter directly
(`[X: Indexable[int]]`) or binds it fresh (`[X: Indexable[K]]` binds `K`), so **bounds are never
ambiguous** — only a bare use on a value with several impls is. For a choice made at **run time** rather
than by the argument's type, use an `enum` instead.

A parameterized spec may be implemented at **several** arguments. `impl Ix[int] for C` beside
`impl Ix[str] for C` both declare: a method is keyed by its name **and its spec's arguments**
(`ast.spec_key`), so the two `ix` are told apart by the very argument that distinguishes them. The
`Indexable[int, T]` / `Indexable[Range, list[T]]` pair above is therefore declarable, and so is a second
`Into`.

> **[not yet]** What has no answer is a **bare call**: `c.ix(5)` is _E3155_'s neighbour, _E3154 `ix` on a C
> is declared by more than one spec implementation, and this call says which by nothing_.
> Inside generic code the bound fixes the target; outside one there is nothing to read, and the
> three-outcome resolution this section describes is what would answer it.

```refused E3154
spec Ix[K] {
 fn ix(k: K) -> int
}

struct C {
 pub n: int
}

impl Ix[int] for C {
 fn ix(k: int) -> int {
  return this.n + k
 }
}

impl Ix[str] for C {
 fn ix(k: str) -> int {
  return this.n
 }
}

fn main() {
 print C(10).ix(5)
}
```

## Type tests — `is`

An existential hides the value but not its **identity** — the `x is T` test introduced above. It is not a
downcast and adds no reinterpret to the language ([Type Conversion](types.md)). `T` must implement the spec
`x` is typed as, else the test is statically impossible and rejected; on a value whose concrete type is
**already known** (not an existential) the answer is a compile-time constant.

Because `is` never yields the concrete value, it drives **control flow, not data access**: you may branch
on "is this a `T`?", but to read a `T`'s own fields you must **already hold the concrete type** — one you
never boxed. It composes as an ordinary `bool` — in an `if`, under `not` / `and` / `or`, or as a `match`
guard — needing no new pattern form. Its main use is dispatching on an **erased error's** type (see
[Null-safety & Errors](../code/errors.md)).

All three halves of the sentence above are built. An **error kind** compares the tag an `Err` carries; a
**boxed value** compares the witness table it was boxed against, which is the dispatch identity it already
carries; every other operand has a known concrete type, so the test is the compile-time constant this
section decides. A strong `type X = Y` is its **own** identity there: `m is Meters` and `m is int` are not
the same question. A type that does not implement the spec was never in the box, and that is a compile-time
`false` rather than a comparison against a table no program has.

A name that denotes **no type to compare against** is refused instead of answered: a `spec`, a name that
needs arguments (`list`, `Result`), a built-in alias (`bytearray`), and an error-carrier constructor (`Left`) — each is
_E9078 NotImplemented: `is P` — an `is` test compares the operand's own type against a named one here, and
`P` names no type to put on the right of it; GRAMMAR#cmp-expr takes any `type-name`, so this is a narrower
test than the grammar writes_. The refusal is what keeps `xs is list` from reading as a confident `false`
for a value that IS a list.

## Methods, `this` / `This`, and default bodies

A **method** is a function with a **receiver** — the instance it is called on, named **`this`**; the
receiver's own type is **`This`**. `This` names "the implementing type" wherever the concrete type is not
yet known — a same-type operand (`fn less(other: This) -> bool`) or the result of an **associated
function** (`fn This.zero() -> This`, a constructor — which, having no receiver, has no `this`) — and resolves
to the concrete type in each implementation. A **parameterized** spec's parameter (`Indexable[K, V]`) is a
**separate**, freely-chosen type — fixed per impl and folded into the (type, spec) identity. `This` alone
is the forced self-type, never a choice; there is no third, implementer-chosen kind (Associated types and
values, below).

A spec's methods come in two kinds:

- **required** — a signature with no body; every implementer must supply it.
- **provided** — a signature **with a default body**, written in terms of the required (and other spec)
  methods on `this`, never fields. An implementer **inherits** it or **overrides** it with a specialized
  version (a faster `contains`, say); an override must still mean the conventional thing, and the
  `(type, spec)` implementation stays canonical either way.

**An associated fn is written `fn This.name`**, in the spec and in the impl that supplies it. A bare
`fn zero() -> This` stays a method — a spec may require one that ignores its receiver — and a signature has
no body to tell the two apart, so the mark does. It is reached through a type: `Cents.zero()`, or `T.zero()`
in code bounded by the spec, which is what a monomorphized `T` is for. A `This.other()` in a member's body is
the implementer's own, and that body is either kind's: an associated fn can be required or provided.

```zerg
spec Zero {
 fn This.zero() -> This
}

struct Cents {
 pub v: int
}

impl Zero for Cents {
 fn This.zero() -> Cents {
  return Cents(0)
 }
}

fn zero_like[T: Zero](x: T) -> T {
 return T.zero()
}

fn main() {
 print zero_like(Cents(7)).v
}
```

The refusals are what the mark implies. An impl must agree with its spec on which kind a member is (_E3016_),
and so must an enum's variant, whose name would be reached by the same `E.zero`. `mut fn This.f` has no
receiver to mutate (_E2090_), and a body reading `this` has no instance to read (_E2091_). An inherent `impl`
takes no mark, since the body decides there (_E2089_). `#[obj]` holds a value's methods and delegating derive
hands a call to a variant's payload, and with no receiver neither has anything to work from (_E3162_, _E3161_).

A type parameter no argument mentions is solved where the answer lands
([Type System](type-system.md#how-a-type-is-decided)): `fn mk[T: Zero]() -> T` called as `a: A = mk()` is
`mk[A]`, and `a := mk()`, with no position to say which type, is _E4009_ at the call.

A provided body is held to field-blindness at the **spec**, where it is written: reading `this.n` there is
_E3138 `Greet.hello` reads `this.n`, and a spec is field-blind_. The mistake is in the spec and not in any one
implementer — the body is wrong for every type, including one that happens to carry an `n` — so it is reported
once, and reported even when nothing implements the spec yet.

**A `spec` member is never `unsafe`.** `GRAMMAR` derives `fn-sig ::= 'unsafe'? 'mut'? 'fn' …`, so the form
can be written, and it is refused with a reason rather than left unbuilt: _E4111 a `spec` member is never
`unsafe`_. The two words are different kinds of statement. `unsafe` says **who vouches** — the compiler makes
no guarantee and somebody takes responsibility ([FFI](../runtime/ffi.md)). A `spec` says **what a method
does**. How an implementation keeps its side — a foreign call, a raw load — is the implementation's business,
discharged where it happens with `unsafe { … }` in the body and not announced in the interface.

**So an implementation may not supply one either** — _E4112_, at the `impl`, with the place. That is the
same rule read from the other end, and it has to be at the declaration because of the **box**: reached on the
concrete type or through a bound the marker is visible and the caller rule finds it, but a box erases the
type and the witness table would hold the unsafe function directly. Safe code called one and printed its
answer with no diagnostic anywhere. An implementation may not promise less than the interface it supplies;
the requirement is what a caller reads, and a caller reading it never sees the concrete type at all.

An **inherent** method in a group is untouched: it supplies no contract, so there is nothing for it to
break. Everything that starts **no** member at all — `unsafe { … }` in a spec body among them — still gets
`E2036`.

So a spec with one required method can hand implementers many derived ones for free — `Iterator` derives
`map`, `filter`, `count`, … from `next` — and the `spec bound is the complete interface` rule then makes
**all** of them, required and provided, callable on a bounded `T`. These provided defaults are
**behavioral** — over methods, never fields; the separate **structural** tier, where the compiler reads
a type's shape to generate an impl, is the [Derive & Default Behavior](derive.md) reference.

A method or function may carry **its own type parameters**, stacked on the receiver's: `map[U](this, f:
fn(T) -> U)` adds `U` beside the spec's `T` and the receiver's `This`, each **monomorphized** per concrete
combination. A provided method may be generic too — that is exactly what lets an adapter change the
element type (`T` → `U`).

**Dispatch is uniform.** Every spec method, required or provided, resolves to the type's **canonical
implementation** — its override if it has one, else the default. So a default body that calls another spec
method reaches the type's override (a defaulted `count` built on `next` uses an overridden `next`) — there is
**no static-dispatch exception for defaults**, and the mechanism is the one already defined above. This holds
for a **direct call on a concrete value** as well: `c.provided()` runs the type's **override** if it has
one, else the spec's **default body** — with no boxing needed, so a provided method is not confined to the
dynamic-dispatch path.

## Associated types and values

A spec carries **behaviour and nothing else**. It declares no **associated type** — a type each impl fills
in, `type Item`, projected `This.Item` — and no **associated value** — a compile-time constant each impl
supplies, `BITS: int` required and `BITS := 32` provided. Neither is a member kind here, and neither is a
syntax the grammar derives: both are **refused by name**. An associated type is an output the **impl**
chooses, so checking a use of `This.Item` would need the impl in hand before the expression's type is
known — a type flowing backwards into inference. A parameterized spec says the same thing forwards: one
impl per argument (`Indexable[K, V]`, above) where an associated type was one output per impl.

> **[not yet]** Both halves are refused by name and neither is a form waiting to be built: writing one
> in an `impl` is _E9015 NotImplemented: an associated type binding `type … = …` in an `impl`_, and
> projecting one off the SPEC is _E9028 NotImplemented: an associated type projection `It.Item` — GRAMMAR
> lets a spec name a type its implementer supplies_. Projected off a bounded parameter instead —
> `fn take[T: It](x: T) -> T.Item` — the answer is `E3069 undefined name`T``, which is a type position
> that never learned the parameter and not this rule. What is left in an `impl`is not an item at all and says so
> without promising anything: _E2077`…`is not an`impl` item — GRAMMAR#impl-item derives a method, an
> associated value and an associated type\_.

An **unsafe method** is not among them, and it is not spelled with a marker: there is no `unsafe fn`
anywhere ([`GRAMMAR#fn-decl`](../../GRAMMAR)). A method is unsafe by its `impl` sitting inside a
module-level `unsafe { … }` group, which [`GRAMMAR#unsafe-item`](../../GRAMMAR) derives — and the caller
rule reads it in the same place it always did: calling one from safe code is _E3083_.

The cost lands on a **single-output protocol**. `Iterable[T]` can be implemented at several `T` where a
fixed `Item` could not, so what pins the element type is **coherence** — at most one such impl per type,
which the compiler already checks for every other (type, spec) pair.

A per-impl **constant** is written as an ordinary **type constant** (below) — a value the type gives
itself, which no spec demands.

## Type constants

A **type constant** is a per-type compile-time value, declared inside the type's `impl` as a
**`val-bind`** — `NAME := <const-expr>` — and read as `Type.NAME` (`This.NAME` from inside the type). Its
initializer is a **constant expression** — a literal, another constant, or their folded arithmetic — that
the compiler **substitutes at compile time**, running no code and having **no side effect** (folding is
implicit and independent of the `const` keyword, which only marks a shadow-proof binding). Because
construction is an ordinary **call**, a type can give itself its own canonical values:
`ORIGIN := Point(x: 0, y: 0)`, reached as `Point.ORIGIN`. Being a compile-time constant, an `int`-typed one
is usable **wherever a compile-time constant is** — including a fixed-array size (`[byte; Buffer.SIZE]`,
see [Collections](../code/collections.md)). Visibility is the ordinary `pub` / private knob.

It shares a production with the **associated value** that left this chapter, and the difference is the
whole reason it stays: nothing about a type constant points at a spec. It is a value a type gives itself,
which no spec demanded and **none can require** — a spec that wanted one would be right back to an output
the impl chooses. Use the constant form for a value that must **fold**, and an associated fn
(`fn max() -> This`) for one that must **run**.

It is **built**. `NAME := 32` inside an `impl` declares a constant reached as `Type.NAME` and never as a
bare `NAME` — which is what lets two types each have a `LIMIT`, and a module constant sit beside both.
Reading one a type does not have is _E4089 `P` has no associated value `NOPE`_, and that message replaces
an escape: before it, a type name lowered as a **value**, so `P.NOPE` became a member access on a type and
`cc` reported it against generated code.

The spelling is shared with an **associated fn**, and the impl's declaration tells the two apart:
`Type.name` is this constant when the impl declares `name := …`, and the fn as a value when it declares
`fn name` ([Functions](../code/functions.md)). _E4089_ is a type that declares neither.

## Built-in specs

Every built-in behavior is a spec, **gained by implementing (or deriving) it** — there is no
auto-implemented top spec, and none is implicit. The universal structural operations (`copy`, `del`, pass,
store, send over a channel) belong to the **memory model**, not to any spec bound
([Values & Memory](memory.md)); `copy` in particular is forced for every type and is never absent.
`debug` / `display` — the developer-facing and human-facing text renderings, `display` defaulting to
`debug` — belong to [Format](../runtime/format.md); a composite is rendered structurally, and an identity
is refused by name. Everything else is a spec a type **opts into**, a generic bound gating on it:

- **`Eq`** — structural equality, driving `==` / `!=`, gained by `#[derive(Eq)]` or a hand-written
  `impl Eq`; a channel or `fn` field compares by identity. It requires **both** `eq` and `ne` — an impl
  supplying only one is _E3017 `P` does not implement `ne`, which `Eq` requires_ — because `!=` is
  dispatched, not derived by negating `==`. A type with **no `Eq` impl cannot be compared** — `==` on it
  is a compile error, never a silent structural default.

  An **unnamed form** — a `list`, a `map`, a `set`, a tuple, an array — has no declaration to derive on
  and nothing a program could write, so it has `Eq` by Types' parts-inheritance rule: exactly when every
  part has it. `xs == ys` over two `list[int]`s compares, a `list[N]` meets a `T: Eq` bound when `N` does,
  and its `!=` is the negation — an unnamed form wrote no `ne` to dispatch to.

Zerg has **no instance-identity test** between two values: under copy-by-value distinct values are
distinct instances and there's no aliasing, so "same instance?" would be meaningful only for a channel —
too narrow to earn an operator. Equality, where a type opts into it, is the **structural** `Eq`. The
**`is`** keyword is a different question — the **type-identity** test `x is T` on an existential (Type
tests) — "what concrete type is boxed here?", never "are these two the same value?".

> **[not yet]** Of the built-in specs this section describes, these are declared by the compiler: **`Eq`** above,
> **`Ord`** and **`Hash`** below, the bitwise **`BitAnd`**, **`BitOr`**, **`BitXor`**, **`Not`**, **`Shl`** and
> **`Shr`**,
> **`Into[T]`** ([Types](types.md#into--an-ordinary-conversion-spec)), **`New[A]`**
> ([Types](types.md#new--the-checked-constructor)) and **`Iterator[T]`** (Iteration, below). `Error`, `Iterable`,
> the sealed `Ref`, and the
> other operator specs — `Add`, `Sub`, `Mul`, `Div` — do not exist as declarations at all, so they cannot be
> named: `impl Add for P` reports _error: E3013 no spec named `Add`_, the ordinary message for a spec nobody wrote.
> A type without `Ord` is refused by the operator rather than by the spec: `P(1) < P(2)` reports _E3044 operator `<`
> orders two numbers or two strs, and these are P and P_, which names the operand types and says nothing about the
> missing `Ord`. Several of the **behaviours** are built in and reachable without their spec — `+` concatenating a
> `str`, the error taxonomy `Err` names and the `message()` / `unwrap()` it answers, a `chan`'s refcounted close — but
> they are compiler-owned and a user type cannot join them, with a `#[derive(Eq)]` on the type or without one.
> Everything from here to the end of this chapter is specified against that gap.

The remaining specs are likewise **opt-in** — implement (or derive) the spec to gain the capability; a
generic bound gates on it:

- **`Ord`** — a **total** order consistent with `Eq`, defined by the single required **`less`** (`<`) and
  requiring `Eq` as a super-spec (`spec Ord: Eq`); `<=` `>` `>=` and sort derive from it with `Eq`, and
  `min` / `max` / `clamp` are ordinary stdlib helpers over an `Ord` bound — there is **no three-way
  `Ordering`** value, only `less` and `Eq`. `str` orders **lexicographically by code point** (== byte
  order, its UTF-8 being valid — not locale collation, a separate stdlib concern); `float` opts out of
  both `Ord` and `Hash` (rationale below).
- **`Hash`** — `map` / `set` keys. The method is `fn hash() -> uint`: where `eq` holds, the two `hash()`
  calls answer the same `uint`, and the converse is not required. `str`, being immutable, is a natural
  key. A `float` still opts out, below. A key needs `Eq` beside `Hash` — `spec Hash` names no super-spec,
  so the pair is asked for where the key is ([Collections](../code/collections.md)). Two equal `Point`s
  below are one element, so the program prints `2`.

```zerg
#[derive(Eq)]
struct Point {
 pub x: int
}

impl Hash for Point {
 fn hash() -> uint {
  return uint(this.x)
 }
}

fn main() {
 print set([Point(1), Point(1), Point(2)]).len()
}
```

- **`Iterator`** / **`Iterable`** — the iteration protocol (**Iteration**, below).
- **`Error`** (`Err`) — the error tier: `message() -> str`, `unwrap() -> Err?` (the underlying cause,
  `nil` if none), and `code() -> byte?` (an optional small code).
- **`Add` / `Sub` / `Mul` / `Div` / … and the bitwise `BitAnd` / `BitOr` / `BitXor` / `Not` / `Shl` /
  `Shr`** — the value operators (`+ - * / %`, `& | ^ ~ << >>`, indexing, …): operator overloading, below.
  Each bitwise spec requires one method named for it in lower case: `fn bitand(o: This) -> This` and likewise
  `bitor` and `bitxor`, while a shift takes its distance as an `int`, `fn shl(n: int) -> This` and `shr`.
  The prefix `~` is `Not`'s `fn bitnot() -> This`: it carries `bit` like its siblings, since `not` is a keyword.
  `str` implements `Add`, so `+` **concatenates** into a new string (see [Collections](../code/collections.md)).
- **`Into[T]`** — the conversion spec: a type declares what it converts to and generic code bounds on
  it; a conversion is always **written**, never applied by a position. It ships **no built-in impls** —
  between numbers the conversion is `T(x)`, and to text it is `str(x)`, which needs no bound because
  `display` is a **rendering** the language gives rather than a spec a type implements. That is not the
  same claim as "every type answers it": a **channel**, a **function value** and **nil** have no rendering
  at all, while a composite and an `enum` render structurally ([Format](../runtime/format.md)). See
  [Type Conversion](types.md#into--an-ordinary-conversion-spec).
- **`New[A]`** — the checked constructor: `fn This.new(a: A) -> Result[This]`. A type implementing it is built
  from an `A` by `T.new(a)`, which answers, or by `T(a)` outside its own file, which is `T.new(a)!`; the
  field-wise constructor is then sealed to that file. Every scalar has a built-in `new`, its conversion under a
  `guard` (`int.new(s)` is `guard { int(s) }`), and no program adds one (_E3170_). See
  [Type Conversion](types.md#new--the-checked-constructor).

**`Ref` — copy-by-ref (sealed).** Unlike every spec above, implementing it adds no behavior — it changes
a value's **representation**. A `Ref` type is **reference-counted**: copying bumps a shared count instead
of deep-copying, and its `drop(this)` runs **once**, at the last holder's scope exit. The compiler
supplies the counting and the by-ref copy; only the `drop` body is written. `Ref` is **sealed** — its
sole implementers are the built-in **`chan`** (whose `drop` is close) and the stdlib **`Ref[T]`** resource
box (see [Values & Memory](memory.md)). Ordinary code **uses `Ref[T]`; it never implements `Ref`** — so "is this value
shared by reference?" always has a definite answer: only `chan` and `Ref[T]` are.

**Operators desugar to specs**, so a user type may overload the value operators by implementing the
matching one — `==` / `!=` already route through `Eq`'s `eq` / `ne`, `<` through `Ord`, and `& | ^ ~ << >>` through
the bitwise specs, so the program below prints `5`. An overload must mean the
**conventional** thing (a `+` that is not addition is abuse, against `small and crisp`). The **logical
operators are keywords** — `not` (unary), and the **short-circuiting** `and` / `or` — over `bool` only,
yielding `bool` (no truthiness; cast with `bool(x)`): `and` skips its right operand when the left is
`false`, `or` when the left is `true`, and logical xor is just `a != b` (there is no `xor` keyword — it
cannot short-circuit, so it is an ordinary operation, not a keyword). These, and the null-safety
operators (`?`, `??`, `?.`, `!`), are **fixed constructs — never overloadable**; the bitwise symbols
(`& | ^ ~`, [Integer operations](types.md)) never collide with them.

```zerg
struct Mask {
 pub bits: uint
}

impl BitOr for Mask {
 fn bitor(o: This) -> This {
  return Mask(this.bits | o.bits)
 }
}

impl Shl for Mask {
 fn shl(n: int) -> This {
  return Mask(this.bits << n)
 }
}

fn main() {
 print (Mask(1) << 2 | Mask(1)).bits
}
```

`float` sits out `Ord` and `Hash` — its `NaN` breaks a total order and the `equal ⇒ same hash` law — so a
`float` is never a sorted-collection element or a key, and a composite **containing** one inherits this
transparently: a **derived `Eq`** compares the field with `==`, so it is **non-reflexive** for a
`NaN`, and the type gets no `Ord`/`Hash` either. To key or sort such a type the author **implements them
explicitly**, handling `float`'s two traps: a **reflexive** `eq` with **canonical `±0.0`** (equal, so
the two `hash()` calls answer the same `uint`) for `Hash`, and a **total order** (IEEE `totalOrder`,
`NaN` at an end) for `Ord`. A stdlib total-order/hashable `float` wrapper is deferred.

**Iteration.** An **`Iterator[T]`** has `mut fn next() -> T?` — the next element, or `nil` at the end. A
failure mid-stream is **raised**, so it never reads as an end and is never silently swallowed. That is the split
a channel's receive already makes ([Concurrency](../code/coroutine.md)), and it is the one an implementer can
write: `StopIteration` is not constructible (_E4063_). An **`Iterable[T]`** has `iter()`, producing a fresh
`Iterator[T]`. The element type is pinned by **coherence** rather than by a member kind: a type declares **at
most one** `Iterator[T]` impl, so `for x in X` has **one** element type — it binds `x: T` to each element, ends
at `nil`, and a raise leaves the loop as any raise does. **A channel is an `Iterator[T]`**: `ch.next()` is
`<-ch`, and `for v in ch` drains it, ending on a clean close and re-raising a producer crash. **A `list` is an
`Iterable[T]`**: `xs.iter()` answers a fresh iterator over it, and an adapter written on a list is asked of
one, so `xs.map(f)` is `xs.iter().map(f)`.

`Iterator` provides its **lazy adapters** from `next`. `map`, `filter`, `take` and `zip` each return a
**concrete adapter type** — `map` a `Map[This, T, R]` that is `Iterator[R]`, holding the source and the
closure — so a chain stays fully **monomorphized**, no boxing, and nothing runs until something asks for an
element. `fold` and `count` consume one, and `collect` gathers what is left into a `list[T]`. The program below
drives `next()` by hand, walks an adapter chain with `for`, and folds one: it prints `1` to `3`, then `4` and
`9`, then `14`. `for mut x in X` binds each element as an in-place `mut` — only when `X` is `mut`.

```zerg
struct Count {
    pub n: int
    pub max: int
}

impl Iterator[int] for Count {
    mut fn next() -> int? {
        return nil if this.n >= this.max

        this.n = this.n + 1
        return this.n
    }
}

fn main() {
    mut c := Count(0, 3)
    for {
        v := c.next() ?? break
        print v
    }
    for sq in Count(0, 3).map(fn(x: int) -> int { return x * x }).filter(fn(x: int) -> bool { return x > 1 }) {
        print sq
    }
    print [1, 2, 3].map(fn(x: int) -> int { return x * x }).fold(0, fn(a: int, b: int) -> int { return a + b })
}
```

> **[not yet]** `iter()` on the rest of what `for … in` walks is not built: a `map`, a `str` and a channel
> answer _E9107 NotImplemented: the method `iter` on a chan[int] — `for v in x` walks this value directly, and
> that is the loop an iterator would be handed to_. `Iterable[T]` is not declared, so a program cannot implement
> it for a type of its own; a type that implements `Iterator[T]` is walked by `for` directly. The CODE a reader
> meets for any other name is the RECEIVER's: a name no type declares is answered by the fallback of whatever
> type family the receiver turned out to be, and a `list`, a `map`, an `Err` and a carrier each have one of
> their own. `E3131` is the answer for a receiver with **no** family at all — an `int`, a `str`, a `struct`.
