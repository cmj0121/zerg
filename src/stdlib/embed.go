// Package stdlib carries the Zerg standard-library modules (the src/stdlib/*.zg
// sources) embedded into the Go toolchain via go:embed, so the bundle importer
// (internal/build) can load a module's source without a filesystem lookup and the
// single `zerg` binary stays self-contained.
//
// The modules live under this same module (a small sibling module at the design's
// src/stdlib/ location, github.com/cmj0121/zerg/src/stdlib, wired into the
// workspace) precisely so they are embeddable: Go's go:embed cannot reach outside
// a package directory. The importer resolves a module BY ITS LAST PATH SEGMENT —
// `import "io"` and `import "std/io"` both bundle io.zg — which is the forward
// compatible subset of the 1g module graph (only the resolver changes then, not
// these sources).
package stdlib

import (
	"embed"
	"io/fs"
	"strings"
	"testing/fstest"
)

// files holds the embedded stdlib module sources.
//
//go:embed io.zg json.zg log.zg testing.zg atomic.zg math.zg time.zg os.zg rand.zg fs.zg strings.zg ascii.zg strconv.zg cli.zg sha256.zg
var files embed.FS

// FS returns the embedded standard-library source tree as an fs.FS, so the module
// loader resolves a stdlib import through the same FileProvider machinery as a user
// module (Phase 1g S4). The layout is currently flat (each `*.zg` is a single-file
// module at the root), which a directory-shaped stdlib module can later join with no
// change to this contract.
//
// It is the tree AS THE SEED READS IT: every region SeedCut drops is blank lines.
func FS() fs.FS { return seen }

// Source returns the embedded Zerg source of the stdlib module named name (a bare
// last-path-segment, e.g. "io"), as the seed reads it, and whether such a module exists.
func Source(name string) (string, bool) {
	f, ok := seen[name+".zg"]
	if !ok {
		return "", false
	}
	return string(f.Data), true
}

// seen is the embedded tree with SeedCut applied to every file, built once.
var seen = func() fstest.MapFS {
	out := fstest.MapFS{}
	entries, err := files.ReadDir(".")
	if err != nil {
		panic(err)
	}
	for _, e := range entries {
		data, err := files.ReadFile(e.Name())
		if err != nil {
			panic(err)
		}
		out[e.Name()] = &fstest.MapFile{Data: []byte(SeedCut(string(data))), Mode: 0o444}
	}
	return out
}()

// SeedSkip and SeedEnd are the two comment lines that bound a region of a stdlib file the
// seed does not read.
const (
	SeedSkip = "# zerg0: skip"
	SeedEnd  = "# zerg0: end"
)

// SeedCut blanks every line from one starting with SeedSkip through the next starting with
// SeedEnd, both included — or through the end of the file, when no end follows.
//
// THE SEED COMPILES THE STDLIB IT EMBEDS WHOLE, and it compiles `io` because the compiler
// writes `import "io"`. A form the seed does not lower — a generic `impl`, an `Iterator`, an
// `Either` — written anywhere in `io` therefore stops the bootstrap, though nothing the
// compiler calls reaches it. A region is how such a form is written into a module the seed
// must read: the shipping compiler reads the comment as a comment, and the seed reads blank
// lines in its place. Each line keeps its newline, so every position the seed reports in
// the rest of the file is still the line it names.
func SeedCut(src string) string {
	lines := strings.SplitAfter(src, "\n")
	skipping := false
	for i, l := range lines {
		t := strings.TrimSpace(l)
		if !skipping && strings.HasPrefix(t, SeedSkip) {
			skipping = true
		}
		if skipping {
			end := strings.HasPrefix(t, SeedEnd)
			lines[i] = ""
			if strings.HasSuffix(l, "\n") {
				lines[i] = "\n"
			}
			if end {
				skipping = false
			}
		}
	}
	return strings.Join(lines, "")
}
