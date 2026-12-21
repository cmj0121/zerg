// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (c) 2026 cmj

package main

import (
	"fmt"
	"strings"
)

var cTypes = map[string]string{Int: "int64_t ", Bool: "bool ", Str: "zg_str *", Nothing: "void "}

// An emitter writes the functions of a program as C. Names of Zerg get a prefix: f_ for a
// function and v_ for a variable.
//
// Every step of an expression goes to a C variable of its own, so the order is from left to
// right. Every step that gives a str owns it, and the step that uses it takes it over.
type emitter struct {
	code     strings.Builder
	literals []string
	known    map[string]int // the index of each literal
	indent   int
	steps    int        // in this function
	strs     [][]string // the variables to release, for each open block
}

// Emit writes a program that Check accepts as C.
func Emit(program []*Function) string {
	e := &emitter{known: map[string]int{}}
	var prototypes strings.Builder
	for _, f := range program {
		prototypes.WriteString(prototype(f) + ";\n")
		e.function(f)
	}

	var c strings.Builder
	c.WriteString("#include \"zerg.h\"\n\n")
	for i, text := range e.literals {
		fmt.Fprintf(&c, "ZG_LITERAL(s%d, %s);\n", i, text)
	}
	if len(e.literals) > 0 {
		c.WriteString("\n")
	}
	c.WriteString(prototypes.String() + "\n" + e.code.String())
	c.WriteString("int main(int argc, char **argv) {\n")
	c.WriteString("\tzg_start(argc, argv);\n\tf_main();\n\treturn zg_end();\n}\n")
	return c.String()
}

func prototype(f *Function) string {
	result, params := Nothing, "void"
	if f.Return != nil {
		result = f.Return.Text
	}
	if len(f.Params) > 0 {
		var list []string
		for _, p := range f.Params {
			list = append(list, cTypes[p.Type.Text]+"v_"+p.Name.Text)
		}
		params = strings.Join(list, ", ")
	}
	return fmt.Sprintf("%sf_%s(%s)", cTypes[result], f.Name.Text, params)
}

func (e *emitter) line(format string, args ...any) {
	e.code.WriteString(strings.Repeat("\t", e.indent) + fmt.Sprintf(format, args...) + "\n")
}

func (e *emitter) function(f *Function) {
	e.steps, e.strs = 0, [][]string{nil}
	e.line("%s {", prototype(f))
	e.indent++
	for _, p := range f.Params {
		e.declared(p.Name.Text, p.Type.Text)
	}
	if !e.body(f.Body) {
		e.release(e.strs)
	}
	e.indent--
	e.line("}\n")
}

// declared notes a new variable. C must not warn about one that is never used.
func (e *emitter) declared(name, typ string) {
	e.line("(void)v_%s;", name)
	if typ == Str {
		last := len(e.strs) - 1
		e.strs[last] = append(e.strs[last], name)
	}
}

func (e *emitter) release(blocks [][]string) {
	for i := len(blocks) - 1; i >= 0; i-- {
		for j := len(blocks[i]) - 1; j >= 0; j-- {
			e.line("zg_drop(v_%s);", blocks[i][j])
		}
	}
}

// body writes the statements of a block, and tells whether every path through it returned.
// A return has released every variable, so nothing is left to release after it.
func (e *emitter) body(body []*Stmt) (returned bool) {
	e.strs = append(e.strs, nil)
	last := len(e.strs) - 1
	for _, s := range body {
		returned = e.stmt(s)
	}
	if !returned {
		e.release(e.strs[last:])
	}
	e.strs = e.strs[:last]
	return returned
}

func (e *emitter) block(body []*Stmt) (returned bool) {
	e.indent++
	defer func() { e.indent-- }()
	return e.body(body)
}

