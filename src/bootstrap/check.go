// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (c) 2026 cmj

package main

import (
	"maps"
	"slices"
	"strconv"
)

// The types of Zerg. Nothing is the result of a function that returns no value.
const (
	Int     = "int"
	Bool    = "bool"
	Str     = "str"
	Nothing = ""
)

type signature struct {
	params []string
	result string
}

// builtins are the functions of the runtime: only what Zerg cannot express.
var builtins = map[string]signature{
	"arg":       {params: []string{Int}, result: Str},
	"read_file": {params: []string{Str}, result: Str},
	"len":       {params: []string{Str}, result: Int},
	"byte_at":   {params: []string{Str, Int}, result: Int},
	"slice":     {params: []string{Str, Int, Int}, result: Str},
	"cc":        {params: []string{Str, Str, Str}, result: Int},
	"fail":      {params: []string{Str}},
}

type variable struct {
	typ string
	mut bool
}

// A checker panics with an *Error at the first thing that has no meaning.
type checker struct {
	functions map[string]signature // the builtins too
	scopes    []map[string]variable
	result    string // of the function being checked
}

// Check refuses a program that has no meaning, and sets the Type of every expression.
func Check(program []*Function) (err error) {
	defer refusal(&err)
	c := &checker{functions: maps.Clone(builtins)}
	for _, f := range program {
		c.signature(f)
	}
	if _, ok := c.functions["main"]; !ok {
		refuse(0, "the program has no main")
	}
	for _, f := range program {
		c.function(f)
	}
	return nil
}

func refuse(pos int, format string, args ...any) {
	panic(errorAt(pos, format, args...))
}

func (c *checker) signature(f *Function) {
	name := f.Name.Text
	if _, ok := builtins[name]; ok {
		refuse(f.Name.Pos, "%s is a builtin", name)
	}
	if _, ok := c.functions[name]; ok {
		refuse(f.Name.Pos, "%s is already declared", name)
	}
	var s signature
	for _, p := range f.Params {
		s.params = append(s.params, typeOf(p.Type))
	}
	if f.Return != nil {
		s.result = typeOf(*f.Return)
	}
	if name == "main" && len(f.Params) > 0 {
		refuse(f.Params[0].Name.Pos, "main takes no parameters")
	}
	if name == "main" && f.Return != nil {
		refuse(f.Return.Pos, "main returns nothing")
	}
	c.functions[name] = s
}

func typeOf(t Token) string {
	if t.Text != Int && t.Text != Bool && t.Text != Str {
		refuse(t.Pos, "%s is not a type", t.Text)
	}
	return t.Text
}

func (c *checker) function(f *Function) {
	c.result = c.functions[f.Name.Text].result
	c.scopes = []map[string]variable{{}}
	for _, p := range f.Params {
		c.declare(p.Name, variable{typ: p.Type.Text})
	}
	if returns := c.block(f.Body); !returns && c.result != Nothing {
		refuse(f.Name.Pos, "%s can end without a return", f.Name.Text)
	}
}

func (c *checker) declare(name Token, v variable) {
	if _, ok := c.functions[name.Text]; ok {
		refuse(name.Pos, "%s is already a function", name.Text)
	}
	for _, scope := range c.scopes {
		if _, ok := scope[name.Text]; ok {
			refuse(name.Pos, "%s is already declared", name.Text)
		}
	}
	c.scopes[len(c.scopes)-1][name.Text] = v
}

func (c *checker) find(name Token) variable {
	for _, scope := range c.scopes {
		if v, ok := scope[name.Text]; ok {
			return v
		}
	}
	if _, ok := c.functions[name.Text]; ok {
		refuse(name.Pos, "%s is a function, not a value", name.Text)
	}
	refuse(name.Pos, "%s is not declared", name.Text)
	return variable{}
}

// block tells whether every path through it ends in a return.
func (c *checker) block(body []*Stmt) (returns bool) {
	c.scopes = append(c.scopes, map[string]variable{})
	for _, s := range body {
		if returns {
			refuse(s.Token.Pos, "this is never reached")
		}
		returns = c.stmt(s)
	}
	c.scopes = c.scopes[:len(c.scopes)-1]
	return returns
}

func (c *checker) stmt(s *Stmt) (returns bool) {
	switch s.Kind {
	case "mut", ":=":
		c.value(s.Value)
		c.declare(s.Name, variable{s.Value.Type, s.Kind == "mut"})
	case "=":
		v := c.find(s.Name)
		if !v.mut {
			refuse(s.Name.Pos, "%s is not mut", s.Name.Text)
		}
		c.want(s.Value, v.typ)
	case "call":
		if c.call(s.Value); s.Value.Type != Nothing {
			refuse(s.Token.Pos, "the result of %s is not used", s.Name.Text)
		}
	case "if":
		c.want(s.Value, Bool)
		body, other := c.block(s.Body), c.block(s.Else)
		return body && other
	case "for":
		c.want(s.Value, Bool)
		c.block(s.Body)
	case "return":
		if c.result == Nothing {
			refuse(s.Token.Pos, "this function returns nothing")
		}
		c.want(s.Value, c.result)
		return true
	}
	return false
}

// want checks an expression that must have one type.
func (c *checker) want(e *Expr, typ string) {
	if c.value(e); e.Type != typ {
		refuse(start(e), "expected %s, found %s", typ, e.Type)
	}
}

// start is the offset of the first token of an expression.
func start(e *Expr) int {
	if !e.Call && len(e.Args) == 2 {
		return start(e.Args[0])
	}
	return e.Token.Pos
}

// value checks an expression that must have a value.
func (c *checker) value(e *Expr) {
	if e.Call {
		if c.call(e); e.Type == Nothing {
			refuse(e.Token.Pos, "%s returns nothing", e.Token.Text)
		}
		return
	}
	switch e.Token.Kind {
	case "INT":
		if _, err := strconv.ParseInt(e.Token.Text, 10, 64); err != nil {
			refuse(e.Token.Pos, "the number is too large for int")
		}
		e.Type = Int
	case "STR":
		e.Type = Str
	case "true", "false":
		e.Type = Bool
	case "NAME":
		e.Type = c.find(e.Token).typ
	case "and", "or", "not":
		for _, arg := range e.Args {
			c.want(arg, Bool)
		}
		e.Type = Bool
	case "+":
		c.same(e, Int, Str)
		e.Type = e.Args[0].Type
	case "-":
		c.same(e, Int)
		e.Type = Int
	case "==", "!=":
		c.same(e, Int, Bool, Str)
		e.Type = Bool
	case "<", "<=", ">", ">=":
		c.same(e, Int)
		e.Type = Bool
	}
}

// same checks an operator whose two operands have the same type, one of those given.
func (c *checker) same(e *Expr, types ...string) {
	left, right := e.Args[0], e.Args[1]
	c.value(left)
	c.value(right)
	if left.Type != right.Type || !slices.Contains(types, left.Type) {
		refuse(e.Token.Pos, "%s cannot take %s and %s", e.Token.Text, left.Type, right.Type)
	}
}

// call checks a call, whose type may be Nothing.
func (c *checker) call(e *Expr) {
	name := e.Token.Text
	f, ok := c.functions[name]
	if !ok {
		c.find(e.Token) // refuses a name that is not declared at all
		refuse(e.Token.Pos, "%s is not a function", name)
	}
	if len(e.Args) != len(f.params) {
		refuse(e.Token.Pos, "arguments of %s: expected %d, found %d", name, len(f.params), len(e.Args))
	}
	for i, arg := range e.Args {
		c.want(arg, f.params[i])
	}
	e.Type = f.result
}
