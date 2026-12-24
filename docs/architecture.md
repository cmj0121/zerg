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

`zerg0` reads only the forms that `zerg.zg` uses: `{}` on one line, `not not a`, `/`, `**`, a `-` with one side, the
operators on bits, a number in hex, a FLOAT, a RUNE, a BYTE, an `import` with `as` or `pub` or of a file in
another folder, a name with two `.`, [`print`](#print) and [sugar](#the-sugar) are in `GRAMMAR`, but not in `zerg0`.
Neither is [shadowing](#shadowing). When `zerg.zg` starts to use a form, a builtin or an escape that differs in C, `zerg0`
grows by it.

`zerg0` checks nothing, so it builds wrong programs too: every error is for `zerg` to find. It works a type out only
where the C depends on it, for the type of a C variable and for what a `str` does.

### A mistake in zerg.zg

A mistake gives C that `cc` refuses, or a `zerg1` with the mistake in it. That `zerg1` may say what is wrong, but it may
also crash, blame a line that is right, or never end, so `make build` stops it after a minute.

So when a step of `make build` fails, `scripts/why.sh` builds `zerg1` again, from the last commit that builds, and has
it read the `src/compiler` of now. Its message names the file with the mistake. It comes last, after the words `zerg1 of
<commit>, the last commit that builds, says:`, and is the one to trust. A mistake that is already committed is found the
same way, up to 10 commits back. `scripts/why.sh` stops each `zerg1` after 10 seconds, so one that never ends does not
hold `make build`.

The C has a `#line` for each line, so an error of `cc` names the file and the line of `src/compiler` too. `make` sets
`ZERG_DEBUG_CC`, so `zerg1` shows [what `cc` says](#when-the-c-compiler-fails).

## The first zerg

`zerg` is a dummy: it can do what its own source needs, and little more, such as the arithmetic of the integer types and
of `float`, and `import`.

- It turns the forms of `GRAMMAR` into C one by one, without a tree. A token is a position in the source, because
  there is no list yet.
- It refuses every program that has an error: see the contract below.
- Its C is C17 without extensions, as the [C contract](c-contract.md) says.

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
| `emit.zg`     | the C of a function                                                             |
| `zerg.zg`     | `main`: the command line, the order of the work, and the call of the C compiler |

## The contract of every refusal

`zerg` refuses a program at its first error, as `file:line:col: message`. Line and column count from 1, in bytes, and
only `\n` starts a line. Which error is the first follows from this order:

1. The lexer reads the source up to its first bad token, and stops there. A bad token is reported only when the parser
   reaches it, so an error of the parser before it wins.
2. The parser reads the tokens. It looks only at the next token, and refuses at the first one that does not fit.
3. When a whole file parses, its imports are checked in the order of the source. Then each file it imports goes
   through 1 to 3, in the same order, unless it already did.
4. After every file of the program, the checker goes through them again, and a file comes after all that it imports. In
   each it reads every signature and the name of every constant, in the order of the source, then looks for `main` in
   the main file, then works out each constant, and then reads each function from its first token to its last.

The main file is the one `zerg` is given. `file` is its path as it was typed; for a module it is the folder of the main
file, as it was typed, and the path of the module: `src/a/b.zg:3:5` for `zerg src/main.zg`.

### The line of the source

Every refusal shows the line below its message, and marks the place with `^`:

```text
demo.zg:3:9: count is not declared
  |
3 |     x = count + 1
  |         ^^^^^
```

- The first line never changes its form, so a tool that reads `file:line:col: message` still can. No line has a color,
  and no option changes what is shown.
- The mark is as long as the token at the place. A bad token, a comment, a space and the end of a line or of the file
  have a mark of one character.
- A tab of the line is a tab in the line of the mark, also inside a token, where the mark has a gap. Every other
  character is one space or one `^`, however many bytes it has. The column still counts bytes.
- A control character that is not a tab, and a byte that is not UTF-8, are shown as U+FFFD, so a source cannot send a
  color or anything else to the terminal.
- An empty line, such as the end of a file after its last `\n`, is shown as the number and `|` alone.
- `source.refuse` writes all of it, so no refusal can leave it out. An error without a place in a source stays one line:
  a wrong command line, no `cc` and a runtime exception.

A known limit: a terminal gives some characters two columns, such as `中`, and others none, such as a combining accent.
After one of them on the line, the `^` may be off to a side.

### The why and the help

Below the mark, every refusal says which rule of Zerg the source breaks, and perhaps what to write instead:

```text
demo.zg:3:5: i is not mut
  |
3 |     i = i + 1
  |     ^
  why: only a variable declared with mut can change, and line 2 declares i without it
  help: declare it as mut i := ...
```

- The `why` is always there, on one line. Its reader knows neither Zerg nor `zerg`: the source and the message are enough
  to go on, for a person and for an agent.
- When other code is a part of the problem, such as the declaration of the name, the `why` has its line, and its file
  when that is another one.
- The `help` is there only when it is clear what to write, and is then code to write or a change to make. With more than
  one way to go on, as for `expected bool, found int`, there is none.
- `source.refuse` takes both, and `""` for no `help`. `make testdata` fails when a test or a cut is refused without a
  `why`, so a new refusal needs a `why`, a test that shows it, and a line in [the list](#the-why-of-every-message).

### The lexer

| Message                                                             | At        | When                               |
| ------------------------------------------------------------------- | --------- | ---------------------------------- |
| `unexpected character <byte>`                                       | the byte  | a byte that starts no token        |
| `unexpected '<operator>'; use '<keyword>'`                          | it        | `&&`, `\|\|` or `!` not before `=` |
| `a number cannot be followed by <byte>`                             | the byte  | `[A-Za-z0-9_]` after a number      |
| `the comment is not UTF-8`                                          | its `#`   | not UTF-8, up to `\n`, `\r` or EOF |
| `the string does not end on its line`                               | its `"`   | `\n`, `\r` or EOF before its end   |
| `the string has an unknown escape; only \n, \t, \" and \\ exist`    | its `"`   | anything else, or EOF, after a `\` |
| `the string is not UTF-8`                                           | its `"`   | it ends, and is not UTF-8          |
| `the character has an unknown escape; only \n, \t, \' and \\ exist` | its start | anything else, or EOF, after a `\` |
| `the character is not UTF-8`                                        | its start | no character after the `'`         |
| `a byte holds only an ASCII character`                              | its `b`   | a character above 0x7f in a BYTE   |
| `single quotes hold exactly one character`                          | its start | not one, or no `'` after it        |

- A byte starts no token when it is not a letter, a digit, `_`, a space, a tab, `\n`, `#`, `"`, `'` or the start of an
  operator. `\r` is such a byte, also where it ends a comment.
- `&&`, `||` and `!` start no token either, but the message names what Zerg writes instead: `and`, `or` and `not`. `!=`
  is an operator, and so is a single `&` or `|`. No program has two of them in a row, so they are free for the message.
- `0` is a whole INT, so `01` is refused at the `1`, and `0x` without a digit in hex, or `0X`, at the `x`. The INT
  before the byte is a token, and the parser may refuse it first.
- A FLOAT has digits on both sides of its `.`, and an exponent is an `e`, perhaps a `-`, and digits. What does not fit
  is no part of the number: `1e+9` and `1E9` are refused at the letter, and `1.` at the `.`, by the parser.
- A string is read from left to right and its first problem wins, so only a string that ends is checked for UTF-8.
- An f-string is one token, from its `f` to its last `"`. It starts at the `f`, and has the messages of a string, at the
  `f`, and those of [its braces](#fx). Each is found before the parser reads what is in a `{}`.
- A character starts at its `'`, or at the `b` right before it. Its problems are looked for in the order of the table.

`<byte>` is the first byte of what is refused, between single quotes:

| Byte                                                     | Shown as                                        |
| -------------------------------------------------------- | ----------------------------------------------- |
| `\` (0x5c)                                               | `'\\'`                                          |
| any other from 0x20 to 0x7e                              | itself, as `'$'`                                |
| tab, `\n`, `\r` (0x09, 0x0a, 0x0d)                       | `'\t'`, `'\n'`, `'\r'`                          |
| 0x00 to 0x08, 0x0b, 0x0c, 0x0e to 0x1f, and 0x7f to 0xff | `'\xNN'`, lower-case hex, as `'\x07'`, `'\xc3'` |

### The parser

Each refusal is `expected <wanted>, found <found>`, at the first byte of the found token. When that token is bad,
its message of the lexer is given instead. `<found>` is the text of a NAME, an INT or a FLOAT, `a string`, `an f-string`,
`a rune`, `a byte`, `the end of the line`, `the end of the file`, or a keyword or an operator in single quotes, as
`'fn'` or `':='`. `_` is a keyword.

A NEWLINE is at the first `\n` of line breaks with only spaces and comments between them. A file that does not end
with `\n` has one at its end, at the offset of the EOF.

| `<wanted>`                 | Rule                                    | Where                                        |
| -------------------------- | --------------------------------------- | -------------------------------------------- |
| `a function or a constant` | `head`, `body`                          | after the imports or a definition            |
| `'fn' or 'const'`          | `definition`                            | after `pub`                                  |
| `the end of the line`      | `head`, `body`, `block`                 | after an import, a definition or a statement |
| `a string`                 | `import_stmt`, `pub_import`             | after `import`                               |
| `a name`                   | `import_stmt`, `call`, `primary_expr`   | after `as`, or after a `.`                   |
| `a name`                   | `function`, `constant`, `param`, `type` | a definition's name, a parameter, a type     |
| `'('`                      | `function`, `call`                      | after the name of a function                 |
| `':'`                      | `param`                                 | after the name of a parameter                |
| `')'`                      | `function`, `primary_expr`, `call_args` | after parameters, `(` expr, or arguments     |
| `'{'`                      | `block`                                 | after a signature, a condition, or `else`    |
| `'{'`                      | `match_stmt`                            | after the value of a `match`                 |
| `'}'`                      | `block`                                 | after `{` with no line break                 |
| `'}'`                      | FSTR                                    | after the value in a `{}` of an f-string     |
| `':='`                     | `mut_stmt`, `constant`                  | after `mut` or `const` and a name            |
| `':=', '=', '.' or '('`    | `name_stmt`                             | after the name that starts a statement       |
| `a statement or '}'`       | `stmt`                                  | at the start of a line in a block            |
| `a value`                  | `primary_expr`                          | where an operand starts                      |
| `a case`                   | `match_stmt`                            | the first line of a `match`                  |
| `a case or '}'`            | `match_stmt`                            | at the start of any other line of a `match`  |
| `a value of a case`        | `case_value`                            | after a `\|` in a case                       |
| `an integer`               | `case_value`                            | after the `-` in a case                      |
| `'=>'`                     | `match_case`                            | after the values or the condition of a case  |
| `a statement or '{'`       | `match_case`                            | after `=>`                                   |

`an import comes before every function and constant` is at an `import` after a definition, also at one with a `pub`
before it. `pub import keeps the name of the module; write it without as` is at the `as`.

Three refusals say what to write instead, each at the token that does not fit:

| Message                                             | At          | When                                       |
| --------------------------------------------------- | ----------- | ------------------------------------------ |
| `a constant needs const; write const <name> := ...` | the name    | a name before `:=`, outside every function |
| `mut is only for a variable of a function; ...`     | the `mut`   | outside every function                     |
| `const is only for a constant of a file, ...`       | the `const` | at the start of a line in a block          |

The first two are refused after `pub` too.

`nested more than 100 levels deep` keeps the stack of `zerg` and of the C compiler small. A level is a block, an
expression (the value of a statement, a condition, an argument, or one in parentheses or in a `{}`), one `not`, one
`-` or `~` with one side, or one `**`, whose level holds its right side. Each function and each constant starts at 0,
and the 101st level is refused as it is entered, before its first token is read: at the first token of the expression,
or at the `not`, the `-`, the `~` or the `**`. A block is never the one refused: a function's body is at level 1, and
any other block follows a condition at its own level, which is refused first. A `match` is as deep as an `if` with the
same value as its condition, and so are the cases in it: the statement after a `=>` counts as one in a block. The depth
error wins over any other error at its token, a bad token too.

### The imports

Only the text of a path tells where a module is from, and never what is on the disk:

| The path                               | The source                                             |
| -------------------------------------- | ------------------------------------------------------ |
| starts with `pkg:`                     | this package: a file below the folder of the main file |
| otherwise, has a `.` in its first part | a remote repository, which `zerg` cannot read yet      |
| any other                              | [the standard library](#the-standard-library)          |

`import "pkg:a/b"` names the module `b`, and `import "pkg:a/b" as c` names it `c`. The module is the file `a/b.zg`, or
`a/b/mod.zg` when [the folder](#a-folder-with-a-modzg) `a/b` has one. Each import is checked in this order:

| Message                                                | At        | When                                            |
| ------------------------------------------------------ | --------- | ----------------------------------------------- |
| `only a mod.zg makes a module public; ...`             | the `pub` | `pub import` in any other file                  |
| `a path is never relative; ...`                        | the path  | its first part is `.` or `..`                   |
| `a module of a remote repository is not supported yet` | the path  | see above                                       |
| `the standard library has no such module; ...`         | the path  | see above; also when only the case differs      |
| `<part> is a keyword, not a name`                      | the path  | a part after `pkg:` is a keyword                |
| `a path of this package is names with ...`             | the path  | a part is not a NAME, also an empty one         |
| `the mod.zg beside the main file is ...`               | the path  | it is `pkg:mod`                                 |
| `mod.zg is the module of its folder; write "<path>"`   | the path  | its last part is `mod`                          |
| `only the files in <folder> can import this, ...`      | the path  | it goes into a folder closed to this file       |
| `there is no file <file>, in this exact case`          | the path  | not a file, or its case differs on the disk     |
| `<file> and <file> are the same module; ...`           | the path  | both `a/b.zg` and `a/b/mod.zg` exist            |
| `the imports form a cycle: <file> -> ... -> <file>`    | the path  | the file waits for this one, or is this one     |
| `<file> is already imported`                           | the path  | an import before it has the path, whatever `as` |
| `<name> is a builtin; name the module with as`         | the name  | the module would have the name of a builtin     |
| `<name> is a type; name the module with as`            | the name  | the module would have the name of a type        |
| `<name> is already a module; name this one with as`    | the name  | an import before it has the name                |

- `<file>` is the path from the folder of the main file, as `a/b.zg` or `a/b/mod.zg`, and `io of the standard library`
  for `io`. The name is the one after `as`,
  or else the path.
- In a `pub import` the last three end with `rename its file, since pub import keeps the name`.
- `file_exists` reads the names in each folder, so the wrong case is refused on macOS as on Linux. How the path of the
  main file was typed does not matter.
- A file that is imported needs no `main`. It may have one, which does not run.
- Only the file with the import has the module: it is not passed on, unless it is a `pub import`.

#### A folder with a mod.zg

A `mod.zg` makes its folder one module, and decides what the folder makes public:

```zerg
# parser/mod.zg
pub import "pkg:parser/expr"

pub fn parse(src: str) -> int {
    return expr.read(src)
}

# main.zg
import "pkg:parser"

fn main() {
    a := parser.parse("1 + 2")
    b := parser.expr.read("1 + 2")
}
```

- The path of the module is that of the folder, `parser`, and this is the only way to write it. No path ends in `mod`.
- The folder is closed: a file outside it imports only the folder itself. A file is inside when it is anywhere below the
  folder, and `mod.zg` is too. A file inside imports the others as in any folder, and also `pkg:parser` when that makes
  no cycle.
- A folder in it may have a `mod.zg` of its own, and is then closed to the rest of `parser`. The message names the
  outermost folder that is closed to the file, since that is what the file can import.
- The folder of the main file is the package, and every file is inside it. So a `mod.zg` there closes nothing, and no
  file can import it. It may be the main file, and then has `pub import` too.
- `pub import` gives `mod.zg` the module, as `import` does, and also makes it public under its own name. It takes no
  `as`, so the name in `parser.expr` always tells which module it is. It may name every module that `mod.zg` can import,
  also one outside the folder, or a folder inside with a `mod.zg`: then `parser.deep.leaf.f()` works.
- The module and the definitions of `mod.zg` share their names, so `pub import "pkg:parser/expr"` and `fn expr` are an
  error, as they are in any file.
- What `parser.expr` has is what `expr.zg` makes `pub`, functions and constants.
- A folder without a `mod.zg` is only a part of a path.

### The names, the signatures and the paths

A syntax error or a wrong import anywhere comes before every error below. Each signature is checked in this order, and
one signature is done before the next. Of a constant, only the first three are checked here:

| Message                      | At                  | When                                  |
| ---------------------------- | ------------------- | ------------------------------------- |
| `<name> is a builtin`        | the defined name    | it is the name of a builtin or a type |
| `<name> is already a module` | the defined name    | an import of the file has the name    |
| `<name> is already declared` | the defined name    | a definition before it has the name   |
| `<name> is not a type`       | the type            | not one of the types; result last     |
| `main cannot be pub`         | the `pub`           | `pub fn main`, in any file            |
| `main takes no parameters`   | the first parameter | `main` has one                        |
| `main returns nothing`       | the type            | `main` has a result                   |

After every signature of the main file, `the program has no main` is at 1:1. Then come [the constants](#the-constants).
Then each function is checked in the order of its source, its parameters first:

| Message                                   | At                  | When                                            |
| ----------------------------------------- | ------------------- | ----------------------------------------------- |
| `<name> is already a function`            | the declared name   | a function or a builtin has the name            |
| `<name> is already a constant`            | the declared name   | a constant of the file has the name             |
| `<name> is already a module`              | the declared name   | an import of the file has the name              |
| `<name> is already declared`              | the declared name   | a parameter before it has the name              |
| `<name> is already a mut variable; ...`   | the declared name   | a `mut` variable that is in scope has the name  |
| `<name> is not declared`                  | the used name       | no function, constant or variable has the name  |
| `<name> is a function, not a value`       | the used name       | a function without `(` after it, or assigned to |
| `<name> is a module; ...`                 | the used name       | a module without `.` after it                   |
| `<name> is not a function`                | the used name       | a variable or a constant with `(` after it      |
| `<name> is a constant, and never changes` | the used name       | assigned to                                     |
| `<name> is not mut`                       | the used name       | assigned to, but a parameter or without `mut`   |
| `this is never reached`                   | the statement       | the statement before it returns on every path   |
| `this is never reached`                   | the case            | a `_` without a condition is before it          |
| `<name> is a variable; ...`               | the used name       | a variable as the value of a case               |
| `this value already has a case`           | the value           | a case before it, or this one, has the value    |
| `<name> can end without a return`         | the function's name | it has a result, and a path without a `return`  |

A call of `read_file` that is not declared adds what to write: `import "io" and write io.read_file`.

In a call `b.f()`, and in the use `b.f` of a constant, these are checked in this order. The place of every error of the
name, also of those below, is the `f`. In `a.b.f` the module is `a.b`, and each `.b` is checked before the `f`:

| Message                                                | At      | When                                      |
| ------------------------------------------------------ | ------- | ----------------------------------------- |
| `b is not an imported module`                          | the `b` | the file has no import with the name ¹    |
| `a.b is private; write pub before its import in ...`   | the `b` | the `mod.zg` of `a` has no `pub` there    |
| `<file> has no public module b`                        | the `b` | there is none, or the file is no `mod.zg` |
| `main cannot be called from another file`              | the `f` | `f` is `main`, and the file has one       |
| `b.f is private; write pub before its fn in <file>`    | the `f` | the function is not `pub`                 |
| `b.f is private; write pub before its const in <file>` | the `f` | the constant is not `pub`                 |
| `b.f is not a function`                                | the `f` | a constant with `(` after it              |
| `b.f is a function, not a value`                       | the `f` | a function without `(` after it           |
| `a.b is a module; ...`                                 | the `b` | a module without `.` after it             |
| `<file> has no function f`                             | the `f` | there is none, or it is a builtin         |
| `<file> has no constant f`                             | the `f` | there is none, without `(` after it       |

¹ When the standard library has a module `b`, the message goes on: `; write import "b"`.

- The value of a declaration comes before the name it declares, so without another `a` in scope, `a := a` is refused at
  the second `a`.
- A type is not a function, so a variable may be named `str`. Where it is declared, `str(x)` is a call of the variable,
  and no conversion.
- A variable ends with its block, and its name may then be declared again.
- Only a `return` without an `if`, an `if` whose two blocks return, or a `match` whose cases all return and cover every
  value ends a path: a loop may run no time.

#### Shadowing

A name in scope may be declared again when it never changes. The new variable shadows the old one:

| The name in scope                           | May be shadowed                                           |
| ------------------------------------------- | --------------------------------------------------------- |
| a variable without `mut`, or a parameter    | yes, in the same block and in a block inside              |
| a `mut` variable                            | no, not in a block inside either                          |
| a constant, a function, a module, a builtin | no, wherever the file defines it, also after the variable |

```zerg
fn show(n: int) -> str {
    n := n + 1          # the n on the right is the parameter
    if n > 9 {
        n := "many"     # another type, up to the end of this block
        return n
    }
    return str(n)       # the int again
}
```

- The new variable may have another type, and may be `mut`, as in `mut x := x`. From there on `x` is a `mut` variable, so
  one more `x := ...` in its scope is an error.
- A block may use the variable around it first and shadow it later. Each turn of a loop starts with the one around the
  loop again.
- A `mut` variable is protected because `i := i + 1` in a loop is most likely `i = i + 1`: the loop would never end. The
  message says so: `i is already a mut variable; write i = ... to change it`. When its scope ends, its name is free.
- Two parameters of one function never have the same name.
- The old variable stays alive until its own block ends, and so does its `str`.

### The constants

`const TAB := 9` defines a constant of a file, and `pub const` one that other files use as `lexer.TAB`. Its value holds
literals, operators, conversions `T(x)` and other constants. `zerg` works it out, exactly as the program would, so an
import runs nothing, and an error in it is an error even when nothing uses the constant.

The constants are worked out in the order of the source, but one that uses others comes after them, so the order of the
definitions does not matter. In the value of a constant, from left to right:

| Message                                               | At                  | When                               |
| ----------------------------------------------------- | ------------------- | ---------------------------------- |
| `a constant cannot call a function`                   | the function's name | a call that is no conversion       |
| `the constants form a cycle: <name> -> ... -> <name>` | the used name       | it is, or waits for, this constant |

Then its names and its types are checked, as below. A number that nothing gives a type is an `int`. At last it is worked
out, and what would raise an exception in the program is refused with the same words, such as `int overflow`, `division
by zero`, `negative exponent`, `shift count out of range` or `invalid rune`, at the operator or at the type's name of
the conversion. Only the sides of `and` and `or` that the program would run are worked out, but all are checked.

A constant may be a `float`: a number, a `-` before it, another constant, or `float(x)` of an integer. `zerg` does not
round as IEEE-754 does, so it cannot work out any other operation of a `float` with the same result as the program. It
refuses each one that the program would run:

| Message                                     | At                                     |
| ------------------------------------------- | -------------------------------------- |
| `a constant cannot compute with float; ...` | the operator, or the `str` of `str(x)` |

These are every `/`, every operator that has a `float` on a side or as its result but for a `-` with one side, and the
`str(x)` of a `float`. A `float` in an f-string is refused at the value.

### The types

These checks run between those of the names, as the source is read. `<type>` is `int`, `uint`, `byte`, `rune`,
`float`, `bool` or `str`:

| Message                                                | At                  | When                                 |
| ------------------------------------------------------ | ------------------- | ------------------------------------ |
| `expected <type>, found <type>`                        | the expression      | not the type its place needs         |
| `<operator> cannot take <type> and <type>`             | the operator        | sides differ, or a type not taken    |
| `<operator> cannot take <type>`                        | the operator        | a `str` or a `float`, as said below  |
| `<operator> cannot take bool; use <keywords>`          | the operator        | an operator on bits beside a `bool`  |
| `arguments of <name>: expected <count>, found <count>` | the function's name | not one argument for each parameter  |
| `<name> returns nothing`                               | the function's name | a call without a result, as a value  |
| `the number is too large for <type>`                   | the number          | above the largest value of the type  |
| `the number is too small for float`                    | the number          | not 0, but it would become 0         |
| `<type> cannot take <type>`                            | the type's name     | a conversion of a `str` to a number  |
| `<type> cannot take float; round it down ...`          | the type's name     | an integer type of a `float`         |
| `<type> cannot take bool; choose the value with an if` | the type's name     | a conversion of a `bool` to a number |
| `there is no bool(x); compare instead, as in x != 0`   | the `bool`          | `bool` with `(` after it             |
| `this function returns nothing`                        | the `return`        | the function has no result           |
| `match cannot take float; ...`                         | the `match`         | its value is a `float`               |
| `the result of <name> is not used`                     | the function's name | a call with a result, as a statement |

- An INT has no type of its own, and neither has an expression made only of INTs, `(`, `-`, `~` and operators with two
  sides, but for `/`. Each number in it takes the type of the other side, of the parameter, of the variable or of
  the result it is for, and the type `T` in `T(x)`. Where nothing gives a type, or a type that it cannot have, it is
  an `int`. A number is checked as soon as its type is known, so in `256 + b` that is after `b` is read.
- Such an expression can become a `float`, unless it has a `//`, a `%` or an operator on bits, which give no `float`:
  `x + 7 // 2` is refused for a `float` `x`, and `x + float(7 // 2)` is not. One with a `-` with one side can be only an
  `int` or a `float`. A number in the count of a shift, or in the exponent of a `float`, is an `int` and takes no part.
- A FLOAT is a `float` from the start, so `n + 1.5` is refused for an `int` `n`.
- Nothing else changes its type but `T(x)`: with `n := 1`, `n` is an `int`.
- The type of a shift is that of its left side, so in `b | 1 << n` the `1` takes the type of `b`. The count is always an
  `int`, as an argument is, and takes no part in this.
- A number in hex is a number like any other: `0xFFFFFFFFFFFFFFFF` is too large for `int`, and is not `-1`. It
  stands for bits, so it is too large for `float` where it is for `uint`.
- A number in decimal becomes the nearest `float`. It is too large from `1.7976931348623158e308` on, and too small below
  `2.5e-324`.
- A number after a `-` is checked without it, so `-9223372036854775808` is refused at the number.
- A condition, and each side of `and`, `or` and `not`, needs a `bool`; an argument needs the type of its parameter; the
  value of an assignment needs the type of its variable; the value of a `return` needs the type of the result.
- `+` takes the integer types, `float` and `str`; `-`, `*`, `/`, `//` and the order `<`, `<=`, `>`, `>=` take the
  integer types and `float`; `%` takes the integer types; `==` and `!=` take every type. Both sides have the same type,
  and an arithmetic operator gives that type, with two exceptions: `/` always gives a `float`, and `//` of two `float`
  an `int`.
- `**` takes two sides of the same integer type, or a `float` and an `int`, and gives the type of its left side. A
  `float` on its right is refused there, as `expected int, found float`.
- A `-` with one side needs an `int` or a `float`, since no other type has values below 0; its error is at that side, as
  for `not`.
- `&`, `|` and `^` take two sides of the same integer type, `<<` and `>>` an integer and an `int`, and `~` any integer.
  Each gives the type of its left side, or of its only one. Beside a `bool`, the message names what Zerg writes instead:
  `'and'` for `&`, `'or'` for `|`, `'not'` for `~`, and all three for the others. A `bool` is looked for before anything
  else is wrong with the two sides, and then, also for `%`, a `float`: `& cannot take float`. A `~` or
  a shift of a `str` is refused in the same words.
- `int`, `uint`, `byte`, `rune`, `float` and `str` convert any integer, and the last two a `float` too. `str` takes
  every type, also a `bool` and a `str`. No other type takes a `float`, since each way to round it is a
  choice: `x // 1` rounds down. A conversion checks the number of its arguments, then the argument, then the type of it.
- The place of an expression is its first token after any `(`, so `(1) + 2` is at the `1`.
- `and` and `or` check each side before they read the next one; any other operator checks both sides after both are
  read. A call checks its name, then the number of its arguments, then each argument from left to right.
- An assignment checks its variable, then that it is `mut`, then the value, then the type. A `return` checks that the
  function has a result, then the value, then its type, then the condition after an `if`. A call as a
  statement checks the whole call, then that it has no result. A condition comes before its block.

### The why of every message

Each message of the tables above is followed by each `why` it can have, and by the `help` that comes with it. A part in
`[ ]` is not always there, and `...` stands for the rest of a message, or of what the user writes. `<place>` is `is on
line 3`, `is on line 3 of a/b.zg`, `is on line 3 of io of the standard library` or `is a builtin`, and `<range>` the
values of a type, such as `byte is from 0 to 255`. `<conversion>` tells how a value gets the type, and starts with
`Zerg never converts by itself`; where a `float` is not taken, it is `/ always gives a float, // of two integers an
integer, and ... // 1 rounds a float down to an int`.

#### The why: the lexer

```text
unexpected character <byte>
  why: no name, number or operator of Zerg has this character
  why: a line of Zerg ends with \n alone, without a \r before it
  why: a statement ends where its line ends, so Zerg has no ';'
  help: remove the ';', and write the next statement on a line of its own
  why: only a string, a character in single quotes and a comment hold more than ASCII

unexpected '&&'; use 'and'
  why: Zerg has no &&; the word and joins two bool
  help: write and in place of &&

unexpected '||'; use 'or'
  why: Zerg has no ||; the word or joins two bool
  help: write or in place of ||

unexpected '!'; use 'not'
  why: Zerg has no !; the word not turns a bool around
  help: write not in place of !

a number cannot be followed by <byte>
  why: a number has only digits, and no letter comes right after it
  why: a number in decimal does not start with a 0
  help: remove the 0 at its start
  why: a number has only digits, and no '_' between them
  why: the exponent of a number is an e, perhaps a '-', and digits, as in 1e9 or 1.5e-7
  why: a number in hex is 0x and at least one digit from 0 to 9, a to f or A to F, as in 0xFF

the comment is not UTF-8
  why: the whole source is UTF-8, and a comment is part of it

the string does not end on its line
  why: a string ends with a '"' on the line where it starts, and a line end in it is written \n

the string has an unknown escape; ...
  why: a '\' in a string starts an escape, so the character '\' itself is written \\; a single quote needs no escape

the string is not UTF-8
  why: the whole source is UTF-8, and a string is part of it

this '{' has no '}'; ...
  why: a '{' in an f-string starts a value, which ends with a '}' on the same line and has no '{' in it

this '}' has no '{'; ...
  why: a '}' in an f-string ends a value, and no value starts before this one
  help: write }} in place of }

a string cannot be inside {...}; ...
  why: the first '"' after the start of an f-string ends it, so none is in a value of it
  help: declare a variable with the string before this line, and write its name here

a comment cannot be inside {...}
  why: a comment goes on to the end of its line, and would hide the end of the f-string

the character has an unknown escape; ...
  why: a '\' in single quotes starts an escape, so the character '\' itself is written \\; a double quote needs no
       escape

the character is not UTF-8
  why: the whole source is UTF-8, and a character is part of it

a byte holds only an ASCII character
  why: b'...' is a byte, which holds one character below 128; '...' without the b is a rune, which holds any character

single quotes hold exactly one character
  why: 'a' is a rune and b'a' is a byte, both of one character or one escape; a string is in double quotes, as in "ab"
```

#### The why: the parser

```text
expected a function or a constant, found ...
  why: outside every function, a file has only imports, functions and constants
  why: every '{' before this '}' has its '}' already

expected 'fn' or 'const', found ...
  why: pub makes a function, a constant or an import public, and nothing else

expected the end of the line, found ...
  why: each import, definition and statement ends where its line ends
  why: a comparison has two sides, and is no side of another one; the word and joins two of them
  why: a '.' is between a module and a name of it, as in lexer.next(), or between two digits, as in 1.5
  why: an else belongs to an if, and follows the '}' of its block; a for, a match and a return x if c have none
  why: an if is no part of a value; only a return has one if after its value, as in return x if c, and any other
       statement goes into the block of an if
  why: each statement ends where its line ends, and so the '}' of its block is on a line below
  help: move the '}' to the next line
  why: a match starts with match x {, and has at least one case below it, each on a line of its own, as in 1 => f() or
       _ => f()
  why: a condition is one value of type bool, and = gives none: it only changes a variable
  help: write == to compare

expected a string, found ...
  why: an import is written import "pkg:a/b", or import "pkg:a/b" as c to give the module b another name

expected a name, found ...
  why: <word> is a keyword, so nothing can have it as its name
  why: an import is written import "pkg:a/b", or import "pkg:a/b" as c to give the module b another name
  why: a function starts on one line, as in fn f(a: int, b: str) -> bool {, or fn f() { with no parameter and no
       result
  why: a constant is written const A := 1, and has the type of its value
  why: a constant never changes, so none is mut
  help: write const without mut
  why: a variable that changes is declared as mut a := 1, and has the type of its value
  why: after a module and a '.' comes a name of that module, as in lexer.next()

expected ':', found ...
  why: a function starts on one line, as in fn f(a: int, b: str) -> bool {, or fn f() { with no parameter and no
       result

expected '(', found ...
  why: a function starts on one line, as in fn f(a: int, b: str) -> bool {, or fn f() { with no parameter and no
       result
  why: a statement that starts with a module and a '.' is a call, as in lexer.next(): nothing in a module can change

expected ')', found ...
  why: a function starts on one line, as in fn f(a: int, b: str) -> bool {, or fn f() { with no parameter and no
       result
  why: <word> is a keyword, so no parameter has it as its name
  why: each '(' has its ')' on the same line, and arguments have a ',' between them
  why: an if is no part of a value; only a return has one if after its value, as in return x if c, and any other
       statement goes into the block of an if

expected '{', found ...
  why: a block starts with '{' on the line of its fn, if, for or else, and an if or a for has one condition before it
  why: a function starts on one line, as in fn f(a: int, b: str) -> bool {, or fn f() { with no parameter and no
       result
  help: write -> <type>
  why: a condition is one value of type bool, and = gives none: it only changes a variable
  help: write == to compare
  why: a comparison has two sides, and is no side of another one; the word and joins two of them
  why: there is no else if: an else is followed by a block, which can hold another if
  help: write else {, then the if on the next line, and one more '}' at the end
  why: a match starts with match x {, and has at least one case below it, each on a line of its own, as in 1 => f() or
       _ => f()

expected '=>', found ...
  why: a case is one or more values with a '|' between them, or _ alone for every value, then perhaps an if with a
       condition, and a '=>', as in 1 | 2 => f() or _ if n > 9 => f()
  help: [write => before the '{']
  help: write => in place of <operator>
  why: a condition is one value of type bool, and = gives none: it only changes a variable
  help: write == to compare
  why: a comparison has two sides, and is no side of another one; the word and joins two of them

expected a case, found ...
  why: a case is one or more values with a '|' between them, or _ alone for every value, then perhaps an if with a
       condition, and a '=>', as in 1 | 2 => f() or _ if n > 9 => f()
  help: [write _ before the if]
  help: write _ in place of else
  why: a match starts with match x {, and has at least one case below it, each on a line of its own, as in 1 => f() or
       _ => f()
  why: a value of a case is an integer, a string, a character, true, false or the name of a constant, and never an
       expression or a float
  why: the match that starts on line <line> has no '}' of its own

expected a case or '}', found ...
  why: a case is one or more values with a '|' between them, or _ alone for every value, then perhaps an if with a
       condition, and a '=>', as in 1 | 2 => f() or _ if n > 9 => f()
  help: [write _ before the if]
  help: write _ in place of else
  why: a value of a case is an integer, a string, a character, true, false or the name of a constant, and never an
       expression or a float
  why: the match that starts on line <line> has no '}' of its own

expected a value of a case, found ...
  why: a value of a case is an integer, a string, a character, true, false or the name of a constant, and never an
       expression or a float
  why: _ is every value, so a case with it has no other one beside it
  why: each '|' of a case is between two values, and there is none after this one

expected an integer, found ...
  why: a '-' in a case is only before an integer, as in -1 => f(); the name of a constant has none before it, and no
       case has a float

expected a statement or '{', found ...
  why: after its '=>' a case has one statement, or a block that starts with '{' on the same line; a value alone is no
       statement, and a case that does nothing has {}

expected '}', found ...
  why: each statement of a block has a line of its own, below the '{'
  help: start a new line after the '{'
  why: each {...} of an f-string holds one expression and nothing else, such as a format or a second value

expected ':=', found ...
  why: a constant is written const A := 1, and has the type of its value[; = only changes a variable]
  help: [write := in place of =]
  why: a variable that changes is declared as mut a := 1, and has the type of its value[; = only changes a variable]
  help: [write := in place of =]

expected ':=', '=', '.' or '(', found ...
  why: a statement that starts with a name declares it with :=, changes it with =, or calls it with ( ), as in a := 1,
       a = 1 or f(1)
  help: [write <name> = <name> <operator> ...]

expected a statement or '}', found ...
  why: [<word> is a keyword, so no variable has it as its name; ]a statement starts with a name, mut, if, for, match,
       print or return
  why: an else belongs to an if, and is on the line of the '}' before it
  help: write } else {
  why: functions and imports are only outside every function, and the function around this line has not ended
  why: the block that starts on line <line> has no '}' of its own

expected a value, found ...
  why: a value is a number, a string, a character, true, false, a name, a call, or an expression in ( )
  why: an expression ends on the line where it starts, and every operator, '(', ',', := and = has a value after it
  why: <operator> is between two values, and there is none before it
  why: a number has digits on both sides of its '.', as in 0.5
  why: not binds looser than the operator before it, so it needs its own ( )
  help: write (not ...)
  why: a return always gives a value, also before an if, as in return x if c; a function without a result ends only at
       its '}'
  why: a print takes one value, as in print x; an empty line is print ""
  why: <word> is a keyword, so no variable has it as its name
  why: match is a keyword that starts a statement: it gives no value, but its cases can change a variable, as in 1 =>
       a = 2, and no name is match
  why: print is a keyword that starts a statement: it gives no value, and no name is print
  why: _ is a keyword and never a name: it is only a case of a match, as in _ => f()
  why: a '{' follows the condition of an if or a for, or the value of a match, and there is none before this one
  why: the if of a case has a whole condition before the '=>', as in _ if n > 9 => f()

this {} is empty; ...
  why: each {...} of an f-string shows one value, so it holds an expression

an import comes before every function and constant
  why: the imports of a file are at its start, and its first function or constant is on line <line>
  help: move the import above line <line>

pub import keeps the name of the module; ...
  why: other files use the module under the name of its file, so there is no other name to give
  help: write pub import "<path>"

a constant needs const; ...
  why: outside every function, only fn and const start a definition
  help: write [pub ]const <name> := ...

mut is only for a variable of a function; ...
  why: a line that starts with mut declares a variable, and a variable is always inside a function

const is only for a constant of a file, ...
  why: a variable without mut never changes either, so a := 1 is all that a function needs

nested more than 100 levels deep
  why: each block, case, ( ), argument, not, ** and '-' or '~' with one side is a level; a part can be a variable or a
       function of its own
```

#### The why: the imports

```text
only a mod.zg makes a module public; ...
  why: a pub import is how the mod.zg of a folder decides what other files see of it, and this file is no mod.zg
  help: write import "<path>"

a path is never relative; ...
  why: every path of this package starts at the folder of the main file, also in a file of another folder: a/b.zg is
       "pkg:a/b" everywhere

a module of a remote repository is not supported yet
  why: a path without "pkg:" and with a '.' in its first part is a remote repository, and zerg reads only files on
       this machine

the standard library has no such module; ...
  why: a path without "pkg:" is the exact name of a module of the standard library, such as "io"; the file a/b.zg
       beside the main file is "pkg:a/b"

<part> is a keyword, not a name
  why: the last part of a path names the module, and every part is a name

a path of this package is names with ...
  why: a name has only letters, digits and '_', and does not start with a digit

the mod.zg beside the main file is ...
  why: a mod.zg is the module of its folder, and every file of the package is inside the folder of the main file

mod.zg is the module of its folder; ...
  why: a folder and its mod.zg are one module, and the path of the folder is its only one
  help: write "<path>"

only the files in <folder> can import this, ...
  why: a folder with a mod.zg is one module, and its mod.zg decides what other files see of it
  help: write "<path>"

there is no file <file>, in this exact case
  why: "pkg:<path>" is the file <path>.zg, or the mod.zg in the folder <path>, below the folder of the main file[; the
       standard library has its own <name>, which is import "<name>" without pkg:]

<file> and <file> are the same module; ...
  why: "pkg:<path>" can be only one file, and both of them exist

the imports form a cycle: ...
  why: zerg reads a file after all that it imports, so no file can import itself, also not through others

<file> is already imported
  why: line <line> imports it, and one import is enough for the whole file

<name> is a builtin; ...
  why: a module is used by its name, and every file has the builtin <name>
  help: [write import "<path>" as <name>_module]

<name> is a type; ...
  why: a module is used by its name, and <name> is a type in every file
  help: [write import "<path>" as <name>_module]

<name> is already a module; ...
  why: line <line> imports a module as <name>, and a file has each name only once
  help: [write import "<path>" as <name>_module]
```

#### The why: the names and the signatures

```text
<name> is a builtin
  why: every file has the builtin <name>, and no definition takes its place

<name> is already a module
  why: line <line> imports a module as <name>, and a file has each name only once
  why: line <line> imports a module as <name>, and a variable or a parameter never hides a module

<name> is already declared
  why: <name> is declared on line <line>, and a file has each name only once
  why: a parameter before it, on line <line>, is <name> too, and each one has a name of its own

<name> is not a type
  why: the types are int, uint, byte, rune, float, bool and str

main cannot be pub
  why: main starts the program, and no other file can call it
  help: write fn main()

main takes no parameters
  why: nothing calls main, so nothing gives it an argument; arg(0) is the first one of the command line
  help: write fn main()

main returns nothing
  why: nothing calls main, so nothing takes a result, and main has no return; a program that ends well exits with 0
  help: write fn main()

the program has no main
  why: a program starts at the main of the file that zerg is given
  help: add fn main() {}, with what the program does as lines of its own between { and }

<name> is already a function
  why: <name> <place>, and a variable or a parameter never hides a function

<name> is already a constant
  why: const <name> is on line <line>, and a variable or a parameter never hides a constant

<name> is already a mut variable; ...
  why: line <line> declares <name> with mut, and := would declare another variable instead of changing it
  help: write <name> = ...

<name> is not declared
  why: no constant of this file has the name, and a variable is used only below its declaration and inside the same
       block
  why: only a function of this file, a builtin or a type can be called without a module before it
  why: <type> is a type, which is no value: it is only written after a ':' or a '->', or to convert, as in <type>(x)

read_file is not declared; ...
  why: read_file is no builtin: it is a function of the module io of the standard library
  help: write import "io" at the start of the file, and io.read_file(...) here

<name> is a function, not a value
  why: <name> <place>, and a function can only be called: no variable holds one[, and none changes]

<name> is a module; ...
  why: line <line> imports <name>, and after a module comes a '.' and a name of it, as in <name>.f(1)
  why: <file> imports it on line <line>, and after a module comes a '.' and a name of it, as in <name>.f(1)

<name> is not a function
  why: line <line> declares <name> as a value, and only a function can be called
  why: <name> <place> as a constant, and only a function can be called: it is used without the ( )

<name> is a constant, and never changes
  why: const <name> is on line <line>; only a variable declared with mut can change

<name> is not mut
  why: only a variable declared with mut can change, and line <line> declares <name> without it
  help: declare it as mut <name> := ...
  help: start the function with mut <name> := <name>

this is never reached
  why: the statement before it, on line <line>, returns on every path
  why: the case _ on line <line> takes every value, and only the first case that fits runs
  help: [move it above line <line>]

this value already has a case
  why: line <line> has it, perhaps written in another way, and only the first case with a value runs

<name> is a variable; ...
  why: line <line> declares <name> as a variable, and zerg works every value of a case out when it builds the program
  help: write _ if x == <name> => ..., with the value of the match in place of x

match cannot take float; ...
  why: a case fits a value that is exactly equal, and a float is rounded, so it seldom is

<name> can end without a return
  why: <name> gives <type>, so each path through it ends in a return without an if after it: a loop may run no time,
       an if needs an else that returns too, and a match needs cases for every value, as with _, that all return

<name> is not an imported module
  why: a name before a '.' is a module that this file imports itself, as in import "pkg:a/b" for b, and it imports no
       <name>

<name> is not an imported module; ...
  why: a name before a '.' is a module that this file imports itself, as in import "pkg:a/b" for b, and it imports no
       <name>
  help: write import "<name>" at the start of the file

<name> is private; write pub before its import in ...
  why: line <line> of <file> imports it without pub, so only that file can use it
  help: write pub import there

<file> has no public module <name>
  why: a file has the modules of another one only when that is the mod.zg of a folder, and has a pub import of them

main cannot be called from another file
  why: <name> <place>, where it starts that file as a program; a module gives no other file its main

<name> is private; write pub before its fn in ...
  why: <name> <place>, without pub, and other files use only what is pub
  help: write pub fn <name> there

<name> is private; write pub before its const in ...
  why: <name> <place>, without pub, and other files use only what is pub
  help: write pub const <name> there

<file> has no function <name>
  why: after a module and a '.' comes a function that its own file defines; it has no builtin, and nothing that it
       only imports[; the standard library has its own <name>, which is import "<name>" without pkg:]

<file> has no constant <name>
  why: after a module and a '.' comes a constant that its own file defines, and it has nothing that it only imports
```

#### The why: the constants

```text
a constant cannot call a function
  why: zerg works a constant out when it builds the program, and runs no function then; a constant holds values,
       operators, conversions as str(x), and other constants

the constants form a cycle: ...
  why: zerg works out what a constant uses before the constant, and <name>, on line <line>, waits for this value

a constant cannot compute with float; ...
  why: zerg works a constant out when it builds the program, and does not round a float as the program would

<type> overflow
  why: zerg works a constant out when it builds the program, and this result does not fit: <range>

division by zero
  why: zerg works a constant out when it builds the program, and the right side of this <operator> is 0

negative exponent
  why: an integer raised to less than 0 would be a fraction, which no <type> holds, and a constant cannot compute with
       float

shift count out of range
  why: the left side is of type <type>, which has <count> bits, so its count is from 0 to <count>

invalid rune
  why: a character has a number from 0 to 0x10FFFF, but none from 0xD800 to 0xDFFF
```

#### The why: the types

```text
expected <type>, found <type>
  why: each side of and, or and not is a bool; <conversion>
  why: the condition of an if or a for is a bool; <conversion>
  why: the condition of a return is a bool; <conversion>
  why: the condition of a case is a bool; <conversion>
  why: line <line> declares <name> as <type>; <conversion>
  why: the function on line <line> returns <type>; <conversion>
  why: <name>(<types>) <place>, and argument <count> is <type>; <conversion>
  why: the count of a shift is always an int; <conversion>
  why: the exponent of a float is always an int, and no exponent is a float; <conversion>
  why: only an int and a float can be below 0, so a '-' with one side takes nothing else; <conversion>
  why: each value of a case has the type of the match, which is <type> here; a case holds no conversion, and Zerg
       never converts by itself

<operator> cannot take <types>
  why: + adds two numbers of the same type, or joins two str[; <conversion>]
  why: <operator> takes only two numbers of the same type[; <conversion>]
  why: ** takes two integers of the same type, or a float and an int[; <conversion>]
  why: <operator> takes only two integers of the same type: int, uint, byte or rune[; <conversion>]
  why: <operator> moves the bits of an integer (int, uint, byte or rune) by an int[; <conversion>]
  why: ~ turns every bit of an integer: int, uint, byte or rune[; <conversion>]
  why: <operator> compares two values of the same type[; <conversion>]
  why: <operator> compares only two numbers of the same type[; <conversion>]

<operator> cannot take bool; use ...
  why: <operator> takes only two integers of the same type: int, uint, byte or rune
  help: [write <word> in place of <operator>]
  why: <operator> moves the bits of an integer (int, uint, byte or rune) by an int
  why: ~ turns every bit of an integer: int, uint, byte or rune
  help: [write <word> in place of <operator>]

arguments of <name>: ...
  why: <name>(<types>) <place>, and a call gives each parameter one argument
  why: <type>(x) converts exactly one value
  why: no conversion gives a bool; only a comparison, and, or and not do

<name> returns nothing
  why: <name>(<types>) <place>, and has no result, so a call of it is a statement and no value

the number is too large for <type>
  why: this number is of type <type> here, and <range>[; a '-' before it is no part of it]
  why: float goes up to about 1.8e308

the number is too small for float
  why: the smallest float above 0 is about 4.9e-324, and this number would become 0

there is no bool(x); ...
  why: no conversion gives a bool; only a comparison, and, or and not do
  help: [write x != <zero> in place of bool(x)]
  help: write x in place of bool(x), since it is a bool already

<type> cannot take bool; ...
  why: only str(x) takes a bool; every other conversion takes a number

<type> cannot take float; ...
  why: there is more than one way to round a float, so no conversion does it
  help: write x // 1 in place of int(x)
  help: write <type>(x // 1) in place of <type>(x)
  why: there is more than one way to round a float, so no conversion does it, and a constant cannot compute with float

<type> cannot take str
  why: only str(x) takes a str; every other conversion takes a number, and a str is none, also with nothing but digits
       in it

this function returns nothing
  why: the function on line <line> has no '->' and a type, so it gives no value and ends only at its '}'

the result of <name> is not used
  why: a call with a result is a value, and a value alone is no statement: a result is never dropped unseen
  help: write result := <name>(...)
```

### How zerg finds the first error

`zerg` reads each file three times: a recognizer, one function for each rule of `GRAMMAR`, then
the checks of the tables above, then the C generator. A token is its offset, and is
lexed when a rule asks for it, so a bad token is refused only when it is reached. The checks and the C generator have no
reader of their own: they find where a statement, a block or an expression ends with the `read_` functions, so a syntax
error comes only from the recognizer. The C generator refuses nothing.

```text
load(src: str, files: str, loading: str) -> str         # reads src and what it imports; returns files with them
read_program(src: str)                                  # refuses the first syntax error, or returns
read_import(src: str, pos: int) -> int                  # pos: the first token; returns the token after the rule
read_definition(src: str, pos: int) -> int              # also read_function, for one without pub
read_param(src: str, pos: int) -> int
read_block(src: str, pos: int, depth: int) -> int       # depth: the levels outside the rule
read_stmt(src: str, pos: int, depth: int) -> int
read_case(src: str, pos: int, depth: int) -> int        # one line of a match
read_expr(src: str, pos: int, depth: int) -> int        # also read_or, read_and, read_not, read_compare,
read_call(src: str, pos: int, depth: int) -> int        #   read_add, read_mul, read_unary, read_power and
read_call_args(src: str, pos: int, depth: int) -> int   #   read_primary, with the same arguments
check(src: str, known: str) -> str                      # refuses the first error of the checks, or returns the names
work_out(src: str, pos: int, functions: str, loading: str) -> str       # adds the value of the constant at pos
expr_type(src: str, pos: int, functions: str, variables: str) -> str    # refuses, or returns a type, or number
kind(src: str, pos: int) -> str     # its token in GRAMMAR, EOF, a keyword or an operator; refuses a bad token
next(src: str, pos: int) -> int     # the offset of the next token; stops at a comment that is not UTF-8
end_of(src: str, pos: int) -> int   # the offset after the token at pos, or below 0 for why it is bad; refuses nothing
nest(src: str, pos: int, depth: int) -> int             # depth + 1, or the depth error at pos; reads no token
expected(src: str, pos: int, wanted: str, why: str, help: str)          # refuses expected <wanted>, found <found>
refuse(src: str, pos: int, message: str, why: str, help: str)           # refuses the token at pos, and ends zerg
```

- Every `src` starts with the path of its module and a `:`, as `a/b:`, or with only the `:` for the main file. So a
  position is enough for a message to name its file, and no function needs the file as one more argument.
- `load` gives every file once, as one `str`, each after its size and after the files it imports. `loading` holds the
  files that wait for `src`, which is how a cycle is found.
- A token that starts right after a letter, a digit or `_` is the bad token of `a number cannot be followed by`.
- The checks and the C generator call the same `read_` functions at depth 0, on a source that `read_program` accepted.
- The names declared so far are one `str`, each with its type after a `=`: `:f:=int(str,):` is `fn f(a: str) -> int`,
  `:a:=str:` is a variable, and `:a:=str mut:` is one that may change. `:return:=int:` among the variables is the result
  of the function they are in. The newest variable comes first, so it is the one that is found. No name holds a `:` or a
  `=`, and no name is a keyword, so there is no need for a list. A block gets the variables around it as a value, so its
  own end with it. Each name but a builtin also has the line that declares it, for the `why` of a refusal, such
  as the 3 in `:a:=int mut 3:`. The forms given here leave it out.
- The types `number`, `signed` and `whole` are those of an expression without a type, and tell what it can become: any
  type of a number, only an `int` or a `float`, or only an integer. `settle` gives it the type of what is beside it, or
  `int` when it cannot be that, and checks each number. The C generator writes such steps with a gap where the C depends
  on the type, and `typed` fills it.
- Each file has functions of its own. `:import b:=a/b:` among them is the module `b`, `:a/b.f:=int(str,):` a `pub`
  function of `a/b.zg`, and `:private a/b.g:` one that is not. `:module a.b:=a/b:` is the module `b` that `a/mod.zg` makes
  public, and `:private module a.c:` one that it does not. `:@io.f:=int(str,):` is a function of the standard library: its
  paths start with an `@`, so `io` and `pkg:io` never meet. No name of Zerg has a space, a `/`, a `.` or an `@` in it.
- `:at C:=12:` is a constant of this file, whose name is at 12, and `:const C:=int 9:` is its value, which `work_out` adds.
  `:const a/b.C:=int 9:` is a `pub` constant of `a/b.zg`, and `:private const a/b.D:` one that is not. A value is an
  integer in decimal, a `float` as the source has it, `true` or `false`, or the text of a `str` in C, where a `:` is
  always an escape.
- Integers are worked out as decimal digits, so no result is too large for `zerg` before its size is checked: `zerg.zg`
  has only `int`, which cannot hold every `uint`.
- `expr_type`, with one function for each level of an expression, works the type out from the source and keeps
  nothing. The C generator does not ask it: each step it writes carries its type, so no expression is typed twice.

### What make test runs

Each step is a target of its own, and `make help` leaves it out:

| Command         | What it does                                                                       |
| --------------- | ---------------------------------------------------------------------------------- |
| `make lint`     | run the `pre-commit` hooks on all files, and `go vet`                              |
| `make grammar`  | prove that [`GRAMMAR`](../GRAMMAR) has only one reading                            |
| `make testdata` | run the tests written in Zerg; skipped without the `testdata` submodule            |
| `make same`     | prove that `zerg1` and `zerg` do the same, and write the same C                    |
| `make selfhost` | prove that `zerg` builds itself, byte for byte                                     |
| `make anywhere` | prove that `zerg` finds its runtime and the standard library from any folder       |
| `make failures` | prove what `zerg` says when the C compiler fails, and that it hides what `cc` says |
| `make files`    | prove that `io.write_file` writes a whole file or changes nothing                  |
| `make print`    | prove that `print` writes a value of each type, and that no text is lost           |
| `make why`      | prove that `make build` says why when a mistake keeps `zerg1` from ending          |
| `make contract` | prove that generated C and the runtime keep the [C contract](c-contract.md)        |
| `make programs` | run the tests written in Zerg, built with the flags of the C contract              |

The tests in `testdata` are a private submodule, so GitHub CI runs only `make grammar` and
`make build selfhost anywhere failures files print contract`, with GCC and Clang on Linux. The CI of `zerg-testdata` runs
the tests with the same compilers once a week, also on macOS. `scripts/with-cc.sh gcc make programs` runs a command with
one C compiler as `cc`.

### The tests

`bin/testdata <zerg> <testdata>` builds and runs every test in `run`, `run-fail` and `compile-fail` of the tests. After
the two folders it takes the kinds or the tests to run, such as `run`, `run/a.zg` or `run/two_files`.

- A test is a file `<kind>/<name>.zg`, or a folder `<kind>/<name>/` for a program of several files. Only the `main.zg` of
  a folder is built; no other `.zg` in it is a test. `<kind>/<name>.err` is beside either one, with what the program says
  on stderr, and `<kind>/<name>.out` with what it prints; without the file it prints nothing.
- In `compile-fail`, the `.err` of a file starts with the line. That of a folder starts with the path of the wrong file
  from the folder on, such as `a/b.zg:3:5: reason`. [The line of the source](#the-line-of-the-source) comes after it.
- `bin/testdata` works out that line and its mark from the source, for every refusal of a test and of a cut. A refusal
  without them fails, whatever its `.err` says.
- What would never run, or could be read in two ways, fails: a folder without a `main.zg`, a `.err` without a test or
  inside a folder, a `.out` in `compile-fail`, and a file and a folder with the same name.

### The cuts

`bin/testdata -cuts <zerg> <testdata>` cuts every `run/*.zg`, compiles each cut, and compares the answer with the one
in `cuts/<name>.txt` of the tests. A test that is a folder is not cut.

- A boundary is an offset where a token starts or ends, and every offset inside a string or a character; 0 and the end
  of the file are boundaries. A NEWLINE is its one `\n`; the NEWLINE and the EOF added at the end have no bytes.
- A cut is the source up to a boundary, or the source with the bytes of one token removed.
- An answer is `ok`, or the place and the reason of the refusal. Anything else, such as C that `cc` refuses, fails. The
  line of the source is checked, and is not in the record.

A record has one line for each cut: how the cut is made, and the answer. After a change of a `run/*.zg`, or of a
message, `make record` writes the records again; read their diff as you read the change of a test.

`make testdata` runs the tests and the cuts with the `zerg` built under the sanitizers of `scripts/testdata/strict`. Both
are skipped when the `testdata` submodule is not checked out. No test asks `zerg0` for an answer: it only has to
compile `zerg.zg`.

### zerg1 and zerg do the same

`bin/testdata -same <zerg1> <zerg> <folder>...` builds every `.zg` below the folders with both compilers; a file may
stand in for a folder. Both give the same exit code and output, hand `cc` the same C, and build programs that do the
same. The C is taken on its way: a `cc` that comes first in `PATH` keeps its standard input, and calls the real one. Of
a test that is a folder, only the `main.zg` is built.

`make same` runs it on the tests and on `src/compiler/zerg.zg`. A difference means that the C of `zerg0` and the C of
`zerg` do not do the same with one source.

## print

`print x` is a statement. It writes the text of `x` and a line end to stdout:

```zerg
fn main() {
    print "Hello, Zerg!"
    print 7 / 2             # 3.5
    print ""                # an empty line
}
```

- The text is that of `str(x)`, so it is the value alone, without its type.
- It takes one value of any type. That type is `object`, which every type is. So far only `print` has it: `object` is a
  keyword that no rule of `GRAMMAR` uses, so a program cannot write it.
- The text is written before the next statement runs, so nothing is lost, however the program ends. A write that fails
  raises, as in `stdout: No space left on device`.
- `TYPES` in `scope.zg` has every type. `make print` prints a value of each, and fails for a type that it has no value of.

## The sugar

Sugar is a shorter way to write what Zerg can already say:

| Sugar           | The same as         |
| --------------- | ------------------- |
| `return x if c` | `if c { return x }` |
| `match`         | one `if` in another |
| `f"a {x}"`      | `"a " + str(x)`     |

### return x if c

- `return x if c` runs `c` first, and `x` only when `c` is true. The function goes on when it is false, so this never
  ends a path.
- The `if` belongs to the `return`, and is no part of an expression: after any other statement, as in `x := a if c`, it
  is a syntax error. It has no `else`.
- Errors come in the order of the source, so one in `x` comes before one in `c`.

### match

`match` tells apart the cases of one value, each on a line of its own:

```zerg
match c {                               # v := c, and then:
    TAB => return "tab"                 # if v == TAB { return "tab" } else {
    10 | 13 => return "line"            # if v == 10 or v == 13 { return "line" } else {
    _ if c < 32 => return "control"     # if c < 32 { return "control" } else {
    _ => {                              # n = n + 1
        n = n + 1                       # return "other"
        return "other"                  # } } }
    }
}
```

- The value is worked out once. The first case that fits runs, and no other one. A case that does not fit because of
  its `if` leaves the value to the next case.
- A case is one or more values with a `|` between them, or `_` for every value. After the `=>` is one statement or a
  block, and a variable declared there ends with the case.
- The value has any type but `float`, and every value of a case has that type. A case holds an integer, perhaps after a
  `-`, a string, a rune, a byte, `true`, `false`, or the name of a constant, as `TAB` or `lexer.TAB`. A name never
  declares a variable.
- A value that no case fits does nothing, as in an `if` without an `else`. It is no error.
- A value has only one case without an `if`, also when it is written in two ways, as `10` and `0xA`. Nothing comes after
  a `_` without an `if`. Both are errors, since such a case never runs. A case with an `if` takes no value away from those
  after it.
- The cases cover every value when one of them is a `_` without an `if`, or when `true` and `false` each have a case
  without one. Only then can a `match` end every path.
- It checks its value, and then each case in the order of the source: that it can be reached, its values from left to
  right, its condition, and its statements.
- `match` and `_` are keywords, so neither is a name.

### f"{x}"

An f-string is text that looks like its result, with the values in it:

| f-string               | The same as                 |
| ---------------------- | --------------------------- |
| `f"{word} is not mut"` | `str(word) + " is not mut"` |
| `f"line {n + 1}"`      | `"line " + str(n + 1)`      |
| `f"{{{n}}}"`           | `"{" + str(n) + "}"`        |

- In each `{}` is one expression, of any type, and it becomes the text that `str(x)` gives. The values are worked out
  from left to right, each one once.
- `{{` is the character `{`, and `}}` is `}`. The other escapes are those of a string. In a string without the `f`,
  braces are characters like any other.
- No string, no other f-string and no comment is inside a `{}`: give the text a name first. A rune or a byte is allowed,
  also `'}'` and `'"'`. So the end of the token is found without reading an expression.
- The `f` is right before the `"`. A variable may still be named `f`.
- A constant may be an f-string, of what a constant can hold.
- An `import` and a case of a `match` take a string, and no f-string.

An error in the expression is where the expression has it. These are about the braces:

| Message                                                 | At      | When                                         |
| ------------------------------------------------------- | ------- | -------------------------------------------- |
| `this '{' has no '}'; ...`                              | the `{` | the end of the line or a `{` before its `}`  |
| `this '}' has no '{'; ...`                              | the `}` | a single `}` in the text                     |
| `a string cannot be inside {...}; give it a name first` | the `"` | a `"` in a `{}`, and a `}` later on the line |
| `a comment cannot be inside {...}`                      | the `#` | a `#` in a `{}`, and a `}` later on the line |
| `this {} is empty; ...`                                 | the `{` | nothing, or only spaces, in a `{}`           |

The parser finds the last one, and the lexer the others. Without a `}` later on the line, a `"` or a `#` in a `{}` means
that the `{` has no `}`.

### A new sugar

A new sugar is added only when all of these hold, and the change that adds it puts it in the table:

1. It is the same as one longer form that Zerg already has.
2. It does exactly what that form does: the same parts run, in the same order.
3. Real programs write the longer form again and again.

## The C that both write

The C of `zerg`, and of `zerg0` for `zerg.zg`, keeps the [C contract](c-contract.md).

- A program is one C file, which includes `zerg.h`. A function `f` becomes `f_f`, and a variable `v` becomes `v_v`,
  so no name of Zerg meets a name of C or of the runtime. In `zerg`, a `v` that shadows another variable becomes
  `v57_v`, after the offset of its name: both may be alive in one block, and C has only one variable of a name there.
- The function `f` of the module `a/b` becomes `m1a1b_f`: `m`, each part of the path after its size, `_` and the name. A
  part never starts with a digit, so two functions never get one name. The name depends on nothing else, not on the
  file with the import or its `as`. A function of `a/mod.zg` is one of the module `a`: `m1a_f`.
  One of the module `io` of the standard library is `std2io_f`, and in the C of `zerg0` `m2io_f`.
- A constant has no name in C: each use of it is a step with its value.
- Each step of an expression goes to a C variable of its own, with its type. In `zerg` it is named after the offset of
  its token, so no counter is needed. In an f-string these are the offsets of its braces and its texts. C leaves
  the order of arguments open; Zerg runs them from left to right.
- `and` and `or` become an `if`, so the right side runs only when it is needed.
- A `match` becomes a `for (;;)` that runs once, and each case in it an `if` that ends with a `break`. So more cases do
  not make the C deeper. The value is a step before the loop, and its `str` is released before the statements of a case.
- A `print` is a call of `zg_print` with the step of `str(x)`.
- The C `main` calls `zg_start`, the `main` of the program, and `zg_end`.

## The runtime

`src/runtime` holds `str`, the checked integer types, `float`, their conversions and the builtins. It is compiled into
every binary.

- `int` is a signed 64-bit number. `uint` has 64 bits, `byte` 8 and `rune` 32, all three without a sign. A result or a
  conversion that its type cannot hold raises a runtime exception, such as `int overflow` or `byte overflow`.
- `a % b` is never negative, and `a // b` is the quotient that goes with it: `a` is `(a // b) * b + a % b`. So `-7 // 2`
  is `-4`, and `7 // -2` is `-3`. A `b` of 0 raises `division by zero`. The smallest `int` `// -1` is an overflow, and
  `% -1` is always 0.
- The bits of an `int` are its two's complement. `a << n` loses the bits that it moves out, and never overflows. `a >> n`
  keeps the sign of an `int`, so it rounds down as `//` does, and moves in a 0 for the other types. Both raise
  `shift count out of range` when `n` is below 0, or not below the number of bits of the type of `a`.
- `a ** b` raises `negative exponent` when `b` is below 0, and `0 ** 0` is 1.
- `float` is the binary64 of IEEE-754, a `double` of C, and its arithmetic never raises: `1.0 / 0` is an infinity and
  `0.0 / 0` a NaN. `a / b` of two integers is `float(a) / float(b)`, so `7 / 0` is an infinity too. `float(n)` is the
  nearest `float`.
- `a // b` of two `float` is `a / b`, rounded in the direction of `//` of two integers: down when `b` is above 0, and up
  when it is below. So `-3.7 // 1` is `-4`, and `1.0 // 0.1` is 10, since `1.0 / 0.1` is. A `b` of 0 raises
  `division by zero`, a NaN `NaN is not an int`, and what an `int` cannot hold `int overflow`.
- `x ** n` of a `float` multiplies, and never calls `pow` of C, whose last digits differ between systems. Below 0, it is
  `1 / x ** -n`.
- `str(x)` of a `float` is a FLOAT, after a `-` below 0, with the fewest digits that are read as `x` again: `3.0`,
  `0.1`, `-0.0`. From `1e16` on and below `0.0001` it has an exponent, as `1.5e-7`. The others are `Inf`, `-Inf` and
  `NaN`. The runtime finds the digits with integers alone, so they are the same on every system.
- `str(x)` of an integer is `x` in decimal, but for a `rune` it is the character in UTF-8. A `rune` may hold a number
  that is no character, a surrogate or one above 0x10FFFF, and only `str(x)` raises `invalid rune`.
- `str(x)` of a `bool` is `true` or `false`, and that of a `str` is `x`.
- `str` is a run of bytes that never changes, with a count of its owners. A literal is never released.
- One rule covers ownership: each step that gives a `str` owns it, and the step that uses it takes it over. A variable
  releases its `str` when it gets another value, when its block ends, and before a `return`.
- A runtime exception says why on stderr and exits 2. A program cannot handle it yet.

The builtins are what the source of `zerg` needs and Zerg cannot express:

| Builtin                                        | What it does                                                       |
| ---------------------------------------------- | ------------------------------------------------------------------ |
| `arg(i: int) -> str`                           | an argument of the program, from 0; empty when there are fewer     |
| `program_folder() -> str`                      | the folder of the program, with its `/`; empty when not found      |
| `file_exists(folder: str, path: str) -> bool`  | a file below `folder`, by its exact case; `folder` may be empty    |
| `len(s: str) -> int`                           | the number of bytes                                                |
| `byte_at(s: str, i: int) -> int`               | one byte                                                           |
| `slice(s: str, from: int, to: int) -> str`     | the bytes from `from` up to, but not including, `to`               |
| `cc(code: str, runtime: str, out: str) -> int` | compiles C: the code of `cc`, 127 with no `cc`, -1 with no runtime |
| `fail(why: str)`                               | says why on stderr and exits 1                                     |
| `internal_error(why: str)`                     | says `internal error:` and why on stderr, and exits 3              |

## The standard library

`src/std` holds the standard library, written in Zerg. `import "io"` reads `src/std/io.zg`, and compiles it into the
program as any other module:

| Module | Function                        | What it does                                                 |
| ------ | ------------------------------- | ------------------------------------------------------------ |
| `io`   | `read_file(path: str) -> str`   | the whole file; a runtime exception when it cannot be read   |
| `io`   | `write_file(path: str, s: str)` | makes `s` the whole file; a runtime exception when it cannot |

```zerg
import "io"

fn size(path: str) -> int {
    return len(io.read_file(path))
}
```

- `make install` puts the library in `lib/zerg/std`. `zerg` looks for it as it looks for
  [the runtime](#the-call-to-the-c-compiler): in `../lib/zerg/std` and then in `../src/std`, both from its own folder, and
  never in the current one. Without a library, a program that imports none of it still compiles; any other is refused
  with `no standard library: ...`.
- Its files may call functions of the runtime that no other file can: those of `RUNTIME` in `scope.zg`, such as
  `zg_read_file`, under their names in C. In a program, `zg_read_file` is a name like any other, and is not declared.
- A new function of this kind goes into `zerg.c`, `zerg.h`, `RUNTIME` and the names that `scripts/contract` knows, and
  into the builtins of `zerg0` when it is in a module that `zerg.zg` imports, such as `io`.
- `zerg0` reads the library from `src/std`, since `zerg.zg` uses it too.

`io.write_file` changes the whole file or nothing:

- It writes to a new folder `.zerg-XXXXXX` beside the file, which only the user can open, and then renames what it wrote
  over the file. So another program sees the old file or the new one, never a part. When a step fails, it removes the
  folder before it raises. Only a signal that ends the program can leave the folder behind.
- A link stays, and the file it leads to is written, also when no file is there yet.
- A file that is there keeps its owner, its group and its permissions to read, write and execute; when it cannot keep
  them, the write raises. A new file gets the permissions that the umask leaves.
- It raises for a folder or a device, such as `/dev/null`, and for a file that the user may not write. The user must also
  be able to write to the folder of the file.
- The file is a new one for the system: another hard link to the old one keeps the old bytes, and what
  else the old one had, such as an ACL, is lost.

## The call to the C compiler

Both call `cc`, found in `PATH`. The command line is `zerg [build] <file.zg> -o <out>`, and `zerg0 -v` logs each step.

`zerg0` finds the runtime from the root of this repository, so it runs only there, and `make install` does not
install it. `make install PREFIX=<folder>` installs `zerg` in another place than `~/.local`.

`zerg` runs from any folder. It holds no path of its own, so every build of it is the same: it looks for the runtime in
`../lib/zerg`, where `make install` puts it, and then in `../src/runtime`, both from the folder of the `zerg` that runs,
after links. The builtin `program_folder` gives that folder. POSIX cannot tell which program runs, so it follows the
name `zerg` was started by, and looks a name without a `/` up in `PATH`. It never looks in the current folder, where
anyone may have put a runtime. Without a runtime `zerg` says so, and does not call `cc`.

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

### When the C compiler fails

`zerg` refuses a wrong program before it calls `cc`, so C that `cc` refuses is a bug of `zerg`. It says
`internal error: the C compiler failed on generated code`, asks for a bug report, and exits 3.

What `cc` says is about C that the user never wrote, so `zerg` hides all of it: errors, warnings and the words of the
linker. For those who work on a compiler, `ZERG_DEBUG_CC=1 zerg main.zg -o main` shows it. Any value but an empty one
does, and `make` sets it. It is a variable of the environment and not an option, so it also reaches a `zerg` that a
script runs. The builtin `cc` reads it, so it works in every program that calls `cc`.

| What happens                                                     | Exit code of `zerg` |
| ---------------------------------------------------------------- | ------------------- |
| `cc` exits with an error, from the compiler or the linker        | 3                   |
| a signal ends `cc`                                               | 3                   |
| `cc` is not in `PATH`, or exits 127, as a shell without it does  | 1                   |
| `out` cannot be written, which `zerg` finds before or after `cc` | 2                   |

`cc` gives the same exit code when it refuses the C, when the disk is full and when its own installation is broken. So
`zerg` calls each of them an internal error; `ZERG_DEBUG_CC` tells them apart. `make failures` checks this table with a
`cc` that stands in for the real one.
