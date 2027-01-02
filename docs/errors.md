---
SPDX-License-Identifier: CC-BY-SA-4.0
SPDX-FileCopyrightText: 2026 cmj
---

# The errors

English | [繁體中文](errors.zh-TW.md)

What `zerg` refuses, in which order, and what it says.

## The contract of every refusal

`zerg` refuses a program at its first error, as `file:line:col: message [code]`, where [the code](#the-codes) names
the rule. Line and column count from 1, in bytes, and only `\n` starts a line. A `\r\n` is read as a `\n`, so a
file with either line end has the same errors at the same places. Which error is the first follows from this order:

1. The lexer reads the source up to its first bad token, and stops there. A bad token is reported only when the parser
   reaches it, so an error of the parser before it wins.
2. The parser reads the tokens. It looks only at the next token, and refuses at the first one that does not fit, or at
   [a bracket that is never closed](#the-parser) before it.
3. When a whole file parses, its imports are checked in the order of the source. Then each file it imports goes
   through 1 to 3, in the same order, unless it already did.
4. After every file of the program, the checker goes through them again, and a file comes after all that it imports. In
   each it reads every signature, the name of every constant, the fields of every `struct` and the variants of every
   `enum`, in the order of the source, then looks for `main` in the main file, then for a type without a value, then
   works out each constant, and then reads each function from its first token to its last.

The main file is the one `zerg` is given. `file` is its path as it was typed; for a module it is the folder of the main
file, as it was typed, and the path of the module: `src/a/b.zg:3:5` for `zerg src/main.zg`. For `zerg test`, it is the
path from the current folder, and a file of tests goes through 1 to 4 after its module.

## The line of the source

Every refusal shows the line below its message, and marks the place with `^`:

```text
demo.zg:3:9: count is not declared [E218]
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
demo.zg:3:5: i is not mut [E220]
  |
3 |     i = i + 1
  |     ^
  why: only a variable declared with mut can change, and line 2 declares i without it
  help: declare it as mut i := ...
```

- The `why` is always there, on one line. Its reader knows neither Zerg nor `zerg`: the source and the message are
  enough to go on, for a person and for an agent.
- When other code is a part of the problem, such as the declaration of the name, the `why` has its line, and its file
  when that is another one.
- The `help` is there only when it is clear what to write, and is then code to write or a change to make. With more than
  one way to go on, as for `expected bool, found int`, there is none.
- `source.refuse` takes both, and `""` for no `help`. `make testdata` fails when a test or a cut is refused without a
  `why` or a code, so a new refusal needs a `why`, a code, a test that shows it, and a line in a table below.

## The codes

Each refusal ends its first line with the code of the rule that the source breaks:

```text
demo.zg:3:5: i is not mut [E220]
```

`zerg explain E220` prints that rule, a program that breaks it and one that does not:

```text
E220: only a variable declared with mut changes

A variable that is declared with := never changes, nor does an item or a field of it. Declare it
with mut to change it. A parameter changes only with a &mut before its type, and so does the variable
of the caller, which is a mut one too. Without it, mut x := x starts a copy that changes.

wrong:
fn main() {
    i := 0
    i = i + 1
    print i
}

right:
fn main() {
    mut i := 0
    i = i + 1
    print i
}
```

- A code is `E` and three digits. `E1xx` is for the tokens and the syntax, `E2xx` for the imports, the names and the
  declarations, `E3xx` for the types and the constants, and `E4xx` for the flow of a function, for `main` and for a test.
- A code names a rule, not a message: the text of a message may change, and its code stays. Two messages of one rule
  have one code.
- A code is never used for another rule. A rule that is gone keeps its line in the table below, as `retired`.
- `zerg explain` needs no network. It reads `<code>.txt` in `../lib/zerg/explain` or else in `../src/compiler/explain`,
  from the folder of `zerg`, and prints it. Without such a file it says
  `no refusal has the code <code>; the codes are in docs/errors.md`, and exits 1. A text that is no code of this form
  gets the same answer.
- In the file, the line `wrong:` starts the program that breaks the rule, and `right:` the one that keeps it. In both,
  a line `file: <path>` starts another file of the program, at that path from the folder of the main file. `<0xNN>`
  stands for the one byte `NN`, since a file of text cannot hold one that is no UTF-8.
- `make explain` builds both programs of each code: the first is refused with that code, and the second builds. It
  fails when a code of `src/compiler` has no file or no line below, or a file or a line has no code there.

| Code   | Rule                                                 | Messages                                         |
| ------ | ---------------------------------------------------- | ------------------------------------------------ |
| `E101` | a byte starts a token                                | `unexpected character <byte>`                    |
| `E102` | Zerg writes `and`, `or` and `not`                    | `unexpected '&&'; use 'and'`, and of `\|\|`, `!` |
| `E103` | a number ends before a letter, a digit or `_`        | `a number cannot be followed by <byte>`          |
| `E104` | the source is UTF-8                                  | `the comment is not UTF-8`, of a string, a rune  |
| `E105` | a string ends on its line                            | `the string does not end on its line`            |
| `E106` | `\n`, `\r`, `\t`, `\0`, `\\` and a quote are escapes | `the string has an unknown escape; ...`, a rune  |
| `E107` | a byte is ASCII                                      | `a byte holds only an ASCII character`           |
| `E108` | single quotes hold one character                     | `single quotes hold exactly one character`       |
| `E109` | each `{` of an f-string has its `}`                  | `this '{' has no '}'; ...`, and of `}`           |
| `E110` | a value in an f-string has no string                 | `a string cannot be inside {...}; ...`           |
| `E111` | a value in an f-string has no comment                | `a comment cannot be inside {...}`               |
| `E112` | a `{}` of an f-string holds a value                  | `this {} is empty; ...`                          |
| `E113` | the tokens follow `GRAMMAR`                          | `expected <wanted>, found <found>`               |
| `E114` | at most 100 levels                                   | `nested more than 100 levels deep`               |
| `E115` | the imports come first                               | `an import comes before every function, ...`     |
| `E116` | `mut` is only in a function                          | `mut is only for a variable of a function; ...`  |
| `E117` | a constant starts with `const`                       | `a constant needs const; ...`                    |
| `E118` | a `pub import` has no `as`                           | `pub import keeps the name of the module; ...`   |
| `E119` | `const` is only outside a function                   | `const is only for a constant of a file, ...`    |
| `E120` | a struct is created only as a whole value            | `<name>{...} is always a whole value; ...`       |
| `E121` | each bracket is closed                               | `this '(' has no ')'`, and of `[` and `{`        |
| `E201` | only a `mod.zg` has a `pub import`                   | `only a mod.zg makes a module public; ...`       |
| `E202` | a path is never relative                             | `a path is never relative; ...`                  |
| `E203` | a remote repository is not supported yet             | `a module of a remote repository is not ...`     |
| `E204` | a path without `pkg:` is in the standard library     | `the standard library has no such module; ...`   |
| `E205` | each part of a path is a name                        | `<part> is a keyword, not a name`, `a path ...`  |
| `E206` | no file imports the `mod.zg` of the package          | `the mod.zg beside the main file is ...`         |
| `E207` | a folder with a `mod.zg` is imported by its own path | `mod.zg is the module of its folder; ...`        |
| `E208` | a folder with a `mod.zg` is closed                   | `only the files in <folder> can import ...`      |
| `E209` | the path names a file, in its exact case             | `there is no file <file>, in this exact case`    |
| `E210` | a path names one file                                | `<file> and <file> are the same module; ...`     |
| `E211` | the imports form no cycle                            | `the imports form a cycle: ...`                  |
| `E212` | a file imports a module once                         | `<file> is already imported`                     |
| `E213` | no name takes the place of a builtin or a type       | `<name> is a builtin`, `<name> is a type; ...`   |
| `E214` | a name is declared once in its place                 | `<name> is already declared`, `... a module`     |
| `E215` | each field and each variant has a name of its own    | `<name> is already a field`, `... a variant`     |
| `E216` | a variable never hides a definition, module or type  | `<name> is already a function`, and the others   |
| `E217` | no new variable hides a `mut` variable               | `<name> is already a mut variable; ...`          |
| `E218` | a name is declared before it is used                 | `<name> is not declared`                         |
| `E219` | a type is a type of Zerg or of the file              | `<name> is not a type`                           |
| `E220` | only a variable declared with `mut` changes          | `<name> is not mut`                              |
| `E221` | a constant and a variant never change                | `<name> is a constant, and never changes`        |
| `E222` | a function is only called                            | `<name> is a function, not a value`              |
| `E223` | a module is used through its functions and constants | `<name> is a module; ...`                        |
| `E224` | only a function is called                            | `<name> is not a function`                       |
| `E225` | a module is imported before it is used               | `<name> is not an imported module`               |
| `E226` | another file uses only what is `pub`                 | `<name> is private; write pub before ...`        |
| `E227` | a module gives another file only its `pub import`    | `<file> has no public module <name>`             |
| `E228` | `main` is called by no file                          | `main cannot be called from another file`        |
| `E229` | a module has the names that its own file defines     | `<file> has no function <name>`, and the others  |
| `E230` | a variant is a value, and its `enum` the type        | `<name> is a variant, not a type`                |
| `E231` | only a struct is created with `{ }`                  | `<name> is not a struct`                         |
| `E232` | a value of an `enum` is one of its variants          | `<name> is an enum, not a value`, and others     |
| `E233` | a value of a struct is written with `{ }`            | `<name> is a struct, not a value`, and one       |
| `E234` | an `enum` has the variants of its definition         | `<enum> has no variant <name>`                   |
| `E235` | a `.` after any value names a field of its struct    | `<name> has no field <field>`                    |
| `E236` | each field gets one value                            | `the field <field> already has a value`          |
| `E237` | the fields come in the order of the definition       | `the field <field> comes before <field>`         |
| `E238` | a struct is created with every field                 | `the field <field> of <name> has no value`       |
| `E239` | a struct with a private field is made in its file    | `only <file> can create a <name>`                |
| `E240` | a variant gets one value for each of its types       | `values of <name>: expected <count>, ...`        |
| `E241` | a variant without types has no `( )`                 | `<name> holds no value; write it without ( )`    |
| `E242` | a case is a constant, not a variable                 | `<name> is a variable; ...`                      |
| `E243` | a case is a constant or a variant, not a function    | `<name> is a function; a case takes only ...`    |
| `E244` | a case with a `\|` takes no value out                | `a case with a '\|' takes no value out; ...`     |
| `E245` | no file imports a file of tests                      | `<file> holds tests, which no file imports`      |
| `E301` | a value has the type that its place needs            | `expected <type>, found <type>`                  |
| `E302` | an operator takes only its types                     | `<operator> cannot take <type> and <type>`       |
| `E303` | an operator on bits takes no `bool`                  | `<operator> cannot take bool; use <keywords>`    |
| `E304` | a call has one argument for each parameter           | `arguments of <name>: expected <count>, ...`     |
| `E305` | a call without a result is no value                  | `<name> returns nothing`                         |
| `E306` | a number fits its type                               | `the number is too large for <type>`, too small  |
| `E307` | a conversion takes a number, and `str(x)` any value  | `<type> cannot take <type>`, and the others      |
| `E308` | there is no `bool(x)`                                | `there is no bool(x); ...`                       |
| `E309` | a `match` takes no `float`, struct, `object` or list | `match cannot take <type>; ...`                  |
| `E310` | only a list has items                                | `<type> has no items; only a list does`          |
| `E311` | a `for` goes through a list or a `str`               | `a for goes through a list or a str, ...`        |
| `E312` | an empty list has a known type                       | `the type of [] is not known`                    |
| `E313` | a type has only its own functions                    | `<type> has no function <name>`                  |
| `E314` | a function of a list changes only a variable         | `<name> changes only the list of a variable`     |
| `E315` | a result is never dropped                            | `the result of <name> is not used`               |
| `E316` | a value of each type can be created                  | `no <name> can ever be created: ...`             |
| `E317` | a constant is a number, a `bool` or a `str`          | `a constant cannot be or use a list`, and two    |
| `E318` | a constant calls no function                         | `a constant cannot call a function`              |
| `E319` | the constants form no cycle                          | `the constants form a cycle: ...`                |
| `E320` | a constant computes with no `float`                  | `a constant cannot compute with float; ...`      |
| `E321` | a constant raises no exception                       | `int overflow`, `division by zero`, and others   |
| `E322` | a `&mut` parameter takes a variable or a part of one | `a &mut parameter takes only a variable ...`     |
| `E323` | a call gives a variable to one `&mut` parameter      | `<name> is already given to a &mut ...`          |
| `E401` | a program has a `main`                               | `the program has no main`                        |
| `E402` | `main` is not `pub`                                  | `main cannot be pub`                             |
| `E403` | `main` takes no parameters                           | `main takes no parameters`                       |
| `E404` | `main` returns nothing                               | `main returns nothing`                           |
| `E405` | a function with a result returns on each path        | `<name> can end without a return`                |
| `E406` | each statement and each case can be reached          | `this is never reached`                          |
| `E407` | a `match` on an `enum` covers every variant          | `the match has no case for <name>, ...`          |
| `E408` | each value has one case                              | `this value already has a case`                  |
| `E409` | `break` and `continue` are in a loop                 | `<keyword> is outside every loop`                |
| `E410` | a function without a result returns no value         | `this function returns nothing`                  |
| `E411` | a function with a result returns a value             | `this return has no value`                       |
| `E412` | a test takes no parameters                           | `a test takes no parameters`                     |
| `E413` | a test returns nothing                               | `a test returns nothing`                         |
| `E414` | a range of a case holds a value                      | `this range is empty`                            |

## The lexer

| Message                                                 | At        | When                               |
| ------------------------------------------------------- | --------- | ---------------------------------- |
| `unexpected character <byte>`                           | the byte  | a byte that starts no token        |
| `unexpected '<operator>'; use '<keyword>'`              | it        | `&&`, `\|\|` or `!` not before `=` |
| `a number cannot be followed by <byte>`                 | the byte  | `[A-Za-z0-9_]` after a number      |
| `a number cannot be followed by <byte>; write <number>` | the byte  | `1e+5`, `1E5` or `0XFF`            |
| `the comment is not UTF-8`                              | its `#`   | not UTF-8, up to `\n`, `\r` or EOF |
| `the string does not end on its line`                   | its `"`   | `\n`, `\r` or EOF before its end   |
| `the string has an unknown escape; ...`                 | its `"`   | anything else, or EOF, after a `\` |
| `the string is not UTF-8`                               | its `"`   | it ends, and is not UTF-8          |
| `the character has an unknown escape; ...`              | its start | anything else, or EOF, after a `\` |
| `the character is not UTF-8`                            | its start | no character after the `'`         |
| `a byte holds only an ASCII character`                  | its `b`   | a character above 0x7f in a BYTE   |
| `single quotes hold exactly one character`              | its start | not one, or no `'` after it        |

- A `\r` without a `\n` after it starts no token, also where it ends a comment. `!=` is an operator, and so is a
  single `&` or `|`.
- `0` is a whole INT, so `01` is refused at the `1`, and `0x` without a digit in hex, or `0X`, at the `x`. The INT
  before the byte is a token, and the parser may refuse it first.
- What does not fit a FLOAT is no part of it: `1e+9` and `1E9` are refused at the letter, and `1.` at the `.`, by the
  parser.
- `<number>` is the whole number as Zerg writes it: `1e5` for `1e+5` and `1E5`, `1e-5` for `1E-5`, and `0xFF` for
  `0XFF`. When that is still no number, as for `1E` or `0XG`, the message ends after `<byte>`.
- A string is read from left to right and its first problem wins, so only a string that ends is checked for UTF-8. The
  problems of a character are looked for in the order of the table.
- The message of an unknown escape ends with all that exist: `only \n, \r, \t, \0, \" and \\ exist` for a string, and
  `only \n, \r, \t, \0, \' and \\ exist` for a character.
- An f-string is one token, and has the messages of a string, at its `f`. Those of its braces are below.

`<byte>` is the first byte of what is refused, between single quotes:

| Byte                                                     | Shown as                                        |
| -------------------------------------------------------- | ----------------------------------------------- |
| `\` (0x5c)                                               | `'\\'`                                          |
| any other from 0x20 to 0x7e                              | itself, as `'$'`                                |
| tab, `\n`, `\r` (0x09, 0x0a, 0x0d)                       | `'\t'`, `'\n'`, `'\r'`                          |
| 0x00 to 0x08, 0x0b, 0x0c, 0x0e to 0x1f, and 0x7f to 0xff | `'\xNN'`, lower-case hex, as `'\x07'`, `'\xc3'` |

| Message                                                 | At      | When                                         |
| ------------------------------------------------------- | ------- | -------------------------------------------- |
| `this '{' has no '}'; ...`                              | the `{` | the end of the line or a `{` before its `}`  |
| `this '}' has no '{'; ...`                              | the `}` | a single `}` in the text                     |
| `a string cannot be inside {...}; give it a name first` | the `"` | a `"` in a `{}`, and a `}` later on the line |
| `a comment cannot be inside {...}`                      | the `#` | a `#` in a `{}`, and a `}` later on the line |
| `this {} is empty; ...`                                 | the `{` | nothing, or only spaces, in a `{}`           |

