// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (c) 2026 cmj

package main

import (
	"fmt"
	"regexp"
	"strings"
)

// The types of Zerg. Nothing is the result of a function that returns no value.
const (
	Int     = "int"
	Bool    = "bool"
	Str     = "str"
	List    = "list" // of byte
	Nothing = ""
)

// drops has the function that releases a value, for each type with owners.
var drops = map[string]string{Str: "zg_drop", List: "zg_drop_list"}

var cTypes = map[string]string{Int: "int64_t ", Bool: "bool ", Str: "zg_str *", List: "zg_list *", Nothing: "void ", "place": "const char *", "address": "void *"}

var escape = regexp.MustCompile(`\\.`)

// An emitter writes the functions of a program as C. Names of Zerg get a prefix: f_ for a
// function of the main file, m<size><module>_ for one of a module, and v_ for a variable.
//
// Every step of an expression goes to a C variable of its own, so the order is from left to
// right. Every step that gives a str or a list owns it, and the step that uses it takes it over.
//
// It checks nothing. It knows types only to give each C variable its type, and because C does
// different things with a str, a list and an int.
type emitter struct {
	code    strings.Builder
	files   map[string]*File  // by the name of the module
	file    *File             // the one that becomes C now
	at      int               // the line of the source that becomes C now
	results map[string]string // the type that each function gives, by its name in C
	vars    map[string]string // the type of each variable of this function
	indent  int
	steps   int        // in this function
	owners  [][]string // the variables to release, for each open block
}

// builtins are the functions of the runtime. Those that start with zg_ are for the library and the runtime in Zerg.
var builtins = map[string]string{
	"arg": Str, "zg_read_file": Str, "zg_read_bytes": List, "program_folder": Str, "len": Int, "byte_at": Int, "slice": Str, "cc": Int, "run_c": Int, "test_file": Str, "fail": Nothing,
	"internal_error": Nothing, "file_exists": Bool, "str": Str, "zg_write_file": Nothing, "zg_find": Int, "zg_raise": Nothing,
	"zg_unchecked_add": Int, "zg_unchecked_sub": Int, "zg_unchecked_mul": Int, "zg_unchecked_div": Int, "zg_unchecked_mod": Int,
	"zg_offset": "address", "zg_load_int": Int, "zg_load_address": "address", "zg_load_byte": Int, "zg_store_int": Nothing, "zg_store_address": Nothing, "zg_store_byte": Nothing,
	"zg_same_bytes": Bool, "zg_find_byte": Int, "zg_raise_error": Nothing, "zg_allocate": "address", "zg_free": Nothing, "zg_copy_bytes": Nothing, "zg_state": "address", "zg_empty_box": Nothing,
}