func (e *emitter) stmt(s *Stmt) (returned bool) {
	switch s.Kind {
	case "mut", ":=":
		value := e.expr(s.Value)
		e.line("%sv_%s = %s;", cTypes[s.Value.Type], s.Name.Text, value)
		e.declared(s.Name.Text, s.Value.Type)
	case "=":
		value := e.expr(s.Value)
		if s.Value.Type == Str {
			e.line("zg_drop(v_%s);", s.Name.Text)
		}
		e.line("v_%s = %s;", s.Name.Text, value)
	case "call":
		e.line("%s;", e.call(s.Value))
	case "if":
		e.line("if (%s) {", e.expr(s.Value))
		returned = e.block(s.Body)
		if s.Else == nil {
			returned = false
		} else {
			e.line("} else {")
			returned = e.block(s.Else) && returned
		}
		e.line("}")
	case "for":
		e.line("for (;;) {")
		e.indent++
		e.line("if (!%s) break;", e.expr(s.Value))
		e.body(s.Body)
		e.indent--
		e.line("}")
	case "return":
		value := e.expr(s.Value)
		e.release(e.strs)
		e.line("return %s;", value)
		returned = true
	}
	return returned
}

// step keeps a value in a C variable of its own, and returns its name.
func (e *emitter) step(typ, format string, args ...any) string {
	name := fmt.Sprintf("t%d", e.steps)
	e.steps++
	e.line("%s%s = %s;", cTypes[typ], name, fmt.Sprintf(format, args...))
	return name
}

// expr writes the steps of an expression, and returns the C variable with its value.
func (e *emitter) expr(x *Expr) string {
	if x.Call {
		return e.step(x.Type, "%s", e.call(x))
	}
	text := x.Token.Text
	switch x.Token.Kind {
	case "INT":
		return e.step(Int, "INT64_C(%s)", text)
	case "STR":
		return e.step(Str, "&s%d", e.literal(text))
	case "true", "false":
		return e.step(Bool, "%s", text)
	case "NAME":
		if x.Type == Str {
			return e.step(Str, "zg_keep(v_%s)", text)
		}
		return e.step(x.Type, "v_%s", text)
	case "not":
		return e.step(Bool, "!%s", e.expr(x.Args[0]))
	case "and", "or":
		// The right side runs only when the left one does not decide.
		result, undecided := e.step(Bool, "%s", e.expr(x.Args[0])), ""
		if text == "or" {
			undecided = "!"
		}
		e.line("if (%s%s) {", undecided, result)
		e.indent++
		e.line("%s = %s;", result, e.expr(x.Args[1]))
		e.indent--
		e.line("}")
		return result
	}

	left, right := e.expr(x.Args[0]), e.expr(x.Args[1])
	isStr := x.Args[0].Type == Str
	switch {
	case text == "+" && isStr:
		return e.step(Str, "zg_join(%s, %s)", left, right)
	case text == "+":
		return e.step(Int, "zg_add(%s, %s)", left, right)
	case text == "-":
		return e.step(Int, "zg_sub(%s, %s)", left, right)
	case text == "==" && isStr:
		return e.step(Bool, "zg_same(%s, %s)", left, right)
	case text == "!=" && isStr:
		return e.step(Bool, "!zg_same(%s, %s)", left, right)
	}
	return e.step(Bool, "%s %s %s", left, text, right)
}

// call writes the arguments of a call, and returns the call itself.
func (e *emitter) call(x *Expr) string {
	var values []string
	for _, arg := range x.Args {
		values = append(values, e.expr(arg))
	}
	return fmt.Sprintf("f_%s(%s)", x.Token.Text, strings.Join(values, ", "))
}

// literal returns the index of a string. Its escapes mean the same in C, but C reads "??/"
// and the like as one character, and other compilers may not read every byte.
func (e *emitter) literal(text string) int {
	if i, ok := e.known[text]; ok {
		return i
	}
	var c strings.Builder
	for i := 0; i < len(text); i++ {
		switch b := text[i]; {
		case b == '?':
			c.WriteString(`\?`)
		case b < ' ' || b > '~':
			fmt.Fprintf(&c, `\%03o`, b)
		default:
			c.WriteByte(b)
		}
	}
	e.known[text] = len(e.literals)
	e.literals = append(e.literals, c.String())
	return e.known[text]
}
