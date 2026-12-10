# Zerg Process & I/O

How a Zerg program reads and writes the outside world — files, the standard streams, and child processes.
Built on the memory, error, spec, and iteration models in the [Language Reference](../language.md), the
`Ref[T]` box and coroutines in [Coroutines & Channels](../code/coroutine.md), and the C boundary in the
[FFI](ffi.md). Also in [繁體中文](io.zh-TW.md).

I/O is the stdlib **`io`** package (`import "io"`, never ambient); the sole exception is the **`print`**
keyword (Formatting & text), the no-import shortcut for writing a value to stdout. Three ideas carry it,
each reusing an existing model:

- a **stream** is a `Reader` or `Writer` — a byte source/sink, drained with `for`;
- a **handle** is a `Ref[T]` — a file or socket, scope-owned and closed exactly once;
- **failure is a value** — a fallible call returns `Result[T]`, `?`-propagated; EOF is not one.

> **Status.** The stream surface below is built — `File`, `io.open` / `io.create`, the three standard
> streams, the iterator readers and `flush()` — and so are the **whole-file and whole-stream leaves** tabled in
> [Standard Library](stdlib.md#io), plus the `print` keyword. A leaf raises **`IOError`** for a missing or
> unreadable file, which `guard { io.read_file(p) }` demotes to a `Result`; a stream answers the same failure
> as an `Err`.

## Streams — `Reader` & `Writer`

Three streams implement both specs: **`io.File`** (Files & handles, below, and the three standard
streams), **`io.Fd`**, a raw file descriptor, which is what a child process's three ends are, and
[`net`](stdlib.md#net)'s connection.

Each has **one required method**; the rest are provided defaults (Specs & Generics), so a new stream
supplies the primitive and inherits the conveniences.

**`Reader`** — `read_bytes(n: uint) -> Result[list[byte]]`, up to `n` bytes (empty = end of input, never a
blocking wait). Over it are the whole-input defaults **`read_all() -> Result[list[byte]]`** and
**`read_text() -> Result[str]`**, the second being the first decoded.

The **iterator** defaults each answer a concrete adapter that is an `Iterator` ([Specs &
Generics](../core/specs.md)), the way `map` answers a `Map`: **`read()`** is an `io.Lines[This]` over
`str`, the line reader `for line in f.read()` walks — each line without its `\n` or `\r\n`, and a last
line with no newline still a line; **`bytes()`** is an `io.Bytes[This]` over `byte`; **`chunks(n)`** is an
`io.Chunks[This]` over `list[byte]`, one `read_bytes(n)` per element. A read that fails mid-stream is
**raised** out of the loop, never read as the end. For possibly-invalid UTF-8, take `read_bytes` and decode
under `guard`.

**`Writer`** — `write(bytes: list[byte]) -> Result[uint]` (count written); provided `write_str(s: str)`
and **`flush() -> Result[nil]`**. No stream in `io` buffers — every write is its own syscall — so the
default `flush()` has nothing to hand on and answers `nil`; a buffered stream supplies its own. A write
failure — full disk, broken pipe — is a value, `?`-propagated; it never silently drops (that is `print`'s
alone).

```text
fn copy_lines(src: Reader, mut &dst: Writer) -> Result[nil] {
    for line in src.read() {
        dst.write_str(line)?
        dst.write_str("\n")?
    }
    return dst.flush()
}
```

## Files & handles

A **`File`** holds its descriptor in a `Ref` cell (the foreign-handle pattern, [FFI](ffi.md)), so it is
**closed exactly once**, at the last holder's scope exit or an explicit `del`; a file confined to one
scope wants `defer f.release()` instead. `release()` closes it for every copy, a read or write after it is an
`IOError`, and a second `release()` does nothing. (The method is not spelled `close`, which is a reserved
word: a channel's own closing.)

```text
open(path: str)   -> Result[File]      # read; File implements Reader
create(path: str) -> Result[File]      # write/truncate; File implements Writer
```

```zerg
import "io"

fn main() {
    f := io.create("/tmp/zerg-io-notes.txt")!
    f.write_str("one\ntwo\n")!
    f.release()

    g := io.open("/tmp/zerg-io-notes.txt")!
    defer g.release()
    for line in g.read() {
        print line
    }
    print io.open("/no/such/file")
}
```

A missing file is an **expected** value-failure, never an abort. Open modes, seeking, and metadata are
`io` methods — stdlib detail, not new concepts. A **socket** is the same shape: a `Ref[handle]` that is a
`Reader` and `Writer`, and the network API is the [`net`](stdlib.md#net) module's.

A failure to open is an `IOError` in the `Result` naming the path and the reason —
_open /no/such/file: no such file or directory_. The whole-file leaves remain beside the handle: they raise
**`IOError`** (demote with `guard`) and hand back no handle, so nothing has to be closed.

## Standard streams

`import "io"` binds **`io.stdin`** (`Reader`), **`io.stdout`** and **`io.stderr`** (`Writer`s) — read-only
OS facts through the stdlib, like `env` and the clock ([Modules, Packages & Programs](package.md)), never
`main` parameters. The **`print`** keyword is the no-import shortcut — `print x` writes the value's
`display` rendering and a newline to stdout, best-effort; use `io.stdout` when you need the `Result`,
`io.stderr`, or raw bytes.

```zerg
import "io"

fn main() {
    for line in io.stdin.read() {
        io.stdout.write_str(f"> {line}\n")!
    }
}
```

Each is an `io.File` over descriptor 0, 1 or 2, which no scope exit closes: the program did not open it.
The free functions ([Standard Library](stdlib.md#io)) write the same two descriptors; each returns
`Result[nil]` but writes best-effort, never yielding an `Err`, where `io.stdout.write(…)` answers the
failure.

**Standard output is unbuffered**, and that is what makes the two spellings one stream: `print` lowers to
libc `printf` and `io.*` to `write(2)`, so a buffer on either would put them in the order their buffers
flushed rather than the order the program wrote them. It does not, so a program alternating `print` and
`io.println` prints them alternating, at a terminal and through a pipe alike, and an abort's line on
standard error lands after the output written before it. Go's stdout is unbuffered for the same reason.

The cost is a write syscall per line, which is the price of the guarantee. A program that wants it
amortized **builds its line and writes it once** — a thing it can do, and a buffer is not.

## Blocking — at the coroutine, not the thread

Native `io` reads synchronously but never blocks the runtime: a `read_bytes`/`write` that must wait
**parks its coroutine** and the scheduler runs another — the fairness guarantee of any channel wait
([Coroutines & Channels](../code/coroutine.md)), with no `async`/`await` and no colored functions. The one
exception is the FFI edge: a blocking **foreign (FFI) C call** parks its whole OS thread, since Zerg does not
own that frame ([FFI](ffi.md)).

A `File` asks before it calls: a read or write that would wait — a pipe or terminal with nothing to read,
a full pipe — parks on the scheduler's netpoller, as a socket does, and a regular file never waits. The
descriptor itself is never made non-blocking, since a standard stream is shared with the parent process.
Two cases still hold their worker rather than the coroutine: a descriptor `poll(2)` cannot watch (a terminal
on macOS) and an `io.Fd`, a child process's end, which reads and writes in place. Per-thread parking of a
blocking foreign call has arrived with the **M:N** scheduler ([Coroutines & Channels](../code/coroutine.md)):
such a call occupies **one worker** while the others keep running Zerg coroutines. On a single-worker host it
is still the whole program that stops.

## Process & command execution

A child process is spawned with a **backtick command literal** and observed through its three streams —
`stdin` is a `Writer`, `stdout` and `stderr` are `Reader`s — and `wait()` answers its status the way a
shell reports one (the exit code, or 128+signal when it was killed). The literal IS the handle, and
`os.command(argv)` is the same thing written by hand ([Standard Library](stdlib.md)).

**There is no shell, in either form.** A command literal builds an **argument vector** and runs it
directly:

- **`` `git status` ``** — a **static** literal, split to argv on whitespace with quotes respected.
- **`` f`git checkout {branch}` ``** — **interpolated**, and each `{x}` is **one argument** whatever is
  inside it. A path with a space in it is one path; a value that reads like a command is data. There is no
  string for a shell to re-split, which is the whole safety property — with no shell there is nothing to
  inject into. A hole is a **whole argument** and cannot be joined to the text beside it (_E2081_): building
  an argument out of text is what a shell does.

So pipes, redirection and globbing are not part of the form. A program that wants them runs the shell
itself — `` f`sh -c {script}` `` — where the shell is visible in the argv rather than implied by the
syntax.

```zerg
import "os"

fn main() {
 p := `echo hello`
 print p.out()
 print p.wait()

 dir := "my docs"
 q := f`echo {dir}`
 print q.out()

 c := `cat`
 c.stdin.write_str("in\n")!
 c.stdin.release()
 print c.stdout.read_text()!
}
```

A command literal is `os.command(…)`, so the file has to `import "os"` — a literal in a file that does not
is _E2083_, which names the literal rather than the module call it lowers to.

To wait on several at once — stdout, stderr, a timeout — bridge each `Reader` into a channel and `select`
(fan-in, [Coroutines & Channels](../code/coroutine.md)); the model adds no new waiting primitive. A child is a
foreign resource, so its thread-safety and lifetime follow the FFI rules — one owner coroutine unless
deliberately shared ([FFI](ffi.md)).

## Deferred

- The concrete **`io` catalogue** — open modes, seeking, buffered wrappers — is stdlib; a socket is `net`'s.
- A **write-back buffer** (`read`/`recv` filling a caller's `list[byte]`) is the FFI out-buffer open
  question ([FFI](ffi.md)); until then `read_bytes` returns a fresh `list[byte]`.
- **Format specifiers** (`f"{x:>.2f}"`) route to a per-type format protocol (Formatting & text).
