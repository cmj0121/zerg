// SPDX-License-Identifier: MIT
// Copyright (c) 2026 cmj

package main

import (
	"os"
	"path/filepath"
	"slices"
	"strings"
	"testing"
	"time"
)

// compiler stands in for a compiler of Zerg: its programs are shell scripts. It refuses a
// program that starts with "refuse", and wrongly writes one that starts with "refuse both" or
// hides the name of the file for "refuse it", the line of the source for "refuse bare" or the why for
// "refuse only". For "refuse other" the mistake is in a/b.zg beside it.
const compiler = `#!/bin/sh
case $(head -n 1 "$2") in
"refuse both") cp "$2" "$4"; printf '%s:1:1: no [E101]\n  |\n1 | refuse both\n  | ^^^^^^\n  why: so\n' "$2" >&2; exit 1 ;;
"refuse it") echo "1:1: no [E101]" >&2; exit 1 ;;
"refuse bare") echo "$2:1:1: no [E101]" >&2; exit 1 ;;
"refuse only") printf '%s:1:1: no [E101]\n  |\n1 | refuse only\n  | ^^^^^^\n' "$2" >&2; exit 1 ;;
"refuse other") printf '%s/a/b.zg:3:5: no [E101]\n  |\n3 | the end\n  |     ^^^\n  why: so\n' "$(dirname "$2")" >&2; exit 1 ;;
refuse) printf '%s:1:1: no [E101]\n  |\n1 | refuse\n  | ^^^^^^\n  why: so\n' "$2" >&2; exit 1 ;;
esac
cp "$2" "$4" && chmod +x "$4"
`

