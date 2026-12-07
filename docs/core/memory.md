# Zerg Values & Memory

How a value is owned, copied, and freed — scope ownership, copy-by-value, `mut`, `del` / `defer`,
and the `Ref[T]` escape hatch. Part of the [Language Reference](../language.md). Also in
[繁體中文](memory.zh-TW.md).

No garbage collector, no pointer syntax. Every value is **scope-owned** (freed at scope exit) and
passed **by value**. Copy-by-value is the semantics; the compiler elides copies when safe:

**Assignment gives the old value back.** Writing over a binding or a field releases what it held, and
the new value is materialised **before** the release — `s = s + x` and `xs = [xs[0], xs[2]]` both read
what they are about to replace, so the order is part of the rule and not an optimisation. A `for … in`
copies the collection it walks and releases that copy on every way out, `break` and an abort included.

`make mem-check` measures each of these: it runs the same program at 5 rounds and at 200 and requires
the live-allocation counts to be equal, so a value kept per round shows as a difference that grows.

- **Single flow** — an immutable value may pass by-ref invisibly; a mutable one falls back to a copy.
- **Across coroutines** — always copied: no shared mutable state, no data races; propagating a change
  back is the caller's job (e.g. via a channel).
- **Extract / return** — unwrap (`?`, `!`), `match`, and `return` copy out; the source is never
  invalidated. Move is only a silent optimization when the source is dead afterward.

A **spec-typed position allocates**, and it is the first wrap that does. Every other one is free: `x: int? =
5` sets a tag beside the value, and `Left(v)` and `Right(e)` pick a side of an `Either` — each a compound literal
with a tag in it, and no allocation anywhere. A spec-typed position has nowhere to put a value whose size it
does not know, so `sk: Sink = Stderr()` builds
a **counted cell** — `[ header | witness table | payload ]` — and the position hands on a pointer to it.

The cell is a **value**, not a handle. A second name for one is a second cell: the copy runs the payload's
own copy through the table, so `b := a` then a mutation through `b` leaves `a` where it was
(`spec_box_is_a_value`). Sharing is written, never inferred — that is what `Ref[T]` is for. And the cell is
given back at the end of the scope that owns it, like a `list` or a `str`: a by-value parameter releases
what the caller copied in, and a `list[Sink]` releases each element with the buffer.

Recursive and self-referential types need no pointer — declare the field directly (e.g. `Node?`, or an
`enum Expr { Num(int); Add(Expr, Expr) }`) and the compiler **auto-boxes the self-referential slot behind a
refcounted cell**. A recursive value therefore copies **by reference** (refcount-shared), not by deep clone:
copying bumps the cell's count rather than duplicating the whole chain, and the chain is freed at the last
holder's scope exit.

The freeing is exact. The cell's drop is the enum's own, a binding registers it where it is declared, and
an assignment gives the old value back after materialising the new one. Measured over a counting allocator:
200 rounds that each build and drop a 2000-node `enum L { Nil; Cons(int, L) }` end with exactly as many
live allocations as five rounds do (`make mem-check`).

> **[implementation-defined]** **How deep a value can be freed.** Freeing does not recurse on the C stack:
> every release the compiler generates drains whatever it gives back in the order a recursive teardown would
> use, whatever the value's depth or width. Copying a deep value, a derived `==` or `Hash` over one, and
> printing one do not recurse either. A copy shares: a `list` or `map` buffer is copy-on-write and an
> auto-boxed cell is refcount-shared. A derived `==` or `Hash`, and `print`, an f-string hole, `str()` and
> `.debug()`, walk a type that reaches itself over a stack of their own. What still recurses on the C
> stack is code that recurses through the value: a hand-written `eq`, `hash` or other method or function
> that calls itself on a part, and the bodies a derived `Ord`, `Encode` or `Decode` writes. Each is
> bounded by the stack, and reaching the bound is an ordinary `StackOverflowError`
> ([Errors](../code/errors.md)).
>
> One bound remains in freeing, because a **user-written `drop` action** is the only drop that runs
> Zerg code and the only one that can abort, so it is the only one that nests: a release made inside it
> completes before its next line. A **chain of them** — a `Ref(x, f)` whose payload holds the next such `Ref`
> — runs each link's action inside the previous one, and its depth is bounded by the stack.
> Reaching it is an ordinary abort, `StackOverflowError`, raised in the link that did not fit, and a `guard`
> around the scope that let the chain go catches it ([Errors](../code/errors.md)). It is still a full
> teardown: a `Ref`, `list`, `map` or channel the overflow's unwind releases is queued rather than dropped
> in place, and its drops run once the unwind lands — on the `guard` that catches it, before the `guard`'s
> value is seen, or, when nothing does, after the `StackOverflowError` line and before the process exits
> with status 1 — so no link's storage is leaked, whether the chain runs through `Ref`s alone or through a
> container. Every link's `drop` action starts exactly once: one the overflow stopped at its entry starts as
> the unwind lands, and one it interrupts after it began is abandoned like any aborted code — its `defer`s
> still run — and is not started again. The order shows: a `drop` action
> and an element's drop the unwind queued run after every `defer` it still had to run, not interleaved
> with them. Those actions run while the overflow is still unwinding, in its smaller reserve, so an
> overflow inside one is the named fault, not an abort a `guard` can catch ([Errors](../code/errors.md)).
> The depth of the chain is still bounded by the stack, so resources that deep want a `list` of `Ref`s
> indexed by position rather than a chain.
>
> **[implementation-defined]** HOW a value is torn down is this implementation's, not the language's: an
> explicit worklist is one way and a recursive free is another, and a program cannot tell them apart except
> by the depth at which the second one runs out of stack. What the specification pins is the order of the
> drops, the bound and the diagnosis, which is what a reader needs to write a structure that stays inside it.

