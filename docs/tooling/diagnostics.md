# Zerg Compile Diagnostics

Every code the compiler reports, and the rule each one names. Part of the
[Language Reference](../language.md). Also in [繁體中文](diagnostics.zh-TW.md).

An `F` or an `L` code is what a **tool** says about a program that already builds, and the
[formatter](fmt.md) and the [linter](lint.md) carry their own.

These are not advisory. A program that hits one does not build, so each is a **compile
error** the build stops on — except two, `E4120` and `E9120`. Each names a `pub` declaration a
`--emit lib` build leaves out of its C header, printed under `warning:` while the library still
builds: the declaration is still part of its Zerg API ([FFI](../runtime/ffi.md)). They carry codes
because a code is a **stable identity for a rule** where a sentence is not: prose gets better, and a
gate that pins the sentence turns red when it does. The codes group by the **kind of question** a code
answers, which is also the order a build meets them:

| Range   | Stage    | The question it answers                                            |
| ------- | -------- | ------------------------------------------------------------------ |
| `E1xxx` | lexical  | text that is not Zerg tokens                                       |
| `E2xxx` | parser   | tokens that are not a Zerg form                                    |
| `E3xxx` | checking | a form whose meaning does not hold together                        |
| `E4xxx` | emitting | a form this compiler will not lower                                |
| `E5xxx` | building | the program as a set of files, which no single file's text answers |
| `E9xxx` | unbuilt  | a form the language has and this compiler has not built            |

**A range names the question, not the file.** The two are usually the same and the stage column
says which, but where they differ the question decides. `emit.zg` is _AST -> C, with the minimal
typecheck emit needs_, so the checking rules reported from it stay `E3xxx` — most of the range,
and the rules #74 moved out of the unbuilt range are there for the same reason: which file
asks a question is an implementation fact, and a reader looking a code up wants to know what kind
of thing went wrong. There is no count of them here, because the counts below are of the numbers
that RETIRED, which is what the table holds and what a reader can check it against; the arrivals
are one more each time a code splits. A source that is not UTF-8 is `E1xxx` for the same reason, though the
driver is what opens the file.

