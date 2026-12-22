// SPDX-License-Identifier: MIT
// Copyright (c) 2026 cmj

package main

import (
	"os"
	"path/filepath"
	"slices"
	"strings"
	"testing"
)

// compiler stands in for a compiler of Zerg: its programs are shell scripts. It refuses a
// program that starts with "refuse", and wrongly writes one that starts with "refuse both" or
// hides the name of the file for "refuse it".
const compiler = `#!/bin/sh
case $(head -n 1 "$2") in
"refuse both") cp "$2" "$4"; echo "$2:1:1: no" >&2; exit 1 ;;
"refuse it") echo "1:1: no" >&2; exit 1 ;;
refuse) echo "$2:1:1: no" >&2; exit 1 ;;
esac
cp "$2" "$4" && chmod +x "$4"
`

func TestRunAll(t *testing.T) {
	const sh = "#!/bin/sh\n"
	for _, test := range []struct {
		name  string
		files map[string]string
		code  int
		says  string
	}{
		{"nothing is checked out", nil, 0, "SKIP"},
		{"no test", map[string]string{"README.md": ""}, 1, "no test is found"},

		{"runs", map[string]string{"run/a.zg": sh}, 0, "1 Zerg tests"},
		{"runs and speaks", map[string]string{"run/a.zg": sh + "echo hi >&2", "run/a.err": "hi\n"}, 0, "ok"},
		{"runs and raises", map[string]string{"run/a.zg": sh + "exit 2"}, 1, "the program exits 2, not 0"},
		{"runs and says more", map[string]string{"run/a.zg": sh + "echo hi >&2"}, 1, `says "hi\n", not ""`},
		{"runs and writes", map[string]string{"run/a.zg": sh + "echo hi"}, 1, "to stdout"},
		{"runs and is killed", map[string]string{"run/a.zg": sh + "kill -9 $$"}, 1, "killed"},
		{"runs and is refused", map[string]string{"run/a.zg": "refuse"}, 1, "the compiler exits 1, not 0"},

		{"raises", map[string]string{"run-fail/a.zg": sh + "echo no >&2; exit 2", "run-fail/a.err": "no\n"}, 0, "ok"},
		{"raises and ends well", map[string]string{"run-fail/a.zg": sh, "run-fail/a.err": ""}, 1, "exits 0, not 2"},
		{"raises without a reason", map[string]string{"run-fail/a.zg": sh + "exit 2"}, 1, "a.err"},

		{"is refused", map[string]string{"compile-fail/a.zg": "refuse", "compile-fail/a.err": "1:1: no\n"}, 0, "ok"},
		{"is refused elsewhere", map[string]string{"compile-fail/a.zg": "refuse", "compile-fail/a.err": "2:1: no\n"}, 1, "2:1: no"},
		{"is refused without a file", map[string]string{"compile-fail/a.zg": "refuse it", "compile-fail/a.err": "1:1: no\n"}, 1, `says "1:1: no\n"`},
		{"is refused and written", map[string]string{"compile-fail/a.zg": "refuse both", "compile-fail/a.err": "1:1: no\n"}, 1, "still wrote"},
		{"is refused without a reason", map[string]string{"compile-fail/a.zg": "refuse"}, 1, "a.err"},
		{"is not refused", map[string]string{"compile-fail/a.zg": sh, "compile-fail/a.err": ""}, 1, "exits 0, not 1"},

		{"one of two fails", map[string]string{"run/a.zg": sh + "exit 2", "run/b.zg": sh}, 1, "2 Zerg tests"},
		{"a test out of place", map[string]string{"run/a.zg": sh, "runs/b.zg": sh}, 1, "is not in a folder"},
		{"a reason without a test", map[string]string{"run/a.zg": sh, "run/b.err": ""}, 1, "has no .zg file"},
	} {
		t.Run(test.name, func(t *testing.T) {
			cc, root := filepath.Join(t.TempDir(), "cc"), t.TempDir()
			write(t, cc, compiler)
			for name, text := range test.files {
				write(t, filepath.Join(root, name), text)
			}
			var out strings.Builder
			code := runAll(&out, cc, root)
			if code != test.code || !strings.Contains(out.String(), test.says) {
				t.Errorf("exit %d, want %d and %q in:\n%s", code, test.code, test.says, out.String())
			}
		})
	}
}