---

**A `struct`'s layout is its declaration.** Fields sit in **declaration order**, the value is laid out
**inline** in its owner (no indirection beyond the recursive auto-boxing above), and the compiler **never
reorders** them — so a Zerg `struct` _is_ a C `struct`, field for field, at natural alignment with standard
padding. This falls out of transpiling to C, and it is what makes a struct **FFI-ready by default** (see
[FFI](../runtime/ffi.md)): there is no separate "optimized" layout to opt out of, so Zerg needs no `repr(C)` marker. (A
sum type's payload is likewise inline; only the exact C encoding of its discriminant is a deferred FFI
detail.) There is no tighter control: the **packed** and **alignment** decorators were dropped, since no program
names a layout in bytes and a wire format is an `Encode` / `Decode` impl (see [Decorators](decorators.md)).

Mutability belongs to the **instance** — the binding — not the type or any field: `mut x := …` makes
the whole constructed instance mutable (every field), a plain `x := …` keeps it immutable; a field
carries only visibility (`pub` or private). Zerg has no general reference; code shares storage only
through:

- **Mutable-ref parameter** (`mut &` param) — the one explicit by-ref path: the callee mutates the
  caller's (`mut`) variable in place. It is confined to the call — value positions (field, `return`,
  channel send) copy its current value, it can only pass onward to another `mut &` param, and it cannot
  cross a `spawn`. **Two `mut &` arguments never share storage** — a guarantee the callee relies on:
  static aliasing (`f(x, x)`) is a **compile error**, and where the compiler cannot prove it
  (`f(xs[i], xs[j])` with `i == j` at runtime) the call **aborts** (`AliasError`). A check is
  inserted only where `mut &` arguments could dynamically alias. A `mut fn`'s receiver is one of the call's
  `mut &` places, so `p.take(p)` is the same compile error.
- **Channels** — shared by ref across coroutines, for communication only.

Two elements of one `list` or array are told apart by their indexes. Two integer literals are decided at
compile time: `two(xs[0], xs[1])` builds with no check, and `two(xs[1], xs[1])` is _E3025 `xs` is given to two
`mut &` parameters of `two` in one call_. Two indexes that are each a literal or an **immutable** name are
compared before the call, which aborts with `AliasError` where they meet. Any other pair drawn from one
variable — a mutable index, an index that calls something, a field and its struct — stays `E3025`: the check
would evaluate the index a second time, and a name that can change could answer differently.

**Evaluation order is left-to-right.** Function arguments, operator operands, and the elements of a
`list` / `map` literal or a `set(...)` constructor evaluate **in source order**, deterministically — so a
side effect (a `mut &` argument, an abort) sequences predictably, unlike C, whose argument-evaluation order
is unspecified.

Binary operands, a call's arguments, a method call's receiver-and-arguments, and a struct construction's
fields are each **sequenced** where the order is observable: an operand after the first that can run code
makes the whole list evaluate into temporaries, in source order. An operand that cannot run code — a
literal, or a plain name read — is left where it stands, so the common `f(g())` and `x + 1` are unchanged.
The **short-circuit** operators — `and`, `or`, `??`, `?.`, and the `?` unwrap — are left-to-right in the
stronger sense that the right side is **skipped** when the left decides the result.

