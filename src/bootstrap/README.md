# The Zerg bootstrap seed

English | [繁體中文](README.zh-TW.md)

A Go-hosted Zerg compiler whose only remaining job is to **build the self-hosting compiler
in `src/compiler/`**. It is a seed, not a product: once `zerg` compiles itself, everything
a user-facing toolchain does (`fmt`, `lint`, `test`, diagnostics worth reading) belongs to
the Zerg-written compiler, and the seed keeps only what the first build needs.

That single purpose is the design rule. The seed supports the `Zerg-boot` subset — the
slice of the language the self-host source is actually written in — and nothing else. A
program outside the subset is rejected with one line and a nonzero exit code; it is never
silently miscompiled.

## Usage

```sh
zerg0 build <file.zg>              # compile and link a binary (default --emit bin)
zerg0 build --emit c <file.zg>     # stop after emitting the C translation unit
zerg0 build -o out --keep-c f.zg   # choose the output path, keep the generated .c
```

`build` is the only subcommand. Failures print `file:line:col: message` on stderr and exit
nonzero — enough to locate the problem, no more.

There is no `--emit lib`, and so no C header and no report of what one leaves out
(docs/runtime/ffi.md): the seed builds a program, and the one program it has to build has a `main`.

## The bootstrap chain

```text
make build                        # or by hand, the three steps it runs:
go build -o bin/zerg0 ./cmd/zerg  # 1. the Go seed — named zerg0, not zerg
zerg0 build src/compiler/zergc_seed.zg -o bin/.zerg-stage1
                                  # 2. the seed builds an INTERMEDIATE compiler
zerg build --emit bin -o bin/zerg src/compiler/zergc.zg
                                  # 3. the intermediate builds the zerg that ships
```

The compiler that ships is built by a compiler written in Zerg, not by the seed — the seed
only has to produce an intermediate good enough to build the real one. That keeps the seed
off the delivery path, and it means every build exercises the self-host path. After that,
the seed is only needed to re-derive `zerg` on a machine that has no `zerg` yet.

**The seed builds stage1 from `zergc_seed.zg`, not `zergc.zg`.** The seed entry is the
shipped one without `zerg doc --serve`, which needs `net`, and the seed cannot compile `net`:
it drops a function holding a `spawn` from an imported module, it cannot `impl` a spec
declared in another module, and it has no `Either` name. Stage1 only has to build `zergc.zg`,
which reaches no socket; asked for `--serve`, it refuses by name. Step 3 builds the whole
command line from `zergc.zg`.

## The contract: three tiers, and nothing in between

The seed has one job — build the self-hosting compiler — so what it MUST support is not a
taste question. It is whatever `src/compiler/zergc_seed.zg`, `src/compiler/zerg/*.zg` and the
stdlib modules those import (`io`, `ascii`, `strconv`, `cli`) are actually written in. Every
form the language has falls into exactly one of three tiers.

**Tier 1 — supported.** The `Zerg-boot` subset. Lowered to C, and covered by the seed's own
unit suites.

**Tier 2 — `NotImplemented`.** Valid Zerg the self-host source does not use. Refused BY NAME,
with a nonzero exit, before anything is emitted. The seed is not a smaller Zerg — it is a
compiler for one program, and everything else is somebody else's job.

**Tier 3 — `SystemError`.** A state the seed cannot classify at all: an AST shape with no
lowering, a type that resolved to nothing, a call whose target never bound. These are not
the programmer's mistake, they are the seed's — and they must ABORT saying so, never fall
through to `0` and hand cc a program nobody wrote. Tier 3 is what makes tiers 1 and 2 a
closed set rather than two lists with a silent gap between them.

`make refuse` gates tiers 2 and 3: a case asserts a non-zero exit, the expected sentence, and
that the message came from the seed rather than from cc against generated C.

## Tier 1 — what the seed supports

Every entry is exercised by the self-host chain, which is why it is still here. The counts
are code lines in that chain as of 2026-07-30, comments and string literals excluded.

| Feature                             | Notes                                                             |
| ----------------------------------- | ----------------------------------------------------------------- |
| `fn`, incl. `mut &` parameters      | by-reference receivers (296 uses)                                 |
| value structs                       | declaration, construction, field access, nesting                  |
| enums — plain, payload, RECURSIVE   | tagged unions, auto-boxed self-reference (`Ty`, `Expr`, `Stmt`)   |
| inherent `impl T` + `This`          | value receiver, flattened to a `this: T` first parameter (25)     |
| `match`                             | expression arms, newline-separated, with destructuring (104)      |
| `list[T]`                           | `append` / `len` / `x[i]` read and write, `for … in` (520)        |
| `str`, `byte`, **f-strings**        | concatenation, `str(bytes)` / `list[byte](str)`, `f"…"` (162)     |
| `Result[T]`, `guard`, `raise`       | the error path the driver, `io` and `strconv` use                 |
| `return e if c`                     | the postfix conditional return — 385 uses, the most-used sugar    |
| `if` / `else`, `for` in three forms | `for cond`, bare `for`, `for x in xs`; `break`, `continue`, `nop` |
| `import`, `pub`                     | module-qualified calls, whole-program flattening                  |
| `__zrt_*` intrinsics                | the runtime floor, including `__zrt_exec` (how `zerg` runs `cc`)  |

Types: `int`, `uint`, `float`, `bool`, `byte`, `str`, `nil`, `list[T]`, a named struct or
enum, `Result[T]`, and `This` inside an `impl`.

## Tier 2 — what the seed refuses by name

**This table is why the language specification does not mention the seed.** A form the seed
refuses is not a gap in Zerg — the shipped `zerg` lowers it — so `docs/` marks nothing here,
and a reader writing Zerg never meets these. They are the seed's own contract, and this is
where they are recorded.

Nothing in this table appears in the self-host chain; each was verified absent, not assumed.
Measured against `zerg0` on 2026-07-31.

| Form                                                                   | What it is                       |
| ---------------------------------------------------------------------- | -------------------------------- |
| coroutines: `spawn`, `chan[T]`, `select`, `<-`, `close`, `for v in ch` | the whole concurrency chapter    |
| `map[K, V]` — literals, and copying one                                | the container                    |
| a **closure literal** used as a value                                  | a named `fn` value is supported  |
| slicing `xs.slice(a, b)` / `xs[a..b]` / `xs[..]`                       | the subrange                     |
| module-level `const`                                                   | a binding outside a function     |
| `#[dyn]` dispatch                                                      | the decorator                    |
| `unsafe`, `asm`, `ptr[T]`                                              | the bare-metal door              |
| command literals `` `git status` ``                                    | the process-substitution literal |
| `for k in m` over a map                                                | the iteration                    |
| `e in ValueError` — the error taxonomy's SUBTREE test                  | the `in` of docs/code/errors.md  |
| an optional method call `p?.m(…)`                                      | the call after `?.`              |
| `for i in n..` over an open range                                      | the loop with no upper bound     |
| `#[sealed]` on a `struct`                                              | the module-private constructor   |

