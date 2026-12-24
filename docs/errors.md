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
  `why`, so a new refusal needs a `why`, a test that shows it, and a line in a table below.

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
