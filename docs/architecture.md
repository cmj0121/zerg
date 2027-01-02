---
SPDX-License-Identifier: CC-BY-SA-4.0
SPDX-FileCopyrightText: 2026 cmj
---

# From Zerg to a binary

English | [繁體中文](architecture.zh-TW.md)

Zerg has two compilers, and both turn Zerg into C and call `cc`:

- `zerg0` in `src/bootstrap` is the seed, written in Go. It only builds `zerg1`, the first build of `zerg.zg`, and is
  as small as that allows.
- `zerg` in `src/compiler` is written in Zerg, and compiles itself. `zerg.zg` is its main file, and stands here for
  [all of them](#the-files-of-zerg).

```text
zerg.zg --zerg0--> zerg1 --zerg.zg--> zerg --zerg.zg--> zerg
```

`make build` has `zerg0` build `zerg1` from `zerg.zg`, then `zerg1` build `zerg`. `make selfhost` proves that `zerg`
compiles itself: `zerg` rebuilds `zerg.zg` into the same file, byte for byte.

## The stages of zerg0

| Stage | File        | From → to                                              |
| ----- | ----------- | ------------------------------------------------------ |
| Lex   | `lexer.go`  | source → the tokens of [`GRAMMAR`](../GRAMMAR)         |
| Parse | `parser.go` | tokens → a tree; one method for each rule of `GRAMMAR` |
| Emit  | `emit.go`   | the trees of all files → one C file                    |
| Build | `main.go`   | C file and runtime → binary, with `cc -std=c17`        |

`zerg0` reads only what `zerg.zg` uses, and grows when that starts to use a form, a builtin or an escape that differs in
C. These are in `GRAMMAR`, but not in `zerg0`:

- `{}` on one line, `not not a`, `/`, `**`, a `-` with one side and the operators on bits
- a number in hex, a FLOAT, a RUNE and a BYTE
- an `import` with `as` or `pub`, or of a file in another folder, and a name with two `.`
- a [`struct`](language.md#struct) and `object{}`, and an [`enum`](language.md#enum); it reads a `.` after any value, but
  has no type with a field
- a [`match`](language.md#match) on anything but a name, and a case with an `if` or a range
- [`print`](language.md#print) of anything but a `str`, [`assert`](language.md#assert),
  [a range](language.md#ab), [shadowing](language.md#shadowing) and
  [a declaration with a type](language.md#the-type-of-a-variable)
- [`break` and `continue`](language.md#break-and-continue), a [`list`](language.md#list) but for the few forms
  of a `list[byte]` that read a source, [a `&mut` parameter](language.md#a-mut-parameter),
  [`for x in xs`](language.md#for-x-in-xs), and a [list comprehension](language.md#a-list-comprehension)

It reads the rest of [the sugar](language.md#the-sugar), since `zerg.zg` uses it wherever that is easier to read, and
turns each one into what it is the same as:

| Sugar           | Where       | What it becomes                                                        |
| --------------- | ----------- | ---------------------------------------------------------------------- |
| `return x if c` | `parser.go` | an `if` with the `return` in it                                        |
| `match`, `elif` | `parser.go` | one `if` in another                                                    |
| `f"a {x}"`      | `lexer.go`  | the tokens of `("a " + str(x) + "")`, where `x` is a `str` or an `int` |

The three files `lexer.go`, `parser.go` and `emit.go` have at most 920 lines together.

`zerg0` checks nothing, so it builds wrong programs too: every error is for `zerg` to find. It works a type out only
where the C depends on it.

### A mistake in zerg.zg

A mistake gives C that `cc` refuses, or a `zerg1` that may crash, blame a line that is right, or never end. `make build`
stops it after a minute.

When a step of `make build` fails, `scripts/why.sh` builds `zerg1` from the last commit that builds, up to 10 commits
back, and has it read the `src/compiler` of now. Its message comes last, after `zerg1 of <commit>, the last commit that
builds, says:`, and is the one to trust.

The C has a `#line` for each line, so an error of `cc` names the file and the line of `src/compiler` too. `make` sets
`ZERG_DEBUG_CC`, so `zerg1` shows [what `cc` says](#when-the-c-compiler-fails).

## The first zerg

`zerg` can do what its own source needs, and little more. It turns the forms of `GRAMMAR` into C one by one, without a
tree: a token is a position in the source, because `zerg0` cannot read a list of them. It refuses every program that
has [an error](errors.md).

### The files of zerg

A file imports only files above it here, since imports never form a cycle:

| File          | What it holds                                                                   |
| ------------- | ------------------------------------------------------------------------------- |
| `bytes.zg`    | how to find, to replace and to tell the bytes of a `str`                        |
| `scan.zg`     | where each token starts and ends, and why a bad one is bad                      |
| `source.zg`   | the source of one file, its name, and `refuse`                                  |
| `integer.zg`  | integers of any size, as decimal digits                                         |
| `token.zg`    | what each token says, and the refusal of a bad one                              |
| `syntax.zg`   | the `read_` functions, one for each rule of `GRAMMAR`, and where its parts are  |
| `scope.zg`    | the names declared so far, the builtins among them, and what each one means     |
| `package.zg`  | the files of a program, and the imports between them                            |
| `type.zg`     | the types of expressions                                                        |
| `constant.zg` | the values of constants                                                         |
| `check.zg`    | the checks of a file, from its signatures to its statements                     |
| `emit.zg`     | the C of a function, of a struct and of an enum                                 |
| `lint.zg`     | `zerg lint`, which finds every [warning](lint.md) of a program                  |
| `format.zg`   | `zerg fmt`, which writes files in [the style](format.md)                        |
| `desugar.zg`  | `zerg desugar`, which writes files [without sugar](desugar.md)                  |
| `zerg.zg`     | `main`: the command line, the order of the work, and the call of the C compiler |

`explain/` holds the text of each code of [a refusal](errors.md#the-codes) and of [a warning](lint.md#the-codes), which
`zerg explain` prints.

## How zerg finds the first error

`zerg` reads each file three times: a recognizer, one `read_` function for each rule of `GRAMMAR`, then the checks, then
the C generator. A token is lexed when a rule asks for it, so a bad token is refused only when it is reached. The checks
and the C generator find where a statement, a block or an expression ends with the same `read_` functions, so a syntax
error comes only from the recognizer. The C generator refuses nothing.

- Every `src` starts with the path of its module and a `:`, as `a/b:`, or with only the `:` for the main file. So a
  position is enough for a message to name its file.
- A source is read as a `list[byte]`, and becomes a `str` when it is UTF-8. When it is not, each byte that is wrong
  becomes a SUB, the control character 26, so every position stays. What the bytes were comes after the last line end,
  as `:12=255:`, only for the first line that has one: no message is about a later line. So a `src` that ends with a
  line end is UTF-8, and has no note.
- `source.read` turns each `\r\n` into a `\n` before anything else, so a file gives the same `src`, and the same C, with
  either line end.
- A line end inside a `( )` or a `[ ]` ends no statement, and a position does not tell whether it is inside of one. So
  `source.read` turns each such line end into a `\r`, which the lexer skips as a space and which still counts as a line.
  No token has a `\r`, so the first one that the source itself has without a `\n` after it is noted, as `:12=13:`, and
  is refused. When a bracket is never closed, the line ends after it stay, and `:open=12:` notes it: the parser stops
  at the first one.
- `load` gives every file once, as one `str`, each after its size and after the files it imports. `loading` holds the
  files that wait for `src`, which is how a cycle is found.
- `number`, `signed` and `whole` are the types of an expression without a type, and tell what it can become: any type of
  a number, only an `int` or a `float`, or only an integer. `settle` gives it the type of what is beside it, or `int`,
  and checks each number. `list[number]` is a list of them, and `list[]` one without an item, which `settle` gives a
  type too. The C generator leaves a gap where the C depends on the type, and `typed` fills it.
- `expr_type` works a type out from the source and keeps nothing. The C generator does not ask it: each step it writes
  carries its type, so no expression is typed twice.
- A token is lexed again each time it is read, so the lexer and the `read_` functions look at its first byte first. An
  expression that is one value without an operator goes past every level of operators, which would each read it again.
- Integers are worked out as decimal digits, since `zerg.zg` has only `int`, which cannot hold every `uint`.

### The names declared so far

They are one `str`, each between two `:`, with its type after a `=`:

| Entry                           | What it is                                                                     |
| ------------------------------- | ------------------------------------------------------------------------------ |
| `f:=int(str,)`                  | `fn f(a: str) -> int`                                                          |
| `g:=(str mut,)`                 | `fn g(a: &mut str)`                                                            |
| `a:=str`, `a:=str mut`          | a variable, and one that may change, as a `&mut` parameter does                |
| `return:=int`                   | among the variables, the result of the function they are in                    |
| `for:=57 <C>`                   | among the variables, the loop at 57, and the C that releases what is around it |
| `import b:=a/b`                 | the module `b` of this file                                                    |
| `a/b.f:=int(str,)`              | a `pub` function of `a/b.zg`                                                   |
| `module a.b:=a/b`               | the module `b` that `a/mod.zg` makes public                                    |
| `@io.f:=int(str,)`              | a function of the standard library, so `io` and `pkg:io` never meet            |
| `at C:=12`                      | a constant of this file, whose name is at 12                                   |
| `const C:=int 9`                | its value, which `work_out` adds; `const a/b.C:=int 9` is one of `a/b.zg`      |
| `private a/b.g`                 | what is not `pub`; also `private module a.c` and `private const a/b.D`         |
| `struct a/b.P:=size int 4 pub,` | the fields of a `struct`, each with its type, its line, and `pub` or not       |
| `enum a/b.S:=Empty,Rect,`       | the variants of an `enum`                                                      |
| `a/b.S.Rect:=a/b.S(int,int,)5`  | a variant, as a function that gives its `enum`                                 |
| `type a/b.P:=3`                 | the line of a `struct` or an `enum`                                            |
| `boxed a/b.S:=`                 | an `enum` that contains itself, and not only through a list                    |

- A type is `int` and the like, `object`, or a `struct` or an `enum`: the path of its module, a `.` and its name, as
  `a/b.P`, or `.P` in the main file. So two of one name in two files are two types, and none is mistaken for another
  type. A message shows a type of its own file without the path.
- Every file knows each `struct` and `enum` of the files before it, also one that is not `pub`: a function may give a
  value of it.
- No name of Zerg has a `:`, a `=`, a space, a `/`, a `.` or an `@` in it, and none is a keyword, so no entry is read as
  another one.
- The newest variable comes first, so it is the one that is found. A block gets the variables around it as a value, so
  its own end with it.
- A name is looked up among the variables first, and the functions are not read when it is one: no variable has the
  name of a function, a constant, a struct, an enum or a module. A call that is right finds the entry of its function
  once, and reads its parameters and its result from there; so does the C generator.
- Each name but a builtin also has the line that declares it, for the `why` of a refusal, such as the 3 in
  `a:=int mut @57 3`. A variable has the place of its name before it, here 57: the line of the next one is counted from
  there, and that of a definition from the one before it, so no line is counted from the start of the file.
- A value of a constant is an integer in decimal, a `float` as the source has it, `true` or `false`, or the text of a
  `str` in C, where a `:` is always an escape.

## The C that both write

The C of `zerg`, and of `zerg0` for `zerg.zg`, keeps the [C contract](c-contract.md).

- In the C of `zerg`, each file of a program is [a C file of its own](#one-object-file-for-each-file). `zerg0` writes
  the whole program as one. Each C file includes `zerg.h`.
- The contract tells [each name](c-contract.md#the-names). That of a function depends only on its module: `f` of `a/b`
  is `m1a1b_f`, of `a/mod.zg` `m1a_f`, and of `io` `std2io_f`, or `m2io_f` in the C of `zerg0`. A part never
  starts with a digit, so two functions never get one name.
- A variable that shadows another is `v57_v`, after the offset of its name: both may be alive in one block of C.
- A [`&mut` parameter](language.md#a-mut-parameter) is a pointer to the variable of the caller, `*v_a`, and each use of
  it is `(*v_a)`. The call takes the address after the steps of every argument: that of a field or an item is found as
  for an assignment, in a list with only one owner. The function does not release it, since the caller owns the value;
  an assignment releases the old value, as that of a variable does.
- A constant has no name in C: each use of it is a step with its value.
- Each step of an expression goes to a C variable of its own, with its type, since C leaves the order of arguments open.
  In `zerg` it is named after the offset of its token, so no counter is needed.
- `and` and `or` become an `if`, so the right side runs only when it is needed.
- A `struct` is a C struct that a variable holds whole, so C copies it. Four functions belong to each: `keep_` adds an
  owner to every `str` in it, `drop_` takes one away, `text_` gives its `str(x)`, and `same_` tells whether two are
  equal. As `zg_same` does, `same_` takes over both, so it compares every field, also after one that differs. What
  [a list of them](#the-items-of-a-list) needs calls these.
- An `enum` is a C struct with the same four functions. `v_case` is the place of its variant, and `v_held` a union
  with one struct for each variant that holds something. What a case takes out is a variable with an owner of its own.
- An `enum` that [contains itself](language.md#a-type-that-contains-itself) cannot be held whole. Its `type_` is a
  pointer to a `box_`, which starts with a `zg_box` and has a count of its owners, as a `str` has. Its content never
  changes, so `keep_` only adds an owner. Every cycle of types goes through such an `enum` or through a list, which is a
  pointer already, so a `struct` and any other `enum` are held whole.
- An `elif` becomes an `else` block with an `if` in it, as the nested form does: the steps of its condition come before
  that `if`, so they run only when the conditions before it are false. An `else if` of C has no place for them.
- A `match` becomes a `for (;;)` that runs once, and each case in it an `if` that ends with a `break`. So more cases do
  not make the C deeper. The value is a step before the loop, and its `str` is released before the statements of a case.
- A `break` and a `continue` become a `goto`, since a `break` of C would only leave the `for (;;)` of a `match`. They
  release the variables inside the loop first. A label that nothing goes to is not written.
- A `for x in xs` keeps the list as a step before the loop, and takes the item at each place in turn. The step is an
  owner of the list, so a change of `xs` in the loop makes [a list of its own](#the-owners-of-a-value) first,
  and without a change nothing is copied. The list is released after the loop, and before a `return` inside it.
- A `for c in s` keeps the `str` as a step the same way. `zg_next_rune` reads the character at a byte offset and moves
  the offset after it, so the loop takes a time in proportion to the length of `s`.
- A `for i in a..b` keeps both bounds as steps before the loop, and counts in a variable of C that no name of the
  program is. With `..=`, a second one tells whether a turn is left, so nothing is counted beyond the largest value.
- A list comprehension is the same loop as a step of an expression. It appends to a new list, whose step comes before
  the loop. The checks read the list after `in` before the item, which needs the type of the name.
- Each item of a list is a step, and the list one more, which takes all of them over. A change of an item asks
  `zg_change` for its place, once for each index on the way, and stores the new value there. `append`, `insert`, `pop`
  and `remove` are a call of the runtime with the place of the list and that of the item.
- The `str(x)` of a `list[byte]` is `zg_bytes_to_str`. The text of any other list is [`text_list_`](#the-items-of-a-list)
  of its item type, and so is that of a `list[byte]` inside of another value.
- A `_ := v` is the step of `v`, which is released right after it. `_` takes a value and never gives one: it is a keyword,
  so [it declares nothing](language.md#a-value-that-is-not-needed), and is never among the names declared so far.
- A `print` is a call of `zg_print` with the step of `str(x)`.
- An `assert` calls `zg_fail_assert` when its condition is false, with a message that `zerg` writes as a literal. Of
  a comparison, each side is a step with one more owner, so its text can join the message; the steps are released when
  the condition holds.
- The C `main` calls `zg_start`, the `main` of the program, and `zg_end`.

## The runtime

`src/runtime` holds `str`, `list`, the checked integer types, `float`, their conversions and the builtins. It is
compiled into every binary.

- A `str` is UTF-8. Only bytes from outside of the program, a `slice` and a `list[byte]` need a check, and a `slice`
  only looks at its two ends: whatever else makes a `str` makes it from others.
- A list is the same C type for every `T`. It points to a `zg_items`, which tells the size of an item, and how to keep
  and release one. The runtime has none of these itself: [the C of a program does](#the-items-of-a-list).
- The runtime finds the digits of a `float` with integers alone, and never calls `pow`, so they are the same on every
  system.

### The owners of a value

The language says [when a value is copied and released](language.md#a-copy-of-a-value). To copy less, the copies share
what they hold, and count its owners:

- A `str` has a count of its owners, and a literal is never released. One rule covers ownership: each step that gives a
  `str` owns it, and the step that uses it takes it over. A variable releases its `str` when it gets another value, when
  its block ends, and before a `return`, a `break` or a `continue` that leaves the block. In a `struct` or an `enum`,
  every `str` and every list follows the same rule.
- `len(s)` and `byte_at(s, i)` only read, so `zerg` adds no owner to a `str` that is a variable or a field of one: it
  calls `zg_len` and `zg_byte_at`, which take nothing over. When the other argument gives `s`, or a `struct` that holds
  it, to a `&mut` parameter, as in `byte_at(s, f(s))`, the rule above holds, since the `str` from before the change is
  the one to read. Every other `str`, such as an item of a list or a result, follows the rule too.
- A list has a count of its owners too, and follows the same rule, so a copy is one more owner. A change makes a list
  of its own first when there is another owner, so no copy shows it. The room of a list doubles when it is full.
- A `box_` of an `enum` that contains itself has one as well. Its content never changes, so it is never copied.
- A runtime exception calls `exit`, so no owner is taken away, and the system takes back the memory.
- A list and a `box_` start with a `zg_box`. Its last owner puts it on a list of those that wait, and `zg_drop_box`
  empties [them one after another](#the-release-of-a-box). One inside another waits there too, so a deep value does not
  make the calls deeper.

### The runtime in Zerg

`zerg.c` is C. Every operator on numbers and every conversion between them is Zerg, and so is how a `str` is made,
kept, released, joined, cut and searched, and how an `enum` that contains itself is made, kept and released. Every
program is built with these files, as with more files after its own:

| File          | What it does                        | Its functions                             | Compiled by        |
| ------------- | ----------------------------------- | ----------------------------------------- | ------------------ |
| `int.zg`      | `+`, `-`, `*`, `//`, `%` and `**`   | `zg_add` to `zg_mod`, `zg_pow`, `zg_neg`  | `zerg0` and `zerg` |
| `bits.zg`     | `&`, `\|`, `^`, `~`, `<<` and `>>`  | `zg_and` to `zg_shr`                      | `zerg`             |
| `unsigned.zg` | these for `uint`, `byte` and `rune` | `zg_add_unsigned` to `zg_shr_unsigned`    | `zerg`             |
| `float.zg`    | the operators of a `float`          | `zg_add_float` to `zg_neg_float`          | `zerg`             |
| `str.zg`      | a `str`, from its memory to its end | `zg_new_str` to `zg_find`, `f_slice`      | `zerg0` and `zerg` |
| `box.zg`      | a `zg_box`, and all that wait       | `zg_box_of`, `zg_keep_box`, `zg_drop_box` | `zerg0` and `zerg` |

- A function whose name starts with `zg_`, or with `f_` for a builtin, has that name in C, and `zerg.h` declares it.
  These files see nothing of the program, and no program can import them.
- An operator in them would call the function that it is in, so it calls a primitive instead. The primitives are in
  `RUNTIME` of `scope.zg`, so [only the library](#the-library) and the runtime can call them:

| Primitive                                             | What it does                       | In the C of `zerg`     |
| ----------------------------------------------------- | ---------------------------------- | ---------------------- |
| `zg_unchecked_add`, `_sub`, `_mul`, `_div` and `_mod` | `+`, `-`, `*`, `/` and `%` of C    | that operator          |
| `zg_unchecked_and`, `_or`, `_xor`, `_shl` and `_shr`  | `&`, `\|`, `^`, `<<` and `>>` of C | that operator          |
| `zg_unchecked_add_uint` to `zg_unchecked_shr_uint`    | the same of a `uint`               | that operator          |
| `zg_unchecked_add_float`, `_sub`, `_mul` and `_div`   | `+`, `-`, `*` and `/` of a `float` | that operator          |
| `zg_unchecked_neg_float(x)`                           | `-x`                               | `-`                    |
| `zg_unchecked_int_to_float` to `_float_to_int`        | [converts a number](#a-float)      | a cast                 |
| `zg_raise(why, values, at)`                           | [raises](#the-place-of-an-error)   | a function of `zerg.c` |
| `zg_raise_error(why)`                                 | raises without a place             | a function of `zerg.c` |
| `zg_offset(a, n)`                                     | the address `n` bytes after `a`    | `+`                    |
| `zg_load_int`, `_address` and `_byte`, of `(a)`       | the value at the address `a`       | `*`                    |
| `zg_store_int`, `_address` and `_byte`, of `(a, v)`   | makes `v` the value there          | `*` and `=`            |
| `zg_same_bytes(a, b, n)`                              | whether `n` bytes at both are same | `memcmp` in `zerg.c`   |
| `zg_find_byte(a, c, from, to)`                        | where `c` is after `a`, or -1      | `memchr` in `zerg.c`   |
| `zg_copy_bytes(to, from, n)`                          | copies `n` bytes                   | `memcpy` in `zerg.c`   |
| `zg_allocate(n)`                                      | the address of `n` new bytes       | `malloc` in `zerg.c`   |
| `zg_free(a)`                                          | gives the bytes at `a` back        | `free` in `zerg.c`     |
| `zg_state()`                                          | where the state of the runtime is  | `&zg_globals`          |
| `zg_empty_box(a)`                                     | releases what the box at `a` holds | a function of `zerg.c` |

- C leaves an operator undefined where the result is no `int`, so these files check that first. The result for two
  `uint`s drops what is above 64 bits instead. The count of a shift is an `int`, also for a `uint`.
- `unsigned.zg` computes a `byte` and a `rune` as a `uint`. Its functions take the largest value of the type first,
  which also tells the type for the message. It also has the conversions between the integer types.
- `zerg` does not ask `cc` to optimize, so in the C that it writes for these files, what a primitive, a comparison, `and`,
  `or` or `not` makes of constants and of variables without an owner is one expression, and not
  [a step for each](#the-c-that-both-write). A call of a `zg_` function with such values is a part of one too. So an
  operator is as fast as one written in C. No expression in these files may change a variable or memory that it also
  reads.
- `zerg0` puts `src/bootstrap/primitive.h` into its C, where each primitive of `int.zg`, `str.zg` and `box.zg` that is
  an expression in the C of `zerg` is a function. `make primitives` proves that both compilers give them one meaning.
- `src/compiler` has no operator on bits, and no arithmetic of a `uint` or a `float`, so `zerg0` needs neither
  `bits.zg`, `unsigned.zg` nor `float.zg`, nor their primitives.
- `zerg.c` calls `str.zg` and `box.zg`, so it links only together with the C of these files. `zerg` puts that after
  the C of each program. C that a program gives to the builtin `cc` has to hold it too.

### A float

`float.zg` has the operators of a `float`, and the conversions of an integer to one:

```zerg
product := zg_unchecked_mul_float(a, b)
return zg_unchecked_add_float(product, c)
```

- **One operation, one rounding.** Some compilers join a `*` and a `+` of one expression of C into one operation, which
  rounds once and gives another result. So in the C of `zerg`, what an operator of a `float` gives to another one always
  goes through a variable of C, also when a file of the runtime writes the two in one line. A comparison rounds nothing,
  so it may stay in the expression.
- The primitives that convert are `zg_unchecked_int_to_float`, `_uint_to_float`, `_int_to_uint`, `_uint_to_int` and
  `_float_to_int`. The first two give the nearest `float`.
- C leaves `_float_to_int` undefined for a value that is no `int`, so the code checks that first. A value from
  `-2 ** 63` up to, but not including, `2 ** 63` is one. Both limits are a `float`, so the check is exact.
- Every comparison with a NaN is `false`, except `!=`. So `x < LEAST or x >= LIMIT` does not find one, and the code asks
  for `x != x` too.

### The memory of the runtime

The runtime in Zerg reads and writes memory through the type `address`, and there is no other way:

```zerg
length := zg_load_int(zg_offset(s, LENGTH))
```

- An `address` is a `void *` in C. It has no owner, so nothing keeps or releases what is there: `str.zg` calls
  its `zg_keep` and `zg_drop` itself. Only [the library](#the-library) and the runtime have the type. It has no
  `str(a)` and no list.
- A parameter that is a `str` would be released by the compiler, so a function that makes up a `str` takes its address.
  `zerg.h` declares the parameter as a `void *`, and a call passes the `zg_str *` as it is.
- An `int` in memory has 8 bytes. `zg_load_byte` gives an `int` from 0 to 255, and `zg_store_byte` takes one.
- An address in memory is a `const char *` in C, as `data` of a `zg_str` is, since C reads a value only as the type it
  was written as.
- `zg_allocate` raises `out of memory` itself, so what it gives is always an address. Its message is a literal, so it
  takes no memory.
- `zg_find` searches a `str` for `strings.find`. `zg_find_byte` gives the next place where the part may start, and
  `zg_same_bytes` compares the bytes there. Both are fast only for many bytes, so `zg_find` first looks itself at the
  next byte, and at the one where the part would end.
- `zg_find_byte` looks from the offset `from` up to, but not including, `to`. It gives an offset too, so no address
  stands for a byte that is not there.
- `zg_drop` frees a `str` with its last owner. `zg_new_str` adds 1 to the number of values that are not released,
  and `zg_drop` takes 1 away when it frees one. A program that is built with `-DZG_COUNT`, as in the tests, exits 4 at
  its end unless none is left.
- Nothing checks an address, so the code checks the index first. `zerg.c` proves the places of the parts of a `zg_str`,
  a `zg_text` and a `zg_box` that these files use, as it is compiled.

### The state of the runtime

Zerg has no global variable that can change, so what the runtime has to remember between two calls is in memory too:

```zerg
released := zg_load_int(zg_offset(zg_state(), LIVE)) == 0
```

- `zg_state()` is the address of `zg_globals`, the only `zg_states` of a program. That `struct` of `zerg.h` has a part
  for each thing to remember: `live` is the number of values that are not released, and `waiting` and `waits` are for
  [the release of a box](#the-release-of-a-box).
- A new part goes to the end of `zg_states`. The code finds it with a constant and `zg_offset`, as it finds a part of a
  `zg_str`, and `zerg.c` proves its place.

### The release of a box

`box.zg` counts the owners of a `zg_box`, and releases it with the last one, without a deeper call for a deeper value:

```zerg
for zg_load_int(zg_offset(zg_state(), WAITS)) > 0 {
    first := zg_load_address(zg_offset(zg_state(), WAITING))
    zg_store_address(zg_offset(zg_state(), WAITING), zg_load_address(zg_offset(first, NEXT)))
    zg_empty_box(first)
    zg_free(first)
    # then it takes 1 from live and from waits
}
```

- `waiting` of the state is the first box that waits for its release, `next` of a `zg_box` is the one after it, and
  `waits` is how many there are. A box without an owner goes to the front.
- `zg_empty_box(a)` calls the `empty` of the box: `empty_` of its `enum`, or what releases the items of a list. This
  drops the boxes in it. They only wait then, and the loop above, which runs already, comes to them.
- A box counts in `waits` until it is empty and its memory is free. So a `zg_drop_box` that finds `waits` above 0 knows
  that the loop runs, and only the one that finds 0 starts it.
- `zg_box_of(from, size)` copies a whole `box_`, whose `zg_box` the generated C has filled in: one owner, none after it,
  and its `empty_`. C cannot turn a function into an `address`, so none goes through Zerg.

### The items of a list

The runtime moves the bytes of an item and never knows its type. `zerg` writes what depends on the type, for a builtin
type as for a `struct`:

| In the C        | What it is                                                                                 |
| --------------- | ------------------------------------------------------------------------------------------ |
| `items_<t>`     | the `zg_items` of a list: the size of an item, and its `item_keep_<t>` and `item_drop_<t>` |
| `same_list_<t>` | the `==` of two lists, up to the first item that differs                                   |
| `text_list_<t>` | the text of a list                                                                         |

- `<t>` is the type of the items: `int`, `f_Point`, or `list_int` for a `list[list[int]]`. All lists are kept and released
  in one way, so a list of lists has `items_list`. A builtin type without owners has neither `item_keep_` nor
  `item_drop_`.
- Each C file has only those that its functions use, as `static`, so a list that is never compared brings no `==`. In the
  one file of `zerg build -c`, each comes once.
- The C generator writes a tab before each of these names. No other tab is in the C of a function, since a literal has it
  as `\t`. So `list_names` finds the names that a file uses, and then those that their own C uses.
- `text_list_<t>` adds each text to a `zg_text` with `zg_add_text` of `str.zg`, which doubles the room when it is full.
  So the time grows only with the length, and `zg_end_text` makes the `str`.
- `zg_read_bytes` makes a `list[byte]` in the runtime, so both compilers give it `&items_byte` first. This is the only
  `items_` of `zerg0`, which has it in `primitive.h`.

### The place of an error

An operation that raises [shows where](language.md#a-runtime-exception). It gets the place as its last argument, `at`,
and there is no other way to pass one:

```c
int64_t t12 = zg_add(t8, t14, "main.zg:4:9\000a + b");
```

- `at` is one literal of C: the place, a zero byte, and the code there. `zerg` writes it, so an operation that goes well
  only passes a pointer, and the message is made when it raises.
- In C it is a `const char *at`, which `raise_at` of `zerg.c` takes. In Zerg it is an `at: place`, which `zg_raise`
  takes. Only [the library](#the-library) and the runtime have the type `place`, and can only pass one on.
- What never raises takes none: `&`, `|`, `^`, `~`, `/`, and `+`, `-`, `*` and `**` of a `float`.
- `why` is the reason, and `values` the values at that time, or an empty `str` when there is none to show.
- `place_text` of `emit.zg` makes the literal. It counts the line from the last statement, and cuts long code, so a
  long chain of operators does not make the C grow with its square.
- A place is a part of the C, so a line more in a file compiles the operators after it again.
- `zerg0` writes only the line and the operator, as `"zerg.zg:4\000+"`, since only `zerg1` shows it.

## The library

`src/std` holds [the standard library](language.md#the-standard-library), which is compiled into the program as any other
module.

- Its files may call functions of the runtime that no other file can, under their names in C. In a program,
  `zg_read_file` is not declared. `scope.zg` has those that the runtime in Zerg calls too in `RUNTIME`, and the others,
  such as `zg_read_file`, in `LIBRARY`. So a file of the runtime can define one of `LIBRARY`, as `str.zg` does `zg_find`.
- A new function of this kind goes into `zerg.c` or a file of the runtime in Zerg, into `zerg.h`, `LIBRARY` or
  `RUNTIME`, and the names that `scripts/contract` knows. It also goes into the builtins of `zerg0` when `int.zg`,
  `str.zg` or `box.zg` calls it, or a module that `zerg.zg` imports, such as `io`.
- `src/compiler` searches a `str` only with `strings.find`, through `bytes.after_part`, `bytes.replace` and
  `bytes.up_to`. The names are one `str`, so this search and the lexer are most of the time that `zerg` takes.
- A new type goes into `TYPES` in `scope.zg`; `make print` fails for one that it has no value of.

## The call to the C compiler

Both call `cc`, found in `PATH`. The command line is `zerg [build] <file.zg> -o <out>`, and `zerg0 -v` logs each step.
`--no-cache` in front of the file, also after `run` and `test`, builds without [the cache](#the-cache).
`zerg build --lint <file.zg> -o <out>` builds only a program [without a warning](lint.md#zerg-build---lint).
`zerg build -c <file.zg> -o <out.c>` calls none: it writes [the whole program as one C file](#zerg-build--c).
`zerg run <file.zg> [<argument>...]` builds a program for one run, and [runs it](#zerg-run).
`zerg test [<file.zg>]` builds and runs [the tests](#zerg-test).
`zerg explain <code>` calls none: it prints the [explanation](errors.md#the-codes) of a code, from `../lib/zerg/explain`,
then `../src/compiler/explain`.
`zerg lint <file.zg>` builds nothing: it shows every [warning](lint.md) about the program.
`zerg fmt [--check] <file.zg>...` builds nothing: it [formats](format.md) the files, or with `--check` lists those
it would change.
`zerg desugar <file.zg>...` builds nothing: it rewrites the files [without sugar](desugar.md).

| What                 | `zerg` looks in                      | `zerg0` looks in                       |
| -------------------- | ------------------------------------ | -------------------------------------- |
| the runtime          | `../lib/zerg`, then `../src/runtime` | `src/runtime`, from the current folder |
| the standard library | `../lib/zerg/std`, then `../src/std` | `src/std`, from the current folder     |

`zerg` looks from its own folder, after links, so it runs from any folder. It holds no path, so every build of it is the
same, and it never looks in the current folder, where anyone may have put a runtime. POSIX cannot tell which program
runs, so the builtin `program_folder` follows the name `zerg` was started by, and looks a name without a `/` up in
`PATH`.

`zerg` calls no `cc` without a runtime. Without a library, it refuses only a program that imports from it, with
`no standard library: ...`. `make install PREFIX=<folder>` installs `zerg` and both in another place than `~/.local`.

`zerg` builds the program in a folder beside `out`, and moves it to `out` only when `cc` succeeds, so a build
that fails leaves `out` as it was. It replaces an `out` only when it is a program already, and never a file that
appears at `out`, or takes the place of the program there, while `cc` runs. It refuses a path with a zero byte in it.

| Exit code of `zerg` | Meaning                                                                |
| ------------------- | ---------------------------------------------------------------------- |
| 1                   | the program or command line is refused, or no `cc`, runtime or library |
| 2                   | a runtime exception, such as a file that cannot be read or written     |
| 3                   | an internal error: `cc` failed on the C that `zerg` wrote              |

`zerg0` has `cc` write to `out`, whatever is there: only `make build` calls it.

A build that fails never leaves an executable.

### One object file for each file

`zerg main.zg -o main` compiles each `.zg` of the program, also one of the standard library, to an object file of its
own, and those of [the runtime](#the-runtime-in-zerg) after them. Then it links them with `zerg.c`.

- The C of a file starts with what the files before it give it: their types, and the signatures of their `pub`
  functions. So a change inside of a function changes the C of its own file alone.
- The types that are not `pub` are there too, since a function may give a value of one. A constant is a value where it
  is used, so it has no signature.
- The C of [a file of tests](#zerg-test) also has the signatures of its module that are not `pub`.
- The C `main` is in the last file of the program, which is the main file, or the file of tests.
- The builtins `cc` and `run_c` take the C files as one `str`, with a zero byte between two. `cc` runs once for each,
  and once more to link. The first one that fails is the last one that runs.
- The object files are in a folder beside `out`, which goes when the build ends.

### The cache

`zerg` keeps the object file of each `.zg`, so the next build runs `cc` only for the files whose C changed, and to link.
It still reads and checks every file, so an error is never in the cache. `zerg run` and `zerg test` use it too.

The files are in `~/.cache/zerg/<folder>-<hash of its path>/`, for the folder of the main file, or for the current one of
`zerg test`. Each entry is two files:

| File       | What it holds                                                                |
| ---------- | ---------------------------------------------------------------------------- |
| `<hash>.c` | a line with the hash of the setup and that of the `.o`, and then the whole C |
| `<hash>.o` | the object file                                                              |

- An entry fits only when the C is the same, byte for byte. The C of a file holds its own code and the signatures of the
  files before it, so a new signature of a `pub` function compiles these files again. A change of
  `int.zg`, `bits.zg`, `unsigned.zg`, `float.zg`, `str.zg` or `box.zg` compiles only that.
- The setup is `zerg` itself, `zerg.h`, the flags, the path, size, time and `--version` of `cc`, and the variables of
  the environment that change what `cc` writes, such as `CPATH`.
- An entry that is damaged does not fit, and `cc` writes it again. A file is written under another name first, and
  a build copies what it uses, so two builds at once never meet.
- A cache that cannot be read or written changes nothing: `cc` runs, and `zerg` says nothing.
- All the files below `~/.cache/zerg` hold at most 256 MiB. Before a new file goes over that, the ones that no build used
  for the longest time go, until a quarter is free. Builds that run at once may go over it until the last one ends.
- `--no-cache` neither reads nor writes it, and so does a `ZERG_DEBUG_CC` that is not empty, which would miss what `cc`
  says. `make` sets that, so no check of the repository touches the cache of the user.

The builtins `cc` and `run_c` do it, for a `code` that starts with a zero byte, the folder of the program and one more
zero byte. Any other `code` never uses the cache, so a program that calls `cc` has none.

### zerg build -c

`zerg build -c main.zg -o main.c` writes one C file that needs nothing else of Zerg. On any machine with a C compiler,
`cc -std=c17 main.c -o main` then builds the program that `zerg main.zg -o main` builds.

- The file holds `zerg.c`, with `zerg.h` in the place of its `#include`, and then the C of the program. The runtime
  comes first, since it tells the headers of the system which names it asks for.
- The files of the program follow one after another, each after the files that it imports. Those of the runtime
  come last.
- It keeps the [C contract](c-contract.md).
- `zerg` runs no `cc`, so it needs none.
- `out` ends with `.c`, so it is never a source of Zerg. A `.c` that is there already is replaced.
- A refusal has the message and the exit code of `zerg build`. It writes nothing, and leaves `out` as it was.

### zerg run

`zerg run main.zg a b` builds `main.zg` and runs it with the arguments `a` and `b`. It does what `zerg main.zg -o main`
and then `./main a b` do, without a `main` to look after:

- All that follows the file is for the program, byte for byte, also `-o` or an empty argument. `zerg` never reads it.
  So `--no-cache` is an option of `zerg` only in front of the file.
- The program runs in the current folder, with the stdin, stdout and stderr of `zerg`.
- `zerg` exits with the exit code of the program, or with 128 and the number of the signal that ended it, as a shell
  does.
- When the build fails, nothing runs. The message and the exit code are those of `zerg build`.

The builtin `run_c` does it. It has `cc` write the program to a new folder in `TMPDIR`, or in `/tmp` without one, and
removes both when the program ends. That folder is the `program_folder()` of the program, and stays when the program
leaves a file of its own in it.

A Ctrl-C goes to the program too, which decides what it does. `zerg` waits for `cc` or the program to end, and then
removes what it made. It passes a `SIGTERM` and a `SIGHUP` on to the program. Only a `SIGKILL` of `zerg` leaves the
folder behind.

### zerg test

| Command            | The [tests](language.md#the-tests-of-a-module) that it runs                  |
| ------------------ | ---------------------------------------------------------------------------- |
| `zerg test`        | those of each `_test.zg` in the current folder, and in every folder below it |
| `zerg test a/b.zg` | those of `a/b_test.zg`                                                       |

- The files run in the order of the bytes of their paths, and the tests of a file in the order of the source, so it is
  the same on every system. What starts with a `.` is left out, and no symbolic link is followed.
- `pkg:` starts at the current folder. No `main` runs, and an import runs no test.
- A test that fails shows all that it printed, and the signal that ended it. What a test that passes prints is not shown.
- A file that does not build counts as one that failed, with `FAIL`, its path and why. The other files still run.
- `zerg` exits with 0 when all passed, and with 1 when one failed or when there is none.

`zerg` ends when it refuses a program, so each file needs a process: the builtin `test_file` finds the files, and goes on
in a new process for each. That one builds a program of the module, the file and all that they import, and runs it with
`run_c`, as `zerg run` does. The C `main` of that program calls `zg_test` for each test, which runs it in one more
process, prints the line of its result, and leaves a byte for `zerg` to count. What a test prints waits in a file without
a name, so nothing is left behind, also after a Ctrl-C.

The `src` of a test file starts with its module and a `!`, as `a/b!:`. `check` gives it the names of `a/b.zg` first, each
with a line such as `3 of a/b.zg`. A file that no import can name, as `my-app/main.zg`, is no module of the package: its
`src` starts with a `?` and its path, as `?my-app/main:`, and its names in C are those of a main file.

### When the C compiler fails

`zerg` refuses a wrong program before it calls `cc`, so C that `cc` refuses is a bug of `zerg`. It says
`internal error: the C compiler failed on generated code`, asks for a bug report, and exits 3.

What `cc` says is about C that the user never wrote, so `zerg` hides all of it. `ZERG_DEBUG_CC=1 zerg main.zg -o main`
shows it; any value but an empty one does, and `make` sets it. The builtin `cc` reads it, so it works in every program
that calls `cc`, also below a script.

| What happens                                                     | Exit code of `zerg` |
| ---------------------------------------------------------------- | ------------------- |
| `cc` exits with an error, from the compiler or the linker        | 3                   |
| a signal ends `cc`                                               | 3                   |
| `cc` is not in `PATH`, or exits 127, as a shell without it does  | 1                   |
| `out` cannot be written, which `zerg` finds before or after `cc` | 2                   |

`cc` gives the same exit code when it refuses the C, when the disk is full and when its own installation is broken. So
`zerg` calls each of them an internal error; `ZERG_DEBUG_CC` tells them apart. `make failures` checks this table with a
`cc` that stands in for the real one.