`e is ValueError` the seed does build; it is `in` it has no reading for. The two are
different relations (identity and subtree, docs/code/errors.md) and only one of them is
here. Five oracle skips rest on this single gap (`error_tree`, `err_kind_subtree`, and their
kin) — see `test-data/oracle-skips.txt`.

**`is` SPLIT SINCE.** That paragraph used to end "a case asking `is` is one both compilers
can be held to", and it was true while `p is P` was refused by both. It is not any more: the
shipping compiler folds a test against a TYPE name to a compile-time constant
(docs/core/specs.md), and the seed refuses it by name — `the ``is`` type test is not yet
supported`, its own sentence, which is why the row above says the ERROR KIND and not `is`.
A case asking `is` on an error kind is still one both can be held to; one asking it on a type
name is `zerg`'s alone.

It is also a SECOND refusal with the wrong sentence. `e in ValueError` reads to the seed as
a membership test against a value called `ValueError`, so the name resolves as an ordinary
expression and the answer is `undefined name "ValueError"` — the message a misspelling gets,
naming nothing about the operator. Tier 2 says refused BY NAME and this is not; it is
recorded here rather than fixed because the self-host source never asks the question.

One other entry in this tier is a REFUSAL WITH THE WRONG SENTENCE, kept deliberately: the seed
rejects a **same-block re-declaration** (`x := 1` then `x := 2`) as `"x" is already declared
in this scope`. The language permits it — docs/core/memory.md specifies declare-del-declare,
and `zerg` builds it (the corpus case redeclare_same_block) — so this is the seed being
narrower, not a rule `zerg` lost. The self-host source never re-declares in one block (the
seed could not build it if it did), so the rule costs the chain nothing, and rewriting the
seed's scope tracking to lift it would move emitted C for no program the seed exists to
build.

A THIRD is the one a stdlib author meets: **`str(x)` where `x` is a type PARAMETER**. The
seed turns `fn show[T](x: T) -> str { return str(x) }` away with `cannot build a str from T;
str(x) takes a scalar or a list[byte]/list[rune]` — a sentence about the conversion's domain,
said as though the program had handed it a bad argument, when what happened is that the
question was asked one step too early. `internal/sema/strbridge.go` types `str(x)` by asking
`ScalarOf` of the argument, and inside a generic body the argument's type is still `T`; the
seed checks that body ABSTRACTLY, so the refusal lands at the declaration whether or not the
function is ever called. The SAME rendering spelled `f"{x}"` both compilers build: `inferFStr`
synthesizes the hole and yields `str`, leaving the rendering to lowering, which runs after
substitution. `zerg` asks after substitution for both spellings — `show(7)` builds, and
`show(p)` on a struct is `E9059` naming `P`, which is the diagnostic a reader can act on. What
the gap costs is a rule for every module the seed compiles: `src/stdlib/testing.zg`
interpolates rather than converts (`raise f"assert_eq failed: {a} != {b}"`), and a generic
body in the stdlib that reaches for `str(x)` breaks the chain rather than one program.

Everything else the language has, the seed has: `defer`, `del`, `with`, tuples and `t.0`,
ranges as a value and as an iterable, optionals and the whole group-8 operator set, `init()`,
`spec` / `impl` including provided methods, generic function definitions, `#[derive(Eq, Ord)]`,
`Ref[T]`, struct and tuple patterns, a block as a `match` arm body, `for c in s` over a
str's code points, an `import … as` rename, and a `pub` module constant. On several of those
the seed is the **wider** of the two compilers, which is a fact about the seed and not about
the language.

A form the FRONT END still parses is not thereby supported: the refusal may land in sema or
at the emitter's door. Narrowing the parser is a separate pass, and not an urgent one — what
matters is that nothing outside tier 1 reaches C.

## Tier 3 — what the seed reports as its own failure

`SystemError` is for the cases above neither tier covers, and it exists because the
alternative is what the seed used to do: fall through a `switch` to `"0"` and emit C naming
an identifier nothing declared. cc then reports a real error against a file under
`.zerg-cache` that the programmer cannot open — a diagnostic pointing at the wrong program.

| Situation                                       | What must happen                        |
| ----------------------------------------------- | --------------------------------------- |
| an AST node with no lowering                    | `SystemError: no lowering for <node>`   |
| a type that resolved to nothing                 | `SystemError: <site> has no type`       |
| a call whose target never bound                 | `SystemError: unresolved call <name>`   |
| a carrier / helper the emitter never registered | `SystemError: <helper> was not emitted` |

The rule: **the seed may refuse a program, and it may fail — but it may never be wrong
quietly.**

## Layout

```text
src/bootstrap/
  cmd/zerg/        # the build-only driver: flags, cc invocation, exit codes
  internal/
    token/         # token kinds and their spellings
    lexer/         # source text -> tokens
    parser/        # tokens -> AST
    ast/           # AST node types
    sema/          # name resolution and type checking
    types/         # the type representations sema works in
    module/        # import resolution, whole-program flattening
    mono/          # monomorphization (generics, recursive-enum boxing)
    emit/          # AST -> C, plus the runtime manifest the driver links against
    build/         # the pipeline in one call: load -> sema -> mono -> emit
    diag/          # diagnostics
```

A stop names no place here: the seed's emitted C records no statement, so an abort writes its first line alone.
`zerg` adds `--> file:line:col` under it (`docs/conformance.md`), and `oracle` compares past that line.

## Known gaps

The seed is deliberately the narrower compiler, and it refuses most of what it has not
built. These are the places it does NOT — where it does not turn a program away ITSELF, so
`zerg` is the stricter one and `scripts/reject-check.sh` marks the case `seed-gap`.

"Itself" is the whole of it. Two of the entries below were counted as refusals for a year
because the seed emitted C that **clang** rejected: `-Wint-conversion` and
`-Waddress-of-temporary` are errors there and warnings under gcc, so the same seed and the
same program read as green on macOS and red on Linux. A cc diagnostic is the seed emitting
the program, which is what the assertion exists to catch.

- **There is no ceiling on the C one unit may emit.** A program large enough to exhaust the
  machine is SIGKILLed here — no code, no place, nothing to read. `zerg` refuses it with
  `E5016` past `$ZERG_EMIT_MAX`, and this is a gap the seed will not close: the seed exists
  to build one program, and that program is well under any ceiling worth having.
- **A module this file did not import, named through a qualified enum variant, is
  accepted.** `lib.Colour.Red` where the file imports only `mid` (which imports `lib`) is a
  name the whole-program flatten makes reachable and the language refuses; the seed enforces
  that rule for no namespace member, and a variant is now one more of them — it reads
  `mod.Enum.Variant` because the compiler's diagnostic registry is an enum one module over.
  `zerg` refuses it with `E5007`.
- **A `mut &` parameter with a DEFAULT is accepted, and a call that uses the default
  segfaults.** GRAMMAR#param makes a `mut &` valid only for the call and its argument a `mut`
  lvalue; a default has no caller variable to point at. The seed emits the default
  expression where a pointer goes, so `f(5)` on `fn f(a: int, mut &b: int = 0)` dereferences
  a literal. `zerg` refuses it at the declaration.