An **enum variant's payload** (`E.V(f(1), g(2))`) and a call through a **function value** are sequenced by
the same rule — they were the last two forms that handed their operands to one C construct and inherited
C's answer, and [`1g/evalorder`](../../examples/1g/evalorder) is the case that pins them. Two positions are
deliberately NOT sequenced, in both compilers: the built-in intrinsics and the built-in error
constructors. Neither can be told apart by a program that does not already know which C compiler built it,
and the boundary is drawn in the same place on both sides because `make oracle` compares them.

A form that reads an operand **more than once** is ordered by the same rule, and the trigger is the only
thing that differs. `v in lo..hi` is the one: the membership test is a bounds comparison, so it names `v`
at each bound — and where the run above exempts its first operand, because nothing precedes it, this one
cannot, because `v`'s second reading comes after the bounds. So the subject is evaluated **once**, before
either bound, and the bounds after it in source order: `f() in 1..10` calls `f()` exactly once.

**Reference-counted values** are scope-owning's one exception: a value whose type implements **`Ref`** —
the built-in **`chan`**, or a stdlib **`Ref[T]`** box — is shared **by reference**, not copied. The
runtime counts holders and frees it at the **last** holder's scope exit; everything else stays pure
scope-owned, no GC/refcount. Copying a value refcount-bumps any `Ref` value it (transitively) contains
and deep-copies the rest; a `Ref` value is shared, never duplicated. (As an **implementation detail**,
runtime `str` values the program produces are likewise refcounted internally and freed at last use — no
surface change.)

For the **explicit** ref-counted values, **refcounting is cycle-complete by construction**, so they need no
cycle collector and no weak reference: a `Ref[T]`'s referent is **fixed when the box is built** (to point
elsewhere, build a new `Ref`), and with values immutable by default and constructed bottom-up there is no way
to make an existing `Ref` point back at a later one — a reference cycle can never form, so the last-holder
free is always complete. (The lone pathological case — a `chan` buffering a reference to itself — is a
programmer error, not a checked one.) The one exception is the **auto-boxed recursive cell** above: because a
`mut` recursive field can be reassigned into a back-edge, a cycle _can_ form there — and, this phase, is **not
collected and leaks** (a bounded, documented MVP gap, the cost of allowing self-referential types directly).

## Copy vs reference semantics

Whether two names share storage is decided by one line, drawn between two disjoint categories:

- A **value type** — every scalar, a `struct`, a tuple, and the heap containers `list` and `map` — is
  **copied**. A scalar, `struct`, or tuple is copied inline; a `list` or `map` is copied **elementwise**, by
  this same rule. Two names of a value type therefore **never alias**: writing through one changes only that
  holder's own copy.

  A `list`'s or a `map`'s buffer realizes that copy as **copy-on-write** — the copy shares it and the
  elements are duplicated by whichever holder writes first. That is an **implementation detail**: no program can tell,
  because the duplication happens before any write the other holder could see. What it buys is that passing
  a collection to a function that only reads it, or handing one to a coroutine, costs an increment rather
  than the whole buffer.

- A **reference-counted value** — a `str`, a `chan`, a `Ref[T]`, and the **auto-boxed sub-nodes of a
  recursive type** — is **shared**: copying retains the existing cell (refcount++) instead of duplicating
  it, and the last holder frees it. A mutation reachable **through a shared recursive tail is therefore
  visible via every holder** of that tail.

A carrier owns **whichever side it holds**, and its drop and copy each carry one arm per owning side: the
Left's when the tag says Left, the Right's when it says Right. An optional has no Right and gets the Left
arm alone. A `Result[T]`'s Right is an `Err`, whose storage is the runtime's, so it needs neither.

> The **Left** half of this paragraph is closed. A carrier now has a copy helper, so a binding can register
> the drop the way every other owning type does: `got := <-c` releases its payload at scope exit, and so do
> a carrier passed as an argument, returned, held in a struct field or a `list[T?]` element, and the value
> `if v := <-c { … }` retains into its binding — which was a second leak, and did not need the carrier to be
> named at all. Measured over a counting allocator, 200 rounds against five (`make mem-check`).