Forty-two codes sat in a range that named a different question and were re-seated — twenty-five
before the first release and seventeen after it. They are listed under
[Retired codes](#retired-codes), which is where a number that moved goes.

`E5xxx` is the one range that is not a point in that order. A build resolves imports before
it lexes what they name and looks for `fn main` after everything is emitted, so the driver's
own findings bracket the other four rather than sitting between two of them.

`E9xxx` is not a stage at all, and it is the one range whose codes are not about the program
in front of it. A `[not yet]` says the LANGUAGE has this form and this compiler has not built
it, which is a different kind of sentence from every other row above — and a different kind
of life: it retires when the form is built rather than when a rule changes its mind. 104 of
them sat in the stage ranges, one future hole apiece punched through the middle. In a range
of their own that churn is confined and the five stage ranges stay dense.

**A range is a thousand numbers, and a stage owns exactly one.** It was not always so: the
scheme was three digits and a hundred numbers a range, the parser used ninety-eight of them
and continued in `E6xx`, the emitter did the same in `E7xx`, and the first digit stopped
naming the stage — the one thing about a code a reader cannot work out for themselves. Four
digits retire that idea whole. There is no continuation range, no rule for opening one, and
no reader who has to learn which two ranges are really one. If a range ever does fill, open a
continuation for that stage and close the old one — two open ranges for one stage means two
places to allocate from, which is exactly what three collisions in one week came out of.

**The three-digit numbering was retired as a whole**, in one commit, before Zerg had a
release. No four-digit code repeats a three-digit one because they are different strings, so
a message printed by an older build still means what it meant — which is the whole of what
retiring a number protects. The mapping from old to new is in that commit and not here: a
catalogue is what the codes ARE, and carrying a second table of what they were would be a
list nobody can ever finish reading.

`make error-codes-check` answers, per range, what the next free code is:

```text
error-codes-check: next free code per range — lexical E1…, parser E2…, checking E3…,
                                              emitting E4…, building E5…, unbuilt E9…
```

**The numbers are left out on purpose.** Every other number on this page is a permanent
identity — that is the whole subject of the page — and this line is the one quantity in the
catalogue that is _supposed_ to move: it advances the moment anybody adds a rule, which is what
makes it worth asking for. A sample that quoted six of them would go stale by design, and it
did, twice in one branch. Run the command for today's answer; what belongs here is the shape of
the reply, which is one code per range and a range that is full saying so instead.

It reads the ranges out of the table above rather than carrying its own copy, so adding one
is a row here and nothing else.

A code sits at the **front of the message**, before the sentence: `E1009 invalid escape in a
rune literal`. Where a diagnostic carries a place, the renderer's `error:` opens the line
ahead of it (`error: E1009 …`); a refusal that has not learned its place yet prints the
message alone, so the code is the first thing on the line either way.

A finding made in a tree the compiler **wrote** — a `#[derive]` expansion, walked at
`<derive:FILE>` — is placed at the decorator that wrote it, in FILE. The expansion's own lines
are text nobody has, and the decorator is the line a reader has to change.

**A code is declared once, in the compiler.** `src/compiler/zerg/rule.zg` is the registry:
one variant of `pub enum Rule` per rule, carrying its number, and every reporting channel
takes a `Rule` rather than a string. So a hand-spelled code is a type error, a rule with no
identity cannot be written, and renumbering the scheme is an edit to that one file. It is
also where two parallel changes meet: a new code is a line there, so a second one lands on
the same lines and **git** says so, before CI is asked.

**A code exists when a gate pins it, and not before.** `scripts/refuse-check.sh` and
`scripts/reject-check.sh` assert the code rather than the sentence, and a `zerg` case that
pins prose instead is a failure by name — otherwise a list that is mostly codes with a few
sentences left in it looks finished from the outside. `scripts/error-codes-check.sh` holds
the four lists to each other: what the registry declares, what a site reports, what a gate
pins, and what this table lists. Asking it that question is what found
**thirteen rules no case had ever made fire**; they are the last section of
`reject-check.sh`.

A reject case keeps a **sentence** as well only where several cases share a code, since what
each one then proves is which values the rule named. The seed keeps sentence matching
throughout: codes are the language's contract, and the seed is the tool that builds the
shipping compiler rather than a part of it (the line
[Conformance](../conformance.md) draws when it declines to mark the seed's gaps).

## The catalogue

| Code    | Rule                                                                                                  |
| ------- | ----------------------------------------------------------------------------------------------------- |
| `E1001` | a string literal is not closed before the end of the line                                             |
| `E1002` | a rune literal is empty                                                                               |
| `E1003` | a rune literal holds exactly one character, and this holds more                                       |
| `E1004` | this character is not part of any Zerg token                                                          |
| `E1005` | a triple-quoted string is never closed                                                                |
| `E1006` | a raw string has no closing quote on this line                                                        |
| `E1007` | a command literal has no closing backtick                                                             |
| `E1008` | a based number needs a digit immediately after its prefix                                             |
| `E1009` | invalid escape in a … literal                                                                         |
| `E1010` | a string literal may not contain a NUL                                                                |
| `E1011` | `…` is not UTF-8 text, and a Zerg source file is UTF-8 text                                           |
| `E1012` | an f-string literal is not closed before the end of the line                                          |
| `E1013` | a bare `}` in an f-string is not text — write `}}` for one                                            |
| `E2001` | `close` is not a select arm head                                                                      |
| `E2002` | a select needs at least one arm                                                                       |
| `E2003` | `…` is not a select arm head                                                                          |
| `E2004` | expected `…`, found `…`                                                                               |
| `E2005` | expected a newline or `;` to separate statements, found `…`                                           |
| `E2006` | `Either[…, …]` has the same type on both sides                                                        |
| `E2007` | `#[derive(…)]` has no declaration under it                                                            |
| `E2008` | an associated value is not a `spec` member                                                            |
| `E2010` | a discriminant `… = …` on an enum whose variants carry a payload — its tag is opaque                  |
| `E2011` | an associated type is not a `spec` member                                                             |
| `E2012` | this program nests more than … levels deep                                                            |
| `E2013` | `…` is a reserved word and cannot name …                                                              |
| `E2014` | a tuple type has two elements or more                                                                 |
| `E2015` | `pub import` is not a form                                                                            |
| `E2016` | `pub` does not go on `init()`                                                                         |
| `E2017` | `pub` does not go on an `impl` block                                                                  |
| `E2018` | a decorator leads its declaration and `pub` sits inside it: write `#[…] pub fn …`, not …              |
| `E2019` | a free function is never `mut fn`                                                                     |
| `E2020` | `pub` does not go on an `unsafe { … }` group                                                          |
| `E2021` | a module-level `unsafe { … }` group does not nest                                                     |
| `E2022` | a module-level `unsafe { … }` group holds declarations                                                |
| `E2023` | `pub` binds to a declaration, and a statement takes none                                              |
| `E2024` | this module-level `unsafe { … }` group is never closed                                                |
| `E2025` | `…` is a reserved word and cannot name a binding                                                      |
| `E2026` | `…(…)` converts a VALUE and was given none                                                            |
| `E2027` | `…(…)` converts one value, and this gives …                                                           |
| `E2028` | `list[T](…)` converts a VALUE and was given none                                                      |
| `E2029` | `list[T](…)` converts one value, and this gives …                                                     |
| `E2030` | a match arm's guard goes before the `=>`                                                              |
| `E2031` | a parameter is `mut &` or nothing                                                                     |
| `E2032` | an import path is a string                                                                            |
| `E2033` | `bytearray(…)` / `runearray(…)` converts a VALUE and was given none                                   |
| `E2034` | `bytearray(…)` / `runearray(…)` converts one value, and this gives …                                  |
| `E2035` | a call writes its type arguments, and a postfix `[ … ]` is an index                                   |
| `E2036` | a `spec` member that is neither a signature nor a provided method                                     |
| `E2044` | a `??` right-hand diverge with a trailing `if` guard                                                  |
| `E2045` | a 1-tuple `( e, )` — a single `( expr )` is grouping                                                  |
| `E2046` | a trailing comma before a closing `)`, `]` or `}`                                                     |
| `E2047` | a `{`-opening expression at the start of an `if`/`for`/`with`/`match` head                            |
| `E2048` | `…` is a reserved word and cannot name a field                                                        |
| `E2049` | expected a field name (or a tuple index) after `.`, found `…`                                         |
| `E2054` | `…` needs a name, and `…` is not one                                                                  |
| `E2055` | a `<-` prefix is a channel direction: only `<-chan[T]` is a type                                      |
| `E2056` | `mut` before a declaration in an `impl` marks a `mut fn` method, and this is not a `fn`               |
| `E2057` | `is` wants a type name on its right                                                                   |
| `E2058` | an f-string's literal text is malformed                                                               |
| `E2059` | an f-string hole holds more than one expression                                                       |
| `E2061` | `…` is a prelude name — … — and cannot name …                                                         |
| `E2062` | `…` applies to the … that follows it, and a statement is not one                                      |
| `E2063` | a second decorator on one item — merge them into its comma list                                       |
| `E2064` | an `#[allow]` names the lint codes it suppresses, and this one names none                             |
| `E2065` | a map entry is `key: value`, and this one has no `:`                                                  |
| `E2066` | `…` applies to the `struct`, `enum` or `spec` that follows it, and what follows is `…`                |
| `E2067` | an `impl`'s spec is named by a bare `type-name`, and `….…` is reached through an import               |
| `E2068` | a decorator holds at least one item, and `#[]` names nothing to apply                                 |
| `E2069` | a `#[derive]` names the specs to generate                                                             |
| `E2070` | a channel is bidirectional, receive-only or send-only                                                 |
| `E2071` | a range with no lower bound                                                                           |
| `E2072` | `…[…]` with no call after it                                                                          |
| `E2073` | `…` is a statement, and an expression is wanted here                                                  |
| `E2074` | `…` is not an expression this compiler reads                                                          |
| `E2075` | a top-level `unsafe` opens a group or marks a `fn`, and this is neither                               |
| `E2076` | the decorator `#[…]` — the set is closed, so an unknown name is not a directive                       |
| `E2077` | `…` is not an `impl` item                                                                             |
| `E2078` | a list pattern takes ONE `..`                                                                         |
| `E2079` | an array length is a compile-time constant, and `…` is not one                                        |
| `E2080` | a format spec is made of `fmt-char`s and a brace is not one                                           |
| `E2081` | a `{…}` in a command literal is ONE argument                                                          |
| `E2082` | a command literal names the program to run, and this one is empty                                     |
| `E2083` | a command literal is `os.command(…)`, and this file does not `import "os"`                            |
| `E2084` | a command literal's hole is a single expression                                                       |
| `E2085` | an `asm(…)` opens with its TEMPLATE, a string literal                                                 |
| `E2086` | an `asm` operand's CONSTRAINT is a string literal                                                     |
| `E2087` | an `asm` operand opens with `in`, `out`, `inout` or `clobber`                                         |
| `E2088` | a `..` in a destructuring target comes last                                                           |
| `E2089` | `fn This.…` in an inherent `impl`, where the body decides                                             |
| `E2090` | `mut fn This.…` — an associated fn has no receiver to mutate                                          |
| `E2091` | `fn This.…` whose body reads `this`                                                                   |
| `E2092` | … is a statement, and a match arm's body is an expression                                             |
| `E2093` | `…` ends the line, so whether the next line is its upper bound cannot be told                         |
| `E2094` | `map[…](…)` is not a constructor — an empty map is the literal `{:}`                                  |
| `E2095` | `#[…]` is written twice in one decorator                                                              |
| `E2096` | `#[…]` takes no arguments                                                                             |
| `E2097` | a variant pattern names its enum and never a module, and `….….…` reaches `…` through an import        |
| `E2098` | `type …[…] = …` — a `type` takes no generics, and a parameterized newtype is a generic `struct`       |
| `E2099` | an `impl` on `…[…]` — a built-in container is not a declared type, so it has no name to key by        |
| `E3001` | `…` is not a public member of module `…`                                                              |
| `E3002` | `…` is not a place, and an assignment needs one                                                       |
| `E3003` | cannot assign to `…`: it is a module `const`, and a constant is never written                         |
| `E3004` | cannot assign to `…`: it is a module binding, and the top level is immutable                          |
| `E3005` | cannot assign to `this`: a method's receiver is a copy, and the form that writes through …            |
| `E3006` | cannot assign to `…`: it is immutable                                                                 |
| `E3007` | cannot assign through `…`: it is immutable                                                            |
| `E3008` | parameter `…` of `…` is a `mut &` and cannot have a default                                           |
| `E3009` | the default for `…` of `…` is …, and the parameter is …                                               |
| `E3010` | `…` carries … and this … …                                                                            |
| `E3011` | argument … of `…` is a `mut &` and cannot cross a `…`: a borrow may not be captured, and …            |
| `E3012` | cannot store through …                                                                                |
| `E3013` | no spec named `…`                                                                                     |
| `E3014` | `…` is parameterized by …, and this `impl` gives … type argument(s)                                   |
| `E3015` | `…` extends `…`, and nothing in this program declares a spec by that name                             |
| `E3016` | `….…` does not match what `…` requires: …                                                             |
| `E3017` | `…` does not implement `…`, which `…` requires                                                        |
| `E3018` | the integer literal `…` does not fit an `int`                                                         |
| `E3019` | a `str` is not indexable                                                                              |
| `E3020` | an `if` expression answers ONE type, and its branches give … and …                                    |
| `E3021` | a `match` answers ONE type, and its arms give … and …                                                 |
| `E3022` | … borrows …, which is a value rather than a place                                                     |
| `E3023` | … writes back to `this`, and the enclosing method holds its receiver by value                         |
| `E3024` | … writes back to `…`, which is not `mut`                                                              |
| `E3025` | `…` is given to two `mut &` parameters of `…` in one call                                             |
| `E3026` | `…` takes … and this gives …                                                                          |
| `E3027` | `…` needs … and this gives …                                                                          |
| `E3028` | element … of this list literal is …, and this gives …                                                 |
| `E3029` | `…` is not a value a … holds                                                                          |
| `E3030` | this divides by a constant `0`                                                                        |
| `E3031` | this expression's value is past what an `int` holds, so it cannot be measured against …               |
| `E3032` | this function's answer is …, and this gives …                                                         |
| `E3033` | cannot bind … to a … binding: `…`                                                                     |
| `E3034` | the binding `…`, or this expression, gives …, which has no type of its own                            |
| `E3035` | `type … = …` names no type                                                                            |
| `E3036` | a struct field, an enum payload or a bound of a `for … in` range is …, and this gives …               |
| `E3037` | cannot assign … to …, which holds …                                                                   |
| `E3038` | argument … of `…` is …, and this gives …                                                              |
| `E3039` | an optional is not an operand of `…`                                                                  |
| `E3040` | operator `…` has no meaning on … and …                                                                |
| `E3041` | operator `…` takes bool operands, and these are … and …                                               |
| `E3042` | operator `…` takes int operands, and these are … and …                                                |
| `E3043` | operator `…` takes numeric operands, and these are … and …                                            |
| `E3044` | operator `…` orders two numbers or two strs, and these are … and …                                    |
| `E3045` | cannot compare a variant with a number — a variant is a value of ITS enum                             |
| `E3046` | cannot compare … and … — they are different kinds of value                                            |
| `E3048` | operator `not` takes a bool operand, and this one is …                                                |
| `E3049` | operator `-` takes a numeric operand, and this one is …                                               |
| `E3050` | operator `~` takes an int operand, and this one is …                                                  |
| `E3051` | operator `…` has … on one side and … on the other, and an operator's operands must …                  |
| `E3052` | the condition of … is an optional, and a condition is bool — bind it with `if v := x { … }`           |
| `E3053` | the condition of … must be bool, and Zerg has no truthiness                                           |
| `E3054` | `…` re-binds a `const`                                                                                |
| `E3055` | `const …` shadows a binding already visible here                                                      |
| `E3056` | the top-level binding `…` may not be `mut` outside a module-level                                     |
| `E3057` | `….…()` renders the value as text, so it takes no arguments beyond the value                          |
| `E3058` | `….…()` renders the value as text, so it is a plain `fn` and not a `mut fn`                           |
| `E3059` | `….…()` answers the `str` the value shows as                                                          |
| `E3060` | `…` is declared twice in this file, once as a generic                                                 |
| `E3061` | `…` is declared in this file both as a generic and as a plain function                                |
| `E3062` | `This` is the self type, and … is outside an `impl`                                                   |
| `E3063` | `…` declares a parameter named `…` twice                                                              |
| `E3064` | `…(…)` converts ONE value                                                                             |
| `E3065` | `…(…)` does not parse a `str`                                                                         |
| `E3066` | `…` holds an …, and an … is not callable                                                              |
| `E3067` | `…` needs a value for … (…): only a `T?` field has an implicit default, and it is `nil`               |
| `E3068` | `this` is a method's receiver, and this function has none                                             |
| `E3069` | undefined name `…`                                                                                    |
| `E3070` | a slice bound is an int, and this is …                                                                |
| `E3071` | a list index is an int, and this is …                                                                 |
| `E3072` | no field `…` on …                                                                                     |
| `E3073` | `.…` reads a tuple element, and … is not a tuple                                                      |
| `E3074` | a tuple of … has no `.…`                                                                              |
| `E3075` | `for … in` walks a list, a map, a str, a range, a channel or an `Iterator`, and … is not iterable     |
| `E3076` | raise carries an `Err`, or a message to build one from                                                |
| `E3077` | `…` is declared twice, once as one kind of declaration and once as another                            |
| `E3078` | `…` is declared twice as the same kind, and not as the private types of two files                     |
| `E3079` | a variant is named through its enum, and this one is bare                                             |
| `E3080` | a side of an `Either` is named through its type, and this one is bare                                 |
| `E3081` | a closure parameter has no type, and its position gives it none                                       |
| `E3082` | a call through a function value gives the wrong number of arguments                                   |
| `E3083` | `…` is declared in a module-level `unsafe { … }` group, and this is safe code                         |
| `E3084` | module `…` has no `…`                                                                                 |
| `E3085` | `…` is already … — an import binds a name into the one value namespace                                |
| `E3086` | this position needs a value, and nil is what it was given                                             |
| `E3087` | `…` opens a statement at the top level, and a compiled program runs nothing there                     |
| `E3088` | cannot `…` to `…`: only a `mut` collection can modify its elements                                    |
| `E3089` | cannot `…` `…`: a collection is frozen against structural change inside its own `for` loop            |
| `E3090` | `…(…)` on a `float` — write the verb: `math.trunc` / `floor` / `ceil` / `round`                       |
| `E3091` | a conversion is one step: `…` -> `…` is `…` -> `int` -> `…`, so write the two                         |
| `E3092` | `…` is not a compiler primitive — the `__zrt_…` set is closed                                         |
| `E3093` | the compiler primitive `…` takes … and this gives …                                                   |
| `E3094` | operand … of the compiler primitive `…` is …, and this gives …                                        |
| `E3095` | an enum discriminant is distinct across variants, and `… = …` repeats one already given               |
| `E3096` | an `impl` in neither the spec's module nor the type's                                                 |
| `E3097` | `#[derive(S)]` on an enum, and a method takes a `This`                                                |
| `E3098` | `#[derive(S)]` on an enum, and a variant carries no value                                             |
| `E3099` | `#[obj]` on something that is not a `spec`                                                            |
| `E3100` | `#[obj]` and a `mut fn` — a wrapped value is a copy                                                   |
| `E3101` | `#[obj]` and a method taking `This` — an object has forgotten its type                                |
| `E3102` | `#[derive(…)]` on something with no structure to read                                                 |
| `E3103` | `del …` names nothing this program declares                                                           |
| `E3104` | `del …` names a function, struct, enum or variant — not a binding                                     |
| `E3105` | `…` is used after del                                                                                 |
| `E3106` | `…` is used after del on some paths                                                                   |
| `E3107` | a channel of optionals is refused                                                                     |
| `E3108` | the mutable global `…` may not be `pub`                                                               |
| `E3109` | cannot receive on a send-only `…`                                                                     |
| `E3110` | cannot send on a receive-only `…`                                                                     |
| `E3111` | cannot close a receive-only channel `…`                                                               |
| `E3112` | a channel direction only narrows: a `…` cannot fill a `…`                                             |
| `E3113` | `fn main` takes something other than the command-line arguments                                       |
| `E3114` | a bare name another file of this module declares, or another module does                              |
| `E3115` | a bare type name another file of this module declares, or another module does                         |
| `E3116` | a bare module constant another file of this module declares, or another module does                   |
| `E3117` | `if … := …` over a … — it binds the Left of a Result[T] or a T?                                       |
| `E3118` | `in` over … compares its elements for equality, and … has none                                        |
| `E3119` | `in` over … — a set names a list's elements, a map's keys, a range's members or an error kind         |
| `E3120` | `?` on a … — it unwraps the Left of a carrier                                                         |
| `E3121` | `!` on a … — it forces a Result[T] or a T?                                                            |
| `E3122` | `??` on a … — its left side is a Result[T] or a T?                                                    |
| `E3123` | the method `…` on an Err takes no argument                                                            |
| `E3124` | the method `…` on a Err — the `Error` interface is `message`, `unwrap` and `code`                     |
| `E3125` | `ok_or` takes the error to answer an absence with, and none was given                                 |
| `E3126` | `ok_or` takes ONE error to answer an absence with                                                     |
| `E3127` | `ok_or` answers an absence with an `Err`, and this is a …                                             |
| `E3128` | `ok` forgets the Right and takes no argument                                                          |
| `E3129` | the method `…` on a … — a carrier answers `ok_or` on a `T?` and `ok` on an `Either`                   |
| `E3130` | `….…(…)` — an enum type answers `of(n)` and its own variants                                          |
| `E3131` | the method `…` on a …                                                                                 |
| `E3132` | the pattern `…` on a … — it has Left and Right, and a Result[T] also Ok and Err                       |
| `E3133` | `fn main() -> …` — the entry's shapes are `fn main()`, `-> int` and `-> Result[nil]`                  |
| `E3134` | the method `…` on a keyed container — it answers `len` and `has`, and is read with `m[k]`             |
| `E3135` | the field `…` on an Err — it has `kind`, and its message is `message()`                               |
| `E3136` | a range whose upper bound is `nil`                                                                    |
| `E3137` | the list method `…` — a list answers `len` and `append`, and is read with `xs[i]`                     |
| `E3138` | `….…` reads `this.…`, and a spec is field-blind                                                       |
| `E3139` | a `[T; N]` slot takes `…` element(s) and this literal has `…`                                         |
| `E3140` | `…` is outside `[T; N]` — a constant index is checked at compile time                                 |
| `E3141` | an array answers `len`, and is read with `a[i]`                                                       |
| `E3142` | an int renders as `b`, `o`, `x`, `X`, `c` or `d`, and a format spec asked for another                 |
| `E3143` | `asm(…)` is legal only inside `unsafe`                                                                |
| `E3144` | an `asm` operand list writes its `out` and `inout` before its `in`                                    |
| `E3145` | `…` is a raw-pointer operation, and every one of them is `unsafe`-only                                |
| `E3146` | `.…()` needs a pointee and `ptr` has none                                                             |
| `E3147` | `…` takes … arguments and this gives …                                                                |
| `E3148` | `ptr…(…)` casts a raw pointer or an address, and … is neither                                         |
| `E3149` | this value is an `unsafe fn(…)`, callable only from unsafe                                            |
| `E3150` | `…` declares no `…` — an `impl` declares the methods and associated fns it has                        |
| `E3151` | `…` is a METHOD of `…`, reached through an instance                                                   |
| `E3152` | `…` is an ASSOCIATED FN of `…`, reached through the type                                              |
| `E3153` | an array length names `…`, and no compile-time constant this build can fold answers to it             |
| `E3154` | a method on a type with several spec impls says which by nothing                                      |
| `E3155` | a binary same-type member, or `==`, `!=` or `in`, called on a boxed value                             |
| `E3156` | a generic enum's variant written where nothing says which specialization                              |
| `E3157` | a generic method called on a boxed value                                                              |
| `E3158` | a type position qualifies a type this file also declares as its own private one                       |
| `E3159` | a `type` declaration whose chain of `type` declarations goes round a cycle                            |
| `E3160` | an associated fn of a spec, reached through a box or the spec                                         |
| `E3161` | `#[derive(S)]` on an enum, and `S` declares an associated fn                                          |
| `E3162` | `#[obj]` on a spec that declares an associated fn                                                     |
| `E3163` | `for mut` binds each element in place, and a … has no slots to bind                                   |
| `E3164` | `for mut` walks a place spelled by names, fields and literal indexes, and this `…` is not one         |
| `E3165` | `…(…)` is sealed — `#[sealed]`, or an `impl New`, makes the field-wise constructor private to `…`     |
| `E3166` | `…` is not a Zerg type — the integers are `int`, `uint`, `byte` and `rune` and the float is `float`   |
| `E3167` | `…[T]` is not a Zerg built-in — every primitive's size is fixed by the language                       |
| `E3168` | `del …` inside a loop that `…` was declared outside of — the next iteration would use it              |
| `E3169` | `del …` inside the `for … in` that walks it — the loop reads its operand on the way out               |
| `E3170` | `impl New` on the built-in type `…` — a scalar's `new` is its conversion, guarded, and built in       |
| `E3171` | an inherent `impl` on the built-in type `…` — an inherent impl belongs with its type                  |
| `E3172` | `…(…)` over …: `f32` is a storage format that converts to and from `float` alone                      |
| `E3173` | operator `…` on …: `f32` is a storage format with no numeric profile                                  |
| `E3174` | an f32 is a storage format and has no rendering — render the `float` it widens to                     |
| `E4001` | `…` outside of a loop: it belongs to a `for`, and a `select` arm is not one                           |
| `E4002` | a `from` cause is an `Err`, and … is not one                                                          |
| `E4004` | `…(…)` names one side of an `Either`, which holds exactly one value                                   |
| `E4005` | `?.` reads through an optional, and … is not one                                                      |
| `E4006` | `int(v)` reads the discriminant, and enum `…` carries a payload, so its tag is opaque                 |
| `E4007` | `?` early-returns the RIGHT of …, so the enclosing function must answer a carrier with …              |
| `E4008` | `…` has been instantiated … times and is still asking for more                                        |
| `E4009` | the type parameter `…` of `…` is not decided by this call                                             |
| `E4010` | `…` does not implement `…`, which `…`'s type parameter `…` is bounded by                              |
| `E4012` | `…(…)` converts a value, and … may not have one                                                       |
| `E4013` | an enum converts to `int`                                                                             |
| `E4014` | `….of(n)` reverses the discriminant, and enum `…` carries a payload, so its tag is opaque             |
| `E4015` | `[…]` indexes a value, and … may not have one                                                         |
| `E4016` | undefined function `…`                                                                                |
| `E4017` | `…` has … fields and this gives …                                                                     |
| `E4018` | variant pattern `…` cannot match a subject of type …                                                  |
| `E4019` | non-exhaustive match: missing variant ….…                                                             |
| `E4020` | `…` on a … needs an `Eq` — there is no structural equality by default                                 |
| `E4021` | `…` is declared … and the value is …: unwrap it with `?? …`, `!` or `if … := …`                       |
| `E4022` | `print` needs a value, and … may not have one                                                         |
| `E4023` | `…` is declared to answer …, and its body falls off the end                                           |
| `E4024` | cannot derive `…`: the derivable specs are compiler-owned, and a `spec` you write is …                |
| `E4025` | `…` declares `…` twice                                                                                |
| `E4026` | `…` is in a by-value cycle with no carrier on it                                                      |
| `E4027` | `…` declares … named `…` twice                                                                        |
| `E4028` | this expression chains more than … levels deep                                                        |
| `E4029` | `…(…)` converts a scalar, and … is not one                                                            |
| `E4030` | `…` is not a variant of `…`                                                                           |
| `E4031` | `…` is a variant of `…`, not of `…`                                                                   |
| `E4032` | this catch-all arm makes the following arms unreachable                                               |
| `E4033` | `…(…)` says which side of an `Either` a value is, so it needs a declared one to be                    |
| `E4034` | a … is an identity rather than a value, and the language gives it no equality                         |
| `E4035` | `into` is a method of the `Into` spec, and no built-in type implements it                             |
| `E4036` | non-exhaustive match: missing a catch-all `_` arm                                                     |
| `E4037` | a `return` with no value, in a function declared to answer …                                          |
| `E4038` | a … may hold no value, so `…` has nothing to compare                                                  |
| `E4039` | the discriminant of `….…` is not a compile-time constant                                              |
| `E4040` | a fill count is a compile-time constant, and … is not one                                             |
| `E4041` | a fill count is how many copies to make, and `…` is negative                                          |
| `E4042` | a range arm's bound is a compile-time constant, and `…` is not one                                    |
| `E4043` | `…` needs a channel, and … is not one                                                                 |
| `E4045` | the field `…` of `…` is module-private, so it must carry a default                                    |
| `E4053` | a `…` takes a … or a …, and this bare value is neither side                                           |
| `E4054` | no field `…` on … (optional chain `?.…`)                                                              |
| `E4055` | `?` propagates a right the enclosing function does not answer                                         |
| `E4056` | no type named `…` (…)                                                                                 |
| `E4057` | `is …` wants an Err on its left, found a …                                                            |
| `E4058` | `in …` wants an Err on its left, found a …                                                            |
| `E4059` | `list[…](…)` converts a `str` to its bytes, and this is …                                             |
| `E4060` | `list[…](…)` — a `str` bridges to its bytes or its code points                                        |
| `E4061` | `[…]` indexes a list or a map, and this is …                                                          |
| `E4062` | `….of(n)` takes one integer — the discriminant to reverse                                             |
| `E4063` | `…` is testable but not constructible                                                                 |
| `E4064` | no type named `…` to construct                                                                        |
| `E4065` | no variant named `…` — a constructor pattern names one of the subject's                               |
| `E4066` | non-exhaustive match: missing the Left or the Right case                                              |
| `E4067` | non-exhaustive match: missing the `true` or the `false` case                                          |
| `E4068` | these constants depend on each other and none can be given a value first                              |
| `E4069` | a closure captures `…`, and this compiler cannot work out what it holds                               |
| `E4070` | `len` takes no argument, and this gives …                                                             |
| `E4071` | `has` asks about one key, and this gives …                                                            |
| `E4072` | `…` has … type parameters and this gives …                                                            |
| `E4073` | `…` is declared twice in this file — one scope declares a name once                                   |
| `E4074` | a variant pattern's qualifier is not the subject's enum                                               |
| `E4075` | a binding takes the name an import bound in this file                                                 |
| `E4076` | a … is an identity rather than a value, and the language gives it no rendering                        |
| `E4077` | `…` and `…` both define `…` — one name a module, or a type, holds once                                |
| `E4078` | … of anything but a function, a method, or a namespaced function                                      |
| `E4079` | a map key of type float or an identity — it has no equality a hash can agree with                     |
| `E4080` | the default on field `…` reads a field that is not an earlier one                                     |
| `E4081` | `…` MUTATES its list, and a slice, a call result or a literal is a value                              |
| `E4082` | a tuple pattern names … element(s) and a … has …                                                      |
| `E4083` | a tuple pattern matches a tuple                                                                       |
| `E4084` | a list pattern matches a list                                                                         |
| `E4085` | a struct pattern names `…` and the value is a …                                                       |
| `E4086` | `…` has no field `…`                                                                                  |
| `E4087` | a struct pattern names every field or ends in `..`                                                    |
| `E4088` | the sides of an or-pattern bind the same names                                                        |
| `E4089` | `…` has no associated value `…`                                                                       |
| `E4090` | cannot derive `From` for `…`: it is not an enum                                                       |
| `E4091` | cannot derive `From` for `…`: two variants carry one payload type                                     |
| `E4092` | cannot derive `From` for `…`: no variant carries exactly one payload                                  |
| `E4093` | a type application gives the wrong number of arguments                                                |
| `E4094` | a generic type named without its arguments                                                            |
| `E4095` | a type parameter no field mentions, so a construction cannot solve it                                 |
| `E4096` | `deref` on something that is not a `Ref[T]`                                                           |
| `E4097` | `Ref`'s drop action is not a named function                                                           |
| `E4098` | `#[derive(Ord)]` on a type with a `float` field                                                       |
| `E4099` | `#[derive(Ord)]` with no `Eq` beside it                                                               |
| `E4100` | `set()` written where no type says what it holds                                                      |
| `E4101` | a value callee that is not a function                                                                 |
| `E4102` | `nil` matched against something with no absent side                                                   |
| `E4103` | a `match` over an optional with no `nil` case                                                         |
| `E4104` | a `match` over an optional with no present case                                                       |
| `E4105` | a named argument where nothing has parameters                                                         |
| `E4106` | a named argument naming no parameter or field                                                         |
| `E4107` | a named argument naming one already given                                                             |
| `E4108` | a positional argument after a named one                                                               |
| `E4109` | names that skip a parameter with no default                                                           |
| `E4110` | an open-ended range used as a value                                                                   |
| `E4111` | an `unsafe` `spec` member                                                                             |
| `E4112` | an `unsafe` method supplied for a spec requirement                                                    |
| `E4113` | an `unsafe fn` — the group is the only unsafe context a declaration sits in                           |
| `E4114` | `unsafe` written as part of a type                                                                    |
| `E4115` | a raw `ptr` named outside an `unsafe { … }` group                                                     |
| `E4116` | `get` asks about one index or key, and this gives …                                                   |
| `E4117` | `#[derive(Hash)]` on a type with a `float` field                                                      |
| `E4118` | `#[derive(Hash)]` over a field whose type has no `Hash`                                               |
| `E4119` | a map key or set element of type … — a declared type with no `Eq` or no `Hash`                        |
| `E4120` | `…` is left out of the C header: it is not FFI-safe — a warning                                       |
| `E4121` | the foreign binding `…` cannot cross the C boundary: … is not FFI-safe                                |
| `E4122` | a foreign binding outside its one shape: in a group, not `mut` or `pub`, typed `fn`, one C name       |
| `E4123` | `ffi.symbol(…)` written where no foreign binding is                                                   |
| `E4124` | `#[derive(Encode)]` / `#[derive(Decode)]` over a field with no row or nothing to delegate to          |
| `E4125` | `#[derive(Encode)]` / `#[derive(Decode)]` in a file that does not import `codec`                      |
| `E4126` | a pattern binds each name once, and this one binds `…` twice                                          |
| `E4127` | a function on a direct recursion cycle whose array-typed locals exceed what an overflow unwinds in    |
| `E4128` | `…` and `…` are both … in C — two declarations share one C name; rename one                           |
| `E5001` | this entry file declares no `fn main`                                                                 |
| `E5002` | cannot resolve import `…`, and where it was looked for                                                |
| `E5007` | `…` is a module this build compiles and this module did not import                                    |
| `E5008` | `…` is not a public type of module `…`                                                                |
| `E5009` | `…` is module-private, and … is on a `pub` declaration                                                |
| `E5010` | `…` is not a public field of `…`, which module `…` declared                                           |
| `E5011` | `…` names a test file, and a normal build compiles none                                               |
| `E5012` | `…` is not an import path — the escape, the second spelling, the `.zg`, the name, the reserved word   |
| `E5013` | `…` is both a file and a directory, and a module is one shape or the other                            |
| `E5014` | import cycle: `…` -> `…` -> `…`                                                                       |
| `E5015` | `…` is the module this file is already part of                                                        |
| `E5016` | this unit emits more than `…` bytes of C — `$ZERG_EMIT_MAX`                                           |
| `E5017` | an import reaches past a folder that declares a surface                                               |
| `E9001` | a parameterized `…[…]` as …                                                                           |
| `E9015` | an associated type binding `type … = …` in an `impl`                                                  |
| `E9028` | an associated type projection `….…`                                                                   |
| `E9042` | `type … = …` over a non-scalar                                                                        |
| `E9043` | `…` leaving a `guard` block                                                                           |
| `E9049` | `…` MUTATES its list, and `…` is a value rather than a place                                          |
| `E9052` | a map key of type …                                                                                   |
| `E9056` | the list method `…`                                                                                   |
| `E9062` | `in` over … — a range's members are found by comparing its bounds                                     |
| `E9069` | … whose value has no type this compiler can name                                                      |
| `E9070` | `…` re-binds a name a `match` arm's pattern already binds                                             |
| `E9078` | `is …` names no type to compare against                                                               |
| `E9099` | … of the method `…` on a built-in receiver, which a thunk does not reach                              |
| `E9100` | the container method `…` on a map or a set                                                            |
| `E9103` | a `spawn`/`defer` of `…`, a binding that HOLDS a function                                             |
| `E9105` | a remote package — the path names a host, and resolving one needs a package layer                     |
| `E9107` | the method `…` on a … — `display`, `debug`, `format`; `next` on a channel; `iter` on what `for` walks |
| `E9111` | an array length reached through an import                                                             |
| `E9112` | the array method `…`                                                                                  |
| `E9117` | a slice of an array — its length is part of its type                                                  |
| `E9118` | a spec value called or rendered, or an application named, while nothing implements it                 |
| `E9119` | `#[derive(Hash)]` over a field whose `Hash` is not built                                              |
| `E9120` | `…` is left out of the C header: the boundary has no C form for it yet — a warning                    |
| `E9121` | the foreign binding `…` cannot cross yet: the boundary has no C form for …                            |
| `E9122` | a value generic parameter `…: …` on a type                                                            |
| `E9124` | the error kind `…` as a type                                                                          |

They are reported the moment a file is **read**, before its imports are scanned — scanning
them parses, and a parser handed unreadable text can only say something untrue about it.
That is what it used to say: `` `b'b` is not an expression this compiler reads ``, which
names the wrong layer, the wrong problem, and a fragment of what the person wrote.

`E1008` had no message at all. `0x` lowered to a C `0x`, which cc read as zero, so a
malformed literal compiled and the program answered 0. It says **immediately** because the
digit is part of the prefix's own production: `0x_1F` has digits after `0x` and is still not
a number, since a grouping `_` sits between two digits and there is none to its left.

One rule stood among them and has **retired**. It reported a bare name in pattern position —
"`Zzz` is a variant of some enum, and a pattern names one through its enum" — decided by the
name's first letter, in a parser that had resolved nothing and knew of no enum. So it fired
on programs that declared none, and the sentence naming the enum was simply false. A bare
name in pattern position is **always** a fresh binding
([Grammar](../surface/grammar.md)), whatever its case, and the mistake the rule was aimed at
— two variants written without their enum — is `E4032` instead: the first binds everything,
so the arms below it are unreachable.

### Retired codes

**A retired number is never reused.** A code is a stable identity, and reusing one makes an
old build's message mean something it never meant — a report from a user, a log, a bug
filed last year, all silently reassigned to a different rule. So a retired code leaves the
table above and is listed here instead, and the range it sat in goes on counting from its
own high-water mark.

That is also what makes the catalogue **queryable**. `make error-codes-check` reports the
**next free code in every range**, which is the question anybody adding a rule has —
including two agents working in parallel, who between them collided on three numbers in a
single week because the only way to ask was to read the table by eye. The answer is only
reliable while every number below the mark is accounted for, so the gate holds each range to
exactly that: a number that is neither listed above nor listed here is a **gap**, and a gap
is a code somebody may reissue without knowing.

**Twenty-five, and they are one event rather than twenty-five.** A range names the KIND OF
QUESTION a code answers, and these twenty-five sat in a range that named a different one. They
were re-seated in a single pass **before the first release**, which is the only time it is
free: nothing has ever shipped under these numbers, so no report, no log and no bug filed
last year carries one. They are listed here all the same, because the rule that a number is
never reused is a rule about the NUMBER and not about who happens to have seen it.

**Seventeen more, and these had shipped.** They sat in `E9xxx`, which says the LANGUAGE has this
form and this compiler has not built it — and not one of them was a form. `ok_or` handed two
errors, a field an `Err` does not carry, `?` on an `int`: wrong programs wearing a
`NotImplemented:` prefix. A code in that range retires the day its form is built, and a rule with
no form has no such day, so each was a number that could never be spent. They answer a question
about the meaning of the program in front of them, so they now carry a checking number (#74).
Three others were asked TWO questions at one raise site and **split** rather than moved: `E9061`,
`E9062` and `E9100` keep their numbers for the half that really is a form, and the other half took
`E3118`, `E3119` and `E3134`. Unlike the twenty-five above these had shipped, under v0.1.0, so a
message from that build says `E9088` where this one says `E3125` — which is the case this table
exists for.

**A fourth split, found after the move.** `E9094` was read as a wrong program and retired into
`E3131`, and it was two questions as well: `c_free_method`'s fallback answers every name no type
declares, and five of those names are the language's rather than a type's — `display` and `debug`,
which every value renders with, `format`, which `f"{x:spec}"` desugars to, `next` on a channel, which is
an `Iterator[T]`, and `iter` on everything `for … in` walks, since an `Iterator[T]` is trivially an
`Iterable[T]`. Those five are forms, so they
took the fresh **`E9107`**. The number they had is spent: `E9094` stays retired and is not reissued.

**A fifth split, and the one that was inside this change the whole time.** `E9100` is the map's
fallback and `E9056` is the list's — one arm apart, the same shape, the same two questions — and only
the map's was asked the second one. So `xs.wobble()`, a method the language does not give a `list` and
no build will grow, was refused with `NotImplemented:`: a permanent rejection filed as a form that is
coming, which is the whole of #74, alive inside #74. The eight names the chapters mark `[not yet]` keep
`E9056` and retire as each is built; every other name takes **`E3137`**. A split is a property of a
FALLBACK rather than of a code, and every fallback that cannot hold a declaration has these two
questions behind it — which is why the first four were found by reading codes and this one was not.

**One more retired because its form was BUILT.** `E9004` refused a generic `struct`. The declaration is a
template now, an application is an ordinary type under its applied name, and what a use can still get
wrong has codes of its own — `E4093`, `E4094` and `E4095`.

**And the drop it carries.** `E9114` refused a `Ref` given an action beside the value. That is the form
`docs/runtime/ffi.md` writes for a foreign handle — `Ref(raw!, sqlite3_close)` — and it is built; what a
reader can still get wrong is giving it something that is not a named function, which is `E4097`.

**And the impl that stands for all of them.** `E9037` refused an `impl` carrying its own type parameters,
on the reasoning that one impl standing for every instantiation of its target needs those instantiations
monomorphized. They are, so it is materialized per instantiation the way a generic `fn` is per call.

**Two more, and the second is what the first was for.** `E9058` refused `Ref(x)` / `deref(r)`; the counted
cell it names is the one a `chan`, a `str` and a recursive type were already held in, and `Ref` puts a name
on it. `E9104` refused `import "atomic"` because the module could not be built — it waited on a generic
struct, then on an `impl` on its application, then on `Ref[T]`, and with the last of them the module
imports and its operations run.

**And one more, the same day.** `E9113` said a type argument that is itself a type parameter could not be
built. A type's arguments are carried inside its name and substitution cannot see through one — which was
true, and what was missing was the table saying what an application is made of. With the table, a parameter
passes through an application.

**And three whose form has since been REMOVED (#182).** `E9027`, `E9073` and `E9109` retired when the
standalone `unsafe fn`, the `unsafe fn` type and the `unsafe fn` method were built. That is still what
happened, and it is why those numbers left; the form itself is gone now — `unsafe` has one spelling, the
group — which changes nothing about the retirement. A number is retired for the event that retired it,
not for the state of the language afterwards, and it is never reused either way.

**One retired because the language took a position (#123).** `E9036` refused an `unsafe` `spec`
signature as a form this compiler had not built. It is not a form that gets built: `unsafe` says who
vouches and a `spec` says what a method does, so a requirement states a contract and how an
implementation keeps it is its own business. The number moved to `E4111`, which is a rule rather than a
gap, and `E4112` is the same rule read from the implementation's end.

**Three retired the day their forms were built (#173).** `E9010` refused a named argument, and it is the
whole of GRAMMAR#arg now: a name picks a parameter in a call and a field in a construction, which is what
lets a defaulted one in the MIDDLE be skipped. `E9068` refused `nil` as a pattern, and `nil` names an
optional's absent side now — with the arm beside it binding what the optional HOLDS, which is what makes
the pair exhaustive. `E9077` did not retire and NARROWED: a range is a value, and what is left under that
number is a range whose bounds this compiler cannot compare.

**One retired because the form it named was BUILT.** `E9060` said a type carries one `Into`. It carried
one because a method was keyed by its NAME; the key now folds in the parameterized spec its `impl` names,
which is what `docs/core/specs.md` already made the implementation's identity. A code in `E9xxx` retires the
day its form is built, and this is that day.

**One retired because an unnamed form compares (#295).** `E9057` refused `==` over a `list`, a `map` or a
tuple, on the ground that a container has no declaration to derive an `Eq` on. It needs none: an unnamed
form has `Eq` when every part has it, so what is refused now is the part, under the code that part
already had — `E4020` for a declared type with no `Eq`, `E4038` for a carrier, `E4034` for an identity.

**And one because `in` asks that comparison (#358).** `E9061` refused `x in xs` over a list of containers
or of a declared type carrying an `Eq`: the equality was there and nothing called it. `in` calls it now, so
an unnamed element is refused for its part, under those same three codes. A `map` or a `set` is asked by
hash and not by `==`, and a container key has none: that half was never this code's gap and answers as
`E9052`, the number a map built with such a key already had.

**One retired because the rule it stated was never the language's (#359).** `E4011` refused `str(xs)` and
`f"{xs}"` over a list that is not bytes or code points, on the ground that a composite has no rendering.
Every composite has had one since the structural rendering was built, and `print xs` and `xs.display()`
used it; the two spellings that go through `str(…)` were left refusing. They render now, as
`docs/runtime/format.md` says all four do, which is also what lets `assert xs == ys` report its two sides.

**One retired the day a closure's default was built (#440).** `E9034` refused a default on a closure
parameter, on the ground that a closure is reached through a value, which has no declaration to read a
default from. One callee does have it in view, a name bound with `:=` straight to the literal, and a call
by that name fills the default. Through any other value an omitted argument is the arity rule's `E3082`.

**One retired the day the optional method call was built (#439).** `E9009` refused `p?.m(…)`, a call after
an optional chain. The call is made only when `p` is present and answers an optional, as a field read through
`?.` does; what a reader can still get wrong is a method that writes through its receiver, which is `E4081`
or `E3022`, as it is on `p!`.

**And one the day an open range got its end (#439).** `E9050` refused `xs[a..]` and `for i in n..`, the two
places an open range needs a bound. A slice now runs to the list's length and a loop counts up until it is
left; a range VALUE stays bounded, and that is `E4110`.

**And the range it narrowed to (#439).** `E9077` refused a range of `float`, `uint` or `str` as a value,
since a range value held its bounds as signed integers. Such a range is held as its own `(T, T, bool)`
now, so it binds, passes and is tested, a `str` one by its bytes. What is left is an aggregate's, `E9062`.

**One left E9xxx because GRAMMAR derives no such form (#439).** `E9067` refused `map[str, int](…)` as a
constructor this compiler had not built. GRAMMAR#postfix makes a `[ … ]` after a name an index, so no
program calls a type, and an empty map is the literal `{:}`; the refusal is a rule now, `E2094`.

**One retired the day `#[sealed]` was built (#442).** `E9079` refused the decorator as reserved and unbuilt.
It now makes a struct's field-wise `T(…)` constructor private to the declaring file; a construction from
anywhere else is `E3165`, and a public associated fn is how a dependent builds one.

**One left E9xxx because the language dropped the form (#442).** `E9063` refused `i8`…`i64`, `u8`…`u64`,
`f32` and `f64` as a fixed-width ladder not yet declared. Zerg's scalars are `int`, `uint`, `byte`, `rune`
and `float`, and the FFI table already maps each to a fixed C type, so a ladder adds nothing; C's platform
widths are the boundary-only aliases. The refusal is a rule now, `E3166`.

**And one left the ladder for a class of its own (#506).** `E3166` refused `f32` with the rest. It is a
storage format now, a primitive with no numeric profile ([Types](../core/types.md)): a conversion other than
to or from `float` is `E3172`, an operator is `E3173` and a rendering is `E3174`. `f16` took its place on
the ladder's list.

**And `sizeof` / `alignof` with it (#442).** `E9046` refused both as compile-time built-ins not yet built,
with whether a layout is a built-in or a library facility left open. It is neither: a primitive's size is
fixed by the language and `p.offset(n)` counts pointees, so nothing names a layout. The rule is `E3167`.

**One retired the day a function's value parameter was built (#454).** `E9029` refused `[N: int]` wherever
it was written. A function's is read from an argument's `[T; N]` and monomorphized like a type parameter;
a type's is written in type position, which reads no value yet, and that half took the fresh `E9122`.

**One retired the day the scheduler took the args (#463).** `E9097` refused `fn main(args: list[str])` in a
program that uses concurrency: `main` runs as coroutine 0, and every scheduler entry shim took a nullary
function. The scheduler has an entry per shape that takes the args list now, so `main` receives it there.

**One retired the day a module's function became a value (#466).** `E9106` refused `f := other.helper`, a
function named through another module, which was a call target only. It reads now as a local function does:
the declaring module's function, bound, passed or stored, with `pub` asked as the namespaced call asks it.

**One retired the day a field default could read an earlier field (#467).** `E9071` refused
`struct P { pub a: int; pub b: int = a * 2 }`. A construction now binds each field it has filled for the
defaults after it, as a call binds the earlier arguments, so `b` reads this construction's `a`.

**One retired the day a generic type's `New` was built (#496).** `E9123` refused `Box(a)` outside the file of a
generic `Box` that implements `New`, because the template's `new` was not reached through the bare type. It is
now, its parameters solved from `a`, so `Box(a)` is `Box.new(a)!` there as it is for a plain type.

**And two more of group 7's own, because the language dropped the forms (#442).** `E9075` refused a
generic `type X[T] = …` as an alias not yet instantiated. A `type` lowers to its scalar root, which no type
argument reaches, and a parameterized newtype is a generic `struct`; GRAMMAR#type-decl takes no generics, and
the refusal is a rule now, `E2098`. `E9005` refused `#[repr]`, `#[packed]` and `#[align]` as reserved layout
decorators. A `struct` is a C `struct` at natural alignment already and no program names a layout in bytes, so
the three left the reserved set and are unknown names, `E2076`.

**And the last of group 7, because the language answers no to both (#452).** `E9038` refused
`impl Size for list[int]` as an implementation not yet keyed. An implementation is keyed by its type's name,
and a built-in container has none: `list[int]` is a structure over an element. A `struct` holding the list
is the type a program implements, so the refusal is a rule now, `E2099`. `E9047` refused an inherent
`impl int { … }`. An inherent impl belongs with its type, and a built-in's owner is the language, so the
orphan rule has neither owner; a spec's impl on a scalar is built. The rule is `E3171`.

**One retired with its rule rather than to another range.** `E2060` refused a declared type whose
name did not begin with a capital, and that rule was the whole of how the language separated its
two namespaces — a capitalised name was a type, a lower-case one a value. The rule is gone: a name
does not decide what a thing is, and a construction is told from a call by what the program
DECLARED. There is no successor number because there is no successor rule; what refuses a bad type
name now is the prelude rule (`E2061`), which is about the name rather than about its first letter.

| Code    | Now     | Why it left                                                            |
| ------- | ------- | ---------------------------------------------------------------------- |
| `E2009` | `E3095` | a repeated discriminant is a meaning, not a form                       |
| `E2060` | —       | the case rule it enforced is retired; a name decides nothing           |
| `E2037` | `E3096` | an orphan `impl` is coherence, which is a meaning                      |
| `E2038` | `E3097` | what a `derive` can generate is a meaning                              |
| `E2039` | `E3098` | as above                                                               |
| `E2040` | `E3099` | what `#[obj]` may go on is a meaning                                   |
| `E2041` | `E3100` | as above                                                               |
| `E2042` | `E3101` | as above                                                               |
| `E2043` | `E3102` | what a `derive` reads is a meaning                                     |
| `E2050` | `E3103` | whether a name is declared is a meaning                                |
| `E2051` | `E3104` | what kind of thing a name is, is a meaning                             |
| `E2052` | `E3105` | whether a name still has storage is a meaning                          |
| `E2053` | `E3106` | as above, over a branch                                                |
| `E4003` | `E3107` | which element types a channel may carry is a type rule                 |
| `E4044` | `E2065` | `GRAMMAR#map-entry` — a form                                           |
| `E4046` | `E3108` | what a declaration may be marked is a meaning                          |
| `E4047` | `E5014` | an import cycle is the program as a set of files                       |
| `E4048` | `E2066` | where a decorator may go is a form                                     |
| `E4049` | `E2067` | `GRAMMAR#impl-decl` — a form                                           |
| `E4050` | `E2068` | `GRAMMAR#decorator` — a form                                           |
| `E4051` | `E2069` | `GRAMMAR#deco-item` — a form                                           |
| `E4052` | `E2070` | `GRAMMAR#chan-type` — a form                                           |
| `E5003` | `E3109` | a channel's direction is a type rule, not a whole-program one          |
| `E5004` | `E3110` | as above                                                               |
| `E5005` | `E3111` | as above                                                               |
| `E5006` | `E3112` | as above                                                               |
| `E9053` | `E3117` | `if … := …` over a type that carries nothing is a meaning              |
| `E9080` | `E3120` | `?` on a non-carrier is a meaning, not a missing form                  |
| `E9083` | `E3121` | as above, for `!`                                                      |
| `E9084` | `E3122` | as above, for `??`                                                     |
| `E9086` | `E3123` | how many arguments an `Err` method takes is a meaning                  |
| `E9087` | `E3124` | a name the `Error` interface does not declare                          |
| `E9088` | `E3125` | `ok_or`'s arity is a meaning                                           |
| `E9089` | `E3126` | as above                                                               |
| `E9090` | `E3127` | what `ok_or` answers an absence with is a type rule                    |
| `E9091` | `E3128` | `ok`'s arity is a meaning                                              |
| `E9092` | `E3129` | a method neither carrier answers                                       |
| `E9093` | `E3130` | a member an enum type does not have                                    |
| `E9094` | `E3131` | a method the type declares none of                                     |
| `E9095` | `E3132` | a third side on a two-sided `Result[T]`                                |
| `E9096` | `E3133` | what the entry may answer is a meaning                                 |
| `E9101` | `E3135` | a field an `Err` does not carry                                        |
| `E9102` | `E3136` | `..=` with no bound is not a range, and that is a meaning              |
| `E9022` | `E2071` | a range GRAMMAR requires a lower bound for                             |
| `E9030` | `E2072` | a postfix `[ … ]` is always an index; no form reaches this             |
| `E9039` | `E2073` | no `primary` alternative is a statement                                |
| `E9040` | `E2074` | every derived expression has a home or its own code                    |
| `E9082` | `E4077` | reachable only when the two files are literally one module             |
| `E9098` | `E4078` | everything call-shaped left earlier                                    |
| `E9041` | `E2092` | `GRAMMAR#match-arm` ends in an `expr`, and a statement is none         |
| `E9007` | `E2077` | the three item forms all have arms; a statement is none                |
| `E9016` | —       | the tuple pattern is built                                             |
| `E9006` | —       | the associated value is built                                          |
| `E9023` | —       | the list pattern is built                                              |
| `E9026` | —       | the struct pattern is built                                            |
| `E9024` | —       | the or-pattern is built                                                |
| `E9018` | —       | the `as` binding is built                                              |
| `E9002` | —       | a `spec` member with a body is built; it is a provided default         |
| `E9035` | —       | `mut &` is part of a function type, and the type is built              |
| `E9031` | —       | a branch of several statements is a block expression, and it is built  |
| `E9032` | —       | the binding head in an `if` expression is built                        |
| `E9025` | —       | `for mut` is built; what it may walk is E3163 and E3164                |
| `E9110` | —       | the named rest in a list pattern is built                              |
| `E9076` | —       | a variant's payload takes a pattern; it is built                       |
| `E9065` | —       | as above, on the value side: the marker rides in the type              |
| `E9017` | —       | the fixed-size array is built; its length is part of its type          |
| `E9019` | —       | the interpolating command literal is built; it splices into argv       |
| `E9020` | —       | the command literal is built: a child process and three streams        |
| `E9059` | —       | a composite renders structurally; the generator is the compiler's      |
| `E9085` | —       | as above, for an enum: it renders by tag then payload                  |
| `E9012` | —       | the format spec is built, read by the value's own type                 |
| `E9013` | —       | the three conversions are built                                        |
| `E9014` | —       | the self-documenting form is built; its text is the parser's           |
| `E9081` | —       | a public name takes the module tag a private one already had (#92)     |
| `E9011` | —       | `unsafe { … }` as an expression is built                               |
| `E9027` | —       | the standalone `unsafe fn` is built; the marker is on the decl         |
| `E9033` | —       | inline assembly is built; it lowers to C's `__asm__ volatile`          |
| `E9045` | —       | the raw-pointer built-ins are built                                    |
| `E9073` | —       | the `unsafe fn` TYPE is built; the marker is part of the type          |
| `E9109` | —       | the `unsafe fn` method is built; the marker is on the declaration      |
| `E9008` | —       | the struct shape is built in a target too, not only an arm             |
| `E9021` | —       | the destructuring binding is built; a target is not a pattern          |
| `E9072` | —       | the destructuring assignment is built; the value is read once          |
| `E9051` | —       | the associated fn is built; the body decides which it is               |
| `E9074` | —       | an `impl` on a dotted target is built; the name resolves bare          |
| `E3047` | —       | a strong typedef takes its underlying type's prefix operators          |
| `E9060` | —       | the form was built: a method is keyed by its spec and arguments        |
| `E9004` | —       | the form was built: a template, and an application is a type           |
| `E9113` | —       | the form was built: a parameter passes through an application          |
| `E9058` | —       | the form was built: `Ref[T]` is the counted cell, named                |
| `E9104` | —       | the form was built: `atomic` imports and runs                          |
| `E9037` | —       | the form was built: one impl per instantiation of its target           |
| `E9114` | —       | the form was built: the box carries the action beside the value        |
| `E9115` | —       | the form was built: a parameterized spec is a value's type             |
| `E9116` | —       | the form was built: the witness table carries a rendering              |
| `E9044` | —       | the form was built: a method carries its own type parameters           |
| `E9003` | —       | the form was built: a generic enum, one specialization per application |
| `E9048` | —       | the form was built: a spec names a type, and a box dispatches          |
| `E9055` | —       | the form was built: `Eq` derives over a payload enum's tag and payload |
| `E9066` | —       | the form was built: `del ch` drops the binding's reference there       |
| `E9108` | —       | the form was built: `del` frees an owning value at the statement       |
| `E9064` | —       | the form was built: `set[T]`, its constructor and its members          |
| `E9054` | —       | the form was built: `Encode` and `Decode` derive through `codec`       |
| `E9010` | —       | the form was built: a named argument, in a call and a construction     |
| `E9068` | —       | the form was built: `nil` names an optional's absent side              |
| `E9057` | —       | the form was built: an unnamed form compares by its parts              |
| `E9061` | —       | the form was built: `in` over a list asks its elements' `==`           |
| `E9034` | —       | the form was built: a call by a closure's `:=` name fills its default  |
| `E9009` | —       | the form was built: `p?.m(…)` calls `m` only when `p` is present       |
| `E9050` | —       | the form was built: `xs[a..]` ends at the length, `for i in n..` runs  |
| `E9077` | —       | the form was built: a range of float, uint or str is a value           |
| `E4011` | —       | not a rule: a list renders in `str(…)` as it does in `print`           |
| `E9036` | `E4111` | not an unbuilt form: a `spec` member is never `unsafe`                 |
| `E9067` | `E2094` | not an unbuilt form: GRAMMAR derives no call of a type                 |
| `E9079` | —       | the form was built: `#[sealed]`; a construction outside is E3165       |
| `E9063` | `E3166` | not an unbuilt form: the five scalars are fixed widths already         |
| `E9046` | `E3167` | not an unbuilt form: no program names a layout                         |
| `E9029` | —       | the form was built: a function's value parameter, read from `[T; N]`   |
| `E9097` | —       | the form was built: a concurrent `main` takes the args as coroutine 0  |
| `E9106` | —       | the form was built: a module's function is a value, as a local one is  |
| `E9071` | —       | the form was built: a field default reads the earlier fields           |
| `E9123` | —       | the form was built: a generic type's `Box(a)` is `Box.new(a)!`         |
| `E9075` | `E2098` | not an unbuilt form: a `type` takes no generics                        |
| `E9005` | `E2076` | not an unbuilt form: a `struct` is a C `struct` already                |
| `E9038` | `E2099` | not an unbuilt form: a built-in container has no name to key by        |
| `E9047` | `E3171` | not an unbuilt form: an inherent impl belongs with its type            |

**One of them moved nowhere**, and it is the only row whose second column is empty. `E3047`
reported a prefix operator on a `type X = Y` — _operator `not` has no meaning on `Flag`_ — on
the reading that a typedef takes none of its underlying type's operators. 0.2.0 decided the
other way: an identity governs what a value may MEET and an operator governs what may be DONE
with it, so `not f` on a `type Flag = bool` is `E3048`'s question asked of `bool`, and there
is nothing left for a rule of its own to say. Its number is listed here for the reason every
other number is: so that it is never reissued.

Twenty-seven others were measured and are **not** findings, which is what deciding the
question settled: the twenty-two checking rules `emit.zg` reported when that audit ran (it is
_AST -> C, with the minimal typecheck emit needs_, so the file is an implementation fact), the
four visibility rules that are about the program as a set of files, and `E1011` — a source
that is not UTF-8 is a question about TEXT, and the driver reports it only because the driver
is what opens the file. The three numbers are that audit's and are left as it wrote them; the
count of rules `emit.zg` reports has moved since, and no gate holds this sentence to it.