The parser finds the last one, and the lexer the others. Without a `}` later on the line, a `"` or a `#` in a `{}` means
that the `{` has no `}`. An error in the expression is where the expression has it.

## The parser

Each refusal is `expected <wanted>, found <found>`, at the first byte of the found token. When that token is bad, its
message of the lexer is given instead. `<found>` is the text of a NAME, an INT or a FLOAT, `a string`, `an f-string`,
`a rune`, `a byte`, `the end of the line`, `the end of the file`, or a keyword or an operator in single quotes, as
`'fn'` or `':='`. `_` is a keyword.

A NEWLINE is at the first `\n` of line breaks with only spaces and comments between them. A file that does not end
with `\n` has one at its end, at the offset of the EOF. A line break inside a `( )` or a `[ ]` is none.

| `<wanted>`                        | Rule                               | Where                                      |
| --------------------------------- | ---------------------------------- | ------------------------------------------ |
| `a function, a constant ...`      | `head`, `body`                     | after the imports or a definition          |
| `'fn', 'const', ...`              | `definition`                       | after `pub`                                |
| `the end of the line`             | `head`, `body`, `block`            | after an import, a definition, a statement |
| `the end of the line`             | `enum`                             | after its `{` or a variant                 |
| `a string`                        | `import_stmt`, `pub_import`        | after `import`                             |
| `a name`                          | `import_stmt`, `indexed`           | after `as`, or after a `.`                 |
| `a name`                          | `primary_expr`, `operand`          | after a `.`                                |
| `a name`                          | `function`, `constant`             | the name of a definition                   |
| `a name`                          | `struct`, `enum`                   | the name of a definition                   |
| `a name`                          | `param`, `type`                    | a parameter, a type, also of a variant     |
| `'mut'`                           | `param`                            | after the `&` of a parameter               |
| `a name`                          | `field`, `fields`                  | a field                                    |
| `a name`                          | `list_for`                         | after the `for` inside a list              |
| `'in'`                            | `list_for`                         | after that name                            |
| `'('`                             | `function`                         | after the name of a function               |
| `':'`                             | `param`, `field`, `fields`         | after the name of a parameter or a field   |
| `')'`                             | `function`, `operand`, `call_args` | after parameters, `(` expr, or arguments   |
| `')'`                             | `variant`, `takes`                 | after a type, or a name in a case          |
| `'{'`                             | `block`                            | after a signature, a condition, or `else`  |
| `'{'`                             | `match_stmt`                       | after the value of a `match`               |
| `'{'`                             | `struct`, `enum`, `value`          | after the name of a type, or `object`      |
| `'}'`                             | `block`                            | after `{` with no line break               |
| `'}'`                             | `struct`, `fields`, `value`        | after a field, or the `{` of `object{}`    |
| `'}'`                             | FSTR                               | after the value in a `{}` of an f-string   |
| `':='`                            | `constant`                         | after `const` and a name                   |
| `':='`                            | `drop_stmt`                        | after a `_` that starts a statement        |
| `':=' or ':'`                     | `mut_stmt`                         | after `mut` and a name                     |
| `':=', ':', '=', '.', '[' or '('` | `name_stmt`                        | after the name that starts a statement     |
| `'='`                             | `declare`                          | after the type of a variable               |
| `'=' or '.'`                      | `indexed`                          | after an index at the start of a statement |
| `'=' or '('`                      | `change`                           | after a name with a `.` at the start       |
| `a field or '}'`                  | `struct`                           | the file ends in a `struct`                |
| `'['`                             | `type`                             | after `list`                               |
| `']'`                             | `type`, `list`, `index`            | after a type, an index, or what a list has |
| `a variant`                       | `enum`                             | the first line of an `enum`                |
| `a variant or '}'`                | `enum`                             | the start of any other line of an `enum`   |
| `a statement or '}'`              | `stmt`                             | at the start of a line in a block          |
| `a value`                         | `operand`                          | where an operand starts                    |
| `a case`                          | `match_stmt`                       | the first line of a `match`                |
| `a case or '}'`                   | `match_stmt`                       | the start of any other line of a `match`   |
| `a value of a case`               | `case_value`                       | after a `\|` in a case                     |
| `a name or '_'`                   | `taken`                            | in the `( )` of a variant in a case        |
| `an integer`                      | `bound`                            | after the `-` in a case                    |
| `an integer, a rune or a byte`    | `case_value`                       | after the `..` or the `..=` in a case      |
| `'=>'`                            | `match_case`                       | after the values or condition of a case    |
| `a statement or '{'`              | `match_case`                       | after `=>`                                 |

