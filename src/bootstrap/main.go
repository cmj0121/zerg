// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (c) 2026 cmj

// Command zerg0 is the seed compiler: it builds the first zerg, which is written in Zerg.
package main

import (
	_ "embed"
	"fmt"
	"io"
	"os"
	"os/exec"
	"path/filepath"
	"strings"

	"github.com/alecthomas/kong"
	"github.com/rs/zerolog"
)

// The runtime and the standard library are found from the root of the repository, so zerg0 only
// runs there.
const (
	runtimeDir = "src/runtime"
	stdDir     = "src/std"
)

// primitives is the C of what zerg writes itself.
//
//go:embed primitive.h
var primitives string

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
	program, err := load(b.File, log)
	if err != nil {
		return err
	}
	c := Emit(program)
	log.Debug().Int("bytes", len(c)).Msg("emit")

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

// load reads the main file of a program, int.zg, str.zg and box.zg of the runtime, and once each file that one of
// its files imports: "io" is one of the standard library, and "pkg:<name>" one beside the main file.
// zerg.zg never uses one name for both, and has no module int, str or box, so the name alone is enough for a module.
func load(path string, log zerolog.Logger) ([]*File, error) {
	var program []*File
	loaded := map[string]bool{}
	imports := []string{"", "int", "str", "box"} // the main file has no name
	for len(imports) > 0 {
		module, own := strings.CutPrefix(imports[0], "pkg:")
		imports = imports[1:]
		if loaded[module] {
			continue
		}
		loaded[module] = true
		file := path
		if own {
			file = filepath.Join(filepath.Dir(path), module+".zg")
		} else if module == "int" || module == "str" || module == "box" {
			file = filepath.Join(runtimeDir, module+".zg")
		} else if module != "" {
			file = filepath.Join(stdDir, module+".zg")
		}
		f, err := parse(file, log)
		if err != nil {
			return nil, err
		}
		f.Module = module
		program = append(program, f)
		imports = append(imports, f.Imports...)
	}
	return program, nil
}

// parse reads one file.
func parse(path string, log zerolog.Logger) (f *File, err error) {
	defer func() {
		if r := recover(); r != nil {
			unread, ok := r.(*Error)
			if !ok {
				panic(r)
			}
			err = fmt.Errorf("%s:%w", path, unread)
		}
	}()
	src, err := os.ReadFile(path)
	if err != nil {
		return nil, err
	}
	log.Debug().Str("file", path).Int("bytes", len(src)).Msg("read")
	tokens := Lex(string(src))
	log.Debug().Int("tokens", len(tokens)).Msg("lex")
	f = Parse(tokens)
	f.Path = path
	log.Debug().Int("functions", len(f.Functions)).Msg("parse")
	return f, nil
}
