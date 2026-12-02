# Zerg Modules, Packages & Programs

How Zerg source is organized, built, and started. This builds on the visibility, memory, spec, and
error models in the [Language Reference](../language.md). Also in [繁體中文](package.zh-TW.md).

## Four layers

Source is organized in four nested roles — from the whole program down to a single file — each owning
one concern:

| Layer       | What it is                                  | The boundary it draws                           |
| ----------- | ------------------------------------------- | ----------------------------------------------- |
| **program** | a build rooted at an entry file with `main` | the run — the root of the dependency graph      |
| **package** | a tree of modules                           | the **distribution / version** and **API** unit |
| **module**  | a directory holding a `mod.zg`              | **compilation**, **cycles**, and the surface    |
| **file**    | a source of one module                      | the **privacy** and **namespace** unit          |

**The file is the unit of privacy and of naming** (#57). `pub` means _an importer of this file may name
it_, and a name arrives from a sibling only through an `import` — there is no namespace a file is in by
being in a directory. What the MODULE draws is the other three boundaries: it is compiled as one, its
files may name each other **mutually** where two modules may not, and what it exports is what its
`mod.zg` re-exports.

Keeping encapsulation/naming (`file`, `module`) and distribution/API (`package`) apart is what gives
`pub` a precise meaning.

> **[not yet]** The **package** layer does not exist in this toolchain. There is no manifest, no version
> declaration, no resolver and no dependency fetch: a build is an entry file and the modules its imports
> reach on disk. Everything below that names a package — versioning, the package DAG, one-version
> selection, package-public as a position, and the orphan rule that rests on the graph being acyclic —
> describes a layer nothing implements yet. An `import "name"` that resolves to nothing on disk is a hard
> build error, not a silence — _E5002 cannot resolve import `name` under any source root_ — reported before
> a byte of it is lexed.
>
> **A public name is not program-global.** Two modules may each declare `pub fn helper`, and the
> specification says they are two different names — this page declines a global registry on purpose, so
> there is nothing for a public name to be unique WITHIN. What used to collide was the C symbol and only
> that, and the fix was to stop withholding a tag that already existed: a **private** name two modules both
> declare has been told apart all along by a module tag, its position in a sorted list of the program's
> modules. Sorted rather than first-seen because that name has to be the same on every run. A public one now
> takes the same tag (`examples/1g/pubname`, #92).

**The qualified call is what chooses.** `a.helper()` names the module out loud, so the row read for
visibility and the symbol emitted are the NAMESPACE's. Every call site used to ask for the CALLER's module,
which is right for a private name — a bare call always means the caller's own — and is the reason a
public collision could not be told apart.

Two declarations under ONE directory are a different rule: they are ONE module however many files they are
spread over, and no module tag separates them. Two private ones are told apart by their FILES, below; two
`pub` ones are one public name offered twice, which a qualified call could not choose between, and are
refused — _E4077 `a.zg` and `b.zg` both define `work`_. That question is asked FIRST.

> Nothing can name a `pub` symbol from C today, which is what made the tag free to apply: [FFI](ffi.md)
> marks the whole export edge unbuilt, `--emit lib` writes objects and no header, and nothing reports which
> declarations a header would carry. When that edge lands it brings the **link-name override** that page
> already reserves, and that is the opt-out a foreign caller needs.

### Programs & the entry point

A **program is a build**, not a special kind of package. You point the compiler at an **entry file** —
`zerg build --emit bin entry.zg` — and it roots the build there, following its imports out across the
dependency DAG.

- The entry filename is **not reserved**; the build invocation designates it. What the language
  requires is **content**: the entry file must define a top-level **`main`** entry function — its shape
  (inputs and result) reuses models already defined, just below.
- `main` isn't `pub`, so it can never be imported — the "you can't depend on a program" property
  falls out for free, with no special _binary package_ kind. **Every package is an importable
  library.**
- **Multiple executables** are just multiple entry files, each with its own `main`, each built by
  pointing the compiler at it.
- Keeping `main` a thin wiring layer is a **convention**, not a rule — logic you want to reuse or test
  must live in an importable package anyway, which naturally empties `main`.

`main`'s shape reuses models already defined:

- **Inputs.** The command-line arguments — the program's own interface — arrive as a **parameter**.
  Ambient OS facts that are read-only by nature (environment variables, clock, randomness) are reached
  through the stdlib, not the signature; they are not mutable global state.
- **Result.** `main` returns `Result[nil]`, so exit reuses the error model: a `Left` exits `0`, a
  `Right(err)` prints `err` to stderr as `Kind: message` and exits `1`, and an uncaught **abort** unwinds
  the main stack and exits `1` with its own line on stderr. What the exit distinguishes is success from
  failure — status `0` against status `1` with a message — and nothing finer: a `Right` returned from
  `main` reports through the same root handler an abort uses, so the two are one status and one stderr
  line, and the `Kind:` prefix does not tell them apart either (a runtime fault and a forced `Err`
  report in that same shape, while `raise "msg"` is a bare line). `?` works directly in `main`.

### Program lifetime & top-level initialization

`main`'s body is the **root scope of the program**: when it returns, everything scope-owned beneath it
is freed and no coroutine is scheduled again — nothing parked is resumed and nothing queued is started.
A coroutine already **running** on another worker is not stopped, because nothing preempts one, so the
process outlives `main` for exactly as long as that coroutine takes to park or return (there's no join — drive a
coroutine to a channel-observed finish if it must complete first; see
[Coroutines & Channels](../code/coroutine.md)).

Outside `main` lives only **immutable top-level state** — constants, functions, types, and specs —
readied before `main` runs.

That is a statement about **what runs where**, so it settles a form the grammar allows and this section
never spoke to: a **statement written at the top level**. `GRAMMAR#program` derives one — `program ::=
stmt-list` is Zerg's **script mode**, and the grammar opens the language with the `nop` program — so it is
well-formed syntax and a compiler reads it whole. A **compiled** program has no moment at which to run it:
execution begins at `main`, and everything above is state readied before that. It is therefore **refused by
name, with a place**, by the build rather than by the parse — the same split a program with no `fn main`
takes ([Conformance](../conformance.md)) — as _E3087 `print` opens a statement at the top level, and a
compiled program has nowhere to run it_. `nop` is the one exception, and not really an exception: it does
nothing and yields nothing, so running nothing for it is running it.

Top-level constants are initialized in **dependency order** — a constant is ready before any constant whose
initializer reads it — a topological order of the reads-from graph; if they form a cycle, that's a compile error.
Where the graph leaves two constants unordered (neither reads the other), the tie is broken **deterministically**:
by **canonical module name**, then by **source order** within a module. That whole ordering holds — so moving an
import line does not reorder anything, and [`1g/initorder`](../../examples/1g/initorder) is the example that
writes its two imports in the other order to say so.

Both halves of it are built for a **direct** read. A constant whose initializer names one declared
**after** it gets the value, not a zero — `const A: int = B + 1` above `const B: int = 10` yields
`A == 11` — and a cycle is a named refusal: _E4068 these constants depend on each other and none can be
given a value first_.

A read that goes **through a call** is an edge like any other: `const A: str = mk()` above
`const B: str = "x"`, with `mk()` reading `B`, gives `A` the value `B` was declared with. It was the
ordering rule's one silent-wrong — `A` held the zero value and nothing said so — and #14 closed it.

A module may also define **`init()`** functions (**multiple allowed**) — its one-time setup. Each runs
**exactly once, when its module is first imported**, before `main`'s first statement. Across modules that is
**dependency order** (a module's imports are readied before it is); within a module it is **declaration (FIFO)
order**. A second module that imports the first does not run them again. A module the program never imports
does not run them. `init()` is where effectful startup goes — opening a resource, registering, seeding —
rather than inside a constant's initializer, and it readies that module's immutable state.

**When it is imported, not at first use.** There is no guard on the first call into the module: an import the
build resolved is readied before `main`, including one whose names the program never calls. A module the build
never reached is not readied. Making it lazy would cost a guard on every use of every module, and would buy
back only the startup of a module somebody imported and did not call — which a build that resolved the import
has already paid for in every other way. What running at import does cost is that startup work is not free to
be arbitrarily expensive, and the answer is less work in `init()`, not a later one.

There is still **no mutable global**: shared mutable state travels by value or through channels, never a
module-level variable — a top-level binding may not be `mut` outside a module-level `unsafe { … }` group,
and one that is inside a group is **module-private**, never `pub` (see
[Visibility](#visibility--exposing-a-declaration)).

If an `init()` **aborts**, the program ends. The abort is on the main stack before `main`'s body, so there is
no use site it could have been guarded at and no later use to re-abort at: exactly-once holds trivially
because nothing runs twice, and no half-initialized module is ever reachable because nothing is. A module
that must fail recoverably returns a `Result` from a function the program calls, which is the ordinary error
model and not a second one.

### Packages

A **package** is a tree of modules and the unit of **distribution, dependency, and versioning** — the
thing you publish, depend on, and pin a version of. Packages form a **dependency DAG** (a directed
acyclic graph — dependencies never loop back): cycles between packages are rejected.

A build selects **one version per package** across the whole graph — the same package never appears at
two versions in one program — so a package's types keep a single identity program-wide.

> None of this is reachable, and it is not a second `[not yet]`: the marker under Four layers is the one
> that carries the absence. There is no package, so there is no version, no graph between packages, and
> nothing to select.

### Coherence & the orphan rule

A `spec` implementation is **globally unique**: across the entire program there is exactly one
canonical implementation of any `(type, spec)` pair. This is enforced locally by the **orphan rule** —
an implementation must live in the package that defines the type, or the package that defines the spec.

This still lets you **extend an imported type with new behavior**: define your own spec and implement
it for that foreign type — you own the spec, so the orphan rule is satisfied. Giving someone else's
type a new capability is a first-class, everyday move, not a workaround. The only combination the rule
forbids is a **foreign spec on a foreign type** — implementing another package's spec for another
package's type, owning neither; for that rarer case, wrap the type in a **newtype** you own (a
single-field struct: construction wraps it, and the way back out is a written accessor — nothing
casts on its own) and implement the spec on the wrapper.

Coherence needs **no global registry** — the orphan rule plus the **acyclic** package graph guarantee
it. To author an implementation of `(type, spec)` a package must name both; because the dependency
graph is a DAG, at most one of the two owning packages can depend on — and so name — the other, and no
third package can name both without owning either. So the implementation, if it exists, is unique by
construction. Single-version selection is what makes "one type, one implementation"
well-defined.

The orphan rule is enforced, and by the module rather than by the package the paragraph above reasons
from: a third module writing `impl Spec for T` while owning neither is refused with _E2037 `impl Speak for
Dog` is in neither's module — a spec and a type belong to whoever declared them, and an impl belongs with
one of the two_, with a place. Two `impl`s giving one type the same method name in one build are refused
too, which is the narrower thing the flattened namespace can see on its own.

### Modules

A **module is a directory**; the files inside it are the slices it is compiled from. Each file is its own
namespace and privacy unit (see Four layers): a file reaches a sibling's `pub` names by importing that
file, and a sibling's private names not at all (see Visibility).

An import path is a **prefix** and a **package path** (`GRAMMAR#import-path`,
[`GRAMMAR#package-path`](../../GRAMMAR)). The package path is a directory path made of package
names; the **prefix decides which root** it is expanded under, and
**nothing on disk changes which root**:

| Written                   | Root                     | On disk                                        |
| ------------------------- | ------------------------ | ---------------------------------------------- |
| `import "io"`             | the standard library     | `<stdlib>/io.zg` or `<stdlib>/io/`             |
| `import "net/http"`       | the standard library     | `<stdlib>/net/http.zg` or `<stdlib>/net/http/` |
| `import "./http"`         | this project (entry dir) | `<entry>/http.zg` or `<entry>/http/`           |
| `import "github.com/a/b"` | a remote package         | **[not yet]** — _E9105_, refused by name       |

The three roots expand a package path by the same rule, so there is one layout rule rather than three.
The classifier is a **consequence of the name grammar** and not a rule beside it: a
[`GRAMMAR#package-name`](../../GRAMMAR) is `[a-z][a-z0-9_]*` and cannot hold a `.`, so a first segment
that holds one cannot be a package name and can only be a host.

**Reading an import tells you which of the three it names.** Adding, removing or renaming a file can
change only whether an import RESOLVES — never what kind of thing it names. That is what stops a file
called `io.zg` from taking the standard library's `io` away from every file beside it.

Two shapes are ill-formed rather than unresolved, and both refusals are about the string. A `..` or a
leading `/` reaches outside the project. A path spelled twice — `.//x`, `x/`, `x/./y` — is refused
rather than normalised, because normalising two spellings into one module would make a module's
identity computed rather than written; upper case is outside `package-name` for the neighbouring
reason, so that a case-folding filesystem cannot decide whether a program builds. A module's last
segment is bound as an identifier, so it may not be a reserved word.

A name that resolves to **both** a `<name>.zg` and a `<name>/` is **no module**: the pair is refused
rather than ranked, because a silent precedence is a question a reader would eventually have to ask.

`./` is rooted at the entry file's directory and not at the importing file, so one module has one
spelling wherever it is written — `import "./zerg"` names the same module from the entry file and from
two directories down. What that costs is relocation: a module tree that holds the modules it imports
moves with its own imports needing an edit.

Nesting is **flat**: a directory laid out under another only lengthens the import path — there is no
hierarchical privacy, so a nested module gets no special access to an enclosing one. **Import cycles
between modules are rejected** — a module that comes up again while it is still on the way down has no
order for its `init()` blocks and module constants to be readied in, and the refusal names the loop
rather than the walk that reached it. A module two others import is not a cycle either — it is loaded
once.

A file that imports **its own module** is not a cycle at all, and is its own refusal: _E5015 `./greet`
is the module this file is already part of_. There is a perfectly good order for it; the import is
simply meaningless, because a file is already part of its module and reaches a sibling by importing that file.
The advice a cycle carries — put the mutually recursive declarations in one module — is what the author
of that import already did.

So mutually recursive types and functions live in **one module** — which costs nothing, since a
module is a directory of many files that may import each other mutually: an `ast` module can spread `Expr`
and `Stmt` across separate files that each import the other, and the compiler forward-declares while
auto-boxing gives the recursion a finite layout, exactly as for a self-referential type. When two types
in genuinely separate concerns refer to each other, the ban is a nudge to break the cycle by
reference-by-id — usually the better design — rather than to merge them (the package graph is a DAG for
the same reason one level up: mutually dependent packages must become one).

The only thing that must be acyclic regardless of layout is **top-level constant initialization** (see
Program lifetime & top-level initialization): a cycle there has no valid order and is a compile error.
A type naming another type is never such a cycle — only a constant whose initializer transitively needs
its own value.

A file beside the entry file is reached the way every other file is: `import "./beside"`, and then
`beside.helper()`. Naming it bare is _E3114_, which says to spell it `beside.helper` (or _E4016 undefined
function `helper`_ with no import) — not an exception the entry makes, but the rule, since #57 gives no file a
namespace it is in merely by sitting in a directory.

A **single file is a module** wherever a directory would be one — `import "./sib"` beside a `sib.zg`
resolves to that file and its `pub` names, and the standard library is a flat directory
of them. It used to be an undocumented second shape of the import path, reachable by a bare name and
therefore able to shadow; asking for it by name is what makes it ordinary.

### Visibility — exposing a declaration

Every declaration starts **module-private**. `pub` is the one visibility marker, and it means exactly
one thing — **visible to the rest of this package** — never, on its own, to the world. So there are
three scopes but a single keyword:

- **module-private** (the default) — visible only inside the declaring FILE, the unit of privacy (see Four
  layers), and to its module's tests: a sibling file reaches it no more than another module does.
- **package-internal** — a `pub` declaration; the other modules of the same package may name it.
- **package-public** — not a marker but a **position**: a package's external API is exactly the `pub`
  surface of its **root module** (the top directory of the package's module tree). A declaration reaches
  dependents only by appearing there.

To expose an inner type to dependents, the root module **re-exports** it — pulling a package-internal
name, or a whole module, onto the root's own public surface. Re-export is the single mechanism that
builds a package's public surface: nothing escapes the package unless the root names it, so reshaping inner
modules never disturbs the external contract. A declaration can never be more visible than the types it
names — a package-public function cannot take or return a type that is **not itself on the public
surface** (whether module-private, or package-internal and never re-exported), because a dependent could
not name that type. A type's **`pub` methods travel with it**: once the type reaches the public surface,
its `pub` methods are callable by dependents too — visibility reads on a method exactly as on a function.

**Enforced on every declaration a module can name.** Naming another module's module-private FUNCTION is a
compile error, reported with a place — both as a bare call and as the namespaced `lib.helper()` — and so
is reading its module-private CONSTANT, in the same two shapes: the bare `FLOOR` and the namespaced
`lib.FLOOR`. A module-private TYPE is refused the same way, whether it is written bare (`s: Secret`, a
`Secret(…)` construction) or through the namespace (`lib.Secret`); a module-private FIELD is refused on
read and on write alike, which is the other half of the rule requiring one to carry a default. And the
normative sentence above is a rule of its own: a **`pub` declaration that names a type which is not
`pub`** is refused **at the declaration**, so a `pub fn` cannot return, take, or hold in a `pub` field a
type its dependents could never spell.

Two findings are reported where both are true — the export that leaks and the read that reaches in —
because they are two mistakes in two files and one message cannot point at both. The export is the one
with a fix available: the module that wrote `pub` decided to hand the type out and is the only party who
can mark the type `pub` or stop returning it, where a dependent reading a private field can do neither.

A public name is not the collision either: two modules that each declare `pub fn pick` are reached as `a.pick`
and `b.pick`, which build and answer their own. Module constants are per module the same way: two modules that
each declare a private `const LIMIT` read their own.

Nor is a private name two FILES of one module declare. A private plain function and a private module constant
are their declaring file's, as a private generic, struct, enum and `type` are: two files that each declare a
private `helper` or `const LIMIT` declare two, and each file's bare `helper(…)` or `LIMIT` reaches its own. A
`pub` one beside a private one of the name builds too, and `m.helper` from outside is the `pub` one
(`examples/1g/filefns`, `examples/1g/fileconsts`). What collides is two `pub` ones of one name in one module —
_E4077_, the one-directory rule above.

A third file of that module writing the name bare reaches neither, since a sibling's name arrives only through
an import. Where a declaring file keeps it `pub`, the finding names that file and says how to import it —
_E3114_ for a function, _E3116_ for a constant. Where every declaring file keeps it private, that advice could
not work, and the finding is _E3001_ naming the first declaring file in sorted order, sorted so that it is the
same file on every run. A function taken as a value is that same bare name. `f := helper` is _E3001_ where
the call would be, and _E3114_ where that call would be.

A bare name that two IMPORTED modules both declare is refused rather than picked: _E3114 `helper` is declared
in `x.zg` and `y.zg`, and a bare name cannot choose between them_ names both spellings, `x.helper` and
`y.helper`, and _E3116_ says the same of a constant. `spawn helper()`, `defer helper()` and `g := helper`
are that same bare name, and the same finding.

A bare function or constant ONE imported module declares is refused too, because an import binds a namespace
and nothing else (#394). With `import "./aa"`, a bare `f()` is _E3114 `f` is declared in another module, and a
file names what it uses — spell it `aa.f`_, and a bare `LIMIT` is _E3116_ naming `aa.LIMIT`. The spelling is the
one this file bound, so `import "./aa" as bb` is told `bb.f`; a module re-exporting it lends its name, and a file
that bound neither is told the module's own last segment. A call, a read, a function used as a value, a `spawn`
or `defer` callee, a constant's initializer and an array length all answer it. A private one stays _E3001_, as
above.

A private type is under the same rule. Two files that each declare a struct, enum or `type` of one name without
`pub` declare two types, and each file's constructions, field reads, patterns and methods reach its own. What
is refused is a file that declares its own `P` and also writes another module's `sink.P` in a type position:
a type position drops its qualifier, so the two would be spelled alike, and that is _E3158_.

A public type another module declares is spelled with the namespace this file bound for that module. `P(x: 1)` and
`p: P`, where `aa` publishes `struct P`, are _E3115_, and the finding names `aa.P` — or the name an `as` clause bound,
when the import renamed it. A directory module imported as `./shape` is `shape.Point`, the import's name rather than
the file's. The qualified spellings build. A sibling file's public type stays the other sentence of the same code: it
names that file and says to write `import "./two"`.

An impl's spec stays a bare name. The grammar requires the spec to be a bare type-name, so `impl Tag for A` names a
spec another module published, and that is the spelling the import is for.

So is a private GENERIC function. A template is its file's: two files that each declare a private
`fn least[T]` declare two templates, whether they are two modules or two files of one, a bare `least(…)` is
its own file's, and each instance is a C symbol of its own (`examples/1g/generics`). Two modules' public
generics of one name are reached through their qualifier, as two plain functions are. Two `pub` ones in ONE
module are one public name twice when the qualifier names the module: `lib.least` from outside is _E4077_.
A sibling file's qualifier names that file, as `two.helper` does. `two.least` is `two.zg`'s template, and a
private one is _E3001_ naming that file (`examples/1g/sibgeneric`).

The exception is a private METHOD of a `pub` type: another module can call it today. That is the compiler's
gap rather than the language's rule, and `zerg lint` judges such a method by the whole program for that reason
([lint](../tooling/lint.md)).

What the rule compares is the **import path a module was reached by** — the loader's answer, recorded
where the module was resolved and read back by name. It is not computed from where a file sits: `./a`
and `./b` beside each other are two modules, and the standard library is a flat directory
of them.

> The boundary compared is the **module** one, because the package layer above does not
> exist to be the other. So **package-internal** and **package-public** are one tier as far as the
> compiler is concerned: a `pub` declaration is nameable by every module of the build that imports it,
> and nothing narrows that to a package's root surface. It is the same absence the marker under Four
> layers names, read at the place the narrowing would have been measured — not a second fact, and not a
> compiler disagreeing with a built layer. Re-export (`import pub`) builds a surface; nothing yet
> requires a name to be on one.

The one declaration that may not be `pub` at all is a **mutable global** — a `mut` binding inside a
module-level `unsafe { … }` group, which the grammar makes module-private by construction (`GRAMMAR`
group 12). A group is one module's bargain with its own author, and `pub` on it would offer that bargain
to everyone who imports the module. Two codes hold the one rule from its two sides: _E3056 the top-level
binding `x` may not be `mut` outside a module-level `unsafe { … }` group_, and _E4046 the mutable global
`x` may not be `pub`_. Expose a `pub fn` that reads the binding instead — `src/stdlib/log.zg` is the
tree's worked example, and the only such group in the shipping stdlib.

### Importing & referencing

Referencing another declaration is always **explicit** — no wildcard, no transitivity (importing a
package gives you its public surface only, never the packages it imports in turn), and no ambient
imports. Every name is either declared, imported, or a toolchain **built-in** — the primitive keywords
and the prelude (see The prelude & std). What you import depends on the distance:

- **Same module** (same directory) — import the sibling FILE (`import "./a"`, then `a.helper()`); only its
  `pub` names arrive, and two files of one module may import each other.
- **Another module of the same package** — import that sibling module, then name its package-internal
  (`pub`) declarations. A named function among them is a **first-class value**, not only a call target:
  `f := other.helper` binds it, `f(x)` calls it (see [Functions & Closures](../code/functions.md)).
- **Another package** — import the package and see only its root public surface; a dependency's inner
  modules are **not** reachable, so the root's public surface is all a dependent gets.

**Four prefixes, four roots, and no search order.** Reading an import says where it comes from, and
nothing on disk changes that — a file appearing or moving can change only whether it RESOLVES.

| Written                   | Found under                                      |
| ------------------------- | ------------------------------------------------ |
| `import "io"`             | the standard library                             |
| `import "/http"`          | this package's root — where the entry file sits  |
| `import "./http"`         | beside the file that wrote the import            |
| `import "github.com/a/b"` | a remote package — reserved, and refused by name |

The two local prefixes differ as soon as a file is not at the root, and that is what they are for:
`/` reaches a module up the tree without spelling `./../..`, and `./` names a neighbour in a way that
survives the folder being moved. An import path is never a filesystem path — `/x` is `x` under the
package root, not `/usr/x`.

Because every dependency is written down, the import graph is explicit — which is what lets module and
package **cycles be rejected**.

> **Status.** The surface these sections describe is wired today: **string-path imports**
> (`import "util/text"`), **parenthesized import groups** (`import ( … )`), **`as` renames**
> (`import "a/text" as at` binds the whole namespace — its functions and its module constants alike), and
> **one-level `import pub` re-export** onto the root module's public surface. (The re-export is one level:
> `import pub` exposes the named module on this module's surface; it does not transitively re-export what
> that module itself re-exports.)
>
> The **binding** an import introduces is enforced: the prefix of a qualified name must be a namespace
> some `import` in the build actually bound, so an invented `bogus.f()` or a path segment used as a name
> (`util.f()` under `import "util/text"`) is rejected as an undefined name, with a place; two imports
> whose bindings collide, and a binding a top-level declaration already took, are rejected too, and `as`
> is how both are resolved.
>
> **The "no transitivity" rule is enforced.** A binding belongs to the FILE that wrote the `import` — so
> the namespaces a file may name are the ones IT bound, its `as` aliases included, and neither a
> neighbour's nor another module's. A binding is not shared with the file's siblings: an
> `import "strings"` in one file of a module does not put `strings` in the scope of the file beside it.
>
> A **surface** is the module's, though, and the two are different questions: `import pub` written in any
> one of a module's files puts the named module on that module's surface, which is what a dependent sees.
>
> Naming a module this file never imported is a compile error with a place, at every
> position that can spell one: a call, a member read, a `spawn` / `defer` callee, a construction, a variant
> read, and a TYPE — the annotation `c: lib.Counter` and the signature `fn take(c: lib.Counter)` alike. The
> import graph decides what is compiled into the build AND what is nameable inside it, and the two answers
> are told apart from a third: an invented prefix (`bogus.f()`) names nothing anywhere and stays an
> **undefined name**, because sending a reader to add an import for a module that does not exist would be
> worse than the hole.
>
> The three-way answer holds at a **type position** too: `c: bogus.Counter` is _undefined name `bogus`_,
> the same finding the expression side gives, rather than a qualifier silently dropped in favour of its
> last segment.
>
> And the member is looked up **in the module the prefix named**. With `a` and `b` both imported,
> `b.helper()` is _E3084 module `b` has no `helper`_ however loudly `a` declares one — a function, a
> module constant, a type used as its constructor, and a type position all ask it. `pub` is a separate
> question, checked against the module that DECLARED the member, which is why a private one is refused
> naming its real owner rather than the module the program wrote.
>
> **[not yet]** A cross-module function is a **call target only**: `other.helper(x)` works and
> `f := other.helper` reports that the module has no such member, so the first-class value this section
> promises stops at the module boundary. The sentence is also untrue of the module — it HAS the name,
> and a module CONSTANT reads as a value in the same program — so whatever happens to the capability,
> the refusal owes a sentence about the value form rather than about the member (#69). It is _E9106
> NotImplemented: module `m` declares the function `f`, and a module's function is not a value here_.
>
> **[not yet]** A REMOTE package is refused at the import: a path naming a host is _E9105
> NotImplemented: a remote package — the path names a host, and resolving one needs a package layer this
> compiler has not built_. It resolves the standard library and this project, and nothing else.

### The prelude & std

The **prelude** is not imported — its names are **built into the toolchain** and bound in every module
from the start, exactly like the primitive keywords. It holds what the language itself leans on: the
types the operators desugar to (`Either`, `Result`, `T?`, `nil`), the built-in specs (`Eq`, `Ord`, `Hash`,
`Error`, `Iterator`/`Iterable`, `Ref`, and the operator specs — see [Specs & Generics](../core/specs.md)),
and a few pervasive types — the `list`, `map`, and `set` containers (see
[Collections](../code/collections.md)) and the `Ref[T]` resource box. `display` / `debug` are not in it at
all: they are built-in value renderings rather than spec methods (see [Format](format.md)). Primitives —
`bool`, `int`, `str`, … — and `chan`, plus the `defer` and `print` constructs, are likewise grammar and
runtime, not imported names.

A prelude name is **reserved** — a declaration may not shadow or redeclare it — so the operators that
desugar to it can never be knocked out from under the language. **A name is reserved on the day the
toolchain binds it**, and not before: holding `Ord` against a program's own `spec Ord` while nothing
declares an `Ord` would reserve a name for a feature that does not exist, which costs a reader something
and buys the language nothing. So the reserved set grows with the prelude rather than describing it: what
is bound today is `int`, `byte`, `bytearray`, `runearray`, `list`, `map`, `Either`, `Result`, `Err`,
`Left`, `Right`, `Eq` and `Into`, each refused at a declaration with a place — _E2061 `list` is a prelude
name — a built-in container type — and cannot name a struct_ — and the names this page promises that
nothing declares yet (`Ord`, `Hash`, `Error`, `Iterator`, `Iterable`, `Ref`, `set`) join it on the day
they are bound.

Two slots take different halves of that set, and a **call** is what separates them. A type declaration's
name lands in the namespace every prelude name is bound in, so none of them may name a `struct`, an
`enum`, a `spec` or a `type`. A function's name lands where only the names a call can SPELL are — a
callee spelling `int`, `byte`, `bytearray` or `list` is read as a conversion, and one spelling `Either`,
`Result`, `Err`, `Eq`, `Into`, `Left` or `Right` as a construction, before any user symbol is looked for —
and `map` is not among them, because `map[…](…)` is not a constructor and the name has no value form to
take. `fn map(xs, f)` is therefore legal and every other prelude name in the function slot is not.

Two positions are outside the rule altogether. A **method** name is its type's rather than the program's,
so `impl P { fn set(v: int) }` is legal. And a **binding** — a local one or a module constant, which are
one form in the parser — may take a prelude name; shadowing one inside a scope is a loud error at its
first use, which is the thing a declaration was not.

Everything else is the **standard library** — an ordinary package with one difference: **std ships with
the toolchain**, so its version is the compiler's and you never declare it as a dependency. It is
imported explicitly like any package: `io`, `math`, further collections, and the ambient-OS functions
(`env`, the clock, randomness) that read read-only OS state.

Because the prelude is built-in rather than an implicit import, "no ambient imports" holds without
exception.

> **[not yet]** Of the built-in specs the prelude promises, only **`Eq`**, **`Ord`**, **`Hash`** and
> **`Into[T]`** exist. `Error`, `Iterator` / `Iterable`, `Ref` and the operator specs are not declared, so
> `impl Error for P` reports _E3013 no spec named `Error`_ — nothing in the program declares one. `set` and `Ref[T]`
> are likewise absent — `list` and `map` are the containers there are.

### Testing & visibility

A test is ordinary code under the same visibility rules — there is **no test-only backdoor** into
privacy. That decides where a test lives:

- **White-box** — to exercise a module's `module-private` internals, put the test in a **file of that
  same module**; sharing the namespace, it sees the internals directly, with no import and no special
  access.
- **Black-box** — to exercise an API, import it: a sibling module sees the package-internal (`pub`)
  surface, and a separate package that depends on this one sees exactly the package-public surface — a
  true external view.

White-box placement works in **either** shape a directory can have, because a test build resolves a test
file's package the way an import is resolved: **most specific first**. `module_at` answers a single
`<name>.zg` file before it answers a directory, so a `.zg` file beside its neighbours is a module in its
own right — which is what `src/stdlib` is, a flat directory of independent modules. A
`strings_test.zg` there is therefore the test of `strings.zg` alone, and its package is that pair; a test
file that names no such sibling belongs to the **directory**, as before.

What that costs: in a directory that _is_ one module, a `*_test.zg` whose name matches one of the module's
files takes that file alone — `a_test.zg` in a directory of `a.zg` and `b.zg` no longer sees `b.zg`. It is
a loud failure (an undeclared name, at the line that used it) and never a silent one, and the way out is to
name the test file for the module rather than for one of its parts. In exchange the rule is **monotone**:
adding a test file never changes what another package is built from.

Test files are recognized **by the build tool's convention** (e.g. a `*_test.zg` name) and included only in
a test build, never in a normal one — so even a `pub` declaration in a test file in the root module stays
out of the external API (The exclusion, below). As with the entry file, the language itself ascribes no
meaning to the name; the tool does.

### `zerg test`

`zerg test <path>` walks a path for the packages under it, compiles each — its sources, its test files and
a generated driver, so a white-box test reaches the module's internals with no import and no `pub` — and
runs every `#[test]` it finds, reporting `ok` / `FAIL` / `SKIP` / `STUCK` / `CRASH` grouped by file,
counting skips and timeouts apart from passes and failures, and exiting non-zero if any did not hold.

**A package is the module the test file names**, by the most-specific-first rule above, plus the directory's
own `fixtures_test.zg` if there is one, and the driver. One directory may therefore hold several packages,
each with its own driver and its own process.

**And a test package that IS a module is that module.** `src/stdlib/strings_test.zg` forms a package built
from `strings.zg`, so an `import "strings"` reached from anywhere else in that same program resolves to
**this package's sources** rather than loading the module's file a second time. Without that rule the
module arrives in the program twice and the build stops at _E4073 `get` is declared twice in this file_,
pointing into a source nobody touched. Nothing contrived reaches it: a suite imports `testing`, `testing`
renders a note through `log`, and `log` encodes with `json` — so the stdlib modules in `testing`'s closure
are exactly the ones whose suites sit beside them. It is the same mechanism that loads a module once
however many importers it has, not a rule about test files bolted onto the loader.

**The path may be one `.zg` file**, and then it is the **package that file is in** that runs — ancestors
counted from the file's directory, exactly as for the directory itself. A build of the test file **alone**
is a build of nothing, so the file selects a package rather than a file list; `--only` is the tool for one
test.

**The exit status distinguishes a search that found nothing.** `0` every test that ran passed or skipped,
`1` a test failed or timed out, `2` the command could not be carried out (no such path, a `--only` that
matched nothing, a fixture parameter that resolves to nothing), and `3` the search ran and there was no
test in what it searched. `3` is not folded into `2` because the reader's next move differs: a `2` is
fixed by editing the command line and a `3` by looking at the tree. A run that found nothing says so on
stderr as well, but a sentence alone leaves a CI line green forever, and the reader of a CI line is a
shell.

**A `#[test]` is discovered wherever it is written**, and not only in a `*_test.zg` — so a directory whose
only `#[test]` sits in an ordinary module file is a test package too, while `zerg lint` goes on warning
(**L601**) that such a test **ships** ([Decorators](../core/decorators.md)). It adds no package **shape** —
the package a stray `#[test]` belongs to is the one that already compiles the file it is in — so the
monotone rule above is untouched.

The claim inside it ships as well, and gets a second finding: **L602** on an `assert` outside a
`*_test.zg`. There is no flag that strips one, so a claim written in shipping code can abort a running
program — and it is not a weaker check than the one the author meant but a **less specific** one, saying
only that the claim was false. `raise ValueError("xs must be non-empty") if xs.len() == 0` says both.

**A `#[test]` returns nothing** ([Decorators](../core/decorators.md)), and the refusal of a declared return
type comes before anything is compiled: `#[test] fn t() -> bool { return false }` was reported `ok`. It is
refused rather than linted because a lint exits 0 and the run would go on saying `ok`.

**`--only <name>`** runs the tests whose name **begins with** `<name>` — a whole name selects one test, a
stem selects the family. It is applied before anything is generated, so a test it did not select is not
compiled and its fixtures are never built. A filter that selected nothing exits `2` rather than reporting
a green run of nothing.

**`--timeout <seconds>`** is how long one test may take before the run stops waiting on it; the default is
`60`. A test that goes over is reported `STUCK` and counted apart, and the run goes on: a timeout is not a
failed assertion, because nothing was decided. Without it a hung test and a slow test are
indistinguishable, and the hung one takes the whole run with it until CI's own timeout kills the job with
nothing saying which test did it.

**The test process is held to the same limit from outside**, for a test that takes the process with it
rather than returning late. A test process may take `--timeout` once per test it runs, once more for the
fixtures around them, and `PROC_GRACE` seconds (in `cmd/test.zg`) to start and end — looser than the
per-test limit, so a test that limit can still report is reported by it. A process that outlasts its limit is killed together
with every process it started, and a test it leaves with no result is reported `STUCK`. A test process
starts with its input empty and leads a process group of its own, so an interrupt (Ctrl-C) reaches the
runner, which kills every such group still running and exits 130.

**`--jobs <n>`** is how many packages' test processes run at once; the default is `4`. Every package is
planned and built before any of them runs, so a build that fails stops the run before a test has run. Each
package writes its results and its output to files of its own, and the runner reports the packages **in
order**, replaying what each one printed just above its report: the run reads exactly as the one-at-a-time
run of the same tree does, and `--jobs 1` is that run. A process's limit counts from when it started.

**Two paths, and the report says which.** A test runs as a **coroutine**, inside a `guard`, in one process
— which contains an assertion that does not hold and an uncaught abort alike. What no coroutine can
contain is a test that ends the **process**: a stack overflow no check catches (see
[Errors](../code/errors.md)), or `os.exit`. So a test with no result when
the run ends is re-run in a **process of its own** — the remainder, exactly, since a result is written only
after a body returns — and that is what attributes the death to the test that caused it. When it happens
the report says so on a `NOTE` line; a run that quietly changed strategy is a run whose result nobody can
interpret.

#### What a test declares it needs

A `#[test]`'s parameters, and a `#[fixture]`'s, are resolved by the rules
[Decorators](../core/decorators.md) states — a `testing.Context` by type, a fixture by name, a continuation
`fn (T)` for what a fixture produces. What is left to this chapter is what the runner does with them. A
context is passed **by value** and shares what matters anyway: its one field is a channel, and a channel is
a `Ref` value, so a copy shares it; what it carries is in [Standard Library](stdlib.md). A claim is
`assert cond`, the keyword ([Grammar](../surface/grammar.md), group 8), which writes its own message and
needs nothing from the context. Teardown is `defer`, the language's own idiom, so the runner supplies
nothing for it.

```text
#[fixture]
fn db(use: fn (Conn)) {
    c := connect("postgres://tmp/test")
    defer c.close()
    use(c)
}

#[test]
fn test_query(db: Conn, ctx: testing.Context) { … }
```

The framework **composes by nesting** — `db(fn (c) { … schema(c, fn (s) { … }) })` — so dependency order,
teardown order (an inner `defer` fires first), and "only when needed" are all consequences of where the
calls were written. There is no topological sort at runtime and no teardown registry, and a level no test
goes through is never generated at all.

**Everything is resolved before anything runs.** A parameter naming no fixture, a parameter whose type is
not what the fixture produces, and a **circle** among fixtures are each reported with a **place**, for the
whole tree at once, and the run exits `2` having executed nothing.

**A fixture that cannot be built fails every test that needed it** — `FAIL test_query` with _fixture `db`
could not be built: …_ under it, and the run exits non-zero: a test that could not run must never look
like one that passed. If the raise arrives when every test under it has already answered for itself, what
broke was the **teardown**, and the failure is recorded against the fixture instead of against anybody's
test.

#### Where a fixture lives, and what inherits it

A fixture serves the tests of **its own directory**. One that is to serve the directories **below** as well
goes in **`fixtures_test.zg`** — the one file an ancestor contributes downward, to **every** level below it
and not merely the next one. That is pytest's `conftest.py` model, and the fixed name is load-bearing
twice: an ordinary `*_test.zg` is a file **of** its module and reads that module's private names, so
carrying it into a directory below would put it in a scope where those names are not; and an ancestor's own
tests would otherwise run once per descendant directory. Ancestors are counted from the path `zerg test`
was **given**.

An inherited file is **copied into the package** for the length of the run, because a module is a
**directory** — the same reason the generated driver is written there. The copy is byte for byte, so a
diagnostic inside one points at the right line. A package therefore cannot **shadow** an inherited
fixture: two declarations of one name in one scope are refused as the collision they are.

**The scope is the package, not the session.** `pkg/sub` and `pkg/sub2` each build their **own** instance
of an inherited fixture, because each is one driver in one process — pytest's `scope="package"`. Session
scope is deliberately not wanted and is anyway unreachable: a live value does not cross a process
boundary. Likewise, when a test ends the process and the remainder is re-run one process each, each of
those processes enters only the levels its own test is under.

The generated driver and the copy of an inherited fixture file come **off disk as soon as they have been
read**, before the build can emit, compile, link or report anything — so a run that fails leaves a source
directory exactly as it found it. That matters most where it is least visible: the compiler resolves the
standard library by **listing** `src/stdlib`, and a driver left behind there is a file every later build
reads.

#### A module's examples

A package's module is held to its `##` examples as well as to its tests. After the package's own report, `zerg test`
runs them the way [`zerg doc --check`](../tooling/doc.md) does — one program per module, built by `zerg build`, its
output held to the ` ```output ` fences — and reports them as one more test, `examples of <module>`, under the file
the first example is in. A wrong example is `FAIL` with the finding under it, and the run exits `1`; one that
outlasts `--timeout` is `STUCK`. A module with no example adds nothing.

The examples ride on the packages the walk finds, so a module with no test of its own is not reached; `zerg doc
--check` is the command for those. A run under `--only` asks for tests by name, an example has none, and it runs
none.

#### Benchmarks

A **`#[bench]`** is a function `zerg test` **measures** ([Decorators](../core/decorators.md)), and only under
**`--bench`**: without it a run is the tests, and a benchmark is compiled with its package and never called. It
takes **no parameter** and declares no return type — it is called bare, as many times as the measurement needs —
and either one is refused with a place before anything runs, the way a `#[test]`'s return type is. `--only` picks
benchmarks by the prefix rule it picks tests by.

**Benchmarks run after every test, one at a time**, each in its package's own binary. A measurement taken while
other packages' tests share the machine measures the machine, so none starts before every test process has ended,
whatever `--jobs` says. A benchmark is called `n` times, `n` growing until one loop lasts a second, and reported with
the runs that took and the time of one:

```text
pkg/lib/lib_test.zg
  bench bench_sum              2485531 runs  484.97 ns/op
```

A benchmark that raises — an `assert` included — is `FAIL` with the reason, and the run exits `1`; one that outlasts
its process's limit, `--timeout` per benchmark, is `STUCK`. A run under `--bench` ends with one more line, the
number of benchmarks it measured.

#### The exclusion

A normal build compiles no `*_test.zg` — the name is matched where a module's directory is read, in both
compilers — so nothing a test declares reaches the shipped artifact or joins a module's surface, and a name
it repeats or a file that does not parse costs a normal build nothing. Naming one of its declarations is
_E3084 module `lib` has no `only_in_test`_, and naming the file is _E5011 `lib/lib_test` names a test file,
and a normal build compiles none_, both with a place. E3084 does not go on to say that a test file declares
one: that fact is the loader's, and the rule that reports it is in the checker.

A test file is not importable from anywhere, a sibling test file included — a white-box test shares its
module's namespace and reaches its internals with no import at all, which is what makes `zerg test` a
matter of compiling more files rather than of relaxing a visibility rule.

> **[not yet]** One thing past the above: **running two tests of one package at once** — packages run at
> once under `--jobs`, but the tests inside one are serial, `ctx.parallel()` is unbuilt (_E3131 the method
> `parallel` on a Context_), and when it lands tests sharing a fixture will share one instance of it.
>
> A claim over two containers is inside what is built: `assert xs == ys` compares two lists, maps, sets or
> tuples and reports both sides when they differ. `assert (xs == ys)` is the same test reporting its source
> text and no values, for a claim whose operands are too long to read.

### Target-conditional files

Platform and architecture differences are handled the **same way** — at the **file level, by build-tool
convention** — not by an inline `#ifdef` / `cfg` construct, which would fragment code against
`small and crisp`. A module keeps **per-target files** (a name suffix like `_linux` / `_darwin`,
alongside the `_test` convention), and the build includes only the ones matching the selected target; the
language itself stays **target-agnostic**, ascribing no meaning to the name. The exact target-naming and
matching scheme is a build-tool detail, **deferred**.

> **[not yet]** No suffix is recognized. Every `.zg` file in a module directory is compiled into the
> build. A module whose `plat_linux.zg` and `plat_darwin.zg` each declare a `pub fn plat` is refused as a
> collision, _E4077 both define `plat`_ — a clearer failure than picking the wrong one. Two private ones
> build, each file's own, and nothing chooses one for the target; that is still not the feature.