// Emit writes a program as C. The program is right, or zerg is about to refuse it.
func Emit(program []*File) string {
	e := &emitter{files: map[string]*File{}, results: map[string]string{}}
	e.code.WriteString("#include \"zerg.h\"\n\n" + primitives + "\n")
	for _, file := range program {
		e.files[file.Module] = file
		for _, f := range file.Functions {
			if f.Return != nil {
				e.results[cName(file.Module, f.Name.Text)] = f.Return.Text
			}
			e.code.WriteString(prototype(file.Module, f) + ";\n")
		}
	}
	for name, result := range builtins { // these last: slice gives a str, and f_slice in str.zg its address
		e.results[cName("", name)] = result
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

// cName is the name in C of a function. Only the runtime has names that start with zg_ or f_.
func cName(module, name string) string {
	if strings.HasPrefix(name, "zg_") || strings.HasPrefix(name, "f_") {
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
	e.at, e.steps, e.vars, e.owners = f.Name.Line, 0, map[string]string{}, [][]string{nil}
	e.line("%s {", prototype(e.file.Module, f))
	for _, p := range f.Params {
		e.declare(p.Name.Text, p.Type.Text)
	}
	e.block(f.Body)
	e.indent++
	e.release(e.owners)
	e.indent--
	e.line("}\n")
}

// declare notes a new variable of the open block. One name never means two variables at once,
// so the last one with a name is the one that is meant.
func (e *emitter) declare(name, typ string) {
	e.vars[name] = typ
	if drops[typ] != "" {
		last := len(e.owners) - 1
		e.owners[last] = append(e.owners[last], name)
	}
}

func (e *emitter) release(blocks [][]string) {
	for i := len(blocks) - 1; i >= 0; i-- {
		for j := len(blocks[i]) - 1; j >= 0; j-- {
			name := blocks[i][j]
			e.line("%s(v_%s);", drops[e.vars[name]], name)
		}
	}
}

// block writes the statements of a block, and releases its variables at its end. After a return
// this never runs: the return has released every variable.
func (e *emitter) block(body []*Stmt) {
	e.indent++
	e.owners = append(e.owners, nil)
	last := len(e.owners) - 1
	for _, s := range body {
		e.at = s.Line
		e.stmt(s)
	}
	e.release(e.owners[last:])
	e.owners = e.owners[:last]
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
		if drop := drops[e.vars[name]]; drop != "" {
			e.line("%s(v_%s);", drop, name)
		}
		e.line("v_%s = %s;", name, value)
	case "[":
		index, _ := e.expr(s.Index)
		value, _ := e.expr(s.Value)
		e.line("*(uint8_t *)zg_change(&v_%s, %s) = (uint8_t)%s;", name, index, value)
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
	case "print":
		// zerg only prints a str.
		value, _ := e.expr(s.Value)
		e.line("zg_print(%s);", value)
	case "return":
		if s.Value == nil {
			e.release(e.owners)
			e.line("return;")
			return
		}
		value, _ := e.expr(s.Value)
		e.release(e.owners)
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
		// The escapes of Zerg mean the same in C, but C reads a digit after a \0 as a part of it.
		text = escape.ReplaceAllStringFunc(text, func(found string) string {
			if found == `\0` {
				return `\000`
			}
			return found
		})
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
		if e.vars[text] == List {
			return e.step(List, "zg_keep_list(v_%s)", text)
		}
		return e.step(e.vars[text], "v_%s", text)
	case "not":
		value, _ := e.expr(x.Args[0])
		return e.step(Bool, "!%s", value)
	}

	left, typ := e.expr(x.Args[0])
	if text == "." { // no type here has a field, so cc refuses this C, and zerg says why
		return e.step(Int, "%s.v_%s", left, x.Args[1].Token.Text)
	}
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
	if text == "[" { // a byte is an int here
		value, typ = e.step(Int, "*(uint8_t *)zg_item(%s, %s)", left, right)
		e.line("zg_drop_list(%s);", left)
		return value, typ
	}
	at := fmt.Sprintf(`"%s:%d\000%s"`, e.file.Path, e.at, text) // where zerg1 raises: only the line and the operator
	switch {
	case text == "+" && typ == Str:
		return e.step(Str, "zg_join(%s, %s)", left, right)
	case text == "+":
		return e.step(Int, "zg_add(%s, %s, %s)", left, right, at)
	case text == "-":
		return e.step(Int, "zg_sub(%s, %s, %s)", left, right, at)
	case text == "*":
		return e.step(Int, "zg_mul(%s, %s, %s)", left, right, at)
	case text == "//":
		return e.step(Int, "zg_div(%s, %s, %s)", left, right, at)
	case text == "%":
		return e.step(Int, "zg_mod(%s, %s, %s)", left, right, at)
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
	var typ string
	for _, arg := range x.Args {
		var value string
		value, typ = e.expr(arg)
		values = append(values, value)
	}
	switch {
	case x.Token.Text == "len" && typ == List:
		return fmt.Sprintf("zg_len_list(%s)", values[0])
	case x.Token.Text == "str" && typ == List:
		return fmt.Sprintf("zg_bytes_to_str(%s)", values[0])
	case x.Token.Text == "str" && typ == Str: // from an f-string
		return values[0]
	case x.Token.Text == "str": // src/compiler converts nothing else but an int
		return fmt.Sprintf("zg_int_to_str(%s)", values[0])
	}
	if x.Token.Text == "zg_read_bytes" {
		values = append([]string{"&items_byte"}, values...)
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