Each of these has a `why` of its own:

| In the source                          | `<wanted>`            | At                     |
| -------------------------------------- | --------------------- | ---------------------- |
| `} else if b {`                        | `'{'`                 | the `if`; write `elif` |
| `} elif b {` after an `else`           | `the end of the line` | the `elif`             |
| `} elif b {` after a `for`             | `the end of the line` | the `elif`             |
| `elif b {` at the start of a line      | `a statement or '}'`  | the `elif`             |
| `elif := 1`, as the name of a variable | `a statement or '}'`  | the `elif`             |
| a `&` before a type of no parameter    | `a name`              | the `&`                |
| `f(&mut n)`                            | `a value`             | the `&`                |

An `in` is refused where a condition or a statement ends, unless it follows a `for` and one name alone. A second `for`
or `if` in a list is refused where its `]` has to be. A range is no value, so a `..` in any other place is refused where
the value before it ends.

`this '(' has no ')'` is at a `(`, a `[` or the `{` that creates a `struct`, when the bracket around it, its block or the
file ends first. The line breaks after such a bracket are NEWLINEs, so the parser stops where its line ends, or at a
later line of a `fields`: at the EOF, or at a line that starts as a statement does, with a keyword such as `print`, or
with a NAME before a `:=`, or after a value also before a `(`, a `.` or a `[`. A `}` always ends the `fields`, also one
that was meant for the block. A token that does not fit on the line of the bracket itself is refused as any other.

