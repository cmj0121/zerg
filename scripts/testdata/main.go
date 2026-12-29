// SPDX-License-Identifier: MIT
// Copyright (c) 2026 cmj

// Command testdata runs the tests written in Zerg with one compiler, holds the compiler to the
// recorded answers for cuts of the programs that run, or compares two compilers. The tests and
// the cuts see only what a user sees: exit codes and messages, so every compiler of Zerg can run
// them.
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
	"time"
	"unicode"
	"unicode/utf8"
)

// The folders of the tests, one for each outcome of a program.
const (
	runs        = "run"
	runFails    = "run-fail"
	compileFail = "compile-fail"
)

// entrance is the file to build of a test that is a folder.
const entrance = "main.zg"

// records is the folder with the answers for the cuts of each program in runs.
const records = "cuts"

const (
	exitRefused = 1 // of a compiler that refuses a program
	exitRaised  = 2 // of a program that raises a runtime exception
)

// limits is how much time a command may take.
type limits struct {
	cpu  time.Duration // of it and the processes that it starts, in whole seconds
	real time.Duration // for one that hangs, and uses no CPU time
}

// allowed is what one compiler or program may take. The real time is generous, since a busy machine makes it longer.
var allowed = limits{cpu: 30 * time.Second, real: 300 * time.Second}

