// SPDX-License-Identifier: MIT
// Copyright (c) 2026 cmj

package main

import (
	"os"
	"path/filepath"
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

func write(t *testing.T, path, text string) {
	t.Helper()
	if err := os.MkdirAll(filepath.Dir(path), 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(path, []byte(text), 0o755); err != nil {
		t.Fatal(err)
	}
}
