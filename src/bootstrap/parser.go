// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (c) 2026 cmj

package main

// Function is one function of a program.
type Function struct {
	Name   Token
	Params []Param
	Return *Token // nil when it returns nothing
	Body   []*Stmt
}

// Param is one parameter of a function.
type Param struct{ Name, Type Token }

// Stmt is one statement. Kind says which fields are set:
//
//	mut, :=, =   Name and Value
//	call         Value, a call
//	if           Value, Body and Else
//	for          Value and Body
//	return       Value
type Stmt struct {
	Kind  string
	Token Token
	Name  Token
	Value *Expr
	Body  []*Stmt
	Else  []*Stmt
}

// Expr is one expression. Token is its operator, or its only token; for a call it is the
// name of the function. Check sets the Type.
type Expr struct {
	Call  bool
	Token Token
	Args  []*Expr
	Type  string
}

// Parse reads the tokens of a whole program. Each method of the parser is the rule of
// GRAMMAR with the same name, and the next token alone decides what it does.
func Parse(tokens []Token) (program []*Function, err error) {
	defer refusal(&err)
	p := &parser{tokens: tokens}
	return p.program(), nil
}

// refusal, when deferred, returns a panic with an *Error as err.
func refusal(err *error) {
	if r := recover(); r != nil {
		refused, ok := r.(*Error)
		if !ok {
			panic(r)
		}
		*err = refused
	}
}

// A parser panics with an *Error at the first token that does not fit.
type parser struct {
	tokens []Token
	depth  int
}

// maxDepth keeps a program that nests without end from using up the stack. A level takes up to
// two blocks of C, and clang refuses more than 256 blocks in each other.
const maxDepth = 100

// nest counts one level of nesting. Call what it returns when the level ends.
func (p *parser) nest() func() {
	if p.depth == maxDepth {
		panic(errorAt(p.tokens[0].Pos, "nested more than %d levels deep", maxDepth))
	}
	p.depth++
	return func() { p.depth-- }
}

func (p *parser) next() Token {
	t := p.tokens[0]
	p.tokens = p.tokens[1:]
	return t
}

func (p *parser) at(kinds ...string) bool {
	for _, kind := range kinds {
		if p.tokens[0].Kind == kind {
			return true
		}
	}
	return false
}

func (p *parser) take(kind string) bool {
	if p.at(kind) {
		p.next()
		return true
	}
	return false
}

func (p *parser) expect(kind string) Token {
	if !p.at(kind) {
		p.refuse(describe(kind))
	}
	return p.next()
}

func (p *parser) refuse(wanted string) {
	t := p.tokens[0]
	if t.Kind == "BAD" {
		panic(errorAt(t.Pos, "%s", t.Text))
	}
	found := describe(t.Kind)
	if t.Kind == "NAME" || t.Kind == "INT" {
		found = t.Text
	}
	panic(errorAt(t.Pos, "expected %s, found %s", wanted, found))
}

func describe(kind string) string {
	switch kind {
	case "NAME":
		return "a name"
	case "STR":
		return "a string"
	case "NEWLINE":
		return "the end of the line"
	case "EOF":
		return "the end of the file"
	}
	return "'" + kind + "'"
}

func (p *parser) program() []*Function {
	var functions []*Function
	p.take("NEWLINE")
	for p.at("fn") {
		functions = append(functions, p.function())
		p.expect("NEWLINE")
	}
	if !p.at("EOF") {
		p.refuse("a function")
	}
	return functions
}

func (p *parser) function() *Function {
	p.expect("fn")
	f := &Function{Name: p.expect("NAME")}
	p.expect("(")
	if p.at("NAME") {
		f.Params = append(f.Params, p.param())
		for p.take(",") {
			f.Params = append(f.Params, p.param())
		}
	}
	p.expect(")")
	if p.take("->") {
		t := p.expect("NAME")
		f.Return = &t
	}
	f.Body = p.block()
	return f
}

func (p *parser) param() Param {
	name := p.expect("NAME")
	p.expect(":")
	return Param{name, p.expect("NAME")}
}

func (p *parser) block() []*Stmt {
	defer p.nest()()
	var body []*Stmt
	p.expect("{")
	if p.take("NEWLINE") {
		for !p.at("}") {
			body = append(body, p.stmt())
			p.expect("NEWLINE")
		}
	}
	p.expect("}")
	return body
}

func (p *parser) stmt() *Stmt {
	s := &Stmt{Kind: p.tokens[0].Kind, Token: p.tokens[0]}
	switch s.Kind {
	case "mut":
		p.next()
		s.Name = p.expect("NAME")
		p.expect(":=")
		s.Value = p.expr()
	case "NAME":
		s.Name = p.next()
		switch {
		case p.at(":=", "="):
			s.Kind = p.next().Kind
			s.Value = p.expr()
		case p.at("("):
			s.Kind = "call"
			s.Value = &Expr{Call: true, Token: s.Name, Args: p.callArgs()}
		default:
			p.refuse("':=', '=' or '('")
		}
	case "if":
		p.next()
		s.Value = p.expr()
		s.Body = p.block()
		if p.take("else") {
			s.Else = p.block()
		}
	case "for":
		p.next()
		s.Value = p.expr()
		s.Body = p.block()
	case "return":
		p.next()
		s.Value = p.expr()
	default:
		p.refuse("a statement or '}'")
	}
	return s
}

func (p *parser) expr() *Expr {
	defer p.nest()()
	return p.orExpr()
}

// binary reads operands joined by operators, grouped from the left.
func (p *parser) binary(operand func() *Expr, operators ...string) *Expr {
	left := operand()
	for p.at(operators...) {
		op := p.next()
		left = &Expr{Token: op, Args: []*Expr{left, operand()}}
	}
	return left
}

func (p *parser) orExpr() *Expr  { return p.binary(p.andExpr, "or") }
func (p *parser) andExpr() *Expr { return p.binary(p.notExpr, "and") }

func (p *parser) notExpr() *Expr {
	if p.at("not") {
		defer p.nest()()
		op := p.next()
		return &Expr{Token: op, Args: []*Expr{p.notExpr()}}
	}
	return p.compareExpr()
}

func (p *parser) compareExpr() *Expr {
	left := p.addExpr()
	if p.at("==", "!=", "<", "<=", ">", ">=") {
		op := p.next()
		return &Expr{Token: op, Args: []*Expr{left, p.addExpr()}}
	}
	return left
}

func (p *parser) addExpr() *Expr { return p.binary(p.primaryExpr, "+", "-") }

func (p *parser) primaryExpr() *Expr {
	switch {
	case p.at("INT", "STR", "true", "false"):
		return &Expr{Token: p.next()}
	case p.at("NAME"):
		name := p.next()
		if p.at("(") {
			return &Expr{Call: true, Token: name, Args: p.callArgs()}
		}
		return &Expr{Token: name}
	case p.take("("):
		e := p.expr()
		p.expect(")")
		return e
	}
	p.refuse("a value")
	return nil
}

func (p *parser) callArgs() []*Expr {
	var args []*Expr
	p.expect("(")
	if !p.at(")") {
		args = append(args, p.expr())
		for p.take(",") {
			args = append(args, p.expr())
		}
	}
	p.expect(")")
	return args
}
