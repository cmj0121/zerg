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

## The build cache

Compiled objects are cached under `ZERG_CACHE`, each named by a digest of its C, the compiler that
compiles it and every flag it is compiled with. `-O2` is one of those flags, so a release object and an
unoptimised one have different names: neither build reads back an object the other made, and switching
between them recompiles nothing that is already cached for the build asked for. A default build's flags
are the ones it always had, so its cached objects keep their names.