func TestRunAllKinds(t *testing.T) {
	cc, root := filepath.Join(t.TempDir(), "cc"), t.TempDir()
	write(t, cc, compiler)
	write(t, filepath.Join(root, "run/a.zg"), "#!/bin/sh\n")
	write(t, filepath.Join(root, "compile-fail/a.zg"), "#!/bin/sh\n")
	for kind, want := range map[string]int{runs: 0, compileFail: 1, runFails: 1} {
		var out strings.Builder
		if code := runAll(&out, cc, root, kind); code != want {
			t.Errorf("%s: exit %d, want %d:\n%s", kind, code, want, out.String())
		}
	}
}

func TestRunAllByName(t *testing.T) {
	cc, root := filepath.Join(t.TempDir(), "cc"), t.TempDir()
	write(t, cc, compiler)
	write(t, filepath.Join(root, "run/a.zg"), "#!/bin/sh\n")
	write(t, filepath.Join(root, "compile-fail/a.zg"), "#!/bin/sh\n")
	write(t, filepath.Join(root, "compile-fail/b.zg"), "refuse")
	write(t, filepath.Join(root, "compile-fail/b.err"), "1:1: no\n")
	var out strings.Builder
	if code := runAll(&out, cc, root, runs, "compile-fail/b.zg"); code != 0 || !strings.Contains(out.String(), "2 Zerg tests") {
		t.Errorf("exit %d, want 0 and 2 tests:\n%s", code, out.String())
	}
}

func TestRunAllContract(t *testing.T) {
	cc, root := filepath.Join(t.TempDir(), "cc"), t.TempDir()
	write(t, cc, compiler)
	write(t, filepath.Join(root, "run/a.zg"), "#!/bin/sh\n")
	write(t, filepath.Join(root, "compile-fail/a.zg"), "refuse")
	write(t, filepath.Join(root, "compile-fail/a.err"), "1:1: expected a value, found '}'\n")
	write(t, filepath.Join(root, "compile-fail/b.zg"), "refuse")
	write(t, filepath.Join(root, "compile-fail/b.err"), "1:1: list is not a type\n")
	write(t, filepath.Join(root, "compile-fail/c.zg"), "#!/bin/sh\n")
	write(t, filepath.Join(root, "compile-fail/c.err"), "1:1: a is not mut\n")
	var out strings.Builder
	runAll(&out, cc, root, contract)
	if says := out.String(); !strings.Contains(says, "compile-fail/a.zg") || !strings.Contains(says, "compile-fail/b.zg") ||
		!strings.Contains(says, "2 Zerg tests") {
		t.Errorf("want compile-fail/a.zg and b.zg only:\n%s", says)
	}
}

func TestRunAllContractWithoutTests(t *testing.T) {
	cc, root := filepath.Join(t.TempDir(), "cc"), t.TempDir()
	write(t, cc, compiler)
	write(t, filepath.Join(root, "run/a.zg"), "#!/bin/sh\n")
	write(t, filepath.Join(root, "compile-fail/c.zg"), "refuse")
	write(t, filepath.Join(root, "compile-fail/c.err"), "1:1: no\n")
	var out strings.Builder
	if code := runAll(&out, cc, root, runs, contract); code != 1 || !strings.Contains(out.String(), "FAIL  contract: no test") {
		t.Errorf("exit %d, want 1 and contract named:\n%s", code, out.String())
	}
}

func TestRunAllByUnknownName(t *testing.T) {
	cc, root := filepath.Join(t.TempDir(), "cc"), t.TempDir()
	write(t, cc, compiler)
	write(t, filepath.Join(root, "run/a.zg"), "#!/bin/sh\n")
	var out strings.Builder
	if code := runAll(&out, cc, root, "run/a.zg", "run/b.zg"); code != 1 || !strings.Contains(out.String(), "FAIL  run/b.zg: is not a test") {
		t.Errorf("exit %d, want 1 and run/b.zg named:\n%s", code, out.String())
	}
}

func TestRunAllWithoutFolder(t *testing.T) {
	var out strings.Builder
	if code := runAll(&out, "sh", filepath.Join(t.TempDir(), "none")); code != 2 {
		t.Errorf("exit %d, want 2:\n%s", code, out.String())
	}
}

func TestRunAllWithoutCompiler(t *testing.T) {
	root := t.TempDir()
	write(t, filepath.Join(root, "run/a.zg"), "")
	var out strings.Builder
	if code := runAll(&out, filepath.Join(root, "none"), root); code != 2 {
		t.Errorf("exit %d, want 2:\n%s", code, out.String())
	}
}

