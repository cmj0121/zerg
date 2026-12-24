// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (c) 2026 cmj

package main

import (
	"fmt"
	"strings"
)

// The types of Zerg. Nothing is the result of a function that returns no value.
const (
	Int     = "int"
	Bool    = "bool"
	Str     = "str"
	Nothing = ""
)

var cTypes = map[string]string{Int: "int64_t ", Bool: "bool ", Str: "zg_str *", Nothing: "void "}

// An emitter writes the functions of a program as C. Names of Zerg get a prefix: f_ for a
// function of the main file, m<size><module>_ for one of a module, and v_ for a variable.
//
// Every step of an expression goes to a C variable of its own, so the order is from left to
// right. Every step that gives a str owns it, and the step that uses it takes it over.
//
// It checks nothing. It knows types only to give each C variable its type, and because C does
// different things with a str and an int.
type emitter struct {
	code    strings.Builder
	files   map[string]*File  // by the name of the module
	file    *File             // the one that becomes C now
	at      int               // the line of the source that becomes C now
	results map[string]string // the type that each function gives, by its name in C
	vars    map[string]string // the type of each variable of this function
	indent  int
	steps   int        // in this function
	strs    [][]string // the variables to release, for each open block
}

// builtins are the functions of the runtime. Those that start with zg_ are for the standard library.
var builtins = map[string]string{
	"arg": Str, "zg_read_file": Str, "program_folder": Str, "len": Int, "byte_at": Int, "slice": Str, "cc": Int, "fail": Nothing,
	"internal_error": Nothing, "file_exists": Bool, "str": Str, "zg_write_file": Nothing,
}

// Emit writes a program as C. The program is right, or zerg is about to refuse it.
func Emit(program []*File) string {
	e := &emitter{files: map[string]*File{}, results: map[string]string{}}
	for name, result := range builtins {
		e.results[cName("", name)] = result
	}
	e.code.WriteString("#include \"zerg.h\"\n\n")
	for _, file := range program {
		e.files[file.Module] = file
		for _, f := range file.Functions {
			if f.Return != nil {
				e.results[cName(file.Module, f.Name.Text)] = f.Return.Text
			}
			e.code.WriteString(prototype(file.Module, f) + ";\n")
		}
	}
	for _, file := range program {
		e.file = file
		for _, f := range file.Functions {
			e.function(f)
		}
	}
	e.code.WriteString("int main(int argc, char **argv) {\n")
	e.code.WriteString("\tzg_start(argc, argv);\n\tf_main();\n\treturn zg_end();\n}\n")
	return e.code.String()
}

// cName is the name in C of a function.
func cName(module, name string) string {
	if module == "" && strings.HasPrefix(name, "zg_") {
		return name
	}
	if module == "" {
		return "f_" + name
	}
	return fmt.Sprintf("m%d%s_%s", len(module), module, name)
}

func prototype(module string, f *Function) string {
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
	return fmt.Sprintf("%s%s(%s)", cTypes[result], cName(module, f.Name.Text), params)
}

// line writes one line of C. C counts it as the line of the source it comes from, so an error of
// the C compiler names the place in the source.
func (e *emitter) line(format string, args ...any) {
	fmt.Fprintf(&e.code, "#line %d %q\n", e.at, e.file.Path)
	e.code.WriteString(strings.Repeat("\t", e.indent) + fmt.Sprintf(format, args...) + "\n")
}

func (e *emitter) function(f *Function) {
	e.at, e.steps, e.vars, e.strs = f.Name.Line, 0, map[string]string{}, [][]string{nil}
	e.line("%s {", prototype(e.file.Module, f))
	for _, p := range f.Params {
		e.declare(p.Name.Text, p.Type.Text)
	}
	e.block(f.Body)
	e.indent++
	e.release(e.strs)
	e.indent--
	e.line("}\n")
}