- **A `mut &` argument crossing a `defer` is accepted.** GRAMMAR#param says a borrow cannot
  escape; the seed hands the deferred thunk the value where a pointer goes. `zerg` refuses
  it at the callsite.
- **A default that cannot fit its parameter is accepted.** `fn f(a: int, b: str = 1)` is
  emitted as written and cc reports the type. `zerg` judges a default at the declaration.
- **A default that CALLS anything is refused, in a sentence that claims the language forbids
  it.** `struct C { c: chan[int] = chan[int]() }` — or any default that is not a literal, a
  module constant, or arithmetic over those — is turned away with _a default value must be a
  constant expression that does not reference a parameter/field_. The language says the
  opposite: a default "is evaluated **per construction** rather than once at the declaration
  — an expression in it (a call, a sum over module constants) runs again for every
  construction that omits the field" (`docs/core/types.md`, "Field defaults"), and `zerg`
  takes it. The seed backfills a default VERBATIM at every call and construct site and never
  TYPES the expression at all — `checkConstDefault` validates its shape, so a default carries
  no recorded `ExprType` and a call would reach cc as bad C. The refusal is therefore right
  about the seed and wrong about Zerg: a `NotImplemented` wearing a language rule's clothes.
  It is also why `Context.events` in `src/stdlib/testing.zg` is `pub` and carries no default —
  a module-private field must carry one, and the only default a fresh channel could have is
  a call.
- **A TOP-LEVEL binding's annotation is not checked against its value.** `answer: bool =
42` builds and the global is whatever the seed makes of it; the same mismatch on a LOCAL
  binding the seed does refuse. `zerg` honours a top-level annotation the way it honours a
  local's — the global takes the declared type and the mismatch is refused at the
  declaration.
- **A module constant that takes a FUNCTION's name is accepted.** `const f := 1` beside
  `fn f()` — in either source order — is emitted, and cc reports "redefinition of 'zg_f'"
  against generated code: both flatten to one top-level namespace and one C symbol. `zerg`
  refuses the collision at the constant's declaration. (A LOCAL named after a function
  stays legal in both compilers — it shadows, which is the ordinary scoping rule.)
- **A type named `fnptr` meets the seed's fn-value type.** A held function is stored as
  `zg_fnptr` (`typedef void (*zg_fnptr)(void)`), the C name a user `struct fnptr` takes too,
  so a program holding both a fn value and that struct reaches cc as "typedef redefinition".
  `zerg` spells every name it makes up under `zgh_`, apart from every user name.
- **`match` of an optional against a range is accepted.** `zerg` refuses the arm.
- **An `int` narrowed to a `byte` parameter is accepted.** `take(1000)` on a `fn take(b:
byte)` compiles to a truncation and cc warns about the generated C. `zerg` refuses it: a
  `byte` WIDENS to an `int` and nothing goes the other way, because byte arithmetic stays
  in `byte` and so nothing needs it to.
- **A FIELD or a VARIANT declared twice is accepted.** `struct A { v: int; v: str }` and
  `enum E { X; X }` both build and run under the seed. `zerg` refuses both — the second
  variant is unreachable, so a `match` naming the first reads as exhaustive over an enum
  that has two. (A repeated PARAMETER the seed does catch.)
- **An optional TUPLE `(A, B)?` was emitted as `void`.** The carrier scan asks `ctype()` of
  the element before tuple C types are named, so `Opt[Tuple]` was not recognised as a
  carrier and the function silently returned nothing; cc reported "variable has incomplete
  type 'void'" against generated C. It is refused by name now — a plain `(A, B)` return
  works, and `zerg` builds both. This is why the STDLIB may not use an optional tuple: it
  is compiled by the seed as well, which is the same reason nothing there uses slicing.
- **A tuple that OWNS something cannot be COPIED.** `t := (1, s)` where `s` is a `str`, and
  any tuple holding a `list` or a `map`, is refused by name — "copying a (int, str) is not
  supported in Phase 1d iteration 2 (only Ref[T] and structs holding Refs)". A tuple of
  scalars copies fine, and so does a struct holding the same things, so this is the tuple
  alone. `zerg` copies either: a tuple gets a per-shape `_copy` with a `_drop` beside it,
  which is what makes `(int, str)` give its `str` back at scope exit.
- **A TYPE NAME declared twice is accepted.** A `struct`, an `enum` and a `spec` share one
  namespace — so `enum E` twice in one file, `spec T` twice, and a `struct A` beside a
  `spec A` are all one name for two declarations. The seed builds and runs each of them.
  `zerg` refuses the pair, naming the two kinds when they differ. A private type in each of
  two files is two types in both compilers; a file that declares its own `P` and also writes
  `sink.P` in a type position the seed builds, and `zerg` refuses, because a type position
  drops its qualifier and the two are spelled alike.
- **A mis-shaped `display` / `debug` override is accepted.** docs/runtime/format.md fixes
  the override contract — `fn display() -> str`, the value alone in, its text out — and
  `zerg` refuses a method of either name that takes an argument or answers something else,
  at the declaration. The seed has no rendering dispatch, so the method is to it an
  ordinary method and the program builds.
- **Nesting deeper than `zerg`'s translation limit is accepted.** `zerg` refuses a program
  that nests more than 200 levels of expressions, blocks or types (docs/conformance.md) —
  counting its own recursion, and measuring the depth of each expression tree it finishes,
  which is what catches a FLAT chain (`1 + 1 + … + 1`, a long method chain) that parses in
  a loop without the parser ever getting deeper. Its emitter counts a third time, over the
  tree it WALKS rather than the one the program wrote, which is what catches a depth the
  source never states — a defaulted argument backfilled into a call site composes the two.
  The seed parses on Go's growable stack and accepts every one of those shapes, in every
  position. The gap is harmless in the narrowing direction —
  the seed's only input, the compiler's own source, nests five levels — but it is a gap:
  the seed enforces no bound at all, and a deep enough program would end as a Go
  stack-limit panic rather than a diagnostic.
- **`Either.Left(v)` is not read; the bare `Left(v)` is.** The two sides of an `Either` are
  variants of a built-in rather than of a declared enum, so the seed's enum-namespace path
  does not find `Either` and reports an undefined name. `zerg` requires the qualified form
  (a variant is named through its type, with no exception for a built-in), which is why the
  three corpus programs that use it are skipped here with that reason.
- **`Ok(v)` and `Err(e)` on a `Result[T]` are refused.** `zerg` reads them as a second
  spelling of a Result's `Left` and `Right` patterns; the seed knows the two sides by those
  names alone and reports the pattern as one the type does not have. The compiler's own
  source writes `Left` and `Right`, so the seed is the narrower compiler here.
- **`#[obj]` is an unknown decorator.** `zerg` expands it into a companion struct of
  function values and a generic wrap; the seed reads `#[derive(…)]` and no other. Its
  expansion needs closure capture, which the seed also has not got, so the hand-written half
  of that pair is refused here too.
- **A closure that CAPTURES is refused.** `zerg` lifts a lambda's captures into a per-site
  environment struct and hands it to the call through the fn value's own env slot; the seed
  turns a capturing lambda away — "a closure used as a value is not yet supported" — and is
  the narrower compiler here.
