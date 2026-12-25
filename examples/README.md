# Examples

Small programs of Zerg, from easy to more complex. Each one teaches one or two things. Read them in this order:

| File                     | What it teaches                                                 |
| ------------------------ | --------------------------------------------------------------- |
| [hello.zg](hello.zg)     | `fn main` and `print`                                           |
| [numbers.zg](numbers.zg) | `:=`, `mut`, `const`, the basic types, `T(x)` and the operators |
| [loop.zg](loop.zg)       | `if` and `else`, `for`, `for x in xs`, `break` and `continue`   |

Each `<name>.out` beside a program is exactly what it prints. Run one:

```sh
zerg examples/hello.zg -o hello && ./hello
```

`make examples` runs them all, and checks that each prints its `.out`.
