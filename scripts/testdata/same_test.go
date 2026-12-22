// SPDX-License-Identifier: MIT
// Copyright (c) 2026 cmj

package main

import (
	"os"
	"path/filepath"
	"strings"
	"testing"
)

// The compilers of a source that is a shell script: the C is the source, and cc copies it to -o.
const (
	copies   = "#!/bin/sh\ngrep -q refuse \"$2\" && { echo \"$2:1:1: no\" >&2; exit 1; }\ncc -o \"$4\" <\"$2\"\n"
	otherC   = "#!/bin/sh\n{ cat \"$2\"; echo '# more'; } | cc -o \"$4\"\n"
	otherOut = "#!/bin/sh\ncc -o \"$4\" <\"$2\" && echo 'exit 2' >>\"$4\"\n"
	withoutC = "#!/bin/sh\ncp \"$2\" \"$4\"\n"
	fakeCC   = "#!/bin/sh\ncat >\"$2\" && chmod +x \"$2\"\ngrep -q wrong \"$2\" && { rm \"$2\"; echo 'wrong C' >&2; exit 1; }\nexit 0\n"
)

func TestSameAll(t *testing.T) {
	bin := t.TempDir()
	for name, text := range map[string]string{
		"copies": copies, "otherC": otherC, "otherOut": otherOut, "withoutC": withoutC, "cc": fakeCC,
	} {
		write(t, filepath.Join(bin, name), text)
	}
	t.Setenv("PATH", bin+string(os.PathListSeparator)+os.Getenv("PATH"))
	const program = "#!/bin/sh\necho hi >&2\n"
	for _, test := range []struct {
		name, zerg string
		files      map[string]string
		code       int
		says       string
	}{
		{"nothing is checked out", "copies", nil, 0, "SKIP"},
		{"no source", "copies", map[string]string{"README.md": ""}, 1, "no source is found"},
		{"the same", "copies", map[string]string{"run/a.zg": program, "b.zg": "refuse"}, 0, "2 sources with copies and copies, 0 differ"},
		{"a folder of tests", "copies", map[string]string{"run/a/main.zg": program, "run/a/b.zg": program, "compile-fail/c/d/main.zg": program,
			"compile-fail/c/main.zg": "refuse"}, 0, "2 sources with"},
		{"another folder", "copies", map[string]string{"main.zg": program, "lib/a/b.zg": program}, 0, "2 sources with"},
		{"another C in a folder", "otherC", map[string]string{"run/a/main.zg": program}, 1, "run/a/main.zg: the C differs"},
		{"another C", "otherC", map[string]string{"a.zg": program}, 1, `the C differs from line 3 on: "" and "# more"`},
		{"another program", "otherOut", map[string]string{"a.zg": program}, 1, "one program gives"},
		{"one refuses", "otherC", map[string]string{"a.zg": "#!/bin/sh\n# refuse"}, 1, "one compiler gives {code:1"},
		{"no C to compare", "withoutC", map[string]string{"a.zg": program}, 1, "no C on standard input"},
		{"cc refuses both", "copies", map[string]string{"a.zg": "wrong"}, 0, "0 differ"},
		{"no such compiler", "none", map[string]string{"a.zg": program}, 2, "none"},
	} {
		t.Run(test.name, func(t *testing.T) {
			root := t.TempDir()
			for name, text := range test.files {
				write(t, filepath.Join(root, name), text)
			}
			var out strings.Builder
			code := sameAll(&out, "copies", test.zerg, []string{root})
			if code != test.code || !strings.Contains(out.String(), test.says) {
				t.Errorf("exit %d, want %d and %q in:\n%s", code, test.code, test.says, out.String())
			}
		})
	}
}

func TestSameAllFolders(t *testing.T) {
	bin, root := t.TempDir(), t.TempDir()
	write(t, filepath.Join(bin, "copies"), copies)
	write(t, filepath.Join(root, "a.zg"), "refuse")
	copies := filepath.Join(bin, "copies")
	var out strings.Builder
	// The sources of the second folder still run when the first one is not checked out.
	if code := sameAll(&out, copies, copies, []string{t.TempDir(), root}); code != 0 ||
		!strings.Contains(out.String(), "SKIP") || !strings.Contains(out.String(), "1 sources") {
		t.Errorf("exit %d, want 0, SKIP and 1 source:\n%s", code, out.String())
	}
}
