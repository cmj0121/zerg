---
SPDX-License-Identifier: CC-BY-SA-4.0
SPDX-FileCopyrightText: 2026 cmj
---

# The style of Zerg

English | [繁體中文](format.zh-TW.md)

`zerg fmt` writes each file in the one style of Zerg, so that nobody has to choose or argue about one. No option and no
comment changes it.

```sh
zerg fmt main.zg lexer.zg
zerg fmt --check main.zg lexer.zg    # change nothing, only tell
```

## The style

| What                       | Style                                                                                 |
| -------------------------- | ------------------------------------------------------------------------------------- |
| Indent                     | one tab for each block around the line                                                |
| A line inside brackets     | one tab more than the line of its `(`, `[` or `{`; the closing one is as deep as that |
| Spaces                     | one on both sides of an operator, one after `,` and `:`, none inside `( )` and `[ ]`  |
| An empty block             | `{}`                                                                                  |
| Between functions          | exactly one empty line                                                                |
| Empty lines in a block     | kept, many in a row become one; none at the start or the end of a block               |
| A comment on its own line  | the indent of the block it is in                                                      |
| A comment after code       | two spaces before it, and not lined up with other lines                               |
| The end of the file        | exactly one line end                                                                  |
| A line end                 | `\n`, also for a line that ended with `\r\n`                                          |
| A `( )` that is not needed | removed: one around a `( )`, a whole expression, or one name or value                 |

Here a tab is shown as four spaces:

```zerg
import "io"

const LIMIT := 9

# Prints the first numbers.
fn main() {
    mut i := 0
    for i < LIMIT {
        print -i * 2  # a value of any type
    }
    p := Point{x: 1, y: f(2)}
    if p.x == 1 {}
}
```

### Spaces

Between two tokens of a line there is one space, but none:

- after `(`, `[` and `.`, and before `)`, `]`, `,`, `:` and `.`;
- around the `..` and the `..=` of a range, as in `0..n`;
- after a `-` or a `~` with one side: one that follows no name, value, `)`, `]` or `}`;
- between the `&` and the `mut` of a parameter, as in `x: &mut int`;
- before a `(` after a name, which is a call, and before a `[` after a name, a value, `)`, `]` or `list`;
- around the `{` and the `}` of a struct that is created, as in `Point{x: 1}`, and inside `{}`.

The `{` of a block has a space before it. A `{` is a block when it follows the `=>` of a case, or when it is outside
`( )`, `[ ]` and every other `{` of its statement, in a statement or a definition that starts with `fn`, `pub`, `struct`,
`enum`, `if`, `for`, `match` or `}`. Any other `{` creates a struct.

### Lines

- A line keeps its tokens: `zerg fmt` never splits a line, and joins none. Only a block with nothing in it becomes `{}`
  on the line that opens it.
- An `elif` and an `else` are on the line of the `}` before them, as in `} elif b {`: the syntax has them nowhere else.
- Inside the `( )`, the `[ ]` or the `{ }` of a `struct` that [goes on over more lines](language.md#the-lines), each line
  is one tab deeper than the line of the bracket around it, also when that line opens more than one. A line that starts
  with the closing bracket is as deep as the line that opens it. Empty lines are kept there as in a block.
- An empty line at the start of the file, and more than one in a row, are removed.
- A function has one empty line before and after it, unless it starts or ends the file. The comments right above it
  belong to it, so the empty line goes above them.
- A comment loses the spaces at the end of its line; its text stays as it is.

### Imports

The imports are in three groups, in this order, with one empty line between two groups and none inside a group:

```zerg
import "strings"

import "github.com/cmj0121/zloc/text"

import "pkg:lexer"
import "pkg:parser"
```

- The groups are [the sources of a module](language.md#the-modules): the standard library, the remote repositories and
  `pkg:`. A `pub import` goes in the group of its path.
- In a group the imports are in the order of their paths, byte by byte.
- The comments right above an import move with it, and so does a comment after it. Between two imports, each comment
  goes with the import after it.
- The comments that start the file, such as its license, stay where they are.

An import runs nothing, so their order changes no behaviour.

### Parentheses

A `( )` that groups is removed when it is not needed:

| Before           | After          |
| ---------------- | -------------- |
| `((a + b)) - c`  | `(a + b) - c`  |
| `if (a == b) {`  | `if a == b {`  |
| `x := (a + b)`   | `x := a + b`   |
| `f((a), (1))`    | `f(a, 1)`      |
| `(a and b) or c` | stays the same |

- A `( )` goes when it is right around another `( )`, around one name or value, or around a whole expression.
- An expression is whole when no operator is right before or after its `( )`. Before it there is a `:=`, a `=`, an
  `if`, an `elif`, a `for`, an `in`, a `match`, a `return`, a `print`, a `(`, a `,`, a `[` or a `:`, and after it the
  end of the line, a `{`, a `,`, a `)`, a `]`, a `}`, an `if`, a `=>` or a `for`.
- A `( )` with a line end in it stays, since the expression goes on over that line only inside of it.
- Any other `( )` stays, also when the meaning would not change without it, since it groups a part to read.
- The `( )` of a call is never removed: a `(` right after a name is a call.

## What zerg fmt does

1. It reads every file and checks its syntax. A file that breaks it is refused as `zerg` refuses it, with
   [the line of the source](errors.md#the-line-of-the-source), and no file changes. A wrong type is not a syntax
   error, so such a file is formatted.
2. It formats each file. Its tokens and comments are the same before and after, but for the line end inside an empty
   block, the order of the imports and the `( )` it removes; when they are not, it is an internal error.
3. It writes a file only when its text changes, as a whole or not at all, as `io.write_file` does.

Formatting a formatted file changes nothing. The exit codes are those of `zerg`: 1 for a refused file, 2 for a file that
cannot be read or written, and 3 for an internal error.

Vim and Neovim [run it on save](../editors/vim/README.md).

## zerg fmt --check

`zerg fmt --check` changes no file: it only tells which files `zerg fmt` would change. CI checks `src/compiler` with it.

```sh
zerg fmt --check src/compiler/*.zg
```

When every file is formatted, it says nothing and exits 0. Else it prints each file that is not, one per line, then the
command that formats them on stderr, and exits 1:

```text
src/compiler/a.zg
run zerg fmt src/compiler/a.zg to format them
```

A file that breaks the syntax is refused as `zerg fmt` refuses it.

`zerg fmt` does not break long lines.
