// SPDX-License-Identifier: MIT
// Copyright (c) 2026 cmj

// Command testdata runs the tests written in Zerg with one compiler. It sees only what a user
// sees: exit codes and messages, so every compiler of Zerg can run the same tests.
package main

import (
	"bytes"
	"context"
	"errors"
	"fmt"
	"io"
	"io/fs"
	"os"
	"os/exec"
	"path/filepath"
	"slices"
	"strings"
	"time"
)

// The folders of the tests, one for each outcome of a program.
const (
	runs        = "run"
	runFails    = "run-fail"
	compileFail = "compile-fail"
)

const (
	exitRefused = 1 // of a compiler that refuses a program
	exitRaised  = 2 // of a program that raises a runtime exception
)

// limit is how long one compiler or program may take.
const limit = 30 * time.Second

func main() {
	if len(os.Args) < 3 {
		fmt.Fprintln(os.Stderr, "usage: testdata <compiler> <folder> [run | run-fail | compile-fail | <kind>/<name>.zg ...]")
		os.Exit(2)
	}
	os.Exit(runAll(os.Stdout, os.Args[1], os.Args[2], os.Args[3:]...))
}

// runAll runs the tests of some kinds, some tests by name, or all of them, and returns the exit
// code of the command.
func runAll(w io.Writer, compiler, root string, kinds ...string) int {
	entries, err := os.ReadDir(root)
	if err == nil && len(entries) == 0 {
		fmt.Fprintf(w, "SKIP  the Zerg tests: %s is empty; get it with: git submodule update --init\n", root)
		return 0
	}
	if err != nil {
		fmt.Fprintln(w, err)
		return 2
	}
	// A name without a folder is looked up in PATH, and a path is used as it is.
	if compiler, err = exec.LookPath(compiler); err != nil {
		fmt.Fprintln(w, err)
		return 2
	}

	tests, problems, err := find(root)
	if err != nil {
		fmt.Fprintln(w, err)
		return 2
	}
	// A name that matches no test is a problem, so a wrong name does not drop a test unseen.
	for _, kind := range kinds {
		switch kind {
		case runs, runFails, compileFail:
		default:
			if !slices.ContainsFunc(tests, func(test string) bool { return filepath.ToSlash(test) == kind }) {
				problems = append(problems, kind+": is not a test")
			}
		}
	}
	if len(kinds) > 0 {
		tests = slices.DeleteFunc(tests, func(test string) bool {
			return !slices.Contains(kinds, filepath.Dir(test)) && !slices.Contains(kinds, filepath.ToSlash(test))
		})
	}
	for _, problem := range problems {
		fmt.Fprintln(w, "FAIL ", problem)
	}
	failed := 0
	for _, test := range tests {
		if err := runOne(compiler, root, test); err != nil {
			failed++
			fmt.Fprintf(w, "FAIL  %s: %v\n", test, err)
			continue
		}
		fmt.Fprintln(w, "ok   ", test)
	}
	if len(tests) == 0 {
		fmt.Fprintln(w, "FAIL  no test is found in", root)
		return 1
	}
	fmt.Fprintf(w, "%d Zerg tests with %s, %d failed\n", len(tests), compiler, failed)
	if failed > 0 || len(problems) > 0 {
		return 1
	}
	return 0
}

// find returns the tests below root, and the files that look like a test but would never run.
func find(root string) (tests, problems []string, err error) {
	err = filepath.WalkDir(root, func(path string, entry fs.DirEntry, err error) error {
		if err != nil || entry.IsDir() {
			return err
		}
		name, err := filepath.Rel(root, path)
		if err != nil {
			return err
		}
		switch filepath.Ext(name) {
		case ".zg":
			switch filepath.Dir(name) {
			case runs, runFails, compileFail:
				tests = append(tests, name)
			default:
				problems = append(problems, name+": is not in a folder of tests")
			}
		case ".err":
			if _, err := os.Stat(strings.TrimSuffix(path, ".err") + ".zg"); err != nil {
				problems = append(problems, name+": has no .zg file")
			}
		}
		return nil
	})
	return tests, problems, err
}

// runOne runs one test, and returns what differs from its outcome.
func runOne(compiler, root, test string) error {
	source, kind := filepath.Join(root, test), filepath.Dir(test)
	want, err := os.ReadFile(strings.TrimSuffix(source, ".zg") + ".err")
	if err != nil && !(kind == runs && errors.Is(err, fs.ErrNotExist)) {
		return err
	}
	dir, err := os.MkdirTemp("", "zerg-test-*")
	if err != nil {
		return err
	}
	defer os.RemoveAll(dir)
	program := filepath.Join(dir, "program")

	got, err := execute(compiler, "build", source, "-o", program)
	if err != nil {
		return err
	}
	if kind == compileFail {
		// The reason starts with the name of the file, which is not part of the test.
		if err := got.differs("the compiler", exitRefused, source+":"+string(want)); err != nil {
			return err
		}
		if _, err := os.Lstat(program); err == nil {
			return errors.New("the compiler refused it and still wrote a program")
		}
		return nil
	}
	if err := got.differs("the compiler", 0, ""); err != nil {
		return err
	}

	if got, err = execute(program); err != nil {
		return err
	}
	code := 0
	if kind == runFails {
		code = exitRaised
	}
	return got.differs("the program", code, string(want))
}

type result struct {
	code           int
	stdout, stderr string
}

func (r result) differs(who string, code int, stderr string) error {
	switch {
	case r.code != code:
		return fmt.Errorf("%s exits %d, not %d; it says %q", who, r.code, code, r.stderr)
	case r.stderr != stderr:
		return fmt.Errorf("%s says %q, not %q", who, r.stderr, stderr)
	case r.stdout != "":
		return fmt.Errorf("%s writes %q to stdout", who, r.stdout)
	}
	return nil
}

// execute runs a command to its end. Only a command that gives no exit code is an error.
func execute(name string, args ...string) (result, error) {
	ctx, cancel := context.WithTimeout(context.Background(), limit)
	defer cancel()
	var stdout, stderr bytes.Buffer
	cmd := exec.CommandContext(ctx, name, args...)
	cmd.Stdout, cmd.Stderr = &stdout, &stderr
	cmd.WaitDelay = time.Second
	err := cmd.Run()
	if ctx.Err() != nil {
		return result{}, fmt.Errorf("%s takes longer than %s", filepath.Base(name), limit)
	}
	var exit *exec.ExitError
	if err != nil && (!errors.As(err, &exit) || !exit.Exited()) {
		return result{}, fmt.Errorf("%s: %w; it says %q", filepath.Base(name), err, stderr.String())
	}
	return result{cmd.ProcessState.ExitCode(), stdout.String(), stderr.String()}, nil
}