// What compiler shows below the first line of a refusal.
const (
	marked      = "  |\n1 | refuse\n  | ^^^^^^\n  why: so\n"
	markedBoth  = "  |\n1 | refuse both\n  | ^^^^^^\n  why: so\n"
	markedOnly  = "  |\n1 | refuse only\n  | ^^^^^^\n"
	markedOther = "  |\n3 | the end\n  |     ^^^\n  why: so\n"
)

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
		{"runs and prints", map[string]string{"run/a.zg": sh + "echo hi", "run/a.out": "hi\n"}, 0, "ok"},
		{"runs and prints less", map[string]string{"run/a.zg": sh, "run/a.out": "hi\n"}, 1, `writes "" to stdout, not "hi\n"`},
		{"raises and prints", map[string]string{"run-fail/a.zg": sh + "echo hi; exit 2", "run-fail/a.err": "", "run-fail/a.out": "hi\n"}, 0, "ok"},
		{"is refused and prints", map[string]string{"compile-fail/a.zg": "refuse", "compile-fail/a.err": "1:1: no [E101]\n" + marked, "compile-fail/a.out": ""}, 1, "never runs"},
		{"an output without a test", map[string]string{"run/a.zg": sh, "run/b.out": ""}, 1, "FAIL  run/b.out: has no .zg file or folder"},
		{"runs and is killed", map[string]string{"run/a.zg": sh + "kill -9 $$"}, 1, "killed"},
		{"runs and is refused", map[string]string{"run/a.zg": "refuse"}, 1, "the compiler exits 1, not 0"},

		{"raises", map[string]string{"run-fail/a.zg": sh + "echo no >&2; exit 2", "run-fail/a.err": "no\n"}, 0, "ok"},
		{"raises and ends well", map[string]string{"run-fail/a.zg": sh, "run-fail/a.err": ""}, 1, "exits 0, not 2"},
		{"raises without a reason", map[string]string{"run-fail/a.zg": sh + "exit 2"}, 1, "a.err"},

		{"is refused", map[string]string{"compile-fail/a.zg": "refuse", "compile-fail/a.err": "1:1: no [E101]\n" + marked}, 0, "ok"},
		{"is refused elsewhere", map[string]string{"compile-fail/a.zg": "refuse", "compile-fail/a.err": "2:1: no [E101]\n" + marked}, 1, "2:1: no"},
		{"is refused without a file", map[string]string{"compile-fail/a.zg": "refuse it", "compile-fail/a.err": "1:1: no [E101]\n"}, 1, `says "1:1: no [E101]\n"`},
		{"is refused and written", map[string]string{"compile-fail/a.zg": "refuse both", "compile-fail/a.err": "1:1: no [E101]\n" + markedBoth}, 1, "still wrote"},
		{"is refused without the line", map[string]string{"compile-fail/a.zg": "refuse bare", "compile-fail/a.err": "1:1: no [E101]\n"}, 1, "the compiler shows"},
		{"is refused without a why", map[string]string{"compile-fail/a.zg": "refuse only", "compile-fail/a.err": "1:1: no [E101]\n" + markedOnly}, 1, "does not end with one why"},
		{"is refused without a reason", map[string]string{"compile-fail/a.zg": "refuse"}, 1, "a.err"},
		{"is not refused", map[string]string{"compile-fail/a.zg": sh, "compile-fail/a.err": ""}, 1, "exits 0, not 1"},

		{"one of two fails", map[string]string{"run/a.zg": sh + "exit 2", "run/b.zg": sh}, 1, "2 Zerg tests"},
		{"a test out of place", map[string]string{"run/a.zg": sh, "runs/b.zg": sh}, 1, "is not in a folder"},
		{"a reason without a test", map[string]string{"run/a.zg": sh, "run/b.err": ""}, 1, "FAIL  run/b.err: has no .zg file or folder"},

		{"a folder runs", map[string]string{"run/a/main.zg": sh + "echo hi >&2", "run/a/b.zg": "refuse", "run/a/c/main.zg": "refuse",
			"run/a.err": "hi\n"}, 0, "ok    run/a\n1 Zerg tests"},
		{"a folder says more", map[string]string{"run/a/main.zg": sh + "echo hi >&2"}, 1, `FAIL  run/a: the program says "hi\n"`},
		{"a folder raises", map[string]string{"run-fail/a/main.zg": sh + "echo no >&2; exit 2", "run-fail/a.err": "no\n"}, 0, "ok    run-fail/a\n"},
		{"a folder is refused", map[string]string{"compile-fail/a/main.zg": "refuse", "compile-fail/a.err": "main.zg:1:1: no [E101]\n" + marked}, 0, "ok    compile-fail/a\n"},
		{"a folder is refused in another file", map[string]string{"compile-fail/a/main.zg": "refuse other", "compile-fail/a/a/b.zg": "\n\nthe end",
			"compile-fail/a.err": "a/b.zg:3:5: no [E101]\n" + markedOther}, 0, "ok"},
		{"a folder is refused in main.zg, not another file", map[string]string{"compile-fail/a/main.zg": "refuse", "compile-fail/a.err": "a/b.zg:1:1: no [E101]\n" + marked}, 1,
			"FAIL  compile-fail/a: the compiler says"},
		{"a folder is refused in another file, not main.zg", map[string]string{"compile-fail/a/main.zg": "refuse other", "compile-fail/a.err": "main.zg:3:5: no [E101]\n" + markedOther}, 1,
			"FAIL  compile-fail/a: the compiler says"},
		{"a folder is refused without a file", map[string]string{"compile-fail/a/main.zg": "refuse", "compile-fail/a.err": "1:1: no [E101]\n"}, 1,
			"FAIL  compile-fail/a: the compiler says"},
		{"a folder without main.zg", map[string]string{"run/a.zg": sh, "run/b/c.zg": sh, "run/b/c/main.zg": sh}, 1, "FAIL  run/b: has no main.zg"},
		{"a reason inside a folder", map[string]string{"run/a/main.zg": sh, "run/a/main.err": ""}, 1, "FAIL  run/a/main.err: is inside a test"},
		{"a file and a folder in run", map[string]string{"run/a.zg": sh, "run/a/main.zg": sh}, 1, "FAIL  run/a: has the same name as run/a.zg"},
		{"a file and a folder in run-fail", map[string]string{"run-fail/a.zg": sh, "run-fail/a/main.zg": sh}, 1, "FAIL  run-fail/a: has the same name"},
		{"a file and a folder in compile-fail", map[string]string{"compile-fail/a.zg": sh, "compile-fail/a/main.zg": sh}, 1, "FAIL  compile-fail/a: has the same name"},
		{"a folder out of place", map[string]string{"run/a.zg": sh, "runs/b/main.zg": sh}, 1, "FAIL  runs/b/main.zg: is not in a folder"},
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
	write(t, filepath.Join(root, "compile-fail/b.err"), "1:1: no [E101]\n"+marked)
	var out strings.Builder
	if code := runAll(&out, cc, root, runs, "compile-fail/b.zg"); code != 0 || !strings.Contains(out.String(), "2 Zerg tests") {
		t.Errorf("exit %d, want 0 and 2 tests:\n%s", code, out.String())
	}
}

