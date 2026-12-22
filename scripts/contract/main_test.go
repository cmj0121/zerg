// SPDX-License-Identifier: MIT
// Copyright (c) 2026 cmj

package main

import (
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"testing"
)

func TestCheckNames(t *testing.T) {
	for _, test := range []struct{ name, c, says string }{
		{"what zerg writes", "#include \"zerg.h\"\nint64_t f_printf(bool v_while) {\nZG_LITERAL(l1, \"malloc\");\n" +
			"int64_t t12 = INT64_C(1);\nreturn t12;\n}\n", ""},
		{"what zerg0 writes", "#line 3 \"a.zg\"\nint64_t t1 = INT64_C(1);\n", ""},
		{"a character", `static const char d1[] = {'x', '\'', 'y', 0};`, ""},
		{"a header", "#include <stdio.h>\n", "<stdio.h>"},
		{"a function of C", `int main(void) { puts(""); }`, "puts"},
		{"a name of its own", "int64_t count = 0;", "count"},
		{"an extension", "__auto_type t1 = 1;", "__auto_type"},
		{"a function of the runtime it does not need", "zg_other();", "zg_other"},
	} {
		check(t, test.name, checkNames(test.c), test.says)
	}
}

func TestCheckUses(t *testing.T) {
	list := listed("`remove`\n| Header | Functions |\n| `<stdio.h>` | `puts`, `fclose` |\n| | `_Noreturn` |\n")
	for _, test := range []struct{ name, c, says string }{
		{"what is listed", "#include <stdio.h>\nstatic _Noreturn void stop(int a) {\nif (a) { puts(\"\"); }\nzg_end();\n}\n" +
			"void f_a(void) { stop(1); }", ""},
		{"a comment", "// uses fork()\n/* and\nwait() */", ""},
		{"a header", "#include <mach-o/dyld.h>\n", "<mach-o/dyld.h>"},
		{"a function", "void f_a(void) { fork (); }", "fork"},
		{"a function named only in the text", "void f_a(void) { remove(0); }", "remove"},
		{"the platform", "#ifdef __APPLE__\n#endif\n", "__APPLE__"},
		{"an extension", "int a __attribute__((unused));", "__attribute__"},
	} {
		check(t, test.name, checkUses(test.c, list), test.says)
	}
}

func TestCompile(t *testing.T) {
	cc, err := exec.LookPath("cc")
	if err != nil {
		t.Skip(err)
	}
	for _, test := range []struct{ name, c, says string }{
		{"C17", "int main(void) { return 0; }\n", ""},
		{"a warning", "int main(void) { int a; return 0; }\n", "unused"},
		{"a statement expression", "int main(void) { return ({ 0; }); }\n", "-std=c17"},
	} {
		dir := t.TempDir()
		source := filepath.Join(dir, "a.c")
		if err := os.WriteFile(source, []byte(test.c), 0o644); err != nil {
			t.Fatal(err)
		}
		check(t, test.name, compile(cc, source, filepath.Join(dir, "a.o")), test.says)
	}
}

// check wants no error when says is empty, or else one that says it.
func check(t *testing.T, name string, err error, says string) {
	t.Helper()
	if (err == nil) != (says == "") || err != nil && !strings.Contains(err.Error(), says) {
		t.Errorf("%s: %v, want %q", name, err, says)
	}
}
