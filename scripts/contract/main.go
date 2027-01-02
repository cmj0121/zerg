// SPDX-License-Identifier: MIT
// Copyright (c) 2026 cmj

// Command contract checks that the runtime, and the C from the compilers of Zerg, keep the rules
// of docs/c-contract.md. It runs from the root of the repository, after make build.
package main

import (
	"errors"
	"fmt"
	"io"
	"os"
	"os/exec"
	"path/filepath"
	"regexp"
	"runtime"
	"slices"
	"strings"
	"sync"
)

const (
	runtimeDir = "src/runtime"
	compiler   = "src/compiler/zerg.zg"
)

// flags are what the C has to pass, without an error or a warning.
var flags = []string{"-std=c17", "-Wall", "-Wextra", "-pedantic", "-Werror"}

// docs hold the tables of what the runtime may use, one in each language.
var docs = []string{"docs/c-contract.md", "docs/c-contract.zh-TW.md"}

func main() {
	os.Exit(run(os.Stdout))
}

// run checks everything, and returns the exit code of the command.
func run(w io.Writer) int {
	cc, err := exec.LookPath("cc")
	if err != nil {
		fmt.Fprintln(w, err)
		return 2
	}
	dir, err := os.MkdirTemp("", "zerg-contract-*")
	if err != nil {
		fmt.Fprintln(w, err)
		return 2
	}
	defer os.RemoveAll(dir)
	if err := os.WriteFile(filepath.Join(dir, "cc"), []byte(keeper), 0o755); err != nil {
		fmt.Fprintln(w, err)
		return 2
	}
	tests, err := accepted("testdata")
	if err != nil {
		fmt.Fprintln(w, err)
		return 2
	}
	if len(tests) == 0 {
		fmt.Fprintln(w, "SKIP  the Zerg tests: get them with: git submodule update --init")
	}

	type job struct{ zerg, source string }
	// zerg0 is only there to build zerg, so only that C of it is in the contract.
	jobs := []job{{"bin/zerg0", compiler}, {"bin/zerg", compiler}}
	for _, test := range tests {
		jobs = append(jobs, job{"bin/zerg", test})
	}
	problems := make([]error, len(jobs))
	var wg sync.WaitGroup
	slots := make(chan struct{}, runtime.NumCPU())
	for i, j := range jobs {
		wg.Go(func() {
			slots <- struct{}{}
			defer func() { <-slots }()
			problems[i] = checkProgram(cc, dir, j.zerg, j.source, filepath.Join(dir, fmt.Sprint(i)))
		})
	}
	wg.Wait()

	failed := report(w, runtimeDir, checkRuntime(cc, dir))
	for i, j := range jobs {
		failed = report(w, "the C of "+j.zerg+" for "+j.source, problems[i]) || failed
	}
	if failed {
		return 1
	}
	return 0
}

// report writes one line for what was checked, and tells whether it failed.
func report(w io.Writer, what string, problem error) bool {
	if problem != nil {
		fmt.Fprintf(w, "FAIL  %s: %v\n", what, problem)
		return true
	}
	fmt.Fprintln(w, "ok   ", what)
	return false
}

// accepted returns the sources of the tests whose programs compile; none when the tests are not
// checked out. A test is a file, or a folder with a main.zg.
func accepted(root string) ([]string, error) {
	entries, err := os.ReadDir(root)
	if err != nil || len(entries) == 0 {
		return nil, err
	}
	var tests []string
	for _, kind := range []string{"run", "run-fail"} {
		var found []string
		for _, pattern := range []string{"*.zg", "*/main.zg"} {
			sources, err := filepath.Glob(filepath.Join(root, kind, pattern))
			if err != nil {
				return nil, err
			}
			found = append(found, sources...)
		}
		if len(found) == 0 {
			return nil, fmt.Errorf("no test is found in %s", filepath.Join(root, kind))
		}
		tests = append(tests, found...)
	}
	return tests, nil
}

// keeper takes the place of cc for a compiler of Zerg: it keeps the C, from a file as zerg0 gives
// it or from stdin as zerg does, once for each file of the program, and builds nothing.
const keeper = `#!/bin/sh
for arg; do
	case $arg in
	*/main.c) exec cp "$arg" "$CONTRACT_OUT.main.c" ;;
	*/*.o) object=$(basename "$arg" .o) ;;
	esac
done
case " $* " in
*" -c "*) exec cat >"$CONTRACT_OUT.$object.c" ;;
esac
`

// checkProgram checks the C that a compiler writes for a source; out starts the names of the
// files it makes.
func checkProgram(cc, dir, zerg, source, out string) error {
	cmd := exec.Command(zerg, source, "-o", out+".program")
	cmd.Env = append(os.Environ(), "PATH="+dir+":"+os.Getenv("PATH"), "CONTRACT_OUT="+out)
	said, _ := cmd.CombinedOutput() // it always fails, since the cc of dir builds nothing
	files, err := filepath.Glob(out + ".*.c")
	if err != nil {
		return err
	}
	if len(files) == 0 {
		return fmt.Errorf("the compiler writes no C; it says %q", said)
	}
	var problems []error
	for _, file := range files {
		c, err := os.ReadFile(file)
		if err != nil {
			return err
		}
		problems = append(problems, compile(cc, file, out+".o"), checkNames(string(c)))
	}
	return errors.Join(problems...)
}

