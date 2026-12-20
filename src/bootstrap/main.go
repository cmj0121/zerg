// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (c) 2026 cmj

// Command zerg0 is the seed compiler: it builds the first zerg, which is written in Zerg.
package main

import (
	"errors"
	"fmt"
	"io"
	"io/fs"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"syscall"

	"github.com/alecthomas/kong"
	"github.com/rs/zerolog"
)

const (
	exitRefused  = 1 // the program or the command line is wrong
	exitRuntime  = 2 // a file cannot be read or written
	exitInternal = 3 // the C compiler refused what zerg0 wrote
)

// The runtime is found from the root of the repository, so zerg0 only runs there. make install
// sets the path of the installed runtime.
var runtimeDir = "src/runtime"

// cli is the command line. The word build may be left out.
type cli struct {
	Verbose bool `short:"v" help:"Log every step, and what the C compiler says."`

	Build buildCmd `cmd:"" default:"withargs" help:"Compile a Zerg file into a program."`
}

type buildCmd struct {
	File string `arg:"" help:"The Zerg file to compile."`
	Out  string `short:"o" required:"" placeholder:"OUT" help:"The program to write."`
}

func main() {
	var c cli
	parser := kong.Must(&c, kong.Name("zerg0"), kong.Description("The seed compiler of Zerg."))
	if _, err := parser.Parse(os.Args[1:]); err != nil {
		parser.Errorf("%s", err)
		os.Exit(exitRefused)
	}
	os.Exit(c.Build.run(os.Stderr, newLogger(os.Stderr, c.Verbose)))
}

// newLogger logs the steps of zerg0 for the people who work on it. An error in a program is
// not a log: it is printed as it is, in the format every Zerg compiler shares.
func newLogger(w io.Writer, verbose bool) zerolog.Logger {
	if !verbose {
		return zerolog.Nop()
	}
	return zerolog.New(zerolog.ConsoleWriter{Out: w, NoColor: true, PartsExclude: []string{"time"}})
}

// run builds one program and returns the exit code of zerg0.
func (b *buildCmd) run(stderr io.Writer, log zerolog.Logger) int {
	path, out := b.File, b.Out

	src, err := os.ReadFile(path)
	if err != nil {
		fmt.Fprintln(stderr, "runtime error:", err)
		return exitRuntime
	}
	log.Debug().Str("file", path).Int("bytes", len(src)).Msg("read")
	c, err := compile(string(src), log)
	if err != nil {
		line, col := position(string(src), err)
		fmt.Fprintf(stderr, "%s:%d:%d: %s\n", path, line, col, err)
		return exitRefused
	}

	cc, err := exec.LookPath("cc")
	if err != nil {
		fmt.Fprintln(stderr, "no C compiler: cc is not found")
		return exitRefused
	}
	if sameFile(path, out) {
		fmt.Fprintln(stderr, "the program would replace its own source:", out)
		return exitRefused
	}
	// Only a program is replaced, never another file of the user, as zerg does. A link is not a
	// program, even when it leads to one.
	old, err := os.Lstat(out)
	if err != nil && !errors.Is(err, fs.ErrNotExist) {
		fmt.Fprintln(stderr, "runtime error:", err)
		return exitRuntime
	}
	if err == nil && !isProgram(out, old) {
		fmt.Fprintf(stderr, "runtime error: %s: is there already, and is not a program\n", out)
		return exitRuntime
	}

	// The program is built beside out and moved there at the end, so a build that fails
	// changes nothing.
	dir, err := filepath.Abs(filepath.Dir(out))
	if err == nil {
		dir, err = os.MkdirTemp(dir, ".zerg0-*")
	}
	if err != nil {
		fmt.Fprintln(stderr, "runtime error:", err)
		return exitRuntime
	}
	defer os.RemoveAll(dir)
	cFile, program := filepath.Join(dir, "main.c"), filepath.Join(dir, "main")
	if err := os.WriteFile(cFile, []byte(c), 0o644); err != nil {
		fmt.Fprintln(stderr, "runtime error:", err)
		return exitRuntime
	}
	build := exec.Command(cc, "-std=c17", "-I", runtimeDir, "-o", program, cFile, runtimeDir+"/zerg.c")
	log.Debug().Strs("command", build.Args).Msg("run the C compiler")
	if output, err := build.CombinedOutput(); err != nil {
		log.Error().Err(err).Str("output", string(output)).Msg("the C compiler failed")
		fmt.Fprintln(stderr, "internal error: the C compiler failed on generated code; please report this bug")
		return exitInternal
	}
	if why := put(program, out, old); why != "" {
		fmt.Fprintf(stderr, "runtime error: %s: %s\n", out, why)
		return exitRuntime
	}
	log.Debug().Str("file", out).Msg("built")
	return 0
}

// isProgram tells whether a file is a program of ELF or Mach-O, so a source with the mode of a
// program is still not one.
func isProgram(path string, info fs.FileInfo) bool {
	if !info.Mode().IsRegular() || info.Mode()&0o111 == 0 {
		return false
	}
	head := make([]byte, 4)
	f, err := os.Open(path)
	if err != nil {
		return false
	}
	defer f.Close()
	if _, err := io.ReadFull(f, head); err != nil {
		return false
	}
	for _, magic := range []string{"\x7fELF", "\xcf\xfa\xed\xfe", "\xce\xfa\xed\xfe", "\xca\xfe\xba\xbe"} {
		if string(head) == magic {
			return true
		}
	}
	return false
}

// put moves the program to out, and gives why it cannot. A file may appear at out while cc
// runs, or take the place of the program there: neither is replaced. A new out is a hard link,
// which never replaces a file, unless the file system has none.
func put(program, out string, old fs.FileInfo) string {
	if old == nil {
		err := os.Link(program, out)
		switch {
		case err == nil:
			return ""
		case errors.Is(err, fs.ErrExist):
			return "is there already, and is not a program"
		case !errors.Is(err, syscall.EPERM) && !errors.Is(err, syscall.ENOTSUP) && !errors.Is(err, syscall.EOPNOTSUPP):
			return err.Error()
		}
	}
	now, err := os.Lstat(out)
	if err != nil && !errors.Is(err, fs.ErrNotExist) {
		return err.Error()
	}
	if err == nil && (old == nil || !os.SameFile(old, now)) {
		return "is there already, and is not a program"
	}
	if err := os.Rename(program, out); err != nil {
		return err.Error()
	}
	return ""
}

func sameFile(a, b string) bool {
	x, errX := os.Stat(a)
	y, errY := os.Stat(b)
	return errX == nil && errY == nil && os.SameFile(x, y)
}

// compile turns the source of a program into C.
func compile(src string, log zerolog.Logger) (string, error) {
	tokens := Lex(src)
	log.Debug().Int("tokens", len(tokens)).Msg("lex")
	program, err := Parse(tokens)
	if err != nil {
		return "", err
	}
	log.Debug().Int("functions", len(program)).Msg("parse")
	if err := Check(program); err != nil {
		return "", err
	}
	log.Debug().Msg("check")
	c := Emit(program)
	log.Debug().Int("bytes", len(c)).Msg("emit")
	return c, nil
}

// position gives the line and column of an error, both counted from 1, in bytes.
func position(src string, err error) (line, col int) {
	var e *Error
	if !errors.As(err, &e) {
		return 1, 1
	}
	before := src[:e.Pos]
	return strings.Count(before, "\n") + 1, e.Pos - strings.LastIndex(before, "\n")
}
