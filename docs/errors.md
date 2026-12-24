---
SPDX-License-Identifier: CC-BY-SA-4.0
SPDX-FileCopyrightText: 2026 cmj
---

# The errors

English | [繁體中文](errors.zh-TW.md)

What `zerg` refuses, in which order, and what it says.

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

## The line of the source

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

## The why and the help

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

## The lexer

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
  `f`, and those of [its braces](language.md#fx). Each is found before the parser reads what is in a `{}`.
- A character starts at its `'`, or at the `b` right before it. Its problems are looked for in the order of the table.

`<byte>` is the first byte of what is refused, between single quotes:

| Byte                                                     | Shown as                                        |
| -------------------------------------------------------- | ----------------------------------------------- |
| `\` (0x5c)                                               | `'\\'`                                          |
| any other from 0x20 to 0x7e                              | itself, as `'$'`                                |
| tab, `\n`, `\r` (0x09, 0x0a, 0x0d)                       | `'\t'`, `'\n'`, `'\r'`                          |
| 0x00 to 0x08, 0x0b, 0x0c, 0x0e to 0x1f, and 0x7f to 0xff | `'\xNN'`, lower-case hex, as `'\x07'`, `'\xc3'` |

## The parser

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

## The imports

Only the text of a path tells where a module is from, and never what is on the disk:

| The path                               | The source                                               |
| -------------------------------------- | -------------------------------------------------------- |
| starts with `pkg:`                     | this package: a file below the folder of the main file   |
| otherwise, has a `.` in its first part | a remote repository, which `zerg` cannot read yet        |
| any other                              | [the standard library](language.md#the-standard-library) |

`import "pkg:a/b"` names the module `b`, and `import "pkg:a/b" as c` names it `c`. The module is the file `a/b.zg`, or
`a/b/mod.zg` when [the folder](language.md#a-folder-with-a-modzg) `a/b` has one. Each import is checked in this order:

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

## The names, the signatures and the paths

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

## The constants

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

## The types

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

## The why of every message

Each message of the tables above is followed by each `why` it can have, and by the `help` that comes with it. A part in
`[ ]` is not always there, and `...` stands for the rest of a message, or of what the user writes. `<place>` is `is on
line 3`, `is on line 3 of a/b.zg`, `is on line 3 of io of the standard library` or `is a builtin`, and `<range>` the
values of a type, such as `byte is from 0 to 255`. `<conversion>` tells how a value gets the type, and starts with
`Zerg never converts by itself`; where a `float` is not taken, it is `/ always gives a float, // of two integers an
integer, and ... // 1 rounds a float down to an int`.

### The why: the lexer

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

### The why: the parser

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

### The why: the imports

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

### The why: the names and the signatures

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

### The why: the constants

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

### The why: the types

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