`an import comes before every function, constant, struct and enum` is at an `import` after a definition, also at one
with a `pub` before it. `pub import keeps the name of the module; write it without as` is at the `as`.

Three refusals say what to write instead, each at the token that does not fit:

| Message                                             | At          | When                                           |
| --------------------------------------------------- | ----------- | ---------------------------------------------- |
| `a constant needs const; write const <name> := ...` | the name    | a name and `:=` or `:`, outside every function |
| `mut is only for a variable of a function; ...`     | the `mut`   | outside every function                         |
| `const is only for a constant of a file, ...`       | the `const` | at the start of a line in a block              |

The first two are refused after `pub` too.

`nested more than 100 levels deep` keeps the stack of `zerg` and of the C compiler small:

- A level is a block, an expression (the value of a statement or a field, a condition, an argument, an item, an index,
  or one in parentheses or in a `{}`), one `not`, one `-` or `~` with one side, or one `**`, whose level holds its
  right side. Each `list` of a type is one too.
- Each function and each constant starts at 0. A `match` is as deep as an `if`, and the statement after a `=>` counts as
  one in a block. An `elif` is one level deeper than the `if` or the `elif` before it, as an `if` in an `else` is.
- The 101st level is refused before its first token is read, so this error wins over any other at that token. It is at
  the first token of the expression, or at the `list`, the `not`, the `-`, the `~` or the `**`, and never at a block:
  a condition at the same level comes before it.