func checkRuntime(cc, dir string) error {
	source := filepath.Join(runtimeDir, "zerg.c")
	c, err := os.ReadFile(source)
	if err != nil {
		return err
	}
	header, err := os.ReadFile(filepath.Join(runtimeDir, "zerg.h"))
	if err != nil {
		return err
	}
	problems := []error{compile(cc, source, filepath.Join(dir, "runtime.o"))}
	for _, doc := range docs {
		text, err := os.ReadFile(doc)
		if err != nil {
			return err
		}
		if err := checkUses(string(c)+string(header), listed(string(text))); err != nil {
			problems = append(problems, fmt.Errorf("%s: %w", doc, err))
		}
	}
	return errors.Join(problems...)
}

// compile compiles one C file under the flags of the contract.
func compile(cc, source, object string) error {
	args := append(slices.Clone(flags), "-I", runtimeDir, "-c", source, "-o", object)
	said, err := exec.Command(cc, args...).CombinedOutput()
	if err != nil || len(said) > 0 {
		return fmt.Errorf("cc %s: %v\n%s", strings.Join(flags, " "), err, said)
	}
	return nil
}

var (
	// What is not code: a comment, a string or a character. Whichever starts first wins.
	noCode  = regexp.MustCompile(`(?s)//[^\n]*|/\*.*?\*/|"(?:\\.|[^"\\\n])*"|'(?:\\.|[^'\\\n])*'`)
	include = regexp.MustCompile(`(?m)^[ \t]*#[ \t]*include[ \t]*(\S+)`)
	name    = regexp.MustCompile(`\b[A-Za-z_]\w*`)
	called  = regexp.MustCompile(`\b([A-Za-z_]\w*)\s*\(`)
	static  = regexp.MustCompile(`(?m)^static [^=;(]*?(\w+)\(`)
	row     = regexp.MustCompile(`(?m)^\|.*$`)
	quoted  = regexp.MustCompile("`([^`]+)`")
	own     = regexp.MustCompile(`^(zg_|f_|ZG_)`)
	hidden  = regexp.MustCompile(`^_[_A-Z]`)
	made    = regexp.MustCompile(`^(((type|box|empty|keep|drop|text|same)_)?(f_\w+|(m|std)[0-9]\w+)|(items|item_(keep|drop)|(same|text)_list)_(list_)*(int|uint|byte|rune|float|bool|str|object|f_\w+|(m|std)[0-9]\w+)|items_list|item_(keep|drop)_list|v[0-9]*_\w+|[tcbnlds][0-9]+|zg_(start|end|test|str|box|box_of|(keep|drop)(_box)?|empty_box|join|same|len|byte_at|(add|sub|mul|div|mod|pow|and|or|xor|not|shl|shr)(_unsigned)?|(add|sub|mul|div|pow|neg)_float|neg|quotient|(int|unsigned|float)_to_(int|unsigned|float|str)|(rune|bool|object)_to_str|next_rune|object|quote|print|raise|unchecked_(add|sub|mul|div|mod)|raise_error|offset|(load|store)_(int|address|byte)|same_bytes|find_byte|copy_bytes|allocate|free|state|globals|new_str|str_of|fail_assert|(read|write)_file|read_bytes|find|bytes_to_str|list|list_of|(keep|drop|len)_list|item|change|append|insert|pop|remove|items|text|(add|end)_text))$`)
)

// keywords are the words of C and its types in generated C.
var keywords = strings.Fields("bool break char const double else extern false for goto if int int64_t return sizeof static struct true typedef uint8_t uint32_t uint64_t union void")

// checkNames refuses a name in generated C that could meet one of C or of its library.
func checkNames(c string) error {
	for _, found := range include.FindAllStringSubmatch(c, -1) {
		if found[1] != `"zerg.h"` {
			return fmt.Errorf("it includes %s, not only \"zerg.h\"", found[1])
		}
	}
	allowed := append(strings.Fields("include line INT64_C UINT64_C UINT8_MAX UINT32_MAX UINT64_MAX ZG_LITERAL len main argc argv"), keywords...)
	var bad []string
	for _, word := range name.FindAllString(noCode.ReplaceAllString(c, " "), -1) {
		if !made.MatchString(word) && !slices.Contains(allowed, word) {
			bad = append(bad, word)
		}
	}
	return refuse("a name that is not in the contract", bad)
}

// checkUses refuses a header, a function or a reserved name in the runtime that is not listed.
func checkUses(c string, listed []string) error {
	var bad []string
	for _, found := range include.FindAllStringSubmatch(c, -1) {
		if header := found[1]; header != `"zerg.h"` && !slices.Contains(listed, header) {
			bad = append(bad, header)
		}
	}
	c = noCode.ReplaceAllString(c, " ")
	known := append(strings.Fields("while switch"), keywords...)
	for _, found := range static.FindAllStringSubmatch(c, -1) {
		known = append(known, found[1])
	}
	for _, found := range called.FindAllStringSubmatch(c, -1) {
		if word := found[1]; !own.MatchString(word) && !slices.Contains(known, word) && !slices.Contains(listed, word) {
			bad = append(bad, word)
		}
	}
	for _, word := range name.FindAllString(c, -1) {
		if hidden.MatchString(word) && !slices.Contains(listed, word) {
			bad = append(bad, word)
		}
	}
	return refuse("what the contract does not list", bad)
}

func refuse(why string, bad []string) error {
	if len(bad) == 0 {
		return nil
	}
	slices.Sort(bad)
	return fmt.Errorf("%s: %s", why, strings.Join(slices.Compact(bad), ", "))
}

// listed returns what is between backquotes in the tables of a document.
func listed(doc string) []string {
	var all []string
	for _, line := range row.FindAllString(doc, -1) {
		for _, found := range quoted.FindAllStringSubmatch(line, -1) {
			all = append(all, found[1])
		}
	}
	return all
}
