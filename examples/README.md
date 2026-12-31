# Examples

Small programs of Zerg, from easy to more complex. Each one teaches one or two things. Read them in this order:

| File                     | What it teaches                                                 |
| ------------------------ | --------------------------------------------------------------- |
| [hello.zg](hello.zg)     | `fn main` and `print`                                           |
| [numbers.zg](numbers.zg) | `:=`, `mut`, `const`, the basic types, `T(x)` and the operators |
| [loop.zg](loop.zg)       | `if` and `else`, `for`, `for x in xs`, `break` and `continue`   |
| [copy.zg](copy.zg)       | a copy of a value, and a `&mut` parameter, which is none        |

Each `<name>.out` beside a program is exactly what it prints. Run one:

```sh
zerg run examples/hello.zg
```

`make examples` runs them all, and checks that each prints its `.out`.