func main() {
	args := os.Args[1:]
	switch {
	case len(args) == 3 && args[0] == "-cuts":
		os.Exit(cutAll(os.Stdout, args[1], args[2], false))
	case len(args) == 3 && args[0] == "-record":
		os.Exit(cutAll(os.Stdout, args[1], args[2], true))
	case len(args) >= 4 && args[0] == "-same":
		os.Exit(sameAll(os.Stdout, args[1], args[2], args[3:]))
	case len(args) < 2 || strings.HasPrefix(args[0], "-"):
		fmt.Fprintln(os.Stderr, "usage: testdata <compiler> <folder> [run | run-fail | compile-fail | <kind>/<name>.zg | <kind>/<name> ...]")
		fmt.Fprintln(os.Stderr, "       testdata -cuts <compiler> <folder>")
		fmt.Fprintln(os.Stderr, "       testdata -record <compiler> <folder>")
		fmt.Fprintln(os.Stderr, "       testdata -same <zerg1> <zerg> <folder>...")
		os.Exit(2)
	}
	os.Exit(runAll(os.Stdout, args[0], args[1], args[2:]...))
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
		if !isKind(kind) && !slices.ContainsFunc(tests, func(test string) bool { return filepath.ToSlash(test) == kind }) {
			problems = append(problems, kind+": is not a test")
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

// isKind says whether a folder below the root holds tests.
func isKind(folder string) bool {
	return folder == runs || folder == runFails || folder == compileFail
}

// inFolderTest says whether a path below the root is inside a test that is a folder, and returns
// the rest of the path from that folder on.
func inFolderTest(name string) (rest string, ok bool) {
	parts := strings.SplitN(filepath.ToSlash(name), "/", 3)
	if len(parts) < 3 || !isKind(parts[0]) {
		return "", false
	}
	return parts[2], true
}

// find returns the tests below root, and what looks like a test but would never run. A test is a
// .zg file in the folder of its kind, or a folder there with a main.zg.
func find(root string) (tests, problems []string, err error) {
	err = filepath.WalkDir(root, func(path string, entry fs.DirEntry, err error) error {
		if err != nil {
			return err
		}
		name, err := filepath.Rel(root, path)
		if err != nil {
			return err
		}
		inKind := isKind(filepath.Dir(name))
		_, inFolder := inFolderTest(name)
		switch {
		case entry.IsDir():
			if !inKind {
				return nil
			}
			if isFile(path + ".zg") {
				problems = append(problems, name+": has the same name as "+name+".zg")
			}
			if !isFile(filepath.Join(path, entrance)) {
				problems = append(problems, name+": has no "+entrance)
				return nil
			}
			tests = append(tests, name)
		case filepath.Ext(name) == ".zg":
			if inKind {
				tests = append(tests, name)
			} else if !inFolder {
				problems = append(problems, name+": is not in a folder of tests")
			}
		case filepath.Ext(name) == ".err" || filepath.Ext(name) == ".out":
			test := strings.TrimSuffix(path, filepath.Ext(path))
			if inFolder {
				problems = append(problems, name+": is inside a test, not beside it")
			} else if !isFile(test+".zg") && !(inKind && isDir(test)) {
				problems = append(problems, name+": has no .zg file or folder")
			} else if filepath.Ext(name) == ".out" && filepath.Dir(name) == compileFail {
				problems = append(problems, name+": is of a program that never runs")
			}
		}
		return nil
	})
	return tests, problems, err
}

func isFile(path string) bool {
	info, err := os.Stat(path)
	return err == nil && !info.IsDir()
}

func isDir(path string) bool {
	info, err := os.Stat(path)
	return err == nil && info.IsDir()
}

// runOne runs one test, and returns what differs from its outcome.
func runOne(compiler, root, test string) error {
	path, kind := filepath.Join(root, test), filepath.Dir(test)
	// The reason of a refusal starts with the name of the file. Of a test that is one file it is
	// known, so only a test that is a folder says which of its files is wrong.
	source, place := path, path+":"
	if filepath.Ext(test) != ".zg" {
		source, place = filepath.Join(path, entrance), path+string(filepath.Separator)
	}
	want, err := os.ReadFile(strings.TrimSuffix(path, ".zg") + ".err")
	if err != nil && !(kind == runs && errors.Is(err, fs.ErrNotExist)) {
		return err
	}
	printed, err := os.ReadFile(strings.TrimSuffix(path, ".zg") + ".out")
	if err != nil && !errors.Is(err, fs.ErrNotExist) {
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
		if err := got.differs("the compiler", exitRefused, "", place+string(want)); err != nil {
			return err
		}
		if _, err := refused(got.stderr); err != nil {
			return err
		}
		if _, err := os.Lstat(program); err == nil {
			return errors.New("the compiler refused it and still wrote a program")
		}
		return nil
	}
	if err := got.differs("the compiler", 0, "", ""); err != nil {
		return err
	}

	if got, err = execute(program); err != nil {
		return err
	}
	code := 0
	if kind == runFails {
		code = exitRaised
	}
	return got.differs("the program", code, string(printed), string(want))
}

type result struct {
	code           int
	stdout, stderr string
}

func (r result) differs(who string, code int, stdout, stderr string) error {
	switch {
	case r.code != code:
		return fmt.Errorf("%s exits %d, not %d; it says %q", who, r.code, code, r.stderr)
	case r.stderr != stderr:
		return fmt.Errorf("%s says %q, not %q", who, r.stderr, stderr)
	case r.stdout != stdout:
		return fmt.Errorf("%s writes %q to stdout, not %q", who, r.stdout, stdout)
	}
	return nil
}

// execute runs a command to its end. Only a command that gives no exit code is an error.
func execute(name string, args ...string) (result, error) {
	return executeWith(nil, name, args...)
}

// executeWith is execute with more variables in the environment.
func executeWith(env []string, name string, args ...string) (result, error) {
	return allowed.execute(env, name, args...)
}

// limited is a shell that runs a command, whose processes each end after so many seconds of CPU time.
const limited = `ulimit -S -t "$0" && exec "$@"`

func (l limits) execute(env []string, name string, args ...string) (result, error) {
	ctx, cancel := context.WithTimeout(context.Background(), l.real)
	defer cancel()
	var stdout, stderr bytes.Buffer
	// The shell stops a process that never ends. It does so a second late, so the time below is over the limit then.
	seconds := strconv.Itoa(int(l.cpu/time.Second) + 1)
	cmd := exec.CommandContext(ctx, "/bin/sh", append([]string{"-c", limited, seconds, name}, args...)...)
	cmd.Stdout, cmd.Stderr = &stdout, &stderr
	cmd.Env = append(os.Environ(), env...)
	cmd.WaitDelay = time.Second
	err := cmd.Run()
	// The time of a process has that of each child that it waited for, such as cc.
	if state := cmd.ProcessState; state != nil && state.UserTime()+state.SystemTime() > l.cpu {
		return result{}, fmt.Errorf("%s takes longer than %s", filepath.Base(name), l.cpu)
	}
	if ctx.Err() != nil {
		return result{}, fmt.Errorf("%s takes longer than %s", filepath.Base(name), l.real)
	}
	var exit *exec.ExitError
	if err != nil && (!errors.As(err, &exit) || !exit.Exited()) {
		return result{}, fmt.Errorf("%s: %w; it says %q", filepath.Base(name), err, stderr.String())
	}
	return result{cmd.ProcessState.ExitCode(), stdout.String(), stderr.String()}, nil
}

// A cut is a source made from a program that runs, to see what a compiler says about it.
type cut struct {
	what string // how it is made from the program, for a report
	src  string
}

// span is the bytes of one token.
type span struct{ start, end int }

// Longer operators come first, so the longest one is taken.
var operators = []string{"..=", "..", ":=", "->", "=>", "==", "!=", "<=", ">=", "**", "//", "<<", ">>", "/", "(", ")", "[", "]", "{", "}", ",", ":", "=", "<", ">", "+", "-", "*", "%", ".", "&", "|", "^", "~"}

// The tokens of GRAMMAR that are more than one fixed text, and how a RUNE or a BYTE starts.
var (
	charStart   = regexp.MustCompile(`^b?'`)
	charToken   = regexp.MustCompile(`^(b'([\x00-\x09\x0b\x0c\x0e-&(-[\]-\x7f]|\\[nrt0'\\])'|'([^'\\\n\r]|\\[nrt0'\\])')`)
	fstrToken   = regexp.MustCompile(`^f"([^"\\\n\r{}]|\\[nrt0"\\]|\{\{|\}\}|\{([^"'#{}\n\r]|'([^'\\\n\r]|\\[nrt0'\\])')*\})*"`)
	strToken    = regexp.MustCompile(`^"([^"\\\n\r]|\\[nrt0"\\])*"`)
	numberToken = regexp.MustCompile(`^(0x[0-9a-fA-F]+|(0|[1-9][0-9]*)(\.[0-9]+)?(e-?[0-9]+)?)`)
	wordToken   = regexp.MustCompile(`^[0-9A-Za-z_]+`)
)

// tokenEnd returns the end of the token at pos, which is no space, comment or end of the file.
func tokenEnd(src string, pos int) (int, error) {
	rest := src[pos:]
	word := ""
	switch {
	case rest[0] == '\n':
		return pos + 1, nil
	case rest[0] == '"':
		word = strToken.FindString(rest)
	case wordToken.MatchString(rest) && pos > 0 && wordToken.MatchString(src[pos-1:]):
		return 0, fmt.Errorf("the byte at %d is right after a number", pos)
	case strings.HasPrefix(rest, `f"`):
		word = fstrToken.FindString(rest)
	case charStart.MatchString(rest):
		word = charToken.FindString(rest)
	case '0' <= rest[0] && rest[0] <= '9':
		word = numberToken.FindString(rest)
	case wordToken.MatchString(rest):
		word = wordToken.FindString(rest)
	case strings.HasPrefix(rest, "&&") || strings.HasPrefix(rest, "||"): // of other languages
	default:
		if i := slices.IndexFunc(operators, func(op string) bool { return strings.HasPrefix(rest, op) }); i >= 0 {
			word = operators[i]
		}
	}
	if word == "" || !utf8.ValidString(word) {
		return 0, fmt.Errorf("the byte at %d starts no token", pos)
	}
	return pos + len(word), nil
}

// tokens returns the tokens of a program that compiles, as a compiler reads them. A NEWLINE is
// its one '\n'; the NEWLINE and the EOF added at the end have no bytes, so they are left out.
func tokens(src string) ([]span, error) {
	var spans []span
	for pos := 0; pos < len(src); {
		switch src[pos] {
		case ' ', '\t':
			pos++
			continue
		case '#':
			for pos < len(src) && src[pos] != '\n' && src[pos] != '\r' {
				pos++
			}
			continue
		}
		end, err := tokenEnd(src, pos)
		if err != nil {
			return nil, err
		}
		// Empty lines belong to the NEWLINE before them.
		if src[pos] != '\n' || len(spans) == 0 || src[spans[len(spans)-1].start] != '\n' {
			spans = append(spans, span{pos, end})
		}
		pos = end
	}
	return spans, nil
}

// cuts returns the cuts of a program: the source up to every boundary, and the source with
// one token removed. A boundary is 0, the end, the start and end of every token, and every
// offset inside a string or a character.
func cuts(src string) ([]cut, error) {
	spans, err := tokens(src)
	if err != nil {
		return nil, err
	}
	bounds := []int{0, len(src)}
	for _, s := range spans {
		bounds = append(bounds, s.start, s.end)
		if last := src[s.end-1]; last == '"' || last == '\'' {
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

// refusal is the first line of what a compiler says when it refuses a program.
var refusal = regexp.MustCompile(`^(.+?\.zg):([0-9]+):([0-9]+): [^\n]+\n`)

// coded is the end of that line: the code of the rule that the program breaks.
var coded = regexp.MustCompile(` \[E[0-9]{3}\]\n$`)

// hints is the end of a refusal: the rule that the program breaks, and perhaps what to write instead.
var hints = regexp.MustCompile(`^  why: \S[^\n]*\n(  help: \S[^\n]*\n)?$`)

// refused returns the first line of a refusal. It is an error when the rest is not the line of the
// source, the mark below it and the hints, so no compiler can refuse a program without them.
func refused(says string) (string, error) {
	match := refusal.FindStringSubmatch(says)
	if match == nil {
		return "", fmt.Errorf("%q does not start with a place and a reason", says)
	}
	if !coded.MatchString(match[0]) {
		return "", fmt.Errorf("%q does not end its first line with a code", says)
	}
	src, err := os.ReadFile(match[1])
	if err != nil {
		return "", err
	}
	line, _ := strconv.Atoi(match[2])
	col, _ := strconv.Atoi(match[3])
	want, err := excerpt(string(src), line, col)
	if err != nil {
		return "", fmt.Errorf("%q: %w", says, err)
	}
	got := says[len(match[0]):]
	rest, ok := strings.CutPrefix(got, want)
	if !ok {
		return "", fmt.Errorf("the compiler shows %q, not %q", got, want)
	}
	if !hints.MatchString(rest) {
		return "", fmt.Errorf("%q does not end with one why, and one help or none", says)
	}
	return strings.TrimSuffix(match[0], "\n"), nil
}

// excerpt returns what a refusal shows of a source: the line, and below it a mark for each character
// of the token at col, or for one character when no whole token is there. It is worked out from
// the rules of docs/errors.md, not from what a compiler does.
func excerpt(src string, line, col int) (string, error) {
	src += "\n" // the end of a file is on a line too
	lines := strings.SplitAfter(src, "\n")
	if line < 1 || line >= len(lines) || col < 1 || col > len(lines[line-1]) {
		return "", fmt.Errorf("the source has no %d:%d", line, col)
	}
	start := len(strings.Join(lines[:line-1], ""))
	pos := start + col - 1
	end, err := tokenEnd(src, pos)
	if err != nil {
		end = pos + 1
	}

	text := lines[line-1]
	var shown, mark strings.Builder
	if text != "\n" {
		shown.WriteByte(' ')
	}
	for i, r := range text {
		if r != '\t' && unicode.IsControl(r) {
			r = utf8.RuneError
		}
		if text[i] != '\n' {
			shown.WriteRune(r)
		}
		switch at := start + i; {
		case at >= end:
		case r == '\t' && at != pos:
			mark.WriteByte('\t')
		case at < pos:
			mark.WriteByte(' ')
		default:
			mark.WriteByte('^')
		}
	}
	number := strconv.Itoa(line)
	margin := strings.Repeat(" ", len(number)) + " |"
	return fmt.Sprintf("%s\n%s |%s\n%s %s\n", margin, number, shown.String(), margin, mark.String()), nil
}

// accepted is the answer for a cut that compiles.
const accepted = "ok"

// answer returns what the compiler says about the cut at path: accepted, or the place and the
// reason. Anything else is no answer, such as C that cc refuses.
func answer(path string, got result) (string, error) {
	if got == (result{}) {
		return accepted, nil
	}
	if got.code != exitRefused || got.stdout != "" {
		return "", fmt.Errorf("the compiler exits %d, says %q and writes %q, which neither accepts nor refuses it",
			got.code, got.stderr, got.stdout)
	}
	first, err := refused(got.stderr)
	if err != nil {
		return "", err
	}
	text, ok := strings.CutPrefix(first, path+":")
	if !ok {
		return "", fmt.Errorf("the compiler says %q, which is not about %s", first, path)
	}
	return text, nil
}

// cutOne compiles one cut, named name, and returns the answer.
func cutOne(compiler, name, src string) (string, error) {
	dir, err := os.MkdirTemp("", "zerg-cut-*")
	if err != nil {
		return "", err
	}
	defer os.RemoveAll(dir)
	path := filepath.Join(dir, name)
	if err := os.WriteFile(path, []byte(src), 0o644); err != nil {
		return "", err
	}
	got, err := execute(compiler, "build", path, "-o", filepath.Join(dir, "program"))
	if err != nil {
		return "", err
	}
	return answer(path, got)
}

// inParallel calls do for 0 up to n, on every CPU, and returns when all of them are done.
func inParallel(n int, do func(i int)) {
	var wg sync.WaitGroup
	next := make(chan int)
	for range runtime.NumCPU() {
		wg.Go(func() {
			for i := range next {
				do(i)
			}
		})
	}
	for i := range n {
		next <- i
	}
	close(next)
	wg.Wait()
}

// cutAll compiles every cut of every program of run, and returns the exit code of the command.
// The answers are compared with the records, or written there when record is set.
func cutAll(w io.Writer, compiler, root string, record bool) int {
	if empty(w, root) {
		return 0
	}
	compiler, err := exec.LookPath(compiler)
	if err != nil {
		fmt.Fprintln(w, err)
		return 2
	}
	programs, err := filepath.Glob(filepath.Join(root, runs, "*.zg"))
	if err != nil || len(programs) == 0 {
		fmt.Fprintln(w, "FAIL  no program is found in", filepath.Join(root, runs))
		return 1
	}

	type job struct {
		program int
		cut
		answer string
		err    error
	}
	var jobs []job
	for i, program := range programs {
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
			jobs = append(jobs, job{program: i, cut: c})
		}
	}

	start := time.Now()
	inParallel(len(jobs), func(i int) {
		j := &jobs[i]
		j.answer, j.err = cutOne(compiler, filepath.Base(programs[j.program]), j.src)
	})

	failed := 0
	fail := func(format string, args ...any) {
		failed++
		fmt.Fprintf(w, "FAIL  "+format+"\n", args...)
	}
	got := make([][]string, len(programs)) // the lines of the record of each program
	for _, j := range jobs {
		if j.err != nil {
			fail("%s/%s, %s: %v", runs, filepath.Base(programs[j.program]), j.what, j.err)
		}
		got[j.program] = append(got[j.program], j.what+" => "+j.answer)
	}
	if failed == 0 {
		if record {
			err = writeRecords(root, programs, got)
		} else {
			err = compareRecords(root, programs, got, fail)
		}
		if err != nil {
			fmt.Fprintln(w, err)
			return 2
		}
	}
	fmt.Fprintf(w, "%d cuts of %d programs with %s in %s, %d failed\n",
		len(jobs), len(programs), compiler, time.Since(start).Round(time.Second/10), failed)
	if failed > 0 {
		return 1
	}
	return 0
}

// recordOf is the record of a program: a line for each cut, with how it is made and the answer.
func recordOf(root, program string) string {
	return filepath.Join(root, records, strings.TrimSuffix(filepath.Base(program), ".zg")+".txt")
}

// writeRecords replaces all the records, so none is left of a program that is gone.
func writeRecords(root string, programs []string, got [][]string) error {
	if err := os.RemoveAll(filepath.Join(root, records)); err != nil {
		return err
	}
	if err := os.Mkdir(filepath.Join(root, records), 0o755); err != nil {
		return err
	}
	for i, program := range programs {
		if err := os.WriteFile(recordOf(root, program), []byte(strings.Join(got[i], "\n")+"\n"), 0o644); err != nil {
			return err
		}
	}
	return nil
}

// compareRecords fails every answer that is not the recorded one, every program without a
// record of its cuts, and every record without a program.
func compareRecords(root string, programs []string, got [][]string, fail func(string, ...any)) error {
	left, err := filepath.Glob(filepath.Join(root, records, "*"))
	if err != nil {
		return err
	}
	for i, program := range programs {
		path, name := recordOf(root, program), runs+"/"+filepath.Base(program)
		left = slices.DeleteFunc(left, func(record string) bool { return record == path })
		text, err := os.ReadFile(path)
		if errors.Is(err, fs.ErrNotExist) {
			fail("%s: has no record of its cuts; write it with: make record", name)
			continue
		}
		if err != nil {
			return err
		}
		want := strings.Split(strings.TrimSuffix(string(text), "\n"), "\n")
		if !slices.EqualFunc(got[i], want, func(a, b string) bool { return whatOf(a) == whatOf(b) }) {
			fail("%s: the record is of other cuts; write it again with: make record", name)
			continue
		}
		for n, line := range got[i] {
			if line != want[n] {
				fail("%s, %s, not %s", name, line, want[n][len(whatOf(want[n])):])
			}
		}
	}
	for _, record := range left {
		fail("%s/%s: is not the record of a program", records, filepath.Base(record))
	}
	return nil
}

// whatOf returns how the cut of a line of a record is made, with the arrow after it, or nothing
// for a line without one. A token may hold an arrow too, and an answer does not.
func whatOf(line string) string {
	const arrow = " => "
	i := strings.LastIndex(line, arrow)
	if i < 0 {
		return ""
	}
	return line[:i+len(arrow)]
}
