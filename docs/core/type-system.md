# Zerg Type System

The concepts every type rule is derived from — what a type **is**, and how one is **decided**. Part of
the [Language Reference](../language.md). Also in [繁體中文](type-system.zh-TW.md).

[Types](types.md) holds the forms and the rules; this chapter holds only the concepts they hang on.

## What to remember

1. Numbers, `[]`, `{:}`, `nil`, and an untyped closure parameter **fit the slot they are in**.
2. Everything else **matches exactly** — crossing types is one **written** step, `T(x)`
   ([Type Conversion](types.md#into--an-ordinary-conversion-spec)).
3. When there is no slot, make one: the type goes **on the left** — `xs: list[byte] = []`.

The rest of this chapter says those three precisely.

## What a type is

Three **axioms** — they say what the words mean.

| Concept                       | In one line                                                                       |
| ----------------------------- | --------------------------------------------------------------------------------- |
| **identity is name and args** | a declared type is its name plus its type arguments; an unnamed form is its parts |
| **a conversion rebuilds**     | crossing types builds a new value; nothing views one type's storage as another    |
| **a type comes with nothing** | no `Object`, no `==`, no ordering, until `derive` or an `impl` gives it one       |

A `struct`, `enum`, `spec` or `type X = Y` is its **name**: two of identical shape are two types. A
generic is its name **and** its arguments — `Result[int]` is `Result[int]` wherever written. An unnamed
form — a tuple, a `chan[T]`, a `fn` type, an array, a `T?` — is its **parts**: two written the same are
one type, and a carrier is an ordinary type under that row, not a spelling of null or of an exception.

## How a type is decided

A **position** — the memo's slot — is what an expression is to the construct around it: the right of a
typed binding, an argument, a branch, a container element. It is structural, not syntactic — `(e)` is
the same position `e` was — and the exhaustive list is [Types](types.md#typed-positions).

Three **rules**, then three **consequences**, each one step from a rule.

| Concept                            | In one line                                                                    |
| ---------------------------------- | ------------------------------------------------------------------------------ |
| **a form may have no type**        | it takes the one its position wants, checked where it is written               |
| **a value never re-types itself**  | a conversion is written; nothing converts on its own                           |
| **one position, one type**         | expressions sharing a position end up one type; source order is never an input |
| **parts decide, positions demand** | a type comes up from its parts; a demand comes down to what has no type        |
| **inference is local**             | a type is fixed where it is written; no later use revises it                   |
| **ambiguity is an error**          | no unique answer and no declared default is a refusal, never a guess           |

These notes carry the rules into the language:

- **The five typeless forms** — a numeric literal (unconstrained it defaults, `int` or `float`,
  `GRAMMAR#literal`), the empty `[]`, the empty `{:}`, `nil`, and an untyped closure parameter
  (`GRAMMAR#closure-param`). Everything else brings its type with it. They are counted because the
  count is the claim: a form not on this list has a type, and a sixth would have to be added here
  before any rule below could be true of it.
- **A demand stops at parts.** It descends only through those five — never into an expression whose
  parts already decided — and an operator chain meets pairwise, each meeting its own position. An
  expression whose parts are **all** typeless has decided nothing, so the demand passes through it:
  `x: byte = 100 + 100` is byte arithmetic, and `x: float = 1 / 2` is `0.5`, because the literals take
  the type before the operator runs. A part that does not fit is refused where it is written — `300`
  in `x: byte = 300 - 100` — and the arithmetic that follows is the target's own, overflow and all.
- **A carrier moves the position in.** `x: int? = e` puts `e` against `int` — a position may **wrap**
  a value this way (a carrier, a spec's box); it never converts one.
- **A spec-typed position builds.** The spec's box goes around the value, one way — no cast comes back,
  and the one question left is `is` ([Specs & Generics](specs.md#type-tests--is)).
- **A call's arguments solve first, and where the answer lands fills the rest.** `T` comes from the
  arguments wherever one mentions it: `x: float = id(5)` solves `T = int` (the literal defaults at
  `x: T`), and the `int` answer is then refused at the binding — write `float(id(5))`. A parameter no
  argument decides comes from the position, the declared result matched against the position's type:
  with `fn mk[T: Zero]() -> T`, `a: A = mk()` is `mk[A]`. A position is a typed binding, a `return`, or
  an argument whose parameter mentions none of its callee's type parameters; `a := mk()` has none and
  is _E4009_. The demand never revises what the arguments solved and never converts the answer:
  **inference is local**, twice over.
- **A generic enum's variant has the same shape, and it is narrow.** A **variant solves the parameters
  it mentions and the position supplies the rest**: `e: Either[int, str] = Either.Left(1)` takes `Y` from
  the binding, because no variant of a sum type mentions every parameter — that is what a sum type IS.
  A struct's parameter no field mentions comes from the position the same way, and with no position it is
  `E4095` ([Types](types.md)); every value of a struct carries every field, so only such a phantom is left
  open. It applies **only** to the parameters a construction does not mention, and **only** where a
  position exists — a variant with none is _E3156_, naming what it left
  unsolved. It sits beside the wrap rule rather than against it: a position may already put a
  value into a carrier, and here it supplies a type the construction could not have known.
  A list or map literal joins what its variant elements solve, and the elements must agree, so a
  disagreement is refused whatever the order. A generic call reads such a variant against the parameter
  type it declares: with the `Two` and `P` of [Types](types.md), `gt[T](t: Two[T, int])` given
  `Two.L(P(1))` solves `T = P` from `L`. Where a generic call's answer lands never reaches the
  arguments the call is solved from: `tp(gk([Two.L(P(7))]))` is _E3156_, though `tp` takes a `Two[P, int]`.
- **An untyped list literal is typed as a binding types it.** A list literal with no declared type takes
  the type `xs := […]` gives it wherever it stands — an element of a tuple or of another such list, a
  `print` or `for` operand — and is refused where the binding would be: `(1, [1, "s"])` is _E3036_ exactly
  where `xs := [1, "s"]` is.
- **A literal's elements meet as an operator's operands do.** A list or map literal with no declared type
  takes the one type every element fits — the element has it, or is a literal adopting it — so
  `[1, 2.5]` and `[2.5, 1]` are both `list[float]`, and `[1, f]` is the `[f, 1]` it reads as. An element
  that fits no such type is _E3036_ in either order.

Nothing in this chapter runs ahead of the compiler any more. A spec used as a type is built, parameterized
or not, and a spec-typed position boxes what is written into it; an untyped closure parameter takes its type
from the function type the closure is checked against, and so does an omitted result type, at every typed
position.

Both compilers hold the rest, and say where: a position that converts, an operator whose operands are two
types, and a typeless form with no position to take one from are each refused with a place.

## Why these nine

Axioms say what the words mean; rules say what may happen; each consequence is a rule followed one step:

- **parts decide, positions demand** — a typed value may not be re-typed (rule two), so a demand can
  act only on what has no type (rule one).
- **inference is local** — a later use that revised a type would be the value re-typing itself.
- **ambiguity is an error** — with no demand and no declared default, any choice would be an input the
  rules do not grant.

That is the test this chapter is held to — a concept that is neither an axiom, a rule, nor a consequence
of one does not belong here, and a rule that needs a fourth is a rule that is not yet understood.