Copying a composite applies the rule field by field — its value-type parts are copied and any
reference-counted part it contains (transitively) is retained. Because a `str` is immutable and a
`Ref[T]`'s referent is fixed at construction, the only place a shared mutation is observable is the
auto-boxed cell of a **`mut` recursive** binding:

```text
mut a := [1, 2, 3]                # value type
b := a                            # a copy — b is an independent list
a[0] = 9                          # a is [9, 2, 3]; b stays [1, 2, 3] — no alias

struct Node { value: int; next: Node? }
mut n := Node(value: 1, next: Node(value: 2, next: nil))
m := n                            # the struct is copied; its boxed `next` tail is refcount-shared
n.next!.value = 99                # reaches the shared tail — m.next!.value reads 99 too
```

### `mut` is a write permission, not a stability guarantee

A binding without `mut` cannot be written by the program. That says nothing about whether its bytes can change
from **outside** it. A heap list or map has no outside — nothing but the program can write it — so for those the
two coincide. A list that `fs.map` answered is a file's pages, and another process may write the file: an
immutable binding of it reads the new bytes, the way a read-only fd reads a file someone else changes.

- `b := a` is a copy that **shares the mapping**, so it sees such a change too.
- A **slice** — `a[x..y]`, or `a[..]` for the whole — copies the bytes. It is a snapshot, and the one way to
  freeze them.
- A write through a `mut` binding **never reaches the file**: the holder gets a private mapping first, and the
  kernel copies a page at its first write.
- A conversion that **validates** what it reads — `str(bytes)` — copies first and validates the copy, so a later
  outside write cannot invalidate a value that passed its check.
- A file truncated while it is held raises `IOError` at the first read past its new end, which `guard {}`
  catches.

## Drop order

At scope exit, locals drop in **reverse construction order** — last constructed, first freed — so teardown
mirrors setup. The order is pinned **inside an aggregate** too: a `struct`'s fields and an
`enum` payload's slots drop in **reverse declaration order**. A `defer` runs at block exit
on **every** path, **including the abort-unwind path**, and several `defer`s in a block run
**last-scheduled-first (LIFO)**, interleaved with the scope-owned frees and `Ref` drops of that same reverse
order.

A value an expression has built and not yet bound is given back on that path too — an operand held across
a later one, the parts of a literal or a construction already built. So are a call's **arguments**: when a
later argument aborts, or leaves by a `?` or a `??` that returns, breaks or continues, the arguments
already evaluated are released, and so are a method call's receiver and what a `spawn` or a `defer` has
stored of its own arguments. Once the call is entered they are the callee's, and its frame gives them back.

**Assignment** is a drop too: writing over a binding that owns something frees what it held, and the new
value is built **before** the old one is released — `s = s + x` reads `s` to make its own right-hand side.

Every type that owns something does that, and the question is the one `c_drop_fn` answers rather than a
second list of which types those are. It used to be only a recursive `enum` and a carrier: assigning over
a `str`, a `list`, a `map`, a tuple, a struct or a **held function** binding abandoned the old value, as
did writing over a **field** and the collection a `for … in` over a **map** copies to walk. Six shapes,
one missing half of one pair, and `make mem-check` now carries a case for each — `assign_list_literal`,
`assign_str`, `assign_list_value`, `assign_field`, `assign_fn_value`, `forin_map_copy`.

A **list literal** had a path of its own, and it lost twice. It re-initialised the destination and then
pushed the elements in, so the old buffer was abandoned AND a literal that reads what it replaces read
the emptied list: `xs = [xs[0], xs[2]]` raised _IndexError: index out of range_ on a correct program. It
is built beside the destination and moved in now, which is the same materialise-release-store every other
owning type takes.

The **force-unwrap's** copied payload was on that list too and measures clean: `p: str? = s` then `q!` in
a loop keeps nothing per round (`force_unwrap_copy`).

> A **tuple at scope exit** was on that list and no longer is. It had a copy helper and no drop at all, so
> `t := (1, s)` retained the `str` and nothing gave it back; it has a `_drop` beside its `_copy` now, and
> `make mem-check`'s `tuple_heap` counts it. That half was also why `(int, str)?` did not compile at all —
> a carrier decides what to emit from the drop question and its callers name it from the copy question, so
> the type those two disagreed about was named in C and declared nowhere.

A **`spawn`'s captured values are the coroutine's**, not the spawning scope's: the environment takes a
reference of its own for each one and HANDS IT OVER to the coroutine, whose by-value parameters give it
back when the body returns. That is one give-back per capture on every exit, the abort-unwind one included.

