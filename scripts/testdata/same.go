// SPDX-License-Identifier: MIT
// Copyright (c) 2026 cmj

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
)

// keepC stands in for cc: it keeps the C that a compiler writes to it, and hands everything to
// the cc in the rest of PATH, so a compiler needs no option to show its C.
// zerg calls cc once for each file of a program.
const keepC = `#!/bin/sh
PATH=${PATH#*:}
tee -a "$ZERG_TEST_C" | cc "$@"
`

// outcome is all that one compiler does with a source.
type outcome struct {
	compiler result
	c        string // what it gives cc; empty when it does not call cc
	program  result // empty when there is no program
}

// sameAll builds every source below the folders with two compilers, where a file stands for itself,
// and returns the exit code of the command: both say the same, give cc the same C, and build programs that do the same.
func sameAll(w io.Writer, one, two string, folders []string) int {
	compilers := []string{one, two}
	for i := range compilers {
		var err error
		if compilers[i], err = exec.LookPath(compilers[i]); err != nil {
			fmt.Fprintln(w, err)
			return 2
		}
	}
	var sources []string
	for _, folder := range folders {
		if empty(w, folder) {
			continue
		}
		found, err := sourcesOf(folder)
		if err != nil {
			fmt.Fprintln(w, err)
			return 2
		}
		if len(found) == 0 {
			fmt.Fprintln(w, "FAIL  no source is found in", folder)
			return 1
		}
		sources = append(sources, found...)
	}

	bin, err := os.MkdirTemp("", "zerg-cc-*")
	if err != nil {
		fmt.Fprintln(w, err)
		return 2
	}
	defer os.RemoveAll(bin)
	if err := os.WriteFile(filepath.Join(bin, "cc"), []byte(keepC), 0o755); err != nil {
		fmt.Fprintln(w, err)
		return 2
	}

	problems := make([]error, len(sources))
	inParallel(len(sources), func(i int) { problems[i] = sameOne(bin, compilers, sources[i]) })
	failed := 0
	for i, problem := range problems {
		if problem != nil {
			failed++
			fmt.Fprintf(w, "FAIL  %s: %v\n", sources[i], problem)
		}
	}
	fmt.Fprintf(w, "%d sources with %s and %s, %d differ\n", len(sources), one, two, failed)
	if failed > 0 {
		return 1
	}
	return 0
}

// sourcesOf returns the sources below a folder, or the one file it is given. Of a test that is a
// folder, only its entrance is a program.
func sourcesOf(folder string) (sources []string, err error) {
	err = filepath.WalkDir(folder, func(path string, entry fs.DirEntry, err error) error {
		if err != nil || entry.IsDir() || filepath.Ext(path) != ".zg" {
			return err
		}
		name, err := filepath.Rel(folder, path)
		if err != nil {
			return err
		}
		if rest, ok := inFolderTest(name); !ok || rest == entrance {
			sources = append(sources, path)
		}
		return nil
	})
	return sources, err
}

// sameOne returns what the second compiler does differently from the first one with a source.
func sameOne(bin string, compilers []string, source string) error {
	dir, err := os.MkdirTemp("", "zerg-same-*")
	if err != nil {
		return err
	}
	defer os.RemoveAll(dir)
	var got [2]outcome
	for i, compiler := range compilers {
		if got[i], err = outcomeOf(bin, dir, compiler, source); err != nil {
			return fmt.Errorf("%s: %w", compiler, err)
		}
	}
	one, two := got[0], got[1]
	switch {
	case one.compiler != two.compiler:
		return fmt.Errorf("one compiler gives %+v, the other %+v", one.compiler, two.compiler)
	case one.c != two.c:
		return fmt.Errorf("the C differs from %s", firstDifference(one.c, two.c))
	case one.program != two.program:
		return fmt.Errorf("one program gives %+v, the other %+v", one.program, two.program)
	}
	return nil
}

// outcomeOf builds a source in dir and runs the program. Nothing is left in dir, so the next
// compiler gets the same paths.
func outcomeOf(bin, dir, compiler, source string) (outcome, error) {
	var got outcome
	var err error
	program, c := filepath.Join(dir, "program"), filepath.Join(dir, "main.c")
	defer os.Remove(program)
	defer os.Remove(c)
	env := []string{"PATH=" + bin + string(os.PathListSeparator) + os.Getenv("PATH"), "ZERG_TEST_C=" + c}
	if got.compiler, err = executeWith(env, compiler, "build", source, "-o", program); err != nil {
		return got, err
	}
	text, err := os.ReadFile(c)
	if err != nil && !errors.Is(err, fs.ErrNotExist) {
		return got, err
	}
	got.c = string(text)
	if got.compiler.code != 0 {
		return got, nil
	}
	if got.c == "" {
		return got, errors.New("it builds a program, but gives cc no C on standard input")
	}
	got.program, err = execute(program)
	return got, err
}

// firstDifference shows the first line that is not the same in two texts that differ.
func firstDifference(one, two string) string {
	a, b := strings.Split(one, "\n"), strings.Split(two, "\n")
	n := 0
	for n < len(a) && n < len(b) && a[n] == b[n] {
		n++
	}
	line := func(lines []string) string {
		if n == len(lines) {
			return "the end"
		}
		return fmt.Sprintf("%q", lines[n])
	}
	return fmt.Sprintf("line %d on: %s and %s", n+1, line(a), line(b))
}