func TestIsContract(t *testing.T) {
	for msg, want := range map[string]bool{
		"unexpected character '\\x07'":                                   true,
		"a number cannot be followed by 'a'":                             true,
		"the comment is not UTF-8":                                       true,
		"the string does not end on its line":                            true,
		`the string has an unknown escape; only \n, \t, \" and \\ exist`: true,
		"the string is not UTF-8":                                        true,
		"nested more than 100 levels deep":                               true,
		"expected a function, found main":                                true,
		"expected the end of the line, found 'fn'":                       true,
		"expected ':=', '=' or '(', found '+'":                           true,
		"expected a statement or '}', found the end of the file":         true,
		"expected ')', found a string":                                   true,
		"expected a value, found the end of the line":                    true,
		"list is not a type":                                             true,
		"expected int, found bool":                                       true,
		"+ cannot take int and str":                                      true,
		"<= cannot take bool and bool":                                   true,
		"arguments of f: expected 1, found 2":                            true,
		"the program has no main":                                        true,
		"main takes no parameters":                                       true,
		"main returns nothing":                                           true,
		"len is a builtin":                                               true,
		"f is already declared":                                          true,
		"len is already a function":                                      true,
		"f is a function, not a value":                                   true,
		"a is not declared":                                              true,
		"a is not a function":                                            true,
		"f can end without a return":                                     true,
		"this is never reached":                                          true,
		"a is not mut":                                                   false,
		"f returns nothing":                                              true,
		"this function returns nothing":                                  false,
		"the result of f is not used":                                    false,
		"the number is too large for int":                                true,
	} {
		if got := (refusal{1, 1, msg}).isContract("a"); got != want {
			t.Errorf("isContract(%q) = %v, want %v", msg, got, want)
		}
	}
}

func TestIsContractOfReturn(t *testing.T) {
	const src = "fn f() -> int {\n\treturn ((true) or g(1))\n}"
	for _, test := range []struct {
		refusal
		want bool
	}{
		{refusal{2, 11, "expected int, found bool"}, false},
		{refusal{2, 11, "the number is too large for int"}, true},
		{refusal{2, 22, "expected bool, found int"}, true},
		{refusal{9, 1, "expected bool, found int"}, true},
	} {
		if got := test.isContract(src); got != test.want {
			t.Errorf("%v: isContract = %v, want %v", test.refusal, got, test.want)
		}
	}
}

func TestTokens(t *testing.T) {
	src := "\n# c\nfn f(a: int) -> str {\n\n\treturn \"a\\\"b\" # c\n}"
	spans, err := tokens(src)
	if err != nil {
		t.Fatal(err)
	}
	var got []string
	for _, s := range spans {
		got = append(got, src[s.start:s.end])
	}
	want := []string{"\n", "fn", "f", "(", "a", ":", "int", ")", "->", "str", "{", "\n", "return", `"a\"b"`, "\n", "}"}
	if !slices.Equal(got, want) {
		t.Errorf("tokens = %q, want %q", got, want)
	}
	if _, err := tokens("fn $"); err == nil {
		t.Error("tokens of a bad byte: no error")
	}
}

func TestCuts(t *testing.T) {
	src := "f(\"ab\")\n"
	all, err := cuts(src)
	if err != nil {
		t.Fatal(err)
	}
	var got []string
	for _, c := range all {
		got = append(got, c.src)
	}
	want := []string{
		"", "f", "f(", "f(\"", "f(\"a", "f(\"ab", "f(\"ab\"", "f(\"ab\")", "f(\"ab\")\n",
		"(\"ab\")\n", "f\"ab\")\n", "f()\n", "f(\"ab\"\n", "f(\"ab\")",
	}
	if !slices.Equal(got, want) {
		t.Errorf("cuts = %q, want %q", got, want)
	}
	if all[3].what != "the first 3 bytes, up to 1:4" || all[11].what != `without "\"ab\"" at 1:3` {
		t.Errorf("cuts are named %q and %q", all[3].what, all[11].what)
	}
}