## The imports

The text of a path alone tells [where a module is from](language.md#the-modules). Each import is checked in this order:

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
  for `io`. `<folder>` is the outermost folder that is closed to the file, since that is what the file can import.
- The name is the one after `as`, or else the path. In a `pub import` the last three end with
  `rename its file, since pub import keeps the name`.

## The names, the signatures and the paths

A syntax error or a wrong import anywhere comes before every error below. Each signature is checked in this order, and
one signature is done before the next. Of a constant, only the first three are checked here:

| Message                      | At                  | When                                  |
| ---------------------------- | ------------------- | ------------------------------------- |
| `<name> is a builtin`        | the defined name    | it is the name of a builtin or a type |
| `<name> is already a module` | the defined name    | an import of the file has the name    |
| `<name> is already declared` | the defined name    | a definition before it has the name   |
| `<name> is not a type`       | the type            | no type of the file; result last      |
| `main cannot be pub`         | the `pub`           | `pub fn main`, in any file            |
| `main takes no parameters`   | the first parameter | `main` has one                        |
| `main returns nothing`       | the type            | `main` has a result                   |

After every signature of the main file, `the program has no main` is at 1:1. Then come [the constants](#the-constants).
Then each function is checked in the order of its source, its parameters first:

| Message                                   | At                  | When                                            |
| ----------------------------------------- | ------------------- | ----------------------------------------------- |
| `<name> is already a function`            | the declared name   | a function or a builtin has the name            |
| `<name> is already a type`                | the declared name   | it is the name of a type, such as `str`         |
| `<name> is already a constant`            | the declared name   | a constant of the file has the name             |
| `<name> is already a struct`              | the declared name   | a `struct` of the file has the name             |
| `<name> is already an enum`               | the declared name   | an `enum` of the file has the name              |
| `<name> is already a module`              | the declared name   | an import of the file has the name              |
| `<name> is already declared`              | the declared name   | a parameter before it has the name              |
| `<name> is already a mut variable; ...`   | the declared name   | a `mut` variable or a `&mut` parameter has it   |
| `<name> is not a type`                    | the type            | the type of a variable is not one of the types  |
| `<name> is not declared`                  | the used name       | no function, constant or variable has the name  |
| `<name> is a function, not a value`       | the used name       | a function without `(` after it, or assigned to |
| `<name> is a module; ...`                 | the used name       | a module without `.` after it                   |
| `<name> is not a function`                | the used name       | a variable or a constant with `(` after it      |
| `<name> is a constant, and never changes` | the used name       | assigned to                                     |
| `<name> is a variant, and never changes`  | the variant         | assigned to                                     |
| `<name> is not mut`                       | the used name       | it, a part of it or its list would change       |
| `this is never reached`                   | the statement       | the statement before it ends every path         |
| `this is never reached`                   | the case            | a `_` without a condition is before it          |
| `<name> is a variable; ...`               | the used name       | a variable as the value of a case               |
| `this value already has a case`           | the value           | a case before it, or this one, has the value    |
| `this range is empty`                     | the first bound     | no integer is in the range of a case            |
| `<keyword> is outside every loop`         | the keyword         | a `break` or a `continue` without a `for`       |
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
- Only a `return` without an `if`, an `if` whose two blocks return, or a `match` whose cases all return and cover every
  value ends a path: a loop may run no time. Inside a loop, a `break` or a `continue` ends a path as a `return` does.

## The structs and the enums

The names and the fields of each `struct`, and the variants of each `enum`, are checked with the signatures, in the
order of the source:

| Message                                        | At          | When                             |
| ---------------------------------------------- | ----------- | -------------------------------- |
| `<name> is already a field`                    | the field   | a field before it has the name   |
| `<name> is already a variant`                  | the variant | a variant before it has the name |
| `no <name> can ever be created: <name> -> ...` | the type    | after the check for `main`       |

A type `b.P` of another file has the errors of [a name of a module](#the-names-the-signatures-and-the-paths), and these:

| Message                                                 | At          | When                       |
| ------------------------------------------------------- | ----------- | -------------------------- |
| `b.P is private; write pub before its struct in <file>` | the `P`     | the `struct` is not `pub`  |
| `b.P is private; write pub before its enum in <file>`   | the `P`     | the `enum` is not `pub`    |
| `<file> has no type P`                                  | the `P`     | there is none              |
| `<name> is a variant, not a type`                       | the variant | a variant in place of both |

In a function, `<name>{...}` is a value that is created:

| Message                                       | At                  | When                                  |
| --------------------------------------------- | ------------------- | ------------------------------------- |
| `<name>{...} is always a whole value; ...`    | the name            | it is no whole value ¹                |
| `a constant cannot be or use a struct`        | the name            | in the value of a constant            |
| `<name> is not a struct`                      | the name            | no `struct` of this file has the name |
| `<name> is a struct, not a function; ...`     | the name            | a `(` after it                        |
| `<name> is a struct, not a value`             | the name            | neither `{` nor `(` after it          |
| `<name> has no field <field>`                 | the field           | the type has no such field            |
| `the field <field> already has a value`       | the field           | it is given twice                     |
| `the field <field> comes before <field>`      | the field           | not in the order of the definition    |
| `the field <field> of <name> has no value`    | the next field, `}` | it is left out                        |
| `only <file> can create a <name>`             | the name            | of another file, with a private field |
| `the field <field> of <name> is private; ...` | the field           | read or changed in another file       |

¹ [Where a value is created](language.md#where-a-value-is-created). An item of a list is a whole value; an index is
none. The parser finds it, before any other error here.

The fields are checked one by one, each name before its value.

A variant `Shape.Rect`, or `b.Shape.Rect` of another file, has these errors, where it is created and in a case:

| Message                                             | At          | When                                      |
| --------------------------------------------------- | ----------- | ----------------------------------------- |
| `<enum> has no variant <name>`                      | the variant | there is none                             |
| `values of <name>: expected <count>, found <count>` | the variant | not one value for each type               |
| `<name> holds no value; write it without ( )`       | the variant | `( )` after a variant without values      |
| `<name> has no field <field>`                       | the field   | a `.` after a variant, or after its value |
| `<name> is an enum, not a value; ...`               | the `enum`  | without a variant after it                |
| `<name> is an enum, not a function; ...`            | the `enum`  | a `(` after it                            |
| `<name> is an enum, not a struct`                   | the `enum`  | a `{` after it                            |
| `a constant cannot be or use an enum`               | the variant | in the value of a constant                |

And these are only for a `match` on an `enum`:

| Message                                       | At          | When                                             |
| --------------------------------------------- | ----------- | ------------------------------------------------ |
| `the match has no case for <name>, ...`       | the `match` | after its cases, with each variant that has none |
| `a case with a '\|' takes no value out; ...`  | the name    | a name in the `( )` of such a case               |
| `<name> is already declared`                  | the name    | the same name twice in one case                  |
| `<name> is already a mut variable; give ...`  | the name    | a `mut` variable that is in scope has the name   |
| `<name> is a function; a case takes only ...` | the name    | a function of a module in place of a variant     |

## The constants

[The constants](language.md#the-constants) are worked out in the order of the source, but one that uses others comes
after them. In the value of a constant, from left to right:

| Message                                               | At                  | When                               |
| ----------------------------------------------------- | ------------------- | ---------------------------------- |
| `a constant cannot call a function`                   | the function's name | a call that is no conversion       |
| `the constants form a cycle: <name> -> ... -> <name>` | the used name       | it is, or waits for, this constant |

`a constant cannot be or use a list` is at the `[`.

Then its names and its types are checked, as below. At last it is worked out, and what would raise an exception in the
program is refused with the same words, such as `int overflow` or `division by zero`, at the operator or at the type's
name of the conversion. Only the sides of `and` and `or` that the program would run are worked out, but all are checked.

`a constant cannot compute with float; ...` is at the operator, at the `str` of `str(x)`, or at the value in an f-string.

## The types

These checks run between those of the names, as the source is read. `<type>` is `int`, `uint`, `byte`, `rune`,
`float`, `bool`, `str`, `object`, a `struct` or an `enum`, which has the path of its module when that is another file,
as `a/b.P`, or a list of one of them, as `list[int]`. It is `list[]` for an empty list that has no type yet:

| Message                                                | At                  | When                                 |
| ------------------------------------------------------ | ------------------- | ------------------------------------ |
| `expected <type>, found <type>`                        | the expression      | not the type its place needs         |
| `<operator> cannot take <type> and <type>`             | the operator        | sides differ, or a type not taken    |
| `<operator> cannot take <type>`                        | the operator        | `~` or a shift of a `str`; a `float` |
| `<operator> cannot take bool; use <keywords>`          | the operator        | an operator on bits beside a `bool`  |
| `arguments of <name>: expected <count>, found <count>` | the function's name | not one argument for each parameter  |
| `<name> returns nothing`                               | the function's name | a call without a result, as a value  |
| `the number is too large for <type>`                   | the number          | above the largest value of the type  |
| `the number is too small for float`                    | the number          | not 0, but it would become 0         |
| `the number is too small for int`                      | the number          | below the smallest `int`, with a `-` |
| `<type> cannot take <type>`                            | the type's name     | of a `str`, or a type with values    |
| `<type> cannot take float; round it down ...`          | the type's name     | an integer type of a `float`         |
| `<type> cannot take bool; choose the value with an if` | the type's name     | a conversion of a `bool` to a number |
| `there is no bool(x); compare instead, as in x != 0`   | the `bool`          | `bool` with `(` after it             |
| `this function returns nothing`                        | the `return`        | it has a value, the function none    |
| `this return has no value`                             | the `return`        | the function has a result            |
| `match cannot take float; ...`                         | the `match`         | its value is a `float`               |
| `match cannot take <type>; ...`                        | the `match`         | of a `struct`, an `object` or a list |
| `<type> has no items; only a list does`                | the `[`             | an index after any other type        |
| `a for goes through a list or a str, not <type>`       | the expression      | any other type after an `in`         |
| `the type of [] is not known`                          | the `[`             | nothing gives an empty list a type   |
| `<type> has no function <name>`                        | the function's name | after a variable, or a part of it    |
| `<name> changes only the list of a variable`           | the function's name | after an item of any other value     |
| `the result of <name> is not used`                     | the function's name | a call with a result, as a statement |
| `a &mut parameter takes only a variable, ...`          | the argument        | no variable, or field or item of one |
| `<name> is already given to a &mut ...`                | the argument        | one before it has the same variable  |

- Two parts of one variable are the same variable for a `&mut` parameter, so `swap(p.x, p.y)` is refused, as
  `swap(n, n)` is.
- A place needs a type: a condition, also that of an `assert`, and each side of `and`, `or` and `not`, a `bool`; an
  argument that of its parameter; an assignment that of its variable; a declaration with a type that type; a `return`
  that of the result; an index an `int`; an item of a list the type of those before it.
- [The operators](language.md#the-operators) tell what each one takes. The `..` and the `..=` of a `for` are refused as
  an operator is. Beside a `bool`, the message for an operator on
  bits names what Zerg writes instead: `'and'` for `&`, `'or'` for `|`, `'not'` for `~`, and all three for a shift or a
  `^`. A `bool` is looked for before anything else is wrong with the two sides, and then, also for `%`, a `float`.
- A number is checked as soon as its type is known, so in `256 + b` that is after `b` is read. For an `int`, a `-` right
  before the number is checked with it, unless a `**` follows.
- A number is too large for `float` from `1.7976931348623158e308` on, and in hex where it is for `uint`. It is too small
  below `2.5e-324`.
- The place of an expression is its first token after any `(`, so `(1) + 2` is at the `1`. For a `-` or a `not`, a wrong
  type is at its side.

The order of the checks in one statement:

| What                  | Is checked in this order                                                                   |
| --------------------- | ------------------------------------------------------------------------------------------ |
| `and`, `or`           | each side, before the next one is read                                                     |
| any other operator    | both sides, after both are read                                                            |
| a call                | its name, the number of its arguments, then each argument from left to right               |
| a `&mut` argument     | that it is a variable, or a field or an item of one, then as below                         |
| a list's function     | the variable, each index, that the list has it, that the variable is `mut`, then as a call |
| a conversion          | the number of its arguments, the argument, then its type                                   |
| a call as a statement | the whole call, then that it has no result                                                 |
| a list                | each item and its type, before the next one is read                                        |
| a list comprehension  | the list after `in`, its type, the name, the item before `for`, then the condition         |
| an index              | the value before it, that it is a list, then the index                                     |
| a declaration         | its type when it has one, the value, the type of the value, then the name                  |
| an assignment         | its variable, that it is `mut`, each field and index, the value, then the type             |
| a `return`            | that it has a value only for a result, the value, its type, then the condition of its `if` |
| an `if`, a `for`      | the condition, then the block                                                              |
| an `assert`           | the condition, then its type                                                               |
| a `for x in xs`       | the list, its type, the name, then the block                                               |
| a `for i in a..b`     | both bounds, that they have one integer type, the name, then the block                     |
| a `match`             | its value, then each case as below; then that an `enum` is covered                         |

A `&mut` argument that is a variable, or a field or an item of one, is checked in the order: that the variable is `mut`,
that no `&mut` argument before it has the same variable, each field and index, its type. Any other argument is checked
as an expression, and then refused.

A case is checked in the order: that it can be reached, its values, its condition, its statements. Of a range, each
bound is checked as a value, and then that the range is not empty.
