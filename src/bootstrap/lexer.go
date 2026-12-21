// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (c) 2026 cmj

package main

import (
	"fmt"
	"strings"
	"unicode/utf8"
)

// Token is one token of GRAMMAR. Kind is the name of its rule, such as NAME, or the text
// itself for a keyword or an operator. A BAD token is text that is no token, and its Text
// says why.
type Token struct {
	Kind string
	Text string
	Pos  int // the offset of its first byte
}

// Error is a reason to refuse a program, at an offset in its source.
type Error struct {
	Pos int
	Msg string
}

func (e *Error) Error() string { return e.Msg }

func errorAt(pos int, format string, args ...any) error {
	return &Error{pos, fmt.Sprintf(format, args...)}
}

var keywords = map[string]bool{
	"and": true, "else": true, "false": true, "fn": true, "for": true, "if": true,
	"mut": true, "not": true, "or": true, "return": true, "true": true,
}

// Longer operators come first, so the longest one is taken.
var operators = []string{
	":=", "->", "==", "!=", "<=", ">=",
	"(", ")", "{", "}", ",", ":", "=", "<", ">", "+", "-",
}

// Lex splits a source into tokens. The last one is the EOF, or the first BAD token: no rule
// takes a BAD token, so the parser reports it unless the source is wrong before it.
func Lex(src string) []Token {
	var tokens []Token
	bad := func(pos int, format string, args ...any) []Token {
		return append(tokens, Token{"BAD", fmt.Sprintf(format, args...), pos})
	}
	newline := func(pos int) {
		if len(tokens) == 0 || tokens[len(tokens)-1].Kind != "NEWLINE" {
			tokens = append(tokens, Token{"NEWLINE", "\n", pos})
		}
	}

	for pos := 0; pos < len(src); {
		end := pos + 1
		switch c := src[pos]; {
		case c == '\n':
			newline(pos)
		case c == ' ' || c == '\t':
		case c == '#':
			for end < len(src) && src[end] != '\n' && src[end] != '\r' {
				end++
			}
			if !utf8.ValidString(src[pos:end]) {
				return bad(pos, "the comment is not UTF-8")
			}
		case c == '"':
			var problem string
			if end, problem = lexStr(src, pos); problem != "" {
				return bad(pos, "%s", problem)
			}
			tokens = append(tokens, Token{"STR", src[pos:end], pos})
		case isDigit(c):
			for c != '0' && end < len(src) && isDigit(src[end]) {
				end++
			}
			tokens = append(tokens, Token{"INT", src[pos:end], pos})
			if end < len(src) && isWord(src[end]) {
				return bad(end, "a number cannot be followed by %s", quoteByte(src[end]))
			}
		case isWord(c):
			for end < len(src) && isWord(src[end]) {
				end++
			}
			kind, text := "NAME", src[pos:end]
			if keywords[text] {
				kind = text
			}
			tokens = append(tokens, Token{kind, text, pos})
		default:
			op := operatorAt(src[pos:])
			if op == "" {
				return bad(pos, "unexpected character %s", quoteByte(c))
			}
			end = pos + len(op)
			tokens = append(tokens, Token{op, op, pos})
		}
		pos = end
	}

	newline(len(src))
	return append(tokens, Token{"EOF", "", len(src)})
}

// lexStr returns the offset after the string that starts at pos, or what is wrong with it.
func lexStr(src string, pos int) (end int, problem string) {
	for i := pos + 1; i < len(src); i++ {
		switch src[i] {
		case '"':
			if !utf8.ValidString(src[pos:i]) {
				return 0, "the string is not UTF-8"
			}
			return i + 1, ""
		case '\n', '\r':
			return 0, "the string does not end on its line"
		case '\\':
			i++
			if i == len(src) || !strings.ContainsRune(`nt"\`, rune(src[i])) {
				return 0, `the string has an unknown escape; only \n, \t, \" and \\ exist`
			}
		}
	}
	return 0, "the string does not end on its line"
}

// quoteByte shows one byte between single quotes: printable ASCII as itself, and every
// other byte as an escape, so that a compiler that knows only bytes can say the same.
func quoteByte(c byte) string {
	switch {
	case c == '\'' || c == '\\':
		return `'\` + string(c) + `'`
	case c == '\t':
		return `'\t'`
	case c == '\n':
		return `'\n'`
	case c == '\r':
		return `'\r'`
	case 0x20 <= c && c <= 0x7e:
		return "'" + string(c) + "'"
	}
	return fmt.Sprintf(`'\x%02x'`, c)
}

func operatorAt(src string) string {
	for _, op := range operators {
		if strings.HasPrefix(src, op) {
			return op
		}
	}
	return ""
}

func isDigit(c byte) bool { return '0' <= c && c <= '9' }

func isWord(c byte) bool {
	return c == '_' || isDigit(c) || 'a' <= c && c <= 'z' || 'A' <= c && c <= 'Z'
}