**A coroutine that never runs gives them back too**, and it is a different list. `main` returning ends the
program and whatever is still queued stays where it is, so a `spawn` the scheduler never reached has no
by-value parameter to hand anything to — the environment is handed to the runtime with a teardown of its
own, and the scheduler runs it once every worker has stopped. The two teardowns are exclusive: the body's
`defer` owns the environment from the instant its trampoline starts, and the runtime drops its pointer at
the same instant, so exactly one of them runs. `make mem-check`'s `spawn_unstarted` counts it.

A coroutine that started and is **parked** at the end is not this case and is not freed: giving its
captures back would mean unwinding a stack the language says is abandoned where it stands.

## `Ref[T]` — a resource that outlives its scope

`Ref[T]` is built. `Ref(x)` allocates the cell, `deref(r)` reads the payload back as a value, a copy retains
and the last holder releases — the same counted cell a `chan`, a `str` and a recursive type are already
held in. What a release runs is the PAYLOAD's own give-back: a `Ref[str]` releases its string, a `Ref[int]`
owes nothing. A `Ref` is an identity and has no `==` (`E4034`): compare what `deref` reads.

A **user-written `drop`** is the second argument: `Ref(raw, close)`, the form [FFI](../runtime/ffi.md) writes
for a foreign handle. It is what the cell runs when the last holder lets go, and it runs INSTEAD of the
payload's own give-back — the box carries one drop action, which is what a paired foreign free is. The
action is a NAMED function: the cell keeps one pointer, and a held function value carries an environment
beside it that there is nowhere to put (_E4097_).

Most cleanup is just memory, which scope exit frees automatically. A **resource whose release is not that
automatic free** — a foreign handle (see [FFI](../runtime/ffi.md)), anything that must be closed **exactly once** — and
that must **escape the scope that opened it** (returned, stored in a field, sent over a channel) is held
in a **`Ref[T]`**: a reference-counted box carrying the value and a `drop` action. Because it copies
**by-ref**, every copy names **one** resource, and `drop` runs **once**, at the last holder's scope exit
(or an explicit `del`). This is the guarantee a bare copy-by-value handle cannot give — two copies of a
plain handle would each try to free the one resource. Reach for `Ref[T]` **only when the resource
escapes**; a resource confined to one scope wants `defer` (below).

### `mut` is for owned fields — a handle's state is an effect

`mut` (and a `mut fn` method) track a change to a value's **own Zerg-owned fields**. The state _behind_ a
`Ref[T]` — a foreign handle's internal state: an OS file's position, a socket, a database cursor — is **not
part of the Zerg value's bytes**. It belongs to the resource, reached through a handle that copy-by-ref
never duplicates and construction fixes in place. Touching it is an untracked **effect** (like any I/O),
**not a mutation** — so a method that advances it needs no `mut`, and its receiver may be **immutable**: an
immutable `File` can still `read()` and advance its cursor, exactly as a C `const FILE*` can `fread`.

This is a real modelling choice. Put mutable state you **own** in a plain field and change it with a
`mut fn` on a `mut` binding — tracked, and subject to the no-aliasing guarantee above. Put a resource whose
internal state the **foreign side owns** behind a `Ref[T]` — an immutable handle with effectful methods,
needing no `mut`. The dividing question mirrors the `defer`-vs-`Ref[T]` one: **are you changing your own
bytes, or reaching state a handle owns?** Zerg has **no interior mutability** for owned fields — the same
"immutable by default, a `Ref`'s referent fixed at construction" that keeps refcounting cycle-free also
keeps an immutable binding honestly immutable.

## Re-declaration & shadowing

A name may be **re-declared** — in the same block or a nested one — and the new binding may differ in
type and mutability from the old. Re-declaration is **declare-del-declare**: the right-hand side is
evaluated first (so it may read the _old_ binding), then the old binding is `del`-ed (see below), then
the name is bound afresh.

```text
x := read()          # immutable
x := parse(x)        # RHS reads the old x; the old x is del-ed; the name rebinds to the new value
mut x := x           # shadow again — now mutable, seeded from the previous copy
```

A `const` takes no part in this: it is shadow-proof in either direction ([`GRAMMAR`](../../GRAMMAR)
group 4), so a re-declaration may neither take a `const`'s name nor mint a `const` over a name any
visible binding holds — the same block included.

Because the old binding is dead the instant the RHS finishes, `x := transform(x)` needs no copy — the
source is provably dead, so the move optimization applies and the old storage is reused.