func TestRunAllByFolderName(t *testing.T) {
	cc, root := filepath.Join(t.TempDir(), "cc"), t.TempDir()
	write(t, cc, compiler)
	write(t, filepath.Join(root, "run/a.zg"), "refuse")
	write(t, filepath.Join(root, "run/two_files/main.zg"), "#!/bin/sh\n")
	write(t, filepath.Join(root, "run/two_files/lexer.zg"), "refuse")
	var out strings.Builder
	if code := runAll(&out, cc, root, "run/two_files"); code != 0 || !strings.Contains(out.String(), "ok    run/two_files\n1 Zerg tests") {
		t.Errorf("exit %d, want 0 and only run/two_files:\n%s", code, out.String())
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
	spans, err = tokens("a**-b//c%d*e")
	if want := []span{{0, 1}, {1, 3}, {3, 4}, {4, 5}, {5, 7}, {7, 8}, {8, 9}, {9, 10}, {10, 11}, {11, 12}}; err != nil || !slices.Equal(spans, want) {
		t.Errorf("tokens = %v, %v, want %v", spans, err, want)
	}
	spans, err = tokens("0xF<<a>>~b&c|d^e")
	if want := []span{{0, 3}, {3, 5}, {5, 6}, {6, 8}, {8, 9}, {9, 10}, {10, 11}, {11, 12}, {12, 13}, {13, 14}, {14, 15}, {15, 16}}; err != nil || !slices.Equal(spans, want) {
		t.Errorf("tokens = %v, %v, want %v", spans, err, want)
	}
	spans, err = tokens(`f"{{{a+'}'}\"}}"+f"{'"'}"f"" f`)
	if want := []span{{0, 16}, {16, 17}, {17, 25}, {25, 28}, {29, 30}}; err != nil || !slices.Equal(spans, want) {
		t.Errorf("tokens = %v, %v, want %v", spans, err, want)
	}
	spans, err = tokens("1.5/2e-7-0.25e3//a.b(1)")
	if want := []span{{0, 3}, {3, 4}, {4, 8}, {8, 9}, {9, 15}, {15, 17}, {17, 18}, {18, 19}, {19, 20}, {20, 21}, {21, 22}, {22, 23}}; err != nil || !slices.Equal(spans, want) {
		t.Errorf("tokens = %v, %v; want %v", spans, err, want)
	}
	spans, err = tokens("0..=n.x..1.5")
	if want := []span{{0, 1}, {1, 4}, {4, 5}, {5, 6}, {6, 7}, {7, 9}, {9, 12}}; err != nil || !slices.Equal(spans, want) {
		t.Errorf("tokens = %v, %v; want %v", spans, err, want)
	}
	spans, err = tokens(`b 'a'b'\''`)
	if want := []span{{0, 1}, {2, 5}, {5, 10}}; err != nil || !slices.Equal(spans, want) {
		t.Errorf("tokens = %v, %v, want %v", spans, err, want)
	}
	for _, src := range []string{"fn $", "''", "b'ab'", "b'é'", "'\xc3'", `"\"`, `"\a"`, "\"\xc3\"", "a && b", "01", "0x"} {
		if _, err := tokens(src); err == nil {
			t.Errorf("tokens of %q: no error", src)
		}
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
	if all, err := cuts("b'a'"); err != nil || len(all) != 6 {
		t.Errorf("cuts of a character = %v, %v, want 5 places and 1 removal", all, err)
	}
	if all, err := cuts("a[0]"); err != nil || len(all) != 9 {
		t.Errorf("cuts of an index = %v, %v, want 5 places and 4 removals", all, err)
	}
	if all, err := cuts(`f"{a}"`); err != nil || len(all) != 8 {
		t.Errorf("cuts of an f-string = %v, %v, want 7 places and 1 removal", all, err)
	}
	if all[3].what != "the first 3 bytes, up to 1:4" || all[11].what != `without "\"ab\"" at 1:3` {
		t.Errorf("cuts are named %q and %q", all[3].what, all[11].what)
	}
}

func TestExcerpt(t *testing.T) {
	for _, test := range []struct {
		name, src string
		line, col int
		want      string // empty when the place is not in the source
	}{
		{"a token", "fn main {}\n", 1, 9, "  |\n1 | fn main {}\n  |         ^\n"},
		{"a long token", "x = count + 1", 1, 5, "  |\n1 | x = count + 1\n  |     ^^^^^\n"},
		{"a wider number of the line", strings.Repeat("\n", 9) + "a b", 10, 3, "   |\n10 | a b\n   |   ^\n"},
		{"after tabs", "\ta\tb c", 1, 4, "  |\n1 | \ta\tb c\n  | \t \t^\n"},
		{"a tab in a token", "\"a\tb\"", 1, 1, "  |\n1 | \"a\tb\"\n  | ^^\t^^\n"},
		{"at a tab", "\t# a", 1, 1, "  |\n1 | \t# a\n  | ^\n"},
		{"after characters that are not ASCII", "\"é中\" b", 1, 9, "  |\n1 | \"é中\" b\n  |      ^\n"},
		{"a token that is not ASCII", "\"é中\" b", 1, 1, "  |\n1 | \"é中\" b\n  | ^^^^\n"},
		{"a character that starts no token", "中 b", 1, 1, "  |\n1 | 中 b\n  | ^\n"},
		{"a string without an end", "\"ab", 1, 1, "  |\n1 | \"ab\n  | ^\n"},
		{"the end of a line", "ab \ncd", 1, 4, "  |\n1 | ab \n  |    ^\n"},
		{"an empty line", "ab\n\n", 2, 1, "  |\n2 |\n  | ^\n"},
		{"the end of a file", "ab", 1, 3, "  |\n1 | ab\n  |   ^\n"},
		{"the end of a file with a line end", "ab\n", 2, 1, "  |\n2 |\n  | ^\n"},
		{"an empty file", "", 1, 1, "  |\n1 |\n  | ^\n"},
		{"what a terminal obeys", "\x1b\x00\x7f\u009b\xff b\r", 1, 8, "  |\n1 | \ufffd\ufffd\ufffd\ufffd\ufffd b\ufffd\n  |       ^\n"},
		{"no such line", "ab", 2, 1, ""},
		{"no such column", "ab", 1, 4, ""},
	} {
		got, err := excerpt(test.src, test.line, test.col)
		if got != test.want || (err != nil) != (test.want == "") {
			t.Errorf("%s: excerpt = %q, %v; want %q", test.name, got, err, test.want)
		}
	}
}

func TestAnswer(t *testing.T) {
	path := filepath.Join(t.TempDir(), "a.zg")
	write(t, path, "fn (")
	const marked = "  |\n1 | fn (\n  |    ^\n"
	const shown = marked + "  why: so\n"
	for _, test := range []struct {
		name string
		got  result
		want string // empty when it is no answer
	}{
		{"accepts", result{}, "ok"},
		{"refuses", result{code: 1, stderr: path + ":1:4: expected a name, found '(' [E101]\n" + shown}, "1:4: expected a name, found '(' [E101]"},
		{"says no line", result{code: 1, stderr: path + ":1:4: no [E101]\n"}, ""},
		{"marks another place", result{code: 1, stderr: path + ":1:4: no [E101]\n  |\n1 | fn (\n  | ^^\n"}, ""},
		{"shows a color", result{code: 1, stderr: path + ":1:4: no [E101]\n  |\n1 | fn (\n  |    \x1b[31m^\x1b[0m\n"}, ""},
		{"says how to go on", result{code: 1, stderr: path + ":1:4: no [E101]\n" + shown + "  help: write f\n"}, "1:4: no [E101]"},
		{"says no code", result{code: 1, stderr: path + ":1:4: no\n" + shown}, ""},
		{"says a code before the reason", result{code: 1, stderr: path + ":1:4: [E101] no\n" + shown}, ""},
		{"says a code of two digits", result{code: 1, stderr: path + ":1:4: no [E10]\n" + shown}, ""},
		{"says no why", result{code: 1, stderr: path + ":1:4: no [E101]\n" + marked}, ""},
		{"says an empty why", result{code: 1, stderr: path + ":1:4: no [E101]\n" + marked + "  why: \n"}, ""},
		{"says only a help", result{code: 1, stderr: path + ":1:4: no [E101]\n" + marked + "  help: write f\n"}, ""},
		{"says an empty help", result{code: 1, stderr: path + ":1:4: no [E101]\n" + shown + "  help: \n"}, ""},
		{"says two whys", result{code: 1, stderr: path + ":1:4: no [E101]\n" + shown + "  why: so\n"}, ""},
		{"says more", result{code: 1, stderr: path + ":1:4: no [E101]\n" + shown + "more\n"}, ""},
		{"refuses with another exit code", result{code: 3, stderr: path + ":1:4: no [E101]\n" + shown}, ""},
		{"refuses on stdout", result{code: 1, stdout: "no\n", stderr: path + ":1:4: no [E101]\n" + shown}, ""},
		{"refuses without a place", result{code: 1, stderr: "no C compiler\n"}, ""},
		{"writes wrong C", result{code: 3, stderr: "internal error: no [E101]\n"}, ""},
		{"accepts and speaks", result{stderr: "<stdin>:1:1: warning: no [E101]\n"}, ""},
	} {
		got, err := answer(path, test.got)
		if got != test.want || (err != nil) != (test.want == "") {
			t.Errorf("%s: answer = %q, %v; want %q", test.name, got, err, test.want)
		}
	}
}

// The compilers of the cuts: each refuses a program without "main". Such a cut is empty, or starts
// with "fn".
const (
	showCut  = `case $(head -n 1 "$2") in "") printf '  |\n1 |\n  | ^\n  why: so\n' ;; *) printf '  |\n1 | %s\n  | ^^\n  why: so\n' "$(head -n 1 "$2")" ;; esac >&2; `
	cutter   = "#!/bin/sh\ngrep -q main \"$2\" || { echo \"$2:1:1: expected a function [E101]\" >&2; " + showCut + "exit 1; }\n"
	reworded = "#!/bin/sh\ngrep -q main \"$2\" || { echo \"$2:1:1: no function [E101]\" >&2; " + showCut + "exit 1; }\n"
	crashes  = "#!/bin/sh\ngrep -q main \"$2\" || { echo \"internal error\" >&2; exit 3; }\n"
)

func TestCutAll(t *testing.T) {
	const main = "fn main() {\n}\n"
	bin := t.TempDir()
	write(t, filepath.Join(bin, "cutter"), cutter)
	write(t, filepath.Join(bin, "accepts"), "#!/bin/sh\n")
	write(t, filepath.Join(bin, "reworded"), reworded)
	write(t, filepath.Join(bin, "crashes"), crashes)
	for _, test := range []struct {
		name, compiler string
		change         map[string]string // files written after the record; an empty one is removed
		code           int
		says           string
	}{
		{"the same", "cutter", nil, 0, "19 cuts of 1 programs with"},
		{"accepts a cut", "accepts", nil, 1,
			"FAIL  run/a.zg, the first 3 bytes, up to 1:4 => ok, not 1:1: expected a function [E101]\n"},
		{"says it in other words", "reworded", nil, 1, "4 failed"},
		{"crashes", "crashes", nil, 1, "the compiler exits 3"},
		{"no record", "cutter", map[string]string{"cuts/a.txt": ""}, 1, "FAIL  run/a.zg: has no record"},
		{"a new program", "cutter", map[string]string{"run/b.zg": main}, 1, "FAIL  run/b.zg: has no record"},
		{"a changed program", "cutter", map[string]string{"run/a.zg": main + "# c\n"}, 1, "the record is of other cuts"},
		{"a broken record", "cutter", map[string]string{"cuts/a.txt": "\n"}, 1, "the record is of other cuts"},
		{"a record without a program", "cutter", map[string]string{"cuts/b.txt": "x"}, 1, "FAIL  cuts/b.txt: is not"},
		{"no program", "cutter", map[string]string{"run/a.zg": ""}, 1, "no program is found"},
		{"no tokens", "cutter", map[string]string{"run/a.zg": "fn $"}, 1, "starts no token"},
	} {
		t.Run(test.name, func(t *testing.T) {
			root := t.TempDir()
			write(t, filepath.Join(root, "run/a.zg"), main)
			var out strings.Builder
			if code := cutAll(&out, filepath.Join(bin, "cutter"), root, true); code != 0 {
				t.Fatalf("record: exit %d:\n%s", code, out.String())
			}
			for name, text := range test.change {
				path := filepath.Join(root, name)
				if text != "" {
					write(t, path, text)
				} else if err := os.Remove(path); err != nil {
					t.Fatal(err)
				}
			}
			out.Reset()
			code := cutAll(&out, filepath.Join(bin, test.compiler), root, false)
			if code != test.code || !strings.Contains(out.String(), test.says) {
				t.Errorf("exit %d, want %d and %q in:\n%s", code, test.code, test.says, out.String())
			}
		})
	}
}

func TestCutAllNothingCheckedOut(t *testing.T) {
	var out strings.Builder
	if code := cutAll(&out, "sh", t.TempDir(), false); code != 0 || !strings.Contains(out.String(), "SKIP") {
		t.Errorf("exit %d, want 0 and SKIP:\n%s", code, out.String())
	}
}

func TestRecord(t *testing.T) {
	bin, root := t.TempDir(), t.TempDir()
	write(t, filepath.Join(bin, "cutter"), cutter)
	write(t, filepath.Join(bin, "crashes"), crashes)
	write(t, filepath.Join(root, "run/a.zg"), "main")
	write(t, filepath.Join(root, "cuts/gone.txt"), "x")
	var out strings.Builder
	if code := cutAll(&out, filepath.Join(bin, "crashes"), root, true); code != 1 {
		t.Errorf("a crash: exit %d, want 1:\n%s", code, out.String())
	}
	if _, err := os.Stat(filepath.Join(root, "cuts/gone.txt")); err != nil {
		t.Errorf("a crash changes the records: %v", err)
	}
	if code := cutAll(&out, filepath.Join(bin, "cutter"), root, true); code != 0 {
		t.Errorf("exit %d, want 0:\n%s", code, out.String())
	}
	if _, err := os.Stat(filepath.Join(root, "cuts/gone.txt")); err == nil {
		t.Error("the record of a program that is gone is left")
	}
	const want = "the first 0 bytes, up to 1:1 => 1:1: expected a function [E101]\n" +
		"the first 4 bytes, up to 1:5 => ok\n" +
		"without \"main\" at 1:1 => 1:1: expected a function [E101]\n"
	if got, err := os.ReadFile(filepath.Join(root, "cuts/a.txt")); err != nil || string(got) != want {
		t.Errorf("the record is %q, %v; want %q", got, err, want)
	}
}

func TestLimits(t *testing.T) {
	const loop = "perl -e '1 while 1'"
	for _, test := range []struct {
		name   string
		limits limits
		script string
		says   string // "" for a command that is not stopped
	}{
		{"too much CPU time", limits{time.Second, time.Minute}, "exec " + loop, "sh takes longer than 1s"},
		{"too much CPU time of a child", limits{time.Second, time.Minute}, loop + "; exit 0", "sh takes longer than 1s"},
		{"a hang without CPU time", limits{time.Minute, time.Second}, "exec sleep 60", "sh takes longer than 1s"},
		{"only a long real time", limits{time.Second, time.Minute}, "sleep 2; exit 3", ""},
	} {
		t.Run(test.name, func(t *testing.T) {
			t.Parallel()
			got, err := test.limits.execute(nil, "sh", "-c", test.script)
			switch {
			case test.says == "" && (err != nil || got.code != 3):
				t.Errorf("it gives %+v and %v, not the exit code 3", got, err)
			case test.says != "" && (err == nil || err.Error() != test.says):
				t.Errorf("it gives %+v and %v, not %q", got, err, test.says)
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
