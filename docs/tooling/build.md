# Zerg Build

`zerg build` — what the C compiler is told when it compiles the C a program was lowered to. Part of the
[Language Reference](../language.md). Also in [繁體中文](build.zh-TW.md).

```sh
zerg build main.zg              # a program, unoptimised: what cc makes of the C at its default level
zerg build --release main.zg    # the same program, with the C compiled at -O2
zerg build -g main.zg           # with debug information, so a debugger stops on a .zg line
zerg build db.zg -l sqlite3     # linking a C library a foreign binding calls
```

`-l`, `-L`, `--framework` and a vendored `.c` beside the entry are link inputs, and only `--emit bin` takes
them: [Linking a C library](../runtime/ffi.md#linking-a-c-library) says what each is handed to the link
as, and why the build names a library rather than the binding module.

## Optimisation

A default build passes no optimisation flag, so cc compiles at its own default, `-O0`. That is the build
every gate runs and every stop is placed in, and it is what a build without `--release` keeps doing.

`--release` adds **`-O2`** to every invocation that compiles C: the program's units and the runtime's.
It changes no other flag. `-fno-omit-frame-pointer` is on in both builds, because a runtime stop walks
the frame pointers to name the `.zg` statement it is in, and `-O2` would otherwise be free to drop them.
`--release` and `-g` combine: an optimised program with debug information.

Nothing else is tuned. A release build does not ask for `-march=native`, `-ffast-math` or link-time
optimisation: the first ties the binary to the machine that built it, and the second changes what a
float computes.

### Vectorization

Zerg has **no vector type and no intrinsics**: a loop is vectorized by cc at `-O2`, as the same loop
written in C is. That holds because a counted loop lowers to the loop C would have written — the
[index checks it proves](../code/collections.md#checks-a-loop-proves) are gone, and what is left is
arithmetic over the list's own buffer. A dot product over two `list[float]`, built with `--release`, runs
at the speed of the same function in C compiled beside it; `make vectorize` holds the ratio.

What a loop computes decides what cc may do with it, in Zerg as in C:

- **A float sum is added in order.** `s = s + xs[i] * ys[i]` may multiply several elements at once, but
  it adds each product to `s` one after another: IEEE-754 addition is not associative, and reordering it
  changes the answer. C without `-ffast-math` is held to the same order, and a release build does not
  pass that flag.
- **A checked `+` or `*` is a branch per element.** `int` arithmetic raises `OverflowError`, and a loop
  that may stop at any element is not vectorized. The wrapping `+%` and `*%` compute what C's unsigned
  arithmetic computes, and their loop is lowered as C's is.

A kernel that needs more — a reassociated sum, explicit lanes, a target's own instructions — is written
in C and called through a [binding](../runtime/ffi.md#buffers), which lends C the list's own storage; a
vendored `.c` beside the entry is compiled by the same cc with the same flags. A portable vector type is
not part of the language: adding one is a type-system decision of its own, and it would be lowered to
the vector extensions GCC and Clang share, not to a library.

## The build cache

Compiled objects are cached under `ZERG_CACHE`, each named by a digest of its C, the compiler that
compiles it and every flag it is compiled with. `-O2` is one of those flags, so a release object and an
unoptimised one have different names: neither build reads back an object the other made, and switching
between them recompiles nothing that is already cached for the build asked for. A default build's flags
are the ones it always had, so its cached objects keep their names.