## `del` — explicit early release

`del name` **revokes that name's access to its storage** before the scope ends. Freeing the storage is
only a _consequence_: it happens when the revoked access was the **owning** one and no other holder
remains; otherwise `del` merely ends this name's (or this borrow's) access early and the owner keeps
the storage.

| `del` target                          | Own? | Effect                                                          |
| ------------------------------------- | ---- | --------------------------------------------------------------- |
| local, by-value param, captured copy  | yes  | last access → **storage freed**                                 |
| `mut &` param (borrows caller's var)  | no   | ends this call's borrow → **not freed**; caller keeps it        |
| captured value, inside a closure body | no   | ends **this invocation's** access only; next call still has it  |
| channel, `Ref[T]`                     | ref  | revokes the name, drops a holder (refcount--); last one `drop`s |

> **Status.** The last row of the table is built. `del r` on a `Ref[T]` drops this holder at the statement,
> so the last one runs `drop` there, before the next line; `del ch` drops the binding's reference to the
> channel, and the last sender's closes the stream. A channel **parameter** borrows its caller's reference,
> so `del` on one revokes the name and leaves the caller's count alone.
>
> ---
>
> `del` of an **owning** value — a local `struct`, `list`, or `map` — frees its storage at the statement.
> The release the declaration registered is paid there and disarmed, so the scope exit and an abort past it
> pay nothing twice. A **scalar** `del` is untouched: there is no storage to free early, so revoking the
> name is the whole of what the statement means for one.

`del` can never dangle: revoking a borrow cannot free storage another name owns, and Zerg's existing
rules already stop an owner from outliving-then-freeing under a live borrower (a `mut &` parameter is
confined to its call; an escaping closure owns copies of its captures). The compiler knows statically
whether each `del` frees or merely revokes — only `Ref` values (channels and `Ref[T]`) carry a runtime
refcount.

`del` is **flow-consistent**: once a name is `del`-ed on any path, it is treated as dead on _every_
subsequent path (no runtime drop flags). A `del` inside one arm of an `if` therefore makes the name
unusable after the merge, symmetrically with the other arms.

A loop's **next iteration** is a subsequent path too. A `del` inside a loop body of a name declared outside
the loop is refused (_E3168_) unless a `return` comes right after it, or a `break` out of the one loop the
name is outside of; a loop's own variable is inside it, and a `del` of the name
a `for … in` is walking is refused even then (_E3169_): the loop reads its operand at every step and on its
way out.

**A channel is no exception.** `del ch` drops your hold _and_ revokes the name, so `ch` is unusable
afterwards — a later `ch <- v` or `<-ch` is a compile error (_`ch` is used after del_). It is therefore
**not** the way to signal "no more values": to end a stream while keeping the handle, use the channel-only
statement **`close(ch)`**; to end it by scope, let the binding's scope exit release what it holds. Both are
in [Coroutines](../code/coroutine.md). Use `del ch` when you are finished with the **name** as well.

## `defer` — cleanup at block exit

`defer expr` schedules `expr` to run when the enclosing **block** exits — on **every** path out,
**including an abort unwind**. It is the procedural tool for an effect bound to a scope — release a lock,
flush a buffer, close a scope-local resource — needing no type at all:

```text
{
    lock.acquire()
    defer lock.release()     # runs on every exit — normal, early return, or an abort inside risky()
    risky()
}
```

Three constructs share one axis — _when_ cleanup fires: `del` revokes a name **now**; `defer` fires at
**this block's** exit (in the order Drop order gives it); a `Ref[T]` drop fires at the **last holder's**
exit. The dividing line is a single question — does the resource escape its scope?
**No → `defer`; yes → `Ref[T]`.**

A **`with` block** scopes such a resource to a lexical region — and it is **purely syntactic** sugar over
the bare block that already does so: `with acquire() as y { … }` is `{ y := acquire(); … }`, and the
nameless `with e { … }` still binds, to a name only the compiler writes, because `e; …` would end the
value's life at that statement instead of at the `}`. It introduces **no fourth mechanism**: what runs the
release is the axis above, unchanged, and that axis already covers every exit including an abort.

A resource whose release is a **method someone must remember to call** is not a `with` case at all — it is
a `defer`, written out, in the block `with` just opened.

`with` is **built**, and it is exactly the expansion above and nothing else — it carries no teardown of
its own. `examples/18_scoped.zg` is the shipped demonstration.
