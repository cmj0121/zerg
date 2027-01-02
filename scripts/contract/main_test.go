// SPDX-License-Identifier: MIT
// Copyright (c) 2026 cmj

package main

import (
	"os"
	"os/exec"
	"path/filepath"
	"slices"
	"strings"
	"testing"
)

func TestCheckNames(t *testing.T) {
	for _, test := range []struct{ name, c, says string }{
		{"what zerg writes", "#include \"zerg.h\"\nint64_t f_printf(bool v_while) {\nZG_LITERAL(l1, \"malloc\");\n" +
			"int64_t t12 = INT64_C(1);\nreturn t12;\n}\n", ""},
		{"what zerg0 writes", "#line 3 \"a.zg\"\nint64_t t1 = INT64_C(1);\n", ""},
		{"a function of a module", "int64_t t1 = m1a1b_f();\n", ""},
		{"a function of the standard library", "zg_str *std2io_read_file(zg_str *v_path) {\nreturn zg_read_file(v_path);\n}\n" +
			"void std2io_write_file(zg_str *v_path, zg_str *v_s) {\nzg_write_file(v_path, v_s);\n}\n", ""},
		{"int.zg", "int64_t zg_add(int64_t v_a, int64_t v_b, const char *v_at) {\nint64_t t1 = zg_unchecked_add(v_a, std2zg3int_least());\nconst char *t2 = v_at;\nzg_raise(&l1, &l2, t2);\nreturn t1;\n}\n", ""},
		{"str.zg", "int64_t f_len(void *v_s) {\nint64_t v_length = (*(int64_t *)((void *)((char *)v_s + INT64_C(8))));\nzg_drop(v_s);\nreturn v_length;\n}\n", ""},
		{"a read of a str", "int64_t t3 = zg_len(v_s);\nint64_t t5 = zg_byte_at((*v_p).v_s, t4);\n", ""},
		{"the state of the runtime", "*(int64_t *)((void *)&zg_globals) = INT64_C(1);\nvoid *t1 = zg_state();\n", ""},
		{"a new str", "void *v_s = (zg_allocate((v_size + INT64_C(25))));\nzg_copy_bytes(v_s, v_from, v_size);\nzg_free(v_s);\nzg_new_str(zg_str_of(v_s, v_size));\n", ""},
		{"the memory in the C of zerg0", "void *t1 = zg_load_address(zg_offset(v_s, t0));\nzg_store_byte(t1, zg_load_byte(t1));\nbool t2 = zg_same_bytes(t1, t1, t0);\nint64_t t3 = zg_find_byte(t1, t0, t0, t0);\n", ""},
		{"a variable that shadows another", "int64_t v57_a = v_a;\n", ""},
		{"a break and a continue", "n9:;\nfor (;;) {\ngoto n9;\ngoto b9;\n}\nb9:;\n", ""},
		{"the runes of a str", "int64_t t9 = 0;\nfor (;;) {\nuint32_t v_c;\nif (!zg_next_rune(t8, &t9, &v_c)) {\nbreak;\n}\n}\n", ""},
		{"an enum that contains itself", "struct box_f_Tree {\nzg_box v_box;\n};\nvoid empty_f_Tree(zg_box *v_box);\n" +
			"void drop_f_Tree(type_f_Tree v_all) {\nzg_drop_box(&v_all->v_box);\n}\n", ""},
		{"a new box", "type_f_Tree t1 = zg_box_of(&(struct box_f_Tree){.v_box = {1, 0, empty_f_Tree}, .v_case = 0}, sizeof(struct box_f_Tree));\n" +
			"zg_empty_box(v_first);\n", ""},
		{"a name without a size", "mab_f();\n", "mab_f"},
		{"the arithmetic", "int64_t t3 = zg_pow(t1, t2, \"a.zg:1:2\\000a ** b\");\nint64_t t4 = zg_mod(t1, zg_div(t1, t2, \"\"), \"\");", ""},
		{"the unsigned types", "uint8_t t3 = zg_add_unsigned(UINT8_MAX, t1, t2);\nuint32_t t4 = UINT64_C(5);\n" +
			"uint64_t t5 = zg_int_to_unsigned(UINT64_MAX, t1);\nzg_str *t6 = zg_rune_to_str(t4);", ""},
		{"the bits", "int64_t t3 = zg_xor(zg_or(t1, t2), zg_not(zg_shl(zg_and(t1, t2), t2)));\n" +
			"uint8_t t4 = zg_shr_unsigned(UINT8_MAX, UINT64_C(0x0FF), t2);", ""},
		{"the floats", "double t3 = zg_add_float(1.5, zg_quotient(t1, t2));\nint64_t t4 = zg_div_float(t3, zg_int_to_float(t1));\n" +
			"zg_str *t5 = zg_float_to_str(zg_neg_float(1e-9));\nint64_t t6 = zg_neg(5u);", ""},
		{"a float operation it does not have", "zg_mod_float();", "zg_mod_float"},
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

func TestAccepted(t *testing.T) {
	root := t.TempDir()
	for _, name := range []string{
		"run/a.zg", "run/b/main.zg", "run/b/other.zg", "run/b/c/main.zg", "run-fail/d/main.zg", "compile-fail/e.zg",
	} {
		path := filepath.Join(root, name)
		if err := os.MkdirAll(filepath.Dir(path), 0o755); err != nil {
			t.Fatal(err)
		}
		if err := os.WriteFile(path, nil, 0o644); err != nil {
			t.Fatal(err)
		}
	}
	var want []string
	for _, name := range []string{"run/a.zg", "run/b/main.zg", "run-fail/d/main.zg"} {
		want = append(want, filepath.Join(root, name))
	}
	if got, err := accepted(root); err != nil || !slices.Equal(got, want) {
		t.Errorf("accepted = %q, %v; want %q", got, err, want)
	}
}

// The cc of make programs has flags of its own to keep.
func TestProgramsFlags(t *testing.T) {
	shim, err := filepath.Abs("../testdata/contract")
	if err != nil {
		t.Fatal(err)
	}
	dir := t.TempDir()
	fake(t, dir, "cc", `echo "$*"`)
	cmd := exec.Command(filepath.Join(shim, "cc"), "a.c")
	cmd.Env = append(os.Environ(), "PATH="+shim+":"+dir+":"+os.Getenv("PATH"))
	said, err := cmd.CombinedOutput()
	if want := strings.Join(flags, " ") + " a.c\n"; err != nil || string(said) != want {
		t.Errorf("cc gets %q, %v; want %q", said, err, want)
	}
}

func TestWithCC(t *testing.T) {
	const clang, gnu = "echo '#define __clang__ 1'", "echo '#define __GNUC__ 16'"
	for _, test := range []struct {
		name  string
		files map[string]string
		args  []string
		code  int
		says  string
	}{
		{"gcc", map[string]string{"gcc": gnu, "gcc-15": gnu}, []string{"gcc", "readlink"}, 0, "/gcc\n"},
		{"gcc is Clang", map[string]string{"gcc": clang, "gcc-9": gnu, "gcc-15": gnu}, []string{"gcc", "readlink"}, 0, "/gcc-15\n"},
		{"only Clang", map[string]string{"gcc": clang}, []string{"gcc", "readlink"}, 2, "no gcc in PATH"},
		{"clang", map[string]string{"clang": clang}, []string{"clang", "readlink"}, 0, "/clang\n"},
		{"no such compiler", nil, []string{"none", "readlink"}, 2, "no none in PATH"},
		{"a command that fails", map[string]string{"clang": clang}, []string{"clang", "sh", "-c", "exit 7"}, 7, ""},
		{"no command", nil, []string{"gcc"}, 2, "usage"},
	} {
		t.Run(test.name, func(t *testing.T) {
			// Only these tools are in PATH, so no compiler of this machine is found.
			dir := t.TempDir()
			for _, tool := range []string{"sh", "cat", "cut", "grep", "head", "ln", "mktemp", "rm", "sort", "tail"} {
				path, err := exec.LookPath(tool)
				if err != nil {
					t.Fatal(err)
				}
				if err := os.Symlink(path, filepath.Join(dir, tool)); err != nil {
					t.Fatal(err)
				}
			}
			for name, text := range test.files {
				fake(t, dir, name, text)
			}
			fake(t, dir, "readlink", `/usr/bin/readlink "$(command -v cc)"`)
			cmd := exec.Command("../with-cc.sh", test.args...)
			cmd.Env = append(os.Environ(), "PATH="+dir)
			said, _ := cmd.CombinedOutput()
			if code := cmd.ProcessState.ExitCode(); code != test.code || !strings.Contains(string(said), test.says) {
				t.Errorf("exit %d, want %d and %q in:\n%s", code, test.code, test.says, said)
			}
		})
	}
}

// fake writes a shell script that stands in for a command.
func fake(t *testing.T, dir, name, text string) {
	t.Helper()
	if err := os.WriteFile(filepath.Join(dir, name), []byte("#!/bin/sh\n"+text+"\n"), 0o755); err != nil {
		t.Fatal(err)
	}
}

// check wants no error when says is empty, or else one that says it.
func check(t *testing.T, name string, err error, says string) {
	t.Helper()
	if (err == nil) != (says == "") || err != nil && !strings.Contains(err.Error(), says) {
		t.Errorf("%s: %v, want %q", name, err, says)
	}
}
