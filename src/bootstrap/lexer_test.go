// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (c) 2026 cmj

package main

import "testing"

func TestQuoteByte(t *testing.T) {
	for c, want := range map[byte]string{
		'\'': `'\''`, '\\': `'\\'`, ' ': `' '`, '$': `'$'`, '~': `'~'`,
		'\t': `'\t'`, '\n': `'\n'`, '\r': `'\r'`,
		0x00: `'\x00'`, 0x07: `'\x07'`, 0x08: `'\x08'`, 0x0b: `'\x0b'`, 0x0c: `'\x0c'`,
		0x1f: `'\x1f'`, 0x7f: `'\x7f'`, 0xc3: `'\xc3'`, 0xff: `'\xff'`,
	} {
		if got := quoteByte(c); got != want {
			t.Errorf("quoteByte(%#x) = %s, want %s", c, got, want)
		}
	}
}

func TestLexBadByte(t *testing.T) {
	for _, test := range []struct{ src, want string }{
		{"a := 1 \x01 2", `unexpected character '\x01'`},
		{"a := \"x\" é", `unexpected character '\xc3'`},
		{"a := 1é", `unexpected character '\xc3'`},
		{"a := 12ab", `a number cannot be followed by 'a'`},
	} {
		tokens := Lex(test.src)
		if last := tokens[len(tokens)-1]; last.Kind != "BAD" || last.Text != test.want {
			t.Errorf("Lex(%q) ends in %s %q, want BAD %q", test.src, last.Kind, last.Text, test.want)
		}
	}
}
