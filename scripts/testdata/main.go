// SPDX-License-Identifier: MIT
// Copyright (c) 2026 cmj

// Command testdata runs the tests written in Zerg with one compiler, or compares two compilers
// on cuts of the programs that run. It sees only what a user sees: exit codes and messages, so
// every compiler of Zerg can run the same tests.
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
	"regexp"
	"runtime"
	"slices"
	"strconv"
	"strings"
	"sync"
	"sync/atomic"
	"time"
)

// The folders of the tests, one for each outcome of a program.
const (
	runs        = "run"
	runFails    = "run-fail"
	compileFail = "compile-fail"
	contract    = "contract" // the tests of compile-fail that expect a message of the contract
)

const (
	exitRefused = 1 // of a compiler that refuses a program
	exitRaised  = 2 // of a program that raises a runtime exception
)

// limit is how long one compiler or program may take.
const limit = 30 * time.Second

func main() {
	if len(os.Args) == 5 && os.Args[1] == "-diff" {
		os.Exit(diffAll(os.Stdout, os.Args[2], os.Args[3], os.Args[4]))
	}
	if len(os.Args) < 3 || os.Args[1] == "-diff" {
		fmt.Fprintln(os.Stderr, "usage: testdata <compiler> <folder> [run | run-fail | compile-fail | contract | <kind>/<name>.zg ...]")
		fmt.Fprintln(os.Stderr, "       testdata -diff <zerg0> <zerg> <folder>")
		os.Exit(2)
	}
	os.Exit(runAll(os.Stdout, os.Args[1], os.Args[2], os.Args[3:]...))
}

// empty says whether the tests are not checked out, and says so.
func empty(w io.Writer, root string) bool {
	entries, err := os.ReadDir(root)
	if err == nil && len(entries) == 0 {
		fmt.Fprintf(w, "SKIP  the Zerg tests: %s is empty; get it with: git submodule update --init\n", root)
		return true
	}
	return false
}