func TestCompare(t *testing.T) {
	const path = "/tmp/a.zg"
	syntaxError := result{code: 1, stderr: path + ":1:4: expected a name, found '('\n"}
	nameError := result{code: 1, stderr: path + ":2:7: a is not declared\n"}
	typeError := result{code: 1, stderr: path + ":2:9: + cannot take int and str\n"}
	returnError := result{code: 1, stderr: path + ":2:9: expected int, found bool\n"}
	otherError := result{code: 1, stderr: path + ":2:2: a is not mut\n"}
	for _, test := range []struct {
		name         string
		zerg0, zerg  result
		contract, ok bool
	}{
		{"both accept", result{}, result{}, false, true},
		{"the same syntax error", syntaxError, syntaxError, true, true},
		{"the same name error", nameError, nameError, true, true},
		{"another place", syntaxError, result{code: 1, stderr: path + ":1:5: expected a name, found '('\n"}, true, false},
		{"another exit code", syntaxError, result{code: 3, stderr: syntaxError.stderr}, true, false},
		{"zerg accepts", syntaxError, result{}, true, false},
		{"only the first line counts", syntaxError, result{code: 1, stderr: syntaxError.stderr + "more\n"}, true, true},
		{"a name error, zerg accepts", nameError, result{}, true, false},
		{"a type error, zerg accepts", typeError, result{}, true, false},
		{"the type of a return, zerg accepts", returnError, result{}, false, true},
		{"zerg0 accepts, zerg refuses a return", result{}, returnError, false, false},
		{"another check, zerg accepts", otherError, result{}, false, true},
		{"another check, zerg finds a name", otherError, nameError, false, true},
		{"another check, zerg finds syntax", otherError, syntaxError, false, false},
		{"zerg0 refuses without a place", result{code: 1, stderr: "no C compiler\n"}, result{}, false, false},
		{"zerg0 fails on its C", result{code: 3, stderr: "internal error\n"}, result{}, false, true},
		{"zerg0 accepts, zerg finds syntax", result{}, syntaxError, false, false},
		{"zerg0 accepts, zerg finds a name", result{}, nameError, false, false},
		{"zerg0 accepts, cc refuses zerg", result{},
			result{code: 1, stderr: "<stdin>:1:1: error: expected a value, found x\n"}, false, true},
	} {
		contract, err := compare(path, "fn f() -> int {\n\treturn true\n}\n", test.zerg0, test.zerg)
		if contract != test.contract || (err == nil) != test.ok {
			t.Errorf("%s: compare = %v, %v; want %v and ok %v", test.name, contract, err, test.contract, test.ok)
		}
	}
}

// zerg0 stands in for zerg0 in the differential check: it refuses a program without "main",
// and writes the program at -o.
const zerg0 = `#!/bin/sh
grep -q main "$2" || { echo "$2:1:1: expected a function, found x" >&2; exit 1; }
cp "$2" "$4"
`

// sameOut is zerg0, but finds a syntax error in a program unless zerg0 wrote it at its -o.
const sameOut = `#!/bin/sh
grep -q main "$2" || { echo "$2:1:1: expected a function, found x" >&2; exit 1; }
[ -e "$4" ] || { echo "$2:1:1: expected a name, found x" >&2; exit 1; }
`

func TestDiffAll(t *testing.T) {
	const main = "fn main() {\n}\n"
	bin := t.TempDir()
	write(t, filepath.Join(bin, "zerg0"), zerg0)
	write(t, filepath.Join(bin, "same"), zerg0)
	write(t, filepath.Join(bin, "accepts"), "#!/bin/sh\n")
	write(t, filepath.Join(bin, "sameOut"), sameOut)
	for _, test := range []struct {
		name, zerg0, zerg string
		files             map[string]string
		code              int
		says              string
	}{
		{"nothing is checked out", "zerg0", "same", nil, 0, "SKIP"},
		{"no program", "zerg0", "same", map[string]string{"README.md": ""}, 1, "no program"},
		{"the same", "zerg0", "same", map[string]string{"run/a.zg": main}, 0,
			"19 cuts of 1 programs with"},
		{"the contract cuts", "zerg0", "same", map[string]string{"run/a.zg": main}, 0,
			"4 refused by the contract, 0 differ"},
		{"the same -o", "zerg0", "sameOut", map[string]string{"run/a.zg": main}, 0, "0 differ"},
		{"no cut is refused", "accepts", "accepts", map[string]string{"run/a.zg": main}, 1,
			"FAIL  zerg0 refuses no cut"},
		{"zerg accepts", "zerg0", "accepts", map[string]string{"run/a.zg": main}, 1,
			`FAIL  run/a.zg, the first 3 bytes, up to 1:4: zerg0 exits 1`},
		{"no tokens", "zerg0", "same", map[string]string{"run/a.zg": "fn $"}, 1, "starts no token"},
	} {
		t.Run(test.name, func(t *testing.T) {
			root := t.TempDir()
			for name, text := range test.files {
				write(t, filepath.Join(root, name), text)
			}
			var out strings.Builder
			code := diffAll(&out, filepath.Join(bin, test.zerg0), filepath.Join(bin, test.zerg), root)
			if code != test.code || !strings.Contains(out.String(), test.says) {
				t.Errorf("exit %d, want %d and %q in:\n%s", code, test.code, test.says, out.String())
			}
		})
	}
}

func write(t *testing.T, path, text string) {
	t.Helper()
	if err := os.MkdirAll(filepath.Dir(path), 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(path, []byte(text), 0o755); err != nil {
		t.Fatal(err)
	}
}
