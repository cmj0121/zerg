// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (c) 2026 cmj

// Command zerg0 is the seed compiler: it builds the first zerg, which is written in Zerg.
package main

import (
	"fmt"
	"io"
	"os"
	"os/exec"
	"path/filepath"

	"github.com/alecthomas/kong"
	"github.com/rs/zerolog"
)

// The runtime is found from the root of the repository, so zerg0 only runs there. make install
// sets the path of the installed runtime.
var runtimeDir = "src/runtime"

// cli is the command line. The word build may be left out.
type cli struct {
	Verbose bool `short:"v" help:"Log every step."`

	Build buildCmd `cmd:"" default:"withargs" help:"Compile a Zerg file into a program."`
}

type buildCmd struct {
	File string `arg:"" help:"The Zerg file to compile."`
	Out  string `short:"o" required:"" placeholder:"OUT" help:"The program to write."`
}

func main() {
	var c cli
	kong.Parse(&c, kong.Name("zerg0"), kong.Description("The seed compiler of Zerg."))
	if err := c.Build.run(newLogger(os.Stderr, c.Verbose)); err != nil {
		fmt.Fprintln(os.Stderr, err)
		os.Exit(1)
	}
}

// newLogger logs the steps of zerg0 for the people who work on it.
func newLogger(w io.Writer, verbose bool) zerolog.Logger {
	if !verbose {
		return zerolog.Nop()
	}
	return zerolog.New(zerolog.ConsoleWriter{Out: w, NoColor: true, PartsExclude: []string{"time"}})
}

// run builds one program. Only make build calls it, so it replaces whatever is at Out.
func (b *buildCmd) run(log zerolog.Logger) error {
	src, err := os.ReadFile(b.File)
	if err != nil {
		return err
	}
	log.Debug().Str("file", b.File).Int("bytes", len(src)).Msg("read")
	c, err := compile(string(src), b.File, log)
	if err != nil {
		return fmt.Errorf("%s:%w", b.File, err)
	}

	dir, err := os.MkdirTemp("", "zerg0-*")
	if err != nil {
		return err
	}
	defer os.RemoveAll(dir)
	cFile := filepath.Join(dir, "main.c")
	if err := os.WriteFile(cFile, []byte(c), 0o644); err != nil {
		return err
	}
	// Some C compilers only warn about a str where an int belongs, and build a zerg1 that may
	// never end.
	cc := exec.Command("cc", "-std=c17", "-Werror=int-conversion", "-I", runtimeDir, "-o", b.Out, cFile, runtimeDir+"/zerg.c")
	cc.Stderr = os.Stderr
	log.Debug().Strs("command", cc.Args).Msg("run the C compiler")
	if err := cc.Run(); err != nil {
		return fmt.Errorf("the C compiler failed: %w", err)
	}
	log.Debug().Str("file", b.Out).Msg("built")
	return nil
}

// compile turns the source of a program into C.
func compile(src, path string, log zerolog.Logger) (c string, err error) {
	defer func() {
		if r := recover(); r != nil {
			unread, ok := r.(*Error)
			if !ok {
				panic(r)
			}
			err = unread
		}
	}()
	tokens := Lex(src)
	log.Debug().Int("tokens", len(tokens)).Msg("lex")
	program := Parse(tokens)
	log.Debug().Int("functions", len(program)).Msg("parse")
	c = Emit(program, path)
	log.Debug().Int("bytes", len(c)).Msg("emit")
	return c, nil
}