// runAll runs the tests of some kinds, some tests by name, or all of them, and returns the exit
// code of the command.
func runAll(w io.Writer, compiler, root string, kinds ...string) int {
	if empty(w, root) {
		return 0
	}
	if _, err := os.ReadDir(root); err != nil {
		fmt.Fprintln(w, err)
		return 2
	}
	// A name without a folder is looked up in PATH, and a path is used as it is.
	compiler, err := exec.LookPath(compiler)
	if err != nil {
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
		case contract:
			if !slices.ContainsFunc(tests, func(test string) bool { return isContractTest(root, test) }) {
				problems = append(problems, contract+": no test of compile-fail expects a message of the contract")
			}
		default:
			if !slices.ContainsFunc(tests, func(test string) bool { return filepath.ToSlash(test) == kind }) {
				problems = append(problems, kind+": is not a test")
			}
		}
	}
	if len(kinds) > 0 {
		tests = slices.DeleteFunc(tests, func(test string) bool {
			return !slices.Contains(kinds, filepath.Dir(test)) && !slices.Contains(kinds, filepath.ToSlash(test)) &&
				!(slices.Contains(kinds, contract) && isContractTest(root, test))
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

// The messages of the contract in docs/architecture.md, "The contract of every refusal", without
// the place before them.
var (
	syntaxMessage = regexp.MustCompile(`^(unexpected character '.+'|a number cannot be followed by '.+'` +
		`|the comment is not UTF-8|the string does not end on its line` +
		`|the string has an unknown escape; only \\n, \\t, \\" and \\\\ exist|the string is not UTF-8` +
		`|nested more than 100 levels deep` +
		`|expected (a function|the end of the line|a name|'[^']+'|':=', '=' or '\('|a statement or '}'|a value), found .+)$`)
	nameMessage = regexp.MustCompile(`^(the program has no main|main takes no parameters|main returns nothing` +
		`|this is never reached` +
		`|[A-Za-z_][A-Za-z0-9_]* (is not a type|is a builtin|is already declared|is already a function` +
		`|is a function, not a value|is not declared|is not a function|can end without a return))$`)
	typeMessage = regexp.MustCompile(`^(expected (int|bool|str), found (int|bool|str)` +
		`|(\+|-|==|!=|<|<=|>|>=) cannot take (int|bool|str) and (int|bool|str)` +
		`|[A-Za-z_][A-Za-z0-9_]* returns nothing|the number is too large for int` +
		`|arguments of [A-Za-z_][A-Za-z0-9_]*: expected [0-9]+, found [0-9]+)$`)
	place = regexp.MustCompile(`^([0-9]+):([0-9]+): `)
	// Before the first token of the value of a return. zerg0 drops parentheses.
	beforeReturned = regexp.MustCompile(`^[ \t]*return[ \t(]*$`)
)

// A refusal is a line that is `<path>:line:col: message`.
type refusal struct {
	line, col int
	msg       string
}

// parseRefusal reads a refusal; path may be empty.
func parseRefusal(text, path string) (refusal, bool) {
	if path != "" {
		if !strings.HasPrefix(text, path+":") {
			return refusal{}, false
		}
		text = text[len(path)+1:]
	}
	m := place.FindStringSubmatch(text)
	if m == nil {
		return refusal{}, false
	}
	line, lineErr := strconv.Atoi(m[1])
	col, colErr := strconv.Atoi(m[2])
	return refusal{line, col, text[len(m[0]):]}, lineErr == nil && colErr == nil
}

// isContract says whether a refusal of src is one of the contract: of the lexer, of the parser,
// or of the names, the signatures, the paths and the types.
func (r refusal) isContract(src string) bool {
	return syntaxMessage.MatchString(r.msg) || nameMessage.MatchString(r.msg) ||
		typeMessage.MatchString(r.msg) && !r.isReturned(src)
}

// isReturned says whether a refusal may be about the type of a return, which zerg does not check
// yet. The message is the one of any other value, so only the place tells.
func (r refusal) isReturned(src string) bool {
	lines := strings.Split(src, "\n")
	if !strings.HasPrefix(r.msg, "expected ") || r.line < 1 || r.line > len(lines) {
		return false
	}
	line := lines[r.line-1]
	return r.col >= 1 && r.col <= len(line) && beforeReturned.MatchString(line[:r.col-1])
}

// isContractTest says whether a test of compile-fail expects a message of the contract.
func isContractTest(root, test string) bool {
	if filepath.Dir(test) != compileFail {
		return false
	}
	src, srcErr := os.ReadFile(filepath.Join(root, test))
	want, wantErr := os.ReadFile(filepath.Join(root, strings.TrimSuffix(test, ".zg")+".err"))
	if srcErr != nil || wantErr != nil {
		return false
	}
	r, ok := parseRefusal(firstLine(string(want)), "")
	return ok && r.isContract(string(src))
}

func firstLine(text string) string {
	line, _, _ := strings.Cut(text, "\n")
	return line
}

// A cut is a source that the differential check gives both compilers.
type cut struct {
	what string // how it is made from the program, for a report
	src  string
}

// span is the bytes of one token of zerg0.
type span struct{ start, end int }

// Longer operators come first, so the longest one is taken.
var operators = []string{":=", "->", "==", "!=", "<=", ">=", "(", ")", "{", "}", ",", ":", "=", "<", ">", "+", "-"}

// tokens returns the tokens of a program that zerg0 accepts, as zerg0 reads them. A NEWLINE is
// its one '\n'; the NEWLINE and the EOF added at the end have no bytes, so they are left out.
func tokens(src string) ([]span, error) {
	var spans []span
	newline := false // whether the last token is a NEWLINE
	for pos := 0; pos < len(src); {
		end, c := pos+1, src[pos]
		switch {
		case c == '\n':
			if newline {
				pos++
				continue
			}
		case c == ' ' || c == '\t':
			pos++
			continue
		case c == '#':
			for end < len(src) && src[end] != '\n' && src[end] != '\r' {
				end++
			}
			pos = end
			continue
		case c == '"':
			for end < len(src) && src[end] != '"' && src[end] != '\n' {
				if src[end] == '\\' {
					end++
				}
				end++
			}
			if end >= len(src) || src[end] != '"' {
				return nil, fmt.Errorf("the string at %d does not end", pos)
			}
			end++
		case c == '_' || '0' <= c && c <= '9' || 'a' <= c && c <= 'z' || 'A' <= c && c <= 'Z':
			for end < len(src) && (src[end] == '_' || '0' <= src[end] && src[end] <= '9' ||
				'a' <= src[end] && src[end] <= 'z' || 'A' <= src[end] && src[end] <= 'Z') {
				end++
			}
		default:
			i := slices.IndexFunc(operators, func(op string) bool { return strings.HasPrefix(src[pos:], op) })
			if i < 0 {
				return nil, fmt.Errorf("the byte at %d starts no token", pos)
			}
			end = pos + len(operators[i])
		}
		newline = c == '\n'
		spans = append(spans, span{pos, end})
		pos = end
	}
	return spans, nil
}

// cuts returns the cuts of a program: the source up to every boundary, and the source with
// one token removed. A boundary is 0, the end, the start and end of every token, and every
// offset inside a string.
func cuts(src string) ([]cut, error) {
	spans, err := tokens(src)
	if err != nil {
		return nil, err
	}
	bounds := []int{0, len(src)}
	for _, s := range spans {
		bounds = append(bounds, s.start, s.end)
		if src[s.start] == '"' {
			for i := s.start + 1; i < s.end; i++ {
				bounds = append(bounds, i)
			}
		}
	}
	slices.Sort(bounds)
	var all []cut
	for _, b := range slices.Compact(bounds) {
		all = append(all, cut{fmt.Sprintf("the first %d bytes, up to %s", b, lineCol(src, b)), src[:b]})
	}
	for _, s := range spans {
		all = append(all, cut{fmt.Sprintf("without %q at %s", src[s.start:s.end], lineCol(src, s.start)),
			src[:s.start] + src[s.end:]})
	}
	return all, nil
}

// lineCol shows an offset as line:col, both from 1, in bytes.
func lineCol(src string, pos int) string {
	line := strings.Count(src[:pos], "\n") + 1
	return fmt.Sprintf("%d:%d", line, pos-strings.LastIndex(src[:pos], "\n"))
}

// compare returns whether the first line of zerg0 on the cut src at path is a message of the
// contract, and what zerg does wrong after it. On such a cut zerg gives the same exit code and
// first line. On any other, zerg gives no lexer or parser message, and no message of the contract
// at all when zerg0 accepts the cut. zerg0 refusing a program without a place is a problem too,
// since the cut then proves nothing.
func compare(path, src string, zerg0, zerg result) (inContract bool, err error) {
	first := firstLine(zerg0.stderr)
	r, ok := parseRefusal(first, path)
	if ok && r.isContract(src) {
		if zerg.code != zerg0.code || firstLine(zerg.stderr) != first {
			return true, fmt.Errorf("zerg0 exits %d and says %q; zerg exits %d and says %q",
				zerg0.code, first, zerg.code, firstLine(zerg.stderr))
		}
		return true, nil
	}
	if !ok && zerg0.code == exitRefused {
		return false, fmt.Errorf("zerg0 exits %d and says %q, without a place in the cut", zerg0.code, first)
	}
	for line := range strings.Lines(zerg.stderr) {
		r, ok := parseRefusal(strings.TrimSuffix(line, "\n"), path)
		if ok && (syntaxMessage.MatchString(r.msg) || zerg0.code == 0 && (r.isContract(src) || r.isReturned(src))) {
			return false, fmt.Errorf("zerg0 exits %d and says %q; zerg refuses the program: %q", zerg0.code, first, line)
		}
	}
	return false, nil
}

// diffAll compiles every cut of every program of run with both compilers, and returns the
// exit code of the command.
func diffAll(w io.Writer, zerg0, zerg, root string) int {
	if empty(w, root) {
		return 0
	}
	var err error
	for _, compiler := range []*string{&zerg0, &zerg} {
		if *compiler, err = exec.LookPath(*compiler); err != nil {
			fmt.Fprintln(w, err)
			return 2
		}
	}
	programs, err := filepath.Glob(filepath.Join(root, runs, "*.zg"))
	if err != nil || len(programs) == 0 {
		fmt.Fprintln(w, "FAIL  no program is found in", filepath.Join(root, runs))
		return 1
	}

	type job struct {
		program string
		cut
	}
	var jobs []job
	for _, program := range programs {
		src, err := os.ReadFile(program)
		if err != nil {
			fmt.Fprintln(w, err)
			return 2
		}
		all, err := cuts(string(src))
		if err != nil {
			fmt.Fprintf(w, "FAIL  %s: %v\n", program, err)
			return 1
		}
		for _, c := range all {
			jobs = append(jobs, job{program, c})
		}
	}

	start := time.Now()
	problems := make([]string, len(jobs))
	var contracts atomic.Int64
	var wg sync.WaitGroup
	next := make(chan int)
	for range runtime.NumCPU() {
		wg.Go(func() {
			for i := range next {
				inContract, err := diffOne(zerg0, zerg, filepath.Base(jobs[i].program), jobs[i].src)
				if inContract {
					contracts.Add(1)
				}
				if err != nil {
					rel, _ := filepath.Rel(root, jobs[i].program)
					problems[i] = fmt.Sprintf("%s, %s: %v", filepath.ToSlash(rel), jobs[i].what, err)
				}
			}
		})
	}
	for i := range jobs {
		next <- i
	}
	close(next)
	wg.Wait()

	failed := 0
	for _, problem := range problems {
		if problem != "" {
			failed++
			fmt.Fprintln(w, "FAIL ", problem)
		}
	}
	fmt.Fprintf(w, "%d cuts of %d programs with %s and %s in %s, %d refused by the contract, %d differ\n",
		len(jobs), len(programs), zerg0, zerg, time.Since(start).Round(time.Second/10), contracts.Load(), failed)
	if contracts.Load() == 0 {
		fmt.Fprintln(w, "FAIL  zerg0 refuses no cut with a message of the contract, so nothing is compared")
		return 1
	}
	if failed > 0 {
		return 1
	}
	return 0
}

// diffOne compiles one cut, named name, with both compilers, one after the other, at the same
// path and with the same -o. It returns what compare does.
func diffOne(zerg0, zerg, name, src string) (bool, error) {
	dir, err := os.MkdirTemp("", "zerg-diff-*")
	if err != nil {
		return false, err
	}
	defer os.RemoveAll(dir)
	path, program := filepath.Join(dir, name), filepath.Join(dir, "program")
	if err := os.WriteFile(path, []byte(src), 0o644); err != nil {
		return false, err
	}
	var got [2]result
	for i, compiler := range []string{zerg0, zerg} {
		if got[i], err = execute(compiler, "build", path, "-o", program); err != nil {
			return false, err
		}
	}
	return compare(path, src, got[0], got[1])
}