// declare notes a new variable of the open block. One name never means two variables at once,
// so the last one with a name is the one that is meant.
func (e *emitter) declare(name, typ string) {
	e.vars[name] = typ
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

// block writes the statements of a block, and releases its variables at its end. After a return
// this never runs: the return has released every variable.
func (e *emitter) block(body []*Stmt) {
	e.indent++
	e.strs = append(e.strs, nil)
	last := len(e.strs) - 1
	for _, s := range body {
		e.at = s.Line
		e.stmt(s)
	}
	e.release(e.strs[last:])
	e.strs = e.strs[:last]
	e.indent--
}

func (e *emitter) stmt(s *Stmt) {
	name := s.Name.Text
	switch s.Kind {
	case ":=":
		value, typ := e.expr(s.Value)
		e.line("%sv_%s = %s;", cTypes[typ], name, value)
		e.declare(name, typ)
	case "=":
		value, _ := e.expr(s.Value)
		if e.vars[name] == Str {
			e.line("zg_drop(v_%s);", name)
		}
		e.line("v_%s = %s;", name, value)
	case "call":
		e.line("%s;", e.call(s.Value))
	case "if":
		value, _ := e.expr(s.Value)
		e.line("if (%s) {", value)
		e.block(s.Body)
		if s.Else != nil {
			e.line("} else {")
			e.block(s.Else)
		}
		e.line("}")
	case "for":
		e.line("for (;;) {")
		value, _ := e.expr(s.Value)
		e.line("if (!%s) break;", value)
		e.block(s.Body)
		e.line("}")
	case "return":
		value, _ := e.expr(s.Value)
		e.release(e.strs)
		e.line("return %s;", value)
	}
}

// step keeps a value in a C variable of its own, and returns its name and its type.
func (e *emitter) step(typ, format string, args ...any) (name, _ string) {
	name = fmt.Sprintf("t%d", e.steps)
	e.steps++
	e.line("%s%s = %s;", cTypes[typ], name, fmt.Sprintf(format, args...))
	return name, typ
}

// expr writes the steps of an expression, and returns the C variable with its value, and its
// type.
func (e *emitter) expr(x *Expr) (value, typ string) {
	text := x.Token.Text
	if x.Call {
		return e.step(e.results[e.called(x)], "%s", e.call(x))
	}
	switch x.Token.Kind {
	case "INT":
		return e.step(Int, "INT64_C(%s)", text)
	case "STR":
		// The escapes of Zerg mean the same in C.
		literal := fmt.Sprintf("s%d", e.steps)
		e.line("ZG_LITERAL(%s, %s);", literal, text)
		return e.step(Str, "&%s", literal)
	case "true", "false":
		return e.step(Bool, "%s", text)
	case "NAME":
		if constant, file := e.constant(x); constant != nil {
			// Each use works the value out again, as if it were written in the file of the constant.
			usedIn, usedAt := e.file, e.at
			e.file, e.at = file, constant.Token.Line
			value, typ = e.expr(constant)
			e.file, e.at = usedIn, usedAt
			return value, typ
		}
		if e.vars[text] == Str {
			return e.step(Str, "zg_keep(v_%s)", text)
		}
		return e.step(e.vars[text], "v_%s", text)
	case "not":
		value, _ := e.expr(x.Args[0])
		return e.step(Bool, "!%s", value)
	}

	left, typ := e.expr(x.Args[0])
	if text == "and" || text == "or" {
		// The right side runs only when the left one does not decide.
		undecided := left
		if text == "or" {
			undecided = "!" + left
		}
		e.line("if (%s) {", undecided)
		right, _ := e.expr(x.Args[1])
		e.line("%s = %s;", left, right)
		e.line("}")
		return left, Bool
	}
	right, _ := e.expr(x.Args[1])
	switch {
	case text == "+" && typ == Str:
		return e.step(Str, "zg_join(%s, %s)", left, right)
	case text == "+":
		return e.step(Int, "zg_add(%s, %s)", left, right)
	case text == "-":
		return e.step(Int, "zg_sub(%s, %s)", left, right)
	case text == "*":
		return e.step(Int, "zg_mul(%s, %s)", left, right)
	case text == "//":
		return e.step(Int, "zg_div(%s, %s)", left, right)
	case text == "%":
		return e.step(Int, "zg_mod(%s, %s)", left, right)
	case text == "==" && typ == Str:
		return e.step(Bool, "zg_same(%s, %s)", left, right)
	case text == "!=" && typ == Str:
		return e.step(Bool, "!zg_same(%s, %s)", left, right)
	}
	return e.step(Bool, "%s %s %s", left, text, right)
}

// constant is the value of the constant that a name means, and its file, or nil for a variable. No
// variable has the name of a constant of its file.
func (e *emitter) constant(x *Expr) (*Expr, *File) {
	file := e.file
	if x.Module != "" {
		file = e.files[x.Module]
	}
	if file == nil {
		return nil, nil
	}
	return file.Constants[x.Token.Text], file
}

// call writes the arguments of a call, and returns the call itself.
func (e *emitter) call(x *Expr) string {
	var values []string
	for _, arg := range x.Args {
		value, _ := e.expr(arg)
		values = append(values, value)
	}
	if x.Token.Text == "str" { // src/compiler converts only an int
		return fmt.Sprintf("zg_int_to_str(%s)", values[0])
	}
	return fmt.Sprintf("%s(%s)", e.called(x), strings.Join(values, ", "))
}

// called is the name in C of the function that a call names. No function has the name of a builtin.
func (e *emitter) called(x *Expr) string {
	name, module := x.Token.Text, x.Module
	if _, ok := builtins[name]; module == "" && !ok {
		module = e.file.Module
	}
	return cName(module, name)
}