- **A call that leaves a closure's defaulted parameter to its default is refused.** `zerg`
  fills it at a call by a name bound with `:=` straight to the literal, as a named `fn`'s call
  is filled; the seed counts the arguments against the closure's type and reports _function
  "closure" expects 2 argument(s), got 1_. It is the narrower compiler here.
- **`#[derive(Hash)]` is refused, and so is a key of a declared type.** `zerg` derives `Hash` and keys
  a `map` or a `set` by a struct's or an enum's own `Eq` and `Hash`; the seed keeps `Eq` and `Ord` as its
  blessed set and keys by `int` and `str` alone. Its only input never needs either, so it is the narrower
  compiler here rather than the wrong one.
- **`#[derive(S)]` on an ENUM is refused for a spec you wrote.** The delegating half of
  `derive` — each arm handing the call to its payload — is a rewrite that exists for any
  spec, so `zerg` derives it. The seed keeps one blessed set for both halves and turns the
  program away; it is the narrower compiler here rather than the wrong one.
- **A spec's associated fn is refused.** `fn This.f` in a `spec` or its `impl` stops the seed's
  parser at the `.`, and `T.f()` in a generic body is an undefined name. The compiler's own source
  uses neither.
- **An associated type or value in a `spec` is accepted.** GRAMMAR#spec-member derives a
  required signature and a provided method, and nothing else — a spec carries behaviour. The
  seed reads `type Item` and `BITS: int` inside one and carries on; `zerg` refuses both by
  name. (A member that is neither, like `SIZE := 4096`, the seed does turn away.)
- **A call that WRITES its type arguments is accepted on a generic.**
  `pairup[str, int]("k", 9)` builds here, and so does the one-argument `id[int](7)` when `id`
  is a generic; `zerg` refuses both, because GRAMMAR makes a postfix `[ … ]` always an index
  and a generic takes its type from its arguments. On a function that is not a generic the
  seed does turn the one-argument shape away, for a reason of its own.
