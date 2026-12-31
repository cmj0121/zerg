// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (c) 2026 cmj

package main

import (
	"fmt"
	"regexp"
	"strings"
)

// Token is one token of GRAMMAR. Kind is the name of its rule, such as NAME, or the text
// itself for a keyword or an operator.
type Token struct {
	Kind string
	Text string
	Line int // counted from 1
}

// Error is what stops zerg0 at a line of the source. It does not say what is wrong there: that
// is for zerg.
type Error struct {
	Line int
	Text string // what zerg0 cannot read
}

func (e *Error) Error() string { return fmt.Sprintf("%d: zerg0 cannot read %q", e.Line, e.Text) }

var keywords = map[string]bool{
	"and": true, "const": true, "elif": true, "else": true, "false": true, "fn": true, "for": true, "if": true,
	"import": true, "match": true, "mut": true, "not": true, "or": true, "print": true, "pub": true, "return": true,
	"true": true,
}

// Longer operators come first, so the longest one is taken.
var operators = []string{
	":=", "->", "=>", "==", "!=", "<=", ">=", "//",
	"(", ")", "{", "}", ",", ":", "=", "<", ">", "+", "-", "*", "%", ".", "[", "]", "|",
}

// embedded is a '{{', a '}}' or a value in an f-string. No '}' is inside a value of src/compiler.
var embedded = regexp.MustCompile(`\{\{|\}\}|\{[^}]*\}`)

// Lex splits a source into tokens. The last one is the EOF. It panics with an *Error at text
// that is no token. A "\r\n" is a line end as a "\n" is. Every line of the source has its
// line end, so no token runs past the end.
func Lex(src string) []Token {
	src = strings.ReplaceAll(src, "\r\n", "\n")
	var tokens []Token
	line := 1
	nest := 0 // the '(' and '[' that are open: a line end inside of one ends no statement
	add := func(kind, text string) { tokens = append(tokens, Token{kind, text, line}) }

	for pos := 0; pos < len(src); {
		end := pos + 1
		switch c := src[pos]; {
		case c == '\n':
			// Empty lines belong to the line end before them.
			if nest == 0 && (len(tokens) == 0 || tokens[len(tokens)-1].Kind != "NEWLINE") {
				add("NEWLINE", "\n")
			}
			line++
		case c == ' ' || c == '\t':
		case c == '#':
			for src[end] != '\n' && src[end] != '\r' {
				end++
			}
		case c == '"' || c == 'f' && src[end] == '"':
			if c == 'f' {
				end++
			}
			for src[end] != '"' {
				if src[end] == '\\' {
					end++
				}
				if src[end] == '\n' || src[end] == '\r' {
					panic(&Error{line, src[pos:end]})
				}
				end++
			}
			end++
			if c == '"' {
				add("STR", src[pos:end])
				break
			}
			for _, t := range Lex(joined(src[pos+1:end]) + "\n") {
				if t.Kind != "NEWLINE" && t.Kind != "EOF" {
					add(t.Kind, t.Text)
				}
			}
		case isDigit(c):
			for isDigit(src[end]) {
				end++
			}
			add("INT", src[pos:end])
		case isWord(c):
			for isWord(src[end]) {
				end++
			}
			kind, text := "NAME", src[pos:end]
			if keywords[text] {
				kind = text
			}
			add(kind, text)
		default:
			op := operatorAt(src[pos:])
			if op == "" {
				panic(&Error{line, string(c)})
			}
			switch op {
			case "(", "[":
				nest++
			case ")", "]":
				nest--
			}
			end = pos + len(op)
			add(op, op)
		}
		pos = end
	}
	add("EOF", "")
	return tokens
}

// joined is an f-string, without its f, as what it is the same as: "a {x}" is ("a " + str(x) + "").
func joined(text string) string {
	return "(" + embedded.ReplaceAllStringFunc(text, func(found string) string {
		if found == "{{" || found == "}}" {
			return found[:1]
		}
		return `" + str(` + found[1:len(found)-1] + `) + "`
	}) + ")"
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