- **A BARE VARIANT is accepted AS A VALUE.** GRAMMAR says an enum puts its own name into the
  value namespace and not its variants', so a variant is reached through its enum —
  `Color.Red`. The seed reads that form and does not require it, so `Red` alone still
  resolves here; `zerg` refuses it by name. The seed's own sources need no migration for the
  same reason its gaps are its own contract: it is the oracle on programs that follow the
  rule, not the enforcer of it. (In PATTERN position there is no gap and no rule to enforce:
  a bare name binds in both compilers, which is what GRAMMAR#pattern says it is.)
- **A generic enum's variant named THROUGH its enum is handed to cc.** `Box.Full(42)` on
  `enum Box[T] { Full(T); Empty }` is the only spelling `zerg` takes (the bare `Full(42)` is
  the `E3079` above), and the seed lowers it against the template rather than a
  specialization: cc reports `struct { void f0; } Full;` as an incomplete type, with or
  without an annotated binding, and `b: Box[int] = Box.Empty` is _cannot bind Box to a
  Box[int] binding_. No spelling of such a construction builds in both compilers, so a corpus
  program that writes one is an oracle skip. The compiler's own sources declare no generic
  enum.
- **`This` as a DECLARATION's name is accepted.** `This` is the self type, written by every
  `impl` and declared by none, so it is reserved the way `this` is — but it is the one
  reserved word the lexer reads as an ordinary identifier, and the seed has no rule about a
  name beyond its keyword table. So `struct This`, `fn This()`, `type This = int`, a parameter
  and an `enum` variant all build here and `zerg` refuses each by name. (Lowercase `this` the
  seed does refuse, because that one IS a keyword token.)
- **An `impl` whose TARGET carries type arguments is accepted, and implements nothing.**
  `impl Size for list[int] { … }` and the inherent `impl Box[int] { … }` both build here: the
  seed parses the whole of `GRAMMAR#impl-decl`, including the `impl`'s own `generics?`, and
  then attaches the block to nothing a call can find, so `xs.size()` answers that a list has
  no method by that name — a refusal at the USE, one step from a declaration that was never
  turned away. `zerg` refuses the declaration itself, naming the form and its place. (The
  parameterized `impl[T] Spec for list[T]` the seed does turn away, though for a reason of
  its own: it drops the parameters it read, so the `T` in the target resolves to nothing and
  the answer is `unknown type "T"` rather than a word about the form.)
- **A SOURCE FILE THAT IS NOT UTF-8 is accepted.** `GRAMMAR#letter` says the source is UTF-8, so
  a file holding a stray `0xFF` is not a Zerg source file; the seed is byte-oriented from the
  read to the emit and has no str invariant to violate, so the byte travels through the lexer
  into a string literal and out as `"\377"` in the C. `zerg` reads a file into a `str` and
  refuses one that cannot be, naming the path — the encoding is the one place where it is the
  stricter compiler for a reason that is not a rule it added but a type it has.
- **A STATEMENT AT THE TOP LEVEL is accepted, and dropped.** `program ::= stmt-list`
  (`GRAMMAR#program`) is Zerg's script mode, so a top-level `print 999`, `if …` or `for …` is
  grammatical — and a compiled program has nowhere to run one, since outside `main` lives only
  immutable state readied before it (docs/runtime/package.md). The seed parses each into
  `file.Items` and neither lowers nor mentions it, so the program builds and prints nothing.
  `zerg` refuses it by name at the line it was written on, `nop` excepted. This is a rule
  `zerg` ADDED rather than one the seed lost, which is the ordinary direction here.
- **A CONVERSION FOLDS ONLY A WRITTEN LITERAL, so a known value reaching it through a name is
  left to run.** docs/core/types.md reports `byte(300)` at compile time because "the value is
  known", and what the language means by known is the const-expr — a literal, a binding whose
  initializer is one, a `const`, and the operators over any of them. `zerg` asks that question
  (the same one a fill count `[v; N]` asks), so `big := 300; byte(big)`, `const N := 300;
byte(N)` and `byte(N * 3)` are compile errors. The seed folds the literal alone: it builds all
  three and raises `OverflowError` where they run. Three cases in `reject-check.sh` carry the
  marker. Both compilers stop at the same place on the other side — a CALL and a `mut` binding
  are not constants for either — so the gap is the middle of the range and not its end.
- **EVERY CONVERSION BETWEEN TWO SCALARS is accepted, whatever the pair.** docs/core/types.md
  lists the pairs `T(x)` has "and no others" — `int` is the hub each of them stands on — but
  the seed lowers a conversion by SHAPE, a class and a width, and a shape has an answer for
  every pair. So `float(b)` on a `byte`, `rune(b)`, `uint(b)`, `byte(3.5)`, `uint(3.5)`,
  `rune(65.5)` and `int(1.9)` all build here. `zerg` refuses each: a `float` source is a
  decision spelled with a verb (`E3090`, `math.trunc` and its three siblings), and any other
  absent pair is the two steps through `int` written as one (`E3091`). Seventeen cases in
  `reject-check.sh` carry the marker, and this is the chapter where `zerg` is the stricter
  compiler rather than the reverse. (The seed's own sources need no migration: nothing in
  `src/stdlib` writes a pair off the table any more, which is what lets both compilers build
  the same standard library.)
- **TWO FILES OF ONE MODULE EACH DECLARING A PRIVATE FUNCTION OF ONE NAME are refused.** A
  private function is its declaring file's ([package](../../docs/runtime/package.md)), so `zerg`
  builds the pair and each file's bare call reaches its own (`examples/1g/filefns`). The seed
  keys a function by its module alone and stops at the second one, saying
  `function "m__helper" is already declared`; it refuses a `pub` one beside a private one the
  same way, which `zerg` builds too. It costs the bootstrap nothing: no two files of one module
  in the compiler's own sources declare one private name.
- **A SIBLING'S FUNCTION NAMED BARE — CALLED, OR TAKEN AS A VALUE — IS ACCEPTED.** The file is the
  unit of privacy, so `zerg` reports `E3001` for a private one and `E3114` for a `pub` one, and
  `f := helper` is the same finding as `helper()`. The seed keys a function by its module, so a
  file that did not declare the name still reaches the sibling's. It costs the bootstrap nothing:
  no source the seed compiles names a sibling's function bare. `scripts/reject-check.sh`'s
  `a-sibling-private-fn-named-bare`, `a-sibling-private-fn-taken-as-a-value` and
  `a-sibling-public-fn-taken-as-a-value` carry the `seed-gap` marker.
- **AN INCLUSIVE RANGE WITH NO UPPER BOUND is accepted, and the arm it is written on never
  matches.** `GRAMMAR#range-arm` gives `..=` a mandatory bound, and the parser reads a missing
  one as `nil` — which a program may also write out, `1..=nil`. `zerg` refuses the shape
  (`E3136`) wherever it arrives. The seed reads the absent bound as 0, so the arm is false for
  every value and the `match` falls through to its catch-all with nothing said. One case in
  `reject-check.sh` carries the marker.
- **A RANGE OPERATOR AT THE END OF A LINE is accepted, and the next line is read as its bound.**
  `b := x in 1..` over a line holding `10` reads two ways — the open range and a statement, or
  `1..10` — so `zerg` refuses a `..` or `..=` that ends a line outside `(` / `[` (`E2093`). The
  seed's lexer inserts no `;` after either, so it takes the second reading in silence. Three cases
  in `reject-check.sh` carry the marker.
- **`in` OVER SOMETHING THAT IS NO SET AT ALL is accepted, and cc answers.** `in` tests
  membership, and a set is a list's elements, a map's keys, a range's members or an error kind
  ([grammar](../../docs/surface/grammar.md)); `3 in 5` names none of them, so `zerg` refuses
  it (`E3119`). The seed does not read the operator here at all — it emits `(3 ? 5)`, C's
  conditional with its second arm missing, and clang answers against generated code nobody
  wrote. A build that failed is not a program that was refused, which is the distinction
  `seed_refuses` is written around. One case in `reject-check.sh` carries the marker.
- **A `spec` NAMED AS A STRUCT FIELD'S TYPE is accepted.** A spec is a bound and an interface,
  not a value's type ([specs](../../docs/core/specs.md)), and `zerg` refuses it at every
  position a type is written (`E9048`). The seed asks the question of a parameter and a result
  and not of a field, so `pub v: Tag` declares a field whose type nothing gives a
  representation and the program builds. One case in `reject-check.sh` carries the marker.
- **A box at a `T: Eq` bound is accepted, and cc answers.** Two boxes are never comparable by
  value ([specs](../../docs/core/specs.md)), so `zerg` refuses `same(e, e)` for an `e: Sz`
  (`E4010`). The seed checks no bound against a spec-typed argument and emits a generic
  instance whose parameters are `void`, which clang refuses. One case in `reject-check.sh`
  carries the marker.
- **A division by a constant `0` is accepted, and raises at run time.** `x := 1 / 0` is a
  value the compiler can work out, so `zerg` answers at the division rather than leaving the
  program to reach it — the same reasoning that folds a literal in a typed position. The
  seed folds nothing here and emits the division, whose runtime check then raises. Both
  refuse the program in the end; only one of them does it before the program runs.
- **A `pub` declaration may name a module-private TYPE.** `pub fn make() -> Secret` beside a
  module-private `struct Secret` is accepted, so a dependent obtains a value of a type it
  could never have spelled — "a declaration can never be more visible than the types it
  names" (docs/runtime/package.md) is unenforced. The same goes for a parameter, for a `pub`
  field whose type is private, and for a `pub` METHOD on a private type — the last is the
  same sentence read about a receiver, and the specification's "a type's `pub` methods travel
  with it" is what makes it one rule rather than a separate courtesy. `zerg` refuses each at
  the declaration, which is the party with a line to change. The seed IS the stricter
  compiler on the neighbouring rule — it has
  refused a module-private type named through a namespace (`lib.Secret`) since it was
  written, and only the qualified spelling, because it never flattens a type into the
  importer's namespace at all.
- **A module-private FIELD is readable, and writable, from another module.** The seed
  requires the default that GRAMMAR#field makes a private field carry — so external code can
  construct the type without naming a value it may not read — and then lets that value be
  read. `zerg` refuses the read and the write alike, at the use.
- **An import is not transitive, and the seed does not enforce it.** Both compilers bind a
  namespace into one program-wide space, so a module the build reached at all used to be one
  every module could name: `main` importing only `mid` could still write `lib.make()`.
  `zerg` now records which module WROTE each binding and refuses a namespace this one did not
  import — while still telling that apart from an invented prefix, which stays an undefined
  name in both compilers.
- **A COMPILER PRIMITIVE'S OPERAND TYPES are not checked.** The machinery is there —
  `unaryIntrinsic(n, Float, Int)` in `internal/sema/infer.go` names the argument type — and it
  does not fire, so `__zrt_trunc(true)` builds and prints `1`, and `__zrt_trunc("hello")` is
  emitted for cc to reject against a temp C file nobody wrote. `zerg` answers both at the call
  (`E3094`): a primitive is lowered by NAME to a C function with a real signature, so a wrong
  operand is either a cc diagnostic or an answer that is quietly wrong where C converts it.
  Two cases in `reject-check.sh` carry the marker.
- **A `#[test]` FUNCTION IS NOT TYPE-CHECKED.** The seed strips every `#[test]` out of the item
  list before `sema.Check` runs (`dropTestItems`, `internal/build/build.go`), so `#[test] fn t()
{ x: int = "no" }` builds and runs, and so does one calling a function that does not exist.
  `zerg` reads `#[test]` as an ordinary decorator on an ordinary declaration and checks the body
  like any other: a test that does not compile is a compile error, in a normal build as much as
  under `zerg test`. The seed's stripping is not wrong for the seed — it keeps a normal build's
  emitted C byte-identical whether or not a `#[test]` is present — but it means the one
  compiler that runs tests is the only one that ever looks at them.
- **`assert` IS NOT A WORD THE SEED KNOWS, and what it says instead names the wrong token.**
  `assert cond` is a statement of the shipped language (`GRAMMAR#assert-stmt`) and a keyword of
  `zerg` alone. The seed's lexer reads `assert` as an ordinary identifier, so the statement is
  two expressions in a row and what comes back is _expected a newline or ';' to separate
  statements, found an identifier_, pointing at the CONDITION rather than at the word — a
  sentence that reads as a missing semicolon, which is the one thing it is not. Worth
  recognising by that shape: the column is off by the width of the word and the space after it.
  Nothing in
  `src/stdlib` writes one, deliberately, since the seed compiles that tree; the ERROR KIND it
  raises (`AssertionError`, 11) is mirrored here all the same, because the kind numbering is an
  ABI shared with the runtime and a table that stopped at 10 would let a later kind take 11.
- **A MODULE-LEVEL `unsafe { … }` GROUP IS NOT A FORM THE SEED PARSES, so `import "log"` fails
  in a seed-built program.** It is the reverse of every other entry here: not the seed
  accepting what `zerg` refuses, but the seed refusing what `zerg` accepts — and the refusal is
  a parse error inside the standard library rather than anything about the program that asked.
  What comes back is _module "log": log.zg failed to parse: expected an expression, found
  'unsafe'_, at the importer's line and not at the group.

  The group is `log`'s global logger, and it cannot be written any other way: module state is
  immutable (`E3056`) and a system-wide logger is module state by definition. The rule the rest
  of `src/stdlib` follows — stay inside the subset the seed reads, which is why nothing there
  writes `assert` — is broken by exactly one module, deliberately, and only that module. Every
  other stdlib module still builds under both compilers, and nothing the seed itself compiles
  imports this one.

  A program built with `bin/zerg0` therefore cannot log — and, since `testing` imports `log`
  so that a `ctx.log` note is the same line as every other, cannot import `testing` either.
  Neither costs anything: the seed has ONE command, `build`, so it never runs a test, and the
  `#[test]` items it does see it strips before checking (see the entry above). A program built
  with `bin/zerg` can do both, and that is every program this toolchain produces for anybody
  but its own bootstrap.

- **A `# zerg0: skip` REGION OF A STDLIB FILE IS BLANK LINES TO THE SEED.** The seed compiles
  every module it embeds whole, and it compiles `io` because the compiler imports it — so a
  form it does not lower, written anywhere in `io`, stopped the bootstrap though nothing the
  compiler calls reaches it. `io`'s `File`, its standard streams and its line, byte and chunk
  readers are such forms: a generic `impl`, an `Iterator`, `Either`, a `Ref` cell. Each is
  written between a `# zerg0: skip` line and a `# zerg0: end` line (or the end of the file), and
  `src/stdlib/embed.go`'s `SeedCut` hands the seed blank lines in their place, so every other
  line keeps its number. The shipping compiler reads both lines as comments.

  So a program built with `bin/zerg0` has `io`'s whole-file leaves, its `Reader` / `Writer` specs
  and `io.Fd`, and none of `io.open`, `io.create`, `io.stdin`, `io.stdout`, `io.stderr` or a
  reader's `read()` / `bytes()` / `chunks(n)` — each is an undefined name to it.

- **THE FREEZE SEES ONLY A BARE NAME.** Inside `for x in xs` the seed refuses `xs.append(v)` and
  `xs = [9]` as `zerg` does, and it refuses nothing else. The other spellings of the same
  structural change — through a PATH (`for x in p.xs { p.xs.append(v) }`), through an index by a
  literal (`xs[0]`), by HANDING the walked collection to a `mut &` parameter, and by writing to
  what HOLDS it (`grow(p, x)` or `p = Box([x, x])` inside `for x in p.xs`) — all compile under
  the seed and really grow or rebind the collection being walked. `p.grow(x)` on a `mut fn` is
  the exception, and not by this rule: the seed turns that program away at the `mut fn` itself.

  It costs the bootstrap nothing: no source the seed compiles writes any of them, and a program
  the seed accepts and `zerg` rejects is never compared by `make oracle`, which only runs what
  the seed builds. Each such case in `scripts/reject-check.sh` carries a `seed-gap` marker, so
  the day the seed learns the rule the gate says so and this entry comes out.

- **`fn main(mut &args: …)` IS NOT REFUSED.** The seed checks `main`'s parameter TYPE, and
  `zerg` also checks that it is taken by value — the runtime hands the argument list over, so
  borrowing it is not a shape the entry has. Under the seed that declaration reaches cc as
  _passing 'zrt_list' to parameter of incompatible type 'zrt_list \*'_.

  Nothing the seed compiles declares it, and a program the seed accepts and `zerg` rejects is
  never compared by `make oracle`. `scripts/reject-check.sh`'s `main-borrows-its-arguments`
  carries the `seed-gap` marker, which retires itself the day the seed asks the second half.

- **A BINDING THAT TAKES AN IMPORT'S NAME IS NOT REFUSED.** `zerg` reports `E4075` at the
  binding: a namespace is reached by writing its name and nothing else, so a local of that
  name does not shadow the import for one expression, it puts the import out of reach for the
  rest of the block. The seed accepts the program and resolves the qualified name to the
  namespace, past the binding — which is not the innermost-binding rule either compiler
  states, so what it runs is a program neither language definition describes.

  Its own half of the collision — a TOP-LEVEL name against a namespace — the seed does check
  (`declareSurface`), but only in the alphabet it checks it in: the whole-program flatten
  mangles a module's own declarations and leaves the namespace bindings bare, so a collision
  INSIDE one module compares two spellings that can never be equal. That is what turned
  `lexer.zg`'s `fn emit` beside `check.zg`'s `import "./emit"` into a diagnostic four steps
  downstream that named nothing (#57).

  Nothing the seed compiles writes either shape, and a program the seed accepts and `zerg`
  rejects is never compared by `make oracle`. `scripts/reject-check.sh`'s
  `local-shadows-namespace` carries the `seed-gap` marker.

- **A STRUCT SHAPE'S TYPE NAME IS NOT CHECKED IN A DESTRUCTURING TARGET.** `zerg` asks the same
  three questions of a `Name{ … }` wherever GRAMMAR derives it — the name is an assertion, every
  field it lists exists, and without a `..` it names them all — so `Q{x} := p` over a `P` is
  `E4085` and `P{x} := p` over a two-field struct is `E4087`. The seed has the destructuring
  target as a form and none of the three rules on it, so both programs build and bind out of the
  wrong shape.

  It costs the bootstrap nothing: no source the seed compiles writes either, and a program the
  seed accepts and `zerg` rejects is never compared by `make oracle`.
  `scripts/reject-check.sh`'s `a-struct-target-naming-the-wrong-type` and
  `a-struct-target-missing-a-field-and-a-rest` carry the `seed-gap` marker each.

- **AN ASSOCIATED FN IS A METHOD TO THE SEED.** `zerg` reads GRAMMAR#impl-decl's own distinction —
  _a named constructor `User.from_json(…)` (an associated fn, no `this`) or a private method
  `u.recompute()` (uses `this`)_ — so a `fn` in an inherent `impl` whose body does not use `this`
  takes no receiver and is reached through the TYPE. The seed gives every `fn` in an `impl` a
  receiver, so `p.make(2)` passes the instance as the first written argument and the program
  builds.

  It costs the bootstrap nothing: the compiler's own sources declare no associated fn, and a
  program the seed accepts and `zerg` rejects is never compared by `make oracle`.
  `scripts/reject-check.sh`'s `an-associated-fn-reached-through-an-instance` carries the
  `seed-gap` marker.

- **A GENERIC OVER AN ARRAY, A BORROW OR A FUNCTION TYPE IS NOT SPECIALIZED.** `zerg` solves and
  substitutes a type parameter through every shape a type is built out of. The seed does neither
  for three of them: it reaches cc with C it cannot compile — _field has incomplete type 'void'_
  — for `fn first[T](xs: [T; 2])` and `fn put[T](mut &slot: T, v: T)`, and it refuses
  `fn apply[T](f: fn(T) -> T, …)` in its own words, _cannot use `fn(int) -> int` as
  `fn(T) -> T`_, which is the same defect `zerg` carried until the two walks were held to each
  other.

  It costs the bootstrap nothing: the compiler's own sources write no generic over either shape,
  and a program the seed cannot build is a SKIP rather than a comparison.
  `test-data/codegen/generic_shapes.zg` is listed with its reason.

- **AN ARRAY `[T; N]` IS NOT A VALUE THE SEED CAN MOVE.** It lowers one to a bare C array, and C
  cannot return, assign or conditionally choose one of those, so a function answering an array,
  an array as a variant payload or an element, a literal handed straight to a `[T; N]`
  parameter, and a `match` or `if` whose value is an array all reach cc — _void function should
  not return a value_, _array initializer must be an initializer list_. `zerg` wraps the array in
  a struct and builds each of them.

  It costs the bootstrap nothing: the compiler's own sources declare no array, and a program the
  seed cannot build is a SKIP rather than a comparison. `test-data/codegen/array_valued_match.zg`
  and `test-data/codegen/array_literal_elem_adopts.zg` are listed with its reason.

- **AN `impl` TARGET'S QUALIFIER IS NOT CHECKED.** `zerg` records that a qualifier was typed on
  an `impl`'s target — `impl Show for shape.P` — and asks the same question every other type
  position's qualifier is asked: a real module this file did not import, or a name nothing in the
  program bound. The seed drops the qualifier and reads the bare name, so
  `impl Show for bogus.P` builds.

  It costs the bootstrap nothing: the compiler's own sources write no `impl` on a dotted target,
  and a program the seed accepts and `zerg` rejects is never compared by `make oracle`.
  `scripts/reject-check.sh`'s `an-impl-target-through-a-module-that-is-not-imported` carries the
  `seed-gap` marker.

- **A `type` CHAIN THAT GOES ROUND A CYCLE IS NOT REFUSED, and a use of it never returns.**
  `type A = B` beside `type B = A` names no type underneath, and `zerg` reports `E3159` at each
  declaration on the cycle. The seed builds the pair while nothing names it; once something does
  — `print A(1)` — it follows the chain without end and the build never finishes.

  It costs the bootstrap nothing: the compiler's own sources declare no `type X = Y` at all, and
  a program the seed does not return on cannot be the oracle for one. `scripts/refuse-check.sh`'s
  `typedef-cycle` asks the question of `zerg` alone.

- **A MODULE CONSTANT IS NOT ITS FILE'S, and two files' private constants of one name answer
  wrong with nothing said.** `zerg` keys a private constant by its declaring file, as a private
  function: each file's bare read is its own (`examples/1g/fileconsts`), a sibling's private one
  read bare is `E3001`, a sibling's `pub` one read bare is `E3116`, and two `pub` ones in one
  module are `E4077`. The seed binds every constant of a module under one name, so two files that
  each declare `const LIMIT` build and both read the last one — `2 2` where `zerg` prints `1 2` —
  and each refused read above builds and answers a value.

  It costs the bootstrap nothing: no two files of one module in the compiler's own sources
  declare one constant, and none reads a sibling's bare. `scripts/reject-check.sh`'s
  `bare-const-from-a-sibling-file`, `a-sibling-private-const-named-bare`,
  `two-public-constants-of-one-module` and `a-third-file-reading-a-constant-two-files-keep-private`
  carry the `seed-gap` marker.

- **TWO FILES' `impl` BLOCKS GIVING ONE TYPE AN ASSOCIATED VALUE OF ONE NAME are accepted.** An
  associated value is its type's, wherever the `impl` is written, so `zerg` refuses `K := 1` in
  one file's `impl P` beside `K := 2` in another's (`E4077`). The seed builds the pair.

  It costs the bootstrap nothing: `zerg` builds the compiler's own sources, so they hold no such
  pair, and a program the seed accepts and `zerg` rejects is never compared by `make oracle`.
  `scripts/reject-check.sh`'s `one-associated-value-in-two-files` carries the `seed-gap` marker.

- **`for mut` OVER WHAT IT CANNOT WRITE BACK INTO IS ACCEPTED.** `zerg` binds the loop variable
  to the walked collection's slot, so it asks what a write needs: a collection this scope may
  write (`E3006` on an immutable `xs`) and a place the freeze can spell (`E3164` on a call
  result). The seed builds both, editing a value nobody reads.

  It costs the bootstrap nothing: the compiler's own sources walk no immutable collection and no
  call result with `for mut`. `scripts/reject-check.sh`'s `for-mut-over-an-immutable-list` and
  `for-mut-over-a-call-result` carry the `seed-gap` marker.

- **A `del` INSIDE A LOOP OF A NAME THE LOOP DID NOT DECLARE IS ACCEPTED.** The next iteration is
  a later path, so `zerg` refuses it (`E3168`) unless a `break` or a `return` comes right after.
  The seed's `del` revokes a name and frees nothing, so the program it builds is safe and only
  the refusal is missing.

  It costs the bootstrap nothing: the compiler's own sources `del` nothing inside a loop.
  `scripts/reject-check.sh`'s `a-del-in-a-loop-of-an-outer-name` carries the `seed-gap` marker.

- **`for mut` LOSES EDITS THE SEED DOES NOT WRITE BACK, with nothing said.** The seed binds a
  copy and writes it back at the end of a round that runs to its end, over a list named by a
  name or a field. So an edit is dropped when the round leaves by `continue` or `break`, when
  the walked collection is an array, and when it is reached through an index (`g[0]`): each
  prints the value from before the loop where `zerg`, which binds the slot itself, prints the
  edit.

  It costs the bootstrap nothing: the compiler's own sources write no `for mut`.
  `test-data/codegen/for_mut` holds the shapes the two agree on for `make oracle`;
  `test-data/codegen/for_mut_more` holds these and runs under `zerg` alone.

- **A VARIANT PATTERN'S QUALIFIER IS NOT CHECKED.** The seed reads the bare variant and drops the
  enum written before it, so `Nope.Red` on a `Colour` takes the arm, and so does `E.A | F.B` on an
  `E`. `zerg` checks the qualifier against the subject wherever the pattern sits (`E4074`). It
  costs the bootstrap nothing: the compiler's own patterns name the subject's enum.
  `pattern-qualifier-names-nothing` and `a-wrong-qualifier-inside-an-or-pattern` carry the
  `seed-gap` marker.

- **AN ARM WITH A PAYLOAD PATTERN COVERS ITS VARIANT.** The seed counts a variant as covered by any
  arm that names it, so `A(0)` beside `E.B` is exhaustive to it, and `E.A(1)` answers the `E.B` arm:
  the last arm is the lowering's untested `else`. `zerg` counts an arm only when every payload
  position matches everything (`E4019`). It costs the bootstrap nothing: the compiler's own payloads
  are names. `a-literal-payload-does-not-cover-its-variant` carries the `seed-gap` marker.

- **A `match` WHOSE FIRST ARM IS A `T?` AND A LATER ONE A `T` REACHES cc.** The seed refuses the
  other order, but takes the match's type from the optional arm and lets the bare one into it, so
  the two lower into one conditional that clang rejects. `zerg` refuses the pair in either order
  (`E3021`). It costs the bootstrap nothing: the compiler's own arms agree on their types.
  `a-match-answering-an-optional-then-a-value` carries the `seed-gap` marker.

- **THE FIXED-WIDTH LADDER BUILDS HERE.** `i8`…`i64`, `u8`…`u64` and `f64` are not Zerg types:
  the five scalars are each a fixed C type at the boundary already, and `zerg` refuses a width by
  name (`E3166`). The seed declares them and builds `i32(5)` and `fn f(x: i32)`, so here it is the
  broader compiler. It costs the bootstrap nothing: the compiler's own sources name no width. The
  `fixed-width-*` cases carry the `seed-gap` marker, except `fixed-width-f16`, which both refuse.

- **`f32` HAS A NUMERIC PROFILE HERE.** In `zerg`, `f32` is a storage format: it converts to and from
  `float` alone (`E3172`), takes no operator (`E3173`) and has no rendering (`E3174`). The seed types it
  as a fixed-width float, so `f32(n)` on an `int`, `int(x)`, `x + x`, `x == x`, `-x` and `print x` all
  build here. It costs the bootstrap nothing: the compiler's own sources name no `f32`. The `f32-*` cases
  the seed accepts carry the `seed-gap` marker.

- **`sizeof[T]` AND `alignof[T]` BUILD HERE.** Neither is a Zerg built-in: a primitive's size is fixed
  by the language and `p.offset(n)` counts pointees, and `zerg` refuses both by name (`E3167`). The
  seed computes a layout and prints `8`. It costs the bootstrap nothing: the compiler's own sources ask
  for no layout. `sizeof-builtin` and `alignof-builtin` carry the `seed-gap` marker.

- **A DECORATOR AFTER `#[test]` IS DROPPED.** `#[test, derive(Eq)] fn t()` and `#[test, sealed] fn t()`
  build here: the seed reads the list for its test marker and ignores the rest. `zerg` asks each item
  whether it fits the declaration and refuses the first that does not (`E2066`). It costs the bootstrap
  nothing: the compiler's own tests carry one decorator each. `derive-after-test-on-a-fn` and
  `sealed-after-test-on-a-fn` carry the `seed-gap` marker.

- **A DERIVED `Eq` OVER AN OPTIONAL FIELD BUILDS HERE.** `#[derive(Eq)]` on a struct holding a
  `Node?` compiles under the seed, and one holding an `int?` reaches cc. `zerg` refuses the field's
  comparison (`E3039`, `E4038`) at the decorator. It costs the bootstrap nothing: the compiler's own
  derived types hold no optional. `derived-eq-over-a-carrier-field` carries the `seed-gap` marker.

- **A STACK OVERFLOW IS NOT AN ABORT HERE.** `zerg` opens every function a call can re-enter with a
  check against its stack's limit, so an overflow there unwinds as an ordinary `StackOverflowError`
  that runs the pending `defer`s and that a `guard` catches (docs/code/errors.md); it also refuses a
  recursive function whose arrays outgrow what that unwind is left (`E4127`). The seed emits no check
  and has no `E4127`, so a program it builds keeps the runtime's named fault: the same
  `StackOverflowError: stack overflow` line and status 1, with no `defer` run. The seed reserves the
  kind's number and refuses to construct it, so the two compilers agree on every other kind. It costs
  the bootstrap nothing: `bin/zerg` is rebuilt by itself, so the compiler that ships carries the check.

- **A `bool` VALUE PARAMETER FILLED BY A LENGTH BUILDS HERE.** The seed has no value generic: it reads
  `[N: bool]` as a type parameter and an array length naming it as no constraint, so
  `fn count[N: bool](xs: [int; N])` given a `[int; 2]` builds and runs. `zerg` solves `N` to the length
  and refuses a length into anything but an `int` or `uint` value parameter (`E4010`). It costs the
  bootstrap nothing: the compiler's own sources declare no value parameter.
  `length-into-a-bool-value-parameter` carries the `seed-gap` marker.

- **A GENERIC `type` BUILDS HERE.** `type Pairs[T] = list[T]` is not Zerg: GRAMMAR#type-decl takes no
  generics, a parameterized newtype is a generic `struct`, and `zerg` refuses the `[` by name (`E2098`).
  The seed reads the parameters and builds the alias. It costs the bootstrap nothing: the compiler's
  own sources declare no generic `type`. `a-generic-type-alias` and `a-generic-type-alias-over-a-tuple`
  carry the `seed-gap` marker.

- **A SPEC'S `impl` ON A CONTAINER IS ACCEPTED HERE.** `impl Size for list[int]` is not Zerg: an
  implementation is keyed by its type's name, a built-in container has none, and `zerg` refuses it by
  name (`E2099`). The seed accepts the impl and refuses only a call to its method. It costs the bootstrap
  nothing: the compiler's own sources implement no spec on a container.
  `a-spec-impl-on-a-builtin-container` carries the `seed-gap` marker.

- **A PARAMETER NO FIELD MENTIONS IS GUESSED HERE, AND A POSITION IS HANDED TO cc.** With
  `struct B[C, T] { pub xs: list[T] }`, the bare `b := B([3])` builds under the seed, which fills `C`
  itself, and `b: B[byte, int] = B([3])` reaches cc as an initializer of an incompatible type. `zerg`
  takes `C` from the position the construction lands in, as a generic `fn` call's result does, and
  refuses the bare one (`E4095`). It costs the bootstrap nothing: the compiler's own sources declare
  no such type.

## Changing the seed

The invariant that makes a change safe to make: **the C emitted for the self-host source
must not move**. If a change is genuinely dead-code removal, the emitted C is byte-identical
before and after; if it is not, the difference is the change's real blast radius.

```sh
zerg0 build --emit c src/compiler/zergc_seed.zg > after.c  # compare against a pre-change capture
go build ./... && go test ./...                            # the seed's own suite (unit tests only)
make build                                                 # and the chain still closes
```

The seed is covered by unit tests alone. The `test-data/` corpus describes the language,
so it belongs to the self-hosting compiler and is run by `make corpus` — see
[`src/compiler/README.md`](../compiler/README.md).

Adding language coverage back here is almost always the wrong move: the self-hosting
compiler is where the language grows. The seed only has to stay good enough to build it.
